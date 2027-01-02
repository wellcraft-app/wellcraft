//! Revisione di sicurezza del 26-12-2026: un pacchetto valido scritto da un dispositivo del gruppo compromesso, o rovinato
//! per errore, non apre permessi, non blocca lo scambio e non cancella senza lasciare copia. Solo dati inventati.

use super::link::next_outgoing;
use super::seal::GroupKey;
use super::*;
use crate::{dispatch, store};

const OTHER: &str = "11111111-2222-4333-8444-555555555555";

fn dev() -> Connection {
    store::open(":memory:").unwrap()
}
fn run(c: &Connection, cmd: &str, args: Value) -> Value {
    dispatch(c, cmd, &args).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message))
}
fn one(c: &Connection, sql: &str) -> i64 {
    c.query_row(sql, [], |r| r.get(0)).unwrap()
}
fn text(c: &Connection, sql: &str) -> String {
    c.query_row(sql, [], |r| r.get(0)).unwrap()
}
fn clock(ahead_ms: i64) -> String {
    format!("{:015}.{:010}.{OTHER}", now_ms() + ahead_ms, 0)
}
fn put(tbl: &str, gid: &str, hlc: &str, row: Value) -> Value {
    json!({ "tbl": tbl, "gid": gid, "op": "put", "hlc": hlc, "origin": OTHER, "row": row })
}
fn packet(changes: Vec<Value>, seen: Value) -> Value {
    json!({ "format": "wellcraft-sync", "version": FORMAT_VERSION, "device": OTHER, "created_at": "2026-12-26T10:00:00", "since": 0, "cursor": 1,
        "encryption": { "alg": "none" }, "content": { "changes": changes, "seen": seen, "conflicts": [] } })
}
fn choice(purpose: &str, granted: i64) -> Value {
    json!({ "purpose": purpose, "granted": granted, "at": "2026-12-26T10:00:00", "version": crate::privacy::VERSION, "text_hash": "", "edition": crate::privacy::EDITION })
}
fn trash(items: Value) -> Value {
    put("trash", "cestino-1", &clock(0), json!({ "cmd": "nutrition.foods.delete", "area": "nutrition", "title": "Mela", "client": "", "at": "2026-12-26T10:00:00", "content": items.to_string() }))
}
fn restore_last(c: &Connection) -> CoreResult<Value> {
    let id = one(c, "SELECT MAX(id) FROM trash");
    dispatch(c, "trash.restore", &json!({ "id": id }))
}

#[test]
fn a_forged_trash_entry_opens_no_permission_and_erases_nothing() {
    let del = |tbl: &str, gid: &str, row: Value| json!([{ "tbl": tbl, "gid": gid, "op": "del", "row": row }]);
    let a = dev();
    apply(&a, &packet(vec![trash(del("privacy_choices", "x1", choice("ai_claude", 1)))], json!({}))).unwrap();
    let _ = restore_last(&a);
    assert!(!crate::privacy::active(&a, "ai_claude").unwrap(), "consenso acceso dal cestino");

    let a = dev();
    apply(&a, &packet(vec![trash(del("settings", "settings|mcp.allow.health", json!({ "key": "mcp.allow.health", "value": "true" })))], json!({}))).unwrap();
    let _ = restore_last(&a);
    assert_eq!(one(&a, "SELECT COUNT(*) FROM settings WHERE key = 'mcp.allow.health'"), 0, "permesso dell'IA acceso dal cestino");

    let a = dev();
    run(&a, "nutrition.foods.save", json!({ "name": "Pane di prova", "kcal": 265 }));
    apply(&a, &packet(vec![trash(del("privacy_choices", "x2", choice(ERASE_ALL, 1)))], json!({}))).unwrap();
    let _ = restore_last(&a);
    apply(&a, &packet(vec![], json!({}))).unwrap();
    assert_eq!(one(&a, "SELECT COUNT(*) FROM foods WHERE name = 'Pane di prova'"), 1, "cancellato tutto dal cestino");
}

