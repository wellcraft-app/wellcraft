//! La copia per recuperare i dati su un telefono nuovo: tutto ciò che si sincronizza, Salute compresa, cifrato
//! qui e conservato dalla casella (`relay/src/copy.rs`). Non ci sono foto, file dei documenti e dati del professionista.
//!
//! **Chiave.** Un segreto di 32 byte, diverso dalla chiave del gruppo: quella la conosce anche il server dell'IA, e chi
//! amministra il server aprirebbe la copia. Dal segreto si ricavano (HKDF) la chiave che cifra e il token con cui la
//! casella riconosce chi recupera. Sta nel Portachiavi e nel codice di recupero; mai nell'archivio né nei log.
//!
//! **Contenuto.** Un pacchetto di sincronizzazione intero: conserva orologi e cancellazioni, quindi sul telefono nuovo si
//! unisce con ciò che l'IA o il Mac hanno fatto dopo. Dentro c'è anche la chiave del gruppo, per rientrarci.
//!
//! **Senza il consenso `copy` non parte nulla;** tolto il consenso, la copia si cancella. Se invece è cambiato il testo e
//! la persona non ha ancora risposto, la copia resta com'è e non si aggiorna.

use super::net::{relay_error, request, Db};
use super::seal::{self, GroupKey};
use super::*;
use base64::{engine::general_purpose::STANDARD as B64, engine::general_purpose::URL_SAFE_NO_PAD as URL, Engine};

const PREFIX: &str = "WCRECUPERO1.";
/// Byte di una parte: sotto il limite della casella e di Caddy.
const PART: usize = 1 << 20;
/// Oltre mezzo giga di testo non è una copia: chi risponde inventa il numero e riempirebbe la memoria.
const MAX_PARTS: u64 = 512;
/// Non si rifà e non si ricontrolla più spesso di così, salvo `force`.
const PAUSE_S: i64 = 3600;

// Stato, solo di questo dispositivo: le impostazioni `sync.` non viaggiano.
const GEN: &str = "sync.copy.gen";
const NEXT: &str = "sync.copy.next";
const CURSOR: &str = "sync.copy.cursor";
const AT: &str = "sync.copy.at";
const CHECKED: &str = "sync.copy.checked";
const ERASED: &str = "sync.copy.erased";
/// La copia recuperata contiene Salute, che l'app dell'App Store non conserva: è l'unico posto dove può essere rimasta.
const FULLER: &str = "sync.copy.fuller";

fn pref(conn: &Connection, key: &str) -> CoreResult<Option<String>> {
    Ok(conn.query_row("SELECT value FROM settings WHERE key = ?1", [key], |r| r.get(0)).optional()?)
}

fn set_pref(conn: &Connection, key: &str, value: &str) -> CoreResult<()> {
    conn.execute("INSERT INTO settings (key, value) VALUES (?1, ?2) ON CONFLICT(key) DO UPDATE SET value = ?2", (key, value))?;
    Ok(())
}

fn now_s() -> i64 {
    chrono::Utc::now().timestamp()
}

fn part_name(gen: &str, i: usize, n: usize) -> String {
    format!("copia|{gen}|{i}|{n}")
}

fn bad_code() -> CoreError {
    CoreError::new("invalid_code", "Codice di recupero non valido")
}

/// `{secret?, relay}` → `{secret, code}`. Senza `secret` ne nasce uno nuovo.
fn code_make(args: &Value) -> CoreResult<Value> {
    let secret = match args["secret"].as_str() {
        Some(t) => GroupKey::parse(t)?,
        None => GroupKey::generate()?,
    };
    let relay = link::clean_relay(crate::store::s(args, "relay")?)?;
    let body = json!({ "v": 1, "k": secret.encode(), "r": relay });
    Ok(json!({ "secret": secret.encode(), "code": format!("{PREFIX}{}", URL.encode(body.to_string())) }))
}

