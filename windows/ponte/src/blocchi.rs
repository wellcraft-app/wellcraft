//! I file che WebView2 lascia sul disco quando un suo processo si blocca. Dentro c'è un pezzo di memoria della pagina, quindi forse Salute e Diario:
//! non partono verso Microsoft (app/src/ambiente.rs) e non restano nemmeno qui.
use std::path::Path;

/// Dove li mette WebView2, dentro la cartella dell'app (`FailureReportFolderPath`).
const FOLDERS: [&str; 2] = ["EBWebView/Crashpad/reports", "EBWebView/Crashpad/attachments"];

/// Toglie ciò che c'è in quelle cartelle, non le cartelle: WebView2 le tiene aperte. Falso se qualcosa resta.
pub fn clear(root: &Path) -> bool {
    FOLDERS.iter().fold(true, |ok, f| {
        let dir = f.split('/').fold(root.to_path_buf(), |p, d| p.join(d));
        // Un collegamento porta altrove: non è una cartella nostra.
        if !dir.symlink_metadata().is_ok_and(|m| m.is_dir()) { return ok }
        std::fs::read_dir(&dir).into_iter().flatten().flatten().fold(ok, |ok, e| {
            let p = e.path();
            let done = if e.file_type().is_ok_and(|t| t.is_dir()) { std::fs::remove_dir_all(&p) } else { std::fs::remove_file(&p) };
            (done.is_ok() || !p.exists()) && ok
        })
    })
}

#[cfg(test)]
mod tests {
    #[test]
    fn crash_files_go_and_nothing_else_does() {
        let d = tempfile::tempdir().unwrap();
        assert!(super::clear(d.path()), "senza cartelle non c'è niente da togliere");
        let c = d.path().join("EBWebView").join("Crashpad");
        for f in ["reports", "attachments/uno"] { std::fs::create_dir_all(c.join(f)).unwrap() }
        for f in ["reports/a.dmp", "attachments/uno/b", "settings.dat"] { std::fs::write(c.join(f), "x").unwrap() }
        std::fs::write(d.path().join("wellcraft.sqlite"), "x").unwrap();
        assert!(super::clear(d.path()));
        assert_eq!(std::fs::read_dir(c.join("reports")).unwrap().count() + std::fs::read_dir(c.join("attachments")).unwrap().count(), 0);
        assert!(c.join("settings.dat").exists() && d.path().join("wellcraft.sqlite").exists());
    }
}
