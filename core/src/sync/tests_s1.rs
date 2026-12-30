//! Prove di S1: sigillo, blocchi, punti di scambio, azzeramento e dati di prova. Solo dati inventati.

use super::link::{next_outgoing, receive_block, sent, skip_seq};
use super::seal::{self, GroupKey};
use super::*;
use crate::{dispatch, store};

fn dev() -> Connection {
    store::open(":memory:").unwrap()
}

fn run(c: &Connection, cmd: &str, args: Value) -> Value {
    dispatch(c, cmd, &args).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message))
}

fn exec(c: &Connection, sql: &str) {
    c.execute_batch(sql).unwrap();
}

fn one(c: &Connection, sql: &str) -> i64 {
    c.query_row(sql, [], |r| r.get(0)).unwrap()
}

fn same(a: &Connection, b: &Connection) {
    assert_eq!(
        run(a, "sync.digest", json!({ "full": true }))["content"],
        run(b, "sync.digest", json!({ "full": true }))["content"],
        "contenuti diversi"
    );
}

const LIM: Limit = Limit { rows: 100, bytes: 200_000 };

struct Pair {
    a: Connection,
    b: Connection,
    key: GroupKey,
    group: String,
}

fn link(c: &Connection, key: &GroupKey, group: &str, slot: &str) {
    consent_for_tests(c);
    run(c, "sync.link", json!({ "key": key.encode(), "group": group, "relay": "http://127.0.0.1:7077", "slot": slot }));
}

fn pair() -> Pair {
    let (a, b) = (dev(), dev());
    let key = GroupKey::generate().unwrap();
    link(&a, &key, "g1", "a");
    link(&b, &key, "g1", "b");
    Pair { a, b, key, group: "g1".into() }
}

/// Manda da `from` a `to` tutti i blocchi in attesa. Restituisce i blocchi (sigillati) e le righe.
fn pump_limit(from: &Connection, to: &Connection, key: &GroupKey, lim: Limit, max: usize) -> Vec<Vec<u8>> {
    let mut sent_blocks = Vec::new();
    while sent_blocks.len() < max {
        let Some(o) = next_outgoing(from, key, lim).unwrap() else { break };
        receive_block(to, key, &o.blob, Some(o.n + 1)).unwrap_or_else(|e| panic!("{} {}", e.code, e.message));
        sent(from, o.n, o.cursor, o.since, o.hello).unwrap();
        sent_blocks.push(o.blob);
    }
    sent_blocks
}

fn pump(from: &Connection, to: &Connection, key: &GroupKey) -> Vec<Vec<u8>> {
    pump_limit(from, to, key, LIM, 10_000)
}

/// Qualche giro in entrambe le direzioni, come due dispositivi che si sincronizzano a turno.
fn settle(p: &Pair) -> Vec<Vec<u8>> {
    let mut all = Vec::new();
    for _ in 0..3 {
        all.extend(pump(&p.a, &p.b, &p.key));
        all.extend(pump(&p.b, &p.a, &p.key));
    }
    all
}

fn plain_of(p: &Pair, blob: &[u8]) -> String {
    String::from_utf8(seal::open(&p.key, &p.group, blob).unwrap()).unwrap()
}

// ---------- Sigillo ----------

#[test]
fn a_sealed_block_opens_with_the_right_key_and_shows_nothing_readable() {
    let key = GroupKey::generate().unwrap();
    let plain = br#"{"tbl":"foods","name":"Mela inventata"}"#;
    let block = seal::seal(&key, "g1", 1, plain).unwrap();
    assert_eq!(seal::open(&key, "g1", &block).unwrap(), plain);
    assert!(!block.windows(5).any(|w| w == b"Mela "), "il testo non deve comparire nel blocco");
    assert!(!block.windows(3).any(|w| w == b"tbl"));
}