#[test]
fn a_malformed_clock_never_wins() {
    for bad in ["9.0.x".to_string(), "~".into(), "9".into(), format!("{:015}.{}.{OTHER}", now_ms(), i64::MAX), format!("+{:014}.{:010}.{OTHER}", now_ms(), 0)] {
        let a = dev();
        a.execute("INSERT INTO settings (key, value) VALUES (?1, 'true')", [SERVER]).unwrap();
        let _ = apply(&a, &packet(vec![put("privacy_choices", "x1", &bad, choice("ai_claude", 1))], json!({})));
        let _ = apply(&a, &packet(vec![put("privacy_choices", "x2", &clock(0), choice("ai_claude", 0))], json!({})));
        assert!(!crate::privacy::active(&a, "ai_claude").unwrap(), "{bad}: il no non vale più");
        // Dopo, l'orologio di qui continua a crescere.
        let (h1, h2) = (next_hlc(&a).unwrap(), next_hlc(&a).unwrap());
        assert!(h2 > h1 && h1.len() == clock(0).len(), "{bad}: {h1} {h2}");
    }
}

#[test]
fn a_malformed_clock_in_seen_hides_nothing() {
    let a = dev();
    run(&a, "nutrition.foods.save", json!({ "name": "Pane di prova", "kcal": 265 }));
    let (gid, me): (String, String) = a.query_row("SELECT gid, origin FROM foods WHERE name = 'Pane di prova'", [], |r| Ok((r.get(0)?, r.get(1)?))).unwrap();
    let del = json!({ "tbl": "foods", "gid": gid, "op": "del", "hlc": clock(60_000), "origin": OTHER });
    let _ = apply(&a, &packet(vec![del], json!({ me: "~" })));
    assert!(one(&a, "SELECT COUNT(*) FROM foods WHERE name = 'Pane di prova'") == 1 || one(&a, "SELECT COUNT(*) FROM _sync_conflicts WHERE loser_row LIKE '%Pane di prova%'") == 1);
}

#[test]
fn a_row_that_is_not_an_object_is_refused_without_a_panic() {
    let a = dev();
    a.execute_batch("INSERT INTO programs (name, created_at) VALUES ('Scheda di prova', '2026-12-01'); INSERT INTO program_days (program_id, name, position) VALUES ((SELECT MAX(id) FROM programs), 'A', 1);
        INSERT INTO program_exercises (day_id, exercise_id, position, sets, reps_min, reps_max) VALUES ((SELECT MAX(id) FROM program_days), (SELECT MIN(id) FROM exercises), 1, 3, 8, 12);").unwrap();
    let gid: String = a.query_row("SELECT gid FROM program_exercises", [], |r| r.get(0)).unwrap();
    for row in [json!("testo"), json!(3), json!([1])] {
        let mut c = put("program_exercises", &gid, &clock(60_000), row.clone());
        c["parts"] = json!({ "rest": clock(60_000), "own": clock(60_000) });
        let r = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| apply(&a, &packet(vec![c], json!({})))));
        assert!(r.is_ok(), "{row}");
        assert_eq!(one(&a, "SELECT COUNT(*) FROM program_exercises"), 1);
    }
}

#[test]
fn strangers_cannot_swell_what_this_device_sends() {
    let key = GroupKey::generate().unwrap();
    let a = dev();
    consent_for_tests(&a);
    run(&a, "sync.link", json!({ "key": key.encode(), "group": "g1", "relay": "http://127.0.0.1:7077", "slot": "a" }));
    for l in ["a", "b"] {
        let mut c = put("foods", &format!("cibo-{l}"), &clock(0), json!({ "name": format!("Cibo {l}"), "kcal": 1 }));
        c["origin"] = json!(l.repeat(3_000_000));
        let _ = apply(&a, &packet(vec![c], json!({})));
    }
    // E tante origini piccole.
    let many = (0..20_000).map(|i| { let mut c = put("foods", "cibo-c", &clock(0), json!({ "name": "Cibo c", "kcal": 1 })); c["origin"] = json!(format!("{i:08}-2222-4333-8444-555555555555")); c }).collect();
    let _ = apply(&a, &packet(many, json!({})));
    run(&a, "nutrition.foods.save", json!({ "name": "Pane di prova", "kcal": 265 }));
    let o = next_outgoing(&a, &key, Limit { rows: 100, bytes: 200_000 }).unwrap().unwrap();
    assert!(o.blob.len() < 4 << 20, "{} byte", o.blob.len());
}

