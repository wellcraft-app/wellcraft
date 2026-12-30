use crate::{dispatch, store};
use rusqlite::Connection;
use serde_json::{json, Value};

fn demo() -> Connection {
    let c = store::open(":memory:").unwrap();
    dispatch(&c, "system.load_demo", &json!({})).unwrap();
    c
}
fn run(c: &Connection, cmd: &str, a: Value) -> Value {
    dispatch(c, cmd, &a).unwrap_or_else(|e| panic!("{cmd}: {}", e.message))
}
fn fails(c: &Connection, cmd: &str, a: Value) -> String {
    dispatch(c, cmd, &a).expect_err(cmd).message
}
fn n(c: &Connection, t: &str) -> i64 {
    c.query_row(&format!("SELECT COUNT(*) FROM {t}"), [], |r| r.get(0)).unwrap()
}

#[test]
fn meals_win_over_an_imported_total() {
    let c = demo();
    // 4 dicembre: giorno con i pasti. 20 novembre: giorno vuoto. Il totale non ha i grassi.
    for d in ["2026-12-04", "2026-11-20"] {
        run(&c, "nutrition.totals.save", json!({ "date": d, "source": "Fonte inventata", "kcal": 1800, "protein": 100, "carbs": 200, "micros": { "Fibre (g)": 25 } }));
    }
    let l = run(&c, "nutrition.totals.list", json!({}));
    assert_eq!((l[0]["counts"].clone(), l[0]["has_meals"].clone(), l[1]["counts"].clone(), l[1]["micros"].clone()), (json!(false), json!(true), json!(true), json!({ "Fibre (g)": 25 })));
    let w = run(&c, "nutrition.week", json!({ "date": "2026-12-04" }));
    assert_eq!((w["days"][6]["kcal"].as_f64(), w["days"][6]["imported"].clone(), w["average_kcal"].clone()), (Some(1320.0), json!(false), run(&demo(), "nutrition.week", json!({ "date": "2026-12-04" }))["average_kcal"].clone()));
    let day = run(&c, "nutrition.diary.day", json!({ "date": "2026-12-04" }));
    assert_eq!((day["totals"]["kcal"].as_f64(), day["imported"]["kcal"].as_f64(), day["imported"]["counts"].clone()), (Some(1320.0), Some(1800.0), json!(false)));
    let w = run(&c, "nutrition.week", json!({ "date": "2026-11-21" }));
    assert_eq!((w["logged_days"].clone(), w["average_kcal"].as_f64(), w["days"][5]["fat"].clone(), w["days"][4]["logged"].clone()), (json!(1), Some(1800.0), Value::Null, json!(false)));
    let w = run(&c, "nutrition.diary.week", json!({ "date": "2026-11-20" }));
    assert_eq!((w["logged_days"].clone(), w["average_kcal"].as_f64()), (json!(1), Some(1800.0)));
    let b = run(&c, "nutrition.dashboard.get", json!({ "date": "2026-11-21" }));
    let line = b["week"].as_array().unwrap().iter().find(|x| x["date"] == "2026-11-20").unwrap().clone();
    assert_eq!((line["imported"].clone(), line["protein"].as_f64(), line["fat"].clone()), (json!(true), Some(100.0), Value::Null));
    // Un pasto scritto dopo: da lì vale il pasto.
    run(&c, "nutrition.diary.quick_save", json!({ "date": "2026-11-20", "meal": "Pranzo", "kcal": 500 }));
    assert_eq!(run(&c, "nutrition.week", json!({ "date": "2026-11-21" }))["average_kcal"].as_f64(), Some(500.0));
}

/// Il dispendio adattivo fa la media dei giorni con un'assunzione nota: un giorno conta una volta sola, con i pasti o con il totale.
#[test]
fn adaptive_expenditure_never_counts_a_day_twice() {
    let c = demo();
    let ask = |c: &Connection| run(c, "nutrition.energy.adaptive", json!({ "date": "2026-12-04" }));
    let before = ask(&c);
    run(&c, "nutrition.totals.save_many", json!({ "source": "Fonte inventata", "items": [{ "date": "2026-12-01", "kcal": 9000 }, { "date": "2026-12-02", "kcal": 9000 }] }));
    assert_eq!(ask(&c), before, "giorni con i pasti: il totale non cambia niente");
    let free = (1..=20).map(|k| format!("2026-11-{k:02}")).find(|d| run(&c, "nutrition.diary.day", json!({ "date": d }))["logged_meals"] == 0 && d.as_str() >= "2026-11-14").unwrap();
    run(&c, "nutrition.totals.save", json!({ "date": free, "source": "Fonte inventata", "kcal": 2173 }));
    run(&c, "nutrition.totals.save", json!({ "date": free, "source": "Altra fonte inventata", "kcal": 2173 }));
    let after = ask(&c);
    assert_eq!(after["logged_days"].as_i64().unwrap(), before["logged_days"].as_i64().unwrap() + 1, "{free}: due fonti, un giorno");
    assert_eq!(after["average_kcal"], before["average_kcal"]);
}

