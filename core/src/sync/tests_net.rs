//! Prove del trasporto: due archivi che si scambiano blocchi attraverso una vera `wellcraft-relay` su localhost.
//! Solo dati inventati.

use super::seal::GroupKey;
use super::*;
use crate::{dispatch, store};
use std::fs;
use wellcraft_relay as relay;

/// La casella ospitata è una sola per processo: i test che la usano si danno il turno.
static HOST_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());

fn dev() -> Connection {
    store::open(":memory:").unwrap()
}

fn run(c: &Connection, cmd: &str, args: Value) -> Value {
    dispatch(c, cmd, &args).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message))
}

fn fails(c: &Connection, cmd: &str, args: Value) -> CoreError {
    dispatch(c, cmd, &args).unwrap_err()
}

struct Net {
    a: Connection,
    b: Connection,
    h: Option<relay::Handle>,
    dir: tempfile::TempDir,
    url: String,
    key: String,
    ta: String,
    tb: String,
}

fn net(tweak: impl FnOnce(&mut relay::Config)) -> Net {
    let dir = tempfile::tempdir().unwrap();
    let mut cfg = relay::Config::new(dir.path().join("relay"), "127.0.0.1:0".parse().unwrap());
    tweak(&mut cfg);
    let h = relay::start(&cfg).unwrap();
    let ta = h.store.add_device("mac", true).unwrap();
    let url = format!("http://{}", h.addr);
    // il Mac crea il dispositivo del telefono attraverso la casella, come nell'abbinamento vero
    let tb = run(&dev(), "sync.relay.add_device", json!({ "relay": url, "token": ta, "label": "iphone" }))["token"].as_str().unwrap().to_string();
    let k = run(&dev(), "sync.make_key", json!({}));
    let (a, b) = (dev(), dev());
    [&a, &b].into_iter().for_each(consent_for_tests);
    let key = k["key"].as_str().unwrap().to_string();
    run(&a, "sync.link", json!({ "key": key, "group": k["group"], "relay": url, "slot": "mac" }));
    run(&b, "sync.link", json!({ "key": key, "group": k["group"], "relay": url, "slot": "iphone" }));
    Net { a, b, h: Some(h), dir, url, key, ta, tb }
}

impl Net {
    fn sync(&self, c: &Connection, token: &str) -> Value {
        run(c, "sync.run", json!({ "key": self.key, "token": token }))
    }
    fn round(&self) {
        for _ in 0..3 {
            self.sync(&self.a, &self.ta);
            self.sync(&self.b, &self.tb);
        }
    }
}

fn digest(c: &Connection) -> Value {
    run(c, "sync.digest", json!({ "full": true }))["content"].clone()
}

#[test]
fn two_archives_converge_through_a_real_relay_and_the_relay_holds_nothing_readable() {
    let n = net(|_| {});
    run(&n.a, "nutrition.foods.save", json!({ "name": "Mela inventata", "kcal": 50 }));
    run(&n.b, "nutrition.foods.save", json!({ "name": "Pane inventato", "kcal": 265 }));
    run(&n.b, "settings.set", json!({ "key": "units.weight", "value": "lb" }));
    n.round();
    assert_eq!(digest(&n.a), digest(&n.b));
    assert_eq!(n.a.query_row("SELECT COUNT(*) FROM foods WHERE name LIKE '%inventat%'", [], |r| r.get::<_, i64>(0)).unwrap(), 2);
    let st = run(&n.a, "sync.status", json!({}));
    assert_eq!(st["link"]["state"], "linked");
    assert_eq!(st["link"]["peers"].as_array().unwrap().len(), 1);
    assert!(st["link"]["last_error"].is_null());
    // una modifica successiva viaggia da sola
    run(&n.a, "nutrition.foods.save", json!({ "name": "Pera inventata", "kcal": 57 }));
    let r = n.sync(&n.a, &n.ta);
    assert_eq!(r["sent_blocks"], 1);
    n.sync(&n.b, &n.tb);
    assert_eq!(n.b.query_row("SELECT COUNT(*) FROM foods WHERE name = 'Pera inventata'", [], |r| r.get::<_, i64>(0)).unwrap(), 1);
    // tutto confermato: la casella si è svuotata
    n.round();
    assert_eq!(n.h.as_ref().unwrap().store.usage().0, 0);
    // il token non è nell'archivio
    assert!(!run(&n.a, "sync.status", json!({})).to_string().contains(&n.ta));
}

#[test]
fn blocks_on_the_relay_disk_contain_no_readable_text() {
    let n = net(|_| {});
    run(&n.a, "nutrition.foods.save", json!({ "name": "Zucchina segretissima", "kcal": 17 }));
    run(&n.a, "settings.set", json!({ "key": "units.weight", "value": "lb" }));
    n.sync(&n.a, &n.ta); // B non ha ancora ritirato: i blocchi stanno sulla casella
    let mut seen = 0;
    for e in fs::read_dir(n.dir.path().join("relay/blobs")).unwrap() {
        let bytes = fs::read(e.unwrap().path()).unwrap();
        seen += 1;
        for needle in ["Zucchina", "segretissima", "foods", "settings", "units.weight", "wellcraft-sync", "\"tbl\"", "kcal"] {
            assert!(!bytes.windows(needle.len()).any(|w| w == needle.as_bytes()), "{needle} leggibile");
        }
    }
    assert!(seen >= 1);
    let state = fs::read_to_string(n.dir.path().join("relay/state.json")).unwrap();
    assert!(!state.contains(&n.ta) && !state.contains(&n.tb) && !state.contains(&n.key));
}

/// Le app guardano `peers[].blocks` dopo un errore: il giro fallito non dice che cosa ha applicato, e quello dopo non lo ripete.
#[test]
fn a_round_that_fails_after_receiving_still_counts_the_block() {
    let mut n = net(|_| {});
    n.round();
    run(&n.b, "nutrition.foods.save", json!({ "name": "Pera inventata", "kcal": 57 }));
    n.sync(&n.b, &n.tb);
    let blocks = |c: &Connection| -> i64 {
        let st = run(c, "sync.status", json!({}));
        st["link"]["peers"].as_array().unwrap().iter().map(|p| p["blocks"].as_i64().unwrap()).sum()
    };
    let before = blocks(&n.a);
    // La casella si spegne appena il blocco è applicato: la conferma non arriva.
    let h = std::cell::RefCell::new(n.h.take());
    let a = &n.a;
    let db = |c: &str, v: &Value| {
        let r = dispatch(a, c, v);
        if c == "sync.net.incoming" && r.is_ok() {
            if let Some(h) = h.borrow_mut().take() {
                h.stop();
            }
        }
        r
    };
    let e = run_with(&db, &json!({ "key": n.key, "token": n.ta })).unwrap_err();
    assert_eq!(e.code, "network");
    assert_eq!(a.query_row("SELECT COUNT(*) FROM foods WHERE name = 'Pera inventata'", [], |r| r.get::<_, i64>(0)).unwrap(), 1);
    assert!(blocks(a) > before, "il blocco arrivato si conta anche se il giro non riesce");
    assert_eq!(run(a, "sync.status", json!({}))["link"]["last_error_code"], "network");
}

