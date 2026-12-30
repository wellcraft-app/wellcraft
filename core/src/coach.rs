//! Carico di partenza stimato e primo adattamento, come farebbe un allenatore: dalla capacità mostrata, con il motivo.
//!
//! Una stima non è un carico: esce a parte (`estimate` nella seduta) e si scrive solo se la persona la accetta.
//! Nessuna tabella nuova: si calcola in lettura dalle serie fatte. Regole e fonti: `docs/progressione-dinamica.md`.

use crate::calc;
use crate::store::rows;
use crate::CoreResult;
use rusqlite::Connection;
use serde_json::{json, Value};

/// Oltre questa riserva il RIR dichiarato è poco affidabile: conta come 4.
const RIR_TRUST: i64 = 4;
/// Dopo quattro mesi senza farlo, il carico di un esercizio non descrive più la persona di oggi.
const FRESH_DAYS: i64 = 120;
/// Due esercizi si confrontano fra loro solo se fatti a distanza di un mese al massimo.
const PAIR_DAYS: i64 = 28;

/// Massimale stimato (Epley) contando anche le ripetizioni lasciate in riserva.
pub fn capacity(kg: f64, reps: i64, rir: Option<i64>) -> f64 {
    kg * (1.0 + (reps + rir.unwrap_or(0).clamp(0, RIR_TRUST)) as f64 / 30.0)
}

/// Il peso che lascia `rir` ripetizioni di riserva dopo `reps`, per difetto sul gradino dell'attrezzo.
pub fn load_for(capacity: f64, reps: i64, rir: i64, step: f64) -> f64 {
    let kg = capacity / (1.0 + (reps + rir.clamp(0, 6)) as f64 / 30.0);
    (kg / step + 1e-9).floor() * step
}

/// Lo stesso sforzo con un altro obiettivo: 60 kg per 5 ripetizioni diventano 50 per 10.
pub fn same_effort(kg: f64, from: (i64, i64), to: (i64, i64), step: f64) -> f64 {
    calc::round_to(kg * (30 + from.0 + from.1) as f64 / (30 + to.0 + to.1) as f64, step)
}

/// Prima volta con un esercizio: il peso si trova, non si progredisce. Va dritto a quello che lo sforzo indica,
/// entro il 15% in su e il 20% in giù. `None` = una sola ripetizione di scarto, o nessun gradino di differenza.
pub fn calibrate(kg: f64, reps: i64, rir: i64, target: (i64, i64), step: f64) -> Option<f64> {
    if ((reps + rir) - (target.0 + target.1)).abs() < 2 { return None }
    let to = load_for(kg * (30 + reps + rir.clamp(0, 10)) as f64 / 30.0, target.0, target.1, step)
        .min((kg * 1.15 / step + 1e-9).floor() * step).max((kg * 0.8 / step - 1e-9).ceil() * step);
    // L'arrotondamento non porta mai contro lo sforzo.
    let up = reps + rir > target.0 + target.1;
    (to > 0.0 && (to - kg).abs() > 1e-9 && (to > kg) == up).then_some(to)
}

/// Rapporti fra massimali, rispetto al primo esercizio del gruppo: (codice, minimo, massimo). Per i manubri il peso è
/// di uno solo. Mai macchine e cavi: cambiano da una palestra all'altra.
/// - inclinata/piana: 0,78 a 30° e 0,71 a 45° (30 giovani attivi, PMC7579505);
/// - manubri/bilanciere in piana: −17% (12 uomini allenati, Saeterbakken 2011);
/// - inclinata con manubri: prodotto dei due, nostra inferenza;
/// - front squat/squat: circa 0,78 (Gullett 2009, da fonte secondaria);
/// - lento manubri/bilanciere: circa −10% (Saeterbakken 2013, da fonte secondaria).
const RATIOS: [&[(&str, f64, f64)]; 3] = [
    &[("bench_press", 1.0, 1.0), ("incline_bench_press", 0.71, 0.78), ("db_bench_press", 0.415, 0.415), ("db_incline_press", 0.295, 0.324)],
    &[("back_squat", 1.0, 1.0), ("front_squat", 0.78, 0.78)],
    &[("barbell_overhead_press", 1.0, 1.0), ("db_shoulder_press", 0.45, 0.45)],
];

/// Rapporto pubblicato da un esercizio a un altro, dal lato prudente.
pub fn published_ratio(from: &str, to: &str) -> Option<f64> {
    let g = RATIOS.iter().find(|g| g.iter().any(|x| x.0 == from) && g.iter().any(|x| x.0 == to))?;
    let at = |c: &str| g.iter().find(|x| x.0 == c).unwrap();
    (from != to).then(|| at(to).1 / at(from).2)
}

