//! Il server MCP come dispositivo della sincronizzazione: ha un archivio suo, riceve
//! prima di leggere, spedisce dopo ogni scrittura riuscita, e un ciclo di fondo tiene l'archivio aggiornato e
//! riprova quando la casella non risponde.
//!
//! La chiave del gruppo e il token della casella stanno in un file 0600 accanto all'archivio: dove gira (Termux)
//! non c'è un Portachiavi. Non passano mai da argomenti, log o risposte. I comandi `sync.*` restano fuori
//! dall'elenco degli strumenti: qui li chiama il server, non l'IA.

use crate::http::lock;
use serde_json::{json, Value};
use std::io::{BufRead, Write};
use std::path::Path;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use wellcraft_core::{dispatch, store, sync, Connection, CoreError, CoreResult};

/// Attesa dopo il primo errore; raddoppia a ogni errore di fila, fino a `SLOWEST`.
const FIRST_RETRY: Duration = Duration::from_secs(5);
const SLOWEST: Duration = Duration::from_secs(120);

struct Creds {
    key: String,
    token: String,
}

#[derive(Default)]
struct Health {
    fails: u32,
    retry_at: Option<Instant>,
    last_error: Option<CoreError>,
    /// L'ultimo contatto riuscito, contato senza guardare l'ora del computer.
    contact: Option<Instant>,
}

/// Uscita dopo una revoca: systemd non riavvia (`RestartPreventExitStatus`), non c'è più nulla da servire.
pub const REVOKED: i32 = 75;

pub struct Device {
    creds: Creds,
    /// Gli archivi da cancellare se la persona toglie questo server dai suoi dispositivi. Vuoto: non si cancella nulla.
    pub wipe: Vec<String>,
    /// Uno scambio alla volta: due insieme manderebbero lo stesso blocco.
    turn: Mutex<()>,
    health: Mutex<Health>,
}

/// Quanto l'IA può leggere e scrivere senza che la casella risponda. Un consenso tolto su un altro dispositivo arriva
/// da lì: a scambi fermi questo server non può saperlo.
const LONGEST_SILENCE: Duration = Duration::from_secs(24 * 3600);
/// Quando la casella ha risposto l'ultima volta e l'ora più avanti vista da allora, in millisecondi UTC. `sync.*`: non viaggia.
const CONTACT: &str = "sync.contact";
/// Di quanto l'ora può tornare indietro da sola, quando il computer la corregge.
const CLOCK_SLACK_MS: i64 = 120_000;

/// `mark`: (ultimo contatto, ora più avanti vista). `running`: da quanto dura il silenzio secondo questo processo.
/// Un'ora tornata indietro non allunga il tempo: se non torna con quella già vista, si aspetta uno scambio.
fn silent_too_long(mark: Option<(i64, i64)>, now_ms: i64, running: Option<Duration>) -> bool {
    let Some((contact, latest)) = mark else { return true };
    running.is_some_and(|d| d > LONGEST_SILENCE) || now_ms < latest - CLOCK_SLACK_MS || now_ms.max(latest) - contact > LONGEST_SILENCE.as_millis() as i64
}

fn read_contact(conn: &Connection) -> Option<(i64, i64)> {
    let v: String = conn.query_row("SELECT value FROM settings WHERE key = ?1", [CONTACT], |r| r.get(0)).ok()?;
    let (a, b) = v.split_once(' ')?;
    Some((a.parse().ok()?, b.parse().ok()?))
}

fn write_contact(conn: &Connection, mark: (i64, i64)) {
    let _ = conn.execute("INSERT INTO settings (key, value) VALUES (?1, ?2) ON CONFLICT(key) DO UPDATE SET value = excluded.value", (CONTACT, format!("{} {}", mark.0, mark.1)));
}

/// Per un server senza credenziali della sincronizzazione: vero se l'archivio è una copia sul server che è stata collegata
/// (un ripristino a metà, un file perso, `sync leave`). Un consenso tolto nell'app qui non può più arrivare.
/// Un archivio mai collegato no: aspetta `/collega`. Uno senza il segno del server nemmeno: lo sincronizza l'app.
pub fn cut_off(conn: &Connection) -> bool {
    let linked = conn.query_row("SELECT state <> 'unlinked' FROM _sync_link WHERE id = 1", [], |r| r.get::<_, bool>(0)).unwrap_or(true);
    sync::holds_for_ai(conn).unwrap_or(true) && (linked || read_contact(conn).is_some())
}

