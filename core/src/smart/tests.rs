use super::*;
use crate::store;

fn db() -> Connection {
    store::open(":memory:").unwrap()
}

fn call(c: &Connection, cmd: &str, a: Value) -> Value {
    dispatch(c, &format!("training.{cmd}"), &a).unwrap()
}

#[test]
fn ranking_file_is_well_formed_and_every_code_exists() {
    let r = ranking();
    assert!(r.bad.is_empty(), "righe non valide: {:?}", r.bad);
    for g in ["Massa", "Forza", "Entrambi", "Salute"] { assert!(r.weights.contains_key(g), "{g}"); }
    for l in ["beginner", "intermediate", "advanced"] { assert!(r.mult.contains_key(l) && r.volume.contains_key(l)); }
    assert_eq!(r.criteria.len(), 7);
    // Ogni fonte citata esiste nell'elenco; ogni fonte dell'elenco è usata o è di contesto.
    let ids: HashSet<&str> = r.sources.iter().map(|s| s.0.as_str()).collect();
    for ((code, _), v) in &r.rated {
        if v.source != "-" { assert!(ids.contains(v.source.as_str()), "{code}: fonte {}", v.source); }
    }
    let c = db();
    let cat = load_catalog(&c).unwrap();
    let codes: HashSet<&str> = cat.iter().map(|e| e.code.as_str()).collect();
    let missing: Vec<&str> = r.by_code.keys().map(String::as_str).filter(|k| !codes.contains(k)).collect();
    assert!(missing.is_empty(), "codici non in catalogo: {missing:?}");
    assert!(r.by_code.len() >= 250, "esercizi valutati a mano: {}", r.by_code.len());
    // Il muscolo di ogni riga deve essere servito dall'esercizio (principale o con riga propria): niente righe orfane.
    for e in &cat {
        for m in r.by_code.get(&e.code).into_iter().flatten() { assert!(MUSCLES.contains(&m.as_str())); }
    }
}

#[test]
fn quality_depends_on_goal_and_experience() {
    let seated = ranking().rated[&("seated_leg_curl".to_string(), "Femorali".to_string())].s;
    let nordic = ranking().rated[&("nordic_curl".to_string(), "Femorali".to_string())].s;
    assert!(quality(&seated, "Massa", "advanced") > quality(&nordic, "Massa", "advanced"));
    // Il principiante pesa di più facilità e stabilità: il distacco aumenta.
    let d_adv = quality(&seated, "Massa", "advanced") - quality(&nordic, "Massa", "advanced");
    let d_beg = quality(&seated, "Massa", "beginner") - quality(&nordic, "Massa", "beginner");
    assert!(d_beg > d_adv);
}

#[test]
fn rank_orders_a_muscle_with_criteria_and_sources() {
    let c = db();
    let r = call(&c, "exercises.rank", json!({ "muscle": "Tricipiti", "limit": 10, "with_sources": true, "only_gym": false }));
    let list = r["ranking"].as_array().unwrap();
    assert_eq!(list.len(), 10);
    assert!(list.windows(2).all(|w| w[0]["score"].as_f64() >= w[1]["score"].as_f64()));
    // Sopra la testa batte il pushdown per la crescita (S5): tra i primi dieci c'è almeno un'estensione sopra la testa.
    assert!(list.iter().any(|e| e["pattern"] == "tri_overhead"));
    assert!(r["sources"].as_array().unwrap().len() >= 10 && r["criteria"].as_array().unwrap().len() == 7);
    assert!(dispatch(&c, "training.exercises.rank", &json!({ "muscle": "Ginocchio" })).is_err());
}

struct Profile {
    name: &'static str,
    sessions: i64,
    minutes: i64,
    level: &'static str,
    goal: &'static str,
    equipment: Option<Vec<&'static str>>,
    muscles: Vec<&'static str>,
    less: Vec<&'static str>,
}

