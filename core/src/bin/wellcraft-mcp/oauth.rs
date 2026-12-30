//! OAuth 2.1 per un solo utente: il server MCP è insieme risorsa protetta e server di autorizzazione.
//!
//! Standard seguiti (verificati sulle pagine ufficiali il 10-12-2026):
//! metadati della risorsa (RFC 9728), del server (RFC 8414), registrazione dinamica del client (RFC 7591),
//! codice con PKCE S256 (RFC 7636), parametro `resource` (RFC 8707), `iss` nella risposta (RFC 9207),
//! rotazione dei token di rinnovo (OAuth 2.1 §4.3.1).
//!
//! Segreti: codici, token, richieste in sospeso si salvano solo come impronta SHA-256; i confronti sono a tempo
//! costante; la frase d'accesso arriva dall'ambiente e si tiene in memoria solo come impronta. Lo stato sta in un
//! file SQLite a parte (non nell'archivio dell'app, che la sincronizzazione porterebbe in giro).

use crate::crypto::{self, ct_eq, sha256, sha256_hex};
use crate::http::{host_name, lock, Bucket, Request, Response, LOOPBACK_HOSTS};
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value};
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::Mutex;

pub const SCOPE: &str = "mcp";
const MAX_CLIENTS: i64 = 50;
const MAX_PENDING: i64 = 50;
/// Tentativi di frase sbagliati prima del blocco, e finestra / durata del blocco (secondi). Il limite è globale.
const MAX_FAILS: usize = 5;
const LOCK_SECS: i64 = 15 * 60;
/// Un rinnovo ripetuto entro questi secondi è una corsa fra due richieste legittime, non un furto.
const REFRESH_GRACE: i64 = 30;

pub struct Settings {
    /// Indirizzo pubblico senza barra finale: è anche l'`issuer`.
    pub base: String,
    pub passphrase_hash: [u8; 32],
    pub access_ttl: i64,
    pub refresh_ttl: i64,
    pub code_ttl: i64,
    pub pending_ttl: i64,
    /// Indirizzi di ritorno in più rispetto a quelli di Claude, ChatGPT e loopback (uguaglianza esatta).
    pub extra_redirects: Vec<String>,
    /// Moltiplica i limiti di frequenza degli endpoint OAuth (1 in esercizio; le prove ne hanno bisogno di più).
    pub limit_factor: u32,
    /// Registrazione dinamica dei client: chiusa di partenza, si apre con `--allow-register`.
    pub allow_register: bool,
    /// Accetta anche programmi di IA su questo computer (indirizzo di ritorno locale): di quelli non si sa chi siano.
    pub allow_loopback: bool,
}

/// Un'IA non usata per 90 giorni si scollega; quelle di `--owner` mai (qui: dieci anni).
pub const GUEST_TTL: i64 = 90 * 24 * 3600;
pub const OWNER_TTL: i64 = 3650 * 24 * 3600;

/// Il fornitore dell'IA, dagli indirizzi di ritorno registrati: li ammette il server, il nome invece se lo dà il client.
fn provider(redirects: &str) -> &'static str {
    let list: Vec<String> = serde_json::from_str(redirects).unwrap_or_default();
    let all = |p: &str| !list.is_empty() && list.iter().all(|u| u.starts_with(p));
    if all("https://claude.ai/") {
        "claude"
    } else if all("https://chatgpt.com/") {
        "chatgpt"
    } else {
        ""
    }
}

impl Settings {
    pub fn new(base: &str, passphrase: &str) -> Settings {
        Settings {
            base: base.trim_end_matches('/').to_string(),
            passphrase_hash: sha256(passphrase.as_bytes()),
            access_ttl: 3600,
            refresh_ttl: 30 * 24 * 3600,
            code_ttl: 60,
            pending_ttl: 600,
            extra_redirects: Vec::new(),
            limit_factor: 1,
            allow_register: false,
            allow_loopback: true,
        }
    }
    pub fn resource(&self) -> String {
        format!("{}/mcp", self.base)
    }
}

pub struct OAuth {
    pub s: Settings,
    store: Mutex<Connection>,
    fails: Mutex<Vec<i64>>,
    /// Secondi aggiunti all'orologio: serve alle prove per far scadere i token.
    pub skew: AtomicI64,
    register_bucket: Bucket,
    authorize_bucket: Bucket,
    token_bucket: Bucket,
}

pub enum AuthFail {
    Missing,
    Invalid,
}

fn unix() -> i64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_secs() as i64)
}

pub fn open_store(path: &str) -> Result<Connection, String> {
    let existed = std::path::Path::new(path).exists();
    let conn = Connection::open(path).map_err(|e| format!("Archivio OAuth non apribile ({path}): {e}"))?;
    #[cfg(unix)]
    if !existed {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600));
    }
    let _ = existed;
    conn.busy_timeout(std::time::Duration::from_secs(5)).map_err(|e| e.to_string())?;
    conn.execute_batch(
        "CREATE TABLE IF NOT EXISTS clients(id TEXT PRIMARY KEY, name TEXT NOT NULL, redirect_uris TEXT NOT NULL, created_at INTEGER NOT NULL);
         CREATE TABLE IF NOT EXISTS pending(hash TEXT PRIMARY KEY, client_id TEXT NOT NULL, redirect_uri TEXT NOT NULL, state TEXT NOT NULL,
            challenge TEXT NOT NULL, resource TEXT NOT NULL, expires_at INTEGER NOT NULL);
         CREATE TABLE IF NOT EXISTS grants(id TEXT PRIMARY KEY, client_id TEXT NOT NULL, created_at INTEGER NOT NULL, last_used INTEGER, revoked_at INTEGER);
         CREATE TABLE IF NOT EXISTS codes(hash TEXT PRIMARY KEY, grant_id TEXT NOT NULL, client_id TEXT NOT NULL, redirect_uri TEXT NOT NULL,
            challenge TEXT NOT NULL, resource TEXT NOT NULL, expires_at INTEGER NOT NULL, used_at INTEGER);
         CREATE TABLE IF NOT EXISTS tokens(hash TEXT PRIMARY KEY, kind TEXT NOT NULL, grant_id TEXT NOT NULL, resource TEXT NOT NULL,
            expires_at INTEGER NOT NULL, used_at INTEGER);
         CREATE INDEX IF NOT EXISTS tokens_grant ON tokens(grant_id);",
    )
    .map_err(|e| e.to_string())?;
    Ok(conn)
}

// ---------- Indirizzi di ritorno ----------

fn clean_uri_syntax(uri: &str) -> bool {
    uri.len() <= 512 && uri.bytes().all(|b| (0x21..=0x7e).contains(&b) && !b"\"<>\\^`{|}#".contains(&b))
}

/// (https o http, nome host) di un indirizzo di ritorno ben formato, senza credenziali né frammento.
fn parse_redirect(uri: &str) -> Option<(bool, String)> {
    if !clean_uri_syntax(uri) {
        return None;
    }
    let (secure, rest) = match (uri.strip_prefix("https://"), uri.strip_prefix("http://")) {
        (Some(r), _) => (true, r),
        (_, Some(r)) => (false, r),
        _ => return None,
    };
    let authority = rest.split(['/', '?']).next()?;
    Some((secure, host_name(authority)?))
}

/// Un client può registrare solo indirizzi di Claude, di ChatGPT, di loopback o scelti da chi gestisce il server.
pub fn redirect_registrable(uri: &str, extras: &[String]) -> bool {
    let Some((secure, host)) = parse_redirect(uri) else { return false };
    if extras.iter().any(|e| e == uri) {
        return true;
    }
    if !secure {
        return LOOPBACK_HOSTS.contains(&host.as_str());
    }
    uri == "https://claude.ai/api/mcp/auth_callback"
        || uri == "https://chatgpt.com/connector_platform_oauth_redirect"
        || uri
            .strip_prefix("https://chatgpt.com/connector/oauth/")
            .is_some_and(|id| !id.is_empty() && id.len() <= 128 && id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_'))
}

/// Indirizzo pubblico del server: https (http solo su loopback), senza percorso. Restituisce (base, nome host).
pub fn parse_public_url(url: &str) -> Result<(String, String), String> {
    let bad = || format!("--public-url non valido: {url} (serve per esempio https://mio-server.nome-rete.ts.net)");
    let trimmed = url.trim_end_matches('/');
    let (secure, host) = parse_redirect(trimmed).ok_or_else(bad)?;
    let authority = trimmed.split("://").nth(1).ok_or_else(bad)?;
    if authority.contains(['/', '?']) {
        return Err(bad());
    }
    if !secure && !LOOPBACK_HOSTS.contains(&host.as_str()) {
        return Err("--public-url deve essere https (http solo su loopback).".into());
    }
    Ok((trimmed.to_string(), host))
}

fn escape(s: &str) -> String {
    s.chars()
        .map(|c| match c {
            '&' => "&amp;".to_string(),
            '<' => "&lt;".to_string(),
            '>' => "&gt;".to_string(),
            '"' => "&quot;".to_string(),
            '\'' => "&#39;".to_string(),
            c => c.to_string(),
        })
        .collect()
}

fn clean_name(raw: &str) -> String {
    let name: String = raw.chars().filter(|c| !c.is_control()).collect::<String>().split_whitespace().collect::<Vec<_>>().join(" ");
    let name: String = name.chars().take(80).collect();
    if name.is_empty() { "Client MCP".into() } else { name }
}

fn field<'a>(form: &'a [(String, String)], key: &str) -> &'a str {
    form.iter().find(|(n, _)| n == key).map_or("", |(_, v)| v.as_str())
}

fn oerr(status: u16, error: &str, description: &str) -> Response {
    Response::json(status, &json!({ "error": error, "error_description": description })).header("Pragma", "no-cache")
}

fn server_error(e: impl std::fmt::Display) -> Response {
    // Il messaggio di SQLite non contiene valori; resta comunque fuori dalla risposta.
    eprintln!("wellcraft-mcp: errore OAuth: {e}");
    oerr(500, "server_error", "Errore interno")
}

impl OAuth {
    pub fn new(s: Settings, store: Connection) -> OAuth {
        if !s.allow_register {
            // Registrazione chiusa: un client registrato ma mai approvato non serve più (e potrebbe essere di un estraneo).
            let _ = store.execute("DELETE FROM pending WHERE client_id NOT IN (SELECT client_id FROM grants)", []);
            let _ = store.execute("DELETE FROM clients WHERE id NOT IN (SELECT client_id FROM grants)", []);
        }
        let f = s.limit_factor.max(1);
        OAuth {
            register_bucket: Bucket::per_minute(10 * f, 5 * f),
            authorize_bucket: Bucket::per_minute(30 * f, 10 * f),
            token_bucket: Bucket::per_minute(60 * f, 20 * f),
            s,
            store: Mutex::new(store),
            fails: Mutex::new(Vec::new()),
            skew: AtomicI64::new(0),
        }
    }

    pub fn now(&self) -> i64 {
        unix() + self.skew.load(Ordering::SeqCst)
    }

