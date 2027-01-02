//! Nutrizione, seconda parte: cruscotto, programma per giorno della settimana, obiettivi di peso, controllo settimanale,
//! testo libero → alimenti. Le tabelle e le migrazioni stanno in `nutrition.rs`.
//! Calorie e macro si possono calcolare, suggerire e impostare. Fuori resta solo la cura di malattie.

use crate::nutrition::{adaptive, check_date, check_meal, finish, goal_for, habits, is_preview, log_text, pref, r1, set_pref, touched, weight_trend};
use crate::store::{begin, f, i, opt_f, opt_i, opt_s, row, rows, s};
use crate::{calc, CoreError, CoreResult};
use chrono::{Datelike, Duration, NaiveDate};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::BTreeMap;

const MACROS: [&str; 4] = ["kcal", "protein", "carbs", "fat"];
/// Giorni del bilancio energetico.
const BALANCE_DAYS: i64 = 30;

pub(crate) fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        // Tutto il cruscotto in una lettura: { date } → { week, balance, expenditure, trend, habits, measures, steps }
        "dashboard.get" => dashboard(conn, check_date(s(a, "date")?)?),
        // Ordine e visibilità: { group: hero|sections|tiles|shortcuts } → [{ id, visible }]
        "layout.get" => layout(conn, s(a, "group")?),
        // { group, items: [{ id, visible }] }: le voci non nominate seguono, come di partenza.
        "layout.set" => {
            let group = s(a, "group")?;
            let known = defaults(group)?;
            let items = a["items"].as_array().ok_or_else(|| CoreError::arg("items"))?;
            let mut seen: Vec<&str> = Vec::new();
            for it in items {
                let id = s(it, "id")?;
                if !known.iter().any(|(k, _)| *k == id) || seen.contains(&id) {
                    return Err(CoreError::new("invalid_argument", format!("Voce sconosciuta o ripetuta: {id}")));
                }
                seen.push(id);
            }
            let value: Vec<Value> = items.iter().map(|it| json!({ "id": it["id"], "visible": it["visible"].as_bool().unwrap_or(true) })).collect();
            set_pref(conn, &format!("layout.{group}"), Some(json!(value).to_string()))?;
            layout(conn, group)
        }
        "layout.reset" => {
            let group = s(a, "group")?;
            defaults(group)?;
            set_pref(conn, &format!("layout.{group}"), None)?;
            layout(conn, group)
        }
        // Passi di un giorno, scritti a mano o da un servizio della salute: { date, count }
        "steps.save" => {
            let date = s(a, "date")?;
            check_date(date)?;
            let count = i(a, "count")?;
            if !(0..=200_000).contains(&count) {
                return Err(CoreError::new("invalid_argument", "I passi vanno da 0 a 200.000."));
            }
            conn.execute("INSERT INTO steps (date, count, source) VALUES (?1,?2,?3) ON CONFLICT(date) DO UPDATE SET count = excluded.count, source = excluded.source",
                (date, count, opt_s(a, "source").unwrap_or_else(|| "A mano".into())))?;
            Ok(json!({ "saved": true }))
        }

        // Passi di un periodo, dal giorno più vecchio: { from?, to? } → [{ date, count, source }]. I giorni senza passi scritti mancano.
        _ if cmd.starts_with("totals.") => crate::totals::nutrition(conn, cmd, a),
        "steps.list" => {
            let (from, to) = (opt_s(a, "from"), opt_s(a, "to"));
            for d in [&from, &to].into_iter().flatten() { check_date(d)?; }
            Ok(json!(rows(conn, "SELECT date, count, source FROM steps WHERE (?1 IS NULL OR date >= ?1) AND (?2 IS NULL OR date <= ?2) ORDER BY date", (from, to))?))
        }

        // ----- Strategia -----
        // { date } → { program, checkin, weight_goal, history }
        "strategy.get" => strategy(conn, check_date(s(a, "date")?)?),
        // Programma: { date_from, days: [{ weekday 1–7 (lunedì = 1), kcal, protein, carbs, fat }], preview? }.
        // I giorni non nominati tengono i numeri che hanno. Sette giorni uguali = un solo obiettivo.
        "goals.set_program" => set_program(conn, a),
        // Controllo settimanale visto: { date }
        "strategy.checkin" => {
            let date = s(a, "date")?;
            check_date(date)?;
            set_pref(conn, "checkin_last", Some(date.into()))?;
            strategy(conn, check_date(date)?).map(|x| x["checkin"].clone())
        }
        // Obiettivo di peso: { id?, date, target_kg, start_kg?, weekly_kg?, preview? }. Uno nuovo chiude quello in corso.
        "weight_goals.save" => save_weight_goal(conn, a),
        "weight_goals.list" => weight_goals(conn, &opt_s(a, "date").unwrap_or_else(|| "9999-12-31".into())),
        // { id, date, preview? }: lo chiude con il peso che c'è a quella data.
        "weight_goals.close" => {
            let date = s(a, "date")?;
            check_date(date)?;
            let tx = begin(conn)?;
            let id = i(a, "id")?;
            touched(tx.execute("UPDATE weight_goals SET ended_on = ?1, end_kg = ?2 WHERE id = ?3 AND ended_on IS NULL", (date, weight_at(&tx, date)?, id))?, "obiettivo di peso in corso")?;
            let out = row(&tx, "SELECT * FROM weight_goals WHERE id = ?1", [id], "obiettivo di peso")?;
            if !is_preview(a) {
                tx.commit()?;
            }
            Ok(json!({ "saved": !is_preview(a), "preview": is_preview(a), "goal": out }))
        }
        // { id, date, preview? }: riapre un obiettivo chiuso; quello in corso, se c'è, si chiude.
        "weight_goals.reopen" => {
            let date = s(a, "date")?;
            check_date(date)?;
            let tx = begin(conn)?;
            let id = i(a, "id")?;
            tx.execute("UPDATE weight_goals SET ended_on = ?1, end_kg = ?2 WHERE ended_on IS NULL AND id <> ?3", (date, weight_at(&tx, date)?, id))?;
            touched(tx.execute("UPDATE weight_goals SET ended_on = NULL, end_kg = NULL WHERE id = ?1", [id])?, "obiettivo di peso")?;
            let out = row(&tx, "SELECT * FROM weight_goals WHERE id = ?1", [id], "obiettivo di peso")?;
            if !is_preview(a) {
                tx.commit()?;
            }
            Ok(json!({ "saved": !is_preview(a), "preview": is_preview(a), "goal": out }))
        }
        "weight_goals.delete" => {
            touched(conn.execute("DELETE FROM weight_goals WHERE id = ?1", [i(a, "id")?])?, "obiettivo di peso")?;
            Ok(json!({ "deleted": true }))
        }

        // ----- Testo libero -----
        // { date, meal, text, lang? } → come l'anteprima di diary.log_text, più «parsed» (nome e quantità letti) in ogni riga. Non scrive.
        "diary.parse_text" => {
            check_meal(s(a, "meal")?)?;
            let items = crate::food_text::parse_foods(&crate::calc::join_thousands(s(a, "text")?, crate::calc::thousands_mark(a)));
            if items.is_empty() {
                return Err(CoreError::new("invalid_argument", "Scrivi che cosa hai mangiato."));
            }
            let mut out = crate::catalog::with(|cat| log_text(conn, cat, &json!({ "date": a["date"], "meal": a["meal"], "items": items, "preview": true })))?;
            for (line, it) in out["items"].as_array_mut().into_iter().flatten().zip(&items) {
                line["parsed"] = it.clone();
            }
            Ok(out)
        }
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: nutrition.{cmd}"))),
    }
}

