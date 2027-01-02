//! Trasporto: HTTP (std::net; con TLS di rustls se l'indirizzo è https) verso `wellcraft-relay`, uguale per la forma diretta (la casella sta
//! sul Mac) e per la casella sempre accesa (un altro apparecchio). Va a socket, non passa da URLSession: per questo non
//! è soggetto ad App Transport Security (i blocchi sono già cifrati dai dispositivi, il token viaggia in chiaro
//! solo dentro la rete di casa o Tailscale).
//!
//! Il ciclo (`run_loop`) non tiene mai l'archivio bloccato durante la rete: parla con il nucleo solo tramite
//! piccoli comandi interni (`sync.net.*`), uno alla volta.

use super::seal::GroupKey;
use super::*;
use base64::{engine::general_purpose::STANDARD as B64, Engine};
use std::io::{Read, Write};
use std::net::{TcpStream, ToSocketAddrs};
use std::sync::{Mutex, OnceLock};
use std::time::Duration;

const MAX_RESPONSE: usize = 64 << 20;

pub(super) struct Reply {
    pub status: u16,
    pub body: Vec<u8>,
}

/// Quanto una richiesta di novità può restare in attesa sulla casella.
pub(super) const MAX_WAIT_S: i64 = wellcraft_relay::MAX_WAIT_S;

/// Radici di certificazione di Mozilla, dentro il programma: uguali su iPhone, Mac e Linux.
fn tls() -> std::sync::Arc<rustls::ClientConfig> {
    static C: OnceLock<std::sync::Arc<rustls::ClientConfig>> = OnceLock::new();
    C.get_or_init(|| {
        let roots = rustls::RootCertStore { roots: webpki_roots::TLS_SERVER_ROOTS.to_vec() };
        std::sync::Arc::new(rustls::ClientConfig::builder().with_root_certificates(roots).with_no_client_auth())
    })
    .clone()
}

/// Il primo indirizzo che risponde. Al massimo quattro, cinque secondi l'uno: non si resta in attesa per minuti.
pub(super) fn first_open(addrs: impl IntoIterator<Item = std::net::SocketAddr>) -> Option<TcpStream> {
    addrs.into_iter().take(4).find_map(|a| TcpStream::connect_timeout(&a, Duration::from_secs(5)).ok())
}

/// Una richiesta HTTP/1.1. `base` è `https://host` (il server su internet) o `http://host:porta` (rete di casa, Tailscale).
pub(super) fn request(base: &str, method: &str, path: &str, token: &str, body: &[u8]) -> CoreResult<Reply> {
    let fail = |m: String| CoreError::new("network", m);
    let (host, secure) = match (base.strip_prefix("https://"), base.strip_prefix("http://")) {
        (Some(h), _) => (h, true),
        (_, Some(h)) if link::near(h) => (h, false),
        _ => return Err(CoreError::new("invalid_relay", "Su internet l'indirizzo deve cominciare con https:// (http:// solo in casa o su Tailscale)")),
    };
    let target = if host.contains(':') { host.to_string() } else { format!("{host}:{}", if secure { 443 } else { 80 }) };
    let addrs = target
        .to_socket_addrs()
        .map_err(|_| fail(format!("Indirizzo della casella non raggiungibile: {host}")))?;
    // In ordine: il primo può essere IPv6 e quella rete non reggerlo.
    let sock = first_open(addrs).ok_or_else(|| {
        let hint = if secure { "Controlla la connessione a internet e riprova" } else { "Controlla che sia accesa e che questo dispositivo sia sulla stessa rete (o su Tailscale)" };
        fail(format!("La casella ({host}) non risponde. {hint}"))
    })?;
    let _ = sock.set_read_timeout(Some(Duration::from_secs(30)));
    let _ = sock.set_write_timeout(Some(Duration::from_secs(30)));
    let mut s: Box<dyn Stream> = if secure {
        let name = host.split(':').next().unwrap_or(host).to_string();
        let name = rustls::pki_types::ServerName::try_from(name).map_err(|_| CoreError::new("invalid_relay", "Indirizzo della casella non valido"))?;
        let conn = rustls::ClientConnection::new(tls(), name).map_err(|e| fail(format!("Connessione cifrata non riuscita: {e}")))?;
        Box::new(rustls::StreamOwned::new(conn, sock))
    } else {
        Box::new(sock)
    };
    let head = format!("{method} {path} HTTP/1.1\r\nHost: {host}\r\nAuthorization: Bearer {token}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", body.len());
    s.write_all(head.as_bytes()).and_then(|_| s.write_all(body)).map_err(|e| match e.kind() {
        // rustls segnala così un certificato scaduto, di un altro nome o non riconosciuto: il token non è ancora partito.
        std::io::ErrorKind::InvalidData => CoreError::new("tls", format!("La casella ({host}) non ha dimostrato di essere quella giusta: nulla è stato inviato")),
        _ => fail("Invio alla casella interrotto".into()),
    })?;
    let mut out = Vec::new();
    let mut buf = [0u8; 16384];
    loop {
        match s.read(&mut buf) {
            Ok(0) => break,
            Ok(n) => {
                out.extend_from_slice(&buf[..n]);
                if out.len() > MAX_RESPONSE {
                    return Err(fail("Risposta della casella troppo grande".into()));
                }
            }
            Err(_) => return Err(fail("Risposta della casella interrotta".into())),
        }
    }
    let p = out.windows(4).position(|w| w == b"\r\n\r\n").ok_or_else(|| fail("Risposta della casella non valida".into()))?;
    let status = String::from_utf8_lossy(&out[..p]).split(' ').nth(1).and_then(|x| x.parse().ok()).ok_or_else(|| fail("Risposta della casella non valida".into()))?;
    // La casella dice quanto è lunga la risposta: se ne è arrivata meno la connessione è caduta a metà, e si riprova.
    let head = String::from_utf8_lossy(&out[..p]);
    let declared = head.lines().filter_map(|l| l.split_once(':')).find(|(k, _)| k.trim().eq_ignore_ascii_case("content-length")).and_then(|(_, v)| v.trim().parse::<usize>().ok());
    if declared.is_some_and(|n| out.len() - (p + 4) < n) {
        return Err(fail("Risposta della casella interrotta".into()));
    }
    Ok(Reply { status, body: out[p + 4..].to_vec() })
}

