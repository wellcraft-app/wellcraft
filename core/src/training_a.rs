//! Estensione dell'area Allenamento per la sessione «Allenamento A» (seduta in corso, menu, fine, progressione, timer, stretching, corsa).
//! Qui si aggiungono comandi nuovi (raggiungibili come `training.<comando>`), tabelle (MIGRATIONS in coda) e test.
//! I comandi esistenti stanno in training.rs: la sessione «Allenamento A» può modificare in training.rs solo le
//! sezioni marcate «(Allenamento A)».
//!
//! Comandi di questo modulo (argomenti → risultato):
//! - `run.track {points:[[lat,lon,precisione_m,unix_s]]}` → `{added, distance_m}`: punti GPS della corsa in registrazione.
//! - `run.distance {distance_m}`: distanza scritta a mano, che prevale sul GPS.
//! - `run.map.get` / `run.map.set {enabled}`: consenso alla mappa Apple (spenta di base).
//! - `state.get {key}` → `{key, value}`; `state.set {key, value}`; `state.clear {key}`: stato persistente della
//!   sezione (recupero in corso, timer, stretching, corsa, impostazioni). Il valore è JSON libero.
//! - `workout.pause {id}` / `workout.resume {id}`: ferma e riprende il tempo della seduta.
//! - `workout.feel {id, feel}`: com'è andata (`facile|giusta|dura`, null per toglierlo).
//! - `workout.preview {program_day_id?}` → anteprima della seduta (default: la prossima): serie, durata stimata, muscoli.
//! - `workout.warmup {workout_id, exercise_id, preview?}` → serie di riscaldamento proposte (40, 60, 80 %); senza `preview` le aggiunge.
//! - `exercise.note {workout_id, exercise_id, note}`: nota dell'esercizio nella seduta.
//! - `progression.get {exercise_id}` → carico attuale, intervallo di ripetizioni, registro dei cambi.
//! - `timer.phase {work_s, rest_s, rounds, elapsed_s}` → fase del timer a intervalli a un dato istante.
//! - `run.pace {duration_s, distance_m}` → `{pace_s_per_km}`.
//! - `run.summary {id}` → corsa salvata con passo e parziali per chilometro.
//! - `workout.after_set {set_id}` → cosa viene dopo una serie spuntata: `{rest_s, next: {exercise_id, set_id}|null}`.
//!   In superserie si passa all'esercizio compagno senza recupero; il recupero arriva a fine giro.
//! - `workout.superset {workout_id, exercise_ids}`: con due o più esercizi li lega (e li avvicina), con uno lo scioglie.
//! - `stretch.delete {id}`: elimina una routine propria.
//! - `workout.reorder_exercises {workout_id, exercise_ids, preview?}`: trascinare gli esercizi della seduta.
//! - `workout.plan_changes {workout_id}` → `{changes, plan, name}`: in che cosa la seduta aperta è diversa dalla scheda.
//!   `workout.plan_apply {workout_id, plan}` → `{saved, items}`: porta quelle differenze nella scheda; `items` va a `trash.flip`.
//! - `progression.adapt {set_id, preview?, step_kg?}` / `progression.adapt_undo {changes}`: adattamento dinamico reversibile.

use crate::calc;
use crate::store::{f, i, opt_i, opt_s, row, rows, s};
use crate::{Area, CoreError, CoreResult};
use rusqlite::{Connection, OptionalExtension};
use serde_json::{json, Value};

pub const AREA: Area = Area {
    name: "training_a",
    migrations: &[r#"
ALTER TABLE workouts ADD COLUMN paused_s INTEGER NOT NULL DEFAULT 0;
ALTER TABLE workouts ADD COLUMN paused_at TEXT;
ALTER TABLE workouts ADD COLUMN feel TEXT;
ALTER TABLE workouts ADD COLUMN splits TEXT;
CREATE TABLE training_state (key TEXT PRIMARY KEY, value TEXT NOT NULL);
"#],
    tables: &["training_state"],
    handle,
    summary,
    seed_demo,
};

fn now_s() -> String {
    chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string()
}

fn parse(t: &str) -> Option<chrono::NaiveDateTime> {
    chrono::NaiveDateTime::parse_from_str(t, "%Y-%m-%dT%H:%M:%S").ok()
}

/// Secondi tra due istanti ISO (0 se non leggibili).
pub fn seconds_between(from: &str, to: &str) -> i64 {
    match (parse(from), parse(to)) {
        (Some(a), Some(b)) => (b - a).num_seconds().max(0),
        _ => 0,
    }
}

/// Legge un valore di stato come booleano (con predefinito).
pub fn state_bool(conn: &Connection, key: &str, default: bool) -> bool {
    conn.query_row("SELECT value FROM training_state WHERE key = ?1", [key], |r| r.get::<_, String>(0))
        .ok()
        .and_then(|t| serde_json::from_str::<Value>(&t).ok())
        .and_then(|v| v.as_bool())
        .unwrap_or(default)
}

/// Recupero e bilanciere stavano in due posti: le impostazioni della seduta (`training_state`) e quelle generali (`settings`).
/// Sono lo stesso valore: chi scrive uno scrive l'altro, e la terza chiave ricorda su quale erano d'accordo.
/// (chiave della seduta, chiave generale, ultimo valore comune, di partenza)
const TWINS: &[(&str, &str, &str, f64)] = &[
    ("rest_default", "training.rest_s", "training.rest_same", 90.0),
    ("bar_kg", "training.bar_kg", "training.bar_same", 20.0),
];

fn general(conn: &Connection, key: &str) -> Option<f64> {
    conn.query_row("SELECT value FROM settings WHERE key = ?1", [key], |r| r.get::<_, String>(0)).ok()
        .and_then(|t| t.trim().replace(',', ".").parse::<f64>().ok()).filter(|x| x.is_finite() && *x >= 0.0)
}

/// Il valore che vale, se qualcuno lo ha mai scelto. Una versione vecchia ne scrive uno solo: vale quello che si è mosso dall'ultimo
/// valore comune. Senza valore comune vince la seduta, che è quella usata finora, ma solo se è diversa da quello di partenza:
/// le versioni vecchie lo salvano anche cambiando un'altra voce. Se si sono mossi tutti e due, vince la seduta.
fn twin(conn: &Connection, t: &(&str, &str, &str, f64)) -> Option<f64> {
    let (a, b) = (state_settings(conn)[t.0].as_f64(), general(conn, t.1));
    let base = general(conn, t.2).unwrap_or(t.3);
    match (a, b) {
        (Some(a), Some(b)) => Some(if a != base { a } else { b }),
        (a, b) => a.or(b),
    }
}

/// Un numero intero resta intero: chi lo legge come tale (`rest_default`) non lo perde.
fn plain(x: f64) -> Value {
    if x.fract() == 0.0 { json!(x as i64) } else { json!(x) }
}

fn put_general(conn: &Connection, key: &str, x: f64) -> CoreResult<()> {
    conn.execute("INSERT INTO settings (key, value) VALUES (?1, ?2) ON CONFLICT(key) DO UPDATE SET value = excluded.value", (key, plain(x).to_string()))?;
    Ok(())
}

/// Il valore di una chiave generale, se è una delle due: lo leggono `settings.get` e `settings.all`.
pub fn twin_text(conn: &Connection, key: &str) -> Option<String> {
    TWINS.iter().find(|t| t.1 == key).and_then(|t| twin(conn, t)).map(|x| plain(x).to_string())
}
pub fn twin_keys() -> impl Iterator<Item = (&'static str, &'static str)> {
    TWINS.iter().map(|t| (t.1, t.2))
}

/// Chi ha appena scritto (o tolto) la chiave generale porta con sé quella della seduta.
pub fn twin_from_general(conn: &Connection, key: &str) -> CoreResult<()> {
    let Some(t) = TWINS.iter().find(|t| t.1 == key) else { return Ok(()) };
    let mut v = state_settings(conn);
    match general(conn, t.1) {
        Some(x) => {
            put_general(conn, t.2, x)?;
            if !v.is_object() { v = json!({}); }
            v[t.0] = plain(x);
        }
        None => {
            conn.execute("DELETE FROM settings WHERE key = ?1", [t.2])?;
            match v.as_object_mut() { Some(m) => { m.remove(t.0); } None => return Ok(()) }
        }
    }
    put_state(conn, "settings", &v)
}

fn put_state(conn: &Connection, key: &str, v: &Value) -> CoreResult<()> {
    conn.execute("INSERT INTO training_state (key, value) VALUES (?1, ?2) ON CONFLICT(key) DO UPDATE SET value = excluded.value", (key, v.to_string()))?;
    Ok(())
}

/// Recupero per gli esercizi fuori dal programma: quello delle impostazioni, altrimenti 90 s.
pub fn default_rest(conn: &Connection) -> i64 {
    twin(conn, &TWINS[0]).unwrap_or(TWINS[0].3).round() as i64
}

/// Peso del bilanciere: quello delle impostazioni, altrimenti 20 kg.
pub fn default_bar(conn: &Connection) -> f64 {
    twin(conn, &TWINS[1]).unwrap_or(TWINS[1].3)
}

/// RIR previsto quando il programma non lo dà: «RIR predefinito» delle impostazioni, altrimenti 2.
pub fn default_rir(conn: &Connection) -> i64 {
    setting(conn, "rir_default").unwrap_or(2).clamp(0, 10)
}

fn setting(conn: &Connection, key: &str) -> Option<i64> {
    state_settings(conn)[key].as_i64()
}

/// Le impostazioni della seduta, o null.
fn state_settings(conn: &Connection) -> Value {
    conn.query_row("SELECT value FROM training_state WHERE key = 'settings'", [], |r| r.get::<_, String>(0))
        .ok()
        .and_then(|t| serde_json::from_str::<Value>(&t).ok())
        .unwrap_or(Value::Null)
}

/// Carico di riscaldamento: 60 % del carico di lavoro, al passo di 2,5 kg (almeno 2,5).
pub fn warmup_load(work_kg: f64) -> f64 {
    calc::round_to(work_kg * 0.6, 2.5).max(2.5)
}

/// Serie di riscaldamento: (quota del carico di lavoro, ripetizioni), a salire il peso e a scendere le ripetizioni.
/// Convenzione nostra, da rileggere con le istruzioni del catalogo; non è un consiglio medico.
fn warmup_plan(n: usize) -> Vec<(f64, i64)> {
    match n {
        0 => Vec::new(),
        1 => vec![(0.6, 8)],
        2 => vec![(0.5, 8), (0.75, 4)],
        3 => vec![(0.4, 8), (0.6, 5), (0.8, 3)],
        _ => (0..n).map(|k| k as f64 / (n - 1) as f64).map(|x| (0.4 + 0.45 * x, (8.0 - 6.0 * x).round() as i64)).collect(),
    }
}

fn warm_kg(load: f64, share: f64) -> f64 {
    calc::round_to(load * share, 2.5).max(2.5)
}

/// Se la serie è la prima di lavoro del suo esercizio: (seduta, esercizio, carico di adesso, riscaldamenti).
pub fn warm_base(conn: &Connection, set_id: i64) -> CoreResult<Option<(i64, i64, Option<f64>, i64)>> {
    Ok(conn.query_row("SELECT s.workout_id, s.exercise_id, s.load_kg,
            (SELECT COUNT(*) FROM workout_sets x WHERE x.workout_id = s.workout_id AND x.exercise_id = s.exercise_id AND x.set_type = 'warmup')
        FROM workout_sets s WHERE s.id = ?1 AND s.set_type != 'warmup' AND NOT EXISTS
            (SELECT 1 FROM workout_sets x WHERE x.workout_id = s.workout_id AND x.exercise_id = s.exercise_id AND x.set_type != 'warmup' AND x.set_index < s.set_index)",
        [set_id], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?))).optional()?)
}

/// Rimette in riga il riscaldamento ancora da fare con il carico della prima serie di lavoro.
/// `old_load` e `old_n` sono carico e numero di riscaldamenti di prima: ciò che la persona ha scritto a mano resta.
pub fn rewarm(conn: &Connection, w: i64, e: i64, old_load: Option<f64>, old_n: i64) -> CoreResult<()> {
    let load: Option<f64> = conn.query_row("SELECT load_kg FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2 AND set_type != 'warmup' ORDER BY set_index LIMIT 1", (w, e), |r| r.get(0)).optional()?.flatten();
    let warm = rows(conn, "SELECT id, load_kg, reps, done FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2 AND set_type = 'warmup' ORDER BY set_index", (w, e))?;
    let (old, new) = (warmup_plan(old_n.max(0) as usize), warmup_plan(warm.len()));
    for (k, s) in warm.iter().enumerate().filter(|(_, s)| s["done"] != 1) {
        let was = old.get(k);
        let kg = s["load_kg"].as_f64();
        if let Some(load) = load.filter(|l| *l > 0.0) {
            // La serie appena aggiunta in coda (k oltre il vecchio numero) è sempre automatica.
            if kg.is_none() || was.is_none() || was.zip(old_load).is_some_and(|(p, l)| kg == Some(warm_kg(l, p.0))) {
                conn.execute("UPDATE workout_sets SET load_kg = ?1 WHERE id = ?2", (warm_kg(load, new[k].0), s["id"].as_i64()))?;
            }
        }
        if was.is_none_or(|p| s["reps"].as_i64() == Some(p.1)) {
            conn.execute("UPDATE workout_sets SET reps = ?1, target_reps = ?1 WHERE id = ?2", (new[k].1, s["id"].as_i64()))?;
        }
    }
    Ok(())
}

