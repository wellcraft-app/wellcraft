//! Figure degli esercizi e attrezzi precisi (derivati dal nome, senza migrazioni).
//!
//! **Figura.** Ogni esercizio ha uno schema di movimento (`figure`) scelto con una regola verificabile:
//! la prima voce di `RULES` che trova una delle sue parole nel nome normalizzato (minuscolo, senza accenti);
//! se nessuna regola scatta, il ripiego è la figura tipica del muscolo (o «corsa» per il cardio e
//! «allungamento» per la mobilità). `exact` dice se la figura viene da una regola o dal ripiego.
//! Le figure sono disegnate in codice dall'interfaccia (`TrainingFigure.swift`): gli identificatori
//! di `FIGURES` sono gli stessi in Swift.
//!
//! **Attrezzi.** `gear_of` elenca gli attrezzi che servono davvero a un esercizio (per esempio «Panca» o
//! «Sbarra per trazioni», che la sola colonna «attrezzo» non distingue). Il programma guidato li usa per
//! la scelta granulare.

use crate::program::norm;

/// Tutte le figure, nell'ordine in cui compaiono nella galleria.
pub const FIGURES: [&str; 38] = [
    "panca_piana", "panca_inclinata", "piegamenti", "croci", "pullover", "trazioni", "lat_machine", "rematore", "rematore_seduto",
    "stacco", "lento_avanti", "alzate_laterali", "alzate_frontali", "face_pull", "scrollate", "curl", "tricipiti_cavo", "tricipiti_testa",
    "dip", "squat", "affondi", "pressa", "leg_extension", "leg_curl", "hip_thrust", "slanci_gamba", "calf", "crunch", "plank",
    "sollevamento_gambe", "rotazioni", "corsa", "bici", "vogatore", "salto", "swing", "olimpico", "trasporto",
];
/// Figura per l'allungamento e la mobilità (la 39ª, fuori dalla galleria degli schemi di forza).
pub const STRETCH: &str = "allungamento";

