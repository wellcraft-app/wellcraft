//! La settimana unica di pesistica, cardio e mobilità: che cosa cade in ogni giorno, i conflitti e le proposte.
//!
//! Regole fisse, senza IA. Leggere e controllare non scrive mai: un programma attivo cambia solo se la persona sceglie. Un'area spenta
//! o senza programma non conta. Senza giorni fissi non ci sono conflitti, solo un ordine consigliato.
//!
//! Fonti delle regole (le altre sono scelte di prodotto):
//! - R2, prima la forza nello stesso giorno: Eddens 2018, doi 10.1007/s40279-017-0784-1; Feng 2025, doi 10.3389/fspor.2025.1692399 (almeno 3 ore).
//! - R3, corsa intensa o lunga non dopo le gambe pesanti: Doma 2015, doi 10.1007/s00421-015-3159-z; Marcello 2017, doi 10.1519/jsc.0000000000001705.
//! - R4, il lungo entro il 10% in più della corsa più lunga di 30 giorni: Schuster Brandt Frandsen 2025, doi 10.1136/bjsports-2024-109380.
//! - R6, cardio intenso o lungo non subito prima delle gambe pesanti: Markov 2022, doi 10.1007/s40279-021-01615-6.
//! - R7, tenute oltre 60 secondi non subito prima della forza: Chaabene 2019, doi 10.3389/fphys.2019.01468.

use crate::store::{begin, i, opt_i, opt_s, rows, s};
use crate::{plans, Area, CoreError, CoreResult};
use chrono::{Datelike, Duration, NaiveDate};
use rusqlite::{Connection, OptionalExtension};
use serde_json::{json, Value};

pub const AREA: Area = Area {
    name: "week",
    migrations: &[],
    tables: &[],
    handle,
    summary: |_, _| Ok(Value::Null),
    seed_demo: |_| Ok(()),
};

/// Da quante serie di lavoro in tutto su quadricipiti, femorali e glutei un giorno conta come «gambe». Scelta di prodotto, senza fonte:
/// la prova `heavy_threshold_on_every_generated_program` stampa che cosa cambia con altre soglie.
pub(crate) const HEAVY_SETS: i64 = 6;
const LEGS: [&str; 3] = ["Quadricipiti", "Femorali", "Glutei"];
const DAYS: [&str; 7] = ["lunedì", "martedì", "mercoledì", "giovedì", "venerdì", "sabato", "domenica"];
/// Dove si ricorda «Lascia così»: con questo prefisso vale l'ultima scelta, senza versioni diverse da rivedere.
const KEPT: &str = "layout.week.kept";

pub(crate) fn weekday(d: NaiveDate) -> i64 {
    d.weekday().number_from_monday() as i64
}

fn day_name(d: i64) -> &'static str {
    DAYS[(d - 1).rem_euclid(7) as usize]
}

/// Il giorno prima: prima del lunedì c'è la domenica, perché la settimana si ripete.
fn before(d: i64) -> i64 {
    if d == 1 { 7 } else { d - 1 }
}

#[derive(Clone, Debug)]
pub(crate) struct Item {
    pub area: &'static str,
    pub id: Option<i64>,
    /// L'identificativo uguale su ogni dispositivo: «Lascia così» viaggia, e gli `id` sono diversi da uno all'altro.
    pub gid: Option<String>,
    /// Il posto nell'elenco del suo programma: una bozza non ha ancora un id.
    pub index: usize,
    pub name: String,
    pub sport: Option<String>,
    pub intent: Option<String>,
    pub target_m: Option<f64>,
    pub target_s: Option<i64>,
    pub days: Vec<i64>,
    /// Gambe pesanti.
    pub heavy: bool,
    /// Una tenuta di oltre 60 secondi.
    pub long_hold: bool,
}

impl Item {
    /// Cardio intenso o lungo. La camminata no; per bici e nuoto è prudenza, le fonti parlano di corsa.
    fn quality(&self) -> bool {
        self.area == "cardio" && self.sport.as_deref() != Some("walk") && matches!(self.intent.as_deref(), Some("long" | "hard"))
    }
    fn is(&self, intent: &str) -> bool {
        self.quality() && self.intent.as_deref() == Some(intent)
    }
    fn json(&self) -> Value {
        json!({ "area": self.area, "id": self.id, "index": self.index, "name": self.name, "sport": self.sport, "intent": self.intent, "target_m": self.target_m, "target_s": self.target_s,
            "weekdays": self.days, "heavy": self.heavy })
    }
    fn key(&self) -> String {
        format!("{}#{}", self.area, self.gid.clone().unwrap_or_else(|| self.index.to_string()))
    }
}

