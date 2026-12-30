//! Le guide di cardio e mobilità: regole fisse, senza IA e senza scrivere. Stesse risposte e stessi dati, stesso programma.
//!
//! Sono scelte di prodotto, tranne: il lungo entro il 10% in più della corsa più lunga (R4, in `week`); circa 60 secondi a settimana per
//! esercizio di mobilità, almeno due volte (Garber 2011, doi 10.1249/mss.0b013e318213fefb); la riga dell'OMS (Bull 2020,
//! doi 10.1136/bjsports-2020-102955). I minuti di mobilità proposti sono un punto di partenza, non un minimo.

use crate::store::{opt_f, opt_i, opt_s, s};
use crate::week::{self, Item, Over};
use crate::{dispatch, plans, CoreError, CoreResult};
use chrono::NaiveDate;
use rusqlite::Connection;
use serde_json::{json, Map, Value};

const ZONES: [&str; 9] = ["collo", "spalle", "braccia", "petto", "schiena", "fianchi", "gambe", "polpacci", "piedi"];
/// Secondi a settimana per esercizio, ogni lato a parte.
const HOLD_WEEK: i64 = 60;

fn bad(m: &str) -> CoreError {
    CoreError::new("invalid_argument", m)
}

/// `generate {area, …risposte, date?}` → {plan, strength_days, week, notes, left_out?}. `plan` si passa così com'è a `plans.save`;
/// `strength_days` sono i giorni scelti per la scheda, da scrivere solo con il salvataggio.
pub(crate) fn generate(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let area = s(a, "area")?;
    if area == "cardio" { cardio(conn, a) } else if area == "mobility" { mobility(conn, a) } else { Err(CoreError::arg("area")) }
}

/// Una fra le risposte ammesse; assente vale `default`.
fn choice(a: &Value, key: &str, allowed: &[&'static str], default: &'static str) -> CoreResult<&'static str> {
    match &a[key] {
        Value::Null => Ok(default),
        v => allowed.iter().copied().find(|x| v == *x).ok_or_else(|| CoreError::arg(key)),
    }
}

/// Le risposte da ricordare per riaprire la guida già compilata.
fn answers(a: &Value, keys: &[&str]) -> Value {
    Value::Object(keys.iter().filter(|k| !a[**k].is_null()).map(|k| (k.to_string(), a[*k].clone())).collect::<Map<_, _>>())
}

/// La pesistica di questa bozza: quella attiva, o quella che la persona dice di fare. Le risposte valgono solo qui.
pub(crate) fn strength(conn: &Connection, a: &Value) -> CoreResult<(Option<Vec<Item>>, Vec<Value>)> {
    let asked = opt_i(a, "strength_sessions");
    if asked.is_some_and(|n| !(0..=7).contains(&n)) {
        return Err(CoreError::arg("strength_sessions"));
    }
    let days = plans::days_of(&json!(plans::weekdays(&a["strength_weekdays"])?));
    if asked == Some(0) {
        return Ok((Some(Vec::new()), Vec::new()));
    }
    let program = crate::store::rows(conn, "SELECT id FROM programs WHERE active = 1 ORDER BY id LIMIT 1", [])?.first().and_then(|r| r["id"].as_i64());
    let mut items = program.map(|p| week::strength_items(conn, p)).transpose()?.unwrap_or_default();
    let mine = !items.is_empty() && asked.is_none_or(|n| n == items.len() as i64);
    if mine && days.is_empty() {
        return Ok((None, Vec::new()));
    }
    if !mine {
        items = (0..asked.unwrap_or(0) as usize).map(|k| Item { area: "strength", id: None, gid: None, index: k, name: "Pesistica".into(), sport: None, intent: None, target_m: None, target_s: None,
            days: Vec::new(), heavy: false, long_hold: false }).collect();
    }
    // Tante sedute quanti giorni: una per giorno, in ordine. Altrimenti la scheda ruota e ogni seduta porta tutti i giorni.
    let n = items.len();
    for (k, x) in items.iter_mut().enumerate() {
        x.days = if n == days.len() { vec![days[k]] } else { days.clone() };
    }
    let write = if mine { items.iter().map(|x| json!({ "id": x.id, "name": x.name, "weekdays": x.days })).collect() } else { Vec::new() };
    Ok((Some(items), write))
}