/// Regole in ordine: (figura, parole che la fanno scattare, parole che la escludono). Il nome è già normalizzato.
const RULES: &[(&str, &[&str], &[&str])] = &[
    // Mobilità e allungamento prima di tutto: i nomi contengono i muscoli ma non sono esercizi di forza.
    (STRETCH, &["allungament", "stretching", "mobilita", "cobra", "gatto", "thread the needle", "foam", "rullo su", "rullo sul", "rullo sui", "rullo per", "piegamento in avanti", "toccare le punte", "world s greatest", "posizione del bambino", "saluto al sole", "farfalla", "piccione", "couch stretch", "frog stretch", "cane a testa", "mezza cavalletta", "incrocio da sdraiato", "scorpione", "posizione a piramide", "ginocchio sul lato", "guardare il soffitto", "tocca talloni", "tocca punta", "rullo sotto"], &[]),
    ("olimpico", &["clean", "snatch", "strappo", "jerk", "slancio olimpico", "power partials"], &["scrollata", "scrollate"]),
    ("swing", &["swing"], &[]),
    ("scrollate", &["scrollat", "shrug"], &[]),
    ("trasporto", &["contadino", "farmer", "carry", "rickshaw", "slitta", "prowler", "funi", "ribaltamento", "pneumatico", "trascinamento", "trasporto", "carico del", "yoke", "atlas", "log lift", "pietra", "salita alla fune"], &[]),
    ("vogatore", &["vogatore", "rowing machine", "remoergometro"], &[]),
    ("bici", &["cyclette", "spinning", "bicicletta", "ciclismo", "bike"], &[]),
    ("salto", &["salto", "jump", "burpee", "skip", "jumping", "box jump", "corda per saltare", "wall ball", "lancio sopra", "lancio al petto", "lancio rotatorio", "slam", "salti", "balzo", "balzi", "double under", "salita sul box", "calci ai glutei", "talloni ai glutei", "carioca", "pattinaggio", "passaggio al petto", "schianto", "lancio", "jackknife", "passi incrociati", "salita sul"], &[]),
    ("corsa", &["corsa", "tapis", "sprint", "camminata", "escursion", "navetta", "ginocchia alte", "ellittica", "mountain climber", "passo", "stair", "step mill", "step aerobico", "ski erg", "nuoto", "shadow boxing", "accelerazione"], &["contadino", "laterale", "affond", "slitta", "all indietro con slitta"]),
    ("dip", &["dip", "appoggio agli anelli"], &["ginocchia", "gambe"]),
    ("trazioni", &["trazion", "pull up", "pullup", "chin up", "muscle up", "sospensione", "body up", "otis up", "skin the cat", "typewriter"], &[]),
    ("lat_machine", &["lat machine", "pulldown", "pull down", "lat pull", "pulldown"], &[]),
    ("pullover", &["pullover"], &[]),
    ("rematore_seduto", &["pulley", "rematore alla macchina", "rematore ai cavi", "rematore seduto", "rematore a leva", "rematore alla cinghia", "low row", "rematore con maniglia", "rematore al cavo", "rematore agli anelli", "rematore alle cinghie"], &[]),
    ("rematore", &["rematore", "t bar", "row", "shotgun", "gorilla", "pendlay", "seal row"], &[]),
    ("face_pull", &["face pull", "pec deck inverso", "alzate posteriori", "alzata posteriore", "tirata al mento", "tirata alta", "reverse fly", "y raise", "y fly", "sumo high pull", "t fly", "scaption", "car drivers", "tirata laterale"], &[]),
    ("alzate_frontali", &["alzata frontale", "alzate frontali", "alzata ai cavi bassi", "alzata al cavo", "alzate laterali e frontali"], &[]),
    ("alzate_laterali", &["alzata laterale", "alzate laterali", "aperture", "circonduzion", "extrarotazione", "intrarotazione", "alzata a t", "alzata con", "alzate a braccia tese", "alzata ai cavi"], &[]),
    ("lento_avanti", &["lento avanti", "military", "arnold", "push press", "shoulder press", "overhead press", "spinta sopra la testa", "bradford", "halo", "lento dietro", "lento con", "devil press", "cuban press", "see saw", "seesaw", "para press", "bent press", "bottoms up"], &[]),
    ("croci", &["croci", "pec deck", "chest fly", "crossover", "spinta isometrica del petto", "flessioni laterali ai cavi"], &[]),
    ("piegamenti", &["piegament", "flession", "push up", "pushup", "pike", "planche"], &["pike alla sbarra", "pike alle cinghie"]),
    ("panca_inclinata", &["inclinat", "incline", "landmine press"], &["curl", "tricipit", "alzat", "rematore", "croci", "calf", "crunch", "estension", "pullover", "piegament", "ginocchia", "sollevamento", "pulldown", "tirata"]),
    ("panca_piana", &["panca", "chest press", "bench", "floor press", "pin press", "spinta del petto", "spinte al petto", "spinta ai cavi", "spinta a terra", "spinte ai cavi", "jm press", "declinat"], &["curl", "rematore", "alzat", "crunch", "estension", "pullover", "ginocchia", "sollevamento", "good morning", "stacco", "squat", "calf", "romana", "croci", "trazion"]),
    ("curl", &["curl", "zottman", "supinazione", "scott", "polsi", "wrist"], &["leg curl", "nordic", "lombare", "femorali", "gambe", "interno", "glute ham", "ponte"]),
    ("tricipiti_cavo", &["pushdown", "push down", "tricipiti ai cavi", "tricipiti alle cinghie", "tricipiti alla macchina", "tricipiti con elastico", "kickback", "tricipiti a un braccio ai cavi", "tricipiti ai cavi"], &[]),
    ("tricipiti_testa", &["french", "skull", "tricipiti", "estensioni sopra la testa", "estensione sopra la testa", "tricipiti sdraiato", "jm"], &[]),
    ("stacco", &["stacco", "deadlift", "good morning", "rack pull", "rdl", "estensione inversa", "estensioni lombari", "romana", "iperestensione", "hinge", "stiff", "curl lombare", "pull through"], &["kickback"]),
    ("leg_curl", &["leg curl", "femorali", "nordic", "glute ham", "ham curl", "curl femoral", "curl interno", "scivolament", "curl delle gambe", "leg curl"], &["allungament"]),
    ("hip_thrust", &["hip thrust", "ponte", "glute bridge", "retroversione", "bridge", "spinta del bacino", "sollevamento bacino"], &[]),
    ("slanci_gamba", &["slanci", "kickback glutei", "abduct", "adduct", "clamshell", "fire hydrant", "camminata laterale", "squat laterale a gamba", "gamba laterale", "donkey", "scalciata", "slancio della gamba", "abduzion", "adduzion", "monster walk", "sollevamenti laterali della gamba", "cerchi con l anca", "cerchi con le ginocchia", "estensione dell anca", "estensione d anca"], &[]),
    ("leg_extension", &["leg extension", "estensioni gamba", "estensione della gamba", "estensione del quadricipite", "estensioni del quadricipite", "sissy"], &[]),
    ("pressa", &["pressa", "leg press", "hack squat", "squat alla macchina", "squat sdraiato"], &[]),
    ("affondi", &["affond", "lunge", "bulgaro", "split squat", "salita sul gradino", "step up", "gradino", "cosacco", "pistol", "squat a una gamba", "squat su una gamba", "squat a gamba"], &[]),
    ("squat", &["squat", "front squat", "goblet", "thruster", "sit to stand", "alzata dalla sedia"], &[]),
    ("calf", &["calf", "polpacc", "sulle punte", "gemelli", "tibiale"], &["allungament"]),
    ("sollevamento_gambe", &["sollevamento gamb", "sollevamento ginocchia", "ginocchia al petto", "leg raise", "knee raise", "pike alla sbarra", "pike alle cinghie", "toes to bar", "v up", "gambe alla sbarra", "gomito al ginocchio", "battiti di gambe", "forbici", "slanci frontali della gamba", "flutter", "bicicletta", "tergicristalli"], &["salto"]),
    ("rotazioni", &["rotazion", "russian", "pallof", "windmill", "woodchop", "taglio", "flessioni laterali", "flessione laterale", "side bend", "inclinazione laterale", "torsion", "twist", "wood chop", "rotary", "colpi con mazza", "landmine 180", "otto con kettlebell", "giro del mondo", "giri del mondo", "cable lift", "judo flip", "spell caster"], &[]),
    ("plank", &["plank", "dead bug", "bear plank", "bird dog", "dragon flag", "hollow", "isometric", "equilibrio", "ab wheel", "ab roller", "ruota", "rullo addominali", "cocoons", "body saw", "tavoletta", "abbraccia la palla", "scalatore", "rollout", "l sit", "v sit", "bandiera umana", "front lever", "back lever", "arch hold", "superman", "bear crawl", "inchworm", "groiners", "verticale", "fallout", "butt up"], &[]),
    ("crunch", &["crunch", "sit up", "situp", "addominal", "ab ", "reverse crunch", "inverso", "declinato", "estensione del busto", "curl up"], &[]),
];

