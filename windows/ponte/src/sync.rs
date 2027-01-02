//! Sincronizzazione della Desk per Windows: la logica di `apple/App/SyncKit.swift`, senza schermate.
//! La pagina chiede `sincro.*` e legge `sincro.stato`; i testi li compone lei. Chiave e token restano qui (`secret`).
//! La casella chiama «mac» il posto del computer e «iphone» quello del telefono: sono nomi del protocollo, validi anche qui.

use crate::secret;
use serde_json::{json, Value};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Condvar, Mutex, MutexGuard, OnceLock};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

const ME: &str = "mac";
const PHONE: &str = "iphone";
const PROOFS: &str = "consent-proofs";
const REMOVE_SERVER: &str = "sync.remove_server";

type Res = Result<Value, (String, String)>;

#[derive(Default)]
struct State {
    busy: bool,
    exchanging: bool,
    again: bool,
    message: Option<Value>,
    failed: bool,
    stop: Option<(String, String)>,
    code_note: Option<Value>,
    exchanged: u64,
    /// Cresce quando sono arrivati dati da un altro dispositivo: la pagina rilegge tutto.
    arrived: u64,
    /// Cresce quando un altro dispositivo ha chiesto di cancellare tutto.
    erased: u64,
    failures: u32,
    retry_at: Option<Instant>,
}

static STATE: OnceLock<(Mutex<State>, Condvar)> = OnceLock::new();
static TURN: AtomicU64 = AtomicU64::new(0);
/// Vero mentre si cancella tutto, e dopo se non si è riusciti a scollegarsi: nessuno scambio parte.
static HELD: AtomicBool = AtomicBool::new(false);
static TELL: OnceLock<Box<dyn Fn() + Send + Sync>> = OnceLock::new();

fn cell() -> &'static (Mutex<State>, Condvar) {
    STATE.get_or_init(Default::default)
}
fn st() -> MutexGuard<'static, State> {
    cell().0.lock().unwrap_or_else(|e| e.into_inner())
}
fn told() {
    cell().1.notify_all();
    if let Some(f) = TELL.get() {
        f();
    }
}
/// Chi vuole sapere quando lo stato è cambiato (l'app avvisa la pagina).
pub fn on_change(f: impl Fn() + Send + Sync + 'static) {
    let _ = TELL.set(Box::new(f));
}

fn core(cmd: &str, args: Value) -> Res {
    wellcraft_core::call(cmd, &args).map_err(|e| (e.code, e.message))
}
fn err(code: &str, message: &str) -> (String, String) {
    (code.into(), message.into())
}
fn link() -> Value {
    core("sync.status", json!({})).map(|v| v["link"].clone()).unwrap_or(Value::Null)
}
fn linked(l: &Value) -> bool {
    l["state"] == "linked"
}
fn keys() -> Option<(String, String)> {
    Some((secret::get("key")?, secret::get("token")?))
}
fn setting(key: &str) -> Option<String> {
    core("settings.get", json!({ "key": key })).ok()?["value"].as_str().filter(|s| !s.is_empty()).map(str::to_string)
}
fn set_setting(key: &str, value: &str) {
    let _ = core("settings.set", json!({ "key": key, "value": value }));
}
fn text(a: &Value, k: &str) -> String {
    a[k].as_str().unwrap_or("").trim().to_string()
}
/// Un messaggio per la pagina: il testo italiano, con i valori a parte così si traduce.
fn say(text: &str, values: &[Value]) -> Value {
    json!({ "testo": text, "valori": values })
}
fn trial() -> bool {
    crate::OPENED.get().and_then(|o| o.as_ref().ok()).is_some_and(|o| o.demo)
}
fn name() -> String {
    std::env::var("COMPUTERNAME").ok().filter(|n| !n.is_empty()).unwrap_or_else(|| "PC".into())
}

