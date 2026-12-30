use super::*;
use std::io::{Read, Write};

fn call(addr: SocketAddr, method: &str, path: &str, token: Option<&str>, body: &[u8]) -> (u16, Vec<u8>) {
    let mut s = TcpStream::connect(addr).unwrap();
    let mut req = format!("{method} {path} HTTP/1.1\r\nHost: x\r\nContent-Length: {}\r\n", body.len());
    if let Some(t) = token {
        req.push_str(&format!("Authorization: Bearer {t}\r\n"));
    }
    req.push_str("\r\n");
    s.write_all(req.as_bytes()).unwrap();
    s.write_all(body).unwrap();
    let mut out = Vec::new();
    s.read_to_end(&mut out).unwrap();
    let p = out.windows(4).position(|w| w == b"\r\n\r\n").unwrap();
    let status = String::from_utf8_lossy(&out[..p]).split(' ').nth(1).unwrap().parse().unwrap();
    (status, out[p + 4..].to_vec())
}

fn server(tweak: impl FnOnce(&mut Config)) -> (Handle, tempfile::TempDir, String, String) {
    let dir = tempfile::tempdir().unwrap();
    let mut cfg = Config::new(dir.path(), "127.0.0.1:0".parse().unwrap());
    tweak(&mut cfg);
    let h = start(&cfg).unwrap();
    let mac = h.store.add_device("mac", true).unwrap();
    let phone = h.store.add_device("iphone", false).unwrap();
    (h, dir, mac, phone)
}

#[test]
fn refuses_wide_listen_addresses_unless_asked() {
    let dir = tempfile::tempdir().unwrap();
    let cfg = Config::new(dir.path(), "0.0.0.0:0".parse().unwrap());
    assert!(start(&cfg).is_err());
    assert!(start(&Config { listen: "[::]:0".parse().unwrap(), ..cfg.clone() }).is_err());
    assert!(start(&Config { allow_any_address: true, ..cfg }).is_ok());
}

#[test]
fn tokens_are_stored_as_fingerprints_and_required() {
    let (h, dir, mac, _) = server(|_| {});
    assert_eq!(call(h.addr, "GET", "/v1/health", None, b"").0, 200);
    assert_eq!(call(h.addr, "GET", "/v1/me", None, b"").0, 401);
    assert_eq!(call(h.addr, "GET", "/v1/me", Some("sbagliato"), b"").0, 401);
    assert_eq!(call(h.addr, "GET", "/v1/me", Some(&mac), b"").0, 200);
    let state = fs::read_to_string(dir.path().join("state.json")).unwrap();
    assert!(!state.contains(&mac), "il token non deve stare su disco");
    assert!(state.contains(&sha_hex(&mac)));
}

