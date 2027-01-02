//! «Cancella tutto» interrotto (`DataFiles.Wipe` in apple/App/DataFiles.swift, `MoreData.finishWipe` in MoreServices.swift). Un segno accanto all'archivio
//! si scrive prima di cancellare, con i file che c'erano, e va via alla fine. Se il programma si chiude in mezzo, all'avvio dopo si finisce da lì, una
//! volta sola e prima che le finestre leggano: vanno via solo quei file, e solo se l'archivio conferma che i dati non ci sono più. Con i dati di prova
//! niente segno: `root` è vuoto.
use crate::archivio::{owned, write, FOLDERS};
use serde_json::{json, Map, Value};
use std::collections::HashSet;
use std::path::{Path, PathBuf};
use wellcraft_core::{call as core, CoreError};

const MARK: &str = "cancellazione-in-corso.json";
/// Chi ha deciso: la persona solo per questo PC, la persona per tutti i dispositivi, un altro dispositivo.
pub const HERE: &str = "qui";
pub const EVERYWHERE: &str = "ovunque";
pub const ASKED: &str = "chiesta";
/// A che punto si è: i dati potrebbero esserci ancora; non ci sono più; restano i file; resta ciò che tiene la pagina (riquadri e avvisi).
const BEGUN: &str = "iniziata";
pub const ERASED: &str = "cancellata";
pub const FILES: &str = "file";
pub const PAGE: &str = "pagina";

/// Il segno; vuoto con i dati di prova o se non si è potuto scrivere (disco pieno): si cancella lo stesso, ma dopo un'interruzione non si riprende.
pub struct Mark(Option<(PathBuf, Value)>);

impl Mark {
    /// Prima di cancellare.
    pub fn begin(root: Option<&Path>, how: &str) -> Mark {
        // Dopo una chiusura, che i dati non ci siano più lo dice questa voce: ogni cancellazione decisa qui la toglie.
        if root.is_none() || (how != ASKED && core("settings.set", &json!({ "key": "onboarding.done", "value": "true" })).is_err()) {
            return Mark(None);
        }
        Mark::at(root, how, BEGUN)
    }
    /// Il nucleo ha già cancellato, su richiesta di un altro dispositivo.
    pub fn erased(root: Option<&Path>) -> Mark {
        Mark::at(root, ASKED, ERASED)
    }
    fn at(root: Option<&Path>, how: &str, step: &str) -> Mark {
        let Some(root) = root else { return Mark(None) };
        let v = json!({ "come": how, "passo": step, "file": Value::Object(numbered(root)) });
        Mark(save(root, &v).then(|| (root.to_path_buf(), v)))
    }
    pub fn step(&mut self, to: &str) {
        if let Some((root, v)) = &mut self.0 {
            v["passo"] = json!(to);
            save(root, v);
        }
    }
    /// La cancellazione non è riuscita. Se però i dati sono già andati via il segno resta: il resto si fa al prossimo avvio.
    pub fn failed(self) {
        if let Some((root, v)) = self.0 {
            if matches!(gone(&v), Ok(false)) { end(&root) }
        }
    }
    /// Non c'era niente da cancellare.
    pub fn drop_it(self) {
        if let Some((root, _)) = self.0 { end(&root) }
    }
}

fn save(root: &Path, v: &Value) -> bool {
    let done = write(&root.join(MARK), v.to_string().as_bytes()).is_ok();
    #[cfg(test)]
    tests::stop_here(&v["passo"]);
    done
}
fn end(root: &Path) {
    let _ = std::fs::remove_file(root.join(MARK));
}
fn pending(root: &Path) -> Option<Value> {
    std::fs::read(root.join(MARK)).ok().and_then(|b| serde_json::from_slice(&b).ok())
}
fn gone(v: &Value) -> Result<bool, CoreError> {
    if v["come"] == ASKED {
        return Ok(core("sync.erase.asked", &json!({}))?["asked"] != true);
    }
    Ok(core("settings.get", &json!({ "key": "onboarding.done" }))?["value"].is_null())
}

