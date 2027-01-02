//! Sincronizzazione fra archivi (fase S0): il nucleo sa produrre e applicare pacchetti di modifiche,
//! senza sapere come viaggiano. Niente rete, niente cifratura (il formato la prevede, vedi `Packet`).
//!
//! Come funziona, in breve:
//! - Ogni riga sincronizzabile ha tre colonne in più: `gid` (id globale: UUID, oppure la chiave naturale
//!   per le tabelle senza `id`), `hlc` (orologio ibrido: «millisecondi.contatore.dispositivo», si confronta
//!   come testo) e `origin` (il dispositivo che ha scritto quella versione). Gli id numerici locali restano
//!   com'erano: i riferimenti fra tabelle viaggiano come `gid` e si ritraducono a destinazione.
//! - **Trigger SQLite**, installati da `install` a ogni apertura, stampano `gid/hlc/origin` e riempiono il
//!   registro `_sync_log` a ogni INSERT/UPDATE/DELETE. Così ogni comando del nucleo, quelli di oggi e quelli
//!   che arriveranno, lascia una modifica senza toccarlo. La cancellazione lascia una lapide (`_sync_tomb`).
//! - Un pacchetto porta lo **stato attuale** delle righe toccate dopo un punto del registro (`since`):
//!   «put» con la riga o «del» con la lapide. Applicarlo è idempotente.
//! - **Conflitti** per riga: vince l'orologio più alto. La versione perdente finisce in `_sync_conflicts`
//!   e si recupera con `sync.conflicts.restore`. C'è conflitto solo se chi ha scritto non conosceva
//!   la versione dell'altro (vettore `seen`); una modifica che discende dall'altra la sostituisce e basta.
//! - Nel programma struttura e carico sono due parti della stessa riga, unite invece di scelte (`PARTS`).
//! - Cataloghi di sola lettura (esercizi di base) e impostazioni proprie del dispositivo non si sincronizzano.
//!
//! Comandi (nascosti all'MCP, `WITHHELD`): `sync.export_since`, `sync.apply`, `sync.conflicts.list`,
//! `sync.conflicts.restore`, `sync.status`, `sync.digest`, e da S1 i comandi di collegamento, sigillo e
//! scambio in `sync/link.rs`, `sync/seal.rs`, `sync/net.rs`.
//!
//! **Azzeramento e dati di prova (S1).** `system.reset_all` e `system.load_demo` non lasciano né righe né
//! lapidi che escano: scrivono con i trigger spenti, svuotano registro e tabelle di servizio, danno al
//! dispositivo un id nuovo e lo mettono in pausa (`paused`). I dati di prova restano segnati in `_sync_local`:
//! non vengono mai esportati, nemmeno se modificati o cancellati a mano, e chi dipende da loro resta qui.
//! `system.import_all` e l'importazione CSV sono scritture normali e viaggiano.

mod copy;
mod link;
mod net;
mod proofs;
mod removed;
pub mod undo;
pub(crate) use link::{mark_demo, wipe_local};
pub use net::{copy_global, host_stop, new_access_global, run_global, run_with};
pub use proofs::send as send_proofs;
pub(crate) mod seal;

use crate::store::{rows, to_sql};
use crate::{dispatch, Area, CoreError, CoreResult, AREAS};
use rusqlite::types::Value as Sql;
use rusqlite::{Connection, OptionalExtension};
use serde_json::{json, Map, Value};
use std::collections::{BTreeMap, HashMap, HashSet};

/// Versione del formato dei pacchetti e delle tabelle di servizio.
pub const FORMAT_VERSION: i64 = 1;

macro_rules! uuid_sql {
    () => {
        "lower(hex(randomblob(4))||'-'||hex(randomblob(2))||'-4'||substr(hex(randomblob(2)),2)||'-'||substr('89ab',abs(random())%4+1,1)||substr(hex(randomblob(2)),2)||'-'||hex(randomblob(6)))"
    };
}
macro_rules! now_sql {
    () => {
        "CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)"
    };
}

pub const AREA: Area = Area {
    name: "sync",
    migrations: &[concat!(
        "CREATE TABLE _sync_clock (id INTEGER PRIMARY KEY CHECK (id = 1), ms INTEGER NOT NULL, ctr INTEGER NOT NULL,
            device TEXT NOT NULL, applying INTEGER NOT NULL DEFAULT 0);
         INSERT INTO _sync_clock (id, ms, ctr, device) VALUES (1, 0, 0, ",
        uuid_sql!(),
        ");
         CREATE TABLE _sync_log (seq INTEGER PRIMARY KEY AUTOINCREMENT, tbl TEXT NOT NULL, gid TEXT NOT NULL,
            op TEXT NOT NULL, hlc TEXT NOT NULL, origin TEXT NOT NULL);
         CREATE INDEX _sync_log_gid ON _sync_log(tbl, gid);
         CREATE TABLE _sync_tomb (tbl TEXT NOT NULL, gid TEXT NOT NULL, hlc TEXT NOT NULL, origin TEXT NOT NULL,
            PRIMARY KEY (tbl, gid));
         CREATE TABLE _sync_seen (origin TEXT PRIMARY KEY, hlc TEXT NOT NULL);
         CREATE TABLE _sync_conflicts (id INTEGER PRIMARY KEY, ckey TEXT NOT NULL UNIQUE, tbl TEXT NOT NULL, gid TEXT NOT NULL, kind TEXT NOT NULL,
            detected_at TEXT NOT NULL, loser_op TEXT NOT NULL, loser_hlc TEXT, loser_origin TEXT, loser_row TEXT,
            winner_hlc TEXT, winner_origin TEXT, note TEXT, restored_at TEXT);
         CREATE INDEX _sync_conflicts_gid ON _sync_conflicts(tbl, gid);
         CREATE TABLE _sync_pending (id INTEGER PRIMARY KEY, tbl TEXT NOT NULL, gid TEXT NOT NULL, change TEXT NOT NULL,
            reason TEXT NOT NULL, at TEXT NOT NULL);"
    ),
    // S1: collegamento, punti di scambio per dispositivo, righe che restano solo qui. La chiave NON è qui.
    "CREATE TABLE _sync_link (id INTEGER PRIMARY KEY CHECK (id = 1), state TEXT NOT NULL DEFAULT 'unlinked',
        group_id TEXT, relay TEXT, slot TEXT, key_id TEXT, paused_reason TEXT,
        out_cursor INTEGER NOT NULL DEFAULT 0, out_seq INTEGER NOT NULL DEFAULT 0, in_pos INTEGER NOT NULL DEFAULT 0,
        seal_ctr INTEGER NOT NULL DEFAULT 0, want_full INTEGER NOT NULL DEFAULT 0,
        linked_at TEXT, last_sync_at TEXT, last_error TEXT, last_error_code TEXT);
     INSERT INTO _sync_link (id) VALUES (1);
     CREATE TABLE _sync_peers (device TEXT PRIMARY KEY, last_cursor INTEGER NOT NULL DEFAULT 0, last_block INTEGER NOT NULL DEFAULT -1,
        first_at TEXT, last_at TEXT, blocks INTEGER NOT NULL DEFAULT 0);
     CREATE TABLE _sync_local (tbl TEXT NOT NULL, gid TEXT NOT NULL, PRIMARY KEY (tbl, gid));",
    // Versione con `program_targets`: prima di aggiornarsi questo dispositivo scartava le righe di quella tabella.
    // Chiede una volta agli altri di rimandare tutto (ciò che c'è già non cambia).
    "UPDATE _sync_link SET want_full = 1 WHERE state = 'linked';",
    // Gli orologi delle due parti di una riga (vedi `PARTS`): `rest` è la struttura, `own` la colonna a sé.
    "CREATE TABLE _sync_parts (tbl TEXT NOT NULL, gid TEXT NOT NULL, rest TEXT NOT NULL, own TEXT NOT NULL, PRIMARY KEY (tbl, gid));",
    // Consenso a Salute sul server: se qui si stava già spedendo, l'ultima revoca già eseguita, blocchi da togliere
    // dalla casella (1 i propri, 2 tutti). E si chiede di rimandare tutto: la versione di prima scartava `trash` e `privacy_choices`.
    "ALTER TABLE _sync_link ADD COLUMN health_on INTEGER NOT NULL DEFAULT 0;
     ALTER TABLE _sync_link ADD COLUMN revoke_seen TEXT;
     ALTER TABLE _sync_link ADD COLUMN erase INTEGER NOT NULL DEFAULT 0;
     UPDATE _sync_link SET want_full = 1 WHERE state = 'linked';",
    // Consenso a pasti e allenamenti sul server: se si stava già spedendo.
    "ALTER TABLE _sync_link ADD COLUMN daily_on INTEGER NOT NULL DEFAULT 0;",
    // E l'ultima sua revoca già eseguita, come `revoke_seen` per Salute.
    "ALTER TABLE _sync_link ADD COLUMN daily_seen TEXT;",
    // Sul server: pacchetti già sigillati da restituire dopo una revoca. Sui dispositivi: le revoche che il
    // server ha finito di eseguire.
    "CREATE TABLE _sync_return (id INTEGER PRIMARY KEY, blob BLOB NOT NULL, at TEXT NOT NULL);
     ALTER TABLE _sync_link ADD COLUMN settled TEXT;",
    // «Cancella su tutti i dispositivi»: l'orologio dell'ultima cancellazione già eseguita qui. Ciò che è più vecchio non rientra.
    "ALTER TABLE _sync_link ADD COLUMN erase_cut TEXT;",
    // Psiche: le versioni precedenti scartavano le tabelle mind_*; chiedi una volta di rimandare tutto.
    "UPDATE _sync_link SET want_full = 1 WHERE state = 'linked';",
    // I sì dati o confermati su questo dispositivo: un permesso o un «cancella tutto» arrivato da fuori non basta. Le scelte che
    // c'erano già valgono come prima: le segna `install`, quando la tabella ha i suoi id globali.
    "CREATE TABLE IF NOT EXISTS _sync_given (gid TEXT PRIMARY KEY);
     CREATE TABLE IF NOT EXISTS _sync_refused (gid TEXT PRIMARY KEY);
     ALTER TABLE _sync_link ADD COLUMN given_ready INTEGER NOT NULL DEFAULT 0;",
    // Copia, solo qui, delle voci eliminate in blocco da un altro dispositivo. `back`: già rimessa, resta il conto.
    "CREATE TABLE IF NOT EXISTS _sync_removed (tbl TEXT NOT NULL, gid TEXT NOT NULL, day TEXT NOT NULL, at TEXT NOT NULL, row TEXT NOT NULL,
     back INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (tbl, gid));",
    // Note veloci: le versioni precedenti scartavano `quick_notes`; chiedi una volta di rimandare tutto.
    "UPDATE _sync_link SET want_full = 1 WHERE state = 'linked';",
    // Il Diario ha un consenso suo. Le revoche di «Salute e Diario» già eseguite lo erano anche per lui.
    "ALTER TABLE _sync_link ADD COLUMN mind_on INTEGER NOT NULL DEFAULT 0;
     ALTER TABLE _sync_link ADD COLUMN mind_seen TEXT;
     UPDATE _sync_link SET mind_seen = revoke_seen;",
    // Documenti di area ed esami: le versioni precedenti scartavano `area_docs` e `lab_results`; chiedi una volta di rimandare tutto.
    "UPDATE _sync_link SET want_full = 1 WHERE state = 'linked';",
    // Programmi di cardio e mobilità, e i giorni delle schede: le versioni precedenti li scartavano; chiedi una volta di rimandare tutto.
    "UPDATE _sync_link SET want_full = 1 WHERE state = 'linked';",
    // Le cinque funzioni dei registri (`wc329.sql`): le versioni precedenti scartavano quelle tabelle; chiedi una volta di rimandare tutto.
    "UPDATE _sync_link SET want_full = 1 WHERE state = 'linked';",
    // Il posto sulla casella di ogni dispositivo sentito: serve a sapere se c'è un telefono (`phone_linked`). Di quelli già
    // collegati non si sa: un computer chiede una volta di rimandare tutto, e la risposta lo dice.
    "ALTER TABLE _sync_peers ADD COLUMN slot TEXT;
     UPDATE _sync_link SET want_full = 1 WHERE state = 'linked' AND COALESCE(slot, '') <> 'iphone' AND COALESCE(slot, '') NOT LIKE 'iphone-%';"],
    tables: &[],
    handle,
    summary: |_, _| Ok(Value::Null),
    seed_demo: |_| Ok(()),
};

/// Vero se fra i dispositivi collegati c'è un telefono. Ogni telefono, anche Android, sta nel posto «iphone» (o «iphone-2»…), perché
/// è il nome che ogni computer dà al posto che crea per lui; i computer stanno in «mac», l'IA in «server». Conta chi ha già
/// mandato qualcosa: un codice non ancora usato non è un telefono. Di chi non si conosce il posto si pensa che lo sia.
pub(crate) fn phone_linked(conn: &Connection) -> CoreResult<bool> {
    Ok(conn.query_row(
        "SELECT EXISTS (SELECT 1 FROM _sync_peers, _sync_link WHERE state <> 'unlinked'
         AND (_sync_peers.slot IS NULL OR _sync_peers.slot = 'iphone' OR _sync_peers.slot LIKE 'iphone-%'))",
        [],
        |r| r.get(0),
    )?)
}

/// Vero se fra i dispositivi collegati c'è un altro computer. Senza un telefono suonano tutti e due, e la schermata lo dice.
pub(crate) fn computer_linked(conn: &Connection) -> CoreResult<bool> {
    Ok(conn.query_row(
        "SELECT EXISTS (SELECT 1 FROM _sync_peers, _sync_link WHERE state <> 'unlinked' AND (_sync_peers.slot = 'mac' OR _sync_peers.slot LIKE 'mac-%'))",
        [],
        |r| r.get(0),
    )?)
}

// ---------- Che cosa si sincronizza ----------

/// Tabelle che restano solo su questo dispositivo.
// `diary_rewrites`: fotografie di giornate riscritte, con id locali dentro il JSON. Su un altro
// dispositivo quegli id indicherebbero altre voci: l'annullamento vale dove la riscrittura è avvenuta.
// Nell'esportazione intera invece viaggia (store::export_all), perché lì gli id restano gli stessi.
// `doc_queue`: documenti in arrivo, non ancora controllati. I loro file stanno solo qui.
const EXCLUDED: &[&str] = &["mcp_log", "diary_rewrites", "doc_queue"];

/// Dati del corpo: seguono il consenso di Salute ma stanno anche nell'app dell'App Store.
const BODY_TABLES: [&str; 4] = ["body_metrics", "steps", "weight_goals", "progress_photos"];

/// Salute e dati del corpo: ciò che un dispositivo con `sync.without_health` (il server dell'IA) non conserva.
pub fn sensitive_tables() -> Vec<&'static str> {
    // Salute e Psiche: dati sensibili, mai sotto il consenso pasti/allenamenti.
    let mut out: Vec<&'static str> = AREAS
        .iter()
        .filter(|a| matches!(a.name, "health" | "labs" | "mind" | "sleep" | "reflections"))
        .flat_map(|a| a.tables.iter().copied())
        .collect();
    out.extend(BODY_TABLES);
    out.extend([
        // Note di contesto di Salute: stessa protezione, pur stando nell'area `context`.
        "context_health_notes",
        "context_health_note_events",
        "context_health_note_heads",
        "context_health_note_erasures",
    ]);
    out
}

/// Le tabelle del Diario (chiavi interne `mind_*`): hanno il loro permesso per la tua IA.
pub fn mind_tables() -> Vec<&'static str> {
    sensitive_tables().into_iter().filter(|t| t.starts_with("mind_")).collect()
}

/// Cestino e modifiche dell'IA: ogni riga può parlare di Salute o del Diario, quindi partono solo con tutti e due i consensi e si
/// cancellano dal server quando se ne toglie uno.
const MIXED: [&str; 2] = ["ai_changes", "health_trash"];

/// Salute e corpo senza il Diario e senza ciò che parla di tutti e due.
pub fn health_only_tables() -> Vec<&'static str> {
    sensitive_tables().into_iter().filter(|t| !t.starts_with("mind_") && !MIXED.contains(t)).collect()
}

/// Quante righe di Salute ci sono davvero in questo archivio. Cestino e modifiche dell'IA contano solo se parlano di Salute.
pub(crate) fn health_rows(conn: &Connection) -> CoreResult<i64> {
    let mut n = 0;
    for t in health_tables() {
        let only = match t {
            "health_trash" => " WHERE area = 'health' AND cmd NOT LIKE 'mind.%' AND cmd NOT LIKE 'reflections.%'",
            "ai_changes" => " WHERE tbl NOT LIKE 'mind\\_%' ESCAPE '\\' AND tbl NOT IN ('body_metrics', 'steps', 'weight_goals', 'progress_photos')",
            _ => "",
        };
        n += conn.query_row(&format!("SELECT COUNT(*) FROM {t}{only}"), [], |r| r.get::<_, i64>(0))?;
    }
    Ok(n)
}

/// Salute senza i dati del corpo: ciò che il consenso dell'App Store non copre.
pub(crate) fn health_tables() -> Vec<&'static str> {
    sensitive_tables().into_iter().filter(|t| !t.starts_with("mind_") && !BODY_TABLES.contains(t)).collect()
}

/// Ciò che segue il consenso di Salute e ciò che segue quello del Diario. `MIXED` sta in tutti e due.
fn under_health() -> Vec<&'static str> {
    sensitive_tables().into_iter().filter(|t| !t.starts_with("mind_")).collect()
}
fn under_journal() -> Vec<&'static str> {
    let mut out = mind_tables();
    out.extend(MIXED);
    out
}

/// In questo archivio c'è ancora qualcosa di Salute.
pub(crate) fn holds_health(conn: &Connection) -> CoreResult<bool> {
    for t in health_tables() {
        if conn.query_row(&format!("SELECT EXISTS(SELECT 1 FROM {t})"), [], |r| r.get(0))? {
            return Ok(true);
        }
    }
    Ok(false)
}

/// Le tabelle di Salute, del corpo e del Diario che i consensi, come sono adesso, non coprono. Sul server vale il sì di una qualunque
/// delle due app, ma ciascuno copre solo ciò di cui parla il suo testo.
fn uncovered(conn: &Connection) -> CoreResult<Vec<&'static str>> {
    let mut out = if !crate::privacy::active(conn, "server")? {
        under_health()
    } else if holds_for_ai(conn)? && !crate::privacy::server_covers_health(conn)? {
        health_tables()
    } else {
        Vec::new()
    };
    if !crate::privacy::active(conn, "journal")? {
        out.extend(under_journal());
    }
    Ok(out)
}

/// L'impostazione è solo di questo dispositivo: il prefisso `sync.` non esce, non entra, e dall'MCP non si legge né si cambia.
pub const WITHOUT_HEALTH: &str = "sync.without_health";

/// Accende il filtro. Solo su un archivio che non ha ancora nulla di Salute: il filtro non toglie ciò che c'è già.
pub fn receive_without_health(conn: &Connection) -> CoreResult<()> {
    if link::load(conn)?.state != "unlinked" {
        return Err(CoreError::new("already_linked", "Il filtro va acceso prima di collegare l'archivio."));
    }
    for t in sensitive_tables() {
        if conn.query_row(&format!("SELECT EXISTS(SELECT 1 FROM {t})"), [], |r| r.get(0))? {
            return Err(CoreError::new("not_empty", format!("L'archivio contiene già dati di Salute o del corpo ({t}): il filtro va acceso prima di collegarlo.")));
        }
    }
    conn.execute("INSERT INTO settings (key, value) VALUES (?1, 'true') ON CONFLICT(key) DO UPDATE SET value = 'true'", [WITHOUT_HEALTH])?;
    Ok(())
}

