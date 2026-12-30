//! Prove della settimana unica. Tutti i dati sono inventati. Il 28/12/2026 è un lunedì.
use super::*;
use crate::{dispatch, store};
use std::collections::BTreeMap;

const TODAY: &str = "2026-12-28";

fn db() -> Connection {
    store::open(":memory:").unwrap()
}
fn run(c: &Connection, cmd: &str, a: Value) -> Value {
    dispatch(c, cmd, &a).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message))
}
/// Una scheda attiva: (nome, serie di gambe, giorni della settimana). Senza gambe è un giorno di petto.
fn lifts(c: &Connection, days: &[(&str, i64, Value)]) -> i64 {
    let of = |m: &str| -> i64 { c.query_row("SELECT id FROM exercises WHERE muscle = ?1 ORDER BY id LIMIT 1", [m], |r| r.get(0)).unwrap() };
    let list: Vec<Value> = days.iter().map(|(name, legs, w)| {
        let (id, sets) = if *legs > 0 { (of("Quadricipiti"), *legs) } else { (of("Petto"), 4) };
        json!({ "name": name, "weekdays": w, "exercises": [{ "exercise_id": id, "sets": sets, "reps_min": 8, "reps_max": 10 }] })
    }).collect();
    run(c, "training.programs.save", json!({ "name": "Scheda inventata", "activate": true, "days": list }))["id"].as_i64().unwrap()
}
/// Un programma di cardio attivo: (nome, sport, tipo, giorni).
fn cardio(c: &Connection, list: &[(&str, &str, &str, Value)]) -> i64 {
    let s: Vec<Value> = list.iter().map(|(name, sport, intent, w)| json!({ "name": name, "sport": sport, "intent": intent, "weekdays": w })).collect();
    run(c, "plans.save", json!({ "area": "cardio", "name": "Cardio inventato", "sessions": s, "activate": true }))["id"].as_i64().unwrap()
}
fn week(c: &Connection) -> Value {
    run(c, "week.get", json!({ "date": TODAY }))
}
/// «regola/livello» di ogni conflitto.
fn rules(v: &Value) -> Vec<String> {
    v["conflicts"].as_array().unwrap().iter().map(|x| format!("{}/{}", x["rule"].as_str().unwrap(), x["level"].as_str().unwrap())).collect()
}
fn to(v: &Value) -> Vec<i64> {
    v["proposals"].as_array().unwrap().iter().filter_map(|p| p["to"].as_i64()).collect()
}

#[test]
fn an_empty_archive_has_an_empty_week() {
    let c = db();
    let v = week(&c);
    assert_eq!((v["days"].as_array().unwrap().len(), v["has_days"].as_bool(), v["open"].as_i64()), (7, Some(false), Some(0)));
    assert_eq!((v["conflicts"].clone(), v["order"].clone(), v["unscheduled"].clone(), v["tips"].clone()), (json!([]), json!([]), json!([]), json!([])));
    // Il piano di corsa è un elenco in ordine: non entra nella settimana.
    run(&c, "training.run.plan.save", json!({ "sessions": [{ "name": "Lungo", "target_m": 9000 }] }));
    assert_eq!(week(&c), v);
}

/// L'esempio del progetto: gambe lunedì e giovedì, ripetute il martedì.
#[test]
fn hard_running_the_day_after_legs_goes_to_saturday_first() {
    let c = db();
    lifts(&c, &[("Gambe A", 10, json!([1])), ("Gambe B", 10, json!([4]))]);
    cardio(&c, &[("Ripetute", "run", "hard", json!([2]))]);
    let v = week(&c);
    assert_eq!(rules(&v), ["R3/conflict"]);
    let x = &v["conflicts"][0];
    assert_eq!(x["text"], "«Ripetute» è il giorno dopo le gambe (lunedì).");
    assert_eq!(to(x), [6, 3, 7]);
    assert_eq!((x["proposals"][0]["note"].clone(), x["proposals"][1]["note"].as_str()), (Value::Null, Some("Il giorno dopo ci sono le gambe.")));
    assert_eq!(x["proposals"][0]["label"], "Fai «Ripetute» sabato invece di martedì");
    assert_eq!(v["open"], 1);
}