#[derive(Clone, Debug)]
pub(crate) struct Week {
    pub items: Vec<Item>,
    /// Ha cominciato da poco con i pesi: due giorni dopo le gambe, non uno.
    pub fresh: bool,
    /// Chi viene prima: `strength`, `cardio` o `even`.
    pub priority: String,
    /// I giorni che la persona ha per il cardio; vuoto = tutti.
    pub allowed: Vec<i64>,
    /// La mobilità si fa dopo l'allenamento, come risposto nella guida: nello stesso giorno dei pesi va già bene.
    pub after: bool,
}

/// Che cosa mettere al posto di ciò che è attivo, per provare una bozza o un cambio.
#[derive(Default)]
pub(crate) struct Over {
    pub plan: Option<Value>,
    pub program: Option<i64>,
    pub strength: Option<Vec<Item>>,
    pub off: Option<&'static str>,
}

// ---------- Comporre ----------

fn on(conn: &Connection, key: &str) -> CoreResult<bool> {
    let v: Option<String> = conn.query_row("SELECT value FROM settings WHERE key = ?1", [key], |r| r.get(0)).optional()?;
    Ok(v.as_deref() != Some("false"))
}

/// Serie di lavoro sulle gambe: il riscaldamento scritto serie per serie non conta.
pub(crate) fn leg_sets(exercises: &[Value]) -> i64 {
    exercises.iter().filter(|e| LEGS.iter().any(|m| e["muscle"] == *m)).map(|e| match e["set_list"].as_array().filter(|l| !l.is_empty()) {
        Some(l) => l.iter().filter(|x| x["set_type"] != "warmup").count() as i64,
        None => e["sets"].as_i64().unwrap_or(0),
    }).sum()
}

/// I giorni di allenamento di una scheda. In una scheda che ruota più giorni condividono gli stessi giorni della settimana: ognuno
/// li porta tutti, quindi se uno solo è di gambe contano tutti come tali.
pub(crate) fn strength_items(conn: &Connection, program: i64) -> CoreResult<Vec<Item>> {
    let mut out = Vec::new();
    for d in rows(conn, "SELECT id, gid, name, weekdays FROM program_days WHERE program_id = ?1 AND kind != 'rest' ORDER BY position, gid", [program])? {
        let id = d["id"].as_i64().unwrap_or(0);
        let ex = crate::program::day_exercises(conn, id)?;
        out.push(Item { area: "strength", id: Some(id), gid: opt_s(&d, "gid"), index: out.len(), name: opt_s(&d, "name").unwrap_or_default(), sport: None, intent: None, target_m: None, target_s: None,
            days: plans::days_of(&d["weekdays"]), heavy: leg_sets(&ex) >= HEAVY_SETS, long_hold: false });
    }
    Ok(out)
}

pub(crate) fn plan_items(plan: &Value) -> Vec<Item> {
    let area = if plan["area"] == "mobility" { "mobility" } else { "cardio" };
    plan["sessions"].as_array().into_iter().flatten().enumerate().map(|(k, x)| Item {
        area, id: x["id"].as_i64(), gid: None, index: k, name: opt_s(x, "name").unwrap_or_default(), sport: opt_s(x, "sport"), intent: opt_s(x, "intent"), target_m: x["target_m"].as_f64(), target_s: x["target_s"].as_i64(),
        days: plans::days_of(&x["weekdays"]), heavy: false,
        long_hold: x["items"].as_array().into_iter().flatten().any(|e| e["seconds"].as_i64().unwrap_or(0) > 60),
    }).collect()
}

/// Chi ha fatto la prima seduta di pesi da meno di quattro settimane. Senza sedute non si sa, e vale la regola di tutti.
fn fresh(conn: &Connection, date: NaiveDate) -> CoreResult<bool> {
    let first: Option<String> = conn.query_row("SELECT MIN(substr(started_at, 1, 10)) FROM workouts WHERE kind = 'strength' AND status = 'done'", [], |r| r.get(0))?;
    Ok(first.is_some_and(|f| f > (date - Duration::days(28)).to_string()))
}

