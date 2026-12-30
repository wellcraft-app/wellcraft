//! Tre cose di Salute che prima finivano in una nota: farmaci e integratori, «Su di te», composizione corporea.
//!
//! Si registra e si mostra ciò che la persona ha scritto: niente dosi calcolate, interazioni, fasce, dosi saltate o conteggi.
//! - `health.medicines.*`: dose e unità sono testo. «Conclusi» lo dice la persona, oppure la data «al» passata. Il promemoria
//!   parte spento e tace da solo quando la voce è conclusa; che cosa si legge nella notifica lo decide `remind_name`.
//! - `medicine_doses`: una riga per ogni «Preso» toccato dalla persona. Ciò che non è segnato non ha righe e non si conta.
//! - `health.about.*`: la data può essere solo un anno o un mese. Queste voci non filtrano e non avvisano altrove.
//! - `health.composition.*`: peso e percentuale di grasso non si scrivono due volte: la rilevazione rimanda alla riga di `body_metrics`,
//!   che è anche in Misure. `*_own` dice se quella riga è nata con la rilevazione, e allora se ne va con lei.
//!
//! La tabella delle cinque funzioni è una sola migrazione (`wc329.sql`); le due di Nutrizione e Allenamento stanno in `totals.rs`.
//! `save_many {source, items}` si può ripetere: la stessa voce della stessa fonte si aggiorna, non si raddoppia.

use crate::nutrition::touched;
use crate::store::{i, opt_i, opt_s, row, rows, s};
use crate::{dispatch, Area, CoreError, CoreResult};
use rusqlite::types::Value as Sql;
use rusqlite::Connection;
use serde_json::{json, Value};

pub const AREA: Area = Area {
    name: "records",
    migrations: &[include_str!("wc329.sql")],
    // Ogni tabella sta nell'elenco della sua area (`health`, `nutrition`, `training`), da cui dipendono consensi e filtri.
    tables: &[],
    handle: |_, _, _| Err(CoreError::new("unknown_command", "Area interna")),
    summary: |_, _| Ok(Value::Null),
    seed_demo: |_| Ok(()),
};

pub(crate) fn invalid(text: impl Into<String>) -> CoreError {
    CoreError::new("invalid_argument", text)
}
pub(crate) fn now() -> String {
    chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string()
}
fn today(a: &Value) -> String {
    opt_s(a, "today").unwrap_or_else(|| now()[..10].to_string())
}
pub(crate) fn real_date(d: &str) -> bool {
    d.len() == 10 && chrono::NaiveDate::parse_from_str(d, "%Y-%m-%d").is_ok()
}
/// Un testo della persona: senza spazi ai lati, vuoto = niente. Ciò che non è indicato resta com'era.
fn text(a: &Value, old: &Value, k: &str, max: usize) -> CoreResult<Option<String>> {
    let t = match a.get(k) {
        None => return Ok(old[k].as_str().map(String::from)),
        Some(Value::Null) => return Ok(None),
        Some(v) => v.as_str().ok_or_else(|| CoreError::arg(k))?.trim().to_string(),
    };
    if t.chars().count() > max {
        return Err(invalid(format!("Il testo è troppo lungo: al massimo {max} caratteri.")));
    }
    Ok(Some(t).filter(|t| !t.is_empty()))
}
fn day(a: &Value, old: &Value, k: &str) -> CoreResult<Option<String>> {
    let d = text(a, old, k, 10)?;
    if d.as_deref().is_some_and(|d| !real_date(d)) {
        return Err(invalid("La data non è valida."));
    }
    Ok(d)
}
fn flag(a: &Value, old: &Value, k: &str) -> CoreResult<bool> {
    match &a[k] {
        Value::Null => Ok(old[k] == 1),
        Value::Bool(b) => Ok(*b),
        _ => Err(CoreError::arg(k)),
    }
}
fn old(conn: &Connection, table: &str, a: &Value, what: &str) -> CoreResult<Value> {
    match opt_i(a, "id") {
        Some(id) => row(conn, &format!("SELECT * FROM {table} WHERE id = ?1"), [id], what),
        None => Ok(Value::Null),
    }
}
/// Scrive le colonne indicate: su una riga nuova o su quella di `id`.
fn write(conn: &Connection, table: &str, id: Option<i64>, cols: &[(&str, Sql)]) -> CoreResult<i64> {
    let vals = cols.iter().map(|c| c.1.clone()).chain([id.map_or(Sql::Text(now()), Sql::Integer)]);
    let names: Vec<&str> = cols.iter().map(|c| c.0).collect();
    let n = cols.len();
    match id {
        Some(id) => {
            let set: Vec<String> = names.iter().enumerate().map(|(i, c)| format!("{c} = ?{}", i + 1)).collect();
            conn.execute(&format!("UPDATE {table} SET {} WHERE id = ?{}", set.join(", "), n + 1), rusqlite::params_from_iter(vals))?;
            Ok(id)
        }
        None => {
            let marks: Vec<String> = (1..=n + 1).map(|i| format!("?{i}")).collect();
            conn.execute(&format!("INSERT INTO {table} ({}, created_at) VALUES ({})", names.join(", "), marks.join(", ")), rusqlite::params_from_iter(vals))?;
            Ok(conn.last_insert_rowid())
        }
    }
}
fn t(v: Option<String>) -> Sql {
    v.map_or(Sql::Null, Sql::Text)
}