/// I file di quelle cartelle, ognuno con il suo numero: uno messo dopo ne ha un altro, anche con lo stesso nome.
fn numbered(root: &Path) -> Map<String, Value> {
    let mut all = vec![];
    for f in FOLDERS {
        let dir = f.split('/').fold(root.to_path_buf(), |p, d| p.join(d));
        // Un collegamento porta altrove: lì non si guarda.
        if dir.symlink_metadata().is_ok_and(|m| m.is_dir()) { crate::resti::files(&dir, f, &mut all) }
    }
    all.into_iter().filter_map(|f| { let n = number(&crate::resti::inside(root, &f, &FOLDERS)?)?; Some((f, json!(n))) }).collect()
}
/// Volume e numero del file sul disco. Di un collegamento si guarda lui, non ciò a cui porta.
#[cfg(not(windows))]
fn number(p: &Path) -> Option<String> {
    use std::os::unix::fs::MetadataExt;
    let m = p.symlink_metadata().ok()?;
    Some(format!("{}-{}", m.dev(), m.ino()))
}
#[cfg(windows)]
fn number(p: &Path) -> Option<String> {
    use std::os::windows::{fs::OpenOptionsExt, io::AsRawHandle};
    // BY_HANDLE_FILE_INFORMATION: tredici numeri da 32 bit. 7 il volume, 11 e 12 il numero del file.
    #[link(name = "kernel32")]
    extern "system" {
        fn GetFileInformationByHandle(file: *mut std::ffi::c_void, info: *mut [u32; 13]) -> i32;
    }
    const BACKUP_SEMANTICS: u32 = 0x0200_0000;
    const OPEN_REPARSE_POINT: u32 = 0x0020_0000;
    // Nessun diritto di lettura: si apre anche un file che un altro programma tiene per sé.
    let f = std::fs::OpenOptions::new().access_mode(0).share_mode(7).custom_flags(BACKUP_SEMANTICS | OPEN_REPARSE_POINT).open(p).ok()?;
    let mut i = [0u32; 13];
    // Windows scrive solo in `i`, grande quanto chiede.
    (unsafe { GetFileInformationByHandle(f.as_raw_handle().cast(), &mut i) } != 0).then(|| format!("{}-{}", i[7], (u64::from(i[11]) << 32) | u64::from(i[12])))
}

/// All'avvio, prima di ogni finestra: finisce una cancellazione interrotta. Se i dati ci sono ancora non tocca niente.
pub fn finish(root: &Path) {
    let Some(v) = pending(root) else { return };
    let mut mark = Mark(Some((root.to_path_buf(), v.clone())));
    if v["passo"] == PAGE { return }
    if v["passo"] == BEGUN {
        match gone(&v) {
            Err(_) => return,
            Ok(false) => return end(root),
            Ok(true) => mark.step(ERASED),
        }
    }
    // Una volta sola: dopo, la persona può essersi ricollegata o aver scelto un'altra cartella.
    if v["passo"] != FILES {
        let _ = core("settings.set", &json!({ "key": "onboarding.done", "value": "true" }));
        crate::avvisi::forget();
        if v["come"] == HERE { crate::sync::hold().unlink(); }
        crate::blocchi::clear(root);
        crate::cartelle::forget(root);
        mark.step(FILES);
    }
    // Un file che ora ha una voce è della persona. Se non si può sapere, si riprova al prossimo avvio.
    let Ok(mine) = owned() else { return };
    let old: HashSet<String> = v["file"].as_object().into_iter().flatten()
        .filter(|(f, n)| !mine.contains(*f) && crate::resti::inside(root, f, &FOLDERS).and_then(|p| number(&p)).is_some_and(|x| **n == x))
        .map(|(f, _)| f.clone()).collect();
    let copies = crate::assistente::wiping_only(|f| old.contains(f));
    crate::resti::remove(root, old.iter().cloned(), &FOLDERS);
    copies();
    mark.step(PAGE);
}

/// La pagina deve ancora togliere riquadri, bozze e avvisi di una cancellazione finita.
pub fn page_due(root: Option<&Path>) -> bool {
    root.and_then(pending).is_some_and(|v| v["passo"] == PAGE)
}
/// La pagina l'ha fatto. Con una cancellazione ancora in corso il segno resta.
pub fn page_done(root: Option<&Path>) {
    if let Some(r) = root.filter(|r| page_due(Some(r))) { end(r) }
}

#[cfg(test)]
pub mod tests {
    use super::*;

    fn put(root: &Path, f: &str, text: &str) -> PathBuf {
        let p = f.split('/').fold(root.to_path_buf(), |p, d| p.join(d));
        std::fs::create_dir_all(p.parent().unwrap()).unwrap();
        std::fs::write(&p, text).unwrap();
        p
    }
    const OLD: [&str; 6] = ["Foto/1.jpg", "Foto/2.jpg", "Salute/Documenti/3.pdf", "Documenti/4.pdf", "Copie/prima-di-collegare-5.json", "Conversazioni/6/allegati/7.pdf"];