/// Chi cancella dice di conoscere le versioni di qui: è uguale a una vera cancellazione fatta dalla persona sull'altro
/// dispositivo. Tenere sempre una copia riempirebbe l'elenco dei conflitti che la persona vede: è una scelta di prodotto ancora aperta.
#[test]
fn a_mass_removal_with_a_forged_history_leaves_copies() {
    let a = dev();
    for i in 0..20 {
        run(&a, "nutrition.foods.save", json!({ "name": format!("Cibo di prova {i}"), "kcal": 100 }));
    }
    let me = device_id(&a).unwrap();
    let dels = rows(&a, "SELECT gid FROM foods WHERE name LIKE 'Cibo di prova%'", []).unwrap().iter()
        .map(|r| json!({ "tbl": "foods", "gid": r["gid"], "op": "del", "hlc": clock(40 * 60_000), "origin": OTHER })).collect();
    let seen = json!({ me: clock(50 * 60_000) });
    let _ = apply(&a, &packet(dels, seen));
    let (left, kept) = (one(&a, "SELECT COUNT(*) FROM foods WHERE name LIKE 'Cibo di prova%'"), run(&a, "sync.removed.get", json!({}))["count"].as_i64().unwrap());
    assert_eq!(left + kept, 20, "rimasti {left}, conservati {kept}");
}

#[test]
fn what_stays_on_the_device_does_not_arrive_from_a_packet() {
    let a = dev();
    let _ = apply(&a, &packet(vec![put("training_state", "training_state|run_map", &clock(0), json!({ "key": "run_map", "value": "true" }))], json!({})));
    assert_eq!(run(&a, "training.run.map.get", json!({}))["enabled"], false);
    let before = one(&a, "SELECT COUNT(*) FROM exercises");
    let _ = apply(&a, &packet(vec![put("exercises", "es-1", &clock(0), json!({ "name": "Esercizio di prova", "custom": 0 }))], json!({})));
    assert_eq!(one(&a, "SELECT COUNT(*) FROM exercises"), before);
}

/// La bozza di una scheda ha nella chiave l'id di questo dispositivo: altrove sarebbe la bozza di un'altra scheda.
#[test]
fn a_program_draft_stays_on_its_device() {
    let a = dev();
    let has = |c: &Connection, k: &str| one(c, &format!("SELECT COUNT(*) FROM training_state WHERE key = '{k}'"));
    let keys = ["program.draft", "program.draft.7", "program.draft.mac.7", "program.draft.mac.elenco"];
    for k in keys {
        run(&a, "training.state.set", json!({ "key": k, "value": { "name": "Bozza inventata" } }));
    }
    run(&a, "training.state.set", json!({ "key": "progression.fill", "value": false }));
    // Una bozza registrata da una versione che la mandava ancora: non esce nemmeno lei, e toglierla non avvisa nessuno.
    let gid = "training_state|program.draft.7";
    assert_eq!(text(&a, "SELECT gid FROM training_state WHERE key = 'progression.fill'"), "training_state|progression.fill", "il gid dice la chiave");
    a.execute("UPDATE training_state SET gid = ?3, hlc = ?1, origin = ?2 WHERE key = 'program.draft.7'", (clock(0), device_id(&a).unwrap(), gid)).unwrap();
    a.execute("INSERT INTO _sync_log (tbl, gid, op, hlc, origin) VALUES ('training_state', ?1, 'put', ?2, ?3)", (gid, clock(0), device_id(&a).unwrap())).unwrap();
    let sent = run(&a, "sync.export_since", json!({ "since": 0 })).to_string();
    assert!(sent.contains("progression.fill"), "il resto parte");
    assert!(!sent.contains("program.draft"), "le bozze no");
    // In arrivo: né una bozza nuova, né la cancellazione di quella che c'è.
    let _ = apply(&a, &packet(vec![
        put("training_state", "training_state|program.draft.9", &clock(1000), json!({ "key": "program.draft.9", "value": "{}" })),
        json!({ "tbl": "training_state", "gid": gid, "op": "del", "hlc": clock(2000), "origin": OTHER }),
    ], json!({})));
    assert_eq!(has(&a, "program.draft.9"), 0);
    for k in keys {
        assert_eq!(has(&a, k), 1, "{k} resta");
    }
}