fn retry_after(fails: u32) -> Duration {
    (FIRST_RETRY * 2u32.saturating_pow(fails.saturating_sub(1).min(8))).min(SLOWEST)
}

impl Device {
    /// Il dispositivo, se accanto all'archivio c'è il file delle credenziali.
    pub fn open(path: &str) -> CoreResult<Option<Device>> {
        if !Path::new(path).exists() {
            return Ok(None);
        }
        Ok(Some(Device { creds: read_creds(path)?, wipe: Vec::new(), turn: Mutex::new(()), health: Mutex::new(Health::default()) }))
    }

    /// Uno scambio completo: riceve, poi spedisce. L'archivio si blocca solo per i singoli comandi, mai durante la rete.
    fn exchange(&self, db: &Mutex<Connection>) -> CoreResult<()> {
        let _turn = lock(&self.turn);
        let result = sync::run_with(&|cmd, args| dispatch(&lock(db), cmd, args), &json!({ "key": self.creds.key, "token": self.creds.token }));
        // Un blocco scartato potrebbe portare proprio un consenso tolto: questo giro non conta come ricevuto tutto.
        if result.as_ref().is_ok_and(|r| r["discarded"].as_i64().unwrap_or(0) == 0) {
            self.heard(db);
        }
        self.record(db, result.map(|_| ()))
    }

    /// La casella ha risposto e non ha altro per noi. Nell'archivio si scrive al massimo una volta al minuto.
    fn heard(&self, db: &Mutex<Connection>) {
        // Un blocco messo da parte perché chi l'ha scritto ha un'ora più avanti (o la nostra è indietro) non è ancora arrivato.
        if lock(db).query_row("SELECT EXISTS(SELECT 1 FROM settings WHERE key = 'sync.late')", [], |r| r.get::<_, bool>(0)).unwrap_or(true) {
            return;
        }
        // I due blocchi non si tengono mai insieme: `record` li prende nell'ordine opposto.
        lock(&self.health).contact = Some(Instant::now());
        let conn = lock(db);
        let now = chrono::Utc::now().timestamp_millis();
        if read_contact(&conn).is_none_or(|m| now - m.0 > 60_000 || silent_too_long(Some(m), now, None)) {
            write_contact(&conn, (now, now));
        }
    }

    /// Vero se la casella tace da più di 24 ore: l'IA non legge e non scrive finché uno scambio non riesce.
    pub fn shut(&self, db: &Mutex<Connection>) -> bool {
        let running = lock(&self.health).contact.map(|t| t.elapsed());
        let conn = lock(db);
        let now = chrono::Utc::now().timestamp_millis();
        let mark = read_contact(&conn);
        // L'ora più avanti vista resta scritta: se poi il computer torna indietro, si vede anche dopo un riavvio.
        if let Some((contact, latest)) = mark.filter(|m| now > m.1 + 60_000) {
            write_contact(&conn, (contact, now.max(latest)));
        }
        silent_too_long(mark, now, running)
    }

    fn record(&self, db: &Mutex<Connection>, result: CoreResult<()>) -> CoreResult<()> {
        let mut h = lock(&self.health);
        match &result {
            Ok(()) => {
                if h.fails > 0 {
                    eprintln!("wellcraft-mcp: sincronizzazione ripresa");
                }
                *h = Health { contact: h.contact, ..Health::default() };
            }
            // La casella risponde e non conosce più questo server: la persona l'ha scollegato.
            Err(e) if e.code == "relay_unauthorized" && !self.wipe.is_empty() => {
                eprintln!("wellcraft-mcp: scollegato dalla persona, cancello l'archivio");
                let _hold = lock(db);
                erase(&self.wipe);
                std::process::exit(REVOKED);
            }
            Err(e) => {
                if h.last_error.as_ref() != Some(e) {
                    eprintln!("wellcraft-mcp: sincronizzazione non riuscita: {}", e.message);
                }
                h.fails += 1;
                h.retry_at = Some(Instant::now() + retry_after(h.fails));
                h.last_error = Some(e.clone());
                drop(h);
                // Anche nell'archivio, per `sync status`.
                let _ = dispatch(&lock(db), "sync.net.error", &json!({ "code": e.code, "message": e.message }));
                self.shut(db); // tiene il conto dell'ora anche se nessuno chiede nulla
            }
        }
        result
    }

