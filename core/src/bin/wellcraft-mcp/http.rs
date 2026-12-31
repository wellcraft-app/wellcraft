//! Modalità remota di `wellcraft-mcp`: Streamable HTTP su un solo indirizzo (`/mcp`).
//!
//! Solo libreria standard: il parser HTTP è volutamente stretto (una richiesta per connessione, niente
//! keep-alive, niente `Transfer-Encoding` diverso da `chunked`, niente `Content-Length` doppi) così che sia
//! leggibile per intero. La logica dei comandi è quella dello stdio: si chiama `handle()`.
//!
//! Limiti: dimensione di intestazioni e corpo, tempo per richiesta, connessioni contemporanee, frequenza.
//! `Host` e `Origin` si controllano su ogni richiesta (protezione da DNS rebinding e da pagine web estranee).

use crate::{handle, tools};
use serde_json::{json, Value};
use std::io::{Read, Write};
use std::net::{IpAddr, SocketAddr, TcpListener, TcpStream};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};
use wellcraft_core::Connection;

pub const MAX_HEADER_BYTES: usize = 16 * 1024;
pub const MAX_HEADERS: usize = 64;
/// Versioni del protocollo che il server accetta nell'intestazione `MCP-Protocol-Version`.
/// 2026-07-28 non c'è di proposito: cambia il protocollo (niente `initialize`, intestazioni `Mcp-Method`).
pub const PROTOCOL_VERSIONS: &[&str] = &["2025-03-26", "2025-06-18", "2025-11-25"];

pub struct Limits {
    pub max_body: usize,
    pub max_oauth_body: usize,
    pub max_conns: usize,
    /// Richieste al minuto su `/mcp` (e un decimo, almeno 5, sugli endpoint OAuth).
    pub rate_per_min: u32,
    pub request_timeout: Duration,
}

impl Default for Limits {
    fn default() -> Self {
        Limits { max_body: 2 * 1024 * 1024, max_oauth_body: 16 * 1024, max_conns: 32, rate_per_min: 120, request_timeout: Duration::from_secs(20) }
    }
}

pub struct Config {
    /// Nomi di host ammessi nell'intestazione `Host` e in `Origin` (minuscoli, senza porta).
    pub allowed_hosts: Vec<String>,
    pub limits: Limits,
    /// Se false, gli strumenti che scrivono sono rifiutati qualunque sia l'interruttore nell'archivio.
    pub allow_writes: bool,
    /// L'archivio è di una persona invitata: ogni IA vale solo col suo consenso.
    pub guest: bool,
}

pub struct Ctx {
    pub cfg: Config,
    pub db: Mutex<Connection>,
    pub oauth: Option<crate::oauth::OAuth>,
    /// Se il server è un dispositivo della sincronizzazione.
    pub device: Option<crate::device::Device>,
    /// Dove mettere le credenziali di un collegamento fatto dalla pagina `/collega`. `None`: la pagina non c'è.
    pub pair_path: Option<String>,
    /// Richieste a `/mcp` con un token valido.
    pub mcp_bucket: Bucket,
    /// Richieste a `/mcp` senza token valido: un secchio a parte, così un estraneo non consuma quello di chi ha il token.
    pub anon_bucket: Bucket,
    pub conns: AtomicUsize,
}

impl Ctx {
    pub fn new(cfg: Config, db: Connection, oauth: Option<crate::oauth::OAuth>) -> Self {
        let per_min = cfg.limits.rate_per_min;
        let anon = (per_min / 4).max(2);
        Ctx {
            cfg,
            db: Mutex::new(db),
            oauth,
            device: None,
            pair_path: None,
            mcp_bucket: Bucket::per_minute(per_min, per_min.min(30)),
            anon_bucket: Bucket::per_minute(anon, anon.min(10)),
            conns: AtomicUsize::new(0),
        }
    }
}

pub fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

// ---------- Limite di frequenza ----------

/// Secchio di gettoni. Dietro Tailscale Funnel tutti arrivano dal loopback: il limite è globale, non per indirizzo.
pub struct Bucket {
    capacity: f64,
    per_sec: f64,
    state: Mutex<(f64, Instant)>,
}

impl Bucket {
    pub fn per_minute(n: u32, burst: u32) -> Self {
        let capacity = f64::from(burst.max(1));
        Bucket { capacity, per_sec: f64::from(n) / 60.0, state: Mutex::new((capacity, Instant::now())) }
    }
    pub fn allow(&self) -> bool {
        let mut s = lock(&self.state);
        let now = Instant::now();
        s.0 = (s.0 + now.duration_since(s.1).as_secs_f64() * self.per_sec).min(self.capacity);
        s.1 = now;
        if s.0 >= 1.0 {
            s.0 -= 1.0;
            true
        } else {
            false
        }
    }
}

// ---------- Indirizzo di ascolto ----------

pub fn is_loopback(ip: IpAddr) -> bool {
    ip.is_loopback()
}

/// `0.0.0.0` e `::` si rifiutano sempre; altri indirizzi non loopback solo se OAuth è configurato.
pub fn parse_bind(text: &str, oauth: bool) -> Result<SocketAddr, String> {
    let addr: SocketAddr = text.parse().map_err(|_| format!("Indirizzo non valido: {text} (serve IP:PORTA, per esempio 127.0.0.1:8787)"))?;
    if addr.ip().is_unspecified() {
        return Err("Ascolto su tutte le interfacce (0.0.0.0, ::) rifiutato: indica un indirizzo preciso.".into());
    }
    if addr.ip().is_multicast() || addr.ip() == IpAddr::from([255, 255, 255, 255]) {
        return Err("Indirizzo di ascolto non ammesso.".into());
    }
    if !is_loopback(addr.ip()) && !oauth {
        return Err("Fuori dal loopback il server parte solo con OAuth configurato (variabile WELLCRAFT_MCP_PASSPHRASE).".into());
    }
    Ok(addr)
}

// ---------- Richiesta e risposta ----------

pub struct Request {
    pub method: String,
    pub path: String,
    pub query: String,
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
}

impl Request {
    pub fn header(&self, name: &str) -> Option<&str> {
        self.headers.iter().find(|(n, _)| n == name).map(|(_, v)| v.as_str())
    }
}

pub struct Response {
    pub status: u16,
    pub headers: Vec<(&'static str, String)>,
    pub body: Vec<u8>,
}

impl Response {
    pub fn new(status: u16) -> Self {
        Response { status, headers: Vec::new(), body: Vec::new() }
    }
    pub fn header(mut self, name: &'static str, value: impl Into<String>) -> Self {
        self.headers.push((name, value.into()));
        self
    }
    pub fn json(status: u16, value: &Value) -> Self {
        let mut r = Response::new(status).header("Content-Type", "application/json");
        r.body = value.to_string().into_bytes();
        r
    }
    pub fn html(status: u16, body: String) -> Self {
        let mut r = Response::new(status).header("Content-Type", "text/html; charset=utf-8");
        r.body = body.into_bytes();
        r
    }
    pub fn text(status: u16, body: &str) -> Self {
        let mut r = Response::new(status).header("Content-Type", "text/plain; charset=utf-8");
        r.body = body.as_bytes().to_vec();
        r
    }
    pub fn rpc_error(status: u16, code: i64, message: &str) -> Self {
        Response::json(status, &json!({ "jsonrpc": "2.0", "id": null, "error": { "code": code, "message": message } }))
    }
}

fn reason(status: u16) -> &'static str {
    match status {
        100 => "Continue",
        200 => "OK",
        201 => "Created",
        202 => "Accepted",
        302 => "Found",
        400 => "Bad Request",
        401 => "Unauthorized",
        403 => "Forbidden",
        404 => "Not Found",
        405 => "Method Not Allowed",
        408 => "Request Timeout",
        413 => "Content Too Large",
        415 => "Unsupported Media Type",
        429 => "Too Many Requests",
        431 => "Request Header Fields Too Large",
        501 => "Not Implemented",
        503 => "Service Unavailable",
        505 => "HTTP Version Not Supported",
        _ => "Error",
    }
}