#[test]
fn an_interrupted_exchange_resumes_where_it_stopped() {
    let mut n = net(|_| {});
    exec_many(&n.a, 1500);
    // un giro a pezzi: al massimo 2 blocchi per volta (il resto resta da fare)
    let r = run(&n.a, "sync.run", json!({ "key": n.key, "token": n.ta, "max_blocks": 2 }));
    assert_eq!(r["sent_blocks"], 2);
    assert_eq!(r["more"], true);
    // la casella si spegne e si riaccende (stesso archivio su disco): niente è perso
    let (addr, store_dir) = {
        let h = n.h.take().unwrap();
        let a = h.addr;
        h.stop();
        (a, n.dir.path().join("relay"))
    };
    let e = fails(&n.a, "sync.run", json!({ "key": n.key, "token": n.ta }));
    assert_eq!(e.code, "network");
    assert!(e.message.contains("non risponde"), "{}", e.message);
    assert!(run(&n.a, "sync.status", json!({}))["link"]["last_error"].as_str().is_some());
    let mut cfg = relay::Config::new(store_dir, addr);
    cfg.max_blocks = 4096;
    n.h = Some(relay::start(&cfg).unwrap());
    // B ritira i primi blocchi, poi A finisce di mandare
    n.sync(&n.b, &n.tb);
    let r = n.sync(&n.a, &n.ta);
    assert!(r["sent_blocks"].as_i64().unwrap() >= 1);
    n.round();
    assert_eq!(digest(&n.a), digest(&n.b));
    assert_eq!(n.b.query_row("SELECT COUNT(*) FROM reminders", [], |r| r.get::<_, i64>(0)).unwrap(), 1500);
    assert!(run(&n.a, "sync.status", json!({}))["link"]["last_error"].is_null());
}

fn exec_many(c: &Connection, n: usize) {
    c.execute_batch("BEGIN").unwrap();
    for i in 0..n {
        c.execute_batch(&format!("INSERT INTO reminders (kind, title) VALUES ('custom', 'Nota inventata {i}')")).unwrap();
    }
    c.execute_batch("COMMIT").unwrap();
}

#[test]
fn wrong_token_other_slots_token_and_a_full_relay_give_clear_errors_and_change_nothing() {
    let n = net(|c| c.max_blocks = 2);
    run(&n.a, "nutrition.foods.save", json!({ "name": "Mela", "kcal": 50 }));
    let before = run(&n.a, "sync.status", json!({}))["link"]["to_send"].clone();
    assert_eq!(fails(&n.a, "sync.run", json!({ "key": n.key, "token": "sbagliato" })).code, "relay_unauthorized");
    assert_eq!(fails(&n.a, "sync.run", json!({ "key": n.key, "token": n.tb })).code, "wrong_slot", "il token del telefono non vale per il Mac");
    assert_eq!(run(&n.a, "sync.status", json!({}))["link"]["to_send"], before);
    // chiave sbagliata: non esce nulla
    let other = run(&dev(), "sync.make_key", json!({}))["key"].clone();
    assert_eq!(fails(&n.a, "sync.run", json!({ "key": other, "token": n.ta })).code, "wrong_key");
    // casella piena: A manda finché c'è posto, poi l'errore è chiaro e riprendere funziona quando B ritira
    exec_many(&n.a, 3000);
    let e = fails(&n.a, "sync.run", json!({ "key": n.key, "token": n.ta }));
    assert_eq!(e.code, "relay_full", "{} {}", e.code, e.message);
    // la casella è piccola: ogni giro avanza un poco (A manda finché c'è posto, B ritira e conferma)
    for _ in 0..40 {
        let _ = dispatch(&n.a, "sync.run", &json!({ "key": n.key, "token": n.ta }));
        n.sync(&n.b, &n.tb);
    }
    n.round();
    assert_eq!(digest(&n.a), digest(&n.b));
}

#[test]
fn a_block_altered_on_the_relay_is_discarded_and_does_not_stop_the_exchange_for_good() {
    let n = net(|_| {});
    run(&n.a, "nutrition.foods.save", json!({ "name": "Mela", "kcal": 50 }));
    n.sync(&n.a, &n.ta);
    for e in fs::read_dir(n.dir.path().join("relay/blobs")).unwrap() {
        let p = e.unwrap().path();
        let mut b = fs::read(&p).unwrap();
        let l = b.len();
        b[l - 3] ^= 0x55;
        fs::write(p, b).unwrap();
    }
    let before = digest(&n.b);
    // Il blocco alterato è scartato senza applicare nulla, lo scambio non si ferma e l'avviso resta visibile.
    let r = n.sync(&n.b, &n.tb);
    assert_eq!(r["discarded"], 1);
    assert_eq!(digest(&n.b), before);
    let st = run(&n.b, "sync.status", json!({}));
    assert_eq!(st["link"]["last_error_code"], "auth_failed");
    assert_eq!(st["link"]["state"], "linked");
    // Si guarisce da soli: b ha chiesto di rimandare tutto, a lo fa e b riceve Mela.
    n.round();
    assert_eq!(digest(&n.a), digest(&n.b));
    assert_eq!(n.b.query_row("SELECT COUNT(*) FROM foods WHERE name = 'Mela'", [], |r| r.get::<_, i64>(0)).unwrap(), 1);
    assert!(run(&n.b, "sync.status", json!({}))["link"]["last_error_code"].is_null());
}

/// Il primo blocco è alterato, il secondo è buono: l'avviso del primo resta fino al giro dopo.
#[test]
fn a_good_block_does_not_hide_the_notice_of_one_discarded_just_before() {
    let n = net(|_| {});
    run(&n.a, "nutrition.foods.save", json!({ "name": "Mela", "kcal": 50 }));
    n.sync(&n.a, &n.ta);
    let dir = n.dir.path().join("relay/blobs");
    for e in fs::read_dir(&dir).unwrap() {
        let p = e.unwrap().path();
        let mut b = fs::read(&p).unwrap();
        let l = b.len();
        b[l - 3] ^= 0x55;
        fs::write(p, b).unwrap();
    }
    run(&n.a, "nutrition.foods.save", json!({ "name": "Pera", "kcal": 57 }));
    n.sync(&n.a, &n.ta);
    let r = n.sync(&n.b, &n.tb);
    assert_eq!((&r["discarded"], r["received_blocks"].as_i64().unwrap_or(1) > 0), (&json!(1), true));
    assert_eq!(run(&n.b, "sync.status", json!({}))["link"]["last_error_code"], "auth_failed");
    n.round();
    n.round();
    assert_eq!(digest(&n.a), digest(&n.b));
    assert!(run(&n.b, "sync.status", json!({}))["link"]["last_error_code"].is_null());
}