    /// Scambio chiesto da una chiamata dell'IA. Se l'ultimo è fallito da poco non riprova: una casella spenta non
    /// deve rallentare ogni risposta, e il ciclo di fondo ci pensa comunque.
    pub fn sync_now(&self, db: &Mutex<Connection>) -> CoreResult<()> {
        {
            let h = lock(&self.health);
            if let (Some(at), Some(e)) = (h.retry_at, &h.last_error) {
                if Instant::now() < at {
                    return Err(e.clone());
                }
            }
        }
        self.exchange(db)
    }

    /// Il ciclo di fondo. Non ritorna.
    pub fn follow(&self, db: &Mutex<Connection>) {
        let mut exchange = true;
        loop {
            if exchange && self.exchange(db).is_err() {
                let pause = lock(&self.health).retry_at.map(|t| t.saturating_duration_since(Instant::now())).unwrap_or(FIRST_RETRY);
                std::thread::sleep(pause);
                continue;
            }
            let wait = json!({ "key": self.creds.key, "token": self.creds.token, "wait_s": 25 });
            match sync::run_with(&|cmd, args| dispatch(&lock(db), cmd, args), &wait) {
                Ok(r) => {
                    // Novità da ricevere, oppure qualcosa rimasto da spedire.
                    exchange = r["new"] == true || self.to_send(db);
                    // Niente di nuovo: è come uno scambio riuscito.
                    if r["new"] != true {
                        self.heard(db);
                    }
                    if r["held"] != true {
                        std::thread::sleep(FIRST_RETRY); // una casella che non sa aspettare: il ritmo lo si dà qui
                    }
                }
                Err(e) => {
                    let _ = self.record(db, Err(e));
                    std::thread::sleep(lock(&self.health).retry_at.map(|t| t.saturating_duration_since(Instant::now())).unwrap_or(FIRST_RETRY));
                    exchange = true;
                }
            }
        }
    }

    fn to_send(&self, db: &Mutex<Connection>) -> bool {
        dispatch(&lock(db), "sync.status", &json!({})).is_ok_and(|s| s["link"]["to_send"].as_i64().unwrap_or(0) > 0)
    }
}

/// Cancella gli archivi SQLite con i loro file di lavoro, e le credenziali.
fn erase(paths: &[String]) {
    for p in paths {
        for end in ["", "-wal", "-shm", "-journal"] {
            if let Err(e) = std::fs::remove_file(format!("{p}{end}")) {
                if e.kind() != std::io::ErrorKind::NotFound {
                    eprintln!("wellcraft-mcp: non riesco a cancellare un file dell'archivio: {e}");
                }
            }
        }
    }
}

/// Ultima voce del registro delle modifiche: se cresce durante una chiamata, quella chiamata ha scritto dati che viaggiano.
pub fn log_end(conn: &Connection) -> i64 {
    conn.query_row("SELECT COALESCE(MAX(seq), 0) FROM _sync_log", [], |r| r.get(0)).unwrap_or(0)
}

/// L'ultima volta che un altro dispositivo collegato ha mandato qualcosa a questo archivio ("AAAA-MM-GGTHH:MM:SS").
pub fn last_peer(conn: &Connection) -> Option<String> {
    conn.query_row("SELECT MAX(last_at) FROM _sync_peers", [], |r| r.get(0)).ok().flatten()
}

/// Un dispositivo che non si fa sentire da più di due giorni forse non c'è più (app reinstallata, azzerata o scollegata).
const QUIET_DAYS: i64 = 2;