#[test]
fn blocks_are_opaque_append_only_and_delivered_once_acknowledged_by_everyone() {
    let (h, dir, mac, phone) = server(|_| {});
    let blob = b"\x00\x01 contenuto cifrato qualsiasi \xff".to_vec();
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/0", Some(&mac), &blob).0, 201);
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/0", Some(&mac), b"altro").0, 409, "mai sovrascrivere");
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/iphone/0", Some(&mac), b"x").0, 403, "solo il proprio posto");
    // il telefono vede il blocco del Mac, il Mac no (è suo)
    let (_, l) = call(h.addr, "GET", "/v1/blobs?after=0", Some(&phone), b"");
    let v: Value = serde_json::from_slice(&l).unwrap();
    assert_eq!(v["blocks"].as_array().unwrap().len(), 1);
    assert_eq!(v["blocks"][0]["slot"], "mac");
    let (_, l) = call(h.addr, "GET", "/v1/blobs?after=0", Some(&mac), b"");
    assert!(serde_json::from_slice::<Value>(&l).unwrap()["blocks"].as_array().unwrap().is_empty());
    let (st, got) = call(h.addr, "GET", "/v1/blobs/mac/0", Some(&phone), b"");
    assert_eq!((st, got), (200, blob.clone()));
    // su disco il blocco è identico a quello inviato e il nome del file non dice altro che posto e numero
    let files: Vec<_> = fs::read_dir(dir.path().join("blobs")).unwrap().map(|e| e.unwrap().file_name().to_string_lossy().into_owned()).collect();
    assert_eq!(files, ["000000000001_mac_0.blk"]);
    // dopo la conferma del telefono il blocco sparisce
    assert_eq!(call(h.addr, "POST", "/v1/ack", Some(&phone), br#"{"upto":1}"#).0, 200);
    assert_eq!(call(h.addr, "GET", "/v1/blobs/mac/0", Some(&phone), b"").0, 404);
    assert_eq!(h.store.usage(), (0, 0));
}

#[test]
fn limits_on_size_and_count_are_enforced() {
    let (h, _d, mac, _) = server(|c| {
        c.max_block = 100;
        c.max_blocks = 3;
        c.max_bytes = 250;
    });
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/0", Some(&mac), &[1u8; 101]).0, 413);
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/0", Some(&mac), &[1u8; 100]).0, 201);
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/1", Some(&mac), &[1u8; 100]).0, 201);
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/2", Some(&mac), &[1u8; 100]).0, 507, "oltre lo spazio");
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/2", Some(&mac), &[1u8; 50]).0, 201);
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/3", Some(&mac), &[1u8; 1]).0, 507, "oltre il numero");
}

#[test]
fn only_owners_manage_devices_and_removed_tokens_stop_working() {
    let (h, _d, mac, phone) = server(|_| {});
    assert_eq!(call(h.addr, "POST", "/v1/devices", Some(&phone), br#"{"label":"altro"}"#).0, 403);
    let (st, b) = call(h.addr, "POST", "/v1/devices", Some(&mac), br#"{"label":"ipad"}"#);
    assert_eq!(st, 201);
    let ipad = serde_json::from_slice::<Value>(&b).unwrap()["token"].as_str().unwrap().to_string();
    assert_eq!(call(h.addr, "GET", "/v1/me", Some(&ipad), b"").0, 200);
    assert_eq!(call(h.addr, "POST", "/v1/devices", Some(&mac), br#"{"label":"ipad"}"#).0, 409);
    assert_eq!(call(h.addr, "POST", "/v1/devices", Some(&mac), br#"{"label":"Nome Strano"}"#).0, 400);
    assert_eq!(call(h.addr, "DELETE", "/v1/devices/ipad", Some(&mac), b"").0, 200);
    assert_eq!(call(h.addr, "GET", "/v1/me", Some(&ipad), b"").0, 401);
}

#[test]
fn state_survives_a_restart_and_sequence_numbers_never_repeat() {
    let dir = tempfile::tempdir().unwrap();
    let cfg = Config::new(dir.path(), "127.0.0.1:0".parse().unwrap());
    let h = start(&cfg).unwrap();
    let mac = h.store.add_device("mac", true).unwrap();
    let _phone = h.store.add_device("iphone", false).unwrap();
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/0", Some(&mac), b"uno").0, 201);
    h.stop();
    let h = start(&cfg).unwrap();
    let (_, b) = call(h.addr, "PUT", "/v1/blobs/mac/1", Some(&mac), b"due");
    assert_eq!(serde_json::from_slice::<Value>(&b).unwrap()["seq"], 2);
    assert_eq!(h.store.usage().0, 2);
}

#[test]
fn malformed_and_oversized_requests_do_not_crash_it() {
    let (h, _d, mac, _) = server(|c| c.max_block = 64);
    let mut s = TcpStream::connect(h.addr).unwrap();
    s.write_all(b"BLA BLA\r\n\r\n").unwrap();
    let mut out = Vec::new();
    s.read_to_end(&mut out).unwrap();
    assert!(String::from_utf8_lossy(&out).starts_with("HTTP/1.1 4"));
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/0", Some(&mac), &[0u8; 5000]).0, 413);
    assert_eq!(call(h.addr, "GET", "/v1/nonesiste", Some(&mac), b"").0, 404);
    assert_eq!(call(h.addr, "GET", "/v1/health", None, b"").0, 200);
}

#[test]
fn a_waiting_list_answers_as_soon_as_a_block_arrives_and_gives_up_on_time() {
    let (h, _dir, mac, phone) = server(|_| {});
    let t = Instant::now();
    let (status, l) = call(h.addr, "GET", "/v1/blobs?after=0&wait=1", Some(&phone), b"");
    assert_eq!((status, serde_json::from_slice::<Value>(&l).unwrap()["blocks"].as_array().unwrap().len()), (200, 0));
    assert!(t.elapsed() >= Duration::from_millis(900), "doveva aspettare");
    let (addr, p2) = (h.addr, phone.clone());
    let waiter = std::thread::spawn(move || {
        let (_, l) = call(addr, "GET", "/v1/blobs?after=0&wait=20", Some(&p2), b"");
        (Instant::now(), serde_json::from_slice::<Value>(&l).unwrap())
    });
    std::thread::sleep(Duration::from_millis(300));
    // Un blocco proprio non sveglia; mentre uno aspetta, gli altri passano.
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/iphone/0", Some(&phone), b"mio").0, 201);
    std::thread::sleep(Duration::from_millis(200));
    assert!(!waiter.is_finished(), "svegliato dal proprio blocco");
    let sent = Instant::now();
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/0", Some(&mac), b"altrui").0, 201);
    let (woke, list) = waiter.join().unwrap();
    assert_eq!(list["blocks"][0]["slot"], "mac");
    assert!(woke.duration_since(sent) < Duration::from_secs(2));
    // Un dispositivo tolto smette di aspettare.
    let (addr, p2) = (h.addr, phone.clone());
    let waiter = std::thread::spawn(move || call(addr, "GET", "/v1/blobs?after=99&wait=20", Some(&p2), b""));
    std::thread::sleep(Duration::from_millis(300));
    let t = Instant::now();
    h.store.remove_device("iphone").unwrap();
    waiter.join().unwrap();
    assert!(t.elapsed() < Duration::from_secs(2));
}

#[test]
fn many_waiting_requests_do_not_lock_the_others_out() {
    let (h, _dir, _mac, phone) = server(|c| c.max_conns = 4);
    let waiters: Vec<_> = (0..2).map(|_| { let (a, t) = (h.addr, phone.clone()); std::thread::spawn(move || call(a, "GET", "/v1/blobs?after=0&wait=2", Some(&t), b"").0) }).collect();
    std::thread::sleep(Duration::from_millis(300));
    let t = Instant::now();
    assert_eq!(call(h.addr, "GET", "/v1/blobs?after=0&wait=2", Some(&phone), b"").0, 200);
    assert!(t.elapsed() < Duration::from_millis(1500), "la terza attesa deve rispondere subito");
    for w in waiters { assert_eq!(w.join().unwrap(), 200); }
}

/// Un blocco che nessuno ritira non resta per sempre, neppure dopo un riavvio.
#[test]
fn unclaimed_blocks_expire() {
    let (h, dir, mac, phone) = server(|_| {});
    for n in 0..2 {
        assert_eq!(call(h.addr, "PUT", &format!("/v1/blobs/mac/{n}"), Some(&mac), b"inventato").0, 201);
    }
    h.stop();
    let old = dir.path().join("blobs/000000000001_mac_0.blk");
    fs::File::options().write(true).open(&old).unwrap().set_modified(SystemTime::now() - Duration::from_secs(31 * 86_400)).unwrap();
    let mut cfg = Config::new(dir.path(), "127.0.0.1:0".parse().unwrap());
    cfg.max_age = Some(Duration::from_secs(30 * 86_400));
    let h = start(&cfg).unwrap();
    let t = Instant::now();
    while h.store.usage().0 != 1 && t.elapsed() < Duration::from_secs(3) {
        std::thread::sleep(Duration::from_millis(20));
    }
    assert!(!old.exists(), "il file scaduto deve sparire dal disco");
    assert_eq!(h.store.usage(), (1, 9));
    assert_eq!(call(h.addr, "GET", "/v1/blobs/mac/0", Some(&phone), b"").0, 404);
    assert_eq!(call(h.addr, "GET", "/v1/blobs/mac/1", Some(&phone), b"").0, 200);
}

/// Chi non ha un token riceve 401 senza che la casella aspetti il corpo annunciato.
#[test]
fn strangers_cannot_make_it_read_a_body() {
    let (h, _d, _, _) = server(|_| {});
    let mut s = TcpStream::connect(h.addr).unwrap();
    s.write_all(b"PUT /v1/blobs/mac/0 HTTP/1.1\r\nHost: x\r\nContent-Length: 4000000\r\n\r\n").unwrap();
    let t = Instant::now();
    let mut out = Vec::new();
    s.read_to_end(&mut out).unwrap();
    assert!(String::from_utf8_lossy(&out).starts_with("HTTP/1.1 401"));
    assert!(t.elapsed() < Duration::from_secs(3));
}

// ---------- La copia per recuperare i dati ----------

const G1: &str = "00000000000000a1";
const G2: &str = "00000000000000b2";

fn put_copy(h: &Handle, token: &str, gen: &str, data: &[&[u8]], recovery: &str) -> u16 {
    for (i, d) in data.iter().enumerate() {
        assert_eq!(call(h.addr, "PUT", &format!("/v1/copy/{gen}/{i}"), Some(token), d).0, 201);
    }
    let body = json!({ "gen": gen, "parts": data.len(), "token": sha_hex(recovery) }).to_string();
    call(h.addr, "POST", "/v1/copy", Some(token), body.as_bytes()).0
}

fn files(dir: &tempfile::TempDir) -> usize {
    fs::read_dir(dir.path().join("copy")).map(|d| d.count()).unwrap_or(0)
}

#[test]
fn an_interrupted_copy_leaves_the_good_one() {
    let (h, dir, mac, _) = server(|_| {});
    assert_eq!(call(h.addr, "GET", "/v1/copy", Some(&mac), b"").0, 404);
    assert_eq!(put_copy(&h, &mac, G1, &[b"uno", b"due"], "recupero"), 201);
    // Una nuova a metà: non si può dichiarare completa e la buona resta leggibile.
    assert_eq!(call(h.addr, "PUT", &format!("/v1/copy/{G2}/0"), Some(&mac), b"tre").0, 201);
    let body = json!({ "gen": G2, "parts": 2, "token": sha_hex("recupero") }).to_string();
    assert_eq!(call(h.addr, "POST", "/v1/copy", Some(&mac), body.as_bytes()).0, 409);
    assert_eq!(call(h.addr, "GET", &format!("/v1/copy/{G1}/1"), Some("recupero"), b""), (200, b"due".to_vec()));
    // La copia buona non si riscrive; finita la nuova, la vecchia sparisce dal disco.
    assert_eq!(call(h.addr, "PUT", &format!("/v1/copy/{G1}/0"), Some(&mac), b"x").0, 409);
    assert_eq!(put_copy(&h, &mac, G2, &[b"tre"], "recupero"), 201);
    assert_eq!(call(h.addr, "GET", &format!("/v1/copy/{G1}/0"), Some(&mac), b"").0, 404);
    assert_eq!(files(&dir), 2, "una parte e il manifesto");
    assert_eq!(call(h.addr, "DELETE", "/v1/copy", Some(&mac), b"").0, 200);
    assert_eq!(files(&dir), 0);
    assert_eq!(call(h.addr, "GET", "/v1/copy", Some("recupero"), b"").0, 401);
}

#[test]
fn the_recovery_token_only_reads_the_copy_and_takes_the_lost_seat() {
    let (h, dir, mac, phone) = server(|_| {});
    assert_eq!(put_copy(&h, &mac, G1, &[b"uno"], "recupero"), 201);
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/7", Some(&mac), b"blocco").0, 201);
    let disk = fs::read_to_string(dir.path().join("copy/manifest.json")).unwrap();
    assert!(!disk.contains("recupero"), "il token di recupero non sta su disco");
    // Chi non è proprietario non la vede; il token di recupero non scrive, non cancella, non legge i blocchi.
    assert_eq!(call(h.addr, "GET", "/v1/copy", Some(&phone), b"").0, 403);
    assert_eq!(call(h.addr, "POST", "/v1/copy/recover", Some(&phone), b"").0, 403);
    assert_eq!(call(h.addr, "POST", "/v1/copy/recover", Some("altro"), b"").0, 401);
    assert_eq!(call(h.addr, "DELETE", "/v1/copy", Some("recupero"), b"").0, 403);
    assert_eq!(call(h.addr, "PUT", &format!("/v1/copy/{G2}/0"), Some("recupero"), b"x").0, 401);
    for (m, p) in [("GET", "/v1/blobs"), ("GET", "/v1/me"), ("GET", "/v1/devices")] {
        assert_eq!(call(h.addr, m, p, Some("recupero"), b"").0, 401, "{p}");
    }
    let take = || {
        let (st, b) = call(h.addr, "POST", "/v1/copy/recover", Some("recupero"), b"");
        assert_eq!(st, 200);
        serde_json::from_slice::<Value>(&b).unwrap()
    };
    // La risposta può perdersi per strada: si richiede, e vale l'ultima.
    let first = take();
    let got = take();
    assert_eq!((got["slot"].as_str(), got["next_n"].as_i64()), (Some("mac"), Some(8)));
    for old in [mac.as_str(), first["token"].as_str().unwrap()] {
        assert_eq!(call(h.addr, "GET", "/v1/me", Some(old), b"").0, 401, "il telefono perso è fuori");
    }
    let new = got["token"].as_str().unwrap();
    assert_eq!(call(h.addr, "GET", "/v1/copy", Some(new), b"").0, 200);
    // Il blocco che il telefono perso aveva mandato arriva ancora, e poi si cancella: nessuno resta ad aspettarlo.
    assert_eq!(call(h.addr, "GET", "/v1/blobs/mac/7", Some(&phone), b"").0, 200);
    call(h.addr, "POST", "/v1/ack", Some(&phone), br#"{"upto":1}"#);
    assert_eq!(h.store.usage().0, 0);
    // Riavvio: il posto nuovo e la copia restano.
    drop(h);
    let h = start(&Config::new(dir.path(), "127.0.0.1:0".parse().unwrap())).unwrap();
    assert_eq!(call(h.addr, "GET", "/v1/devices", Some(new), b"").0, 200);
    assert_eq!(call(h.addr, "GET", "/v1/copy/00000000000000a1/0", Some("recupero"), b"").1, b"uno");
}

#[test]
fn the_copy_has_limits() {
    let (h, _dir, mac, _) = server(|c| { c.max_block = 8; c.max_bytes = 10; });
    assert_eq!(call(h.addr, "PUT", &format!("/v1/copy/{G1}/0"), Some(&mac), b"12345678").0, 201);
    assert_eq!(call(h.addr, "PUT", &format!("/v1/copy/{G1}/1"), Some(&mac), b"123").0, 507);
    assert_eq!(call(h.addr, "PUT", &format!("/v1/copy/{G1}/1"), Some(&mac), b"123456789").0, 413);
    for bad in ["/v1/copy/../0", "/v1/copy/00000000000000A1/0", "/v1/copy/00000000000000a1/128", "/v1/copy/00000000000000a1/-1"] {
        assert!(call(h.addr, "PUT", bad, Some(&mac), b"1").0 >= 400, "{bad}");
    }
}

/// La prova dei consensi: niente doppioni, niente testo libero, e resta quando si cancella il resto.
#[test]
fn consents_are_kept_once_and_outlive_the_data() {
    let (h, dir, mac, phone) = server(|c| c.consents = true);
    let one = |id: &str, granted: bool| json!({ "id": id, "purpose": "ai_read", "granted": granted, "at": "2026-12-11T10:00:00+01:00", "version": 3, "text": "a".repeat(64) });
    let send = |token: &str, items: Vec<Value>| {
        let (s, b) = call(h.addr, "POST", "/v1/consents", Some(token), json!({ "v": 1, "choices": items }).to_string().as_bytes());
        (s, serde_json::from_slice::<Value>(&b).unwrap())
    };
    let file = dir.path().join("consents.jsonl");
    assert_eq!(send(&mac, vec![one("u-1", true), one("u-2", false)]), (200, json!({ "saved": 2, "known": 2 })));
    assert_eq!(send(&mac, vec![one("u-2", false), one("u-3", true), one("u-3", true)]), (200, json!({ "saved": 1, "known": 3 })));
    assert_eq!(send(&phone, vec![one("u-4", true)]).0, 403, "solo il proprietario");
    assert_eq!(call(h.addr, "POST", "/v1/consents", None, b"{}").0, 401);
    // Un campo fuori forma, o uno in più, respinge tutto.
    for (k, v) in [("purpose", json!("glicemia 180 mg")), ("at", json!("ieri, dal medico")), ("text", json!("x")), ("granted", json!("si")), ("id", json!("a b")), ("version", json!(-1)), ("note", json!("inventata"))] {
        let mut bad = one("u-5", true);
        bad[k] = v;
        assert_eq!(send(&mac, vec![one("u-6", true), bad]).0, 400, "{k}");
    }
    // Chi si è già visto non si riscrive, nemmeno con un'altra risposta.
    assert_eq!(send(&mac, vec![one("u-1", false), one("u-7", true)]).1["saved"], 1);
    assert!(fs::read_to_string(&file).unwrap().lines().next().unwrap().contains("\"granted\":true"));
    // Riga a metà: la prossima non si perde.
    fs::File::options().append(true).open(&file).unwrap().write_all(b"{\"id\":").unwrap();
    assert_eq!(send(&mac, vec![one("u-8", true)]), (200, json!({ "saved": 1, "known": 5 })));
    for path in ["/v1/blobs", "/v1/copy"] {
        assert_eq!(call(h.addr, "DELETE", path, Some(&mac), b"").0, 200);
    }
    let kept = fs::read_to_string(&file).unwrap().lines().filter(|l| serde_json::from_str::<Value>(l).is_ok()).count();
    assert_eq!(kept, 5);
    // Il telefono sa a chi mandarle: non a un dispositivo non proprietario, né alla casella di casa.
    let me = |a: SocketAddr, t: &str| serde_json::from_slice::<Value>(&call(a, "GET", "/v1/me", Some(t), b"").1).unwrap()["consents"].clone();
    assert_eq!((me(h.addr, &mac), me(h.addr, &phone)), (json!(true), json!(false)));
    let (home, _dir, mac, _) = server(|_| {});
    assert_eq!(me(home.addr, &mac), json!(false));
    assert_eq!(call(home.addr, "POST", "/v1/consents", Some(&mac), b"{\"v\":1,\"choices\":[]}").0, 404);
}

/// Account in chiusura: nessuno scambia, nessuno riceve 401, e chi ci ripensa ritrova tutto.
#[test]
fn a_closing_account_refuses_exchanges_until_it_reopens() {
    let (h, dir, mac, phone) = server(|c| c.consents = true);
    let go = |m: &str, p: &str, t: &str, b: &[u8]| {
        let (s, b) = call(h.addr, m, p, Some(t), b);
        (s, serde_json::from_slice::<Value>(&b).unwrap_or(Value::Null))
    };
    let file = dir.path().join("closing.json");
    assert_eq!(go("PUT", "/v1/blobs/mac/0", &mac, b"prima").0, 201);
    let recovery = "recupero-inventato";
    assert_eq!(put_copy(&h, &mac, &"a".repeat(16), &[b"copia"], recovery), 201);
    assert_eq!(go("POST", "/v1/close", &phone, b"").0, 403, "solo il proprietario");
    assert!(!file.exists());
    let (s, v) = go("POST", "/v1/close", &mac, b"");
    let at = v["closing"]["at"].as_u64().unwrap();
    assert_eq!((s, v["closing"]["until"].as_u64()), (200, Some(at + closing::DAYS * 86_400)));
    // La forma che il server si aspetta.
    assert_eq!(fs::read_to_string(&file).unwrap(), format!("{{\"at\":{at},\"v\":1}}\n"));
    // Ripeterlo non sposta la data.
    fs::write(&file, "{\"at\":1700000000,\"v\":1}\n").unwrap();
    assert_eq!(go("POST", "/v1/close", &mac, b"").1["closing"]["at"], 1_700_000_000);
    for (m, p) in [("GET", "/v1/blobs?after=0&wait=5"), ("GET", "/v1/blobs/mac/0"), ("PUT", "/v1/blobs/mac/1"), ("PUT", "/v1/blobs/iphone/0"), ("POST", "/v1/ack"), ("GET", "/v1/devices"), ("POST", "/v1/devices"), ("GET", "/v1/copy"), ("POST", "/v1/copy")] {
        for t in [&mac, &phone] {
            assert_eq!(go(m, p, t, b"{}").0, 423, "{m} {p}");
        }
    }
    assert_eq!(go("DELETE", "/v1/blobs", &phone, b"").0, 423);
    assert_eq!(go("DELETE", "/v1/close", &phone, b"").0, 403);
    assert_eq!(go("GET", "/v1/me", "sbagliato", b"").0, 401);
    assert_eq!(go("GET", "/v1/me", &phone, b"").1["closing"]["at"], 1_700_000_000);
    assert_eq!(go("POST", "/v1/consents", &mac, b"{\"v\":1,\"choices\":[]}").0, 200);
    // Telefono perso: col codice di recupero si rientra e si può riaprire.
    let seat = go("POST", "/v1/copy/recover", recovery, b"");
    assert_eq!(seat.0, 200);
    let new = seat.1["token"].as_str().unwrap();
    assert_eq!(go("DELETE", "/v1/close?ready=1", new, b"").0, 200);
    assert!(file.exists(), "uno scambio finito in ritardo non riapre");
    assert_eq!(go("DELETE", "/v1/close", new, b"").1, json!({ "closing": null }));
    assert!(!file.exists());
    // Si scambia, ma finché il telefono non ha mandato tutto l'IA aspetta.
    let wait = dir.path().join("reopening.json");
    assert!(wait.exists());
    assert_eq!(go("DELETE", "/v1/close", new, b"").0, 200);
    assert!(wait.exists());
    assert_eq!((go("GET", "/v1/me", new, b"").1["reopening"].clone(), go("GET", "/v1/me", &phone, b"").1["reopening"].clone()), (json!(true), json!(false)));
    assert_eq!(go("DELETE", "/v1/close?ready=1", new, b"").0, 200);
    assert!(!wait.exists());
    assert_eq!(go("GET", "/v1/blobs/mac/0", &phone, b"").0, 200, "i blocchi ci sono ancora");
    assert_eq!(go("PUT", "/v1/blobs/mac/1", new, b"dopo").0, 201);
    // Un segno che non si legge chiude lo stesso, e si può togliere.
    fs::write(&file, "boh").unwrap();
    assert_eq!(go("GET", "/v1/blobs?after=0", &phone, b"").0, 423);
    let c = go("GET", "/v1/me", new, b"").1["closing"].clone();
    assert!(c.is_object() && c["until"].is_null());
    assert_eq!(go("DELETE", "/v1/close", new, b"").0, 200);
    // Richiuso prima di aver mandato tutto: conta la chiusura.
    assert_eq!(go("POST", "/v1/close", new, b"").0, 200);
    assert!(file.exists() && !wait.exists());
    assert_eq!(go("DELETE", "/v1/close", new, b"").0, 200);
    // Sulla casella del Mac non esiste.
    let (home, _dir, mac, _) = server(|_| {});
    assert_eq!(call(home.addr, "POST", "/v1/close", Some(&mac), b"").0, 404);
}

/// Un dispositivo toglie dalla casella i blocchi degli altri solo se ha confermato di averli letti: allora li può rimandare.
#[test]
fn a_device_cannot_erase_what_it_has_not_read() {
    let (h, _d, owner, _) = server(|_| {});
    let phone = h.store.add_device("telefono", false).unwrap();
    let third = h.store.add_device("terzo", false).unwrap();
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/0", Some(&owner), b"blocco").0, 201);
    for path in ["/v1/blobs", "/v1/blobs?upto=999999"] {
        call(h.addr, "DELETE", path, Some(&phone), b"");
        assert_eq!(call(h.addr, "GET", "/v1/blobs/mac/0", Some(&third), b"").0, 200, "{path}");
    }
    call(h.addr, "POST", "/v1/ack", Some(&phone), br#"{"upto":999999}"#);
    call(h.addr, "DELETE", "/v1/blobs?upto=999999", Some(&phone), b"");
    assert_eq!(call(h.addr, "GET", "/v1/blobs/mac/0", Some(&third), b"").0, 404);
}

/// Un blocco che c'è ma non si legge non è «già cancellato»: chi legge lo salterebbe, e la modifica andrebbe persa.
#[test]
fn an_unreadable_block_is_an_error_not_a_missing_one() {
    let (h, dir, mac, phone) = server(|_| {});
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/0", Some(&mac), b"cifrato").0, 201);
    let file = fs::read_dir(dir.path().join("blobs")).unwrap().next().unwrap().unwrap().path();
    fs::remove_file(&file).unwrap();
    fs::create_dir(&file).unwrap(); // si trova, ma non si legge
    assert_eq!(call(h.addr, "GET", "/v1/blobs/mac/0", Some(&phone), b"").0, 500);
    assert_eq!(call(h.addr, "GET", "/v1/blobs/mac/9", Some(&phone), b"").0, 404);
}

/// Un elenco dei dispositivi che c'è ma non si legge ferma l'avvio: ripartire da vuoto li scollegherebbe tutti.
#[test]
fn an_unreadable_state_does_not_start_an_empty_relay() {
    let dir = tempfile::tempdir().unwrap();
    fs::create_dir(dir.path().join("state.json")).unwrap();
    assert!(Store::open(&Config::new(dir.path(), "127.0.0.1:0".parse().unwrap())).is_err());
}

/// Se l'elenco dei dispositivi non si salva, resta quello di prima: un dispositivo tolto solo in memoria tornerebbe al riavvio,
/// e i blocchi che aspettava sarebbero già cancellati.
#[test]
fn a_device_change_that_is_not_saved_did_not_happen() {
    let (h, dir, mac, _phone) = server(|_| {});
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/0", Some(&mac), b"cifrato").0, 201);
    let state = dir.path().join("state.json");
    fs::remove_file(&state).unwrap();
    fs::create_dir(&state).unwrap(); // non si può più scrivere
    let before = h.store.devices();
    assert!(h.store.add_device("tablet", false).is_err());
    assert!(h.store.remove_device("iphone").is_err());
    assert_eq!(h.store.devices(), before);
    assert_eq!(fs::read_dir(dir.path().join("blobs")).unwrap().count(), 1);
}

/// I numeri dei blocchi che chi ha questo token vede dopo `after`.
fn listed(h: &Handle, token: &str, after: i64) -> Vec<i64> {
    let (st, b) = call(h.addr, "GET", &format!("/v1/blobs?after={after}"), Some(token), b"");
    assert_eq!(st, 200);
    serde_json::from_slice::<Value>(&b).unwrap()["blocks"].as_array().unwrap().iter().map(|b| b["seq"].as_i64().unwrap()).collect()
}

/// Lo stato non si salva, il primo blocco si legge e si conferma, la casella riparte: il blocco dopo non può avere lo stesso
/// numero, o chi ha letto il primo non lo vedrebbe mai.
#[test]
fn a_number_is_never_given_twice_even_when_the_state_cannot_be_saved() {
    let (h, dir, mac, phone) = server(|_| {});
    let stuck = dir.path().join("state.tmp");
    fs::create_dir(&stuck).unwrap(); // non si può più salvare
    let (first, _) = call(h.addr, "PUT", "/v1/blobs/mac/0", Some(&mac), b"uno");
    let seen = listed(&h, &phone, 0).last().copied().unwrap_or(0);
    call(h.addr, "POST", "/v1/ack", Some(&phone), format!("{{\"upto\":{seen}}}").as_bytes());
    h.stop();
    fs::remove_dir(&stuck).unwrap();
    let h = start(&Config::new(dir.path(), "127.0.0.1:0".parse().unwrap())).unwrap();
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/1", Some(&mac), b"due").0, 201);
    assert_eq!(listed(&h, &phone, seen).len(), 1, "il secondo blocco non si vede");
    assert_eq!(first, 503, "chi manda deve sapere che non è arrivato");
}

/// Una conferma che non si salva non è una conferma: i blocchi restano, e chi l'ha mandata riprova.
#[test]
fn an_ack_that_is_not_saved_keeps_the_blocks() {
    let (h, dir, mac, phone) = server(|_| {});
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/0", Some(&mac), b"uno").0, 201);
    let stuck = dir.path().join("state.tmp");
    fs::create_dir(&stuck).unwrap();
    assert_eq!(call(h.addr, "POST", "/v1/ack", Some(&phone), br#"{"upto":1}"#).0, 503);
    assert_eq!(call(h.addr, "GET", "/v1/blobs/mac/0", Some(&phone), b"").0, 200);
    fs::remove_dir(&stuck).unwrap();
    assert_eq!(call(h.addr, "POST", "/v1/ack", Some(&phone), br#"{"upto":1}"#).0, 200);
    assert_eq!(call(h.addr, "GET", "/v1/blobs/mac/0", Some(&phone), b"").0, 404);
}

/// Il blocco non si scrive: il suo numero è perso, e l'invio ripetuto ne prende un altro.
#[test]
fn a_block_that_is_not_written_can_be_sent_again() {
    let (h, dir, mac, phone) = server(|_| {});
    let stuck = dir.path().join("blobs/000000000001_mac_0.tmp");
    fs::create_dir(&stuck).unwrap();
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/0", Some(&mac), b"uno").0, 503);
    assert!(listed(&h, &phone, 0).is_empty());
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/0", Some(&mac), b"uno").0, 201);
    assert_eq!(listed(&h, &phone, 0), [2]);
}

/// Un codice nuovo per un posto occupato: chi c'è resta dentro finché il codice non si usa, poi esce.
#[test]
fn a_replaced_device_stays_in_until_the_new_token_is_used() {
    let (h, dir, mac, phone) = server(|_| {});
    let me = |h: &Handle, t: &str| {
        let (st, b) = call(h.addr, "GET", "/v1/me", Some(t), b"");
        (st, serde_json::from_slice::<Value>(&b).unwrap()["acked"].as_i64())
    };
    let replace = |h: &Handle, label: &str| {
        let (st, b) = call(h.addr, "POST", "/v1/devices", Some(&mac), json!({ "label": label, "replace": true }).to_string().as_bytes());
        (st, serde_json::from_slice::<Value>(&b).unwrap()["token"].as_str().unwrap_or("").to_string())
    };
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/0", Some(&mac), b"uno").0, 201);
    assert_eq!(call(h.addr, "POST", "/v1/ack", Some(&phone), br#"{"upto":1}"#).0, 200);
    // Un codice fatto e mai usato, poi un altro: vale solo l'ultimo, e il telefono non si accorge di nulla.
    let (_, unused) = replace(&h, "iphone");
    let (st, new) = replace(&h, "iphone");
    assert_eq!(st, 201);
    assert_eq!(me(&h, &unused).0, 401);
    assert_eq!(me(&h, &phone), (200, Some(1)));
    // Anche dopo un riavvio.
    h.stop();
    let h = start(&Config::new(dir.path(), "127.0.0.1:0".parse().unwrap())).unwrap();
    assert_eq!(me(&h, &phone), (200, Some(1)));
    // Usato: il posto è del nuovo, che non ha ancora ricevuto nulla.
    assert_eq!(me(&h, &new), (200, Some(0)));
    assert_eq!(me(&h, &phone).0, 401);
    assert_eq!(h.store.devices().len(), 2);
    // Senza `replace` un nome occupato si rifiuta come prima; con, un posto libero si crea; il proprio no.
    assert_eq!(call(h.addr, "POST", "/v1/devices", Some(&mac), br#"{"label":"iphone"}"#).0, 409);
    assert_eq!(replace(&h, "ipad").0, 201);
    assert_eq!(replace(&h, "mac").0, 400);
    // Tolto il dispositivo, cade anche il codice non ancora usato.
    let (_, pending) = replace(&h, "iphone");
    assert_eq!(call(h.addr, "DELETE", "/v1/devices/iphone", Some(&mac), b"").0, 200);
    assert_eq!((me(&h, &pending).0, me(&h, &new).0), (401, 401));
}

/// Un proprietario chiede un accesso: risposta e corpo.
fn ask_access(h: &Handle, owner: &str, label: &str, replace: bool) -> (u16, Value) {
    let (st, b) = call(h.addr, "POST", "/v1/devices", Some(owner), json!({ "label": label, "replace": replace }).to_string().as_bytes());
    (st, serde_json::from_slice(&b).unwrap())
}

/// Riaccende la casella come se l'orologio fosse andato avanti di `secs` (indietro, se negativi): nessuna attesa vera.
fn after(h: Handle, dir: &tempfile::TempDir, secs: i64) -> Handle {
    h.stop();
    let path = dir.path().join("state.json");
    let mut v: Value = serde_json::from_str(&fs::read_to_string(&path).unwrap()).unwrap();
    for d in v["devices"].as_array_mut().unwrap() {
        if let Some(until) = d["until"].as_i64() {
            d["until"] = json!(until - secs);
        }
    }
    fs::write(&path, v.to_string()).unwrap();
    start(&Config::new(dir.path(), "127.0.0.1:0".parse().unwrap())).unwrap()
}

fn enters(h: &Handle, token: &Value) -> u16 {
    call(h.addr, "GET", "/v1/me", token.as_str(), b"").0
}

/// Un posto nuovo mai usato vale 15 minuti. Poi non c'è più: non trattiene blocchi, il nome è libero, e chi prova il codice
/// riceve la stessa risposta di uno inventato. Vale anche per il posto dell'IA.
#[test]
fn an_unused_place_lapses_and_holds_no_blocks() {
    for label in ["ipad", "server"] {
        let (h, dir, mac, phone) = server(|_| {});
        let (st, made) = ask_access(&h, &mac, label, false);
        assert_eq!((st, made["expires_in"].as_i64()), (201, Some(900)));
        assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/0", Some(&mac), b"uno").0, 201);
        assert_eq!(call(h.addr, "POST", "/v1/ack", Some(&phone), br#"{"upto":1}"#).0, 200);
        let h = after(h, &dir, 840);
        assert_eq!(call(h.addr, "GET", "/v1/me", Some(&mac), b"").0, 200);
        assert_eq!((h.store.devices().len(), h.store.usage().0), (3, 1), "prima dei 15 minuti aspetta");
        let h = after(h, &dir, 60);
        assert_eq!(call(h.addr, "GET", "/v1/me", made["token"].as_str(), b""), call(h.addr, "GET", "/v1/me", Some("inventato"), b""));
        assert_eq!(enters(&h, &made["token"]), 401);
        assert_eq!((h.store.devices().len(), h.store.usage().0), (2, 0));
        assert_eq!(ask_access(&h, &mac, label, false).0, 201);
    }
}

/// Un codice nuovo per un posto occupato, mai usato: cade lui, e chi era collegato resta com'era.
#[test]
fn an_unused_replacement_lapses_and_the_old_access_stays() {
    let (h, dir, mac, phone) = server(|_| {});
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/0", Some(&mac), b"uno").0, 201);
    assert_eq!(call(h.addr, "POST", "/v1/ack", Some(&phone), br#"{"upto":1}"#).0, 200);
    let (_, made) = ask_access(&h, &mac, "iphone", true);
    assert_eq!(made["expires_in"], 900);
    let h = after(h, &dir, 900);
    assert_eq!(enters(&h, &made["token"]), 401);
    let (st, b) = call(h.addr, "GET", "/v1/me", Some(&phone), b"");
    assert_eq!((st, serde_json::from_slice::<Value>(&b).unwrap()["acked"].as_i64()), (200, Some(1)));
    // Un altro codice si può fare, e usato in tempo vale.
    let (_, made) = ask_access(&h, &mac, "iphone", true);
    let h = after(h, &dir, 840);
    assert_eq!((enters(&h, &made["token"]), call(h.addr, "GET", "/v1/me", Some(&phone), b"").0), (200, 401));
}

/// Usato una volta, un accesso non scade più: né dopo anni, né se l'orologio va avanti e indietro.
#[test]
fn a_used_access_never_lapses() {
    let (h, dir, mac, _phone) = server(|_| {});
    let (new, over) = (ask_access(&h, &mac, "ipad", false).1, ask_access(&h, &mac, "iphone", true).1);
    assert_eq!((enters(&h, &new["token"]), enters(&h, &over["token"])), (200, 200));
    let mut h = h;
    for secs in [900, 10 * 365 * 86_400, -20 * 365 * 86_400] {
        h = after(h, &dir, secs);
        assert_eq!((enters(&h, &new["token"]), enters(&h, &over["token"])), (200, 200), "{secs}");
    }
    let v: Value = serde_json::from_str(&fs::read_to_string(dir.path().join("state.json")).unwrap()).unwrap();
    assert!(v["devices"].as_array().unwrap().iter().all(|d| d["until"].is_null()), "{v}");
    // Un codice nuovo che scade non tocca chi è già dentro.
    ask_access(&h, &mac, "ipad", true);
    let h = after(h, &dir, 900);
    assert_eq!(enters(&h, &new["token"]), 200);
}

/// L'orologio torna indietro: un codice mai usato non diventa eterno, uno scarto piccolo non lo tocca, e chi è collegato resta.
#[test]
fn a_clock_going_back_never_prolongs_an_unused_access() {
    let (h, dir, mac, phone) = server(|_| {});
    let made = ask_access(&h, &mac, "ipad", false).1;
    let h = after(h, &dir, -60);
    assert_eq!(call(h.addr, "GET", "/v1/me", Some(&mac), b"").0, 200);
    assert_eq!(h.store.devices().len(), 3);
    let h = after(h, &dir, -86_400);
    assert_eq!(enters(&h, &made["token"]), 401);
    for t in [&mac, &phone] {
        assert_eq!(call(h.addr, "GET", "/v1/me", Some(t), b"").0, 200);
    }
}

/// Il primo uso non si salva: chi arriva non entra ancora (503, mai 401) e riprova. Dentro senza che sia scritto, dopo un riavvio
/// scadrebbe da collegato, e col 401 il server dell'IA cancella il suo archivio.
#[test]
fn a_first_use_that_is_not_saved_is_not_an_access_yet() {
    let (h, dir, mac, phone) = server(|_| {});
    let (new, over) = (ask_access(&h, &mac, "ipad", false).1, ask_access(&h, &mac, "iphone", true).1);
    let stuck = dir.path().join("state.tmp");
    fs::create_dir(&stuck).unwrap(); // non si può più salvare
    assert_eq!((enters(&h, &new["token"]), enters(&h, &over["token"])), (503, 503));
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/ipad/0", new["token"].as_str(), b"uno").0, 503);
    assert_eq!(call(h.addr, "GET", "/v1/me", Some(&phone), b"").0, 200, "chi c'era resta");
    fs::remove_dir(&stuck).unwrap();
    assert_eq!((enters(&h, &new["token"]), enters(&h, &over["token"])), (200, 200));
    let h = after(h, &dir, 900);
    assert_eq!((enters(&h, &new["token"]), enters(&h, &over["token"])), (200, 200));
}

/// Un codice rifatto per un posto mai usato vale al posto del primo, e se nemmeno lui si usa il posto va via.
#[test]
fn a_second_code_for_an_unused_place_takes_over() {
    let (h, dir, mac, _phone) = server(|_| {});
    let (first, second) = (ask_access(&h, &mac, "ipad", false).1, ask_access(&h, &mac, "ipad", true).1);
    let h = after(h, &dir, 840);
    assert_eq!(enters(&h, &first["token"]), 401);
    let h = after(h, &dir, 60);
    assert_eq!(enters(&h, &second["token"]), 401);
    assert_eq!(h.store.devices().len(), 2);
}

/// Gli accessi della riga di comando e quelli scritti da una casella di prima non hanno scadenza, usati o no.
#[test]
fn accesses_without_an_expiry_are_kept() {
    let dir = tempfile::tempdir().unwrap();
    let cfg = Config::new(dir.path(), "127.0.0.1:0".parse().unwrap());
    let store = Store::open(&cfg).unwrap();
    let (mac, phone) = (json!(store.add_device("mac", true).unwrap()), json!(store.add_device("iphone", false).unwrap()));
    drop(store);
    let h = after(start(&cfg).unwrap(), &dir, 10 * 365 * 86_400);
    assert_eq!((enters(&h, &mac), enters(&h, &phone)), (200, 200));
    h.stop();
    let old = json!({ "next_seq": 1, "devices": [
        { "label": "mac", "fp": sha_hex("uno"), "owner": true, "acked": 0 },
        { "label": "iphone", "fp": sha_hex("due"), "next": sha_hex("tre"), "owner": false, "acked": 0 },
    ] });
    fs::write(dir.path().join("state.json"), old.to_string()).unwrap();
    let h = start(&cfg).unwrap();
    assert_eq!((enters(&h, &json!("uno")), enters(&h, &json!("due")), enters(&h, &json!("tre")), enters(&h, &json!("due"))), (200, 200, 200, 401));
}

/// Il manifesto c'è ma il disco non lo legge: la copia può essere buona, e un invio nuovo la cancellerebbe. Uno rovinato si rifà.
#[cfg(unix)]
#[test]
fn a_copy_that_cannot_be_read_is_not_replaced() {
    let (h, dir, mac, _) = server(|_| {});
    assert_eq!(put_copy(&h, &mac, G1, &[b"uno", b"due"], "recupero"), 201);
    let (manifest, aside) = (dir.path().join("copy/manifest.json"), dir.path().join("da-parte"));
    // Un collegamento a se stesso: leggerlo dà un errore del disco, non «non c'è».
    let jam = || std::os::unix::fs::symlink("manifest.json", &manifest).unwrap();
    fs::rename(&manifest, &aside).unwrap();
    jam();
    let put = call(h.addr, "PUT", &format!("/v1/copy/{G2}/0"), Some(&mac), b"tre").0;
    let body = json!({ "gen": G1, "parts": 1, "token": sha_hex("altro") }).to_string();
    let post = call(h.addr, "POST", "/v1/copy", Some(&mac), body.as_bytes()).0;
    assert_eq!((put, post), (503, 503));
    fs::remove_file(&manifest).unwrap();
    fs::rename(&aside, &manifest).unwrap();
    for (i, part) in [b"uno", b"due"].iter().enumerate() {
        assert_eq!(call(h.addr, "GET", &format!("/v1/copy/{G1}/{i}"), Some("recupero"), b""), (200, part.to_vec()));
    }
    // Rovinato: letto bene, non dice nulla. Si rifà.
    fs::write(&manifest, "{").unwrap();
    assert_eq!(put_copy(&h, &mac, G2, &[b"tre"], "recupero"), 201);
    assert_eq!(call(h.addr, "GET", &format!("/v1/copy/{G2}/0"), Some("recupero"), b""), (200, b"tre".to_vec()));
    // Chi la vuole cancellare può sempre.
    fs::remove_file(&manifest).unwrap();
    jam();
    assert_eq!(call(h.addr, "DELETE", "/v1/copy", Some(&mac), b"").0, 200);
    assert_eq!(files(&dir), 0);
}

/// La casella si ferma con un invio a metà: finché quello può ancora scrivere, un'altra non parte sulla stessa cartella.
#[test]
fn a_new_relay_waits_for_the_requests_of_the_old_one() {
    let (h, dir, mac, phone) = server(|_| {});
    let cfg = Config::new(dir.path(), "127.0.0.1:0".parse().unwrap());
    let mut s = TcpStream::connect(h.addr).unwrap();
    s.write_all(format!("PUT /v1/blobs/mac/0 HTTP/1.1\r\nHost: x\r\nContent-Length: 3\r\nAuthorization: Bearer {mac}\r\n\r\nun").as_bytes()).unwrap();
    std::thread::sleep(Duration::from_millis(500)); // accettata, e in attesa dell'ultimo byte
    let began = Instant::now();
    h.stop();
    assert!(began.elapsed() < Duration::from_secs(8), "spegnere non aspetta all'infinito");
    assert!(start(&cfg).is_err(), "due caselle sulla stessa cartella");
    s.write_all(b"o").unwrap();
    let mut out = String::new();
    s.read_to_string(&mut out).unwrap();
    assert!(out.starts_with("HTTP/1.1 201"), "{out}");
    // Finita la richiesta si riparte, e i numeri sono distinti.
    let h = (0..100).find_map(|_| start(&cfg).ok().or_else(|| { std::thread::sleep(Duration::from_millis(50)); None })).expect("non riparte");
    assert_eq!(call(h.addr, "PUT", "/v1/blobs/mac/1", Some(&mac), b"due").0, 201);
    assert_eq!(listed(&h, &phone, 0), [1, 2]);
}

/// Chi aspetta novità non ritarda lo spegnimento: riceve subito un elenco vuoto, e si può riaccendere.
#[test]
fn stopping_answers_those_who_wait() {
    let (h, dir, _mac, phone) = server(|_| {});
    let addr = h.addr;
    let waiting = std::thread::spawn(move || {
        let began = Instant::now();
        (call(addr, "GET", "/v1/blobs?after=0&wait=20", Some(&phone), b"").0, began.elapsed())
    });
    std::thread::sleep(Duration::from_millis(500));
    h.stop();
    assert!(start(&Config::new(dir.path(), "127.0.0.1:0".parse().unwrap())).is_ok());
    let (status, took) = waiting.join().unwrap();
    assert_eq!(status, 200);
    assert!(took < Duration::from_secs(3), "{took:?}");
}