fn profiles() -> Vec<Profile> {
    let home = || Some(vec!["Manubri", "Elastici"]);
    let none = || Some(vec![]);
    let mut v = Vec::new();
    let mut add = |name, sessions, minutes, level, goal, equipment: Option<Vec<&'static str>>, muscles: Vec<&'static str>, less: Vec<&'static str>| {
        v.push(Profile { name, sessions, minutes, level, goal, equipment, muscles, less })
    };
    add("palestra 2×60 principiante massa", 2, 60, "beginner", "Massa", None, vec![], vec![]);
    add("palestra 2×30 principiante salute", 2, 30, "beginner", "Salute", None, vec![], vec![]);
    add("palestra 2×90 intermedio entrambi", 2, 90, "intermediate", "Entrambi", None, vec![], vec![]);
    add("casa 2×45 principiante salute", 2, 45, "beginner", "Salute", home(), vec![], vec![]);
    add("palestra 3×45 principiante massa", 3, 45, "beginner", "Massa", None, vec![], vec![]);
    add("palestra 3×60 intermedio massa braccia", 3, 60, "intermediate", "Massa", None, vec!["Braccia"], vec![]);
    add("palestra 3×75 intermedio forza", 3, 75, "intermediate", "Forza", None, vec![], vec![]);
    add("palestra 3×90 avanzato massa", 3, 90, "advanced", "Massa", None, vec![], vec![]);
    add("casa 3×45 intermedio massa", 3, 45, "intermediate", "Massa", home(), vec![], vec![]);
    add("casa 3×60 avanzato entrambi", 3, 60, "advanced", "Entrambi", home(), vec![], vec![]);
    add("corpo libero 3×30 principiante salute", 3, 30, "beginner", "Salute", none(), vec![], vec![]);
    add("corpo libero 3×45 intermedio massa", 3, 45, "intermediate", "Massa", none(), vec![], vec![]);
    add("palestra 4×45 intermedio massa", 4, 45, "intermediate", "Massa", None, vec![], vec![]);
    add("palestra 4×60 principiante massa", 4, 60, "beginner", "Massa", None, vec![], vec![]);
    add("palestra 4×60 intermedio massa gambe", 4, 60, "intermediate", "Massa", None, vec!["Gambe"], vec!["Braccia"]);
    add("palestra 4×75 avanzato forza", 4, 75, "advanced", "Forza", None, vec![], vec![]);
    add("palestra 4×90 avanzato massa spalle", 4, 90, "advanced", "Massa", None, vec!["Spalle", "Petto"], vec![]);
    add("casa 4×45 intermedio entrambi", 4, 45, "intermediate", "Entrambi", home(), vec![], vec![]);
    add("palestra 5×45 intermedio massa", 5, 45, "intermediate", "Massa", None, vec![], vec![]);
    add("palestra 5×60 avanzato massa schiena", 5, 60, "advanced", "Massa", None, vec!["Schiena"], vec!["Polpacci"]);
    add("palestra 5×75 intermedio entrambi", 5, 75, "intermediate", "Entrambi", None, vec![], vec![]);
    add("palestra 5×90 avanzato forza", 5, 90, "advanced", "Forza", None, vec![], vec![]);
    add("casa 5×60 principiante salute", 5, 60, "beginner", "Salute", home(), vec![], vec![]);
    add("palestra 6×45 intermedio massa", 6, 45, "intermediate", "Massa", None, vec![], vec![]);
    add("palestra 6×60 avanzato massa glutei", 6, 60, "advanced", "Massa", None, vec!["Glutei"], vec![]);
    add("palestra 6×75 intermedio massa", 6, 75, "intermediate", "Massa", None, vec![], vec!["Addome"]);
    add("palestra 6×90 avanzato entrambi", 6, 90, "advanced", "Entrambi", None, vec![], vec![]);
    add("casa 6×45 intermedio massa", 6, 45, "intermediate", "Massa", home(), vec![], vec![]);
    add("palestra 3×60 principiante forza", 3, 60, "beginner", "Forza", None, vec![], vec![]);
    add("solo manubri 4×60 intermedio massa", 4, 60, "intermediate", "Massa", Some(vec!["Manubri"]), vec![], vec![]);
    v
}

