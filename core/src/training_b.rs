//! Estensione dell'area Allenamento per la sessione «Allenamento B» (programmi, esercizi, importazione, storico, muscoli, misure).
//! Qui si aggiungono comandi nuovi (raggiungibili come `training.<comando>`), tabelle (MIGRATIONS in coda) e test.
//! I comandi esistenti stanno in training.rs: la sessione «Allenamento B» può modificare in training.rs solo le
//! sezioni marcate «(Allenamento B)».
//!
//! Comandi di questo modulo:
//! - `exercises.facets` → { muscles: [{name,count}], equipment: [..], kinds: [..] }
//! - `exercises.browse {q?, muscle?, equipment?, kind?, unilateral?, only_gym?, custom?}` → righe snelle per l'elenco: { id, name, muscle, secondary, equipment, kind,
//!   unilateral, custom, last_used, rank (posto fra gli esercizi comuni o null), figure, exact }; senza `q` prima i comuni (in ordine di catalogo base), poi gli altri per nome
//! - `programs.gear` → [{ id, label, count, on }] attrezzi precisi per la scelta granulare (`on`: acceso in base alla palestra)
//! - `exercises.sessions {id}` → [{ workout_id, date, load_kg, reps, volume_kg, e1rm }] in ordine di data (una riga per seduta)
//! - `programs.duplicate {id}` → { id }
//! - `programs.reorder {id, day_ids}` → nuovo ordine dei giorni (tutti, riposi compresi)
//! - `programs.generate {goal, sessions, minutes?, muscles?, muscles_less?, only_gym?, gear? (elenco di attrezzi precisi, al posto di only_gym), split?, rep_scheme?, deload?, experience?}` → bozza di programma (non salvata)
//! - `programs.weeks {sets, reps_min, reps_max, rir, rep_scheme?, deload?}` → le quattro settimane di un esercizio
//! - `import.parse {format: csv|json|rows, text? | rows?, name?}` → anteprima con righe da correggere
//! - `import.commit {name, goal?, days, create_missing?, activate?}` → { id, created_exercises }
//! - `export.program {id, format: csv|json}` → { filename, mime, text }
//! - `export.history {format: csv|json}` → { filename, mime, text }
//! - `run.plan.get` → { sessions: [{id,name,target_m,target_s,note,done_count,last_done}], next_id, revision }
//! - `run.plan.save {sessions: [{id?, name, target_m?, target_s?, note?}], expected?}` (`expected` è la `revision` letta: se è cambiata, `changed`) → come `run.plan.get`; sostituisce il piano
//! - `run.history` → { runs: [{..,pace_s_per_km}], count, total_m, total_s, best_pace_s_per_km }
//! - `body.summary` → { weight: {latest, series, delta}, measures: [..] }

use crate::calc;
use crate::program::norm;
use crate::store::{i, opt_i, opt_s, rows, s};
use crate::{dispatch, Area, CoreError, CoreResult};
use rusqlite::Connection;
use serde_json::{json, Map, Value};

#[path = "exercise_figures.rs"]
pub mod figures;

pub const AREA: Area = Area {
    name: "training_b",
    migrations: &[r#"
ALTER TABLE program_days ADD COLUMN kind TEXT NOT NULL DEFAULT 'training';
ALTER TABLE workout_sets ADD COLUMN superset TEXT;
CREATE TABLE rest_done (id INTEGER PRIMARY KEY, program_day_id INTEGER NOT NULL REFERENCES program_days(id) ON DELETE CASCADE, at TEXT NOT NULL);
"#, r#"
CREATE TABLE run_plan (id INTEGER PRIMARY KEY, position INTEGER NOT NULL, name TEXT NOT NULL, target_m REAL, target_s INTEGER, note TEXT);
ALTER TABLE workouts ADD COLUMN run_plan_id INTEGER;
"#, r#"
ALTER TABLE programs ADD COLUMN rep_scheme TEXT NOT NULL DEFAULT 'fixed';
ALTER TABLE programs ADD COLUMN deload INTEGER NOT NULL DEFAULT 0;
ALTER TABLE workouts ADD COLUMN week INTEGER;
"#,
        // v4: chi ha scritto il programma (vuoto = la persona; altrimenti il client MCP) e stato di revisione.
        r#"
ALTER TABLE programs ADD COLUMN written_by TEXT;
ALTER TABLE programs ADD COLUMN review TEXT NOT NULL DEFAULT 'unreviewed';
"#],
    tables: &["rest_done", "run_plan"],
    handle,
    summary,
    seed_demo,
};

/// Comandi aggiuntivi. `training.<cmd>` arriva qui se training.rs non lo conosce.
pub fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        _ if cmd.starts_with("totals.") => crate::totals::training(conn, cmd, a),
        "exercises.facets" => facets(conn),
        "exercises.browse" => browse(conn, a),
        "programs.gear" => gear_list(conn),
        "exercises.sessions" => exercise_sessions(conn, i(a, "id")?),
        // { from?, to? } (date incluse) → gli esercizi fatti dalla persona, dal più eseguito: una riga per esercizio con le sue sedute.
        "exercises.mine" => my_exercises(conn, opt_s(a, "from"), opt_s(a, "to")),
        // { from?, to? } (date incluse) → le attività concluse con la loro area, dalla più recente, senza i tracciati.
        "history.brief" => brief(conn, opt_s(a, "from"), opt_s(a, "to")),
        "programs.duplicate" => duplicate_program(conn, i(a, "id")?),
        "programs.generate" => if a["smart"] == false { generate(conn, a) } else { crate::smart::generate(conn, a) },
        "programs.rotate" => crate::smart::rotate(conn, a),
        "exercises.rank" => crate::smart::rank(conn, a),
        "programs.weeks" => crate::program::weeks(a),
        "programs.apply" => crate::program::apply(conn, a),
        "programs.reorder" => crate::program::reorder(conn, a),
        "programs.reorder_exercises" => crate::program::reorder_exercises(conn, a),
        "programs.replace_exercise" => crate::program::replace_exercise(conn, a),
        // Segna fatto il giorno di riposo che viene prima della prossima seduta.
        "rest.done" => {
            let day = i(a, "program_day_id")?;
            let rest: bool = conn.query_row("SELECT EXISTS(SELECT 1 FROM program_days WHERE id = ?1 AND kind = 'rest')", [day], |r| r.get(0))?;
            if !rest {
                return Err(CoreError::new("invalid_argument", "Quel giorno non è un riposo."));
            }
            let at = chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string();
            conn.execute("INSERT INTO rest_done (program_day_id, at) VALUES (?1, ?2)", (day, at))?;
            Ok(json!({ "saved": true }))
        }
        "run.plan.get" => run_plan_get(conn),
        "run.plan.save" => run_plan_save(conn, a),
        "run.history" => run_history(conn),
        "import.parse" => import_parse(conn, a),
        "import.commit" => import_commit(conn, a),
        "export.program" => export_program(conn, a),
        "export.history" => export_history(conn, a),
        "body.summary" => body_summary(conn),
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: training.{cmd}"))),
    }
}

fn summary(_conn: &Connection, _date: &str) -> CoreResult<Value> {
    Ok(json!({}))
}

fn seed_demo(_conn: &Connection) -> CoreResult<()> {
    Ok(())
}

// ---------------------------------------------------------------------------------------------
// Corsa: piano (sedute in ordine, non legate a un giorno) e storico
// ---------------------------------------------------------------------------------------------