pub fn call(cmd: &str, a: &Value) -> Res {
    match cmd {
        "sincro.stato" => return Ok(status()),
        "sincro.indirizzi" => return Ok(json!(addresses())),
        "sincro.qr" => return qr(&text(a, "testo")),
        "sincro.avvia" => start(),
        "sincro.crea" => return create(a),
        "sincro.codice" => return code(a["per"].as_str().unwrap_or(PHONE), None),
        // `dopo`: ciò che si è appena scritto deve partire adesso, non bastano gli scambi già cominciati.
        "sincro.ora" => now(a["dopo"] == true),
        "sincro.riprendi" => resume()?,
        "sincro.scollega" => unlink()?,
        "sincro.spegni_casella" => {
            core("sync.host.stop", json!({}))?;
            set_setting("sync.host", "false");
        }
        "sincro.ripristina" => {
            let r = core("sync.conflicts.restore", json!({ "id": a["id"] }));
            let mut s = st();
            s.failed = r.is_err();
            s.message = Some(match r {
                Ok(_) => say("Versione rimessa. Viaggia anche sull'altro dispositivo.", &[]),
                Err(e) => say(&e.1, &[]),
            });
            s.arrived += 1;
        }
        // Una modifica fatta qui, o la finestra di nuovo in primo piano: si spedisce ciò che resta.
        "sincro.manda" => send(),
        "sincro.prove" => proofs(),
        "sincro.scollega_ia" => {
            set_setting(REMOVE_SERVER, "true");
            now(true);
            finish_disconnect();
        }
        _ => return Err(err("unknown_command", "Comando sconosciuto")),
    }
    told();
    Ok(status())
}

fn status() -> Value {
    let l = link();
    let host = core("sync.host.status", json!({})).unwrap_or(Value::Null);
    let summary = core("sync.summary", json!({})).unwrap_or(Value::Null);
    let review = core("sync.conflicts.list", json!({})).unwrap_or(json!([]));
    let no_key = linked(&l) && keys().is_none();
    let s = st();
    json!({
        "no_key": no_key, "link": l, "host": host, "summary": summary, "review": review, "busy": s.busy, "message": s.message, "failed": s.failed,
        "stop": s.stop.as_ref().map(|e| json!({ "code": e.0, "message": e.1 })), "code_note": s.code_note, "exchanged": s.exchanged, "arrived": s.arrived,
        "erased": s.erased, "hosting": hosting().is_some(), "trial": trial(),
    })
}

// ── Casella accesa dentro questo computer

fn dir() -> String {
    crate::root().map(|r| r.join("Casella").to_string_lossy().into_owned()).unwrap_or_default()
}
fn hosting() -> Option<String> {
    (setting("sync.host").as_deref() == Some("true")).then(|| setting("sync.host_listen")).flatten()
}
fn start_host() {
    let on = core("sync.host.status", json!({})).is_ok_and(|h| h["running"] == true);
    if let Some(listen) = hosting().filter(|_| !on) {
        let _ = core("sync.host.start", json!({ "dir": dir(), "listen": listen }));
    }
}

/// «mio-server» diventa «http://mio-server:7078».
fn relay_address(t: &str) -> String {
    let t = t.trim().trim_end_matches('/');
    if t.is_empty() {
        return String::new();
    }
    let s = if t.contains("://") { t.to_string() } else { format!("http://{t}") };
    let host = s.strip_prefix("http://").map(|r| r.split('/').next().unwrap_or(""));
    match host {
        Some(h) if port(h).is_none() => s.replacen(h, &format!("{h}:7078"), 1),
        _ => s,
    }
}
fn port(host: &str) -> Option<u16> {
    host.rsplit(']').next()?.rsplit_once(':')?.1.parse().ok()
}
/// Il server per l'IA gira accanto alla casella, e lì la raggiunge su 127.0.0.1. Se la casella è qui, usa l'indirizzo di qui.
fn relay_for(peer: &str, relay: &str, here: bool) -> String {
    if peer != "server" || here {
        return relay.to_string();
    }
    let host = relay.split("://").nth(1).unwrap_or(relay).split('/').next().unwrap_or("");
    format!("http://127.0.0.1:{}", port(host).unwrap_or(7078))
}