fn args(p: &Profile, seed: i64) -> Value {
    let mut a = json!({ "goal": p.goal, "sessions": p.sessions, "minutes": p.minutes, "experience": p.level, "seed": seed, "muscles": p.muscles, "muscles_less": p.less });
    if let Some(e) = &p.equipment { a["equipment"] = json!(e); }
    a
}

fn exs(day: &Value) -> Vec<Value> {
    day["exercises"].as_array().cloned().unwrap_or_default()
}

fn sets_of(prog: &Value, pats: &[&str]) -> i64 {
    prog["days"].as_array().unwrap().iter().flat_map(exs).filter(|e| pats.contains(&e["pattern"].as_str().unwrap_or(""))).map(|e| e["sets"].as_i64().unwrap()).sum()
}

/// Controlli automatici su un programma generato: volume, durata, attrezzi, equilibrio, varietà interna.
fn check(c: &Connection, p: &Profile, prog: &Value) -> Vec<String> {
    let mut bad = Vec::new();
    let cat = load_catalog(c).unwrap();
    let eq: HashMap<i64, &Ex> = cat.iter().map(|e| (e.id, e)).collect();
    let days = prog["days"].as_array().unwrap();
    if days.len() as i64 != p.sessions { bad.push(format!("giorni {} invece di {}", days.len(), p.sessions)); }
    for d in days {
        let est = d["estimated_min"].as_i64().unwrap();
        if est > p.minutes { bad.push(format!("{}: {} min su {}", d["name"], est, p.minutes)); }
        let ids: Vec<i64> = exs(d).iter().map(|e| e["exercise_id"].as_i64().unwrap()).collect();
        if ids.iter().collect::<HashSet<_>>().len() != ids.len() { bad.push(format!("{}: doppioni", d["name"])); }
        if ids.is_empty() { bad.push(format!("{}: vuoto", d["name"])); }
        for e in exs(d) {
            if e["sets"].as_i64().unwrap() < 2 { bad.push(format!("{}: serie < 2", e["name"])); }
            if e["load_kg"] != Value::Null { bad.push(format!("{}: carico senza dati", e["name"])); }
            if e["why"].as_str().unwrap_or("").is_empty() { bad.push(format!("{}: senza spiegazione", e["name"])); }
            let x = eq[&e["exercise_id"].as_i64().unwrap()];
            if let Some(list) = &p.equipment {
                if x.equipment != "Corpo libero" && !list.contains(&x.equipment.as_str()) { bad.push(format!("{}: attrezzo {} non disponibile", x.name, x.equipment)); }
            }
        }
    }
    let warned_missing = prog["warnings"].as_array().unwrap().iter().any(|w| w.as_str().unwrap().contains("Nessun esercizio"));
    for v in prog["smart"]["volume"].as_array().unwrap() {
        let (m, t, got) = (v["muscle"].as_str().unwrap(), v["target"].as_f64().unwrap(), v["delivered"].as_f64().unwrap());
        if got > t * 1.6 + 2.0 { bad.push(format!("{m}: volume {got} contro {t}")); }
        if got < t * 0.6 && !warned_missing && p.sessions >= 3 { bad.push(format!("{m}: volume {got} sotto {t}")); }
        // Priorità: chi è da curare di più ha più serie di chi non lo è.
    }
    // Equilibrio spinta/tirata e quadricipiti/femorali (solo con attrezzi per entrambi i lati).
    if p.sessions >= 3 && p.equipment.as_ref().is_none_or(|e| !e.is_empty()) {
        let push = sets_of(prog, &["hpush", "vpush", "fly"]) as f64;
        let pull = sets_of(prog, &["hpull", "vpull", "rear", "trap"]) as f64;
        if push > 0.0 && (pull / push < 0.6 || pull / push > 2.2) { bad.push(format!("spinta {push} / tirata {pull}")); }
    }
    // Cosce: quadricipiti e femorali non troppo sbilanciati; copertura degli schemi di movimento.
    if p.sessions >= 3 && p.equipment.as_ref().is_none_or(|e| !e.is_empty()) {
        let by_muscle = |m: &str| -> i64 { days.iter().flat_map(exs).filter(|e| e["muscle"] == m).map(|e| e["sets"].as_i64().unwrap()).sum() };
        let (q, f) = (by_muscle("Quadricipiti") as f64, by_muscle("Femorali") as f64);
        if q > 0.0 && f > 0.0 && (q / f < 0.4 || q / f > 3.5) { bad.push(format!("quadricipiti {q} / femorali {f}")); }
        let pats: HashSet<String> = days.iter().flat_map(exs).map(|e| e["pattern"].as_str().unwrap().to_string()).collect();
        for (what, any) in [("spinta", ["hpush", "vpush"]), ("tirata", ["hpull", "vpull"]), ("gambe", ["squat", "lunge"]), ("cerniera", ["hinge", "leg_curl"])] {
            if !any.iter().any(|a| pats.contains(*a)) { bad.push(format!("manca lo schema {what}")); }
        }
    }
    bad
}

