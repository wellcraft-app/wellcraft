//! Attività di cardio: un modulo solo per sette sport. Stanno in `workouts` con le altre sedute, quindi storico, settimana,
//! esportazione, sincronizzazione e cestino le conoscono già.
//!
//! - La corsa resta `kind = 'run'`, com'è sempre stata: le corse scritte prima non cambiano e il piano di corsa le riconosce.
//! - Gli altri sport sono `kind = 'cardio'` con lo sport in `sport`. Una versione vecchia dell'app li mostra nello storico con il
//!   loro nome e i minuti, senza lo sport.
//! - Le distanze sono sempre in metri: le unità e l'andatura sono di chi mostra.

use crate::store::{i, opt_f, opt_i, opt_s, row, rows, s};
use crate::{Area, CoreError, CoreResult};
use rusqlite::Connection;
use serde_json::{json, Value};

pub const AREA: Area = Area {
    name: "cardio",
    migrations: &["ALTER TABLE workouts ADD COLUMN sport TEXT; ALTER TABLE workouts ADD COLUMN elevation_m REAL;
        ALTER TABLE workouts ADD COLUMN pool_m REAL; ALTER TABLE workouts ADD COLUMN stroke_rate INTEGER; ALTER TABLE workouts ADD COLUMN level INTEGER;
        ALTER TABLE workouts ADD COLUMN effort INTEGER; ALTER TABLE workouts ADD COLUMN avg_bpm INTEGER;"],
    tables: &[],
    handle,
    summary: |_, _| Ok(Value::Null),
    seed_demo: |_| Ok(()),
};

/// (sport, nome, metri dell'andatura, il campo suo). Senza metri: velocità in km/h (0) o niente andatura (-1).
const SPORTS: [(&str, &str, i64, &str); 7] = [
    ("run", "Corsa", 1000, "elevation_m"),
    ("walk", "Camminata", 1000, "elevation_m"),
    ("cycle", "Ciclismo", 0, "elevation_m"),
    ("swim", "Nuoto", 100, "pool_m"),
    ("row", "Canottaggio", 500, "stroke_rate"),
    ("elliptical", "Ellittica", 0, "level"),
    ("other", "Altro sport", -1, "effort"),
];
/// I campi di un solo sport, con il valore più alto che ha senso. Fatica e livello sono numeri scritti dalla persona, mai giudizi dell'app.
const OWN: [(&str, f64); 5] = [("elevation_m", 20_000.0), ("pool_m", 100.0), ("stroke_rate", 100.0), ("level", 100.0), ("effort", 10.0)];

fn sport(name: &str) -> CoreResult<&'static (&'static str, &'static str, i64, &'static str)> {
    SPORTS.iter().find(|x| x.0 == name).ok_or_else(|| CoreError::arg("sport"))
}

/// Le righe di cardio, con sport e andatura calcolati. `pace_s`: secondi per `pace_m` metri; `speed_kmh` per bici ed ellittica.
const LIST: &str = "SELECT id, name, CASE WHEN kind = 'run' THEN 'run' ELSE COALESCE(sport, 'other') END AS sport, started_at, duration_s,
    distance_m, elevation_m, pool_m, stroke_rate, level, effort, avg_bpm, note, route IS NOT NULL AS has_route, run_plan_id FROM workouts WHERE status = 'done' AND kind IN ('run', 'cardio')";

fn with_pace(mut r: Value) -> Value {
    let per = SPORTS.iter().find(|x| Some(x.0) == r["sport"].as_str()).map_or(-1, |x| x.2);
    let (secs, meters) = (r["duration_s"].as_f64().unwrap_or(0.0), r["distance_m"].as_f64().unwrap_or(0.0));
    if secs > 0.0 && meters > 0.0 {
        if per > 0 {
            r["pace_s"] = json!((secs / meters * per as f64).round());
            r["pace_m"] = json!(per);
        } else if per == 0 {
            r["speed_kmh"] = json!((meters / secs * 36.0).round() / 10.0);
        }
    }
    r
}

