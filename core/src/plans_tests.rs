//! Prove dei programmi di cardio e mobilità e delle loro guide. Tutti i dati sono inventati. Il 28/12/2026 è un lunedì.
use super::*;
use crate::store;

fn db() -> Connection {
    store::open(":memory:").unwrap()
}
fn run(c: &Connection, cmd: &str, a: Value) -> Value {
    dispatch(c, cmd, &a).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message))
}
fn code(c: &Connection, cmd: &str, a: Value) -> String {
    match dispatch(c, cmd, &a) {
        Err(e) => e.code,
        Ok(v) => panic!("{cmd} doveva fallire: {v}"),
    }
}
fn n(c: &Connection, sql: &str) -> i64 {
    c.query_row(sql, [], |r| r.get(0)).unwrap_or_else(|e| panic!("{sql}: {e}"))
}
/// Una registrazione conclusa: la corsa ha `kind` run, gli altri sport `cardio`, la mobilità `stretch`.
fn done(c: &Connection, sport: &str, day: &str, secs: i64, metres: Option<f64>) -> i64 {
    let (kind, sport) = match sport { "run" => ("run", None), "stretch" => ("stretch", None), x => ("cardio", Some(x)) };
    c.execute("INSERT INTO workouts (name, kind, sport, started_at, status, duration_s, distance_m) VALUES ('Attività inventata', ?1, ?2, ?3, 'done', ?4, ?5)", (kind, sport, format!("{day}T07:00:00"), secs, metres)).unwrap();
    c.last_insert_rowid()
}
fn three(days: [Value; 3]) -> Value {
    let [a, b, d] = days;
    json!({ "area": "cardio", "name": "Corsa inventata", "sessions": [
        { "name": "Corsa facile", "sport": "run", "intent": "easy", "target_s": 1800, "weekdays": a },
        { "name": "Ripetute", "sport": "run", "intent": "hard", "target_s": 1500, "weekdays": b },
        { "name": "Il lungo", "sport": "run", "intent": "long", "target_m": 8000, "weekdays": d }] })
}
/// Salva, attiva e porta indietro l'attivazione, così il giro conta le date delle prove.
fn started(c: &Connection, mut p: Value, day: &str) -> Vec<i64> {
    p["activate"] = json!(true);
    let id = run(c, "plans.save", p)["id"].as_i64().unwrap();
    c.execute("UPDATE activity_plans SET activated_at = ?1 WHERE id = ?2", (format!("{day}T00:00:00.000"), id)).unwrap();
    run(c, "plans.get", json!({ "id": id }))["sessions"].as_array().unwrap().iter().map(|x| x["id"].as_i64().unwrap()).collect()
}
fn names(v: &Value) -> Vec<String> {
    v.as_array().unwrap().iter().map(|x| x["name"].as_str().unwrap().to_string()).collect()
}
fn next_name(c: &Connection, area: &str, date: &str) -> String {
    run(c, "plans.next", json!({ "area": area, "date": date }))["session"]["name"].as_str().unwrap().to_string()
}

#[test]
fn weekdays_are_ordered_unique_and_from_one_to_seven() {
    for v in [json!([4, 1, 4]), json!("4, 1"), json!("1,4")] {
        assert_eq!(weekdays(&v).unwrap().as_deref(), Some("1,4"));
    }
    for v in [json!(null), json!([]), json!("")] {
        assert_eq!(weekdays(&v).unwrap(), None);
    }
    for v in [json!([0]), json!([8]), json!("lunedì"), json!([1.5]), json!(3), json!({})] {
        assert!(weekdays(&v).is_err(), "{v}");
    }
}

#[test]
fn an_empty_archive_answers_without_plans() {
    let c = db();
    assert_eq!(run(&c, "plans.list", json!({})), json!([]));
    for area in ["cardio", "mobility"] {
        assert!(run(&c, "plans.next", json!({ "area": area })).is_null());
        assert!(run(&c, "plans.get", json!({ "area": area })).is_null());
    }
    assert_eq!(code(&c, "plans.get", json!({ "id": 7 })), "not_found");
    assert_eq!(code(&c, "plans.get", json!({ "id": 0 })), "not_found");
    assert_eq!(code(&c, "plans.next", json!({ "area": "strength" })), "invalid_argument");
    assert_eq!(code(&c, "plans.delete", json!({ "id": 7 })), "not_found");
}

#[test]
fn wrong_documents_are_refused_and_leave_nothing() {
    let c = db();
    let with = |k: &str, v: Value| { let mut p = three([json!([]), json!([]), json!([])]); p["sessions"][0][k] = v; p };
    let many = |k: usize| json!({ "area": "cardio", "name": "Tante", "sessions": (0..k).map(|x| json!({ "name": format!("Seduta {x}"), "sport": "run" })).collect::<Vec<_>>() });
    for p in [many(0), many(101), with("name", json!(" ")), with("sport", json!("volo")), with("sport", Value::Null), with("intent", json!("media")), with("target_m", json!(5)), with("target_m", json!("otto")),
        with("target_s", json!(10)), with("weekdays", json!([9])), json!({ "area": "strength", "name": "x", "sessions": [] }), json!({ "area": "cardio", "sessions": [] }),
        json!({ "area": "mobility", "name": "Senza esercizi", "sessions": [{ "name": "Uno", "items": [] }] }), json!({ "area": "mobility", "name": "Lati", "sessions": [{ "name": "Uno", "items": [{ "name": "Fianchi", "seconds": 30, "sides": 3 }] }] })] {
        assert_eq!(code(&c, "plans.save", p.clone()), "invalid_argument", "{p}");
    }
    assert_eq!(n(&c, "SELECT (SELECT COUNT(*) FROM activity_plans) + (SELECT COUNT(*) FROM activity_plan_sessions)"), 0);
    run(&c, "plans.save", many(100));
}

