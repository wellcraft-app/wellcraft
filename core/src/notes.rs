//! La nota veloce: una frase scritta o dettata al volo, che poi la persona, da sola o con la sua IA,
//! trasforma in registrazioni. Il testo originale resta sempre com'è stato scritto.
//!
//! - `quick_notes`: note di Allenamento, di Nutrizione o senza area («Decidi dopo»). Viaggiano come pasti e allenamenti.
//! - Le note di Salute stanno in `journal`, insieme alle altre note di Salute: stessi consensi, stessi filtri, un posto solo.
//!   `sorted` lì è vuoto per le note di prima, che non sono da riordinare.
//! - Il Pensiero libero del Diario non passa di qui: è una voce di `mind_entries`.
//!
//! Gli id di queste note hanno una lettera davanti: `n12` in `quick_notes`, `s12` in `journal`.

use crate::store::{opt_s, rows, s};
use crate::{Area, CoreError, CoreResult};
use rusqlite::{Connection, OptionalExtension};
use serde_json::{json, Value};

pub const AREA: Area = Area {
    name: "notes",
    migrations: &["CREATE TABLE quick_notes (id INTEGER PRIMARY KEY, text TEXT NOT NULL, area TEXT, at TEXT NOT NULL, device TEXT,
        sorted TEXT NOT NULL DEFAULT 'open', refs TEXT, sorted_at TEXT);"],
    tables: &["quick_notes"],
    handle,
    summary: |_, _| Ok(Value::Null),
    seed_demo: |_| Ok(()),
};

const AREAS: [&str; 3] = ["training", "nutrition", "health"];
/// Le due tabelle come una sola. Le note di Salute scritte prima (senza `sorted`) non sono note veloci.
const ALL: &str = "SELECT 'n' || id AS id, text, area, at, device, sorted, refs, sorted_at FROM quick_notes
    UNION ALL SELECT 's' || id, text, 'health', at, device, sorted, refs, sorted_at FROM journal WHERE sorted IS NOT NULL";

fn now() -> String {
    chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string()
}

fn text(a: &Value) -> CoreResult<String> {
    let t = s(a, "text")?.trim().to_string();
    if t.is_empty() {
        return Err(CoreError::new("invalid_argument", "Scrivi qualcosa nella nota."));
    }
    Ok(t)
}

fn area(a: &Value) -> CoreResult<Option<String>> {
    match opt_s(a, "area") {
        Some(x) if !AREAS.contains(&x.as_str()) => Err(CoreError::arg("area")),
        x => Ok(x),
    }
}

/// `n12` → (`quick_notes`, 12).
fn place(id: &str) -> CoreResult<(&'static str, i64)> {
    let table = match id.chars().next() {
        Some('n') => "quick_notes",
        Some('s') => "journal",
        _ => return Err(CoreError::arg("id")),
    };
    Ok((table, id[1..].parse().map_err(|_| CoreError::arg("id"))?))
}

/// Le aree che chi chiama può vedere. Le aggiunge il server dell'IA (mai il client): dall'app manca, e si vede tutto.
/// Una nota senza area può parlare di tutte e tre: serve poterle leggere tutte.
fn visible(note: &Value, a: &Value) -> bool {
    let Some(open) = a["allowed_areas"].as_array() else { return true };
    match note["area"].as_str() {
        Some(x) => open.iter().any(|o| o == x),
        None => AREAS.iter().all(|x| open.iter().any(|o| o == x)),
    }
}

fn get(conn: &Connection, id: &str, a: &Value) -> CoreResult<Value> {
    place(id)?;
    let found = rows(conn, &format!("SELECT * FROM ({ALL}) WHERE id = ?1"), [id])?.into_iter().map(shaped).find(|n| visible(n, a));
    found.ok_or_else(|| CoreError::not_found("nota"))
}

fn shaped(mut n: Value) -> Value {
    n["refs"] = n["refs"].as_str().and_then(|r| serde_json::from_str(r).ok()).unwrap_or_else(|| json!([]));
    n
}

