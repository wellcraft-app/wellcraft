//! Gli avvisi di visite, scadenze, farmaci e Diario: che cosa suona, quando, con quali parole.
//! Regole di `HealthReminders`, `MedicineAlert` e `MoreReminders` (apple/App), dal lato del Mac: gli altri promemoria li dà il telefono.
//! Windows non ha avvisi che si ripetono da soli: ogni ripetizione è un avviso con il suo giorno, rimesso a ogni apertura e a ogni modifica.
//! Qui si decide e basta; li consegna a Windows `windows/app/src/avvisi.rs`.

use chrono::{Datelike, Duration, NaiveDate, NaiveDateTime, NaiveTime, Timelike};
use serde_json::{json, Value};
use std::collections::{BTreeMap, HashSet};
use std::path::PathBuf;
use wellcraft_core::CoreError;

/// Quanto lontano si guarda per il Diario e gli incoraggiamenti.
const AHEAD: i64 = 180;
/// Windows ne tiene 4096 per programma.
const MOST_DOSES: usize = 300;

/// Una dose come l'ha scritta la persona: la voce, il giorno e l'orario previsti.
#[derive(Debug, Clone, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct Dose {
    pub id: i64,
    pub day: String,
    pub time: String,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Alert {
    pub id: String,
    pub title: String,
    pub body: String,
    pub at: NaiveDateTime,
    /// Solo farmaci e integratori. Con una dose sola l'avviso ha il tasto «Preso».
    pub doses: Vec<Dose>,
}

/// Una lettura non riuscita non è «niente da ricordare»: l'errore ferma il piano, e gli avvisi già programmati restano.
type Read<T> = Result<T, CoreError>;
type Ask<'a> = &'a dyn Fn(&str, Value) -> Read<Value>;

fn core(cmd: &str, args: Value) -> Read<Value> {
    wellcraft_core::call(cmd, &args)
}
fn pref(ask: Ask, key: &str) -> Read<Option<String>> {
    Ok(match &ask("settings.get", json!({ "key": key }))?["value"] {
        Value::Null => None,
        Value::String(s) => Some(s.clone()),
        other => Some(other.to_string()),
    })
}
fn on(ask: Ask, key: &str, or: bool) -> Read<bool> {
    Ok(pref(ask, key)?.map_or(or, |v| ["1", "true", "yes"].contains(&v.as_str())))
}
fn text(v: &Value) -> &str {
    v.as_str().unwrap_or("")
}
fn list(v: &Value) -> &[Value] {
    v.as_array().map_or(&[], Vec::as_slice)
}
fn moment(s: &str) -> Option<NaiveDateTime> {
    let s = s.replace(' ', "T");
    s.get(..16).and_then(|p| NaiveDateTime::parse_from_str(p, "%Y-%m-%dT%H:%M").ok()).or_else(|| day(&s)?.and_hms_opt(0, 0, 0))
}
fn day(s: &str) -> Option<NaiveDate> {
    NaiveDate::parse_from_str(s.get(..10)?, "%Y-%m-%d").ok()
}
fn clock(s: &str) -> Option<NaiveTime> {
    let (h, m) = s.split_once(':')?;
    NaiveTime::from_hms_opt(h.parse().ok()?, m.parse().ok()?, 0)
}

/// Se l'ora cade nelle ore di silenzio, l'avviso slitta alla fine.
pub fn out_of_quiet(time: NaiveTime, from: &str, to: &str) -> NaiveTime {
    let (Some(a), Some(b)) = (clock(from), clock(to)) else { return time };
    let quiet = if a < b { time >= a && time < b } else { a != b && (time >= a || time < b) };
    if quiet { b } else { time }
}