fn run_plan_get(conn: &Connection) -> CoreResult<Value> {
    let sessions = rows(conn,
        "SELECT p.id, p.name, p.target_m, p.target_s, p.note,
                (SELECT COUNT(*) FROM workouts w WHERE w.run_plan_id = p.id AND w.status = 'done') AS done_count,
                (SELECT MAX(w.started_at) FROM workouts w WHERE w.run_plan_id = p.id AND w.status = 'done') AS last_done
         FROM run_plan p ORDER BY p.position", [])?;
    let next = sessions.iter().find(|s| s["done_count"].as_i64() == Some(0)).map(|s| s["id"].clone()).unwrap_or(Value::Null);
    let revision = crate::plans::revision(&Value::Null, &json!(sessions));
    Ok(json!({ "sessions": sessions, "next_id": next, "revision": revision }))
}

fn run_plan_save(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let bad = |n: usize, what: &str| CoreError::new("invalid_argument", format!("Seduta {n}: {what}"));
    let list = a["sessions"].as_array().ok_or_else(|| CoreError::arg("sessions"))?;
    if list.len() > 100 {
        return Err(CoreError::new("invalid_argument", "Il piano ha al massimo 100 sedute."));
    }
    // Si controlla tutto prima di scrivere.
    let mut clean = Vec::new();
    for (k, s) in list.iter().enumerate() {
        let n = k + 1;
        let name = s["name"].as_str().unwrap_or("").trim().to_string();
        if name.is_empty() || name.chars().count() > 80 {
            return Err(bad(n, "il nome è obbligatorio, al massimo 80 caratteri."));
        }
        let target_m = match &s["target_m"] {
            Value::Null => None,
            v => Some(v.as_f64().filter(|m| (100.0..=100_000.0).contains(m)).ok_or_else(|| bad(n, "la distanza va da 0,1 a 100 km."))?),
        };
        let target_s = match &s["target_s"] {
            Value::Null => None,
            v => Some(v.as_i64().filter(|t| (60..=36_000).contains(t)).ok_or_else(|| bad(n, "la durata va da 1 a 600 minuti."))?),
        };
        let note = s["note"].as_str().map(str::trim).filter(|t| !t.is_empty()).map(str::to_string);
        // «Annulla» dopo aver tolto una seduta: le corse che le erano legate.
        let runs: Vec<i64> = s["runs"].as_array().into_iter().flatten().filter_map(Value::as_i64).collect();
        clean.push((s["id"].as_i64(), name, target_m, target_s, note, runs));
    }
    let tx = crate::store::begin(conn)?;
    crate::plans::unchanged(a, || Ok(run_plan_get(&tx)?["revision"].as_str().unwrap_or("").into()))?;
    let old: Vec<i64> = rows(&tx, "SELECT id FROM run_plan", [])?.iter().filter_map(|r| r["id"].as_i64()).collect();
    let mut kept = Vec::new();
    for (position, (id, name, target_m, target_s, note, runs)) in clean.into_iter().enumerate() {
        match id.filter(|id| old.contains(id) && !kept.contains(id)) {
            Some(id) => {
                tx.execute("UPDATE run_plan SET position = ?1, name = ?2, target_m = ?3, target_s = ?4, note = ?5 WHERE id = ?6",
                    (position as i64, name, target_m, target_s, note, id))?;
                kept.push(id);
            }
            None => {
                // Id nuovi sempre oltre quelli usati: le corse passate non si legano a una seduta diversa.
                let next: i64 = tx.query_row("SELECT 1 + MAX(COALESCE((SELECT MAX(id) FROM run_plan), 0), COALESCE((SELECT MAX(run_plan_id) FROM workouts), 0))", [], |r| r.get(0))?;
                tx.execute("INSERT INTO run_plan (id, position, name, target_m, target_s, note) VALUES (?1,?2,?3,?4,?5,?6)",
                    (next, position as i64, name, target_m, target_s, note))?;
                for run in runs {
                    tx.execute("UPDATE workouts SET run_plan_id = ?1 WHERE id = ?2 AND kind = 'run' AND run_plan_id IS NULL", (next, run))?;
                }
                kept.push(next);
            }
        }
    }
    for id in old.into_iter().filter(|id| !kept.contains(id)) {
        tx.execute("UPDATE workouts SET run_plan_id = NULL WHERE run_plan_id = ?1", [id])?;
        tx.execute("DELETE FROM run_plan WHERE id = ?1", [id])?;
    }
    tx.commit()?;
    run_plan_get(conn)
}

fn run_history(conn: &Connection) -> CoreResult<Value> {
    let mut runs = rows(conn, "SELECT id, name, started_at, duration_s, distance_m, run_plan_id FROM workouts WHERE kind = 'run' AND status = 'done' ORDER BY started_at DESC", [])?;
    let (mut total_m, mut total_s, mut best) = (0.0, 0i64, None::<f64>);
    for r in &mut runs {
        let (m, secs) = (r["distance_m"].as_f64().unwrap_or(0.0), r["duration_s"].as_i64().unwrap_or(0));
        total_m += m;
        total_s += secs;
        let pace = calc::pace_s_per_km(secs as f64, m);
        r["pace_s_per_km"] = json!(pace);
        // Il passo migliore conta solo le corse di almeno un chilometro.
        if m >= 1000.0 {
            if let Some(p) = json!(pace).as_f64() {
                best = Some(best.map_or(p, |b| b.min(p)));
            }
        }
    }
    Ok(json!({ "count": runs.len(), "total_m": total_m, "total_s": total_s, "best_pace_s_per_km": best, "runs": runs }))
}

// ---------------------------------------------------------------------------------------------
// Esercizi
// ---------------------------------------------------------------------------------------------

/// Codici del catalogo base (gli esercizi comuni), nell'ordine del file: il posto è il `rank`.
fn common_codes() -> &'static std::collections::HashMap<&'static str, usize> {
    static CODES: std::sync::OnceLock<std::collections::HashMap<&'static str, usize>> = std::sync::OnceLock::new();
    CODES.get_or_init(|| {
        include_str!("exercises_it.txt").lines()
            .filter(|l| !l.starts_with('#') && !l.starts_with('=') && !l.trim().is_empty())
            .filter_map(|l| l.split('|').next())
            .enumerate().map(|(k, c)| (c, k)).collect()
    })
}

/// Elenco snello per la ricerca: niente istruzioni né sinonimi (pesano 800 KB su 1.121 righe), con figura e posto fra i comuni.
fn browse(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let list = dispatch(conn, "training.exercises.list", a)?;
    let q = norm(&opt_s(a, "q").unwrap_or_default());
    let common = common_codes();
    let english = crate::training::english_names();
    let mut out: Vec<(u8, usize, usize, Value)> = Vec::new();
    for (pos, e) in list.as_array().cloned().unwrap_or_default().into_iter().enumerate() {
        let name = e["name"].as_str().unwrap_or("");
        let (figure, exact) = figures::figure_of(name, e["muscle"].as_str().unwrap_or(""), e["kind"].as_str().unwrap_or(""));
        let rank = e["code"].as_str().and_then(|c| common.get(c).copied());
        let en = norm(e["code"].as_str().and_then(|c| english.get(c)).unwrap_or(&""));
        // Con una ricerca conta prima la pertinenza (come in `exercises.list`), poi l'essere comune.
        let bucket = if q.is_empty() { 0 } else { crate::training::relevance(&norm(name), &q).min(crate::training::relevance(&en, &q)) };
        let item = json!({
            "id": e["id"], "name": e["name"], "muscle": e["muscle"], "secondary": e["secondary"], "equipment": e["equipment"], "kind": e["kind"],
            "unilateral": e["unilateral"], "custom": e["custom"], "last_used": e["last_used"], "rank": rank, "figure": figure, "exact": exact,
        });
        out.push((bucket, rank.map_or(usize::MAX, |r| r), pos, item));
    }
    // Con `like` l'ordine è già quello dei più simili.
    if opt_i(a, "like").is_none() { out.sort_by_key(|(b, r, p, _)| (*b, *r, *p)); }
    Ok(Value::Array(out.into_iter().map(|(_, _, _, v)| v).collect()))
}

/// Attrezzi precisi dell'archivio (con quanti esercizi li richiedono) e quali sono accesi di partenza:
/// gli accessori sono accesi se non dipendono da una categoria della palestra spenta.
fn gear_list(conn: &Connection) -> CoreResult<Value> {
    let all = rows(conn, "SELECT name, equipment FROM exercises", [])?;
    let off: Vec<String> = rows(conn, "SELECT name FROM gym_equipment WHERE available = 0", [])?
        .into_iter().filter_map(|r| r["name"].as_str().map(String::from)).collect();
    let category = |g: &str| match g {
        "Bilanciere" | "Barra EZ" | "Trap bar" => Some("Bilanciere"), "Manubri" => Some("Manubri"), "Kettlebell" => Some("Kettlebell"),
        "Cavi" => Some("Cavi"), "Macchine" | "Multipower" => Some("Macchina"), "Elastici" => Some("Elastici"), _ => None,
    };
    let mut counts: std::collections::HashMap<&str, i64> = std::collections::HashMap::new();
    for e in &all {
        for g in figures::gear_of(e["name"].as_str().unwrap_or(""), e["equipment"].as_str().unwrap_or("")) {
            *counts.entry(g).or_insert(0) += 1;
        }
    }
    Ok(Value::Array(figures::GEAR.iter().filter(|(id, _)| counts.contains_key(id)).map(|(id, label)| {
        let on = category(id).is_none_or(|c| !off.iter().any(|o| o == c));
        json!({ "id": id, "label": label, "count": counts[id], "on": on })
    }).collect()))
}

fn facets(conn: &Connection) -> CoreResult<Value> {
    let muscles = rows(conn, "SELECT muscle AS name, COUNT(*) AS count FROM exercises GROUP BY muscle ORDER BY muscle", [])?;
    let equipment = rows(conn, "SELECT DISTINCT equipment AS name FROM exercises ORDER BY equipment", [])?;
    let kinds = rows(conn, "SELECT DISTINCT kind AS name FROM exercises ORDER BY kind", [])?;
    let names = |v: Vec<Value>| v.into_iter().map(|r| r["name"].clone()).collect::<Vec<_>>();
    Ok(json!({ "muscles": muscles, "equipment": names(equipment), "kinds": names(kinds) }))
}

/// Per ogni seduta conclusa in cui l'esercizio è stato fatto: la serie col massimale stimato più alto.
fn exercise_sessions(conn: &Connection, id: i64) -> CoreResult<Value> {
    let sets = rows(
        conn,
        "SELECT w.id AS workout_id, substr(w.started_at,1,10) AS date, s.load_kg, s.reps, s.per_side
         FROM workout_sets s JOIN workouts w ON w.id = s.workout_id
         WHERE s.exercise_id = ?1 AND s.done = 1 AND s.set_type != 'warmup' AND w.status = 'done'
         ORDER BY w.started_at, s.set_index",
        [id],
    )?;
    let mut out: Vec<Value> = Vec::new();
    for st in sets {
        let (kg, reps) = (st["load_kg"].as_f64().unwrap_or(0.0), st["reps"].as_i64().unwrap_or(0));
        let vol = calc::set_volume(kg, reps, st["per_side"] == 1);
        let e = calc::estimated_1rm(kg, reps);
        let wid = st["workout_id"].clone();
        if let Some(last) = out.last_mut().filter(|l| l["workout_id"] == wid) {
            let v = last["volume_kg"].as_f64().unwrap_or(0.0) + vol;
            last["volume_kg"] = json!(v);
            if e > last["e1rm"].as_f64().unwrap_or(0.0) {
                last["e1rm"] = json!(e);
                last["load_kg"] = json!(kg);
                last["reps"] = json!(reps);
            }
        } else {
            out.push(json!({ "workout_id": wid, "date": st["date"], "load_kg": kg, "reps": reps, "volume_kg": vol, "e1rm": e }));
        }
    }
    // I giorni di cui si conosce solo il totale: carico più alto dichiarato, mai una serie o un massimale stimato.
    for p in crate::totals::points(conn, Some(id), None, None)? {
        out.push(json!({ "workout_id": null, "date": p["date"], "load_kg": p["max_kg"], "reps": null, "volume_kg": p["volume_kg"], "e1rm": null, "imported": true, "source": p["source"] }));
    }
    out.sort_by(|a, b| a["date"].as_str().cmp(&b["date"].as_str()));
    Ok(json!(out))
}

/// Le attività concluse nel periodo con l'area a cui appartengono: `strength`, `cardio`, `sports` (gli sport con un nome scritto dalla
/// persona), `intervals` (i timer), `mobility`. Volume in kg e distanza in metri restano separati: non si sommano mai.
fn brief(conn: &Connection, from: Option<String>, to: Option<String>) -> CoreResult<Value> {
    for d in [&from, &to].into_iter().flatten() {
        crate::progress::date(d)?;
    }
    Ok(json!(rows(conn, "SELECT w.id, w.name, w.kind, w.started_at, w.duration_s, w.distance_m, w.program_day_id, w.route IS NOT NULL AS has_route,
            CASE WHEN w.kind = 'run' THEN 'run' WHEN w.kind = 'cardio' THEN COALESCE(w.sport, 'other') END AS sport,
            CASE WHEN w.kind = 'run' THEN 'cardio' WHEN w.kind = 'cardio' THEN CASE WHEN COALESCE(w.sport, 'other') = 'other' THEN 'sports' ELSE 'cardio' END
                 WHEN w.kind = 'timer' THEN 'intervals' WHEN w.kind = 'stretch' THEN 'mobility' ELSE 'strength' END AS area,
            COALESCE(t.sets, 0) AS sets, COALESCE(t.volume_kg, 0) AS volume_kg
        FROM workouts w LEFT JOIN (SELECT workout_id, COUNT(*) AS sets, SUM(COALESCE(load_kg, 0) * COALESCE(reps, 0) * (1 + per_side)) AS volume_kg
            FROM workout_sets WHERE done = 1 AND set_type != 'warmup' GROUP BY workout_id) t ON t.workout_id = w.id
        WHERE w.status = 'done' AND (?1 IS NULL OR substr(w.started_at,1,10) >= ?1) AND (?2 IS NULL OR substr(w.started_at,1,10) <= ?2)
        ORDER BY w.started_at DESC, w.id DESC", (from, to))?))
}

/// Tutti gli esercizi fatti nel periodo, in una lettura sola. Si contano le sedute concluse con almeno una serie di lavoro fatta;
/// il riscaldamento non conta. `points`: una voce per seduta, in ordine di tempo, con la serie migliore, il volume e le ripetizioni.
/// Senza carico (corpo libero) la serie migliore è quella con più ripetizioni, e massimale stimato e volume sono null.
fn my_exercises(conn: &Connection, from: Option<String>, to: Option<String>) -> CoreResult<Value> {
    for d in [&from, &to].into_iter().flatten() {
        crate::progress::date(d)?;
    }
    let sets = rows(conn, "SELECT e.id, e.name, e.code, e.muscle, e.equipment, e.custom, w.id AS workout_id, substr(w.started_at,1,10) AS date, s.load_kg, s.reps, s.per_side
         FROM workout_sets s JOIN workouts w ON w.id = s.workout_id JOIN exercises e ON e.id = s.exercise_id
         WHERE s.done = 1 AND s.set_type != 'warmup' AND w.status = 'done' AND (?1 IS NULL OR substr(w.started_at,1,10) >= ?1) AND (?2 IS NULL OR substr(w.started_at,1,10) <= ?2)
         ORDER BY e.id, w.started_at, w.id, s.set_index", (&from, &to))?;
    let mut out: Vec<Value> = Vec::new();
    for st in sets {
        let (kg, reps, both) = (st["load_kg"].as_f64().unwrap_or(0.0), st["reps"].as_i64().unwrap_or(0), st["per_side"] == 1);
        let loaded = kg > 0.0;
        let (vol, e) = (calc::set_volume(kg, reps, both), calc::estimated_1rm(kg, reps));
        if out.last().is_none_or(|l| l["id"] != st["id"]) {
            out.push(json!({ "id": st["id"], "name": st["name"], "code": st["code"], "muscle": st["muscle"], "equipment": st["equipment"], "custom": st["custom"], "points": [] }));
        }
        let Some(points) = out.last_mut().and_then(|x| x["points"].as_array_mut()) else { continue };
        match points.last_mut().filter(|p| p["workout_id"] == st["workout_id"]) {
            Some(p) => {
                p["sets"] = json!(p["sets"].as_i64().unwrap_or(0) + 1);
                p["reps_total"] = json!(p["reps_total"].as_i64().unwrap_or(0) + reps);
                if loaded {
                    p["volume_kg"] = json!(p["volume_kg"].as_f64().unwrap_or(0.0) + vol);
                }
                let better = if loaded { e > p["e1rm"].as_f64().unwrap_or(0.0) } else { p["e1rm"].is_null() && reps > p["reps"].as_i64().unwrap_or(0) };
                if better {
                    (p["load_kg"], p["reps"], p["per_side"], p["e1rm"]) = (json!(kg), json!(reps), json!(both), json!(loaded.then_some(e)));
                }
            }
            None => points.push(json!({ "workout_id": st["workout_id"], "date": st["date"], "load_kg": kg, "reps": reps, "per_side": both, "sets": 1, "reps_total": reps,
                "volume_kg": loaded.then_some(vol), "e1rm": loaded.then_some(e) })),
        }
    }
    // I totali importati e collegati sono punti del loro giorno: niente serie migliore né massimale stimato.
    for p in crate::totals::points(conn, None, from.as_deref(), to.as_deref())? {
        let at = match out.iter().position(|x| x["id"] == p["exercise_id"]) {
            Some(n) => n,
            None => {
                let mut e = crate::store::row(conn, "SELECT id, name, code, muscle, equipment, custom FROM exercises WHERE id = ?1", [p["exercise_id"].as_i64()], "esercizio")?;
                e["points"] = json!([]);
                out.push(e);
                out.len() - 1
            }
        };
        if let Some(points) = out[at]["points"].as_array_mut() {
            points.push(json!({ "workout_id": null, "date": p["date"], "load_kg": p["max_kg"], "reps": null, "per_side": false, "sets": p["sets"], "reps_total": p["reps"],
                "volume_kg": p["volume_kg"], "e1rm": null, "seconds": p["seconds"], "imported": true, "source": p["source"] }));
            points.sort_by(|a, b| a["date"].as_str().cmp(&b["date"].as_str()));
        }
    }
    for x in &mut out {
        let p = x["points"].as_array().cloned().unwrap_or_default();
        x["sessions"] = json!(p.len());
        x["last"] = json!(p.last());
    }
    let volume = |x: &Value| x["points"].as_array().map_or(0.0, |p| p.iter().filter_map(|s| s["volume_kg"].as_f64()).sum::<f64>());
    // Dal più eseguito; a parità, quello con più volume nel periodo, poi il più recente, poi per nome.
    out.sort_by(|a, b| b["sessions"].as_u64().cmp(&a["sessions"].as_u64())
        .then_with(|| volume(b).total_cmp(&volume(a)))
        .then_with(|| b["last"]["date"].as_str().cmp(&a["last"]["date"].as_str()))
        .then_with(|| a["name"].as_str().cmp(&b["name"].as_str())));
    Ok(json!(out))
}

// ---------------------------------------------------------------------------------------------
// Programmi
// ---------------------------------------------------------------------------------------------

fn duplicate_program(conn: &Connection, id: i64) -> CoreResult<Value> {
    let p = dispatch(conn, "training.programs.get", &json!({ "id": id }))?;
    let days: Vec<Value> = p["days"].as_array().cloned().unwrap_or_default().iter().map(|d| {
        json!({ "name": d["name"], "kind": d["kind"], "gym": d["gym"], "weekdays": d["weekdays"], "exercises": d["exercises"].as_array().cloned().unwrap_or_default() })
    }).collect();
    let name = format!("{} (copia)", p["name"].as_str().unwrap_or("Scheda"));
    dispatch(conn, "training.programs.save", &json!({
        "name": name, "goal": p["goal"], "days_per_week": p["days_per_week"], "minutes": p["minutes"], "days": days,
        "rep_scheme": p["rep_scheme"], "deload": p["deload"] == 1,
        "cycles": p["cycles"], "deload_at": p["deload_at"], "rir_weeks": p["rir_weeks"], "rir_sets": p["rir_sets"], "color": p["color"], "icon": p["icon"]
    }))
}

/// Luoghi di un giorno: ogni voce è (muscolo del catalogo, è un esercizio multiarticolare).
type Slot = (&'static str, bool);

fn day_template(kind: &str) -> Vec<Slot> {
    match kind {
        "Spinta" => vec![("Petto", true), ("Spalle", true), ("Petto", false), ("Tricipiti", false), ("Spalle", false), ("Tricipiti", false)],
        "Tirata" => vec![("Schiena", true), ("Schiena", true), ("Schiena", false), ("Bicipiti", false), ("Spalle", false), ("Bicipiti", false)],
        "Gambe" => vec![("Quadricipiti", true), ("Femorali", true), ("Quadricipiti", true), ("Glutei", false), ("Femorali", false), ("Addome", false)],
        "Superiore" => vec![("Petto", true), ("Schiena", true), ("Spalle", true), ("Schiena", false), ("Bicipiti", false), ("Tricipiti", false)],
        "Inferiore" => vec![("Quadricipiti", true), ("Femorali", true), ("Glutei", false), ("Quadricipiti", false), ("Addome", false)],
        _ => vec![("Quadricipiti", true), ("Petto", true), ("Schiena", true), ("Spalle", false), ("Femorali", false), ("Addome", false)], // Corpo intero
    }
}

fn split_for(sessions: i64) -> Vec<(&'static str, &'static str)> {
    // (nome del giorno, modello)
    match sessions {
        ..=1 => vec![("Corpo intero", "Corpo intero")],
        2 => vec![("Corpo intero A", "Corpo intero"), ("Corpo intero B", "Corpo intero")],
        3 => vec![("Spinta A", "Spinta"), ("Tirata A", "Tirata"), ("Gambe A", "Gambe")],
        4 => vec![("Superiore A", "Superiore"), ("Inferiore A", "Inferiore"), ("Superiore B", "Superiore"), ("Inferiore B", "Inferiore")],
        5 => vec![("Spinta A", "Spinta"), ("Tirata A", "Tirata"), ("Gambe A", "Gambe"), ("Spinta B", "Spinta"), ("Tirata B", "Tirata")],
        6 => vec![("Spinta A", "Spinta"), ("Tirata A", "Tirata"), ("Gambe A", "Gambe"), ("Spinta B", "Spinta"), ("Tirata B", "Tirata"), ("Gambe B", "Gambe")],
        _ => vec![("Spinta A", "Spinta"), ("Tirata A", "Tirata"), ("Gambe A", "Gambe"), ("Spinta B", "Spinta"), ("Tirata B", "Tirata"), ("Gambe B", "Gambe"), ("Addome e mobilità", "Corpo intero")],
    }
}

/// «Gambe» e «Braccia» nell'interfaccia sono gruppi di muscoli del catalogo.
fn expand_muscle(m: &str) -> Vec<&str> {
    match m {
        "Gambe" => vec!["Quadricipiti", "Femorali", "Glutei", "Polpacci"],
        "Braccia" => vec!["Bicipiti", "Tricipiti"],
        other => vec![other],
    }
}

/// Divisione scelta: giorni (nome, modello). «auto» è quella consigliata per il numero di sedute.
fn split_days(split: &str, sessions: i64) -> CoreResult<Vec<(String, &'static str)>> {
    // Elenchi e non rami di `match`: il test dell'MCP legge i rami come nomi di comando.
    if split == "auto" {
        return Ok(split_for(sessions).into_iter().map(|(n, t)| (n.to_string(), t)).collect());
    }
    const SPLITS: [(&str, &[&str]); 3] = [("full_body", &["Corpo intero"]), ("upper_lower", &["Superiore", "Inferiore"]), ("ppl", &["Spinta", "Tirata", "Gambe"])];
    let Some((_, cycle)) = SPLITS.iter().find(|s| s.0 == split) else { return Err(CoreError::arg("split")) };
    Ok((0..sessions as usize).map(|k| {
        let kind = cycle[k % cycle.len()];
        let letter = (b'A' + (k / cycle.len()) as u8) as char;
        (if sessions == 1 { kind.to_string() } else { format!("{kind} {letter}") }, kind)
    }).collect())
}

fn generate(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let goal = opt_s(a, "goal").unwrap_or_else(|| "Massa".into());
    let sessions = opt_i(a, "sessions").unwrap_or(3).clamp(1, 7);
    let minutes = opt_i(a, "minutes").unwrap_or(60).clamp(20, 120);
    let only_gym = a["only_gym"].as_bool().unwrap_or(true);
    let split = opt_s(a, "split").unwrap_or_else(|| "auto".into());
    let scheme = opt_s(a, "rep_scheme").unwrap_or_else(|| "fixed".into());
    if !crate::program::SCHEMES.contains(&scheme.as_str()) {
        return Err(CoreError::arg("rep_scheme"));
    }
    let deload = a["deload"].as_bool().unwrap_or(false);
    // Esperienza (DA CONFERMARE): principiante una serie in meno e 3 di riserva, avanzato una in più.
    const LEVELS: [(&str, i64, i64); 3] = [("beginner", -1, 3), ("intermediate", 0, 2), ("advanced", 1, 2)];
    let level = opt_s(a, "experience").unwrap_or_else(|| "intermediate".into());
    let Some(&(_, extra, rir)) = LEVELS.iter().find(|l| l.0 == level) else { return Err(CoreError::arg("experience")) };
    if a["muscles"].as_array().is_some_and(|m| m.len() > 5) {
        return Err(CoreError::new("invalid_argument", "Al massimo 5 muscoli da curare di più."));
    }
    let priority: Vec<String> = a["muscles"].as_array().map(|v| v.iter().filter_map(Value::as_str).flat_map(|m| expand_muscle(m).into_iter().map(String::from)).collect()).unwrap_or_default();

    let less: Vec<String> = a["muscles_less"].as_array().map(|v| v.iter().filter_map(Value::as_str).flat_map(|m| expand_muscle(m).into_iter().map(String::from)).collect()).unwrap_or_default();
    if priority.iter().any(|m| less.contains(m)) {
        return Err(CoreError::new("invalid_argument", "Un muscolo non può essere da curare di più e di meno insieme."));
    }

    let base_sets: i64 = if goal == "Forza" { 4 } else { 3 };
    let n_ex = ((minutes - 5) / (base_sets * 2)).clamp(3, 6) as usize;

    let catalog = dispatch(conn, "training.exercises.list", &json!({ "only_gym": only_gym && !a["gear"].is_array() }))?;
    let mut catalog = catalog.as_array().cloned().unwrap_or_default();
    // Scelta granulare: restano gli esercizi i cui attrezzi sono tutti fra quelli scelti (il corpo libero senza attrezzi c'è sempre).
    if let Some(gear) = a["gear"].as_array() {
        let have: Vec<&str> = gear.iter().filter_map(Value::as_str).collect();
        catalog.retain(|e| figures::gear_of(e["name"].as_str().unwrap_or(""), e["equipment"].as_str().unwrap_or("")).iter().all(|g| have.contains(g)));
    }
    let mut used: Vec<i64> = Vec::new();
    let mut warnings: Vec<String> = Vec::new();
    let mut days: Vec<Value> = Vec::new();

    for (day_name, tpl) in split_days(&split, sessions)? {
        let mut slots = day_template(tpl);
        slots.truncate(n_ex);
        let mut exs: Vec<Value> = Vec::new();
        for (muscle, compound) in slots {
            let pick = catalog.iter()
                .filter(|e| e["muscle"] == muscle && e["kind"] == "strength" && !used_in_day(&exs, e["id"].as_i64().unwrap_or(0)))
                .min_by_key(|e| {
                    let id = e["id"].as_i64().unwrap_or(0);
                    let bar = if goal == "Forza" && e["equipment"] == "Bilanciere" { 0 } else { 1 };
                    (used.contains(&id) as i32, if compound { bar } else { 0 }, id)
                });
            let Some(e) = pick else {
                let w = format!("Nessun esercizio per «{muscle}» con l'attrezzatura scelta.");
                if !warnings.contains(&w) { warnings.push(w); }
                continue;
            };
            let id = e["id"].as_i64().unwrap_or(0);
            used.push(id);
            let prio = priority.iter().any(|m| m == muscle);
            let fewer = less.iter().any(|m| m == muscle) as i64;
            let sets = (if compound { base_sets } else { 3 } + prio as i64 - fewer + extra).clamp(2, 5);
            let (rmin, rmax, rest) = match (goal.as_str(), compound) {
                ("Forza", true) => (4, 6, 150),
                ("Forza", false) => (8, 10, 90),
                ("Entrambi", true) => (5, 8, 120),
                ("Entrambi", false) => (10, 12, 75),
                (_, true) => (8, 10, 120),
                (_, false) => (12, 15, 60),
            };
            let load: Option<f64> = conn.query_row(
                "SELECT s.load_kg FROM workout_sets s JOIN workouts w ON w.id = s.workout_id WHERE s.exercise_id = ?1 AND s.done = 1 AND s.set_type != 'warmup' AND w.status = 'done'
                 ORDER BY w.started_at DESC, s.set_index DESC LIMIT 1", [id], |r| r.get(0)).ok().flatten();
            exs.push(json!({ "exercise_id": id, "name": e["name"], "short": e["short"], "muscle": muscle, "sets": sets,
                             "reps_min": rmin, "reps_max": rmax, "rir": rir, "load_kg": load, "rest_s": rest }));
        }
        let total: i64 = exs.iter().map(|e| e["sets"].as_i64().unwrap_or(0)).sum();
        let minutes_est = crate::program::estimate_minutes(&exs);
        days.push(json!({ "name": day_name, "exercises": exs, "total_sets": total, "estimated_min": minutes_est }));
    }
    if days.iter().all(|d| d["exercises"].as_array().map(|v| v.is_empty()).unwrap_or(true)) {
        return Err(CoreError::new("empty_catalog", "Non ci sono esercizi per l'attrezzatura scelta: controlla «La mia palestra»."));
    }
    let goal_word = match goal.as_str() { "Forza" => "forza", "Entrambi" => "massa e forza", _ => "massa" };
    Ok(json!({
        "name": format!("Scheda {goal_word} · {sessions} sedute"), "goal": goal, "days_per_week": sessions, "minutes": minutes,
        "days": days, "warnings": warnings, "rep_scheme": scheme, "deload": deload,
    }))
}

fn used_in_day(exs: &[Value], id: i64) -> bool {
    exs.iter().any(|e| e["exercise_id"].as_i64() == Some(id))
}

// ---------------------------------------------------------------------------------------------
// Importazione ed esportazione
// ---------------------------------------------------------------------------------------------

/// Legge un CSV (delimitatore `;`, `,` o tabulazione, virgolette, BOM) come righe di celle.
fn csv_rows(text: &str) -> Vec<Vec<String>> {
    let text = text.trim_start_matches('\u{feff}');
    let first = text.lines().next().unwrap_or("");
    let delim = [';', '\t', ','].into_iter().max_by_key(|d| first.matches(*d).count()).filter(|d| first.contains(*d)).unwrap_or(',');
    let mut out: Vec<Vec<String>> = Vec::new();
    let (mut cur, mut field, mut quoted) = (Vec::<String>::new(), String::new(), false);
    let mut chars = text.chars().peekable();
    while let Some(c) = chars.next() {
        if quoted {
            if c == '"' {
                if chars.peek() == Some(&'"') { field.push('"'); chars.next(); } else { quoted = false; }
            } else { field.push(c); }
        } else if c == '"' {
            quoted = true;
        } else if c == delim {
            cur.push(std::mem::take(&mut field));
        } else if c == '\n' || c == '\r' {
            if c == '\r' && chars.peek() == Some(&'\n') { chars.next(); }
            cur.push(std::mem::take(&mut field));
            if cur.iter().any(|c| !c.trim().is_empty()) { out.push(std::mem::take(&mut cur)); } else { cur.clear(); }
        } else { field.push(c); }
    }
    cur.push(field);
    if cur.iter().any(|c| !c.trim().is_empty()) { out.push(cur); }
    out
}

fn column(header: &[String], names: &[&str]) -> Option<usize> {
    header.iter().position(|h| names.contains(&norm(h).as_str()))
}

fn parse_num(t: &str) -> Option<f64> {
    let t = t.trim().trim_end_matches("kg").trim().replace(',', ".");
    if t.is_empty() { None } else { t.parse().ok() }
}

/// «4» e «4.0» sì, «3.9» no: una parte di serie non esiste.
fn whole(t: &str) -> Option<i64> {
    t.trim().parse::<f64>().ok().filter(|v| v.fract() == 0.0).map(|v| v as i64)
}

/// «8», «8-10», «8–10» → (min, max).
fn parse_reps(t: &str) -> Option<(i64, i64)> {
    let t = t.trim().replace(['–', '—'], "-");
    let mut it = t.splitn(2, '-');
    let lo: i64 = it.next()?.trim().parse().ok()?;
    let hi: i64 = match it.next() { Some(h) => h.trim().parse().ok()?, None => lo };
    (lo >= 1 && hi >= lo && hi <= 100).then_some((lo, hi))
}

/// «90», «90 s», «1:30», «2 min» → secondi.
fn parse_rest(t: &str) -> Option<i64> {
    let t = t.trim().to_lowercase();
    if let Some((m, s_)) = t.split_once(':') { return Some(m.trim().parse::<i64>().ok()? * 60 + s_.trim().parse::<i64>().ok()?); }
    if let Some(m) = t.strip_suffix("min").or_else(|| t.strip_suffix('m')) { return Some((parse_num(m)? * 60.0).round() as i64); }
    let n = t.trim_end_matches('s').trim();
    n.parse::<f64>().ok().map(|v| v.round() as i64).filter(|v| *v >= 0)
}

struct Catalog(Vec<Value>);

impl Catalog {
    fn find(&self, name: &str) -> Option<&Value> {
        let n = norm(name);
        self.0.iter().find(|e| norm(e["name"].as_str().unwrap_or("")) == n)
    }
    fn suggest(&self, name: &str) -> Vec<Value> {
        let n = norm(name);
        let words: Vec<&str> = n.split(' ').filter(|w| w.len() >= 4).collect();
        let mut scored: Vec<(usize, &Value)> = self.0.iter().filter_map(|e| {
            let en = norm(e["name"].as_str().unwrap_or(""));
            let score = words.iter().filter(|w| en.contains(*w)).count() + (en.contains(&n) || n.contains(&en)) as usize * 2;
            (score > 0).then_some((score, e))
        }).collect();
        scored.sort_by_key(|x| std::cmp::Reverse(x.0));
        scored.into_iter().take(3).map(|(_, e)| json!({ "id": e["id"], "name": e["name"] })).collect()
    }
}

/// Una riga di programma ancora da risolvere.
#[allow(clippy::too_many_arguments)]
fn raw_row(line: usize, day: &str, name: &str, sets: Option<i64>, reps: Option<(i64, i64)>, rir: Option<i64>, load: Option<f64>, rest: Option<i64>, mut errors: Vec<String>, cat: &Catalog) -> (String, Value) {
    let found = cat.find(name);
    // Un numero che non si legge non diventa un altro: la riga si corregge o si salta. L'esercizio fuori catalogo invece si può creare.
    let blocked = !errors.is_empty() || sets.is_none() || reps.is_none();
    if name.trim().is_empty() { errors.push("Esercizio mancante".into()); }
    else if found.is_none() { errors.push("Esercizio non in catalogo".into()); }
    if sets.is_none() { errors.push("Serie non valide".into()); }
    if reps.is_none() { errors.push("Ripetizioni non valide".into()); }
    let (rmin, rmax) = reps.unwrap_or((8, 8));
    let suggestions = if found.is_none() && !name.trim().is_empty() { cat.suggest(name) } else { vec![] };
    let mut out = json!({
        "line": line, "exercise_name": name.trim(), "exercise_id": found.map(|e| e["id"].clone()), "suggestions": suggestions,
        "sets": sets.unwrap_or(3), "reps_min": rmin, "reps_max": rmax, "rir": rir.unwrap_or(2), "load_kg": load, "rest_s": rest.unwrap_or(120),
        "errors": errors, "ok": errors.is_empty(),
    });
    if blocked { out["blocked"] = json!(true); }
    (day.to_string(), out)
}

/// Andamento del programma: le chiavi che un'importazione porta con sé.
const PLAN_KEYS: [&str; 6] = ["rep_scheme", "deload", "deload_at", "cycles", "rir_weeks", "rir_sets"];
/// Durata e aspetto della scheda: stanno nel JSON. Un valore che la scheda non ammette si lascia fuori, non ferma l'importazione.
const LOOK_KEYS: [&str; 3] = ["minutes", "color", "icon"];
fn look(key: &str, v: &Value) -> bool {
    if key == "minutes" {
        return v.as_i64().is_some_and(|m| (10..=300).contains(&m));
    }
    let known: &[&str] = if key == "color" { &crate::program::COLORS[..] } else { &crate::program::ICONS[..] };
    v.as_str().is_some_and(|x| known.contains(&x))
}

/// Esportazione di MacroFactor (foglio «Training Programs»), dalla descrizione del suo formato: intestazioni
/// `Program`, `Cycles`, `Deload`; blocchi `Cycle N`; giorni `Workout X @ Palestra` o `Rest`; colonne `Set N Rep Range` e `Set N RIR`.
/// Il primo ciclo diventa la base dell'esercizio, gli altri diventano `weeks`.
fn macrofactor(table: &[Vec<String>], cat: &Catalog) -> CoreResult<Value> {
    type Sets = Vec<(Option<(i64, i64)>, Option<i64>)>;
    struct Row { line: usize, name: String, sets: Sets }
    struct Day { name: String, rest: bool, rows: Vec<Row> }
    // «Cycles: 7» oppure «Cycles» con il valore nella cella dopo.
    let labelled = |r: &[String], key: &str| -> Option<String> {
        let k = r.iter().position(|c| !c.trim().is_empty())?;
        let (l, v) = r[k].split_once(':').unwrap_or((r[k].as_str(), ""));
        if norm(l) != key { return None; }
        Some(v.trim().to_string()).filter(|v| !v.is_empty()).or_else(|| r[k + 1..].iter().map(|c| c.trim().to_string()).find(|c| !c.is_empty()))
    };
    // «Set 2 Rep Range» → (2, true); «Set 2 RIR» → (2, false).
    let head = |c: &str| -> Option<(usize, bool)> {
        let n = norm(c);
        let (num, what) = n.strip_prefix("set ")?.split_once(' ')?;
        Some((num.parse().ok().filter(|n| (1..=20).contains(n))?, match what { "rep range" | "reps" => true, "rir" => false, _ => return None }))
    };
    let (mut name, mut cycles, mut deload) = (None, None, String::new());
    let mut blocks: Vec<(i64, Vec<Day>)> = Vec::new();
    let mut cols: Vec<(usize, usize, bool)> = Vec::new(); // (colonna, serie, è il range)
    let mut ex_col = 0;
    for (n, r) in table.iter().enumerate() {
        let Some(first) = r.iter().position(|c| !c.trim().is_empty()) else { continue };
        let text = r[first].trim();
        let low = norm(text);
        if blocks.is_empty() {
            if let Some(v) = labelled(r, "program") { name = Some(v); continue; }
            if let Some(v) = labelled(r, "cycles") { cycles = whole(&v); continue; }
            if let Some(v) = labelled(r, "deload") { deload = norm(&v); continue; }
        }
        if let Some(w) = low.strip_prefix("cycle ").and_then(|t| t.split(' ').next()?.parse::<i64>().ok()) {
            blocks.push((w, Vec::new()));
        }
        let heads: Vec<(usize, usize, bool)> = r.iter().enumerate().filter_map(|(k, c)| head(c).map(|(s, range)| (k, s, range))).collect();
        let is_head = !heads.is_empty();
        if is_head {
            let before = heads[0].0;
            ex_col = r[..before].iter().position(|c| ["exercise", "exercise name", "esercizio"].contains(&norm(c).as_str())).unwrap_or(first.min(before));
            cols = heads;
        }
        // Anche a destra di «Cycle N», o sulla riga delle intestazioni, può esserci il giorno.
        let label = r.iter().map(|c| c.trim()).find(|c| { let l = norm(c); l == "rest" || l == "rest day" || l.starts_with("workout ") || (c.contains(" @ ") && head(c).is_none()) });
        if let (Some(l), Some((_, days))) = (label, blocks.last_mut()) {
            let rest = norm(l).starts_with("rest");
            days.push(Day { name: if rest { "Riposo".into() } else { l.split(" @ ").next().unwrap_or(l).trim().to_string() }, rest, rows: Vec::new() });
            continue;
        }
        if is_head || low.starts_with("cycle ") { continue; }
        let Some(day) = blocks.last_mut().and_then(|b| b.1.last_mut()).filter(|d| !d.rest) else { continue };
        let ex = r.get(ex_col).map(|c| c.trim()).unwrap_or("");
        if ex.is_empty() || cols.is_empty() { continue; }
        let cell = |s: usize, range: bool| cols.iter().find(|c| c.1 == s && c.2 == range).and_then(|c| r.get(c.0)).map(|c| c.trim()).unwrap_or("");
        let count = cols.iter().map(|c| c.1).filter(|s| !cell(*s, true).is_empty() || !cell(*s, false).is_empty()).max().unwrap_or(0);
        let sets = (1..=count).map(|s| (parse_reps(cell(s, true)), whole(cell(s, false)).filter(|v| (0..=10).contains(v)))).collect();
        day.rows.push(Row { line: n + 1, name: ex.to_string(), sets });
    }
    let total = cycles.unwrap_or_else(|| blocks.iter().map(|b| b.0).max().unwrap_or(0));
    if !(1..=12).contains(&total) || blocks.is_empty() || blocks.iter().any(|b| !(1..=total).contains(&b.0)) {
        return Err(CoreError::new("format", "Il file sembra di MacroFactor, ma i blocchi «Cycle N» mancano o non corrispondono a «Cycles»."));
    }
    blocks.sort_by_key(|b| b.0);
    if blocks.windows(2).any(|w| w[0].0 == w[1].0) {
        return Err(CoreError::new("format", "Nel file un ciclo compare due volte."));
    }
    let light = if deload.contains("first") { 1 } else if deload.contains("last") { total } else { 0 };
    let shape: Vec<bool> = blocks[0].1.iter().map(|d| d.rest).collect();
    if blocks.iter().any(|b| b.1.iter().map(|d| d.rest).ne(shape.iter().copied())) {
        return Err(CoreError::new("format", "I cicli del file non hanno gli stessi giorni, nello stesso ordine."));
    }
    let mut out = Vec::new();
    let mut names: Vec<String> = Vec::new();
    for (di, d) in blocks[0].1.iter().enumerate() {
        if d.rest { out.push(json!({ "name": d.name, "kind": "rest", "exercises": [] })); continue; }
        let mut dname = d.name.clone();
        while names.contains(&dname) { dname.push_str(" (2)"); }
        names.push(dname.clone());
        // Gli esercizi del giorno in tutti i cicli, nell'ordine in cui compaiono: (nome, k-esima volta).
        let mut keys: Vec<(String, usize)> = Vec::new();
        for b in &blocks {
            for (k, r) in b.1[di].rows.iter().enumerate() {
                let slot = b.1[di].rows[..k].iter().filter(|x| norm(&x.name) == norm(&r.name)).count();
                if !keys.iter().any(|(n, s)| norm(n) == norm(&r.name) && *s == slot) { keys.push((r.name.clone(), slot)); }
            }
        }
        let mut exercises = Vec::new();
        for (ename, slot) in keys {
            let at: Vec<(i64, Option<&Row>)> = blocks.iter().map(|b| (b.0, b.1[di].rows.iter().filter(|r| norm(&r.name) == norm(&ename)).nth(slot))).collect();
            let list = |s: &Sets| -> Vec<Value> { s.iter().map(|(r, rir)| {
                let mut o = json!({});
                if let Some((lo, hi)) = r { o["reps_min"] = json!(lo); o["reps_max"] = json!(hi); }
                if let Some(x) = rir { o["rir"] = json!(x); }
                o
            }).collect() };
            let mut errors: Vec<String> = Vec::new();
            for (w, row) in &at {
                match row {
                    None => errors.push(format!("Manca nel ciclo {w}")),
                    Some(r) if r.sets.is_empty() || r.sets.iter().any(|s| s.0.is_none() || s.1.is_none()) => errors.push(format!("Ciclo {w}: ripetizioni o RIR non leggibili")),
                    _ => {}
                }
            }
            for w in (1..=total).filter(|w| !at.iter().any(|x| x.0 == *w)) { errors.push(format!("Manca il ciclo {w}")); }
            let Some((_, Some(base))) = at.iter().find(|x| x.1.is_some()) else { continue };
            let rirs = |s: &Sets| s.iter().map(|x| x.1).collect::<Vec<_>>();
            let mut weeks = Vec::new();
            for (w, row) in &at {
                let Some(r) = row else { continue };
                if r.sets == base.sets && *w != light { continue; }
                let one = r.sets.first().and_then(|s| s.0).filter(|x| r.sets.iter().all(|s| s.0 == Some(*x)));
                let mut o = match one {
                    Some((lo, hi)) if rirs(&r.sets) == rirs(&base.sets) => json!({ "week": w, "reps_min": lo, "reps_max": hi }),
                    _ => json!({ "week": w, "set_list": list(&r.sets) }),
                };
                // Il file dice già che cosa si fa nella settimana di scarico.
                if *w == light { o["deload"] = json!("override"); }
                weeks.push(o);
            }
            let reps = base.sets.first().and_then(|s| s.0);
            let (_, mut e) = raw_row(base.line, "", &ename, Some(base.sets.len().max(1) as i64), Some(reps.unwrap_or((8, 10))), base.sets.first().and_then(|s| s.1), None, None, errors, cat);
            if !base.sets.is_empty() { e["set_list"] = json!(list(&base.sets)); }
            if !weeks.is_empty() { e["weeks"] = json!(weeks); }
            exercises.push(e);
        }
        out.push(json!({ "name": dname, "exercises": exercises }));
    }
    Ok(json!({ "name": name, "days": out, "cycles": total, "deload": light > 0, "deload_at": if light == 1 && total > 1 { "first" } else { "last" },
        "rep_scheme": "fixed", "rir_weeks": "fixed", "rir_sets": "fixed" }))
}

fn import_parse(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let format = s(a, "format")?;
    // Il CSV di MacroFactor si riconosce dalle colonne.
    let format = if format == "macrofactor-csv" { "csv" } else { format };
    let cat = Catalog(dispatch(conn, "training.exercises.list", &json!({}))?.as_array().cloned().unwrap_or_default());
    let mut name = opt_s(a, "name").unwrap_or_else(|| "Scheda importata".into());
    let mut goal: Option<String> = None;
    let mut raw: Vec<(String, Value)> = Vec::new();
    let mut plan = json!({});
    let mut ready: Vec<Value> = Vec::new();

    match format {
        "csv" | "rows" => {
            let table: Vec<Vec<String>> = if format != "rows" {
                csv_rows(s(a, "text")?)
            } else {
                a["rows"].as_array().ok_or_else(|| CoreError::arg("rows"))?.iter()
                    .map(|r| r.as_array().map(|c| c.iter().map(|x| x.as_str().map(String::from).unwrap_or_else(|| x.to_string().trim_matches('"').to_string())).collect()).unwrap_or_default()).collect()
            };
            let Some(header) = table.first() else {
                return Err(CoreError::new("empty_file", "Il file è vuoto."));
            };
            if table.iter().flatten().any(|c| norm(c) == "set 1 rep range") {
                let m = macrofactor(&table, &cat)?;
                if let (Some(n), None) = (m["name"].as_str(), opt_s(a, "name")) { name = n.to_string(); }
                ready = m["days"].as_array().cloned().unwrap_or_default();
                plan = m;
            } else {
            let c_ex = column(header, &["esercizio", "exercise", "nome", "name"]);
            let c_sets = column(header, &["serie", "set", "sets"]);
            let c_reps = column(header, &["ripetizioni", "rip", "reps", "rep", "ripetizione"]);
            let missing: Vec<&str> = [(c_ex, "Esercizio"), (c_sets, "Serie"), (c_reps, "Ripetizioni")].iter().filter(|(c, _)| c.is_none()).map(|(_, n)| *n).collect();
            if !missing.is_empty() {
                return Err(CoreError::new("format", format!("Nel file mancano le colonne: {}. La prima riga deve contenere le intestazioni (Giorno, Esercizio, Serie, Ripetizioni, RIR, Carico, Recupero).", missing.join(", "))));
            }
            let c_day = column(header, &["giorno", "seduta", "giornata", "day", "workout"]);
            let c_rir = column(header, &["rir"]);
            let c_load = column(header, &["carico", "kg", "peso", "load", "carico kg"]);
            let c_rest = column(header, &["recupero", "riposo", "rest", "recupero s"]);
            // Le righe di un foglio Excel non sono testo: lì il punto è sempre decimale.
            let mark = if format == "rows" { None } else { crate::calc::csv_thousands(&table, &[c_load, c_rest].into_iter().flatten().collect::<Vec<_>>()) };
            // Colonne dell'esportazione di WellCraft: i valori propri di ogni esercizio, in JSON.
            let c_note = column(header, &["nota"]);
            let c_list = column(header, &["serie per serie"]);
            let c_weeks = column(header, &["settimane"]);
            let c_plan = column(header, &["andamento"]);
            let cell = |r: &Vec<String>, c: Option<usize>| c.and_then(|c| r.get(c)).map(|x| x.trim().to_string()).unwrap_or_default();
            // Con la virgola come separatore «62,5» senza virgolette diventa due valori e sposta i successivi: la riga si corregge o si salta.
            // In un foglio Excel le celle sono già divise: lì una nota accanto alla tabella non sposta niente.
            let width = if format == "rows" { usize::MAX } else { header.iter().rposition(|h| !h.trim().is_empty()).map_or(0, |i| i + 1) };
            for (n, r) in table.iter().enumerate().skip(1) {
                let mut errors: Vec<String> = Vec::new();
                if r.iter().skip(width).any(|x| !x.trim().is_empty()) { errors.push("Più valori che colonne: un numero con la virgola va tra virgolette".into()); }
                let day = { let d = cell(r, c_day); if d.is_empty() { "Seduta 1".to_string() } else { d } };
                let sets = whole(&cell(r, c_sets)).filter(|v| (1..=20).contains(v));
                let reps = parse_reps(&cell(r, c_reps));
                let rir = { let t = cell(r, c_rir); if t.is_empty() { None } else { let v = whole(&t).filter(|v| (0..=10).contains(v)); if v.is_none() { errors.push("RIR non valido".into()); } v } };
                let load = { let t = cell(r, c_load); if t.is_empty() { None } else { let v = parse_num(&crate::calc::join_thousands(&t, mark)).filter(|v| *v >= 0.0); if v.is_none() { errors.push("Carico non valido".into()); } v } };
                let rest = { let t = cell(r, c_rest); if t.is_empty() { None } else { let v = parse_rest(&crate::calc::join_thousands(&t, mark)); if v.is_none() { errors.push("Recupero non valido".into()); } v } };
                let mut extra = |c: Option<usize>, what: &str| -> Value {
                    let t = cell(r, c);
                    if t.is_empty() { return Value::Null; }
                    serde_json::from_str(&t).unwrap_or_else(|_| { errors.push(format!("{what} non valide")); Value::Null })
                };
                let (list, weeks) = (extra(c_list, "Serie per serie"), extra(c_weeks, "Settimane"));
                if let Ok(Value::Object(o)) = serde_json::from_str(&cell(r, c_plan)) { plan = Value::Object(o); }
                let (day, mut row) = raw_row(n + 1, &day, &cell(r, c_ex), sets, reps, rir, load, rest, errors, &cat);
                for (k, v) in [("set_list", list), ("weeks", weeks), ("note", json!(Some(cell(r, c_note)).filter(|t| !t.is_empty())))] {
                    if !v.is_null() { row[k] = v; }
                }
                raw.push((day, row));
            }
            }
        }
        "json" => {
            let v: Value = serde_json::from_str(s(a, "text")?).map_err(|e| CoreError::new("format", format!("Il file JSON non è valido: {e}")))?;
            // Accetta l'esportazione di WellCraft (oggetto con `days`) oppure un elenco di giorni.
            let (days, n, g) = if v.is_array() { (v.clone(), None, None) } else { (v["days"].clone(), v["name"].as_str().map(String::from), v["goal"].as_str().map(String::from)) };
            let Some(days) = days.as_array() else {
                return Err(CoreError::new("format", "Il file JSON non contiene l'elenco dei giorni («days»)."));
            };
            if let (Some(n), None) = (n, opt_s(a, "name")) { name = n; }
            goal = g;
            if v.is_object() { plan = v.clone(); }
            let mut line = 0;
            for (di, d) in days.iter().enumerate() {
                let dname = d["name"].as_str().or_else(|| d["day"].as_str()).map(String::from).unwrap_or_else(|| format!("Seduta {}", di + 1));
                // Le giornate restano separate e al loro posto, anche con lo stesso nome. Palestra e giorni della settimana viaggiano con loro.
                let day_with = |exercises: Vec<Value>| {
                    let mut o = json!({ "name": dname, "exercises": exercises });
                    for k in ["gym", "weekdays"] { if !d[k].is_null() { o[k] = d[k].clone(); } }
                    o
                };
                if d["kind"] == "rest" {
                    let mut rest = day_with(vec![]);
                    rest["kind"] = json!("rest");
                    ready.push(rest);
                }
                let mut exercises = Vec::new();
                for e in d["exercises"].as_array().cloned().unwrap_or_default() {
                    line += 1;
                    let ename = e["name"].as_str().or_else(|| e["exercise"].as_str()).or_else(|| e["esercizio"].as_str()).unwrap_or("");
                    // Con le serie una per una, numero e ripetizioni si possono omettere.
                    let own = &e["set_list"];
                    let sets = own.as_array().map(|l| l.len() as i64).or_else(|| e["sets"].as_i64()).or_else(|| e["serie"].as_i64()).filter(|v| (1..=20).contains(v));
                    let reps = match (e["reps_min"].as_i64(), e["reps_max"].as_i64()) {
                        (Some(lo), hi) => Some((lo, hi.unwrap_or(lo))),
                        _ => e["reps"].as_i64().map(|r| (r, r)).or_else(|| e["reps"].as_str().and_then(parse_reps))
                            .or_else(|| own[0]["reps_min"].as_i64().map(|lo| (lo, own[0]["reps_max"].as_i64().unwrap_or(lo)))),
                    }.filter(|(lo, hi)| *lo >= 1 && hi >= lo);
                    let load = e["load_kg"].as_f64().or_else(|| e["kg"].as_f64());
                    // Se l'esercizio ha un id valido e nessun nome, lo risolve dal catalogo.
                    let by_id = e["exercise_id"].as_i64().and_then(|id| cat.0.iter().find(|c| c["id"].as_i64() == Some(id)));
                    let ename = if ename.is_empty() { by_id.and_then(|c| c["name"].as_str()).unwrap_or("") } else { ename };
                    let mut errors = Vec::new();
                    for (bad, what) in [(!e["rir"].is_null() && e["rir"].as_i64().is_none(), "RIR non valido"), (load.is_none() && !(e["load_kg"].is_null() && e["kg"].is_null()), "Carico non valido"), (!e["rest_s"].is_null() && e["rest_s"].as_i64().is_none(), "Recupero non valido")] {
                        if bad { errors.push(what.to_string()); }
                    }
                    let (_, mut r) = raw_row(line, "", ename, sets, reps, e["rir"].as_i64(), load, e["rest_s"].as_i64(), errors, &cat);
                    r["superset"] = e["superset"].clone();
                    for k in ["custom", "weeks", "set_list", "note"] { if !e[k].is_null() { r[k] = e[k].clone(); } }
                    exercises.push(r);
                }
                if !exercises.is_empty() { ready.push(day_with(exercises)); }
            }
        }
        other => return Err(CoreError::new("format", format!("Formato non supportato: {other}. Usa CSV, XLSX o JSON."))),
    }
    if raw.is_empty() && ready.iter().all(|d| d["kind"] == "rest") {
        return Err(CoreError::new("empty_file", "Il file non contiene esercizi."));
    }
    let mut days: Vec<Value> = ready;
    days.extend(in_days(raw, plan["layout"].as_array().map_or(&[], |l| l.as_slice())));
    let all: Vec<&Value> = days.iter().flat_map(|d| d["exercises"].as_array().unwrap().iter()).collect();
    let ok = all.iter().filter(|r| r["ok"] == true).count();
    let mut out = json!({ "name": name, "goal": goal, "format": format, "rows_total": all.len(), "rows_ok": ok, "rows_error": all.len() - ok });
    out["days"] = json!(days);
    for k in PLAN_KEYS { if !plan[k].is_null() { out[k] = plan[k].clone(); } }
    for k in LOOK_KEYS { if look(k, &plan[k]) { out[k] = plan[k].clone(); } }
    Ok(out)
}

/// Le righe del CSV nei loro giorni. `layout` è l'elenco dei giorni che l'esportazione scrive quando il solo nome non basta:
/// dice dove stanno i riposi e quante righe ha ciascuno dei giorni con lo stesso nome. Senza, stesso nome vuol dire stesso giorno.
fn in_days(raw: Vec<(String, Value)>, layout: &[Value]) -> Vec<Value> {
    let rest = |d: &Value| d["kind"] == "rest";
    let mut left: Vec<i64> = layout.iter().map(|d| d["rows"].as_i64().unwrap_or(0)).collect();
    let mut days: Vec<(Option<usize>, Value)> = Vec::new();
    for (name, r) in raw {
        let same: Vec<usize> = (0..layout.len()).filter(|k| !rest(&layout[*k]) && layout[*k]["name"].as_str().map(str::trim) == Some(name.as_str())).collect();
        // Le righe aggiunte a mano vanno nell'ultimo dei giorni con quel nome.
        let at = same.iter().copied().find(|k| left[*k] > 0).or(same.last().copied());
        if let Some(k) = at { left[k] -= 1; }
        match days.iter_mut().find(|(k, d)| *k == at && d["name"] == name.as_str()) {
            Some((_, d)) => d["exercises"].as_array_mut().unwrap().push(r),
            None => days.push((at, json!({ "name": name, "exercises": [r] }))),
        }
    }
    // Ogni riposo torna dopo il giorno di allenamento che lo precedeva, fra quelli rimasti nel file.
    let mut out = Vec::new();
    let after = |k: usize| (0..k).rev().find(|j| days.iter().any(|d| d.0 == Some(*j)));
    let mut rests: Vec<(Option<usize>, Value)> = (0..layout.len()).filter(|k| rest(&layout[*k]))
        .map(|k| (after(k), json!({ "name": layout[k]["name"].as_str().unwrap_or("Riposo"), "kind": "rest", "exercises": [] }))).collect();
    let mut take = |at: Option<usize>, out: &mut Vec<Value>| rests.retain(|(k, d)| { if *k == at { out.push(d.clone()); } *k != at });
    take(None, &mut out);
    for (at, d) in &days {
        out.push(d.clone());
        if at.is_some() { take(*at, &mut out); }
    }
    out
}

fn import_commit(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let create_missing = a["create_missing"].as_bool().unwrap_or(false);
    // Tutto o niente: un esercizio creato da un'importazione fallita farebbe fallire anche la seconda.
    let tx = crate::store::begin(conn)?;
    let mut created = 0;
    let mut days: Vec<Value> = Vec::new();
    for d in a["days"].as_array().ok_or_else(|| CoreError::arg("days"))? {
        let mut exs: Vec<Value> = Vec::new();
        for e in d["exercises"].as_array().cloned().unwrap_or_default() {
            if e["skip"].as_bool().unwrap_or(false) { continue; }
            if e["blocked"] == true {
                let name = e["exercise_name"].as_str().filter(|n| !n.is_empty()).map(String::from).unwrap_or_else(|| format!("riga {}", e["line"]));
                return Err(CoreError::new("unresolved", format!("«{name}» ha valori che nel file non si leggono: correggi il file o salta la riga.")));
            }
            let mut e = e;
            if e["exercise_id"].is_null() {
                let name = e["exercise_name"].as_str().unwrap_or("").trim().to_string();
                if !create_missing || name.is_empty() {
                    return Err(CoreError::new("unresolved", format!("L'esercizio «{name}» non è in catalogo: scegline uno, crealo o salta la riga.")));
                }
                let id = dispatch(conn, "training.exercises.save", &json!({ "name": name, "muscle": "Altro", "equipment": "Corpo libero" }))?["id"].clone();
                e["exercise_id"] = id;
                created += 1;
            }
            exs.push(e);
        }
        if !exs.is_empty() || d["kind"] == "rest" {
            let mut day = json!({ "name": d["name"], "kind": d["kind"], "exercises": exs });
            for k in ["gym", "weekdays"] { if !d[k].is_null() { day[k] = d[k].clone(); } }
            days.push(day);
        }
    }
    if days.iter().all(|d| d["kind"] == "rest") {
        return Err(CoreError::new("empty_file", "Nessuna riga da importare."));
    }
    let mut doc = json!({
        "name": s(a, "name")?, "goal": a["goal"], "days_per_week": days.iter().filter(|d| d["kind"] != "rest").count(), "days": days, "activate": a["activate"].as_bool().unwrap_or(false),
    });
    for k in PLAN_KEYS.into_iter().chain(LOOK_KEYS) { if !a[k].is_null() { doc[k] = a[k].clone(); } }
    let r = crate::program::save_as(conn, &doc, a["written_by"].as_str())?;
    tx.commit()?;
    Ok(json!({ "id": r["id"], "created_exercises": created }))
}

fn csv_field(t: &str) -> String {
    if t.contains([';', '"', '\n', '\r']) { format!("\"{}\"", t.replace('"', "\"\"")) } else { t.to_string() }
}

/// Con tutte le cifre: un file esportato deve rientrare uguale. Si arrotonda solo a schermo.
fn num_it(v: f64) -> String {
    v.to_string().replace('.', ",")
}

fn slug(name: &str) -> String {
    norm(name).replace(' ', "-")
}

fn export_program(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let p = dispatch(conn, "training.programs.get", &json!({ "id": i(a, "id")? }))?;
    let name = p["name"].as_str().unwrap_or("scheda");
    let fmt = opt_s(a, "format").unwrap_or_else(|| "csv".into());
    // Valori propri di un esercizio, senza le settimane oltre il ciclo (restano in archivio ma non contano).
    let cycles = p["cycles"].as_i64().unwrap_or(4);
    let own = |e: &Value| -> Vec<(&'static str, Value)> {
        ["set_list", "weeks", "note"].into_iter().filter_map(|k| {
            let v = match e[k].as_array() {
                Some(l) if k == "weeks" => json!(l.iter().filter(|w| w["week"].as_i64().is_some_and(|w| w <= cycles)).collect::<Vec<_>>()),
                _ => e[k].clone(),
            };
            (!v.is_null() && v != json!([])).then_some((k, v))
        }).collect()
    };
    if fmt == "json" {
        let days: Vec<Value> = p["days"].as_array().cloned().unwrap_or_default().iter().map(|d| { let mut day = json!({
            "name": d["name"], "kind": d["kind"], "gym": d["gym"],
            "exercises": d["exercises"].as_array().cloned().unwrap_or_default().iter().map(|e| { let mut o = json!({
                "name": e["name"], "sets": e["sets"], "reps_min": e["reps_min"], "reps_max": e["reps_max"], "rir": e["rir"], "load_kg": e["load_kg"], "rest_s": e["rest_s"], "superset": e["superset"],
                "muscle": e["muscle"], "custom": e["custom"],
            }); for (k, v) in own(e) { o[k] = v; } o }).collect::<Vec<_>>(),
        });
            // Solo se ci sono: una versione precedente rifiuta un campo che non conosce.
            if !d["weekdays"].is_null() { day["weekdays"] = d["weekdays"].clone(); }
            day
        }).collect();
        let doc = json!({ "format": "wellcraft-program", "version": 2, "name": name, "goal": p["goal"], "days_per_week": p["days_per_week"], "minutes": p["minutes"], "rep_scheme": p["rep_scheme"], "deload": p["deload"] == 1,
            "cycles": p["cycles"], "deload_at": p["deload_at"], "rir_weeks": p["rir_weeks"], "rir_sets": p["rir_sets"], "color": p["color"], "icon": p["icon"], "days": days });
        return Ok(json!({ "filename": format!("{}.json", slug(name)), "mime": "application/json", "text": serde_json::to_string_pretty(&doc).unwrap() }));
    }
    // Le colonne in più compaiono solo se qualche esercizio le usa, o se l'andamento non è quello di partenza.
    let plain = p["deload"] != 1 && cycles == 4 && [("rep_scheme", "fixed"), ("deload_at", "last"), ("rir_weeks", "fixed"), ("rir_sets", "fixed")].iter().all(|(k, v)| p[*k] == *v);
    // Con un riposo o due giorni con lo stesso nome le righe da sole non bastano: l'elenco dei giorni va accanto all'andamento, dove
    // le versioni già uscite non lo guardano e leggono il resto.
    let days = p["days"].as_array().cloned().unwrap_or_default();
    let named = |d: &Value| d["name"].as_str().unwrap_or("").trim().to_string();
    let layout = days.iter().enumerate().any(|(k, d)| d["kind"] == "rest" || days[..k].iter().any(|x| named(x) == named(d))).then(|| days.iter()
        .map(|d| if d["kind"] == "rest" { json!({ "name": named(d), "kind": "rest" }) } else { json!({ "name": named(d), "rows": d["exercises"].as_array().map_or(0, |l| l.len()) }) }).collect::<Vec<_>>());
    let wide = !plain || layout.is_some() || p["days"].as_array().into_iter().flatten().flat_map(|d| d["exercises"].as_array().into_iter().flatten()).any(|e| !own(e).is_empty());
    let mut plan = wide.then(|| { let mut o = json!({}); for k in PLAN_KEYS { o[k] = p[k].clone(); } o["deload"] = json!(p["deload"] == 1); if let Some(l) = &layout { o["layout"] = json!(l); } o.to_string() });
    let mut out = format!("Giorno;Esercizio;Serie;Ripetizioni;RIR;Carico;Recupero{}\n", if wide { ";Nota;Serie per serie;Settimane;Andamento" } else { "" });
    for d in p["days"].as_array().cloned().unwrap_or_default() {
        for e in d["exercises"].as_array().cloned().unwrap_or_default() {
            let (lo, hi) = (e["reps_min"].as_i64().unwrap_or(0), e["reps_max"].as_i64().unwrap_or(0));
            let reps = if lo == hi { lo.to_string() } else { format!("{lo}-{hi}") };
            let tail = if wide {
                let own = own(&e);
                let get = |k: &str| own.iter().find(|x| x.0 == k).map(|x| x.1.as_str().map(String::from).unwrap_or_else(|| x.1.to_string())).unwrap_or_default();
                format!(";{};{};{};{}", csv_field(&get("note")), csv_field(&get("set_list")), csv_field(&get("weeks")), csv_field(&plan.take().unwrap_or_default()))
            } else { String::new() };
            out.push_str(&format!("{};{};{};{};{};{};{}{tail}\n", csv_field(d["name"].as_str().unwrap_or("")), csv_field(e["name"].as_str().unwrap_or("")),
                e["sets"], reps, e["rir"], e["load_kg"].as_f64().map(num_it).unwrap_or_default(), e["rest_s"]));
        }
    }
    Ok(json!({ "filename": format!("{}.csv", slug(name)), "mime": "text/csv", "text": out }))
}

fn export_history(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let fmt = opt_s(a, "format").unwrap_or_else(|| "csv".into());
    // Con `id` una seduta sola, anche in corso.
    let one = opt_i(a, "id");
    let list = rows(conn, "SELECT id FROM workouts WHERE CASE WHEN ?1 IS NULL THEN status = 'done' ELSE id = ?1 END ORDER BY started_at", [one])?;
    let file = if one.is_some() { "seduta" } else { "storico-allenamenti" };
    let mut workouts: Vec<Value> = Vec::new();
    for w in list {
        workouts.push(dispatch(conn, "training.workout.get", &json!({ "id": w["id"] }))?);
    }
    if fmt == "json" {
        let doc = json!({ "format": "wellcraft-history", "version": 1, "workouts": workouts });
        return Ok(json!({ "filename": format!("{file}.json"), "mime": "application/json", "text": serde_json::to_string_pretty(&doc).unwrap() }));
    }
    let mut out = String::from("Data;Seduta;Tipo;Esercizio;Serie;Tipo serie;Carico (kg);Ripetizioni;RIR;Per lato;Durata (min);Distanza (km)\n");
    for w in &workouts {
        let (date, wname, kind) = (w["started_at"].as_str().map_or("", |t| t.get(..10).unwrap_or(t)), w["name"].as_str().unwrap_or(""), w["kind"].as_str().unwrap_or(""));
        let mins = w["duration_s"].as_i64().map(|d| num_it((d as f64 / 0.6).round() / 100.0)).unwrap_or_default();
        let km = w["distance_m"].as_f64().map(|d| num_it(d / 1000.0)).unwrap_or_default();
        let exs = w["exercises"].as_array().cloned().unwrap_or_default();
        if exs.is_empty() {
            out.push_str(&format!("{date};{};{kind};;;;;;;;{mins};{km}\n", csv_field(wname)));
        }
        for e in exs {
            for st in e["sets"].as_array().cloned().unwrap_or_default() {
                if st["done"] != 1 {
                    continue;
                }
                out.push_str(&format!(
                    "{date};{};{kind};{};{};{};{};{};{};{};{mins};{km}\n",
                    csv_field(wname),
                    csv_field(e["name"].as_str().unwrap_or("")),
                    st["set_index"],
                    crate::program::set_type(&st["set_type"]).unwrap_or("working"),
                    st["load_kg"].as_f64().map(num_it).unwrap_or_default(),
                    st["reps"]
                        .as_i64()
                        .map(|r| r.to_string())
                        .unwrap_or_default(),
                    st["rir"]
                        .as_i64()
                        .map(|r| r.to_string())
                        .unwrap_or_default(),
                    if st["per_side"] == 1 { "sì" } else { "no" }
                ));
            }
        }
    }
    Ok(json!({ "filename": format!("{file}.csv"), "mime": "text/csv", "text": out }))
}

// ---------------------------------------------------------------------------------------------
// Misure corporee
// ---------------------------------------------------------------------------------------------

/// Peso: ultima misura, serie (ultime 12 date, dalla più vecchia) e variazione sulla serie; altre misure: l'ultima per tipo.
fn body_summary(conn: &Connection) -> CoreResult<Value> {
    let mut weights = rows(conn, "SELECT id, date, value, unit, source FROM body_metrics WHERE kind = 'weight' ORDER BY date DESC, id DESC", [])?;
    let latest = weights.first().cloned().unwrap_or(Value::Null);
    weights.truncate(12);
    weights.reverse();
    // La variazione è nell'unità dell'ultima pesata: una più vecchia in libbre (o in chili) si converte.
    let value = |w: &Value, unit: &Value| {
        let v = w["value"].as_f64().unwrap_or(0.0);
        match (w["unit"] == "lb", unit == "lb") { (true, false) => v * 0.45359237, (false, true) => v / 0.45359237, _ => v }
    };
    let delta = match (weights.first(), weights.last()) {
        (Some(x), Some(y)) if weights.len() > 1 => Some(((value(y, &y["unit"]) - value(x, &y["unit"])) * 100.0).round() / 100.0),
        _ => None,
    };
    let measures = rows(conn,
        "SELECT m.id, m.date, m.kind, m.value, m.unit FROM body_metrics m
         WHERE m.kind != 'weight' AND m.id = (SELECT m2.id FROM body_metrics m2 WHERE m2.kind = m.kind ORDER BY m2.date DESC, m2.id DESC LIMIT 1)
         ORDER BY m.kind", [])?;
    let mut o = Map::new();
    o.insert("weight".into(), json!({ "latest": latest, "series": weights, "delta": delta }));
    o.insert("measures".into(), json!(measures));
    Ok(Value::Object(o))
}

#[cfg(test)]
mod tests {
    #[test]
    fn editing_a_program_keeps_days_and_sequence() {
        let c = demo();
        // Un secondo programma, perché gli id dei giorni non si riusino per caso.
        call(&c, "programs.duplicate", json!({ "id": 1 }));
        let mut p = call(&c, "programs.get", json!({ "id": 1 }));
        let ids: Vec<i64> = p["days"].as_array().unwrap().iter().map(|d| d["id"].as_i64().unwrap()).collect();
        let before = call(&c, "next", json!({}));
        p["name"] = json!("Nuovo nome");
        p["days"][1]["name"] = json!("Tirata rinominata");
        call(&c, "programs.save", p.clone());
        let after = call(&c, "programs.get", json!({ "id": 1 }));
        assert_eq!(after["days"].as_array().unwrap().iter().map(|d| d["id"].as_i64().unwrap()).collect::<Vec<_>>(), ids);
        assert_eq!(call(&c, "next", json!({}))["day"]["id"], before["day"]["id"]);
        let linked: i64 = c.query_row("SELECT COUNT(*) FROM workouts WHERE program_day_id IS NOT NULL", [], |r| r.get(0)).unwrap();
        assert_eq!(linked, 3);
    }

    /// Provenienza: chi scrive è un argomento di primo livello (lo mette il server MCP), mai dentro `program`.
    /// Un salvataggio dalla persona la toglie; lo stato resta «non visto da un professionista».
    #[test]
    fn apply_records_who_wrote_the_program() {
        let c = demo();
        let prog = json!({ "name": "Scheda IA", "written_by": "intruso", "days": [{ "name": "A", "exercises": [{ "name": "Panca piana", "sets": 3, "reps": 8 }] }] });
        let dry = call(&c, "programs.apply", json!({ "program": prog, "create_missing": true, "strict": false, "written_by": "Claude" }));
        assert_eq!(dry["applied"], false);
        let done = call(&c, "programs.apply", json!({ "program": prog, "create_missing": true, "dry_run": false, "strict": false, "written_by": "Claude" }));
        let p = call(&c, "programs.get", json!({ "id": done["id"] }));
        assert_eq!((p["written_by"].as_str(), p["review"].as_str()), (Some("Claude"), Some("unreviewed")));
        // In modo rigoroso la chiave dentro il programma è un errore; altrimenti non conta.
        assert_eq!(call(&c, "programs.apply", json!({ "program": prog, "create_missing": true }))["ok"], false);
        let other = call(&c, "programs.apply", json!({ "program": prog, "create_missing": true, "dry_run": false, "strict": false }));
        assert!(call(&c, "programs.get", json!({ "id": other["id"] }))["written_by"].is_null());
        // La persona modifica dall'app: il programma diventa suo.
        let mut mine = p.clone();
        mine["name"] = json!("Scheda rivista");
        call(&c, "programs.save", mine);
        assert!(call(&c, "programs.get", json!({ "id": done["id"] }))["written_by"].is_null());
        // La copia è della persona; quello della demo non ha autore.
        assert!(call(&c, "programs.get", json!({ "id": 1 }))["written_by"].is_null());
    }

    #[test]
    fn apply_previews_then_writes_and_reports_errors() {
        let c = demo();
        let bad = json!({ "name": "", "days": [{ "name": "A", "exercises": [
            { "name": "Panca", "sets": 0, "reps": "10-8", "rest": 90, "superset": "A" }] }] });
        let r = call(&c, "programs.apply", json!({ "program": bad }));
        assert_eq!(r["ok"], false);
        let paths: Vec<&str> = r["errors"].as_array().unwrap().iter().map(|e| e["path"].as_str().unwrap()).collect();
        for p in ["name", "days[0].exercises[0].rest", "days[0].exercises[0].name", "days[0].exercises[0].sets", "days[0].exercises[0].reps_max", "days[0].exercises[0].superset"] {
            assert!(paths.contains(&p), "{p} in {paths:?}");
        }
        let good = json!({ "name": "Da IA", "days": [
            { "name": "Braccia", "exercises": [
                { "name": "curl con manubri", "sets": 3, "reps": "8-12", "rest_s": 0, "superset": "X" },
                { "name": "Estensioni tricipiti ai cavi", "sets": 3, "reps": 10, "superset": "X" },
                { "name": "Curl Zottman", "sets": 2, "reps": 10, "muscle": "Bicipiti", "equipment": "Manubri" }] },
            { "kind": "rest" }] });
        let dry = call(&c, "programs.apply", json!({ "program": good, "create_missing": true }));
        assert_eq!((dry["ok"].as_bool(), dry["applied"].as_bool()), (Some(true), Some(false)), "{dry}");
        assert_eq!(call(&c, "programs.list", json!({})).as_array().unwrap().len(), 1);
        let done = call(&c, "programs.apply", json!({ "program": good, "create_missing": true, "dry_run": false }));
        assert_eq!(done["created_exercises"], 1);
        let p = call(&c, "programs.get", json!({ "id": done["id"] }));
        assert_eq!((p["active"].as_i64(), p["days"][1]["kind"].as_str(), p["days"][0]["exercises"][1]["superset"].as_str()), (Some(0), Some("rest"), Some("A")));
    }

    #[test]
    fn export_then_apply_gives_the_same_program() {
        let c = demo();
        let mut p = call(&c, "programs.get", json!({ "id": 1 }));
        p["days"][0]["exercises"][0]["superset"] = json!("A");
        p["days"][0]["exercises"][1]["superset"] = json!("A");
        p["days"].as_array_mut().unwrap().push(json!({ "name": "Riposo", "kind": "rest", "exercises": [] }));
        call(&c, "programs.save", p);
        let text = call(&c, "export.program", json!({ "id": 1, "format": "json" }))["text"].clone();
        let r = call(&c, "programs.apply", json!({ "program": text, "dry_run": false }));
        assert_eq!(r["ok"], true, "{r}");
        let strip = |id: &serde_json::Value| {
            let p = call(&c, "programs.get", json!({ "id": id }));
            p["days"].as_array().unwrap().iter().map(|d| (d["name"].clone(), d["kind"].clone(), d["exercises"].as_array().unwrap().iter()
                .map(|e| json!([e["exercise_id"], e["sets"], e["reps_min"], e["reps_max"], e["rir"], e["load_kg"], e["rest_s"], e["superset"]])).collect::<Vec<_>>())).collect::<Vec<_>>()
        };
        assert_eq!(strip(&json!(1)), strip(&r["id"]));
    }

    #[test]
    fn rest_day_sits_in_the_sequence() {
        let c = demo();
        let mut p = call(&c, "programs.get", json!({ "id": 1 }));
        p["days"].as_array_mut().unwrap().insert(0, json!({ "name": "Riposo", "kind": "rest", "exercises": [] }));
        call(&c, "programs.save", p);
        // Dopo «Gambe» (ultimo) viene il riposo, poi «Spinta».
        let n = call(&c, "next", json!({}));
        assert_eq!((n["rest_first"]["name"].as_str(), n["day"]["name"].as_str()), (Some("Riposo"), Some("Spinta A")));
        call(&c, "rest.done", json!({ "program_day_id": n["rest_first"]["id"] }));
        assert!(call(&c, "next", json!({}))["rest_first"].is_null());
        let dump = store::export_all(&c).unwrap();
        store::import_all(&c, &dump).unwrap();
        assert!(call(&c, "next", json!({}))["rest_first"].is_null());
    }

    use super::figures;
    use crate::training_b::{LOOK_KEYS, PLAN_KEYS};
    use crate::{dispatch, store};
    use serde_json::{json, Value};

    fn demo() -> rusqlite::Connection {
        let c = store::open(":memory:").unwrap();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        c
    }
    fn call(c: &rusqlite::Connection, cmd: &str, a: Value) -> Value {
        dispatch(c, &format!("training.{cmd}"), &a).unwrap()
    }

    #[test]
    fn browse_is_slim_ordered_and_gives_every_exercise_a_figure() {
        let c = demo();
        let t = std::time::Instant::now();
        let all = call(&c, "exercises.browse", json!({}));
        eprintln!("MISURA browse (tutti): {:?}, {} byte", t.elapsed(), serde_json::to_string(&all).unwrap().len());
        let list = call(&c, "exercises.list", json!({}));
        let rows = all.as_array().unwrap();
        assert_eq!(rows.len(), list.as_array().unwrap().len());
        assert!(rows.iter().all(|r| r.get("instructions").is_none() && r.get("synonyms").is_none()));
        // I comuni (catalogo base) vengono prima, in ordine di catalogo; gli altri dopo.
        let first_rare = rows.iter().position(|r| r["rank"].is_null()).unwrap();
        assert!(first_rare > 100 && rows[..first_rare].iter().all(|r| !r["rank"].is_null()));
        assert!(rows[first_rare..].iter().all(|r| r["rank"].is_null()));
        assert_eq!(rows[0]["name"], "Panca piana");
        // Ogni esercizio ha una figura conosciuta.
        let known = |f: &str| f == figures::STRETCH || figures::FIGURES.contains(&f);
        assert!(rows.iter().all(|r| known(r["figure"].as_str().unwrap())));
        let exact = rows.iter().filter(|r| r["exact"] == true).count();
        eprintln!("MISURA figure da regola: {exact} su {} ({} dal ripiego)", rows.len(), rows.len() - exact);
        assert!(exact * 100 >= rows.len() * 85, "troppi esercizi al ripiego: {} su {}", rows.len() - exact, rows.len());
        // Le figure usate sono molte: nessuna regola è morta.
        let used: std::collections::HashSet<&str> = rows.iter().filter_map(|r| r["figure"].as_str()).collect();
        for f in figures::FIGURES { assert!(used.contains(f), "figura mai assegnata: {f}"); }
        assert!(used.contains(figures::STRETCH));
    }

    #[test]
    fn browse_search_puts_the_exact_name_first_and_common_before_rare() {
        let c = demo();
        let r = call(&c, "exercises.browse", json!({ "q": "panca piana" }));
        assert_eq!(r[0]["name"], "Panca piana");
        let one = call(&c, "exercises.browse", json!({ "q": "squat" }));
        let one = one.as_array().unwrap();
        assert_eq!(one[0]["name"], "Squat");
        // Fra i risultati con la stessa pertinenza, i comuni precedono i rari.
        let starts: Vec<&Value> = one.iter().filter(|e| e["name"].as_str().unwrap().to_lowercase().starts_with("squat ")).collect();
        let first_rare = starts.iter().position(|e| e["rank"].is_null());
        if let Some(k) = first_rare { assert!(starts[k..].iter().all(|e| e["rank"].is_null())); }
        let sinonimo = call(&c, "exercises.browse", json!({ "q": "abbraccia la palla" }));
        assert!(!sinonimo.as_array().unwrap().is_empty());
    }

    #[test]
    fn generate_with_gear_uses_only_the_chosen_equipment() {
        let c = demo();
        let gear = call(&c, "programs.gear", json!({}));
        let ids: Vec<&str> = gear.as_array().unwrap().iter().map(|g| g["id"].as_str().unwrap()).collect();
        assert!(ids.contains(&"Panca") && ids.contains(&"Sbarra per trazioni") && ids.contains(&"Manubri"));
        let p = call(&c, "programs.generate", json!({ "goal": "Massa", "sessions": 3, "gear": ["Manubri"] }));
        let all = call(&c, "exercises.list", json!({}));
        for d in p["days"].as_array().unwrap() {
            for e in d["exercises"].as_array().unwrap() {
                let full = all.as_array().unwrap().iter().find(|x| x["id"] == e["exercise_id"]).unwrap();
                let need = figures::gear_of(full["name"].as_str().unwrap(), full["equipment"].as_str().unwrap());
                assert!(need.iter().all(|g| *g == "Manubri"), "«{}» richiede {need:?}", full["name"]);
            }
        }
        // Con la panca in più compare qualche esercizio da panca; senza attrezzi restano solo quelli a corpo libero.
        let none = call(&c, "programs.generate", json!({ "goal": "Massa", "sessions": 3, "gear": [] }));
        for d in none["days"].as_array().unwrap() {
            for e in d["exercises"].as_array().unwrap() {
                let full = all.as_array().unwrap().iter().find(|x| x["id"] == e["exercise_id"]).unwrap();
                assert!(figures::gear_of(full["name"].as_str().unwrap(), full["equipment"].as_str().unwrap()).is_empty());
            }
        }
    }

    #[test]
    fn list_filters_and_last_used() {
        let c = demo();
        let l = call(&c, "exercises.list", json!({ "equipment": "Manubri" }));
        assert!(l.as_array().unwrap().iter().all(|e| e["equipment"] == "Manubri"));
        let uni = call(&c, "exercises.list", json!({ "unilateral": true }));
        assert!(uni.as_array().unwrap().iter().all(|e| e["unilateral"] == 1));
        assert!(uni.as_array().unwrap().len() >= 2);
        let panca = call(&c, "exercises.list", json!({ "q": "panca piana" }));
        assert_eq!(panca[0]["last_used"], "2026-11-30T18:30:00");
        let gym = call(&c, "exercises.list", json!({ "only_gym": true }));
        // Nei dati di prova il kettlebell non c'è.
        assert!(gym.as_array().unwrap().len() > 18 && gym.as_array().unwrap().iter().all(|e| e["equipment"] != "Kettlebell"));
        let f = call(&c, "exercises.facets", json!({}));
        assert!(f["muscles"].as_array().unwrap().iter().any(|m| m["name"] == "Petto" && m["count"].as_i64() > Some(5)));
    }

    #[test]
    fn delete_blocks_used_and_builtin() {
        let c = demo();
        let used = dispatch(&c, "training.exercises.delete", &json!({ "id": 1 })).unwrap_err();
        assert_eq!(used.code, "in_use");
        let own = call(&c, "exercises.save", json!({ "name": "Spinta zeta", "muscle": "Spalle", "equipment": "Bilanciere" }))["id"].clone();
        let g = call(&c, "exercises.get", json!({ "id": own }));
        assert_eq!(g["custom"], 1);
        call(&c, "exercises.delete", json!({ "id": own }));
        assert!(dispatch(&c, "training.exercises.get", &json!({ "id": own })).is_err());
        // un esercizio del catalogo non usato non si cancella
        let e = dispatch(&c, "training.exercises.delete", &json!({ "id": 7 })).unwrap_err();
        assert_eq!(e.code, "not_allowed");
    }

    #[test]
    fn exercise_sessions_series() {
        let c = demo();
        let s = call(&c, "exercises.sessions", json!({ "id": 1 }));
        assert_eq!(s.as_array().unwrap().len(), 1);
        assert_eq!(s[0]["load_kg"], 62.5);
        assert_eq!(s[0]["reps"], 8);
        let reps: f64 = call(&c, "exercises.history", json!({ "id": 1 }))["sets"].as_array().unwrap().iter().map(|x| x["reps"].as_f64().unwrap()).sum();
        assert_eq!(s[0]["volume_kg"], 62.5 * reps);
        let h = call(&c, "exercises.history", json!({ "id": 1 }));
        assert!((h["estimated_1rm"].as_f64().unwrap() - 62.5 * (1.0 + 8.0 / 30.0)).abs() < 1e-6);
    }

    /// Una seduta conclusa inventata: (esercizio, tipo di serie, kg, ripetizioni, per lato).
    fn past(c: &rusqlite::Connection, day: &str, sets: &[(i64, &str, Option<f64>, i64, i64)]) {
        c.execute("INSERT INTO workouts (name, kind, started_at, ended_at, status) VALUES ('Prova', 'strength', ?1 || 'T18:00:00', ?1 || 'T19:00:00', 'done')", [day]).unwrap();
        let w = c.last_insert_rowid();
        for (n, (ex, kind, kg, reps, side)) in sets.iter().enumerate() {
            c.execute("INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, set_type, load_kg, reps, per_side, done) VALUES (?1,?2,0,?3,?4,?5,?6,?7,1)",
                (w, ex, n as i64, kind, kg, reps, side)).unwrap();
        }
    }

    #[test]
    fn my_exercises_count_sessions_and_keep_every_kind_of_load() {
        let c = store::open(":memory:").unwrap();
        assert_eq!(call(&c, "exercises.mine", json!({})), json!([]));
        past(&c, "2026-11-02", &[(1, "warmup", Some(40.0), 10, 0), (1, "working", Some(60.0), 8, 0), (1, "working", Some(60.0), 7, 0), (2, "working", Some(20.0), 10, 1), (3, "working", None, 8, 0)]);
        past(&c, "2026-11-09", &[(1, "working", Some(62.5), 8, 0), (3, "working", None, 9, 0), (3, "working", None, 11, 0), (4, "warmup", Some(10.0), 10, 0)]);
        past(&c, "2026-11-16", &[(1, "working", Some(57.5), 8, 0)]);
        let l = call(&c, "exercises.mine", json!({}));
        let ids: Vec<(i64, i64)> = l.as_array().unwrap().iter().map(|x| (x["id"].as_i64().unwrap(), x["sessions"].as_i64().unwrap())).collect();
        assert_eq!(ids, [(1, 3), (3, 2), (2, 1)], "più eseguiti per sedute; il solo riscaldamento non conta");
        assert_eq!(l[0]["points"][0]["volume_kg"], 60.0 * 15.0);
        assert_eq!(l[0]["points"][0]["sets"], 2);
        assert_eq!(l[0]["last"]["load_kg"], 57.5, "un calo si mostra com'è");
        assert_eq!((l[1]["last"]["reps"].as_i64(), l[1]["last"]["reps_total"].as_i64()), (Some(11), Some(20)));
        assert!(l[1]["last"]["e1rm"].is_null() && l[1]["last"]["volume_kg"].is_null(), "corpo libero: niente chili inventati");
        assert_eq!((l[2]["last"]["per_side"].as_bool(), l[2]["last"]["volume_kg"].as_f64()), (Some(true), Some(400.0)));
        let one = call(&c, "exercises.mine", json!({ "from": "2026-11-09", "to": "2026-11-09" }));
        assert_eq!(one.as_array().unwrap().len(), 2);
        let tie = call(&c, "exercises.mine", json!({ "to": "2026-11-02" }));
        let ids: Vec<i64> = tie.as_array().unwrap().iter().map(|x| x["id"].as_i64().unwrap()).collect();
        assert_eq!(ids, [1, 2, 3], "a pari sedute viene prima chi ha più volume; il corpo libero dopo");
        assert!(dispatch(&c, "training.exercises.mine", &json!({ "from": "ieri" })).is_err());
        // La stessa serie migliore della lettura di un esercizio solo.
        let s = call(&c, "exercises.sessions", json!({ "id": 1 }));
        for (a, b) in s.as_array().unwrap().iter().zip(l[0]["points"].as_array().unwrap()) {
            assert_eq!((&a["e1rm"], &a["volume_kg"]), (&b["e1rm"], &b["volume_kg"]));
        }
    }

    #[test]
    fn brief_gives_every_activity_its_area_and_agrees_with_the_history() {
        let c = store::open(":memory:").unwrap();
        past(&c, "2026-11-02", &[(1, "warmup", Some(40.0), 10, 0), (1, "working", Some(60.0), 8, 0), (2, "working", Some(20.0), 10, 1)]);
        for (day, sport, name) in [("03", "run", "Corsa"), ("04", "swim", "Nuoto"), ("05", "other", "Calcetto")] {
            dispatch(&c, "cardio.save", &json!({ "sport": sport, "name": name, "started_at": format!("2026-11-{day}T18:00:00"), "duration_s": 1800, "distance_m": 3000 })).unwrap();
        }
        for (day, kind) in [("06", "timer"), ("07", "stretch")] {
            call(&c, "activity.save", json!({ "kind": kind, "name": "Prova", "started_at": format!("2026-11-{day}T18:00:00"), "duration_s": 600 }));
        }
        let l = call(&c, "history.brief", json!({}));
        let areas: Vec<&str> = l.as_array().unwrap().iter().map(|x| x["area"].as_str().unwrap()).collect();
        assert_eq!(areas, ["mobility", "intervals", "sports", "cardio", "cardio", "strength"]);
        assert_eq!((&l[2]["name"], &l[3]["sport"], &l[4]["sport"]), (&json!("Calcetto"), &json!("swim"), &json!("run")));
        assert_eq!((l[5]["sets"].as_i64(), l[5]["volume_kg"].as_f64()), (Some(2), Some(60.0 * 8.0 + 20.0 * 10.0 * 2.0)), "senza il riscaldamento, i due lati contati");
        assert_eq!(call(&c, "history.brief", json!({ "from": "2026-11-04", "to": "2026-11-05" })).as_array().unwrap().len(), 2);
        assert!(dispatch(&c, "training.history.brief", &json!({ "to": "oggi" })).is_err());
    }

    /// Quanto costa con un anno di sedute: `cargo test --release my_exercises_year -- --ignored --nocapture`.
    #[test]
    #[ignore]
    fn my_exercises_year() {
        let c = store::open(":memory:").unwrap();
        let start = chrono::NaiveDate::from_ymd_opt(2026, 1, 1).unwrap();
        c.execute_batch("BEGIN").unwrap();
        for n in 0..208i64 {
            let sets: Vec<_> = (0..24i64).map(|k| (1 + (n % 4) * 6 + k / 4, "working", Some(40.0 + n as f64 / 8.0), 8 - k % 4, 0)).collect();
            past(&c, &(start + chrono::Duration::days(n * 7 / 4)).to_string(), &sets);
        }
        c.execute_batch("COMMIT").unwrap();
        let t = std::time::Instant::now();
        for _ in 0..20 { call(&c, "exercises.mine", json!({})); }
        println!("MISURA 208 sedute, 4992 serie: {:.2} ms", t.elapsed().as_secs_f64() * 50.0);
    }

    #[test]
    fn duplicate_and_delete_program() {
        let c = demo();
        let d = call(&c, "programs.duplicate", json!({ "id": 1 }));
        let id = d["id"].as_i64().unwrap();
        let p = call(&c, "programs.get", json!({ "id": id }));
        assert_eq!(p["name"], "Spinta · Tirata · Gambe (copia)");
        assert_eq!(p["active"], 0);
        assert_eq!(p["days"].as_array().unwrap().len(), 3);
        assert_eq!(p["days"][0]["exercises"].as_array().unwrap().len(), 5);
        call(&c, "programs.delete", json!({ "id": id }));
        assert_eq!(call(&c, "programs.list", json!({})).as_array().unwrap().len(), 1);
    }

    #[test]
    fn generate_three_days_mass() {
        let c = demo();
        let g = call(&c, "programs.generate", json!({ "goal": "Massa", "sessions": 3, "minutes": 60, "muscles": [] }));
        let days = g["days"].as_array().unwrap();
        assert_eq!(days.len(), 3);
        assert_eq!(days[0]["name"], "Corpo intero A");
        for d in days {
            assert!(d["exercises"].as_array().unwrap().len() >= 3, "{d}");
            assert_eq!(d["estimated_min"], crate::program::estimate_minutes(d["exercises"].as_array().unwrap()));
        }
        // nessun esercizio ripetuto fra i giorni di uno stesso programma finché ce ne sono altri
        assert_eq!(g["name"], "Scheda massa · 3 sedute");
        // priorità: i muscoli scelti ricevono una serie in più
        let p = call(&c, "programs.generate", json!({ "goal": "Massa", "sessions": 3, "minutes": 60, "muscles": ["Braccia"] }));
        let sets = |v: &Value, m: &str| v["days"].as_array().unwrap().iter().flat_map(|d| d["exercises"].as_array().unwrap().clone()).filter(|e| e["muscle"] == m).map(|e| e["sets"].as_i64().unwrap()).sum::<i64>();
        assert!(sets(&p, "Bicipiti") > sets(&g, "Bicipiti"));
        // si salva e si attiva come qualsiasi programma
        let mut prog = p.clone();
        prog["activate"] = json!(true);
        let id = call(&c, "programs.save", prog)["id"].clone();
        assert_eq!(call(&c, "programs.get", json!({ "id": id }))["active"], 1);
    }

    #[test]
    fn generate_gives_fewer_sets_to_less_cared_muscles() {
        let c = demo();
        let plain = call(&c, "programs.generate", json!({ "sessions": 3 }));
        let less = call(&c, "programs.generate", json!({ "sessions": 3, "muscles_less": ["Petto"] }));
        let chest = |p: &Value| -> i64 { p["days"].as_array().unwrap().iter().flat_map(|d| d["exercises"].as_array().unwrap())
            .filter(|e| e["muscle"] == "Petto").map(|e| e["sets"].as_i64().unwrap()).sum() };
        let n = plain["days"].as_array().unwrap().iter().flat_map(|d| d["exercises"].as_array().unwrap()).filter(|e| e["muscle"] == "Petto").count() as i64;
        assert!(n > 0 && chest(&less) < chest(&plain));
        assert!(dispatch(&c, "training.programs.generate", &json!({ "muscles": ["Petto"], "muscles_less": ["Petto"] })).is_err());
    }

    #[test]
    fn generate_options_have_defaults_and_limits() {
        let c = demo();
        let plain = call(&c, "programs.generate", json!({ "sessions": 4 }));
        assert_eq!((&plain["rep_scheme"], &plain["deload"]), (&json!("fixed"), &json!(false)));
        let full = call(&c, "programs.generate", json!({ "sessions": 3, "split": "full_body", "experience": "beginner", "rep_scheme": "linear", "deload": true }));
        assert_eq!(full["days"][1]["name"], "Corpo intero B");
        assert!(full["days"][0]["exercises"].as_array().unwrap().iter().all(|e| e["rir"].as_i64() >= Some(2)));
        assert_eq!(call(&c, "programs.generate", json!({ "sessions": 4, "split": "upper_lower" }))["days"][2]["name"], "Superiore B");
        for bad in [json!({ "split": "x" }), json!({ "rep_scheme": "x" }), json!({ "experience": "x" }), json!({ "muscles": ["a", "b", "c", "d", "e", "f"] })] {
            assert!(dispatch(&c, "training.programs.generate", &bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn periodized_program_changes_by_week_and_deload_keeps_loads() {
        let c = demo();
        let mut p = call(&c, "programs.get", json!({ "id": 1 }));
        p["rep_scheme"] = json!("linear");
        p["deload"] = json!(true);
        call(&c, "programs.save", p);
        assert_eq!(call(&c, "programs.get", json!({ "id": 1 }))["rep_scheme"], "linear");
        let pe: (i64, i64, i64, i64) = c.query_row("SELECT day_id, sets, reps_max, exercise_id FROM program_exercises ORDER BY day_id, position LIMIT 1", [], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?))).unwrap();
        c.execute("DELETE FROM workouts", []).unwrap();
        let days: i64 = c.query_row("SELECT COUNT(*) FROM program_days WHERE program_id = 1 AND kind != 'rest'", [], |r| r.get(0)).unwrap();
        // Quarta settimana: servono tre giri completi alle spalle.
        for k in 0..days * 3 {
            c.execute("INSERT INTO workouts (program_day_id, name, kind, started_at, status) VALUES (?1,'x','strength',?2,'done')", (k % days + 1, format!("2026-01-{:02}T10:00:00", k + 1))).unwrap();
        }
        let preview = call(&c, "workout.preview", json!({ "program_day_id": pe.0 }));
        assert_eq!((&preview["week"], &preview["deload"], &preview["exercises"][0]["sets"]), (&json!(4), &json!(true), &json!((pe.1 + 1) / 2)));
        let w = call(&c, "workout.start", json!({ "program_day_id": pe.0 }));
        assert_eq!(w["exercises"][0]["sets"].as_array().unwrap().len() as i64, (pe.1 + 1) / 2);
        for e in w["exercises"].as_array().unwrap() {
            for s in e["sets"].as_array().unwrap() {
                call(&c, "set.update", json!({ "id": s["id"], "done": true, "rir": 5 }));
            }
        }
        let end = call(&c, "workout.finish", json!({ "id": w["id"] }));
        assert_eq!(end["load_changes"], json!([]), "lo scarico non muove i carichi");
        let l = call(&c, "programs.weeks", json!({ "sets": 3, "reps_min": 8, "reps_max": 10, "rep_scheme": "linear" }));
        assert_eq!((&l[0]["reps_max"], &l[2]["reps_max"]), (&json!(10), &json!(8)));
    }

    #[test]
    fn generate_respects_gym_and_goal() {
        let c = demo();
        let f = call(&c, "programs.generate", json!({ "goal": "Forza", "sessions": 4, "minutes": 75 }));
        assert_eq!(f["days"].as_array().unwrap().len(), 4);
        let first = &f["days"][0]["exercises"][0];
        assert_eq!(first["reps_min"], 3);
        assert!(first["sets"].as_i64() >= Some(3));
        // senza attrezzi restano gli esercizi a corpo libero, e si dice cosa manca
        for n in ["Bilanciere", "Manubri", "Macchina", "Cavi", "Kettlebell", "Elastici", "Altro"] {
            call(&c, "gym.set", json!({ "name": n, "available": false }));
        }
        let p = call(&c, "programs.generate", json!({ "goal": "Massa", "sessions": 3, "only_gym": true }));
        assert!(!p["warnings"].as_array().unwrap().is_empty());
        let bodyweight = call(&c, "exercises.list", json!({ "equipment": "Corpo libero" }));
        for d in p["days"].as_array().unwrap() {
            for e in d["exercises"].as_array().unwrap() {
                assert!(bodyweight.as_array().unwrap().iter().any(|b| b["id"] == e["exercise_id"]), "{e}");
            }
        }
    }

    const CSV: &str = "Giorno;Esercizio;Serie;Ripetizioni;RIR;Carico;Recupero\nPush;Panca piana;4;8;2;62,5;120\nPush;Panca inclinata manubri;3;8-10;2;24;90\nPull;Rematore bilanciere;3;10;;50;60\nPull;Lat machine;tre;10;2;55;90\n";

    /// Nei CSV il punto è delle migliaia o dei decimali secondo il file, mai secondo la lingua.
    #[test]
    fn import_csv_reads_thousands_from_the_file() {
        let c = demo();
        let load = |format: &str, key: &str, doc: Value| call(&c, "import.parse", json!({ "format": format, key: doc, "name": "Test", "lang": "en" }))["days"][0]["exercises"][0]["load_kg"].as_f64();
        let csv = |d: &str, one: &str, two: &str| load("csv", "text", json!(format!("Esercizio{d}Serie{d}Ripetizioni{d}Carico\nPanca piana{d}4{d}8{d}{one}\nPanca piana{d}4{d}8{d}{two}\n")));
        assert_eq!(csv(";", "56.699", "60"), Some(56.699), "il «;» da solo non basta");
        assert_eq!(csv(";", "56.699", "62.5"), Some(56.699));
        assert_eq!(csv(";", "1.250", "62,5"), Some(1250.0));
        assert_eq!(csv(";", "1.250,5", "60"), Some(1250.5));
        // Nello stesso file tutti e due i segni: il punto resta decimale.
        assert_eq!(csv(";", "56.699", "62,5\nPanca piana;4;8;62.5"), Some(56.699));
        assert_eq!(csv("\t", "1.250", "62,5"), Some(1250.0));
        assert_eq!(csv("\t", "1.250", "60"), Some(1.25));
        assert_eq!(csv(",", "1.250", "\"62,5\""), Some(1250.0));
        assert_eq!(csv(",", "1.250", "62.5"), Some(1.25));
        // Contano solo carico e recupero: una nota con la virgola non dice niente dei carichi.
        let text = "Esercizio;Serie;Ripetizioni;Carico;Nota\nPanca piana;4;8;56.699;1,5\n";
        assert_eq!(load("csv", "text", json!(text)), Some(56.699));
        // Un foglio Excel non è un CSV: il punto resta decimale anche accanto a una virgola.
        let head = json!(["Esercizio", "Serie", "Ripetizioni", "Carico"]);
        assert_eq!(load("rows", "rows", json!([head, ["Panca piana", "4", "8", "1.250"], ["Panca piana", "4", "8", "62,5"]])), Some(1.25));
    }

    #[test]
    fn import_csv_preview_marks_rows() {
        let c = demo();
        let r = call(&c, "import.parse", json!({ "format": "csv", "text": CSV, "name": "Test" }));
        assert_eq!(r["rows_total"], 4);
        assert_eq!(r["rows_ok"], 2);
        assert_eq!(r["rows_error"], 2);
        assert_eq!(r["days"].as_array().unwrap().len(), 2);
        let ok = &r["days"][0]["exercises"][0];
        assert_eq!(ok["exercise_id"], 1);
        assert_eq!(ok["load_kg"], 62.5);
        let r2 = &r["days"][0]["exercises"][1];
        assert_eq!((r2["reps_min"].clone(), r2["reps_max"].clone()), (json!(8), json!(10)));
        let bad = &r["days"][1]["exercises"][0];
        assert_eq!(bad["errors"][0], "Esercizio non in catalogo");
        assert!(bad["suggestions"].as_array().unwrap().iter().any(|s| s["name"] == "Rematore con bilanciere"));
        let bad_sets = &r["days"][1]["exercises"][1];
        assert_eq!(bad_sets["errors"][0], "Serie non valide");
    }

    /// Un numero che non si legge ferma la riga, in CSV e in JSON. L'esercizio fuori catalogo no: si può creare.
    #[test]
    fn unreadable_numbers_block_the_row() {
        let c = demo();
        let head = "Esercizio;Serie;Ripetizioni;RIR;Carico;Recupero";
        for (row, blocked) in [("Panca piana;abc;8;2;60;120", true), ("Panca piana;3.9;8;2;60;120", true), ("Panca piana;3;?;2;60;120", true), ("Panca piana;3;8;x;60;120", true), ("Panca piana;3;8;1.5;60;120", true),
            ("Panca piana;3;8;2;tanto;120", true), ("Panca piana;3;8;2;60;poco", true), (";3;8;2;60;boh", true), ("Panca piana;3.0;8;2;60;120", false), ("Panca piana;3;8;;;", false), ("Gesto inventato;3;8;2;60;120", false)] {
            let mut r = call(&c, "import.parse", json!({ "format": "csv", "text": format!("{head}\n{row}\nSquat;5;5;2;80;120\n"), "name": "Test" }));
            assert_eq!(r["days"][0]["exercises"][0]["blocked"] == true, blocked, "{row}");
            r["create_missing"] = json!(true);
            let done = dispatch(&c, "training.import.commit", &r);
            if !blocked { assert!(done.is_ok(), "{row}"); continue; }
            let e = done.unwrap_err();
            assert_eq!(e.code, "unresolved");
            assert!(e.message.contains(if row.starts_with(';') { "«riga 2»" } else { "«Panca piana»" }), "{}", e.message);
            r["days"][0]["exercises"][0]["skip"] = json!(true);
            assert!(dispatch(&c, "training.import.commit", &r).is_ok(), "saltata: {row}");
        }
        for (k, v, blocked) in [("sets", json!(3.9), true), ("rir", json!("x"), true), ("load_kg", json!("tanto"), true), ("rest_s", json!("x"), true), ("load_kg", Value::Null, false)] {
            let mut e = json!({ "name": "Panca piana", "sets": 3, "reps": "8-10", "rir": 2, "load_kg": 60, "rest_s": 120 });
            e[k] = v;
            let r = call(&c, "import.parse", json!({ "format": "json", "text": json!({ "name": "Test", "days": [{ "name": "A", "exercises": [e] }] }).to_string() }));
            assert_eq!(r["days"][0]["exercises"][0]["blocked"] == true, blocked, "{k}");
        }
    }

    /// «62,5» senza virgolette non diventa 62 kg: la riga si segna, e non entra finché non si corregge o si salta.
    #[test]
    fn rows_wider_than_the_header_wait_for_a_fix() {
        let c = demo();
        let read = |row: &str| call(&c, "import.parse", json!({ "format": "csv", "text": format!("Esercizio,Serie,Ripetizioni,Carico\n{row}\nSquat,5,5,80\n"), "name": "Test" }));
        let mut r = read("Panca piana,4,8,62,5");
        let bad = &r["days"][0]["exercises"][0];
        assert_eq!((bad["errors"].clone(), bad["blocked"].clone()), (json!(["Più valori che colonne: un numero con la virgola va tra virgolette"]), json!(true)));
        assert_eq!((r["rows_ok"].clone(), r["rows_error"].clone()), (json!(1), json!(1)));
        assert_eq!(dispatch(&c, "training.import.commit", &r).unwrap_err().code, "unresolved");
        r["days"][0]["exercises"][0]["skip"] = json!(true);
        let id = call(&c, "import.commit", r)["id"].clone();
        assert_eq!(call(&c, "programs.get", json!({ "id": id }))["days"][0]["exercises"].as_array().unwrap().len(), 1, "saltata");
        // Corretta nel file, torna com'era. Le virgole vuote in fondo non contano.
        for row in ["Panca piana,4,8,\"62,5\"", "Panca piana,4,8,62.5,,"] {
            let r = read(row);
            assert_eq!(r["rows_error"], 0, "{row}");
            let id = call(&c, "import.commit", r)["id"].clone();
            assert_eq!(call(&c, "programs.get", json!({ "id": id }))["days"][0]["exercises"][0]["load_kg"], 62.5, "{row}");
        }
        let x = call(&c, "import.parse", json!({ "format": "rows", "rows": [["Esercizio", "Serie", "Ripetizioni"], ["Squat", "5", "5", "una nota accanto"]] }));
        assert_eq!(x["rows_error"], 0, "in Excel le celle sono già divise");
    }

    /// Nel JSON due giornate con lo stesso nome restano due, con la loro palestra e i loro giorni; nel CSV il nome le unisce.
    #[test]
    fn import_json_keeps_days_gym_and_weekdays() {
        let c = demo();
        call(&c, "gyms.save", json!({ "name": "Casa inventata", "equipment": ["Manubri"] }));
        let ex = |n: &str| json!([{ "name": n, "sets": 3, "reps_min": 8, "reps_max": 10 }]);
        let doc = json!({ "name": "Prova", "goal": "Massa", "days": [
            { "name": "A", "gym": "Casa inventata", "weekdays": [1, 4], "exercises": ex("Panca piana") }, { "name": "Riposo", "kind": "rest", "exercises": [] },
            { "name": "A", "weekdays": "2,5", "exercises": ex("Squat") }] });
        let save = |text: String| {
            let r = call(&c, "import.parse", json!({ "format": "json", "text": text }));
            let id = call(&c, "import.commit", r)["id"].clone();
            call(&c, "programs.get", json!({ "id": id }))
        };
        let seen = |p: &Value| p["days"].as_array().unwrap().iter().map(|d| (d["name"].clone(), d["kind"].clone(), d["gym"].clone(), crate::plans::days_of(&d["weekdays"]), d["exercises"][0]["name"].clone())).collect::<Vec<_>>();
        let p = save(doc.to_string());
        let want = vec![(json!("A"), json!("training"), json!("Casa inventata"), vec![1, 4], json!("Panca piana")), (json!("Riposo"), json!("rest"), Value::Null, vec![], Value::Null), (json!("A"), json!("training"), Value::Null, vec![2, 5], json!("Squat"))];
        assert_eq!(seen(&p), want);
        // E di nuovo, passando dall'esportazione.
        let out = call(&c, "export.program", json!({ "id": p["id"], "format": "json" }))["text"].as_str().unwrap().to_string();
        assert_eq!(seen(&save(out)), want);
        let csv = "Giorno;Esercizio;Serie;Ripetizioni\nA;Panca piana;3;8\nB;Squat;3;8\nA;Squat;3;8\n";
        let r = call(&c, "import.parse", json!({ "format": "csv", "text": csv }));
        assert_eq!(r["days"].as_array().unwrap().iter().map(|d| d["exercises"].as_array().unwrap().len()).collect::<Vec<_>>(), [2, 1]);
    }

    #[test]
    fn import_commit_requires_resolution_then_saves() {
        let c = demo();
        let mut r = call(&c, "import.parse", json!({ "format": "csv", "text": CSV, "name": "Test" }));
        let unresolved = dispatch(&c, "training.import.commit", &r).unwrap_err();
        assert_eq!(unresolved.code, "unresolved");
        // correzione: l'esercizio sconosciuto viene creato, la riga con serie errate saltata
        r["days"][1]["exercises"][1]["skip"] = json!(true);
        r["create_missing"] = json!(true);
        r["activate"] = json!(true);
        let done = call(&c, "import.commit", r);
        assert_eq!(done["created_exercises"], 1);
        let p = call(&c, "programs.get", json!({ "id": done["id"] }));
        assert_eq!(p["active"], 1);
        assert_eq!(p["days"].as_array().unwrap().len(), 2);
        assert_eq!(p["days"][1]["exercises"].as_array().unwrap().len(), 1);
        assert_eq!(call(&c, "exercises.list", json!({ "q": "Rematore bilanciere" }))[0]["custom"], 1);
    }

    /// Un'importazione che non riesce non lascia esercizi: riprovando, il nome risulterebbe già preso.
    #[test]
    fn a_failed_import_leaves_no_exercise_behind() {
        let c = demo();
        let mut r = call(&c, "import.parse", json!({ "format": "csv", "text": CSV, "name": "Test" }));
        r["days"][1]["exercises"][1]["skip"] = json!(true);
        r["create_missing"] = json!(true);
        r["name"] = json!("");
        assert!(dispatch(&c, "training.import.commit", &r).is_err());
        assert_eq!(call(&c, "exercises.list", json!({ "q": "Rematore bilanciere" })).as_array().unwrap().iter().filter(|e| e["custom"] == 1).count(), 0);
        r["name"] = json!("Test");
        assert_eq!(call(&c, "import.commit", r)["created_exercises"], 1);
    }

    #[test]
    fn import_csv_errors_and_variants() {
        let c = demo();
        let miss = dispatch(&c, "training.import.parse", &json!({ "format": "csv", "text": "Giorno,Nome\nA,B" })).unwrap_err();
        assert_eq!(miss.code, "format");
        assert!(miss.message.contains("Serie"));
        let empty = dispatch(&c, "training.import.parse", &json!({ "format": "csv", "text": "" })).unwrap_err();
        assert_eq!(empty.code, "empty_file");
        let bad_json = dispatch(&c, "training.import.parse", &json!({ "format": "json", "text": "{non json" })).unwrap_err();
        assert_eq!(bad_json.code, "format");
        // virgola come separatore, senza colonna del giorno, BOM, virgolette
        let r = call(&c, "import.parse", json!({ "format": "csv", "text": "\u{feff}Exercise,Sets,Reps,Kg\n\"Panca piana\",4,8,60\n" }));
        assert_eq!(r["days"][0]["name"], "Seduta 1");
        assert_eq!(r["rows_ok"], 1);
        // righe da XLSX
        let x = call(&c, "import.parse", json!({ "format": "rows", "rows": [["Giorno", "Esercizio", "Serie", "Ripetizioni"], ["A", "Squat", "5", "5"]] }));
        assert_eq!(x["rows_ok"], 1);
    }

    #[test]
    fn export_then_import_roundtrip() {
        let c = demo();
        let csv = call(&c, "export.program", json!({ "id": 1, "format": "csv" }));
        assert_eq!(csv["filename"], "spinta-tirata-gambe.csv");
        let text = csv["text"].as_str().unwrap();
        assert!(text.starts_with("Giorno;Esercizio;"));
        assert!(text.contains("Spinta A;Panca piana;4;8;2;62,5;120"));
        let r = call(&c, "import.parse", json!({ "format": "csv", "text": text }));
        assert_eq!(r["rows_total"], 14);
        assert_eq!(r["rows_error"], 0);
        let js = call(&c, "export.program", json!({ "id": 1, "format": "json" }));
        let r2 = call(&c, "import.parse", json!({ "format": "json", "text": js["text"] }));
        assert_eq!(r2["rows_ok"], 14);
        assert_eq!(r2["name"], "Spinta · Tirata · Gambe");
        let done = call(&c, "import.commit", r2);
        let p = call(&c, "programs.get", json!({ "id": done["id"] }));
        assert_eq!(p["days"][2]["exercises"].as_array().unwrap().len(), 5);
    }

    /// Andamento, carichi con tutte le cifre, durata, colore e icona tornano com'erano.
    #[test]
    fn plan_loads_and_look_survive_export_and_import() {
        let c = demo();
        let doc = |plan: Value| {
            let mut d = json!({ "name": "Andata inventata", "minutes": 75, "color": "ocra", "icon": "flag", "days": [{ "name": "A", "exercises": [{ "exercise_id": 1, "sets": 3, "reps_min": 8, "reps_max": 10, "rir": 2, "load_kg": 56.699, "rest_s": 90 }] }] });
            for (k, v) in plan.as_object().unwrap() { d[k] = v.clone(); }
            d
        };
        let back = |id: &Value, format: &str| {
            let text = call(&c, "export.program", json!({ "id": id, "format": format }))["text"].clone();
            let r = call(&c, "import.parse", json!({ "format": format, "text": text }));
            assert_eq!(r["rows_error"], 0, "{text}");
            let id = call(&c, "import.commit", r)["id"].clone();
            (call(&c, "programs.get", json!({ "id": id })), text)
        };
        for (k, v) in [("cycles", json!(6)), ("deload", json!(true)), ("deload_at", json!("first")), ("rep_scheme", json!("linear")), ("rir_weeks", json!("variable")), ("rir_sets", json!("falling"))] {
            let id = call(&c, "programs.save", doc(json!({ k: v })))["id"].clone();
            let from = call(&c, "programs.get", json!({ "id": id }));
            for format in ["csv", "json"] {
                let (p, text) = back(&id, format);
                for k in PLAN_KEYS { assert_eq!(p[k], from[k], "{k}: {text}"); }
                assert_eq!(p["days"][0]["exercises"][0]["load_kg"], 56.699, "{text}");
                if format == "json" { for k in LOOK_KEYS { assert_eq!(p[k], from[k], "{k}"); } }
            }
        }
        // L'andamento di partenza non allarga il file.
        let id = call(&c, "programs.save", doc(json!({})))["id"].clone();
        assert!(!back(&id, "csv").1.as_str().unwrap().contains("Andamento"));
        // Un colore o una durata che non si conoscono non fermano l'importazione.
        let odd = doc(json!({ "color": "turchese", "icon": "razzo", "minutes": 5 }));
        let r = call(&c, "import.parse", json!({ "format": "json", "text": odd.to_string() }));
        let p = call(&c, "programs.get", json!({ "id": call(&c, "import.commit", r)["id"] }));
        assert!(LOOK_KEYS.iter().all(|k| p[*k].is_null()), "{p}");
    }

    /// Nel CSV i giorni di riposo e due giorni con lo stesso nome tornano com'erano, al loro posto.
    #[test]
    fn rest_days_and_days_with_the_same_name_survive_the_csv() {
        let c = demo();
        let ex = |id: i64| json!({ "exercise_id": id, "sets": 3, "reps_min": 8, "reps_max": 10, "rir": 2, "load_kg": 40, "rest_s": 90 });
        let day = |n: &str, ids: &[i64]| json!({ "name": n, "exercises": ids.iter().map(|i| ex(*i)).collect::<Vec<_>>() });
        let rest = |n: &str| json!({ "name": n, "kind": "rest", "exercises": [] });
        let id = call(&c, "programs.save", json!({ "name": "Scheda inventata", "days": [rest("Riposo"), day("Corpo intero", &[1, 2]), rest("Riposo"), day("Corpo intero", &[3]), rest("Camminata"), rest("Riposo")] }))["id"].clone();
        let shape = |p: &Value| -> Vec<(String, bool, Vec<i64>)> { p["days"].as_array().unwrap().iter().map(|d| (d["name"].as_str().unwrap().into(), d["kind"] == "rest",
            d["exercises"].as_array().unwrap().iter().filter_map(|e| e["exercise_id"].as_i64()).collect())).collect() };
        let text = call(&c, "export.program", json!({ "id": id, "format": "csv" }))["text"].as_str().unwrap().to_string();
        let load = |text: &str| {
            let r = call(&c, "import.parse", json!({ "format": "csv", "text": text }));
            assert_eq!(r["rows_error"], 0, "{text}");
            shape(&call(&c, "programs.get", json!({ "id": call(&c, "import.commit", r)["id"] })))
        };
        let was = shape(&call(&c, "programs.get", json!({ "id": id })));
        assert_eq!(was.len(), 6);
        assert_eq!(load(&text), was, "{text}");
        // Il file resta leggibile dalle versioni già uscite: una riga per esercizio, e nessuna riga vuota.
        assert_eq!(text.lines().count(), 4, "{text}");
        // Una riga aggiunta a mano in fondo è una seduta in più, e le altre restano al loro posto.
        let more = load(&format!("{text}Braccia;Panca piana;3;8;2;40;90;;;;\n"));
        assert_eq!((more.len(), &more[1], &more[3]), (7, &was[1], &was[3]));
        assert!(more.iter().any(|d| d.0 == "Braccia"), "{more:?}");
        // Un file senza questa indicazione si legge come prima: stesso nome, stesso giorno.
        assert_eq!(load("Giorno;Esercizio;Serie;Ripetizioni\nA;Panca piana;3;8\nB;Panca piana;3;8\nA;Panca piana;3;8\n").len(), 2);
    }

    #[test]
    fn export_history_csv_and_json() {
        let c = demo();
        let csv = call(&c, "export.history", json!({ "format": "csv" }));
        let text = csv["text"].as_str().unwrap();
        assert!(text.lines().next().unwrap().starts_with("Data;Seduta;"));
        assert!(text.contains("2026-11-30;Spinta A;strength;Panca piana;1;working;62,5;8;2;no;"), "{text}");
        assert!(text.contains("2026-12-02;Corsa;run;;;;;;;;26,33;5"));
        let js = call(&c, "export.history", json!({ "format": "json" }));
        let v: Value = serde_json::from_str(js["text"].as_str().unwrap()).unwrap();
        assert_eq!(v["workouts"].as_array().unwrap().len(), 4);
    }

    #[test]
    fn body_summary_matches_demo() {
        let c = demo();
        let b = call(&c, "body.summary", json!({}));
        assert_eq!(b["weight"]["latest"]["value"], 78.0);
        assert_eq!(b["weight"]["series"].as_array().unwrap().len(), 5);
        assert_eq!(b["weight"]["series"][0]["date"], "2026-11-06");
        assert_eq!(b["weight"]["delta"], -1.2);
        let m = b["measures"].as_array().unwrap();
        assert_eq!(m.len(), 3);
        assert!(m.iter().any(|x| x["kind"] == "waist" && x["value"] == 84.0));
        // crea, modifica, cancella
        let id = call(&c, "body.save", json!({ "date": "2026-12-05", "kind": "waist", "value": 83.5, "unit": "cm" }))["id"].clone();
        let b = call(&c, "body.summary", json!({}));
        assert!(b["measures"].as_array().unwrap().iter().any(|x| x["kind"] == "waist" && x["value"] == 83.5));
        call(&c, "body.delete", json!({ "id": id }));
        let b = call(&c, "body.summary", json!({}));
        assert!(b["measures"].as_array().unwrap().iter().any(|x| x["kind"] == "waist" && x["value"] == 84.0));
    }

    #[test]
    fn weight_change_never_mixes_pounds_and_kilos() {
        let c = demo();
        // La prima della serie è 79,2 kg; 176,37 lb sono 80 kg.
        let id = call(&c, "body.save", json!({ "date": "2026-12-06", "kind": "weight", "value": 176.37, "unit": "lb" }))["id"].clone();
        assert_eq!(call(&c, "body.summary", json!({}))["weight"]["delta"], 1.76);
        call(&c, "body.delete", json!({ "id": id }));
        call(&c, "body.save", json!({ "date": "2026-11-01", "kind": "weight", "value": 176.37, "unit": "lb" }));
        assert_eq!(call(&c, "body.summary", json!({}))["weight"]["delta"], -2.0);
    }

    #[test]
    fn photos_roundtrip() {
        let c = demo();
        let id = call(&c, "photos.add", json!({ "date": "2026-12-04", "path": "Foto/2026-12-04.jpg", "note": "Fronte" }))["id"].clone();
        assert_eq!(call(&c, "photos.list", json!({})).as_array().unwrap().len(), 1);
        call(&c, "photos.delete", json!({ "id": id }));
        assert!(call(&c, "photos.list", json!({})).as_array().unwrap().is_empty());
    }

    #[test]
    fn history_filters_and_muscles() {
        let c = demo();
        let all = call(&c, "history.list", json!({ "month": "2026-12" }));
        assert_eq!(all.as_array().unwrap().len(), 3);
        let run = call(&c, "history.list", json!({ "kind": "run" }));
        assert_eq!(run.as_array().unwrap().len(), 1);
        let m = call(&c, "muscles", json!({ "from": "2026-11-30", "to": "2026-12-06" }));
        assert_eq!(m.as_array().unwrap().iter().find(|r| r["muscle"] == "Petto").unwrap()["sets"], 10);
        // cancellazione di una seduta passata
        call(&c, "workout.delete", json!({ "id": 4 }));
        assert_eq!(call(&c, "history.list", json!({})).as_array().unwrap().len(), 3);
    }

    #[test]
    fn run_plan_follows_the_runs_done_and_survives_edits() {
        let c = store::open(":memory:").unwrap();
        let bad = dispatch(&c, "training.run.plan.save", &json!({ "sessions": [{ "name": "Lungo", "target_m": 5 }] }));
        assert_eq!(bad.unwrap_err().code, "invalid_argument");
        let p = call(&c, "run.plan.save", json!({ "sessions": [{ "name": "Facile", "target_m": 5000 }, { "name": "Lungo", "target_s": 3600 }] }));
        let (first, second) = (p["sessions"][0]["id"].clone(), p["sessions"][1]["id"].clone());
        assert_eq!(p["next_id"], first);
        call(&c, "activity.save", json!({ "kind": "run", "name": "Facile", "started_at": "2026-12-07T07:00:00", "duration_s": 1500, "distance_m": 5000.0, "run_plan_id": first }));
        assert_eq!(call(&c, "run.plan.get", json!({}))["next_id"], second);
        // Rinominare e riordinare non perde il legame; togliere una seduta lascia la corsa nello storico.
        let p = call(&c, "run.plan.save", json!({ "sessions": [{ "id": second, "name": "Lungo lento" }, { "id": first, "name": "Facile" }] }));
        assert_eq!(p["sessions"][1]["done_count"], 1);
        // «Annulla» dopo averla tolta: la seduta torna con la sua corsa.
        let run = call(&c, "run.history", json!({}))["runs"][0]["id"].clone();
        call(&c, "run.plan.save", json!({ "sessions": [{ "id": second, "name": "Lungo lento" }] }));
        let p = call(&c, "run.plan.save", json!({ "sessions": [{ "id": second, "name": "Lungo lento" }, { "name": "Facile", "runs": [run] }] }));
        assert_eq!((p["sessions"][1]["done_count"].as_i64(), p["next_id"].clone()), (Some(1), second.clone()));
        // Tolta l'ultima e aggiunta un'altra: il numero libero lo prende la nuova. Rimessa senza numero, la prima ritrova la sua corsa.
        let old = p["sessions"][1]["id"].clone();
        call(&c, "run.plan.save", json!({ "sessions": [{ "id": second, "name": "Lungo lento" }] }));
        let p = call(&c, "run.plan.save", json!({ "sessions": [{ "id": second, "name": "Lungo lento" }, { "name": "Ripetute" }] }));
        let added = p["sessions"][1]["id"].clone();
        assert_eq!(added, old, "il numero si riusa: per questo «Annulla» non deve rimandarlo");
        let p = call(&c, "run.plan.save", json!({ "sessions": [{ "id": second, "name": "Lungo lento" }, { "id": added, "name": "Ripetute" }, { "name": "Facile", "runs": [run] }] }));
        assert_eq!((p["sessions"][1]["done_count"].as_i64(), p["sessions"][2]["done_count"].as_i64()), (Some(0), Some(1)));
        call(&c, "run.plan.save", json!({ "sessions": [] }));
        let h = call(&c, "run.history", json!({}));
        assert_eq!((h["count"].as_i64(), h["best_pace_s_per_km"].as_f64()), (Some(1), Some(300.0)));
        assert!(h["runs"][0]["run_plan_id"].is_null());
        let dump = store::export_all(&c).unwrap();
        store::import_all(&c, &dump).unwrap();
        assert_eq!(call(&c, "run.history", json!({}))["count"], 1);
    }
}
