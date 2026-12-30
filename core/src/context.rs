//! Contesto strutturato (abitudini, preferenze, vincoli, eventi, routine, note): la memoria
//! condivisa fra la persona e le sue IA, con la persona come unica fonte di verità.
//!
//! Regole madri (nota «Abitudini e note strutturate», 13-12-2026):
//! - Solo le note `confirmed` guidano piani e proposte: `context.resolve` è lo strumento chiave
//!   e restituisce, per data e area, l'insieme effettivo con eccezioni applicate, conflitti
//!   segnalati e ricevuta `id`+`version` di ogni nota usata.
//! - Un agente propone (`context.propose`, sempre con anteprima), non si auto-conferma:
//!   `confirm`/`reject`/`update`/`restore`/`import` e il forget definitivo non sono strumenti
//!   MCP (vedi `WITHHELD` in wellcraft-mcp): li chiama solo l'app dopo un sì esplicito
//!   (`explicit: true`). Il forget ordinario via MCP segue la grammatica delle cancellazioni
//!   (anteprima, poi `preview: false` dopo il sì in chat) ed è reversibile con `restore`.
//! - Ogni modifica è una versione nuova (una riga per versione, `supersedes_version` alla
//!   precedente): la storia resta leggibile finché la persona non chiede di dimenticare
//!   davvero (`forget` con `hard: true`), che rimuove contenuto e storia.
//! - Privacy per area con i permessi esistenti (Impostazioni → La tua IA): le note `health` stanno in
//!   tabelle separate (`context_health_notes`, `context_health_note_events`) registrate fra le
//!   tabelle sensibili di `sync::sensitive_tables`, così seguono gli stessi consensi, filtri e
//!   cancellazioni di Salute. Le altre aree (`nutrition`, `pantry`, `training`, `general`)
//!   stanno in `context_notes`/`context_note_events` e viaggiano come pasti e allenamenti.
//!   Il cancello per area degli strumenti MCP è in wellcraft-mcp (`Area::Context` dinamica);
//!   qui il nucleo applica `allowed_areas` quando il collegamento lo inietta (mai il client).
//!
//! Codici canonici, non testi: `kind`/`area`/`status`, i pasti in `scope.meals`
//! (`breakfast|lunch|dinner|snack`, accettati anche Colazione/Pranzo/Cena/Spuntino in
//! ingresso) e le chiavi di `structured` sono stabili fra lingue; i testi li traduce l'app
//! Titolo e corpo sono parole della persona: non si traducono.

use crate::store::rows;
use crate::{Area, CoreError, CoreResult};
use chrono::{Datelike, NaiveDate};
use rusqlite::{Connection, OptionalExtension};
use serde_json::{json, Value};
use std::collections::BTreeMap;

const KINDS: &[&str] = &["habit", "preference", "constraint", "event", "routine", "note"];
const AREAS: &[&str] = &["nutrition", "training", "pantry", "health", "general"];
/// `rejected` si aggiunge ai cinque stati della specifica: una proposta rifiutata non è una
/// nota dimenticata né scaduta, e la storia deve dirlo. `resolve` lo ignora come gli altri
/// stati non confermati.
const STATUSES: &[&str] = &[
    "proposed",
    "confirmed",
    "expired",
    "superseded",
    "forgotten",
    "rejected",
];

pub const AREA: Area = Area {
    name: "context",
    // Chiave (note_key, version), senza id locale: la sincronizzazione ne ricava lo stesso id globale su ogni dispositivo.
    migrations: &[concat!(
        "CREATE TABLE context_notes (",
        "note_key TEXT NOT NULL, version INTEGER NOT NULL,",
        "supersedes_version INTEGER, kind TEXT NOT NULL, area TEXT NOT NULL, title TEXT NOT NULL, body TEXT,",
        "structured TEXT NOT NULL DEFAULT '{}', scope TEXT NOT NULL DEFAULT '{}',",
        "valid_from TEXT, valid_to TEXT, recurrence TEXT, exceptions TEXT NOT NULL DEFAULT '[]',",
        "priority INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL,",
        "source TEXT NOT NULL, source_ref TEXT, confidence REAL, review_by TEXT,",
        "created_at TEXT NOT NULL, updated_at TEXT NOT NULL, confirmed_at TEXT, confirmed_by TEXT,",
        "PRIMARY KEY (note_key, version));",
        "CREATE INDEX context_notes_status ON context_notes (status, area);",
        "CREATE TABLE context_health_notes (",
        "note_key TEXT NOT NULL, version INTEGER NOT NULL,",
        "supersedes_version INTEGER, kind TEXT NOT NULL, area TEXT NOT NULL, title TEXT NOT NULL, body TEXT,",
        "structured TEXT NOT NULL DEFAULT '{}', scope TEXT NOT NULL DEFAULT '{}',",
        "valid_from TEXT, valid_to TEXT, recurrence TEXT, exceptions TEXT NOT NULL DEFAULT '[]',",
        "priority INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL,",
        "source TEXT NOT NULL, source_ref TEXT, confidence REAL, review_by TEXT,",
        "created_at TEXT NOT NULL, updated_at TEXT NOT NULL, confirmed_at TEXT, confirmed_by TEXT,",
        "PRIMARY KEY (note_key, version));",
        "CREATE TABLE context_note_events (id INTEGER PRIMARY KEY, note_key TEXT NOT NULL, version INTEGER,",
        "event TEXT NOT NULL, actor TEXT NOT NULL, at TEXT NOT NULL, detail TEXT);",
        "CREATE TABLE context_health_note_events (id INTEGER PRIMARY KEY, note_key TEXT NOT NULL, version INTEGER,",
        "event TEXT NOT NULL, actor TEXT NOT NULL, at TEXT NOT NULL, detail TEXT);",
        // Stato della nota, una riga per nota: la versione confermata corrente e «dimenticata». Vince l'ultima
        // scrittura e la perdente resta fra i conflitti di sincronizzazione.
        "CREATE TABLE context_note_heads (note_key TEXT PRIMARY KEY, version INTEGER, forgotten INTEGER NOT NULL DEFAULT 0);",
        "CREATE TABLE context_health_note_heads (note_key TEXT PRIMARY KEY, version INTEGER, forgotten INTEGER NOT NULL DEFAULT 0);",
        // Note eliminate per sempre: solo la chiave, mai tolta. Ferma ogni versione della nota, anche futura.
        "CREATE TABLE context_note_erasures (note_key TEXT PRIMARY KEY);",
        "CREATE TABLE context_health_note_erasures (note_key TEXT PRIMARY KEY);",
    )],
    tables: &[
        "context_notes",
        "context_note_events",
        "context_health_notes",
        "context_health_note_events",
        "context_note_heads",
        "context_health_note_heads",
        "context_note_erasures",
        "context_health_note_erasures",
    ],
    handle,
    summary,
    seed_demo,
};

/// Per regime di consenso (Salute separata, vedi intestazione): versioni, eventi, stato della nota, note eliminate per sempre.
const SETS: [[&str; 4]; 2] = [
    ["context_notes", "context_note_events", "context_note_heads", "context_note_erasures"],
    ["context_health_notes", "context_health_note_events", "context_health_note_heads", "context_health_note_erasures"],
];

fn set_of(area: &str) -> &'static [&'static str; 4] {
    &SETS[usize::from(area == "health")]
}

/// (tabella note, tabella eventi) per area.
fn tables(area: &str) -> (&'static str, &'static str) {
    (set_of(area)[0], set_of(area)[1])
}

// ---------- Archivi nati con la prima stesura ----------

/// La prima stesura delle note aveva lo stesso numero di migrazione e tabelle diverse: un `id`
/// locale, «dimenticata» scritta sulle versioni (`status_before_forget`), niente righe di stato né note eliminate per
/// sempre. Là la migrazione risulta già fatta e non si ripete: qui si portano le tabelle alla forma di adesso.
/// Si riconosce dallo schema e su ogni altro archivio non fa nulla. Le righe tengono orologio e origine: due dispositivi
/// aggiornati in momenti diversi arrivano alle stesse righe, senza conflitti e senza coprire modifiche più recenti.
/// Limite: di una nota eliminata per sempre allora resta solo la lapide con il vecchio id, che non dice quale nota era.
pub(crate) fn upgrade_first_draft(conn: &Connection) -> CoreResult<()> {
    if !table_exists(conn, SETS[0][0])? {
        return Ok(());
    }
    let old = |t: &str| has_column(conn, t, "status_before_forget");
    let mut todo = false;
    for set in &SETS {
        todo |= old(set[0])?;
        for t in set {
            todo |= !table_exists(conn, t)?;
        }
    }
    if !todo {
        return Ok(());
    }
    let tx = conn.unchecked_transaction()?;
    crate::sync::untracked(conn, || {
        for set in &SETS {
            let was = old(set[0])?;
            if was {
                // Gli indici terrebbero il loro nome, che serve alla tabella nuova.
                conn.execute_batch(&format!(
                    "ALTER TABLE {0} RENAME TO _first_draft; DROP INDEX IF EXISTS {0}_key; DROP INDEX IF EXISTS {0}_status; DROP INDEX IF EXISTS sync_gid_{0};",
                    set[0]
                ))?;
            }
            for t in set {
                if !table_exists(conn, t)? {
                    create(conn, t)?;
                }
            }
            if was {
                carry_over(conn, set)?;
                conn.execute_batch("DROP TABLE _first_draft")?;
            }
        }
        Ok(())
    })?;
    Ok(tx.commit()?)
}

fn has_column(conn: &Connection, t: &str, col: &str) -> CoreResult<bool> {
    Ok(conn.query_row("SELECT EXISTS(SELECT 1 FROM pragma_table_info(?1) WHERE name = ?2)", [t, col], |r| r.get(0))?)
}

/// Crea una tabella dell'area, con i suoi indici, dal testo della migrazione: la forma è scritta in un posto solo.
fn create(conn: &Connection, t: &str) -> CoreResult<()> {
    for sql in AREA.migrations[0].split(';') {
        if sql.starts_with(&format!("CREATE TABLE {t} (")) || sql.starts_with("CREATE INDEX") && sql.contains(&format!(" ON {t} (")) {
            conn.execute_batch(sql)?;
        }
    }
    Ok(())
}