/// Un socket semplice o uno cifrato.
trait Stream: Read + Write {}
impl<T: Read + Write> Stream for T {}

pub(super) fn relay_error(r: &Reply, what: &str) -> CoreError {
    let v: Value = serde_json::from_slice(&r.body).unwrap_or(Value::Null);
    let msg = v["error"]["message"].as_str().unwrap_or("errore sconosciuto");
    let code = match r.status {
        401 => "relay_unauthorized",
        403 => "relay_forbidden",
        423 => "relay_closing",
        507 => "relay_full",
        _ => "relay_error",
    };
    let hint = if r.status == 401 { " (il token non è valido: ripeti l'abbinamento)" } else { "" };
    CoreError::new(code, format!("{what}: {msg}{hint}"))
}

// ---------- Comandi interni (ognuno tocca l'archivio per un attimo) ----------

/// Parametri del collegamento per il ciclo di rete.
fn net_link(conn: &Connection, args: &Value) -> CoreResult<Value> {
    let key = GroupKey::parse(args["key"].as_str().ok_or_else(|| CoreError::arg("key"))?)?;
    conn.execute("DELETE FROM _sync_return WHERE at < ?1", [days_ago(RETURN_DAYS)])?;
    removed::prune(conn)?;
    heal_clock(conn)?;
    link::settle_late(conn)?;
    settle_with(conn, Some(&key))?;
    let l = link::active_link(conn, &key)?;
    let erase: i64 = conn.query_row("SELECT erase FROM _sync_link WHERE id = 1", [], |r| r.get(0))?;
    Ok(json!({ "relay": l.relay, "slot": l.slot, "in_pos": l.in_pos, "erase": erase }))
}

fn net_outgoing(conn: &Connection, args: &Value) -> CoreResult<Value> {
    let key = GroupKey::parse(args["key"].as_str().ok_or_else(|| CoreError::arg("key"))?)?;
    Ok(match link::next_outgoing(conn, &key, link::default_limit())? {
        None => Value::Null,
        Some(o) => json!({ "n": o.n, "blob": B64.encode(&o.blob), "cursor": o.cursor, "since": o.since, "rows": o.rows, "hello": o.hello, "ret": o.ret }),
    })
}

fn net_incoming(conn: &Connection, args: &Value) -> CoreResult<Value> {
    let key = GroupKey::parse(args["key"].as_str().ok_or_else(|| CoreError::arg("key"))?)?;
    let blob = B64.decode(args["blob"].as_str().unwrap_or("")).map_err(|_| CoreError::new("bad_block", "Blocco non valido"))?;
    link::receive_from(conn, &key, &blob, args["pos"].as_i64(), args["slot"].as_str().filter(|s| !s.is_empty()))
}

