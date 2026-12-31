//! Banco di prova: serve `windows/ui` su 127.0.0.1 e collega la pagina al nucleo vero, con soli dati inventati.
//! Serve a guardare l'interfaccia in un browser senza Windows. Non entra nell'app distribuita.
//! Uso: `banco [porta]` dalla radice del repository.

use serde_json::{json, Value};
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::{Component, Path, PathBuf};

fn main() {
    if wellcraft_ponte::pdf::child() {
        return;
    }
    let port: u16 = std::env::args().nth(1).and_then(|p| p.parse().ok()).unwrap_or(4178);
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let ui = root.join("windows/ui");
    let opened = wellcraft_ponte::start(true, Some(&root.join("apple/App/foods.sqlite"))).unwrap_or_else(|f| panic!("{}", f.message));
    println!("Banco su http://127.0.0.1:{port} · archivio di prova {}", opened.path.display());
    let listener = TcpListener::bind(("127.0.0.1", port)).expect("porta occupata");
    for s in listener.incoming().flatten() {
        let ui = ui.clone();
        std::thread::spawn(move || drop(serve(s, &ui, port)));
    }
}

fn serve(mut s: TcpStream, ui: &Path, port: u16) -> std::io::Result<()> {
    let mut r = BufReader::new(s.try_clone()?);
    let mut first = String::new();
    r.read_line(&mut first)?;
    let (mut len, mut host) = (0usize, String::new());
    loop {
        let mut h = String::new();
        if r.read_line(&mut h)? == 0 || h.trim().is_empty() {
            break;
        }
        let (k, v) = h.split_once(':').unwrap_or(("", ""));
        match k.to_ascii_lowercase().as_str() {
            "content-length" => len = v.trim().parse().unwrap_or(0),
            "host" => host = v.trim().to_string(),
            _ => {}
        }
    }
    if host != format!("127.0.0.1:{port}") || len > 32 << 20 {
        return reply(&mut s, "403 Forbidden", "text/plain", b"no");
    }
    let mut words = first.split_whitespace();
    let (method, path) = (words.next().unwrap_or(""), words.next().unwrap_or("/"));
    if method == "POST" && path == "/chiama" {
        let mut body = vec![0; len];
        r.read_exact(&mut body)?;
        let q: Value = serde_json::from_slice(&body).unwrap_or(Value::Null);
        let out = wellcraft_ponte::call(q["cmd"].as_str().unwrap_or(""), q["args"].clone());
        return reply(&mut s, "200 OK", "application/json", out.to_string().as_bytes());
    }
    let clean = path.split('?').next().unwrap_or("/").trim_start_matches('/');
    let rel = PathBuf::from(if clean.is_empty() { "index.html" } else { clean });
    if rel.components().any(|c| !matches!(c, Component::Normal(_))) {
        return reply(&mut s, "404 Not Found", "text/plain", b"no");
    }
    let kind = match rel.extension().and_then(|e| e.to_str()) {
        Some("html") => "text/html; charset=utf-8",
        Some("js") => "text/javascript; charset=utf-8",
        Some("css") => "text/css; charset=utf-8",
        Some("svg") => "image/svg+xml",
        Some("woff2") => "font/woff2",
        _ => "application/octet-stream",
    };
    match std::fs::read(ui.join(rel)) {
        Ok(b) => reply(&mut s, "200 OK", kind, &b),
        Err(_) => reply(&mut s, "404 Not Found", "application/json", json!({ "ok": false }).to_string().as_bytes()),
    }
}

/// Le stesse regole dell'app: ciò che lì è vietato si vede anche qui.
fn csp() -> String {
    let c: Value = serde_json::from_str(include_str!("../../../app/tauri.conf.json")).unwrap();
    c["app"]["security"]["csp"].as_str().unwrap().to_string()
}

fn reply(s: &mut TcpStream, status: &str, kind: &str, body: &[u8]) -> std::io::Result<()> {
    write!(s, "HTTP/1.1 {status}\r\nContent-Type: {kind}\r\nContent-Length: {}\r\nContent-Security-Policy: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n", body.len(), csp())?;
    s.write_all(body)
}
