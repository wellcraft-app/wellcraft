//! Valori propri per settimana e per serie (`weeks`, `set_list`) e nota di un esercizio. Dati inventati.

use super::*;
use crate::{dispatch, store};

type Range = (i64, i64);

pub(crate) fn db() -> Connection {
    store::open(":memory:").unwrap()
}

pub(crate) fn run(c: &Connection, cmd: &str, a: Value) -> Value {
    dispatch(c, cmd, &a).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message))
}

/// I primi `n` esercizi del catalogo, per nome.
pub(crate) fn names(c: &Connection, n: usize) -> Vec<String> {
    run(c, "training.exercises.list", json!({})).as_array().unwrap().iter().take(n).map(|e| e["name"].as_str().unwrap().to_string()).collect()
}

/// (range di ogni settimana, RIR di ogni serie): sette settimane, numeri inventati.
const PLAN: [([Range; 7], &[i64]); 4] = [
    ([(6, 8), (6, 8), (5, 6), (4, 5), (4, 5), (3, 4), (3, 4)], &[3, 1]),
    ([(10, 12), (10, 12), (9, 10), (8, 9), (6, 8), (5, 6), (5, 6)], &[2, 0]),
    ([(13, 15), (13, 15), (11, 14), (10, 11), (8, 10), (7, 8), (7, 8)], &[0, 0]),
    ([(18, 22), (18, 22), (15, 18), (13, 16), (11, 14), (8, 11), (8, 11)], &[2, 0, 0]),
];

fn sets(r: Range, rir: &[i64]) -> Value {
    json!(rir.iter().map(|x| json!({ "reps_min": r.0, "reps_max": r.1, "rir": x, "set_type": "working", "note": null })).collect::<Vec<_>>())
}

/// Un programma di sette settimane con lo scarico all'ultima, come lo scriverebbe un'IA.
fn doc(c: &Connection) -> Value {
    let ex: Vec<Value> = PLAN.iter().zip(names(c, 4)).map(|((w, rir), name)| json!({
        "name": name, "set_list": sets(w[0], rir), "note": format!("Presa neutra, {} serie", rir.len()),
        "weeks": (1..=7).map(|k| json!({ "week": k, "reps_min": w[k - 1].0, "reps_max": w[k - 1].1, "deload": "override" })).collect::<Vec<_>>(),
    })).collect();
    json!({ "format": "wellcraft-program", "version": 2, "name": "Sette settimane", "cycles": 7, "deload": true, "deload_at": "last", "days": [{ "name": "Uno", "exercises": ex }] })
}

fn apply_ok(c: &Connection, doc: &Value) -> Value {
    let r = run(c, "training.programs.apply", json!({ "program": doc, "dry_run": false, "activate": true }));
    assert_eq!(r["ok"], true, "{r}");
    r
}

/// Le settimane di ogni esercizio del programma, come le vede la seduta.
fn tables(c: &Connection, id: i64) -> Vec<Value> {
    let p = run(c, "training.programs.get", json!({ "id": id }));
    let plan = plan_of(c, id).unwrap();
    p["days"].as_array().unwrap().iter().flat_map(|d| d["exercises"].as_array().unwrap()).map(|e| week_table(&plan, e)).collect()
}

fn id_of(r: &Value) -> i64 {
    r["id"].as_i64().or_else(|| r["program_id"].as_i64()).unwrap_or_else(|| panic!("{r}"))
}

fn assert_plan(list: &[Value]) {
    assert_eq!(list.len(), 4);
    for (t, (w, rir)) in list.iter().zip(PLAN) {
        for k in 0..7 {
            assert_eq!(t[k]["list"], sets(w[k], rir), "settimana {}", k + 1);
            assert_eq!(t[k]["sets"], rir.len());
        }
    }
}

#[test]
fn weeks_and_sets_survive_apply_export_and_reimport() {
    let c = db();
    let dry = run(&c, "training.programs.apply", json!({ "program": doc(&c) }));
    assert_eq!(dry["ok"], true, "{dry}");
    let preview: Vec<Value> = dry["preview"]["days"][0]["exercises"].as_array().unwrap().iter().map(|e| e["by_week"].clone()).collect();
    assert_plan(&preview);
    let id = id_of(&apply_ok(&c, &doc(&c)));
    assert_plan(&tables(&c, id));

    // JSON: riapplicato altrove, e riesportato, è lo stesso testo.
    let out = run(&c, "training.export.program", json!({ "id": id, "format": "json" }));
    let other = db();
    let id2 = id_of(&apply_ok(&other, &serde_json::from_str(out["text"].as_str().unwrap()).unwrap()));
    assert_plan(&tables(&other, id2));
    assert_eq!(run(&other, "training.export.program", json!({ "id": id2, "format": "json" }))["text"], out["text"]);

    // CSV e JSON dall'importazione dei file: stessi valori, stesse note, stesso andamento.
    for format in ["csv", "json"] {
        let f = run(&c, "training.export.program", json!({ "id": id, "format": format }));
        let mut p = run(&other, "training.import.parse", json!({ "format": format, "text": f["text"] }));
        assert_eq!(p["rows_error"], 0, "{p}");
        p["name"] = json!(format!("Da {format}"));
        let id3 = id_of(&run(&other, "training.import.commit", p));
        assert_plan(&tables(&other, id3));
        let again = run(&other, "training.export.program", json!({ "id": id3, "format": "csv" }));
        assert_eq!(again["text"], run(&c, "training.export.program", json!({ "id": id, "format": "csv" }))["text"]);
    }

    // Nessuna modifica: riapplicare lo stesso documento non segnala cambiamenti.
    let mut same: Value = serde_json::from_str(out["text"].as_str().unwrap()).unwrap();
    same["id"] = json!(id);
    assert_eq!(run(&c, "training.programs.apply", json!({ "program": same }))["changes"], json!([]));
    same["days"][0]["exercises"][1]["weeks"][2]["reps_max"] = json!(11);
    assert_ne!(run(&c, "training.programs.apply", json!({ "program": same }))["changes"], json!([]));
}