#[test]
fn reset_then_relink_through_the_relay_brings_the_data_back_and_demo_never_travels() {
    let n = net(|_| {});
    run(&n.a, "nutrition.foods.save", json!({ "name": "Mela vera", "kcal": 50 }));
    run(&n.b, "nutrition.foods.save", json!({ "name": "Pane vero", "kcal": 265 }));
    n.round();
    // azzeramento sul Mac: in pausa, e `run` lo dice
    run(&n.a, "system.reset_all", json!({}));
    assert_eq!(fails(&n.a, "sync.run", json!({ "key": n.key, "token": n.ta })).code, "paused");
    n.sync(&n.b, &n.tb);
    assert_eq!(n.b.query_row("SELECT COUNT(*) FROM foods WHERE name LIKE '%vero%' OR name LIKE '%vera%'", [], |r| r.get::<_, i64>(0)).unwrap(), 2);
    run(&n.a, "sync.resume", json!({ "key": n.key }));
    n.round();
    assert_eq!(digest(&n.a), digest(&n.b));
    // demo sul telefono, poi ricollegamento: il Mac non riceve nulla di prova
    run(&n.b, "system.load_demo", json!({}));
    let demo_foods: i64 = n.b.query_row("SELECT COUNT(*) FROM foods", [], |r| r.get(0)).unwrap();
    assert!(demo_foods > 5);
    let a_before = n.a.query_row("SELECT COUNT(*) FROM foods", [], |r| r.get::<_, i64>(0)).unwrap();
    run(&n.b, "sync.resume", json!({ "key": n.key }));
    n.round();
    assert_eq!(n.a.query_row("SELECT COUNT(*) FROM foods", [], |r| r.get::<_, i64>(0)).unwrap(), a_before);
    assert_eq!(n.a.query_row("SELECT COUNT(*) FROM _sync_tomb", [], |r| r.get::<_, i64>(0)).unwrap(), 0);
}

#[test]
fn the_mac_can_host_the_relay_itself() {
    let _turn = HOST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = tempfile::tempdir().unwrap();
    let c = dev();
    let s = run(&c, "sync.host.start", json!({ "dir": dir.path().join("casella").to_str().unwrap(), "listen": "127.0.0.1:0" }));
    let (url, owner) = (s["url"].as_str().unwrap().to_string(), s["owner_token"].as_str().unwrap().to_string());
    assert_eq!(run(&c, "sync.host.status", json!({}))["running"], true);
    assert_eq!(fails(&c, "sync.host.start", json!({ "dir": dir.path().join("casella").to_str().unwrap(), "listen": "127.0.0.1:0" })).code, "already_running");
    let phone = run(&c, "sync.relay.add_device", json!({ "relay": url, "token": owner, "label": "iphone" }));
    assert!(phone["token"].as_str().unwrap().len() >= 32);
    // Chi ha il token proprietario scopre il proprio posto; il token di un dispositivo nuovo si rifà togliendolo e ricreandolo.
    assert_eq!(run(&c, "sync.relay.me", json!({ "relay": url, "token": owner }))["label"], "mac");
    run(&c, "sync.relay.remove_device", json!({ "relay": url, "token": owner, "label": "iphone" }));
    let phone2 = run(&c, "sync.relay.add_device", json!({ "relay": url, "token": owner, "label": "iphone" }));
    assert_ne!(phone2["token"], phone["token"]);
    let phone = phone2;
    assert_eq!(fails(&c, "sync.relay.add_device", json!({ "relay": url, "token": phone["token"], "label": "x" })).code, "relay_forbidden");
    assert_eq!(fails(&c, "sync.host.start", json!({ "dir": dir.path().to_str().unwrap(), "listen": "0.0.0.0:0" })).code, "already_running");
    run(&c, "sync.host.stop", json!({}));
    assert_eq!(run(&c, "sync.host.status", json!({}))["running"], false);
    // indirizzo troppo largo rifiutato
    let e = fails(&c, "sync.host.start", json!({ "dir": dir.path().join("x").to_str().unwrap(), "listen": "0.0.0.0:0" }));
    assert_eq!(e.code, "host");
}

/// Casella remota (un altro apparecchio): gli stessi passi che l'app compie con «Su un altro apparecchio».
/// Chi ha il token proprietario scopre il proprio posto, crea il gruppo, crea il dispositivo nuovo e ne ricava il codice.
#[test]
fn pairing_through_a_remote_relay_with_the_owner_token_then_exchange() {
    let _turn = HOST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let dir = tempfile::tempdir().unwrap();
    let relay = dev();
    let s = run(&relay, "sync.host.start", json!({ "dir": dir.path().join("casella").to_str().unwrap(), "listen": "127.0.0.1:0", "owner": "mini" }));
    let (url, owner) = (s["url"].as_str().unwrap().to_string(), s["owner_token"].as_str().unwrap().to_string());
    let (desk, phone) = (dev(), dev());
    [&desk, &phone].into_iter().for_each(consent_for_tests);
    run(&desk, "nutrition.foods.save", json!({ "name": "Pera inventata", "kcal": 57 }));
    run(&phone, "nutrition.foods.save", json!({ "name": "Noci inventate", "kcal": 654 }));
    // Desk
    let slot = run(&desk, "sync.relay.me", json!({ "relay": url, "token": owner }))["label"].as_str().unwrap().to_string();
    assert_eq!(slot, "mini");
    let k = run(&desk, "sync.make_key", json!({}));
    let (key, group) = (k["key"].as_str().unwrap().to_string(), k["group"].as_str().unwrap().to_string());
    run(&desk, "sync.link", json!({ "key": key, "group": group, "relay": url, "slot": slot }));
    let dev_tok = run(&desk, "sync.relay.add_device", json!({ "relay": url, "token": owner, "label": "iphone" }))["token"].as_str().unwrap().to_string();
    let code = run(&desk, "sync.pairing.make", json!({ "key": key, "group": group, "relay": url, "slot": "iphone", "token": dev_tok }))["code"].as_str().unwrap().to_string();
    // iPhone: legge il codice, collega
    let p = run(&phone, "sync.pairing.parse", json!({ "code": code }));
    run(&phone, "sync.link", json!({ "key": p["key"], "group": p["group"], "relay": p["relay"], "slot": p["slot"] }));
    let (ka, tk) = (key.clone(), p["token"].as_str().unwrap().to_string());
    for _ in 0..3 {
        run(&desk, "sync.run", json!({ "key": ka, "token": owner }));
        run(&phone, "sync.run", json!({ "key": ka, "token": tk }));
    }
    assert_eq!(digest(&desk), digest(&phone));
    assert_eq!(desk.query_row("SELECT COUNT(*) FROM foods WHERE name IN ('Pera inventata','Noci inventate')", [], |r| r.get::<_, i64>(0)).unwrap(), 2);
    // Un nuovo codice rifà il token: il vecchio smette di valere.
    run(&desk, "sync.relay.remove_device", json!({ "relay": url, "token": owner, "label": "iphone" }));
    assert_eq!(fails(&phone, "sync.run", json!({ "key": ka, "token": tk })).code, "relay_unauthorized");
    run(&relay, "sync.host.stop", json!({}));
}

