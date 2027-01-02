//! Ponte fra l'interfaccia per Windows e il nucleo: gli stessi comandi `area.comando` di Mac e iPhone.
//!
//! Regola di sicurezza: l'archivio vero si apre solo su Windows. Su ogni altro sistema (il Mac dove si
//! sviluppa) si apre soltanto un archivio temporaneo con i dati di prova del nucleo.

pub mod aggiornamenti;
pub mod archivio;
pub mod assistente;
pub mod avvisi;
pub mod blocchi;
pub mod cartelle;
pub mod chiusure;
mod figure;
pub mod files;
pub mod mappa;
pub mod online;
pub mod pdf;
mod resti;
pub mod rete;
mod interrotta;
mod secret;
pub mod sync;
mod voce;

use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

/// Esito dell'apertura. Se l'archivio non si è aperto ogni comando viene rifiutato: senza questo controllo il
/// nucleo ne userebbe uno vuoto in memoria, e ciò che si scrive sparirebbe alla chiusura.
static OPENED: OnceLock<Result<Opened, Failure>> = OnceLock::new();

#[derive(Debug, Clone)]
pub struct Opened {
    pub path: PathBuf,
    pub demo: bool,
}

#[derive(Debug, Clone)]
pub struct Failure {
    pub code: String,
    pub message: String,
}

/// Cartella dei dati: `%LOCALAPPDATA%\eu.wellcraft.windows`. Non `…\WellCraft`, dove Tauri installa il programma.
/// Disinstallando resta, salvo che la persona spunti «cancella i dati». Non quella «Roaming»: un archivio SQLite non
/// va copiato in rete da Windows.
#[cfg(windows)]
pub fn data_dir() -> Option<PathBuf> {
    std::env::var_os("LOCALAPPDATA").map(PathBuf::from).filter(|d| d.is_absolute()).map(|d| d.join("eu.wellcraft.windows"))
}

#[cfg(not(windows))]
pub fn data_dir() -> Option<PathBuf> {
    None
}

/// Apre l'archivio una volta sola. La prova parte solo con `demo`, o fuori da Windows: se su Windows manca la cartella
/// dei dati è un errore e non si scrive niente, altrimenti ciò che la persona registra sparirebbe alla chiusura.
pub fn start(demo: bool, catalog: Option<&Path>) -> Result<Opened, Failure> {
    static RESUMED: std::sync::Once = std::sync::Once::new();
    let o = OPENED.get_or_init(|| open(demo || cfg!(not(windows)), data_dir(), catalog)).clone();
    // Una volta sola: le altre finestre aspettano qui, e nessuna legge prima.
    RESUMED.call_once(|| if let Ok(o) = &o {
        if let Some(dir) = o.path.parent().filter(|_| !o.demo) { interrotta::finish(dir) }
    });
    o
}

fn open(demo: bool, data: Option<PathBuf>, catalog: Option<&Path>) -> Result<Opened, Failure> {
    let io = |e: std::io::Error| Failure { code: "store".into(), message: format!("Non riesco a preparare la cartella dei dati: {e}") };
    let path = if demo {
        let dir = std::env::temp_dir().join(format!("wellcraft-prova-{}", std::process::id()));
        std::fs::create_dir_all(&dir).map_err(io)?;
        dir.join("prova.sqlite")
    } else {
        let dir = data.ok_or_else(|| Failure { code: "store".into(), message: "Non trovo la cartella dei dati di Windows.".into() })?;
        std::fs::create_dir_all(&dir).map_err(io)?;
        dir.join("wellcraft.sqlite")
    };
    let core = |e: wellcraft_core::CoreError| Failure { code: e.code, message: e.message };
    wellcraft_core::open(&path.to_string_lossy()).map_err(core)?;
    if demo {
        wellcraft_core::call("system.load_demo", &json!({})).map_err(core)?;
    }
    if let Some(dir) = catalog.and_then(Path::parent) {
        figure::start(&dir.join("figure.bin"));
    }
    // Senza catalogo la ricerca mostra solo gli alimenti della persona: non è un errore che ferma l'app.
    if let Some(c) = catalog.filter(|c| c.is_file()) {
        let _ = wellcraft_core::call("catalog.open", &json!({ "path": c.to_string_lossy() }));
    }
    if let Some(dir) = path.parent().filter(|_| !demo).map(Path::to_path_buf) {
        std::thread::spawn(move || archivio::prune(&dir, std::time::SystemTime::now()));
    }
    Ok(Opened { path, demo })
}

/// L'archivio aperto e la sua cartella, dove stanno anche documenti e foto.
pub fn archive() -> Option<PathBuf> {
    OPENED.get()?.as_ref().ok().map(|o| o.path.clone())
}
pub fn root() -> Option<PathBuf> {
    archive()?.parent().map(Path::to_path_buf)
}

