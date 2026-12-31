//! Il lato dell'app del cancello delle scritture (`core/src/bin/wellcraft-mcp/gate.rs`, dove sta scritto il protocollo).
//! Una cartella per turno, solo dell'utente, con il segreto e il canale. L'IA non li vede: non ha strumenti per i file.
//! Su Windows il canale è una porta di 127.0.0.1, altrove un socket nella cartella; righe e firme sono le stesse.

use super::lock;
use hmac::{Hmac, Mac};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::io::{BufRead, BufReader, Read, Write};
use std::net::Shutdown;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

#[cfg(not(unix))]
use std::net::{TcpListener as Listener, TcpStream as Stream};
#[cfg(unix)]
use std::os::unix::net::{UnixListener as Listener, UnixStream as Stream};

/// Una richiesta enorme non è leggibile da nessuno: si chiude.
const MOST: u64 = 16_000_000;
pub const DECISIONS: [&str; 4] = ["conferma", "conferma e attiva", "no", "modifica"];

fn hex(b: &[u8]) -> String {
    b.iter().map(|b| format!("{b:02x}")).collect()
}
fn mac(secret: &[u8], text: &str) -> String {
    let mut m = <Hmac<Sha256> as Mac>::new_from_slice(secret).expect("HMAC accetta ogni lunghezza");
    m.update(text.as_bytes());
    hex(&m.finalize().into_bytes())
}
/// Confronto a tempo costante della firma di una riga.
fn valid(secret: &[u8], hex: &str, kind: &str, body: &str) -> bool {
    if hex.len() != 64 || !hex.is_ascii() {
        return false;
    }
    let Ok(sig) = (0..32).map(|i| u8::from_str_radix(&hex[2 * i..2 * i + 2], 16)).collect::<Result<Vec<u8>, _>>() else { return false };
    let mut m = <Hmac<Sha256> as Mac>::new_from_slice(secret).expect("HMAC accetta ogni lunghezza");
    m.update(format!("{kind}\n{body}").as_bytes());
    m.verify_slice(&sig).is_ok()
}
fn answer_mac(secret: &[u8], what: &str, id: &str, body: &str) -> String {
    mac(secret, &format!("{what}\n{id}\n{}", hex(&Sha256::digest(body.as_bytes()))))
}

/// Una riga che aspetta: una scrittura da confermare o una lettura delle altre conversazioni.
struct Waiting {
    id: String,
    body: String,
    write: bool,
    /// Una risposta sola.
    answered: bool,
    line: Stream,
}
struct Shared {
    secret: [u8; 32],
    closed: AtomicBool,
    waiting: Mutex<Vec<Waiting>>,
    lines: Mutex<Vec<Stream>>,
    /// Racconta alla pagina ciò che è arrivato. Falso: qui non si scrive e non si legge, e la risposta è no.
    tell: Box<dyn Fn(Value) -> bool + Send + Sync>,
}
pub struct Gate {
    folder: PathBuf,
    shared: Arc<Shared>,
}

#[cfg(windows)]
fn base() -> std::io::Result<PathBuf> {
    // Il server parte solo se la cartella sta fra i dati di questo utente.
    crate::data_dir().ok_or_else(|| std::io::ErrorKind::NotFound.into())
}
#[cfg(not(windows))]
fn base() -> std::io::Result<PathBuf> {
    Ok(std::env::temp_dir())
}

fn listen(folder: &Path) -> std::io::Result<Listener> {
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let p = folder.join("s");
        let l = Listener::bind(&p)?;
        std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o600))?;
        Ok(l)
    }
    #[cfg(not(unix))]
    {
        let l = Listener::bind((std::net::Ipv4Addr::LOCALHOST, 0))?;
        std::fs::write(folder.join("porta"), l.local_addr()?.port().to_string())?;
        Ok(l)
    }
}
/// Sveglia chi aspetta un collegamento, perché si accorga che il cancello è chiuso.
fn knock(folder: &Path) {
    #[cfg(unix)]
    let _ = Stream::connect(folder.join("s"));
    #[cfg(not(unix))]
    if let Some(p) = std::fs::read_to_string(folder.join("porta")).ok().and_then(|p| p.trim().parse::<u16>().ok()) {
        let _ = Stream::connect((std::net::Ipv4Addr::LOCALHOST, p));
    }
}

