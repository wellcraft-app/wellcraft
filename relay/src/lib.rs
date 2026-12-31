//! Casella di inoltro di WellCraft (`wellcraft-relay`).
//!
//! Conserva **solo blocchi opachi**: per ognuno il posto del mittente (`slot`, il nome del dispositivo sulla
//! casella), il numero progressivo, la dimensione e l'ordine d'arrivo. Non conosce chiavi, tabelle, righe: i
//! blocchi sono già cifrati dai dispositivi e il server non ha modo di aprirli. HTTP semplice su `std::net`,
//! un thread per connessione con tetto, nessuna libreria di sistema.
//!
//! Accesso: un token casuale per dispositivo (32 byte esadecimali), conservato come impronta SHA-256; la
//! casella ascolta solo sull'indirizzo scelto esplicitamente (mai `0.0.0.0` senza un'opzione apposta).
//!
//! Interfaccia (tutte le richieste, tranne `health`, con `Authorization: Bearer <token>`):
//! - `GET /v1/health`
//! - `GET /v1/me` → posto, ruolo, ultimo blocco confermato
//! - `PUT /v1/blobs/{slot}/{n}` salva un blocco (solo il proprio slot; mai sovrascrive: 409 se esiste)
//! - `GET /v1/blobs?after=&limit=&wait=` elenca i blocchi degli altri dopo un punto d'arrivo. Con `wait` (secondi,
//!   al massimo 25), se non c'è nulla la richiesta resta in attesa e risponde appena arriva un blocco
//! - `GET /v1/blobs/{slot}/{n}` lo restituisce
//! - `POST /v1/ack {"upto": N}` conferma la ricezione fino al punto N; un blocco si cancella quando tutti gli
//!   altri dispositivi l'hanno confermato
//! - `DELETE /v1/blobs?mine=1` cancella i propri blocchi, senza `mine` quelli di tutti (consenso tolto): chi li ha
//!   mandati li rimanda
//! - `POST /v1/devices {"label"}` (solo proprietari) crea un dispositivo e restituisce il suo token, una volta sola.
//!   Con `"replace": true` e un nome che c'è già, il token di prima vale finché non si usa quello nuovo.
//!   Un token mai usato smette di valere dopo `expires_in` secondi (nella risposta); usato una volta, non scade più
//! - `GET /v1/devices`, `DELETE /v1/devices/{label}` (solo proprietari)
//! - `POST /v1/consents` (solo proprietari): la prova dei consensi (vedi `consents.rs`)
//! - `POST /v1/close`, `DELETE /v1/close` (solo proprietari): chiusura dell'account (vedi `closing.rs`)
//! - `/v1/copy…`: la copia per recuperare i dati (vedi `copy.rs`)

pub mod closing;
mod consents;
mod copy;

use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use std::fs;
use std::io::{self, Read, Write};
use std::net::{IpAddr, SocketAddr, TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Condvar, Mutex, MutexGuard};
use std::time::{Duration, Instant, SystemTime};

#[derive(Clone, Debug)]
pub struct Config {
    pub dir: PathBuf,
    pub listen: SocketAddr,
    /// Dimensione massima di un blocco.
    pub max_block: usize,
    /// Numero massimo di blocchi conservati.
    pub max_blocks: usize,
    /// Byte massimi conservati in tutto.
    pub max_bytes: u64,
    /// Connessioni contemporanee.
    pub max_conns: usize,
    /// Dopo quanto un blocco si cancella anche se qualcuno non l'ha ancora ricevuto. `None`: mai.
    /// Chi se lo perde trova un buco nei blocchi dopo e si fa rimandare tutto.
    pub max_age: Option<Duration>,
    /// Si accetta l'ascolto su tutte le interfacce (`0.0.0.0`, `::`) solo se richiesto.
    pub allow_any_address: bool,
    /// Si conserva la prova dei consensi: solo sul server.
    pub consents: bool,
}

impl Config {
    pub fn new(dir: impl Into<PathBuf>, listen: SocketAddr) -> Self {
        Self { dir: dir.into(), listen, max_block: 4 << 20, max_blocks: 4096, max_bytes: 512 << 20, max_conns: 32, max_age: None, allow_any_address: false, consents: false }
    }
}

#[derive(Clone, Debug)]
struct Device {
    label: String,
    /// SHA-256 del token, in esadecimale.
    fp: String,
    /// L'impronta del token che prenderà questo posto la prima volta che si usa. Fino ad allora vale `fp`.
    next: Option<String>,
    /// Fino a quando (secondi Unix) si aspetta il primo uso: di `next` se c'è, altrimenti di `fp`. `None`: già usato, o senza
    /// scadenza (riga di comando, caselle di prima).
    until: Option<i64>,
    owner: bool,
    acked: i64,
}

/// Quanto vale un accesso creato con `POST /v1/devices` e mai usato, in secondi.
pub const UNUSED_S: i64 = 15 * 60;