/// Che cosa dire all'IA sulla sincronizzazione, in coda alla risposta dello strumento. `peer`: vedi `last_peer`.
pub fn note(wrote: bool, outcome: &CoreResult<()>, peer: Option<&str>) -> Option<String> {
    let limit = (chrono::Local::now() - chrono::Duration::days(QUIET_DAYS)).format("%Y-%m-%dT%H:%M:%S").to_string();
    match (wrote, outcome) {
        (true, Ok(())) if peer.is_none() => Some("Sincronizzazione: la modifica è SALVATA sul server, ma nessun iPhone o Desk collegato ha mai scambiato dati con questo archivio: non la riceverà nessuno finché la persona non collega l'app. Dillo alla persona.".into()),
        (true, Ok(())) if peer.is_some_and(|p| p < limit.as_str()) => Some(format!(
            "Sincronizzazione: modifica spedita alla casella, ma nessun iPhone o Desk si fa sentire dal {}. Arriva alla prossima apertura dell'app; se la persona ha reinstallato, azzerato o scollegato l'app, non arriva finché non la ricollega. Dillo alla persona.",
            peer.unwrap_or_default().replace('T', " alle ")
        )),
        (true, Ok(())) => Some("Sincronizzazione: modifica spedita. Compare in pochi secondi dove WellCraft è aperto, altrimenti alla prossima apertura dell'app.".into()),
        (true, Err(e)) => Some(format!(
            "Sincronizzazione: la modifica è SALVATA ma non è ancora arrivata a iPhone e Desk ({}). Il server riprova da solo: non ripetere la scrittura, dillo alla persona.",
            e.message
        )),
        (false, Err(e)) => Some(format!("Sincronizzazione: non riesco a ricevere le ultime modifiche ({}). Questi dati possono non essere aggiornati: dillo alla persona.", e.message)),
        (false, Ok(())) => None,
    }
}

// ---------- Credenziali ----------

pub fn creds_path(explicit: Option<String>, db: &str) -> String {
    explicit.unwrap_or_else(|| {
        let dir = Path::new(db).parent().map(|p| p.to_string_lossy().to_string()).filter(|p| !p.is_empty()).unwrap_or_else(|| ".".into());
        format!("{dir}/wellcraft-mcp-sync.json")
    })
}

fn bad(m: impl Into<String>) -> CoreError {
    CoreError::new("invalid_argument", m)
}

fn read_creds(path: &str) -> CoreResult<Creds> {
    let fail = |e: std::io::Error| bad(format!("Credenziali della sincronizzazione non leggibili ({path}): {e}"));
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        if std::fs::metadata(path).map_err(fail)?.permissions().mode() & 0o077 != 0 {
            return Err(bad(format!("Il file {path} contiene la chiave ed è leggibile da altri: esegui «chmod 600» e riprova.")));
        }
    }
    let v: Value = serde_json::from_str(&std::fs::read_to_string(path).map_err(fail)?).map_err(|_| bad(format!("Credenziali della sincronizzazione non valide: {path}")))?;
    match (v["key"].as_str(), v["token"].as_str()) {
        (Some(k), Some(t)) => Ok(Creds { key: k.into(), token: t.into() }),
        _ => Err(bad(format!("Credenziali della sincronizzazione non valide: {path}"))),
    }
}

/// Crea il file già con permessi 0600; non sovrascrive mai.
pub(crate) fn write_creds(path: &str, key: &Value, token: &Value) -> CoreResult<()> {
    let mut opt = std::fs::OpenOptions::new();
    opt.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        opt.mode(0o600);
    }
    let text = json!({ "key": key, "token": token }).to_string();
    opt.open(path).and_then(|mut f| f.write_all(text.as_bytes()).and_then(|_| f.sync_all())).map_err(|e| match e.kind() {
        std::io::ErrorKind::AlreadyExists => bad(format!("C'è già un collegamento ({path}). Per rifarlo: wellcraft-mcp sync leave --db …")),
        _ => bad(format!("Non riesco a scrivere {path}: {e}")),
    })
}

// ---------- Comandi ----------

/// `new --db FILE`: crea un archivio vuoto, leggibile solo da questo utente.
pub fn new_archive(db: &str) -> CoreResult<()> {
    let mut opt = std::fs::OpenOptions::new();
    opt.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        opt.mode(0o600);
    }
    opt.open(db).map_err(|e| bad(format!("Non creo l'archivio {db}: {e}")))?;
    store::open(db)?;
    println!("Archivio vuoto creato: {db}");
    Ok(())
}

