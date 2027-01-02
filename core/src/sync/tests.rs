//! Prove della sincronizzazione: due archivi in memoria, modificati in modo diverso, convergono.
//! Solo dati inventati.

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

/// Primo valore come testo (anche numeri: 52.0 → «52.0»).
fn text(c: &Connection, sql: &str) -> String {
    c.query_row(sql, [], |r| match r.get_ref(0)? {
        rusqlite::types::ValueRef::Real(x) => Ok(format!("{x:?}")),
        rusqlite::types::ValueRef::Integer(x) => Ok(x.to_string()),
        rusqlite::types::ValueRef::Text(t) => Ok(String::from_utf8_lossy(t).into_owned()),
        _ => Ok(String::new()),
    })
    .unwrap()
}

/// Sposta in avanti l'orologio di un dispositivo: la sua prossima scrittura vince sulle altre.
fn later(c: &Connection, ms: i64) {
    exec(c, &format!("UPDATE _sync_clock SET ms = MAX(ms, {}) + {ms}", now_sql!()));
}

fn export(c: &Connection, since: i64) -> Value {
    run(c, "sync.export_since", json!({ "since": since }))
}

fn apply_to(c: &Connection, packet: &Value) -> Value {
    run(c, "sync.apply", json!({ "packet": packet }))
}

/// Scambio simultaneo: ognuno esporta prima di vedere l'altro, poi si applicano i due pacchetti.
fn swap(a: &Connection, b: &Connection) -> (Value, Value) {
    let (pa, pb) = (export(a, 0), export(b, 0));
    (apply_to(a, &pb), apply_to(b, &pa))
}

fn content_of(c: &Connection) -> Value {
    run(c, "sync.digest", json!({ "full": true }))["content"].clone()
}

fn same(a: &Connection, b: &Connection) {
    let (ca, cb) = (content_of(a), content_of(b));
    assert_eq!(ca, cb, "contenuti diversi");
    assert_eq!(run(a, "sync.digest", json!({}))["digest"], run(b, "sync.digest", json!({}))["digest"]);
}

fn conflicts(c: &Connection) -> Vec<Value> {
    run(c, "sync.conflicts.list", json!({})).as_array().unwrap().clone()
}

// ---------- Migrazione ----------

/// Archivio «della versione precedente»: senza colonne, trigger e tabelle di sincronizzazione,
/// con righe in tabelle a id, a chiave naturale e con riferimenti fra tabelle.
#[test]
fn migration_from_pre_sync_archive_keeps_everything_and_gives_global_ids() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("old.sqlite");
    let p = path.to_str().unwrap();
    {
        let c = store::open_plain(p).unwrap();
        store::migrate(&c, false).unwrap();
        assert!(c.prepare("SELECT gid FROM foods").is_err(), "l'archivio vecchio non ha gid");
        exec(
            &c,
            "INSERT INTO settings (key, value) VALUES ('units.weight', 'kg'), ('appearance.scheme', 'dark'), ('sync.base', 'x');
             INSERT INTO foods (id, name, kcal) VALUES (7, 'Mela', 52), (8, 'Pane', 265);
             INSERT INTO food_units (food_id, unit, grams) VALUES (7, 'frutto', 180);
             INSERT INTO diary (id, date, meal, food_id, grams) VALUES (3, '2026-12-01', 'Colazione', 7, 150);
             INSERT INTO exercises (id, name, short, muscle, equipment, custom) VALUES (9000, 'Il mio curl', 'MC', 'Bicipiti', 'Manubri', 1);
             INSERT INTO programs (id, name, created_at, written_by, review) VALUES (1, 'Scheda A', '2026-12-01', 'claude', 'unreviewed');
             INSERT INTO program_days (id, program_id, position, name) VALUES (1, 1, 0, 'Giorno 1');
             INSERT INTO program_exercises (id, day_id, position, exercise_id, sets, reps_min, reps_max) VALUES (1, 1, 0, 9000, 3, 8, 12);
             INSERT INTO workouts (id, program_day_id, name, started_at) VALUES (1, 1, 'Giorno 1', '2026-12-02T10:00:00');
             INSERT INTO mcp_log (at, client, command, summary) VALUES ('2026-12-01T10:00:00', 'prova', 'x', 'y');",
        );
    }
    let c = store::open(p).unwrap();
    // niente perso
    assert_eq!(one(&c, "SELECT COUNT(*) FROM foods"), 2);
    assert_eq!(one(&c, "SELECT COUNT(*) FROM program_exercises pe JOIN program_days d ON d.id = pe.day_id JOIN programs g ON g.id = d.program_id JOIN exercises e ON e.id = pe.exercise_id WHERE e.name = 'Il mio curl'"), 1);
    assert_eq!(text(&c, "SELECT review FROM programs"), "unreviewed");
    // ogni riga sincronizzabile ha id globale, orologio e dispositivo
    for t in ["foods", "food_units", "diary", "programs", "program_days", "program_exercises", "workouts"] {
        assert_eq!(one(&c, &format!("SELECT COUNT(*) FROM {t} WHERE gid IS NULL OR hlc IS NULL OR origin IS NULL")), 0, "{t}");
    }
    assert_eq!(text(&c, "SELECT gid FROM settings WHERE key = 'units.weight'"), "settings|units.weight");
    assert_eq!(text(&c, "SELECT origin FROM foods WHERE id = 7"), text(&c, "SELECT device FROM _sync_clock"));
    // le impostazioni del dispositivo e il registro MCP restano fuori; il catalogo di base ha id ma non viaggia
    let log = |t: &str| one(&c, &format!("SELECT COUNT(*) FROM _sync_log WHERE tbl = '{t}'"));
    assert_eq!(log("settings"), 1);
    assert_eq!(log("mcp_log"), 0);
    assert_eq!(log("foods"), 2);
    assert_eq!(log("exercises"), 1);
    assert!(one(&c, "SELECT COUNT(*) FROM exercises WHERE gid LIKE 'cat:ex:%'") > 100);
    // la riga si chiude: aprire di nuovo non cambia nulla
    let before = one(&c, "SELECT COUNT(*) FROM _sync_log");
    drop(c);
    let c = store::open(p).unwrap();
    assert_eq!(one(&c, "SELECT COUNT(*) FROM _sync_log"), before);
    // e da qui i comandi lasciano modifiche
    run(&c, "nutrition.foods.save", json!({ "name": "Pera", "kcal": 57 }));
    assert_eq!(one(&c, "SELECT COUNT(*) FROM _sync_log"), before + 1);
    // un archivio vecchio si sincronizza con uno nuovo
    let b = dev();
    apply_to(&b, &export(&c, 0));
    same(&b, &c);
    assert_eq!(text(&b, "SELECT name FROM exercises WHERE custom = 1"), "Il mio curl");
}

#[test]
fn every_write_leaves_a_change_and_every_delete_a_tombstone() {
    let c = dev();
    let start = one(&c, "SELECT COALESCE(MAX(seq), 0) FROM _sync_log");
    let id = run(&c, "nutrition.foods.save", json!({ "name": "Mela", "kcal": 52 }))["id"].as_i64().unwrap();
    run(&c, "settings.set", json!({ "key": "units.weight", "value": "kg" }));
    run(&c, "nutrition.diary.add", json!({ "date": "2026-12-01", "meal": "Colazione", "items": [{ "food_id": id, "grams": 100 }] }));
    assert!(one(&c, "SELECT COUNT(*) FROM _sync_log") >= start + 3);
    let diary = one(&c, "SELECT id FROM diary");
    run(&c, "nutrition.diary.delete", json!({ "id": diary }));
    assert_eq!(one(&c, "SELECT COUNT(*) FROM _sync_tomb WHERE tbl = 'diary'"), 1);
    // un orologio che non torna indietro
    let (h1, h2) = (next_hlc(&c).unwrap(), next_hlc(&c).unwrap());
    assert!(h2 > h1);
    // il pacchetto dice «del» per la riga cancellata
    let p = export(&c, start);
    let ch = p["content"]["changes"].as_array().unwrap();
    assert!(ch.iter().any(|x| x["tbl"] == "diary" && x["op"] == "del"));
    assert!(!ch.iter().any(|x| x["tbl"] == "diary" && x["op"] == "put"));
    assert_eq!(p["format"], "wellcraft-sync");
    assert_eq!(p["version"], 1);
    assert_eq!(p["encryption"]["alg"], "none");
    assert!(p["device"].is_string());
}

// ---------- Convergenza ----------

fn seed_a(a: &Connection) -> i64 {
    run(a, "settings.set", json!({ "key": "units.weight", "value": "kg" }));
    let mela = run(a, "nutrition.foods.save", json!({ "name": "Mela", "kcal": 50 }))["id"].as_i64().unwrap();
    run(a, "nutrition.diary.add", json!({ "date": "2026-12-01", "meal": "Colazione", "items": [{ "food_id": mela, "grams": 150 }] }));
    exec(
        a,
        "INSERT INTO exercises (name, short, muscle, equipment, custom) VALUES ('Il mio curl', 'MC', 'Bicipiti', 'Manubri', 1);
         INSERT INTO programs (name, created_at, written_by, review) VALUES ('Scheda A', '2026-12-01', 'claude', 'unreviewed');
         INSERT INTO program_days (program_id, position, name) VALUES ((SELECT id FROM programs), 0, 'Giorno 1');
         INSERT INTO program_exercises (day_id, position, exercise_id, sets, reps_min, reps_max)
           VALUES ((SELECT id FROM program_days), 0, (SELECT id FROM exercises WHERE name = 'Il mio curl'), 3, 8, 12);
         INSERT INTO program_exercises (day_id, position, exercise_id, sets, reps_min, reps_max)
           VALUES ((SELECT id FROM program_days), 1, (SELECT id FROM exercises WHERE custom = 0 ORDER BY id LIMIT 1), 3, 6, 8);",
    );
    mela
}

#[cfg(not(feature = "store"))] // La versione pubblica scarta e non mostra Salute: la prova equivalente è in sync/tests_store.rs.
#[test]
fn two_archives_changed_differently_converge_after_exchanging_packets() {
    let (a, b) = (dev(), dev());
    // B parte con altri dati: gli id numerici locali non coincidono con quelli di A.
    run(&b, "nutrition.foods.save", json!({ "name": "Pane", "kcal": 265 }));
    run(&b, "nutrition.foods.save", json!({ "name": "Latte", "kcal": 46 }));
    let mela = seed_a(&a);
    swap(&a, &b);
    same(&a, &b);
    // la provenienza viaggia
    assert_eq!(text(&b, "SELECT written_by || '/' || review FROM programs"), "claude/unreviewed");
    // i riferimenti si ritraducono: il programma di A funziona su B anche con id diversi
    assert_eq!(one(&b, "SELECT COUNT(*) FROM program_exercises pe JOIN exercises e ON e.id = pe.exercise_id JOIN program_days d ON d.id = pe.day_id"), 2);
    assert_eq!(text(&b, "SELECT name FROM foods f JOIN diary d ON d.food_id = f.id"), "Mela");
    assert_ne!(mela, one(&b, "SELECT id FROM foods WHERE name = 'Mela'"));

    // --- modifiche diverse, anche sulla stessa riga ---
    later(&a, 100_000); // le scritture di A battono quelle di B
    // stessa riga: l'alimento
    run(&a, "nutrition.foods.save", json!({ "id": mela, "name": "Mela", "kcal": 52 }));
    let mela_b = one(&b, "SELECT id FROM foods WHERE name = 'Mela'");
    run(&b, "nutrition.foods.save", json!({ "id": mela_b, "name": "Mela", "kcal": 55 }));
    // cancellazione contro modifica: A cancella la voce del diario, B ne cambia i grammi
    run(&a, "nutrition.diary.delete", json!({ "id": one(&a, "SELECT id FROM diary") }));
    exec(&b, "UPDATE diary SET grams = 200");
    // impostazione: A la cambia, B no; B scrive una nota di salute
    run(&a, "settings.set", json!({ "key": "units.weight", "value": "lb" }));
    exec(&b, "INSERT INTO journal (at, text) VALUES ('2026-12-02T09:00:00', 'Nota di B')");
    // B cancella il programma intero (a cascata) mentre A gli aggiunge un giorno
    exec(&b, "DELETE FROM programs");
    exec(&a, "INSERT INTO program_days (program_id, position, name) VALUES ((SELECT id FROM programs), 1, 'Giorno 2')");
    // un alimento solo di A e uno solo di B
    run(&a, "nutrition.foods.save", json!({ "name": "Pera", "kcal": 57 }));
    run(&b, "nutrition.foods.save", json!({ "name": "Riso", "kcal": 130 }));

    let (ra, rb) = swap(&a, &b);
    assert!(ra["conflicts"].as_i64().unwrap() >= 1 && rb["conflicts"].as_i64().unwrap() >= 1, "{ra} {rb}");
    // un secondo giro fa arrivare anche quel che è stato inoltrato
    swap(&a, &b);
    same(&a, &b);

    // esiti per riga
    for c in [&a, &b] {
        assert_eq!(text(c, "SELECT kcal FROM foods WHERE name = 'Mela'"), "52.0", "vince la scrittura più recente (A)");
        assert_eq!(text(c, "SELECT value FROM settings WHERE key = 'units.weight'"), "lb");
        assert_eq!(one(c, "SELECT COUNT(*) FROM journal"), 1);
        assert_eq!(one(c, "SELECT COUNT(*) FROM foods WHERE name IN ('Pane','Latte','Pera','Riso','Mela')"), 5);
        assert_eq!(one(c, "SELECT COUNT(*) FROM diary"), 0, "la cancellazione di A è più recente");
        assert_eq!(one(c, "SELECT COUNT(*) FROM programs"), 0, "il programma è stato cancellato da B");
    }
    // i conflitti stanno nello storico, con la versione perdente leggibile
    let ca = conflicts(&a);
    let cb = conflicts(&b);
    let loser55 = |l: &Vec<Value>| l.iter().any(|c| c["tbl"] == "foods" && c["loser_row"]["kcal"] == 55.0);
    assert!(loser55(&ca) && loser55(&cb), "A: {ca:?}\nB: {cb:?}");
    assert!(ca.iter().any(|c| c["tbl"] == "diary" && c["loser_row"]["grams"] == 200.0));
    // il giorno 2 creato da A e perso con il programma cancellato da B resta recuperabile
    assert!(ca.iter().chain(cb.iter()).any(|c| c["tbl"] == "program_days" && c["loser_row"]["name"] == "Giorno 2"), "A: {ca:?}\nB: {cb:?}");
}

#[test]
fn losing_version_comes_back_with_restore_and_wins_everywhere() {
    let (a, b) = (dev(), dev());
    let mela = seed_a(&a);
    swap(&a, &b);
    later(&a, 100_000);
    run(&a, "nutrition.foods.save", json!({ "id": mela, "name": "Mela", "kcal": 52 }));
    run(&b, "nutrition.foods.save", json!({ "id": one(&b, "SELECT id FROM foods"), "name": "Mela", "kcal": 55 }));
    swap(&a, &b);
    assert_eq!(text(&b, "SELECT kcal FROM foods"), "52.0");
    let lost = conflicts(&b).into_iter().find(|c| c["tbl"] == "foods").unwrap();
    assert_eq!(lost["loser_row"]["kcal"], 55.0);
    run(&b, "sync.conflicts.restore", json!({ "id": lost["id"] }));
    assert_eq!(text(&b, "SELECT kcal FROM foods"), "55.0");
    // quel che è stato sostituito resta nello storico, e il ripristino non si ripete
    assert!(conflicts(&b).iter().any(|c| c["kind"] == "replaced" && c["loser_row"]["kcal"] == 52.0));
    assert_eq!(dispatch(&b, "sync.conflicts.restore", &json!({ "id": lost["id"] })).unwrap_err().code, "already_restored");
    // ora vince in tutti e due i posti, senza nuovi conflitti
    let concurrent = |c: &Connection| conflicts(c).iter().filter(|x| x["kind"] == "concurrent").count();
    let before = concurrent(&a);
    swap(&a, &b);
    assert_eq!(text(&a, "SELECT kcal FROM foods"), "55.0");
    assert_eq!(concurrent(&a), before, "il ripristino non crea nuovi conflitti");
    // lo storico è lo stesso (il segno «ripristinata» invece resta di chi ha ripristinato)
    let all = |c: &Connection| run(c, "sync.conflicts.list", json!({ "all": true })).as_array().unwrap().len();
    assert_eq!(all(&a), all(&b));
    same(&a, &b);
}