pub(crate) fn build(conn: &Connection, date: NaiveDate, over: &Over) -> CoreResult<Week> {
    let mut w = Week { items: Vec::new(), fresh: fresh(conn, date)?, priority: "even".into(), allowed: Vec::new(), after: false };
    if on(conn, "training.area.strength")? {
        w.items = match &over.strength {
            Some(list) => list.clone(),
            None => {
                let id: Option<i64> = match over.program {
                    Some(id) => Some(id),
                    None => conn.query_row("SELECT id FROM programs WHERE active = 1 ORDER BY id LIMIT 1", [], |r| r.get(0)).optional()?,
                };
                id.map(|id| strength_items(conn, id)).transpose()?.unwrap_or_default()
            }
        };
    }
    for area in ["cardio", "mobility"] {
        if !on(conn, &format!("training.area.{area}"))? || over.off == Some(area) {
            continue;
        }
        let plan = match &over.plan {
            Some(p) if p["area"] == area => p.clone(),
            _ => match plans::active(conn, area)? {
                Some(id) => plans::plan(conn, id)?,
                // Il piano di corsa è un elenco in ordine, non una settimana.
                None => continue,
            },
        };
        for mut x in plan_items(&plan) {
            if let Some(id) = x.id {
                x.gid = conn.query_row("SELECT gid FROM activity_plan_sessions WHERE id = ?1", [id], |r| r.get::<_, Option<String>>(0)).optional()?.flatten();
            }
            let key = match x.sport.as_deref() {
                Some("other") => "training.area.sports".to_string(),
                Some(sport) => format!("training.sport.{sport}"),
                None => String::new(),
            };
            if key.is_empty() || on(conn, &key)? {
                w.items.push(x);
            }
        }
        if area == "mobility" {
            w.after = plan["answers"]["when"] == "after";
        } else {
            w.priority = opt_s(&plan["answers"], "priority").unwrap_or_else(|| "even".into());
            w.allowed = plans::days_of(&plan["answers"]["weekdays"]);
        }
    }
    Ok(w)
}

// ---------- Le regole ----------

impl Week {
    fn heavy(&self, d: i64) -> bool {
        self.items.iter().any(|x| x.heavy && x.days.contains(&d))
    }
    fn strength(&self, d: i64) -> bool {
        self.items.iter().any(|x| x.area == "strength" && x.days.contains(&d))
    }
    /// Quante sedute ha un giorno. Una scheda che ruota ne fa una sola; la mobilità non toglie il giorno libero.
    fn load(&self, d: i64) -> usize {
        self.strength(d) as usize + self.items.iter().filter(|x| x.area == "cardio" && x.days.contains(&d)).count()
    }
    /// R3: il giorno di gambe che precede `d`, se è troppo vicino.
    fn legs_before(&self, d: i64) -> Option<i64> {
        let one = before(d);
        if self.heavy(one) {
            return Some(one);
        }
        Some(before(one)).filter(|two| self.fresh && self.heavy(*two))
    }
    /// Quanto una settimana si allontana dalle regole; conta il primo numero diverso: giorno libero, R3, R11, R6, giorni doppi, vicinanza al lunedì.
    fn cost(&self) -> [i64; 6] {
        let mut c = [0i64; 6];
        c[0] = (1..=7).all(|d| self.load(d) > 0) as i64;
        for x in self.items.iter().filter(|x| x.quality()) {
            for d in &x.days {
                c[1] += self.legs_before(*d).is_some() as i64;
                c[3] += if self.heavy(*d) { 2 } else { self.heavy(*d % 7 + 1) as i64 };
            }
        }
        c[2] = self.close_pairs().len() as i64;
        c[4] = (1..=7).map(|d| self.load(d).saturating_sub(1) as i64).sum();
        c[5] = self.items.iter().filter(|x| x.area == "cardio").flat_map(|x| x.days.iter()).sum();
        c
    }
    /// R11: intensa e lunga nello stesso giorno o in giorni attaccati: (intensa, giorno, lunga, giorno).
    fn close_pairs(&self) -> Vec<(usize, i64, usize, i64)> {
        let mut out = Vec::new();
        for (a, x) in self.items.iter().enumerate().filter(|x| x.1.is("hard")) {
            for (b, y) in self.items.iter().enumerate().filter(|y| y.1.is("long")) {
                for d in &x.days {
                    for e in y.days.iter().filter(|e| **e == *d || before(**e) == *d || before(*d) == **e) {
                        out.push((a, *d, b, *e));
                    }
                }
            }
        }
        out
    }
}

/// Un giorno già occupato si riempie solo se quello libero è l'ultimo; poi il giorno con meno sedute, il più vicino al lunedì.
fn lightest(w: &Week, allowed: &[i64]) -> i64 {
    let empty = (1..=7).filter(|d| w.load(*d) == 0).count();
    let own = |d: i64| w.items.iter().filter(|x| x.area == "cardio" && x.days.contains(&d)).count();
    allowed.iter().copied().min_by_key(|d| (w.load(*d) == 0 && empty == 1, w.load(*d), own(*d), *d)).unwrap_or(1)
}

