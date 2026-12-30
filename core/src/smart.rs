//! Generatore intelligente delle schede («valutazione di WellCraft»).
//!
//! Non è una verità clinica: è una graduatoria degli esercizi PER MUSCOLO, con criteri dichiarati,
//! pesi per obiettivo ed esperienza, motivo breve, livello di prova e fonte (`smart_ranking_it.txt`).
//! Fitness, non medicina: nessuna indicazione per infortuni o malattie.
//!
//! Comandi (instradati da `training_b.rs`):
//! - `programs.generate`: stessi parametri di prima, più facoltativi `variation` (low|medium|high), `seed`, `block`,
//!   `equipment` o `gear` (elenchi di attrezzi, al posto di «La mia palestra»), `exclude`/`prefer` (id di esercizi), `smart` (false = generatore semplice).
//! - `programs.rotate {id?, variation?, seed?, block?, exclude?, prefer?, equipment?, only_gym?}`: propone la rotazione
//!   di un programma (di default l'attivo) con anteprima; non scrive nulla. `document` si applica con `programs.apply`.
//! - `exercises.rank {muscle, goal?, experience?, limit?, equipment?, only_gym?, with_sources?}`: graduatoria con criteri e fonti.
//!
//! Stesso ingresso e stesso seme danno lo stesso risultato. Nessun carico è proposto senza dati: solo l'ultimo carico fatto.

use crate::store::{opt_i, opt_s, rows};
use crate::{calc, dispatch, CoreError, CoreResult};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::sync::OnceLock;

const RANKING_TXT: &str = include_str!("smart_ranking_it.txt");
pub const VERSION: &str = "smart-1";
const CRITERIA: [&str; 7] = ["L", "A", "S", "P", "F", "E", "R"];
pub const MUSCLES: [&str; 10] = ["Petto", "Schiena", "Spalle", "Bicipiti", "Tricipiti", "Quadricipiti", "Femorali", "Glutei", "Polpacci", "Addome"];
/// Ordine di lavoro in una seduta: prima i muscoli grandi.
const ORDER: [&str; 10] = ["Quadricipiti", "Schiena", "Petto", "Femorali", "Glutei", "Spalle", "Tricipiti", "Bicipiti", "Polpacci", "Addome"];

// ---------------------------------------------------------------------------------------------
// Graduatoria (dati)
// ---------------------------------------------------------------------------------------------

pub struct Rated {
    pub s: [f64; 7],
    pub proof: String,
    pub source: String,
    pub reason: String,
}

#[derive(Default)]
pub struct Ranking {
    pub weights: HashMap<String, [f64; 7]>,
    pub mult: HashMap<String, [f64; 7]>,
    pub volume: HashMap<String, [f64; 3]>,
    pub rated: HashMap<(String, String), Rated>,
    pub by_code: HashMap<String, Vec<String>>,
    pub sources: Vec<(String, String)>,
    pub criteria: Vec<(String, String, String)>,
    pub bad: Vec<String>,
}

fn nums<const N: usize>(f: &[&str]) -> Option<[f64; N]> {
    let mut out = [0.0; N];
    if f.len() != N {
        return None;
    }
    for (o, x) in out.iter_mut().zip(f) {
        *o = x.trim().replace(',', ".").parse().ok()?;
    }
    Some(out)
}

pub fn parse_ranking(text: &str) -> Ranking {
    let mut r = Ranking::default();
    for (n, line) in text.lines().enumerate() {
        let line = line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let f: Vec<&str> = line.splitn(13, '|').collect();
        let ok = match f[0] {
            "F" if f.len() >= 3 => {
                r.sources.push((f[1].into(), f[2..].join("|")));
                true
            }
            "C" if f.len() >= 4 => {
                r.criteria.push((f[1].into(), f[2].into(), f[3..].join("|")));
                true
            }
            "G" | "X" if f.len() == 9 => match nums::<7>(&f[2..9]) {
                Some(v) if v.iter().all(|x| *x > 0.0) => {
                    (if f[0] == "G" { &mut r.weights } else { &mut r.mult }).insert(f[1].into(), v);
                    true
                }
                _ => false,
            },
            "V" if f.len() == 5 => match nums::<3>(&f[2..5]) {
                Some(v) => {
                    r.volume.insert(f[1].into(), v);
                    true
                }
                None => false,
            },
            "R" if f.len() == 13 => match nums::<7>(&f[3..10]) {
                Some(v) if v.iter().all(|x| (1.0..=5.0).contains(x)) && ["studio", "consenso", "stima"].contains(&f[10]) => {
                    let key = (f[1].to_string(), f[2].to_string());
                    let dup = r.rated.insert(key, Rated { s: v, proof: f[10].into(), source: f[11].into(), reason: f[12].into() }).is_some();
                    r.by_code.entry(f[1].into()).or_default().push(f[2].into());
                    !dup && MUSCLES.contains(&f[2]) && (f[10] == "stima") == (f[11] == "-")
                }
                _ => false,
            },
            _ => false,
        };
        if !ok {
            r.bad.push(format!("riga {}: {}", n + 1, line.chars().take(60).collect::<String>()));
        }
    }
    r
}

pub fn ranking() -> &'static Ranking {
    static R: OnceLock<Ranking> = OnceLock::new();
    R.get_or_init(|| parse_ranking(RANKING_TXT))
}

fn goal_key(goal: &str) -> &'static str {
    match goal {
        "Forza" => "Forza",
        "Entrambi" => "Entrambi",
        "Salute" => "Salute",
        _ => "Massa",
    }
}

/// Punteggio 0–100 di un esercizio per un obiettivo e un'esperienza (media pesata dei sette criteri).
pub fn quality(s: &[f64; 7], goal: &str, level: &str) -> f64 {
    let r = ranking();
    let g = r.weights[goal_key(goal)];
    let x = r.mult.get(level).copied().unwrap_or([1.0; 7]);
    let (mut num, mut den) = (0.0, 0.0);
    for i in 0..7 {
        let w = g[i] * x[i];
        num += w * s[i];
        den += w;
    }
    (num / den - 1.0) / 4.0 * 100.0
}

// ---------------------------------------------------------------------------------------------
// Catalogo e regole
// ---------------------------------------------------------------------------------------------

#[derive(Clone, Debug)]
pub struct Ex {
    pub id: i64,
    pub code: String,
    pub name: String,
    pub short: String,
    pub muscle: String,
    pub secondary: Vec<String>,
    pub equipment: String,
    pub unilateral: bool,
    pub pattern: &'static str,
    pub exotic: bool,
    pub advanced: bool,
}

fn has(code: &str, keys: &[&str]) -> bool {
    keys.iter().any(|k| code.contains(k))
}

pub(crate) fn pattern_of(code: &str, muscle: &str) -> &'static str {
    let c = code.to_lowercase();
    match muscle {
        "Petto" => if has(&c, &["fly", "flye", "crossover", "pec_deck", "butterfly", "pullover"]) { "fly" } else { "hpush" },
        "Schiena" => {
            if has(&c, &["pullover", "straight_arm"]) { "vpull" }
            // «machine» contiene «chin»: una macchina non è una trazione solo per il nome.
            else if has(&c, &["pull_up", "pullup", "pulldown", "lat_machine", "pull_down", "muscle_up"]) || c.replace("machine", "").contains("chin") { "vpull" }
            else if has(&c, &["shrug"]) { "trap" }
            else if has(&c, &["deadlift", "rack_pull", "extension", "good_morning", "hyperext"]) { "hinge" }
            else { "hpull" }
        }
        "Spalle" => {
            if has(&c, &["lateral", "side_raise", "scaption", "upright"]) { "lateral" }
            else if has(&c, &["rear", "reverse_pec", "face_pull", "pull_apart", "reverse_fly", "reverse_flye"]) { "rear" }
            else if has(&c, &["front"]) { "front" }
            else if has(&c, &["rotation"]) { "other" }
            else { "vpush" }
        }
        "Bicipiti" => "curl",
        "Tricipiti" => {
            if has(&c, &["overhead", "french", "skull", "lying", "incline_triceps", "behind_the_head", "seated_triceps", "bent_over"]) { "tri_overhead" }
            else if has(&c, &["pushdown", "kickback", "pressdown", "extension"]) { "tri_other" }
            else { "tri_press" }
        }
        "Quadricipiti" => {
            if has(&c, &["leg_extension", "sissy"]) { "leg_ext" }
            else if has(&c, &["lunge", "split_squat", "step_up", "bulgarian"]) { "lunge" }
            else { "squat" }
        }
        "Femorali" => if has(&c, &["curl", "glute_ham", "nordic"]) { "leg_curl" } else { "hinge" },
        "Glutei" => {
            if has(&c, &["thrust", "bridge"]) { "bridge" }
            else if has(&c, &["kickback", "abduct", "walk", "pull_through", "hydrant", "kick"]) { "glute_iso" }
            else if has(&c, &["lunge", "split", "step_up"]) { "lunge" }
            else if has(&c, &["deadlift", "swing", "good_morning"]) { "hinge" }
            else { "squat" }
        }
        "Polpacci" => "calf",
        "Addome" => if has(&c, &["plank", "rollout", "ab_wheel", "wheel", "pallof", "dead_bug", "side_plank", "chop", "flag"]) { "core_anti" } else { "core_flex" },
        _ => "other",
    }
}

pub fn pattern_label(p: &str) -> &'static str {
    match p {
        "hpush" => "spinta orizzontale", "vpush" => "spinta verticale", "hpull" => "tirata orizzontale", "vpull" => "tirata verticale",
        "squat" => "squat o pressa", "lunge" => "affondo", "hinge" => "cerniera d'anca", "bridge" => "spinta d'anca",
        "lateral" => "alzata laterale", "rear" => "deltoide posteriore", "front" => "alzata frontale", "fly" => "apertura",
        "curl" => "flessione del gomito", "tri_overhead" => "estensione sopra la testa", "tri_press" => "spinta per i tricipiti",
        "tri_other" => "estensione dei tricipiti", "leg_ext" => "estensione di gamba", "leg_curl" => "flessione di gamba",
        "calf" => "polpacci", "core_flex" => "flessione del tronco", "core_anti" => "tenuta del tronco", "trap" => "trapezio", "glute_iso" => "gluteo isolato",
        _ => "altro",
    }
}

fn needs(muscle: &str) -> &'static [&'static str] {
    match muscle {
        "Petto" => &["hpush", "fly"],
        "Schiena" => &["vpull", "hpull"],
        "Spalle" => &["vpush", "lateral", "rear"],
        "Bicipiti" => &["curl"],
        "Tricipiti" => &["tri_overhead", "tri_other", "tri_press"],
        "Quadricipiti" => &["squat", "lunge", "leg_ext"],
        "Femorali" => &["hinge", "leg_curl"],
        "Glutei" => &["bridge", "glute_iso"],
        "Polpacci" => &["calf"],
        "Addome" => &["core_flex", "core_anti"],
        _ => &[],
    }
}