/// Lo stesso per un giorno preciso. Se alla fine del silenzio mancasse meno di mezz'ora all'impegno, arriva un minuto prima che il
/// silenzio cominci; se quel momento è già passato, meglio tardi che mai.
fn move_out(at: NaiveDateTime, limit: NaiveDateTime, now: NaiveDateTime, from: &str, to: &str) -> NaiveDateTime {
    let t = out_of_quiet(at.time(), from, to);
    if t == at.time() {
        return at;
    }
    let mut end = at.date().and_time(t);
    if end <= at { end += Duration::days(1) }
    if end <= limit - Duration::minutes(30) {
        return end;
    }
    let Some(start) = clock(from) else { return end };
    let mut begin = at.date().and_time(start);
    if begin > at { begin -= Duration::days(1) }
    let early = begin - Duration::minutes(1);
    if early > now || end >= limit { early } else { end }
}

const GIORNI: [&str; 7] = ["lunedì", "martedì", "mercoledì", "giovedì", "venerdì", "sabato", "domenica"];
const DAYS: [&str; 7] = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"];
const MESI: [&str; 12] = ["gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto", "settembre", "ottobre", "novembre", "dicembre"];
const MONTHS: [&str; 12] = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];

fn month(d: NaiveDate, it: bool) -> &'static str {
    (if it { MESI } else { MONTHS })[d.month0() as usize]
}
fn upper(s: &str) -> String {
    let mut c = s.chars();
    c.next().map_or(String::new(), |f| f.to_uppercase().chain(c).collect())
}

/// Le parole che gli avvisi dicono da sé: le stesse del catalogo.
fn say(it: bool, key: &'static str) -> &'static str {
    if it {
        return key;
    }
    match key {
        "Promemoria" => "Reminder",
        "Promemoria · Salute" => "Reminders · Health",
        "Hai un promemoria in WellCraft" => "You have a reminder in WellCraft",
        "Apri WellCraft per continuare a ricevere i tuoi promemoria" => "Open WellCraft to keep getting your reminders",
        "Preso" => "Taken",
        "Una seduta breve conta più di nessuna seduta." => "A short session counts more than no session.",
        "Hai costruito una buona abitudine: oggi basta poco per tenerla." => "You’ve built a good habit: a little is enough to keep it today.",
        other => other,
    }
}
pub fn taken(it: bool) -> &'static str {
    say(it, "Preso")
}

/// Farmaci e integratori: gli orari scritti dalla persona, un avviso per momento. Ciò che è già segnato «Preso» non suona.
/// Oltre `room` l'ultimo avviso dice di aprire WellCraft: non si smette in silenzio.
pub fn doses(items: &[Value], now: NaiveDateTime, from: &str, to: &str, room: usize, marked: &HashSet<Dose>, it: bool) -> Vec<Alert> {
    let mut all: Vec<Alert> = vec![];
    for m in items {
        let id = m["id"].as_i64().unwrap_or(0);
        let body = m["name"].as_str().map_or_else(|| say(it, "Hai un promemoria in WellCraft").to_string(), String::from);
        let days: HashSet<i64> = list(&m["days"]).iter().filter_map(Value::as_i64).collect();
        let daily = days.is_empty() || days.len() == 7;
        let (starts, ends) = (day(text(&m["starts"])), day(text(&m["ends"])));
        // `late`: chiesto alle 23, arriva quando il silenzio finisce, cioè il giorno dopo.
        let times: Vec<(NaiveTime, String, i64)> = list(&m["times"]).iter().filter_map(|t| {
            let asked = clock(text(t))?;
            let real = out_of_quiet(asked, from, to);
            Some((real, text(t).to_string(), i64::from(real < asked)))
        }).collect();
        // Da ieri: un orario che il silenzio ha portato a stamattina appartiene al giorno prima.
        let mut d = (now.date() - Duration::days(1)).max(starts.unwrap_or(NaiveDate::MIN));
        let mut at: BTreeMap<NaiveDateTime, Vec<Dose>> = BTreeMap::new();
        for _ in 0..400 {
            if at.len() > room || ends.is_some_and(|e| d > e) { break }
            if daily || days.contains(&i64::from(d.weekday().number_from_monday())) {
                for (real, asked, late) in &times {
                    let dose = Dose { id, day: d.to_string(), time: asked.clone() };
                    let f = (d + Duration::days(*late)).and_time(*real);
                    if f > now && !marked.contains(&dose) && !ends.is_some_and(|e| f.date() > e) {
                        at.entry(f).or_default().push(dose);
                    }
                }
            }
            d += Duration::days(1);
        }
        all.extend(at.into_iter().map(|(f, doses)| Alert { id: format!("med.{id}.{}", f.format("%Y%m%d%H%M")), title: say(it, "Promemoria").into(), body: body.clone(), at: f, doses }));
    }
    all.sort_by(|a, b| (a.at, &a.id).cmp(&(b.at, &b.id)));
    if all.len() > room {
        all.truncate(room);
        if let Some(last) = all.last_mut() {
            *last = Alert { id: "med.more".into(), body: say(it, "Apri WellCraft per continuare a ricevere i tuoi promemoria").into(), doses: vec![], ..last.clone() };
        }
    }
    all
}