/// Dispone le sedute `which` nei giorni `allowed`, senza spostare le altre. Prova ogni posto per le intense e le lunghe; le facili
/// vanno nei giorni più scarichi. Stesso ingresso, stesso risultato.
pub(crate) fn place(w: &mut Week, which: &[usize], allowed: &[i64]) {
    let all: Vec<i64> = if allowed.is_empty() { (1..=7).collect() } else { allowed.to_vec() };
    // Più di tre da provare una per una non servono: la guida ne fa due.
    let hard: Vec<usize> = which.iter().copied().filter(|k| w.items[*k].quality()).take(3).collect();
    let easy: Vec<usize> = which.iter().copied().filter(|k| !hard.contains(k)).collect();
    for k in which {
        w.items[*k].days.clear();
    }
    let mut best: Option<([i64; 6], Week)> = None;
    for n in 0..all.len().pow(hard.len() as u32) {
        let (mut t, mut rest) = (w.clone(), n);
        for k in &hard {
            t.items[*k].days = vec![all[rest % all.len()]];
            rest /= all.len();
        }
        for k in &easy {
            let d = lightest(&t, &all);
            t.items[*k].days = vec![d];
        }
        let c = t.cost();
        if best.as_ref().is_none_or(|b| c < b.0) {
            best = Some((c, t));
        }
    }
    if let Some((_, t)) = best {
        *w = t;
    }
}

/// La mobilità per ultima: `after` dopo i pesi (o dopo il cardio), altrimenti nei giorni con meno sedute.
pub(crate) fn place_mobility(w: &mut Week, which: &[usize], when: &str) {
    for k in which {
        w.items[*k].days.clear();
    }
    // Tenute lunghe, e nessuna preferenza sul momento: meglio un giorno senza pesi (R7).
    let when = if when == "any" && which.iter().any(|k| w.items[*k].long_hold) { "apart" } else { when };
    let any = w.items.iter().any(|x| x.area == "strength" && !x.days.is_empty());
    for k in which {
        let long = w.items[*k].long_hold;
        let d = (1..=7).min_by_key(|d| {
            let taken = w.items.iter().filter(|x| x.area == "mobility" && x.days.contains(d)).count();
            let follows = if any { w.strength(*d) } else { w.load(*d) > 0 };
            (taken, if when == "apart" { long && w.strength(*d) } else { !follows }, w.load(*d), *d)
        }).unwrap_or(1);
        w.items[*k].days = vec![d];
    }
}

/// `n` sedute di pesi distribuite nella settimana, quando la persona non ha giorni fissi: serve solo a consigliare un ordine.
fn spread(n: usize) -> &'static [i64] {
    match n {
        0 => &[],
        1 => &[1],
        2 => &[1, 4],
        3 => &[1, 3, 5],
        4 => &[1, 2, 4, 5],
        5 => &[1, 2, 3, 5, 6],
        6 => &[1, 2, 3, 4, 5, 6],
        _ => &[1, 2, 3, 4, 5, 6, 7],
    }
}

/// L'ordine consigliato di tutte le sedute, anche di quelle senza giorno.
pub(crate) fn order(w: &Week) -> Vec<Value> {
    let mut v = w.clone();
    let loose = |v: &Week, area: &str| -> Vec<usize> { (0..v.items.len()).filter(|k| v.items[*k].area == area && v.items[*k].days.is_empty()).collect() };
    let lifts = loose(&v, "strength");
    let at = spread(lifts.len());
    for (k, x) in lifts.iter().enumerate() {
        v.items[*x].days = vec![at[k % at.len()]];
    }
    let (cardio, mobility) = (loose(&v, "cardio"), loose(&v, "mobility"));
    // Un elenco lungo copiato dal piano di corsa non è una settimana: resta nel suo ordine, in fondo.
    if cardio.len() <= 14 {
        let allowed = v.allowed.clone();
        place(&mut v, &cardio, &allowed);
    }
    place_mobility(&mut v, &mobility, "any");
    let rank = |x: &Item| match x.area { "strength" => if w.priority == "cardio" { 1 } else { 0 }, "cardio" => if w.priority == "cardio" { 0 } else { 1 }, _ => 2 };
    let mut list: Vec<&Item> = v.items.iter().collect();
    list.sort_by_key(|x| (x.days.first().copied().unwrap_or(8), rank(x), x.index));
    list.iter().map(|x| json!({ "area": x.area, "id": x.id, "index": x.index, "name": x.name })).collect()
}

// ---------- Conflitti e proposte ----------

fn moved(w: &Week, k: usize, from: i64, to: i64) -> Week {
    let mut t = w.clone();
    let days = &mut t.items[k].days;
    days.retain(|d| *d != from);
    days.push(to);
    days.sort();
    t
}