    /// Per le prove: accesso diretto allo stato.
    #[cfg(test)]
    pub fn store(&self) -> std::sync::MutexGuard<'_, Connection> {
        lock(&self.store)
    }

    // ---------- Instradamento ----------

    pub fn route(&self, req: &Request) -> Option<Response> {
        let method = req.method.as_str();
        let allow = |m: &[&str], r: Response| if m.contains(&method) { r } else { Response::text(405, "Metodo non ammesso").header("Allow", m.join(", ")) };
        Some(match req.path.as_str() {
            "/.well-known/oauth-protected-resource" | "/.well-known/oauth-protected-resource/mcp" => allow(&["GET", "HEAD"], self.resource_metadata()),
            "/.well-known/oauth-authorization-server" | "/.well-known/openid-configuration" => allow(&["GET", "HEAD"], self.server_metadata()),
            "/register" => allow(&["POST"], if method == "POST" { self.register(req) } else { Response::new(405) }),
            "/authorize" => match method {
                "GET" | "HEAD" => self.authorize_get(req),
                "POST" => self.authorize_post(req),
                _ => allow(&[], Response::new(405)),
            },
            "/token" => allow(&["POST"], if method == "POST" { self.token(req) } else { Response::new(405) }),
            _ => return None,
        })
    }

    fn resource_metadata(&self) -> Response {
        Response::json(200, &json!({
            "resource": self.s.resource(),
            "authorization_servers": [self.s.base],
            "scopes_supported": [SCOPE],
            "bearer_methods_supported": ["header"],
        }))
    }

    fn server_metadata(&self) -> Response {
        let b = &self.s.base;
        Response::json(200, &json!({
            "issuer": b,
            "authorization_endpoint": format!("{b}/authorize"),
            "token_endpoint": format!("{b}/token"),
            "registration_endpoint": format!("{b}/register"),
            "scopes_supported": [SCOPE],
            "response_types_supported": ["code"],
            "response_modes_supported": ["query"],
            "grant_types_supported": ["authorization_code", "refresh_token"],
            "code_challenge_methods_supported": ["S256"],
            "token_endpoint_auth_methods_supported": ["none"],
            "authorization_response_iss_parameter_supported": true,
        }))
    }

    pub fn unauthorized(&self, fail: &AuthFail) -> Response {
        let mut challenge = format!("Bearer resource_metadata=\"{}/.well-known/oauth-protected-resource/mcp\", scope=\"{SCOPE}\"", self.s.base);
        if matches!(fail, AuthFail::Invalid) {
            challenge.push_str(", error=\"invalid_token\"");
        }
        Response::json(401, &json!({ "jsonrpc": "2.0", "id": null, "error": { "code": -32001, "message": "Autorizzazione necessaria" } }))
            .header("WWW-Authenticate", challenge)
    }

    // ---------- Registrazione dinamica del client ----------

    fn register(&self, req: &Request) -> Response {
        if !self.s.allow_register {
            return oerr(403, "access_denied", "Registrazione chiusa. Chi gestisce il server la apre all'avvio con --allow-register, solo per il tempo di collegare un client.");
        }
        if !self.register_bucket.allow() {
            return oerr(429, "temporarily_unavailable", "Troppe registrazioni").header("Retry-After", "30");
        }
        let Ok(body) = serde_json::from_slice::<Value>(&req.body) else {
            return oerr(400, "invalid_client_metadata", "Serve un oggetto JSON");
        };
        let Some(uris) = body["redirect_uris"].as_array().filter(|a| !a.is_empty() && a.len() <= 5) else {
            return oerr(400, "invalid_redirect_uri", "redirect_uris: da 1 a 5 indirizzi");
        };
        let mut list = Vec::new();
        for u in uris {
            match u.as_str().filter(|u| redirect_registrable(u, &self.s.extra_redirects) && (self.s.allow_loopback || u.starts_with("https://"))) {
                Some(u) => list.push(u.to_string()),
                None => {
                    // Non è un segreto: serve a chi gestisce il server per decidere se ammetterlo con --redirect-allow.
                    let shown: String = u.as_str().unwrap_or("").split(['?', '#']).next().unwrap_or("").chars().filter(|c| c.is_ascii_graphic()).take(200).collect();
                    eprintln!("wellcraft-mcp: indirizzo di ritorno rifiutato: {shown}");
                    return oerr(400, "invalid_redirect_uri", "Indirizzo di ritorno non ammesso da questo server");
                }
            }
        }
        let name = clean_name(body["client_name"].as_str().unwrap_or(""));
        let now = self.now();
        let conn = lock(&self.store);
        if let Err(e) = prune(&conn, now) {
            return server_error(e);
        }
        let mut count: i64 = conn.query_row("SELECT COUNT(*) FROM clients", [], |r| r.get(0)).unwrap_or(0);
        if count >= MAX_CLIENTS {
            // Pieno: si sfrattano i più vecchi mai approvati e senza richieste in sospeso.
            let _ = conn.execute(
                "DELETE FROM clients WHERE id IN (SELECT id FROM clients WHERE id NOT IN (SELECT client_id FROM grants) AND id NOT IN (SELECT client_id FROM pending) ORDER BY created_at LIMIT 10)",
                [],
            );
            count = conn.query_row("SELECT COUNT(*) FROM clients", [], |r| r.get(0)).unwrap_or(0);
        }
        if count >= MAX_CLIENTS {
            return oerr(429, "temporarily_unavailable", "Troppi client registrati").header("Retry-After", "3600");
        }
        let id = crypto::short_id("wc_");
        if let Err(e) = conn.execute("INSERT INTO clients(id, name, redirect_uris, created_at) VALUES (?1, ?2, ?3, ?4)", params![id, name, json!(list).to_string(), now]) {
            return server_error(e);
        }
        Response::json(201, &json!({
            "client_id": id,
            "client_id_issued_at": now,
            "client_name": name,
            "redirect_uris": list,
            "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"],
            "token_endpoint_auth_method": "none",
        }))
    }

    // ---------- Autorizzazione ----------

    fn redirect(&self, uri: &str, pairs: &[(&str, &str)]) -> Response {
        let mut q: Vec<String> = pairs.iter().filter(|(_, v)| !v.is_empty()).map(|(k, v)| format!("{k}={}", crypto::url_encode(v))).collect();
        q.push(format!("iss={}", crypto::url_encode(&self.s.base)));
        let sep = if uri.contains('?') { '&' } else { '?' };
        Response::new(302).header("Location", format!("{uri}{sep}{}", q.join("&")))
    }

    fn page(&self, status: u16, title: &str, body: &str) -> Response {
        let html = format!(
            "<!doctype html><html lang=\"it\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"><title>{t}</title>\
             <style>body{{font:16px/1.5 -apple-system,system-ui,sans-serif;max-width:30rem;margin:2rem auto;padding:0 1rem;color:#1d1d1f}}\
             input{{width:100%;box-sizing:border-box;padding:.6rem;font-size:1rem;margin:.4rem 0 1rem}}\
             button{{padding:.6rem 1.2rem;font-size:1rem;margin-right:.6rem}}.e{{color:#b00020}}.m{{color:#555;font-size:.9rem}}</style></head><body><h1>{t}</h1>{body}</body></html>",
            t = escape(title)
        );
        Response::html(status, html)
            .header("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'")
            .header("X-Frame-Options", "DENY")
            // Con `no-referrer` il browser manda `Origin: null` sul modulo e il consenso verrebbe rifiutato (403). `null` resta non ammesso.
            .header("Referrer-Policy", "same-origin")
    }

    fn error_page(&self, status: u16, message: &str) -> Response {
        self.page(status, "WellCraft", &format!("<p class=\"e\">{}</p>", escape(message)))
    }

    fn consent_page(&self, request_id: &str, client_name: &str, redirect: &str, error: Option<&str>) -> Response {
        let host = parse_redirect(redirect).map(|(_, h)| h).unwrap_or_default();
        let err = error.map(|e| format!("<p class=\"e\">{}</p>", escape(e))).unwrap_or_default();
        let body = format!(
            "<p><strong>{name}</strong> chiede di collegarsi ai dati di WellCraft che hai consentito in «La tua IA».</p>\
             <p class=\"m\">Dopo la conferma tornerai a: {host}. Le scritture dipendono da come è stato avviato il server e dai permessi in «La tua IA».</p>\
             <p class=\"m\"><strong>Scrivi la frase solo se hai avviato tu questo collegamento</strong> (hai appena aggiunto il connettore in Claude o in ChatGPT). Il nome qui sopra lo ha dichiarato il programma che si collega: non è verificato. Se non hai fatto nulla, premi Rifiuta e chiudi la pagina.</p>{err}\
             <form method=\"post\" action=\"/authorize\"><input type=\"hidden\" name=\"request_id\" value=\"{rid}\">\
             <label>Frase d'accesso<input type=\"password\" name=\"passphrase\" autocomplete=\"off\" autofocus></label>\
             <button type=\"submit\" name=\"action\" value=\"approve\">Consenti</button><button type=\"submit\" name=\"action\" value=\"deny\">Rifiuta</button></form>",
            name = escape(client_name),
            host = escape(&host),
            rid = escape(request_id),
        );
        self.page(if error.is_some() { 403 } else { 200 }, "Consenti l'accesso", &body)
    }

    /// Riconosce la risorsa: l'indirizzo del server, con o senza `/mcp` e barra finale.
    fn resource_ok(&self, given: &str) -> bool {
        let r = self.s.resource();
        given == r || given == self.s.base || given == format!("{r}/") || given == format!("{}/", self.s.base)
    }

    /// Risposta di errore che conta contro il limite dei tentativi: le richieste riuscite non lo consumano,
    /// così chi non ha un client o una richiesta valida non può chiudere la pagina a chi ce l'ha.
    fn refuse(&self, status: u16, message: &str) -> Response {
        if !self.authorize_bucket.allow() {
            return self.error_page(429, "Troppe richieste. Riprova fra poco.").header("Retry-After", "30");
        }
        self.error_page(status, message)
    }

    fn authorize_get(&self, req: &Request) -> Response {
        let Some(q) = crypto::parse_form(&req.query) else {
            return self.refuse(400, "Richiesta non valida.");
        };
        let get = |k: &str| field(&q, k);
        let now = self.now();
        let conn = lock(&self.store);
        // Client e indirizzo di ritorno si controllano per primi e MAI con un reindirizzamento: sono la prova di a chi si risponde.
        let client: Option<(String, String)> = conn
            .query_row("SELECT name, redirect_uris FROM clients WHERE id = ?1", [get("client_id")], |r| Ok((r.get(0)?, r.get(1)?)))
            .optional()
            .unwrap_or(None);
        let Some((name, uris)) = client else {
            return self.refuse(400, "Client sconosciuto. Registralo di nuovo dal programma che stai collegando.");
        };
        let uris: Vec<String> = serde_json::from_str(&uris).unwrap_or_default();
        let redirect = get("redirect_uri");
        if redirect.is_empty() || !uris.iter().any(|u| ct_eq(u.as_bytes(), redirect.as_bytes())) {
            return self.refuse(400, "Indirizzo di ritorno non registrato per questo client.");
        }
        let state = get("state");
        let fail = |error: &str, desc: &str| self.redirect(redirect, &[("error", error), ("error_description", desc), ("state", state)]);
        if state.len() > 512 || state.chars().any(char::is_control) {
            return fail("invalid_request", "state non valido");
        }
        if get("response_type") != "code" {
            return fail("unsupported_response_type", "Serve response_type=code");
        }
        if get("code_challenge_method") != "S256" || !crypto::valid_challenge(get("code_challenge")) {
            return fail("invalid_request", "Serve PKCE con code_challenge_method=S256");
        }
        let resource = get("resource");
        if !resource.is_empty() && !self.resource_ok(resource) {
            return fail("invalid_target", "resource non è questo server");
        }
        if let Err(e) = prune(&conn, now) {
            return server_error(e);
        }
        let pending: i64 = conn.query_row("SELECT COUNT(*) FROM pending", [], |r| r.get(0)).unwrap_or(0);
        if pending >= MAX_PENDING {
            return self.error_page(429, "Troppe richieste in sospeso. Riprova fra qualche minuto.");
        }
        let rid = crypto::secret("wcp_");
        let stored = conn.execute(
            "INSERT INTO pending(hash, client_id, redirect_uri, state, challenge, resource, expires_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![sha256_hex(&rid), get("client_id"), redirect, state, get("code_challenge"), self.s.resource(), now + self.s.pending_ttl],
        );
        if let Err(e) = stored {
            return server_error(e);
        }
        self.consent_page(&rid, &name, redirect, None)
    }

    /// Chi chiama tiene il lucchetto fino a dopo il conteggio: tentativi in parallelo non superano il limite.
    fn locked(f: &mut Vec<i64>, now: i64) -> bool {
        f.retain(|t| now - *t < LOCK_SECS);
        f.len() >= MAX_FAILS
    }

    pub fn pair_form(&self, status: u16, error: Option<&str>) -> Response {
        let err = error.map(|e| format!("<p class=\"e\">{}</p>", escape(e))).unwrap_or_default();
        self.page(status, "Collega la tua IA", &format!(
            "<p>Nell'app: Impostazioni › Sincronizzazione › Codice per la tua IA. Copialo e incollalo qui.</p>\
             <p class=\"m\">Da quel momento il server può leggere i dati che sincronizzi: gli serve per mostrarli alla tua IA.</p>{err}\
             <form method=\"post\" action=\"/collega\"><label>Frase d'accesso<input type=\"password\" name=\"passphrase\" autocomplete=\"off\"></label>\
             <label>Codice<input name=\"code\" autocomplete=\"off\" autocapitalize=\"off\" spellcheck=\"false\"></label><button type=\"submit\">Collega</button></form>"
        ))
    }

    pub fn pair_done(&self) -> Response {
        self.page(200, "Collegato", "<p>Fatto. Apri WellCraft e lascialo aperto un minuto: i dati arrivano al server.</p>")
    }

    /// Il codice mandato dal modulo di `/collega`, se la frase d'accesso è giusta (stesso blocco di `/authorize`).
    pub fn pair_code(&self, req: &Request) -> Result<String, Response> {
        if !req.header("content-type").is_some_and(|c| c.to_ascii_lowercase().starts_with("application/x-www-form-urlencoded")) {
            return Err(self.refuse(415, "Modulo non valido."));
        }
        let Some(form) = std::str::from_utf8(&req.body).ok().and_then(crypto::parse_form) else {
            return Err(self.refuse(400, "Richiesta non valida."));
        };
        let now = self.now();
        let mut fails = lock(&self.fails);
        if Self::locked(&mut fails, now) {
            return Err(self.error_page(429, "Troppi tentativi. Riprova fra qualche minuto.").header("Retry-After", "900"));
        }
        if !ct_eq(&sha256(field(&form, "passphrase").as_bytes()), &self.s.passphrase_hash) {
            fails.push(now);
            eprintln!("wellcraft-mcp: frase d'accesso errata");
            return Err(self.pair_form(403, Some("Frase d'accesso non corretta.")));
        }
        fails.clear();
        drop(fails);
        Ok(field(&form, "code").to_string())
    }

    fn authorize_post(&self, req: &Request) -> Response {
        if !req.header("content-type").is_some_and(|c| c.to_ascii_lowercase().starts_with("application/x-www-form-urlencoded")) {
            return self.refuse(415, "Modulo non valido.");
        }
        let Some(form) = std::str::from_utf8(&req.body).ok().and_then(crypto::parse_form) else {
            return self.refuse(400, "Richiesta non valida.");
        };
        let get = |k: &str| field(&form, k);
        let now = self.now();
        let conn = lock(&self.store);
        let row: Option<(String, String, String, String, String, i64, String)> = conn
            .query_row(
                "SELECT p.client_id, p.redirect_uri, p.state, p.challenge, p.resource, p.expires_at, c.name FROM pending p JOIN clients c ON c.id = p.client_id WHERE p.hash = ?1",
                [sha256_hex(get("request_id"))],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?, r.get(6)?)),
            )
            .optional()
            .unwrap_or(None);
        let Some((client_id, redirect, state, challenge, resource, expires, name)) = row else {
            return self.refuse(400, "Richiesta scaduta o già usata. Ricomincia dal programma che stai collegando.");
        };
        if expires <= now {
            let _ = conn.execute("DELETE FROM pending WHERE hash = ?1", [sha256_hex(get("request_id"))]);
            return self.error_page(400, "Richiesta scaduta. Ricomincia dal programma che stai collegando.");
        }
        let rid_hash = sha256_hex(get("request_id"));
        if get("action") == "deny" {
            let _ = conn.execute("DELETE FROM pending WHERE hash = ?1", [&rid_hash]);
            return self.redirect(&redirect, &[("error", "access_denied"), ("state", &state)]);
        }
        if get("action") != "approve" {
            return self.error_page(400, "Richiesta non valida.");
        }
        // Dopo troppi errori nessuna frase si prova più, nemmeno quella giusta: non c'è un modo di indovinarla a ripetizione.
        let mut fails = lock(&self.fails);
        if Self::locked(&mut fails, now) {
            return self.error_page(429, "Troppi tentativi. Riprova fra qualche minuto.").header("Retry-After", "900");
        }
        let given = sha256(get("passphrase").as_bytes());
        if !ct_eq(&given, &self.s.passphrase_hash) {
            fails.push(now);
            eprintln!("wellcraft-mcp: frase d'accesso errata");
            return self.consent_page(get("request_id"), &name, &redirect, Some("Frase d'accesso non corretta."));
        }
        fails.clear();
        drop(fails);
        let grant = crypto::short_id("g_");
        let code = crypto::secret("wcc_");
        let done = conn.execute("DELETE FROM pending WHERE hash = ?1", [&rid_hash]).and_then(|_| {
            conn.execute("INSERT INTO grants(id, client_id, created_at) VALUES (?1, ?2, ?3)", params![grant, client_id, now])?;
            conn.execute(
                "INSERT INTO codes(hash, grant_id, client_id, redirect_uri, challenge, resource, expires_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
                params![sha256_hex(&code), grant, client_id, redirect, challenge, resource, now + self.s.code_ttl],
            )
        });
        if let Err(e) = done {
            return server_error(e);
        }
        eprintln!("wellcraft-mcp: accesso approvato per «{name}» (grant {grant})");
        self.redirect(&redirect, &[("code", &code), ("state", &state)])
    }

    // ---------- Token ----------

    /// Il limite di frequenza conta solo le richieste respinte: un codice o un rinnovo valido passa sempre,
    /// anche mentre qualcuno prova a indovinarne altri (sono segreti da 256 bit: provare non serve a nulla, ma costa).
    fn token(&self, req: &Request) -> Response {
        let resp = self.token_inner(req);
        if resp.status >= 400 && !self.token_bucket.allow() {
            return oerr(429, "temporarily_unavailable", "Troppe richieste").header("Retry-After", "10");
        }
        resp
    }

    fn token_inner(&self, req: &Request) -> Response {
        if !req.header("content-type").is_some_and(|c| c.to_ascii_lowercase().starts_with("application/x-www-form-urlencoded")) {
            return oerr(400, "invalid_request", "Serve application/x-www-form-urlencoded");
        }
        let Some(form) = std::str::from_utf8(&req.body).ok().and_then(crypto::parse_form) else {
            return oerr(400, "invalid_request", "Modulo non valido");
        };
        let get = |k: &str| field(&form, k);
        let now = self.now();
        let conn = lock(&self.store);
        let known: i64 = conn.query_row("SELECT COUNT(*) FROM clients WHERE id = ?1", [get("client_id")], |r| r.get(0)).unwrap_or(0);
        if known == 0 {
            return oerr(401, "invalid_client", "Client sconosciuto");
        }
        let resource = get("resource");
        if !resource.is_empty() && !self.resource_ok(resource) {
            return oerr(400, "invalid_target", "resource non è questo server");
        }
        match get("grant_type") {
            "authorization_code" => self.redeem_code(&conn, &form, now),
            "refresh_token" => self.refresh(&conn, &form, now),
            _ => oerr(400, "unsupported_grant_type", "Ammessi authorization_code e refresh_token"),
        }
    }

    fn issue(&self, conn: &Connection, grant: &str, now: i64) -> Result<Response, rusqlite::Error> {
        let (access, refresh) = (crypto::secret("wca_"), crypto::secret("wcr_"));
        let resource = self.s.resource();
        conn.execute("INSERT INTO tokens(hash, kind, grant_id, resource, expires_at) VALUES (?1, 'access', ?2, ?3, ?4)", params![sha256_hex(&access), grant, resource, now + self.s.access_ttl])?;
        conn.execute("INSERT INTO tokens(hash, kind, grant_id, resource, expires_at) VALUES (?1, 'refresh', ?2, ?3, ?4)", params![sha256_hex(&refresh), grant, resource, now + self.s.refresh_ttl])?;
        Ok(Response::json(200, &json!({
            "access_token": access,
            "token_type": "Bearer",
            "expires_in": self.s.access_ttl,
            "refresh_token": refresh,
            "scope": SCOPE,
        }))
        .header("Pragma", "no-cache"))
    }

    fn revoke_grant(conn: &Connection, grant: &str, now: i64) {
        let _ = conn.execute("UPDATE grants SET revoked_at = ?2 WHERE id = ?1 AND revoked_at IS NULL", params![grant, now]);
    }

    fn redeem_code(&self, conn: &Connection, form: &[(String, String)], now: i64) -> Response {
        let get = |k: &str| field(form, k);
        type CodeRow = (String, String, String, String, String, i64, Option<i64>);
        let hash = sha256_hex(get("code"));
        let row: Option<CodeRow> = conn
            .query_row("SELECT grant_id, client_id, redirect_uri, challenge, resource, expires_at, used_at FROM codes WHERE hash = ?1", [&hash], |r| {
                Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?, r.get(6)?))
            })
            .optional()
            .unwrap_or(None);
        let Some((grant, client, redirect, challenge, resource, expires, used)) = row else {
            return oerr(400, "invalid_grant", "Codice non valido");
        };
        if used.is_some() {
            // Codice riusato: o è un furto o un errore del client. In ogni caso si chiude tutto ciò che ne è nato.
            Self::revoke_grant(conn, &grant, now);
            eprintln!("wellcraft-mcp: codice già usato, grant {grant} revocato");
            return oerr(400, "invalid_grant", "Codice già usato");
        }
        // Si brucia il codice a ogni tentativo: una verifica fallita non si può ritentare.
        if let Err(e) = conn.execute("UPDATE codes SET used_at = ?2 WHERE hash = ?1", params![hash, now]) {
            return server_error(e);
        }
        let verifier = get("code_verifier");
        // Dopo un fallimento il codice è già bruciato: si chiude anche il grant, che non ha token, così non resta come accesso attivo.
        let bad = |why: &str| {
            Self::revoke_grant(conn, &grant, now);
            oerr(400, "invalid_grant", why)
        };
        if expires <= now {
            return bad("Codice scaduto");
        }
        if !ct_eq(client.as_bytes(), get("client_id").as_bytes()) {
            return bad("Il codice è di un altro client");
        }
        if redirect.is_empty() || !ct_eq(redirect.as_bytes(), get("redirect_uri").as_bytes()) {
            return bad("redirect_uri diverso da quello dell'autorizzazione");
        }
        if !crypto::valid_verifier(verifier) || !ct_eq(crypto::pkce_challenge(verifier).as_bytes(), challenge.as_bytes()) {
            return bad("PKCE non verificato");
        }
        // `resource` della richiesta è facoltativo: conta quello per cui la persona ha detto sì.
        if !ct_eq(resource.as_bytes(), self.s.resource().as_bytes()) {
            return bad("Il codice è di un altro server");
        }
        match self.issue(conn, &grant, now) {
            Ok(r) => r,
            Err(e) => server_error(e),
        }
    }

    fn refresh(&self, conn: &Connection, form: &[(String, String)], now: i64) -> Response {
        let get = |k: &str| field(form, k);
        let hash = sha256_hex(get("refresh_token"));
        let row: Option<(String, i64, Option<i64>, Option<i64>, String, String)> = conn
            .query_row(
                "SELECT t.grant_id, t.expires_at, t.used_at, g.revoked_at, g.client_id, t.resource FROM tokens t JOIN grants g ON g.id = t.grant_id WHERE t.hash = ?1 AND t.kind = 'refresh'",
                [&hash],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?)),
            )
            .optional()
            .unwrap_or(None);
        let Some((grant, expires, used, revoked, client, resource)) = row else {
            return oerr(400, "invalid_grant", "Token di rinnovo non valido");
        };
        // Due archivi nella stessa cartella usano lo stesso file degli accessi: il sì dato per uno non vale per l'altro.
        // Si rifiuta e basta: il token resta buono sul suo server.
        if !ct_eq(resource.as_bytes(), self.s.resource().as_bytes()) {
            return oerr(400, "invalid_grant", "Token di rinnovo non valido");
        }
        if revoked.is_some() || expires <= now || !ct_eq(client.as_bytes(), get("client_id").as_bytes()) {
            return oerr(400, "invalid_grant", "Token di rinnovo non valido");
        }
        if let Some(at) = used {
            // Rotazione: un token di rinnovo vale una volta. Un secondo uso dopo la tolleranza chiude l'intero grant.
            if now - at > REFRESH_GRACE {
                Self::revoke_grant(conn, &grant, now);
                eprintln!("wellcraft-mcp: token di rinnovo riusato, grant {grant} revocato");
            }
            return oerr(400, "invalid_grant", "Token di rinnovo già usato");
        }
        let done = conn.execute("UPDATE tokens SET used_at = ?2 WHERE hash = ?1", params![hash, now]).and_then(|_| self.issue(conn, &grant, now));
        match done {
            Ok(r) => r,
            Err(e) => server_error(e),
        }
    }

    // ---------- Verifica del token d'accesso ----------

    /// Nome del client e fornitore se il token è valido, non scaduto, non revocato e emesso per questo server.
    pub fn verify(&self, header: Option<&str>) -> Result<(String, &'static str), AuthFail> {
        let header = header.ok_or(AuthFail::Missing)?;
        let (scheme, token) = header.split_once(' ').ok_or(AuthFail::Invalid)?;
        let token = token.trim();
        if !scheme.eq_ignore_ascii_case("bearer") || token.is_empty() || token.len() > 256 {
            return Err(AuthFail::Invalid);
        }
        let now = self.now();
        let conn = lock(&self.store);
        let row: Option<(String, i64, String, String, Option<i64>, String)> = conn
            .query_row(
                "SELECT t.resource, t.expires_at, c.name, g.id, g.last_used, c.redirect_uris FROM tokens t JOIN grants g ON g.id = t.grant_id JOIN clients c ON c.id = g.client_id
                 WHERE t.hash = ?1 AND t.kind = 'access' AND g.revoked_at IS NULL",
                [sha256_hex(token)],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?)),
            )
            .optional()
            .unwrap_or(None);
        let (resource, expires, name, grant, last, redirects) = row.ok_or(AuthFail::Invalid)?;
        if expires <= now || !ct_eq(resource.as_bytes(), self.s.resource().as_bytes()) {
            return Err(AuthFail::Invalid);
        }
        if last.is_none_or(|l| now - l >= 60) {
            let _ = conn.execute("UPDATE grants SET last_used = ?2 WHERE id = ?1", params![grant, now]);
        }
        Ok((name, provider(&redirects)))
    }
}