/// Versioni e stato da `_first_draft` alle tabelle di adesso, con i riferimenti nelle tabelle di sincronizzazione.
fn carry_over(conn: &Connection, set: &[&str; 4]) -> CoreResult<()> {
    let [notes, _, heads, _] = set;
    // Prima dell'apertura con la sincronizzazione non ci sono id globali: li darà `sync::install`.
    let synced = has_column(conn, "_first_draft", "gid")?;
    let cols = rows(conn, "SELECT name FROM pragma_table_info(?1) WHERE name <> 'status'", [notes])?
        .iter().filter_map(|r| r["name"].as_str().map(str::to_string)).collect::<Vec<_>>().join(", ");
    let status = "CASE WHEN status = 'forgotten' THEN COALESCE(status_before_forget, 'confirmed') ELSE status END";
    conn.execute_batch(&format!("INSERT INTO {notes} ({cols}, status) SELECT {cols}, {status} FROM _first_draft;
        INSERT INTO {heads} (note_key, version, forgotten)
            SELECT note_key, MAX(CASE WHEN COALESCE(status_before_forget, 'confirmed') = 'confirmed' THEN version END), 1
            FROM _first_draft WHERE status = 'forgotten' GROUP BY note_key;"))?;
    if !synced {
        return Ok(());
    }
    for t in [notes, heads] {
        conn.execute_batch(&format!("ALTER TABLE {t} ADD COLUMN gid TEXT; ALTER TABLE {t} ADD COLUMN hlc TEXT; ALTER TABLE {t} ADD COLUMN origin TEXT;"))?;
    }
    // L'id globale ora è la chiave naturale. L'orologio finisce con il dispositivo che l'ha scritto (`sync::HLC`).
    let gid = |r: &str| format!("'{notes}|' || {r}.note_key || '|' || {r}.version");
    conn.execute_batch(&format!(
        "UPDATE {notes} AS n SET gid = {gid_n}, hlc = o.hlc, origin = o.origin FROM _first_draft o
            WHERE o.note_key = n.note_key AND o.version = n.version AND o.gid IS NOT NULL;
         UPDATE {heads} AS h SET gid = '{heads}|' || h.note_key, hlc = o.hlc, origin = substr(o.hlc, 28)
            FROM (SELECT note_key, MAX(hlc) AS hlc FROM _first_draft WHERE status = 'forgotten' GROUP BY note_key) o WHERE o.note_key = h.note_key;
         INSERT INTO _sync_log (tbl, gid, op, hlc, origin) SELECT '{heads}', gid, 'put', hlc, origin FROM {heads} WHERE hlc IS NOT NULL;
         UPDATE _sync_log AS l SET gid = {gid_o} FROM _first_draft o WHERE l.tbl = '{notes}' AND l.gid = o.gid;",
        gid_n = gid("n"), gid_o = gid("o")
    ))?;
    if table_exists(conn, "_sync_local")? {
        // Le note di prova restano solo qui, e con loro il loro stato.
        conn.execute_batch(&format!(
            "INSERT OR IGNORE INTO _sync_local (tbl, gid) SELECT '{heads}', '{heads}|' || o.note_key FROM _first_draft o
                JOIN _sync_local l ON l.tbl = '{notes}' AND l.gid = o.gid WHERE o.status = 'forgotten';
             UPDATE _sync_local AS l SET gid = {gid_o} FROM _first_draft o WHERE l.tbl = '{notes}' AND l.gid = o.gid;",
            gid_o = gid("o")
        ))?;
    }
    // Le versioni scartate conservate nei conflitti: stesso id, e «dimenticata» non è più uno stato della versione.
    conn.execute_batch(&format!(
        "UPDATE _sync_conflicts SET gid = '{notes}|' || json_extract(loser_row, '$.note_key') || '|' || json_extract(loser_row, '$.version'),
            loser_row = json_remove(CASE WHEN json_extract(loser_row, '$.status') = 'forgotten'
                THEN json_set(loser_row, '$.status', COALESCE(json_extract(loser_row, '$.status_before_forget'), 'confirmed')) ELSE loser_row END, '$.status_before_forget')
            WHERE tbl = '{notes}' AND json_extract(loser_row, '$.note_key') IS NOT NULL;"
    ))?;
    Ok(())
}

// ---------- Eliminate per sempre (per la sincronizzazione) ----------

fn table_exists(conn: &Connection, name: &str) -> CoreResult<bool> {
    Ok(conn.query_row("SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?1)", [name], |r| r.get(0))?)
}

/// È il registro delle note eliminate per sempre (di uno dei due regimi)?
pub(crate) fn is_erasure_table(tbl: &str) -> bool {
    SETS.iter().any(|s| s[3] == tbl)
}

/// La nota a cui appartiene una riga di versioni, eventi o stato: dalla riga, altrimenti dall'id globale (chiave naturale,
/// confrontata per intero e mai con `LIKE`: `_` sarebbe un jolly).
fn note_key_of(tbl: &str, gid: &str, row: Option<&Value>) -> Option<String> {
    if let Some(k) = row.and_then(|r| r["note_key"].as_str()) {
        return Some(k.to_string());
    }
    let rest = gid.strip_prefix(tbl)?.strip_prefix('|')?;
    if SETS.iter().any(|s| s[2] == tbl) {
        return Some(rest.to_string());
    }
    let (key, version) = rest.rsplit_once('|')?;
    (SETS.iter().any(|s| s[0] == tbl) && version.parse::<i64>().is_ok()).then(|| key.to_string())
}

/// La riga (di versioni, eventi o stato) appartiene a una nota eliminata per sempre nel suo regime di consenso?
pub(crate) fn erased(conn: &Connection, tbl: &str, gid: &str, row: Option<&Value>) -> CoreResult<bool> {
    let Some(set) = SETS.iter().find(|s| s[..3].contains(&tbl)) else { return Ok(false) };
    let Some(key) = note_key_of(tbl, gid, row) else { return Ok(false) };
    Ok(conn.query_row(&format!("SELECT EXISTS(SELECT 1 FROM {} WHERE note_key = ?1)", set[3]), [&key], |r| r.get(0))?)
}

fn erased_key(conn: &Connection, key: &str) -> CoreResult<bool> {
    for set in &SETS {
        if conn.query_row(&format!("SELECT EXISTS(SELECT 1 FROM {} WHERE note_key = ?1)", set[3]), [key], |r| r.get(0))? {
            return Ok(true);
        }
    }
    Ok(false)
}

/// Le note eliminate per sempre, per chiave.
pub(crate) const ERASURES: [&str; 2] = [SETS[0][3], SETS[1][3]];

/// Dopo un ripristino: toglie di nuovo tutto ciò che il file ha riportato delle note eliminate per sempre.
pub(crate) fn erase_again(conn: &Connection) -> CoreResult<()> {
    crate::sync::untracked(conn, || {
        for t in ERASURES {
            for r in rows(conn, &format!("SELECT note_key FROM {t}"), [])? {
                purge(conn, t, r["note_key"].as_str().unwrap_or(""))?;
            }
        }
        Ok(())
    })
}

/// Toglie una nota eliminata per sempre da questo archivio: versioni, eventi, stato, e le copie nei conflitti e nelle
/// modifiche in attesa. Da chiamare con i trigger spenti: il registro `erasures` basta a dirlo agli altri.
pub(crate) fn purge(conn: &Connection, erasures: &str, key: &str) -> CoreResult<()> {
    let Some(set) = SETS.iter().find(|s| s[3] == erasures) else { return Ok(()) };
    for t in &set[..3] {
        conn.execute(&format!("DELETE FROM {t} WHERE note_key = ?1"), [key])?;
    }
    for (svc, body) in [("_sync_conflicts", "loser_row"), ("_sync_pending", "change")] {
        if !table_exists(conn, svc)? {
            continue;
        }
        let sql = format!("SELECT id, tbl, gid, {body} AS body FROM {svc} WHERE tbl IN (?1, ?2, ?3)");
        for r in rows(conn, &sql, [set[0], set[1], set[2]])? {
            let parsed: Option<Value> = r["body"].as_str().and_then(|t| serde_json::from_str(t).ok());
            let row = if svc == "_sync_pending" { parsed.map(|c| c["row"].clone()) } else { parsed };
            if note_key_of(r["tbl"].as_str().unwrap_or(""), r["gid"].as_str().unwrap_or(""), row.as_ref()).as_deref() == Some(key) {
                if svc == "_sync_conflicts" {
                    conn.execute("DELETE FROM _sync_log WHERE tbl = '_conflict' AND gid = (SELECT ckey FROM _sync_conflicts WHERE id = ?1)", [r["id"].as_i64()])?;
                }
                conn.execute(&format!("DELETE FROM {svc} WHERE id = ?1"), [r["id"].as_i64()])?;
            }
        }
    }
    Ok(())
}

fn now() -> String {
    chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string()
}
fn today() -> NaiveDate {
    chrono::Local::now().date_naive()
}
fn parse_date(v: &Value, name: &str) -> CoreResult<Option<NaiveDate>> {
    match v.as_str() {
        None if v.is_null() => Ok(None),
        Some(s) => NaiveDate::parse_from_str(s, "%Y-%m-%d")
            .map(Some)
            .map_err(|_| CoreError::arg(name)),
        _ => Err(CoreError::arg(name)),
    }
}
fn req_date(a: &Value, name: &str) -> CoreResult<NaiveDate> {
    parse_date(&a[name], name)?.ok_or_else(|| CoreError::arg(name))
}
/// I pasti di un elenco, in codici canonici (le voci che non sono pasti si ignorano).
fn meal_codes(v: &Value) -> Vec<String> {
    v.as_array().map_or_else(Vec::new, |l| l.iter().filter_map(|m| m.as_str().and_then(meal_code)).map(str::to_string).collect())
}
fn meal_code(s: &str) -> Option<&'static str> {
    match s {
        "breakfast" | "Colazione" => Some("breakfast"),
        "lunch" | "Pranzo" => Some("lunch"),
        "dinner" | "Cena" => Some("dinner"),
        "snack" | "Spuntino" => Some("snack"),
        _ => None,
    }
}

// ---------- Validazione e normalizzazione ----------

/// Nota normalizzata pronta da scrivere o da mostrare in anteprima. I campi JSON restano
/// `Value`; in tabella vanno come testo.
fn normalize(a: &Value, base: Option<&Value>) -> CoreResult<Value> {
    let pick = |k: &str| -> Value {
        if a.get(k).is_some() {
            a[k].clone()
        } else {
            base.map_or(Value::Null, |b| b[k].clone())
        }
    };
    let kind = pick("kind");
    let kind = kind.as_str().filter(|k| KINDS.contains(k)).ok_or_else(|| CoreError::arg("kind"))?;
    let area = pick("area");
    let area = area.as_str().filter(|x| AREAS.contains(x)).ok_or_else(|| CoreError::arg("area"))?;
    let title = pick("title");
    let title = title.as_str().map(str::trim).filter(|t| !t.is_empty() && t.chars().count() <= 160)
        .ok_or_else(|| CoreError::arg("title"))?;
    let body = pick("body");
    if !body.is_null() && body.as_str().is_none_or(|b| b.chars().count() > 2000) {
        return Err(CoreError::arg("body"));
    }
    let structured = pick("structured");
    let structured = if structured.is_null() { json!({}) } else { structured };
    if !structured.is_object() {
        return Err(CoreError::arg("structured"));
    }
    check_structured(kind, &structured)?;
    let mut scope = pick("scope");
    if scope.is_null() {
        scope = json!({});
    }
    let scope_obj = scope.as_object_mut().ok_or_else(|| CoreError::arg("scope"))?;
    if let Some(meals) = scope_obj.get("meals") {
        let list = meals.as_array().ok_or_else(|| CoreError::arg("scope.meals"))?;
        let mut codes = Vec::new();
        for m in list {
            let c = m.as_str().and_then(meal_code).ok_or_else(|| CoreError::arg("scope.meals"))?;
            if !codes.contains(&c) {
                codes.push(c);
            }
        }
        scope_obj.insert("meals".into(), json!(codes));
    }
    // Un pasto in `structured.meal` fuori da quelli di `scope.meals` lascerebbe la nota senza un pasto in cui valere.
    if let (Some(m), Some(list)) = (structured["meal"].as_str().and_then(meal_code), scope_obj.get("meals").and_then(Value::as_array)) {
        if !list.is_empty() && !list.iter().any(|x| x == m) {
            return Err(CoreError::new("invalid_argument", "Il pasto di structured.meal non è fra quelli di scope.meals."));
        }
    }
    if let Some(place) = scope_obj.get("place") {
        if place.as_str().is_none_or(|p| p.trim().is_empty() || p.chars().count() > 60) {
            return Err(CoreError::arg("scope.place"));
        }
    }
    let valid_from = parse_date(&pick("valid_from"), "valid_from")?;
    let valid_to = parse_date(&pick("valid_to"), "valid_to")?;
    if let (Some(f), Some(t)) = (valid_from, valid_to) {
        if t < f {
            return Err(CoreError::arg("valid_to"));
        }
    }
    // Un evento senza scadenza è un errore (specifica): non deve inquinare i piani futuri.
    if kind == "event" && valid_to.is_none() {
        return Err(CoreError::new("invalid_argument", "Un evento vuole una data di fine (valid_to)."));
    }
    let recurrence = pick("recurrence");
    let recurrence = if recurrence.is_null() { Value::Null } else { recurrence };
    check_recurrence(&recurrence)?;
    // Un'abitudine senza ricorrenza né finestra è una preferenza: si corregge il tipo, non si rifiuta.
    let kind = if kind == "habit" && recurrence.is_null() && valid_from.is_none() && valid_to.is_none() {
        "preference"
    } else {
        kind
    };
    let exceptions = pick("exceptions");
    let exceptions = if exceptions.is_null() { json!([]) } else { exceptions };
    check_exceptions(&exceptions)?;
    let priority = pick("priority");
    let priority = if priority.is_null() { 0 } else { priority.as_i64().filter(|p| (-100..=100).contains(p)).ok_or_else(|| CoreError::arg("priority"))? };
    let confidence = pick("confidence");
    if !confidence.is_null() && confidence.as_f64().is_none_or(|c| !(0.0..=1.0).contains(&c)) {
        return Err(CoreError::arg("confidence"));
    }
    let review_by = parse_date(&pick("review_by"), "review_by")?;
    // Revisione di default per abitudini e routine confermate: 90 giorni (domanda aperta
    // nella specifica; qui è solo un default modificabile, non una decisione).
    let review_by = review_by.or_else(|| {
        matches!(kind, "habit" | "routine").then(|| today() + chrono::Duration::days(90))
    });
    Ok(json!({
        "kind": kind, "area": area, "title": title,
        "body": if body.as_str().is_some_and(|b| b.trim().is_empty()) { Value::Null } else { body },
        "structured": structured, "scope": scope,
        "valid_from": valid_from.map(|d| d.to_string()), "valid_to": valid_to.map(|d| d.to_string()),
        "recurrence": recurrence, "exceptions": exceptions, "priority": priority,
        "confidence": confidence, "review_by": review_by.map(|d| d.to_string()),
    }))
}

/// Controlli di tipo sui campi strutturati noti per tipo. Campi ignoti: ammessi ma segnalati
/// in anteprima (`structured_unknown`), mai interpretati in silenzio.
fn check_structured(kind: &str, s: &Value) -> CoreResult<()> {
    let num = |k: &str, lo: f64, hi: f64| -> CoreResult<()> {
        match s.get(k) {
            None => Ok(()),
            Some(v) if v.as_f64().is_some_and(|x| (lo..=hi).contains(&x)) => Ok(()),
            _ => Err(CoreError::arg(k)),
        }
    };
    let strs = |k: &str| -> CoreResult<()> {
        match s.get(k) {
            None => Ok(()),
            Some(v) if v.as_array().is_some_and(|l| l.iter().all(Value::is_string)) => Ok(()),
            _ => Err(CoreError::arg(k)),
        }
    };
    match kind {
        "habit" | "routine" => {
            num("portions", 1.0, 12.0)?;
            strs("pairs")?;
            strs("meals")?;
        }
        "event" | "constraint" => {
            num("budget_kcal", 0.0, 10000.0)?;
            if let Some(m) = s.get("meal") {
                if m.as_str().and_then(meal_code).is_none() {
                    return Err(CoreError::arg("meal"));
                }
            }
        }
        _ => {}
    }
    if let Some(k) = s.get("conflict_key") {
        if k.as_str().is_none_or(|x| x.trim().is_empty() || x.chars().count() > 80) {
            return Err(CoreError::arg("conflict_key"));
        }
    }
    Ok(())
}

const KNOWN_STRUCTURED: &[&str] = &[
    "portions", "pairs", "meals", "budget_kcal", "meal", "conflict_key", "place",
    "avoid", "prefer", "exact_quantities", "note",
];

fn check_recurrence(r: &Value) -> CoreResult<()> {
    if r.is_null() {
        return Ok(());
    }
    let o = r.as_object().ok_or_else(|| CoreError::arg("recurrence"))?;
    let weekdays = o.get("weekdays");
    let every = o.get("every_days");
    if weekdays.is_none() && every.is_none() {
        return Err(CoreError::arg("recurrence"));
    }
    if let Some(w) = weekdays {
        let list = w.as_array().ok_or_else(|| CoreError::arg("recurrence.weekdays"))?;
        if list.is_empty() || !list.iter().all(|d| d.as_i64().is_some_and(|d| (1..=7).contains(&d))) {
            return Err(CoreError::arg("recurrence.weekdays"));
        }
    }
    if let Some(e) = every {
        if e.as_i64().is_none_or(|e| !(1..=366).contains(&e)) {
            return Err(CoreError::arg("recurrence.every_days"));
        }
        // Senza ancora, «ogni N giorni» non è calcolabile: serve `anchor` o `valid_from`.
        if o.get("anchor").is_none() {
            return Err(CoreError::arg("recurrence.anchor"));
        }
        parse_date(&o["anchor"], "recurrence.anchor")?;
    }
    Ok(())
}

fn check_exceptions(e: &Value) -> CoreResult<()> {
    let list = e.as_array().ok_or_else(|| CoreError::arg("exceptions"))?;
    for x in list {
        let o = x.as_object().ok_or_else(|| CoreError::arg("exceptions"))?;
        parse_date(&o["date"], "exceptions.date")?.ok_or_else(|| CoreError::arg("exceptions.date"))?;
        if let Some(action) = o.get("action") {
            if !matches!(action.as_str(), Some("skip") | Some("apply")) {
                return Err(CoreError::arg("exceptions.action"));
            }
        }
    }
    Ok(())
}

// ---------- Lettura ----------

fn allowed_areas(a: &Value) -> Option<Vec<String>> {
    a["allowed_areas"].as_array().map(|l| {
        l.iter().filter_map(|x| x.as_str().map(str::to_string)).collect()
    })
}
fn area_allowed(a: &Value, area: &str) -> bool {
    allowed_areas(a).is_none_or(|l| l.iter().any(|x| x == area))
}

/// Riga di tabella → nota JSON pubblica (`id` è la chiave stabile, mai l'id locale).
fn public(row: &Value, on: Option<NaiveDate>) -> Value {
    let parse = |k: &str| -> Value {
        row[k].as_str().and_then(|t| serde_json::from_str(t).ok()).unwrap_or(Value::Null)
    };
    let status = row["status"].as_str().unwrap_or("");
    // Scaduta è uno stato effettivo alla data chiesta, non una scrittura pigra in lettura:
    // le letture MCP girano in query_only e non devono scrivere.
    let expired = status == "confirmed"
        && on.is_some_and(|d| {
            row["valid_to"].as_str().is_some_and(|t| t < d.to_string().as_str())
        });
    json!({
        "id": row["note_key"], "version": row["version"],
        "supersedes_version": row["supersedes_version"],
        "kind": row["kind"], "area": row["area"], "title": row["title"], "body": row["body"],
        "structured": parse("structured"), "scope": parse("scope"),
        "valid_from": row["valid_from"], "valid_to": row["valid_to"],
        "recurrence": parse("recurrence"), "exceptions": parse("exceptions"),
        "priority": row["priority"],
        "status": if expired { "expired" } else { status },
        "source": row["source"], "source_ref": row["source_ref"],
        "confidence": if status == "confirmed" { json!(1) } else { row["confidence"].clone() },
        "review_by": row["review_by"],
        "review_due": on.is_some_and(|d| row["review_by"].as_str().is_some_and(|t| t < d.to_string().as_str())),
        "created_at": row["created_at"], "updated_at": row["updated_at"],
        "confirmed_at": row["confirmed_at"], "confirmed_by": row["confirmed_by"],
    })
}

/// Tutte le versioni visibili secondo `allowed_areas` (Salute solo se concessa; con Salute
/// spenta le sue tabelle appaiono vuote dal collegamento, qui resta il filtro per area).
fn all_versions(conn: &Connection, a: &Value) -> CoreResult<Vec<Value>> {
    let mut out = Vec::new();
    for area in ["nutrition", "health"] {
        let (notes, _) = tables(area);
        for row in rows(conn, &format!("SELECT * FROM {notes} ORDER BY note_key, version"), [])? {
            if area_allowed(a, row["area"].as_str().unwrap_or("")) {
                out.push(row);
            }
        }
    }
    Ok(out)
}

fn versions_of(conn: &Connection, a: &Value, id: &str) -> CoreResult<Vec<Value>> {
    Ok(all_versions(conn, a)?
        .into_iter()
        .filter(|r| r["note_key"] == id)
        .collect())
}

fn version_no(r: &Value) -> i64 {
    r["version"].as_i64().unwrap_or(0)
}

fn next_version(versions: &[Value], head: Option<&Value>) -> i64 {
    versions.iter().map(version_no).chain(head.and_then(|h| h["version"].as_i64())).max().unwrap_or(0) + 1
}

/// Com'è una nota adesso. È una funzione pura delle sue righe (versioni e riga di stato) e vale per elenco, scheda,
/// proposte, riepilogo e resolve: due dispositivi con le stesse righe vedono la stessa nota.
struct Note<'a> {
    /// La confermata corrente: quella indicata dalla riga di stato, se c'è ed è confermata; altrimenti (riga di stato non
    /// ancora arrivata, import, dati di prova) la confermata con la versione più alta. Mai una proposta né una rifiutata.
    confirmed: Option<&'a Value>,
    /// L'unica proposta da decidere: fra quelle fatte sulla confermata corrente (o, senza confermata, su nessuna base) la
    /// più recente, se è ancora in attesa. Le altre sono superate per derivazione: non si mostrano, non si contano, non si
    /// decidono. Una nota dimenticata non ne ha.
    pending: Option<&'a Value>,
    /// La proposta da decidere anche se la nota è dimenticata: torna in attesa con il ripristino.
    waiting: Option<&'a Value>,
    forgotten: bool,
    last: &'a Value,
}