#[test]
fn the_week_repeats_so_sunday_legs_count_for_monday() {
    let c = db();
    lifts(&c, &[("Gambe", 10, json!([7]))]);
    cardio(&c, &[("Il lungo", "run", "long", json!([1]))]);
    assert_eq!(rules(&week(&c)), ["R3/conflict"]);
    // E il lungo di domenica è il giorno prima delle gambe di lunedì: solo una nota.
    let c = db();
    lifts(&c, &[("Gambe", 10, json!([1]))]);
    cardio(&c, &[("Il lungo", "run", "long", json!([7]))]);
    let v = week(&c);
    assert_eq!((rules(&v), v["open"].as_i64()), (vec!["R6/note".to_string()], Some(0)));
}

#[test]
fn heavy_legs_and_the_long_run_on_the_same_day() {
    let c = db();
    lifts(&c, &[("Gambe", 10, json!([6]))]);
    cardio(&c, &[("Il lungo", "run", "long", json!([6]))]);
    let v = week(&c);
    assert_eq!(rules(&v), ["R6/conflict"]);
    let p = v["conflicts"][0]["proposals"].as_array().unwrap();
    assert_eq!((p.len(), p[2]["kind"].as_str(), p[2]["label"].as_str()), (3, Some("order"), Some("Tieni tutto nello stesso giorno, prima i pesi")));
    assert_eq!(to(&v["conflicts"][0]), [1, 2], "lontano dalle gambe, il più vicino al lunedì");
    // Facile, o camminata lunga: nessun conflitto, solo il consiglio sull'ordine.
    for (name, sport, intent) in [("Corsa facile", "run", "easy"), ("Camminata lunga", "walk", "long")] {
        cardio(&c, &[(name, sport, intent, json!([6]))]);
        let v = week(&c);
        assert_eq!((rules(&v).len(), v["tips"][0]["rule"].as_str()), (0, Some("R2")), "{name}");
        assert_eq!(v["days"][5]["items"].as_array().unwrap().iter().map(|x| x["area"].as_str().unwrap()).collect::<Vec<_>>(), ["strength", "cardio"]);
    }
}

#[test]
fn who_puts_cardio_first_reads_the_cardio_first() {
    let c = db();
    lifts(&c, &[("Petto", 0, json!([2]))]);
    let v = run(&c, "week.check", json!({ "date": TODAY, "plan": { "area": "cardio", "name": "x", "answers": { "priority": "cardio" }, "sessions": [{ "name": "Facile", "sport": "run", "intent": "easy", "weekdays": [2] }] } }));
    assert_eq!(v["days"][1]["items"][0]["area"], "cardio");
    assert!(v["tips"][0]["text"].as_str().unwrap().contains("prima il cardio, poi i pesi"));
}

/// Nella guida i giorni della pesistica non sono ancora salvati: spostando una seduta, il controllo li legge dalle risposte.
#[test]
fn the_strength_days_given_in_the_guide_count_before_saving() {
    let c = db();
    lifts(&c, &[("Gambe", 10, json!([]))]);
    let ask = |days: Value| run(&c, "week.check", json!({ "date": TODAY, "strength_weekdays": days, "plan": { "area": "cardio", "name": "x", "sessions": [{ "name": "Ripetute", "sport": "run", "intent": "hard", "weekdays": [2] }] } }));
    assert_eq!(rules(&ask(json!([1]))), ["R3/conflict"]);
    assert!(rules(&ask(json!([4]))).is_empty());
    assert!(rules(&ask(Value::Null)).is_empty());
    assert!(week(&c)["days"][0]["items"].as_array().unwrap().is_empty(), "il controllo non scrive i giorni");
}

/// Chi ha cominciato con i pesi da meno di quattro settimane: due giorni dopo le gambe, non uno.
#[test]
fn beginners_with_weights_get_two_days() {
    let c = db();
    lifts(&c, &[("Gambe", 10, json!([1]))]);
    cardio(&c, &[("Ripetute", "run", "hard", json!([3]))]);
    let first = |day: &str| {
        c.execute("DELETE FROM workouts", []).unwrap();
        c.execute("INSERT INTO workouts (name, kind, started_at, status) VALUES ('Pesi inventati', 'strength', ?1, 'done')", [format!("{day}T18:00:00")]).unwrap();
        rules(&week(&c))
    };
    assert!(rules(&week(&c)).is_empty(), "senza registrazioni non si sa: vale la regola di tutti");
    assert_eq!(first("2026-12-20"), ["R3/conflict"]);
    assert!(first("2026-10-01").is_empty());
}

