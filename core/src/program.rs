//! Il programma come documento JSON: validazione, normalizzazione, salvataggio e anteprima.
//! Schema in `docs/programma-json.md`. Lo usano l'interfaccia (`training.programs.save`), l'importazione
//! e il comando `training.programs.apply`, pensato anche per un'IA.

use crate::store::{opt_i, row, rows};
use crate::{dispatch, CoreError, CoreResult};
use rusqlite::Connection;
use serde_json::{json, Map, Value};
use sha2::{Digest, Sha256};
use std::collections::HashSet;

const PROGRAM_KEYS: &[&str] = &["format", "version", "id", "name", "goal", "days_per_week", "minutes", "rep_scheme", "deload", "days",
    "cycles", "deload_at", "rir_weeks", "rir_sets", "color", "icon", "revision"];
const DAY_KEYS: &[&str] = &["id", "name", "kind", "exercises", "gym", "weekdays"];
const EXERCISE_KEYS: &[&str] = &["id", "exercise_id", "name", "muscle", "equipment", "sets", "reps", "reps_min", "reps_max", "rir", "load_kg", "rest_s", "superset", "custom",
    "weeks", "set_list", "note"];
const WEEK_KEYS: &[&str] = &["week", "sets", "reps_min", "reps_max", "rir", "set_list", "deload"];
const SET_KEYS: &[&str] = &["reps_min", "reps_max", "rir", "set_type", "note"];
/// Campi facoltativi di un esercizio che stanno in `program_targets` (vedi `attach`).
const EXTRAS: [&str; 3] = ["weeks", "set_list", "note"];
const NOTE_MAX: usize = 200;
/// Tipologie di serie strutturate. `normal`, `drop` e `myo` sono i nomi storici dell'interfaccia:
/// si accettano in lettura e si normalizzano, così programma, seduta e MCP parlano la stessa lingua.
pub const SET_TYPES: [&str; 8] = [
    "warmup",
    "working",
    "backoff",
    "myo_reps",
    "drop_set",
    "rest_pause",
    "failure",
    "partials",
];
pub fn set_type(v: &Value) -> Option<&'static str> {
    match v.as_str()?.trim().to_lowercase().replace('-', "_").as_str() {
        "warmup" | "warm_up" | "riscaldamento" => Some("warmup"),
        "working" | "normal" | "work" | "lavoro" => Some("working"),
        "backoff" | "back_off" => Some("backoff"),
        "myo_reps" | "myo" | "myoreps" => Some("myo_reps"),
        "drop_set" | "drop" | "dropset" => Some("drop_set"),
        "rest_pause" | "restpause" => Some("rest_pause"),
        "failure" | "cedimento" => Some("failure"),
        "partials" | "partial" | "parziali" => Some("partials"),
        _ => None,
    }
}

// ---------------------------------------------------------------------------------------------
// Settimane del programma: schema delle ripetizioni e scarico.
// Convenzioni nostre, DA CONFERMARE: ciclo di 4 settimane (o quante ne sceglie la persona, 1…12);
// lineare −1 ripetizione a settimana fino a −3, inversa +1 fino a +3, ondulato 0, −2, +2, −1; scarico nell'ultima
// o nella prima (metà serie, per eccesso, e 2 ripetizioni di riserva in più). RIR variabile fra le settimane: da +1
// a −1; fra le serie: crescente o decrescente di una ripetizione a serie, al massimo due.
// ---------------------------------------------------------------------------------------------

pub const WEEKS: i64 = 4;
pub const MAX_CYCLES: i64 = 12;
pub const SCHEMES: [&str; 4] = ["fixed", "linear", "reverse", "undulating"];
pub const DELOAD_AT: [&str; 2] = ["last", "first"];
pub const RIR_WEEKS: [&str; 2] = ["fixed", "variable"];
pub const RIR_SETS: [&str; 3] = ["fixed", "rising", "falling"];
pub const COLORS: [&str; 6] = ["blu", "verde", "ocra", "rosso", "viola", "grigio"];
pub const ICONS: [&str; 8] = ["train", "list", "target", "flag", "flask", "timer", "bench", "body"];

/// Come cambia un programma da una settimana all'altra.
#[derive(Clone, Debug, PartialEq)]
pub struct Plan {
    pub scheme: String,
    pub deload: bool,
    pub deload_first: bool,
    pub cycles: i64,
    pub rir_weeks: String,
    pub rir_sets: String,
}

impl Plan {
    pub fn from(v: &Value) -> Plan {
        let t = |k: &str, d: &str| v[k].as_str().unwrap_or(d).to_string();
        Plan {
            scheme: t("rep_scheme", "fixed"),
            deload: v["deload"].as_bool().unwrap_or(v["deload"].as_i64() == Some(1)),
            deload_first: v["deload_at"] == "first",
            cycles: v["cycles"].as_i64().unwrap_or(WEEKS).clamp(1, MAX_CYCLES),
            rir_weeks: t("rir_weeks", "fixed"),
            rir_sets: t("rir_sets", "fixed"),
        }
    }
    /// Le settimane (o le serie) non sono tutte uguali.
    pub fn periodized(&self) -> bool {
        self.scheme != "fixed" || self.deload || self.rir_weeks != "fixed" || self.rir_sets != "fixed"
    }
    pub fn week(&self, week: i64) -> i64 {
        (week - 1).rem_euclid(self.cycles) + 1
    }
    fn is_deload(&self, week: i64) -> bool {
        self.deload && self.cycles > 1 && self.week(week) == if self.deload_first { 1 } else { self.cycles }
    }

    /// Obiettivo di un esercizio (`sets`, `reps_min`, `reps_max`, `rir`, `custom`) nella settimana `week`.
    pub fn target(&self, week: i64, e: &Value) -> WeekTarget {
        let n = |k: &str, d: i64| e[k].as_i64().unwrap_or(d);
        let (mut sets, lo, hi, base) = (n("sets", 1), n("reps_min", 8), n("reps_max", 8), n("rir", 2));
        let deload = self.is_deload(week);
        let w = self.week(week);
        // Serie scritte a mano per questa settimana: valgono così come sono.
        if let Some(list) = custom_of(e).as_array().and_then(|v| v.iter().find(|c| c["week"].as_i64() == Some(w))) {
            let list: Vec<SetTarget> = list["sets"].as_array().into_iter().flatten().map(|s| {
                let a = s["reps_min"].as_i64().unwrap_or(lo);
                SetTarget::from_json(s, a, s["reps_max"].as_i64().unwrap_or(hi).max(a), s["rir"].as_i64().unwrap_or(base))
            }).collect();
            if let Some(f) = list.first().cloned() {
                return WeekTarget { sets: list.len() as i64, reps_min: f.reps_min, reps_max: f.reps_max, rir: f.rir, deload, list };
            }
        }
        // Valori scelti per questa settimana: vincono su quelli dello schema. Lo scarico automatico si applica comunque
        // sopra, a meno che la settimana dica `deload: "override"`.
        let weeks = list_of(e, "weeks");
        let over = weeks.iter().find(|x| x["week"].as_i64() == Some(w));
        let base_list = list_of(e, "set_list");
        let light = deload && over.is_none_or(|x| x["deload"] != "override");
        // Posto nella progressione: la settimana di scarico iniziale non conta.
        let k = (w - 1 - (self.deload && self.deload_first && self.cycles > 1) as i64).max(0);
        let shift = if light { 0 } else {
            match self.scheme.as_str() {
                "linear" => -k.min(3),
                "reverse" => k.min(3),
                "undulating" => [0, -2, 2, -1][(k % 4) as usize],
                _ => 0,
            }
        };
        if over.is_some() || !base_list.is_empty() {
            let last = (self.cycles - 1 - self.deload as i64).max(1);
            let drift = if light || self.rir_weeks != "variable" { 0 } else { (1.0 - 2.0 * k.min(last) as f64 / last as f64).round() as i64 };
            let list = self.own_list(e, over.unwrap_or(&Value::Null), &base_list, shift, drift, light);
            let f = list[0].clone();
            // Senza serie una per una il RIR della settimana è quello di base, come nello schema qui sotto.
            let rir = if base_list.is_empty() && over.is_none_or(|x| !x["set_list"].is_array()) { list.iter().map(|s| s.rir).min().unwrap_or(f.rir) } else { f.rir };
            return WeekTarget { sets: list.len() as i64, reps_min: f.reps_min, reps_max: f.reps_max, rir, deload, list };
        }
        let mut rir = base;
        if deload {
            sets = (sets + 1) / 2;
            rir = (base + 2).min(5).max(base);
        } else if self.rir_weeks == "variable" {
            let last = (self.cycles - 1 - self.deload as i64).max(1);
            rir = (base + (1.0 - 2.0 * k.min(last) as f64 / last as f64).round() as i64).max(0);
        }
        let reps_min = (lo + shift).max(1);
        let reps_max = (hi + shift).max(reps_min);
        let list = (0..sets).map(|s| {
            let extra = if deload { 0 } else {
                match self.rir_sets.as_str() { "rising" => s.min(2), "falling" => (sets - 1 - s).min(2), _ => 0 }
            };
            SetTarget::new(reps_min, reps_max, rir + extra)
        }).collect();
        WeekTarget { sets, reps_min, reps_max, rir, deload, list }
    }

    /// Serie di una settimana per un esercizio con valori propri: `over` è la voce di `weeks` (o null), `base` il suo `set_list`.
    /// Ogni campo si prende dalla serie della settimana, poi dalla settimana, poi dalla serie base, poi dallo schema.
    fn own_list(&self, e: &Value, over: &Value, base: &[Value], shift: i64, drift: i64, light: bool) -> Vec<SetTarget> {
        let n = |v: &Value, k: &str| v[k].as_i64();
        let own = over["set_list"].as_array().cloned().unwrap_or_default();
        let count = if !own.is_empty() { own.len() as i64 } else {
            n(over, "sets").unwrap_or(if base.is_empty() { n(e, "sets").unwrap_or(1) } else { base.len() as i64 })
        }.max(1);
        let pair = |v: &Value, (dlo, dhi): (i64, i64)| match (n(v, "reps_min"), n(v, "reps_max")) {
            (Some(a), b) => (a, b.unwrap_or(dhi).max(a)),
            (None, Some(b)) => (dlo.min(b), b),
            (None, None) => (dlo, dhi),
        };
        let mut list: Vec<SetTarget> = (0..count).map(|s| {
            let mine = own.get(s as usize).unwrap_or(&Value::Null);
            let b = base.get((s as usize).min(base.len().saturating_sub(1))).unwrap_or(&Value::Null);
            let (lo, hi) = pair(b, (n(e, "reps_min").unwrap_or(8), n(e, "reps_max").unwrap_or(8)));
            let lo = (lo + shift).max(1);
            let (lo, hi) = pair(mine, pair(over, (lo, (hi + shift).max(lo))));
            let rir = n(mine, "rir").or_else(|| n(over, "rir")).unwrap_or_else(|| {
                let start = n(b, "rir").or_else(|| n(e, "rir")).unwrap_or(2);
                // Lo schema fra le serie vale solo se l'esercizio non ha le sue.
                let extra = if light || !base.is_empty() || !own.is_empty() { 0 } else {
                    match self.rir_sets.as_str() { "rising" => s.min(2), "falling" => (count - 1 - s).min(2), _ => 0 }
                };
                (start + drift).max(0) + extra
            });
            let typed = if mine["set_type"].is_string() { mine } else { b };
            let noted = if mine["note"].is_string() { mine } else { b };
            SetTarget { reps_min: lo, reps_max: hi, rir, set_type: set_type(&typed["set_type"]).unwrap_or("working"),
                        note: noted["note"].as_str().map(str::trim).filter(|x| !x.is_empty()).map(str::to_string) }
        }).collect();
        if light {
            list.truncate(((count + 1) / 2) as usize);
            for s in &mut list { s.rir = (s.rir + 2).min(5).max(s.rir); }
        }
        list
    }
}