#[test]
fn any_altered_byte_wrong_key_or_wrong_group_is_refused() {
    let key = GroupKey::generate().unwrap();
    let block = seal::seal(&key, "g1", 7, b"contenuto di prova").unwrap();
    // ogni byte: intestazione, nonce, testo cifrato, etichetta
    for i in 0..block.len() {
        let mut bad = block.clone();
        bad[i] ^= 0x01;
        let e = seal::open(&key, "g1", &bad).expect_err(&format!("byte {i} alterato accettato"));
        assert!(["bad_block", "wrong_key", "auth_failed"].contains(&e.code.as_str()), "{}", e.code);
    }
    // troncato o allungato
    assert!(seal::open(&key, "g1", &block[..block.len() - 1]).is_err());
    let mut longer = block.clone();
    longer.push(0);
    assert!(seal::open(&key, "g1", &longer).is_err());
    // chiave sbagliata, gruppo sbagliato
    let other = GroupKey::generate().unwrap();
    assert_eq!(seal::open(&other, "g1", &block).unwrap_err().code, "wrong_key");
    assert_eq!(seal::open(&key, "g2", &block).unwrap_err().code, "auth_failed");
    assert_eq!(seal::open(&key, "g1", b"non e' un blocco").unwrap_err().code, "bad_block");
}

#[test]
fn nonces_never_repeat() {
    let key = GroupKey::generate().unwrap();
    let mut seen = HashSet::new();
    for i in 0..20_000u64 {
        let b = seal::seal(&key, "g", i, b"x").unwrap();
        assert!(seen.insert(seal::nonce_of(&b).to_vec()), "nonce ripetuto al sigillo {i}");
    }
    // anche con lo stesso contatore (archivio ripristinato da una copia) il nonce casuale differisce
    let (x, y) = (seal::seal(&key, "g", 5, b"x").unwrap(), seal::seal(&key, "g", 5, b"x").unwrap());
    assert_ne!(seal::nonce_of(&x), seal::nonce_of(&y));
    assert_ne!(x, y);
}

#[test]
fn the_sealing_counter_in_the_archive_only_goes_forward() {
    let p = pair();
    run(&p.a, "settings.set", json!({ "key": "units.weight", "value": "kg" }));
    let k = &p.key;
    let n1 = next_outgoing(&p.a, k, LIM).unwrap().unwrap();
    let n2 = next_outgoing(&p.a, k, LIM).unwrap().unwrap(); // l'invio non è stato confermato: stesso contenuto, nonce nuovo
    assert_ne!(seal::nonce_of(&n1.blob), seal::nonce_of(&n2.blob));
    assert_eq!(one(&p.a, "SELECT seal_ctr FROM _sync_link"), 2);
}

#[test]
fn the_key_is_never_stored_in_the_archive() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("a.sqlite");
    let a = store::open(path.to_str().unwrap()).unwrap();
    let b = dev();
    let key = GroupKey::generate().unwrap();
    link(&a, &key, "g1", "a");
    link(&b, &key, "g1", "b");
    run(&a, "nutrition.foods.save", json!({ "name": "Mela", "kcal": 50 }));
    let p = Pair { a, b, key, group: "g1".into() };
    settle(&p);
    drop(p.a);
    exec(&p.b, "SELECT 1");
    let enc = p.key.encode();
    let raw: Vec<u8> = ["", "-wal", "-shm"].iter().filter_map(|x| std::fs::read(format!("{}{x}", path.display())).ok()).flatten().collect();
    assert!(!raw.windows(enc.len()).any(|w| w == enc.as_bytes()), "la chiave è finita nell'archivio");
    let export = serde_json::to_string(&run(&p.b, "system.export_all", json!({}))).unwrap();
    assert!(!export.contains(&enc));
    assert!(!run(&p.b, "sync.status", json!({})).to_string().contains(&enc));
}

// ---------- Scambio fra due dispositivi ----------

#[test]
fn two_linked_devices_converge_through_sealed_blocks() {
    let p = pair();
    run(&p.b, "nutrition.foods.save", json!({ "name": "Pane", "kcal": 265 }));
    run(&p.a, "nutrition.foods.save", json!({ "name": "Mela", "kcal": 50 }));
    run(&p.a, "settings.set", json!({ "key": "units.weight", "value": "lb" }));
    let blocks = settle(&p);
    assert!(!blocks.is_empty());
    same(&p.a, &p.b);
    assert_eq!(one(&p.b, "SELECT COUNT(*) FROM foods WHERE name IN ('Pane','Mela')"), 2);
    // nessun blocco mostra nulla di leggibile
    for b in &blocks {
        assert!(!b.windows(4).any(|w| w == b"Mela" || w == b"Pane" || w == b"foods"));
    }
    // dopo l'assestamento non c'è più nulla da mandare
    assert!(next_outgoing(&p.a, &p.key, LIM).unwrap().is_none());
    assert!(next_outgoing(&p.b, &p.key, LIM).unwrap().is_none());
    // una modifica successiva viaggia da sola, senza rimandare tutto
    run(&p.a, "nutrition.foods.save", json!({ "name": "Pera", "kcal": 57 }));
    let o = next_outgoing(&p.a, &p.key, LIM).unwrap().unwrap();
    assert!(!o.hello);
    assert!(o.rows >= 1 && o.rows <= 3, "{}", o.rows);
}