pub(super) fn handle_net(conn: &Connection, cmd: &str, args: &Value) -> Option<CoreResult<Value>> {
    Some(match cmd {
        "net.link" => net_link(conn, args),
        "net.outgoing" => net_outgoing(conn, args),
        "net.incoming" => net_incoming(conn, args),
        "net.sent" => link::sent(conn, args["n"].as_i64().unwrap_or(0), args["cursor"].as_i64().unwrap_or(0), args["since"].as_i64().unwrap_or(0), args["hello"] == true)
            .and_then(|_| Ok(conn.execute("DELETE FROM _sync_return WHERE id = ?1", [args["ret"].as_i64()])?))
            .map(|_| json!({})),
        "net.finish_erase" => finish_erase(conn),
        "net.erased" => conn.execute("UPDATE _sync_link SET erase = 0 WHERE id = 1", []).map(|_| json!({})).map_err(Into::into),
        "net.proofs" => proofs::pending(conn),
        "net.proofs_sent" => proofs::sent(conn, args["mark"].as_str().unwrap_or("")),
        "net.skip" => link::skip_seq(conn, args["n"].as_i64().unwrap_or(0)).map(|_| json!({})),
        "net.advance" => conn
            .execute("UPDATE _sync_link SET in_pos = MAX(in_pos, ?1), last_sync_at = ?2 WHERE id = 1", (args["pos"].as_i64().unwrap_or(0), now_label()))
            .map(|_| json!({}))
            .map_err(Into::into),
        "net.rewind" => conn.execute("UPDATE _sync_link SET in_pos = ?1 WHERE id = 1", [args["pos"].as_i64().unwrap_or(0)]).map(|_| json!({})).map_err(Into::into),
        "net.discard" => conn
            .execute(
                "UPDATE _sync_link SET in_pos = MAX(in_pos, ?1), want_full = CASE WHEN ?3 = 'clock_drift' THEN want_full ELSE 1 END, last_error = ?2, last_error_code = ?3 WHERE id = 1",
                (args["pos"].as_i64().unwrap_or(0), args["message"].as_str().unwrap_or(""), args["code"].as_str().unwrap_or("auth_failed")),
            )
            .map(|_| json!({}))
            .map_err(Into::into),
        "net.error" => {
            link::note_error(conn, &CoreError::new(args["code"].as_str().unwrap_or("network"), args["message"].as_str().unwrap_or("")));
            Ok(json!({}))
        }
        // Il giro è arrivato in fondo: non si è più fermi. Con `keep` resta l'avviso di un blocco scartato.
        "net.clear_error" => link::moving(conn).and_then(|_| if args["keep"] == true { Ok(()) } else { link::clear_error(conn) }).map(|_| json!({})),
        "net.access" => access(conn, args),
        "relay.new_access" => new_access(&|c, a| crate::dispatch(conn, c, a), args),
        _ => return None,
    })
}

// ---------- Ciclo di scambio ----------

pub type Db<'a> = &'a dyn Fn(&str, &Value) -> CoreResult<Value>;

/// Un giro di sincronizzazione: prima si riceve (così l'elenco di ciò che si è visto è aggiornato), poi si manda.
/// Riprende da dove era arrivato: ogni blocco ricevuto e ogni blocco mandato avanza il punto di scambio da solo.
pub(super) fn run_loop(db: Db, args: &Value) -> CoreResult<Value> {
    let result = run_inner(db, args);
    match &result {
        Ok(r) => {
            // Un blocco scartato lascia il suo avviso fino al giro successivo.
            let _ = db("sync.net.clear_error", &json!({ "keep": r["discarded"].as_i64().unwrap_or(0) > 0 }));
        }
        // L'ultimo errore resta nell'archivio, per mostrarlo nelle impostazioni. Mai chiavi né token.
        Err(e) => {
            let _ = db("sync.net.error", &json!({ "code": e.code, "message": e.message }));
        }
    }
    result
}