/// I giorni in cui spostare una seduta perché la settimana vada meglio: al massimo tre, dal migliore.
fn moves(w: &Week, k: usize, from: i64) -> Vec<Value> {
    let was = w.cost();
    let mut list: Vec<([i64; 6], i64)> = (1..=7).filter(|d| !w.items[k].days.contains(d)).map(|d| (moved(w, k, from, d).cost(), d)).filter(|(c, _)| c[..4] < was[..4]).collect();
    list.sort();
    list.iter().take(3).map(|(_, d)| {
        let x = &w.items[k];
        let note = if x.quality() && w.heavy(*d) { Some("Nello stesso giorno ci sono le gambe: prima i pesi.") }
            else if x.quality() && w.heavy(*d % 7 + 1) { Some("Il giorno dopo ci sono le gambe.") }
            else if w.strength(*d) { Some(if w.priority == "cardio" { "Nello stesso giorno c'è la pesistica: prima il cardio." } else { "Nello stesso giorno c'è la pesistica: prima i pesi." }) }
            else { None };
        move_to(w, k, from, *d, note)
    }).collect()
}

fn move_to(w: &Week, k: usize, from: i64, to: i64, note: Option<&str>) -> Value {
    let x = &w.items[k];
    json!({ "kind": "move", "area": x.area, "id": x.id, "index": x.index, "from": from, "to": to, "new_day": x.area == "cardio" && !w.allowed.is_empty() && !w.allowed.contains(&to),
        "label": format!("Fai «{}» {} invece di {}", x.name, day_name(to), day_name(from)), "note": note })
}

/// Se spostare non basta: togliere una seduta resta una scelta della persona, che la fa nel programma.
fn or_edit(mut list: Vec<Value>, area: &str) -> Vec<Value> {
    if list.is_empty() {
        list.push(json!({ "kind": "edit", "area": area, "label": "Togli una seduta", "note": null }));
    }
    list
}

fn conflict(rule: &str, level: &str, text: String, reason: &str, who: &[&Item], day: i64, proposals: Vec<Value>) -> Value {
    let names: Vec<String> = who.iter().map(|x| x.key()).collect();
    json!({ "key": format!("{rule}:{}:{day}", names.join("+")), "rule": rule, "level": level, "text": text, "reason": reason, "day": day,
        "sessions": who.iter().map(|x| json!({ "area": x.area, "id": x.id, "index": x.index, "name": x.name })).collect::<Vec<_>>(), "proposals": proposals, "kept": false })
}