fn unused_until() -> i64 {
    closing::now() as i64 + UNUSED_S
}

/// Scaduto. Anche se la scadenza è troppo lontana: l'orologio è tornato indietro, e il codice non deve durare di più.
fn lapsed(until: Option<i64>, now: i64) -> bool {
    until.is_some_and(|u| u <= now || u - now > 2 * UNUSED_S)
}

#[derive(Clone, Debug)]
struct Block {
    slot: String,
    n: u64,
    size: u64,
    at: SystemTime,
}

struct State {
    devices: Vec<Device>,
    next_seq: i64,
    blocks: BTreeMap<i64, Block>,
    bytes: u64,
}

/// L'archivio su disco: `state.json` (dispositivi, impronte, punto d'arrivo) e `blobs/<seq>_<slot>_<n>.blk`.
pub struct Store {
    dir: PathBuf,
    max_block: usize,
    max_blocks: usize,
    max_bytes: u64,
    /// Quante richieste possono restare in attesa insieme: metà delle connessioni, così le altre passano sempre.
    max_waiting: usize,
    waiting: AtomicUsize,
    /// La casella si sta fermando: chi aspetta novità riceve subito la risposta.
    stopping: AtomicBool,
    arrived: Condvar,
    st: Mutex<State>,
    /// Una richiesta alla volta sulla copia per recuperare i dati.
    copy: Mutex<()>,
    /// E una alla volta sulla prova dei consensi.
    consents: Mutex<()>,
    keep_consents: bool,
}

/// Attesa massima di una richiesta di elenco.
pub const MAX_WAIT_S: i64 = 25;

fn sha_hex(s: &str) -> String {
    Sha256::digest(s.as_bytes()).iter().map(|b| format!("{b:02x}")).collect()
}

/// Confronto senza uscita anticipata (le impronte hanno la stessa lunghezza).
fn same_fp(a: &str, b: &str) -> bool {
    a.len() == b.len() && a.bytes().zip(b.bytes()).fold(0u8, |d, (x, y)| d | (x ^ y)) == 0
}

pub fn valid_label(l: &str) -> bool {
    !l.is_empty() && l.len() <= 32 && l.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-')
}

fn new_token() -> io::Result<String> {
    let mut b = [0u8; 32];
    getrandom::getrandom(&mut b).map_err(|e| io::Error::new(io::ErrorKind::Other, format!("numeri casuali non disponibili: {e}")))?;
    Ok(b.iter().map(|x| format!("{x:02x}")).collect())
}

fn write_atomic(path: &Path, data: &[u8]) -> io::Result<()> {
    let tmp = path.with_extension("tmp");
    {
        let mut f = fs::File::create(&tmp)?;
        f.write_all(data)?;
        f.sync_all()?;
    }
    fs::rename(&tmp, path)
}

/// Una casella, un programma alla volta: chi la serve tiene l'elenco dei dispositivi in memoria, e una modifica fatta sul
/// disco da un altro programma non la vedrebbe e la riscriverebbe. Il lucchetto è sulla cartella, vale finché il file
/// restituito è aperto e cade da solo se il programma finisce. `None`: questo sistema non ha un lucchetto così.
pub fn hold(dir: &Path) -> io::Result<Option<fs::File>> {
    fs::create_dir_all(dir)?;
    #[cfg(not(windows))]
    let f = fs::File::open(dir);
    // Windows non apre una cartella come un file: il lucchetto sta su un file vuoto lì dentro.
    #[cfg(windows)]
    let f = fs::OpenOptions::new().write(true).create(true).truncate(false).open(dir.join("casella.lock"));
    let Ok(f) = f else { return Ok(None) };
    match f.try_lock() {
        Ok(()) => Ok(Some(f)),
        Err(fs::TryLockError::WouldBlock) => Err(io::Error::new(io::ErrorKind::WouldBlock, "la casella è accesa, o un altro comando la sta usando: fermala e riprova. Non ho cambiato nulla")),
        Err(fs::TryLockError::Error(_)) => Ok(None),
    }
}