fn code_parse(args: &Value) -> CoreResult<Value> {
    // Un codice incollato può andare a capo.
    let text: String = crate::store::s(args, "code")?.chars().filter(|c| !c.is_whitespace()).collect();
    let raw = URL.decode(text.strip_prefix(PREFIX).ok_or_else(bad_code)?).map_err(|_| bad_code())?;
    let v: Value = serde_json::from_slice(&raw).map_err(|_| bad_code())?;
    if v["v"] != 1 {
        return Err(CoreError::new("invalid_code", "Codice di una versione di WellCraft che questa app non conosce: aggiornala"));
    }
    let secret = GroupKey::parse(v["k"].as_str().ok_or_else(bad_code)?).map_err(|_| bad_code())?;
    Ok(json!({ "secret": secret.encode(), "relay": link::clean_relay(v["r"].as_str().ok_or_else(bad_code)?)? }))
}

/// Che cosa c'è da fare: `off` (niente consenso), `erase`, `wait`, `check` (nulla di nuovo, si guarda se c'è ancora), `send`.
fn plan(conn: &Connection, args: &Value) -> CoreResult<Value> {
    let key = GroupKey::parse(crate::store::s(args, "key")?)?;
    let l = link::active_link(conn, &key)?;
    let (gen, next) = (pref(conn, GEN)?, pref(conn, NEXT)?);
    let todo = if !crate::privacy::active(conn, "copy")? {
        // Si cancella solo se la persona ha detto no. Un'app appena reinstallata, che non ha ancora scelto nulla, non deve
        // distruggere la copia da cui sta per recuperare; un'app aggiornata, con un testo nuovo da confermare, nemmeno.
        let there = gen.is_some() || next.is_some() || pref(conn, ERASED)?.is_none();
        if there && crate::privacy::revoked(conn, "copy")? { "erase" } else { "off" }
    } else {
        let checked: i64 = pref(conn, CHECKED)?.and_then(|t| t.parse().ok()).unwrap_or(0);
        let cursor: i64 = conn.query_row("SELECT COALESCE(MAX(seq), 0) FROM _sync_log", [], |r| r.get(0))?;
        let force = args["force"] == true;
        if !force && (0..PAUSE_S).contains(&(now_s() - checked)) {
            "wait"
        } else if !force && gen.is_some() && pref(conn, CURSOR)?.as_deref() == Some(cursor.to_string().as_str()) {
            "check"
        } else {
            "send"
        }
    };
    Ok(json!({ "todo": todo, "relay": l.relay, "gen": gen, "next": next, "fuller": cfg!(feature = "store") && pref(conn, FULLER)?.is_some() }))
}

/// La copia cifrata, in parti. Il suo nome si segna prima di spedirla: se la risposta si perde, la si riconosce.
fn pack(conn: &Connection, args: &Value) -> CoreResult<Value> {
    let (key, secret) = (GroupKey::parse(crate::store::s(args, "key")?)?, GroupKey::parse(crate::store::s(args, "secret")?)?);
    let l = link::active_link(conn, &key)?;
    if !crate::privacy::active(conn, "copy")? {
        return Err(CoreError::new("no_consent", "Per la copia serve il tuo permesso."));
    }
    let packet = export_since(conn, 0, NO_LIMIT, &[])?;
    let cursor = packet["cursor"].clone();
    // Quali sì ha dato la persona su questo telefono: la copia la apre solo lei, quindi valgono anche su quello nuovo.
    let given: Vec<Value> = rows(conn, "SELECT gid FROM _sync_given", [])?.into_iter().map(|r| r["gid"].clone()).collect();
    let plain = json!({ "v": 1, "key": key.encode(), "group": l.group, "packet": packet, "given": given }).to_string();
    let mut g = [0u8; 8];
    getrandom::getrandom(&mut g).map_err(|e| CoreError::new("random", e.to_string()))?;
    let gen: String = g.iter().map(|b| format!("{b:02x}")).collect();
    let chunks: Vec<&[u8]> = plain.as_bytes().chunks(PART).collect();
    let sealer = secret.derive(b"copy-seal");
    let mut parts = Vec::new();
    for (i, c) in chunks.iter().enumerate() {
        parts.push(B64.encode(seal::seal(&sealer, &part_name(&gen, i, chunks.len()), i as u64, c)?));
    }
    set_pref(conn, NEXT, &gen)?;
    Ok(json!({ "gen": gen, "parts": parts, "cursor": cursor, "token": token_print(&secret) }))
}

fn recovery_token(secret: &GroupKey) -> String {
    secret.derive(b"copy-token").hex()
}

/// Ciò che la casella conserva del token: la sua impronta.
fn token_print(secret: &GroupKey) -> String {
    use sha2::{Digest, Sha256};
    Sha256::digest(recovery_token(secret).as_bytes()).iter().map(|b| format!("{b:02x}")).collect()
}

