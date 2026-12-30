//! Le ore di sonno: un dato solo, del Diario. Lo si scrive a mano o si conferma la proposta fatta dal movimento
//! del telefono. Sul Mac si vede nel Diario e in Salute; segue consensi e permessi del Diario anche dove Salute è spenta.
//! Niente fasi, voti o consigli.
//!
//! Il sonno registrato prima fra le misure di Salute (`measurements`, a mano o da Apple Salute) resta lì: qui si legge soltanto,
//! per le notti che non hanno una riga propria. Se la tua IA non può leggere Salute, quelle righe non ci sono.

use crate::store::{opt_i, opt_s, rows, s};
use crate::{Area, CoreError, CoreResult};
use chrono::{NaiveDate, NaiveDateTime};
use rusqlite::Connection;
use serde_json::{json, Value};

pub const AREA: Area = Area {
    name: "sleep",
    // `date` è il giorno del risveglio. Il nome `mind_` la mette sotto consensi e permessi del Diario.
    migrations: &["CREATE TABLE mind_sleep (date TEXT PRIMARY KEY, start_at TEXT, end_at TEXT, minutes INTEGER NOT NULL, source TEXT NOT NULL DEFAULT 'manual', updated_at TEXT);"],
    tables: &["mind_sleep"],
    handle,
    summary: |_, _| Ok(Value::Null),
    seed_demo: |_| Ok(()),
};

fn time(a: &Value, k: &str) -> CoreResult<Option<NaiveDateTime>> {
    opt_s(a, k).map(|t| NaiveDateTime::parse_from_str(&t, "%Y-%m-%dT%H:%M:%S").map_err(|_| CoreError::arg(k))).transpose()
}

/// `save {date, minutes? | start_at+end_at, source?}`. Con inizio e fine i minuti si possono dare lo stesso: nella notte del
/// cambio dell'ora la differenza fra i due orari non è la durata.
fn save(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let date = s(a, "date")?;
    NaiveDate::parse_from_str(date, "%Y-%m-%d").map_err(|_| CoreError::arg("date"))?;
    let (start, end) = (time(a, "start_at")?, time(a, "end_at")?);
    if start.is_some() != end.is_some() || start.zip(end).is_some_and(|(x, y)| y <= x) {
        return Err(CoreError::new("invalid_argument", "L'ora del risveglio deve venire dopo l'inizio del sonno."));
    }
    let minutes = match (opt_i(a, "minutes"), start.zip(end)) {
        (Some(m), Some((x, y))) if (m - (y - x).num_minutes()).abs() > 61 => return Err(CoreError::arg("minutes")),
        (Some(m), _) => m,
        (None, Some((x, y))) => (y - x).num_minutes(),
        (None, None) => return Err(CoreError::arg("minutes")),
    };
    if !(1..=1440).contains(&minutes) {
        return Err(CoreError::new("invalid_argument", "Le ore di sonno vanno da pochi minuti a un giorno."));
    }
    let source = opt_s(a, "source").unwrap_or_else(|| "manual".into());
    if !["manual", "phone"].contains(&source.as_str()) {
        return Err(CoreError::arg("source"));
    }
    if a["preview"] != true {
        conn.execute("INSERT INTO mind_sleep (date, start_at, end_at, minutes, source, updated_at) VALUES (?1,?2,?3,?4,?5,?6)
            ON CONFLICT(date) DO UPDATE SET start_at = excluded.start_at, end_at = excluded.end_at, minutes = excluded.minutes, source = excluded.source, updated_at = excluded.updated_at",
            (date, opt_s(a, "start_at"), opt_s(a, "end_at"), minutes, &source, chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string()))?;
    }
    Ok(json!({ "date": date, "start_at": opt_s(a, "start_at"), "end_at": opt_s(a, "end_at"), "minutes": minutes, "source": source, "preview": a["preview"] == true }))
}