/// Alla chiusura toglie la cartella temporanea dei dati di prova. L'archivio vero non si tocca mai.
pub fn cleanup() {
    assistente::shutdown();
    if let Some(Ok(o)) = OPENED.get() {
        if o.demo {
            // Windows non cancella un file aperto: prima il nucleo lascia l'archivio.
            let _ = wellcraft_core::open(":memory:");
            if let Some(dir) = o.path.parent().filter(|d| d.starts_with(std::env::temp_dir())) {
                let _ = std::fs::remove_dir_all(dir);
            }
        }
    }
}

/// Esegue un comando e risponde sempre `{ok, data}` oppure `{ok, error: {code, message}}`.
pub fn call(cmd: &str, args: Value) -> Value {
    match OPENED.get() {
        Some(Ok(_)) => {}
        Some(Err(f)) => return failure(&f.code, &f.message),
        None => return failure("store", "L'archivio non è ancora aperto."),
    }
    // Non è un comando del nucleo: i disegni stanno in un file a parte, che si legge e basta.
    if cmd == "figura" {
        return json!({ "ok": true, "data": figure::read(&args) });
    }
    if cmd.starts_with("sincro.") {
        return match sync::call(cmd, &args) {
            Ok(data) => json!({ "ok": true, "data": data }),
            Err((code, message)) => failure(&code, &message),
        };
    }
    if cmd.starts_with("assistente.") {
        return match assistente::call(cmd, &args) {
            Ok(data) => json!({ "ok": true, "data": data }),
            Err((code, message)) => failure(&code, &message),
        };
    }
    if cmd.starts_with("archivio.") {
        return match archivio::call(cmd, &args) {
            Ok(data) => json!({ "ok": true, "data": data }),
            Err(e) => failure(&e.code, &e.message),
        };
    }
    let fuori = match cmd.split('.').next() {
        Some("online") => Some(online::call(cmd, &args)),
        Some("mappa") => Some(mappa::call(cmd, &args)),
        Some("voce") => Some(voce::call(cmd, &args)),
        _ => None,
    };
    if let Some(r) = fuori {
        return match r {
            Ok(data) => json!({ "ok": true, "data": data }),
            Err((code, message)) => failure(&code, &message),
        };
    }
    let args = with_language(cmd, args);
    let r = if cmd == "sync.erase.confirm" { archivio::erase_asked() } else { wellcraft_core::call(cmd, &args) };
    match r {
        Ok(data) => json!({ "ok": true, "data": data }),
        Err(e) => failure(&e.code, &e.message),
    }
}

fn failure(code: &str, message: &str) -> Value {
    json!({ "ok": false, "error": { "code": code, "message": message } })
}

/// I testi dei permessi dipendono dalla lingua e il nucleo registra l'impronta di quello mostrato: per ora solo italiano.
fn with_language(cmd: &str, args: Value) -> Value {
    let mut args = if args.is_null() { json!({}) } else { args };
    if cmd.starts_with("privacy.") {
        if let Some(o) = args.as_object_mut() {
            o.entry("lang").or_insert_with(|| json!("it"));
        }
    }
    args
}

#[cfg(test)]
mod tests {
    use super::*;

    // Un solo test: l'apertura è unica per processo.
    #[test]
    fn refuses_before_opening_then_reads_writes_and_reads_back() {
        assert_eq!(call("system.ping", Value::Null)["error"]["code"], "store");
        // Senza la cartella dei dati e senza `--demo`: errore, e nessun archivio di prova al suo posto.
        let trial = std::env::temp_dir().join(format!("wellcraft-prova-{}", std::process::id()));
        assert_eq!(open(false, None, None).unwrap_err().code, "store");
        assert!(!trial.exists());
        let o = start(true, None).unwrap();
        assert!(o.demo && o.path.starts_with(std::env::temp_dir()));

        let day = json!({ "date": "2026-12-04" });
        let water = || call("nutrition.water.day", day.clone())["data"]["ml"].as_f64();
        let before = water().expect("acqua del giorno");
        assert_eq!(call("nutrition.water.add", json!({ "date": "2026-12-04", "ml": 250 }))["ok"], true);
        assert_eq!(water(), Some(before + 250.0));

        assert_eq!(call("mars.go", json!({}))["error"]["code"], "unknown_command");
        avvisi::tests::plans_from_the_archive_and_marks_only_known_codes();
        mappa::tests::nothing_leaves_when_the_map_is_off();
        online::tests::nothing_leaves_when_off_and_a_product_is_saved();
        sync::tests::links_here_makes_a_code_and_exchanges();
        resti::tests::leftovers_are_told_retried_and_nothing_newer_is_touched();
        archivio::tests::exports_reads_back_and_wipes();
        interrotta::tests::an_interrupted_erase_is_finished_at_the_next_start();
        cleanup();
        assert!(!o.path.parent().unwrap().exists(), "l'archivio di prova resta sul disco");
    }

    #[cfg(not(windows))]
    #[test]
    fn real_archive_is_unreachable_off_windows() {
        assert!(data_dir().is_none());
    }
}