fn saved(conn: &Connection, args: &Value) -> CoreResult<Value> {
    set_pref(conn, GEN, crate::store::s(args, "gen")?)?;
    set_pref(conn, CURSOR, &args["cursor"].to_string())?;
    set_pref(conn, AT, &now_s().to_string())?;
    conn.execute("DELETE FROM settings WHERE key IN (?1, ?2, ?3)", [NEXT, ERASED, FULLER])?;
    checked(conn)
}

fn checked(conn: &Connection) -> CoreResult<Value> {
    set_pref(conn, CHECKED, &now_s().to_string())?;
    Ok(json!({}))
}

fn erased(conn: &Connection) -> CoreResult<Value> {
    conn.execute("DELETE FROM settings WHERE key LIKE 'sync.copy.%'", [])?;
    set_pref(conn, ERASED, "true")?;
    Ok(json!({}))
}

/// Il primo avvio scrive da sé unità e aree da mostrare, più recenti della copia: coprirebbero le scelte della persona
/// (Salute nascosta, per esempio). Per impostazioni e profilo vale la copia, senza storico dei conflitti.
fn yield_preferences(conn: &Connection, packet: &Value) -> CoreResult<()> {
    switched_off(conn, || {
        for c in packet["content"]["changes"].as_array().into_iter().flatten().filter(|c| c["op"] == "put") {
            let (tbl, gid) = (c["tbl"].as_str().unwrap_or(""), c["gid"].as_str().unwrap_or(""));
            if ["settings", "profile"].contains(&tbl) {
                conn.execute(&format!("UPDATE {tbl} SET hlc = NULL, origin = NULL WHERE gid = ?1"), [gid])?;
                conn.execute("DELETE FROM _sync_tomb WHERE tbl = ?1 AND gid = ?2", [tbl, gid])?;
            }
        }
        Ok(())
    })
}

/// Apre tutte le parti e le controlla, senza scrivere nulla.
fn open(args: &Value) -> CoreResult<Value> {
    let secret = GroupKey::parse(crate::store::s(args, "secret")?)?;
    let gen = crate::store::s(args, "gen")?;
    let list = args["parts"].as_array().ok_or_else(|| CoreError::arg("parts"))?;
    let opener = secret.derive(b"copy-seal");
    let mut plain = Vec::new();
    for (i, p) in list.iter().enumerate() {
        let blob = B64.decode(p.as_str().unwrap_or("")).map_err(|_| CoreError::new("bad_block", "La copia è rovinata"))?;
        plain.extend(seal::open(&opener, &part_name(gen, i, list.len()), &blob).map_err(|e| match e.code.as_str() {
            "wrong_key" => CoreError::new("wrong_key", "Questo codice non apre la copia che c'è sul server"),
            "bad_block" => e,
            _ => CoreError::new("auth_failed", "La copia è rovinata o alterata: non è stato recuperato nulla"),
        })?);
    }
    let v: Value = serde_json::from_slice(&plain).map_err(|_| CoreError::new("bad_block", "La copia è rovinata"))?;
    if v["v"] != 1 {
        return Err(CoreError::new("unsupported_version", "Copia di una versione più recente di WellCraft: aggiorna l'app"));
    }
    GroupKey::parse(v["key"].as_str().unwrap_or(""))?;
    check_drift(&v["packet"])?;
    Ok(v)
}

