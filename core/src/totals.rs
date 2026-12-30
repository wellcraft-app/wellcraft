//! Totali importati: il totale di un giorno senza i suoi pasti e lo storico di allenamento senza le singole serie.
//!
//! - `nutrition.totals.*` → `day_totals`. Se nel giorno c'è anche un solo pasto mangiato valgono i pasti: il totale si vede e non si somma.
//!   Con più fonti nello stesso giorno conta quella aggiunta per ultima. Un valore che manca resta assente, mai zero.
//! - `training.totals.*` → `exercise_totals`. Nessuna serie inventata e nessun massimale stimato: solo ciò che la fonte dichiara.
//!   Il nome originale resta sempre; il legame con un esercizio della libreria lo conferma la persona.
//!   Una seduta vera di forza nello stesso giorno: il totale si vede (`counts` = false) e non entra nelle somme.
//! - La chiave è fonte + giorno (+ esercizio): importare di nuovo aggiorna, su questo dispositivo e sugli altri.

use crate::nutrition::touched;
use crate::records::{invalid, now, real_date};
use crate::store::{opt_i, opt_s, row, rows, s};
use crate::{CoreError, CoreResult};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::BTreeMap;

const MINE: &str = "manual";

fn day(a: &Value) -> CoreResult<&str> {
    let d = s(a, "date")?;
    if !real_date(d) {
        return Err(invalid("La data non è valida."));
    }
    if d > &now()[..10] {
        return Err(invalid("La data non può essere nel futuro."));
    }
    Ok(d)
}
fn source(a: &Value) -> CoreResult<String> {
    let t = opt_s(a, "source").unwrap_or_else(|| MINE.into()).trim().to_string();
    // `|` separa le parti dell'id globale: dentro un nome farebbe confondere due voci.
    if t.is_empty() || t.chars().count() > 120 || t.contains('|') { Err(CoreError::arg("source")) } else { Ok(t) }
}
fn amount(a: &Value, old: &Value, k: &str, max: f64) -> CoreResult<Option<f64>> {
    match a.get(k) {
        None => Ok(old[k].as_f64()),
        Some(Value::Null) => Ok(None),
        Some(v) => v.as_f64().filter(|x| (0.0..=max).contains(x)).map(Some).ok_or_else(|| invalid("Un valore non è valido: controlla il numero.")),
    }
}
fn note(a: &Value, old: &Value) -> Option<String> {
    if a.get("note").is_some() { opt_s(a, "note").map(|t| t.trim().chars().take(2000).collect::<String>()).filter(|t| !t.is_empty()) } else { old["note"].as_str().map(String::from) }
}
fn period(a: &Value) -> CoreResult<(Option<String>, Option<String>)> {
    let (from, to) = (opt_s(a, "from"), opt_s(a, "to"));
    for d in [&from, &to].into_iter().flatten() {
        crate::progress::date(d)?;
    }
    Ok((from, to))
}
/// Tutto o niente, con o senza anteprima.
fn whole(conn: &Connection, a: &Value, f: impl FnOnce() -> CoreResult<Value>) -> CoreResult<Value> {
    conn.execute_batch("SAVEPOINT totals")?;
    let out = f();
    if out.is_err() || a["preview"] == true {
        conn.execute_batch("ROLLBACK TO totals")?;
    }
    conn.execute_batch("RELEASE totals")?;
    out
}
fn many(a: &Value, mut save: impl FnMut(&Value) -> CoreResult<bool>) -> CoreResult<Value> {
    let from = source(&json!({ "source": s(a, "source")? }))?;
    let (mut added, mut updated) = (0, 0);
    for (n, it) in a["items"].as_array().ok_or_else(|| CoreError::arg("items"))?.iter().enumerate() {
        let mut it = it.clone();
        if !it.is_object() {
            return Err(CoreError::arg("items"));
        }
        it["source"] = json!(from);
        if save(&it).map_err(|e| CoreError::new(&e.code, format!("Riga {}: {}", n + 1, e.message)))? { added += 1 } else { updated += 1 }
    }
    Ok(json!({ "added": added, "updated": updated }))
}

// ---------- Nutrizione: il totale di un giorno ----------

const EATEN: &str = "(EXISTS(SELECT 1 FROM diary d WHERE d.date = t.date AND d.status = 'eaten' AND d.planned = 0)
    OR EXISTS(SELECT 1 FROM quick_entries q WHERE q.date = t.date AND q.status = 'eaten'))";