/// Un numero facoltativo dentro i limiti di ciò che si può scrivere per davvero.
fn within(a: &Value, key: &str, max: f64) -> CoreResult<Option<f64>> {
    match opt_f(a, key) {
        Some(v) if !(0.0..=max).contains(&v) => Err(CoreError::arg(key)),
        Some(0.0) => Ok(None),
        v => Ok(v),
    }
}

/// `save {id?, sport, started_at, duration_s, name?, distance_m?, avg_bpm?, note?, preview?}` e il campo dello sport (`OWN`).
/// Serve solo la durata; un campo di un altro sport si ignora.
fn save(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let (key, title, _, mine) = *sport(s(a, "sport")?)?;
    let at = s(a, "started_at")?;
    if chrono::NaiveDateTime::parse_from_str(at, "%Y-%m-%dT%H:%M:%S").is_err() {
        return Err(CoreError::arg("started_at"));
    }
    let secs = i(a, "duration_s")?;
    if !(1..=604_800).contains(&secs) {
        return Err(CoreError::new("invalid_argument", "Scrivi quanto è durata."));
    }
    let distance = within(a, "distance_m", 2_000_000.0)?;
    let bpm = within(a, "avg_bpm", 250.0)?;
    let mut own = [None; 5];
    for (slot, (k, max)) in own.iter_mut().zip(OWN) {
        *slot = within(a, k, max)?.filter(|_| k == mine);
    }
    let [elevation, pool, strokes, level, effort] = own;
    let clean = |k: &str, max: usize| opt_s(a, k).map(|t| t.trim().chars().take(max).collect::<String>()).filter(|t| !t.is_empty());
    let name = clean("name", 80);
    if key == "other" && name.is_none() {
        return Err(CoreError::new("invalid_argument", "Scrivi che sport hai fatto."));
    }
    let name = name.unwrap_or_else(|| title.to_string());
    let note = clean("note", 2000);
    let kind = if key == "run" { "run" } else { "cardio" };
    let stored = (key != "run").then_some(key);
    // La seduta del piano di corsa: assente lascia com'era, 0 la toglie.
    let plan = opt_i(a, "run_plan_id").filter(|_| key == "run");
    if let Some(p) = plan.filter(|p| *p != 0) {
        if !conn.query_row("SELECT EXISTS(SELECT 1 FROM run_plan WHERE id = ?1)", [p], |r| r.get::<_, bool>(0))? {
            return Err(CoreError::arg("run_plan_id"));
        }
    }
    let id = opt_i(a, "id");
    if let Some(id) = id {
        let known: bool = conn.query_row("SELECT EXISTS(SELECT 1 FROM workouts WHERE id = ?1 AND status = 'done' AND kind IN ('run', 'cardio'))", [id], |r| r.get(0))?;
        if !known {
            return Err(CoreError::new("not_found", "Questa attività non c'è più."));
        }
    }
    if a["preview"] == true {
        return Ok(json!({ "preview": true, "activity": with_pace(json!({ "id": id, "name": name, "sport": key, "started_at": at, "duration_s": secs,
            "distance_m": distance, "elevation_m": elevation, "pool_m": pool, "stroke_rate": strokes, "level": level, "effort": effort, "avg_bpm": bpm, "note": note })) }));
    }
    let end = chrono::NaiveDateTime::parse_from_str(at, "%Y-%m-%dT%H:%M:%S").map_err(|_| CoreError::arg("started_at"))? + chrono::Duration::seconds(secs);
    let end = end.format("%Y-%m-%dT%H:%M:%S").to_string();
    let id = match id {
        Some(id) => {
            // Una corsa che diventa un altro sport lascia il piano di corsa; il percorso registrato resta suo.
            conn.execute("UPDATE workouts SET name = ?1, kind = ?2, sport = ?3, started_at = ?4, ended_at = ?5, duration_s = ?6, distance_m = ?7, elevation_m = ?8,
                pool_m = ?9, stroke_rate = ?10, level = ?11, effort = ?12, avg_bpm = ?13, note = ?14, run_plan_id = CASE WHEN ?2 = 'run' THEN CASE WHEN ?16 IS NULL THEN run_plan_id ELSE NULLIF(?16, 0) END END WHERE id = ?15",
                rusqlite::params![name, kind, stored, at, end, secs, distance, elevation, pool, strokes, level, effort, bpm, note, id, plan])?;
            id
        }
        None => {
            conn.execute("INSERT INTO workouts (name, kind, sport, started_at, ended_at, status, duration_s, distance_m, elevation_m, pool_m, stroke_rate, level, effort, avg_bpm, note, run_plan_id)
                VALUES (?1,?2,?3,?4,?5,'done',?6,?7,?8,?9,?10,?11,?12,?13,?14,NULLIF(?15, 0))", rusqlite::params![name, kind, stored, at, end, secs, distance, elevation, pool, strokes, level, effort, bpm, note, plan])?;
            conn.last_insert_rowid()
        }
    };
    Ok(json!({ "id": id, "activity": with_pace(row(conn, &format!("{LIST} AND id = ?1"), [id], "Attività")?) }))
}

fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        "sports" => Ok(json!(SPORTS.iter().map(|(k, n, per, mine)| json!({ "sport": k, "name": n, "pace_m": (*per > 0).then_some(per), "speed": *per == 0, "own": mine,
            "distance": *k != "other" })).collect::<Vec<_>>())),
        "save" => save(conn, a),
        // { from?, to?, sport?, limit? }, dalla più recente.
        "list" => Ok(json!(rows(conn, &format!("SELECT * FROM ({LIST}) WHERE (?1 IS NULL OR substr(started_at, 1, 10) >= ?1) AND (?2 IS NULL OR substr(started_at, 1, 10) <= ?2)
                AND (?3 IS NULL OR sport = ?3) ORDER BY started_at DESC, id DESC LIMIT ?4"),
            (opt_s(a, "from"), opt_s(a, "to"), opt_s(a, "sport"), opt_i(a, "limit").unwrap_or(200).clamp(1, 1000)))?.into_iter().map(with_pace).collect::<Vec<_>>())),
        "get" => Ok(with_pace(row(conn, &format!("{LIST} AND id = ?1"), [i(a, "id")?], "Attività")?)),
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: cardio.{cmd}"))),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{dispatch, store};

    fn save(c: &Connection, v: Value) -> Value {
        dispatch(c, "cardio.save", &v).unwrap()["activity"].clone()
    }
    fn code(c: &Connection, v: Value) -> String {
        dispatch(c, "cardio.save", &v).unwrap_err().code.to_string()
    }

    #[test]
    fn only_the_duration_is_needed_and_the_pace_follows_the_sport() {
        let c = store::open(":memory:").unwrap();
        let at = "2026-12-05T07:10:00";
        for (sport, ..) in SPORTS {
            let r = save(&c, json!({ "sport": sport, "started_at": at, "duration_s": 1800, "name": if sport == "other" { json!("Padel") } else { Value::Null } }));
            assert!(r["pace_s"].is_null() && r["speed_kmh"].is_null() && r["distance_m"].is_null(), "{sport}: senza distanza niente andatura");
            assert_eq!(r["sport"], sport);
        }
        for (sport, meters, secs, pace, per) in [("run", 5000, 1500, 300, 1000), ("walk", 3000, 2160, 720, 1000), ("swim", 1500, 1800, 120, 100), ("row", 2000, 480, 120, 500)] {
            let r = save(&c, json!({ "sport": sport, "started_at": at, "duration_s": secs, "distance_m": meters }));
            assert_eq!((r["pace_s"].as_f64(), r["pace_m"].as_i64()), (Some(pace as f64), Some(per)), "{sport}");
        }
        assert_eq!(save(&c, json!({ "sport": "cycle", "started_at": at, "duration_s": 3600, "distance_m": 27500 }))["speed_kmh"], 27.5);
        assert_eq!(save(&c, json!({ "sport": "elliptical", "started_at": at, "duration_s": 1800, "distance_m": 6000, "level": 8, "avg_bpm": 132 }))["speed_kmh"], 12.0);
        let x = save(&c, json!({ "sport": "other", "name": "Tennis", "started_at": at, "duration_s": 3600, "effort": 6, "level": 3 }));
        assert_eq!((x["effort"].as_i64(), x["level"].is_null()), (Some(6), true));
        // Il dislivello solo dove ha senso.
        assert!(save(&c, json!({ "sport": "swim", "started_at": at, "duration_s": 60, "elevation_m": 50 }))["elevation_m"].is_null());
        assert_eq!(save(&c, json!({ "sport": "cycle", "started_at": at, "duration_s": 60, "elevation_m": 350 }))["elevation_m"], 350.0);
    }

    #[test]
    fn wrong_values_are_refused_and_write_nothing() {
        let c = store::open(":memory:").unwrap();
        let ok = json!({ "sport": "walk", "started_at": "2026-12-05T07:10:00", "duration_s": 600 });
        for (k, v) in [("sport", json!("volo")), ("started_at", json!("ieri")), ("duration_s", json!(0)), ("duration_s", json!(-5)), ("distance_m", json!(-1)), ("elevation_m", json!(90000)), ("effort", json!(11)), ("avg_bpm", json!(900))] {
            let mut bad = ok.clone();
            bad[k] = v;
            assert_eq!(code(&c, bad), "invalid_argument", "{k}");
        }
        assert_eq!(code(&c, json!({ "sport": "other", "started_at": "2026-12-05T07:10:00", "duration_s": 600, "name": "  " })), "invalid_argument");
        assert_eq!(code(&c, json!({ "id": 99, "sport": "walk", "started_at": "2026-12-05T07:10:00", "duration_s": 600 })), "not_found");
        let mut look = ok;
        look["preview"] = json!(true);
        assert_eq!(dispatch(&c, "cardio.save", &look).unwrap()["preview"], true);
        assert_eq!(dispatch(&c, "cardio.list", &json!({})).unwrap(), json!([]));
    }

    /// Le corse di prima restano corse, si ritrovano nell'elenco e si correggono; le sedute di forza non si toccano da qui.
    #[test]
    fn runs_written_before_are_part_of_the_list() {
        let c = store::open(":memory:").unwrap();
        let run = dispatch(&c, "training.activity.save", &json!({ "kind": "run", "name": "Corsa vecchia", "started_at": "2026-12-01T07:00:00", "duration_s": 1500, "distance_m": 5000,
            "route": [[12.1, 9.1], [12.2, 9.2]] })).unwrap()["id"].clone();
        c.execute("INSERT INTO workouts (id, name, kind, started_at, status) VALUES (90, 'Spinta', 'strength', '2026-12-01T18:00:00', 'done')", []).unwrap();
        save(&c, json!({ "sport": "swim", "started_at": "2026-12-02T07:00:00", "duration_s": 1800 }));
        let l = dispatch(&c, "cardio.list", &json!({})).unwrap();
        assert_eq!(l.as_array().unwrap().iter().map(|x| x["sport"].as_str().unwrap()).collect::<Vec<_>>(), ["swim", "run"]);
        assert_eq!((l[1]["pace_s"].as_f64(), l[1]["has_route"].as_i64()), (Some(300.0), Some(1)));
        let r = save(&c, json!({ "id": run, "sport": "run", "started_at": "2026-12-01T07:00:00", "duration_s": 1500, "distance_m": 6000, "name": "Corsa corretta" }));
        assert_eq!((r["name"].as_str(), r["has_route"].as_i64()), (Some("Corsa corretta"), Some(1)), "il percorso resta");
        assert_eq!(code(&c, json!({ "id": 90, "sport": "walk", "started_at": "2026-12-01T07:00:00", "duration_s": 60 })), "not_found");
        // Nello storico e nel conto della settimana ci sono tutte.
        assert_eq!(dispatch(&c, "training.history.list", &json!({})).unwrap().as_array().unwrap().len(), 3);
    }
}
