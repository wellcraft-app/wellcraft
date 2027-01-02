//! Collegamento fra dispositivi (S1): stato del collegamento, blocchi sigillati in uscita e in entrata,
//! punti di scambio per dispositivo, abbinamento, azzeramento e dati di prova.
//!
//! Il nucleo non conosce la rete qui: produce blocchi (`next_outgoing`) e li riceve (`receive_block`).
//! Chi li fa viaggiare è `net.rs` (HTTP semplice verso `wellcraft-relay`).
//!
//! La chiave del gruppo e il token della casella non stanno mai nell'archivio: ogni comando che serve li
//! riceve dall'app (Portachiavi). Nell'archivio restano solo l'id del gruppo, l'indirizzo della casella,
//! il nome del posto (`slot`) e un identificativo breve della chiave (non la rivela).

use super::seal::{self, GroupKey};
use super::*;
use base64::{engine::general_purpose::URL_SAFE_NO_PAD as B64, Engine};

/// Dimensioni di un blocco: righe e byte di JSON prima della cifratura. Il blocco sigillato è poco più grande.
pub const BLOCK_ROWS: usize = 400;
pub const BLOCK_BYTES: usize = 1_000_000;

#[derive(Clone, Debug)]
pub(super) struct Link {
    pub state: String,
    pub group: Option<String>,
    pub relay: Option<String>,
    pub slot: Option<String>,
    pub key_id: Option<String>,
    pub out_cursor: i64,
    pub out_seq: i64,
    pub in_pos: i64,
    pub seal_ctr: i64,
    pub want_full: bool,
}

pub(super) fn load(conn: &Connection) -> CoreResult<Link> {
    let r = crate::store::row(conn, "SELECT * FROM _sync_link WHERE id = 1", [], "collegamento")?;
    let t = |k: &str| r[k].as_str().map(str::to_string);
    let n = |k: &str| r[k].as_i64().unwrap_or(0);
    Ok(Link {
        state: t("state").unwrap_or_else(|| "unlinked".into()),
        group: t("group_id"),
        relay: t("relay"),
        slot: t("slot"),
        key_id: t("key_id"),
        out_cursor: n("out_cursor"),
        out_seq: n("out_seq"),
        in_pos: n("in_pos"),
        seal_ctr: n("seal_ctr"),
        want_full: n("want_full") != 0,
    })
}

fn key_arg(args: &Value) -> CoreResult<GroupKey> {
    GroupKey::parse(args["key"].as_str().ok_or_else(|| CoreError::arg("key"))?)
}

/// Il collegamento deve essere attivo e la chiave quella del gruppo.
pub(super) fn active_link(conn: &Connection, key: &GroupKey) -> CoreResult<Link> {
    active(conn, key)
}

fn active(conn: &Connection, key: &GroupKey) -> CoreResult<Link> {
    let l = load(conn)?;
    match l.state.as_str() {
        "linked" => {}
        "paused" => return Err(CoreError::new("paused", "La sincronizzazione è in pausa su questo dispositivo: ricollegalo per riprendere")),
        _ => return Err(CoreError::new("not_linked", "Questo dispositivo non è collegato a nessun altro")),
    }
    if l.key_id.as_deref() != Some(key.id_hex().as_str()) {
        return Err(CoreError::new("wrong_key", "La chiave non è quella di questo gruppo"));
    }
    Ok(l)
}

// ---------- Blocchi in uscita ----------

pub(super) struct Outgoing {
    /// Numero progressivo del blocco di questo dispositivo sulla casella.
    pub n: i64,
    pub blob: Vec<u8>,
    /// Punto del registro a cui arriva il blocco: diventa il nuovo `out_cursor` quando la casella l'ha preso.
    pub cursor: i64,
    /// Il punto da cui è partito: se intanto è cambiato (c'è da rispedire tutto) non si avanza.
    pub since: i64,
    pub rows: i64,
    pub hello: bool,
    /// Il pacchetto da restituire che contiene: si toglie quando la casella l'ha preso.
    pub ret: Option<i64>,
}

