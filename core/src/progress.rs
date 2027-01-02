//! Il giorno in breve: quanto è stato fatto di ciò che era previsto, le voci in agenda, i fatti accanto al piano,
//! i record della settimana. Solo conteggi: nessun voto. Usato da `today.*` e da `training.records.week`.

use crate::store::rows;
use crate::{CoreError, CoreResult};
use chrono::{Datelike, Duration, Months, NaiveDate};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};

/// Quanti mesi indietro arriva il calendario di Oggi, e quanti giorni al massimo dà `today.days`.
const MONTHS_BACK: u32 = 3;
const MAX_DAYS: i64 = 92;

pub(crate) fn date(v: &str) -> CoreResult<NaiveDate> {
    NaiveDate::parse_from_str(v, "%Y-%m-%d").map_err(|_| CoreError::arg("date"))
}

pub(crate) fn monday(d: NaiveDate) -> NaiveDate {
    d - Duration::days(d.weekday().num_days_from_monday() as i64)
}

/// «2026-12-04T18:30:00» → giorno e ora («18:30»; null se l'ora non c'è).
fn split(at: &Value) -> (String, Value) {
    let at = at.as_str().unwrap_or_default();
    (at.get(..10).unwrap_or_default().to_string(), json!(at.get(11..16)))
}

/// Gli obiettivi di kcal, letti una volta sola: stessa regola di `nutrition::goal_for`.
struct Goals {
    from: Vec<(String, f64)>,
    weekday: BTreeMap<(String, i64), f64>,
}

impl Goals {
    fn load(conn: &Connection) -> CoreResult<Goals> {
        let from = rows(conn, "SELECT date_from, kcal FROM goals ORDER BY date_from", [])?.iter()
            .map(|g| (g["date_from"].as_str().unwrap_or_default().to_string(), g["kcal"].as_f64().unwrap_or(0.0))).collect();
        let weekday = rows(conn, "SELECT date_from, weekday, kcal FROM goal_days", [])?.iter()
            .map(|g| ((g["date_from"].as_str().unwrap_or_default().to_string(), g["weekday"].as_i64().unwrap_or(0)), g["kcal"].as_f64().unwrap_or(0.0))).collect();
        Ok(Goals { from, weekday })
    }
    /// Obiettivo del giorno `d`, secondo ciò che valeva il giorno `as_of`.
    fn on(&self, d: NaiveDate, as_of: &str) -> Option<f64> {
        let (from, kcal) = self.from.iter().rfind(|g| g.0.as_str() <= as_of)?;
        let kcal = self.weekday.get(&(from.clone(), d.weekday().number_from_monday() as i64)).unwrap_or(kcal);
        (*kcal > 0.0).then_some(*kcal)
    }
}

