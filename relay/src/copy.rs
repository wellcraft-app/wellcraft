//! La copia per recuperare i dati: una sola, di un proprietario, già cifrata dal suo telefono con una chiave
//! che qui non arriva mai. Sta in `copy/`: le parti `<gen>_<i>.part` e `manifest.json`, che dice qual è quella buona.
//!
//! - `GET /v1/copy` → `{gen, parts, at}`; `GET /v1/copy/{gen}/{i}`: la legge il proprietario, o chi ha il codice di recupero
//! - `PUT /v1/copy/{gen}/{i}` (proprietario): una parte. Non tocca la copia buona finché non arriva
//! - `POST /v1/copy {gen, parts, token}` (proprietario): da qui vale questa. `token` è l'impronta del token di recupero
//! - `DELETE /v1/copy` (proprietario)
//! - `POST /v1/copy/recover` (token di recupero): il posto del telefono perso passa a chi chiama, con un token nuovo;
//!   quello vecchio smette di valere
//!
//! Il token di recupero non è un dispositivo: non riceve blocchi e non ne trattiene.

use super::*;

const MAX_PARTS: usize = 128;

#[derive(Clone)]
struct Manifest {
    gen: String,
    parts: usize,
    fp: String,
    slot: String,
    at: i64,
}

fn hex(s: &str, len: usize) -> bool {
    s.len() == len && s.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}

impl Store {
    fn copy_dir(&self) -> PathBuf {
        self.dir.join("copy")
    }

    fn part(&self, gen: &str, i: usize) -> PathBuf {
        self.copy_dir().join(format!("{gen}_{i}.part"))
    }

    /// `None` se non c'è. Un manifesto illeggibile è un errore, non un'assenza: il telefono non deve crederla sparita.
    fn manifest(&self) -> io::Result<Option<Manifest>> {
        let text = match fs::read_to_string(self.copy_dir().join("manifest.json")) {
            Ok(t) => t,
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
            Err(e) => return Err(e),
        };
        let v: Value = serde_json::from_str(&text).map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e.to_string()))?;
        let t = |k: &str| v[k].as_str().unwrap_or("").to_string();
        let m = Manifest { gen: t("gen"), parts: v["parts"].as_u64().unwrap_or(0) as usize, fp: t("token"), slot: t("slot"), at: v["at"].as_i64().unwrap_or(0) };
        if !hex(&m.gen, 16) || !hex(&m.fp, 64) || m.parts == 0 {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "manifesto della copia non valido"));
        }
        Ok(Some(m))
    }

    /// Il posto che il token di recupero può riprendere.
    pub(super) fn copy_auth(&self, token: &str) -> bool {
        matches!(self.manifest(), Ok(Some(m)) if same_fp(&m.fp, &sha_hex(token)))
    }

    /// Toglie le parti per cui `keep` dice di no.
    fn sweep(&self, keep: impl Fn(&str) -> bool) -> io::Result<()> {
        let list = match fs::read_dir(self.copy_dir()) {
            Ok(l) => l,
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(()),
            Err(e) => return Err(e),
        };
        for e in list {
            let e = e?;
            let name = e.file_name().to_string_lossy().into_owned();
            if name != "manifest.json" && !keep(&name) {
                fs::remove_file(e.path())?;
            }
        }
        Ok(())
    }

    /// Toglie la copia: prima il manifesto, così una cancellazione a metà non lascia una copia che sembra buona.
    fn erase_copy(&self) -> io::Result<bool> {
        let there = match fs::remove_file(self.copy_dir().join("manifest.json")) {
            Ok(()) => true,
            Err(e) if e.kind() == io::ErrorKind::NotFound => false,
            Err(e) => return Err(e),
        };
        self.sweep(|_| false)?;
        Ok(there)
    }

    fn copy_bytes(&self, except: &Path) -> u64 {
        fs::read_dir(self.copy_dir()).into_iter().flatten().flatten().filter(|e| e.path() != except).filter_map(|e| e.metadata().ok()).map(|m| m.len()).sum()
    }

    /// Il posto `slot` passa a un token nuovo. Riparte dal primo blocco che c'è: il telefono nuovo non ne ha visto nessuno.
    fn reseat(&self, slot: &str) -> io::Result<(String, u64)> {
        let mut st = self.st.lock().unwrap();
        let token = new_token()?;
        let before = st.devices.clone();
        st.devices.retain(|d| d.label != slot);
        st.devices.push(Device { label: slot.into(), fp: sha_hex(&token), next: None, until: None, owner: true, acked: 0 });
        if let Err(e) = self.save(&st) {
            st.devices = before;
            return Err(e);
        }
        // I blocchi del telefono perso che gli altri devono ancora ricevere restano: i nuovi si numerano dopo.
        let next = st.blocks.values().filter(|b| b.slot == slot).map(|b| b.n + 1).max().unwrap_or(0);
        drop(st);
        self.arrived.notify_all();
        Ok((token, next))
    }
}