impl Store {
    pub fn open(cfg: &Config) -> io::Result<Store> {
        fs::create_dir_all(cfg.dir.join("blobs"))?;
        let mut devices = Vec::new();
        let mut next_seq = 1;
        // Solo un file che manca vuol dire casella nuova: uno che non si legge farebbe dimenticare i dispositivi collegati.
        let state = match fs::read_to_string(cfg.dir.join("state.json")) {
            Ok(t) => Some(t),
            Err(e) if e.kind() == io::ErrorKind::NotFound => None,
            Err(e) => return Err(e),
        };
        if let Some(t) = state {
            let v: Value = serde_json::from_str(&t).map_err(|e| io::Error::new(io::ErrorKind::InvalidData, format!("state.json non leggibile: {e}")))?;
            next_seq = v["next_seq"].as_i64().unwrap_or(1);
            for d in v["devices"].as_array().into_iter().flatten() {
                devices.push(Device {
                    label: d["label"].as_str().unwrap_or("").to_string(),
                    fp: d["fp"].as_str().unwrap_or("").to_string(),
                    next: d["next"].as_str().map(str::to_string),
                    until: d["until"].as_i64(),
                    owner: d["owner"].as_bool().unwrap_or(false),
                    acked: d["acked"].as_i64().unwrap_or(0),
                });
            }
        }
        let mut blocks = BTreeMap::new();
        let mut bytes = 0;
        for e in fs::read_dir(cfg.dir.join("blobs"))? {
            let e = e?;
            let name = e.file_name().to_string_lossy().into_owned();
            let Some(stem) = name.strip_suffix(".blk") else { continue };
            let parts: Vec<&str> = stem.splitn(3, '_').collect();
            if let [seq, slot, n] = parts[..] {
                if let (Ok(seq), Ok(n)) = (seq.parse::<i64>(), n.parse::<u64>()) {
                    let meta = e.metadata()?;
                    let (size, at) = (meta.len(), meta.modified()?);
                    bytes += size;
                    next_seq = next_seq.max(seq + 1);
                    blocks.insert(seq, Block { slot: slot.to_string(), n, size, at });
                }
            }
        }
        Ok(Store { dir: cfg.dir.clone(), max_block: cfg.max_block, max_blocks: cfg.max_blocks, max_bytes: cfg.max_bytes, max_waiting: (cfg.max_conns / 2).max(1), waiting: AtomicUsize::new(0), stopping: AtomicBool::new(false), arrived: Condvar::new(), st: Mutex::new(State { devices, next_seq, blocks, bytes }), copy: Mutex::new(()), consents: Mutex::new(()), keep_consents: cfg.consents })
    }

    fn save(&self, st: &State) -> io::Result<()> {
        let v = json!({
            "next_seq": st.next_seq,
            "devices": st.devices.iter().map(|d| json!({ "label": d.label, "fp": d.fp, "next": d.next, "until": d.until, "owner": d.owner, "acked": d.acked })).collect::<Vec<_>>(),
        });
        write_atomic(&self.dir.join("state.json"), v.to_string().as_bytes())
    }

    fn path(&self, seq: i64, b: &Block) -> PathBuf {
        self.dir.join("blobs").join(format!("{seq:012}_{}_{}.blk", b.slot, b.n))
    }

    /// Crea un dispositivo e restituisce il token (l'unica volta che esiste in chiaro).
    pub fn add_device(&self, label: &str, owner: bool) -> io::Result<String> {
        self.new_device(label, owner, None)
    }

    fn new_device(&self, label: &str, owner: bool, until: Option<i64>) -> io::Result<String> {
        if !valid_label(label) {
            return Err(io::Error::new(io::ErrorKind::InvalidInput, "nome non valido: da 1 a 32 caratteri fra a-z, 0-9 e trattino"));
        }
        let mut st = self.st.lock().unwrap();
        if st.devices.iter().any(|d| d.label == label) {
            return Err(io::Error::new(io::ErrorKind::AlreadyExists, "esiste già un dispositivo con questo nome"));
        }
        let token = new_token()?;
        st.devices.push(Device { label: label.into(), fp: sha_hex(&token), next: None, until, owner, acked: 0 });
        if let Err(e) = self.save(&st) {
            st.devices.pop();
            return Err(e);
        }
        Ok(token)
    }

    /// Un token nuovo per un posto che c'è già: quello di prima vale finché il nuovo non si usa (vedi `auth`). Chiederne un
    /// altro annulla quello non ancora usato. Se il posto non c'è, lo crea. Il token nuovo scade se non si usa.
    pub fn replace_device(&self, label: &str) -> io::Result<String> {
        {
            let mut st = self.st.lock().unwrap();
            if let Some(i) = st.devices.iter().position(|d| d.label == label) {
                let token = new_token()?;
                let before = st.devices[i].clone();
                let d = &mut st.devices[i];
                if d.until.is_some() && d.next.is_none() {
                    d.fp = sha_hex(&token); // nessuno ha mai usato questo posto: non c'è un accesso di prima da tenere
                } else {
                    d.next = Some(sha_hex(&token));
                }
                d.until = Some(unused_until());
                if let Err(e) = self.save(&st) {
                    st.devices[i] = before;
                    return Err(e);
                }
                return Ok(token);
            }
        }
        self.new_device(label, false, Some(unused_until()))
    }

    pub fn remove_device(&self, label: &str) -> io::Result<bool> {
        let mut st = self.st.lock().unwrap();
        let before = st.devices.clone();
        st.devices.retain(|d| d.label != label);
        let removed = st.devices.len() != before.len();
        if removed {
            // Prima si salva, poi si cancellano i blocchi che solo lui aspettava: se non si salva, è ancora collegato.
            if let Err(e) = self.save(&st) {
                st.devices = before;
                return Err(e);
            }
            self.gc(&mut st);
            self.arrived.notify_all();
        }
        Ok(removed)
    }