#[test]
fn export_in_chunks_respects_limits_and_resumes_after_an_interruption() {
    let p = pair();
    exec(&p.a, "BEGIN");
    for i in 0..1200 {
        exec(&p.a, &format!("INSERT INTO reminders (kind, title) VALUES ('custom', 'Nota inventata numero {i}')"));
    }
    exec(&p.a, "COMMIT");
    // un blocco alla volta: ogni blocco ha al massimo 100 righe
    let first = pump_limit(&p.a, &p.b, &p.key, LIM, 1);
    assert_eq!(first.len(), 1);
    let plain: Value = serde_json::from_str(&plain_of(&p, &first[0])).unwrap();
    assert!(plain["rows"].as_i64().unwrap() <= 100 && plain["more"] == true, "{}", plain["rows"]);
    assert!(one(&p.b, "SELECT COUNT(*) FROM reminders") >= 50);
    // «interruzione»: il processo muore a metà. Si riapre lo stato dall'archivio e si continua da dove si era.
    let rest = pump_limit(&p.a, &p.b, &p.key, LIM, 5);
    assert_eq!(rest.len(), 5);
    assert!(one(&p.b, "SELECT COUNT(*) FROM reminders") >= 450);
    pump(&p.a, &p.b, &p.key);
    pump(&p.b, &p.a, &p.key);
    same(&p.a, &p.b);
    assert_eq!(one(&p.b, "SELECT COUNT(*) FROM reminders"), 1200);
    // limite in byte: blocchi piccoli anche con righe grandi
    let q = pair();
    for i in 0..30 {
        exec(&q.a, &format!("INSERT INTO reminders (kind, title) VALUES ('custom', '{}{i}')", "x".repeat(2000)));
    }
    let blocks = pump_limit(&q.a, &q.b, &q.key, Limit { rows: 1000, bytes: 10_000 }, 100);
    assert!(blocks.len() >= 5, "{}", blocks.len());
    assert!(blocks.iter().all(|b| b.len() < 30_000));
    same(&q.a, &q.b);
}

#[test]
fn a_send_that_arrived_but_was_not_confirmed_is_repeated_without_harm() {
    let p = pair();
    run(&p.a, "nutrition.foods.save", json!({ "name": "Mela", "kcal": 50 }));
    // il blocco arriva e viene applicato, ma A non lo sa (muore prima di `sent`)
    let o = next_outgoing(&p.a, &p.key, LIM).unwrap().unwrap();
    receive_block(&p.b, &p.key, &o.blob, Some(1)).unwrap();
    // riparte: stesso contenuto con nonce nuovo; la casella dice «numero occupato», si passa al successivo
    let again = next_outgoing(&p.a, &p.key, LIM).unwrap().unwrap();
    assert_eq!(again.n, o.n);
    skip_seq(&p.a, again.n).unwrap();
    let r = receive_block(&p.b, &p.key, &again.blob, Some(2)).unwrap();
    assert_eq!(r["applied"], 0);
    sent(&p.a, again.n + 1, again.cursor, again.since, again.hello).unwrap();
    settle(&p);
    same(&p.a, &p.b);
}

