//! Allenamento: palestre, cruscotto, disposizione delle voci e opzioni della seduta.
//!
//! - `gyms.list` → [{ id, name, active, equipment }] · `gyms.save {id?, name, equipment?}` · `gyms.activate {id}` · `gyms.delete {id}`.
//!   Gli attrezzi della palestra in uso sono quelli di sempre (`gym.list`): cambiarla li riscrive, così tutto il resto la segue.
//! - `gyms.check {gym_id, program_day_id? | workout_id?}` → [{ exercise_id, name, alternative }] esercizi che lì non si possono fare
//! - `dashboard.get {date, scope: active|all}` → tutto il cruscotto in una lettura
//! - `layout.get|set|reset {group: tiles|quick|actions, items?}` → ordine e visibilità delle voci
//! - `programs.splits {sessions}` → divisioni con i muscoli di ogni giorno
//! - `workout.rename {id, name}` · `workout.reset {id}`

use crate::program::norm;
use crate::store::{i, opt_i, opt_s, row, rows, s};
use crate::{dispatch, Area, CoreError, CoreResult};
use rusqlite::{Connection, OptionalExtension};
use serde_json::{json, Value};

pub const AREA: Area = Area {
    name: "training_d",
    migrations: &[r#"
CREATE TABLE gyms (id INTEGER PRIMARY KEY, name TEXT NOT NULL, equipment TEXT NOT NULL DEFAULT '[]', active INTEGER NOT NULL DEFAULT 0);
ALTER TABLE programs ADD COLUMN cycles INTEGER NOT NULL DEFAULT 4;
ALTER TABLE programs ADD COLUMN deload_at TEXT NOT NULL DEFAULT 'last';
ALTER TABLE programs ADD COLUMN rir_weeks TEXT NOT NULL DEFAULT 'fixed';
ALTER TABLE programs ADD COLUMN rir_sets TEXT NOT NULL DEFAULT 'fixed';
ALTER TABLE programs ADD COLUMN color TEXT;
ALTER TABLE programs ADD COLUMN icon TEXT;
ALTER TABLE program_days ADD COLUMN gym_id INTEGER REFERENCES gyms(id) ON DELETE SET NULL;
ALTER TABLE program_exercises ADD COLUMN custom TEXT;
"#,
        // v2: valori propri di un esercizio (settimane, serie, nota). Perché una tabella a parte: `program::attach`.
        r#"
CREATE TABLE program_targets (day_id INTEGER NOT NULL REFERENCES program_days(id) ON DELETE CASCADE,
    exercise_id INTEGER NOT NULL REFERENCES exercises(id) ON DELETE CASCADE, slot INTEGER NOT NULL DEFAULT 1,
    weeks TEXT, set_list TEXT, note TEXT, PRIMARY KEY (day_id, exercise_id, slot));
"#],
    tables: &["gyms", "program_targets"],
    handle,
    summary: |_, _| Ok(json!({})),
    seed_demo: |_| Ok(()),
};

pub fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        "gyms.list" => gyms(conn),
        "gyms.save" => gym_save(conn, a),
        "gyms.activate" => gym_activate(conn, i(a, "id")?),
        "gyms.delete" => {
            let g = row(conn, "SELECT * FROM gyms WHERE id = ?1", [i(a, "id")?], "palestra")?;
            if g["active"] == 1 {
                return Err(CoreError::new("invalid_argument", "È la palestra in uso: prima scegline un'altra."));
            }
            conn.execute("DELETE FROM gyms WHERE id = ?1", [g["id"].as_i64()])?;
            Ok(json!({ "deleted": true }))
        }
        "gyms.check" => gym_check(conn, a),
        "dashboard.get" => dashboard(conn, a),
        "layout.get" => Ok(json!(layout(conn, s(a, "group")?)?)),
        "layout.set" => {
            let group = s(a, "group")?;
            let known = defaults(group)?;
            let items = a["items"].as_array().ok_or_else(|| CoreError::arg("items"))?;
            let mut seen = std::collections::HashSet::new();
            let clean: Vec<Value> = items.iter().filter_map(|x| x["id"].as_str().map(|id| (id, x["visible"].as_bool().unwrap_or(true))))
                .filter(|(id, _)| known.iter().any(|k| k.0 == *id) && seen.insert(id.to_string()))
                .map(|(id, v)| json!({ "id": id, "visible": v })).collect();
            dispatch(conn, "training.state.set", &json!({ "key": format!("layout.{group}"), "value": clean }))?;
            Ok(json!(layout(conn, group)?))
        }
        "layout.reset" => {
            let group = s(a, "group")?;
            defaults(group)?;
            dispatch(conn, "training.state.clear", &json!({ "key": format!("layout.{group}") }))?;
            Ok(json!(layout(conn, group)?))
        }
        "programs.splits" => crate::smart::splits(i(a, "sessions")?),
        "workout.rename" => {
            let name = s(a, "name")?.trim();
            if name.is_empty() || name.chars().count() > 80 {
                return Err(CoreError::new("invalid_argument", "Serve un nome, al massimo 80 caratteri."));
            }
            let n = conn.execute("UPDATE workouts SET name = ?1 WHERE id = ?2", (name, i(a, "id")?))?;
            if n == 0 { Err(CoreError::new("not_found", "Seduta non trovata.")) } else { Ok(json!({ "saved": true })) }
        }
        // Riporta la seduta in corso all'inizio: serie da fare, tempo a zero. Esercizi e carichi restano.
        "workout.reset" => {
            let id = i(a, "id")?;
            let now = chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string();
            let tx = conn.unchecked_transaction()?;
            let n = tx.execute("UPDATE workouts SET status = 'active', started_at = ?1, paused_s = 0, paused_at = NULL WHERE id = ?2 AND status IN ('active','paused')", (now, id))?;
            if n == 0 {
                return Err(CoreError::new("invalid_argument", "Si azzera solo una seduta in corso."));
            }
            tx.execute("UPDATE workout_sets SET done = 0, rir = NULL, reps = COALESCE(target_reps, reps) WHERE workout_id = ?1", [id])?;
            tx.commit()?;
            Ok(json!({ "saved": true }))
        }
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: training.{cmd}"))),
    }
}

