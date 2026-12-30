//! Sostituzione intelligente degli esercizi: alternative equivalenti, limitrofe e complementari.
//!
//! Deterministico e spiegato: il punteggio ordina, l'interfaccia mostra motivi e differenze in
//! parole (mai un voto). Usa solo metadati reali del catalogo (muscolo primario/secondari,
//! attrezzo, unilaterale, codice) e il pattern derivato da `smart` con regole trasparenti.
//! Nessun metadato clinico: dolore/limitazioni entrano solo come termini da evitare dichiarati
//! dalla persona (`avoid_terms`), senza diagnosi.

use crate::smart::{self, Ex};
use crate::store::{opt_i, opt_s, rows};
use crate::{CoreError, CoreResult};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};

fn str_list(a: &Value, k: &str) -> Vec<String> {
    a[k].as_array().map(|v| v.iter().filter_map(|x| x.as_str().map(String::from)).collect()).unwrap_or_default()
}
fn id_list(a: &Value, k: &str) -> HashSet<i64> {
    a[k].as_array().map(|v| v.iter().filter_map(Value::as_i64).collect()).unwrap_or_default()
}
fn norm(s: &str) -> String { crate::program::norm(s) }

/// Pattern vicini: stesso gesto o gesto che copre gran parte dell'obiettivo.
fn related(a: &str, b: &str) -> f64 {
    if a == b { return 35.0; }
    let pair = |x: &str, y: &str| (a == x && b == y) || (a == y && b == x);
    if pair("hinge", "bridge") { 22.0 }
    else if pair("squat", "lunge") { 18.0 }
    else if pair("vpull", "hpull") { 16.0 }
    else if pair("hpush", "fly") || pair("vpush", "lateral") { 12.0 }
    else if pair("squat", "leg_ext") || pair("hinge", "leg_curl") || pair("hinge", "glute_iso") { 10.0 }
    else if pair("tri_press", "tri_other") || pair("tri_press", "tri_overhead") || pair("tri_other", "tri_overhead") { 14.0 }
    else if pair("core_flex", "core_anti") { 12.0 }
    else { 0.0 }
}

fn level(from: &Ex, cand: &Ex, target: &str) -> &'static str {
    let same_pattern = from.pattern == cand.pattern;
    let stage = smart::stage_of(cand.pattern);
    if same_pattern && (cand.muscle == target || cand.muscle == from.muscle) && stage == smart::stage_of(from.pattern) {
        "equivalente"
    } else if stage == 2 && cand.muscle == target && !same_pattern {
        // Isola il muscolo chiave con un gesto diverso: leg curl per i femorali, leg extension
        // per i quadricipiti, croci per il petto. Utile, ma non è la stessa cosa.
        "complementare"
    } else {
        "limitrofo"
    }
}

fn differences(from: &Ex, cand: &Ex, target: &str) -> Vec<String> {
    let mut d = Vec::new();
    if cand.pattern != from.pattern {
        d.push(format!("schema diverso: {} invece di {}", smart::pattern_label(cand.pattern), smart::pattern_label(from.pattern)));
    }
    if cand.muscle != from.muscle {
        d.push(format!("muscolo principale {} invece di {}", cand.muscle.to_lowercase(), from.muscle.to_lowercase()));
    }
    // Secondari dell'originale che il candidato non copre: è qui che si dice cosa si perde.
    let covered: HashSet<&str> = std::iter::once(cand.muscle.as_str()).chain(cand.secondary.iter().map(String::as_str)).collect();
    let lost: Vec<&str> = from.secondary.iter().map(String::as_str).filter(|m| !covered.contains(m) && *m != target).collect();
    if !lost.is_empty() {
        d.push(format!("{} molto meno coinvolti", lost.join(", ").to_lowercase()));
    }
    if smart::stage_of(cand.pattern) == 2 && smart::stage_of(from.pattern) == 0 {
        d.push("più isolato e meno faticoso in generale, meno carico complessivo".into());
    }
    if cand.unilateral != from.unilateral {
        d.push(if cand.unilateral { "un lato alla volta: serie più lunghe".into() } else { "due lati insieme".into() });
    }
    if cand.equipment != from.equipment {
        d.push(format!("attrezzo: {}", cand.equipment.to_lowercase()));
    }
    d
}

/// Adattamento prudente di ripetizioni/recupero/carico per il livello scelto.
/// Un equivalente conserva l'obiettivo che la persona ha già (`goal`: minimo, massimo, recupero).
fn adaptation(from: &Ex, cand: &Ex, lvl: &str, last_load: Option<f64>, from_load: Option<f64>, goal: Option<(i64, i64, i64)>) -> Value {
    let (reps_min, reps_max, rest) = match lvl {
        "equivalente" if goal.is_some() => goal.unwrap(),
        "complementare" => (10, 15, 60),
        "limitrofo" => (8, 12, if smart::stage_of(cand.pattern) == 0 { 105 } else { 75 }),
        _ => (6, 10, if smart::stage_of(cand.pattern) == 0 { 120 } else { 90 }),
    };
    let load = match last_load {
        // Storico proprio: si riparte appena sotto, la prima seduta calibra.
        Some(kg) => Some((kg * 0.95 * 2.0).round() / 2.0),
        // Senza storico il carico non si inventa, salvo equivalente con stesso attrezzo.
        None if lvl == "equivalente" && cand.equipment == from.equipment => from_load.map(|kg| (kg * 0.9 * 2.0).round() / 2.0),
        None => None,
    };
    json!({ "reps_min": reps_min, "reps_max": reps_max, "rest_s": rest, "load_kg": load,
            "load_note": if load.is_some() { "carico prudente da storico o equivalente: calibra la prima serie" } else { "nessuno storico: scegli un carico che lascia il RIR obiettivo" } })
}