/// Le dosi segnate negli ultimi trenta giorni: bastano per gli avvisi da suonare e per quelli già sullo schermo.
pub fn marked(now: NaiveDateTime) -> Read<HashSet<Dose>> {
    marked_by(&core, now)
}
fn marked_by(ask: Ask, now: NaiveDateTime) -> Read<HashSet<Dose>> {
    let from = (now.date() - Duration::days(30)).to_string();
    Ok(list(&ask("health.medicines.history", json!({ "from": from }))?).iter().filter(|x| !text(&x["time"]).is_empty())
        .map(|x| Dose { id: x["medicine_id"].as_i64().unwrap_or(0), day: text(&x["date"]).into(), time: text(&x["time"]).into() }).collect())
}

/// Tutto ciò che deve suonare da adesso in poi, su questo computer.
pub fn plan(now: NaiveDateTime, it: bool) -> Read<Vec<Alert>> {
    plan_by(&core, now, it)
}
fn plan_by(ask: Ask, now: NaiveDateTime, it: bool) -> Read<Vec<Alert>> {
    if !on(ask, "reminders.enabled", true)? {
        return Ok(vec![]);
    }
    let from = pref(ask, "reminders.quiet_from")?.unwrap_or_else(|| "22:00".into());
    let to = pref(ask, "reminders.quiet_to")?.unwrap_or_else(|| "08:00".into());
    let health = say(it, "Promemoria · Salute");
    let mut out = vec![];
    for a in list(&ask("health.appointments.list", json!({ "when": "future", "now": now.format("%Y-%m-%dT%H:%M").to_string() }))?) {
        let (Some(start), Some(wanted)) = (moment(text(&a["starts_at"])), moment(text(&a["reminder_at"]))) else { continue };
        let at = move_out(wanted, start, now, &from, &to);
        // Conta quando suona: l'ora chiesta può essere già passata mentre il silenzio la tiene ancora in attesa.
        if at <= now { continue }
        let names = if it { GIORNI } else { DAYS };
        let when = format!("{} {} {}, {}", upper(names[start.weekday().num_days_from_monday() as usize]), start.day(), month(start.date(), it), start.format("%H:%M"));
        let place = text(&a["place"]);
        let body = format!("{} · {when}{}", text(&a["title"]), if place.is_empty() { String::new() } else { format!(" · {place}") });
        out.push(Alert { id: format!("appt.{}", a["id"]), title: health.into(), body, at, doses: vec![] });
    }
    if pref(ask, "reminders.deadlines")?.as_deref() != Some("false") {
        for d in list(&ask("health.deadlines.list", json!({}))?) {
            let (Some(due), Some(before)) = (moment(text(&d["due"])), d["remind_days"].as_i64().filter(|n| *n > 0)) else { continue };
            if !d["done_at"].is_null() { continue }
            let Some(nine) = (due - Duration::days(before)).date().and_hms_opt(9, 0, 0) else { continue };
            let at = move_out(nine, due, now, &from, &to);
            if at <= now { continue }
            let q = due.date();
            let when = match (d["precision"] == "month", it) {
                (true, true) => format!("scade a {} {}", month(q, it), q.year()),
                (true, false) => format!("due in {} {}", month(q, it), q.year()),
                (false, true) => format!("scade il {} {} {}", q.day(), month(q, it), q.year()),
                (false, false) => format!("due on {} {} {}", q.day(), month(q, it), q.year()),
            };
            out.push(Alert { id: format!("dl.{}", d["id"]), title: health.into(), body: format!("{} · {when}", text(&d["title"])), at, doses: vec![] });
        }
    }
    let items = ask("health.medicines.reminders", json!({ "today": now.date().to_string(), "device": "mac" }))?;
    out.extend(doses(list(&items), now, &from, &to, MOST_DOSES, &marked_by(ask, now)?, it));

    let mut every = |id: String, title: String, body: String, time: NaiveTime, days: &[i64]| {
        let real = out_of_quiet(time, &from, &to);
        // Come per i farmaci: chiesto lunedì alle 23, con il silenzio fino alle 8 suona martedì. Il giorno scelto resta lunedì.
        let late = Duration::days(i64::from(real < time));
        for n in -1..AHEAD {
            let d = now.date() + Duration::days(n);
            let at = (d + late).and_time(real);
            if at > now && (days.is_empty() || days.contains(&i64::from(d.weekday().number_from_monday()))) {
                out.push(Alert { id: format!("{id}.{}", d.format("%Y%m%d")), title: title.clone(), body: body.clone(), at, doses: vec![] });
            }
        }
    };
    if on(ask, "areas.mind", true)? {
        for r in list(&ask("settings.reminders.list", json!({}))?) {
            // `lead_days` 1 è il computer, 2 il telefono (`JournalReminders.here`).
            if !text(&r["kind"]).starts_with("mind_") || r["lead_days"] != 1 || r["enabled"] != true { continue }
            let Some(time) = clock(text(&r["time"])) else { continue };
            let days: Vec<i64> = text(&r["weekdays"]).split(',').filter_map(|d| d.trim().parse().ok()).collect();
            let title = text(&r["title"]);
            let body = text(&r["body"]).trim_matches(['«', '»']);
            every(format!("r.{}", r["id"]), title.into(), if body.is_empty() { title } else { body }.into(), time, &days);
        }
    }
    if on(ask, "reminders.encourage", false)? {
        // Al massimo due a settimana: martedì e sabato.
        let six = NaiveTime::from_hms_opt(18, 0, 0).unwrap_or_default();
        every("enc.0".into(), "WellCraft".into(), say(it, "Una seduta breve conta più di nessuna seduta.").into(), six, &[2]);
        every("enc.1".into(), "WellCraft".into(), say(it, "Hai costruito una buona abitudine: oggi basta poco per tenerla.").into(), six, &[6]);
    }
    out.sort_by(|a, b| a.at.cmp(&b.at));
    Ok(out)
}

