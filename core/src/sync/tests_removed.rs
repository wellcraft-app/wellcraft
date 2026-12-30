//! Voci eliminate in blocco da un altro dispositivo: copia locale, un tocco per rimetterle, 30 giorni, tre esclusioni.
//! Solo dati inventati.

use super::link::{next_outgoing, receive_block, sent};
use super::seal::GroupKey;
use super::*;
use crate::{dispatch, store};

const LIM: Limit = Limit { rows: 100, bytes: 200_000 };

fn run(c: &Connection, cmd: &str, args: Value) -> Value {
    dispatch(c, cmd, &args).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message))
}
fn one(c: &Connection, sql: &str) -> i64 {
    c.query_row(sql, [], |r| r.get(0)).unwrap_or_else(|e| panic!("{sql}: {e}"))
}
fn kept(c: &Connection) -> i64 {
    one(c, "SELECT COUNT(*) FROM _sync_removed")
}
fn count(c: &Connection) -> i64 {
    run(c, "sync.removed.get", json!({}))["count"].as_i64().unwrap()
}
/// Telefono, Mac e server dello stesso gruppo.
fn group() -> (Vec<Connection>, GroupKey) {
    let key = GroupKey::generate().unwrap();
    let d: Vec<Connection> = (0..3).map(|_| store::open(":memory:").unwrap()).collect();
    d[2].execute("INSERT INTO settings (key, value) VALUES (?1, 'true')", [SERVER]).unwrap();
    for (c, slot) in d.iter().zip(["telefono", "mac", "server"]) {
        consent_for_tests(c);
        run(c, "sync.link", json!({ "key": key.encode(), "group": "g1", "relay": "http://127.0.0.1:7077", "slot": slot }));
    }
    (d, key)
}
fn pump(from: &Connection, to: &[&Connection], key: &GroupKey) {
    while let Some(o) = next_outgoing(from, key, LIM).unwrap() {
        for t in to {
            receive_block(t, key, &o.blob, None).unwrap_or_else(|e| panic!("{} {}", e.code, e.message));
        }
        sent(from, o.n, o.cursor, o.since, o.hello).unwrap();
    }
}
fn foods(c: &Connection, n: i64) {
    for i in 0..n {
        run(c, "nutrition.foods.save", json!({ "name": format!("Cibo inventato {i:02}"), "kcal": 100 }));
    }
}
fn drop_foods(c: &Connection) {
    for r in rows(c, "SELECT id FROM foods WHERE name LIKE 'Cibo inventato%'", []).unwrap() {
        run(c, "nutrition.foods.delete", json!({ "id": r["id"] }));
    }
}
const FOODS: &str = "SELECT COUNT(*) FROM foods WHERE name LIKE 'Cibo inventato%'";

#[test]
fn twenty_removals_from_another_device_leave_one_line_that_puts_them_back_everywhere() {
    let (d, key) = group();
    let (tel, mac, srv) = (&d[0], &d[1], &d[2]);
    foods(tel, 20);
    pump(tel, &[mac, srv], &key);
    assert_eq!(count(mac), 0);
    drop_foods(tel);
    pump(tel, &[mac, srv], &key);
    assert_eq!((one(mac, FOODS), count(mac)), (0, 20));
    // Chi ha cancellato non ha nulla da rimettere, e il server dell'IA non tiene copie.
    assert_eq!((kept(tel), kept(srv)), (0, 0));

    assert_eq!(run(mac, "sync.removed.restore", json!({})), json!({ "restored": 20, "left": 0 }));
    assert_eq!((one(mac, FOODS), count(mac)), (20, 0));
    assert_eq!(one(mac, "SELECT COUNT(*) FROM _sync_removed WHERE row <> ''"), 0, "contenuto rimasto nella copia");
    pump(mac, &[tel, srv], &key);
    assert_eq!((one(tel, FOODS), one(srv, FOODS)), (20, 20));
}

#[test]
fn nineteen_removals_show_nothing_and_leave_nothing_the_day_after() {
    let (d, key) = group();
    foods(&d[0], 19);
    pump(&d[0], &[&d[1]], &key);
    drop_foods(&d[0]);
    pump(&d[0], &[&d[1]], &key);
    assert_eq!((one(&d[1], FOODS), count(&d[1])), (0, 0));
    assert_eq!(run(&d[1], "sync.removed.restore", json!({}))["restored"], 0);
    d[1].execute("UPDATE _sync_removed SET day = ?1, at = ?2", (&days_ago(1)[..10], days_ago(1))).unwrap();
    assert_eq!((count(&d[1]), kept(&d[1])), (0, 0));
}

