//! Nucleo di WellCraft. Interfaccia unica a comandi (Architettura: «un comando, tre porte»):
//! l'app, la CLI e l'MCP chiamano `call("area.comando", args)` e ricevono JSON.
//!
//! Questo file è l'interfaccia. Ogni area possiede il
//! proprio modulo (`training.rs`, `nutrition.rs`, `health.rs`, `today.rs`, `settings.rs`)
//! e lì aggiunge comandi, tabelle (MIGRATIONS) e test, senza toccare questo file.

use serde_json::{json, Value};
use std::ffi::{c_char, CStr, CString};
use std::sync::{Mutex, MutexGuard};

pub mod brain;
pub mod calc;
mod cardio;
pub mod catalog;
pub mod coach;
pub mod context;
mod food_text;
pub mod health;
pub mod mind;
pub mod docs;
mod files;
mod incoming;
pub mod labs;
pub mod notes;
pub mod nutrition;
mod nutrition_b;
pub mod pantry;
mod plans;
mod plans_guide;
pub mod privacy;
pub mod pro;
pub mod pro_exchange;
mod progress;
pub mod program;
pub mod settings;
mod records;
mod reflections;
mod sleep;
pub mod smart;
pub mod substitute;
pub mod store;
pub mod sync;
pub mod today;
mod today_page;
mod totals;
pub mod training;
pub mod training_a;
pub mod training_b;
pub mod training_c;
pub mod training_d;
mod week;

pub use rusqlite::Connection;

/// Errore restituito a ogni porta. `code` è stabile (l'interfaccia lo usa per lo stato da mostrare),
/// `message` è in italiano e si può mostrare all'utente.
#[derive(Debug, Clone, PartialEq)]
pub struct CoreError {
    pub code: String,
    pub message: String,
}

impl CoreError {
    pub fn new(code: &str, message: impl Into<String>) -> Self {
        Self { code: code.into(), message: message.into() }
    }
    /// Argomento mancante o non valido.
    pub fn arg(name: &str) -> Self {
        Self::new("invalid_argument", format!("Valore mancante o non valido: {name}"))
    }
    pub fn not_found(what: &str) -> Self {
        Self::new("not_found", format!("Non trovato: {what}"))
    }
}

impl From<rusqlite::Error> for CoreError {
    fn from(e: rusqlite::Error) -> Self {
        match e {
            rusqlite::Error::QueryReturnedNoRows => Self::not_found("elemento"),
            other => Self::new("store", format!("Archivio: {other}")),
        }
    }
}

impl From<serde_json::Error> for CoreError {
    fn from(e: serde_json::Error) -> Self {
        Self::new("invalid_argument", format!("JSON: {e}"))
    }
}

pub type CoreResult<T> = Result<T, CoreError>;

/// Contratto di ogni modulo d'area: vedi `training.rs` per un esempio completo.
pub struct Area {
    pub name: &'static str,
    pub migrations: &'static [&'static str],
    pub tables: &'static [&'static str],
    pub handle: fn(&Connection, &str, &Value) -> CoreResult<Value>,
    pub summary: fn(&Connection, &str) -> CoreResult<Value>,
    pub seed_demo: fn(&Connection) -> CoreResult<()>,
}

pub const AREAS: &[Area] = &[
    settings::AREA,
    training::AREA,
    training_a::AREA,
    training_b::AREA,
    training_c::AREA,
    training_d::AREA,
    cardio::AREA,
    plans::AREA,
    week::AREA,
    nutrition::AREA,
    pantry::AREA,
    catalog::AREA,
    health::AREA,
    labs::AREA,
    records::AREA,
    docs::AREA,
    files::AREA,
    context::AREA,
    notes::AREA,
    mind::AREA,
    sleep::AREA,
    reflections::AREA,
    today::AREA,
    sync::AREA,
    sync::undo::AREA,
    privacy::AREA,
    brain::AREA,
    pro::AREA,
];

static DB: Mutex<Option<Connection>> = Mutex::new(None);

/// L'archivio aperto. Se il comando di prima si è interrotto con un errore interno, prima si rimette in ordine: finché
/// non riesce, nessun comando passa (le sue modifiche potrebbero non arrivare agli altri dispositivi).
fn archive() -> CoreResult<MutexGuard<'static, Option<Connection>>> {
    match DB.lock() {
        Ok(guard) => Ok(guard),
        Err(e) => {
            let guard = e.into_inner();
            if let Some(conn) = guard.as_ref() {
                sync::recover(conn)?;
            }
            DB.clear_poison();
            Ok(guard)
        }
    }
}