/// Unisce la copia a ciò che c'è qui, poi toglie il collegamento di prima, se c'era: ne arriva uno nuovo.
fn unpack(conn: &Connection, args: &Value) -> CoreResult<Value> {
    let v = open(args)?;
    // Il telefono nuovo può essere partito da un backup di iCloud: lì l'id del dispositivo è quello di prima.
    if v["packet"]["device"] == json!(device_id(conn)?) {
        new_device(conn)?;
    }
    yield_preferences(conn, &v["packet"])?;
    for gid in v["given"].as_array().into_iter().flatten().filter_map(Value::as_str) {
        conn.execute("INSERT OR IGNORE INTO _sync_given (gid) VALUES (?1)", [gid])?;
    }
    let report = apply(conn, &v["packet"]);
    conn.execute("DELETE FROM _sync_given WHERE gid NOT IN (SELECT gid FROM privacy_choices WHERE gid IS NOT NULL)", [])?;
    let report = report?;
    // Le righe che erano solo in questo archivio e che nessun altro ha si spediranno al primo scambio, come sempre.
    link::unlink(conn)?;
    conn.execute("DELETE FROM settings WHERE key IN (?1, ?2, ?3, ?4, ?5)", [GEN, NEXT, CURSOR, CHECKED, FULLER])?;
    // Se qui manca qualcosa, la copia non si riconosce come propria: non la si sostituisce finché la persona non sceglie.
    if report["left_out"] == true {
        set_pref(conn, FULLER, "true")?;
    } else if report["unknown"] == 0 {
        set_pref(conn, GEN, crate::store::s(args, "gen")?)?;
    }
    Ok(json!({ "key": v["key"], "group": v["group"], "applied": report["applied"], "rejected": report["rejected"], "pending": report["pending"] }))
}

/// Per le schermate: c'è il consenso, quando è stata fatta l'ultima copia.
fn status(conn: &Connection) -> CoreResult<Value> {
    Ok(json!({ "consent": crate::privacy::active(conn, "copy")?, "at": pref(conn, AT)?.and_then(|t| t.parse::<i64>().ok()) }))
}

pub(super) fn handle_copy(conn: &Connection, cmd: &str, args: &Value) -> Option<CoreResult<Value>> {
    Some(match cmd {
        "copy.code" => code_make(args),
        "copy.parse" => code_parse(args),
        "copy.status" => status(conn),
        "copy.plan" => plan(conn, args),
        "copy.pack" => pack(conn, args),
        "copy.saved" => saved(conn, args),
        "copy.checked" => checked(conn),
        "copy.erased" => erased(conn),
        "copy.open" => open(args).map(|_| json!({})),
        "copy.unpack" => unpack(conn, args),
        "copy.run" => run(&|c, a| dispatch(conn, c, a), args),
        "copy.remove" => remove(&|c, a| dispatch(conn, c, a), args),
        "copy.restore" => restore(&|c, a| dispatch(conn, c, a), args),
        _ => return None,
    })
}

// ---------- In rete (l'archivio si blocca solo per i singoli comandi) ----------

pub(super) fn net(db: Db, cmd: &str, args: &Value) -> CoreResult<Value> {
    match cmd {
        "sync.copy.run" => run(db, args),
        "sync.copy.remove" => remove(db, args),
        _ => restore(db, args),
    }
}

fn parse_body(r: &net::Reply) -> Value {
    serde_json::from_slice(&r.body).unwrap_or(Value::Null)
}

/// `copy.run {key, token, secret, force?, replace?}`: dopo uno scambio, aggiorna o cancella la copia.
/// → `{state: "off"|"wait"|"same"|"saved"|"erased"|"other"|"fuller"}`. `fuller`: come `other`, ma l'ha recuperata questa app
/// e contiene Salute, che qui non si conserva. `other`: sul server c'è una copia che questo telefono non ha
/// fatto né recuperato; non la si sovrascrive finché la persona non sceglie (`replace`).
fn run(db: Db, args: &Value) -> CoreResult<Value> {
    let p = db("sync.copy.plan", args)?;
    let (relay, token) = (p["relay"].as_str().unwrap_or(""), crate::store::s(args, "token")?);
    let todo = p["todo"].as_str().unwrap_or("");
    match todo {
        "erase" => return remove(db, &json!({ "relay": relay, "token": token })).map(|r| json!({ "state": "erased", "removed": r["removed"] })),
        "off" | "wait" => return Ok(json!({ "state": todo })),
        _ => {}
    }
    let there = request(relay, "GET", "/v1/copy", token, b"")?;
    let theirs = match there.status {
        200 => parse_body(&there)["gen"].clone(),
        404 => Value::Null,
        // Non è il proprietario della casella: la copia la fa il telefono.
        403 => return Ok(json!({ "state": "off" })),
        _ => return Err(relay_error(&there, "Copia sul server non leggibile")),
    };
    let ours = !theirs.is_null() && (theirs == p["gen"] || theirs == p["next"]);
    if !theirs.is_null() && !ours && args["replace"] != true {
        return Ok(json!({ "state": if p["fuller"] == true { "fuller" } else { "other" } }));
    }
    if todo == "check" && ours {
        db("sync.copy.checked", &json!({}))?;
        return Ok(json!({ "state": "same" }));
    }
    let o = db("sync.copy.pack", args)?;
    let gen = o["gen"].as_str().unwrap_or("");
    let parts = o["parts"].as_array().cloned().unwrap_or_default();
    for (i, b) in parts.iter().enumerate() {
        let blob = B64.decode(b.as_str().unwrap_or("")).unwrap_or_default();
        let r = request(relay, "PUT", &format!("/v1/copy/{gen}/{i}"), token, &blob)?;
        if r.status != 201 {
            return Err(relay_error(&r, "Copia non salvata sul server"));
        }
    }
    let body = json!({ "gen": gen, "parts": parts.len(), "token": o["token"] }).to_string();
    let r = request(relay, "POST", "/v1/copy", token, body.as_bytes())?;
    if r.status != 201 {
        return Err(relay_error(&r, "Copia non salvata sul server"));
    }
    db("sync.copy.saved", &json!({ "gen": gen, "cursor": o["cursor"] }))?;
    Ok(json!({ "state": "saved" }))
}