/// Multiarticolari: vanno in testa alla seduta.
pub(crate) fn stage_of(pattern: &str) -> u8 {
    match pattern {
        "hpush" | "vpush" | "hpull" | "vpull" | "squat" | "lunge" | "hinge" => 0,
        "bridge" | "tri_press" => 1,
        _ => 2,
    }
}

const EXOTIC: &[&str] = &[
    "clean", "snatch", "jerk", "jump", "bound", "hop_", "throw", "slam", "plyo", "kipping", "muscle_up", "planche", "flag", "handstand",
    "atlas", "stone", "keg", "rope_climb", "one_arm_chin", "single_arm_push", "iron_cross", "burpee", "sprint", "butt_kick", "skip", "carioca",
    "mountain_climber", "neck", "wrist", "finger", "forearm", "isometric", "bosu", "chain", "with_bands", "reverse_band", "pin_press", "board_press",
    "jm_press", "guillotine", "behind_the_neck", "behind_neck", "behind_the_back", "yoke", "sled", "tire", "sandbag", "axle", "log_", "farmer", "turkish",
    "thruster", "high_pull", "swing", "windmill", "wind_sprint", "push_press", "balance", "sumo_deadlift_with", "good_morning_off", "jefferson", "anti_gravity",
];
const ADVANCED: &[&str] = &["nordic", "pistol", "one_arm_push", "single_arm_push", "dragon", "front_lever", "back_lever", "l_sit", "sissy"];

fn rule_scores(ex: &Ex) -> [f64; 7] {
    // L A S P F E R
    let mut s: [f64; 7] = match ex.equipment.as_str() {
        "Macchina" => [3.0, 4.0, 5.0, 5.0, 4.0, 5.0, 5.0],
        "Cavi" => [3.0, 5.0, 3.0, 5.0, 5.0, 4.0, 4.0],
        "Manubri" => [3.0, 3.0, 3.0, 4.0, 4.0, 4.0, 4.0],
        "Bilanciere" => [3.0, 2.0, 2.0, 4.0, 3.0, 2.0, 2.0],
        "Kettlebell" => [2.0, 2.0, 2.0, 2.0, 3.0, 3.0, 4.0],
        "Elastici" => [2.0, 2.0, 3.0, 3.0, 5.0, 4.0, 5.0],
        "Corpo libero" => [2.0, 2.0, 3.0, 2.0, 4.0, 4.0, 5.0],
        _ => [2.0, 2.0, 2.0, 2.0, 3.0, 3.0, 3.0],
    };
    let c = ex.code.to_lowercase();
    if has(&c, &["smith", "leverage", "machine", "lever"]) { s[2] += 1.0; }
    if has(&c, &["seated", "lying", "supported", "preacher", "prone"]) { s[2] += 1.0; }
    if has(&c, &["incline", "overhead", "stretch", "deficit", "romanian", "stiff"]) { s[0] += 1.0; }
    if ex.unilateral || has(&c, &["single", "one_arm", "one_leg"]) { s[2] -= 1.0; }
    if has(&c, &["with_bands", "with_chains", "reverse_band"]) { s[5] -= 1.0; s[6] -= 1.0; }
    if ex.equipment == "Bilanciere" && has(&c, &["deadlift", "squat"]) { s[4] -= 1.0; }
    for x in s.iter_mut() { *x = x.clamp(1.0, 5.0); }
    s
}

pub struct Scores {
    pub s: [f64; 7],
    pub proof: String,
    pub source: String,
    pub reason: String,
    pub explicit: bool,
}

pub fn scores(ex: &Ex, muscle: &str) -> Scores {
    match ranking().rated.get(&(ex.code.clone(), muscle.to_string())) {
        Some(r) => Scores { s: r.s, proof: r.proof.clone(), source: r.source.clone(), reason: r.reason.clone(), explicit: true },
        None => Scores {
            s: rule_scores(ex), proof: "stima".into(), source: "-".into(),
            reason: format!("Valutata da regola ({}).", ex.equipment.to_lowercase()), explicit: false,
        },
    }
}

pub(crate) fn load_catalog(conn: &Connection) -> CoreResult<Vec<Ex>> {
    let list = rows(conn, "SELECT id, code, name, short, muscle, secondary, equipment, unilateral FROM exercises WHERE kind = 'strength' ORDER BY id", [])?;
    Ok(list.iter().map(|e| {
        let code = e["code"].as_str().unwrap_or("").to_string();
        let name = e["name"].as_str().unwrap_or("").to_string();
        let muscle = e["muscle"].as_str().unwrap_or("").to_string();
        let key = if code.is_empty() { crate::program::norm(&name).replace(' ', "_") } else { code.clone() };
        let rated = !code.is_empty() && ranking().by_code.contains_key(&code);
        Ex {
            id: e["id"].as_i64().unwrap_or(0),
            pattern: pattern_of(&key, &muscle),
            exotic: !rated && has(&key.to_lowercase(), EXOTIC),
            advanced: has(&key.to_lowercase(), ADVANCED),
            secondary: e["secondary"].as_str().unwrap_or("").split(',').map(|x| x.trim().to_string()).filter(|x| !x.is_empty()).collect(),
            short: e["short"].as_str().unwrap_or("").to_string(),
            equipment: e["equipment"].as_str().unwrap_or("").to_string(),
            unilateral: e["unilateral"].as_i64() == Some(1),
            code: key,
            name,
            muscle,
        }
    }).collect())
}

/// L'esercizio può servire il muscolo: lo è di catalogo, o ha una riga di graduatoria per quel muscolo.
fn serves(ex: &Ex, muscle: &str) -> bool {
    ex.muscle == muscle || ranking().rated.contains_key(&(ex.code.clone(), muscle.to_string()))
}

/// Serie «efficaci» che un esercizio dà a ciascun muscolo: 1 al principale e a quello della riga, 0,5 ai secondari (nostra stima).
fn credits(ex: &Ex, slot: &str) -> Vec<(String, f64)> {
    let mut m: HashMap<String, f64> = HashMap::new();
    m.insert(ex.muscle.clone(), 1.0);
    m.insert(slot.to_string(), 1.0);
    for s in &ex.secondary {
        m.entry(s.clone()).or_insert(0.5);
    }
    if let Some(v) = ranking().by_code.get(&ex.code) {
        for s in v {
            m.entry(s.clone()).or_insert(0.5);
        }
    }
    m.into_iter().collect()
}

// ---------------------------------------------------------------------------------------------
// Storico
// ---------------------------------------------------------------------------------------------

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Trend {
    Up,
    Flat,
    Down,
    Unknown,
}

#[derive(Clone, Debug)]
pub struct Hist {
    pub sessions: u32,
    pub recent: u32,
    pub last_load: Option<f64>,
    pub trend: Trend,
    pub change_pct: f64,
    pub skip_rate: f64,
}

pub fn load_history(conn: &Connection) -> CoreResult<HashMap<i64, Hist>> {
    let since = (chrono::Local::now() - chrono::Duration::days(56)).format("%Y-%m-%d").to_string();
    let list = rows(conn,
        "SELECT w.id AS wid, w.started_at, s.exercise_id, s.load_kg, s.reps, s.done, s.set_type
         FROM workout_sets s JOIN workouts w ON w.id = s.workout_id
         WHERE w.status = 'done' AND s.set_type != 'warmup' ORDER BY w.started_at, w.id, s.set_index", [])?;
    // (esercizio, seduta) → (migliore misura, ultimo carico, serie fatte, serie totali, data)
    let mut per: Vec<((i64, i64), (f64, Option<f64>, u32, u32, String))> = Vec::new();
    let mut idx: HashMap<(i64, i64), usize> = HashMap::new();
    for r in &list {
        let key = (r["exercise_id"].as_i64().unwrap_or(0), r["wid"].as_i64().unwrap_or(0));
        let at = *idx.entry(key).or_insert_with(|| {
            per.push((key, (0.0, None, 0, 0, r["started_at"].as_str().unwrap_or("").to_string())));
            per.len() - 1
        });
        let e = &mut per[at].1;
        e.3 += 1;
        if r["done"].as_i64() == Some(1) {
            e.2 += 1;
            let (kg, reps) = (r["load_kg"].as_f64().unwrap_or(0.0), r["reps"].as_i64().unwrap_or(0));
            let m = if kg > 0.0 { calc::estimated_1rm(kg, reps) } else { reps as f64 };
            if m > e.0 { e.0 = m; }
            if kg > 0.0 { e.1 = Some(kg); }
        }
    }
    let mut by_ex: HashMap<i64, Vec<&(f64, Option<f64>, u32, u32, String)>> = HashMap::new();
    for (k, v) in &per {
        by_ex.entry(k.0).or_default().push(v);
    }
    Ok(by_ex.into_iter().map(|(id, v)| {
        let done: Vec<_> = v.iter().filter(|x| x.2 > 0).collect();
        let window: Vec<f64> = done.iter().rev().take(4).rev().map(|x| x.0).collect();
        let (trend, pct) = if window.len() >= 3 && window[0] > 0.0 {
            let p = (window[window.len() - 1] / window[0] - 1.0) * 100.0;
            (if p >= 2.0 { Trend::Up } else if p <= -2.0 { Trend::Down } else { Trend::Flat }, p)
        } else { (Trend::Unknown, 0.0) };
        let tot: u32 = v.iter().map(|x| x.3).sum();
        let ok: u32 = v.iter().map(|x| x.2).sum();
        (id, Hist {
            sessions: done.len() as u32,
            recent: done.iter().filter(|x| x.4.as_str() >= since.as_str()).count() as u32,
            last_load: done.last().and_then(|x| x.1),
            trend, change_pct: pct,
            skip_rate: if tot > 0 { 1.0 - ok as f64 / tot as f64 } else { 0.0 },
        })
    }).collect())
}

// ---------------------------------------------------------------------------------------------
// Parametri
// ---------------------------------------------------------------------------------------------

pub struct Params {
    pub goal: String,
    pub sessions: i64,
    pub minutes: i64,
    pub level: String,
    pub split: String,
    pub priority: Vec<String>,
    pub less: Vec<String>,
    pub only_gym: bool,
    pub equipment: Option<Vec<String>>,
    /// Attrezzi precisi (`programs.gear`), al posto di `equipment` e «La mia palestra».
    pub gear: Option<Vec<String>>,
    pub scheme: String,
    pub deload: bool,
    pub variation: String,
    pub seed: u64,
    pub block: i64,
    pub exclude: HashSet<i64>,
    pub prefer: HashSet<i64>,
    /// Esercizi scelti dalla persona: entrano comunque nel programma.
    pub include: Vec<i64>,
    pub minutes_by_day: Vec<i64>,
    pub gym_id: Option<i64>,
    pub plan: crate::program::Plan,
    pub tune: Tune,
}

/// Scelte facoltative della guida (opzioni avanzate): senza, il generatore decide come sempre.
#[derive(Default)]
pub struct Tune {
    /// Tipo di movimento → `machines` o `free` (vedi `MOVES`).
    pub equipment: HashMap<String, String>,
    /// Muscolo → `machines` o `free`, solo per gli esercizi accessori.
    pub accessories: HashMap<String, String>,
    /// Muscoli che ricevono esercizi accessori; None = tutti.
    pub accessory_muscles: Option<Vec<String>>,
    /// Quota da 0 a 100 della prima voce di ogni coppia (vedi `BALANCE`); 50 = pari.
    pub balance: HashMap<String, f64>,
    pub sets: Option<(i64, i64)>,
    pub reps: HashMap<String, (i64, i64)>,
    pub reps_secondary: HashMap<String, (i64, i64)>,
    pub rir: HashMap<String, i64>,
    /// Con quali attrezzi si vuole diventare forti: `barbell`, `machines` o `any`. Vale solo con Forza ed Entrambi;
    /// senza, e con `machines`, il generatore decide come sempre.
    pub strength: Option<String>,
}

/// I fondamentali che possono aprire una seduta di forza, con quanto si preferiscono. Le fonti dicono che si diventa più forti
/// negli esercizi che si allenano e in quelli fatti per primi (S19, S21), con carichi alti a inizio seduta (S20); quali aprano è una scelta nostra.
const LEADS: &[(&str, f64)] = &[
    ("back_squat", 30.0), ("bench_press", 30.0), ("deadlift", 30.0), ("barbell_overhead_press", 24.0), ("front_squat", 18.0), ("fx_sumo_deadlift", 18.0),
    ("romanian_deadlift", 16.0), ("incline_bench_press", 15.0), ("barbell_row", 14.0),
    ("db_bench_press", 30.0), ("bulgarian_split_squat", 28.0), ("db_romanian_deadlift", 28.0), ("db_shoulder_press", 24.0), ("db_incline_press", 18.0), ("walking_lunge", 18.0), ("db_row", 14.0),
];

/// Tipi di movimento della guida.
pub const MOVES: [&str; 7] = ["hpush", "vpush", "hpull", "vpull", "squat", "hinge", "accessories"];
/// Coppie dei cursori: la quota è della prima voce.
pub const BALANCE: [&str; 7] = ["upper_lower", "upper_compound", "push_pull", "push_angle", "pull_angle", "lower_compound", "hip_knee"];
const SPLITS: [&str; 9] = ["auto", "full_body", "upper_lower", "lower_upper", "upper_lower_accessory", "ppl", "ppl_upper_lower", "movement", "by_muscle"];

/// Tipo di movimento di uno schema.
fn move_of(pattern: &str) -> &'static str {
    match pattern {
        "hpush" => "hpush", "vpush" => "vpush", "hpull" => "hpull", "vpull" => "vpull",
        "squat" | "lunge" => "squat",
        "hinge" | "bridge" => "hinge",
        _ => "accessories",
    }
}