fn prune(conn: &Connection, now: i64) -> Result<(), rusqlite::Error> {
    let old = now - 24 * 3600;
    conn.execute("DELETE FROM pending WHERE expires_at < ?1", [now])?;
    conn.execute("DELETE FROM codes WHERE expires_at < ?1", [old])?;
    conn.execute("DELETE FROM tokens WHERE expires_at < ?1", [old])?;
    // Client registrati e mai approvati da oltre 30 giorni: si tolgono. Un client che aspetta la prima approvazione
    // (per esempio dopo un blocco della frase) non deve sparire entro poche ore.
    conn.execute(
        "DELETE FROM clients WHERE created_at < ?1 AND id NOT IN (SELECT client_id FROM grants) AND id NOT IN (SELECT client_id FROM pending)",
        [now - 30 * 24 * 3600],
    )?;
    Ok(())
}

// ---------- Riga di comando: wellcraft-mcp tokens … ----------

pub fn cli(store_path: &str, args: &[String]) -> Result<(), String> {
    let conn = open_store(store_path)?;
    println!("File degli accessi: {store_path}");
    let now = unix();
    match args.first().map(String::as_str) {
        Some("list") => {
            let mut stmt = conn
                .prepare("SELECT g.id, c.name, g.created_at, g.last_used, g.revoked_at FROM grants g JOIN clients c ON c.id = g.client_id ORDER BY g.created_at")
                .map_err(|e| e.to_string())?;
            let rows = stmt
                .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get::<_, i64>(2)?, r.get::<_, Option<i64>>(3)?, r.get::<_, Option<i64>>(4)?)))
                .map_err(|e| e.to_string())?;
            let fmt = |t: i64| chrono::DateTime::from_timestamp(t, 0).map_or("?".into(), |d| d.with_timezone(&chrono::Local).format("%Y-%m-%d %H:%M").to_string());
            let mut any = false;
            for row in rows {
                let (id, name, created, used, revoked) = row.map_err(|e| e.to_string())?;
                any = true;
                println!(
                    "{id}  {name}  creato {}  ultimo uso {}  {}",
                    fmt(created),
                    used.map_or("mai".into(), fmt),
                    revoked.map_or("attivo".to_string(), |t| format!("revocato {}", fmt(t)))
                );
            }
            if !any {
                println!("Nessun accesso concesso.");
            }
            Ok(())
        }
        Some("revoke") => {
            let id = args.get(1).ok_or("Uso: wellcraft-mcp tokens revoke ID  (gli ID si vedono con «tokens list»)")?;
            let n = conn.execute("UPDATE grants SET revoked_at = ?2 WHERE id = ?1 AND revoked_at IS NULL", params![id, now]).map_err(|e| e.to_string())?;
            if n == 0 {
                return Err(format!("Nessun accesso attivo con ID {id}."));
            }
            println!("Revocato {id}: i suoi token smettono di valere subito.");
            Ok(())
        }
        Some("revoke-all") => {
            let n = conn.execute("UPDATE grants SET revoked_at = ?1 WHERE revoked_at IS NULL", [now]).map_err(|e| e.to_string())?;
            println!("Revocati {n} accessi.");
            Ok(())
        }
        _ => Err("Uso: wellcraft-mcp tokens list|revoke ID|revoke-all [--oauth-store percorso]".into()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::http::tests::{cfg, request};
    use crate::http::{serve, Config, Ctx};
    use std::net::{SocketAddr, TcpListener};
    use std::sync::atomic::Ordering;
    use std::sync::Arc;
    use std::time::Duration;
    use wellcraft_core::{dispatch, store};

    const PASS: &str = "frase-di-prova-lunga";
    const REDIRECT: &str = "https://claude.ai/api/mcp/auth_callback";
    const VERIFIER: &str = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk";

    struct Env {
        addr: SocketAddr,
        ctx: Arc<Ctx>,
    }

    impl Env {
        fn oauth(&self) -> &OAuth {
            self.ctx.oauth.as_ref().unwrap()
        }
    }

    fn start_with(store_path: &str, allow_writes: bool) -> Env {
        let db = store::open(":memory:").unwrap();
        dispatch(&db, "system.load_demo", &json!({})).unwrap();
        crate::give_consents(&db);
        for k in ["mcp.enabled", "mcp.allow.training", "mcp.allow.nutrition", "mcp.allow.health", "mcp.allow.mind", "mcp.allow.training.write", "mcp.allow.training.delete", "mcp.allow.nutrition.write", "mcp.allow.nutrition.delete", "mcp.allow.health.write", "mcp.allow.health.delete", "mcp.allow.mind.write", "mcp.allow.mind.delete"] {
            dispatch(&db, "settings.set", &json!({ "key": k, "value": true })).unwrap();
        }
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let mut settings = Settings::new(&format!("http://{addr}"), PASS);
        settings.limit_factor = 100;
        settings.allow_register = true;
        let oauth = OAuth::new(settings, open_store(store_path).unwrap());
        let mut c = cfg();
        c.allow_writes = allow_writes;
        let ctx = Arc::new(Ctx::new(c, db, Some(oauth)));
        let c2 = ctx.clone();
        std::thread::spawn(move || serve(listener, c2));
        Env { addr, ctx }
    }

    /// Come `start_with`, ma con limiti di frequenza veri (factor 1) e configurazione ritoccabile.
    fn start_strict(tweak: impl FnOnce(&mut Config)) -> Env {
        let db = store::open(":memory:").unwrap();
        dispatch(&db, "system.load_demo", &json!({})).unwrap();
        crate::give_consents(&db);
        for k in ["mcp.enabled", "mcp.allow.training", "mcp.allow.nutrition", "mcp.allow.health", "mcp.allow.mind", "mcp.allow.training.write", "mcp.allow.training.delete", "mcp.allow.nutrition.write", "mcp.allow.nutrition.delete", "mcp.allow.health.write", "mcp.allow.health.delete", "mcp.allow.mind.write", "mcp.allow.mind.delete"] {
            dispatch(&db, "settings.set", &json!({ "key": k, "value": true })).unwrap();
        }
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let mut settings = Settings::new(&format!("http://{addr}"), PASS);
        settings.allow_register = true;
        let oauth = OAuth::new(settings, open_store(":memory:").unwrap());
        let mut c = cfg();
        tweak(&mut c);
        let ctx = Arc::new(Ctx::new(c, db, Some(oauth)));
        let c2 = ctx.clone();
        std::thread::spawn(move || serve(listener, c2));
        Env { addr, ctx }
    }
    fn start_pairing(path: &str) -> Env {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let oauth = OAuth::new(Settings::new(&format!("http://{addr}"), PASS), open_store(":memory:").unwrap());
        let mut ctx = Ctx::new(cfg(), store::open(":memory:").unwrap(), Some(oauth));
        ctx.pair_path = Some(path.into());
        let ctx = Arc::new(ctx);
        let c2 = ctx.clone();
        std::thread::spawn(move || serve(listener, c2));
        Env { addr, ctx }
    }
    fn start() -> Env {
        start_with(":memory:", false)
    }

    fn json_post(addr: SocketAddr, path: &str, body: Value) -> (u16, String, Value) {
        let (s, h, b) = request(addr, "POST", path, &[("Content-Type", "application/json")], &body.to_string());
        (s, h, serde_json::from_str(&b).unwrap_or(Value::Null))
    }
    fn form_post(addr: SocketAddr, path: &str, fields: &[(&str, &str)]) -> (u16, String, Value) {
        let body = fields.iter().map(|(k, v)| format!("{}={}", crypto::url_encode(k), crypto::url_encode(v))).collect::<Vec<_>>().join("&");
        let (s, h, b) = request(addr, "POST", path, &[("Content-Type", "application/x-www-form-urlencoded")], &body);
        (s, h, serde_json::from_str(&b).unwrap_or(Value::String(b)))
    }
    fn register(addr: SocketAddr, redirect: &str) -> (u16, Value) {
        let (s, _, v) = json_post(addr, "/register", json!({ "client_name": "Claude", "redirect_uris": [redirect] }));
        (s, v)
    }
    fn authorize_query(client: &str, redirect: &str, extra: &str) -> String {
        format!(
            "/authorize?response_type=code&client_id={client}&redirect_uri={}&code_challenge={}&code_challenge_method=S256&state=xyz&resource={}{extra}",
            crypto::url_encode(redirect),
            crypto::pkce_challenge(VERIFIER),
            crypto::url_encode("http://placeholder/mcp"),
        )
    }
    fn header<'a>(head: &'a str, name: &str) -> Option<&'a str> {
        head.lines().find_map(|l| l.split_once(':').filter(|(n, _)| n.eq_ignore_ascii_case(name)).map(|(_, v)| v.trim()))
    }
    fn query_of(location: &str, key: &str) -> Option<String> {
        let q = location.split_once('?')?.1;
        crypto::parse_form(q)?.into_iter().find(|(k, _)| k == key).map(|(_, v)| v)
    }
    /// Apre la pagina di consenso e restituisce l'id della richiesta.
    fn consent(env: &Env, client: &str, redirect: &str) -> String {
        let path = authorize_query(client, redirect, "").replace("http%3A%2F%2Fplaceholder%2Fmcp", &crypto::url_encode(&env.oauth().s.resource()));
        let (s, _, page) = request(env.addr, "GET", &path, &[], "");
        assert_eq!(s, 200, "{page}");
        page.split("name=\"request_id\" value=\"").nth(1).unwrap().split('"').next().unwrap().to_string()
    }
    /// Approva e restituisce (stato, Location).
    fn approve(env: &Env, rid: &str, pass: &str) -> (u16, String) {
        let (s, h, _) = form_post(env.addr, "/authorize", &[("request_id", rid), ("passphrase", pass), ("action", "approve")]);
        (s, header(&h, "Location").unwrap_or("").to_string())
    }
    fn get_code(env: &Env, client: &str, redirect: &str) -> String {
        let rid = consent(env, client, redirect);
        let (s, loc) = approve(env, &rid, PASS);
        assert_eq!(s, 302, "{loc}");
        assert!(loc.starts_with(redirect), "{loc}");
        assert_eq!(query_of(&loc, "state").as_deref(), Some("xyz"));
        assert_eq!(query_of(&loc, "iss"), Some(env.oauth().s.base.clone()));
        query_of(&loc, "code").unwrap()
    }
    fn exchange(env: &Env, client: &str, redirect: &str, code: &str, verifier: &str) -> (u16, Value) {
        let (s, _, v) = form_post(env.addr, "/token", &[("grant_type", "authorization_code"), ("code", code), ("client_id", client), ("redirect_uri", redirect), ("code_verifier", verifier)]);
        (s, v)
    }
    fn refresh(env: &Env, client: &str, token: &str) -> (u16, Value) {
        let (s, _, v) = form_post(env.addr, "/token", &[("grant_type", "refresh_token"), ("refresh_token", token), ("client_id", client)]);
        (s, v)
    }
    /// Chiamata MCP con un token: (stato HTTP, risposta).
    fn mcp(env: &Env, token: Option<&str>, body: Value) -> (u16, String, Value) {
        let auth = token.map(|t| format!("Bearer {t}"));
        let mut headers = vec![("Content-Type", "application/json")];
        if let Some(a) = &auth {
            headers.push(("Authorization", a.as_str()));
        }
        let (s, h, b) = request(env.addr, "POST", "/mcp", &headers, &body.to_string());
        (s, h, serde_json::from_str(&b).unwrap_or(Value::Null))
    }
    fn ping() -> Value {
        json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": { "name": "system_ping", "arguments": {} } })
    }
    /// Client registrato e primi token.
    fn tokens(env: &Env) -> (String, String, String) {
        let client = register(env.addr, REDIRECT).1["client_id"].as_str().unwrap().to_string();
        let code = get_code(env, &client, REDIRECT);
        let (s, t) = exchange(env, &client, REDIRECT, &code, VERIFIER);
        assert_eq!(s, 200, "{t}");
        (client, t["access_token"].as_str().unwrap().into(), t["refresh_token"].as_str().unwrap().into())
    }

    #[test]
    fn full_flow_and_discovery() {
        let env = start();
        let base = env.oauth().s.base.clone();
        // Senza token: 401 con la strada per scoprire come autenticarsi.
        let (s, h, _) = mcp(&env, None, ping());
        assert_eq!(s, 401);
        let challenge = header(&h, "WWW-Authenticate").unwrap();
        assert!(challenge.starts_with("Bearer resource_metadata=\""), "{challenge}");
        assert!(challenge.contains(&format!("{base}/.well-known/oauth-protected-resource/mcp")));
        assert!(!challenge.contains("invalid_token"));
        // Metadati della risorsa e del server.
        for path in ["/.well-known/oauth-protected-resource", "/.well-known/oauth-protected-resource/mcp"] {
            let (s, _, b) = request(env.addr, "GET", path, &[], "");
            let v: Value = serde_json::from_str(&b).unwrap();
            assert_eq!((s, v["resource"].as_str(), v["authorization_servers"][0].as_str()), (200, Some(format!("{base}/mcp").as_str()), Some(base.as_str())));
        }
        let (s, _, b) = request(env.addr, "GET", "/.well-known/oauth-authorization-server", &[], "");
        let m: Value = serde_json::from_str(&b).unwrap();
        assert_eq!(s, 200);
        assert_eq!(m["issuer"], json!(base));
        assert_eq!(m["code_challenge_methods_supported"], json!(["S256"]));
        assert_eq!(m["registration_endpoint"], json!(format!("{base}/register")));
        assert_eq!(m["authorization_response_iss_parameter_supported"], json!(true));
        assert_eq!(m["token_endpoint_auth_methods_supported"], json!(["none"]));
        // Registrazione, consenso, scambio del codice, chiamata.
        let (client, access, refresh_token) = tokens(&env);
        let (s, _, v) = mcp(&env, Some(&access), ping());
        assert_eq!((s, v["result"]["isError"].clone()), (200, json!(false)));
        // Il nome del client registrato è quello che firma le scritture.
        // Rinnovo con rotazione: arrivano due token nuovi, il vecchio rinnovo non vale più.
        let (s, t2) = refresh(&env, &client, &refresh_token);
        assert_eq!(s, 200, "{t2}");
        let (access2, refresh2) = (t2["access_token"].as_str().unwrap(), t2["refresh_token"].as_str().unwrap());
        assert_ne!(access2, access);
        assert_ne!(refresh2, refresh_token);
        assert_eq!(mcp(&env, Some(access2), ping()).0, 200);
        assert_eq!(t2["token_type"], "Bearer");
        assert_eq!(t2["expires_in"], 3600);
        assert_eq!(refresh(&env, &client, &refresh_token).0, 400);
    }

    #[test]
    fn wrong_pkce_is_refused_and_burns_the_code() {
        let env = start();
        let client = register(env.addr, REDIRECT).1["client_id"].as_str().unwrap().to_string();
        let code = get_code(&env, &client, REDIRECT);
        let (s, v) = exchange(&env, &client, REDIRECT, &code, "x".repeat(43).as_str());
        assert_eq!((s, v["error"].as_str()), (400, Some("invalid_grant")));
        // Il codice è bruciato: nemmeno il verifier giusto lo salva più.
        assert_eq!(exchange(&env, &client, REDIRECT, &code, VERIFIER).0, 400);
        // Verifier fuori formato.
        let code = get_code(&env, &client, REDIRECT);
        assert_eq!(exchange(&env, &client, REDIRECT, &code, "corto").1["error"], "invalid_grant");
        // Senza verifier.
        let code = get_code(&env, &client, REDIRECT);
        assert_eq!(exchange(&env, &client, REDIRECT, &code, "").1["error"], "invalid_grant");
    }

    #[test]
    fn reused_code_revokes_what_it_produced() {
        let env = start();
        let client = register(env.addr, REDIRECT).1["client_id"].as_str().unwrap().to_string();
        let code = get_code(&env, &client, REDIRECT);
        let (s, t) = exchange(&env, &client, REDIRECT, &code, VERIFIER);
        assert_eq!(s, 200);
        let access = t["access_token"].as_str().unwrap().to_string();
        assert_eq!(mcp(&env, Some(&access), ping()).0, 200);
        let (s, v) = exchange(&env, &client, REDIRECT, &code, VERIFIER);
        assert_eq!((s, v["error"].as_str()), (400, Some("invalid_grant")));
        assert_eq!(mcp(&env, Some(&access), ping()).0, 401, "il token nato dal codice riusato deve cadere");
        assert_eq!(refresh(&env, &client, t["refresh_token"].as_str().unwrap()).0, 400);
    }

    #[test]
    fn code_expires_and_belongs_to_one_client_and_one_redirect() {
        let env = start();
        let client = register(env.addr, REDIRECT).1["client_id"].as_str().unwrap().to_string();
        let other = register(env.addr, "http://localhost:3118/callback").1["client_id"].as_str().unwrap().to_string();
        let code = get_code(&env, &client, REDIRECT);
        // Altro client.
        assert_eq!(exchange(&env, &other, REDIRECT, &code, VERIFIER).1["error"], "invalid_grant");
        // Redirect diverso (anche solo di una barra).
        let code = get_code(&env, &client, REDIRECT);
        assert_eq!(exchange(&env, &client, &format!("{REDIRECT}/"), &code, VERIFIER).1["error"], "invalid_grant");
        // Scaduto.
        let code = get_code(&env, &client, REDIRECT);
        env.oauth().skew.store(61, Ordering::SeqCst);
        let (s, v) = exchange(&env, &client, REDIRECT, &code, VERIFIER);
        assert_eq!((s, v["error"].as_str(), v["error_description"].as_str()), (400, Some("invalid_grant"), Some("Codice scaduto")));
        // Client che non esiste.
        assert_eq!(exchange(&env, "wc_inesistente", REDIRECT, &code, VERIFIER).0, 401);
    }

    #[test]
    fn redirect_uris_are_matched_exactly_and_registration_is_restricted() {
        let env = start();
        let client = register(env.addr, REDIRECT).1["client_id"].as_str().unwrap().to_string();
        let resource = crypto::url_encode(&env.oauth().s.resource());
        for bad in [
            format!("{REDIRECT}/"),
            format!("{REDIRECT}?x=1"),
            "https://claude.ai/api/mcp/auth_callback2".to_string(),
            "https://evil.example/cb".to_string(),
        ] {
            let path = format!("/authorize?response_type=code&client_id={client}&redirect_uri={}&code_challenge={}&code_challenge_method=S256&resource={resource}", crypto::url_encode(&bad), crypto::pkce_challenge(VERIFIER));
            let (s, h, _) = request(env.addr, "GET", &path, &[], "");
            assert_eq!(s, 400, "{bad}");
            assert!(header(&h, "Location").is_none(), "mai un reindirizzamento verso un indirizzo non registrato: {bad}");
        }
        // Registrazione: solo indirizzi di Claude, ChatGPT, loopback o scelti da chi gestisce il server.
        for bad in ["https://evil.example/cb", "http://evil.example/cb", "http://localhost.evil.example/cb", "https://claude.ai/api/mcp/auth_callback/x", "javascript:alert(1)", "https://chatgpt.com/connector/oauth/", "https://chatgpt.com/connector/oauth/a/b", "https://claude.ai/api/mcp/auth_callback#f", "https://user@claude.ai/api/mcp/auth_callback"] {
            let (s, v) = register(env.addr, bad);
            assert_eq!((s, v["error"].as_str()), (400, Some("invalid_redirect_uri")), "{bad}");
        }
        for good in ["https://chatgpt.com/connector_platform_oauth_redirect", "https://chatgpt.com/connector/oauth/ab12_-X", "http://127.0.0.1:41234/callback", "http://[::1]:5000/callback"] {
            assert_eq!(register(env.addr, good).0, 201, "{good}");
        }
        assert_eq!(json_post(env.addr, "/register", json!({ "client_name": "x", "redirect_uris": [] })).0, 400);
        assert_eq!(json_post(env.addr, "/register", json!({ "client_name": "x" })).0, 400);
    }

    #[test]
    fn authorize_requires_s256_code_and_known_response_type() {
        let env = start();
        let client = register(env.addr, REDIRECT).1["client_id"].as_str().unwrap().to_string();
        let base = format!("/authorize?client_id={client}&redirect_uri={}&state=s1", crypto::url_encode(REDIRECT));
        let ch = crypto::pkce_challenge(VERIFIER);
        for (extra, error) in [
            (format!("&response_type=code&code_challenge={ch}&code_challenge_method=plain"), "invalid_request"),
            (format!("&response_type=code&code_challenge={ch}"), "invalid_request"),
            ("&response_type=code&code_challenge_method=S256".to_string(), "invalid_request"),
            (format!("&response_type=token&code_challenge={ch}&code_challenge_method=S256"), "unsupported_response_type"),
            (format!("&response_type=code&code_challenge={ch}&code_challenge_method=S256&resource=https%3A%2F%2Faltro.example%2Fmcp"), "invalid_target"),
        ] {
            let (s, h, _) = request(env.addr, "GET", &format!("{base}{extra}"), &[], "");
            assert_eq!(s, 302, "{extra}");
            let loc = header(&h, "Location").unwrap();
            assert!(loc.starts_with(REDIRECT));
            assert_eq!(query_of(loc, "error").as_deref(), Some(error), "{extra}");
            assert_eq!(query_of(loc, "state").as_deref(), Some("s1"));
        }
        // Parametro doppio: ambiguo, rifiutato.
        let dup = format!("{base}&response_type=code&response_type=token&code_challenge={ch}&code_challenge_method=S256");
        assert_eq!(request(env.addr, "GET", &dup, &[], "").0, 400);
    }

    #[test]
    fn access_token_expiry_revocation_and_wrong_audience() {
        let env = start();
        let (client, access, refresh_token) = tokens(&env);
        assert_eq!(mcp(&env, Some(&access), ping()).0, 200);
        // Scaduto: il token d'accesso dura un'ora.
        env.oauth().skew.store(3601, Ordering::SeqCst);
        let (s, h, _) = mcp(&env, Some(&access), ping());
        assert_eq!(s, 401);
        assert!(header(&h, "WWW-Authenticate").unwrap().contains("error=\"invalid_token\""));
        // Il rinnovo, invece, vale ancora e dà un token nuovo.
        let (s, t) = refresh(&env, &client, &refresh_token);
        assert_eq!(s, 200);
        let fresh = t["access_token"].as_str().unwrap().to_string();
        assert_eq!(mcp(&env, Some(&fresh), ping()).0, 200);
        // Revocato dall'archivio dello stato: cade subito.
        env.oauth().store().execute("UPDATE grants SET revoked_at = 1", []).unwrap();
        assert_eq!(mcp(&env, Some(&fresh), ping()).0, 401);
        assert_eq!(refresh(&env, &client, t["refresh_token"].as_str().unwrap()).0, 400);
        // Token di un'altra risorsa.
        let env = start();
        let (_, access, _) = tokens(&env);
        env.oauth().store().execute("UPDATE tokens SET resource = 'https://altro.example/mcp'", []).unwrap();
        assert_eq!(mcp(&env, Some(&access), ping()).0, 401);
        // Token inventati, vuoti, con schema sbagliato, il token di rinnovo usato come accesso.
        let (_, _, refresh_token) = tokens(&env);
        for bad in [Some("wca_inventato"), Some(""), Some(refresh_token.as_str())] {
            assert_eq!(mcp(&env, bad, ping()).0, 401);
        }
        let (s, _, _) = request(env.addr, "POST", "/mcp", &[("Content-Type", "application/json"), ("Authorization", "Basic abc")], &ping().to_string());
        assert_eq!(s, 401);
        // Il token nell'indirizzo non vale.
        let (s, _, _) = request(env.addr, "POST", &format!("/mcp?access_token={access}"), &[("Content-Type", "application/json")], &ping().to_string());
        assert_eq!(s, 401);
    }

    #[test]
    fn refresh_rotation_detects_theft_after_the_grace_window() {
        let env = start();
        let (client, access, first) = tokens(&env);
        let (s, t2) = refresh(&env, &client, &first);
        assert_eq!(s, 200);
        let new_access = t2["access_token"].as_str().unwrap().to_string();
        // Subito dopo: una corsa fra due richieste. Rifiutata, ma il grant resta vivo.
        assert_eq!(refresh(&env, &client, &first).0, 400);
        assert_eq!(mcp(&env, Some(&new_access), ping()).0, 200);
        // Molto dopo: il vecchio token riappare. Si chiude tutto il grant.
        env.oauth().skew.store(40, Ordering::SeqCst);
        assert_eq!(refresh(&env, &client, &first).0, 400);
        assert_eq!(mcp(&env, Some(&new_access), ping()).0, 401);
        assert_eq!(mcp(&env, Some(&access), ping()).0, 401);
        assert_eq!(refresh(&env, &client, t2["refresh_token"].as_str().unwrap()).0, 400);
        // Il rinnovo di un altro client non vale.
        let env = start();
        let (owner, _, rt) = tokens(&env);
        let other = register(env.addr, "http://localhost:3118/callback").1["client_id"].as_str().unwrap().to_string();
        assert_eq!(refresh(&env, &other, &rt).0, 400);
        // Rinnovo scaduto (30 giorni).
        env.oauth().skew.store(31 * 24 * 3600, Ordering::SeqCst);
        assert_eq!(refresh(&env, &owner, &rt).0, 400);
    }

    /// Due archivi nella stessa cartella: il file degli accessi è lo stesso, ma il sì dato per uno non apre l'altro.
    #[test]
    fn an_access_given_for_one_archive_does_not_open_another() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("wellcraft-mcp-oauth.sqlite").to_string_lossy().to_string();
        let (a, b) = (start_with(&path, false), start_with(&path, false));
        let (client, access, first) = tokens(&a);
        assert_eq!(mcp(&b, Some(&access), ping()).0, 401);
        let (s, v) = refresh(&b, &client, &first);
        assert_eq!((s, v["access_token"].is_null()), (400, true), "il rinnovo di A ha aperto B");
        // Il tentativo su B non ha consumato il rinnovo di A.
        let (s, t) = refresh(&a, &client, &first);
        assert_eq!(s, 200, "{t}");
        assert_eq!(mcp(&a, Some(t["access_token"].as_str().unwrap()), ping()).0, 200);
        // Lo stesso per il codice, prima ancora dei token.
        let code = get_code(&a, &client, REDIRECT);
        assert_eq!(exchange(&b, &client, REDIRECT, &code, VERIFIER).0, 400, "il codice di A ha aperto B");
    }

    #[test]
    fn wrong_passphrase_is_refused_and_repeated_attempts_lock() {
        let env = start();
        let client = register(env.addr, REDIRECT).1["client_id"].as_str().unwrap().to_string();
        let rid = consent(&env, &client, REDIRECT);
        for _ in 0..5 {
            let (s, loc) = approve(&env, &rid, "frase-sbagliata!!");
            assert_eq!((s, loc.as_str()), (403, ""));
        }
        // Dopo cinque errori nemmeno la frase giusta passa.
        let (s, loc) = approve(&env, &rid, PASS);
        assert_eq!((s, loc.as_str()), (429, ""));
        // Passato il blocco, la frase giusta funziona e il blocco si azzera.
        env.oauth().skew.store(16 * 60, Ordering::SeqCst);
        let rid = consent(&env, &client, REDIRECT);
        assert_eq!(approve(&env, &rid, PASS).0, 302);
        // La richiesta in sospeso vale una volta sola.
        assert_eq!(approve(&env, &rid, PASS).0, 400);
        // Rifiuto: access_denied al client, mai un codice.
        let rid = consent(&env, &client, REDIRECT);
        let (s, h, _) = form_post(env.addr, "/authorize", &[("request_id", &rid), ("passphrase", PASS), ("action", "deny")]);
        let loc = header(&h, "Location").unwrap();
        assert_eq!((s, query_of(loc, "error").as_deref(), query_of(loc, "code")), (302, Some("access_denied"), None));
        // Id di richiesta inventato, e richiesta scaduta.
        assert_eq!(approve(&env, "wcp_finto", PASS).0, 400);
        let rid = consent(&env, &client, REDIRECT);
        env.oauth().skew.fetch_add(601, Ordering::SeqCst);
        assert_eq!(approve(&env, &rid, PASS).0, 400);
    }

    #[test]
    fn foreign_origin_is_refused_on_oauth_endpoints_too() {
        let env = start();
        let client = register(env.addr, REDIRECT).1["client_id"].as_str().unwrap().to_string();
        let rid = consent(&env, &client, REDIRECT);
        let body = format!("request_id={rid}&passphrase={PASS}&action=approve");
        let (s, _, _) = request(env.addr, "POST", "/authorize", &[("Content-Type", "application/x-www-form-urlencoded"), ("Origin", "https://evil.example")], &body);
        assert_eq!(s, 403);
        let (s, _, _) = request(env.addr, "POST", "/token", &[("Content-Type", "application/x-www-form-urlencoded"), ("Origin", "https://evil.example")], "grant_type=refresh_token");
        assert_eq!(s, 403);
        let (s, _, _) = request(env.addr, "POST", "/mcp", &[("Content-Type", "application/json"), ("Origin", "https://evil.example")], &ping().to_string());
        assert_eq!(s, 403);
        // Dalla pagina stessa (stessa origine) il modulo funziona.
        let origin = format!("http://{}", env.addr);
        let (s, _, _) = request(env.addr, "POST", "/authorize", &[("Content-Type", "application/x-www-form-urlencoded"), ("Origin", &origin)], &body);
        assert_eq!(s, 302);
    }

    #[test]
    fn consent_page_escapes_the_client_name_and_forbids_framing() {
        let env = start();
        let (s, _, v) = json_post(env.addr, "/register", json!({ "client_name": "<script>alert(1)</script>\u{7}", "redirect_uris": [REDIRECT] }));
        assert_eq!(s, 201);
        let client = v["client_id"].as_str().unwrap();
        let resource = crypto::url_encode(&env.oauth().s.resource());
        let path = format!("/authorize?response_type=code&client_id={client}&redirect_uri={}&code_challenge={}&code_challenge_method=S256&resource={resource}", crypto::url_encode(REDIRECT), crypto::pkce_challenge(VERIFIER));
        let (s, h, page) = request(env.addr, "GET", &path, &[], "");
        assert_eq!(s, 200);
        assert!(!page.contains("<script>") && page.contains("&lt;script&gt;"));
        assert!(header(&h, "Content-Security-Policy").unwrap().contains("frame-ancestors 'none'"));
        assert_eq!(header(&h, "X-Frame-Options"), Some("DENY"));
        assert!(page.contains("claude.ai"));
        assert_eq!(header(&h, "Cache-Control"), Some("no-store"));
    }

    #[test]
    fn secrets_are_stored_only_as_fingerprints() {
        let env = start();
        let (_, access, refresh_token) = tokens(&env);
        let code = get_code(&env, &register(env.addr, REDIRECT).1["client_id"].as_str().unwrap().to_string(), REDIRECT);
        let rid = {
            let client = register(env.addr, REDIRECT).1["client_id"].as_str().unwrap().to_string();
            consent(&env, &client, REDIRECT)
        };
        let conn = env.oauth().store();
        let mut dump = String::new();
        for table in ["clients", "pending", "grants", "codes", "tokens"] {
            let mut stmt = conn.prepare(&format!("SELECT * FROM {table}")).unwrap();
            let n = stmt.column_count();
            let mut rows = stmt.query([]).unwrap();
            while let Some(r) = rows.next().unwrap() {
                for i in 0..n {
                    dump.push_str(&format!("{:?}|", r.get::<_, rusqlite::types::Value>(i).unwrap()));
                }
            }
        }
        for secret in [&access, &refresh_token, &code, &rid] {
            assert!(!dump.contains(secret.as_str()), "segreto in chiaro nell'archivio OAuth");
            assert!(dump.contains(&sha256_hex(secret)), "manca l'impronta");
        }
        assert!(!dump.contains(PASS));
    }

    #[test]
    fn command_line_revocation_cuts_access_immediately() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("oauth.sqlite").to_string_lossy().to_string();
        let env = start_with(&path, false);
        let (_, access, _) = tokens(&env);
        assert_eq!(mcp(&env, Some(&access), ping()).0, 200);
        let id: String = env.oauth().store().query_row("SELECT id FROM grants", [], |r| r.get(0)).unwrap();
        assert!(cli(&path, &["revoke".into(), "g_inesistente".into()]).is_err());
        cli(&path, &["list".into()]).unwrap();
        cli(&path, &["revoke".into(), id.clone()]).unwrap();
        assert_eq!(mcp(&env, Some(&access), ping()).0, 401);
        assert!(cli(&path, &["revoke".into(), id]).is_err(), "già revocato");
        // «revoke-all» chiude tutto ciò che resta.
        let (_, access, _) = tokens(&env);
        assert_eq!(mcp(&env, Some(&access), ping()).0, 200);
        cli(&path, &["revoke-all".into()]).unwrap();
        assert_eq!(mcp(&env, Some(&access), ping()).0, 401);
        assert!(cli(&path, &["boh".into()]).is_err());
    }

    #[test]
    fn writes_stay_off_even_with_a_valid_token_and_follow_the_flag() {
        let call = json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": { "name": "settings_set", "arguments": { "key": "units.weight", "value": "lb" } } });
        let env = start();
        let (_, access, _) = tokens(&env);
        let (s, _, v) = mcp(&env, Some(&access), call.clone());
        assert_eq!((s, v["result"]["isError"].clone()), (200, json!(true)));
        let env = start_with(":memory:", true);
        let (_, access, _) = tokens(&env);
        assert_eq!(mcp(&env, Some(&access), call).2["result"]["isError"], json!(false));
    }

    /// Le autorizzazioni per area dell'archivio valgono anche in remoto, e si rileggono a ogni chiamata.
    #[test]
    fn area_permissions_apply_remotely() {
        let env = start_with(":memory:", true);
        let (_, access, _) = tokens(&env);
        let call = |tool: &str| {
            let body = json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": { "name": tool, "arguments": {} } });
            let r = mcp(&env, Some(&access), body).2;
            let text = r["result"]["content"][0]["text"].as_str().unwrap_or("").to_string();
            (r["result"]["isError"].as_bool().unwrap(), text)
        };
        let set = |key: &str, on: bool| {
            dispatch(&crate::http::lock(&env.ctx.db), "settings.set", &json!({ "key": key, "value": on })).unwrap();
        };
        assert!(!call("training_programs_list").0);
        set("mcp.allow.training", false);
        let (denied, text) = call("training_programs_list");
        assert!(denied && text.contains("Allenamento"), "{text}");
        assert!(!call("health_deadlines_list").0, "le altre aree restano aperte");
        set("mcp.allow.training", true);
        assert!(!call("training_programs_list").0);
        set("mcp.enabled", false);
        let (denied, text) = call("system_ping");
        assert!(denied && text.contains("spento"), "{text}");
    }

    #[test]
    fn a_client_waiting_for_its_first_approval_survives_hours() {
        let env = start();
        let client = register(env.addr, REDIRECT).1["client_id"].as_str().unwrap().to_string();
        env.oauth().skew.store(3601, Ordering::SeqCst);
        let code = get_code(&env, &client, REDIRECT);
        assert_eq!(exchange(&env, &client, REDIRECT, &code, VERIFIER).0, 200);
    }

    #[test]
    fn client_cap_holds_when_all_are_in_use() {
        let env = start();
        {
            let conn = env.oauth().store();
            for i in 0..MAX_CLIENTS {
                conn.execute("INSERT INTO clients(id, name, redirect_uris, created_at) VALUES (?1, 'x', '[]', 1)", [format!("c{i}")]).unwrap();
                conn.execute("INSERT INTO grants(id, client_id, created_at) VALUES (?1, ?1, 1)", [format!("c{i}")]).unwrap();
            }
        }
        assert_eq!(register(env.addr, REDIRECT).0, 429);
        // Senza accessi attivi i più vecchi si sfrattano e la registrazione passa.
        env.oauth().store().execute("DELETE FROM grants", []).unwrap();
        assert_eq!(register(env.addr, REDIRECT).0, 201);
    }

    #[test]
    fn token_endpoint_is_rate_limited() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let oauth = OAuth::new(Settings::new(&format!("http://{addr}"), PASS), open_store(":memory:").unwrap());
        let ctx = Arc::new(Ctx::new(cfg(), store::open(":memory:").unwrap(), Some(oauth)));
        std::thread::spawn(move || serve(listener, ctx));
        let codes: Vec<u16> = (0..30).map(|_| form_post(addr, "/token", &[("grant_type", "refresh_token")]).0).collect();
        assert!(codes.contains(&429), "{codes:?}");
    }

    #[test]
    fn registration_and_token_endpoints_are_rate_limited() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let mut settings = Settings::new(&format!("http://{addr}"), PASS);
        settings.allow_register = true;
        let oauth = OAuth::new(settings, open_store(":memory:").unwrap());
        let ctx = Arc::new(Ctx::new(cfg(), store::open(":memory:").unwrap(), Some(oauth)));
        std::thread::spawn(move || serve(listener, ctx));
        let codes: Vec<u16> = (0..8).map(|_| register(addr, REDIRECT).0).collect();
        assert_eq!(codes.iter().filter(|c| **c == 201).count(), 5, "{codes:?}");
        assert!(codes.contains(&429));
    }

    // ---------- Revisione indipendente: difetti 2, 3 e 4 ----------

    #[test]
    fn consent_page_lets_the_browser_send_a_real_origin() {
        // `no-referrer` fa inviare al browser `Origin: null` sul modulo: il consenso verrebbe rifiutato.
        let env = start();
        let client = register(env.addr, REDIRECT).1["client_id"].as_str().unwrap().to_string();
        let resource = crypto::url_encode(&env.oauth().s.resource());
        let path = format!("/authorize?response_type=code&client_id={client}&redirect_uri={}&code_challenge={}&code_challenge_method=S256&resource={resource}", crypto::url_encode(REDIRECT), crypto::pkce_challenge(VERIFIER));
        let (s, h, page) = request(env.addr, "GET", &path, &[], "");
        assert_eq!(s, 200);
        assert_eq!(header(&h, "Referrer-Policy"), Some("same-origin"), "{h}");
        assert!(page.contains("solo se") && page.contains("collegamento"), "manca l'avviso sulla frase");
        // `null` resta rifiutato: la correzione non lo ammette.
        let rid = page.split("name=\"request_id\" value=\"").nth(1).unwrap().split('"').next().unwrap().to_string();
        let body = format!("request_id={rid}&passphrase={PASS}&action=approve");
        let (s, _, _) = request(env.addr, "POST", "/authorize", &[("Content-Type", "application/x-www-form-urlencoded"), ("Origin", "null")], &body);
        assert_eq!(s, 403);
        // Le altre risposte restano con `no-referrer`.
        let (_, h, _) = request(env.addr, "GET", "/.well-known/oauth-protected-resource", &[], "");
        assert_eq!(header(&h, "Referrer-Policy"), Some("no-referrer"));
    }

    #[test]
    fn registration_is_closed_unless_asked_for() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let oauth = OAuth::new(Settings::new(&format!("http://{addr}"), PASS), open_store(":memory:").unwrap());
        let ctx = Arc::new(Ctx::new(cfg(), store::open(":memory:").unwrap(), Some(oauth)));
        std::thread::spawn(move || serve(listener, ctx));
        let (s, v) = register(addr, REDIRECT);
        assert_eq!(s, 403, "{v}");
        assert_eq!(v["error"], "access_denied");
        // Chi cerca la scoperta vede comunque i metadati, ma non l'indirizzo di registrazione da usare.
        let (s, _, _) = request(addr, "GET", "/.well-known/oauth-authorization-server", &[], "");
        assert_eq!(s, 200);
    }

    #[test]
    fn restarting_with_registration_closed_drops_clients_never_approved() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("oauth.sqlite").to_string_lossy().to_string();
        let env = start_with(&path, false);
        let approved = register(env.addr, REDIRECT).1["client_id"].as_str().unwrap().to_string();
        let code = get_code(&env, &approved, REDIRECT);
        assert_eq!(exchange(&env, &approved, REDIRECT, &code, VERIFIER).0, 200);
        let stranger = register(env.addr, REDIRECT).1["client_id"].as_str().unwrap().to_string();
        let waiting = consent(&env, &stranger, REDIRECT); // anche con una richiesta in sospeso
        assert!(waiting.starts_with("wcp_"));
        // Riavvio senza --allow-register: sul file restano solo i client con un accesso concesso.
        let conn = open_store(&path).unwrap();
        let _closed = OAuth::new(Settings::new("http://127.0.0.1:1", PASS), conn);
        let check = open_store(&path).unwrap();
        let ids: Vec<String> = check.prepare("SELECT id FROM clients").unwrap().query_map([], |r| r.get(0)).unwrap().map(Result::unwrap).collect();
        assert_eq!(ids, vec![approved]);
        let pending: i64 = check.query_row("SELECT COUNT(*) FROM pending", [], |r| r.get(0)).unwrap();
        assert_eq!(pending, 0);
    }

    #[test]
    fn a_bad_token_is_answered_before_the_body_is_read() {
        let env = start_strict(|c| c.limits.request_timeout = Duration::from_millis(900));
        // Intestazioni con un token falso e un corpo dichiarato enorme che non arriva: 401 subito, non 408.
        let head = format!("POST /mcp HTTP/1.1\r\nHost: {}\r\nAuthorization: Bearer finto\r\nContent-Type: application/json\r\nContent-Length: 1500000\r\n\r\n", env.addr);
        let started = std::time::Instant::now();
        let (s, h, _) = crate::http::tests::raw(env.addr, head.as_bytes());
        assert_eq!(s, 401, "{h}");
        assert!(started.elapsed() < Duration::from_millis(800), "ha aspettato il corpo");
        assert!(h.to_ascii_lowercase().contains("www-authenticate: bearer"));
        // Senza intestazione Authorization, uguale.
        let head = format!("POST /mcp HTTP/1.1\r\nHost: {}\r\nContent-Length: 1500000\r\n\r\n", env.addr);
        assert_eq!(crate::http::tests::raw(env.addr, head.as_bytes()).0, 401);
    }

    #[test]
    fn strangers_cannot_use_up_the_budget_of_valid_tokens() {
        let env = start_strict(|c| c.limits.rate_per_min = 8);
        let (client, access, renewal) = tokens(&env);
        // Un estraneo martella /mcp senza token: prende 401 e poi 429, e basta.
        let codes: Vec<u16> = (0..40).map(|_| mcp(&env, None, ping()).0).collect();
        assert!(codes.contains(&429), "{codes:?}");
        // Chi ha un token valido passa lo stesso.
        assert_eq!(mcp(&env, Some(&access), ping()).0, 200);
        // Idem /token: tentativi sbagliati a raffica non fermano un rinnovo valido.
        let bad: Vec<u16> = (0..60).map(|_| form_post(env.addr, "/token", &[("grant_type", "refresh_token"), ("refresh_token", "wcr_finto"), ("client_id", &client)]).0).collect();
        assert!(bad.contains(&429), "{bad:?}");
        let (s, v) = refresh(&env, &client, &renewal);
        assert_eq!(s, 200, "{v}");
        // Idem la pagina di consenso: richieste con client inventati non la chiudono a chi ne ha uno vero.
        let junk: Vec<u16> = (0..40).map(|i| request(env.addr, "GET", &format!("/authorize?client_id=wc_finto{i}&redirect_uri=x"), &[], "").0).collect();
        assert!(junk.contains(&429), "{junk:?}");
        let rid = consent(&env, &client, REDIRECT);
        assert!(rid.starts_with("wcp_"));
    }

    #[test]
    fn public_url_validation() {
        assert_eq!(parse_public_url("https://homeserver-mini.tail1234.ts.net/").unwrap(), ("https://homeserver-mini.tail1234.ts.net".into(), "homeserver-mini.tail1234.ts.net".into()));
        assert!(parse_public_url("http://homeserver-mini.ts.net").is_err());
        assert!(parse_public_url("https://x.ts.net/percorso").is_err());
        assert!(parse_public_url("https://x.ts.net?a=1").is_err());
        assert!(parse_public_url("http://127.0.0.1:8787").is_ok());
        assert!(parse_public_url("ftp://x").is_err());
    }

    /// `/collega`: senza frase giusta niente; con la frase giusta un codice sbagliato non collega; spenta non esiste.
    #[test]
    fn the_pairing_page_needs_the_passphrase_and_is_off_by_default() {
        let env = start();
        assert_eq!(request(env.addr, "GET", "/collega", &[], "").0, 404);
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("credenziali").to_str().unwrap().to_string();
        let env = start_pairing(&path);
        assert_eq!(request(env.addr, "GET", "/collega", &[], "").0, 200);
        assert_eq!(form_post(env.addr, "/collega", &[("passphrase", "sbagliata"), ("code", "x")]).0, 403);
        assert_eq!(form_post(env.addr, "/collega", &[("passphrase", PASS), ("code", "WCSYNC1.x")]).0, 400);
        assert!(!std::path::Path::new(&path).exists());
        for _ in 0..MAX_FAILS {
            form_post(env.addr, "/collega", &[("passphrase", "sbagliata"), ("code", "x")]);
        }
        assert_eq!(form_post(env.addr, "/collega", &[("passphrase", PASS), ("code", "x")]).0, 429);
    }

    /// Tentativi mandati tutti insieme: se ne provano comunque al massimo `MAX_FAILS`.
    #[test]
    fn parallel_guesses_do_not_pass_the_limit() {
        let env = start_pairing("/non/usato");
        let oauth = env.oauth();
        for _ in 0..200 {
            lock(&oauth.fails).clear();
            let together = std::sync::Barrier::new(16);
            std::thread::scope(|s| {
                for _ in 0..16 {
                    s.spawn(|| {
                        let headers = vec![("content-type".to_string(), "application/x-www-form-urlencoded".to_string())];
                        let req = Request { method: "POST".into(), path: "/collega".into(), query: String::new(), headers, body: b"passphrase=sbagliata&code=x".to_vec() };
                        together.wait();
                        assert!(oauth.pair_code(&req).is_err());
                    });
                }
            });
            assert_eq!(lock(&oauth.fails).len(), MAX_FAILS);
        }
    }

    /// `/collega` con un codice che la casella non riconosce più: si dice che cosa fare, in italiano e in inglese.
    #[test]
    fn an_expired_pairing_code_says_to_make_a_new_one() {
        let dir = tempfile::tempdir().unwrap();
        let h = wellcraft_relay::start(&wellcraft_relay::Config::new(dir.path().join("casella"), "127.0.0.1:0".parse().unwrap())).unwrap();
        let c = store::open(":memory:").unwrap();
        let k = dispatch(&c, "sync.make_key", &json!({})).unwrap();
        let code = dispatch(&c, "sync.pairing.make", &json!({ "key": k["key"], "group": k["group"], "relay": format!("http://{}", h.addr), "slot": "server", "token": "scaduto" })).unwrap();
        let path = dir.path().join("credenziali").to_str().unwrap().to_string();
        let env = start_pairing(&path);
        let (status, _, page) = form_post(env.addr, "/collega", &[("passphrase", PASS), ("code", code["code"].as_str().unwrap())]);
        let page = page.as_str().unwrap();
        assert_eq!(status, 400);
        assert!(page.contains("Il codice è scaduto o è già stato usato: creane uno nuovo") && page.contains("The code has expired or has already been used"), "{page}");
        assert!(!std::path::Path::new(&path).exists());
    }

    /// Per le persone invitate: un programma sul computer non si sa chi sia, si ammettono solo Claude e ChatGPT.
    #[test]
    fn loopback_clients_can_be_refused() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let mut settings = Settings::new(&format!("http://{addr}"), PASS);
        (settings.allow_register, settings.allow_loopback) = (true, false);
        let ctx = Arc::new(Ctx::new(cfg(), store::open(":memory:").unwrap(), Some(OAuth::new(settings, open_store(":memory:").unwrap()))));
        std::thread::spawn(move || serve(listener, ctx));
        assert_eq!(register(addr, "http://127.0.0.1:3000/callback").0, 400);
        assert_eq!(register(addr, REDIRECT).0, 201);
    }

    /// Con `guest` ogni IA legge e scrive solo col suo consenso, riletto a ogni richiesta. Senza, come prima.
    #[test]
    fn each_provider_needs_its_own_consent_for_guests_only() {
        use wellcraft_core::dispatch;
        let start = |guest: bool| {
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            let addr = listener.local_addr().unwrap();
            let mut settings = Settings::new(&format!("http://{addr}"), PASS);
            (settings.allow_register, settings.limit_factor) = (true, 100);
            let mut c = cfg();
            c.guest = guest;
            let ctx = Arc::new(Ctx::new(c, store::open(":memory:").unwrap(), Some(OAuth::new(settings, open_store(":memory:").unwrap()))));
            let run = ctx.clone();
            std::thread::spawn(move || serve(listener, run));
            Env { addr, ctx }
        };
        let refused = |env: &Env, token: &str, body: Value| {
            let (s, _, v) = mcp(env, Some(token), body);
            assert_eq!(s, 200);
            v["result"]["isError"] == true && v["result"]["content"][0]["text"].as_str().unwrap().contains("Manca il permesso per questa IA")
        };
        let choose = |env: &Env, purpose: &str, granted: bool| {
            dispatch(&env.ctx.db.lock().unwrap(), "privacy.set", &json!({ "purpose": purpose, "granted": granted })).unwrap();
        };
        let env = start(false);
        let token = tokens(&env).1;
        assert!(!refused(&env, &token, ping()));

        let env = start(true);
        let token = tokens(&env).1;
        let setup = json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": { "name": crate::SETUP, "arguments": {} } });
        assert!(refused(&env, &token, ping()) && refused(&env, &token, setup));
        assert_eq!(mcp(&env, Some(&token), json!([ping(), ping()])).2[1]["result"]["isError"], true);
        choose(&env, "notice", true);
        choose(&env, "ai_chatgpt", true);
        assert!(refused(&env, &token, ping()));
        choose(&env, "ai_claude", true);
        assert!(!refused(&env, &token, ping()));
        choose(&env, "ai_claude", false);
        assert!(refused(&env, &token, ping()));
    }

    /// Con `owner` la ferma solo un no detto: mai chiesto passa, e Muse, che non ha una sua voce, passa sempre.
    #[test]
    fn the_owner_is_exempt_until_they_say_no() {
        const MUSE: &str = "https://agent.meta.ai/api/hatch/oauth/callback";
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let mut settings = Settings::new(&format!("http://{addr}"), PASS);
        (settings.allow_register, settings.limit_factor, settings.extra_redirects) = (true, 100, vec![MUSE.into()]);
        let ctx = Arc::new(Ctx::new(cfg(), store::open(":memory:").unwrap(), Some(OAuth::new(settings, open_store(":memory:").unwrap()))));
        let run = ctx.clone();
        std::thread::spawn(move || serve(listener, run));
        let env = Env { addr, ctx };
        let claude = tokens(&env).1;
        // Col suo nome: `register` si presenta sempre come «Claude», e il no a Claude vale anche per il nome dichiarato.
        let client = json_post(env.addr, "/register", json!({ "client_name": "Muse", "redirect_uris": [MUSE] })).2["client_id"].as_str().unwrap().to_string();
        let code = get_code(&env, &client, MUSE);
        let muse = exchange(&env, &client, MUSE, &code, VERIFIER).1["access_token"].as_str().unwrap().to_string();
        let refused = |token: &str| mcp(&env, Some(token), ping()).2["result"]["content"][0]["text"].as_str().unwrap().contains("Manca il permesso per questa IA");
        let choose = |purpose: &str, granted: bool| {
            wellcraft_core::dispatch(&env.ctx.db.lock().unwrap(), "privacy.set", &json!({ "purpose": purpose, "granted": granted })).unwrap();
        };
        assert!(!refused(&claude) && !refused(&muse)); // mai chiesto
        choose("notice", true);
        choose("ai_claude", true);
        choose("ai_claude", false);
        assert!(refused(&claude) && !refused(&muse));
        choose("ai_claude", true);
        assert!(!refused(&claude) && !refused(&muse));
        // Se non si riesce a leggere la scelta, è un no.
        env.ctx.db.lock().unwrap().execute_batch("ALTER TABLE privacy_choices RENAME TO altrove").unwrap();
        assert!(refused(&claude));
    }

    #[test]
    fn provider_comes_from_the_registered_addresses() {
        let p = |l: &[&str]| provider(&json!(l).to_string());
        assert_eq!(p(&[REDIRECT]), "claude");
        assert_eq!(p(&["https://chatgpt.com/connector/oauth/abc"]), "chatgpt");
        for l in [&[][..], &[REDIRECT, "https://chatgpt.com/connector/oauth/abc"], &["http://127.0.0.1:3000/cb"], &["https://claude.ai.esempio.it/"]] {
            assert_eq!(p(l), "");
        }
    }
}