fn run_inner(db: Db, args: &Value) -> CoreResult<Value> {
    let key = args["key"].as_str().ok_or_else(|| CoreError::arg("key"))?;
    let token = args["token"].as_str().ok_or_else(|| CoreError::arg("token"))?;
    let max_blocks = args["max_blocks"].as_i64().unwrap_or(2000);
    let kv = json!({ "key": key });
    let l = db("sync.net.link", &kv)?;
    let relay = l["relay"].as_str().unwrap_or("").to_string();
    let slot = l["slot"].as_str().unwrap_or("").to_string();
    let mut in_pos = l["in_pos"].as_i64().unwrap_or(0);

    // Una cancellazione rimasta a metà si finisce prima di tutto, e si dice subito: se la rete cadesse dopo, l'app non saprebbe di
    // dover togliere anche foto e documenti. Lo scambio lo fa il giro che segue.
    if db("sync.net.finish_erase", &json!({}))?["erased"] == true {
        return Ok(json!({
            "received_blocks": 0, "discarded": 0, "erased": true, "applied": 0, "conflicts": 0, "rejected": 0, "pending": 0,
            "sent_blocks": 0, "sent_rows": 0, "more": true,
        }));
    }

    // Il token deve essere quello del posto di questo dispositivo.
    let me = request(&relay, "GET", "/v1/me", token, b"")?;
    if me.status != 200 {
        return Err(relay_error(&me, "La casella ha rifiutato questo dispositivo"));
    }
    let me: Value = serde_json::from_slice(&me.body).unwrap_or(Value::Null);
    let acked = me["acked"].as_i64().unwrap_or(0);
    // Più avanti di tutto ciò che la casella ha mai avuto: la posizione non viene da lei, e nasconderebbe i blocchi nuovi.
    // Si riparte da quella che la casella sa confermata (una casella di prima non dice `top`).
    if me["top"].as_i64().is_some_and(|top| in_pos > top) {
        db("sync.net.rewind", &json!({ "pos": acked }))?;
        in_pos = acked;
    }
    if me["label"].as_str() != Some(slot.as_str()) {
        return Err(CoreError::new("wrong_slot", "Il token non è di questo dispositivo: ripeti l'abbinamento"));
    }

    if me["consents"] == true {
        proofs::deliver(db, &relay, token);
    }

    // Il posto dato con l'ultimo codice: un blocco che viene da lì dice che il codice è stato usato.
    let new_slot = db("sync.net.access", &json!({}))?["label"].as_str().map(str::to_string);

    // --- ricevere ---
    let mut discarded = 0i64;
    let (mut received, mut applied, mut conflicts, mut rejected, mut pending) = (0i64, 0i64, 0i64, 0i64, 0i64);
    let mut erased = false;
    let mut stop = None;
    'receive: loop {
        let list = request(&relay, "GET", &format!("/v1/blobs?after={in_pos}&limit=50"), token, b"")?;
        if list.status != 200 {
            return Err(relay_error(&list, "Elenco dalla casella non riuscito"));
        }
        let list: Value = serde_json::from_slice(&list.body).unwrap_or(Value::Null);
        let blocks = list["blocks"].as_array().cloned().unwrap_or_default();
        for b in &blocks {
            let (seq, bslot, n) = (b["seq"].as_i64().unwrap_or(0), b["slot"].as_str().unwrap_or(""), b["n"].as_i64().unwrap_or(0));
            // La casella elenca solo ciò che viene dopo: un numero che non cresce farebbe girare per sempre.
            if seq <= in_pos {
                return Err(CoreError::new("relay_error", "Elenco dalla casella non riuscito"));
            }
            if new_slot.as_deref() == Some(bslot) {
                db("sync.net.access", &json!({ "used": true }))?;
            }
            let g = request(&relay, "GET", &format!("/v1/blobs/{bslot}/{n}"), token, b"")?;
            if g.status == 404 {
                // Già cancellato (confermato da tutti): si va oltre.
                db("sync.net.advance", &json!({ "pos": seq }))?;
                in_pos = seq;
                continue;
            }
            if g.status != 200 {
                return Err(relay_error(&g, "Lettura di un blocco non riuscita"));
            }
            let r = match db("sync.net.incoming", &json!({ "key": key, "blob": B64.encode(&g.body), "pos": seq, "slot": bslot })) {
                Ok(r) => r,
                // Un blocco alterato o illeggibile non deve fermare per sempre lo scambio: si scarta (nulla è applicato),
                // si va oltre e si chiede all'altro dispositivo di rimandare tutto. `wrong_key` invece è un errore di tutto il gruppo.
                Err(e) if e.code == "auth_failed" || e.code == "bad_block" => {
                    db("sync.net.discard", &json!({ "pos": seq, "code": e.code, "message": "Un blocco ricevuto era alterato ed è stato scartato. Ho chiesto all'altro dispositivo di rimandare i dati." }))?;
                    discarded += 1;
                    in_pos = seq;
                    continue;
                }
                // Primo scambio con un codice nuovo: i blocchi che questo stesso dispositivo aveva mandato dal posto di prima
                // (`new_access`) sono ancora lì. Non c'è nulla da ricevere né da segnalare. Dopo il primo scambio, invece, è un avviso.
                Err(e) if e.code == "same_device" && acked == 0 => {
                    db("sync.net.advance", &json!({ "pos": seq }))?;
                    in_pos = seq;
                    continue;
                }
                // Lo stesso per un blocco integro che qui non si può accettare: chi l'ha scritto ha la data avanti (vedi
                // `sync.late`) o l'ha scritto male. L'avviso dice perché; gli altri blocchi e i nostri viaggiano.
                Err(e) if ["clock_drift", "invalid_file", "encrypted", "invalid_argument", "same_device"].contains(&e.code.as_str()) => {
                    db("sync.net.discard", &json!({ "pos": seq, "code": e.code, "message": e.message }))?;
                    discarded += 1;
                    in_pos = seq;
                    continue;
                }
                // Da leggere dopo l'aggiornamento dell'app: si aspetta lì, ma intanto si manda.
                Err(e) if e.code == "unsupported_version" => {
                    stop = Some(e);
                    break 'receive;
                }
                Err(e) => return Err(e),
            };
            received += 1;
            applied += r["applied"].as_i64().unwrap_or(0);
            erased |= r["erased"].as_bool().unwrap_or(false);
            conflicts += r["conflicts"].as_i64().unwrap_or(0);
            rejected += r["rejected"].as_i64().unwrap_or(0);
            pending = r["pending"].as_i64().unwrap_or(0);
            in_pos = seq;
        }
        if !list["more"].as_bool().unwrap_or(false) || blocks.is_empty() {
            break;
        }
    }
    // Si conferma solo ciò che la casella non sa già: un giro a vuoto non le fa riscrivere il disco.
    if in_pos > acked {
        let ack = request(&relay, "POST", "/v1/ack", token, json!({ "upto": in_pos }).to_string().as_bytes())?;
        if ack.status != 200 {
            return Err(relay_error(&ack, "Conferma alla casella non riuscita"));
        }
    }

    // Prima di mandare: un posto mai usato tiene occupata la casella. Se non riesce, si riprova al giro dopo.
    if new_slot.is_some() {
        let _ = settle_access(db, &relay, token);
    }

    // --- consenso tolto: via dalla casella i blocchi già letti qui (uno arrivato in questo istante può essere una
    // restituzione del server), prima di rispedire il resto ---
    let erase = db("sync.net.link", &kv)?["erase"].as_i64().unwrap_or(0);
    if erase > 0 {
        let r = request(&relay, "DELETE", &if erase > 1 { format!("/v1/blobs?upto={in_pos}") } else { "/v1/blobs?mine=1".into() }, token, b"")?;
        match r.status {
            200 => {
                db("sync.net.erased", &json!({}))?;
            }
            404 => {} // casella di una versione precedente: si riprova quando sarà aggiornata
            _ => return Err(relay_error(&r, "Cancellazione dalla casella non riuscita")),
        }
    }

    // --- mandare ---
    let (mut sent_blocks, mut sent_rows) = (0i64, 0i64);
    while sent_blocks < max_blocks {
        let o = db("sync.net.outgoing", &kv)?;
        if o.is_null() {
            break;
        }
        let mut n = o["n"].as_i64().unwrap_or(0);
        let blob = B64.decode(o["blob"].as_str().unwrap_or("")).unwrap_or_default();
        let mut tries = 0;
        loop {
            let put = request(&relay, "PUT", &format!("/v1/blobs/{slot}/{n}"), token, &blob)?;
            match put.status {
                201 => break,
                // Un invio precedente è arrivato ma non l'avevamo saputo: stesso contenuto (o più vecchio), numero successivo.
                409 if tries < 5 => {
                    db("sync.net.skip", &json!({ "n": n }))?;
                    n += 1;
                    tries += 1;
                }
                _ => return Err(relay_error(&put, "Invio alla casella non riuscito")),
            }
        }
        db("sync.net.sent", &json!({ "n": n, "cursor": o["cursor"], "since": o["since"], "hello": o["hello"], "ret": o["ret"] }))?;
        sent_blocks += 1;
        sent_rows += o["rows"].as_i64().unwrap_or(0);
    }
    // Account riaperto: qui si è mandato tutto, consensi tolti compresi. Ora l'IA sul server può ripartire.
    // Se non riesce, si rifà al giro dopo.
    if me["reopening"] == true && sent_blocks < max_blocks {
        let _ = request(&relay, "DELETE", "/v1/close?ready=1", token, b"");
    }
    if let Some(e) = stop {
        return Err(e);
    }
    Ok(json!({
        "received_blocks": received, "discarded": discarded, "erased": erased, "applied": applied, "conflicts": conflicts, "rejected": rejected, "pending": pending,
        "sent_blocks": sent_blocks, "sent_rows": sent_rows, "more": sent_blocks >= max_blocks,
    }))
}