/// Indirizzi su cui la casella può ascoltare: Tailscale e rete di casa. Nessun pacchetto parte: si chiede solo a Windows
/// da quale indirizzo si uscirebbe.
fn addresses() -> Vec<Value> {
    use std::net::{IpAddr, Ipv4Addr, ToSocketAddrs, UdpSocket};
    let mut all: Vec<Ipv4Addr> = vec![];
    for to in ["100.100.100.100", "192.168.255.254", "10.255.255.254", "172.31.255.254", "192.0.2.1"] {
        let ip = UdpSocket::bind("0.0.0.0:0").and_then(|s| s.connect((to, 9)).and_then(|_| s.local_addr()));
        if let Ok(IpAddr::V4(ip)) = ip.map(|a| a.ip()) {
            all.push(ip);
        }
    }
    if let Ok(l) = (name().as_str(), 0).to_socket_addrs() {
        all.extend(l.filter_map(|a| if let IpAddr::V4(ip) = a.ip() { Some(ip) } else { None }));
    }
    let mut out: Vec<(bool, Ipv4Addr)> = vec![];
    for ip in all {
        let o = ip.octets();
        let tail = o[0] == 100 && (64..128).contains(&o[1]);
        if (tail || ip.is_private()) && !out.iter().any(|x| x.1 == ip) {
            out.push((tail, ip));
        }
    }
    out.sort_by_key(|x| !x.0);
    out.iter().map(|(t, ip)| json!({ "nome": if *t { "Tailscale" } else { "Rete di casa" }, "ip": ip.to_string() })).collect()
}

/// Il disegno del codice QR: lato e tracciato SVG dei quadretti.
fn qr(t: &str) -> Res {
    let q = qrcodegen::QrCode::encode_text(t, qrcodegen::QrCodeEcc::Medium).map_err(|_| err("qr", "Il codice è troppo lungo per un QR."))?;
    let mut d = String::new();
    for y in 0..q.size() {
        for x in 0..q.size() {
            if q.get_module(x, y) {
                d += &format!("M{x} {y}h1v1h-1z");
            }
        }
    }
    Ok(json!({ "lato": q.size(), "d": d }))
}

// ── Gruppo e codici

/// `{qui, indirizzo, porta, remoto, token}` → `{codice}`
fn create(a: &Value) -> Res {
    let mut url = relay_address(&text(a, "remoto"));
    let mut token = text(a, "token");
    if a["qui"] == true {
        let listen = format!("{}:{}", text(a, "indirizzo"), a["porta"].as_u64().unwrap_or(7077));
        let open = || match core("sync.host.start", json!({ "dir": dir(), "listen": listen, "owner": ME })) {
            Err(e) if e.0 == "already_running" => Ok(Value::Null),
            r => r,
        };
        let mut r = open()?;
        // Il token del proprietario si vede una volta sola, e scollegandosi si butta: una casella rimasta da prima non si aprirebbe più. I suoi blocchi
        // sono cifrati con una chiave che non c'è più: si mette da parte e se ne fa una nuova.
        if r["owner_token"].is_null() && secret::get("token").is_none() {
            core("sync.host.stop", json!({}))?;
            let old = std::path::PathBuf::from(dir()).with_file_name("Casella-precedente");
            let _ = std::fs::remove_dir_all(&old);
            std::fs::rename(dir(), &old).map_err(|e| err("host", &format!("Casella non avviata: {e}")))?;
            r = open()?;
        }
        url = match r["url"].as_str() {
            Some(u) => u.to_string(),
            None => core("sync.host.status", json!({}))?["url"].as_str().map(str::to_string).unwrap_or(format!("http://{listen}")),
        };
        if let Some(t) = r["owner_token"].as_str().map(str::to_string).or_else(|| secret::get("token")) {
            token = t;
        }
        set_setting("sync.host", "true");
        set_setting("sync.host_listen", &listen);
    }
    if url.is_empty() || token.is_empty() {
        return Err(err("invalid_argument", "Servono l'indirizzo della casella e il token del proprietario."));
    }
    let me = core("sync.relay.me", json!({ "relay": url, "token": token }))?;
    let slot = me["label"].as_str().unwrap_or(ME).to_string();
    let k = core("sync.make_key", json!({}))?;
    let (Some(key), Some(group)) = (k["key"].as_str(), k["group"].as_str()) else { return Err(err("core", "Chiave non creata")) };
    if !(secret::set("key", key) && secret::set("token", &token)) {
        return Err(err("keychain", "Windows non conserva la chiave: nulla è stato collegato."));
    }
    if matches!(link()["state"].as_str(), Some("linked" | "paused")) {
        core("sync.unlink", json!({}))?;
    }
    core("sync.link", json!({ "key": key, "group": group, "relay": url, "slot": slot }))?;
    HELD.store(false, Ordering::SeqCst);
    let c = code(PHONE, Some(()));
    follow(true);
    told();
    c
}