fn flag(conn: &Connection, key: &str) -> CoreResult<bool> {
    Ok(conn.query_row("SELECT value FROM settings WHERE key = ?1", [key], |r| r.get::<_, String>(0)).optional()?.as_deref() == Some("true"))
}

/// Questo archivio scarta Salute in arrivo: ha il filtro, oppure è il server e il consenso non c'è.
pub fn receives_without_health(conn: &Connection) -> CoreResult<bool> {
    Ok(flag(conn, WITHOUT_HEALTH)? || is_server(conn)? && !crate::privacy::active(conn, "server")?)
}

/// Solo di questo archivio: l'app dell'App Store ha scartato Salute in arrivo. Quella completa, aperta qui, la richiede.
const HEALTH_LEFT_OUT: &str = "sync.health_left_out";

/// Le tabelle che questo archivio scarta in arrivo. Nell'app dell'App Store sempre Salute: peso, misure, passi, foto e
/// Diario lì ci sono. Pasti e allenamenti solo se è il server e la persona ha tolto il
/// consenso: così non rientrano da un dispositivo che non lo sa ancora.
fn unwanted(conn: &Connection) -> CoreResult<Vec<&'static str>> {
    let mut out = if has_filter(conn)? { sensitive_tables() } else if is_server(conn)? { uncovered(conn)? } else { Vec::new() };
    if holds_for_ai(conn)? {
        if crate::privacy::revoked(conn, "daily")? {
            out.extend(daily_tables());
        }
    } else if cfg!(feature = "store") {
        out.extend(health_tables());
    }
    Ok(out)
}

/// Questo archivio è la copia sul server, con o senza Salute.
pub fn holds_for_ai(conn: &Connection) -> CoreResult<bool> {
    Ok(is_server(conn)? || has_filter(conn)?)
}

pub fn has_filter(conn: &Connection) -> CoreResult<bool> {
    flag(conn, WITHOUT_HEALTH)
}

/// Solo di questo archivio, come il filtro: è quello del server, dove Salute sta solo col consenso.
pub const SERVER: &str = "sync.server";

pub fn is_server(conn: &Connection) -> CoreResult<bool> {
    flag(conn, SERVER)
}

/// Lo stesso per il Diario.
pub fn receives_without_journal(conn: &Connection) -> CoreResult<bool> {
    Ok(flag(conn, WITHOUT_HEALTH)? || is_server(conn)? && !crate::privacy::active(conn, "journal")?)
}

/// Il server passa dal filtro al consenso: Salute entra solo se la persona l'ha accettata nell'app. Si chiede agli altri
/// di rimandare tutto, perché ciò che il filtro ha scartato non è più sulla casella.
pub fn receive_with_consent(conn: &Connection) -> CoreResult<()> {
    let tx = conn.unchecked_transaction()?;
    conn.execute("INSERT INTO settings (key, value) VALUES (?1, 'true') ON CONFLICT(key) DO UPDATE SET value = 'true'", [SERVER])?;
    conn.execute("DELETE FROM settings WHERE key = ?1", [WITHOUT_HEALTH])?;
    conn.execute("UPDATE _sync_link SET want_full = 1, health_on = 0, mind_on = 0 WHERE id = 1", [])?;
    tx.commit()?;
    settle_consent(conn)
}

/// Il ritorno: il server rimette il filtro e cancella ciò che ha di Salute. Sui dispositivi non cambia nulla.
pub fn stop_receiving_health(conn: &Connection) -> CoreResult<()> {
    conn.execute("INSERT INTO settings (key, value) VALUES (?1, 'true') ON CONFLICT(key) DO UPDATE SET value = 'true'", [WITHOUT_HEALTH])?;
    conn.execute("DELETE FROM settings WHERE key = ?1", [SERVER])?;
    wipe_sensitive(conn)
}

/// Le tabelle che senza consenso non si spediscono, nemmeno cifrate.
fn withheld(conn: &Connection) -> CoreResult<Vec<&'static str>> {
    let mut hide = uncovered(conn)?;
    // Il testo dell'App Store parla solo di peso, misure, passi e foto: ciò che resta di Salute nell'archivio di chi viene
    // dall'app completa non esce con quel sì. Il Diario ha il suo.
    if cfg!(feature = "store") {
        hide.extend(health_tables());
    }
    if !crate::privacy::active(conn, "daily")? {
        hide.extend(daily_tables());
    }
    Ok(hide)
}

/// Che cosa della persona resta fermo qui perché manca un permesso: [{purpose, revoked, renew, elsewhere}]. Solo le voci che hanno davvero
/// qualcosa da mandare; mai dal server, che non è un dispositivo della persona.
fn held(conn: &Connection) -> CoreResult<Vec<Value>> {
    let mut out = Vec::new();
    if holds_for_ai(conn)? {
        return Ok(out);
    }
    for (purpose, tables) in [("daily", daily_tables()), ("server", under_health()), ("journal", mind_tables())] {
        // Salute, nell'app dell'App Store, non parte con nessun permesso.
        let tables: Vec<&str> = tables.into_iter().filter(|t| !cfg!(feature = "store") || !health_tables().contains(t)).collect();
        if crate::privacy::active(conn, purpose)? {
            continue;
        }
        let list = json!(tables).to_string();
        let some: bool = conn.query_row(
            "SELECT EXISTS(SELECT 1 FROM _sync_log g WHERE g.tbl IN (SELECT value FROM json_each(?1)) AND NOT EXISTS (SELECT 1 FROM _sync_local l WHERE l.tbl = g.tbl AND l.gid = g.gid))",
            [list], |r| r.get(0))?;
        if some {
            let (renew, elsewhere) = crate::privacy::why_not(conn, purpose)?;
            out.push(json!({ "purpose": purpose, "revoked": crate::privacy::revoked(conn, purpose)?, "renew": renew, "elsewhere": elsewhere }));
        }
    }
    Ok(out)
}

/// Pasti e allenamenti: tutto ciò che si sincronizza, tranne Salute e corpo, le impostazioni e le scelte di
/// privacy. Queste ultime viaggiano sempre: senza, gli altri dispositivi e il server non saprebbero mai del sì.
fn daily_tables() -> Vec<&'static str> {
    let health = sensitive_tables();
    // `diary_rewrites` non si sincronizza (EXCLUDED) ma è una copia del diario: per revoche e
    // cancellazioni conta come dato quotidiano e sparisce con lui. Solo `mcp_log` resta fuori.
    let other = |t: &&str| {
        ["settings", "privacy_choices", "mcp_log"].contains(t) || crate::pro::LOCAL_ONLY.contains(t)
    };
    AREAS
        .iter()
        .flat_map(|a| a.tables.iter().copied())
        .filter(|t| !health.contains(t) && !other(t))
        .collect()
}

/// La cancellazione dalla casella è ancora da fare (dispositivo senza rete, casella da aggiornare).
pub(crate) fn erase_pending(conn: &Connection) -> CoreResult<bool> {
    Ok(conn.query_row("SELECT erase > 0 AND state = 'linked' FROM _sync_link WHERE id = 1", [], |r| r.get(0))?)
}

/// «Scollega tutto»: al prossimo scambio i blocchi sulla casella si cancellano tutti, poi si rimandano le sole scelte.
pub(crate) fn erase_mailbox(conn: &Connection) -> CoreResult<()> {
    conn.execute("UPDATE _sync_link SET erase = 2, out_cursor = 0, want_full = 1 WHERE id = 1 AND state = 'linked'", [])?;
    Ok(())
}

/// Il server ha finito con l'ultima revoca di entrambi i consensi, oppure sono passati i 7 giorni: da qui il suo
/// posto sulla casella si può togliere. Falso se un consenso intanto è stato ridato.
pub(crate) fn server_done(conn: &Connection) -> CoreResult<bool> {
    let settled: Option<String> = conn.query_row("SELECT settled FROM _sync_link WHERE id = 1", [], |r| r.get(0))?;
    let settled: Vec<String> = settled.and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default();
    let limit = days_ago(RETURN_DAYS);
    for p in ["server", "journal", "daily"] {
        let Some((gid, _, at)) = crate::privacy::last_revoke_at(conn, p)? else {
            // Chi ha scollegato prima che il Diario avesse la sua voce non ha mai detto né sì né no.
            if p == "journal" && !crate::privacy::active(conn, p)? { continue }
            return Ok(false);
        };
        if !crate::privacy::revoked(conn, p)? || (!settled.contains(&gid) && at > limit) {
            return Ok(false);
        }
    }
    Ok(true)
}

/// Quanto il server tiene, sigillato, ciò che non riesce a restituire.
const RETURN_DAYS: i64 = 7;

fn days_ago(days: i64) -> String {
    (chrono::Local::now() - chrono::Duration::days(days)).format("%Y-%m-%dT%H:%M:%S").to_string()
}

/// Mette in pratica la scelta più recente sul consenso al server.
/// Dato: si rispedisce tutto dall'inizio, perché ciò che è stato trattenuto è rimasto indietro.
/// Il server non cancella i propri blocchi: ci pensa chi revoca, che li ha già letti; quelli nuovi sono la restituzione.
/// Tolto: i blocchi sulla casella si cancellano (tutti, se la revoca è di questo dispositivo, che chiede agli altri di
/// rimandare il resto), e il server cancella Salute dal suo archivio. Una versione nuova del testo ferma soltanto.
pub(crate) fn settle_consent(conn: &Connection) -> CoreResult<()> {
    settle_with(conn, None)
}