#[test]
fn hard_and_long_want_a_day_between() {
    let c = db();
    cardio(&c, &[("Ripetute", "run", "hard", json!([3])), ("Bici lunga", "cycle", "long", json!([4]))]);
    let v = week(&c);
    assert_eq!(rules(&v), ["R11/conflict"]);
    assert!(!to(&v["conflicts"][0]).is_empty());
    cardio(&c, &[("Ripetute", "run", "hard", json!([3])), ("Bici lunga", "cycle", "long", json!([5]))]);
    assert!(rules(&week(&c)).is_empty());
    // Anche fra domenica e lunedì.
    cardio(&c, &[("Ripetute", "run", "hard", json!([1])), ("Bici lunga", "cycle", "long", json!([7]))]);
    assert_eq!(rules(&week(&c)), ["R11/conflict"]);
}

#[test]
fn seven_days_out_of_seven_is_said_but_never_blocked() {
    let c = db();
    lifts(&c, &[("Petto A", 0, json!([1])), ("Petto B", 0, json!([3])), ("Petto C", 0, json!([5]))]);
    let id = cardio(&c, &[("Facile", "run", "easy", json!([2, 4, 6, 7]))]);
    let v = week(&c);
    assert_eq!(rules(&v), ["R12/conflict"]);
    let p = v["conflicts"][0]["proposals"].as_array().unwrap();
    assert!(p.iter().any(|x| x["kind"] == "move") && p.last().unwrap()["label"] == "Togli una seduta" && p.len() <= 3, "{p:?}");
    // Salvato e attivo lo stesso.
    assert_eq!(run(&c, "plans.get", json!({ "id": id }))["active"], true);
    // La mobilità non toglie il giorno libero.
    let c = db();
    run(&c, "plans.save", json!({ "area": "mobility", "name": "Mobilità", "activate": true, "sessions": [{ "name": "Ogni giorno", "items": [{ "name": "Fianchi", "seconds": 90 }], "weekdays": [1, 2, 3, 4, 5, 6, 7] }] }));
    assert!(rules(&week(&c)).is_empty());
}

#[test]
fn long_holds_on_a_lifting_day_are_a_conflict_unless_done_after() {
    let c = db();
    lifts(&c, &[("Petto", 0, json!([2])), ("Schiena", 0, json!([4]))]);
    let plan = |seconds: i64, days: Value, when: &str| json!({ "area": "mobility", "name": "Mobilità", "activate": true, "answers": { "when": when }, "sessions": [{ "name": "Fianchi", "items": [{ "name": "Fianchi", "seconds": seconds }], "weekdays": days }] });
    // Tenute brevi: niente, anche nello stesso giorno.
    run(&c, "plans.save", plan(60, json!([2]), "any"));
    assert!(rules(&week(&c)).is_empty() && week(&c)["tips"].as_array().unwrap().is_empty());
    // Lunghe in due giorni di pesi: un conflitto solo, con due giorni liberi fra cui scegliere e il consiglio non ripetuto.
    let saved = run(&c, "plans.save", plan(90, json!([2, 4]), "any"));
    let v = week(&c);
    assert_eq!((rules(&v), v["open"].as_i64()), (vec!["R7/conflict".to_string()], Some(1)));
    assert_eq!(saved["conflicts"][0]["rule"], "R7");
    assert_eq!(v["conflicts"][0]["text"], "«Fianchi» ha tenute di oltre 60 secondi nello stesso giorno dei pesi (martedì, giovedì).");
    assert!(v["tips"].as_array().unwrap().is_empty());
    let p = v["conflicts"][0]["proposals"].clone();
    assert_eq!(p.as_array().unwrap().iter().map(|x| x["kind"].as_str().unwrap()).collect::<Vec<_>>(), ["move", "move", "order"]);
    // «Prima i pesi»: resta il consiglio, il conflitto è lasciato così.
    run(&c, "week.keep", json!({ "key": v["conflicts"][0]["key"], "date": "2026-12-28" }));
    let kept = week(&c);
    assert_eq!((kept["open"].as_i64(), &kept["tips"][0]["rule"]), (Some(0), &json!("R7")));
    // Spostando tutti e due i giorni il conflitto sparisce.
    for _ in 0..2 {
        let p = week(&c)["conflicts"][0]["proposals"][0].clone();
        run(&c, "week.move", json!({ "area": "mobility", "id": p["id"], "from": p["from"], "to": p["to"], "date": "2026-12-28" }));
    }
    assert!(rules(&week(&c)).is_empty(), "{}", week(&c)["conflicts"]);
    // Chi la fa dopo l'allenamento è già a posto: solo il consiglio.
    run(&c, "plans.save", plan(90, json!([2]), "after"));
    let v = week(&c);
    assert!(rules(&v).is_empty() && v["tips"][0]["rule"] == "R7");
    // La guida, senza una preferenza, mette le tenute lunghe nei giorni senza pesi.
    let g = run(&c, "plans.generate", json!({ "area": "mobility", "times": 2, "minutes": 10, "own": [{ "name": "Fianchi", "seconds": 90 }], "date": "2026-12-28" }));
    assert!(rules(&g["week"]).is_empty(), "{}", g["week"]["conflicts"]);
}