fn state<'a>(versions: &'a [Value], head: Option<&Value>) -> Option<Note<'a>> {
    let last = versions.iter().max_by_key(|r| version_no(r))?;
    let confirmed_rows = || versions.iter().filter(|r| r["status"] == "confirmed");
    let pointed = head.and_then(|h| h["version"].as_i64()).and_then(|v| confirmed_rows().find(|r| version_no(r) == v));
    let confirmed = pointed.or_else(|| confirmed_rows().max_by_key(|r| version_no(r)));
    let base = confirmed.map(version_no);
    let newest = versions
        .iter()
        .filter(|r| r["status"] != "confirmed" && r["supersedes_version"].as_i64() == base)
        .max_by_key(|r| version_no(r));
    let forgotten = head.is_some_and(|h| h["forgotten"].as_i64() == Some(1));
    let waiting = newest.filter(|r| r["status"] == "proposed");
    Some(Note { confirmed, pending: waiting.filter(|_| !forgotten), waiting, forgotten, last })
}

impl<'a> Note<'a> {
    /// Lo stato da mostrare di una versione, derivato: la confermata corrente, la proposta da decidere, il resto superato o rifiutato.
    fn shown_status(&self, r: &Value) -> &'static str {
        let is = |x: Option<&Value>| x.is_some_and(|x| version_no(x) == version_no(r));
        match r["status"].as_str().unwrap_or("") {
            _ if is(self.confirmed) => "confirmed",
            _ if is(self.waiting) => "proposed",
            "rejected" => "rejected",
            _ => "superseded",
        }
    }
    /// La voce della nota: la confermata (anche quando è dimenticata); senza confermata la proposta da decidere; senza
    /// nemmeno quella l'ultima versione, rifiutata o superata, perché la nota resti visibile e si possa eliminare.
    fn main(&self) -> (&'a Value, &'static str) {
        match (self.forgotten, self.confirmed, self.pending) {
            (true, c, _) => (c.unwrap_or(self.last), "forgotten"),
            (false, Some(c), _) => (c, "confirmed"),
            (false, None, Some(p)) => (p, "proposed"),
            _ => (self.last, self.shown_status(self.last)),
        }
    }
    /// La proposta da decidere accanto alla confermata.
    fn beside(&self) -> Option<&'a Value> {
        self.pending.filter(|_| self.confirmed.is_some())
    }
}

fn public_as(row: &Value, on: Option<NaiveDate>, status: &str) -> Value {
    let mut r = row.clone();
    r["status"] = json!(status);
    public(&r, on)
}