/// Righe che restano qui (dati di prova) non devono sembrare un buco agli altri: chiederebbero di rimandare tutto.
#[test]
fn rows_that_stay_here_do_not_look_like_a_gap_to_the_others() {
    let n = net(|_| {});
    n.round();
    let food = run(&n.a, "nutrition.foods.save", json!({ "name": "Solo qui", "kcal": 10 }))["id"].clone();
    n.a.execute("INSERT INTO _sync_local (tbl, gid) SELECT 'foods', gid FROM foods WHERE id = ?1", [food.as_i64()]).unwrap();
    assert_eq!(n.sync(&n.a, &n.ta)["sent_blocks"], 0);
    run(&n.a, "nutrition.foods.save", json!({ "name": "Per tutti", "kcal": 20 }));
    assert_eq!(n.sync(&n.a, &n.ta)["sent_blocks"], 1);
    n.sync(&n.b, &n.tb);
    // Se l'altro avesse creduto di aver perso dei blocchi, qui ripartirebbe l'invio di tutto.
    assert_eq!(n.sync(&n.a, &n.ta)["sent_blocks"], 0, "ha rimandato tutto");
    n.round();
    assert_eq!(n.b.query_row("SELECT COUNT(*) FROM foods WHERE name = 'Solo qui'", [], |r| r.get::<_, i64>(0)).unwrap(), 0);
}

/// L'attesa risponde appena l'altro dispositivo manda qualcosa; non scambia e non scrive nulla.
#[test]
fn waiting_for_news_wakes_up_when_the_other_device_writes() {
    let n = net(|_| {});
    n.round();
    let t = std::time::Instant::now();
    let idle = run(&n.b, "sync.run", json!({ "key": n.key, "token": n.tb, "wait_s": 1 }));
    assert_eq!((idle["new"].clone(), idle["held"].clone()), (json!(false), json!(true)));
    assert!(t.elapsed().as_millis() >= 900);
    std::thread::scope(|sc| {
        let (key, token, a) = (n.key.clone(), n.ta.clone(), &n.a);
        // L'archivio di chi scrive resta su questo thread; quello di chi aspetta va in un altro.
        let (link, tb) = (run(&n.b, "sync.net.link", json!({ "key": n.key })), n.tb.clone());
        let k2 = n.key.clone();
        let h = sc.spawn(move || run_with(&|_, _| Ok(link.clone()), &json!({ "key": k2, "token": tb, "wait_s": 20 })).unwrap());
        std::thread::sleep(std::time::Duration::from_millis(300));
        run(a, "nutrition.foods.save", json!({ "name": "Mela inventata", "kcal": 50 }));
        let t = std::time::Instant::now();
        run(a, "sync.run", json!({ "key": key, "token": token }));
        assert_eq!(h.join().unwrap()["new"], true);
        assert!(t.elapsed().as_secs() < 3);
    });
    n.sync(&n.b, &n.tb);
    assert_eq!(n.b.query_row("SELECT COUNT(*) FROM foods WHERE name = 'Mela inventata'", [], |r| r.get::<_, i64>(0)).unwrap(), 1);
    // Un token sbagliato o una casella spenta danno un errore chiaro, non un'attesa infinita.
    assert_eq!(fails(&n.b, "sync.run", json!({ "key": n.key, "token": "sbagliato", "wait_s": 5 })).code, "relay_unauthorized");
}

/// L'invito lo scrive uno script di shell: questo è il testo che produce (base64 url, senza «=»).
#[test]
fn an_invite_carries_address_and_token_but_no_key_and_only_https() {
    use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
    let c = dev();
    let code = |v: Value| format!("WCINVITO1.{}", URL_SAFE_NO_PAD.encode(v.to_string()));
    let t = "ab".repeat(32);
    let v = run(&c, "sync.invite.parse", json!({ "code": code(json!({ "v": 1, "r": "https://p0inventato.example", "t": t })) }));
    assert_eq!((v["relay"].as_str(), v["token"].as_str(), v.get("key")), (Some("https://p0inventato.example"), Some(t.as_str()), None));
    assert_eq!(fails(&c, "sync.invite.parse", json!({ "code": code(json!({ "v": 1, "r": "http://127.0.0.1:7078", "t": t })) })).code, "invalid_code");
    assert_eq!(fails(&c, "sync.invite.parse", json!({ "code": code(json!({ "v": 1, "r": "https://p0inventato.example", "t": "corto" })) })).code, "invalid_code");
}

/// Con https un server che non sa dimostrare chi è non riceve nemmeno il token.
#[test]
fn https_without_a_valid_certificate_gets_nothing() {
    use std::io::Read;
    let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let port = l.local_addr().unwrap().port();
    let seen = std::thread::spawn(move || {
        let (mut s, _) = l.accept().unwrap();
        let mut b = vec![0u8; 4096];
        let n = s.read(&mut b).unwrap();
        b.truncate(n);
        b
    });
    let e = fails(&dev(), "sync.relay.me", json!({ "relay": format!("https://127.0.0.1:{port}"), "token": "segreto-inventato" }));
    assert!(["network", "tls"].contains(&e.code.as_str()), "{}", e.code);
    assert!(!String::from_utf8_lossy(&seen.join().unwrap()).contains("segreto-inventato"));
}

#[test]
fn plain_http_is_only_for_home_and_tailscale() {
    let c = dev();
    let k = run(&c, "sync.make_key", json!({}));
    let make = |relay: &str| dispatch(&c, "sync.pairing.make", &json!({ "key": k["key"], "group": "g", "relay": relay })).is_ok();
    for ok in ["http://127.0.0.1:7078", "http://homeserver:7078", "http://100.64.0.1:7077", "http://192.168.1.5:7078", "http://mac.local:7077", "https://p0inventato.example", "http://[::1]:7078"] {
        assert!(make(ok), "{ok}");
    }
    for no in ["http://p0inventato.example", "http://8.8.8.8:7078", "http://100.128.0.1:7078", "http://homeserver.example:7078"] {
        assert!(!make(no), "{no}");
    }
}