fn write_response(stream: &mut TcpStream, r: &Response, head_only: bool) {
    let mut out = format!("HTTP/1.1 {} {}\r\n", r.status, reason(r.status));
    for (n, v) in &r.headers {
        // Un valore con a capo spezzerebbe la risposta: non deve poter arrivare qui, ma si controlla.
        if v.contains(['\r', '\n']) {
            continue;
        }
        out.push_str(&format!("{n}: {v}\r\n"));
    }
    // `no-referrer` va bene ovunque tranne sulla pagina di consenso: lì fa inviare al browser `Origin: null` sul modulo.
    let referrer = if r.headers.iter().any(|(n, _)| n.eq_ignore_ascii_case("Referrer-Policy")) { "" } else { "Referrer-Policy: no-referrer\r\n" };
    out.push_str(&format!(
        "Content-Length: {}\r\nConnection: close\r\nX-Content-Type-Options: nosniff\r\nCache-Control: no-store\r\n{referrer}\r\n",
        r.body.len()
    ));
    let mut bytes = out.into_bytes();
    if !head_only {
        bytes.extend_from_slice(&r.body);
    }
    let _ = stream.write_all(&bytes).and_then(|_| stream.flush());
}

/// Su Windows chiudere una connessione con byte non letti la interrompe, e chi chiama perde la risposta appena scritta (401, 413, 503).
/// Dopo un rifiuto dato senza leggere tutto si chiude la scrittura e si svuota ciò che arriva, entro `quanto` e 256 KB. Altrove non fa nulla.
fn drain_refused(stream: &mut TcpStream, quanto: Duration) {
    if !cfg!(windows) || stream.shutdown(std::net::Shutdown::Write).is_err() {
        return;
    }
    let (end, mut buf) = (Instant::now() + quanto, [0u8; 8192]);
    for _ in 0..32 {
        let left = end.saturating_duration_since(Instant::now());
        if left.is_zero() || stream.set_read_timeout(Some(left)).is_err() || !matches!(stream.read(&mut buf), Ok(n) if n > 0) {
            return;
        }
    }
}

// ---------- Lettura della richiesta ----------

pub struct HttpError(pub u16, pub &'static str);

struct Reader<'a> {
    stream: &'a mut TcpStream,
    buf: Vec<u8>,
    pos: usize,
    deadline: Instant,
}

impl Reader<'_> {
    fn fill(&mut self) -> Result<(), HttpError> {
        let left = self.deadline.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return Err(HttpError(408, "Richiesta troppo lenta"));
        }
        let _ = self.stream.set_read_timeout(Some(left.min(Duration::from_secs(5))));
        let mut chunk = [0u8; 4096];
        match self.stream.read(&mut chunk) {
            Ok(0) => Err(HttpError(400, "Connessione chiusa prima della fine della richiesta")),
            Ok(n) => {
                self.buf.extend_from_slice(&chunk[..n]);
                Ok(())
            }
            Err(_) => Err(HttpError(408, "Richiesta troppo lenta")),
        }
    }
    /// Una riga terminata da CRLF (senza il CRLF), di al massimo `max` byte.
    fn line(&mut self, max: usize) -> Result<Vec<u8>, HttpError> {
        loop {
            if let Some(i) = self.buf[self.pos..].windows(2).position(|w| w == b"\r\n") {
                let line = self.buf[self.pos..self.pos + i].to_vec();
                self.pos += i + 2;
                return Ok(line);
            }
            if self.buf.len() - self.pos > max {
                return Err(HttpError(400, "Riga troppo lunga"));
            }
            self.fill()?;
        }
    }
    fn exact(&mut self, n: usize) -> Result<Vec<u8>, HttpError> {
        while self.buf.len() - self.pos < n {
            self.fill()?;
        }
        let out = self.buf[self.pos..self.pos + n].to_vec();
        self.pos += n;
        Ok(out)
    }
}

fn is_token(s: &str) -> bool {
    !s.is_empty() && s.bytes().all(|b| b.is_ascii_alphanumeric() || b"!#$%&'*+-.^_`|~".contains(&b))
}

/// Segnale con cui `gate` ferma la lettura: la risposta è già pronta, il corpo non si legge.
pub const GATED: HttpError = HttpError(0, "fermata dal controllo sulle intestazioni");

/// Legge una richiesta. Dopo le intestazioni e prima del corpo chiama `gate`: se risponde `Err`, la lettura si ferma
/// con `GATED` (la risposta l'ha già messa da parte chi ha chiamato) e il corpo non si scarica.
pub fn read_request(
    stream: &mut TcpStream,
    limits: &Limits,
    max_body_for: impl Fn(&str) -> usize,
    gate: &mut dyn FnMut(&Request) -> Result<(), ()>,
) -> Result<Request, HttpError> {
    let mut rd = Reader { stream, buf: Vec::new(), pos: 0, deadline: Instant::now() + limits.request_timeout };
    // Intestazioni: fino alla riga vuota, al massimo MAX_HEADER_BYTES.
    let head_end = loop {
        if let Some(i) = rd.buf.windows(4).position(|w| w == b"\r\n\r\n") {
            break i;
        }
        if rd.buf.len() > MAX_HEADER_BYTES {
            return Err(HttpError(431, "Intestazioni troppo grandi"));
        }
        rd.fill()?;
    };
    if head_end > MAX_HEADER_BYTES {
        return Err(HttpError(431, "Intestazioni troppo grandi"));
    }
    let head = std::str::from_utf8(&rd.buf[..head_end]).map_err(|_| HttpError(400, "Intestazioni non valide"))?.to_string();
    rd.pos = head_end + 4;
    let mut lines = head.split("\r\n");
    let first = lines.next().unwrap_or("");
    let parts: Vec<&str> = first.split(' ').collect();
    let [method, target, version] = parts[..] else { return Err(HttpError(400, "Riga di richiesta non valida")) };
    if !is_token(method) {
        return Err(HttpError(400, "Metodo non valido"));
    }
    if version != "HTTP/1.1" && version != "HTTP/1.0" {
        return Err(HttpError(505, "Versione HTTP non supportata"));
    }
    if !target.starts_with('/') || target.len() > 2048 || target.bytes().any(|b| b <= b' ' || b == 0x7f || b == b'#') {
        return Err(HttpError(400, "Indirizzo non valido"));
    }
    let (path, query) = target.split_once('?').unwrap_or((target, ""));
    let mut headers: Vec<(String, String)> = Vec::new();
    for line in lines {
        if line.starts_with([' ', '\t']) {
            return Err(HttpError(400, "Intestazione su più righe non ammessa"));
        }
        let (name, value) = line.split_once(':').ok_or(HttpError(400, "Intestazione non valida"))?;
        if !is_token(name) || value.bytes().any(|b| (b < b' ' && b != b'\t') || b == 0x7f) {
            return Err(HttpError(400, "Intestazione non valida"));
        }
        headers.push((name.to_ascii_lowercase(), value.trim().to_string()));
        if headers.len() > MAX_HEADERS {
            return Err(HttpError(431, "Troppe intestazioni"));
        }
    }
    let mut req = Request { method: method.to_string(), path: path.to_string(), query: query.to_string(), headers, body: Vec::new() };
    if gate(&req).is_err() {
        return Err(GATED);
    }

    let lengths: Vec<&str> = req.headers.iter().filter(|(n, _)| n == "content-length").map(|(_, v)| v.as_str()).collect();
    let encodings: Vec<&str> = req.headers.iter().filter(|(n, _)| n == "transfer-encoding").map(|(_, v)| v.as_str()).collect();
    if lengths.len() > 1 || encodings.len() > 1 || (!lengths.is_empty() && !encodings.is_empty()) {
        return Err(HttpError(400, "Lunghezza del corpo ambigua"));
    }
    let max_body = max_body_for(path);
    let expects = req.header("expect").is_some_and(|v| v.eq_ignore_ascii_case("100-continue"));
    if let Some(te) = encodings.first() {
        if !te.eq_ignore_ascii_case("chunked") {
            return Err(HttpError(501, "Transfer-Encoding non supportato"));
        }
        if expects {
            let _ = rd.stream.write_all(b"HTTP/1.1 100 Continue\r\n\r\n");
        }
        let mut body = Vec::new();
        loop {
            let size_line = rd.line(128)?;
            let size_text = std::str::from_utf8(&size_line).map_err(|_| HttpError(400, "Blocco non valido"))?;
            let hex = size_text.split(';').next().unwrap_or("").trim();
            if hex.is_empty() || hex.len() > 8 || !hex.bytes().all(|b| b.is_ascii_hexdigit()) {
                return Err(HttpError(400, "Blocco non valido"));
            }
            let size = usize::from_str_radix(hex, 16).map_err(|_| HttpError(400, "Blocco non valido"))?;
            if size == 0 {
                // Code (trailer): si leggono e si scartano, al massimo 16 righe.
                for _ in 0..16 {
                    if rd.line(1024)?.is_empty() {
                        req.body = body;
                        return Ok(req);
                    }
                }
                return Err(HttpError(400, "Troppe righe finali"));
            }
            if body.len() + size > max_body {
                return Err(HttpError(413, "Corpo troppo grande"));
            }
            body.extend(rd.exact(size)?);
            if !rd.exact(2)?.eq(b"\r\n") {
                return Err(HttpError(400, "Blocco non valido"));
            }
        }
    }
    if let Some(len) = lengths.first() {
        if len.is_empty() || len.len() > 10 || !len.bytes().all(|b| b.is_ascii_digit()) {
            return Err(HttpError(400, "Content-Length non valido"));
        }
        let n: usize = len.parse().map_err(|_| HttpError(400, "Content-Length non valido"))?;
        if n > max_body {
            return Err(HttpError(413, "Corpo troppo grande"));
        }
        if expects && rd.buf.len() - rd.pos < n {
            let _ = rd.stream.write_all(b"HTTP/1.1 100 Continue\r\n\r\n");
        }
        req.body = rd.exact(n)?;
    }
    Ok(req)
}