#[test]
fn tampered_wrong_key_and_same_device_blocks_are_refused_and_change_nothing() {
    let p = pair();
    run(&p.a, "nutrition.foods.save", json!({ "name": "Mela", "kcal": 50 }));
    let o = next_outgoing(&p.a, &p.key, LIM).unwrap().unwrap();
    let before = run(&p.b, "sync.digest", json!({}));
    let mut bad = o.blob.clone();
    let last = bad.len() - 1;
    bad[last] ^= 0xff;
    assert_eq!(receive_block(&p.b, &p.key, &bad, Some(1)).unwrap_err().code, "auth_failed");
    let other = GroupKey::generate().unwrap();
    assert_eq!(receive_block(&p.b, &other, &o.blob, Some(1)).unwrap_err().code, "wrong_key");
    assert_eq!(run(&p.b, "sync.digest", json!({})), before);
    assert_eq!(one(&p.b, "SELECT in_pos FROM _sync_link"), 0, "il punto di ripresa non avanza su un blocco rifiutato");
    // lo stesso dispositivo (archivio copiato): il blocco è sigillato bene ma viene da me
    let copy = dev();
    exec(&copy, &format!("UPDATE _sync_clock SET device = '{}'", run(&p.a, "sync.status", json!({}))["device"].as_str().unwrap()));
    link(&copy, &p.key, "g1", "c");
    assert_eq!(receive_block(&copy, &p.key, &o.blob, Some(1)).unwrap_err().code, "same_device");
    // gruppo diverso, stessa chiave
    let g = dev();
    link(&g, &p.key, "altro-gruppo", "x");
    assert_eq!(receive_block(&g, &p.key, &o.blob, Some(1)).unwrap_err().code, "auth_failed");
    // una chiave diversa non riesce nemmeno a produrre blocchi
    assert_eq!(next_outgoing(&p.a, &other, LIM).err().unwrap().code, "wrong_key");
}

#[test]
fn a_clock_too_far_ahead_is_refused_with_a_clear_message_and_nothing_is_applied() {
    let p = pair();
    run(&p.a, "nutrition.foods.save", json!({ "name": "Mela", "kcal": 50 }));
    exec(&p.a, &format!("UPDATE _sync_clock SET ms = {} + 3 * 3600 * 1000", now_sql!())); // telefono 3 ore avanti
    run(&p.a, "nutrition.foods.save", json!({ "name": "Pera", "kcal": 57 }));
    let o = next_outgoing(&p.a, &p.key, LIM).unwrap().unwrap();
    let before = run(&p.b, "sync.digest", json!({}));
    let e = receive_block(&p.b, &p.key, &o.blob, Some(1)).unwrap_err();
    assert_eq!(e.code, "clock_drift");
    assert!(e.message.contains("avanti") && e.message.contains("minuti"), "{}", e.message);
    assert_eq!(run(&p.b, "sync.digest", json!({})), before);
    // entro il limite si accetta
    let q = pair();
    exec(&q.a, &format!("UPDATE _sync_clock SET ms = {} + 20 * 60 * 1000", now_sql!()));
    run(&q.a, "nutrition.foods.save", json!({ "name": "Pera", "kcal": 57 }));
    settle(&q);
    same(&q.a, &q.b);
}

#[test]
fn paused_or_unlinked_devices_do_not_exchange() {
    let a = dev();
    let key = GroupKey::generate().unwrap();
    assert_eq!(next_outgoing(&a, &key, LIM).err().unwrap().code, "not_linked");
    link(&a, &key, "g1", "a");
    run(&a, "system.reset_all", json!({}));
    assert_eq!(run(&a, "sync.status", json!({}))["link"]["state"], "paused");
    assert_eq!(next_outgoing(&a, &key, LIM).err().unwrap().code, "paused");
    assert_eq!(run(&a, "sync.unlink", json!({}))["unlinked"], true);
    assert_eq!(run(&a, "sync.status", json!({}))["link"]["state"], "unlinked");
}

#[test]
fn pairing_code_round_trips_and_garbage_is_refused() {
    let a = dev();
    let k = run(&a, "sync.make_key", json!({}));
    let code = run(&a, "sync.pairing.make", json!({ "key": k["key"], "group": k["group"], "relay": "http://100.64.0.1:7077/", "slot": "iphone", "token": "tok" }))["code"].as_str().unwrap().to_string();
    assert!(code.starts_with("WCSYNC1."));
    let back = run(&a, "sync.pairing.parse", json!({ "code": code }));
    assert_eq!(back["key"], k["key"]);
    assert_eq!(back["relay"], "http://100.64.0.1:7077");
    assert_eq!(back["slot"], "iphone");
    for bad in ["", "ciao", "WCSYNC1.", "WCSYNC1.@@@", "WCSYNC2.e30"] {
        assert_eq!(dispatch(&a, "sync.pairing.parse", &json!({ "code": bad })).unwrap_err().code, "invalid_code", "{bad}");
    }
    assert_eq!(dispatch(&a, "sync.link", &json!({ "key": k["key"], "group": "g", "relay": "ftp://x", "slot": "a" })).unwrap_err().code, "invalid_relay");
}

