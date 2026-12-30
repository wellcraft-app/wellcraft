//! La copia fatta prima di sostituire i dati: intera anche se un altro programma scrive intanto, e provata prima di fidarsene.

use crate::{dispatch, store};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::cell::RefCell;

type Hook = Box<dyn FnMut(&str)>;
thread_local! { static HOOK: RefCell<Option<Hook>> = const { RefCell::new(None) }; }

/// Chiamata da `export_all` prima di ogni tabella: qui un'altra connessione può scrivere, sempre nello stesso punto.
pub(super) fn between(table: &str) {
    HOOK.with(|h| {
        if let Some(f) = h.borrow_mut().as_mut() {
            f(table)
        }
    });
}

fn run(c: &Connection, cmd: &str, a: Value) -> Value {
    dispatch(c, cmd, &a).unwrap_or_else(|e| panic!("{cmd}: {}", e.message))
}

/// Un archivio su disco aperto due volte, come l'app e il server MCP, con una scheda pronta.
fn two(name: &str) -> (Connection, Connection, std::path::PathBuf, i64) {
    let path = std::env::temp_dir().join(format!("wc-copia-{name}-{}.sqlite", std::process::id()));
    for end in ["", "-wal", "-shm"] {
        let _ = std::fs::remove_file(format!("{}{end}", path.display()));
    }
    let app = store::open(path.to_str().unwrap()).unwrap();
    run(&app, "system.load_demo", json!({}));
    app.execute("DELETE FROM workouts WHERE ended_at IS NULL", []).unwrap();
    let day = app.query_row("SELECT d.id FROM program_days d JOIN program_exercises e ON e.day_id = d.id LIMIT 1", [], |r| r.get(0)).unwrap();
    let ai = store::open(path.to_str().unwrap()).unwrap();
    (app, ai, path, day)
}

#[test]
fn a_copy_is_whole_even_if_someone_writes_meanwhile() {
    let (app, ai, path, day) = two("intera");
    let mut once = false;
    HOOK.with(|h| {
        *h.borrow_mut() = Some(Box::new(move |t| {
            if t == "workout_sets" && !once {
                once = true;
                run(&ai, "training.workout.start", json!({ "program_day_id": day }));
            }
        }))
    });
    let dump = run(&app, "system.export_all", json!({}));
    HOOK.with(|h| *h.borrow_mut() = None);
    let open: i64 = app.query_row("SELECT COUNT(*) FROM workouts WHERE ended_at IS NULL", [], |r| r.get(0)).unwrap();
    assert_eq!(open, 1, "l'altro programma ha scritto davvero, mentre la copia era in corso");
    let there = store::open(":memory:").unwrap();
    store::import_all(&there, &dump).unwrap_or_else(|e| panic!("la copia non si può importare: {}", e.message));
    let _ = std::fs::remove_file(path);
}

/// Prima di sostituire si prova la copia, e se intanto qualcuno ha scritto non si tocca niente.
#[test]
fn nothing_is_replaced_without_a_good_copy_of_what_is_there() {
    let (app, ai, path, _) = two("prova");
    let empty = json!({ "format": "wellcraft", "version": 1, "tables": {} });
    let count = |t: &str| app.query_row(&format!("SELECT COUNT(*) FROM {t}"), [], |r| r.get::<_, i64>(0)).unwrap();
    let copy = run(&app, "system.export_all", json!({}));
    let before = count("workouts");
    assert!(before > 0);
    // Una copia che non si può rimettere: manca la tabella da cui dipendono le altre.
    let mut broken = copy.clone();
    broken["tables"].as_object_mut().unwrap().remove("exercises");
    for (cmd, a) in [("system.replace_all", json!({ "dump": empty, "copy": broken })), ("system.replace_all", json!({ "dump": empty })), ("system.load_demo", json!({ "copy": broken }))] {
        assert_eq!(dispatch(&app, cmd, &a).unwrap_err().code, "no_copy", "{cmd}");
        assert_eq!(count("workouts"), before);
    }
    // Un altro programma scrive dopo la copia: la sua riga non è nella copia, quindi ci si ferma.
    run(&ai, "notes.save", json!({ "text": "Scritta intanto, inventata" }));
    for (cmd, a) in [("system.replace_all", json!({ "dump": empty, "copy": copy })), ("system.load_demo", json!({ "copy": copy }))] {
        assert_eq!(dispatch(&app, cmd, &a).unwrap_err().code, "changed", "{cmd}");
        assert_eq!(count("workouts"), before);
    }
    // Un file da importare rovinato, con la copia buona: resta tutto.
    let copy = run(&app, "system.export_all", json!({}));
    assert!(dispatch(&app, "system.replace_all", &json!({ "dump": { "format": "wellcraft", "tables": { "workouts": [{ "boh": 1 }] } }, "copy": copy })).is_err());
    assert_eq!(count("workouts"), before);
    // I numeri interi che una copia scritta dall'app riporta senza virgola sono gli stessi.
    let text = serde_json::to_string(&copy).unwrap().replace(".0,", ",").replace(".0}", "}");
    run(&app, "system.replace_all", json!({ "dump": empty, "copy": serde_json::from_str::<Value>(&text).unwrap() }));
    assert_eq!(count("workouts"), 0);
    run(&app, "system.replace_all", json!({ "dump": copy, "copy": run(&app, "system.export_all", json!({})) }));
    assert_eq!(count("workouts"), before);
    let _ = std::fs::remove_file(path);
}