/// Prima che il server cancelli `tables` per una revoca: sigilla per i dispositivi tutto ciò che vi ha scritto lui (cioè
/// l'IA), anche se forse l'hanno già, perché da qui non si sa. Nell'archivio restano solo pacchetti cifrati.
/// L'ultimo porta `settled`, le revoche eseguite: c'è anche quando non c'è nulla da restituire.
pub(super) fn seal_returns(conn: &Connection, key: &GroupKey, tables: &[&str], settled: &[String]) -> CoreResult<()> {
    let l = active(conn, key)?;
    let group = l.group.clone().unwrap_or_default();
    let me = device_id(conn)?;
    let all = specs(conn)?;
    let hide: Vec<&str> = all.iter().map(|s| s.name.as_str()).filter(|t| !tables.contains(t)).collect();
    let mut from = 0;
    loop {
        let mut pkt = export_by(conn, from, default_limit(), &hide, Some(&me))?;
        from = pkt["cursor"].as_i64().unwrap_or(0);
        let more = pkt["more"] == true;
        if more && pkt["rows"] == 0 && pkt["content"]["conflicts"].as_array().is_none_or(Vec::is_empty) {
            continue;
        }
        // Per chi riceve non è un passo del registro: né buchi né punto di scambio.
        pkt["since"] = json!(0);
        pkt["cursor"] = json!(0);
        pkt["kind"] = json!("return");
        if !more {
            pkt["settled"] = json!(settled);
        }
        let ctr: i64 = conn.query_row("UPDATE _sync_link SET seal_ctr = seal_ctr + 1 WHERE id = 1 RETURNING seal_ctr", [], |r| r.get(0))?;
        let blob = seal::seal(key, &group, ctr as u64, pkt.to_string().as_bytes())?;
        conn.execute("INSERT INTO _sync_return (blob, at) VALUES (?1, ?2)", (blob, now_label()))?;
        if !more {
            return Ok(());
        }
    }
}

/// Il prossimo blocco da mandare, o `None` se non c'è nulla di nuovo. Non cambia il punto di scambio:
/// quello avanza solo con `sent`, dopo che la casella ha confermato. Il contatore del nonce invece avanza
/// subito e non torna indietro, anche se l'invio fallisce.
pub(super) fn next_outgoing(conn: &Connection, key: &GroupKey, lim: Limit) -> CoreResult<Option<Outgoing>> {
    settle_with(conn, Some(key))?;
    let l = active(conn, key)?;
    let group = l.group.clone().unwrap_or_default();
    // Prima di tutto ciò che il server deve restituire. Il punto di scambio non si muove.
    if let Some((id, blob)) = conn.query_row("SELECT id, blob FROM _sync_return ORDER BY id LIMIT 1", [], |r| Ok((r.get(0)?, r.get(1)?))).optional()? {
        return Ok(Some(Outgoing { n: l.out_seq, blob, cursor: l.out_cursor, since: l.out_cursor, rows: 0, hello: false, ret: Some(id) }));
    }
    let mut from = l.out_cursor;
    let hide = withheld(conn)?;
    loop {
        let mut pkt = export_since(conn, from, lim, &hide)?;
        let cursor = pkt["cursor"].as_i64().unwrap_or(from);
        let rows = pkt["rows"].as_i64().unwrap_or(0);
        let nconf = pkt["content"]["conflicts"].as_array().map_or(0, Vec::len);
        let more = pkt["more"].as_bool().unwrap_or(false);
        if rows == 0 && nconf == 0 && !l.want_full {
            // Solo righe che restano qui (prova, base): si va avanti senza mandare nulla. Il punto di scambio NON
            // avanza: è ciò che gli altri hanno visto, e un blocco che partisse da più avanti sembrerebbe loro un buco
            // (chiederebbero di rimandare tutto).
            if more {
                from = cursor;
                continue;
            }
            return Ok(None);
        }
        pkt["since"] = json!(l.out_cursor);
        let hello = l.want_full;
        pkt["kind"] = json!(if hello { "hello" } else { "data" });
        pkt["resend"] = json!(hello);
        let ctr = l.seal_ctr + 1;
        conn.execute("UPDATE _sync_link SET seal_ctr = ?1 WHERE id = 1", [ctr])?;
        let blob = seal::seal(key, &group, ctr as u64, pkt.to_string().as_bytes())?;
        return Ok(Some(Outgoing { n: l.out_seq, blob, cursor, since: l.out_cursor, rows, hello, ret: None }));
    }
}

/// La casella ha preso il blocco `n`: il punto di scambio avanza.
pub(super) fn sent(conn: &Connection, n: i64, cursor: i64, since: i64, hello: bool) -> CoreResult<()> {
    conn.execute(
        "UPDATE _sync_link SET out_seq = MAX(out_seq, ?2), want_full = CASE WHEN ?3 AND out_cursor = ?5 THEN 0 ELSE want_full END,
         out_cursor = CASE WHEN out_cursor = ?5 THEN MAX(out_cursor, ?1) ELSE out_cursor END, last_sync_at = ?4 WHERE id = 1",
        (cursor, n + 1, hello, now_label(), since),
    )?;
    Ok(())
}