#[test]
fn one_workout_with_many_sets_is_one_entry_and_comes_back_whole() {
    let (d, key) = group();
    let (tel, mac) = (&d[0], &d[1]);
    let ex = one(tel, "SELECT MIN(id) FROM exercises");
    let workout = |c: &Connection, i: i64, sets: i64| {
        c.execute("INSERT INTO workouts (name, started_at, status) VALUES (?1, '2026-12-01T10:00:00', 'done')", [format!("Seduta inventata {i}")]).unwrap();
        let w = c.last_insert_rowid();
        for k in 1..=sets {
            c.execute("INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, reps, load_kg, done) VALUES (?1, ?2, 1, ?3, 8, 40, 1)", (w, ex, k)).unwrap();
        }
    };
    workout(tel, 0, 25);
    pump(tel, &[mac], &key);
    tel.execute("DELETE FROM workouts", []).unwrap();
    pump(tel, &[mac], &key);
    assert_eq!((one(mac, "SELECT COUNT(*) FROM workouts"), count(mac)), (0, 0), "25 serie di una seduta sono una voce");

    // Con altre 19 sedute si arriva a 20: tornano tutte, con le loro serie.
    (1..20).for_each(|i| workout(tel, i, 2));
    pump(tel, &[mac], &key);
    tel.execute("DELETE FROM workouts", []).unwrap();
    pump(tel, &[mac], &key);
    assert_eq!(count(mac), 20);
    assert_eq!(run(mac, "sync.removed.restore", json!({}))["restored"], 20);
    assert_eq!((one(mac, "SELECT COUNT(*) FROM workouts"), one(mac, "SELECT COUNT(*) FROM workout_sets")), (20, 25 + 38));
}

#[test]
fn an_entry_that_cannot_come_back_does_not_stop_the_others() {
    let (d, key) = group();
    let (tel, mac) = (&d[0], &d[1]);
    foods(tel, 22);
    let id = one(tel, "SELECT id FROM foods WHERE name = 'Cibo inventato 00'");
    tel.execute("INSERT INTO diary (date, meal, food_id, grams) VALUES ('2026-12-01', 'Pranzo', ?1, 50)", [id]).unwrap();
    pump(tel, &[mac], &key);
    tel.execute("DELETE FROM diary", []).unwrap();
    pump(tel, &[mac], &key);
    drop_foods(tel);
    pump(tel, &[mac], &key);
    assert_eq!(count(mac), 23);
    // L'alimento della voce di diario non c'è più nemmeno nella copia.
    mac.execute("DELETE FROM _sync_removed WHERE tbl = 'foods' AND row LIKE '%Cibo inventato 00%'", []).unwrap();
    assert_eq!(run(mac, "sync.removed.restore", json!({})), json!({ "restored": 21, "left": 1 }));
    assert_eq!((one(mac, FOODS), count(mac)), (21, 1));
}

#[test]
fn a_rewritten_day_and_a_new_meal_plan_are_not_a_mass_removal() {
    let (d, key) = group();
    let (tel, mac) = (&d[0], &d[1]);
    foods(tel, 1);
    let f = one(tel, "SELECT id FROM foods WHERE name = 'Cibo inventato 00'");
    let fill = || for g in 0..25 {
        tel.execute("INSERT INTO diary (date, meal, food_id, grams) VALUES ('2026-12-01', 'Pranzo', ?1, ?2)", (f, 10 + g)).unwrap();
        tel.execute("INSERT INTO plan_items (date, meal, name, grams) VALUES ('2026-12-01', 'Pranzo', 'Riso inventato', ?1)", [g]).unwrap();
    };
    fill();
    pump(tel, &[mac], &key);
    tel.execute_batch("DELETE FROM diary; DELETE FROM plan_items;").unwrap();
    fill();
    pump(tel, &[mac], &key);
    assert_eq!((one(mac, "SELECT COUNT(*) FROM diary"), one(mac, "SELECT COUNT(*) FROM plan_items"), count(mac)), (25, 25, 0));
}