/// Figura tipica di ogni muscolo, usata come ripiego quando nessuna regola scatta.
const BY_MUSCLE: &[(&str, &str)] = &[
    ("Petto", "panca_piana"), ("Schiena", "rematore"), ("Spalle", "lento_avanti"), ("Bicipiti", "curl"), ("Tricipiti", "tricipiti_cavo"),
    ("Quadricipiti", "squat"), ("Femorali", "stacco"), ("Glutei", "hip_thrust"), ("Polpacci", "calf"), ("Addome", "crunch"),
    ("Avambracci", "curl"), ("Trapezi", "scrollate"),
];

/// Figura di un esercizio e se viene da una regola (`true`) o dal ripiego (`false`).
pub fn figure_of(name: &str, muscle: &str, kind: &str) -> (&'static str, bool) {
    let n = format!(" {}", norm(name));
    for (figure, any, none) in compiled() {
        if any.iter().any(|w| n.contains(w.as_str())) && !none.iter().any(|w| n.contains(w.as_str())) {
            return (figure, true);
        }
    }
    let fallback = match kind {
        "mobility" => STRETCH,
        "cardio" => "corsa",
        _ => BY_MUSCLE.iter().find(|(m, _)| *m == muscle).map_or("salto", |(_, f)| f),
    };
    (fallback, false)
}

type Compiled = Vec<(&'static str, Vec<String>, Vec<String>)>;

/// Le regole con le parole già normalizzate e precedute da uno spazio (inizio di parola): si prepara una volta sola.
fn compiled() -> &'static Compiled {
    static C: std::sync::OnceLock<Compiled> = std::sync::OnceLock::new();
    C.get_or_init(|| {
        let prep = |ws: &[&str]| ws.iter().map(|w| format!(" {}", norm(w))).collect::<Vec<_>>();
        RULES.iter().map(|(f, any, none)| (*f, prep(any), prep(none))).collect()
    })
}

