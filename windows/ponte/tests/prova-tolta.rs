//! «Togli i dati di prova» sull'archivio vero di Windows, qui in una cartella temporanea: la copia dei dati di prima e i file restano.
//! Fuori da Windows l'archivio vero non si apre (vedi `lib.rs`): questa prova gira solo su Windows. Dati inventati.
#![cfg(windows)]
use serde_json::{json, Value};
use wellcraft_ponte::{call, files, start};

fn ok(cmd: &str, a: Value) -> Value {
    let r = call(cmd, a);
    assert_eq!(r["ok"], true, "{cmd}: {r}");
    r["data"].clone()
}

#[test]
fn removing_the_sample_data_keeps_the_copy_and_the_files() {
    let d = tempfile::tempdir().unwrap();
    std::env::set_var("LOCALAPPDATA", d.path());
    let o = start(false, None).unwrap();
    let root = o.path.parent().unwrap().to_path_buf();
    assert!(!o.demo && root.starts_with(d.path()));
    let water = || ok("nutrition.water.day", json!({ "date": "2026-12-04" }))["ml"].as_f64();
    ok("nutrition.water.add", json!({ "date": "2026-12-04", "ml": 777 }));
    std::fs::create_dir_all(root.join("Documenti")).unwrap();
    std::fs::write(root.join("Documenti/sciolto.txt"), "inventato").unwrap();

    ok("archivio.prova", json!({}));
    let copies = || std::fs::read_dir(root.join("Copie")).unwrap().map(|e| e.unwrap().path()).collect::<Vec<_>>();
    assert_eq!(copies().len(), 1);
    ok("archivio.togli_prova", json!({}));
    assert_eq!(water(), Some(0.0));
    let left = copies();
    assert_eq!(left.len(), 1, "la copia dei dati di prima resta");
    assert!(root.join("Documenti/sciolto.txt").exists());

    // Un file senza una voce si trattiene e si mostra, con il momento in millisecondi: così lo legge `impostazioni-dati.js`.
    let held = files::keep(&root, &[]).unwrap()["held"].clone();
    assert_eq!(held["files"][0]["path"], "Documenti/sciolto.txt", "{held}");
    assert!(held["files"][0]["created"].as_u64().unwrap() > 1_700_000_000_000);

    // E con quella copia si torna indietro.
    files::choose(&left);
    let path = left[0].to_string_lossy();
    let seen = ok("archivio.leggi", json!({ "percorso": path }));
    ok("archivio.importa", json!({ "percorso": path, "impronta": seen["impronta"] }));
    assert_eq!(water(), Some(777.0));

    // Una conferma rimasta aperta da prima: i dati adesso sono quelli veri, e non si cancellano.
    assert_eq!(call("archivio.togli_prova", json!({}))["error"]["code"], "no_demo");
    assert_eq!(water(), Some(777.0));
}