/// I totali fra due date, uno per riga. `counts`: è quello che vale per il giorno, perché non ci sono pasti e nessuna fonte più recente.
fn day_rows(conn: &Connection, from: Option<&str>, to: Option<&str>) -> CoreResult<Vec<Value>> {
    let mut l = rows(conn, &format!("SELECT t.date, t.source, t.kcal, t.protein, t.carbs, t.fat, t.micros, t.note, t.created_at, {EATEN} AS has_meals
        FROM day_totals t WHERE (?1 IS NULL OR t.date >= ?1) AND (?2 IS NULL OR t.date <= ?2) ORDER BY t.date DESC, t.created_at DESC, t.source"), (from, to))?;
    let mut last = String::new();
    for x in &mut l {
        let first = x["date"] != last.as_str();
        last = x["date"].as_str().unwrap_or("").to_string();
        x["has_meals"] = json!(x["has_meals"] == 1);
        x["counts"] = json!(first && x["has_meals"] == false);
        x["micros"] = serde_json::from_str(x["micros"].as_str().unwrap_or("{}")).unwrap_or_else(|_| json!({}));
    }
    Ok(l)
}

/// I giorni che contano per il loro totale importato.
pub(crate) fn days_that_count(conn: &Connection, from: &str, to: &str) -> CoreResult<BTreeMap<String, Value>> {
    Ok(day_rows(conn, Some(from), Some(to))?.into_iter().filter(|x| x["counts"] == true).map(|x| (x["date"].as_str().unwrap_or("").to_string(), x)).collect())
}
/// Il totale importato di un giorno, anche quando non conta perché ci sono i pasti. Null se non c'è.
pub(crate) fn of_day(conn: &Connection, date: &str) -> CoreResult<Value> {
    Ok(day_rows(conn, Some(date), Some(date))?.into_iter().next().unwrap_or(Value::Null))
}

/// `true` se la voce è nuova.
fn save_day(conn: &Connection, a: &Value) -> CoreResult<bool> {
    let (date, from) = (day(a)?, source(a)?);
    let old = rows(conn, "SELECT * FROM day_totals WHERE date = ?1 AND source = ?2", (date, &from))?.into_iter().next().unwrap_or(Value::Null);
    let kcal = amount(a, &old, "kcal", 30000.0)?.ok_or_else(|| CoreError::arg("kcal"))?;
    let micros = match a.get("micros") {
        None => old["micros"].as_str().unwrap_or("{}").to_string(),
        // Nome scritto dalla fonte, unità compresa («Fibre (g)»), e numero.
        Some(Value::Object(m)) if m.len() <= 60 && m.iter().all(|(k, v)| !k.trim().is_empty() && k.len() <= 80 && v.as_f64().is_some_and(|x| x >= 0.0)) => json!(m).to_string(),
        Some(Value::Null) => "{}".into(),
        Some(_) => return Err(CoreError::arg("micros")),
    };
    conn.execute("INSERT INTO day_totals (date, source, kcal, protein, carbs, fat, micros, note, created_at) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9)
        ON CONFLICT(date, source) DO UPDATE SET kcal = excluded.kcal, protein = excluded.protein, carbs = excluded.carbs, fat = excluded.fat, micros = excluded.micros, note = excluded.note",
        rusqlite::params![date, from, kcal, amount(a, &old, "protein", 5000.0)?, amount(a, &old, "carbs", 5000.0)?, amount(a, &old, "fat", 5000.0)?, micros, note(a, &old), now()])?;
    Ok(old.is_null())
}

pub(crate) fn nutrition(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        // { from?, to? } → [{ date, source, kcal, protein, carbs, fat, micros, note, has_meals, counts }] dal più recente
        "totals.list" => {
            let (from, to) = period(a)?;
            Ok(json!(day_rows(conn, from.as_deref(), to.as_deref())?))
        }
        // { date, source?, kcal, protein?, carbs?, fat?, micros?: { nome: numero }, note?, preview? }: stesso giorno e stessa fonte = si aggiorna
        "totals.save" => whole(conn, a, || {
            save_day(conn, a)?;
            let from = source(a)?;
            Ok(day_rows(conn, Some(s(a, "date")?), Some(s(a, "date")?))?.into_iter().find(|x| x["source"] == from.as_str()).unwrap_or(Value::Null))
        }),
        // { source, items: [come sopra], preview? } → { added, updated }
        "totals.save_many" => whole(conn, a, || many(a, |x| save_day(conn, x))),
        "totals.delete" => {
            touched(conn.execute("DELETE FROM day_totals WHERE date = ?1 AND source = ?2", (s(a, "date")?, source(a)?))?, "totale del giorno")?;
            Ok(json!({ "deleted": true }))
        }
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: nutrition.{cmd}"))),
    }
}

// ---------- Allenamento: storico per totali ----------

const REAL_DAY: &str = "EXISTS(SELECT 1 FROM workouts w WHERE w.status = 'done' AND w.kind = 'strength' AND substr(w.started_at,1,10) = t.date)";
/// Le serie vere di quell'esercizio in quel giorno: nel grafico dell'esercizio valgono loro.
const REAL_SETS: &str = "EXISTS(SELECT 1 FROM workout_sets s JOIN workouts w ON w.id = s.workout_id WHERE w.status = 'done' AND s.done = 1 AND s.set_type != 'warmup'
    AND s.exercise_id = t.exercise_id AND substr(w.started_at,1,10) = t.date)";