pub const SWITCHES: &[(&str, &str)] = &[
    ("enabled", "mcp.enabled"),
    ("training", "mcp.allow.training"), ("training.write", "mcp.allow.training.write"), ("training.delete", "mcp.allow.training.delete"),
    ("nutrition", "mcp.allow.nutrition"), ("nutrition.write", "mcp.allow.nutrition.write"), ("nutrition.delete", "mcp.allow.nutrition.delete"),
    ("health", "mcp.allow.health"), ("health.write", "mcp.allow.health.write"), ("health.delete", "mcp.allow.health.delete"),
    ("mind", "mcp.allow.mind"), ("mind.write", "mcp.allow.mind.write"), ("mind.delete", "mcp.allow.mind.delete"),
];

/// `permissions --db FILE [--on a,b] [--off c]`: gli interruttori di «La tua IA» di questo archivio. Non si
/// sincronizzano: quelli dell'app sull'iPhone non valgono qui, e viceversa. `write` è la scorciatoia di prima: modificare ed
/// eliminare nelle sole aree che si leggono già.
pub fn permissions(conn: &Connection, on: Option<String>, off: Option<String>) -> CoreResult<()> {
    for (list, value) in [(on, true), (off, false)] {
        for name in list.iter().flat_map(|l| l.split(',')).map(str::trim).filter(|n| !n.is_empty()) {
            if name == "write" {
                continue;
            }
            let (_, key) = SWITCHES.iter().find(|(n, _)| *n == name).ok_or_else(|| bad(format!("Interruttore sconosciuto: {name}. Ci sono: enabled, write, e training, nutrition, health, mind, anche con .write e .delete.")))?;
            if value && (name.starts_with("health") || name.starts_with("mind")) && sync::has_filter(conn)? {
                return Err(bad("Questo archivio non conserva Salute, quindi l'IA non può usarla. Per accenderla: wellcraft-mcp sync with-consent --db …"));
            }
            dispatch(conn, "settings.set", &json!({ "key": key, "value": value }))?;
        }
        if list.iter().flat_map(|l| l.split(',')).any(|n| n.trim() == "write") {
            for (area, _) in crate::permits::AREAS {
                let read = dispatch(conn, "settings.get", &json!({ "key": format!("mcp.allow.{area}") }))?["value"] == "true";
                for op in ["write", "delete"] {
                    if read || !value {
                        dispatch(conn, "settings.set", &json!({ "key": format!("mcp.allow.{area}.{op}"), "value": value }))?;
                    }
                }
            }
        }
    }
    for (name, key) in SWITCHES {
        let v = dispatch(conn, "settings.get", &json!({ "key": key }))?;
        println!("{name:<17} {}", if v["value"] == "true" { "acceso" } else { "spento" });
    }
    Ok(())
}

