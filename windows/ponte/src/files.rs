//! I file accanto all'archivio: documenti e foto. Le stesse cartelle del Mac (`core/src/files.rs`), solo nomi semplici.
//! La pagina non può nominare un percorso qualunque: legge solo ciò che la persona ha scelto o trascinato nella finestra.

use serde_json::{json, Value};
use std::collections::HashSet;
use std::io::{Error, ErrorKind};
use std::path::{Path, PathBuf};
use std::sync::Mutex;

const FOLDERS: [&str; 3] = ["Documenti", "Salute/Documenti", "Foto"];
const KINDS: [&str; 12] = ["pdf", "jpg", "jpeg", "png", "webp", "gif", "bmp", "heic", "heif", "tif", "tiff", "txt"];
const TEXTS: [&str; 3] = ["csv", "md", "json"];
pub const LIMIT: u64 = 40_000_000;

/// Percorsi scelti dalla persona da quando l'app è aperta.
static CHOSEN: Mutex<Option<HashSet<PathBuf>>> = Mutex::new(None);

pub fn choose(paths: &[PathBuf]) -> Value {
    let mut c = CHOSEN.lock().unwrap_or_else(|e| e.into_inner());
    let set = c.get_or_insert_with(HashSet::new);
    let mut out = vec![];
    for p in paths {
        let Ok(m) = std::fs::metadata(p) else { continue };
        if !m.is_file() {
            continue;
        }
        set.insert(p.clone());
        out.push(json!({ "percorso": p.to_string_lossy(), "nome": p.file_name().unwrap_or_default().to_string_lossy(), "byte": m.len() }));
    }
    json!(out)
}

/// Dove la persona ha scelto di salvare: solo lì si scrive.
pub fn allow(path: &Path) {
    let mut c = PLACES.lock().unwrap_or_else(|e| e.into_inner());
    if c.len() > 50 { c.clear() }
    c.push(path.to_path_buf());
}
pub(crate) fn allowed(path: &str) -> Option<PathBuf> {
    PLACES.lock().unwrap_or_else(|e| e.into_inner()).iter().find(|p| **p == *Path::new(path)).cloned()
}
static PLACES: Mutex<Vec<PathBuf>> = Mutex::new(Vec::new());

pub(crate) fn chosen(path: &str) -> std::io::Result<PathBuf> {
    let p = PathBuf::from(path);
    let c = CHOSEN.lock().unwrap_or_else(|e| e.into_inner());
    if c.as_ref().is_some_and(|s| s.contains(&p)) {
        Ok(p)
    } else {
        Err(Error::new(ErrorKind::PermissionDenied, "Questo file non è stato scelto da te."))
    }
}

/// Quanto può pesare uno ZIP intero, e un suo pezzo: i limiti del Mac (`ZipReader.whole` e `each`), con un po' d'aria per ciò che non si comprime.
pub const ZIP: u64 = 500_000_000;
pub const PIECE: u64 = LIMIT + 1_000_000;
/// Un pezzo di un file scelto. Uno ZIP si legge così: intero non starebbe nella memoria della pagina. Oltre la fine è un errore.
pub fn read_piece(path: &str, from: u64, len: u64) -> std::io::Result<Vec<u8>> {
    use std::io::{Read, Seek, SeekFrom};
    let mut f = std::fs::File::open(chosen(path)?)?;
    let size = f.metadata()?.len();
    if size > ZIP || len > PIECE {
        return Err(Error::new(ErrorKind::InvalidData, "Il file è troppo grande."));
    }
    if from.checked_add(len).is_none_or(|end| end > size) {
        return Err(Error::new(ErrorKind::UnexpectedEof, "Il file finisce prima."));
    }
    f.seek(SeekFrom::Start(from))?;
    let mut b = vec![0; len as usize];
    f.read_exact(&mut b)?;
    Ok(b)
}

