//! La pagina Oggi: una cosa da fare adesso, ciò che resta della giornata, ciò che è già fatto, la settimana per area.
//! Compone fatti già registrati, senza voti: un giorno senza registrazioni è solo un giorno senza registrazioni.
//! Escono codici e dati, non frasi: le scrive l'app nella lingua della persona.

use crate::progress::{date, monday};
use crate::store::{rows, s};
use crate::CoreResult;
use chrono::Duration;
use rusqlite::Connection;
use serde_json::{json, Value};

/// I pasti con l'ora entro cui «adesso» è il loro momento. Lo spuntino non si propone: non tutti lo fanno.
const MEALS: [(&str, &str, &str); 3] = [("Colazione", "06:00", "10:30"), ("Pranzo", "12:00", "15:00"), ("Cena", "19:00", "22:30")];
const LATER: usize = 5;

/// Le aree che la persona tiene accese in Preferenze. Nella versione pubblica Salute non c'è.
fn on(conn: &Connection, area: &str) -> CoreResult<bool> {
    let off = rows(conn, "SELECT 1 FROM settings WHERE key = 'areas.' || ?1 AND value = 'false'", [area])?;
    Ok(off.is_empty() && !(cfg!(feature = "store") && area == "health"))
}

fn plus(time: &str, minutes: i64) -> String {
    let t = chrono::NaiveTime::parse_from_str(time, "%H:%M").unwrap_or_default();
    let m = (chrono::Timelike::num_seconds_from_midnight(&t) as i64 / 60 + minutes).min(23 * 60 + 59);
    format!("{:02}:{:02}", m / 60, m % 60)
}