/// Il numero `n` è già occupato sulla casella (un invio precedente è arrivato ma non l'abbiamo saputo):
/// si passa al successivo. Il blocco orfano porta dati veri e si applica senza danni (è idempotente).
pub(super) fn skip_seq(conn: &Connection, n: i64) -> CoreResult<()> {
    conn.execute("UPDATE _sync_link SET out_seq = MAX(out_seq, ?1) WHERE id = 1", [n + 1])?;
    Ok(())
}

// ---------- Blocchi in entrata ----------

/// Nelle prove: un blocco senza il posto di chi lo manda.
#[cfg(test)]
pub(super) fn receive_block(conn: &Connection, key: &GroupKey, blob: &[u8], pos: Option<i64>) -> CoreResult<Value> {
    receive_from(conn, key, blob, pos, None)
}

/// Apre, controlla e applica un blocco ricevuto. `pos` è il numero d'arrivo sulla casella: dopo l'applicazione
/// diventa il punto da cui riprendere. Un blocco alterato, di un'altra chiave, di questo stesso dispositivo o con
/// l'orologio troppo avanti viene rifiutato e `pos` non avanza.
/// `slot` è il posto sulla casella da cui viene il blocco.
pub(super) fn receive_from(conn: &Connection, key: &GroupKey, blob: &[u8], pos: Option<i64>, slot: Option<&str>) -> CoreResult<Value> {
    let l = active(conn, key)?;
    let plain = seal::open(key, l.group.as_deref().unwrap_or(""), blob)?;
    let packet: Value = serde_json::from_slice(&plain).map_err(|_| CoreError::new("bad_block", "Contenuto del blocco non leggibile"))?;
    let sender = packet["device"].as_str().unwrap_or("");
    let report = apply(conn, &packet).inspect_err(|e| {
        if e.code == "clock_drift" {
            let _ = late(conn, sender, latest_ms(&packet).unwrap_or(0) - MAX_DRIFT_MS);
        }
    })?;
    // Lo stesso dispositivo ora ha l'ora giusta. Ciò che manca di suo si vede dal buco, qui sotto.
    conn.execute("DELETE FROM settings WHERE key = ?1 AND substr(value, 17) = ?2", (LATE, sender))?;
    let since = packet["since"].as_i64().unwrap_or(0);
    let cursor = packet["cursor"].as_i64().unwrap_or(0);
    let tx = conn.unchecked_transaction()?;
    let known: Option<i64> = conn.query_row("SELECT last_cursor FROM _sync_peers WHERE device = ?1", [sender], |r| r.get(0)).optional()?;
    // Buco: questo blocco parte da un punto che di quel dispositivo non ho mai visto (blocchi persi dalla casella):
    // chiedo di rimandare tutto. Lo stato è completo a ogni invio, quindi rimandare non fa danni.
    let gap = since > known.unwrap_or(0);
    conn.execute(
        "INSERT INTO _sync_peers (device, last_cursor, first_at, last_at, blocks, slot) VALUES (?1, ?2, ?3, ?3, 1, ?4)
         ON CONFLICT(device) DO UPDATE SET last_cursor = MAX(last_cursor, ?2), last_at = ?3, blocks = blocks + 1, slot = COALESCE(?4, slot)",
        (sender, cursor, now_label(), slot),
    )?;
    if gap {
        conn.execute("UPDATE _sync_link SET want_full = 1 WHERE id = 1", [])?;
    }
    if packet["resend"] == true {
        // L'altro dispositivo chiede tutto da capo (nuovo, azzerato, con un buco): si riparte dall'inizio del registro.
        conn.execute("UPDATE _sync_link SET out_cursor = 0 WHERE id = 1", [])?;
    }
    if let Some(p) = pos {
        conn.execute("UPDATE _sync_link SET in_pos = MAX(in_pos, ?1) WHERE id = 1", [p])?;
    }
    conn.execute("UPDATE _sync_link SET last_sync_at = ?1 WHERE id = 1", [now_label()])?;
    // Nel giro di rete lo decide la fine del giro: un blocco buono non copre l'avviso di uno scartato poco prima.
    if pos.is_none() {
        clear_error(conn)?;
    }
    if packet["settled"].is_array() {
        conn.execute("UPDATE _sync_link SET settled = ?1 WHERE id = 1", [packet["settled"].to_string()])?;
    }
    tx.commit()?;
    settle_with(conn, Some(key))?;
    let mut out = report;
    out["gap"] = json!(gap);
    out["resend_requested"] = json!(packet["resend"] == true);
    Ok(out)
}