/// `sync join|status|leave --db FILE`.
pub fn cli(action: &str, conn: Connection, path: &str, with_data: bool) -> CoreResult<()> {
    match action {
        "join" => join(conn, path, with_data),
        "status" => {
            let s = dispatch(&conn, "sync.status", &json!({}))?;
            let l = &s["link"];
            let text = |v: &Value| v.as_str().unwrap_or("—").to_string();
            println!("salute: {}", if sync::has_filter(&conn)? { "non si conserva qui" } else if sync::is_server(&conn)? { "solo col consenso" } else { "si conserva qui" });
            if sync::is_server(&conn)? {
                let given = |p: &str| wellcraft_core::privacy::active(&conn, p).map(|x| if x { "dato" } else { "non dato" });
                println!("consenso salute sul server: {}\nconsenso IA legge: {}\nconsenso IA scrive: {}", given("server")?, given("ai_read")?, given("ai_write")?);
            }
            println!("stato: {}\ncasella: {}\nultimo scambio: {}\nultimo errore: {}\nda spedire: {}", text(&l["state"]), text(&l["relay"]), text(&l["last_sync_at"]), text(&l["last_error"]), l["to_send"]);
            Ok(())
        }
        // Da accendere prima di `join`: Salute e dati del corpo che arrivano si scartano.
        "without-health" => {
            sync::receive_without_health(&conn)?;
            println!("Salute e dati del corpo: non si conservano qui");
            Ok(())
        }
        // Al posto del filtro: Salute entra solo se la persona l'ha accettata nell'app.
        "with-consent" => {
            sync::receive_with_consent(&conn)?;
            println!("Salute e dati del corpo: qui solo col consenso dato nell'app");
            Ok(())
        }
        // Il ritorno al filtro: ciò che c'è di Salute qui si cancella, sui dispositivi resta.
        "stop-health" => {
            sync::stop_receiving_health(&conn)?;
            println!("Salute e dati del corpo: cancellati da qui, e non si conservano più");
            Ok(())
        }
        "leave" => {
            dispatch(&conn, "sync.unlink", &json!({}))?;
            if Path::new(path).exists() {
                std::fs::remove_file(path).map_err(|e| bad(format!("Non riesco a togliere {path}: {e}")))?;
            }
            println!("Scollegato. I dati già ricevuti restano in questo archivio.");
            Ok(())
        }
        _ => Err(bad("Uso: wellcraft-mcp sync join|status|leave|without-health|with-consent|stop-health --db FILE")),
    }
}

fn join(conn: Connection, path: &str, with_data: bool) -> CoreResult<()> {
    joinable(&conn, path, with_data)?;
    eprintln!("Incolla il codice di abbinamento e premi Invio (contiene la chiave: non metterlo in un comando):");
    let mut code = String::new();
    std::io::stdin().lock().read_line(&mut code).map_err(|e| bad(e.to_string()))?;
    let p = attach(&conn, path, with_data, &code)?;
    println!("Collegato alla casella {} come «{}».", p["relay"].as_str().unwrap_or(""), p["slot"].as_str().unwrap_or(""));
    let device = Device::open(path)?.ok_or_else(|| bad("credenziali sparite"))?;
    match device.exchange(&Mutex::new(conn)) {
        Ok(()) => println!("Primo scambio riuscito. I dati arrivano quando gli altri dispositivi aprono WellCraft."),
        Err(e) => println!("Primo scambio non riuscito: {}. Il server riproverà da solo.", e.message),
    }
    Ok(())
}

fn joinable(conn: &Connection, path: &str, with_data: bool) -> CoreResult<()> {
    // Un archivio di prova collegato per errore porterebbe i suoi dati inventati sui dispositivi veri.
    let total = dispatch(conn, "sync.summary", &json!({}))?["total"].as_i64().unwrap_or(0);
    if total > 0 && !with_data {
        return Err(bad(format!("L'archivio contiene già {total} voci, che finirebbero sugli altri dispositivi. Collegane uno vuoto (wellcraft-mcp new --db …) oppure aggiungi --with-data.")));
    }
    if Path::new(path).exists() {
        return Err(bad(format!("C'è già un collegamento ({path}). Per rifarlo: wellcraft-mcp sync leave --db …")));
    }
    Ok(())
}

/// Collega l'archivio con un codice di abbinamento: da riga di comando (`join`) o dalla pagina `/collega`.
pub fn attach(conn: &Connection, path: &str, with_data: bool, code: &str) -> CoreResult<Value> {
    joinable(conn, path, with_data)?;
    let p = dispatch(conn, "sync.pairing.parse", &json!({ "code": code.trim() }))?;
    if !p["slot"].is_string() || !p["token"].is_string() {
        return Err(CoreError::new("invalid_code", "Questo codice non è per un dispositivo nuovo: chiedine uno nuovo a Desk."));
    }
    let me = dispatch(conn, "sync.relay.me", &json!({ "relay": p["relay"], "token": p["token"] })).map_err(|e| match e.code.as_str() {
        "relay_unauthorized" => CoreError::new("relay_unauthorized", "Il codice è scaduto o è già stato usato: creane uno nuovo nell'app. / The code has expired or has already been used: create a new one in the app."),
        _ => e,
    })?;
    if me["label"] != p["slot"] {
        return Err(CoreError::new("wrong_slot", "Il token non è di questo dispositivo: chiedi un codice nuovo a Desk."));
    }
    write_creds(path, &p["key"], &p["token"])?;
    if let Err(e) = dispatch(conn, "sync.link", &json!({ "key": p["key"], "group": p["group"], "relay": p["relay"], "slot": p["slot"] })) {
        let _ = std::fs::remove_file(path);
        return Err(e);
    }
    Ok(p)
}