/// Nome, «copia di prova» e numero di voci stanno solo nel codice. Un codice di prima si legge ancora, senza quelle voci.
#[test]
fn the_pairing_code_says_who_made_it_and_old_codes_still_work() {
    let a = dev();
    let k = run(&a, "sync.make_key", json!({}));
    let base = json!({ "key": k["key"], "group": k["group"], "relay": "http://100.64.0.1:7077", "slot": "iphone-2", "token": "tok" });
    let parse = |args: &Value| run(&a, "sync.pairing.parse", json!({ "code": run(&a, "sync.pairing.make", args.clone())["code"] }));
    let old = parse(&base);
    assert!(old["name"].is_null() && old["trial"].is_null() && old["own"].is_null());
    assert_eq!((old["slot"].as_str(), old["token"].as_str()), (Some("iphone-2"), Some("tok")));
    let mut with = base.clone();
    with["name"] = json!(format!("  Mac\ninventato {}", "x".repeat(80)));
    with["trial"] = json!(false);
    with["own"] = json!(12);
    let new = parse(&with);
    let name = new["name"].as_str().unwrap();
    assert!(name.starts_with("Mac inventato x") && name.chars().count() == 40, "{name}");
    assert_eq!((new["trial"].as_bool(), new["own"].as_i64()), (Some(false), Some(12)));
    // Ciò che legge un'app di prima è rimasto uguale.
    for f in ["key", "group", "relay", "slot", "token"] {
        assert_eq!(new[f], old[f], "{f}");
    }
    // Il nome resta finché dura il collegamento.
    let link = |name: &str| run(&a, "sync.link", json!({ "key": k["key"], "group": k["group"], "relay": base["relay"], "slot": "iphone", "peer_name": name, "peer_trial": !name.is_empty() }));
    let shown = || { let l = run(&a, "sync.status", json!({}))["link"].clone(); (l["peer_name"].as_str().map(str::to_string), l["peer_trial"] == true) };
    link("Mac inventato");
    assert_eq!(shown(), (Some("Mac inventato".to_string()), true));
    run(&a, "sync.unlink", json!({}));
    assert_eq!(shown(), (None, false));
    link("");
    assert_eq!(shown(), (None, false));
}

/// Le preferenze non sono dati della persona: contano solo nel totale.
#[test]
fn a_new_app_has_no_data_of_its_own() {
    let a = dev();
    run(&a, "settings.set", json!({ "key": "units.weight", "value": "lb" }));
    let s = run(&a, "sync.summary", json!({}));
    assert_eq!((s["own"].as_i64(), s["total"].as_i64().unwrap() > 0), (Some(0), true));
    run(&a, "nutrition.foods.save", json!({ "name": "Mela inventata", "kcal": 50 }));
    assert_eq!(run(&a, "sync.summary", json!({}))["own"], 1);
}

// ---------- Azzeramento e dati di prova ----------

fn names(c: &Connection) -> Vec<String> {
    let mut s = c.prepare("SELECT name FROM foods ORDER BY name").unwrap();
    s.query_map([], |r| r.get::<_, String>(0)).unwrap().map(Result::unwrap).collect()
}

#[test]
fn reset_leaves_no_rows_or_tombstones_pauses_and_a_relink_brings_the_data_back() {
    let p = pair();
    run(&p.a, "nutrition.foods.save", json!({ "name": "Mela", "kcal": 50 }));
    run(&p.b, "nutrition.foods.save", json!({ "name": "Pane", "kcal": 265 }));
    run(&p.b, "settings.set", json!({ "key": "units.weight", "value": "lb" }));
    settle(&p);
    same(&p.a, &p.b);
    let a_old = run(&p.a, "sync.status", json!({}))["device"].clone();

    run(&p.a, "system.reset_all", json!({}));
    let st = run(&p.a, "sync.status", json!({}));
    assert_eq!(st["link"]["state"], "paused");
    assert_eq!(st["link"]["paused_reason"], "reset");
    assert_ne!(st["device"], a_old, "id nuovo: le righe di prima non appartengono più a questo dispositivo");
    for t in ["_sync_log", "_sync_tomb", "_sync_peers", "_sync_local", "_sync_seen"] {
        assert_eq!(one(&p.a, &format!("SELECT COUNT(*) FROM {t}")), 0, "{t}");
    }
    // B non riceve nulla da A: né righe né cancellazioni
    assert!(next_outgoing(&p.a, &p.key, LIM).is_err());
    assert_eq!(names(&p.b), ["Mela", "Pane"]);

    // ricollegamento esplicito: A riceve di nuovo i dati di B, e solo quelli veri
    run(&p.a, "sync.resume", json!({ "key": p.key.encode() }));
    settle(&p);
    same(&p.a, &p.b);
    assert_eq!(names(&p.a), ["Mela", "Pane"]);
    assert_eq!(super::tests_s1::text(&p.a, "SELECT value FROM settings WHERE key = 'units.weight'"), "lb");
    // e B non ha perso nulla né ha ricevuto lapidi
    assert_eq!(one(&p.b, "SELECT COUNT(*) FROM _sync_tomb WHERE tbl = 'foods'"), 0);
}