/// Se il primo indirizzo del nome non risponde si prova il successivo.
#[test]
fn the_next_address_is_tried_when_the_first_is_closed() {
    let closed = std::net::TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap(); // si chiude subito
    let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let good = l.local_addr().unwrap();
    let got = super::net::first_open([closed, good]).expect("il secondo risponde");
    assert_eq!(got.peer_addr().unwrap(), good);
    assert!(super::net::first_open([closed]).is_none());
}

/// Un consenso tolto mentre l'account è in chiusura arriva sulla casella prima che l'IA possa ripartire.
#[test]
fn a_consent_withdrawn_while_closing_travels_before_the_ai_restarts() {
    let n = net(|c| c.consents = true);
    n.round();
    let close = |undo: bool| run(&n.a, "sync.relay.close", json!({ "relay": n.url, "token": n.ta, "undo": undo }));
    let wait = n.dir.path().join("relay/reopening.json");
    assert!(!close(false)["closing"].is_null());
    run(&n.a, "privacy.set", json!({ "purpose": "daily", "granted": false }));
    for (c, t) in [(&n.a, &n.ta), (&n.b, &n.tb)] {
        assert_eq!(fails(c, "sync.run", json!({ "key": n.key, "token": t })).code, "relay_closing");
    }
    assert!(close(true)["closing"].is_null());
    // Lo scambio dell'altro dispositivo non basta.
    n.sync(&n.b, &n.tb);
    assert!(wait.exists());
    assert!(!crate::privacy::revoked(&n.b, "daily").unwrap());
    n.sync(&n.a, &n.ta);
    assert!(!wait.exists());
    n.sync(&n.b, &n.tb);
    assert!(crate::privacy::revoked(&n.b, "daily").unwrap());
}

#[test]
fn an_erase_everywhere_travels_through_the_relay_and_reports_it() {
    let _g = HOST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let n = net(|_| {});
    run(&n.a, "nutrition.foods.save", json!({ "name": "Mela inventata", "kcal": 50 }));
    n.round();
    run(&n.b, "system.erase_everywhere", json!({}));
    n.sync(&n.b, &n.tb);
    // Arriva, ma aspetta la persona; il suo sì dice all'app di togliere anche foto e documenti.
    assert_eq!(n.sync(&n.a, &n.ta)["erased"], false);
    assert_eq!(run(&n.a, "sync.erase.asked", json!({}))["asked"], true);
    assert_eq!(run(&n.a, "sync.erase.confirm", json!({}))["erased"], true);
    let left: i64 = n.a.query_row("SELECT COUNT(*) FROM foods WHERE name = 'Mela inventata'", [], |r| r.get(0)).unwrap();
    assert_eq!(left, 0);
    // Il giro dopo non lo ripete.
    assert_eq!(n.sync(&n.a, &n.ta)["erased"], false);
}

/// Una versione di prima si è chiusa dopo avere scritto la richiesta e prima di cancellare: il giro dopo finisce il lavoro.
#[test]
fn a_half_done_erase_is_finished_by_the_next_round() {
    let mut n = net(|_| {});
    let has = |c: &Connection, name: &str| -> bool { c.query_row("SELECT EXISTS(SELECT 1 FROM foods WHERE name = ?1)", [name], |r| r.get(0)).unwrap() };
    let erase = |c: &Connection| run(c, "sync.status", json!({}))["link"]["erase"].clone();
    run(&n.a, "nutrition.foods.save", json!({ "name": "Mela inventata", "kcal": 50 }));
    n.round();
    assert_eq!(erase(&n.a), 0);
    n.a.execute("INSERT INTO privacy_choices (purpose, granted, at, version, text_hash) VALUES (?1, 1, '2026-12-31T10:00:00', ?2, '')", (ERASE_ALL, crate::privacy::VERSION)).unwrap();
    run(&n.a, "nutrition.foods.save", json!({ "name": "Kiwi inventato", "kcal": 60 }));
    for (at, what) in [("2026-12-31T09:00:00", "prima"), ("2026-12-31T11:00:00", "dopo")] {
        n.a.execute("INSERT INTO mcp_log (at, client, command, summary) VALUES (?1, 'claude', 'system.ping', ?2)", [at, what]).unwrap();
    }
    // Con la casella spenta: si finisce e si dice lo stesso, e l'errore di rete arriva al giro dopo.
    let (h, dir) = (n.h.take().unwrap(), n.dir.path().join("relay"));
    let addr = h.addr;
    h.stop();
    let r = n.sync(&n.a, &n.ta);
    assert_eq!((&r["erased"], &r["more"]), (&json!(true), &json!(true)));
    assert!(!has(&n.a, "Mela inventata"));
    assert!(has(&n.a, "Kiwi inventato"), "ciò che è stato scritto dopo la richiesta resta");
    assert_eq!(n.a.query_row("SELECT group_concat(summary) FROM mcp_log", [], |r| r.get::<_, String>(0)).unwrap(), "dopo");
    assert_eq!(erase(&n.a), 2);
    assert_eq!(fails(&n.a, "sync.run", json!({ "key": n.key, "token": n.ta })).code, "network");
    // La casella torna: i blocchi vanno via e la richiesta parte. L'altro dispositivo aspetta la sua persona.
    let mut cfg = relay::Config::new(dir, addr);
    cfg.max_blocks = 4096;
    n.h = Some(relay::start(&cfg).unwrap());
    assert_eq!(n.sync(&n.a, &n.ta)["erased"], false);
    assert_eq!(erase(&n.a), 0);
    for _ in 0..2 {
        assert_eq!(n.sync(&n.b, &n.tb)["erased"], false);
    }
    assert!(has(&n.b, "Mela inventata"));
    assert_eq!(run(&n.b, "sync.erase.asked", json!({}))["asked"], true);
}

/// Una posizione più avanti di tutto ciò che la casella ha mai avuto non è vera: si riparte da ciò che la casella sa confermato.
#[test]
fn a_position_beyond_the_relay_does_not_hide_new_blocks() {
    let n = net(|_| {});
    n.round();
    n.b.execute("UPDATE _sync_link SET in_pos = 9000000000000", []).unwrap();
    run(&n.a, "nutrition.foods.save", json!({ "name": "Mela inventata", "kcal": 50 }));
    n.round();
    assert_eq!(digest(&n.a), digest(&n.b));
}

