//! «Cancella su tutti i dispositivi e sul server»: la richiesta viaggia e porta via anche ciò che chi cancella non aveva
//! mai visto; nulla di più vecchio rientra dopo. Solo dati inventati.

use super::link::{next_outgoing, receive_block, sent};
use super::seal::GroupKey;
use super::*;
use crate::{dispatch, store};

fn dev() -> Connection {
    store::open(":memory:").unwrap()
}

fn run(c: &Connection, cmd: &str, args: Value) -> Value {
    dispatch(c, cmd, &args).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message))
}

fn one(c: &Connection, sql: &str) -> i64 {
    c.query_row(sql, [], |r| r.get(0)).unwrap()
}

fn food(c: &Connection, name: &str) {
    run(c, "nutrition.foods.save", json!({ "name": name, "kcal": 50 }));
}

fn has(c: &Connection, name: &str) -> bool {
    c.query_row("SELECT EXISTS(SELECT 1 FROM foods WHERE name = ?1)", [name], |r| r.get(0)).unwrap()
}

const LIM: Limit = Limit { rows: 100, bytes: 200_000 };

fn group(names: &[&str]) -> (Vec<Connection>, GroupKey) {
    let key = GroupKey::generate().unwrap();
    let devs: Vec<Connection> = names.iter().map(|_| dev()).collect();
    for (c, slot) in devs.iter().zip(names) {
        consent_for_tests(c);
        run(c, "sync.link", json!({ "key": key.encode(), "group": "g1", "relay": "http://127.0.0.1:7077", "slot": slot }));
    }
    (devs, key)
}

/// Manda a ciascuno dei destinatari tutti i blocchi in attesa di `from`.
fn pump(from: &Connection, to: &[&Connection], key: &GroupKey) {
    while let Some(o) = next_outgoing(from, key, LIM).unwrap() {
        for t in to {
            receive_block(t, key, &o.blob, None).unwrap_or_else(|e| panic!("{} {}", e.code, e.message));
        }
        sent(from, o.n, o.cursor, o.since, o.hello).unwrap();
    }
}

/// La persona dice sì alla richiesta arrivata su questo dispositivo.
fn yes(c: &Connection) {
    assert_eq!(run(c, "sync.erase.confirm", json!({}))["erased"], true);
}

#[test]
fn erasing_everywhere_reaches_rows_the_eraser_never_saw() {
    let (d, key) = group(&["telefono", "mac", "server"]);
    let (tel, mac, srv) = (&d[0], &d[1], &d[2]);
    srv.execute("INSERT INTO settings (key, value) VALUES (?1, 'true')", [SERVER]).unwrap();
    food(tel, "Mela inventata");
    pump(tel, &[mac, srv], &key);
    // Scritta dall'IA sul server: arriva al Mac, non al telefono.
    food(srv, "Pera inventata");
    pump(srv, &[mac], &key);
    assert!(has(mac, "Pera inventata") && !has(tel, "Pera inventata"));

    // La copia di una giornata riscritta non si sincronizza, ma è diario: va via anche lei.
    mac.execute_batch("INSERT INTO diary_rewrites (date, before, after) VALUES ('2026-12-01', 'pranzo inventato', '{}')").unwrap();
    let r = run(tel, "system.erase_everywhere", json!({}));
    assert_eq!(r["erased"], true);
    assert!(!has(tel, "Mela inventata"));
    assert_eq!(run(tel, "sync.erase.asked", json!({}))["asked"], false, "chi l'ha chiesta ha già risposto");
    pump(tel, &[mac, srv], &key);
    // Il server, dove nessuno può rispondere, cancella subito; il Mac aspetta la persona.
    assert!(has(mac, "Mela inventata") && !has(srv, "Mela inventata"));
    yes(mac);
    for c in [tel, mac, srv] {
        assert!(!has(c, "Mela inventata") && !has(c, "Pera inventata"), "deve essere sparito ovunque");
        assert_eq!(one(c, "SELECT COUNT(*) FROM _sync_conflicts"), 0);
        assert_eq!(one(c, "SELECT COUNT(*) FROM diary_rewrites"), 0);
    }
    // Le prove dei consensi non elencano la richiesta.
    assert!(!run(mac, "privacy.get", json!({})).to_string().contains(ERASE_ALL));
}

#[test]
fn nothing_older_comes_back_from_an_offline_device_or_a_full_resend() {
    let (d, key) = group(&["telefono", "mac", "spento"]);
    let (tel, mac, off) = (&d[0], &d[1], &d[2]);
    food(tel, "Mela inventata");
    pump(tel, &[mac, off], &key);
    food(off, "Fico inventato"); // scritto mentre era spento, prima della cancellazione
    // Prima in tempo vuol dire un millisecondo prima: a parità di millisecondo l'ordine lo decide il dispositivo.
    std::thread::sleep(std::time::Duration::from_millis(20));
    run(tel, "system.erase_everywhere", json!({}));
    pump(tel, &[mac], &key);
    yes(mac);

    // Il dispositivo spento si riaccende e manda tutto ciò che ha, anche dall'inizio.
    off.execute("UPDATE _sync_link SET out_cursor = 0 WHERE id = 1", []).unwrap();
    pump(off, &[tel, mac], &key);
    for c in [tel, mac] {
        assert!(!has(c, "Mela inventata") && !has(c, "Fico inventato"), "una riga vecchia non rientra");
    }
    // Poi riceve la richiesta e cancella anche lui.
    tel.execute("UPDATE _sync_link SET out_cursor = 0 WHERE id = 1", []).unwrap();
    pump(tel, &[off], &key);
    yes(off);
    assert!(!has(off, "Mela inventata") && !has(off, "Fico inventato"));

    // Un «rimanda tutto» del Mac non porta indietro nulla.
    mac.execute("UPDATE _sync_link SET out_cursor = 0 WHERE id = 1", []).unwrap();
    pump(mac, &[tel, off], &key);
    assert!(!has(tel, "Mela inventata") && !has(off, "Fico inventato"));
}