/// Un codice nuovo per un altro dispositivo, o per il server dell'IA. `fresh`: il gruppo è appena nato.
fn code(peer: &str, fresh: Option<()>) -> Res {
    let (key, token) = keys().ok_or_else(|| err("not_linked", "Questo dispositivo non è collegato."))?;
    let l = link();
    let (relay, group) = (text(&l, "relay"), text(&l, "group_id"));
    let ai = peer == "server";
    st().code_note = None;
    let own = core("sync.summary", json!({}))?["own"].as_i64().unwrap_or(0);
    if ai {
        set_setting(REMOVE_SERVER, "false");
    } else if own > 0 && crate::archivio::safety_copy("prima-di-collegare").is_none() {
        return Err(err("no_copy", "La copia dei dati di questo dispositivo non è riuscita, e senza non unisco nulla. Libera un po’ di spazio e riprova."));
    }
    let made = core("sync.relay.new_access", json!({ "relay": relay, "token": token, "label": peer, "fresh": fresh.is_some() || ai }))?;
    let Some(theirs) = made["token"].as_str() else { return Err(err("relay_error", "La casella non ha creato il dispositivo.")) };
    let host = core("sync.host.status", json!({})).unwrap_or(Value::Null);
    let here = host["running"] == true && host["url"] == l["relay"];
    let mut args = json!({ "key": key, "group": group, "relay": relay_for(peer, &relay, here), "slot": made["label"].as_str().unwrap_or(peer), "token": theirs });
    if !ai {
        args["name"] = json!(name());
        args["trial"] = json!(trial());
        args["own"] = json!(own);
    }
    let c = core("sync.pairing.make", args)?;
    let mut note = vec![];
    if let Some(v) = made["valid_s"].as_i64() {
        note.push(say("Vale %lld minuti.", &[json!(v / 60)]));
    } else if made["expires"] == true {
        note.push(say("Il codice vale un giorno.", &[]));
    }
    if made["keeps"] == true {
        note.push(say("Se un dispositivo è già collegato, continua a funzionare finché il codice nuovo non viene usato.", &[]));
    }
    st().code_note = (!note.is_empty()).then(|| json!(note));
    told();
    Ok(json!({ "codice": c["code"] }))
}

// ── Scambio

/// Il turno di chi scambia: si lascia anche se il nucleo va in errore a metà.
struct Turn;
impl Turn {
    fn wait() -> Turn {
        let mut s = st();
        while s.exchanging {
            s = cell().1.wait(s).unwrap_or_else(|e| e.into_inner());
        }
        s.exchanging = true;
        Turn
    }
    fn try_now() -> Option<Turn> {
        let mut s = st();
        if s.exchanging {
            s.again = true;
            return None;
        }
        s.exchanging = true;
        Some(Turn)
    }
}
impl Drop for Turn {
    fn drop(&mut self) {
        st().exchanging = false;
        cell().1.notify_all();
    }
}

/// Gli scambi fermi: quello in corso è finito e un altro non parte finché non si decide.
pub(crate) struct Held(Turn);
pub(crate) fn hold() -> Held {
    HELD.store(true, Ordering::SeqCst);
    TURN.fetch_add(1, Ordering::SeqCst);
    Held(Turn::wait())
}
/// Uno scambio in corso, per le prove: finché vive nessun altro parte.
#[cfg(test)]
pub(crate) fn exchanging() -> impl Sized {
    Turn::wait()
}
impl Held {
    /// Non si è cancellato nulla: si torna a scambiare.
    pub(crate) fn release(self) {
        HELD.store(false, Ordering::SeqCst);
        drop(self.0);
        follow(true);
    }
    /// Dopo la cancellazione. Falso se non si è riusciti: gli scambi restano fermi, e senza la chiave non ripartono nemmeno riaprendo l'app.
    pub(crate) fn unlink(self) -> bool {
        let off = matches!(link()["state"].as_str(), Some("unlinked")) || core("sync.unlink", json!({})).is_ok();
        forget_link(off)
    }
}
/// Via la chiave e il token. `off`: il nucleo si è scollegato.
fn forget_link(off: bool) -> bool {
    TURN.fetch_add(1, Ordering::SeqCst);
    secret::delete("key");
    secret::delete("token");
    let done = off && keys().is_none();
    HELD.store(!done, Ordering::SeqCst);
    let mut s = st();
    s.exchanged = 0;
    s.stop = None;
    s.code_note = None;
    s.failed = false;
    s.message = None;
    done
}