#[test]
fn more_than_one_hard_session_is_only_a_note() {
    let c = db();
    cardio(&c, &[("Ripetute", "run", "hard", json!([1])), ("Bici intensa", "cycle", "hard", json!([4]))]);
    let v = week(&c);
    assert_eq!((rules(&v), v["open"].as_i64()), (vec!["R13/note".to_string()], Some(0)));
}

#[test]
fn a_long_run_far_beyond_the_month_is_a_note_with_a_smaller_target() {
    let c = db();
    c.execute("INSERT INTO workouts (name, kind, started_at, status, duration_s, distance_m) VALUES ('Corsa inventata', 'run', '2026-12-20T07:00:00', 'done', 3000, 8000)", []).unwrap();
    let with = |m: i64| run(&c, "week.check", json!({ "date": TODAY, "plan": { "area": "cardio", "name": "x", "sessions": [{ "name": "Il lungo", "sport": "run", "intent": "long", "target_m": m }] } }));
    assert!(rules(&with(8800)).is_empty());
    let v = with(12_000);
    assert_eq!((rules(&v), v["conflicts"][0]["proposals"][0]["target_m"].as_f64()), (vec!["R4/note".to_string()], Some(8800.0)));
    assert_eq!(v["conflicts"][0]["text"], "«Il lungo» è di 12 km; la corsa più lunga degli ultimi 30 giorni è di 8 km.");
    // I numeri a parte: in inglese e in miglia la frase si compone da qui, e deve dire le due distanze.
    assert_eq!((v["conflicts"][0]["target_m"].as_f64(), v["conflicts"][0]["longest_m"].as_f64()), (Some(12_000.0), Some(8000.0)));
}

#[test]
fn areas_and_sports_switched_off_do_not_count() {
    let c = db();
    lifts(&c, &[("Gambe", 10, json!([1]))]);
    cardio(&c, &[("Ripetute", "run", "hard", json!([2]))]);
    let set = |k: &str, v: &str| run(&c, "settings.set", json!({ "key": k, "value": v }));
    for k in ["training.area.strength", "training.area.cardio", "training.sport.run"] {
        assert_eq!(rules(&week(&c)), ["R3/conflict"], "{k}");
        set(k, "false");
        assert!(rules(&week(&c)).is_empty(), "{k}");
        set(k, "true");
    }
    // Uno sport qualsiasi segue «Altri sport».
    cardio(&c, &[("Attività intensa", "other", "hard", json!([2]))]);
    assert_eq!(rules(&week(&c)), ["R3/conflict"]);
    set("training.area.sports", "false");
    assert!(rules(&week(&c)).is_empty());
}