#[test]
fn the_copy_goes_away_after_thirty_days_and_never_leaves_the_device() {
    let (d, key) = group();
    let (tel, mac) = (&d[0], &d[1]);
    foods(tel, 20);
    pump(tel, &[mac], &key);
    drop_foods(tel);
    pump(tel, &[mac], &key);
    assert_eq!(count(mac), 20);
    for (what, v) in [("esportazione", run(mac, "system.export_all", json!({}))), ("pacchetto", run(mac, "sync.export_since", json!({ "since": 0 })))] {
        assert!(!v.to_string().contains("Cibo inventato"), "la copia esce con: {what}");
    }
    let age = |n: i64| mac.execute("UPDATE _sync_removed SET day = ?1, at = ?2", (&days_ago(n)[..10], days_ago(n))).unwrap();
    age(29);
    assert_eq!(count(mac), 20);
    age(31);
    // Anche senza aprire la schermata: basta riaprire l'app.
    store::migrate(mac, true).unwrap();
    assert_eq!(kept(mac), 0);
}

/// Esclusione 1: «Cancella tutto», qui o chiesto da un altro dispositivo.
#[test]
fn erase_all_leaves_no_copy_and_takes_away_the_one_there_was() {
    for everywhere in [false, true] {
        let (d, key) = group();
        let (tel, mac) = (&d[0], &d[1]);
        foods(tel, 20);
        pump(tel, &[mac], &key);
        drop_foods(tel);
        foods(tel, 25);
        pump(tel, &[mac], &key);
        assert_eq!((count(mac), one(mac, FOODS)), (20, 25));
        if everywhere {
            run(tel, "system.erase_everywhere", json!({}));
            pump(tel, &[mac], &key);
            assert_eq!(run(mac, "sync.erase.confirm", json!({}))["erased"], true);
        } else {
            run(mac, "system.reset_all", json!({}));
        }
        assert_eq!((one(mac, FOODS), kept(mac), count(mac)), (0, 0, 0), "ovunque: {everywhere}");
    }
}

/// Esclusione 2: il ritiro del consenso per Salute. Il server cancella e non tiene copie; sui dispositivi non è sparito nulla.
#[cfg(not(feature = "store"))] // con il sì dell'App Store Salute non esce
#[test]
fn withdrawing_the_health_consent_makes_no_copy() {
    let (d, key) = group();
    let (tel, mac, srv) = (&d[0], &d[1], &d[2]);
    receive_with_consent(srv).unwrap();
    for c in [tel, mac] {
        for p in ["notice", "server"] {
            run(c, "privacy.set", json!({ "purpose": p, "granted": true }));
        }
    }
    for i in 0..25 {
        run(tel, "health.journal.save", json!({ "text": format!("Nota inventata {i}"), "at": "2026-12-01T10:00:00" }));
    }
    pump(tel, &[mac, srv], &key);
    let journal = "SELECT COUNT(*) FROM journal";
    assert_eq!((one(mac, journal), one(srv, journal)), (25, 25));
    run(tel, "privacy.set", json!({ "purpose": "server", "granted": false }));
    pump(tel, &[mac, srv], &key);
    settle_with(srv, Some(&key)).unwrap();
    assert_eq!((one(tel, journal), one(mac, journal), one(srv, journal)), (25, 25, 0));
    assert_eq!((kept(tel), kept(mac), kept(srv)), (0, 0, 0));
}

/// Esclusione 3: le note eliminate per sempre.
#[test]
fn notes_erased_for_good_make_no_copy() {
    let (d, key) = group();
    let (tel, mac) = (&d[0], &d[1]);
    let ids: Vec<Value> = (0..22).map(|i| {
        let id = run(tel, "context.propose", json!({ "area": "nutrition", "kind": "preference", "title": format!("Nota inventata {i}"), "body": "corpo inventato", "preview": false }))["note"]["id"].clone();
        run(tel, "context.confirm", json!({ "id": id, "version": 1, "explicit": true }));
        id
    }).collect();
    pump(tel, &[mac], &key);
    let notes = "SELECT COUNT(*) FROM context_notes WHERE title LIKE 'Nota inventata%' AND version = 1";
    assert_eq!(one(mac, notes), 22);
    for id in ids {
        run(tel, "context.forget", json!({ "id": id, "hard": true, "explicit": true, "preview": false }));
    }
    pump(tel, &[mac], &key);
    assert_eq!((one(mac, notes), kept(mac), count(mac)), (0, 0, 0));
}