// ---------- Casella ospitata da questo dispositivo (forma diretta: il Mac) ----------

static HOST: OnceLock<Mutex<Option<wellcraft_relay::Handle>>> = OnceLock::new();

fn host() -> &'static Mutex<Option<wellcraft_relay::Handle>> {
    HOST.get_or_init(|| Mutex::new(None))
}

/// `host.start {dir, listen, owner?}`: avvia la casella in questo processo. La prima volta crea il dispositivo
/// proprietario (`owner`, predefinito «mac») e ne restituisce il token, una sola volta: l'app lo mette nel Portachiavi.
fn host_start(args: &Value) -> CoreResult<Value> {
    let dir = crate::store::s(args, "dir")?;
    let listen: std::net::SocketAddr = crate::store::s(args, "listen")?.parse().map_err(|_| CoreError::new("invalid_address", "Indirizzo di ascolto non valido (esempio: 100.64.0.1:7077)"))?;
    let mut g = host().lock().unwrap();
    if g.is_some() {
        return Err(CoreError::new("already_running", "La casella è già accesa"));
    }
    let cfg = wellcraft_relay::Config::new(dir, listen);
    let h = wellcraft_relay::start(&cfg).map_err(|e| CoreError::new("host", format!("Casella non avviata: {e}")))?;
    let mut out = json!({ "listen": h.addr.to_string(), "url": format!("http://{}", h.addr) });
    if h.store.devices().is_empty() {
        let owner = args["owner"].as_str().unwrap_or("mac");
        out["owner_token"] = json!(h.store.add_device(owner, true).map_err(|e| CoreError::new("host", e.to_string()))?);
        out["owner"] = json!(owner);
    }
    *g = Some(h);
    Ok(out)
}

