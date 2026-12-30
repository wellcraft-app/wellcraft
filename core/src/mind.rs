//! Area Psiche: benessere psicofisico accanto ad Allenamento, Nutrizione e Salute.
//! Check-in descrittivo, journaling, pause, scarico pensieri, gratitudine/valori,
//! routine serale, segnali precoci e piano personale, contatti umani.
//! Nessuno score, nessun semaforo, nessuna diagnosi o inferenza clinica:
//! valori e parole della persona, mostrati e datati. Dati sensibili come Salute.

use crate::store::{i, opt_i, opt_s, row, rows, s};
use crate::{Area, CoreError, CoreResult};
use rusqlite::Connection;
use serde_json::{json, Value};

pub const AREA: Area = Area {
    name: "mind",
    migrations: &[r#"
CREATE TABLE mind_checkins (date TEXT PRIMARY KEY,
    stress INTEGER, energy INTEGER, mood INTEGER, sleep INTEGER, mental_load INTEGER,
    note TEXT, tags TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
CREATE TABLE mind_entries (id INTEGER PRIMARY KEY, kind TEXT NOT NULL, at TEXT NOT NULL, date TEXT NOT NULL,
    title TEXT, body TEXT NOT NULL DEFAULT '', prompt TEXT, minutes INTEGER,
    completed INTEGER NOT NULL DEFAULT 0, tags TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
CREATE INDEX mind_entries_at ON mind_entries(at);
CREATE INDEX mind_entries_kind ON mind_entries(kind, at);
CREATE TABLE mind_plan (id INTEGER PRIMARY KEY CHECK (id = 1),
    early_signals TEXT NOT NULL DEFAULT '', what_helps TEXT NOT NULL DEFAULT '',
    what_to_avoid TEXT NOT NULL DEFAULT '', first_steps TEXT NOT NULL DEFAULT '',
    evening_routine TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL);
CREATE TABLE mind_contacts (id INTEGER PRIMARY KEY, name TEXT NOT NULL, role TEXT,
    phone TEXT, note TEXT, sort INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL);
"#],
    tables: &[
        "mind_checkins",
        "mind_entries",
        "mind_plan",
        "mind_contacts",
    ],
    handle,
    summary,
    seed_demo,
};

const KINDS: &[&str] = &[
    "journal",
    "thought_dump",
    "gratitude",
    "values",
    "evening",
    "breathing",
    "pause",
];

fn now() -> String {
    chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string()
}

fn today() -> String {
    chrono::Local::now().format("%Y-%m-%d").to_string()
}

fn valid_date(d: &str) -> bool {
    chrono::NaiveDate::parse_from_str(d, "%Y-%m-%d").is_ok()
}

/// Ciò che la chiamata non nomina resta com'è in `old`; `null` lo svuota.
fn keep(a: &Value, old: &Value, keys: &[&str]) -> Value {
    let mut out = a.clone();
    for k in keys {
        if a.get(*k).is_none() && !old[*k].is_null() {
            out[*k] = old[*k].clone();
        }
    }
    out
}

/// Un testo vuoto è un testo assente.
fn filled(a: &Value, k: &str) -> Option<String> {
    opt_s(a, k).filter(|t| !t.trim().is_empty())
}

/// `from` e `to` (compresi) degli elenchi.
fn range(a: &Value) -> CoreResult<(Option<String>, Option<String>)> {
    let day = |k: &str| match opt_s(a, k) {
        Some(d) if !valid_date(&d) => Err(CoreError::arg(k)),
        d => Ok(d),
    };
    Ok((day("from")?, day("to")?))
}

fn scale(a: &Value, k: &str) -> CoreResult<Option<i64>> {
    match opt_i(a, k) {
        None => Ok(None),
        Some(v) if (1..=5).contains(&v) => Ok(Some(v)),
        Some(_) => Err(CoreError::arg(k)),
    }
}

fn kind(a: &Value) -> CoreResult<String> {
    let k = s(a, "kind")?;
    if KINDS.contains(&k) {
        Ok(k.into())
    } else {
        Err(CoreError::arg("kind"))
    }
}

/// Prompt guidati, testi localizzabili: la chiave è stabile, il testo italiano
/// è il sorgente per la futura localizzazione (en/es/de/fr/pt/nl/pl).
fn prompts() -> Value {
    json!([
        {"key":"journal.free","kind":"journal","title":"Scrittura libera","text":"Scrivi come viene. Non serve correggere."},
        {"key":"journal.today","kind":"journal","title":"Riepilogo di oggi","text":"Che cosa ti è pesato oggi? Che cosa ti ha aiutato?"},
        {"key":"thought_dump.empty","kind":"thought_dump","title":"Pensiero libero","text":"Scrivi tutto quello che hai in testa, anche in disordine. Non devi risolverlo adesso."},
        {"key":"gratitude.three","kind":"gratitude","title":"Tre cose","text":"Tre cose belle di oggi, anche piccole."},
        {"key":"values.direction","kind":"values","title":"Cosa voglio","text":"Che cosa vuoi in questo periodo? Qual è il primo passo, anche piccolo?"},
        {"key":"evening.close","kind":"evening","title":"Prima di dormire","text":"Che cosa rimandi a domani? C'è un pensiero che vuoi lasciare qui?"},
        {"key":"breathing.box","kind":"breathing","title":"Respira contando fino a 4","text":"Inspira 4, trattieni 4, espira 4, trattieni 4. Se gira la testa, fermati e respira normale."},
        {"key":"breathing.long_exhale","kind":"breathing","title":"Butta fuori l'aria piano","text":"Inspira dal naso, espira più a lungo di quanto hai inspirato. Qualche minuto, senza forzare."},
        {"key":"pause.ground","kind":"pause","title":"Guardati intorno","text":"Nomina 5 cose che vedi, 4 che tocchi, 3 che senti, 2 odori, 1 sapore. Poi un bicchiere d'acqua."},
        {"key":"pause.walk","kind":"pause","title":"Pausa in movimento","text":"Dieci minuti fuori, con il telefono in tasca."}
    ])
}

fn checkin(conn: &Connection, date: &str) -> CoreResult<Value> {
    Ok(rows(
        conn,
        "SELECT * FROM mind_checkins WHERE date = ?1",
        [date],
    )?
    .into_iter()
    .next()
    .unwrap_or(Value::Null))
}

fn plan(conn: &Connection) -> CoreResult<Value> {
    Ok(rows(conn, "SELECT * FROM mind_plan WHERE id = 1", [])?
        .into_iter()
        .next()
        .unwrap_or_else(|| {
            json!({"id":1,"early_signals":"","what_helps":"","what_to_avoid":"",
                   "first_steps":"","evening_routine":"","updated_at":null})
        }))
}

fn contacts(conn: &Connection) -> CoreResult<Value> {
    Ok(json!(rows(
        conn,
        "SELECT * FROM mind_contacts ORDER BY sort, name",
        []
    )?))
}

/// Trend descrittivi: medie e conteggi, mai un punteggio unico né un giudizio.
fn trends(conn: &Connection, days: i64) -> CoreResult<Value> {
    let days = days.clamp(7, 92);
    let series = rows(
        conn,
        "SELECT date, stress, energy, mood, sleep, mental_load FROM mind_checkins
         WHERE date > date('now', 'localtime', ?1) ORDER BY date",
        [format!("-{days} days")],
    )?;
    let avg = |k: &str| -> Value {
        let vals: Vec<f64> = series.iter().filter_map(|r| r[k].as_f64()).collect();
        if vals.is_empty() {
            Value::Null
        } else {
            json!((vals.iter().sum::<f64>() / vals.len() as f64 * 10.0).round() / 10.0)
        }
    };
    let counts = rows(
        conn,
        "SELECT kind, COUNT(*) AS n, COALESCE(SUM(minutes),0) AS minutes FROM mind_entries
         WHERE date > date('now', 'localtime', ?1) GROUP BY kind ORDER BY kind",
        [format!("-{days} days")],
    )?;
    Ok(json!({
        "days": days,
        "checkins": series.len(),
        "series": series,
        "averages": {
            "stress": avg("stress"), "energy": avg("energy"), "mood": avg("mood"),
            "sleep": avg("sleep"), "mental_load": avg("mental_load")
        },
        "practices": counts,
        "note": "Medie descrittive delle tue risposte 1-5. Nessun punteggio di benessere."
    }))
}

/// Il tempo preso per sé fra due giorni: per ogni giorno con almeno una voce, i minuti di meditazione, respiro e pausa, quante
/// volte ci si è fermati e quante si è scritto. Una pausa senza minuti conta come momento, non come tempo. Conta e basta: nessuna serie,
/// nessun confronto, nessun testo.
fn time(conn: &Connection, from: &str, to: &str) -> CoreResult<Value> {
    if !valid_date(from) || !valid_date(to) || from > to {
        return Err(CoreError::arg("from"));
    }
    let days = rows(
        conn,
        "SELECT date, COALESCE(SUM(CASE WHEN kind IN ('breathing','pause') THEN minutes END), 0) AS minutes,
                SUM(kind IN ('breathing','pause')) AS pauses, SUM(kind NOT IN ('breathing','pause')) AS written
         FROM mind_entries WHERE date BETWEEN ?1 AND ?2 GROUP BY date ORDER BY date",
        (from, to),
    )?;
    let sum = |k: &str| days.iter().filter_map(|d| d[k].as_i64()).sum::<i64>();
    let (minutes, pauses, written) = (sum("minutes"), sum("pauses"), sum("written"));
    Ok(json!({ "from": from, "to": to, "minutes": minutes, "pauses": pauses, "written": written, "moments": pauses + written, "active_days": days.len(), "days": days }))
}

/// I sette giorni, da lunedì, della settimana di `date`: `done` dove c'è un check-in, un testo, una meditazione o una pausa.
/// Le ore di sonno e le riflessioni dell'IA da sole non bastano: non le ha fatte la persona. Nessun conteggio.
fn week(conn: &Connection, date: &str) -> CoreResult<Vec<Value>> {
    use chrono::Datelike;
    let day = chrono::NaiveDate::parse_from_str(date, "%Y-%m-%d").map_err(|_| CoreError::arg("date"))?;
    let monday = day - chrono::Duration::days(day.weekday().num_days_from_monday() as i64);
    let days: Vec<String> = (0..7).map(|n| (monday + chrono::Duration::days(n)).format("%Y-%m-%d").to_string()).collect();
    let on: std::collections::HashSet<String> = rows(
        conn,
        "SELECT date FROM mind_checkins WHERE date BETWEEN ?1 AND ?2 UNION SELECT date FROM mind_entries WHERE date BETWEEN ?1 AND ?2",
        (&days[0], &days[6]),
    )?
    .iter()
    .filter_map(|r| r["date"].as_str().map(String::from))
    .collect();
    Ok(days.iter().map(|d| json!({ "date": d, "done": on.contains(d) })).collect())
}

/// `entries.list` con `q`: tutte le parole, in qualunque ordine, senza badare a maiuscole e accenti, nel testo, nel titolo e nella nota
/// del check-in. Il confronto si fa qui perché quello di SQLite conosce solo le lettere senza accento. Torna la pagina chiesta e il totale.
fn search(conn: &Connection, q: &str, filter: (Option<String>, Option<String>, Option<String>), limit: i64, offset: i64) -> CoreResult<Value> {
    let q = crate::catalog::norm(q);
    let words: Vec<&str> = q.split_whitespace().collect();
    let mut found = rows(
        conn,
        "SELECT * FROM (SELECT id, kind, at, date, title, body, prompt, minutes, completed FROM mind_entries
           UNION ALL SELECT NULL, 'checkin', created_at, date, NULL, note, NULL, NULL, 1 FROM mind_checkins WHERE note IS NOT NULL)
         WHERE (?1 IS NULL OR kind = ?1) AND (?2 IS NULL OR date >= ?2) AND (?3 IS NULL OR date <= ?3)
         ORDER BY date DESC, at DESC, id DESC",
        filter,
    )?;
    found.retain(|r| {
        let text = crate::catalog::norm(&format!("{} {}", r["title"].as_str().unwrap_or(""), r["body"].as_str().unwrap_or("")));
        !words.is_empty() && words.iter().all(|w| text.contains(w))
    });
    let total = found.len();
    let page: Vec<Value> = found.into_iter().skip(offset as usize).take(limit as usize).collect();
    Ok(json!({ "entries": page, "total": total }))
}

fn overview(conn: &Connection, date: &str) -> CoreResult<Value> {
    let entries = rows(
        conn,
        "SELECT * FROM mind_entries WHERE date = ?1 ORDER BY at DESC",
        [date],
    )?;
    let recent = rows(
        conn,
        "SELECT id, kind, at, date, title, substr(body,1,140) AS excerpt, minutes, completed
         FROM mind_entries ORDER BY at DESC LIMIT 20",
        [],
    )?;
    Ok(json!({
        "date": date,
        "checkin": checkin(conn, date)?,
        "today_entries": entries,
        "week": week(conn, date)?,
        "recent": recent,
        "prompts": prompts(),
        // Piano, segnali e contatti non stanno in overview: via MCP restano fuori (WITHHELD).
        "trends": trends(conn, 28)?,
        "links": {
            "today": "Il check-in compare in Oggi come riga descrittiva, senza giudizio.",
            "training": "Energia e pensieri per la testa possono suggerire una seduta più leggera: decide la persona.",
            "nutrition": "Stress e come hai dormito accanto a pasti regolari, senza correlazioni cliniche.",
            "health": "Contatti e appuntamenti restano in Salute; qui solo il piano personale."
        }
    }))
}

/// Ogni comando è atomico; `preview:true` valida e risponde senza salvare.
fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    let preview = a["preview"].as_bool() == Some(true);
    conn.execute_batch("SAVEPOINT psyche")?;
    let result = dispatch(conn, cmd, a);
    match result {
        Ok(mut v) => {
            if preview {
                conn.execute_batch("ROLLBACK TO psyche; RELEASE psyche")?;
                if let Some(o) = v.as_object_mut() {
                    o.insert("preview".into(), json!(true));
                }
            } else {
                conn.execute_batch("RELEASE psyche")?;
            }
            Ok(v)
        }
        Err(e) => {
            let _ = conn.execute_batch("ROLLBACK TO psyche; RELEASE psyche");
            Err(e)
        }
    }
}

fn dispatch(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        "overview" => {
            let date = opt_s(a, "date").unwrap_or_else(today);
            if !valid_date(&date) {
                return Err(CoreError::arg("date"));
            }
            overview(conn, &date)
        }
        "prompts" => Ok(json!({ "prompts": prompts() })),
        "checkin.get" => {
            let date = opt_s(a, "date").unwrap_or_else(today);
            if !valid_date(&date) {
                return Err(CoreError::arg("date"));
            }
            Ok(json!({ "checkin": checkin(conn, &date)? }))
        }
        "checkin.save" => {
            let date = opt_s(a, "date").unwrap_or_else(today);
            if !valid_date(&date) {
                return Err(CoreError::arg("date"));
            }
            let a = &keep(a, &checkin(conn, &date)?, &["stress", "energy", "mood", "sleep", "mental_load", "note", "tags"]);
            let (stress, energy, mood, sleep, load) = (
                scale(a, "stress")?,
                scale(a, "energy")?,
                scale(a, "mood")?,
                scale(a, "sleep")?,
                scale(a, "mental_load")?,
            );
            if stress.is_none()
                && energy.is_none()
                && mood.is_none()
                && sleep.is_none()
                && load.is_none()
                && filled(a, "note").is_none()
            {
                return Err(CoreError::arg("checkin"));
            }
            let t = now();
            conn.execute(
                "INSERT INTO mind_checkins (date,stress,energy,mood,sleep,mental_load,note,tags,created_at,updated_at)
                 VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?10,?9)
                 ON CONFLICT(date) DO UPDATE SET stress=excluded.stress, energy=excluded.energy,
                   mood=excluded.mood, sleep=excluded.sleep, mental_load=excluded.mental_load,
                   note=excluded.note, tags=excluded.tags, updated_at=excluded.updated_at",
                (date.clone(), stress, energy, mood, sleep, load, filled(a, "note"), filled(a, "tags"), &t,
                 // `at`: chi annulla un'eliminazione rimette anche l'ora in cui era stato scritto.
                 filled(a, "at").unwrap_or_else(|| t.clone())),
            )?;
            Ok(json!({ "checkin": checkin(conn, &date)? }))
        }
        "checkin.list" => {
            let limit = opt_i(a, "limit").unwrap_or(30).clamp(1, 92);
            let (from, to) = range(a)?;
            Ok(json!({ "checkins": rows(conn,
                "SELECT * FROM mind_checkins WHERE (?1 IS NULL OR date >= ?1) AND (?2 IS NULL OR date <= ?2) ORDER BY date DESC LIMIT ?3", (from, to, limit))? }))
        }
        "checkin.delete" => {
            let date = s(a, "date")?;
            let n = conn.execute("DELETE FROM mind_checkins WHERE date = ?1", [date])?;
            if n == 0 {
                return Err(CoreError::not_found("check-in"));
            }
            Ok(json!({ "deleted": true, "date": date }))
        }
        // `offset` continua l'elenco oltre le 200 voci; `q` cerca (vedi `search`).
        "entries.list" => {
            let offset = opt_i(a, "offset").unwrap_or(0).max(0);
            let limit = opt_i(a, "limit").unwrap_or(50).clamp(1, 200);
            let (from, to) = range(a)?;
            let kind = opt_s(a, "kind");
            if kind.as_deref().is_some_and(|k| !KINDS.contains(&k)) {
                return Err(CoreError::arg("kind"));
            }
            if let Some(q) = filled(a, "q") {
                return search(conn, &q, (kind, from, to), limit, offset);
            }
            Ok(json!({ "entries": rows(conn,
                "SELECT * FROM mind_entries WHERE (?1 IS NULL OR kind = ?1) AND (?2 IS NULL OR date >= ?2) AND (?3 IS NULL OR date <= ?3)
                 ORDER BY at DESC, id DESC LIMIT ?4 OFFSET ?5", (kind, from, to, limit, offset))? }))
        }
        "entries.get" => Ok(json!({ "entry": row(conn,
            "SELECT * FROM mind_entries WHERE id = ?1", [i(a, "id")?], "voce del Diario")? })),
        "entries.save" => {
            let old = match opt_i(a, "id") {
                Some(id) => row(conn, "SELECT * FROM mind_entries WHERE id = ?1", [id], "voce del Diario")?,
                None => Value::Null,
            };
            let mut a = keep(a, &old, &["kind", "at", "date", "title", "body", "prompt", "minutes", "tags"]);
            if a["completed"].is_null() {
                a["completed"] = json!(old["completed"] == 1);
            }
            let a = &a;
            let k = kind(a)?;
            let body = opt_s(a, "body").unwrap_or_default();
            let minutes = opt_i(a, "minutes");
            if body.trim().is_empty() && minutes.is_none() {
                return Err(CoreError::arg("body"));
            }
            if let Some(m) = minutes {
                if !(0..=600).contains(&m) {
                    return Err(CoreError::arg("minutes"));
                }
            }
            let at = opt_s(a, "at").unwrap_or_else(now);
            let date = opt_s(a, "date").unwrap_or_else(|| at.chars().take(10).collect());
            if !valid_date(&date) {
                return Err(CoreError::arg("date"));
            }
            let completed = a["completed"].as_bool().unwrap_or(false) as i64;
            let t = now();
            let id = match opt_i(a, "id") {
                Some(id) => {
                    let n = conn.execute(
                        "UPDATE mind_entries SET kind=?2, at=?3, date=?4, title=?5, body=?6, prompt=?7,
                         minutes=?8, completed=?9, tags=?10, updated_at=?11 WHERE id=?1",
                        (id, k, at, date, opt_s(a, "title"), body, opt_s(a, "prompt"),
                         minutes, completed, opt_s(a, "tags"), t),
                    )?;
                    if n == 0 {
                        return Err(CoreError::not_found("voce del Diario"));
                    }
                    id
                }
                None => {
                    conn.execute(
                        "INSERT INTO mind_entries (kind,at,date,title,body,prompt,minutes,completed,tags,created_at,updated_at)
                         VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?10)",
                        (k, at, date, opt_s(a, "title"), body, opt_s(a, "prompt"),
                         minutes, completed, opt_s(a, "tags"), t),
                    )?;
                    conn.last_insert_rowid()
                }
            };
            Ok(json!({ "entry": row(conn, "SELECT * FROM mind_entries WHERE id = ?1", [id], "voce del Diario")? }))
        }
        "entries.delete" => {
            let id = i(a, "id")?;
            let n = conn.execute("DELETE FROM mind_entries WHERE id = ?1", [id])?;
            if n == 0 {
                return Err(CoreError::not_found("voce del Diario"));
            }
            Ok(json!({ "deleted": true, "id": id }))
        }
        "plan.get" => Ok(json!({ "plan": plan(conn)?, "contacts": contacts(conn)? })),
        "plan.save" => {
            let t = now();
            conn.execute(
                "INSERT INTO mind_plan (id,early_signals,what_helps,what_to_avoid,first_steps,evening_routine,updated_at)
                 VALUES (1,?1,?2,?3,?4,?5,?6)
                 ON CONFLICT(id) DO UPDATE SET early_signals=excluded.early_signals,
                   what_helps=excluded.what_helps, what_to_avoid=excluded.what_to_avoid,
                   first_steps=excluded.first_steps, evening_routine=excluded.evening_routine,
                   updated_at=excluded.updated_at",
                (
                    opt_s(a, "early_signals").unwrap_or_default(),
                    opt_s(a, "what_helps").unwrap_or_default(),
                    opt_s(a, "what_to_avoid").unwrap_or_default(),
                    opt_s(a, "first_steps").unwrap_or_default(),
                    opt_s(a, "evening_routine").unwrap_or_default(),
                    t,
                ),
            )?;
            Ok(json!({ "plan": plan(conn)? }))
        }
        "contacts.list" => Ok(json!({ "contacts": contacts(conn)? })),
        "contacts.save" => {
            let name = s(a, "name")?.trim().to_string();
            if name.is_empty() {
                return Err(CoreError::arg("name"));
            }
            let id = match opt_i(a, "id") {
                Some(id) => {
                    let n = conn.execute(
                        "UPDATE mind_contacts SET name=?2, role=?3, phone=?4, note=?5, sort=?6 WHERE id=?1",
                        (id, name, opt_s(a, "role"), opt_s(a, "phone"), opt_s(a, "note"),
                         opt_i(a, "sort").unwrap_or(0)),
                    )?;
                    if n == 0 {
                        return Err(CoreError::not_found("contatto"));
                    }
                    id
                }
                None => {
                    conn.execute(
                        "INSERT INTO mind_contacts (name,role,phone,note,sort,created_at) VALUES (?1,?2,?3,?4,?5,?6)",
                        (name, opt_s(a, "role"), opt_s(a, "phone"), opt_s(a, "note"),
                         opt_i(a, "sort").unwrap_or(0), now()),
                    )?;
                    conn.last_insert_rowid()
                }
            };
            Ok(json!({ "contact": row(conn, "SELECT * FROM mind_contacts WHERE id = ?1", [id], "contatto")? }))
        }
        "contacts.delete" => {
            let id = i(a, "id")?;
            let n = conn.execute("DELETE FROM mind_contacts WHERE id = ?1", [id])?;
            if n == 0 {
                return Err(CoreError::not_found("contatto"));
            }
            Ok(json!({ "deleted": true, "id": id }))
        }
        "time" => time(conn, s(a, "from")?, s(a, "to")?),
        "trends" => trends(conn, opt_i(a, "days").unwrap_or(28)),
        _ => Err(CoreError::new(
            "unknown_command",
            format!("Comando sconosciuto: mind.{cmd}"),
        )),
    }
}

fn summary(conn: &Connection, date: &str) -> CoreResult<Value> {
    let c = checkin(conn, date)?;
    let done = rows(
        conn,
        "SELECT kind, COUNT(*) AS n FROM mind_entries WHERE date = ?1 GROUP BY kind",
        [date],
    )?;
    Ok(json!({
        "date": date,
        "checkin_done": !c.is_null(),
        "checkin": c,
        "practices_today": done,
        "label": if c.is_null() { "Check-in del Diario da fare, quando vuoi" } else { "Check-in del Diario registrato" }
    }))
}

fn seed_demo(conn: &Connection) -> CoreResult<()> {
    let t = now();
    let d = today();
    conn.execute(
        "INSERT OR IGNORE INTO mind_checkins (date,stress,energy,mood,sleep,mental_load,note,tags,created_at,updated_at)
         VALUES (?1,3,3,4,3,3,'Giornata inventata di prova','demo',?2,?2)",
        (d.clone(), t.clone()),
    )?;
    conn.execute(
        "INSERT INTO mind_entries (kind,at,date,title,body,prompt,minutes,completed,tags,created_at,updated_at)
         VALUES ('gratitude',?1,?2,'Tre cose','Esempio inventato: una passeggiata, un messaggio, cena tranquilla.','gratitude.three',NULL,1,'demo',?1,?1)",
        (t.clone(), d),
    )?;
    conn.execute(
        "INSERT OR IGNORE INTO mind_plan (id,early_signals,what_helps,what_to_avoid,first_steps,evening_routine,updated_at)
         VALUES (1,'Esempio: sonno leggero e pensieri che girano','Passeggiata, scrivere, chiamare una persona fidata','Decidere tutto la sera tardi','Respiro lento, scarico pensieri, messaggio a un contatto','Doccia, telefono lontano, tre righe di chiusura',?1)",
        [t],
    )?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::dispatch;

    fn conn() -> Connection {
        crate::store::open(":memory:").unwrap()
    }

    #[test]
    fn checkin_is_descriptive_and_upserts_by_day() {
        let c = conn();
        let v = dispatch(&c, "mind.checkin.save", &json!({
            "date":"2026-12-16","stress":4,"energy":2,"mood":3,"sleep":2,"mental_load":5,
            "note":"Caso inventato"})).unwrap();
        assert_eq!(v["checkin"]["stress"], 4);
        let v = dispatch(&c, "mind.checkin.save", &json!({
            "date":"2026-12-16","stress":3,"energy":3,"mood":4,"sleep":3,"mental_load":3})).unwrap();
        assert_eq!(v["checkin"]["stress"], 3);
        let list = dispatch(&c, "mind.checkin.list", &json!({})).unwrap();
        assert_eq!(list["checkins"].as_array().unwrap().len(), 1);
        assert!(dispatch(&c, "mind.checkin.save",
            &json!({"date":"2026-12-16","stress":9})).is_err());
    }

    #[test]
    fn time_for_yourself_counts_moments_and_never_texts() {
        let c = conn();
        for e in [
            json!({"kind":"pause","date":"2026-12-14","body":"","minutes":4,"completed":true}),
            json!({"kind":"breathing","date":"2026-12-14","body":"","minutes":5,"completed":true}),
            json!({"kind":"journal","date":"2026-12-14","body":"Testo inventato riservato"}),
            json!({"kind":"pause","date":"2026-12-16","body":"Pausa inventata senza minuti"}),
            json!({"kind":"gratitude","date":"2026-12-20","body":"Voce inventata"}),
            json!({"kind":"journal","date":"2026-12-21","body":"Fuori dal periodo"}),
        ] {
            dispatch(&c, "mind.entries.save", &e).unwrap();
        }
        let t = dispatch(&c, "mind.time", &json!({"from":"2026-12-14","to":"2026-12-20"})).unwrap();
        assert_eq!((t["minutes"].as_i64(), t["pauses"].as_i64(), t["written"].as_i64(), t["moments"].as_i64(), t["active_days"].as_i64()), (Some(9), Some(3), Some(2), Some(5), Some(3)));
        assert_eq!(t["days"][1], json!({"date":"2026-12-16","minutes":0,"pauses":1,"written":0}), "senza minuti è un momento, non tempo");
        assert!(!t.to_string().contains("inventat"), "conta e basta: nessun testo esce da qui");
        let none = dispatch(&c, "mind.time", &json!({"from":"2026-01-01","to":"2026-01-31"})).unwrap();
        assert_eq!((none["minutes"].as_i64(), none["moments"].as_i64(), none["active_days"].as_i64()), (Some(0), Some(0), Some(0)));
        for bad in [json!({"from":"2026-12-20","to":"2026-12-14"}), json!({"from":"ieri","to":"2026-12-14"}), json!({"from":"2026-12-14"})] {
            assert!(dispatch(&c, "mind.time", &bad).is_err());
        }
    }

    #[test]
    fn journal_breathing_plan_contacts_and_preview() {
        let c = conn();
        let p = dispatch(&c, "mind.entries.save", &json!({
            "kind":"journal","date":"2026-12-16","body":"Anteprima inventata","preview":true})).unwrap();
        assert_eq!(p["preview"], true);
        let list = dispatch(&c, "mind.entries.list", &json!({})).unwrap();
        assert_eq!(list["entries"].as_array().unwrap().len(), 0);

        dispatch(&c, "mind.entries.save", &json!({
            "kind":"thought_dump","date":"2026-12-16","body":"Pensieri inventati in elenco"})).unwrap();
        dispatch(&c, "mind.entries.save", &json!({
            "kind":"breathing","date":"2026-12-16","body":"","minutes":5,"completed":true,
            "prompt":"breathing.long_exhale"})).unwrap();
        dispatch(&c, "mind.plan.save", &json!({
            "early_signals":"Segnali inventati","what_helps":"Passeggiata",
            "first_steps":"Scrivere e chiamare","evening_routine":"Tre righe"})).unwrap();
        dispatch(&c, "mind.contacts.save", &json!({
            "name":"Persona Inventata","role":"Amica","phone":"+390000000000"})).unwrap();
        let o = dispatch(&c, "mind.overview", &json!({"date":"2026-12-16"})).unwrap();
        assert_eq!(o["today_entries"].as_array().unwrap().len(), 2);
        assert!(o.get("contacts").is_none() && o.get("plan").is_none(), "piano e contatti non passano da overview");
        let p = dispatch(&c, "mind.plan.get", &json!({})).unwrap();
        assert_eq!(p["contacts"].as_array().unwrap().len(), 1);
        assert!(o["prompts"].as_array().unwrap().len() >= 8);
        let t = dispatch(&c, "mind.trends", &json!({"days":28})).unwrap();
        assert!(t.get("score").is_none());
    }

    #[test]
    fn delete_and_demo_seed() {
        let c = conn();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        let o = dispatch(&c, "mind.overview", &json!({})).unwrap();
        assert!(!o["checkin"].is_null());
        let id = o["today_entries"][0]["id"].as_i64().unwrap();
        dispatch(&c, "mind.entries.delete", &json!({"id":id})).unwrap();
        assert!(dispatch(&c, "mind.entries.get", &json!({"id":id})).is_err());
    }

    /// Chi corregge un solo valore non cancella gli altri; `null` invece svuota.
    #[test]
    fn saving_one_value_keeps_the_others() {
        let c = conn();
        let call = |cmd: &str, a: Value| dispatch(&c, cmd, &a).unwrap();
        call("mind.checkin.save", json!({"date":"2026-12-16","stress":4,"energy":2,"note":"caso inventato","tags":"prova"}));
        let v = call("mind.checkin.save", json!({"date":"2026-12-16","mood":3}));
        assert_eq!((&v["checkin"]["stress"], &v["checkin"]["mood"], &v["checkin"]["note"]), (&json!(4), &json!(3), &json!("caso inventato")));
        let v = call("mind.checkin.save", json!({"date":"2026-12-16","stress":null,"note":""}));
        assert_eq!((&v["checkin"]["stress"], &v["checkin"]["energy"], &v["checkin"]["note"]), (&Value::Null, &json!(2), &Value::Null));
        assert!(dispatch(&c, "mind.checkin.save", &json!({"date":"2026-12-17","note":" "})).is_err());

        let e = call("mind.entries.save", json!({"kind":"journal","at":"2026-12-10T08:00:00","title":"Titolo","body":"testo inventato","prompt":"journal.free"}))["entry"].clone();
        let v = call("mind.entries.save", json!({"id":e["id"],"body":"testo corretto"}))["entry"].clone();
        assert_eq!((&v["body"], &v["at"], &v["date"], &v["title"], &v["prompt"]), (&json!("testo corretto"), &e["at"], &e["date"], &e["title"], &e["prompt"]));
    }

    #[test]
    fn lists_respect_the_dates() {
        let c = conn();
        for d in ["2026-12-01", "2026-12-05", "2026-12-09"] {
            dispatch(&c, "mind.checkin.save", &json!({"date":d,"stress":3})).unwrap();
            dispatch(&c, "mind.entries.save", &json!({"kind":"journal","date":d,"body":"inventato"})).unwrap();
        }
        let a = json!({"from":"2026-12-04","to":"2026-12-06"});
        assert_eq!(dispatch(&c, "mind.checkin.list", &a).unwrap()["checkins"].as_array().unwrap().len(), 1);
        assert_eq!(dispatch(&c, "mind.entries.list", &a).unwrap()["entries"].as_array().unwrap().len(), 1);
        assert!(dispatch(&c, "mind.entries.list", &json!({"from":"ieri"})).is_err());
    }

    /// Il Diario si rilegge tutto: oltre le 200 voci si continua, e un giorno solo le dà sempre tutte.
    #[test]
    fn every_entry_can_be_reached() {
        let c = conn();
        for n in 0..450 {
            dispatch(&c, "mind.entries.save", &json!({"kind":"journal","at":"2026-12-05T10:00:00","body":format!("riga inventata {n}")})).unwrap();
        }
        let mut seen = std::collections::HashSet::new();
        for offset in [0, 200, 400] {
            for e in dispatch(&c, "mind.entries.list", &json!({"limit":200,"offset":offset})).unwrap()["entries"].as_array().unwrap() {
                assert!(seen.insert(e["id"].as_i64().unwrap()), "voce ripetuta fra due pagine");
            }
        }
        assert_eq!(seen.len(), 450);
        assert_eq!(dispatch(&c, "mind.overview", &json!({"date":"2026-12-05"})).unwrap()["today_entries"].as_array().unwrap().len(), 450);
        let r = dispatch(&c, "mind.entries.list", &json!({"q":"INVENTATA","limit":200,"offset":400})).unwrap();
        assert_eq!((r["total"].as_i64(), r["entries"].as_array().unwrap().len()), (Some(450), 50));
    }

    #[test]
    fn search_ignores_case_accents_and_wildcards() {
        let c = conn();
        let add = |at: &str, body: &str| dispatch(&c, "mind.entries.save", &json!({"kind":"thought_dump","at":at,"body":body})).unwrap();
        add("2026-12-03T08:00:00", "È stata una sera più lenta, perché pioveva");
        add("2026-12-04T08:00:00", "Dormito al 100% tranquillo");
        dispatch(&c, "mind.checkin.save", &json!({"date":"2026-12-05","mood":4,"note":"Sera lenta anche oggi"})).unwrap();
        let find = |q: &str| -> Vec<String> {
            dispatch(&c, "mind.entries.list", &json!({"q":q})).unwrap()["entries"].as_array().unwrap().iter().map(|e| e["date"].as_str().unwrap().to_string()).collect()
        };
        assert_eq!(find("LENTA sera"), ["2026-12-05", "2026-12-03"], "anche la nota del check-in, dal più recente");
        assert_eq!(find("perche"), ["2026-12-03"]);
        assert_eq!(find("PIÙ"), ["2026-12-03"]);
        assert!(find("%").is_empty() && find("_").is_empty() && find("assente").is_empty());
        let one = dispatch(&c, "mind.entries.list", &json!({"q":"sera","from":"2026-12-04"})).unwrap();
        assert_eq!((one["total"].as_i64(), one["entries"][0]["kind"].as_str()), (Some(1), Some("checkin")));
        assert_eq!(dispatch(&c, "mind.entries.list", &json!({})).unwrap()["entries"].as_array().unwrap().len(), 2, "senza ricerca solo gli scritti, come prima");
    }

    #[test]
    fn the_week_marks_what_the_person_did_not_sleep_alone() {
        let c = conn();
        dispatch(&c, "mind.checkin.save", &json!({"date":"2026-12-21","mood":3})).unwrap();
        dispatch(&c, "mind.entries.save", &json!({"kind":"journal","date":"2026-12-24","body":"inventato"})).unwrap();
        dispatch(&c, "sleep.save", &json!({"date":"2026-12-27","minutes":400})).unwrap();
        dispatch(&c, "mind.entries.save", &json!({"kind":"journal","date":"2026-12-28","body":"settimana dopo"})).unwrap();
        for d in ["2026-12-21", "2026-12-26", "2026-12-27"] {
            let w = dispatch(&c, "mind.overview", &json!({"date":d})).unwrap()["week"].clone();
            let done: Vec<bool> = w.as_array().unwrap().iter().map(|x| x["done"].as_bool().unwrap()).collect();
            assert_eq!((w[0]["date"].as_str(), done), (Some("2026-12-21"), vec![true, false, false, true, false, false, false]), "{d}");
        }
    }

    #[test]
    fn an_undone_checkin_keeps_its_time() {
        let c = conn();
        let v = dispatch(&c, "mind.checkin.save", &json!({"date":"2026-12-16","mood":3,"at":"2026-12-16T09:10:00"})).unwrap();
        assert_eq!(v["checkin"]["created_at"], "2026-12-16T09:10:00");
        let v = dispatch(&c, "mind.checkin.save", &json!({"date":"2026-12-16","mood":4,"at":"2026-12-16T20:00:00"})).unwrap();
        assert_eq!((&v["checkin"]["created_at"], &v["checkin"]["mood"]), (&json!("2026-12-16T09:10:00"), &json!(4)), "correggere non cambia quando è nato");
    }
}
