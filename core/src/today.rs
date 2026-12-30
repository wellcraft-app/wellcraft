//! Oggi: compone i riepiloghi delle aree e la cronologia della giornata; moduli visibili e ordine.
//! Modulo di Oggi.

use crate::store::{rows, s};
use crate::{Area, CoreError, CoreResult};
use rusqlite::Connection;
use serde_json::{json, Value};

pub const AREA: Area = Area {
    name: "today",
    migrations: &[
        "CREATE TABLE today_modules (module TEXT PRIMARY KEY, position INTEGER NOT NULL, visible INTEGER NOT NULL DEFAULT 1);",
        "CREATE TABLE today_state (key TEXT PRIMARY KEY, value TEXT NOT NULL);",
        "CREATE TABLE today_checklist (date TEXT NOT NULL, item TEXT NOT NULL, done INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (date, item));",
    ],
    tables: &["today_modules", "today_state", "today_checklist"],
    handle,
    summary,
    seed_demo,
};

/// Moduli di Oggi con la visibilità di partenza. Psiche, peso e scadenze si attivano da «Personalizza».
pub const DEFAULT_MODULES: [(&str, bool); 7] = [
    ("summaries", true), ("mind", false), ("day", true), ("checklist", true),
    ("next_session", true), ("measurements", false), ("deadlines", false),
];
/// Moduli tolti da Oggi. I dispositivi con la versione vecchia li mandano ancora: si ignorano, non sono un errore.
const RETIRED_MODULES: [&str; 2] = ["recovery", "sources"];

/// Voci della checklist leggera di Oggi: chiavi stabili, etichette nelle app. Nessuna voce è un voto:
/// spuntare o no non cambia nessun punteggio, perché non ce n'è uno.
pub const CHECKLIST_ITEMS: [&str; 4] = ["diary", "workout", "sleep", "tomorrow"];

/// Inizio e fine del righello della giornata, in minuti dalla mezzanotte (06:00–22:00).
const RULER_FROM: i64 = 6 * 60;
const RULER_TO: i64 = 22 * 60;

fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        // Nei tre comandi `today?` è il giorno vero (di base l'orologio): solo lì il check-in di Psiche che manca conta come da fare.
        // { date, now?: "HH:MM", today? } → { date, empty, timeline_empty, first_run, modules, training, nutrition, health,
        //   timeline: [{ time, kind: meal|workout|appointment, area, title, kcal?, id?, planned }],
        //   ruler: { events: [{ time, pos, planned }], now: { time, pos, in_range }|null },
        //   weight: { value, unit, date, change }|null; training.next.top_set = migliore serie dell'ultima seduta del primo esercizio,
        //   completion: { value: 0…1|null, count, items: [{ area, done, total, value }] },  // fatto / previsto; null = niente di previsto
        //   agenda: [{ kind: meal|workout|session|appointment|deadline, area, id?, time|null, title, state: done|planned|active, kcal?, duration_s?, place? }],
        //   progress: [{ key: sessions|kcal|weight, area, done, planned, days?, date? }],  // registrato accanto al piano, al massimo tre
        //   deadlines: { overdue, items: [{ id, title, due, precision, overdue }] } }
        "day" => day(conn, s(a, "date")?, a["now"].as_str(), crate::progress::real_day(a)?),
        // la pagina Oggi: adesso, più tardi, già fatto, settimana per area (vedi `today_page.rs`)
        "page" => crate::today_page::page(conn, a),
        // { date, days?: 1…92 (30) } → { from, to, days: [{ date, future, completion, goal_current, kcal, agenda }], summary }
        // gli ultimi giorni fino a `date`; goal_current = quel giorno non c'era un obiettivo, vale quello di adesso
        "days" => crate::progress::last(conn, s(a, "date")?, a["days"].as_i64().unwrap_or(30), crate::progress::real_day(a)?),
        // { date, month?: "2026-12" } → { month, from, to, previous|null, next|null, goal_current, days, summary }
        // il mese intero, al massimo tre indietro da `date`; summary: { workouts, logged_days, average_kcal|null, appointments, deadlines }
        "month" => crate::progress::month(conn, s(a, "date")?, a["month"].as_str(), crate::progress::real_day(a)?),
        // → [{ module, visible }] nell'ordine salvato; i moduli mancanti seguono con la visibilità di partenza
        "modules.get" => modules(conn),
        // { modules: [{ module, visible }] } nell'ordine voluto; nomi sconosciuti o ripetuti → errore
        "modules.set" => {
            let list = a["modules"].as_array().ok_or_else(|| CoreError::arg("modules"))?;
            let mut seen: Vec<&str> = Vec::new();
            for m in list {
                let name = m["module"].as_str().ok_or_else(|| CoreError::arg("module"))?;
                if RETIRED_MODULES.contains(&name) {
                    continue;
                }
                if !DEFAULT_MODULES.iter().any(|(d, _)| *d == name) || seen.contains(&name) {
                    return Err(CoreError::arg("module"));
                }
                seen.push(name);
            }
            let tx = conn.unchecked_transaction()?;
            tx.execute("DELETE FROM today_modules", [])?;
            for (k, m) in list.iter().filter(|m| !RETIRED_MODULES.iter().any(|r| m["module"] == *r)).enumerate() {
                tx.execute("INSERT INTO today_modules (module, position, visible) VALUES (?1,?2,?3)", (s(m, "module")?, k as i64, flag(&m["visible"])))?;
            }
            tx.commit()?;
            modules(conn)
        }
        // Ripristina ordine e visibilità di partenza.
        "modules.reset" => {
            conn.execute("DELETE FROM today_modules", [])?;
            modules(conn)
        }
        // { date, item, done } → checklist del giorno aggiornata; item fuori da CHECKLIST_ITEMS → errore
        "checklist.set" => {
            let (date, item) = (s(a, "date")?, s(a, "item")?);
            crate::progress::date(date)?;
            if !CHECKLIST_ITEMS.contains(&item) {
                return Err(CoreError::arg("item"));
            }
            conn.execute(
                "INSERT INTO today_checklist (date, item, done) VALUES (?1, ?2, ?3)
                 ON CONFLICT (date, item) DO UPDATE SET done = excluded.done",
                (date, item, flag(&a["done"])),
            )?;
            checklist(conn, date)
        }
        // Chiude l'invito del primo avvio: da qui in poi, archivio vuoto = «giornata vuota».
        "first_run.done" => {
            conn.execute("INSERT OR REPLACE INTO today_state (key, value) VALUES ('first_run_done', '1')", [])?;
            Ok(json!({ "done": true }))
        }
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: today.{cmd}"))),
    }
}