/// Apre (o crea) l'archivio e applica le migrazioni. `":memory:"` per i test.
pub fn open(path: &str) -> CoreResult<()> {
    let conn = store::open(path)?;
    *DB.lock().unwrap_or_else(|e| e.into_inner()) = Some(conn);
    DB.clear_poison();
    Ok(())
}

/// Esegue un comando sull'archivio aperto. Comandi di sistema: `system.*`.
pub fn call(cmd: &str, args: &Value) -> CoreResult<Value> {
    // La sincronizzazione parla in rete: non deve tenere bloccato l'archivio per tutto il giro.
    if cmd == "sync.run" {
        return sync::run_global(args);
    }
    if cmd == "sync.relay.proofs" {
        return sync::send_proofs(args);
    }
    if cmd == "sync.relay.new_access" {
        return sync::new_access_global(args);
    }
    if matches!(cmd, "sync.copy.run" | "sync.copy.remove" | "sync.copy.restore") {
        return sync::copy_global(cmd, args);
    }
    let mut guard = archive()?;
    if guard.is_none() {
        *guard = Some(store::open(":memory:")?);
    }
    dispatch(guard.as_ref().unwrap(), cmd, args)
}

/// Smistamento senza stato globale: usato dai test con una connessione propria.
pub fn dispatch(conn: &Connection, cmd: &str, args: &Value) -> CoreResult<Value> {
    let (area, rest) = cmd
        .split_once('.')
        .ok_or_else(|| CoreError::new("unknown_command", format!("Comando sconosciuto: {cmd}")))?;
    if area == "system" {
        return system(conn, rest, args);
    }
    let a = AREAS
        .iter()
        .find(|a| a.name == area)
        .ok_or_else(|| CoreError::new("unknown_command", format!("Area sconosciuta: {area}")))?;
    (a.handle)(conn, rest, args)
}

fn system(conn: &Connection, cmd: &str, args: &Value) -> CoreResult<Value> {
    match cmd {
        "ping" => Ok(json!({ "version": env!("CARGO_PKG_VERSION") })),
        // Contatore di SQLite che cresce quando un altro processo (server MCP, sincronizzazione) scrive nell'archivio.
        // Le app lo confrontano al ritorno in primo piano: se non è cambiato, non serve rileggere tutto.
        "data_version" => Ok(json!({ "version": conn.query_row("PRAGMA data_version", [], |r| r.get::<_, i64>(0))? })),
        // Riepiloghi d'area per Oggi: { "training": …, "nutrition": …, "health": … }
        "summaries" => {
            let date = args["date"].as_str().ok_or_else(|| CoreError::arg("date"))?;
            let mut out = serde_json::Map::new();
            for a in AREAS {
                out.insert(a.name.into(), (a.summary)(conn, date)?);
            }
            Ok(Value::Object(out))
        }
        "load_demo" => {
            // I dati di prova restano su questo dispositivo: nessuna riga e nessuna lapide esce (vedi `sync`).
            // Con `copy`, la copia dei dati attuali appena fatta, si toglie qualcosa solo dopo averla provata.
            match args.get("copy") {
                Some(copy) if !copy.is_null() => store::replacing(conn, copy, |c| sync::wipe_local(c, "demo"))?,
                _ => sync::wipe_local(conn, "demo")?,
            }
            for a in AREAS {
                (a.seed_demo)(conn)?;
            }
            store::ensure_catalog(conn)?;
            sync::mark_demo(conn)?;
            files::pause_for_demo(conn)?;
            Ok(json!({ "loaded": true }))
        }
        "reset_all" => {
            sync::wipe_local(conn, "reset")?;
            files::forget_marks(conn)?;
            store::ensure_catalog(conn)?;
            Ok(json!({ "cleared": true, "compacted": store::compact(conn) }))
        }
        "erase_everywhere" => sync::erase_everywhere(conn),
        "export_all" => store::export_all(conn),
        "import_all" => {
            store::import_all(conn, args)?;
            store::ensure_catalog(conn)?;
            Ok(json!({ "imported": true }))
        }
        // { dump, copy } Sostituisce i dati con `dump`, solo se `copy` è una copia buona di quelli attuali. Errori `no_copy` e `changed`: non è cambiato nulla.
        "replace_all" => store::replacing(conn, &args["copy"], |c| {
            store::import_all(c, &args["dump"])?;
            store::ensure_catalog(c)?;
            Ok(json!({ "imported": true }))
        }),
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: system.{cmd}"))),
    }
}