/// Righe di stato delle note, per chiave (Salute solo se concessa).
fn heads(conn: &Connection, a: &Value) -> CoreResult<BTreeMap<String, Value>> {
    let mut out = BTreeMap::new();
    for area in ["nutrition", "health"] {
        if area == "health" && !area_allowed(a, "health") {
            continue;
        }
        for r in rows(conn, &format!("SELECT note_key, version, forgotten FROM {}", set_of(area)[2]), [])? {
            out.insert(r["note_key"].as_str().unwrap_or("").to_string(), r);
        }
    }
    Ok(out)
}

fn head_of(conn: &Connection, a: &Value, id: &str) -> CoreResult<Option<Value>> {
    Ok(heads(conn, a)?.remove(id))
}

/// Versioni raggruppate per nota, con la riga di stato.
fn by_note(conn: &Connection, a: &Value) -> CoreResult<BTreeMap<String, (Vec<Value>, Option<Value>)>> {
    let mut out: BTreeMap<String, (Vec<Value>, Option<Value>)> = BTreeMap::new();
    for row in all_versions(conn, a)? {
        out.entry(row["note_key"].as_str().unwrap_or("").into()).or_default().0.push(row);
    }
    let mut heads = heads(conn, a)?;
    for (key, (_, head)) in out.iter_mut() {
        *head = heads.remove(key);
    }
    Ok(out)
}

/// Area di una nota, per il cancello MCP. Non espone contenuto.
fn area_of(conn: &Connection, id: &str) -> CoreResult<Value> {
    for area in ["nutrition", "health"] {
        let (notes, _) = tables(area);
        let found: Option<String> = conn
            .query_row(
                &format!("SELECT area FROM {notes} WHERE note_key = ?1 ORDER BY version DESC LIMIT 1"),
                [id],
                |r| r.get(0),
            )
            .optional()?;
        if let Some(area) = found {
            return Ok(json!({ "id": id, "area": area }));
        }
    }
    Err(CoreError::not_found("nota di contesto"))
}

fn list(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let on = parse_date(&a["date"], "date")?.or_else(|| Some(today()));
    // Di ogni nota si mostra la voce; una proposta in attesa su una nota confermata si aggiunge accanto.
    let mut notes: Vec<Value> = Vec::new();
    for (versions, head) in by_note(conn, a)?.values() {
        let Some(n) = state(versions, head.as_ref()) else { continue };
        let (row, status) = n.main();
        notes.push(public_as(row, on, status));
        notes.extend(n.beside().map(|p| public_as(p, on, "proposed")));
    }
    for (key, field) in [("area", "area"), ("kind", "kind"), ("status", "status")] {
        if let Some(want) = a[key].as_str() {
            notes.retain(|n| n[field] == want);
        }
    }
    if a["status"].is_null() && a["date"].is_string() {
        notes.retain(|n| n["status"] == "confirmed");
    }
    notes.sort_by(|x, y| {
        (x["area"].as_str(), x["status"].as_str(), x["title"].as_str())
            .cmp(&(y["area"].as_str(), y["status"].as_str(), y["title"].as_str()))
    });
    Ok(json!({ "notes": notes }))
}

fn get(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let id = a["id"].as_str().ok_or_else(|| CoreError::arg("id"))?;
    let versions = versions_of(conn, a, id)?;
    if versions.is_empty() {
        return Err(CoreError::not_found("nota di contesto"));
    }
    let on = Some(today());
    let state_row = head_of(conn, a, id)?;
    let n = state(&versions, state_row.as_ref()).ok_or_else(|| CoreError::not_found("nota di contesto"))?;
    let (head, status) = n.main();
    let mut out = json!({ "note": public_as(head, on, status), "pending": n.beside().map(|r| public_as(r, on, "proposed")) });
    if a["history"] == true {
        out["history"] = json!(versions.iter().map(|r| public_as(r, on, n.shown_status(r))).collect::<Vec<_>>());
        let (_, events) = tables(head["area"].as_str().unwrap_or("general"));
        out["events"] = json!(rows(
            conn,
            &format!("SELECT version, event, actor, at, detail FROM {events} WHERE note_key = ?1 ORDER BY id"),
            [id],
        )?);
    }
    Ok(out)
}

// ---------- Resolve: l'insieme effettivo per data e area ----------

fn applies_on(note: &Value, date: NaiveDate) -> (bool, bool) {
    // → (applicabile, forzata da eccezione datata)
    let ds = date.to_string();
    if note["valid_from"].as_str().is_some_and(|f| ds.as_str() < f)
        || note["valid_to"].as_str().is_some_and(|t| ds.as_str() > t)
    {
        return (false, false);
    }
    for e in note["exceptions"].as_array().into_iter().flatten() {
        if e["date"] == ds {
            return match e["action"].as_str() {
                Some("apply") => (true, true),
                _ => (false, false),
            };
        }
    }
    let r = &note["recurrence"];
    if r.is_null() {
        return (true, false);
    }
    if let Some(days) = r["weekdays"].as_array() {
        let wd = date.weekday().num_days_from_monday() as i64 + 1;
        if !days.iter().any(|d| d.as_i64() == Some(wd)) {
            return (false, false);
        }
    }
    if let Some(every) = r["every_days"].as_i64() {
        let anchor = r["anchor"].as_str().and_then(|s| NaiveDate::parse_from_str(s, "%Y-%m-%d").ok());
        match anchor {
            Some(anchor) if (date - anchor).num_days().rem_euclid(every) == 0 => {}
            _ => return (false, false),
        }
    }
    (true, false)
}

fn scope_matches(note: &Value, meal: Option<&str>, place: Option<&str>) -> bool {
    if let Some(meal) = meal {
        if let Some(meals) = note["scope"]["meals"].as_array() {
            if !meals.is_empty() && !meals.iter().any(|m| m == meal) {
                return false;
            }
        }
        if let Some(m) = note["structured"]["meal"].as_str().and_then(meal_code) {
            if m != meal {
                return false;
            }
        }
        let listed = meal_codes(&note["structured"]["meals"]);
        if !listed.is_empty() && !listed.iter().any(|m| m == meal) {
            return false;
        }
    }
    if let Some(place) = place {
        if let Some(p) = note["scope"]["place"].as_str() {
            if p != place {
                return false;
            }
        }
    }
    true
}

/// Precedenza dichiarata: eccezione datata > evento > vincolo > abitudine/routine >
/// preferenza > nota; a parità scope più specifico, poi priorità, poi conferma più recente.
fn rank(note: &Value, forced: bool) -> (i64, i64, i64) {
    let base = if forced {
        60
    } else {
        match note["kind"].as_str().unwrap_or("") {
            "event" => 50,
            "constraint" => 40,
            "habit" | "routine" => 30,
            "preference" => 20,
            _ => 10,
        }
    };
    let specificity = ["meals", "place"]
        .iter()
        .filter(|k| !note["scope"][*k].is_null())
        .count() as i64
        + i64::from(!note["valid_to"].is_null());
    (base, specificity, note["priority"].as_i64().unwrap_or(0))
}

/// Incompatibilità dichiarata o evidente: stessa `conflict_key`, oppure stesso campo
/// strutturato esclusivo con valori diversi, a scope sovrapposto e stessa area.
fn incompatible(x: &Value, y: &Value) -> Option<String> {
    if x["area"] != y["area"] || x["id"] == y["id"] {
        return None;
    }
    let meals = |n: &Value| -> Vec<String> {
        // Il pasto può stare nello scopo, in `structured.meal` (eventi e vincoli) o in `structured.meals` (abitudini e routine).
        let one = n["structured"]["meal"].as_str().and_then(meal_code).map(|m| vec![m.to_string()]);
        let scope = meal_codes(&n["scope"]["meals"]);
        one.unwrap_or(if scope.is_empty() { meal_codes(&n["structured"]["meals"]) } else { scope })
    };
    let (mx, my) = (meals(x), meals(y));
    if !mx.is_empty() && !my.is_empty() && !mx.iter().any(|m| my.contains(m)) {
        return None;
    }
    if let (Some(px), Some(py)) = (x["scope"]["place"].as_str(), y["scope"]["place"].as_str()) {
        if px != py {
            return None;
        }
    }
    let kx = x["structured"]["conflict_key"].as_str();
    if kx.is_some() && kx == y["structured"]["conflict_key"].as_str() {
        return Some(format!("conflict_key:{}", kx.unwrap()));
    }
    for field in ["budget_kcal", "portions"] {
        let (vx, vy) = (&x["structured"][field], &y["structured"][field]);
        if !vx.is_null() && !vy.is_null() && vx != vy {
            return Some(field.into());
        }
    }
    None
}

fn resolve(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let date = req_date(a, "date")?;
    let meal = match a["meal"].as_str() {
        None => None,
        Some(m) => Some(meal_code(m).ok_or_else(|| CoreError::arg("meal"))?),
    };
    let place = a["place"].as_str();
    let mut applicable: Vec<Value> = Vec::new();
    let mut review_due: Vec<Value> = Vec::new();
    for (versions, head) in by_note(conn, a)?.values() {
        // Una sola versione per nota, anche se due dispositivi ne hanno confermate due senza saperlo.
        let Some(row) = state(versions, head.as_ref()).filter(|n| !n.forgotten).and_then(|n| n.confirmed) else { continue };
        if let Some(area) = a["area"].as_str() {
            if row["area"] != area {
                continue;
            }
        }
        let note = public_as(row, Some(date), "confirmed");
        if note["status"] == "expired" {
            continue;
        }
        let (applies, forced) = applies_on(&note, date);
        if !applies || !scope_matches(&note, meal, place) {
            continue;
        }
        let mut note = note;
        note["forced_by_exception"] = json!(forced);
        // Revisione scaduta: un vincolo forte non si applica in automatico finché la persona
        // non lo rinnova; il resto si applica ma resta segnalato.
        if note["review_due"] == true {
            review_due.push(json!({ "id": note["id"], "version": note["version"],
                "title": note["title"], "review_by": note["review_by"],
                "applied": !matches!(note["kind"].as_str(), Some("constraint") | Some("event")) }));
            if matches!(note["kind"].as_str(), Some("constraint") | Some("event")) {
                continue;
            }
        }
        applicable.push(note);
    }
    applicable.sort_by(|x, y| {
        rank(y, y["forced_by_exception"] == true)
            .cmp(&rank(x, x["forced_by_exception"] == true))
            .then_with(|| y["confirmed_at"].as_str().cmp(&x["confirmed_at"].as_str()))
    });
    // Conflitti: vince solo una precedenza strettamente maggiore; a parità restano entrambe
    // marcate e chi pianifica deve chiedere, non scegliere in silenzio.
    let mut conflicts = Vec::new();
    let mut overridden = Vec::new();
    let mut conflicted: Vec<String> = Vec::new();
    for i in 0..applicable.len() {
        for j in (i + 1)..applicable.len() {
            let (x, y) = (&applicable[i], &applicable[j]);
            let Some(why) = incompatible(x, y) else { continue };
            let rx = rank(x, x["forced_by_exception"] == true);
            let ry = rank(y, y["forced_by_exception"] == true);
            let winner = if rx > ry {
                Some(x["id"].clone())
            } else if ry > rx {
                Some(y["id"].clone())
            } else {
                None
            };
            if let Some(w) = &winner {
                let loser = if *w == x["id"] { y } else { x };
                overridden.push(json!({ "id": loser["id"], "version": loser["version"],
                    "title": loser["title"], "overridden_by": w, "why": why }));
            } else {
                conflicted.push(x["id"].as_str().unwrap_or("").into());
                conflicted.push(y["id"].as_str().unwrap_or("").into());
            }
            conflicts.push(json!({
                "a": { "id": x["id"], "version": x["version"], "title": x["title"] },
                "b": { "id": y["id"], "version": y["version"], "title": y["title"] },
                "why": why, "winner": winner,
                "needs_user_decision": winner.is_none(),
            }));
        }
    }
    let overridden_ids: Vec<Value> = overridden.iter().map(|o| o["id"].clone()).collect();
    applicable.retain(|n| !overridden_ids.contains(&n["id"]));
    for note in &mut applicable {
        note["conflict"] = json!(conflicted.contains(&note["id"].as_str().unwrap_or("").to_string()));
    }
    let receipt: Vec<Value> = applicable
        .iter()
        .map(|n| json!({ "id": n["id"], "version": n["version"] }))
        .collect();
    Ok(json!({
        "date": date.to_string(), "area": a["area"], "meal": meal, "place": place,
        "notes": applicable, "conflicts": conflicts, "overridden": overridden,
        "review_due": review_due, "receipt": receipt,
    }))
}