#[test]
fn deload_stays_automatic_unless_the_week_overrides_it() {
    let c = db();
    let w = |weeks: Value| run(&c, "training.programs.weeks", json!({ "sets": 4, "reps_min": 8, "reps_max": 10, "rir": 1, "cycles": 4, "deload": true, "weeks": weeks }));
    let auto = w(json!([{ "week": 2, "reps_min": 5, "reps_max": 6 }, { "week": 4, "reps_min": 3, "reps_max": 4, "rir": 0 }]));
    // Settimane senza valori propri: come senza `weeks`.
    let plain = w(Value::Null);
    assert_eq!((&auto[0], &auto[2]), (&plain[0], &plain[2]));
    assert_eq!((&auto[1]["reps_min"], &auto[1]["rir"], &auto[1]["sets"]), (&json!(5), &json!(1), &json!(4)));
    // Lo scarico si applica sopra: metà serie, RIR +2.
    assert_eq!((&auto[3]["sets"], &auto[3]["reps_min"], &auto[3]["rir"], &auto[3]["deload"]), (&json!(2), &json!(3), &json!(2), &json!(true)));
    let forced = w(json!([{ "week": 4, "reps_min": 3, "reps_max": 4, "rir": 0, "deload": "override" }]));
    assert_eq!((&forced[3]["sets"], &forced[3]["rir"], &forced[3]["deload"]), (&json!(4), &json!(0), &json!(true)));
    // Serie base una per una, senza `weeks`: lo scarico automatico vale anche per loro.
    let r = run(&c, "training.programs.weeks", json!({ "cycles": 4, "deload": true, "rir_sets": "falling", "set_list": [{ "reps_min": 6, "reps_max": 8, "rir": 1 }, { "reps_min": 6, "reps_max": 8, "rir": 0 }, { "reps_min": 10, "reps_max": 12, "rir": 0 }] }));
    assert_eq!(r[0]["list"].as_array().unwrap().iter().map(|s| s["rir"].as_i64().unwrap()).collect::<Vec<_>>(), [1, 0, 0]);
    assert_eq!(r[3]["list"], json!([{ "reps_min": 6, "reps_max": 8, "rir": 3, "set_type": "working", "note": null }, { "reps_min": 6, "reps_max": 8, "rir": 2, "set_type": "working", "note": null }]));
}

#[test]
fn inherited_week_values_come_from_the_scheme() {
    let c = db();
    let a = json!({ "sets": 3, "reps_min": 8, "reps_max": 10, "rir": 2, "cycles": 4, "rep_scheme": "linear", "rir_sets": "falling" });
    let plain = run(&c, "training.programs.weeks", a.clone());
    let mut b = a.clone();
    // Una voce senza valori lascia ogni settimana com'è, con qualunque schema e scarico.
    for scheme in ["fixed", "linear", "reverse", "undulating"] {
        for (deload, at) in [(false, "last"), (true, "last"), (true, "first")] {
            for rw in ["fixed", "variable"] {
                for rs in ["fixed", "rising", "falling"] {
                    let x = json!({ "sets": 3, "reps_min": 8, "reps_max": 10, "rir": 1, "cycles": 6, "rep_scheme": scheme, "deload": deload, "deload_at": at, "rir_weeks": rw, "rir_sets": rs });
                    let mut y = x.clone();
                    y["weeks"] = json!((1..=6).map(|w| json!({ "week": w })).collect::<Vec<_>>());
                    let (p, q) = (run(&c, "training.programs.weeks", x.clone()), run(&c, "training.programs.weeks", y));
                    for w in 0..6 { assert_eq!(p[w], q[w], "{x}"); }
                }
            }
        }
    }
    b["weeks"] = json!([{ "week": 3, "rir": 0 }]);
    let r = run(&c, "training.programs.weeks", b);
    assert_eq!((&r[2]["reps_min"], &r[2]["reps_max"]), (&plain[2]["reps_min"], &plain[2]["reps_max"]));
    assert!(r[2]["list"].as_array().unwrap().iter().all(|s| s["rir"] == 0));
}

#[test]
fn errors_say_where_and_what() {
    let c = db();
    let n = names(&c, 1)[0].clone();
    let path = |extra: Value| -> String {
        let mut e = json!({ "name": n, "sets": 2, "reps_min": 8, "reps_max": 10 });
        for (k, v) in extra.as_object().unwrap() { e[k] = v.clone(); }
        let r = run(&c, "training.programs.apply", json!({ "program": { "name": "X", "cycles": 5, "days": [{ "name": "Uno", "exercises": [e] }] } }));
        assert_eq!(r["ok"], false, "{extra}");
        assert!(r["errors"][0]["message"].as_str().is_some_and(|m| !m.is_empty()));
        r["errors"][0]["path"].as_str().unwrap().replace("days[0].exercises[0].", "")
    };
    assert_eq!(path(json!({ "weeks": [{ "week": 6 }] })), "weeks[0].week");
    assert_eq!(path(json!({ "weeks": [{ "week": 1 }, { "week": 0 }] })), "weeks[1].week");
    assert_eq!(path(json!({ "weeks": [{ "week": 2 }, { "week": 2 }] })), "weeks[1].week");
    assert_eq!(path(json!({ "weeks": [{ "week": 2, "reps_min": 9, "reps_max": 7 }] })), "weeks[0].reps_max");
    assert_eq!(path(json!({ "weeks": [{ "week": 2, "rir": -1 }] })), "weeks[0].rir");
    assert_eq!(path(json!({ "weeks": [{ "week": 2, "set_list": [] }] })), "weeks[0].set_list");
    assert_eq!(path(json!({ "weeks": [{ "week": 2, "deload": "sì" }] })), "weeks[0].deload");
    assert_eq!(path(json!({ "weeks": [{ "week": 2, "serie": 3 }] })), "weeks[0].serie");
    assert_eq!(path(json!({ "weeks": 3 })), "weeks");
    assert_eq!(path(json!({ "set_list": [] })), "set_list");
    assert_eq!(path(json!({ "set_list": [{ "reps_min": 8, "reps_max": 10, "rir": 1 }, { "reps_min": 10, "reps_max": 8, "rir": 1 }] })), "set_list[1].reps_max");
    assert_eq!(path(json!({ "set_list": [{ "reps_min": 8, "rir": -2 }] })), "set_list[0].rir");
    assert_eq!(path(json!({ "note": "x".repeat(201) })), "note");
    assert!(dispatch(&c, "training.programs.weeks", &json!({ "cycles": 4, "weeks": [{ "week": 13 }] })).is_err());
    assert_eq!(run(&c, "training.programs.weeks", json!({ "cycles": 4, "weeks": [{ "week": 6, "rir": 0 }] })).as_array().unwrap().len(), 4);
}