/// Ripete `save` su ogni voce: la fonte è una, e `twin` trova la voce già importata da quella fonte.
fn many(conn: &Connection, a: &Value, save: fn(&Connection, &Value) -> CoreResult<i64>, twin: impl Fn(&str, &Value) -> CoreResult<Option<i64>>) -> CoreResult<Value> {
    let source = s(a, "source")?.trim();
    if source.is_empty() {
        return Err(CoreError::arg("source"));
    }
    let items = a["items"].as_array().ok_or_else(|| CoreError::arg("items"))?;
    let (mut added, mut updated, mut ids) = (0, 0, Vec::new());
    for (n, it) in items.iter().enumerate() {
        let mut it = it.clone();
        if !it.is_object() {
            return Err(CoreError::arg("items"));
        }
        it["source"] = json!(source);
        let known = twin(source, &it)?;
        if let Some(id) = known {
            it["id"] = json!(id);
        }
        ids.push(save(conn, &it).map_err(|e| CoreError::new(&e.code, format!("Riga {}: {}", n + 1, e.message)))?);
        if known.is_some() { updated += 1 } else { added += 1 }
    }
    Ok(json!({ "added": added, "updated": updated, "ids": ids }))
}
fn find(conn: &Connection, sql: &str, p: &[&dyn rusqlite::ToSql]) -> CoreResult<Option<i64>> {
    use rusqlite::OptionalExtension;
    Ok(conn.query_row(sql, p, |r| r.get(0)).optional()?)
}

// ---------- Farmaci e integratori ----------

const STATUSES: [&str; 3] = ["current", "ended", "never"];

fn times(a: &Value, old: &Value) -> CoreResult<String> {
    let Some(v) = a.get("remind_times") else { return Ok(old["remind_times"].as_str().unwrap_or("").to_string()) };
    let mut out: Vec<String> = Vec::new();
    for x in v.as_array().ok_or_else(|| CoreError::arg("remind_times"))? {
        let x = x.as_str().unwrap_or("");
        if x.len() != 5 || chrono::NaiveTime::parse_from_str(x, "%H:%M").is_err() {
            return Err(invalid("L'orario non è valido."));
        }
        out.push(x.to_string());
    }
    out.sort();
    out.dedup();
    if out.len() > 8 {
        return Err(invalid("Al massimo otto orari."));
    }
    Ok(out.join(","))
}
fn weekdays(v: &Value) -> CoreResult<Vec<i64>> {
    let mut d: Vec<i64> = v.as_array().into_iter().flatten().filter_map(Value::as_i64).collect();
    if v.as_array().map_or(0, Vec::len) != d.len() || d.iter().any(|x| !(1..=7).contains(x)) {
        return Err(invalid("Il giorno va da 1 (lunedì) a 7 (domenica)."));
    }
    d.sort();
    d.dedup();
    Ok(d)
}

