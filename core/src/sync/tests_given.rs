//! Ciò che arriva da fuori non apre permessi e non cancella: serve il sì della persona su questo dispositivo. Chi scrive
//! ha la chiave del gruppo e può dirsi chiunque, quindi le prove valgono per un server e per un finto telefono. Solo dati inventati.

use super::link::{next_outgoing, receive_block, sent};
use super::seal::GroupKey;
use super::*;
use crate::{dispatch, store};

const LIM: Limit = Limit { rows: 100, bytes: 200_000 };
const APPLE: &str = "SELECT COUNT(*) FROM foods WHERE name = 'Mela inventata'";

fn run(c: &Connection, cmd: &str, args: Value) -> Value {
    dispatch(c, cmd, &args).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message))
}
fn one(c: &Connection, sql: &str) -> i64 {
    c.query_row(sql, [], |r| r.get(0)).unwrap()
}
/// Il telefono della persona e un altro del gruppo, che può essere il server.
fn pair(server: bool) -> (Connection, Connection, GroupKey) {
    let key = GroupKey::generate().unwrap();
    let (tel, other) = (store::open(":memory:").unwrap(), store::open(":memory:").unwrap());
    if server {
        other.execute("INSERT INTO settings (key, value) VALUES (?1, 'true')", [SERVER]).unwrap();
    }
    for (c, slot) in [(&tel, "telefono"), (&other, "altro")] {
        consent_for_tests(c);
        run(c, "sync.link", json!({ "key": key.encode(), "group": "g1", "relay": "http://127.0.0.1:7077", "slot": slot }));
    }
    run(&tel, "privacy.set", json!({ "purpose": "notice", "granted": true }));
    (tel, other, key)
}
fn pump(from: &Connection, to: &Connection, key: &GroupKey) {
    while let Some(o) = next_outgoing(from, key, LIM).unwrap() {
        receive_block(to, key, &o.blob, None).unwrap_or_else(|e| panic!("{} {}", e.code, e.message));
        sent(from, o.n, o.cursor, o.since, o.hello).unwrap();
    }
}
fn forge(c: &Connection, purpose: &str) {
    c.execute("INSERT INTO privacy_choices (purpose, granted, at, version, text_hash, edition) VALUES (?1, 1, '2026-12-26T10:00:00', ?2, '', ?3)",
        (purpose, crate::privacy::VERSION, crate::privacy::EDITION)).unwrap();
}
fn on(c: &Connection, purpose: &str) -> bool {
    crate::privacy::active(c, purpose).unwrap()
}
fn choice(c: &Connection, purpose: &str) -> Value {
    run(c, "privacy.get", json!({}))["choices"].as_array().unwrap().iter().find(|x| x["purpose"] == purpose).unwrap().clone()
}

#[test]
fn a_yes_from_outside_opens_nothing_until_the_person_confirms_here() {
    for server in [true, false] {
        let (tel, other, key) = pair(server);
        run(&tel, "training.body.save", json!({ "date": "2026-12-01", "kind": "weight", "value": 70, "unit": "kg" }));
        for p in ["server", "copy", "ai_read", "ai_write", "ai_claude"] {
            forge(&other, p);
        }
        pump(&other, &tel, &key);
        for p in ["server", "copy", "ai_read", "ai_write", "ai_claude"] {
            assert!(!on(&tel, p), "{p}: acceso da fuori");
        }
        assert!(choice(&tel, "server")["elsewhere"] == true && choice(&tel, "server")["renew"] == false);
        pump(&tel, &other, &key);
        assert_eq!(one(&other, "SELECT COUNT(*) FROM body_metrics"), 0, "il peso non è partito");
        // Confermato qui, parte.
        run(&tel, "privacy.set", json!({ "purpose": "server", "granted": true }));
        assert!(on(&tel, "server") && choice(&tel, "server")["elsewhere"] == false);
        pump(&tel, &other, &key);
        assert_eq!(one(&other, "SELECT COUNT(*) FROM body_metrics"), 1);
    }
}

/// Ciò che resta fermo dice il motivo vero, lo stesso della pagina dei permessi: sì dato solo altrove, testo cambiato, sì tolto.
#[test]
fn what_is_held_back_says_why_like_the_permissions_page() {
    let (tel, other, key) = pair(false);
    run(&tel, "training.body.save", json!({ "date": "2026-12-01", "kind": "weight", "value": 70, "unit": "kg" }));
    // (revoked, renew, elsewhere), oppure niente di fermo.
    let why = || {
        let held = run(&tel, "sync.status", json!({}))["link"]["held"].as_array().unwrap().iter().find(|h| h["purpose"] == "server").cloned();
        let page = choice(&tel, "server");
        if let Some(h) = &held {
            assert_eq!((&h["renew"], &h["elsewhere"]), (&page["renew"], &page["elsewhere"]));
        }
        held.map(|h| (h["revoked"] == true, h["renew"] == true, h["elsewhere"] == true))
    };
    assert_eq!(why(), Some((false, false, false)), "mai chiesto");
    forge(&other, "server");
    pump(&other, &tel, &key);
    assert_eq!(why(), Some((false, false, true)), "sì solo altrove");
    run(&tel, "privacy.set", json!({ "purpose": "server", "granted": true }));
    assert_eq!(why(), None);
    tel.execute("UPDATE privacy_choices SET version = 1 WHERE purpose = 'server'", []).unwrap();
    assert_eq!(why(), Some((false, true, false)), "testo cambiato");
    run(&tel, "privacy.set", json!({ "purpose": "server", "granted": false }));
    assert_eq!(why(), Some((true, false, false)), "sì tolto");
    // Tolto qui e poi acceso altrove: resta fermo, e si dice dove è acceso.
    pump(&tel, &other, &key);
    std::thread::sleep(std::time::Duration::from_millis(20));
    forge(&other, "server");
    pump(&other, &tel, &key);
    assert_eq!(why(), Some((true, false, true)), "tolto qui, acceso altrove");
}

