//! Scambio con il cliente via file cifrato, senza server.
//!
//! - **Cifratura:** la stessa della sincronizzazione (`sync::seal`: XChaCha20-Poly1305, chiavi con HKDF).
//! - **La chiave non sta nel file e non sta nell'archivio.** La passa l'app a ogni chiamata (dal Portachiavi).
//!   Nel file c'è solo l'identificativo breve della chiave (`key_id`), che non la rivela.
//! - **Due direzioni, due gruppi:** `wcpro/1/plans` (cliente → professionista: piani scritti dall'IA del cliente)
//!   e `wcpro/1/reviews` (professionista → cliente: decisioni). Un file non si apre nella direzione sbagliata.
//! - **Cosa esce:** solo i campi elencati in `pack_reviews`/`pack_plans`. Note private, agenda, elenco dei clienti
//!   e profilo non sono mai nel pacchetto: il pacchetto non legge quelle tabelle.
//!
//! Formato del file di testo: `WCPRO1.` seguito dal blocco cifrato in base64 URL-safe.
//! Come la chiave arriva al cliente è una decisione di prodotto ancora aperta.

use crate::store::{opt_s, rows, s};
use crate::sync::seal::{self, GroupKey};
use crate::{CoreError, CoreResult};
use base64::{engine::general_purpose::URL_SAFE_NO_PAD as B64, Engine};
use rusqlite::Connection;
use serde_json::{json, Value};

const PREFIX: &str = "WCPRO1.";
const G_PLANS: &str = "wcpro/1/plans";
const G_REVIEWS: &str = "wcpro/1/reviews";
const MAX_FILE: usize = 4 * 1024 * 1024;

fn key_of(a: &Value) -> CoreResult<GroupKey> {
    GroupKey::parse(s(a, "key")?)
}

fn seal_file(key: &GroupKey, group: &str, payload: &Value) -> CoreResult<String> {
    let mut ctr = [0u8; 8];
    getrandom::getrandom(&mut ctr).map_err(|e| CoreError::new("random", format!("Numeri casuali non disponibili: {e}")))?;
    let block = seal::seal(key, group, u64::from_be_bytes(ctr), payload.to_string().as_bytes())?;
    Ok(format!("{PREFIX}{}", B64.encode(block)))
}

fn open_file(key: &GroupKey, group: &str, file: &str) -> CoreResult<Value> {
    if file.len() > MAX_FILE * 2 {
        return Err(CoreError::new("too_big", "Il file è troppo grande per essere un pacchetto di WellCraft."));
    }
    let body = file.trim().strip_prefix(PREFIX).ok_or_else(|| CoreError::new("bad_file", "Non è un file di scambio di WellCraft."))?;
    let block = B64.decode(body).map_err(|_| CoreError::new("bad_file", "Il file di scambio è danneggiato."))?;
    let plain = seal::open(key, group, &block).map_err(|e| {
        if e.code == "wrong_key" {
            CoreError::new("wrong_key", "La chiave non è quella di questo scambio.")
        } else if e.code == "auth_failed" {
            CoreError::new("auth_failed", "Il file è alterato o è diretto dall'altra parte: non lo apro.")
        } else {
            e
        }
    })?;
    Ok(serde_json::from_slice(&plain)?)
}

/// Identificativo breve della chiave scritto in un file (non la rivela). `None` se non è un file di scambio.
pub fn file_key_id(file: &str) -> Option<String> {
    let block = B64.decode(file.trim().strip_prefix(PREFIX)?).ok()?;
    if block.len() < seal::MIN_BLOCK {
        return None;
    }
    Some(block[6..14].iter().map(|b| format!("{b:02x}")).collect())
}

fn log(conn: &Connection, dir: &str, client: Option<i64>, summary: String) -> CoreResult<()> {
    conn.execute(
        "INSERT INTO pro_exchange_log (at, direction, client_id, summary) VALUES (?1,?2,?3,?4)",
        (crate::pro::now(), dir, client, summary),
    )?;
    Ok(())
}