// ---------- Host e Origin ----------

/// Nome dell'host da «nome», «nome:porta» o «[::1]:porta», in minuscolo.
pub fn host_name(value: &str) -> Option<String> {
    let v = value.trim();
    let name = if let Some(rest) = v.strip_prefix('[') {
        let end = rest.find(']')?;
        let tail = &rest[end + 1..];
        if !(tail.is_empty() || (tail.starts_with(':') && tail[1..].bytes().all(|b| b.is_ascii_digit()))) {
            return None;
        }
        format!("[{}]", &rest[..end])
    } else {
        match v.rsplit_once(':') {
            Some((h, p)) if p.bytes().all(|b| b.is_ascii_digit()) => h.to_string(),
            Some(_) => return None,
            None => v.to_string(),
        }
    };
    if name.is_empty() || name.bytes().any(|b| b <= b' ' || b"/\\@?#".contains(&b)) {
        return None;
    }
    Some(name.to_ascii_lowercase())
}

pub const LOOPBACK_HOSTS: &[&str] = &["127.0.0.1", "localhost", "[::1]"];

fn origin_host(origin: &str) -> Option<String> {
    let rest = origin.strip_prefix("https://").or_else(|| origin.strip_prefix("http://"))?;
    if rest.contains(['/', '?', '#']) {
        return None;
    }
    host_name(rest)
}

/// 403 se `Host` manca o non è tra quelli ammessi, o se `Origin` c'è e non è ammesso.
pub fn check_host_origin(cfg: &Config, req: &Request) -> Result<(), HttpError> {
    let allowed = |h: &str| LOOPBACK_HOSTS.contains(&h) || cfg.allowed_hosts.iter().any(|a| a == h);
    match req.header("host").and_then(host_name) {
        Some(h) if allowed(&h) => {}
        _ => return Err(HttpError(403, "Host non ammesso")),
    }
    if let Some(origin) = req.header("origin") {
        match origin_host(origin) {
            Some(h) if allowed(&h) => {}
            _ => return Err(HttpError(403, "Origin non ammesso")),
        }
    }
    Ok(())
}

// ---------- Percorso /mcp ----------

/// Comandi che non si servono mai da remoto, nemmeno con le scritture accese: aprono un percorso scelto da chi chiama,
/// sul computer del server. In locale (stdio) restano disponibili.
const REMOTE_NEVER: &[&str] = &["nutrition.foods.import_off"];

fn refusal(msg: &Value, message: &str) -> Option<Value> {
    let text = json!({ "code": "not_allowed", "message": message }).to_string();
    Some(json!({ "jsonrpc": "2.0", "id": msg.get("id")?.clone(), "result": { "content": [{ "type": "text", "text": text }], "isError": true } }))
}

/// La casella tace da più di 24 ore. La risposta è nelle due lingue, perché il server non sa quale usa la persona.
fn stale(msg: &Value) -> Value {
    let text = json!({
        "code": "sync_stale",
        "message": "Da più di 24 ore questo server non riesce a ricevere le modifiche dagli altri dispositivi. Potrebbe non sapere che hai tolto un permesso, quindi non legge e non scrive nulla. Riparte da solo al primo scambio riuscito. Dillo alla persona: controlli che la casella sia accesa e raggiungibile, e che data e ora dei dispositivi siano giuste.",
        "message_en": "For more than 24 hours this server has been unable to receive changes from the other devices. It may not know that you withdrew a permission, so it does not read or write anything. It starts again by itself after the first successful sync. Tell the person: check that the relay is on and reachable, and that date and time are correct on the devices."
    }).to_string();
    json!({ "jsonrpc": "2.0", "id": msg["id"], "result": { "content": [{ "type": "text", "text": text }], "isError": true } })
}

/// L'archivio è una copia collegata, ma le credenziali della sincronizzazione non ci sono: non riparte da solo.
fn unlinked(msg: &Value) -> Value {
    let text = json!({
        "code": "sync_missing",
        "message": "Questo server ha perso il collegamento con gli altri dispositivi. Non può sapere se hai tolto un permesso, quindi non legge e non scrive nulla. Dillo alla persona: chi gestisce il server deve ricollegarlo.",
        "message_en": "This server has lost its link to the other devices. It cannot know whether you withdrew a permission, so it does not read or write anything. Tell the person: whoever runs the server must link it again."
    }).to_string();
    json!({ "jsonrpc": "2.0", "id": msg["id"], "result": { "content": [{ "type": "text", "text": text }], "isError": true } })
}

/// Rifiuta al posto della chiamata: gli strumenti mai remoti e, se le scritture non sono accese, quelli che scrivono.
fn write_gate(ctx: &Ctx, msg: &Value) -> Option<Value> {
    if msg["method"] != "tools/call" {
        return None;
    }
    let name = msg["params"]["name"].as_str()?;
    let tool = tools::TOOLS.iter().find(|t| tools::name(t.cmd) == name)?;
    if REMOTE_NEVER.contains(&tool.cmd) {
        return refusal(msg, "Questo strumento legge un file sul computer del server e non è disponibile nella modalità remota. Si usa in locale.");
    }
    if ctx.cfg.allow_writes || !tool.write {
        return None;
    }
    refusal(msg, "Le scritture sono spente nella modalità remota. Chi gestisce il server le accende all'avvio con --allow-writes.")
}