/// Un programma senza i campi nuovi non scrive niente di nuovo, da nessuna parte.
#[test]
fn programs_without_the_new_fields_are_untouched() {
    let c = db();
    let n = names(&c, 2);
    let d = json!({ "name": "Semplice", "days": [{ "name": "Uno", "exercises": [{ "name": n[0], "sets": 3, "reps_min": 8, "reps_max": 10, "rir": 2 }, { "name": n[1], "sets": 2, "reps_min": 12, "reps_max": 12, "rir": 1 }] }] });
    let id = id_of(&apply_ok(&c, &d));
    assert_eq!(c.query_row("SELECT COUNT(*) FROM program_targets", [], |r| r.get::<_, i64>(0)).unwrap(), 0);
    let csv = run(&c, "training.export.program", json!({ "id": id, "format": "csv" }));
    assert!(csv["text"].as_str().unwrap().starts_with("Giorno;Esercizio;Serie;Ripetizioni;RIR;Carico;Recupero\n"));
    let js = run(&c, "training.export.program", json!({ "id": id, "format": "json" }));
    for k in ["\"weeks\"", "\"set_list\"", "\"note\""] { assert!(!js["text"].as_str().unwrap().contains(k)); }
    run(&c, "training.workout.start", json!({ "program_day_id": run(&c, "training.next", json!({}))["day"]["id"] }));
    let w = run(&c, "training.workout.active", json!({}));
    assert_eq!(w["exercises"][0]["goal"]["reps_min"], 8);
    assert!(w["exercises"][0]["goal"].get("list").is_none());
}

#[test]
fn saving_duplicating_and_editing_keep_the_values() {
    let c = db();
    let id = id_of(&apply_ok(&c, &doc(&c)));
    let want = tables(&c, id);

    // L'editor rimanda il programma com'è.
    let p = run(&c, "training.programs.get", json!({ "id": id }));
    run(&c, "training.programs.save", p.clone());
    assert_eq!(tables(&c, id), want);
    // Anche chi non conosce i campi (schermata vecchia, IA): se non li nomina, restano.
    let mut q = p.clone();
    for e in q["days"][0]["exercises"].as_array_mut().unwrap() { for k in EXTRAS { e.as_object_mut().unwrap().remove(k); } }
    run(&c, "training.programs.save", q.clone());
    assert_eq!(tables(&c, id), want);
    // Cambiare le serie di base toglie le serie una per una, che nasconderebbero la modifica; le altre restano.
    q["days"][0]["exercises"][0]["sets"] = json!(4);
    run(&c, "training.programs.save", q.clone());
    let after = run(&c, "training.programs.get", json!({ "id": id }));
    assert!(after["days"][0]["exercises"][0].get("set_list").is_none());
    assert!(after["days"][0]["exercises"][1]["set_list"].is_array());
    run(&c, "training.programs.save", p.clone());
    assert_eq!(tables(&c, id), want);
    // Con null si tolgono.
    let mut z = p.clone();
    z["days"][0]["exercises"][0]["note"] = Value::Null;
    z["days"][0]["exercises"][0]["weeks"] = Value::Null;
    run(&c, "training.programs.save", z);
    let e = run(&c, "training.programs.get", json!({ "id": id }))["days"][0]["exercises"][0].clone();
    assert!(e["note"].is_null() && e["weeks"].is_null() && e["set_list"].is_array());
    run(&c, "training.programs.save", p);

    let copy = id_of(&run(&c, "training.programs.duplicate", json!({ "id": id })));
    assert_eq!(tables(&c, copy), want);
    let note = run(&c, "training.programs.get", json!({ "id": copy }))["days"][0]["exercises"][0]["note"].clone();
    assert_eq!(note, "Presa neutra, 2 serie");
    // Cancellato il programma, spariscono.
    run(&c, "training.programs.delete", json!({ "id": copy }));
    run(&c, "training.programs.delete", json!({ "id": id }));
    assert_eq!(c.query_row("SELECT COUNT(*) FROM program_targets", [], |r| r.get::<_, i64>(0)).unwrap(), 0);
}

#[test]
fn the_session_uses_this_weeks_values_and_shows_the_note() {
    let c = db();
    let id = id_of(&apply_ok(&c, &doc(&c)));
    for week in 1..=3 {
        let next = run(&c, "training.next", json!({}));
        assert_eq!(next["week"], week);
        assert_eq!(next["day"]["exercises"][3]["list"], sets(PLAN[3].0[week as usize - 1], PLAN[3].1));
        let pre = run(&c, "training.workout.preview", json!({}));
        assert_eq!(pre["exercises"][3]["list"], next["day"]["exercises"][3]["list"], "{pre}");
        run(&c, "training.workout.start", json!({ "program_day_id": next["day"]["id"], "started_at": format!("2026-12-0{week}T10:00:00") }));
        let w = run(&c, "training.workout.active", json!({}));
        let e = &w["exercises"][3];
        assert_eq!(e["program_note"], "Presa neutra, 3 serie");
        let r = PLAN[3].0[week as usize - 1];
        assert_eq!((&e["goal"]["reps_min"], &e["goal"]["reps_max"]), (&json!(r.0), &json!(r.1)));
        let s = e["sets"].as_array().unwrap();
        assert_eq!(s.iter().map(|x| x["target_rir"].as_i64().unwrap()).collect::<Vec<_>>(), PLAN[3].1);
        for x in w["exercises"].as_array().unwrap().iter().flat_map(|e| e["sets"].as_array().unwrap()) {
            run(&c, "training.set.update", json!({ "id": x["id"], "load_kg": 30, "reps": x["target_reps"], "rir": x["target_rir"], "done": true }));
        }
        run(&c, "training.workout.finish", json!({ "id": w["id"] }));
    }
    assert!(id > 0);
}