/// Il contenuto di un file scelto.
pub fn read_chosen(path: &str) -> std::io::Result<Vec<u8>> {
    let p = chosen(path)?;
    if std::fs::metadata(&p)?.len() > LIMIT {
        return Err(Error::new(ErrorKind::InvalidData, "Il file è troppo grande: il limite è 40 MB."));
    }
    std::fs::read(p)
}

/// Testo di un file: UTF-8 (con o senza segno iniziale), UTF-16 di Windows, altrimenti Windows-1252 come sul Mac.
pub fn text(bytes: &[u8]) -> String {
    let wide = |b: &[u8], big: bool| {
        let u: Vec<u16> = b.chunks_exact(2).map(|c| if big { u16::from_be_bytes([c[0], c[1]]) } else { u16::from_le_bytes([c[0], c[1]]) }).collect();
        String::from_utf16_lossy(&u)
    };
    match bytes {
        [0xEF, 0xBB, 0xBF, r @ ..] => String::from_utf8_lossy(r).into_owned(),
        [0xFF, 0xFE, r @ ..] => wide(r, false),
        [0xFE, 0xFF, r @ ..] => wide(r, true),
        _ => std::str::from_utf8(bytes).map(str::to_string).unwrap_or_else(|_| bytes.iter().map(|b| cp1252(*b)).collect()),
    }
}

fn cp1252(b: u8) -> char {
    const HIGH: [char; 32] = [
        '€', '\u{81}', '‚', 'ƒ', '„', '…', '†', '‡', 'ˆ', '‰', 'Š', '‹', 'Œ', '\u{8d}', 'Ž', '\u{8f}', '\u{90}', '‘', '’', '“', '”', '•', '–', '—', '˜', '™', 'š', '›', 'œ',
        '\u{9d}', 'ž', 'Ÿ',
    ];
    if (0x80..0xA0).contains(&b) {
        HIGH[(b - 0x80) as usize]
    } else {
        b as char
    }
}

/// Il percorso vero di un file nostro. `folder` dev'essere una delle cartelle, `name` un nome semplice.
pub fn own(root: &Path, folder: &str, name: &str) -> Option<PathBuf> {
    let name = if folder == "Foto" { name.strip_prefix("Foto/").unwrap_or(name) } else { name };
    let plain = !name.is_empty() && !name.contains(['/', '\\', ':']) && name != "." && name != "..";
    (plain && FOLDERS.contains(&folder)).then(|| folder.split('/').fold(root.to_path_buf(), |p, d| p.join(d)).join(name))
}

pub(crate) fn sort(ext: &str) -> Option<&'static str> {
    match ext {
        "pdf" => Some("pdf"),
        "txt" => Some("text"),
        e if TEXTS.contains(&e) => Some("text"),
        e if KINDS.contains(&e) => Some("image"),
        _ => None,
    }
}

/// Copia un file scelto accanto all'archivio, con un nome nuovo. Dalle foto toglie luogo, ora e apparecchio.
pub fn add(root: &Path, folder: &str, path: &str) -> std::io::Result<Value> {
    let from = chosen(path)?;
    let ext = from.extension().unwrap_or_default().to_string_lossy().to_lowercase();
    let bad = |m: &str| Error::new(ErrorKind::InvalidData, m.to_string());
    sort(&ext).ok_or_else(|| bad("Non è un PDF, una foto o un testo."))?;
    put(root, folder, &ext, read_chosen(path)?)
}

/// Lo stesso per un contenuto già letto: i file dentro uno ZIP. Del nome conta solo il tipo.
pub fn add_bytes(root: &Path, folder: &str, name: &str, bytes: Vec<u8>) -> std::io::Result<Value> {
    if bytes.len() as u64 > LIMIT {
        return Err(Error::new(ErrorKind::InvalidData, "Il file è troppo grande: il limite è 40 MB."));
    }
    put(root, folder, &Path::new(name).extension().unwrap_or_default().to_string_lossy().to_lowercase(), bytes)
}