#[test]
fn importing_days_twice_updates() {
    let c = store::open(":memory:").unwrap();
    let go = |k: i64, preview: bool| run(&c, "nutrition.totals.save_many", json!({ "source": "Fonte inventata", "items": [{ "date": "2026-10-01", "kcal": k }, { "date": "2026-10-02", "kcal": k }], "preview": preview }));
    assert_eq!((go(2000, true), n(&c, "day_totals")), (json!({ "added": 2, "updated": 0 }), 0));
    assert_eq!((go(2000, false), go(2100, false), n(&c, "day_totals")), (json!({ "added": 2, "updated": 0 }), json!({ "added": 0, "updated": 2 }), 2));
    assert_eq!(run(&c, "nutrition.totals.list", json!({}))[0]["kcal"].as_f64(), Some(2100.0));
    for bad in [json!({ "date": "2026-10-03" }), json!({ "date": "ieri", "kcal": 1 }), json!({ "date": "2999-01-01", "kcal": 1 }), json!({ "date": "2026-10-03", "kcal": -1 }), json!({ "date": "2026-10-03", "kcal": 1, "source": "a|b" }), json!({ "date": "2026-10-03", "kcal": 1, "micros": { "x": "y" } })] {
        fails(&c, "nutrition.totals.save", bad);
    }
    assert!(fails(&c, "nutrition.totals.save_many", json!({ "source": "Fonte inventata", "items": [{ "date": "2026-10-05", "kcal": 1 }, { "date": "2026-10-06" }] })).starts_with("Riga 2:"));
    assert_eq!(n(&c, "day_totals"), 2);
    run(&c, "nutrition.totals.delete", json!({ "date": "2026-10-01", "source": "Fonte inventata" }));
    assert_eq!(n(&c, "day_totals"), 1);
}

#[test]
fn imported_training_is_shown_and_never_summed_twice() {
    let c = demo();
    let real = run(&c, "training.exercises.sessions", json!({ "id": 1 }));
    let day = real[0]["date"].clone();
    let row = |date: &Value, name: &str, kg: f64| json!({ "date": date, "name": name, "sets": 4, "reps": 32, "max_kg": kg, "volume_kg": 2000 });
    let items = json!([row(&day, "Panca inventata", 60.0), row(&json!("2026-10-01"), "Panca inventata", 90.0), row(&json!("2026-10-01"), "Senza legame", 10.0)]);
    assert_eq!(run(&c, "training.totals.save_many", json!({ "source": "Fonte inventata", "items": items })), json!({ "added": 3, "updated": 0 }));
    // Senza conferma resta il nome originale e nei grafici degli esercizi non entra.
    assert_eq!(run(&c, "training.exercises.sessions", json!({ "id": 1 })), real);
    let names = run(&c, "training.totals.names", json!({}));
    assert_eq!((names[0]["name"].as_str(), names[0]["days"].clone(), names[0]["exercise_id"].clone()), (Some("Panca inventata"), json!(2), Value::Null));
    assert_eq!(run(&c, "training.totals.link", json!({ "source": "Fonte inventata", "name": "Panca inventata", "exercise_id": 1 }))["linked"], 2);
    // Nel giorno con le serie vere resta un punto solo; l'altro giorno è dichiarato importato, senza massimale stimato.
    let s = run(&c, "training.exercises.sessions", json!({ "id": 1 }));
    assert_eq!(s.as_array().unwrap().len(), real.as_array().unwrap().len() + 1);
    assert_eq!((s[0]["date"].as_str(), s[0]["imported"].clone(), s[0]["e1rm"].clone(), s[0]["load_kg"].as_f64()), (Some("2026-10-01"), json!(true), Value::Null, Some(90.0)));
    let mine = run(&c, "training.exercises.mine", json!({}));
    let bench = mine.as_array().unwrap().iter().find(|x| x["id"] == 1).unwrap();
    assert_eq!((bench["points"][0]["imported"].clone(), bench["points"][0]["sets"].clone(), bench["points"][0]["reps"].clone()), (json!(true), json!(4), Value::Null));
    let h = run(&c, "training.exercises.history", json!({ "id": 1 }));
    assert_eq!((h["declared_max"].clone(), h["sets"].clone()), (json!({ "kg": 90.0, "date": "2026-10-01", "source": "Fonte inventata" }), run(&demo(), "training.exercises.history", json!({ "id": 1 }))["sets"].clone()));
    let d = run(&c, "training.totals.days", json!({}));
    assert_eq!((d[0]["date"].clone(), d[0]["counts"].clone(), d[1]["counts"].clone(), d[1]["exercises"].clone(), d[1]["sets"].clone()), (day, json!(false), json!(true), json!(2), json!(8)));
    // Un giorno nuovo della stessa fonte eredita il legame; importare di nuovo non lo perde.
    run(&c, "training.totals.save_many", json!({ "source": "Fonte inventata", "items": [row(&json!("2026-10-01"), "Panca inventata", 91.0), row(&json!("2026-10-08"), "Panca inventata", 80.0)] }));
    assert_eq!(run(&c, "training.totals.list", json!({ "exercise_id": 1 })).as_array().unwrap().len(), 3);
    run(&c, "training.totals.link", json!({ "source": "Fonte inventata", "name": "Panca inventata" }));
    assert_eq!(run(&c, "training.exercises.sessions", json!({ "id": 1 })), real);
}

#[test]
fn a_declared_load_still_has_to_be_beaten() {
    let c = demo();
    c.execute_batch("INSERT INTO workouts (id, name, kind, started_at, status) VALUES (90,'Spinta A','strength','2026-12-08T18:00:00','done');
        INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, load_kg, reps, done) VALUES (90,1,1,1,65,8,1);").unwrap();
    let records = || run(&c, "training.records.week", json!({ "date": "2026-12-10" }))["records"].as_array().unwrap().len();
    assert_eq!(records(), 1);
    run(&c, "training.totals.save", json!({ "date": "2026-10-01", "source": "Fonte inventata", "name": "Panca inventata", "exercise_id": 1, "max_kg": 80 }));
    assert_eq!(records(), 0);
}
