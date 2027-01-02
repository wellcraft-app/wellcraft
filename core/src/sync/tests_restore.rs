//! Ripristino, cancellazione ovunque e orologio corretto: ciò che è stato tolto per sempre non torna, e una modifica nuova
//! non perde in silenzio contro una vecchia. Solo dati inventati.

use super::*;
use crate::{dispatch, store};

fn dev() -> Connection {
    let c = store::open(":memory:").unwrap();
    consent_for_tests(&c);
    c
}

fn run(c: &Connection, cmd: &str, args: Value) -> Value {
    dispatch(c, cmd, &args).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message))
}

fn text(c: &Connection, sql: &str) -> String {
    c.query_row(sql, [], |r| r.get::<_, Option<String>>(0)).unwrap().unwrap_or_default()
}

fn one(c: &Connection, sql: &str) -> i64 {
    c.query_row(sql, [], |r| r.get(0)).unwrap()
}

fn export(c: &Connection) -> Value {
    run(c, "sync.export_since", json!({ "since": 0 }))
}

fn apply_to(c: &Connection, packet: &Value) {
    run(c, "sync.apply", json!({ "packet": packet }));
}

/// Un archivio di prima della cancellazione non toglie la memoria di ciò che è stato eliminato per sempre.
#[test]
fn a_restore_never_brings_back_a_note_erased_for_good() {
    for area in ["general", "health"] {
        let (a, b) = (dev(), dev());
        let old = run(&a, "system.export_all", json!({}));
        let id = run(&a, "context.propose", json!({ "area": area, "kind": "note", "title": "Nota inventata", "preview": false, "source_client": "Prova" }))["note"]["id"].clone();
        run(&a, "context.confirm", json!({ "id": id, "version": 1, "explicit": true }));
        let with_note = run(&a, "system.export_all", json!({}));
        apply_to(&b, &export(&a));
        run(&a, "context.forget", json!({ "id": id, "hard": true, "explicit": true, "preview": false }));
        // Il file di prima non la contiene, quello dopo sì: in nessun caso la nota torna, né da sola né dall'altro dispositivo.
        for dump in [&old, &with_note] {
            run(&a, "system.import_all", dump.clone());
            assert!(!run(&a, "system.export_all", json!({})).to_string().contains("Nota inventata"), "{area}: torna dal file");
            apply_to(&a, &export(&b));
            assert!(!run(&a, "system.export_all", json!({})).to_string().contains("Nota inventata"), "{area}: torna dall'altro dispositivo");
        }
        apply_to(&b, &export(&a));
        assert!(!run(&b, "system.export_all", json!({})).to_string().contains("Nota inventata"), "{area}: l'altro dispositivo la dimentica");
    }
}

/// Dopo i dati di prova, ciò che arriva da un archivio vero è della persona: esce, e una versione altrui non lo sostituisce in silenzio.
#[test]
fn after_the_demo_an_imported_profile_is_the_persons_own() {
    let (a, b) = (dev(), dev());
    let set = |c: &Connection, cm: i64| run(c, "nutrition.profile.set", json!({ "height_cm": cm, "birth_year": 1990, "sex": "M", "activity": 1.4 }));
    set(&a, 170);
    apply_to(&b, &export(&a));
    set(&a, 185);
    let mine = run(&a, "system.export_all", json!({}));
    run(&a, "system.load_demo", json!({}));
    let demo = run(&a, "system.export_all", json!({}));
    run(&a, "system.import_all", mine);
    let out = export(&a);
    let sent = |p: &Value, t: &str| p["content"]["changes"].as_array().unwrap().iter().filter(|c| c["tbl"] == t && c["op"] == "put").count();
    assert_eq!(sent(&out, "profile"), 1, "il profilo importato esce");
    apply_to(&a, &export(&b));
    let height = one(&a, "SELECT CAST(height_cm AS INTEGER) FROM profile");
    let kept = run(&a, "sync.conflicts.list", json!({})).to_string();
    assert!(height == 185 || kept.contains("185"), "185 non si perde in silenzio: {height} {kept}");
    // I dati di prova, riportati da un file, restano dati di prova; anche da un file di prima, che non li segna.
    let mut unmarked = demo.clone();
    unmarked.as_object_mut().unwrap().remove("demo");
    for file in [unmarked, demo] {
        run(&a, "system.import_all", file);
        assert!(one(&a, "SELECT COUNT(*) FROM workouts") > 0);
        assert_eq!(sent(&export(&a), "workouts"), 0, "le sedute di prova non escono");
    }
}