#[test]
fn waiting_changes_have_a_ceiling() {
    let a = dev();
    for k in 0..3 {
        let list = (0..1_000).map(|i| put("program_exercises", &format!("pe-{k}-{i}"), &clock(0), json!({ "day_id": "manca", "exercise_id": "cat:ex:~zzz~1", "position": 1, "note": "x".repeat(8_000) }))).collect();
        apply(&a, &packet(list, json!({}))).unwrap();
    }
    let size = one(&a, "SELECT COALESCE(SUM(length(change)), 0) FROM _sync_pending");
    assert!(size <= 16 << 20, "{size} byte in attesa");
}

#[test]
fn a_number_is_not_a_home_address() {
    for h in ["134744072", "134744072:80", "0x8080808"] {
        assert!(!super::link::near(h), "{h}");
    }
    assert!(super::link::near("homeserver:7077") && super::link::near("192.168.1.2"));
}

/// Un file importato non sceglie che cosa toglie «Annulla l'ultima importazione», e una voce illeggibile non blocca «Svuota».
#[cfg(not(feature = "store"))] // La versione pubblica scarta e non mostra Salute: la prova equivalente è in sync/tests_store.rs.
#[test]
fn an_imported_file_cannot_aim_the_undo_nor_block_the_trash() {
    let a = dev();
    store::import_all(&a, &json!({ "format": "wellcraft", "version": 1, "tables": {
        "settings": [{ "key": "import.last", "value": "{\"workouts\":[1],\"exercises\":[]}" }],
        "health_trash": [{ "id": 1, "cmd": "health.journal.delete", "area": "health", "title": "x", "client": "", "at": "2026-12-26T10:00:00", "content": "x" }] } })).unwrap();
    assert_eq!(one(&a, "SELECT COUNT(*) FROM settings WHERE key = 'import.last'"), 0);
    assert_eq!(run(&a, "trash.empty", json!({}))["deleted"], 1);
}

/// Una casella che ripete sempre lo stesso blocco non fa girare lo scambio per sempre.
#[test]
fn a_relay_that_repeats_itself_does_not_hold_us() {
    use std::io::{Read, Write};
    let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let url = format!("http://{}", l.local_addr().unwrap());
    let asked = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let n = asked.clone();
    std::thread::spawn(move || for s in l.incoming() {
        let (mut s, mut buf) = (s.unwrap(), [0u8; 4096]);
        let k = s.read(&mut buf).unwrap();
        let req = String::from_utf8_lossy(&buf[..k]).to_string();
        // Dopo venti giri smette, o la prova non finirebbe mai.
        let more = n.fetch_add(1, std::sync::atomic::Ordering::SeqCst) < 40;
        let (code, body) = if req.contains("/v1/me") { (200, json!({ "label": "a", "acked": 0, "top": 0 })) }
            else if req.contains("/v1/blobs?") { (200, json!({ "blocks": [{ "seq": 0, "slot": "b", "n": 0 }], "more": more })) }
            else { (404, json!({})) };
        let body = body.to_string();
        let _ = write!(s, "HTTP/1.1 {code} X\r\nContent-Length: {}\r\n\r\n{body}", body.len());
    });
    let (a, key) = (dev(), GroupKey::generate().unwrap());
    consent_for_tests(&a);
    run(&a, "sync.link", json!({ "key": key.encode(), "group": "g1", "relay": url, "slot": "a" }));
    let _ = dispatch(&a, "sync.run", &json!({ "key": key.encode(), "token": "t" }));
    let k = asked.load(std::sync::atomic::Ordering::SeqCst);
    assert!(k < 10, "{k} richieste");
}

