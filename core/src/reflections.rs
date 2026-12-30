//! Rileggere il Diario con la propria IA. L'IA cerca negli scritti (`mind.entries.list` con `q`), riporta le parole della
//! persona con la data e chiede se valgono ancora. Se la persona vuole, ciò che ne esce si salva qui: a parte, segnato come scritto
//! con l'IA, collegato alle voci da cui nasce. Gli scritti non cambiano mai.
//!
//! Il collegamento cade se la voce viene eliminata: non resta copia delle sue parole.

use crate::store::{i, opt_i, opt_s, row, rows, s};
use crate::{Area, CoreError, CoreResult};
use rusqlite::Connection;
use serde_json::{json, Value};

pub const AREA: Area = Area {
    name: "reflections",
    // Il nome `mind_` le mette sotto consensi e permessi del Diario.
    migrations: &["CREATE TABLE mind_reflections (id INTEGER PRIMARY KEY, at TEXT NOT NULL, date TEXT NOT NULL, text TEXT NOT NULL, client TEXT, updated_at TEXT);
        CREATE TABLE mind_reflection_refs (id INTEGER PRIMARY KEY, reflection_id INTEGER NOT NULL REFERENCES mind_reflections(id) ON DELETE CASCADE,
            entry_id INTEGER NOT NULL REFERENCES mind_entries(id) ON DELETE CASCADE);
        CREATE INDEX mind_reflection_refs_of ON mind_reflection_refs(reflection_id);"],
    tables: &["mind_reflections", "mind_reflection_refs"],
    handle,
    summary: |_, _| Ok(Value::Null),
    seed_demo: |_| Ok(()),
};

fn with_entries(conn: &Connection, mut r: Value) -> CoreResult<Value> {
    r["entries"] = json!(rows(conn, "SELECT e.id, e.kind, e.at, e.date, e.title, e.body FROM mind_reflection_refs f JOIN mind_entries e ON e.id = f.entry_id
        WHERE f.reflection_id = ?1 ORDER BY e.at, e.id", [r["id"].as_i64()])?);
    Ok(r)
}

/// `save {text, entry_ids: [..], preview?}`: serve almeno una voce esistente. L'anteprima riporta le voci intere: si vede da dove nasce.
fn save(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let text = s(a, "text")?.trim();
    if text.is_empty() || text.chars().count() > 20_000 {
        return Err(CoreError::arg("text"));
    }
    let mut ids: Vec<i64> = a["entry_ids"].as_array().ok_or_else(|| CoreError::arg("entry_ids"))?.iter().map(|x| x.as_i64().ok_or_else(|| CoreError::arg("entry_ids"))).collect::<CoreResult<_>>()?;
    ids.sort_unstable();
    ids.dedup();
    if ids.is_empty() || ids.len() > 50 {
        return Err(CoreError::new("invalid_argument", "Una riflessione nasce da almeno una voce del Diario."));
    }
    let entries = ids.iter().map(|id| row(conn, "SELECT id, kind, at, date, title, body FROM mind_entries WHERE id = ?1", [id], "voce del Diario")).collect::<CoreResult<Vec<_>>>()?;
    if a["preview"] == true {
        return Ok(json!({ "preview": true, "text": text, "entries": entries }));
    }
    let now = opt_s(a, "at").filter(|x| chrono::NaiveDateTime::parse_from_str(x, "%Y-%m-%dT%H:%M:%S").is_ok()).unwrap_or_else(|| chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string());
    let tx = conn.unchecked_transaction()?;
    tx.execute("INSERT INTO mind_reflections (at, date, text, client, updated_at) VALUES (?1, ?2, ?3, ?4, ?1)", (&now, &now[..10], text, opt_s(a, "client")))?;
    let id = tx.last_insert_rowid();
    for e in &ids {
        tx.execute("INSERT INTO mind_reflection_refs (reflection_id, entry_id) VALUES (?1, ?2)", (id, e))?;
    }
    tx.commit()?;
    get(conn, id)
}

fn get(conn: &Connection, id: i64) -> CoreResult<Value> {
    with_entries(conn, row(conn, "SELECT * FROM mind_reflections WHERE id = ?1", [id], "riflessione")?)
}

fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        "save" => save(conn, a),
        "get" => get(conn, i(a, "id")?),
        "list" => Ok(json!(rows(conn, "SELECT * FROM mind_reflections WHERE (?1 IS NULL OR date >= ?1) AND (?2 IS NULL OR date <= ?2) ORDER BY at DESC, id DESC LIMIT ?3",
                (opt_s(a, "from"), opt_s(a, "to"), opt_i(a, "limit").unwrap_or(50).clamp(1, 200)))?
            .into_iter().map(|r| with_entries(conn, r)).collect::<CoreResult<Vec<_>>>()?)),
        "delete" => Ok(json!({ "deleted": conn.execute("DELETE FROM mind_reflections WHERE id = ?1", [i(a, "id")?])? > 0 })),
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: reflections.{cmd}"))),
    }
}

#[cfg(test)]
mod tests {
    use crate::{dispatch, store};
    use serde_json::{json, Value};

    #[test]
    fn a_reflection_points_to_the_writings_and_never_changes_them() {
        let c = store::open(":memory:").unwrap();
        let call = |cmd: &str, a: Value| dispatch(&c, cmd, &a);
        let write = |at: &str, body: &str| call("mind.entries.save", json!({ "kind": "thought_dump", "at": at, "body": body })).unwrap()["entry"]["id"].as_i64().unwrap();
        let (x, y) = (write("2026-03-02T09:00:00", "Voglio più tempo, caso inventato"), write("2026-12-20T09:00:00", "Di nuovo poco tempo, caso inventato"));
        let before = call("mind.entries.list", json!({})).unwrap();
        // L'anteprima non scrive e mostra le voci con la data.
        let p = call("reflections.save", json!({ "text": "Il tempo torna spesso.", "entry_ids": [y, x, x], "preview": true })).unwrap();
        assert_eq!((p["entries"].as_array().unwrap().len(), call("reflections.list", json!({})).unwrap()), (2, json!([])));
        let r = call("reflections.save", json!({ "text": " Il tempo torna spesso. ", "entry_ids": [y, x], "client": "Prova" })).unwrap();
        assert_eq!((&r["text"], &r["client"], &r["entries"][0]["date"]), (&json!("Il tempo torna spesso."), &json!("Prova"), &json!("2026-03-02")));
        assert_eq!(call("mind.entries.list", json!({})).unwrap(), before, "gli scritti non cambiano");
        // Niente riflessioni senza origine o su voci che non esistono.
        for bad in [json!([]), json!([999]), json!(["x"]), Value::Null] {
            assert!(call("reflections.save", json!({ "text": "x", "entry_ids": bad })).is_err());
        }
        // Eliminata la voce, cade il collegamento e non resta copia delle parole.
        call("mind.entries.delete", json!({ "id": x })).unwrap();
        let r = call("reflections.get", json!({ "id": r["id"] })).unwrap();
        assert!(r["entries"].as_array().unwrap().len() == 1 && !r.to_string().contains("Voglio più tempo"));
        call("reflections.delete", json!({ "id": r["id"] })).unwrap();
        assert_eq!(call("mind.entries.list", json!({})).unwrap()["entries"].as_array().unwrap().len(), 1);
    }

    #[test]
    fn reflections_follow_the_journal_permission() {
        for t in ["mind_reflections", "mind_reflection_refs"] {
            assert!(crate::sync::mind_tables().contains(&t));
        }
    }
}