/// Un elenco dell'esercizio (`weeks`, `set_list`); vuoto se manca.
fn list_of(e: &Value, key: &str) -> Vec<Value> {
    e[key].as_array().cloned().unwrap_or_default()
}

/// L'esercizio ha valori propri, serie per serie o settimana per settimana.
pub fn has_own(e: &Value) -> bool {
    e["weeks"].is_array() || e["set_list"].is_array()
}

/// Aggiunge agli esercizi di un giorno (in ordine di posizione) i loro `weeks`, `set_list` e `note`, se ci sono.
///
/// Stanno in una tabella a parte, per giorno + esercizio (+ quante volte l'esercizio è già comparso nel giorno), e non
/// nelle righe di `program_exercises`: quelle si riscrivono a ogni salvataggio, e un dispositivo con la versione
/// precedente le rimanderebbe senza i campi che non conosce, cancellandoli a tutti.
pub fn attach(conn: &Connection, day: i64, ex: &mut [Value]) -> CoreResult<()> {
    let list = rows(conn, "SELECT * FROM program_targets WHERE day_id = ?1", [day])?;
    if list.is_empty() {
        return Ok(());
    }
    for (e, slot) in slots(ex) {
        let Some(r) = list.iter().find(|r| r["exercise_id"].as_i64() == ex[e]["exercise_id"].as_i64() && r["slot"].as_i64() == Some(slot)) else { continue };
        for k in ["weeks", "set_list"] {
            if let Some(v) = r[k].as_str().and_then(|t| serde_json::from_str::<Value>(t).ok()).filter(Value::is_array) { ex[e][k] = v; }
        }
        if r["note"].is_string() { ex[e]["note"] = r["note"].clone(); }
    }
    Ok(())
}

/// (posizione nell'elenco, quante volte quell'esercizio è già comparso + 1).
fn slots(ex: &[Value]) -> Vec<(usize, i64)> {
    (0..ex.len()).map(|k| (k, ex[..=k].iter().filter(|x| x["exercise_id"] == ex[k]["exercise_id"]).count() as i64)).collect()
}

/// Esercizi di un giorno con tutto ciò che serve a `Plan::target`.
pub fn day_exercises(conn: &Connection, day: i64) -> CoreResult<Vec<Value>> {
    let mut ex = rows(conn, "SELECT pe.*, e.name, e.short, e.muscle, e.unilateral FROM program_exercises pe JOIN exercises e ON e.id = pe.exercise_id WHERE pe.day_id = ?1 ORDER BY pe.position, pe.gid", [day])?;
    attach(conn, day, &mut ex)?;
    Ok(ex)
}

/// Riscrive i valori propri degli esercizi di un giorno, toccando solo le righe cambiate.
fn write_extras(conn: &Connection, day: i64, ex: &[Value]) -> CoreResult<()> {
    let text = |v: &Value| if v.is_array() { json!(v.to_string()) } else { v.clone() };
    let mut want: Vec<(Option<i64>, i64, [Value; 3])> = Vec::new();
    for (k, slot) in slots(ex) {
        let v = EXTRAS.map(|x| text(&ex[k][x]));
        if v.iter().any(|x| !x.is_null()) { want.push((ex[k]["exercise_id"].as_i64(), slot, v)); }
    }
    let have = rows(conn, "SELECT * FROM program_targets WHERE day_id = ?1", [day])?;
    for h in &have {
        if !want.iter().any(|w| w.0 == h["exercise_id"].as_i64() && Some(w.1) == h["slot"].as_i64()) {
            conn.execute("DELETE FROM program_targets WHERE day_id = ?1 AND exercise_id = ?2 AND slot = ?3", (day, h["exercise_id"].as_i64(), h["slot"].as_i64()))?;
        }
    }
    for (eid, slot, v) in &want {
        let same = have.iter().any(|h| h["exercise_id"].as_i64() == *eid && h["slot"].as_i64() == Some(*slot) && EXTRAS.iter().zip(v).all(|(k, x)| h[*k] == *x));
        if !same {
            conn.execute("INSERT INTO program_targets (day_id, exercise_id, slot, weeks, set_list, note) VALUES (?1,?2,?3,?4,?5,?6)
                ON CONFLICT(day_id, exercise_id, slot) DO UPDATE SET weeks = excluded.weeks, set_list = excluded.set_list, note = excluded.note",
                (day, eid, slot, v[0].as_str(), v[1].as_str(), v[2].as_str()))?;
        }
    }
    Ok(())
}