fn insert(conn: &Connection, area: Option<&str>, text: &str, at: &str, device: Option<&str>) -> CoreResult<String> {
    Ok(if area == Some("health") {
        conn.execute("INSERT INTO journal (at, text, device, sorted) VALUES (?1, ?2, ?3, 'open')", (at, text, device))?;
        format!("s{}", conn.last_insert_rowid())
    } else {
        conn.execute("INSERT INTO quick_notes (text, area, at, device) VALUES (?1, ?2, ?3, ?4)", (text, area, at, device))?;
        format!("n{}", conn.last_insert_rowid())
    })
}

/// Cambia testo o area. Passare a Salute (o tornare indietro) sposta la riga nella tabella giusta: di Salute non resta niente di qua.
fn update(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let id = s(a, "id")?;
    let old = get(conn, &id, a)?;
    let text = if a["text"].is_null() { old["text"].as_str().unwrap_or("").to_string() } else { text(a)? };
    let to = if a.get("area").is_some() { area(a)? } else { old["area"].as_str().map(String::from) };
    let (table, n) = place(&id)?;
    let moves = (to.as_deref() == Some("health")) != (table == "journal");
    if !moves {
        if table == "journal" {
            conn.execute("UPDATE journal SET text = ?1 WHERE id = ?2", (&text, n))?;
        } else {
            conn.execute("UPDATE quick_notes SET text = ?1, area = ?2 WHERE id = ?3", (&text, &to, n))?;
        }
        return get(conn, &id, &Value::Null);
    }
    let tx = crate::store::begin(conn)?;
    let new = insert(conn, to.as_deref(), &text, old["at"].as_str().unwrap_or(""), old["device"].as_str())?;
    let (into, m) = place(&new)?;
    conn.execute(
        &format!("UPDATE {into} SET sorted = ?1, refs = ?2, sorted_at = ?3 WHERE id = ?4"),
        (old["sorted"].as_str(), old["refs"].as_array().filter(|r| !r.is_empty()).map(|_| old["refs"].to_string()), old["sorted_at"].as_str(), m),
    )?;
    conn.execute(&format!("DELETE FROM {table} WHERE id = ?1"), [n])?;
    tx.commit()?;
    get(conn, &new, &Value::Null)
}

/// Segna una nota come riordinata, con le registrazioni che ne sono nate. Ripetere il comando non cambia niente.
fn sort(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let id = s(a, "id")?;
    let note = get(conn, &id, a)?;
    if note["sorted"] == "done" {
        return Ok(json!({ "note": note, "already": true }));
    }
    let refs: Vec<String> = match &a["refs"] {
        Value::Null => vec![],
        Value::Array(l) if l.len() <= 50 => l.iter().map(|x| x.as_str().map(|t| t.trim().chars().take(200).collect::<String>()).filter(|t| !t.is_empty()).ok_or_else(|| CoreError::arg("refs"))).collect::<CoreResult<_>>()?,
        _ => return Err(CoreError::arg("refs")),
    };
    if a["preview"] == true {
        return Ok(json!({ "note": note, "refs": refs, "preview": true }));
    }
    let (table, n) = place(&id)?;
    conn.execute(&format!("UPDATE {table} SET sorted = 'done', refs = ?1, sorted_at = ?2 WHERE id = ?3"), (json!(refs).to_string(), now(), n))?;
    Ok(json!({ "note": get(conn, &id, &Value::Null)?, "already": false }))
}