/// Blocco scartato perché chi l'ha scritto ha la data avanti: `<da quando si potrà accettare> <dispositivo>`.
/// Resta su questo dispositivo. Non si chiede subito di rimandare: tornerebbe con la stessa ora, a ogni giro.
const LATE: &str = "sync.late";

fn late(conn: &Connection, sender: &str, from_ms: i64) -> CoreResult<()> {
    let sender = if valid_device(sender) { sender } else { "" };
    conn.execute(
        "INSERT INTO settings (key, value) VALUES (?1, ?2) ON CONFLICT(key) DO UPDATE SET value = MIN(value, excluded.value)",
        (LATE, format!("{from_ms:015} {sender}")),
    )?;
    Ok(())
}

/// L'ora dell'altro è passata, o quella sbagliata era la nostra ed è stata corretta: adesso si chiede di rimandare.
pub(super) fn settle_late(conn: &Connection) -> CoreResult<()> {
    if conn.execute("DELETE FROM settings WHERE key = ?1 AND value < ?2", (LATE, format!("{:015}", now_ms())))? > 0 {
        conn.execute("UPDATE _sync_link SET want_full = 1 WHERE id = 1", [])?;
    }
    Ok(())
}

/// L'avviso sulla data dell'altro dispositivo resta finché quella non è a posto.
pub(super) fn clear_error(conn: &Connection) -> CoreResult<()> {
    conn.execute("UPDATE _sync_link SET last_error = NULL, last_error_code = NULL WHERE id = 1 AND last_error IS NOT NULL AND NOT EXISTS (SELECT 1 FROM settings WHERE key = ?1)", [LATE])?;
    Ok(())
}

/// Da quando lo scambio non riesce, in ms: resta il primo momento, anche se l'errore cambia. Solo su questo dispositivo.
const STOPPED: &str = "sync.stopped_since";

/// Un giro è arrivato in fondo.
pub(super) fn moving(conn: &Connection) -> CoreResult<()> {
    conn.execute("DELETE FROM settings WHERE key = ?1", [STOPPED])?;
    Ok(())
}

/// Segna l'ultimo errore di scambio (per l'interfaccia). Non contiene mai chiavi né token.
pub(super) fn note_error(conn: &Connection, e: &CoreError) {
    let _ = conn.execute("INSERT OR IGNORE INTO settings (key, value) VALUES (?1, ?2)", (STOPPED, now_ms().to_string()));
    let _ = conn.execute("UPDATE _sync_link SET last_error = ?1, last_error_code = ?2 WHERE id = 1", (&e.message, &e.code));
}

// ---------- Collegamento ----------

pub(super) fn clean_relay(url: &str) -> CoreResult<String> {
    let u = url.trim().trim_end_matches('/');
    let rest = u.strip_prefix("https://").or_else(|| u.strip_prefix("http://")).ok_or_else(|| CoreError::new("invalid_relay", "L'indirizzo deve cominciare con https:// o http://"))?;
    if rest.is_empty() || rest.contains('/') || rest.contains(char::is_whitespace) {
        return Err(CoreError::new("invalid_relay", "Indirizzo della casella non valido (esempio: http://100.64.0.1:7077)"));
    }
    if u.starts_with("http://") && !near(rest) {
        return Err(CoreError::new("invalid_relay", "Su internet l'indirizzo deve cominciare con https://: in http il codice d'accesso viaggerebbe in chiaro"));
    }
    Ok(u.to_string())
}

/// Casa, Tailscale o questo stesso dispositivo: lì `http` basta (i blocchi sono già cifrati).
pub(super) fn near(host: &str) -> bool {
    let host = host.rsplit_once(':').filter(|(h, _)| !h.contains(':') || h.ends_with(']')).map_or(host, |(h, _)| h).trim_matches(['[', ']']);
    match host.parse::<std::net::IpAddr>() {
        Ok(std::net::IpAddr::V4(ip)) => ip.is_loopback() || ip.is_private() || ip.is_link_local() || (ip.octets()[0] == 100 && (64..128).contains(&ip.octets()[1])),
        Ok(std::net::IpAddr::V6(ip)) => ip.is_loopback() || (ip.segments()[0] & 0xfe00) == 0xfc00 || (ip.segments()[0] & 0xffc0) == 0xfe80,
        // Un numero («134744072», «0x8080808») per il sistema è un indirizzo di internet, non un nome.
        Err(_) if host.starts_with("0x") || host.bytes().all(|b| b.is_ascii_digit()) => false,
        // Un nome senza punti («homeserver») o della rete di casa o di Tailscale.
        Err(_) => !host.contains('.') || host.ends_with(".local") || host.ends_with(".ts.net"),
    }
}