fn put(root: &Path, folder: &str, ext: &str, bytes: Vec<u8>) -> std::io::Result<Value> {
    let bad = |m: &str| Error::new(ErrorKind::InvalidData, m.to_string());
    let kind = sort(ext).ok_or_else(|| bad("Non è un PDF, una foto o un testo."))?;
    let bytes = if kind == "image" { clean(&bytes) } else { bytes };
    let name = format!("{}.{ext}", unique());
    let to = own(root, folder, &name).ok_or_else(|| bad("Cartella non valida."))?;
    std::fs::create_dir_all(to.parent().unwrap_or(root))?;
    std::fs::write(&to, bytes)?;
    Ok(json!({ "file": name, "tipo": kind }))
}

/// Un nome che non si ripete, nella forma di un UUID: così anche Mac e iPhone riconoscono un file nominato dall'app.
pub(crate) fn unique() -> String {
    use std::hash::{BuildHasher, Hasher};
    let mut h = std::collections::hash_map::RandomState::new().build_hasher();
    h.write_u128(std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0));
    let a = h.finish();
    let b = std::collections::hash_map::RandomState::new().build_hasher().finish();
    format!("{:08x}-{:04x}-{:04x}-{:04x}-{:012x}", a >> 32, a >> 16 & 0xffff, a & 0xffff, b >> 48, b & 0xffff_ffff_ffff)
}
/// Il nome l'ha dato l'app, quindi è di un file solo: un UUID, o le 32 cifre senza trattini che dava la 1.0.0 per Windows.
pub(crate) fn given(file: &str) -> bool {
    let stem = Path::new(file).file_stem().unwrap_or_default().to_string_lossy();
    let dash = |i: usize| stem.len() == 36 && [8, 13, 18, 23].contains(&i);
    [32, 36].contains(&stem.len()) && stem.bytes().enumerate().all(|(i, c)| if dash(i) { c == b'-' } else { c.is_ascii_hexdigit() })
}

/// Tolto, o non c'era già più. Con ogni altro errore, anche di accesso, può esserci ancora.
pub(crate) fn gone(done: std::io::Result<()>) -> bool {
    match done {
        Ok(()) => true,
        Err(e) => e.kind() == ErrorKind::NotFound,
    }
}

/// Toglie i file indicati dal nucleo («Documenti/…», «Salute/Documenti/…», «Foto/…»). Uno che non c'è più va bene lo stesso.
pub fn remove(root: &Path, files: &[String]) -> Vec<String> {
    files
        .iter()
        .filter(|f| {
            let Some((folder, name)) = f.rsplit_once('/') else { return false };
            own(root, folder, name).is_some_and(|p| gone(std::fs::remove_file(p)))
        })
        .cloned()
        .collect()
}