fn settle_with(conn: &Connection, key: Option<&seal::GroupKey>) -> CoreResult<()> {
    // Ciò che l'app dell'App Store ha scartato non è più sulla casella: l'app completa si fa rimandare tutto.
    if !cfg!(feature = "store")
        && flag(conn, HEALTH_LEFT_OUT)?
        && conn.execute("UPDATE _sync_link SET want_full = 1 WHERE id = 1 AND state = 'linked'", [])? > 0
    {
        conn.execute("DELETE FROM settings WHERE key = ?1", [HEALTH_LEFT_OUT])?;
    }
    if holds_for_ai(conn)? {
        // Il server prima restituisce, poi cancella. Senza chiave aspetta lo scambio, che ce l'ha.
        let (health, daily, mind): (Option<String>, Option<String>, Option<String>) = conn.query_row("SELECT revoke_seen, daily_seen, mind_seen FROM _sync_link WHERE id = 1", [], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?;
        let fresh = |p: &str, seen: &Option<String>| -> CoreResult<Option<String>> { Ok(crate::privacy::last_revoke(conn, p)?.map(|r| r.0).filter(|g| seen.as_ref() != Some(g))) };
        let (h, d, m) = (fresh("server", &health)?, fresh("daily", &daily)?, fresh("journal", &mind)?);
        if h.is_some() || d.is_some() || m.is_some() {
            let Some(key) = key else { return Ok(()) };
            let mut tables = if h.is_some() && is_server(conn)? { under_health() } else { Vec::new() };
            if m.is_some() && is_server(conn)? && crate::privacy::revoked(conn, "journal")? {
                tables.extend(under_journal());
            }
            if d.is_some() && crate::privacy::revoked(conn, "daily")? {
                tables.extend(daily_tables());
            }
            let settled: Vec<String> = [h.or(health), d.or(daily), m.or(mind)].into_iter().flatten().collect();
            link::seal_returns(conn, key, &tables, &settled)?;
        }
    }
    // 1 con il sì dell'app completa, 2 con quello dell'App Store, che copre meno: passando dall'una all'altra si rispedisce.
    // Il server non è di nessuna delle due app: per lui conta quale sì ha ricevuto.
    let less = if holds_for_ai(conn)? { !crate::privacy::server_covers_health(conn)? } else { cfg!(feature = "store") };
    let on = match crate::privacy::active(conn, "server")? {
        false => 0,
        true if less => 2,
        true => 1,
    };
    let (was, seen): (i64, Option<String>) = conn.query_row("SELECT health_on, revoke_seen FROM _sync_link WHERE id = 1", [], |r| Ok((r.get(0)?, r.get(1)?)))?;
    if let Some((gid, origin)) = crate::privacy::last_revoke(conn, "server")?.filter(|r| seen.as_ref() != Some(&r.0)) {
        if is_server(conn)? {
            wipe(conn, &under_health())?;
        }
        let mine = origin == device_id(conn)?;
        conn.execute(
            "UPDATE _sync_link SET revoke_seen = ?1, erase = MAX(erase, ?2), out_cursor = 0, want_full = MAX(want_full, ?3) WHERE id = 1",
            (&gid, if holds_for_ai(conn)? { 0 } else if mine { 2 } else { 1 }, mine),
        )?;
    }
    if on != was {
        conn.execute("UPDATE _sync_link SET health_on = ?1 WHERE id = 1", [on])?;
    }
    // Il Diario, con le stesse regole.
    let journal = crate::privacy::active(conn, "journal")?;
    let seen: Option<String> = conn.query_row("SELECT mind_seen FROM _sync_link WHERE id = 1", [], |r| r.get(0))?;
    if let Some((gid, origin)) = crate::privacy::last_revoke(conn, "journal")?.filter(|r| seen.as_ref() != Some(&r.0)) {
        if is_server(conn)? && crate::privacy::revoked(conn, "journal")? {
            wipe(conn, &under_journal())?;
        }
        let mine = origin == device_id(conn)?;
        conn.execute(
            "UPDATE _sync_link SET mind_seen = ?1, erase = MAX(erase, ?2), out_cursor = 0, want_full = MAX(want_full, ?3) WHERE id = 1",
            (&gid, if holds_for_ai(conn)? { 0 } else if mine { 2 } else { 1 }, mine),
        )?;
    }
    if journal && is_server(conn)? {
        conn.execute("UPDATE _sync_link SET want_full = 1 WHERE id = 1 AND NOT mind_on", [])?;
    }
    conn.execute("UPDATE _sync_link SET out_cursor = CASE WHEN ?1 AND NOT mind_on THEN 0 ELSE out_cursor END, mind_on = ?1 WHERE id = 1 AND mind_on <> ?1", [journal])?;
    // Pasti e allenamenti: dato il consenso si rispedisce dall'inizio; se manca, l'invio si ferma e basta; se la persona lo
    // toglie, si cancellano dalla casella e dal server. Sui dispositivi restano sempre.
    let daily = crate::privacy::active(conn, "daily")?;
    let seen: Option<String> = conn.query_row("SELECT daily_seen FROM _sync_link WHERE id = 1", [], |r| r.get(0))?;
    if let Some((gid, origin)) = crate::privacy::last_revoke(conn, "daily")?.filter(|r| seen.as_ref() != Some(&r.0)) {
        // Tolto e ridato prima che lo si sapesse qui: non c'è più nulla da cancellare.
        if holds_for_ai(conn)? && crate::privacy::revoked(conn, "daily")? {
            wipe(conn, &daily_tables())?;
            // Gli esercizi e gli attrezzi di base non sono della persona: si rimettono.
            crate::store::ensure_catalog(conn)?;
        }
        let mine = origin == device_id(conn)?;
        conn.execute(
            "UPDATE _sync_link SET daily_seen = ?1, erase = MAX(erase, ?2), out_cursor = 0, want_full = MAX(want_full, ?3) WHERE id = 1",
            (&gid, if holds_for_ai(conn)? { 0 } else if mine { 2 } else { 1 }, mine),
        )?;
    }
    // Il server riparte da vuoto: chiede a tutti di rimandare.
    if daily && holds_for_ai(conn)? {
        conn.execute("UPDATE _sync_link SET want_full = 1 WHERE id = 1 AND NOT daily_on", [])?;
    }
    conn.execute("UPDATE _sync_link SET out_cursor = CASE WHEN ?1 AND NOT daily_on THEN 0 ELSE out_cursor END, daily_on = ?1 WHERE id = 1 AND daily_on <> ?1", [daily])?;
    if on > 0 && on != was {
        conn.execute("UPDATE _sync_link SET out_cursor = 0, want_full = MAX(want_full, ?1) WHERE id = 1", [is_server(conn)?])?;
    }
    Ok(())
}

/// Cancella Salute e corpo da questo archivio e da tutte le tabelle di servizio, senza lapidi: per gli altri dispositivi
/// non è successo nulla.
fn wipe_sensitive(conn: &Connection) -> CoreResult<()> {
    wipe(conn, &sensitive_tables())
}

fn wipe(conn: &Connection, tables: &[&str]) -> CoreResult<()> {
    conn.execute_batch("PRAGMA secure_delete = ON;")?;
    switched_off(conn, || {
        let tx = conn;
        tx.execute_batch("PRAGMA defer_foreign_keys = ON;")?;
        for t in tables.iter().copied() {
            tx.execute(&format!("DELETE FROM {t}"), [])?;
            for svc in ["_sync_log", "_sync_tomb", "_sync_parts", "_sync_conflicts", "_sync_pending", "_sync_local", "_sync_removed"] {
                tx.execute(&format!("DELETE FROM {svc} WHERE tbl = ?1"), [t])?;
            }
            tx.execute("DELETE FROM _sync_log WHERE tbl = '_conflict' AND gid LIKE ?1 || '|%'", [t])?;
        }
        Ok(())
    })?;
    // Anche dal file: senza, le pagine vecchie resterebbero leggibili nel giornale dell'archivio.
    conn.execute_batch("VACUUM; PRAGMA wal_checkpoint(TRUNCATE);")?;
    Ok(())
}

// ---------- Cancellare su tutti i dispositivi ----------
//
// Un dispositivo scrive in `privacy_choices` una riga `erase_all`: le scelte di privacy viaggiano sempre e si applicano per
// prime. Chi la riceve cancella ogni riga sincronizzata con l'orologio più vecchio di quella riga, anche le righe che chi ha
// cancellato non aveva mai visto (per esempio scritte dall'IA sul server), e da lì scarta ciò che arriva più vecchio: un
// dispositivo rimasto spento, o un «rimanda tutto», non riporta indietro nulla. Restano le impostazioni proprie del
// dispositivo, il registro delle uscite e ciò che non si sincronizza.
//
// Su un dispositivo la richiesta arrivata da fuori aspetta il sì della persona (`erase.confirm`): chi ha la chiave del gruppo,
// per esempio un server, potrebbe scriverla da sé. Sul server, dove nessuno può rispondere, si esegue subito.

/// Lo scopo della riga che chiede di cancellare tutto. Non è un consenso: non compare tra le scelte né tra le prove.
pub const ERASE_ALL: &str = "erase_all";

/// L'orologio dell'ultima cancellazione eseguita qui: le modifiche più vecchie non entrano.
fn erase_cut(conn: &Connection) -> CoreResult<Option<String>> {
    Ok(conn.query_row("SELECT erase_cut FROM _sync_link WHERE id = 1", [], |r| r.get(0))?)
}

/// Se è arrivata (o è stata scritta qui) una cancellazione nuova, la esegue. Da chiamare dentro una transazione, con i
/// trigger spenti. Vero se ha cancellato.
fn settle_erase(conn: &Connection) -> CoreResult<bool> {
    let given = if holds_for_ai(conn)? { "1" } else { "gid IN (SELECT gid FROM _sync_given)" };
    let newest: Option<String> =
        conn.query_row(&format!("SELECT MAX(hlc) FROM privacy_choices WHERE purpose = ?1 AND hlc IS NOT NULL AND {given}"), [ERASE_ALL], |r| r.get(0))?;
    let Some(cut) = newest else { return Ok(false) };
    if erase_cut(conn)?.is_some_and(|c| c >= cut) {
        return Ok(false);
    }
    erase_before(conn, &cut)?;
    conn.execute("UPDATE _sync_link SET erase_cut = ?1 WHERE id = 1", [&cut])?;
    Ok(true)
}

/// Le richieste di cancellare arrivate da fuori a cui la persona non ha ancora risposto.
fn erase_asked(conn: &Connection) -> CoreResult<Vec<String>> {
    if holds_for_ai(conn)? {
        return Ok(Vec::new());
    }
    let cut = erase_cut(conn)?.unwrap_or_default();
    let list = rows(conn, "SELECT gid FROM privacy_choices WHERE purpose = ?1 AND hlc > ?2 AND gid NOT IN (SELECT gid FROM _sync_given)", [ERASE_ALL, &cut])?;
    Ok(list.iter().filter_map(|r| r["gid"].as_str().map(str::to_string)).collect())
}

/// La risposta della persona. Sì: si cancella ciò che è più vecchio della richiesta. No: la richiesta si toglie da qui, senza
/// lapide, e i dati restano; chi l'ha mandata non riceve nulla.
fn erase_answer(conn: &Connection, yes: bool) -> CoreResult<Value> {
    let asked = erase_asked(conn)?;
    if asked.is_empty() {
        return Ok(json!({ "erased": false }));
    }
    let erased = switched_off(conn, || {
        let tx = conn;
        for gid in &asked {
            if yes {
                tx.execute("INSERT OR IGNORE INTO _sync_given (gid) VALUES (?1)", [gid])?;
            } else {
                tx.execute("DELETE FROM privacy_choices WHERE gid = ?1", [gid])?;
                tx.execute("DELETE FROM _sync_log WHERE tbl = 'privacy_choices' AND gid = ?1", [gid])?;
                tx.execute("INSERT OR IGNORE INTO _sync_refused (gid) VALUES (?1)", [gid])?;
            }
        }
        Ok(yes && settle_erase(tx)?)
    })?;
    if erased {
        crate::store::ensure_catalog(conn)?;
        let _ = crate::store::compact(conn);
    }
    Ok(json!({ "erased": erased }))
}

/// Scollegando o collegando un altro gruppo, la richiesta di cancellare vale solo per il gruppo di prima: si toglie senza
/// lapide (non deve partire verso il gruppo nuovo) e il limite si azzera.
pub(crate) fn forget_erase(conn: &Connection) -> CoreResult<()> {
    switched_off(conn, || {
        conn.execute("DELETE FROM privacy_choices WHERE purpose = ?1", [ERASE_ALL])?;
        conn.execute("DELETE FROM _sync_log WHERE tbl = 'privacy_choices' AND gid NOT IN (SELECT gid FROM privacy_choices WHERE gid IS NOT NULL)", [])?;
        Ok(())
    })?;
    conn.execute("UPDATE _sync_link SET erase_cut = NULL WHERE id = 1", [])?;
    Ok(())
}

/// Ciò che resta solo sul dispositivo non ha un orologio: si guarda quando è stato scritto. Quello che non lo dice è come se fosse
/// di prima, e va via. Il registro delle uscite e delle letture dell'IA resta: è il registro tecnico; lo svuota solo chi
/// cancella, sul proprio dispositivo.
fn erase_local_before(conn: &Connection, cut: &str) -> CoreResult<()> {
    let ms = parse_hlc(cut).map_or(i64::MAX, |p| p.0);
    let at = chrono::DateTime::from_timestamp_millis(ms).map_or("9999".into(), |t| t.with_timezone(&chrono::Local).format("%Y-%m-%dT%H:%M:%S").to_string());
    for (t, col) in [("pro_exchange_log", "at"), ("pro_notes", "created_at"), ("pro_plan_reviews", "reviewed_at"), ("pro_plans", "written_at"), ("pro_clients", "created_at"), ("doc_queue", "created_at")] {
        conn.execute(&format!("DELETE FROM {t} WHERE {col} <= ?1"), [&at])?;
    }
    conn.execute_batch(
        "UPDATE pro_notes SET replaces = NULL WHERE replaces NOT IN (SELECT id FROM pro_notes);
         DELETE FROM pro_agenda WHERE client_id IS NULL OR client_id NOT IN (SELECT id FROM pro_clients);
         DELETE FROM pro_profile;
         DELETE FROM diary_rewrites;
         DELETE FROM doc_queue WHERE doc_id IS NOT NULL AND (doc_gid IS NULL OR doc_gid NOT IN (SELECT gid FROM documents WHERE gid IS NOT NULL UNION SELECT gid FROM area_docs WHERE gid IS NOT NULL));",
    )?;
    // Le bozze delle schede non dicono quando sono state scritte.
    conn.execute("DELETE FROM training_state WHERE key GLOB 'program.draft*'", [])?;
    // La corsa che si sta registrando, con il suo percorso, e il recupero in corso.
    for r in rows(conn, "SELECT key, value FROM training_state WHERE key IN ('run', 'rest')", [])? {
        let v: Value = serde_json::from_str(r["value"].as_str().unwrap_or("")).unwrap_or_default();
        let start = v["start"].as_f64().or_else(|| Some(v["end"].as_f64()? - v["total_s"].as_f64()?));
        if start.is_none_or(|s| s * 1000.0 <= ms as f64) {
            conn.execute("DELETE FROM training_state WHERE key = ?1", [r["key"].as_str()])?;
        }
    }
    Ok(())
}

fn erase_before(conn: &Connection, cut: &str) -> CoreResult<()> {
    conn.execute_batch("PRAGMA defer_foreign_keys = ON;")?;
    let all = specs(conn)?;
    for t in topo(&all).iter().rev() {
        let Some(s) = all.iter().find(|s| &s.name == t) else { continue };
        let filt = s.filter_sql("t").unwrap_or_else(|| "1".into());
        conn.execute(&format!("DELETE FROM {t} AS t WHERE hlc IS NOT NULL AND hlc < ?1 AND ({filt})"), [cut])?;
        conn.execute("DELETE FROM _sync_log WHERE tbl = ?1 AND hlc < ?2", (t, cut))?;
        conn.execute("DELETE FROM _sync_tomb WHERE tbl = ?1 AND hlc < ?2", (t, cut))?;
        for svc in ["_sync_parts", "_sync_local"] {
            conn.execute(&format!("DELETE FROM {svc} WHERE tbl = ?1 AND gid NOT IN (SELECT gid FROM {t} WHERE gid IS NOT NULL)"), [t])?;
        }
    }
    erase_local_before(conn, cut)?;
    // Una riga più recente che dipendeva da una cancellata non avrebbe più senso: va via anche lei.
    for _ in 0..8 {
        let bad = rows(conn, "SELECT \"table\" AS t, rowid AS r FROM pragma_foreign_key_check", [])?;
        if bad.is_empty() {
            break;
        }
        for b in bad {
            if let (Some(t), Some(r)) = (b["t"].as_str(), b["r"].as_i64()) {
                conn.execute(&format!("DELETE FROM {t} WHERE rowid = ?1"), [r])?;
            }
        }
    }
    // Copie di righe nelle tabelle di servizio. Lo storico dei conflitti e le modifiche in attesa dicono di quando sono: restano
    // quelle più recenti. Le restituzioni del server, le voci eliminate in blocco e il cestino no: via.
    conn.execute("DELETE FROM _sync_conflicts WHERE loser_hlc IS NULL OR loser_hlc < ?1", [cut])?;
    conn.execute("DELETE FROM _sync_pending WHERE NOT json_valid(change) OR COALESCE(json_extract(change, '$.hlc'), '') < ?1", [cut])?;
    conn.execute_batch(
        "DELETE FROM _sync_log WHERE tbl = '_conflict' AND gid NOT IN (SELECT ckey FROM _sync_conflicts); DELETE FROM _sync_return;
         DELETE FROM _sync_removed; DELETE FROM trash; DELETE FROM health_trash;",
    )?;
    Ok(())
}

/// «Cancella su tutti i dispositivi e sul server». Solo da un dispositivo collegato; mai dall'MCP.
pub fn erase_everywhere(conn: &Connection) -> CoreResult<Value> {
    if link::load(conn)?.state != "linked" {
        return Err(CoreError::new("not_linked", "Questo dispositivo non è collegato agli altri: si può cancellare solo qui."));
    }
    // Un passo solo: se l'app si chiude a metà resta tutto com'era, richiesta compresa. Divisi, la richiesta restava senza `erase`
    // e i blocchi non andavano più via dalla casella.
    let tx = crate::store::begin(conn)?;
    // La riga viaggia: la scrivono i trigger, ancora accesi, con l'orologio che fa da limite.
    tx.execute(
        "INSERT INTO privacy_choices (purpose, granted, at, version, text_hash) VALUES (?1, 1, ?2, ?3, '')",
        (ERASE_ALL, chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string(), crate::privacy::VERSION),
    )?;
    switched_off(&tx, || {
        settle_erase(&tx)?;
        // Qui anche ciò che resta solo su questo dispositivo, di qualunque data.
        for t in EXCLUDED.iter().chain(crate::pro::LOCAL_ONLY) {
            tx.execute(&format!("DELETE FROM {t}"), [])?;
        }
        tx.execute("DELETE FROM training_state WHERE key IN ('run', 'rest')", [])?;
        empty_relay(&tx)
    })?;
    tx.commit()?;
    crate::store::ensure_catalog(conn)?;
    Ok(json!({ "erased": true, "compacted": crate::store::compact(conn) }))
}

/// Al prossimo scambio: via i blocchi dalla casella, poi parte la richiesta di cancellare.
fn empty_relay(conn: &Connection) -> CoreResult<()> {
    conn.execute("UPDATE _sync_link SET erase = 2, out_cursor = 0 WHERE id = 1", [])?;
    Ok(())
}

/// Una richiesta scritta qui e mai eseguita: le versioni fino alla 1.0.0 la scrivevano prima di cancellare, e l'app si è chiusa in
/// mezzo. Si porta a termine. Ciò che è stato scritto dopo la richiesta resta; quella arrivata da fuori aspetta sempre la persona.
fn finish_erase(conn: &Connection) -> CoreResult<Value> {
    let cut = erase_cut(conn)?.unwrap_or_default();
    let asked: Option<String> = conn.query_row(
        "SELECT MAX(at) FROM privacy_choices WHERE purpose = ?1 AND hlc > ?2 AND origin = ?3 AND gid IN (SELECT gid FROM _sync_given)",
        (ERASE_ALL, &cut, device_id(conn)?),
        |r| r.get(0),
    )?;
    let Some(at) = asked else { return Ok(json!({ "erased": false })) };
    let erased = switched_off(conn, || {
        let erased = settle_erase(conn)?;
        if erased {
            // Le uscite verso l'IA venute dopo la richiesta restano nel registro; il resto lo guarda `settle_erase`.
            conn.execute("DELETE FROM mcp_log WHERE at <= ?1", [&at])?;
            empty_relay(conn)?;
        }
        Ok(erased)
    })?;
    if erased {
        crate::store::ensure_catalog(conn)?;
        let _ = crate::store::compact(conn);
    }
    Ok(json!({ "erased": erased }))
}

/// Tabelle in cui togliere vince su una modifica fatta intanto altrove senza saperlo, anche se più recente: un esercizio
/// tolto dal programma non deve tornare perché un altro dispositivo, a fine seduta, ne ha aggiornato il carico.
/// La versione scartata resta nello storico dei conflitti e si può ripristinare.
/// Lo stesso per giorni e programmi: salvare un altro giorno non deve farli tornare vuoti.
const REMOVAL_WINS: &[&str] = &["program_exercises", "program_days", "programs", "activity_plan_sessions", "activity_plans", "context_notes", "context_health_notes"];
/// Qui una riga si toglie solo con «dimentica per sempre»: di una versione scartata non si conserva nemmeno la copia.
const ERASED_FOR_GOOD: &[&str] = &["context_notes", "context_health_notes"];

/// Tabelle la cui riga ha due autori: la colonna indicata cambia per conto suo, il resto è un'altra cosa. Nel programma
/// la struttura (serie, ripetizioni, RIR, recupero…) la scrive chi fa il programma, il carico lo alza chi si allena: se lo
/// fanno insieme senza saperlo devono restare tutte e due le modifiche.
///
/// Ogni parte ha un orologio, in `_sync_parts`; quando due versioni si incontrano, per ciascuna parte vince il più alto.
/// Una riga assente da lì ha le due parti cambiate insieme, quando è cambiata la riga. Gli orologi viaggiano in `parts`,
/// fuori da `row`: una versione precedente dell'app li ignora, e le sue modifiche (senza `parts`) valgono per la riga intera.
const PARTS: &[(&str, &str)] = &[("program_exercises", "load_kg")];

fn own_part(table: &str) -> Option<&'static str> {
    PARTS.iter().find(|p| p.0 == table).map(|p| p.1)
}

#[derive(Clone, PartialEq)]
struct Parts {
    rest: String,
    own: String,
}

impl Parts {
    /// Gli orologi scritti in una modifica ricevuta; nessuno se viene da una versione che non li manda. Non superano mai quello della riga.
    fn of_change(ch: &Value) -> Option<Parts> {
        let row = ch["hlc"].as_str()?;
        let part = |k: &str| ch["parts"][k].as_str().map(|h| h.min(row).to_string());
        Some(Parts { rest: part("rest")?, own: part("own")? })
    }
    /// Gli orologi della riga che c'è qui, di cui `hlc` è l'orologio.
    fn stored(conn: &Connection, t: &str, gid: &str, hlc: &str) -> CoreResult<Parts> {
        let found = conn
            .query_row("SELECT rest, own FROM _sync_parts WHERE tbl = ?1 AND gid = ?2", (t, gid), |r| Ok(Parts { rest: r.get(0)?, own: r.get(1)? }))
            .optional()?;
        Ok(found.unwrap_or_else(|| Parts { rest: hlc.into(), own: hlc.into() }))
    }
    fn store(conn: &Connection, t: &str, gid: &str, parts: Option<&Parts>) -> CoreResult<()> {
        match parts {
            Some(p) => conn.execute("INSERT OR REPLACE INTO _sync_parts (tbl, gid, rest, own) VALUES (?1,?2,?3,?4)", (t, gid, &p.rest, &p.own))?,
            None => conn.execute("DELETE FROM _sync_parts WHERE tbl = ?1 AND gid = ?2", (t, gid))?,
        };
        Ok(())
    }
}

