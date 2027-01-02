//! Programmi di cardio e di mobilità: una settimana tipo che si ripete, con giorni facoltativi.
//!
//! - Uno è attivo in ogni area: quello con `activated_at` più recente. Attivarne uno spegne solo quelli della sua area.
//! - Il piano di corsa (`run_plan`) e le sequenze (`stretch_routines`) restano dove sono: qui si leggono e si copiano solo se la
//!   persona lo chiede. Il piano di corsa si mostra come programma con id 0, attivo finché non se ne attiva un altro.
//! - Le guide stanno in `plans_guide`, la settimana delle tre aree in `week`.

use crate::store::{begin, i, opt_i, opt_s, row, rows, s};
use crate::{dispatch, week, Area, CoreError, CoreResult};
use chrono::{Duration, Local, NaiveDate, NaiveDateTime};
use rusqlite::{Connection, OptionalExtension};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::HashSet;

pub const AREA: Area = Area {
    name: "plans",
    // Le colonne nuove nascono vuote: a parità di orologio la sincronizzazione riempie solo i vuoti.
    migrations: &["CREATE TABLE activity_plans (id INTEGER PRIMARY KEY, area TEXT NOT NULL, name TEXT NOT NULL, created_at TEXT NOT NULL,
            activated_at TEXT, answers TEXT, written_by TEXT);
        CREATE TABLE activity_plan_sessions (id INTEGER PRIMARY KEY, plan_id INTEGER NOT NULL REFERENCES activity_plans(id) ON DELETE CASCADE,
            position INTEGER NOT NULL, name TEXT NOT NULL, note TEXT, sport TEXT, intent TEXT, target_m REAL, target_s INTEGER, items TEXT, weekdays TEXT);
        CREATE INDEX activity_plan_sessions_plan ON activity_plan_sessions(plan_id);
        ALTER TABLE program_days ADD COLUMN weekdays TEXT;
        ALTER TABLE workouts ADD COLUMN plan_session_id INTEGER REFERENCES activity_plan_sessions(id) ON DELETE SET NULL;"],
    tables: &["activity_plans", "activity_plan_sessions"],
    handle,
    summary: |_, _| Ok(Value::Null),
    seed_demo: |_| Ok(()),
};

/// (sport, seduta facile, lunga, intensa). La camminata non è mai intensa.
pub(crate) const SPORTS: [(&str, &str, &str, &str); 7] = [
    ("run", "Corsa facile", "Il lungo", "Ripetute"),
    ("walk", "Camminata facile", "Camminata lunga", "Camminata"),
    ("cycle", "Bici facile", "Bici lunga", "Bici intensa"),
    ("swim", "Nuoto facile", "Nuoto lungo", "Nuoto intenso"),
    ("row", "Canottaggio facile", "Canottaggio lungo", "Canottaggio intenso"),
    ("elliptical", "Ellittica facile", "Ellittica lunga", "Ellittica intensa"),
    ("other", "Attività facile", "Attività lunga", "Attività intensa"),
];
const INTENTS: [&str; 3] = ["easy", "long", "hard"];
/// Come nel piano di corsa: così «Usa come base» accetta ogni piano che c'è già.
const MAX_SESSIONS: usize = 100;
/// Lo sport di una riga di `workouts`: la corsa non lo scrive.
const SPORT_OF: &str = "CASE WHEN w.kind = 'run' THEN 'run' ELSE COALESCE(w.sport, 'other') END";
const RUN_PLAN: &str = "Piano di corsa";

fn bad(m: impl Into<String>) -> CoreError {
    CoreError::new("invalid_argument", m)
}

/// I giorni della settimana (1 = lunedì) come si scrivono in archivio: «1,4», in ordine e senza doppi; vuoto = nessuno.
/// Accetta un elenco di numeri o lo stesso testo dell'archivio.
pub(crate) fn weekdays(v: &Value) -> CoreResult<Option<String>> {
    let wrong = || bad("I giorni della settimana sono numeri da 1 (lunedì) a 7 (domenica).");
    let mut days: Vec<i64> = match v {
        Value::Null => Vec::new(),
        Value::String(t) => t.split(',').map(str::trim).filter(|x| !x.is_empty()).map(|x| x.parse().map_err(|_| wrong())).collect::<CoreResult<_>>()?,
        Value::Array(l) => l.iter().map(|x| x.as_i64().ok_or_else(wrong)).collect::<CoreResult<_>>()?,
        _ => return Err(wrong()),
    };
    if days.iter().any(|d| !(1..=7).contains(d)) {
        return Err(wrong());
    }
    days.sort();
    days.dedup();
    let text = days.iter().map(i64::to_string).collect::<Vec<_>>().join(",");
    Ok((!text.is_empty()).then_some(text))
}

/// I giorni letti dall'archivio o da un documento già controllato. Ciò che non si legge non conta.
pub(crate) fn days_of(v: &Value) -> Vec<i64> {
    weekdays(v).ok().flatten().map(|t| t.split(',').filter_map(|x| x.parse().ok()).collect()).unwrap_or_default()
}

/// `date` del comando, altrimenti oggi.
pub(crate) fn date_of(a: &Value) -> CoreResult<NaiveDate> {
    match opt_s(a, "date") {
        Some(d) => NaiveDate::parse_from_str(&d, "%Y-%m-%d").map_err(|_| CoreError::arg("date")),
        None => Ok(Local::now().date_naive()),
    }
}

fn area_of(a: &Value) -> CoreResult<&'static str> {
    let area = s(a, "area")?;
    ["cardio", "mobility"].into_iter().find(|x| *x == area).ok_or_else(|| CoreError::arg("area"))
}

/// Il programma attivo di un'area. Due dispositivi scollegati possono averne attivato uno ciascuno: vale il più recente, e a
/// parità l'identificativo globale, uguale ovunque.
pub(crate) fn active(conn: &Connection, area: &str) -> CoreResult<Option<i64>> {
    Ok(conn.query_row("SELECT id FROM activity_plans WHERE area = ?1 AND activated_at IS NOT NULL ORDER BY activated_at DESC, gid DESC LIMIT 1", [area], |r| r.get(0)).optional()?)
}