fn disk(e: io::Error) -> Resp {
    err(503, "disk", &e.to_string())
}

fn none() -> Resp {
    err(404, "not_found", "Nessuna copia")
}

/// `me` è il proprietario che chiama; `None` è chi ha il token di recupero.
pub(super) fn route(store: &Store, req: &Req, parts: &[&str], me: Option<&Device>) -> Resp {
    let _turn = store.copy.lock().unwrap();
    let current = match store.manifest() {
        Ok(m) => m,
        // Il proprietario può sempre cancellarla, e rifarla se il manifesto è rovinato. Se invece il disco non lo legge, la
        // copia può essere buona: una nuova ne toglierebbe le parti.
        Err(e) if me.is_some() && (req.method == "DELETE" || req.method != "GET" && e.kind() == io::ErrorKind::InvalidData) => None,
        Err(e) => return disk(e),
    };
    match (req.method.as_str(), parts) {
        ("GET", []) => match current {
            Some(m) => json_resp(200, json!({ "gen": m.gen, "parts": m.parts, "at": m.at })),
            None => none(),
        },
        ("GET", [gen, i]) => {
            let Some(m) = current.filter(|m| m.gen == *gen) else { return none() };
            let Some(i) = i.parse::<usize>().ok().filter(|i| *i < m.parts) else { return none() };
            match fs::read(store.part(&m.gen, i)) {
                Ok(data) => Resp { status: 200, ctype: "application/octet-stream", body: data },
                Err(e) => disk(e),
            }
        }
        ("POST", ["recover"]) => {
            let Some(m) = current.filter(|_| me.is_none()) else { return none() };
            match store.reseat(&m.slot) {
                Ok((token, next)) => json_resp(200, json!({ "slot": m.slot, "token": token, "next_n": next })),
                Err(e) => disk(e),
            }
        }
        _ if me.is_none() => err(403, "owner_only", "Con il codice di recupero la copia si può solo leggere"),
        ("PUT", [gen, i]) => {
            let Some(i) = i.parse::<usize>().ok().filter(|i| *i < MAX_PARTS) else { return err(400, "bad_number", "Numero della parte non valido") };
            if !hex(gen, 16) || req.body.is_empty() {
                return err(400, "invalid", "Parte non valida");
            }
            if current.as_ref().is_some_and(|m| m.gen == *gen) {
                return err(409, "exists", "Questa copia è già completa");
            }
            if req.body.len() > store.max_block {
                return err(413, "too_large", "Parte troppo grande");
            }
            // Restano solo la copia buona e quella che sta arrivando.
            let keep = current.as_ref().map(|m| format!("{}_", m.gen)).unwrap_or_default();
            let mine = format!("{gen}_");
            if let Err(e) = fs::create_dir_all(store.copy_dir()).and_then(|_| store.sweep(|n| n.starts_with(&mine) || (!keep.is_empty() && n.starts_with(&keep)))) {
                return disk(e);
            }
            let path = store.part(gen, i);
            if store.copy_bytes(&path) + req.body.len() as u64 > store.max_bytes {
                return err(507, "full", "Non c'è posto per la copia");
            }
            match write_atomic(&path, &req.body) {
                Ok(()) => json_resp(201, json!({ "ok": true })),
                Err(e) => disk(e),
            }
        }
        ("POST", []) => {
            let v: Value = serde_json::from_slice(&req.body).unwrap_or(Value::Null);
            let (gen, fp) = (v["gen"].as_str().unwrap_or(""), v["token"].as_str().unwrap_or(""));
            let n = v["parts"].as_u64().unwrap_or(0) as usize;
            if !hex(gen, 16) || !hex(fp, 64) || n == 0 || n > MAX_PARTS {
                return err(400, "invalid", "Copia non valida");
            }
            if (0..n).any(|i| !store.part(gen, i).is_file()) {
                return err(409, "incomplete", "Mancano delle parti");
            }
            let at = SystemTime::now().duration_since(SystemTime::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
            let slot = &me.unwrap().label;
            let m = json!({ "gen": gen, "parts": n, "token": fp, "slot": slot, "at": at });
            if let Err(e) = write_atomic(&store.copy_dir().join("manifest.json"), m.to_string().as_bytes()) {
                return disk(e);
            }
            let keep = format!("{gen}_");
            let _ = store.sweep(|f| f.starts_with(&keep)); // se non riesce, ci pensa il prossimo invio
            json_resp(201, json!({ "gen": gen, "at": at }))
        }
        ("DELETE", []) => match store.erase_copy() {
            Ok(there) => json_resp(200, json!({ "deleted": there })),
            Err(e) => disk(e),
        },
        _ => err(404, "not_found", "Indirizzo sconosciuto"),
    }
}