/// I blocchi ricevuti dagli altri dispositivi: il nucleo li conta uno per uno, anche se poi il giro non riesce.
fn blocks_in() -> i64 {
    link()["peers"].as_array().into_iter().flatten().filter_map(|p| p["blocks"].as_i64()).sum()
}

fn exchange(turn: &Turn, key: &str, token: &str) -> Res {
    exchange_by(turn, || core("sync.run", json!({ "key": key, "token": token })))
}
fn exchange_by(_turn: &Turn, run: impl FnOnce() -> Res) -> Res {
    if HELD.load(Ordering::SeqCst) {
        return Err(err("held", "La sincronizzazione è ferma: questo dispositivo è da scollegare."));
    }
    let before = blocks_in();
    let r = run();
    match &r {
        Ok(v) => {
            {
                let mut s = st();
                if s.failed {
                    s.failed = false;
                    s.message = None;
                }
                s.stop = None;
                s.failures = 0;
                s.retry_at = None;
                s.exchanged += 1;
                if v["applied"].as_i64().unwrap_or(0) > 0 || v["conflicts"].as_i64().unwrap_or(0) > 0 {
                    s.arrived += 1;
                }
                if v["erased"] == true {
                    s.erased += 1;
                }
            }
            if v["erased"] == true {
                crate::archivio::erased_elsewhere();
            }
            finish_disconnect();
        }
        Err(e) => {
            // La rete può cadere dopo che qualcosa è già arrivato: il giro dopo non lo ridice, quindi si guarda adesso.
            let came = blocks_in() > before;
            {
                let mut s = st();
                s.failed = true;
                s.stop = Some(e.clone());
                if came {
                    s.arrived += 1;
                }
            }
            slower();
            // All'avvio la rete poteva non esserci ancora: la casella di questo computer si riaccende appena si può.
            if e.0 == "network" {
                start_host();
            }
        }
    }
    told();
    r
}

fn slower() {
    let mut s = st();
    s.failures += 1;
    s.retry_at = Some(Instant::now() + Duration::from_secs((5u64 << (s.failures.min(6) - 1)).min(120)));
}

/// «Sincronizza ora»: con il suo esito a schermo. Con `after` si aspetta la fine di quello in corso e se ne fa uno nuovo: solo così l'esito parla di
/// ciò che è stato scritto prima di chiederlo.
fn now(after: bool) {
    if !claim(after) {
        return;
    }
    let Some((key, token)) = keys() else {
        let mut s = st();
        s.busy = false;
        s.failed = true;
        s.message = Some(say("Mancano le credenziali di questo dispositivo: collegalo di nuovo.", &[]));
        cell().1.notify_all();
        return;
    };
    told();
    let r = exchange(&Turn::wait(), &key, &token);
    let mut s = st();
    s.busy = false;
    s.failed = r.is_err();   // anche quando gli scambi sono fermi e non è partito niente
    s.message = Some(match r {
        Ok(v) => json!({ "ricevute": v["applied"], "inviate": v["sent_rows"], "diverse": v["conflicts"], "ancora": v["more"] }),
        Err(e) => say(&e.1, &[]),
    });
    cell().1.notify_all();
}
/// Prende il posto di «Sincronizza ora». Falso se un altro lo sta già facendo e non serve aspettarlo.
fn claim(after: bool) -> bool {
    let mut s = st();
    while s.busy {
        if !after { return false }
        s = cell().1.wait(s).unwrap_or_else(|e| e.into_inner());
    }
    s.busy = true;
    s.message = None;
    true
}

fn quietly() {
    if HELD.load(Ordering::SeqCst) { return }
    let Some((key, token)) = keys() else { return };
    let Some(turn) = Turn::try_now() else { return };
    loop {
        st().again = false;
        match exchange(&turn, &key, &token) {
            Ok(v) if v["more"] == true => {}
            Ok(_) if st().again => {}
            Ok(_) => break,
            Err(e) => {
                st().message = (e.0 != "relay_closing").then(|| say(&e.1, &[]));
                break;
            }
        }
    }
}