/// Un telefono con la data avanti di tre ore non blocca gli altri: il suo blocco si scarta, il resto viaggia nei due versi.
/// Corretta la data, anche ciò che aveva scritto allora arriva.
#[test]
fn a_refused_block_does_not_stop_the_exchange() {
    let has = |c: &Connection, name: &str| c.query_row("SELECT COUNT(*) FROM foods WHERE name = ?1", [name], |r| r.get::<_, i64>(0)).unwrap() == 1;
    let error = |c: &Connection| run(c, "sync.status", json!({}))["link"]["last_error_code"].clone();
    let food = |c: &Connection, name: &str| run(c, "nutrition.foods.save", json!({ "name": name, "kcal": 50 }));
    let ahead = 3 * 3_600_000;
    let n = net(|_| {});
    n.round();
    SKEW.with(|s| s.set(ahead));
    n.a.execute("UPDATE _sync_clock SET ms = ms + ?1", [ahead]).unwrap();
    food(&n.a, "Mela di domani");
    let gone: i64 = n.a.query_row("SELECT id FROM foods WHERE name = 'Mela di domani'", [], |r| r.get(0)).unwrap();
    food(&n.a, "Pera di domani");
    run(&n.a, "nutrition.foods.delete", json!({ "id": gone }));
    n.sync(&n.a, &n.ta);
    SKEW.with(|s| s.set(0));

    food(&n.b, "Pane di oggi");
    let r = n.sync(&n.b, &n.tb);
    assert_eq!(r["discarded"], 1);
    assert!(r["sent_blocks"].as_i64().unwrap() > 0, "da B non parte più nulla");
    // L'avviso resta, e non si rimanda tutto a ogni giro.
    let r = n.sync(&n.b, &n.tb);
    assert_eq!((&r["sent_blocks"], error(&n.b)), (&json!(0), json!("clock_drift")));

    SKEW.with(|s| s.set(ahead));
    n.sync(&n.a, &n.ta);
    assert!(has(&n.a, "Pane di oggi"));
    // La data torna giusta.
    SKEW.with(|s| s.set(0));
    n.round();
    assert!(has(&n.b, "Pera di domani") && !has(&n.b, "Mela di domani"));
    assert_eq!(digest(&n.a), digest(&n.b));
    assert!(error(&n.b).is_null());
    food(&n.a, "Uva di oggi");
    n.round();
    assert!(has(&n.b, "Uva di oggi"));
}

/// Se era indietro la data di chi riceve, corretta quella si chiede da capo ciò che si era scartato.
#[test]
fn what_was_refused_by_a_slow_clock_comes_back() {
    let n = net(|_| {});
    n.round();
    run(&n.a, "nutrition.foods.save", json!({ "name": "Mela di oggi", "kcal": 50 }));
    n.sync(&n.a, &n.ta);
    SKEW.with(|s| s.set(-86_400_000));
    assert_eq!(n.sync(&n.b, &n.tb)["discarded"], 1);
    SKEW.with(|s| s.set(0));
    n.round();
    assert_eq!(digest(&n.a), digest(&n.b));
}

/// Un blocco di una versione più nuova si aspetta, ma le modifiche di qui partono.
#[test]
fn a_newer_block_waits_and_ours_still_leave() {
    let n = net(|_| {});
    n.round();
    let key = GroupKey::parse(&n.key).unwrap();
    let group: String = n.a.query_row("SELECT group_id FROM _sync_link", [], |r| r.get(0)).unwrap();
    let pkt = json!({ "format": "wellcraft-sync", "version": 999, "device": "x", "encryption": { "alg": "none" }, "content": {} });
    let blob = seal::seal(&key, &group, 9_000, pkt.to_string().as_bytes()).unwrap();
    let url: String = n.a.query_row("SELECT relay FROM _sync_link", [], |r| r.get(0)).unwrap();
    let slot: String = n.a.query_row("SELECT slot FROM _sync_link", [], |r| r.get(0)).unwrap();
    assert_eq!(net::request(&url, "PUT", &format!("/v1/blobs/{slot}/900"), &n.ta, &blob).unwrap().status, 201);
    run(&n.b, "nutrition.foods.save", json!({ "name": "Pane di oggi", "kcal": 265 }));
    assert_eq!(dispatch(&n.b, "sync.run", &json!({ "key": n.key, "token": n.tb })).unwrap_err().code, "unsupported_version");
    n.sync(&n.a, &n.ta);
    assert_eq!(n.a.query_row("SELECT COUNT(*) FROM foods WHERE name = 'Pane di oggi'", [], |r| r.get::<_, i64>(0)).unwrap(), 1);
}

// ---------- Codice nuovo, accesso di prima, sincronizzazione ferma ----------

fn link_of(c: &Connection) -> Value {
    run(c, "sync.status", json!({}))["link"].clone()
}

impl Net {
    fn new_access(&self, more: Value) -> Value {
        let mut args = json!({ "relay": self.url, "token": self.ta, "label": "iphone" });
        args.as_object_mut().unwrap().extend(more.as_object().unwrap().clone());
        run(&self.a, "sync.relay.new_access", args)
    }
    fn places(&self) -> Vec<String> {
        self.h.as_ref().unwrap().store.devices().into_iter().map(|d| d.0).collect()
    }
    /// Ciò che fa l'app con un codice: lascia il posto di prima, se ne aveva uno, e prende quello nuovo.
    fn join(&self, c: &Connection, made: &Value) -> String {
        run(c, "sync.unlink", json!({}));
        run(c, "sync.link", json!({ "key": self.key, "group": link_of(&self.a)["group_id"], "relay": self.url, "slot": made["label"] }));
        made["token"].as_str().unwrap().to_string()
    }
}

/// Fare un codice non toglie nulla a chi è collegato: il suo accesso finisce quando il codice nuovo è stato usato. Vale con una
/// casella che sa sostituire il token e con una che non lo sa.
#[test]
fn a_new_code_keeps_the_old_access_until_it_is_used() {
    for old in [true, false] {
        net::OLD_RELAY.with(|o| o.set(old));
        let n = net(|_| {});
        n.round();
        let made = n.new_access(json!({}));
        assert_eq!(made["keeps"], true);
        // Codice fatto e non usato: il telefono di prima scambia ancora, nei due versi, anche dopo più giri del Mac.
        run(&n.b, "nutrition.foods.save", json!({ "name": "Pane inventato", "kcal": 265 }));
        n.round();
        assert_eq!(digest(&n.a), digest(&n.b));
        // Lo usa un telefono nuovo: quando il Mac lo vede, quello di prima esce.
        let c = dev();
        consent_for_tests(&c);
        let tc = n.join(&c, &made);
        n.sync(&c, &tc);
        n.sync(&n.a, &n.ta);
        assert_eq!(fails(&n.b, "sync.run", json!({ "key": n.key, "token": n.tb })).code, "relay_unauthorized");
        assert_eq!(n.places().len(), 2, "{:?}", n.places());
        assert!(link_of(&n.a)["new_access"].is_null());
        for _ in 0..3 {
            n.sync(&n.a, &n.ta);
            n.sync(&c, &tc);
        }
        assert_eq!(digest(&n.a), digest(&c));
        // E si ricomincia: un altro codice non toglie nulla nemmeno a lui.
        assert_eq!(n.new_access(json!({}))["keeps"], true);
        n.sync(&c, &tc);
    }
    net::OLD_RELAY.with(|o| o.set(false));
}