/// Senza giorni fissi: nessun conflitto, e un ordine consigliato con dentro tutto.
#[test]
fn without_days_there_is_only_an_order() {
    let c = db();
    lifts(&c, &[("Gambe", 10, Value::Null), ("Petto", 0, Value::Null)]);
    cardio(&c, &[("Il lungo", "run", "long", json!([])), ("Corsa facile", "run", "easy", json!([]))]);
    let v = week(&c);
    assert_eq!((v["has_days"].as_bool(), rules(&v).len(), v["unscheduled"].as_array().unwrap().len(), v["order"].as_array().unwrap().len()), (Some(false), 0, 4, 4));
    // Gambe il lunedì e petto il giovedì nella settimana di prova: il lungo non viene subito dopo le gambe.
    let o: Vec<&str> = v["order"].as_array().unwrap().iter().map(|x| x["name"].as_str().unwrap()).collect();
    assert_eq!(o[0], "Gambe");
    assert_ne!(o[1], "Il lungo", "{o:?}");
}

/// Una scheda che ruota: più giorni negli stessi giorni della settimana. Conta il più pesante, e in un giorno se ne fa una sola.
#[test]
fn a_rotating_program_counts_its_heaviest_day() {
    let c = db();
    let w = json!([1, 3, 5]);
    lifts(&c, &[("Gambe", 10, w.clone()), ("Petto", 0, w)]);
    cardio(&c, &[("Ripetute", "run", "hard", json!([2]))]);
    let v = week(&c);
    assert!(rules(&v).contains(&"R3/conflict".to_string()));
    assert!(!rules(&v).contains(&"R12/conflict".to_string()));
}

#[test]
fn warm_up_sets_do_not_make_a_heavy_day() {
    let set = |t: &str| json!({ "set_type": t });
    let list = |w: usize, k: usize| json!({ "muscle": "Quadricipiti", "sets": w + k, "set_list": (0..w).map(|_| set("warmup")).chain((0..k).map(|_| set("working"))).collect::<Vec<_>>() });
    assert_eq!(leg_sets(&[list(3, 4)]), 4);
    assert_eq!(leg_sets(&[json!({ "muscle": "Femorali", "sets": 3, "set_list": null }), json!({ "muscle": "Glutei", "sets": 3 }), json!({ "muscle": "Polpacci", "sets": 9 }), json!({ "muscle": "Petto", "sets": 9 })]), 6);
}

#[test]
fn checking_and_reading_never_write() {
    let c = db();
    let legs = lifts(&c, &[("Gambe", 10, json!([1]))]);
    cardio(&c, &[("Ripetute", "run", "hard", json!([2]))]);
    let before = store::export_all(&c).unwrap();
    c.pragma_update(None, "query_only", true).unwrap();
    week(&c);
    run(&c, "week.check", json!({ "program_id": legs }));
    let v = run(&c, "week.check", json!({ "date": TODAY, "plan": { "area": "cardio", "name": "x", "sessions": [{ "name": "Il lungo", "sport": "run", "intent": "long", "weekdays": [5] }] } }));
    assert!(rules(&v).is_empty(), "la bozza prende il posto del programma attivo");
    assert_eq!(dispatch(&c, "week.check", &json!({ "program_id": 999 })).unwrap_err().code, "not_found");
    c.pragma_update(None, "query_only", false).unwrap();
    assert_eq!(store::export_all(&c).unwrap()["tables"], before["tables"]);
}