/// L'impronta del piano: se non cambia, gli avvisi già dati a Windows restano. Comprende le dosi: due orari diversi possono suonare alla stessa
/// ora, dopo il silenzio, e «Preso» deve segnare quello giusto.
pub fn print(plan: &[Alert]) -> u64 {
    use std::hash::{Hash, Hasher};
    let mut h = std::collections::hash_map::DefaultHasher::new();
    for a in plan {
        (&a.id, &a.title, &a.body, a.at, &a.doses).hash(&mut h);
    }
    h.finish()
}

/// Consegna gli avvisi a Windows, uno per uno: un rifiuto non ferma gli altri. Risponde con (programmati, da riprovare). Non conta come
/// guasto l'avviso la cui ora è passata mentre lo si consegnava.
pub fn deliver(plan: &[Alert], clock: impl Fn() -> NaiveDateTime, mut give: impl FnMut(usize, &Alert) -> bool) -> (usize, usize) {
    let (mut done, mut failed) = (0, 0);
    for (i, a) in plan.iter().enumerate() {
        if give(i, a) { done += 1 } else if a.at > clock() + Duration::seconds(2) { failed += 1 }
    }
    (done, failed)
}

const CLOSE: i64 = 60;
/// Sta per suonare, o ha appena suonato: rifacendo il programma non si tocca. Toglierlo e rimetterlo proprio adesso lo farebbe perdere.
pub fn close(at: i64, now: NaiveDateTime) -> bool {
    (at - millis(now)).abs() <= CLOSE * 1000
}