/// I punti importati di un esercizio della libreria, uno per giorno, senza i giorni che hanno serie vere. Con più fonti, l'ultima aggiunta.
pub(crate) fn points(conn: &Connection, exercise: Option<i64>, from: Option<&str>, to: Option<&str>) -> CoreResult<Vec<Value>> {
    let mut seen = std::collections::HashSet::new();
    let mut l = rows(conn, &format!("SELECT t.exercise_id, t.date, t.source, t.name, t.sets, t.reps, t.max_kg, t.volume_kg, t.seconds FROM exercise_totals t
        WHERE t.exercise_id IS NOT NULL AND (?1 IS NULL OR t.exercise_id = ?1) AND (?2 IS NULL OR t.date >= ?2) AND (?3 IS NULL OR t.date <= ?3) AND NOT {REAL_SETS}
        ORDER BY t.created_at DESC, t.source, t.name"), (exercise, from, to))?;
    l.retain(|x| seen.insert((x["exercise_id"].as_i64(), x["date"].to_string())));
    l.sort_by_key(|x| x["date"].as_str().unwrap_or("").to_string());
    Ok(l)
}

fn save_exercise(conn: &Connection, a: &Value) -> CoreResult<bool> {
    let (date, from, name) = (day(a)?, source(a)?, s(a, "name")?.split_whitespace().collect::<Vec<_>>().join(" "));
    if name.is_empty() || name.chars().count() > 200 || name.contains('|') {
        return Err(CoreError::arg("name"));
    }
    let old = rows(conn, "SELECT * FROM exercise_totals WHERE date = ?1 AND source = ?2 AND name = ?3", (date, &from, &name))?.into_iter().next().unwrap_or(Value::Null);
    let link = match a.get("exercise_id") {
        Some(Value::Null) => None,
        Some(_) => {
            let id = opt_i(a, "exercise_id").ok_or_else(|| CoreError::arg("exercise_id"))?;
            row(conn, "SELECT id FROM exercises WHERE id = ?1", [id], "esercizio")?;
            Some(id)
        }
        // Il legame già confermato per questo nome vale anche per i giorni nuovi.
        None if old.is_null() => rows(conn, "SELECT exercise_id FROM exercise_totals WHERE source = ?1 AND name = ?2 AND exercise_id IS NOT NULL LIMIT 1", (&from, &name))?.first().and_then(|r| r["exercise_id"].as_i64()),
        None => old["exercise_id"].as_i64(),
    };
    let whole = |k: &str, max: f64| -> CoreResult<Option<i64>> { Ok(amount(a, &old, k, max)?.map(|x| x.round() as i64)) };
    let (sets, reps, seconds) = (whole("sets", 1000.0)?, whole("reps", 100_000.0)?, whole("seconds", 200_000.0)?);
    let (max, volume) = (amount(a, &old, "max_kg", 2000.0)?, amount(a, &old, "volume_kg", 1_000_000.0)?);
    if sets.is_none() && reps.is_none() && seconds.is_none() && max.is_none() && volume.is_none() {
        return Err(invalid("Scrivi almeno un valore."));
    }
    conn.execute("INSERT INTO exercise_totals (date, source, name, exercise_id, sets, reps, max_kg, volume_kg, seconds, note, created_at) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11)
        ON CONFLICT(date, source, name) DO UPDATE SET exercise_id = excluded.exercise_id, sets = excluded.sets, reps = excluded.reps, max_kg = excluded.max_kg,
            volume_kg = excluded.volume_kg, seconds = excluded.seconds, note = excluded.note",
        rusqlite::params![date, from, name, link, sets, reps, max, volume, seconds, note(a, &old), now()])?;
    Ok(old.is_null())
}

pub(crate) fn training(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        // { from?, to?, exercise_id?, name? } → le righe come arrivano dalla fonte, dalla più recente; `counts` come in `totals.days`
        "totals.list" => {
            let (from, to) = period(a)?;
            let mut l = rows(conn, &format!("SELECT t.date, t.source, t.name, t.exercise_id, e.name AS exercise, t.sets, t.reps, t.max_kg, t.volume_kg, t.seconds, t.note, NOT {REAL_DAY} AS counts
                FROM exercise_totals t LEFT JOIN exercises e ON e.id = t.exercise_id
                WHERE (?1 IS NULL OR t.date >= ?1) AND (?2 IS NULL OR t.date <= ?2) AND (?3 IS NULL OR t.exercise_id = ?3) AND (?4 IS NULL OR t.name = ?4)
                ORDER BY t.date DESC, t.source, t.name"), (from, to, opt_i(a, "exercise_id"), opt_s(a, "name")))?;
            for x in &mut l {
                x["counts"] = json!(x["counts"] == 1);
            }
            Ok(json!(l))
        }
        // { from?, to? } → un giorno per fonte: [{ date, source, exercises, sets, reps, volume_kg, seconds, counts }]
        "totals.days" => {
            let (from, to) = period(a)?;
            let mut l = rows(conn, &format!("SELECT t.date, t.source, COUNT(*) AS exercises, SUM(t.sets) AS sets, SUM(t.reps) AS reps, SUM(t.volume_kg) AS volume_kg, SUM(t.seconds) AS seconds, {REAL_DAY} AS has_session
                FROM exercise_totals t WHERE (?1 IS NULL OR t.date >= ?1) AND (?2 IS NULL OR t.date <= ?2) GROUP BY t.date, t.source ORDER BY t.date DESC, MAX(t.created_at) DESC, t.source"), (from, to))?;
            let mut last = String::new();
            for x in &mut l {
                let first = x["date"] != last.as_str();
                last = x["date"].as_str().unwrap_or("").to_string();
                x["has_session"] = json!(x["has_session"] == 1);
                x["counts"] = json!(first && x["has_session"] == false);
            }
            Ok(json!(l))
        }
        // I nomi della fonte, da collegare: [{ source, name, days, from, to, exercise_id, exercise }]
        "totals.names" => Ok(json!(rows(conn, "SELECT t.source, t.name, COUNT(*) AS days, MIN(t.date) AS \"from\", MAX(t.date) AS \"to\", MAX(t.exercise_id) AS exercise_id, MAX(e.name) AS exercise
            FROM exercise_totals t LEFT JOIN exercises e ON e.id = t.exercise_id GROUP BY t.source, t.name ORDER BY MAX(t.exercise_id) IS NOT NULL, t.name COLLATE NOCASE, t.source", [])?)),
        // { date, source?, name, exercise_id?, sets?, reps?, max_kg?, volume_kg?, seconds?, note?, preview? }: stesso giorno, fonte e nome = si aggiorna
        "totals.save" => whole(conn, a, || {
            save_exercise(conn, a)?;
            let name = s(a, "name")?.split_whitespace().collect::<Vec<_>>().join(" ");
            row(conn, "SELECT date, source, name, exercise_id, sets, reps, max_kg, volume_kg, seconds, note FROM exercise_totals WHERE date = ?1 AND source = ?2 AND name = ?3", (s(a, "date")?, source(a)?, name), "totale")
        }),
        "totals.save_many" => whole(conn, a, || many(a, |x| save_exercise(conn, x))),
        // La persona conferma a quale esercizio corrisponde un nome: { source, name, exercise_id (null = scollega) }
        "totals.link" => whole(conn, a, || {
            let id = opt_i(a, "exercise_id");
            if let Some(id) = id {
                row(conn, "SELECT id FROM exercises WHERE id = ?1", [id], "esercizio")?;
            }
            let n = conn.execute("UPDATE exercise_totals SET exercise_id = ?1 WHERE source = ?2 AND name = ?3 AND exercise_id IS NOT ?1", (id, source(a)?, s(a, "name")?))?;
            Ok(json!({ "linked": n }))
        }),
        // { date, source, name } una voce; senza `name` tutto il giorno di quella fonte
        "totals.delete" => {
            let n = conn.execute("DELETE FROM exercise_totals WHERE date = ?1 AND source = ?2 AND (?3 IS NULL OR name = ?3)", (s(a, "date")?, source(a)?, opt_s(a, "name")))?;
            touched(n, "totale")?;
            Ok(json!({ "deleted": n }))
        }
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: training.{cmd}"))),
    }
}

/// Il carico più alto dichiarato dalla fonte per un esercizio: { kg, date, source }, o null. Non è un massimale stimato.
pub(crate) fn declared_max(conn: &Connection, exercise: i64) -> CoreResult<Value> {
    Ok(rows(conn, "SELECT max_kg AS kg, date, source FROM exercise_totals WHERE exercise_id = ?1 AND max_kg > 0 ORDER BY max_kg DESC, date LIMIT 1", [exercise])?.into_iter().next().unwrap_or(Value::Null))
}

#[cfg(test)]
#[path = "totals_tests.rs"]
mod tests;
