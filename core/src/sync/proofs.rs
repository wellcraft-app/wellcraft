//! Prove dei consensi: la casella conserva che cosa la persona ha accettato o tolto, quando e su quale testo
//! (la sua impronta). Nessun dato di Salute. Partono solo se la casella dice di conservarle: quella di casa non lo fa.
//!
//! Si rimandano tutte ogni volta che qualcosa cambia: sono poche, e l'id globale della scelta evita i doppioni.

use super::*;
use sha2::{Digest, Sha256};

/// Che cosa la casella ha già, solo di questo dispositivo: le impostazioni `sync.` non viaggiano.
const SENT: &str = "sync.proofs";

/// → `{mark, choices: [{id, purpose, granted, at, version, text}], body}` (`body` è ciò che si manda), o `null` se non c'è nulla di nuovo.
pub(super) fn pending(conn: &Connection) -> CoreResult<Value> {
    if is_server(conn)? {
        return Ok(Value::Null);
    }
    let list = rows(conn, "SELECT gid, purpose, granted, at, version, text_hash FROM privacy_choices
        WHERE gid IS NOT NULL AND length(text_hash) = 64 AND gid NOT IN (SELECT gid FROM _sync_local WHERE tbl = 'privacy_choices') ORDER BY gid", [])?;
    if list.is_empty() {
        return Ok(Value::Null);
    }
    // Su una casella nuova si ricomincia.
    let mut h = Sha256::new();
    h.update(link::load(conn)?.relay.unwrap_or_default().as_bytes());
    for r in &list {
        h.update(format!("\n{}", r["gid"].as_str().unwrap_or("")).as_bytes());
    }
    let mark: String = h.finalize().iter().map(|b| format!("{b:02x}")).collect();
    let sent: Option<String> = conn.query_row("SELECT value FROM settings WHERE key = ?1", [SENT], |r| r.get(0)).optional()?;
    if sent.as_deref() == Some(mark.as_str()) {
        return Ok(Value::Null);
    }
    let choices: Vec<Value> = list
        .iter()
        .map(|r| json!({ "id": r["gid"], "purpose": r["purpose"], "granted": r["granted"] == 1, "at": r["at"], "version": r["version"], "text": r["text_hash"] }))
        .collect();
    let body = json!({ "v": 1, "choices": choices }).to_string();
    Ok(json!({ "mark": mark, "choices": choices, "body": body }))
}

pub(super) fn sent(conn: &Connection, mark: &str) -> CoreResult<Value> {
    conn.execute("INSERT INTO settings (key, value) VALUES (?1, ?2) ON CONFLICT(key) DO UPDATE SET value = ?2", (SENT, mark))?;
    Ok(json!({}))
}

/// Non ferma mai lo scambio, né una revoca: se non riesce si riprova al giro dopo.
pub(super) fn deliver(db: net::Db, relay: &str, token: &str) {
    let Ok(p) = db("sync.net.proofs", &json!({})) else { return };
    let Some(body) = p["body"].as_str() else { return };
    if post(relay, token, body).is_ok() {
        let _ = db("sync.net.proofs_sent", &json!({ "mark": p["mark"] }));
    }
}

/// `sync.relay.proofs {relay, token, body}`: l'ultima consegna, quando si scollega o si cancella tutto. Senza archivio.
pub fn send(args: &Value) -> CoreResult<Value> {
    post(crate::store::s(args, "relay")?, crate::store::s(args, "token")?, crate::store::s(args, "body")?)?;
    Ok(json!({}))
}

fn post(relay: &str, token: &str, body: &str) -> CoreResult<()> {
    let r = net::request(relay, "POST", "/v1/consents", token, body.as_bytes())?;
    if r.status != 200 {
        return Err(net::relay_error(&r, "La casella non ha preso la prova dei permessi"));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn consent_proofs_go_once_and_again_after_a_change() {
        let c = crate::store::open(":memory:").unwrap();
        let set = |p: &str, on: bool| dispatch(&c, "privacy.set", &json!({ "purpose": p, "granted": on })).unwrap();
        assert!(pending(&c).unwrap().is_null());
        set("notice", true);
        set("daily", true);
        let p = pending(&c).unwrap();
        let list = p["choices"].as_array().unwrap();
        assert_eq!(list.len(), 2);
        let x = list.iter().find(|x| x["purpose"] == "daily").unwrap();
        assert_eq!((x["purpose"].as_str(), x["granted"].as_bool(), x["version"].as_i64()), (Some("daily"), Some(true), Some(crate::privacy::VERSION)));
        assert!(!x["id"].as_str().unwrap().is_empty() && x["text"].as_str().unwrap().len() == 64);
        let mut fields: Vec<&str> = x.as_object().unwrap().keys().map(String::as_str).collect();
        fields.sort();
        assert_eq!(fields, ["at", "granted", "id", "purpose", "text", "version"]);
        sent(&c, p["mark"].as_str().unwrap()).unwrap();
        assert!(pending(&c).unwrap().is_null());
        set("daily", false);
        let p = pending(&c).unwrap();
        assert_eq!(p["choices"].as_array().unwrap().len(), 3);
        assert!(p["choices"].as_array().unwrap().iter().any(|x| x["granted"] == false));
        // Dal server dell'IA non parte nulla.
        c.execute("INSERT INTO settings (key, value) VALUES ('sync.server', 'true')", []).unwrap();
        assert!(pending(&c).unwrap().is_null());
    }

    /// Senza rete la prova non si segna come consegnata.
    #[test]
    fn a_proof_not_delivered_stays_pending() {
        let c = crate::store::open(":memory:").unwrap();
        dispatch(&c, "privacy.set", &json!({ "purpose": "notice", "granted": true })).unwrap();
        let marked = std::cell::Cell::new(false);
        let db = |cmd: &str, _: &Value| {
            marked.set(marked.get() || cmd == "sync.net.proofs_sent");
            pending(&c)
        };
        deliver(&db, "http://127.0.0.1:1", "prova");
        assert!(!marked.get() && !pending(&c).unwrap().is_null());
    }
}