fn sessions_of(conn: &Connection, plan: i64) -> CoreResult<Vec<Value>> {
    let mut list = rows(conn, "SELECT id, name, sport, intent, target_m, target_s, note, items, weekdays FROM activity_plan_sessions WHERE plan_id = ?1 ORDER BY position, gid", [plan])?;
    for x in list.iter_mut() {
        let items = x["items"].as_str().and_then(|t| serde_json::from_str::<Value>(t).ok()).unwrap_or(Value::Null);
        let days = days_of(&x["weekdays"]);
        x["items"] = items;
        x["weekdays"] = json!(days);
    }
    Ok(list)
}

/// L'impronta di ciò che un salvataggio riscrive: nome e sedute, con il loro ordine. Chi salva la rimanda in `expected`.
pub(crate) fn revision(name: &Value, sessions: &Value) -> String {
    let keys = ["id", "name", "sport", "intent", "target_m", "target_s", "note", "items", "weekdays"];
    let list: Vec<Vec<&Value>> = sessions.as_array().into_iter().flatten().map(|x| keys.iter().map(|k| &x[*k]).collect()).collect();
    Sha256::digest(json!([name, list]).to_string().as_bytes())[..8].iter().map(|b| format!("{b:02x}")).collect()
}

/// Da chiamare dentro la scrittura: se intanto è cambiato, non si tocca niente. Senza `expected` non si controlla.
pub(crate) fn unchanged(a: &Value, now: impl FnOnce() -> CoreResult<String>) -> CoreResult<()> {
    match a["expected"].as_str() {
        Some(x) if x != now()? => Err(CoreError::new("changed", "Questa programmazione è cambiata altrove dopo che l’hai aperta: non è stato salvato nulla. Chiudi e riaprila per vedere com’è ora.")),
        Some(_) => Ok(()),
        None if a["expected"].is_null() => Ok(()),
        None => Err(CoreError::arg("expected")),
    }
}

fn revised(conn: &Connection, id: i64) -> CoreResult<Value> {
    let mut p = plan(conn, id)?;
    if id != 0 {
        p["revision"] = json!(revision(&p["name"], &p["sessions"]));
    }
    Ok(p)
}

/// Il piano di corsa nella forma di un programma: {id: 0, legacy: true, …}. `None` se non ha sedute.
fn run_plan(conn: &Connection) -> CoreResult<Option<Value>> {
    let p = dispatch(conn, "training.run.plan.get", &json!({}))?;
    let list = p["sessions"].as_array().cloned().unwrap_or_default();
    if list.is_empty() {
        return Ok(None);
    }
    let sessions: Vec<Value> = list.iter().map(|x| json!({ "id": x["id"], "name": x["name"], "sport": "run", "intent": null, "target_m": x["target_m"], "target_s": x["target_s"],
        "note": x["note"], "items": null, "weekdays": [], "done_count": x["done_count"] })).collect();
    Ok(Some(json!({ "id": 0, "legacy": true, "area": "cardio", "name": RUN_PLAN, "active": active(conn, "cardio")?.is_none(), "created_at": null, "activated_at": null,
        "written_by": null, "answers": null, "sessions": sessions, "next_id": p["next_id"], "revision": p["revision"] })))
}

pub(crate) fn plan(conn: &Connection, id: i64) -> CoreResult<Value> {
    if id == 0 {
        return run_plan(conn)?.ok_or_else(|| CoreError::not_found("programma"));
    }
    let mut p = row(conn, "SELECT id, area, name, created_at, activated_at, answers, written_by FROM activity_plans WHERE id = ?1", [id], "programma")?;
    let answers = p["answers"].as_str().and_then(|t| serde_json::from_str::<Value>(t).ok()).unwrap_or(Value::Null);
    let on = active(conn, p["area"].as_str().unwrap_or(""))? == Some(id);
    p["answers"] = answers;
    p["legacy"] = json!(false);
    p["active"] = json!(on);
    p["sessions"] = json!(sessions_of(conn, id)?);
    Ok(p)
}

fn list(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let only = if a["area"].is_null() { None } else { Some(area_of(a)?) };
    let ids = rows(conn, "SELECT id FROM activity_plans WHERE ?1 IS NULL OR area = ?1 ORDER BY area, created_at DESC, gid", [only])?;
    let mut all = Vec::new();
    for x in &ids {
        all.push(plan(conn, x["id"].as_i64().unwrap_or(0))?);
    }
    if only != Some("mobility") {
        all.extend(run_plan(conn)?);
    }
    // Quello attivo per primo; gli altri restano nel loro ordine.
    all.sort_by_key(|p| p["active"] != true);
    Ok(all.iter().map(|p| {
        let list = p["sessions"].as_array().map(Vec::as_slice).unwrap_or(&[]);
        json!({ "id": p["id"], "area": p["area"], "name": p["name"], "active": p["active"], "legacy": p["legacy"], "created_at": p["created_at"], "activated_at": p["activated_at"],
            "written_by": p["written_by"], "sessions": list.len(), "session_names": list.iter().map(|x| x["name"].clone()).collect::<Vec<_>>(),
            "has_days": list.iter().any(|x| !days_of(&x["weekdays"]).is_empty()) })
    }).collect())
}

// ---------- Controllare e scrivere ----------

/// A quale seduta salvata corrisponde ogni seduta del documento: per id, poi per nome.
fn matched(old: &[Value], new: &[Value]) -> Vec<Option<usize>> {
    let mut taken = HashSet::new();
    let mut out: Vec<Option<usize>> = new.iter().map(|x| x["id"].as_i64().and_then(|id| old.iter().position(|o| o["id"].as_i64() == Some(id))).filter(|k| taken.insert(*k))).collect();
    for (k, x) in new.iter().enumerate() {
        if out[k].is_none() {
            out[k] = (0..old.len()).find(|j| old[*j]["name"] == x["name"] && !taken.contains(j));
            if let Some(j) = out[k] {
                taken.insert(j);
            }
        }
    }
    out
}

