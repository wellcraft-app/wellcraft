//! Una cartella da guardare, per area, solo se la persona la sceglie (`DocFolder` in mac/App/DocQueue.swift).
//! Si guarda all'apertura di «Importa documenti»; i file restano dov'erano. L'elenco sta accanto all'archivio.
use crate::{archivio::write, files};
use serde_json::{json, Map, Value};
use std::path::{Path, PathBuf};

const LIST: &str = "cartelle-guardate.json";
const AREAS: [&str; 3] = ["training", "nutrition", "health"];

fn all(root: &Path) -> Map<String, Value> {
    std::fs::read(root.join(LIST)).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default()
}
fn save(root: &Path, m: &Map<String, Value>) -> std::io::Result<()> {
    if m.is_empty() {
        return match std::fs::remove_file(root.join(LIST)) { Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e), _ => Ok(()) };
    }
    write(&root.join(LIST), &serde_json::to_vec(m)?)
}
/// Il nome della cartella guardata, se c'è.
pub fn name(root: &Path, area: &str) -> Option<String> {
    let p = PathBuf::from(all(root).get(area)?["path"].as_str()?);
    Some(p.file_name().map_or_else(|| p.to_string_lossy().into_owned(), |n| n.to_string_lossy().into_owned()))
}
/// Sceglie la cartella, o con `None` smette di guardarla. Ciò che si era già visto si dimentica.
pub fn set(root: &Path, area: &str, dir: Option<&Path>) -> std::io::Result<()> {
    if !AREAS.contains(&area) { return Err(std::io::Error::new(std::io::ErrorKind::InvalidInput, "Area sconosciuta.")); }
    let mut m = all(root);
    match dir {
        Some(d) => { m.insert(area.into(), json!({ "path": d.to_string_lossy(), "seen": [] })); }
        None => { m.remove(area); }
    }
    save(root, &m)
}
/// Dopo «Cancella tutto»: non si guarda più niente.
pub fn forget(root: &Path) {
    let _ = std::fs::remove_file(root.join(LIST));
}
/// I file nuovi dall'ultima volta, già leggibili come se li avesse scelti la persona. Quelli già visti non tornano, nemmeno se tolti dall'elenco.
pub fn fresh(root: &Path, area: &str, kinds: &[String]) -> std::io::Result<Value> {
    let mut m = all(root);
    let Some(it) = m.get_mut(area) else { return Ok(json!([])) };
    let Some(dir) = it["path"].as_str().map(PathBuf::from) else { return Ok(json!([])) };
    let Ok(list) = std::fs::read_dir(dir) else { return Ok(json!([])) };   // staccata o tolta: si riprova la prossima volta
    let mut seen: Vec<String> = it["seen"].as_array().into_iter().flatten().filter_map(|v| v.as_str().map(String::from)).collect();
    let mut new = vec![];
    for e in list.flatten() {
        let (p, n) = (e.path(), e.file_name().to_string_lossy().into_owned());
        let Ok(k) = e.metadata() else { continue };   // non segue i collegamenti
        let ext = p.extension().unwrap_or_default().to_string_lossy().to_lowercase();
        if !k.is_file() || n.starts_with('.') || hidden(&k) || !kinds.iter().any(|x| *x == ext) { continue }
        let at = k.modified().ok().and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok()).map_or(0, |d| d.as_millis());
        let key = format!("{n}|{at}");
        if !seen.contains(&key) { seen.push(key); new.push(p) }
    }
    if new.is_empty() { return Ok(json!([])) }
    it["seen"] = json!(seen);
    save(root, &m)?;
    new.sort();
    Ok(files::choose(&new))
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
        assert_eq!(name(r, "health").as_deref(), d.file_name().and_then(|n| n.to_str()));
        let l = fresh(r, "health", &kinds).unwrap();
        assert_eq!(files::read_chosen(l[0]["percorso"].as_str().unwrap()).unwrap(), b"x");
        assert_eq!(names(l), ["a.pdf", "b.PDF"]);
        assert!(names(fresh(r, "health", &kinds).unwrap()).is_empty() && names(fresh(r, "training", &kinds).unwrap()).is_empty());
        std::fs::write(d.join("z.zip"), "x").unwrap();
        assert_eq!(names(fresh(r, "health", &kinds).unwrap()), ["z.zip"]);
        set(r, "health", None).unwrap();
        assert!(name(r, "health").is_none() && !r.join(LIST).exists());
    }
}