/// Vero se Psiche conta nel completamento: la sezione è visibile, sta fra i moduli di Oggi e chi legge può vederla.
/// Con Psiche chiusa all'IA il server MCP mette al posto della tabella una copia temporanea vuota: contarla direbbe
/// «da fare» anche a check-in fatto, quindi la voce non c'è proprio.
fn mind_counts(conn: &Connection) -> CoreResult<bool> {
    Ok(conn.query_row("SELECT EXISTS(SELECT 1 FROM today_modules WHERE module = 'mind' AND visible = 1)
        AND NOT EXISTS(SELECT 1 FROM settings WHERE key = 'areas.mind' AND value IN ('false', '0'))
        AND NOT EXISTS(SELECT 1 FROM temp.sqlite_master WHERE name = 'mind_checkins')", [], |r| r.get(0))?)
}

/// Il giorno vero: quello che dice l'app, altrimenti l'orologio.
pub(crate) fn real_day(a: &Value) -> CoreResult<NaiveDate> {
    a["today"].as_str().map_or_else(|| Ok(chrono::Local::now().date_naive()), date)
}

/// I giorni da `from` a `to`, con le stesse regole per tutti. Una sola lettura dell'archivio, qualunque sia il numero di giorni.
/// `today` è il giorno da cui si guarda: quelli dopo sono `future` e non hanno completamento.
/// `real` è il giorno vero: solo lì un check-in di Psiche che manca conta come da fare (`today` può essere un'altra data).
/// → [{ date, future, completion, goal_current, agenda }]
pub(crate) fn days(conn: &Connection, from: NaiveDate, to: NaiveDate, today: NaiveDate, real: NaiveDate) -> CoreResult<Vec<Value>> {
    let (f, t, now) = (from.to_string(), to.to_string(), today.to_string());
    let mut agenda: BTreeMap<String, Vec<Value>> = BTreeMap::new();
    let mut add = |day: String, v: Value| agenda.entry(day).or_default().push(v);

    // Nutrizione: le kcal si arrotondano voce per voce e conta solo lo stato `eaten`, come in
    // `nutrition.diary.day`. Un pasto solo previsto resta in agenda come previsto; un pasto chiuso in
    // altro modo (saltato, condiviso, buttato, avanzato) non è né fatto né da fare e non compare.
    let mut eaten: BTreeMap<String, f64> = BTreeMap::new();
    let meals = rows(conn, "SELECT date, meal, MIN(time) AS time,
            SUM(CASE WHEN status IN ('eaten','planned') THEN kcal ELSE 0 END) AS kcal,
            SUM(CASE WHEN status = 'eaten' THEN kcal ELSE 0 END) AS eaten,
            SUM(status = 'planned') AS n_planned, SUM(status = 'eaten') AS n_eaten, COUNT(*) AS n FROM (
            SELECT d.date, d.meal, d.time, ROUND(f.kcal * d.grams / 100.0) AS kcal,
                   CASE WHEN d.status = 'eaten' AND d.planned = 1 THEN 'planned' ELSE d.status END AS status
                   FROM diary d JOIN foods f ON f.id = d.food_id WHERE d.date BETWEEN ?1 AND ?2
            UNION ALL SELECT date, meal, time, kcal, status FROM quick_entries WHERE date BETWEEN ?1 AND ?2)
        GROUP BY date, meal", (&f, &t))?;
    for m in meals {
        let day = m["date"].as_str().unwrap_or_default().to_string();
        let planned = m["n_planned"] == m["n"];
        if m["n_eaten"].as_i64().unwrap_or(0) > 0 {
            *eaten.entry(day.clone()).or_default() += m["eaten"].as_f64().unwrap_or(0.0);
        }
        if !planned && m["n_eaten"].as_i64().unwrap_or(0) == 0 {
            continue;
        }
        add(
            day,
            json!({ "kind": "meal", "area": "nutrition", "time": m["time"], "title": m["meal"], "kcal": m["kcal"], "state": if planned { "planned" } else { "done" } }),
        );
    }

    // Il totale importato di un giorno senza pasti vale come mangiato; in agenda non diventa un pasto.
    for (d, x) in crate::totals::days_that_count(conn, &f, &t)? {
        eaten.insert(d, x["kcal"].as_f64().unwrap_or(0.0));
    }

    // Allenamento: si parte dal lunedì, perché la seduta prevista dipende da ciò che si è già fatto nella settimana.
    let (mut moved, mut strength): (BTreeMap<String, i64>, BTreeMap<String, i64>) = Default::default();
    let mut active = Value::Null;
    for w in rows(conn, "SELECT id, name, kind, status, started_at, duration_s, distance_m FROM workouts WHERE substr(started_at,1,10) BETWEEN ?1 AND ?2 ORDER BY started_at", (monday(from).to_string(), &t))? {
        let (day, time) = split(&w["started_at"]);
        let done = w["status"] == "done";
        if done && w["kind"] != "stretch" {
            *moved.entry(day.clone()).or_default() += 1;
        }
        if done && w["kind"] == "strength" {
            *strength.entry(day.clone()).or_default() += 1;
        }
        if day.as_str() < f.as_str() {
            continue;
        }
        let entry = json!({ "kind": "workout", "area": "training", "id": w["id"], "time": time, "title": w["name"], "duration_s": w["duration_s"], "state": if done { "done" } else { "active" } });
        if done {
            add(day, entry);
        } else if day == now && (w["status"] == "active" || w["status"] == "paused") {
            active = entry.clone();
            add(day, entry);
        }
    }
    let planned: Option<i64> = conn.query_row("SELECT days_per_week FROM programs WHERE active = 1", [], |r| r.get(0)).ok().flatten();
    // Prevista solo se le sedute rimaste nella settimana sono almeno quante i giorni rimasti, questo compreso.
    let due = |d: NaiveDate| {
        let start = monday(d);
        let made: i64 = strength.range(start.to_string()..d.to_string()).map(|x| x.1).sum();
        let left = planned.unwrap_or(0) - made;
        left > 0 && left >= 7 - (d - start).num_days()
    };

    // Salute: visite e scadenze del giorno. Una scadenza «solo mese» non cade in un giorno preciso.
    let mut health: BTreeMap<String, (i64, i64)> = BTreeMap::new();
    // Versione pubblica (feature `store`): niente visite né scadenze in agenda, completamento e riepiloghi.
    if !cfg!(feature = "store") {
        for a in rows(conn, "SELECT id, title, place, starts_at, status FROM appointments WHERE status != 'cancelled' AND substr(starts_at,1,10) BETWEEN ?1 AND ?2", (&f, &t))? {
            let (day, time) = split(&a["starts_at"]);
            let done = a["status"] == "done";
            let h = health.entry(day.clone()).or_default();
            *h = (h.0 + done as i64, h.1 + 1);
            add(day, json!({ "kind": "appointment", "area": "health", "id": a["id"], "time": time, "title": a["title"], "place": a["place"], "state": if done { "done" } else { "planned" } }));
        }
        for d in rows(conn, "SELECT id, title, due, done_at FROM deadlines WHERE due BETWEEN ?1 AND ?2 AND COALESCE(precision, '') != 'month'", (&f, &t))? {
            let day = d["due"].as_str().unwrap_or_default().to_string();
            let done = !d["done_at"].is_null();
            let h = health.entry(day.clone()).or_default();
            *h = (h.0 + done as i64, h.1 + 1);
            add(day, json!({ "kind": "deadline", "area": "health", "id": d["id"], "time": null, "title": d["title"], "state": if done { "done" } else { "planned" } }));
        }
    }

    // Psiche: il check-in c'è o non c'è. Si leggono solo le date, mai i valori.
    let checkins: Option<BTreeSet<String>> = if mind_counts(conn)? {
        let list = rows(conn, "SELECT date FROM mind_checkins WHERE date BETWEEN ?1 AND ?2", (&f, &t))?;
        Some(list.iter().filter_map(|r| r["date"].as_str().map(str::to_string)).collect())
    } else {
        None
    };

    let goals = Goals::load(conn)?;
    let mut out = Vec::new();
    let mut d = from;
    while d <= to {
        let day = d.to_string();
        let future = d > today;
        let mut list = agenda.remove(&day).unwrap_or_default();
        let trained = moved.get(&day).copied().unwrap_or(0) > 0;
        let expected = !trained && !future && due(d);
        if d == today && expected && active.is_null() {
            let name = crate::training::next_name(conn)?;
            if !name.is_null() {
                list.push(json!({ "kind": "session", "area": "training", "time": null, "title": name, "state": "planned" }));
            }
        }
        list.sort_by(|x, y| x["time"].as_str().unwrap_or("99").cmp(y["time"].as_str().unwrap_or("99")));

        let kcal = eaten.get(&day).copied().unwrap_or(0.0);
        let own = goals.on(d, &day);
        // Quel giorno un obiettivo non c'era: vale quello di adesso, e si dice. Senza voci registrate il giorno non conta.
        let goal = own.or_else(|| if kcal > 0.0 && d < today { goals.on(d, &now) } else { None });
        let goal_current = own.is_none() && goal.is_some();

        let mut items = Vec::new();
        let (mut sum, mut count) = (0.0, 0);
        if trained || expected {
            items.push(json!({ "area": "training", "done": trained as i64, "total": 1, "value": trained as i64 as f64 }));
            sum += trained as i64 as f64;
            count += 1;
        }
        if let Some(g) = goal {
            let v = (kcal / g).clamp(0.0, 1.0);
            items.push(json!({ "area": "nutrition", "done": kcal, "total": g, "value": v }));
            sum += v;
            count += 1;
        }
        if let Some((done, total)) = health.get(&day) {
            items.push(json!({ "area": "health", "done": done, "total": total, "value": *done as f64 / *total as f64 }));
            sum += *done as f64;
            count += total;
        }
        // Un giorno passato senza check-in resta com'era: non diventa incompleto dopo.
        if let Some(done) = checkins.as_ref().map(|l| l.contains(&day)).filter(|done| *done || d == real) {
            items.push(json!({ "area": "mind", "done": done as i64, "total": 1, "value": done as i64 as f64 }));
            sum += done as i64 as f64;
            count += 1;
        }
        let completion = if future { Value::Null } else {
            json!({ "value": (count > 0).then(|| sum / count as f64), "count": count, "items": items })
        };
        out.push(json!({ "date": day, "future": future, "completion": completion, "goal_current": goal_current && !future, "kcal": kcal, "agenda": list }));
        d += Duration::days(1);
    }
    Ok(out)
}

/// Conteggi di un elenco di giorni: sedute (senza lo stretching), giorni con il diario e media delle kcal, visite e scadenze fatte.
fn summary(days: &[Value]) -> Value {
    let all = || days.iter().filter(|d| d["future"] != true);
    let logged: Vec<f64> = all().filter_map(|d| d["kcal"].as_f64()).filter(|k| *k > 0.0).collect();
    let count = |kind: &str| all().flat_map(|d| d["agenda"].as_array().into_iter().flatten()).filter(|e| e["kind"] == kind && e["state"] == "done").count();
    let avg = (!logged.is_empty()).then(|| (logged.iter().sum::<f64>() / logged.len() as f64).round());
    json!({ "workouts": count("workout"), "logged_days": logged.len(), "average_kcal": avg, "appointments": count("appointment"), "deadlines": count("deadline") })
}

/// Gli ultimi `n` giorni fino a `today`: { from, to, days, summary }.
pub(crate) fn last(conn: &Connection, today: &str, n: i64, real: NaiveDate) -> CoreResult<Value> {
    let to = date(today)?;
    if !(1..=MAX_DAYS).contains(&n) {
        return Err(CoreError::new("invalid_argument", format!("I giorni vanno da 1 a {MAX_DAYS}.")));
    }
    let from = to - Duration::days(n - 1);
    let list = days(conn, from, to, to, real)?;
    Ok(json!({ "from": from.to_string(), "to": to.to_string(), "summary": summary(&list), "days": list }))
}

/// Un mese intero, al massimo tre indietro: { month, from, to, previous, next, days, summary }.
pub(crate) fn month(conn: &Connection, today: &str, month: Option<&str>, real: NaiveDate) -> CoreResult<Value> {
    let now = date(today)?;
    let this = now.with_day(1).ok_or_else(|| CoreError::arg("date"))?;
    let first = match month {
        Some(m) => NaiveDate::parse_from_str(&format!("{m}-01"), "%Y-%m-%d").map_err(|_| CoreError::arg("month"))?,
        None => this,
    };
    let oldest = this - Months::new(MONTHS_BACK);
    if first < oldest || first > this {
        return Err(CoreError::new("invalid_argument", format!("Il calendario va da {MONTHS_BACK} mesi fa al mese in corso.")));
    }
    let last = first + Months::new(1) - Duration::days(1);
    let list = days(conn, first, last, now, real)?;
    let name = |d: NaiveDate| d.format("%Y-%m").to_string();
    Ok(json!({ "month": name(first), "from": first.to_string(), "to": last.to_string(),
        "previous": (first > oldest).then(|| name(first - Months::new(1))), "next": (first < this).then(|| name(first + Months::new(1))),
        "goal_current": list.iter().any(|d| d["goal_current"] == true), "summary": summary(&list), "days": list }))
}

/// Ciò che si è registrato accanto a ciò che si era scelto: al massimo tre voci, solo dove un piano c'è.
/// [{ key: sessions|kcal|weight, area, done, planned, days? }]
pub(crate) fn facts(conn: &Connection, today: NaiveDate) -> CoreResult<Vec<Value>> {
    let day = today.to_string();
    let mut out = Vec::new();
    let week = crate::training::week_totals(conn, &day)?;
    if let Some(n) = week["planned"].as_i64().filter(|n| *n > 0) {
        out.push(json!({ "key": "sessions", "area": "training", "done": week["strength_sessions"], "planned": n }));
    }
    // I sette giorni finiti prima di oggi, solo quelli con il diario: la giornata in corso abbasserebbe la media.
    let (from, to) = (today - Duration::days(7), today - Duration::days(1));
    let eaten = crate::nutrition_b::totals_between(conn, &from.to_string(), &to.to_string())?;
    let goals = Goals::load(conn)?;
    let pairs: Vec<(f64, f64)> = eaten.iter().filter_map(|(d, v)| Some((v[0], goals.on(date(d).ok()?, d)?))).filter(|p| p.0 > 0.0).collect();
    if !pairs.is_empty() {
        let n = pairs.len() as f64;
        out.push(json!({ "key": "kcal", "area": "nutrition", "done": (pairs.iter().map(|p| p.0).sum::<f64>() / n).round(),
            "planned": (pairs.iter().map(|p| p.1).sum::<f64>() / n).round(), "days": pairs.len() }));
    }
    let goal = rows(conn, "SELECT target_kg FROM weight_goals WHERE ended_on IS NULL AND start_date <= ?1 ORDER BY start_date DESC, id DESC LIMIT 1", [&day])?;
    let weight = rows(conn, "SELECT CASE WHEN unit = 'lb' THEN value * 0.45359237 ELSE value END AS value, date FROM body_metrics WHERE kind = 'weight' AND date <= ?1 ORDER BY date DESC, id DESC LIMIT 1", [&day])?;
    if let (Some(g), Some(w)) = (goal.first(), weight.first()) {
        out.push(json!({ "key": "weight", "area": "health", "done": w["value"], "planned": g["target_kg"], "date": w["date"] }));
    }
    Ok(out)
}

/// Scadenze da fare: prima quelle passate. «Solo mese» è passata quando è finito il mese.
/// → { overdue: n, items: [{ id, title, due, precision, overdue }] (al massimo quattro) }
pub(crate) fn deadlines(conn: &Connection, today: &str) -> CoreResult<Value> {
    if cfg!(feature = "store") {
        return Ok(json!({ "overdue": 0, "items": [] }));
    }
    let mut list = rows(conn, "SELECT id, title, due, precision FROM deadlines WHERE done_at IS NULL AND due != '' ORDER BY due", [])?;
    for d in &mut list {
        let due = d["due"].as_str().unwrap_or_default();
        let n = if d["precision"] == "month" { 7 } else { 10 };
        d["overdue"] = json!(due.get(..n) < today.get(..n));
    }
    let overdue = list.iter().filter(|d| d["overdue"] == true).count();
    list.sort_by_key(|d| d["overdue"] != true);
    list.truncate(4);
    Ok(json!({ "overdue": overdue, "items": list }))
}

/// Record della settimana (lunedì–domenica) di { date }: il massimale stimato migliore, quando supera tutti quelli di prima.
/// La stessa regola di `training.workout.finish`. → { from, to, records: [{ exercise_id, name, estimated_1rm, previous, load_kg, reps, date, workout_id }] }
pub(crate) fn week_records(conn: &Connection, day: &str) -> CoreResult<Value> {
    let from = monday(date(day)?);
    let to = from + Duration::days(6);
    let (f, t) = (from.to_string(), to.to_string());
    // Epley, come `calc::estimated_1rm`. Con MAX, SQLite prende le altre colonne dalla riga del massimo.
    let records = rows(conn, "WITH done AS (
            SELECT s.exercise_id, s.load_kg, s.reps, s.workout_id, substr(w.started_at,1,10) AS date,
                   CASE WHEN s.reps <= 1 THEN s.load_kg ELSE s.load_kg * (1 + s.reps / 30.0) END AS e1rm
            FROM workout_sets s JOIN workouts w ON w.id = s.workout_id
            WHERE w.status = 'done' AND s.done = 1 AND s.set_type != 'warmup' AND s.load_kg > 0 AND s.reps > 0 AND substr(w.started_at,1,10) <= ?2),
          week AS (SELECT exercise_id, MAX(e1rm) AS best, load_kg, reps, workout_id, date FROM done WHERE date >= ?1 GROUP BY exercise_id),
          before AS (SELECT exercise_id, MAX(e1rm) AS best FROM done WHERE date < ?1 AND exercise_id IN (SELECT exercise_id FROM week) GROUP BY exercise_id)
        SELECT k.exercise_id, e.name, k.best AS estimated_1rm, b.best AS previous, k.load_kg, k.reps, k.date, k.workout_id
        FROM week k JOIN before b ON b.exercise_id = k.exercise_id JOIN exercises e ON e.id = k.exercise_id
        WHERE k.best > b.best + 1e-9
          -- Un carico più alto dichiarato da una fonte importata resta da superare: non è un record nuovo.
          AND k.load_kg > COALESCE((SELECT MAX(t.max_kg) FROM exercise_totals t WHERE t.exercise_id = k.exercise_id AND t.date < k.date), 0)
        ORDER BY k.date, e.name", (&f, &t))?;
    Ok(json!({ "from": f, "to": t, "records": records }))
}

#[cfg(test)]
mod tests {
    use crate::{dispatch, store};
    use rusqlite::Connection;
    use serde_json::{json, Value};

    fn run(c: &Connection, cmd: &str, a: Value) -> Value {
        dispatch(c, cmd, &a).unwrap_or_else(|e| panic!("{cmd}: {e:?}"))
    }
    fn demo() -> Connection {
        let c = store::open(":memory:").unwrap();
        run(&c, "system.load_demo", json!({}));
        c
    }
    fn completion(c: &Connection, date: &str) -> Value {
        run(c, "today.day", json!({ "date": date }))["completion"].clone()
    }
    fn item(v: &Value, area: &str) -> Value {
        v["items"].as_array().unwrap().iter().find(|x| x["area"] == area).cloned().unwrap_or(Value::Null)
    }

    #[test]
    fn empty_archive_has_no_ring() {
        let c = store::open(":memory:").unwrap();
        let d = run(&c, "today.day", json!({ "date": "2026-12-04" }));
        assert!(d["completion"]["value"].is_null());
        assert_eq!((d["completion"]["count"].clone(), d["agenda"].clone(), d["progress"].clone()), (json!(0), json!([]), json!([])));
        assert_eq!(d["deadlines"], json!({ "overdue": 0, "items": [] }));
    }

    #[test]
    fn friday_of_the_design() {
        // Venerdì 4 dicembre: quattro sedute previste, tre fatte, una rimasta con tre giorni davanti → oggi non è prevista.
        let c = demo();
        let v = completion(&c, "2026-12-04");
        assert!(item(&v, "training").is_null());
        assert_eq!(v["count"], 1);
        assert_eq!(v["value"], 1320.0 / 2200.0);
        assert_eq!(item(&v, "nutrition"), json!({ "area": "nutrition", "done": 1320.0, "total": 2200.0, "value": 0.6 }));
        let a = run(&c, "today.day", json!({ "date": "2026-12-04" }))["agenda"].clone();
        let words: Vec<(&str, &str)> = a.as_array().unwrap().iter().map(|e| (e["title"].as_str().unwrap(), e["state"].as_str().unwrap())).collect();
        assert_eq!(words, [("Colazione", "done"), ("Pranzo", "done"), ("Cena", "planned")]);
    }

    #[test]
    fn session_is_expected_only_when_days_run_out() {
        let c = demo();
        assert!(item(&completion(&c, "2026-12-05"), "training").is_null());
        // Domenica: una seduta rimasta, un giorno rimasto.
        assert_eq!(item(&completion(&c, "2026-12-06"), "training")["done"], 0);
        let a = run(&c, "today.day", json!({ "date": "2026-12-06" }))["agenda"].clone();
        assert_eq!((a[0]["kind"].clone(), a[0]["title"].clone(), a[0]["state"].clone()), (json!("session"), json!("Spinta A"), json!("planned")));
        // Fatta, resta nel conto e smette di essere prevista.
        c.execute("INSERT INTO workouts (name, kind, started_at, status, duration_s) VALUES ('Spinta A','strength','2026-12-06T10:00:00','done',3000)", []).unwrap();
        let v = completion(&c, "2026-12-06");
        assert_eq!((item(&v, "training")["done"].clone(), item(&v, "training")["total"].clone()), (json!(1), json!(1)));
        let a = run(&c, "today.day", json!({ "date": "2026-12-06" }))["agenda"].clone();
        assert!(a.as_array().unwrap().iter().all(|e| e["kind"] != "session"));
        // Lunedì con quattro sedute su sette giorni: no. Senza programma: mai.
        assert!(item(&completion(&c, "2026-12-07"), "training").is_null());
        c.execute("UPDATE programs SET days_per_week = 7", []).unwrap();
        assert_eq!(item(&completion(&c, "2026-12-07"), "training")["done"], 0);
        c.execute("UPDATE programs SET active = 0", []).unwrap();
        assert!(item(&completion(&c, "2026-12-07"), "training").is_null());
    }

    #[test]
    fn stretching_is_not_a_session_and_a_started_one_is_not_done() {
        let c = demo();
        c.execute("INSERT INTO workouts (name, kind, started_at, status) VALUES ('Schiena','stretch','2026-12-05T08:00:00','done')", []).unwrap();
        assert!(item(&completion(&c, "2026-12-05"), "training").is_null());
        c.execute("INSERT INTO workouts (name, kind, started_at, status) VALUES ('Spinta A','strength','2026-12-06T10:00:00','active')", []).unwrap();
        assert_eq!(item(&completion(&c, "2026-12-06"), "training")["done"], 0);
        let a = run(&c, "today.day", json!({ "date": "2026-12-06" }))["agenda"].clone();
        let t: Vec<&Value> = a.as_array().unwrap().iter().filter(|e| e["area"] == "training").collect();
        assert_eq!((t.len(), t[0]["state"].as_str()), (1, Some("active")));
    }

    #[test]
    fn calories_are_capped_and_need_a_goal() {
        let c = demo();
        c.execute("UPDATE goals SET kcal = 1000", []).unwrap();
        assert_eq!(completion(&c, "2026-12-04")["value"], 1.0);
        c.execute("UPDATE goals SET kcal = 0", []).unwrap();
        assert!(completion(&c, "2026-12-04")["value"].is_null());
        c.execute("DELETE FROM goals", []).unwrap();
        assert!(completion(&c, "2026-12-04")["value"].is_null());
    }

    #[cfg(not(feature = "store"))]
    #[test]
    fn health_counts_visits_and_deadlines_of_the_day() {
        let c = demo();
        let h = |c: &Connection| item(&completion(c, "2026-12-10"), "health");
        assert_eq!((h(&c)["done"].clone(), h(&c)["total"].clone()), (json!(0), json!(1)));
        c.execute_batch("INSERT INTO deadlines (id, title, kind, due, done_at) VALUES (90,'Ricetta inventata','Altro','2026-12-10','2026-12-09');
            INSERT INTO deadlines (title, kind, due, precision) VALUES ('Solo mese','Altro','2026-12-10','month');
            INSERT INTO appointments (title, starts_at, status) VALUES ('Annullata','2026-12-10T09:00:00','cancelled');").unwrap();
        assert_eq!((h(&c)["done"].clone(), h(&c)["total"].clone()), (json!(1), json!(2)));
        c.execute("UPDATE appointments SET status = 'done' WHERE id = 1", []).unwrap();
        assert_eq!(h(&c)["value"], 1.0);
        // Giovedì senza sedute in settimana: quattro rimaste, quattro giorni → prevista. Due voci di salute fatte su quattro.
        assert_eq!((completion(&c, "2026-12-10")["count"].clone(), completion(&c, "2026-12-10")["value"].clone()), (json!(4), json!(0.5)));
    }

    /// Il check-in di Psiche conta nel giorno in corso (fatto o no). Nei giorni passati conta solo se c'è. Mai i valori.
    #[test]
    fn the_checkin_counts_today_and_never_worsens_the_past() {   // anche nella versione pubblica, che ha il Diario
        let c = demo();
        c.execute("DELETE FROM mind_checkins", []).unwrap();
        let day = |date: &str| run(&c, "today.day", json!({ "date": date, "today": "2026-12-04" }))["completion"].clone();
        let before = day("2026-12-04");
        assert!(item(&before, "mind").is_null(), "Diario non è in Oggi: non conta");
        run(&c, "today.modules.set", json!({ "modules": [{ "module": "mind", "visible": true }] }));
        let v = day("2026-12-04");
        assert_eq!(item(&v, "mind"), json!({ "area": "mind", "done": 0, "total": 1, "value": 0.0 }));
        assert_eq!((v["count"].clone(), v["value"].clone()), (json!(2), json!(0.3)));
        // Ieri senza check-in resta com'era, letto in tutti i modi.
        let past = |cmd: &str, a: Value| run(&c, cmd, a)["days"].as_array().unwrap().iter().filter(|d| d["date"].as_str() < Some("2026-12-04")).filter(|d| !item(&d["completion"], "mind").is_null()).count();
        assert!(item(&day("2026-12-03"), "mind").is_null());
        assert_eq!(past("today.month", json!({ "date": "2026-12-04", "today": "2026-12-04" })), 0);
        // La settimana di Desk si chiede fino a domenica: la domenica non è oggi, né quella prima né quella dopo.
        let sunday = |date: &str| run(&c, "today.days", json!({ "date": date, "days": 7, "today": "2026-12-04" }))["days"][6]["completion"].clone();
        assert!(item(&sunday("2026-11-29"), "mind").is_null() && item(&sunday("2026-12-06"), "mind").is_null());
        c.execute("INSERT INTO mind_checkins (date, stress, energy, mood, sleep, mental_load, created_at, updated_at) VALUES ('2026-12-04',5,1,1,1,5,'x','x'), ('2026-12-02',1,5,5,5,1,'x','x')", []).unwrap();
        // Fatto è fatto: valori opposti, stesso conto.
        for date in ["2026-12-04", "2026-12-02"] {
            assert_eq!(item(&day(date), "mind"), json!({ "area": "mind", "done": 1, "total": 1, "value": 1.0 }), "{date}");
        }
        assert_eq!(past("today.month", json!({ "date": "2026-12-04", "today": "2026-12-04" })), 1);
        // Area nascosta in Aspetto: non conta.
        run(&c, "settings.set", json!({ "key": "areas.mind", "value": "false" }));
        assert_eq!(day("2026-12-04"), before);
    }

    #[test]
    fn month_and_day_agree() {
        let c = demo();
        c.execute("INSERT INTO quick_entries (date, meal, kcal) VALUES ('2026-12-04','Spuntino',150.4)", []).unwrap();
        let m = run(&c, "today.month", json!({ "date": "2026-12-10" }));
        assert_eq!((m["days"].as_array().unwrap().len(), m["month"].as_str(), m["next"].clone()), (31, Some("2026-12"), Value::Null));
        for d in m["days"].as_array().unwrap() {
            let day = run(&c, "today.day", json!({ "date": d["date"] }));
            if d["future"] == true {
                assert!(d["completion"].is_null());
                continue;
            }
            assert_eq!(d["completion"], day["completion"], "{}", d["date"]);
            let n = run(&c, "nutrition.diary.day", json!({ "date": d["date"] }));
            assert!((d["kcal"].as_f64().unwrap() - n["totals"]["kcal"].as_f64().unwrap()).abs() < 1e-6, "{}", d["date"]);
        }
        assert_eq!(m["summary"]["workouts"], 3);
        let l = run(&c, "today.days", json!({ "date": "2026-12-10" }));
        assert_eq!((l["days"].as_array().unwrap().len(), l["from"].as_str()), (30, Some("2026-11-11")));
        assert!(dispatch(&c, "today.days", &json!({ "date": "2026-12-10", "days": 93 })).is_err());
    }

    #[test]
    fn month_stops_three_months_back_and_declares_the_goal() {
        let c = demo();
        c.execute("INSERT INTO quick_entries (date, meal, kcal) VALUES ('2026-10-20','Pranzo',1100)", []).unwrap();
        let m = run(&c, "today.month", json!({ "date": "2026-12-10", "month": "2026-10" }));
        assert_eq!((m["previous"].as_str(), m["next"].as_str(), m["goal_current"].clone()), (Some("2026-09"), Some("2026-11"), json!(true)));
        let d = &m["days"][19];
        assert_eq!((d["goal_current"].clone(), d["completion"]["value"].clone()), (json!(true), json!(0.5)));
        // Un giorno senza obiettivo e senza diario non ha anello.
        assert!(m["days"][20]["completion"]["value"].is_null());
        let sept = run(&c, "today.month", json!({ "date": "2026-12-31", "month": "2026-09" }));
        assert_eq!((sept["previous"].clone(), sept["goal_current"].clone()), (Value::Null, json!(false)));
        for bad in ["2026-08", "2027-01", "dicembre"] {
            assert!(dispatch(&c, "today.month", &json!({ "date": "2026-12-10", "month": bad })).is_err(), "{bad}");
        }
    }

    #[test]
    fn goals_follow_the_weekday() {
        let c = demo();
        c.execute("INSERT INTO goal_days (date_from, weekday, kcal, protein, carbs, fat) VALUES ('2026-11-01', 5, 2640, 1, 1, 1)", []).unwrap();
        assert_eq!(completion(&c, "2026-12-04")["value"], 0.5);
        assert_eq!(item(&completion(&c, "2026-12-05"), "nutrition")["total"], 2200.0);
    }

    #[test]
    fn facts_sit_next_to_the_plan() {
        let c = demo();
        run(&c, "nutrition.weight_goals.save", json!({ "date": "2026-12-01", "start_kg": 80, "target_kg": 76 }));
        let p = run(&c, "today.day", json!({ "date": "2026-12-04" }))["progress"].clone();
        let keys: Vec<&str> = p.as_array().unwrap().iter().map(|x| x["key"].as_str().unwrap()).collect();
        assert!(keys.len() <= 3 && keys.contains(&"sessions") && keys.contains(&"weight"), "{p}");
        assert_eq!((p[0]["done"].clone(), p[0]["planned"].clone()), (json!(3), json!(4)));
        let k = p.as_array().unwrap().iter().find(|x| x["key"] == "weight").unwrap();
        assert_eq!((k["done"].clone(), k["planned"].clone()), (json!(78.0), json!(76.0)));
    }

    #[cfg(not(feature = "store"))]
    #[test]
    fn deadlines_put_the_overdue_first() {
        let c = demo();
        c.execute_batch("INSERT INTO deadlines (title, kind, due) VALUES ('Passata','Altro','2026-12-01');
            INSERT INTO deadlines (title, kind, due, precision) VALUES ('Nel mese','Altro','2026-12-01','month');").unwrap();
        let d = run(&c, "today.day", json!({ "date": "2026-12-04" }))["deadlines"].clone();
        assert_eq!((d["overdue"].clone(), d["items"][0]["title"].clone(), d["items"][1]["title"].clone()), (json!(1), json!("Passata"), json!("Nel mese")));
        assert_eq!(d["items"][1]["overdue"], false);
    }

    #[test]
    fn records_need_something_to_beat() {
        let c = demo();
        // La settimana del 30 novembre è la prima con serie registrate: niente da superare.
        assert_eq!(run(&c, "training.records.week", json!({ "date": "2026-12-04" }))["records"], json!([]));
        c.execute_batch("INSERT INTO workouts (id, name, kind, started_at, status) VALUES (90,'Spinta A','strength','2026-12-08T18:00:00','done');
            INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, load_kg, reps, done) VALUES (90,1,1,1,62.5,8,1),(90,1,1,2,65,8,1),(90,2,2,1,24,9,1),(90,5,3,1,100,1,0);").unwrap();
        let r = run(&c, "training.records.week", json!({ "date": "2026-12-10" }));
        let list = r["records"].as_array().unwrap();
        assert_eq!((r["from"].as_str(), list.len()), (Some("2026-12-07"), 1), "pari al precedente o non fatta: non è un record");
        assert_eq!((list[0]["name"].as_str(), list[0]["load_kg"].as_f64(), list[0]["date"].as_str()), (Some("Panca piana"), Some(65.0), Some("2026-12-08")));
        assert!((list[0]["estimated_1rm"].as_f64().unwrap() - crate::calc::estimated_1rm(65.0, 8)).abs() < 1e-9);
        assert!((list[0]["previous"].as_f64().unwrap() - crate::calc::estimated_1rm(62.5, 8)).abs() < 1e-9);
    }

    /// Tempi con tre anni di dati inventati: `cargo test --release reading_times -- --ignored --nocapture`.
    #[test]
    #[ignore]
    fn reading_times() {
        let c = demo();
        c.execute_batch("WITH RECURSIVE g(n) AS (SELECT 0 UNION ALL SELECT n + 1 FROM g WHERE n < 1094)
              INSERT INTO workouts (id, name, kind, started_at, status, duration_s) SELECT 1000 + n, 'Spinta A', 'strength', date('2026-12-10', '-' || n || ' days') || 'T18:00:00', 'done', 3000 FROM g WHERE n % 2 = 0;
            WITH RECURSIVE g(n) AS (SELECT 0 UNION ALL SELECT n + 1 FROM g WHERE n < 19)
              INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, load_kg, reps, done) SELECT w.id, 1 + g.n % 6, g.n, 1, 50 + w.id % 20, 8, 1 FROM workouts w, g WHERE w.id >= 1000;
            WITH RECURSIVE g(n) AS (SELECT 0 UNION ALL SELECT n + 1 FROM g WHERE n < 13000)
              INSERT INTO diary (date, meal, time, food_id, grams, planned) SELECT date('2026-12-10', '-' || (n / 12) || ' days'), 'Pranzo', '13:00', 1 + n % 10, 100, 0 FROM g;").unwrap();
        for (cmd, a) in [("today.day", json!({ "date": "2026-12-10", "now": "17:12" })), ("today.month", json!({ "date": "2026-12-10" })), ("training.records.week", json!({ "date": "2026-12-10" })),
            ("training.dashboard.get", json!({ "date": "2026-12-10" })), ("nutrition.dashboard.get", json!({ "date": "2026-12-10" }))] {
            let t = std::time::Instant::now();
            for _ in 0..10 {
                run(&c, cmd, a.clone());
            }
            println!("{cmd}: {:.2} ms", t.elapsed().as_secs_f64() * 100.0);
        }
    }
}