#[test]
fn a_restored_delete_removes_the_row_and_a_deleted_row_can_be_restored() {
    let (a, b) = (dev(), dev());
    seed_a(&a);
    swap(&a, &b);
    // B cancella la voce del diario in anticipo, A la modifica dopo: la modifica vince, la cancellazione resta nello storico
    exec(&b, "DELETE FROM diary");
    later(&a, 100_000);
    exec(&a, "UPDATE diary SET grams = 300");
    swap(&a, &b);
    same(&a, &b);
    assert_eq!(text(&b, "SELECT grams FROM diary"), "300.0");
    let del = conflicts(&b).into_iter().find(|c| c["tbl"] == "diary" && c["loser_op"] == "del").expect("cancellazione nello storico");
    run(&b, "sync.conflicts.restore", json!({ "id": del["id"] }));
    assert_eq!(one(&b, "SELECT COUNT(*) FROM diary"), 0);
    swap(&a, &b);
    assert_eq!(one(&a, "SELECT COUNT(*) FROM diary"), 0);
    same(&a, &b);
    // e il contrario: la riga cancellata si ripristina da un conflitto
    let gone = conflicts(&b).into_iter().find(|c| c["kind"] == "replaced" && c["tbl"] == "diary").unwrap();
    run(&b, "sync.conflicts.restore", json!({ "id": gone["id"] }));
    assert_eq!(one(&b, "SELECT COUNT(*) FROM diary"), 1);
    swap(&a, &b);
    same(&a, &b);
    assert_eq!(one(&a, "SELECT COUNT(*) FROM diary"), 1);
}

#[test]
fn applying_the_same_packet_twice_changes_nothing() {
    let (a, b) = (dev(), dev());
    seed_a(&a);
    run(&b, "nutrition.foods.save", json!({ "name": "Latte", "kcal": 46 }));
    let p = export(&a, 0);
    let first = apply_to(&b, &p);
    assert!(first["applied"].as_i64().unwrap() > 5);
    let (digest, cursor, conf) = (run(&b, "sync.digest", json!({}))["digest"].clone(), one(&b, "SELECT MAX(seq) FROM _sync_log"), conflicts(&b).len());
    let rows_before = content_of(&b);
    let second = apply_to(&b, &p);
    assert_eq!(second["applied"], 0, "{second}");
    assert_eq!(second["conflicts"], 0);
    assert_eq!(run(&b, "sync.digest", json!({}))["digest"], digest);
    assert_eq!(content_of(&b), rows_before);
    assert_eq!(one(&b, "SELECT MAX(seq) FROM _sync_log"), cursor, "nemmeno il registro cresce");
    assert_eq!(conflicts(&b).len(), conf);
    // vale anche dopo uno scambio con conflitti
    let (a2, b2) = (dev(), dev());
    let m = seed_a(&a2);
    swap(&a2, &b2);
    later(&a2, 100_000);
    run(&a2, "nutrition.foods.save", json!({ "id": m, "name": "Mela", "kcal": 52 }));
    run(&b2, "nutrition.foods.save", json!({ "id": one(&b2, "SELECT id FROM foods"), "name": "Mela", "kcal": 55 }));
    let (pa, pb) = (export(&a2, 0), export(&b2, 0));
    apply_to(&a2, &pb);
    apply_to(&b2, &pa);
    let (n_a, n_b) = (conflicts(&a2).len(), conflicts(&b2).len());
    let (d_a, d_b) = (run(&a2, "sync.digest", json!({}))["digest"].clone(), run(&b2, "sync.digest", json!({}))["digest"].clone());
    let (r_a, r_b) = (apply_to(&a2, &pb), apply_to(&b2, &pa));
    assert_eq!((r_a["applied"].as_i64(), r_b["applied"].as_i64()), (Some(0), Some(0)));
    assert_eq!((conflicts(&a2).len(), conflicts(&b2).len()), (n_a, n_b));
    assert_eq!((run(&a2, "sync.digest", json!({}))["digest"].clone(), run(&b2, "sync.digest", json!({}))["digest"].clone()), (d_a, d_b));
}

#[test]
fn incremental_export_carries_only_what_changed_since() {
    let (a, b) = (dev(), dev());
    seed_a(&a);
    let p1 = export(&a, 0);
    apply_to(&b, &p1);
    let cursor = p1["cursor"].as_i64().unwrap();
    run(&a, "nutrition.foods.save", json!({ "name": "Pera", "kcal": 57 }));
    let p2 = export(&a, cursor);
    assert_eq!(p2["content"]["changes"].as_array().unwrap().len(), 1);
    apply_to(&b, &p2);
    same(&a, &b);
    assert_eq!(export(&a, p2["cursor"].as_i64().unwrap())["content"]["changes"].as_array().unwrap().len(), 0);
}

#[test]
fn read_only_catalogs_do_not_travel_but_own_and_adopted_entries_do() {
    let (a, b) = (dev(), dev());
    assert!(one(&a, "SELECT COUNT(*) FROM exercises WHERE custom = 0") > 100);
    run(&a, "training.exercises.save", json!({ "name": "Il mio curl", "short": "MC", "muscle": "Bicipiti", "equipment": "Manubri" }));
    // un alimento adottato dal catalogo è una copia che appartiene alla persona: viaggia
    exec(&a, "INSERT INTO foods (name, kcal, source, custom) VALUES ('Banana', 89, 'USDA FoodData Central (CC0)', 0)");
    let p = export(&a, 0);
    let ch = p["content"]["changes"].as_array().unwrap();
    assert_eq!(ch.iter().filter(|c| c["tbl"] == "exercises").count(), 1);
    assert_eq!(ch.iter().filter(|c| c["tbl"] == "foods").count(), 1);
    assert!(!ch.iter().any(|c| c["tbl"] == "mcp_log"));
    apply_to(&b, &p);
    assert_eq!(one(&b, "SELECT COUNT(*) FROM exercises WHERE custom = 1"), 1);
    // il catalogo di base ha lo stesso id globale ovunque
    assert_eq!(text(&a, "SELECT gid FROM exercises WHERE custom = 0 ORDER BY gid LIMIT 1"), text(&b, "SELECT gid FROM exercises WHERE custom = 0 ORDER BY gid LIMIT 1"));
    same(&a, &b);
}

#[test]
fn device_settings_stay_on_the_device() {
    let (a, b) = (dev(), dev());
    run(&a, "settings.set", json!({ "key": "mcp.enabled", "value": "true" }));
    run(&a, "settings.set", json!({ "key": "appearance.scheme", "value": "dark" }));
    run(&a, "settings.set", json!({ "key": "units.distance", "value": "mi" }));
    apply_to(&b, &export(&a, 0));
    assert_eq!(one(&b, "SELECT COUNT(*) FROM settings"), 1);
    assert_eq!(text(&b, "SELECT key FROM settings"), "units.distance");
}

/// «Cerca alimenti online» vale solo sul dispositivo dove è stato acceso. Non parte, nemmeno se una versione di prima
/// l'aveva già messo nel registro; se arriva da una versione di prima si ignora, acceso o cancellato che sia.
#[test]
fn the_online_food_search_stays_where_it_was_turned_on() {
    let key = "privacy.food_online";
    let (a, b) = (dev(), dev());
    for k in [key, "privacy.food_online_told", "units.distance"] {
        run(&a, "settings.set", json!({ "key": k, "value": if k == "units.distance" { "mi" } else { "true" } }));
    }
    let good = export(&a, 0);
    let sent = |p: &Value| p["content"]["changes"].as_array().unwrap().iter().filter(|c| c["tbl"] == "settings").map(|c| c["row"]["key"].as_str().unwrap_or("cancellata").to_string()).collect::<Vec<_>>();
    assert_eq!(sent(&good), ["units.distance"]);
    // La riga com'era con la versione di prima: orologio, autore e registro.
    exec(&a, &format!("UPDATE settings SET gid = 'settings|{key}', hlc = (SELECT hlc FROM settings WHERE key = 'units.distance'), origin = (SELECT origin FROM settings WHERE key = 'units.distance') WHERE key = '{key}'"));
    exec(&a, &format!("INSERT INTO _sync_log (tbl, gid, op, hlc, origin) SELECT 'settings', gid, 'put', hlc, origin FROM settings WHERE key = '{key}'"));
    assert_eq!(sent(&export(&a, 0)), ["units.distance"], "nemmeno dal registro di prima");
    run(&a, "settings.set", json!({ "key": key, "value": "false" }));
    assert_eq!(sent(&export(&a, 0)), ["units.distance"]);
    exec(&a, &format!("DELETE FROM settings WHERE key = '{key}'"));
    assert_eq!(sent(&export(&a, 0)), ["units.distance"], "nemmeno la cancellazione");
    // Da una versione che la manda ancora: accesa là non si accende qui; cancellata o spenta là, qui resta com'è.
    let mut old = good.clone();
    let change = good["content"]["changes"].as_array().unwrap().iter().find(|c| c["tbl"] == "settings").unwrap().clone();
    let gid = change["gid"].as_str().unwrap().replace("units.distance", key);
    let with = |old: &mut Value, op: &str, value: &str| {
        let mut ch = change.clone();
        ch["gid"] = json!(gid);
        ch["op"] = json!(op);
        if op == "put" {
            ch["row"]["key"] = json!(key);
            ch["row"]["value"] = json!(value);
        } else {
            ch.as_object_mut().unwrap().remove("row");
        }
        old["content"]["changes"] = json!([ch]);
    };
    let here = |c: &Connection| run(c, "settings.get", json!({ "key": key }))["value"].clone();
    with(&mut old, "put", "true");
    let r = apply_to(&b, &old);
    assert_eq!((r["applied"].as_i64(), r["skipped"].as_i64()), (Some(0), Some(1)), "{r}");
    assert_eq!(here(&b), Value::Null);
    run(&b, "settings.set", json!({ "key": key, "value": "true" }));
    for (op, value) in [("put", "false"), ("del", "")] {
        with(&mut old, op, value);
        let r = apply_to(&b, &old);
        assert_eq!(r["applied"].as_i64(), Some(0), "{op}: {r}");
        assert_eq!(here(&b), "true", "{op}");
    }
}

/// Nemmeno un pacchetto che li porta (un'altra versione, o un dispositivo del gruppo in mani altrui) cambia i permessi dell'IA.
#[test]
fn permissions_never_arrive_from_another_device() {
    let (a, b) = (dev(), dev());
    run(&a, "settings.set", json!({ "key": "units.weight", "value": "lb" }));
    let good = export(&a, 0);
    let mut p = good.clone();
    let change = p["content"]["changes"].as_array().unwrap().iter().find(|c| c["tbl"] == "settings").expect("una impostazione").clone();
    let list = p["content"]["changes"].as_array_mut().unwrap();
    list.clear();
    for key in ["mcp.allow.health", "MCP.enabled", "privacy.lock", "app.role"] {
        let mut ch = change.clone();
        let gid = ch["gid"].as_str().unwrap().replace("units.weight", key);
        ch["gid"] = json!(gid);
        ch["row"]["key"] = json!(key);
        ch["row"]["value"] = json!("true");
        list.push(ch);
    }
    let r = apply_to(&b, &p);
    assert_eq!((r["applied"].as_i64(), r["skipped"].as_i64()), (Some(0), Some(4)), "{r}");
    assert_eq!(one(&b, "SELECT COUNT(*) FROM settings WHERE lower(key) LIKE 'mcp.%' OR key IN ('privacy.lock','app.role')"), 0);
}

#[test]
fn a_child_that_arrives_before_its_parent_waits_and_then_applies() {
    let (a, b) = (dev(), dev());
    seed_a(&a);
    let full = export(&a, 0);
    // pacchetto senza il genitore (il programma)
    let mut partial = full.clone();
    let changes: Vec<Value> = full["content"]["changes"].as_array().unwrap().iter().filter(|c| c["tbl"] != "programs").cloned().collect();
    partial["content"]["changes"] = json!(changes);
    let r = apply_to(&b, &partial);
    assert!(r["pending"].as_i64().unwrap() >= 1, "{r}");
    assert_eq!(one(&b, "SELECT COUNT(*) FROM program_days"), 0);
    // arriva il pacchetto intero: l'attesa si scioglie
    let r = apply_to(&b, &full);
    assert_eq!(r["pending"], 0, "{r}");
    assert_eq!(status(&b).unwrap()["pending"], 0);
    same(&a, &b);
}

#[test]
fn rejected_rows_go_to_history_instead_of_breaking_the_exchange() {
    let (a, b) = (dev(), dev());
    // stesso codice a barre su due alimenti creati separatamente: il vincolo UNIQUE respinge il secondo
    exec(&a, "INSERT INTO foods (name, kcal, barcode) VALUES ('Biscotto A', 400, '8000000000017')");
    exec(&b, "INSERT INTO foods (name, kcal, barcode) VALUES ('Biscotto B', 410, '8000000000017')");
    let (ra, rb) = swap(&a, &b);
    assert_eq!(ra["rejected"].as_i64().unwrap() + rb["rejected"].as_i64().unwrap(), 2);
    assert!(conflicts(&a).iter().any(|c| c["kind"] == "rejected"));
    // il resto dello scambio non si ferma
    run(&a, "settings.set", json!({ "key": "units.weight", "value": "lb" }));
    apply_to(&b, &export(&a, 0));
    assert_eq!(text(&b, "SELECT value FROM settings WHERE key = 'units.weight'"), "lb");
}