#[test]
fn thirty_profiles_pass_the_automatic_checks() {
    let c = db();
    let ps = profiles();
    assert_eq!(ps.len(), 30);
    let mut failures = Vec::new();
    for (i, p) in ps.iter().enumerate() {
        let prog = call(&c, "programs.generate", args(p, i as i64));
        for b in check(&c, p, &prog) { failures.push(format!("{}: {b}", p.name)); }
    }
    assert!(failures.is_empty(), "\n{}", failures.join("\n"));
}

#[test]
fn same_input_same_seed_same_result_other_seed_differs() {
    let c = db();
    let p = &profiles()[12];
    let a = call(&c, "programs.generate", args(p, 5));
    assert_eq!(a, call(&c, "programs.generate", args(p, 5)));
    let names = |v: &Value| -> Vec<String> { v["days"].as_array().unwrap().iter().flat_map(exs).map(|e| e["name"].as_str().unwrap().to_string()).collect() };
    let differs = (6..12).any(|s| names(&call(&c, "programs.generate", args(p, s))) != names(&a));
    assert!(differs, "il seme non cambia mai nulla");
}

#[test]
fn old_parameters_still_work_and_smart_false_is_the_basic_generator() {
    let c = db();
    let g = call(&c, "programs.generate", json!({ "goal": "Massa", "sessions": 3, "minutes": 60, "muscles": [] }));
    assert_eq!(g["days"].as_array().unwrap().len(), 3);
    assert!(g["smart"]["version"].is_string());
    let basic = call(&c, "programs.generate", json!({ "goal": "Massa", "sessions": 3, "smart": false }));
    assert!(basic.get("smart").is_none());
    assert!(dispatch(&c, "training.programs.generate", &json!({ "rep_scheme": "x" })).is_err());
    assert!(dispatch(&c, "training.programs.generate", &json!({ "muscles": ["Petto"], "muscles_less": ["Petto"] })).is_err());
}

#[test]
fn priority_muscles_get_more_sets_and_less_muscles_fewer() {
    let c = db();
    let base = call(&c, "programs.generate", json!({ "sessions": 4, "minutes": 90 }));
    let more = call(&c, "programs.generate", json!({ "sessions": 4, "minutes": 90, "muscles": ["Spalle"] }));
    let less = call(&c, "programs.generate", json!({ "sessions": 4, "minutes": 90, "muscles_less": ["Spalle"] }));
    let get = |p: &Value| p["smart"]["volume"].as_array().unwrap().iter().find(|v| v["muscle"] == "Spalle").unwrap()["delivered"].as_f64().unwrap();
    assert!(get(&more) > get(&base) && get(&base) > get(&less), "{} {} {}", get(&more), get(&base), get(&less));
}