/// Un file come quello descritto nella specifica: serve il primo ciclo come base e gli altri come settimane.
fn macrofactor_file(n: &[String], weeks: usize) -> String {
    let mut t = format!("Program,Prova inventata\nCycles,{weeks}\nDeload,Last Cycle\n");
    for k in 0..weeks {
        t.push_str(&format!("\nCycle {}\nWorkout A @ Palestra\nExercise,Set 1 Rep Range,Set 1 RIR,Set 2 Rep Range,Set 2 RIR,Set 3 Rep Range,Set 3 RIR\n", k + 1));
        for (i, (w, rir)) in PLAN.iter().enumerate() {
            let cells: Vec<String> = rir.iter().map(|x| format!("{}-{},{x}", w[k].0, w[k].1)).collect();
            t.push_str(&format!("\"{}\",{}\n", n[i], cells.join(",")));
            if i == 1 { t.push_str("Rest\nWorkout B @ Palestra\nExercise,Set 1 Rep Range,Set 1 RIR,Set 2 Rep Range,Set 2 RIR,Set 3 Rep Range,Set 3 RIR\n"); }
        }
    }
    t
}

#[test]
fn macrofactor_csv_becomes_weeks_and_sets() {
    let c = db();
    let n = names(&c, 4);
    let p = run(&c, "training.import.parse", json!({ "format": "csv", "text": macrofactor_file(&n, 7) }));
    assert_eq!((&p["name"], &p["cycles"], &p["deload"], &p["deload_at"], &p["rows_error"]), (&json!("Prova inventata"), &json!(7), &json!(true), &json!("last"), &json!(0)), "{p}");
    assert_eq!(p["days"].as_array().unwrap().iter().map(|d| d["name"].as_str().unwrap()).collect::<Vec<_>>(), ["Workout A", "Riposo", "Workout B"]);
    let id = id_of(&run(&c, "training.import.commit", p));
    assert_plan(&tables(&c, id));
    // Andata e ritorno con l'esportazione di WellCraft.
    let f = run(&c, "training.export.program", json!({ "id": id, "format": "json" }));
    let id2 = id_of(&apply_ok(&c, &serde_json::from_str(f["text"].as_str().unwrap()).unwrap()));
    assert_plan(&tables(&c, id2));
    // Un ciclo che manca, o un range illeggibile, è una riga da correggere e non un valore inventato.
    let broken = macrofactor_file(&n, 7).replacen("5-6,3", "boh,3", 1);
    let p = run(&c, "training.import.parse", json!({ "format": "csv", "text": broken }));
    assert_eq!(p["rows_error"], 1, "{p}");
    assert_eq!(dispatch(&c, "training.import.commit", &p).unwrap_err().code, "unresolved");
    assert!(dispatch(&c, "training.import.parse", &json!({ "format": "csv", "text": macrofactor_file(&n, 7).replace("Cycles,7", "Cycles,3") })).is_err());
}

#[test]
fn set_types_and_notes_survive_program_and_start_the_workout() {
    let c = db();
    let name = names(&c, 1).remove(0);
    let doc = json!({ "format": "wellcraft-program", "version": 2, "name": "Tipologie inventate", "days": [{ "name": "Uno", "exercises": [{
        "name": name, "note": "Nota esercizio inventata",
        "set_list": [
            { "reps_min": 8, "reps_max": 10, "rir": 2, "set_type": "working", "note": "controllo" },
            { "reps_min": 12, "reps_max": 15, "rir": 0, "set_type": "myo", "note": "mini-serie" },
            { "reps_min": 15, "reps_max": 20, "rir": 0, "set_type": "partials" }
        ] }] }] });
    let id = id_of(&apply_ok(&c, &doc));
    let p = run(&c, "training.programs.get", json!({ "id": id }));
    let list = &p["days"][0]["exercises"][0]["set_list"];
    assert_eq!(
        (
            list[0]["set_type"].as_str(),
            list[1]["set_type"].as_str(),
            list[2]["set_type"].as_str()
        ),
        (Some("working"), Some("myo_reps"), Some("partials"))
    );
    let day = p["days"][0]["id"].as_i64().unwrap();
    let w = run(
        &c,
        "training.workout.start",
        json!({ "program_day_id": day }),
    );
    let sets = &w["exercises"][0]["sets"];
    assert_eq!(
        (
            sets[0]["set_type"].as_str(),
            sets[1]["set_type"].as_str(),
            sets[1]["note"].as_str(),
            sets[2]["set_type"].as_str()
        ),
        (
            Some("working"),
            Some("myo_reps"),
            Some("mini-serie"),
            Some("partials")
        )
    );
    // Tipologia sconosciuta: rifiutata in anteprima, non salvata come testo libero.
    let mut bad = doc.clone();
    bad["days"][0]["exercises"][0]["set_list"][0]["set_type"] = json!("esplosiva");
    let r = run(&c, "training.programs.apply", json!({ "program": bad }));
    assert_eq!(r["ok"], false, "{r}");
}