/// Risposta JSON per le porte: `{"ok":true,"data":…}` o `{"ok":false,"error":{"code","message"}}`.
pub fn call_json(request: &str) -> String {
    let result = serde_json::from_str::<Value>(request)
        .map_err(CoreError::from)
        .and_then(|req| {
            let cmd = req["cmd"].as_str().ok_or_else(|| CoreError::arg("cmd"))?.to_string();
            call(&cmd, &req["args"])
        });
    match result {
        Ok(data) => json!({ "ok": true, "data": data }).to_string(),
        Err(e) => json!({ "ok": false, "error": { "code": e.code, "message": e.message } }).to_string(),
    }
}

// ---------- ABI C ----------

/// Apre l'archivio nel percorso indicato. Restituisce 0 se riuscito, -1 altrimenti.
/// # Safety
/// `path` deve essere una stringa C valida.
#[no_mangle]
pub unsafe extern "C" fn wc_open(path: *const c_char) -> i32 {
    if path.is_null() {
        return -1;
    }
    let p = CStr::from_ptr(path).to_string_lossy();
    match std::panic::catch_unwind(|| open(&p)) {
        Ok(Ok(())) => 0,
        Ok(Err(e)) if e.code == "archive_newer" => -2,
        _ => -1,
    }
}

/// Un errore interno diventa una risposta d'errore: senza, attraverserebbe il confine C e chiuderebbe l'app.
fn shielded(run: impl FnOnce() -> String) -> String {
    std::panic::catch_unwind(std::panic::AssertUnwindSafe(run)).unwrap_or_else(|_| {
        let e = CoreError::new("internal", "Qualcosa è andato storto. Riprova.");
        json!({ "ok": false, "error": { "code": e.code, "message": e.message } }).to_string()
    })
}

/// Esegue `{"cmd":"area.comando","args":{…}}` e restituisce la risposta JSON.
/// La stringa restituita va liberata con `wc_free`.
/// # Safety
/// `request` deve essere una stringa C valida.
#[no_mangle]
pub unsafe extern "C" fn wc_call(request: *const c_char) -> *mut c_char {
    let req = if request.is_null() { String::new() } else { CStr::from_ptr(request).to_string_lossy().into_owned() };
    CString::new(shielded(|| call_json(&req))).unwrap_or_default().into_raw()
}

/// # Safety
/// `s` deve venire da `wc_call`.
#[no_mangle]
pub unsafe extern "C" fn wc_free(s: *mut c_char) {
    if !s.is_null() {
        drop(CString::from_raw(s));
    }
}

// ---------- Prova tecnica (resta per scripts/check-bridge.sh) ----------

#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Set {
    pub repetitions: u32,
    pub load_kg: u32,
}

pub const DEMO_SESSION: [Set; 3] = [
    Set { repetitions: 10, load_kg: 40 },
    Set { repetitions: 8, load_kg: 45 },
    Set { repetitions: 6, load_kg: 50 },
];

pub fn volume_kg(sets: &[Set]) -> u64 {
    sets.iter().map(|s| u64::from(s.repetitions) * u64::from(s.load_kg)).sum()
}

#[no_mangle]
pub extern "C" fn wellcraft_demo_set_count() -> u32 {
    DEMO_SESSION.len() as u32
}

#[no_mangle]
pub extern "C" fn wellcraft_demo_set(index: u32) -> Set {
    DEMO_SESSION.get(index as usize).copied().unwrap_or(Set { repetitions: 0, load_kg: 0 })
}