/// Chi ha fatto il codice con cui ci si è collegati: nome e, se lo è, «copia di prova». Solo su questo dispositivo.
const PEER_NAME: &str = "sync.peer_name";
const PEER_TRIAL: &str = "sync.peer_trial";

/// Ciò che vale per un collegamento solo: con uno nuovo, o senza, si dimentica.
fn forget_link(conn: &Connection) -> CoreResult<()> {
    conn.execute("DELETE FROM settings WHERE key IN (?1, ?2, ?3, ?4)", (STOPPED, PEER_NAME, PEER_TRIAL, net::NEW_ACCESS))?;
    Ok(())
}

/// Un nome da mostrare: una riga sola e corta, chiunque l'abbia scritto.
fn short_name(v: &Value) -> Option<String> {
    let t: String = v.as_str()?.chars().map(|c| if c.is_control() { ' ' } else { c }).collect();
    let t: String = t.split_whitespace().collect::<Vec<_>>().join(" ").chars().take(40).collect();
    Some(t).filter(|t| !t.is_empty())
}

/// `link {key, group, relay, slot, peer_name?, peer_trial?}`.
fn link_cmd(conn: &Connection, args: &Value) -> CoreResult<Value> {
    let key = key_arg(args)?;
    let group = crate::store::s(args, "group")?.to_string();
    let relay = clean_relay(crate::store::s(args, "relay")?)?;
    let slot = crate::store::s(args, "slot")?.to_string();
    if group.is_empty() || slot.is_empty() {
        return Err(CoreError::arg("group"));
    }
    let cur = load(conn)?;
    if cur.state == "linked" {
        return Err(CoreError::new("already_linked", "Questo dispositivo è già collegato: scollegalo prima"));
    }
    conn.execute(
        "UPDATE _sync_link SET state = 'linked', group_id = ?1, relay = ?2, slot = ?3, key_id = ?4, paused_reason = NULL,
         out_cursor = 0, out_seq = 0, in_pos = 0, want_full = 1, linked_at = ?5, last_error = NULL, last_error_code = NULL WHERE id = 1",
        (&group, &relay, &slot, key.id_hex(), now_label()),
    )?;
    conn.execute_batch("DELETE FROM _sync_peers; DELETE FROM _sync_return; UPDATE _sync_link SET settled = NULL;")?;
    super::forget_erase(conn)?;
    forget_link(conn)?;
    for (key, value) in [(PEER_NAME, short_name(&args["peer_name"])), (PEER_TRIAL, (args["peer_trial"] == true).then(|| "true".into()))] {
        if let Some(v) = value {
            conn.execute("INSERT INTO settings (key, value) VALUES (?1, ?2)", (key, v))?;
        }
    }
    Ok(json!({ "linked": true, "summary": summary(conn)? }))
}

pub(super) fn unlink(conn: &Connection) -> CoreResult<Value> {
    conn.execute(
        "UPDATE _sync_link SET state = 'unlinked', group_id = NULL, relay = NULL, slot = NULL, key_id = NULL, paused_reason = NULL,
         out_cursor = 0, out_seq = 0, in_pos = 0, want_full = 0, linked_at = NULL, last_error = NULL, last_error_code = NULL WHERE id = 1",
        [],
    )?;
    conn.execute_batch("DELETE FROM _sync_peers; DELETE FROM _sync_return; UPDATE _sync_link SET settled = NULL;")?;
    super::forget_erase(conn)?;
    forget_link(conn)?;
    Ok(json!({ "unlinked": true }))
}