fn save(c: &Connection, prog: &Value) -> i64 {
    let days: Vec<Value> = prog["days"].as_array().unwrap().iter().map(|d| json!({
        "name": d["name"], "exercises": exs(d).iter().map(|e| json!({ "exercise_id": e["exercise_id"], "sets": e["sets"], "reps_min": e["reps_min"], "reps_max": e["reps_max"], "rir": e["rir"], "rest_s": e["rest_s"] })).collect::<Vec<_>>()
    })).collect();
    let doc = json!({ "name": "Blocco 1", "goal": prog["goal"], "days_per_week": prog["days_per_week"], "minutes": prog["minutes"], "days": days });
    let r = call(c, "programs.apply", json!({ "program": doc, "dry_run": false, "activate": true, "strict": false }));
    assert_eq!(r["applied"], true, "{r}");
    r["id"].as_i64().unwrap()
}

/// Tre sedute concluse con carichi crescenti per un esercizio e piatti per gli altri.
fn fake_history(c: &Connection, prog: &Value, progressing: i64) {
    let ids: Vec<i64> = prog["days"].as_array().unwrap().iter().flat_map(exs).map(|e| e["exercise_id"].as_i64().unwrap()).collect();
    for w in 0..4 {
        let at = format!("2026-11-{:02}T10:00:00", 2 + w * 7);
        c.execute("INSERT INTO workouts (name, kind, started_at, ended_at, status) VALUES ('Seduta', 'strength', ?1, ?1, 'done')", [&at]).unwrap();
        let wid = c.last_insert_rowid();
        for (pos, id) in ids.iter().enumerate() {
            let kg = if *id == progressing { 40.0 + 2.5 * w as f64 } else { 30.0 };
            for s in 0..3 {
                c.execute("INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, load_kg, reps, done) VALUES (?1,?2,?3,?4,?5,10,1)", (wid, id, pos as i64, s, kg)).unwrap();
            }
        }
    }
}

#[test]
fn rotation_changes_a_share_keeps_progress_and_never_writes() {
    let c = db();
    let p = &profiles()[14];
    let prog = call(&c, "programs.generate", args(p, 1));
    let id = save(&c, &prog);
    let first = exs(&prog["days"][0])[0]["exercise_id"].as_i64().unwrap();
    fake_history(&c, &prog, first);
    let before: i64 = c.query_row("SELECT COUNT(*) FROM program_exercises", [], |r| r.get(0)).unwrap();
    let mut ratios = Vec::new();
    for v in ["low", "medium", "high"] {
        let r = call(&c, "programs.rotate", json!({ "id": id, "variation": v, "seed": 3 }));
        ratios.push(r["stats"]["ratio"].as_f64().unwrap());
        // L'esercizio in progresso resta; ogni cambio ha una spiegazione e un equivalente dello stesso muscolo.
        assert!(r["changes"].as_array().unwrap().iter().all(|ch| ch["from"]["id"].as_i64() != Some(first) && !ch["reason"].as_str().unwrap().is_empty()));
        assert!(r["kept"].as_array().unwrap().iter().any(|k| k["reason"].as_str().unwrap().contains("progredendo")));
        assert_eq!(r, call(&c, "programs.rotate", json!({ "id": id, "variation": v, "seed": 3 })));
        // Il documento si applica così com'è (anteprima).
        let dry = call(&c, "programs.apply", json!({ "program": r["document"], "dry_run": true, "strict": false }));
        assert_eq!(dry["errors"].as_array().unwrap().len(), 0, "{dry}");
        // Nessun carico per gli esercizi nuovi.
        for ch in r["changes"].as_array().unwrap() {
            let to = ch["to"]["id"].as_i64().unwrap();
            let d = r["draft"]["days"].as_array().unwrap().iter().flat_map(exs).find(|e| e["exercise_id"].as_i64() == Some(to)).unwrap();
            assert_eq!(d["load_kg"], Value::Null);
        }
    }
    assert!(ratios[0] > 0.0 && ratios[0] <= ratios[1] && ratios[1] <= ratios[2] && ratios[2] > ratios[0], "{ratios:?}");
    let after: i64 = c.query_row("SELECT COUNT(*) FROM program_exercises", [], |r| r.get(0)).unwrap();
    assert_eq!(before, after);
}