    pub fn devices(&self) -> Vec<(String, bool, i64)> {
        self.st.lock().unwrap().devices.iter().map(|d| (d.label.clone(), d.owner, d.acked)).collect()
    }

    /// (blocchi, byte) conservati.
    pub fn usage(&self) -> (usize, u64) {
        let st = self.st.lock().unwrap();
        (st.blocks.len(), st.bytes)
    }

    /// Toglie gli accessi mai usati e scaduti: il posto nuovo va via con i blocchi che aspettavano solo lui, un `next` si
    /// cancella e l'accesso di prima resta. Se non si salva valgono già come tolti, e al riavvio risultano ancora scaduti.
    fn drop_unused(&self, st: &mut State) {
        let now = closing::now() as i64;
        if !st.devices.iter().any(|d| lapsed(d.until, now)) {
            return;
        }
        st.devices.retain(|d| d.next.is_some() || !lapsed(d.until, now));
        for d in st.devices.iter_mut().filter(|d| lapsed(d.until, now)) {
            (d.next, d.until) = (None, None);
        }
        let _ = self.save(st);
        self.gc(st);
    }

    /// `Ok(None)`: token sconosciuto o scaduto. Un errore: è buono, ma il suo primo uso non si è salvato. Non entra ancora e
    /// riprova: dopo un riavvio scadrebbe da collegato, e a un 401 il server dell'IA cancella il suo archivio.
    fn auth(&self, token: &str) -> io::Result<Option<Device>> {
        let fp = sha_hex(token);
        let mut st = self.st.lock().unwrap();
        self.drop_unused(&mut st);
        let mut found = None;
        for (i, d) in st.devices.iter().enumerate() {
            if same_fp(&d.fp, &fp) {
                found = Some(i);
            }
        }
        if let Some(i) = found {
            if st.devices[i].next.is_none() && st.devices[i].until.is_some() {
                let before = st.devices[i].until.take();
                if let Err(e) = self.save(&st) {
                    st.devices[i].until = before;
                    return Err(e);
                }
            }
            return Ok(Some(st.devices[i].clone()));
        }
        // Il primo uso di un token nuovo: da qui il posto è suo, come se quello di prima fosse stato tolto e rifatto.
        let Some(i) = st.devices.iter().position(|d| d.next.as_deref().is_some_and(|n| same_fp(n, &fp))) else { return Ok(None) };
        let before = st.devices[i].clone();
        st.devices[i] = Device { label: before.label.clone(), fp, next: None, until: None, owner: false, acked: 0 };
        if let Err(e) = self.save(&st) {
            st.devices[i] = before;
            return Err(e);
        }
        Ok(Some(st.devices[i].clone()))
    }

    /// Aspetta al massimo `wait` che ci sia un blocco di un altro dispositivo dopo `after`. Durante l'attesa il
    /// lucchetto è libero: gli altri dispositivi leggono e scrivono. Smette se il dispositivo viene tolto.
    fn wait_for_news(&self, label: &str, after: i64, wait: Duration) -> MutexGuard<'_, State> {
        let nothing = |st: &mut State| {
            !self.stopping.load(Ordering::SeqCst) && st.devices.iter().any(|d| d.label == label) && !st.blocks.range(after.saturating_add(1)..).any(|(_, b)| b.slot != label)
        };
        let st = self.st.lock().unwrap();
        if wait.is_zero() {
            return st;
        }
        if self.waiting.fetch_add(1, Ordering::SeqCst) >= self.max_waiting {
            self.waiting.fetch_sub(1, Ordering::SeqCst);
            return st;
        }
        let st = self.arrived.wait_timeout_while(st, wait, nothing).unwrap().0;
        self.waiting.fetch_sub(1, Ordering::SeqCst);
        st
    }

    /// Cancella i blocchi più vecchi di `max_age`. Se il file non va via il blocco resta in elenco e si riprova.
    pub fn expire(&self, max_age: Duration) -> usize {
        let mut st = self.st.lock().unwrap();
        let now = SystemTime::now();
        let old: Vec<(i64, Block)> = st.blocks.iter().filter(|(_, b)| now.duration_since(b.at).is_ok_and(|d| d > max_age)).map(|(s, b)| (*s, b.clone())).collect();
        let mut gone = 0;
        for (seq, b) in old {
            let path = self.path(seq, &b);
            if fs::remove_file(&path).is_err() && path.exists() {
                continue;
            }
            st.blocks.remove(&seq);
            st.bytes = st.bytes.saturating_sub(b.size);
            gone += 1;
        }
        gone
    }

    /// Cancella i blocchi che tutti gli altri dispositivi hanno già confermato.
    fn gc(&self, st: &mut State) {
        let done: Vec<i64> = st
            .blocks
            .iter()
            .filter(|(seq, b)| st.devices.iter().filter(|d| d.label != b.slot).all(|d| d.acked >= **seq))
            .map(|(s, _)| *s)
            .collect();
        for seq in done {
            if let Some(b) = st.blocks.remove(&seq) {
                let _ = fs::remove_file(self.path(seq, &b));
                st.bytes = st.bytes.saturating_sub(b.size);
            }
        }
    }
}

