//! La chiusura dell'account. La casella non cancella nulla: scrive un segno, `closing.json`, e da lì rifiuta gli
//! scambi. Chi amministra il server lo vede (`chiusure.sh`), spegne l'IA e cancella quando i giorni sono passati.
//!
//! - `POST /v1/close` (proprietario) → `{closing: {at, until}}`. Ripeterlo non fa ripartire i giorni.
//! - `DELETE /v1/close` (proprietario): ci ha ripensato. Si scambia di nuovo, ma resta `reopening.json`: l'IA non riparte
//!   finché il telefono non ha mandato tutto, perché intanto può aver tolto un consenso.
//! - `DELETE /v1/close?ready=1` (proprietario): mandato tutto. Lo fa da sé `sync.run`.
//!
//! Chi scambia riceve 423, mai 401: col 401 il server dell'IA si crede scollegato e cancella il suo archivio.
//! Solo sul server (`--consents`), non sulla casella ospitata dal Mac.

use super::*;

/// Quanti giorni per ripensarci. È l'unico posto: lo leggono anche l'app (`GET /v1/me`) e `chiusure.sh` (`closing-days`).
pub const DAYS: u64 = 7;

fn path(store: &Store) -> PathBuf {
    store.dir.join("closing.json")
}

/// Vale anche un segno che non si legge: nel dubbio non si scambia.
pub(super) fn pending(store: &Store) -> bool {
    store.keep_consents && fs::symlink_metadata(path(store)).is_ok()
}

/// Per l'app. Un segno che non si legge non ha date.
pub(super) fn state(store: &Store) -> Value {
    if !pending(store) {
        return Value::Null;
    }
    let at = fs::read_to_string(path(store)).ok().and_then(|t| serde_json::from_str::<Value>(&t).ok()).and_then(|v| v["at"].as_u64());
    json!({ "at": at, "until": at.map(|a| a + DAYS * 86_400), "now": now() })
}

pub(super) fn now() -> u64 {
    SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}

/// Chi chiudesse adesso, fino a quando potrebbe riaprire.
pub(super) fn until_if_now() -> u64 {
    now() + DAYS * 86_400
}

fn waiting(store: &Store) -> PathBuf {
    store.dir.join("reopening.json")
}

/// Riaperto, e il telefono non ha ancora mandato tutto.
pub(super) fn reopening(store: &Store) -> bool {
    store.keep_consents && !pending(store) && fs::symlink_metadata(waiting(store)).is_ok()
}

fn gone(p: &Path) -> io::Result<()> {
    match fs::remove_file(p) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(()),
        r => r,
    }
}

/// Ciò che si può fare lo stesso: vedere, ripensarci, cancellare, consegnare le prove dei consensi.
pub(super) fn allowed(req: &Req, parts: &[&str], me: &Device) -> bool {
    matches!((req.method.as_str(), parts), ("GET", ["v1", "me"]) | (_, ["v1", "close"]))
        || me.owner && (req.method == "DELETE" || matches!((req.method.as_str(), parts), ("POST", ["v1", "consents"])))
}

pub(super) fn refused() -> Resp {
    err(423, "closing", "l'account è in chiusura. Si riapre dal telefono, in Impostazioni › Sincronizzazione")
}

pub(super) fn route(store: &Store, req: &Req) -> Resp {
    let _turn = store.consents.lock().unwrap();
    let done = match req.method.as_str() {
        "POST" if !pending(store) => {
            // `chiusure.sh` accetta solo questa forma, carattere per carattere.
            write_atomic(&path(store), format!("{{\"at\":{},\"v\":1}}\n", now()).as_bytes()).and_then(|_| gone(&waiting(store)))
        }
        "POST" => Ok(()),
        // Prima di tutto: uno scambio finito in ritardo non deve riaprire un account appena richiuso.
        "DELETE" if req.query.iter().any(|(k, _)| k == "ready") => gone(&waiting(store)),
        "DELETE" if pending(store) => fs::rename(path(store), waiting(store)),
        "DELETE" => Ok(()),
        _ => return err(404, "not_found", "Indirizzo sconosciuto"),
    };
    match done {
        Ok(()) => json_resp(200, json!({ "closing": state(store) })),
        Err(e) => err(503, "disk", &e.to_string()),
    }
}
