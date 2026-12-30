//! Prova del binario vero in modalità remota: avvii rifiutati e comportamento senza OAuth. Il flusso OAuth
//! completo è provato nei test del binario (`oauth::tests`) e con curl in `scripts/prova-mcp-remoto.sh`.
//! Archivio temporaneo, dati inventati.

use std::io::{Read, Write};
use std::net::TcpStream;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};
use wellcraft_core::{dispatch, store};

fn db(dir: &tempfile::TempDir) -> String {
    let path = dir.path().join("wc.sqlite").to_string_lossy().to_string();
    store::open(&path).unwrap();
    path
}

fn run(args: &[&str], env: &[(&str, &str)]) -> (bool, String) {
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_wellcraft-mcp"));
    cmd.args(args).env_remove("WELLCRAFT_MCP_PASSPHRASE").env_remove("WELLCRAFT_MCP_PUBLIC_URL").stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::piped());
    for (k, v) in env {
        cmd.env(k, v);
    }
    // Un server che parte quando doveva rifiutare non termina mai: si aspetta un po' e lo si fa contare come «partito».
    let mut child = cmd.spawn().unwrap();
    let start = Instant::now();
    while child.try_wait().unwrap().is_none() {
        if start.elapsed() > Duration::from_secs(8) {
            child.kill().unwrap();
            child.wait().unwrap();
            return (true, "il programma è rimasto in esecuzione (server avviato)".into());
        }
        std::thread::sleep(Duration::from_millis(50));
    }
    let mut err = String::new();
    child.stderr.take().unwrap().read_to_string(&mut err).unwrap();
    (child.wait().unwrap().success(), err)
}

#[test]
fn refused_starts() {
    let dir = tempfile::tempdir().unwrap();
    let db = db(&dir);
    let pass = [("WELLCRAFT_MCP_PASSPHRASE", "una-frase-lunga-abbastanza")];
    for (args, env, why) in [
        (vec!["--db", &db, "--http", "0.0.0.0:0"], &pass[..], "0.0.0.0"),
        (vec!["--db", &db, "--http", "[::]:0"], &pass[..], "::"),
        (vec!["--db", &db, "--http", "100.64.0.1:0"], &[][..], "non loopback senza OAuth"),
        (vec!["--db", &db, "--http", "100.64.0.1:0"], &pass[..], "non loopback senza --public-url"),
        (vec!["--db", &db, "--http", "127.0.0.1:0", "--public-url", "https://x.ts.net"], &[][..], "--public-url senza OAuth"),
        (vec!["--db", &db, "--http", "127.0.0.1:0"], &[("WELLCRAFT_MCP_PASSPHRASE", "corta")][..], "frase troppo corta"),
        (vec!["--db", &db, "--http", "127.0.0.1:0", "--public-url", "http://esempio.it"], &pass[..], "--public-url http non loopback"),
        (vec!["--db", &db, "--http", "porta-sbagliata"], &[][..], "indirizzo malformato"),
        // Senza frase d'accesso e senza l'opzione esplicita il server non parte (nessun accesso aperto per dimenticanza).
        (vec!["--db", &db, "--http", "127.0.0.1:0"], &[][..], "senza frase e senza --no-auth-local"),
        (vec!["--db", &db, "--http", "127.0.0.1:0", "--no-auth-local"], &pass[..], "--no-auth-local insieme alla frase"),
        (vec!["--db", &db, "--http", "100.64.0.1:0", "--no-auth-local"], &[][..], "--no-auth-local fuori dal loopback"),
    ] {
        let (ok, err) = run(&args, env);
        assert!(!ok, "doveva rifiutare: {why}");
        assert!(!err.contains("una-frase-lunga-abbastanza"), "la frase non deve comparire nei messaggi: {why}");
    }
}

fn http(port: u16, request: &str) -> String {
    let mut s = TcpStream::connect(("127.0.0.1", port)).unwrap();
    s.set_read_timeout(Some(Duration::from_secs(10))).unwrap();
    s.write_all(request.as_bytes()).unwrap();
    let mut out = String::new();
    let _ = s.read_to_string(&mut out);
    out
}

#[test]
fn loopback_without_oauth_serves_local_host_only_and_with_oauth_asks_for_a_token() {
    let dir = tempfile::tempdir().unwrap();
    let db = db(&dir);
    let free = std::net::TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port();
    let addr = format!("127.0.0.1:{free}");
    let ping = r#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#;
    let post = |host: &str| format!("POST /mcp HTTP/1.1\r\nHost: {host}\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n{ping}", ping.len());
    for oauth in [false, true] {
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_wellcraft-mcp"));
        cmd.args(["--db", &db, "--http", &addr]).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).env_remove("WELLCRAFT_MCP_PUBLIC_URL");
        if oauth {
            cmd.env("WELLCRAFT_MCP_PASSPHRASE", "una-frase-lunga-abbastanza");
        } else {
            cmd.arg("--no-auth-local").env_remove("WELLCRAFT_MCP_PASSPHRASE");
        }
        let mut child = cmd.spawn().unwrap();
        let start = Instant::now();
        while TcpStream::connect(("127.0.0.1", free)).is_err() {
            assert!(start.elapsed() < Duration::from_secs(10), "il server non è partito");
            std::thread::sleep(Duration::from_millis(50));
        }
        let local = http(free, &post(&addr));
        if oauth {
            assert!(local.starts_with("HTTP/1.1 401"), "{local}");
            assert!(local.to_lowercase().contains("www-authenticate: bearer resource_metadata="));
        } else {
            assert!(local.starts_with("HTTP/1.1 200"), "{local}");
        }
        if !oauth {
            // Dietro un proxy (Funnel) arriva con `Host: localhost` più queste intestazioni: senza OAuth non si serve.
            let proxied = format!("POST /mcp HTTP/1.1\r\nHost: {addr}\r\nX-Forwarded-For: 203.0.113.9\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n{ping}", ping.len());
            assert!(http(free, &proxied).starts_with("HTTP/1.1 403"));
        }
        // Un nome di host pubblico (per esempio quello di Funnel) non entra se non è dichiarato.
        assert!(http(free, &post("homeserver-mini.esempio.ts.net")).starts_with("HTTP/1.1 403"));
        child.kill().unwrap();
        child.wait().unwrap();
    }
}