/// `needle` normalizzato presente nel nome come parola o inizio di parola (così «polsi» non scatta dentro «polsini»,
/// ma «trazion» trova «trazioni»). Le sequenze di più parole devono comparire intere.
fn has(haystack: &str, needle: &str) -> bool {
    let nd = norm(needle);
    let padded = format!(" {haystack}");
    padded.contains(&format!(" {nd}"))
}

/// Gli attrezzi precisi che servono a un esercizio. Vuoto = corpo libero senza attrezzi.
pub fn gear_of(name: &str, equipment: &str) -> Vec<&'static str> {
    let n = norm(name);
    let mut g: Vec<&'static str> = Vec::new();
    fn add(g: &mut Vec<&'static str>, x: &'static str) { if !g.contains(&x) { g.push(x) } }
    match equipment {
        "Bilanciere" => add(&mut g, "Bilanciere"),
        "Manubri" => add(&mut g, "Manubri"),
        "Kettlebell" => add(&mut g, "Kettlebell"),
        "Cavi" => add(&mut g, "Cavi"),
        "Elastici" => add(&mut g, "Elastici"),
        "Macchina" => add(&mut g, "Macchine"),
        _ => {}
    }
    let any = |ws: &[&str]| ws.iter().any(|w| has(&n, w));
    if any(&["multipower"]) { add(&mut g, "Multipower"); g.retain(|x| *x != "Macchine"); }
    if any(&["barra ez", "barra e z"]) { add(&mut g, "Barra EZ"); g.retain(|x| *x != "Bilanciere"); }
    if any(&["trap bar", "barra esagonale"]) { add(&mut g, "Trap bar"); g.retain(|x| *x != "Bilanciere"); }
    if any(&["panca", "su panca", "alla panca", "romana"]) && equipment != "Corpo libero" { add(&mut g, "Panca"); }
    if any(&["trazion", "sbarra", "pull up", "chin up", "muscle up", "sospensione", "toes to bar", "body up", "typewriter", "skin the cat"]) { add(&mut g, "Sbarra per trazioni"); }
    if any(&["parallele", "dip"]) { add(&mut g, "Parallele"); }
    if any(&["anelli", "cinghie", "trx", "cinghia"]) { add(&mut g, "Anelli e cinghie"); }
    if any(&["box", "gradino", "step up", "salto sul"]) { add(&mut g, "Box o gradino"); }
    if any(&["palla medica", "wall ball", "slam", "lancio"]) { add(&mut g, "Palla medica"); }
    else if any(&["palla", "fitball", "swiss ball"]) { add(&mut g, "Palla fitness"); }
    if any(&["slitta", "prowler"]) { add(&mut g, "Slitta"); }
    if any(&["landmine"]) { add(&mut g, "Landmine"); }
    if any(&["corda per saltare", "salto con la corda"]) { add(&mut g, "Corda per saltare"); }
    if any(&["cyclette", "spinning", "bicicletta"]) { add(&mut g, "Cyclette"); }
    if any(&["tapis", "ellittica", "vogatore"]) { add(&mut g, "Cardio machine"); }
    if equipment == "Altro" && g.is_empty() { add(&mut g, "Altri accessori"); }
    g
}

