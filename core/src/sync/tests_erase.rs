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

/// Se qualcosa si interrompe a metà resta tutto com'era, richiesta compresa; altrimenti è tutto cancellato e la casella si svuota.
#[test]
fn an_interrupted_erase_leaves_everything_or_nothing() {
    let (d, _) = group(&["telefono", "mac"]);
    let tel = &d[0];
    food(tel, "Mela inventata");
    tel.execute("INSERT INTO mcp_log (at, client, command, summary) VALUES ('2026-12-12T10:00:00', 'claude', 'system.ping', 'prova')", []).unwrap();
    let asked = |c: &Connection| one(c, "SELECT COUNT(*) FROM privacy_choices WHERE purpose = 'erase_all'");
    let erase = |c: &Connection| one(c, "SELECT erase FROM _sync_link");
    let (given, before) = (one(tel, "SELECT COUNT(*) FROM _sync_given"), erase(tel));
    // Si ferma all'ultima scrittura: la richiesta c'è già e le righe sono già via.
    tel.execute_batch("CREATE TEMP TRIGGER ferma BEFORE UPDATE ON _sync_link WHEN NEW.erase = 2 BEGIN SELECT RAISE(ABORT, 'interrotta'); END").unwrap();
    assert!(dispatch(tel, "system.erase_everywhere", &json!({})).is_err());
    assert!(has(tel, "Mela inventata"));
    assert_eq!((asked(tel), erase(tel), one(tel, "SELECT COUNT(*) FROM mcp_log")), (0, before, 1));
    assert_eq!(one(tel, "SELECT COUNT(*) FROM _sync_given"), given);
    assert_eq!(one(tel, "SELECT erase_cut IS NULL FROM _sync_link"), 1);
    food(tel, "Fico inventato");
    assert_eq!(one(tel, "SELECT COUNT(*) FROM foods WHERE name = 'Fico inventato' AND hlc IS NOT NULL"), 1, "i trigger sono di nuovo accesi");

    tel.execute_batch("DROP TRIGGER ferma").unwrap();
    assert_eq!(run(tel, "system.erase_everywhere", json!({}))["erased"], true);
    assert!(!has(tel, "Mela inventata") && !has(tel, "Fico inventato"));
    assert_eq!((asked(tel), erase(tel), one(tel, "SELECT COUNT(*) FROM mcp_log")), (1, 2, 0));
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

/// Fra la richiesta e il sì passa del tempo: ciò che la persona scrive intanto resta, ciò che c'era prima va via comunque.
#[test]
fn what_is_written_between_the_request_and_the_answer_stays() {
    let (d, key) = group(&["telefono", "mac"]);
    let (tel, mac) = (&d[0], &d[1]);
    let later = (chrono::Local::now() + chrono::Duration::hours(1)).format("%Y-%m-%dT%H:%M:%S").to_string();
    let before = "2026-12-12T10:00:00".to_string();
    let add = |name: &str, at: &str| {
        mac.execute("INSERT INTO doc_queue (batch, area, file_path, file_type, original, title, created_at) VALUES ('b', 'training', ?1, 'pdf', ?1, ?1, ?2)", (format!("{name}.pdf"), at)).unwrap();
        mac.execute("INSERT INTO pro_clients (name, created_at) VALUES (?1, ?2)", (name, at)).unwrap();
        mac.execute("INSERT INTO pro_agenda (client_id, title, starts_at) VALUES (last_insert_rowid(), ?1, '2027-06-01T10:00:00')", [name]).unwrap();
        mac.execute("INSERT INTO pro_notes (client_id, text, created_at, replaces) VALUES ((SELECT id FROM pro_clients WHERE name = ?1), ?1, ?2, (SELECT MAX(id) FROM pro_notes))", (name, at)).unwrap();
        mac.execute("INSERT INTO health_trash (cmd, area, title, client, at, content) VALUES ('docs.delete', 'training', ?1, 'Prova', ?2, '[]')", (name, at)).unwrap();
    };
    add("prima", &before);
    let pending = |hlc: String, gid: &str| {
        let ch = json!({ "op": "put", "tbl": "recipe_items", "gid": gid, "hlc": hlc, "origin": "altro", "row": {} });
        mac.execute("INSERT INTO _sync_pending (tbl, gid, change, reason, at) VALUES ('recipe_items', ?1, ?2, 'prova', ?3)", (gid, ch.to_string(), &before)).unwrap();
        mac.execute("INSERT INTO _sync_conflicts (ckey, tbl, gid, kind, detected_at, loser_op, loser_hlc, loser_row) VALUES (?1, 'foods', ?1, 'prova', ?3, 'put', ?2, '{}')", (gid, &hlc, &before)).unwrap();
    };
    pending("000000000000001.0000000000.altro".into(), "vecchia");
    run(mac, "training.state.set", json!({ "key": "run", "value": { "start": 1000.0 } }));
    run(mac, "training.state.set", json!({ "key": "rest", "value": { "end": chrono::Utc::now().timestamp() as f64 + 7200.0, "total_s": 120 } }));
    run(tel, "system.erase_everywhere", json!({}));
    pump(tel, &[mac], &key);
    add("dopo", &later);
    pending(format!("{:015}.0000000000.altro", chrono::Utc::now().timestamp_millis() + 3_600_000), "nuova");
    food(mac, "Kiwi inventato");
    yes(mac);
    let names = |sql: &str| rows(mac, sql, []).unwrap().iter().map(|r| r["n"].as_str().unwrap_or("").to_string()).collect::<Vec<_>>();
    assert!(has(mac, "Kiwi inventato"));
    for (what, sql) in [("coda", "SELECT substr(title, 1, 4) AS n FROM doc_queue"), ("clienti", "SELECT name AS n FROM pro_clients"), ("agenda", "SELECT title AS n FROM pro_agenda"), ("note", "SELECT text AS n FROM pro_notes")] {
        assert_eq!(names(sql), ["dopo"], "{what}");
    }
    assert_eq!(names("SELECT gid AS n FROM _sync_pending"), ["nuova"]);
    assert_eq!(names("SELECT gid AS n FROM _sync_conflicts"), ["nuova"]);
    assert_eq!(names("SELECT key AS n FROM training_state WHERE key IN ('run', 'rest')"), ["rest"]);
    // Una voce del cestino non dice quando era stata scritta: va via sempre.
    assert_eq!(one(mac, "SELECT COUNT(*) FROM health_trash"), 0);
    assert_eq!(run(mac, "files.owned", json!({}))["files"], json!(["Documenti/dopo.pdf"]));
    assert_eq!(one(mac, "SELECT COUNT(*) FROM pragma_foreign_key_check"), 0);
}

/// La lettura messa in coda dopo, di un documento che va via, non ha più il suo file.
#[test]
fn a_later_reading_of_an_erased_document_goes_with_it() {
    let (d, key) = group(&["telefono", "mac"]);
    let (tel, mac) = (&d[0], &d[1]);
    let id = run(mac, "docs.save", json!({ "area": "training", "title": "Scheda inventata", "file_path": "a.pdf", "file_type": "pdf" }))["id"].clone();
    run(tel, "system.erase_everywhere", json!({}));
    pump(tel, &[mac], &key);
    run(mac, "labs.queue.add", json!({ "area": "training", "batch": "b", "doc_id": id }));
    mac.execute("UPDATE doc_queue SET created_at = '2099-01-01T00:00:00'", []).unwrap();
    yes(mac);
    assert_eq!((one(mac, "SELECT COUNT(*) FROM area_docs"), one(mac, "SELECT COUNT(*) FROM doc_queue")), (0, 0));
    assert_eq!(run(mac, "files.owned", json!({}))["files"], json!([]));
}

/// Chi cancella dal proprio dispositivo non lascia niente, nemmeno con una data sbagliata.
#[test]
fn the_eraser_itself_keeps_nothing() {
    let (d, _) = group(&["telefono", "mac"]);
    let mac = &d[1];
    mac.execute("INSERT INTO pro_clients (name, created_at) VALUES ('Cliente inventato', '2099-01-01')", []).unwrap();
    run(mac, "training.state.set", json!({ "key": "run", "value": { "start": 4e9 } }));
    run(mac, "system.erase_everywhere", json!({}));
    assert_eq!((one(mac, "SELECT COUNT(*) FROM pro_clients"), one(mac, "SELECT COUNT(*) FROM training_state WHERE key = 'run'")), (0, 0));
}