/// Accetta true/false e 0/1.
fn flag(v: &Value) -> i64 {
    match v {
        Value::Bool(b) => *b as i64,
        other => (other.as_i64().unwrap_or(1) != 0) as i64,
    }
}

fn modules(conn: &Connection) -> CoreResult<Value> {
    let mut out = rows(conn, "SELECT module, visible FROM today_modules ORDER BY position", [])?;
    out.retain(|m| !RETIRED_MODULES.iter().any(|r| m["module"] == *r));
    for (name, visible) in DEFAULT_MODULES {
        if !out.iter().any(|m| m["module"] == name) {
            out.push(json!({ "module": name, "visible": visible as i64 }));
        }
    }
    Ok(json!(out))
}

/// «HH:MM» → minuti dalla mezzanotte.
fn minutes(t: &str) -> Option<i64> {
    let (h, m) = t.get(..5)?.split_once(':')?;
    let (h, m) = (h.parse::<i64>().ok()?, m.parse::<i64>().ok()?);
    (h < 24 && m < 60).then_some(h * 60 + m)
}

/// Posizione sul righello 06–22, da 0 a 1 (limitata agli estremi).
pub fn ruler_pos(min: i64) -> f64 {
    ((min - RULER_FROM) as f64 / (RULER_TO - RULER_FROM) as f64).clamp(0.0, 1.0)
}

/// True se l'archivio non contiene nessun dato utente in nessuna area.
fn no_data(conn: &Connection) -> CoreResult<bool> {
    for table in ["programs", "workouts", "diary", "appointments", "documents", "body_metrics", "measurements", "mind_checkins", "mind_entries"] {
        let n: i64 = conn.query_row(&format!("SELECT COUNT(*) FROM {table}"), [], |r| r.get(0))?;
        if n > 0 {
            return Ok(false);
        }
    }
    Ok(true)
}

/// Ultimo peso registrato e variazione rispetto al precedente (kg, un decimale).
fn weight(conn: &Connection) -> CoreResult<Value> {
    let w = rows(conn, "SELECT date, value, unit FROM body_metrics WHERE kind = 'weight' ORDER BY date DESC, id DESC LIMIT 2", [])?;
    let Some(last) = w.first() else { return Ok(Value::Null) };
    let change = w.get(1).and_then(|p| Some(((last["value"].as_f64()? - p["value"].as_f64()?) * 10.0).round() / 10.0));
    Ok(json!({ "value": last["value"], "unit": last["unit"], "date": last["date"], "change": change }))
}