struct Context {
    in_session: HashSet<i64>,
    done_today: HashSet<i64>,
    from_load: Option<f64>,
    goal: Option<(i64, i64, i64)>,
    fingerprint: String,
}

fn context(conn: &Connection, a: &Value, from: i64) -> CoreResult<Context> {
    let mut ctx = Context { in_session: HashSet::new(), done_today: HashSet::new(), from_load: None, goal: None, fingerprint: String::new() };
    if let Some(w) = opt_i(a, "workout_id") {
        let sets = rows(conn, "SELECT id, exercise_id, done, load_kg, target_reps, set_type FROM workout_sets WHERE workout_id = ?1 ORDER BY position, set_index", [w])?;
        for s in &sets {
            let e = s["exercise_id"].as_i64().unwrap_or(0);
            ctx.in_session.insert(e);
            if s["done"].as_i64() == Some(1) { ctx.done_today.insert(e); }
            if e == from && s["done"].as_i64() != Some(1) && s["set_type"] != "warmup" && ctx.from_load.is_none() { ctx.from_load = s["load_kg"].as_f64(); }
        }
        // Obiettivo di adesso: il massimo è quello della seduta, l'ampiezza e il recupero vengono dalla scheda se c'è.
        let top = sets.iter().filter(|s| s["exercise_id"].as_i64() == Some(from) && s["done"].as_i64() != Some(1) && s["set_type"] != "warmup")
            .filter_map(|s| s["target_reps"].as_i64()).max();
        let plan = rows(conn, "SELECT pe.reps_min, pe.reps_max, pe.rest_s FROM program_exercises pe JOIN workouts x ON x.program_day_id = pe.day_id WHERE x.id = ?1 AND pe.exercise_id = ?2 LIMIT 1", (w, from))?;
        ctx.goal = top.map(|hi| {
            let p = plan.first();
            let width = p.map_or(2, |p| p["reps_max"].as_i64().unwrap_or(hi) - p["reps_min"].as_i64().unwrap_or(hi - 2)).max(0);
            ((hi - width).max(1), hi, p.and_then(|p| p["rest_s"].as_i64()).unwrap_or(90))
        });
        let undone: Vec<String> = sets.iter().filter(|s| s["exercise_id"].as_i64() == Some(from) && s["done"].as_i64() != Some(1))
            .map(|s| format!("{}:{}:{}:{}", s["id"], s["set_type"], s["target_reps"], s["load_kg"])).collect();
        // Anche l'obiettivo della scheda: da lì vengono ampiezza e recupero proposti.
        ctx.fingerprint = format!("w{w}:{from}:{}:{}", undone.join(","), plan.first().map(Value::to_string).unwrap_or_default());
    } else if let Some(day) = opt_i(a, "program_day_id") {
        let ex = rows(conn, "SELECT id, exercise_id, load_kg, reps_min, reps_max, rest_s FROM program_exercises WHERE day_id = ?1 ORDER BY position", [day])?;
        for e in &ex {
            ctx.in_session.insert(e["exercise_id"].as_i64().unwrap_or(0));
            if e["exercise_id"].as_i64() == Some(from) {
                ctx.from_load = e["load_kg"].as_f64();
                ctx.goal = e["reps_min"].as_i64().zip(e["reps_max"].as_i64()).map(|(a, b)| (a, b, e["rest_s"].as_i64().unwrap_or(90)));
            }
        }
        ctx.fingerprint = format!("d{day}:{from}:{}", ex.iter().map(|e| {
            let own = e["exercise_id"].as_i64() == Some(from);
            format!("{}:{}{}", e["id"], e["exercise_id"], if own { format!(":{}:{}:{}:{}", e["load_kg"], e["reps_min"], e["reps_max"], e["rest_s"]) } else { String::new() })
        }).collect::<Vec<_>>().join(","));
    }
    Ok(ctx)
}

/// `training.substitute.suggest {from_exercise_id, workout_id?|program_day_id?, target_muscle?,
/// equipment_allow?, equipment_exclude?, equipment_prefer?, avoid_terms?, exclude_ids?,
/// only_gym?, limit?}` → suggerimenti diversificati per livello, con motivi e differenze.
pub fn suggest(conn: &Connection, a: &Value) -> CoreResult<Value> { build(conn, a, None) }

/// Con `only` valuta quel solo esercizio: chi applica ritrova livello e adattamento di ciò che ha visto,
/// qualunque filtro avesse scelto e qualunque posto occupasse nell'elenco.
fn build(conn: &Connection, a: &Value, only: Option<i64>) -> CoreResult<Value> {
    let limit = opt_i(a, "limit").unwrap_or(9).clamp(1, 24) as usize;
    let (from, target, fingerprint, scored) = scored(conn, a, only)?;
    // Diversità: i migliori in assoluto, poi il migliore rimasto di ogni livello, poi a punteggio.
    let mut picked: Vec<Value> = Vec::new();
    let mut used: HashSet<i64> = HashSet::new();
    let take = |picked: &mut Vec<Value>, used: &mut HashSet<i64>, item: &Value| {
        let id = item["exercise_id"].as_i64().unwrap_or(0);
        if used.insert(id) { picked.push(item.clone()); }
    };
    for (_, item) in scored.iter().take(3) { take(&mut picked, &mut used, item); }
    for lvl in ["equivalente", "limitrofo", "complementare"] {
        if let Some((_, item)) = scored.iter().find(|(_, i)| i["level"] == lvl && !used.contains(&i["exercise_id"].as_i64().unwrap_or(0))) {
            take(&mut picked, &mut used, item);
        }
    }
    for (_, item) in &scored {
        if picked.len() >= limit { break; }
        take(&mut picked, &mut used, item);
    }
    picked.truncate(limit);
    Ok(json!({ "from": { "exercise_id": from.id, "name": from.name, "muscle": from.muscle, "secondary": from.secondary, "pattern": from.pattern,
                         "pattern_label": smart::pattern_label(from.pattern), "equipment": from.equipment },
               "target_muscle": target, "fingerprint": fingerprint, "suggestions": picked }))
}