/// `copy.remove {relay, token}`: cancella la copia dal server.
fn remove(db: Db, args: &Value) -> CoreResult<Value> {
    let r = request(crate::store::s(args, "relay")?, "DELETE", "/v1/copy", crate::store::s(args, "token")?, b"")?;
    // 403: non è il proprietario, quindi non ne ha mai mandata una. 404: casella di una versione senza copie.
    if ![200, 403, 404].contains(&r.status) {
        return Err(relay_error(&r, "Copia non cancellata dal server"));
    }
    db("sync.copy.erased", &json!({}))?;
    Ok(json!({ "removed": r.status == 200 }))
}

/// `copy.restore {code}`: scarica la copia, la apre, la unisce a questo archivio e riprende il posto del telefono perso.
/// → `{key, group, relay, slot, token, next_n, applied}`: l'app li mette nel Portachiavi e collega (`sync.link`, poi
/// `sync.net.skip {n: next_n - 1}`). Finché qualcosa può fallire in rete qui non cambia nulla: un telefono già collegato
/// lo resta. Si può ripetere: i dati si uniscono senza doppioni e vale l'ultimo token.
fn restore(db: Db, args: &Value) -> CoreResult<Value> {
    let c = code_parse(args)?;
    let secret = GroupKey::parse(c["secret"].as_str().unwrap_or(""))?;
    let (relay, token) = (c["relay"].as_str().unwrap_or(""), recovery_token(&secret));
    let m = request(relay, "GET", "/v1/copy", &token, b"")?;
    match m.status {
        200 => {}
        401 | 404 => return Err(CoreError::new("no_copy", "Sul server non c'è una copia che questo codice può aprire")),
        _ => return Err(relay_error(&m, "Copia non leggibile")),
    }
    let m = parse_body(&m);
    let (gen, n) = (m["gen"].as_str().unwrap_or("").to_string(), m["parts"].as_u64().unwrap_or(0));
    if n > MAX_PARTS {
        return Err(CoreError::new("bad_reply", "Copia non leggibile"));
    }
    let mut parts = Vec::new();
    for i in 0..n {
        let r = request(relay, "GET", &format!("/v1/copy/{gen}/{i}"), &token, b"")?;
        if r.status != 200 {
            return Err(relay_error(&r, "Copia non scaricata: riprova"));
        }
        parts.push(B64.encode(&r.body));
    }
    let copy = json!({ "secret": c["secret"], "gen": gen, "parts": parts });
    // Prima di prendere il posto si controlla: un codice sbagliato o una copia rovinata non scollegano nessuno.
    db("sync.copy.open", &copy)?;
    let r = request(relay, "POST", "/v1/copy/recover", &token, b"")?;
    if r.status != 200 {
        return Err(relay_error(&r, "Recupero non riuscito: riprova"));
    }
    let seat = parse_body(&r);
    let got = db("sync.copy.unpack", &copy)?;
    Ok(json!({
        "key": got["key"], "group": got["group"], "relay": relay, "slot": seat["slot"], "token": seat["token"], "next_n": seat["next_n"],
        "applied": got["applied"], "rejected": got["rejected"], "pending": got["pending"], "at": m["at"],
    }))
}