/// Modificare tiene le stesse righe, e ciò che non è scritto resta com'è: «non detto» non è «vuoto».
#[test]
fn saving_again_updates_in_place_and_keeps_what_is_not_said() {
    let c = db();
    let ids = started(&c, three([json!([1]), json!([3]), json!([6])]), "2026-12-21");
    let id = n(&c, "SELECT id FROM activity_plans");
    run(&c, "plans.save", json!({ "id": id, "name": "Nome nuovo", "sessions": [{ "id": ids[2], "name": "Lungo lento" }, { "name": "Corsa facile", "weekdays": null }, { "name": "Nuoto", "sport": "swim" }] }));
    let p = run(&c, "plans.get", json!({ "id": id }));
    let s = &p["sessions"];
    assert_eq!((p["name"].as_str(), p["active"].as_bool()), (Some("Nome nuovo"), Some(true)));
    assert_eq!((s[0]["id"].as_i64(), s[0]["target_m"].as_f64(), s[0]["weekdays"].clone()), (Some(ids[2]), Some(8000.0), json!([6])));
    assert_eq!((s[1]["id"].as_i64(), s[1]["target_s"].as_i64(), s[1]["weekdays"].clone()), (Some(ids[0]), Some(1800), json!([])));
    assert_eq!(names(s), ["Lungo lento", "Corsa facile", "Nuoto"]);
    // Le stesse cose un'altra volta: nessuna riga cambia, quindi niente da sincronizzare.
    let log = n(&c, "SELECT COALESCE(MAX(seq), 0) FROM _sync_log");
    run(&c, "plans.save", json!({ "id": id, "name": "Nome nuovo", "sessions": s }));
    assert_eq!(n(&c, "SELECT COALESCE(MAX(seq), 0) FROM _sync_log"), log);
    assert_eq!(code(&c, "plans.save", json!({ "id": id, "area": "mobility", "name": "x" })), "invalid_argument");
}

#[test]
fn without_days_the_next_is_the_first_not_done_and_the_round_starts_again() {
    let c = db();
    let ids = started(&c, three([json!([]), json!([]), json!([])]), "2026-12-14");
    let link = |s: i64, day: &str| { let w = done(&c, "run", day, 1800, Some(5000.0)); run(&c, "plans.link", json!({ "workout_id": w, "session_id": s })); };
    assert_eq!(next_name(&c, "cardio", "2026-12-15"), "Corsa facile");
    // Un'altra seduta, scelta dalla persona: nessun ritardo, si torna alla prima non fatta.
    link(ids[1], "2026-12-15");
    let v = run(&c, "plans.next", json!({ "area": "cardio", "date": "2026-12-16" }));
    assert_eq!((v["session"]["name"].as_str(), v["done_ids"].clone(), v["rounds"].as_i64(), v["today"].as_bool()), (Some("Corsa facile"), json!([ids[1]]), Some(0), Some(false)));
    link(ids[0], "2026-12-17");
    assert_eq!(next_name(&c, "cardio", "2026-12-18"), "Il lungo");
    link(ids[2], "2026-12-19");
    let v = run(&c, "plans.next", json!({ "area": "cardio", "date": "2026-12-20" }));
    assert_eq!((v["session"]["name"].as_str(), v["done_ids"].clone(), v["rounds"].as_i64(), v["finished"].as_bool()), (Some("Corsa facile"), json!([]), Some(1), Some(false)));
    assert!(!v.to_string().contains("ritardo") && !v.to_string().contains("saltat"));
    // Prima dell'attivazione non conta.
    c.execute("UPDATE activity_plans SET activated_at = '2026-12-19T00:00:00.000'", []).unwrap();
    assert_eq!(run(&c, "plans.next", json!({ "area": "cardio", "date": "2026-12-20" }))["done_ids"], json!([ids[2]]));
}

#[test]
fn with_days_the_next_is_the_one_of_today_unless_done_today() {
    let c = db();
    let ids = started(&c, three([json!([1]), json!([3]), json!([6])]), "2026-12-21");
    let v = run(&c, "plans.next", json!({ "area": "cardio", "date": "2026-12-23" }));
    assert_eq!((v["session"]["name"].as_str(), v["today"].as_bool()), (Some("Ripetute"), Some(true)));
    let w = done(&c, "run", "2026-12-23", 1500, None);
    run(&c, "plans.link", json!({ "workout_id": w, "session_id": ids[1] }));
    let v = run(&c, "plans.next", json!({ "area": "cardio", "date": "2026-12-23" }));
    assert_eq!((v["session"]["name"].as_str(), v["today"].as_bool()), (Some("Corsa facile"), Some(false)), "fatta oggi: la prima non fatta");
    assert_eq!(next_name(&c, "cardio", "2026-12-26"), "Il lungo");
    // La settimana si ripete: il mercoledì dopo tocca di nuovo alle ripetute.
    assert_eq!(next_name(&c, "cardio", "2026-12-30"), "Ripetute");
}

/// Un programma di una sola seduta, già fatta oggi: resta lei, senza sparire.
#[test]
fn a_plan_with_one_session_always_has_a_next() {
    let c = db();
    let ids = started(&c, json!({ "area": "mobility", "name": "Mobilità", "sessions": [{ "name": "Mobilità", "items": [{ "name": "Fianchi", "seconds": 30 }] }] }), "2026-12-21");
    let w = done(&c, "stretch", "2026-12-22", 300, None);
    run(&c, "plans.link", json!({ "workout_id": w, "session_id": ids[0] }));
    let v = run(&c, "plans.next", json!({ "area": "mobility", "date": "2026-12-22" }));
    assert_eq!((v["session"]["id"].as_i64(), v["rounds"].as_i64()), (Some(ids[0]), Some(1)));
}

#[test]
fn activating_is_immediate_touches_one_area_and_can_be_undone() {
    let c = db();
    let a = run(&c, "plans.save", three([json!([]), json!([]), json!([])]))["id"].clone();
    let mut other = three([json!([]), json!([]), json!([])]);
    other["name"] = json!("Altro inventato");
    let b = run(&c, "plans.save", other)["id"].clone();
    let m = run(&c, "plans.save", json!({ "area": "mobility", "name": "Mobilità", "activate": true, "sessions": [{ "name": "Uno", "items": [{ "name": "Fianchi", "seconds": 30 }] }] }))["id"].clone();
    let on = |id: &Value| run(&c, "plans.get", json!({ "id": id }))["active"] == true;
    let first = run(&c, "plans.activate", json!({ "id": a }));
    assert_eq!((first["message"].as_str(), first["previous"].is_null()), (Some("Ora segui «Corsa inventata»."), true));
    // L'anteprima non scrive.
    assert_eq!(run(&c, "plans.activate", json!({ "id": b, "preview": true }))["previous"]["id"], a);
    assert!(on(&a) && !on(&b));
    let second = run(&c, "plans.activate", json!({ "id": b }));
    assert_eq!(second["previous"]["name"], "Corsa inventata");
    assert!(!on(&a) && on(&b) && on(&m));
    // Già attivo: il giro non riparte e non c'è niente da annullare.
    let at = |id: &Value| run(&c, "plans.get", json!({ "id": id }))["activated_at"].clone();
    let before = at(&b);
    assert!(run(&c, "plans.activate", json!({ "id": b }))["undo"].is_null());
    assert_eq!(at(&b), before);
    run(&c, "plans.undo_activate", second["undo"].clone());
    assert!(on(&a) && !on(&b) && on(&m));
    // Annullare due volte, o dopo un altro cambio, non tocca niente.
    assert_eq!(code(&c, "plans.undo_activate", second["undo"].clone()), "changed");
    assert!(on(&a));
    // Nessun programma.
    let none = run(&c, "plans.activate", json!({ "id": 0, "area": "mobility" }));
    assert!(!on(&m) && none["name"].is_null());
    run(&c, "plans.undo_activate", none["undo"].clone());
    assert!(on(&m));
    assert_eq!(code(&c, "plans.activate", json!({ "id": a, "area": "mobility" })), "invalid_argument");
    assert_eq!(code(&c, "plans.activate", json!({ "id": 99 })), "not_found");
}