fn reps_level(l: &str) -> Option<(i64, i64)> {
    Some(match l { "very_low" => (3, 5), "low" => (5, 8), "medium" => (8, 12), "high" => (12, 15), "very_high" => (15, 20), _ => return None })
}

impl Tune {
    fn from(a: &Value) -> CoreResult<Tune> {
        let bad = |k: &str| CoreError::arg(k);
        let map = |k: &str| -> Vec<(String, Value)> { a[k].as_object().map(|m| m.iter().filter(|x| !x.1.is_null()).map(|(k, v)| (k.clone(), v.clone())).collect()).unwrap_or_default() };
        let mut t = Tune::default();
        for (k, v) in map("equipment_pref") {
            let v = v.as_str().filter(|v| ["machines", "free"].contains(v) && MOVES.contains(&k.as_str())).ok_or_else(|| bad("equipment_pref"))?;
            t.equipment.insert(k, v.into());
        }
        for (k, v) in map("accessories_pref") {
            let v = v.as_str().filter(|v| ["machines", "free"].contains(v) && MUSCLES.contains(&k.as_str())).ok_or_else(|| bad("accessories_pref"))?;
            t.accessories.insert(k, v.into());
        }
        t.accessory_muscles = a["accessory_muscles"].as_array().map(|_| str_list(a, "accessory_muscles"));
        for (k, v) in map("balance") {
            let v = v.as_f64().filter(|v| (0.0..=100.0).contains(v) && BALANCE.contains(&k.as_str())).ok_or_else(|| bad("balance"))?;
            t.balance.insert(k, v);
        }
        t.sets = match a["sets_per_exercise"].as_str() {
            None => None,
            Some("many") => Some((5, 6)),
            Some("high") => Some((4, 5)),
            Some("normal") => Some((3, 3)),
            Some("few") => Some((2, 3)),
            Some("min") => Some((1, 2)),
            Some(_) => return Err(bad("sets_per_exercise")),
        };
        for (key, out) in [("reps_by", &mut t.reps), ("reps_secondary", &mut t.reps_secondary)] {
            for (k, v) in map(key) {
                let r = v.as_str().and_then(reps_level).filter(|_| MOVES.contains(&k.as_str())).ok_or_else(|| bad(key))?;
                out.insert(k, r);
            }
        }
        for (k, v) in map("rir_by") {
            let v = v.as_i64().filter(|v| (0..=5).contains(v) && MOVES.contains(&k.as_str())).ok_or_else(|| bad("rir_by"))?;
            t.rir.insert(k, v);
        }
        t.strength = match a["strength_style"].as_str() {
            None => None,
            Some(v) if ["barbell", "machines", "any"].contains(&v) => (goal_key(a["goal"].as_str().unwrap_or("Massa")) == "Forza" || goal_key(a["goal"].as_str().unwrap_or("Massa")) == "Entrambi").then(|| v.to_string()),
            Some(_) => return Err(bad("strength_style")),
        };
        Ok(t)
    }
    /// Da 0 a 2 circa: quanto pesa una delle due voci di una coppia (1 = pari).
    fn share(&self, key: &str, first: bool) -> f64 {
        let s = self.balance.get(key).copied().unwrap_or(50.0);
        ((if first { s } else { 100.0 - s }) / 50.0).clamp(0.4, 1.6)
    }
    /// Quanto conta un muscolo nei bersagli settimanali secondo i cursori.
    fn muscle_weight(&self, m: &str) -> f64 {
        let lower = ["Quadricipiti", "Femorali", "Glutei", "Polpacci"].contains(&m);
        let mut w = if m == "Addome" { 1.0 } else { self.share("upper_lower", !lower) };
        w *= match m {
            "Petto" | "Tricipiti" => self.share("push_pull", true),
            "Schiena" | "Bicipiti" => self.share("push_pull", false),
            "Femorali" | "Glutei" => self.share("hip_knee", true),
            "Quadricipiti" => self.share("hip_knee", false),
            _ => 1.0,
        };
        w
    }
    /// Preferenze della persona su un candidato, in punti.
    fn bonus(&self, ex: &Ex, muscle: &str) -> f64 {
        let mv = move_of(ex.pattern);
        let pref = if mv == "accessories" { self.accessories.get(muscle).or_else(|| self.equipment.get(mv)) } else { self.equipment.get(mv) };
        let machine = ["Macchina", "Cavi"].contains(&ex.equipment.as_str());
        let mut b = match pref.map(String::as_str) {
            Some("machines") => if machine { 20.0 } else { -20.0 },
            Some("free") => if machine { -20.0 } else { 20.0 },
            // Pesi liberi negli esercizi principali; gli accessori restano come sono, e una scelta nei Dettagli vale di più.
            None if self.strength.as_deref() == Some("barbell") && stage_of(ex.pattern) == 0 => match ex.equipment.as_str() { "Bilanciere" | "Manubri" => 15.0, "Macchina" | "Cavi" => -15.0, _ => 0.0 },
            _ => 0.0,
        };
        let lean = |key: &str, first: bool| (self.share(key, first) - 1.0) * 40.0;
        b += match ex.pattern { "hpush" => lean("push_angle", true), "vpush" => lean("push_angle", false), "hpull" => lean("pull_angle", true), "vpull" => lean("pull_angle", false), _ => 0.0 };
        let compound = stage_of(ex.pattern) < 2;
        let lower = ["Quadricipiti", "Femorali", "Glutei", "Polpacci"].contains(&muscle);
        if muscle != "Addome" { b += lean(if lower { "lower_compound" } else { "upper_compound" }, compound); }
        b
    }
}

fn expand_muscle(m: &str) -> Vec<String> {
    match m {
        "Gambe" => vec!["Quadricipiti".into(), "Femorali".into(), "Glutei".into(), "Polpacci".into()],
        "Braccia" => vec!["Bicipiti".into(), "Tricipiti".into()],
        o => vec![o.into()],
    }
}

fn str_list(a: &Value, k: &str) -> Vec<String> {
    a[k].as_array().map(|v| v.iter().filter_map(Value::as_str).map(String::from).collect()).unwrap_or_default()
}

fn id_set(a: &Value, k: &str) -> HashSet<i64> {
    a[k].as_array().map(|v| v.iter().filter_map(Value::as_i64).collect()).unwrap_or_default()
}

impl Params {
    pub fn from(a: &Value) -> CoreResult<Params> {
        let goal = opt_s(a, "goal").unwrap_or_else(|| "Massa".into());
        let scheme = opt_s(a, "rep_scheme").unwrap_or_else(|| "fixed".into());
        if !crate::program::SCHEMES.contains(&scheme.as_str()) {
            return Err(CoreError::arg("rep_scheme"));
        }
        let level = opt_s(a, "experience").unwrap_or_else(|| "intermediate".into());
        if !["beginner", "intermediate", "advanced"].contains(&level.as_str()) {
            return Err(CoreError::arg("experience"));
        }
        let variation = opt_s(a, "variation").unwrap_or_else(|| "medium".into());
        if !["low", "medium", "high"].contains(&variation.as_str()) {
            return Err(CoreError::arg("variation"));
        }
        let split = opt_s(a, "split").unwrap_or_else(|| "auto".into());
        if !SPLITS.contains(&split.as_str()) {
            return Err(CoreError::arg("split"));
        }
        if a["muscles"].as_array().is_some_and(|m| m.len() > 5) {
            return Err(CoreError::new("invalid_argument", "Al massimo 5 muscoli da curare di più."));
        }
        let expand = |k: &str| -> Vec<String> { str_list(a, k).iter().flat_map(|m| expand_muscle(m)).collect() };
        let (priority, less) = (expand("muscles"), expand("muscles_less"));
        if priority.iter().any(|m| less.contains(m)) {
            return Err(CoreError::new("invalid_argument", "Un muscolo non può essere da curare di più e di meno insieme."));
        }
        let equipment = a["equipment"].as_array().map(|_| str_list(a, "equipment"));
        let gear = a["gear"].as_array().map(|_| str_list(a, "gear"));
        Ok(Params {
            tune: Tune::from(a)?,
            plan: crate::program::Plan::from(a),
            include: a["include"].as_array().map(|v| v.iter().filter_map(Value::as_i64).take(30).collect()).unwrap_or_default(),
            minutes_by_day: a["minutes_by_day"].as_array().map(|v| v.iter().filter_map(Value::as_i64).map(|m| m.clamp(15, 180)).collect()).unwrap_or_default(),
            gym_id: opt_i(a, "gym_id"),
            goal, level, split, priority, less, scheme, variation, equipment, gear,
            sessions: opt_i(a, "sessions").unwrap_or(3).clamp(1, 7),
            minutes: opt_i(a, "minutes").unwrap_or(60).clamp(15, 180),
            only_gym: a["only_gym"].as_bool().unwrap_or(true),
            deload: a["deload"].as_bool().unwrap_or(false),
            seed: opt_i(a, "seed").unwrap_or(0) as u64,
            block: opt_i(a, "block").unwrap_or(0).max(0),
            exclude: id_set(a, "exclude"),
            prefer: id_set(a, "prefer"),
        })
    }
}