// ---------- «Preso» dall'avviso ----------
// Il tasto apre un indirizzo `wellcraft-desk:preso/<codice>`, e un indirizzo lo può aprire anche una pagina web: vale solo un codice casuale
// scritto qui quando l'avviso è stato programmato. Il codice porta alla dose: nell'avviso non ci sono né nomi né numeri.

fn book() -> Option<PathBuf> {
    Some(crate::root()?.join("avvisi.json"))
}
fn read_book() -> Value {
    book().and_then(|p| std::fs::read(p).ok()).and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_else(|| json!({}))
}
fn write_book(v: &Value) -> bool {
    let Some(p) = book() else { return false };
    let part = p.with_extension("parte");
    std::fs::write(&part, v.to_string()).and_then(|_| std::fs::rename(part, p)).is_ok()
}
fn code() -> String {
    let mut b = [0u8; 16];
    // Senza numeri casuali veri il tasto non si mette: meglio niente che un codice indovinabile.
    if getrandom::fill(&mut b).is_err() { return String::new() }
    b.iter().map(|x| format!("{x:02x}")).collect()
}

/// Scrive i codici degli avvisi che hanno il tasto e li restituisce, nello stesso ordine (vuoto = niente tasto).
/// Quelli già suonati restano trenta giorni, perché l'avviso può essere ancora sullo schermo.
pub fn register(alerts: &[Alert], now: NaiveDateTime, lang: &str) -> Vec<String> {
    let old = read_book();
    let keep = (now - Duration::days(30)).format("%Y-%m-%dT%H:%M").to_string();
    // Anche quelli che stanno per suonare: Windows tiene l'avviso com'era, con il suo codice.
    let here = (now + Duration::seconds(CLOSE)).format("%Y-%m-%dT%H:%M").to_string();
    let mut all: serde_json::Map<String, Value> = old["codici"].as_object().into_iter().flatten()
        .filter(|(_, v)| (keep.as_str()..=here.as_str()).contains(&text(&v["at"]))).map(|(k, v)| (k.clone(), v.clone())).collect();
    let codes: Vec<String> = alerts.iter().map(|a| {
        let [d] = a.doses.as_slice() else { return String::new() };
        let c = code();
        if !c.is_empty() {
            all.insert(c.clone(), json!({ "tag": a.id, "at": a.at.format("%Y-%m-%dT%H:%M").to_string(), "id": d.id, "day": d.day, "time": d.time }));
        }
        c
    }).collect();
    // Un codice che non si è potuto scrivere non segnerebbe niente: allora l'avviso esce senza il tasto.
    if write_book(&json!({ "codici": all, "lingua": lang })) { codes } else { vec![String::new(); alerts.len()] }
}

/// L'avviso che Windows ha già (`content` è il suo testo) segna la stessa dose di quello nuovo? Con più dosi il tasto non c'è, e l'avviso è lo stesso.
pub fn same(content: &str, a: &Alert) -> bool {
    same_in(&read_book(), content, a)
}
fn same_in(book: &Value, content: &str, a: &Alert) -> bool {
    let code = content.split_once("wellcraft-desk:preso/").map(|(_, r)| r.get(..32).unwrap_or(""));
    match (code, a.doses.as_slice()) {
        (Some(c), [d]) => { let v = &book["codici"][c]; v["id"] == d.id && v["day"] == d.day.as_str() && v["time"] == d.time.as_str() }
        (None, doses) => doses.len() != 1,
        _ => false,
    }
}

/// La lingua degli avvisi programmati: serve quando si segna «Preso» senza la pagina.
pub fn lang() -> String {
    read_book()["lingua"].as_str().unwrap_or("it").to_string()
}