/// - `save {text, area?, at?, device?}` → la nota.
/// - `update {id, text?, area?}`: `area` presente e nulla vuol dire «Decidi dopo».
/// - `list {sorted?: "open"|"done", area?, limit?}` → {notes, open}. Le più recenti prima; `open` conta quelle da riordinare.
/// - `sort {id, refs?, preview?}`, `reopen {id}`, `delete {id}`.
fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        "save" => {
            let (text, area) = (text(a)?, area(a)?);
            let at = opt_s(a, "at").unwrap_or_else(now);
            if chrono::NaiveDateTime::parse_from_str(&at, "%Y-%m-%dT%H:%M:%S").is_err() {
                return Err(CoreError::new("invalid_argument", "La data o l'ora della nota non è valida."));
            }
            let id = insert(conn, area.as_deref(), &text, &at, opt_s(a, "device").as_deref())?;
            get(conn, &id, &Value::Null)
        }
        "update" => update(conn, a),
        "list" => {
            // Nella versione pubblica le note di Salute di chi viene dall'app completa non si elencano: restano nell'archivio.
            let mut list: Vec<Value> = rows(conn, &format!("SELECT * FROM ({ALL}) ORDER BY at DESC, id DESC"), [])?.into_iter().map(shaped).filter(|n| visible(n, a) && !(cfg!(feature = "store") && n["area"] == "health")).collect();
            let open = list.iter().filter(|n| n["sorted"] == "open").count();
            if let Some(x) = opt_s(a, "sorted") {
                list.retain(|n| n["sorted"] == x.as_str());
            }
            if let Some(x) = opt_s(a, "area") {
                list.retain(|n| n["area"] == x.as_str());
            }
            list.truncate(a["limit"].as_u64().unwrap_or(200).min(1000) as usize);
            Ok(json!({ "notes": list, "open": open }))
        }
        "sort" => sort(conn, a),
        "reopen" => {
            let id = s(a, "id")?;
            get(conn, &id, a)?;
            let (table, n) = place(&id)?;
            conn.execute(&format!("UPDATE {table} SET sorted = 'open', refs = NULL, sorted_at = NULL WHERE id = ?1"), [n])?;
            get(conn, &id, &Value::Null)
        }
        "delete" => {
            let id = s(a, "id")?;
            let (table, n) = place(&id)?;
            let gone: Option<i64> = conn.query_row(&format!("DELETE FROM {table} WHERE id = ?1 RETURNING id"), [n], |r| r.get(0)).optional()?;
            gone.map(|_| json!({ "deleted": true })).ok_or_else(|| CoreError::not_found("nota"))
        }
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: notes.{cmd}"))),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::dispatch;

    fn db() -> Connection {
        crate::store::open(":memory:").unwrap()
    }
    fn run(c: &Connection, cmd: &str, a: Value) -> Value {
        dispatch(c, cmd, &a).unwrap_or_else(|e| panic!("{cmd}: {}", e.message))
    }
    fn texts(v: &Value) -> Vec<&str> {
        v["notes"].as_array().unwrap().iter().map(|n| n["text"].as_str().unwrap()).collect()
    }

    #[test]
    fn a_note_is_saved_sorted_once_and_reopened() {
        let c = db();
        let n = run(&c, "notes.save", json!({ "text": "  panca 3 serie da 8 con 70 kg ", "area": "training", "device": "Mac" }));
        assert_eq!((n["text"].as_str(), n["area"].as_str(), n["sorted"].as_str()), (Some("panca 3 serie da 8 con 70 kg"), Some("training"), Some("open")));
        run(&c, "notes.save", json!({ "text": "comprare il pane" }));
        assert_eq!(run(&c, "notes.list", json!({}))["open"], 2);
        let id = &n["id"];
        assert_eq!(run(&c, "notes.sort", json!({ "id": id, "refs": ["Panca, 3 serie"], "preview": true }))["preview"], true);
        assert_eq!(run(&c, "notes.list", json!({}))["open"], 2, "l'anteprima non cambia niente");
        assert_eq!(run(&c, "notes.sort", json!({ "id": id, "refs": ["Panca, 3 serie"] }))["already"], false);
        let again = run(&c, "notes.sort", json!({ "id": id, "refs": ["Un'altra cosa"] }));
        assert_eq!((&again["already"], &again["note"]["refs"]), (&json!(true), &json!(["Panca, 3 serie"])), "ripetere non aggiunge");
        assert_eq!(run(&c, "notes.list", json!({ "sorted": "open" }))["notes"].as_array().unwrap().len(), 1);
        assert_eq!(run(&c, "notes.reopen", json!({ "id": id }))["sorted"], "open");
        for bad in [json!({ "text": "   " }), json!({ "text": "x", "area": "mind" }), json!({ "text": "x", "at": "ieri" })] {
            assert!(dispatch(&c, "notes.save", &bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn a_health_note_lives_with_the_health_notes_and_leaves_nothing_behind() {
        let c = db();
        run(&c, "health.journal.save", json!({ "text": "nota di prima" }));
        assert_eq!(run(&c, "notes.list", json!({}))["open"], 0, "le note già scritte non sono da riordinare");
        let n = run(&c, "notes.save", json!({ "text": "pressione 121 su 79", "at": "2026-12-26T08:00:00" }));
        let moved = run(&c, "notes.update", json!({ "id": n["id"], "area": "health" }));
        assert_eq!((moved["area"].as_str(), moved["at"].as_str()), (Some("health"), Some("2026-12-26T08:00:00")));
        let left: i64 = c.query_row("SELECT COUNT(*) FROM quick_notes", [], |r| r.get(0)).unwrap();
        assert_eq!(left, 0);
        assert_eq!(run(&c, "health.journal.list", json!({})).as_array().unwrap().len(), 2);
        let back = run(&c, "notes.update", json!({ "id": moved["id"], "area": null }));
        assert!(back["area"].is_null());
        assert_eq!(run(&c, "health.journal.list", json!({})).as_array().unwrap().len(), 1);
    }

    #[test]
    fn the_ai_sees_only_the_notes_of_open_areas() {
        let c = db();
        for (t, a) in [("a", json!("training")), ("n", json!("nutrition")), ("s", json!("health")), ("?", Value::Null)] {
            run(&c, "notes.save", json!({ "text": t, "area": a, "at": "2026-12-26T08:00:00" }));
        }
        let see = |areas: &[&str]| { let v = run(&c, "notes.list", json!({ "allowed_areas": areas })); let mut t: Vec<String> = texts(&v).iter().map(|x| x.to_string()).collect(); t.sort(); (t.join(""), v["open"].as_i64().unwrap()) };
        assert_eq!(see(&[]), ("".into(), 0));
        assert_eq!(see(&["training"]), ("a".into(), 1));
        assert_eq!(see(&["training", "nutrition"]), ("an".into(), 2), "senza area può parlare di Salute");
        // La versione pubblica non elenca quella di Salute.
        let all = if cfg!(feature = "store") { ("?an", 3) } else { ("?ans", 4) };
        assert_eq!(see(&["training", "nutrition", "health"]), (all.0.into(), all.1));
        let s: String = c.query_row("SELECT 's' || id FROM journal", [], |r| r.get(0)).unwrap();
        assert_eq!(dispatch(&c, "notes.sort", &json!({ "id": s, "allowed_areas": ["training"] })).unwrap_err().code, "not_found");
    }

    #[test]
    fn a_deleted_note_comes_back() {
        let c = db();
        let n = run(&c, "notes.save", json!({ "text": "corsa di 5 km", "area": "training" }));
        let gone = run(&c, "trash.delete", json!({ "cmd": "notes.delete", "args": { "id": n["id"] }, "client": "", "preview": false }));
        assert!(texts(&run(&c, "notes.list", json!({}))).is_empty());
        run(&c, "trash.restore", json!({ "id": gone["trash_id"] }));
        assert_eq!(texts(&run(&c, "notes.list", json!({}))), ["corsa di 5 km"]);
        let h = run(&c, "notes.save", json!({ "text": "mal di testa", "area": "health" }));
        let gone = run(&c, "trash.delete", json!({ "cmd": "notes.delete", "args": { "id": h["id"] }, "client": "", "preview": false }));
        let (t, ht): (i64, i64) = c.query_row("SELECT (SELECT COUNT(*) FROM trash WHERE content LIKE '%mal di testa%'), (SELECT COUNT(*) FROM health_trash WHERE content LIKE '%mal di testa%')", [], |r| Ok((r.get(0)?, r.get(1)?))).unwrap();
        assert_eq!((t, ht), (0, 1), "una nota di Salute resta fra i dati di Salute anche nel cestino");
        run(&c, "trash.restore", json!({ "id": gone["trash_id"] }));
        assert_eq!(c.query_row("SELECT COUNT(*) FROM journal WHERE text = 'mal di testa' AND sorted = 'open'", [], |r| r.get::<_, i64>(0)).unwrap(), 1);
    }
}