fn host_status() -> Value {
    match host().lock().unwrap().as_ref() {
        None => json!({ "running": false }),
        Some(h) => {
            let (blocks, bytes) = h.store.usage();
            json!({
                "running": true, "listen": h.addr.to_string(), "url": format!("http://{}", h.addr), "blocks": blocks, "bytes": bytes,
                "devices": h.store.devices().iter().map(|(l, o, a)| json!({ "label": l, "owner": o, "acked": a })).collect::<Vec<_>>(),
            })
        }
    }
}

/// Ferma la casella ospitata (se c'è).
pub fn host_stop() {
    if let Some(h) = host().lock().unwrap().take() {
        h.stop();
    }
}

/// `relay.add_device {relay, token, label, replace?}`: un proprietario crea il dispositivo nuovo sulla casella e ottiene il suo token.
/// Con `replace`, se il posto è occupato, il token di prima vale fino al primo uso di quello nuovo. Una casella che non lo
/// conosce risponde come sempre che il posto è occupato: errore `relay_exists`, e non è cambiato nulla.
fn relay_add(args: &Value) -> CoreResult<Value> {
    let (relay, token, label) = (crate::store::s(args, "relay")?, crate::store::s(args, "token")?, crate::store::s(args, "label")?);
    let r = request(relay, "POST", "/v1/devices", token, json!({ "label": label, "replace": args["replace"] == true }).to_string().as_bytes())?;
    if r.status != 201 {
        let e = relay_error(&r, "Dispositivo non creato sulla casella");
        return Err(if r.status == 409 { CoreError::new("relay_exists", e.message) } else { e });
    }
    Ok(serde_json::from_slice(&r.body).unwrap_or(Value::Null))
}

fn relay_remove(args: &Value) -> CoreResult<Value> {
    let (relay, token, label) = (crate::store::s(args, "relay")?, crate::store::s(args, "token")?, crate::store::s(args, "label")?);
    let r = request(relay, "DELETE", &format!("/v1/devices/{label}"), token, b"")?;
    if r.status != 200 {
        return Err(relay_error(&r, "Dispositivo non tolto dalla casella"));
    }
    Ok(json!({ "removed": true }))
}

// ---------- Codice nuovo senza togliere l'accesso di prima ----------
//
// Una casella aggiornata sostituisce il token al primo uso di quello nuovo (`replace`): fa tutto lei. Quella di prima ne custodisce
// uno solo per posto, e rifarlo toglierebbe subito l'accesso a chi è collegato. Ma il nome del posto è libero: lì il codice nuovo
// ne riceve uno suo («iphone-2»), e quello di prima («iphone») si toglie quando il nuovo è stato usato.

/// `<posto> <da quando, in ms>` e, appena arriva qualcosa da lì, ` usato`. Resta su questo dispositivo, senza token.
pub(super) const NEW_ACCESS: &str = "sync.new_access";
/// Un codice mai usato si toglie dopo un giorno: finché c'è, la casella conserva ogni blocco per chi non arriverà.
const UNUSED_ACCESS_MS: i64 = 24 * 60 * 60 * 1000;

/// `net.access {used?, clear?, set?: posto}` → `{label, since, used, expired}`, o `null` se nessun codice aspetta.
pub(super) fn access(conn: &Connection, args: &Value) -> CoreResult<Value> {
    if args["clear"] == true {
        conn.execute("DELETE FROM settings WHERE key = ?1", [NEW_ACCESS])?;
    } else if let Some(label) = args["set"].as_str() {
        conn.execute("INSERT INTO settings (key, value) VALUES (?1, ?2) ON CONFLICT(key) DO UPDATE SET value = excluded.value", (NEW_ACCESS, format!("{label} {}", now_ms())))?;
    } else if args["used"] == true {
        conn.execute("UPDATE settings SET value = value || ' usato' WHERE key = ?1 AND value NOT LIKE '% usato'", [NEW_ACCESS])?;
    }
    let v: Option<String> = conn.query_row("SELECT value FROM settings WHERE key = ?1", [NEW_ACCESS], |r| r.get(0)).optional()?;
    let Some(v) = v else { return Ok(Value::Null) };
    let mut p = v.split(' ');
    let (label, since) = (p.next().unwrap_or(""), p.next().and_then(|x| x.parse::<i64>().ok()).unwrap_or(0));
    Ok(json!({ "label": label, "since": since, "used": p.next().is_some(), "expired": now_ms() - since > UNUSED_ACCESS_MS }))
}

/// «iphone», «iphone-2», «iphone-3»… sono lo stesso posto rinnovato.
fn same_place(label: &str, peer: &str) -> bool {
    label == peer || label.strip_prefix(peer).and_then(|r| r.strip_prefix('-')).is_some_and(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()))
}