/// Con una casella non aggiornata il codice nuovo ha un posto suo, e il nome lasciato libero si riusa.
#[test]
fn an_old_relay_gives_the_new_code_its_own_place() {
    net::OLD_RELAY.with(|o| o.set(true));
    let n = net(|_| {});
    n.round();
    let made = n.new_access(json!({}));
    assert_eq!((made["label"].as_str(), made["expires"].as_bool()), (Some("iphone-2"), Some(true)));
    assert_eq!(link_of(&n.a)["new_access"]["label"], "iphone-2");
    let t = n.join(&n.b, &made);
    n.sync(&n.b, &t);
    n.sync(&n.a, &n.ta);
    assert_eq!(n.places(), ["mac", "iphone-2"]);
    assert_eq!(n.new_access(json!({}))["label"], "iphone");
    net::OLD_RELAY.with(|o| o.set(false));
}

/// Lo stesso telefono rifà il codice: i blocchi mandati dal posto di prima sono i suoi, non un avviso, e non si perde nulla.
#[test]
fn the_same_phone_can_use_the_new_code_without_a_warning() {
    net::OLD_RELAY.with(|o| o.set(true)); // ogni prova ha il suo thread
    let n = net(|_| {});
    n.round();
    let made = n.new_access(json!({}));
    run(&n.b, "nutrition.foods.save", json!({ "name": "Pane inventato", "kcal": 265 }));
    n.sync(&n.b, &n.tb);
    let t = n.join(&n.b, &made);
    let r = n.sync(&n.b, &t);
    assert_eq!(r["discarded"], 0);
    assert!(link_of(&n.b)["last_error"].is_null());
    for _ in 0..3 {
        n.sync(&n.a, &n.ta);
        n.sync(&n.b, &t);
    }
    assert_eq!(n.places(), ["mac", "iphone-2"]);
    assert_eq!(digest(&n.a), digest(&n.b));
}

/// Un codice mai usato scade: se ne va lui, non chi era collegato. Rifatto prima, vale solo l'ultimo.
#[test]
fn an_unused_code_goes_away_and_the_old_access_stays() {
    net::OLD_RELAY.with(|o| o.set(true)); // ogni prova ha il suo thread
    let n = net(|_| {});
    n.round();
    let first = n.new_access(json!({}));
    let second = n.new_access(json!({}));
    assert_eq!(n.places(), ["mac", "iphone", "iphone-2"], "un codice in attesa per volta");
    let me = |t: &Value| dispatch(&n.b, "sync.relay.me", &json!({ "relay": n.url, "token": t })).is_ok();
    assert!(!me(&first["token"]) && me(&second["token"]));
    n.sync(&n.a, &n.ta);
    assert_eq!(n.places().len(), 3, "prima di un giorno resta");
    SKEW.with(|s| s.set(25 * 3_600_000));
    n.sync(&n.a, &n.ta);
    SKEW.with(|s| s.set(0));
    assert_eq!(n.places(), ["mac", "iphone"]);
    assert!(link_of(&n.a)["new_access"].is_null());
    n.round();
    assert_eq!(digest(&n.a), digest(&n.b));
}

/// Il codice è stato usato ma il Mac non se n'è ancora accorto: farne un altro non toglie l'accesso a chi l'ha appena usato,
/// e nemmeno la scadenza.
#[test]
fn a_code_just_used_is_not_taken_for_unused() {
    net::OLD_RELAY.with(|o| o.set(true)); // ogni prova ha il suo thread
    for late in [false, true] {
        let n = net(|_| {});
        n.round();
        let made = n.new_access(json!({}));
        let t = n.join(&n.b, &made);
        n.sync(&n.b, &t);
        if late {
            SKEW.with(|s| s.set(25 * 3_600_000));
            n.sync(&n.a, &n.ta);
            SKEW.with(|s| s.set(0));
            assert_eq!(n.places(), ["mac", "iphone-2"]);
        } else {
            let again = n.new_access(json!({}));
            assert_eq!((again["label"].as_str(), again["keeps"].as_bool()), (Some("iphone"), Some(true)));
        }
        n.sync(&n.b, &t);
    }
}

/// Senza nessuno da tenere, o con un gruppo nuovo, il posto è quello di sempre e nulla resta in attesa.
#[test]
fn a_new_group_takes_the_place_at_once() {
    let n = net(|_| {});
    let made = n.new_access(json!({ "fresh": true }));
    assert_eq!((made["label"].as_str(), made["keeps"].as_bool()), (Some("iphone"), Some(false)));
    assert_eq!(n.places(), ["mac", "iphone"]);
    assert!(link_of(&n.a)["new_access"].is_null());
    assert_eq!(fails(&n.b, "sync.run", json!({ "key": n.key, "token": n.tb })).code, "relay_unauthorized");
    // Il posto dell'IA non c'entra con quello del telefono.
    run(&n.a, "sync.relay.new_access", json!({ "relay": n.url, "token": n.ta, "label": "server", "fresh": true }));
    assert_eq!(n.places(), ["mac", "iphone", "server"]);
}

/// Da quando è ferma: il primo errore, non l'ultimo. Uno scambio riuscito lo toglie.
#[test]
fn a_refused_device_knows_since_when_it_is_stopped() {
    let n = net(|_| {});
    n.round();
    assert!(link_of(&n.b)["stopped_since"].is_null());
    let bad = json!({ "key": n.key, "token": "sbagliato" });
    assert_eq!(fails(&n.b, "sync.run", bad.clone()).code, "relay_unauthorized");
    let l = link_of(&n.b);
    assert_eq!(l["last_error_code"], "relay_unauthorized");
    assert!((now_ms() - l["stopped_since"].as_i64().unwrap()).abs() < 60_000);
    n.b.execute("UPDATE settings SET value = '1000' WHERE key = 'sync.stopped_since'", []).unwrap();
    fails(&n.b, "sync.run", bad);
    assert_eq!(link_of(&n.b)["stopped_since"], 1000);
    n.sync(&n.b, &n.tb);
    let l = link_of(&n.b);
    assert!(l["stopped_since"].is_null() && l["last_error_code"].is_null());
}

