//! Allenamento C: stretching (catalogo di posizioni, routine pronte, modifica, costanza) e timer (motore a segmenti, preferiti).
//! Raggiunto da `training.<comando>` quando training.rs e training_a.rs non lo conoscono.
//!
//! Comandi (argomenti → risultato):
//! - `stretch.positions {zone?}` → catalogo delle posizioni, scritto da noi: `{key, name, zone, seconds, sides, how, figure}`.
//! - `stretch.library` → routine pronte, scritte da noi: `{key, name, category, summary, items:[{key, name, zone, seconds, sides, how, figure}], total_s}`.
//! - `stretch.update {id, name, items}`: modifica una routine propria (le routine di serie non si toccano).
//! - `stretch.consistency {date}` → giorni con stretching negli ultimi 28 giorni, serie in corso, serie più lunga, ultime 8 settimane.
//!   Solo conteggio: nessun obiettivo e nessun giudizio.
//! - `timer.build {mode, ...}` → `{segments, total_s}`: la sequenza di un timer. Modi: `fortime {cap_s?}`, `amrap {duration_s}`,
//!   `emom {interval_s, rounds}`, `tabata`/`custom {work_s, rest_s, rounds}`, `mixed {blocks:[{label, seconds, kind, repeat?}], rounds?}`.
//!   Per tutti `countdown_s` (conto alla rovescia iniziale, 10 di base, 0 per toglierlo).
//! - `timer.at {segments, elapsed_s}` → dove si è arrivati: segmento, secondi rimasti, giro, prossimo segmento, `finished`.
//! - `timer.library` → timer pronti, scritti da noi.
//! - `timer.presets` → timer salvati (preferiti per primi) con `config` sempre compilata.
//! - `timer.preset.save {id?, name, mode, config, favorite?}`; `timer.preset.favorite {id, favorite}`.

use crate::store::{i, opt_i, opt_s, rows, s};
use crate::{Area, CoreError, CoreResult};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::BTreeSet;