#[test]
fn replacing_a_program_exercise_keeps_prescription_and_notes() {
    let c = db();
    let ns = names(&c, 3);
    let doc = json!({ "format": "wellcraft-program", "version": 2, "name": "Sostituzione inventata", "days": [{ "name": "Uno", "exercises": [
        { "name": ns[0], "sets": 2, "reps_min": 6, "reps_max": 8, "rir": 1, "load_kg": 50, "rest_s": 90, "superset": "A", "note": "Nota da conservare",
          "set_list": [{ "reps_min": 6, "reps_max": 8, "rir": 1, "set_type": "working" }, { "reps_min": 10, "reps_max": 12, "rir": 0, "set_type": "drop_set", "note": "subito dopo" }] },
        { "name": ns[1], "sets": 2, "reps_min": 10, "reps_max": 12, "rir": 2, "superset": "A" }
    ] }] });
    let id = id_of(&apply_ok(&c, &doc));
    let p = run(&c, "training.programs.get", json!({ "id": id }));
    let day = p["days"][0]["id"].as_i64().unwrap();
    let from = p["days"][0]["exercises"][0]["exercise_id"]
        .as_i64()
        .unwrap();
    let to = run(&c, "training.exercises.list", json!({ "q": ns[2] }))
        .as_array()
        .unwrap()
        .iter()
        .find(|e| e["name"] == ns[2])
        .unwrap()["id"]
        .as_i64()
        .unwrap();
    let preview = run(
        &c,
        "training.programs.replace_exercise",
        json!({ "program_day_id": day, "from_exercise_id": from, "to_exercise_id": to, "preview": true }),
    );
    assert_eq!(preview["preview"], true);
    assert_eq!(
        run(&c, "training.programs.get", json!({ "id": id }))["days"][0]["exercises"][0]
            ["exercise_id"],
        from
    );
    let done = run(
        &c,
        "training.programs.replace_exercise",
        json!({ "program_day_id": day, "from_exercise_id": from, "to_exercise_id": to }),
    );
    assert_eq!(done["kept"]["note"], "Nota da conservare");
    assert_eq!(done["kept"]["set_list"][1]["set_type"], "drop_set");
    assert!(
        done["load_kg"].is_null(),
        "il carico era dell'esercizio precedente: {done}"
    );
    let p = run(&c, "training.programs.get", json!({ "id": id }));
    let e = &p["days"][0]["exercises"][0];
    assert_eq!(
        (
            e["exercise_id"].as_i64(),
            e["sets"].as_i64(),
            e["rest_s"].as_i64(),
            e["superset"].as_str(),
            e["note"].as_str()
        ),
        (
            Some(to),
            Some(2),
            Some(90),
            Some("A"),
            Some("Nota da conservare")
        )
    );
}

/// Sostituire la prima di due occorrenze dello stesso esercizio non deve far perdere
/// la nota della seconda. Gli slot di `program_targets` sono «n-esima occorrenza nel giorno»: dopo la
/// sostituzione la seconda occorrenza diventa la prima. Caso inventato.
#[test]
fn replacing_the_first_of_two_duplicates_keeps_the_note_of_the_second() {
    let c = db();
    let ns = names(&c, 3);
    let doc = json!({ "format": "wellcraft-program", "version": 2, "name": "Duplicati inventati", "days": [{ "name": "Uno", "exercises": [
        { "name": ns[0], "sets": 2, "reps_min": 6, "reps_max": 8, "rir": 1, "note": "nota prima" },
        { "name": ns[1], "sets": 2, "reps_min": 10, "reps_max": 12, "rir": 2 },
        { "name": ns[0], "sets": 2, "reps_min": 6, "reps_max": 8, "rir": 1, "note": "nota seconda" }
    ] }] });
    let id = id_of(&apply_ok(&c, &doc));
    let p = run(&c, "training.programs.get", json!({ "id": id }));
    let day = p["days"][0]["id"].as_i64().unwrap();
    let ex = p["days"][0]["exercises"].as_array().unwrap();
    let from = ex[0]["exercise_id"].as_i64().unwrap();
    let first_pos = ex[0]["position"].as_i64().unwrap();
    assert_eq!(ex[2]["note"], "nota seconda", "premessa: {ex:?}");
    let to = run(&c, "training.exercises.list", json!({ "q": ns[2] })).as_array().unwrap().iter()
        .find(|e| e["name"] == ns[2]).unwrap()["id"].as_i64().unwrap();
    run(&c, "training.programs.replace_exercise",
        json!({ "program_day_id": day, "from_exercise_id": from, "to_exercise_id": to, "position": first_pos }));
    let p = run(&c, "training.programs.get", json!({ "id": id }));
    let notes: Vec<_> = p["days"][0]["exercises"].as_array().unwrap().iter()
        .map(|e| (e["exercise_id"].as_i64().unwrap(), e["note"].as_str().map(str::to_string))).collect();
    assert_eq!(notes[0], (to, Some("nota prima".to_string())), "{notes:?}");
    assert_eq!(notes[2], (from, Some("nota seconda".to_string())), "la nota della seconda occorrenza è andata persa: {notes:?}");
}


// ---------- La scheda dopo la seduta. Dati inventati. ----------

/// Una scheda di quattro esercizi (A: 3 serie più un riscaldamento; B e C in superserie; D: 2 serie), la seduta aperta e gli id: i quattro
/// della scheda e altri due del catalogo.
fn session(c: &Connection) -> (i64, i64, Vec<i64>) {
    let ns = names(c, 6);
    let doc = json!({ "format": "wellcraft-program", "version": 2, "name": "Dopo la seduta", "days": [{ "name": "Uno", "exercises": [
        { "name": ns[0], "sets": 4, "reps_min": 6, "reps_max": 8, "rir": 2, "load_kg": 60, "note": "nota di A",
          "set_list": [{ "reps_min": 8, "reps_max": 8, "set_type": "warmup" }, { "reps_min": 6, "reps_max": 8 }, { "reps_min": 6, "reps_max": 8 }, { "reps_min": 6, "reps_max": 8 }] },
        { "name": ns[1], "sets": 3, "reps_min": 8, "reps_max": 10, "rir": 2, "load_kg": 30, "superset": "A" },
        { "name": ns[2], "sets": 3, "reps_min": 8, "reps_max": 10, "rir": 2, "load_kg": 20, "superset": "A" },
        { "name": ns[3], "sets": 2, "reps_min": 10, "reps_max": 12, "rir": 1, "load_kg": 10 }
    ] }] });
    let id = id_of(&apply_ok(c, &doc));
    let day = run(c, "training.programs.get", json!({ "id": id }))["days"][0]["id"].as_i64().unwrap();
    let w = run(c, "training.workout.start", json!({ "program_day_id": day }))["id"].as_i64().unwrap();
    let all = run(c, "training.exercises.list", json!({}));
    let ids = ns.iter().map(|n| all.as_array().unwrap().iter().find(|e| e["name"] == n.as_str()).unwrap()["id"].as_i64().unwrap()).collect();
    (day, w, ids)
}