fn remove_place(relay: &str, token: &str, label: &str) -> CoreResult<()> {
    let r = request(relay, "DELETE", &format!("/v1/devices/{label}"), token, b"")?;
    // 404: non c'è già più.
    if r.status == 200 || r.status == 404 { Ok(()) } else { Err(relay_error(&r, "Dispositivo non tolto dalla casella")) }
}

/// Il codice nuovo è stato usato: si toglie il posto di prima. È scaduto senza che nessuno lo usasse: si toglie il suo, e
/// chi era collegato resta collegato. Altrimenti si aspetta.
fn settle_access(db: Db, relay: &str, token: &str) -> CoreResult<()> {
    let a = db("sync.net.access", &json!({}))?;
    let Some(new) = a["label"].as_str() else { return Ok(()) };
    let list = relay_devices(&json!({ "relay": relay, "token": token }))?;
    let list = list["devices"].as_array().cloned().unwrap_or_default();
    if let Some(mine) = list.iter().find(|d| d["label"] == new) {
        // Chi conferma di aver ricevuto, o ha mandato qualcosa, ha usato il codice.
        let mut used = a["used"] == true || mine["acked"].as_i64().unwrap_or(0) > 0;
        if !used {
            let r = request(relay, "GET", "/v1/blobs?after=0&limit=500", token, b"")?;
            if r.status != 200 {
                return Err(relay_error(&r, "Elenco dalla casella non riuscito"));
            }
            let v: Value = serde_json::from_slice(&r.body).unwrap_or(Value::Null);
            used = v["blocks"].as_array().is_some_and(|b| b.iter().any(|b| b["slot"] == new));
        }
        if used {
            let peer = new.rsplit_once('-').filter(|(p, _)| same_place(new, p)).map_or(new, |(p, _)| p);
            for d in list.iter().filter(|d| d["owner"] != true && d["label"] != new) {
                let label = d["label"].as_str().unwrap_or("");
                if same_place(label, peer) {
                    remove_place(relay, token, label)?;
                }
            }
        } else if a["expired"] == true {
            remove_place(relay, token, new)?;
        } else {
            return Ok(());
        }
    }
    db("sync.net.access", &json!({ "clear": true }))?;
    Ok(())
}

#[cfg(test)]
thread_local! {
    /// Per le prove: la casella non conosce `replace`, come quelle non aggiornate.
    pub(super) static OLD_RELAY: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}

/// `relay.new_access {relay, token, label, fresh?}` → `{label, token, keeps, expires, valid_s}`: il posto per un codice nuovo. Se `label` è già
/// di qualcuno, il suo accesso vale finché il codice nuovo non viene usato (`keeps`). `expires`: il codice vale un giorno. `valid_s`: la
/// durata che la casella applica da sé, se la conosce (`null` con quelle di prima: il codice non scade). Con
/// `fresh` l'accesso di prima si toglie subito: gruppo appena creato, o il codice per l'IA.
fn new_access(db: Db, args: &Value) -> CoreResult<Value> {
    let (relay, token, peer) = (crate::store::s(args, "relay")?, crate::store::s(args, "token")?, crate::store::s(args, "label")?);
    // Il codice fatto prima può essere già stato usato senza che qui si sia ancora visto: allora è lui quello da tenere.
    settle_access(db, relay, token)?;
    if let Some(unused) = db("sync.net.access", &json!({}))?["label"].as_str().filter(|l| same_place(l, peer)) {
        remove_place(relay, token, unused)?;
        db("sync.net.access", &json!({ "clear": true }))?;
    }
    let list = relay_devices(&json!({ "relay": relay, "token": token }))?;
    let (mut taken, mut here) = (Vec::new(), Vec::new());
    for d in list["devices"].as_array().into_iter().flatten() {
        let label = d["label"].as_str().unwrap_or("").to_string();
        if d["owner"] != true && same_place(&label, peer) {
            if args["fresh"] == true {
                remove_place(relay, token, &label)?;
                continue;
            }
            here.push(label.clone());
        }
        taken.push(label);
    }
    #[cfg(test)]
    let knows = !OLD_RELAY.with(|o| o.get());
    #[cfg(not(test))]
    let knows = true;
    if let ([one], true) = (here.as_slice(), knows) {
        match relay_add(&json!({ "relay": relay, "token": token, "label": one, "replace": true })) {
            Ok(made) => return Ok(json!({ "label": one, "token": made["token"], "keeps": true, "expires": false, "valid_s": made["expires_in"] })),
            Err(e) if e.code == "relay_exists" => {}
            Err(e) => return Err(e),
        }
    }
    let keeps = !here.is_empty();
    let label = std::iter::once(peer.to_string()).chain((2..).map(|n| format!("{peer}-{n}"))).find(|l| !taken.contains(l)).unwrap_or_default();
    let made = relay_add(&json!({ "relay": relay, "token": token, "label": label }))?;
    if keeps {
        db("sync.net.access", &json!({ "set": label }))?;
    }
    Ok(json!({ "label": label, "token": made["token"], "keeps": keeps, "expires": keeps, "valid_s": made["expires_in"] }))
}