fn send() {
    let wait = st().retry_at.is_some_and(|t| Instant::now() < t);
    let l = link();
    if linked(&l) && !wait && l["to_send"].as_i64().unwrap_or(0) > 0 {
        quietly();
    }
}

/// Tiene la linea con la casella: appena un altro dispositivo scrive, si scambia. `restart` ne apre una nuova subito.
fn follow(restart: bool) {
    static RUNNING: Mutex<Option<u64>> = Mutex::new(None);
    let mut running = RUNNING.lock().unwrap_or_else(|e| e.into_inner());
    if restart {
        *running = None;
        let mut s = st();
        s.failures = 0;
        s.retry_at = None;
    }
    if HELD.load(Ordering::SeqCst) || running.is_some() || !linked(&link()) || keys().is_none() {
        return;
    }
    let mine = TURN.fetch_add(1, Ordering::SeqCst) + 1;
    *running = Some(mine);
    drop(running);
    std::thread::spawn(move || {
        let current = || TURN.load(Ordering::SeqCst) == mine;
        let mut first = true;
        while current() && linked(&link()) {
            let Some((key, token)) = keys() else { break };
            let pause = st().retry_at.map(|t| t.saturating_duration_since(Instant::now())).filter(|d| !d.is_zero());
            if let Some(d) = pause {
                std::thread::sleep(d.min(Duration::from_secs(1)));
                first = true;
                continue;
            }
            if first {
                quietly();
                first = false;
                if st().retry_at.is_some() {
                    first = true;
                }
                continue;
            }
            // Qui si aspetta soltanto: il nucleo non riceve e non scrive niente, quindi un errore non perde nulla. Scambia `quietly`.
            match core("sync.run", json!({ "key": key, "token": token, "wait_s": 25 })) {
                _ if !current() => break,
                Ok(r) => {
                    first = r["new"] == true;
                    if r["held"] != true {
                        first = true;
                        std::thread::sleep(Duration::from_secs(5));
                    }
                }
                Err(_) => {
                    slower();
                    first = true;
                }
            }
        }
        let mut r = RUNNING.lock().unwrap_or_else(|e| e.into_inner());
        if *r == Some(mine) {
            *r = None;
        }
    });
}

/// All'avvio dell'app, e quando la finestra torna in primo piano: chi riapre non aspetta la pausa di un errore vecchio.
fn start() {
    start_host();
    let failed = st().failures > 0;
    follow(failed);
    std::thread::spawn(finish_proofs);
}

fn resume() -> Result<(), (String, String)> {
    let key = secret::get("key").ok_or_else(|| err("no_key", "Manca la chiave di questo dispositivo: collegalo di nuovo."))?;
    core("sync.resume", json!({ "key": key }))?;
    now(true);
    follow(true);
    Ok(())
}

fn unlink() -> Result<(), (String, String)> {
    proofs();
    core("sync.unlink", json!({}))?;
    forget_link(true);
    let mut s = st();
    s.message = Some(say("Dispositivo scollegato. I dati qui restano; l'altro dispositivo non riceve più nulla da qui.", &[]));
    Ok(())
}

// ── Consensi e server dell'IA