/// Un'attivazione che non riesce a metà non lascia niente: le righe tornano com'erano.
#[test]
fn an_undo_that_does_not_match_changes_no_row() {
    let c = db();
    let a = run(&c, "plans.save", three([json!([]), json!([]), json!([])]))["id"].clone();
    run(&c, "plans.activate", json!({ "id": a }));
    let at = run(&c, "plans.get", json!({ "id": a }))["activated_at"].clone();
    let undo = json!({ "area": "cardio", "items": [{ "id": a, "before": null, "after": at }, { "id": 99, "before": null, "after": null }] });
    assert_eq!(code(&c, "plans.undo_activate", undo), "changed");
    assert_eq!(run(&c, "plans.get", json!({ "id": a }))["activated_at"], at);
}

#[test]
fn a_strength_program_changes_now_and_can_be_undone() {
    let c = db();
    run(&c, "system.load_demo", json!({}));
    let now = |c: &Connection| n(c, "SELECT id FROM programs WHERE active = 1");
    let was = now(&c);
    let copy = run(&c, "training.programs.duplicate", json!({ "id": was }))["id"].as_i64().unwrap();
    let r = run(&c, "plans.activate", json!({ "id": copy, "area": "strength" }));
    assert_eq!(now(&c), copy);
    run(&c, "plans.undo_activate", r["undo"].clone());
    assert_eq!(now(&c), was);
    assert_eq!(code(&c, "plans.undo_activate", r["undo"].clone()), "changed");
    assert_eq!(code(&c, "plans.activate", json!({ "id": 999, "area": "strength" })), "not_found");
}

// ---------- Piano di corsa e sequenze che c'erano già ----------

fn old_plan(c: &Connection) -> Vec<i64> {
    let p = run(c, "training.run.plan.save", json!({ "sessions": [{ "name": "Facile", "target_m": 5000 }, { "name": "Lungo", "target_s": 3600 }] }));
    p["sessions"].as_array().unwrap().iter().map(|x| x["id"].as_i64().unwrap()).collect()
}
fn old_run(c: &Connection, session: i64, day: &str) {
    run(c, "training.activity.save", json!({ "kind": "run", "name": "Corsa", "started_at": format!("{day}T07:00:00"), "duration_s": 1500, "distance_m": 5000.0, "run_plan_id": session }));
}

#[test]
fn the_running_plan_stays_where_it_is_and_when_finished_the_person_chooses() {
    let c = db();
    let ids = old_plan(&c);
    let l = run(&c, "plans.list", json!({}));
    assert_eq!((l[0]["id"].as_i64(), l[0]["legacy"].as_bool(), l[0]["active"].as_bool(), l[0]["name"].as_str()), (Some(0), Some(true), Some(true), Some("Piano di corsa")));
    assert_eq!(n(&c, "SELECT COUNT(*) FROM activity_plans"), 0, "nessuna copia");
    old_run(&c, ids[0], "2026-12-21");
    let v = run(&c, "plans.next", json!({ "area": "cardio" }));
    assert_eq!((v["session"]["name"].as_str(), v["finished"].as_bool(), v["choices"].clone()), (Some("Lungo"), Some(false), json!([])));
    old_run(&c, ids[1], "2026-12-23");
    let v = run(&c, "plans.next", json!({ "area": "cardio" }));
    assert_eq!((v["finished"].as_bool(), v["session"].is_null()), (Some(true), true));
    assert_eq!(v["choices"].as_array().unwrap().iter().map(|x| x["id"].as_str().unwrap()).collect::<Vec<_>>(), ["restart", "generate"]);
    // Ricominciare lascia il piano e le corse fatte come sono.
    let old = |c: &Connection| (run(c, "training.run.plan.get", json!({})), n(c, "SELECT COUNT(*) FROM workouts WHERE run_plan_id IS NOT NULL"));
    let before = old(&c);
    let r = run(&c, "plans.restart_run", json!({}));
    assert_eq!(old(&c), before);
    let v = run(&c, "plans.next", json!({ "area": "cardio" }));
    assert_eq!((v["session"]["name"].as_str(), v["plan"]["legacy"].as_bool(), v["plan"]["id"].clone()), (Some("Facile"), Some(false), r["active"].clone()));
    assert_eq!(run(&c, "plans.list", json!({}))[1]["active"], false);
    // Annulla: la copia non usata va via, e si torna alla scelta.
    run(&c, "plans.undo_activate", r["undo"].clone());
    assert_eq!(n(&c, "SELECT COUNT(*) FROM activity_plans"), 0);
    assert_eq!(run(&c, "plans.next", json!({ "area": "cardio" }))["finished"], true);
}

#[test]
fn going_back_to_the_running_plan_is_one_activation() {
    let c = db();
    old_plan(&c);
    let a = run(&c, "plans.save", three([json!([]), json!([]), json!([])]))["id"].clone();
    run(&c, "plans.activate", json!({ "id": a }));
    assert_eq!(run(&c, "plans.get", json!({ "id": 0 }))["active"], false);
    let r = run(&c, "plans.activate", json!({ "id": 0, "area": "cardio" }));
    assert_eq!((r["message"].as_str(), r["previous"]["id"].clone()), (Some("Ora segui «Piano di corsa»."), a));
    assert_eq!(run(&c, "plans.next", json!({ "area": "cardio" }))["plan"]["id"], 0);
}