// ---------------------------------------------------------------------------------------------
// Palestre
// ---------------------------------------------------------------------------------------------

/// Attrezzi accesi adesso («La mia palestra»).
fn current_names(conn: &Connection) -> CoreResult<Vec<String>> {
    Ok(rows(conn, "SELECT name FROM gym_equipment WHERE available = 1 ORDER BY name", [])?.iter().filter_map(|r| r["name"].as_str().map(String::from)).collect())
}

/// Attrezzi di una palestra.
pub fn gym_names(conn: &Connection, id: i64) -> CoreResult<Vec<String>> {
    let g = row(conn, "SELECT equipment, active FROM gyms WHERE id = ?1", [id], "palestra")?;
    if g["active"] == 1 {
        return current_names(conn);
    }
    Ok(serde_json::from_str(g["equipment"].as_str().unwrap_or("[]")).unwrap_or_default())
}

fn gyms(conn: &Connection) -> CoreResult<Value> {
    let mut list = rows(conn, "SELECT id, name, active FROM gyms ORDER BY active DESC, name", [])?;
    if list.is_empty() {
        return Ok(json!([{ "id": null, "name": "La mia palestra", "active": true, "equipment": current_names(conn)? }]));
    }
    for g in list.iter_mut() {
        g["active"] = json!(g["active"] == 1);
        g["equipment"] = json!(gym_names(conn, g["id"].as_i64().unwrap_or(0))?);
    }
    Ok(json!(list))
}

fn gym_save(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let name = s(a, "name")?.trim().to_string();
    if name.is_empty() || name.chars().count() > 60 {
        return Err(CoreError::new("invalid_argument", "Serve un nome, al massimo 60 caratteri."));
    }
    let id = opt_i(a, "id");
    let tx = conn.unchecked_transaction()?;
    let all = rows(&tx, "SELECT id, name FROM gyms", [])?;
    if all.iter().any(|g| g["id"].as_i64() != id && norm(g["name"].as_str().unwrap_or("")) == norm(&name)) || (all.is_empty() && id.is_none() && norm(&name) == norm("La mia palestra")) {
        return Err(CoreError::new("invalid_argument", "C'è già una palestra con questo nome."));
    }
    // La prima palestra aggiunta si affianca a quella che c'è già.
    if all.is_empty() {
        tx.execute("INSERT INTO gyms (name, equipment, active) VALUES ('La mia palestra', '[]', 1)", [])?;
    }
    let list: Option<Vec<String>> = a["equipment"].as_array().map(|v| v.iter().filter_map(Value::as_str).map(String::from).collect());
    let id = match id {
        Some(id) => {
            row(&tx, "SELECT id FROM gyms WHERE id = ?1", [id], "palestra")?;
            tx.execute("UPDATE gyms SET name = ?1 WHERE id = ?2", (&name, id))?;
            id
        }
        None => {
            let start = match &list { Some(l) => l.clone(), None => current_names(&tx)? };
            tx.execute("INSERT INTO gyms (name, equipment) VALUES (?1, ?2)", (&name, json!(start).to_string()))?;
            tx.last_insert_rowid()
        }
    };
    if let Some(l) = list {
        tx.execute("UPDATE gyms SET equipment = ?1 WHERE id = ?2", (json!(l).to_string(), id))?;
        let active: bool = tx.query_row("SELECT active FROM gyms WHERE id = ?1", [id], |r| r.get(0))?;
        if active {
            apply_equipment(&tx, &l)?;
        }
    }
    tx.commit()?;
    Ok(json!({ "id": id }))
}

fn apply_equipment(conn: &Connection, names: &[String]) -> CoreResult<()> {
    for e in rows(conn, "SELECT name, available FROM gym_equipment", [])? {
        let n = e["name"].as_str().unwrap_or("");
        let on = names.iter().any(|x| x == n) as i64;
        if e["available"].as_i64() != Some(on) {
            conn.execute("UPDATE gym_equipment SET available = ?1 WHERE name = ?2", (on, n))?;
        }
    }
    Ok(())
}