/// Come trattare una colonna che contiene riferimenti a righe di un'altra tabella.
#[derive(Clone, Copy, PartialEq, Debug)]
enum RefKind {
    /// Una colonna con un id (chiave esterna dichiarata o no).
    Col,
    /// Elenco di id separati da virgola (`consents.doc_ids`).
    Csv,
    /// Testo JSON: array di oggetti con questa chiave intera (`saved_meals.items`).
    Json(&'static str),
}

struct Over {
    table: &'static str,
    /// Condizione SQL con `{r}` al posto di NEW/OLD: solo le righe che la soddisfano si sincronizzano.
    filter: Option<&'static str>,
    /// Id globale delle righe che NON si sincronizzano ma servono come bersaglio dei riferimenti.
    local_gid: Option<&'static str>,
    /// Tabella con chiave naturale anche se ha `id INTEGER PRIMARY KEY` (righe singole, `id = 1`).
    natural: bool,
    refs: &'static [(&'static str, &'static str, RefKind)],
}

const OVER: &[Over] = &[
    // I 109+ esercizi di base e il catalogo esteso si regalano con l'app: si sincronizzano solo quelli propri.
    Over {
        table: "exercises",
        filter: Some("{r}.custom = 1"),
        local_gid: Some("'cat:ex:' || COALESCE({r}.code, '~' || {r}.name || '~' || {r}.id)"),
        natural: false,
        refs: &[],
    },
    Over { table: "stretch_routines", filter: Some("{r}.custom = 1"), local_gid: None, natural: false, refs: &[] },
    // Impostazioni proprie del dispositivo: stato della sincronizzazione, MCP (gira solo sul Mac), aspetto,
    // ruolo dell'app (persona/professionista), blocco, ultima importazione, ricerca di alimenti in rete.
    Over {
        table: "settings",
        filter: Some("NOT ({r}.key LIKE 'sync.%' OR {r}.key LIKE 'mcp.%' OR {r}.key LIKE 'appearance.%' OR {r}.key LIKE 'privacy.food_online%' OR {r}.key IN ('import.last', 'privacy.lock', 'app.role'))"),
        local_gid: None,
        natural: false,
        refs: &[],
    },
    // Stato dal vivo di un allenamento in corso: sta sul dispositivo che lo sta facendo. Le bozze delle schede anche: nella
    // chiave hanno l'id di questo dispositivo, e altrove sarebbero la bozza di un'altra scheda. Stesso elenco in `device_only`.
    Over { table: "training_state", filter: Some("{r}.key NOT IN ('rest', 'run', 'run_map') AND {r}.key NOT GLOB 'program.draft*'"), local_gid: None, natural: false, refs: &[] },
    Over { table: "plan_meta", filter: None, local_gid: None, natural: true, refs: &[] },
    Over { table: "profile", filter: None, local_gid: None, natural: true, refs: &[] },
    Over { table: "mind_plan", filter: None, local_gid: None, natural: true, refs: &[] },
    Over { table: "workouts", filter: None, local_gid: None, natural: false, refs: &[("run_plan_id", "run_plan", RefKind::Col)] },
    Over { table: "foods", filter: None, local_gid: None, natural: false, refs: &[("recipe_id", "recipes", RefKind::Col)] },
    Over { table: "food_units", filter: None, local_gid: None, natural: false, refs: &[("food_id", "foods", RefKind::Col)] },
    Over { table: "catalog_adopted", filter: None, local_gid: None, natural: false, refs: &[("food_id", "foods", RefKind::Col)] },
    Over { table: "saved_meals", filter: None, local_gid: None, natural: false, refs: &[("items", "foods", RefKind::Json("food_id"))] },
    Over {
        table: "access_log",
        filter: None,
        local_gid: None,
        natural: false,
        refs: &[("consent_id", "consents", RefKind::Col), ("document_id", "documents", RefKind::Col)],
    },
    Over { table: "consents", filter: None, local_gid: None, natural: false, refs: &[("doc_ids", "documents", RefKind::Csv)] },
];

#[derive(Clone, Debug)]
struct Ref {
    col: String,
    parent: String,
    kind: RefKind,
    /// Chiave esterna `ON DELETE SET NULL`: la riga sopravvive al genitore.
    nullable: bool,
}

#[derive(Clone, Debug)]
struct Spec {
    name: String,
    natural: bool,
    pk: Vec<String>,
    /// Tutte le colonne di dati (senza `gid`, `hlc`, `origin`).
    cols: Vec<String>,
    refs: Vec<Ref>,
    filter: Option<&'static str>,
    local_gid: Option<&'static str>,
}

impl Spec {
    fn ref_of(&self, col: &str) -> Option<&Ref> {
        self.refs.iter().find(|r| r.col == col)
    }
    fn filter_sql(&self, r: &str) -> Option<String> {
        self.filter.map(|f| f.replace("{r}", r))
    }
}

const SYNC_COLS: [&str; 3] = ["gid", "hlc", "origin"];

/// Le tabelle sincronizzabili, lette dallo schema vivo: una tabella nuova di un'area entra da sola.
fn specs(conn: &Connection) -> CoreResult<Vec<Spec>> {
    let mut seen = HashSet::new();
    let mut out = Vec::new();
    for t in AREAS.iter().flat_map(|a| a.tables.iter().copied()) {
        if EXCLUDED.contains(&t) || crate::pro::LOCAL_ONLY.contains(&t) || !seen.insert(t) {
            continue;
        }
        let over = OVER.iter().find(|o| o.table == t);
        let mut cols = Vec::new();
        let mut pk: Vec<(i64, String, String)> = Vec::new();
        let mut stmt = conn.prepare(&format!("PRAGMA table_info({t})"))?;
        let mut q = stmt.query([])?;
        while let Some(r) = q.next()? {
            let name: String = r.get(1)?;
            let ty: String = r.get(2)?;
            let k: i64 = r.get(5)?;
            if k > 0 {
                pk.push((k, name.clone(), ty));
            }
            if !SYNC_COLS.contains(&name.as_str()) {
                cols.push(name);
            }
        }
        if cols.is_empty() {
            continue; // tabella non ancora creata
        }
        pk.sort();
        let id_table = pk.len() == 1 && pk[0].1 == "id" && pk[0].2.eq_ignore_ascii_case("integer");
        let natural = over.map_or(false, |o| o.natural) || !id_table;
        let mut refs = Vec::new();
        let mut stmt = conn.prepare(&format!("PRAGMA foreign_key_list({t})"))?;
        let mut q = stmt.query([])?;
        while let Some(r) = q.next()? {
            refs.push(Ref { col: r.get(3)?, parent: r.get(2)?, kind: RefKind::Col, nullable: r.get::<_, String>(6)? == "SET NULL" });
        }
        for (col, parent, kind) in over.map(|o| o.refs).unwrap_or(&[]) {
            if !refs.iter().any(|r| r.col == *col) {
                refs.push(Ref { col: col.to_string(), parent: parent.to_string(), kind: *kind, nullable: false });
            }
        }
        out.push(Spec {
            name: t.to_string(),
            natural,
            pk: pk.into_iter().map(|p| p.1).collect(),
            cols,
            refs,
            filter: over.and_then(|o| o.filter),
            local_gid: over.and_then(|o| o.local_gid),
        });
    }
    Ok(out)
}

/// Ordine di applicazione: i genitori prima dei figli.
fn topo(specs: &[Spec]) -> Vec<String> {
    fn visit(n: &str, by: &HashMap<&str, &Spec>, done: &mut HashSet<String>, out: &mut Vec<String>) {
        if !done.insert(n.to_string()) {
            return;
        }
        if let Some(s) = by.get(n) {
            for r in &s.refs {
                if r.parent != n {
                    visit(&r.parent, by, done, out);
                }
            }
            out.push(n.to_string());
        }
    }
    let by: HashMap<&str, &Spec> = specs.iter().map(|s| (s.name.as_str(), s)).collect();
    let (mut done, mut out) = (HashSet::new(), Vec::new());
    for s in specs {
        visit(&s.name, &by, &mut done, &mut out);
    }
    out
}

// ---------- Orologio ----------

const TICK: &str = concat!(
    "UPDATE _sync_clock SET ctr = CASE WHEN ",
    now_sql!(),
    " > ms THEN 0 ELSE ctr + 1 END, ms = MAX(ms, ",
    now_sql!(),
    ");"
);
const HLC: &str = "(SELECT printf('%015d.%010d.%s', ms, ctr, device) FROM _sync_clock)";
const DEVICE: &str = "(SELECT device FROM _sync_clock)";

fn next_hlc(conn: &Connection) -> CoreResult<String> {
    conn.execute_batch(TICK)?;
    Ok(conn.query_row(&format!("SELECT {HLC}"), [], |r| r.get(0))?)
}

/// Dà all'archivio un id di dispositivo nuovo e riparte l'orologio (copie da un modello).
pub(crate) fn new_device(conn: &Connection) -> CoreResult<()> {
    conn.execute_batch(concat!("UPDATE _sync_clock SET ms = 0, ctr = 0, device = ", uuid_sql!(), ";"))?;
    Ok(())
}

fn device_id(conn: &Connection) -> CoreResult<String> {
    Ok(conn.query_row("SELECT device FROM _sync_clock", [], |r| r.get(0))?)
}

/// Un orologio come li scrive `HLC`: 15 cifre, 10 cifre, dispositivo. Gli orologi si confrontano come testo, quindi una
/// forma diversa («9», «~») vincerebbe per sempre: non vale. Il contatore lascia spazio a quelli che verranno dopo.
fn parse_hlc(h: &str) -> Option<(i64, i64)> {
    let mut p = h.splitn(3, '.');
    let (ms, ctr, dev) = (p.next()?, p.next()?, p.next()?);
    let digits = |s: &str, n: usize| s.len() == n && s.bytes().all(|b| b.is_ascii_digit());
    if !digits(ms, 15) || !digits(ctr, 10) || !valid_device(dev) {
        return None;
    }
    let ctr = ctr.parse().ok()?;
    (ctr < 1_000_000_000).then_some((ms.parse().ok()?, ctr))
}

fn valid_device(d: &str) -> bool {
    (1..=64).contains(&d.len()) && d.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}

/// Una modifica ricevuta ha la forma giusta? Una malformata si salta, senza fermare le altre del pacchetto.
fn well_formed(ch: &Value) -> bool {
    let clock = |v: &Value| v.as_str().and_then(parse_hlc).is_some();
    ch["gid"].is_string()
        && clock(&ch["hlc"])
        && ch["origin"].as_str().is_some_and(valid_device)
        && (ch["op"] == "put" && ch["row"].is_object() || ch["op"] == "del")
        && (ch["parts"].is_null() || clock(&ch["parts"]["rest"]) && clock(&ch["parts"]["own"]))
        && ch.to_string().len() <= MAX_CHANGE
}

/// I riferimenti di una riga ricevuta sono id globali? Un numero sarebbe l'id che la voce ha sull'altro dispositivo: qui ne
/// indicherebbe un'altra. Un elenco che non si legge diventerebbe vuoto.
fn global_refs(s: &Spec, ch: &Value) -> bool {
    s.refs.iter().all(|r| match (&r.kind, &ch["row"][&r.col]) {
        (_, Value::Null) => true,
        (RefKind::Json(key), Value::String(t)) => serde_json::from_str::<Vec<Value>>(t).is_ok_and(|l| l.iter().all(|it| it[*key].is_null() || it[*key].is_string())),
        (_, v) => v.is_string(),
    })
}

/// La modifica più grande che si accetta (byte di JSON): di più, e il blocco che la rimanda non entrerebbe nella casella.
const MAX_CHANGE: usize = 2 << 20;
/// Dispositivi di cui si ricorda che cosa si è già visto: l'elenco parte con ogni blocco.
const MAX_SEEN: i64 = 1000;
/// Modifiche che aspettano un genitore (byte di JSON): si riprovano a ogni apertura.
const MAX_PENDING: usize = 16 << 20;

/// Regola di ricezione dell'orologio ibrido: dopo aver visto `h`, ogni nuova scrittura locale lo supera.
fn clock_receive(conn: &Connection, h: &str) -> CoreResult<()> {
    if let Some((ms, ctr)) = parse_hlc(h) {
        conn.execute(
            "UPDATE _sync_clock SET ctr = CASE WHEN ?1 > ms THEN ?2 WHEN ?1 = ms THEN MAX(ctr, ?2) ELSE ctr END, ms = MAX(ms, ?1)",
            (ms, ctr),
        )?;
    }
    Ok(())
}

fn set_applying(conn: &Connection, on: bool) -> CoreResult<()> {
    conn.execute("UPDATE _sync_clock SET applying = ?1", [on as i64])?;
    Ok(())
}

/// Esegue `f` a trigger spenti in una sola transazione. L'interruttore vale per tutti i programmi che aprono l'archivio:
/// spento fuori da una transazione, ciò che un altro scrive intanto non si registrerebbe e non arriverebbe mai agli altri
/// dispositivi. Così l'altro aspetta, e se qui qualcosa va storto si annulla tutto, interruttore compreso.
pub(crate) fn switched_off<R>(conn: &Connection, f: impl FnOnce() -> CoreResult<R>) -> CoreResult<R> {
    let tx = if conn.is_autocommit() { Some(conn.unchecked_transaction()?) } else { None };
    set_applying(conn, true)?;
    let r = f();
    set_applying(conn, false)?;
    let r = r?;
    if let Some(tx) = tx {
        tx.commit()?;
    }
    Ok(r)
}

/// Dopo un errore interno a metà di un comando: annulla ciò che era aperto e riaccende i trigger, senza i quali le
/// modifiche successive non arriverebbero agli altri dispositivi.
pub(crate) fn recover(conn: &Connection) -> CoreResult<()> {
    if !conn.is_autocommit() {
        conn.execute_batch("ROLLBACK")?;
    }
    set_applying(conn, false)
}

/// Le righe di prova di questo archivio, come [tabella, identità].
pub(crate) fn demo_rows(conn: &Connection) -> CoreResult<Vec<Value>> {
    Ok(rows(conn, "SELECT tbl, gid FROM _sync_local ORDER BY tbl, gid", [])?.into_iter().map(|r| json!([r["tbl"], r["gid"]])).collect())
}

/// Dopo un ripristino: le righe tornate dal file sono della persona, anche se avevano la stessa identità di una di prova (il profilo ne
/// ha una sola). Restano di prova quelle che il file segna così. Una riga di prova che non c'è più tiene il segno: la sua lapide non esce.
pub(crate) fn own_again(conn: &Connection, demo: &Value) -> CoreResult<()> {
    let all = specs(conn)?;
    // Un file di prima non dice quali righe sono di prova. Se ne riporta una che qui è segnata (l'identità è a caso, non può essere
    // un'altra), contiene dati di prova: i segni restano tutti, altrimenti uscirebbero.
    if demo.is_null() {
        for s in all.iter().filter(|s| !s.natural) {
            let back = format!("SELECT EXISTS(SELECT 1 FROM {} WHERE gid IN (SELECT gid FROM _sync_local WHERE tbl = ?1))", s.name);
            if conn.query_row(&back, [&s.name], |r| r.get(0))? {
                return Ok(());
            }
        }
    }
    let demo: std::collections::HashSet<(&str, &str)> = demo.as_array().into_iter().flatten().filter_map(|r| Some((r[0].as_str()?, r[1].as_str()?))).collect();
    for s in &all {
        conn.execute(&format!("DELETE FROM _sync_local WHERE tbl = ?1 AND gid IN (SELECT gid FROM {})", s.name), [&s.name])?;
        for (_, gid) in demo.iter().filter(|(t, _)| *t == s.name) {
            conn.execute(&format!("INSERT OR IGNORE INTO _sync_local (tbl, gid) SELECT ?1, gid FROM {} WHERE gid = ?2", s.name), (&s.name, gid))?;
        }
    }
    Ok(())
}

/// Esegue `f` con i trigger spenti e poi rimette l'interruttore com'era, anche se era già spento (dentro un pacchetto).
pub(crate) fn untracked<R>(conn: &Connection, f: impl FnOnce() -> CoreResult<R>) -> CoreResult<R> {
    let before: Option<i64> = conn.query_row("SELECT applying FROM _sync_clock", [], |r| r.get(0)).optional().ok().flatten();
    if before.is_some() {
        set_applying(conn, true)?;
    }
    let r = f();
    if let Some(b) = before {
        conn.execute("UPDATE _sync_clock SET applying = ?1", [b])?;
    }
    r
}

/// Esegue `f` con i trigger spenti (semina del catalogo, applicazione di pacchetti) e poi dà un id
/// globale alle righe nuove senza stamparle: sono «di base», identiche su tutti i dispositivi.
pub fn quiet<R>(conn: &Connection, f: impl FnOnce() -> CoreResult<R>) -> CoreResult<R> {
    switched_off(conn, || {
        let r = f()?;
        // Gli id globali si danno ancora a trigger spenti: con i trigger accesi l'aggiornamento di `gid` stamperebbe
        // un orologio e le righe di base entrerebbero nel registro (e viaggerebbero).
        fill(conn, &specs(conn)?, false)?;
        Ok(r)
    })
}

// ---------- Installazione ----------

fn gid_expr(s: &Spec, r: &str) -> String {
    if !s.natural {
        return uuid_sql!().to_string();
    }
    let parts: Vec<String> = s
        .pk
        .iter()
        .map(|c| match s.ref_of(c) {
            Some(rf) => format!("COALESCE((SELECT gid FROM {} WHERE id = {r}{c}), '?' || {r}{c})", rf.parent),
            None => format!("{r}{c}"),
        })
        .collect();
    format!("'{}|' || {}", s.name, parts.join(" || '|' || "))
}

/// Riempie `gid` (e, se `stamp`, `hlc`/`origin` e il registro) alle righe che non ce l'hanno.
/// Un'istruzione per tabella, non per riga: sulla prima apertura di un archivio grande conta.
/// Se l'id calcolato collidesse (righe orfane con la stessa chiave) si ripiega su un UUID: aprire non deve fallire.
fn fill(conn: &Connection, specs: &[Spec], stamp: bool) -> CoreResult<()> {
    let dup = concat!("'dup|' || ", uuid_sql!());
    for s in specs {
        let t = &s.name;
        if conn.query_row(&format!("SELECT EXISTS(SELECT 1 FROM {t} WHERE gid IS NULL)"), [], |r| r.get::<_, bool>(0))? == false {
            continue;
        }
        let filt = s.filter.map(|f| f.replace("{r}.", "")).unwrap_or_else(|| "1".into());
        // Righe fuori dalla sincronizzazione (catalogo di base): solo l'id globale, quando ce n'è uno.
        if s.filter.is_some() {
            let local = s.local_gid.map(|l| l.replace("{r}.", "")).unwrap_or_else(|| gid_expr(s, ""));
            let sql = |e: &str| format!("UPDATE {t} SET gid = {e} WHERE gid IS NULL AND NOT ({filt})");
            if conn.execute(&sql(&local), []).is_err() {
                conn.execute(&sql(dup), [])?;
            }
        }
        let expr = gid_expr(s, "");
        if stamp {
            let (h, dev) = (next_hlc(conn)?, device_id(conn)?);
            let sql = |e: &str| format!("UPDATE {t} SET gid = {e}, hlc = ?1, origin = ?2 WHERE gid IS NULL AND ({filt})");
            if conn.execute(&sql(&expr), (&h, &dev)).is_err() {
                conn.execute(&sql(dup), (&h, &dev))?;
            }
            conn.execute(
                &format!("INSERT INTO _sync_log (tbl, gid, op, hlc, origin) SELECT ?1, gid, 'put', hlc, origin FROM {t} WHERE hlc = ?2 AND origin = ?3"),
                (t, &h, &dev),
            )?;
        } else {
            let sql = |e: &str| format!("UPDATE {t} SET gid = {e} WHERE gid IS NULL AND ({filt})");
            if conn.execute(&sql(&expr), []).is_err() {
                conn.execute(&sql(dup), [])?;
            }
            if s.natural {
                // Riga di base di una tabella a chiave naturale (semina): niente lapide residua.
                conn.execute(&format!("DELETE FROM _sync_tomb WHERE tbl = ?1 AND gid IN (SELECT gid FROM {t} WHERE hlc IS NULL)"), [t])?;
            }
        }
    }
    Ok(())
}

/// (nome, SQL) dei trigger di una tabella.
fn triggers(s: &Spec) -> Vec<(String, String)> {
    let t = &s.name;
    let f_new = s.filter_sql("NEW").map(|f| format!(" AND ({f})")).unwrap_or_default();
    let f_old = s.filter_sql("OLD").map(|f| format!(" AND ({f})")).unwrap_or_default();
    let gid_new = gid_expr(s, "NEW.");
    let idle = "(SELECT applying FROM _sync_clock) = 0";
    // Il corpo è corto di proposito: gira a ogni scrittura. La lapide da togliere esiste solo se la riga
    // rientra con un gid già dato (pacchetto, ripristino) o a chiave naturale: negli altri casi non si cerca.
    let tomb = if s.natural {
        format!("DELETE FROM _sync_tomb WHERE tbl = '{t}' AND gid = (SELECT gid FROM {t} WHERE rowid = NEW.rowid);")
    } else {
        format!("DELETE FROM _sync_tomb WHERE tbl = '{t}' AND gid = NEW.gid;")
    };
    let stamp = format!(
        "{TICK}
         UPDATE {t} SET gid = COALESCE(gid, {gid_new}), hlc = {HLC}, origin = {DEVICE} WHERE rowid = NEW.rowid;"
    );
    let log = format!("INSERT INTO _sync_log (tbl, gid, op, hlc, origin) SELECT '{t}', gid, 'put', hlc, origin FROM {t} WHERE rowid = NEW.rowid;");
    let mut put_insert = format!("{stamp} {tomb} {log}");
    let mut put_update = format!("{stamp} {log}");
    let mut gone = String::new();
    if let Some(own) = own_part(t) {
        let drop = |r: &str| format!(" DELETE FROM _sync_parts WHERE tbl = '{t}' AND gid = {r}.gid;");
        put_insert += &drop("NEW");
        gone = drop("OLD");
        let rest: Vec<&String> = s.cols.iter().filter(|c| *c != own && *c != "id").collect();
        let side = |r: &str| rest.iter().map(|c| format!("{r}.{c}")).collect::<Vec<_>>().join(", ");
        let kept = |part: &str| format!("COALESCE((SELECT {part} FROM _sync_parts WHERE tbl = '{t}' AND gid = NEW.gid), OLD.hlc, {HLC})");
        put_update += &format!(
            " INSERT OR REPLACE INTO _sync_parts (tbl, gid, rest, own) SELECT '{t}', NEW.gid,
                CASE WHEN ({}) IS NOT ({}) THEN {HLC} ELSE {} END, CASE WHEN OLD.{own} IS NOT NEW.{own} THEN {HLC} ELSE {} END WHERE NEW.gid IS NOT NULL;",
            side("OLD"), side("NEW"), kept("rest"), kept("own")
        );
    }
    let choice = t == "privacy_choices";
    if choice {
        // Scritta su questo dispositivo (i pacchetti arrivano con i trigger spenti): qui vale.
        put_insert += " INSERT OR IGNORE INTO _sync_given (gid) SELECT gid FROM privacy_choices WHERE rowid = NEW.rowid;";
    }
    let mut v = vec![
        (format!("sync_ai_{t}"), format!("CREATE TRIGGER sync_ai_{t} AFTER INSERT ON {t} WHEN {idle}{f_new} BEGIN {put_insert} END")),
        (format!("sync_au_{t}"), format!("CREATE TRIGGER sync_au_{t} AFTER UPDATE ON {t} WHEN {idle} AND OLD.hlc IS NEW.hlc{f_new} BEGIN {put_update} END")),
        (format!("sync_ad_{t}"), format!(
            "CREATE TRIGGER sync_ad_{t} AFTER DELETE ON {t} WHEN {idle} AND OLD.gid IS NOT NULL{f_old} BEGIN
               {TICK}
               INSERT OR REPLACE INTO _sync_tomb (tbl, gid, hlc, origin) VALUES ('{t}', OLD.gid, {HLC}, {DEVICE});
               INSERT INTO _sync_log (tbl, gid, op, hlc, origin) VALUES ('{t}', OLD.gid, 'del', {HLC}, {DEVICE});{gone}
             END"
        )),
    ];
    if choice {
        // Anche con i trigger spenti: una riga tolta e rimandata da fuori non deve ritrovare il suo sì.
        v.push((format!("sync_ax_{t}"), format!("CREATE TRIGGER sync_ax_{t} AFTER DELETE ON {t} BEGIN DELETE FROM _sync_given WHERE gid = OLD.gid; END")));
    }
    if let (Some(f), Some(l)) = (s.filter_sql("NEW"), s.local_gid) {
        v.push((format!("sync_ag_{t}"), format!(
            "CREATE TRIGGER sync_ag_{t} AFTER INSERT ON {t} WHEN NEW.gid IS NULL AND NOT ({f}) BEGIN UPDATE {t} SET gid = {} WHERE rowid = NEW.rowid; END",
            l.replace("{r}", "NEW")
        )));
    }
    v
}

/// Porta l'archivio al formato sincronizzabile. Si ripete a ogni apertura ed è idempotente:
/// aggiunge le colonne mancanti, dà un id globale alle righe che non l'hanno (archivi nati prima della
/// sincronizzazione: le righe vere entrano nel registro, quelle di base no) e rifà i trigger.
pub fn install(conn: &Connection) -> CoreResult<()> {
    let tx = conn.unchecked_transaction()?;
    let all = specs(conn)?;
    for s in &all {
        let t = &s.name;
        let have: HashSet<String> = rows(conn, &format!("PRAGMA table_info({t})"), [])?
            .iter()
            .filter_map(|r| r["name"].as_str().map(str::to_string))
            .collect();
        for c in SYNC_COLS {
            if !have.contains(c) {
                conn.execute_batch(&format!("ALTER TABLE {t} ADD COLUMN {c} TEXT"))?;
            }
        }
        conn.execute_batch(&format!("CREATE UNIQUE INDEX IF NOT EXISTS sync_gid_{t} ON {t}(gid)"))?;
    }
    fill(conn, &all, true)?;
    removed::prune(conn)?;
    // Una volta sola: le scelte fatte prima di questa versione restano valide.
    if !conn.query_row("SELECT given_ready FROM _sync_link WHERE id = 1", [], |r| r.get::<_, bool>(0))? {
        conn.execute("INSERT OR IGNORE INTO _sync_given (gid) SELECT gid FROM privacy_choices WHERE gid IS NOT NULL", [])?;
        conn.execute("UPDATE _sync_link SET given_ready = 1 WHERE id = 1", [])?;
    }
    // I trigger si rifanno solo se il testo è cambiato (tabella nuova, colonna nuova, filtro cambiato):
    // rifarli tutti a ogni apertura costava circa mezzo secondo.
    let mut have: HashMap<String, String> = HashMap::new();
    for r in rows(conn, "SELECT name, sql FROM sqlite_master WHERE type = 'trigger' AND name LIKE 'sync!_%' ESCAPE '!'", [])? {
        have.insert(r["name"].as_str().unwrap_or("").to_string(), r["sql"].as_str().unwrap_or("").to_string());
    }
    let mut wanted: HashSet<String> = HashSet::new();
    for s in &all {
        for (name, sql) in triggers(s) {
            wanted.insert(name.clone());
            if have.get(&name) == Some(&sql) {
                continue;
            }
            conn.execute_batch(&format!("DROP TRIGGER IF EXISTS {name}"))?;
            conn.execute_batch(&sql).map_err(|e| CoreError::new("migration", format!("Trigger di {}: {e}", s.name)))?;
        }
    }
    for name in have.keys().filter(|n| !wanted.contains(*n)) {
        conn.execute_batch(&format!("DROP TRIGGER IF EXISTS {name}"))?;
    }
    tx.commit()?;
    Ok(())
}

// ---------- Righe: da locale a pacchetto e ritorno ----------

fn parent_gid(conn: &Connection, parent: &str, id: i64) -> CoreResult<Option<String>> {
    Ok(conn.query_row(&format!("SELECT gid FROM {parent} WHERE id = ?1"), [id], |r| r.get::<_, Option<String>>(0)).optional()?.flatten())
}

fn parent_id(conn: &Connection, parent: &str, gid: &str) -> CoreResult<Option<i64>> {
    let found = conn.query_row(&format!("SELECT id FROM {parent} WHERE gid = ?1"), [gid], |r| r.get(0)).optional()?;
    match (found, parent, gid.strip_prefix("cat:ex:")) {
        (None, "exercises", Some(key)) => base_exercise(conn, key),
        _ => Ok(found),
    }
}

/// Un esercizio di base che qui non ha quell'id globale: stesso codice, oppure stesso nome (il provvisorio
/// `~nome~id` di un altro dispositivo, o un esercizio personale omonimo che qui tiene il posto di quello di base).
fn base_exercise(conn: &Connection, key: &str) -> CoreResult<Option<i64>> {
    let name = match key.strip_prefix('~') {
        Some(k) => k.rsplit_once('~').map(|x| x.0),
        None => {
            let id = conn.query_row("SELECT id FROM exercises WHERE code = ?1 ORDER BY custom, id LIMIT 1", [key], |r| r.get(0)).optional()?;
            if id.is_some() {
                return Ok(id);
            }
            crate::training::catalog_name(key)
        }
    };
    let Some(name) = name.map(crate::program::norm) else { return Ok(None) };
    let list = rows(conn, "SELECT id, name FROM exercises ORDER BY custom, code IS NULL, id", [])?;
    Ok(list.iter().find(|e| crate::program::norm(e["name"].as_str().unwrap_or("")) == name).and_then(|e| e["id"].as_i64()))
}

/// Un esercizio di base nato senza codice (dati di prova) ha preso un id globale provvisorio, `cat:ex:~nome~id`, che
/// vale solo qui: avuto il codice prende quello comune a tutti, o le righe degli altri dispositivi che lo usano
/// restano in attesa. Non entra nel registro: gli esercizi di base non viaggiano.
pub(crate) fn heal_base_ids(conn: &Connection) -> CoreResult<()> {
    conn.execute(
        "UPDATE OR IGNORE exercises SET gid = 'cat:ex:' || code WHERE custom = 0 AND code IS NOT NULL AND gid LIKE 'cat:ex:~%'",
        [],
    )?;
    Ok(())
}

/// Riprova le modifiche rimaste in attesa di un genitore, senza aspettare il prossimo pacchetto.
pub(crate) fn retry_pending(conn: &Connection) -> CoreResult<()> {
    if conn.query_row("SELECT NOT EXISTS(SELECT 1 FROM _sync_pending)", [], |r| r.get::<_, bool>(0))? {
        return Ok(());
    }
    let tx = conn.unchecked_transaction()?;
    set_applying(conn, true)?;
    let all = specs(conn)?;
    let unwanted = unwanted(conn)?;
    let seen = seen_map(conn)?;
    let ctx = Ctx { me: device_id(conn)?, sender: String::new(), local_seen: seen.clone(), sender_seen: seen, unwanted, waiting: waiting(conn)? };
    run_pending(conn, &all, &ctx, &mut Report::default())?;
    set_applying(conn, false)?;
    tx.commit()?;
    Ok(())
}

/// Riga locale → forma del pacchetto: niente `id` (nelle tabelle a id), `hlc`, `origin`; riferimenti come gid.
fn pack_row(conn: &Connection, s: &Spec, row: &Value) -> CoreResult<Value> {
    let mut m = Map::new();
    for c in &s.cols {
        if !s.natural && c == "id" {
            continue;
        }
        let v = row.get(c).cloned().unwrap_or(Value::Null);
        let v = match s.ref_of(c) {
            None => v,
            Some(rf) => match (rf.kind, &v) {
                (_, Value::Null) => Value::Null,
                (RefKind::Col, Value::Number(n)) => n
                    .as_i64()
                    .map(|id| parent_gid(conn, &rf.parent, id))
                    .transpose()?
                    .flatten()
                    .map_or(Value::Null, Value::String),
                (RefKind::Csv, Value::String(txt)) => {
                    let mut out = Vec::new();
                    for x in txt.split(',').filter(|x| !x.trim().is_empty()) {
                        if let Some(g) = x.trim().parse::<i64>().ok().map(|id| parent_gid(conn, &rf.parent, id)).transpose()?.flatten() {
                            out.push(g);
                        }
                    }
                    Value::String(out.join(","))
                }
                (RefKind::Json(key), Value::String(txt)) => {
                    let mut list: Vec<Value> = serde_json::from_str(txt).unwrap_or_default();
                    for it in list.iter_mut() {
                        if let Some(id) = it[key].as_i64() {
                            it[key] = parent_gid(conn, &rf.parent, id)?.map_or(Value::Null, Value::String);
                        }
                    }
                    Value::String(Value::Array(list).to_string())
                }
                _ => v,
            },
        };
        m.insert(c.clone(), v);
    }
    Ok(Value::Object(m))
}

enum Unpacked {
    Values(Vec<(String, Sql)>),
    /// Un genitore non c'è (ancora): gid e tabella.
    Missing(String, String),
}

/// Forma del pacchetto → valori locali, con i riferimenti ritradotti in id locali.
fn unpack_row(conn: &Connection, s: &Spec, row: &Value) -> CoreResult<Unpacked> {
    let obj = row.as_object().ok_or_else(|| CoreError::arg("row"))?;
    let mut out = Vec::new();
    for (c, v) in obj {
        if !s.cols.contains(c) || (!s.natural && c == "id") {
            continue; // colonna che questa versione non conosce
        }
        let val = match (s.ref_of(c), v) {
            (Some(_), Value::Null) | (None, _) => to_sql(v),
            (Some(rf), Value::String(txt)) => match rf.kind {
                RefKind::Col => match parent_id(conn, &rf.parent, txt)? {
                    Some(id) => Sql::Integer(id),
                    None => return Ok(Unpacked::Missing(txt.clone(), rf.parent.clone())),
                },
                RefKind::Csv => {
                    let mut ids = Vec::new();
                    for g in txt.split(',').filter(|x| !x.is_empty()) {
                        match parent_id(conn, &rf.parent, g)? {
                            Some(id) => ids.push(id.to_string()),
                            None => return Ok(Unpacked::Missing(g.to_string(), rf.parent.clone())),
                        }
                    }
                    Sql::Text(ids.join(","))
                }
                RefKind::Json(key) => {
                    let mut list: Vec<Value> = serde_json::from_str(txt).unwrap_or_default();
                    for it in list.iter_mut() {
                        if let Some(g) = it[key].as_str().map(str::to_string) {
                            match parent_id(conn, &rf.parent, &g)? {
                                Some(id) => it[key] = json!(id),
                                None => return Ok(Unpacked::Missing(g, rf.parent.clone())),
                            }
                        }
                    }
                    Sql::Text(Value::Array(list).to_string())
                }
            },
            (Some(_), other) => to_sql(other),
        };
        out.push((c.clone(), val));
    }
    Ok(Unpacked::Values(out))
}

struct Snap {
    hlc: Option<String>,
    origin: Option<String>,
    row: Value,
}

fn snapshot(conn: &Connection, s: &Spec, gid: &str) -> CoreResult<Option<Snap>> {
    let Some(r) = rows(conn, &format!("SELECT * FROM {} WHERE gid = ?1", s.name), [gid])?.into_iter().next() else {
        return Ok(None);
    };
    Ok(Some(Snap {
        hlc: r["hlc"].as_str().map(str::to_string),
        origin: r["origin"].as_str().map(str::to_string),
        row: pack_row(conn, s, &r)?,
    }))
}

fn tomb(conn: &Connection, t: &str, gid: &str) -> CoreResult<Option<(String, String)>> {
    Ok(conn
        .query_row("SELECT hlc, origin FROM _sync_tomb WHERE tbl = ?1 AND gid = ?2", (t, gid), |r| Ok((r.get(0)?, r.get(1)?)))
        .optional()?)
}

// ---------- Pacchetti ----------

fn seen_map(conn: &Connection) -> CoreResult<BTreeMap<String, String>> {
    let mut m = BTreeMap::new();
    for r in rows(conn, "SELECT origin, hlc FROM _sync_seen", [])? {
        m.insert(r["origin"].as_str().unwrap_or("").to_string(), r["hlc"].as_str().unwrap_or("").to_string());
    }
    Ok(m)
}

fn bump_seen(conn: &Connection, origin: &str, hlc: &str) -> CoreResult<()> {
    if conn.execute("UPDATE _sync_seen SET hlc = MAX(hlc, ?2) WHERE origin = ?1", (origin, hlc))? == 0 {
        conn.execute("INSERT INTO _sync_seen (origin, hlc) SELECT ?1, ?2 WHERE (SELECT COUNT(*) FROM _sync_seen) < ?3", (origin, hlc, MAX_SEEN))?;
    }
    Ok(())
}

fn now_label() -> String {
    chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string()
}

/// Pacchetto di modifiche. Intestazione in chiaro; il contenuto è in chiaro (`encryption.alg = "none"`)
/// oppure, da S1, una stringa cifrata: `encryption` dirà con quale algoritmo e nonce.
///
/// ```json
/// { "format": "wellcraft-sync", "version": 1, "device": "<uuid>", "created_at": "...",
///   "since": 0, "cursor": 42, "encryption": { "alg": "none" },
///   "content": { "changes": [ … ], "seen": { "<device>": "<hlc>" }, "conflicts": [ … ] } }
/// ```
/// Ogni modifica: `{tbl, gid, op: "put"|"del", hlc, origin, row?}`. `conflicts` porta le versioni perdenti
/// registrate qui: chi riceve le aggiunge al proprio storico, così lo storico è lo stesso su tutti i dispositivi
/// anche quando lo scambio è a turni (il secondo a ricevere non vedrebbe più il conflitto).
/// Le tabelle in `hide` non escono, né come righe né come versioni perdenti.
fn export_since(conn: &Connection, since: i64, limit: Limit, hide: &[&str]) -> CoreResult<Value> {
    export_by(conn, since, limit, hide, None)
}

/// Con `author`, solo le righe scritte per ultimo da quel dispositivo.
fn export_by(conn: &Connection, since: i64, limit: Limit, hide: &[&str], author: Option<&str>) -> CoreResult<Value> {
    let all = specs(conn)?;
    let by: HashMap<&str, &Spec> = all.iter().map(|s| (s.name.as_str(), s)).collect();
    let total: i64 = conn.query_row("SELECT COALESCE(MAX(seq), 0) FROM _sync_log", [], |r| r.get(0))?;
    let touched = rows(conn, "SELECT tbl, gid, MAX(seq) AS seq FROM _sync_log WHERE seq > ?1 AND seq <= ?2 GROUP BY tbl, gid ORDER BY seq", (since, total))?;
    let local: HashSet<(String, String)> =
        rows(conn, "SELECT tbl, gid FROM _sync_local", [])?.iter().map(|r| (r["tbl"].as_str().unwrap_or("").to_string(), r["gid"].as_str().unwrap_or("").to_string())).collect();
    let mut changes = Vec::new();
    let mut conflicts = Vec::new();
    let (mut bytes, mut cursor, mut more) = (0usize, total, false);
    for (i, t) in touched.iter().enumerate() {
        let (tbl, gid) = (t["tbl"].as_str().unwrap_or(""), t["gid"].as_str().unwrap_or(""));
        let seq = t["seq"].as_i64().unwrap_or(total);
        // Pieno: si chiude il blocco qui. Ogni riga con registro fino a `cursor` è dentro, le altre vengono dopo.
        if i > 0 && (changes.len() + conflicts.len() >= limit.rows || bytes >= limit.bytes) {
            more = true;
            break;
        }
        cursor = seq;
        if tbl == "_conflict" {
            if let Some(c) = rows(conn, "SELECT ckey, tbl, gid, kind, detected_at, loser_op, loser_hlc, loser_origin, loser_row, winner_hlc, winner_origin, note FROM _sync_conflicts WHERE ckey = ?1", [gid])?.into_iter().next() {
                // Le versioni perdenti di righe di prova non escono.
                if !hide.contains(&c["tbl"].as_str().unwrap_or("")) && !local.contains(&(c["tbl"].as_str().unwrap_or("").to_string(), c["gid"].as_str().unwrap_or("").to_string())) {
                    bytes += c.to_string().len();
                    conflicts.push(c);
                }
            }
            continue;
        }
        if hide.contains(&tbl) {
            continue; // senza consenso non esce
        }
        if local.contains(&(tbl.to_string(), gid.to_string())) {
            continue; // riga di prova (o che dipende da una di prova): resta su questo dispositivo, anche se modificata o cancellata
        }
        let Some(s) = by.get(tbl) else { continue };
        if let Some(snap) = snapshot(conn, s, gid)? {
            // Le righe di base (senza orologio) non viaggiano: sono uguali su ogni dispositivo.
            if let (Some(h), Some(o)) = (snap.hlc, snap.origin) {
                if author.is_some_and(|a| a != o) {
                    continue;
                }
                if depends_on_local(s, &snap.row, &local) {
                    conn.execute("INSERT OR IGNORE INTO _sync_local (tbl, gid) VALUES (?1, ?2)", (tbl, gid))?;
                    continue;
                }
                let mut ch = json!({ "tbl": tbl, "gid": gid, "op": "put", "hlc": h, "origin": o, "row": snap.row });
                if device_only(&ch) {
                    continue; // scritta nel registro da una versione che la mandava ancora: ora resta qui
                }
                if own_part(tbl).is_some() {
                    let p = Parts::stored(conn, tbl, gid, &h)?;
                    ch["parts"] = json!({ "rest": p.rest, "own": p.own });
                }
                bytes += ch.to_string().len();
                changes.push(ch);
            }
        } else if let Some((h, o)) = tomb(conn, tbl, gid)?.filter(|t| author.is_none_or(|a| a == t.1)) {
            let ch = json!({ "tbl": tbl, "gid": gid, "op": "del", "hlc": h, "origin": o });
            if device_only(&ch) {
                continue;
            }
            bytes += ch.to_string().len();
            changes.push(ch);
        }
    }
    let device = device_id(conn)?;
    let mut seen = seen_map(conn)?;
    seen.insert(device.clone(), conn.query_row(&format!("SELECT {HLC}"), [], |r| r.get(0))?);
    let n = changes.len();
    Ok(json!({
        "format": "wellcraft-sync", "version": FORMAT_VERSION, "device": device, "created_at": now_label(),
        "since": since, "cursor": cursor, "more": more, "rows": n, "encryption": { "alg": "none" },
        "content": { "changes": changes, "seen": seen, "conflicts": conflicts },
    }))
}

/// Limite di un blocco: righe e byte (di JSON). Il primo elemento entra sempre, anche se da solo li supera.
#[derive(Clone, Copy)]
struct Limit {
    rows: usize,
    bytes: usize,
}

const NO_LIMIT: Limit = Limit { rows: usize::MAX, bytes: usize::MAX };

/// La riga (già in forma di pacchetto) fa riferimento a una riga che resta solo su questo dispositivo?
fn depends_on_local(s: &Spec, packed: &Value, local: &HashSet<(String, String)>) -> bool {
    for rf in &s.refs {
        let Some(v) = packed.get(&rf.col).and_then(Value::as_str) else { continue };
        let gids: Vec<String> = match rf.kind {
            RefKind::Col => vec![v.to_string()],
            RefKind::Csv => v.split(',').filter(|x| !x.is_empty()).map(str::to_string).collect(),
            RefKind::Json(key) => serde_json::from_str::<Vec<Value>>(v).unwrap_or_default().iter().filter_map(|it| it[key].as_str().map(str::to_string)).collect(),
        };
        if gids.iter().any(|g| local.contains(&(rf.parent.clone(), g.clone()))) {
            return true;
        }
    }
    false
}

#[derive(Default)]
struct Report {
    applied: i64,
    skipped: i64,
    conflicts: i64,
    pending: i64,
    rejected: i64,
    /// Voci che questa versione non sa leggere, del tutto o in parte: qui si perdono (già contate altrove, se il resto entra).
    unknown: i64,
}

struct Ctx {
    me: String,
    sender: String,
    local_seen: BTreeMap<String, String>,
    sender_seen: BTreeMap<String, String>,
    /// Tabelle che qui si scartano in arrivo (vuoto quasi ovunque). Non resta nulla: né riga, né lapide, né voce di
    /// registro. Quindi da qui non può ripartire niente, e agli altri non sembra una cancellazione.
    unwanted: Vec<&'static str>,
    /// Quanto occupano le modifiche in attesa.
    waiting: std::cell::Cell<usize>,
}

fn waiting(conn: &Connection) -> CoreResult<std::cell::Cell<usize>> {
    Ok(std::cell::Cell::new(conn.query_row("SELECT COALESCE(SUM(length(change)), 0) FROM _sync_pending", [], |r| r.get::<_, i64>(0))? as usize))
}

impl Ctx {
    /// Questo dispositivo conosceva già la versione (origin, hlc)?
    fn local_knows(&self, origin: &str, hlc: &str) -> bool {
        origin == self.me || self.local_seen.get(origin).map_or(false, |s| s.as_str() >= hlc)
    }
    /// Chi ha mandato il pacchetto conosceva la versione (origin, hlc)?
    fn sender_knows(&self, origin: &str, hlc: &str) -> bool {
        origin == self.sender || self.sender_seen.get(origin).map_or(false, |s| s.as_str() >= hlc)
    }
}

fn shared_layout(tbl: &str, gid: &str) -> bool {
    // Anche la seduta scelta come prossima: vale l'ultima scelta, non c'è niente da rivedere.
    (tbl == "settings" && gid.starts_with("settings|layout.")) || (tbl == "training_state" && gid == "training_state|next")
}

/// Registra una versione perdente. Restituisce `false` se c'era già (stessa riga, tipo, versione):
/// riapplicare un pacchetto non deve moltiplicare lo storico. Ogni voce nuova entra anche nel registro,
/// così viaggia al prossimo scambio e lo storico è lo stesso su tutti i dispositivi.
#[allow(clippy::too_many_arguments)]
fn add_conflict(
    conn: &Connection, tbl: &str, gid: &str, kind: &str, op: &str, hlc: Option<&str>, origin: Option<&str>, row: Option<&Value>,
    winner: Option<(&str, &str)>, note: &str,
) -> CoreResult<bool> {
    // Di una nota eliminata per sempre non si tiene nessuna copia, nemmeno fra i conflitti.
    if crate::context::erased(conn, tbl, gid, row)? {
        return Ok(false);
    }
    // La disposizione dei riquadri: vale l'ultima, e non è un dato da rivedere.
    if shared_layout(tbl, gid) {
        return Ok(false);
    }
    let ckey = format!("{tbl}|{gid}|{kind}|{op}|{}|{}", hlc.unwrap_or(""), origin.unwrap_or(""));
    let n = conn.execute(
        "INSERT OR IGNORE INTO _sync_conflicts (ckey, tbl, gid, kind, detected_at, loser_op, loser_hlc, loser_origin, loser_row, winner_hlc, winner_origin, note)
         VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12)",
        rusqlite::params![ckey, tbl, gid, kind, now_label(), op, hlc, origin, row.map(|r| r.to_string()), winner.map(|w| w.0), winner.map(|w| w.1), note],
    )?;
    if n > 0 {
        let dev = device_id(conn)?;
        relay_log(conn, "_conflict", &ckey, "conflict", hlc.unwrap_or(""), &dev)?;
    }
    Ok(n > 0)
}