/// `{ date, now: "HH:MM" }` → `{ now: voce|null, later: [voce], more, done: [voce], week: { from, days: [data], areas: [{ area, done: [bool] }] },
/// record: {name, load_kg, reps, date}|null, first_run }`. Voce: `{ kind, area, time?, title?, id?, … }`, dove `kind` è uno fra
/// `resume` (seduta in corso), `session`, `appointment`, `deadline`, `meal`, `checkin`, `workout`, `entry`, `measure`.
pub fn page(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let (today, now) = (s(a, "date")?, s(a, "now")?);
    let day = crate::dispatch(conn, "today.day", &json!({ "date": today, "now": now, "today": a["today"] }))?;
    let (training, nutrition, health, mind) = (on(conn, "training")?, on(conn, "nutrition")?, on(conn, "health")?, on(conn, "mind")?);
    let agenda = day["agenda"].as_array().cloned().unwrap_or_default();
    let (mut open, mut done): (Vec<Value>, Vec<Value>) = (vec![], vec![]);
    let mut first: Option<Value> = None;

    if training {
        let t = &day["training"];
        for w in t["today"].as_array().into_iter().flatten() {
            done.push(json!({ "kind": "workout", "area": "training", "title": w["name"], "type": w["kind"], "sport": w["sport"], "id": w["id"], "time": w["started_at"].as_str().and_then(|x| x.get(11..16)) }));
        }
        let next = &t["next"];
        if !t["active"].is_null() {
            first = Some(json!({ "kind": "resume", "area": "training", "title": t["active"]["name"], "id": t["active"]["id"] }));
        } else if !next.is_null() && next["rest_first"].is_null() && t["today"].as_array().is_none_or(Vec::is_empty) {
            let (made, planned) = (t["week"]["strength_sessions"].as_i64().unwrap_or(0), t["week"]["planned"].as_i64());
            if planned.is_none_or(|p| made < p) && now < "22:00" {
                open.push(json!({ "kind": "session", "area": "training", "title": next["day"]["name"], "id": next["day"]["id"],
                    "exercises": next["day"]["exercises"].as_array().map_or(0, Vec::len), "sets": next["day"]["total_sets"] }));
            }
        }
    }
    if health {
        for e in agenda.iter().filter(|e| e["kind"] == "appointment" || e["kind"] == "deadline") {
            let v = json!({ "kind": e["kind"], "area": "health", "title": e["title"], "id": e["id"], "time": e["time"], "place": e["place"] });
            // Una visita di oggi con l'ora passata non si sa se è stata fatta: non si dà per fatta e non resta fra ciò che manca.
            let past = e["kind"] == "appointment" && e["time"].as_str().is_some_and(|t| plus(t, 30).as_str() < now);
            if e["state"] == "done" { done.push(v) } else if !past { open.push(v) }
        }
        for d in day["deadlines"]["items"].as_array().into_iter().flatten().filter(|d| d["overdue"] == true) {
            if !open.iter().any(|v| v["kind"] == "deadline" && v["id"] == d["id"]) {
                open.push(json!({ "kind": "deadline", "area": "health", "title": d["title"], "id": d["id"], "due": d["due"], "precision": d["precision"], "overdue": true }));
            }
        }
        let n: i64 = conn.query_row("SELECT (SELECT COUNT(*) FROM measurements WHERE substr(at,1,10) = ?1) + (SELECT COUNT(*) FROM body_metrics WHERE date = ?1)", [today], |r| r.get(0))?;
        if n > 0 { done.push(json!({ "kind": "measure", "area": "health", "count": n })) }
    }
    if nutrition {
        let n = &day["nutrition"];
        let left = n["goal_kcal"].as_f64().filter(|g| *g > 0.0).map(|g| (g - n["kcal"].as_f64().unwrap_or(0.0)).round()).filter(|l| *l > 0.0);
        let state = |meal: &str| agenda.iter().find(|e| e["kind"] == "meal" && e["title"] == meal).map(|e| e["state"].as_str().unwrap_or("").to_string());
        for e in agenda.iter().filter(|e| e["kind"] == "meal" && e["state"] == "done") {
            done.push(json!({ "kind": "meal", "area": "nutrition", "title": e["title"], "time": e["time"] }));
        }
        // Uno solo: quello di adesso, o il prossimo. I pasti passati e non scritti non si rinfacciano.
        if let Some((meal, from, to)) = MEALS.iter().find(|(m, _, to)| now <= *to && state(m).as_deref() != Some("done")) {
            open.push(json!({ "kind": "meal", "area": "nutrition", "title": meal, "time": if now >= *from { Value::Null } else { json!(from) }, "slot": now >= *from && now <= *to,
                "left_kcal": left, "goal_kcal": n["goal_kcal"], "planned": state(meal).as_deref() == Some("planned") }));
        }
    }
    if mind {
        let checked: i64 = conn.query_row("SELECT COUNT(*) FROM mind_checkins WHERE date = ?1", [today], |r| r.get(0))?;
        if checked > 0 { done.push(json!({ "kind": "checkin", "area": "mind" })) } else { open.push(json!({ "kind": "checkin", "area": "mind" })) }
        for e in rows(conn, "SELECT kind, MIN(substr(at,12,5)) AS time FROM mind_entries WHERE date = ?1 GROUP BY kind ORDER BY time", [today])? {
            done.push(json!({ "kind": "entry", "area": "mind", "title": e["kind"], "time": e["time"] }));
        }
    }

    // Che cosa fare adesso: la seduta aperta; una visita entro un'ora; la seduta prevista; il pasto di quest'ora; il check-in.
    if first.is_none() {
        let soon = plus(now, 60);
        let pick = open.iter().position(|v| v["kind"] == "appointment" && v["time"].as_str().is_some_and(|t| t <= soon.as_str()))
            .or_else(|| open.iter().position(|v| v["kind"] == "session"))
            .or_else(|| open.iter().position(|v| v["kind"] == "meal" && v["slot"] == true))
            .or_else(|| open.iter().position(|v| v["kind"] == "checkin"))
            .or_else(|| open.iter().position(|v| v["overdue"] == true))
            .or_else(|| (!open.is_empty()).then_some(0));
        first = pick.map(|i| open.remove(i));
    }
    // Prima ciò che è scaduto, poi in ordine di ora, in fondo ciò che non ne ha una.
    open.sort_by_key(|v| (v["overdue"] != true, v["time"].as_str().unwrap_or("99").to_string()));
    let more = open.len().saturating_sub(LATER);
    open.truncate(LATER);
    done.sort_by_key(|v| v["time"].as_str().unwrap_or("99").to_string());

    let from = monday(date(today)?);
    let days: Vec<String> = (0..7).map(|k| (from + Duration::days(k)).to_string()).collect();
    let mut areas = vec![];
    for (area, shown, sql) in [
        ("training", training, "SELECT DISTINCT substr(started_at,1,10) AS d FROM workouts WHERE status = 'done' AND substr(started_at,1,10) BETWEEN ?1 AND ?2"),
        ("nutrition", nutrition, "SELECT DISTINCT date AS d FROM (SELECT date, status, planned FROM diary UNION ALL SELECT date, status, 0 FROM quick_entries UNION ALL SELECT date, 'eaten', 0 FROM day_totals) WHERE status = 'eaten' AND planned = 0 AND date BETWEEN ?1 AND ?2"),
        ("health", health, "SELECT substr(at,1,10) AS d FROM measurements WHERE substr(at,1,10) BETWEEN ?1 AND ?2 UNION SELECT date FROM body_metrics WHERE date BETWEEN ?1 AND ?2
            UNION SELECT substr(at,1,10) FROM journal WHERE substr(at,1,10) BETWEEN ?1 AND ?2 UNION SELECT substr(done_at,1,10) FROM deadlines WHERE substr(done_at,1,10) BETWEEN ?1 AND ?2
            UNION SELECT substr(starts_at,1,10) FROM appointments WHERE status = 'done' AND substr(starts_at,1,10) BETWEEN ?1 AND ?2"),
        // Le stesse fonti della settimana del Diario (`mind::week`): le due pagine non si contraddicono.
        ("mind", mind, "SELECT date AS d FROM mind_checkins WHERE date BETWEEN ?1 AND ?2 UNION SELECT date FROM mind_entries WHERE date BETWEEN ?1 AND ?2
            UNION SELECT date FROM mind_sleep WHERE date BETWEEN ?1 AND ?2 UNION SELECT date FROM mind_reflections WHERE date BETWEEN ?1 AND ?2"),
    ] {
        if shown {
            let had = rows(conn, sql, (&days[0], &days[6]))?;
            areas.push(json!({ "area": area, "done": days.iter().map(|d| had.iter().any(|r| r["d"] == d.as_str())).collect::<Vec<_>>() }));
        }
    }
    // Il record più recente della settimana; a pari giorno quello con il carico più alto.
    let record = if training {
        let all = crate::progress::week_records(conn, today)?;
        all["records"].as_array().into_iter().flatten()
            .max_by(|a, b| (a["date"].as_str(), a["load_kg"].as_f64()).partial_cmp(&(b["date"].as_str(), b["load_kg"].as_f64())).unwrap_or(std::cmp::Ordering::Equal)).cloned()
    } else { None };
    Ok(json!({ "now": first, "later": open, "more": more, "done": done, "week": { "from": days[0], "days": days, "areas": areas }, "record": record, "first_run": day["first_run"] }))
}

#[cfg(test)]
mod tests {
    use crate::{dispatch, store};
    use rusqlite::Connection;
    use serde_json::{json, Value};

    fn run(c: &Connection, cmd: &str, a: Value) -> Value {
        dispatch(c, cmd, &a).unwrap_or_else(|e| panic!("{cmd}: {e:?}"))
    }
    fn page(c: &Connection, now: &str) -> Value {
        run(c, "today.page", json!({ "date": "2026-12-04", "now": now, "today": "2026-12-04" }))
    }
    fn kinds(v: &Value) -> Vec<&str> {
        v.as_array().unwrap().iter().map(|x| x["kind"].as_str().unwrap()).collect()
    }

    #[test]
    fn an_empty_archive_asks_for_one_small_thing() {
        let c = store::open(":memory:").unwrap();
        let p = page(&c, "09:00");
        assert_eq!((p["first_run"].clone(), p["now"]["kind"].clone(), p["now"]["title"].clone()), (json!(true), json!("meal"), json!("Colazione")));
        assert_eq!((kinds(&p["later"]), p["done"].clone(), p["record"].clone()), (vec!["checkin"], json!([]), Value::Null));
        assert!(p["week"]["areas"].as_array().unwrap().iter().all(|a| a["done"] == json!([false, false, false, false, false, false, false])));
        assert_eq!(p["week"]["from"], "2026-11-30");
    }

    #[test]
    fn one_thing_now_and_the_rest_in_order() {
        let c = store::open(":memory:").unwrap();
        run(&c, "system.load_demo", json!({}));
        let p = page(&c, "17:12");
        assert_eq!(p["now"]["kind"], "session", "{p}");
        assert!(p["now"]["exercises"].as_i64().unwrap() > 0);
        assert!(!kinds(&p["later"]).contains(&"session"), "ciò che è adesso non si ripete");
        let times: Vec<&str> = p["later"].as_array().unwrap().iter().filter_map(|x| x["time"].as_str()).collect();
        assert!(times.windows(2).all(|w| w[0] <= w[1]), "{times:?}");
        // Una seduta aperta viene prima di tutto.
        run(&c, "training.workout.start", json!({ "name": "Gambe", "started_at": "2026-12-04T17:00:00" }));
        assert_eq!(page(&c, "17:12")["now"]["kind"], "resume");
    }

    #[test]
    fn hidden_areas_leave_the_page() {
        let c = store::open(":memory:").unwrap();
        run(&c, "system.load_demo", json!({}));
        for a in ["training", "health", "mind"] {
            run(&c, "settings.set", json!({ "key": format!("areas.{a}"), "value": "false" }));
        }
        let p = page(&c, "17:12");
        assert_eq!(p["week"]["areas"].as_array().unwrap().iter().map(|a| a["area"].clone()).collect::<Vec<_>>(), [json!("nutrition")]);
        assert!(p["now"]["area"] == "nutrition" && p["record"].is_null());
        for l in ["later", "done"] {
            assert!(p[l].as_array().unwrap().iter().all(|x| x["area"] == "nutrition"), "{p}");
        }
    }

    #[cfg(not(feature = "store"))]
    #[test]
    fn a_visit_within_the_hour_comes_first_and_a_past_one_is_not_reproached() {
        let c = store::open(":memory:").unwrap();
        run(&c, "health.appointments.save", json!({ "title": "Dentista", "starts_at": "2026-12-04T18:00:00" }));
        run(&c, "health.deadlines.save", json!({ "title": "Certificato", "kind": "Altro", "due": "2026-12-01" }));
        let p = page(&c, "17:12");
        assert_eq!((p["now"]["kind"].clone(), p["now"]["title"].clone()), (json!("appointment"), json!("Dentista")));
        assert_eq!(p["later"][0]["overdue"], true, "ciò che è scaduto sta in cima");
        let late = page(&c, "20:00");
        assert!(late["now"]["kind"] != "appointment" && !kinds(&late["later"]).contains(&"appointment") && !kinds(&late["done"]).contains(&"appointment"));
    }

    #[test]
    fn done_and_week_follow_what_was_written() {
        let c = store::open(":memory:").unwrap();
        run(&c, "mind.checkin.save", json!({ "date": "2026-12-04", "stress": 2 }));
        run(&c, "nutrition.diary.quick_save", json!({ "date": "2026-12-03", "meal": "Pranzo", "kcal": 500 }));
        let p = page(&c, "13:00");
        assert_eq!(kinds(&p["done"]), ["checkin"]);
        assert!(!kinds(&p["later"]).contains(&"checkin"));
        let week = |a: &str| p["week"]["areas"].as_array().unwrap().iter().find(|x| x["area"] == a).unwrap()["done"].clone();
        assert_eq!(week("nutrition"), json!([false, false, false, true, false, false, false]));
        assert_eq!(week("mind"), json!([false, false, false, false, true, false, false]));
    }
}