pub(super) fn text(c: &Connection, sql: &str) -> String {
    c.query_row(sql, [], |r| r.get::<_, String>(0)).unwrap()
}

#[test]
fn demo_data_stays_on_the_device_even_when_edited_deleted_or_after_a_relink() {
    let p = pair();
    run(&p.a, "nutrition.foods.save", json!({ "name": "Mela vera", "kcal": 50 }));
    run(&p.b, "nutrition.foods.save", json!({ "name": "Pane vero", "kcal": 265 }));
    settle(&p);
    let real_b = run(&p.b, "sync.digest", json!({}));

    run(&p.a, "system.load_demo", json!({}));
    assert_eq!(run(&p.a, "sync.status", json!({}))["link"]["state"], "paused");
    assert_eq!(run(&p.a, "sync.status", json!({}))["link"]["paused_reason"], "demo");
    let demo_names: Vec<String> = names(&p.a);
    assert!(!demo_names.is_empty() && !demo_names.contains(&"Mela vera".to_string()));
    assert!(one(&p.a, "SELECT COUNT(*) FROM _sync_local") > 50, "tutte le righe di prova sono segnate");
    assert_eq!(run(&p.b, "sync.digest", json!({})), real_b, "B non cambia");

    // modifiche a mano sulle righe di prova, mentre il dispositivo è in pausa
    let free: Vec<String> = {
        let mut st = p.a.prepare("SELECT name FROM foods WHERE id NOT IN (SELECT food_id FROM diary WHERE food_id IS NOT NULL) ORDER BY id").unwrap();
        st.query_map([], |r| r.get::<_, String>(0)).unwrap().map(Result::unwrap).collect()
    };
    let used = demo_names.iter().find(|n| !free.contains(n)).cloned().unwrap_or_else(|| free[0].clone());
    let (keep, drop_) = (used, free[0].clone());
    exec(&p.a, &format!("UPDATE foods SET kcal = 999 WHERE name = '{keep}'"));
    exec(&p.a, &format!("DELETE FROM foods WHERE name = '{drop_}'"));
    // una riga vera nuova (nota) e una che dipende da una riga di prova (voce di diario su un alimento di prova)
    exec(&p.a, "INSERT INTO reminders (kind, title) VALUES ('custom', 'Nota vera scritta durante la prova')");
    let food = one(&p.a, &format!("SELECT id FROM foods WHERE name = '{keep}'"));
    exec(&p.a, &format!("INSERT INTO diary (date, meal, food_id, grams) VALUES ('2026-12-09', 'Colazione', {food}, 80)"));
    let diary_marker = one(&p.a, "SELECT COUNT(*) FROM diary");

    // ricollegamento esplicito
    run(&p.a, "sync.resume", json!({ "key": p.key.encode() }));
    // I dati di prova hanno tolto anche i consensi: su questo dispositivo il sì va ridato.
    p.a.execute("INSERT INTO privacy_choices (purpose, granted, at, version, text_hash, edition) VALUES ('daily', 1, '2026-12-26T10:00:00', ?1, '', ?2)", (crate::privacy::VERSION, crate::privacy::EDITION)).unwrap();
    let blocks = settle(&p);
    same_real(&p);

    // su B: i dati veri di entrambi e la nota vera, nessuna riga di prova, nessuna lapide di prova
    let b_foods = names(&p.b);
    assert!(b_foods.contains(&"Mela vera".to_string()) && b_foods.contains(&"Pane vero".to_string()));
    for n in &demo_names {
        assert!(!b_foods.contains(n), "riga di prova uscita: {n}");
    }
    assert_eq!(one(&p.b, "SELECT COUNT(*) FROM reminders WHERE title LIKE 'Nota vera%'"), 1);
    assert_eq!(one(&p.b, "SELECT COUNT(*) FROM diary"), 0, "la voce che dipende da una riga di prova resta dov'è");
    assert!(diary_marker >= 1);
    assert_eq!(one(&p.b, "SELECT COUNT(*) FROM _sync_tomb WHERE tbl = 'foods'"), 0, "la cancellazione di una riga di prova non esce");
    assert_eq!(one(&p.b, "SELECT COUNT(*) FROM _sync_conflicts"), 0);
    // in nessun blocco compare un nome di prova
    for b in &blocks {
        let t = plain_of(&p, b);
        for n in &demo_names {
            assert!(!t.contains(&format!("\"{n}\"")), "{n} in un blocco");
        }
    }
    // A conserva i suoi dati di prova (modificati) e ha ricevuto quelli veri
    assert!(names(&p.a).contains(&keep));
    assert_eq!(text(&p.a, "SELECT name FROM foods WHERE name = 'Mela vera'"), "Mela vera");
    assert_eq!(one(&p.a, &format!("SELECT CAST(kcal AS INTEGER) FROM foods WHERE name = '{keep}'")), 999);

    // dopo ancora: un'altra modifica a mano sulla riga di prova resta locale
    exec(&p.a, &format!("UPDATE foods SET kcal = 1 WHERE name = '{keep}'"));
    settle(&p);
    assert!(!names(&p.b).contains(&keep));
}

