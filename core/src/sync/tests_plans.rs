//! Programmi di cardio e mobilità fra dispositivi, anche con una versione che non li conosce. Dati inventati.
use super::*;
use crate::{dispatch, store};

fn dev() -> Connection {
    store::open(":memory:").unwrap()
}
fn run(c: &Connection, cmd: &str, a: Value) -> Value {
    dispatch(c, cmd, &a).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message))
}
fn n(c: &Connection, sql: &str) -> i64 {
    c.query_row(sql, [], |r| r.get(0)).unwrap_or_else(|e| panic!("{sql}: {e}"))
}
fn export(c: &Connection) -> Value {
    run(c, "sync.export_since", json!({ "since": 0 }))
}
fn give(c: &Connection, packet: &Value) -> Value {
    run(c, "sync.apply", json!({ "packet": packet }))
}
fn swap(a: &Connection, b: &Connection) {
    let (pa, pb) = (export(a), export(b));
    give(a, &pb);
    give(b, &pa);
}
fn same(a: &Connection, b: &Connection) {
    let see = |c: &Connection| run(c, "sync.digest", json!({ "full": true }))["content"].clone();
    assert_eq!(see(a), see(b), "contenuti diversi");
}
fn plan(name: &str) -> Value {
    json!({ "area": "cardio", "name": name, "activate": true, "sessions": [{ "name": "Corsa facile", "sport": "run", "intent": "easy", "weekdays": [2] }, { "name": "Il lungo", "sport": "run", "intent": "long" }] })
}
/// Un pacchetto come lo leggerebbe la versione di prima: tabelle e colonne nuove hanno nomi che non conosce.
fn unknown(packet: &Value) -> Value {
    let mut p = packet.clone();
    for c in p["content"]["changes"].as_array_mut().unwrap() {
        let of = |t: &str| c["tbl"] == t;
        let (tbl, col) = if of("activity_plans") { ("tabella_futura", "") } else if of("activity_plan_sessions") { ("altra_futura", "") } else if of("workouts") { ("workouts", "plan_session_id") } else if of("program_days") { ("program_days", "weekdays") } else { continue };
        c["tbl"] = json!(tbl);
        if let Some(r) = c["row"].as_object_mut() {
            if let Some(v) = r.remove(col) {
                r.insert("colonna_futura".into(), v);
            }
        }
    }
    p
}
/// Un pacchetto come lo manda la versione di prima: senza ciò che non ha.
fn from_old(packet: &Value) -> Value {
    let mut p = packet.clone();
    let l = p["content"]["changes"].as_array_mut().unwrap();
    l.retain(|c| c["tbl"] != "activity_plans" && c["tbl"] != "activity_plan_sessions");
    for c in l.iter_mut().filter(|c| c["tbl"] == "workouts" || c["tbl"] == "program_days") {
        if let Some(r) = c["row"].as_object_mut() {
            r.remove("plan_session_id");
            r.remove("weekdays");
        }
    }
    p
}
fn filled() -> Connection {
    let c = dev();
    run(&c, "training.programs.save", json!({ "name": "Scheda inventata", "activate": true, "days": [{ "name": "Uno", "weekdays": [1, 4], "exercises": [{ "exercise_id": 1, "sets": 3, "reps_min": 8, "reps_max": 10 }] }] }));
    let id = run(&c, "plans.save", plan("Corsa inventata"))["id"].clone();
    let w = run(&c, "training.activity.save", json!({ "kind": "run", "name": "Corsa inventata", "started_at": "2026-12-28T07:00:00", "duration_s": 1800, "distance_m": 5000 }))["id"].clone();
    let s = run(&c, "plans.get", json!({ "id": id }))["sessions"][0]["id"].clone();
    run(&c, "plans.link", json!({ "workout_id": w, "session_id": s }));
    c
}
const NEW: &str = "SELECT (SELECT COUNT(*) FROM activity_plans) * 1000 + (SELECT COUNT(*) FROM activity_plan_sessions) * 100 + (SELECT COUNT(plan_session_id) FROM workouts) * 10 + (SELECT COUNT(weekdays) FROM program_days)";