/// `list {from?, to?, limit?}`, dalla notte più recente. `source`: `manual`, `phone` o `health` (scritto prima fra le misure).
fn list(conn: &Connection, a: &Value) -> CoreResult<Vec<Value>> {
    let own = rows(conn, "SELECT date, start_at, end_at, minutes, source FROM mind_sleep", [])?;
    let had: std::collections::HashSet<String> = own.iter().filter_map(|r| r["date"].as_str().map(String::from)).collect();
    let mut out = own;
    // Una notte per giorno, l'ultima scritta. L'unità è libera: un'IA può aver scritto i minuti.
    #[cfg(not(feature = "store"))]
    out.extend(rows(conn, "SELECT day AS date, NULL AS start_at, NULL AS end_at, CAST(round(CASE WHEN lower(unit) IN ('min', 'minuti', 'minutes') THEN value ELSE value * 60 END) AS INTEGER) AS minutes,
            'health' AS source FROM (SELECT value, unit, substr(at, 1, 10) AS day, ROW_NUMBER() OVER (PARTITION BY substr(at, 1, 10) ORDER BY at DESC, id DESC) AS n
            FROM measurements WHERE kind = 'sleep') WHERE n = 1", [])?
        .into_iter().filter(|r| r["date"].as_str().is_some_and(|d| !had.contains(d)) && r["minutes"].as_i64().is_some_and(|m| m > 0)));
    let (from, to) = (opt_s(a, "from"), opt_s(a, "to"));
    out.retain(|r| { let d = r["date"].as_str().unwrap_or(""); from.as_deref().is_none_or(|f| d >= f) && to.as_deref().is_none_or(|t| d <= t) });
    out.sort_by(|x, y| y["date"].as_str().cmp(&x["date"].as_str()));
    out.truncate(opt_i(a, "limit").unwrap_or(90).clamp(1, 1000) as usize);
    Ok(out)
}

fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        "save" => save(conn, a),
        "list" => Ok(json!(list(conn, a)?)),
        "delete" => {
            let n = conn.execute("DELETE FROM mind_sleep WHERE date = ?1", [s(a, "date")?])?;
            Ok(json!({ "deleted": n > 0 }))
        }
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: sleep.{cmd}"))),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{dispatch, store};

    #[test]
    fn a_night_is_one_row_and_can_be_corrected() {
        let c = store::open(":memory:").unwrap();
        let go = |v: Value| dispatch(&c, "sleep.save", &v);
        assert_eq!(go(json!({ "date": "2026-12-26", "start_at": "2026-12-25T23:30:00", "end_at": "2026-12-26T07:00:00", "source": "phone", "preview": true })).unwrap()["minutes"], 450);
        assert_eq!(dispatch(&c, "sleep.list", &json!({})).unwrap(), json!([]), "l'anteprima non scrive");
        go(json!({ "date": "2026-12-26", "start_at": "2026-12-25T23:30:00", "end_at": "2026-12-26T07:00:00", "source": "phone" })).unwrap();
        go(json!({ "date": "2026-12-26", "minutes": 400 })).unwrap();
        let l = dispatch(&c, "sleep.list", &json!({})).unwrap();
        assert_eq!((l.as_array().unwrap().len(), &l[0]["minutes"], &l[0]["source"], &l[0]["start_at"]), (1, &json!(400), &json!("manual"), &Value::Null));
        // Il 25 ottobre 2026 si dorme un'ora in più di quanto dicano gli orari.
        assert_eq!(go(json!({ "date": "2026-10-25", "start_at": "2026-10-24T23:00:00", "end_at": "2026-10-25T07:00:00", "minutes": 540 })).unwrap()["minutes"], 540);
        for bad in [json!({ "date": "oggi", "minutes": 400 }), json!({ "date": "2026-12-26" }), json!({ "date": "2026-12-26", "minutes": 0 }), json!({ "date": "2026-12-26", "minutes": 2000 }),
            json!({ "date": "2026-12-26", "start_at": "2026-12-26T07:00:00", "end_at": "2026-12-25T23:00:00" }), json!({ "date": "2026-12-26", "start_at": "2026-12-25T23:00:00" }),
            json!({ "date": "2026-12-26", "start_at": "2026-12-25T23:00:00", "end_at": "2026-12-26T07:00:00", "minutes": 60 })] {
            assert_eq!(go(bad.clone()).unwrap_err().code, "invalid_argument", "{bad}");
        }
        assert_eq!(dispatch(&c, "sleep.delete", &json!({ "date": "2026-12-26" })).unwrap()["deleted"], true);
    }

    #[cfg(not(feature = "store"))]
    #[test]
    fn sleep_already_in_health_is_shown_once() {
        let c = store::open(":memory:").unwrap();
        for (at, v, unit) in [("2026-12-24T07:00:00", 7.5, "h"), ("2026-12-25T07:00:00", 420.0, "min"), ("2026-12-26T07:00:00", 6.0, "h")] {
            c.execute("INSERT INTO measurements (kind, value, unit, at) VALUES ('sleep', ?1, ?2, ?3)", (v, unit, at)).unwrap();
        }
        dispatch(&c, "sleep.save", &json!({ "date": "2026-12-26", "minutes": 380 })).unwrap();
        let l = dispatch(&c, "sleep.list", &json!({})).unwrap();
        let got: Vec<_> = l.as_array().unwrap().iter().map(|r| (r["date"].as_str().unwrap(), r["minutes"].as_i64().unwrap(), r["source"].as_str().unwrap())).collect();
        assert_eq!(got, [("2026-12-26", 380, "manual"), ("2026-12-25", 420, "health"), ("2026-12-24", 450, "health")]);
    }

    #[test]
    fn it_follows_the_journal_and_never_meals_or_health() {
        assert!(crate::sync::mind_tables().contains(&"mind_sleep"));
        assert!(!crate::sync::health_only_tables().contains(&"mind_sleep"));
    }
}
