//! La prova dei consensi: quale, dato o tolto, quando, su quale testo. Resta quando si cancellano blocchi e copia,
//! e fino a 12 mesi dopo la chiusura (la conserva `persona cancella`). Sta in `consents.jsonl`, una riga per scelta:
//! si aggiunge soltanto.
//!
//! - `POST /v1/consents {"v": 1, "choices": [{id, purpose, granted, at, version, text}]}` (proprietario) → `{saved, known}`.
//!   `text` è l'impronta del testo. Ripeterlo non fa doppioni: una scelta si riconosce da `id` e non si riscrive.
//!
//! Solo sul server (`--consents`): la casella ospitata dal Mac non le conserva, e `GET /v1/me` lo dice all'app.
//! Ogni campo ha una forma precisa e uno in più respinge tutto: qui un dato di salute non può entrare.

use super::*;

const MAX_LINES: usize = 5000;

fn all(s: &str, len: std::ops::RangeInclusive<usize>, ok: impl Fn(u8) -> bool) -> bool {
    len.contains(&s.len()) && s.bytes().all(ok)
}

/// La riga da conservare, o `None` se un campo non ha la forma giusta.
fn line(v: &Value, received: u64) -> Option<(String, String)> {
    let t = |k: &str| v[k].as_str().unwrap_or("");
    let (id, purpose, at, text) = (t("id"), t("purpose"), t("at"), t("text"));
    let good = v.as_object()?.len() == 6
        && all(id, 1..=64, |b| b.is_ascii_alphanumeric() || b == b'-')
        && all(purpose, 1..=24, |b| b.is_ascii_lowercase() || b == b'_')
        && all(at, 10..=40, |b| b.is_ascii_digit() || b"-:.+TZ ".contains(&b))
        && all(text, 64..=64, |b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b));
    let (granted, version) = (v["granted"].as_bool()?, v["version"].as_u64().filter(|n| *n < 100_000)?);
    good.then(|| (id.into(), json!({ "id": id, "purpose": purpose, "granted": granted, "at": at, "version": version, "text": text, "received": received }).to_string()))
}

pub(super) fn add(store: &Store, req: &Req) -> Resp {
    let Ok(v) = serde_json::from_slice::<Value>(&req.body) else { return err(400, "bad_json", "Corpo non valido") };
    if v["v"] != 1 {
        return err(400, "bad_version", "Versione non conosciuta");
    }
    let Some(items) = v["choices"].as_array() else { return err(400, "bad_json", "Manca «choices»") };
    let now = SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
    let Some(lines) = items.iter().map(|i| line(i, now)).collect::<Option<Vec<_>>>() else { return err(400, "bad_item", "Una scelta non è valida") };
    let _turn = store.consents.lock().unwrap();
    let path = store.dir.join("consents.jsonl");
    let old = match fs::read_to_string(&path) {
        Ok(t) => t,
        Err(e) if e.kind() == io::ErrorKind::NotFound => String::new(),
        Err(e) => return err(503, "disk", &e.to_string()),
    };
    let mut known: std::collections::BTreeSet<String> = old.lines().filter_map(|l| serde_json::from_str::<Value>(l).ok()?["id"].as_str().map(String::from)).collect();
    // Una riga rimasta a metà per un'interruzione non deve attaccarsi alla prossima.
    let mut text = if old.is_empty() || old.ends_with('\n') { String::new() } else { "\n".into() };
    let mut saved = 0;
    for (id, l) in lines {
        if known.insert(id) {
            text += &l;
            text.push('\n');
            saved += 1;
        }
    }
    if known.len() > MAX_LINES {
        return err(507, "full", "Troppe scelte conservate");
    }
    if saved > 0 {
        let done = fs::File::options().create(true).append(true).open(&path).and_then(|mut f| f.write_all(text.as_bytes()).and_then(|_| f.sync_all()));
        if let Err(e) = done {
            return err(503, "disk", &e.to_string());
        }
    }
    json_resp(200, json!({ "saved": saved, "known": known.len() }))
}