/// (esercizio, serie, superserie, carico) di un giorno.
fn day_rows(c: &Connection, day: i64) -> Vec<(i64, i64, Option<String>, Option<f64>)> {
    day_exercises(c, day).unwrap().iter().map(|e| (e["exercise_id"].as_i64().unwrap(), e["sets"].as_i64().unwrap(), e["superset"].as_str().map(String::from), e["load_kg"].as_f64())).collect()
}

fn diff(c: &Connection, w: i64) -> Value { run(c, "training.workout.plan_changes", json!({ "workout_id": w })) }
fn kinds(d: &Value) -> Vec<String> { d["changes"].as_array().unwrap().iter().map(|x| x["kind"].as_str().unwrap().to_string()).collect() }
fn sets_of(c: &Connection, w: i64, e: i64) -> Vec<Value> {
    run(c, "training.workout.get", json!({ "id": w }))["exercises"].as_array().unwrap().iter().filter(|x| x["exercise_id"].as_i64() == Some(e)).flat_map(|x| x["sets"].as_array().unwrap().clone()).collect()
}
fn working(c: &Connection, w: i64, e: i64) -> Vec<Value> { sets_of(c, w, e).into_iter().filter(|s| s["set_type"] != "warmup").collect() }

/// Applica, controlla che «Annulla» rimetta tutto com'era e riapplica: → le righe del giorno dopo.
fn apply_and_undo(c: &Connection, day: i64, w: i64, d: &Value) -> Vec<(i64, i64, Option<String>, Option<f64>)> {
    let before = day_exercises(c, day).unwrap();
    let r = run(c, "training.workout.plan_apply", json!({ "workout_id": w, "plan": d["plan"] }));
    let after = day_rows(c, day);
    // L'orologio va avanti anche annullando: è così che gli altri dispositivi ricevono l'annullamento.
    let plain = |l: &[Value]| l.iter().map(|e| { let mut e = e.clone(); let o = e.as_object_mut().unwrap(); o.remove("id"); o.remove("hlc"); e }).collect::<Vec<_>>();
    run(c, "trash.flip", json!({ "items": r["items"], "to": "before" }));
    assert_eq!(plain(&day_exercises(c, day).unwrap()), plain(&before), "«Annulla» non ha rimesso la scheda com'era");
    run(c, "trash.flip", json!({ "items": r["items"], "to": "after" }));
    assert_eq!(day_rows(c, day), after);
    after
}

#[test]
fn an_unchanged_session_asks_nothing() {
    let c = db();
    let (day, w, ids) = session(&c);
    assert!(kinds(&diff(&c, w)).is_empty());
    // Carichi, ripetizioni e riscaldamento non contano; nemmeno le serie non fatte.
    let s = working(&c, w, ids[0]);
    run(&c, "training.set.update", json!({ "id": s[0]["id"], "load_kg": 65, "reps": 5, "done": true }));
    run(&c, "training.set.add", json!({ "workout_id": w, "exercise_id": ids[0], "set_type": "warmup" }));
    let warm = sets_of(&c, w, ids[0]).into_iter().filter(|s| s["set_type"] == "warmup").count();
    assert_eq!(warm, 2, "premessa");
    assert!(kinds(&diff(&c, w)).is_empty());
    // Solo la superserie sciolta, senza spostare niente: non si chiede.
    run(&c, "training.workout.superset", json!({ "workout_id": w, "exercise_ids": [ids[1]] }));
    let d = diff(&c, w);
    assert!(kinds(&d).is_empty() && d["plan"].is_null(), "{d}");
    assert_eq!(day_rows(&c, day).len(), 4);
}

#[test]
fn added_removed_and_more_sets_reach_the_plan() {
    let c = db();
    let (day, w, ids) = session(&c);
    run(&c, "training.workout.add_exercises", json!({ "workout_id": w, "exercise_ids": [ids[4]], "sets": 4 }));
    run(&c, "training.workout.remove_exercise", json!({ "workout_id": w, "exercise_id": ids[0] }));
    run(&c, "training.set.add", json!({ "workout_id": w, "exercise_id": ids[3] }));
    let d = diff(&c, w);
    assert_eq!(kinds(&d), ["sets", "added", "removed"], "{d}");
    assert_eq!((d["changes"][0]["from"].as_i64(), d["changes"][0]["to"].as_i64()), (Some(2), Some(3)));
    let rows = apply_and_undo(&c, day, w, &d);
    assert_eq!(rows.iter().map(|r| (r.0, r.1)).collect::<Vec<_>>(), [(ids[1], 3), (ids[2], 3), (ids[3], 3), (ids[4], 4)]);
    assert!(rows[0].2.is_some() && rows[0].2 == rows[1].2, "la superserie resta");
    assert_eq!((rows[2].3, rows[3].3), (Some(10.0), None), "il carico resta; quello nuovo non ne ha");
    assert!(kinds(&diff(&c, w)).is_empty(), "applicata, non c'è più differenza");
}

#[test]
fn fewer_sets_shorten_the_list_and_keep_the_warmup() {
    let c = db();
    let (day, w, ids) = session(&c);
    let s = working(&c, w, ids[0]);
    run(&c, "training.set.delete", json!({ "id": s[2]["id"] }));
    let d = diff(&c, w);
    assert_eq!(kinds(&d), ["sets"]);
    assert_eq!((d["changes"][0]["from"].as_i64(), d["changes"][0]["to"].as_i64()), (Some(3), Some(2)));
    apply_and_undo(&c, day, w, &d);
    let e = &day_exercises(&c, day).unwrap()[0];
    assert_eq!((e["sets"].as_i64(), e["set_list"].as_array().unwrap().len(), e["set_list"][0]["set_type"].as_str(), e["note"].as_str()), (Some(3), 3, Some("warmup"), Some("nota di A")));
}