/// Serie di riferimento per «Ultima serie» di Oggi: la migliore (carico più alto, poi più ripetizioni)
/// del primo esercizio della prossima seduta, nell'ultima seduta fatta che lo contiene.
fn reference_set(conn: &Connection, next: &Value) -> CoreResult<Value> {
    let Some(ex) = next["day"]["exercises"][0]["exercise_id"].as_i64() else { return Ok(Value::Null) };
    let r = rows(conn, "SELECT s.load_kg, s.reps FROM workout_sets s WHERE s.done = 1 AND s.set_type != 'warmup' AND s.exercise_id = ?1
        AND s.workout_id = (SELECT w.id FROM workouts w JOIN workout_sets x ON x.workout_id = w.id
            WHERE w.status = 'done' AND x.exercise_id = ?1 AND x.done = 1 ORDER BY w.started_at DESC LIMIT 1)
        ORDER BY s.load_kg DESC, s.reps DESC LIMIT 1", [ex])?;
    Ok(r.into_iter().next().unwrap_or(Value::Null))
}

fn day(conn: &Connection, date: &str, now: Option<&str>, real: chrono::NaiveDate) -> CoreResult<Value> {
    let now_min = match now {
        Some(t) => Some(minutes(t).ok_or_else(|| CoreError::arg("now"))?),
        None => None,
    };
    let mut t = (crate::training::AREA.summary)(conn, date)?;
    if !t["next"].is_null() {
        t["next"]["top_set"] = reference_set(conn, &t["next"])?;
    }
    let n = (crate::nutrition::AREA.summary)(conn, date)?;
    // Versione pubblica (feature `store`): le voci di Salute arrivate dalla sincronizzazione restano nell'archivio, qui non compaiono.
    let h = if cfg!(feature = "store") { Value::Null } else { (crate::health::AREA.summary)(conn, date)? };
    let mut timeline = Vec::new();
    for m in n["meals"].as_array().cloned().unwrap_or_default() {
        timeline.push(json!({ "time": m["time"], "kind": "meal", "area": "nutrition", "title": m["meal"], "kcal": m["kcal"], "planned": m["planned"] }));
    }
    for w in t["today"].as_array().cloned().unwrap_or_default() {
        let time = w["started_at"].as_str().and_then(|x| x.get(11..16)).map(str::to_string);
        timeline.push(json!({ "time": time, "kind": "workout", "area": "training", "id": w["id"], "title": w["name"], "duration_s": w["duration_s"], "planned": false }));
    }
    for ap in h["today"].as_array().cloned().unwrap_or_default() {
        let time = ap["starts_at"].as_str().and_then(|x| x.get(11..16)).map(str::to_string);
        timeline.push(json!({ "time": time, "kind": "appointment", "area": "health", "id": ap["id"], "title": ap["title"], "place": ap["place"], "planned": true }));
    }
    timeline.sort_by(|x, y| x["time"].as_str().unwrap_or("99").cmp(y["time"].as_str().unwrap_or("99")));
    let events: Vec<Value> = timeline
        .iter()
        .filter_map(|e| {
            let time = e["time"].as_str()?;
            Some(json!({ "time": time, "pos": ruler_pos(minutes(time)?), "planned": e["planned"], "area": e["area"] }))
        })
        .collect();
    let now_marker = now_min.map(|m| json!({ "time": now, "pos": ruler_pos(m), "in_range": (RULER_FROM..=RULER_TO).contains(&m) }));
    let timeline_empty = timeline.is_empty();
    let empty = timeline_empty && t["next"].is_null() && h["next_appointment"].is_null();
    let done: i64 = conn.query_row("SELECT COUNT(*) FROM today_state WHERE key = 'first_run_done'", [], |r| r.get(0))?;
    let first_run = done == 0 && no_data(conn)?;
    let on = crate::progress::date(date)?;
    let mut brief = crate::progress::days(conn, on, on, on, real)?.remove(0);
    Ok(json!({
        "completion": brief["completion"].take(), "agenda": brief["agenda"].take(),
        "progress": crate::progress::facts(conn, on)?, "deadlines": crate::progress::deadlines(conn, date)?,
        "date": date, "empty": empty, "timeline_empty": timeline_empty, "first_run": first_run, "modules": modules(conn)?,
        "training": t, "nutrition": n, "health": h, "timeline": timeline,
        "mind": mind(conn, date)?,
        "recovery": recovery(conn, date)?, "checklist": checklist(conn, date)?,
        "sources": sources(conn)?, "horizon": horizon(conn, date)?,
        "ruler": { "events": events, "now": now_marker }, "weight": weight(conn)?,
    }))
}

/// Psiche in Oggi, solo fatti minimi: check-in fatto o no e voci del giorno per tipo e ora.
/// Niente valori 1-5, note, titoli o testi (restano nella sezione Psiche), niente piano o contatti
/// (fuori anche da MCP), nessun punteggio o giudizio. Via MCP le tabelle mind_* sono sensibili:
/// con Salute/Psiche chiuse all'IA il guard le nasconde e qui arriva il vuoto, non un conteggio vero.
fn mind(conn: &Connection, date: &str) -> CoreResult<Value> {
    let checkin: i64 = conn.query_row("SELECT COUNT(*) FROM mind_checkins WHERE date = ?1", [date], |r| r.get(0))?;
    let entries = rows(conn, "SELECT kind, substr(at, 12, 5) AS time, minutes, completed FROM mind_entries WHERE date = ?1 ORDER BY at", [date])?;
    Ok(json!({ "checkin_done": checkin > 0, "entries": entries }))
}

/// Recupero descrittivo, senza voto: ultima notte registrata, media delle ultime notti registrate,
/// ultima frequenza cardiaca se presente. Solo fatti e date; nessuna soglia, nessun «bene/male».
fn recovery(conn: &Connection, date: &str) -> CoreResult<Value> {
    // Versione pubblica (feature `store`): sonno e frequenza restano nell'archivio, qui non compaiono.
    if cfg!(feature = "store") {
        return Ok(json!({ "sleep": null, "sleep_average": null, "nights": 0, "heart_rate": null }));
    }
    // Una notte per giorno: se lo stesso giorno ha più registrazioni (a mano e da Apple Salute) vale l'ultima,
    // altrimenti la media «delle ultime notti» conterebbe due volte la stessa notte. Sempre in ore: l'unità è libera, e
    // un'IA può aver scritto i minuti.
    let nights = rows(conn, "SELECT value, unit, day FROM (
            SELECT CASE WHEN lower(unit) IN ('min', 'minuti', 'minutes') THEN round(value / 60.0, 1) ELSE value END AS value, 'h' AS unit,
                substr(at, 1, 10) AS day, ROW_NUMBER() OVER (PARTITION BY substr(at, 1, 10) ORDER BY at DESC, id DESC) AS n
            FROM measurements WHERE kind = 'sleep' AND substr(at, 1, 10) <= ?1)
        WHERE n = 1 ORDER BY day DESC LIMIT 7", [date])?;
    let heart = rows(conn, "SELECT value, unit, substr(at, 1, 10) AS day FROM measurements
        WHERE kind = 'heart_rate' AND substr(at, 1, 10) <= ?1 ORDER BY at DESC, id DESC LIMIT 1", [date])?;
    let average = (!nights.is_empty()).then(|| {
        let sum: f64 = nights.iter().filter_map(|n| n["value"].as_f64()).sum();
        (sum / nights.len() as f64 * 10.0).round() / 10.0
    });
    Ok(json!({
        "sleep": nights.first().map(|n| json!({ "hours": n["value"], "unit": n["unit"], "date": n["day"] })),
        "sleep_average": average, "nights": nights.len(),
        "heart_rate": heart.first().map(|n| json!({ "value": n["value"], "unit": n["unit"], "date": n["day"] })),
    }))
}

/// Checklist del giorno: tutte le voci, spuntate o no. Le spunte sono scelte dell'utente, non dedotte dai dati.
fn checklist(conn: &Connection, date: &str) -> CoreResult<Value> {
    let saved = rows(conn, "SELECT item, done FROM today_checklist WHERE date = ?1", [date])?;
    Ok(json!(CHECKLIST_ITEMS.iter().map(|item| {
        let done = saved.iter().find(|r| r["item"] == *item).map(|r| r["done"].as_i64().unwrap_or(0) != 0).unwrap_or(false);
        json!({ "item": item, "done": done })
    }).collect::<Vec<_>>()))
}

/// Fonti collegate, con stato onesto: archivio locale sempre presente; Apple Salute, che l'app
/// iPhone legge facoltativamente (stato dai valori già importati, `source = 'apple_health'`);
/// sincronizzazione tra dispositivi dallo stato reale del collegamento; IA via MCP dichiarata
/// dalle app (il nucleo non conosce l'indirizzo). Nessuna fonte wearable inventata: Garmin/Whoop
/// compaiono solo quando esisteranno davvero. Versione pubblica (`store`): Apple Salute non compare.
fn sources(conn: &Connection) -> CoreResult<Value> {
    let link = rows(conn, "SELECT state, last_sync_at FROM _sync_link WHERE id = 1", [])?;
    let (state, last) = link.first().map(|l| (l["state"].clone(), l["last_sync_at"].clone())).unwrap_or((json!("unlinked"), Value::Null));
    let mut out = vec![json!({ "key": "archive", "state": "local" })];
    if !cfg!(feature = "store") {
        let imported = rows(conn, "SELECT substr(MAX(at), 1, 10) AS day FROM measurements WHERE source = 'apple_health'", [])?;
        let day = imported.first().map(|r| r["day"].clone()).unwrap_or(Value::Null);
        let state = if day.is_null() { "available" } else { "imported" };
        out.push(json!({ "key": "apple_health", "state": state, "last_imported_on": day }));
    }
    out.push(json!({ "key": "sync", "state": state, "last_sync_at": last }));
    out.push(json!({ "key": "ai", "state": "app_declared" }));
    Ok(json!(out))
}

/// Orizzonte: obiettivo di peso in corso e prossima scadenza, con i giorni che mancano. Fatti, non promesse.
fn horizon(conn: &Connection, date: &str) -> CoreResult<Value> {
    let goal = rows(conn, "SELECT start_date, start_kg, target_kg FROM weight_goals
        WHERE ended_on IS NULL AND start_date <= ?1 ORDER BY start_date DESC, id DESC LIMIT 1", [date])?;
    // Versione pubblica (`store`): le scadenze restano nell'archivio, qui non compaiono.
    let next = if cfg!(feature = "store") { Vec::new() } else {
        rows(conn, "SELECT title, due FROM deadlines WHERE done_at IS NULL AND due >= ?1 ORDER BY due LIMIT 1", [date])?
    };
    let on = crate::progress::date(date)?;
    let deadline = next.first().and_then(|d| {
        let due = crate::progress::date(d["due"].as_str()?).ok()?;
        Some(json!({ "title": d["title"], "due": d["due"], "days": (due - on).num_days() }))
    });
    Ok(json!({ "weight_goal": goal.first(), "next_deadline": deadline }))
}

fn summary(_conn: &Connection, _date: &str) -> CoreResult<Value> {
    Ok(json!({}))
}

fn seed_demo(_conn: &Connection) -> CoreResult<()> {
    Ok(())
}

#[cfg(test)]
mod tests {
    use crate::{dispatch, store};
    use serde_json::json;

    #[test]
    fn design_day() {
        let c = store::open(":memory:").unwrap();
        let empty = dispatch(&c, "today.day", &json!({ "date": "2026-12-04" })).unwrap();
        assert_eq!(empty["empty"], true);
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        let d = dispatch(&c, "today.day", &json!({ "date": "2026-12-04" })).unwrap();
        assert_eq!(d["empty"], false);
        assert_eq!(d["nutrition"]["kcal"], 1320.0);
        assert_eq!(d["training"]["next"]["day"]["name"], "Spinta A");
        let tl = d["timeline"].as_array().unwrap();
        assert_eq!(tl.len(), 3);
        assert_eq!(tl[0]["time"], "07:30");
        assert_eq!(tl[2]["planned"], true);
    }

    #[test]
    fn modules_order_persists() {
        let c = store::open(":memory:").unwrap();
        let first = dispatch(&c, "today.modules.get", &json!({})).unwrap();
        assert_eq!(first.as_array().unwrap().len(), 7);
        assert_eq!(first[0]["module"], "summaries");
        assert_eq!(first[1]["module"], "mind");
        assert_eq!(first[1]["visible"], 0);
        dispatch(&c, "today.modules.set", &json!({ "modules": [{ "module": "day", "visible": true }, { "module": "summaries", "visible": false }] })).unwrap();
        let m = dispatch(&c, "today.modules.get", &json!({})).unwrap();
        assert_eq!(m[0]["module"], "day");
        assert_eq!(m[1]["visible"], 0);
        // I moduli non salvati seguono, con la visibilità di partenza.
        assert_eq!(m.as_array().unwrap().len(), 7);
        assert_eq!(m[2]["module"], "mind");
        assert_eq!(m[2]["visible"], 0);
        // L'ordine sopravvive alla lettura dentro today.day.
        let d = dispatch(&c, "today.day", &json!({ "date": "2026-12-04" })).unwrap();
        assert_eq!(d["modules"][0]["module"], "day");
        let r = dispatch(&c, "today.modules.reset", &json!({})).unwrap();
        assert_eq!(r[0]["module"], "summaries");
        assert_eq!(r[1]["module"], "mind");
        assert_eq!(r[1]["visible"], 0);
    }

    /// «Sonno e recupero» e «Fonti e orizzonte» non sono più in Oggi. Le righe arrivate da un dispositivo con la
    /// versione vecchia non si vedono, non danno errore e non bloccano il salvataggio.
    #[test]
    fn retired_modules_are_ignored_not_refused() {
        let c = store::open(":memory:").unwrap();
        c.execute_batch("INSERT INTO today_modules (module, position, visible) VALUES ('sources', 0, 1), ('day', 1, 1), ('recovery', 2, 1), ('mind', 3, 1);").unwrap();
        let names = |v: &serde_json::Value| v.as_array().unwrap().iter().map(|m| m["module"].as_str().unwrap().to_string()).collect::<Vec<_>>();
        let list = dispatch(&c, "today.modules.get", &json!({})).unwrap();
        assert_eq!(names(&list)[..2], ["day", "mind"]);
        assert_eq!(list.as_array().unwrap().len(), 7);
        let day = dispatch(&c, "today.day", &json!({ "date": "2026-12-04" })).unwrap();
        assert_eq!(day["modules"], list);
        // Un elenco vecchio si salva senza le due voci.
        let old = json!({ "modules": [{ "module": "recovery", "visible": true }, { "module": "checklist", "visible": true }, { "module": "sources", "visible": true }] });
        assert_eq!(names(&dispatch(&c, "today.modules.set", &old).unwrap())[0], "checklist");
        assert_eq!(c.query_row("SELECT COUNT(*) FROM today_modules", [], |r| r.get::<_, i64>(0)).unwrap(), 1);
    }

    #[test]
    fn modules_set_rejects_unknown_and_duplicates() {
        let c = store::open(":memory:").unwrap();
        assert!(dispatch(&c, "today.modules.set", &json!({ "modules": [{ "module": "boh", "visible": true }] })).is_err());
        assert!(dispatch(&c, "today.modules.set", &json!({ "modules": [{ "module": "day" }, { "module": "day" }] })).is_err());
        assert!(dispatch(&c, "today.modules.set", &json!({})).is_err());
    }

    #[test]
    fn ruler_positions_match_design() {
        assert_eq!(super::ruler_pos(7 * 60 + 30), 0.09375);
        assert_eq!(super::ruler_pos(13 * 60), 0.4375);
        assert_eq!(super::ruler_pos(20 * 60 + 30), 0.90625);
        assert!((super::ruler_pos(17 * 60 + 12) - 0.7).abs() < 1e-9);
        assert_eq!(super::ruler_pos(5 * 60), 0.0);
        assert_eq!(super::ruler_pos(23 * 60), 1.0);
        assert_eq!(super::minutes("17:12"), Some(1032));
        assert_eq!(super::minutes("25:00"), None);
        assert_eq!(super::minutes("x"), None);
    }

    #[test]
    fn day_ruler_weight_and_sections() {
        let c = store::open(":memory:").unwrap();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        let d = dispatch(&c, "today.day", &json!({ "date": "2026-12-04", "now": "17:12" })).unwrap();
        assert_eq!(d["first_run"], false);
        assert_eq!(d["timeline_empty"], false);
        assert_eq!(d["ruler"]["now"]["pos"].as_f64().unwrap(), 0.7);
        assert_eq!(d["ruler"]["now"]["in_range"], true);
        let ev = d["ruler"]["events"].as_array().unwrap();
        assert_eq!(ev.len(), 3);
        assert_eq!(ev[0]["pos"], 0.09375);
        assert_eq!(ev[2]["planned"], true);
        assert_eq!(d["weight"]["value"], 78.0);
        assert_eq!(d["weight"]["change"], -0.3);
        assert_eq!(d["nutrition"]["goal_kcal"], 2200.0);
        assert_eq!(d["training"]["next"]["order"], json!(["Spinta A", "Tirata A", "Gambe A"]));
        if !cfg!(feature = "store") {
            assert_eq!(d["health"]["next_appointment"]["starts_at"], "2026-12-10T16:00:00");
        }
        assert_eq!(d["training"]["next"]["top_set"]["load_kg"], 62.5);
        assert_eq!(d["training"]["next"]["top_set"]["reps"], 8);
        assert!(dispatch(&c, "today.day", &json!({ "date": "2026-12-04", "now": "99:99" })).is_err());
    }

    #[cfg(not(feature = "store"))]
    #[test]
    fn day_with_appointment_and_workout_today() {
        let c = store::open(":memory:").unwrap();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        let d = dispatch(&c, "today.day", &json!({ "date": "2026-12-10", "now": "09:00" })).unwrap();
        let tl = d["timeline"].as_array().unwrap();
        assert_eq!(tl.len(), 1);
        assert_eq!(tl[0]["kind"], "appointment");
        assert_eq!(tl[0]["time"], "16:00");
        assert_eq!(tl[0]["area"], "health");
    }

    /// Versione pubblica: visite e scadenze arrivate da un'altra build restano nell'archivio e non compaiono in nessuna lettura di Oggi.
    #[cfg(feature = "store")]
    #[test]
    fn store_day_never_shows_health() {
        let c = store::open(":memory:").unwrap();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        c.execute_batch("INSERT INTO appointments (title, starts_at, status) VALUES ('Visita inventata','2026-12-04T10:00:00','scheduled');
            INSERT INTO deadlines (title, kind, due) VALUES ('Scadenza inventata','Altro','2026-12-04');").unwrap();
        for (cmd, args) in [("today.day", json!({ "date": "2026-12-04", "now": "17:12" })), ("today.days", json!({ "date": "2026-12-10", "days": 14 })), ("today.month", json!({ "date": "2026-12-10" }))] {
            let d = dispatch(&c, cmd, &args).unwrap().to_string();
            assert!(!d.contains("inventata") && !d.contains("\"appointment\"") && !d.contains("\"deadline\""), "{cmd}: {d}");
        }
        let d = dispatch(&c, "today.day", &json!({ "date": "2026-12-04" })).unwrap();
        assert!(d["health"].is_null() && d["deadlines"]["items"].as_array().unwrap().is_empty());
        assert!(d["completion"]["items"].as_array().unwrap().iter().all(|i| i["area"] != "health"));
        assert_eq!(dispatch(&c, "health.deadlines.list", &json!({})).unwrap().to_string().matches("Scadenza inventata").count(), 1);
    }

    #[test]
    fn empty_archive_is_first_run_then_empty_day() {
        let c = store::open(":memory:").unwrap();
        let d = dispatch(&c, "today.day", &json!({ "date": "2026-12-04", "now": "10:00" })).unwrap();
        assert_eq!(d["first_run"], true);
        assert_eq!(d["timeline_empty"], true);
        assert!(d["weight"].is_null());
        dispatch(&c, "today.first_run.done", &json!({})).unwrap();
        let d = dispatch(&c, "today.day", &json!({ "date": "2026-12-04" })).unwrap();
        assert_eq!(d["first_run"], false);
        assert_eq!(d["empty"], true);
        assert!(d["ruler"]["now"].is_null());
        // Con dati, anche senza la chiusura dell'invito, non è primo avvio.
        dispatch(&c, "system.reset_all", &json!({})).unwrap();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        assert_eq!(dispatch(&c, "today.day", &json!({ "date": "2026-12-20" })).unwrap()["first_run"], false);
        // «Cancella tutto» riporta al primo avvio.
        dispatch(&c, "system.reset_all", &json!({})).unwrap();
        assert_eq!(dispatch(&c, "today.day", &json!({ "date": "2026-12-04" })).unwrap()["first_run"], true);
    }

    #[cfg(not(feature = "store"))]
    #[test]
    fn recovery_is_descriptive_without_score() {
        let c = store::open(":memory:").unwrap();
        let empty = dispatch(&c, "today.day", &json!({ "date": "2026-12-04" })).unwrap();
        assert!(empty["recovery"]["sleep"].is_null());
        assert_eq!(empty["recovery"]["nights"], 0);
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        let d = dispatch(&c, "today.day", &json!({ "date": "2026-12-04" })).unwrap();
        // Demo: notti 5.5, 7.5, 7.0, 7.2, 6.8 fino al 4/12; ultima 6.8, media 6.8. Nessuna chiave di voto.
        assert_eq!(d["recovery"]["sleep"]["hours"], 6.8);
        assert_eq!(d["recovery"]["sleep"]["date"], "2026-12-04");
        assert_eq!(d["recovery"]["nights"], 5);
        assert_eq!(d["recovery"]["sleep_average"], 6.8);
        assert!(d["recovery"].get("score").is_none());
        assert!(d["recovery"].get("readiness").is_none());
    }

    #[cfg(not(feature = "store"))]
    #[test]
    fn sleep_average_counts_each_night_once() {
        let c = store::open(":memory:").unwrap();
        // Dati inventati: il 4/12 ha due registrazioni, vale l'ultima. Otto notti: la media ne usa sette.
        for (at, hours) in [("2026-12-04T07:00:00", 2.0), ("2026-12-04T08:00:00", 8.0), ("2026-12-03T07:00:00", 6.0)] {
            dispatch(&c, "health.measurements.save", &json!({ "kind": "sleep", "value": hours, "at": at })).unwrap();
        }
        let r = dispatch(&c, "today.day", &json!({ "date": "2026-12-04" })).unwrap()["recovery"].clone();
        assert_eq!((r["nights"].clone(), r["sleep"]["hours"].clone(), r["sleep_average"].clone()), (json!(2), json!(8.0), json!(7.0)));
        for day in 26..=30 {
            dispatch(&c, "health.measurements.save", &json!({ "kind": "sleep", "value": 7.0, "at": format!("2026-11-{day}T07:00:00") })).unwrap();
        }
        dispatch(&c, "health.measurements.save", &json!({ "kind": "sleep", "value": 1.0, "at": "2026-11-20T07:00:00" })).unwrap();
        let r = dispatch(&c, "today.day", &json!({ "date": "2026-12-04" })).unwrap()["recovery"].clone();
        assert_eq!((r["nights"].clone(), r["sleep_average"].clone()), (json!(7), json!(7.0)));
        dispatch(&c, "health.measurements.save", &json!({ "kind": "sleep", "value": 420, "unit": "min", "at": "2026-12-05T07:00:00" })).unwrap();
        let r = dispatch(&c, "today.day", &json!({ "date": "2026-12-05" })).unwrap()["recovery"].clone();
        assert_eq!((r["sleep"]["hours"].clone(), r["sleep"]["unit"].clone(), r["sleep_average"].clone()), (json!(7.0), json!("h"), json!(7.0)));
    }

    #[test]
    fn checklist_toggles_persist_per_day() {
        let c = store::open(":memory:").unwrap();
        let d = dispatch(&c, "today.day", &json!({ "date": "2026-12-04" })).unwrap();
        assert_eq!(d["checklist"].as_array().unwrap().len(), 4);
        assert_eq!(d["checklist"][0]["done"], false);
        let set = dispatch(&c, "today.checklist.set", &json!({ "date": "2026-12-04", "item": "diary", "done": true })).unwrap();
        assert_eq!(set[0]["done"], true);
        let again = dispatch(&c, "today.day", &json!({ "date": "2026-12-04" })).unwrap();
        assert_eq!(again["checklist"][0]["done"], true);
        // Un altro giorno riparte da zero; voci sconosciute e date rotte sono errori.
        let other = dispatch(&c, "today.day", &json!({ "date": "2026-12-05" })).unwrap();
        assert_eq!(other["checklist"][0]["done"], false);
        assert!(dispatch(&c, "today.checklist.set", &json!({ "date": "2026-12-04", "item": "boh", "done": true })).is_err());
        assert!(dispatch(&c, "today.checklist.set", &json!({ "date": "ieri", "item": "diary", "done": true })).is_err());
    }

    #[test]
    fn sources_and_horizon_are_honest() {
        let c = store::open(":memory:").unwrap();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        let d = dispatch(&c, "today.day", &json!({ "date": "2026-12-04" })).unwrap();
        let keys: Vec<&str> = d["sources"].as_array().unwrap().iter().map(|s| s["key"].as_str().unwrap()).collect();
        // Apple Salute esiste davvero (lettura facoltativa iPhone): dichiarata, con stato dai valori importati.
        // Garmin/Whoop no: nessuna fonte wearable inventata. Versione pubblica: Apple Salute non compare.
        if cfg!(feature = "store") {
            assert_eq!(keys, ["archive", "sync", "ai"]);
            assert!(d["horizon"]["next_deadline"].is_null());
            assert!(d["recovery"]["sleep"].is_null());
        } else {
            assert_eq!(keys, ["archive", "apple_health", "sync", "ai"]);
            assert!(["available", "imported"].contains(&d["sources"][1]["state"].as_str().unwrap()));
            assert!(d["horizon"]["next_deadline"]["days"].as_i64().unwrap() >= 0);
        }
        assert_eq!(d["sources"][0]["state"], "local");
        assert!(!keys.iter().any(|k| ["garmin", "whoop"].contains(k)));
    }

    #[test]
    fn day_without_entries_keeps_next_session() {
        let c = store::open(":memory:").unwrap();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        let d = dispatch(&c, "today.day", &json!({ "date": "2026-12-20", "now": "11:00" })).unwrap();
        assert_eq!(d["timeline_empty"], true);
        assert_eq!(d["empty"], false);
        assert_eq!(d["training"]["next"]["day"]["name"], "Spinta A");
    }
    #[cfg(not(feature = "store"))]
    #[test]
    fn mind_in_today_is_descriptive_without_text_or_score() {
        let c = store::open(":memory:").unwrap();
        let empty = dispatch(&c, "today.day", &json!({ "date": "2026-12-04" })).unwrap();
        assert_eq!(empty["mind"]["checkin_done"], false);
        assert_eq!(empty["mind"]["entries"].as_array().unwrap().len(), 0);
        // Modulo Psiche spento di partenza: si accende da Personalizza, come il recupero.
        assert!(empty["modules"].as_array().unwrap().iter().any(|m| m["module"] == "mind" && m["visible"] == 0));
        dispatch(&c, "mind.checkin.save", &json!({ "date": "2026-12-04", "stress": 4, "note": "testo inventato riservato", "preview": false })).unwrap();
        dispatch(&c, "mind.entries.save", &json!({ "kind": "pause", "at": "2026-12-04T15:30:00", "title": "titolo inventato", "body": "corpo inventato riservato", "minutes": 5, "completed": true, "preview": false })).unwrap();
        let d = dispatch(&c, "today.day", &json!({ "date": "2026-12-04" })).unwrap();
        assert_eq!(d["mind"]["checkin_done"], true);
        assert_eq!(d["mind"]["entries"][0]["kind"], "pause");
        assert_eq!(d["mind"]["entries"][0]["time"], "15:30");
        let text = d["mind"].to_string();
        for forbidden in ["stress", "note", "title", "body", "score", "riservato", "inventato"] {
            assert!(!text.contains(forbidden), "today.mind non deve contenere {forbidden}: {text}");
        }
    }
}