/// `relay.me {relay, token}` → nome del posto di questo token sulla casella (serve a chi abbina con un token proprietario).
fn relay_me(args: &Value) -> CoreResult<Value> {
    let (relay, token) = (crate::store::s(args, "relay")?, crate::store::s(args, "token")?);
    let r = request(relay, "GET", "/v1/me", token, b"")?;
    if r.status != 200 {
        return Err(relay_error(&r, "La casella ha rifiutato il token"));
    }
    Ok(serde_json::from_slice(&r.body).unwrap_or(Value::Null))
}

/// `relay.close {relay, token, undo}`: chiude l'account, o lo riapre con `undo` → `{closing}`.
fn relay_close(args: &Value) -> CoreResult<Value> {
    let (relay, token, undo) = (crate::store::s(args, "relay")?, crate::store::s(args, "token")?, args["undo"] == true);
    let r = request(relay, if undo { "DELETE" } else { "POST" }, "/v1/close", token, b"")?;
    if r.status != 200 {
        return Err(relay_error(&r, if undo { "Account non riaperto" } else { "Account non chiuso" }));
    }
    Ok(serde_json::from_slice(&r.body).unwrap_or(Value::Null))
}

/// `relay.devices {relay, token}` → i posti sulla casella. Solo per il proprietario.
fn relay_devices(args: &Value) -> CoreResult<Value> {
    let (relay, token) = (crate::store::s(args, "relay")?, crate::store::s(args, "token")?);
    let r = request(relay, "GET", "/v1/devices", token, b"")?;
    if r.status != 200 {
        return Err(relay_error(&r, "Elenco dei dispositivi non riuscito"));
    }
    Ok(serde_json::from_slice(&r.body).unwrap_or(Value::Null))
}

pub(super) fn handle_host(cmd: &str, args: &Value) -> Option<CoreResult<Value>> {
    Some(match cmd {
        "host.start" => host_start(args),
        "host.stop" => {
            host_stop();
            Ok(json!({ "running": false }))
        }
        "host.status" => Ok(host_status()),
        "relay.me" => relay_me(args),
        "relay.add_device" => relay_add(args),
        "relay.remove_device" => relay_remove(args),
        "relay.close" => relay_close(args),
        "relay.devices" => relay_devices(args),
        _ => return None,
    })
}

/// `sync.run` con l'archivio globale: l'archivio si blocca solo per i singoli comandi, non durante la rete.
pub fn run_global(args: &Value) -> CoreResult<Value> {
    run_with(&|c, a| crate::call(c, a), args)
}

/// `sync.relay.new_access` con l'archivio globale: come `run_global`.
pub fn new_access_global(args: &Value) -> CoreResult<Value> {
    new_access(&|c, a| crate::call(c, a), args)
}

/// `sync.copy.*` che parlano in rete, con l'archivio globale: come `run_global`.
pub fn copy_global(cmd: &str, args: &Value) -> CoreResult<Value> {
    copy::net(&|c, a| crate::call(c, a), cmd, args)
}

/// `sync.run` per chi ha un archivio suo (il server MCP): `db` esegue un comando del nucleo e torna subito, così
/// l'archivio si blocca solo per i singoli comandi. Con `wait_s` non scambia: aspetta che ci sia qualcosa da ricevere.
pub fn run_with(db: Db, args: &Value) -> CoreResult<Value> {
    match args["wait_s"].as_i64() {
        Some(s) => wait(db, args, s),
        None => run_loop(db, args),
    }
}

/// `sync.run {key, token, wait_s}`: tiene aperta una richiesta alla casella finché arriva un blocco di un altro
/// dispositivo, al massimo `wait_s` secondi. Non scambia nulla e non scrive nell'archivio: → `{new, held}`.
/// `held` è falso se la casella ha risposto subito senza novità (una versione che non sa aspettare): chi chiama
/// in ciclo deve allora fare una pausa da sé.
fn wait(db: Db, args: &Value, wait_s: i64) -> CoreResult<Value> {
    let token = args["token"].as_str().ok_or_else(|| CoreError::arg("token"))?;
    let l = db("sync.net.link", &json!({ "key": args["key"] }))?;
    let wait_s = wait_s.clamp(0, MAX_WAIT_S);
    let start = std::time::Instant::now();
    let path = format!("/v1/blobs?after={}&limit=1&wait={wait_s}", l["in_pos"].as_i64().unwrap_or(0));
    let list = request(l["relay"].as_str().unwrap_or(""), "GET", &path, token, b"")?;
    if list.status != 200 {
        return Err(relay_error(&list, "Elenco dalla casella non riuscito"));
    }
    let list: Value = serde_json::from_slice(&list.body).unwrap_or(Value::Null);
    let new = list["blocks"].as_array().is_some_and(|b| !b.is_empty());
    Ok(json!({ "new": new, "held": new || start.elapsed().as_secs_f64() >= wait_s as f64 * 0.5 }))
}