/// L'elenco degli strumenti, senza quelli che da remoto si rifiutano sempre.
fn hide_remote_never(reply: &mut Value) {
    if let Some(list) = reply["result"]["tools"].as_array_mut() {
        list.retain(|t| !REMOTE_NEVER.iter().any(|c| t["name"].as_str() == Some(tools::name(c).as_str())));
    }
}

fn mcp_post(ctx: &Ctx, req: &Request, client: &str, provider: &str) -> Response {
    if let Some(v) = req.header("mcp-protocol-version") {
        if !PROTOCOL_VERSIONS.contains(&v) {
            return Response::rpc_error(400, -32600, &format!("Versione del protocollo non supportata. Ammesse: {}", PROTOCOL_VERSIONS.join(", ")));
        }
    }
    if let Some(ct) = req.header("content-type") {
        if !ct.to_ascii_lowercase().starts_with("application/json") {
            return Response::rpc_error(415, -32600, "Content-Type deve essere application/json");
        }
    }
    let Ok(parsed) = serde_json::from_slice::<Value>(&req.body) else {
        return Response::rpc_error(400, -32700, "JSON non valido");
    };
    let (messages, batch) = match parsed {
        Value::Array(list) if !list.is_empty() && list.len() <= 32 => (list, true),
        Value::Array(_) => return Response::rpc_error(400, -32600, "Gruppo di messaggi vuoto o troppo grande"),
        other => (vec![other], false),
    };
    // Prima di leggere si riceve ciò che gli altri dispositivi hanno mandato: una volta per richiesta, a archivio libero.
    let uses_data = messages.iter().any(|m| m["method"] == "tools/call");
    let received = match &ctx.device {
        Some(d) if uses_data => d.sync_now(&ctx.db),
        _ => Ok(()),
    };
    // Vale per ogni chiamata del gruppo e per ogni sezione. Senza sincronizzazione (`device` assente) non c'è nulla da aspettare,
    // salvo che l'archivio sia una copia che era collegata: allora le revoche non arrivano più.
    let shut = uses_data && ctx.device.as_ref().is_some_and(|d| d.shut(&ctx.db));
    let cut = uses_data && ctx.device.is_none() && crate::device::cut_off(&lock(&ctx.db));
    let mut replies: Vec<Value> = Vec::new();
    let mut wrote: Vec<usize> = Vec::new();
    for msg in &messages {
        if !msg.is_object() {
            replies.push(json!({ "jsonrpc": "2.0", "id": null, "error": { "code": -32600, "message": "Messaggio non valido" } }));
            continue;
        }
        // Notifiche e risposte del client (senza `method`) non hanno risposta.
        if msg.get("method").is_none() || msg.get("id").is_none() {
            continue;
        }
        if shut && msg["method"] == "tools/call" {
            replies.push(stale(msg));
            continue;
        }
        if cut && msg["method"] == "tools/call" {
            replies.push(unlinked(msg));
            continue;
        }
        if let Some(reply) = write_gate(ctx, msg) {
            replies.push(reply);
            continue;
        }
        let mut name = client.to_string();
        let conn = lock(&ctx.db);
        if let Some(reply) = consent_gate(ctx, &conn, client, provider, msg) {
            replies.push(reply);
            continue;
        }
        let before = crate::device::log_end(&conn);
        if let Some(mut reply) = handle(&conn, &mut name, msg) {
            hide_remote_never(&mut reply);
            // I permessi che lo strumento di avvio elenca sono quelli dell'archivio: qui vale anche l'avvio del server.
            if !ctx.cfg.allow_writes && msg["method"] == "tools/call" && msg["params"]["name"] == crate::SETUP {
                if let Some(list) = reply["result"]["content"].as_array_mut() {
                    list.push(json!({ "type": "text", "text": "Attenzione: su questo server le scritture sono spente (si accendono con --allow-writes). Dillo alla persona prima di cominciare: nulla potrà essere salvato." }));
                }
            }
            if crate::device::log_end(&conn) > before {
                wrote.push(replies.len());
            }
            replies.push(reply);
        }
    }
    // Dopo una scrittura riuscita si spedisce subito; l'esito va in coda alla risposta, così l'IA lo può dire.
    if let Some(d) = ctx.device.as_ref().filter(|_| !shut) {
        let sent = if wrote.is_empty() { Ok(()) } else { d.sync_now(&ctx.db) };
        let peer = crate::device::last_peer(&lock(&ctx.db));
        for (i, reply) in replies.iter_mut().enumerate() {
            let w = wrote.contains(&i);
            if let (Some(list), Some(text)) = (reply["result"]["content"].as_array_mut(), crate::device::note(w, if w { &sent } else { &received }, peer.as_deref())) {
                list.push(json!({ "type": "text", "text": text }));
            }
        }
    }
    if replies.is_empty() {
        return Response::new(202);
    }
    if batch {
        Response::json(200, &Value::Array(replies))
    } else {
        Response::json(200, &replies.remove(0))
    }
}

/// Sul server di una persona invitata ogni IA vale solo col suo consenso. Su ogni altro la ferma solo un suo no.
/// Se non si riesce a leggerlo, è un no. Dove l'indirizzo di ritorno non dice chi è (un programma su questo computer) vale
/// il nome che si dà da sé: può solo fermarlo, mai farlo passare.
fn consent_gate(ctx: &Ctx, conn: &Connection, client: &str, provider: &str, msg: &Value) -> Option<Value> {
    let stop = if ctx.cfg.guest {
        !wellcraft_core::privacy::ai_allowed(conn, provider).is_ok_and(|a| a.read)
    } else {
        let name = client.to_lowercase();
        let has = |l: &[&str]| l.iter().any(|w| name.contains(w));
        let who = match provider {
            "" if has(&["claude", "anthropic"]) => "claude",
            "" if has(&["chatgpt", "openai", "codex"]) => "chatgpt",
            p => p,
        };
        wellcraft_core::privacy::ai_refused(conn, who).unwrap_or(true)
    };
    if !stop || msg["method"] != "tools/call" {
        return None;
    }
    let text = json!({ "code": "not_allowed", "message": "Manca il permesso per questa IA. In WellCraft: Impostazioni → Privacy (sull’iPhone «Permessi e informativa»)." }).to_string();
    Some(json!({ "jsonrpc": "2.0", "id": msg["id"], "result": { "content": [{ "type": "text", "text": text }], "isError": true } }))
}