/// Un numero facoltativo: assente va bene, scritto male no.
fn number(v: &Value, range: std::ops::RangeInclusive<f64>, wrong: impl Fn() -> CoreError) -> CoreResult<Option<f64>> {
    if v.is_null() {
        return Ok(None);
    }
    v.as_f64().filter(|x| range.contains(x)).map(Some).ok_or_else(wrong)
}

/// Gli esercizi di una seduta di mobilità, nel formato delle sequenze: {name, seconds, sides} più i campi facoltativi del catalogo.
pub(crate) fn clean_items(v: &Value, wrong: impl Fn(&str) -> CoreError) -> CoreResult<Vec<Value>> {
    let list = v.as_array().filter(|l| (1..=60).contains(&l.len())).ok_or_else(|| wrong("servono da 1 a 60 esercizi."))?;
    list.iter().map(|x| {
        let name = x["name"].as_str().map(str::trim).filter(|n| !n.is_empty() && n.chars().count() <= 80).ok_or_else(|| wrong("ogni esercizio ha un nome, al massimo 80 caratteri."))?;
        let secs = x["seconds"].as_i64().filter(|n| (5..=600).contains(n)).ok_or_else(|| wrong("ogni esercizio dura da 5 a 600 secondi."))?;
        let sides = if x["sides"].is_null() { 1 } else { x["sides"].as_i64().filter(|n| (1..=2).contains(n)).ok_or_else(|| wrong("i lati sono 1 o 2."))? };
        let mut out = json!({ "name": name, "seconds": secs, "sides": sides });
        for k in ["key", "zone", "how", "figure"] {
            if let Some(t) = x[k].as_str() {
                out[k] = json!(t.chars().take(300).collect::<String>());
            }
        }
        Ok(out)
    }).collect()
}

/// Controlla un documento e lo restituisce completo, senza scrivere. In una seduta che c'è già, ciò che il documento non nomina
/// resta com'è: «non detto» è diverso da «vuoto», e un'IA che non parla dei giorni non li cancella.
pub(crate) fn clean(conn: &Connection, doc: &Value) -> CoreResult<Value> {
    if !doc.is_object() {
        return Err(CoreError::arg("plan"));
    }
    let id = opt_i(doc, "id").filter(|x| *x != 0);
    let old = id.map(|x| plan(conn, x)).transpose()?;
    let area = match &old {
        Some(o) => {
            if !doc["area"].is_null() && doc["area"] != o["area"] {
                return Err(bad("Un programma non passa dal cardio alla mobilità: creane uno nuovo."));
            }
            area_of(o)?
        }
        None => area_of(doc)?,
    };
    let name = doc["name"].as_str().or_else(|| old.as_ref().and_then(|o| o["name"].as_str())).unwrap_or("").trim().to_string();
    if name.is_empty() || name.chars().count() > 80 {
        return Err(bad("Il programma ha un nome, al massimo 80 caratteri."));
    }
    let before = old.as_ref().and_then(|o| o["sessions"].as_array().cloned()).unwrap_or_default();
    let list = match (&doc["sessions"], &old) {
        (Value::Null, Some(_)) => before.clone(),
        (v, _) => v.as_array().cloned().ok_or_else(|| CoreError::arg("sessions"))?,
    };
    if list.is_empty() || list.len() > MAX_SESSIONS {
        return Err(bad(format!("Il programma ha da 1 a {MAX_SESSIONS} sedute.")));
    }
    let pairs = matched(&before, &list);
    let mut sessions = Vec::new();
    for (k, new) in list.iter().enumerate() {
        let wrong = |what: &str| bad(format!("Seduta {}: {what}", k + 1));
        if !new.is_object() {
            return Err(wrong("non si legge."));
        }
        let had = pairs[k].map(|j| &before[j]);
        let get = |key: &str| new.get(key).cloned().unwrap_or_else(|| had.map_or(Value::Null, |o| o[key].clone()));
        let name = get("name").as_str().unwrap_or("").trim().to_string();
        if name.is_empty() || name.chars().count() > 80 {
            return Err(wrong("il nome è obbligatorio, al massimo 80 caratteri."));
        }
        let (sport, intent) = (get("sport"), get("intent"));
        if area == "cardio" && !SPORTS.iter().any(|x| sport == x.0) {
            return Err(wrong("manca lo sport."));
        }
        if !intent.is_null() && !INTENTS.iter().any(|x| intent == *x) {
            return Err(wrong("il tipo è facile, lunga o intensa."));
        }
        let target_m = number(&get("target_m"), 25.0..=500_000.0, || wrong("la distanza va da 25 metri a 500 km."))?;
        let target_s = number(&get("target_s"), 60.0..=86_400.0, || wrong("la durata va da 1 minuto a 24 ore."))?.map(|x| x.round() as i64);
        let note = get("note").as_str().map(|t| t.trim().chars().take(2000).collect::<String>()).filter(|t| !t.is_empty());
        let items = if area == "mobility" { json!(clean_items(&get("items"), wrong)?) } else { Value::Null };
        let days = weekdays(&get("weekdays")).map_err(|e| wrong(&e.message))?;
        let (sport, intent) = if area == "cardio" { (sport, intent) } else { (Value::Null, Value::Null) };
        sessions.push(json!({ "id": had.map(|o| o["id"].clone()), "name": name, "sport": sport, "intent": intent, "target_m": target_m, "target_s": target_s, "note": note,
            "items": items, "weekdays": days_of(&json!(days)) }));
    }
    let answers = match doc.get("answers") {
        Some(v) if v.is_object() && v.to_string().len() <= 20_000 => v.clone(),
        Some(v) if !v.is_null() => return Err(CoreError::arg("answers")),
        _ => old.as_ref().map_or(Value::Null, |o| o["answers"].clone()),
    };
    Ok(json!({ "id": id, "area": area, "name": name, "answers": answers, "sessions": sessions }))
}