fn gym_activate(conn: &Connection, id: i64) -> CoreResult<Value> {
    let tx = conn.unchecked_transaction()?;
    let names = gym_names(&tx, id)?;
    // La palestra che si lascia ricorda i suoi attrezzi.
    let now = json!(current_names(&tx)?).to_string();
    tx.execute("UPDATE gyms SET equipment = ?1, active = 0 WHERE active = 1 AND id != ?2", (now, id))?;
    tx.execute("UPDATE gyms SET active = 1 WHERE id = ?1 AND active = 0", [id])?;
    apply_equipment(&tx, &names)?;
    tx.commit()?;
    Ok(json!({ "saved": true }))
}

fn gym_check(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let names = gym_names(conn, i(a, "gym_id")?)?;
    let cols = "SELECT DISTINCT e.id AS exercise_id, e.name, e.muscle, e.equipment";
    let list = match (opt_i(a, "program_day_id"), opt_i(a, "workout_id")) {
        (Some(d), _) => rows(conn, &format!("{cols} FROM program_exercises x JOIN exercises e ON e.id = x.exercise_id WHERE x.day_id = ?1 ORDER BY x.position"), [d])?,
        (None, Some(w)) => rows(conn, &format!("{cols} FROM workout_sets x JOIN exercises e ON e.id = x.exercise_id WHERE x.workout_id = ?1 ORDER BY x.position"), [w])?,
        _ => return Err(CoreError::new("invalid_argument", "Serve program_day_id o workout_id: quale seduta controllare.")),
    };
    let ok = |e: &Value| e["equipment"] == "Corpo libero" || names.iter().any(|n| e["equipment"] == n.as_str());
    let mut taken: Vec<Value> = list.iter().map(|e| e["exercise_id"].clone()).collect();
    let mut out = Vec::new();
    for e in list.iter().filter(|e| !ok(e)) {
        let mut list = names.clone();
        list.push("Corpo libero".into());
        // La prima alternativa della graduatoria per lo stesso muscolo. Un muscolo fuori graduatoria resta senza.
        let alt = dispatch(conn, "training.exercises.rank", &json!({ "muscle": e["muscle"], "equipment": list, "limit": 20 })).ok()
            .and_then(|r| r["ranking"].as_array().cloned()).unwrap_or_default().into_iter()
            .find(|x| !taken.contains(&x["exercise_id"]) && !x["exercise_id"].is_null());
        if let Some(x) = &alt { taken.push(x["exercise_id"].clone()); }
        out.push(json!({ "exercise_id": e["exercise_id"], "name": e["name"], "alternative": alt.map(|x| json!({ "exercise_id": x["exercise_id"], "name": x["name"] })) }));
    }
    Ok(json!(out))
}

// ---------------------------------------------------------------------------------------------
// Disposizione: ordine e visibilità (si ricorda nello stato di Allenamento, senza id locali)
// ---------------------------------------------------------------------------------------------

fn defaults(group: &str) -> CoreResult<&'static [(&'static str, bool)]> {
    // Rientro diverso dai bracci dei comandi: `every_core_command_is_listed` legge quelli a otto spazi.
    Ok(
        match group {
            "tiles" => &[("workouts", true), ("weight", true), ("habits", true), ("measures", true), ("muscles", true), ("exercises", true), ("steps", true)],
            "quick" => &[("weight", true), ("photo", true), ("measures", true), ("history", true), ("timer", false), ("stretch", false), ("run", false), ("muscles", false)],
            "actions" => &[("next", true), ("empty", true), ("program", true), ("session", true), ("exercises", false), ("import", false)],
            _ => return Err(CoreError::arg("group")),
        },
    )
}

fn layout(conn: &Connection, group: &str) -> CoreResult<Vec<Value>> {
    let known = defaults(group)?;
    let saved: Option<String> = conn.query_row("SELECT value FROM training_state WHERE key = ?1", [format!("layout.{group}")], |r| r.get(0)).optional()?;
    let saved: Vec<Value> = saved.and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default();
    let mut out: Vec<Value> = saved.into_iter().filter(|x| known.iter().any(|k| x["id"] == k.0)).collect();
    // Una voce nuova dell'app compare in fondo.
    for (id, visible) in known {
        if !out.iter().any(|x| x["id"] == *id) {
            out.push(json!({ "id": id, "visible": visible }));
        }
    }
    Ok(out)
}

// ---------------------------------------------------------------------------------------------
// Cruscotto
// ---------------------------------------------------------------------------------------------

const WORK: &str = "FROM workout_sets s JOIN workouts w ON w.id = s.workout_id JOIN exercises e ON e.id = s.exercise_id
    LEFT JOIN program_days d ON d.id = w.program_day_id
    WHERE w.status = 'done' AND s.done = 1 AND s.set_type != 'warmup' AND substr(w.started_at,1,10) BETWEEN ?1 AND ?2";