/// «Da inviare» conta le voci scritte qui che partiranno: non quelle ricevute, di prova o ferme per un permesso.
#[test]
fn what_waits_to_leave_counts_only_what_will_leave() {
    let n = net(|_| {});
    run(&n.b, "nutrition.foods.save", json!({ "name": "Pane inventato", "kcal": 265 }));
    n.round();
    let out = |c: &Connection| link_of(c)["outgoing"].clone();
    assert_eq!((out(&n.a)["count"].clone(), out(&n.a)["since"].clone()), (json!(0), Value::Null), "ciò che si è ricevuto non aspetta");
    let id = run(&n.a, "nutrition.foods.save", json!({ "name": "Mela inventata", "kcal": 50 }))["id"].clone();
    run(&n.a, "nutrition.foods.save", json!({ "id": id, "name": "Mela inventata", "kcal": 51 }));
    assert_eq!(out(&n.a)["count"], 1, "due ritocchi alla stessa voce");
    assert!((now_ms() - out(&n.a)["since"].as_i64().unwrap()).abs() < 60_000);
    // Peso senza il suo permesso: lo dice `held`.
    run(&n.a, "training.body.save", json!({ "date": "2026-12-01", "kind": "weight", "value": 70, "unit": "kg" }));
    assert_eq!(out(&n.a)["count"], 1);
    let local = run(&n.a, "nutrition.foods.save", json!({ "name": "Solo qui", "kcal": 10 }))["id"].clone();
    n.a.execute("INSERT INTO _sync_local (tbl, gid) SELECT 'foods', gid FROM foods WHERE id = ?1", [local.as_i64()]).unwrap();
    assert_eq!(out(&n.a)["count"], 1);
    n.sync(&n.a, &n.ta);
    assert_eq!(out(&n.a)["count"], 0);
    // L'altro chiede di rimandare tutto: le voci vecchie non aspettano da quando sono nate.
    n.a.execute_batch("UPDATE _sync_log SET hlc = printf('%015d', 1000) || substr(hlc, 16); UPDATE _sync_link SET out_cursor = 0;").unwrap();
    assert!(out(&n.a)["count"].as_i64().unwrap() >= 1);
    assert!((now_ms() - out(&n.a)["since"].as_i64().unwrap()).abs() < 60_000);
}

/// I promemoria suonano sul computer solo se non c'è un telefono: il codice non ancora usato e l'IA non contano.
#[test]
fn reminders_ring_on_the_computer_only_without_a_phone() {
    let n = net(|_| {});
    let rings = |c: &Connection| run(c, "settings.reminders.on_computer", json!({}))["rings"].as_bool().unwrap();
    assert!(rings(&dev()), "mai collegato");
    n.sync(&n.a, &n.ta);
    assert!(rings(&n.a), "codice fatto, telefono non ancora arrivato");
    // L'IA sul server è un altro dispositivo, non un telefono.
    let ts = run(&n.a, "sync.relay.add_device", json!({ "relay": n.url, "token": n.ta, "label": "server" }))["token"].as_str().unwrap().to_string();
    let s = dev();
    consent_for_tests(&s);
    run(&s, "sync.link", json!({ "key": n.key, "group": link_of(&n.a)["group_id"], "relay": n.url, "slot": "server" }));
    n.sync(&s, &ts);
    n.sync(&n.a, &n.ta);
    assert_eq!((link_of(&n.a)["peers"][0]["slot"].as_str(), link_of(&n.a)["phone"].as_bool()), (Some("server"), Some(false)));
    assert!(rings(&n.a));
    // Il telefono arriva: basta il primo blocco.
    n.sync(&n.b, &n.tb);
    n.sync(&n.a, &n.ta);
    assert!(!rings(&n.a) && link_of(&n.a)["phone"] == true);
    // Un telefono che ha preso un posto rinnovato, o collegato con una versione che il posto non lo scriveva.
    for slot in ["'iphone-2'", "NULL"] {
        n.a.execute(&format!("UPDATE _sync_peers SET slot = {slot} WHERE slot IS NOT 'server'"), []).unwrap();
        assert!(!rings(&n.a), "{slot}");
    }
    // Il blocco dopo scrive il posto che mancava.
    run(&n.b, "nutrition.foods.save", json!({ "name": "Pera inventata", "kcal": 57 }));
    n.sync(&n.b, &n.tb);
    n.sync(&n.a, &n.ta);
    assert!(link_of(&n.a)["peers"].as_array().unwrap().iter().any(|p| p["slot"] == "iphone"));
    // In pausa è ancora collegato.
    n.a.execute("UPDATE _sync_link SET state = 'paused'", []).unwrap();
    assert!(!rings(&n.a), "in pausa");
    n.a.execute("UPDATE _sync_link SET state = 'linked'", []).unwrap();
    // Due computer e nessun telefono: suonano tutti e due, e si può dire.
    let others = |c: &Connection| run(c, "settings.reminders.on_computer", json!({}))["others"].as_bool().unwrap();
    assert!(!others(&n.a));
    n.a.execute("UPDATE _sync_peers SET slot = 'mac-2' WHERE slot = 'iphone'", []).unwrap();
    assert!(rings(&n.a) && others(&n.a));
    run(&n.a, "sync.unlink", json!({}));
    assert!(rings(&n.a) && !others(&n.a), "scollegato");
}

/// Un computer già collegato prima dell'aggiornamento: finché non sa chi c'è dall'altra parte tace, e lo chiede una volta.
#[test]
fn a_computer_linked_before_learns_who_is_on_the_other_side() {
    let n = net(|_| {});
    n.round();
    let last = AREA.migrations.last().unwrap();
    for (c, asks) in [(&n.a, 1), (&n.b, 0)] {
        c.execute_batch("ALTER TABLE _sync_peers DROP COLUMN slot; UPDATE _sync_link SET want_full = 0;").unwrap();
        c.execute_batch(last).unwrap();
        assert_eq!(c.query_row("SELECT want_full FROM _sync_link", [], |r| r.get::<_, i64>(0)).unwrap(), asks, "il telefono non chiede niente");
    }
    // Un computer che non sa nemmeno il proprio posto lo chiede lo stesso.
    let c = dev();
    c.execute_batch("ALTER TABLE _sync_peers DROP COLUMN slot; UPDATE _sync_link SET state = 'linked', slot = NULL, want_full = 0;").unwrap();
    c.execute_batch(last).unwrap();
    assert_eq!(c.query_row("SELECT want_full FROM _sync_link", [], |r| r.get::<_, i64>(0)).unwrap(), 1);
    let slot = || link_of(&n.a)["peers"][0]["slot"].clone();
    assert!(slot().is_null() && link_of(&n.a)["phone"] == true);
    n.round();
    assert_eq!(slot(), "iphone");
}