impl Gate {
    pub fn open(tell: impl Fn(Value) -> bool + Send + Sync + 'static) -> std::io::Result<Gate> {
        let base = base()?;
        std::fs::create_dir_all(&base)?;
        let mut r = [0u8; 40];
        getrandom::fill(&mut r).map_err(|_| std::io::Error::other("casualità del sistema non disponibile"))?;
        let folder = base.join(format!("ia-{}", hex(&r[32..])));
        std::fs::create_dir(&folder)?;
        let mut secret = [0u8; 32];
        secret.copy_from_slice(&r[..32]);
        let ready = (|| {
            #[cfg(unix)]
            {
                use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
                std::fs::set_permissions(&folder, std::fs::Permissions::from_mode(0o700))?;
                std::fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(folder.join("segreto"))?.write_all(&secret)?;
            }
            #[cfg(not(unix))]
            std::fs::write(folder.join("segreto"), secret)?;
            listen(&folder)
        })();
        let listener = match ready {
            Ok(l) => l,
            Err(e) => {
                let _ = std::fs::remove_dir_all(&folder);
                return Err(e);
            }
        };
        let shared = Arc::new(Shared { secret, closed: AtomicBool::new(false), waiting: Mutex::default(), lines: Mutex::default(), tell: Box::new(tell) });
        let s = shared.clone();
        std::thread::spawn(move || {
            for c in listener.incoming() {
                if s.closed.load(Ordering::SeqCst) {
                    return;
                }
                let Ok(c) = c else { continue };
                let s = s.clone();
                std::thread::spawn(move || s.read(c));
            }
        });
        Ok(Gate { folder, shared })
    }
    pub fn folder(&self) -> &Path {
        &self.folder
    }

    /// La decisione della persona, firmata per quella richiesta e per quei byte. Falso se nessuno la aspettava più.
    pub fn answer(&self, id: &str, decision: &str) -> bool {
        let yes = decision.starts_with("conferma");
        DECISIONS.contains(&decision) && self.shared.answer(id, true, yes, |w, secret| json!({ "decision": decision, "id": w.id, "mac": answer_mac(secret, decision, &w.id, &w.body) }))
    }
    /// Ciò che la pagina ha trovato fra le altre conversazioni.
    pub fn looked(&self, id: &str, result: &Value) -> bool {
        let result = result.to_string();
        self.shared.answer(id, false, false, |w, secret| json!({ "result": result, "id": w.id, "mac": answer_mac(secret, &result, &w.id, &w.body) }))
    }

    /// Chiude tutto: chi aspettava riceve un no. Toglie la cartella creata da qui.
    pub fn close(&self) {
        if self.shared.closed.swap(true, Ordering::SeqCst) {
            return;
        }
        lock(&self.shared.lines).iter().for_each(|l| drop(l.shutdown(Shutdown::Both)));
        // Su Windows chiudere il canale non sveglia sempre chi lo sta leggendo: l'esito si racconta da qui, senza aspettare l'altro capo.
        let open: Vec<String> = lock(&self.shared.waiting).iter().filter(|w| w.write).map(|w| w.id.clone()).collect();
        open.iter().for_each(|id| self.shared.settle(id, None));
        knock(&self.folder);
        let _ = std::fs::remove_dir_all(&self.folder);
    }
}
impl Drop for Gate {
    fn drop(&mut self) {
        self.close();
    }
}

impl Shared {
    fn answer(&self, id: &str, write: bool, keep: bool, make: impl FnOnce(&Waiting, &[u8]) -> Value) -> bool {
        let mut l = lock(&self.waiting);
        let Some(w) = l.iter_mut().find(|w| w.id == id && w.write == write && !w.answered) else { return false };
        w.answered = true;
        let m = format!("{}\n", make(w, &self.secret));
        let sent = w.line.write_all(m.as_bytes()).is_ok();
        // Dopo un sì il canale resta aperto per l'esito; dopo tutto il resto ha finito.
        if !(keep && sent) {
            let _ = w.line.shutdown(if sent { Shutdown::Write } else { Shutdown::Both });
        }
        sent
    }