fn save_medicine(conn: &Connection, a: &Value) -> CoreResult<i64> {
    let was = old(conn, "medicines", a, "farmaco o integratore")?;
    let pick = |k: &str, known: &[&str], first: &str| -> CoreResult<String> {
        let v = opt_s(a, k).or_else(|| was[k].as_str().map(String::from)).unwrap_or_else(|| first.into());
        if known.contains(&v.as_str()) { Ok(v) } else { Err(CoreError::arg(k)) }
    };
    let kind = pick("kind", &["medicine", "supplement"], "medicine")?;
    let status = pick("status", &STATUSES, "current")?;
    let on = pick("remind_on", &["phone", "mac", "both"], "phone")?;
    let name = text(a, &was, "name", 120)?.ok_or_else(|| invalid("Scrivi il nome."))?;
    let (starts, ends) = (day(a, &was, "starts")?, day(a, &was, "ends")?);
    if let (Some(x), Some(y)) = (&starts, &ends) {
        if y < x {
            return Err(invalid("La data di fine viene prima di quella di inizio."));
        }
    }
    let other = match a.get("other_days") {
        None => was["other_days"].as_str().unwrap_or("[]").to_string(),
        Some(v) => {
            let mut out = Vec::new();
            for x in v.as_array().ok_or_else(|| CoreError::arg("other_days"))? {
                let days = weekdays(&x["days"])?;
                let (dose, taken) = (text(x, &Value::Null, "dose", 80)?, text(x, &Value::Null, "taken", 200)?);
                if days.is_empty() || dose.is_none() && taken.is_none() {
                    return Err(invalid("Per i giorni diversi servono il giorno e che cosa cambia."));
                }
                out.push(json!({ "days": days, "dose": dose, "taken": taken }));
            }
            json!(out).to_string()
        }
    };
    let at = times(a, &was)?;
    let days = match a.get("remind_days") {
        None => was["remind_days"].as_str().unwrap_or("").to_string(),
        Some(v) => weekdays(v)?.iter().map(i64::to_string).collect::<Vec<_>>().join(","),
    };
    // Una voce conclusa o mai iniziata non ricorda niente: riaprirla non riaccende il promemoria da sola.
    let remind = status == "current" && flag(a, &was, "remind")?;
    if remind && at.is_empty() {
        return Err(invalid("Per il promemoria serve almeno un orario."));
    }
    let yes = |b: bool| Sql::Integer(b as i64);
    write(conn, "medicines", opt_i(a, "id"), &[
        ("kind", Sql::Text(kind)), ("name", Sql::Text(name)), ("dose", t(text(a, &was, "dose", 80)?)), ("unit", t(text(a, &was, "unit", 40)?)),
        ("taken", t(text(a, &was, "taken", 200)?)), ("other_days", Sql::Text(other)), ("starts", t(starts)), ("ends", t(ends)),
        ("prescriber", t(text(a, &was, "prescriber", 120)?)), ("note", t(text(a, &was, "note", 2000)?)), ("status", Sql::Text(status)),
        ("remind", yes(remind)), ("remind_times", Sql::Text(at)), ("remind_days", Sql::Text(days)), ("remind_name", yes(flag(a, &was, "remind_name")?)),
        ("remind_on", Sql::Text(on)), ("source", t(text(a, &was, "source", 120)?)),
    ])
}

/// Com'è per chi legge: elenchi veri al posto dei testi, e `active` = in corso oggi.
fn medicine(mut m: Value, today: &str) -> Value {
    let list = |v: &Value| -> Vec<String> { v.as_str().unwrap_or("").split(',').filter(|x| !x.is_empty()).map(String::from).collect() };
    m["active"] = json!(m["status"] == "current" && m["ends"].as_str().is_none_or(|e| e >= today));
    m["other_days"] = serde_json::from_str(m["other_days"].as_str().unwrap_or("[]")).unwrap_or_else(|_| json!([]));
    m["remind_days"] = json!(list(&m["remind_days"]).iter().filter_map(|x| x.parse::<i64>().ok()).collect::<Vec<_>>());
    m["remind_times"] = json!(list(&m["remind_times"]));
    for k in ["remind", "remind_name"] {
        m[k] = json!(m[k] == 1);
    }
    m
}
fn medicines(conn: &Connection, a: &Value) -> CoreResult<Vec<Value>> {
    let today = today(a);
    let mut l: Vec<Value> = rows(conn, "SELECT * FROM medicines ORDER BY name COLLATE NOCASE, id", [])?.into_iter().map(|m| medicine(m, &today)).collect();
    l.sort_by_key(|m| m["active"] != true);
    Ok(l)
}