#[test]
fn a_move_solves_the_conflict_and_can_be_undone() {
    let c = db();
    lifts(&c, &[("Gambe", 10, json!([1]))]);
    cardio(&c, &[("Ripetute", "run", "hard", json!([2]))]);
    let x = week(&c)["conflicts"][0]["proposals"][0].clone();
    let r = run(&c, "week.move", json!({ "area": x["area"], "id": x["id"], "from": x["from"], "to": x["to"], "date": TODAY }));
    assert_eq!(r["conflicts"], json!([]));
    run(&c, "week.move", r["undo"].clone());
    assert_eq!(rules(&week(&c)), ["R3/conflict"]);
    // Anche un giorno di pesistica, e su un giorno che c'era già: annullando resta com'era.
    let day = c.query_row("SELECT id FROM program_days", [], |r| r.get::<_, i64>(0)).unwrap();
    run(&c, "week.set_days", json!({ "days": [{ "id": day, "weekdays": [1, 4] }] }));
    let r = run(&c, "week.move", json!({ "area": "strength", "id": day, "from": 1, "to": 4 }));
    let days = || c.query_row("SELECT weekdays FROM program_days", [], |r| r.get::<_, String>(0)).unwrap();
    assert_eq!(days(), "4");
    run(&c, "week.move", r["undo"].clone());
    assert_eq!(days(), "1,4");
    let e = |a: Value| dispatch(&c, "week.move", &a).unwrap_err().code;
    assert_eq!(e(json!({ "area": "strength", "id": day, "from": 6, "to": 2 })), "changed");
    assert_eq!(e(json!({ "area": "strength", "id": 999, "to": 2 })), "not_found");
    assert_eq!(e(json!({ "area": "strength", "id": day })), "invalid_argument");
    assert_eq!(e(json!({ "area": "strength", "id": day, "to": 8 })), "invalid_argument");
    assert_eq!(dispatch(&c, "week.set_days", &json!({ "days": [{ "id": day, "weekdays": [2] }, { "id": 999, "weekdays": [1] }] })).unwrap_err().code, "not_found");
    assert_eq!(days(), "1,4", "tutto o niente");
}

#[test]
fn leave_it_like_this_lasts_until_the_week_changes() {
    let c = db();
    lifts(&c, &[("Gambe", 10, json!([1]))]);
    let id = cardio(&c, &[("Ripetute", "run", "hard", json!([2]))]);
    let key = week(&c)["conflicts"][0]["key"].clone();
    run(&c, "week.keep", json!({ "key": key, "date": TODAY }));
    let v = week(&c);
    assert_eq!((v["conflicts"][0]["kept"].as_bool(), v["open"].as_i64()), (Some(true), Some(0)));
    run(&c, "week.keep", json!({ "key": key, "on": false, "date": TODAY }));
    assert_eq!(week(&c)["open"], 1);
    run(&c, "week.keep", json!({ "key": key, "date": TODAY }));
    run(&c, "plans.save", json!({ "id": id, "sessions": [{ "name": "Ripetute" }, { "name": "Facile", "sport": "run", "intent": "easy", "weekdays": [5] }] }));
    assert_eq!(week(&c)["open"], 1, "la settimana è cambiata: si chiede di nuovo");
    assert_eq!(dispatch(&c, "week.keep", &json!({ "key": "R9:niente", "date": TODAY })).unwrap_err().code, "changed");
}

/// Cambiare programma vale da subito anche con un conflitto: si avvisa, non si blocca.
#[test]
fn activating_with_a_conflict_works_and_says_it() {
    let c = db();
    lifts(&c, &[("Gambe", 10, json!([1]))]);
    let id = run(&c, "plans.save", json!({ "area": "cardio", "name": "Nuovo", "sessions": [{ "name": "Ripetute", "sport": "run", "intent": "hard", "weekdays": [2] }] }))["id"].clone();
    let show = run(&c, "plans.activate", json!({ "id": id, "preview": true, "date": TODAY }));
    let r = run(&c, "plans.activate", json!({ "id": id, "date": TODAY }));
    assert_eq!(rules(&r), ["R3/conflict"]);
    assert_eq!(show["conflicts"], r["conflicts"]);
    run(&c, "plans.undo_activate", r["undo"].clone());
    assert!(rules(&week(&c)).is_empty());
}

