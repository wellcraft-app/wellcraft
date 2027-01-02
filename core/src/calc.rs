//! Calcoli puri, senza archivio. Ogni funzione ha un test.

/// Volume di una serie: carico × ripetizioni (per i lati singoli si conta ogni lato).
pub fn set_volume(load_kg: f64, reps: i64, per_side: bool) -> f64 {
    load_kg * reps as f64 * if per_side { 2.0 } else { 1.0 }
}

/// Massimale stimato (Epley): kg × (1 + rip / 30). Una ripetizione = il carico stesso.
pub fn estimated_1rm(load_kg: f64, reps: i64) -> f64 {
    if reps <= 1 {
        return load_kg;
    }
    load_kg * (1.0 + reps as f64 / 30.0)
}

/// Arrotonda al passo dei dischi (per esempio 2,5 kg).
pub fn round_to(x: f64, step: f64) -> f64 {
    (x / step).round() * step
}

/// Esito della progressione del carico per la seduta successiva.
#[derive(Debug, PartialEq)]
pub enum Progression {
    Increase(f64),
    Same(f64),
    Decrease(f64),
}

/// Regola v1: se tutte le serie hanno raggiunto le ripetizioni obiettivo con RIR ≥ obiettivo → +incremento;
/// se le ultime due sedute sono sotto obiettivo → −5 % arrotondato al passo; altrimenti invariato.
/// `sets`: (ripetizioni, rir) delle serie di lavoro dell'ultima seduta.
pub fn next_load(load: f64, target_reps: i64, target_rir: i64, sets: &[(i64, i64)], misses_in_a_row: i64, step: f64) -> Progression {
    let hit = !sets.is_empty() && sets.iter().all(|&(r, rir)| r >= target_reps && rir >= target_rir);
    if hit {
        Progression::Increase(load + step)
    } else if misses_in_a_row >= 2 {
        Progression::Decrease(round_to(load * 0.95, step))
    } else {
        Progression::Same(load)
    }
}

/// Dischi per lato per raggiungere `total` con un bilanciere `bar`, scegliendo i più grandi disponibili.
/// Restituisce i dischi di un lato e il resto non raggiungibile.
pub fn plates(total: f64, bar: f64, available: &[f64]) -> (Vec<f64>, f64) {
    // Carichi fuori misura e dischi senza peso farebbero girare il ciclo all'infinito.
    let mut side = ((total - bar) / 2.0).clamp(0.0, 1000.0);
    let mut sorted: Vec<f64> = available.iter().copied().filter(|p| *p >= 0.1).collect();
    sorted.sort_by(|a, b| b.partial_cmp(a).unwrap());
    let mut out = Vec::new();
    for p in sorted {
        while side + 1e-9 >= p {
            out.push(p);
            side -= p;
        }
    }
    (out, (side * 2.0 * 1000.0).round() / 1000.0)
}

/// Valore di un nutriente per una quantità, dato il valore per 100 g.
pub fn per_quantity(per_100g: f64, grams: f64) -> f64 {
    per_100g * grams / 100.0
}

/// Metabolismo basale Mifflin–St Jeor (kcal/giorno). `male`: true per il sesso maschile.
pub fn bmr(weight_kg: f64, height_cm: f64, age: i64, male: bool) -> f64 {
    10.0 * weight_kg + 6.25 * height_cm - 5.0 * age as f64 + if male { 5.0 } else { -161.0 }
}

/// Dispendio giornaliero: basale × fattore di attività (1,2 … 1,9).
pub fn tdee(bmr: f64, activity: f64) -> f64 {
    bmr * activity
}

/// kcal al giorno per variare il peso di `kg_per_week` (7.700 kcal ≈ 1 kg).
pub fn daily_delta_for_weekly_change(kg_per_week: f64) -> f64 {
    kg_per_week * 7700.0 / 7.0
}

/// Passo in secondi al km.
pub fn pace_s_per_km(seconds: f64, meters: f64) -> Option<f64> {
    (meters > 0.0).then(|| seconds / (meters / 1000.0))
}

/// Distanza in metri tra due coordinate (formula dell'emisenoverso).
pub fn haversine_m(lat1: f64, lon1: f64, lat2: f64, lon2: f64) -> f64 {
    let r = 6_371_000.0;
    let (p1, p2) = (lat1.to_radians(), lat2.to_radians());
    let dp = (lat2 - lat1).to_radians();
    let dl = (lon2 - lon1).to_radians();
    let a = (dp / 2.0).sin().powi(2) + p1.cos() * p2.cos() * (dl / 2.0).sin().powi(2);
    2.0 * r * a.sqrt().asin()
}