/// Le serie scritte a mano di un esercizio: elenco JSON, oppure il testo della colonna.
pub fn custom_of(e: &Value) -> Value {
    match &e["custom"] {
        Value::String(t) => serde_json::from_str(t).unwrap_or(Value::Null),
        v => v.clone(),
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct SetTarget {
    pub reps_min: i64,
    pub reps_max: i64,
    pub rir: i64,
    pub set_type: &'static str,
    pub note: Option<String>,
}
impl SetTarget {
    fn new(reps_min: i64, reps_max: i64, rir: i64) -> SetTarget {
        SetTarget {
            reps_min,
            reps_max,
            rir,
            set_type: "working",
            note: None,
        }
    }
    fn from_json(s: &Value, reps_min: i64, reps_max: i64, rir: i64) -> SetTarget {
        SetTarget {
            reps_min,
            reps_max,
            rir,
            set_type: set_type(&s["set_type"]).unwrap_or("working"),
            note: s["note"]
                .as_str()
                .map(str::trim)
                .filter(|x| !x.is_empty())
                .map(str::to_string),
        }
    }
}

/// Obiettivo di un esercizio in una settimana: `reps_*` e `rir` sono quelli di partenza, `list` serie per serie.
pub struct WeekTarget {
    pub sets: i64,
    pub reps_min: i64,
    pub reps_max: i64,
    pub rir: i64,
    pub deload: bool,
    pub list: Vec<SetTarget>,
}

impl WeekTarget {
    /// Le serie, una per una.
    pub fn sets_json(&self) -> Value {
        json!(self.list.iter().map(|s| json!({ "reps_min": s.reps_min, "reps_max": s.reps_max, "rir": s.rir, "set_type": s.set_type, "note": s.note })).collect::<Vec<_>>())
    }
}

/// L'andamento scritto in un programma.
pub fn plan_of(conn: &Connection, program_id: i64) -> CoreResult<Plan> {
    Ok(Plan::from(&row(conn, "SELECT rep_scheme, deload, deload_at, cycles, rir_weeks, rir_sets FROM programs WHERE id = ?1", [program_id], "scheda")?))
}

/// Il giro in corso di un programma: in un giro ogni seduta si fa una volta, in qualunque ordine.
pub struct Round {
    /// Giorni già fatti in questo giro (sedute e riposi).
    pub done: HashSet<i64>,
    /// Settimana del ciclo (1…WEEKS) della prossima seduta: avanza a ogni giro concluso.
    pub week: i64,
}

/// Ricava il giro dallo storico, senza scrivere nulla: una seduta fuori ordine conta come fatta e quelle saltate
/// restano da fare; rifare una seduta dello stesso giro non ne cancella un'altra né avvicina la fine del giro.
/// Contano gli id dei giorni e non le posizioni: cambiare l'ordine del programma non cambia ciò che è già fatto.
pub fn round(conn: &Connection, program_id: i64) -> CoreResult<Round> {
    let days: Vec<(i64, bool)> = rows(conn, "SELECT id, kind FROM program_days WHERE program_id = ?1 ORDER BY position, gid", [program_id])?
        .iter().map(|d| (d["id"].as_i64().unwrap_or(0), d["kind"] == "rest")).collect();
    let training: HashSet<i64> = days.iter().filter(|d| !d.1).map(|d| d.0).collect();
    let mut out = Round { done: HashSet::new(), week: 1 };
    if training.is_empty() {
        return Ok(out);
    }
    let cycles = plan_of(conn, program_id)?.cycles;
    // Riposi in coda: dopo l'ultima seduta il giro resta aperto finché si segnano o si ricomincia.
    let tail: Vec<i64> = days.iter().rev().take_while(|d| d.1).map(|d| d.0).collect();
    let events = rows(conn, "SELECT d.id, w.started_at AS at, w.gid AS n, w.week FROM workouts w JOIN program_days d ON d.id = w.program_day_id
        WHERE d.program_id = ?1 AND w.status = 'done'
        UNION ALL SELECT d.id, r.at, r.gid, NULL FROM rest_done r JOIN program_days d ON d.id = r.program_day_id WHERE d.program_id = ?1
        ORDER BY at, n", [program_id])?;
    for e in &events {
        let Some(day) = e["id"].as_i64() else { continue };
        // La settimana scritta sulla seduta vince: aggiungere un giorno al programma non fa ripartire il ciclo.
        out.week = e["week"].as_i64().unwrap_or(out.week);
        if training.contains(&day) && training.is_subset(&out.done) {
            out.done.clear();
        }
        let closes = out.done.insert(day) && training.contains(&day) && training.is_subset(&out.done);
        if closes {
            out.week = out.week % cycles + 1;
        }
        if training.is_subset(&out.done) && tail.iter().all(|r| out.done.contains(r)) {
            out.done.clear();
        }
    }
    // Il programma può essere stato accorciato dopo l'ultima seduta.
    out.week = (out.week - 1).rem_euclid(cycles) + 1;
    Ok(out)
}

/// Settimana del ciclo da cui parte la prossima seduta: segue i giri fatti, non il calendario.
pub fn current_week(conn: &Connection, program_id: i64) -> CoreResult<i64> {
    Ok(round(conn, program_id)?.week)
}

/// `training.programs.reorder {id, day_ids}`: nuovo ordine di tutti i giorni del programma, riposi compresi.
/// Scrive solo le posizioni cambiate: esercizi, carichi, sedute fatte e seduta in corso non si toccano.
pub fn reorder(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let id = opt_i(a, "id").ok_or_else(|| CoreError::arg("id"))?;
    let want: Vec<i64> = a["day_ids"].as_array().ok_or_else(|| CoreError::arg("day_ids"))?.iter().filter_map(Value::as_i64).collect();
    let tx = conn.unchecked_transaction()?;
    let have = rows(&tx, "SELECT id, position FROM program_days WHERE program_id = ?1", [id])?;
    let ids: HashSet<i64> = have.iter().filter_map(|d| d["id"].as_i64()).collect();
    if want.len() != have.len() || want.iter().copied().collect::<HashSet<i64>>() != ids {
        return Err(CoreError::new("stale", "La scheda è cambiata nel frattempo: riapri l’ordine delle sedute e riprova."));
    }
    for (k, day) in want.iter().enumerate() {
        tx.execute("UPDATE program_days SET position = ?1 WHERE id = ?2 AND position != ?1", (k as i64 + 1, day))?;
    }
    tx.commit()?;
    Ok(json!({ "saved": true }))
}

/// `training.programs.reorder_exercises {program_day_id, program_exercise_ids, preview?}`.
/// Riordina gli esercizi di un giorno trascinandoli: id di riga (i duplicati restano distinti),
/// insieme esatto o errore `stale`, transazione, solo righe cambiate. Una superserie si muove
/// come blocco: se il nuovo ordine la spezza o ne cambia l'ordine interno, errore chiaro
/// (prima si scioglie la superserie). Gli extras (`weeks/set_list/note`) seguono la riga.
pub fn reorder_exercises(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let day = opt_i(a, "program_day_id").ok_or_else(|| CoreError::arg("program_day_id"))?;
    let want: Vec<i64> = a["program_exercise_ids"].as_array().ok_or_else(|| CoreError::arg("program_exercise_ids"))?
        .iter().filter_map(Value::as_i64).collect();
    let preview = a["preview"].as_bool().unwrap_or(false);
    let tx = conn.unchecked_transaction()?;
    let mut ex = day_exercises(&tx, day)?;
    if ex.is_empty() {
        let exists: bool = tx.query_row("SELECT EXISTS(SELECT 1 FROM program_days WHERE id = ?1)", [day], |r| r.get(0))?;
        if !exists { return Err(CoreError::not_found("giorno della scheda")); }
        return Ok(json!({ "saved": !preview, "preview": preview, "changed": 0, "before": [], "after": [] }));
    }
    let have: Vec<i64> = ex.iter().filter_map(|e| e["id"].as_i64()).collect();
    if want.len() != have.len() || want.iter().copied().collect::<HashSet<i64>>() != have.iter().copied().collect::<HashSet<i64>>() {
        return Err(CoreError::new("stale", "La scheda è cambiata nel frattempo: riapri l'ordine degli esercizi e riprova."));
    }
    // Blocchi superserie attuali: devono restare consecutivi e nello stesso ordine interno.
    let mut blocks: Vec<Vec<i64>> = Vec::new();
    for e in &ex {
        let id = e["id"].as_i64().unwrap_or(0);
        match e["superset"].as_str() {
            Some(l) if blocks.last().is_some_and(|b: &Vec<i64>| {
                ex.iter().find(|x| x["id"].as_i64() == b.first().copied()).and_then(|x| x["superset"].as_str()) == Some(l)
            }) => blocks.last_mut().unwrap().push(id),
            _ => blocks.push(vec![id]),
        }
    }
    for b in blocks.iter().filter(|b| b.len() > 1) {
        let at: Vec<usize> = b.iter().filter_map(|id| want.iter().position(|x| x == id)).collect();
        if at.windows(2).any(|p| p[1] != p[0] + 1) {
            return Err(CoreError::new("invalid_argument",
                "Una superserie si sposta come blocco, senza cambiare l'ordine dei suoi esercizi: scioglila prima se vuoi separarli."));
        }
    }
    let before: Vec<Value> = ex.iter().map(|e| json!({ "id": e["id"], "exercise_id": e["exercise_id"], "name": e["name"], "position": e["position"] })).collect();
    ex.sort_by_key(|e| want.iter().position(|x| Some(*x) == e["id"].as_i64()).unwrap_or(usize::MAX));
    let after: Vec<Value> = ex.iter().enumerate().map(|(k, e)| json!({ "id": e["id"], "exercise_id": e["exercise_id"], "name": e["name"], "position": k as i64 + 1 })).collect();
    let changed = before.iter().zip(&after).filter(|(b, a)| b["id"] != a["id"]).count();
    if !preview {
        for (k, e) in ex.iter().enumerate() {
            tx.execute("UPDATE program_exercises SET position = ?1 WHERE id = ?2 AND position != ?1", (k as i64 + 1, e["id"].as_i64()))?;
        }
        // Gli extras sono per occorrenza: riscritti dall'elenco riordinato seguono la loro riga.
        if changed > 0 { write_extras(&tx, day, &ex)?; }
        tx.commit()?;
    }
    Ok(json!({ "saved": !preview, "preview": preview, "changed": changed, "before": before, "after": after }))
}

// ---------- La scheda dopo la seduta ----------

/// Un esercizio della seduta aperta con le sue serie di lavoro. `plan`: la riga della scheda a cui corrisponde.
struct Trained { id: i64, name: String, position: i64, sets: i64, superset: Option<String>, reps: i64, rir: i64, first: i64, plan: Option<usize>, swapped: bool, gone: bool }

fn stale() -> CoreError {
    CoreError::new("stale", "La scheda è cambiata nel frattempo: non l'ho toccata.")
}

/// Il giorno com'è adesso, senza i carichi: quelli li aggiorna «Termina».
fn day_stamp(day: i64, ex: &[Value]) -> String {
    use std::hash::{Hash, Hasher};
    let mut h = std::collections::hash_map::DefaultHasher::new();
    day.hash(&mut h);
    for e in ex {
        for k in ["id", "position", "exercise_id", "sets", "reps_min", "reps_max", "rir", "rest_s", "superset", "custom", "weeks", "set_list", "note"] { e[k].to_string().hash(&mut h); }
    }
    format!("{:x}", h.finish())
}

/// A quale superserie appartiene ogni esercizio: solo gruppi vicini, di almeno due.
fn superset_runs(labels: &[Option<String>]) -> Vec<Option<usize>> {
    let list: Vec<Value> = labels.iter().map(|l| json!({ "superset": l })).collect();
    let (mut out, mut n) = (Vec::new(), 0);
    for g in groups(&list) {
        let id = if g.len() > 1 { n += 1; Some(n - 1) } else { None };
        out.extend(std::iter::repeat(id).take(g.len()));
    }
    out
}

/// `training.workout.plan_changes {workout_id}` → `{changes, plan, name}`: in che cosa la seduta aperta è diversa dalla sua scheda.
/// Contano esercizi, ordine e numero di serie di lavoro; carichi, ripetizioni e riscaldamento no. Una serie non fatta c'è ancora:
/// si chiede prima di «Termina», che le toglie. `plan` è un testo da ridare a `plan_apply` così com'è.
/// Voci: `added {name, sets}` · `removed {name}` · `replaced {from, to}` · `sets {name, from, to}` · `order {names}` · `superset {groups}`.
/// Se cambia solo una superserie, senza spostare niente, non si chiede nulla.
pub fn workout_changes(conn: &Connection, workout_id: i64) -> CoreResult<Value> {
    let w = row(conn, "SELECT w.status, w.week, w.program_day_id, d.name, d.program_id FROM workouts w LEFT JOIN program_days d ON d.id = w.program_day_id WHERE w.id = ?1", [workout_id], "seduta")?;
    if w["status"] != "active" && w["status"] != "paused" {
        return Err(CoreError::new("not_active", "Questa seduta è già chiusa."));
    }
    let (Some(day), Some(program)) = (w["program_day_id"].as_i64(), w["program_id"].as_i64()) else {
        return Ok(json!({ "changes": [], "plan": null, "name": null }));
    };
    let ex = day_exercises(conn, day)?;
    let plan = plan_of(conn, program)?;
    let week = w["week"].as_i64().unwrap_or(1);
    let count: Vec<i64> = ex.iter().map(|e| plan.target(week, e).list.iter().filter(|s| s.set_type != "warmup").count() as i64).collect();
    let mut list: Vec<Trained> = rows(conn, "SELECT s.exercise_id, e.name, s.position, COUNT(*) AS sets, MAX(s.superset) AS superset, MAX(s.target_reps) AS reps, MIN(s.target_rir) AS rir, MIN(s.set_index) AS k,
            (SELECT MIN(x.id) FROM workout_sets x WHERE x.workout_id = ?1 AND x.position = s.position AND x.exercise_id = s.exercise_id) AS first
        FROM workout_sets s JOIN exercises e ON e.id = s.exercise_id WHERE s.workout_id = ?1 AND s.set_type != 'warmup' GROUP BY s.position, s.exercise_id ORDER BY s.position, k", [workout_id])?
        .iter().map(|r| Trained {
            id: r["exercise_id"].as_i64().unwrap_or(0), name: r["name"].as_str().unwrap_or("").into(), position: r["position"].as_i64().unwrap_or(0), sets: r["sets"].as_i64().unwrap_or(1),
            superset: r["superset"].as_str().map(String::from), reps: r["reps"].as_i64().unwrap_or(10), rir: r["rir"].as_i64().unwrap_or(2), first: r["first"].as_i64().unwrap_or(0), plan: None, swapped: false, gone: false,
        }).collect();

    // Le serie nascono tutte insieme all'avvio, in fila nell'ordine della scheda, e sostituendo un esercizio restano le stesse righe:
    // dal numero della prima si sa quale posto aveva, anche se dopo lo si è spostato.
    let size: Vec<i64> = ex.iter().map(|e| plan.target(week, e).list.len() as i64).collect();
    let ahead: Vec<i64> = size.iter().scan(0, |n, k| { let at = *n; *n += k; Some(at) }).collect();
    let mut born: Vec<Option<usize>> = vec![None; list.len()];

    // Prima lo stesso esercizio allo stesso posto, poi lo stesso esercizio altrove, poi chi ha preso il posto di uno che manca:
    // seguendo le sue serie, o perché sta dove stava quello.
    let mut used = vec![false; ex.len()];
    for pass in 0..4 {
        if pass == 2 {
            let known: Vec<(i64, usize)> = list.iter().filter_map(|t| t.plan.map(|i| (t.first, i))).collect();
            let start = known.iter().map(|(first, i)| first - ahead[*i]).chain(list.iter().map(|t| t.first)).min().unwrap_or(0);
            let slot = |first: i64| (0..ex.len()).find(|i| (start + ahead[*i]..start + ahead[*i] + size[*i]).contains(&first));
            // Se la fila non torna (scheda cambiata, seduta arrivata da un altro dispositivo) non se ne ricava niente.
            if known.iter().all(|(first, i)| slot(*first) == Some(*i)) { born = list.iter().map(|t| slot(t.first)).collect(); }
        }
        for (k, t) in list.iter_mut().enumerate().filter(|(_, t)| t.plan.is_none()) {
            let hit = (0..ex.len()).find(|i| {
                let (same, here) = (ex[*i]["exercise_id"].as_i64() == Some(t.id), *i as i64 + 1 == t.position);
                !used[*i] && match pass { 0 => same && here, 1 => same, 2 => born[k] == Some(*i) && count[*i] > 0, _ => here && count[*i] > 0 }
            });
            if let Some(i) = hit { used[i] = true; t.plan = Some(i); t.swapped = pass >= 2; }
        }
    }
    // Sostituito a metà: le serie già fatte restano al vecchio, allo stesso posto o dove il nuovo è nato. È sempre una sostituzione.
    for k in 0..list.len() {
        if list[k].plan.is_some() { continue }
        let old = (0..list.len()).find(|o| *o != k && !list[*o].gone && (list[*o].position == list[k].position || born[k].is_some() && born[k] == list[*o].plan) && list[*o].plan.is_some_and(|i| list[*o].sets < count[i]));
        if let Some(o) = old {
            let (i, n) = (list[o].plan.take(), list[o].sets);
            list[o].gone = true;
            list[k].plan = i; list[k].swapped = true; list[k].sets += n;
        }
    }
    list.retain(|t| !t.gone);

    let name = |i: usize| ex[i]["name"].clone();
    let mut changes = Vec::new();
    for t in &list {
        match t.plan {
            Some(i) => {
                if t.swapped { changes.push(json!({ "kind": "replaced", "from": name(i), "to": t.name })); }
                if t.sets != count[i] { changes.push(json!({ "kind": "sets", "name": t.name, "from": count[i], "to": t.sets })); }
            }
            None => changes.push(json!({ "kind": "added", "name": t.name, "sets": t.sets })),
        }
    }
    for i in (0..ex.len()).filter(|i| !used[*i] && count[*i] > 0) { changes.push(json!({ "kind": "removed", "name": name(i) })); }
    let kept: Vec<usize> = list.iter().filter_map(|t| t.plan).collect();
    if kept.windows(2).any(|p| p[0] > p[1]) {
        changes.push(json!({ "kind": "order", "names": list.iter().map(|t| t.name.clone()).collect::<Vec<_>>() }));
    }
    if changes.is_empty() {
        return Ok(json!({ "changes": [], "plan": null, "name": w["name"] }));
    }

    let mine: Vec<Option<String>> = list.iter().map(|t| t.superset.clone()).collect();
    let theirs: Vec<Option<String>> = list.iter().map(|t| t.plan.and_then(|i| label(&ex[i]).map(String::from))).collect();
    let (runs, before) = (superset_runs(&mine), superset_runs(&theirs));
    if runs != before {
        let n = runs.iter().flatten().max().map_or(0, |m| m + 1);
        let named: Vec<Vec<&str>> = (0..n).map(|g| list.iter().zip(&runs).filter(|(_, r)| **r == Some(g)).map(|(t, _)| t.name.as_str()).collect()).collect();
        changes.push(json!({ "kind": "superset", "groups": named }));
    }
    let mut want: Vec<Value> = list.iter().enumerate().map(|(k, t)| {
        let superset = match runs[k] { None => None, Some(_) if runs == before => theirs[k].clone(), Some(g) => Some(((b'A' + (g % 26) as u8) as char).to_string()) };
        json!({ "row": t.plan.map(|i| ex[i]["id"].clone()), "exercise_id": t.id, "swapped": t.swapped, "delta": t.plan.map_or(0, |i| t.sets - count[i]),
                "sets": t.sets, "reps": t.reps, "rir": t.rir, "superset": superset })
    }).collect();
    // Una riga di solo riscaldamento non si confronta: resta dov'era.
    for i in (0..ex.len()).filter(|i| !used[*i] && count[*i] == 0) {
        want.insert(i.min(want.len()), json!({ "row": ex[i]["id"], "exercise_id": ex[i]["exercise_id"], "delta": 0, "superset": null }));
    }
    let token = json!({ "day": day, "stamp": day_stamp(day, &ex), "want": want }).to_string();
    Ok(json!({ "changes": changes, "plan": token, "name": w["name"] }))
}

/// Serie in più o in meno in tutto ciò che dice quante sono: la riga, le sue serie una per una, le settimane.
/// Una serie in più è uguale all'ultima di lavoro; ne resta sempre almeno una.
fn resize(e: &mut Value, delta: i64) {
    if delta == 0 { return }
    let working = |s: &Value| set_type(&s["set_type"]) != Some("warmup");
    let fit = |v: &mut Value| {
        let Some(list) = v.as_array_mut() else { return };
        for _ in 0..delta.abs() {
            let Some(last) = list.iter().rposition(working) else { return };
            if delta > 0 {
                if list.len() < 20 { let copy = list[last].clone(); list.insert(last + 1, copy); }
            } else if list.iter().filter(|s| working(s)).count() > 1 { list.remove(last); }
        }
    };
    let number = |v: &Value| v.as_i64().map(|n| json!((n + delta).clamp(1, 20)));
    fit(&mut e["set_list"]);
    e["sets"] = match e["set_list"].as_array() { Some(l) => json!(l.len()), None => number(&e["sets"]).unwrap_or(json!(1)) };
    for week in e["weeks"].as_array_mut().into_iter().flatten() {
        fit(&mut week["set_list"]);
        if week["set_list"].is_null() { week.as_object_mut().map(|m| m.remove("set_list")); }
        if let Some(n) = number(&week["sets"]) { week["sets"] = n; } else { week.as_object_mut().map(|m| m.remove("sets")); }
    }
    let mut custom = custom_of(e);
    if let Some(list) = custom.as_array_mut() {
        for week in list { fit(&mut week["sets"]); }
        e["custom"] = json!(custom.to_string());
    }
}

/// `training.workout.plan_apply {workout_id, plan}` → `{saved, items}`: porta nella scheda ciò che `plan_changes` ha mostrato.
/// Si chiama dopo «Termina», così «Annulla» (`trash.flip {items, to: "before"}`) non trova i carichi cambiati in mezzo.
/// Se intanto il giorno è cambiato non scrive nulla (`stale`). Un esercizio sostituito o aggiunto resta senza carico: lo propone l'ultima volta.
pub fn apply_workout(conn: &Connection, workout_id: i64, token: &str) -> CoreResult<Value> {
    let p: Value = serde_json::from_str(token)?;
    let want = p["want"].as_array().filter(|l| !l.is_empty()).ok_or_else(|| CoreError::arg("plan"))?;
    let day = p["day"].as_i64().ok_or_else(|| CoreError::arg("plan"))?;
    let mine = row(conn, "SELECT program_day_id FROM workouts WHERE id = ?1", [workout_id], "seduta")?;
    let ex = day_exercises(conn, day)?;
    if mine["program_day_id"].as_i64() != Some(day) || p["stamp"] != day_stamp(day, &ex).as_str() {
        return Err(stale());
    }
    if want.len() > 30 {
        return Err(CoreError::new("invalid_argument", "Un giorno della scheda può avere al massimo 30 esercizi."));
    }
    let mut next = Vec::new();
    for w in want {
        let mut e = match w["row"].as_i64() {
            Some(id) => ex.iter().find(|e| e["id"].as_i64() == Some(id)).cloned().ok_or_else(stale)?,
            None => {
                let hi = w["reps"].as_i64().unwrap_or(10).max(1);
                json!({ "id": null, "sets": w["sets"].as_i64().unwrap_or(3).clamp(1, 20), "reps_min": (hi - 2).max(1), "reps_max": hi, "rir": w["rir"].as_i64().unwrap_or(2),
                        "rest_s": crate::training_a::default_rest(conn), "load_kg": null, "custom": null })
            }
        };
        if w["swapped"] == true { e["load_kg"] = Value::Null; }
        e["exercise_id"] = w["exercise_id"].clone();
        e["superset"] = w["superset"].clone();
        resize(&mut e, w["delta"].as_i64().unwrap_or(0));
        next.push(e);
    }
    let items = crate::sync::undo::recorded(conn, || {
        for old in ex.iter().filter(|o| !next.iter().any(|e| e["id"] == o["id"])) {
            conn.execute("DELETE FROM program_exercises WHERE id = ?1", [old["id"].as_i64()])?;
        }
        for (k, e) in next.iter().enumerate() {
            let (at, load, label, custom) = (k as i64 + 1, e["load_kg"].as_f64(), e["superset"].as_str(), e["custom"].as_str());
            if let Some(id) = e["id"].as_i64() {
                conn.execute("UPDATE program_exercises SET position = ?2, exercise_id = ?3, sets = ?4, load_kg = ?5, superset = ?6, custom = ?7
                    WHERE id = ?1 AND (position, exercise_id, sets, load_kg, superset, custom) IS NOT (?2, ?3, ?4, ?5, ?6, ?7)",
                    (id, at, e["exercise_id"].as_i64(), e["sets"].as_i64(), load, label, custom))?;
            } else {
                conn.execute("INSERT INTO program_exercises (day_id, position, exercise_id, sets, reps_min, reps_max, rir, load_kg, rest_s, superset) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10)",
                    (day, at, e["exercise_id"].as_i64(), e["sets"].as_i64(), e["reps_min"].as_i64(), e["reps_max"].as_i64(), e["rir"].as_i64(), load, e["rest_s"].as_i64(), label))?;
            }
        }
        write_extras(conn, day, &next)
    })?;
    Ok(json!({ "saved": true, "items": items }))
}

/// `training.programs.replace_exercise {program_day_id, from_exercise_id, to_exercise_id, position?, keep_load?, preview?}`.
/// Sostituisce un esercizio in una seduta del programma conservando posizione, serie, ripetizioni, RIR,
/// recupero, superserie, valori propri (`weeks`, `set_list`, `note`) e serie scritte a mano (`custom`).
/// Il carico si azzera di norma: era dell'esercizio precedente (`keep_load: true` per tenerlo).
/// Con `position` si sceglie quale occorrenza, se lo stesso esercizio compare più volte nel giorno.
pub fn replace_exercise(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let day = opt_i(a, "program_day_id").ok_or_else(|| CoreError::arg("program_day_id"))?;
    let from = opt_i(a, "from_exercise_id").ok_or_else(|| CoreError::arg("from_exercise_id"))?;
    let to = opt_i(a, "to_exercise_id").ok_or_else(|| CoreError::arg("to_exercise_id"))?;
    if from == to {
        return Err(CoreError::new(
            "invalid_argument",
            "L'esercizio nuovo è lo stesso di quello da sostituire.",
        ));
    }
    let tx = conn.unchecked_transaction()?;
    let target = row(
        &tx,
        "SELECT id, name FROM exercises WHERE id = ?1",
        [to],
        "esercizio",
    )?;
    let mut ex = day_exercises(&tx, day)?;
    let occurrences: Vec<usize> = ex
        .iter()
        .enumerate()
        .filter(|(_, e)| e["exercise_id"].as_i64() == Some(from))
        .map(|(k, _)| k)
        .collect();
    let index = match opt_i(a, "position") {
        Some(pos) => ex
            .iter()
            .position(|e| {
                e["position"].as_i64() == Some(pos) && e["exercise_id"].as_i64() == Some(from)
            })
            .ok_or_else(|| CoreError::not_found("esercizio nel giorno"))?,
        None if occurrences.len() == 1 => occurrences[0],
        None if occurrences.is_empty() => return Err(CoreError::not_found("esercizio nel giorno")),
        None => {
            return Err(CoreError::new(
                "ambiguous",
                "L'esercizio compare più volte nel giorno: indica `position`.",
            ))
        }
    };
    let before = ex[index].clone();
    let keep_load = a["keep_load"].as_bool().unwrap_or(false);
    // Adattamento opzionale (sostituzione intelligente): ripetizioni/recupero/carico nuovi nella
    // stessa transazione; senza, restano quelli di prima e il carico si azzera salvo keep_load.
    let changed = tx.execute(
        "UPDATE program_exercises SET exercise_id = ?1,
            load_kg = CASE WHEN ?4 IS NOT NULL THEN ?4 WHEN ?2 THEN load_kg ELSE NULL END,
            reps_min = COALESCE(?5, reps_min), reps_max = COALESCE(?6, reps_max), rest_s = COALESCE(?7, rest_s)
         WHERE id = ?3",
        (to, keep_load as i64, before["id"].as_i64(), a["adapt_load_kg"].as_f64(),
         opt_i(a, "adapt_reps_min"), opt_i(a, "adapt_reps_max"), opt_i(a, "adapt_rest_s")))?;
    if changed == 0 {
        return Err(CoreError::not_found("esercizio nel giorno"));
    }
    // I valori propri (`weeks`, `set_list`, `note`) stanno per «n-esima occorrenza dello stesso esercizio nel
    // giorno»: cambiando un esercizio cambia la numerazione sia di quelli vecchi sia di quelli nuovi. Si
    // riscrivono per tutto il giorno con la stessa funzione del salvataggio.
    ex[index]["exercise_id"] = json!(to);
    write_extras(&tx, day, &ex)?;
    ex = day_exercises(&tx, day)?;
    let after = ex[index].clone();
    let preview = a["preview"].as_bool() == Some(true);
    if preview {
        tx.rollback()?;
    } else {
        tx.commit()?;
    }
    Ok(
        json!({ "saved": !preview, "preview": preview, "program_day_id": day, "position": before["position"],
               "from_exercise_id": from, "to_exercise_id": to, "to_name": target["name"],
               "kept": { "sets": after["sets"], "reps_min": after["reps_min"], "reps_max": after["reps_max"], "rir": after["rir"],
                         "rest_s": after["rest_s"], "superset": after["superset"], "custom": custom_of(&after),
                         "weeks": after["weeks"], "set_list": after["set_list"], "note": after["note"] },
               "load_kg": after["load_kg"] }),
    )
}

/// Le settimane di un esercizio, per l'anteprima.
pub fn weeks(a: &Value) -> CoreResult<Value> {
    if a["rep_scheme"].as_str().is_some_and(|s| !SCHEMES.contains(&s)) {
        return Err(CoreError::arg("rep_scheme"));
    }
    let n = |k: &str, d: i64| a[k].as_i64().unwrap_or(d);
    let plan = Plan::from(a);
    // Le settimane oltre il ciclo non contano: chi lo accorcia nell'editor continua a vedere la tabella.
    let mut c = Check { errors: Vec::new(), warnings: Vec::new() };
    let (weeks, set_list) = (check_weeks(&mut c, &a["weeks"], "", MAX_CYCLES, true), check_set_list(&mut c, &a["set_list"], "", true));
    if !c.errors.is_empty() {
        return Err(CoreError::new("invalid_argument", message(&c.errors)));
    }
    let e = json!({ "sets": n("sets", 3), "reps_min": n("reps_min", 8), "reps_max": n("reps_max", 10), "rir": n("rir", 2), "custom": a["custom"], "weeks": weeks, "set_list": set_list });
    Ok(week_table(&plan, &e))
}

/// Tutte le settimane di un esercizio: `[{week, sets, reps_min, reps_max, rir, deload, list}]`.
fn week_table(plan: &Plan, e: &Value) -> Value {
    json!((1..=plan.cycles).map(|w| {
        let t = plan.target(w, e);
        json!({ "week": w, "sets": t.sets, "reps_min": t.reps_min, "reps_max": t.reps_max, "rir": t.rir, "deload": t.deload, "list": t.sets_json() })
    }).collect::<Vec<_>>())
}

/// Durata stimata in minuti (multipli di 5): 60 s di lavoro a serie, i recuperi e 5 min di avvio.
/// In una superserie il recupero (il più lungo del gruppo) si fa una volta a giro.
pub fn estimate_minutes(exercises: &[Value]) -> i64 {
    let mut secs = 0;
    for group in groups(exercises) {
        let sets: Vec<i64> = group.iter().map(|e| e["sets"].as_i64().unwrap_or(0)).collect();
        let rest = group.iter().map(|e| e["rest_s"].as_i64().unwrap_or(120)).max().unwrap_or(0);
        secs += sets.iter().sum::<i64>() * 60 + sets.iter().max().copied().unwrap_or(0) * rest;
    }
    if secs == 0 {
        return 0;
    }
    (((secs as f64 / 60.0 + 5.0) / 5.0).round() as i64 * 5).max(5)
}

/// Esercizi consecutivi con la stessa etichetta di superserie; gli altri da soli.
fn groups(exercises: &[Value]) -> Vec<&[Value]> {
    let mut out = Vec::new();
    let mut start = 0;
    for i in 1..=exercises.len() {
        let same = i < exercises.len() && label(&exercises[i]).is_some() && label(&exercises[i]) == label(&exercises[start]);
        if !same {
            out.push(&exercises[start..i]);
            start = i;
        }
    }
    out
}

fn label(e: &Value) -> Option<&str> {
    e["superset"].as_str().map(str::trim).filter(|s| !s.is_empty())
}

pub fn norm(s: &str) -> String {
    s.to_lowercase()
        .chars()
        .map(|c| match c {
            'à' | 'á' => 'a', 'è' | 'é' => 'e', 'ì' | 'í' => 'i', 'ò' | 'ó' => 'o', 'ù' | 'ú' => 'u',
            c if c.is_alphanumeric() => c,
            _ => ' ',
        })
        .collect::<String>()
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

struct Check {
    errors: Vec<Value>,
    warnings: Vec<String>,
}

impl Check {
    fn err(&mut self, path: &str, message: impl Into<String>) {
        self.errors.push(json!({ "path": path, "message": message.into() }));
    }

    fn unknown_keys(&mut self, v: &Value, allowed: &[&str], path: &str) {
        for k in v.as_object().into_iter().flat_map(Map::keys) {
            if !allowed.contains(&k.as_str()) {
                self.err(&format!("{path}{k}"), format!("Campo sconosciuto «{k}». Campi ammessi: {}.", allowed.join(", ")));
            }
        }
    }

    /// Intero facoltativo in un intervallo; segnala tipo e limiti.
    fn int(&mut self, v: &Value, key: &str, path: &str, range: std::ops::RangeInclusive<i64>) -> Option<i64> {
        let x = &v[key];
        if x.is_null() {
            return None;
        }
        match x.as_i64().or_else(|| x.as_f64().filter(|f| f.fract() == 0.0).map(|f| f as i64)) {
            Some(n) if range.contains(&n) => Some(n),
            _ => {
                self.err(&format!("{path}{key}"), format!("Deve essere un numero intero tra {} e {}.", range.start(), range.end()));
                None
            }
        }
    }
}

/// «8» o «8-10».
fn parse_reps(t: &str) -> Option<(i64, i64)> {
    let t = t.trim().replace(['–', '—'], "-");
    let mut it = t.splitn(2, '-');
    let lo: i64 = it.next()?.trim().parse().ok()?;
    let hi: i64 = match it.next() { Some(h) => h.trim().parse().ok()?, None => lo };
    Some((lo, hi))
}

/// Controlla un documento e lo normalizza. `strict` (documenti scritti a mano o da un'IA) rifiuta i campi
/// sconosciuti, i giorni vuoti senza `kind: "rest"` diventano avvisi e le superserie spezzate sono errori;
/// senza `strict` (interfaccia) le superserie rimaste con un solo esercizio si sciolgono.
fn check(conn: &Connection, doc: &Value, strict: bool, create_missing: bool) -> CoreResult<(Value, Check)> {
    let mut c = Check { errors: Vec::new(), warnings: Vec::new() };
    if !doc.is_object() {
        c.err("", "La scheda deve essere un oggetto JSON.");
        return Ok((Value::Null, c));
    }
    if strict {
        c.unknown_keys(doc, PROGRAM_KEYS, "");
        if doc["format"].as_str().is_some_and(|f| f != "wellcraft-program") {
            c.err("format", "Il formato deve essere «wellcraft-program».");
        }
        c.int(doc, "version", "", 1..=2);
    }
    let name = doc["name"].as_str().map(str::trim).unwrap_or("");
    if name.is_empty() || name.chars().count() > 80 {
        c.err("name", "Serve un nome per la scheda, al massimo 80 caratteri.");
    }
    if let Some(id) = opt_i(doc, "id") {
        let exists: bool = conn.query_row("SELECT EXISTS(SELECT 1 FROM programs WHERE id = ?1)", [id], |r| r.get(0))?;
        if !exists {
            c.err("id", format!("Non esiste una scheda con id {id}. Togli «id» per crearne una nuova."));
        }
    }
    let per_week = c.int(doc, "days_per_week", "", 1..=14);
    let minutes = c.int(doc, "minutes", "", 10..=300);
    let catalog = dispatch(conn, "training.exercises.list", &json!({}))?.as_array().cloned().unwrap_or_default();
    if doc.get("rep_scheme").is_some_and(|v| !v.is_null() && !v.as_str().is_some_and(|s| SCHEMES.contains(&s))) {
        c.err("rep_scheme", "Lo schema è «fixed», «linear», «reverse» o «undulating».");
    }
    for (key, allowed) in [("deload_at", &DELOAD_AT[..]), ("rir_weeks", &RIR_WEEKS[..]), ("rir_sets", &RIR_SETS[..]), ("color", &COLORS[..]), ("icon", &ICONS[..])] {
        if !doc[key].is_null() && !doc[key].as_str().is_some_and(|s| allowed.contains(&s)) {
            c.err(key, format!("Valori ammessi: {}.", allowed.join(", ")));
        }
    }
    let cycles = c.int(doc, "cycles", "", 1..=MAX_CYCLES);
    // Settimane ammesse in `weeks`: quelle del documento, o del programma che c'è già. L'interfaccia può accorciare il
    // ciclo: le settimane in più restano scritte e non contano.
    let stored_plan = match opt_i(doc, "id") { Some(id) => plan_of(conn, id).ok(), None => None };
    let max_week = if strict { cycles.or(stored_plan.map(|p| p.cycles)).unwrap_or(WEEKS) } else { MAX_CYCLES };
    let gyms = rows(conn, "SELECT id, name FROM gyms", [])?;

    let empty = Vec::new();
    let days_in = doc["days"].as_array().unwrap_or(&empty);
    if !doc["days"].is_array() || (strict && days_in.is_empty()) || days_in.len() > 21 {
        c.err("days", "«days» deve essere un elenco da 1 a 21 voci.");
    }
    let mut days = Vec::new();
    for (di, d) in days_in.iter().enumerate() {
        let p = format!("days[{di}].");
        if strict {
            c.unknown_keys(d, DAY_KEYS, &p);
        }
        let kind = d["kind"].as_str().unwrap_or("training");
        if kind != "training" && kind != "rest" {
            c.err(&format!("{p}kind"), "«kind» vale «training» o «rest».");
        }
        let mut dname = d["name"].as_str().map(str::trim).unwrap_or("").to_string();
        if dname.is_empty() && kind == "rest" {
            dname = "Riposo".into();
        }
        if dname.is_empty() || dname.chars().count() > 80 {
            c.err(&format!("{p}name"), "Ogni giorno ha un nome, al massimo 80 caratteri.");
        }
        // Palestra del giorno, per nome. Un nome sconosciuto non blocca: il giorno resta senza palestra.
        let gym = d["gym"].as_str().map(str::trim).filter(|g| !g.is_empty())
            .and_then(|g| gyms.iter().find(|x| norm(x["name"].as_str().unwrap_or("")) == norm(g)));
        if gym.is_none() && d["gym"].as_str().is_some_and(|g| !g.trim().is_empty()) {
            c.warnings.push(format!("La palestra «{}» non c'è: il giorno «{dname}» resta senza palestra.", d["gym"].as_str().unwrap_or("")));
        }
        let weekdays = crate::plans::weekdays(&d["weekdays"]).unwrap_or_else(|e| { c.err(&format!("{p}weekdays"), e.message); None });
        let list = d["exercises"].as_array().unwrap_or(&empty);
        if kind == "rest" && !list.is_empty() {
            c.err(&format!("{p}exercises"), "Un giorno di riposo non ha esercizi.");
        }
        if list.len() > 30 {
            c.err(&format!("{p}exercises"), "Al massimo 30 esercizi in un giorno.");
        }
        if strict && kind == "training" && list.is_empty() {
            c.warnings.push(format!("Il giorno «{dname}» non ha esercizi."));
        }
        let mut exercises = Vec::new();
        for (ei, e) in list.iter().enumerate() {
            let p = format!("days[{di}].exercises[{ei}].");
            if strict {
                c.unknown_keys(e, EXERCISE_KEYS, &p);
            }
            // Esercizio: per id oppure per nome esatto (senza distinzione di maiuscole e accenti).
            let ename = e["name"].as_str().map(str::trim).unwrap_or("");
            let by_id = opt_i(e, "exercise_id").and_then(|id| catalog.iter().find(|x| x["id"].as_i64() == Some(id)));
            let found = by_id.or_else(|| {
                let n = norm(ename);
                (!n.is_empty() && e["exercise_id"].is_null()).then(|| catalog.iter().find(|x| norm(x["name"].as_str().unwrap_or("")) == n)).flatten()
            });
            if found.is_none() {
                if let Some(id) = opt_i(e, "exercise_id") {
                    c.err(&format!("{p}exercise_id"), format!("Non esiste un esercizio con id {id}."));
                } else if ename.is_empty() {
                    c.err(&format!("{p}name"), "Indica «name» o «exercise_id».");
                } else if !create_missing {
                    let words: Vec<String> = norm(ename).split(' ').filter(|w| w.len() >= 4).map(String::from).collect();
                    let near: Vec<&str> = catalog.iter().filter_map(|x| x["name"].as_str())
                        .filter(|n| words.iter().any(|w| norm(n).contains(w.as_str()))).take(3).collect();
                    let hint = if near.is_empty() { String::new() } else { format!(" Simili: {}.", near.join(", ")) };
                    c.err(&format!("{p}name"), format!("«{ename}» non è in catalogo.{hint} Usa un nome del catalogo oppure «create_missing»."));
                }
            }
            let set_list = check_set_list(&mut c, &e["set_list"], &p, strict);
            let weeks = check_weeks(&mut c, &e["weeks"], &p, max_week, strict);
            let note = e["note"].as_str().map(str::trim).filter(|t| !t.is_empty());
            if note.is_some_and(|t| t.chars().count() > NOTE_MAX) || !(e["note"].is_null() || e["note"].is_string()) {
                c.err(&format!("{p}note"), format!("La nota è un testo di al massimo {NOTE_MAX} caratteri."));
            }
            let own = set_list.as_array().filter(|v| !v.is_empty());
            // Con le serie una per una il numero di serie è il loro.
            let sets = c.int(e, "sets", &p, 1..=20);
            let sets = own.map(|v| v.len() as i64).or(sets);
            if e["sets"].is_null() && own.is_none() {
                c.err(&format!("{p}sets"), "Manca il numero di serie.");
            }
            let mut lo = c.int(e, "reps_min", &p, 1..=100);
            let mut hi = c.int(e, "reps_max", &p, 1..=100);
            if let Some(t) = e["reps"].as_str() {
                match parse_reps(t) {
                    Some((a, b)) if a >= 1 && b <= 100 => (lo, hi) = (Some(a), Some(b)),
                    _ => c.err(&format!("{p}reps"), "Scrivi «8» oppure «8-10»."),
                }
            } else if !e["reps"].is_null() {
                let r = c.int(e, "reps", &p, 1..=100);
                (lo, hi) = (r, r);
            }
            if let (None, None, Some(f)) = (lo, hi, own.map(|v| &v[0])) {
                (lo, hi) = (f["reps_min"].as_i64(), f["reps_max"].as_i64());
            }
            if lo.is_none() && e["reps_min"].is_null() && e["reps"].is_null() {
                c.err(&format!("{p}reps_min"), "Mancano le ripetizioni («reps_min» o «reps»).");
            }
            let lo = lo.unwrap_or(1);
            let hi = hi.unwrap_or(lo);
            if hi < lo {
                c.err(&format!("{p}reps_max"), "Il massimo delle ripetizioni è minore del minimo.");
            }
            let rir = c.int(e, "rir", &p, 0..=10).or_else(|| own.and_then(|v| v[0]["rir"].as_i64())).unwrap_or(2);
            let rest = c.int(e, "rest_s", &p, 0..=900).unwrap_or(120);
            let load = &e["load_kg"];
            if !load.is_null() && !load.as_f64().is_some_and(|v| (0.0..=1000.0).contains(&v)) {
                c.err(&format!("{p}load_kg"), "Il carico è un numero tra 0 e 1000 kg.");
            }
            let custom = check_custom(&mut c, &custom_of(e), &p);
            let mut out = json!({
                "custom": custom,
                "exercise_id": found.map(|x| x["id"].clone()),
                "name": found.map(|x| x["name"].clone()).unwrap_or_else(|| json!(ename)),
                "muscle": found.map(|x| x["muscle"].clone()).unwrap_or_else(|| e["muscle"].as_str().map(|m| json!(m)).unwrap_or(json!("Altro"))),
                "equipment": found.map(|x| x["equipment"].clone()).unwrap_or_else(|| e["equipment"].as_str().map(|m| json!(m)).unwrap_or(json!("Corpo libero"))),
                "sets": sets.unwrap_or(1), "reps_min": lo, "reps_max": hi, "rir": rir, "load_kg": load, "rest_s": rest,
                "superset": label(e),
                "new": found.is_none(),
            });
            // Ricorda se il carico era assente (da conservare) o scritto come null (da togliere).
            out["load_given"] = json!(e.as_object().is_some_and(|o| o.contains_key("load_kg")));
            for (k, v) in [("weeks", weeks), ("set_list", set_list), ("note", json!(note))] {
                // Scritto come null = da togliere; assente = resta com'era (più sotto).
                if e.as_object().is_some_and(|o| o.contains_key(k)) { out[k] = v; }
            }
            exercises.push(out);
        }
        fix_supersets(&mut c, &mut exercises, strict, di);
        let total: i64 = exercises.iter().map(|e| e["sets"].as_i64().unwrap_or(0)).sum();
        days.push(json!({
            "id": opt_i(d, "id"), "name": dname, "kind": kind, "total_sets": total,
            "gym": gym.map(|g| g["name"].clone()), "gym_id": gym.map(|g| g["id"].clone()), "gym_given": d.get("gym").is_some(),
            "weekdays": weekdays, "weekdays_given": d.get("weekdays").is_some(),
            "estimated_min": estimate_minutes(&exercises), "exercises": exercises,
        }));
    }
    if let Some(id) = opt_i(doc, "id") {
        keep_extras(conn, id, &mut days, &mut c)?;
    }
    let training = days.iter().filter(|d| d["kind"] == "training").count() as i64;
    let program = json!({
        "id": opt_i(doc, "id"), "name": name, "goal": doc["goal"].as_str(),
        "days_per_week": per_week.unwrap_or(training.clamp(1, 14)), "minutes": minutes, "days": days,
        "rep_scheme": doc["rep_scheme"].as_str(), "deload": doc["deload"].as_bool(),
        "cycles": cycles, "deload_at": doc["deload_at"].as_str(), "rir_weeks": doc["rir_weeks"].as_str(), "rir_sets": doc["rir_sets"].as_str(),
        "color": doc["color"].as_str(), "icon": doc["icon"].as_str(),
    });
    Ok((program, c))
}

/// Valori propri che il documento non nomina: restano quelli del programma salvato. Chi manda indietro un programma senza
/// questi campi (un'IA, una schermata che non li mostra) non li cancella; per toglierli si scrivono come null.
fn keep_extras(conn: &Connection, id: i64, days: &mut [Value], c: &mut Check) -> CoreResult<()> {
    let old = rows(conn, "SELECT id, name FROM program_days WHERE program_id = ?1 ORDER BY position, gid", [id])?;
    for (day, d) in match_days(&old, days).into_iter().zip(days.iter_mut()) {
        let (Some(day), Some(list)) = (day, d["exercises"].as_array_mut()) else { continue };
        let mut kept: Vec<Value> = list.iter().map(|e| json!({ "exercise_id": e["exercise_id"] })).collect();
        attach(conn, day, &mut kept)?;
        let stored = rows(conn, "SELECT exercise_id, sets, reps_min, reps_max, rir FROM program_exercises WHERE day_id = ?1 ORDER BY position", [day])?;
        for (e, k) in list.iter_mut().zip(kept) {
            for x in EXTRAS.iter().filter(|x| !k[**x].is_null()) {
                if e.get(x).is_some() { continue; }
                // Serie, ripetizioni o RIR di base sono cambiati: le serie una per una non valgono più, o nasconderebbero la modifica.
                let same = |o: &Value| ["exercise_id", "sets", "reps_min", "reps_max", "rir"].iter().all(|f| o[*f] == e[*f]);
                if *x == "set_list" && !stored.iter().any(same) {
                    c.warnings.push(format!("«{}» ha altre serie, ripetizioni o RIR: le serie scritte una per una si tolgono.", e["name"].as_str().unwrap_or("")));
                    continue;
                }
                e[*x] = k[*x].clone();
            }
        }
    }
    Ok(())
}

/// Serie una per una: `[{reps_min?, reps_max?, rir?}]`. Null = nessuna.
fn check_set_list(c: &mut Check, v: &Value, path: &str, strict: bool) -> Value {
    if v.is_null() {
        return Value::Null;
    }
    let p = format!("{path}set_list");
    let Some(list) = v.as_array().filter(|l| (1..=20).contains(&l.len())) else {
        c.err(&p, "Deve essere un elenco da 1 a 20 serie.");
        return Value::Null;
    };
    json!(list.iter().enumerate().map(|(k, s)| {
        let p = format!("{p}[{k}].");
        if strict { c.unknown_keys(s, SET_KEYS, &p); }
        let mut out = check_reps(c, s, &p);
        if !s.is_object() { c.err(&p, "Ogni serie è un oggetto con «reps_min», «reps_max» e «rir»."); }
        if let Some(r) = c.int(s, "rir", &p, 0..=10) { out["rir"] = json!(r); }
        if !s["set_type"].is_null() {
            match set_type(&s["set_type"]) {
                Some(kind) => out["set_type"] = json!(kind),
                None => c.err(&format!("{p}set_type"), format!("Tipologia non valida. Valori: {}.", SET_TYPES.join(", "))),
            }
        }
        if !s["note"].is_null() {
            match s["note"].as_str().map(str::trim).filter(|x| !x.is_empty() && x.chars().count() <= NOTE_MAX) {
                Some(note) => out["note"] = json!(note),
                None => c.err(&format!("{p}note"), format!("La nota è un testo di al massimo {NOTE_MAX} caratteri.")),
            }
        }
        out
    }).collect::<Vec<_>>())
}

/// `reps_min` e `reps_max` facoltativi. Con il solo minimo, il massimo è lo stesso.
fn check_reps(c: &mut Check, v: &Value, p: &str) -> Value {
    let (lo, hi) = (c.int(v, "reps_min", p, 1..=100), c.int(v, "reps_max", p, 1..=100));
    let mut out = json!({});
    if let (Some(a), Some(b)) = (lo, hi) {
        if b < a { c.err(&format!("{p}reps_max"), "Il massimo delle ripetizioni è minore del minimo."); }
    }
    if let Some(a) = lo { out["reps_min"] = json!(a); }
    if let Some(b) = hi.or(lo) { out["reps_max"] = json!(b); }
    out
}

/// Settimane con valori propri: `[{week, sets?, reps_min?, reps_max?, rir?, set_list?, deload?}]`, ognuna una volta.
fn check_weeks(c: &mut Check, v: &Value, path: &str, cycles: i64, strict: bool) -> Value {
    if v.is_null() {
        return Value::Null;
    }
    let p = format!("{path}weeks");
    let Some(list) = v.as_array() else {
        c.err(&p, "Deve essere un elenco di settimane.");
        return Value::Null;
    };
    let mut seen = HashSet::new();
    let mut out: Vec<(i64, Value)> = Vec::new();
    for (k, w) in list.iter().enumerate() {
        let p = format!("{p}[{k}].");
        if strict { c.unknown_keys(w, WEEK_KEYS, &p); }
        let week = match w["week"].as_i64() {
            Some(n) if (1..=cycles).contains(&n) => n,
            _ => { c.err(&format!("{p}week"), format!("La settimana va da 1 a {cycles} (le settimane del ciclo, «cycles»).")); continue; }
        };
        if !seen.insert(week) {
            c.err(&format!("{p}week"), format!("La settimana {week} compare due volte."));
        }
        let mut o = check_reps(c, w, &p);
        o["week"] = json!(week);
        for (key, range) in [("sets", 1..=20), ("rir", 0..=10)] {
            if let Some(n) = c.int(w, key, &p, range) { o[key] = json!(n); }
        }
        let list = check_set_list(c, &w["set_list"], &p, strict);
        if let Some(l) = list.as_array() { o["sets"] = json!(l.len()); o["set_list"] = list; }
        match &w["deload"] {
            Value::Null => {}
            d if d == "auto" || d == "override" => o["deload"] = d.clone(),
            _ => c.err(&format!("{p}deload"), "«deload» vale «auto» o «override»."),
        }
        out.push((week, o));
    }
    out.sort_by_key(|x| x.0);
    if out.is_empty() { Value::Null } else { json!(out.into_iter().map(|x| x.1).collect::<Vec<_>>()) }
}

/// Serie scritte a mano: `[{week, sets: [{reps_min, reps_max, rir}]}]`, una voce per settimana. Vuoto = nessuna.
fn check_custom(c: &mut Check, v: &Value, path: &str) -> Value {
    if v.is_null() {
        return Value::Null;
    }
    let p = format!("{path}custom");
    let Some(list) = v.as_array() else {
        c.err(&p, "Deve essere un elenco di settimane.");
        return Value::Null;
    };
    let mut seen = HashSet::new();
    let mut out = Vec::new();
    for (k, w) in list.iter().enumerate() {
        let p = format!("{p}[{k}].");
        let week = c.int(w, "week", &p, 1..=MAX_CYCLES);
        let sets = w["sets"].as_array().cloned().unwrap_or_default();
        if week.is_none_or(|x| !seen.insert(x)) || sets.is_empty() || sets.len() > 20 {
            c.err(&p, "Ogni settimana compare una volta, con 1–20 serie.");
            continue;
        }
        let sets: Vec<Value> = sets.iter().enumerate().map(|(j, s)| {
            let p = format!("{p}sets[{j}].");
            let lo = c.int(s, "reps_min", &p, 1..=100).unwrap_or(8);
            let hi = c.int(s, "reps_max", &p, 1..=100).unwrap_or(lo).max(lo);
            let mut out = json!({ "reps_min": lo, "reps_max": hi, "rir": c.int(s, "rir", &p, 0..=10).unwrap_or(2) });
            if !s["set_type"].is_null() {
                match set_type(&s["set_type"]) {
                    Some(kind) => out["set_type"] = json!(kind),
                    None => c.err(&format!("{p}set_type"), format!("Tipologia non valida. Valori: {}.", SET_TYPES.join(", "))),
                }
            }
            if let Some(note) = s["note"].as_str().map(str::trim).filter(|x| !x.is_empty() && x.chars().count() <= NOTE_MAX) {
                out["note"] = json!(note);
            } else if !s["note"].is_null() {
                c.err(&format!("{p}note"), format!("La nota è un testo di al massimo {NOTE_MAX} caratteri."));
            }
            out
        }).collect();
        out.push(json!({ "week": week, "sets": sets }));
    }
    if out.is_empty() { Value::Null } else { json!(out) }
}

fn fix_supersets(c: &mut Check, exercises: &mut [Value], strict: bool, day: usize) {
    let spans: Vec<(usize, usize)> = {
        let mut start = 0;
        groups(exercises).iter().map(|g| { let s = (start, g.len()); start += g.len(); s }).collect()
    };
    let mut seen = HashSet::new();
    let mut next = b'A';
    for (start, len) in spans {
        let Some(l) = label(&exercises[start]).map(String::from) else { continue };
        let path = format!("days[{day}].exercises[{start}].superset");
        if strict {
            if len < 2 {
                c.err(&path, format!("La superserie «{l}» ha un solo esercizio: servono almeno due esercizi consecutivi con la stessa etichetta."));
            } else if !seen.insert(l.clone()) {
                c.err(&path, format!("La superserie «{l}» compare in due punti: gli esercizi di una superserie devono essere consecutivi."));
            }
        }
        // Etichette sempre A, B, C… nell'ordine del giorno; i gruppi di uno si sciolgono.
        let value = if len < 2 { Value::Null } else { let v = json!((next as char).to_string()); next += 1; v };
        for e in &mut exercises[start..start + len] {
            e["superset"] = value.clone();
        }
    }
}

/// Il giorno salvato di ogni giorno del documento: per id, poi per nome.
fn match_days(old: &[Value], days: &[Value]) -> Vec<Option<i64>> {
    let mut taken = HashSet::new();
    let mut ids: Vec<Option<i64>> = days.iter().map(|d| {
        d["id"].as_i64().filter(|x| old.iter().any(|o| o["id"].as_i64() == Some(*x)) && taken.insert(*x))
    }).collect();
    for (i, d) in days.iter().enumerate() {
        if ids[i].is_none() {
            ids[i] = old.iter().filter(|o| o["name"] == d["name"]).filter_map(|o| o["id"].as_i64()).find(|x| taken.insert(*x));
        }
    }
    ids
}

fn message(errors: &[Value]) -> String {
    let shown: Vec<String> = errors.iter().take(5).map(|e| {
        let p = e["path"].as_str().unwrap_or("");
        let m = e["message"].as_str().unwrap_or("");
        if p.is_empty() { m.to_string() } else { format!("{p}: {m}") }
    }).collect();
    let more = if errors.len() > 5 { format!(" (e altri {})", errors.len() - 5) } else { String::new() };
    format!("{}{more}", shown.join(" "))
}

/// Scrive un programma già controllato. I giorni esistenti si aggiornano sul posto (per id, poi per nome),
/// così sedute fatte, seduta aperta e «prossima seduta» restano collegate. Anche gli esercizi: si abbinano per
/// esercizio (il primo col primo, se compare più volte nel giorno), si riscrivono solo se cambiano e si cancella solo
/// ciò che non c'è più. Cancellarli e ricrearli li raddoppiava se intanto un altro dispositivo aggiornava i vecchi.
///
/// `written_by` è il client MCP che ha scritto il programma (None = la persona, dall'app). Ogni scrittura intera
/// lo rimette e riporta lo stato a «non visto da un professionista».
fn write(conn: &Connection, program: &Value, activate: bool, keep_loads: bool, written_by: Option<&str>) -> CoreResult<(i64, i64)> {
    let tx = crate::store::begin(conn)?;
    let now = chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string();
    let vals = (program["name"].as_str(), program["goal"].as_str(), program["days_per_week"].as_i64(), program["minutes"].as_i64());
    let id = match program["id"].as_i64() {
        Some(id) => {
            tx.execute("UPDATE programs SET name=?1, goal=?2, days_per_week=?3, minutes=?4 WHERE id=?5 AND (name, goal, days_per_week, minutes) IS NOT (?1, ?2, ?3, ?4)", (vals.0, vals.1, vals.2, vals.3, id))?;
            id
        }
        None => {
            tx.execute("INSERT INTO programs (name, goal, days_per_week, minutes, active, in_library, created_at) VALUES (?1,?2,?3,?4,0,1,?5)",
                (vals.0, vals.1, vals.2, vals.3, now))?;
            tx.last_insert_rowid()
        }
    };
    tx.execute("UPDATE programs SET rep_scheme = COALESCE(?1, rep_scheme), deload = COALESCE(?2, deload) WHERE id = ?3
        AND (rep_scheme, deload) IS NOT (COALESCE(?1, rep_scheme), COALESCE(?2, deload))",
        (program["rep_scheme"].as_str(), program["deload"].as_bool(), id))?;
    tx.execute("UPDATE programs SET cycles = COALESCE(?1, cycles), deload_at = COALESCE(?2, deload_at), rir_weeks = COALESCE(?3, rir_weeks),
        rir_sets = COALESCE(?4, rir_sets), color = COALESCE(?5, color), icon = COALESCE(?6, icon) WHERE id = ?7
        AND (cycles, deload_at, rir_weeks, rir_sets, color, icon) IS NOT (COALESCE(?1, cycles), COALESCE(?2, deload_at), COALESCE(?3, rir_weeks),
            COALESCE(?4, rir_sets), COALESCE(?5, color), COALESCE(?6, icon))",
        (program["cycles"].as_i64(), program["deload_at"].as_str(), program["rir_weeks"].as_str(), program["rir_sets"].as_str(),
         program["color"].as_str(), program["icon"].as_str(), id))?;
    tx.execute("UPDATE programs SET written_by = ?1, review = 'unreviewed' WHERE id = ?2 AND (written_by, review) IS NOT (?1, 'unreviewed')", (written_by, id))?;
    let old = rows(&tx, "SELECT id, name FROM program_days WHERE program_id = ?1 ORDER BY position, gid", [id])?;
    let days = program["days"].as_array().cloned().unwrap_or_default();
    let ids = match_days(&old, &days);
    for o in &old {
        let x = o["id"].as_i64().unwrap_or(0);
        if !ids.contains(&Some(x)) {
            tx.execute("DELETE FROM program_days WHERE id = ?1", [x])?;
        }
    }
    let mut created = 0;
    for (di, d) in days.iter().enumerate() {
        let (name, kind, pos) = (d["name"].as_str(), d["kind"].as_str(), di as i64 + 1);
        let (day, mut stored) = match ids[di] {
            Some(day) => {
                let stored = rows(&tx, "SELECT id, exercise_id, load_kg FROM program_exercises WHERE day_id = ?1 ORDER BY position, gid", [day])?;
                tx.execute("UPDATE program_days SET position=?1, name=?2, kind=?3 WHERE id=?4 AND (position, name, kind) IS NOT (?1, ?2, ?3)", (pos, name, kind, day))?;
                (day, stored)
            }
            None => {
                tx.execute("INSERT INTO program_days (program_id, position, name, kind) VALUES (?1,?2,?3,?4)", (id, pos, name, kind))?;
                (tx.last_insert_rowid(), Vec::new())
            }
        };
        if d["gym_given"] == true {
            tx.execute("UPDATE program_days SET gym_id = ?1 WHERE id = ?2 AND gym_id IS NOT ?1", (d["gym_id"].as_i64(), day))?;
        }
        // Non detto = resta com'è; vuoto = senza giorni fissi.
        if d["weekdays_given"] == true {
            tx.execute("UPDATE program_days SET weekdays = ?1 WHERE id = ?2 AND weekdays IS NOT ?1", (d["weekdays"].as_str(), day))?;
        }
        let mut list = d["exercises"].as_array().cloned().unwrap_or_default();
        let loads = stored.clone();
        for (ei, e) in list.iter_mut().enumerate() {
            let exercise = match e["exercise_id"].as_i64() {
                Some(x) => x,
                None => {
                    let n = norm(e["name"].as_str().unwrap_or(""));
                    let existing = rows(&tx, "SELECT id, name FROM exercises", [])?.into_iter()
                        .find(|x| norm(x["name"].as_str().unwrap_or("")) == n).and_then(|x| x["id"].as_i64());
                    match existing {
                        Some(x) => x,
                        None => {
                            created += 1;
                            dispatch(&tx, "training.exercises.save", &json!({ "name": e["name"], "muscle": e["muscle"], "equipment": e["equipment"] }))?["id"]
                                .as_i64().unwrap_or(0)
                        }
                    }
                }
            };
            let mut load = e["load_kg"].as_f64();
            if keep_loads && e["load_given"] == false {
                load = loads.iter().find(|l| l["exercise_id"].as_i64() == Some(exercise)).and_then(|l| l["load_kg"].as_f64());
            }
            let same = stored.iter().position(|l| l["exercise_id"].as_i64() == Some(exercise)).map(|k| stored.remove(k));
            if keep_loads && e["load_given"] == false {
                if let Some(s) = &same { load = s["load_kg"].as_f64(); }
            }
            let custom = e["custom"].as_array().map(|_| e["custom"].to_string());
            if let Some(s) = same {
                tx.execute("UPDATE program_exercises SET position = ?2, sets = ?3, reps_min = ?4, reps_max = ?5, rir = ?6, load_kg = ?7, rest_s = ?8, superset = ?9, custom = ?10
                    WHERE id = ?1 AND (position, sets, reps_min, reps_max, rir, load_kg, rest_s, superset, custom) IS NOT (?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)",
                    (s["id"].as_i64(), ei as i64 + 1, e["sets"].as_i64(), e["reps_min"].as_i64(), e["reps_max"].as_i64(), e["rir"].as_i64(), load, e["rest_s"].as_i64(), e["superset"].as_str(), custom))?;
                e["exercise_id"] = json!(exercise);
                continue;
            }
            tx.execute("INSERT INTO program_exercises (day_id, position, exercise_id, sets, reps_min, reps_max, rir, load_kg, rest_s, superset, custom) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11)",
                (day, ei as i64 + 1, exercise, e["sets"].as_i64(), e["reps_min"].as_i64(), e["reps_max"].as_i64(), e["rir"].as_i64(), load, e["rest_s"].as_i64(), e["superset"].as_str(), custom))?;
            e["exercise_id"] = json!(exercise);
        }
        for s in &stored {
            tx.execute("DELETE FROM program_exercises WHERE id = ?1", [s["id"].as_i64()])?;
        }
        write_extras(&tx, day, &list)?;
    }
    if activate {
        self::activate(&tx, id)?;
    }
    tx.commit()?;
    Ok((id, created))
}

/// Rende attivo un programma, se non lo è già. Cambiando si riscrivono tutti, anche i già spenti: se due dispositivi ne
/// attivano due diversi vince la scelta più recente su ogni riga, e di attivo ne resta uno.
pub fn activate(conn: &Connection, id: i64) -> CoreResult<()> {
    conn.execute("UPDATE programs SET active = (id = ?1) WHERE EXISTS (SELECT 1 FROM programs WHERE active IS NOT (id = ?1))", [id])?;
    Ok(())
}

fn has_exercises(program: &Value) -> bool {
    program["days"].as_array().is_some_and(|d| d.iter().any(|d| d["exercises"].as_array().is_some_and(|e| !e.is_empty())))
}

/// `training.programs.get`: la scheda con la sua `revision`, l'impronta di ciò che un salvataggio riscrive.
/// I giorni della settimana non contano: si cambiano dalla settimana, e chi salva li manda solo se li ha toccati.
pub(crate) fn revised(mut p: Value) -> Value {
    let pick = |v: &Value, keys: &[&str]| -> Vec<Value> { keys.iter().map(|k| v[*k].clone()).collect() };
    let days: Vec<Value> = p["days"].as_array().into_iter().flatten().map(|d| {
        let ex: Vec<Vec<Value>> = d["exercises"].as_array().into_iter().flatten().map(|e| pick(e, &["exercise_id", "sets", "reps_min", "reps_max", "rir",
            "load_kg", "rest_s", "superset", "custom", "weeks", "set_list", "note"])).collect();
        json!([pick(d, &["id", "name", "kind", "gym"]), ex])
    }).collect();
    let head = pick(&p, &["name", "goal", "days_per_week", "minutes", "rep_scheme", "deload", "cycles", "deload_at", "rir_weeks", "rir_sets", "color", "icon"]);
    let mark: String = Sha256::digest(json!([head, days]).to_string().as_bytes())[..8].iter().map(|b| format!("{b:02x}")).collect();
    p["revision"] = json!(mark);
    p
}

/// `training.programs.save`: salvataggio dall'interfaccia (programma completo, anche bozza).
/// `expected` (facoltativo) è la `revision` letta con `get`: se intanto la scheda è cambiata risponde `changed` e non scrive.
pub fn save(conn: &Connection, a: &Value) -> CoreResult<Value> {
    save_as(conn, a, None)
}

/// Come `save`, con chi scrive. `programs.save` è il salvataggio della persona: un `written_by` letto dal
/// programma stesso (per esempio quello di `programs.get`) non conta.
pub fn save_as(conn: &Connection, a: &Value, written_by: Option<&str>) -> CoreResult<Value> {
    let activate = a["activate"].as_bool().unwrap_or(false);
    // Il confronto e la scrittura stanno nella stessa transazione.
    let tx = crate::store::begin(conn)?;
    if let (Some(id), false) = (opt_i(a, "id"), a["expected"].is_null()) {
        let expected = a["expected"].as_str().ok_or_else(|| CoreError::arg("expected"))?;
        if revised(crate::training::program(&tx, id)?)["revision"] != expected {
            return Err(CoreError::new("changed", "Questa scheda è cambiata altrove dopo che l’hai aperta: non è stato salvato nulla. Chiudi e riaprila per vedere com’è ora."));
        }
    }
    let (program, mut c) = check(&tx, a, false, false)?;
    if activate && !has_exercises(&program) {
        c.err("days", "Per attivare la scheda serve almeno un giorno con esercizi.");
    }
    if !c.errors.is_empty() {
        return Err(CoreError::new("invalid_program", message(&c.errors)));
    }
    let (id, _) = write(&tx, &program, activate, false, written_by)?;
    let revision = revised(crate::training::program(&tx, id)?)["revision"].clone();
    tx.commit()?;
    Ok(json!({ "id": id, "revision": revision }))
}

/// `training.programs.apply {program, dry_run?, activate?, create_missing?, strict?}`.
/// Senza `dry_run: false` non scrive nulla: restituisce errori, avvisi e anteprima.
pub fn apply(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let dry = a["dry_run"].as_bool().unwrap_or(true);
    let activate = a["activate"].as_bool().unwrap_or(false);
    let create_missing = a["create_missing"].as_bool().unwrap_or(false);
    let strict = a["strict"].as_bool().unwrap_or(true);
    let parsed;
    // Il programma si può passare come oggetto o come testo JSON.
    let doc = match a["program"].as_str() {
        Some(t) => match serde_json::from_str::<Value>(t) {
            Ok(v) => { parsed = v; &parsed }
            Err(e) => return Ok(json!({ "ok": false, "applied": false, "errors": [{ "path": "", "message": format!("Il testo non è JSON valido: {e}") }], "warnings": [], "changes": [] })),
        },
        None => &a["program"],
    };
    let (program, mut c) = check(conn, doc, strict, create_missing)?;
    if activate && !has_exercises(&program) {
        c.err("days", "Per attivare la scheda serve almeno un giorno con esercizi.");
    }
    let changes = if c.errors.is_empty() { describe(conn, &program, activate)? } else { Vec::new() };
    let mut out = json!({
        "ok": c.errors.is_empty(), "applied": false, "errors": c.errors, "warnings": c.warnings,
        "changes": changes, "preview": program,
    });
    // Prima di confermare si vede ogni settimana di ogni esercizio, come risulta.
    if dry && out["ok"] == true {
        let stored = match program["id"].as_i64() { Some(id) => row(conn, "SELECT rep_scheme, deload, deload_at, cycles, rir_weeks, rir_sets FROM programs WHERE id = ?1", [id], "scheda")?, None => json!({}) };
        let mut p = json!({});
        for k in ["rep_scheme", "deload", "deload_at", "cycles", "rir_weeks", "rir_sets"] {
            p[k] = if program[k].is_null() { stored[k].clone() } else { program[k].clone() };
        }
        let plan = Plan::from(&p);
        for e in out["preview"]["days"].as_array_mut().into_iter().flatten().flat_map(|d| d["exercises"].as_array_mut().into_iter().flatten()) {
            e["by_week"] = week_table(&plan, e);
        }
    }
    if !dry && out["ok"] == true {
        // Solo dal livello più alto degli argomenti: dentro `program` non vale.
        let (id, created) = write(conn, &program, activate, true, a["written_by"].as_str())?;
        out["applied"] = json!(true);
        out["id"] = json!(id);
        out["created_exercises"] = json!(created);
        out["activated"] = json!(activate);
    }
    Ok(out)
}

/// Frasi che dicono cosa cambierebbe, da mostrare prima di confermare.
fn describe(conn: &Connection, program: &Value, activate: bool) -> CoreResult<Vec<String>> {
    let days = program["days"].as_array().cloned().unwrap_or_default();
    let mut out = Vec::new();
    let new: Vec<&str> = days.iter().flat_map(|d| d["exercises"].as_array().into_iter().flatten())
        .filter(|e| e["new"] == true).filter_map(|e| e["name"].as_str()).collect();
    match program["id"].as_i64() {
        None => out.push(format!("Crea la scheda «{}» con {} giorni.", program["name"].as_str().unwrap_or(""), days.len())),
        Some(id) => {
            let old = dispatch(conn, "training.programs.get", &json!({ "id": id }))?;
            if old["name"] != program["name"] {
                out.push(format!("Rinomina «{}» in «{}».", old["name"].as_str().unwrap_or(""), program["name"].as_str().unwrap_or("")));
            }
            let names = |v: &[Value]| v.iter().filter_map(|d| d["name"].as_str().map(String::from)).collect::<Vec<_>>();
            let before = names(old["days"].as_array().map(Vec::as_slice).unwrap_or(&[]));
            let after = names(&days);
            for n in after.iter().filter(|n| !before.contains(n)) { out.push(format!("Aggiunge il giorno «{n}».")); }
            for n in before.iter().filter(|n| !after.contains(n)) { out.push(format!("Toglie il giorno «{n}».")); }
            let kept = |v: &[String], w: &[String]| v.iter().filter(|n| w.contains(n)).cloned().collect::<Vec<_>>();
            if kept(&before, &after) != kept(&after, &before) {
                out.push(format!("Cambia l’ordine: {}.", after.join(", ")));
            }
            for d in &days {
                if let Some(o) = old["days"].as_array().and_then(|v| v.iter().find(|o| o["name"] == d["name"])) {
                    let sig = |v: &Value| v["exercises"].as_array().into_iter().flatten().map(|e| format!(
                        "{}|{}|{}|{}|{}|{}|{}|{}|{}|{}|{}", norm(e["name"].as_str().unwrap_or("")), e["sets"], e["reps_min"], e["reps_max"], e["rir"], e["rest_s"], e["superset"], custom_of(e), e["weeks"], e["set_list"], e["note"]
                    )).collect::<Vec<_>>();
                    if sig(o) != sig(d) { out.push(format!("Modifica il giorno «{}».", d["name"].as_str().unwrap_or(""))); }
                    if d["weekdays_given"] == true && o["weekdays"] != d["weekdays"] { out.push(format!("Cambia i giorni della settimana di «{}».", d["name"].as_str().unwrap_or(""))); }
                    // Per nome: chi conferma deve vedere quale esercizio esce e quale entra.
                    let list = |v: &Value| v["exercises"].as_array().into_iter().flatten().filter_map(|e| e["name"].as_str().map(String::from)).collect::<Vec<_>>();
                    let (had, has) = (list(o), list(d));
                    let only = |v: &[String], w: &[String]| v.iter().filter(|n| !w.iter().any(|x| norm(x) == norm(n))).cloned().collect::<Vec<_>>();
                    for (verb, names) in [("esce", only(&had, &has)), ("entra", only(&has, &had))] {
                        if !names.is_empty() { out.push(format!("Nel giorno «{}» {verb}: {}.", d["name"].as_str().unwrap_or(""), names.join(", "))); }
                    }
                }
            }
        }
    }
    if !new.is_empty() {
        out.push(format!("Crea gli esercizi: {}.", new.join(", ")));
    }
    if activate {
        out.push("La rende la scheda attiva.".into());
    }
    Ok(out)
}

#[cfg(test)]
mod tests;