#[test]
fn what_is_written_after_the_erase_travels_as_usual() {
    let (d, key) = group(&["telefono", "mac"]);
    let (tel, mac) = (&d[0], &d[1]);
    food(tel, "Mela inventata");
    pump(tel, &[mac], &key);
    run(tel, "system.erase_everywhere", json!({}));
    pump(tel, &[mac], &key);
    yes(mac);
    assert!(!has(mac, "Mela inventata"));
    // I consensi sono andati via con il resto: si ridanno, poi i dati nuovi viaggiano.
    tel.execute("INSERT INTO privacy_choices (purpose, granted, at, version, text_hash, edition) VALUES ('daily', 1, '2026-12-12T10:00:00', ?1, '', ?2)", (crate::privacy::VERSION, crate::privacy::EDITION)).unwrap();
    food(tel, "Kiwi inventato");
    pump(tel, &[mac], &key);
    assert!(has(mac, "Kiwi inventato"));
}

#[test]
fn erasing_only_here_leaves_the_others_alone_and_unlinks() {
    let (d, key) = group(&["telefono", "mac"]);
    let (tel, mac) = (&d[0], &d[1]);
    food(tel, "Mela inventata");
    pump(tel, &[mac], &key);
    run(tel, "system.reset_all", json!({}));
    run(tel, "sync.unlink", json!({}));
    assert!(!has(tel, "Mela inventata") && has(mac, "Mela inventata"));
    assert_eq!(link::load(tel).unwrap().state, "unlinked");
    // Senza collegamento non si può chiedere di cancellare ovunque.
    assert_eq!(dispatch(tel, "system.erase_everywhere", &json!({})).unwrap_err().code, "not_linked");
}

#[test]
fn device_settings_survive_an_erase_from_elsewhere() {
    let (d, key) = group(&["telefono", "server"]);
    let (tel, srv) = (&d[0], &d[1]);
    srv.execute("INSERT INTO settings (key, value) VALUES (?1, 'true')", [SERVER]).unwrap();
    run(tel, "system.erase_everywhere", json!({}));
    pump(tel, &[srv], &key);
    assert!(is_server(srv).unwrap(), "le impostazioni proprie del server restano");
    assert_eq!(link::load(srv).unwrap().state, "linked");
}

#[test]
fn a_device_that_leaves_does_not_carry_the_erase_into_a_new_group() {
    let (d, key) = group(&["telefono", "mac"]);
    let (tel, mac) = (&d[0], &d[1]);
    run(tel, "system.erase_everywhere", json!({}));
    pump(tel, &[mac], &key);
    run(mac, "sync.unlink", json!({}));
    assert_eq!(one(mac, "SELECT COUNT(*) FROM privacy_choices WHERE purpose = 'erase_all'"), 0);
    // Nuovo gruppo: i dati del nuovo compagno, scritti prima, arrivano e restano.
    let altro = dev();
    consent_for_tests(&altro);
    food(&altro, "Uva inventata");
    let k2 = GroupKey::generate().unwrap();
    mac.execute("INSERT INTO privacy_choices (purpose, granted, at, version, text_hash, edition) VALUES ('daily', 1, '2026-12-12T10:00:00', ?1, '', ?2)", (crate::privacy::VERSION, crate::privacy::EDITION)).unwrap();
    for (c, slot) in [(&altro, "altro"), (mac, "mac")] {
        run(c, "sync.link", json!({ "key": k2.encode(), "group": "g2", "relay": "http://127.0.0.1:7077", "slot": slot }));
    }
    food(mac, "Ribes inventato");
    pump(&altro, &[mac], &k2);
    pump(mac, &[&altro], &k2);
    assert!(has(mac, "Uva inventata") && has(&altro, "Ribes inventato") && has(&altro, "Uva inventata"));
}

#[test]
fn a_receiver_also_loses_its_pro_space_but_keeps_its_exit_log() {
    let (d, key) = group(&["telefono", "mac"]);
    let (tel, mac) = (&d[0], &d[1]);
    mac.execute("INSERT INTO mcp_log (at, client, command, summary) VALUES ('2026-12-12T10:00:00', 'claude', 'system.ping', 'prova')", []).unwrap();
    mac.execute("INSERT INTO pro_clients (name, created_at) VALUES ('Cliente inventato', '2026-12-12')", []).unwrap();
    let logs = one(mac, "SELECT COUNT(*) FROM mcp_log");
    assert_eq!(logs, 1);
    let pro_tables: i64 = crate::pro::LOCAL_ONLY.len() as i64;
    assert!(pro_tables > 0);
    run(tel, "system.erase_everywhere", json!({}));
    pump(tel, &[mac], &key);
    yes(mac);
    for t in crate::pro::LOCAL_ONLY {
        assert_eq!(one(mac, &format!("SELECT COUNT(*) FROM {t}")), 0, "{t}");
    }
    assert_eq!(one(mac, "SELECT COUNT(*) FROM mcp_log"), logs);
}