// ---------- Adattamento dinamico carico/ripetizioni (v2) ----------
//
// Deterministico e spiegabile: nessuna scatola nera, nessun punteggio.
// Idea: una serie fatta a `reps` con `rir` di riserva vale, in prima
// approssimazione, `reps + rir` ripetizioni a cedimento. Confrontata con
// l'obiettivo (`reps_max + rir_obiettivo`) dà un surplus in «ripetizioni»:
// ogni ripetizione di surplus vale circa il 2,5% di carico (derivata di
// Epley intorno a 8-12 ripetizioni). Il surplus muove il carico entro tetti
// prudenti; dentro l'intervallo, a parità di riserva, si progredisce prima
// di ripetizioni (doppia progressione), poi di carico.

/// Tipi di serie che non guidano mai la progressione da soli: il loro carico
/// deriva dalla serie principale (back-off, drop, myo…) o non è confrontabile.
pub fn set_type_guides_progression(set_type: &str) -> bool {
    matches!(set_type, "working" | "normal")
}

/// Passo di carico predefinito per attrezzo, quando la palestra non lo dichiara.
/// Bilanciere: dischi da 1,25 per lato. Manubri/macchine/cavi: gradini comuni.
pub fn default_step_kg(equipment: &str) -> f64 {
    match equipment {
        "Bilanciere" => 2.5,
        "Manubri" => 2.0,
        "Macchina" => 2.5,
        "Cavi" => 2.5,
        "Kettlebell" => 4.0,
        _ => 2.5,
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct AdaptInput {
    pub load_kg: Option<f64>,
    pub reps_done: i64,
    pub rir_done: Option<i64>,
    pub reps_min: i64,
    pub reps_max: i64,
    pub target_rir: i64,
    pub set_type: String,
    /// Passo reale dell'attrezzo; `None` = predefinito prudente.
    pub step_kg: Option<f64>,
    /// Sedute di fila sotto obiettivo (storico), per plateau/scarico.
    pub misses_in_a_row: i64,
    /// `true` dentro la seduta (serie successiva), `false` per la prossima seduta.
    pub intra_session: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub struct AdaptOutput {
    /// `increase` | `same` | `decrease` | `reps_only` | `none`
    pub action: &'static str,
    pub load_kg: Option<f64>,
    pub target_reps: i64,
    pub delta_pct: f64,
    /// `alta` | `media` | `bassa`
    pub confidence: &'static str,
    pub reason: String,
    pub missing: Vec<&'static str>,
}

fn clamp_pct(p: f64, lo: f64, hi: f64) -> f64 { p.clamp(lo, hi) }

fn kg(v: f64) -> String { format!("{}", (v * 100.0).round() / 100.0).replace('.', ",") }

/// Ultima parola sul carico, dopo ogni arrotondamento. Due regole:
/// - il carico non si muove mai contro lo sforzo: chi ha margine non scende, chi è sotto non sale,
///   nemmeno quando il carico di partenza non sta sui gradini dell'attrezzo (11 kg a gradini di 2);
/// - il tetto percentuale vale, ma con carichi piccoli un gradino solo può superarlo. Fra una seduta e l'altra
///   quel gradino si concede (altrimenti sotto i 50 kg non si salirebbe mai), e così pure per scendere;
///   dentro la seduta non si sale oltre il tetto: si aggiungono ripetizioni.
fn finalize(mut out: AdaptOutput, load: f64, step: f64, cap_up: f64, cap_down: f64, input: &AdaptInput) -> AdaptOutput {
    let Some(to) = out.load_kg else { return out };
    let next = (load / step + 1e-9).floor() * step + step;
    let prev = (load / step - 1e-9).ceil() * step - step;
    let v = match out.action {
        "increase" => {
            let v = to.min(((load * (1.0 + cap_up / 100.0)) / step + 1e-9).floor() * step);
            if v > load + 1e-9 { v } else if input.intra_session { load } else { next }
        }
        "decrease" => {
            let v = to.max(((load * (1.0 + cap_down / 100.0)) / step - 1e-9).ceil() * step);
            // Oltre il tetto si scende solo se le ripetizioni sono rimaste sotto il minimo, o dopo tre sedute di fila
            // sotto l'obiettivo: con carichi piccoli, altrimenti, lo scarico non arriverebbe mai.
            let stuck = !input.intra_session && input.misses_in_a_row >= 3;
            if v < load - 1e-9 && v > 0.0 { v } else if prev > 1e-9 && (input.reps_done < input.reps_min || stuck) { prev } else { load }
        }
        _ => load,
    };
    let wanted = out.action;
    out.action = if v > load { "increase" } else if v < load { "decrease" } else { "same" };
    if out.action != wanted {
        if wanted == "increase" { out.target_reps = input.reps_max; }
        out.reason = format!("{} Un gradino dell'attrezzo sarebbe un salto troppo grande: il carico resta {} kg.", out.reason, kg(v));
    }
    out.load_kg = Some(v);
    out.delta_pct = (v / load - 1.0) * 100.0;
    out
}

/// Adatta la prossima serie (o la prossima seduta) da una serie di lavoro fatta.
pub fn adapt_next(input: &AdaptInput) -> AdaptOutput {
    let reps_min = input.reps_min.max(1);
    let reps_max = input.reps_max.max(reps_min);
    let target_rir = input.target_rir.clamp(0, 6);
    let base = |action, load_kg, target_reps, delta_pct, confidence, reason: String, missing| AdaptOutput {
        action, load_kg, target_reps, delta_pct, confidence, reason, missing,
    };
    if !set_type_guides_progression(&input.set_type) {
        return base("none", input.load_kg, reps_max, 0.0, "alta",
            format!("Serie «{}»: il carico segue la serie principale, non si adatta da sola.", input.set_type), vec![]);
    }
    // Corpo libero o carico assente: si progredisce di ripetizioni, mai si inventa un peso.
    let Some(load) = input.load_kg.filter(|l| *l > 0.0) else {
        let rir = input.rir_done;
        let target = if input.reps_done >= reps_max && rir.is_some_and(|r| r >= target_rir) {
            reps_max + 1
        } else if input.reps_done < reps_min {
            (input.reps_done + 1).clamp(1, reps_min)
        } else {
            (input.reps_done + 1).min(reps_max)
        };
        return base("reps_only", None, target, 0.0, if rir.is_some() { "media" } else { "bassa" },
            "Senza carico si muovono solo le ripetizioni obiettivo.".into(),
            if rir.is_none() { vec!["rir"] } else { vec![] });
    };
    let step = input.step_kg.filter(|s| *s > 0.0).unwrap_or(2.5).clamp(0.25, 10.0);
    // Plateau: due sedute sotto obiettivo → scarico prudente; tre → più marcato.
    // Solo tra sedute: dentro la seduta non si scarica per lo storico.
    if !input.intra_session && input.misses_in_a_row >= 2 {
        let pct = if input.misses_in_a_row >= 3 { -10.0 } else { -5.0 };
        let to = round_to(load * (1.0 + pct / 100.0), step);
        return finalize(base("decrease", Some(to), reps_min, pct, "media",
            format!("{} sedute di fila sotto l'obiettivo: scarico di circa il {}% e si riparte dal minimo dell'intervallo.",
                input.misses_in_a_row, -pct as i64), vec![]), load, step, 5.0, pct, input);
    }
    let (cap_up, cap_down) = if input.intra_session { (7.5, -10.0) } else { (5.0, -7.5) };
    finalize(match input.rir_done {
        None => {
            // Senza RIR si sa solo se le ripetizioni sono state fatte: mosse piccole.
            if input.reps_done > reps_max + 1 {
                let to = round_to(load + step, step);
                base("increase", Some(to), reps_min, (to / load - 1.0) * 100.0, "bassa",
                    "Ripetizioni oltre l'intervallo, ma RIR non registrato: sale solo di un gradino.".into(), vec!["rir"])
            } else if input.reps_done < reps_min - 1 {
                let to = round_to(load - step, step).max(step);
                base("decrease", Some(to), reps_min, (to / load - 1.0) * 100.0, "bassa",
                    "Ripetizioni sotto l'intervallo e RIR non registrato: scende di un gradino.".into(), vec!["rir"])
            } else {
                let target = (input.reps_done + 1).clamp(reps_min, reps_max);
                base("same", Some(load), target, 0.0, "bassa",
                    "RIR non registrato: carico invariato, obiettivo di ripetizioni prudente.".into(), vec!["rir"])
            }
        }
        Some(rir) => {
            let rir = rir.clamp(0, 10);
            // Surplus in ripetizioni rispetto al tetto dell'obiettivo.
            let surplus = (input.reps_done - reps_max) + (rir - target_rir);
            if input.reps_done >= reps_min && input.reps_done < reps_max && rir >= target_rir && surplus <= 0 {
                // Dentro l'intervallo con la riserva giusta: prima le ripetizioni.
                return base("same", Some(load), input.reps_done + 1, 0.0, "alta",
                    format!("{} ripetizioni con RIR {}: dentro l'intervallo, la prossima punta a {}.",
                        input.reps_done, rir, input.reps_done + 1), vec![]);
            }
            if surplus == 0 {
                // Tetto dell'intervallo con la riserva prevista: un gradino, ripetizioni al minimo.
                if input.intra_session {
                    return base("same", Some(load), reps_max, 0.0, "alta",
                        "Obiettivo centrato: dentro la seduta il carico resta, la progressione si decide a fine seduta.".into(), vec![]);
                }
                let to = round_to(load + step, step);
                return finalize(base("increase", Some(to), reps_min, (to / load - 1.0) * 100.0, "alta",
                    format!("Tetto dell'intervallo ({reps_max}) con RIR {rir}: sale di un gradino e si riparte da {reps_min}."), vec![]),
                    load, step, cap_up, cap_down, input);
            }
            let pct = clamp_pct(surplus as f64 * 2.5, cap_down, cap_up);
            let to = round_to(load * (1.0 + pct / 100.0), step);
            // Il verso lo dà lo sforzo, non l'arrotondamento; gradino e tetti li applica `finalize`.
            // Una sola ripetizione di scarto dentro la seduta è rumore: il carico resta.
            let action = if surplus > 0 && (surplus >= 2 || !input.intra_session) { "increase" }
                else if surplus <= -2 { "decrease" } else { "same" };
            let target = if action == "same" { (input.reps_done + 1).clamp(reps_min, reps_max) } else { reps_min };
            let reason = if surplus > 0 {
                format!("{} ripetizioni con RIR {} (obiettivo {} con RIR {}): circa {} in più del previsto.",
                    input.reps_done, rir, reps_max, target_rir, surplus)
            } else {
                format!("{} ripetizioni con RIR {} (obiettivo {} con RIR {}): circa {} in meno del previsto.",
                    input.reps_done, rir, reps_max, target_rir, -surplus)
            };
            base(action, Some(to), target, (to / load - 1.0) * 100.0, "alta", reason, vec![])
        }
    }, load, step, cap_up, cap_down, input)
}

/// Aggrega le serie di lavoro di una seduta per la prossima: mediana del surplus
/// (una serie storta non decide da sola), poi la stessa regola di `adapt_next`.
pub fn adapt_next_session(sets: &[AdaptInput], load_kg: f64, step_kg: f64) -> AdaptOutput {
    let usable: Vec<&AdaptInput> = sets.iter().filter(|s| set_type_guides_progression(&s.set_type)).collect();
    if usable.is_empty() || load_kg <= 0.0 {
        return AdaptOutput { action: "none", load_kg: Some(load_kg), target_reps: 0, delta_pct: 0.0,
            confidence: "bassa", reason: "Nessuna serie di lavoro confrontabile in questa seduta.".into(), missing: vec!["serie"] };
    }
    // Serie rappresentativa: quella con surplus mediano.
    let mut ranked: Vec<&AdaptInput> = usable.clone();
    ranked.sort_by_key(|s| (s.reps_done - s.reps_max) + (s.rir_done.unwrap_or(s.target_rir) - s.target_rir));
    let median = ranked[(ranked.len() - 1) / 2];
    let mut input = (*median).clone();
    input.load_kg = Some(load_kg);
    input.step_kg = Some(step_kg);
    input.intra_session = false;
    // Tutte le serie al tetto con la riserva giusta: la mediana già lo dice;
    // se invece qualcuna è rimasta sotto il minimo, non si sale.
    let any_below = usable.iter().any(|s| s.reps_done < s.reps_min);
    let mut out = adapt_next(&input);
    // Si sale solo con surplus vero o tutte le serie al tetto: una mediana a zero
    // con serie sotto il tetto è consolidamento, non progressione.
    let median_surplus = (median.reps_done - median.reps_max) + (median.rir_done.unwrap_or(median.target_rir) - median.target_rir);
    let all_at_top = usable.iter().all(|s| s.reps_done >= s.reps_max && s.rir_done.is_none_or(|r| r >= s.target_rir));
    if out.action == "increase" && median_surplus <= 0 && !all_at_top {
        out = AdaptOutput { action: "same", load_kg: Some(load_kg), target_reps: input.reps_max,
            delta_pct: 0.0, confidence: "media",
            reason: "Non tutte le serie sono arrivate al tetto dell'intervallo: il carico resta e si consolida.".into(), missing: vec![] };
    }
    // Una singola serie sotto il minimo non fa scendere il carico: serve un
    // surplus mediano davvero negativo o il plateau storico.
    if out.action == "decrease" && median_surplus > -4 && input.misses_in_a_row < 2 {
        out = AdaptOutput { action: "same", load_kg: Some(load_kg), target_reps: input.reps_max,
            delta_pct: 0.0, confidence: "media",
            reason: "Una serie è rimasta sotto il minimo: il carico resta e si consolida.".into(), missing: vec![] };
    }
    if usable.iter().any(|s| s.rir_done.is_none()) {
        out.confidence = "bassa";
        if !out.missing.contains(&"rir") { out.missing.push("rir"); }
        if out.action == "increase" && out.load_kg.is_some_and(|v| v > load_kg + step_kg.clamp(0.25, 10.0)) {
            out.load_kg = Some(load_kg + step_kg.clamp(0.25, 10.0));
            out.delta_pct = (out.load_kg.unwrap() / load_kg - 1.0) * 100.0;
            out.reason = format!("{} Senza RIR registrato si sale al massimo di un gradino.", out.reason);
        }
    }
    if out.action == "increase" && all_at_top {
        out.reason = format!("Tutte le serie all'obiettivo con le ripetizioni in riserva previste. {}", out.reason);
    }
    if any_below && out.action == "increase" {
        return AdaptOutput { action: "same", load_kg: Some(load_kg), target_reps: input.reps_max,
            delta_pct: 0.0, confidence: "media",
            reason: "Non tutte le serie sono arrivate al minimo dell'intervallo: il carico resta e si consolida.".into(), missing: vec![] };
    }
    out
}

// ---------- Migliaia nel testo scritto a mano e nei CSV ----------

/// Il segno delle migliaia nella lingua dell'app (`lang`, facoltativo): il punto in italiano, la virgola in inglese.
/// Senza `lang` nessuno: punto e virgola sono tutti e due decimali.
pub(crate) fn thousands_mark(a: &serde_json::Value) -> Option<char> {
    match a["lang"].as_str() {
        Some("it") => Some('.'),
        Some("en") => Some(','),
        _ => None,
    }
}

/// Ogni numero del testo senza il segno delle migliaia: con il punto «1.500 g» → «1500 g», «1.234,5» → «1234.5».
/// La regola è quella dei campi (`Fmt.plain`): solo gruppi di tre cifre e mai dopo uno zero, perciò «1.85» e «0.125» restano com'erano.
pub(crate) fn join_thousands(text: &str, mark: Option<char>) -> String {
    let Some(mark) = mark else { return text.to_string() };
    let mut out = String::new();
    let mut rest = text;
    while let Some(from) = rest.find(|c: char| c.is_ascii_digit()) {
        out.push_str(&rest[..from]);
        rest = &rest[from..];
        let run = &rest[..rest.find(|c: char| !(c.is_ascii_digit() || c == '.' || c == ',')).unwrap_or(rest.len())];
        // Il segno in fondo è punteggiatura: «1.500, poi».
        let number = run.trim_end_matches(['.', ',']);
        let (whole, decimals) = number.split_once(if mark == '.' { ',' } else { '.' }).map_or((number, None), |(w, d)| (w, Some(d)));
        let groups: Vec<&str> = whole.split(mark).collect();
        if groups.len() > 1 && (1..=3).contains(&groups[0].len()) && !groups[0].starts_with('0') && groups[1..].iter().all(|g| g.len() == 3) {
            out.push_str(&groups.concat());
            if let Some(d) = decimals {
                out.push('.');
                out.push_str(d);
            }
        } else {
            out.push_str(number);
        }
        rest = &rest[number.len()..];
    }
    out + rest
}

/// In un CSV decide il file, non la lingua: il punto è delle migliaia solo se c'è almeno un decimale sicuro con la virgola («62,5»)
/// e nessuno con il punto («62.5»). Contano solo le colonne `cols`, quelle in cui il segno poi si usa: una durata «1,5» non dice niente dei carichi. Il «;» fra le colonne non basta: «56.699» resta 56,699 finché il file non dice il contrario.
pub(crate) fn csv_thousands(rows: &[Vec<String>], cols: &[usize]) -> Option<char> {
    let sure = |mark: char| rows.iter().skip(1).flat_map(|r| cols.iter().filter_map(move |c| r.get(*c))).any(|cell| sure_decimal(cell, mark));
    (sure(',') && !sure('.')).then_some('.')
}

/// Un numero in cui `mark` può essere solo il segno dei decimali. «1,500» no: può essere millecinquecento.
fn sure_decimal(cell: &str, mark: char) -> bool {
    let other = if mark == ',' { '.' } else { ',' };
    let digits = |t: &str| !t.is_empty() && t.chars().all(|c| c.is_ascii_digit());
    cell.trim().trim_end_matches("kg").trim().split_once(mark).is_some_and(|(a, b)| {
        a.split(other).all(digits) && digits(b) && (b.len() != 3 || a.starts_with('0') || a.contains(other) || a.len() > 3)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn thousands_follow_the_language() {
        let j = |t: &str, lang: &str| join_thousands(t, thousands_mark(&serde_json::json!({ "lang": lang })));
        for (t, it, en) in [
            ("1.500 g", "1500 g", "1.500 g"), ("1,500 g", "1,500 g", "1500 g"), ("1,5", "1,5", "1,5"), ("1.5", "1.5", "1.5"),
            ("1.234,5", "1234.5", "1.234,5"), ("1,234.5", "1,234.5", "1234.5"), ("1.234.567", "1234567", "1.234.567"),
            ("0.125 kg e 1.85", "0.125 kg e 1.85", "0.125 kg e 1.85"), ("1234.500", "1234.500", "1234.500"),
            ("riso 1.500, poi 2.", "riso 1500, poi 2.", "riso 1.500, poi 2."), ("caffè", "caffè", "caffè"), ("", "", ""),
        ] {
            assert_eq!((j(t, "it").as_str(), j(t, "en").as_str(), j(t, "").as_str()), (it, en, t), "{t}");
        }
    }

    #[test]
    fn csv_thousands_follow_the_file() {
        let table = |cells: &[&str]| [vec!["carico".to_string()], cells.iter().map(|c| c.to_string()).collect()];
        let mark = |cells: &[&str]| csv_thousands(&table(cells), &[0, 1, 2]);
        for sure in ["62,5", "62,5 kg", "0,125", "1.234,500", "1234,500"] {
            assert_eq!(mark(&["1.500", sure]), Some('.'), "{sure}");
        }
        for doubtful in ["1,500", "62.5", "8", "panca, 30", "a,5", "5,", "1.500"] {
            assert_eq!(mark(&["1.500", doubtful]), None, "{doubtful}");
        }
        // Basta un decimale sicuro con il punto perché il punto resti decimale.
        for dot in ["62.5", "0.125", "1,234.5"] {
            assert_eq!(mark(&["1.500", "62,5", dot]), None, "{dot}");
        }
        // Le altre colonne non contano, in nessuno dei due versi.
        assert_eq!(csv_thousands(&table(&["1.500", "62,5"]), &[0]), None);
        assert_eq!(csv_thousands(&table(&["1.500", "62,5", "1.5"]), &[0, 1]), Some('.'));
    }

    #[test]
    fn volume_and_1rm() {
        assert_eq!(set_volume(62.5, 8, false), 500.0);
        assert_eq!(set_volume(24.0, 9, true), 432.0);
        assert!((estimated_1rm(62.5, 8) - 79.1666).abs() < 0.01);
        assert_eq!(estimated_1rm(100.0, 1), 100.0);
    }

    #[test]
    fn progression_rule() {
        assert_eq!(next_load(60.0, 8, 2, &[(8, 2), (8, 2), (8, 3)], 0, 2.5), Progression::Increase(62.5));
        assert_eq!(next_load(62.5, 8, 2, &[(8, 2), (7, 1)], 1, 2.5), Progression::Same(62.5));
        assert_eq!(next_load(62.5, 8, 2, &[(6, 0)], 2, 2.5), Progression::Decrease(60.0));
        assert_eq!(next_load(62.5, 8, 2, &[], 0, 2.5), Progression::Same(62.5));
    }

    #[test]
    fn plate_math() {
        let (p, rest) = plates(62.5, 20.0, &[25.0, 20.0, 15.0, 10.0, 5.0, 2.5, 1.25]);
        assert_eq!(p, vec![20.0, 1.25]);
        assert_eq!(rest, 0.0);
        let (p, rest) = plates(21.0, 20.0, &[1.25]);
        assert!(p.is_empty());
        assert_eq!(rest, 1.0);
    }

    #[test]
    fn nutrition_math() {
        assert_eq!(per_quantity(360.0, 50.0), 180.0);
        assert_eq!(bmr(78.0, 180.0, 30, true), 1760.0);
        assert!((tdee(1760.0, 1.55) - 2728.0).abs() < 0.01);
        assert_eq!(daily_delta_for_weekly_change(0.25).round(), 275.0);
    }

    #[test]
    fn running_math() {
        assert_eq!(pace_s_per_km(1580.0, 5000.0), Some(316.0));
        assert_eq!(pace_s_per_km(10.0, 0.0), None);
        let d = haversine_m(41.9, 12.5, 41.9, 12.51);
        assert!((d - 828.0).abs() < 5.0);
    }

    fn adapt(load: f64, reps: i64, rir: Option<i64>, intra: bool) -> AdaptOutput {
        adapt_next(&AdaptInput { load_kg: Some(load), reps_done: reps, rir_done: rir, reps_min: 7, reps_max: 9,
            target_rir: 2, set_type: "working".into(), step_kg: Some(2.5), misses_in_a_row: 0, intra_session: intra })
    }

    #[test]
    fn adapt_examples() {
        // Dentro l'intervallo, riserva giusta: prima le ripetizioni.
        let o = adapt(60.0, 8, Some(2), true);
        assert_eq!((o.action, o.load_kg, o.target_reps), ("same", Some(60.0), 9));
        // Tetto con riserva giusta, prossima seduta: un gradino, riparti dal minimo.
        let o = adapt(60.0, 9, Some(2), false);
        assert_eq!((o.action, o.load_kg, o.target_reps), ("increase", Some(62.5), 7));
        // Molto margine: 9 rip RIR 5 (surplus 3 → +7,5% tetto intra) 60 → 62,5 (tetto +7,5% prima del gradino).
        let o = adapt(60.0, 9, Some(5), true);
        assert_eq!((o.action, o.load_kg), ("increase", Some(62.5)));
        // Sotto: 5 rip RIR 0 (surplus -6 → tetto -10%) 60 → 55 (arrotondato).
        let o = adapt(60.0, 5, Some(0), true);
        assert_eq!((o.action, o.load_kg), ("decrease", Some(55.0)));
        // Senza RIR: mosse piccole, confidenza bassa.
        let o = adapt(60.0, 8, None, true);
        assert_eq!((o.action, o.confidence), ("same", "bassa"));
        assert_eq!(adapt(60.0, 12, None, false).load_kg, Some(62.5));
        // Tipi speciali e corpo libero non inventano carichi.
        let mut i = AdaptInput { load_kg: Some(60.0), reps_done: 12, rir_done: Some(0), reps_min: 7, reps_max: 9,
            target_rir: 2, set_type: "drop_set".into(), step_kg: None, misses_in_a_row: 0, intra_session: true };
        assert_eq!(adapt_next(&i).action, "none");
        i.set_type = "working".into(); i.load_kg = None; i.rir_done = Some(2);
        let o = adapt_next(&i);
        assert_eq!((o.action, o.load_kg, o.target_reps), ("reps_only", None, 10));
        // Plateau tra sedute.
        i.load_kg = Some(60.0); i.intra_session = false; i.misses_in_a_row = 2; i.reps_done = 6; i.rir_done = Some(0);
        assert_eq!(adapt_next(&i).load_kg, Some(57.5));
    }

    #[test]
    fn adapt_bounds_and_monotonicity() {
        // Proprietà: più margine non abbassa mai il carico proposto; tetti rispettati.
        for load in [10.0, 22.5, 60.0, 100.0, 180.0] {
            let mut prev = 0.0;
            for surplus_reps in 0..=20 {
                let o = adapt(load, surplus_reps, Some(2), true);
                let kg = o.load_kg.unwrap();
                assert!(kg >= prev - 1e-9, "non monotono: {load} {surplus_reps}");
                assert!(kg <= load * 1.075 + 1.25 + 1e-9, "tetto intra superato: {load} -> {kg}");
                // Con carichi piccoli il gradino da solo supera il 10%.
                assert!(kg >= (load * 0.90 - 1.25).min(load - 2.5) - 1e-9, "pavimento intra superato: {load} -> {kg}");
                prev = kg;
            }
            let o = adapt(load, 20, Some(10), false);
            // Un gradino fra due sedute si concede sempre: sotto i 50 kg vale più del tetto.
            assert!(o.load_kg.unwrap() <= (load * 1.05 + 1.25).max(load + 2.5) + 1e-9);
        }
    }

    #[test]
    fn adapt_session_median_and_below_minimum() {
        let mk = |reps: i64, rir: i64| AdaptInput { load_kg: Some(60.0), reps_done: reps, rir_done: Some(rir),
            reps_min: 7, reps_max: 9, target_rir: 2, set_type: "working".into(), step_kg: Some(2.5),
            misses_in_a_row: 0, intra_session: false };
        assert_eq!(adapt_next_session(&[mk(9, 2), mk(9, 2), mk(9, 3)], 60.0, 2.5).load_kg, Some(62.5));
        // Una serie sotto il minimo blocca la salita.
        assert_eq!(adapt_next_session(&[mk(9, 3), mk(9, 3), mk(5, 0)], 60.0, 2.5).action, "same");
        assert_eq!(adapt_next_session(&[], 60.0, 2.5).action, "none");
    }

    /// Con carichi piccoli un gradino vale più del tetto: chi centra l'obiettivo deve poter salire lo stesso.
    #[test]
    fn adapt_small_loads_still_progress() {
        for (load, step) in [(4.0, 2.0), (10.0, 2.0), (20.0, 2.5), (40.0, 2.5), (16.0, 4.0)] {
            let set = AdaptInput { load_kg: Some(load), reps_done: 9, rir_done: Some(2), reps_min: 7, reps_max: 9, target_rir: 2,
                set_type: "working".into(), step_kg: Some(step), misses_in_a_row: 0, intra_session: false };
            for rir in 2..=5 {
                let set = AdaptInput { rir_done: Some(rir), ..set.clone() };
                let o = adapt_next_session(&[set.clone(), set.clone(), set], load, step);
                assert_eq!((o.action, o.load_kg), ("increase", Some(load + step)), "{load} a gradini di {step}, RIR {rir}: {o:?}");
            }
        }
    }

    /// Un carico fuori dal gradino (11 kg, 21 kg) non si muove mai al contrario.
    /// Carico piccolo, ripetizioni al minimo ma sforzo massimo: un gradino è il 25%. Si resta, e alla terza seduta si scarica.
    #[test]
    fn adapt_small_loads_unload_after_three_misses() {
        let load = |reps: i64, misses: i64, intra: bool| adapt_next(&AdaptInput { load_kg: Some(10.0), reps_done: reps, rir_done: Some(0), reps_min: 7, reps_max: 9,
            target_rir: 2, set_type: "working".into(), step_kg: Some(2.5), misses_in_a_row: misses, intra_session: intra }).load_kg.unwrap();
        assert_eq!((load(7, 0, false), load(7, 2, false), load(7, 3, false)), (10.0, 10.0, 7.5));
        assert_eq!((load(6, 0, false), load(7, 3, true)), (7.5, 10.0));
    }

    #[test]
    fn adapt_never_moves_against_the_effort() {
        for k in 4..=400 {
            let load = k as f64 * 0.5;
            for step in [2.0, 2.5, 4.0] {
                for intra in [true, false] {
                    let go = |reps, rir| adapt_next(&AdaptInput { load_kg: Some(load), reps_done: reps, rir_done: Some(rir), reps_min: 7, reps_max: 9,
                        target_rir: 2, set_type: "working".into(), step_kg: Some(step), misses_in_a_row: 0, intra_session: intra }).load_kg.unwrap();
                    assert!(go(12, 4) >= load, "troppo facile ma scende: {load} gradino {step} -> {}", go(12, 4));
                    assert!(go(4, 0) <= load, "troppo pesante ma sale: {load} gradino {step} -> {}", go(4, 0));
                    assert!(go(4, 0) > 0.0);
                }
            }
        }
    }
}