struct Best { day: String, kg: f64, reps: i64, capacity: f64 }

/// La serie più indicativa di ogni seduta conclusa, dalla più recente.
fn best_sets(conn: &Connection, exercise: i64) -> CoreResult<Vec<Best>> {
    let mut out: Vec<Best> = Vec::new();
    for r in rows(conn, "SELECT substr(w.started_at, 1, 10) AS day, s.load_kg, s.reps, s.rir FROM workout_sets s JOIN workouts w ON w.id = s.workout_id
        WHERE s.exercise_id = ?1 AND w.status = 'done' AND s.done = 1 AND s.set_type IN ('working', 'normal') AND s.load_kg > 0 AND s.reps BETWEEN 1 AND 15
        ORDER BY w.started_at DESC, s.set_index LIMIT 60", [exercise])? {
        let (day, kg, reps) = (r["day"].as_str().unwrap_or("").to_string(), r["load_kg"].as_f64().unwrap_or(0.0), r["reps"].as_i64().unwrap_or(0));
        let b = Best { capacity: capacity(kg, reps, r["rir"].as_i64()), day, kg, reps };
        match out.last_mut() {
            Some(x) if x.day == b.day => if b.capacity > x.capacity { *x = b },
            _ => out.push(b),
        }
    }
    Ok(out)
}

fn days(a: &str, b: &str) -> i64 {
    let d = |s: &str| chrono::NaiveDate::parse_from_str(s, "%Y-%m-%d").ok();
    match (d(a), d(b)) { (Some(a), Some(b)) => (a - b).num_days().abs(), _ => i64::MAX }
}