fn relay_log(conn: &Connection, tbl: &str, gid: &str, op: &str, hlc: &str, origin: &str) -> CoreResult<()> {
    conn.execute("INSERT INTO _sync_log (tbl, gid, op, hlc, origin) VALUES (?1,?2,?3,?4,?5)", (tbl, gid, op, hlc, origin))?;
    Ok(())
}

/// Scrive una riga ricevuta (o ripristinata). `stamp = Some((hlc, origin))` per i pacchetti: la riga prende
/// l'orologio di chi l'ha scritta. Con `None` si scrive come modifica locale e i trigger stampano un orologio nuovo.
fn write_row(conn: &Connection, s: &Spec, gid: &str, vals: Vec<(String, Sql)>, stamp: Option<(&str, &str)>) -> rusqlite::Result<()> {
    let exists: bool = conn.query_row(&format!("SELECT EXISTS(SELECT 1 FROM {} WHERE gid = ?1)", s.name), [gid], |r| r.get(0))?;
    let t = &s.name;
    let mut vals = vals;
    if exists {
        let sets: Vec<(String, Sql)> = vals.into_iter().filter(|(c, _)| !s.pk.contains(c)).collect();
        if sets.is_empty() && stamp.is_none() {
            return Ok(());
        }
        let mut sql = format!("UPDATE {t} SET ");
        let mut parts: Vec<String> = sets.iter().enumerate().map(|(i, (c, _))| format!("{c} = ?{}", i + 1)).collect();
        let mut params: Vec<Sql> = sets.into_iter().map(|x| x.1).collect();
        if let Some((h, o)) = stamp {
            parts.push(format!("hlc = ?{}", params.len() + 1));
            params.push(Sql::Text(h.into()));
            parts.push(format!("origin = ?{}", params.len() + 1));
            params.push(Sql::Text(o.into()));
        }
        if parts.is_empty() {
            return Ok(());
        }
        sql.push_str(&parts.join(", "));
        sql.push_str(&format!(" WHERE gid = ?{}", params.len() + 1));
        params.push(Sql::Text(gid.into()));
        conn.execute(&sql, rusqlite::params_from_iter(params))?;
    } else {
        let mut cols: Vec<String> = vals.iter().map(|(c, _)| c.clone()).collect();
        let mut params: Vec<Sql> = vals.drain(..).map(|x| x.1).collect();
        cols.push("gid".into());
        params.push(Sql::Text(gid.into()));
        if let Some((h, o)) = stamp {
            cols.push("hlc".into());
            params.push(Sql::Text(h.into()));
            cols.push("origin".into());
            params.push(Sql::Text(o.into()));
        }
        let ph: Vec<String> = (1..=cols.len()).map(|i| format!("?{i}")).collect();
        conn.execute(&format!("INSERT INTO {t} ({}) VALUES ({})", cols.join(", "), ph.join(", ")), rusqlite::params_from_iter(params))?;
    }
    Ok(())
}