// ---------- Cruscotto ----------

/// Ciò che si è mangiato giorno per giorno fra due date comprese: [kcal, proteine, carboidrati, grassi]. Un giorno senza
/// voci mangiate non c'è. Stesse regole di `diary.day`: conta solo lo stato `eaten` (previsto, saltato,
/// condiviso, buttato e avanzato restano fuori), le kcal si arrotondano voce per voce.
pub(crate) fn totals_between(
    conn: &Connection,
    from: &str,
    to: &str,
) -> CoreResult<BTreeMap<String, [f64; 4]>> {
    let mut out: BTreeMap<String, [f64; 4]> = BTreeMap::new();
    for r in rows(conn, "SELECT d.date, d.grams, f.kcal, f.protein, f.carbs, f.fat FROM diary d JOIN foods f ON f.id = d.food_id
        WHERE d.status = 'eaten' AND d.planned = 0 AND d.date >= ?1 AND d.date <= ?2", (from, to))? {
        let g = r["grams"].as_f64().unwrap_or(0.0);
        let day = out.entry(r["date"].as_str().unwrap_or_default().to_string()).or_default();
        for (n, k) in MACROS.iter().enumerate() {
            let v = calc::per_quantity(r[*k].as_f64().unwrap_or(0.0), g);
            day[n] += if n == 0 { v.round() } else { v };
        }
    }
    for r in rows(
        conn,
        "SELECT date, kcal, protein, carbs, fat FROM quick_entries WHERE status = 'eaten' AND date >= ?1 AND date <= ?2",
        (from, to),
    )? {
        let day = out
            .entry(r["date"].as_str().unwrap_or_default().to_string())
            .or_default();
        for (n, k) in MACROS.iter().enumerate() {
            day[n] += r[*k].as_f64().unwrap_or(0.0);
        }
    }
    // Un giorno senza pasti ma con il suo totale importato entra con quello: o i pasti o il totale, mai la somma.
    for (d, x) in crate::totals::days_that_count(conn, from, to)? {
        out.insert(d, MACROS.map(|k| x[k].as_f64().unwrap_or(0.0)));
    }
    Ok(out)
}

fn monday_of(d: NaiveDate) -> NaiveDate {
    d - Duration::days(d.weekday().num_days_from_monday() as i64)
}

fn mean(v: &[f64]) -> Option<f64> {
    (!v.is_empty()).then(|| v.iter().sum::<f64>() / v.len() as f64)
}

fn day_line(conn: &Connection, totals: &BTreeMap<String, [f64; 4]>, imported: &BTreeMap<String, Value>, d: NaiveDate) -> CoreResult<Value> {
    let date = d.to_string();
    let t = totals.get(&date);
    let goal = goal_for(conn, &date)?;
    let v = t.copied().unwrap_or_default();
    // Un totale importato può non avere un valore: resta assente, non diventa zero.
    let whole = imported.get(&date);
    let macro_of = |n: usize| if whole.is_some_and(|x| x[MACROS[n]].is_null()) { Value::Null } else { json!(r1(v[n])) };
    Ok(json!({ "date": date, "logged": t.is_some(), "imported": whole.is_some(), "kcal": v[0], "protein": macro_of(1), "carbs": macro_of(2), "fat": macro_of(3),
        "goal": if goal.is_null() { Value::Null } else { json!({ "kcal": goal["kcal"], "protein": goal["protein"], "carbs": goal["carbs"], "fat": goal["fat"] }) } }))
}