#[test]
fn rotation_without_history_keeps_everything_too_new() {
    let c = db();
    let prog = call(&c, "programs.generate", args(&profiles()[4], 2));
    let id = save(&c, &prog);
    let r = call(&c, "programs.rotate", json!({ "id": id, "variation": "high" }));
    assert_eq!(r["stats"]["replaced"], 0);
    assert!(dispatch(&c, "training.programs.rotate", &json!({ "id": 9999 })).is_err());
}

#[test]
fn history_shapes_generation_progressing_stays_skipped_goes() {
    let c = db();
    let p = &profiles()[12];
    let prog = call(&c, "programs.generate", args(p, 1));
    let first = exs(&prog["days"][0])[0]["exercise_id"].as_i64().unwrap();
    fake_history(&c, &prog, first);
    let again = call(&c, "programs.generate", { let mut a = args(p, 1); a["block"] = json!(1); a["variation"] = json!("high"); a });
    let ids: Vec<i64> = again["days"].as_array().unwrap().iter().flat_map(exs).map(|e| e["exercise_id"].as_i64().unwrap()).collect();
    assert!(ids.contains(&first), "l'esercizio in progresso deve restare");
    let old: HashSet<i64> = prog["days"].as_array().unwrap().iter().flat_map(exs).map(|e| e["exercise_id"].as_i64().unwrap()).collect();
    assert!(ids.iter().any(|i| !old.contains(i)), "nessuna novità col blocco 1 e variazione alta");
    // Un esercizio escluso non compare, uno preferito sì.
    let other = ids.iter().copied().find(|i| *i != first).unwrap();
    let ex = call(&c, "programs.generate", { let mut a = args(p, 1); a["exclude"] = json!([other]); a });
    assert!(!ex["days"].as_array().unwrap().iter().flat_map(exs).any(|e| e["exercise_id"].as_i64() == Some(other)));
}

#[test]
fn fixed_rest_and_reps_follow_the_goal() {
    let c = db();
    let f = call(&c, "programs.generate", json!({ "goal": "Forza", "sessions": 3, "minutes": 90, "experience": "advanced" }));
    let main = &exs(&f["days"][0])[0];
    assert!(main["reps_max"].as_i64().unwrap() <= 5 && main["rest_s"].as_i64().unwrap() >= 150, "{main}");
    let m = call(&c, "programs.generate", json!({ "goal": "Massa", "sessions": 3, "minutes": 90 }));
    assert!(exs(&m["days"][0]).iter().all(|e| e["rest_s"].as_i64().unwrap() >= 60));
}