#[test]
fn a_copy_never_touches_the_original_and_outlives_it() {
    let c = db();
    old_plan(&c);
    let before = run(&c, "training.run.plan.get", json!({}));
    let draft = run(&c, "plans.base", json!({ "source": "run_plan" }));
    run(&c, "plans.save", draft);
    assert_eq!(run(&c, "training.run.plan.get", json!({})), before);
    let seq = run(&c, "training.stretch.save", json!({ "name": "Mattina inventata", "items": [{ "name": "Fianchi", "seconds": 40, "sides": 2 }] }));
    let seq = seq["id"].as_i64().unwrap_or_else(|| n(&c, "SELECT MAX(id) FROM stretch_routines"));
    let id = run(&c, "plans.save", run(&c, "plans.base", json!({ "source": "routine", "id": seq })))["id"].clone();
    run(&c, "training.stretch.delete", json!({ "id": seq }));
    assert_eq!(run(&c, "plans.get", json!({ "id": id }))["sessions"][0]["items"][0]["seconds"], 40);
    let copy = run(&c, "plans.base", json!({ "source": "plan", "id": id }));
    assert_eq!((copy["name"].as_str(), copy["sessions"][0].get("id").is_none()), (Some("Mattina inventata (copia)"), true));
    // Ogni sequenza pronta può entrare in un programma.
    for k in run(&c, "training.stretch.library", json!({})).as_array().unwrap() {
        run(&c, "plans.save", run(&c, "plans.base", json!({ "source": "ready", "key": k["key"] })));
    }
    assert_eq!(code(&c, "plans.base", json!({ "source": "ready", "key": "nessuna" })), "not_found");
    assert_eq!(code(&c, "plans.base", json!({ "source": "routine", "id": 999 })), "not_found");
}

// ---------- Legame con ciò che si registra ----------

#[test]
fn a_recording_is_linked_only_after_a_yes_and_only_to_its_sport() {
    let c = db();
    let ids = started(&c, three([json!([]), json!([]), json!([6])]), "2026-12-21");
    let w = done(&c, "run", "2026-12-26", 3000, Some(8000.0));
    let s = run(&c, "plans.suggest", json!({ "workout_id": w }));
    assert_eq!((s["question"].as_str(), s["session"]["id"].as_i64()), (Some("Era «Il lungo»?"), Some(ids[2])), "il giorno di sabato");
    assert_eq!(n(&c, "SELECT COUNT(plan_session_id) FROM workouts"), 0, "la domanda non scrive");
    run(&c, "plans.link", json!({ "workout_id": w, "session_id": ids[2] }));
    assert!(run(&c, "plans.suggest", json!({ "workout_id": w })).is_null(), "già legata");
    run(&c, "plans.link", json!({ "workout_id": w, "session_id": null }));
    assert_eq!(n(&c, "SELECT COUNT(plan_session_id) FROM workouts"), 0);
    let swim = done(&c, "swim", "2026-12-26", 1800, None);
    assert!(run(&c, "plans.suggest", json!({ "workout_id": swim })).is_null());
    assert_eq!(code(&c, "plans.link", json!({ "workout_id": swim, "session_id": ids[0] })), "invalid_argument");
    c.execute("INSERT INTO workouts (name, kind, started_at, status) VALUES ('Pesi inventati', 'strength', '2026-12-26T18:00:00', 'done')", []).unwrap();
    assert_eq!(code(&c, "plans.link", json!({ "workout_id": c.last_insert_rowid(), "session_id": ids[0] })), "invalid_argument");
    assert_eq!(code(&c, "plans.link", json!({ "workout_id": w, "session_id": 999 })), "not_found");
}

#[test]
fn deleting_a_plan_keeps_the_recordings_and_the_trash_puts_the_link_back() {
    let c = db();
    let ids = started(&c, three([json!([]), json!([]), json!([])]), "2026-12-21");
    let w = done(&c, "run", "2026-12-22", 1800, None);
    run(&c, "plans.link", json!({ "workout_id": w, "session_id": ids[0] }));
    let id = n(&c, "SELECT id FROM activity_plans");
    let ask = |preview: bool| run(&c, "trash.delete", json!({ "cmd": "plans.delete", "args": { "id": id }, "client": "", "preview": preview }));
    assert_eq!((ask(true)["title"].as_str(), n(&c, "SELECT COUNT(*) FROM activity_plans")), (Some("Corsa inventata"), 1));
    let gone = ask(false);
    assert_eq!((n(&c, "SELECT COUNT(*) FROM activity_plan_sessions"), n(&c, "SELECT COUNT(*) FROM workouts"), n(&c, "SELECT COUNT(plan_session_id) FROM workouts")), (0, 1, 0));
    run(&c, "trash.restore", json!({ "id": gone["trash_id"] }));
    assert_eq!((n(&c, "SELECT COUNT(*) FROM activity_plan_sessions"), n(&c, "SELECT COUNT(plan_session_id) FROM workouts")), (3, 1));
    assert_eq!(run(&c, "plans.next", json!({ "area": "cardio", "date": "2026-12-23" }))["session"]["name"], "Ripetute");
}

/// L'aumento si propone soltanto, a giro finito, se il lungo è stato fatto per intero, e mai oltre il 10% della corsa più lunga.
#[test]
fn a_longer_long_run_is_only_proposed_at_the_end_of_a_round() {
    let round = |metres: f64| {
        let c = db();
        let ids = started(&c, three([json!([]), json!([]), json!([])]), "2026-12-14");
        for (k, (day, m)) in [("2026-12-15", 5000.0), ("2026-12-17", 4000.0), ("2026-12-19", metres)].into_iter().enumerate() {
            let before = run(&c, "plans.next", json!({ "area": "cardio", "date": day }));
            assert!(before["grow"].is_null());
            let w = done(&c, "run", day, 3000, Some(m));
            run(&c, "plans.link", json!({ "workout_id": w, "session_id": ids[k] }));
        }
        let v = run(&c, "plans.next", json!({ "area": "cardio", "date": "2026-12-20" }))["grow"].clone();
        assert_eq!(n(&c, "SELECT CAST(target_m AS INTEGER) FROM activity_plan_sessions WHERE intent = 'long'"), 8000, "non cambia da solo");
        v
    };
    let g = round(8000.0);
    assert_eq!((g["to"].as_f64(), g["text"].as_str()), (Some(8800.0), Some("Vuoi allungare «Il lungo» da 8 a 8,8 km?")));
    assert_eq!(round(7900.0)["to"], 8600.0, "il 10% in più di 7,9 km, per difetto");
    assert!(round(6000.0).is_null(), "non fatto per intero");
}