/// Figli (diretti e indiretti) di una riga che esistono qui in una versione che chi cancella non conosceva:
/// una cancellazione li porterebbe via in silenzio, quindi si salvano nello storico dei conflitti.
fn save_unseen_children(conn: &Connection, all: &[Spec], ctx: &Ctx, parent: &Spec, id: i64, why: &str, depth: usize) -> CoreResult<()> {
    if depth > 4 {
        return Ok(());
    }
    for c in all {
        for rf in c.refs.iter().filter(|r| r.parent == parent.name && r.kind == RefKind::Col) {
            for r in rows(conn, &format!("SELECT * FROM {} WHERE {} = ?1", c.name, rf.col), [id])? {
                if let (Some(h), Some(o)) = (r["hlc"].as_str(), r["origin"].as_str()) {
                    if !ctx.sender_knows(o, h) {
                        let packed = pack_row(conn, c, &r)?;
                        add_conflict(conn, &c.name, r["gid"].as_str().unwrap_or(""), "cascade", "put", Some(h), Some(o), Some(&packed), None, why)?;
                    }
                }
                if let (Some(cid), false) = (r["id"].as_i64(), c.natural) {
                    save_unseen_children(conn, all, ctx, c, cid, why, depth + 1)?;
                }
            }
        }
    }
    Ok(())
}

enum Outcome {
    Applied,
    Skipped,
    Conflict,
    Pending,
    Rejected,
}

fn apply_put(conn: &Connection, s: &Spec, ctx: &Ctx, ch: &Value) -> CoreResult<Outcome> {
    let (gid, hlc, origin) = (ch["gid"].as_str().unwrap_or(""), ch["hlc"].as_str().unwrap_or(""), ch["origin"].as_str().unwrap_or(""));
    // Una versione, un evento o uno stato di una nota eliminata per sempre non entra, da chiunque arrivi.
    if crate::context::erased(conn, &s.name, gid, Some(&ch["row"]))? {
        return Ok(Outcome::Skipped);
    }
    let cur = snapshot(conn, s, gid)?;
    let tb = tomb(conn, &s.name, gid)?;
    // Riga che qui è di prova: la versione vera di un altro dispositivo la sostituisce senza storico dei conflitti
    // (altrimenti la copia di prova finirebbe nello storico, che viaggia).
    let loc = is_local(conn, &s.name, gid)?;
    let (cur, tb) = if loc { (None, None) } else { (cur, tb) };
    let filled = match &cur {
        Some(c) if c.hlc.as_deref() == Some(hlc) => fill_new_columns(conn, s, ctx, ch, &c.row)?,
        _ => false,
    };
    if filled {
        return Ok(Outcome::Applied);
    }
    let mut parts = Parts::of_change(ch).filter(|_| own_part(&s.name).is_some());
    if let (Some(own), Some(c), Some(theirs)) = (own_part(&s.name), &cur, &parts) {
        return merge_parts(conn, s, ctx, ch, c, own, theirs);
    }
    if cur.as_ref().map_or(false, |c| c.hlc.as_deref() == Some(hlc)) {
        return Ok(Outcome::Skipped);
    }
    let local_hlc = cur.as_ref().and_then(|c| c.hlc.clone()).into_iter().chain(tb.iter().map(|t| t.0.clone())).max().unwrap_or_default();
    let local_origin = if tb.as_ref().map_or(false, |t| t.0 == local_hlc) { tb.as_ref().map(|t| t.1.clone()) } else { cur.as_ref().and_then(|c| c.origin.clone()) };
    let winner = (local_hlc.as_str(), local_origin.as_deref().unwrap_or(""));
    if hlc <= local_hlc.as_str() {
        // L'altra versione è più vecchia: perde. È un conflitto solo se questo dispositivo non l'aveva mai vista.
        let same = cur.as_ref().map_or(false, |c| c.row == ch["row"]);
        let erased = tb.is_some() && ERASED_FOR_GOOD.contains(&s.name.as_str());
        if !ctx.local_knows(origin, hlc) && !same && !erased {
            let new = add_conflict(conn, &s.name, gid, "concurrent", "put", Some(hlc), Some(origin), Some(&ch["row"]), Some(winner), "")?;
            return Ok(if new { Outcome::Conflict } else { Outcome::Skipped });
        }
        return Ok(Outcome::Skipped);
    }
    if let (None, Some((h, o)), true) = (&cur, &tb, REMOVAL_WINS.contains(&s.name.as_str())) {
        if !ctx.sender_knows(o, h) {
            let new = !ERASED_FOR_GOOD.contains(&s.name.as_str()) && add_conflict(conn, &s.name, gid, "concurrent", "put", Some(hlc), Some(origin), Some(&ch["row"]), Some((h, o)), "tolta qui, modificata altrove")?;
            restate_removal(conn, &s.name, gid)?;
            return Ok(if new { Outcome::Conflict } else { Outcome::Skipped });
        }
    }
    let vals = match resolve(conn, s, ctx, ch, &ch["row"])? {
        Ok(v) => v,
        Err(out) => return Ok(out),
    };
    // La versione locale che sta per essere sostituita: se chi scrive non la conosceva, si conserva.
    let mut conflict = false;
    match (&cur, &tb) {
        (Some(c), _) => {
            if let (Some(h), Some(o)) = (&c.hlc, &c.origin) {
                if !ctx.sender_knows(o, h) && c.row != ch["row"] {
                    conflict |= add_conflict(conn, &s.name, gid, "concurrent", "put", Some(h), Some(o), Some(&c.row), Some((hlc, origin)), "")?;
                }
            }
        }
        (None, Some((h, o))) => {
            if !ctx.sender_knows(o, h) {
                conflict |= add_conflict(conn, &s.name, gid, "concurrent", "del", Some(h), Some(o), None, Some((hlc, origin)), "cancellata qui, modificata altrove")?;
            }
        }
        _ => {}
    }
    // Se lo stato della voce del diario l'ha deciso ciò che c'è qui, la riga non è più quella del pacchetto: prende un
    // orologio nuovo di questo dispositivo, così arriva anche a chi ha già la versione del pacchetto (come `merge_parts`).
    let fresh = match diary_status(conn, s, gid, &ch["row"])? {
        Some((_, true)) => Some((next_hlc(conn)?, device_id(conn)?)),
        _ => None,
    };
    let stamp = fresh.as_ref().map_or((hlc, origin), |f| (f.0.as_str(), f.1.as_str()));
    let out = land(conn, s, ch, vals, stamp, parts.take(), winner, conflict)?;
    if let (Outcome::Applied, Some(c)) = (&out, &cur) {
        crate::files::unlinked(conn, &s.name, &c.row, &ch["row"])?;
    }
    if loc && matches!(out, Outcome::Applied | Outcome::Conflict) {
        conn.execute("DELETE FROM _sync_local WHERE tbl = ?1 AND gid = ?2", (&s.name, gid))?;
    }
    // Arrivata una nota eliminata per sempre: via le sue versioni, eventi, stato e copie, anche quelle mai viste da chi l'ha eliminata.
    if crate::context::is_erasure_table(&s.name) && matches!(out, Outcome::Applied | Outcome::Conflict) {
        if let Some(key) = ch["row"]["note_key"].as_str() {
            crate::context::purge(conn, &s.name, key)?;
        }
    }
    Ok(out)
}

/// Stessa versione della riga, ma qui mancano dei valori: era arrivata quando questo dispositivo non aveva ancora quelle
/// colonne e le scartava. Si riempiono solo i vuoti; ciò che c'è già non cambia e l'orologio resta lo stesso.
fn fill_new_columns(conn: &Connection, s: &Spec, ctx: &Ctx, ch: &Value, here: &Value) -> CoreResult<bool> {
    let Some(row) = ch["row"].as_object() else { return Ok(false) };
    let gaps: Map<String, Value> = row.iter().filter(|(k, v)| s.cols.contains(k) && here[k.as_str()].is_null() && !v.is_null()).map(|(k, v)| (k.clone(), v.clone())).collect();
    if gaps.is_empty() {
        return Ok(false);
    }
    let Ok(vals) = resolve(conn, s, ctx, ch, &Value::Object(gaps))? else { return Ok(false) };
    let vals: Vec<(String, Sql)> = vals.into_iter().filter(|(c, v)| c != "id" && *v != Sql::Null).collect();
    if vals.is_empty() {
        return Ok(false);
    }
    let set = vals.iter().enumerate().map(|(i, (c, _))| format!("{c} = ?{}", i + 1)).collect::<Vec<_>>().join(", ");
    let mut args: Vec<Sql> = vals.into_iter().map(|(_, v)| v).collect();
    args.push(Sql::Text(ch["gid"].as_str().unwrap_or("").to_string()));
    let n = args.len();
    // Un valore che qui non è ammesso lascia la riga com'era.
    Ok(conn.execute(&format!("UPDATE {} SET {set} WHERE gid = ?{n}", s.name), rusqlite::params_from_iter(args)).unwrap_or(0) > 0)
}

/// Un dispositivo non aggiornato manda le voci del diario senza `status` (o con `status: null`), solo con `planned`. Senza
/// tradurlo, un pasto previsto qui e confermato là resterebbe previsto per sempre. Restituisce lo stato e se a deciderlo è
/// stato lo stato di qui (uno stato non previsto né mangiato, da conservare).
fn diary_status(conn: &Connection, s: &Spec, gid: &str, row: &Value) -> CoreResult<Option<(String, bool)>> {
    if s.name != "diary" || !row["status"].is_null() || !s.cols.iter().any(|c| c == "status") {
        return Ok(None);
    }
    if row["planned"] == 1 {
        return Ok(Some(("planned".into(), false)));
    }
    let here: Option<String> = conn.query_row("SELECT status FROM diary WHERE gid = ?1", [gid], |r| r.get(0)).optional()?;
    Ok(Some(match here.filter(|x| x != "planned" && x != "eaten") {
        Some(kept) => (kept, true),
        None => ("eaten".into(), false),
    }))
}

fn with_diary_status(conn: &Connection, s: &Spec, gid: &str, row: &Value, mut vals: Vec<(String, Sql)>) -> CoreResult<Vec<(String, Sql)>> {
    if let Some((status, _)) = diary_status(conn, s, gid, row)? {
        vals.retain(|(c, _)| c != "status");
        vals.push(("status".into(), Sql::Text(status)));
    }
    Ok(vals)
}

/// I valori locali di una riga ricevuta. Se manca un genitore: cancellato, la riga è orfana (o perde solo il riferimento,
/// se la chiave lo permette: una seduta resta anche senza il giorno); non ancora arrivato, la modifica `ch` aspetta.
fn resolve(conn: &Connection, s: &Spec, ctx: &Ctx, ch: &Value, row: &Value) -> CoreResult<Result<Vec<(String, Sql)>, Outcome>> {
    let gid = ch["gid"].as_str().unwrap_or("");
    let mut row = row.clone();
    loop {
        let (pg, parent) = match unpack_row(conn, s, &row)? {
            Unpacked::Values(v) => return Ok(Ok(with_diary_status(conn, s, gid, &row, v)?)),
            Unpacked::Missing(pg, parent) => (pg, parent),
        };
        if tomb(conn, &parent, &pg)?.is_some() {
            if let Some(rf) = s.refs.iter().find(|r| r.nullable && r.parent == parent && row[&r.col] == json!(pg)) {
                row[&rf.col] = Value::Null;
                continue;
            }
            let new = add_conflict(conn, &s.name, gid, "orphan", "put", ch["hlc"].as_str(), ch["origin"].as_str(), Some(&ch["row"]), None, &format!("manca il genitore {parent} {pg} (cancellato)"))?;
            return Ok(Err(if new { Outcome::Conflict } else { Outcome::Skipped }));
        }
        // Se ne aspetta già una versione, resta la più recente: i pacchetti non arrivano sempre in ordine.
        let waits: Option<String> = conn.query_row("SELECT change FROM _sync_pending WHERE tbl = ?1 AND gid = ?2", (&s.name, gid), |r| r.get(0)).optional()?;
        let text = match waits.as_deref().and_then(|t| serde_json::from_str::<Value>(t).ok()) {
            Some(w) => newest(conn, s, &w, ch)?.to_string(),
            None => ch.to_string(),
        };
        conn.execute("DELETE FROM _sync_pending WHERE tbl = ?1 AND gid = ?2", (&s.name, gid))?;
        ctx.waiting.set(ctx.waiting.get().saturating_sub(waits.map_or(0, |t| t.len())));
        // Troppe in attesa: questa non si tiene e non risulta vista. Torna quando si rimanda tutto.
        if ctx.waiting.get() + text.len() > MAX_PENDING {
            return Ok(Err(Outcome::Pending));
        }
        ctx.waiting.set(ctx.waiting.get() + text.len());
        conn.execute(
            "INSERT INTO _sync_pending (tbl, gid, change, reason, at) VALUES (?1,?2,?3,?4,?5)",
            (&s.name, gid, text, format!("manca {parent} {pg}"), now_label()),
        )?;
        return Ok(Err(Outcome::Pending));
    }
}