/// Attrezzi davvero disponibili: `equipment` esplicito, oppure «La mia palestra», oppure tutto (only_gym = false).
fn allowed_equipment(conn: &Connection, p: &Params) -> CoreResult<Option<HashSet<String>>> {
    if p.gear.is_some() {
        return Ok(None);
    }
    if let Some(list) = &p.equipment {
        let mut s: HashSet<String> = list.iter().cloned().collect();
        s.insert("Corpo libero".into());
        return Ok(Some(s));
    }
    if let Some(id) = p.gym_id {
        let mut s: HashSet<String> = crate::training_d::gym_names(conn, id)?.into_iter().collect();
        s.insert("Corpo libero".into());
        return Ok(Some(s));
    }
    if !p.only_gym {
        return Ok(None);
    }
    let mut s: HashSet<String> = rows(conn, "SELECT name FROM gym_equipment WHERE available = 1", [])?
        .iter().filter_map(|r| r["name"].as_str().map(String::from)).collect();
    s.insert("Corpo libero".into());
    Ok(Some(s))
}

// ---------------------------------------------------------------------------------------------
// Casualità ripetibile
// ---------------------------------------------------------------------------------------------

fn mix(mut z: u64) -> u64 {
    z = z.wrapping_add(0x9E37_79B9_7F4A_7C15);
    z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    z ^ (z >> 31)
}

/// Numero in [-1, 1] che dipende solo da seme, blocco, esercizio e un sale.
fn jitter(p: &Params, id: i64, salt: u64) -> f64 {
    let h = mix(p.seed ^ mix(p.block as u64 ^ mix(id as u64 ^ mix(salt))));
    (h % 2001) as f64 / 1000.0 - 1.0
}

// ---------------------------------------------------------------------------------------------
// Volume, divisione, prescrizione
// ---------------------------------------------------------------------------------------------

fn muscle_factor(m: &str) -> f64 {
    match m {
        "Schiena" => 1.1, "Spalle" => 0.9, "Femorali" => 0.8, "Glutei" => 0.6, "Bicipiti" => 0.8, "Tricipiti" => 0.8, "Polpacci" => 0.6, "Addome" => 0.5, _ => 1.0,
    }
}

/// Serie settimanali efficaci per muscolo (S1: più serie, più crescita, con rendimenti decrescenti; i numeri esatti sono nostra stima).
pub fn weekly_targets(p: &Params) -> HashMap<String, f64> {
    let v = ranking().volume[&p.level];
    let gf = match goal_key(&p.goal) { "Forza" => 0.75, "Entrambi" => 0.9, "Salute" => 0.7, _ => 1.0 };
    let mut out = HashMap::new();
    for m in MUSCLES {
        let f = muscle_factor(m);
        let base = (v[1] * gf).max(v[0] * 0.7) * f;
        let t = if p.priority.iter().any(|x| x == m) { (v[2] * f).max(base + 2.0) + 1.0 } else if p.less.iter().any(|x| x == m) { (0.5 * v[1] * f).max(3.0) } else { base };
        out.insert(m.to_string(), (t * p.tune.muscle_weight(m)).round());
    }
    out
}

fn avg_rest(goal: &str) -> f64 {
    match goal_key(goal) { "Forza" => 140.0, "Entrambi" => 110.0, "Salute" => 75.0, _ => 95.0 }
}

fn kind_muscles(kind: &str, variant: usize) -> Vec<&'static str> {
    match kind {
        "Spinta" => vec!["Petto", "Spalle", "Tricipiti"],
        "Tirata" => vec!["Schiena", "Spalle", "Bicipiti"],
        "Gambe" | "Inferiore" => vec!["Quadricipiti", "Femorali", "Glutei", "Polpacci", "Addome"],
        "Superiore" => vec!["Petto", "Schiena", "Spalle", "Bicipiti", "Tricipiti"],
        "Accessori" => vec!["Spalle", "Bicipiti", "Tricipiti", "Polpacci", "Addome"],
        "Cerniera" => vec!["Femorali", "Glutei", "Addome"],
        "Squat" => vec!["Quadricipiti", "Polpacci"],
        "Petto" => vec!["Petto", "Addome"],
        "Schiena" => vec!["Schiena"],
        "Spalle" => vec!["Spalle", "Polpacci"],
        "Braccia" => vec!["Bicipiti", "Tricipiti"],
        _ => match variant % 3 {
            0 => vec!["Quadricipiti", "Petto", "Schiena", "Femorali", "Spalle", "Tricipiti", "Addome"],
            1 => vec!["Femorali", "Schiena", "Petto", "Quadricipiti", "Glutei", "Bicipiti", "Polpacci"],
            _ => vec!["Quadricipiti", "Schiena", "Petto", "Spalle", "Bicipiti", "Glutei", "Addome"],
        },
    }
}

/// Giorni (nome, muscoli). Con `auto`: 1-3 corpo intero, 4 superiore/inferiore, 5 spinta-tirata-gambe + superiore/inferiore, 6-7 PPL due volte.
fn plan_days(p: &Params) -> Vec<(String, Vec<&'static str>)> {
    let n = p.sessions as usize;
    let kinds: Vec<&str> = match p.split.as_str() {
        "full_body" => vec!["Corpo intero"; n],
        "upper_lower" => (0..n).map(|k| ["Superiore", "Inferiore"][k % 2]).collect(),
        "lower_upper" => (0..n).map(|k| ["Inferiore", "Superiore"][k % 2]).collect(),
        "upper_lower_accessory" => (0..n).map(|k| ["Superiore", "Inferiore", "Accessori"][k % 3]).collect(),
        "ppl_upper_lower" => (0..n).map(|k| ["Spinta", "Tirata", "Gambe", "Superiore", "Inferiore"][k % 5]).collect(),
        "movement" => (0..n).map(|k| ["Spinta", "Tirata", "Cerniera", "Squat", "Accessori"][k % 5]).collect(),
        "by_muscle" => (0..n).map(|k| ["Petto", "Schiena", "Gambe", "Spalle", "Braccia"][k % 5]).collect(),
        "ppl" => (0..n).map(|k| ["Spinta", "Tirata", "Gambe"][k % 3]).collect(),
        _ => match n {
            1..=3 => vec!["Corpo intero"; n],
            4 => vec!["Superiore", "Inferiore", "Superiore", "Inferiore"],
            5 => vec!["Spinta", "Tirata", "Gambe", "Superiore", "Inferiore"],
            6 => vec!["Spinta", "Tirata", "Gambe", "Spinta", "Tirata", "Gambe"],
            _ => vec!["Spinta", "Tirata", "Gambe", "Spinta", "Tirata", "Gambe", "Corpo intero"],
        },
    };
    let mut count: HashMap<&str, usize> = HashMap::new();
    let total: HashMap<&str, usize> = kinds.iter().fold(HashMap::new(), |mut m, k| { *m.entry(*k).or_default() += 1; m });
    kinds.iter().map(|k| {
        let c = count.entry(*k).or_default();
        let variant = *c;
        *c += 1;
        let name = if total[k] == 1 { k.to_string() } else { format!("{k} {}", (b'A' + variant as u8) as char) };
        (name, kind_muscles(k, variant))
    }).collect()
}

/// Divisioni adatte a un numero di sedute, con i muscoli di ogni giorno.
pub fn splits(sessions: i64) -> CoreResult<Value> {
    let n = sessions.clamp(1, 7);
    let mut out = Vec::new();
    for (id, from) in [("auto", 1), ("full_body", 1), ("upper_lower", 2), ("lower_upper", 2), ("upper_lower_accessory", 3), ("ppl", 3), ("ppl_upper_lower", 5), ("movement", 5), ("by_muscle", 5)] {
        if n >= from {
            let days = plan_days(&Params::from(&json!({ "sessions": n, "split": id }))?);
            out.push(json!({ "id": id, "days": days.iter().map(|(name, m)| json!({ "name": name, "muscles": m })).collect::<Vec<_>>() }));
        }
    }
    Ok(json!(out))
}

struct Rx {
    reps_min: i64,
    reps_max: i64,
    rir: i64,
    rest: i64,
}

/// Fasce di ripetizioni, riserva e recupero. Ipertrofia su un ampio intervallo di carichi (S12); più vicino al cedimento
/// è meglio per la massa (S10) ma con riserva più alta ai principianti; recuperi: oltre 60-90 s non cambia l'ipertrofia (S11),
/// i multiarticolari pesanti chiedono di più (S16).
fn prescription(p: &Params, stage: u8, main: bool, lengthened: bool) -> Rx {
    let (mut a, mut b, mut rir, rest) = match (goal_key(&p.goal), stage) {
        ("Forza", 0) => if main { (3, 5, 2, 180) } else { (5, 8, 2, 150) },
        ("Forza", 1) => (6, 10, 2, 120),
        ("Forza", _) => (8, 12, 2, 90),
        ("Entrambi", 0) => (5, 8, 2, 150),
        ("Entrambi", 1) => (8, 10, 2, 105),
        ("Entrambi", _) => (10, 12, 1, 75),
        ("Salute", 0) => (8, 12, 3, 90),
        ("Salute", _) => (10, 15, 3, 60),
        (_, 0) => (6, 10, 2, 120),
        (_, 1) => (8, 12, 2, 90),
        (_, _) => (10, 15, 1, 75),
    };
    if lengthened && stage == 2 && goal_key(&p.goal) == "Massa" { a = 12; b = 15; }
    match p.level.as_str() {
        "beginner" => rir = rir.max(if stage == 0 { 3 } else { 2 }),
        "advanced" if stage == 2 => rir = (rir - 1).max(1),
        _ => {}
    }
    Rx { reps_min: a, reps_max: b, rir, rest }
}

// ---------------------------------------------------------------------------------------------
// Scelta degli esercizi
// ---------------------------------------------------------------------------------------------

struct Ctx<'a> {
    p: &'a Params,
    cat: &'a [Ex],
    hist: &'a HashMap<i64, Hist>,
    allowed: Option<HashSet<String>>,
    /// Esercizi del blocco precedente (rotazione): non si riprendono per variare.
    previous: HashSet<i64>,
}