#[test]
fn a_no_from_outside_counts_at_once_and_a_no_given_here_cannot_be_undone_from_outside() {
    let (tel, other, key) = pair(false);
    run(&tel, "privacy.set", json!({ "purpose": "ai_claude", "granted": true }));
    pump(&tel, &other, &key);
    run(&other, "privacy.set", json!({ "purpose": "ai_claude", "granted": false }));
    pump(&other, &tel, &key);
    assert!(!on(&tel, "ai_claude"), "un no vale subito");

    // Tolto qui. Da fuori si prova a cancellare il no, a riscriverlo in un sì e ad aggiungere un sì nuovo.
    run(&tel, "privacy.set", json!({ "purpose": "ai_claude", "granted": true }));
    run(&tel, "privacy.set", json!({ "purpose": "ai_claude", "granted": false }));
    pump(&tel, &other, &key);
    other.execute("UPDATE privacy_choices SET granted = 1 WHERE purpose = 'ai_claude'", []).unwrap();
    pump(&other, &tel, &key);
    assert!(!on(&tel, "ai_claude"));
    other.execute("DELETE FROM privacy_choices WHERE purpose = 'ai_claude' AND id = (SELECT MAX(id) FROM privacy_choices WHERE purpose = 'ai_claude')", []).unwrap();
    forge(&other, "ai_claude");
    pump(&other, &tel, &key);
    assert!(!on(&tel, "ai_claude"));
    assert!(crate::privacy::ai_refused(&tel, "claude").unwrap(), "il rifiuto resta");
    assert_eq!(one(&tel, "SELECT COUNT(*) FROM _sync_conflicts WHERE tbl = 'privacy_choices'"), 0);
}

#[test]
fn an_erase_from_outside_waits_for_the_person() {
    for server in [true, false] {
        let (tel, other, key) = pair(server);
        run(&tel, "nutrition.foods.save", json!({ "name": "Mela inventata", "kcal": 50 }));
        std::thread::sleep(std::time::Duration::from_millis(20));
        forge(&other, ERASE_ALL);
        pump(&other, &tel, &key);
        // Aspetta, anche se intanto arriva altro.
        forge(&other, "copy");
        pump(&other, &tel, &key);
        assert_eq!((one(&tel, APPLE), run(&tel, "sync.erase.asked", json!({}))["asked"].clone()), (1, json!(true)));
        // No: i dati restano e la stessa richiesta non torna, nemmeno rimandando tutto.
        assert_eq!(run(&tel, "sync.erase.refuse", json!({}))["erased"], false);
        other.execute("UPDATE _sync_link SET out_cursor = 0 WHERE id = 1", []).unwrap();
        pump(&other, &tel, &key);
        assert_eq!((one(&tel, APPLE), run(&tel, "sync.erase.asked", json!({}))["asked"].clone()), (1, json!(false)));
        // Una richiesta nuova, confermata: si cancella.
        forge(&other, ERASE_ALL);
        pump(&other, &tel, &key);
        assert_eq!(run(&tel, "sync.erase.confirm", json!({}))["erased"], true);
        assert_eq!((one(&tel, APPLE), run(&tel, "sync.erase.asked", json!({}))["asked"].clone()), (0, json!(false)));
    }
}

#[test]
fn choices_made_before_this_version_stay_valid_and_a_replayed_yes_does_not() {
    let (tel, other, key) = pair(false);
    run(&tel, "privacy.set", json!({ "purpose": "ai_claude", "granted": true }));
    pump(&tel, &other, &key);
    // Come un archivio di prima: la tabella è vuota e l'apertura non è ancora passata.
    tel.execute_batch("DELETE FROM _sync_given; UPDATE _sync_link SET given_ready = 0;").unwrap();
    assert!(!on(&tel, "ai_claude"));
    install(&tel).unwrap();
    assert!(on(&tel, "ai_claude") && on(&tel, "daily"));
    // Solo la prima volta: ciò che arriva dopo non si convalida riaprendo l'app.
    forge(&other, "copy");
    pump(&other, &tel, &key);
    install(&tel).unwrap();
    assert!(!on(&tel, "copy"));
    // Una riga tolta e rimandata da fuori con lo stesso id non ritrova il suo sì.
    set_applying(&tel, true).unwrap();
    tel.execute_batch("DELETE FROM privacy_choices WHERE purpose = 'ai_claude'; DELETE FROM _sync_tomb;").unwrap();
    set_applying(&tel, false).unwrap();
    other.execute("UPDATE _sync_link SET out_cursor = 0 WHERE id = 1", []).unwrap();
    pump(&other, &tel, &key);
    assert!(one(&tel, "SELECT COUNT(*) FROM privacy_choices WHERE purpose = 'ai_claude'") > 0 && !on(&tel, "ai_claude"));
}