/// Di due modifiche alla stessa riga, quella che conta: la più recente, o parte per parte dove le parti sono separate (`PARTS`).
/// Come in `merge_parts`, un risultato che non è nessuna delle due prende un orologio nuovo.
fn newest(conn: &Connection, s: &Spec, a: &Value, b: &Value) -> CoreResult<Value> {
    let (new, old) = if a["hlc"].as_str() > b["hlc"].as_str() { (a, b) } else { (b, a) };
    let mut out = new.clone();
    if let (Some(own), Some(n), Some(o)) = (own_part(&s.name), Parts::of_change(new), Parts::of_change(old)) {
        if o.rest > n.rest || o.own > n.own {
            if o.rest > n.rest {
                out["row"] = old["row"].clone();
            }
            out["row"][own] = if o.own > n.own { old["row"][own].clone() } else { new["row"][own].clone() };
            out["parts"] = json!({ "rest": n.rest.max(o.rest), "own": n.own.max(o.own) });
            out["hlc"] = json!(next_hlc(conn)?);
            out["origin"] = json!(device_id(conn)?);
        }
    }
    Ok(out)
}

/// Scrive la versione vincente di una riga con il suo orologio e la mette nel registro.
#[allow(clippy::too_many_arguments)]
fn land(
    conn: &Connection, s: &Spec, ch: &Value, vals: Vec<(String, Sql)>, stamp: (&str, &str), parts: Option<Parts>, winner: (&str, &str), conflict: bool,
) -> CoreResult<Outcome> {
    let gid = ch["gid"].as_str().unwrap_or("");
    conn.execute_batch("SAVEPOINT sync_row")?;
    match write_row(conn, s, gid, vals, Some(stamp)) {
        Ok(()) => {
            conn.execute_batch("RELEASE sync_row")?;
            conn.execute("DELETE FROM _sync_tomb WHERE tbl = ?1 AND gid = ?2", (&s.name, gid))?;
            if own_part(&s.name).is_some() {
                Parts::store(conn, &s.name, gid, parts.as_ref())?;
            }
            relay_log(conn, &s.name, gid, "put", stamp.0, stamp.1)?;
            Ok(if conflict { Outcome::Conflict } else { Outcome::Applied })
        }
        Err(e) => {
            conn.execute_batch("ROLLBACK TO sync_row; RELEASE sync_row")?;
            let new = add_conflict(conn, &s.name, gid, "rejected", "put", ch["hlc"].as_str(), ch["origin"].as_str(), Some(&ch["row"]), Some(winner), &format!("{e}"))?;
            Ok(if new { Outcome::Rejected } else { Outcome::Skipped })
        }
    }
}

/// Due versioni della stessa riga con le parti separate (`PARTS`): ciascuna parte da chi l'ha cambiata per ultimo.
/// È un massimo parte per parte: non conta l'ordine in cui arrivano, e riceverne una due volte non cambia nulla.
/// Se il risultato non è nessuna delle due versioni prende un orologio nuovo, così lo accetta anche chi ne ha già una.
fn merge_parts(conn: &Connection, s: &Spec, ctx: &Ctx, ch: &Value, cur: &Snap, own: &str, theirs: &Parts) -> CoreResult<Outcome> {
    let (gid, hlc, origin) = (ch["gid"].as_str().unwrap_or(""), ch["hlc"].as_str().unwrap_or(""), ch["origin"].as_str().unwrap_or(""));
    let (my_hlc, my_origin) = (cur.hlc.as_deref().unwrap_or(""), cur.origin.as_deref().unwrap_or(""));
    let mine = Parts::stored(conn, &s.name, gid, my_hlc)?;
    let theirs_row = &ch["row"];
    // Un conflitto c'è solo se si perde qualcosa: la stessa parte, cambiata in due modi da chi non sapeva dell'altro.
    let rest_of = |r: &Value| {
        let mut r = r.clone();
        r.as_object_mut().map(|m| m.remove(own));
        r
    };
    let by = |h: &str| h.splitn(3, '.').nth(2).unwrap_or("").to_string();
    let (mut lost_mine, mut lost_theirs) = (false, false);
    for (m, t, same) in [(&mine.rest, &theirs.rest, rest_of(&cur.row) == rest_of(theirs_row)), (&mine.own, &theirs.own, cur.row[own] == theirs_row[own])] {
        if same || m == t {
            continue;
        }
        if t > m {
            lost_mine |= !ctx.sender_knows(&by(m), m);
        } else {
            lost_theirs |= !ctx.local_knows(&by(t), t);
        }
    }
    let mut conflict = false;
    if lost_mine {
        conflict |= add_conflict(conn, &s.name, gid, "concurrent", "put", Some(my_hlc), Some(my_origin), Some(&cur.row), Some((hlc, origin)), "")?;
    }
    if lost_theirs {
        conflict |= add_conflict(conn, &s.name, gid, "concurrent", "put", Some(hlc), Some(origin), Some(theirs_row), Some((my_hlc, my_origin)), "")?;
    }
    let merged = Parts { rest: mine.rest.clone().max(theirs.rest.clone()), own: mine.own.clone().max(theirs.own.clone()) };
    if merged == mine && hlc <= my_hlc {
        return Ok(if conflict { Outcome::Conflict } else { Outcome::Skipped });
    }
    let mut row = if theirs.rest > mine.rest { theirs_row.clone() } else { cur.row.clone() };
    row[own] = if theirs.own > mine.own { theirs_row[own].clone() } else { cur.row[own].clone() };
    let vals = match resolve(conn, s, ctx, ch, &row)? {
        Ok(v) => v,
        Err(out) => return Ok(out),
    };
    let fresh = if merged == *theirs && hlc > my_hlc { None } else { Some((next_hlc(conn)?, device_id(conn)?)) };
    let stamp = fresh.as_ref().map_or((hlc, origin), |f| (f.0.as_str(), f.1.as_str()));
    land(conn, s, ch, vals, stamp, Some(merged), (my_hlc, my_origin), conflict)
}

/// Ripete una cancellazione con l'orologio di adesso, più recente della modifica scartata: così tutti i dispositivi,
/// anche quelli che quella modifica l'hanno già, arrivano allo stesso risultato con la regola di sempre.
fn restate_removal(conn: &Connection, tbl: &str, gid: &str) -> CoreResult<()> {
    let (hlc, me) = (next_hlc(conn)?, device_id(conn)?);
    conn.execute("INSERT OR REPLACE INTO _sync_tomb (tbl, gid, hlc, origin) VALUES (?1,?2,?3,?4)", (tbl, gid, &hlc, &me))?;
    relay_log(conn, tbl, gid, "del", &hlc, &me)
}

fn is_local(conn: &Connection, tbl: &str, gid: &str) -> CoreResult<bool> {
    Ok(conn.query_row("SELECT EXISTS(SELECT 1 FROM _sync_local WHERE tbl = ?1 AND gid = ?2)", (tbl, gid), |r| r.get(0))?)
}

/// Toglie le copie delle voci eliminate altrove che non si possono più rimettere.
pub(crate) fn prune_removed(conn: &Connection) -> CoreResult<()> {
    removed::prune(conn)
}

fn apply_del(conn: &Connection, all: &[Spec], s: &Spec, ctx: &Ctx, ch: &Value) -> CoreResult<Outcome> {
    let (gid, hlc, origin) = (ch["gid"].as_str().unwrap_or(""), ch["hlc"].as_str().unwrap_or(""), ch["origin"].as_str().unwrap_or(""));
    if is_local(conn, &s.name, gid)? {
        return Ok(Outcome::Skipped); // una cancellazione altrui non tocca una riga di prova
    }
    if crate::context::is_erasure_table(&s.name) {
        return Ok(Outcome::Skipped); // il registro delle note eliminate per sempre cresce soltanto
    }
    let cur = snapshot(conn, s, gid)?;
    // Vero se la lapide è nuova (o più recente di quella che c'era): riapplicare la stessa cancellazione non cambia nulla.
    let record = |conn: &Connection| -> CoreResult<bool> {
        let older = tomb(conn, &s.name, gid)?;
        if older.map_or(true, |t| t.0.as_str() < hlc) {
            conn.execute("INSERT OR REPLACE INTO _sync_tomb (tbl, gid, hlc, origin) VALUES (?1,?2,?3,?4)", (&s.name, gid, hlc, origin))?;
            relay_log(conn, &s.name, gid, "del", hlc, origin)?;
            return Ok(true);
        }
        Ok(false)
    };
    let Some(c) = cur else {
        return Ok(if record(conn)? { Outcome::Applied } else { Outcome::Skipped });
    };
    let cur_hlc = c.hlc.clone().unwrap_or_default();
    if hlc > cur_hlc.as_str() {
        let mut conflict = false;
        if let (Some(h), Some(o), false) = (&c.hlc, &c.origin, ERASED_FOR_GOOD.contains(&s.name.as_str())) {
            if !ctx.sender_knows(o, h) {
                conflict |= add_conflict(conn, &s.name, gid, "concurrent", "put", Some(h), Some(o), Some(&c.row), Some((hlc, origin)), "modificata qui, cancellata altrove")?;
            }
        }
        conn.execute_batch("SAVEPOINT sync_row")?;
        let id: Option<i64> = if s.natural { None } else { conn.query_row(&format!("SELECT id FROM {} WHERE gid = ?1", s.name), [gid], |r| r.get(0)).optional()? };
        if let Some(id) = id {
            save_unseen_children(conn, all, ctx, s, id, "figlio aggiunto qui mentre il genitore veniva cancellato altrove", 0)?;
        }
        removed::keep(conn, all, s, gid, &c.row)?;
        match conn.execute(&format!("DELETE FROM {} WHERE gid = ?1", s.name), [gid]) {
            Ok(_) => {
                conn.execute_batch("RELEASE sync_row")?;
                record(conn)?;
                if !conflict {
                    crate::files::unlinked(conn, &s.name, &c.row, &Value::Null)?;
                }
                Ok(if conflict { Outcome::Conflict } else { Outcome::Applied })
            }
            Err(e) => {
                conn.execute_batch("ROLLBACK TO sync_row; RELEASE sync_row")?;
                let new = add_conflict(conn, &s.name, gid, "rejected", "del", Some(hlc), Some(origin), None, None, &format!("{e}"))?;
                Ok(if new { Outcome::Rejected } else { Outcome::Skipped })
            }
        }
    } else {
        if REMOVAL_WINS.contains(&s.name.as_str()) && !ctx.local_knows(origin, hlc) && !ctx.sender_knows(c.origin.as_deref().unwrap_or(""), &cur_hlc) {
            let new = !ERASED_FOR_GOOD.contains(&s.name.as_str()) && add_conflict(conn, &s.name, gid, "concurrent", "put", Some(&cur_hlc), c.origin.as_deref(), Some(&c.row), Some((hlc, origin)), "modificata qui, tolta altrove")?;
            let id: Option<i64> = if s.natural { None } else { conn.query_row(&format!("SELECT id FROM {} WHERE gid = ?1", s.name), [gid], |r| r.get(0)).optional()? };
            if let Some(id) = id {
                save_unseen_children(conn, all, ctx, s, id, "figlio aggiunto qui mentre il genitore veniva tolto altrove", 0)?;
            }
            removed::keep(conn, all, s, gid, &c.row)?;
            conn.execute(&format!("DELETE FROM {} WHERE gid = ?1", s.name), [gid])?;
            restate_removal(conn, &s.name, gid)?;
            if !new {
                crate::files::unlinked(conn, &s.name, &c.row, &Value::Null)?;
            }
            return Ok(if new { Outcome::Conflict } else { Outcome::Applied });
        }
        if !ctx.local_knows(origin, hlc) {
            let new = add_conflict(conn, &s.name, gid, "concurrent", "del", Some(hlc), Some(origin), None, Some((&cur_hlc, c.origin.as_deref().unwrap_or(""))), "cancellata altrove, modificata qui dopo")?;
            return Ok(if new { Outcome::Conflict } else { Outcome::Skipped });
        }
        Ok(Outcome::Skipped)
    }
}

/// Riprova le modifiche in attesa di un genitore.
fn run_pending(conn: &Connection, all: &[Spec], ctx: &Ctx, rep: &mut Report) -> CoreResult<()> {
    for _ in 0..4 {
        let before: i64 = conn.query_row("SELECT COUNT(*) FROM _sync_pending", [], |r| r.get(0))?;
        if before == 0 {
            break;
        }
        let mut list = Vec::new();
        for h in rows(conn, "SELECT id, change FROM _sync_pending ORDER BY id", [])? {
            if let Ok(v) = serde_json::from_str::<Value>(h["change"].as_str().unwrap_or("")) {
                list.push(v);
            }
            conn.execute("DELETE FROM _sync_pending WHERE id = ?1", [h["id"].as_i64()])?;
        }
        ctx.waiting.set(0);
        let mut again = Report::default();
        run_changes(conn, all, ctx, list, &mut again)?;
        rep.applied += again.applied;
        rep.conflicts += again.conflicts;
        rep.rejected += again.rejected;
        let after: i64 = conn.query_row("SELECT COUNT(*) FROM _sync_pending", [], |r| r.get(0))?;
        if after >= before {
            break;
        }
    }
    Ok(())
}

fn run_changes(conn: &Connection, all: &[Spec], ctx: &Ctx, changes: Vec<Value>, rep: &mut Report) -> CoreResult<()> {
    let order = topo(all);
    let pos = |t: &str| order.iter().position(|x| x == t).unwrap_or(usize::MAX);
    let by: HashMap<&str, &Spec> = all.iter().map(|s| (s.name.as_str(), s)).collect();
    let cut = erase_cut(conn)?;
    let (mut puts, mut dels): (Vec<Value>, Vec<Value>) = changes.into_iter().partition(|c| c["op"] == "put");
    puts.sort_by_key(|c| pos(c["tbl"].as_str().unwrap_or("")));
    dels.sort_by_key(|c| std::cmp::Reverse(pos(c["tbl"].as_str().unwrap_or(""))));
    for ch in puts.into_iter().chain(dels) {
        let tbl = ch["tbl"].as_str().unwrap_or("");
        let (hlc, origin) = (ch["hlc"].as_str().unwrap_or(""), ch["origin"].as_str().unwrap_or(""));
        let (Some(s), true) = (by.get(tbl), well_formed(&ch)) else {
            rep.skipped += 1; // tabella che questa versione non conosce, o modifica malformata
            rep.unknown += (ch["op"] != "del") as i64;
            continue;
        };
        if ch["op"] == "put" && !global_refs(s, &ch) {
            rep.skipped += 1;
            rep.unknown += 1;
            continue;
        }
        // Una colonna aggiunta da una versione più nuova, con un valore: la riga entra senza.
        if ch["row"].as_object().is_some_and(|r| r.iter().any(|(c, v)| !v.is_null() && !s.cols.contains(c))) {
            rep.unknown += 1;
        }
        clock_receive(conn, hlc)?;
        // Più vecchia dell'ultima cancellazione di tutto: non rientra.
        let out = if device_only(&ch) || base_row(conn, &ch)? || rewrites_choice(conn, &ch)? || ctx.unwanted.contains(&tbl) || cut.as_deref().is_some_and(|c| hlc < c) {
            Outcome::Skipped
        } else if ch["op"] == "put" { apply_put(conn, s, ctx, &ch)? } else { apply_del(conn, all, s, ctx, &ch)? };
        match out {
            Outcome::Applied => rep.applied += 1,
            Outcome::Skipped => rep.skipped += 1,
            Outcome::Conflict => {
                rep.conflicts += 1;
            }
            Outcome::Pending => {
                rep.pending += 1;
                continue;
            }
            Outcome::Rejected => rep.rejected += 1,
        }
        bump_seen(conn, origin, hlc)?;
    }
    Ok(())
}

/// Impostazioni che non devono arrivare da un altro dispositivo nemmeno se il pacchetto le porta: chi spedisce le
/// tiene già fuori, ma i permessi dell'IA di questo archivio si decidono solo qui. Stesso elenco del filtro in `OVER`.
fn device_only(ch: &Value) -> bool {
    let gid = ch["gid"].as_str().unwrap_or("");
    if ch["tbl"] == "training_state" {
        // Allenamento in corso, bozze delle schede e mappa della corsa: il consenso al GPS si dà sul telefono che registra.
        return [gid.trim_start_matches("training_state|"), ch["row"]["key"].as_str().unwrap_or("")].iter().any(|k| ["rest", "run", "run_map"].contains(k) || k.starts_with("program.draft"));
    }
    let gid = gid.trim_start_matches("settings|");
    ch["tbl"] == "settings"
        && [gid, ch["row"]["key"].as_str().unwrap_or("")].iter().any(|k| {
            let k = k.to_lowercase();
            guarded_setting(&k) || k.starts_with("appearance.") || ["import.last", "app.role"].contains(&k.as_str())
        })
}

/// Esercizi e allungamenti di base: li porta l'app, non un pacchetto, che nemmeno li cambia o li toglie.
fn base_row(conn: &Connection, ch: &Value) -> CoreResult<bool> {
    let tbl = ch["tbl"].as_str().unwrap_or("");
    if !["exercises", "stretch_routines"].contains(&tbl) {
        return Ok(false);
    }
    Ok(ch["op"] == "put" && ch["row"]["custom"] != 1
        || conn.query_row(&format!("SELECT EXISTS(SELECT 1 FROM {tbl} WHERE gid = ?1 AND custom <> 1)"), [ch["gid"].as_str()], |r| r.get(0))?)
}

/// Permessi dell'IA, collegamento, blocco dell'app e ricerca di alimenti in rete: si decidono su questo dispositivo, mai da un pacchetto né
/// da un file importato. Un sì alla ricerca in rete vale solo dove è stato dato.
pub(crate) fn guarded_setting(key: &str) -> bool {
    let k = key.to_lowercase();
    k.starts_with("sync.") || k.starts_with("mcp.") || k.starts_with("privacy.food_online") || k == "privacy.lock"
}

/// Una scelta di privacy è una riga nuova e non si riscrive: da fuori non si cambia né si toglie quella che c'è già.
/// Altrimenti basterebbe cancellare un no per far tornare valido il sì di prima.
fn rewrites_choice(conn: &Connection, ch: &Value) -> CoreResult<bool> {
    if ch["tbl"] != "privacy_choices" {
        return Ok(false);
    }
    // Una richiesta di cancellare già rifiutata non si ripresenta a ogni «rimanda tutto».
    Ok(ch["op"] != "put" || conn.query_row("SELECT EXISTS(SELECT 1 FROM privacy_choices WHERE gid = ?1) OR EXISTS(SELECT 1 FROM _sync_refused WHERE gid = ?1)", [ch["gid"].as_str()], |r| r.get(0))?)
}

/// Quanto un orologio altrui può essere avanti del nostro prima di rifiutare il pacchetto. L'orologio ibrido
/// si fida dell'ora del dispositivo: un telefono con la data molto avanti vincerebbe su tutto.
pub const MAX_DRIFT_MS: i64 = 60 * 60 * 1000;

fn now_ms() -> i64 {
    #[cfg(test)]
    return chrono::Utc::now().timestamp_millis() + SKEW.with(|s| s.get());
    #[cfg(not(test))]
    chrono::Utc::now().timestamp_millis()
}
#[cfg(test)]
thread_local! {
    /// Per le prove: di quanto è sbagliata la data di «questo» dispositivo.
    static SKEW: std::cell::Cell<i64> = const { std::cell::Cell::new(0) };
}

/// L'orologio più avanti che un pacchetto porta.
fn latest_ms(packet: &Value) -> Option<i64> {
    let content = &packet["content"];
    let hlcs = content["changes"].as_array().into_iter().flatten().filter_map(|c| c["hlc"].as_str()).chain(content["seen"].as_object().into_iter().flat_map(|m| m.values().filter_map(Value::as_str)));
    hlcs.filter_map(|h| parse_hlc(h).map(|x| x.0)).max()
}