pub const AREA: Area = Area {
    name: "training_c",
    migrations: &[r#"
ALTER TABLE timer_presets ADD COLUMN config TEXT;
ALTER TABLE timer_presets ADD COLUMN favorite INTEGER NOT NULL DEFAULT 0;
"#],
    tables: &[],
    handle: |_, _, _| Err(CoreError::new("unknown_command", "Area interna")),
    summary: |_, _| Ok(json!({})),
    seed_demo: |_| Ok(()),
};

// ---------------------------------------------------------------------------------------------------------------------
// Stretching: posizioni e routine, scritte da noi. Campi: chiave, nome, zona, secondi, lati, come si fa, figura.

type Pos = (&'static str, &'static str, &'static str, i64, i64, &'static str, &'static str);

const POSITIONS: &[Pos] = &[
    ("neck_side", "Collo laterale", "collo", 20, 2, "Inclina l'orecchio verso la spalla, senza alzare la spalla opposta.", "neck"),
    ("neck_fwd", "Collo in avanti", "collo", 20, 1, "Porta il mento verso il petto e lascia pesare la testa.", "neck"),
    ("neck_turn", "Collo in rotazione", "collo", 20, 2, "Ruota la testa verso una spalla e guarda oltre, a mento basso.", "neck"),
    ("overhead", "Allungamento in alto", "spalle", 20, 1, "Intreccia le mani e spingi i palmi verso il soffitto.", "reach"),
    ("cross_arm", "Spalle incrociate", "spalle", 30, 2, "Porta un braccio teso davanti al petto e tienilo con l'altra mano.", "armacross"),
    ("arm_back", "Spalle a braccio teso", "spalle", 30, 2, "Braccio teso dietro il corpo, palmo verso il basso, ruota piano il busto dall'altra parte.", "armacross"),
    ("tricep", "Tricipiti sopra la testa", "braccia", 30, 2, "Piega un gomito dietro la testa e spingilo piano con l'altra mano.", "tricep"),
    ("wrist", "Polsi e avambracci", "braccia", 30, 2, "Braccio teso, palmo verso l'alto: con l'altra mano tira piano le dita verso di te.", "armacross"),
    ("wrist_floor", "Polsi a quattro zampe", "braccia", 30, 1, "A quattro zampe, dita verso le ginocchia, sposta piano il peso indietro.", "quadruped"),
    ("chest_wall", "Pettorali al muro", "petto", 30, 2, "Appoggia avambraccio e mano al muro, ruota il busto dalla parte opposta.", "wall"),
    ("chest_open", "Petto aperto", "petto", 30, 1, "Intreccia le mani dietro la schiena, apri il petto e abbassa le spalle.", "stand"),
    ("catcow", "Gatto e mucca", "schiena", 40, 1, "A quattro zampe, alterna schiena tonda e schiena concava respirando piano.", "quadruped"),
    ("child", "Posizione del bambino", "schiena", 40, 1, "Siediti sui talloni e allunga le braccia in avanti sul pavimento.", "child"),
    ("lat_kneel", "Dorsali in ginocchio", "schiena", 45, 1, "In ginocchio, mani su un divano o una panca: lascia scendere il petto.", "child"),
    ("supine_twist", "Torsione da sdraiati", "schiena", 30, 2, "Sdraiato, porta un ginocchio di lato e tieni le spalle a terra.", "lying"),
    ("side_bend", "Inclinazione laterale", "schiena", 25, 2, "In piedi, un braccio sopra la testa, inclinati di lato senza ruotare.", "sidebend"),
    ("fold", "Piegamento in avanti", "schiena", 40, 1, "In piedi, lascia pendere busto e braccia con le ginocchia morbide.", "fold"),
    ("knees_chest", "Ginocchia al petto", "schiena", 30, 1, "Sdraiato, abbraccia le ginocchia e tienile vicine al petto.", "lyingknee"),
    ("sphinx", "Sfinge", "schiena", 30, 1, "A pancia in giù, appoggiati sugli avambracci e solleva il petto.", "prone"),
    ("seated_twist", "Torsione da seduti", "schiena", 25, 2, "Seduto, una gamba incrociata sull'altra: ruota il busto verso il ginocchio alto.", "seated"),
    ("bridge", "Ponte leggero", "schiena", 30, 1, "Sdraiato, piedi a terra: solleva piano il bacino e respira.", "lyingknee"),
    ("hip_flexor", "Fianco in affondo", "fianchi", 40, 2, "Un ginocchio a terra: spingi il bacino in avanti senza inarcare la schiena.", "lunge"),
    ("pigeon", "Piccione", "fianchi", 45, 2, "Gamba piegata davanti, l'altra distesa dietro: abbassa il busto.", "seated"),
    ("fig4", "Quattro da sdraiati", "fianchi", 40, 2, "Sdraiato, caviglia sul ginocchio opposto: tira la coscia verso di te.", "lyingknee"),
    ("seat_fig4", "Gluteo da seduti", "fianchi", 30, 2, "Seduto, caviglia sul ginocchio opposto: inclina il busto in avanti a schiena lunga.", "seated"),
    ("butterfly", "Farfalla", "fianchi", 40, 1, "Seduto, piante dei piedi unite: lascia cadere le ginocchia ai lati.", "seated"),
    ("ninety", "Anche a 90 gradi", "fianchi", 40, 2, "Seduto con le gambe piegate a 90 gradi da un lato: inclinati sulla gamba davanti.", "seated"),
    ("deep_squat", "Squat profondo", "fianchi", 40, 1, "Accovacciato con i talloni a terra, gomiti dentro le ginocchia.", "squat"),
    ("quad", "Quadricipite in piedi", "gambe", 30, 2, "In piedi su un piede, tieni il collo dell'altro dietro e porta il tallone al gluteo.", "quad"),
    ("hamstring", "Femorali da seduti", "gambe", 40, 2, "Seduto, una gamba tesa davanti: scendi con il busto a schiena dritta.", "seated"),
    ("ham_stand", "Femorali in piedi", "gambe", 30, 2, "Tallone su un gradino basso, gamba tesa: inclinati avanti con la schiena dritta.", "fold"),
    ("lying_ham", "Femorali da sdraiati", "gambe", 40, 2, "Sdraiato, una gamba verso il soffitto: tienila dietro la coscia.", "lyingknee"),
    ("adductor", "Adduttori a gambe larghe", "gambe", 40, 1, "Gambe larghe, scendi con il busto dritto e le mani avanti.", "seated"),
    ("calf", "Polpacci al muro", "polpacci", 30, 2, "Mani al muro, un piede indietro con il tallone a terra: spingi avanti.", "wall"),
    ("soleus", "Polpaccio basso", "polpacci", 30, 2, "Come il polpaccio al muro, ma con il ginocchio piegato.", "wall"),
    ("foot", "Piante dei piedi", "piedi", 30, 2, "In ginocchio, dita dei piedi a terra: siediti piano sui talloni.", "child"),
];

/// Routine pronte: (chiave, nome, categoria, descrizione, posizioni).
type Ready = (&'static str, &'static str, &'static str, &'static str, &'static [&'static str]);

const READY: &[Ready] = &[
    ("risveglio", "Risveglio", "Giornata", "Per sciogliere schiena e fianchi appena alzati.",
     &["neck_side", "overhead", "catcow", "child", "side_bend", "fold", "hip_flexor"]),
    ("scrivania", "Alla scrivania", "Giornata", "Collo, spalle e polsi dopo molte ore seduti.",
     &["neck_side", "neck_fwd", "cross_arm", "tricep", "chest_open", "wrist", "seated_twist"]),
    ("sera", "Prima di dormire", "Giornata", "Posizioni a terra, lente, per chiudere la giornata.",
     &["child", "supine_twist", "knees_chest", "fig4", "butterfly", "bridge"]),
    ("dopo_corsa", "Dopo la corsa", "Dopo l'allenamento", "Gambe e fianchi dopo una corsa.",
     &["quad", "ham_stand", "calf", "soleus", "hip_flexor", "fig4", "foot"]),
    ("dopo_spinta", "Dopo la spinta", "Dopo l'allenamento", "Spalle, petto e braccia dopo una seduta di spinta.",
     &["neck_side", "cross_arm", "chest_wall", "tricep", "arm_back", "lat_kneel"]),
    ("dopo_gambe", "Dopo le gambe", "Dopo l'allenamento", "Cosce, gluteo e polpacci dopo una seduta di gambe.",
     &["quad", "lying_ham", "adductor", "hip_flexor", "fig4", "calf", "deep_squat"]),
    ("schiena", "Schiena sciolta", "Zone", "Mobilità della colonna in tutte le direzioni.",
     &["catcow", "child", "supine_twist", "knees_chest", "sphinx", "seated_twist", "fold"]),
    ("anche", "Anche e fianchi", "Zone", "Per le anche: apertura da seduti e da sdraiati.",
     &["hip_flexor", "pigeon", "fig4", "butterfly", "ninety", "deep_squat", "adductor"]),
];

fn pos_json(p: &Pos) -> Value {
    json!({ "key": p.0, "name": p.1, "zone": p.2, "seconds": p.3, "sides": p.4, "how": p.5, "figure": p.6 })
}

fn routine_total(items: &[Value]) -> i64 {
    items.iter().map(|x| x["seconds"].as_i64().unwrap_or(0) * x["sides"].as_i64().unwrap_or(1).clamp(1, 2)).sum()
}

fn library() -> Value {
    let list: Vec<Value> = READY
        .iter()
        .map(|(key, name, cat, summary, keys)| {
            let items: Vec<Value> = keys.iter().filter_map(|k| POSITIONS.iter().find(|p| p.0 == *k)).map(pos_json).collect();
            let total = routine_total(&items);
            json!({ "key": key, "name": name, "category": cat, "summary": summary, "items": items, "total_s": total })
        })
        .collect();
    json!(list)
}

fn consistency(conn: &Connection, date: &str) -> CoreResult<Value> {
    use chrono::{Datelike, Duration, NaiveDate};
    let today = NaiveDate::parse_from_str(date, "%Y-%m-%d").map_err(|_| CoreError::arg("date"))?;
    let r = rows(conn, "SELECT DISTINCT substr(started_at, 1, 10) AS d FROM workouts WHERE kind = 'stretch'", [])?;
    let days: BTreeSet<NaiveDate> = r.iter().filter_map(|x| NaiveDate::parse_from_str(x["d"].as_str()?, "%Y-%m-%d").ok()).collect();
    let in_range = |from: NaiveDate, to: NaiveDate| days.iter().filter(|d| **d >= from && **d <= to).count() as i64;
    let days_28 = in_range(today - Duration::days(27), today);
    // Serie in corso: giorni di fila fino a oggi (o fino a ieri, se oggi non è ancora fatto).
    let mut cursor = if days.contains(&today) { today } else { today - Duration::days(1) };
    let mut streak = 0;
    while days.contains(&cursor) {
        streak += 1;
        cursor -= Duration::days(1);
    }
    let (mut longest, mut run, mut prev): (i64, i64, Option<NaiveDate>) = (0, 0, None);
    for d in &days {
        run = if prev.is_some_and(|p| *d - p == Duration::days(1)) { run + 1 } else { 1 };
        longest = longest.max(run);
        prev = Some(*d);
    }
    let monday = today - Duration::days(today.weekday().num_days_from_monday() as i64);
    let weeks: Vec<Value> = (0..8)
        .rev()
        .map(|k| {
            let from = monday - Duration::days(7 * k);
            json!({ "from": from.format("%Y-%m-%d").to_string(), "days": in_range(from, from + Duration::days(6)) })
        })
        .collect();
    Ok(json!({
        "days_28": days_28, "percent": (days_28 as f64 / 28.0 * 100.0).round() as i64,
        "streak": streak, "longest": longest, "total_days": days.len(), "weeks": weeks,
    }))
}

// ---------------------------------------------------------------------------------------------------------------------
// Timer: una sequenza di segmenti. Un solo motore per For Time, AMRAP, EMOM, Tabata e misto.

fn seg(kind: &str, label: impl Into<String>, seconds: Option<i64>, round: i64, rounds: i64) -> Value {
    json!({ "kind": kind, "label": label.into(), "seconds": seconds, "round": round, "rounds": rounds })
}

fn cfg_i(c: &Value, k: &str, default: i64) -> i64 {
    c[k].as_i64().unwrap_or(default)
}

/// Sequenza di un timer. `work` = si fa, `rest` = si recupera, `countdown` = conto alla rovescia iniziale.
fn build(a: &Value) -> CoreResult<Value> {
    let mode = s(a, "mode")?;
    let cd = cfg_i(a, "countdown_s", 10).clamp(0, 60);
    let mut v: Vec<Value> = Vec::new();
    if cd > 0 {
        v.push(seg("countdown", "Pronti", Some(cd), 0, 0));
    }
    let bad = |what: &str| CoreError::new("invalid_argument", format!("Timer non valido: {what}."));
    match &*mode {
        "tabata" | "custom" => {
            let (work, rest, rounds) = (cfg_i(a, "work_s", 20), cfg_i(a, "rest_s", 0).max(0), cfg_i(a, "rounds", 1));
            if work < 1 || rounds < 1 || rounds > 200 {
                return Err(bad("lavoro e giri devono essere almeno 1"));
            }
            for r in 1..=rounds {
                v.push(seg("work", "Lavoro", Some(work), r, rounds));
                if rest > 0 && r < rounds {
                    v.push(seg("rest", "Recupero", Some(rest), r, rounds));
                }
            }
        }
        "emom" => {
            let (every, rounds) = (cfg_i(a, "interval_s", 60), cfg_i(a, "rounds", 10));
            if every < 5 || rounds < 1 || rounds > 200 {
                return Err(bad("intervallo di almeno 5 secondi e almeno 1 giro"));
            }
            for r in 1..=rounds {
                v.push(seg("work", format!("Minuto {r}"), Some(every), r, rounds));
            }
        }
        "amrap" => {
            let d = cfg_i(a, "duration_s", 600);
            if d < 10 {
                return Err(bad("durata di almeno 10 secondi"));
            }
            v.push(seg("work", "Più giri possibili", Some(d), 1, 1));
        }
        "fortime" => {
            let cap = opt_i(a, "cap_s").filter(|c| *c > 0);
            v.push(seg("work", "Per tempo", cap, 1, 1));
        }
        "mixed" => {
            let blocks = a["blocks"].as_array().filter(|b| !b.is_empty()).ok_or_else(|| bad("serve almeno un blocco"))?;
            let rounds = cfg_i(a, "rounds", 1).clamp(1, 50);
            for r in 1..=rounds {
                for b in blocks {
                    let secs = b["seconds"].as_i64().unwrap_or(0);
                    if secs < 1 {
                        return Err(bad("ogni blocco dura almeno 1 secondo"));
                    }
                    let kind = if b["kind"].as_str() == Some("rest") { "rest" } else { "work" };
                    let label = b["label"].as_str().unwrap_or(if kind == "rest" { "Recupero" } else { "Lavoro" }).to_string();
                    for _ in 0..b["repeat"].as_i64().unwrap_or(1).clamp(1, 100) {
                        if v.len() >= 5000 {
                            return Err(bad("troppi blocchi"));
                        }
                        v.push(seg(kind, label.clone(), Some(secs), r, rounds));
                    }
                }
            }
        }
        _ => return Err(bad("modo sconosciuto")),
    }
    let total: Option<i64> = v.iter().try_fold(0, |acc, x| x["seconds"].as_i64().map(|n| acc + n));
    Ok(json!({ "segments": v, "total_s": total }))
}

fn at(a: &Value) -> CoreResult<Value> {
    let segs = a["segments"].as_array().ok_or_else(|| CoreError::arg("segments"))?;
    let e = i(a, "elapsed_s")?.max(0);
    let total: Option<i64> = segs.iter().try_fold(0, |acc, x| x["seconds"].as_i64().map(|n| acc + n));
    let mut start = 0;
    for (idx, sg) in segs.iter().enumerate() {
        let len = sg["seconds"].as_i64();
        if len.is_none_or(|l| e < start + l) {
            let into = e - start;
            let next = segs.get(idx + 1).cloned();
            return Ok(json!({
                "finished": false, "index": idx, "count": segs.len(), "kind": sg["kind"], "label": sg["label"],
                "round": sg["round"], "rounds": sg["rounds"], "seconds": len, "into_s": into,
                "remaining_s": len.map(|l| l - into), "elapsed_s": e, "total_s": total, "next": next,
                "starts_at_s": start,
            }));
        }
        start += len.unwrap_or(0);
    }
    Ok(json!({ "finished": true, "index": segs.len(), "count": segs.len(), "remaining_s": 0, "elapsed_s": e, "total_s": total, "next": null }))
}

/// Timer pronti: (chiave, nome, modo, descrizione, configurazione).
fn timer_library() -> Value {
    json!([
        { "key": "tabata", "name": "Tabata", "mode": "tabata", "summary": "20 s di lavoro, 10 di recupero, 8 giri: 4 minuti.",
          "config": { "work_s": 20, "rest_s": 10, "rounds": 8 } },
        { "key": "emom10", "name": "EMOM 10", "mode": "emom", "summary": "Un lavoro all'inizio di ogni minuto, per 10 minuti.",
          "config": { "interval_s": 60, "rounds": 10 } },
        { "key": "emom_2", "name": "EMOM 16 a coppie", "mode": "emom", "summary": "Ogni 2 minuti un lavoro, per 8 giri.",
          "config": { "interval_s": 120, "rounds": 8 } },
        { "key": "amrap12", "name": "AMRAP 12", "mode": "amrap", "summary": "12 minuti: conta quanti giri completi riesci a fare.",
          "config": { "duration_s": 720 } },
        { "key": "amrap20", "name": "AMRAP 20", "mode": "amrap", "summary": "20 minuti, conta i giri completi.",
          "config": { "duration_s": 1200 } },
        { "key": "fortime", "name": "For Time", "mode": "fortime", "summary": "Il tempo corre finché finisci: tocca per segnare i giri.",
          "config": {} },
        { "key": "fortime15", "name": "For Time, tetto 15 minuti", "mode": "fortime", "summary": "Come For Time, ma si ferma a 15 minuti.",
          "config": { "cap_s": 900 } },
        { "key": "misto", "name": "Misto: AMRAP, riposo, EMOM", "mode": "mixed", "summary": "8 minuti di AMRAP, 2 di riposo, poi 6 minuti di EMOM.",
          "config": { "blocks": [
              { "label": "AMRAP", "seconds": 480, "kind": "work" },
              { "label": "Riposo", "seconds": 120, "kind": "rest" },
              { "label": "EMOM", "seconds": 60, "kind": "work", "repeat": 6 } ] } },
    ])
}

/// `config` di un timer salvato: se manca (timer di versioni precedenti) si ricava dalle colonne vecchie.
fn with_config(mut row: Value) -> Value {
    let parsed = row["config"].as_str().and_then(|t| serde_json::from_str::<Value>(t).ok()).filter(Value::is_object);
    let config = parsed.unwrap_or_else(|| match row["mode"].as_str() {
        Some("amrap") => json!({ "duration_s": row["work_s"] }),
        Some("emom") => json!({ "interval_s": row["work_s"], "rounds": row["rounds"] }),
        _ => json!({ "work_s": row["work_s"], "rest_s": row["rest_s"], "rounds": row["rounds"] }),
    });
    row["config"] = config;
    row
}

fn legacy_columns(mode: &str, c: &Value) -> (i64, i64, i64) {
    match mode {
        "amrap" => (cfg_i(c, "duration_s", 600), 0, 1),
        "emom" => (cfg_i(c, "interval_s", 60), 0, cfg_i(c, "rounds", 10)),
        "fortime" => (cfg_i(c, "cap_s", 0), 0, 1),
        "mixed" => (0, 0, 1),
        _ => (cfg_i(c, "work_s", 20), cfg_i(c, "rest_s", 0), cfg_i(c, "rounds", 1)),
    }
}

pub fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        "stretch.positions" => {
            let zone = opt_s(a, "zone");
            Ok(json!(POSITIONS.iter().filter(|p| zone.as_deref().is_none_or(|z| z == p.2)).map(pos_json).collect::<Vec<_>>()))
        }
        "stretch.library" => Ok(library()),
        "stretch.update" => {
            let items = a["items"].as_array().filter(|x| !x.is_empty()).ok_or_else(|| CoreError::arg("items"))?;
            let n = conn.execute("UPDATE stretch_routines SET name = ?1, items = ?2 WHERE id = ?3 AND custom = 1",
                (s(a, "name")?, json!(items).to_string(), i(a, "id")?))?;
            if n == 0 {
                return Err(CoreError::new("not_found", "La routine non esiste o è una routine di serie."));
            }
            Ok(json!({ "saved": true }))
        }
        "stretch.consistency" => consistency(conn, &s(a, "date")?),
        "timer.build" => build(a),
        "timer.at" => at(a),
        "timer.library" => Ok(timer_library()),
        "timer.presets" => {
            let list = rows(conn, "SELECT * FROM timer_presets ORDER BY favorite DESC, id", [])?;
            Ok(json!(list.into_iter().map(with_config).collect::<Vec<_>>()))
        }
        "timer.preset.save" => {
            let mode = s(a, "mode")?;
            let config = a["config"].clone();
            if !config.is_object() {
                return Err(CoreError::arg("config"));
            }
            // Si controlla che la sequenza si possa costruire prima di salvare.
            let mut probe = config.clone();
            probe["mode"] = json!(mode);
            build(&probe)?;
            let (w, r, n) = legacy_columns(&mode, &config);
            let fav = opt_i(a, "favorite").unwrap_or(0).clamp(0, 1);
            if let Some(id) = opt_i(a, "id") {
                let n = conn.execute("UPDATE timer_presets SET name = ?1, mode = ?2, work_s = ?3, rest_s = ?4, rounds = ?5, config = ?6, favorite = ?7 WHERE id = ?8",
                    (s(a, "name")?, &mode, w, r, n, config.to_string(), fav, id))?;
                if n == 0 {
                    return Err(CoreError::new("not_found", "Il timer non esiste."));
                }
                return Ok(json!({ "id": id }));
            }
            conn.execute("INSERT INTO timer_presets (name, mode, work_s, rest_s, rounds, config, favorite) VALUES (?1,?2,?3,?4,?5,?6,?7)",
                (s(a, "name")?, &mode, w, r, n, config.to_string(), fav))?;
            Ok(json!({ "id": conn.last_insert_rowid() }))
        }
        "timer.preset.favorite" => {
            conn.execute("UPDATE timer_presets SET favorite = ?1 WHERE id = ?2", (opt_i(a, "favorite").unwrap_or(1).clamp(0, 1), i(a, "id")?))?;
            Ok(json!({ "saved": true }))
        }
        _ => crate::training_d::handle(conn, cmd, a),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::dispatch;

    fn demo() -> Connection {
        let c = crate::store::open(":memory:").unwrap();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        c
    }
    fn empty() -> Connection {
        crate::store::open(":memory:").unwrap()
    }

    #[test]
    fn ready_routines_use_known_positions_and_a_fresh_archive_has_them() {
        let c = empty();
        // Archivio vero, senza dati di prova: le routine pronte ci sono comunque.
        let lib = dispatch(&c, "training.stretch.library", &json!({})).unwrap();
        let lib = lib.as_array().unwrap();
        assert!(lib.len() >= 8);
        for r in lib {
            let items = r["items"].as_array().unwrap();
            assert!(items.len() >= 5, "{}", r["name"]);
            assert_eq!(r["total_s"].as_i64().unwrap(), routine_total(items));
            for k in READY.iter().find(|x| x.0 == r["key"]).unwrap().4 {
                assert!(POSITIONS.iter().any(|p| p.0 == *k), "posizione sconosciuta {k}");
            }
        }
        assert!(dispatch(&c, "training.stretch.list", &json!({})).unwrap().as_array().unwrap().is_empty());
        let all = dispatch(&c, "training.stretch.positions", &json!({})).unwrap();
        assert!(all.as_array().unwrap().len() >= 30);
        assert!(dispatch(&c, "training.stretch.positions", &json!({ "zone": "collo" })).unwrap().as_array().unwrap().iter().all(|p| p["zone"] == "collo"));
    }

    #[test]
    fn custom_routine_can_be_saved_reopened_updated_and_run() {
        let c = empty();
        let items = json!([{ "key": "catcow", "name": "Gatto e mucca", "seconds": 40, "sides": 1 }]);
        let id = dispatch(&c, "training.stretch.save", &json!({ "name": "Mattina", "items": items })).unwrap()["id"].clone();
        let two = json!([{ "name": "Gatto e mucca", "seconds": 45, "sides": 1 }, { "name": "Bambino", "seconds": 30, "sides": 1 }]);
        dispatch(&c, "training.stretch.update", &json!({ "id": id, "name": "Mattina lunga", "items": two })).unwrap();
        let list = dispatch(&c, "training.stretch.list", &json!({})).unwrap();
        assert_eq!(list.as_array().unwrap().len(), 1);
        assert_eq!(list[0]["name"], "Mattina lunga");
        let back: Value = serde_json::from_str(list[0]["items"].as_str().unwrap()).unwrap();
        assert_eq!(back.as_array().unwrap().len(), 2);
        // Una routine inesistente non si modifica in silenzio.
        assert!(dispatch(&c, "training.stretch.update", &json!({ "id": 999, "name": "x", "items": two })).is_err());
        // Eseguita e salvata: finisce nella costanza.
        dispatch(&c, "training.activity.save", &json!({ "kind": "stretch", "name": "Mattina lunga", "started_at": "2026-12-09T07:00:00", "duration_s": 75 })).unwrap();
        let k = dispatch(&c, "training.stretch.consistency", &json!({ "date": "2026-12-10" })).unwrap();
        assert_eq!((k["days_28"].as_i64(), k["streak"].as_i64()), (Some(1), Some(1)));
    }

    #[test]
    fn consistency_counts_days_streak_and_weeks() {
        let c = empty();
        for d in ["2026-12-01", "2026-12-02", "2026-12-03", "2026-12-08", "2026-12-09", "2026-12-10", "2026-11-20"] {
            dispatch(&c, "training.activity.save", &json!({ "kind": "stretch", "name": "S", "started_at": format!("{d}T07:00:00"), "duration_s": 300 })).unwrap();
        }
        // Un secondo stretching nello stesso giorno non conta due volte.
        dispatch(&c, "training.activity.save", &json!({ "kind": "stretch", "name": "S", "started_at": "2026-12-10T21:00:00", "duration_s": 300 })).unwrap();
        let k = dispatch(&c, "training.stretch.consistency", &json!({ "date": "2026-12-10" })).unwrap();
        assert_eq!(k["days_28"], 7);
        assert_eq!(k["streak"], 3);
        assert_eq!(k["longest"], 3);
        assert_eq!(k["percent"], 25);
        let weeks = k["weeks"].as_array().unwrap();
        assert_eq!(weeks.len(), 8);
        assert_eq!(weeks[7]["from"], "2026-12-07");
        assert_eq!(weeks[7]["days"], 3);
        assert_eq!(weeks[6]["days"], 3);
        // Se oggi non è ancora fatto la serie non si azzera.
        let k = dispatch(&c, "training.stretch.consistency", &json!({ "date": "2026-12-11" })).unwrap();
        assert_eq!(k["streak"], 3);
        let k = dispatch(&c, "training.stretch.consistency", &json!({ "date": "2026-12-12" })).unwrap();
        assert_eq!(k["streak"], 0);
    }

    fn at_s(segs: &Value, e: i64) -> Value {
        at(&json!({ "segments": segs, "elapsed_s": e })).unwrap()
    }

    #[test]
    fn timer_modes_build_the_right_sequence() {
        // Tabata: conto alla rovescia di 10 s, poi 8 × 20 lavoro con 7 × 10 recupero.
        let t = build(&json!({ "mode": "tabata", "work_s": 20, "rest_s": 10, "rounds": 8 })).unwrap();
        assert_eq!(t["total_s"], 10 + 8 * 20 + 7 * 10);
        assert_eq!(t["segments"].as_array().unwrap().len(), 1 + 8 + 7);
        let p = at_s(&t["segments"], 5);
        assert_eq!((p["kind"].as_str(), p["remaining_s"].as_i64()), (Some("countdown"), Some(5)));
        let p = at_s(&t["segments"], 10 + 25);
        assert_eq!((p["kind"].as_str(), p["round"].as_i64(), p["remaining_s"].as_i64()), (Some("rest"), Some(1), Some(5)));
        assert_eq!(p["next"]["kind"], "work");
        // Senza conto alla rovescia.
        let t = build(&json!({ "mode": "emom", "interval_s": 60, "rounds": 10, "countdown_s": 0 })).unwrap();
        assert_eq!(t["total_s"], 600);
        let p = at_s(&t["segments"], 125);
        assert_eq!((p["label"].as_str(), p["round"].as_i64(), p["remaining_s"].as_i64()), (Some("Minuto 3"), Some(3), Some(55)));
        assert_eq!(at_s(&t["segments"], 600)["finished"], true);
        // AMRAP: un solo segmento che scende.
        let t = build(&json!({ "mode": "amrap", "duration_s": 720, "countdown_s": 0 })).unwrap();
        assert_eq!(at_s(&t["segments"], 700)["remaining_s"], 20);
        // For Time aperto: il tempo sale, nessun «rimasti», nessuna fine.
        let t = build(&json!({ "mode": "fortime", "countdown_s": 3 })).unwrap();
        assert!(t["total_s"].is_null());
        let p = at_s(&t["segments"], 3 + 4000);
        assert_eq!((p["finished"].as_bool(), p["kind"].as_str(), p["remaining_s"].is_null(), p["into_s"].as_i64()), (Some(false), Some("work"), true, Some(4000)));
        // For Time con tetto.
        let t = build(&json!({ "mode": "fortime", "cap_s": 900, "countdown_s": 0 })).unwrap();
        assert_eq!(at_s(&t["segments"], 900)["finished"], true);
        // Misto: AMRAP 8, riposo 2, EMOM 6 × 1.
        let lib = timer_library();
        let mixed = lib.as_array().unwrap().iter().find(|x| x["key"] == "misto").unwrap();
        let mut cfg = mixed["config"].clone();
        cfg["mode"] = json!("mixed");
        cfg["countdown_s"] = json!(0);
        let t = build(&cfg).unwrap();
        assert_eq!(t["total_s"], 480 + 120 + 360);
        assert_eq!(at_s(&t["segments"], 500)["kind"], "rest");
        assert_eq!(at_s(&t["segments"], 700)["label"], "EMOM");
        // Valori impossibili vengono rifiutati.
        assert!(build(&json!({ "mode": "tabata", "work_s": 0, "rounds": 3 })).is_err());
        assert!(build(&json!({ "mode": "mixed", "blocks": [] })).is_err());
        assert!(build(&json!({ "mode": "boh" })).is_err());
        // Ogni timer pronto si costruisce.
        for p in lib.as_array().unwrap() {
            let mut cfg = p["config"].clone();
            cfg["mode"] = p["mode"].clone();
            build(&cfg).unwrap_or_else(|e| panic!("{}: {}", p["name"], e.message));
        }
    }

    #[test]
    fn timer_presets_keep_favorites_first_and_read_old_rows() {
        let c = demo();
        // I timer delle versioni precedenti non hanno `config`: si ricava.
        let list = dispatch(&c, "training.timer.presets", &json!({})).unwrap();
        let tabata = list.as_array().unwrap().iter().find(|p| p["name"] == "Tabata").unwrap();
        assert_eq!(tabata["config"], json!({ "work_s": 20, "rest_s": 10, "rounds": 8 }));
        let id = dispatch(&c, "training.timer.preset.save", &json!({ "name": "Mio misto", "mode": "mixed", "favorite": 1,
            "config": { "blocks": [{ "label": "Spinta", "seconds": 90, "kind": "work" }], "rounds": 3 } })).unwrap()["id"].clone();
        let list = dispatch(&c, "training.timer.presets", &json!({})).unwrap();
        assert_eq!(list[0]["name"], "Mio misto");
        assert_eq!(list[0]["config"]["rounds"], 3);
        dispatch(&c, "training.timer.preset.favorite", &json!({ "id": id, "favorite": 0 })).unwrap();
        assert_ne!(dispatch(&c, "training.timer.presets", &json!({})).unwrap()[0]["name"], "Mio misto");
        // Un timer che non si può costruire non si salva.
        assert!(dispatch(&c, "training.timer.preset.save", &json!({ "name": "x", "mode": "tabata", "config": { "work_s": 0, "rounds": 2 } })).is_err());
        assert!(dispatch(&c, "training.timer.preset.save", &json!({ "id": 999, "name": "x", "mode": "amrap", "config": { "duration_s": 60 } })).is_err());
    }
}