/// Avvia il ciclo di fondo del server.
pub fn spawn(ctx: &Arc<crate::http::Ctx>) {
    if ctx.device.is_none() {
        return;
    }
    let ctx = ctx.clone();
    std::thread::spawn(move || {
        if let Some(d) = &ctx.device {
            d.follow(&ctx.db);
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Ventiquattro ore, e nessuna ora sbagliata le allunga.
    #[test]
    fn a_wrong_clock_never_keeps_the_ai_open() {
        const H: i64 = 3_600_000;
        let t = 1_800_000_000_000;
        let shut = |contact: i64, latest: i64, now: i64, running: Option<u64>| silent_too_long(Some((contact, latest)), now, running.map(|h| Duration::from_secs(h * 3600)));
        assert!(!shut(t, t, t + 23 * H, None) && shut(t, t, t + 25 * H, None));
        // Ora riportata indietro: a processo acceso, dopo un riavvio, o appena sotto quella già vista.
        assert!(shut(t, t, t + H, Some(25)) && shut(t, t + 20 * H, t + H, None) && shut(t, t, t - H, None));
        assert!(shut(t, t + 24 * H + 1000, t + 24 * H - 1000, None));
        // Una correzione di pochi secondi non ferma nulla; chi non ha mai scambiato resta fermo.
        assert!(!shut(t, t + H, t + H - 5000, Some(1)) && silent_too_long(None, t, None));
    }

    #[test]
    fn retries_slow_down_and_never_stop() {
        let secs: Vec<u64> = (1..=7).map(|n| retry_after(n).as_secs()).collect();
        assert_eq!(secs, [5, 10, 20, 40, 80, 120, 120]);
        assert_eq!(retry_after(u32::MAX), SLOWEST);
    }

    #[cfg(unix)]
    #[test]
    fn credentials_are_private_and_never_overwritten() {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("sync.json").to_string_lossy().to_string();
        write_creds(&path, &json!("k"), &json!("t")).unwrap();
        assert_eq!(std::fs::metadata(&path).unwrap().permissions().mode() & 0o777, 0o600);
        assert!(write_creds(&path, &json!("altra"), &json!("t")).is_err());
        assert_eq!(read_creds(&path).unwrap().key, "k");
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o644)).unwrap();
        let e = read_creds(&path).err().unwrap();
        assert!(e.message.contains("chmod 600"), "{}", e.message);
    }

    #[test]
    fn erasing_takes_the_work_files_too_and_nothing_else() {
        let dir = tempfile::tempdir().unwrap();
        let at = |n: &str| dir.path().join(n).to_string_lossy().to_string();
        for n in ["a.sqlite", "a.sqlite-wal", "a.sqlite-shm", "oauth.sqlite", "altro"] {
            std::fs::write(at(n), "inventato").unwrap();
        }
        erase(&[at("a.sqlite"), at("oauth.sqlite"), at("mai-esistito")]);
        let left: Vec<_> = std::fs::read_dir(dir.path()).unwrap().map(|e| e.unwrap().file_name()).collect();
        assert_eq!(left, ["altro"]);
    }
}

#[cfg(test)]
mod note_tests {
    use super::*;

    #[test]
    fn the_sync_note_says_when_nobody_will_receive_the_change() {
        let fresh = chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string();
        assert!(note(true, &Ok(()), Some(&fresh)).unwrap().starts_with("Sincronizzazione: modifica spedita. Compare"));
        assert!(note(true, &Ok(()), Some("2026-01-01T08:00:00")).unwrap().contains("nessun iPhone o Desk si fa sentire dal 2026-01-01 alle 08:00:00"));
        assert!(note(true, &Ok(()), None).unwrap().contains("non la riceverà nessuno"));
        assert!(note(false, &Ok(()), None).is_none());
    }
}