fn dashboard(conn: &Connection, a: &Value) -> CoreResult<Value> {
    use chrono::{Datelike, Duration, NaiveDate};
    let date = NaiveDate::parse_from_str(s(a, "date")?, "%Y-%m-%d").map_err(|_| CoreError::arg("date"))?;
    let scope = opt_s(a, "scope").unwrap_or_else(|| "active".into());
    let day = date.to_string();
    let monday = date - Duration::days(date.weekday().num_days_from_monday() as i64);
    let back = |n: i64| (date - Duration::days(n)).to_string();

    // Settimana: fatto, e quanto prevede il programma attivo nella sua settimana.
    let program: Option<i64> = conn.query_row("SELECT id FROM programs WHERE active = 1 ORDER BY id DESC LIMIT 1", [], |r| r.get(0)).optional()?;
    let only = if scope == "active" { Some(program.unwrap_or(-1)) } else { None };
    let done = row(conn, &format!("SELECT COUNT(DISTINCT e.muscle) AS muscles, COUNT(*) AS sets, COUNT(DISTINCT e.id) AS exercises {WORK} AND (?3 IS NULL OR d.program_id = ?3)"),
        (monday.to_string(), (monday + Duration::days(6)).to_string(), only), "settimana")?;
    let mut goal = json!({ "muscles": null, "sets": null, "exercises": null });
    let mut week_no = Value::Null;
    if let Some(pid) = program {
        let (plan, week) = (crate::program::plan_of(conn, pid)?, crate::program::current_week(conn, pid)?);
        let mut ex = Vec::new();
        for d in rows(conn, "SELECT id FROM program_days WHERE program_id = ?1", [pid])? {
            ex.extend(crate::program::day_exercises(conn, d["id"].as_i64().unwrap_or(0))?);
        }
        let count = |k: &str| ex.iter().map(|e| e[k].to_string()).collect::<std::collections::HashSet<_>>().len();
        goal = json!({ "muscles": count("muscle"), "sets": ex.iter().map(|e| plan.target(week, e).sets).sum::<i64>(), "exercises": count("exercise_id") });
        week_no = json!({ "week": week, "cycles": plan.cycles });
    }
    let part = |k: &str| {
        let (n, g) = (done[k].as_i64().unwrap_or(0), goal[k].as_i64());
        json!({ "done": n, "goal": g, "left": g.map(|g| (g - n).max(0)) })
    };

    let mut workouts = rows(conn, "SELECT id, name, substr(started_at,1,10) AS date, duration_s,
        (SELECT COUNT(*) FROM workout_sets s WHERE s.workout_id = workouts.id AND s.done = 1 AND s.set_type != 'warmup') AS sets
        FROM workouts WHERE status = 'done' AND kind = 'strength' AND substr(started_at,1,10) <= ?1 ORDER BY started_at DESC LIMIT 7", [&day])?;
    workouts.reverse();

    // Peso: i valori registrati e la media delle ultime sette pesate.
    let mut w = rows(conn, "SELECT date, CASE WHEN unit = 'lb' THEN value * 0.45359237 ELSE value END AS value FROM body_metrics WHERE kind = 'weight' AND date <= ?1 ORDER BY date DESC, id DESC LIMIT 36", [&day])?;
    w.reverse();
    let val: Vec<f64> = w.iter().map(|x| x["value"].as_f64().unwrap_or(0.0)).collect();
    let points: Vec<Value> = w.iter().enumerate().map(|(k, x)| {
        let from = (k + 1).saturating_sub(7);
        let mean = val[from..=k].iter().sum::<f64>() / (k + 1 - from) as f64;
        json!({ "date": x["date"], "value": x["value"], "trend": (mean * 100.0).round() / 100.0 })
    }).collect();

    let has = |sql: &str| -> CoreResult<Vec<String>> { Ok(rows(conn, sql, (back(29), &day))?.iter().filter_map(|r| r["d"].as_str().map(String::from)).collect()) };
    let weighed = has("SELECT DISTINCT date AS d FROM body_metrics WHERE kind = 'weight' AND date BETWEEN ?1 AND ?2")?;
    let trained = has("SELECT DISTINCT substr(started_at,1,10) AS d FROM workouts WHERE status = 'done' AND substr(started_at,1,10) BETWEEN ?1 AND ?2")?;
    let days: Vec<Value> = (0..30).rev().map(|n| { let d = back(n); json!({ "date": d, "weighed": weighed.contains(&d), "trained": trained.contains(&d) }) }).collect();
    let this_week = |v: &[String]| v.iter().filter(|d| **d >= monday.to_string()).count();

    let muscles = rows(conn, &format!("SELECT e.muscle, COUNT(*) AS sets {WORK} GROUP BY e.muscle ORDER BY sets DESC, e.muscle"), (back(6), &day))?;
    let mut exercises = rows(conn, &format!("SELECT e.id, e.name, COUNT(DISTINCT w.id) AS n, MAX(w.started_at) AS last {WORK} AND s.load_kg IS NOT NULL GROUP BY e.id ORDER BY n DESC, last DESC, e.name LIMIT 3"), (back(55), &day))?;
    for e in exercises.iter_mut() {
        let all = dispatch(conn, "training.exercises.sessions", &json!({ "id": e["id"] }))?;
        let list = all.as_array().cloned().unwrap_or_default();
        let last: Vec<Value> = list.iter().skip(list.len().saturating_sub(7)).map(|x| json!({ "date": x["date"], "load_kg": x["load_kg"], "reps": x["reps"], "e1rm": x["e1rm"] })).collect();
        e["sessions"] = json!(last);
    }
    // I passi li registra Nutrizione: qui si mostrano se ci sono.
    let steps_table: bool = conn.query_row("SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'steps')", [], |r| r.get(0))?;
    let steps = if steps_table { rows(conn, "SELECT date, count FROM steps WHERE date BETWEEN ?1 AND ?2 ORDER BY date", (back(6), &day))? } else { Vec::new() };

    Ok(json!({
        "scope": scope, "program_week": week_no,
        "week": { "muscles": part("muscles"), "sets": part("sets"), "exercises": part("exercises") },
        "workouts": workouts, "weight": points,
        "habits": { "days": days, "weighed_week": this_week(&weighed), "trained_week": this_week(&trained) },
        "measures": dispatch(conn, "training.body.summary", &json!({}))?["measures"],
        "muscles": muscles, "exercises": exercises, "steps": steps,
    }))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn demo() -> Connection {
        let c = crate::store::open(":memory:").unwrap();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        c
    }
    fn call(c: &Connection, cmd: &str, a: Value) -> Value {
        dispatch(c, &format!("training.{cmd}"), &a).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message))
    }

    #[test]
    fn every_program_field_survives_save_duplicate_export_and_import() {
        let c = demo();
        let gym = call(&c, "gyms.save", json!({ "name": "Casa", "equipment": ["Manubri"] }))["id"].clone();
        assert!(gym.is_i64());
        let custom = json!([{ "week": 2, "sets": [{ "reps_min": 5, "reps_max": 6, "rir": 1 }, { "reps_min": 8, "reps_max": 8, "rir": 2 }] }]);
        let doc = json!({ "name": "Prova", "goal": "Forza", "rep_scheme": "reverse", "deload": true, "cycles": 6, "deload_at": "first",
            "rir_weeks": "variable", "rir_sets": "falling", "color": "verde", "icon": "target",
            "days": [{ "name": "A", "gym": "Casa", "exercises": [{ "exercise_id": 1, "sets": 3, "reps_min": 8, "reps_max": 10, "rir": 2, "rest_s": 90, "custom": custom }] }] });
        let same = |p: &Value| {
            for k in ["rep_scheme", "cycles", "deload_at", "rir_weeks", "rir_sets", "color", "icon"] { assert_eq!(p[k], doc[k], "{k}"); }
            assert_eq!(p["deload"], 1);
            assert_eq!(p["days"][0]["gym"], "Casa");
            assert_eq!(p["days"][0]["exercises"][0]["custom"], custom);
        };
        let id = call(&c, "programs.save", doc.clone())["id"].clone();
        same(&call(&c, "programs.get", json!({ "id": id })));
        let dup = call(&c, "programs.duplicate", json!({ "id": id }))["id"].clone();
        same(&call(&c, "programs.get", json!({ "id": dup })));
        let text = call(&c, "export.program", json!({ "id": id, "format": "json" }))["text"].clone();
        let back = call(&c, "programs.apply", json!({ "program": text, "dry_run": false }));
        assert_eq!(back["ok"], true, "{back}");
        same(&call(&c, "programs.get", json!({ "id": back["id"] })));
        // Un salvataggio che non nomina i campi nuovi non li tocca.
        call(&c, "programs.save", json!({ "id": id, "name": "Prova", "days": [{ "name": "A", "exercises": [{ "exercise_id": 1, "sets": 3, "reps_min": 8, "reps_max": 10, "custom": custom }] }] }));
        same(&call(&c, "programs.get", json!({ "id": id })));
    }

    #[test]
    fn weeks_follow_cycles_deload_and_rir() {
        let c = demo();
        let w = |a: Value| call(&c, "programs.weeks", a);
        let base = |extra: Value| { let mut a = json!({ "sets": 3, "reps_min": 8, "reps_max": 10, "rir": 2 }); for (k, v) in extra.as_object().unwrap() { a[k] = v.clone(); } a };
        let r = w(base(json!({ "cycles": 6, "deload": true, "deload_at": "first", "rep_scheme": "reverse" })));
        assert_eq!(r.as_array().unwrap().len(), 6);
        assert_eq!((&r[0]["deload"], &r[0]["sets"], &r[0]["rir"]), (&json!(true), &json!(2), &json!(4)));
        assert_eq!((&r[1]["reps_min"], &r[2]["reps_min"], &r[5]["reps_min"]), (&json!(8), &json!(9), &json!(11)));
        let r = w(base(json!({ "rir_weeks": "variable" })));
        assert_eq!((&r[0]["rir"], &r[3]["rir"]), (&json!(3), &json!(1)));
        let r = w(base(json!({ "rir_sets": "falling" })));
        let rirs: Vec<i64> = r[0]["list"].as_array().unwrap().iter().map(|x| x["rir"].as_i64().unwrap()).collect();
        assert_eq!(rirs, [4, 3, 2]);
        // Di partenza resta tutto com'era: quattro settimane uguali.
        let r = w(base(json!({})));
        assert_eq!(r.as_array().unwrap().len(), 4);
        assert!(r.as_array().unwrap().iter().all(|x| x["sets"] == 3 && x["rir"] == 2 && x["deload"] == false));
    }

    #[test]
    fn a_session_starts_with_the_targets_of_each_set() {
        let c = demo();
        let id = call(&c, "programs.save", json!({ "name": "P", "rir_sets": "rising", "activate": true, "days": [{ "name": "A", "exercises": [
            { "exercise_id": 1, "sets": 3, "reps_min": 8, "reps_max": 10, "rir": 1, "load_kg": 60.0 },
            { "exercise_id": 12, "sets": 4, "reps_min": 8, "reps_max": 8, "custom": [{ "week": 1, "sets": [{ "reps_min": 12, "reps_max": 12, "rir": 3 }, { "reps_min": 6, "reps_max": 6, "rir": 1 }] }] }] }] }))["id"].clone();
        let day = call(&c, "programs.get", json!({ "id": id }))["days"][0]["id"].clone();
        let w = call(&c, "workout.start", json!({ "program_day_id": day }));
        let targets = |k: usize| -> Vec<(i64, i64)> { w["exercises"][k]["sets"].as_array().unwrap().iter().map(|s| (s["target_reps"].as_i64().unwrap(), s["target_rir"].as_i64().unwrap())).collect() };
        assert_eq!(targets(0), [(10, 1), (10, 2), (10, 3)]);
        assert_eq!(targets(1), [(12, 3), (6, 1)]);
        // Ogni serie raggiunge il suo obiettivo: il carico sale. Con una riserva sotto il suo obiettivo, no.
        for (k, s) in w["exercises"][0]["sets"].as_array().unwrap().iter().enumerate() {
            call(&c, "set.update", json!({ "id": s["id"], "reps": 10, "rir": 1 + k, "done": true }));
        }
        let done = call(&c, "workout.finish", json!({ "id": w["id"] }));
        assert!(done.to_string().contains("62.5"), "{done}");
    }

    /// Rilievi del collaudo dell'IA (11-12-2026): seduta chiusa alla sua ora, percorso in due forme, palestra senza seduta.
    #[test]
    fn late_workouts_routes_and_gym_checks_answer_clearly() {
        let c = demo();
        let w = call(&c, "workout.start", json!({ "name": "Registrata dopo" }));
        let start = w["started_at"].as_str().unwrap().to_string();
        assert!(dispatch(&c, "training.workout.finish", &json!({ "id": w["id"], "ended_at": "2001-01-01T00:00:00" })).is_err());
        assert!(dispatch(&c, "training.workout.finish", &json!({ "id": w["id"], "ended_at": "2999-01-01T00:00:00" })).is_err());
        c.execute("UPDATE workouts SET started_at = '2025-06-09T10:00:00' WHERE id = ?1", [w["id"].as_i64()]).unwrap();
        call(&c, "workout.finish", json!({ "id": w["id"], "ended_at": "2025-06-09T11:00:00" }));
        assert_eq!(call(&c, "workout.get", json!({ "id": w["id"] }))["duration_s"], 3600, "partita alle {start}");
        let a = call(&c, "run.stats", json!({ "duration_s": 600, "route": [[45.0, 9.0], [45.01, 9.0]] }));
        let b = call(&c, "run.stats", json!({ "duration_s": 600, "route": [{ "lat": 45.0, "lon": 9.0 }, { "lat": 45.01, "lon": 9.0 }] }));
        assert_eq!(a, b);
        assert!(a["distance_m"].as_f64().unwrap() > 1000.0);
        assert!(dispatch(&c, "training.run.stats", &json!({ "duration_s": 600, "route": [[45.0, 9.0]] })).is_err());
        let gym = call(&c, "gyms.save", json!({ "name": "Casa", "equipment": ["Manubri"] }))["id"].clone();
        let e = dispatch(&c, "training.gyms.check", &json!({ "gym_id": gym })).unwrap_err();
        assert!(e.message.contains("workout_id"), "{}", e.message);
    }

    #[test]
    fn gyms_switch_the_equipment_in_use() {
        let c = demo();
        assert_eq!(call(&c, "gyms.list", json!({}))[0]["id"], Value::Null);
        let home = call(&c, "gyms.save", json!({ "name": "Casa", "equipment": ["Manubri"] }))["id"].clone();
        let list = call(&c, "gyms.list", json!({}));
        assert_eq!(list.as_array().unwrap().len(), 2);
        let (first, before) = (list[0]["id"].clone(), list[0]["equipment"].clone());
        assert_eq!(list[0]["active"], true);
        let miss = call(&c, "gyms.check", json!({ "gym_id": home, "program_day_id": 1 }));
        assert!(miss.as_array().unwrap().iter().any(|e| e["exercise_id"] == 1 && e["alternative"]["name"].is_string()), "{miss}");
        c.execute("UPDATE program_days SET gym_id = ?1 WHERE id = 1", [home.as_i64()]).unwrap();
        assert_eq!(call(&c, "workout.preview", json!({ "program_day_id": 1 }))["gym"]["name"], "Casa");
        call(&c, "gyms.activate", json!({ "id": home }));
        assert_eq!(call(&c, "workout.preview", json!({ "program_day_id": 1 }))["gym"], Value::Null);
        let on: Vec<Value> = call(&c, "gym.list", json!({})).as_array().unwrap().iter().filter(|e| e["available"] == 1).map(|e| e["name"].clone()).collect();
        assert_eq!(on, [json!("Manubri")]);
        call(&c, "gyms.activate", json!({ "id": first }));
        assert_eq!(call(&c, "gyms.list", json!({}))[0]["equipment"], before);
        assert!(dispatch(&c, "training.gyms.delete", &json!({ "id": first })).is_err());
        assert!(dispatch(&c, "training.gyms.save", &json!({ "name": "casa" })).is_err());
        call(&c, "gyms.delete", json!({ "id": home }));
    }

    #[test]
    fn guided_choices_shape_the_program() {
        let c = demo();
        let sets = |p: &Value, muscles: &[&str]| -> i64 { p["days"].as_array().unwrap().iter().flat_map(|d| d["exercises"].as_array().unwrap()).filter(|e| muscles.contains(&e["muscle"].as_str().unwrap())).map(|e| e["sets"].as_i64().unwrap()).sum() };
        for n in 1..=7 {
            for sp in call(&c, "programs.splits", json!({ "sessions": n })).as_array().unwrap() {
                assert_eq!(sp["days"].as_array().unwrap().len(), n);
                let p = call(&c, "programs.generate", json!({ "sessions": n, "split": sp["id"], "only_gym": false, "minutes": 75 }));
                assert!(p["days"].as_array().unwrap().iter().all(|d| !d["exercises"].as_array().unwrap().is_empty()), "{n} {sp}");
            }
        }
        let gen = |a: Value| call(&c, "programs.generate", a);
        let lower = ["Quadricipiti", "Femorali", "Glutei", "Polpacci"];
        let up = gen(json!({ "sessions": 4, "only_gym": false, "balance": { "upper_lower": 75 } }));
        let down = gen(json!({ "sessions": 4, "only_gym": false, "balance": { "upper_lower": 25 } }));
        assert!(sets(&up, &lower) < sets(&down, &lower));
        let p = gen(json!({ "sessions": 3, "only_gym": false, "include": [18, 12], "minutes_by_day": [30, 60, 90], "sets_per_exercise": "few", "reps_by": { "squat": "high" }, "rir_by": { "squat": 0 } }));
        let all: Vec<Value> = p["days"].as_array().unwrap().iter().flat_map(|d| d["exercises"].as_array().unwrap().clone()).collect();
        for id in [18, 12] { assert!(all.iter().any(|e| e["exercise_id"] == id), "manca {id}"); }
        let squat = all.iter().find(|e| e["exercise_id"] == 12).unwrap();
        assert_eq!((&squat["reps_min"], &squat["rir"]), (&json!(12), &json!(0)));
        assert!(all.iter().all(|e| e["sets"].as_i64().unwrap() <= 3));
        assert!(p["days"][0]["estimated_min"].as_i64().unwrap() <= 30);
        let m = gen(json!({ "sessions": 3, "only_gym": false, "equipment_pref": { "squat": "machines", "hpush": "machines" } }));
        assert_ne!(m["days"], gen(json!({ "sessions": 3, "only_gym": false, "equipment_pref": { "squat": "free", "hpush": "free" } }))["days"]);
        assert!(dispatch(&c, "training.programs.generate", &json!({ "balance": { "niente": 10 } })).is_err());
        assert!(!p["applied"].as_array().unwrap().is_empty());
    }

    #[test]
    fn strength_style_decides_what_opens_a_session() {
        let c = demo();
        let gear = |id: &Value| -> String { c.query_row("SELECT equipment FROM exercises WHERE id = ?1", [id.as_i64()], |r| r.get(0)).unwrap() };
        let gen = |a: Value| call(&c, "programs.generate", a);
        let first = |p: &Value| -> Vec<String> { p["days"].as_array().unwrap().iter().map(|d| gear(&d["exercises"][0]["exercise_id"])).collect() };
        for goal in ["Forza", "Entrambi"] { for level in ["beginner", "intermediate", "advanced"] { for seed in 1..=8 {
            let base = json!({ "goal": goal, "experience": level, "sessions": 3, "only_gym": false, "seed": seed });
            let with = |k: &str, v: Value| { let mut b = base.clone(); b[k] = v; b };
            for style in ["barbell", "any"] {
                let p = gen(with("strength_style", json!(style)));
                assert!(first(&p).iter().all(|g| g == "Bilanciere"), "{goal} {level} {style} {seed}: {:?}", first(&p));
                assert!(p["days"].as_array().unwrap().iter().all(|d| d["exercises"][0]["sets"].as_i64().unwrap() >= 2 && d["estimated_min"].as_i64().unwrap() <= 60));
            }
            // Con tre sedute squat, panca e stacco aprono una seduta ciascuno, in quest'ordine; escluso lo squat, apre la variante più vicina.
            let opens = |p: &Value| -> Vec<String> { p["days"].as_array().unwrap().iter().map(|d| match d["exercises"][0]["pattern"].as_str().unwrap() { "lunge" => "squat", "bridge" => "hinge", x => x }.to_string()).collect() };
            for style in ["barbell", "any"] { assert_eq!(opens(&gen(with("strength_style", json!(style)))), ["squat", "hpush", "hinge"], "{goal} {level} {style} {seed}"); }
            // Nessuna seduta resta con un esercizio solo: quelli delle altre si distribuiscono, senza ripetere un muscolo nello stesso giorno più di prima.
            for style in ["barbell", "any"] {
                let p = gen(with("strength_style", json!(style)));
                let n: Vec<usize> = p["days"].as_array().unwrap().iter().map(|d| d["exercises"].as_array().unwrap().len()).collect();
                assert!(n.iter().all(|x| *x >= 4), "{goal} {level} {style} {seed}: {n:?}");
                for d in p["days"].as_array().unwrap() {
                    let l = d["exercises"].as_array().unwrap();
                    assert_eq!(d["total_sets"].as_i64().unwrap(), l.iter().map(|e| e["sets"].as_i64().unwrap()).sum::<i64>());
                    assert_eq!(l.iter().map(|e| e["exercise_id"].as_i64().unwrap()).collect::<std::collections::HashSet<_>>().len(), l.len());
                }
            }
            let squat = gen(with("strength_style", json!("barbell")))["days"][0]["exercises"][0]["exercise_id"].clone();
            let mut b = with("strength_style", json!("barbell")); b["exclude"] = json!([squat]);
            assert_eq!(opens(&gen(b)), ["squat", "hpush", "hinge"]);
            for n in [2, 4, 5, 6] {
                let mut b = with("strength_style", json!("barbell")); b["sessions"] = json!(n);
                let p = gen(b); let o = opens(&p);
                assert!(o.iter().any(|x| x == "squat") && o.iter().any(|x| x == "hpush") && (n == 2 || o.iter().any(|x| x == "hinge")), "{n}: {o:?}");
                assert!(p["days"].as_array().unwrap().iter().all(|d| d["estimated_min"].as_i64().unwrap() <= 60));
            }
            // Le macchine, o nessuna risposta: come sempre.
            assert_eq!(gen(with("strength_style", json!("machines")))["days"], gen(base.clone())["days"]);
            // Senza bilanciere: si apre con i manubri, e lo si dice.
            let mut b = with("strength_style", json!("barbell")); b["equipment"] = json!(["Manubri", "Macchina", "Cavi"]);
            let p = gen(b);
            assert!(first(&p).iter().all(|g| g == "Manubri"), "{:?}", first(&p));
            assert!(p["warnings"].as_array().unwrap().iter().any(|w| w.as_str().unwrap().contains("non c'è un bilanciere")));
            // I Dettagli valgono di più, e un esercizio escluso non torna.
            let mut b = with("strength_style", json!("barbell")); b["equipment_pref"] = json!({ "squat": "machines", "hpush": "machines", "vpush": "machines", "hinge": "machines", "hpull": "machines", "vpull": "machines" });
            assert!(first(&gen(b)).iter().all(|g| g != "Bilanciere"));
            let used = gen(with("strength_style", json!("barbell")))["days"][0]["exercises"][0]["exercise_id"].clone();
            let mut b = with("strength_style", json!("barbell")); b["exclude"] = json!([used]);
            assert!(gen(b)["days"].as_array().unwrap().iter().flat_map(|d| d["exercises"].as_array().unwrap()).all(|e| e["exercise_id"] != used));
        }}}
        // Con la massa la risposta non conta.
        let m = json!({ "goal": "Massa", "sessions": 3, "seed": 4 });
        let mut s = m.clone(); s["strength_style"] = json!("barbell");
        assert_eq!(gen(m), gen(s));
        assert!(dispatch(&c, "training.programs.generate", &json!({ "goal": "Forza", "strength_style": "boh" })).is_err());
    }

    #[test]
    fn dashboard_layout_and_session_options() {
        let c = demo();
        let d = call(&c, "dashboard.get", json!({ "date": "2026-12-04" }));
        assert_eq!(d["week"]["sets"]["done"], 45);
        assert_eq!(d["week"]["sets"]["goal"], 45);
        assert_eq!(d["habits"]["days"].as_array().unwrap().len(), 30);
        assert_eq!(d["habits"]["weighed_week"], 1);
        assert_eq!(d["workouts"].as_array().unwrap().len(), 3);
        assert!(d["weight"][4]["trend"].as_f64().unwrap() > 78.0);
        let t = call(&c, "layout.set", json!({ "group": "tiles", "items": [{ "id": "steps", "visible": false }, { "id": "boh" }, { "id": "muscles" }] }));
        assert_eq!((&t[0]["id"], &t[0]["visible"], &t[1]["id"]), (&json!("steps"), &json!(false), &json!("muscles")));
        assert_eq!(t.as_array().unwrap().len(), 7);
        assert_eq!(call(&c, "layout.reset", json!({ "group": "tiles" }))[0]["id"], "workouts");
        let w = call(&c, "workout.start", json!({ "program_day_id": 1 }));
        call(&c, "set.update", json!({ "id": w["exercises"][0]["sets"][0]["id"], "reps": 3, "rir": 0, "done": true }));
        call(&c, "workout.rename", json!({ "id": w["id"], "name": "Petto leggero" }));
        assert!(call(&c, "export.history", json!({ "format": "csv", "id": w["id"] }))["text"].as_str().unwrap().contains("Petto leggero"));
        call(&c, "workout.reset", json!({ "id": w["id"] }));
        let w = call(&c, "workout.active", json!({}));
        assert_eq!((&w["name"], &w["sets_done"], &w["exercises"][0]["sets"][0]["reps"]), (&json!("Petto leggero"), &json!(0), &json!(8)));
    }
}