#[no_mangle]
pub extern "C" fn wellcraft_demo_volume_kg() -> u64 {
    volume_kg(&DEMO_SESSION)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn conn() -> Connection {
        store::open(":memory:").unwrap()
    }

    #[test]
    fn demo_volume() {
        assert_eq!(volume_kg(&DEMO_SESSION), 1_060);
        assert_eq!(wellcraft_demo_set(u32::MAX), Set { repetitions: 0, load_kg: 0 });
    }

    #[test]
    fn unknown_commands_fail_cleanly() {
        let c = conn();
        assert_eq!(dispatch(&c, "nope", &json!({})).unwrap_err().code, "unknown_command");
        assert_eq!(dispatch(&c, "mars.go", &json!({})).unwrap_err().code, "unknown_command");
    }

    #[test]
    fn json_port_wraps_errors() {
        let out: Value = serde_json::from_str(&call_json("not json")).unwrap();
        assert_eq!(out["ok"], false);
        let out: Value = serde_json::from_str(&call_json(r#"{"cmd":"system.ping"}"#)).unwrap();
        assert_eq!(out["ok"], true);
    }

    /// Un errore interno a metà di un comando: l'app riceve una risposta, il comando non lascia nulla a metà e il dopo funziona.
    #[test]
    fn an_internal_error_is_an_answer_and_the_archive_keeps_working() {
        let ask = |r: &str| serde_json::from_str::<Value>(&shielded(|| call_json(r))).unwrap();
        assert_eq!(ask(r#"{"cmd":"settings.set","args":{"key":"units.weight","value":"kg"}}"#)["ok"], true);
        let out: Value = serde_json::from_str(&shielded(|| {
            let guard = archive().unwrap();
            guard.as_ref().unwrap().execute_batch("UPDATE _sync_clock SET applying = 1; BEGIN; UPDATE settings SET value = 'lb' WHERE key = 'units.weight';").unwrap();
            panic!("prova");
        })).unwrap();
        assert_eq!((&out["ok"], &out["error"]["code"]), (&json!(false), &json!("internal")));
        assert_eq!(ask(r#"{"cmd":"settings.get","args":{"key":"units.weight"}}"#)["data"]["value"], "kg");
        let applying: i64 = archive().unwrap().as_ref().unwrap().query_row("SELECT applying FROM _sync_clock", [], |r| r.get(0)).unwrap();
        assert_eq!(applying, 0);
    }

    #[test]
    fn demo_data_loads_exports_and_clears() {
        let c = conn();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        let s = dispatch(&c, "system.summaries", &json!({ "date": "2026-12-04" })).unwrap();
        assert!(s.get("training").is_some());
        let dump = dispatch(&c, "system.export_all", &json!({})).unwrap();
        dispatch(&c, "system.reset_all", &json!({})).unwrap();
        dispatch(&c, "system.import_all", &dump).unwrap();
        let again = dispatch(&c, "system.export_all", &json!({})).unwrap();
        assert_eq!(dump["tables"], again["tables"]);
    }

    #[test]
    fn file_store_survives_reopen() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("wc.sqlite");
        let p = path.to_str().unwrap();
        {
            let c = store::open(p).unwrap();
            dispatch(&c, "settings.set", &json!({ "key": "units.weight", "value": "kg" })).unwrap();
        }
        let c = store::open(p).unwrap();
        let v = dispatch(&c, "settings.get", &json!({ "key": "units.weight" })).unwrap();
        assert_eq!(v["value"], "kg");
    }
}

#[cfg(test)]
mod data_version_tests {
    use serde_json::json;

    /// `system.data_version` cambia solo se scrive un'altra connessione: le proprie scritture le conosce già chi le fa.
    #[test]
    fn data_version_changes_only_for_writes_from_elsewhere() {
        let path = std::env::temp_dir().join(format!("wc-data-version-{}.sqlite", std::process::id()));
        let path = path.to_str().unwrap();
        let (a, b) = (crate::store::open(path).unwrap(), crate::store::open(path).unwrap());
        let v = |c| crate::dispatch(c, "system.data_version", &json!({})).unwrap()["version"].as_i64().unwrap();
        let start = v(&a);
        crate::dispatch(&a, "settings.set", &json!({ "key": "prova", "value": "1" })).unwrap();
        assert_eq!(v(&a), start, "le proprie scritture non contano");
        crate::dispatch(&b, "settings.set", &json!({ "key": "prova", "value": "2" })).unwrap();
        assert_ne!(v(&a), start, "una scrittura da un'altra connessione si vede");
        drop((a, b));
        for ext in ["", "-wal", "-shm"] { let _ = std::fs::remove_file(format!("{path}{ext}")); }
    }
}