/// Esito del controllo fatto subito dopo le intestazioni.
pub enum Admit {
    /// Richiesta a `/mcp` con token valido (o senza OAuth): il nome del client che firma le scritture.
    /// Nome del client e fornitore dell'IA.
    Mcp(String, &'static str),
    /// Qualsiasi altro percorso: lo decidono gli endpoint OAuth o il 404.
    Other,
}

/// Intestazioni che aggiunge un proxy (Tailscale Funnel e Serve, nginx, Cloudflare…). Senza OAuth una richiesta così non si serve:
/// dietro un Funnel rimasto acceso arriverebbe con `Host: localhost`, e passerebbe il controllo dell'host.
fn proxied(req: &Request) -> bool {
    req.headers.iter().any(|(n, _)| n.starts_with("x-forwarded-") || n.starts_with("tailscale-") || n == "forwarded" || n == "x-real-ip")
}

/// Controlli che bastano le intestazioni: `Host` e `Origin`, proxy senza OAuth, metodo, token e limite di frequenza.
/// Girano prima di leggere il corpo, così chi non ha un token non fa scaricare nulla e non consuma il limite di chi ce l'ha.
pub fn admit(ctx: &Ctx, req: &Request) -> Result<Admit, Response> {
    if let Err(HttpError(status, msg)) = check_host_origin(&ctx.cfg, req) {
        return Err(Response::text(status, msg));
    }
    if ctx.oauth.is_none() && proxied(req) {
        return Err(Response::text(403, "Richiesta inoltrata da un proxy: senza OAuth si serve solo l'accesso locale diretto"));
    }
    if req.path != "/mcp" {
        return Ok(Admit::Other);
    }
    if req.method != "POST" {
        return Err(Response::text(405, "Metodo non ammesso").header("Allow", "POST"));
    }
    // Con OAuth acceso ogni richiesta porta un token valido; il nome del client registrato è quello che firma le scritture.
    let (client, provider) = match &ctx.oauth {
        Some(o) => match o.verify(req.header("authorization")) {
            Ok(who) => who,
            Err(fail) => {
                // Senza token valido si consuma solo il secchio degli anonimi.
                if !ctx.anon_bucket.allow() {
                    return Err(Response::text(429, "Troppe richieste").header("Retry-After", "10"));
                }
                return Err(o.unauthorized(&fail));
            }
        },
        None => ("Client MCP".to_string(), ""),
    };
    if !ctx.mcp_bucket.allow() {
        return Err(Response::text(429, "Troppe richieste").header("Retry-After", "10"));
    }
    Ok(Admit::Mcp(client, provider))
}

/// Il resto della richiesta, a corpo letto.
pub fn finish(ctx: &Ctx, req: &Request, admitted: Admit) -> Response {
    match admitted {
        Admit::Mcp(client, provider) => mcp_post(ctx, req, &client, provider),
        Admit::Other if req.path == "/collega" => pair_page(ctx, req),
        Admit::Other => ctx.oauth.as_ref().and_then(|o| o.route(req)).unwrap_or_else(|| Response::text(404, "Non trovato")),
    }
}

/// `/collega`: chi ha la frase d'accesso incolla il codice «per la tua IA» preso dall'app, senza passare da chi
/// amministra il server (il codice contiene la chiave dei suoi dati). Serve solo finché l'archivio non è collegato.
fn pair_page(ctx: &Ctx, req: &Request) -> Response {
    let (Some(oauth), Some(path), None) = (&ctx.oauth, &ctx.pair_path, &ctx.device) else {
        return Response::text(404, "Non trovato");
    };
    // Collegato un attimo fa: il processo sta per ripartire.
    if std::path::Path::new(path).exists() {
        return Response::text(404, "Non trovato");
    }
    match req.method.as_str() {
        "GET" | "HEAD" => oauth.pair_form(200, None),
        "POST" => {
            let code = match oauth.pair_code(req) {
                Ok(c) => c,
                Err(r) => return r,
            };
            let done = crate::device::attach(&lock(&ctx.db), path, false, &code);
            match done {
                Ok(_) => {
                    eprintln!("wellcraft-mcp: collegato dalla pagina /collega");
                    if !cfg!(test) {
                        // Il ciclo di sincronizzazione parte all'avvio: systemd riaccende il programma già collegato.
                        std::thread::spawn(|| {
                            std::thread::sleep(Duration::from_secs(1));
                            std::process::exit(0);
                        });
                    }
                    oauth.pair_done()
                }
                Err(e) => oauth.pair_form(400, Some(&e.message)),
            }
        }
        _ => Response::text(405, "Metodo non ammesso").header("Allow", "GET, POST"),
    }
}

// ---------- Ciclo di ascolto ----------

struct ConnGuard<'a>(&'a AtomicUsize);
impl Drop for ConnGuard<'_> {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::SeqCst);
    }
}

fn serve_connection(ctx: &Ctx, mut stream: TcpStream) {
    let _ = stream.set_write_timeout(Some(Duration::from_secs(10)));
    let max_for = |path: &str| if path == "/mcp" { ctx.cfg.limits.max_body } else { ctx.cfg.limits.max_oauth_body };
    // Il controllo sulle intestazioni gira prima del corpo: la risposta di un rifiuto, se c'è, resta qui.
    let mut refused: Option<(String, String, Response)> = None;
    let mut admitted: Option<Admit> = None;
    let read = read_request(&mut stream, &ctx.cfg.limits, max_for, &mut |head| match admit(ctx, head) {
        Ok(a) => {
            admitted = Some(a);
            Ok(())
        }
        Err(r) => {
            refused = Some((head.method.clone(), head.path.clone(), r));
            Err(())
        }
    });
    let (req, resp) = match read {
        Ok(req) => {
            let resp = finish(ctx, &req, admitted.take().unwrap_or(Admit::Other));
            (req, resp)
        }
        Err(HttpError(status, msg)) => {
            let Some((method, path, resp)) = refused else {
                write_response(&mut stream, &Response::text(status, msg), false);
                drain_refused(&mut stream, Duration::from_secs(1));
                return;
            };
            // Rifiutata alle intestazioni: si registra come le altre e si risponde senza aver letto il corpo.
            log_request(&method, &path, &resp);
            write_response(&mut stream, &resp, method == "HEAD");
            drain_refused(&mut stream, Duration::from_secs(1));
            return;
        }
    };
    let head_only = req.method == "HEAD";
    log_request(&req.method, &req.path, &resp);
    write_response(&mut stream, &resp, head_only);
}

/// Registro: metodo, percorso e esito. Mai query, intestazioni né corpo (possono contenere codici e token).
/// Per i rifiuti 403 si aggiunge il motivo (testo fisso), utile a capire quale controllo è scattato.
fn log_request(method: &str, path: &str, resp: &Response) {
    let reason = if resp.status == 403 && resp.body.len() < 120 && resp.headers.iter().any(|(n, v)| *n == "Content-Type" && v.starts_with("text/plain")) {
        format!(" ({})", String::from_utf8_lossy(&resp.body))
    } else {
        String::new()
    };
    eprintln!("wellcraft-mcp: {method} {path} → {}{reason}", resp.status);
}

/// Accetta connessioni per sempre. Oltre `max_conns` contemporanee risponde 503 e chiude.
pub fn serve(listener: TcpListener, ctx: Arc<Ctx>) {
    for stream in listener.incoming() {
        let Ok(mut stream) = stream else { continue };
        if ctx.conns.fetch_add(1, Ordering::SeqCst) >= ctx.cfg.limits.max_conns {
            ctx.conns.fetch_sub(1, Ordering::SeqCst);
            let _ = stream.set_write_timeout(Some(Duration::from_secs(2)));
            write_response(&mut stream, &Response::text(503, "Server occupato").header("Retry-After", "5"), false);
            drain_refused(&mut stream, Duration::from_millis(100)); // breve: qui si aspettano le connessioni nuove
            continue;
        }
        let worker = ctx.clone();
        let spawned = std::thread::Builder::new().stack_size(1024 * 1024).spawn(move || {
            let _guard = ConnGuard(&worker.conns);
            serve_connection(&worker, stream);
        });
        if spawned.is_err() {
            // Nessun thread: la guardia non è partita, si restituisce il posto a mano.
            ctx.conns.fetch_sub(1, Ordering::SeqCst);
            eprintln!("wellcraft-mcp: impossibile avviare un thread per la connessione");
        }
    }
}

#[cfg(test)]
pub mod tests {
    use super::*;
    use wellcraft_core::{dispatch, store};

    /// Client HTTP minimo per le prove: (stato, intestazioni, corpo).
    pub fn raw(addr: SocketAddr, request: &[u8]) -> (u16, String, String) {
        let mut s = TcpStream::connect(addr).unwrap();
        s.set_read_timeout(Some(Duration::from_secs(10))).unwrap();
        s.write_all(request).unwrap();
        let mut out = Vec::new();
        let _ = s.read_to_end(&mut out);
        let text = String::from_utf8_lossy(&out).to_string();
        let (head, body) = text.split_once("\r\n\r\n").unwrap_or((&text, ""));
        let status = head.split(' ').nth(1).and_then(|c| c.parse().ok()).unwrap_or(0);
        (status, head.to_string(), body.to_string())
    }