fn conflicts(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let r = resolve(conn, a)?;
    Ok(json!({ "date": r["date"], "conflicts": r["conflicts"], "overridden": r["overridden"] }))
}

// ---------- Scritture ----------

fn event(conn: &Connection, area: &str, id: &str, version: Option<i64>, what: &str, actor: &str, detail: Value) -> CoreResult<()> {
    let (_, events) = tables(area);
    // Nel registro vanno solo nomi di campo e stati, mai titolo o corpo: così anche il
    // forget definitivo lascia una traccia senza testo.
    conn.execute(
        &format!("INSERT INTO {events} (note_key, version, event, actor, at, detail) VALUES (?1,?2,?3,?4,?5,?6)"),
        (id, version, what, actor, now(), detail.to_string()),
    )?;
    Ok(())
}

fn insert_version(conn: &Connection, id: &str, version: i64, supersedes: Option<i64>, note: &Value, status: &str, source: &str, source_ref: Option<&str>) -> CoreResult<()> {
    let (notes, _) = tables(note["area"].as_str().unwrap_or("general"));
    let confirmed = status == "confirmed";
    conn.execute(
        &format!("INSERT INTO {notes} (note_key, version, supersedes_version, kind, area, title, body,
            structured, scope, valid_from, valid_to, recurrence, exceptions, priority, status,
            source, source_ref, confidence, review_by, created_at, updated_at, confirmed_at, confirmed_by)
            VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?17,?18,?19,?20,?20,?21,?22)"),
        rusqlite::params![
            id, version, supersedes, note["kind"].as_str(), note["area"].as_str(),
            note["title"].as_str(), note["body"].as_str(),
            note["structured"].to_string(), note["scope"].to_string(),
            note["valid_from"].as_str(), note["valid_to"].as_str(),
            if note["recurrence"].is_null() { None } else { Some(note["recurrence"].to_string()) },
            note["exceptions"].to_string(), note["priority"].as_i64().unwrap_or(0), status,
            source, source_ref,
            if confirmed { None } else { note["confidence"].as_f64() },
            note["review_by"].as_str(), now(),
            if confirmed { Some(now()) } else { None },
            if confirmed { Some("user") } else { None },
        ],
    )?;
    Ok(())
}