/// Tutti gli esercizi che possono prendere il posto di `from`, dal più simile: per la ricerca libera, che non si ferma a pochi.
pub(crate) fn ranked(conn: &Connection, from: i64) -> CoreResult<Vec<i64>> {
    let (_, _, _, list) = scored(conn, &json!({ "from_exercise_id": from }), None)?;
    Ok(list.iter().filter_map(|(_, x)| x["exercise_id"].as_i64()).collect())
}

/// I candidati in ordine di punteggio, con l'esercizio di partenza, il muscolo cercato e l'impronta della seduta.
fn scored(conn: &Connection, a: &Value, only: Option<i64>) -> CoreResult<(Ex, String, String, Vec<(f64, Value)>)> {
    let from_id = opt_i(a, "from_exercise_id").ok_or_else(|| CoreError::arg("from_exercise_id"))?;
    let catalog = smart::load_catalog(conn)?;
    let from = catalog.iter().find(|e| e.id == from_id).ok_or_else(|| CoreError::not_found("esercizio"))?.clone();
    let target = opt_s(a, "target_muscle").filter(|t| !t.is_empty()).unwrap_or_else(|| from.muscle.clone());
    let allow = str_list(a, "equipment_allow");
    let exclude_gear = str_list(a, "equipment_exclude");
    let prefer_gear = str_list(a, "equipment_prefer");
    let avoid: Vec<String> = str_list(a, "avoid_terms").iter().map(|t| norm(t)).filter(|t| !t.is_empty()).collect();
    let exclude_ids = id_list(a, "exclude_ids");
    let ctx = context(conn, a, from_id)?;
    let history = smart::load_history(conn)?;
    let gym: HashSet<String> = if a["only_gym"].as_bool().unwrap_or(false) {
        rows(conn, "SELECT name FROM gym_equipment WHERE available = 1", [])?.iter().filter_map(|r| r["name"].as_str().map(String::from)).collect()
    } else { HashSet::new() };
    // Feedback locale: accettati/rifiutati in passato spostano il ranking, senza ML opaca.
    let mut feedback: HashMap<i64, f64> = HashMap::new();
    if let Ok(fb) = rows(conn, "SELECT to_exercise_id, accepted, COUNT(*) AS n FROM substitute_feedback WHERE from_exercise_id = ?1 GROUP BY to_exercise_id, accepted", [from_id]) {
        for r in fb {
            let n = r["n"].as_f64().unwrap_or(0.0);
            *feedback.entry(r["to_exercise_id"].as_i64().unwrap_or(0)).or_default() +=
                if r["accepted"].as_i64() == Some(1) { (n * 6.0).min(18.0) } else { -(n * 10.0).min(30.0) };
        }
    }

    let mut scored: Vec<(f64, Value)> = Vec::new();
    for cand in &catalog {
        if only.is_some_and(|id| id != cand.id) { continue; }
        if cand.id == from_id || exclude_ids.contains(&cand.id) { continue; }
        if ctx.in_session.contains(&cand.id) && !a["allow_duplicates"].as_bool().unwrap_or(false) { continue; }
        if !allow.is_empty() && !allow.contains(&cand.equipment) { continue; }
        if exclude_gear.contains(&cand.equipment) { continue; }
        if a["only_gym"].as_bool().unwrap_or(false) && cand.equipment != "Corpo libero" && !gym.contains(&cand.equipment) { continue; }
        let hay = norm(&format!("{} {}", cand.name, cand.code.replace('_', " ")));
        if avoid.iter().any(|t| hay.contains(t)) { continue; }
        // Rilevanza muscolare minima: obiettivo primario/secondario o stesso schema.
        let primary_target = cand.muscle == target;
        let secondary_target = cand.secondary.iter().any(|m| m == &target);
let rel = related(from.pattern, cand.pattern);
        // Un muscolo secondario in comune non basta: servono il muscolo cercato o un gesto vicino,
        // altrimenti a un plank si proporrebbe un esercizio per i tricipiti.
        if !primary_target && (rel == 0.0 || (!secondary_target && cand.muscle != from.muscle && cand.pattern != from.pattern)) { continue; }
        // Stesso muscolo sulla carta, altro distretto: scrollate per la schiena, adduttori e abduttori per le gambe.
        let niche = |e: &Ex| (e.pattern == "trap", ["adduct", "abduct"].iter().any(|k| e.code.contains(k)));
        if niche(cand) != niche(&from) { continue; }

        let mut score = 0.0;
        let mut why: Vec<String> = Vec::new();
        if primary_target { score += 40.0; why.push(format!("{} come muscolo principale", target.to_lowercase())); }
        else if secondary_target { score += 18.0; why.push(format!("coinvolge {}", target.to_lowercase())); }
        if cand.muscle == from.muscle && !primary_target { score += 14.0; }
        let overlap = cand.secondary.iter().filter(|m| from.secondary.contains(m)).count();
        score += (overlap as f64 * 4.0).min(12.0);
        score += rel;
        if cand.pattern == from.pattern { why.push(format!("stesso schema: {}", smart::pattern_label(cand.pattern))); }
        else if rel >= 16.0 { why.push(format!("schema vicino: {}", smart::pattern_label(cand.pattern))); }
        if smart::stage_of(cand.pattern) == smart::stage_of(from.pattern) { score += 8.0; }
        if prefer_gear.contains(&cand.equipment) { score += 10.0; why.push(format!("attrezzo preferito: {}", cand.equipment.to_lowercase())); }
        else if cand.equipment == from.equipment { score += 3.0; }
        if cand.unilateral != from.unilateral { score -= 4.0; }
        if cand.exotic { score -= 15.0; }
        if cand.advanced { score -= 8.0; }
        if ctx.done_today.contains(&cand.id) { score -= 25.0; why.push("già fatto in questa seduta".into()); }
        let hist = history.get(&cand.id);
        if let Some(h) = hist {
            score += (h.sessions as f64 * 1.5).min(7.0);
            if h.last_load.is_some() { score += 4.0; why.push("hai già un carico noto".into()); }
            score -= h.skip_rate * 8.0;
        }
        score += feedback.get(&cand.id).copied().unwrap_or(0.0);
        let q = smart::scores(cand, &target).s.iter().sum::<f64>() / 7.0;
        score += q * 2.0;

        let lvl = level(&from, cand, &target);
        if lvl == "complementare" { why.push(format!("isola {} con un gesto diverso", target.to_lowercase())); }
        scored.push((score, json!({
            "exercise_id": cand.id, "name": cand.name, "muscle": cand.muscle, "secondary": cand.secondary,
            "equipment": cand.equipment, "unilateral": cand.unilateral, "pattern": cand.pattern,
            "pattern_label": smart::pattern_label(cand.pattern), "level": lvl,
            "why": why, "differences": differences(&from, cand, &target),
            "adaptation": adaptation(&from, cand, lvl, hist.and_then(|h| h.last_load), ctx.from_load, ctx.goal),
        })));
    }
    scored.sort_by(|x, y| y.0.partial_cmp(&x.0).unwrap_or(std::cmp::Ordering::Equal)
        .then_with(|| x.1["name"].as_str().cmp(&y.1["name"].as_str())));
    Ok((from, target, ctx.fingerprint, scored))
}