/// Scrive un programma già controllato, aggiornando sul posto le sedute che restano: le registrazioni non perdono il legame, e
/// due dispositivi non finiscono con le sedute doppie.
fn write(conn: &Connection, p: &Value, by: Option<&str>) -> CoreResult<i64> {
    let tx = begin(conn)?;
    let answers = (!p["answers"].is_null()).then(|| p["answers"].to_string());
    let id = match p["id"].as_i64() {
        Some(id) => {
            tx.execute("UPDATE activity_plans SET name = ?1, answers = ?2, written_by = ?3 WHERE id = ?4 AND (name, answers, written_by) IS NOT (?1, ?2, ?3)", (p["name"].as_str(), &answers, by, id))?;
            id
        }
        None => {
            tx.execute("INSERT INTO activity_plans (area, name, created_at, answers, written_by) VALUES (?1,?2,?3,?4,?5)",
                (p["area"].as_str(), p["name"].as_str(), Local::now().format("%Y-%m-%dT%H:%M:%S").to_string(), &answers, by))?;
            tx.last_insert_rowid()
        }
    };
    let list = p["sessions"].as_array().cloned().unwrap_or_default();
    let kept: HashSet<i64> = list.iter().filter_map(|x| x["id"].as_i64()).collect();
    for o in rows(&tx, "SELECT id FROM activity_plan_sessions WHERE plan_id = ?1", [id])? {
        if let Some(x) = o["id"].as_i64().filter(|x| !kept.contains(x)) {
            tx.execute("DELETE FROM activity_plan_sessions WHERE id = ?1", [x])?;
        }
    }
    for (k, x) in list.iter().enumerate() {
        let items = (!x["items"].is_null()).then(|| x["items"].to_string());
        let days = weekdays(&x["weekdays"])?;
        let v = (k as i64 + 1, x["name"].as_str(), x["note"].as_str(), x["sport"].as_str(), x["intent"].as_str(), x["target_m"].as_f64(), x["target_s"].as_i64(), items, days,
            x["id"].as_i64().unwrap_or(id));
        if x["id"].is_null() {
            tx.execute("INSERT INTO activity_plan_sessions (position, name, note, sport, intent, target_m, target_s, items, weekdays, plan_id) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10)", v)?;
        } else {
            tx.execute("UPDATE activity_plan_sessions SET position = ?1, name = ?2, note = ?3, sport = ?4, intent = ?5, target_m = ?6, target_s = ?7, items = ?8, weekdays = ?9
                WHERE id = ?10 AND (position, name, note, sport, intent, target_m, target_s, items, weekdays) IS NOT (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)", v)?;
        }
    }
    tx.commit()?;
    Ok(id)
}

/// `save {id?, area, name, sessions, answers?, activate?, strength_days?, date?, expected?}` → {id, saved, revision, …}: il salvataggio delle schermate.
/// `expected` è la `revision` letta con `get`: se intanto il programma è cambiato risponde `changed` e non scrive niente.
/// `strength_days` [{id, weekdays}] scrive nella stessa volta i giorni scelti per la scheda di pesistica.
fn save(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let tx = begin(conn)?;
    // Il confronto e la scrittura stanno insieme: in mezzo non può scrivere nessuno.
    if let Some(id) = opt_i(a, "id").filter(|x| *x != 0) {
        unchanged(a, || Ok(revised(&tx, id)?["revision"].as_str().unwrap_or("").into()))?;
    }
    let p = clean(&tx, a)?;
    let id = write(&tx, &p, None)?;
    if let Some(days) = a["strength_days"].as_array() {
        week::write_days(&tx, days)?;
    }
    let mut out = json!({ "id": id, "saved": true, "revision": revised(&tx, id)?["revision"] });
    if a["activate"] == true {
        let done = activate(&tx, &json!({ "id": id, "date": a["date"] }))?;
        out["undo"] = done["undo"].clone();
    }
    out["conflicts"] = week::conflicts_now(&tx, date_of(a)?)?;
    tx.commit()?;
    Ok(out)
}

/// `apply {plan, preview?, expected?, date?}`: per l'IA. Senza `preview: false` mostra che cosa cambierebbe; non attiva mai.
/// Per scrivere su un programma che c'è già serve in `expected` la `revision` dell'anteprima: si conferma ciò che si è visto.
fn apply(conn: &Connection, a: &Value) -> CoreResult<Value> {
    // Confronto e scrittura stanno nella stessa transazione.
    let tx = begin(conn)?;
    let conn: &Connection = &tx;
    let p = clean(conn, &a["plan"])?;
    let mut version = Value::Null;
    let date = date_of(a)?;
    let mut changes = Vec::new();
    let name = p["name"].as_str().unwrap_or("");
    let list = p["sessions"].as_array().cloned().unwrap_or_default();
    match p["id"].as_i64() {
        None => changes.push(format!("Crea il programma «{name}» con {} sedute.", list.len())),
        Some(id) => {
            let old = revised(conn, id)?;
            version = old["revision"].clone();
            if a["preview"] == false && a["expected"].is_null() {
                return Err(CoreError::new("invalid_argument", "Per modificare un programma che c’è già serve «expected»: è la «revision» dell’anteprima. Mostra l’anteprima, poi salva."));
            }
            unchanged(a, || Ok(version.as_str().unwrap_or("").to_string()))?;
            if old["name"] != p["name"] {
                changes.push(format!("Rinomina «{}» in «{name}».", old["name"].as_str().unwrap_or("")));
            }
            let had = old["sessions"].as_array().cloned().unwrap_or_default();
            let title = |x: &Value| x["name"].as_str().unwrap_or("").to_string();
            for x in &list {
                match had.iter().find(|o| !x["id"].is_null() && o["id"] == x["id"]) {
                    None => changes.push(format!("Aggiunge la seduta «{}».", title(x))),
                    Some(o) if o != x => changes.push(format!("Modifica la seduta «{}».", title(o))),
                    _ => {}
                }
            }
            for o in had.iter().filter(|o| !list.iter().any(|x| x["id"] == o["id"])) {
                changes.push(format!("Toglie la seduta «{}».", title(o)));
            }
            let order = |v: &[Value]| v.iter().filter(|x| !x["id"].is_null()).map(|x| x["id"].clone()).collect::<Vec<_>>();
            let (was, now) = (order(&had), order(&list));
            if was.iter().filter(|x| now.contains(x)).ne(now.iter()) {
                changes.push("Cambia l'ordine delle sedute.".into());
            }
        }
    }
    let over = week::Over { plan: Some(p.clone()), ..Default::default() };
    let conflicts = week::open(conn, date, &over)?;
    if a["preview"] != false {
        return Ok(json!({ "preview": true, "saved": false, "changes": changes, "plan": p, "revision": version, "conflicts": conflicts }));
    }
    let id = write(conn, &p, opt_s(a, "written_by").as_deref())?;
    let out = json!({ "preview": false, "saved": true, "id": id, "revision": revised(conn, id)?["revision"], "changes": changes, "conflicts": conflicts });
    tx.commit()?;
    Ok(out)
}

// ---------- Attivare e annullare ----------

/// Adesso, sempre dopo ogni attivazione che c'è già: vale il più recente, anche con due tocchi nello stesso istante.
fn stamp(conn: &Connection) -> CoreResult<String> {
    const F: &str = "%Y-%m-%dT%H:%M:%S%.3f";
    let now = Local::now().format(F).to_string();
    let last: Option<String> = conn.query_row("SELECT MAX(activated_at) FROM activity_plans", [], |r| r.get(0))?;
    Ok(match last {
        Some(l) if l >= now => NaiveDateTime::parse_from_str(&l, "%Y-%m-%dT%H:%M:%S%.f").map_or(now, |t| (t + Duration::milliseconds(1)).format(F).to_string()),
        _ => now,
    })
}

/// `activate {id, area?, preview?, date?}` → {active, name, message, previous, undo, conflicts}. Vale da subito, anche se nascono
/// conflitti. `area: "strength"` attiva una scheda. `id: 0` con l'area spegne il programma: per il cardio torna il piano di corsa.
/// `undo` sono gli argomenti di `undo_activate`; vuoto se era già attivo.
pub(crate) fn activate(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let (id, date, preview) = (i(a, "id")?, date_of(a)?, a["preview"] == true);
    if a["area"] == "strength" {
        let name: String = conn.query_row("SELECT name FROM programs WHERE id = ?1", [id], |r| r.get(0)).optional()?.ok_or_else(|| CoreError::not_found("scheda"))?;
        let was = rows(conn, "SELECT id, name FROM programs WHERE active = 1 ORDER BY id LIMIT 1", [])?.into_iter().next().unwrap_or(Value::Null);
        if preview {
            let over = week::Over { program: Some(id), ..Default::default() };
            return Ok(json!({ "preview": true, "active": id, "name": name, "previous": was, "conflicts": week::open(conn, date, &over)? }));
        }
        let tx = begin(conn)?;
        let same = was["id"].as_i64() == Some(id);
        crate::program::activate(&tx, id)?;
        let conflicts = week::conflicts_now(&tx, date)?;
        tx.commit()?;
        let undo = if same { Value::Null } else { json!({ "area": "strength", "now": id, "program_id": was["id"] }) };
        return Ok(json!({ "active": id, "name": name, "message": format!("Ora segui «{name}»."), "previous": was, "undo": undo, "conflicts": conflicts }));
    }
    let (area, name) = if id == 0 {
        let area = area_of(a)?;
        (area, if area == "cardio" { run_plan(conn)?.map(|_| RUN_PLAN.to_string()) } else { None })
    } else {
        let p = plan(conn, id)?;
        if !a["area"].is_null() && a["area"] != p["area"] {
            return Err(CoreError::arg("area"));
        }
        (area_of(&p)?, opt_s(&p, "name"))
    };
    let was = active(conn, area)?.map(|x| row(conn, "SELECT id, name FROM activity_plans WHERE id = ?1", [x], "programma")).transpose()?;
    if preview {
        let over = if id == 0 { week::Over { off: Some(area), ..Default::default() } } else { week::Over { plan: Some(plan(conn, id)?), ..Default::default() } };
        return Ok(json!({ "preview": true, "active": id, "name": name, "previous": was, "conflicts": week::open(conn, date, &over)? }));
    }
    let tx = begin(conn)?;
    let mut items = Vec::new();
    // Già attivo da solo: il giro non riparte.
    let on: Vec<i64> = rows(&tx, "SELECT id FROM activity_plans WHERE area = ?1 AND activated_at IS NOT NULL", [area])?.iter().filter_map(|r| r["id"].as_i64()).collect();
    if on != [id] && !(id == 0 && on.is_empty()) {
        let at = stamp(&tx)?;
        for r in rows(&tx, "SELECT id, activated_at FROM activity_plans WHERE area = ?1 AND (activated_at IS NOT NULL OR id = ?2) ORDER BY id", (area, id))? {
            let now = (r["id"].as_i64() == Some(id)).then_some(at.as_str());
            tx.execute("UPDATE activity_plans SET activated_at = ?1 WHERE id = ?2", (now, r["id"].as_i64()))?;
            items.push(json!({ "id": r["id"], "before": r["activated_at"], "after": now }));
        }
    }
    let conflicts = week::conflicts_now(&tx, date)?;
    tx.commit()?;
    let message = match &name {
        Some(n) => format!("Ora segui «{n}»."),
        None => "Nessun programma attivo.".to_string(),
    };
    let undo = if items.is_empty() { Value::Null } else { json!({ "area": area, "items": items }) };
    Ok(json!({ "active": id, "name": name, "message": message, "previous": was, "undo": undo, "conflicts": conflicts }))
}

/// `undo_activate {area, items, created?, created_revision?}` (o `{area: "strength", now, program_id}`): ciò che `activate` ha dato in `undo`.
/// Se intanto è cambiato ancora, non tocca nulla.
fn undo_activate(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let changed = || CoreError::new("changed", "Intanto hai cambiato programma: non ho toccato nulla.");
    let tx = begin(conn)?;
    if a["area"] == "strength" {
        let now: Option<i64> = tx.query_row("SELECT id FROM programs WHERE active = 1 ORDER BY id LIMIT 1", [], |r| r.get(0)).optional()?;
        if now != Some(i(a, "now")?) {
            return Err(changed());
        }
        match opt_i(a, "program_id") {
            Some(id) => {
                if !tx.query_row("SELECT EXISTS(SELECT 1 FROM programs WHERE id = ?1)", [id], |r| r.get::<_, bool>(0))? {
                    return Err(changed());
                }
                crate::program::activate(&tx, id)?
            }
            None => {
                tx.execute("UPDATE programs SET active = 0 WHERE active = 1", [])?;
            }
        }
    } else {
        for x in a["items"].as_array().filter(|l| !l.is_empty()).ok_or_else(|| CoreError::arg("items"))? {
            let n = tx.execute("UPDATE activity_plans SET activated_at = ?1 WHERE id = ?2 AND activated_at IS ?3", (x["before"].as_str(), x["id"].as_i64(), x["after"].as_str()))?;
            if n != 1 {
                return Err(changed());
            }
        }
        // «Ricomincia» aveva creato la copia del piano di corsa: se nessuno l'ha usata né cambiata, va via anche lei.
        let same = |id: i64| -> CoreResult<bool> { Ok(a["created_revision"].is_string() && revised(&tx, id)?["revision"] == a["created_revision"]) };
        if let Some(id) = opt_i(a, "created").map(|id| same(id).map(|s| s.then_some(id))).transpose()?.flatten() {
            tx.execute("DELETE FROM activity_plans WHERE id = ?1 AND NOT EXISTS (SELECT 1 FROM workouts w JOIN activity_plan_sessions x ON x.id = w.plan_session_id WHERE x.plan_id = ?1)", [id])?;
        }
    }
    tx.commit()?;
    Ok(json!({ "undone": true }))
}

// ---------- Partire da ciò che c'è ----------

/// `base {source: "run_plan"|"plan"|"routine"|"ready", id?, key?}` → una bozza da passare a `save`. Non scrive: l'originale resta com'è.
fn base(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let source = s(a, "source")?;
    let strip = |p: Value, name: String| {
        let sessions: Vec<Value> = p["sessions"].as_array().into_iter().flatten().map(|x| json!({ "name": x["name"], "sport": x["sport"], "intent": x["intent"], "target_m": x["target_m"],
            "target_s": x["target_s"], "note": x["note"], "items": x["items"], "weekdays": x["weekdays"] })).collect();
        json!({ "area": p["area"], "name": name, "answers": p["answers"], "sessions": sessions })
    };
    if source == "run_plan" {
        return Ok(strip(plan(conn, 0)?, RUN_PLAN.into()));
    }
    if source == "plan" {
        let p = plan(conn, i(a, "id")?)?;
        let name: String = format!("{} (copia)", p["name"].as_str().unwrap_or("")).chars().take(80).collect();
        return Ok(strip(p, name));
    }
    let r = routine(conn, a)?;
    Ok(json!({ "area": "mobility", "name": r["name"], "answers": null, "sessions": [{ "name": r["name"], "sport": null, "intent": null, "target_m": null, "target_s": null, "note": null, "items": r["items"], "weekdays": [] }] }))
}

/// Una sequenza propria (`id`) o pronta (`key`): {name, items}.
pub(crate) fn routine(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let r = match opt_i(a, "id") {
        Some(id) => {
            let mut r = row(conn, "SELECT name, items FROM stretch_routines WHERE id = ?1", [id], "sequenza")?;
            let items = r["items"].as_str().and_then(|t| serde_json::from_str::<Value>(t).ok()).unwrap_or(Value::Null);
            r["items"] = items;
            r
        }
        None => {
            let key = s(a, "key")?;
            let all = dispatch(conn, "training.stretch.library", &json!({}))?;
            all.as_array().into_iter().flatten().find(|x| x["key"] == key).cloned().ok_or_else(|| CoreError::not_found("sequenza"))?
        }
    };
    let items = clean_items(&r["items"], |m| bad(format!("Sequenza: {m}")))?;
    Ok(json!({ "name": r["name"], "items": items }))
}

/// `restart_run {date?}`: ricomincia il piano di corsa finito. Ne attiva una copia, che si ripete: il piano, le corse già fatte e il
/// loro legame non cambiano, e una versione vecchia dell'app continua a vederli.
fn restart_run(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let mut draft = base(conn, &json!({ "source": "run_plan" }))?;
    draft["answers"] = json!({ "source": "run_plan" });
    let p = clean(conn, &draft)?;
    let tx = begin(conn)?;
    let id = write(&tx, &p, None)?;
    let mut out = activate(&tx, &json!({ "id": id, "date": a["date"] }))?;
    out["undo"]["created"] = json!(id);
    out["undo"]["created_revision"] = revised(&tx, id)?["revision"].clone();
    tx.commit()?;
    Ok(out)
}

// ---------- Prossima seduta ----------

struct Round {
    /// Fatte in questo giro.
    done: HashSet<i64>,
    /// Fatte nel giorno chiesto.
    today: HashSet<i64>,
    /// Giri conclusi dall'attivazione.
    closed: i64,
}

/// Il giro, ricavato dalle registrazioni legate al programma, dal giorno dell'attivazione in poi.
fn round(conn: &Connection, plan: i64, date: NaiveDate) -> CoreResult<Round> {
    let mut out = Round { done: HashSet::new(), today: HashSet::new(), closed: 0 };
    let all: HashSet<i64> = rows(conn, "SELECT id FROM activity_plan_sessions WHERE plan_id = ?1", [plan])?.iter().filter_map(|r| r["id"].as_i64()).collect();
    let since: Option<String> = conn.query_row("SELECT substr(activated_at, 1, 10) FROM activity_plans WHERE id = ?1", [plan], |r| r.get(0))?;
    let Some(since) = since else { return Ok(out) };
    let day = date.to_string();
    // Una registrazione a cui poi si è cambiato sport non conta più per quella seduta.
    let list = rows(conn, &format!("SELECT x.id, substr(w.started_at, 1, 10) AS day FROM workouts w JOIN activity_plan_sessions x ON x.id = w.plan_session_id
        WHERE x.plan_id = ?1 AND w.status = 'done' AND substr(w.started_at, 1, 10) BETWEEN ?2 AND ?3 AND (x.sport IS NULL OR x.sport = {SPORT_OF}) ORDER BY w.started_at, w.gid"), (plan, &since, &day))?;
    for r in &list {
        let Some(id) = r["id"].as_i64() else { continue };
        if r["day"] == day.as_str() {
            out.today.insert(id);
        }
        out.done.insert(id);
        if all.is_subset(&out.done) {
            out.done.clear();
            out.closed += 1;
        }
    }
    Ok(out)
}

/// Le registrazioni di uno sport negli ultimi 30 giorni, `date` compreso: [(secondi, metri)].
pub(crate) fn recent(conn: &Connection, sport: &str, date: NaiveDate) -> CoreResult<Vec<(i64, Option<f64>)>> {
    let from = (date - Duration::days(30)).to_string();
    Ok(rows(conn, &format!("SELECT w.duration_s, w.distance_m FROM workouts w WHERE w.status = 'done' AND w.kind IN ('run', 'cardio') AND {SPORT_OF} = ?1
        AND substr(w.started_at, 1, 10) BETWEEN ?2 AND ?3 AND w.duration_s > 0 ORDER BY w.started_at, w.gid"), (sport, from, date.to_string()))?
        .iter().map(|r| (r["duration_s"].as_f64().unwrap_or(0.0).round() as i64, r["distance_m"].as_f64().filter(|m| *m > 0.0))).collect())
}

/// La corsa più lunga degli ultimi 30 giorni: (secondi, metri).
pub(crate) fn longest(list: &[(i64, Option<f64>)]) -> (Option<i64>, Option<f64>) {
    (list.iter().map(|x| x.0).max(), list.iter().filter_map(|x| x.1).fold(None, |m: Option<f64>, x| Some(m.map_or(x, |y| y.max(x)))))
}

pub(crate) fn km(m: f64) -> String {
    let t = format!("{:.1}", m / 1000.0);
    t.strip_suffix(".0").map_or_else(|| t.replace('.', ","), str::to_string)
}

/// A giro finito, un lungo un poco più lungo: solo una proposta, e solo se l'ultima volta è stato fatto per intero.
fn grow(conn: &Connection, sessions: &[Value], date: NaiveDate) -> CoreResult<Value> {
    let Some(x) = sessions.iter().find(|x| x["intent"] == "long") else { return Ok(Value::Null) };
    let last = rows(conn, "SELECT duration_s, distance_m FROM workouts WHERE plan_session_id = ?1 AND status = 'done' AND substr(started_at, 1, 10) <= ?2 ORDER BY started_at DESC, gid DESC LIMIT 1",
        (x["id"].as_i64(), date.to_string()))?.into_iter().next().unwrap_or(Value::Null);
    let limit = if x["sport"] == "run" { longest(&recent(conn, "run", date)?) } else { (None, None) };
    // Il 2% di tolleranza: 7,95 km al posto di 8 sono il lungo di 8.
    let made = |k: &str, target: f64| last[k].as_f64().is_some_and(|v| v >= target * 0.98);
    if let Some(from) = x["target_m"].as_f64() {
        let to = (from * 1.1).min(limit.1.map_or(f64::MAX, |m| m * 1.1));
        let to = (to / 100.0 + 1e-6).floor() * 100.0;
        return Ok(if made("distance_m", from) && to > from {
            json!({ "session_id": x["id"], "field": "target_m", "from": from, "to": to, "text": format!("Vuoi allungare «{}» da {} a {} km?", x["name"].as_str().unwrap_or(""), km(from), km(to)) })
        } else { Value::Null });
    }
    let Some(from) = x["target_s"].as_i64() else { return Ok(Value::Null) };
    let to = (from as f64 * 1.1).min(limit.0.map_or(f64::MAX, |v| v as f64 * 1.1));
    let to = (to / 60.0 + 1e-6).floor() as i64 * 60;
    Ok(if made("duration_s", from as f64) && to > from {
        json!({ "session_id": x["id"], "field": "target_s", "from": from, "to": to, "text": format!("Vuoi allungare «{}» da {} a {} minuti?", x["name"].as_str().unwrap_or(""), from / 60, to / 60) })
    } else { Value::Null })
}

/// `next {area, date?}` → {plan, session, today, done_ids, sessions, rounds, grow, finished, choices}; `null` senza programma.
/// Con i giorni è la seduta di oggi, se oggi non è già fatta; altrimenti la prima non fatta nel giro. Mai «saltata».
fn next(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let (area, date) = (area_of(a)?, date_of(a)?);
    let Some(id) = active(conn, area)? else {
        let Some(p) = (if area == "cardio" { run_plan(conn)? } else { None }) else { return Ok(Value::Null) };
        let list = p["sessions"].as_array().cloned().unwrap_or_default();
        let session = list.iter().find(|x| x["id"] == p["next_id"]).cloned();
        let done: Vec<Value> = list.iter().filter(|x| x["done_count"] != 0).map(|x| x["id"].clone()).collect();
        // Il piano di corsa finito non riparte da solo: sceglie la persona.
        let choices = if session.is_none() { json!([{ "id": "restart", "label": "Ricomincia il piano" }, { "id": "generate", "label": "Genera una nuova programmazione" }]) } else { json!([]) };
        return Ok(json!({ "plan": { "id": 0, "name": p["name"], "area": area, "legacy": true }, "finished": session.is_none(), "session": session, "today": false, "done_ids": done,
            "sessions": list, "rounds": 0, "grow": null, "choices": choices }));
    };
    let p = plan(conn, id)?;
    let list = p["sessions"].as_array().cloned().unwrap_or_default();
    let r = round(conn, id, date)?;
    let has = |set: &HashSet<i64>, x: &Value| x["id"].as_i64().is_some_and(|n| set.contains(&n));
    let wd = week::weekday(date);
    let todays = list.iter().find(|x| days_of(&x["weekdays"]).contains(&wd) && !has(&r.today, x));
    let session = todays.or_else(|| list.iter().find(|x| !has(&r.done, x) && !has(&r.today, x))).or_else(|| list.iter().find(|x| !has(&r.done, x)));
    let done: Vec<Value> = list.iter().filter(|x| has(&r.done, x)).map(|x| x["id"].clone()).collect();
    let more = if r.done.is_empty() && r.closed > 0 { grow(conn, &list, date)? } else { Value::Null };
    Ok(json!({ "plan": { "id": id, "name": p["name"], "area": area, "legacy": false }, "finished": false, "session": session, "today": todays.is_some(), "done_ids": done,
        "sessions": list, "rounds": r.closed, "grow": more, "choices": [] }))
}

// ---------- Legare una registrazione a una seduta ----------

/// Una registrazione che può appartenere a un programma, con la sua area.
fn recorded(conn: &Connection, workout: i64) -> CoreResult<(Value, &'static str)> {
    let w = row(conn, &format!("SELECT w.id, w.kind, w.status, w.plan_session_id, substr(w.started_at, 1, 10) AS day, {SPORT_OF} AS sport FROM workouts w WHERE w.id = ?1"), [workout], "attività")?;
    let area = if w["kind"] == "stretch" { "mobility" } else { "cardio" };
    if w["status"] != "done" || !["run", "cardio", "stretch"].iter().any(|k| w["kind"] == *k) {
        return Err(bad("Questa attività non si lega a un programma."));
    }
    Ok((w, area))
}

/// `suggest {workout_id}` → {session, question} se una seduta non fatta del programma attivo ha lo stesso sport, altrimenti `null`.
/// È solo una domanda: il legame lo scrive `link`, dopo un sì.
fn suggest(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let (w, area) = recorded(conn, i(a, "workout_id")?)?;
    let Some(id) = active(conn, area)?.filter(|_| w["plan_session_id"].is_null()) else { return Ok(Value::Null) };
    let day = NaiveDate::parse_from_str(w["day"].as_str().unwrap_or(""), "%Y-%m-%d").map_err(|_| CoreError::arg("workout_id"))?;
    let done = round(conn, id, day)?.done;
    let list = sessions_of(conn, id)?;
    let fits: Vec<&Value> = list.iter().filter(|x| (area == "mobility" || x["sport"] == w["sport"]) && x["id"].as_i64().is_some_and(|n| !done.contains(&n))).collect();
    let pick = fits.iter().find(|x| days_of(&x["weekdays"]).contains(&week::weekday(day))).or(fits.first());
    Ok(pick.map_or(Value::Null, |x| json!({ "session": x, "question": format!("Era «{}»?", x["name"].as_str().unwrap_or("")) })))
}

/// `link {workout_id, session_id}`: lega una registrazione a una seduta del suo sport; `session_id` null la slega.
fn link(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let (w, area) = recorded(conn, i(a, "workout_id")?)?;
    let session = opt_i(a, "session_id");
    if let Some(x) = session {
        let r = row(conn, "SELECT x.sport, p.area FROM activity_plan_sessions x JOIN activity_plans p ON p.id = x.plan_id WHERE x.id = ?1", [x], "seduta")?;
        if r["area"] != area || area == "cardio" && r["sport"] != w["sport"] {
            return Err(bad("La seduta è di un altro sport."));
        }
    }
    conn.execute("UPDATE workouts SET plan_session_id = ?1 WHERE id = ?2 AND plan_session_id IS NOT ?1", (session, w["id"].as_i64()))?;
    Ok(json!({ "linked": session.is_some() }))
}

fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        "list" => list(conn, a),
        // { id } oppure { area }: il programma attivo dell'area, `null` se non c'è.
        "get" => match opt_i(a, "id") {
            Some(id) => revised(conn, id),
            None => {
                let area = area_of(a)?;
                match active(conn, area)? {
                    Some(id) => revised(conn, id),
                    None if area == "cardio" => Ok(run_plan(conn)?.unwrap_or(Value::Null)),
                    None => Ok(Value::Null),
                }
            }
        },
        "next" => next(conn, a),
        "generate" => crate::plans_guide::generate(conn, a),
        "save" => save(conn, a),
        "apply" => apply(conn, a),
        "activate" => activate(conn, a),
        "undo_activate" => undo_activate(conn, a),
        "base" => base(conn, a),
        "restart_run" => restart_run(conn, a),
        "suggest" => suggest(conn, a),
        "link" => link(conn, a),
        "delete" => {
            // Le sedute vanno via con il programma; le registrazioni restano, senza il legame.
            if conn.execute("DELETE FROM activity_plans WHERE id = ?1", [i(a, "id")?])? == 0 {
                return Err(CoreError::not_found("programma"));
            }
            Ok(json!({ "deleted": true }))
        }
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: plans.{cmd}"))),
    }
}

#[cfg(test)]
#[path = "plans_tests.rs"]
mod tests;