// ---------- Cardio ----------

struct Sport {
    key: &'static str,
    names: (&'static str, &'static str, &'static str),
    count: usize,
    regular: bool,
    easy_s: i64,
    long_s: i64,
    long_m: Option<f64>,
}

fn down(secs: i64, step: i64) -> i64 {
    secs / step * step
}

/// Durate di uno sport: dalle registrazioni recenti se sono almeno tre, altrimenti da quanto la persona dice di fare.
fn sport(conn: &Connection, x: &Value, cap: Option<i64>, goal_m: Option<f64>, date: NaiveDate) -> CoreResult<Sport> {
    let key = s(x, "sport")?;
    let t = plans::SPORTS.iter().find(|t| t.0 == key).ok_or_else(|| CoreError::arg("sport"))?;
    let count = opt_i(x, "count").filter(|n| (0..=7).contains(n)).ok_or_else(|| CoreError::arg("count"))? as usize;
    let list = plans::recent(conn, key, date)?;
    let guess = if list.len() >= 8 { "regular" } else if list.len() >= 3 { "sometimes" } else { "beginner" };
    let level = choice(x, "level", &["beginner", "sometimes", "regular"], guess)?;
    let within = |secs: i64| cap.map_or(secs, |c| secs.min(c));
    let easy = if list.len() >= 3 {
        let mut secs: Vec<i64> = list.iter().map(|r| r.0).collect();
        secs.sort();
        let (a, b) = (secs[(secs.len() - 1) / 2], secs[secs.len() / 2]);
        // Per difetto a cinque minuti: così non supera mai ciò che la persona fa già.
        let m = (a + b) / 2;
        if m >= 600 { down(m, 300) } else { down(m, 60).max(300) }
    } else if level == "regular" { 2400 } else if level == "sometimes" { 1800 } else { 1200 };
    let easy = within(easy);
    let (top_s, top_m) = plans::longest(&list);
    // Il limite del 10% nasce per la corsa; per gli altri sport è prudenza.
    let long = down(easy * 5 / 4, 300).max(easy).min(top_s.map_or(i64::MAX, |v| down(v * 11 / 10, 60)).max(easy));
    let (dist, secs) = list.iter().filter_map(|r| r.1.map(|m| (m, r.0))).fold((0.0, 0i64), |t, r| (t.0 + r.0, t.1 + r.1));
    let long_m = goal_m.and_then(|goal| {
        let mut m = goal.min(top_m? * 1.1);
        if let Some(c) = cap {
            m = m.min(c as f64 * dist / secs.max(1) as f64);
        }
        Some((m / 100.0 + 1e-6).floor() * 100.0).filter(|m| *m >= 100.0)
    });
    Ok(Sport { key: t.0, names: (t.1, t.2, t.3), count, regular: level == "regular", easy_s: easy, long_s: within(long), long_m })
}

fn cardio(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let date = plans::date_of(a)?;
    let goal = choice(a, "goal", &["regular", "endurance", "distance"], "regular")?;
    let goal_m = if goal == "distance" { Some(opt_f(a, "distance_m").filter(|m| (100.0..=500_000.0).contains(m)).ok_or_else(|| bad("Scrivi a che distanza vuoi arrivare."))?) } else { None };
    choice(a, "priority", &["strength", "cardio", "even"], "even")?;
    let minutes = opt_i(a, "minutes").unwrap_or(30);
    if !(10..=240).contains(&minutes) {
        return Err(CoreError::arg("minutes"));
    }
    // «60 o più» non mette un tetto.
    let cap = (minutes < 60).then_some(minutes * 60);
    let mut sports = Vec::new();
    for x in a["sports"].as_array().ok_or_else(|| CoreError::arg("sports"))? {
        let sp = sport(conn, x, cap, goal_m, date)?;
        if sports.iter().any(|y: &Sport| y.key == sp.key) {
            return Err(bad("Ogni attività si sceglie una volta sola."));
        }
        if sp.count > 0 {
            sports.push(sp);
        }
    }
    let total: usize = sports.iter().map(|x| x.count).sum();
    if !(1..=14).contains(&total) {
        return Err(bad("Scegli da 1 a 14 sedute di cardio a settimana."));
    }

    // Tipi sul totale: una lunga e una intensa al massimo, il resto facile.
    let used = goal != "regular" && sports.iter().any(|x| x.regular && x.key != "walk");
    let mut left: Vec<usize> = sports.iter().map(|x| x.count).collect();
    // Lo sport con più sedute ancora da dare; a parità quello scelto per primo.
    let most = |left: &[usize], ok: &dyn Fn(&Sport) -> bool| -> Option<usize> {
        (0..left.len()).filter(|k| left[*k] > 0 && ok(&sports[*k])).min_by_key(|k| (usize::MAX - left[*k], *k))
    };
    let from = if used { 2 } else { 3 };
    let long = if total >= from { most(&left, &|_| true) } else { None };
    if let Some(k) = long {
        left[k] -= 1;
    }
    let hard = if used && total >= 3 { most(&left, &|x| x.regular && x.key != "walk") } else { None };
    if let Some(k) = hard {
        left[k] -= 1;
    }
    let row = |x: &Sport, intent: &str| {
        let name = if intent == "long" { x.names.1 } else if intent == "hard" { x.names.2 } else { x.names.0 };
        let far = x.long_m.filter(|_| intent == "long");
        json!({ "name": name, "sport": x.key, "intent": intent, "target_m": far, "target_s": if far.is_some() { None } else { Some(if intent == "long" { x.long_s } else { x.easy_s }) },
            "note": null, "items": null, "weekdays": [] })
    };
    // In sequenza l'intensa apre e la lunga chiude, con le facili in mezzo; gli sport si alternano.
    let mut sessions: Vec<Value> = hard.map(|k| row(&sports[k], "hard")).into_iter().collect();
    while left.iter().any(|n| *n > 0) {
        for k in 0..left.len() {
            if left[k] > 0 {
                left[k] -= 1;
                sessions.push(row(&sports[k], "easy"));
            }
        }
    }
    sessions.extend(long.map(|k| row(&sports[k], "long")));

    let name = if sports.len() == 1 { sport_name(sports[0].key).to_string() } else { "Cardio".to_string() };
    let mut draft = json!({ "area": "cardio", "name": format!("{name}, {total} a settimana"), "sessions": sessions,
        "answers": answers(a, &["goal", "distance_m", "sports", "strength_sessions", "strength_weekdays", "weekdays", "priority", "minutes"]) });
    let allowed = plans::days_of(&json!(plans::weekdays(&a["weekdays"])?));
    let (lifts, strength_days) = strength(conn, a)?;
    let mut w = week::build(conn, date, &Over { plan: Some(draft.clone()), strength: lifts, ..Default::default() })?;
    if !allowed.is_empty() {
        let mine: Vec<usize> = (0..w.items.len()).filter(|k| w.items[*k].area == "cardio").collect();
        week::place(&mut w, &mine, &allowed);
        for k in mine {
            draft["sessions"][w.items[k].index]["weekdays"] = json!(w.items[k].days);
        }
    }
    let mut notes = Vec::new();
    if w.items.iter().any(|x| x.area == "strength") {
        notes.push("Pesistica e cardio possono stare nella stessa settimana.");
    }
    if goal == "distance" {
        notes.push("Il lungo cresce un po' alla volta, solo quando dici di sì. WellCraft non promette una data.");
    }
    if !strength_days.is_empty() {
        notes.push("Salvando, i giorni della pesistica si scrivono anche nella tua scheda.");
    }
    notes.push("Per orientarti: l'Organizzazione mondiale della sanità indica da 150 a 300 minuti moderati a settimana, o da 75 a 150 intensi, e la forza almeno 2 giorni. Anche meno è meglio di niente.");
    Ok(json!({ "plan": plans::clean(conn, &draft)?, "strength_days": strength_days, "week": week::describe(conn, &w, date)?, "notes": notes }))
}

fn sport_name(key: &str) -> &'static str {
    const NAMES: [(&str, &str); 7] = [("run", "Corsa"), ("walk", "Camminata"), ("cycle", "Bici"), ("swim", "Nuoto"), ("row", "Canottaggio"), ("elliptical", "Ellittica"), ("other", "Altro sport")];
    NAMES.iter().find(|x| x.0 == key).map_or("Cardio", |x| x.1)
}