/// «Cancella ovunque» porta via anche la corsa che si sta registrando, con le sue coordinate.
#[test]
fn erasing_everywhere_takes_the_run_being_recorded() {
    let c = dev();
    let key = super::seal::GroupKey::generate().unwrap();
    run(&c, "sync.link", json!({ "key": key.encode(), "group": "g1", "relay": "http://127.0.0.1:7077", "slot": "telefono" }));
    for (k, v) in [("run", r#"{"route":[[41.9,12.5]]}"#), ("rest", r#"{"until":"2026-12-28T10:00:00"}"#), ("run_map", "true"), ("program.draft.7", r#"{"name":"Bozza inventata"}"#)] {
        c.execute("INSERT OR REPLACE INTO training_state (key, value) VALUES (?1, ?2)", (k, v)).unwrap();
    }
    run(&c, "system.erase_everywhere", json!({}));
    assert_eq!(text(&c, "SELECT group_concat(key) FROM training_state WHERE key IN ('run', 'rest', 'program.draft.7')"), "", "la corsa in corso e la bozza sono andate via");
    assert_eq!(one(&c, "SELECT COUNT(*) FROM training_state WHERE key = 'run_map'"), 1, "la scelta sulla mappa resta: è di questo dispositivo");
}

/// L'orologio era avanti e torna giusto: la modifica nuova resta la più nuova, o si conserva fra i conflitti.
#[test]
fn a_healed_clock_never_loses_the_newest_edit() {
    let (a, b) = (dev(), dev());
    let ahead = |c: &Connection, min: i64| c.execute("UPDATE _sync_clock SET ms = ?1, ctr = 0", [now_ms() + min * 60_000]).unwrap();
    ahead(&a, 30);
    let id = run(&a, "nutrition.foods.save", json!({ "name": "V1 inventata", "kcal": 50 }))["id"].clone();
    apply_to(&b, &export(&a));
    let back = export(&b);
    ahead(&a, 180);
    run(&a, "nutrition.foods.save", json!({ "id": id, "name": "V2 inventata", "kcal": 50 }));
    heal_clock(&a).unwrap();
    apply_to(&a, &back);
    let (name, kept) = (text(&a, "SELECT name FROM foods WHERE name LIKE 'V%inventata'"), run(&a, "sync.conflicts.list", json!({})).to_string());
    assert!(name == "V2 inventata" || kept.contains("V2 inventata"), "V2 è sparita: {name} {kept}");
    apply_to(&b, &export(&a));
    assert_eq!(text(&b, "SELECT name FROM foods WHERE name LIKE 'V%inventata'"), name, "i due dispositivi sono d'accordo");
}

/// Le tabelle dei registri, una riga per ciascuna. Due hanno per identità la data e la fonte, come il profilo ne ha una sola.
#[cfg(not(feature = "store"))] // La versione pubblica non ha Salute.
const NEW: [&str; 7] = ["medicines", "medicine_doses", "about_me", "body_composition", "day_totals", "exercise_totals", "lab_favorites"];

#[cfg(not(feature = "store"))] // La versione pubblica non ha Salute.
fn fill_new(c: &Connection) {
    c.execute_batch(
        "INSERT INTO medicines (name, created_at) VALUES ('Farmaco inventato', '2026-12-01T08:00:00');
         INSERT INTO medicine_doses (medicine_id, date, taken_at, created_at) SELECT MAX(id), '2026-12-01', '2026-12-01T08:00:00', '2026-12-01T08:00:00' FROM medicines;
         INSERT INTO about_me (kind, text, created_at) VALUES ('allergy', 'Voce inventata', '2026-12-01T08:00:00');
         INSERT INTO body_composition (date, created_at) VALUES ('2026-12-01', '2026-12-01T08:00:00');
         INSERT INTO day_totals (date, source, kcal, created_at) VALUES ('2026-12-01', 'Fonte inventata', 2000, '2026-12-01T08:00:00');
         INSERT INTO exercise_totals (date, source, name, created_at) VALUES ('2026-12-01', 'Fonte inventata', 'Panca inventata', '2026-12-01T08:00:00');
         INSERT INTO lab_favorites (name, created_at) VALUES ('Esame inventato', '2026-12-01T08:00:00');",
    )
    .unwrap();
}

/// Anche le righe delle tabelle nuove, tornate da un archivio vero, sono della persona e non più di prova.
#[cfg(not(feature = "store"))] // La versione pubblica non ha Salute.
#[test]
fn after_the_demo_the_newer_tables_are_the_persons_own_too() {
    let a = dev();
    fill_new(&a);
    let mine = run(&a, "system.export_all", json!({}));
    run(&a, "system.load_demo", json!({}));
    fill_new(&a);
    mark_demo(&a).unwrap();
    assert!(one(&a, "SELECT COUNT(*) FROM _sync_local WHERE tbl IN ('day_totals', 'exercise_totals')") >= 2);
    run(&a, "system.import_all", mine);
    for t in NEW {
        assert_eq!(one(&a, &format!("SELECT COUNT(*) FROM {t}")), 1, "{t}");
        assert_eq!(one(&a, &format!("SELECT COUNT(*) FROM _sync_local WHERE tbl = '{t}' AND gid IN (SELECT gid FROM {t})")), 0, "{t}: resta segnata come di prova");
    }
}

/// «Cancella ovunque» svuota anche le tabelle nuove.
#[cfg(not(feature = "store"))] // La versione pubblica non ha Salute.
#[test]
fn erasing_everywhere_empties_the_newer_tables() {
    let c = dev();
    let key = super::seal::GroupKey::generate().unwrap();
    run(&c, "sync.link", json!({ "key": key.encode(), "group": "g1", "relay": "http://127.0.0.1:7077", "slot": "telefono" }));
    fill_new(&c);
    run(&c, "system.erase_everywhere", json!({}));
    for t in NEW {
        assert_eq!(one(&c, &format!("SELECT COUNT(*) FROM {t}")), 0, "{t}");
    }
}