    /// Con l'archivio di prova aperto. Il programma si chiude prima o dopo la cancellazione nel nucleo; i file stanno in una cartella a parte.
    pub fn an_interrupted_erase_is_finished_at_the_next_start() {
        let d = tempfile::tempdir().unwrap();
        let r = d.path();
        let there = |f: &str| f.split('/').fold(r.to_path_buf(), |p, d| p.join(d)).exists();
        let archive = put(r, "wellcraft.sqlite", "archivio");
        for f in OLD { put(r, f, "di prima"); }

        finish(r);
        assert!(OLD.iter().all(|f| there(f)), "senza segno non si tocca niente");
        assert!(Mark::begin(None, HERE).0.is_none(), "con i dati di prova niente segno");

        // Chiuso prima di cancellare: i dati ci sono, e anche i file.
        for how in [HERE, EVERYWHERE] {
            let m = Mark::begin(Some(r), how);
            assert_eq!(m.0.as_ref().unwrap().1["file"].as_object().unwrap().len(), OLD.len());
            finish(r);
            assert!(OLD.iter().all(|f| there(f)) && pending(r).is_none(), "{how}: i dati ci sono ancora");
        }
        // Non riuscita: il segno va via da solo.
        Mark::begin(Some(r), HERE).failed();
        assert!(pending(r).is_none());

        // Chiuso dopo. Intanto un file era già andato, uno è stato sostituito con lo stesso nome e uno è nuovo.
        let _ = Mark::begin(Some(r), HERE);
        core("system.reset_all", &json!({})).unwrap();
        std::fs::remove_file(r.join("Foto").join("1.jpg")).unwrap();
        std::fs::rename(put(r, "Foto/nuovo.parte", "di dopo"), r.join("Foto").join("2.jpg")).unwrap();
        put(r, "Foto/nuova.jpg", "di dopo");
        Mark(pending(r).map(|v| (r.to_path_buf(), v))).failed();
        assert!(pending(r).is_some(), "i dati sono già via: il segno resta");
        finish(r);
        assert!(OLD[2..].iter().all(|f| !there(f)), "documenti, copie e conversazioni di prima vanno via");
        assert_eq!(std::fs::read_to_string(r.join("Foto").join("2.jpg")).unwrap(), "di dopo");
        assert!(there("Foto/nuova.jpg") && archive.exists());
        assert_eq!(core("settings.get", &json!({ "key": "onboarding.done" })).unwrap()["value"], "true", "si resta dentro l'app");

        // Resta ciò che tiene la pagina. Finché non l'ha fatto, riaprire non toglie altri file.
        assert!(page_due(Some(r)));
        finish(r);
        assert!(there("Foto/2.jpg") && page_due(Some(r)));
        page_done(Some(r));
        assert!(!page_due(Some(r)) && pending(r).is_none());

        // Un segno cambiato a mano non porta fuori da quelle cartelle.
        let n = number(&archive).unwrap();
        assert!(save(r, &json!({ "come": EVERYWHERE, "passo": FILES, "file": { "wellcraft.sqlite": n, "Foto/../wellcraft.sqlite": n } })));
        finish(r);
        assert!(archive.exists());
        page_done(Some(r));

        // La cancellazione in corso non si chiude perché una pagina ha finito la sua parte.
        let mut m = Mark::erased(Some(r));
        page_done(Some(r));
        assert!(pending(r).is_some());
        m.step(PAGE);
        page_done(Some(r));
        assert!(pending(r).is_none());
    }

    /// Con la richiesta di un altro dispositivo in attesa: chiuso prima del sì, non si tocca niente.
    pub fn a_request_still_waiting_removes_nothing() {
        let d = tempfile::tempdir().unwrap();
        let p = put(d.path(), "Foto/1.jpg", "di prima");
        let _ = Mark::begin(Some(d.path()), ASKED);
        finish(d.path());
        assert!(p.exists() && pending(d.path()).is_none());
    }
    /// Dopo il sì: la richiesta non aspetta più, e i file di prima vanno via.
    pub fn a_request_already_answered_is_finished() {
        let d = tempfile::tempdir().unwrap();
        let p = put(d.path(), "Foto/1.jpg", "di prima");
        let _ = Mark::begin(Some(d.path()), ASKED);
        finish(d.path());
        assert!(!p.exists() && page_due(Some(d.path())));
    }