// ---------- «Da prendere oggi» ----------

/// Ciò che è scritto per il giorno `date`, in ordine di orario, con ciò che la persona ha segnato. In fondo ciò che non ha un orario.
fn planned(conn: &Connection, date: &str) -> CoreResult<Value> {
    use chrono::Datelike;
    let weekday = chrono::NaiveDate::parse_from_str(date, "%Y-%m-%d").map_err(|_| invalid("La data non è valida."))?.weekday().number_from_monday() as i64;
    let is = |l: &Value| l.as_array().is_some_and(|l| l.iter().any(|d| *d == weekday));
    let mut out: Vec<Value> = Vec::new();
    for m in medicines(conn, &json!({ "today": date }))? {
        let marks = marks(conn, m["id"].as_i64(), Some(date), Some(date))?;
        let days = &m["remind_days"];
        let due = m["active"] == true && m["starts"].as_str().is_none_or(|x| x <= date) && (days.as_array().is_none_or(Vec::is_empty) || is(days));
        let mut times: Vec<String> = if due { m["remind_times"].as_array().into_iter().flatten().filter_map(|x| x.as_str().map(String::from)).collect() } else { Vec::new() };
        if due && times.is_empty() {
            times.push(String::new());
        }
        // Segnato a un orario che poi è cambiato: il fatto resta.
        for x in marks.iter().filter_map(|x| x["time"].as_str()) {
            if !times.iter().any(|t| t == x) {
                times.push(x.into());
            }
        }
        let other = m["other_days"].as_array().into_iter().flatten().find(|x| is(&x["days"])).cloned().unwrap_or(Value::Null);
        let own = |k: &str| if other[k].is_null() { m[k].clone() } else { other[k].clone() };
        for time in times {
            let mine: Vec<Value> = marks.iter().filter(|x| x["time"] == time.as_str()).map(|x| json!({ "id": x["id"], "taken_at": x["taken_at"] })).collect();
            out.push(json!({ "id": m["id"], "kind": m["kind"], "name": m["name"], "dose": own("dose"), "unit": m["unit"], "taken": own("taken"), "time": time, "marks": mine }));
        }
    }
    out.sort_by_key(|x| (x["time"] == "", x["time"].as_str().unwrap_or("").to_string(), x["name"].as_str().unwrap_or("").to_lowercase(), x["id"].as_i64()));
    Ok(json!(out))
}
/// I segni di una voce, dal più vecchio. Segnato su due dispositivi allo stesso orario: se ne mostra uno, il primo.
fn marks(conn: &Connection, id: Option<i64>, from: Option<&str>, to: Option<&str>) -> CoreResult<Vec<Value>> {
    let mut out: Vec<Value> = Vec::new();
    for r in rows(conn, "SELECT id, medicine_id, date, time, taken_at FROM medicine_doses WHERE (?1 IS NULL OR medicine_id = ?1) AND (?2 IS NULL OR date >= ?2) AND (?3 IS NULL OR date <= ?3) ORDER BY date, time = '', time, taken_at, id", (id, from, to))? {
        if r["time"] == "" || !out.iter().any(|x| x["medicine_id"] == r["medicine_id"] && x["date"] == r["date"] && x["time"] == r["time"]) {
            out.push(r);
        }
    }
    Ok(out)
}
fn mark(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let id = i(a, "id")?;
    row(conn, "SELECT id FROM medicines WHERE id = ?1", [id], "farmaco o integratore")?;
    let date = s(a, "date")?.to_string();
    if !real_date(&date) {
        return Err(invalid("La data non è valida."));
    }
    if date > today(a) {
        return Err(invalid("Si segna solo ciò che è già stato preso."));
    }
    let time = opt_s(a, "time").unwrap_or_default();
    if !time.is_empty() && (time.len() != 5 || chrono::NaiveTime::parse_from_str(&time, "%H:%M").is_err()) {
        return Err(invalid("L'orario non è valido."));
    }
    if !time.is_empty() && find(conn, "SELECT id FROM medicine_doses WHERE medicine_id = ?1 AND date = ?2 AND time = ?3", &[&id, &date, &time])?.is_some() {
        return Ok(json!({ "marked": true, "already": true }));
    }
    let at = opt_s(a, "taken_at").unwrap_or_else(now);
    if chrono::NaiveDateTime::parse_from_str(&at, "%Y-%m-%dT%H:%M:%S").is_err() {
        return Err(CoreError::arg("taken_at"));
    }
    conn.execute("INSERT INTO medicine_doses (medicine_id, date, time, taken_at, created_at) VALUES (?1, ?2, ?3, ?4, ?5)", (id, &date, &time, &at, now()))?;
    Ok(json!({ "marked": true, "mark_id": conn.last_insert_rowid() }))
}