/// Scrive la riga di stato della nota (con i trigger: viaggia).
fn set_head(conn: &Connection, area: &str, id: &str, version: Option<i64>, forgotten: bool) -> CoreResult<()> {
    conn.execute(
        &format!("INSERT INTO {} (note_key, version, forgotten) VALUES (?1, ?2, ?3)
                  ON CONFLICT(note_key) DO UPDATE SET version = excluded.version, forgotten = excluded.forgotten", set_of(area)[2]),
        (id, version, i64::from(forgotten)),
    )?;
    Ok(())
}

fn new_id(conn: &Connection) -> CoreResult<String> {
    for _ in 0..8 {
        let id: String = conn.query_row(
            "SELECT 'ctx_' || lower(hex(randomblob(12)))",
            [],
            |r| r.get(0),
        )?;
        if area_of(conn, &id).is_err() && !erased_key(conn, &id)? {
            return Ok(id);
        }
    }
    Err(CoreError::new("store", "Non riesco a dare un id alla nota."))
}

fn diff(from: Option<&Value>, to: &Value) -> Vec<Value> {
    let fields = ["kind", "area", "title", "body", "structured", "scope", "valid_from",
        "valid_to", "recurrence", "exceptions", "priority", "review_by"];
    let mut out = Vec::new();
    for f in fields {
        if from.is_none_or(|b| b[f] != to[f]) {
            out.push(json!({ "field": f, "from": from.map(|b| b[f].clone()), "to": to[f] }));
        }
    }
    out
}

/// Chi propone: il collegamento inietta `source_client` (mai il client, `check` lo rifiuta
/// come parametro); dall'app la fonte è la persona.
fn source_of(a: &Value) -> String {
    match a["source_client"].as_str() {
        Some(client) if !client.trim().is_empty() => format!("agent:{client}"),
        _ => "user".into(),
    }
}

fn propose(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let versions = match a["id"].as_str() {
        Some(id) => versions_of(conn, a, id)?,
        None => Vec::new(),
    };
    if a["id"].is_string() && versions.is_empty() {
        return Err(CoreError::not_found("nota di contesto"));
    }
    let head = match a["id"].as_str() {
        Some(id) => head_of(conn, a, id)?,
        None => None,
    };
    let n = state(&versions, head.as_ref());
    if n.as_ref().is_some_and(|n| n.forgotten) {
        return Err(CoreError::new("not_allowed", "Questa nota è stata dimenticata: ripristinala prima di modificarla."));
    }
    // Si parte dalla confermata corrente, mai da una proposta rifiutata o superata: senza confermata servono i campi
    // obbligatori come per una nota nuova.
    let existing = n.as_ref().and_then(|n| n.confirmed).cloned();
    let base = existing.as_ref().map(|r| public(r, None));
    let note = normalize(a, base.as_ref())?;
    // Cambiare area sposterebbe la nota fra regimi di consenso diversi: si dimentica e si ricrea.
    if versions.first().is_some_and(|v| v["area"] != note["area"]) {
        return Err(CoreError::new("not_allowed", "L'area di una nota non cambia: dimenticala e creane una nuova nell'altra area."));
    }
    if !area_allowed(a, note["area"].as_str().unwrap_or("")) {
        return Err(CoreError::new("not_allowed", "Area non consentita per questa nota."));
    }
    let version = next_version(&versions, head.as_ref());
    let supersedes = existing.as_ref().map(version_no);
    let id = a["id"].as_str().map(str::to_string);
    let mut shown = note.clone();
    shown["id"] = json!(id);
    shown["version"] = json!(version);
    shown["status"] = json!("proposed");
    shown["source"] = json!(source_of(a));
    let unknown: Vec<&str> = note["structured"].as_object().into_iter().flatten()
        .map(|(k, _)| k.as_str())
        .filter(|k| !KNOWN_STRUCTURED.contains(k))
        .collect();
    if a["preview"] != false {
        // Anteprima obbligatoria: esattamente il testo che verrebbe salvato, diff e conflitti
        // che nascerebbero se la persona confermasse.
        let on = parse_date(&a["date"], "date")?.unwrap_or_else(today);
        let mut would_conflict = Vec::new();
        let mut candidate = shown.clone();
        candidate["id"] = json!(id.clone().unwrap_or_else(|| "ctx_new".into()));
        for row in all_versions(conn, a)? {
            if row["status"] != "confirmed" || row["note_key"] == candidate["id"] {
                continue;
            }
            let other = public(&row, Some(on));
            if applies_on(&candidate, on).0 && applies_on(&other, on).0 {
                if let Some(why) = incompatible(&candidate, &other) {
                    would_conflict.push(json!({ "with": other["id"], "title": other["title"], "why": why }));
                }
            }
        }
        return Ok(json!({ "preview": true, "saved": false, "note": shown,
            "diff": diff(base.as_ref(), &note), "would_conflict": would_conflict,
            "structured_unknown": unknown }));
    }
    let id = match id {
        Some(id) => id,
        None => new_id(conn)?,
    };
    let tx = conn.unchecked_transaction()?;
    // La proposta nuova prende il posto di quella in attesa (si decide su una sola) senza riscriverla: lo dice `state`.
    insert_version(conn, &id, version, supersedes, &note, "proposed", &source_of(a), a["source_ref"].as_str())?;
    event(conn, note["area"].as_str().unwrap_or("general"), &id, Some(version), "proposed", &source_of(a), json!({ "fields": diff(base.as_ref(), &note).iter().map(|d| d["field"].clone()).collect::<Vec<_>>() }))?;
    tx.commit()?;
    let saved = versions_of(conn, a, &id)?.into_iter().find(|r| version_no(r) == version).ok_or_else(|| CoreError::not_found("nota di contesto"))?;
    Ok(json!({ "preview": false, "saved": true, "note": public(&saved, Some(today())) }))
}

fn explicit(a: &Value) -> CoreResult<()> {
    if a["explicit"] == true {
        Ok(())
    } else {
        Err(CoreError::new("not_allowed", "Serve un sì esplicito della persona (explicit: true dall'app)."))
    }
}

/// Conferma o rifiuto di una proposta: solo dall'app, solo esplicito, solo l'ultima versione.
fn decide(conn: &Connection, a: &Value, confirm: bool) -> CoreResult<Value> {
    explicit(a)?;
    let id = a["id"].as_str().ok_or_else(|| CoreError::arg("id"))?;
    let version = a["version"].as_i64().ok_or_else(|| CoreError::arg("version"))?;
    let versions = versions_of(conn, a, id)?;
    let target = versions.iter().find(|r| r["version"].as_i64() == Some(version))
        .ok_or_else(|| CoreError::not_found("versione della nota"))?;
    let head = head_of(conn, a, id)?;
    let n = state(&versions, head.as_ref()).ok_or_else(|| CoreError::not_found("nota di contesto"))?;
    if n.forgotten {
        return Err(CoreError::new("not_allowed", "Questa nota è stata dimenticata: ripristinala prima di decidere."));
    }
    // Si decide solo la proposta fatta sulla confermata corrente, e solo la più recente: le altre sono superate.
    if n.pending.map(version_no) != Some(version) {
        return Err(CoreError::new("changed", "Questa versione non è più in attesa di conferma."));
    }
    let area = target["area"].as_str().unwrap_or("general");
    let (notes, _) = tables(area);
    let tx = conn.unchecked_transaction()?;
    if confirm {
        // Le altre proposte e la confermata di prima diventano superate per derivazione (`state`): riscriverle
        // coprirebbe una decisione presa intanto su un altro dispositivo.
        conn.execute(
            &format!("UPDATE {notes} SET status = 'confirmed', confidence = NULL, confirmed_at = ?1, confirmed_by = 'user', updated_at = ?1 WHERE note_key = ?2 AND version = ?3"),
            (now(), id, version),
        )?;
        set_head(conn, area, id, Some(version), false)?;
    } else {
        conn.execute(
            &format!("UPDATE {notes} SET status = 'rejected', updated_at = ?1 WHERE note_key = ?2 AND version = ?3"),
            (now(), id, version),
        )?;
    }
    event(conn, area, id, Some(version), if confirm { "confirmed" } else { "rejected" }, "user", json!({}))?;
    tx.commit()?;
    get(conn, &json!({ "id": id, "allowed_areas": a["allowed_areas"] }))
}

/// Modifica diretta della persona nell'app: nuova versione già confermata, mai riscrittura.
fn update(conn: &Connection, a: &Value) -> CoreResult<Value> {
    explicit(a)?;
    let id = a["id"].as_str().ok_or_else(|| CoreError::arg("id"))?;
    let versions = versions_of(conn, a, id)?;
    let head = head_of(conn, a, id)?;
    let n = state(&versions, head.as_ref()).ok_or_else(|| CoreError::not_found("nota di contesto"))?;
    if n.forgotten {
        return Err(CoreError::new("not_allowed", "Questa nota è stata dimenticata: ripristinala prima di modificarla."));
    }
    // La base è sempre la confermata corrente: una nota con sole versioni rifiutate non si modifica, si propone da capo.
    let base = public(n.confirmed.ok_or_else(|| CoreError::new("not_allowed", "Questa nota non ha una versione confermata da modificare: proponine una nuova."))?, None);
    let note = normalize(a, Some(&base))?;
    if note["area"] != base["area"] {
        return Err(CoreError::new("not_allowed", "L'area di una nota non cambia: dimenticala e creane una nuova nell'altra area."));
    }
    if a["preview"] != false {
        return Ok(json!({ "preview": true, "saved": false, "diff": diff(Some(&base), &note) }));
    }
    let version = next_version(&versions, head.as_ref());
    let area = note["area"].as_str().unwrap_or("general");
    let tx = conn.unchecked_transaction()?;
    // Una proposta in attesa più vecchia della modifica diretta non si conferma sopra: la sua base non è più la corrente.
    insert_version(conn, id, version, base["version"].as_i64(), &note, "confirmed", "user", None)?;
    set_head(conn, area, id, Some(version), false)?;
    event(conn, note["area"].as_str().unwrap_or("general"), id, Some(version), "updated", "user",
        json!({ "fields": diff(Some(&base), &note).iter().map(|d| d["field"].clone()).collect::<Vec<_>>() }))?;
    tx.commit()?;
    get(conn, &json!({ "id": id, "allowed_areas": a["allowed_areas"] }))
}

/// Dimenticare: ordinario (soft, reversibile) o definitivo (`hard`, solo app ed esplicito).
fn forget(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let id = a["id"].as_str().ok_or_else(|| CoreError::arg("id"))?;
    let hard = a["hard"] == true;
    if hard && !a["via_mcp"].is_null() {
        return Err(CoreError::new("not_allowed", "Il forget definitivo si fa solo nell'app."));
    }
    // L'anteprima si guarda sempre; per togliere davvero, dall'app serve il sì della persona.
    if a["preview"] == false && a["via_mcp"].is_null() {
        explicit(a)?;
    }
    let versions = versions_of(conn, a, id)?;
    let state_row = head_of(conn, a, id)?;
    let n = state(&versions, state_row.as_ref()).ok_or_else(|| CoreError::not_found("nota di contesto"))?;
    let (head, _) = n.main();
    let area = head["area"].as_str().unwrap_or("general");
    let (_, events) = tables(area);
    if a["preview"] != false {
        let guides = !n.forgotten && n.confirmed.is_some_and(|r| applies_on(&public(r, Some(today())), today()).0);
        return Ok(json!({ "preview": true, "saved": false, "hard": hard,
            "note": { "id": id, "title": head["title"], "area": area, "versions": versions.len() },
            "consequences": if hard {
                "Contenuto e storia rimossi per sempre da questo archivio; restano solo lapidi di sincronizzazione senza testo. Copie già esportate o su altri dispositivi si aggiornano alla prossima sincronizzazione."
            } else if guides {
                "La nota smette di guidare piani e proposte; si può ripristinare."
            } else {
                "La nota esce da elenco e resolve; si può ripristinare."
            } }));
    }
    let actor = if a["via_mcp"].is_null() { "user".to_string() } else { format!("agent:{}", a["via_mcp"].as_str().unwrap_or("")) };
    let tx = conn.unchecked_transaction()?;
    if hard {
        // La chiave entra nel registro delle note eliminate per sempre, che viaggia e ferma ogni versione della nota,
        // anche futura, su ogni dispositivo. Poi via contenuto, storia, stato e le copie nei registri di
        // sincronizzazione, senza lapidi per riga. Resta una riga di registro senza id né testo: «nota rimossa su richiesta».
        let erasures = set_of(area)[3];
        conn.execute(&format!("INSERT OR IGNORE INTO {erasures} (note_key) VALUES (?1)"), [id])?;
        crate::sync::untracked(conn, || purge(conn, erasures, id))?;
        conn.execute(
            &format!("INSERT INTO {events} (note_key, version, event, actor, at, detail) VALUES ('', NULL, 'forgotten_hard', 'user', ?1, '{{}}')"),
            [now()],
        )?;
        tx.commit()?;
        return Ok(json!({ "preview": false, "forgotten": true, "hard": true, "id": id }));
    }
    // Dimenticata è uno stato della nota, non delle sue versioni: vale anche per quelle che arriveranno.
    set_head(conn, area, id, n.confirmed.map(version_no), true)?;
    event(conn, area, id, head["version"].as_i64(), "forgotten", &actor, json!({}))?;
    tx.commit()?;
    Ok(json!({ "preview": false, "forgotten": true, "hard": false, "id": id, "restorable": true }))
}

fn restore(conn: &Connection, a: &Value) -> CoreResult<Value> {
    explicit(a)?;
    let id = a["id"].as_str().ok_or_else(|| CoreError::arg("id"))?;
    let versions = versions_of(conn, a, id)?;
    let state_row = head_of(conn, a, id)?;
    let n = state(&versions, state_row.as_ref()).ok_or_else(|| CoreError::not_found("nota di contesto"))?;
    if !n.forgotten {
        return Err(CoreError::new("changed", "Questa nota non è dimenticata (o è stata rimossa per sempre)."));
    }
    let (head, _) = n.main();
    let area = head["area"].as_str().unwrap_or("general");
    let tx = conn.unchecked_transaction()?;
    set_head(conn, area, id, n.confirmed.map(version_no), false)?;
    event(conn, area, id, head["version"].as_i64(), "restored", "user", json!({}))?;
    tx.commit()?;
    get(conn, &json!({ "id": id, "allowed_areas": a["allowed_areas"] }))
}

// ---------- Export / import ----------

fn export(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let mut notes: Vec<Value> = all_versions(conn, a)?
        .iter()
        .filter(|r| a["area"].as_str().is_none_or(|area| r["area"] == area))
        .map(|r| public(r, None))
        .collect();
    notes.sort_by(|x, y| (x["id"].as_str(), x["version"].as_i64()).cmp(&(y["id"].as_str(), y["version"].as_i64())));
    // Lo stato di ogni nota (confermata corrente, dimenticata) viaggia con le versioni: un'importazione non fa tornare
    // attiva una nota dimenticata. Nel Markdown solo le confermate correnti non dimenticate.
    let mut states = Vec::new();
    let mut current = Vec::new();
    for (key, (versions, head)) in by_note(conn, a)? {
        let Some(n) = state(&versions, head.as_ref()) else { continue };
        if a["area"].as_str().is_some_and(|area| n.last["area"] != area) {
            continue;
        }
        if let Some(h) = &head {
            states.push(json!({ "id": key, "version": h["version"], "forgotten": n.forgotten }));
        }
        if let (false, Some(c)) = (n.forgotten, n.confirmed) {
            current.push(public_as(c, None, "confirmed"));
        }
    }
    let mut md = String::from("# Abitudini e note\n");
    for n in &current {
        md.push_str(&format!(
            "\n- [{} · {}] {} (v{}, da {}{})\n",
            n["area"].as_str().unwrap_or(""),
            n["kind"].as_str().unwrap_or(""),
            n["title"].as_str().unwrap_or(""),
            n["version"],
            n["valid_from"].as_str().unwrap_or("sempre"),
            n["valid_to"].as_str().map_or(String::new(), |t| format!(" a {t}")),
        ));
        if let Some(body) = n["body"].as_str() {
            md.push_str(&format!("  {body}\n"));
        }
    }
    Ok(json!({ "format": "wellcraft-context", "version": 1, "exported_at": now(),
        "notes": notes, "states": states, "markdown": md }))
}

/// Import con anteprima e diff, mai sovrascrittura silenziosa: aggiunge le versioni mancanti,
/// segnala quelle in conflitto e le applica solo con `overwrite_conflicts` esplicito dall'app.
fn import(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let doc = &a["document"];
    if doc["format"] != "wellcraft-context" || doc["version"] != 1 {
        return Err(CoreError::new("invalid_file", "Il file non è un'esportazione di contesto WellCraft (wellcraft-context v1)."));
    }
    let incoming = doc["notes"].as_array().ok_or_else(|| CoreError::arg("document.notes"))?;
    let mut add = Vec::new();
    let mut same = 0;
    let mut conflict = Vec::new();
    let mut erased = Vec::new();
    for n in incoming {
        let id = n["id"].as_str().ok_or_else(|| CoreError::arg("document.notes.id"))?;
        // Una nota eliminata per sempre non torna, nemmeno da un file: resta fuori e il resoconto lo dice.
        if erased_key(conn, id)? {
            if !erased.contains(&id) {
                erased.push(id);
            }
            continue;
        }
        let version = n["version"].as_i64().ok_or_else(|| CoreError::arg("document.notes.version"))?;
        if !STATUSES.contains(&n["status"].as_str().unwrap_or("")) {
            return Err(CoreError::arg("document.notes.status"));
        }
        let note = normalize(n, None)?;
        if !area_allowed(a, note["area"].as_str().unwrap_or("")) {
            return Err(CoreError::new("not_allowed", "Il file contiene note di un'area non consentita."));
        }
        match versions_of(conn, a, id)?.iter().find(|r| r["version"].as_i64() == Some(version)) {
            None => add.push((id.to_string(), version, note, n.clone())),
            Some(row) => {
                let cur = public(row, None);
                let identical = ["kind", "area", "title", "body", "structured", "scope",
                    "valid_from", "valid_to", "recurrence", "exceptions", "priority"]
                    .iter().all(|f| cur[*f] == note[*f]) && cur["status"] == n["status"];
                if identical {
                    same += 1;
                } else {
                    conflict.push((id.to_string(), version, note, n.clone()));
                }
            }
        }
    }
    let report = json!({ "preview": a["preview"] != false, "add": add.len(), "identical": same, "erased": erased,
        "conflicts": conflict.iter().map(|(id, v, _, _)| json!({ "id": id, "version": v })).collect::<Vec<_>>() });
    if a["preview"] != false {
        return Ok(report);
    }
    explicit(a)?;
    let overwrite = a["overwrite_conflicts"] == true;
    let tx = conn.unchecked_transaction()?;
    for (id, version, note, raw) in add.iter().chain(if overwrite { conflict.iter() } else { [].iter() }) {
        let (notes, _) = tables(note["area"].as_str().unwrap_or("general"));
        if overwrite {
            conn.execute(&format!("DELETE FROM {notes} WHERE note_key = ?1 AND version = ?2"), (id, version))?;
        }
        insert_version(conn, id, *version, raw["supersedes_version"].as_i64(), note,
            raw["status"].as_str().unwrap_or("proposed"),
            raw["source"].as_str().unwrap_or("import"), raw["source_ref"].as_str())?;
        // Lo stato importato è quello del file: una nota confermata là resta confermata qui,
        // ma la conferma è della persona che importa (explicit), non dell'agente.
        if raw["status"] == "confirmed" {
            conn.execute(
                &format!("UPDATE {notes} SET confirmed_at = COALESCE(?1, confirmed_at), confirmed_by = 'user' WHERE note_key = ?2 AND version = ?3"),
                (raw["confirmed_at"].as_str(), id, version),
            )?;
        }
        event(conn, note["area"].as_str().unwrap_or("general"), id, Some(*version), "imported", "user",
            json!({ "overwrite": overwrite && conflict.iter().any(|(c, v, _, _)| c == id && v == version) }))?;
    }
    // Lo stato delle note nuove per questo archivio viene dal file; quello delle note già presenti resta com'è.
    for st in doc["states"].as_array().into_iter().flatten() {
        let Some(id) = st["id"].as_str() else { continue };
        if let Some((_, _, note, _)) = add.iter().find(|(x, _, _, _)| x.as_str() == id) {
            if head_of(conn, a, id)?.is_none() {
                set_head(conn, note["area"].as_str().unwrap_or("general"), id, st["version"].as_i64(), st["forgotten"] == true)?;
            }
        }
    }
    tx.commit()?;
    let mut out = report;
    out["preview"] = json!(false);
    out["imported"] = json!(add.len() + if overwrite { conflict.len() } else { 0 });
    Ok(out)
}

// ---------- Area ----------

fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        "list" => {
            let mut out = list(conn, a)?;
            if cfg!(feature = "store") {
                out["notes"].as_array_mut().map(|l| l.retain(|n| n["area"] != "health"));
            }
            Ok(out)
        }
        "get" => get(conn, a),
        "resolve" => resolve(conn, a),
        "conflicts" => conflicts(conn, a),
        "propose" => propose(conn, a),
        "confirm" => decide(conn, a, true),
        "reject" => decide(conn, a, false),
        "update" => update(conn, a),
        "forget" => forget(conn, a),
        "restore" => restore(conn, a),
        "export" => export(conn, a),
        "import" => import(conn, a),
        "area_of" => area_of(conn, a["id"].as_str().ok_or_else(|| CoreError::arg("id"))?),
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: context.{cmd}"))),
    }
}