/// Chi risponde al posto del server non fa scaricare parti senza fine a chi recupera la copia.
#[test]
fn a_copy_with_endless_parts_is_refused_at_once() {
    use std::io::{Read, Write};
    let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let relay = format!("http://{}", l.local_addr().unwrap());
    let asked = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let n = asked.clone();
    std::thread::spawn(move || for s in l.incoming() {
        let (mut s, mut buf) = (s.unwrap(), [0u8; 4096]);
        let _ = s.read(&mut buf).unwrap();
        // Dopo venti parti smette, o la prova non finirebbe mai.
        let k = n.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        let (code, body) = if k == 0 { (200, json!({ "gen": "0011223344556677", "parts": 1_000_000_000u64, "at": 1 }).to_string()) } else if k < 20 { (200, "x".into()) } else { (404, String::new()) };
        let _ = write!(s, "HTTP/1.1 {code} X\r\nContent-Length: {}\r\n\r\n{body}", body.len());
    });
    let made = dispatch(&dev(), "sync.copy.code", &json!({ "relay": relay })).unwrap();
    let e = dispatch(&dev(), "sync.copy.restore", &json!({ "code": made["code"] })).unwrap_err();
    assert_eq!((e.code.as_str(), asked.load(std::sync::atomic::Ordering::SeqCst)), ("bad_reply", 1));
}

/// Un'operazione che questa versione non conosce si salta: non è una cancellazione.
#[test]
fn an_unknown_operation_erases_nothing() {
    for op in [json!("merge"), json!("DEL"), json!(null), json!(3)] {
        let a = dev();
        let id = run(&a, "nutrition.foods.save", json!({ "name": "Pane di prova", "kcal": 265 }))["id"].as_i64().unwrap();
        let gid: String = a.query_row("SELECT gid FROM foods WHERE id = ?1", [id], |r| r.get(0)).unwrap();
        apply(&a, &packet(vec![json!({ "tbl": "foods", "gid": gid, "op": op, "hlc": clock(60_000), "origin": OTHER })], json!({}))).unwrap();
        assert_eq!(one(&a, "SELECT COUNT(*) FROM foods WHERE name = 'Pane di prova'"), 1, "{op}");
    }
}

/// Un file rovinato, con una tabella che non è un elenco, non svuota quella tabella.
#[test]
fn an_import_with_a_broken_table_changes_nothing() {
    for bad in [json!(null), json!("x"), json!({})] {
        let a = dev();
        run(&a, "nutrition.foods.save", json!({ "name": "Pane di prova", "kcal": 265 }));
        let r = store::import_all(&a, &json!({ "format": "wellcraft", "version": 1, "tables": { "foods": bad } }));
        assert_eq!(r.map_err(|e| e.code), Err("invalid_file".into()), "{bad}");
        assert_eq!(one(&a, "SELECT COUNT(*) FROM foods WHERE name = 'Pane di prova'"), 1);
    }
}

/// La mappa della corsa manda la zona ad Apple: la accende la persona su questo dispositivo, non un file.
#[test]
fn an_import_does_not_switch_the_run_map() {
    let map = |c: &Connection| c.query_row("SELECT value FROM training_state WHERE key = 'run_map'", [], |r| r.get::<_, String>(0)).ok();
    let set = |c: &Connection, v: &str| c.execute("INSERT INTO training_state (key, value) VALUES ('run_map', ?1)", [v]).unwrap();
    let old = dev();
    set(&old, "true");
    let dump = store::export_all(&old).unwrap();
    let a = dev();
    store::import_all(&a, &dump).unwrap();
    assert_eq!(map(&a), None);
    set(&a, "false");
    store::import_all(&a, &dump).unwrap();
    assert_eq!(map(&a).as_deref(), Some("false"));
}