/// Una versione di oggi riceve tutto il resto senza errori, scrive, e quando rimanda il suo non toglie nulla a chi è aggiornato.
#[test]
fn a_version_that_does_not_know_the_plans_keeps_syncing_both_ways() {
    let (new, old) = (filled(), dev());
    assert_eq!(n(&new, NEW), 1211);
    let r = give(&old, &unknown(&export(&new)));
    assert_eq!(r["pending"], 0, "{r}");
    assert_eq!((n(&old, "SELECT COUNT(*) FROM workouts"), n(&old, "SELECT COUNT(*) FROM program_days"), n(&old, NEW)), (1, 1, 0));
    // Il vecchio modifica proprio le righe che hanno una colonna in più, e ne aggiunge una.
    old.execute_batch("UPDATE workouts SET name = 'Nome dal vecchio'; UPDATE program_days SET name = 'Giorno dal vecchio';").unwrap();
    run(&old, "training.activity.save", json!({ "kind": "run", "name": "Altra corsa", "started_at": "2026-12-29T07:00:00", "duration_s": 900 }));
    let back = from_old(&export(&old));
    for _ in 0..2 {
        give(&new, &back);
        assert_eq!(n(&new, NEW), 1211, "niente di ciò che il vecchio non conosce si perde");
    }
    assert_eq!((n(&new, "SELECT COUNT(*) FROM workouts"), n(&new, "SELECT COUNT(*) FROM workouts WHERE name = 'Nome dal vecchio'"), n(&new, "SELECT COUNT(*) FROM program_days WHERE name = 'Giorno dal vecchio'")), (2, 1, 1));
    // Aggiornato, si fa rimandare tutto.
    give(&old, &export(&new));
    assert_eq!(n(&old, NEW), 1211);
    same(&new, &old);
    assert_eq!(run(&new, "sync.conflicts.list", json!({})), json!([]));
}

/// Il server di prima sta in mezzo: ciò che inoltra non contiene i programmi, e due dispositivi aggiornati non li perdono.
#[test]
fn an_older_server_in_the_middle_takes_nothing_away() {
    let (phone, server, mac) = (filled(), dev(), dev());
    give(&server, &unknown(&export(&phone)));
    give(&mac, &from_old(&export(&server)));
    assert_eq!((n(&mac, "SELECT COUNT(*) FROM workouts"), n(&mac, NEW)), (1, 0));
    // Poi arriva l'originale del telefono: la stessa versione delle righe, con le colonne che mancavano.
    give(&mac, &export(&phone));
    assert_eq!(n(&mac, NEW), 1211);
    give(&mac, &from_old(&export(&server)));
    assert_eq!(n(&mac, NEW), 1211);
    same(&phone, &mac);
}

/// Due dispositivi fuori rete attivano due programmi diversi: ne resta attivo uno, lo stesso ovunque.
#[test]
fn two_plans_activated_offline_leave_one_active_everywhere() {
    let (a, b) = (dev(), dev());
    run(&a, "plans.save", plan("Del telefono"));
    std::thread::sleep(std::time::Duration::from_millis(5));
    run(&b, "plans.save", plan("Del computer"));
    for _ in 0..2 {
        swap(&a, &b);
    }
    same(&a, &b);
    for c in [&a, &b] {
        assert_eq!(run(c, "plans.get", json!({ "area": "cardio" }))["name"], "Del computer");
        assert_eq!(run(c, "plans.list", json!({})).as_array().unwrap().iter().filter(|p| p["active"] == true).count(), 1);
    }
    // Cambiarlo da un lato li spegne tutti e due di là.
    let id = n(&a, "SELECT id FROM activity_plans WHERE name = 'Del telefono'");
    run(&a, "plans.activate", json!({ "id": id }));
    swap(&a, &b);
    assert_eq!(run(&b, "plans.get", json!({ "area": "cardio" }))["name"], "Del telefono");
    assert_eq!(n(&b, "SELECT COUNT(activated_at) FROM activity_plans"), 1);
}

/// Il vincolo «una seduta tolta non torna»: chi la sta ancora modificando altrove non la rimette, e la corsa resta.
#[test]
fn a_removed_session_stays_removed_and_the_recording_stays() {
    let (a, b) = (filled(), dev());
    swap(&a, &b);
    let id = n(&a, "SELECT id FROM activity_plans");
    let long = n(&a, "SELECT id FROM activity_plan_sessions WHERE intent = 'long'");
    run(&a, "plans.save", json!({ "id": id, "sessions": [{ "id": long }] }));
    b.execute("UPDATE _sync_clock SET ms = ms + 60000", []).unwrap();
    b.execute("UPDATE activity_plan_sessions SET note = 'nota inventata' WHERE intent = 'easy'", []).unwrap();
    for _ in 0..2 {
        swap(&a, &b);
    }
    same(&a, &b);
    for c in [&a, &b] {
        assert_eq!((n(c, "SELECT COUNT(*) FROM activity_plan_sessions"), n(c, "SELECT COUNT(*) FROM workouts"), n(c, "SELECT COUNT(plan_session_id) FROM workouts")), (1, 1, 0));
    }
}