impl Ctx<'_> {
    fn usable(&self, ex: &Ex) -> bool {
        !self.p.exclude.contains(&ex.id)
            && !(self.p.tune.accessory_muscles.as_ref().is_some_and(|l| !l.contains(&ex.muscle)) && stage_of(ex.pattern) == 2)
            && !ex.exotic
            && !(ex.advanced && self.p.level != "advanced")
            && self.allowed.as_ref().is_none_or(|a| a.contains(&ex.equipment))
            && self.p.gear.as_ref().is_none_or(|g| crate::training_b::figures::gear_of(&ex.name, &ex.equipment).iter().all(|x| g.iter().any(|y| y == x)))
    }
    fn pool(&self, muscle: &str) -> Vec<&Ex> {
        self.cat.iter().filter(|e| serves(e, muscle) && self.usable(e)).collect()
    }
    /// Punteggio complessivo e note di un candidato.
    fn rate(&self, ex: &Ex, muscle: &str) -> (f64, f64, Scores, Vec<String>) {
        let sc = scores(ex, muscle);
        let q = quality(&sc.s, &self.p.goal, &self.p.level);
        let mut total = q + jitter(self.p, ex.id, 1) * 2.5 + self.p.tune.bonus(ex, muscle);
        let mut notes = Vec::new();
        if self.p.prefer.contains(&ex.id) {
            total += 20.0;
            notes.push("è tra i tuoi preferiti".to_string());
        }
        if let Some(h) = self.hist.get(&ex.id) {
            let strength = match self.p.variation.as_str() { "low" => 3.0, "high" => 15.0, _ => 8.0 };
            if h.trend == Trend::Up && h.sessions >= 3 {
                total += 10.0;
                notes.push(format!("la tieni perché stai progredendo ({:+.0}%)", h.change_pct));
            } else if h.recent >= 3 && matches!(h.trend, Trend::Flat | Trend::Down) && self.p.block > 0 {
                total -= strength;
                notes.push("cambia perché non migliora da un po'".to_string());
            }
            if h.skip_rate >= 0.5 && h.sessions >= 2 {
                total -= 12.0;
                notes.push("saltata spesso in passato".to_string());
            }
        }
        if self.previous.contains(&ex.id) {
            total -= match self.p.variation.as_str() { "low" => 4.0, "high" => 18.0, _ => 10.0 };
        }
        (total, q, sc, notes)
    }
}