// ---------- HTTP ----------

struct Req {
    method: String,
    path: String,
    query: Vec<(String, String)>,
    token: Option<String>,
    body: Vec<u8>,
}

struct Resp {
    status: u16,
    ctype: &'static str,
    body: Vec<u8>,
}

fn json_resp(status: u16, v: Value) -> Resp {
    Resp { status, ctype: "application/json", body: v.to_string().into_bytes() }
}

fn err(status: u16, code: &str, msg: &str) -> Resp {
    json_resp(status, json!({ "error": { "code": code, "message": msg } }))
}

fn reason(s: u16) -> &'static str {
    match s {
        200 => "OK",
        201 => "Created",
        400 => "Bad Request",
        401 => "Unauthorized",
        403 => "Forbidden",
        404 => "Not Found",
        405 => "Method Not Allowed",
        409 => "Conflict",
        411 => "Length Required",
        413 => "Payload Too Large",
        423 => "Locked",
        503 => "Service Unavailable",
        507 => "Insufficient Storage",
        _ => "Error",
    }
}

/// Il posto di una connessione: si libera anche se la richiesta finisce con un errore interno. Tiene anche il lucchetto sulla
/// cartella: finché la richiesta può scrivere, un'altra casella non parte.
struct Place(Arc<AtomicUsize>, Option<Arc<fs::File>>);
impl Drop for Place {
    fn drop(&mut self) {
        self.1.take(); // prima del posto: chi ha visto zero richieste può riaccendere subito
        self.0.fetch_sub(1, Ordering::SeqCst);
    }
}

/// `known` dice se il token vale: si chiede prima di leggere il corpo, così un estraneo non fa scaricare nulla.
fn read_request(s: &mut TcpStream, max_body: usize, known: impl Fn(&str) -> bool) -> Result<Req, Resp> {
    let deadline = Instant::now() + Duration::from_secs(30);
    let mut buf = Vec::new();
    let mut tmp = [0u8; 8192];
    let head_end = loop {
        if let Some(p) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
            break p;
        }
        if buf.len() > 16 * 1024 {
            return Err(err(400, "header_too_large", "Intestazioni troppo grandi"));
        }
        if Instant::now() > deadline {
            return Err(err(400, "timeout", "Richiesta troppo lenta"));
        }
        match s.read(&mut tmp) {
            Ok(0) => return Err(err(400, "closed", "Connessione chiusa")),
            Ok(n) => buf.extend_from_slice(&tmp[..n]),
            Err(_) => return Err(err(400, "timeout", "Richiesta troppo lenta")),
        }
    };
    let head = String::from_utf8_lossy(&buf[..head_end]).into_owned();
    let mut lines = head.split("\r\n");
    let first = lines.next().unwrap_or("");
    let mut p = first.split(' ');
    let (method, target) = (p.next().unwrap_or("").to_string(), p.next().unwrap_or("").to_string());
    let (path, q) = target.split_once('?').unwrap_or((&target, ""));
    let query = q.split('&').filter(|x| !x.is_empty()).filter_map(|kv| kv.split_once('=')).map(|(k, v)| (k.to_string(), v.to_string())).collect();
    let (mut len, mut token, mut chunked) = (None, None, false);
    for l in lines {
        let Some((k, v)) = l.split_once(':') else { continue };
        let (k, v) = (k.trim().to_ascii_lowercase(), v.trim());
        match k.as_str() {
            "content-length" => len = v.parse::<usize>().ok(),
            "authorization" => token = v.strip_prefix("Bearer ").map(|t| t.trim().to_string()),
            "transfer-encoding" => chunked = !v.eq_ignore_ascii_case("identity"),
            _ => {}
        }
    }
    if chunked {
        return Err(err(411, "length_required", "Serve Content-Length"));
    }
    let len = len.unwrap_or(0);
    if len > max_body {
        return Err(err(413, "too_large", "Blocco troppo grande"));
    }
    if len > 0 && !token.as_deref().is_some_and(known) {
        std::thread::sleep(Duration::from_millis(250));
        return Err(err(401, "unauthorized", "Token mancante o non valido"));
    }
    let mut body = buf[head_end + 4..].to_vec();
    while body.len() < len {
        if Instant::now() > deadline {
            return Err(err(400, "timeout", "Richiesta troppo lenta"));
        }
        match s.read(&mut tmp) {
            Ok(0) | Err(_) => return Err(err(400, "closed", "Connessione chiusa")),
            Ok(n) => body.extend_from_slice(&tmp[..n]),
        }
    }
    body.truncate(len);
    Ok(Req { method, path: path.to_string(), query, token, body })
}