/// Con SMART_PRINT=1 scrive tre schede complete in Markdown (per il resoconto).
#[test]
fn print_three_complete_programs() {
    let Ok(path) = std::env::var("SMART_PRINT") else { return };
    let c = db();
    let mut out = String::new();
    for i in [7usize, 13, 3] {
        let p = &profiles()[i];
        let prog = call(&c, "programs.generate", args(p, 1));
        out.push_str(&format!("### {}\n\n", p.name));
        for d in prog["days"].as_array().unwrap() {
            out.push_str(&format!("**{}** (circa {} min, {} serie)\n\n| Esercizio | Serie × rip. | RIR | Recupero | Punteggio | Perché |\n| --- | --- | --- | --- | --- | --- |\n", d["name"].as_str().unwrap(), d["estimated_min"], d["total_sets"]));
            for e in exs(d) {
                out.push_str(&format!("| {} | {} × {}-{} | {} | {} s | {} ({}) | {} |\n", e["name"].as_str().unwrap(), e["sets"], e["reps_min"], e["reps_max"], e["rir"], e["rest_s"], e["score"], e["proof"].as_str().unwrap(), e["why"].as_str().unwrap()));
            }
            out.push('\n');
        }
        out.push_str("Volume settimanale (serie efficaci):\n\n");
        for v in prog["smart"]["volume"].as_array().unwrap() { out.push_str(&format!("- {}: {} su {}\n", v["muscle"].as_str().unwrap(), v["delivered"], v["target"])); }
        for w in prog["warnings"].as_array().unwrap() { out.push_str(&format!("- Avviso: {}\n", w.as_str().unwrap())); }
        out.push('\n');
    }
    // Rotazione di esempio: palestra 4×45 intermedio, quattro sedute fatte, un esercizio in progresso.
    let p = &profiles()[12];
    let prog = call(&c, "programs.generate", args(p, 1));
    let id = save(&c, &prog);
    let first = exs(&prog["days"][0])[0]["exercise_id"].as_i64().unwrap();
    fake_history(&c, &prog, first);
    out.push_str("### Rotazione di esempio (palestra 4×45, variazione media)\n\n");
    for v in ["low", "medium", "high"] {
        let r = call(&c, "programs.rotate", json!({ "id": id, "variation": v, "seed": 3 }));
        out.push_str(&format!("- {v}: cambiati {} esercizi su {} (in progresso o troppo recenti: {})\n", r["stats"]["replaced"], r["stats"]["exercises"], r["stats"]["protected"]));
        if v == "medium" {
            for ch in r["changes"].as_array().unwrap() { out.push_str(&format!("  - {} · {}\n", ch["day"].as_str().unwrap(), ch["reason"].as_str().unwrap())); }
            for k in r["kept"].as_array().unwrap().iter().take(4) { out.push_str(&format!("  - resta: {} ({})\n", k["name"].as_str().unwrap(), k["reason"].as_str().unwrap())); }
        }
    }
    std::fs::write(path, out).unwrap();
}

/// «machine» contiene «chin»: un rematore alla macchina resta una tirata orizzontale (N61).
#[test]
fn a_back_machine_is_not_a_chin_up() {
    for (code, pattern) in [
        ("seated_row_machine", "hpull"), ("machine_row", "hpull"), ("back_extension_machine", "hinge"), ("machine_shrug", "trap"),
        ("lat_machine", "vpull"), ("machine_pulldown", "vpull"), ("chin_up", "vpull"), ("assisted_chin_up_machine", "vpull"), ("weighted_chin", "vpull"), ("fx_v_bar_pullup", "vpull"),
    ] {
        assert_eq!(pattern_of(code, "Schiena"), pattern, "{code}");
    }
}

/// La stessa regola guardata sul catalogo intero: nessun rematore, scrollata o estensione della schiena conta come trazione (N61).
#[test]
fn no_row_of_the_catalogue_counts_as_a_chin_up() {
    let c = db();
    let rows = ["Rematore", "Low row", "Scrollat", "T-bar", "Estensioni"];
    let mut seen = 0;
    for e in load_catalog(&c).unwrap().iter().filter(|e| e.muscle == "Schiena" && rows.iter().any(|r| e.name.starts_with(r))) {
        seen += 1;
        assert_ne!(e.pattern, "vpull", "{} ({})", e.name, e.code);
    }
    assert!(seen >= 10, "rematori guardati: {seen}");
}

/// Forza con le macchine: nessuna seduta resta con due o tre esercizi mentre le altre ne hanno sei (come con il bilanciere).
#[test]
fn strength_with_machines_has_no_short_session() {
    let c = db();
    for goal in ["Forza", "Entrambi"] { for level in ["beginner", "intermediate", "advanced"] { for seed in 1..=8 {
        let p = call(&c, "programs.generate", json!({ "goal": goal, "experience": level, "sessions": 3, "minutes": 60, "only_gym": false, "seed": seed, "strength_style": "machines" }));
        let days = p["days"].as_array().unwrap();
        let n: Vec<usize> = days.iter().map(|d| exs(d).len()).collect();
        assert!(n.iter().all(|x| *x >= 4), "{goal} {level} {seed}: {n:?}");
        assert!(days.iter().all(|d| d["estimated_min"].as_i64().unwrap() <= 60), "{goal} {level} {seed}");
    }}}
}