// ---------- Su di te ----------

const ABOUT: [&str; 7] = ["allergy", "intolerance", "condition", "surgery", "family", "donation", "other"];

fn save_about(conn: &Connection, a: &Value) -> CoreResult<i64> {
    let was = old(conn, "about_me", a, "voce")?;
    let kind = opt_s(a, "kind").or_else(|| was["kind"].as_str().map(String::from)).ok_or_else(|| CoreError::arg("kind"))?;
    if !ABOUT.contains(&kind.as_str()) {
        return Err(CoreError::arg("kind"));
    }
    let what = text(a, &was, "text", 400)?.ok_or_else(|| invalid("Scrivi di che cosa si tratta."))?;
    let date = text(a, &was, "date", 10)?;
    // «2019», «2019-03» o il giorno intero.
    if date.as_deref().is_some_and(|d| !real_date(&format!("{d}{}", match d.len() { 4 => "-01-01", 7 => "-01", _ => "" }))) {
        return Err(invalid("La data non è valida."));
    }
    let doc = if a.get("document_id").is_some() { opt_i(a, "document_id") } else { was["document_id"].as_i64() };
    if let Some(d) = doc {
        row(conn, "SELECT id FROM documents WHERE id = ?1", [d], "documento")?;
    }
    write(conn, "about_me", opt_i(a, "id"), &[
        ("kind", Sql::Text(kind)), ("text", Sql::Text(what)), ("date", t(date)), ("note", t(text(a, &was, "note", 2000)?)),
        ("document_id", doc.map_or(Sql::Null, Sql::Integer)), ("source", t(text(a, &was, "source", 120)?)),
    ])
}

// ---------- Composizione corporea ----------

/// I valori della rilevazione: chiave, unità, massimo che si può scrivere. Il massimo ferma solo un errore di battitura.
const VALUES: [(&str, &str, f64); 11] = [
    ("fat_kg", "kg", 500.0), ("lean_kg", "kg", 500.0), ("lean_pct", "%", 100.0), ("muscle_kg", "kg", 500.0), ("water_l", "L", 500.0), ("water_pct", "%", 100.0),
    ("phase_deg", "°", 90.0), ("cell_kg", "kg", 500.0), ("cell_pct", "%", 100.0), ("bone_kg", "kg", 100.0), ("bmr_kcal", "kcal", 20000.0),
];
/// Quelli che stanno in `body_metrics`: chiave, tipo di misura, colonna, unità, massimo.
const SHARED: [(&str, &str, &str, &str, f64); 2] = [("weight_kg", "weight", "weight", "kg", 700.0), ("fat_pct", "body_fat", "fat", "%", 100.0)];