fn write_response(s: &mut TcpStream, r: &Resp) {
    let head = format!(
        "HTTP/1.1 {} {}\r\nContent-Type: {}\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
        r.status,
        reason(r.status),
        r.ctype,
        r.body.len()
    );
    let _ = s.write_all(head.as_bytes());
    let _ = s.write_all(&r.body);
    let _ = s.flush();
}

fn qnum(req: &Req, k: &str, d: i64) -> i64 {
    req.query.iter().find(|(x, _)| x == k).and_then(|(_, v)| v.parse().ok()).unwrap_or(d)
}

fn route(store: &Store, req: &Req) -> Resp {
    if req.method == "GET" && req.path == "/v1/health" {
        return json_resp(200, json!({ "ok": true, "name": "wellcraft-relay", "api": 1 }));
    }
    let parts: Vec<&str> = req.path.trim_matches('/').split('/').collect();
    let me = match req.token.as_deref().map_or(Ok(None), |t| store.auth(t)) {
        Ok(me) => me,
        Err(_) => return err(503, "disk", "Scrittura su disco non riuscita"),
    };
    if let ["v1", "copy", rest @ ..] = parts.as_slice() {
        match &me {
            Some(m) if closing::pending(store) && !closing::allowed(req, &parts, m) => return closing::refused(),
            Some(m) if m.owner => return copy::route(store, req, rest, Some(m)),
            Some(_) => return err(403, "owner_only", "La copia è di un dispositivo proprietario"),
            None if req.token.as_deref().is_some_and(|t| store.copy_auth(t)) => return copy::route(store, req, rest, None),
            None => {}
        }
    }
    let Some(me) = me else {
        std::thread::sleep(Duration::from_millis(250)); // frena i tentativi a caso
        return err(401, "unauthorized", "Token mancante o non valido");
    };
    if closing::pending(store) && !closing::allowed(req, &parts, &me) {
        return closing::refused();
    }
    match (req.method.as_str(), parts.as_slice()) {
        ("GET", ["v1", "me"]) => {
            let mine = me.owner && store.keep_consents;
            let top = store.st.lock().unwrap().next_seq - 1;
            json_resp(200, json!({ "label": me.label, "owner": me.owner, "acked": me.acked, "top": top, "consents": mine, "closing": closing::state(store), "close_until": if mine { Some(closing::until_if_now()) } else { None }, "reopening": mine && closing::reopening(store) }))
        }
        (_, ["v1", "close"]) if !me.owner => err(403, "owner_only", "Solo un dispositivo proprietario può chiudere l'account"),
        (_, ["v1", "close"]) if store.keep_consents => closing::route(store, req),
        ("PUT", ["v1", "blobs", slot, n]) => {
            let Ok(n) = n.parse::<u64>() else { return err(400, "bad_number", "Numero del blocco non valido") };
            if *slot != me.label {
                return err(403, "wrong_slot", "Si può scrivere solo nel proprio posto");
            }
            if req.body.is_empty() {
                return err(400, "empty", "Blocco vuoto");
            }
            let mut st = store.st.lock().unwrap();
            if st.blocks.values().any(|b| b.slot == me.label && b.n == n) {
                return err(409, "exists", "Esiste già un blocco con questo numero");
            }
            if st.blocks.len() >= store.max_blocks || st.bytes + req.body.len() as u64 > store.max_bytes {
                return err(507, "full", "La casella è piena: gli altri dispositivi devono prima ricevere i blocchi");
            }
            if req.body.len() > store.max_block {
                return err(413, "too_large", "Blocco troppo grande");
            }
            let seq = st.next_seq;
            // Prima si salva che il numero è preso: dato due volte, chi ha già letto il primo blocco salterebbe il secondo.
            st.next_seq += 1;
            if store.save(&st).is_err() {
                st.next_seq = seq;
                return err(503, "disk", "Scrittura su disco non riuscita");
            }
            let b = Block { slot: me.label.clone(), n, size: req.body.len() as u64, at: SystemTime::now() };
            if write_atomic(&store.path(seq, &b), &req.body).is_err() {
                return err(503, "disk", "Scrittura su disco non riuscita");
            }
            st.bytes += b.size;
            st.blocks.insert(seq, b);
            store.gc(&mut st);
            store.arrived.notify_all();
            json_resp(201, json!({ "seq": seq }))
        }
        ("GET", ["v1", "blobs"]) => {
            let (after, limit) = (qnum(req, "after", 0), qnum(req, "limit", 50).clamp(1, 500) as usize);
            let wait = qnum(req, "wait", 0).clamp(0, MAX_WAIT_S);
            let st = store.wait_for_news(&me.label, after, Duration::from_secs(wait as u64));
            let mut list: Vec<Value> = st
                .blocks
                .range(after.saturating_add(1)..)
                .filter(|(_, b)| b.slot != me.label)
                .take(limit + 1)
                .map(|(seq, b)| json!({ "seq": seq, "slot": b.slot, "n": b.n, "size": b.size }))
                .collect();
            let more = list.len() > limit;
            list.truncate(limit);
            json_resp(200, json!({ "blocks": list, "more": more }))
        }
        ("GET", ["v1", "blobs", slot, n]) => {
            let Ok(n) = n.parse::<u64>() else { return err(400, "bad_number", "Numero del blocco non valido") };
            let found = {
                let st = store.st.lock().unwrap();
                st.blocks.iter().find(|(_, b)| b.slot == *slot && b.n == n).map(|(seq, b)| (*seq, b.clone()))
            };
            match found.map(|(seq, b)| fs::read(store.path(seq, &b))) {
                Some(Ok(data)) => Resp { status: 200, ctype: "application/octet-stream", body: data },
                // C'è ma non si legge: non è «già cancellato», o chi legge lo salterebbe. Riprova.
                Some(Err(e)) if e.kind() != io::ErrorKind::NotFound => err(500, "disk", "Blocco non leggibile"),
                _ => err(404, "not_found", "Blocco non trovato"),
            }
        }
        ("DELETE", ["v1", "blobs"]) => {
            // I propri sempre; quelli degli altri fino a `upto`, e solo quelli che chi chiede ha confermato di aver letto:
            // li rimanda lui a chi non li ha ancora.
            let mine = qnum(req, "mine", 0) == 1;
            let mut st = store.st.lock().unwrap();
            let read = st.devices.iter().find(|d| d.label == me.label).map_or(0, |d| d.acked);
            let upto = qnum(req, "upto", i64::MAX).min(read);
            let gone: Vec<i64> = st.blocks.iter().filter(|(s, b)| b.slot == me.label || (!mine && **s <= upto)).map(|(s, _)| *s).collect();
            for seq in &gone {
                let b = st.blocks[seq].clone();
                let path = store.path(*seq, &b);
                // Prima il file: se non va via, il blocco resta in elenco e chi ha chiesto riprova.
                if fs::remove_file(&path).is_err() && path.exists() {
                    return err(503, "disk", "Cancellazione dal disco non riuscita");
                }
                st.blocks.remove(seq);
                st.bytes = st.bytes.saturating_sub(b.size);
            }
            json_resp(200, json!({ "deleted": gone.len() }))
        }
        ("POST", ["v1", "ack"]) => {
            let Ok(v) = serde_json::from_slice::<Value>(&req.body) else { return err(400, "bad_json", "Corpo non valido") };
            let Some(upto) = v["upto"].as_i64() else { return err(400, "bad_json", "Manca «upto»") };
            let mut st = store.st.lock().unwrap();
            let top = st.next_seq - 1;
            if let Some(i) = st.devices.iter().position(|d| d.label == me.label) {
                let (upto, before) = (upto.min(top), st.devices[i].acked);
                // Una conferma già nota non riscrive il disco.
                if upto > before {
                    st.devices[i].acked = upto;
                    // Prima si salva, poi si cancellano i blocchi: se non si salva, non è confermato e chi chiama riprova.
                    if store.save(&st).is_err() {
                        st.devices[i].acked = before;
                        return err(503, "disk", "Scrittura su disco non riuscita");
                    }
                    store.gc(&mut st);
                }
            }
            json_resp(200, json!({ "ok": true }))
        }
        ("POST", ["v1", "consents"]) if !me.owner => err(403, "owner_only", "I consensi li manda un dispositivo proprietario"),
        ("POST", ["v1", "consents"]) if store.keep_consents => consents::add(store, req),
        ("POST", ["v1", "devices"]) | ("GET", ["v1", "devices"]) | ("DELETE", ["v1", "devices", _]) if !me.owner => {
            err(403, "owner_only", "Solo un dispositivo proprietario può gestire i dispositivi")
        }
        ("POST", ["v1", "devices"]) => {
            let Ok(v) = serde_json::from_slice::<Value>(&req.body) else { return err(400, "bad_json", "Corpo non valido") };
            let label = v["label"].as_str().unwrap_or("");
            let replace = v["replace"] == true;
            if replace && label == me.label {
                return err(400, "self", "Non si può sostituire il dispositivo con cui si sta parlando");
            }
            match if replace { store.replace_device(label) } else { store.new_device(label, false, Some(unused_until())) } {
                Ok(token) => json_resp(201, json!({ "label": v["label"], "token": token, "expires_in": UNUSED_S })),
                Err(e) if e.kind() == io::ErrorKind::AlreadyExists => err(409, "exists", &e.to_string()),
                Err(e) => err(400, "invalid", &e.to_string()),
            }
        }
        ("GET", ["v1", "devices"]) => json_resp(200, json!({ "devices": store.devices().iter().map(|(l, o, a)| json!({ "label": l, "owner": o, "acked": a })).collect::<Vec<_>>() })),
        ("DELETE", ["v1", "devices", label]) => {
            if *label == me.label {
                return err(400, "self", "Non si può togliere il dispositivo con cui si sta parlando");
            }
            match store.remove_device(label) {
                Ok(true) => json_resp(200, json!({ "removed": true })),
                Ok(false) => err(404, "not_found", "Dispositivo non trovato"),
                Err(e) => err(503, "disk", &e.to_string()),
            }
        }
        _ => err(404, "not_found", "Indirizzo sconosciuto"),
    }
}