/// «Lascia così» viaggia, e non lascia versioni diverse da rivedere.
#[test]
fn a_choice_on_the_week_travels_without_a_conflict() {
    let (a, b) = (dev(), dev());
    run(&a, "plans.save", json!({ "area": "cardio", "name": "Cardio inventato", "activate": true, "sessions": [{ "name": "Ripetute", "sport": "run", "intent": "hard", "weekdays": [1] }, { "name": "Il lungo", "sport": "run", "intent": "long", "weekdays": [2] }] }));
    swap(&a, &b);
    let open = |c: &Connection| run(c, "week.get", json!({}))["open"].clone();
    assert_eq!((open(&a), open(&b)), (json!(1), json!(1)));
    let key = run(&a, "week.get", json!({}))["conflicts"][0]["key"].clone();
    run(&a, "week.keep", json!({ "key": key }));
    swap(&a, &b);
    assert_eq!(run(&b, "sync.conflicts.list", json!({})), json!([]));
    assert_eq!(open(&a), 0);
    assert_eq!(open(&b), 0);
}

/// Il modulo è aperto su un dispositivo e la modifica arriva dall'altro.
#[test]
fn a_form_does_not_cover_a_change_that_arrives_from_another_device() {
    let (a, b) = (dev(), dev());
    let id = run(&a, "plans.save", plan("Corsa inventata"))["id"].clone();
    run(&a, "training.run.plan.save", json!({ "sessions": [{ "name": "Facile", "target_m": 5000 }] }));
    swap(&a, &b);
    let (opened, runs) = (run(&a, "plans.get", json!({ "id": id })), run(&a, "training.run.plan.get", json!({})));
    let other = run(&b, "plans.get", json!({ "area": "cardio" }));
    let mut l = other["sessions"].as_array().unwrap().clone();
    l.push(json!({ "name": "Aggiunta altrove", "sport": "run" }));
    run(&b, "plans.save", json!({ "id": other["id"], "area": "cardio", "name": other["name"], "sessions": l, "expected": other["revision"] }));
    let mut r = run(&b, "training.run.plan.get", json!({}))["sessions"].as_array().unwrap().clone();
    r[0]["target_m"] = json!(6000);
    run(&b, "training.run.plan.save", json!({ "sessions": r }));
    give(&a, &export(&b));
    let no = |cmd: &str, x: Value| dispatch(&a, cmd, &x).unwrap_err().code;
    assert_eq!(no("plans.save", json!({ "id": id, "area": "cardio", "name": "Modulo", "sessions": opened["sessions"], "expected": opened["revision"] })), "changed");
    assert_eq!(no("training.run.plan.save", json!({ "sessions": runs["sessions"], "expected": runs["revision"] })), "changed");
    assert_eq!(run(&a, "plans.get", json!({ "id": id }))["sessions"].as_array().unwrap().len(), 3);
    assert_eq!(run(&a, "training.run.plan.get", json!({}))["sessions"][0]["target_m"], 6000.0);
    same(&a, &b);
}

#[test]
fn a_program_editor_does_not_cover_a_change_from_another_device() {
    let (a, b) = (dev(), dev());
    let day = |n: &str| json!({ "name": n, "exercises": [] });
    let id = run(&a, "training.programs.save", json!({ "name": "Scheda inventata", "days": [day("Uno")] }))["id"].clone();
    swap(&a, &b);
    let opened = run(&a, "training.programs.get", json!({ "id": id }));
    let list = run(&b, "training.programs.list", json!({}));
    let mut other = run(&b, "training.programs.get", json!({ "id": list[0]["id"] }));
    assert_eq!(other["name"], "Scheda inventata");
    other["days"].as_array_mut().unwrap().push(day("Aggiunto altrove"));
    run(&b, "training.programs.save", other);
    give(&a, &export(&b));
    let mut mine = opened.clone();
    mine["expected"] = opened["revision"].clone();
    assert_eq!(dispatch(&a, "training.programs.save", &mine).unwrap_err().code, "changed");
    assert_eq!(run(&a, "training.programs.get", json!({ "id": id }))["days"].as_array().unwrap().len(), 2);
}