/// Il riscaldamento da fare dopo «Sostituisci»: `moved` sono le serie spostate (id, ripetizioni, posto nel riscaldamento di prima),
/// `old_n` quante erano in tutto. Prendono il peso del nuovo esercizio; le ripetizioni scritte a mano restano, e così
/// il riscaldamento che il nuovo esercizio aveva già.
pub fn rewarm_moved(conn: &Connection, moved: &[(i64, Option<i64>, usize)], old_n: usize, load: Option<f64>) -> CoreResult<()> {
    let (old, new) = (warmup_plan(old_n), warmup_plan(moved.len()));
    for (k, (id, reps, was)) in moved.iter().enumerate() {
        conn.execute("UPDATE workout_sets SET load_kg = ?1 WHERE id = ?2", (load.filter(|l| *l > 0.0).map(|l| warm_kg(l, new[k].0)), id))?;
        if old.get(*was).is_some_and(|p| *reps == Some(p.1)) {
            conn.execute("UPDATE workout_sets SET reps = ?1, target_reps = ?1 WHERE id = ?2", (new[k].1, id))?;
        }
    }
    Ok(())
}

/// Propone le serie di riscaldamento di un esercizio della seduta; senza `preview` le aggiunge prima di quelle di lavoro.
/// Con carichi piccoli ne propone meno, perché ogni gradino arrotondato sia diverso. Se il carico di lavoro non c'è ancora,
/// le aggiunge senza peso: si compilano quando si scrive quello della prima serie.
fn warmup(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let (w, e, preview) = (i(a, "workout_id")?, i(a, "exercise_id")?, a["preview"].as_bool().unwrap_or(false));
    let sets = rows(conn, "SELECT * FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2 ORDER BY set_index", (w, e))?;
    let fail = |m: &str| Err(CoreError::new("invalid_argument", m.to_string()));
    let Some(first) = sets.iter().find(|s| s["set_type"] != "warmup") else { return fail("Nessuna serie di lavoro a cui far precedere il riscaldamento.") };
    if sets.iter().any(|s| s["set_type"] == "warmup") {
        return fail("Il riscaldamento c’è già.");
    }
    let load = first["load_kg"].as_f64().filter(|l| *l > 0.0);
    let steps: Vec<(Option<f64>, i64)> = match load {
        None => warmup_plan(3).iter().map(|s| (None, s.1)).collect(),
        Some(l) => {
            let fits = |n: &usize| {
                let kg: Vec<f64> = warmup_plan(*n).iter().map(|s| warm_kg(l, s.0)).collect();
                kg.windows(2).all(|p| p[0] < p[1]) && kg.iter().all(|k| *k < l)
            };
            let Some(n) = [3, 2, 1].into_iter().find(fits) else { return fail("Il carico è troppo piccolo per un riscaldamento a gradini.") };
            warmup_plan(n).iter().map(|s| (Some(warm_kg(l, s.0)), s.1)).collect()
        }
    };
    if !preview {
        let tx = conn.unchecked_transaction()?;
        tx.execute("UPDATE workout_sets SET set_index = set_index + ?1 WHERE workout_id = ?2 AND exercise_id = ?3", (steps.len() as i64, w, e))?;
        for (k, (kg, reps)) in steps.iter().enumerate() {
            tx.execute("INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, set_type, target_reps, load_kg, reps, per_side, superset) VALUES (?1,?2,?3,?4,'warmup',?5,?6,?5,?7,?8)",
                (w, e, first["position"].as_i64(), k as i64 + 1, reps, kg, first["per_side"].as_i64(), first["superset"].as_str()))?;
        }
        tx.commit()?;
    }
    Ok(json!({ "added": !preview, "work_load_kg": load, "sets": steps.iter().map(|(kg, reps)| json!({ "load_kg": kg, "reps": reps })).collect::<Vec<_>>() }))
}

/// Fase del timer a intervalli dopo `elapsed_s` secondi. Dopo l'ultimo lavoro non c'è recupero.
pub fn timer_phase(work_s: i64, rest_s: i64, rounds: i64, elapsed_s: i64) -> Value {
    let (work, rest, rounds) = (work_s.max(1), rest_s.max(0), rounds.max(1));
    let total = rounds * work + (rounds - 1) * rest;
    if elapsed_s >= total {
        return json!({ "finished": true, "round": rounds, "rounds": rounds, "phase": "work", "remaining_s": 0,
                       "phase_s": work, "total_s": total, "elapsed_s": total, "next_s": null });
    }
    let e = elapsed_s.max(0);
    let cycle = work + rest;
    let round = e / cycle;
    let off = e % cycle;
    let (phase, phase_s, remaining) = if off < work { ("work", work, work - off) } else { ("rest", rest, cycle - off) };
    let next_s = if phase == "work" {
        if round + 1 < rounds && rest > 0 { Some(rest) } else if round + 1 < rounds { Some(work) } else { None }
    } else {
        Some(work)
    };
    json!({ "finished": false, "round": round + 1, "rounds": rounds, "phase": phase, "remaining_s": remaining,
            "phase_s": phase_s, "total_s": total, "elapsed_s": e, "next_s": next_s })
}

/// Comandi aggiuntivi. `training.<cmd>` arriva qui se training.rs non lo conosce.
pub fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        // ----- Stato persistente -----
        "state.get" => {
            let k = s(a, "key")?;
            let v: Option<String> = conn.query_row("SELECT value FROM training_state WHERE key = ?1", [k], |r| r.get(0)).optional()?;
            let mut v = v.and_then(|t| serde_json::from_str::<Value>(&t).ok()).unwrap_or(Value::Null);
            if k == "settings" {
                for t in TWINS {
                    if let Some(x) = twin(conn, t) {
                        if !v.is_object() { v = json!({}); }
                        v[t.0] = plain(x);
                    }
                }
            }
            Ok(json!({ "key": k, "value": v }))
        }
        "state.set" => {
            let k = s(a, "key")?;
            let tx = crate::store::begin(conn)?;
            put_state(conn, k, &a["value"])?;
            if k == "settings" {
                for t in TWINS {
                    let Some(x) = a["value"][t.0].as_f64() else { continue };
                    // Mai toccato: resta di partenza, e chi lo sceglierà da un'altra parte vince.
                    if x == t.3 && general(conn, t.1).is_none() { continue }
                    put_general(conn, t.1, x)?;
                    put_general(conn, t.2, x)?;
                }
            }
            tx.commit()?;
            Ok(json!({ "saved": true }))
        }
        "state.clear" => {
            conn.execute("DELETE FROM training_state WHERE key = ?1", [s(a, "key")?])?;
            Ok(json!({ "cleared": true }))
        }

        // ----- Seduta -----
        "workout.pause" => {
            let id = i(a, "id")?;
            conn.execute("UPDATE workouts SET status = 'paused', paused_at = ?1 WHERE id = ?2 AND status = 'active'", (now_s(), id))?;
            Ok(json!({ "saved": true }))
        }
        "workout.resume" => {
            resume(conn, i(a, "id")?)?;
            Ok(json!({ "saved": true }))
        }
        "workout.feel" => {
            let feel = opt_s(a, "feel");
            if let Some(v) = &feel {
                if !["facile", "giusta", "dura"].contains(&v.as_str()) {
                    return Err(CoreError::arg("feel"));
                }
            }
            conn.execute("UPDATE workouts SET feel = ?1 WHERE id = ?2", (feel, i(a, "id")?))?;
            Ok(json!({ "saved": true }))
        }
        "exercise.note" => {
            let (w, e) = (i(a, "workout_id")?, i(a, "exercise_id")?);
            conn.execute("UPDATE workout_sets SET note = ?1 WHERE id = (SELECT id FROM workout_sets WHERE workout_id = ?2 AND exercise_id = ?3 ORDER BY position, set_index LIMIT 1)",
                (opt_s(a, "note").filter(|n| !n.trim().is_empty()), w, e))?;
            Ok(json!({ "saved": true }))
        }
        "workout.preview" => preview(conn, a),
        "workout.warmup" => warmup(conn, a),
        "workout.after_set" => after_set(conn, i(a, "set_id")?),
        "workout.reorder_exercises" => reorder_workout(conn, a),
        "workout.plan_changes" => crate::program::workout_changes(conn, i(a, "workout_id")?),
        "workout.plan_apply" => crate::program::apply_workout(conn, i(a, "workout_id")?, s(a, "plan")?),
        "progression.adapt" => adapt(conn, a),
        "progression.adapt_undo" => adapt_undo(conn, a),
        "progression.adapt_apply" => adapt_apply(conn, a),
        "workout.superset" => {
            let ids: Vec<i64> = a["exercise_ids"].as_array().map(|v| v.iter().filter_map(Value::as_i64).collect()).unwrap_or_default();
            superset(conn, i(a, "workout_id")?, &ids)
        }

        // ----- Progressione del carico -----
        "progression.get" => {
            let e = i(a, "exercise_id")?;
            let ex = row(conn, "SELECT id, name, short, muscle FROM exercises WHERE id = ?1", [e], "esercizio")?;
            let pe = rows(conn, "SELECT reps_min, reps_max, rir, load_kg FROM program_exercises WHERE exercise_id = ?1 ORDER BY (load_kg IS NULL), id LIMIT 1", [e])?;
            let changes = rows(conn, "SELECT * FROM load_changes WHERE exercise_id = ?1 ORDER BY at DESC, id DESC", [e])?;
            let calibrated_at = changes.iter().rev().find(|c| c["reason"].as_str().is_some_and(|r| r.starts_with("Calibrazione"))).map(|c| c["at"].clone());
            let p = pe.first();
            Ok(json!({
                "exercise_id": e, "name": ex["name"], "short": ex["short"], "muscle": ex["muscle"],
                "in_program": p.is_some(),
                "load_kg": p.and_then(|p| p["load_kg"].as_f64()),
                "reps_min": p.and_then(|p| p["reps_min"].as_i64()), "reps_max": p.and_then(|p| p["reps_max"].as_i64()),
                "rir": p.and_then(|p| p["rir"].as_i64()),
                "last_change": changes.first(), "changes": changes, "calibrated_at": calibrated_at,
            }))
        }

        // ----- Timer a intervalli -----
        "timer.phase" => Ok(timer_phase(i(a, "work_s")?, opt_i(a, "rest_s").unwrap_or(0), i(a, "rounds")?, i(a, "elapsed_s")?)),

        // ----- Corsa -----
        "run.pace" => {
            let (secs, m) = (f(a, "duration_s")?, f(a, "distance_m")?);
            Ok(json!({ "pace_s_per_km": calc::pace_s_per_km(secs, m) }))
        }
        // Punti GPS della corsa in registrazione: { points: [[lat, lon, precisione_m, unix_s], ..] }.
        "run.track" => run_track(conn, a),
        // Distanza scritta a mano: da qui in poi il GPS non la cambia più.
        "run.distance" => {
            let m = f(a, "distance_m")?;
            if !(0.0..=1_000_000.0).contains(&m) {
                return Err(CoreError::new("invalid_argument", "Distanza fuori dai limiti (0-1000 km)."));
            }
            let mut st = run_state(conn)?;
            st["distance_m"] = json!(m);
            st["manual"] = json!(true);
            save_run(conn, &st)?;
            Ok(json!({ "distance_m": m }))
        }
        // Mappa Apple nella corsa: spenta finché non si dà il consenso.
        "run.map.get" => {
            let v: Option<String> = conn.query_row("SELECT value FROM training_state WHERE key = 'run_map'", [], |r| r.get(0)).optional()?;
            Ok(json!({ "enabled": v.as_deref() == Some("true") }))
        }
        "run.map.set" => {
            let on = a["enabled"].as_bool().ok_or_else(|| CoreError::arg("enabled"))?;
            conn.execute("INSERT INTO training_state (key, value) VALUES ('run_map', ?1) ON CONFLICT(key) DO UPDATE SET value = excluded.value", [on.to_string()])?;
            Ok(json!({ "enabled": on }))
        }
        "run.summary" => {
            let id = i(a, "id")?;
            let mut w = row(conn, "SELECT id, name, kind, started_at, ended_at, duration_s, distance_m, route, splits FROM workouts WHERE id = ?1", [id], "corsa")?;
            let secs = w["duration_s"].as_f64().unwrap_or(0.0);
            let m = w["distance_m"].as_f64().unwrap_or(0.0);
            w["pace_s_per_km"] = json!(calc::pace_s_per_km(secs, m));
            w["splits_s"] = w["splits"].as_str().and_then(|t| serde_json::from_str::<Value>(t).ok()).unwrap_or(Value::Null);
            w["segments"] = json!(segments(&w["route"].as_str().and_then(|t| serde_json::from_str::<Value>(t).ok()).unwrap_or(Value::Null)));
            Ok(w)
        }

        // ----- Stretching -----
        "stretch.delete" => {
            conn.execute("DELETE FROM stretch_routines WHERE id = ?1 AND custom = 1", [i(a, "id")?])?;
            Ok(json!({ "deleted": true }))
        }

        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: training.{cmd}"))),
    }
}