/// Ricollegamento esplicito dopo una pausa: si riparte da zero e si chiede all'altro dispositivo di rimandare tutto.
fn resume(conn: &Connection, args: &Value) -> CoreResult<Value> {
    let key = key_arg(args)?;
    let l = load(conn)?;
    if l.state != "paused" {
        return Err(CoreError::new("not_paused", "La sincronizzazione non è in pausa"));
    }
    if l.key_id.as_deref() != Some(key.id_hex().as_str()) {
        return Err(CoreError::new("wrong_key", "La chiave non è quella di questo gruppo"));
    }
    moving(conn)?;
    conn.execute(
        "UPDATE _sync_link SET state = 'linked', paused_reason = NULL, out_cursor = 0, in_pos = 0, want_full = 1,
         linked_at = ?1, last_error = NULL, last_error_code = NULL WHERE id = 1",
        [now_label()],
    )?;
    Ok(json!({ "resumed": true, "summary": summary(conn)? }))
}

/// Dopo l'azzeramento o il caricamento dei dati di prova: il dispositivo, se era collegato, va in pausa.
fn pause_if_linked(conn: &Connection, why: &str) -> CoreResult<()> {
    conn.execute(
        "UPDATE _sync_link SET state = 'paused', paused_reason = ?1, out_cursor = 0, out_seq = 0, in_pos = 0, want_full = 0,
         last_error = NULL, last_error_code = NULL WHERE id = 1 AND state IN ('linked', 'paused')",
        [why],
    )?;
    Ok(())
}

/// `system.reset_all` e `system.load_demo`: cancella senza lasciare righe né lapidi che escano, svuota il registro,
/// dà al dispositivo un id nuovo (le righe di prima, scritte con l'id vecchio, non gli appartengono più: se
/// l'altro dispositivo le rimanda al ricollegamento tornano come righe di un altro) e lo mette in pausa.
pub(crate) fn wipe_local(conn: &Connection, why: &str) -> CoreResult<()> {
    switched_off(conn, || {
        let tx = conn;
        crate::store::clear(tx)?;
        tx.execute_batch(
            "DELETE FROM _sync_log; DELETE FROM _sync_tomb; DELETE FROM _sync_parts; DELETE FROM _sync_seen; DELETE FROM _sync_conflicts;
             DELETE FROM _sync_pending; DELETE FROM _sync_peers; DELETE FROM _sync_local; DELETE FROM _sync_removed;",
        )?;
        new_device(tx)?;
        pause_if_linked(tx, why)
    })
}

/// Dopo il caricamento dei dati di prova: tutte le righe presenti restano su questo dispositivo, per sempre.
pub(crate) fn mark_demo(conn: &Connection) -> CoreResult<()> {
    let tx = conn.unchecked_transaction()?;
    for s in specs(conn)? {
        let filt = s.filter_sql("t").unwrap_or_else(|| "1".into());
        tx.execute(
            &format!("INSERT OR IGNORE INTO _sync_local (tbl, gid) SELECT '{}', gid FROM {} AS t WHERE gid IS NOT NULL AND hlc IS NOT NULL AND ({filt})", s.name, s.name),
            [],
        )?;
    }
    tx.commit()?;
    Ok(())
}

// ---------- Riepilogo, stato ----------

/// Quanto c'è su questo dispositivo, da far vedere prima del primo scambio.
pub(super) fn summary(conn: &Connection) -> CoreResult<Value> {
    let mut tables = Map::new();
    let (mut total, mut local, mut own) = (0i64, 0i64, 0i64);
    for s in specs(conn)? {
        let filt = s.filter_sql("t").unwrap_or_else(|| "1".into());
        let n: i64 = conn.query_row(
            &format!("SELECT COUNT(*) FROM {} AS t WHERE hlc IS NOT NULL AND ({filt}) AND gid NOT IN (SELECT gid FROM _sync_local WHERE tbl = '{}')", s.name, s.name),
            [],
            |r| r.get(0),
        )?;
        let loc: i64 = conn.query_row(&format!("SELECT COUNT(*) FROM {} AS t WHERE gid IN (SELECT gid FROM _sync_local WHERE tbl = '{}')", s.name, s.name), [], |r| r.get(0))?;
        if n > 0 {
            tables.insert(s.name.clone(), json!(n));
        }
        total += n;
        local += loc;
        // Preferenze e scelte sui permessi ci sono anche in un'app appena aperta: non sono dati della persona.
        if !["settings", "privacy_choices"].contains(&s.name.as_str()) {
            own += n;
        }
    }
    Ok(json!({
        "tables": tables, "total": total, "own": own, "local_only": local, "demo_present": local > 0,
        "conflicts_open": conn.query_row("SELECT COUNT(*) FROM _sync_conflicts WHERE restored_at IS NULL", [], |r| r.get::<_, i64>(0))?,
    }))
}