// ---------- IA ----------

#[test]
fn apply_shows_first_and_never_activates() {
    let c = db();
    let p = three([json!([1]), json!([3]), json!([6])]);
    let v = run(&c, "plans.apply", json!({ "plan": p }));
    assert_eq!((v["preview"].as_bool(), v["changes"].clone()), (Some(true), json!(["Crea il programma «Corsa inventata» con 3 sedute."])));
    assert_eq!(n(&c, "SELECT COUNT(*) FROM activity_plans"), 0);
    let id = run(&c, "plans.apply", json!({ "plan": p, "preview": false, "written_by": "Prova" }))["id"].clone();
    let saved = run(&c, "plans.get", json!({ "id": id }));
    assert_eq!((saved["written_by"].as_str(), saved["active"].as_bool()), (Some("Prova"), Some(false)));
    let mut q = saved.clone();
    q["sessions"].as_array_mut().unwrap().remove(1);
    q["sessions"][0]["target_s"] = json!(2100);
    let v = run(&c, "plans.apply", json!({ "plan": { "id": id, "sessions": q["sessions"] } }));
    assert_eq!(v["changes"], json!(["Modifica la seduta «Corsa facile».", "Toglie la seduta «Ripetute»."]));
    assert_eq!(run(&c, "plans.get", json!({ "id": id })), saved);
    // Uguale: niente da cambiare.
    assert_eq!(run(&c, "plans.apply", json!({ "plan": { "id": id, "sessions": saved["sessions"] } }))["changes"], json!([]));
    assert!(dispatch(&c, "plans.apply", &json!({ "plan": "testo" })).is_err());
}

// ---------- Giorni della settimana nella scheda ----------

#[test]
fn strength_days_are_optional_and_survive_what_does_not_mention_them() {
    let c = db();
    run(&c, "system.load_demo", json!({}));
    let id = n(&c, "SELECT id FROM programs WHERE active = 1");
    let days = |id: i64| rows(&c, "SELECT weekdays FROM program_days WHERE program_id = ?1 ORDER BY position, gid", [id]).unwrap().iter().map(|r| r["weekdays"].clone()).collect::<Vec<_>>();
    assert!(days(id).iter().all(Value::is_null), "una scheda di oggi non ha giorni");
    let text = || run(&c, "training.export.program", json!({ "id": id, "format": "json" }))["text"].as_str().unwrap().to_string();
    assert!(!text().contains("weekdays"), "senza giorni il file resta leggibile da una versione di prima");
    let mut doc: Value = serde_json::from_str(&text()).unwrap();
    doc["id"] = json!(id);
    let without = doc.clone();
    doc["days"][0]["weekdays"] = json!([4, 1]);
    let v = run(&c, "training.programs.apply", json!({ "program": doc }));
    assert!(v.to_string().contains("Cambia i giorni della settimana di"), "{v}");
    assert!(days(id)[0].is_null(), "l'anteprima non scrive");
    run(&c, "training.programs.apply", json!({ "program": doc, "dry_run": false }));
    assert_eq!(days(id)[0], "1,4");
    // Chi non ne parla non li toglie; `null` sì.
    run(&c, "training.programs.apply", json!({ "program": without, "dry_run": false }));
    assert_eq!(days(id)[0], "1,4");
    assert!(text().contains("\"weekdays\": \"1,4\""));
    let copy = run(&c, "training.programs.duplicate", json!({ "id": id }))["id"].as_i64().unwrap();
    assert_eq!(days(copy)[0], "1,4");
    doc["days"][0]["weekdays"] = Value::Null;
    run(&c, "training.programs.apply", json!({ "program": doc, "dry_run": false }));
    assert!(days(id)[0].is_null());
    doc["days"][0]["weekdays"] = json!([8]);
    let v = dispatch(&c, "training.programs.apply", &json!({ "program": doc, "dry_run": false }));
    assert!(v.map_or(true, |v| v["applied"] != true) && days(id)[0].is_null());
}

#[test]
fn everything_goes_out_and_comes_back_with_an_export() {
    let c = db();
    let ids = started(&c, three([json!([1]), json!([3]), json!([6])]), "2026-12-21");
    let w = done(&c, "run", "2026-12-21", 1800, None);
    run(&c, "plans.link", json!({ "workout_id": w, "session_id": ids[0] }));
    let dump = store::export_all(&c).unwrap();
    let other = db();
    store::import_all(&other, &dump).unwrap();
    let see = |c: &Connection| (run(c, "plans.list", json!({})), run(c, "plans.next", json!({ "area": "cardio", "date": "2026-12-23" })));
    assert_eq!(see(&other), see(&c));
    // Un file di una versione di prima, senza queste tabelle né queste colonne.
    let mut old = dump.clone();
    let t = old["tables"].as_object_mut().unwrap();
    t.remove("activity_plans");
    t.remove("activity_plan_sessions");
    for r in t["workouts"].as_array_mut().unwrap() {
        r.as_object_mut().unwrap().remove("plan_session_id");
    }
    store::import_all(&other, &old).unwrap();
    assert_eq!((n(&other, "SELECT COUNT(*) FROM activity_plans"), n(&other, "SELECT COUNT(*) FROM workouts")), (0, 1));
}