const READINGS: &str = "SELECT c.*, CASE WHEN w.unit = 'lb' THEN w.value * 0.45359237 ELSE w.value END AS weight_kg, f.value AS fat_pct
    FROM body_composition c LEFT JOIN body_metrics w ON w.id = c.weight_id LEFT JOIN body_metrics f ON f.id = c.fat_id";

fn number(a: &Value, k: &str, max: f64) -> CoreResult<Option<f64>> {
    match &a[k] {
        Value::Null => Ok(None),
        v => v.as_f64().filter(|x| *x > 0.0 && *x <= max).map(Some).ok_or_else(|| invalid("Un valore non è valido: controlla il numero.")),
    }
}

fn save_reading(conn: &Connection, a: &Value) -> CoreResult<i64> {
    let was = old(conn, "body_composition", a, "rilevazione")?;
    let date = day(a, &was, "date")?.ok_or_else(|| CoreError::arg("date"))?;
    if date > now()[..10].to_string() {
        return Err(invalid("La data della misura non può essere nel futuro."));
    }
    let method = text(a, &was, "method", 120)?.unwrap_or_default();
    let mut cols = vec![("date", Sql::Text(date.clone())), ("method", Sql::Text(method.clone()))];
    let mut any = false;
    for (k, _, max) in VALUES {
        let v = if a.get(k).is_some() { number(a, k, max)? } else { was[k].as_f64() };
        any |= v.is_some();
        cols.push((k, v.map_or(Sql::Null, Sql::Real)));
    }
    for (k, kind, col, unit, max) in SHARED {
        let (id_col, own_col) = if col == "weight" { ("weight_id", "weight_own") } else { ("fat_id", "fat_own") };
        let (mut id, mut own) = (was[id_col].as_i64(), was[own_col] == 1);
        if a.get(k).is_some() || own && was["date"] != date.as_str() {
            // Cambiata solo la data: la misura nata con la rilevazione la segue.
            let v = if a.get(k).is_some() { number(a, k, max)? } else { find_value(conn, id)? };
            let body = |id: Option<i64>, v: f64| dispatch(conn, "training.body.save", &json!({ "id": id, "date": date, "kind": kind, "value": v, "unit": unit, "source": if method.is_empty() { "composition" } else { &method } }));
            match v {
                None => {
                    if let (Some(x), true) = (id, own) {
                        conn.execute("DELETE FROM body_metrics WHERE id = ?1", [x])?;
                    }
                    (id, own) = (None, false);
                }
                Some(v) if own && id.is_some() => { body(id, v)?; }
                Some(v) => {
                    // La stessa misura è già in Misure: si rimanda a quella.
                    let twin = find(conn, "SELECT id FROM body_metrics WHERE kind = ?1 AND date = ?2 AND ABS(CASE WHEN unit = 'lb' THEN value * 0.45359237 ELSE value END - ?3) < 0.005 ORDER BY id LIMIT 1", &[&kind, &date, &v])?;
                    own = twin.is_none();
                    id = match twin { Some(x) => Some(x), None => body(None, v)?["id"].as_i64() };
                }
            }
        }
        any |= id.is_some();
        cols.push((id_col, id.map_or(Sql::Null, Sql::Integer)));
        cols.push((own_col, Sql::Integer(own as i64)));
    }
    if !any {
        return Err(invalid("Scrivi almeno un valore."));
    }
    cols.push(("note", t(text(a, &was, "note", 2000)?)));
    cols.push(("source", t(text(a, &was, "source", 120)?)));
    write(conn, "body_composition", opt_i(a, "id"), &cols)
}
fn find_value(conn: &Connection, id: Option<i64>) -> CoreResult<Option<f64>> {
    Ok(rows(conn, "SELECT CASE WHEN unit = 'lb' THEN value * 0.45359237 ELSE value END AS value FROM body_metrics WHERE id = ?1", [id])?.first().and_then(|r| r["value"].as_f64()))
}