    fn read(&self, c: Stream) {
        let (Ok(a), Ok(b)) = (c.try_clone(), c.try_clone()) else { return };
        lock(&self.lines).push(b);
        let _ = c.set_write_timeout(Some(Duration::from_secs(20)));
        let mut r = BufReader::new(a.take(MOST));
        let mut id = None;
        if !self.closed.load(Ordering::SeqCst) {
            id = self.first(&mut r, &c);
        }
        if let Some(id) = &id {
            // Poi l'esito, con la sua firma. Tutto il resto chiude il canale. Senza esito: scaduta, o chiusa a metà.
            let end = self.line(&mut r, "esito").and_then(|(v, _)| (v["id"] == **id).then_some(v));
            self.settle(id, end);
        }
        let _ = c.shutdown(Shutdown::Both);
    }
    /// Racconta l'esito, una volta sola: dal canale o dalla chiusura, chi arriva prima.
    fn settle(&self, id: &str, end: Option<Value>) {
        let w = { let mut l = lock(&self.waiting); l.iter().position(|w| w.id == id && w.write).map(|i| l.remove(i)) };
        if let Some(w) = w {
            (self.tell)(json!({ "tipo": "esito", "id": id, "risposta": w.answered, "esito": end }));
        }
    }
    fn line(&self, r: &mut impl BufRead, kind: &str) -> Option<(Value, String)> {
        let mut l = String::new();
        r.read_line(&mut l).ok().filter(|n| *n > 0)?;
        let m: Value = serde_json::from_str(&l).ok()?;
        let body = m["body"].as_str()?;
        if !valid(&self.secret, m["mac"].as_str()?, kind, body) {
            return None;
        }
        Some((serde_json::from_str(body).ok()?, body.to_string()))
    }
    /// La prima riga: una lettura o una richiesta. Torna il numero della richiesta, se c'è un esito da aspettare.
    fn first(&self, r: &mut impl BufRead, c: &Stream) -> Option<String> {
        let mut l = String::new();
        r.read_line(&mut l).ok().filter(|n| *n > 0)?;
        let m: Value = serde_json::from_str(&l).ok()?;
        let (body, sig) = (m["body"].as_str()?, m["mac"].as_str()?);
        let write = valid(&self.secret, sig, "richiesta", body);
        if !write && !valid(&self.secret, sig, "lettura", body) {
            return None;
        }
        let v: Value = serde_json::from_str(body).ok()?;
        let id = v["id"].as_str().filter(|s| !s.is_empty())?.to_string();
        if write && v["changes"].as_array().is_none_or(|c| c.is_empty()) {
            return None;
        }
        {
            let mut w = lock(&self.waiting);
            if w.iter().any(|w| w.id == id) {
                return None;
            }
            w.push(Waiting { id: id.clone(), body: body.into(), write, answered: false, line: c.try_clone().ok()? });
        }
        let news = if write {
            json!({ "tipo": "richiesta", "id": id, "steps": v["steps"], "changes": v["changes"], "undoable": v["undoable"] == true, "activates": v["activates"] == true })
        } else {
            json!({ "tipo": "lettura", "id": id, "look": v["look"], "args": v["args"] })
        };
        let heard = (self.tell)(news);
        if !heard {
            if write {
                self.answer(&id, true, false, |w, s| json!({ "decision": "no", "id": w.id, "mac": answer_mac(s, "no", &w.id, &w.body) }));
            }
            lock(&self.waiting).retain(|w| w.id != id);
            return None;
        }
        if write {
            return Some(id);
        }
        // Una lettura non ha esito: si aspetta che il server chiuda.
        let _ = std::io::copy(r, &mut std::io::sink());
        lock(&self.waiting).retain(|w| w.id != id);
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::mpsc::{channel, Receiver};

    fn gate() -> (Gate, Receiver<Value>) {
        let (tx, rx) = channel();
        let tx = Mutex::new(tx);
        (Gate::open(move |v| lock(&tx).send(v).is_ok()).unwrap(), rx)
    }
    /// Il lato del server, come in `gate.rs`.
    fn connect(g: &Gate) -> Stream {
        #[cfg(unix)]
        return Stream::connect(g.folder.join("s")).unwrap();
        #[cfg(not(unix))]
        Stream::connect(("127.0.0.1", std::fs::read_to_string(g.folder.join("porta")).unwrap().parse::<u16>().unwrap())).unwrap()
    }
    fn send(s: &mut Stream, secret: &[u8], kind: &str, body: &str) {
        s.write_all(format!("{}\n", json!({ "body": body, "mac": mac(secret, &format!("{kind}\n{body}")) })).as_bytes()).unwrap();
    }
    fn next(s: &Stream) -> Option<Value> {
        let mut l = String::new();
        BufReader::new(s.try_clone().unwrap()).read_line(&mut l).ok().filter(|n| *n > 0)?;
        serde_json::from_str(&l).ok()
    }
    const BODY: &str = r#"{"id":"r_1","steps":[],"changes":[{"table":"x"}],"undoable":true,"activates":false}"#;
    const WAIT: Duration = Duration::from_secs(5);

    #[test]
    fn a_yes_is_signed_for_that_request_and_waits_for_the_outcome() {
        let (g, rx) = gate();
        let secret = std::fs::read(g.folder.join("segreto")).unwrap();
        assert_eq!(secret.len(), 32);
        let mut s = connect(&g);
        send(&mut s, &secret, "richiesta", BODY);
        let r = rx.recv_timeout(WAIT).unwrap();
        assert_eq!((r["tipo"].as_str(), r["undoable"].as_bool()), (Some("richiesta"), Some(true)));
        assert!(!g.answer("r_2", "conferma") && !g.answer("r_1", "forse"));
        assert!(g.answer("r_1", "conferma"));
        // Una risposta sola.
        assert!(!g.answer("r_1", "no"));
        let a = next(&s).unwrap();
        assert_eq!(a["mac"], answer_mac(&secret, "conferma", "r_1", BODY));
        send(&mut s, &secret, "esito", r#"{"id":"r_1","ok":true}"#);
        let e = rx.recv_timeout(WAIT).unwrap();
        assert_eq!((e["esito"]["ok"].as_bool(), e["risposta"].as_bool()), (Some(true), Some(true)));
        let f = g.folder.clone();
        g.close();
        assert!(!f.exists());
    }

    #[test]
    fn a_no_ends_the_line_and_closing_is_a_no() {
        let (g, rx) = gate();
        let secret = std::fs::read(g.folder.join("segreto")).unwrap();
        let mut s = connect(&g);
        send(&mut s, &secret, "richiesta", BODY);
        rx.recv_timeout(WAIT).unwrap();
        assert!(g.answer("r_1", "no"));
        assert_eq!(next(&s).unwrap()["decision"], "no");
        drop(s);
        assert_eq!(rx.recv_timeout(WAIT).unwrap()["esito"], Value::Null);

        let mut s = connect(&g);
        send(&mut s, &secret, "richiesta", BODY);
        rx.recv_timeout(WAIT).unwrap();
        g.close();
        assert!(next(&s).is_none());
        let e = rx.recv_timeout(WAIT).unwrap();
        assert_eq!((e["esito"].is_null(), e["risposta"].as_bool()), (true, Some(false)));
    }

    #[test]
    fn a_wrong_signature_is_never_shown() {
        let (g, rx) = gate();
        for kind in ["richiesta", "esito"] {
            let mut s = connect(&g);
            send(&mut s, if kind == "esito" { &g.shared.secret } else { b"un altro segreto" }, kind, BODY);
            assert!(next(&s).is_none());
        }
        let mut s = connect(&g);
        s.write_all(b"non e' json\n").unwrap();
        assert!(next(&s).is_none());
        assert!(rx.try_recv().is_err());
    }

    #[test]
    fn reads_go_to_the_page_and_a_closed_gate_says_no() {
        let (g, rx) = gate();
        let secret = g.shared.secret;
        let mut s = connect(&g);
        let body = r#"{"id":"l_1","look":"chats_search","args":{"words":"panca"}}"#;
        send(&mut s, &secret, "lettura", body);
        assert_eq!(rx.recv_timeout(WAIT).unwrap()["args"]["words"], "panca");
        // Una lettura non si conferma.
        assert!(!g.answer("l_1", "conferma"));
        assert!(g.looked("l_1", &json!({ "chats": [] })));
        let a = next(&s).unwrap();
        assert_eq!(a["mac"], answer_mac(&secret, a["result"].as_str().unwrap(), "l_1", body));

        let deaf = Gate::open(|_| false).unwrap();
        let mut s = connect(&deaf);
        send(&mut s, &deaf.shared.secret, "richiesta", BODY);
        assert_eq!(next(&s).unwrap()["decision"], "no");
    }
}
