//! PDF ostili o rovinati: il processo che li legge può cadere, l'app no. Tutti i file sono inventati.
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};
use wellcraft_ponte::pdf;

const WAIT: Duration = Duration::from_secs(20);
fn exe() -> &'static Path { Path::new(env!("CARGO_BIN_EXE_banco")) }
fn file(n: &str) -> Vec<u8> { std::fs::read(PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("tests/pdf").join(n)).unwrap() }
fn text(b: Vec<u8>) -> String { pdf::text(exe(), b, WAIT) }

fn made(content: &str, extra: &str) -> Vec<u8> {
    let parts = [
        "<< /Type /Catalog /Pages 2 0 R >>".to_string(), "<< /Type /Pages /Kids [3 0 R] /Count 1 >>".into(),
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>".into(),
        format!("<< /Length {} >>\nstream\n{content}\nendstream", content.len()),
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>".into(), extra.into(),
    ];
    let (mut out, mut at) = (String::from("%PDF-1.4\n"), vec![]);
    for (i, p) in parts.iter().enumerate() { at.push(out.len()); out += &format!("{} 0 obj\n{p}\nendobj\n", i + 1); }
    let x = out.len();
    out += "xref\n0 7\n0000000000 65535 f \n";
    for a in at { out += &format!("{a:010} 00000 n \n"); }
    out += &format!("trailer << /Size 7 /Root 1 0 R >>\nstartxref\n{x}\n%%EOF\n");
    out.into_bytes()
}

#[test]
fn the_beginning_of_the_text_is_read() {
    let line = "BT /F1 12 Tf 72 700 Td (Referto. Data prelievo: 09/06/2026) Tj ET";
    assert!(text(made(line, "null")).contains("Data prelievo: 09/06/2026"));
    // Le tre cifrature in uso, senza password per aprire.
    for n in ["solo-modifiche.pdf", "solo-modifiche-rc4.pdf", "solo-modifiche-256.pdf"] { assert!(text(file(n)).contains("09/06/2026"), "{n}"); }
}
#[test]
fn locked_broken_and_hostile_files_give_nothing() {
    for n in ["password.pdf", "password-2.pdf"] {
        assert_eq!(text(file(n)), "", "{n}");
        assert!(pdf::view(exe(), file(n), WAIT).is_none(), "{n}");
    }
    let whole = made("BT ET", "null");
    let deep = "[".repeat(400_000);
    for b in [vec![], b"%PDF-1.4 rotto".to_vec(), whole[..whole.len() / 2].to_vec(), made("BT ET", &deep), made(&deep, "null"), vec![0; 41_000_000]] {
        assert_eq!(text(b.clone()).trim(), "");
        if let Some(v) = pdf::view(exe(), b, WAIT) { assert!(v.starts_with(b"%PDF")) }
    }
}
#[test]
fn who_takes_too_long_is_closed() {
    let t = Instant::now();
    assert_eq!(pdf::text(exe(), made("BT ET", "null"), Duration::ZERO), "");
    assert!(t.elapsed() < Duration::from_secs(5));
}
#[test]
fn the_page_gets_a_copy_without_scripts() {
    let b = pdf::view(exe(), file("script.pdf"), WAIT).expect("si mostra");
    let was = format!("{:?}", pdf_extract::Document::load_mem(&file("script.pdf")).unwrap().objects);
    assert!(was.contains("OpenAction") && was.contains("SubmitForm"), "il file di prova deve averli");
    let d = pdf_extract::Document::load_mem(&b).unwrap();
    let all = format!("{:?}", d.objects);
    for no in ["JavaScript", "OpenAction", "SubmitForm", "alert", "/AA"] { assert!(!all.contains(no), "{no}"); }
    assert_eq!(d.get_pages().len(), 1);
    assert!(text(b).contains("09/06/2026"));
    let open = pdf::view(exe(), file("solo-modifiche.pdf"), WAIT).expect("si mostra");
    assert!(text(open).contains("09/06/2026"));
}