/// Un archivio della versione di oggi, senza tabelle né colonne nuove, si apre e non perde niente.
#[test]
fn an_archive_of_the_previous_version_opens_and_keeps_everything() {
    let c = db();
    run(&c, "system.load_demo", json!({}));
    old_plan(&c);
    let dump = store::export_all(&c).unwrap();
    c.execute_batch("ALTER TABLE _sync_peers DROP COLUMN slot; ALTER TABLE workouts DROP COLUMN plan_session_id; ALTER TABLE program_days DROP COLUMN weekdays; DROP TABLE activity_plan_sessions; DROP TABLE activity_plans;
        DELETE FROM migrations WHERE area = 'plans'; DELETE FROM migrations WHERE area = 'sync' AND version = (SELECT MAX(version) FROM migrations WHERE area = 'sync');
        UPDATE _sync_link SET state = 'linked', want_full = 0;").unwrap();
    for _ in 0..2 {
        store::migrate(&c, true).unwrap();
    }
    assert_eq!(n(&c, "SELECT want_full FROM _sync_link"), 1, "chiede una volta di rimandare tutto");
    c.execute("UPDATE _sync_link SET state = 'unlinked', want_full = 0", []).unwrap();
    let again = store::export_all(&c).unwrap();
    for (t, l) in dump["tables"].as_object().unwrap() {
        assert_eq!(&again["tables"][t], l, "{t}");
    }
    run(&c, "plans.save", three([json!([1]), json!([]), json!([])]));
}

// ---------- Guida del cardio ----------

fn guide(c: &Connection, a: Value) -> Value {
    let mut a = a;
    a["area"] = json!("cardio");
    if a["date"].is_null() {
        a["date"] = json!("2026-12-28");
    }
    run(c, "plans.generate", a)
}
fn kinds(v: &Value) -> Vec<String> {
    v["plan"]["sessions"].as_array().unwrap().iter().map(|x| format!("{}:{}", x["sport"].as_str().unwrap(), x["intent"].as_str().unwrap())).collect()
}

#[test]
fn the_guide_keeps_the_times_asked_and_gives_each_session_a_kind() {
    let c = db();
    let ask = |goal: &str, level: &str, n: i64| kinds(&guide(&c, json!({ "goal": goal, "sports": [{ "sport": "run", "count": n, "level": level }] })));
    assert_eq!(ask("regular", "beginner", 1), ["run:easy"]);
    assert_eq!(ask("regular", "regular", 2), ["run:easy", "run:easy"]);
    assert_eq!(ask("endurance", "beginner", 3), ["run:easy", "run:easy", "run:long"]);
    assert_eq!(ask("endurance", "regular", 1), ["run:easy"]);
    assert_eq!(ask("endurance", "regular", 2), ["run:easy", "run:long"]);
    assert_eq!(ask("endurance", "regular", 3), ["run:hard", "run:easy", "run:long"]);
    assert_eq!(ask("endurance", "regular", 5), ["run:hard", "run:easy", "run:easy", "run:easy", "run:long"]);
    // Due sport: il lungo a quello con più sedute, a parità al primo scelto; gli altri si alternano.
    let two = guide(&c, json!({ "sports": [{ "sport": "swim", "count": 1 }, { "sport": "cycle", "count": 3 }] }));
    assert_eq!(kinds(&two), ["swim:easy", "cycle:easy", "cycle:easy", "cycle:long"]);
    assert_eq!(kinds(&guide(&c, json!({ "sports": [{ "sport": "swim", "count": 2 }, { "sport": "run", "count": 2 }] }))).last().unwrap(), "swim:long");
    // Per ogni combinazione: tante sedute quante chieste, al massimo una intensa e una lunga, la camminata mai intensa.
    for goal in ["regular", "endurance"] {
        for level in ["beginner", "sometimes", "regular"] {
            for (a, b) in (0..=7).flat_map(|a| (0..=7).map(move |b| (a, b))).filter(|(a, b)| a + b > 0) {
                let v = guide(&c, json!({ "goal": goal, "sports": [{ "sport": "walk", "count": a, "level": level }, { "sport": "run", "count": b, "level": level }] }));
                let k = kinds(&v);
                let count = |p: &str| k.iter().filter(|x| x.contains(p)).count() as i64;
                assert_eq!((count("walk"), count("run")), (a, b), "{k:?}");
                assert!(count("hard") <= 1 && count("long") <= 1 && count("walk:hard") == 0, "{k:?}");
            }
        }
    }
}

#[test]
fn the_guide_refuses_what_makes_no_sense() {
    let c = db();
    for a in [json!({ "sports": [] }), json!({ "sports": [{ "sport": "run", "count": 0 }] }), json!({ "sports": [{ "sport": "run", "count": 8 }] }), json!({ "sports": [{ "sport": "volo", "count": 1 }] }), json!({}),
        json!({ "sports": [{ "sport": "run", "count": 1 }, { "sport": "run", "count": 2 }] }), json!({ "goal": "distance", "sports": [{ "sport": "run", "count": 1 }] }), json!({ "minutes": 5, "sports": [{ "sport": "run", "count": 1 }] }),
        json!({ "goal": "vincere", "sports": [{ "sport": "run", "count": 1 }] }), json!({ "strength_sessions": 8, "sports": [{ "sport": "run", "count": 1 }] }), json!({ "weekdays": [0], "sports": [{ "sport": "run", "count": 1 }] }),
        json!({ "sports": [{ "sport": "run", "count": 7 }, { "sport": "swim", "count": 7 }, { "sport": "cycle", "count": 1 }] })] {
        let mut a = a;
        a["area"] = json!("cardio");
        assert_eq!(code(&c, "plans.generate", a.clone()), "invalid_argument", "{a}");
    }
    assert_eq!(code(&c, "plans.generate", json!({ "area": "strength" })), "invalid_argument");
}

#[test]
fn lengths_come_from_what_was_recorded_and_never_pass_the_time_available() {
    let c = db();
    let long = |a: Value| guide(&c, a)["plan"]["sessions"].as_array().unwrap().last().unwrap().clone();
    let ask = |m: i64| json!({ "goal": "endurance", "minutes": m, "sports": [{ "sport": "run", "count": 3, "level": "sometimes" }] });
    // Senza registrazioni: 30 minuti per chi corre ogni tanto, il lungo un quarto in più.
    assert_eq!((guide(&c, ask(60))["plan"]["sessions"][0]["target_s"].as_i64(), long(ask(60))["target_s"].as_i64()), (Some(1800), Some(2100)));
    assert_eq!(long(ask(20))["target_s"], 1200);
    for (d, s, m) in [("2026-12-10", 1500, 4000.0), ("2026-12-15", 2100, 6000.0), ("2026-12-20", 2700, 7500.0)] {
        done(&c, "run", d, s, Some(m));
    }
    // Vecchia di oltre 30 giorni: non conta.
    done(&c, "run", "2026-10-01", 9000, Some(25_000.0));
    assert_eq!(guide(&c, ask(60))["plan"]["sessions"][0]["target_s"], 2100, "la mediana");
    let d = json!({ "goal": "distance", "distance_m": 21_000, "minutes": 60, "sports": [{ "sport": "run", "count": 3, "level": "sometimes" }] });
    assert_eq!(long(d.clone())["target_m"], 8200.0, "il 10% in più di 7,5 km, per difetto");
    let v = guide(&c, d);
    assert!(v["notes"].to_string().contains("non promette una data"));
}

#[test]
fn the_guide_is_deterministic_and_never_writes() {
    let c = db();
    run(&c, "system.load_demo", json!({}));
    let before = store::export_all(&c).unwrap();
    let a = json!({ "goal": "endurance", "sports": [{ "sport": "run", "count": 3, "level": "regular" }, { "sport": "swim", "count": 1 }], "strength_sessions": 3, "strength_weekdays": [1, 3, 5], "weekdays": [2, 4, 6, 7] });
    let one = guide(&c, a.clone());
    assert_eq!(one, guide(&c, a));
    let m = json!({ "area": "mobility", "times": 3, "zones": ["fianchi"], "date": "2026-12-28" });
    assert_eq!(run(&c, "plans.generate", m.clone()), run(&c, "plans.generate", m));
    assert_eq!(store::export_all(&c).unwrap()["tables"], before["tables"]);
    // I giorni della pesistica restano nella bozza finché non si salva, e una riga lo dice.
    assert_eq!(one["strength_days"].as_array().unwrap().len(), 3);
    assert!(one["notes"].to_string().contains("anche nella tua scheda"));
    let mut p = one["plan"].clone();
    p["strength_days"] = one["strength_days"].clone();
    run(&c, "plans.save", p);
    assert_eq!(n(&c, "SELECT COUNT(*) FROM program_days WHERE weekdays IS NOT NULL"), 3);
}

/// La bozza sta nei giorni della persona, anche con la settimana piena, e senza giorni resta in sequenza.
#[test]
fn the_draft_uses_only_the_days_given() {
    let c = db();
    let days = |v: &Value| v["plan"]["sessions"].as_array().unwrap().iter().flat_map(|x| x["weekdays"].as_array().unwrap().iter().map(|d| d.as_i64().unwrap())).collect::<Vec<_>>();
    let ask = |n: i64, w: Value| guide(&c, json!({ "goal": "endurance", "sports": [{ "sport": "run", "count": n, "level": "regular" }], "weekdays": w }));
    assert!(days(&ask(4, Value::Null)).is_empty());
    assert!(days(&ask(4, json!([2, 6]))).iter().all(|d| [2, 6].contains(d)));
    let full = ask(7, json!([1, 2, 3, 4, 5, 6, 7]));
    assert_eq!(days(&full).len(), 7);
    // Sette su sette con tutti i giorni: resta un giorno libero.
    assert!(full["week"]["days"].as_array().unwrap().iter().any(|d| d["items"].as_array().unwrap().is_empty()), "{}", full["week"]);
    let v = ask(3, json!([1, 2, 3, 4, 5, 6, 7]));
    assert_eq!(v["week"]["conflicts"], json!([]), "tre corse in una settimana libera");
}

// ---------- Guida della mobilità ----------

#[test]
fn mobility_gives_the_times_asked_within_the_minutes() {
    let c = db();
    for times in 1..=7 {
        for minutes in [5, 10, 15] {
            for zones in [json!([]), json!(["collo"]), json!(["fianchi", "gambe", "schiena"])] {
                let v = run(&c, "plans.generate", json!({ "area": "mobility", "times": times, "minutes": minutes, "zones": zones, "date": "2026-12-28" }));
                let s = v["plan"]["sessions"].as_array().unwrap();
                assert_eq!(s.len(), times as usize);
                for x in s {
                    let secs: i64 = x["items"].as_array().unwrap().iter().map(|e| e["seconds"].as_i64().unwrap() * e["sides"].as_i64().unwrap()).sum();
                    assert!(secs > 0 && secs <= minutes * 60, "{times} × {minutes}: {secs}");
                    if zones[0] == "collo" {
                        assert!(x["items"].as_array().unwrap().iter().all(|e| e["zone"] == "collo"));
                    }
                }
                run(&c, "plans.save", v["plan"].clone());
            }
        }
    }
    let v = run(&c, "plans.generate", json!({ "area": "mobility", "times": 1, "minutes": 5 }));
    assert!(!v["left_out"].as_array().unwrap().is_empty() && v["notes"].to_string().contains("restano fuori"), "dice ciò che resta fuori");
    assert_eq!(code(&c, "plans.generate", json!({ "area": "mobility", "times": 8 })), "invalid_argument");
    assert_eq!(code(&c, "plans.generate", json!({ "area": "mobility", "zones": ["ginocchia"] })), "invalid_argument");
}

#[test]
fn own_exercises_come_first_and_legs_start_the_order_of_who_runs() {
    let c = db();
    let own = json!([{ "name": "Il mio esercizio inventato", "seconds": 45, "sides": 2, "zone": "schiena" }]);
    let v = run(&c, "plans.generate", json!({ "area": "mobility", "times": 2, "minutes": 5, "own": own, "zones": ["collo"] }));
    for s in v["plan"]["sessions"].as_array().unwrap() {
        assert_eq!((s["items"][0]["name"].as_str(), s["items"][0]["seconds"].as_i64()), (Some("Il mio esercizio inventato"), Some(45)));
    }
    let v = run(&c, "plans.generate", json!({ "area": "mobility", "times": 2, "minutes": 5, "sports": [{ "sport": "run", "count": 2 }] }));
    assert_eq!(v["plan"]["sessions"][0]["items"][0]["zone"], "gambe");
    let v = run(&c, "plans.generate", json!({ "area": "mobility", "times": 2, "minutes": 3, "own": [{ "name": "Lunghissimo", "seconds": 600 }] }));
    assert!(v["notes"].to_string().contains("«Lunghissimo» dura più di una seduta"));
}

/// Le parole vietate non entrano mai in ciò che si legge.
#[test]
fn the_texts_never_speak_of_pain_or_diagnosis() {
    for f in [include_str!("plans.rs"), include_str!("plans_guide.rs"), include_str!("week.rs")] {
        let t = f.to_lowercase();
        for w in ["dolor", "diagnos", "infortun", "anabolic", "aerobic", "in ritardo", "terapi", "prevenzion"] {
            assert!(!t.contains(w), "{w}");
        }
    }
}

/// Un modulo aperto salva l'elenco intero: con `expected` non copre ciò che intanto ha scritto un altro.
#[test]
fn a_form_opened_before_does_not_cover_what_the_ai_wrote_meanwhile() {
    let c = db();
    let id = run(&c, "plans.save", three([json!([1]), json!([]), json!([])]))["id"].clone();
    let get = || run(&c, "plans.get", json!({ "id": id }));
    let opened = get();
    assert_eq!(opened["revision"], get()["revision"]);
    let form = |p: &Value, name: &str| json!({ "id": id, "area": "cardio", "name": name, "sessions": p["sessions"], "expected": p["revision"] });
    // L'IA aggiunge una seduta mentre il modulo è aperto.
    let mut more = opened["sessions"].as_array().unwrap().clone();
    more.push(json!({ "name": "Aggiunta dall'IA", "sport": "run", "target_s": 1200 }));
    run(&c, "plans.apply", json!({ "plan": { "id": id, "area": "cardio", "name": opened["name"], "sessions": more }, "preview": false, "expected": opened["revision"] }));
    let now = get();
    assert_ne!(now["revision"], opened["revision"]);
    assert_eq!(code(&c, "plans.save", form(&opened, "Nome del modulo")), "changed");
    assert_eq!(get(), now, "non ha scritto niente");
    // Riaperto, si salva; la risposta porta la revisione nuova, e «Annulla» la usa.
    let saved = run(&c, "plans.save", form(&now, "Nome del modulo"));
    assert_eq!(saved["revision"], get()["revision"]);
    // Attivarlo non cambia ciò che il modulo riscrive.
    run(&c, "plans.activate", json!({ "id": id }));
    assert_eq!(saved["revision"], get()["revision"]);
    // Senza `expected`, come le app già uscite.
    run(&c, "plans.save", json!({ "id": id, "area": "cardio", "name": "Senza controllo", "sessions": opened["sessions"] }));
    assert_eq!(get()["sessions"].as_array().unwrap().len(), 3);
    assert_eq!(code(&c, "plans.save", json!({ "id": id, "area": "cardio", "name": "x", "sessions": opened["sessions"], "expected": 7 })), "invalid_argument");
}

#[test]
fn the_running_plan_has_the_same_guard() {
    let c = db();
    let get = || run(&c, "training.run.plan.get", json!({}));
    let empty = get();
    run(&c, "training.run.plan.save", json!({ "sessions": [{ "name": "Facile", "target_m": 5000 }], "expected": empty["revision"] }));
    let opened = get();
    assert_eq!(run(&c, "plans.get", json!({ "id": 0 }))["revision"], opened["revision"], "l'editor lo legge come programma");
    let mut l = opened["sessions"].as_array().unwrap().clone();
    l.push(json!({ "name": "Lungo", "target_s": 3600 }));
    run(&c, "training.run.plan.save", json!({ "sessions": l }));
    let now = get();
    assert_eq!(code(&c, "training.run.plan.save", json!({ "sessions": opened["sessions"], "expected": opened["revision"] })), "changed");
    assert_eq!(get(), now);
    // Una corsa registrata non è una modifica del piano.
    run(&c, "training.activity.save", json!({ "kind": "run", "name": "Corsa", "started_at": "2026-12-28T07:00:00", "duration_s": 1500, "distance_m": 5000.0, "run_plan_id": now["sessions"][0]["id"] }));
    assert_eq!(get()["revision"], now["revision"]);
    run(&c, "training.run.plan.save", json!({ "sessions": [], "expected": now["revision"] }));
}

/// L'IA conferma ciò che ha mostrato: se dopo l'anteprima qualcuno ha cambiato il programma, non si tocca niente.
#[test]
fn apply_writes_only_over_the_version_it_showed() {
    let c = db();
    let id = run(&c, "plans.save", three([json!([1]), json!([]), json!([])]))["id"].clone();
    let get = || run(&c, "plans.get", json!({ "id": id }));
    let opened = get();
    let plan = json!({ "id": id, "name": "Nome dell'IA", "sessions": opened["sessions"] });
    let shown = run(&c, "plans.apply", json!({ "plan": plan }));
    assert_eq!(shown["revision"], opened["revision"]);
    assert!(run(&c, "plans.apply", json!({ "plan": three([json!([]), json!([]), json!([])]) }))["revision"].is_null(), "un programma nuovo non ne ha");
    // Senza dire da quale versione si parte non si riscrive un programma che c'è.
    assert_eq!(code(&c, "plans.apply", json!({ "plan": plan, "preview": false })), "invalid_argument");
    // Intanto la persona aggiunge una seduta.
    let mut more = opened["sessions"].as_array().unwrap().clone();
    more.push(json!({ "name": "Aggiunta a mano", "sport": "run", "target_s": 1200 }));
    run(&c, "plans.save", json!({ "id": id, "area": "cardio", "name": opened["name"], "sessions": more }));
    let now = get();
    assert_eq!(code(&c, "plans.apply", json!({ "plan": plan, "preview": false, "expected": shown["revision"] })), "changed");
    assert_eq!(get(), now, "non ha scritto niente");
    // Una nuova anteprima dice che la seduta andrebbe via, e con quella revisione si salva.
    let again = run(&c, "plans.apply", json!({ "plan": plan }));
    assert!(again["changes"].as_array().unwrap().contains(&json!("Toglie la seduta «Aggiunta a mano».")), "{again}");
    let done = run(&c, "plans.apply", json!({ "plan": plan, "preview": false, "expected": again["revision"] }));
    assert_eq!((done["saved"].as_bool(), &done["revision"]), (Some(true), &get()["revision"]));
}

/// «Annulla» dopo «Ricomincia» toglie la copia solo se è ancora com'era.
#[test]
fn undoing_a_restart_keeps_a_copy_someone_has_changed() {
    for touched in [false, true] {
        let c = db();
        old_plan(&c);
        let r = run(&c, "plans.restart_run", json!({}));
        let id = r["active"].clone();
        if touched {
            let p = run(&c, "plans.get", json!({ "id": id }));
            run(&c, "plans.save", json!({ "id": id, "area": "cardio", "name": "Cambiata a mano", "sessions": p["sessions"] }));
        }
        run(&c, "plans.undo_activate", r["undo"].clone());
        let left = n(&c, "SELECT COUNT(*) FROM activity_plans");
        assert_eq!(left, i64::from(touched), "modificata: {touched}");
        assert_eq!(n(&c, "SELECT COUNT(activated_at) FROM activity_plans"), 0, "l'attivazione si annulla comunque");
    }
}