#[cfg(not(feature = "store"))] // La versione pubblica scarta e non mostra Salute: la prova equivalente è in sync/tests_store.rs.
#[test]
fn csv_and_json_references_follow_their_rows() {
    let (a, b) = (dev(), dev());
    run(&b, "nutrition.foods.save", json!({ "name": "Altro", "kcal": 1 }));
    let f1 = run(&a, "nutrition.foods.save", json!({ "name": "Yogurt", "kcal": 60 }))["id"].clone();
    let f2 = run(&a, "nutrition.foods.save", json!({ "name": "Avena", "kcal": 370 }))["id"].clone();
    run(&a, "nutrition.meals.save", json!({ "name": "Colazione solita", "items": [{ "food_id": f1, "grams": 150 }, { "food_id": f2, "grams": 40 }] }));
    exec(&a, "INSERT INTO documents (title, kind, date, created_at) VALUES ('Referto di prova', 'referto', '2026-12-01', '2026-12-01T10:00:00');
              INSERT INTO consents (title, counterpart, purpose, text, doc_ids) VALUES ('Consenso', 'Dott. Prova', 'p', 't', (SELECT CAST(id AS TEXT) FROM documents))");
    swap(&a, &b);
    same(&a, &b);
    let meal = run(&b, "nutrition.meals.list", json!({}));
    assert_eq!(meal[0]["names"], json!(["Yogurt", "Avena"]));
    assert_eq!(text(&b, "SELECT doc_ids FROM consents"), one(&b, "SELECT id FROM documents").to_string());
}

#[test]
fn packets_that_cannot_be_read_are_refused_with_a_clear_error() {
    let (a, b) = (dev(), dev());
    let p = export(&a, 0);
    let err = |c: &Connection, p: Value| dispatch(c, "sync.apply", &json!({ "packet": p })).unwrap_err().code;
    assert_eq!(err(&a, p.clone()), "same_device");
    let mut enc = p.clone();
    enc["encryption"] = json!({ "alg": "chacha20poly1305", "nonce": "AAAA" });
    enc["content"] = json!("c2VncmV0bw==");
    assert_eq!(err(&b, enc), "encrypted");
    let mut newer = p.clone();
    newer["version"] = json!(99);
    assert_eq!(err(&b, newer), "unsupported_version");
    assert_eq!(err(&b, json!({ "format": "altro" })), "invalid_file");
    // il pacchetto come testo si applica come l'oggetto
    run(&a, "settings.set", json!({ "key": "units.weight", "value": "lb" }));
    let t = export(&a, 0).to_string();
    run(&b, "sync.apply", json!({ "packet": t }));
    assert_eq!(text(&b, "SELECT value FROM settings"), "lb");
}

#[test]
fn restoring_a_backup_keeps_row_identity() {
    let (a, b) = (dev(), dev());
    seed_a(&a);
    apply_to(&b, &export(&a, 0));
    let dump = run(&a, "system.export_all", json!({}));
    run(&a, "system.reset_all", json!({}));
    run(&a, "system.import_all", dump);
    swap(&a, &b);
    same(&a, &b);
    assert_eq!(one(&b, "SELECT COUNT(*) FROM foods"), 1, "nessun doppione");
}

#[test]
fn set_null_and_cascade_actions_travel_like_any_other_write() {
    let (a, b) = (dev(), dev());
    seed_a(&a);
    exec(&a, "INSERT INTO workouts (program_day_id, name, started_at) VALUES ((SELECT id FROM program_days), 'Giorno 1', '2026-12-02T10:00:00')");
    swap(&a, &b);
    same(&a, &b);
    assert_eq!(one(&b, "SELECT COUNT(*) FROM workouts WHERE program_day_id IS NOT NULL"), 1);
    run(&a, "training.programs.delete", json!({ "id": one(&a, "SELECT id FROM programs") }));
    assert_eq!(one(&a, "SELECT COUNT(*) FROM workouts WHERE program_day_id IS NULL"), 1);
    swap(&a, &b);
    swap(&a, &b);
    same(&a, &b);
    assert_eq!(one(&b, "SELECT COUNT(*) FROM program_days"), 0);
    assert_eq!(one(&b, "SELECT COUNT(*) FROM workouts WHERE program_day_id IS NULL"), 1);
}

#[test]
fn reapplying_packets_with_deletes_and_rejected_rows_changes_nothing() {
    let (a, b) = (dev(), dev());
    seed_a(&a);
    swap(&a, &b);
    // A cancella la voce del diario e crea un alimento con un codice a barre che B ha già usato per un altro
    exec(&a, "DELETE FROM diary");
    exec(&a, "INSERT INTO foods (name, kcal, barcode) VALUES ('Biscotto A', 400, '8000000000017')");
    exec(&b, "INSERT INTO foods (name, kcal, barcode) VALUES ('Biscotto B', 410, '8000000000017')");
    let p = export(&a, 0);
    let first = apply_to(&b, &p);
    assert_eq!(first["rejected"], 1, "{first}");
    let (n, d, cur) = (conflicts(&b).len(), run(&b, "sync.digest", json!({}))["digest"].clone(), one(&b, "SELECT MAX(seq) FROM _sync_log"));
    for _ in 0..2 {
        let again = apply_to(&b, &p);
        assert_eq!((again["applied"].as_i64(), again["rejected"].as_i64(), again["conflicts"].as_i64()), (Some(0), Some(0), Some(0)), "{again}");
        assert_eq!(conflicts(&b).len(), n, "lo storico non si moltiplica");
        assert_eq!(run(&b, "sync.digest", json!({}))["digest"], d);
        assert_eq!(one(&b, "SELECT MAX(seq) FROM _sync_log"), cur);
    }
    // una cancellazione di una riga che qui non c'è mai stata si registra una volta sola
    let c = dev();
    let (r1, r2) = (apply_to(&c, &p), apply_to(&c, &p));
    assert!(r1["applied"].as_i64().unwrap() > 0);
    assert_eq!(r2["applied"], 0);
}

#[test]
fn turn_based_exchange_leaves_the_conflict_in_both_histories() {
    // Come nel mondo vero: A applica il pacchetto di B, poi B applica quello di A, che ormai conosce la versione di B.
    for a_wins in [true, false] {
        let (a, b) = (dev(), dev());
        let mela = seed_a(&a);
        swap(&a, &b);
        if a_wins { later(&a, 100_000) } else { later(&b, 100_000) }
        run(&a, "nutrition.foods.save", json!({ "id": mela, "name": "Mela", "kcal": 52 }));
        run(&b, "nutrition.foods.save", json!({ "id": one(&b, "SELECT id FROM foods"), "name": "Mela", "kcal": 55 }));
        let pb = export(&b, 0);
        apply_to(&a, &pb);
        let pa = export(&a, 0);
        let r = apply_to(&b, &pa);
        assert!(r["conflicts_received"].as_i64().unwrap() >= 1, "{r}");
        apply_to(&a, &export(&b, 0));
        same(&a, &b);
        let loser = if a_wins { 55.0 } else { 52.0 };
        for (n, c) in [("A", &a), ("B", &b)] {
            let l = conflicts(c);
            assert!(l.iter().any(|x| x["tbl"] == "foods" && x["loser_row"]["kcal"] == loser), "{n} (a_wins={a_wins}): {l:?}");
        }
        assert_eq!(conflicts(&a).len(), conflicts(&b).len());
    }
}

#[test]
fn archive_with_orphan_rows_still_opens_and_gets_distinct_ids() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("old.sqlite");
    let p = path.to_str().unwrap();
    {
        let c = store::open_plain(p).unwrap();
        store::migrate(&c, false).unwrap();
        exec(
            &c,
            "INSERT INTO food_units (food_id, unit, grams) VALUES (98, 'porzione', 1), (99, 'porzione', 2);
             INSERT INTO catalog_adopted (catalog_id, food_id) VALUES (1, 98), (2, 99);
             INSERT INTO exercises (id, name, short, muscle, equipment, custom) VALUES (5000, 'Uno', 'U', 'x', 'y', 0), (5001, 'Uno', 'U', 'x', 'y', 0);",
        );
    }
    let c = store::open(p).unwrap();
    assert_eq!(one(&c, "SELECT COUNT(DISTINCT gid) FROM food_units"), 2);
    assert_eq!(one(&c, "SELECT COUNT(DISTINCT gid) FROM exercises WHERE name = 'Uno'"), 2);
    assert_eq!(one(&c, "SELECT COUNT(*) FROM food_units WHERE gid IS NULL"), 0);
}

#[test]
fn erasing_the_data_erases_the_conflict_history_too() {
    let (a, b) = (dev(), dev());
    let mela = seed_a(&a);
    swap(&a, &b);
    later(&a, 100_000);
    run(&a, "nutrition.foods.save", json!({ "id": mela, "name": "Mela", "kcal": 52 }));
    run(&b, "nutrition.foods.save", json!({ "id": one(&b, "SELECT id FROM foods"), "name": "Mela", "kcal": 55 }));
    swap(&a, &b);
    assert!(!conflicts(&a).is_empty());
    run(&a, "system.reset_all", json!({}));
    assert!(run(&a, "sync.conflicts.list", json!({ "all": true })).as_array().unwrap().is_empty());
    assert_eq!(status(&a).unwrap()["pending"], 0);
}

/// Misura (non è una prova di correttezza): `cargo test -- --ignored --nocapture first_open`.
#[test]
#[ignore]
fn first_open_of_a_big_pre_sync_archive_is_timed() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("big.sqlite");
    let p = path.to_str().unwrap();
    {
        let c = store::open_plain(p).unwrap();
        store::migrate(&c, false).unwrap();
        exec(
            &c,
            "BEGIN;
             WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 2000)
               INSERT INTO foods (id, name, kcal) SELECT i, 'Alimento ' || i, 100 FROM n;
             WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 50000)
               INSERT INTO diary (date, meal, food_id, grams) SELECT '2026-12-01', 'Pranzo', 1 + (i % 2000), 100 FROM n;
             COMMIT;",
        );
    }
    let t = std::time::Instant::now();
    let c = store::open(p).unwrap();
    println!("prima apertura con 52.000 righe: {:?}", t.elapsed());
    drop(c);
    let t = std::time::Instant::now();
    let c = store::open(p).unwrap();
    println!("apertura successiva: {:?}", t.elapsed());
    assert_eq!(one(&c, "SELECT COUNT(*) FROM diary WHERE gid IS NULL"), 0);
}

/// Misura: `cargo test --lib bench_triggers -- --ignored --nocapture`. Un anno di dati inventati;
/// scritture tipiche con i trigger (archivio sincronizzabile) e senza (archivio di prima).
#[test]
#[ignore]
fn bench_triggers_on_a_year_of_data() {
    use std::time::Instant;
    fn year(c: &Connection) {
        exec(
            c,
            "BEGIN;
             WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 800)
               INSERT INTO foods (id, name, kcal) SELECT i, 'Alimento ' || i, 100 FROM n;
             WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 4400)
               INSERT INTO diary (date, meal, food_id, grams) SELECT date('2026-01-01', '+' || (i / 12) || ' day'), 'Pranzo', 1 + (i % 800), 100 FROM n;
             INSERT INTO exercises (id, name, short, muscle, equipment, custom) VALUES (9001, 'Mio', 'M', 'x', 'y', 1);
             WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 150)
               INSERT INTO workouts (id, name, started_at) SELECT i, 'Allenamento', date('2026-01-01', '+' || (i * 2) || ' day') || 'T10:00:00' FROM n;
             WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 3000)
               INSERT INTO workout_sets (workout_id, exercise_id, position, set_index) SELECT 1 + (i % 150), 9001, 0, i FROM n;
             COMMIT;",
        );
    }
    let run_ops = |c: &Connection, label: &str| {
        let t = Instant::now();
        for i in 0..300 {
            let id = 1 + (i % 800);
            dispatch(c, "nutrition.diary.add", &json!({ "date": "2027-01-01", "meal": "Cena", "items": [{ "food_id": id, "grams": 80 }] })).unwrap();
        }
        let diary = t.elapsed() / 300;
        let t = Instant::now();
        for i in 0..300 {
            exec(c, &format!("INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, reps, load_kg, done) VALUES (1, 9001, 1, {i}, 8, 50, 1)"));
        }
        let sets = t.elapsed() / 300;
        let t = Instant::now();
        exec(c, "BEGIN; UPDATE diary SET grams = grams + 1 WHERE date < '2026-07-01'; COMMIT;");
        let bulk = t.elapsed();
        println!("{label}: diario {diary:?} a voce, serie {sets:?} a serie, 2.000 UPDATE in blocco {bulk:?}");
    };
    let plain = store::open_plain(":memory:").unwrap();
    store::migrate(&plain, false).unwrap();
    year(&plain);
    run_ops(&plain, "senza sync");
    let synced = dev();
    year(&synced);
    run_ops(&synced, "con sync   ");
    let t = Instant::now();
    for _ in 0..20 {
        dev();
    }
    println!("store::open in memoria, media: {:?}", t.elapsed() / 20);
    let t = Instant::now();
    for _ in 0..20 {
        let c = store::open_plain(":memory:").unwrap();
        store::migrate(&c, false).unwrap();
    }
    println!("apertura senza sync, media: {:?}", t.elapsed() / 20);
}

#[test]
#[ignore]
fn bench_reset_all() {
    let c = dev();
    let t = std::time::Instant::now();
    run(&c, "system.reset_all", json!({}));
    println!("reset_all: {:?}", t.elapsed());
    let t = std::time::Instant::now();
    run(&c, "system.reset_all", json!({}));
    println!("reset_all 2: {:?}", t.elapsed());
    let t = std::time::Instant::now();
    store::ensure_catalog(&c).unwrap();
    println!("ensure_catalog (già pieno): {:?}", t.elapsed());
}

#[test]
#[ignore]
fn bench_quiet_parts() {
    let c = dev();
    let t = std::time::Instant::now();
    let s = specs(&c).unwrap();
    println!("specs: {:?}", t.elapsed());
    let t = std::time::Instant::now();
    fill(&c, &s, false).unwrap();
    println!("fill: {:?}", t.elapsed());
    let t = std::time::Instant::now();
    crate::training::ensure_catalog(&c).unwrap();
    println!("ensure_catalog nudo: {:?}", t.elapsed());
    set_applying(&c, true).unwrap();
    let t = std::time::Instant::now();
    crate::training::ensure_catalog(&c).unwrap();
    println!("ensure_catalog con applying=1: {:?}", t.elapsed());
}

// ---------- Ordine delle sedute ----------

/// Nomi dei giorni del programma, nell'ordine in cui li mostra l'app.
fn day_names(c: &Connection) -> Vec<String> {
    run(c, "training.programs.get", json!({ "id": one(c, "SELECT id FROM programs") }))["days"].as_array().unwrap().iter().map(|d| d["name"].as_str().unwrap().to_string()).collect()
}

/// Riordina per nome (gli id numerici cambiano da un dispositivo all'altro).
fn reorder(c: &Connection, names: &[&str]) {
    let ids: Vec<i64> = names.iter().map(|n| one(c, &format!("SELECT id FROM program_days WHERE name = '{n}'"))).collect();
    run(c, "training.programs.reorder", json!({ "id": one(c, "SELECT id FROM programs"), "day_ids": ids }));
}

fn train_day(c: &Connection, name: &str, at: &str) {
    let w = run(c, "training.workout.start", json!({ "program_day_id": one(c, &format!("SELECT id FROM program_days WHERE name = '{name}'")), "started_at": at }));
    run(c, "training.workout.finish", json!({ "id": w["id"] }));
}

/// La seduta scelta arriva all'altro dispositivo, dove i giorni hanno altri id, e la prima seduta fatta la consuma ovunque.
#[test]
fn a_chosen_session_travels_and_is_used_once() {
    let (a, b) = (dev(), dev());
    // Su B c'è già un'altra scheda: gli id dei giorni non coincidono.
    let ex = |c: &Connection| json!([{ "exercise_id": one(c, "SELECT id FROM exercises ORDER BY id LIMIT 1"), "sets": 3, "reps_min": 8, "reps_max": 8, "load_kg": 50 }]);
    let days = |c: &Connection, n: &[&str]| n.iter().map(|n| json!({ "name": n, "exercises": ex(c) })).collect::<Vec<Value>>();
    run(&b, "training.programs.save", json!({ "name": "Altra", "days": days(&b, &["Zero", "Zero bis"]) }));
    run(&a, "training.programs.save", json!({ "name": "Prova", "days": days(&a, &["Uno", "Due", "Tre"]), "activate": true }));
    swap(&a, &b);
    let next = |c: &Connection| run(c, "training.next", json!({}))["day"]["name"].as_str().unwrap_or("").to_string();
    let choose = |c: &Connection, n: &str| run(c, "training.next.choose", json!({ "program_day_id": one(c, &format!("SELECT id FROM program_days WHERE name = '{n}'")) }));
    choose(&a, "Tre");
    swap(&a, &b);
    assert_eq!((next(&a), next(&b)), ("Tre".to_string(), "Tre".to_string()));
    // Fuori rete scelgono tutti e due: vale l'ultima, senza un conflitto da rivedere.
    choose(&a, "Due");
    later(&b, 60_000);
    choose(&b, "Tre");
    swap(&a, &b);
    swap(&a, &b);
    assert_eq!((next(&a), next(&b)), ("Tre".to_string(), "Tre".to_string()));
    assert!(conflicts(&a).is_empty() && conflicts(&b).is_empty());
    train_day(&b, "Tre", "2099-01-01T10:00:00");
    swap(&a, &b);
    assert_eq!((next(&a), next(&b)), ("Uno".to_string(), "Uno".to_string()));
}

#[test]
fn session_order_travels_and_converges() {
    let (a, b) = (dev(), dev());
    run(&b, "nutrition.foods.save", json!({ "name": "Pane", "kcal": 265 }));
    let ex = json!([{ "exercise_id": one(&a, "SELECT id FROM exercises ORDER BY id LIMIT 1"), "sets": 3, "reps_min": 8, "reps_max": 8, "load_kg": 50 }]);
    let days: Vec<Value> = ["Uno", "Due", "Tre", "Quattro"].iter().map(|n| json!({ "name": n, "exercises": ex })).collect();
    run(&a, "training.programs.save", json!({ "name": "Prova", "days": days, "activate": true }));
    swap(&a, &b);
    same(&a, &b);

    // A cambia l'ordine mentre B si allena fuori ordine: arrivano entrambe le cose, senza conflitti.
    reorder(&a, &["Tre", "Due", "Uno", "Quattro"]);
    train_day(&b, "Quattro", "2026-12-02T10:00:00");
    swap(&a, &b);
    same(&a, &b);
    for c in [&a, &b] {
        assert_eq!(day_names(c), ["Tre", "Due", "Uno", "Quattro"]);
        let n = run(c, "training.next", json!({}));
        assert_eq!(n["order"], json!(["Tre", "Due", "Uno", "Quattro"]));
        assert_eq!(n["done_ids"].as_array().unwrap().len(), 1);
        assert!(conflicts(c).is_empty(), "{:?}", conflicts(c));
    }

    // Scambi diversi nello stesso momento su righe diverse: valgono tutti e due.
    reorder(&a, &["Due", "Tre", "Uno", "Quattro"]);
    reorder(&b, &["Tre", "Due", "Quattro", "Uno"]);
    swap(&a, &b);
    swap(&a, &b);
    same(&a, &b);
    assert_eq!(day_names(&a), ["Due", "Tre", "Quattro", "Uno"]);
    assert_eq!(day_names(&b), day_names(&a));

    // Scambi che si sovrappongono: nessuna seduta persa e stesso ordine sui due dispositivi.
    later(&a, 100_000);
    reorder(&a, &["Tre", "Due", "Quattro", "Uno"]);
    reorder(&b, &["Due", "Quattro", "Tre", "Uno"]);
    swap(&a, &b);
    swap(&a, &b);
    same(&a, &b);
    let names = day_names(&a);
    assert_eq!(names, day_names(&b));
    let mut sorted = names.clone();
    sorted.sort();
    assert_eq!(sorted, ["Due", "Quattro", "Tre", "Uno"]);
    assert_eq!(run(&a, "training.next", json!({}))["order"], run(&b, "training.next", json!({}))["order"]);
    // Un riordino successivo rimette le posizioni a posto ovunque.
    later(&b, 200_000);
    reorder(&b, &["Uno", "Due", "Tre", "Quattro"]);
    swap(&a, &b);
    swap(&a, &b);
    same(&a, &b);
    assert_eq!(day_names(&a), ["Uno", "Due", "Tre", "Quattro"]);
}

/// Come un dispositivo con la versione precedente vede un pacchetto: scarta le righe della tabella che non conosce.
fn without_targets(packet: &Value) -> Value {
    let mut p = packet.clone();
    for v in p["content"].as_object_mut().unwrap().values_mut().filter(|v| v.is_array()) {
        v.as_array_mut().unwrap().retain(|x| !x.to_string().contains("program_targets"));
    }
    p
}