    pub fn request(addr: SocketAddr, method: &str, path: &str, headers: &[(&str, &str)], body: &str) -> (u16, String, String) {
        let mut text = format!("{method} {path} HTTP/1.1\r\nHost: {addr}\r\n");
        for (n, v) in headers {
            text.push_str(&format!("{n}: {v}\r\n"));
        }
        text.push_str(&format!("Content-Length: {}\r\n\r\n{body}", body.len()));
        raw(addr, text.as_bytes())
    }

    pub fn start(cfg: Config) -> (SocketAddr, Arc<Ctx>) {
        let db = store::open(":memory:").unwrap();
        dispatch(&db, "system.load_demo", &json!({})).unwrap();
        crate::give_consents(&db);
        for k in ["mcp.enabled", "mcp.allow.training", "mcp.allow.nutrition", "mcp.allow.health", "mcp.allow.mind", "mcp.allow.training.write", "mcp.allow.training.delete", "mcp.allow.nutrition.write", "mcp.allow.nutrition.delete", "mcp.allow.health.write", "mcp.allow.health.delete", "mcp.allow.mind.write", "mcp.allow.mind.delete"] {
            dispatch(&db, "settings.set", &json!({ "key": k, "value": true })).unwrap();
        }
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let ctx = Arc::new(Ctx::new(cfg, db, None));
        let c2 = ctx.clone();
        std::thread::spawn(move || serve(listener, c2));
        (addr, ctx)
    }

    pub fn cfg() -> Config {
        Config { allowed_hosts: vec![], limits: Limits::default(), allow_writes: false, guest: false }
    }

    fn rpc(addr: SocketAddr, body: Value) -> (u16, Value) {
        let (status, _, text) = request(addr, "POST", "/mcp", &[("Content-Type", "application/json")], &body.to_string());
        (status, serde_json::from_str(&text).unwrap_or(Value::Null))
    }

    #[test]
    fn rejects_unspecified_and_non_loopback_without_oauth() {
        assert!(parse_bind("0.0.0.0:8787", true).is_err());
        assert!(parse_bind("[::]:8787", true).is_err());
        assert!(parse_bind("100.64.0.1:8787", false).is_err());
        assert!(parse_bind("100.64.0.1:8787", true).is_ok());
        assert!(parse_bind("127.0.0.1:8787", false).is_ok());
        assert!(parse_bind("[::1]:8787", false).is_ok());
        assert!(parse_bind("8787", false).is_err());
    }