/// Tutti i conflitti, nell'ordine delle regole. `level`: `conflict` si può risolvere spostando, `note` è solo da sapere.
fn find(conn: &Connection, w: &Week, date: NaiveDate) -> CoreResult<Vec<Value>> {
    let mut out = Vec::new();
    for (k, x) in w.items.iter().enumerate().filter(|x| x.1.quality()) {
        for d in &x.days {
            if let Some(legs) = w.legs_before(*d) {
                let text = if legs == before(*d) { format!("«{}» è il giorno dopo le gambe ({}).", x.name, day_name(legs)) } else { format!("«{}» è due giorni dopo le gambe ({}), e hai cominciato da poco con i pesi.", x.name, day_name(legs)) };
                out.push(conflict("R3", "conflict", text, "Dopo una seduta pesante di gambe una seduta intensa o lunga può riuscire peggio, soprattutto entro un giorno.", &[x], *d, or_edit(moves(w, k, *d), "cardio")));
            }
            if w.heavy(*d) {
                let mut list = moves(w, k, *d);
                list.truncate(2);
                list.push(json!({ "kind": "order", "area": "cardio", "label": "Tieni tutto nello stesso giorno, prima i pesi", "note": "Meglio con almeno 3 ore fra le due." }));
                out.push(conflict("R6", "conflict", format!("«{}» e le gambe sono lo stesso giorno ({}).", x.name, day_name(*d)), "Un cardio intenso o lungo subito prima delle gambe toglie un po' di forza.", &[x], *d, list));
            } else if w.heavy(*d % 7 + 1) {
                out.push(conflict("R6", "note", format!("Il giorno dopo «{}» ci sono le gambe ({}).", x.name, day_name(*d % 7 + 1)), "È solo da sapere: puoi tenere tutto così.", &[x], *d, Vec::new()));
            }
        }
    }
    for (a, d, b, e) in w.close_pairs() {
        let (x, y) = (&w.items[a], &w.items[b]);
        // Si sposta quella che ha il posto migliore.
        let (mut list, other) = (moves(w, b, e), moves(w, a, d));
        list.extend(other);
        list.truncate(3);
        let text = if d == e { format!("«{}» e «{}» sono lo stesso giorno ({}).", x.name, y.name, day_name(d)) } else { format!("«{}» e «{}» sono in giorni attaccati ({} e {}).", x.name, y.name, day_name(d), day_name(e)) };
        out.push(conflict("R11", "conflict", text, "Fra la seduta intensa e la lunga conviene un giorno in mezzo.", &[x, y], d, or_edit(list, "cardio")));
    }
    if (1..=7).all(|d| w.load(d) > 0) {
        // Per liberare un giorno: una seduta facile, da sola in quel giorno, passa dove ce n'è già un'altra.
        let mut list = Vec::new();
        for (k, x) in w.items.iter().enumerate().filter(|x| x.1.area == "cardio" && !x.1.quality()) {
            for d in x.days.iter().filter(|d| w.load(**d) == 1) {
                if let Some(m) = moves(w, k, *d).into_iter().next() {
                    list.push(m);
                }
            }
        }
        list.truncate(2);
        list.push(json!({ "kind": "edit", "area": "cardio", "label": "Togli una seduta", "note": null }));
        out.push(conflict("R12", "conflict", "Nella settimana non c'è un giorno libero.".into(), "Un giorno senza sedute lascia spazio al recupero e agli imprevisti.", &[], 0, list));
    }
    // Tenute lunghe nel giorno dei pesi: un conflitto per seduta, con tutti i suoi giorni. Chi la fa già dopo l'allenamento non ne ha.
    for (k, x) in w.items.iter().enumerate().filter(|x| x.1.area == "mobility" && x.1.long_hold && !w.after) {
        let on: Vec<i64> = x.days.iter().copied().filter(|d| w.strength(*d)).collect();
        if let Some(from) = on.first().copied() {
            let mut free: Vec<i64> = (1..=7).filter(|d| !w.strength(*d) && !x.days.contains(d)).collect();
            free.sort_by_key(|d| (w.items.iter().filter(|y| y.area == "mobility" && y.days.contains(d)).count(), w.load(*d), *d));
            let mut list: Vec<Value> = free.into_iter().take(2).map(|d| move_to(w, k, from, d, None)).collect();
            list.push(json!({ "kind": "order", "area": "mobility", "label": "Tieni tutto nello stesso giorno, prima i pesi", "note": null }));
            let days = on.iter().map(|d| day_name(*d)).collect::<Vec<_>>().join(", ");
            out.push(conflict("R7", "conflict", format!("«{}» ha tenute di oltre 60 secondi nello stesso giorno dei pesi ({days}).", x.name), "Una tenuta lunga subito prima dei pesi può togliere un po' di forza.", &[x], from, list));
        }
    }
    let hard: Vec<&Item> = w.items.iter().filter(|x| x.is("hard")).collect();
    if hard.iter().map(|x| x.days.len().max(1)).sum::<usize>() > 1 {
        out.push(conflict("R13", "note", "C'è più di una seduta intensa a settimana.".into(), "Le guide di WellCraft ne propongono una sola. È solo da sapere.", &hard, 0, Vec::new()));
    }
    for x in w.items.iter().filter(|x| x.is("long") && x.sport.as_deref() == Some("run")) {
        let (_, top) = plans::longest(&plans::recent(conn, "run", date)?);
        if let (Some(m), Some(top)) = (x.target_m, top) {
            if m > top * 1.1 + 1.0 {
                let mut c = conflict("R4", "note", format!("«{}» è di {} km; la corsa più lunga degli ultimi 30 giorni è di {} km.", x.name, plans::km(m), plans::km(top)), "Un lungo che supera di oltre il 10% la corsa più lunga del mese è un salto grande: puoi arrivarci per gradi.", &[x], 0,
                    vec![json!({ "kind": "target", "area": "cardio", "id": x.id, "index": x.index, "target_m": (top * 1.1 / 100.0 + 1e-6).floor() * 100.0, "label": format!("Porta il lungo a {} km", plans::km((top * 1.1 / 100.0 + 1e-6).floor() * 100.0)), "note": null })]);
                // Le due misure anche come numeri: le altre lingue e le miglia compongono la frase da qui.
                c["target_m"] = json!(m);
                c["longest_m"] = json!(top);
                out.push(c);
            }
        }
    }
    Ok(out)
}

/// Consigli che non sono conflitti: l'ordine nello stesso giorno (R2) e la mobilità dopo i pesi (R7).
fn tips(w: &Week) -> Vec<Value> {
    let mut out = Vec::new();
    let name = |list: Vec<i64>| list.into_iter().map(day_name).collect::<Vec<_>>().join(", ");
    let both: Vec<i64> = (1..=7).filter(|d| w.strength(*d) && w.items.iter().any(|x| x.area == "cardio" && x.days.contains(d))).collect();
    if !both.is_empty() {
        let days = name(both.clone());
        let text = if w.priority == "cardio" { format!("Pesistica e cardio nello stesso giorno ({days}): prima il cardio, poi i pesi. Oppure lascia almeno 3 ore fra i due.") }
            else { format!("Pesistica e cardio nello stesso giorno ({days}): prima i pesi, poi il cardio. Oppure lascia almeno 3 ore fra i due.") };
        out.push(json!({ "rule": "R2", "days": both, "text": text }));
    }
    let hold: Vec<i64> = (1..=7).filter(|d| w.strength(*d) && w.items.iter().any(|x| x.area == "mobility" && x.long_hold && x.days.contains(d))).collect();
    if !hold.is_empty() {
        out.push(json!({ "rule": "R7", "days": hold, "text": format!("Mobilità e pesistica nello stesso giorno ({}): fai la mobilità dopo i pesi.", name(hold.clone())) }));
    }
    out
}

