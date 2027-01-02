//! Area Allenamento: esercizi, palestra, programmi, sedute e serie, progressione, misure, corsa, timer.
//! Modulo delle sessioni «Allenamento A» (sedute, timer, corsa) e «Allenamento B» (programmi, esercizi,
//! storico, misure): ognuna aggiunge comandi nella propria sezione di `handle` e nuove migrazioni in coda.

use crate::calc;
use crate::store::{f, i, opt_f, opt_i, opt_s, row, rows, s};
use crate::{Area, CoreError, CoreResult};
use rusqlite::{Connection, OptionalExtension};
use serde_json::{json, Value};

pub const AREA: Area = Area {
    name: "training",
    migrations: &[r#"
CREATE TABLE exercises (id INTEGER PRIMARY KEY, name TEXT NOT NULL, short TEXT NOT NULL, muscle TEXT NOT NULL,
    secondary TEXT, equipment TEXT NOT NULL, kind TEXT NOT NULL DEFAULT 'strength', unilateral INTEGER NOT NULL DEFAULT 0,
    custom INTEGER NOT NULL DEFAULT 0, instructions TEXT);
CREATE TABLE gym_equipment (name TEXT PRIMARY KEY, available INTEGER NOT NULL DEFAULT 1);
CREATE TABLE programs (id INTEGER PRIMARY KEY, name TEXT NOT NULL, goal TEXT, days_per_week INTEGER, minutes INTEGER,
    active INTEGER NOT NULL DEFAULT 0, in_library INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL);
CREATE TABLE program_days (id INTEGER PRIMARY KEY, program_id INTEGER NOT NULL REFERENCES programs(id) ON DELETE CASCADE,
    position INTEGER NOT NULL, name TEXT NOT NULL);
CREATE TABLE program_exercises (id INTEGER PRIMARY KEY, day_id INTEGER NOT NULL REFERENCES program_days(id) ON DELETE CASCADE,
    position INTEGER NOT NULL, exercise_id INTEGER NOT NULL REFERENCES exercises(id), sets INTEGER NOT NULL,
    reps_min INTEGER NOT NULL, reps_max INTEGER NOT NULL, rir INTEGER NOT NULL DEFAULT 2, load_kg REAL,
    rest_s INTEGER NOT NULL DEFAULT 120, superset TEXT);
CREATE TABLE workouts (id INTEGER PRIMARY KEY, program_day_id INTEGER REFERENCES program_days(id) ON DELETE SET NULL,
    name TEXT NOT NULL, kind TEXT NOT NULL DEFAULT 'strength', started_at TEXT NOT NULL, ended_at TEXT,
    status TEXT NOT NULL DEFAULT 'active', note TEXT, distance_m REAL, duration_s INTEGER, route TEXT);
CREATE TABLE workout_sets (id INTEGER PRIMARY KEY, workout_id INTEGER NOT NULL REFERENCES workouts(id) ON DELETE CASCADE,
    exercise_id INTEGER NOT NULL REFERENCES exercises(id), position INTEGER NOT NULL, set_index INTEGER NOT NULL,
    set_type TEXT NOT NULL DEFAULT 'normal', target_reps INTEGER, target_rir INTEGER, load_kg REAL, reps INTEGER, rir INTEGER,
    per_side INTEGER NOT NULL DEFAULT 0, done INTEGER NOT NULL DEFAULT 0, done_at TEXT, note TEXT);
CREATE TABLE load_changes (id INTEGER PRIMARY KEY, exercise_id INTEGER NOT NULL REFERENCES exercises(id),
    at TEXT NOT NULL, from_kg REAL, to_kg REAL NOT NULL, reason TEXT NOT NULL);
CREATE TABLE body_metrics (id INTEGER PRIMARY KEY, date TEXT NOT NULL, kind TEXT NOT NULL, value REAL NOT NULL,
    unit TEXT NOT NULL, source TEXT NOT NULL DEFAULT 'manual');
CREATE TABLE progress_photos (id INTEGER PRIMARY KEY, date TEXT NOT NULL, path TEXT NOT NULL, note TEXT);
CREATE TABLE timer_presets (id INTEGER PRIMARY KEY, name TEXT NOT NULL, mode TEXT NOT NULL, work_s INTEGER NOT NULL,
    rest_s INTEGER NOT NULL, rounds INTEGER NOT NULL);
CREATE TABLE stretch_routines (id INTEGER PRIMARY KEY, name TEXT NOT NULL, items TEXT NOT NULL, custom INTEGER NOT NULL DEFAULT 0);
"#,
        // Codice stabile degli esercizi del catalogo base (NULL per quelli personali).
        "ALTER TABLE exercises ADD COLUMN code TEXT;",
        // Sinonimi di ricerca (italiano, inglese, sigle) del catalogo.
        "ALTER TABLE exercises ADD COLUMN synonyms TEXT;",
        // Indice sul codice: `ensure_catalog` cerca per codice a ogni apertura (non univoco: gli archivi importati possono ripeterlo).
        "CREATE INDEX exercises_code ON exercises(code);",
        // Indici delle serie per seduta e per esercizio: elenco esercizi («ultimo uso»), storico e serie precedenti
        // facevano una scansione di `workout_sets` per ogni riga.
        "CREATE INDEX IF NOT EXISTS workout_sets_workout ON workout_sets(workout_id);
     CREATE INDEX IF NOT EXISTS workout_sets_exercise ON workout_sets(exercise_id);",
        // Vocabolario unico delle serie: `normal` era il nome storico di `working` (alias in
        // lettura in program::set_type). Le righe vecchie si allineano; il DEFAULT nuovo vale
        // per gli archivi nuovi, gli inserimenti scrivono sempre il tipo esplicito.
        "-- senza orologio\nUPDATE workout_sets SET set_type = 'working' WHERE set_type = 'normal';",
        // Feedback sulle sostituzioni proposte: accettate/rifiutate spostano il ranking locale.
    "CREATE TABLE substitute_feedback (id INTEGER PRIMARY KEY, from_exercise_id INTEGER NOT NULL REFERENCES exercises(id) ON DELETE CASCADE,
        to_exercise_id INTEGER NOT NULL REFERENCES exercises(id) ON DELETE CASCADE, accepted INTEGER NOT NULL, reason TEXT, at TEXT NOT NULL);",
    ],
    tables: &[
        "exercises", "gym_equipment", "programs", "program_days", "program_exercises", "workouts", "workout_sets",
        "load_changes", "substitute_feedback", "body_metrics", "progress_photos", "timer_presets", "stretch_routines",
        "exercise_totals",
    ],
    handle,
    summary,
    seed_demo,
};

/// Catalogo base, scritto da noi: testo in `exercises_it.txt` (109 esercizi, i loro codici non cambiano mai).
const CATALOG: &str = include_str!("exercises_it.txt");
/// Catalogo esteso, generato da `data/scripts/build_exercises.py`: esercizi in più e sinonimi di ricerca.
const CATALOG_EXT: &str = include_str!("exercises_ext_it.txt");
/// Testi di istruzioni delle versioni precedenti (codice|testo), generati da `data/scripts/build_prev_instructions.py`.
const CATALOG_PREV: &str = include_str!("exercises_prev_it.txt");
/// Nomi inglesi (codice|nome), generati da `data/scripts/build_names_en.py`: servono solo a cercare. In archivio il nome resta italiano.
const NAMES_EN: &str = include_str!("exercises_names_en.txt");
/// Attrezzi del catalogo che «La mia palestra» può spegnere («Corpo libero» è sempre disponibile).
const GEAR: &[&str] = &["Bilanciere", "Manubri", "Macchina", "Cavi", "Kettlebell", "Elastici", "Altro"];

/// Righe del catalogo: [codice, nome, sigla, muscolo, secondari, attrezzo, tipo, un lato, istruzioni, sinonimi].
/// Prima i 109 esercizi base (che vengono per primi in ogni muscolo: li usa il programma guidato), poi gli estesi.
fn catalog_rows() -> impl Iterator<Item = Vec<&'static str>> {
    let data = |l: &&str| !l.is_empty() && !l.starts_with('#');
    let synonyms: std::collections::HashMap<&str, &str> =
        CATALOG_EXT.lines().filter_map(|l| l.strip_prefix('=')).filter_map(|l| l.split_once('|')).collect();
    let base = CATALOG.lines().filter(data).map(move |l| {
        let mut r: Vec<&str> = l.split('|').collect();
        r.push(synonyms.get(r[0]).copied().unwrap_or(""));
        r
    });
    base.chain(CATALOG_EXT.lines().filter(data).filter(|l| !l.starts_with('=')).map(|l| l.split('|').collect()))
}

/// Aggiunge ciò che manca del catalogo base; si può richiamare quante volte si vuole.
/// Non tocca id, esercizi personali né le scelte della palestra. Un esercizio non personale con lo
/// stesso nome (dati di prova, archivi di prima) viene riconosciuto e completato solo nei campi vuoti.
/// Nome dell'esercizio di base con quel codice.
pub(crate) fn catalog_name(code: &str) -> Option<&'static str> {
    catalog_rows().find(|r| r[0] == code).map(|r| r[1])
}

pub fn ensure_catalog(conn: &Connection) -> CoreResult<()> {
    use std::collections::{HashMap, HashSet};
    // Quasi sempre dentro la transazione di `sync::quiet`; da sola solo negli archivi senza sincronizzazione.
    let own = if conn.is_autocommit() { Some(conn.unchecked_transaction()?) } else { None };
    let tx = conn;
    let have = rows(tx, "SELECT id, name, code, custom, synonyms FROM exercises", [])?;
    let mut codes: HashSet<String> = HashSet::new();
    let mut names: HashMap<String, usize> = HashMap::new();
    for (i, e) in have.iter().enumerate() {
        if let Some(c) = e["code"].as_str() {
            codes.insert(c.to_string());
        }
        names.entry(crate::program::norm(e["name"].as_str().unwrap_or(""))).or_insert(i);
    }
    let mut prev: HashMap<&str, Vec<&str>> = HashMap::new();
    for l in CATALOG_PREV.lines().filter(|l| !l.is_empty() && !l.starts_with('#')) {
        if let Some((c, t)) = l.split_once('|') {
            prev.entry(c).or_default().push(t);
        }
    }
    for r in catalog_rows() {
        let code = r[0];
        let synonyms = Some(r[9]).filter(|v| !v.is_empty());
        if codes.contains(code) {
            // Istruzioni nuove: si aggiorna solo se il testo in archivio è ancora uno di quelli vecchi del catalogo.
            // Un testo cambiato dalla persona non si tocca.
            if !r[8].is_empty() {
                for old in prev.get(code).into_iter().flatten() {
                    tx.execute("UPDATE exercises SET instructions = ?1 WHERE code = ?2 AND instructions = ?3", (r[8], code, old))?;
                }
            }
            // Archivi di prima dei sinonimi: si completano solo se vuoti.
            if let Some(s) = synonyms {
                tx.execute("UPDATE exercises SET synonyms = ?1 WHERE code = ?2 AND synonyms IS NULL", (s, code))?;
            }
            continue;
        }
        let wanted = crate::program::norm(r[1]);
        let secondary = Some(r[4]).filter(|v| !v.is_empty());
        match names.get(&wanted).map(|&i| &have[i]) {
            Some(e) if e["custom"] == 1 => {}
            Some(e) => {
                tx.execute("UPDATE exercises SET code = ?1, secondary = COALESCE(secondary, ?2), instructions = COALESCE(instructions, ?3), synonyms = COALESCE(synonyms, ?4) WHERE id = ?5 AND code IS NULL",
                    (code, secondary, r[8], synonyms, e["id"].as_i64()))?;
            }
            None => {
                tx.execute("INSERT INTO exercises (code, name, short, muscle, secondary, equipment, kind, unilateral, instructions, synonyms, custom) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,0)",
                    (code, r[1], r[2], r[3], secondary, r[5], r[6], r[7] == "1", r[8], synonyms))?;
            }
        }
    }
    for name in GEAR {
        tx.execute("INSERT OR IGNORE INTO gym_equipment (name, available) VALUES (?1, 1)", [name])?;
    }
    if let Some(own) = own {
        own.commit()?;
    }
    Ok(())
}

fn now() -> String {
    chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string()
}

fn checked_set_type(a: &Value) -> CoreResult<Option<&'static str>> {
    if a["set_type"].is_null() {
        return Ok(None);
    }
    crate::program::set_type(&a["set_type"]).map(Some)
        .ok_or_else(|| CoreError::new("invalid_argument", format!("Tipologia di serie non valida. Valori: {}.", crate::program::SET_TYPES.join(", "))))
}