/// Settimane, serie e nota di un esercizio viaggiano, e un dispositivo con la versione precedente non le azzera:
/// né aggiornando un carico, né riscrivendo il programma dal suo editor.
#[test]
fn week_values_travel_and_an_older_device_cannot_erase_them() {
    let (new, old, third) = (dev(), dev(), dev());
    let ex = one(&new, "SELECT id FROM exercises ORDER BY id LIMIT 1");
    run(&new, "training.programs.save", json!({ "name": "Prova", "cycles": 5, "activate": true, "days": [{ "name": "Uno", "exercises": [
        { "exercise_id": ex, "note": "Presa larga", "load_kg": 50, "set_list": [{ "reps_min": 6, "reps_max": 8, "rir": 2 }, { "reps_min": 6, "reps_max": 8, "rir": 0 }],
          "weeks": [{ "week": 3, "reps_min": 4, "reps_max": 5 }] }] }] }));
    let fields = |c: &Connection| { let e = run(c, "training.programs.get", json!({ "id": one(c, "SELECT id FROM programs WHERE name = 'Prova'") }))["days"][0]["exercises"][0].clone(); json!([e["weeks"], e["set_list"], e["note"]]) };
    let want = fields(&new);
    assert!(want[0].is_array() && want[1].is_array() && want[2] == "Presa larga");
    let packet = export(&new, 0);
    let filtered = without_targets(&packet);
    assert!(packet.to_string().contains("program_targets") && !filtered.to_string().contains("program_targets"));

    // Il vecchio riceve il programma senza i campi nuovi, cambia un carico e poi riscrive tutto dall'editor.
    apply_to(&old, &filtered);
    assert_eq!(fields(&old), json!([null, null, null]));
    later(&old, 1000);
    exec(&old, "UPDATE program_exercises SET load_kg = 55");
    apply_to(&new, &export(&old, 0));
    assert_eq!(fields(&new), want);
    later(&old, 2000);
    let mut p = run(&old, "training.programs.get", json!({ "id": one(&old, "SELECT id FROM programs WHERE name = 'Prova'") }));
    p["days"][0]["exercises"][0]["rest_s"] = json!(95);
    run(&old, "training.programs.save", p);
    let back = export(&old, 0);
    apply_to(&new, &back);
    assert_eq!(fields(&new), want);
    assert_eq!(one(&new, "SELECT rest_s FROM program_exercises"), 95);

    // Un terzo, che ha ricevuto prima la copia del vecchio, si completa quando gli arriva quella intera; così il vecchio, una volta aggiornato.
    apply_to(&third, &back);
    for c in [&third, &old] { apply_to(c, &export(&new, 0)); }
    for c in [&third, &old] { assert_eq!(fields(c), want); same(&new, c); }
    // E anche la modifica e la rimozione viaggiano.
    later(&third, 3000);
    let mut p = run(&third, "training.programs.get", json!({ "id": one(&third, "SELECT id FROM programs WHERE name = 'Prova'") }));
    p["days"][0]["exercises"][0]["note"] = Value::Null;
    p["days"][0]["exercises"][0]["weeks"] = json!([{ "week": 2, "rir": 4 }]);
    run(&third, "training.programs.save", p);
    apply_to(&new, &export(&third, 0));
    assert_eq!(fields(&new), fields(&third));
    assert_eq!(fields(&new)[2], Value::Null);
}

/// Il server dell'IA non conserva Salute: il giro completo iPhone ↔ server ↔ Desk, con cancellazioni e ripartenze
/// da zero, non toglie e non riporta nulla sugli altri due.
#[cfg(not(feature = "store"))] // La versione pubblica scarta e non mostra Salute: la prova equivalente è in sync/tests_store.rs.
#[test]
fn a_device_without_health_never_stores_it_and_never_harms_the_others() {
    let (phone, desk, server) = (dev(), dev(), dev());
    receive_without_health(&server).unwrap();
    // `doc_queue` è di Salute ma vive solo sul dispositivo dove i file sono arrivati: non viaggia, quindi non c'è niente da scartare.
    assert!(specs(&phone).unwrap().iter().all(|s| !EXCLUDED.contains(&s.name.as_str())));
    let mine: Vec<&str> = sensitive_tables().into_iter().filter(|t| !EXCLUDED.contains(t)).collect();
    // Nessuna tabella che il server tiene dipende da una che scarta: resterebbe in attesa per sempre.
    for s in specs(&server).unwrap().iter().filter(|s| !mine.contains(&s.name.as_str())) {
        assert!(s.refs.iter().all(|r| !mine.contains(&r.parent.as_str())), "{} dipende da {:?}", s.name, s.refs);
    }
    // E viceversa: cancellando qui un genitore che il server tiene, altrove porterebbe via figli che il server non ha mai visto.
    for s in specs(&server).unwrap().iter().filter(|s| mine.contains(&s.name.as_str())) {
        assert!(s.refs.iter().all(|r| mine.contains(&r.parent.as_str())), "{} dipende da {:?}", s.name, s.refs);
    }
    let empty = |c: &Connection| {
        for t in &mine {
            assert_eq!(one(c, &format!("SELECT COUNT(*) FROM {t}")), 0, "{t}");
            for (svc, col) in [("_sync_log", "tbl"), ("_sync_tomb", "tbl"), ("_sync_conflicts", "tbl"), ("_sync_pending", "tbl")] {
                assert_eq!(one(c, &format!("SELECT COUNT(*) FROM {svc} WHERE {col} = '{t}'")), 0, "{svc} {t}");
            }
        }
        let dump: i64 = mine.iter().map(|t| one(c, &format!("SELECT COUNT(*) FROM _sync_log WHERE gid LIKE '{t}|%'"))).sum();
        assert_eq!(dump, 0);
    };
    let round = || {
        for (a, b) in [(&phone, &server), (&server, &desk), (&desk, &server), (&server, &phone), (&phone, &desk), (&desk, &phone)] {
            apply_to(b, &export(a, 0));
        }
    };
    // Una riga in ogni tabella che si scarta, presa dai dati di prova e resa vera (viaggia).
    for area in AREAS.iter().filter(|x| ["health", "nutrition", "mind"].contains(&x.name)) {
        (area.seed_demo)(&phone).unwrap();
    }
    run(&phone, "mind.contacts.save", json!({ "name": "Persona inventata" }));
    run(&phone, "sleep.save", json!({ "date": "2026-12-02", "minutes": 430 }));
    run(&phone, "labs.save", json!({ "name": "Esame inventato", "value_text": "4,2", "unit": "g/L", "date": "2026-12-02" }));
    let written = one(&phone, "SELECT MIN(id) FROM mind_entries");
    run(&phone, "reflections.save", json!({ "text": "Riflessione inventata", "entry_ids": [written] }));
    let note = run(&phone, "context.propose", json!({ "area": "health", "kind": "note", "title": "Nota di salute inventata", "preview": false }))["note"]["id"].clone();
    run(&phone, "context.forget", json!({ "id": note, "preview": false, "explicit": true }));
    let gone = run(&phone, "context.propose", json!({ "area": "health", "kind": "note", "title": "Altra nota inventata", "preview": false }))["note"]["id"].clone();
    run(&phone, "context.forget", json!({ "id": gone, "hard": true, "preview": false, "explicit": true }));
    run(&phone, "training.body.save", json!({ "date": "2026-12-01", "kind": "weight", "value": 70, "unit": "kg" }));
    run(&phone, "training.body.save", json!({ "date": "2026-12-02", "kind": "weight", "value": 71, "unit": "kg" }));
    exec(&phone, "INSERT INTO ai_changes (at, client, tbl, row_gid) VALUES ('2026-12-01T10:00:00', 'Prova', 'journal', 'x'); INSERT INTO health_trash (cmd, area, title, client, at, content) VALUES ('health.journal.delete', 'health', 'Prova', 'Prova', '2026-12-01T10:00:00', '[]'); INSERT INTO steps (date, count, source) VALUES ('2026-12-01', 4321, 'prova'); INSERT INTO progress_photos (date, path) VALUES ('2026-12-01', 'Foto/uno.jpg');");
    run(&phone, "nutrition.weight_goals.save", json!({ "date": "2026-12-01", "target_kg": 71 }));
    let med = run(&phone, "health.medicines.save", json!({ "name": "Farmaco inventato", "dose": "una" }))["id"].clone();
    run(&phone, "health.medicines.mark", json!({ "id": med, "date": "2026-12-01", "time": "08:00" }));
    run(&phone, "health.about.save", json!({ "kind": "allergy", "text": "Voce inventata" }));
    run(&phone, "health.composition.save", json!({ "date": "2026-12-01", "fat_pct": 18.5, "lean_kg": 58.2 }));
    run(&phone, "labs.favorites.save", json!({ "on": true, "items": [{ "name": "Esame inventato", "unit": "g/L" }] }));
    for t in &mine {
        exec(&phone, &format!("UPDATE {t} SET gid = gid"));
        assert!(one(&phone, &format!("SELECT COUNT(*) FROM {t}")) > 0, "prova a vuoto: {t}");
    }
    for s in specs(&phone).unwrap() {
        exec(&phone, &format!("UPDATE {0} SET gid = gid WHERE gid IS NOT NULL", s.name));
    }
    let full = content_of(&phone);
    round();
    same(&phone, &desk);
    assert_eq!(content_of(&phone), full, "il telefono non perde nulla");
    empty(&server);
    assert!(one(&server, "SELECT COUNT(*) FROM foods") > 0 && one(&server, "SELECT COUNT(*) FROM plan_items") > 0, "il resto arriva");
    // Il server scrive nelle sue aree; telefono e Desk cambiano e cancellano Salute, anche in conflitto fra loro.
    run(&server, "nutrition.goals.set", json!({ "date_from": "2026-12-20", "kcal": 2222, "protein": 120, "carbs": 220, "fat": 70 }));
    exec(&phone, "UPDATE measurements SET note = 'telefono' WHERE id = (SELECT MIN(id) FROM measurements)");
    exec(&desk, "UPDATE measurements SET note = 'desk' WHERE id = (SELECT MIN(id) FROM measurements)");
    exec(&desk, "DELETE FROM journal; DELETE FROM documents; DELETE FROM body_metrics WHERE id % 2 = 0; DELETE FROM steps;");
    round();
    round();
    same(&phone, &desk);
    empty(&server);
    for c in [&phone, &desk] {
        assert_eq!(one(c, "SELECT COUNT(*) FROM journal") + one(c, "SELECT COUNT(*) FROM documents") + one(c, "SELECT COUNT(*) FROM steps"), 0, "le cancellazioni restano");
        assert!(one(c, "SELECT COUNT(*) FROM measurements") > 0 && one(c, "SELECT COUNT(*) FROM body_metrics") > 0, "il resto di Salute resta");
        assert_eq!(one(c, "SELECT COUNT(*) FROM goals WHERE kcal = 2222"), 1, "ciò che scrive il server arriva");
    }
    assert!(!conflicts(&phone).is_empty(), "il conflitto fra telefono e Desk c'è davvero");
    // Un telefono nuovo: il server gli rimanda tutto ciò che ha, Salute arriva da Desk e le cancellazioni valgono ancora.
    let fresh = dev();
    apply_to(&fresh, &export(&server, 0));
    empty(&fresh);
    apply_to(&fresh, &export(&desk, 0));
    apply_to(&fresh, &export(&server, 0));
    same(&fresh, &desk);
    // Si può tornare indietro: spento il filtro, un invio completo riporta Salute anche sul server.
    exec(&server, "DELETE FROM settings WHERE key = 'sync.without_health'");
    apply_to(&server, &export(&desk, 0));
    same(&server, &desk);
    // Con dati già presenti non si accende: non li toglierebbe.
    assert_eq!(receive_without_health(&server).unwrap_err().code, "not_empty");
}

/// Un programma scritto dall'IA con un esercizio per riga, tutti nello stesso istante.
fn ai_program(c: &Connection, names: &[&str]) {
    let list: Vec<Value> = names.iter().map(|n| json!({ "name": n, "sets": 2, "reps_min": 8, "reps_max": 10 })).collect();
    let doc = json!({ "format": "wellcraft-program", "version": 2, "name": "Prova", "goal": "Massa", "days": [{ "name": "A", "exercises": list }] });
    run(c, "training.programs.apply", json!({ "program": doc, "dry_run": false, "activate": true }));
}
const SEVEN: &[&str] = &["Panca a presa stretta", "Squat", "Rematore alla macchina", "Pec deck inverso", "Leg curl", "Curl con manubri", "Lat machine"];

/// Il telefono ha (o ha avuto) i dati di prova: gli esercizi di base nati lì sono gli stessi degli altri dispositivi.
#[test]
fn a_program_reaches_a_device_that_loaded_the_demo() {
    let (server, phone) = (dev(), dev());
    run(&phone, "system.load_demo", json!({}));
    assert_eq!(one(&phone, "SELECT COUNT(*) FROM exercises WHERE custom = 0 AND code IS NOT NULL AND gid <> 'cat:ex:' || code"), 0);
    ai_program(&server, SEVEN);
    let r = apply_to(&phone, &export(&server, 0));
    assert_eq!((&r["pending"], &r["rejected"]), (&json!(0), &json!(0)), "{r}");
    assert_eq!(one(&phone, "SELECT COUNT(*) FROM program_exercises pe JOIN program_days d ON d.id = pe.day_id JOIN programs p ON p.id = d.program_id WHERE p.name = 'Prova'"), 7);
}