/// A e B hanno gli stessi dati veri: B (che non ha mai avuto prova) deve essere contenuto in A.
fn same_real(p: &Pair) {
    let ca = run(&p.a, "sync.digest", json!({ "full": true }))["content"].clone();
    let cb = run(&p.b, "sync.digest", json!({ "full": true }))["content"].clone();
    for (t, rows) in cb.as_object().unwrap() {
        if t == "gym_equipment" {
            continue; // riga di base: ogni dispositivo ha la sua disponibilità finché non la cambia
        }
        for r in rows.as_array().unwrap() {
            assert!(ca[t].as_array().map_or(false, |l| l.contains(r)), "{t}: riga di B mancante in A: {r}");
        }
    }
}

#[test]
fn a_demo_row_is_replaced_by_the_real_version_from_the_other_device_without_a_conflict() {
    let p = pair();
    run(&p.b, "settings.set", json!({ "key": "units.weight", "value": "lb" }));
    run(&p.b, "nutrition.goals.set", json!({ "date_from": "2026-12-01", "kcal": 2100, "protein": 120, "carbs": 250, "fat": 70 }));
    settle(&p);
    run(&p.a, "system.load_demo", json!({}));
    run(&p.a, "sync.resume", json!({ "key": p.key.encode() }));
    settle(&p);
    assert_eq!(text(&p.a, "SELECT value FROM settings WHERE key = 'units.weight'"), "lb");
    assert_eq!(one(&p.a, "SELECT COUNT(*) FROM _sync_conflicts"), 0, "la copia di prova non finisce nello storico");
    // la riga ora è vera: una modifica successiva viaggia
    run(&p.a, "settings.set", json!({ "key": "units.weight", "value": "kg" }));
    settle(&p);
    assert_eq!(text(&p.b, "SELECT value FROM settings WHERE key = 'units.weight'"), "kg");
}

#[test]
fn restoring_a_backup_and_importing_csv_keep_syncing() {
    let p = pair();
    // un'esportazione fatta da un terzo archivio, con un alimento inventato
    let src = dev();
    run(&src, "nutrition.foods.save", json!({ "name": "Ceci", "kcal": 120 }));
    let dump = run(&src, "system.export_all", json!({}));
    run(&p.a, "system.import_all", dump);
    settle(&p);
    assert_eq!(names(&p.b), ["Ceci"]);
    assert_eq!(run(&p.a, "sync.status", json!({}))["link"]["state"], "linked");
    // CSV degli allenamenti
    let csv = "data,esercizio,carico,unita,ripetizioni\n2026-11-02,Panca piana,60,kg,8\n";
    let applied = run(&p.a, "settings.import.csv_apply", json!({ "csv": csv }));
    assert!(applied["sets"].as_i64().unwrap_or(1) >= 1, "{applied}");
    settle(&p);
    assert!(one(&p.b, "SELECT COUNT(*) FROM workout_sets") >= 1);
    same(&p.a, &p.b);
}