fn dashboard(conn: &Connection, date: NaiveDate) -> CoreResult<Value> {
    let monday = monday_of(date);
    let first = date - Duration::days(BALANCE_DAYS - 1);
    let totals = totals_between(conn, &first.min(monday).to_string(), &(monday + Duration::days(6)).to_string())?;
    let imported = crate::totals::days_that_count(conn, &first.min(monday).to_string(), &(monday + Duration::days(6)).to_string())?;
    let mut week = Vec::new();
    for k in 0..7 {
        week.push(day_line(conn, &totals, &imported, monday + Duration::days(k))?);
    }
    // Bilancio: medie dei soli giorni registrati, senza quello in corso.
    let (mut days, mut eaten, mut goals) = (Vec::new(), Vec::new(), Vec::new());
    for k in 0..BALANCE_DAYS {
        let d = first + Duration::days(k);
        let line = day_line(conn, &totals, &imported, d)?;
        if line["logged"] == true && d < date {
            eaten.push(line["kcal"].as_f64().unwrap_or(0.0));
            goals.extend(line["goal"]["kcal"].as_f64());
        }
        days.push(json!({ "date": line["date"], "kcal": line["kcal"], "logged": line["logged"], "imported": line["imported"], "goal_kcal": line["goal"]["kcal"] }));
    }
    let now = adaptive(conn, date)?;
    let avg = mean(&eaten);
    let goal_avg = if goals.len() == eaten.len() { mean(&goals) } else { None };
    let expenditure = now["expenditure_kcal"].as_f64();
    let diff = |x: Option<f64>| Some((avg? - x?).round());
    let mut series = Vec::new();
    for k in (0..7).rev() {
        let x = adaptive(conn, date - Duration::days(k))?;
        if x["enough"] == true {
            series.push(json!({ "date": (date - Duration::days(k)).to_string(), "value": x["expenditure_kcal"], "low": x["low_kcal"], "high": x["high_kcal"] }));
        }
    }
    let from7 = (date - Duration::days(6)).to_string();
    let trend: Vec<Value> = weight_trend(conn, date)?.into_iter().filter(|x| x["date"].as_str() >= Some(from7.as_str())).collect();
    let measure = |kind: &str| -> CoreResult<Value> {
        let mut list = rows(conn, "SELECT date, value, unit, source FROM body_metrics WHERE kind = ?1 AND date <= ?2 ORDER BY date DESC, id DESC LIMIT 7", (kind, date.to_string()))?;
        list.reverse();
        Ok(json!(list))
    };
    let steps = rows(conn, "SELECT date, count FROM steps WHERE date >= ?1 AND date <= ?2 ORDER BY date", (&from7, date.to_string()))?;
    Ok(json!({
        "date": date.to_string(), "week": week,
        "balance": { "days": days, "logged_days": eaten.len(), "average_kcal": avg.map(f64::round), "goal_kcal": goal_avg.map(f64::round),
            "expenditure_kcal": expenditure, "minus_goal": diff(goal_avg), "minus_expenditure": diff(expenditure) },
        "expenditure": { "enough": now["enough"], "value": now["expenditure_kcal"], "low": now["low_kcal"], "high": now["high_kcal"], "series": series,
            "logged_days": now["logged_days"], "weighings": now["weighings"], "need_logged_days": now["need_logged_days"], "need_weighings": now["need_weighings"], "need_span_days": now["need_span_days"] },
        "trend": trend, "habits": habits(conn, &date.to_string())?,
        "measures": { "weight": measure("weight")?, "body_fat": measure("body_fat")? }, "steps": steps,
    }))
}

/// Le voci di un gruppo, nell'ordine di partenza: (nome, visibile).
fn defaults(group: &str) -> CoreResult<&'static [(&'static str, bool)]> {
    LAYOUTS.iter().find(|(g, _)| *g == group).map(|(_, v)| *v).ok_or_else(|| CoreError::new("invalid_argument", format!("Gruppo sconosciuto: {group}")))
}