/// Le voci scritte qui che partiranno al prossimo scambio, e da quando aspetta la più vecchia (ms). Fuori quelle che restano qui (di
/// prova, solo di questo dispositivo), quelle ferme per un permesso (`held` le dice a parte) e quelle di altri, solo di passaggio.
fn outgoing(conn: &Connection) -> CoreResult<Value> {
    let hide = withheld(conn)?;
    let known: HashSet<String> = specs(conn)?.into_iter().map(|s| s.name).collect();
    let list = rows(
        conn,
        "SELECT g.tbl, g.gid, MIN(g.hlc) AS hlc FROM _sync_log g WHERE g.seq > (SELECT out_cursor FROM _sync_link WHERE id = 1) AND g.origin = ?1
           AND NOT EXISTS (SELECT 1 FROM _sync_local l WHERE l.tbl = g.tbl AND l.gid = g.gid) GROUP BY g.tbl, g.gid",
        [device_id(conn)?],
    )?;
    let (mut count, mut oldest) = (0i64, i64::MAX);
    for r in list.iter().filter(|r| known.contains(r["tbl"].as_str().unwrap_or("")) && !hide.contains(&r["tbl"].as_str().unwrap_or("")) && !device_only(r)) {
        count += 1;
        oldest = oldest.min(r["hlc"].as_str().and_then(parse_hlc).map_or(i64::MAX, |h| h.0));
    }
    if count == 0 {
        return Ok(json!({ "count": 0, "since": null }));
    }
    // Quando c'è da rimandare tutto si rimandano anche voci vecchie: non aspettano da anni, ma dall'ultimo scambio.
    let (linked, last): (Option<String>, Option<String>) = conn.query_row("SELECT linked_at, last_sync_at FROM _sync_link WHERE id = 1", [], |r| Ok((r.get(0)?, r.get(1)?)))?;
    let from = [linked, last].iter().flatten().filter_map(|t| label_ms(t)).max().unwrap_or(0);
    Ok(json!({ "count": count, "since": oldest.max(from).min(now_ms()) }))
}

/// Un'ora di `now_label` in ms.
fn label_ms(t: &str) -> Option<i64> {
    use chrono::TimeZone;
    let t = chrono::NaiveDateTime::parse_from_str(t, "%Y-%m-%dT%H:%M:%S").ok()?;
    chrono::Local.from_local_datetime(&t).earliest().map(|t| t.timestamp_millis())
}

pub(super) fn link_status(conn: &Connection) -> CoreResult<Value> {
    let r = crate::store::row(conn, "SELECT state, group_id, relay, slot, key_id, paused_reason, linked_at, last_sync_at, last_error, last_error_code, want_full, erase FROM _sync_link WHERE id = 1", [], "collegamento")?;
    let peers = rows(conn, "SELECT device, last_cursor, blocks, first_at, last_at, slot FROM _sync_peers ORDER BY first_at", [])?;
    let log: i64 = conn.query_row("SELECT COALESCE(MAX(seq), 0) FROM _sync_log", [], |r| r.get(0))?;
    let out: i64 = conn.query_row("SELECT out_cursor FROM _sync_link WHERE id = 1", [], |r| r.get(0))?;
    let mut v = r;
    v["peers"] = json!(peers);
    v["phone"] = json!(super::phone_linked(conn)?);
    // Voci del registro non ancora spedite (anche quelle che restano qui: serve solo come indicatore).
    let back: i64 = conn.query_row("SELECT COUNT(*) FROM _sync_return", [], |r| r.get(0))?;
    v["to_send"] = json!((log - out).max(0) + back);
    // Righe ricevute che aspettano qualcosa che qui manca: finché aspettano non si vedono.
    v["waiting"] = json!(conn.query_row("SELECT COUNT(*) FROM _sync_pending", [], |r| r.get::<_, i64>(0))?);
    let linked = v["state"] == "linked";
    v["held"] = if linked { json!(super::held(conn)?) } else { json!([]) };
    v["outgoing"] = if linked { outgoing(conn)? } else { json!({ "count": 0, "since": null }) };
    // Il codice nuovo che nessuno ha ancora usato (`net::new_access`).
    v["new_access"] = if linked { net::access(conn, &json!({}))? } else { Value::Null };
    let pref = |k: &str| conn.query_row("SELECT value FROM settings WHERE key = ?1", [k], |r| r.get::<_, String>(0)).optional();
    v["stopped_since"] = json!(pref(STOPPED)?.and_then(|t| t.parse::<i64>().ok()));
    v["peer_name"] = json!(pref(PEER_NAME)?);
    v["peer_trial"] = json!(pref(PEER_TRIAL)?.is_some());
    Ok(v)
}

