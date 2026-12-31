//! I PDF della persona sono file di cui non ci si fida. Li legge un secondo processo, lo stesso programma avviato con una di queste voci: se il file
//! lo blocca, gli esaurisce la memoria o lo fa cadere, cade lui e non WellCraft. Il documento arriva dallo standard input: niente percorsi, niente rete.
use crate::assistente::processo::tree;
use pdf_extract::{Dictionary, Document, Object};
use std::io::{Read, Write};
use std::path::Path;
use std::process::{Command, Stdio};
use std::time::Duration;

const TEXT: &str = "--testo-pdf";
const VIEW: &str = "--mostra-pdf";
const MEMORY: usize = 768 << 20;
const PAGES: u32 = 40;
const CHARS: usize = 20_000;

/// Il testo dell'inizio, per proporre data e tipo (`PDFDocument.string`, mac/App/DocQueue.swift:163). Vuoto se non si legge: niente si indovina.
pub fn text(exe: &Path, bytes: Vec<u8>, wait: Duration) -> String {
    ask(exe, TEXT, bytes, CHARS as u64 * 4, wait).map(|b| String::from_utf8_lossy(&b).into_owned()).unwrap_or_default()
}
/// Una copia da mostrare nella pagina, senza script né azioni automatiche. `None`: non si può, resta «Apri il file originale».
pub fn view(exe: &Path, bytes: Vec<u8>, wait: Duration) -> Option<Vec<u8>> {
    ask(exe, VIEW, bytes, crate::files::LIMIT * 3, wait).filter(|b| b.starts_with(b"%PDF"))
}

fn ask(exe: &Path, what: &str, bytes: Vec<u8>, most: u64, wait: Duration) -> Option<Vec<u8>> {
    if bytes.len() as u64 > crate::files::LIMIT { return None }
    let mut c = Command::new(exe);
    c.arg(what).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null());
    tree::prepare(&mut c);
    let (mut child, group) = tree::spawn_within(&mut c, MEMORY).ok()?;
    let (mut to, from) = (child.stdin.take()?, child.stdout.take()?);
    std::thread::spawn(move || drop(to.write_all(&bytes)));
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let mut out = vec![];
        let ok = from.take(most + 1).read_to_end(&mut out).is_ok() && out.len() as u64 <= most;
        let _ = tx.send(ok.then_some(out));
    });
    let out = rx.recv_timeout(wait).ok().flatten();
    // Chi ha finito esce da sé; chi si è fermato, o scrive troppo, si chiude.
    if out.is_none() { group.kill() }
    let done = child.wait().is_ok_and(|s| s.success());
    out.filter(|_| done)
}

/// Da chiamare per prima cosa in `main`: vero se questo processo serviva solo a leggere un PDF, e ha finito.
pub fn child() -> bool {
    let Some(what) = std::env::args().nth(1).filter(|a| a == TEXT || a == VIEW) else { return false };
    let mut b = vec![];
    let out = std::io::stdin().take(crate::files::LIMIT + 1).read_to_end(&mut b).ok()
        .and_then(|_| if what == TEXT { read(&b).map(String::into_bytes) } else { still(&b) });
    let ok = out.is_some_and(|o| std::io::stdout().write_all(&o).and_then(|_| std::io::stdout().flush()).is_ok());
    if !ok { std::process::exit(1) }
    true
}

/// Un PDF con la sola protezione dalle modifiche si apre senza password, come sul Mac. Con una password non si legge.
fn open(b: &[u8]) -> Option<Document> {
    let mut d = Document::load_mem(b).ok()?;
    if d.is_encrypted() { d.decrypt("").ok()? }
    // Il lettore apre da sé, ma vuoto, un documento chiuso: se la cifratura c'è ancora, non si è letto niente.
    (d.trailer.get(b"Encrypt").is_err() && !d.get_pages().is_empty()).then_some(d)
}
fn read(b: &[u8]) -> Option<String> {
    let d = open(b)?;
    let mut s = String::new();
    for n in d.get_pages().into_keys().take(PAGES as usize) {
        // Una pagina che non si legge non toglie le altre.
        let mut one = String::new();
        if pdf_extract::output_doc_page(&d, &mut pdf_extract::PlainTextOutput::new(&mut one), n).is_ok() { s += &one; s.push('\n') }
        if s.len() > CHARS * 4 { break }
    }
    Some(s.chars().take(CHARS).collect())
}
fn still(b: &[u8]) -> Option<Vec<u8>> {
    let mut d = open(b)?;
    d.objects.values_mut().for_each(calm);
    let mut out = vec![];
    d.save_to(&mut out).ok()?;
    Some(out)
}
/// Via ciò che parte da solo o esegue qualcosa: script, azioni all'apertura, programmi da avviare, invii di moduli, file allegati, moduli XFA.
fn calm(o: &mut Object) {
    match o {
        Object::Array(a) => a.iter_mut().for_each(calm),
        Object::Dictionary(d) => quiet(d),
        Object::Stream(s) => quiet(&mut s.dict),
        _ => {}
    }
}
fn quiet(d: &mut Dictionary) {
    for k in [&b"JS"[..], b"JavaScript", b"OpenAction", b"AA", b"XFA", b"EmbeddedFiles", b"EF"] { d.remove(k); }
    let acts = |v: &Object| matches!(v, Object::Name(n) if [&b"JavaScript"[..], b"Launch", b"SubmitForm", b"ImportData", b"GoToR", b"GoToE", b"URI", b"Rendition", b"RichMediaExecute"].contains(&n.as_slice()));
    if d.get(b"S").is_ok_and(acts) { d.set("S", Object::Name(b"Nessuna".to_vec())); }
    d.iter_mut().for_each(|(_, v)| calm(v));
}