/// Le scelte sui consensi che un server su Internet non ha ancora: si mettono da parte prima di scollegare e si riprova.
fn proofs() {
    let relay = text(&link(), "relay");
    let Some(token) = secret::get("token").filter(|_| relay.starts_with("https://")) else { return };
    let Some(body) = core("sync.net.proofs", json!({})).ok().and_then(|p| p["body"].as_str().map(str::to_string)) else { return };
    let at = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
    if secret::set(PROOFS, &json!({ "relay": relay, "token": token, "body": body, "at": at }).to_string()) {
        std::thread::spawn(finish_proofs);
    }
}
fn finish_proofs() {
    let Some(saved) = secret::get(PROOFS) else { return };
    let v: Value = serde_json::from_str(&saved).unwrap_or(Value::Null);
    let age = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0).saturating_sub(v["at"].as_u64().unwrap_or(0));
    // Oltre un mese non si tengono: il token non deve restare qui per sempre.
    if age < 30 * 86_400 {
        if let Err(e) = core("sync.relay.proofs", json!({ "relay": v["relay"], "token": v["token"], "body": v["body"] })) {
            if e.0 != "relay_unauthorized" {
                return;
            }
        }
    }
    if secret::get(PROOFS).as_deref() == Some(&saved) {
        secret::delete(PROOFS);
    }
}
/// Toglie dalla casella il posto del server dell'IA, quando ha restituito ciò che l'IA ha scritto.
fn finish_disconnect() {
    if setting(REMOVE_SERVER).as_deref() != Some("true") {
        return;
    }
    let (relay, Some(token)) = (text(&link(), "relay"), secret::get("token")) else { return };
    let at = json!({ "relay": relay, "token": token });
    let Ok(d) = core("sync.relay.devices", at.clone()) else { return };
    let there = d["devices"].as_array().is_some_and(|l| l.iter().any(|x| x["label"] == "server"));
    if !there {
        return set_setting(REMOVE_SERVER, "false");
    }
    if !core("privacy.get", json!({ "lang": "it" })).is_ok_and(|p| p["server_done"] == true) {
        return;
    }
    if core("sync.relay.remove_device", json!({ "relay": relay, "token": token, "label": "server" })).is_ok() {
        set_setting(REMOVE_SERVER, "false");
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    #[test]
    fn addresses_are_completed_like_on_the_mac() {
        assert_eq!(relay_address(" mio-server/ "), "http://mio-server:7078");
        assert_eq!(relay_address("http://10.0.0.2:9000"), "http://10.0.0.2:9000");
        assert_eq!(relay_address("https://relay.example"), "https://relay.example");
        assert_eq!(relay_address(""), "");
        assert_eq!(relay_for("server", "http://100.64.0.1:7077", false), "http://127.0.0.1:7077");
        assert_eq!(relay_for("server", "http://100.64.0.1:7077", true), "http://100.64.0.1:7077");
        assert_eq!(relay_for("iphone", "http://a:1", false), "http://a:1");
    }

    /// Chiamata dall'unico test che apre l'archivio, con un collegamento acceso.
    fn an_exchange_asked_after_a_change_waits_and_starts_anew() {
        assert!(claim(false));   // uno scambio con l'esito a schermo è in corso
        let before = st().exchanged;
        now(false);
        assert_eq!(st().exchanged, before, "un secondo clic non ne chiede un altro");
        std::thread::scope(|t| {
            let asked = t.spawn(|| call("sincro.ora", &json!({ "dopo": true })).unwrap());
            std::thread::sleep(Duration::from_millis(200));
            assert!(!asked.is_finished(), "non risponde con l'esito di quello di prima");
            st().busy = false;
            cell().1.notify_all();
            let s = asked.join().unwrap();
            assert!(s["exchanged"].as_u64().unwrap() > before && s["failed"] == false && s["busy"] == false, "{s}");
        });
    }

    #[test]
    fn a_code_becomes_a_square() {
        let q = qr("WCSYNC1.prova").unwrap();
        assert!(q["lato"].as_i64().unwrap() >= 21 && q["d"].as_str().unwrap().starts_with("M0 0h1v1h-1z"));
    }

    /// La rete cade dopo che è arrivata la richiesta di cancellare tutto: la pagina rilegge, la domanda compare, e il sì toglie gli avvisi. I file, che con i dati di prova non si toccano, li guardano le due prove di interrotta.rs.
    fn a_failed_exchange_still_tells_what_has_arrived(key: &str) {
        use wellcraft_core::{dispatch, privacy, store};
        let turn = Turn::wait();   // nessun altro scambio intanto
        let down = || -> Res { Err(err("network", "Casella non raggiungibile")) };
        let seen = || { let s = st(); (s.arrived, s.erased, s.failed, s.stop.as_ref().map(|e| e.0.clone())) };

        // Niente di ricevuto: si vede l'errore e non si rilegge nulla.
        let (arrived, erased, ..) = seen();
        assert_eq!(exchange_by(&turn, down).unwrap_err().0, "network");
        assert_eq!(seen(), (arrived, erased, true, Some("network".into())));

        let phone = store::open(":memory:").unwrap();
        let on = |cmd: &str, a: Value| dispatch(&phone, cmd, &a).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message));
        phone.execute("INSERT INTO privacy_choices (purpose, granted, at, version, text_hash, gid, edition) VALUES ('daily', 1, '2026-12-01T00:00:00', ?1, '', 'prova-daily', ?2)", (privacy::VERSION, privacy::EDITION)).unwrap();
        on("sync.link", json!({ "key": key, "group": link()["group_id"], "relay": "http://127.0.0.1:9", "slot": PHONE }));
        on("system.erase_everywhere", json!({}));
        let r = exchange_by(&turn, || {
            let mut sent = 0;
            loop {
                let o = on("sync.net.outgoing", json!({ "key": key }));
                if o.is_null() { break }
                core("sync.net.incoming", json!({ "key": key, "blob": o["blob"] }))?;
                on("sync.net.sent", json!({ "n": o["n"], "cursor": o["cursor"], "since": o["since"], "hello": o["hello"], "ret": o["ret"] }));
                sent += 1;
            }
            assert!(sent > 0, "il telefono non ha mandato niente");
            down()
        });
        assert_eq!(r.unwrap_err().0, "network", "l'errore si vede come prima");
        assert_eq!(seen(), (arrived + 1, erased, true, Some("network".into())), "una volta sola, anche con più blocchi");

        // Non si è ancora cancellato niente: aspetta la persona. Il suo sì non passa dalla rete, e da lì partono file e avvisi.
        assert_eq!(core("sync.erase.asked", json!({})).unwrap()["asked"], true);
        let root = crate::root().unwrap();
        std::fs::write(root.join("avvisi.json"), r#"{"codici":{"prova":{}},"lingua":"it"}"#).unwrap();
        crate::interrotta::tests::a_request_still_waiting_removes_nothing();
        let yes = crate::call("sync.erase.confirm", json!({}));
        crate::interrotta::tests::a_request_already_answered_is_finished();
        assert_eq!((&yes["ok"], &yes["data"]["erased"]), (&json!(true), &json!(true)), "{yes}");
        assert_eq!(std::fs::read_to_string(root.join("avvisi.json")).unwrap(), "{}", "un avviso segnerebbe ancora una dose");
    }

    /// Chiamata dalla prova dell'archivio, dopo la cancellazione.
    pub fn held_exchanges_do_not_start() {
        call("sincro.crea", &json!({ "qui": true, "indirizzo": "127.0.0.1", "porta": 0 })).unwrap();
        let (key, token) = keys().unwrap();
        let h = hold();
        assert_eq!(exchange(&h.0, &key, &token).unwrap_err().0, "held");
        h.release();
        assert!(exchange(&Turn::wait(), &key, &token).is_ok());
        a_failed_exchange_still_tells_what_has_arrived(&key);
        assert!(exchange(&Turn::wait(), &key, &token).is_ok());
        // Il nucleo non si scollega: la chiave va via lo stesso e gli scambi restano fermi.
        drop(hold());
        assert!(!forget_link(false) && keys().is_none());
        assert_eq!(exchange(&Turn::wait(), &key, &token).unwrap_err().0, "held");
        call("sincro.scollega", &json!({})).unwrap();
        assert!(!HELD.load(Ordering::SeqCst));
    }

    /// Chiamata dall'unico test che apre l'archivio (`crate::tests`).
    pub fn links_here_makes_a_code_and_exchanges() {
        let r = call("sincro.crea", &json!({ "qui": true, "indirizzo": "127.0.0.1", "porta": 0 })).unwrap();
        let c = r["codice"].as_str().unwrap();
        let p = core("sync.pairing.parse", json!({ "code": c })).unwrap();
        assert_eq!((p["slot"].as_str(), p["trial"].as_bool()), (Some("iphone"), Some(true)));
        let s = call("sincro.ora", &json!({})).unwrap();
        assert_eq!((s["link"]["state"].as_str(), s["failed"].as_bool(), s["busy"].as_bool()), (Some("linked"), Some(false), Some(false)), "{s}");
        assert!(s["exchanged"].as_u64().unwrap() > 0 && s["message"]["inviate"].is_number());
        an_exchange_asked_after_a_change_waits_and_starts_anew();
        let shown = s.to_string();
        assert!(!shown.contains(&secret::get("key").unwrap()) && !shown.contains(&secret::get("token").unwrap()));
        let s = call("sincro.scollega", &json!({})).unwrap();
        assert_ne!(s["link"]["state"], "linked");
        assert!(keys().is_none());
        assert_eq!(call("sincro.spegni_casella", &json!({})).unwrap()["host"]["running"], false);
    }
}