#[test]
fn tokens_command_works_without_the_data_archive() {
    let dir = tempfile::tempdir().unwrap();
    let store_path = dir.path().join("oauth.sqlite").to_string_lossy().to_string();
    let (ok, _) = run(&["tokens", "list", "--oauth-store", &store_path], &[]);
    assert!(ok);
    let (ok, _) = run(&["tokens", "revoke", "g_inesistente", "--oauth-store", &store_path], &[]);
    assert!(!ok);
    let (ok, _) = run(&["tokens"], &[("HOME", &dir.path().to_string_lossy())]);
    assert!(!ok);
}

#[test]
fn nothing_acts_on_the_default_files_by_omission() {
    // HOME finto: se per dimenticanza il programma usasse i percorsi predefiniti, qui li troverebbe vuoti o inesistenti.
    let home = tempfile::tempdir().unwrap();
    let h = home.path().to_string_lossy().to_string();
    let env = [("HOME", h.as_str())];
    let pass = [("HOME", h.as_str()), ("WELLCRAFT_MCP_PASSPHRASE", "una-frase-lunga-abbastanza")];
    // --http senza --db esplicito.
    let (ok, err) = run(&["--http", "127.0.0.1:0"], &pass);
    assert!(!ok && err.contains("--db"), "{err}");
    // tokens senza --db né --oauth-store, anche per revoke-all.
    for sub in [vec!["tokens", "revoke-all"], vec!["tokens", "list"], vec!["tokens", "revoke", "g_x"]] {
        let (ok, err) = run(&sub, &env);
        assert!(!ok && err.contains("--oauth-store"), "{sub:?}: {err}");
    }
    // Con il percorso esplicito agisce e dice quale file ha usato.
    let dir = tempfile::tempdir().unwrap();
    let file = dir.path().join("oauth.sqlite").to_string_lossy().to_string();
    let out = Command::new(env!("CARGO_BIN_EXE_wellcraft-mcp")).args(["tokens", "revoke-all", "--oauth-store", &file]).env("HOME", &h).output().unwrap();
    assert!(out.status.success());
    let text = String::from_utf8_lossy(&out.stdout).to_string() + &String::from_utf8_lossy(&out.stderr);
    assert!(text.contains(&file), "{text}");
}

/// Lo strumento di avvio dal telefono: passa per HTTP, è il primo dell'elenco e dice se il server non può scrivere.
#[test]
fn the_setup_tool_works_over_http_and_says_when_writes_are_off() {
    let dir = tempfile::tempdir().unwrap();
    let db = db(&dir);
    dispatch(&store::open(&db).unwrap(), "settings.set", &serde_json::json!({ "key": "mcp.enabled", "value": true })).unwrap();
    for writes in [false, true] {
        let free = std::net::TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port();
        let addr = format!("127.0.0.1:{free}");
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_wellcraft-mcp"));
        cmd.args(["--db", &db, "--http", &addr, "--no-auth-local"]).stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null());
        cmd.env_remove("WELLCRAFT_MCP_PUBLIC_URL").env_remove("WELLCRAFT_MCP_PASSPHRASE");
        if writes {
            cmd.arg("--allow-writes");
        }
        let mut child = cmd.spawn().unwrap();
        let start = Instant::now();
        while TcpStream::connect(("127.0.0.1", free)).is_err() {
            assert!(start.elapsed() < Duration::from_secs(10), "il server non è partito");
            std::thread::sleep(Duration::from_millis(50));
        }
        let ask = |body: &str| {
            let r = http(free, &format!("POST /mcp HTTP/1.1\r\nHost: {addr}\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n{body}", body.len()));
            serde_json::from_str::<serde_json::Value>(r.split_once("\r\n\r\n").unwrap().1).unwrap()["result"].clone()
        };
        let list = ask(r#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#);
        let start = ask(r#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"imposta_tutto","arguments":{}}}"#);
        child.kill().unwrap();
        child.wait().unwrap();
        assert_eq!(list["tools"][0]["name"], "imposta_tutto");
        assert_eq!(start["isError"], false, "{start}");
        assert!(start["content"][0]["text"].as_str().unwrap().contains("guida"));
        assert_eq!(start["content"].to_string().contains("scritture sono spente"), !writes, "{start}");
    }
}