    #[test]
    fn mcp_roundtrip_notifications_and_methods() {
        let (addr, _) = start(cfg());
        let (s, v) = rpc(addr, json!({ "jsonrpc": "2.0", "id": 1, "method": "initialize", "params": { "protocolVersion": "2025-06-18", "clientInfo": { "name": "prova" } } }));
        assert_eq!((s, v["result"]["serverInfo"]["name"].as_str()), (200, Some("wellcraft")));
        let (s, v) = rpc(addr, json!({ "jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": { "name": "system_ping", "arguments": {} } }));
        assert_eq!((s, v["result"]["isError"].clone()), (200, json!(false)));
        let (s, _) = rpc(addr, json!({ "jsonrpc": "2.0", "method": "notifications/initialized" }));
        assert_eq!(s, 202);
        let (s, v) = rpc(addr, json!([{ "jsonrpc": "2.0", "id": 7, "method": "ping" }, { "jsonrpc": "2.0", "method": "notifications/initialized" }]));
        assert_eq!((s, v.as_array().map(Vec::len)), (200, Some(1)));
        let (s, head, _) = request(addr, "GET", "/mcp", &[], "");
        assert_eq!(s, 405);
        assert!(head.to_ascii_lowercase().contains("allow: post"));
        assert_eq!(request(addr, "DELETE", "/mcp", &[], "").0, 405);
        assert_eq!(request(addr, "GET", "/altro", &[], "").0, 404);
        assert_eq!(request(addr, "POST", "/mcp", &[], "{non json").0, 400);
        assert_eq!(request(addr, "POST", "/mcp", &[("Content-Type", "text/plain")], "{}").0, 415);
        assert_eq!(request(addr, "POST", "/mcp", &[("MCP-Protocol-Version", "1999-01-01")], "{}").0, 400);
        assert_eq!(request(addr, "POST", "/mcp", &[("MCP-Protocol-Version", "2025-06-18")], r#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#).0, 200);
    }

    #[test]
    fn foreign_host_and_origin_are_refused() {
        let (addr, _) = start(cfg());
        let ping = r#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#;
        assert_eq!(request(addr, "POST", "/mcp", &[("Origin", "https://evil.example")], ping).0, 403);
        assert_eq!(request(addr, "POST", "/mcp", &[("Origin", "null")], ping).0, 403);
        assert_eq!(request(addr, "POST", "/mcp", &[("Origin", "http://127.0.0.1:3000")], ping).0, 200);
        let (s, _, _) = raw(addr, format!("POST /mcp HTTP/1.1\r\nHost: evil.example\r\nContent-Length: {}\r\n\r\n{ping}", ping.len()).as_bytes());
        assert_eq!(s, 403);
        let (s, _, _) = raw(addr, format!("POST /mcp HTTP/1.1\r\nContent-Length: {}\r\n\r\n{ping}", ping.len()).as_bytes());
        assert_eq!(s, 403);
        // Rebinding: un nome che inizia come uno ammesso non basta.
        let (s, _, _) = raw(addr, format!("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1.evil.example\r\nContent-Length: {}\r\n\r\n{ping}", ping.len()).as_bytes());
        assert_eq!(s, 403);
    }

    #[test]
    fn host_name_parsing() {
        assert_eq!(host_name("Localhost:8787").as_deref(), Some("localhost"));
        assert_eq!(host_name("[::1]:8787").as_deref(), Some("[::1]"));
        assert_eq!(host_name("a.ts.net").as_deref(), Some("a.ts.net"));
        assert_eq!(host_name("a@b"), None);
        assert_eq!(host_name("a:b"), None);
        assert_eq!(host_name(""), None);
    }

    #[test]
    fn size_and_framing_limits() {
        let mut c = cfg();
        c.limits.max_body = 1000;
        let (addr, _) = start(c);
        let big = "x".repeat(1001);
        assert_eq!(request(addr, "POST", "/mcp", &[], &big).0, 413);
        // Intestazioni troppo grandi.
        let (s, _, _) = raw(addr, format!("GET /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nX-A: {}\r\n\r\n", "a".repeat(20000)).as_bytes());
        assert_eq!(s, 431);
        // Content-Length doppio, o insieme a Transfer-Encoding: ambiguo.
        let (s, _, _) = raw(addr, b"POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 2\r\nContent-Length: 2\r\n\r\n{}");
        assert_eq!(s, 400);
        let (s, _, _) = raw(addr, b"POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 2\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n");
        assert_eq!(s, 400);
        let (s, _, _) = raw(addr, b"POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nTransfer-Encoding: gzip\r\n\r\n");
        assert_eq!(s, 501);
        let (s, _, _) = raw(addr, b"POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: abc\r\n\r\n");
        assert_eq!(s, 400);
        // Corpo a blocchi: valido, e troppo grande.
        let ping = r#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#;
        let chunked = format!("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nTransfer-Encoding: chunked\r\n\r\n{:x}\r\n{ping}\r\n0\r\n\r\n", ping.len());
        let (s, _, body) = raw(addr, chunked.as_bytes());
        assert_eq!((s, body.contains("\"result\"")), (200, true));
        let huge = format!("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nTransfer-Encoding: chunked\r\n\r\n{:x}\r\n{}\r\n0\r\n\r\n", 2000, "x".repeat(2000));
        assert_eq!(raw(addr, huge.as_bytes()).0, 413);
        assert_eq!(raw(addr, b"POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nTransfer-Encoding: chunked\r\n\r\nzz\r\n").0, 400);
        // Riga di richiesta e versione.
        assert_eq!(raw(addr, b"GARBAGE\r\n\r\n").0, 400);
        assert_eq!(raw(addr, b"GET /mcp HTTP/2.0\r\nHost: 127.0.0.1\r\n\r\n").0, 505);
        assert_eq!(raw(addr, b"GET /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\n folded\r\n\r\n").0, 400);
    }

    #[test]
    fn slow_request_times_out_with_408() {
        let mut c = cfg();
        c.limits.request_timeout = Duration::from_millis(800);
        let (addr, _) = start(c);
        let mut s = TcpStream::connect(addr).unwrap();
        s.set_read_timeout(Some(Duration::from_secs(10))).unwrap();
        s.write_all(b"POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\n").unwrap(); // intestazioni mai finite
        let mut out = String::new();
        let _ = s.read_to_string(&mut out);
        assert!(out.starts_with("HTTP/1.1 408"), "{out}");
    }

    #[test]
    fn rate_limit_and_connection_cap() {
        let mut c = cfg();
        c.limits.rate_per_min = 3;
        let (addr, _) = start(c);
        let ping = r#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#;
        let codes: Vec<u16> = (0..6).map(|_| request(addr, "POST", "/mcp", &[], ping).0).collect();
        assert_eq!(codes.iter().filter(|c| **c == 200).count(), 3, "{codes:?}");
        assert!(codes.contains(&429));

        let mut c = cfg();
        c.limits.max_conns = 1;
        let (addr, _) = start(c);
        let stalled = TcpStream::connect(addr).unwrap(); // occupa l'unico posto senza inviare nulla
        std::thread::sleep(Duration::from_millis(200));
        assert_eq!(request(addr, "POST", "/mcp", &[], ping).0, 503);
        drop(stalled);
        std::thread::sleep(Duration::from_millis(300));
        assert_eq!(request(addr, "POST", "/mcp", &[], ping).0, 200);
    }

    #[test]
    fn writes_are_off_remotely_unless_enabled() {
        let call = json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": { "name": "settings_set", "arguments": { "key": "units.weight", "value": "lb" } } });
        let (addr, ctx) = start(cfg());
        let (s, v) = rpc(addr, call.clone());
        assert_eq!((s, v["result"]["isError"].clone()), (200, json!(true)));
        assert!(v["result"]["content"][0]["text"].as_str().unwrap().contains("modalità remota"));
        assert_eq!(dispatch(&lock(&ctx.db), "settings.get", &json!({ "key": "units.weight" })).unwrap()["value"], json!("kg"));
        let mut c = cfg();
        c.allow_writes = true;
        let (addr, ctx) = start(c);
        assert_eq!(rpc(addr, call).1["result"]["isError"], json!(false));
        assert_eq!(dispatch(&lock(&ctx.db), "settings.get", &json!({ "key": "units.weight" })).unwrap()["value"], json!("lb"));
        // Le letture passano sempre.
        let (addr, _) = start(cfg());
        let r = rpc(addr, json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": { "name": "system_ping", "arguments": {} } }));
        assert_eq!(r.1["result"]["isError"], json!(false));
    }

    #[test]
    fn without_oauth_anything_that_went_through_a_proxy_is_refused() {
        // Con --no-auth-local il server è aperto a chi sta sulla stessa macchina. Un Funnel rimasto acceso
        // inoltra con `Host: localhost` e queste intestazioni: non deve poter leggere nulla.
        let (addr, _) = start(cfg());
        let ping = r#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#;
        for (name, value) in [("X-Forwarded-For", "203.0.113.9"), ("x-forwarded-host", "homeserver-mini.ts.net"), ("Tailscale-User-Login", "qualcuno@esempio.it"), ("Forwarded", "for=203.0.113.9")] {
            let (s, _, _) = request(addr, "POST", "/mcp", &[(name, value)], ping);
            assert_eq!(s, 403, "{name}");
        }
        assert_eq!(request(addr, "POST", "/mcp", &[], ping).0, 200);
    }

    #[test]
    fn import_off_reads_a_path_on_the_server_so_it_is_never_served_remotely() {
        let call = json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": { "name": "nutrition_foods_import_off", "arguments": { "path": "/etc/hosts" } } });
        let mut c = cfg();
        c.allow_writes = true; // nemmeno con le scritture accese
        let (addr, _) = start(c);
        let (s, v) = rpc(addr, call);
        assert_eq!((s, v["result"]["isError"].clone()), (200, json!(true)));
        let text = v["result"]["content"][0]["text"].as_str().unwrap();
        assert!(text.contains("remota") && !text.contains("invalid_argument"), "{text}");
        let (_, list) = rpc(addr, json!({ "jsonrpc": "2.0", "id": 2, "method": "tools/list" }));
        let names: Vec<&str> = list["result"]["tools"].as_array().unwrap().iter().filter_map(|t| t["name"].as_str()).collect();
        assert!(!names.contains(&"nutrition_foods_import_off") && names.contains(&"system_ping"));
    }

    /// Con gli scambi interrotti un consenso tolto sul telefono non arriva. Dopo 24 ore l'IA si ferma, e riparte da sola.
    #[test]
    fn without_exchanges_for_a_day_the_ai_stops_and_starts_again_by_itself() {
        use wellcraft_relay as relay;
        let dir = tempfile::tempdir().unwrap();
        let at = |a: &str| relay::Config::new(dir.path().join("casella"), a.parse().unwrap());
        let h = relay::start(&at("127.0.0.1:0")).unwrap();
        let (home, url) = (h.addr.to_string(), format!("http://{}", h.addr));
        let (mut c, mut server) = (cfg(), store::open(":memory:").unwrap());
        c.allow_writes = true;
        let phone = store::open(":memory:").unwrap();
        let k = dispatch(&phone, "sync.make_key", &json!({})).unwrap();
        let link = |c: &Connection, slot: &str| {
            crate::give_consents(c);
            dispatch(c, "sync.link", &json!({ "key": k["key"], "group": k["group"], "relay": url, "slot": slot })).unwrap();
            h.store.add_device(slot, slot == "iphone").unwrap()
        };
        let (tel, srv) = (link(&phone, "iphone"), link(&server, "server"));
        for p in ["daily", "ai_claude"] {
            dispatch(&phone, "privacy.set", &json!({ "purpose": p, "granted": true })).unwrap();
            dispatch(&server, "privacy.set", &json!({ "purpose": p, "granted": true })).unwrap();
        }
        wellcraft_core::sync::receive_with_consent(&server).unwrap();
        for key in ["mcp.enabled", "mcp.allow.nutrition", "mcp.allow.nutrition.write", "mcp.allow.nutrition.delete"] {
            dispatch(&server, "settings.set", &json!({ "key": key, "value": true })).unwrap();
        }
        let creds = dir.path().join("sync.json").to_string_lossy().to_string();
        crate::device::write_creds(&creds, &k["key"], &json!(srv)).unwrap();
        let mut ctx = Ctx::new(c, std::mem::replace(&mut server, store::open(":memory:").unwrap()), None);
        ctx.device = crate::device::Device::open(&creds).unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let ctx = Arc::new(ctx);
        let c2 = ctx.clone();
        std::thread::spawn(move || serve(listener, c2));

        let ask = |tool: &str, args: Value| json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": { "name": tool, "arguments": args } });
        let (read, write) = (ask("nutrition_foods_list", json!({})), ask("nutrition_water_add", json!({ "date": "2026-12-26", "ml": 200 })));
        let stopped = |v: &Value| v["result"]["content"][0]["text"].as_str().unwrap().contains("sync_stale");
        let failed = |v: &Value| v["result"]["isError"] == true;
        let water = || lock(&ctx.db).query_row("SELECT COALESCE(SUM(ml), 0) FROM water", [], |r| r.get::<_, f64>(0)).unwrap();
        let age = |hours: i64| {
            let ms = chrono::Utc::now().timestamp_millis() - hours * 3_600_000;
            lock(&ctx.db).execute("INSERT INTO settings (key, value) VALUES ('sync.contact', ?1) ON CONFLICT(key) DO UPDATE SET value = excluded.value", [format!("{ms} {ms}")]).unwrap();
        };
        let run_phone = || dispatch(&phone, "sync.run", &json!({ "key": k["key"], "token": tel }));
        run_phone().unwrap();
        // Il telefono non si fa più sentire, la casella sì: l'IA legge e scrive.
        age(40 * 24);
        assert!(!failed(&rpc(addr, read.clone()).1) && !failed(&rpc(addr, write.clone()).1));
        assert_eq!(water(), 200.0);

        // La casella non risponde e sul telefono si toglie il permesso: qui non può arrivare.
        let store = h.store.clone();
        h.stop();
        drop(store);
        dispatch(&phone, "privacy.set", &json!({ "purpose": "ai_claude", "granted": false })).unwrap();
        dispatch(&phone, "privacy.set", &json!({ "purpose": "daily", "granted": false })).unwrap();
        assert!(run_phone().is_err());
        age(23);
        assert!(!failed(&rpc(addr, read.clone()).1), "prima delle 24 ore si legge");
        age(25);
        for m in [&read, &write, &ask("system_ping", json!({})), &ask(crate::SETUP, json!({}))] {
            let v = rpc(addr, m.clone()).1;
            assert!(failed(&v) && stopped(&v), "{v}");
            let text = v["result"]["content"][0]["text"].as_str().unwrap();
            assert!(text.contains("24 ore") && text.contains("24 hours"), "{text}");
        }
        let many = rpc(addr, json!([read, write, ask("today_day", json!({ "date": "2026-12-26" }))])).1;
        assert!(many.as_array().unwrap().len() == 3 && many.as_array().unwrap().iter().all(|v| failed(v) && stopped(v)), "{many}");
        assert_eq!(water(), 200.0, "scritto a scambi fermi");
        // L'elenco degli strumenti non contiene dati: il collegamento resta in piedi.
        assert!(rpc(addr, json!({ "jsonrpc": "2.0", "id": 2, "method": "tools/list" })).1["result"]["tools"].is_array());

        // La casella torna: al primo scambio riuscito l'IA riparte, e trova il permesso tolto.
        let _h = relay::start(&at(&home)).unwrap();
        run_phone().unwrap();
        std::thread::sleep(Duration::from_secs(6));
        let v = rpc(addr, read.clone()).1;
        assert!(!stopped(&v), "{v}");
        assert!(failed(&v), "permesso tolto e ancora letto: {v}");
        dispatch(&phone, "privacy.set", &json!({ "purpose": "daily", "granted": true })).unwrap();
        run_phone().unwrap();
        let v = rpc(addr, read).1;
        assert!(!stopped(&v), "{v}");
    }

    /// Una copia sul server che era collegata e ha perso le credenziali non riceve più le revoche: l'IA non legge e non scrive.
    #[test]
    fn a_linked_copy_without_its_credentials_does_not_serve_data() {
        let archive = || {
            let c = store::open(":memory:").unwrap();
            crate::give_consents(&c);
            for p in ["daily", "ai_claude"] {
                dispatch(&c, "privacy.set", &json!({ "purpose": p, "granted": true })).unwrap();
            }
            for key in ["mcp.enabled", "mcp.allow.nutrition", "mcp.allow.nutrition.write"] {
                dispatch(&c, "settings.set", &json!({ "key": key, "value": true })).unwrap();
            }
            c
        };
        let link = |c: &Connection| {
            let k = dispatch(c, "sync.make_key", &json!({})).unwrap();
            dispatch(c, "sync.link", &json!({ "key": k["key"], "group": k["group"], "relay": "http://127.0.0.1:1", "slot": "server" })).unwrap();
        };
        // Come all'avvio senza `wellcraft-mcp-sync.json`: `device` non c'è.
        let serve_it = |db: Connection| {
            let mut c = cfg();
            c.allow_writes = true;
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            let addr = listener.local_addr().unwrap();
            let ctx = Arc::new(Ctx::new(c, db, None));
            let c2 = ctx.clone();
            std::thread::spawn(move || serve(listener, c2));
            (addr, ctx)
        };
        let ask = |tool: &str, args: Value| json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": { "name": tool, "arguments": args } });
        let read = ask("nutrition_foods_list", json!({}));
        let missing = |v: &Value| v["result"]["isError"] == true && v["result"]["content"][0]["text"].as_str().unwrap().contains("sync_missing");

        let server = archive();
        wellcraft_core::sync::receive_with_consent(&server).unwrap();
        link(&server);
        let (addr, ctx) = serve_it(server);
        for m in [&read, &ask("nutrition_water_add", json!({ "date": "2026-12-26", "ml": 200 })), &ask(crate::SETUP, json!({}))] {
            let v = rpc(addr, m.clone()).1;
            assert!(missing(&v), "{v}");
        }
        assert_eq!(lock(&ctx.db).query_row("SELECT COUNT(*) FROM water", [], |r| r.get::<_, i64>(0)).unwrap(), 0);
        assert!(rpc(addr, json!({ "jsonrpc": "2.0", "id": 2, "method": "tools/list" })).1["result"]["tools"].is_array());
        // Scollegata dopo aver scambiato: lo stesso.
        lock(&ctx.db).execute("INSERT INTO settings (key, value) VALUES ('sync.contact', '1800000000000 1800000000000')", []).unwrap();
        dispatch(&lock(&ctx.db), "sync.unlink", &json!({})).unwrap();
        assert!(missing(&rpc(addr, read.clone()).1));

        // Mai collegata (aspetta `/collega`), e l'archivio dell'app, che le revoche le ha in casa: come prima.
        let new = archive();
        wellcraft_core::sync::receive_with_consent(&new).unwrap();
        let app = archive();
        link(&app);
        for db in [new, app] {
            let v = rpc(serve_it(db).0, read.clone()).1;
            assert_eq!(v["result"]["isError"], false, "{v}");
        }
    }

    /// Detto un no a un'IA, non passa nemmeno se il collegamento non si riconosce, né se chi avvia il server non dice di chi è.
    #[test]
    fn a_refused_ai_stays_refused_however_it_connects() {
        let c = store::open(":memory:").unwrap();
        crate::give_consents(&c);
        for granted in [true, false] {
            dispatch(&c, "privacy.set", &json!({ "purpose": "ai_claude", "granted": granted })).unwrap();
        }
        let msg = json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": { "name": "system_ping", "arguments": {} } });
        let ctx = Ctx::new(cfg(), store::open(":memory:").unwrap(), None);
        for (name, provider) in [("Un nome qualunque", "claude"), ("Claude Code", "")] {
            assert!(consent_gate(&ctx, &c, name, provider, &msg).is_some(), "«{name}» «{provider}»");
        }
        // Le altre non c'entrano.
        assert!(consent_gate(&ctx, &c, "ChatGPT", "chatgpt", &msg).is_none() && consent_gate(&ctx, &c, "Muse", "", &msg).is_none());
    }
}