/// L'impronta della settimana: «Lascia così» vale finché non cambia.
fn print(w: &Week) -> String {
    w.items.iter().map(|x| format!("{}|{}|{:?}|{}|{:?}", x.key(), x.name, x.intent, x.heavy, x.days)).collect::<Vec<_>>().join("\n")
}

fn kept(conn: &Connection, w: &Week) -> CoreResult<Vec<String>> {
    let v: Option<String> = conn.query_row("SELECT value FROM settings WHERE key = ?1", [KEPT], |r| r.get(0)).optional()?;
    let v: Value = v.and_then(|t| serde_json::from_str(&t).ok()).unwrap_or(Value::Null);
    Ok(if v["print"] == print(w).as_str() { v["keys"].as_array().into_iter().flatten().filter_map(|k| k.as_str().map(String::from)).collect() } else { Vec::new() })
}

fn conflicts(conn: &Connection, w: &Week, date: NaiveDate) -> CoreResult<Vec<Value>> {
    let keep = kept(conn, w)?;
    let mut list = find(conn, w, date)?;
    for c in list.iter_mut() {
        let left = keep.iter().any(|k| c["key"] == k.as_str());
        c["kept"] = json!(left);
    }
    Ok(list)
}

/// I conflitti di una settimana provata con `over`. Non scrive.
pub(crate) fn open(conn: &Connection, date: NaiveDate, over: &Over) -> CoreResult<Vec<Value>> {
    conflicts(conn, &build(conn, date, over)?, date)
}

pub(crate) fn conflicts_now(conn: &Connection, date: NaiveDate) -> CoreResult<Value> {
    Ok(json!(open(conn, date, &Over::default())?))
}

/// La settimana come la mostra l'app: {days, unscheduled, has_days, order, conflicts, open, tips}.
pub(crate) fn describe(conn: &Connection, w: &Week, date: NaiveDate) -> CoreResult<Value> {
    let rank = |x: &&Item| (match x.area { "strength" => if w.priority == "cardio" { 1 } else { 0 }, "cardio" => if w.priority == "cardio" { 0 } else { 1 }, _ => 2 }, x.index);
    let days: Vec<Value> = (1..=7).map(|d| {
        let mut list: Vec<&Item> = w.items.iter().filter(|x| x.days.contains(&d)).collect();
        list.sort_by_key(rank);
        json!({ "day": d, "name": day_name(d), "items": list.iter().map(|x| x.json()).collect::<Vec<_>>() })
    }).collect();
    let has_days = w.items.iter().any(|x| !x.days.is_empty());
    let loose: Vec<Value> = w.items.iter().filter(|x| x.days.is_empty()).map(Item::json).collect();
    let list = conflicts(conn, w, date)?;
    let waiting = list.iter().filter(|c| c["level"] == "conflict" && c["kept"] == false).count();
    // Finché è un conflitto da guardare, lo stesso consiglio non si ripete sotto.
    let asked = list.iter().any(|c| c["rule"] == "R7" && c["kept"] == false);
    let tips: Vec<Value> = tips(w).into_iter().filter(|t| !(asked && t["rule"] == "R7")).collect();
    Ok(json!({ "days": days, "order": if loose.is_empty() { Vec::new() } else { order(w) }, "unscheduled": loose, "has_days": has_days, "conflicts": list, "open": waiting, "tips": tips, "priority": w.priority }))
}

// ---------- Scritture della persona ----------

/// I giorni della settimana dei giorni di una scheda: [{id, weekdays}]. Non tocca altro.
pub(crate) fn write_days(conn: &Connection, days: &[Value]) -> CoreResult<()> {
    let tx = begin(conn)?;
    for d in days {
        let (id, text) = (i(d, "id")?, plans::weekdays(&d["weekdays"])?);
        if !tx.query_row("SELECT EXISTS(SELECT 1 FROM program_days WHERE id = ?1)", [id], |r| r.get::<_, bool>(0))? {
            return Err(CoreError::not_found("giorno della scheda"));
        }
        tx.execute("UPDATE program_days SET weekdays = ?1 WHERE id = ?2 AND weekdays IS NOT ?1", (text, id))?;
    }
    tx.commit()
}