/// Comandi (args → risultato). Elenco completo nel Contratto.
fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        // ----- Esercizi e palestra (Allenamento B) -----
        // Filtri: q (nome o muscolo), muscle, equipment, kind, unilateral (bool), only_gym (palestra), custom (solo propri).
        // `like` (id): prima i più simili a quell'esercizio, poi il suo muscolo, poi gli altri. Serve quando lo si sostituisce.
        // Ogni riga ha anche `last_used` (data dell'ultima seduta conclusa) per l'elenco «Recenti».
        "exercises.list" => {
            let uni = a["unilateral"].as_bool().map(|b| b as i64).or_else(|| opt_i(a, "unilateral"));
            let only_gym = a["only_gym"].as_bool().unwrap_or(false);
            let custom = a["custom"].as_bool().unwrap_or(false);
            let mut list = rows(
                conn,
                "SELECT e.*, (SELECT MAX(w.started_at) FROM workout_sets s JOIN workouts w ON w.id = s.workout_id
                              WHERE s.exercise_id = e.id AND w.status = 'done') AS last_used
                 FROM exercises e WHERE (?1 IS NULL OR e.muscle = ?1)
                   AND (?2 = 0 OR e.equipment IN (SELECT name FROM gym_equipment WHERE available = 1) OR e.equipment = 'Corpo libero')
                   AND (?3 IS NULL OR e.equipment = ?3) AND (?4 IS NULL OR e.kind = ?4) AND (?5 IS NULL OR e.unilateral = ?5)
                   AND (?6 = 0 OR e.custom = 1)
                 ORDER BY e.name",
                (opt_s(a, "muscle"), only_gym as i64, opt_s(a, "equipment"), opt_s(a, "kind"), uni, custom as i64),
            )?;
            search_exercises(&mut list, &opt_s(a, "q").unwrap_or_default());
            if let Some(like) = opt_i(a, "like") {
                let muscle = row(conn, "SELECT muscle FROM exercises WHERE id = ?1", [like], "esercizio")?["muscle"].clone();
                // Cardio e mobilità non hanno una graduatoria di simili: resta l'ordine per muscolo.
                let near: std::collections::HashMap<i64, usize> = crate::substitute::ranked(conn, like).unwrap_or_default().into_iter().enumerate().map(|(k, id)| (id, k)).collect();
                list.sort_by_key(|e| (e["id"].as_i64().and_then(|id| near.get(&id).copied()).unwrap_or(usize::MAX), e["muscle"] != muscle));
            }
            Ok(json!(list))
        }
        "exercises.get" => row(conn, "SELECT * FROM exercises WHERE id = ?1", [i(a, "id")?], "esercizio"),
        "exercises.save" => {
            let name = s(a, "name")?.trim();
            if name.is_empty() || name.chars().count() > 80 {
                return Err(CoreError::new("invalid_argument", "Scrivi il nome dell’esercizio (al massimo 80 caratteri)."));
            }
            let wanted = crate::program::norm(name);
            if rows(conn, "SELECT id, name FROM exercises", [])?.iter().any(|e| e["id"].as_i64() != opt_i(a, "id") && crate::program::norm(e["name"].as_str().unwrap_or("")) == wanted) {
                return Err(CoreError::new("duplicate", format!("Esiste già un esercizio chiamato «{name}».")));
            }
            if !["strength", "cardio", "mobility"].contains(&opt_s(a, "kind").as_deref().unwrap_or("strength")) {
                return Err(CoreError::arg("kind"));
            }
            let vals = (
                name, opt_s(a, "short").unwrap_or_else(|| short_of(name)),
                s(a, "muscle")?, opt_s(a, "secondary"), s(a, "equipment")?,
                opt_s(a, "kind").unwrap_or("strength".into()), a["unilateral"].as_bool().unwrap_or(false) as i64,
                opt_s(a, "instructions"),
            );
            if let Some(id) = opt_i(a, "id") {
                conn.execute("UPDATE exercises SET name=?1, short=?2, muscle=?3, secondary=?4, equipment=?5, kind=?6, unilateral=?7, instructions=?8 WHERE id=?9",
                    (vals.0, vals.1, vals.2, vals.3, vals.4, vals.5, vals.6, vals.7, id))?;
                Ok(json!({ "id": id }))
            } else {
                conn.execute("INSERT INTO exercises (name, short, muscle, secondary, equipment, kind, unilateral, instructions, custom) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,1)", vals)?;
                Ok(json!({ "id": conn.last_insert_rowid() }))
            }
        }
        // Elimina un esercizio proprio; se è in un programma o nello storico non si cancella (errore in_use).
        "exercises.delete" => {
            let id = i(a, "id")?;
            let used: i64 = conn.query_row(
                "SELECT (SELECT COUNT(*) FROM program_exercises WHERE exercise_id = ?1) + (SELECT COUNT(*) FROM workout_sets WHERE exercise_id = ?1)",
                [id], |r| r.get(0))?;
            if used > 0 {
                return Err(CoreError::new("in_use", "L’esercizio è usato in una scheda o nello storico: non si può eliminare."));
            }
            let n = conn.execute("DELETE FROM exercises WHERE id = ?1 AND custom = 1", [id])?;
            if n == 0 {
                return Err(CoreError::new("not_allowed", "Si possono eliminare solo gli esercizi creati da te."));
            }
            Ok(json!({ "deleted": true }))
        }
        // Storico di un esercizio: serie fatte, migliore serie, massimale stimato.
        "exercises.history" => {
            let id = i(a, "id")?;
            let sets = rows(conn, "SELECT w.started_at, s.load_kg, s.reps, s.rir FROM workout_sets s JOIN workouts w ON w.id = s.workout_id
                WHERE s.exercise_id = ?1 AND s.done = 1 AND s.set_type != 'warmup' AND w.status = 'done' ORDER BY w.started_at DESC", [id])?;
            let best = sets.iter().max_by(|x, y| {
                let e = |v: &Value| calc::estimated_1rm(v["load_kg"].as_f64().unwrap_or(0.0), v["reps"].as_i64().unwrap_or(0));
                e(x).partial_cmp(&e(y)).unwrap()
            });
            let e1rm = best.map(|b| calc::estimated_1rm(b["load_kg"].as_f64().unwrap_or(0.0), b["reps"].as_i64().unwrap_or(0)));
            // `imported`: giorni di cui si conosce solo il totale; `declared_max`: il carico più alto dichiarato dalla fonte.
            Ok(json!({ "sets": sets, "best": best, "estimated_1rm": e1rm, "imported": crate::totals::points(conn, Some(id), None, None)?, "declared_max": crate::totals::declared_max(conn, id)? }))
        }
        "gym.list" => Ok(json!(rows(conn, "SELECT * FROM gym_equipment ORDER BY name", [])?)),
        "gym.set" => {
            conn.execute("INSERT INTO gym_equipment (name, available) VALUES (?1, ?2) ON CONFLICT(name) DO UPDATE SET available = excluded.available",
                (s(a, "name")?, a["available"].as_bool().unwrap_or(true) as i64))?;
            Ok(json!({ "saved": true }))
        }

        // ----- Programmi (Allenamento B) -----
        "programs.list" => Ok(json!(rows(conn, "SELECT p.*, (SELECT COUNT(*) FROM program_days d WHERE d.program_id = p.id) AS days FROM programs p ORDER BY active DESC, created_at DESC", [])?)),
        "programs.get" => program(conn, i(a, "id")?).map(crate::program::revised),
        // Salva un programma completo: { id?, name, goal?, days_per_week?, minutes?, days: [{ name, exercises: [{ exercise_id, sets, reps_min, reps_max, rir?, load_kg?, rest_s?, superset? }] }] }
        "programs.save" => crate::program::save(conn, a),
        "programs.activate" => {
            let id = i(a, "id")?;
            crate::program::activate(conn, id)?;
            Ok(json!({ "active": id }))
        }
        "programs.delete" => {
            conn.execute("DELETE FROM programs WHERE id = ?1", [i(a, "id")?])?;
            Ok(json!({ "deleted": true }))
        }
        // Prossima seduta della sequenza del programma attivo, indipendente dal giorno.
        "next" => next_day(conn),
        // Un'altra seduta della scheda come prossima, per una volta: { program_day_id }. Senza, si torna al giro.
        "next.choose" => choose_next(conn, a),

        // ----- Seduta (Allenamento A) -----
        // Avvia una seduta: { program_day_id? , name? }. Copia gli esercizi del giorno con i carichi dell'ultima volta.
        "workout.start" => start_workout(conn, a),
        "workout.active" => {
            let w = rows(conn, "SELECT id FROM workouts WHERE status IN ('active','paused') ORDER BY started_at DESC LIMIT 1", [])?;
            match w.first() {
                Some(r) => workout(conn, r["id"].as_i64().unwrap()),
                None => Ok(Value::Null),
            }
        }
        "workout.get" => workout(conn, i(a, "id")?),
        "workout.status" => {
            conn.execute("UPDATE workouts SET status = ?1 WHERE id = ?2", (s(a, "status")?, i(a, "id")?))?;
            Ok(json!({ "saved": true }))
        }
        "workout.note" => {
            conn.execute("UPDATE workouts SET note = ?1 WHERE id = ?2", (opt_s(a, "note"), i(a, "id")?))?;
            Ok(json!({ "saved": true }))
        }
        // Aggiorna una serie: { id, load_kg?, reps?, rir?, done?, set_type?, note? }
        "set.update" => {
            let id = i(a, "id")?;
            if let Some(v) = opt_f(a, "load_kg") {
                let before = crate::training_a::warm_base(conn, id)?;
                // Con `propagate` il nuovo carico passa alle serie di lavoro successive non fatte che avevano il carico di prima.
                // Quello di un riscaldamento no: la prima volta sono tutte vuote, e diventerebbe il peso di lavoro.
                if a["propagate"].as_bool().unwrap_or(false) {
                    conn.execute("UPDATE workout_sets SET load_kg = ?1 WHERE workout_id = (SELECT workout_id FROM workout_sets WHERE id = ?2)
                        AND exercise_id = (SELECT exercise_id FROM workout_sets WHERE id = ?2)
                        AND position = (SELECT position FROM workout_sets WHERE id = ?2) AND done = 0 AND set_type != 'warmup'
                        AND (SELECT set_type FROM workout_sets WHERE id = ?2) != 'warmup'
                        AND (set_index > (SELECT set_index FROM workout_sets WHERE id = ?2)) AND (load_kg IS (SELECT load_kg FROM workout_sets WHERE id = ?2))", (v, id))?;
                }
                conn.execute("UPDATE workout_sets SET load_kg = ?1 WHERE id = ?2", (v, id))?;
                // Cambiata la prima serie di lavoro, il riscaldamento da fare la segue.
                if let Some((w, e, base, n)) = before { crate::training_a::rewarm(conn, w, e, base, n)?; }
            }
            if let Some(v) = opt_i(a, "reps") { conn.execute("UPDATE workout_sets SET reps = ?1 WHERE id = ?2", (v, id))?; }
            if a.get("rir").is_some() { conn.execute("UPDATE workout_sets SET rir = ?1 WHERE id = ?2", (opt_i(a, "rir"), id))?; }
            if let Some(v) = checked_set_type(a)? {
                conn.execute("UPDATE workout_sets SET set_type = ?1 WHERE id = ?2", (v, id))?;
                // Il riscaldamento sta sempre in testa: una serie che lo diventa (o smette di esserlo) si sposta.
                renumber_sets(conn, id, None)?;
            }
            if a.get("note").is_some() { conn.execute("UPDATE workout_sets SET note = ?1 WHERE id = ?2", (opt_s(a, "note"), id))?; }
            if let Some(d) = a["done"].as_bool() {
                conn.execute("UPDATE workout_sets SET done = ?1, done_at = CASE WHEN ?1 = 1 THEN ?2 ELSE NULL END WHERE id = ?3", (d as i64, now(), id))?;
            }
            Ok(json!({ "saved": true }))
        }
        // Sposta una serie al posto di un'altra dello stesso esercizio: { id, onto }. Il riscaldamento resta in testa.
        "set.move" => {
            let (id, onto) = (i(a, "id")?, i(a, "onto")?);
            let group = |x: i64| -> CoreResult<Option<(i64, i64, bool)>> {
                Ok(conn.query_row("SELECT workout_id, exercise_id, set_type = 'warmup' FROM workout_sets WHERE id = ?1", [x], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?))).optional()?)
            };
            match (group(id)?, group(onto)?) {
                (Some(x), Some(y)) if x == y => { renumber_sets(conn, id, Some(onto))?; Ok(json!({ "saved": true })) }
                _ => Err(CoreError::new("invalid_argument", "Si sposta solo fra serie dello stesso esercizio e dello stesso gruppo: riscaldamento o lavoro.")),
            }
        }
        // Aggiunge una serie in coda a un esercizio della seduta: { workout_id, exercise_id, set_type? }.
        // Con set_type "warmup" la serie va in testa, al 60 % del carico di lavoro.
        "set.add" => {
            let (w, e) = (i(a, "workout_id")?, i(a, "exercise_id")?);
            if checked_set_type(a)? == Some("warmup") {
                let first = rows(conn, "SELECT * FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2 AND set_type != 'warmup' ORDER BY set_index LIMIT 1", (w, e))?;
                let Some(first) = first.first() else { return Err(CoreError::new("invalid_argument", "Nessuna serie di lavoro a cui far precedere il riscaldamento")) };
                let n: i64 = conn.query_row("SELECT COUNT(*) FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2 AND set_type = 'warmup'", (w, e), |r| r.get(0))?;
                conn.execute("UPDATE workout_sets SET set_index = set_index + 1 WHERE workout_id = ?1 AND exercise_id = ?2 AND set_type != 'warmup'", (w, e))?;
                let load = first["load_kg"].as_f64().map(crate::training_a::warmup_load);
                conn.execute("INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, set_type, target_reps, load_kg, reps, per_side, superset) VALUES (?1,?2,?3,?4,'warmup',8,?5,8,?6,?7)",
                    (w, e, first["position"].as_i64(), n + 1, load, first["per_side"].as_i64(), first["superset"].as_str()))?;
                let added = conn.last_insert_rowid();
                crate::training_a::rewarm(conn, w, e, first["load_kg"].as_f64(), n)?;
                return Ok(json!({ "id": added }));
            }
            // Uguale all'ultima serie: peso, ripetizioni e obiettivi.
            let last = row(conn, "SELECT * FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2 ORDER BY set_index DESC LIMIT 1", (w, e), "serie")
                .unwrap_or(json!({ "position": next_position(conn, w)?, "set_index": 0, "per_side": one_sided(conn, e)?, "target_rir": crate::training_a::default_rir(conn) }));
            let kind = checked_set_type(a)?.unwrap_or("working");
            conn.execute("INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, set_type, target_reps, target_rir, load_kg, reps, per_side, superset, note) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12)",
                (w, e, last["position"].as_i64(), last["set_index"].as_i64().unwrap_or(0) + 1, kind, last["target_reps"].as_i64(), last["target_rir"].as_i64(), last["load_kg"].as_f64(), last["reps"].as_i64().or(last["target_reps"].as_i64()), last["per_side"].as_i64(), last["superset"].as_str(), opt_s(a, "note")))?;
            Ok(json!({ "id": conn.last_insert_rowid() }))
        }
        "set.delete" => {
            conn.execute("DELETE FROM workout_sets WHERE id = ?1", [i(a, "id")?])?;
            Ok(json!({ "deleted": true }))
        }
        // Sostituisce un esercizio nella seduta: { workout_id, from_exercise_id, to_exercise_id }
        "workout.replace_exercise" => {
            // Le serie da fare passano al nuovo esercizio, con il suo ultimo carico noto (o nessuno) e il suo modo (un lato o no).
            let (to, w, from) = (i(a, "to_exercise_id")?, i(a, "workout_id")?, i(a, "from_exercise_id")?);
            let warm = rows(conn, "SELECT id, reps, done FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2 AND set_type = 'warmup' ORDER BY set_index", (w, from))?;
            let moved: Vec<(i64, Option<i64>, usize)> = warm.iter().enumerate().filter(|(_, s)| s["done"] != 1)
                .map(|(k, s)| (s["id"].as_i64().unwrap_or(0), s["reps"].as_i64(), k)).collect();
            let load: Option<f64> = conn.query_row("SELECT COALESCE(
                    (SELECT s.load_kg FROM workout_sets s JOIN workouts x ON x.id = s.workout_id WHERE s.exercise_id = ?1 AND s.done = 1 AND s.set_type != 'warmup' AND s.load_kg IS NOT NULL ORDER BY x.started_at DESC, s.set_index DESC LIMIT 1),
                    (SELECT load_kg FROM program_exercises WHERE exercise_id = ?1 AND load_kg IS NOT NULL LIMIT 1))", [to], |r| r.get(0))?;
            let uni: i64 = conn.query_row("SELECT unilateral FROM exercises WHERE id = ?1", [to], |r| r.get(0))
                .map_err(|_| CoreError::not_found("esercizio"))?;
            if from == to {
                return Err(CoreError::new("invalid_argument", "L'esercizio nuovo è lo stesso di quello da sostituire."));
            }
            let replaced = conn.execute("UPDATE workout_sets SET exercise_id = ?1, load_kg = CASE WHEN set_type = 'warmup' THEN NULL ELSE ?4 END, per_side = ?5 WHERE workout_id = ?2 AND exercise_id = ?3 AND done = 0",
                (to, w, from, load, uni))?;
            if replaced == 0 {
                return Err(CoreError::not_found("esercizio nella seduta"));
            }
            crate::training_a::rewarm_moved(conn, &moved, warm.len(), load)?;
            Ok(json!({ "saved": true, "replaced_sets": replaced, "load_kg": load }))
        }
        // Sostituzione intelligente: suggerimenti per livello, applicazione adattata, feedback.
        "substitute.suggest" => crate::substitute::suggest(conn, a),
        "substitute.apply" => crate::substitute::apply(conn, a),
        "substitute.feedback" => crate::substitute::feedback(conn, a),
        // Toglie un esercizio dalla seduta, con tutte le sue serie (anche quelle già fatte): { workout_id, exercise_id }
        "workout.remove_exercise" => {
            let (w, e) = (i(a, "workout_id")?, i(a, "exercise_id")?);
            let live: bool = conn.query_row("SELECT EXISTS(SELECT 1 FROM workouts WHERE id = ?1 AND status IN ('active','paused'))", [w], |r| r.get(0))?;
            if !live {
                return Err(CoreError::new("not_active", "Si può togliere un esercizio solo da una seduta in corso."));
            }
            let n = conn.execute("DELETE FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2", (w, e))?;
            Ok(json!({ "removed": n }))
        }
        // Aggiunge esercizi alla seduta: { workout_id, exercise_ids: [..], sets? }
        "workout.add_exercises" => {
            let w = i(a, "workout_id")?;
            let n = opt_i(a, "sets").unwrap_or(3).clamp(1, 20);
            let rir = crate::training_a::default_rir(conn);
            // Tutti o nessuno: un esercizio che non esiste non lascia a metà quelli prima.
            let tx = conn.unchecked_transaction()?;
            for e in a["exercise_ids"].as_array().ok_or_else(|| CoreError::arg("exercise_ids"))? {
                let pos = next_position(conn, w)?;
                let load = if crate::training_a::state_bool(conn, "progression.fill", true) { last_load(conn, e.as_i64())? } else { None };
                let side = one_sided(conn, e.as_i64().unwrap_or(0))?;
                for k in 1..=n {
                    conn.execute("INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, set_type, target_reps, target_rir, reps, load_kg, per_side) VALUES (?1,?2,?3,?4,'working',10,?6,10,?5,?7)",
                        (w, e.as_i64(), pos, k, load, rir, side))?;
                }
            }
            tx.commit()?;
            Ok(json!({ "saved": true }))
        }
        // Termina: salva, calcola il riepilogo e applica la progressione del carico. → riepilogo
        "workout.finish" => finish_workout(conn, i(a, "id")?, opt_s(a, "ended_at")),
        // Solo una seduta non ancora chiusa: se intanto è stata terminata altrove, resta nello storico.
        "workout.discard" => {
            let id = i(a, "id")?;
            if conn.execute("DELETE FROM workouts WHERE id = ?1 AND status <> 'done'", [id])? == 0
                && conn.query_row("SELECT EXISTS(SELECT 1 FROM workouts WHERE id = ?1)", [id], |r| r.get::<_, bool>(0))? {
                return Err(CoreError::new("not_active", "Questa seduta è già chiusa."));
            }
            Ok(json!({ "deleted": true }))
        }
        "workout.delete" => {
            conn.execute("DELETE FROM workouts WHERE id = ?1", [i(a, "id")?])?;
            Ok(json!({ "deleted": true }))
        }
        "plates" => {
            let avail: Vec<f64> = a["available"].as_array().map(|v| v.iter().filter_map(Value::as_f64).collect())
                .unwrap_or_else(|| vec![25.0, 20.0, 15.0, 10.0, 5.0, 2.5, 1.25]);
            let (p, rest) = calc::plates(f(a, "total")?, opt_f(a, "bar").unwrap_or_else(|| crate::training_a::default_bar(conn)), &avail);
            Ok(json!({ "per_side": p, "remainder": rest }))
        }
        "load_changes.list" => Ok(json!(rows(conn, "SELECT * FROM load_changes WHERE ?1 IS NULL OR exercise_id = ?1 ORDER BY at DESC", [opt_i(a, "exercise_id")])?)),
        // Cambio manuale del carico (calibrazione, valori iniziali): { exercise_id, to_kg, reason }
        "load_changes.set" => {
            let e = i(a, "exercise_id")?;
            let from = current_load(conn, e)?;
            conn.execute("INSERT INTO load_changes (exercise_id, at, from_kg, to_kg, reason) VALUES (?1,?2,?3,?4,?5)", (e, now(), from, f(a, "to_kg")?, s(a, "reason")?))?;
            conn.execute("UPDATE program_exercises SET load_kg = ?1 WHERE exercise_id = ?2 AND load_kg IS NOT ?1", (f(a, "to_kg")?, e))?;
            Ok(json!({ "saved": true }))
        }

        // ----- Storico, muscoli, misure (Allenamento B) -----
        // { month?: "2026-12", kind?: "strength"|"run"|"cardio" }: `cardio` comprende la corsa.
        "history.list" => Ok(json!(rows(conn,
            "SELECT w.*, (SELECT COUNT(*) FROM workout_sets s WHERE s.workout_id = w.id AND s.done = 1 AND s.set_type != 'warmup') AS sets,
                    (SELECT COALESCE(SUM(s.load_kg * s.reps * (1 + s.per_side)), 0) FROM workout_sets s WHERE s.workout_id = w.id AND s.done = 1 AND s.set_type != 'warmup') AS volume_kg
             FROM workouts w WHERE w.status = 'done' AND (?1 IS NULL OR substr(w.started_at, 1, 7) = ?1) AND (?2 IS NULL OR w.kind = ?2 OR (?2 = 'cardio' AND w.kind = 'run'))
             ORDER BY w.started_at DESC", (opt_s(a, "month"), opt_s(a, "kind")))?)),
        // Totali della settimana (lunedì–domenica) che contiene { date }.
        "history.week" => week_totals(conn, s(a, "date")?),
        // { date } → { from, to, records: [{ exercise_id, name, estimated_1rm, previous, load_kg, reps, date, workout_id }] } della settimana; vuoto se non ce ne sono.
        "records.week" => crate::progress::week_records(conn, s(a, "date")?),
        // Serie dirette per muscolo tra { from, to } (date incluse) e media settimanale.
        "muscles" => {
            let (from, to) = (s(a, "from")?, s(a, "to")?);
            let list = rows(conn, "SELECT e.muscle, COUNT(*) AS sets FROM workout_sets s JOIN workouts w ON w.id = s.workout_id JOIN exercises e ON e.id = s.exercise_id
                WHERE w.status = 'done' AND s.done = 1 AND s.set_type != 'warmup' AND substr(w.started_at,1,10) BETWEEN ?1 AND ?2 GROUP BY e.muscle ORDER BY sets DESC", (from, to))?;
            let days = days_between(from, to).max(1) as f64;
            let weeks = (days / 7.0).max(1.0);
            Ok(json!(list.into_iter().map(|mut r| { let n = r["sets"].as_f64().unwrap_or(0.0); r["per_week"] = json!((n / weeks * 10.0).round() / 10.0); r }).collect::<Vec<_>>()))
        }
        "body.list" => Ok(json!(rows(conn, "SELECT * FROM body_metrics WHERE ?1 IS NULL OR kind = ?1 ORDER BY date DESC, id DESC", [opt_s(a, "kind")])?)),
        "body.save" => {
            let date = s(a, "date")?;
            let valid = chrono::NaiveDate::parse_from_str(date, "%Y-%m-%d").map_err(|_| CoreError::arg("date"))?;
            if valid > chrono::Local::now().date_naive() {
                return Err(CoreError::new("invalid_argument", "La data della misura non può essere nel futuro."));
            }
            if let Some(id) = opt_i(a, "id") {
                conn.execute("UPDATE body_metrics SET date=?1, kind=?2, value=?3, unit=?4 WHERE id=?5", (s(a, "date")?, s(a, "kind")?, f(a, "value")?, s(a, "unit")?, id))?;
                Ok(json!({ "id": id }))
            } else {
                conn.execute("INSERT INTO body_metrics (date, kind, value, unit, source) VALUES (?1,?2,?3,?4,?5)",
                    (s(a, "date")?, s(a, "kind")?, f(a, "value")?, s(a, "unit")?, opt_s(a, "source").unwrap_or("manual".into())))?;
                Ok(json!({ "id": conn.last_insert_rowid() }))
            }
        }
        "body.delete" => {
            conn.execute("DELETE FROM body_metrics WHERE id = ?1", [i(a, "id")?])?;
            Ok(json!({ "deleted": true }))
        }
        "photos.list" => Ok(json!(rows(conn, "SELECT * FROM progress_photos ORDER BY date DESC", [])?)),
        "photos.add" => {
            conn.execute("INSERT INTO progress_photos (date, path, note) VALUES (?1,?2,?3)", (s(a, "date")?, s(a, "path")?, opt_s(a, "note")))?;
            Ok(json!({ "id": conn.last_insert_rowid() }))
        }
        "photos.delete" => {
            let id = i(a, "id")?;
            let old = rows(conn, "SELECT path FROM progress_photos WHERE id = ?1", [id])?;
            conn.execute("DELETE FROM progress_photos WHERE id = ?1", [id])?;
            crate::files::ask(conn, "progress_photos", old.first().and_then(|o| o["path"].as_str()))?;
            Ok(json!({ "deleted": true }))
        }

        // ----- Timer, stretching, corsa (Allenamento A) -----
        "timers.list" => Ok(json!(rows(conn, "SELECT * FROM timer_presets ORDER BY id", [])?)),
        "timers.save" => {
            conn.execute("INSERT INTO timer_presets (name, mode, work_s, rest_s, rounds) VALUES (?1,?2,?3,?4,?5)",
                (s(a, "name")?, s(a, "mode")?, i(a, "work_s")?, i(a, "rest_s")?, i(a, "rounds")?))?;
            Ok(json!({ "id": conn.last_insert_rowid() }))
        }
        "timers.delete" => {
            conn.execute("DELETE FROM timer_presets WHERE id = ?1", [i(a, "id")?])?;
            Ok(json!({ "deleted": true }))
        }
        "stretch.list" => Ok(json!(rows(conn, "SELECT * FROM stretch_routines ORDER BY id", [])?)),
        "stretch.save" => {
            conn.execute("INSERT INTO stretch_routines (name, items, custom) VALUES (?1, ?2, 1)", (s(a, "name")?, a["items"].to_string()))?;
            Ok(json!({ "id": conn.last_insert_rowid() }))
        }
        // Salva un'attività registrata: { kind: "run"|"timer"|"stretch", name, started_at, duration_s, distance_m?, route?: [[lat,lon],..] }
        "activity.save" => {
            let plan = opt_i(a, "run_plan_id");
            if let Some(p) = plan {
                let known: bool = conn.query_row("SELECT EXISTS(SELECT 1 FROM run_plan WHERE id = ?1)", [p], |r| r.get(0))?;
                if !known || s(a, "kind")? != "run" {
                    return Err(CoreError::new("invalid_argument", "La seduta del piano di corsa non esiste."));
                }
            }
            conn.execute("INSERT INTO workouts (name, kind, started_at, ended_at, status, duration_s, distance_m, route, splits, run_plan_id) VALUES (?1,?2,?3,?4,'done',?5,?6,?7,?8,?9)",
                (s(a, "name")?, s(a, "kind")?, started_at(a)?.ok_or_else(|| CoreError::arg("started_at"))?, opt_s(a, "ended_at").unwrap_or_else(now), i(a, "duration_s")?, opt_f(a, "distance_m"),
                 a.get("route").filter(|r| !r.is_null()).map(|r| r.to_string()), a.get("splits_s").filter(|r| !r.is_null()).map(|r| r.to_string()), plan))?;
            Ok(json!({ "id": conn.last_insert_rowid() }))
        }
        // Distanza e passo di un tracciato: { route: [[lat,lon],..], duration_s } → { distance_m, pace_s_per_km, splits_s: [..] }
        "run.stats" => {
            let pts: Vec<(f64, f64)> = a["route"].as_array().ok_or_else(|| CoreError::arg("route"))?.iter()
                .filter_map(|p| Some(if p.is_object() { (p["lat"].as_f64()?, p["lon"].as_f64()?) } else { (p[0].as_f64()?, p[1].as_f64()?) }))
                .filter(|(la, lo)| la.abs() <= 90.0 && lo.abs() <= 180.0).collect();
            if pts.len() < 2 {
                return Err(CoreError::new("invalid_argument", "Il percorso deve avere almeno due punti [lat, lon] in gradi."));
            }
            let d: f64 = pts.windows(2).map(|w| calc::haversine_m(w[0].0, w[0].1, w[1].0, w[1].1)).sum();
            let secs = f(a, "duration_s")?;
            Ok(json!({ "distance_m": d, "pace_s_per_km": calc::pace_s_per_km(secs, d) }))
        }
        // Comandi delle estensioni: prima Allenamento A, poi Allenamento B.
        _ => match crate::training_a::handle(conn, cmd, a) {
            Err(e) if e.code == "unknown_command" => match crate::training_c::handle(conn, cmd, a) {
                Err(e) if e.code == "unknown_command" => crate::training_b::handle(conn, cmd, a),
                other => other,
            },
            other => other,
        },
    }
}

/// Ricerca per parole (tutte devono comparire) su nome, sinonimi, muscolo e attrezzo, senza maiuscole né accenti.
/// Prima il nome uguale, poi quello che inizia così, poi quello che contiene le parole, infine i sinonimi; a parità, per nome.
/// Nomi inglesi del catalogo per codice.
pub(crate) fn english_names() -> std::collections::HashMap<&'static str, &'static str> {
    NAMES_EN.lines().filter(|l| !l.starts_with('#')).filter_map(|l| l.split_once('|')).collect()
}

/// Pertinenza di un nome (già passato da `norm`) per la ricerca `q`: 0 uguale, 1 comincia così, 2 ha tutte le parole, 3 altrove.
pub(crate) fn relevance(name: &str, q: &str) -> u8 {
    if name == q { 0 } else if name.starts_with(q) { 1 } else if q.split(' ').all(|w| name.contains(w)) { 2 } else { 3 }
}

fn search_exercises(list: &mut Vec<Value>, q: &str) {
    let q = crate::program::norm(q);
    if q.is_empty() {
        return;
    }
    let words: Vec<&str> = q.split(' ').collect();
    let text = |e: &Value, k: &str| crate::program::norm(e[k].as_str().unwrap_or(""));
    let english = english_names();
    let mut scored: Vec<(u8, Value)> = std::mem::take(list)
        .into_iter()
        .filter_map(|e| {
            let name = text(&e, "name");
            let en = crate::program::norm(e["code"].as_str().and_then(|c| english.get(c)).unwrap_or(&""));
            let hay = format!("{name} {en} {} {} {}", text(&e, "synonyms"), text(&e, "muscle"), text(&e, "equipment"));
            if !words.iter().all(|w| hay.contains(w)) {
                return None;
            }
            Some((relevance(&name, &q).min(relevance(&en, &q)), e))
        })
        .collect();
    scored.sort_by_key(|(s, _)| *s); // stabile: dentro lo stesso punteggio resta l'ordine per nome
    list.extend(scored.into_iter().map(|(_, e)| e));
}

fn short_of(name: &str) -> String {
    name.split_whitespace().take(2).filter_map(|w| w.chars().next()).collect::<String>().to_uppercase()
}

fn days_between(from: &str, to: &str) -> i64 {
    let p = |d: &str| chrono::NaiveDate::parse_from_str(d, "%Y-%m-%d").ok();
    match (p(from), p(to)) {
        (Some(a), Some(b)) => (b - a).num_days() + 1,
        _ => 1,
    }
}

fn next_position(conn: &Connection, w: i64) -> CoreResult<i64> {
    Ok(conn.query_row("SELECT COALESCE(MAX(position), 0) + 1 FROM workout_sets WHERE workout_id = ?1", [w], |r| r.get(0))?)
}

fn current_load(conn: &Connection, exercise: i64) -> CoreResult<Option<f64>> {
    let r = rows(conn, "SELECT load_kg FROM program_exercises WHERE exercise_id = ?1 AND load_kg IS NOT NULL LIMIT 1", [exercise])?;
    Ok(r.first().and_then(|v| v["load_kg"].as_f64()))
}

/// Il carico della prima serie di lavoro dell'ultima seduta conclusa con questo esercizio.
fn last_load(conn: &Connection, exercise: Option<i64>) -> CoreResult<Option<f64>> {
    Ok(conn.query_row("SELECT s.load_kg FROM workout_sets s JOIN workouts x ON x.id = s.workout_id
        WHERE s.exercise_id = ?1 AND x.status = 'done' AND s.done = 1 AND s.set_type != 'warmup' AND s.load_kg > 0 ORDER BY x.started_at DESC, s.set_index LIMIT 1", [exercise], |r| r.get(0)).optional()?)
}

/// Il peso da proporre: quello scritto nel programma, altrimenti l'ultimo fatto. Senza né l'uno né l'altro non si inventa.
pub fn proposed_load(conn: &Connection, program_kg: &Value, exercise: Option<i64>) -> CoreResult<Option<f64>> {
    match program_kg.as_f64() {
        Some(kg) => Ok(Some(kg)),
        None => last_load(conn, exercise),
    }
}

pub(crate) fn program(conn: &Connection, id: i64) -> CoreResult<Value> {
    let mut p = row(conn, "SELECT * FROM programs WHERE id = ?1", [id], "scheda")?;
    let mut days = rows(conn, "SELECT d.*, g.name AS gym FROM program_days d LEFT JOIN gyms g ON g.id = d.gym_id WHERE d.program_id = ?1 ORDER BY d.position, d.gid", [id])?;
    for d in days.iter_mut() {
        let mut ex = crate::program::day_exercises(conn, d["id"].as_i64().unwrap_or(0))?;
        for e in ex.iter_mut() {
            e["custom"] = crate::program::custom_of(e);
        }
        let sets: i64 = ex.iter().map(|e| e["sets"].as_i64().unwrap_or(0)).sum();
        d["estimated_min"] = json!(crate::program::estimate_minutes(&ex));
        d["total_sets"] = json!(sets);
        d["exercises"] = json!(ex);
    }
    p["days"] = json!(days);
    Ok(p)
}

/// Prossima seduta: la prima del programma non ancora fatta in questo giro (`program::round`). Dopo una seduta
/// fuori ordine restano proposte quelle saltate. I giorni di riposo stanno nella sequenza: se il prossimo passo è un
/// riposo, `rest_first` lo dice e `day` è comunque la seduta che viene dopo (avviarla salta il riposo).
/// `done_ids`: sedute già fatte nel giro. `chosen`: `day` l'ha scelta la persona per questa volta, e `turn` è quella del giro.
fn next_day(conn: &Connection) -> CoreResult<Value> {
    let Some(p) = rows(conn, "SELECT id FROM programs WHERE active = 1 LIMIT 1", [])?.into_iter().next() else { return Ok(Value::Null) };
    let pid = p["id"].as_i64().unwrap();
    let full = program(conn, pid)?;
    let days = full["days"].as_array().cloned().unwrap_or_default();
    if !days.iter().any(|d| d["kind"] != "rest") {
        return Ok(Value::Null);
    }
    let round = crate::program::round(conn, pid)?;
    let done = |d: &Value| d["id"].as_i64().is_some_and(|id| round.done.contains(&id));
    // Un riposo è superato se è segnato o se la seduta che lo segue è già stata fatta.
    let passed = |k: usize| done(&days[k]) || (days[k]["kind"] == "rest" && days[k + 1..].iter().find(|d| d["kind"] != "rest").is_some_and(done));
    let rest_first = (0..days.len()).find(|&k| !passed(k)).filter(|&k| days[k]["kind"] == "rest")
        .map(|k| json!({ "id": days[k]["id"], "name": days[k]["name"] }));
    let (made, todo): (Vec<&Value>, Vec<&Value>) = days.iter().filter(|d| d["kind"] != "rest").partition(|d| done(d));
    let done_ids: Vec<Value> = made.iter().map(|d| d["id"].clone()).collect();
    let mut training: Vec<&Value> = todo.into_iter().chain(made).collect();
    let turn = json!({ "id": training[0]["id"], "name": training[0]["name"] });
    // La scelta mette quella seduta davanti e salta il riposo; le altre restano nel loro ordine.
    let chosen = chosen_next(conn, pid)?.and_then(|id| training.iter().position(|d| d["id"].as_i64() == Some(id))).filter(|&k| k > 0);
    if let Some(k) = chosen {
        let d = training.remove(k);
        training.insert(0, d);
    }
    let rest_first = rest_first.filter(|_| chosen.is_none());
    let mut day = training[0].clone();
    // Chi ha valori propri per settimana o per serie mostra quelli della settimana in corso.
    let plan = crate::program::plan_of(conn, pid)?;
    for e in day["exercises"].as_array_mut().into_iter().flatten().filter(|e| crate::program::has_own(e)) {
        let t = plan.target(round.week, e);
        (e["sets"], e["reps_min"], e["reps_max"], e["rir"], e["list"]) = (json!(t.sets), json!(t.reps_min), json!(t.reps_max), json!(t.rir), t.sets_json());
    }
    day["total_sets"] = json!(day["exercises"].as_array().into_iter().flatten().filter_map(|e| e["sets"].as_i64()).sum::<i64>());
    let order: Vec<Value> = training.iter().map(|d| d["name"].clone()).collect();
    // Ultima serie di lavoro del primo esercizio, per la riga «Panca piana · Ultima serie».
    let first = &day["exercises"][0];
    let last_set = rows(conn, "SELECT s.load_kg, s.reps FROM workout_sets s JOIN workouts w ON w.id = s.workout_id
        WHERE s.exercise_id = ?1 AND s.done = 1 AND s.set_type != 'warmup' AND w.status = 'done' ORDER BY w.started_at DESC, s.set_index DESC LIMIT 1", [first["exercise_id"].as_i64()])?;
    Ok(json!({ "program_id": pid, "program": full["name"], "day": day, "order": order, "first_exercise": first["name"], "last_set": last_set.first(), "rest_first": rest_first, "done_ids": done_ids, "week": round.week, "cycles": plan.cycles, "chosen": chosen.is_some(), "turn": turn }))
}

/// La scelta sta in `training_state`, che si sincronizza già; una versione che non la conosce la ignora e propone il giro.
/// Il giorno è scritto col suo `gid`: gli id cambiano da un dispositivo all'altro.
const NEXT_CHOICE: &str = "next";

/// La seduta scelta per la prossima volta, finché vale: fino alla prima seduta della scheda cominciata da quel momento in poi.
/// Non si cancella nulla: una seduta eliminata, o arrivata da un altro dispositivo, dà la stessa risposta ovunque.
fn chosen_next(conn: &Connection, program: i64) -> CoreResult<Option<i64>> {
    let saved: Option<String> = conn.query_row("SELECT value FROM training_state WHERE key = ?1", [NEXT_CHOICE], |r| r.get(0)).optional()?;
    let v: Value = saved.and_then(|t| serde_json::from_str(&t).ok()).unwrap_or(Value::Null);
    let (Some(day), Some(at)) = (v["day"].as_str(), v["at"].as_str()) else { return Ok(None) };
    Ok(conn.query_row("SELECT id FROM program_days WHERE gid = ?1 AND program_id = ?2 AND kind != 'rest'
        AND NOT EXISTS (SELECT 1 FROM workouts w JOIN program_days d ON d.id = w.program_day_id WHERE d.program_id = ?2 AND w.status = 'done' AND w.started_at >= ?3)",
        (day, program, at), |r| r.get(0)).optional()?)
}

fn choose_next(conn: &Connection, a: &Value) -> CoreResult<Value> {
    match opt_i(a, "program_day_id") {
        None => { conn.execute("DELETE FROM training_state WHERE key = ?1", [NEXT_CHOICE])?; }
        Some(day) => {
            let gid: Option<String> = conn.query_row("SELECT d.gid FROM program_days d JOIN programs p ON p.id = d.program_id WHERE d.id = ?1 AND d.kind != 'rest' AND p.active = 1", [day], |r| r.get(0)).optional()?;
            let gid = gid.ok_or_else(|| CoreError::new("invalid_argument", "Si può scegliere solo una seduta della scheda attiva."))?;
            conn.execute("INSERT INTO training_state (key, value) VALUES (?1, ?2) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                (NEXT_CHOICE, json!({ "day": gid, "at": now() }).to_string()))?;
        }
    }
    next_day(conn)
}

/// Il giorno di `AAAA-MM-GG…`, se è una data vera.
fn day_of(at: &str) -> Option<chrono::NaiveDate> {
    chrono::NaiveDate::parse_from_str(at.get(..10)?, "%Y-%m-%d").ok()
}

/// `started_at`, se c'è, deve cominciare con una data vera.
fn started_at(a: &Value) -> CoreResult<Option<String>> {
    let at = opt_s(a, "started_at");
    if at.as_deref().is_some_and(|x| day_of(x).is_none()) {
        return Err(CoreError::arg("started_at"));
    }
    Ok(at)
}

fn start_workout(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let begun = started_at(a)?;
    let tx = conn.unchecked_transaction()?;
    let day = opt_i(a, "program_day_id");
    let name = match day {
        Some(d) => tx.query_row("SELECT name FROM program_days WHERE id = ?1", [d], |r| r.get::<_, String>(0))?,
        None => opt_s(a, "name").unwrap_or("Seduta libera".into()),
    };
    // Una sola seduta aperta alla volta: se ce n'è già una, la restituisce.
    if let Some(open) = rows(&tx, "SELECT id FROM workouts WHERE status IN ('active','paused') ORDER BY started_at DESC LIMIT 1", [])?.first() {
        let id = open["id"].as_i64().unwrap();
        tx.commit()?;
        return workout(conn, id);
    }
    let fill = crate::training_a::state_bool(&tx, "progression.fill", true);
    // Schema e settimana del ciclo del programma di questo giorno (prima di aggiungere la seduta).
    let plan = match day {
        Some(d) => {
            let program: i64 = tx.query_row("SELECT program_id FROM program_days WHERE id = ?1", [d], |r| r.get(0))?;
            Some((crate::program::plan_of(&tx, program)?, crate::program::current_week(&tx, program)?))
        }
        None => None,
    };
    tx.execute("INSERT INTO workouts (program_day_id, name, kind, started_at, status, week) VALUES (?1, ?2, 'strength', ?3, 'active', ?4)",
        (day, &name, begun.unwrap_or_else(now), plan.as_ref().map(|p| p.1)))?;
    let w = tx.last_insert_rowid();
    if let Some(d) = day {
        let (plan, week) = plan.expect("giorno senza programma");
        // La posizione nella seduta è il posto nell'elenco: dopo una sincronizzazione due righe del programma possono avere la stessa.
        for (pos, e) in (1i64..).zip(crate::program::day_exercises(&tx, d)?) {
            // Il peso proposto: quello del programma, altrimenti l'ultimo fatto.
            let load = if fill { proposed_load(&tx, &e["load_kg"], e["exercise_id"].as_i64())? } else { None };
            for (k, t) in (1i64..).zip(plan.target(week, &e).list) {
                // Nel campo il centro dell'intervallo (7–9 → 8); l'obiettivo per far salire il carico resta il massimo.
                tx.execute("INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, set_type, target_reps, target_rir, load_kg, reps, per_side, superset, note) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?11,?9,?10,?12)",
                    (w, e["exercise_id"].as_i64(), pos, k, t.set_type, t.reps_max, t.rir, load, e["unilateral"].as_i64(), e["superset"].as_str(), (t.reps_min + t.reps_max) / 2, &t.note))?;
            }
        }
    }
    tx.commit()?;
    workout(conn, w)
}

/// Seduta con esercizi, serie, «ultima volta» e totali (durata, serie fatte, volume).
fn workout(conn: &Connection, id: i64) -> CoreResult<Value> {
    let mut w = row(conn, "SELECT * FROM workouts WHERE id = ?1", [id], "seduta")?;
    let sets = rows(conn, "SELECT s.*, e.name, e.short, e.muscle, e.unilateral, e.equipment FROM workout_sets s JOIN exercises e ON e.id = s.exercise_id WHERE workout_id = ?1 ORDER BY position, set_index", [id])?;
    // Tempo attivo: dall'avvio, meno le pause (anche quella in corso). Per le sedute chiuse vale duration_s.
    let paused = w["status"] == "paused";
    let elapsed = if w["status"] == "done" { w["duration_s"].as_i64().unwrap_or(0) } else {
        let to = if paused { w["paused_at"].as_str().map(str::to_string).unwrap_or_else(now) } else { now() };
        (crate::training_a::seconds_between(w["started_at"].as_str().unwrap_or(""), &to) - w["paused_s"].as_i64().unwrap_or(0)).max(0)
    };
    w["elapsed_s"] = json!(elapsed);
    w["paused"] = json!(paused);
    // Valori propri e nota degli esercizi del programma, per la settimana di questa seduta.
    let plan = rows(conn, "SELECT d.id, d.program_id FROM program_days d JOIN workouts w ON w.program_day_id = d.id WHERE w.id = ?1", [id])?;
    let (planned, plan) = match plan.first() {
        Some(d) => (crate::program::day_exercises(conn, d["id"].as_i64().unwrap_or(0))?, Some(crate::program::plan_of(conn, d["program_id"].as_i64().unwrap_or(0))?)),
        None => (Vec::new(), None),
    };
    let week = w["week"].as_i64().unwrap_or(1);
    let mut exercises: Vec<Value> = Vec::new();
    for s in &sets {
        let eid = s["exercise_id"].as_i64();
        if exercises.last().map(|e| e["exercise_id"].as_i64() != eid).unwrap_or(true) {
            let prev = rows(conn, "SELECT s.set_index, s.set_type, s.load_kg, s.reps, s.rir FROM workout_sets s WHERE s.exercise_id = ?1 AND s.done = 1 AND s.workout_id =
                (SELECT w.id FROM workouts w JOIN workout_sets x ON x.workout_id = w.id WHERE x.exercise_id = ?1 AND w.status = 'done' AND w.id != ?2 ORDER BY w.started_at DESC LIMIT 1) ORDER BY set_index", (eid, id))?;
            let rest: Option<i64> = conn.query_row("SELECT pe.rest_s FROM program_exercises pe JOIN workouts w ON w.program_day_id = pe.day_id WHERE w.id = ?1 AND pe.exercise_id = ?2", (id, eid), |r| r.get(0)).ok();
            let goal = rows(conn, "SELECT pe.reps_min, pe.reps_max, pe.rir FROM program_exercises pe JOIN workouts w ON w.program_day_id = pe.day_id WHERE w.id = ?1 AND pe.exercise_id = ?2", (id, eid))?;
            exercises.push(json!({ "exercise_id": eid, "name": s["name"], "short": s["short"], "muscle": s["muscle"], "unilateral": s["unilateral"], "previous": prev,
                "note": s["note"], "superset": s["superset"], "program_note": planned.iter().find(|e| e["exercise_id"].as_i64() == eid).map(|e| e["note"].clone()), "rest_s": rest.unwrap_or_else(|| crate::training_a::default_rest(conn)), "goal": goal.first(), "sets": [] }));
            // Peso proposto e, se non ce n'è uno, la domanda: si chiede una volta sola, per la prima serie.
            let of_plan = planned.iter().find(|e| e["exercise_id"].as_i64() == eid).map(|e| e["load_kg"].clone()).unwrap_or(Value::Null);
            let kg = proposed_load(conn, &of_plan, eid)?;
            let empty = sets.iter().filter(|x| x["exercise_id"].as_i64() == eid && x["set_type"] != "warmup").all(|x| x["load_kg"].is_null() && x["done"] != 1);
            let last = exercises.last_mut().unwrap();
            last["suggested_kg"] = json!(kg);
            last["ask_load"] = json!(kg.is_none() && empty && s["equipment"] != "Corpo libero");
            // Solo una stima, con il motivo: non entra nelle serie finché la persona non la accetta. Il peso scritto nel programma vince.
            let first = sets.iter().find(|x| x["exercise_id"].as_i64() == eid && x["set_type"] != "warmup");
            let untouched = sets.iter().filter(|x| x["exercise_id"].as_i64() == eid && x["set_type"] != "warmup")
                .all(|x| x["done"] != 1 && (x["load_kg"].is_null() || x["load_kg"].as_f64() == kg));
            if let (true, true, "active" | "paused", Some(e), Some(first)) = (of_plan.is_null(), untouched, w["status"].as_str().unwrap_or(""), eid, first) {
                if s["equipment"] != "Corpo libero" {
                    let day = w["started_at"].as_str().unwrap_or("").get(..10).unwrap_or("").to_string();
                    last["estimate"] = json!(crate::coach::estimate(conn, e, &day, first["target_reps"].as_i64().or(first["reps"].as_i64()).unwrap_or(8), first["target_rir"].as_i64().unwrap_or(2))?
                        .filter(|x| x["kg"].as_f64() != kg));
                }
            }
            if let (Some(e), Some(plan)) = (planned.iter().find(|e| e["exercise_id"].as_i64() == eid && crate::program::has_own(e)), &plan) {
                let t = plan.target(week, e);
                exercises.last_mut().unwrap()["goal"] = json!({ "reps_min": t.reps_min, "reps_max": t.reps_max, "rir": t.rir, "list": t.sets_json() });
            }
        }
        let ex = exercises.last_mut().unwrap();
        ex["sets"].as_array_mut().unwrap().push(s.clone());
    }
    let done: Vec<&Value> = sets.iter().filter(|s| s["done"] == 1 && s["set_type"] != "warmup").collect();
    let volume: f64 = done.iter().map(|s| calc::set_volume(s["load_kg"].as_f64().unwrap_or(0.0), s["reps"].as_i64().unwrap_or(0), s["per_side"] == 1)).sum();
    let working = sets.iter().filter(|s| s["set_type"] != "warmup").count();
    w["exercises"] = json!(exercises);
    w["sets_done"] = json!(done.len());
    w["sets_total"] = json!(working);
    w["volume_kg"] = json!(volume);
    Ok(w)
}

/// 1 se l'esercizio si fa un lato alla volta: le sue serie contano il doppio.
fn one_sided(conn: &Connection, exercise: i64) -> CoreResult<i64> {
    Ok(conn.query_row("SELECT unilateral FROM exercises WHERE id = ?1", [exercise], |r| r.get(0)).optional()?.unwrap_or(0))
}

/// Terminando, le serie non fatte si tolgono. La nota dell'esercizio sta nella prima: se è fra quelle, passa alla prima serie fatta
/// dello stesso blocco, prima della nota che c'è già. Ciò che la scheda dice di una serie vale solo per quella, e non si passa.
fn keep_notes(conn: &Connection, id: i64) -> CoreResult<()> {
    let left = rows(conn, "SELECT exercise_id, position, note FROM workout_sets WHERE workout_id = ?1 AND done = 0 AND TRIM(COALESCE(note, '')) <> '' ORDER BY position, set_index", [id])?;
    if left.is_empty() {
        return Ok(());
    }
    let mut planned: Vec<(Option<i64>, String)> = Vec::new();
    if let Some(d) = rows(conn, "SELECT d.id, d.program_id, w.week FROM workouts w JOIN program_days d ON d.id = w.program_day_id WHERE w.id = ?1", [id])?.first() {
        let plan = crate::program::plan_of(conn, d["program_id"].as_i64().unwrap_or(0))?;
        for e in crate::program::day_exercises(conn, d["id"].as_i64().unwrap_or(0))? {
            planned.extend(plan.target(d["week"].as_i64().unwrap_or(1), &e).list.into_iter().filter_map(|t| Some((e["exercise_id"].as_i64(), t.note?))));
        }
    }
    let mut kept: Vec<(i64, Vec<String>)> = Vec::new();
    for s in &left {
        let (e, note) = (s["exercise_id"].as_i64(), s["note"].as_str().unwrap_or("").trim());
        if planned.iter().any(|(x, n)| *x == e && n == note) {
            continue;
        }
        let first: Option<i64> = conn.query_row("SELECT id FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2 AND position = ?3 AND done = 1 ORDER BY set_index LIMIT 1",
            (id, e, s["position"].as_i64()), |r| r.get(0)).optional()?;
        let Some(first) = first else { continue };
        match kept.iter_mut().find(|k| k.0 == first) {
            Some(k) if k.1.iter().any(|n| n == note) => {}
            Some(k) => k.1.push(note.to_string()),
            None => kept.push((first, vec![note.to_string()])),
        }
    }
    for (set, mut notes) in kept {
        let own: Option<String> = conn.query_row("SELECT note FROM workout_sets WHERE id = ?1", [set], |r| r.get(0))?;
        if let Some(own) = own.filter(|n| !n.trim().is_empty() && !notes.iter().any(|x| x == n.trim())) {
            notes.push(own);
        }
        conn.execute("UPDATE workout_sets SET note = ?1 WHERE id = ?2", (notes.join("\n"), set))?;
    }
    Ok(())
}

fn finish_workout(conn: &Connection, id: i64, ended_at: Option<String>) -> CoreResult<Value> {
    // Una seduta registrata dopo si chiude alla sua ora, non adesso: altrimenti durerebbe mesi.
    let end = match ended_at {
        None => now(),
        Some(t) => {
            let parsed = chrono::NaiveDateTime::parse_from_str(&t, "%Y-%m-%dT%H:%M:%S").map_err(|_| CoreError::arg("ended_at"))?;
            let start: String = conn.query_row("SELECT started_at FROM workouts WHERE id = ?1", [id], |r| r.get(0)).optional()?.ok_or_else(|| CoreError::not_found("seduta"))?;
            if t.as_str() <= start.as_str() || parsed > chrono::Local::now().naive_local() {
                return Err(CoreError::new("invalid_argument", "La fine della seduta deve venire dopo l'inizio e non essere nel futuro."));
            }
            t
        }
    };
    // Chiusa una volta sola: una seconda finish non riapplica la progressione.
    let status: String = conn.query_row("SELECT status FROM workouts WHERE id = ?1", [id], |r| r.get(0)).optional()?.ok_or_else(|| CoreError::not_found("seduta"))?;
    if status == "done" {
        return Err(CoreError::new("not_active", "Questa seduta è già chiusa."));
    }
    crate::training_a::resume(conn, id)?;
    let tx = conn.unchecked_transaction()?;
    tx.execute("UPDATE workouts SET status = 'done', ended_at = ?1,
        duration_s = MAX(0, CAST((julianday(?1) - julianday(started_at)) * 86400 AS INTEGER) - paused_s) WHERE id = ?2", (&end, id))?;
    keep_notes(&tx, id)?;
    tx.execute("DELETE FROM workout_sets WHERE workout_id = ?1 AND done = 0", [id])?;
    // Progressione del carico per ogni esercizio del programma.
    let mut changes = Vec::new();
    let day: Option<i64> = tx.query_row("SELECT program_day_id FROM workouts WHERE id = ?1", [id], |r| r.get(0))?;
    if let Some(day) = day {
        let (program, week): (i64, Option<i64>) = tx.query_row("SELECT d.program_id, w.week FROM program_days d JOIN workouts w ON w.id = ?2 WHERE d.id = ?1", (day, id), |r| Ok((r.get(0)?, r.get(1)?)))?;
        let plan = crate::program::plan_of(&tx, program)?;
        for pe in crate::program::day_exercises(&tx, day)? {
            let eid = pe["exercise_id"].as_i64().unwrap();
            // Senza un carico nel programma si parte da quello della prima serie fatta: così la volta dopo c'è.
            let load = match pe["load_kg"].as_f64() {
                Some(kg) => kg,
                None => match tx.query_row("SELECT load_kg FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2 AND set_type != 'warmup' AND load_kg > 0 ORDER BY set_index LIMIT 1", (id, eid), |r| r.get::<_, f64>(0)).optional()? {
                    Some(kg) => kg,
                    None => continue,
                },
            };
            let t = plan.target(week.unwrap_or(1), &pe);
            let periodized = plan.periodized() || !pe["custom"].is_null() || crate::program::has_own(&pe);
            // Se l'obiettivo cambia da una serie all'altra, ogni serie si misura sul suo.
            // Adattamento dinamico (calc::adapt_next_session): surplus ripetizioni+RIR,
            // mediana delle serie di lavoro, tetti e gradino dell'attrezzo, motivo in parole.
            let equipment: String = tx.query_row("SELECT equipment FROM exercises WHERE id = ?1", [eid], |r| r.get(0)).unwrap_or_default();
            let sets: Vec<calc::AdaptInput> = rows(&tx, "SELECT reps, rir, target_reps, target_rir, set_type, load_kg FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2 AND set_type != 'warmup' ORDER BY set_index", (id, eid))?
                .iter().enumerate().map(|(k, s)| {
                    // Ogni serie sul suo intervallo: quello scritto nel programma, o il target salvato in seduta.
                    let mine = t.list.get(k).or(t.list.last());
                    let (lo, hi, rir_t) = if periodized {
                        mine.map_or((t.reps_min, t.reps_max, t.rir), |x| (x.reps_min, x.reps_max, x.rir))
                    } else { (t.reps_min, t.reps_max, t.rir) };
                    calc::AdaptInput {
                        load_kg: s["load_kg"].as_f64(),
                        reps_done: s["reps"].as_i64().unwrap_or(0),
                        rir_done: s["rir"].as_i64(),
                        reps_min: lo, reps_max: hi, target_rir: rir_t,
                        set_type: s["set_type"].as_str().unwrap_or("working").into(),
                        step_kg: Some(calc::default_step_kg(&equipment)),
                        misses_in_a_row: 0, intra_session: false,
                    }
                }).collect();
            if sets.is_empty() {
                continue;
            }
            // La settimana di scarico non muove i carichi.
            if t.deload {
                continue;
            }
            // Base: carico davvero sollevato nelle serie di lavoro (mediana), non solo quello in scheda.
            let mut lifted: Vec<f64> = sets.iter().filter(|s| crate::calc::set_type_guides_progression(&s.set_type))
                .filter_map(|s| s.load_kg).filter(|v| *v > 0.0).collect();
            lifted.sort_by(|a, b| a.partial_cmp(b).unwrap());
            let load = lifted.get(lifted.len().saturating_sub(1) / 2).copied().unwrap_or(load);
            let misses = recent_misses(&tx, eid, &plan, &pe, periodized)?;
            let sets: Vec<calc::AdaptInput> = sets.into_iter().map(|mut s| { s.misses_in_a_row = misses; s }).collect();
            // Il carico sale solo se sono state fatte tutte le serie previste dal programma.
            let planned = t.sets; let working_done = sets.iter().filter(|s| crate::calc::set_type_guides_progression(&s.set_type)).count() as i64;
            let out = calc::adapt_next_session(&sets, load, calc::default_step_kg(&equipment));
            let (to, reason) = if out.action == "increase" && working_done < planned {
                (load, "Non tutte le serie previste sono state fatte".to_string())
            } else {
                (out.load_kg.unwrap_or(load), out.reason.clone())
            };
            tx.execute("INSERT INTO load_changes (exercise_id, at, from_kg, to_kg, reason) VALUES (?1,?2,?3,?4,?5)", (eid, &end, load, to, &reason))?;
            // Solo se cambia: una riga riscritta uguale vincerebbe su una modifica al programma fatta intanto altrove.
            tx.execute("UPDATE program_exercises SET load_kg = ?1 WHERE id = ?2 AND load_kg IS NOT ?1", (to, pe["id"].as_i64()))?;
            changes.push(json!({ "exercise_id": eid, "from_kg": load, "to_kg": to, "reason": reason, "target_reps": out.target_reps, "confidence": out.confidence }));
        }
    }
    tx.commit()?;
    let mut w = workout(conn, id)?;
    // Record personali: massimale stimato migliore di tutti i precedenti.
    let mut records = Vec::new();
    for e in w["exercises"].as_array().cloned().unwrap_or_default() {
        let eid = e["exercise_id"].as_i64();
        let best_now = e["sets"].as_array().unwrap().iter().filter(|s| s["set_type"] != "warmup")
            .map(|s| calc::estimated_1rm(s["load_kg"].as_f64().unwrap_or(0.0), s["reps"].as_i64().unwrap_or(0))).fold(0.0, f64::max);
        let before: f64 = rows(conn, "SELECT s.load_kg, s.reps FROM workout_sets s JOIN workouts w ON w.id = s.workout_id WHERE s.exercise_id = ?1 AND w.id != ?2 AND w.status = 'done' AND s.done = 1 AND s.set_type != 'warmup'", (eid, id))?
            .iter().map(|s| calc::estimated_1rm(s["load_kg"].as_f64().unwrap_or(0.0), s["reps"].as_i64().unwrap_or(0))).fold(0.0, f64::max);
        if before > 0.0 && best_now > before {
            records.push(json!({ "exercise_id": eid, "name": e["name"], "estimated_1rm": best_now }));
        }
    }
    w["records"] = json!(records);
    w["load_changes"] = json!(changes);
    // Una riga importata o arrivata da un altro dispositivo può avere una data sbagliata: vale la settimana di oggi.
    let date = w["started_at"].as_str().and_then(day_of).unwrap_or_else(|| chrono::Local::now().date_naive());
    w["week"] = week_totals(conn, &date.to_string())?;
    Ok(w)
}

/// Con un programma a settimane ogni serie si confronta con il proprio obiettivo di allora.
/// Dentro l'intervallo non si è sotto l'obiettivo: manca solo la serie che scende sotto il proprio minimo.
fn recent_misses(conn: &Connection, eid: i64, plan: &crate::program::Plan, pe: &Value, own_targets: bool) -> CoreResult<i64> {
    let ws = rows(conn, "SELECT DISTINCT w.id, w.week FROM workouts w JOIN workout_sets s ON s.workout_id = w.id WHERE s.exercise_id = ?1 AND w.status = 'done' ORDER BY w.started_at DESC LIMIT 3", [eid])?;
    let mut misses = 0;
    for w in ws {
        let t = plan.target(w["week"].as_i64().unwrap_or(1), pe);
        let sets = rows(conn, "SELECT reps, rir, target_reps, target_rir FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2 AND set_type IN ('working','normal') ORDER BY set_index", (w["id"].as_i64(), eid))?;
        // Il minimo di una serie: nella seduta c'è solo il suo massimo, l'ampiezza viene dalla serie del programma.
        let least = |k: usize, s: &Value| {
            let mine = t.list.get(k).or(t.list.last()).map_or((t.reps_min, t.reps_max), |x| (x.reps_min, x.reps_max));
            match s["target_reps"].as_i64().filter(|m| own_targets && *m != mine.1) {
                None => mine.0,
                // Una serie saltata o aggiunta sposta le altre: si cerca quella con lo stesso massimo.
                Some(m) => t.list.iter().filter(|x| x.reps_max == m).map(|x| x.reps_min).min().unwrap_or(m - (mine.1 - mine.0)),
            }
        };
        let rir = |s: &Value| if own_targets { s["target_rir"].as_i64().unwrap_or(t.rir) } else { t.rir };
        // Un RIR non registrato non dice nulla: non conta come «sotto l'obiettivo».
        if sets.iter().enumerate().any(|(k, s)| s["reps"].as_i64().unwrap_or(0) < least(k, s) || s["rir"].as_i64().is_some_and(|r| r < rir(s))) {
            misses += 1;
        } else {
            break;
        }
    }
    Ok(misses)
}

pub(crate) fn week_totals(conn: &Connection, date: &str) -> CoreResult<Value> {
    let d = chrono::NaiveDate::parse_from_str(date, "%Y-%m-%d").map_err(|_| CoreError::arg("date"))?;
    use chrono::Datelike;
    let monday = d - chrono::Duration::days(d.weekday().num_days_from_monday() as i64);
    let sunday = monday + chrono::Duration::days(6);
    let (m, s_) = (monday.to_string(), sunday.to_string());
    let r = row(conn, "SELECT COUNT(*) AS sessions, COALESCE(SUM(duration_s),0) AS duration_s,
        COALESCE(SUM(CASE WHEN kind = 'strength' THEN 1 ELSE 0 END),0) AS strength_sessions,
        COALESCE(SUM(distance_m),0) AS distance_m FROM workouts WHERE status = 'done' AND substr(started_at,1,10) BETWEEN ?1 AND ?2", (&m, &s_), "settimana")?;
    let vol: f64 = conn.query_row("SELECT COALESCE(SUM(s.load_kg * s.reps * (1 + s.per_side)),0) FROM workout_sets s JOIN workouts w ON w.id = s.workout_id
        WHERE w.status = 'done' AND s.done = 1 AND s.set_type != 'warmup' AND substr(w.started_at,1,10) BETWEEN ?1 AND ?2", (&m, &s_), |r| r.get(0))?;
    let planned: Option<i64> = conn.query_row("SELECT days_per_week FROM programs WHERE active = 1", [], |r| r.get(0)).ok();
    Ok(json!({ "from": m, "to": s_, "sessions": r["sessions"], "strength_sessions": r["strength_sessions"], "duration_s": r["duration_s"],
               "distance_m": r["distance_m"], "volume_kg": vol, "planned": planned }))
}

/// Nome della prossima seduta della sequenza, o null.
pub(crate) fn next_name(conn: &Connection) -> CoreResult<Value> {
    Ok(next_day(conn)?["day"]["name"].clone())
}

/// Riepilogo per Oggi: { next: <training.next>, today: [sedute del giorno], week: <history.week> }
fn summary(conn: &Connection, date: &str) -> CoreResult<Value> {
    Ok(json!({
        "next": next_day(conn)?,
        "today": rows(conn, "SELECT id, name, kind, sport, started_at, duration_s, distance_m FROM workouts WHERE status = 'done' AND substr(started_at,1,10) = ?1 ORDER BY started_at", [date])?,
        "active": rows(conn, "SELECT id, name FROM workouts WHERE status IN ('active','paused') LIMIT 1", [])?.first(),
        "week": week_totals(conn, date)?,
    }))
}

/// Dati di prova inventati, coerenti con il design v6 (giornata del 4-12-2026).
fn seed_demo(conn: &Connection) -> CoreResult<()> {
    conn.execute_batch(r#"
INSERT INTO exercises (id, name, short, muscle, secondary, equipment, unilateral, instructions) VALUES
 (1,'Panca piana','PP','Petto','Tricipiti, Spalle','Bilanciere',0,NULL),
 (2,'Panca inclinata manubri','PI','Petto','Spalle','Manubri',0,NULL),
 (3,'Lento avanti alla macchina','LA','Spalle','Tricipiti','Macchina',0,NULL),
 (4,'Croci ai cavi','CC','Petto',NULL,'Cavi',0,NULL),
 (5,'Estensioni tricipiti ai cavi','ET','Tricipiti',NULL,'Cavi',0,NULL),
 (6,'Chest press','CP','Petto','Tricipiti','Macchina',0,NULL),
 (7,'Pec deck','PD','Petto',NULL,'Macchina',0,NULL),
 (8,'Rematore con manubrio','RM','Schiena','Bicipiti','Manubri',1,NULL),
 (9,'Lat machine','LM','Schiena','Bicipiti','Macchina',0,NULL),
 (10,'Pulley','PU','Schiena','Bicipiti','Cavi',0,NULL),
 (11,'Curl con manubri','CM','Bicipiti',NULL,'Manubri',0,NULL),
 (12,'Squat','SQ','Quadricipiti','Glutei','Bilanciere',0,NULL),
 (13,'Stacco rumeno','SR','Femorali','Glutei','Bilanciere',0,NULL),
 (14,'Pressa','PR','Quadricipiti','Glutei','Macchina',0,NULL),
 (15,'Leg curl','LC','Femorali',NULL,'Macchina',0,NULL),
 (16,'Crunch ai cavi','CR','Addome',NULL,'Cavi',0,NULL),
 (17,'Affondi','AF','Quadricipiti','Glutei','Manubri',1,NULL),
 (18,'Alzate laterali','AL','Spalle',NULL,'Manubri',0,NULL);
INSERT INTO gym_equipment (name, available) VALUES ('Bilanciere',1),('Manubri',1),('Macchina',1),('Cavi',1),('Kettlebell',0);
INSERT INTO programs (id, name, goal, days_per_week, minutes, active, in_library, created_at) VALUES (1,'Spinta · Tirata · Gambe','Massa',4,60,1,1,'2026-11-02T10:00:00');
INSERT INTO program_days (id, program_id, position, name) VALUES (1,1,1,'Spinta A'),(2,1,2,'Tirata A'),(3,1,3,'Gambe A');
INSERT INTO program_exercises (day_id, position, exercise_id, sets, reps_min, reps_max, rir, load_kg, rest_s) VALUES
 (1,1,1,4,8,8,2,62.5,120),(1,2,2,3,8,10,2,24,90),(1,3,3,3,8,10,2,50,90),(1,4,4,3,12,15,2,15,60),(1,5,5,3,10,12,2,35,60),
 (2,1,9,4,8,10,2,55,120),(2,2,8,3,10,10,2,26,90),(2,3,10,3,10,12,2,50,90),(2,4,11,3,10,12,2,12,60),
 (3,1,12,4,6,8,2,80,150),(3,2,13,3,8,10,2,70,120),(3,3,14,3,10,12,2,140,90),(3,4,15,3,10,12,2,40,60),(3,5,16,3,12,15,2,30,60);
INSERT INTO workouts (id, program_day_id, name, kind, started_at, ended_at, status, duration_s, distance_m) VALUES
 (1,1,'Spinta A','strength','2026-11-30T18:30:00','2026-11-30T19:24:00','done',3240,NULL),
 (2,2,'Tirata A','strength','2026-12-01T18:30:00','2026-12-01T19:20:00','done',3000,NULL),
 (3,NULL,'Corsa','run','2026-12-02T07:10:00','2026-12-02T07:36:20','done',1580,5000),
 (4,3,'Gambe A','strength','2026-12-03T18:30:00','2026-12-03T19:28:00','done',3480,NULL);
INSERT INTO body_metrics (date, kind, value, unit) VALUES
 ('2026-11-06','weight',79.2,'kg'),('2026-11-13','weight',78.9,'kg'),('2026-11-20','weight',78.6,'kg'),('2026-11-27','weight',78.3,'kg'),('2026-12-04','weight',78.0,'kg'),
 ('2026-12-04','waist',84,'cm'),('2026-12-04','arm',35,'cm'),('2026-12-04','thigh',57,'cm');
INSERT INTO load_changes (exercise_id, at, from_kg, to_kg, reason) VALUES
 (1,'2026-11-09T19:30:00',NULL,60,'Calibrazione conclusa'),
 (1,'2026-11-13T19:30:00',62.5,60,'Due sedute di fila sotto l''obiettivo'),
 (1,'2026-11-18T19:30:00',60,60,'Obiettivo non ancora raggiunto in tutte le serie'),
 (1,'2026-11-23T19:30:00',60,62.5,'Tutte le serie all''obiettivo con le ripetizioni in riserva previste'),
 (1,'2026-11-30T19:24:00',62.5,62.5,'Obiettivo non ancora raggiunto in tutte le serie');
INSERT INTO timer_presets (name, mode, work_s, rest_s, rounds) VALUES ('Tabata','tabata',20,10,8),('Intervalli 40/20','custom',40,20,8),('EMOM 10','emom',60,0,10);
INSERT INTO stretch_routines (name, items) VALUES ('Dopo la spinta','[{"name":"Collo laterale","seconds":20,"sides":2},{"name":"Spalle incrociate","seconds":30,"sides":2},{"name":"Pettorali al muro","seconds":30,"sides":2},{"name":"Tricipiti sopra la testa","seconds":30,"sides":2},{"name":"Spalle a braccio teso","seconds":30,"sides":2},{"name":"Dorsali in ginocchio","seconds":45,"sides":1}]');
"#)?;
    // Serie delle sedute passate (volumi coerenti con lo storico del design).
    let sets: &[(i64, i64, i64, &[(f64, i64, i64)])] = &[
        (1, 1, 1, &[(62.5, 8, 2), (62.5, 8, 2), (62.5, 8, 1), (62.5, 8, 1)]),
        (1, 2, 2, &[(24.0, 9, 2), (24.0, 9, 2), (24.0, 8, 2)]),
        (1, 3, 3, &[(50.0, 9, 2), (50.0, 9, 2), (50.0, 9, 2)]),
        (1, 4, 4, &[(15.0, 13, 2), (15.0, 13, 2), (15.0, 13, 2)]),
        (1, 5, 5, &[(35.0, 11, 2), (35.0, 11, 2), (35.0, 11, 2)]),
        (2, 1, 9, &[(55.0, 10, 2), (55.0, 10, 2), (55.0, 9, 2), (55.0, 9, 1)]),
        (2, 2, 8, &[(26.0, 10, 2), (26.0, 10, 2), (26.0, 10, 2)]),
        (2, 3, 10, &[(50.0, 12, 2), (50.0, 11, 2), (50.0, 11, 2)]),
        (2, 4, 11, &[(12.0, 12, 2), (12.0, 11, 2), (12.0, 10, 2)]),
        (4, 1, 12, &[(80.0, 8, 2), (80.0, 8, 2), (80.0, 7, 2), (80.0, 7, 1)]),
        (4, 2, 13, &[(70.0, 10, 2), (70.0, 10, 2), (70.0, 9, 2)]),
        (4, 3, 14, &[(140.0, 12, 2), (140.0, 12, 2), (140.0, 11, 2)]),
        (4, 4, 15, &[(40.0, 12, 2), (40.0, 12, 2), (40.0, 11, 2)]),
        (4, 5, 16, &[(30.0, 15, 2), (30.0, 15, 2), (30.0, 14, 2)]),
    ];
    for (w, pos, e, list) in sets {
        let uni = (*e == 8) as i64;
        for (k, (kg, reps, rir)) in list.iter().enumerate() {
            conn.execute("INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, set_type, load_kg, reps, rir, per_side, done) VALUES (?1,?2,?3,?4,'working',?5,?6,?7,?8,1)",
                (w, e, pos, k as i64 + 1, kg, reps, rir, uni))?;
        }
    }
    Ok(())
}

/// Riordina le serie dell'esercizio di `id` (riscaldamento in testa) riusando gli stessi `set_index`.
/// Con `onto` la serie `id` prende il posto di quella.
fn renumber_sets(conn: &Connection, id: i64, onto: Option<i64>) -> CoreResult<()> {
    let list = rows(conn, "SELECT s.id, s.set_index, s.set_type FROM workout_sets s, workout_sets x
        WHERE x.id = ?1 AND s.workout_id = x.workout_id AND s.exercise_id = x.exercise_id ORDER BY s.set_index, s.id", [id])?;
    let slots: Vec<i64> = list.iter().filter_map(|r| r["set_index"].as_i64()).collect();
    let mut order: Vec<(bool, i64)> = list.iter().filter_map(|r| Some((r["set_type"] != "warmup", r["id"].as_i64()?))).collect();
    if let Some(onto) = onto {
        let at = |x: i64| order.iter().position(|&(_, y)| y == x);
        if let (Some(from), Some(to)) = (at(id), at(onto)) {
            let moved = order.remove(from);
            order.insert(to, moved);
        }
    }
    order.sort_by_key(|&(work, _)| work);
    for ((_, set), slot) in order.into_iter().zip(slots) {
        conn.execute("UPDATE workout_sets SET set_index = ?1 WHERE id = ?2 AND set_index != ?1", (slot, set))?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    /// Gli indici di serie e diario esistono e le letture per seduta, esercizio, alimento e giorno li usano.
    #[test]
    fn history_indexes_are_used() {
        let c = crate::store::open(":memory:").unwrap();
        for (idx, sql) in [
            ("workout_sets_workout", "SELECT COUNT(*) FROM workout_sets WHERE workout_id = 1"),
            ("workout_sets_exercise", "SELECT MAX(set_index) FROM workout_sets WHERE exercise_id = 1"),
            ("diary_food", "SELECT COUNT(*) FROM diary WHERE food_id = 1"),
            ("diary_date", "SELECT COUNT(*) FROM diary WHERE date = '2026-12-04'"),
        ] {
            let exists: bool = c.query_row("SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type = 'index' AND name = ?1)", [idx], |r| r.get(0)).unwrap();
            assert!(exists, "manca l'indice {idx}");
            let mut st = c.prepare(&format!("EXPLAIN QUERY PLAN {sql}")).unwrap();
            let plan: Vec<String> = st.query_map([], |r| r.get::<_, String>(3)).unwrap().map(Result::unwrap).collect();
            assert!(plan.iter().any(|p| p.contains(idx)), "{sql}: piano senza {idx}: {plan:?}");
        }
    }

    #[test]
    fn base_catalog_is_well_formed_and_covers_every_muscle() {
        use std::collections::{BTreeMap, HashSet};
        let (mut names, mut codes, mut shorts) = (HashSet::new(), HashSet::new(), HashSet::new());
        let mut per_gear: BTreeMap<&str, usize> = BTreeMap::new();
        let mut spread: BTreeMap<&str, HashSet<&str>> = BTreeMap::new();
        for r in super::catalog_rows() {
            assert_eq!(r.len(), 10, "{r:?}");
            assert!(codes.insert(r[0]), "codice doppio {}", r[0]);
            shorts.insert(r[2]);
            assert!(r[2].len() == 2, "sigla lunga o corta {}", r[2]);
            assert!(names.insert(crate::program::norm(r[1])), "nome doppio {}", r[1]);
            assert!(["Petto", "Schiena", "Spalle", "Bicipiti", "Tricipiti", "Quadricipiti", "Femorali", "Glutei", "Polpacci", "Addome", "Altro"].contains(&r[3]), "{r:?}");
            assert!(r[5] == "Corpo libero" || super::GEAR.contains(&r[5]), "{r:?}");
            assert!(["strength", "cardio", "mobility"].contains(&r[6]) && ["0", "1"].contains(&r[7]) && !r[8].is_empty(), "{r:?}");
            *per_gear.entry(r[5]).or_default() += 1;
            if r[6] == "strength" {
                spread.entry(r[3]).or_default().insert(r[5]);
            }
        }
        println!("{} esercizi: {per_gear:?}", names.len());
        for (muscle, gear) in spread.iter().filter(|(m, _)| **m != "Altro") {
            assert!(gear.len() >= 3, "{muscle}: {gear:?}");
        }
    }

    #[test]
    fn every_catalog_exercise_has_a_full_guide() {
        for r in super::catalog_rows() {
            assert!(r[8].starts_with("Partenza:") && r[8].contains("Errori comuni:") && r[8].contains("Indicazione chiave:"), "{}", r[0]);
        }
    }

    #[test]
    fn catalog_lookup_by_code_uses_the_index() {
        let c = store::open(":memory:").unwrap();
        let plan: String = c.query_row(
            "EXPLAIN QUERY PLAN UPDATE exercises SET instructions = 'x' WHERE code = 'bench_press' AND instructions = 'y'", [], |r| r.get(3)).unwrap();
        assert!(plan.contains("exercises_code"), "{plan}");
        // Misura (visibile con --nocapture): prima dell'indice circa 100 ms in release.
        let t = std::time::Instant::now();
        for _ in 0..5 { super::ensure_catalog(&c).unwrap(); }
        eprintln!("ensure_catalog medio: {:?}", t.elapsed() / 5);
    }

    #[test]
    fn old_catalog_instructions_are_updated_but_edited_ones_are_kept() {
        let c = store::open(":memory:").unwrap();
        let first = super::CATALOG_PREV.lines().find(|l| l.starts_with("bench_press|")).expect("testo vecchio di bench_press");
        let old = first.split_once('|').unwrap().1;
        let new: String = c.query_row("SELECT instructions FROM exercises WHERE code = 'bench_press'", [], |r| r.get(0)).unwrap();
        assert!(new.starts_with("Partenza:") && new != old);
        // Archivio con il testo vecchio del catalogo: si aggiorna.
        c.execute("UPDATE exercises SET instructions = ?1 WHERE code = 'bench_press'", [old]).unwrap();
        // Archivio con un testo scritto dalla persona: resta com'è.
        c.execute("UPDATE exercises SET instructions = 'Il mio testo' WHERE code = 'deadlift'", []).unwrap();
        super::ensure_catalog(&c).unwrap();
        let get = |code: &str| -> Option<String> { c.query_row("SELECT instructions FROM exercises WHERE code = ?1", [code], |r| r.get(0)).unwrap() };
        assert_eq!(get("bench_press").unwrap(), new);
        assert_eq!(get("deadlift").unwrap(), "Il mio testo");
    }

    #[test]
    fn base_catalog_is_loaded_once_and_survives_wipes() {
        let c = store::open(":memory:").unwrap();
        let count = |c: &crate::Connection| -> i64 { c.query_row("SELECT COUNT(*) FROM exercises", [], |r| r.get(0)).unwrap() };
        let total = super::catalog_rows().count() as i64;
        assert_eq!(count(&c), total);
        super::ensure_catalog(&c).unwrap();
        assert_eq!(count(&c), total);
        // Rinominato: non ritorna col vecchio nome.
        c.execute("UPDATE exercises SET name = 'La mia panca' WHERE code = 'bench_press'", []).unwrap();
        super::ensure_catalog(&c).unwrap();
        assert_eq!(count(&c), total);
        // Archivio di prima del catalogo, con un personale omonimo e una palestra già scelta.
        dispatch(&c, "system.import_all", &json!({ "format": "wellcraft", "tables": {
            "exercises": [{ "id": 3, "name": "Squat", "short": "SQ", "muscle": "Glutei", "equipment": "Manubri", "custom": 1 }],
            "gym_equipment": [{ "name": "Cavi", "available": 0 }] } })).unwrap();
        assert_eq!(count(&c), total);
        let mine = dispatch(&c, "training.exercises.get", &json!({ "id": 3 })).unwrap();
        assert_eq!((&mine["muscle"], &mine["code"], &mine["instructions"]), (&json!("Glutei"), &json!(null), &json!(null)));
        let cables: i64 = c.query_row("SELECT available FROM gym_equipment WHERE name = 'Cavi'", [], |r| r.get(0)).unwrap();
        assert_eq!(cables, 0);
        dispatch(&c, "system.reset_all", &json!({})).unwrap();
        assert_eq!(count(&c), total);
        // Dati di prova: gli id restano quelli, senza doppioni.
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        assert_eq!(count(&c), total);
        let demo = dispatch(&c, "training.exercises.get", &json!({ "id": 12 })).unwrap();
        assert_eq!((&demo["name"], &demo["code"]), (&json!("Squat"), &json!("back_squat")));
    }

    #[test]
    fn existing_archive_on_disk_gets_the_catalog_once() {
        let path = std::env::temp_dir().join(format!("wellcraft-catalog-test-{}.sqlite", std::process::id()));
        let path = path.to_str().unwrap();
        let wipe = || ["", "-wal", "-shm"].iter().for_each(|x| { let _ = std::fs::remove_file(format!("{path}{x}")); });
        wipe();
        // Archivio che ha già esercizi: uno di prima senza codice, uno personale.
        {
            let c = store::open(path).unwrap();
            c.execute("DELETE FROM exercises", []).unwrap();
            c.execute("INSERT INTO exercises (id, name, short, muscle, equipment, custom) VALUES (1,'Panca piana','PP','Petto','Bilanciere',0), (2,'Il mio curl','MC','Bicipiti','Manubri',1)", []).unwrap();
        }
        for _ in 0..2 {
            let c = store::open(path).unwrap();
            let one = |sql: &str| -> i64 { c.query_row(sql, [], |r| r.get(0)).unwrap() };
            assert_eq!(one("SELECT COUNT(*) FROM exercises"), super::catalog_rows().count() as i64 + 1);
            assert_eq!(one("SELECT COUNT(*) FROM (SELECT lower(name) FROM exercises GROUP BY lower(name) HAVING COUNT(*) > 1)"), 0);
            assert_eq!(one("SELECT COUNT(*) FROM (SELECT code FROM exercises WHERE code IS NOT NULL GROUP BY code HAVING COUNT(*) > 1)"), 0);
            assert_eq!(one("SELECT id FROM exercises WHERE code = 'bench_press'"), 1);
            assert_eq!(one("SELECT COUNT(*) FROM exercises WHERE id = 2 AND code IS NULL AND custom = 1"), 1);
        }
        wipe();
    }

    #[test]
    fn body_measures_reject_future_and_broken_dates() {
        let c = store::open(":memory:").unwrap();
        let save = |date: &str| dispatch(&c, "training.body.save", &json!({ "date": date, "kind": "weight", "value": 70.0, "unit": "kg" }));
        assert!(save("2999-01-01").is_err());
        assert!(save("domani").is_err());
        assert!(save(&chrono::Local::now().format("%Y-%m-%d").to_string()).is_ok());
    }

    #[test]
    fn guided_program_works_on_a_new_archive() {
        let c = store::open(":memory:").unwrap();
        for sessions in 1..=7 {
            let p = dispatch(&c, "training.programs.generate", &json!({ "sessions": sessions, "minutes": 90 })).unwrap();
            assert!(p["warnings"].as_array().unwrap().iter().all(|w| !w.as_str().unwrap().contains("Nessun esercizio")), "{sessions} sedute: {p}");
        }
    }

    use crate::{dispatch, store};
    use serde_json::json;

    fn demo() -> rusqlite::Connection {
        let c = store::open(":memory:").unwrap();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        c
    }

    #[test]
    fn next_in_sequence_after_gambe_is_spinta() {
        let c = demo();
        let n = dispatch(&c, "training.next", &json!({})).unwrap();
        assert_eq!(n["day"]["name"], "Spinta A");
        assert_eq!(n["order"], json!(["Spinta A", "Tirata A", "Gambe A"]));
        assert_eq!(n["day"]["total_sets"], 16);
        assert_eq!(n["last_set"]["load_kg"], 62.5);
    }

    /// Fa una seduta (id del giorno) e restituisce il nome della prossima.
    fn train(c: &rusqlite::Connection, day: i64, at: &str) -> String {
        let w = dispatch(c, "training.workout.start", &json!({ "program_day_id": day, "started_at": at })).unwrap();
        dispatch(c, "training.workout.finish", &json!({ "id": w["id"] })).unwrap();
        next_name(c)
    }

    fn next_name(c: &rusqlite::Connection) -> String {
        dispatch(c, "training.next", &json!({})).unwrap()["day"]["name"].as_str().unwrap().to_string()
    }

    #[test]
    fn a_session_out_of_order_loses_nothing() {
        let c = demo(); // Spinta A (1), Tirata A (2), Gambe A (3): giro concluso, tocca a Spinta.
        let at = |h: i64| format!("2026-12-04T{h:02}:00:00");
        let week = || dispatch(&c, "training.history.week", &json!({ "date": "2026-12-04" })).unwrap()["strength_sessions"].clone();
        let cycle = || crate::program::current_week(&c, 1).unwrap();
        assert_eq!((week(), cycle()), (json!(3), 2));
        // «Gambe» al posto di «Spinta»: poi tocca a quelle saltate, nell'ordine del programma, e Gambe non si ripete.
        assert_eq!(train(&c, 3, &at(8)), "Spinta A");
        let n = dispatch(&c, "training.next", &json!({})).unwrap();
        assert_eq!((&n["order"], &n["done_ids"]), (&json!(["Spinta A", "Tirata A", "Gambe A"]), &json!([3])));
        assert_eq!(train(&c, 1, &at(9)), "Tirata A");
        // Rifare «Spinta» non toglie «Tirata», non chiude il giro e vale una seduta sola nella settimana.
        assert_eq!(train(&c, 1, &at(10)), "Tirata A");
        assert_eq!((week(), cycle()), (json!(6), 2));
        assert_eq!(train(&c, 2, &at(11)), "Spinta A");
        assert_eq!((week(), cycle()), (json!(7), 3));
        assert_eq!(dispatch(&c, "training.next", &json!({})).unwrap()["done_ids"], json!([]));
    }

    #[test]
    fn a_chosen_session_comes_next_only_once() {
        let c = demo(); // Giro concluso, tocca a Spinta A (1).
        let next = || dispatch(&c, "training.next", &json!({})).unwrap();
        let choose = |d: serde_json::Value| dispatch(&c, "training.next.choose", &json!({ "program_day_id": d }));
        assert_eq!((&next()["chosen"], &next()["turn"]["name"]), (&json!(false), &json!("Spinta A")));
        let n = choose(json!(3)).unwrap();
        assert_eq!((&n["day"]["name"], &n["chosen"], &n["turn"]["name"], &n["done_ids"]), (&json!("Gambe A"), &json!(true), &json!("Spinta A"), &json!([])));
        assert_eq!(n["order"], json!(["Gambe A", "Spinta A", "Tirata A"]));
        // Una seduta scartata non consuma la scelta; una registrata per un giorno passato nemmeno.
        let w = dispatch(&c, "training.workout.start", &json!({ "program_day_id": 3 })).unwrap();
        dispatch(&c, "training.workout.discard", &json!({ "id": w["id"] })).unwrap();
        assert_eq!(train(&c, 2, "2026-12-04T08:00:00"), "Gambe A");
        // Fatta la seduta, riprende il giro: quella saltata è la prossima e Gambe risulta fatta.
        let w = dispatch(&c, "training.workout.start", &json!({ "program_day_id": 3 })).unwrap();
        dispatch(&c, "training.workout.finish", &json!({ "id": w["id"] })).unwrap();
        let n = next();
        assert_eq!((&n["day"]["name"], &n["chosen"], &n["done_ids"]), (&json!("Spinta A"), &json!(false), &json!([2, 3])));
        // Eliminata quella seduta, la scelta torna com'era: non si è persa.
        dispatch(&c, "training.workout.delete", &json!({ "id": w["id"] })).unwrap();
        assert_eq!(next_name(&c), "Gambe A");
        // Si annulla, e scegliere quella del giro non cambia nulla.
        assert_eq!(choose(json!(null)).unwrap()["day"]["name"], "Spinta A");
        assert_eq!(choose(json!(1)).unwrap()["chosen"], json!(false));
        assert!(choose(json!(999)).is_err());
    }

    #[test]
    fn a_choice_that_no_longer_exists_is_ignored() {
        let c = demo();
        dispatch(&c, "training.next.choose", &json!({ "program_day_id": 3 })).unwrap();
        // Il giorno scelto esce dalla scheda: si torna al giro.
        let mut p = dispatch(&c, "training.programs.get", &json!({ "id": 1 })).unwrap();
        p["days"].as_array_mut().unwrap().pop();
        dispatch(&c, "training.programs.save", &p).unwrap();
        assert_eq!(next_name(&c), "Spinta A");
        // Un valore scritto da una versione più nuova, o rovinato, non rompe niente.
        for v in ["\"boh\"", "{\"day\":7}", "rotto"] {
            c.execute("UPDATE training_state SET value = ?1 WHERE key = 'next'", [v]).unwrap();
            assert_eq!(next_name(&c), "Spinta A");
        }
        // Un'altra scheda attiva: la scelta della prima non vale. Nemmeno un riposo si può scegliere.
        let copy = dispatch(&c, "training.programs.duplicate", &json!({ "id": 1 })).unwrap();
        dispatch(&c, "training.next.choose", &json!({ "program_day_id": 2 })).unwrap();
        dispatch(&c, "training.programs.activate", &json!({ "id": copy["id"] })).unwrap();
        assert_eq!(dispatch(&c, "training.next", &json!({})).unwrap()["chosen"], json!(false));
    }

    #[test]
    fn a_discarded_session_does_not_move_the_sequence() {
        let c = demo();
        let w = dispatch(&c, "training.workout.start", &json!({ "program_day_id": 3 })).unwrap();
        assert_eq!(next_name(&c), "Spinta A", "una seduta in corso non conta ancora");
        dispatch(&c, "training.workout.discard", &json!({ "id": w["id"] })).unwrap();
        assert_eq!(next_name(&c), "Spinta A");
        assert_eq!(dispatch(&c, "training.next", &json!({})).unwrap()["done_ids"], json!([]));
    }

    #[test]
    fn rests_stay_in_place_around_a_session_out_of_order() {
        let c = demo();
        let mut p = dispatch(&c, "training.programs.get", &json!({ "id": 1 })).unwrap();
        // Spinta, riposo, Tirata, Gambe, riposo.
        p["days"].as_array_mut().unwrap().insert(1, json!({ "name": "Riposo 1", "kind": "rest", "exercises": [] }));
        p["days"].as_array_mut().unwrap().push(json!({ "name": "Riposo 2", "kind": "rest", "exercises": [] }));
        dispatch(&c, "training.programs.save", &p).unwrap();
        let state = || { let n = dispatch(&c, "training.next", &json!({})).unwrap(); (n["rest_first"]["name"].as_str().map(String::from), n["day"]["name"].as_str().unwrap().to_string()) };
        let s = |r: Option<&str>, d: &str| (r.map(String::from), d.to_string());
        assert_eq!(state(), s(Some("Riposo 2"), "Spinta A"));
        train(&c, 1, "2026-12-04T08:00:00");
        assert_eq!(state(), s(Some("Riposo 1"), "Tirata A"));
        train(&c, 3, "2026-12-04T09:00:00");
        assert_eq!(state(), s(Some("Riposo 1"), "Tirata A"), "Gambe fuori ordine: riposo e Tirata restano");
        train(&c, 2, "2026-12-04T10:00:00");
        assert_eq!(state(), s(Some("Riposo 2"), "Spinta A"));
        let n = dispatch(&c, "training.next", &json!({})).unwrap();
        dispatch(&c, "training.rest.done", &json!({ "program_day_id": n["rest_first"]["id"] })).unwrap();
        assert_eq!(state(), s(None, "Spinta A"));
    }

    #[test]
    fn a_rest_marked_just_after_the_round_sticks() {
        let c = demo();
        let mut p = dispatch(&c, "training.programs.get", &json!({ "id": 1 })).unwrap();
        p["days"].as_array_mut().unwrap().insert(0, json!({ "name": "Riposo", "kind": "rest", "exercises": [] }));
        dispatch(&c, "training.programs.save", &p).unwrap();
        // Un giro intero e poi il riposo in testa, tutto con l'orologio vero.
        for day in [1, 2, 3] {
            let w = dispatch(&c, "training.workout.start", &json!({ "program_day_id": day })).unwrap();
            dispatch(&c, "training.workout.finish", &json!({ "id": w["id"] })).unwrap();
        }
        std::thread::sleep(std::time::Duration::from_millis(1100));
        let n = dispatch(&c, "training.next", &json!({})).unwrap();
        assert_eq!(n["rest_first"]["name"], "Riposo");
        dispatch(&c, "training.rest.done", &json!({ "program_day_id": n["rest_first"]["id"] })).unwrap();
        let n = dispatch(&c, "training.next", &json!({})).unwrap();
        assert_eq!((&n["rest_first"], &n["day"]["name"]), (&json!(null), &json!("Spinta A")));
    }

    #[test]
    fn adding_a_day_does_not_restart_the_cycle() {
        let c = demo();
        let mut p = dispatch(&c, "training.programs.get", &json!({ "id": 1 })).unwrap();
        p["rep_scheme"] = json!("linear");
        p["deload"] = json!(true);
        dispatch(&c, "training.programs.save", &p).unwrap();
        let week = || crate::program::current_week(&c, 1).unwrap();
        assert_eq!(week(), 2);
        for day in [1, 2, 3] { train(&c, day, &format!("2026-12-05T0{day}:00:00")); }
        assert_eq!(week(), 3);
        let mut p = dispatch(&c, "training.programs.get", &json!({ "id": 1 })).unwrap();
        let mut extra = p["days"][0].clone();
        extra["id"] = json!(null);
        extra["name"] = json!("Spinta B");
        p["days"].as_array_mut().unwrap().push(extra);
        dispatch(&c, "training.programs.save", &p).unwrap();
        assert_eq!(week(), 2, "il giro si riapre per la seduta nuova, il ciclo non riparte da 1");
        let before = week();
        let new = dispatch(&c, "training.next", &json!({})).unwrap();
        assert_eq!(new["day"]["name"], "Spinta B");
        train(&c, new["day"]["id"].as_i64().unwrap(), "2026-12-06T08:00:00");
        assert_eq!(week(), before % 4 + 1);
    }

    #[test]
    fn reordering_moves_only_the_sequence() {
        let c = demo();
        let mut p = dispatch(&c, "training.programs.get", &json!({ "id": 1 })).unwrap();
        p["rep_scheme"] = json!("linear");
        p["deload"] = json!(true);
        dispatch(&c, "training.programs.save", &p).unwrap();
        train(&c, 1, "2026-12-04T08:00:00"); // fatta Spinta, tocca a Tirata
        let open = dispatch(&c, "training.workout.start", &json!({ "program_day_id": 2 })).unwrap();
        let dump = |t: &str| crate::store::rows(&c, &format!("SELECT * FROM {t} ORDER BY id"), []).unwrap();
        let before: Vec<_> = ["workouts", "workout_sets", "program_exercises", "programs"].map(dump).into();
        let cycle = crate::program::current_week(&c, 1).unwrap();

        // «Spinta» scambiata con «Tirata»: Spinta è già fatta in questo giro, quindi tocca ancora a Tirata e poi a Gambe.
        dispatch(&c, "training.programs.reorder", &json!({ "id": 1, "day_ids": [2, 1, 3] })).unwrap();
        let n = dispatch(&c, "training.next", &json!({})).unwrap();
        assert_eq!(n["order"], json!(["Tirata A", "Gambe A", "Spinta A"]));
        // Gambe in testa: diventa la prossima, Tirata non si perde.
        dispatch(&c, "training.programs.reorder", &json!({ "id": 1, "day_ids": [3, 2, 1] })).unwrap();
        assert_eq!(dispatch(&c, "training.next", &json!({})).unwrap()["order"], json!(["Gambe A", "Tirata A", "Spinta A"]));
        // Storico, seduta in corso, esercizi e settimana del ciclo restano identici.
        let after: Vec<_> = ["workouts", "workout_sets", "program_exercises", "programs"].map(dump).into();
        assert_eq!(before, after);
        assert_eq!(crate::program::current_week(&c, 1).unwrap(), cycle);
        assert_eq!(dispatch(&c, "training.workout.active", &json!({})).unwrap()["id"], open["id"]);
        dispatch(&c, "training.workout.finish", &json!({ "id": open["id"] })).unwrap();
        assert_eq!(next_name(&c), "Gambe A");

        // Elenchi incompleti, doppi o di un altro programma non scrivono nulla.
        for bad in [json!([1, 2]), json!([1, 1, 2]), json!([1, 2, 3, 4]), json!([1, 2, 99])] {
            let e = dispatch(&c, "training.programs.reorder", &json!({ "id": 1, "day_ids": bad })).unwrap_err();
            assert_eq!(e.code, "stale");
        }
        assert!(dispatch(&c, "training.programs.reorder", &json!({ "id": 1 })).is_err());
        // L'ordine regge il salvataggio su file e il ripristino.
        let all = store::export_all(&c).unwrap();
        store::import_all(&c, &all).unwrap();
        assert_eq!(next_name(&c), "Gambe A");
        // L'anteprima di un programma riscritto (MCP) dice che l'ordine cambia.
        let mut p = dispatch(&c, "training.programs.get", &json!({ "id": 1 })).unwrap();
        p["days"].as_array_mut().unwrap().reverse();
        let r = dispatch(&c, "training.programs.apply", &json!({ "program": p, "strict": false })).unwrap();
        assert!(r["changes"].as_array().unwrap().contains(&json!("Cambia l’ordine: Spinta A, Tirata A, Gambe A.")), "{r}");
    }

    #[test]
    fn full_session_flow_updates_history_and_progression() {
        let c = demo();
        let n = dispatch(&c, "training.next", &json!({})).unwrap();
        let w = dispatch(&c, "training.workout.start", &json!({ "program_day_id": n["day"]["id"] })).unwrap();
        assert_eq!(w["sets_total"], 16);
        let id = w["id"].as_i64().unwrap();
        // Tutte le serie della panca all'obiettivo con RIR 2.
        for s in w["exercises"][0]["sets"].as_array().unwrap() {
            dispatch(&c, "training.set.update", &json!({ "id": s["id"], "reps": 8, "rir": 2, "done": true })).unwrap();
        }
        let live = dispatch(&c, "training.workout.get", &json!({ "id": id })).unwrap();
        assert_eq!(live["sets_done"], 4);
        assert_eq!(live["volume_kg"], 2000.0);
        let end = dispatch(&c, "training.workout.finish", &json!({ "id": id })).unwrap();
        assert_eq!(end["load_changes"][0]["to_kg"], 65.0);
        let next = dispatch(&c, "training.next", &json!({})).unwrap();
        assert_eq!(next["day"]["name"], "Tirata A");
    }

    #[test]
    fn partial_session_keeps_the_load() {
        let c = demo();
        let n = dispatch(&c, "training.next", &json!({})).unwrap();
        let w = dispatch(&c, "training.workout.start", &json!({ "program_day_id": n["day"]["id"] })).unwrap();
        let id = w["id"].as_i64().unwrap();
        // Una sola serie su 4, all'obiettivo: il carico non deve salire.
        let s = &w["exercises"][0]["sets"][0];
        dispatch(&c, "training.set.update", &json!({ "id": s["id"], "reps": 8, "rir": 2, "done": true })).unwrap();
        let end = dispatch(&c, "training.workout.finish", &json!({ "id": id })).unwrap();
        assert_eq!(end["load_changes"][0]["to_kg"], 62.5);
        assert_eq!(end["load_changes"][0]["reason"], "Non tutte le serie previste sono state fatte");
    }

    #[test]
    fn unrecorded_rir_is_not_a_missed_target() {
        let c = demo();
        let n = dispatch(&c, "training.next", &json!({})).unwrap();
        // Prima seduta: una serie sotto l'obiettivo (6 ripetizioni, nessuna riserva).
        let w = dispatch(&c, "training.workout.start", &json!({ "program_day_id": n["day"]["id"] })).unwrap();
        let s = &w["exercises"][0]["sets"][0];
        dispatch(&c, "training.set.update", &json!({ "id": s["id"], "reps": 6, "rir": 0, "done": true })).unwrap();
        dispatch(&c, "training.workout.finish", &json!({ "id": w["id"] })).unwrap();
        // Seconda seduta: ripetizioni all'obiettivo, RIR non registrato (per esempio da Desk o da MCP).
        let w = dispatch(&c, "training.workout.start", &json!({ "program_day_id": n["day"]["id"] })).unwrap();
        let s = &w["exercises"][0]["sets"][0];
        dispatch(&c, "training.set.update", &json!({ "id": s["id"], "done": true })).unwrap();
        let end = dispatch(&c, "training.workout.finish", &json!({ "id": w["id"] })).unwrap();
        let ch = &end["load_changes"][0];
        assert_eq!(ch["to_kg"], ch["from_kg"], "un RIR non registrato non è una seduta sotto l'obiettivo: {ch}");
    }

    #[test]
    fn week_totals_match_design() {
        let c = demo();
        let w = dispatch(&c, "training.history.week", &json!({ "date": "2026-12-04" })).unwrap();
        assert_eq!(w["sessions"], 4);
        assert_eq!(w["strength_sessions"], 3);
    }

    #[test]
    fn exercise_crud_and_filters() {
        let c = demo();
        let id = dispatch(&c, "training.exercises.save", &json!({ "name": "Spinta zeta", "muscle": "Spalle", "equipment": "Bilanciere" })).unwrap()["id"].as_i64().unwrap();
        let list = dispatch(&c, "training.exercises.list", &json!({ "q": "zeta" })).unwrap();
        assert_eq!(list.as_array().unwrap().len(), 1);
        dispatch(&c, "training.exercises.delete", &json!({ "id": id })).unwrap();
        let petto = dispatch(&c, "training.exercises.list", &json!({ "muscle": "Petto" })).unwrap();
        assert!(petto.as_array().unwrap().iter().all(|e| e["muscle"] == "Petto"));
    }

    /// Codici dei 109 esercizi base: non cambiano mai (gli archivi esistenti li riconoscono da qui).
    const BASE_CODES_DIGEST: &str = include_str!("exercises_it.txt");

    #[test]
    fn extended_catalog_keeps_base_codes_and_is_big_enough() {
        let c = store::open(":memory:").unwrap();
        let base: Vec<&str> = BASE_CODES_DIGEST.lines().filter(|l| !l.is_empty() && !l.starts_with('#')).map(|l| l.split('|').next().unwrap()).collect();
        assert_eq!(base.len(), 109, "i codici base sono 109");
        for code in &base {
            let n: i64 = c.query_row("SELECT COUNT(*) FROM exercises WHERE code = ?1 AND custom = 0", [code], |r| r.get(0)).unwrap();
            assert_eq!(n, 1, "codice base {code}");
        }
        // L'ordine dei primi 109 non cambia: gli id dei base restano quelli di prima.
        let first: Vec<String> = c.prepare("SELECT code FROM exercises ORDER BY id LIMIT 109").unwrap().query_map([], |r| r.get(0)).unwrap().map(|r| r.unwrap()).collect();
        assert_eq!(first, base);
        let total: i64 = c.query_row("SELECT COUNT(*) FROM exercises", [], |r| r.get(0)).unwrap();
        assert!(total >= 800, "il catalogo ha {total} esercizi");
        // Nessun nome o codice doppio.
        let dup: i64 = c.query_row("SELECT COUNT(*) FROM (SELECT lower(name) FROM exercises GROUP BY lower(name) HAVING COUNT(*) > 1)", [], |r| r.get(0)).unwrap();
        assert_eq!(dup, 0);
    }

    #[test]
    fn search_finds_names_synonyms_and_acronyms() {
        let c = store::open(":memory:").unwrap();
        let find = |q: &str| -> Vec<String> {
            dispatch(&c, "training.exercises.list", &json!({ "q": q })).unwrap().as_array().unwrap().iter().map(|e| e["name"].as_str().unwrap().to_string()).collect()
        };
        for (q, expected) in [
            ("lat machine", "Lat machine"), ("hip thrust", "Hip thrust con bilanciere"), ("kettlebell swing", "Swing con kettlebell"),
            ("muscle up", "Muscle up"), ("stacco rumeno", "Stacco rumeno"), ("RDL", "Stacco rumeno"), ("romanian deadlift", "Stacco rumeno"),
            ("Lat Pulldown", "Lat machine"), ("TRX", "Rematore alle cinghie"), ("leg press 45", "Leg press 45°"), ("pullups", "Trazioni alla sbarra"),
            ("thruster", "Thruster con bilanciere"), ("picione", ""),
        ] {
            let found = find(q);
            if expected.is_empty() {
                continue;
            }
            assert!(found.iter().any(|n| n == expected), "{q}: {found:?}");
        }
        // Il nome esatto viene prima dei sinonimi.
        assert_eq!(find("lat machine")[0], "Lat machine");
        assert_eq!(find("stacco rumeno")[0], "Stacco rumeno");
        // Senza accenti e in qualsiasi ordine di parole.
        assert!(find("rumeno stacco").iter().any(|n| n == "Stacco rumeno"));
        assert!(find("squat bulgaro").iter().any(|n| n == "Squat bulgaro"));
    }

    /// Con l'app in inglese si cerca il nome che si legge sullo schermo: ogni esercizio del catalogo ne ha uno e si trova con quello.
    #[test]
    fn exercises_are_found_by_their_english_name() {
        let names = super::english_names();
        assert!(super::catalog_rows().all(|r| names.get(r[0]).is_some_and(|n| !n.is_empty())));
        let c = store::open(":memory:").unwrap();
        for cmd in ["training.exercises.list", "training.exercises.browse"] {
            for (q, expected) in [
                ("bench press", "Panca piana"), ("push-ups", "Piegamenti sulle braccia"), ("back extension (roman chair)", "Estensioni lombari alla panca romana"),
                ("dumbbell triceps kickback", "Kickback con manubrio"), ("Lat pulldown", "Lat machine"),
            ] {
                let r = dispatch(&c, cmd, &json!({ "q": q })).unwrap();
                assert_eq!(r[0]["name"], expected, "{cmd} {q}");
            }
        }
    }

    #[test]
    fn plates_command() {
        let c = demo();
        let p = dispatch(&c, "training.plates", &json!({ "total": 62.5 })).unwrap();
        assert_eq!(p["per_side"], json!([20.0, 1.25]));
    }

    #[test]
    fn sets_move_inside_their_group_and_warmups_stay_first() {
        let c = crate::store::open(":memory:").unwrap();
        let w = dispatch(&c, "training.workout.start", &json!({})).unwrap();
        let wid = w["id"].as_i64().unwrap();
        let ex: i64 = c.query_row("SELECT id FROM exercises LIMIT 1", [], |r| r.get(0)).unwrap();
        for _ in 0..3 { dispatch(&c, "training.set.add", &json!({ "workout_id": wid, "exercise_id": ex })).unwrap(); }
        let ids = |c: &rusqlite::Connection| -> Vec<i64> {
            crate::store::rows(c, "SELECT id FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2 ORDER BY set_index", (wid, ex)).unwrap().iter().map(|r| r["id"].as_i64().unwrap()).collect()
        };
        let a = ids(&c);
        dispatch(&c, "training.set.move", &json!({ "id": a[2], "onto": a[0] })).unwrap();
        assert_eq!(ids(&c), vec![a[2], a[0], a[1]]);
        dispatch(&c, "training.set.update", &json!({ "id": a[1], "set_type": "warmup" })).unwrap();
        assert_eq!(ids(&c), vec![a[1], a[2], a[0]]);
        assert!(dispatch(&c, "training.set.move", &json!({ "id": a[0], "onto": a[1] })).is_err());
    }

    /// Una data che non è una data si rifiuta; se è già nell'archivio (importata o arrivata da un altro dispositivo) la seduta si chiude lo stesso.
    #[test]
    fn a_wrong_start_date_is_refused_and_never_blocks_a_workout() {
        let c = store::open(":memory:").unwrap();
        for bad in ["oggi", "", "ééééééé", "2026-13-01T10:00:00"] {
            assert_eq!(dispatch(&c, "training.workout.start", &json!({ "name": "Prova", "started_at": bad })).unwrap_err().code, "invalid_argument", "{bad}");
            assert_eq!(dispatch(&c, "training.activity.save", &json!({ "name": "Prova", "kind": "run", "started_at": bad, "duration_s": 60 })).unwrap_err().code, "invalid_argument", "{bad}");
            c.execute("INSERT INTO workouts (name, kind, started_at, status) VALUES ('Prova', 'strength', ?1, 'active')", [bad]).unwrap();
            let id = c.last_insert_rowid();
            dispatch(&c, "training.workout.finish", &json!({ "id": id })).unwrap();
            dispatch(&c, "training.export.history", &json!({ "id": id, "format": "csv" })).unwrap();
        }
    }
}
