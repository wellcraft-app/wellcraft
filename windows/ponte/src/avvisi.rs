//! Gli avvisi di visite, scadenze, farmaci e Diario: che cosa suona, quando, con quali parole.
//! Regole di `HealthReminders`, `MedicineAlert` e `MoreReminders` (apple/App), dal lato del Mac. I promemoria di Impostazioni (allenamento, pasti,
//! visite, copia dei dati e quelli della persona) suonano qui solo se non c'è un telefono collegato: lo decide il nucleo.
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
/// Gli avvisi che si ripetono, in tutto: oltre restano i più vicini. Così non tolgono il posto a quelli con una data, che non tornano.
const MOST_REPEATED: usize = 1500;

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

const MESI: [&str; 12] = ["gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto", "settembre", "ottobre", "novembre", "dicembre"];
const MONTHS: [&str; 12] = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];

fn month(d: NaiveDate, it: bool) -> &'static str {
    (if it { MESI } else { MONTHS })[d.month0() as usize]
}

/// Le parole che gli avvisi dicono da sé: le stesse del catalogo.
fn say(it: bool, key: &'static str) -> &'static str {
    if it {
        return key;
    }
    match key {
        "Apri WellCraft per vederlo." => "Open WellCraft to see it.",
        "Alcuni promemoria stanno per fermarsi" => "Some reminders are about to stop",
        "Apri WellCraft per continuare a riceverli." => "Open WellCraft to keep getting them.",
        "Preso" => "Taken",
        "Un momento per te" => "A moment for you",
        "Prenditi qualche minuto, quando vuoi." => "Take a few minutes, whenever you like.",
        "Anche poco conta" => "A little still counts",
        "Una seduta breve conta più di nessuna seduta." => "A short session counts more than no session.",
        "È ora di allenarsi" => "Time to train",
        "Apri WellCraft e scegli da dove partire." => "Open WellCraft and pick where to start.",
        "Che cosa hai mangiato?" => "What did you eat?",
        "Segnalo adesso, finché te lo ricordi." => "Log it now, while you still remember.",
        "Fai una copia dei tuoi dati" => "Back up your data",
        "Impostazioni › Importa ed esporta." => "Settings › Import and export.",
        "Oggi basta poco" => "A little is enough today",
        "Scegli una cosa piccola e comincia da lì." => "Pick one small thing and start there.",
        other => other,
    }
}
/// «alle 09:00» come si dice: per l'una «all’1:00». `word` è «alle» o «delle».
fn hour(word: &str, t: NaiveTime) -> String {
    if t.hour() == 1 { format!("{}’{}", word.trim_end_matches('e'), t.format("%-H:%M")) } else { format!("{word} {}", t.format("%H:%M")) }
}
/// Gli orari scritti dalla persona, non quello in cui suona: il silenzio può averne spostati più d'uno sullo stesso momento.
fn dose_title(doses: &[Dose], it: bool) -> String {
    let mut all: Vec<(&str, NaiveTime)> = doses.iter().filter_map(|d| Some((d.day.as_str(), clock(&d.time)?))).collect();
    all.sort();
    let en = |t: NaiveTime| t.format("%H:%M").to_string();
    match (all.as_slice(), it) {
        ([], true) => "Promemoria".into(),
        ([], false) => "Reminder".into(),
        ([(_, a)], true) => format!("Promemoria {}", hour("delle", *a)),
        ([(_, a)], false) => format!("Your {} reminder", en(*a)),
        // Tutti, come sul telefono: «delle 08:00, delle 09:00 e delle 10:00».
        ([all @ .., (_, z)], true) => format!("Promemoria {} e {}", all.iter().map(|(_, t)| hour("delle", *t)).collect::<Vec<_>>().join(", "), hour("delle", *z)),
        ([all @ .., (_, z)], false) => format!("Your {} and {} reminder", all.iter().map(|(_, t)| en(*t)).collect::<Vec<_>>().join(", "), en(*z)),
    }
}
/// Quando è la visita, detto dal giorno in cui l'avviso suona.
fn visit_title(start: NaiveDateTime, rings: NaiveDateTime, it: bool) -> String {
    let (n, t) = ((start.date() - rings.date()).num_days(), start.time());
    match (n, it) {
        (..=0, true) => format!("Oggi {}", hour("alle", t)),
        (1, true) => format!("Domani {}", hour("alle", t)),
        (n, true) => format!("Tra {n} giorni {}", hour("alle", t)),
        (..=0, false) => format!("Today at {}", t.format("%H:%M")),
        (1, false) => format!("Tomorrow at {}", t.format("%H:%M")),
        (n, false) => format!("In {n} days at {}", t.format("%H:%M")),
    }
}
/// Il testo che il nucleo dà a ogni promemoria del Diario (`NEUTRAL` in core/src/settings.rs): non si mostra, come su Mac e iPhone.
const NEUTRAL: &str = "È l’ora che hai scelto.";
/// Titolo e testo di un promemoria del Diario. Quelli scritti dalla persona restano i suoi, e senza testo si vede solo il titolo; quelli di partenza
/// (l'app salva «WellCraft») prendono le parole nuove.
fn journal_words(title: &str, body: &str, it: bool) -> (String, String) {
    const OURS: [&str; 4] = ["", "WellCraft", "Un momento per te", "A moment for you"];
    let (title, body) = (title.trim(), body.trim().trim_matches(['«', '»']));
    let ours = OURS.contains(&title);
    let t = if ours { say(it, "Un momento per te") } else { title };
    let b = if !body.is_empty() && body != NEUTRAL { body } else if ours { say(it, "Prenditi qualche minuto, quando vuoi.") } else { "" };
    (t.into(), if b == t { String::new() } else { b.into() })
}
/// Titolo e testo di un promemoria di Impostazioni (`NoticeText.reminder`). Ciò che ha scritto la persona resta suo; i titoli che WellCraft dà da sé,
/// senza un testo, prendono le parole nuove.
fn reminder_words(kind: &str, title: &str, body: &str, it: bool) -> (String, String) {
    let said = body.trim_matches(['«', '»']);
    let pair = |t, b| (say(it, t).to_string(), say(it, b).to_string());
    match (kind, title) {
        ("training", "Allenamento" | "Training") if said.is_empty() => pair("È ora di allenarsi", "Apri WellCraft e scegli da dove partire."),
        ("nutrition", "Pasti" | "Meals") if said.is_empty() => pair("Che cosa hai mangiato?", "Segnalo adesso, finché te lo ricordi."),
        _ => (title.into(), if said == title { String::new() } else { said.into() }),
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
        let body = m["name"].as_str().map_or_else(|| say(it, "Apri WellCraft per vederlo.").to_string(), String::from);
        let days: HashSet<i64> = list(&m["days"]).iter().filter_map(Value::as_i64).collect();
        let daily = days.is_empty() || days.len() == 7;
        let (starts, ends) = (day(text(&m["starts"])), day(text(&m["ends"])));
        // `late`: chiesto alle 23, arriva quando il silenzio finisce, cioè il giorno dopo.
        let times: Vec<(NaiveTime, String, i64)> = list(&m["times"]).iter().filter_map(|t| {
            let asked = clock(text(t))?;
            let real = out_of_quiet(asked, from, to);
            Some((real, text(t).to_string(), i64::from(real < asked)))
        }).collect();
        // La data di fine vale per il giorno della dose: l'ultima, se il silenzio la sposta, suona la mattina dopo.
        // Da ieri: un orario che il silenzio ha portato a stamattina appartiene al giorno prima.
        let mut d = (now.date() - Duration::days(1)).max(starts.unwrap_or(NaiveDate::MIN));
        let mut at: BTreeMap<NaiveDateTime, Vec<Dose>> = BTreeMap::new();
        for _ in 0..400 {
            if at.len() > room || ends.is_some_and(|e| d > e) { break }
            if daily || days.contains(&i64::from(d.weekday().number_from_monday())) {
                for (real, asked, late) in &times {
                    let dose = Dose { id, day: d.to_string(), time: asked.clone() };
                    let f = (d + Duration::days(*late)).and_time(*real);
                    if f > now && !marked.contains(&dose) {
                        at.entry(f).or_default().push(dose);
                    }
                }
            }
            d += Duration::days(1);
        }
        all.extend(at.into_iter().map(|(f, doses)| Alert { id: format!("med.{id}.{}", f.format("%Y%m%d%H%M")), title: dose_title(&doses, it), body: body.clone(), at: f, doses }));
    }
    all.sort_by(|a, b| (a.at, &a.id).cmp(&(b.at, &b.id)));
    if all.len() > room {
        all.truncate(room);
        if let Some(last) = all.last_mut() {
            *last = Alert { id: "med.more".into(), title: say(it, "Alcuni promemoria stanno per fermarsi").into(), body: say(it, "Apri WellCraft per continuare a riceverli.").into(), doses: vec![], ..last.clone() };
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
    let reminders = ask("settings.reminders.list", json!({}))?;
    let reminders: Vec<&Value> = list(&reminders).iter().filter(|r| r["enabled"] == true || r["enabled"] == 1).collect();
    // Quelli che non sono del Diario: con un telefono collegato li dà lui. Se non si riesce a leggerlo, il piano si ferma e restano gli avvisi di prima.
    let rings = ask("settings.reminders.on_computer", json!({}))?["rings"] == true;
    let visits: Vec<&Value> = reminders.iter().copied().filter(|r| rings && r["kind"] == "appointment").collect();
    let mut out = vec![];
    for (i, a) in list(&ask("health.appointments.list", json!({ "when": "future", "now": now.format("%Y-%m-%dT%H:%M").to_string() }))?).iter().enumerate() {
        let Some(start) = moment(text(&a["starts_at"])) else { continue };
        let body = [text(&a["title"]), text(&a["place"])].into_iter().filter(|x| !x.is_empty()).collect::<Vec<_>>().join(" · ");
        let alert = |id: String, at: NaiveDateTime| Alert { id, title: visit_title(start, at, it), body: body.clone(), at, doses: vec![] };
        // Il promemoria «visita» di Impostazioni vale per le prime venti, come sul Mac.
        let mut general = vec![];
        for r in visits.iter().filter(|_| i < 20) {
            let day = start.date() - Duration::days(r["lead_days"].as_i64().unwrap_or(1));
            let at = move_out(day.and_time(clock(text(&r["time"])).unwrap_or(start.time())), start, now, &from, &to);
            // A visita cominciata non serve più: succede con «il giorno stesso» e un'ora dopo l'inizio.
            if at > now && at < start {
                general.push(at.date());
                out.push(alert(format!("appt.{}.{}", a["id"], r["id"]), at));
            }
        }
        let Some(wanted) = moment(text(&a["reminder_at"])) else { continue };
        let at = move_out(wanted, start, now, &from, &to);
        // Conta quando suona: l'ora chiesta può essere già passata mentre il silenzio la tiene ancora in attesa.
        // Se quel giorno avvisa già il promemoria di Impostazioni ne basta uno; il giorno della visita no: chi ha scelto «1 ora prima» aspetta quello.
        if at <= now || (at.date() != start.date() && general.contains(&at.date())) { continue }
        out.push(alert(format!("appt.{}", a["id"]), at));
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
                (true, true) => format!("Scade a {} {}", month(q, it), q.year()),
                (true, false) => format!("Due in {} {}", month(q, it), q.year()),
                (false, true) => format!("Scade il {} {} {}", q.day(), month(q, it), q.year()),
                (false, false) => format!("Due on {} {} {}", q.day(), month(q, it), q.year()),
            };
            out.push(Alert { id: format!("dl.{}", d["id"]), title: when, body: text(&d["title"]).into(), at, doses: vec![] });
        }
    }
    let on_day = |d: NaiveDate| ask("health.medicines.reminders", json!({ "today": d.to_string(), "device": "mac" }));
    let (items, yesterday) = (on_day(now.date())?, now.date() - Duration::days(1));
    // Una cura finita ieri non è più in corso, ma la sua ultima dose può dover ancora suonare stamattina.
    let ended = on_day(yesterday)?;
    let mut items = list(&items).to_vec();
    items.extend(list(&ended).iter().filter(|m| day(text(&m["ends"])) == Some(yesterday)).cloned());
    out.extend(doses(&items, now, &from, &to, MOST_DOSES, &marked_by(ask, now)?, it));

    let mut repeated = vec![];
    // `days`: i giorni della settimana, o nessuno per tutti. `monthly`: il primo del mese.
    let mut every = |id: String, title: String, body: String, time: NaiveTime, days: &[i64], monthly: bool| {
        let real = out_of_quiet(time, &from, &to);
        // Come per i farmaci: chiesto lunedì alle 23, con il silenzio fino alle 8 suona martedì. Il giorno scelto resta lunedì.
        let late = Duration::days(i64::from(real < time));
        for n in -1..AHEAD {
            let d = now.date() + Duration::days(n);
            let at = (d + late).and_time(real);
            let chosen = if monthly { d.day() == 1 } else { days.is_empty() || days.contains(&i64::from(d.weekday().number_from_monday())) };
            if at > now && chosen {
                repeated.push(Alert { id: format!("{id}.{}", d.format("%Y%m%d")), title: title.clone(), body: body.clone(), at, doses: vec![] });
            }
        }
    };
    let mind = on(ask, "areas.mind", true)?;
    for r in reminders {
        let (kind, title, body) = (text(&r["kind"]), text(&r["title"]), text(&r["body"]));
        // Il Diario suona dove lo si è acceso: `lead_days` 1 è il computer, 2 il telefono (`JournalReminders.here`).
        let journal = kind.starts_with("mind_");
        if kind == "appointment" || !(if journal { mind && r["lead_days"] == 1 } else { rings }) { continue }
        let Some(time) = clock(text(&r["time"])) else { continue };
        if kind == "backup" {
            every(format!("backup.{}", r["id"]), say(it, "Fai una copia dei tuoi dati").into(), say(it, "Impostazioni › Importa ed esporta.").into(), time, &[], true);
            continue;
        }
        let days: Vec<i64> = text(&r["weekdays"]).split(',').filter_map(|d| d.trim().parse().ok()).collect();
        let (title, body) = if journal { journal_words(title, body, it) } else { reminder_words(kind, title, body, it) };
        every(format!("r.{}", r["id"]), title, body, time, &days, false);
    }
    if on(ask, "reminders.encourage", false)? {
        // Al massimo due a settimana: martedì e sabato.
        let six = NaiveTime::from_hms_opt(18, 0, 0).unwrap_or_default();
        every("enc.0".into(), say(it, "Anche poco conta").into(), say(it, "Una seduta breve conta più di nessuna seduta.").into(), six, &[2], false);
        every("enc.1".into(), say(it, "Oggi basta poco").into(), say(it, "Scegli una cosa piccola e comincia da lì.").into(), six, &[6], false);
    }
    repeated.sort_by_key(|a| a.at);
    repeated.truncate(MOST_REPEATED);
    out.extend(repeated);
    out.sort_by(|a, b| a.at.cmp(&b.at));
    Ok(out)
}

/// L'impronta del piano: se non cambia, gli avvisi già dati a Windows restano. Comprende le dosi: due orari diversi possono suonare alla stessa
/// ora, dopo il silenzio, e «Preso» deve segnare quello giusto. Comprende anche l'istante vero: con un altro fuso la stessa ora è un altro momento.
pub fn print(plan: &[Alert]) -> u64 {
    use std::hash::{Hash, Hasher};
    let mut h = std::collections::hash_map::DefaultHasher::new();
    for a in plan {
        (&a.id, &a.title, &a.body, a.at, millis(a.at), &a.doses).hash(&mut h);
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
pub fn close(at: i64, now: i64) -> bool {
    (at - now).abs() <= CLOSE * 1000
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

/// Ciò che si vede di un avviso già dato a Windows, letto dal suo XML. Windows lo riscrive a modo suo: si confrontano i testi, non l'XML.
fn shown(content: &str) -> Vec<String> {
    content.split("<text").skip(1).filter_map(|x| {
        let (tag, rest) = x.split_once('>')?;
        let t = if tag.ends_with('/') { "" } else { rest.split_once("</text>")?.0 };
        let t = [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&#34;", "\""), ("&#39;", "'"), ("&amp;", "&")].iter().fold(t.to_string(), |t, (a, b)| t.replace(a, b));
        Some(t.trim().to_string()).filter(|t| !t.is_empty())
    }).collect()
}
/// L'avviso che Windows ha già (`content` è il suo XML, `at` quando suona) è uguale a quello nuovo? Stesso momento, stesse parole, e il tasto «Preso»
/// segna la stessa dose. Con più dosi, o nessuna, il tasto non c'è.
pub fn same(content: &str, at: i64, a: &Alert) -> bool {
    same_in(&read_book(), content, at, a)
}
fn same_in(book: &Value, content: &str, at: i64, a: &Alert) -> bool {
    let words = [&a.title, &a.body].map(|t| t.chars().filter(|c| !c.is_control()).collect::<String>().trim().to_string());
    if (at - millis(a.at)).abs() >= 1000 || shown(content) != words.into_iter().filter(|t| !t.is_empty()).collect::<Vec<_>>() {
        return false;
    }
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
/// Adesso, in millisecondi dal 1970. Per le durate: l'ora locale si ripete quando torna l'ora solare, e `millis` darebbe la prima delle due.
pub fn instant() -> i64 {
    chrono::Utc::now().timestamp_millis()
}
/// Fra quanti secondi: quando suona, in millisecondi dal 1970.
pub fn after(seconds: u32) -> i64 {
    instant() + i64::from(seconds) * 1000
}
/// Un'ora locale in millisecondi dal 1970. Quando un'ora si ripete vale la prima delle due, o la seconda se la prima è passata; un'ora che non
/// esiste slitta avanti.
pub fn millis(at: NaiveDateTime) -> i64 {
    use chrono::TimeZone;
    let find = |at| coming(chrono::Local.from_local_datetime(&at).map(|t| t.timestamp_millis()), instant());
    find(at).or_else(|| find(at + Duration::hours(1))).unwrap_or(0)
}
/// Dei due momenti di un'ora ripetuta, quello che deve ancora venire: dare a Windows un avviso nel passato è perderlo.
fn coming(t: chrono::LocalResult<i64>, now: i64) -> Option<i64> {
    match t {
        chrono::LocalResult::Ambiguous(a, b) if a.min(b) <= now => Some(a.max(b)),
        t => t.earliest(),
    }
}

#[cfg(test)]
pub mod tests {
    use super::*;

    fn at(s: &str) -> NaiveDateTime {
        moment(s).unwrap()
    }

    #[test]
    fn a_repeated_hour_rings_the_time_still_to_come() {
        use chrono::LocalResult::{Ambiguous, None as Missing, Single};
        assert_eq!([0, 99, 100, 150, 300].map(|now| coming(Ambiguous(100, 200), now)), [Some(100), Some(100), Some(200), Some(200), Some(200)]);
        assert_eq!((coming(Single(100), 150), coming(Missing, 0)), (Some(100), None));
    }

    #[test]
    fn an_alert_about_to_ring_is_left_alone() {
        let n = at("2026-12-04T17:00");
        assert!(["2026-12-04T16:59", "2026-12-04T17:00", "2026-12-04T17:01"].iter().all(|x| close(millis(at(x)), millis(n))));
        assert!(!close(millis(at("2026-12-04T17:02")), millis(n)) && !close(millis(at("2026-12-04T16:58")), millis(n)));
    }

    #[test]
    fn a_ringing_alert_stays_only_for_the_same_dose() {
        let c = "0123456789abcdef0123456789abcdef";
        let dose = |time: &str| Dose { id: 3, day: "2026-12-04".into(), time: time.into() };
        let alert = |doses: Vec<Dose>| Alert { id: "med.3.202612050800".into(), title: "Promemoria".into(), body: "Farmaco inventato".into(), at: at("2026-12-05T08:00"), doses };
        let book = json!({ "codici": { c: { "tag": "med.3.202612050800", "id": 3, "day": "2026-12-04", "time": "23:00" } } });
        let words = r#"<toast><visual><binding template="ToastGeneric"><text>Promemoria</text><text>Farmaco inventato</text></binding></visual>"#;
        let (with, without) = (format!(r#"{words}<actions><action arguments="wellcraft-desk:preso/{c}"/></actions></toast>"#), &format!("{words}</toast>"));
        let rings = millis(at("2026-12-05T08:00"));
        let same_in = |book: &Value, content: &str, a: &Alert| super::same_in(book, content, rings, a);
        assert!(same_in(&book, &with, &alert(vec![dose("23:00")])));
        // Stesso avviso alla stessa ora, ma l'orario della dose è cambiato: «Preso» segnerebbe quella sbagliata.
        assert!(!same_in(&book, &with, &alert(vec![dose("23:30")])));
        assert!(!same_in(&book, &with, &alert(vec![dose("23:00"), dose("23:30")])));
        assert!(!same_in(&json!({}), &with, &alert(vec![dose("23:00")])));
        assert!(same_in(&book, without, &alert(vec![dose("23:00"), dose("23:30")])) && same_in(&book, without, &alert(vec![])));
        assert!(!same_in(&book, without, &alert(vec![dose("23:00")])));
        // Senza dosi contano le parole e il momento: una visita spostata o rinominata non resta com'era.
        let visit = Alert { title: "Domani alle 10:30".into(), body: "Visita \"A&B\" <prova> · Via dell'Orto".into(), ..alert(vec![]) };
        let x = |t: &str, b: &str| format!("<toast><visual><binding><text>{t}</text><text>{b}</text></binding></visual></toast>");
        let mine = x("Domani alle 10:30", "Visita \"A&amp;B\" &lt;prova&gt; · Via dell&apos;Orto");
        assert!(same_in(&book, &mine, &visit) && same_in(&book, &mine.replace('"', "&quot;").replace("&apos;", "'"), &visit));
        assert!(!same_in(&book, &x("Domani alle 11:30", "Visita"), &visit) && !same_in(&book, "<toast/>", &visit));
        assert!(!super::same_in(&book, &mine, rings + 60_000, &visit));
        let bare = Alert { body: String::new(), ..visit };
        assert!(same_in(&book, "<text>Domani alle 10:30</text>", &bare) && same_in(&book, "<text>Domani alle 10:30</text><text/>", &bare));
    }

    #[test]
    fn the_words_never_repeat_the_title() {
        let d = |l: &[&str]| l.iter().map(|t| Dose { id: 1, day: "2026-12-04".into(), time: (*t).into() }).collect::<Vec<_>>();
        for (l, it, en) in [
            (&["09:00"][..], "Promemoria delle 09:00", "Your 09:00 reminder"), (&["01:30"][..], "Promemoria dell’1:30", "Your 01:30 reminder"),
            (&["23:00", "22:30"][..], "Promemoria delle 22:30 e delle 23:00", "Your 22:30 and 23:00 reminder"),
            (&["22:00", "22:30", "23:00"][..], "Promemoria delle 22:00, delle 22:30 e delle 23:00", "Your 22:00, 22:30 and 23:00 reminder"),
        ] {
            assert_eq!((dose_title(&d(l), true).as_str(), dose_title(&d(l), false).as_str()), (it, en));
        }
        let v = |rings: &str, it| visit_title(at("2026-12-11T10:30"), at(rings), it);
        assert_eq!((v("2026-12-11T09:30", true), v("2026-12-10T21:59", true), v("2026-12-08T10:30", true)), ("Oggi alle 10:30".into(), "Domani alle 10:30".into(), "Tra 3 giorni alle 10:30".into()));
        assert_eq!((v("2026-12-10T10:30", false), visit_title(at("2026-12-11T01:00"), at("2026-12-11T00:10"), true)), ("Tomorrow at 10:30".into(), "Oggi all’1:00".into()));
        assert_eq!(journal_words("WellCraft", "", true), ("Un momento per te".into(), "Prenditi qualche minuto, quando vuoi.".into()));
        assert_eq!(journal_words("WellCraft", "", false).0, "A moment for you");
        assert_eq!(journal_words("Le mie pagine", "", true), ("Le mie pagine".into(), String::new()));
        assert_eq!(journal_words("Sera", "«Sera»", true), ("Sera".into(), String::new()));
        assert_eq!(journal_words("Sera", "Tre righe", true), ("Sera".into(), "Tre righe".into()));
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
        assert_eq!(when, ["05 08:00", "05 09:00", "06 08:00", "06 09:00", "07 08:00"], "anche l'ultima, il giorno dopo la fine");
        assert_eq!(a[4].doses, [Dose { id: 3, day: "2026-12-06".into(), time: "23:00".into() }]);
        assert_eq!(a[0].doses, [Dose { id: 3, day: "2026-12-04".into(), time: "23:00".into() }]);
        assert_eq!((a[0].title.as_str(), a[0].body.as_str()), ("Promemoria delle 23:00", "Apri WellCraft per vederlo."));
        let done = HashSet::from([a[1].doses[0].clone()]);
        assert_eq!(doses(&m, now, "22:00", "08:00", 50, &done, true).len(), 4);
        let short = doses(&m, now, "22:00", "08:00", 2, &HashSet::new(), false);
        assert!(short.len() == 2 && short[1].id == "med.more" && short[1].title.starts_with("Some reminders") && short[1].body.starts_with("Open WellCraft") && short[1].doses.is_empty());
    }

    /// Un nucleo finto: risponde a un comando solo, gli altri non hanno niente.
    fn fake(cmd: &'static str, answer: Value) -> impl Fn(&str, Value) -> Read<Value> {
        move |c, _| Ok(if c == cmd { answer.clone() } else { json!([]) })
    }

    /// Passata la mezzanotte la cura è finita, ma la dose delle 23 aspetta ancora la fine del silenzio.
    #[test]
    fn the_last_dose_still_rings_after_midnight() {
        let ask = |c: &str, a: Value| -> Read<Value> { Ok(if c == "health.medicines.reminders" && a["today"].as_str() <= Some("2026-12-06") {
            json!([{ "id": 3, "times": ["09:00", "23:00"], "days": [], "starts": "", "ends": "2026-12-06" }])
        } else { json!([]) }) };
        let at_time = |t: &str| plan_by(&ask, at(t), true).unwrap().iter().map(|x| x.at.format("%d %H:%M").to_string()).collect::<Vec<_>>();
        assert_eq!(at_time("2026-12-06T12:00"), ["07 08:00"]);
        assert_eq!(at_time("2026-12-07T00:30"), ["07 08:00"]);
        assert!(at_time("2026-12-07T08:01").is_empty());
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
        for broken in ["settings.get", "health.appointments.list", "health.deadlines.list", "health.medicines.reminders", "health.medicines.history", "settings.reminders.list", "settings.reminders.on_computer"] {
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
        assert!(p.len() == 1 && p[0].at == at("2026-12-13T10:00") && p[0].title == "Scade il 20 dicembre 2026" && p[0].body == "Scadenza inventata", "{p:?}");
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

    /// Impostazioni con questi promemoria, `rings` come lo dice il nucleo, e una visita il 10 dicembre alle 18 con l'avviso il giorno prima.
    fn with(reminders: Value, rings: bool, quiet: (&'static str, &'static str)) -> impl Fn(&str, Value) -> Read<Value> {
        move |c, a| Ok(match (c, a["key"].as_str()) {
            ("settings.reminders.list", _) => reminders.clone(),
            ("settings.reminders.on_computer", _) => json!({ "rings": rings, "others": false }),
            ("settings.get", Some("reminders.quiet_from")) => json!({ "value": quiet.0 }),
            ("settings.get", Some("reminders.quiet_to")) => json!({ "value": quiet.1 }),
            ("health.appointments.list", _) => json!([{ "id": 4, "title": "Visita inventata", "starts_at": "2026-12-10T18:00", "reminder_at": "2026-12-09T18:00", "place": "" }]),
            _ => json!([]),
        })
    }
    const NIGHT: (&str, &str) = ("22:00", "08:00");
    fn r(id: i64, kind: &str, title: &str, time: &str, days: &str) -> Value {
        json!({ "id": id, "kind": kind, "title": title, "body": null, "time": time, "weekdays": days, "lead_days": 1, "enabled": 1 })
    }
    fn when(p: &[Alert], id: &str) -> Vec<String> {
        p.iter().filter(|a| a.id.starts_with(id)).map(|a| a.at.format("%m-%d %H:%M").to_string()).collect()
    }

    #[test]
    fn reminders_ring_here_only_without_a_phone() {
        let all = json!([r(1, "training", "Allenamento", "18:30", "1,3"), r(2, "nutrition", "Pasti", "13:10", ""), r(3, "custom", "Acqua inventata", "23:00", "1"), r(5, "backup", "Copia dei dati", "10:00", ""), r(6, "appointment", "Appuntamenti", "20:00", ""), r(7, "mind_journal", "WellCraft", "21:00", "")]);
        let now = at("2026-12-04T12:00");   // venerdì
        let here = plan_by(&with(all.clone(), true, NIGHT), now, true).unwrap();
        assert_eq!(when(&here, "r.1.")[..3], ["12-07 18:30", "12-09 18:30", "12-14 18:30"], "solo lunedì e mercoledì");
        assert_eq!(when(&here, "r.2.")[..2], ["12-04 13:10", "12-05 13:10"]);
        assert_eq!(when(&here, "r.3.")[0], "12-08 08:00", "chiesto lunedì alle 23, con il silenzio suona martedì alle 8");
        assert_eq!(when(&here, "backup.5.")[..2], ["01-01 10:00", "02-01 10:00"], "il primo del mese");
        let words = |id: &str| here.iter().find(|a| a.id.starts_with(id)).map(|a| (a.title.as_str(), a.body.as_str())).unwrap();
        assert_eq!(words("r.1."), ("È ora di allenarsi", "Apri WellCraft e scegli da dove partire."));
        assert_eq!(words("r.2."), ("Che cosa hai mangiato?", "Segnalo adesso, finché te lo ricordi."));
        assert_eq!((words("r.3."), words("backup.5.").0), (("Acqua inventata", ""), "Fai una copia dei tuoi dati"));
        assert!(here.iter().all(|a| a.doses.is_empty()), "nessuno di questi ha il tasto «Preso»");
        // La visita avvisa una volta sola: quel giorno c'è già il promemoria di Impostazioni.
        assert_eq!((when(&here, "appt.4.6"), when(&here, "appt.").len()), (vec!["12-09 20:00".to_string()], 1));
        let phone = plan_by(&with(all, false, NIGHT), now, true).unwrap();
        assert!(["r.1.", "r.2.", "r.3.", "backup.", "appt.4.6"].iter().all(|id| when(&phone, id).is_empty()), "con il telefono tacciono qui");
        assert_eq!(when(&phone, "appt."), ["12-09 18:00"], "resta l'avviso della visita");
        assert_eq!(when(&phone, "r.7."), when(&here, "r.7."), "il Diario suona dove lo si è acceso");
        assert!(!when(&phone, "r.7.").is_empty());
    }

    #[test]
    fn a_visit_keeps_its_own_alert_on_another_day() {
        let mut two = r(6, "appointment", "Appuntamenti", "20:00", "");
        two["lead_days"] = json!(2);
        let p = plan_by(&with(json!([two]), true, NIGHT), at("2026-12-04T12:00"), true).unwrap();
        assert_eq!(when(&p, "appt."), ["12-08 20:00", "12-09 18:00"]);
        // Il giorno stesso, a visita già cominciata: quello di Impostazioni non suona.
        let mut same = r(6, "appointment", "Appuntamenti", "20:00", "");
        same["lead_days"] = json!(0);
        let p = plan_by(&with(json!([same]), true, NIGHT), at("2026-12-04T12:00"), true).unwrap();
        assert_eq!(when(&p, "appt."), ["12-09 18:00"]);
    }

    #[test]
    fn a_reminder_off_or_moved_changes_the_plan() {
        let now = at("2026-12-04T12:00");
        let p = |x: Value| plan_by(&with(json!([x]), true, NIGHT), now, true).unwrap();
        let (one, moved, mut off) = (r(3, "custom", "Acqua inventata", "15:00", ""), r(3, "custom", "Acqua inventata", "16:00", ""), r(3, "custom", "Acqua inventata", "15:00", ""));
        off["enabled"] = json!(0);
        let (a, b) = (p(one.clone()), p(moved));
        assert_eq!((when(&a, "r.3.")[0].as_str(), when(&b, "r.3.")[0].as_str()), ("12-04 15:00", "12-04 16:00"));
        assert!(!when(&b, "r.3.").iter().any(|t| t.ends_with("15:00")), "l'ora di prima non resta");
        assert_ne!(print(&a), print(&b));
        assert!(when(&p(off), "r.3.").is_empty());
        let silent = |c: &str, a: Value| if a["key"] == "reminders.enabled" { Ok(json!({ "value": "false" })) } else { with(json!([one.clone()]), true, NIGHT)(c, a) };
        assert!(plan_by(&silent, now, true).unwrap().is_empty(), "promemoria spenti: non suona niente");
    }

    /// L'ora scritta resta quella prima e dopo il cambio dell'ora, una volta al giorno. Alle 2:30 di primavera, che non esiste, slitta avanti.
    #[test]
    fn the_hour_stays_across_the_clock_change() {
        use chrono::TimeZone;
        let local = |a: &Alert| chrono::Local.timestamp_millis_opt(millis(a.at)).unwrap().naive_local();
        for (from, change) in [("2027-03-26T12:00", "2027-03-28"), ("2027-10-29T12:00", "2027-10-31")] {
            let p = plan_by(&with(json!([r(1, "training", "Allenamento", "18:30", ""), r(2, "custom", "Notte inventata", "02:30", "")]), true, ("00:00", "00:00")), at(from), true).unwrap();
            let day: Vec<&Alert> = p.iter().filter(|a| a.id.starts_with("r.1.")).take(5).collect();
            assert!(day.iter().all(|a| local(a) == a.at && a.at.format("%H:%M").to_string() == "18:30"), "{day:?}");
            assert!(day.windows(2).all(|w| w[1].at - w[0].at == Duration::days(1)));
            let night: Vec<&Alert> = p.iter().filter(|a| a.id.starts_with("r.2.") && a.at.date().to_string() == change).collect();
            assert!(night.len() == 1 && ["02:30", "03:30"].contains(&local(night[0]).format("%H:%M").to_string().as_str()), "{night:?}");
        }
    }

    #[test]
    fn many_reminders_never_push_out_a_dated_alert() {
        let many: Vec<Value> = (1..=20).map(|i| r(i, "custom", "Acqua inventata", &format!("{:02}:15", 8 + i % 12), "")).collect();
        let p = plan_by(&with(json!(many), true, NIGHT), at("2026-12-04T12:00"), true).unwrap();
        assert_eq!(p.len(), MOST_REPEATED + 1);
        assert_eq!(when(&p, "appt."), ["12-09 18:00"]);
        assert!(p.windows(2).all(|w| w[0].at <= w[1].at));
    }

    #[test]
    fn the_words_of_a_person_stay_theirs() {
        let w = |k: &str, t: &str, b: &str, it| reminder_words(k, t, b, it);
        assert_eq!(w("training", "Training", "", false), ("Time to train".into(), "Open WellCraft and pick where to start.".into()));
        assert_eq!(w("nutrition", "Pasti", "", false), ("What did you eat?".into(), "Log it now, while you still remember.".into()));
        assert_eq!(w("training", "Allenamento", "«Spinta inventata»", true), ("Allenamento".into(), "Spinta inventata".into()));
        assert_eq!(w("nutrition", "Cena", "", true), ("Cena".into(), String::new()));
        assert_eq!(w("custom", "Acqua", "«Acqua»", true), ("Acqua".into(), String::new()));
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
        assert!(p.iter().any(|a| a.title == "Domani alle 10:30" && a.body == "Visita inventata · Via di Prova" && a.at == at("2026-12-10T10:30")), "{p:?}");
        // Con le righe come le dà il nucleo (`enabled` è 1, non `true`): Diario e allenamento suonano, e qui non c'è un telefono.
        let save = |kind: &str| wellcraft_core::call("settings.reminders.save", &json!({ "kind": kind, "title": "WellCraft", "time": "19:00", "enabled": true, "lead_days": 1 })).unwrap()["id"].as_i64().unwrap();
        let (diary, train) = (save("mind_journal"), save("training"));
        let has = |id: i64| plan(now, true).unwrap().iter().any(|a| a.id == format!("r.{id}.20261204") && a.at == at("2026-12-04T19:00"));
        assert!(has(diary) && has(train));
        let words = |it| plan(now, it).unwrap().into_iter().find(|a| a.id == format!("r.{diary}.20261204")).map(|a| (a.title, a.body)).unwrap();
        assert_eq!(words(false), ("A moment for you".into(), "Take a few minutes, whenever you like.".into()), "in inglese non resta una riga in italiano");
        assert_eq!(words(true), ("Un momento per te".into(), "Prenditi qualche minuto, quando vuoi.".into()));
        wellcraft_core::call("settings.reminders.set_enabled", &json!({ "id": train, "enabled": false })).unwrap();
        assert!(has(diary) && !has(train), "spento, non suona più");
        for id in [diary, train] {
            wellcraft_core::call("settings.reminders.delete", &json!({ "id": id })).unwrap();
        }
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
