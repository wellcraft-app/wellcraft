//! Una cartella da guardare, per area, solo se la persona la sceglie (`DocFolder` in mac/App/DocQueue.swift).
//! Si guarda all'apertura di «Importa documenti»; i file restano dov'erano. L'elenco sta accanto all'archivio.
use crate::{archivio::write, files};
use serde_json::{json, Map, Value};
use std::io::ErrorKind;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

const LIST: &str = "cartelle-guardate.json";
const AREAS: [&str; 3] = ["training", "nutrition", "health"];

/// Una modifica per volta: due finestre possono importare, scegliere e smettere di guardare insieme.
fn turn() -> std::sync::MutexGuard<'static, ()> {
    static ONE: Mutex<()> = Mutex::new(());
    ONE.lock().unwrap_or_else(|e| e.into_inner())
}
/// Vuoto solo se il file non c'è: uno che non si legge non va riscritto, o si perderebbero le altre aree.
fn all(root: &Path) -> std::io::Result<Map<String, Value>> {
    match std::fs::read(root.join(LIST)) {
        Ok(b) => Ok(serde_json::from_slice(&b)?),
        Err(e) if e.kind() == ErrorKind::NotFound => Ok(Map::new()),
        Err(e) => Err(e),
    }
}
fn save(root: &Path, m: &Map<String, Value>) -> std::io::Result<()> {
    if m.is_empty() {
        return match std::fs::remove_file(root.join(LIST)) { Err(e) if e.kind() != ErrorKind::NotFound => Err(e), _ => Ok(()) };
    }
    write(&root.join(LIST), &serde_json::to_vec(m)?)
}
/// Il nome della cartella guardata, se c'è.
pub fn name(root: &Path, area: &str) -> std::io::Result<Option<String>> {
    let m = all(root)?;
    let p = m.get(area).and_then(|x| x["path"].as_str()).map(PathBuf::from);
    Ok(p.map(|p| p.file_name().map_or_else(|| p.to_string_lossy().into_owned(), |n| n.to_string_lossy().into_owned())))
}
/// Sceglie la cartella, o con `None` smette di guardarla. Ciò che si era già visto si dimentica.
pub fn set(root: &Path, area: &str, dir: Option<&Path>) -> std::io::Result<()> {
    if !AREAS.contains(&area) { return Err(std::io::Error::new(ErrorKind::InvalidInput, "Area sconosciuta.")); }
    let _one = turn();
    let mut m = match all(root) {
        // C'è ma non è un elenco: si mette da parte com'è e se ne comincia uno nuovo, o non si potrebbe più scegliere niente.
        Err(e) if e.kind() == ErrorKind::InvalidData || e.kind() == ErrorKind::UnexpectedEof => {
            std::fs::rename(root.join(LIST), root.join(format!("{LIST}.guasto")))?;
            Map::new()
        }
        r => r?,
    };
    match dir {
        Some(d) => { m.insert(area.into(), json!({ "path": d.to_string_lossy(), "seen": [] })); }
        None => { m.remove(area); }
    }
    save(root, &m)
}
/// Dopo «Cancella tutto»: non si guarda più niente.
pub fn forget(root: &Path) {
    let _one = turn();
    let _ = std::fs::remove_file(root.join(format!("{LIST}.guasto")));
    let _ = std::fs::remove_file(root.join(LIST));
}
/// I file nuovi, già leggibili come se li avesse scelti la persona, ognuno con il suo `segno`. Quelli già visti non tornano, nemmeno se tolti
/// dall'elenco. Visti lo diventano con `saw`, dopo l'importazione: prima, un file che non si riusciva a salvare non si proponeva più.
pub fn fresh(root: &Path, area: &str, kinds: &[String]) -> std::io::Result<Value> {
    let m = all(root)?;
    let Some(it) = m.get(area) else { return Ok(json!([])) };
    let Some(dir) = it["path"].as_str().map(PathBuf::from) else { return Ok(json!([])) };
    let Ok(list) = std::fs::read_dir(dir) else { return Ok(json!([])) };   // staccata o tolta: si riprova la prossima volta
    let seen: Vec<&str> = it["seen"].as_array().into_iter().flatten().filter_map(Value::as_str).collect();
    let mut new = vec![];
    for e in list.flatten() {
        let (p, n) = (e.path(), e.file_name().to_string_lossy().into_owned());
        let Ok(k) = e.metadata() else { continue };   // non segue i collegamenti
        let ext = p.extension().unwrap_or_default().to_string_lossy().to_lowercase();
        if !k.is_file() || n.starts_with('.') || hidden(&k) || !kinds.iter().any(|x| *x == ext) { continue }
        let at = k.modified().ok().and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok()).map_or(0, |d| d.as_millis());
        let key = format!("{n}|{at}");
        if !seen.contains(&key.as_str()) { new.push((p, key)) }
    }
    new.sort();
    let mut out = vec![];
    for (p, key) in new {
        for mut x in files::choose(&[p]).as_array().cloned().unwrap_or_default() {
            x["segno"] = json!(key);
            out.push(x);
        }
    }
    Ok(json!(out))
}
/// Questo file non si propone più. Solo se sta nella cartella che si guarda adesso: nel frattempo può essere cambiata.
pub fn saw(root: &Path, area: &str, file: &Path, key: &str) -> std::io::Result<()> {
    let _one = turn();
    let mut m = all(root)?;
    let Some(it) = m.get_mut(area) else { return Ok(()) };
    if it["path"].as_str().map(Path::new) != file.parent() { return Ok(()) }
    let Some(seen) = it["seen"].as_array_mut() else { return Ok(()) };
    if seen.iter().any(|v| v == key) { return Ok(()) }
    seen.push(json!(key));
    save(root, &m)
}
#[cfg(windows)]
fn hidden(m: &std::fs::Metadata) -> bool {
    std::os::windows::fs::MetadataExt::file_attributes(m) & 0x6 != 0   // nascosto o di sistema
}
#[cfg(not(windows))]
fn hidden(_: &std::fs::Metadata) -> bool { false }

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_new_files_come_once() {
        let (root, dir) = (tempfile::tempdir().unwrap(), tempfile::tempdir().unwrap());
        let (r, d) = (root.path(), dir.path());
        let kinds: Vec<String> = ["pdf", "zip"].map(String::from).to_vec();
        let names = |v: Value| v.as_array().unwrap().iter().map(|x| x["nome"].as_str().unwrap().to_string()).collect::<Vec<_>>();
        for n in ["b.PDF", "a.pdf", "c.exe", ".d.pdf"] { std::fs::write(d.join(n), "x").unwrap(); }
        std::fs::create_dir(d.join("e.pdf")).unwrap();
        assert!(names(fresh(r, "health", &kinds).unwrap()).is_empty(), "senza una cartella scelta non si guarda niente");
        assert!(set(r, "altro", Some(d)).is_err());
        set(r, "health", Some(d)).unwrap();
        assert_eq!(name(r, "health").unwrap().as_deref(), d.file_name().and_then(|n| n.to_str()));
        let l = fresh(r, "health", &kinds).unwrap();
        assert_eq!(files::read_chosen(l[0]["percorso"].as_str().unwrap()).unwrap(), b"x");
        assert_eq!(names(l.clone()), ["a.pdf", "b.PDF"]);
        let see = |x: &Value| saw(r, "health", Path::new(x["percorso"].as_str().unwrap()), x["segno"].as_str().unwrap()).unwrap();
        see(&l[0]);
        assert_eq!(names(fresh(r, "health", &kinds).unwrap()), ["b.PDF"], "non importato: torna");
        saw(r, "health", Path::new("altrove/b.PDF"), l[1]["segno"].as_str().unwrap()).unwrap();
        assert_eq!(names(fresh(r, "health", &kinds).unwrap()), ["b.PDF"], "un'altra cartella non conta");
        see(&l[1]);
        assert!(names(fresh(r, "health", &kinds).unwrap()).is_empty() && names(fresh(r, "training", &kinds).unwrap()).is_empty());
        std::fs::write(d.join("z.zip"), "x").unwrap();
        assert_eq!(names(fresh(r, "health", &kinds).unwrap()), ["z.zip"]);
        set(r, "health", None).unwrap();
        assert!(name(r, "health").unwrap().is_none() && !r.join(LIST).exists());
    }
    #[test]
    fn a_folder_switched_off_stays_off_while_another_imports() {
        let (root, dir) = (tempfile::tempdir().unwrap(), tempfile::tempdir().unwrap());
        let (r, d) = (root.path(), dir.path());
        set(r, "health", Some(d)).unwrap();
        std::thread::scope(|t| {
            t.spawn(|| (0..150).for_each(|i| saw(r, "health", &d.join("a.pdf"), &format!("a.pdf|{i}")).unwrap()));
            t.spawn(|| (0..150).for_each(|_| { set(r, "training", Some(d)).unwrap(); set(r, "training", None).unwrap(); }));
        });
        let m = all(r).unwrap();
        assert!(m.get("training").is_none());
        assert_eq!(m["health"]["seen"].as_array().unwrap().len(), 150);
    }
    #[test]
    fn a_list_that_cannot_be_read_is_not_empty() {
        let (root, dir) = (tempfile::tempdir().unwrap(), tempfile::tempdir().unwrap());
        let (r, d, kinds) = (root.path(), dir.path(), ["pdf".to_string()]);
        std::fs::create_dir(r.join(LIST)).unwrap();   // una cartella al posto del file: la lettura non riesce, e non è «non c'è»
        assert!(set(r, "health", Some(d)).is_err() && fresh(r, "health", &kinds).is_err() && name(r, "health").is_err());
        assert!(saw(r, "health", &d.join("a.pdf"), "a.pdf|1").is_err() && r.join(LIST).is_dir());
        std::fs::remove_dir(r.join(LIST)).unwrap();
        std::fs::write(r.join(LIST), "{\"training\":").unwrap();
        assert!(fresh(r, "training", &kinds).is_err());
        set(r, "health", Some(d)).unwrap();
        assert!(name(r, "health").unwrap().is_some() && std::fs::read(r.join(format!("{LIST}.guasto"))).unwrap() == b"{\"training\":");
        forget(r);
        assert_eq!(std::fs::read_dir(r).unwrap().count(), 0);
    }
}