/// Un valore per volta, e dentro ogni valore un metodo per volta: due apparecchi non fanno una linea sola.
fn series(conn: &Connection) -> CoreResult<Value> {
    let list = rows(conn, &format!("{READINGS} ORDER BY c.date, c.id"), [])?;
    let keys = [("weight_kg", "kg"), ("fat_pct", "%")].into_iter().chain(VALUES.iter().map(|v| (v.0, v.1)));
    let mut out = Vec::new();
    for (k, unit) in keys {
        let mut lines: Vec<(String, Vec<Value>)> = Vec::new();
        for r in list.iter().filter(|r| !r[k].is_null()) {
            let m = r["method"].as_str().unwrap_or("").to_string();
            let p = json!({ "id": r["id"], "date": r["date"], "value": r[k] });
            match lines.iter_mut().find(|l| l.0.to_lowercase() == m.to_lowercase()) {
                Some(l) => l.1.push(p),
                None => lines.push((m, vec![p])),
            }
        }
        if !lines.is_empty() {
            out.push(json!({ "key": k, "unit": unit, "methods": lines.into_iter().map(|(m, p)| json!({ "method": m, "points": p })).collect::<Vec<_>>() }));
        }
    }
    Ok(json!(out))
}

/// `health.<cmd>`; chi chiama tiene già aperto un punto di ritorno: un errore, o `preview`, non lascia niente.
pub(crate) fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        // { today? } → le voci, prima quelle in corso, con `active`, `other_days`, `remind_times` e `remind_days` come elenchi
        "medicines.list" => Ok(json!(medicines(conn, a)?)),
        "medicines.get" => Ok(medicine(row(conn, "SELECT * FROM medicines WHERE id = ?1", [i(a, "id")?], "farmaco o integratore")?, &today(a))),
        // { id?, kind?: medicine|supplement, name, dose?, unit?, taken?, other_days?: [{ days, dose?, taken? }], starts?, ends?, prescriber?, note?,
        //   status?: current|ended|never, remind?, remind_times?, remind_days?, remind_name?, remind_on?: phone|mac|both }: ciò che non si indica resta
        "medicines.save" => {
            let id = save_medicine(conn, a)?;
            handle(conn, "medicines.get", &json!({ "id": id, "today": a["today"] }))
        }
        "medicines.save_many" => many(conn, a, save_medicine, |source, x| find(conn, "SELECT id FROM medicines WHERE source = ?1 AND name = trim(?2) AND starts IS ?3", &[&source, &x["name"].as_str(), &x["starts"].as_str()])),
        // Il promemoria di una voce: { id, on, times?, days?, show_name?, where? }
        "medicines.remind" => {
            let mut x = json!({ "id": i(a, "id")?, "remind": a["on"].as_bool().ok_or_else(|| CoreError::arg("on"))?, "today": a["today"] });
            for (from, to) in [("times", "remind_times"), ("days", "remind_days"), ("show_name", "remind_name"), ("where", "remind_on")] {
                if !a[from].is_null() {
                    x[to] = a[from].clone();
                }
            }
            let m = handle(conn, "medicines.save", &x)?;
            if x["remind"] == true && m["active"] != true {
                return Err(invalid("La voce non è in corso: il promemoria resta spento."));
            }
            Ok(m)
        }
        // Ciò che suona su questo dispositivo: { today?, device: phone|mac } → [{ id, name (null se non si mostra), times, days, starts, ends }]
        "medicines.reminders" => {
            let device = s(a, "device")?;
            Ok(json!(medicines(conn, a)?.iter().filter(|m| m["active"] == true && m["remind"] == true && (m["remind_on"] == device || m["remind_on"] == "both"))
                .map(|m| json!({ "id": m["id"], "name": if m["remind_name"] == true { m["name"].clone() } else { Value::Null }, "times": m["remind_times"], "days": m["remind_days"], "starts": m["starts"], "ends": m["ends"] }))
                .collect::<Vec<_>>()))
        }
        // { date }: ciò che è scritto per quel giorno → [{ id, kind, name, dose, unit, taken, time ("" senza orario), marks: [{ id, taken_at }] }]
        "medicines.day" => planned(conn, s(a, "date")?),
        // { id, date, time?, taken_at?, today? }: «Preso». Con un orario ripetere non raddoppia; senza, ogni tocco è un fatto a sé.
        "medicines.mark" => mark(conn, a),
        // { mark_id }: toglie il segno, anche quello uguale arrivato da un altro dispositivo.
        "medicines.unmark" => {
            let r = row(conn, "SELECT * FROM medicine_doses WHERE id = ?1", [i(a, "mark_id")?], "segno")?;
            conn.execute("DELETE FROM medicine_doses WHERE id = ?1 OR ?4 != '' AND medicine_id = ?2 AND date = ?3 AND time = ?4", (r["id"].as_i64(), r["medicine_id"].as_i64(), r["date"].as_str(), r["time"].as_str()))?;
            Ok(json!({ "marked": false }))
        }
        // { id?, from?, to? } → i segni, dal più recente: [{ id, medicine_id, date, time, taken_at }]. Solo fatti: nessun conto di ciò che manca.
        "medicines.history" => {
            let mut l = marks(conn, opt_i(a, "id"), opt_s(a, "from").as_deref(), opt_s(a, "to").as_deref())?;
            l.reverse();
            Ok(json!(l))
        }
        "medicines.delete" => {
            touched(conn.execute("DELETE FROM medicines WHERE id = ?1", [i(a, "id")?])?, "farmaco o integratore")?;
            Ok(json!({ "deleted": true }))
        }
        // Le voci di «Su di te», nell'ordine della scheda; dentro ogni gruppo prima le più recenti, in fondo quelle senza data
        "about.list" => {
            let mut l = rows(conn, "SELECT a.*, d.title AS document_title FROM about_me a LEFT JOIN documents d ON d.id = a.document_id ORDER BY a.date IS NULL, a.date DESC, a.id", [])?;
            l.sort_by_key(|x| ABOUT.iter().position(|k| x["kind"] == *k));
            Ok(json!(l))
        }
        // { id?, kind, text, date?: AAAA | AAAA-MM | AAAA-MM-GG, note?, document_id? }
        "about.save" => {
            let id = save_about(conn, a)?;
            row(conn, "SELECT a.*, d.title AS document_title FROM about_me a LEFT JOIN documents d ON d.id = a.document_id WHERE a.id = ?1", [id], "voce")
        }
        "about.save_many" => many(conn, a, save_about, |source, x| find(conn, "SELECT id FROM about_me WHERE source = ?1 AND kind = ?2 AND text = trim(?3)", &[&source, &x["kind"].as_str(), &x["text"].as_str()])),
        "about.delete" => {
            touched(conn.execute("DELETE FROM about_me WHERE id = ?1", [i(a, "id")?])?, "voce")?;
            Ok(json!({ "deleted": true }))
        }
        // Le rilevazioni, dalla più recente, con `weight_kg` e `fat_pct` presi da Misure
        "composition.list" => Ok(json!(rows(conn, &format!("{READINGS} ORDER BY c.date DESC, c.id DESC"), [])?)),
        "composition.series" => series(conn),
        // { id?, date, method?, note?, weight_kg?, fat_pct?, fat_kg?, lean_kg?, … }: almeno un valore; null lo toglie
        "composition.save" => {
            let id = save_reading(conn, a)?;
            row(conn, &format!("{READINGS} WHERE c.id = ?1"), [id], "rilevazione")
        }
        "composition.save_many" => many(conn, a, save_reading, |source, x| find(conn, "SELECT id FROM body_composition WHERE source = ?1 AND date = ?2 AND method = trim(COALESCE(?3, ''))", &[&source, &x["date"].as_str(), &x["method"].as_str()])),
        "composition.delete" => {
            let id = i(a, "id")?;
            let r = row(conn, "SELECT * FROM body_composition WHERE id = ?1", [id], "rilevazione")?;
            conn.execute("DELETE FROM body_composition WHERE id = ?1", [id])?;
            for (k, own) in [("weight_id", "weight_own"), ("fat_id", "fat_own")] {
                if r[own] == 1 {
                    conn.execute("DELETE FROM body_metrics WHERE id = ?1", [r[k].as_i64()])?;
                }
            }
            Ok(json!({ "deleted": true }))
        }
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: health.{cmd}"))),
    }
}

#[cfg(test)]
#[path = "records_tests.rs"]
mod tests;