#[test]
fn replaced_even_halfway_is_one_replacement() {
    let c = db();
    let (day, w, ids) = session(&c);
    run(&c, "training.workout.replace_exercise", json!({ "workout_id": w, "from_exercise_id": ids[3], "to_exercise_id": ids[4] }));
    // A metà: una serie fatta resta a A, le altre due passano al nuovo.
    let s = working(&c, w, ids[0]);
    run(&c, "training.set.update", json!({ "id": s[0]["id"], "done": true }));
    run(&c, "training.workout.replace_exercise", json!({ "workout_id": w, "from_exercise_id": ids[0], "to_exercise_id": ids[5] }));
    let d = diff(&c, w);
    assert_eq!(kinds(&d), ["replaced", "replaced"], "{d}");
    let rows = apply_and_undo(&c, day, w, &d);
    assert_eq!(rows.iter().map(|r| (r.0, r.1)).collect::<Vec<_>>(), [(ids[5], 4), (ids[1], 3), (ids[2], 3), (ids[4], 2)]);
    assert_eq!((rows[0].3, rows[3].3), (None, None), "il carico era dell'altro esercizio");
    assert_eq!(day_exercises(&c, day).unwrap()[0]["note"], "nota di A");
}

/// Sostituito e poi spostato: resta una sostituzione, non un esercizio tolto più uno aggiunto.
#[test]
fn replaced_and_then_moved_is_still_a_replacement() {
    let c = db();
    let (day, w, ids) = session(&c);
    run(&c, "training.workout.replace_exercise", json!({ "workout_id": w, "from_exercise_id": ids[3], "to_exercise_id": ids[4] }));
    run(&c, "training.workout.reorder_exercises", json!({ "workout_id": w, "exercise_ids": [ids[4], ids[0], ids[1], ids[2]] }));
    let d = diff(&c, w);
    assert_eq!(kinds(&d), ["replaced", "order"], "{d}");
    let old = &day_exercises(&c, day).unwrap()[3]["name"];
    assert_eq!(&d["changes"][0]["from"], old);
    let rows = apply_and_undo(&c, day, w, &d);
    assert_eq!(rows.iter().map(|r| (r.0, r.1)).collect::<Vec<_>>(), [(ids[4], 2), (ids[0], 4), (ids[1], 3), (ids[2], 3)]);
    assert_eq!((rows[0].3, rows[1].3), (None, Some(60.0)), "il carico era dell'altro esercizio");
    let e = &day_exercises(&c, day).unwrap()[0];
    assert_eq!((e["reps_min"].as_i64(), e["reps_max"].as_i64()), (Some(10), Some(12)), "ripetizioni della riga di prima");
    assert!(kinds(&diff(&c, w)).is_empty(), "applicata, non c'è più differenza");
}

/// Lo stesso se una serie era già fatta, e se gli esercizi sostituiti e scambiati di posto sono due.
#[test]
fn halfway_or_twice_replaced_and_moved() {
    let c = db();
    let (day, w, ids) = session(&c);
    let s = working(&c, w, ids[0]);
    run(&c, "training.set.update", json!({ "id": s[0]["id"], "done": true }));
    run(&c, "training.workout.replace_exercise", json!({ "workout_id": w, "from_exercise_id": ids[0], "to_exercise_id": ids[5] }));
    run(&c, "training.workout.reorder_exercises", json!({ "workout_id": w, "exercise_ids": [ids[0], ids[1], ids[2], ids[3], ids[5]] }));
    let d = diff(&c, w);
    assert_eq!(kinds(&d), ["replaced", "order"], "{d}");
    let rows = apply_and_undo(&c, day, w, &d);
    assert_eq!(rows.iter().map(|r| (r.0, r.1)).collect::<Vec<_>>(), [(ids[1], 3), (ids[2], 3), (ids[3], 2), (ids[5], 4)]);

    let c = db();
    let (day, w, ids) = session(&c);
    let name = |i: usize| day_exercises(&c, day).unwrap()[i]["name"].clone();
    let (a, d4) = (name(0), name(3));
    run(&c, "training.workout.replace_exercise", json!({ "workout_id": w, "from_exercise_id": ids[0], "to_exercise_id": ids[4] }));
    run(&c, "training.workout.replace_exercise", json!({ "workout_id": w, "from_exercise_id": ids[3], "to_exercise_id": ids[5] }));
    run(&c, "training.workout.reorder_exercises", json!({ "workout_id": w, "exercise_ids": [ids[5], ids[1], ids[2], ids[4]] }));
    let d = diff(&c, w);
    assert_eq!(kinds(&d), ["replaced", "replaced", "order"], "{d}");
    assert_eq!((&d["changes"][0]["from"], &d["changes"][1]["from"]), (&d4, &a), "ognuno viene dal suo, non da chi stava lì");
}

/// Aggiunto uno e tolto un altro restano due cose diverse, anche se poi si cambia l'ordine.
#[test]
fn added_and_removed_then_moved_is_not_a_replacement() {
    let c = db();
    let (_, w, ids) = session(&c);
    run(&c, "training.workout.add_exercises", json!({ "workout_id": w, "exercise_ids": [ids[4]], "sets": 3 }));
    run(&c, "training.workout.remove_exercise", json!({ "workout_id": w, "exercise_id": ids[0] }));
    run(&c, "training.workout.reorder_exercises", json!({ "workout_id": w, "exercise_ids": [ids[1], ids[2], ids[4], ids[3]] }));
    let d = diff(&c, w);
    assert_eq!(kinds(&d), ["added", "removed"], "{d}");
}