/// `training.substitute.feedback {from_exercise_id, to_exercise_id, accepted, reason?}`
pub fn feedback(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let from = opt_i(a, "from_exercise_id").ok_or_else(|| CoreError::arg("from_exercise_id"))?;
    let to = opt_i(a, "to_exercise_id").ok_or_else(|| CoreError::arg("to_exercise_id"))?;
    let accepted = a["accepted"].as_bool().ok_or_else(|| CoreError::arg("accepted"))?;
    conn.execute("INSERT INTO substitute_feedback (from_exercise_id, to_exercise_id, accepted, reason, at) VALUES (?1,?2,?3,?4,datetime('now'))",
        (from, to, accepted as i64, opt_s(a, "reason")))?;
    Ok(json!({ "saved": true }))
}

/// `training.substitute.apply {workout_id?|program_day_id?, from_exercise_id, to_exercise_id,
/// position?, target_muscle?, preview?, fingerprint?}` — transazionale, stale check, serie fatte
/// intatte, superserie e tipologie serie preservate, ripetizioni/carico adattati al livello.
pub fn apply(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let from_id = opt_i(a, "from_exercise_id").ok_or_else(|| CoreError::arg("from_exercise_id"))?;
    let to_id = opt_i(a, "to_exercise_id").ok_or_else(|| CoreError::arg("to_exercise_id"))?;
    if from_id == to_id { return Err(CoreError::new("invalid_argument", "L'esercizio nuovo è lo stesso di quello da sostituire.")); }
    // Ricalcola il suggerimento scelto: adattamento e livello vengono dall'algoritmo, non dal client.
    let out = build(conn, a, Some(to_id))?;
    if let Some(fp) = opt_s(a, "fingerprint") {
        if !fp.is_empty() && fp != out["fingerprint"].as_str().unwrap_or("") {
            return Err(CoreError::new("stale", "La seduta è cambiata nel frattempo: riapri i suggerimenti e riprova."));
        }
    }
    let chosen = out["suggestions"].as_array().and_then(|l| l.iter().find(|s| s["exercise_id"].as_i64() == Some(to_id)).cloned())
        .ok_or_else(|| CoreError::new("invalid_argument", "Questo esercizio è già presente o non è fra i suggerimenti: usa la ricerca libera per sceglierlo comunque."))?;
    let adapt = &chosen["adaptation"];
    let preview = a["preview"].as_bool().unwrap_or(false);

    if let Some(day) = opt_i(a, "program_day_id") {
        // Un equivalente lascia ripetizioni e recupero come sono scritti nella scheda.
        let keep = chosen["level"] == "equivalente";
        let own = |k: &str| if keep { Value::Null } else { adapt[k].clone() };
        let mut args = json!({ "program_day_id": day, "from_exercise_id": from_id, "to_exercise_id": to_id,
            "position": opt_i(a, "position"), "preview": preview,
            "adapt_reps_min": own("reps_min"), "adapt_reps_max": own("reps_max"),
            "adapt_rest_s": own("rest_s"), "adapt_load_kg": adapt["load_kg"] });
        if args["position"].is_null() { args.as_object_mut().unwrap().remove("position"); }
        let r = crate::program::replace_exercise(conn, &args)?;
        if !preview { let _ = feedback(conn, &json!({ "from_exercise_id": from_id, "to_exercise_id": to_id, "accepted": true })); }
        return Ok(json!({ "saved": !preview, "preview": preview, "level": chosen["level"], "why": chosen["why"],
                          "differences": chosen["differences"], "adaptation": adapt, "program": r }));
    }

    let w = opt_i(a, "workout_id").ok_or_else(|| CoreError::arg("workout_id"))?;
    let tx = conn.unchecked_transaction()?;
    let sets = rows(&tx, "SELECT * FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2 ORDER BY set_index", (w, from_id))?;
    let undone: Vec<&Value> = sets.iter().filter(|s| s["done"].as_i64() != Some(1)).collect();
    if undone.is_empty() { return Err(CoreError::not_found("esercizio da fare nella seduta")); }
    let uni: i64 = tx.query_row("SELECT unilateral FROM exercises WHERE id = ?1", [to_id], |r| r.get(0))
        .map_err(|_| CoreError::not_found("esercizio"))?;
    let load = adapt["load_kg"].as_f64();
    let reps_max = adapt["reps_max"].as_i64().unwrap_or(10);
    let keep = chosen["level"] == "equivalente";
    // Serie più leggere o più lunghe delle altre (back-off, drop set…) restano tali: si tiene la proporzione del carico
    // con la prima serie da fare e la distanza dal massimo di ripetizioni.
    let work = || undone.iter().filter(|s| s["set_type"] != "warmup");
    let base_load = work().find_map(|s| s["load_kg"].as_f64()).filter(|k| *k > 0.0);
    let base_reps = work().filter_map(|s| s["target_reps"].as_i64()).max();
    let load_of = |s: &Value| load.map(|to| match (s["load_kg"].as_f64(), base_load) {
        (Some(own), Some(base)) => (to * own / base * 2.0).round() / 2.0,
        _ => to,
    });
    let reps_of = |s: &Value| match (s["target_reps"].as_i64(), base_reps) {
        (Some(own), Some(top)) => (reps_max + own - top).max(1),
        _ => reps_max,
    };
    // Il riscaldamento si ricalcola a gradini sul carico nuovo, come in `workout.replace_exercise`.
    let warm: Vec<&Value> = sets.iter().filter(|s| s["set_type"] == "warmup").collect();
    let moved: Vec<(i64, Option<i64>, usize)> = warm.iter().enumerate().filter(|(_, s)| s["done"].as_i64() != Some(1))
        .map(|(k, s)| (s["id"].as_i64().unwrap_or(0), s["reps"].as_i64(), k)).collect();
    let mut changed = 0;
    for s in &undone {
        let is_warm = s["set_type"] == "warmup";
        let target = if is_warm || keep { s["target_reps"].as_i64() } else { Some(reps_of(s)) };
        let reps = if is_warm || keep { s["reps"].as_i64() } else { Some(reps_of(s)) };
        changed += tx.execute("UPDATE workout_sets SET exercise_id = ?1, per_side = ?2, target_reps = ?3, reps = ?4, load_kg = ?5 WHERE id = ?6 AND done = 0",
            (to_id, uni, target, reps, if is_warm { None } else { load_of(s) }, s["id"].as_i64()))?;
    }
    crate::training_a::rewarm_moved(&tx, &moved, warm.len(), load)?;
    if preview { tx.rollback()?; } else { tx.commit()?; }
    if !preview { let _ = feedback(conn, &json!({ "from_exercise_id": from_id, "to_exercise_id": to_id, "accepted": true })); }
    Ok(json!({ "saved": !preview, "preview": preview, "replaced_sets": changed, "level": chosen["level"],
               "why": chosen["why"], "differences": chosen["differences"], "adaptation": adapt,
               "rest_note": "il recupero in seduta deriva dalla scheda: valore suggerito in adaptation.rest_s" }))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{dispatch, store};

    fn demo() -> Connection {
        let c = store::open(":memory:").unwrap();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        c
    }
    fn id_of(c: &Connection, code: &str) -> i64 {
        c.query_row("SELECT id FROM exercises WHERE code = ?1", [code], |r| r.get(0)).unwrap()
    }
    fn names(out: &Value) -> Vec<String> {
        out["suggestions"].as_array().unwrap().iter().map(|s| s["name"].as_str().unwrap().to_string()).collect()
    }

    #[test]
    fn squat_suggests_press_before_leg_extension() {
        let c = demo();
        let out = suggest(&c, &json!({ "from_exercise_id": id_of(&c, "back_squat"), "avoid_terms": ["squat"] })).unwrap();
        let n = names(&out);
        let press = n.iter().position(|x| x.contains("Pressa") || x.contains("Hack")).expect("pressa o hack fra i suggerimenti");
        if let Some(ext) = n.iter().position(|x| x.contains("Leg extension")) {
            assert!(press < ext, "pressa prima della leg extension: {n:?}");
            assert_eq!(out["suggestions"][ext]["level"], "complementare");
        }
    }

    #[test]
    fn deadlift_for_hamstrings_includes_leg_curl_as_complementary() {
        let c = demo();
        let out = suggest(&c, &json!({ "from_exercise_id": id_of(&c, "deadlift"), "target_muscle": "Femorali",
                                       "equipment_exclude": ["Bilanciere"] })).unwrap();
        let list = out["suggestions"].as_array().unwrap();
        let curl = list.iter().find(|s| s["name"].as_str().unwrap().contains("Leg curl")).expect("leg curl proposto");
        assert_eq!(curl["level"], "complementare");
        assert!(curl["differences"].as_array().unwrap().iter().any(|d| d.as_str().unwrap().contains("schema diverso")));
        assert!(list.iter().all(|s| s["equipment"] != "Bilanciere"));
    }

    #[test]
    fn bench_and_lat_equivalents() {
        let c = demo();
        let out = suggest(&c, &json!({ "from_exercise_id": id_of(&c, "bench_press"), "equipment_allow": ["Macchina", "Manubri"] })).unwrap();
        assert!(out["suggestions"].as_array().unwrap().iter().take(3).any(|s| s["level"] == "equivalente"));
        let out = suggest(&c, &json!({ "from_exercise_id": id_of(&c, "lat_machine") })).unwrap();
        assert!(names(&out).iter().any(|n| n.contains("Trazioni") || n.contains("Rematore")));
    }

    #[test]
    fn apply_workout_keeps_done_sets_and_superset_and_stale_fails() {
        let c = demo();
        let n = dispatch(&c, "training.next", &json!({})).unwrap();
        let w = dispatch(&c, "training.workout.start", &json!({ "program_day_id": n["day"]["id"] })).unwrap();
        let (wid, from) = (w["id"].as_i64().unwrap(), w["exercises"][0]["exercise_id"].as_i64().unwrap());
        let other = w["exercises"][1]["exercise_id"].as_i64().unwrap();
        dispatch(&c, "training.workout.superset", &json!({ "workout_id": wid, "exercise_ids": [from, other] })).unwrap();
        let first_set = w["exercises"][0]["sets"][0]["id"].clone();
        dispatch(&c, "training.set.update", &json!({ "id": first_set, "done": true })).unwrap();
        let out = suggest(&c, &json!({ "from_exercise_id": from, "workout_id": wid })).unwrap();
        assert!(out["suggestions"].as_array().unwrap().iter().all(|s| s["exercise_id"].as_i64() != Some(other)), "niente duplicati in seduta");
        let to = out["suggestions"][0]["exercise_id"].as_i64().unwrap();
        let stale = apply(&c, &json!({ "workout_id": wid, "from_exercise_id": from, "to_exercise_id": to, "fingerprint": "vecchia" }));
        assert_eq!(stale.unwrap_err().code, "stale");
        let r = apply(&c, &json!({ "workout_id": wid, "from_exercise_id": from, "to_exercise_id": to,
                                   "fingerprint": out["fingerprint"] })).unwrap();
        assert_eq!(r["saved"], true);
        let after = dispatch(&c, "training.workout.get", &json!({ "id": wid })).unwrap();
        let done_kept = after["exercises"].as_array().unwrap().iter()
            .any(|e| e["exercise_id"].as_i64() == Some(from) && e["sets"].as_array().unwrap().iter().any(|s| s["done"] == 1));
        assert!(done_kept, "serie fatte restano sotto l'esercizio precedente");
        assert!(after["exercises"].as_array().unwrap().iter().any(|e| e["exercise_id"].as_i64() == Some(to) && e["superset"] == "A"));
    }

    /// La ricerca libera di «Sostituisci»: prima i più simili, poi gli altri dello stesso muscolo, poi il resto. Non in ordine alfabetico.
    #[test]
    fn the_free_search_starts_from_the_most_similar() {
        let c = demo();
        let from = id_of(&c, "bench_press");
        for cmd in ["training.exercises.list", "training.exercises.browse"] {
            let plain = dispatch(&c, cmd, &json!({})).unwrap();
            let out = dispatch(&c, cmd, &json!({ "like": from })).unwrap();
            let (plain, list) = (plain.as_array().unwrap(), out.as_array().unwrap());
            assert_eq!(list.len(), plain.len(), "{cmd}: cambia solo l'ordine");
            // In testa gli stessi delle proposte, nello stesso ordine.
            let near = ranked(&c, from).unwrap();
            assert!(near.len() > 24, "{cmd}: più di quanti ne mostrano le proposte");
            assert_eq!(list.iter().take(near.len()).map(|e| e["id"].as_i64().unwrap()).collect::<Vec<_>>(), near, "{cmd}");
            let best = suggest(&c, &json!({ "from_exercise_id": from })).unwrap();
            assert_eq!(list[0]["id"], best["suggestions"][0]["exercise_id"], "{cmd}");
            assert!(list.iter().take(8).all(|e| e["muscle"] == "Petto"), "{cmd}");
            // Dopo i simili, lo stesso muscolo sta tutto prima degli altri.
            let rest: Vec<bool> = list[near.len()..].iter().map(|e| e["muscle"] == "Petto").collect();
            assert!(rest.windows(2).all(|w| w[0] || !w[1]), "{cmd}");
            // Con un filtro e con una ricerca vale lo stesso ordine.
            let gear = dispatch(&c, cmd, &json!({ "like": from, "equipment": "Manubri" })).unwrap();
            let gear: Vec<i64> = gear.as_array().unwrap().iter().map(|e| e["id"].as_i64().unwrap()).collect();
            let want: Vec<i64> = list.iter().filter(|e| e["equipment"] == "Manubri").map(|e| e["id"].as_i64().unwrap()).collect();
            assert_eq!(gear, want, "{cmd}");
        }
        // Un esercizio che non è di forza non ha simili: resta il suo muscolo per primo, senza errori.
        let id = dispatch(&c, "training.exercises.save", &json!({ "name": "Mobilità inventata", "muscle": "Spalle", "equipment": "Corpo libero", "kind": "mobility" })).unwrap()["id"].clone();
        let out = dispatch(&c, "training.exercises.list", &json!({ "like": id })).unwrap();
        assert_eq!(out[0]["muscle"], "Spalle");
    }

    #[test]
    fn feedback_rejection_lowers_ranking() {
        let c = demo();
        let from = id_of(&c, "back_squat");
        let before = suggest(&c, &json!({ "from_exercise_id": from })).unwrap();
        let top = before["suggestions"][0]["exercise_id"].as_i64().unwrap();
        for _ in 0..3 { feedback(&c, &json!({ "from_exercise_id": from, "to_exercise_id": top, "accepted": false })).unwrap(); }
        let after = suggest(&c, &json!({ "from_exercise_id": from })).unwrap();
        assert_ne!(after["suggestions"][0]["exercise_id"].as_i64(), Some(top));
    }

    /// Ciò che il foglio mostra con un filtro si può anche applicare.
    #[test]
    fn filtered_suggestions_can_be_applied() {
        let c = demo();
        let n = dispatch(&c, "training.next", &json!({})).unwrap();
        let w = dispatch(&c, "training.workout.start", &json!({ "program_day_id": n["day"]["id"] })).unwrap();
        for e in w["exercises"].as_array().unwrap() {
            for (gear, target) in [("Cavi", ""), ("Corpo libero", ""), ("Macchina", "Glutei"), ("Manubri", "Spalle")] {
                let mut a = json!({ "from_exercise_id": e["exercise_id"], "workout_id": w["id"], "equipment_allow": [gear], "limit": 9 });
                if !target.is_empty() { a["target_muscle"] = json!(target); }
                let out = suggest(&c, &a).unwrap();
                for s in out["suggestions"].as_array().unwrap() {
                    let r = apply(&c, &json!({ "workout_id": w["id"], "from_exercise_id": e["exercise_id"], "to_exercise_id": s["exercise_id"],
                        "target_muscle": a["target_muscle"], "fingerprint": out["fingerprint"], "preview": true }));
                    assert!(r.is_ok(), "{} -> {} ({gear}): {:?}", e["name"], s["name"], r.unwrap_err());
                    assert_eq!(r.unwrap()["level"], s["level"]);
                }
            }
        }
    }

    /// Chi ha 12–15 nella scheda non si ritrova 6–10 passando a un equivalente; il riscaldamento resta a gradini.
    #[test]
    fn equivalent_keeps_the_goal_and_a_present_exercise_is_refused() {
        let c = demo();
        let n = dispatch(&c, "training.next", &json!({})).unwrap();
        let w = dispatch(&c, "training.workout.start", &json!({ "program_day_id": n["day"]["id"] })).unwrap();
        let (wid, from) = (w["id"].as_i64().unwrap(), w["exercises"][0]["exercise_id"].as_i64().unwrap());
        let other = w["exercises"][1]["exercise_id"].as_i64().unwrap();
        c.execute("UPDATE workout_sets SET target_reps = 15, reps = 15 WHERE workout_id = ?1 AND exercise_id = ?2", (wid, from)).unwrap();
        assert!(apply(&c, &json!({ "workout_id": wid, "from_exercise_id": from, "to_exercise_id": other })).is_err(), "già in seduta");
        let out = suggest(&c, &json!({ "from_exercise_id": from, "workout_id": wid })).unwrap();
        let eq = out["suggestions"].as_array().unwrap().iter().find(|s| s["level"] == "equivalente").expect("un equivalente").clone();
        assert_eq!(eq["adaptation"]["reps_max"], 15);
        apply(&c, &json!({ "workout_id": wid, "from_exercise_id": from, "to_exercise_id": eq["exercise_id"] })).unwrap();
        let t: i64 = c.query_row("SELECT MAX(target_reps) FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2 AND set_type != 'warmup'", (wid, eq["exercise_id"].as_i64()), |r| r.get(0)).unwrap();
        assert_eq!(t, 15);
    }

    /// Una serie top e una di scarico non diventano uguali cambiando esercizio.
    #[test]
    fn different_sets_stay_different() {
        let c = demo();
        let n = dispatch(&c, "training.next", &json!({})).unwrap();
        let w = dispatch(&c, "training.workout.start", &json!({ "program_day_id": n["day"]["id"] })).unwrap();
        let (wid, from) = (w["id"].as_i64().unwrap(), w["exercises"][0]["exercise_id"].as_i64().unwrap());
        let work: Vec<i64> = w["exercises"][0]["sets"].as_array().unwrap().iter().filter(|s| s["set_type"] != "warmup").map(|s| s["id"].as_i64().unwrap()).collect();
        assert!(work.len() >= 2);
        c.execute("UPDATE workout_sets SET load_kg = 100, target_reps = 8, reps = 8 WHERE id = ?1", [work[0]]).unwrap();
        c.execute("UPDATE workout_sets SET load_kg = 80, target_reps = 6, reps = 6 WHERE id = ?1", [work[1]]).unwrap();
        let out = suggest(&c, &json!({ "from_exercise_id": from, "workout_id": wid, "limit": 24 })).unwrap();
        let mut seen = 0;
        for level in ["equivalente", "limitrofo", "complementare"] {
            let Some(s) = out["suggestions"].as_array().unwrap().iter().find(|s| s["level"] == level) else { continue };
            let to = s["exercise_id"].as_i64().unwrap();
            apply(&c, &json!({ "workout_id": wid, "from_exercise_id": from, "to_exercise_id": to })).unwrap();
            let get = |id: i64| c.query_row("SELECT load_kg, target_reps FROM workout_sets WHERE id = ?1", [id], |r| Ok((r.get::<_, Option<f64>>(0)?, r.get::<_, i64>(1)?))).unwrap();
            let (a, b) = (get(work[0]), get(work[1]));
            assert_eq!(a.1 - b.1, 2, "{level}");
            if let (Some(x), Some(y)) = (a.0, b.0) {
                assert!((y - x * 0.8).abs() <= 0.25 + 1e-9, "{level}: {x} e {y}");
                seen += 1;
            }
            c.execute("UPDATE workout_sets SET exercise_id = ?1 WHERE workout_id = ?2 AND exercise_id = ?3", (from, wid, to)).unwrap();
            c.execute("UPDATE workout_sets SET load_kg = 100, target_reps = 8, reps = 8 WHERE id = ?1", [work[0]]).unwrap();
            c.execute("UPDATE workout_sets SET load_kg = 80, target_reps = 6, reps = 6 WHERE id = ?1", [work[1]]).unwrap();
        }
        assert!(seen > 0, "almeno un carico proposto da confrontare");
    }

    #[test]
    #[ignore = "stampa le proposte da leggere a occhio"]
    fn print_suggestions() {
        let c = demo();
        for (code, target) in [("back_squat", ""), ("deadlift", ""), ("deadlift", "Femorali"), ("bench_press", ""), ("lat_machine", ""), ("overhead_press", ""), ("lateral_raise", ""), ("hip_thrust", ""), ("leg_curl", ""), ("plank", ""), ("standing_calf_raise", ""), ("barbell_curl", "")] {
            let Ok(id) = c.query_row("SELECT id FROM exercises WHERE code LIKE ?1 ORDER BY LENGTH(code) LIMIT 1", [format!("%{code}%")], |r| r.get::<_, i64>(0)) else { println!("-- {code} assente"); continue };
            let mut a = json!({ "from_exercise_id": id }); if !target.is_empty() { a["target_muscle"] = json!(target); }
            let o = suggest(&c, &a).unwrap();
            println!("## {} [{}] {target}", o["from"]["name"], o["from"]["pattern"]);
            for s in o["suggestions"].as_array().unwrap() { println!("   {:<14} {} ({}, {})", s["level"].as_str().unwrap(), s["name"].as_str().unwrap(), s["muscle"].as_str().unwrap(), s["equipment"].as_str().unwrap()); }
        }
    }

    /// Casi letti a occhio nella review del 21-12-2026: proposte fuori posto che non devono tornare.
    #[test]
    fn no_absurd_suggestions() {
        let c = demo();
        let all = |code: &str| suggest(&c, &json!({ "from_exercise_id": id_of(&c, code), "limit": 24 })).unwrap()["suggestions"].as_array().unwrap().clone();
        assert!(all("back_squat").iter().all(|s| !s["name"].as_str().unwrap().contains("dductor")));
        assert!(all("plank").iter().all(|s| s["muscle"] == "Addome"));
        assert!(all("lat_machine").iter().all(|s| !s["name"].as_str().unwrap().contains("Scrollate")));
        // Una macchina per rematore non è una tirata verticale.
        let row = all("lat_machine").into_iter().find(|s| s["name"] == "Rematore alla macchina");
        assert!(row.is_none_or(|s| s["level"] == "limitrofo"));
    }

    /// L'impronta copre ciò da cui nasce l'adattamento: tipo delle serie, obiettivo e recupero della scheda, carico.
    #[test]
    fn a_change_of_set_type_goal_rest_or_load_makes_the_proposal_stale() {
        let c = demo();
        let n = dispatch(&c, "training.next", &json!({})).unwrap();
        let day = n["day"]["id"].as_i64().unwrap();
        let w = dispatch(&c, "training.workout.start", &json!({ "program_day_id": day })).unwrap();
        let (wid, from) = (w["id"].as_i64().unwrap(), w["exercises"][0]["exercise_id"].as_i64().unwrap());
        let last = w["exercises"][0]["sets"].as_array().unwrap().last().unwrap()["id"].as_i64().unwrap();
        let fresh = |place: &Value| {
            let mut a = place.clone();
            a["from_exercise_id"] = json!(from);
            let out = suggest(&c, &a).unwrap();
            a["to_exercise_id"] = out["suggestions"][0]["exercise_id"].clone();
            a["fingerprint"] = out["fingerprint"].clone();
            a["preview"] = json!(true);
            a
        };
        let (session, program) = (json!({ "workout_id": wid }), json!({ "program_day_id": day }));
        let plan = |set: &str| format!("UPDATE program_exercises SET {set} WHERE day_id = {day} AND exercise_id = {from}");
        for (place, change) in [
            (&session, format!("UPDATE workout_sets SET set_type = 'drop' WHERE id = {last}")),
            (&session, plan("rest_s = rest_s + 30")),
            (&session, plan("reps_min = reps_min - 1")),
            (&program, plan("rest_s = rest_s + 30")),
            (&program, plan("reps_max = reps_max + 1")),
            (&program, plan("load_kg = COALESCE(load_kg, 20) + 5")),
        ] {
            let a = fresh(place);
            apply(&c, &a).unwrap();
            c.execute_batch(&change).unwrap();
            assert_eq!(apply(&c, &a).map(|_| ()).unwrap_err().code, "stale", "{change}");
        }
    }
}