/// Riepilogo per Oggi: proposte in attesa e revisioni scadute, solo aree non Salute
/// (il riepilogo non ha un contesto di consenso; Salute si conta nella sua sezione).
fn summary(conn: &Connection, date: &str) -> CoreResult<Value> {
    // Gli stessi conti dell'elenco: una proposta superata o di una nota dimenticata non si conta.
    let (mut proposed, mut review_due) = (0, 0);
    for (versions, head) in by_note(conn, &json!({ "allowed_areas": ["nutrition", "training", "pantry", "general"] }))?.values() {
        let Some(n) = state(versions, head.as_ref()) else { continue };
        proposed += i64::from(n.pending.is_some());
        let due = n.confirmed.filter(|_| !n.forgotten).is_some_and(|c| c["review_by"].as_str().is_some_and(|r| r < date));
        review_due += i64::from(due);
    }
    Ok(json!({ "proposed": proposed, "review_due": review_due }))
}

/// Dati di prova inventati (persona inventata: Marta), come da specifica.
fn seed_demo(conn: &Connection) -> CoreResult<()> {
    let notes = [
        ("ctx_demo_mealprep", json!({ "kind": "habit", "area": "nutrition",
            "title": "La sera cucino due porzioni: cena e pranzo del giorno dopo",
            "structured": { "portions": 2, "pairs": ["dinner", "lunch+1"] },
            "recurrence": { "weekdays": [1, 3] }, "review_by": "2027-03-01" }), "confirmed"),
        ("ctx_demo_lunch_out", json!({ "kind": "constraint", "area": "nutrition",
            "title": "Nei giorni lavorativi pranzo fuori casa",
            "scope": { "meals": ["lunch"], "place": "fuori_casa" },
            "recurrence": { "weekdays": [1, 2, 3, 4, 5] },
            "exceptions": [{ "date": "2026-12-18", "action": "skip", "reason": "lavoro da casa" }],
            "review_by": "2027-03-01" }), "confirmed"),
        ("ctx_demo_exact", json!({ "kind": "preference", "area": "general",
            "title": "Per chiudere la giornata voglio quantità esatte",
            "structured": { "exact_quantities": true } }), "proposed"),
    ];
    for (id, raw, status) in notes {
        let note = normalize(&raw, None)?;
        insert_version(conn, id, 1, None, &note, status, "user", None)?;
        event(conn, note["area"].as_str().unwrap_or("general"), id, Some(1), "seed_demo", "user", json!({}))?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{dispatch, store};

    fn conn() -> Connection {
        store::open(":memory:").unwrap()
    }
    fn propose_confirm(c: &Connection, note: Value) -> Value {
        let mut a = note.clone();
        a["preview"] = json!(false);
        a["source_client"] = json!("Prova");
        let p = dispatch(c, "context.propose", &a).unwrap();
        let id = p["note"]["id"].clone();
        dispatch(c, "context.confirm", &json!({ "id": id, "version": 1, "explicit": true })).unwrap();
        id
    }
    fn resolved_ids(c: &Connection, date: &str, area: &str) -> Vec<Value> {
        dispatch(c, "context.resolve", &json!({ "date": date, "area": area })).unwrap()["receipt"]
            .as_array().unwrap().iter().map(|r| r["id"].clone()).collect()
    }

    /// Accettazione 1: proposta non applicata prima della conferma; dopo, resolve con ricevuta.
    #[test]
    fn proposed_is_not_applied_until_the_person_confirms() {
        let c = conn();
        let note = json!({ "kind": "habit", "area": "nutrition", "title": "Meal-prep doppia porzione",
            "structured": { "portions": 2, "pairs": ["dinner", "lunch+1"] },
            "recurrence": { "weekdays": [1, 3] }, "preview": true });
        let p = dispatch(&c, "context.propose", &note).unwrap();
        assert_eq!(p["preview"], true);
        assert!(resolved_ids(&c, "2026-12-14", "nutrition").is_empty());
        let mut write = note.clone();
        write["preview"] = json!(false);
        write["source_client"] = json!("AgenteA");
        let saved = dispatch(&c, "context.propose", &write).unwrap();
        let id = saved["note"]["id"].clone();
        assert_eq!(saved["note"]["source"], "agent:AgenteA");
        assert!(resolved_ids(&c, "2026-12-14", "nutrition").is_empty(), "proposta != verità");
        // Senza sì esplicito non si conferma.
        assert!(dispatch(&c, "context.confirm", &json!({ "id": id, "version": 1 })).is_err());
        dispatch(&c, "context.confirm", &json!({ "id": id, "version": 1, "explicit": true })).unwrap();
        let r = dispatch(&c, "context.resolve", &json!({ "date": "2026-12-14", "area": "nutrition" })).unwrap();
        assert_eq!(r["receipt"], json!([{ "id": id, "version": 1 }]));
        assert_eq!(r["notes"][0]["structured"]["portions"], 2);
    }

    /// Accettazione 2 e 3: evento con scadenza ed eccezione che vince senza cancellare la regola.
    #[test]
    fn event_expires_and_exception_wins_for_one_day() {
        let c = conn();
        let event = propose_confirm(&c, json!({ "kind": "event", "area": "nutrition",
            "title": "Evento serale a buffet", "structured": { "budget_kcal": 900, "meal": "dinner" },
            "valid_from": "2026-12-17", "valid_to": "2026-12-17" }));
        let lunch = propose_confirm(&c, json!({ "kind": "constraint", "area": "nutrition",
            "title": "Pranzo fuori nei giorni lavorativi", "scope": { "meals": ["lunch"] },
            "recurrence": { "weekdays": [1, 2, 3, 4, 5] },
            "exceptions": [{ "date": "2026-12-18", "action": "skip", "reason": "da casa" }] }));
        assert!(resolved_ids(&c, "2026-12-17", "nutrition").contains(&event));
        assert!(!resolved_ids(&c, "2026-12-18", "nutrition").contains(&event), "scaduto");
        let listed = dispatch(&c, "context.list", &json!({ "date": "2026-12-18", "status": "expired" })).unwrap();
        assert_eq!(listed["notes"][0]["id"], event);
        assert!(!resolved_ids(&c, "2026-12-18", "nutrition").contains(&lunch), "eccezione");
        assert!(resolved_ids(&c, "2026-12-21", "nutrition").contains(&lunch), "la regola torna");
        // Un evento senza scadenza è rifiutato.
        assert!(dispatch(&c, "context.propose", &json!({ "kind": "event", "area": "nutrition",
            "title": "Senza fine", "preview": false })).is_err());
    }

    /// Accettazione 4: conflitto a parità di precedenza, nessuna scelta in silenzio.
    #[test]
    fn equal_conflict_needs_the_person() {
        let c = conn();
        for budget in [900, 600] {
            propose_confirm(&c, json!({ "kind": "constraint", "area": "nutrition",
                "title": format!("Cuscinetto cena {budget}"), "scope": { "meals": ["dinner"] },
                "structured": { "budget_kcal": budget, "conflict_key": "cena-cuscinetto" },
                "valid_from": "2026-12-17", "valid_to": "2026-12-17" }));
        }
        let r = dispatch(&c, "context.resolve", &json!({ "date": "2026-12-17", "area": "nutrition", "meal": "Cena" })).unwrap();
        assert_eq!(r["conflicts"].as_array().unwrap().len(), 1);
        assert_eq!(r["conflicts"][0]["needs_user_decision"], true);
        assert!(r["notes"].as_array().unwrap().iter().all(|n| n["conflict"] == true));
    }

    /// Accettazione 5: modifica proposta da un altro agente; la v1 resta attiva finché non conferma.
    #[test]
    fn update_proposal_keeps_old_version_active() {
        let c = conn();
        let id = propose_confirm(&c, json!({ "kind": "habit", "area": "nutrition",
            "title": "Meal-prep ogni sera", "recurrence": { "weekdays": [1, 2, 3, 4, 5] } }));
        let p = dispatch(&c, "context.propose", &json!({ "id": id, "preview": false,
            "source_client": "AgenteB", "recurrence": { "weekdays": [1, 3] } })).unwrap();
        assert_eq!(p["note"]["version"], 2);
        let r = dispatch(&c, "context.resolve", &json!({ "date": "2026-12-15", "area": "nutrition" })).unwrap();
        assert_eq!(r["receipt"], json!([{ "id": id, "version": 1 }]), "martedì vale ancora la v1");
        dispatch(&c, "context.confirm", &json!({ "id": id, "version": 2, "explicit": true })).unwrap();
        assert!(resolved_ids(&c, "2026-12-15", "nutrition").is_empty());
        assert_eq!(resolved_ids(&c, "2026-12-16", "nutrition"), vec![id.clone()]);
        let g = dispatch(&c, "context.get", &json!({ "id": id, "history": true })).unwrap();
        assert_eq!(g["history"][0]["status"], "superseded");
        assert_eq!(g["history"][1]["status"], "confirmed");
    }

    /// Accettazione 6: forget ordinario con ripristino; forget definitivo senza traccia di testo.
    #[test]
    fn forget_soft_restores_and_hard_erases() {
        let c = conn();
        let id = propose_confirm(&c, json!({ "kind": "note", "area": "general",
            "title": "Nota sensibile inventata", "body": "testo da dimenticare" }));
        let p = dispatch(&c, "context.forget", &json!({ "id": id })).unwrap();
        assert_eq!(p["preview"], true);
        dispatch(&c, "context.forget", &json!({ "id": id, "preview": false, "explicit": true })).unwrap();
        assert!(resolved_ids(&c, "2026-12-14", "general").is_empty());
        dispatch(&c, "context.restore", &json!({ "id": id, "explicit": true })).unwrap();
        assert_eq!(resolved_ids(&c, "2026-12-14", "general"), vec![id.clone()]);
        // Il definitivo via MCP è rifiutato anche se il parametro arrivasse al nucleo.
        assert!(dispatch(&c, "context.forget", &json!({ "id": id, "preview": false,
            "hard": true, "explicit": true, "via_mcp": "Prova" })).is_err());
        dispatch(&c, "context.forget", &json!({ "id": id, "preview": false,
            "hard": true, "explicit": true })).unwrap();
        assert!(dispatch(&c, "context.get", &json!({ "id": id, "history": true })).is_err());
        let dump = dispatch(&c, "context.export", &json!({})).unwrap().to_string();
        assert!(!dump.contains("testo da dimenticare") && !dump.contains("Nota sensibile"));
    }

    /// Con una proposta in attesa, o rifiutata, la nota confermata resta in elenco e resta la base delle modifiche.
    #[test]
    fn a_proposal_never_hides_or_replaces_the_confirmed_note() {
        let c = conn();
        let id = propose_confirm(&c, json!({ "kind": "preference", "area": "nutrition", "title": "Pasta di sera", "body": "mia" }));
        let propose = |v: Value| dispatch(&c, "context.propose", &v).unwrap();
        let titles = || -> Vec<(String, String)> {
            dispatch(&c, "context.list", &json!({})).unwrap()["notes"].as_array().unwrap().iter()
                .map(|n| (n["title"].as_str().unwrap().into(), n["status"].as_str().unwrap().into())).collect()
        };
        let pair = |t: &str, s: &str| (t.to_string(), s.to_string());
        propose(json!({ "id": id, "title": "Mai pasta", "preview": false }));
        propose(json!({ "id": id, "title": "Solo riso", "preview": false }));
        assert_eq!(titles(), vec![pair("Pasta di sera", "confirmed"), pair("Solo riso", "proposed")], "una sola proposta da decidere");
        dispatch(&c, "context.reject", &json!({ "id": id, "version": 3, "explicit": true })).unwrap();
        assert_eq!(titles(), vec![pair("Pasta di sera", "confirmed")]);
        assert_eq!(dispatch(&c, "context.get", &json!({ "id": id })).unwrap()["note"]["title"], "Pasta di sera");
        // Cambiare solo il corpo non fa rientrare il titolo rifiutato, né da un agente né dalla persona.
        assert_eq!(propose(json!({ "id": id, "body": "nuova" }))["note"]["title"], "Pasta di sera");
        propose(json!({ "id": id, "title": "Ancora riso", "preview": false }));
        let u = dispatch(&c, "context.update", &json!({ "id": id, "body": "corretta", "preview": false, "explicit": true })).unwrap();
        assert_eq!((&u["note"]["title"], &u["note"]["body"]), (&json!("Pasta di sera"), &json!("corretta")));
        dispatch(&c, "context.forget", &json!({ "id": id, "preview": false, "explicit": true })).unwrap();
        assert!(dispatch(&c, "context.update", &json!({ "id": id, "body": "x", "preview": false, "explicit": true })).is_err());
    }

    /// Il pasto scritto in `structured.meal` conta: un limite a cena non scavalca quello del pranzo.
    #[test]
    fn limits_on_different_meals_do_not_conflict() {
        let c = conn();
        for (kind, meal) in [("event", "dinner"), ("constraint", "lunch")] {
            propose_confirm(&c, json!({ "kind": kind, "area": "nutrition", "title": meal, "valid_to": "2026-12-31",
                "structured": { "budget_kcal": if meal == "lunch" { 600 } else { 900 }, "meal": meal } }));
        }
        let r = dispatch(&c, "context.resolve", &json!({ "date": "2026-12-17", "area": "nutrition" })).unwrap();
        assert_eq!((r["notes"].as_array().unwrap().len(), r["overridden"].as_array().unwrap().len()), (2, 0), "{r}");
    }

    fn list_of(c: &Connection) -> Vec<Value> {
        dispatch(c, "context.list", &json!({})).unwrap()["notes"].as_array().unwrap().clone()
    }

    /// Dimenticare una nota con una proposta in attesa: la scheda «Dimenticate» mostra il testo confermato, mai quello proposto,
    /// e la proposta non si conta né si decide finché la nota non torna.
    #[test]
    fn a_forgotten_note_shows_its_confirmed_text() {
        let c = conn();
        let id = propose_confirm(&c, json!({ "kind": "preference", "area": "nutrition", "title": "Confermata inventata" }));
        dispatch(&c, "context.propose", &json!({ "id": id, "title": "Proposta inventata", "preview": false })).unwrap();
        dispatch(&c, "context.forget", &json!({ "id": id, "preview": false, "explicit": true })).unwrap();
        let l = list_of(&c);
        assert_eq!((l.len(), &l[0]["status"], &l[0]["title"]), (1, &json!("forgotten"), &json!("Confermata inventata")), "{l:?}");
        assert_eq!(summary(&c, "2026-12-19").unwrap()["proposed"], 0);
        assert!(dispatch(&c, "context.confirm", &json!({ "id": id, "version": 2, "explicit": true })).is_err());
        dispatch(&c, "context.restore", &json!({ "id": id, "explicit": true })).unwrap();
        assert_eq!(dispatch(&c, "context.get", &json!({ "id": id })).unwrap()["pending"]["title"], "Proposta inventata");
    }

    /// Una nota con sole versioni rifiutate si vede e si elimina, e non presta i suoi campi a una proposta nuova.
    #[test]
    fn a_note_with_only_rejected_versions_is_visible_and_lends_nothing() {
        let c = conn();
        let id = dispatch(&c, "context.propose", &json!({ "kind": "preference", "area": "nutrition", "title": "Mai pasta", "preview": false })).unwrap()["note"]["id"].clone();
        dispatch(&c, "context.reject", &json!({ "id": id, "version": 1, "explicit": true })).unwrap();
        let l = list_of(&c);
        assert_eq!((l.len(), &l[0]["status"], &l[0]["title"]), (1, &json!("rejected"), &json!("Mai pasta")), "{l:?}");
        assert!(dispatch(&c, "context.propose", &json!({ "id": id, "body": "nuova" })).is_err(), "senza titolo non eredita quello rifiutato");
        assert!(dispatch(&c, "context.propose", &json!({ "id": id, "body": "nuova", "preview": false })).is_err());
        assert!(dispatch(&c, "context.update", &json!({ "id": id, "body": "x", "preview": false, "explicit": true })).is_err());
        let p = dispatch(&c, "context.propose", &json!({ "id": id, "kind": "preference", "area": "nutrition", "title": "Nuova inventata", "preview": false })).unwrap();
        assert_eq!((&p["note"]["version"], &p["note"]["supersedes_version"]), (&json!(2), &Value::Null));
        assert_eq!(dispatch(&c, "context.get", &json!({ "id": id })).unwrap()["note"]["title"], "Nuova inventata");
        dispatch(&c, "context.reject", &json!({ "id": id, "version": 2, "explicit": true })).unwrap();
        dispatch(&c, "context.forget", &json!({ "id": id, "preview": false, "hard": true, "explicit": true })).unwrap();
        assert!(list_of(&c).is_empty());
    }

    /// Anche i pasti scritti in `structured.meals` contano, e un pasto in `structured.meal` fuori da `scope.meals` è un errore.
    #[test]
    fn meals_written_in_structured_count() {
        let c = conn();
        for (portions, meal) in [(2, "dinner"), (3, "Pranzo")] {
            propose_confirm(&c, json!({ "kind": "habit", "area": "nutrition", "title": format!("Porzioni {meal}"),
                "structured": { "portions": portions, "meals": [meal] }, "recurrence": { "weekdays": [1, 2, 3, 4, 5, 6, 7] } }));
        }
        let r = dispatch(&c, "context.resolve", &json!({ "date": "2026-12-17", "area": "nutrition" })).unwrap();
        assert_eq!((r["notes"].as_array().unwrap().len(), r["conflicts"].as_array().unwrap().len()), (2, 0), "{r}");
        let lunch = dispatch(&c, "context.resolve", &json!({ "date": "2026-12-17", "area": "nutrition", "meal": "lunch" })).unwrap();
        assert_eq!(lunch["receipt"].as_array().unwrap().len(), 1, "{lunch}");
        assert!(dispatch(&c, "context.propose", &json!({ "kind": "event", "area": "nutrition", "title": "Cena fuori", "valid_to": "2026-12-31",
            "scope": { "meals": ["lunch"] }, "structured": { "meal": "dinner" } })).is_err());
    }

    /// Accettazione 7 (lato nucleo): con `allowed_areas` senza Salute, le note health non
    /// si leggono né si propongono. Il cancello sugli interruttori è in wellcraft-mcp.
    #[test]
    fn health_notes_follow_allowed_areas() {
        let c = conn();
        let id = propose_confirm(&c, json!({ "kind": "note", "area": "health",
            "title": "Nota salute inventata" }));
        let only_nutrition = json!({ "allowed_areas": ["nutrition", "pantry", "training", "general"] });
        let mut list = only_nutrition.clone();
        list["date"] = json!("2026-12-14");
        assert!(dispatch(&c, "context.list", &list).unwrap()["notes"].as_array().unwrap().is_empty());
        let mut get = only_nutrition.clone();
        get["id"] = id.clone();
        assert!(dispatch(&c, "context.get", &get).is_err());
        let mut propose = only_nutrition;
        propose["kind"] = json!("note");
        propose["area"] = json!("health");
        propose["title"] = json!("Altra nota salute");
        propose["preview"] = json!(false);
        assert!(dispatch(&c, "context.propose", &propose).is_err());
        // Le tabelle Salute sono fra quelle sensibili: sync e collegamento le trattano come Salute.
        assert!(crate::sync::sensitive_tables().contains(&"context_health_notes"));
        assert!(crate::sync::sensitive_tables().contains(&"context_health_note_events"));
    }

    /// Accettazione 8: export, forget, reimport con anteprima; conflitto non sovrascrive.
    #[test]
    fn export_import_roundtrip_and_conflict() {
        let c = conn();
        let id = propose_confirm(&c, json!({ "kind": "preference", "area": "nutrition",
            "title": "Niente capperi", "structured": { "avoid": ["capperi"] } }));
        let doc = dispatch(&c, "context.export", &json!({})).unwrap();
        assert!(doc["markdown"].as_str().unwrap().contains("Niente capperi"));
        dispatch(&c, "context.forget", &json!({ "id": id, "preview": false, "hard": true, "explicit": true })).unwrap();
        // Eliminata per sempre qui: il file non la riporta, e il resoconto lo dice.
        let preview = dispatch(&c, "context.import", &json!({ "document": doc })).unwrap();
        assert_eq!((&preview["add"], &preview["erased"]), (&json!(0), &json!([id])));
        // In un archivio nuovo l'importazione la porta, con anteprima.
        let c = conn();
        let preview = dispatch(&c, "context.import", &json!({ "document": doc })).unwrap();
        assert_eq!(preview["add"], 1);
        dispatch(&c, "context.import", &json!({ "document": doc, "preview": false, "explicit": true })).unwrap();
        assert_eq!(resolved_ids(&c, "2026-12-14", "nutrition"), vec![id.clone()]);
        // Stesso id+versione con titolo diverso: conflitto segnalato, non applicato.
        let mut changed = doc.clone();
        changed["notes"][0]["title"] = json!("Capperi sì");
        let preview = dispatch(&c, "context.import", &json!({ "document": changed })).unwrap();
        assert_eq!(preview["conflicts"].as_array().unwrap().len(), 1);
        dispatch(&c, "context.import", &json!({ "document": changed, "preview": false, "explicit": true })).unwrap();
        let g = dispatch(&c, "context.get", &json!({ "id": id })).unwrap();
        assert_eq!(g["note"]["title"], "Niente capperi");
    }

    /// Accettazione 9: revisione scaduta su vincolo forte = segnalato e non applicato.
    #[test]
    fn overdue_review_blocks_strong_constraints() {
        let c = conn();
        propose_confirm(&c, json!({ "kind": "constraint", "area": "nutrition",
            "title": "Vincolo vecchio", "review_by": "2026-01-01" }));
        propose_confirm(&c, json!({ "kind": "preference", "area": "nutrition",
            "title": "Preferenza vecchia", "review_by": "2026-01-01" }));
        let r = dispatch(&c, "context.resolve", &json!({ "date": "2026-12-14", "area": "nutrition" })).unwrap();
        assert_eq!(r["notes"].as_array().unwrap().len(), 1);
        assert_eq!(r["notes"][0]["title"], "Preferenza vecchia");
        assert_eq!(r["review_due"].as_array().unwrap().len(), 2);
    }

    #[test]
    fn habit_without_recurrence_becomes_preference_and_demo_seeds() {
        let c = conn();
        let p = dispatch(&c, "context.propose", &json!({ "kind": "habit", "area": "general",
            "title": "Pasti semplici", "preview": true })).unwrap();
        assert_eq!(p["note"]["kind"], "preference");
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        let list = dispatch(&c, "context.list", &json!({})).unwrap();
        assert_eq!(list["notes"].as_array().unwrap().len(), 3);
        let dump = dispatch(&c, "system.export_all", &json!({})).unwrap();
        assert!(dump["tables"].get("context_notes").is_some());
    }
}