/// Un file esportato da un altro dispositivo non accende qui la ricerca di alimenti in rete, e non la spegne.
#[test]
fn an_imported_archive_does_not_turn_on_the_online_food_search() {
    let c = store::open(":memory:").unwrap();
    let set = |v: &str| { run(&c, "settings.set", json!({ "key": "privacy.food_online", "value": v })); };
    let get = |c: &Connection| run(c, "settings.get", json!({ "key": "privacy.food_online" }))["value"].clone();
    set("true");
    let mut old = store::export_all(&c).unwrap();
    assert!(!old["tables"]["settings"].to_string().contains("food_online"));
    store::import_all(&c, &old).unwrap();
    assert_eq!(get(&c), "true", "qui resta la scelta fatta qui");
    old["tables"]["settings"].as_array_mut().unwrap().push(json!({ "key": "privacy.food_online", "value": "true" }));
    let fresh = store::open(":memory:").unwrap();
    store::import_all(&fresh, &old).unwrap();
    assert_eq!(get(&fresh), Value::Null);
}

/// Un file scritto quando la tua IA aveva tutti i permessi non li riaccende, e non toglie il blocco dell'app.
#[test]
fn an_imported_archive_keeps_the_permissions_of_this_device() {
    let c = store::open(":memory:").unwrap();
    let set = |k: &str, v: &str| { run(&c, "settings.set", json!({ "key": k, "value": v })); };
    let get = |k: &str| run(&c, "settings.get", json!({ "key": k }))["value"].clone();
    let keys = ["mcp.enabled", "mcp.allow.training", "mcp.allow.nutrition", "mcp.allow.health", "mcp.allow.health.write"];
    keys.iter().for_each(|k| set(k, "true"));
    set("privacy.lock", "false");
    set("units.weight", "lb");
    // Un'esportazione di oggi non porta i permessi; quelle di prima sì.
    let mut old = store::export_all(&c).unwrap();
    assert!(!old["tables"]["settings"].to_string().contains("mcp."));
    for k in keys.iter().chain([&"privacy.lock"]) {
        old["tables"]["settings"].as_array_mut().unwrap().push(json!({ "key": k, "value": if *k == "privacy.lock" { "false" } else { "true" } }));
    }
    keys.iter().for_each(|k| set(k, "false"));
    set("privacy.lock", "true");
    set("units.weight", "kg");
    store::import_all(&c, &old).unwrap();
    for k in keys {
        assert_eq!(get(k), "false", "{k}");
    }
    assert_eq!((get("privacy.lock"), get("units.weight")), (json!("true"), json!("lb")), "il resto si importa");
    // Su un archivio dove non sono mai stati toccati restano al valore di partenza.
    let fresh = store::open(":memory:").unwrap();
    let before = run(&fresh, "settings.get", json!({ "key": "mcp.enabled" }));
    store::import_all(&fresh, &old).unwrap();
    assert_eq!(run(&fresh, "settings.get", json!({ "key": "mcp.enabled" })), before);
}

/// Il percorso GPS viaggia con la seduta: il permesso lo dice, e chi aveva detto sì al testo di prima deve ridirlo.
#[test]
fn the_permission_names_the_gps_route_that_travels_and_is_asked_again() {
    let (tel, other, key) = pair(true);
    run(&tel, "training.activity.save", json!({ "kind": "run", "name": "Corsa inventata", "started_at": "2026-12-04T07:00:00", "duration_s": 600, "distance_m": 2000, "route": [[12.345678, 9.1], [12.345679, 9.2]] }));
    let there = "SELECT COUNT(*) FROM workouts WHERE route LIKE '%12.345678%'";
    tel.execute("UPDATE privacy_choices SET version = 6 WHERE purpose = 'daily'", []).unwrap();
    assert!(!on(&tel, "daily") && on(&tel, "notice") && choice(&tel, "daily")["renew"] == true);
    pump(&tel, &other, &key);
    assert_eq!(one(&other, there), 0, "col testo di prima non parte");
    run(&tel, "privacy.set", json!({ "purpose": "daily", "granted": true }));
    pump(&tel, &other, &key);
    assert_eq!(one(&other, there), 1);
    for (lang, word) in [("it", "percorso GPS"), ("en", "GPS route")] {
        let all = run(&tel, "privacy.get", json!({ "lang": lang }));
        assert!(all["choices"].as_array().unwrap().iter().any(|c| c["purpose"] == "daily" && c["text"].as_str().unwrap().contains(word)), "{lang}");
    }
}