/// Due programmi sullo stesso archivio (l'app e il collegamento con l'IA): ciò che uno scrive mentre l'altro ha i trigger
/// spenti aspetta o si registra. Senza, resterebbe solo qui e nessuno se ne accorgerebbe.
#[test]
fn a_write_from_another_program_is_never_left_out_of_the_log() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("prova.sqlite");
    let (a, b) = (store::open(path.to_str().unwrap()).unwrap(), store::open(path.to_str().unwrap()).unwrap());
    b.busy_timeout(std::time::Duration::ZERO).unwrap();
    let food = |n: &str| json!({ "name": n, "kcal": 100 });
    quiet(&a, || Ok(dispatch(&b, "nutrition.foods.save", &food("Durante il catalogo")).is_ok())).unwrap();
    run(&b, "nutrition.foods.save", food("Dopo"));
    assert_eq!(one(&b, "SELECT COUNT(*) FROM foods WHERE hlc IS NULL AND custom = 1"), 0);
    assert_eq!(one(&b, "SELECT COUNT(*) FROM _sync_log WHERE tbl = 'foods'"), one(&b, "SELECT COUNT(*) FROM foods WHERE name IN ('Durante il catalogo', 'Dopo')"));
    // Interrotto a metà: i trigger tornano accesi.
    let _: CoreResult<()> = quiet(&a, || Err(CoreError::arg("prova")));
    assert_eq!(one(&b, "SELECT applying FROM _sync_clock"), 0);
}

/// Un riferimento è sempre un id globale: un numero sarebbe l'id di un altro dispositivo e qui indicherebbe un'altra voce.
#[test]
fn a_reference_that_is_not_a_global_id_is_skipped() {
    let a = dev();
    let food = run(&a, "nutrition.foods.save", json!({ "name": "Pane di prova", "kcal": 265 }))["id"].clone();
    let units = one(&a, "SELECT COUNT(*) FROM food_units");
    let meal = |items: Value| put("saved_meals", "pasto-1", &clock(0), json!({ "name": "Pasto inventato", "items": items }));
    for ch in [
        put("food_units", "unita-1", &clock(0), json!({ "food_id": food, "unit": "fetta inventata", "grams": 30 })),
        meal(json!([{ "food_id": food, "grams": 10 }]).to_string().into()),
        meal(json!("[{ rotto")),
        meal(json!(7)),
    ] {
        apply(&a, &packet(vec![ch], json!({}))).unwrap();
    }
    assert_eq!((one(&a, "SELECT COUNT(*) FROM food_units"), one(&a, "SELECT COUNT(*) FROM saved_meals WHERE name = 'Pasto inventato'")), (units, 0));
}

/// Se l'annotazione che permette di annullare non si può scrivere, non resta nemmeno la modifica dell'IA.
#[test]
fn a_health_change_never_stays_without_its_entry_to_confirm() {
    let a = dev();
    a.execute_batch("CREATE TEMP TRIGGER guasto BEFORE INSERT ON main.ai_changes BEGIN SELECT RAISE(ABORT, 'guasto di prova'); END;").unwrap();
    for (cmd, args, table) in [
        ("health.journal.save", json!({ "text": "Nota inventata" }), "journal"),
        ("training.body.save", json!({ "date": "2026-12-01", "kind": "weight", "value": 70, "unit": "kg" }), "body_metrics"),
        ("nutrition.weight_goals.save", json!({ "date": "2026-12-01", "start_kg": 80, "target_kg": 75 }), "weight_goals"),
    ] {
        let n = one(&a, &format!("SELECT COUNT(*) FROM {table}"));
        assert!(undo::watched(&a, "Prova", cmd, || dispatch(&a, cmd, &args)).is_err(), "{cmd}");
        assert_eq!(one(&a, &format!("SELECT COUNT(*) FROM {table}")), n, "{cmd}");
        assert!(a.is_autocommit());
    }
}

/// Due versioni della stessa riga aspettano un genitore: resta la più recente, in qualunque ordine arrivino.
#[test]
fn an_older_version_does_not_replace_a_newer_one_that_waits() {
    for newest_first in [true, false] {
        let a = dev();
        let day = |name: &str, ahead: i64| packet(vec![put("program_days", "giorno-1", &clock(ahead), json!({ "program_id": "scheda-1", "name": name, "position": 1 }))], json!({}));
        let (old, new) = (day("Vecchio", 1_000), day("Nuovo", 60_000));
        for p in if newest_first { [&new, &old] } else { [&old, &new] } {
            assert_eq!(apply(&a, p).unwrap()["pending"], 1);
        }
        apply(&a, &packet(vec![put("programs", "scheda-1", &clock(0), json!({ "name": "Scheda di prova", "created_at": "2026-12-01" }))], json!({}))).unwrap();
        let name: String = a.query_row("SELECT name FROM program_days WHERE gid = 'giorno-1'", [], |r| r.get(0)).unwrap();
        assert_eq!(name, "Nuovo", "prima la più recente: {newest_first}");
    }
}