// ---------- Server ----------

/// Quanto `stop` aspetta le richieste in corso.
const STOP_WAIT: Duration = Duration::from_secs(3);

/// Un server in esecuzione. `stop` lo ferma e aspetta la fine del ciclo di ascolto e, per un po', delle richieste in corso.
pub struct Handle {
    pub addr: SocketAddr,
    pub store: Arc<Store>,
    stop: Arc<AtomicBool>,
    join: Option<std::thread::JoinHandle<()>>,
    active: Arc<AtomicUsize>,
    /// Il lucchetto sulla cartella (vedi `hold`): si apre quando la casella si ferma e le sue richieste sono finite.
    _held: Option<Arc<fs::File>>,
}

impl Handle {
    pub fn stop(mut self) {
        self.stop_inner();
    }
    fn stop_inner(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
        if let Some(j) = self.join.take() {
            let _ = j.join();
            {
                // Col lucchetto dello stato: chi sta per mettersi in attesa vede il segno, o riceve la sveglia.
                let _st = self.store.st.lock().unwrap_or_else(|e| e.into_inner());
                self.store.stopping.store(true, Ordering::SeqCst);
                self.store.arrived.notify_all();
            }
            let since = Instant::now();
            while self.active.load(Ordering::SeqCst) > 0 && since.elapsed() < STOP_WAIT {
                std::thread::sleep(Duration::from_millis(10));
            }
        }
    }
}