/// Attrezzi precisi, con un'etichetta, per la scelta granulare. L'ordine è quello della schermata.
pub const GEAR: [(&str, &str); 22] = [
    ("Bilanciere", "Bilanciere"), ("Barra EZ", "Barra EZ"), ("Trap bar", "Trap bar"), ("Manubri", "Manubri"), ("Kettlebell", "Kettlebell"),
    ("Cavi", "Cavi e carrucole"), ("Macchine", "Macchine guidate"), ("Multipower", "Multipower"), ("Panca", "Panca"),
    ("Sbarra per trazioni", "Sbarra per trazioni"), ("Parallele", "Parallele"), ("Anelli e cinghie", "Anelli o TRX"),
    ("Elastici", "Elastici"), ("Box o gradino", "Box o gradino"), ("Palla medica", "Palla medica"), ("Palla fitness", "Palla fitness"),
    ("Slitta", "Slitta"), ("Landmine", "Landmine"), ("Corda per saltare", "Corda per saltare"),
    ("Cyclette", "Cyclette"), ("Cardio machine", "Tapis, ellittica, vogatore"), ("Altri accessori", "Altri accessori"),
];

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rules_pick_the_expected_figure_for_well_known_exercises() {
        let cases = [
            ("Panca piana", "Petto", "panca_piana"), ("Panca inclinata manubri", "Petto", "panca_inclinata"), ("Chest press", "Petto", "panca_piana"),
            ("Piegamenti sulle braccia", "Petto", "piegamenti"), ("Croci con manubri", "Petto", "croci"), ("Pec deck", "Petto", "croci"),
            ("Trazioni alla sbarra", "Schiena", "trazioni"), ("Lat machine", "Schiena", "lat_machine"), ("Rematore con bilanciere", "Schiena", "rematore"),
            ("Pulley", "Schiena", "rematore_seduto"), ("Stacco da terra", "Schiena", "stacco"), ("Stacco rumeno", "Femorali", "stacco"),
            ("Lento avanti con bilanciere", "Spalle", "lento_avanti"), ("Alzate laterali", "Spalle", "alzate_laterali"), ("Face pull", "Spalle", "face_pull"),
            ("Curl con bilanciere", "Bicipiti", "curl"), ("Curl a martello", "Bicipiti", "curl"), ("Estensioni tricipiti ai cavi", "Tricipiti", "tricipiti_cavo"),
            ("French press con bilanciere", "Tricipiti", "tricipiti_testa"), ("Dip alle parallele", "Tricipiti", "dip"),
            ("Squat", "Quadricipiti", "squat"), ("Front squat", "Quadricipiti", "squat"), ("Goblet squat", "Quadricipiti", "squat"), ("Pressa", "Quadricipiti", "pressa"),
            ("Affondi", "Quadricipiti", "affondi"), ("Squat bulgaro", "Quadricipiti", "affondi"), ("Leg extension", "Quadricipiti", "leg_extension"),
            ("Leg curl", "Femorali", "leg_curl"), ("Nordic curl", "Femorali", "leg_curl"), ("Hip thrust con bilanciere", "Glutei", "hip_thrust"),
            ("Ponte glutei", "Glutei", "hip_thrust"), ("Calf in piedi alla macchina", "Polpacci", "calf"), ("Crunch a terra", "Addome", "crunch"),
            ("Plank", "Addome", "plank"), ("Ginocchia al petto alla sbarra", "Addome", "sollevamento_gambe"), ("Pallof press", "Addome", "rotazioni"),
            ("Swing con kettlebell", "Glutei", "swing"), ("Camminata del contadino", "Altro", "trasporto"), ("Burpee", "Altro", "salto"),
            ("Tapis roulant", "Altro", "corsa"), ("Cyclette", "Altro", "bici"), ("Vogatore", "Altro", "vogatore"), ("Gatto e mucca", "Schiena", "allungamento"),
            ("Scrollate con manubri", "Spalle", "scrollate"), ("Pullover con manubrio", "Petto", "pullover"),
        ];
        for (name, muscle, want) in cases {
            let (got, exact) = figure_of(name, muscle, if want == "allungamento" { "mobility" } else { "strength" });
            assert_eq!(got, want, "«{name}»");
            assert!(exact, "«{name}» doveva venire da una regola");
        }
    }

    #[test]
    fn every_rule_names_a_known_figure() {
        for (f, _, _) in RULES { assert!(*f == STRETCH || FIGURES.contains(f), "figura sconosciuta: {f}"); }
        for (_, f) in BY_MUSCLE { assert!(FIGURES.contains(f), "{f}"); }
    }

    #[test]
    fn fallback_follows_the_muscle() {
        assert_eq!(figure_of("Esercizio inventato", "Petto", "strength"), ("panca_piana", false));
        assert_eq!(figure_of("Esercizio inventato", "Polpacci", "strength"), ("calf", false));
        assert_eq!(figure_of("Esercizio inventato", "Altro", "mobility"), (STRETCH, false));
        assert_eq!(figure_of("Esercizio inventato", "Altro", "cardio"), ("corsa", false));
    }

    #[test]
    fn gear_distinguishes_bench_and_bar() {
        assert_eq!(gear_of("Panca piana", "Bilanciere"), vec!["Bilanciere", "Panca"]);
        assert_eq!(gear_of("Trazioni alla sbarra", "Corpo libero"), vec!["Sbarra per trazioni"]);
        assert_eq!(gear_of("Squat al multipower", "Macchina"), vec!["Multipower"]);
        assert!(gear_of("Plank", "Corpo libero").is_empty());
        assert_eq!(gear_of("Curl con barra EZ a presa stretta", "Bilanciere"), vec!["Barra EZ"]);
    }
}