/// Struttura e carico di un esercizio sono due parti: cambiate su due dispositivi, si uniscono anche mentre aspettano il giorno.
#[test]
fn the_two_parts_of_an_exercise_are_both_kept_while_they_wait() {
    let export = |c: &Connection| run(c, "sync.export_since", json!({ "since": 0 }));
    for load_first in [true, false] {
        let (a, b, c) = (dev(), dev(), dev());
        run(&a, "training.programs.save", json!({ "name": "Scheda inventata", "days": [{ "name": "Uno", "exercises": [{ "exercise_id": 1, "sets": 3, "reps_min": 8, "reps_max": 10 }] }] }));
        let start = export(&a);
        apply(&b, &start).unwrap();
        b.execute("UPDATE program_exercises SET load_kg = 50", []).unwrap();
        a.execute("UPDATE program_exercises SET sets = 5", []).unwrap();
        let only = |c: &Connection| {
            let mut p = export(c);
            p["content"]["changes"].as_array_mut().unwrap().retain(|x| x["tbl"] == "program_exercises");
            p
        };
        let (sets, load) = (only(&a), only(&b));
        for p in if load_first { [&load, &sets] } else { [&sets, &load] } {
            assert_eq!(apply(&c, p).unwrap()["pending"], 1);
        }
        apply(&c, &start).unwrap();
        assert_eq!((one(&c, "SELECT sets FROM program_exercises"), one(&c, "SELECT CAST(load_kg AS INTEGER) FROM program_exercises")), (5, 50), "prima il carico: {load_first}");
    }
}

/// La connessione cade a metà di un blocco: è un errore di rete, il blocco non si scarta e non si conferma.
#[test]
fn a_reply_cut_short_is_a_network_error_and_confirms_nothing() {
    use std::io::{Read, Write};
    let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let url = format!("http://{}", l.local_addr().unwrap());
    let (a, key) = (dev(), GroupKey::generate().unwrap());
    let blob = seal::seal(&key, "g1", 0, &[b'x'; 1_000]).unwrap();
    let acks = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
    let n = acks.clone();
    std::thread::spawn(move || for s in l.incoming() {
        let (mut s, mut buf) = (s.unwrap(), [0u8; 4096]);
        let k = s.read(&mut buf).unwrap();
        let req = String::from_utf8_lossy(&buf[..k]).to_string();
        let (code, body) = if req.contains("/v1/me") { (200, json!({ "label": "a", "acked": 0, "top": 1 }).to_string().into_bytes()) }
            else if req.contains("/v1/blobs?after=0") { (200, json!({ "blocks": [{ "seq": 1, "slot": "b", "n": 0 }], "more": false }).to_string().into_bytes()) }
            else if req.contains("/v1/blobs?") { (200, json!({ "blocks": [], "more": false }).to_string().into_bytes()) }
            else if req.contains("/v1/blobs/b/0") { (200, blob.clone()) }
            else { (404, b"{}".to_vec()) };
        if req.contains("/v1/ack") {
            n.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        }
        let _ = write!(s, "HTTP/1.1 {code} X\r\nContent-Length: {}\r\n\r\n", body.len());
        let sent = if req.contains("/v1/blobs/b/0") { body.len() / 2 } else { body.len() };
        let _ = s.write_all(&body[..sent]);
    });
    consent_for_tests(&a);
    run(&a, "sync.link", json!({ "key": key.encode(), "group": "g1", "relay": url, "slot": "a" }));
    let r = dispatch(&a, "sync.run", &json!({ "key": key.encode(), "token": "t" }));
    assert_eq!(one(&a, "SELECT in_pos FROM _sync_link"), 0, "il blocco risulta ricevuto");
    assert_eq!(acks.load(std::sync::atomic::Ordering::SeqCst), 0, "confermato senza averlo letto");
    assert_eq!(r.map_err(|e| e.code), Err("network".to_string()));
}