impl Drop for Handle {
    fn drop(&mut self) {
        self.stop_inner();
    }
}

fn is_any(ip: IpAddr) -> bool {
    ip.is_unspecified()
}

pub fn start(cfg: &Config) -> io::Result<Handle> {
    if is_any(cfg.listen.ip()) && !cfg.allow_any_address {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "indirizzo di ascolto troppo largo (tutte le interfacce): scegli un indirizzo preciso, per esempio quello di Tailscale",
        ));
    }
    let held = hold(&cfg.dir)?.map(Arc::new);
    let store = Arc::new(Store::open(cfg)?);
    let listener = TcpListener::bind(cfg.listen)?;
    listener.set_nonblocking(true)?;
    let addr = listener.local_addr()?;
    let stop = Arc::new(AtomicBool::new(false));
    let active = Arc::new(AtomicUsize::new(0));
    let (st2, stop2, max_conns, max_body) = (store.clone(), stop.clone(), cfg.max_conns, cfg.max_block + 1024);
    let (busy, held2) = (active.clone(), held.clone());
    let max_age = cfg.max_age;
    let join = std::thread::spawn(move || {
        let mut swept: Option<Instant> = None;
        while !stop2.load(Ordering::SeqCst) {
            if let Some(age) = max_age.filter(|_| swept.is_none_or(|t| t.elapsed() >= Duration::from_secs(3600))) {
                st2.expire(age);
                swept = Some(Instant::now());
            }
            match listener.accept() {
                Ok((mut sock, _)) => {
                    let _ = sock.set_nonblocking(false);
                    let _ = sock.set_read_timeout(Some(Duration::from_secs(10)));
                    let _ = sock.set_write_timeout(Some(Duration::from_secs(10)));
                    if busy.load(Ordering::SeqCst) >= max_conns {
                        write_response(&mut sock, &err(503, "busy", "Troppe connessioni"));
                        continue;
                    }
                    busy.fetch_add(1, Ordering::SeqCst);
                    let (store, place) = (st2.clone(), Place(busy.clone(), held2.clone()));
                    std::thread::spawn(move || {
                        let _place = place;
                        let resp = match read_request(&mut sock, max_body, |t| !matches!(store.auth(t), Ok(None))) {
                            Ok(req) => route(&store, &req),
                            Err(r) => r,
                        };
                        write_response(&mut sock, &resp);
                    });
                }
                Err(e) if e.kind() == io::ErrorKind::WouldBlock => std::thread::sleep(Duration::from_millis(20)),
                Err(_) => std::thread::sleep(Duration::from_millis(100)),
            }
        }
    });
    Ok(Handle { addr, store, stop, join: Some(join), active, _held: held })
}

#[cfg(test)]
mod tests;