/// Carico di partenza stimato per `reps` con `rir` di riserva, o `None` se i dati non bastano. In ordine:
/// - `own`: lo stesso esercizio, fatto di recente con altre ripetizioni;
/// - `personal`: un esercizio dello stesso gruppo, con il rapporto fra i due che la persona ha già mostrato;
/// - `published`: lo stesso, con il rapporto pubblicato e un margine del 5%.
pub fn estimate(conn: &Connection, exercise: i64, today: &str, reps: i64, rir: i64) -> CoreResult<Option<Value>> {
    let Some(me) = rows(conn, "SELECT code, equipment FROM exercises WHERE id = ?1", [exercise])?.into_iter().next() else { return Ok(None) };
    let (code, equipment) = (me["code"].as_str().unwrap_or(""), me["equipment"].as_str().unwrap_or(""));
    let step = calc::default_step_kg(equipment);
    let out = |kind: &str, from: i64, name: &Value, b: &Best, cap: f64| {
        let kg = load_for(cap, reps, rir, step);
        (kg > 0.0).then(|| json!({ "kg": kg, "kind": kind, "from_exercise_id": from, "from": name, "from_kg": b.kg, "from_reps": b.reps, "from_date": b.day,
            "per_hand": equipment == "Manubri", "confidence": if kind == "published" { "bassa" } else { "media" } }))
    };
    let mine = best_sets(conn, exercise)?;
    if let Some(b) = mine.first().filter(|b| days(today, &b.day) <= FRESH_DAYS) {
        // Stesse ripetizioni di allora: vale il carico già usato, non serve una stima.
        return Ok(if (b.reps - reps).abs() < 3 { None } else { out("own", exercise, &Value::Null, b, b.capacity) });
    }
    let Some(group) = RATIOS.iter().find(|g| g.iter().any(|x| x.0 == code)) else { return Ok(None) };
    let mut near: Vec<(i64, Value, String, Vec<Best>)> = Vec::new();
    for (c, _, _) in group.iter().filter(|x| x.0 != code) {
        for e in rows(conn, "SELECT id, name FROM exercises WHERE code = ?1", [c])? {
            let id = e["id"].as_i64().unwrap_or(0);
            let l = best_sets(conn, id)?;
            if l.first().is_some_and(|b| days(today, &b.day) <= FRESH_DAYS) { near.push((id, e["name"].clone(), c.to_string(), l)); }
        }
    }
    near.sort_by(|a, b| b.3[0].day.cmp(&a.3[0].day));
    // Prima il rapporto della persona, poi quello pubblicato.
    for (id, name, _, l) in &near {
        let pair = mine.iter().flat_map(|m| l.iter().map(move |o| (days(&m.day, &o.day), m, o))).filter(|p| p.0 <= PAIR_DAYS).min_by_key(|p| p.0);
        if let Some((_, m, o)) = pair {
            return Ok(out("personal", *id, name, &l[0], l[0].capacity * m.capacity / o.capacity));
        }
    }
    Ok(near.first().and_then(|(id, name, c, l)| out("published", *id, name, &l[0], l[0].capacity * published_ratio(c, code)? * 0.95)))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::dispatch;

    fn conn() -> Connection {
        crate::store::open(":memory:").unwrap()
    }

    #[test]
    fn effort_becomes_load() {
        // 50 kg × 8 con RIR 5: il RIR alto conta come 4, quindi 12 ripetizioni possibili.
        assert_eq!(capacity(50.0, 8, Some(5)), 70.0);
        assert_eq!(capacity(50.0, 8, None), capacity(50.0, 8, Some(0)));
        assert_eq!(load_for(70.0, 8, 2, 2.5), 52.5);
        assert_eq!(same_effort(60.0, (5, 2), (10, 2), 2.5), 52.5);
        assert_eq!(same_effort(60.0, (8, 2), (8, 2), 2.5), 60.0);
    }

    #[test]
    fn first_time_goes_straight_to_the_right_load() {
        assert_eq!(calibrate(50.0, 8, 5, (8, 2), 2.5), Some(52.5));
        // Peso davvero sbagliato: si corregge in un colpo, ma entro i tetti.
        assert_eq!(calibrate(50.0, 12, 8, (8, 2), 2.5), Some(57.5));
        assert_eq!(calibrate(50.0, 2, 0, (8, 2), 2.5), Some(40.0));
        assert_eq!(calibrate(50.0, 8, 3, (8, 2), 2.5), None, "una ripetizione è rumore");
        // Mai contro lo sforzo, nemmeno con un peso fuori dai gradini.
        for kg in [7.0, 11.0, 13.0, 51.0] {
            for (reps, rir) in [(12, 4), (10, 2), (4, 0), (6, 2)] {
                if let Some(to) = calibrate(kg, reps, rir, (8, 2), 2.0) { assert_eq!(to > kg, reps + rir > 10, "{kg} {reps} {rir} {to}"); }
            }
        }
    }

    #[test]
    fn published_ratios_are_prudent_both_ways() {
        let there = published_ratio("bench_press", "incline_bench_press").unwrap();
        let back = published_ratio("incline_bench_press", "bench_press").unwrap();
        assert!(there * back < 1.0);
        assert!(published_ratio("bench_press", "back_squat").is_none() && published_ratio("lat_machine", "bench_press").is_none());
        let c = conn();
        for (code, _, _) in RATIOS.iter().flat_map(|g| g.iter()) {
            let e: String = c.query_row("SELECT equipment FROM exercises WHERE code = ?1", [code], |r| r.get(0)).unwrap();
            assert!(["Bilanciere", "Manubri"].contains(&e.as_str()), "{code}: {e}");
        }
    }

    fn id(c: &Connection, code: &str) -> i64 { c.query_row("SELECT id FROM exercises WHERE code = ?1", [code], |r| r.get(0)).unwrap() }

    fn done(c: &Connection, code: &str, day: &str, kg: f64, reps: i64, rir: i64) {
        c.execute("INSERT INTO workouts (name, kind, started_at, status) VALUES ('Prova', 'strength', ?1, 'done')", [format!("{day}T18:00:00")]).unwrap();
        let w = c.last_insert_rowid();
        c.execute("INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, set_type, load_kg, reps, rir, done) VALUES (?1, ?2, 1, 1, 'working', ?3, ?4, ?5, 1)", (w, id(c, code), kg, reps, rir)).unwrap();
    }

    #[test]
    fn estimates_come_from_similar_exercises() {
        let c = conn();
        let at = |code: &str, reps: i64| estimate(&c, id(&c, code), "2026-12-24", reps, 2).unwrap();
        assert!(at("incline_bench_press", 8).is_none(), "senza storico non si inventa");
        done(&c, "bench_press", "2026-12-20", 80.0, 8, 2);
        let e = at("incline_bench_press", 8).unwrap();
        assert_eq!((&e["kg"], &e["kind"], &e["from_kg"]), (&json!(52.5), &json!("published"), &json!(80.0)));
        let d = at("db_bench_press", 8).unwrap();
        assert_eq!((&d["kg"], &d["per_hand"]), (&json!(30.0), &json!(true)));
        assert!(at("leg_press", 8).is_none() && at("back_squat", 8).is_none());
        // Stesse ripetizioni: vale l'ultimo carico. Ripetizioni diverse: si converte.
        assert!(at("bench_press", 8).is_none());
        assert_eq!(at("bench_press", 15).unwrap()["kg"], 67.5);
        // Il rapporto della persona vince su quello pubblicato, e segue i progressi dell'altro esercizio.
        done(&c, "bench_press", "2026-05-10", 60.0, 8, 2);
        done(&c, "incline_bench_press", "2026-05-12", 54.0, 8, 2);
        let p = at("incline_bench_press", 8).unwrap();
        assert_eq!((&p["kg"], &p["kind"]), (&json!(70.0), &json!("personal")));
        // Dati vecchi non parlano della persona di oggi.
        assert!(estimate(&c, id(&c, "db_bench_press"), "2027-12-24", 8, 2).unwrap().is_none());
    }

    #[test]
    fn the_estimate_is_shown_and_never_written() {
        let c = conn();
        done(&c, "bench_press", &chrono::Local::now().format("%Y-%m-%d").to_string(), 80.0, 8, 2);
        let inc = id(&c, "incline_bench_press");
        let w = dispatch(&c, "training.workout.start", &json!({ "name": "Prova" })).unwrap()["id"].clone();
        dispatch(&c, "training.workout.add_exercises", &json!({ "workout_id": w, "exercise_ids": [inc], "sets": 3 })).unwrap();
        let read = || dispatch(&c, "training.workout.get", &json!({ "id": w })).unwrap()["exercises"][0].clone();
        let e = read();
        assert_eq!(e["estimate"]["kind"], "published", "{e}");
        assert!(e["suggested_kg"].is_null() && e["ask_load"] == true && e["sets"][0]["load_kg"].is_null());
        // Scritto il peso, la stima non serve più.
        dispatch(&c, "training.set.update", &json!({ "id": e["sets"][0]["id"], "load_kg": 50.0, "propagate": true })).unwrap();
        assert!(read()["estimate"].is_null());
        // Peso, ripetizioni e RIR bastano a proporre le altre serie, anche prima della spunta.
        let id = &e["sets"][0]["id"];
        assert!(dispatch(&c, "training.progression.adapt", &json!({ "set_id": id, "preview": true })).is_err());
        dispatch(&c, "training.set.update", &json!({ "id": id, "reps": 12, "rir": 6 })).unwrap();
        let p = dispatch(&c, "training.progression.adapt", &json!({ "set_id": id, "preview": true })).unwrap();
        assert_eq!((&p["action"], &p["first_time"]), (&json!("increase"), &json!(true)), "{p}");
        assert_eq!(p["changes"].as_array().unwrap().len(), 2);
        assert_eq!(read()["sets"][1]["load_kg"], 50.0, "è solo una proposta");
    }

    #[test]
    fn each_set_gets_the_load_for_its_own_goal() {
        let c = conn();
        done(&c, "bench_press", "2026-12-01", 60.0, 8, 2);
        let w = dispatch(&c, "training.workout.start", &json!({ "name": "Prova" })).unwrap()["id"].clone();
        dispatch(&c, "training.workout.add_exercises", &json!({ "workout_id": w, "exercise_ids": [id(&c, "bench_press")], "sets": 3 })).unwrap();
        let sets = || dispatch(&c, "training.workout.get", &json!({ "id": w })).unwrap()["exercises"][0]["sets"].clone();
        let s = sets();
        c.execute("UPDATE workout_sets SET target_reps = 8, target_rir = 2, load_kg = 60 WHERE workout_id = ?1", [w.as_i64()]).unwrap();
        c.execute("UPDATE workout_sets SET target_reps = 15 WHERE id = ?1", [s[2]["id"].as_i64()]).unwrap();
        dispatch(&c, "training.set.update", &json!({ "id": s[0]["id"], "reps": 8, "rir": 5, "done": true })).unwrap();
        let p = dispatch(&c, "training.progression.adapt", &json!({ "set_id": s[0]["id"] })).unwrap();
        assert_eq!(p["first_time"], false);
        let now = sets();
        assert_eq!((&now[0]["load_kg"], &now[1]["load_kg"], &now[2]["load_kg"], &now[2]["reps"]), (&json!(60.0), &json!(62.5), &json!(52.5), &json!(15)), "{p}");
        dispatch(&c, "training.progression.adapt_undo", &json!({ "changes": p["changes"] })).unwrap();
        assert_eq!(sets()[2]["load_kg"], 60.0);
    }
}