/// I file presenti nelle nostre cartelle, come li vuole `files.check`. Una cartella che non c'è è vuota; una che non si legge è un errore,
/// non una cartella vuota.
pub fn present(root: &Path) -> std::io::Result<Vec<String>> {
    let (mut out, mut closed) = look(root);
    match closed.pop() {
        Some((_, e)) => Err(e),
        None => { out.sort(); Ok(out) }
    }
}
/// I file che si vedono, e le cartelle che non si sono potute leggere (anche solo in parte).
pub fn look(root: &Path) -> (Vec<String>, Vec<(&'static str, Error)>) {
    let (mut out, mut closed) = (vec![], vec![]);
    for f in FOLDERS {
        let read = || -> std::io::Result<Vec<String>> {
            let mut some = vec![];
            for e in std::fs::read_dir(f.split('/').fold(root.to_path_buf(), |p, d| p.join(d)))? {
                let e = e?;
                if e.file_type()?.is_file() && !e.file_name().to_string_lossy().starts_with('.') {
                    some.push(format!("{f}/{}", e.file_name().to_string_lossy()));
                }
            }
            Ok(some)
        };
        match read() {
            Ok(some) => out.extend(some),
            Err(e) if e.kind() == ErrorKind::NotFound => {}
            Err(e) => closed.push((f, e)),
        }
    }
    out.sort();
    (out, closed)
}

/// Di questi file, quelli che nessuna copia dei dati nomina: con una copia si torna indietro, e senza i suoi file si tornerebbe a metà.
/// Una copia che non si legge vale come se li nominasse tutti.
fn uncopied(root: &Path, mut left: Vec<String>) -> Vec<String> {
    let dir = root.join("Copie");
    if left.is_empty() {
        return left;
    }
    // Solo se la cartella non c'è davvero non ci sono copie: con ogni altro errore non si sa, e i file si tengono.
    let all = match std::fs::read_dir(&dir) {
        Ok(all) => all,
        Err(e) if e.kind() == ErrorKind::NotFound => return left,
        Err(_) => return vec![],
    };
    for e in all {
        let Ok(e) = e else { return vec![] };
        if !e.path().extension().is_some_and(|x| x.eq_ignore_ascii_case("json")) { continue }
        let Ok(b) = std::fs::read(e.path()) else { return vec![] };
        let b = String::from_utf8_lossy(&b);
        left.retain(|p| !b.contains(p.rsplit('/').next().unwrap_or(p)));
    }
    left
}

/// Foto e documenti rimasti senza una voce (`FileKeeper.check`): decide il nucleo, qui si dice che cosa c'è e si toglie ciò che indica.
/// `asked`: i file senza voce che la persona ha visto e confermato di togliere. Con i dati di prova non si chiama.
/// Il file che un documento aveva prima che se ne mettesse un altro passa da qui: resta se lo usa un'altra voce, la coda, il cestino o una copia.
/// Ha il turno di chi sostituisce l'archivio, dall'elenco all'ultimo file tolto: un'importazione può riusare proprio un file che qui si sta togliendo.
/// Risponde `{held: {why, count, files: [{path, created, size}]} | null, stuck}`.
pub fn keep(root: &Path, asked: &[String]) -> Result<Value, wellcraft_core::CoreError> {
    let _one = crate::archivio::swapping();
    // Senza sapere che cosa c'è non si toglie niente.
    let here = present(root).map_err(|e| wellcraft_core::CoreError::new("files", format!("Le cartelle dei documenti non si leggono: {e}")))?;
    let r = wellcraft_core::call(if asked.is_empty() { "files.check" } else { "files.ask" }, &json!({ "present": here, "files": asked }))?;
    let names = |v: &Value| v.as_array().into_iter().flatten().filter_map(|p| p.as_str().map(String::from)).collect::<Vec<_>>();
    let mut go = names(&r["remove"]);
    go.extend(uncopied(root, names(&r["unless_copied"])));
    go.retain(|p| here.contains(p));
    let stuck = go.len() - remove(root, &go).len();
    let held = if r["held"].is_null() { Value::Null } else {
        let files: Vec<Value> = names(&r["held"]["files"]).into_iter().filter(|p| here.contains(p)).map(|p| {
            let m = p.rsplit_once('/').and_then(|(d, n)| std::fs::metadata(own(root, d, n)?).ok());
            let created = m.as_ref().and_then(|m| m.created().ok()?.duration_since(std::time::UNIX_EPOCH).ok()).map(|d| d.as_millis() as u64);
            json!({ "path": p, "created": created, "size": m.map(|m| m.len()) })
        }).collect();
        json!({ "why": r["held"]["why"], "count": r["held"]["count"], "files": files })
    };
    Ok(json!({ "held": held, "stuck": stuck }))
}

/// JPEG e PNG senza dati di scatto. Tiene il profilo colore e l'orientamento; gli altri formati restano com'erano.
pub fn clean(b: &[u8]) -> Vec<u8> {
    jpeg(b).or_else(|| png(b)).unwrap_or_else(|| b.to_vec())
}

fn jpeg(b: &[u8]) -> Option<Vec<u8>> {
    if !b.starts_with(&[0xFF, 0xD8]) {
        return None;
    }
    let (mut out, mut i) = (b[..2].to_vec(), 2);
    loop {
        if *b.get(i)? != 0xFF {
            return None;
        }
        let m = *b.get(i + 1)?;
        if m == 0xFF {
            i += 1;
            continue;
        }
        if m == 0xDA {
            out.extend_from_slice(&b[i..]);
            return Some(out);
        }
        let len = u16::from_be_bytes([*b.get(i + 2)?, *b.get(i + 3)?]) as usize;
        let part = b.get(i..i + 2 + len)?;
        match m {
            0xE1 => {
                if let Some(o) = orientation(part.get(4..)?) {
                    // Un Exif nuovo, con la sola rotazione: senza, la foto si vedrebbe girata.
                    out.extend_from_slice(&[0xFF, 0xE1, 0, 34]);
                    out.extend_from_slice(b"Exif\0\0MM\0*\0\0\0\x08\0\x01\x01\x12\0\x03\0\0\0\x01\0");
                    out.extend_from_slice(&[o, 0, 0, 0, 0, 0, 0]);
                }
            }
            0xE3..=0xEC | 0xED | 0xEF | 0xFE => {}
            _ => out.extend_from_slice(part),
        }
        i += 2 + len;
    }
}

fn orientation(exif: &[u8]) -> Option<u8> {
    let t = exif.strip_prefix(b"Exif\0\0")?;
    let big = t.starts_with(b"MM");
    let u16_at = |i: usize| t.get(i..i + 2).map(|b| if big { u16::from_be_bytes([b[0], b[1]]) } else { u16::from_le_bytes([b[0], b[1]]) });
    let u32_at = |i: usize| t.get(i..i + 4).map(|b| if big { u32::from_be_bytes([b[0], b[1], b[2], b[3]]) } else { u32::from_le_bytes([b[0], b[1], b[2], b[3]]) });
    let ifd = u32_at(4)? as usize;
    (0..u16_at(ifd)? as usize).map(|k| ifd + 2 + k * 12).find(|e| u16_at(*e) == Some(0x0112)).and_then(|e| u16_at(e + 8)).filter(|o| (2..=8).contains(o)).map(|o| o as u8)
}

fn png(b: &[u8]) -> Option<Vec<u8>> {
    const HEAD: &[u8] = b"\x89PNG\r\n\x1a\n";
    if !b.starts_with(HEAD) {
        return None;
    }
    let (mut out, mut i) = (HEAD.to_vec(), 8);
    while i < b.len() {
        let len = u32::from_be_bytes(b.get(i..i + 4)?.try_into().ok()?) as usize;
        let part = b.get(i..i.checked_add(len)?.checked_add(12)?)?;
        if !matches!(&part[4..8], b"tEXt" | b"zTXt" | b"iTXt" | b"eXIf" | b"tIME") {
            out.extend_from_slice(part);
        }
        i += len + 12;
    }
    Some(out)
}

#[cfg(test)]
pub mod tests {
    use super::*;

    #[test]
    fn only_a_missing_file_counts_as_gone() {
        assert!(gone(Ok(())) && gone(Err(ErrorKind::NotFound.into())));
        assert!(!gone(Err(ErrorKind::PermissionDenied.into())), "può esserci ancora");
    }

    #[test]
    fn a_file_named_by_a_copy_is_not_free() {
        let d = tempfile::tempdir().unwrap();
        let r = d.path();
        for f in ["Salute/Documenti", "Copie"] { std::fs::create_dir_all(r.join(f)).unwrap(); }
        let all: Vec<String> = ["a.pdf", "b.pdf"].iter().map(|n| format!("Salute/Documenti/{n}")).collect();
        for f in &all { std::fs::write(r.join(f), "x").unwrap(); }
        let copy = r.join("Copie").join("prima-dell-importazione-1.json");
        std::fs::write(&copy, r#"{"tables":{"documents":[{"file_path":"a.pdf"}]}}"#).unwrap();
        assert_eq!(uncopied(r, all.clone()), [all[1].clone()]);
        std::fs::write(&copy, "{}").unwrap();
        assert_eq!(uncopied(r, all.clone()), all);
        // Un'eliminazione definitiva non guarda le copie.
        std::fs::write(&copy, "a.pdf b.pdf").unwrap();
        assert_eq!(remove(r, &all), all);
        assert!(present(r).unwrap().is_empty());
    }

    /// Chiamato dall'unico test che apre l'archivio, dopo che i dati di prova sono stati cancellati: il file sostituito nel modulo aspetta le copie anche nei controlli
    /// che vengono dopo, non solo al salvataggio. «Togli il file» no.
    pub fn a_replaced_document_survives_every_check_while_a_copy_names_it() {
        let root = crate::root().unwrap();
        let dir = root.join("Salute").join("Documenti");
        std::fs::create_dir_all(&dir).unwrap();
        let [old, new] = ["sostituito-prova.pdf", "nuovo-prova.pdf"];
        for f in [old, new] { std::fs::write(dir.join(f), "inventato").unwrap(); }
        let save = |id: &Value, file: &str| {
            let mut a = json!({ "title": "Referto inventato", "kind": "Referto", "date": "2026-12-04", "file_path": file, "file_type": "pdf" });
            if !id.is_null() { a["id"] = id.clone(); }
            wellcraft_core::call("health.documents.save", &a).unwrap()["id"].clone()
        };
        let id = save(&Value::Null, old);
        let copy = crate::archivio::safety_copy("prima-dell-importazione").unwrap();
        save(&id, new);
        for _ in 0..2 {
            keep(&root, &[]).unwrap();
            assert!(dir.join(old).exists(), "una copia lo nomina");
        }
        std::fs::remove_file(copy).unwrap();
        keep(&root, &[]).unwrap();
        assert!(!dir.join(old).exists() && dir.join(new).exists(), "senza la copia va via, e solo lui");
        // Un'altra voce usa lo stesso file: sostituirlo nella prima non lo toglie alla seconda.
        let other = save(&Value::Null, new);
        std::fs::write(dir.join(old), "inventato").unwrap();
        save(&id, old);
        keep(&root, &[]).unwrap();
        assert!(dir.join(new).exists(), "lo usa un'altra voce");
        // Nemmeno «Togli il file», né eliminare una voce, lo tolgono a chi lo usa ancora: un'altra voce, poi un documento in coda.
        save(&id, new);
        save(&id, "");
        keep(&root, &[]).unwrap();
        assert!(dir.join(new).exists(), "tolto da una voce, lo usa l'altra");
        let waiting = wellcraft_core::call("labs.queue.add", &json!({ "area": "health", "batch": "prova-file", "original": "a.pdf", "title": "In coda", "file_path": new, "file_type": "pdf", "digest": "prova-file", "device": "Windows" })).unwrap()["id"].clone();
        wellcraft_core::call("health.documents.delete", &json!({ "id": other })).unwrap();
        keep(&root, &[]).unwrap();
        assert!(dir.join(new).exists(), "lo usa un documento in coda");
        save(&id, new);
        wellcraft_core::call("labs.queue.drop", &json!({ "id": waiting })).unwrap();
        keep(&root, &[]).unwrap();
        assert!(dir.join(new).exists(), "tolto dalla coda, lo usa una voce");
        // «Togli il file»: definitivo, anche se una copia lo nomina.
        let copy = crate::archivio::safety_copy("prima-dell-importazione").unwrap();
        save(&id, "");
        keep(&root, &[]).unwrap();
        assert!(!dir.join(new).exists(), "tolto dalla persona");
        std::fs::remove_file(copy).unwrap();
        wellcraft_core::call("health.documents.delete", &json!({ "id": id })).unwrap();
    }

    #[test]
    fn only_chosen_files_are_read_and_only_own_folders_are_touched() {
        let d = tempfile::tempdir().unwrap();
        let root = d.path().join("Càrtella con spazi");
        std::fs::create_dir_all(&root).unwrap();
        let src = d.path().join("Referto di prova è.TXT");
        std::fs::write(&src, "ciao è").unwrap();
        let p = src.to_string_lossy().to_string();
        assert!(read_chosen(&p).is_err());
        assert_eq!(choose(&[src.clone(), d.path().to_path_buf()]).as_array().unwrap().len(), 1);
        assert_eq!(text(&read_chosen(&p).unwrap()), "ciao è");
        // A pezzi: solo un file scelto, mai oltre la fine né oltre la misura di un pezzo.
        assert_eq!(read_piece(&p, 1, 3).unwrap(), b"iao");
        assert_eq!(read_piece(&p, 7, 0).unwrap(), b"");
        for (from, len) in [(5, 3), (8, 0), (u64::MAX, 1), (0, PIECE + 1)] { assert!(read_piece(&p, from, len).is_err(), "{from} {len}"); }
        assert!(read_piece(&d.path().join("altro.zip").to_string_lossy(), 0, 1).is_err());

        let r = add(&root, "Salute/Documenti", &p).unwrap();
        let f = format!("Salute/Documenti/{}", r["file"].as_str().unwrap());
        assert_eq!(r["tipo"], "text");
        assert_eq!(present(&root).unwrap(), [f.clone()]);
        assert!(add(&root, "Altro", &p).is_err());
        for bad in ["../x.txt", "a/b.txt", "a\\b.txt", "C:x", "..", ""] {
            assert!(own(&root, "Documenti", bad).is_none(), "{bad}");
        }
        assert!(remove(&root, &["../Referto di prova è.TXT".into(), "Altro/x".into()]).is_empty());
        assert!(src.exists());
        assert_eq!(remove(&root, &[f.clone()]), [f]);
        assert!(present(&root).unwrap().is_empty());
        // Un file al posto della cartella fa la parte di quella che non si legge: non vale come «vuota».
        std::fs::write(root.join("Foto"), "x").unwrap();
        assert!(present(&root).is_err());
        assert_eq!(look(&root).1[0].0, "Foto");
    }

    #[test]
    fn windows_texts_are_read() {
        assert_eq!(text(b"\xEF\xBB\xBFperch\xC3\xA9"), "perché");
        assert_eq!(text(b"\xFF\xFEa\0\xE8\0"), "aè");
        assert_eq!(text(b"perch\xE9 \x80"), "perché €");
    }

    #[test]
    fn photos_lose_place_and_time_but_not_their_rotation() {
        let mut exif = b"Exif\0\0MM\0*\0\0\0\x08\0\x02\x01\x12\0\x03\0\0\0\x01\0\x06\0\0\x01\x10\0\x02\0\0\0\x04LUOG\0\0\0\0".to_vec();
        let mut j = vec![0xFF, 0xD8, 0xFF, 0xE1];
        j.extend_from_slice(&((exif.len() + 2) as u16).to_be_bytes());
        j.append(&mut exif);
        j.extend_from_slice(&[0xFF, 0xFE, 0, 6, b'n', b'o', b't', b'a', 0xFF, 0xDB, 0, 3, 7, 0xFF, 0xDA, 1, 2, 3, 0xFF, 0xD9]);
        let c = clean(&j);
        assert!(!c.windows(4).any(|w| w == b"LUOG" || w == b"nota"));
        let len = u16::from_be_bytes([c[4], c[5]]) as usize;
        assert_eq!(orientation(&c[6..4 + len]), Some(6));
        assert_eq!(&c[4 + len..], &[0xFF, 0xDB, 0, 3, 7, 0xFF, 0xDA, 1, 2, 3, 0xFF, 0xD9]);
        assert_eq!(clean(b"altro"), b"altro");
    }
}