/// La data di questo dispositivo era molto avanti e ora è giusta: ciò che è stato scritto allora porta orologi che gli altri
/// rifiutano, e così anche ciò che si scrive dopo. Prendono tutti un orologio di adesso, nello stesso ordine, e ripartono.
fn heal_clock(conn: &Connection) -> CoreResult<()> {
    let limit = now_ms() + MAX_DRIFT_MS;
    if conn.query_row("SELECT ms FROM _sync_clock", [], |r| r.get::<_, i64>(0))? <= limit {
        return Ok(());
    }
    let tx = conn.unchecked_transaction()?;
    set_applying(conn, true)?;
    let cut = format!("{limit:015}");
    let me = device_id(conn)?;
    let all = specs(conn)?;
    let mut places: Vec<(&str, &str)> = all.iter().map(|s| (s.name.as_str(), "hlc")).collect();
    places.extend([("_sync_tomb", "hlc"), ("_sync_parts", "rest"), ("_sync_parts", "own"), ("_sync_seen", "hlc"), ("_sync_link", "erase_cut")]);
    // Si riparte dopo l'orologio più alto ancora valido, anche se è già uscito (il registro lo ricorda): altrimenti una modifica
    // nuova risulterebbe più vecchia di una che gli altri dispositivi hanno già.
    let mut floor = now_ms();
    for (t, c) in places.iter().chain([&("_sync_log", "hlc")]) {
        let top: Option<String> = conn.query_row(&format!("SELECT MAX({c}) FROM {t} WHERE {c} <= ?1"), [&cut], |r| r.get(0))?;
        floor = floor.max(top.as_deref().and_then(parse_hlc).map_or(0, |h| h.0 + 1));
    }
    conn.execute("UPDATE _sync_clock SET ms = ?1, ctr = 0", [floor])?;
    let mut late = std::collections::BTreeSet::new();
    for (t, c) in &places {
        late.extend(rows(conn, &format!("SELECT DISTINCT {c} AS h FROM {t} WHERE {c} > ?1"), [&cut])?.iter().filter_map(|r| r["h"].as_str().map(str::to_string)));
    }
    conn.execute_batch("CREATE TEMP TABLE wc_clock (old TEXT PRIMARY KEY, new TEXT NOT NULL)")?;
    for old in &late {
        conn.execute("INSERT INTO wc_clock VALUES (?1, ?2)", (old, next_hlc(conn)?))?;
    }
    for (t, op) in all.iter().map(|s| (s.name.as_str(), "put")).chain([("_sync_tomb", "del")]) {
        let name = if op == "put" { format!("'{t}'") } else { "tbl".into() };
        conn.execute(&format!("INSERT INTO _sync_log (tbl, gid, op, hlc, origin) SELECT {name}, gid, '{op}', w.new, ?1 FROM {t} JOIN wc_clock w ON w.old = hlc ORDER BY w.new"), [&me])?;
        conn.execute(&format!("UPDATE {t} SET origin = ?1 WHERE hlc IN (SELECT old FROM wc_clock)"), [&me])?;
    }
    for (t, c) in &places {
        conn.execute(&format!("UPDATE {t} SET {c} = (SELECT new FROM wc_clock WHERE old = {c}) WHERE {c} IN (SELECT old FROM wc_clock)"), [])?;
    }
    conn.execute_batch("DROP TABLE wc_clock")?;
    set_applying(conn, false)?;
    tx.commit()?;
    Ok(())
}

/// Rifiuta (senza applicare nulla) un pacchetto con orologi troppo avanti rispetto a quello di questo dispositivo.
/// Dice anche di quanto, così l'interfaccia può chiedere di correggere la data dell'altro dispositivo.
fn check_drift(packet: &Value) -> CoreResult<()> {
    let ahead = latest_ms(packet).map_or(0, |ms| ms - now_ms());
    if ahead > MAX_DRIFT_MS {
        let mins = ahead / 60_000;
        return Err(CoreError::new(
            "clock_drift",
            format!("L'orologio dell'altro dispositivo è avanti di circa {mins} minuti: correggi data e ora e riprova. Nulla è stato applicato"),
        ));
    }
    Ok(())
}

fn apply(conn: &Connection, packet: &Value) -> CoreResult<Value> {
    if packet["format"] != "wellcraft-sync" {
        return Err(CoreError::new("invalid_file", "Il file non è un pacchetto di sincronizzazione di WellCraft"));
    }
    if packet["version"].as_i64().unwrap_or(0) > FORMAT_VERSION {
        return Err(CoreError::new("unsupported_version", "Pacchetto di una versione più recente di WellCraft: aggiorna l'app"));
    }
    let alg = packet["encryption"]["alg"].as_str().unwrap_or("none");
    if alg != "none" || !packet["content"].is_object() {
        return Err(CoreError::new("encrypted", "Pacchetto cifrato: serve la chiave del dispositivo (arriva con la sincronizzazione cifrata)"));
    }
    let sender = packet["device"].as_str().ok_or_else(|| CoreError::arg("device"))?.to_string();
    let me = device_id(conn)?;
    if sender == me {
        return Err(CoreError::new("same_device", "Il pacchetto viene da questo stesso dispositivo"));
    }
    check_drift(packet)?;
    let content = &packet["content"];
    let changes: Vec<Value> = content["changes"].as_array().cloned().unwrap_or_default();
    let sender_seen: BTreeMap<String, String> = content["seen"]
        .as_object()
        .map(|m| m.iter().filter_map(|(k, v)| v.as_str().filter(|s| parse_hlc(s).is_some()).map(|s| (k.clone(), s.to_string()))).collect())
        .unwrap_or_default();

    let tx = conn.unchecked_transaction()?;
    set_applying(conn, true)?;
    let all = specs(conn)?;
    let mut ctx = Ctx { me, sender, local_seen: seen_map(conn)?, sender_seen, unwanted: Vec::new(), waiting: waiting(conn)? };
    let mut rep = Report::default();
    // I consensi per primi: decidono se il resto del pacchetto si può tenere.
    let (choices, changes) = changes.into_iter().partition(|c: &Value| c["tbl"] == "privacy_choices");
    run_changes(conn, &all, &ctx, choices, &mut rep)?;
    let erased = settle_erase(conn)?;
    ctx.unwanted = unwanted(conn)?;
    let left_out = cfg!(feature = "store")
        && !holds_for_ai(conn)?
        && changes.iter().chain(content["conflicts"].as_array().into_iter().flatten()).any(|c| ctx.unwanted.contains(&c["tbl"].as_str().unwrap_or("")));
    if left_out {
        conn.execute("INSERT INTO settings (key, value) VALUES (?1, 'true') ON CONFLICT(key) DO UPDATE SET value = 'true'", [HEALTH_LEFT_OUT])?;
    }
    run_changes(conn, &all, &ctx, changes, &mut rep)?;
    let mut received = 0;
    for c in content["conflicts"].as_array().into_iter().flatten() {
        let Some(key) = c["ckey"].as_str() else { continue };
        let clock = |v: &Value| v.as_str().is_none_or(|h| h.is_empty() || parse_hlc(h).is_some());
        if !clock(&c["loser_hlc"]) || !clock(&c["winner_hlc"]) || c.to_string().len() > MAX_CHANGE {
            continue;
        }
        // Una scelta di privacy non ha versioni da ripristinare: sarebbe un'altra strada per farla valere.
        if c["tbl"] == "privacy_choices" {
            continue;
        }
        // Una versione di prima, che non conosce questa regola, segna un conflitto anche sui riquadri: qui non entra e non riparte.
        if shared_layout(c["tbl"].as_str().unwrap_or(""), c["gid"].as_str().unwrap_or("")) {
            continue;
        }
        // Le versioni perdenti contengono la riga intera.
        if ctx.unwanted.contains(&c["tbl"].as_str().unwrap_or("")) || erase_cut(conn)?.is_some_and(|cut| c["loser_hlc"].as_str().unwrap_or("") < cut.as_str()) {
            continue;
        }
        let loser: Option<Value> = c["loser_row"].as_str().and_then(|t| serde_json::from_str(t).ok());
        if device_only(&json!({ "tbl": c["tbl"], "gid": c["gid"], "row": loser })) {
            continue;
        }
        if crate::context::erased(conn, c["tbl"].as_str().unwrap_or(""), c["gid"].as_str().unwrap_or(""), loser.as_ref())? {
            continue;
        }
        let n = conn.execute(
            "INSERT OR IGNORE INTO _sync_conflicts (ckey, tbl, gid, kind, detected_at, loser_op, loser_hlc, loser_origin, loser_row, winner_hlc, winner_origin, note)
             VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12)",
            rusqlite::params![
                key, c["tbl"].as_str(), c["gid"].as_str(), c["kind"].as_str(), c["detected_at"].as_str(), c["loser_op"].as_str(),
                c["loser_hlc"].as_str(), c["loser_origin"].as_str(), c["loser_row"].as_str(), c["winner_hlc"].as_str(), c["winner_origin"].as_str(), c["note"].as_str()
            ],
        );
        if matches!(n, Ok(x) if x > 0) {
            relay_log(conn, "_conflict", key, "conflict", c["loser_hlc"].as_str().unwrap_or(""), &ctx.me)?;
            received += 1;
        }
    }
    // Il pacchetto può aver portato il genitore di una modifica in attesa.
    run_pending(conn, &all, &ctx, &mut rep)?;
    let left: i64 = conn.query_row("SELECT COUNT(*) FROM _sync_pending", [], |r| r.get(0))?;
    rep.pending = left;
    set_applying(conn, false)?;
    tx.commit()?;
    if erased {
        crate::store::ensure_catalog(conn)?;
        let _ = crate::store::compact(conn);
    }
    Ok(json!({
        "erased": erased, "left_out": left_out,
        "applied": rep.applied, "skipped": rep.skipped, "conflicts": rep.conflicts, "conflicts_received": received,
        "pending": rep.pending, "rejected": rep.rejected, "unknown": rep.unknown,
        "device": packet["device"], "cursor": packet["cursor"],
    }))
}

// ---------- Conflitti ----------

fn conflict_json(r: &Value) -> Value {
    let mut c = r.clone();
    if let Some(txt) = r["loser_row"].as_str() {
        c["loser_row"] = serde_json::from_str(txt).unwrap_or(Value::Null);
    }
    c
}

fn restore(conn: &Connection, id: i64) -> CoreResult<Value> {
    let c = crate::store::row(conn, "SELECT * FROM _sync_conflicts WHERE id = ?1", [id], "conflitto")?;
    if !c["restored_at"].is_null() {
        return Err(CoreError::new("already_restored", "Questa versione è già stata ripristinata"));
    }
    let all = specs(conn)?;
    let tbl = c["tbl"].as_str().unwrap_or("");
    let gid = c["gid"].as_str().unwrap_or("");
    if tbl == "privacy_choices" {
        return Err(CoreError::new("not_restorable", "Un permesso si dà o si toglie in Impostazioni, fra i permessi."));
    }
    let s = all.iter().find(|s| s.name == tbl).ok_or_else(|| CoreError::not_found("tabella"))?;
    let loser: Option<Value> = c["loser_row"].as_str().and_then(|t| serde_json::from_str(t).ok());
    let as_change = json!({ "tbl": tbl, "gid": gid, "op": c["loser_op"], "row": loser });
    if device_only(&as_change) || base_row(conn, &as_change)? {
        return Err(CoreError::new("not_restorable", "Versione non leggibile"));
    }
    if crate::context::erased(conn, tbl, gid, loser.as_ref())? {
        return Err(CoreError::new("not_restorable", "Questa nota è stata eliminata per sempre"));
    }
    let tx = conn.unchecked_transaction()?;
    let cur = snapshot(conn, s, gid)?;
    if c["loser_op"] == "del" {
        if let Some(cur) = &cur {
            add_conflict(conn, tbl, gid, "replaced", "put", cur.hlc.as_deref(), cur.origin.as_deref(), Some(&cur.row), None, "cancellata con il ripristino di un conflitto")?;
        }
        conn.execute(&format!("DELETE FROM {tbl} WHERE gid = ?1"), [gid])?;
    } else {
        let row: Value = serde_json::from_str(c["loser_row"].as_str().unwrap_or("null")).map_err(|_| CoreError::new("not_restorable", "Versione non leggibile"))?;
        let vals = match unpack_row(conn, s, &row)? {
            Unpacked::Values(v) => with_diary_status(conn, s, gid, &row, v)?,
            Unpacked::Missing(g, p) => return Err(CoreError::new("not_restorable", format!("Non si può ripristinare: manca {p} {g}"))),
        };
        if let Some(cur) = &cur {
            if cur.row != row {
                add_conflict(conn, tbl, gid, "replaced", "put", cur.hlc.as_deref(), cur.origin.as_deref(), Some(&cur.row), None, "sostituita dal ripristino di un conflitto")?;
            }
        }
        write_row(conn, s, gid, vals, None).map_err(|e| CoreError::new("not_restorable", format!("Non si può ripristinare: {e}")))?;
    }
    conn.execute("UPDATE _sync_conflicts SET restored_at = ?1 WHERE id = ?2", (now_label(), id))?;
    tx.commit()?;
    Ok(json!({ "restored": true, "tbl": tbl, "gid": gid }))
}

// ---------- Impronta dei contenuti ----------

/// Contenuto sincronizzabile dell'archivio, indipendente dagli id locali (riferimenti come gid, senza
/// orologi): due archivi che hanno scambiato i pacchetti devono dare lo stesso risultato.
fn content(conn: &Connection) -> CoreResult<BTreeMap<String, Vec<Value>>> {
    let mut out = BTreeMap::new();
    for s in specs(conn)? {
        let filt = s.filter_sql("t").unwrap_or_else(|| "1".into());
        let mut list = Vec::new();
        for r in rows(conn, &format!("SELECT * FROM {} AS t WHERE {filt} ORDER BY gid", s.name), [])? {
            let mut p = pack_row(conn, &s, &r)?;
            p["gid"] = r["gid"].clone();
            list.push(p);
        }
        if !list.is_empty() {
            out.insert(s.name.clone(), list);
        }
    }
    Ok(out)
}

fn digest(conn: &Connection, full: bool) -> CoreResult<Value> {
    let c = content(conn)?;
    let text = serde_json::to_string(&c)?;
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in text.bytes() {
        h ^= b as u64;
        h = h.wrapping_mul(0x0100_0000_01b3);
    }
    let counts: BTreeMap<&String, usize> = c.iter().map(|(k, v)| (k, v.len())).collect();
    let mut out = json!({ "digest": format!("{h:016x}"), "counts": counts });
    if full {
        out["content"] = json!(c);
    }
    Ok(out)
}

fn status(conn: &Connection) -> CoreResult<Value> {
    let n = |sql: &str| -> CoreResult<i64> { Ok(conn.query_row(sql, [], |r| r.get(0))?) };
    Ok(json!({
        "device": device_id(conn)?,
        "format_version": FORMAT_VERSION,
        "clock": conn.query_row(&format!("SELECT {HLC}"), [], |r| r.get::<_, String>(0))?,
        "log_cursor": n("SELECT COALESCE(MAX(seq), 0) FROM _sync_log")?,
        "tombstones": n("SELECT COUNT(*) FROM _sync_tomb")?,
        "conflicts_open": n("SELECT COUNT(*) FROM _sync_conflicts WHERE restored_at IS NULL")?,
        "pending": n("SELECT COUNT(*) FROM _sync_pending")?,
        "seen": seen_map(conn)?,
        "link": link::link_status(conn)?,
    }))
}

// ---------- Comandi ----------

/// - `export_since {since?}` → pacchetto con le modifiche dopo il punto `since` del registro (0 = tutto);
///   `cursor` nel pacchetto è il punto da passare la volta dopo.
/// - `apply {packet}` → {applied, skipped, conflicts, pending, rejected}. Idempotente.
/// - `conflicts.list {all?}` → versioni perdenti (di default solo quelle non ripristinate).
/// - `conflicts.restore {id}` → rimette la versione perdente come nuova modifica locale.
/// - `status` → dispositivo, orologio, punto del registro, conteggi. `digest {full?}` → impronta del contenuto.
fn handle(conn: &Connection, cmd: &str, args: &Value) -> CoreResult<Value> {
    if let Some(r) = link::handle_link(conn, cmd, args) {
        return r;
    }
    if let Some(r) = net::handle_net(conn, cmd, args).or_else(|| net::handle_host(cmd, args)) {
        return r;
    }
    if let Some(r) = copy::handle_copy(conn, cmd, args) {
        return r;
    }
    if cmd == "run" {
        return net::run_with(&|c, a| dispatch(conn, c, a), args);
    }
    match cmd {
        "export_since" => {
            let lim = match (args["limit"].as_u64(), args["max_bytes"].as_u64()) {
                (None, None) => NO_LIMIT,
                (r, b) => Limit { rows: r.map_or(usize::MAX, |x| x.max(1) as usize), bytes: b.map_or(usize::MAX, |x| x as usize) },
            };
            export_since(conn, args["since"].as_i64().unwrap_or(0), lim, &[])
        }
        "apply" => {
            let p = match &args["packet"] {
                Value::String(t) => serde_json::from_str(t)?,
                Value::Null => return Err(CoreError::arg("packet")),
                other => other.clone(),
            };
            apply(conn, &p)
        }
        "conflicts.list" => {
            let all = args["all"].as_bool().unwrap_or(false);
            let sql = format!("SELECT * FROM _sync_conflicts {} ORDER BY id DESC", if all { "" } else { "WHERE restored_at IS NULL" });
            let hidden = if cfg!(feature = "store") { health_tables() } else { Vec::new() };
            Ok(json!(rows(conn, &sql, [])?.iter().filter(|r| !hidden.contains(&r["tbl"].as_str().unwrap_or(""))).map(conflict_json).collect::<Vec<_>>()))
        }
        "conflicts.restore" => restore(conn, crate::store::i(args, "id")?),
        "removed.get" => removed::get(conn),
        "removed.restore" => removed::restore_all(conn),
        "erase.asked" => Ok(json!({ "asked": !erase_asked(conn)?.is_empty() })),
        "erase.confirm" => erase_answer(conn, true),
        "erase.refuse" => erase_answer(conn, false),
        "status" => status(conn),
        "digest" => digest(conn, args["full"].as_bool().unwrap_or(false)),
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: sync.{cmd}"))),
    }
}

/// Nelle prove dello scambio: il consenso a pasti e allenamenti c'è già, uguale ovunque.
#[cfg(test)]
pub(crate) fn consent_for_tests(conn: &Connection) {
    conn.execute("INSERT INTO privacy_choices (purpose, granted, at, version, text_hash, gid, edition) VALUES ('daily', 1, '2026-12-01T00:00:00', ?1, '', 'prova-daily', ?2)", (crate::privacy::VERSION, crate::privacy::EDITION)).unwrap();
}

#[cfg(test)]
mod tests;
#[cfg(test)]
mod tests_s1;
#[cfg(test)]
mod tests_erase;
#[cfg(test)]
mod tests_net;
#[cfg(test)]
mod tests_copy;
#[cfg(test)]
mod tests_privacy;
#[cfg(test)]
mod tests_context;
#[cfg(test)]
mod tests_store;
#[cfg(test)]
mod tests_given;
#[cfg(test)]
mod tests_review;
#[cfg(test)]
mod tests_removed;
#[cfg(test)]
mod tests_plans;
#[cfg(test)]
mod tests_restore;