#[test]
fn a_new_order_and_its_supersets_follow_the_session() {
    let c = db();
    let (day, w, ids) = session(&c);
    run(&c, "training.workout.reorder_exercises", json!({ "workout_id": w, "exercise_ids": [ids[3], ids[0], ids[1], ids[2]] }));
    let d = diff(&c, w);
    assert_eq!(kinds(&d), ["order"], "{d}");
    // D in superserie con A, non più B con C.
    run(&c, "training.workout.superset", json!({ "workout_id": w, "exercise_ids": [ids[1]] }));
    run(&c, "training.workout.superset", json!({ "workout_id": w, "exercise_ids": [ids[3], ids[0]] }));
    let d = diff(&c, w);
    assert_eq!(kinds(&d), ["order", "superset"], "{d}");
    let rows = apply_and_undo(&c, day, w, &d);
    assert_eq!(rows.iter().map(|r| r.0).collect::<Vec<_>>(), [ids[3], ids[0], ids[1], ids[2]]);
    assert_eq!(rows.iter().map(|r| r.2.is_some()).collect::<Vec<_>>(), [true, true, false, false]);
    assert_eq!(day_exercises(&c, day).unwrap()[1]["note"], "nota di A", "la nota segue il suo esercizio");
}

#[test]
fn the_plan_is_applied_after_finishing_and_undone() {
    let c = db();
    let (day, w, ids) = session(&c);
    run(&c, "training.workout.add_exercises", json!({ "workout_id": w, "exercise_ids": [ids[4]] }));
    let s = working(&c, w, ids[1]);
    run(&c, "training.set.update", json!({ "id": s[0]["id"], "load_kg": 30, "reps": 12, "rir": 5, "done": true }));
    let d = diff(&c, w);
    // «Termina» toglie le serie non fatte e può cambiare i carichi: il confronto resta quello mostrato.
    run(&c, "training.workout.finish", json!({ "id": w }));
    assert_eq!(dispatch(&c, "training.workout.plan_changes", &json!({ "workout_id": w })).unwrap_err().code, "not_active");
    let rows = apply_and_undo(&c, day, w, &d);
    assert_eq!(rows.iter().map(|r| (r.0, r.1)).collect::<Vec<_>>(), [(ids[0], 4), (ids[1], 3), (ids[2], 3), (ids[3], 2), (ids[4], 3)]);
}

#[test]
fn a_plan_changed_meanwhile_is_left_alone() {
    let c = db();
    let (day, w, ids) = session(&c);
    run(&c, "training.workout.add_exercises", json!({ "workout_id": w, "exercise_ids": [ids[4]] }));
    let d = diff(&c, w);
    let ex = day_exercises(&c, day).unwrap();
    let want: Vec<Value> = [3, 0, 1, 2].iter().map(|k: &usize| ex[*k]["id"].clone()).collect();
    run(&c, "training.programs.reorder_exercises", json!({ "program_day_id": day, "program_exercise_ids": want }));
    let before = day_rows(&c, day);
    let e = dispatch(&c, "training.workout.plan_apply", &json!({ "workout_id": w, "plan": d["plan"] })).unwrap_err();
    assert_eq!((e.code.as_str(), day_rows(&c, day)), ("stale", before));
    // Un'altra seduta non può portare le differenze di questa.
    assert!(dispatch(&c, "training.workout.plan_apply", &json!({ "workout_id": w + 100, "plan": d["plan"] })).is_err());
}

#[test]
fn a_free_session_or_a_deleted_plan_asks_nothing() {
    let c = db();
    let (_, w, ids) = session(&c);
    let program = run(&c, "training.programs.list", json!({})).as_array().unwrap()[0]["id"].clone();
    run(&c, "training.workout.add_exercises", json!({ "workout_id": w, "exercise_ids": [ids[4]] }));
    run(&c, "training.programs.delete", json!({ "id": program }));
    assert!(kinds(&diff(&c, w)).is_empty(), "scheda eliminata");
    run(&c, "training.workout.discard", json!({ "id": w }));
    let free = run(&c, "training.workout.start", json!({ "name": "Libera" }))["id"].as_i64().unwrap();
    run(&c, "training.workout.add_exercises", json!({ "workout_id": free, "exercise_ids": [ids[4]] }));
    assert!(kinds(&diff(&c, free)).is_empty(), "seduta senza scheda");
}

/// L'editor salva la scheda intera: con `expected` non copre ciò che intanto ha scritto un altro.
#[test]
fn an_open_editor_does_not_cover_a_program_changed_meanwhile() {
    let c = db();
    let ex = |sets: i64| json!({ "name": names(&c, 1)[0], "sets": sets, "reps_min": 8, "reps_max": 10, "load_kg": 40 });
    let id = run(&c, "training.programs.save", json!({ "name": "Scheda inventata", "days": [{ "name": "Uno", "exercises": [ex(3)] }] }))["id"].clone();
    let get = || run(&c, "training.programs.get", json!({ "id": id }));
    let with = |p: &Value, name: &str| { let mut a = p.clone(); a["name"] = json!(name); a["expected"] = p["revision"].clone(); a };
    let opened = get();
    assert!(opened["revision"].is_string());
    // L'IA rilegge, cambia e applica: la revisione che ha letto non è un campo sconosciuto.
    let mut ai = opened.clone();
    ai["days"][0]["exercises"][0]["sets"] = json!(5);
    let keep = ["id", "name", "revision"].map(|k| (k.to_string(), ai[k].clone()));
    let mut doc = Value::Object(keep.into_iter().collect());
    doc["days"] = json!([{ "id": ai["days"][0]["id"], "name": "Uno", "exercises": [ex(5)] }]);
    assert_eq!(run(&c, "training.programs.apply", json!({ "program": doc, "dry_run": false }))["applied"], true);
    let now = get();
    assert_ne!(now["revision"], opened["revision"]);
    assert_eq!(dispatch(&c, "training.programs.save", &with(&opened, "Mia")).unwrap_err().code, "changed");
    assert_eq!(get(), now, "non ha scritto niente");
    let saved = run(&c, "training.programs.save", with(&now, "Mia"));
    assert_eq!(saved["revision"], get()["revision"]);
    // Spostare un giorno nella settimana o attivarla non è una modifica della scheda.
    run(&c, "training.programs.activate", json!({ "id": id }));
    let mut days = get();
    days["days"][0]["weekdays"] = json!([2]);
    run(&c, "training.programs.save", days);
    assert_eq!(saved["revision"], get()["revision"]);
    // Senza `expected`, come le app già uscite.
    run(&c, "training.programs.save", opened.clone());
    assert_eq!(get()["name"], "Scheda inventata");
}