    /// Solo nelle prove: il processo figlio si ferma appena scritto quel passo, e lì viene chiuso.
    const STOP: &str = "WC_PROVA_PASSO";
    const DATA: &str = "WC_PROVA_DATI";
    pub fn stop_here(step: &Value) {
        if std::env::var(STOP).is_ok_and(|s| *step == s) {
            std::fs::write(Path::new(&std::env::var_os(DATA).unwrap()).join("fermo"), "").unwrap();
            std::thread::sleep(std::time::Duration::from_secs(120));
            panic!("nessuno mi ha chiuso");
        }
    }
    /// Un processo di questa stessa prova, con il suo archivio vero: «cancella» preme «Cancella tutto», «riapri» apre il programma e basta.
    fn process(data: &Path, role: &str, step: &str) -> std::process::Child {
        std::process::Command::new(std::env::current_exe().unwrap())
            .args(["--exact", "interrotta::tests::the_other_process", "--ignored", "--nocapture"])
            .env(DATA, data).env("LOCALAPPDATA", data).env("WC_PROVA_RUOLO", role).env(STOP, step).spawn().unwrap()
    }
    #[test]
    #[ignore = "la avvia closed_for_real_and_opened_again"]
    fn the_other_process() {
        let Some(data) = std::env::var_os(DATA).map(PathBuf::from) else { return };
        // `start` fuori da Windows apre solo dati di prova: qui l'archivio è quello vero, in una cartella inventata.
        crate::OPENED.get_or_init(|| crate::open(false, Some(data.join("eu.wellcraft.windows")), None));
        let o = crate::start(false, None).unwrap();
        assert!(!o.demo && o.path.starts_with(&data));
        let day = json!({ "date": "2026-12-04" });
        let ok = |cmd: &str, a: Value| { let r = crate::call(cmd, a); assert_eq!(r["ok"], true, "{cmd}: {r}"); r["data"].clone() };
        if std::env::var("WC_PROVA_RUOLO").unwrap() == "cancella" {
            ok("nutrition.water.add", json!({ "date": "2026-12-04", "ml": 777 }));
            ok("archivio.cancella", json!({ "ovunque": false }));
            panic!("doveva essere chiuso prima");
        }
        std::fs::write(data.join("acqua"), ok("nutrition.water.day", day)["ml"].as_f64().unwrap().to_string()).unwrap();
        std::fs::write(data.join("pagina"), if crate::archivio::resumed() { "da fare" } else { "" }).unwrap();
        ok("archivio.finita", json!({}));
        crate::cleanup();
    }

    /// Il programma chiuso davvero, senza preavviso, a ogni passo di «Cancella tutto», e poi riaperto.
    #[test]
    fn closed_for_real_and_opened_again() {
        for step in [BEGUN, ERASED, FILES, PAGE] {
            let d = tempfile::tempdir().unwrap();
            let r = d.path().join("eu.wellcraft.windows");
            let at = |f: &str| f.split('/').fold(r.clone(), |p, x| p.join(x));
            for f in OLD { put(&r, f, "di prima"); }

            let mut app = process(d.path(), "cancella", step);
            let until = std::time::Instant::now() + std::time::Duration::from_secs(90);
            while !d.path().join("fermo").exists() {
                assert!(app.try_wait().unwrap().is_none() && std::time::Instant::now() < until, "{step}: non ci è arrivato");
                std::thread::sleep(std::time::Duration::from_millis(20));
            }
            app.kill().unwrap();   // su Windows è TerminateProcess: nessuna pulizia
            assert!(!app.wait().unwrap().success());
            assert_eq!(pending(&r).unwrap()["passo"], step);
            assert_eq!(OLD.iter().filter(|f| at(f).exists()).count(), if step == PAGE { 0 } else { OLD.len() }, "{step}");

            // Mentre è chiuso: un file nuovo con lo stesso nome di uno di prima.
            if step != BEGUN {
                let new = put(&r, "Foto/nuovo.parte", "di dopo");
                std::fs::rename(new, at(OLD[0])).unwrap();
            }
            assert!(process(d.path(), "riapri", "").wait().unwrap().success(), "{step}: non si riapre");

            let said = |f: &str| std::fs::read_to_string(d.path().join(f)).unwrap();
            assert!(pending(&r).is_none() && at("wellcraft.sqlite").exists(), "{step}");
            if step == BEGUN {
                assert!(said("acqua") == "777" && said("pagina").is_empty(), "i dati ci sono ancora");
                assert!(OLD.iter().all(|f| std::fs::read_to_string(at(f)).unwrap() == "di prima"), "non si tocca niente");
            } else {
                assert!(said("acqua") == "0" && said("pagina") == "da fare", "{step}");
                assert!(OLD[1..].iter().all(|f| !at(f).exists()), "{step}: i file di prima vanno via");
                assert_eq!(std::fs::read_to_string(at(OLD[0])).unwrap(), "di dopo", "{step}: quello nuovo resta");
            }
        }
    }

    #[test]
    fn the_number_follows_the_file_and_not_the_name() {
        let d = tempfile::tempdir().unwrap();
        let (a, b) = (put(d.path(), "a", "1"), put(d.path(), "b", "2"));
        let (na, nb) = (number(&a).unwrap(), number(&b).unwrap());
        assert_ne!(na, nb);
        std::fs::rename(&b, &a).unwrap();
        assert_eq!(number(&a).unwrap(), nb);
        assert!(number(&b).is_none());
    }
}