// ---------- Abbinamento ----------

const CODE_PREFIX: &str = "WCSYNC1.";

/// `{key, group, relay, slot?, token?, name?, trial?, own?}` → testo da mostrare (o da mettere in un QR). `name` è il nome di questo
/// dispositivo, `trial` se è una copia di prova, `own` quante voci ha: stanno solo nel codice, la casella non li vede. Un'app di
/// prima li ignora; un codice di prima non li ha.
fn pairing_make(args: &Value) -> CoreResult<Value> {
    let key = key_arg(args)?;
    let relay = clean_relay(crate::store::s(args, "relay")?)?;
    let group = crate::store::s(args, "group")?;
    let mut body = json!({ "v": 1, "k": key.encode(), "g": group, "r": relay, "s": args["slot"], "t": args["token"] });
    if let Some(n) = short_name(&args["name"]) {
        body["n"] = json!(n);
    }
    if let Some(p) = args["trial"].as_bool() {
        body["p"] = json!(p);
    }
    if let Some(c) = args["own"].as_i64() {
        body["c"] = json!(c);
    }
    Ok(json!({ "code": format!("{CODE_PREFIX}{}", B64.encode(body.to_string())) }))
}

fn pairing_parse(args: &Value) -> CoreResult<Value> {
    let code = crate::store::s(args, "code")?.trim();
    let bad = || CoreError::new("invalid_code", "Codice di abbinamento non valido");
    let raw = B64.decode(code.strip_prefix(CODE_PREFIX).ok_or_else(bad)?).map_err(|_| bad())?;
    let v: Value = serde_json::from_slice(&raw).map_err(|_| bad())?;
    if v["v"] != 1 {
        return Err(CoreError::new("invalid_code", "Codice di una versione di WellCraft che questa app non conosce: aggiornala"));
    }
    GroupKey::parse(v["k"].as_str().ok_or_else(bad)?)?;
    let relay = clean_relay(v["r"].as_str().ok_or_else(bad)?)?;
    Ok(json!({ "key": v["k"], "group": v["g"], "relay": relay, "slot": v["s"], "token": v["t"],
        "name": short_name(&v["n"]), "trial": v["p"].as_bool(), "own": v["c"].as_i64().filter(|c| *c >= 0) }))
}

const INVITE_PREFIX: &str = "WCINVITO1.";

/// Invito a una casella su internet (`scripts/server/persona.sh`): indirizzo e token del proprietario, senza chiave.
/// La chiave la crea il dispositivo di chi lo riceve, quindi chi ha fatto l'invito non può leggere i dati. Solo https.
fn invite_parse(args: &Value) -> CoreResult<Value> {
    let bad = || CoreError::new("invalid_code", "Invito non valido");
    let raw = B64.decode(crate::store::s(args, "code")?.trim().strip_prefix(INVITE_PREFIX).ok_or_else(bad)?).map_err(|_| bad())?;
    let v: Value = serde_json::from_slice(&raw).map_err(|_| bad())?;
    let token = v["t"].as_str().filter(|t| t.len() == 64 && t.bytes().all(|b| b.is_ascii_hexdigit())).ok_or_else(bad)?;
    let relay = clean_relay(v["r"].as_str().ok_or_else(bad)?)?;
    if v["v"] != 1 || !relay.starts_with("https://") {
        return Err(bad());
    }
    Ok(json!({ "relay": relay, "token": token }))
}

pub(super) fn handle_link(conn: &Connection, cmd: &str, args: &Value) -> Option<CoreResult<Value>> {
    Some(match cmd {
        "make_key" => (|| {
            let mut g = [0u8; 8];
            getrandom::getrandom(&mut g).map_err(|e| CoreError::new("random", e.to_string()))?;
            Ok(json!({ "key": GroupKey::generate()?.encode(), "group": g.iter().map(|b| format!("{b:02x}")).collect::<String>() }))
        })(),
        "pairing.make" => pairing_make(args),
        "pairing.parse" => pairing_parse(args),
        "invite.parse" => invite_parse(args),
        "link" => link_cmd(conn, args),
        "unlink" => unlink(conn),
        "resume" => resume(conn, args),
        "summary" => summary(conn),
        _ => return None,
    })
}

pub(super) fn default_limit() -> Limit {
    Limit { rows: BLOCK_ROWS, bytes: BLOCK_BYTES }
}