type Layout = (&'static str, &'static [(&'static str, bool)]);
const LAYOUTS: &[Layout] = &[
    ("hero", &[("week", true), ("balance", true), ("today", true)]),
    ("sections", &[("analysis", true), ("habits", true), ("body", true), ("nutrients", true), ("general", true), ("other", true)]),
    ("tiles", &[("expenditure", true), ("trend", true), ("weighing", true), ("logging", true), ("weight", true), ("body_fat", true), ("nutrients", true), ("steps", true), ("data", true)]),
    ("shortcuts", &[("search", true), ("describe", true), ("barcode", true), ("ai", true), ("weight", true), ("recipes", true), ("quick", true), ("photos", true), ("measures", true)]),
];

fn layout(conn: &Connection, group: &str) -> CoreResult<Value> {
    let known = defaults(group)?;
    let saved: Vec<Value> = pref(conn, &format!("layout.{group}"))?.and_then(|v| serde_json::from_str(&v).ok()).unwrap_or_default();
    let mut out: Vec<Value> = saved.iter().filter(|x| known.iter().any(|(k, _)| x["id"] == *k)).map(|x| json!({ "id": x["id"], "visible": x["visible"] == true })).collect();
    for (id, visible) in known {
        if !out.iter().any(|x| x["id"] == *id) {
            out.push(json!({ "id": id, "visible": visible }));
        }
    }
    Ok(json!(out))
}

// ---------- Strategia ----------

fn set_program(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let from = s(a, "date_from")?;
    let d = check_date(from)?;
    let given = a["days"].as_array().filter(|x| !x.is_empty()).ok_or_else(|| CoreError::arg("days"))?;
    // Si parte dai numeri in vigore, giorno per giorno; chi non ha ancora un obiettivo deve darli tutti e sette.
    let mut days: [Option<[f64; 4]>; 7] = [None; 7];
    let current = program(conn, d)?;
    for (slot, g) in days.iter_mut().zip(current["days"].as_array().into_iter().flatten()) {
        *slot = Some(MACROS.map(|m| g[m].as_f64().unwrap_or(0.0)));
    }
    for it in given {
        let w = i(it, "weekday")?;
        if !(1..=7).contains(&w) {
            return Err(CoreError::new("invalid_argument", "Il giorno va da 1 (lunedì) a 7 (domenica)."));
        }
        let mut v = [0.0; 4];
        for (n, k) in MACROS.iter().enumerate() {
            v[n] = f(it, k)?;
        }
        if !(500.0..=10000.0).contains(&v[0]) {
            return Err(CoreError::new("invalid_argument", "L'obiettivo di energia deve stare fra 500 e 10.000 kcal."));
        }
        if v[1..].iter().any(|x| !(0.0..=2000.0).contains(x)) {
            return Err(CoreError::new("invalid_argument", "Ogni macro va da 0 a 2.000 g."));
        }
        days[(w - 1) as usize] = Some(v);
    }
    let Some(days) = days.into_iter().collect::<Option<Vec<[f64; 4]>>>() else {
        return Err(CoreError::new("invalid_argument", "Non c'è ancora un obiettivo: servono i numeri di tutti e sette i giorni."));
    };
    let same = days.iter().all(|x| *x == days[0]);
    let base: Vec<f64> = (0..4).map(|n| (days.iter().map(|x| x[n]).sum::<f64>() / 7.0).round()).collect();
    let base = if same { days[0].to_vec() } else { base };
    let visible = goal_for(conn, from)?["visible"].as_str().unwrap_or("kcal,macros,bars").to_string();
    let tx = conn.unchecked_transaction()?;
    tx.execute("INSERT INTO goals (date_from, kcal, protein, carbs, fat, visible, written_by, review) VALUES (?1,?2,?3,?4,?5,?6,?7,'unreviewed')
        ON CONFLICT(date_from) DO UPDATE SET kcal=excluded.kcal, protein=excluded.protein, carbs=excluded.carbs, fat=excluded.fat, visible=excluded.visible,
            written_by=excluded.written_by, review='unreviewed'", (from, base[0], base[1], base[2], base[3], visible, opt_s(a, "written_by")))?;
    tx.execute("DELETE FROM goal_days WHERE date_from = ?1", [from])?;
    if !same {
        for (k, v) in days.iter().enumerate() {
            tx.execute("INSERT INTO goal_days (date_from, weekday, kcal, protein, carbs, fat) VALUES (?1,?2,?3,?4,?5,?6)", (from, k as i64 + 1, v[0], v[1], v[2], v[3]))?;
        }
    }
    let program = program(&tx, d)?;
    finish(tx, a)?;
    Ok(json!({ "saved": !is_preview(a), "preview": is_preview(a), "program": program }))
}

/// I sette giorni della settimana di una data, con l'obiettivo di ognuno. `days` vuoto = nessun obiettivo.
fn program(conn: &Connection, date: NaiveDate) -> CoreResult<Value> {
    let in_force = goal_for(conn, &date.to_string())?;
    if in_force.is_null() {
        return Ok(json!({ "days": [], "uniform": true }));
    }
    // Il programma in vigore oggi, letto sui sette giorni (anche quelli prima che cominciasse).
    let from = in_force["date_from"].as_str().unwrap_or_default().to_string();
    let special = rows(conn, "SELECT weekday, kcal, protein, carbs, fat FROM goal_days WHERE date_from = ?1 ORDER BY weekday", [&from])?;
    let base = &in_force["base"];
    let mut days = Vec::new();
    for k in 0..7i64 {
        let src = special.iter().find(|x| x["weekday"] == k + 1).unwrap_or(if base.is_null() { &in_force } else { base });
        days.push(json!({ "weekday": k + 1, "date": (monday_of(date) + Duration::days(k)).to_string(), "kcal": src["kcal"], "protein": src["protein"], "carbs": src["carbs"], "fat": src["fat"] }));
    }
    let avg = mean(&days.iter().filter_map(|x| x["kcal"].as_f64()).collect::<Vec<_>>());
    Ok(json!({ "date_from": from, "uniform": special.is_empty(), "days": days, "average_kcal": avg.map(f64::round), "written_by": in_force["written_by"], "review": in_force["review"] }))
}

/// L'ultima pesata fino a quel giorno, da Allenamento (corpo) o da Salute (misure): vale la più recente. Nello stesso
/// giorno vince Salute, che ha anche l'ora.
fn weight_at(conn: &Connection, date: &str) -> CoreResult<Option<f64>> {
    weight_between(conn, "", date)
}

/// L'ultima pesata fra due giorni compresi, in kg.
fn weight_between(conn: &Connection, from: &str, date: &str) -> CoreResult<Option<f64>> {
    Ok(rows(
        conn,
        "SELECT kg FROM (
            SELECT CASE WHEN unit = 'lb' THEN value * 0.45359237 ELSE value END AS kg, date AS d, id FROM body_metrics WHERE kind = 'weight'
            UNION ALL
            SELECT CASE WHEN unit = 'lb' THEN value * 0.45359237 ELSE value END, at, id FROM measurements WHERE kind = 'weight'
         ) WHERE substr(d, 1, 10) BETWEEN ?1 AND ?2 ORDER BY d DESC, id DESC LIMIT 1",
        [from, date],
    )?
    .first()
    .and_then(|r| r["kg"].as_f64()))
}

fn save_weight_goal(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let date = s(a, "date")?;
    check_date(date)?;
    let target = f(a, "target_kg")?;
    let id = opt_i(a, "id");
    let old = match id {
        Some(id) => Some(row(conn, "SELECT * FROM weight_goals WHERE id = ?1", [id], "obiettivo di peso")?),
        None => None,
    };
    let start = opt_f(a, "start_kg").or_else(|| old.as_ref().and_then(|x| x["start_kg"].as_f64())).or(weight_at(conn, date)?);
    let Some(start) = start else {
        return Err(CoreError::new("invalid_argument", "Manca il peso di partenza: registra una pesata o scrivilo."));
    };
    for w in [target, start] {
        if !(25.0..=350.0).contains(&w) {
            return Err(CoreError::new("invalid_argument", "Il peso deve stare fra 25 e 350 kg."));
        }
    }
    let weekly = opt_f(a, "weekly_kg");
    if weekly.is_some_and(|x| !(0.0..=1.5).contains(&x)) {
        return Err(CoreError::new("invalid_argument", "Il ritmo va da 0 a 1,5 kg a settimana."));
    }
    let tx = begin(conn)?;
    let id = match id {
        Some(id) => {
            tx.execute("UPDATE weight_goals SET start_kg=?1, target_kg=?2, weekly_kg=?3, written_by=?4 WHERE id=?5", (start, target, weekly, opt_s(a, "written_by"), id))?;
            id
        }
        None => {
            tx.execute("UPDATE weight_goals SET ended_on = ?1, end_kg = ?2 WHERE ended_on IS NULL", (date, weight_at(&tx, date)?))?;
            tx.execute("INSERT INTO weight_goals (start_date, start_kg, target_kg, weekly_kg, written_by) VALUES (?1,?2,?3,?4,?5)", (date, start, target, weekly, opt_s(a, "written_by")))?;
            tx.last_insert_rowid()
        }
    };
    let goal = row(&tx, "SELECT * FROM weight_goals WHERE id = ?1", [id], "obiettivo di peso").and_then(|g| weight_goal_view(&tx, g, date))?;
    if !is_preview(a) {
        tx.commit()?;
    }
    Ok(json!({ "saved": !is_preview(a), "preview": is_preview(a), "id": if is_preview(a) { Value::Null } else { json!(id) }, "goal": goal }))
}

/// Un obiettivo di peso con i conti: verso, ritmo in %, strada fatta, data al ritmo scelto. Solo aritmetica sui numeri scritti.
fn weight_goal_view(conn: &Connection, mut g: Value, date: &str) -> CoreResult<Value> {
    let (start, target) = (g["start_kg"].as_f64().unwrap_or(0.0), g["target_kg"].as_f64().unwrap_or(0.0));
    let kind = if (target - start).abs() < 0.5 { "maintain" } else if target < start { "lose" } else { "gain" };
    g["kind"] = json!(kind);
    g["weekly_pct"] = json!(g["weekly_kg"].as_f64().filter(|_| start > 0.0).map(|w| (w / start * 10000.0).round() / 100.0));
    if g["ended_on"].is_null() {
        // Una pesata di prima dell'obiettivo non conta come strada fatta: senza pesate nuove si è ancora alla partenza.
        let since = g["start_date"].as_str().unwrap_or_default();
        let current = if date < since { None } else { Some(weight_between(conn, since, date)?.unwrap_or(start)) };
        g["current_kg"] = json!(current);
        if kind != "maintain" {
            g["progress"] = json!(current.map(|c| ((start - c) / (start - target)).clamp(0.0, 1.0)));
            let reached = current.is_some_and(|c| if kind == "lose" { c <= target } else { c >= target });
            g["reached"] = json!(reached);
            if let (Some(c), Some(w), false, Ok(d)) = (current, g["weekly_kg"].as_f64().filter(|w| *w > 0.0), reached, check_date(date)) {
                let left = ((target - c).abs() / w * 7.0).ceil() as i64;
                g["at_pace_on"] = json!((d + Duration::days(left.min(3650))).to_string());
            }
        }
    }
    Ok(g)
}

fn weight_goals(conn: &Connection, date: &str) -> CoreResult<Value> {
    let mut out = Vec::new();
    for g in rows(conn, "SELECT * FROM weight_goals ORDER BY (ended_on IS NULL) DESC, start_date DESC, id DESC", [])? {
        out.push(weight_goal_view(conn, g, date)?);
    }
    Ok(json!(out))
}

fn strategy(conn: &Connection, date: NaiveDate) -> CoreResult<Value> {
    let today = date.to_string();
    let all = weight_goals(conn, &today)?;
    let list = all.as_array().cloned().unwrap_or_default();
    let (open, closed): (Vec<Value>, Vec<Value>) = list.into_iter().partition(|g| g["ended_on"].is_null());
    // I sette giorni finiti prima di oggi: cosa si è registrato, accanto a ciò che si era scelto.
    let (from, to) = (date - Duration::days(7), date - Duration::days(1));
    let totals = totals_between(conn, &from.to_string(), &to.to_string())?;
    let mut goals = Vec::new();
    for k in 0..7 {
        goals.extend(goal_for(conn, &(from + Duration::days(k)).to_string())?["kcal"].as_f64());
    }
    let trend = weight_trend(conn, date)?;
    let at = |d: NaiveDate| trend.iter().rfind(|x| x["date"].as_str() <= Some(d.to_string().as_str())).map(|x| x["trend"].clone()).unwrap_or(Value::Null);
    let last = pref(conn, "checkin_last")?;
    let since = last.as_deref().and_then(|d| check_date(d).ok()).map(|d| (date - d).num_days());
    Ok(json!({
        "program": program(conn, date)?,
        "weight_goal": open.first(), "history": closed,
        "checkin": { "due": since.is_none_or(|d| d >= 7), "last": last, "days_since": since,
            "from": from.to_string(), "to": to.to_string(), "logged_days": totals.len(),
            "average_kcal": mean(&totals.values().map(|v| v[0]).collect::<Vec<_>>()).map(f64::round), "goal_kcal": mean(&goals).map(f64::round),
            "trend_from": at(from), "trend_to": at(to) },
    }))
}

#[cfg(test)]
mod tests {
    use crate::{dispatch, store};
    use serde_json::{json, Value};

    fn demo() -> rusqlite::Connection {
        let c = store::open(":memory:").unwrap();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        c
    }
    fn run(c: &rusqlite::Connection, cmd: &str, a: Value) -> Value {
        dispatch(c, cmd, &a).unwrap_or_else(|e| panic!("{cmd}: {}", e.message))
    }

    /// Chi cambia un giorno parte dal programma in vigore, non da uno già scritto per le settimane dopo.
    #[test]
    fn changing_a_day_does_not_bring_in_a_later_program() {
        let c = store::open(":memory:").unwrap();
        let week = |k: f64| (1..=7).map(|w| json!({ "weekday": w, "kcal": k, "protein": 100, "carbs": 200, "fat": 60 })).collect::<Vec<_>>();
        run(&c, "nutrition.goals.set_program", json!({ "date_from": "2026-12-01", "days": week(2000.0) }));
        run(&c, "nutrition.goals.set_program", json!({ "date_from": "2026-12-14", "days": week(3000.0) }));
        run(&c, "nutrition.goals.set_program", json!({ "date_from": "2026-12-08", "days": [{ "weekday": 5, "kcal": 2500, "protein": 100, "carbs": 200, "fat": 60 }] }));
        let kcal = |d: &str| super::goal_for(&c, d).unwrap()["kcal"].as_f64().unwrap();
        assert_eq!((kcal("2026-12-08"), kcal("2026-12-11"), kcal("2026-12-13"), kcal("2026-12-15")), (2000.0, 2500.0, 2000.0, 3000.0));
    }

    /// Un peso in libbre vale quanto lo stesso peso in chili.
    #[test]
    fn a_weight_in_pounds_is_read_in_kilograms() {
        let c = store::open(":memory:").unwrap();
        run(&c, "nutrition.profile.set", json!({ "height_cm": 178, "birth_year": 1990, "sex": "M", "activity": 1.4 }));
        c.execute("INSERT INTO body_metrics (kind, date, value, unit) VALUES ('weight', '2026-12-04', 176.37, 'lb')", []).unwrap();
        c.execute("INSERT INTO weight_goals (start_date, start_kg, target_kg) VALUES ('2026-12-01', 81, 78)", []).unwrap();
        let near = |v: &Value| (v.as_f64().unwrap() - 80.0).abs() < 0.01;
        assert!(near(&run(&c, "nutrition.energy", json!({ "date": "2026-12-05" }))["weight_kg"]));
        let p = crate::progress::facts(&c, "2026-12-05".parse().unwrap()).unwrap();
        let w = p.iter().find(|x| x["key"] == "weight").expect("peso e obiettivo");
        assert!(near(&w["done"]), "{w}");
        let t = run(&c, "training.dashboard.get", json!({ "date": "2026-12-05" }));
        assert!(near(&t["weight"][0]["value"]) && near(&t["weight"][0]["trend"]), "{}", t["weight"]);
    }

    #[test]
    fn dashboard_matches_the_diary() {
        let c = demo();
        let d = run(&c, "nutrition.dashboard.get", json!({ "date": "2026-12-04" }));
        let week = d["week"].as_array().unwrap();
        assert_eq!((week.len(), week[0]["date"].as_str()), (7, Some("2026-11-30")));
        for w in week {
            let day = run(&c, "nutrition.diary.day", json!({ "date": w["date"] }));
            for k in ["kcal", "protein", "carbs", "fat"] {
                assert_eq!(w[k].as_f64(), day["totals"][k].as_f64(), "{k} {}", w["date"]);
            }
        }
        assert_eq!(week[6]["logged"], false);
        // Bilancio: i sei giorni registrati prima di oggi (media 2.173), non quello in corso.
        assert_eq!((d["balance"]["logged_days"].as_u64(), d["balance"]["average_kcal"].as_f64()), (Some(6), Some(2173.0)));
        assert_eq!(d["balance"]["minus_goal"], -27.0);
        assert_eq!(d["balance"]["days"].as_array().unwrap().len(), 30);
        // Archivio vuoto: nessuna cifra inventata.
        let e = run(&store::open(":memory:").unwrap(), "nutrition.dashboard.get", json!({ "date": "2026-12-04" }));
        assert!(e["balance"]["average_kcal"].is_null() && e["balance"]["minus_expenditure"].is_null() && e["week"][0]["goal"].is_null());
    }

    #[test]
    fn program_by_weekday() {
        let c = demo();
        let days = json!([{ "weekday": 6, "kcal": 2600, "protein": 130, "carbs": 320, "fat": 85 }]);
        let p = run(&c, "nutrition.goals.set_program", json!({ "date_from": "2026-12-04", "days": days, "preview": true }));
        assert_eq!((p["saved"].as_bool(), p["program"]["uniform"].as_bool()), (Some(false), Some(false)));
        assert_eq!(run(&c, "nutrition.goals.get", json!({ "date": "2026-12-05" }))["kcal"], 2200.0);
        run(&c, "nutrition.goals.set_program", json!({ "date_from": "2026-12-04", "days": days }));
        assert_eq!(run(&c, "nutrition.goals.get", json!({ "date": "2026-12-05" }))["kcal"], 2600.0);
        assert_eq!(run(&c, "nutrition.goals.get", json!({ "date": "2026-12-06" }))["kcal"], 2200.0);
        // Il passato non cambia.
        assert_eq!(run(&c, "nutrition.goals.get", json!({ "date": "2026-11-28" }))["kcal"], 2200.0);
        assert_eq!(run(&c, "nutrition.diary.day", json!({ "date": "2026-12-05" }))["goal"]["kcal"], 2600.0);
        // Cambiare solo che cosa vedere, di sabato, non appiattisce il programma.
        run(&c, "nutrition.goals.set", json!({ "date_from": "2026-12-05", "kcal": 2600, "protein": 130, "carbs": 320, "fat": 85, "visible": "kcal" }));
        assert_eq!(run(&c, "nutrition.goals.get", json!({ "date": "2026-12-06" }))["kcal"], 2200.0);
        assert_eq!(run(&c, "nutrition.goals.get", json!({ "date": "2026-12-12" }))["kcal"], 2600.0);
        // Numeri nuovi: un obiettivo solo per tutti i giorni.
        run(&c, "nutrition.goals.set", json!({ "date_from": "2026-12-05", "kcal": 2000, "protein": 120, "carbs": 220, "fat": 60 }));
        assert_eq!(run(&c, "nutrition.strategy.get", json!({ "date": "2026-12-05" }))["program"]["uniform"], true);
        assert_eq!(run(&c, "nutrition.goals.get", json!({ "date": "2026-12-12" }))["kcal"], 2000.0);
        for bad in [json!([]), json!([{ "weekday": 8, "kcal": 2000, "protein": 1, "carbs": 1, "fat": 1 }]), json!([{ "weekday": 1, "kcal": 100, "protein": 1, "carbs": 1, "fat": 1 }])] {
            assert!(dispatch(&c, "nutrition.goals.set_program", &json!({ "date_from": "2026-12-05", "days": bad })).is_err());
        }
    }

    #[test]
    fn weight_goals_open_close_and_reopen() {
        let c = demo();
        let one = run(&c, "nutrition.weight_goals.save", json!({ "date": "2026-12-01", "start_kg": 80, "target_kg": 76, "weekly_kg": 0.4 }));
        assert_eq!((one["goal"]["kind"].as_str(), one["goal"]["weekly_pct"].as_f64()), (Some("lose"), Some(0.5)));
        let two = run(&c, "nutrition.weight_goals.save", json!({ "date": "2026-12-04", "start_kg": 78, "target_kg": 78 }));
        let st = run(&c, "nutrition.strategy.get", json!({ "date": "2026-12-04" }));
        assert_eq!((st["weight_goal"]["id"].clone(), st["weight_goal"]["kind"].as_str()), (two["id"].clone(), Some("maintain")));
        assert_eq!((st["history"].as_array().unwrap().len(), st["history"][0]["ended_on"].as_str()), (1, Some("2026-12-04")));
        run(&c, "nutrition.weight_goals.reopen", json!({ "id": one["id"], "date": "2026-12-04" }));
        let st = run(&c, "nutrition.strategy.get", json!({ "date": "2026-12-04" }));
        assert_eq!((st["weight_goal"]["id"].clone(), st["history"][0]["id"].clone()), (one["id"].clone(), two["id"].clone()));
        let p = run(&c, "nutrition.weight_goals.close", json!({ "id": one["id"], "date": "2026-12-05", "preview": true }));
        assert_eq!(p["saved"], false);
        assert!(!run(&c, "nutrition.strategy.get", json!({ "date": "2026-12-05" }))["weight_goal"].is_null());
        for bad in [json!({ "date": "2026-12-05", "target_kg": 5 }), json!({ "date": "2026-12-05", "target_kg": 75, "weekly_kg": 4 })] {
            assert!(dispatch(&c, "nutrition.weight_goals.save", &bad).is_err());
        }
        let empty = store::open(":memory:").unwrap();
        assert!(dispatch(&empty, "nutrition.weight_goals.save", &json!({ "date": "2026-12-05", "target_kg": 75 })).is_err());
    }

    #[test]
    fn the_newest_weight_counts_whether_it_is_in_training_or_in_health() {
        let c = store::open(":memory:").unwrap();
        c.execute_batch(
            "INSERT INTO body_metrics (date, kind, value, unit) VALUES ('2025-06-01', 'weight', 80.1, 'kg');
             INSERT INTO measurements (kind, value, unit, at) VALUES ('weight', 75, 'kg', '2026-12-12T08:00:00');",
        )
        .unwrap();
        let g = run(&c, "nutrition.weight_goals.save", json!({ "date": "2026-12-12", "target_kg": 78, "weekly_kg": 0.25 }));
        assert_eq!(g["goal"]["start_kg"].as_f64(), Some(75.0), "parte dalla pesata di Salute, la più recente");
        assert_eq!(g["goal"]["current_kg"].as_f64(), Some(75.0));
        assert_ne!(g["goal"]["reached"], true, "appena creato non può essere raggiunto");
    }

    /// Una pesata di prima dell'inizio non fa risultare raggiunto l'obiettivo.
    #[test]
    fn only_weights_since_the_start_count_for_the_goal() {
        let c = store::open(":memory:").unwrap();
        c.execute("INSERT INTO body_metrics (date, kind, value, unit) VALUES ('2026-11-01', 'weight', 74, 'kg')", []).unwrap();
        let id = run(&c, "nutrition.weight_goals.save", json!({ "date": "2026-12-01", "start_kg": 80, "target_kg": 75, "weekly_kg": 0.5 }))["id"].clone();
        let at = |day: &str| run(&c, "nutrition.weight_goals.list", json!({ "date": day })).as_array().unwrap().iter().find(|g| g["id"] == id).unwrap().clone();
        let g = at("2026-12-04");
        assert_eq!((g["current_kg"].as_f64(), g["progress"].as_f64(), g["reached"].as_bool()), (Some(80.0), Some(0.0), Some(false)));
        assert!(at("2026-11-30")["current_kg"].is_null(), "prima dell'inizio resta vuoto");
        c.execute("INSERT INTO body_metrics (date, kind, value, unit) VALUES ('2026-12-01', 'weight', 79, 'kg')", []).unwrap();
        assert_eq!(at("2026-12-04")["current_kg"].as_f64(), Some(79.0), "il giorno di inizio conta");
        c.execute("INSERT INTO body_metrics (date, kind, value, unit) VALUES ('2026-12-03', 'weight', 75, 'kg')", []).unwrap();
        assert_eq!(at("2026-12-04")["reached"], true);
    }

    #[test]
    fn weekly_checkin_is_due_after_seven_days() {
        let c = demo();
        assert_eq!(run(&c, "nutrition.strategy.get", json!({ "date": "2026-12-04" }))["checkin"]["due"], true);
        assert_eq!(run(&c, "nutrition.strategy.checkin", json!({ "date": "2026-12-04" }))["due"], false);
        assert_eq!(run(&c, "nutrition.strategy.get", json!({ "date": "2026-12-10" }))["checkin"]["due"], false);
        assert_eq!(run(&c, "nutrition.strategy.get", json!({ "date": "2026-12-11" }))["checkin"]["due"], true);
    }

    #[test]
    fn layout_persists_and_resets() {
        let c = demo();
        let l = run(&c, "nutrition.layout.set", json!({ "group": "hero", "items": [{ "id": "today", "visible": true }, { "id": "week", "visible": false }] }));
        assert_eq!((l[0]["id"].as_str(), l[1]["visible"].as_bool(), l[2]["id"].as_str()), (Some("today"), Some(false), Some("balance")));
        assert!(dispatch(&c, "nutrition.layout.set", &json!({ "group": "hero", "items": [{ "id": "boh" }] })).is_err());
        assert!(dispatch(&c, "nutrition.layout.get", &json!({ "group": "boh" })).is_err());
        assert_eq!(run(&c, "nutrition.layout.reset", json!({ "group": "hero" }))[0]["id"], "week");
    }

    #[test]
    fn free_text_becomes_foods() {
        let p = |t: &str| crate::food_text::parse_foods(t);
        assert_eq!(p("Ho mangiato 100g di riso, due uova e mezza mela"), vec![
            json!({ "grams": 100.0, "name": "riso" }), json!({ "portions": 2.0, "name": "uova" }), json!({ "portions": 0.5, "name": "mela" })]);
        assert_eq!(p("yogurt greco 1,5 hg\nun cucchiaio d'olio"), vec![json!({ "grams": 150.0, "name": "yogurt greco" }), json!({ "unit": "cucchiaio", "amount": 1.0, "name": "olio" })]);
        assert_eq!(p("banana"), vec![json!({ "portions": 1.0, "name": "banana" })]);
        assert!(p("100 g, , ").is_empty());
        let c = demo();
        let r = run(&c, "nutrition.diary.parse_text", json!({ "date": "2026-12-04", "meal": "Cena", "text": "150 g di banana, qualcosa di inesistente xyz" }));
        assert_eq!((r["items"][0]["status"].as_str(), r["items"][0]["grams"].as_f64(), r["items"][1]["status"].as_str()), (Some("ok"), Some(150.0), Some("not_found")));
        assert_eq!(r["saved"], false);
        // Le migliaia secondo la lingua dell'app; senza lingua punto e virgola sono decimali.
        let grams = |t: &str, lang: Value| run(&c, "nutrition.diary.parse_text", json!({ "date": "2026-12-04", "meal": "Cena", "text": t, "lang": lang }))["items"][0]["parsed"]["grams"].as_f64().unwrap();
        for (t, it, en, none) in [("1.500 g di banana", 1500.0, 1.5, 1.5), ("1,500 g di banana", 1.5, 1500.0, 1.5), ("1,5 hg di banana", 150.0, 150.0, 150.0), ("1.5 hg di banana", 150.0, 150.0, 150.0)] {
            assert_eq!((grams(t, json!("it")), grams(t, json!("en")), grams(t, Value::Null)), (it, en, none), "{t}");
        }
    }

    #[test]
    fn alcohol_counts_in_quick_entries() {
        let c = demo();
        let q = run(&c, "nutrition.diary.quick_save", json!({ "date": "2026-12-04", "meal": "Cena", "carbs": 4, "alcohol": 10 }));
        assert_eq!(q["kcal"], 86.0);
        assert_eq!(run(&c, "nutrition.diary.quick_get", json!({ "id": q["id"] }))["alcohol"], 10.0);
        run(&c, "nutrition.diary.copy_meal", json!({ "from": "2026-12-04", "to": "2026-12-05", "meal": "Cena" }));
        assert_eq!(run(&c, "nutrition.diary.day", json!({ "date": "2026-12-05" }))["totals"]["kcal"], 86.0);
    }

    #[test]
    fn steps_show_up() {
        let c = demo();
        run(&c, "nutrition.steps.save", json!({ "date": "2026-12-04", "count": 8200 }));
        assert_eq!(run(&c, "nutrition.dashboard.get", json!({ "date": "2026-12-04" }))["steps"][0]["count"], 8200);
        assert!(dispatch(&c, "nutrition.steps.save", &json!({ "date": "2026-12-04", "count": -1 })).is_err());
    }

    /// Lo storico non si ferma agli ultimi sette giorni, e un giorno senza passi scritti non diventa uno zero.
    #[test]
    fn steps_history_covers_any_period() {
        let c = demo();
        c.execute("DELETE FROM steps", []).unwrap();
        for (d, n) in [("2025-11-02", 5100), ("2026-10-20", 7300), ("2026-12-04", 8200)] { run(&c, "nutrition.steps.save", json!({ "date": d, "count": n })); }
        let days = |a: Value| run(&c, "nutrition.steps.list", a).as_array().unwrap().iter().map(|x| (x["date"].as_str().unwrap().to_string(), x["count"].as_i64().unwrap())).collect::<Vec<_>>();
        assert_eq!(days(json!({})), [("2025-11-02".into(), 5100), ("2026-10-20".into(), 7300), ("2026-12-04".into(), 8200)]);
        assert_eq!(days(json!({ "from": "2026-10-20", "to": "2026-12-03" })), [("2026-10-20".into(), 7300)]);
        assert!(dispatch(&c, "nutrition.steps.list", &json!({ "from": "ieri" })).is_err());
    }
}
