//! I file che «Cancella tutto» non è riuscito a togliere, per esempio perché aperti in un altro programma. L'elenco resta accanto all'archivio finché non
//! sono andati via: si dice alla persona, che può riprovare, e si riprova a ogni avvio. Si tolgono solo quei file, mai ciò che è nato dopo.
use crate::archivio::{owned, write};
use std::path::{Component, Path, PathBuf};

const LIST: &str = "da-togliere.json";

fn listed(root: &Path) -> Vec<String> {
    std::fs::read(root.join(LIST)).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default()
}
/// Il file dentro una delle cartelle che si svuotano; niente altro, anche se l'elenco è stato cambiato a mano.
pub fn inside(root: &Path, file: &str, folders: &[&str]) -> Option<PathBuf> {
    let p = Path::new(file);
    let plain = p.components().all(|c| matches!(c, Component::Normal(_)));
    (plain && folders.iter().any(|f| file.strip_prefix(f).is_some_and(|r| r.starts_with('/')))).then(|| p.components().fold(root.to_path_buf(), |a, c| a.join(c)))
}
pub fn files(dir: &Path, name: &str, out: &mut Vec<String>) {
    for e in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        let n = format!("{name}/{}", e.file_name().to_string_lossy());
        // Un collegamento non si segue: si toglie lui, non ciò a cui porta.
        if e.file_type().is_ok_and(|t| t.is_dir()) { files(&e.path(), &n, out) } else { out.push(n) }
    }
}
/// Toglie le cartelle rimaste vuote.
fn tidy(dir: &Path) {
    for e in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        if e.file_type().is_ok_and(|t| t.is_dir()) { tidy(&e.path()) }
    }
    let _ = std::fs::remove_dir(dir);
}

/// Dopo una cancellazione non riuscita del tutto: segna che cosa è rimasto in quelle cartelle.
pub fn note(root: &Path, left: &[String]) {
    let mut all = vec![];
    for f in left { files(&f.split('/').fold(root.to_path_buf(), |p, d| p.join(d)), f, &mut all) }
    all.sort();
    if all.is_empty() { let _ = std::fs::remove_file(root.join(LIST)); } else { let _ = write(&root.join(LIST), &serde_json::to_vec(&all).unwrap_or_default()); }
}

/// Toglie questi file, e solo questi; quelli che non si lasciano togliere si aggiungono all'elenco.
pub fn remove(root: &Path, files: impl IntoIterator<Item = String>, folders: &[&str]) {
    let mut left: Vec<String> = files.into_iter().filter(|f| inside(root, f, folders).is_some_and(|p| std::fs::remove_file(&p).is_err() && p.symlink_metadata().is_ok())).collect();
    tidy_all(root, folders);
    if left.is_empty() { return }
    left.extend(listed(root));
    left.sort();
    left.dedup();
    let _ = write(&root.join(LIST), &serde_json::to_vec(&left).unwrap_or_default());
}
fn tidy_all(root: &Path, folders: &[&str]) {
    for f in folders {
        let p = f.split('/').fold(root.to_path_buf(), |p, d| p.join(d));
        if p.symlink_metadata().is_ok_and(|m| m.is_dir()) { tidy(&p) }
    }
}

/// Riprova. Risponde con le cartelle in cui resta ancora qualcosa. Un file che ora ha una voce nell'archivio è della persona: non si tocca.
pub fn retry(root: &Path, folders: &[&str]) -> Vec<String> {
    let list = listed(root);
    if list.is_empty() { return vec![] }
    let Ok(mine) = owned() else { return names(&list, folders) };
    let still: Vec<String> = list.into_iter().filter(|f| {
        let Some(p) = inside(root, f, folders) else { return false };
        !mine.contains(f) && p.symlink_metadata().is_ok() && std::fs::remove_file(&p).is_err() && p.symlink_metadata().is_ok()
    }).collect();
    tidy_all(root, folders);
    if still.is_empty() { let _ = std::fs::remove_file(root.join(LIST)); } else { let _ = write(&root.join(LIST), &serde_json::to_vec(&still).unwrap_or_default()); }
    names(&still, folders)
}
fn names(list: &[String], folders: &[&str]) -> Vec<String> {
    folders.iter().filter(|d| list.iter().any(|f| f.strip_prefix(**d).is_some_and(|r| r.starts_with('/')))).map(|d| d.to_string()).collect()
}

#[cfg(test)]
pub mod tests {
    use super::*;

    /// Con l'archivio di prova aperto. Una cartella al posto di un file fa la parte di quello che Windows non lascia togliere.
    pub fn leftovers_are_told_retried_and_nothing_newer_is_touched() {
        let d = tempfile::tempdir().unwrap();
        let (r, folders) = (d.path(), ["Foto", "Salute/Documenti"]);
        let dir = r.join("Salute").join("Documenti");
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("referto.pdf"), "x").unwrap();
        note(r, &["Salute/Documenti".into()]);
        assert_eq!(listed(r), ["Salute/Documenti/referto.pdf"]);
        std::fs::remove_file(dir.join("referto.pdf")).unwrap();
        std::fs::create_dir(dir.join("referto.pdf")).unwrap();
        std::fs::write(dir.join("referto.pdf").join("fermo"), "x").unwrap();
        std::fs::write(dir.join("nuovo.pdf"), "nato dopo").unwrap();
        assert_eq!(retry(r, &folders), ["Salute/Documenti"], "si dice quale cartella");
        std::fs::remove_dir_all(dir.join("referto.pdf")).unwrap();
        std::fs::write(dir.join("referto.pdf"), "x").unwrap();
        assert!(retry(r, &folders).is_empty());
        assert!(!dir.join("referto.pdf").exists() && !r.join(LIST).exists());
        assert_eq!(std::fs::read(dir.join("nuovo.pdf")).unwrap(), b"nato dopo");
        // Una cancellazione ripresa all'avvio toglie solo i suoi, e ciò che non va via si aggiunge a quelli già segnati.
        std::fs::write(dir.join("vecchio.pdf"), "x").unwrap();
        std::fs::create_dir_all(r.join("Foto").join("ferma.jpg").join("dentro")).unwrap();
        std::fs::write(r.join(LIST), r#"["Salute/Documenti/altro.pdf"]"#).unwrap();
        remove(r, ["Salute/Documenti/vecchio.pdf".to_string(), "Foto/ferma.jpg".to_string()], &["Salute/Documenti"]);
        assert!(!dir.join("vecchio.pdf").exists() && dir.join("nuovo.pdf").exists());
        assert_eq!(listed(r), ["Salute/Documenti/altro.pdf"], "fuori dalle cartelle date non si guarda");
        std::fs::write(r.join("Foto").join("ferma.jpg").join("dentro").join("x"), "x").unwrap();
        remove(r, ["Foto/ferma.jpg".to_string()], &["Foto"]);
        assert_eq!(listed(r), ["Foto/ferma.jpg", "Salute/Documenti/altro.pdf"]);
        std::fs::remove_dir_all(r.join("Foto")).unwrap();
        // Un elenco cambiato a mano non porta fuori da quelle cartelle.
        std::fs::write(r.join("wellcraft.sqlite"), "archivio").unwrap();
        std::fs::write(r.join(LIST), r#"["wellcraft.sqlite","Foto/../wellcraft.sqlite"]"#).unwrap();
        assert!(retry(r, &folders).is_empty() && r.join("wellcraft.sqlite").exists());
    }
}