/// Esercizi della seduta nell'ordine: (id, etichetta di superserie, recupero).
fn order(conn: &Connection, w: i64) -> CoreResult<Vec<(i64, Option<String>, i64)>> {
    let list = rows(conn, "SELECT s.exercise_id, MIN(s.position) AS position, MAX(s.superset) AS superset,
            (SELECT pe.rest_s FROM program_exercises pe JOIN workouts x ON x.program_day_id = pe.day_id WHERE x.id = ?1 AND pe.exercise_id = s.exercise_id) AS rest_s
        FROM workout_sets s WHERE s.workout_id = ?1 GROUP BY s.exercise_id ORDER BY position", [w])?;
    let fallback = default_rest(conn);
    Ok(list.iter().map(|r| (r["exercise_id"].as_i64().unwrap_or(0), r["superset"].as_str().map(String::from), r["rest_s"].as_i64().unwrap_or(fallback))).collect())
}

fn after_set(conn: &Connection, set_id: i64) -> CoreResult<Value> {
    let set = row(conn, "SELECT workout_id, exercise_id, set_type FROM workout_sets WHERE id = ?1", [set_id], "serie")?;
    let (w, current) = (set["workout_id"].as_i64().unwrap_or(0), set["exercise_id"].as_i64().unwrap_or(0));
    let list = order(conn, w)?;
    let at = list.iter().position(|e| e.0 == current).unwrap_or(0);
    let open = |e: i64| -> CoreResult<Option<i64>> {
        Ok(conn.query_row("SELECT id FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2 AND done = 0 ORDER BY set_index LIMIT 1", (w, e), |r| r.get(0)).optional()?)
    };
    let done = |e: i64| -> CoreResult<i64> {
        Ok(conn.query_row("SELECT COUNT(*) FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2 AND done = 1 AND set_type != 'warmup'", (w, e), |r| r.get(0))?)
    };
    let next = |e: i64| -> CoreResult<Option<Value>> { Ok(open(e)?.map(|s| json!({ "exercise_id": e, "set_id": s }))) };
    // Il gruppo: esercizi vicini con la stessa etichetta.
    let (mut from, mut to) = (at, at + 1);
    if let Some(label) = list.get(at).and_then(|e| e.1.clone()) {
        while from > 0 && list[from - 1].1.as_ref() == Some(&label) { from -= 1; }
        while to < list.len() && list[to].1.as_ref() == Some(&label) { to += 1; }
    }
    let group = &list[from..to.min(list.len())];
    let mut rest = group.iter().map(|e| e.2).max().unwrap_or(90);
    let mut target = None;
    if set["set_type"] == "warmup" {
        rest = rest.min(60);
        target = next(current)?;
    } else if group.len() > 1 {
        let round = done(current)?;
        for e in &list[at + 1..to] {
            if target.is_none() && done(e.0)? < round {
                target = next(e.0)?;
                if target.is_some() { rest = 0; }
            }
        }
        // Giro finito: si riparte dal compagno con meno serie fatte.
        if target.is_none() {
            let mut pending = Vec::new();
            for (k, e) in group.iter().enumerate() {
                if open(e.0)?.is_some() { pending.push((done(e.0)?, k, e.0)); }
            }
            if let Some(&(_, _, e)) = pending.iter().min() { target = next(e)?; }
        }
    } else {
        target = next(current)?;
    }
    if target.is_none() {
        for e in list[to.min(list.len())..].iter().chain(list.iter()) {
            if target.is_none() { target = next(e.0)?; }
        }
    }
    Ok(json!({ "rest_s": rest, "next": target }))
}

/// `training.workout.reorder_exercises {workout_id, exercise_ids, preview?}`.
/// Trascinare gli esercizi della seduta: ordine completo al rilascio, insieme esatto o `stale`,
/// transazione, solo posizioni cambiate, serie fatte intatte. Una superserie si muove come
/// blocco con lo stesso ordine interno; per separarla si scioglie prima. Idempotente.
fn reorder_workout(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let w = i(a, "workout_id")?;
    let want: Vec<i64> = a["exercise_ids"].as_array().ok_or_else(|| CoreError::arg("exercise_ids"))?
        .iter().filter_map(Value::as_i64).collect();
    let preview = a["preview"].as_bool().unwrap_or(false);
    let live: bool = conn.query_row("SELECT EXISTS(SELECT 1 FROM workouts WHERE id = ?1 AND status IN ('active','paused'))", [w], |r| r.get(0))?;
    if !live {
        return Err(CoreError::new("not_active", "Si riordinano gli esercizi solo di una seduta in corso."));
    }
    let list = order(conn, w)?;
    let have: Vec<i64> = list.iter().map(|e| e.0).collect();
    if want.len() != have.len() || want.iter().copied().collect::<std::collections::HashSet<i64>>() != have.iter().copied().collect::<std::collections::HashSet<i64>>() {
        return Err(CoreError::new("stale", "La seduta è cambiata nel frattempo: riapri l'ordine degli esercizi e riprova."));
    }
    // Blocchi superserie consecutivi attuali: restano blocchi, stesso ordine interno.
    let mut blocks: Vec<Vec<i64>> = Vec::new();
    for e in &list {
        match &e.1 {
            Some(l) if blocks.last().is_some_and(|b: &Vec<i64>| {
                list.iter().find(|x| Some(x.0) == b.first().copied()).and_then(|x| x.1.as_ref()) == Some(l)
            }) => blocks.last_mut().unwrap().push(e.0),
            _ => blocks.push(vec![e.0]),
        }
    }
    for b in blocks.iter().filter(|b| b.len() > 1) {
        let at: Vec<usize> = b.iter().filter_map(|id| want.iter().position(|x| x == id)).collect();
        if at.windows(2).any(|p| p[1] != p[0] + 1) {
            return Err(CoreError::new("invalid_argument",
                "Una superserie si sposta come blocco, senza cambiare l'ordine dei suoi esercizi: scioglila prima se vuoi separarli."));
        }
    }
    let changed = have.iter().zip(&want).filter(|(b, a)| b != a).count();
    if !preview && changed > 0 {
        let tx = conn.unchecked_transaction()?;
        for (k, x) in want.iter().enumerate() {
            tx.execute("UPDATE workout_sets SET position = ?1 WHERE workout_id = ?2 AND exercise_id = ?3 AND position != ?1", (k as i64 + 1, w, x))?;
        }
        tx.commit()?;
    }
    Ok(json!({ "saved": !preview, "preview": preview, "changed": changed, "before": have, "after": want }))
}

/// Intervallo e riserva obiettivo di un esercizio in seduta: dal programma se c'è,
/// altrimenti dal target della serie (massimo) con ampiezza convenzionale di 2.
fn goal_of(conn: &Connection, w: i64, e: i64, set: &Value) -> CoreResult<(i64, i64, i64)> {
    let goal = rows(conn, "SELECT pe.reps_min, pe.reps_max, pe.rir FROM program_exercises pe
        JOIN workouts x ON x.program_day_id = pe.day_id WHERE x.id = ?1 AND pe.exercise_id = ?2", (w, e))?;
    // L'obiettivo della singola serie (set_list) vince su quello generale del programma.
    let hi = set["target_reps"].as_i64();
    Ok(match (goal.first(), hi) {
        (Some(g), Some(hi)) if g["reps_max"].as_i64() == Some(hi) =>
            (g["reps_min"].as_i64().unwrap_or(7), hi, set["target_rir"].as_i64().unwrap_or_else(|| g["rir"].as_i64().unwrap_or(2))),
        (_, Some(hi)) => ((hi - 2).max(1), hi, set["target_rir"].as_i64().unwrap_or(2)),
        (Some(g), None) => (g["reps_min"].as_i64().unwrap_or(7), g["reps_max"].as_i64().unwrap_or(9), g["rir"].as_i64().unwrap_or(2)),
        (None, None) => (8, 10, 2),
    })
}

/// `training.progression.adapt {set_id, preview?, step_kg?}`.
/// Da una serie appena fatta propone (o applica) carico e ripetizioni delle serie di lavoro
/// ancora da fare dello stesso esercizio. Applicazione prudente e reversibile: tocca solo
/// serie non fatte che avevano ancora il carico della serie fatta (chi ha già cambiato a mano
/// non viene sovrascritto), mai le serie fatte, mai warmup/back-off/drop/myo. Restituisce
/// `changes` con prima/dopo: `progression.adapt_undo` le rimette com'erano.
fn adapt(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let set_id = i(a, "set_id")?;
    let preview = a["preview"].as_bool().unwrap_or(false);
    let set = row(conn, "SELECT s.*, e.equipment FROM workout_sets s JOIN exercises e ON e.id = s.exercise_id WHERE s.id = ?1", [set_id], "serie")?;
    // Anche prima della spunta, se la persona ha già scritto quante ripetizioni le sono rimaste.
    if set["done"] != 1 && set["rir"].is_null() {
        return Err(CoreError::new("invalid_argument", "L'adattamento parte da una serie segnata come fatta, o con la sua riserva già scritta."));
    }
    let (w, e) = (set["workout_id"].as_i64().unwrap_or(0), set["exercise_id"].as_i64().unwrap_or(0));
    let dup: bool = conn.query_row("SELECT EXISTS(SELECT 1 FROM (SELECT exercise_id, COUNT(DISTINCT position) c FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2 GROUP BY exercise_id HAVING c > 1))", (w, e), |r| r.get(0))?;
    if dup {
        return Err(CoreError::new("invalid_argument", "Lo stesso esercizio compare due volte in questa seduta: l'adattamento per occorrenza non è ancora supportato."));
    }
    let (reps_min, reps_max, target_rir) = goal_of(conn, w, e, &set)?;
    let step = a["step_kg"].as_f64().filter(|s| *s > 0.0)
        .unwrap_or_else(|| calc::default_step_kg(set["equipment"].as_str().unwrap_or("")));
    let mut out = calc::adapt_next(&calc::AdaptInput {
        load_kg: set["load_kg"].as_f64(),
        reps_done: set["reps"].as_i64().unwrap_or(0),
        rir_done: set["rir"].as_i64(),
        reps_min, reps_max, target_rir,
        set_type: set["set_type"].as_str().unwrap_or("working").into(),
        step_kg: Some(step), misses_in_a_row: 0, intra_session: true,
    });
    // Mai fatto prima: il peso si cerca, quindi va subito dove lo sforzo indica, con tetti più larghi.
    let first_time: bool = conn.query_row("SELECT NOT EXISTS(SELECT 1 FROM workout_sets s JOIN workouts x ON x.id = s.workout_id
        WHERE s.exercise_id = ?1 AND x.status = 'done' AND s.done = 1 AND s.set_type != 'warmup' AND s.load_kg > 0)", [e], |r| r.get(0))?;
    if let (true, true, Some(kg), Some(reps), Some(rir)) = (first_time, out.action != "none", set["load_kg"].as_f64().filter(|k| *k > 0.0), set["reps"].as_i64(), set["rir"].as_i64()) {
        if let Some(to) = crate::coach::calibrate(kg, reps, rir, (reps_max, target_rir), step) {
            out.action = if to > kg { "increase" } else { "decrease" };
            (out.load_kg, out.delta_pct, out.confidence, out.target_reps) = (Some(to), (to / kg - 1.0) * 100.0, "media", reps_min.max(1));
            out.reason = format!("{reps} ripetizioni con RIR {rir}, obiettivo {reps_max} con RIR {target_rir}. È la prima volta con questo esercizio: il peso si regola subito.");
        }
    }
    if out.action == "none" {
        return Ok(json!({ "saved": false, "preview": preview, "action": out.action, "load_kg": out.load_kg,
            "target_reps": out.target_reps, "delta_pct": 0.0, "confidence": out.confidence,
            "reason": out.reason, "missing": out.missing, "step_kg": step, "changes": [] }));
    }
    let open = rows(conn, "SELECT id, load_kg, reps, set_type, target_reps, target_rir FROM workout_sets
        WHERE workout_id = ?1 AND exercise_id = ?2 AND done = 0 AND set_type IN ('working','normal')
        AND set_index > ?3 ORDER BY set_index", (w, e, set["set_index"].as_i64()))?;
    let mut changes = Vec::new();
    for s in &open {
        // Solo chi aveva ancora il carico di partenza: una modifica a mano resta.
        if s["load_kg"].as_f64() != set["load_kg"].as_f64() {
            continue;
        }
        // Una serie con un obiettivo suo riceve il peso che chiede lo stesso sforzo, non una copia.
        let goal = (s["target_reps"].as_i64().unwrap_or(reps_max), s["target_rir"].as_i64().unwrap_or(target_rir));
        let own = goal != (reps_max, target_rir) && ["increase", "decrease"].contains(&out.action);
        let to_load = match out.load_kg {
            Some(kg) if own => Some(crate::coach::same_effort(kg, (reps_max, target_rir), goal, step)).filter(|k| *k > 0.0).or(s["load_kg"].as_f64()),
            kg => kg.or(s["load_kg"].as_f64()),
        };
        let to_reps = if own { goal.0 } else { out.target_reps };
        if to_load == s["load_kg"].as_f64() && Some(to_reps) == s["reps"].as_i64() {
            continue;
        }
        changes.push(json!({ "set_id": s["id"],
            "from": { "load_kg": s["load_kg"], "reps": s["reps"] },
            "to": { "load_kg": to_load, "reps": to_reps } }));
    }
    if !preview && out.action != "none" {
        let tx = conn.unchecked_transaction()?;
        for c in &changes {
            tx.execute("UPDATE workout_sets SET load_kg = ?1, reps = ?2 WHERE id = ?3 AND done = 0 AND load_kg IS ?4 AND reps IS ?5",
                (c["to"]["load_kg"].as_f64(), c["to"]["reps"].as_i64(), c["set_id"].as_i64(), c["from"]["load_kg"].as_f64(), c["from"]["reps"].as_i64()))?;
        }
        tx.commit()?;
    }
    Ok(json!({ "saved": !preview && out.action != "none", "preview": preview,
        "action": out.action, "load_kg": out.load_kg, "target_reps": out.target_reps,
        "delta_pct": (out.delta_pct * 10.0).round() / 10.0, "confidence": out.confidence,
        "reason": out.reason, "missing": out.missing, "step_kg": step, "first_time": first_time, "changes": changes }))
}

/// Applica (o annulla) un elenco di cambi `changes` da `progression.adapt`, validato:
/// valori plausibili, seduta attiva, serie ancora da fare e ancora al valore atteso
/// (`from` per applicare, `to` per annullare). Niente scritture arbitrarie.
fn adapt_changes(conn: &Connection, a: &Value, undo: bool) -> CoreResult<Value> {
    let changes = a["changes"].as_array().ok_or_else(|| CoreError::arg("changes"))?;
    if changes.len() > 50 {
        return Err(CoreError::new("invalid_argument", "Troppi cambi in una volta."));
    }
    let tx = conn.unchecked_transaction()?;
    let mut done = 0;
    for c in changes {
        let (from, to) = if undo { (&c["to"], &c["from"]) } else { (&c["from"], &c["to"]) };
        let set_id = c["set_id"].as_i64().ok_or_else(|| CoreError::arg("changes.set_id"))?;
        let (fl, fr, tl, tr) = (from["load_kg"].as_f64(), from["reps"].as_i64(), to["load_kg"].as_f64(), to["reps"].as_i64());
        if tl.is_some_and(|v| !(0.0..=1000.0).contains(&v)) || tr.is_none_or(|v| !(0..=200).contains(&v)) {
            return Err(CoreError::new("invalid_argument", "Valori di carico/ripetizioni non plausibili."));
        }
        done += tx.execute("UPDATE workout_sets SET load_kg = ?1, reps = ?2 WHERE id = ?3 AND done = 0
            AND load_kg IS ?4 AND reps IS ?5
            AND workout_id IN (SELECT id FROM workouts WHERE status IN ('active','paused'))",
            (tl, tr, set_id, fl, fr))?;
    }
    tx.commit()?;
    Ok(json!({ "saved": true, "restored": done, "applied": done }))
}

/// `training.progression.adapt_apply {changes}`: applica la proposta mostrata, se ancora valida.
fn adapt_apply(conn: &Connection, a: &Value) -> CoreResult<Value> { adapt_changes(conn, a, false) }

/// `training.progression.adapt_undo {changes}`: rimette carico/ripetizioni di prima,
/// solo sulle serie ancora da fare e ancora al valore applicato.
fn adapt_undo(conn: &Connection, a: &Value) -> CoreResult<Value> { adapt_changes(conn, a, true) }

fn superset(conn: &Connection, w: i64, ids: &[i64]) -> CoreResult<Value> {
    let list = order(conn, w)?;
    if ids.is_empty() || ids.iter().any(|x| !list.iter().any(|e| e.0 == *x)) {
        return Err(CoreError::arg("exercise_ids"));
    }
    let tx = conn.unchecked_transaction()?;
    // Chi cambia gruppo lascia quello di prima.
    for x in ids {
        tx.execute("UPDATE workout_sets SET superset = NULL WHERE workout_id = ?1 AND exercise_id = ?2", (w, x))?;
    }
    if ids.len() > 1 {
        let label = (b'A'..=b'Z').map(|c| (c as char).to_string()).find(|l| !list.iter().any(|e| e.1.as_ref() == Some(l))).unwrap_or_else(|| "Z".into());
        for x in ids {
            tx.execute("UPDATE workout_sets SET superset = ?1 WHERE workout_id = ?2 AND exercise_id = ?3", (&label, w, x))?;
        }
        // I compagni vanno subito dopo il primo.
        let first = list.iter().map(|e| e.0).find(|x| ids.contains(x)).unwrap_or(ids[0]);
        let mut sequence = Vec::new();
        for e in &list {
            if e.0 == first {
                sequence.extend(list.iter().map(|m| m.0).filter(|m| ids.contains(m)));
            } else if !ids.contains(&e.0) {
                sequence.push(e.0);
            }
        }
        for (k, x) in sequence.iter().enumerate() {
            tx.execute("UPDATE workout_sets SET position = ?1 WHERE workout_id = ?2 AND exercise_id = ?3", (k as i64 + 1, w, x))?;
        }
    }
    // Un gruppo rimasto di uno non è una superserie.
    tx.execute("UPDATE workout_sets SET superset = NULL WHERE workout_id = ?1 AND superset IN
        (SELECT superset FROM workout_sets WHERE workout_id = ?1 GROUP BY superset HAVING COUNT(DISTINCT exercise_id) < 2)", [w])?;
    tx.commit()?;
    Ok(json!({ "saved": true }))
}

/// Riprende una seduta in pausa aggiungendo la pausa al tempo fermo.
pub fn resume(conn: &Connection, id: i64) -> CoreResult<()> {
    let at: Option<String> = conn.query_row("SELECT paused_at FROM workouts WHERE id = ?1", [id], |r| r.get(0))?;
    if let Some(at) = at {
        let gap = seconds_between(&at, &now_s());
        conn.execute("UPDATE workouts SET status = 'active', paused_s = paused_s + ?1, paused_at = NULL WHERE id = ?2", (gap, id))?;
    }
    Ok(())
}

/// Anteprima di una seduta del programma: serie, durata stimata, serie per muscolo.
fn preview(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let day_id = match opt_i(a, "program_day_id") {
        Some(d) => d,
        None => match crate::dispatch(conn, "training.next", &json!({}))? {
            Value::Null => return Ok(Value::Null),
            n => n["day"]["id"].as_i64().ok_or_else(|| CoreError::arg("program_day_id"))?,
        },
    };
    let day = row(conn, "SELECT id, name, program_id FROM program_days WHERE id = ?1", [day_id], "giorno")?;
    let program = day["program_id"].as_i64().unwrap_or(0);
    let (plan, week) = (crate::program::plan_of(conn, program)?, crate::program::current_week(conn, program)?);
    let mut ex = rows(conn, "SELECT pe.exercise_id, pe.sets, pe.reps_min, pe.reps_max, pe.rir, pe.load_kg, pe.rest_s, pe.superset, pe.custom, e.name, e.short, e.muscle, e.equipment, e.unilateral
        FROM program_exercises pe JOIN exercises e ON e.id = pe.exercise_id WHERE pe.day_id = ?1 ORDER BY pe.position", [day_id])?;
    crate::program::attach(conn, day_id, &mut ex)?;
    let by_week = ex.iter().any(|e| e["weeks"].is_array());
    // Serie e ripetizioni della settimana in cui cadrà la seduta.
    let mut light = false;
    for e in &mut ex {
        e["load_kg"] = json!(crate::training::proposed_load(conn, &e["load_kg"], e["exercise_id"].as_i64())?);
        let t = plan.target(week, e);
        e["list"] = t.sets_json();
        light = t.deload;
        (e["sets"], e["reps_min"], e["reps_max"], e["rir"]) = (json!(t.sets), json!(t.reps_min), json!(t.reps_max), json!(t.rir));
    }
    let total: i64 = ex.iter().map(|e| e["sets"].as_i64().unwrap_or(0)).sum();
    let minutes = crate::program::estimate_minutes(&ex);
    let mut muscles: Vec<(String, i64)> = Vec::new();
    for e in &ex {
        let m = e["muscle"].as_str().unwrap_or("").to_string();
        let n = e["sets"].as_i64().unwrap_or(0);
        match muscles.iter_mut().find(|x| x.0 == m) {
            Some(x) => x.1 += n,
            None => muscles.push((m, n)),
        }
    }
    muscles.sort_by_key(|m| std::cmp::Reverse(m.1));
    let rir = ex.first().and_then(|e| e["rir"].as_i64()).unwrap_or(2);
    // Palestra prevista per questo giorno, se non è quella in uso.
    let gym = rows(conn, "SELECT g.id, g.name FROM program_days d JOIN gyms g ON g.id = d.gym_id WHERE d.id = ?1 AND g.active = 0", [day_id])?.into_iter().next();
    Ok(json!({
        "gym": gym,
        "program_day_id": day_id, "name": day["name"], "total_sets": total, "week": week, "deload": light, "periodized": plan.periodized() || by_week, "cycles": plan.cycles, "program_id": program, "estimated_min": minutes, "rir": rir,
        "muscles": muscles.iter().map(|(m, n)| json!({ "muscle": m, "sets": n })).collect::<Vec<_>>(),
        "exercises": ex,
    }))
}

fn summary(_conn: &Connection, _date: &str) -> CoreResult<Value> {
    Ok(json!({}))
}

fn seed_demo(_conn: &Connection) -> CoreResult<()> {
    Ok(())
}

fn run_state(conn: &Connection) -> CoreResult<Value> {
    let v: Option<String> = conn.query_row("SELECT value FROM training_state WHERE key = 'run'", [], |r| r.get(0)).optional()?;
    v.and_then(|t| serde_json::from_str::<Value>(&t).ok()).filter(Value::is_object)
        .ok_or_else(|| CoreError::new("invalid_argument", "Nessuna corsa in registrazione."))
}

fn save_run(conn: &Connection, st: &Value) -> CoreResult<()> {
    conn.execute("UPDATE training_state SET value = ?1 WHERE key = 'run'", [st.to_string()])?;
    Ok(())
}

/// Aggiunge i punti buoni al percorso e aggiorna distanza e parziali. Il percorso è `[[lat,lon], .., null, ..]`:
/// `null` separa i tratti prima e dopo una pausa, che non si sommano.
fn run_track(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let points = a["points"].as_array().ok_or_else(|| CoreError::arg("points"))?;
    let mut st = run_state(conn)?;
    let (start, paused_total) = (st["start"].as_f64().unwrap_or(0.0), st["paused_total"].as_f64().unwrap_or(0.0));
    let mut added = 0;
    if st["paused_at"].is_null() {
        let mut route = st["route"].as_array().cloned().unwrap_or_default();
        let mut laps: Vec<i64> = st["laps"].as_array().map(|l| l.iter().filter_map(Value::as_i64).collect()).unwrap_or_default();
        let mut dist = st["distance_m"].as_f64().unwrap_or(0.0);
        let manual = st["manual"].as_bool().unwrap_or(false);
        let resumed = st["seg_paused"].as_f64().is_some_and(|p| p != paused_total);
        let mut last = if resumed { None } else { st["last"].as_array().map(|l| (l[0].as_f64().unwrap_or(0.0), l[1].as_f64().unwrap_or(0.0), l[2].as_f64().unwrap_or(0.0))) };
        let mut gap = resumed && !route.is_empty();
        for p in points {
            let (Some(lat), Some(lon), Some(acc), Some(t)) = (p[0].as_f64(), p[1].as_f64(), p[2].as_f64(), p[3].as_f64()) else { continue };
            // Fuori: coordinate impossibili, fix imprecisi o raccolti prima di «Inizia».
            if !(-90.0..=90.0).contains(&lat) || !(-180.0..=180.0).contains(&lon) || !(0.0..=30.0).contains(&acc) || t < start {
                continue;
            }
            if let Some((la, lo, lt)) = last {
                let d = calc::haversine_m(la, lo, lat, lon);
                // Fuori: tremolio da fermo (< 5 m) e salti oltre 12 m/s.
                if t <= lt || d < 5.0 || d / (t - lt) > 12.0 {
                    continue;
                }
                if !manual {
                    dist += d;
                    if dist >= ((laps.len() + 1) * 1000) as f64 {
                        let elapsed = (t - start - paused_total) as i64;
                        laps.push((elapsed - laps.iter().sum::<i64>()).max(1));
                    }
                }
            }
            if gap {
                route.push(Value::Null);
                gap = false;
            }
            route.push(json!([lat, lon]));
            last = Some((lat, lon, t));
            added += 1;
        }
        if added > 0 {
            st["route"] = json!(route);
            st["laps"] = json!(laps);
            st["distance_m"] = json!(dist);
            st["last"] = json!(last.map(|l| [l.0, l.1, l.2]));
            st["seg_paused"] = json!(paused_total);
            save_run(conn, &st)?;
        }
    }
    Ok(json!({ "added": added, "distance_m": st["distance_m"].as_f64().unwrap_or(0.0) }))
}

/// I tratti disegnabili di un percorso salvato.
fn segments(route: &Value) -> Vec<Vec<Value>> {
    let Some(points) = route.as_array() else { return Vec::new() };
    points.split(Value::is_null).filter(|s| !s.is_empty()).map(<[Value]>::to_vec).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{dispatch, store};

    fn demo() -> Connection {
        let c = store::open(":memory:").unwrap();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        c
    }

    fn start_next(c: &Connection) -> Value {
        let n = dispatch(c, "training.next", &json!({})).unwrap();
        dispatch(c, "training.workout.start", &json!({ "program_day_id": n["day"]["id"] })).unwrap()
    }

    #[test]
    fn superset_alternates_and_rests_at_the_end_of_the_round() {
        let c = demo();
        let w = start_next(&c);
        let (id, a, b) = (w["id"].clone(), w["exercises"][0]["exercise_id"].clone(), w["exercises"][2]["exercise_id"].clone());
        dispatch(&c, "training.workout.superset", &json!({ "workout_id": id, "exercise_ids": [a, b] })).unwrap();
        let w = dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap();
        assert_eq!(w["exercises"][1]["exercise_id"], b);
        assert_eq!(w["exercises"][1]["superset"], "A");
        let tick = |set: &Value| {
            dispatch(&c, "training.set.update", &json!({ "id": set, "done": true })).unwrap();
            dispatch(&c, "training.workout.after_set", &json!({ "set_id": set })).unwrap()
        };
        let r = tick(&w["exercises"][0]["sets"][0]["id"]);
        assert_eq!((r["rest_s"].as_i64(), &r["next"]["exercise_id"]), (Some(0), &b));
        let r = tick(&w["exercises"][1]["sets"][0]["id"]);
        assert_eq!((r["rest_s"].as_i64(), &r["next"]["exercise_id"]), (Some(120), &a));
        // Sciogliendo uno dei due, il gruppo sparisce.
        dispatch(&c, "training.workout.superset", &json!({ "workout_id": id, "exercise_ids": [a] })).unwrap();
        let w = dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap();
        assert!(w["exercises"][1]["superset"].is_null());
    }

    #[test]
    fn reorder_exercises_drag_preview_superset_block_and_stale() {
        let c = demo();
        let w = start_next(&c);
        let id = w["id"].clone();
        let ids: Vec<Value> = w["exercises"].as_array().unwrap().iter().map(|e| e["exercise_id"].clone()).collect();
        assert!(ids.len() >= 3);
        // Anteprima: non scrive.
        let mut want = ids.clone();
        want.swap(0, 2);
        let p = dispatch(&c, "training.workout.reorder_exercises",
            &json!({ "workout_id": id, "exercise_ids": want, "preview": true })).unwrap();
        assert_eq!(p["saved"], false);
        let w2 = dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap();
        assert_eq!(w2["exercises"][0]["exercise_id"], ids[0]);
        // Una serie fatta resta fatta e segue il suo esercizio.
        let set0 = w["exercises"][0]["sets"][0]["id"].clone();
        dispatch(&c, "training.set.update", &json!({ "id": set0, "done": true })).unwrap();
        dispatch(&c, "training.workout.reorder_exercises", &json!({ "workout_id": id, "exercise_ids": want })).unwrap();
        let w3 = dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap();
        assert_eq!(w3["exercises"][0]["exercise_id"], ids[2]);
        assert_eq!(w3["exercises"][2]["exercise_id"], ids[0]);
        assert_eq!(w3["exercises"][2]["sets"][0]["done"], 1);
        // Idempotente e insieme sbagliato = stale.
        let again = dispatch(&c, "training.workout.reorder_exercises", &json!({ "workout_id": id, "exercise_ids": want })).unwrap();
        assert_eq!(again["changed"], 0);
        assert_eq!(dispatch(&c, "training.workout.reorder_exercises",
            &json!({ "workout_id": id, "exercise_ids": [ids[0]] })).unwrap_err().code, "stale");
        // Superserie: si muove come blocco, non si spezza.
        dispatch(&c, "training.workout.superset", &json!({ "workout_id": id, "exercise_ids": [ids[2], ids[1]] })).unwrap();
        let w4 = dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap();
        let now: Vec<Value> = w4["exercises"].as_array().unwrap().iter().map(|e| e["exercise_id"].clone()).collect();
        let mut split = now.clone();
        let last = split.pop().unwrap();
        split.insert(1, last);
        assert!(dispatch(&c, "training.workout.reorder_exercises",
            &json!({ "workout_id": id, "exercise_ids": split })).is_err());
    }

    #[test]
    fn adapt_after_set_preview_apply_undo_and_manual_protection() {
        let c = demo();
        let w = start_next(&c);
        let ex = &w["exercises"][0];
        let sets = ex["sets"].as_array().unwrap();
        assert!(sets.len() >= 2);
        let (first, second) = (sets[0]["id"].clone(), sets[1]["id"].clone());
        // Serie fatta con molto margine: 12 rip RIR 5 a 60 kg.
        dispatch(&c, "training.set.update", &json!({ "id": first, "load_kg": 60.0, "reps": 12, "rir": 5, "done": true })).unwrap();
        dispatch(&c, "training.set.update", &json!({ "id": second, "load_kg": 60.0 })).unwrap();
        let p = dispatch(&c, "training.progression.adapt", &json!({ "set_id": first, "preview": true })).unwrap();
        assert_eq!(p["action"], "increase");
        assert!(p["load_kg"].as_f64().unwrap() > 60.0);
        assert!(!p["changes"].as_array().unwrap().is_empty());
        // Anteprima non scrive.
        let w2 = dispatch(&c, "training.workout.get", &json!({ "id": w["id"] })).unwrap();
        assert_eq!(w2["exercises"][0]["sets"][1]["load_kg"], 60.0);
        let applied = dispatch(&c, "training.progression.adapt", &json!({ "set_id": first })).unwrap();
        let w3 = dispatch(&c, "training.workout.get", &json!({ "id": w["id"] })).unwrap();
        assert_eq!(w3["exercises"][0]["sets"][1]["load_kg"], applied["load_kg"]);
        // Annulla rimette com'era.
        dispatch(&c, "training.progression.adapt_undo", &json!({ "changes": applied["changes"] })).unwrap();
        let w4 = dispatch(&c, "training.workout.get", &json!({ "id": w["id"] })).unwrap();
        assert_eq!(w4["exercises"][0]["sets"][1]["load_kg"], 60.0);
        // Carico cambiato a mano sulla serie successiva: non si sovrascrive.
        dispatch(&c, "training.set.update", &json!({ "id": second, "load_kg": 42.5 })).unwrap();
        let p2 = dispatch(&c, "training.progression.adapt", &json!({ "set_id": first })).unwrap();
        assert!(p2["changes"].as_array().unwrap().iter().all(|ch| ch["set_id"] != second));
    }

    #[test]
    fn state_roundtrip_and_clear() {
        let c = demo();
        assert!(dispatch(&c, "training.state.get", &json!({ "key": "rest" })).unwrap()["value"].is_null());
        dispatch(&c, "training.state.set", &json!({ "key": "rest", "value": { "end": 1234.5, "total_s": 120 } })).unwrap();
        let v = dispatch(&c, "training.state.get", &json!({ "key": "rest" })).unwrap();
        assert_eq!(v["value"]["total_s"], 120);
        dispatch(&c, "training.state.clear", &json!({ "key": "rest" })).unwrap();
        assert!(dispatch(&c, "training.state.get", &json!({ "key": "rest" })).unwrap()["value"].is_null());
    }

    #[test]
    fn timer_phases_follow_the_schedule() {
        // Intervalli 40/20 × 8: a 136 s siamo al terzo giro, in lavoro, mancano 24 s.
        let p = timer_phase(40, 20, 8, 136);
        assert_eq!((p["round"].as_i64(), p["phase"].as_str(), p["remaining_s"].as_i64()), (Some(3), Some("work"), Some(24)));
        assert_eq!(p["total_s"], 8 * 40 + 7 * 20);
        assert_eq!(p["next_s"], 20);
        // Recupero del primo giro.
        let p = timer_phase(40, 20, 8, 45);
        assert_eq!((p["round"].as_i64(), p["phase"].as_str(), p["remaining_s"].as_i64()), (Some(1), Some("rest"), Some(15)));
        // Ultimo lavoro: nessun recupero dopo, poi finito.
        let p = timer_phase(40, 20, 8, 8 * 40 + 7 * 20 - 5);
        assert_eq!((p["round"].as_i64(), p["phase"].as_str(), p["next_s"].is_null()), (Some(8), Some("work"), true));
        assert_eq!(timer_phase(40, 20, 8, 460)["finished"], true);
        // EMOM: nessun recupero.
        let p = timer_phase(60, 0, 10, 125);
        assert_eq!((p["round"].as_i64(), p["phase"].as_str(), p["remaining_s"].as_i64()), (Some(3), Some("work"), Some(55)));
        let c = demo();
        let r = dispatch(&c, "training.timer.phase", &json!({ "work_s": 20, "rest_s": 10, "rounds": 8, "elapsed_s": 30 })).unwrap();
        assert_eq!(r["round"], 2);
    }

    #[test]
    fn estimate_and_warmup() {
        let ex = |sets: i64, rest: i64, superset: Option<&str>| json!({ "sets": sets, "rest_s": rest, "superset": superset });
        let day = [ex(4, 120, None), ex(3, 90, None), ex(3, 90, None), ex(3, 60, None), ex(3, 60, None)];
        assert_eq!(crate::program::estimate_minutes(&day), 45);
        // In superserie il recupero si fa una volta a giro.
        let pair = [ex(4, 120, Some("A")), ex(4, 120, Some("A"))];
        let solo = [ex(4, 120, None), ex(4, 120, None)];
        assert!(crate::program::estimate_minutes(&pair) < crate::program::estimate_minutes(&solo));
        assert_eq!(warmup_load(62.5), 37.5);
        assert_eq!(warmup_load(2.0), 2.5);
    }

    #[test]
    fn preview_of_next_session() {
        let c = demo();
        let p = dispatch(&c, "training.workout.preview", &json!({})).unwrap();
        assert_eq!(p["name"], "Spinta A");
        assert_eq!(p["total_sets"], 16);
        assert_eq!(p["muscles"][0], json!({ "muscle": "Petto", "sets": 10 }));
        assert_eq!(p["muscles"].as_array().unwrap().len(), 3);
        assert_eq!(p["rir"], 2);
        assert_eq!(p["estimated_min"], 45);
    }

    #[test]
    fn pause_resume_and_duration_exclude_the_pause() {
        let c = demo();
        let w = start_next(&c);
        let id = w["id"].as_i64().unwrap();
        // La seduta è partita 30 min fa, di cui 10 in pausa.
        let start = (chrono::Local::now() - chrono::Duration::minutes(30)).format("%Y-%m-%dT%H:%M:%S").to_string();
        c.execute("UPDATE workouts SET started_at = ?1 WHERE id = ?2", (start, id)).unwrap();
        c.execute("UPDATE workouts SET status = 'paused', paused_at = ?1 WHERE id = ?2",
            ((chrono::Local::now() - chrono::Duration::minutes(10)).format("%Y-%m-%dT%H:%M:%S").to_string(), id)).unwrap();
        let live = dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap();
        assert_eq!(live["paused"], true);
        assert!((live["elapsed_s"].as_i64().unwrap() - 1200).abs() <= 2);
        dispatch(&c, "training.workout.resume", &json!({ "id": id })).unwrap();
        let live = dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap();
        assert_eq!(live["paused"], false);
        assert!((live["paused_s"].as_i64().unwrap() - 600).abs() <= 2);
        let end = dispatch(&c, "training.workout.finish", &json!({ "id": id })).unwrap();
        assert!((end["duration_s"].as_i64().unwrap() - 1200).abs() <= 3);
        dispatch(&c, "training.workout.feel", &json!({ "id": id, "feel": "dura" })).unwrap();
        assert!(dispatch(&c, "training.workout.feel", &json!({ "id": id, "feel": "boh" })).is_err());
    }

    #[test]
    fn proposed_warmup_previews_then_adds_before_the_work_sets() {
        let c = crate::store::open(":memory:").unwrap();
        let call = |cmd: &str, a: Value| crate::dispatch(&c, cmd, &a);
        let w = call("training.workout.start", json!({ "name": "Prova" })).unwrap()["id"].as_i64().unwrap();
        call("training.workout.add_exercises", json!({ "workout_id": w, "exercise_ids": [1], "sets": 3 })).unwrap();
        let args = json!({ "workout_id": w, "exercise_id": 1 });
        // Senza un carico si propongono le ripetizioni; il peso arriva con quello della prima serie.
        let p = call("training.workout.warmup", json!({ "workout_id": w, "exercise_id": 1, "preview": true })).unwrap();
        assert_eq!(p["sets"], json!([{ "load_kg": null, "reps": 8 }, { "load_kg": null, "reps": 5 }, { "load_kg": null, "reps": 3 }]));
        assert_eq!(call("training.workout.get", json!({ "id": w })).unwrap()["exercises"][0]["ask_load"], true);
        let first = call("training.workout.get", json!({ "id": w })).unwrap()["exercises"][0]["sets"][0]["id"].clone();
        call("training.set.update", json!({ "id": first, "load_kg": 62.5 })).unwrap();
        let p = call("training.workout.warmup", json!({ "workout_id": w, "exercise_id": 1, "preview": true })).unwrap();
        assert_eq!(p["sets"], json!([{ "load_kg": 25.0, "reps": 8 }, { "load_kg": 37.5, "reps": 5 }, { "load_kg": 50.0, "reps": 3 }]));
        let sets = |c: &Connection| crate::dispatch(c, "training.workout.get", &json!({ "id": w })).unwrap()["exercises"][0]["sets"].clone();
        assert_eq!(sets(&c).as_array().unwrap().len(), 3, "l'anteprima non scrive");
        call("training.workout.warmup", args.clone()).unwrap();
        let after = sets(&c);
        assert_eq!(after.as_array().unwrap().len(), 6);
        assert_eq!((&after[0]["set_type"], &after[2]["load_kg"], &after[3]["id"]), (&json!("warmup"), &json!(50.0), &first));
        assert!(call("training.workout.warmup", args).is_err(), "non si raddoppia");
    }

    #[test]
    fn warmup_set_and_propagated_load() {
        let c = demo();
        let w = start_next(&c);
        let id = w["id"].as_i64().unwrap();
        dispatch(&c, "training.set.add", &json!({ "workout_id": id, "exercise_id": 1, "set_type": "warmup" })).unwrap();
        let live = dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap();
        let sets = live["exercises"][0]["sets"].as_array().unwrap();
        assert_eq!(sets.len(), 5);
        assert_eq!(sets[0]["set_type"], "warmup");
        assert_eq!(sets[0]["load_kg"], 37.5);
        assert_eq!(live["sets_total"], 16);
        // Cambiare il carico della prima serie di lavoro lo propaga alle successive non fatte.
        let first = sets[1]["id"].clone();
        dispatch(&c, "training.set.update", &json!({ "id": first, "load_kg": 65.0, "propagate": true })).unwrap();
        let live = dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap();
        let loads: Vec<f64> = live["exercises"][0]["sets"].as_array().unwrap().iter().map(|s| s["load_kg"].as_f64().unwrap()).collect();
        assert_eq!(loads, vec![40.0, 65.0, 65.0, 65.0, 65.0], "il riscaldamento da fare segue la prima serie");
        // Un secondo riscaldamento scala: peso che sale, ripetizioni che scendono.
        dispatch(&c, "training.set.add", &json!({ "workout_id": id, "exercise_id": 1, "set_type": "warmup" })).unwrap();
        let warm = |c: &Connection| -> Vec<(f64, i64)> {
            dispatch(c, "training.workout.get", &json!({ "id": id })).unwrap()["exercises"][0]["sets"].as_array().unwrap().iter()
                .filter(|s| s["set_type"] == "warmup").map(|s| (s["load_kg"].as_f64().unwrap(), s["reps"].as_i64().unwrap())).collect()
        };
        assert_eq!(warm(&c), vec![(32.5, 8), (50.0, 4)]);
        // Ciò che è scritto a mano o già fatto non si tocca.
        dispatch(&c, "training.set.update", &json!({ "id": sets[0]["id"], "load_kg": 20.0 })).unwrap();
        dispatch(&c, "training.set.update", &json!({ "id": first, "load_kg": 80.0, "propagate": true })).unwrap();
        assert_eq!(warm(&c), vec![(20.0, 8), (60.0, 4)]);
    }

    /// Una conferma di scarto rimasta aperta non toglie dallo storico una seduta che intanto è stata chiusa altrove.
    #[test]
    fn a_finished_session_is_not_discarded() {
        let c = demo();
        let id = start_next(&c)["id"].clone();
        let n = || c.query_row("SELECT COUNT(*) FROM workouts WHERE id = ?1", [id.as_i64()], |r| r.get::<_, i64>(0)).unwrap();
        dispatch(&c, "training.workout.finish", &json!({ "id": id })).unwrap();
        assert_eq!(dispatch(&c, "training.workout.discard", &json!({ "id": id })).unwrap_err().code, "not_active");
        assert_eq!(n(), 1);
        dispatch(&c, "training.workout.delete", &json!({ "id": id })).unwrap();
        assert_eq!(n(), 0, "eliminarla dallo storico si può ancora");
    }

    /// La nota dell'esercizio sta nella prima serie: se quella si salta, passa alla prima fatta. La nota che la scheda dà a una serie no.
    #[test]
    fn the_exercise_note_survives_a_skipped_first_set() {
        let c = demo();
        let set_notes = json!([{ "reps_min": 6, "reps_max": 8, "rir": 2, "note": "Scheda uno" }, { "reps_min": 6, "reps_max": 8, "rir": 2, "note": "Scheda due" }, { "reps_min": 6, "reps_max": 8, "rir": 2 }]);
        let day = json!({ "name": "Giorno inventato", "exercises": [
            { "exercise_id": 1, "sets": 3, "reps_min": 6, "reps_max": 8 }, { "exercise_id": 8, "sets": 3, "reps_min": 6, "reps_max": 8, "set_list": set_notes }] });
        let p = dispatch(&c, "training.programs.save", &json!({ "name": "Scheda inventata", "days": [day] })).unwrap()["id"].clone();
        let day = dispatch(&c, "training.programs.get", &json!({ "id": p })).unwrap()["days"][0]["id"].clone();
        let finish = |note: &[(i64, &str)], skip: usize| {
            let w = dispatch(&c, "training.workout.start", &json!({ "program_day_id": day })).unwrap();
            for (e, n) in note {
                dispatch(&c, "training.exercise.note", &json!({ "workout_id": w["id"], "exercise_id": e, "note": n })).unwrap();
            }
            for e in w["exercises"].as_array().unwrap() {
                for s in e["sets"].as_array().unwrap().iter().skip(skip) {
                    dispatch(&c, "training.set.update", &json!({ "id": s["id"], "load_kg": 20.0, "reps": 8, "done": true })).unwrap();
                }
            }
            dispatch(&c, "training.workout.finish", &json!({ "id": w["id"] })).unwrap();
            let x = dispatch(&c, "training.workout.get", &json!({ "id": w["id"] })).unwrap()["exercises"].clone();
            [x[0]["note"].clone(), x[1]["note"].clone()]
        };
        assert_eq!(finish(&[(1, "Spalla inventata"), (8, "Presa inventata")], 1), [json!("Spalla inventata"), json!("Presa inventata\nScheda due")]);
        assert_eq!(finish(&[], 1), [Value::Null, json!("Scheda due")], "la nota della scheda non passa a un'altra serie");
        assert_eq!(finish(&[(1, "Spalla inventata")], 0), [json!("Spalla inventata"), json!("Scheda uno")]);
    }

    /// Un esercizio a un lato aggiunto in seduta conta tutti e due i lati, come quello della scheda.
    #[test]
    fn a_one_sided_exercise_added_in_the_session_counts_both_sides() {
        let c = demo();
        for cmd in ["training.workout.add_exercises", "training.set.add"] {
            let id = dispatch(&c, "training.workout.start", &json!({ "name": "Seduta inventata" })).unwrap()["id"].clone();
            dispatch(&c, cmd, &json!({ "workout_id": id, "exercise_id": 8, "exercise_ids": [8, 1], "sets": 1 })).unwrap();
            let sides = |e: usize| dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap()["exercises"][e]["sets"][0].clone();
            let s = sides(0);
            assert_eq!(s["per_side"], 1, "{cmd}");
            dispatch(&c, "training.set.update", &json!({ "id": s["id"], "load_kg": 20.0, "reps": 10, "done": true })).unwrap();
            assert_eq!(dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap()["volume_kg"], 400.0, "{cmd}");
            if cmd.ends_with("exercises") {
                assert_eq!(sides(1)["per_side"], 0, "a due lati resta così");
            }
            dispatch(&c, "training.workout.discard", &json!({ "id": id })).unwrap();
        }
    }

    /// La prima volta con un esercizio tutte le serie sono vuote: il peso del riscaldamento non diventa quello di lavoro.
    #[test]
    fn a_warmup_load_does_not_reach_the_working_sets() {
        let c = demo();
        let id = dispatch(&c, "training.workout.start", &json!({ "name": "Seduta inventata" })).unwrap()["id"].clone();
        dispatch(&c, "training.workout.add_exercises", &json!({ "workout_id": id, "exercise_ids": [6], "sets": 2 })).unwrap();
        dispatch(&c, "training.set.add", &json!({ "workout_id": id, "exercise_id": 6, "set_type": "warmup" })).unwrap();
        let sets = || dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap()["exercises"][0]["sets"].clone();
        let before = sets();
        assert!(before.as_array().unwrap().iter().all(|s| s["load_kg"].is_null()), "tutte vuote: {before}");
        dispatch(&c, "training.set.update", &json!({ "id": before[0]["id"], "load_kg": 20.0, "propagate": true })).unwrap();
        let s = sets();
        assert_eq!((&s[0]["set_type"], &s[0]["load_kg"]), (&json!("warmup"), &json!(20.0)));
        assert!(s[1]["load_kg"].is_null() && s[2]["load_kg"].is_null(), "{s}");
    }

    /// Lo stesso esercizio due volte nella seduta: il carico cambiato in un blocco non passa all'altro.
    #[test]
    fn a_propagated_load_stays_in_its_own_block() {
        let c = demo();
        let id = start_next(&c)["id"].clone();
        dispatch(&c, "training.workout.add_exercises", &json!({ "workout_id": id, "exercise_ids": [1], "sets": 3 })).unwrap();
        let blocks = || -> Vec<Vec<Value>> {
            dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap()["exercises"].as_array().unwrap().iter()
                .filter(|e| e["sets"][0]["exercise_id"] == 1).map(|e| e["sets"].as_array().unwrap().clone()).collect()
        };
        let loads = |b: &[Value]| b.iter().map(|s| s["load_kg"].as_f64()).collect::<Vec<_>>();
        let b = blocks();
        assert_eq!(b.len(), 2, "due blocchi dello stesso esercizio");
        for s in b.iter().flatten() {
            dispatch(&c, "training.set.update", &json!({ "id": s["id"], "load_kg": 60.0 })).unwrap();
        }
        dispatch(&c, "training.set.update", &json!({ "id": b[0][0]["id"], "load_kg": 70.0, "propagate": true })).unwrap();
        let b = blocks();
        assert!(loads(&b[0]).iter().all(|l| *l == Some(70.0)), "{:?}", loads(&b[0]));
        assert!(loads(&b[1]).iter().all(|l| *l == Some(60.0)), "{:?}", loads(&b[1]));
    }

    #[test]
    fn the_load_is_learned_from_the_first_session() {
        let c = demo();
        c.execute("DELETE FROM load_changes", []).unwrap();
        c.execute("DELETE FROM workout_sets", []).unwrap();
        c.execute("DELETE FROM workouts", []).unwrap();
        c.execute("UPDATE program_exercises SET load_kg = NULL, reps_min = 6", []).unwrap();
        let w = start_next(&c);
        let e = w["exercises"][0].clone();
        assert!(e["suggested_kg"].is_null() && e["ask_load"] == true, "senza storico non si inventa: {e}");
        assert_eq!(e["sets"][0]["reps"], 7, "il centro di 6–8");
        assert_eq!(e["sets"][0]["target_reps"], 8);
        let id = w["id"].as_i64().unwrap();
        dispatch(&c, "training.workout.warmup", &json!({ "workout_id": id, "exercise_id": 1 })).unwrap();
        dispatch(&c, "training.set.update", &json!({ "id": e["sets"][0]["id"], "load_kg": 80.0, "propagate": true })).unwrap();
        let live = dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap();
        let sets: Vec<(f64, i64)> = live["exercises"][0]["sets"].as_array().unwrap().iter().map(|s| (s["load_kg"].as_f64().unwrap(), s["reps"].as_i64().unwrap())).collect();
        assert_eq!(sets, vec![(32.5, 8), (47.5, 5), (65.0, 3), (80.0, 7), (80.0, 7), (80.0, 7), (80.0, 7)]);
        assert_eq!(live["exercises"][0]["ask_load"], false);
        // Spuntate così come sono, dentro l'intervallo: il carico si impara e non scende, neanche dopo due sedute.
        let finish = |w: i64| {
            for s in dispatch(&c, "training.workout.get", &json!({ "id": w })).unwrap()["exercises"][0]["sets"].as_array().unwrap() {
                dispatch(&c, "training.set.update", &json!({ "id": s["id"], "rir": 2, "done": true })).unwrap();
            }
            dispatch(&c, "training.workout.finish", &json!({ "id": w })).unwrap()
        };
        assert_eq!(finish(id)["load_changes"][0]["to_kg"], 80.0);
        for _ in 0..3 {
            let day = w["program_day_id"].as_i64();
            let w = dispatch(&c, "training.workout.start", &json!({ "program_day_id": day })).unwrap();
            assert_eq!((&w["exercises"][0]["suggested_kg"], &w["exercises"][0]["sets"][0]["load_kg"]), (&json!(80.0), &json!(80.0)));
            assert_eq!(finish(w["id"].as_i64().unwrap())["load_changes"][0]["to_kg"], 80.0);
        }
        // Un esercizio senza peso nel programma ma con storico prende l'ultimo fatto.
        c.execute("UPDATE program_exercises SET load_kg = NULL", []).unwrap();
        assert_eq!(dispatch(&c, "training.workout.preview", &json!({ "program_day_id": w["program_day_id"] })).unwrap()["exercises"][0]["load_kg"], 80.0);
        let again = dispatch(&c, "training.workout.start", &json!({ "program_day_id": w["program_day_id"] })).unwrap();
        assert_eq!(again["exercises"][0]["sets"][0]["load_kg"], 80.0);
    }

    /// Due sedute uguali della panca con serie di intervalli diversi: il carico finale.
    fn load_after_two(list: Value, reps: &[i64]) -> f64 {
        let c = demo();
        c.execute_batch("DELETE FROM load_changes; DELETE FROM workout_sets; DELETE FROM workouts;").unwrap();
        c.execute("INSERT INTO program_targets (day_id, exercise_id, slot, set_list) VALUES (1, 1, 1, ?1)", [list.to_string()]).unwrap();
        let mut kg = 0.0;
        for k in 0..2 {
            let w = dispatch(&c, "training.workout.start", &json!({ "program_day_id": 1, "started_at": format!("2026-12-0{}T18:00:00", k + 5) })).unwrap();
            for (s, r) in w["exercises"][0]["sets"].as_array().unwrap().iter().zip(reps) {
                dispatch(&c, "training.set.update", &json!({ "id": s["id"], "reps": r, "rir": 2, "done": true })).unwrap();
            }
            kg = dispatch(&c, "training.workout.finish", &json!({ "id": w["id"] })).unwrap()["load_changes"][0]["to_kg"].as_f64().unwrap();
        }
        kg
    }

    #[test]
    fn every_set_is_missed_only_under_its_own_minimum() {
        let s = |a: i64, b: i64| json!({ "reps_min": a, "reps_max": b, "rir": 2 });
        // La prima serie ha l'intervallo stretto: le altre valgono dal loro minimo, non dal massimo.
        assert_eq!(load_after_two(json!([s(5, 5), s(10, 12), s(10, 12)]), &[5, 11, 11]), 62.5);
        assert_eq!(load_after_two(json!([s(5, 5), s(10, 12), s(10, 12)]), &[5, 11, 9]), 60.0);
        // Il caso opposto: l'intervallo largo della prima non perdona le altre.
        assert_eq!(load_after_two(json!([s(6, 10), s(5, 5)]), &[8, 5]), 62.5);
        assert_eq!(load_after_two(json!([s(6, 10), s(5, 5)]), &[8, 2]), 60.0);
    }

    #[test]
    fn replacing_keeps_the_warmups_written_by_hand() {
        let c = demo();
        let w = start_next(&c);
        let id = w["id"].as_i64().unwrap();
        let sets = |e: i64| -> Vec<Value> {
            dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap()["exercises"].as_array().unwrap().iter()
                .filter(|x| x["exercise_id"] == e).flat_map(|x| x["sets"].as_array().unwrap().clone()).filter(|s| s["set_type"] == "warmup").collect()
        };
        // L'esercizio di arrivo (2) è già nella seduta, con un riscaldamento scritto a mano.
        for e in [1, 2] { dispatch(&c, "training.workout.warmup", &json!({ "workout_id": id, "exercise_id": e })).unwrap(); }
        let mine = sets(2)[0]["id"].clone();
        dispatch(&c, "training.set.update", &json!({ "id": mine, "load_kg": 7.0, "reps": 13 })).unwrap();
        // E a mano anche le ripetizioni di uno di quelli che si spostano.
        let moved = sets(1)[0]["id"].clone();
        dispatch(&c, "training.set.update", &json!({ "id": moved, "reps": 15 })).unwrap();
        dispatch(&c, "training.workout.replace_exercise", &json!({ "workout_id": id, "from_exercise_id": 1, "to_exercise_id": 2 })).unwrap();
        let after = sets(2);
        let of = |x: &Value| after.iter().find(|s| s["id"] == *x).map(|s| (s["load_kg"].as_f64(), s["reps"].as_i64())).unwrap();
        assert_eq!(of(&mine), (Some(7.0), Some(13)));
        assert_eq!(of(&moved), (Some(10.0), Some(15)), "il peso segue il nuovo esercizio (24 kg), le ripetizioni restano");
    }

    #[test]
    fn an_added_set_copies_the_last_one() {
        let c = demo();
        c.execute("UPDATE program_exercises SET reps_min = 6 WHERE id = 1", []).unwrap();
        let w = start_next(&c);
        let last = w["exercises"][0]["sets"].as_array().unwrap().last().unwrap().clone();
        assert_eq!(last["reps"], 7);
        let a = json!({ "workout_id": w["id"], "exercise_id": 1 });
        let added = |c: &Connection| { dispatch(c, "training.set.add", &a).unwrap(); dispatch(c, "training.workout.active", &json!({})).unwrap()["exercises"][0]["sets"].as_array().unwrap().last().unwrap().clone() };
        let s = added(&c);
        assert_eq!((&s["reps"], &s["target_reps"], &s["load_kg"], &s["done"]), (&json!(7), &json!(8), &json!(62.5), &json!(0)));
        dispatch(&c, "training.set.update", &json!({ "id": s["id"], "reps": 5, "load_kg": 50.0 })).unwrap();
        let s = added(&c);
        assert_eq!((&s["reps"], &s["load_kg"]), (&json!(5), &json!(50.0)));
    }

    #[test]
    fn exercises_outside_the_program_take_the_default_rir() {
        let c = demo();
        dispatch(&c, "training.state.set", &json!({ "key": "settings", "value": { "rir_default": 4 } })).unwrap();
        let w = dispatch(&c, "training.workout.start", &json!({ "name": "Libera" })).unwrap();
        dispatch(&c, "training.workout.add_exercises", &json!({ "workout_id": w["id"], "exercise_ids": [6] })).unwrap();
        let live = dispatch(&c, "training.workout.active", &json!({})).unwrap();
        assert_eq!(live["exercises"][0]["sets"][0]["target_rir"], 4);
        dispatch(&c, "training.set.add", &json!({ "workout_id": w["id"], "exercise_id": 7 })).unwrap();
        let live = dispatch(&c, "training.workout.active", &json!({})).unwrap();
        assert_eq!(live["exercises"][1]["sets"][0]["target_rir"], 4);
    }

    #[test]
    fn replace_exercise_takes_the_new_load_and_side_mode() {
        let c = demo();
        let w = start_next(&c);
        let id = w["id"].as_i64().unwrap();
        // Panca piana (1) → Chest press (6, mai fatto: nessun carico noto); poi Rematore (8, a un lato, storico 26 kg).
        dispatch(&c, "training.workout.replace_exercise", &json!({ "workout_id": id, "from_exercise_id": 1, "to_exercise_id": 6 })).unwrap();
        let live = dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap();
        assert_eq!(live["exercises"][0]["name"], "Chest press");
        assert!(live["exercises"][0]["sets"][0]["load_kg"].is_null());
        dispatch(&c, "training.workout.replace_exercise", &json!({ "workout_id": id, "from_exercise_id": 6, "to_exercise_id": 8 })).unwrap();
        let live = dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap();
        assert_eq!(live["exercises"][0]["sets"][0]["load_kg"], 26.0);
        assert_eq!(live["exercises"][0]["sets"][0]["per_side"], 1);
        assert_eq!(live["exercises"][0]["unilateral"], 1);
    }

    #[test]
    fn exercise_note_and_rest_in_workout() {
        let c = demo();
        let w = start_next(&c);
        let id = w["id"].as_i64().unwrap();
        assert_eq!(w["exercises"][0]["rest_s"], 120);
        assert_eq!(w["exercises"][3]["rest_s"], 60);
        dispatch(&c, "training.exercise.note", &json!({ "workout_id": id, "exercise_id": 1, "note": "Spalla destra rigida" })).unwrap();
        let live = dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap();
        assert_eq!(live["exercises"][0]["note"], "Spalla destra rigida");
        dispatch(&c, "training.exercise.note", &json!({ "workout_id": id, "exercise_id": 1, "note": "  " })).unwrap();
        let live = dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap();
        assert!(live["exercises"][0]["note"].is_null());
    }

    #[test]
    fn start_with_given_time_and_without_filled_loads() {
        let c = demo();
        dispatch(&c, "training.state.set", &json!({ "key": "progression.fill", "value": false })).unwrap();
        let n = dispatch(&c, "training.next", &json!({})).unwrap();
        let w = dispatch(&c, "training.workout.start", &json!({ "program_day_id": n["day"]["id"], "started_at": "2026-12-04T17:00:00" })).unwrap();
        assert_eq!(w["started_at"], "2026-12-04T17:00:00");
        assert!(w["exercises"][0]["sets"][0]["load_kg"].is_null());
    }

    #[test]
    fn free_session_with_added_exercises_and_discard() {
        let c = demo();
        let w = dispatch(&c, "training.workout.start", &json!({ "name": "Seduta libera" })).unwrap();
        let id = w["id"].as_i64().unwrap();
        assert_eq!(w["sets_total"], 0);
        dispatch(&c, "training.workout.add_exercises", &json!({ "workout_id": id, "exercise_ids": [16, 18], "sets": 2 })).unwrap();
        let live = dispatch(&c, "training.workout.active", &json!({})).unwrap();
        assert_eq!(live["id"], id);
        assert_eq!(live["sets_total"], 4);
        assert_eq!(live["exercises"][1]["name"], "Alzate laterali");
        dispatch(&c, "training.workout.discard", &json!({ "id": id })).unwrap();
        assert!(dispatch(&c, "training.workout.active", &json!({})).unwrap().is_null());
    }

    #[test]
    fn remove_exercise_drops_all_its_sets() {
        let c = demo();
        let w = dispatch(&c, "training.workout.start", &json!({ "name": "Seduta libera" })).unwrap();
        let id = w["id"].as_i64().unwrap();
        dispatch(&c, "training.workout.add_exercises", &json!({ "workout_id": id, "exercise_ids": [16, 18], "sets": 2 })).unwrap();
        let r = dispatch(&c, "training.workout.remove_exercise", &json!({ "workout_id": id, "exercise_id": 16 })).unwrap();
        assert_eq!(r["removed"], 2);
        let live = dispatch(&c, "training.workout.active", &json!({})).unwrap();
        assert_eq!(live["sets_total"], 2);
        assert_eq!(live["exercises"].as_array().unwrap().len(), 1);
        // Da una seduta finita non si toglie nulla.
        dispatch(&c, "training.workout.finish", &json!({ "id": id })).unwrap();
        let e = dispatch(&c, "training.workout.remove_exercise", &json!({ "workout_id": id, "exercise_id": 18 })).unwrap_err();
        assert_eq!(e.code, "not_active");
    }

    #[test]
    fn progression_register_for_bench() {
        let c = demo();
        let p = dispatch(&c, "training.progression.get", &json!({ "exercise_id": 1 })).unwrap();
        assert_eq!(p["load_kg"], 62.5);
        assert_eq!(p["reps_max"], 8);
        assert_eq!(p["rir"], 2);
        assert_eq!(p["changes"].as_array().unwrap().len(), 5);
        assert_eq!(p["last_change"]["to_kg"], 62.5);
        assert_eq!(p["calibrated_at"], "2026-11-09T19:30:00");
        // Dopo una seduta con tutte le serie all'obiettivo il registro cresce di una voce e il carico sale.
        let w = start_next(&c);
        for s in w["exercises"][0]["sets"].as_array().unwrap() {
            dispatch(&c, "training.set.update", &json!({ "id": s["id"], "reps": 8, "rir": 2, "done": true })).unwrap();
        }
        let end = dispatch(&c, "training.workout.finish", &json!({ "id": w["id"] })).unwrap();
        assert_eq!(end["load_changes"][0]["to_kg"], 65.0);
        let p = dispatch(&c, "training.progression.get", &json!({ "exercise_id": 1 })).unwrap();
        assert_eq!(p["load_kg"], 65.0);
        assert_eq!(p["changes"].as_array().unwrap().len(), 6);
        assert!(p["last_change"]["reason"].as_str().unwrap().starts_with("Tutte le serie"));
    }

    #[test]
    fn run_pace_save_and_summary_with_splits() {
        let c = demo();
        let p = dispatch(&c, "training.run.pace", &json!({ "duration_s": 1580, "distance_m": 5000 })).unwrap();
        assert_eq!(p["pace_s_per_km"], 316.0);
        assert!(dispatch(&c, "training.run.pace", &json!({ "duration_s": 60, "distance_m": 0 })).unwrap()["pace_s_per_km"].is_null());
        let saved = dispatch(&c, "training.activity.save", &json!({ "kind": "run", "name": "Corsa", "started_at": "2026-12-05T07:10:00",
            "duration_s": 1580, "distance_m": 5000.0, "splits_s": [322, 318, 314, 312, 314] })).unwrap();
        let sum = dispatch(&c, "training.run.summary", &json!({ "id": saved["id"] })).unwrap();
        assert_eq!(sum["pace_s_per_km"], 316.0);
        assert_eq!(sum["splits_s"], json!([322, 318, 314, 312, 314]));
        let wk = dispatch(&c, "training.history.week", &json!({ "date": "2026-12-05" })).unwrap();
        assert!(wk["distance_m"].as_f64().unwrap() >= 5000.0);
        // Distanza e passo da un tracciato.
        let st = dispatch(&c, "training.run.stats", &json!({ "route": [[41.9, 12.5], [41.9, 12.51]], "duration_s": 300 })).unwrap();
        assert!((st["distance_m"].as_f64().unwrap() - 828.0).abs() < 5.0);
    }

    #[test]
    fn custom_stretch_routine_can_be_deleted_but_not_the_built_in() {
        let c = demo();
        let id = dispatch(&c, "training.stretch.save", &json!({ "name": "Mattina", "items": [{ "name": "Gatto e mucca", "seconds": 40, "sides": 1 }] })).unwrap()["id"].clone();
        assert_eq!(dispatch(&c, "training.stretch.list", &json!({})).unwrap().as_array().unwrap().len(), 2);
        dispatch(&c, "training.stretch.delete", &json!({ "id": id })).unwrap();
        dispatch(&c, "training.stretch.delete", &json!({ "id": 1 })).unwrap();
        let list = dispatch(&c, "training.stretch.list", &json!({})).unwrap();
        assert_eq!(list.as_array().unwrap().len(), 1);
        assert_eq!(list[0]["name"], "Dopo la spinta");
        let items: Value = serde_json::from_str(list[0]["items"].as_str().unwrap()).unwrap();
        assert_eq!(items.as_array().unwrap().len(), 6);
    }

    #[test]
    fn timer_presets_can_be_saved_and_deleted() {
        let c = demo();
        assert_eq!(dispatch(&c, "training.timers.list", &json!({})).unwrap().as_array().unwrap().len(), 3);
        let id = dispatch(&c, "training.timers.save", &json!({ "name": "AMRAP 12", "mode": "amrap", "work_s": 720, "rest_s": 0, "rounds": 1 })).unwrap()["id"].clone();
        assert_eq!(dispatch(&c, "training.timers.list", &json!({})).unwrap().as_array().unwrap().len(), 4);
        dispatch(&c, "training.timers.delete", &json!({ "id": id })).unwrap();
        assert_eq!(dispatch(&c, "training.timers.list", &json!({})).unwrap().as_array().unwrap().len(), 3);
    }

    #[test]
    fn set_crud_during_session() {
        let c = demo();
        let w = start_next(&c);
        let id = w["id"].as_i64().unwrap();
        let before = w["sets_total"].as_i64().unwrap();
        let added = dispatch(&c, "training.set.add", &json!({ "workout_id": id, "exercise_id": 1 })).unwrap()["id"].clone();
        let live = dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap();
        assert_eq!(live["sets_total"].as_i64().unwrap(), before + 1);
        dispatch(&c, "training.set.update", &json!({ "id": added, "reps": 6, "rir": 1, "done": true })).unwrap();
        dispatch(&c, "training.set.update", &json!({ "id": added, "done": false })).unwrap();
        dispatch(&c, "training.set.delete", &json!({ "id": added })).unwrap();
        let live = dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap();
        assert_eq!(live["sets_total"].as_i64().unwrap(), before);
        assert_eq!(live["sets_done"], 0);
    }

    #[test]
    fn gps_run_filters_noise_and_does_not_count_the_pause() {
        let c = crate::store::open(":memory:").unwrap();
        let call = |cmd: &str, a: serde_json::Value| dispatch(&c, cmd, &a).unwrap();
        assert!(!call("training.run.map.get", json!({}))["enabled"].as_bool().unwrap());
        assert!(dispatch(&c, "training.run.track", &json!({ "points": [] })).is_err());
        call("training.state.set", json!({ "key": "run", "value": { "start": 1000.0, "paused_total": 0, "distance_m": 0, "laps": [] } }));
        let r = call("training.run.track", json!({ "points": [
            [41.9, 12.5, 5.0, 999.0], [41.9, 12.5, 5.0, 1001.0], [41.9, 12.5, 80.0, 1010.0],
            [41.9, 12.50001, 5.0, 1020.0], [41.9, 12.6, 5.0, 1021.0], [41.9, 12.51, 5.0, 1200.0] ] }));
        assert_eq!(r["added"], 2);
        assert!((r["distance_m"].as_f64().unwrap() - 828.0).abs() < 5.0);
        // Dopo una pausa lo spostamento non si conta e il percorso si spezza.
        let mut st = call("training.state.get", json!({ "key": "run" }))["value"].clone();
        st["paused_total"] = json!(60);
        call("training.state.set", json!({ "key": "run", "value": st }));
        let r = call("training.run.track", json!({ "points": [[41.9, 12.52, 5.0, 1300.0], [41.9, 12.523, 5.0, 1400.0]] }));
        assert!((r["distance_m"].as_f64().unwrap() - 1076.0).abs() < 8.0);
        let st = call("training.state.get", json!({ "key": "run" }))["value"].clone();
        assert_eq!(st["laps"], json!([340]));
        assert!(st["route"][2].is_null());
        call("training.run.distance", json!({ "distance_m": 5000 }));
        let r = call("training.run.track", json!({ "points": [[41.9, 12.53, 5.0, 1600.0]] }));
        assert_eq!(r["distance_m"], 5000.0);
        let id = call("training.activity.save", json!({ "kind": "run", "name": "Prova", "started_at": "2026-12-08T10:00:00", "duration_s": 600, "distance_m": 5000,
            "route": call("training.state.get", json!({ "key": "run" }))["value"]["route"] }))["id"].clone();
        assert_eq!(call("training.run.summary", json!({ "id": id }))["segments"].as_array().unwrap().len(), 2);
        // Il percorso salvato entra nell'esportazione.
        assert!(crate::store::export_all(&c).unwrap().to_string().contains("41.9,12.5"));
        assert!(call("training.run.map.set", json!({ "enabled": true }))["enabled"].as_bool().unwrap());
    }

    /// Recupero e bilanciere: un valore solo, da qualunque parte lo si scriva, anche con una versione vecchia.
    #[test]
    fn rest_and_bar_are_one_value_wherever_they_are_written() {
        let general = |c: &Connection, k: &str| dispatch(c, "settings.get", &json!({ "key": k })).unwrap()["value"].clone();
        let seen = |c: &Connection| {
            let s = dispatch(c, "training.state.get", &json!({ "key": "settings" })).unwrap()["value"].clone();
            let all = dispatch(c, "settings.all", &json!({})).unwrap();
            assert!(all["training.rest_same"].is_null() && all["training.bar_same"].is_null(), "appunto interno");
            assert_eq!(all["training.rest_s"], general(c, "training.rest_s"));
            (default_rest(c), s["rest_default"].as_i64(), general(c, "training.rest_s"))
        };
        // Ciò che scriveva una versione vecchia: una chiave sola, senza passare dal nucleo nuovo.
        let old_general = |c: &Connection, k: &str, v: &str| { c.execute("INSERT OR REPLACE INTO settings (key, value) VALUES (?1, ?2)", (k, v)).unwrap(); };
        let old_state = |c: &Connection, v: Value| { c.execute("INSERT OR REPLACE INTO training_state (key, value) VALUES ('settings', ?1)", [v.to_string()]).unwrap(); };
        let set = |c: &Connection, k: &str, v: &str| { dispatch(c, "settings.set", &json!({ "key": k, "value": v })).unwrap(); };
        let state = |c: &Connection, v: Value| { dispatch(c, "training.state.set", &json!({ "key": "settings", "value": v })).unwrap(); };
        let new = || store::open(":memory:").unwrap();

        let c = new();
        assert_eq!((default_rest(&c), default_bar(&c)), (90, 20.0), "un solo valore di partenza");
        // Cambiato in Impostazioni con la versione vecchia: si ritrova in seduta, anche se la seduta aveva salvato il suo 90.
        old_general(&c, "training.rest_s", "150");
        assert_eq!(seen(&c), (150, Some(150), json!("150")));
        old_state(&c, json!({ "rest_default": 90, "bar_kg": 20, "sound": false }));
        assert_eq!(seen(&c), (150, Some(150), json!("150")));
        // Cambiato in seduta con la versione vecchia; cambiati tutti e due: vince la seduta, che è quella usata finora.
        let c = new();
        old_state(&c, json!({ "rest_default": 60, "bar_kg": 15 }));
        assert_eq!((seen(&c), default_bar(&c)), ((60, Some(60), json!("60")), 15.0));
        old_general(&c, "training.rest_s", "150");
        assert_eq!(seen(&c).0, 60);

        // Da qui si scrive da tutte e due le parti insieme.
        let c = new();
        set(&c, "training.rest_s", "120"); set(&c, "training.bar_kg", "17,5");
        assert_eq!((seen(&c), default_bar(&c)), ((120, Some(120), json!("120")), 17.5));
        state(&c, json!({ "rest_default": 90, "bar_kg": 20, "sound": true }));
        assert_eq!((seen(&c), default_bar(&c)), ((90, Some(90), json!("90")), 20.0), "tornare al valore di partenza è una scelta");
        // Poi una versione vecchia ne scrive uno solo: vale quello che si è mosso.
        old_general(&c, "training.rest_s", "180");
        assert_eq!(seen(&c).0, 180);
        set(&c, "training.rest_s", "100");
        old_state(&c, json!({ "rest_default": 90, "bar_kg": 20 }));
        assert_eq!(seen(&c).0, 90);
        // Salvare un'altra voce non decide il recupero.
        let c = new();
        state(&c, json!({ "rest_default": 90, "bar_kg": 20, "sound": false }));
        old_general(&c, "training.rest_s", "75");
        assert_eq!(seen(&c), (75, Some(75), json!("75")));
        // Tolto: si torna a quello di partenza, e le altre voci restano.
        dispatch(&c, "settings.delete", &json!({ "key": "training.rest_s" })).unwrap();
        assert_eq!(default_rest(&c), 90);
        assert_eq!(dispatch(&c, "training.state.get", &json!({ "key": "settings" })).unwrap()["value"]["sound"], false);
        // Il calcolo dei dischi parte dallo stesso bilanciere.
        set(&c, "training.bar_kg", "15");
        assert_eq!(dispatch(&c, "training.plates", &json!({ "total": 55.0 })).unwrap()["per_side"], json!([20.0]));
    }
}