/// Segna la dose di quel codice. Falso se il codice non è di un nostro avviso.
pub fn took(code: &str, now: NaiveDateTime) -> bool {
    let b = read_book();
    let Some(d) = b["codici"].as_object().and_then(|m| m.get(code)) else { return false };
    let args = json!({ "id": d["id"], "date": d["day"], "time": d["time"], "taken_at": now.format("%Y-%m-%dT%H:%M:%S").to_string(), "today": now.date().to_string() });
    wellcraft_core::call("health.medicines.mark", &args).is_ok()
}

/// Gli avvisi già consegnati la cui dose è segnata, qui o sull'altro dispositivo: si tolgono dallo schermo.
pub fn settled(now: NaiveDateTime) -> Vec<String> {
    let Ok(done) = marked(now) else { return vec![] };
    let here = now.format("%Y-%m-%dT%H:%M").to_string();
    read_book()["codici"].as_object().into_iter().flatten().filter(|(_, v)| text(&v["at"]) <= here.as_str())
        .filter(|(_, v)| done.contains(&Dose { id: v["id"].as_i64().unwrap_or(0), day: text(&v["day"]).into(), time: text(&v["time"]).into() }))
        .map(|(_, v)| text(&v["tag"]).to_string()).collect()
}

/// I dati sono stati cancellati o sostituiti: un codice di prima segnerebbe la voce nuova che ha preso quel numero.
pub fn forget() {
    write_book(&json!({}));
}

/// L'ora locale di adesso, al secondo.
pub fn now() -> NaiveDateTime {
    let n = chrono::Local::now().naive_local();
    n.with_nanosecond(0).unwrap_or(n)
}
/// Un'ora locale in millisecondi dal 1970. Nel cambio dell'ora vale la prima delle due, e un'ora che non esiste slitta avanti.
pub fn millis(at: NaiveDateTime) -> i64 {
    use chrono::TimeZone;
    let z = chrono::Local;
    z.from_local_datetime(&at).earliest().or_else(|| z.from_local_datetime(&(at + Duration::hours(1))).earliest()).map_or(0, |t| t.timestamp_millis())
}

#[cfg(test)]
pub mod tests {
    use super::*;

    fn at(s: &str) -> NaiveDateTime {
        moment(s).unwrap()
    }

    #[test]
    fn an_alert_about_to_ring_is_left_alone() {
        let n = at("2026-12-04T17:00");
        assert!(["2026-12-04T16:59", "2026-12-04T17:00", "2026-12-04T17:01"].iter().all(|x| close(millis(at(x)), n)));
        assert!(!close(millis(at("2026-12-04T17:02")), n) && !close(millis(at("2026-12-04T16:58")), n));
    }