/// Un archivio già rovinato si ripara riaprendolo: gli esercizi in attesa compaiono senza un nuovo pacchetto.
#[test]
fn reopening_repairs_exercises_stuck_waiting() {
    let dir = tempfile::tempdir().unwrap();
    let p = dir.path().join("telefono.sqlite");
    let (server, phone) = (dev(), store::open(p.to_str().unwrap()).unwrap());
    ai_program(&server, SEVEN);
    // Com'era: id provvisori, e righe rimaste in attesa.
    exec(&phone, "UPDATE exercises SET gid = 'cat:ex:~' || name || '~' || id WHERE name IN ('Squat', 'Leg curl', 'Lat machine');
                  UPDATE exercises SET code = 'x' || code WHERE name IN ('Squat', 'Leg curl', 'Lat machine');
                  UPDATE exercises SET name = 'z' || name WHERE code LIKE 'x%' AND gid LIKE 'cat:ex:~%'");
    let r = apply_to(&phone, &export(&server, 0));
    assert_eq!(r["pending"], 3, "{r}");
    assert_eq!(run(&phone, "sync.status", json!({}))["link"]["waiting"], 3);
    assert_eq!(one(&phone, "SELECT COUNT(*) FROM program_exercises"), 4);
    exec(&phone, "UPDATE exercises SET code = substr(code, 2), name = substr(name, 2) WHERE gid LIKE 'cat:ex:~%'");
    let log = one(&phone, "SELECT COUNT(*) FROM _sync_log WHERE tbl = 'exercises'");
    drop(phone);
    let phone = store::open(p.to_str().unwrap()).unwrap();
    assert_eq!(one(&phone, "SELECT COUNT(*) FROM _sync_pending"), 0);
    assert_eq!(one(&phone, "SELECT COUNT(*) FROM program_exercises"), 7);
    assert_eq!(one(&phone, "SELECT COUNT(*) FROM _sync_log WHERE tbl = 'exercises'"), log);
    same(&server, &phone);
    // Una riscrittura dal server arriva tutta.
    exec(&server, "UPDATE program_exercises SET rest_s = 121");
    assert_eq!(apply_to(&phone, &export(&server, 0))["pending"], 0);
    assert_eq!(one(&phone, "SELECT COUNT(*) FROM program_exercises WHERE rest_s = 121"), 7);
}

/// Righe già spedite con l'id provvisorio di un altro dispositivo, o esercizio di base sostituito da uno personale omonimo.
#[test]
fn provisional_and_homonymous_base_exercises_are_recognised() {
    let c = dev();
    let id = one(&c, "SELECT id FROM exercises WHERE code = 'back_squat'");
    assert_eq!(parent_id(&c, "exercises", "cat:ex:~Squat~12").unwrap(), Some(id));
    assert_eq!(parent_id(&c, "exercises", "cat:ex:non_esiste").unwrap(), None);
    exec(&c, "DELETE FROM exercises WHERE code = 'back_squat';
              INSERT INTO exercises (id, name, short, muscle, equipment, custom) VALUES (9000, 'Squat', 'SQ', 'x', 'y', 1);");
    assert_eq!(parent_id(&c, "exercises", "cat:ex:back_squat").unwrap(), Some(9000));
}

// ---------- Programma riscritto mentre il telefono chiude una seduta ----------

/// Il programma di prova su due archivi: (server, telefono, id sul server, giorno sul telefono).
fn shared_program() -> (Connection, Connection, i64, i64) {
    let (server, phone) = (dev(), dev());
    let ex = |n: &str, kg: f64| json!({ "name": n, "sets": 2, "reps": "6-8", "rir": 2, "load_kg": kg, "rest_s": 90 });
    let r = run(&server, "training.programs.apply", json!({ "dry_run": false, "activate": true, "program": { "name": "Prova", "days": [
        { "name": "Uno", "exercises": [ex("Squat", 100.0), ex("Leg curl", 40.0), ex("Lat machine", 50.0)] }] } }));
    assert_eq!(r["applied"], true, "{r}");
    swap(&server, &phone);
    same(&server, &phone);
    let day = one(&phone, "SELECT id FROM program_days");
    (server, phone, r["id"].as_i64().unwrap(), day)
}

/// Sul telefono: seduta con tutte le serie all'obiettivo, così ogni carico sale.
fn train(phone: &Connection, day: i64) {
    later(phone, 60_000);
    let w = run(phone, "training.workout.start", json!({ "program_day_id": day }));
    for s in w["exercises"].as_array().unwrap().iter().flat_map(|e| e["sets"].as_array().unwrap()) {
        run(phone, "training.set.update", json!({ "id": s["id"], "reps": 8, "rir": 2, "done": true }));
    }
    run(phone, "training.workout.finish", json!({ "id": w["id"] }));
}

/// Il programma come lo legge chi si allena: nome, serie, carico.
fn plan_rows(c: &Connection) -> Vec<(String, i64, f64)> {
    let p = run(c, "training.programs.get", json!({ "id": one(c, "SELECT id FROM programs") }));
    p["days"].as_array().unwrap().iter().flat_map(|d| d["exercises"].as_array().unwrap().clone())
        .map(|e| (e["name"].as_str().unwrap().to_string(), e["sets"].as_i64().unwrap(), e["load_kg"].as_f64().unwrap_or(0.0))).collect()
}

fn rewrite(server: &Connection, id: i64, list: &[(&str, i64)]) {
    let ex: Vec<Value> = list.iter().map(|(n, sets)| json!({ "name": n, "sets": sets, "reps": "6-8", "rir": 2, "rest_s": 90 })).collect();
    let r = run(server, "training.programs.apply", json!({ "dry_run": false, "program": { "id": id, "name": "Prova", "days": [{ "name": "Uno", "exercises": ex }] } }));
    assert_eq!(r["applied"], true, "{r}");
}

fn settle(a: &Connection, b: &Connection) {
    swap(a, b);
    swap(a, b);
    same(a, b);
}

fn names(v: &[(String, i64, f64)]) -> Vec<&str> {
    v.iter().map(|x| x.0.as_str()).collect()
}

/// Claude riscrive il programma sul server, il telefono chiude la seduta senza saperlo: gli esercizi non si raddoppiano.
#[test]
fn a_rewritten_program_and_a_finished_workout_do_not_double_the_exercises() {
    let (server, phone, id, day) = shared_program();
    rewrite(&server, id, &[("Squat", 2), ("Leg curl", 2), ("Lat machine", 3)]);
    train(&phone, day);
    settle(&server, &phone);
    for c in [&server, &phone] {
        assert_eq!(names(&plan_rows(c)), ["Squat", "Leg curl", "Lat machine"]);
        assert_eq!(plan_rows(c)[0].2, 102.5, "il carico salito resta");
        assert_eq!((plan_rows(c)[2].1, plan_rows(c)[2].2), (3, 52.5), "le serie da chi ha scritto il programma, il carico da chi si è allenato");
    }
    // Nell'altro ordine: prima la seduta, poi la riscrittura, che lascia stare le righe uguali.
    let (server, phone, id, day) = shared_program();
    train(&phone, day);
    later(&server, 600_000);
    rewrite(&server, id, &[("Squat", 2), ("Leg curl", 2), ("Lat machine", 3)]);
    settle(&server, &phone);
    for c in [&server, &phone] {
        assert_eq!(names(&plan_rows(c)), ["Squat", "Leg curl", "Lat machine"]);
        assert_eq!((plan_rows(c)[0].2, plan_rows(c)[2].1, plan_rows(c)[2].2), (102.5, 3, 52.5));
    }
}

/// Un esercizio tolto o scambiato sul server non torna indietro perché il telefono ne ha aggiornato il carico.
#[test]
fn a_removed_exercise_stays_removed_and_can_be_restored() {
    let (server, phone, id, day) = shared_program();
    rewrite(&server, id, &[("Stacco rumeno", 4), ("Leg curl", 2), ("Squat", 2)]);
    train(&phone, day);
    settle(&server, &phone);
    for c in [&server, &phone] {
        let mut n = plan_rows(c).iter().map(|x| x.0.clone()).collect::<Vec<_>>();
        n.sort();
        assert_eq!(n, ["Leg curl", "Squat", "Stacco rumeno"]);
        // La seduta che parte dopo ha un esercizio per scheda, anche se due righe hanno la stessa posizione.
        let w = run(c, "training.workout.start", json!({ "program_day_id": one(c, "SELECT id FROM program_days") }));
        assert_eq!(w["exercises"].as_array().unwrap().len(), 3, "{w}");
        run(c, "training.workout.discard", json!({ "id": w["id"] }));
    }
    // Riapplicare gli stessi pacchetti non cambia nulla, e la versione scartata si recupera.
    settle(&server, &phone);
    let lost = one(&phone, "SELECT id FROM _sync_conflicts WHERE tbl = 'program_exercises' AND loser_op = 'put' AND loser_row LIKE '%cat:ex:lat_machine%'");
    run(&phone, "sync.conflicts.restore", json!({ "id": lost }));
    settle(&server, &phone);
    assert_eq!(plan_rows(&server).len(), 4);
}

/// Salvare un programma senza cambiarlo non scrive nulla sugli esercizi.
#[test]
fn saving_an_unchanged_program_leaves_its_exercises_alone() {
    let (server, _, id, _) = shared_program();
    let before = text(&server, "SELECT group_concat(id || gid || hlc) FROM program_exercises");
    rewrite(&server, id, &[("Squat", 2), ("Leg curl", 2), ("Lat machine", 2)]);
    assert_eq!(text(&server, "SELECT group_concat(id || gid || hlc) FROM program_exercises"), before);
}

/// Porta su `to` tutto ciò che `from` sa.
fn give(from: &Connection, to: &Connection) {
    apply_to(to, &export(from, 0));
}

/// Scambi fra tutti finché non cambia più nulla; poi i contenuti devono coincidere.
fn settle_all(all: &[&Connection]) {
    for _ in 0..4 {
        for a in all { for b in all { if !std::ptr::eq(*a, *b) { give(a, b); } } }
    }
    for b in &all[1..] { same(all[0], b); }
    // Fermi davvero: nessuno ha più niente da applicare, nemmeno un orologio.
    for a in all { for b in all { if !std::ptr::eq(*a, *b) {
        let r = apply_to(b, &export(a, 0));
        assert_eq!((&r["applied"], &r["conflicts"], &r["pending"]), (&json!(0), &json!(0), &json!(0)), "{r}");
    } } }
}

/// Server, telefono e Mac con lo stesso programma.
fn trio() -> (Connection, Connection, Connection, i64, i64) {
    let (server, phone, id, day) = shared_program();
    let mac = dev();
    give(&server, &mac);
    settle_all(&[&server, &phone, &mac]);
    (server, phone, mac, id, day)
}

/// Serie da chi ha scritto il programma, carico da chi ha chiuso la seduta: su tre dispositivi, in qualunque ordine arrivino.
#[test]
fn structure_and_load_merge_on_three_devices_in_any_order() {
    for first in 0..2 {
        for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
            for strip in [false, true] {
                let (server, phone, mac, id, day) = trio();
                let list = [("Squat", 4), ("Leg curl", 2), ("Lat machine", 2)];
                if first == 0 { rewrite(&server, id, &list); train(&phone, day); }
                else { train(&phone, day); later(&server, 900_000); rewrite(&server, id, &list); }
                let all = [&server, &phone, &mac];
                // Un telefono di una versione vecchia non manda gli orologi delle due parti: niente garanzie su chi vince, ma tutti uguali.
                let send = |x: &Connection| { let mut p = export(x, 0); if strip { for c in p["content"]["changes"].as_array_mut().unwrap() { c.as_object_mut().unwrap().remove("parts"); } } p };
                // Pacchetti presi prima di ogni scambio: il Mac riceve le due versioni separate, poi quelle già unite, poi di nuovo le vecchie.
                let early: Vec<Value> = all.iter().map(|c| send(c)).collect();
                for i in order { for j in order { if i != j { apply_to(all[j], &early[i]); } } }
                let mid: Vec<Value> = all.iter().map(|c| send(c)).collect();
                for i in order.iter().rev() { for j in order { if *i != j { apply_to(all[j], &mid[*i]); apply_to(all[j], &early[*i]); } } }
                settle_all(&all);
                for c in all {
                    let r = plan_rows(c);
                    assert_eq!(names(&r), ["Squat", "Leg curl", "Lat machine"]);
                    if !strip { assert_eq!((r[0].1, r[0].2), (4, 102.5), "primo {first}, ordine {order:?}"); }
                }
                if !strip {
                    // Nessuna perdita, nessun conflitto da mostrare.
                    assert_eq!(one(&mac, "SELECT COUNT(*) FROM _sync_conflicts WHERE tbl = 'program_exercises'"), 0);
                }
            }
        }
    }
}

/// Le due parti cambiate da entrambi: vince la più recente di ciascuna, l'altra resta nello storico.
#[test]
fn the_same_part_changed_twice_keeps_the_loser() {
    let (server, phone, mac, _, _) = trio();
    exec(&server, "UPDATE program_exercises SET sets = 5, load_kg = 111 WHERE position = 1");
    later(&phone, 60_000);
    exec(&phone, "UPDATE program_exercises SET sets = 6 WHERE position = 1");
    later(&mac, 600_000);
    exec(&mac, "UPDATE program_exercises SET load_kg = 90 WHERE position = 1");
    settle_all(&[&server, &phone, &mac]);
    for c in [&server, &phone, &mac] {
        assert_eq!((plan_rows(c)[0].1, plan_rows(c)[0].2), (6, 90.0));
        assert!(one(c, "SELECT COUNT(*) FROM _sync_conflicts WHERE tbl = 'program_exercises' AND loser_row LIKE '%111%'") > 0);
    }
}

/// Modifiche a caso su tre dispositivi, pacchetti in ritardo, ripetuti e fuori ordine: alla fine sono uguali, e ogni parte
/// ha il valore scritto per ultimo.
#[test]
fn random_edits_on_three_devices_always_converge() {
    for seed in 1..=25u64 {
        let (a, b, c, _, _) = trio();
        let all = [&a, &b, &c];
        let mut x = seed.wrapping_mul(0x9E37_79B9_7F4A_7C15);
        let mut rnd = |n: u64| { x ^= x << 13; x ^= x >> 7; x ^= x << 17; (x % n) as usize };
        let mut mail: Vec<(usize, Value)> = Vec::new();
        let (mut sets, mut load) = (2i64, 100.0f64);
        for k in 0..30 {
            let d = rnd(3);
            match rnd(6) {
                0 => { for q in all { later(q, 1000); } sets = 10 + k; exec(all[d], &format!("UPDATE program_exercises SET sets = {sets} WHERE position = 1")); }
                1 => { for q in all { later(q, 1000); } load = 200.0 + k as f64; exec(all[d], &format!("UPDATE program_exercises SET load_kg = {load} WHERE position = 1")); }
                2 => exec(all[d], "UPDATE program_exercises SET sets = sets WHERE position = 1"),
                3 => mail.push((d, export(all[d], 0))),
                _ => if !mail.is_empty() { let m = &mail[rnd(mail.len() as u64)]; if m.0 != d { apply_to(all[d], &m.1); } },
            }
        }
        settle_all(&all);
        for q in all { assert_eq!((plan_rows(q)[0].1, plan_rows(q)[0].2), (sets, load), "seme {seed}"); }
    }
}

/// Programma con un giorno C in più, su tre dispositivi.
fn trio_with_c() -> (Connection, Connection, Connection, i64) {
    let (server, phone, mac, id, _) = trio();
    let ex = json!([{ "name": "Squat", "sets": 2, "reps": "6-8" }]);
    let r = run(&server, "training.programs.apply", json!({ "dry_run": false, "program": { "id": id, "name": "Prova", "days": [
        { "name": "Uno", "exercises": ex }, { "name": "B", "exercises": ex }, { "name": "C", "exercises": ex }] } }));
    assert_eq!(r["applied"], true, "{r}");
    settle_all(&[&server, &phone, &mac]);
    (server, phone, mac, id)
}

fn days_of(c: &Connection) -> Vec<String> {
    rows(c, "SELECT name FROM program_days ORDER BY position, gid", []).unwrap().iter().map(|d| d["name"].as_str().unwrap().to_string()).collect()
}

/// Il programma di un dispositivo, salvato dall'interfaccia con una modifica al primo giorno.
fn save_first_day(c: &Connection, sets: i64) {
    let mut p = run(c, "training.programs.get", json!({ "id": one(c, "SELECT id FROM programs WHERE name = 'Prova'") }));
    p["days"][0]["exercises"][0]["sets"] = json!(sets);
    run(c, "training.programs.save", p);
}

#[test]
fn a_deleted_day_or_program_does_not_come_back_when_another_day_is_saved() {
    for phone_first in [false, true] {
        let (server, phone, mac, _) = trio_with_c();
        exec(&mac, "DELETE FROM program_days WHERE name = 'C'");
        later(&phone, 60_000);
        save_first_day(&phone, 5);
        if phone_first { give(&phone, &server); give(&phone, &mac); } else { give(&mac, &server); give(&mac, &phone); }
        settle_all(&[&server, &phone, &mac]);
        for c in [&server, &phone, &mac] {
            assert_eq!(days_of(c), ["Uno", "B"]);
            assert_eq!(plan_rows(c)[0].1, 5);
        }
        // Anche se il telefono ha proprio cambiato nome al giorno tolto.
        let (server, phone, mac, _) = trio_with_c();
        exec(&mac, "DELETE FROM program_days WHERE name = 'C'");
        later(&phone, 60_000);
        exec(&phone, "UPDATE program_days SET name = 'C bis' WHERE name = 'C'");
        if phone_first { give(&phone, &server); }
        settle_all(&[&server, &phone, &mac]);
        for c in [&server, &phone, &mac] { assert_eq!(days_of(c), ["Uno", "B"]); }
        // Un programma intero, mentre il telefono ne attiva un altro o lo salva.
        let (server, phone, mac, id) = trio_with_c();
        exec(&mac, "DELETE FROM programs");
        later(&phone, 60_000);
        save_first_day(&phone, 5);
        run(&phone, "training.programs.save", json!({ "name": "Altro", "activate": true, "days": [{ "name": "X", "exercises": [{ "exercise_id": one(&phone, "SELECT MIN(id) FROM exercises"), "sets": 2, "reps_min": 5, "reps_max": 5 }] }] }));
        if phone_first { give(&phone, &server); }
        settle_all(&[&server, &phone, &mac]);
        for c in [&server, &phone, &mac] {
            assert_eq!(one(c, "SELECT COUNT(*) FROM programs"), 1, "{id}");
            assert_eq!(days_of(c), ["X"]);
        }
    }
}

/// Salvare senza cambiare nulla non riscrive né il programma né i giorni.
#[test]
fn saving_or_activating_rewrites_only_what_changes() {
    let (server, _, _, id) = trio_with_c();
    let all = "SELECT (SELECT group_concat(gid || hlc) FROM programs) || (SELECT group_concat(gid || hlc) FROM program_days)";
    let p = run(&server, "training.programs.get", json!({ "id": id }));
    run(&server, "training.programs.save", p);
    let before = text(&server, all);
    let p = run(&server, "training.programs.get", json!({ "id": id }));
    run(&server, "training.programs.save", p);
    run(&server, "training.programs.activate", json!({ "id": id }));
    assert_eq!(text(&server, all), before);
}

/// Una seduta di un giorno che altrove è stato tolto non si perde: resta nello storico, senza giorno.
#[test]
fn a_workout_of_a_removed_day_is_kept_everywhere() {
    let (server, phone, mac, id) = trio_with_c();
    rewrite(&server, id, &[("Squat", 3)]);
    train(&phone, one(&phone, "SELECT id FROM program_days WHERE name = 'C'"));
    give(&phone, &server);
    assert_eq!(one(&server, "SELECT COUNT(*) FROM workouts WHERE status = 'done'"), 1, "il telefono non sa ancora che il giorno non c'è più");
    give(&server, &phone);
    settle_all(&[&server, &phone, &mac]);
    for c in [&server, &phone, &mac] {
        assert_eq!(days_of(c), ["Uno"]);
        assert_eq!((one(c, "SELECT COUNT(*) FROM workouts WHERE status = 'done' AND program_day_id IS NULL"), one(c, "SELECT COUNT(*) FROM workout_sets WHERE done = 1")), (1, 2));
    }
}

/// Due dispositivi attivano due programmi diversi: alla fine uno solo è attivo, lo stesso per tutti.
#[test]
fn only_one_program_stays_active() {
    let (server, phone, mac, id) = trio_with_c();
    for n in ["Due", "Tre", "Quattro"] { run(&server, "training.programs.duplicate", json!({ "id": id, "name": n })); }
    settle_all(&[&server, &phone, &mac]);
    let nth = |c: &Connection, k: i64| one(c, &format!("SELECT id FROM programs WHERE name != 'Prova' ORDER BY gid LIMIT 1 OFFSET {k}"));
    run(&phone, "training.programs.activate", json!({ "id": nth(&phone, 0) }));
    later(&mac, 60_000);
    run(&mac, "training.programs.activate", json!({ "id": nth(&mac, 1) }));
    later(&server, 120_000);
    run(&server, "training.programs.activate", json!({ "id": nth(&server, 2) }));
    settle_all(&[&server, &phone, &mac]);
    for c in [&server, &phone, &mac] {
        assert_eq!(one(c, "SELECT COUNT(*) FROM programs WHERE active = 1"), 1);
        assert_eq!(one(c, "SELECT id FROM programs WHERE active = 1"), nth(c, 2));
    }
}

/// Dispositivo azzerato, backup reimportato, ricollegato: ciò che intanto è stato tolto altrove non torna a metà.
#[test]
fn a_reimported_backup_does_not_bring_back_half_a_program() {
    let (server, phone, mac, id) = trio_with_c();
    let dump = run(&phone, "system.export_all", json!({}));
    rewrite(&server, id, &[("Leg curl", 2)]);
    settle_all(&[&server, &phone, &mac]);
    run(&phone, "system.reset_all", json!({}));
    later(&phone, 60_000);
    run(&phone, "system.import_all", dump);
    settle_all(&[&server, &phone, &mac]);
    for c in [&server, &phone, &mac] {
        assert_eq!(days_of(c), ["Uno"]);
        assert_eq!(names(&plan_rows(c)), ["Leg curl"]);
        assert_eq!(one(c, "SELECT COUNT(*) FROM programs"), 1);
    }
}

/// Chi ha la versione precedente dell'app non manda gli orologi delle due parti e non conosce quelli che riceve:
/// le sue modifiche valgono per la riga intera, e un suo pacchetto vecchio non disfa ciò che si è già unito.
#[test]
fn a_device_on_the_previous_version_does_not_undo_a_merge() {
    let strip = |mut p: Value| { for c in p["content"]["changes"].as_array_mut().unwrap() { c.as_object_mut().unwrap().remove("parts"); } p };
    let (server, phone, mac, id, day) = trio();
    train(&phone, day);
    let old = strip(export(&phone, 0));
    rewrite(&server, id, &[("Squat", 4), ("Leg curl", 2), ("Lat machine", 2)]);
    give(&phone, &server);
    give(&server, &mac);
    for c in [&server, &mac] {
        apply_to(c, &old);
        assert_eq!((plan_rows(c)[0].1, plan_rows(c)[0].2), (4, 102.5));
    }
    // Il telefono vecchio si aggiorna: prima riceve la riga unita come una modifica qualunque, poi riprende a scrivere.
    apply_to(&phone, &strip(export(&server, 0)));
    assert_eq!((plan_rows(&phone)[0].1, plan_rows(&phone)[0].2), (4, 102.5));
    later(&phone, 120_000);
    exec(&phone, "UPDATE program_exercises SET load_kg = 110 WHERE position = 1");
    later(&server, 240_000);
    exec(&server, "UPDATE program_exercises SET sets = 5 WHERE position = 1");
    settle_all(&[&server, &phone, &mac]);
    for c in [&server, &phone, &mac] { assert_eq!((plan_rows(c)[0].1, plan_rows(c)[0].2), (5, 110.0)); }
}

/// Come nell'uso vero: scambi che mandano solo le novità dopo l'ultimo invio, sempre attraverso il server.
#[test]
fn incremental_exchanges_through_the_server_converge() {
    for seed in 1..=20u64 {
        let (server, phone, mac, _, _) = trio();
        let all = [&server, &phone, &mac];
        let last = |c: &Connection| one(c, "SELECT COALESCE(MAX(seq), 0) FROM _sync_log");
        // sent[a][b]: fin dove `a` ha già mandato a `b`.
        let mut sent = [[0i64; 3]; 3];
        for a in 0..3 { sent[a] = [last(all[a]); 3]; }
        let mut x = seed.wrapping_mul(0x9E37_79B9_7F4A_7C15);
        let mut rnd = |n: u64| { x ^= x << 13; x ^= x >> 7; x ^= x << 17; (x % n) as usize };
        let (mut sets, mut load) = (2i64, 100.0f64);
        let mut push = |a: usize, b: usize| { let p = export(all[a], sent[a][b]); sent[a][b] = p["cursor"].as_i64().unwrap(); apply_to(all[b], &p); };
        for k in 0..40 {
            let d = rnd(3);
            match rnd(4) {
                0 => { for q in all { later(q, 1000); } sets = 10 + k; exec(all[d], &format!("UPDATE program_exercises SET sets = {sets} WHERE position = 1")); }
                1 => { for q in all { later(q, 1000); } load = 200.0 + k as f64; exec(all[d], &format!("UPDATE program_exercises SET load_kg = {load} WHERE position = 1")); }
                _ => { let d = 1 + rnd(2); if rnd(2) == 0 { push(d, 0) } else { push(0, d) } }
            }
        }
        for _ in 0..4 { for (a, b) in [(1, 0), (2, 0), (0, 1), (0, 2)] { push(a, b); } }
        for q in all {
            assert_eq!((plan_rows(q)[0].1, plan_rows(q)[0].2), (sets, load), "seme {seed}");
            same(all[0], q);
        }
    }
}

/// Giorni e programmi tolti, modificati, rinominati a caso su tre dispositivi, con scambi solo delle novità.
#[test]
fn random_removals_converge_and_never_come_back() {
    for seed in 1..=20u64 {
        let (server, phone, mac, _) = trio_with_c();
        let all = [&server, &phone, &mac];
        let mut x = seed.wrapping_mul(0xD1B5_4A32_D192_ED03);
        let mut rnd = |n: u64| { x ^= x << 13; x ^= x >> 7; x ^= x << 17; (x % n) as usize };
        let mut gone: Vec<&str> = Vec::new();
        for k in 0..25 {
            let d = rnd(3);
            for q in all { later(q, 500); }
            match rnd(6) {
                0 if k > 5 && gone.len() < 2 => {
                    let n = ["B", "C"][rnd(2)];
                    if one(all[d], &format!("SELECT COUNT(*) FROM program_days WHERE name = '{n}'")) > 0 { exec(all[d], &format!("DELETE FROM program_days WHERE name = '{n}'")); gone.push(n); }
                }
                1 => save_first_day(all[d], 3 + rnd(5) as i64),
                2 => exec(all[d], "UPDATE program_days SET position = position; UPDATE programs SET goal = goal"),
                3 => exec(all[d], &format!("UPDATE program_exercises SET load_kg = {k}, rest_s = {k}")),
                _ => { let e = rnd(3); if e != d { give(all[d], all[e]); } }
            }
        }
        settle_all(&all);
        for q in all { for n in &gone { assert!(!days_of(q).iter().any(|x| x == n), "seme {seed}: {n} è tornato"); } }
    }
}

/// Per qualche ora un dispositivo può restare sulla versione precedente: quello che manda e quello che riceve è senza
/// gli orologi delle due parti, e può fare da tramite fra due dispositivi aggiornati. Qui si chiede solo che alla fine
/// siano tutti uguali e fermi: quali valori restino, con una versione vecchia in mezzo, non è garantito.
#[test]
fn a_device_left_on_the_previous_version_still_converges() {
    for old in 0..3 {
        for relay in [false, true] {
            for seed in 1..=12u64 {
                let (server, phone, mac, _, _) = trio();
                let all = [&server, &phone, &mac];
                let packet = |a: usize, b: usize| {
                    let mut p = export(all[a], 0);
                    if a == old || b == old { for c in p["content"]["changes"].as_array_mut().unwrap() { c.as_object_mut().unwrap().remove("parts"); } }
                    p
                };
                // `relay`: i due aggiornati si parlano solo attraverso quello vecchio.
                let pairs: Vec<(usize, usize)> = (0..3).flat_map(|a| (0..3).map(move |b| (a, b))).filter(|(a, b)| a != b && (!relay || *a == old || *b == old)).collect();
                let mut x = seed.wrapping_mul(0x9E37_79B9_7F4A_7C15);
                let mut rnd = |n: u64| { x ^= x << 13; x ^= x >> 7; x ^= x << 17; (x % n) as usize };
                let mut mail: Vec<(usize, Value)> = Vec::new();
                for k in 0..30 {
                    let d = rnd(3);
                    match rnd(5) {
                        0 => { for q in all { later(q, 1000); } exec(all[d], &format!("UPDATE program_exercises SET sets = {} WHERE position = 1", 10 + k)); }
                        1 => { for q in all { later(q, 1000); } exec(all[d], &format!("UPDATE program_exercises SET load_kg = {} WHERE position = 1", 200 + k)); }
                        2 => { let (a, b) = pairs[rnd(pairs.len() as u64)]; mail.push((b, packet(a, b))); }
                        _ => if !mail.is_empty() { let (b, p) = &mail[rnd(mail.len() as u64)]; apply_to(all[*b], p); },
                    }
                }
                for _ in 0..8 { for (a, b) in &pairs { apply_to(all[*b], &packet(*a, *b)); } }
                let what = format!("vecchio {old}, tramite {relay}, seme {seed}");
                for (a, b) in &pairs {
                    let r = apply_to(all[*b], &packet(*a, *b));
                    assert_eq!((&r["applied"], &r["conflicts"], &r["pending"]), (&json!(0), &json!(0), &json!(0)), "{what}: {r}");
                }
                for q in all { assert_eq!(content_of(all[0]), content_of(q), "{what}"); }
            }
        }
    }
}

/// Un esercizio tolto da una seduta in corso sul telefono sparisce anche dall'altro dispositivo, e la seduta resta una sola.
#[test]
fn an_exercise_removed_from_a_live_workout_travels() {
    let (server, phone, _, day) = shared_program();
    later(&phone, 60_000);
    let w = run(&phone, "training.workout.start", json!({ "program_day_id": day }));
    settle(&server, &phone);
    assert_eq!(one(&server, "SELECT COUNT(DISTINCT exercise_id) FROM workout_sets"), 3);
    let ex = w["exercises"][1]["exercise_id"].clone();
    run(&phone, "training.workout.remove_exercise", json!({ "workout_id": w["id"], "exercise_id": ex }));
    settle(&server, &phone);
    for c in [&server, &phone] {
        assert_eq!(one(c, "SELECT COUNT(DISTINCT exercise_id) FROM workout_sets"), 2);
        assert_eq!(one(c, "SELECT COUNT(*) FROM workouts"), 1);
    }
}

/// Una serie spostata sul telefono ha lo stesso ordine sull'altro dispositivo.
#[test]
fn a_set_moved_in_a_live_workout_travels() {
    let (server, phone, _, day) = shared_program();
    later(&phone, 60_000);
    let w = run(&phone, "training.workout.start", json!({ "program_day_id": day }));
    settle(&server, &phone);
    let sets = w["exercises"][0]["sets"].as_array().unwrap();
    let (first, last) = (sets[0]["id"].clone(), sets[sets.len() - 1]["id"].clone());
    let position = |c: &_| one(c, &format!("SELECT COUNT(*) FROM workout_sets x, workout_sets y WHERE y.id = {last} AND x.workout_id = y.workout_id AND x.exercise_id = y.exercise_id AND x.set_index < y.set_index"));
    later(&phone, 60_000);
    run(&phone, "training.set.move", json!({ "id": last, "onto": first }));
    settle(&server, &phone);
    for c in [&server, &phone] { assert_eq!(position(c), 0); }
}

/// Una voce stimata modificata da un dispositivo con la versione precedente (che non
/// conosce `grams` ed `estimated`) non deve azzerare quei due valori sugli altri dispositivi. Caso inventato.
#[test]
fn an_older_device_editing_an_estimate_does_not_erase_its_grams() {
    fn strip(v: &mut Value) {
        match v {
            Value::Object(m) => {
                if m.contains_key("label") && m.contains_key("kcal") {
                    m.remove("grams");
                    m.remove("estimated");
                }
                m.values_mut().for_each(strip);
            }
            Value::Array(a) => a.iter_mut().for_each(strip),
            _ => {}
        }
    }
    let (new, old) = (dev(), dev());
    run(&new, "nutrition.diary.quick_save", json!({ "date": "2026-12-05", "meal": "Pranzo", "label": "Panino inventato (stima)",
        "grams": 200, "estimated": true, "kcal": 500, "protein": 20, "carbs": 60, "fat": 20 }));
    let mut sent = export(&new, 0);
    assert!(sent.to_string().contains("\"grams\""), "premessa: il pacchetto porta i grammi");
    strip(&mut sent);
    assert!(!sent.to_string().contains("\"grams\""), "premessa: il vecchio non li vede");
    apply_to(&old, &sent);
    assert_eq!(one(&old, "SELECT COUNT(*) FROM quick_entries WHERE grams IS NULL AND estimated = 0"), 1);
    later(&old, 1000);
    exec(&old, "UPDATE quick_entries SET label = 'Panino corretto (stima)', kcal = 450");
    let mut back = export(&old, 0);
    strip(&mut back);
    assert!(!back.to_string().contains("\"grams\""), "premessa: il vecchio non li rimanda");
    apply_to(&new, &back);
    assert_eq!(text(&new, "SELECT label FROM quick_entries"), "Panino corretto (stima)", "la modifica del vecchio deve arrivare");
    assert_eq!(text(&new, "SELECT grams FROM quick_entries"), "200.0", "i grammi sono stati azzerati dal dispositivo vecchio");
    assert_eq!(one(&new, "SELECT estimated FROM quick_entries"), 1, "la natura di stima è stata azzerata");
}


// ---------- Psiche ----------

/// Lo stesso giorno e lo stesso piano scritti su due dispositivi sono la stessa riga: vince l'ultimo, e arrivano uguali.
#[test]
fn the_same_psyche_day_and_plan_on_two_devices_become_one() {
    let (a, b) = (dev(), dev());
    run(&a, "mind.checkin.save", json!({ "date": "2026-12-05", "stress": 2, "note": "telefono, caso inventato" }));
    run(&a, "mind.plan.save", json!({ "what_helps": "passeggiata inventata" }));
    later(&b, 60_000);
    run(&b, "mind.checkin.save", json!({ "date": "2026-12-05", "stress": 4, "note": "Mac, caso inventato" }));
    run(&b, "mind.plan.save", json!({ "what_helps": "telefonata inventata" }));
    for _ in 0..2 {
        let (ra, rb) = swap(&a, &b);
        assert_eq!((&ra["pending"], &rb["pending"]), (&json!(0), &json!(0)), "{ra} {rb}");
    }
    for c in [&a, &b] {
        assert_eq!(one(c, "SELECT COUNT(*) FROM mind_checkins"), 1);
        assert_eq!(run(c, "mind.checkin.get", json!({ "date": "2026-12-05" }))["checkin"]["stress"], 4);
        assert_eq!(run(c, "mind.plan.get", json!({}))["plan"]["what_helps"], "telefonata inventata");
    }
}

/// L'archivio del server (12-12) ha `erase_cut` al posto di `daily_on`: si apre, non perde nulla e arriva allo schema di oggi.
#[test]
fn the_server_archive_with_the_other_migration_order_opens() {
    let c = dev();
    run(&c, "system.load_demo", json!({}));
    exec(&c, "ALTER TABLE _sync_peers DROP COLUMN slot; ALTER TABLE _sync_link DROP COLUMN mind_on; ALTER TABLE _sync_link DROP COLUMN mind_seen; ALTER TABLE _sync_link DROP COLUMN daily_on; ALTER TABLE _sync_link DROP COLUMN daily_seen; ALTER TABLE _sync_link DROP COLUMN settled;
        ALTER TABLE _sync_link DROP COLUMN given_ready; DROP TABLE _sync_return; DROP TABLE _sync_given; DROP TABLE _sync_refused; DELETE FROM migrations WHERE area = 'sync' AND version > 6; UPDATE _sync_link SET erase_cut = 'taglio-inventato';");
    let diary = one(&c, "SELECT COUNT(*) FROM diary");
    for _ in 0..2 {
        store::migrate(&c, true).unwrap();
    }
    assert_eq!(one(&c, "SELECT COUNT(*) FROM pragma_table_info('_sync_link') WHERE name IN ('daily_on', 'daily_seen', 'settled', 'erase_cut')"), 4);
    let n = "SELECT COUNT(*) FROM migrations WHERE area = 'sync'";
    assert_eq!(one(&c, n), one(&dev(), n));
    assert_eq!((text(&c, "SELECT erase_cut FROM _sync_link"), one(&c, "SELECT COUNT(*) FROM diary")), ("taglio-inventato".into(), diary));
}

// ---------- Stati del diario e note di contesto ----------

/// Un telefono non aggiornato conferma un pasto previsto: manda solo `planned`, senza `status`. Qui deve risultare mangiato.
#[test]
fn a_planned_meal_confirmed_on_an_old_version_counts_as_eaten() {
    let (a, b) = (dev(), dev());
    let food = run(&a, "nutrition.foods.save", json!({ "name": "Inventato", "kcal": 100 }))["id"].clone();
    run(&a, "nutrition.diary.add", json!({ "date": "2026-12-01", "meal": "Cena", "planned": true, "items": [{ "food_id": food, "grams": 100 }] }));
    swap(&a, &b);
    later(&b, 1000);
    run(&b, "nutrition.diary.update", json!({ "id": one(&b, "SELECT id FROM diary"), "planned": false }));
    let mut p = export(&b, 0);
    for ch in p["content"]["changes"].as_array_mut().unwrap().iter_mut().filter(|c| c["tbl"] == "diary") {
        ch["row"].as_object_mut().unwrap().remove("status").expect("la versione nuova manda lo stato");
    }
    apply_to(&a, &p);
    let d = run(&a, "nutrition.diary.day", json!({ "date": "2026-12-01" }));
    assert_eq!((&d["totals"]["kcal"], &d["planned_kcal"]), (&json!(100.0), &json!(0.0)));
}

/// Aggiornare l'app non è modificare i dati: la migrazione non deve coprire ciò che l'altro dispositivo ha cambiato prima.
#[test]
fn a_data_migration_does_not_beat_a_real_change() {
    let c = dev();
    let food = run(&c, "nutrition.foods.save", json!({ "name": "Inventato", "kcal": 100 }))["id"].clone();
    run(&c, "nutrition.diary.add", json!({ "date": "2026-12-01", "meal": "Cena", "planned": true, "items": [{ "food_id": food, "grams": 100 }] }));
    let (clock, log) = (text(&c, "SELECT hlc FROM diary"), one(&c, "SELECT COUNT(*) FROM _sync_log"));
    // Torna alla versione prima degli stati (nutrizione 11) e riapre.
    let v = crate::nutrition::AREA.migrations.len();
    exec(&c, &format!("DROP INDEX diary_date_status; DROP INDEX quick_date_status; DROP TABLE diary_rewrites;
        ALTER TABLE diary DROP COLUMN status; ALTER TABLE quick_entries DROP COLUMN status;
        DELETE FROM migrations WHERE area = 'nutrition' AND version = {v};"));
    store::migrate(&c, true).unwrap();
    assert_eq!(text(&c, "SELECT status FROM diary"), "planned");
    assert_eq!((text(&c, "SELECT hlc FROM diary"), one(&c, "SELECT COUNT(*) FROM _sync_log")), (clock, log));
    assert_eq!(one(&c, "SELECT applying FROM _sync_clock"), 0, "i trigger tornano accesi");
}

/// Due agenti propongono insieme una modifica della stessa nota su due dispositivi: gli archivi devono finire uguali.
#[test]
fn two_proposals_made_apart_converge() {
    let (a, b) = (dev(), dev());
    let note = run(&a, "context.propose", json!({ "area": "nutrition", "kind": "preference", "title": "Prima", "preview": false }))["note"]["id"].clone();
    run(&a, "context.confirm", json!({ "id": note, "version": 1, "explicit": true }));
    swap(&a, &b);
    run(&a, "context.propose", json!({ "id": note, "title": "Dal telefono", "preview": false }));
    later(&b, 1000);
    run(&b, "context.propose", json!({ "id": note, "title": "Dal Mac", "preview": false }));
    for _ in 0..3 {
        swap(&a, &b);
    }
    same(&a, &b);
    assert_eq!(run(&a, "context.get", json!({ "id": note }))["pending"]["title"], "Dal Mac");
}

/// «Dimentica per sempre» vince su una modifica fatta altrove senza saperlo, e il testo non resta nemmeno fra i conflitti.
#[test]
fn forgetting_for_good_leaves_no_copy_anywhere() {
    let (a, b) = (dev(), dev());
    let note = run(&a, "context.propose", json!({ "area": "general", "kind": "note", "title": "Testo da cancellare", "preview": false }))["note"]["id"].clone();
    swap(&a, &b);
    run(&a, "context.forget", json!({ "id": note, "hard": true, "explicit": true, "preview": false }));
    later(&b, 1000);
    run(&b, "context.confirm", json!({ "id": note, "version": 1, "explicit": true }));
    for _ in 0..3 {
        swap(&a, &b);
    }
    for c in [&a, &b] {
        assert_eq!(one(c, "SELECT COUNT(*) FROM context_notes"), 0);
        assert!(!run(c, "sync.conflicts.list", json!({})).to_string().contains("Testo da cancellare"));
    }
}

/// Pacchetto di un dispositivo non aggiornato: le voci del diario senza `status` (o con `status: null`).
fn as_old(mut p: Value, null: bool) -> Value {
    for ch in p["content"]["changes"].as_array_mut().unwrap().iter_mut().filter(|c| c["tbl"] == "diary" && c["op"] == "put") {
        let row = ch["row"].as_object_mut().unwrap();
        row.remove("status");
        if null {
            row.insert("status".into(), Value::Null);
        }
    }
    p
}

/// F7: uno stato messo altrove (avanzato) e una conferma da un'app vecchia, più recente: in qualunque ordine arrivino,
/// tutti finiscono con la stessa voce. Il dispositivo che tiene lo stato di qui lo rimanda con un orologio nuovo.
#[test]
fn an_old_confirmation_and_a_status_set_elsewhere_end_the_same_everywhere() {
    for first_x in [true, false] {
        let (a, x, y, b) = (dev(), dev(), dev(), dev());
        let food = run(&a, "nutrition.foods.save", json!({ "name": "Inventato", "kcal": 100 }))["id"].clone();
        run(&a, "nutrition.diary.add", json!({ "date": "2026-12-01", "meal": "Cena", "planned": true, "items": [{ "food_id": food, "grams": 100 }] }));
        for d in [&x, &y, &b] {
            apply_to(d, &export(&a, 0));
        }
        later(&a, 5);
        run(&a, "nutrition.diary.update", json!({ "id": one(&a, "SELECT id FROM diary"), "status": "leftover" }));
        apply_to(&x, &export(&a, 0));
        later(&b, 50);
        run(&b, "nutrition.diary.update", json!({ "id": one(&b, "SELECT id FROM diary"), "planned": false }));
        let old = as_old(export(&b, 0), false);
        if first_x {
            apply_to(&x, &old);
            apply_to(&y, &old);
        } else {
            apply_to(&y, &old);
            apply_to(&x, &old);
        }
        for _ in 0..2 {
            swap(&x, &y);
            for d in [&x, &y] {
                apply_to(d, &as_old(export(&b, 0), false));
                apply_to(&b, &export(d, 0));
                swap(d, &a);
            }
        }
        for d in [&x, &y, &a] {
            same(d, &b);
            assert_eq!(text(d, "SELECT status FROM diary"), "leftover");
        }
    }
}

/// `status: null` esplicito vale come assente: la voce entra, non finisce fra i rifiutati.
#[test]
fn a_null_diary_status_counts_as_missing() {
    let (a, b) = (dev(), dev());
    let food = run(&a, "nutrition.foods.save", json!({ "name": "Inventato", "kcal": 100 }))["id"].clone();
    run(&a, "nutrition.diary.add", json!({ "date": "2026-12-01", "meal": "Cena", "items": [{ "food_id": food, "grams": 100 }] }));
    let r = apply_to(&b, &as_old(export(&a, 0), true));
    assert_eq!((&r["rejected"], text(&b, "SELECT status FROM diary")), (&json!(0), "eaten".to_string()), "{r}");
}

/// Ripristinare una versione del diario arrivata da un'app vecchia passa dalla stessa traduzione dello stato.
#[test]
fn restoring_an_old_diary_version_translates_its_status() {
    let (a, b) = (dev(), dev());
    let food = run(&a, "nutrition.foods.save", json!({ "name": "Inventato", "kcal": 100 }))["id"].clone();
    run(&a, "nutrition.diary.add", json!({ "date": "2026-12-01", "meal": "Cena", "planned": true, "items": [{ "food_id": food, "grams": 100 }] }));
    swap(&a, &b);
    run(&b, "nutrition.diary.update", json!({ "id": one(&b, "SELECT id FROM diary"), "grams": 150 }));
    later(&a, 1000);
    run(&a, "nutrition.diary.update", json!({ "id": one(&a, "SELECT id FROM diary"), "planned": false }));
    apply_to(&a, &as_old(export(&b, 0), false));
    let lost = conflicts(&a).into_iter().find(|c| c["tbl"] == "diary").expect("la versione del vecchio resta fra i conflitti");
    run(&a, "sync.conflicts.restore", json!({ "id": lost["id"] }));
    assert_eq!((one(&a, "SELECT planned FROM diary"), text(&a, "SELECT status FROM diary")), (1, "planned".to_string()));
}

/// Una migrazione «senza orologio» con i trigger veri accesi non stampa nulla, e lascia l'interruttore come l'ha trovato.
#[test]
fn a_quiet_migration_runs_under_real_triggers_and_restores_the_switch() {
    let c = dev();
    let ex = one(&c, "SELECT id FROM exercises LIMIT 1");
    exec(&c, &format!("INSERT INTO workouts (name, started_at, status) VALUES ('Seduta inventata', '2026-12-01T10:00:00', 'done');
        INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, set_type) VALUES ((SELECT id FROM workouts), {ex}, 1, 1, 'normal');"));
    assert_eq!(one(&c, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'trigger' AND name = 'sync_au_workout_sets'"), 1, "premessa: trigger veri");
    let v = crate::training::AREA.migrations.iter().position(|m| m.contains("-- senza orologio")).unwrap() + 1;
    for applying in [0, 1] {
        exec(&c, &format!("UPDATE workout_sets SET set_type = 'normal'; DELETE FROM migrations WHERE area = 'training' AND version = {v};
            UPDATE _sync_clock SET applying = {applying};"));
        let (clock, log) = (text(&c, "SELECT hlc FROM workout_sets"), one(&c, "SELECT COUNT(*) FROM _sync_log"));
        // Con l'interruttore già spento si guarda il solo ciclo delle migrazioni (`with_sync = false`): l'apertura completa poi
        // lo riaccende di proposito con `quiet`, che ripara un archivio rimasto a trigger spenti.
        store::migrate(&c, applying == 0).unwrap();
        assert_eq!(text(&c, "SELECT set_type FROM workout_sets"), "working");
        assert_eq!((text(&c, "SELECT hlc FROM workout_sets"), one(&c, "SELECT COUNT(*) FROM _sync_log")), (clock, log), "nessun orologio nuovo");
        assert_eq!(one(&c, "SELECT applying FROM _sync_clock"), applying, "l'interruttore torna com'era");
        exec(&c, "UPDATE _sync_clock SET applying = 0;");
    }
}

// ---------- Archivi con la prima stesura delle note ----------

/// Le tabelle delle note come le creava la prima stesura: `chiave` è la riga degli identificativi, che nella correzione del
/// giorno stesso aveva già perso l'`id` locale.
fn first_draft(c: &Connection, local_id: bool) {
    for t in ["context_note_heads", "context_health_note_heads", "context_note_erasures", "context_health_note_erasures", "context_notes", "context_health_notes"] {
        exec(c, &format!("DROP TABLE {t}"));
    }
    for t in ["context_notes", "context_health_notes"] {
        let (id, key) = if local_id { ("id INTEGER PRIMARY KEY, ", "UNIQUE") } else { ("", "PRIMARY KEY") };
        exec(c, &format!("CREATE TABLE {t} ({id}note_key TEXT NOT NULL, version INTEGER NOT NULL,
            supersedes_version INTEGER, kind TEXT NOT NULL, area TEXT NOT NULL, title TEXT NOT NULL, body TEXT,
            structured TEXT NOT NULL DEFAULT '{{}}', scope TEXT NOT NULL DEFAULT '{{}}',
            valid_from TEXT, valid_to TEXT, recurrence TEXT, exceptions TEXT NOT NULL DEFAULT '[]',
            priority INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL, status_before_forget TEXT,
            source TEXT NOT NULL, source_ref TEXT, confidence REAL, review_by TEXT,
            created_at TEXT NOT NULL, updated_at TEXT NOT NULL, confirmed_at TEXT, confirmed_by TEXT,
            {key} (note_key, version));"));
        if local_id {
            exec(c, &format!("CREATE INDEX {t}_key ON {t} (note_key, version);"));
        }
    }
    exec(c, "CREATE INDEX context_notes_status ON context_notes (status, area);");
    super::install(c).unwrap();
    let add = |t: &str, key: &str, v: i64, area: &str, status: &str, before: Option<&str>| {
        c.execute(
            &format!("INSERT INTO {t} (note_key, version, supersedes_version, kind, area, title, status, status_before_forget, source, created_at, updated_at)
                VALUES (?1, ?2, ?3, 'preference', ?4, ?5, ?6, ?7, 'user', '2026-12-17T10:00:00', '2026-12-17T10:00:00')"),
            rusqlite::params![key, v, (v > 1).then_some(v - 1), area, format!("{key} {v}"), status, before],
        ).unwrap();
    };
    add("context_notes", "ctx_a", 1, "nutrition", "superseded", None);
    add("context_notes", "ctx_a", 2, "nutrition", "confirmed", None);
    add("context_notes", "ctx_b", 1, "training", "proposed", None);
    add("context_notes", "ctx_c", 1, "nutrition", "forgotten", Some("confirmed"));
    add("context_health_notes", "ctx_s", 1, "health", "forgotten", Some("confirmed"));
    add("context_health_notes", "ctx_t", 1, "health", "confirmed", None);
}

fn note_status(c: &Connection, id: &str) -> Value {
    run(c, "context.get", json!({ "id": id }))["note"]["status"].clone()
}

#[cfg(not(feature = "store"))] // La versione pubblica scarta e non mostra Salute: la prova equivalente è in sync/tests_store.rs.
#[test]
fn first_draft_notes_are_carried_over_once() {
    for local_id in [true, false] {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("pr5.sqlite");
        let p = path.to_str().unwrap();
        first_draft(&store::open(p).unwrap(), local_id);
        let c = store::open(p).unwrap();
        for (id, status) in [("ctx_a", "confirmed"), ("ctx_b", "proposed"), ("ctx_c", "forgotten"), ("ctx_s", "forgotten"), ("ctx_t", "confirmed")] {
            assert_eq!(note_status(&c, id), status, "{id}");
        }
        assert_eq!(run(&c, "context.get", json!({ "id": "ctx_a" }))["note"]["version"], 2);
        // Stessa forma di un archivio nuovo, indici e trigger compresi.
        let shape = |c: &Connection| rows(c, "SELECT type, name, sql FROM sqlite_master WHERE tbl_name LIKE 'context!_%' ESCAPE '!' AND sql IS NOT NULL ORDER BY type, name", []).unwrap();
        assert_eq!(shape(&c), shape(&store::open(dir.path().join("nuovo.sqlite").to_str().unwrap()).unwrap()));
        assert_eq!(one(&c, "SELECT COUNT(*) FROM sqlite_master WHERE name = '_first_draft'"), 0);
        // Riaprire non cambia nulla.
        let (before, seq) = (content_of(&c), one(&c, "SELECT MAX(seq) FROM _sync_log"));
        drop(c);
        let c = store::open(p).unwrap();
        assert_eq!((content_of(&c), one(&c, "SELECT MAX(seq) FROM _sync_log")), (before, seq));
        // Ripristinare, eliminare per sempre e proporre funzionano.
        run(&c, "context.restore", json!({ "id": "ctx_c", "explicit": true }));
        assert_eq!(note_status(&c, "ctx_c"), "confirmed");
        run(&c, "context.forget", json!({ "id": "ctx_s", "hard": true, "explicit": true, "preview": false }));
        assert!(dispatch(&c, "context.get", &json!({ "id": "ctx_s" })).is_err());
        // Tutto arriva a un dispositivo nuovo.
        let b = dev();
        swap(&c, &b);
        same(&c, &b);
        assert_eq!(note_status(&b, "ctx_a"), "confirmed");
    }
}

/// Due dispositivi con le stesse note, aggiornati in momenti diversi: nessun doppione né conflitto, e lo stato vecchio di
/// chi si aggiorna dopo non copre ciò che l'altro ha fatto intanto.
#[test]
fn two_first_draft_archives_converge() {
    let dir = tempfile::tempdir().unwrap();
    let (pa, pb) = (dir.path().join("a.sqlite"), dir.path().join("b.sqlite"));
    {
        let c = store::open(pa.to_str().unwrap()).unwrap();
        first_draft(&c, true);
        exec(&c, "PRAGMA wal_checkpoint(TRUNCATE);");
    }
    std::fs::copy(&pa, &pb).unwrap();
    let a = store::open(pa.to_str().unwrap()).unwrap();
    run(&a, "context.restore", json!({ "id": "ctx_c", "explicit": true }));
    let b = store::open_plain(pb.to_str().unwrap()).unwrap();
    super::new_device(&b).unwrap();
    drop(b);
    let b = store::open(pb.to_str().unwrap()).unwrap();
    swap(&a, &b);
    swap(&a, &b);
    same(&a, &b);
    assert_eq!((note_status(&a, "ctx_c"), note_status(&b, "ctx_c")), (json!("confirmed"), json!("confirmed")));
    assert_eq!(one(&b, "SELECT COUNT(*) FROM context_notes"), 4);
    assert!(conflicts(&a).is_empty() && conflicts(&b).is_empty());
}

/// Un archivio già nella forma di adesso non viene toccato.
#[test]
fn an_archive_of_today_is_left_alone() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("oggi.sqlite");
    let c = store::open(path.to_str().unwrap()).unwrap();
    run(&c, "context.propose", json!({ "kind": "preference", "area": "nutrition", "title": "Nota inventata", "preview": false }));
    let all = |c: &Connection| (rows(c, "SELECT name, sql FROM sqlite_master ORDER BY name", []).unwrap(), content_of(c), one(c, "SELECT MAX(seq) FROM _sync_log"));
    let before = all(&c);
    crate::context::upgrade_first_draft(&c).unwrap();
    assert!(all(&c) == before);
    drop(c);
    assert!(all(&store::open(path.to_str().unwrap()).unwrap()) == before);
}

/// Diagnosi: dove una sola riga vale per tutto il giorno, due aggiunte fatte lontano dalla rete non si sommano. Resta l'ultima;
/// l'altra si trova in «Modifiche sovrascritte» e si può rimettere, ma il totale va corretto a mano.
#[test]
fn two_offline_additions_to_the_same_day_keep_only_the_last_one() {
    let (phone, mac) = (dev(), dev());
    let add = |c: &Connection, ml: i64| run(c, "nutrition.water.add", json!({ "date": "2026-12-20", "ml": ml }));
    let ml = |c: &Connection| one(c, "SELECT CAST(ml AS INTEGER) FROM water WHERE date = '2026-12-20'");
    add(&phone, 500);
    swap(&phone, &mac);
    assert_eq!((ml(&phone), ml(&mac)), (500, 500));
    add(&phone, 250);
    later(&mac, 60_000);
    add(&mac, 300);
    swap(&phone, &mac);
    same(&phone, &mac);
    assert_eq!((ml(&phone), ml(&mac)), (800, 800), "la somma vera sarebbe 1050");
    assert!(conflicts(&phone).iter().any(|c| c["table"] == "water" || c["tbl"] == "water"), "{:?}", conflicts(&phone));
    // Voci del diario: ognuna è una riga sua, quindi restano tutte.
    for (c, name) in [(&phone, "Mela inventata"), (&mac, "Pane inventato")] {
        run(c, "nutrition.diary.quick_save", json!({ "date": "2026-12-20", "meal": "Pranzo", "label": name, "kcal": 100 }));
    }
    swap(&phone, &mac);
    same(&phone, &mac);
    assert_eq!(one(&mac, "SELECT COUNT(*) FROM quick_entries WHERE date = '2026-12-20'"), 2);
}

/// Tra le versioni da ripristinare non entrano impostazioni che si decidono solo qui, per esempio i permessi dell'IA.
#[test]
fn a_received_conflict_cannot_carry_settings_of_this_device() {
    let (a, b) = (dev(), dev());
    let mut p = export(&a, 0);
    let conflict = |key: &str| json!({ "ckey": format!("prova-{key}"), "tbl": "settings", "gid": format!("settings|{key}"), "kind": "concurrent", "detected_at": "2026-12-04T10:00:00",
        "loser_op": "put", "loser_hlc": "000000000000001.0000000000.x", "loser_origin": "x", "loser_row": json!({ "key": key, "value": "true" }).to_string() });
    p["content"]["conflicts"] = json!([conflict("mcp.enabled"), conflict("units.weight")]);
    apply_to(&b, &p);
    let got: Vec<Value> = conflicts(&b).iter().map(|c| c["gid"].clone()).collect();
    assert_eq!(got, [json!("settings|units.weight")]);
}

/// Un dispositivo con una versione precedente non conosce `quick_notes`: non si rompe, il resto arriva lo stesso, e dopo
/// l'aggiornamento chiede una volta tutto da capo e riceve anche le note.
#[cfg(not(feature = "store"))] // La versione pubblica scarta e non mostra Salute: la prova equivalente è in sync/tests_store.rs.
#[test]
fn quick_notes_reach_a_device_that_did_not_know_them() {
    let (new, old) = (dev(), dev());
    run(&new, "notes.save", json!({ "text": "corsa di 5 km", "area": "training" }));
    run(&new, "notes.save", json!({ "text": "pressione 121 su 79", "area": "health" }));
    run(&new, "nutrition.water.add", json!({ "date": "2026-12-26", "ml": 250 }));
    run(&new, "cardio.save", json!({ "sport": "swim", "started_at": "2026-12-26T07:00:00", "duration_s": 1800, "distance_m": 1000, "pool_m": 25 }));
    let packet = export(&new, 0);
    // Come lo legge la versione di prima: una tabella e delle colonne che non ha.
    let seen: Value = serde_json::from_str(&packet.to_string().replace("\"quick_notes\"", "\"tabella_futura\"").replace("\"sorted\"", "\"colonna_futura\"").replace("\"sport\"", "\"sport_futuro\"").replace("\"pool_m\"", "\"vasca_futura\"")).unwrap();
    assert!(seen.to_string().contains("tabella_futura"));
    apply_to(&old, &seen);
    assert_eq!(one(&old, "SELECT COUNT(*) FROM quick_notes"), 0);
    assert_eq!(one(&old, "SELECT COUNT(*) FROM journal WHERE text LIKE 'pressione%'"), 1);
    assert_eq!(one(&old, "SELECT CAST(SUM(ml) AS INTEGER) FROM water"), 250);
    assert_eq!(one(&old, "SELECT COUNT(*) FROM workouts WHERE kind = 'cardio' AND sport IS NULL"), 1);
    // Dopo l'aggiornamento gli altri rimandano tutto: i vuoti si riempiono, anche se la riga ha lo stesso orologio.
    apply_to(&old, &packet);
    assert_eq!(run(&old, "notes.list", json!({}))["open"], 2);
    assert_eq!(one(&old, "SELECT COUNT(*) FROM workouts WHERE sport = 'swim' AND pool_m = 25"), 1);
    same(&new, &old);
}

/// Lo stesso per i documenti di area e gli esami, nei due versi: il dispositivo vecchio non si rompe, non cancella
/// niente a quello nuovo, e aggiornandosi riceve tutto.
#[cfg(not(feature = "store"))] // La versione pubblica scarta e non mostra Salute: la prova equivalente è in sync/tests_store.rs.
#[test]
fn area_docs_and_lab_results_reach_a_device_that_did_not_know_them() {
    let (new, old) = (dev(), dev());
    let doc = run(&new, "docs.save", json!({ "area": "nutrition", "title": "Piano inventato", "file_path": "a.pdf", "file_type": "pdf", "device": "Mac di prova" }))["id"].clone();
    run(&new, "docs.tidy", json!({ "id": doc, "text": "Colazione inventata", "by": "Claude" }));
    let paper = run(&new, "health.documents.save", json!({ "title": "Referto inventato", "kind": "Referto", "date": "2026-12-01" }))["id"].clone();
    run(&new, "labs.save", json!({ "name": "Esame inventato", "value_text": "<0,5", "unit": "g/L", "date": "2026-12-01", "document_id": paper }));
    run(&new, "nutrition.water.add", json!({ "date": "2026-12-26", "ml": 250 }));
    let packet = export(&new, 0);
    let seen: Value = serde_json::from_str(&packet.to_string().replace("\"area_docs\"", "\"tabella_futura\"").replace("\"lab_results\"", "\"altra_futura\"")).unwrap();
    assert!(seen.to_string().contains("tabella_futura") && seen.to_string().contains("altra_futura"));
    apply_to(&old, &seen);
    assert_eq!((one(&old, "SELECT COUNT(*) FROM area_docs"), one(&old, "SELECT COUNT(*) FROM lab_results")), (0, 0));
    assert_eq!(one(&old, "SELECT CAST(SUM(ml) AS INTEGER) FROM water"), 250);
    assert_eq!(one(&old, "SELECT COUNT(*) FROM documents WHERE title = 'Referto inventato'"), 1);
    // Il vecchio scrive e manda il suo: al nuovo non manca niente.
    run(&old, "nutrition.water.add", json!({ "date": "2026-12-26", "ml": 100 }));
    apply_to(&new, &export(&old, 0));
    assert_eq!((one(&new, "SELECT COUNT(*) FROM area_docs"), one(&new, "SELECT COUNT(*) FROM lab_results")), (1, 1));
    assert_eq!(one(&new, "SELECT CAST(SUM(ml) AS INTEGER) FROM water"), 350);
    // Aggiornato, chiede tutto da capo.
    apply_to(&old, &export(&new, 0));
    assert_eq!(run(&old, "docs.get", json!({ "id": 1 }))["tidied"], "Colazione inventata");
    assert_eq!(run(&old, "labs.list", json!({}))[0]["document_title"], "Referto inventato");
    same(&new, &old);
}

/// Le cinque funzioni dei registri, nei due versi, con un dispositivo di prima e con un server dell'IA di prima: il vecchio scarta le tabelle
/// che non conosce, non le cancella a chi le ha, non le perde per strada (i blocchi li legge ognuno dalla casella) e aggiornandosi le riceve.
#[cfg(not(feature = "store"))]
#[test]
fn the_five_functions_reach_a_device_that_did_not_know_them() {
    const NEW: [&str; 7] = ["medicines", "medicine_doses", "about_me", "body_composition", "day_totals", "exercise_totals", "lab_favorites"];
    let (new, old, other) = (dev(), dev(), dev());
    let med = run(&new, "health.medicines.save", json!({ "name": "Farmaco inventato", "dose": "una", "other_days": [{ "days": [7], "dose": "mezza" }] }))["id"].clone();
    run(&new, "health.medicines.mark", json!({ "id": med, "date": "2026-12-01", "time": "08:00" }));
    run(&new, "labs.save", json!({ "name": "Esame inventato", "value_text": "4,2", "unit": "g/L", "date": "2026-12-01" }));
    run(&new, "labs.favorites.save", json!({ "on": true, "items": [{ "name": "Esame inventato", "unit": "g/L" }] }));
    let paper = run(&new, "health.documents.save", json!({ "title": "Referto inventato", "kind": "Referto", "date": "2026-12-01" }))["id"].clone();
    run(&new, "health.about.save", json!({ "kind": "allergy", "text": "Voce inventata", "date": "2019-03", "document_id": paper }));
    run(&new, "health.composition.save", json!({ "date": "2026-11-01", "method": "Apparecchio inventato", "fat_pct": 18.5, "lean_kg": 58.2 }));
    run(&new, "nutrition.totals.save", json!({ "date": "2026-11-01", "source": "Fonte inventata", "kcal": 2000 }));
    run(&new, "training.totals.save", json!({ "date": "2026-11-01", "source": "Fonte inventata", "name": "Panca inventata", "sets": 3, "exercise_id": 1 }));
    let packet = export(&new, 0);
    let mut text = packet.to_string();
    for t in NEW {
        assert!(text.contains(&format!("\"tbl\":\"{t}\"")), "{t} non parte");
        text = text.replace(&format!("\"tbl\":\"{t}\""), &format!("\"tbl\":\"futura_{t}\""));
    }
    let count = |c: &Connection, t: &str| one(c, &format!("SELECT COUNT(*) FROM {t}"));
    let r = apply_to(&old, &serde_json::from_str(&text).unwrap());
    assert!(NEW.iter().all(|t| count(&old, t) == 0));
    // Ciò che conosce lo riceve: anche la percentuale di grasso, che sta in Misure.
    assert_eq!((one(&old, "SELECT COUNT(*) FROM body_metrics WHERE kind = 'body_fat'"), one(&old, "SELECT COUNT(*) FROM documents WHERE title = 'Referto inventato'")), (1, 1), "{r}");
    // Il vecchio scrive e rimanda tutto il suo: al nuovo non manca niente.
    run(&old, "nutrition.water.add", json!({ "date": "2026-12-26", "ml": 100 }));
    apply_to(&new, &export(&old, 0));
    assert!(NEW.iter().all(|t| count(&new, t) == 1));
    // Un altro dispositivo nuovo riceve dal nuovo, anche dopo aver parlato con il vecchio.
    apply_to(&other, &export(&old, 0));
    apply_to(&other, &packet);
    assert!(NEW.iter().all(|t| count(&other, t) == 1));
    same(&new, &other);
    // Aggiornato, chiede tutto da capo e lo riceve.
    apply_to(&old, &export(&new, 0));
    assert!(NEW.iter().all(|t| count(&old, t) == 1));
    assert_eq!(run(&old, "health.about.list", json!({}))[0]["document_title"], "Referto inventato");
    assert_eq!(run(&old, "health.composition.list", json!({}))[0]["fat_pct"], 18.5);
    assert_eq!(run(&old, "labs.favorites.list", json!({}))[0]["key"], "esame inventato|g/l");
    assert_eq!(run(&old, "health.medicines.history", json!({}))[0]["time"], "08:00");
    same(&new, &old);
}

/// La stessa fonte importata su due dispositivi non raddoppia i giorni.
#[test]
fn the_same_import_on_two_devices_is_one_row() {
    let (a, b) = (dev(), dev());
    for (c, kcal) in [(&a, 2000), (&b, 2100)] {
        // Nello stesso millesimo vincerebbe un dispositivo a caso.
        std::thread::sleep(std::time::Duration::from_millis(3));
        run(c, "nutrition.totals.save_many", json!({ "source": "Fonte inventata", "items": [{ "date": "2026-11-01", "kcal": kcal }] }));
        run(c, "training.totals.save_many", json!({ "source": "Fonte inventata", "items": [{ "date": "2026-11-01", "name": "Panca inventata", "sets": 3 }] }));
    }
    apply_to(&a, &export(&b, 0));
    apply_to(&b, &export(&a, 0));
    apply_to(&a, &export(&b, 0));
    for c in [&a, &b] {
        assert_eq!((one(c, "SELECT COUNT(*) FROM day_totals"), one(c, "SELECT COUNT(*) FROM exercise_totals"), one(c, "SELECT CAST(kcal AS INTEGER) FROM day_totals")), (1, 1, 2100));
    }
}

/// La disposizione dei riquadri viaggia, vale l'ultima modifica e non lascia «versioni diverse» da rivedere. Quello che questa
/// versione non conosce arriva intero dall'altra parte.
#[test]
fn a_shared_layout_travels_and_the_last_change_wins_without_a_conflict() {
    let (phone, mac) = (dev(), dev());
    let put = |c: &Connection, v: &str| run(c, "settings.set", json!({ "key": "layout.today", "value": v }));
    let get = |c: &Connection| run(c, "settings.get", json!({ "key": "layout.today" }))["value"].as_str().unwrap_or("").to_string();
    put(&mac, r#"{"id":"1","layout":"{\"order\":[\"adesso\",\"riquadro-futuro\"]}"}"#);
    swap(&phone, &mac);
    assert_eq!(get(&phone), get(&mac));
    assert!(get(&phone).contains("riquadro-futuro"));
    // Fuori rete, tutti e due: resta l'ultima, su entrambi.
    put(&phone, "prima");
    later(&mac, 60_000);
    put(&mac, "dopo");
    swap(&phone, &mac);
    same(&phone, &mac);
    assert_eq!((get(&phone).as_str(), get(&mac).as_str()), ("dopo", "dopo"));
    assert!(conflicts(&phone).is_empty() && conflicts(&mac).is_empty());
    // Una versione di prima, che non le conosce, può segnare un conflitto e mandarlo: qui non entra.
    mac.execute_batch("INSERT INTO _sync_conflicts (ckey, tbl, gid, kind, detected_at, loser_op, note) VALUES ('prova', 'settings', 'settings|layout.today', 'row', '2026-12-28', 'upsert', '');
        INSERT INTO _sync_log (tbl, gid, op, hlc, origin) SELECT '_conflict', 'prova', 'conflict', '', device FROM _sync_clock;").unwrap();
    assert_eq!(export(&mac, 0)["content"]["conflicts"].as_array().map_or(0, Vec::len), 1);
    swap(&phone, &mac);
    assert!(conflicts(&phone).is_empty());
    mac.execute("DELETE FROM _sync_conflicts", []).unwrap();
    // Le altre impostazioni si comportano come prima.
    run(&phone, "settings.set", json!({ "key": "units.weight", "value": "lb" }));
    run(&mac, "settings.set", json!({ "key": "units.weight", "value": "kg" }));
    swap(&phone, &mac);
    assert_eq!(conflicts(&phone).len() + conflicts(&mac).len() > 0, true);
}