/// Tutte le schede che il generatore può fare, con i loro giorni distribuiti nella settimana e un cardio messo dalla guida (facile,
/// intensa, lunga). Stampa che cosa segnala ogni soglia di serie: `cargo test heavy_threshold -- --nocapture`.
#[test]
fn heavy_threshold_on_every_generated_program() {
    let c = db();
    let marks = [4i64, 6, 8, 10, 12];
    // (soglia) → giorni «pesanti» a corpo intero, giorni di gambe, giorni senza gambe; settimane con un conflitto dopo la guida.
    let mut heavy: BTreeMap<i64, [usize; 3]> = marks.iter().map(|m| (*m, [0; 3])).collect();
    let (mut total, mut stuck, mut programs) = ([0usize; 3], BTreeMap::<i64, usize>::new(), 0usize);
    let mut low = Vec::new();
    for sessions in 1..=7i64 {
        let splits = run(&c, "training.programs.splits", json!({ "sessions": sessions }));
        for split in splits.as_array().unwrap() {
            for level in ["beginner", "intermediate", "advanced"] {
                for minutes in [30, 45, 60, 90, 120] {
                    for goal in ["Massa", "Forza", "Entrambi", "Salute"] {
                        let p = run(&c, "training.programs.generate", json!({ "sessions": sessions, "split": split["id"], "experience": level, "minutes": minutes, "goal": goal, "seed": 1, "only_gym": false }));
                        programs += 1;
                        let days: Vec<(i64, usize)> = p["days"].as_array().unwrap().iter().map(|d| {
                            let ex = d["exercises"].as_array().unwrap();
                            let legs = leg_sets(ex);
                            let all: i64 = ex.iter().filter(|e| e["muscle"] != "Polpacci" && e["muscle"] != "Addome").filter_map(|e| e["sets"].as_i64()).sum();
                            // Di gambe se almeno due terzi delle serie sono lì; a corpo intero se ce n'è almeno una.
                            (legs, if legs == 0 { 2 } else if legs * 3 >= all * 2 { 1 } else { 0 })
                        }).collect();
                        for (legs, kind) in &days {
                            total[*kind] += 1;
                            for m in marks {
                                heavy.get_mut(&m).unwrap()[*kind] += (*legs >= m) as usize;
                            }
                            if *kind == 1 && *legs < HEAVY_SETS {
                                low.push(format!("{} {sessions} {level} {minutes} {goal}: {legs}", split["id"]));
                            }
                        }
                        let at = spread(days.len());
                        for m in marks {
                            let mut w = Week { items: Vec::new(), fresh: false, priority: "even".into(), allowed: Vec::new(), after: false };
                            let item = |area: &'static str, index: usize, intent: Option<&str>, days: Vec<i64>, heavy: bool| Item { area, id: None, gid: None, index, name: "x".into(),
                                sport: intent.map(|_| "run".into()), intent: intent.map(String::from), target_m: None, target_s: None, days, heavy, long_hold: false };
                            for (k, (legs, _)) in days.iter().enumerate() {
                                w.items.push(item("strength", k, None, vec![at[k % at.len()]], *legs >= m));
                            }
                            for (k, intent) in ["hard", "easy", "long"].into_iter().enumerate() {
                                w.items.push(item("cardio", k, Some(intent), Vec::new(), false));
                            }
                            let mine: Vec<usize> = (days.len()..days.len() + 3).collect();
                            place(&mut w, &mine, &[]);
                            let bad = find(&c, &w, chrono::NaiveDate::from_ymd_opt(2026, 12, 28).unwrap()).unwrap().iter().any(|x| x["level"] == "conflict" && x["rule"] != "R12");
                            *stuck.entry(m).or_default() += bad as usize;
                        }
                    }
                }
            }
        }
    }
    println!("SOGLIA: {programs} schede; giorni a corpo intero {}, di gambe {}, senza gambe {}", total[0], total[1], total[2]);
    for m in marks {
        let h = heavy[&m];
        println!("SOGLIA {m:>2}: pesanti {}/{} a corpo intero, {}/{} di gambe; settimane che la guida non riesce a sistemare {}/{programs}", h[0], total[0], h[1], total[1], stuck.get(&m).unwrap_or(&0));
    }
    println!("SOGLIA: giorni di gambe sotto {HEAVY_SETS} serie: {} {:?}", low.len(), low.iter().take(20).collect::<Vec<_>>());
    // Fatti certi, qualunque soglia si scelga.
    assert!(programs > 500 && total[1] > 0, "prova a vuoto");
    assert!(heavy.values().all(|h| h[2] == 0), "un giorno senza gambe non è mai pesante");
    for w in marks.windows(2) {
        assert!(heavy[&w[0]][0] >= heavy[&w[1]][0] && heavy[&w[0]][1] >= heavy[&w[1]][1]);
    }
}