#[derive(Default)]
struct Week {
    eff: HashMap<String, f64>,
    cov: HashMap<(String, &'static str), u32>,
    used: HashMap<i64, u32>,
}

#[derive(Clone)]
struct Pick {
    ex: Ex,
    slot: String,
    sets: i64,
    quality: f64,
    sc_proof: String,
    sc_source: String,
    why: String,
    lengthened: bool,
}

fn pick_for(ctx: &Ctx, week: &Week, muscle: &str, day_ids: &HashSet<i64>, day_pat: &[(String, &'static str)], k: usize) -> Option<Pick> {
    let nd = needs(muscle);
    let mut best: Option<(f64, Pick)> = None;
    for ex in ctx.pool(muscle) {
        if day_ids.contains(&ex.id) {
            continue;
        }
        let (mut total, q, sc, mut notes) = ctx.rate(ex, muscle);
        let times = *week.cov.get(&(muscle.to_string(), ex.pattern)).unwrap_or(&0);
        match nd.iter().position(|x| *x == ex.pattern) {
            Some(0) if times == 0 => { total += 18.0; notes.push(format!("copre lo schema «{}» della settimana", pattern_label(ex.pattern))); }
            Some(_) if times == 0 => { total += 14.0; notes.push(format!("copre lo schema «{}» della settimana", pattern_label(ex.pattern))); }
            Some(_) => total -= 3.0 * times as f64,
            None => total -= 8.0,
        }
        if day_pat.iter().any(|(m, pt)| m == muscle && *pt == ex.pattern) {
            total -= 25.0;
        }
        if k == 0 && stage_of(ex.pattern) == 0 { total += 4.0; }
        if k > 0 && stage_of(ex.pattern) == 2 { total += 4.0; }
        let used = *week.used.get(&ex.id).unwrap_or(&0);
        if used > 0 {
            // Forza: ripetere i multiarticolari principali aiuta a progredire; altrimenti si evitano i doppioni.
            if goal_key(&ctx.p.goal) == "Forza" && stage_of(ex.pattern) == 0 { total += 10.0; } else { total -= 15.0; }
        }
        if best.as_ref().is_none_or(|(b, _)| total > *b) {
            let proof = sc.proof.clone();
            let src = sc.source.clone();
            let lengthened = sc.s[0] >= 4.0;
            let mut why = format!("{muscle} {:.0}/100 per {}: {}", q, goal_label(&ctx.p.goal), sc.reason.trim_end_matches('.'));
            if !notes.is_empty() { why.push_str(&format!("; {}", notes.join("; "))); }
            best = Some((total, Pick { ex: ex.clone(), slot: muscle.into(), sets: 0, quality: q, sc_proof: proof, sc_source: src, why, lengthened }));
        }
    }
    best.map(|(_, p)| p)
}

/// L'esercizio che apre la seduta, quando la persona vuole il bilanciere o non ha preferenze: il migliore fra quelli con il bilanciere e,
/// se ha chiesto i pesi liberi, con i manubri. `led`: quante volte un tipo di movimento ha già aperto in settimana; `want`: solo quel tipo.
fn lead_for(ctx: &Ctx, muscles: &[&str], led: &HashMap<&'static str, u32>, want: Option<&str>) -> Option<Pick> {
    let style = ctx.p.tune.strength.as_deref().filter(|s| *s != "machines")?;
    let gear: &[&str] = if style == "barbell" { &["Bilanciere", "Manubri"] } else { &["Bilanciere"] };
    for g in gear {
        let mut best: Option<(f64, Pick)> = None;
        for m in muscles {
            for ex in ctx.pool(m).into_iter().filter(|e| e.equipment == *g && e.muscle == *m && stage_of(e.pattern) == 0) {
                let mv = move_of(ex.pattern);
                if want.is_some_and(|w| w != mv) { continue; }
                if ctx.p.tune.equipment.get(mv).map(String::as_str) == Some("machines") { continue; }
                // Lo stacco non apre un giorno di sola parte alta.
                if mv == "hinge" && muscles.contains(&"Petto") && !muscles.iter().any(|x| ["Femorali", "Glutei"].contains(x)) { continue; }
                let (total, q, sc, _) = ctx.rate(ex, m);
                let v = LEADS.iter().find(|l| l.0 == ex.code).map_or(0.0, |l| l.1) + total * 0.3 + jitter(ctx.p, ex.id, 9) * 4.0
                    + if ctx.p.priority.iter().any(|x| x == m) { 10.0 } else { 0.0 } - 16.0 * *led.get(mv).unwrap_or(&0) as f64;
                if best.as_ref().is_none_or(|(b, _)| v > *b) {
                    let why = format!("{m} {:.0}/100 per {}: apre la seduta, perché si diventa più forti negli esercizi che si allenano per primi", q, goal_label(&ctx.p.goal));
                    best = Some((v, Pick { ex: ex.clone(), slot: m.to_string(), sets: 0, quality: q, why, lengthened: sc.s[0] >= 4.0, sc_proof: sc.proof, sc_source: sc.source }));
                }
            }
        }
        if best.is_some() { return best.map(|b| b.1); }
    }
    None
}

/// Squat, panca e stacco, o la variante più vicina, hanno la precedenza in apertura: ognuno in una seduta sua, in quest'ordine se si può.
/// Gli altri fondamentali aprono solo le sedute che restano. `own`: ciò che apre già perché l'ha scelto la persona.
fn openings(ctx: &Ctx, days: &[Vec<&str>], own: &[Option<&'static str>]) -> Vec<Option<&'static str>> {
    let mut plan: Vec<Option<&'static str>> = vec![None; days.len()];
    let none = HashMap::new();
    let fits: Vec<(&'static str, Vec<usize>)> = ["squat", "hpush", "hinge"].into_iter().filter(|m| !own.contains(&Some(*m)))
        .map(|m| (m, (0..days.len()).filter(|d| own[*d].is_none() && lead_for(ctx, &days[*d], &none, Some(m)).is_some()).collect())).collect();
    // Sono al massimo tre movimenti e sette sedute: si guardano tutte le combinazioni.
    let mut tries: Vec<Vec<Option<usize>>> = vec![Vec::new()];
    for (_, at) in &fits {
        tries = tries.into_iter().flat_map(|t| at.iter().map(|d| Some(*d)).chain([None]).filter(|d| d.is_none() || !t.contains(d)).map(|d| [t.clone(), vec![d]].concat()).collect::<Vec<_>>()).collect();
    }
    let worth = |t: &Vec<Option<usize>>| -> i64 {
        let kept: Vec<usize> = t.iter().flatten().copied().collect();
        let swapped = (0..kept.len()).flat_map(|i| (i + 1..kept.len()).map(move |j| (i, j))).filter(|(i, j)| kept[*i] > kept[*j]).count() as i64;
        t.iter().enumerate().filter(|(_, d)| d.is_some()).map(|(i, _)| 1000 - i as i64 * 100).sum::<i64>() - swapped * 10 - kept.iter().sum::<usize>() as i64
    };
    if let Some(best) = tries.into_iter().max_by_key(worth) {
        for (d, (m, _)) in best.into_iter().zip(&fits) { if let Some(d) = d { plan[d] = Some(m); } }
    }
    plan
}

/// Se una seduta resta molto più corta delle altre, riceve esercizi interi da quella più lunga, solo per i muscoli che le spettano:
/// le serie della settimana non cambiano. Non si spostano chi apre né gli esercizi scelti dalla persona.
fn even_out(ctx: &Ctx, muscles: &[Vec<&str>], limits: &[i64], leads: &[Option<i64>], days: &mut [Value]) {
    let list = |d: &Value| d["exercises"].as_array().cloned().unwrap_or_default();
    let stage = |e: &Value| stage_of(e["pattern"].as_str().unwrap_or(""));
    let est = |l: &[Value]| crate::program::estimate_minutes(l);
    for _ in 0..12 {
        let all: Vec<Vec<Value>> = days.iter().map(list).collect();
        let Some(to) = (0..all.len()).min_by_key(|d| all[*d].len()) else { return };
        let mut best: Option<((bool, bool, usize, usize), usize, usize)> = None;
        for from in 0..all.len() {
            if all[from].len() < all[to].len() + 2 { continue; }
            for (i, e) in all[from].iter().enumerate() {
                let (id, slot, mv) = (e["exercise_id"].as_i64().unwrap_or(0), e["muscle"].as_str().unwrap_or(""), move_of(e["pattern"].as_str().unwrap_or("")));
                // Con due sedute lo stacco sta nella seconda: resta lì.
                if i == 0 || (days.len() == 2 && mv == "hinge") || leads[from] == Some(id) || ctx.p.include.contains(&id) || !muscles[to].contains(&slot) { continue; }
                if all[to].iter().any(|x| x["muscle"].as_str() == Some(slot) || x["exercise_id"] == e["exercise_id"]
                    || (stage(e) < 2 && stage(x) < 2 && move_of(x["pattern"].as_str().unwrap_or("")) == mv)) { continue; }
                let after = [all[to].clone(), vec![e.clone()]].concat();
                if est(&after) > limits[to] || est(&after) > est(&all[from]) { continue; }
                // Prima un secondo multiarticolare, se la seduta corta ne ha pochi; poi gli accessori.
                let wants = all[to].iter().filter(|x| stage(x) < 2).count() < 3 && all[from].iter().filter(|x| stage(x) < 2).count() > 2;
                let rank = ((stage(e) < 2) == wants, all[from].len() > all[to].len() + 2, all[from].len(), i);
                if best.is_none_or(|b| rank > b.0) { best = Some((rank, from, i)); }
            }
        }
        let Some((_, from, i)) = best else { return };
        let (mut a, mut b) = (all[from].clone(), all[to].clone());
        b.push(a.remove(i));
        b.sort_by_key(|e| (leads[to].is_none() || e["exercise_id"].as_i64() != leads[to], stage(e)));
        for (d, l) in [(from, a), (to, b)] {
            days[d]["total_sets"] = json!(l.iter().filter_map(|e| e["sets"].as_i64()).sum::<i64>());
            days[d]["estimated_min"] = json!(est(&l));
            days[d]["exercises"] = json!(l);
        }
    }
}

fn goal_label(g: &str) -> &'static str {
    match goal_key(g) { "Forza" => "forza", "Entrambi" => "massa e forza", "Salute" => "salute", _ => "massa" }
}

fn ex_json(ctx: &Ctx, pk: &Pick, rx: &Rx) -> Value {
    json!({
        "exercise_id": pk.ex.id, "name": pk.ex.name, "short": pk.ex.short, "muscle": pk.slot, "sets": pk.sets,
        "reps_min": rx.reps_min, "reps_max": rx.reps_max, "rir": rx.rir,
        "load_kg": ctx.hist.get(&pk.ex.id).and_then(|h| h.last_load), "rest_s": rx.rest,
        "score": pk.quality.round() as i64, "proof": pk.sc_proof, "source": pk.sc_source, "pattern": pk.ex.pattern, "why": pk.why,
    })
}

// ---------------------------------------------------------------------------------------------
// Generazione
// ---------------------------------------------------------------------------------------------

pub fn generate(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let p = Params::from(a)?;
    let cat = load_catalog(conn)?;
    let hist = load_history(conn)?;
    let allowed = allowed_equipment(conn, &p)?;
    let ctx = Ctx { p: &p, cat: &cat, hist: &hist, allowed, previous: HashSet::new() };
    build(&ctx)
}

fn build(ctx: &Ctx) -> CoreResult<Value> {
    let p = ctx.p;
    let days = plan_days(p);
    let mut warnings: Vec<String> = Vec::new();

    // Capacità: quante serie entrano nel tempo; se mancano, si scalano i bersagli (mai sotto un minimo).
    let per_set = 1.0 + avg_rest(&p.goal) / 60.0;
    let minutes_of = |di: usize| p.minutes_by_day.get(di).copied().unwrap_or(p.minutes);
    let cap: f64 = (0..days.len()).map(|di| ((minutes_of(di) - 5) as f64 / per_set).floor()).sum();
    let mut target = weekly_targets(p);
    let asked: f64 = target.values().sum::<f64>() * 0.85;
    let scale = (cap / asked).min(1.0);
    let raw_target = target.clone();
    if scale < 1.0 {
        for (m, t) in target.iter_mut() {
            let floor = if p.priority.contains(m) { 4.0 } else { 3.0 };
            *t = (*t * scale).round().max(floor);
        }
        warnings.push(format!("Il tempo ({} min × {} sedute) non basta per il volume pieno: serie settimanali ridotte al {}.", p.minutes, p.sessions, format!("{:.0}%", scale * 100.0)));
    }

    // Esercizi scelti dalla persona: ognuno nel giorno adatto al suo muscolo che ne ha di meno.
    let mut chosen: Vec<Vec<Ex>> = days.iter().map(|_| Vec::new()).collect();
    for id in &p.include {
        let Some(ex) = ctx.cat.iter().find(|e| e.id == *id) else { continue };
        if chosen.iter().flatten().any(|e| e.id == ex.id) { continue; }
        let fits: Vec<usize> = (0..days.len()).filter(|d| days[*d].1.contains(&ex.muscle.as_str())).collect();
        let pool = if fits.is_empty() { (0..days.len()).collect() } else { fits };
        if let Some(d) = pool.into_iter().min_by_key(|d| chosen[*d].len()) { chosen[d].push(ex.clone()); }
    }

    let mut week = Week::default();
    let mut out_days: Vec<Value> = Vec::new();
    let mut no_ex: Vec<String> = Vec::new();
    let mut led: HashMap<&'static str, u32> = HashMap::new();
    let mut leads: Vec<Option<i64>> = Vec::new();
    if p.tune.strength.as_deref() == Some("barbell") && !ctx.cat.iter().any(|e| e.equipment == "Bilanciere" && stage_of(e.pattern) == 0 && ctx.usable(e)) {
        warnings.push(if ctx.cat.iter().any(|e| e.equipment == "Manubri" && stage_of(e.pattern) == 0 && ctx.usable(e)) {
            "Con gli attrezzi scelti non c'è un bilanciere: le sedute si aprono con i manubri, dove ci sono esercizi adatti."
        } else { "Con gli attrezzi scelti non ci sono né bilanciere né manubri: gli esercizi principali usano ciò che c'è." }.into());
    }
    // Se fra gli esercizi scelti dalla persona c'è già un fondamentale con il bilanciere, apre quello.
    let own: Vec<Option<(i64, &'static str)>> = chosen.iter().map(|l| p.tune.strength.as_deref().filter(|s| *s != "machines").and_then(|_| l.iter().find(|e| e.equipment == "Bilanciere" && stage_of(e.pattern) == 0)).map(|e| (e.id, move_of(e.pattern)))).collect();
    let day_muscles: Vec<Vec<&str>> = days.iter().map(|d| d.1.clone()).collect();
    let plan = openings(ctx, &day_muscles, &own.iter().map(|o| o.map(|x| x.1)).collect::<Vec<_>>());
    // Con due sedute aprono squat e panca: lo stacco, o una sua variante, sta dentro la seconda, se il tempo basta.
    let inner = if days.len() == 2 && p.tune.strength.as_deref() == Some("barbell") && !plan.contains(&Some("hinge")) && !own.iter().flatten().any(|o| o.1 == "hinge") { Some(1) } else { None };
    for (di, (dname, muscles)) in days.iter().enumerate() {
        let mut order: Vec<&str> = muscles.clone();
        order.sort_by_key(|m| (!p.priority.iter().any(|x| x == m), ORDER.iter().position(|o| o == m).unwrap_or(99)));
        let mut picks: Vec<Pick> = Vec::new();
        let mut day_ids: HashSet<i64> = HashSet::new();
        let mut day_pat: Vec<(String, &'static str)> = Vec::new();
        let mut day_eff: HashMap<String, f64> = week.eff.clone();
        for ex in &chosen[di] {
            let sc = scores(ex, &ex.muscle);
            let q = quality(&sc.s, &p.goal, &p.level);
            let sets = p.tune.sets.map_or(3, |s| s.1);
            for (mm, c) in credits(ex, &ex.muscle) { *day_eff.entry(mm).or_default() += c * sets as f64; }
            day_ids.insert(ex.id);
            day_pat.push((ex.muscle.clone(), ex.pattern));
            picks.push(Pick { ex: ex.clone(), slot: ex.muscle.clone(), sets, quality: q, why: "L'hai scelto tu.".into(), lengthened: sc.s[0] >= 4.0, sc_proof: sc.proof, sc_source: sc.source });
        }
        let own = own[di];
        let mut lead = if own.is_some() { None } else { lead_for(ctx, &order, &led, plan[di]).filter(|l| !day_ids.contains(&l.ex.id)) };
        let mut inside = if inner == Some(di) { lead_for(ctx, &order, &led, Some("hinge")).filter(|l| !day_ids.contains(&l.ex.id)) } else { None };
        let lead_id = own.map(|o| o.0).or(lead.as_ref().map(|l| l.ex.id));
        leads.push(lead_id);
        if let Some(mv) = own.map(|o| o.1).or(lead.as_ref().map(|l| move_of(l.ex.pattern))) { *led.entry(mv).or_default() += 1; }
        // Il muscolo dell'esercizio che apre si riempie per primo: così il volume degli altri ne tiene conto.
        if let Some(l) = &lead { let s = l.slot.clone(); order.sort_by_key(|m| *m != s); }
        for m in &order {
            let occ = days[di..].iter().filter(|(_, ms)| ms.contains(m)).count().max(1) as f64;
            let need = (target[*m] - day_eff.get(*m).copied().unwrap_or(0.0)).max(0.0);
            let mut day_sets = (need / occ).round() as i64;
            if day_sets < 2 && need >= 1.5 { day_sets = 2; }
            // Un giorno dedicato a uno o due muscoli regge più serie.
            let focused = muscles.len() <= 2;
            let day_sets = day_sets.min(if focused { 12 } else { 8 });
            let opens = lead.as_ref().is_some_and(|l| l.slot == **m);
            let day_sets = if opens { day_sets.max(3) } else { day_sets };
            if day_sets < 2 { continue; }
            // Muscolo senza esercizi accessori per scelta: non è una mancanza di attrezzi.
            if p.tune.accessory_muscles.as_ref().is_some_and(|l| !l.iter().any(|x| x == m)) && needs(m).iter().all(|x| stage_of(x) == 2) { continue; }
            let n_ex = match p.tune.sets {
                Some((_, hi)) => ((day_sets + hi - 1) / hi).clamp(1, 4),
                None if focused => (day_sets + 3) / 4,
                None => if day_sets <= 4 { 1 } else { 2 },
            };
            for k in 0..n_ex as usize {
                let first = if k == 0 && opens { lead.take() } else if inside.as_ref().is_some_and(|l| l.slot == **m) { inside.take() } else { None };
                let Some(mut pk) = first.or_else(|| pick_for(ctx, &week, m, &day_ids, &day_pat, k)) else {
                    if k == 0 && !no_ex.contains(&m.to_string()) { no_ex.push(m.to_string()); }
                    break;
                };
                pk.sets = day_sets / n_ex + ((k as i64) < day_sets % n_ex) as i64;
                if let Some((lo, hi)) = p.tune.sets { pk.sets = pk.sets.clamp(lo, hi); }
                for (mm, c) in credits(&pk.ex, m) { *day_eff.entry(mm).or_default() += c * pk.sets as f64; }
                day_ids.insert(pk.ex.id);
                day_pat.push((m.to_string(), pk.ex.pattern));
                picks.push(pk);
            }
        }
        // Seduta rimasta vuota (bersagli già coperti dagli indiretti): almeno due serie per i primi muscoli del giorno.
        if picks.is_empty() {
            for m in order.iter().take(3) {
                if let Some(mut pk) = pick_for(ctx, &week, m, &day_ids, &day_pat, 0) {
                    pk.sets = 2;
                    for (mm, c) in credits(&pk.ex, m) { *day_eff.entry(mm).or_default() += c * pk.sets as f64; }
                    day_ids.insert(pk.ex.id);
                    day_pat.push((m.to_string(), pk.ex.pattern));
                    picks.push(pk);
                }
            }
        }
        // Ordine: multiarticolari, poi il resto; i muscoli da curare di più per primi.
        picks.sort_by_key(|pk| (Some(pk.ex.id) != lead_id, stage_of(pk.ex.pattern), !p.priority.contains(&pk.slot), (-pk.quality) as i64));
        let first_of_stage0 = picks.iter().position(|pk| stage_of(pk.ex.pattern) == 0);
        // Forza: il multiarticolare principale apre la seduta con almeno 3 serie, anche se il volume o il tempo ne darebbero 2.
        // Vale meno di «serie per esercizio», se la persona le ha scelte.
        let main_min = if goal_key(&p.goal) == "Forza" && first_of_stage0 == Some(0) { p.tune.sets.map_or(3, |s| s.1.min(3)) } else { 2 };
        if first_of_stage0 == Some(0) && picks[0].sets < main_min {
            let more = (main_min - picks[0].sets) as f64;
            picks[0].sets = main_min;
            for (mm, c) in credits(&picks[0].ex, &picks[0].slot) { *day_eff.entry(mm).or_default() += c * more; }
        }
        let main_id = picks.first().map(|pk| pk.ex.id);
        let floor = |pk: &Pick| if Some(pk.ex.id) == main_id { main_min.max(2) } else { 2 };
        let mut rx: Vec<Rx> = picks.iter().enumerate().map(|(i, pk)| {
            let mut r = prescription(p, stage_of(pk.ex.pattern), Some(i) == first_of_stage0, pk.lengthened);
            let mv = move_of(pk.ex.pattern);
            let first = !picks[..i].iter().any(|x| move_of(x.ex.pattern) == mv);
            let reps = if first { p.tune.reps.get(mv) } else { p.tune.reps_secondary.get(mv).or_else(|| p.tune.reps.get(mv)) };
            if let Some((a, b)) = reps { (r.reps_min, r.reps_max) = (*a, *b); }
            if let Some(rir) = p.tune.rir.get(mv) { r.rir = *rir; }
            r
        }).collect();
        // Durata: si tolgono serie ai muscoli già più serviti, poi gli isolamenti meno validi.
        let est = |picks: &[Pick], rx: &[Rx]| -> i64 {
            let v: Vec<Value> = picks.iter().zip(rx).map(|(pk, r)| json!({ "sets": pk.sets, "rest_s": r.rest })).collect();
            crate::program::estimate_minutes(&v)
        };
        let mut trimmed = 0;
        let limit = minutes_of(di);
        let keep = |pk: &Pick| p.include.contains(&pk.ex.id) || Some(pk.ex.id) == lead_id;
        while est(&picks, &rx) > limit && !picks.iter().all(|pk| keep(pk) && pk.sets <= floor(pk)) {
            let cand = (0..picks.len()).filter(|i| picks[*i].sets > floor(&picks[*i]))
                .max_by(|x, y| {
                    let r = |i: usize| day_eff.get(&picks[i].slot).copied().unwrap_or(0.0) / target.get(&picks[i].slot).copied().unwrap_or(1.0).max(1.0);
                    r(*x).partial_cmp(&r(*y)).unwrap_or(std::cmp::Ordering::Equal)
                });
            match cand {
                Some(i) => { picks[i].sets -= 1; trimmed += 1; }
                None => {
                    let i = (0..picks.len()).rev().filter(|i| !keep(&picks[*i])).min_by_key(|i| (stage_of(picks[*i].ex.pattern) < 2) as i32 * 1000 + picks[*i].quality as i32).unwrap();
                    picks.remove(i);
                    rx.remove(i);
                    trimmed += 1;
                }
            }
        }
        if trimmed > 0 {
            if trimmed == 1 {
                warnings.push(format!("{dname}: tolta una serie per stare nei {limit} minuti."));
            } else {
                warnings.push(format!("{dname}: tolte {trimmed} serie per stare nei {limit} minuti."));
            }
        }
        let mut exs: Vec<Value> = Vec::new();
        for (pk, r) in picks.iter().zip(&rx) {
            exs.push(ex_json(ctx, pk, r));
            *week.used.entry(pk.ex.id).or_default() += 1;
            *week.cov.entry((pk.slot.clone(), pk.ex.pattern)).or_default() += 1;
            for (mm, c) in credits(&pk.ex, &pk.slot) { *week.eff.entry(mm).or_default() += c * pk.sets as f64; }
        }
        let total: i64 = picks.iter().map(|x| x.sets).sum();
        let minutes_est = crate::program::estimate_minutes(&exs);
        out_days.push(json!({ "name": dname, "exercises": exs, "total_sets": total, "estimated_min": minutes_est }));
    }
    // Vale per ogni scheda di forza: anche con le macchine, dove nessun bilanciere apre la seduta, una non deve restare con due o tre esercizi.
    if matches!(goal_key(&p.goal), "Forza" | "Entrambi") {
        let limits: Vec<i64> = (0..days.len()).map(minutes_of).collect();
        even_out(ctx, &day_muscles, &limits, &leads, &mut out_days);
    }
    for m in no_ex {
        warnings.push(format!("Nessun esercizio per «{m}» con l'attrezzatura scelta."));
    }
    if out_days.iter().all(|d| d["exercises"].as_array().is_none_or(|v| v.is_empty())) {
        return Err(CoreError::new("empty_catalog", "Non ci sono esercizi per l'attrezzatura scelta: controlla «La mia palestra»."));
    }
    let volume: Vec<Value> = MUSCLES.iter().map(|m| {
        let got = week.eff.get(*m).copied().unwrap_or(0.0);
        let t = target[*m];
        json!({ "muscle": m, "target": t, "wanted": raw_target[*m], "delivered": (got * 10.0).round() / 10.0,
                "status": if got + 1.0 < t * 0.8 { "sotto" } else if got > t * 1.35 + 1.0 { "sopra" } else { "ok" } })
    }).collect();
    Ok(json!({
        "name": if p.sessions == 1 { format!("Scheda {} · una seduta", goal_label(&p.goal)) } else { format!("Scheda {} · {} sedute", goal_label(&p.goal), p.sessions) }, "goal": p.goal, "days_per_week": p.sessions, "minutes": p.minutes,
        "days": out_days, "warnings": warnings, "rep_scheme": p.scheme, "deload": p.deload,
        "cycles": p.plan.cycles, "deload_at": if p.plan.deload_first { "first" } else { "last" }, "rir_weeks": p.plan.rir_weeks, "rir_sets": p.plan.rir_sets,
        "applied": applied(p),
        "smart": { "version": VERSION, "seed": p.seed, "block": p.block, "variation": p.variation, "experience": p.level, "volume": volume,
                   "note": "Valutazione di WellCraft: criteri, pesi e fonti in smart_ranking_it.txt. Fitness, non medicina." },
    }))
}

/// Che cosa ha considerato il calcolo, in frasi brevi.
fn applied(p: &Params) -> Vec<String> {
    let mut out = vec![format!("Obiettivo: {}.", goal_label(&p.goal)), if p.sessions == 1 { "Una seduta a settimana.".into() } else { format!("{} sedute a settimana.", p.sessions) }];
    out.push(if p.minutes_by_day.is_empty() { format!("Circa {} minuti per seduta.", p.minutes) } else { "Un tempo diverso per ogni seduta.".into() });
    if !p.priority.is_empty() { out.push(format!("Più spazio a: {}.", p.priority.join(", ").to_lowercase())); }
    if !p.less.is_empty() { out.push(format!("Meno spazio a: {}.", p.less.join(", ").to_lowercase())); }
    if !p.include.is_empty() { out.push(if p.include.len() == 1 { "Un esercizio scelto da te.".into() } else { format!("{} esercizi scelti da te.", p.include.len()) }); }
    match p.tune.strength.as_deref() {
        Some("barbell") => out.push("Forza con bilanciere e pesi liberi.".into()),
        Some("machines") => out.push("Forza soprattutto con le macchine.".into()),
        Some(_) => out.push("Un esercizio con il bilanciere in apertura, dove si può.".into()),
        None => {}
    }
    if !p.tune.equipment.is_empty() || !p.tune.accessories.is_empty() { out.push("Macchine o pesi liberi come hai chiesto.".into()); }
    if p.tune.balance.values().any(|v| *v != 50.0) { out.push("Le proporzioni che hai scelto.".into()); }
    if p.tune.sets.is_some() { out.push("Il numero di serie per esercizio che hai scelto.".into()); }
    if !p.tune.reps.is_empty() || !p.tune.reps_secondary.is_empty() { out.push("Le ripetizioni che hai scelto.".into()); }
    if !p.tune.rir.is_empty() { out.push("La riserva che hai scelto.".into()); }
    if p.plan.periodized() { out.push(format!("Un andamento su {} settimane.", p.plan.cycles)); }
    out
}

// ---------------------------------------------------------------------------------------------
// Rotazione
// ---------------------------------------------------------------------------------------------

pub fn rotate(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let id = match opt_i(a, "id") {
        Some(i) => i,
        None => conn.query_row("SELECT id FROM programs WHERE active = 1 ORDER BY id DESC LIMIT 1", [], |r| r.get(0))
            .map_err(|_| CoreError::new("no_program", "Non c'è una scheda attiva da ruotare: indica `id`."))?,
    };
    let prog = dispatch(conn, "training.programs.get", &json!({ "id": id }))?;
    let mut args = a.clone();
    if args["goal"].is_null() { args["goal"] = prog["goal"].clone(); }
    if args["rep_scheme"].is_null() && prog["rep_scheme"].is_string() { args["rep_scheme"] = prog["rep_scheme"].clone(); }
    let p = Params::from(&args)?;
    let cat = load_catalog(conn)?;
    let hist = load_history(conn)?;
    let allowed = allowed_equipment(conn, &p)?;
    let by_id: HashMap<i64, &Ex> = cat.iter().map(|e| (e.id, e)).collect();
    let in_program: HashSet<i64> = prog["days"].as_array().into_iter().flatten().flat_map(|d| d["exercises"].as_array().into_iter().flatten()).filter_map(|e| e["exercise_id"].as_i64()).collect();
    let ctx = Ctx { p: &p, cat: &cat, hist: &hist, allowed, previous: in_program.clone() };
    let frac = match p.variation.as_str() { "low" => 0.25, "high" => 0.75, _ => 0.5 };

    // Voci: (giorno, posizione, esercizio, protezione o punteggio di «stanchezza»)
    struct Item { day: usize, pos: usize, ex: Ex, stale: f64, protected: Option<String> }
    let mut items: Vec<Item> = Vec::new();
    let days = prog["days"].as_array().cloned().unwrap_or_default();
    for (di, d) in days.iter().enumerate() {
        let exs = d["exercises"].as_array().cloned().unwrap_or_default();
        for (pi, e) in exs.iter().enumerate() {
            let Some(ex) = e["exercise_id"].as_i64().and_then(|i| by_id.get(&i)).map(|x| (*x).clone()) else { continue };
            let h = hist.get(&ex.id);
            let (sessions, trend) = h.map(|h| (h.sessions, h.trend)).unwrap_or((0, Trend::Unknown));
            let ss = e["superset"].as_str().is_some();
            let protected = if p.prefer.contains(&ex.id) { Some("è tra i tuoi preferiti".to_string()) }
                else if ss { Some("è in una superserie: si cambia a mano".to_string()) }
                else if sessions < 3 { Some(format!("fatta {sessions} volte: troppo presto per cambiarla")) }
                else if trend == Trend::Up { Some(format!("stai progredendo ({:+.0}%)", h.map(|h| h.change_pct).unwrap_or(0.0))) }
                else { None };
            let q = quality(&scores(&ex, &ex.muscle).s, &p.goal, &p.level);
            let stale = (sessions.min(12) as f64) * 2.0 + (100.0 - q) / 5.0
                + if matches!(trend, Trend::Flat | Trend::Down) { 30.0 } else { 0.0 }
                + h.map(|h| h.skip_rate * 20.0).unwrap_or(0.0) + jitter(&p, ex.id, 7) * 3.0;
            items.push(Item { day: di, pos: pi, ex, stale, protected });
        }
    }
    let eligible = items.iter().filter(|i| i.protected.is_none()).count();
    let want = if frac > 0.0 && eligible > 0 { ((frac * eligible as f64).round() as usize).clamp(1, eligible) } else { 0 };
    let mut order: Vec<usize> = (0..items.len()).filter(|i| items[*i].protected.is_none()).collect();
    order.sort_by(|x, y| items[*y].stale.partial_cmp(&items[*x].stale).unwrap_or(std::cmp::Ordering::Equal));

    let mut taken = in_program.clone();
    let mut replaced: HashMap<(usize, usize), (Ex, f64, String)> = HashMap::new();
    let mut kept_reason: HashMap<(usize, usize), String> = HashMap::new();
    for i in order {
        let it = &items[i];
        if replaced.len() >= want { break; }
        let old_q = quality(&scores(&it.ex, &it.ex.muscle).s, &p.goal, &p.level);
        let mut best: Option<(f64, Ex, f64)> = None;
        for c in ctx.pool(&it.ex.muscle) {
            if taken.contains(&c.id) || c.id == it.ex.id || stage_of(c.pattern) != stage_of(it.ex.pattern) { continue; }
            let (mut total, q, _sc, _n) = ctx.rate(c, &it.ex.muscle);
            if q < old_q - 8.0 { continue; }
            total += if c.pattern == it.ex.pattern { 20.0 } else { 6.0 };
            total += jitter(&p, c.id, 11) * 2.0;
            if hist.get(&c.id).is_some_and(|h| h.recent > 0) { total -= 12.0; }
            if best.as_ref().is_none_or(|b| total > b.0) { best = Some((total, c.clone(), q)); }
        }
        match best {
            Some((_, c, q)) => {
                let why = format!("{} → {}: {}{} {:.0}/100 contro {:.0}; {}.", it.ex.name, c.name,
                    if c.pattern == it.ex.pattern { "stessa " } else { "" }, pattern_label(c.pattern), q, old_q,
                    match hist.get(&it.ex.id) {
                        Some(h) if matches!(h.trend, Trend::Flat | Trend::Down) => format!("la vecchia non migliora da {} sedute", h.sessions),
                        Some(h) => format!("la vecchia è stata fatta {} volte", h.sessions),
                        None => "per variare".to_string(),
                    });
                taken.insert(c.id);
                replaced.insert((it.day, it.pos), (c, q, why));
            }
            None => { kept_reason.insert((it.day, it.pos), "nessun equivalente migliore con gli attrezzi disponibili".into()); }
        }
    }

    // Costruzione di bozza e documento
    let (mut changes, mut kept, mut doc_days, mut draft_days) = (Vec::new(), Vec::new(), Vec::new(), Vec::new());
    for (di, d) in days.iter().enumerate() {
        if d["kind"] == "rest" {
            doc_days.push(json!({ "id": d["id"], "name": d["name"], "kind": "rest" }));
            draft_days.push(json!({ "name": d["name"], "kind": "rest", "exercises": [] }));
            continue;
        }
        let (mut dex, mut ddoc) = (Vec::new(), Vec::new());
        for (pi, e) in d["exercises"].as_array().cloned().unwrap_or_default().iter().enumerate() {
            let mut cur = e.clone();
            let mut doc = json!({ "exercise_id": e["exercise_id"], "sets": e["sets"], "reps_min": e["reps_min"], "reps_max": e["reps_max"], "rir": e["rir"], "rest_s": e["rest_s"] });
            if let Some(s) = e["superset"].as_str() { doc["superset"] = json!(s); }
            for k in ["weeks", "set_list", "note"] { if !e[k].is_null() { doc[k] = e[k].clone(); } }
            if let Some((c, q, why)) = replaced.get(&(di, pi)) {
                cur["exercise_id"] = json!(c.id);
                cur["name"] = json!(c.name);
                cur["short"] = json!(c.short);
                cur["load_kg"] = hist.get(&c.id).and_then(|h| h.last_load).map(|x| json!(x)).unwrap_or(Value::Null);
                cur["score"] = json!(q.round() as i64);
                cur["why"] = json!(why);
                doc["exercise_id"] = json!(c.id);
                doc["load_kg"] = cur["load_kg"].clone();
                // La nota descriveva l'esercizio di prima.
                cur["note"] = Value::Null;
                doc["note"] = Value::Null;
                changes.push(json!({ "day": d["name"], "position": pi + 1, "from": { "id": e["exercise_id"], "name": e["name"] }, "to": { "id": c.id, "name": c.name, "score": q.round() as i64 }, "reason": why }));
            } else {
                let reason = items.iter().find(|i| i.day == di && i.pos == pi)
                    .and_then(|i| i.protected.clone().or_else(|| kept_reason.get(&(di, pi)).cloned()))
                    .or_else(|| kept_reason.get(&(di, pi)).cloned())
                    .unwrap_or_else(|| "resta per tenere la parte della scheda che non cambia".into());
                cur["why"] = json!(format!("Resta: {reason}."));
                kept.push(json!({ "day": d["name"], "position": pi + 1, "name": e["name"], "reason": reason }));
            }
            dex.push(cur);
            ddoc.push(doc);
        }
        let total: i64 = dex.iter().map(|x| x["sets"].as_i64().unwrap_or(0)).sum();
        draft_days.push(json!({ "name": d["name"], "exercises": dex, "total_sets": total, "estimated_min": crate::program::estimate_minutes(&dex) }));
        doc_days.push(json!({ "id": d["id"], "name": d["name"], "kind": "training", "exercises": ddoc }));
    }
    let n_rep = changes.len();
    let total_ex = items.len();
    Ok(json!({
        "program_id": id, "name": prog["name"], "variation": p.variation, "seed": p.seed, "block": p.block,
        "stats": { "exercises": total_ex, "replaced": n_rep, "kept": total_ex - n_rep, "protected": items.iter().filter(|i| i.protected.is_some()).count(), "ratio": if total_ex > 0 { n_rep as f64 / total_ex as f64 } else { 0.0 } },
        "changes": changes, "kept": kept,
        "draft": { "name": prog["name"], "goal": prog["goal"], "days_per_week": prog["days_per_week"], "minutes": prog["minutes"], "days": draft_days, "rep_scheme": prog["rep_scheme"], "deload": prog["deload"] == 1,
                   "cycles": prog["cycles"], "deload_at": prog["deload_at"], "rir_weeks": prog["rir_weeks"], "rir_sets": prog["rir_sets"] },
        "document": { "format": "wellcraft-program", "version": 2, "id": id, "name": prog["name"], "goal": prog["goal"], "days_per_week": prog["days_per_week"],
                      "minutes": prog["minutes"], "rep_scheme": prog["rep_scheme"], "deload": prog["deload"] == 1, "days": doc_days },
        "apply": "Mostra changes alla persona; poi training.programs.apply con document (dry_run: true, poi false). I carichi dei nuovi esercizi restano vuoti finché non ci sono dati.",
    }))
}

// ---------------------------------------------------------------------------------------------
// Graduatoria
// ---------------------------------------------------------------------------------------------

pub fn rank(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let muscle = opt_s(a, "muscle").ok_or_else(|| CoreError::arg("muscle"))?;
    if !MUSCLES.contains(&muscle.as_str()) {
        return Err(CoreError::arg("muscle"));
    }
    let p = Params::from(a)?;
    let cat = load_catalog(conn)?;
    let hist = HashMap::new();
    let allowed = allowed_equipment(conn, &p)?;
    let ctx = Ctx { p: &p, cat: &cat, hist: &hist, allowed, previous: HashSet::new() };
    let mut list: Vec<(f64, &Ex, Scores)> = ctx.pool(&muscle).into_iter().map(|e| { let sc = scores(e, &muscle); (quality(&sc.s, &p.goal, &p.level), e, sc) }).collect();
    list.sort_by(|x, y| y.0.partial_cmp(&x.0).unwrap_or(std::cmp::Ordering::Equal).then(x.1.id.cmp(&y.1.id)));
    let limit = opt_i(a, "limit").unwrap_or(30).clamp(1, 500) as usize;
    let items: Vec<Value> = list.iter().take(limit).enumerate().map(|(i, (q, e, sc))| {
        let crit: serde_json::Map<String, Value> = CRITERIA.iter().zip(sc.s).map(|(k, v)| (k.to_string(), json!(v))).collect();
        json!({ "rank": i + 1, "exercise_id": e.id, "name": e.name, "equipment": e.equipment, "pattern": e.pattern, "score": q.round() as i64,
                "criteria": crit, "proof": sc.proof, "source": sc.source, "reason": sc.reason, "rated_by_hand": sc.explicit })
    }).collect();
    let mut out = json!({ "muscle": muscle, "goal": p.goal, "experience": p.level, "count": list.len(), "ranking": items,
                          "note": "Valutazione di WellCraft, non una verità clinica. Più alto = meglio per questo muscolo." });
    if a["with_sources"].as_bool().unwrap_or(false) {
        let r = ranking();
        out["criteria"] = json!(r.criteria.iter().map(|c| json!({ "key": c.0, "name": c.1, "description": c.2 })).collect::<Vec<_>>());
        out["sources"] = json!(r.sources.iter().map(|s| json!({ "id": s.0, "reference": s.1 })).collect::<Vec<_>>());
    }
    Ok(out)
}

#[cfg(test)]
mod tests;