    #[test]
    fn a_ringing_alert_stays_only_for_the_same_dose() {
        let c = "0123456789abcdef0123456789abcdef";
        let dose = |time: &str| Dose { id: 3, day: "2026-12-04".into(), time: time.into() };
        let alert = |doses: Vec<Dose>| Alert { id: "med.3.202612050800".into(), title: "Promemoria".into(), body: "Farmaco inventato".into(), at: at("2026-12-05T08:00"), doses };
        let book = json!({ "codici": { c: { "tag": "med.3.202612050800", "id": 3, "day": "2026-12-04", "time": "23:00" } } });
        let (with, without) = (format!(r#"<action arguments="wellcraft-desk:preso/{c}"/>"#), "<toast/>");
        assert!(same_in(&book, &with, &alert(vec![dose("23:00")])));
        // Stesso avviso alla stessa ora, ma l'orario della dose è cambiato: «Preso» segnerebbe quella sbagliata.
        assert!(!same_in(&book, &with, &alert(vec![dose("23:30")])));
        assert!(!same_in(&book, &with, &alert(vec![dose("23:00"), dose("23:30")])));
        assert!(!same_in(&json!({}), &with, &alert(vec![dose("23:00")])));
        assert!(same_in(&book, without, &alert(vec![dose("23:00"), dose("23:30")])) && same_in(&book, without, &alert(vec![])));
        assert!(!same_in(&book, without, &alert(vec![dose("23:00")])));
    }

    #[test]
    fn quiet_hours_move_alerts_like_on_the_mac() {
        let q = |s: &str| out_of_quiet(clock(s).unwrap(), "22:00", "08:00").format("%H:%M").to_string();
        assert_eq!((q("23:10"), q("07:59"), q("08:00"), q("21:59")), ("08:00".into(), "08:00".into(), "08:00".into(), "21:59".into()));
        let now = at("2026-12-04T12:00");
        // Visita alle 8:15, avviso un'ora prima: alle 8 mancherebbe un quarto d'ora, quindi arriva la sera prima.
        assert_eq!(move_out(at("2026-12-05T07:15"), at("2026-12-05T08:15"), now, "22:00", "08:00"), at("2026-12-04T21:59"));
        assert_eq!(move_out(at("2026-12-05T06:00"), at("2026-12-05T18:00"), now, "22:00", "08:00"), at("2026-12-05T08:00"));
    }

    #[test]
    fn doses_ring_once_and_say_when_they_end() {
        let now = at("2026-12-04T12:00");
        let m = [json!({ "id": 3, "times": ["09:00", "23:00"], "days": [], "starts": "", "ends": "2026-12-06" })];
        let a = doses(&m, now, "22:00", "08:00", 50, &HashSet::new(), true);
        let when: Vec<String> = a.iter().map(|x| x.at.format("%d %H:%M").to_string()).collect();
        assert_eq!(when, ["05 08:00", "05 09:00", "06 08:00", "06 09:00"]);
        assert_eq!(a[0].doses, [Dose { id: 3, day: "2026-12-04".into(), time: "23:00".into() }]);
        assert_eq!(a[0].body, "Hai un promemoria in WellCraft");
        let done = HashSet::from([a[1].doses[0].clone()]);
        assert_eq!(doses(&m, now, "22:00", "08:00", 50, &done, true).len(), 3);
        let short = doses(&m, now, "22:00", "08:00", 2, &HashSet::new(), false);
        assert!(short.len() == 2 && short[1].id == "med.more" && short[1].body.starts_with("Open WellCraft") && short[1].doses.is_empty());
    }

    /// Un nucleo finto: risponde a un comando solo, gli altri non hanno niente.
    fn fake(cmd: &'static str, answer: Value) -> impl Fn(&str, Value) -> Read<Value> {
        move |c, _| Ok(if c == cmd { answer.clone() } else { json!([]) })
    }

    #[test]
    fn same_hour_but_another_dose_is_another_plan() {
        let now = at("2026-12-04T12:00");
        let m = |t: &str| doses(&[json!({ "id": 3, "times": [t], "days": [], "starts": "", "ends": "2026-12-06" })], now, "22:00", "08:00", 50, &HashSet::new(), true);
        let (a, b) = (m("23:00"), m("23:30"));
        assert_eq!((&a[0].id, a[0].at), (&b[0].id, b[0].at), "stesso nome e stessa ora dopo il silenzio");
        assert_ne!(print(&a), print(&b));
        assert_eq!(print(&a), print(&m("23:00")));
    }

    #[test]
    fn a_failed_reading_is_not_an_empty_plan() {
        let now = at("2026-12-04T12:00");
        for broken in ["settings.get", "health.appointments.list", "health.deadlines.list", "health.medicines.reminders", "health.medicines.history", "settings.reminders.list"] {
            let ask = |c: &str, _: Value| if c == broken { Err(CoreError::new("store", "occupato".to_string())) } else { Ok(json!([])) };
            assert!(plan_by(&ask, now, true).is_err(), "{broken}");
        }
        assert!(plan_by(&|_: &str, _: Value| Ok(json!([])), now, true).unwrap().is_empty());
    }

    #[test]
    fn an_alert_waiting_for_the_end_of_quiet_hours_stays() {
        // Visita di sera con l'avviso alle 6, silenzio fino alle 8: alle 7 deve ancora suonare.
        let visit = json!([{ "id": 1, "title": "Visita inventata", "starts_at": "2026-12-05T18:00", "reminder_at": "2026-12-05T06:00", "place": "" }]);
        let p = plan_by(&fake("health.appointments.list", visit.clone()), at("2026-12-05T07:00"), true).unwrap();
        assert!(p.len() == 1 && p[0].at == at("2026-12-05T08:00"), "{p:?}");
        assert!(plan_by(&fake("health.appointments.list", visit), at("2026-12-05T08:00"), true).unwrap().is_empty());
        let due = json!([{ "id": 1, "title": "Scadenza inventata", "due": "2026-12-20", "remind_days": 7, "precision": "day" }]);
        let late = |c: &str, a: Value| match (c, a["key"].as_str()) {
            ("health.deadlines.list", _) => Ok(due.clone()),
            (_, Some("reminders.quiet_to")) => Ok(json!({ "value": "10:00" })),
            _ => Ok(json!([])),
        };
        let p = plan_by(&late, at("2026-12-13T09:30"), true).unwrap();
        assert!(p.len() == 1 && p[0].at == at("2026-12-13T10:00"), "{p:?}");
    }

    #[test]
    fn a_journal_reminder_moved_by_quiet_hours_rings_the_day_after() {
        let r = json!([{ "id": 5, "kind": "mind_journal", "lead_days": 1, "enabled": true, "time": "23:00", "weekdays": "1", "title": "Diario", "body": "" }]);
        // Venerdì 4 dicembre: il primo lunedì è il 7, e il silenzio porta l'avviso a martedì 8.
        let p = plan_by(&fake("settings.reminders.list", r.clone()), at("2026-12-04T12:00"), true).unwrap();
        assert_eq!(p[0].at, at("2026-12-08T08:00"));
        // Martedì alle 7 quello di lunedì deve ancora suonare.
        let p = plan_by(&fake("settings.reminders.list", r), at("2026-12-08T07:00"), true).unwrap();
        assert_eq!(p[0].at, at("2026-12-08T08:00"));
    }

    #[test]
    fn refused_alerts_are_counted_unless_their_time_has_just_gone() {
        let now = at("2026-12-04T12:00");
        let a = |s: &str| Alert { id: s.into(), title: String::new(), body: String::new(), at: at(s), doses: vec![] };
        let p = [a("2026-12-04T12:00"), a("2026-12-05T12:00"), a("2026-12-06T12:00")];
        assert_eq!(deliver(&p, || now, |i, _| i == 2), (1, 1), "il primo è passato, il secondo si riprova");
        assert_eq!(deliver(&p, || now, |i, _| i > 0), (2, 0));
    }

    /// Con l'archivio di prova aperto: una visita, un codice, una dose segnata. Chiamato dall'unico test che apre l'archivio.
    pub fn plans_from_the_archive_and_marks_only_known_codes() {
        let now = at("2026-12-04T17:12");
        wellcraft_core::call("health.appointments.save", &json!({ "title": "Visita inventata", "starts_at": "2026-12-11T10:30:00", "reminder_min": 1440, "place": "Via di Prova" })).unwrap();
        let p = plan(now, true).unwrap();
        assert!(p.iter().any(|a| a.body == "Visita inventata · Venerdì 11 dicembre, 10:30 · Via di Prova" && a.at == at("2026-12-10T10:30")), "{p:?}");
        let m = wellcraft_core::call("health.medicines.save", &json!({ "name": "Voce inventata", "remind_times": ["20:00"], "remind": true, "remind_on": "both", "today": "2026-12-04" }));
        let id = match m { Ok(m) => m["id"].as_i64().unwrap(), Err(e) => panic!("{}: {}", e.code, e.message) };
        let dose = Alert { id: "med.x".into(), title: String::new(), body: String::new(), at: at("2026-12-04T17:00"), doses: vec![Dose { id, day: "2026-12-04".into(), time: "20:00".into() }] };
        let c = register(&[dose], now, "en");
        assert!(c[0].len() == 32 && !took("0123", now) && settled(now).is_empty());
        assert!(took(&c[0], now) && lang() == "en");
        assert_eq!(settled(now), ["med.x"]);
        forget();
        assert!(!took(&c[0], now));
    }
}