// ---------- Mobilità ----------

struct Move {
    item: Value,
    zone: String,
    own: bool,
    secs: i64,
    sides: i64,
    /// Secondi già dati nella settimana, per lato.
    given: i64,
}

fn a_move(item: Value, own: bool) -> Move {
    let (secs, sides) = (item["seconds"].as_i64().unwrap_or(30), item["sides"].as_i64().unwrap_or(1));
    Move { zone: opt_s(&item, "zone").unwrap_or_default(), secs, sides, own, given: 0, item }
}

fn mobility(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let date = plans::date_of(a)?;
    let times = opt_i(a, "times").unwrap_or(2);
    if !(1..=7).contains(&times) {
        return Err(bad("Scegli da 1 a 7 volte a settimana."));
    }
    let minutes = opt_i(a, "minutes").unwrap_or(5);
    if !(3..=60).contains(&minutes) {
        return Err(CoreError::arg("minutes"));
    }
    let when = choice(a, "when", &["after", "apart", "any"], "any")?;
    let mut chosen: Vec<&'static str> = Vec::new();
    for z in a["zones"].as_array().into_iter().flatten() {
        let z = ZONES.iter().copied().find(|x| z == *x).ok_or_else(|| CoreError::arg("zones"))?;
        if !chosen.contains(&z) {
            chosen.push(z);
        }
    }

    // Gli esercizi propri, e quelli di una sequenza, entrano per primi.
    let mut own = Vec::new();
    if a["own"].as_array().is_some_and(|l| !l.is_empty()) {
        for x in a["own"].as_array().into_iter().flatten() {
            if !x["zone"].is_null() && !ZONES.iter().any(|z| x["zone"] == *z) {
                return Err(CoreError::arg("zone"));
            }
        }
        own.extend(plans::clean_items(&a["own"], |m| CoreError::new("invalid_argument", format!("I tuoi esercizi: {m}")))?);
    }
    if !a["routine"].is_null() {
        own.extend(plans::routine(conn, &a["routine"])?["items"].as_array().cloned().unwrap_or_default());
    }

    let (lifts, strength_days) = strength(conn, a)?;
    let around = week::build(conn, date, &Over { strength: lifts.clone(), off: Some("mobility"), ..Default::default() })?;
    // Senza zone scelte, chi usa molto le gambe comincia da lì. È un ordine di partenza.
    let legs = around.items.iter().any(|x| x.heavy || matches!(x.sport.as_deref(), Some("run" | "cycle"))) || a["sports"].as_array().into_iter().flatten().any(|x| x["sport"] == "run" || x["sport"] == "cycle");
    let mut zones = chosen.clone();
    if zones.is_empty() {
        if legs {
            zones.extend(["gambe", "fianchi", "polpacci"]);
        }
        zones.extend(ZONES.iter().filter(|z| !legs || !["gambe", "fianchi", "polpacci"].contains(z)));
    }

    // Quanti esercizi entrano nella settimana dando a ognuno circa un minuto per lato.
    let room = minutes * 60;
    let mut budget = room * times;
    let mut list: Vec<Move> = Vec::new();
    let mut too_long = Vec::new();
    for x in own {
        let m = a_move(x, true);
        if m.secs * m.sides > room {
            too_long.push(m.item["name"].clone());
            continue;
        }
        budget -= m.secs * m.sides * ((HOLD_WEEK + m.secs - 1) / m.secs);
        list.push(m);
    }
    let hold = ((HOLD_WEEK + times - 1) / times + 4) / 5 * 5;
    let hold = hold.clamp(20, 60);
    let all = dispatch(conn, "training.stretch.positions", &json!({}))?;
    let by_zone: Vec<Vec<&Value>> = zones.iter().map(|z| all.as_array().into_iter().flatten().filter(|p| p["zone"] == *z).collect()).collect();
    for turn in 0..by_zone.iter().map(Vec::len).max().unwrap_or(0) {
        for p in by_zone.iter().filter_map(|l| l.get(turn)) {
            let cost = HOLD_WEEK * p["sides"].as_i64().unwrap_or(1);
            if cost > budget || list.iter().any(|m| m.item["name"] == p["name"]) {
                continue;
            }
            budget -= cost;
            let mut item = (*p).clone();
            item["seconds"] = json!(hold);
            list.push(a_move(item, false));
        }
    }

    // Ogni posto va all'esercizio con meno secondi nella settimana; a parità i propri, poi l'ordine delle zone.
    let mut sessions = Vec::new();
    for n in 0..times {
        let (mut left, mut used) = (room, Vec::new());
        while let Some(k) = (0..list.len()).filter(|k| used.len() < 60 && !used.contains(k) && list[*k].secs * list[*k].sides <= left).min_by_key(|k| (list[*k].given, !list[*k].own, *k)) {
            used.push(k);
            left -= list[k].secs * list[k].sides;
            list[k].given += list[k].secs;
        }
        used.sort_by_key(|k| !list[*k].own);
        let items: Vec<Value> = used.iter().map(|k| list[*k].item.clone()).collect();
        if items.is_empty() {
            return Err(bad("Con questo tempo non entra nessun esercizio: scegli più minuti."));
        }
        let name = if times == 1 { "Mobilità".to_string() } else { format!("Mobilità {}", n + 1) };
        sessions.push(json!({ "name": name, "target_s": (room - left).max(60), "items": items, "weekdays": [] }));
    }
    let left_out: Vec<&str> = zones.iter().copied().filter(|z| !list.iter().any(|m| m.given > 0 && m.zone == *z)).collect();

    let mut draft = json!({ "area": "mobility", "name": format!("Mobilità, {times} a settimana"), "sessions": sessions,
        "answers": answers(a, &["times", "minutes", "strength_sessions", "strength_weekdays", "sports", "zones", "own", "routine", "when", "weekdays"]) });
    let mut w = week::build(conn, date, &Over { plan: Some(draft.clone()), strength: lifts, ..Default::default() })?;
    let mine: Vec<usize> = (0..w.items.len()).filter(|k| w.items[*k].area == "mobility").collect();
    let days = plans::days_of(&json!(plans::weekdays(&a["weekdays"])?));
    if !days.is_empty() {
        for (n, k) in mine.iter().enumerate() {
            w.items[*k].days = vec![days[n % days.len()]];
        }
    } else if around.items.iter().any(|x| !x.days.is_empty()) {
        week::place_mobility(&mut w, &mine, when);
    }
    for k in &mine {
        draft["sessions"][w.items[*k].index]["weekdays"] = json!(w.items[*k].days);
    }
    let mut notes = vec!["È un punto di partenza: volte e minuti si cambiano quando vuoi.".to_string()];
    if !left_out.is_empty() {
        notes.push(format!("Con questo tempo restano fuori: {}.", left_out.join(", ")));
    }
    for n in too_long.iter().filter_map(Value::as_str) {
        notes.push(format!("«{n}» dura più di una seduta: non è entrato."));
    }
    if !strength_days.is_empty() {
        notes.push("Salvando, i giorni della pesistica si scrivono anche nella tua scheda.".into());
    }
    Ok(json!({ "plan": plans::clean(conn, &draft)?, "strength_days": strength_days, "week": week::describe(conn, &w, date)?, "notes": notes, "left_out": left_out }))
}