/// `move {area, id, from?, to?, date?}`: sposta una seduta da un giorno all'altro. Senza `from` aggiunge un giorno, senza `to` lo toglie.
/// `undo` sono gli argomenti che la riportano com'era.
fn shift(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let table = if a["area"] == "strength" { "program_days" } else { "activity_plan_sessions" };
    if !["strength", "cardio", "mobility"].contains(&s(a, "area")?) {
        return Err(CoreError::arg("area"));
    }
    let id = i(a, "id")?;
    let (from, to) = (opt_i(a, "from"), opt_i(a, "to"));
    if from.is_none() && to.is_none() || [from, to].iter().flatten().any(|d| !(1..=7).contains(d)) {
        return Err(CoreError::arg("to"));
    }
    let date = plans::date_of(a)?;
    let tx = begin(conn)?;
    let old: Option<String> = tx.query_row(&format!("SELECT weekdays FROM {table} WHERE id = ?1"), [id], |r| r.get(0)).optional()?.ok_or_else(|| CoreError::not_found("seduta"))?;
    let mut days = plans::days_of(&json!(old));
    if from.is_some_and(|f| !days.contains(&f)) {
        return Err(CoreError::new("changed", "Intanto il giorno è cambiato: non ho toccato nulla."));
    }
    // Il giorno d'arrivo c'era già: annullando deve restare.
    let there = to.is_some_and(|t| from != Some(t) && days.contains(&t));
    days.retain(|d| Some(*d) != from);
    days.extend(to);
    let text = plans::weekdays(&json!(days))?;
    tx.execute(&format!("UPDATE {table} SET weekdays = ?1 WHERE id = ?2 AND weekdays IS NOT ?1"), (text, id))?;
    let conflicts = conflicts_now(&tx, date)?;
    tx.commit()?;
    let back = if there { None } else { to };
    let undo = if back.is_none() && from.is_none() { Value::Null } else { json!({ "area": a["area"], "id": id, "from": back, "to": from }) };
    Ok(json!({ "saved": true, "undo": undo, "conflicts": conflicts }))
}

/// `keep {key, on?, date?}`: «Lascia così» per un conflitto della settimana di adesso; `on: false` lo riapre.
fn keep(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let (key, date) = (s(a, "key")?, plans::date_of(a)?);
    let tx = begin(conn)?;
    let w = build(&tx, date, &Over::default())?;
    if !find(&tx, &w, date)?.iter().any(|c| c["key"] == key) {
        return Err(CoreError::new("changed", "Intanto la settimana è cambiata: riguarda i conflitti."));
    }
    let mut keys = kept(&tx, &w)?;
    keys.retain(|k| k != key);
    if a["on"] != false {
        keys.push(key.to_string());
    }
    let value = json!({ "print": print(&w), "keys": keys }).to_string();
    tx.execute("INSERT INTO settings (key, value) VALUES (?1, ?2) ON CONFLICT(key) DO UPDATE SET value = excluded.value", (KEPT, value))?;
    let list = conflicts(&tx, &w, date)?;
    tx.commit()?;
    Ok(json!({ "saved": true, "conflicts": list }))
}

fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        "get" => {
            let date = plans::date_of(a)?;
            describe(conn, &build(conn, date, &Over::default())?, date)
        }
        // { plan?, program_id?, strength_sessions?, strength_weekdays?, date? }: la settimana con una bozza o un'altra scheda al posto di ciò che è
        // attivo. `strength_*` sono le risposte della guida, lette come le legge `plans.generate`. Non scrive.
        "check" => {
            let date = plans::date_of(a)?;
            let plan = if a["plan"].is_null() { None } else { Some(plans::clean(conn, &a["plan"])?) };
            let program = opt_i(a, "program_id");
            if let Some(id) = program {
                crate::store::row(conn, "SELECT id FROM programs WHERE id = ?1", [id], "scheda")?;
            }
            let said = ["strength_sessions", "strength_weekdays"].iter().any(|k| !a[*k].is_null());
            let strength = if said { crate::plans_guide::strength(conn, a)?.0 } else { None };
            describe(conn, &build(conn, date, &Over { plan, program, strength, ..Default::default() })?, date)
        }
        "move" => shift(conn, a),
        "keep" => keep(conn, a),
        "set_days" => {
            write_days(conn, a["days"].as_array().ok_or_else(|| CoreError::arg("days"))?)?;
            Ok(json!({ "saved": true, "conflicts": conflicts_now(conn, plans::date_of(a)?)? }))
        }
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: week.{cmd}"))),
    }
}

#[cfg(test)]
#[path = "week_tests.rs"]
mod tests;