pub(crate) fn run(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        // {} → { key, key_id }: la chiave va mostrata una volta e consegnata al cliente fuori dal file
        "exchange.make_key" => {
            let k = GroupKey::generate()?;
            Ok(json!({ "key": k.encode(), "key_id": k.id_hex() }))
        }
        // { key } → { key_id }
        "exchange.key_id" => Ok(json!({ "key_id": key_of(a)?.id_hex() })),
        // { file } → { key_id } per scegliere la chiave giusta prima di aprire
        "exchange.peek" => Ok(json!({ "key_id": file_key_id(s(a, "file")?) })),

        // LATO CLIENTE. { key!, plans!: [{ ref!, kind!, title!, body!, written_by!, written_at? }], from? } → { file, count }
        // Prepara i piani da far vedere al professionista. `preview` mostra cosa uscirebbe, senza cifrare.
        "exchange.pack_plans" => {
            let list = a["plans"].as_array().ok_or_else(|| CoreError::arg("plans"))?;
            if list.is_empty() || list.len() > 50 {
                return Err(CoreError::arg("plans"));
            }
            let mut out = Vec::new();
            for p in list {
                let kind = s(p, "kind")?;
                if !["training", "nutrition", "other"].contains(&kind) {
                    return Err(CoreError::arg("kind"));
                }
                out.push(json!({ "ref": s(p, "ref")?, "kind": kind, "title": s(p, "title")?, "body": s(p, "body")?,
                    "written_by": s(p, "written_by")?, "written_at": opt_s(p, "written_at") }));
            }
            let payload = json!({ "format": "wellcraft-pro-plans", "version": 1, "from": opt_s(a, "from"), "created_at": crate::pro::now(), "plans": out });
            let file = if a["preview"].as_bool() == Some(true) { Value::Null } else { json!(seal_file(&key_of(a)?, G_PLANS, &payload)?) };
            Ok(json!({ "file": file, "count": out.len(), "items": out }))
        }

        // LATO PROFESSIONISTA. { client_id!, key!, file! } → { added, skipped }. Un piano con lo stesso `ref` non si duplica.
        "exchange.import_plans" => {
            let client_id = crate::store::i(a, "client_id")?;
            crate::store::row(conn, "SELECT id FROM pro_clients WHERE id = ?1", [client_id], "cliente")?;
            let payload = open_file(&key_of(a)?, G_PLANS, s(a, "file")?)?;
            if payload["format"] != "wellcraft-pro-plans" {
                return Err(CoreError::new("bad_file", "Il file non contiene piani."));
            }
            let (mut added, mut skipped) = (0, 0);
            for p in payload["plans"].as_array().ok_or_else(|| CoreError::arg("plans"))? {
                let r = s(p, "ref")?;
                let have: i64 = conn.query_row("SELECT COUNT(*) FROM pro_plans WHERE client_id = ?1 AND ref = ?2", (client_id, r), |x| x.get(0))?;
                if have > 0 {
                    skipped += 1;
                    continue;
                }
                crate::pro::run_pub(conn, "plans.add", &json!({ "client_id": client_id, "kind": s(p, "kind")?, "title": s(p, "title")?,
                    "body": s(p, "body")?, "written_by": s(p, "written_by")?, "written_at": p["written_at"], "ref": r }))?;
                added += 1;
            }
            log(conn, "in", Some(client_id), format!("{added} piani ricevuti, {skipped} già presenti"))?;
            Ok(json!({ "added": added, "skipped": skipped }))
        }

        // LATO PROFESSIONISTA. { client_id!, key!, preview? } → { file, count, items }
        // Esce solo: ref, tipo, titolo, esito, chi, quando, messaggio, testo finale. Mai note, agenda o altri clienti.
        "exchange.pack_reviews" => {
            let client_id = crate::store::i(a, "client_id")?;
            crate::store::row(conn, "SELECT id FROM pro_clients WHERE id = ?1", [client_id], "cliente")?;
            let items: Vec<Value> = rows(
                conn,
                "SELECT ref, kind, title, review AS outcome, reviewed_by, reviewed_at, review_note AS note, body
                 FROM pro_plans WHERE client_id = ?1 AND ref IS NOT NULL AND review <> 'unreviewed' ORDER BY id",
                [client_id],
            )?;
            if items.is_empty() {
                return Err(CoreError::new("nothing_to_send", "Nessun piano di questo cliente è stato ancora validato."));
            }
            let preview = a["preview"].as_bool() == Some(true);
            let file = if preview {
                Value::Null
            } else {
                let payload = json!({ "format": "wellcraft-pro-reviews", "version": 1, "created_at": crate::pro::now(), "reviews": items });
                let f = seal_file(&key_of(a)?, G_REVIEWS, &payload)?;
                log(conn, "out", Some(client_id), format!("{} decisioni inviate", items.len()))?;
                json!(f)
            };
            Ok(json!({ "file": file, "count": items.len(), "items": items }))
        }

        // LATO CLIENTE. { key!, file! } → { saved, skipped }. Le decisioni vanno in `plan_validations` (dati della persona).
        "exchange.import_reviews" => {
            let payload = open_file(&key_of(a)?, G_REVIEWS, s(a, "file")?)?;
            if payload["format"] != "wellcraft-pro-reviews" {
                return Err(CoreError::new("bad_file", "Il file non contiene decisioni."));
            }
            let (mut saved, mut skipped) = (0, 0);
            for r in payload["reviews"].as_array().ok_or_else(|| CoreError::arg("reviews"))? {
                let outcome = s(r, "outcome")?;
                if !["approved", "corrected", "rejected"].contains(&outcome) {
                    return Err(CoreError::arg("outcome"));
                }
                let n = conn.execute(
                    "INSERT OR IGNORE INTO plan_validations (ref, kind, title, outcome, reviewed_by, reviewed_at, note, body, received_at)
                     VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9)",
                    (s(r, "ref")?, s(r, "kind")?, s(r, "title")?, outcome, s(r, "reviewed_by")?, s(r, "reviewed_at")?, opt_s(r, "note"), s(r, "body")?, crate::pro::now()),
                )?;
                if n == 1 { saved += 1 } else { skipped += 1 }
            }
            Ok(json!({ "saved": saved, "skipped": skipped }))
        }
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: pro.{cmd}"))),
    }
}

#[cfg(test)]
pub(crate) fn open_for_test(key: &str, group: &str, file: &str) -> Value {
    open_file(&GroupKey::parse(key).unwrap(), group, file).unwrap()
}
