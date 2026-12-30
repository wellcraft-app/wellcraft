//! Catalogo alimenti offline (PRI-1): `foods.sqlite` nel bundle, in sola lettura su una connessione propria.
//! Lo genera `data/scripts/build_foods.py` da USDA FoodData Central (CC0).
//! Un alimento del catalogo entra nei dati della persona solo quando viene scelto (`catalog.adopt`),
//! così diario ed esportazioni non dipendono dal catalogo.

use crate::store::{i, opt_i, opt_s, row, rows, s};
use crate::{Area, CoreError, CoreResult};
use rusqlite::{Connection, OpenFlags};
use serde_json::{json, Value};
use std::sync::Mutex;

pub const AREA: Area = Area {
    name: "catalog",
    migrations: &["CREATE TABLE catalog_adopted (catalog_id INTEGER PRIMARY KEY, food_id INTEGER NOT NULL);"],
    tables: &["catalog_adopted"],
    handle,
    summary: |_, _| Ok(Value::Null),
    seed_demo: |_| Ok(()),
};

static CATALOG: Mutex<Option<Connection>> = Mutex::new(None);

/// Il catalogo si legge soltanto: un errore a metà di una ricerca non lo lascia in uno stato sbagliato.
fn open_catalog() -> std::sync::MutexGuard<'static, Option<Connection>> {
    CATALOG.lock().unwrap_or_else(|e| e.into_inner())
}

fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        // { path } → { count }
        "open" => {
            let cat = open_file(s(a, "path")?)?;
            let count: i64 = cat.query_row("SELECT COUNT(*) FROM catalog", [], |r| r.get(0))?;
            *open_catalog() = Some(cat);
            Ok(json!({ "count": count }))
        }
        // { q, limit? } → alimenti del catalogo; elenco vuoto se il catalogo non è aperto.
        "search" => match open_catalog().as_ref() {
            Some(cat) => Ok(json!(search_in(cat, &opt_s(a, "q").unwrap_or_default(), opt_i(a, "limit").unwrap_or(30))?)),
            None => Ok(json!([])),
        },
        // { id } (id del catalogo) → { food_id }
        "adopt" => match open_catalog().as_ref() {
            Some(cat) => Ok(json!({ "food_id": adopt_in(conn, cat, i(a, "id")?)? })),
            None => Err(CoreError::new("no_catalog", "Il catalogo alimenti non è disponibile.")),
        },
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: catalog.{cmd}"))),
    }
}

/// Fa lavorare `f` sul catalogo aperto, se c'è.
pub(crate) fn with<T>(f: impl FnOnce(Option<&Connection>) -> T) -> T {
    f(open_catalog().as_ref())
}

pub fn open_file(path: &str) -> CoreResult<Connection> {
    Ok(Connection::open_with_flags(path, OpenFlags::SQLITE_OPEN_READ_ONLY)?)
}

/// Aggiunge in coda agli alimenti della persona quelli del catalogo (usata da `nutrition.foods.search`).
pub(crate) fn append_matches(conn: &Connection, q: &str, list: &mut Vec<Value>) -> CoreResult<()> {
    match open_catalog().as_ref() {
        Some(cat) => append_from(conn, cat, q, list),
        None => Ok(()),
    }
}

fn append_from(conn: &Connection, cat: &Connection, q: &str, list: &mut Vec<Value>) -> CoreResult<()> {
    for x in search_in(cat, q, 40)? {
        // Già adottato e già in elenco: non si ripete.
        let own: Option<i64> = adopted(conn, x["catalog_id"].as_i64().unwrap_or(0))?;
        // Né si propone una voce con lo stesso nome di un alimento della persona.
        let name = norm(x["name"].as_str().unwrap_or_default());
        let same_name = list.iter().any(|f| f["id"].is_i64() && norm(f["name"].as_str().unwrap_or_default()) == name);
        if !same_name && !own.is_some_and(|id| list.iter().any(|f| f["id"].as_i64() == Some(id))) {
            list.push(x);
        }
    }
    Ok(())
}

/// Minuscole senza accenti, solo lettere e cifre separate da spazi (come la colonna `norm`).
pub(crate) fn norm(q: &str) -> String {
    let plain: String = q
        .to_lowercase()
        .chars()
        .map(|c| match c {
            'à' | 'á' | 'â' | 'ä' => 'a',
            'è' | 'é' | 'ê' | 'ë' => 'e',
            'ì' | 'í' | 'î' | 'ï' => 'i',
            'ò' | 'ó' | 'ô' | 'ö' => 'o',
            'ù' | 'ú' | 'û' | 'ü' => 'u',
            'ñ' => 'n',
            c if c.is_alphanumeric() => c,
            _ => ' ',
        })
        .collect();
    plain.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Grafie e sinonimi che la persona scrive al posto del nome del catalogo (parole già senza accenti).
const SYNONYMS: &[(&str, &str)] = &[
    ("musli", "muesli"), ("mueslis", "muesli"), ("yoghurt", "yogurt"), ("jogurt", "yogurt"), ("yogourt", "yogurt"),
    ("capuccino", "cappuccino"), ("cappucino", "cappuccino"), ("croissant", "cornetto"), ("expresso", "espresso"),
    ("cafe", "caffe"), ("the", "te"), ("marmellate", "marmellata"),
];

/// La parola com'è scritta più le forme che può avere al singolare o con un'altra grafia: «mele» → mela, «uova» → uovo.
fn variants(w: &str) -> Vec<String> {
    let mut v = vec![w.to_string()];
    if let Some((_, to)) = SYNONYMS.iter().find(|(from, _)| *from == w) {
        if *to != w {
            v.push((*to).to_string());
        }
    }
    let n = w.chars().count();
    if w == "uova" {
        v.push("uovo".into());
    } else if n >= 4 {
        let mut cut = w.chars();
        cut.next_back();
        let stem = cut.as_str(); // senza l'ultima lettera, che in altri alfabeti occupa più di un byte
        if w.ends_with("chi") || w.ends_with("ghi") {
            v.push(format!("{stem}o"));
        } else if w.ends_with('i') {
            v.extend([format!("{stem}o"), format!("{stem}a"), format!("{stem}e")]);
        } else if w.ends_with("che") || w.ends_with("ghe") {
            v.push(format!("{}a", &w[..w.len() - 2]));
        } else if w.ends_with('e') {
            v.push(format!("{stem}a"));
        } else if let Some(root) = w.strip_suffix("ies") {
            v.push(format!("{root}y")); // inglese: berries → berry
        } else if w.ends_with('s') && !w.ends_with("ss") {
            v.push(stem.to_string()); // inglese: eggs → egg
        } else if let Some(root) = w.strip_suffix('y') {
            v.push(format!("{root}ies")); // inglese: strawberry → strawberries
        }
    }
    v.dedup();
    v
}

/// Ordine: nome o nome di ricerca esatto, tutte le parole intere nel nome, alimenti comuni, nome che inizia così, nomi corti.
/// Plurali, grafie e sinonimi contano come la parola scritta («mele» trova «Mela, cruda»).
pub fn search_in(cat: &Connection, q: &str, limit: i64) -> CoreResult<Vec<Value>> {
    let q = norm(q);
    let words: Vec<Vec<String>> = q.split(' ').filter(|w| !w.is_empty()).map(variants).collect();
    if words.is_empty() {
        return Ok(Vec::new());
    }
    // Ogni parola è un prefisso fra virgolette: ciò che scrive la persona non è sintassi FTS5.
    let matcher = words
        .iter()
        .map(|vs| format!("({})", vs.iter().map(|w| format!("\"{w}\"*")).collect::<Vec<_>>().join(" OR ")))
        .collect::<Vec<_>>()
        .join(" AND ");
    // Nome inglese: i cataloghi costruiti prima non hanno la colonna; con sole lettere singole non cambierebbe l'ordine.
    let letters = words.iter().all(|vs| vs[0].chars().count() == 1);
    let label = if !letters && cat.prepare("SELECT norm_en FROM catalog LIMIT 0").is_ok() { "c.norm_en" } else { "''" };
    // Lettura diretta, senza passare da JSON: con una lettera sola le righe sono migliaia.
    let mut stmt = cat.prepare(&format!(
        "SELECT c.id, c.norm, c.keys, c.rank, length(c.name), {label} FROM catalog_fts JOIN catalog c ON c.id = catalog_fts.rowid WHERE catalog_fts MATCH ?1"
    ))?;
    type Found = (i64, String, String, i64, i64, String);
    let found: Vec<Found> = stmt.query_map([matcher], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?)))?.collect::<Result<_, _>>()?;
    // Chiave d'ordine: più piccola = prima.
    let phrases: Vec<String> = {
        let mut out = vec![String::new()];
        for vs in &words {
            out = out.iter().flat_map(|p| vs.iter().map(move |w| if p.is_empty() { w.clone() } else { format!("{p} {w}") })).take(16).collect();
        }
        out
    };
    let mut scored: Vec<((u8, u8, i64, u8, i64), i64)> = found
        .iter()
        .map(|(id, italian_name, keys, rank, len, label)| {
            // Punteggio di un nome: lo stesso per quello italiano e per quello inglese, vale il migliore.
            let score = |nm: &str| {
                let exact = phrases.iter().any(|p| nm == p || keys.split('|').any(|k| k == p));
                let whole = words.iter().filter(|vs| vs[0].chars().count() > 1).all(|vs| vs.iter().any(|w| nm.split(' ').any(|n| n == w)));
                let starts = words[0].iter().any(|w| nm.split(' ').next() == Some(w.as_str()));
                let prefix = phrases.iter().any(|p| nm.starts_with(p.as_str()));
                (!exact as u8, !whole as u8, *rank, !(starts || prefix) as u8, *len)
            };
            let italian = score(italian_name);
            // Se il nome italiano ha già tutte le parole intere, quello inglese non serve.
            (if label.is_empty() || italian.1 == 0 { italian } else { italian.min(score(label)) }, *id)
        })
        .collect();
    scored.sort_by(|a, b| a.0.cmp(&b.0).then(a.1.cmp(&b.1)));
    scored.truncate(limit.clamp(1, 100) as usize);
    // Una lettura sola per tutte le righe: prepararne una per alimento costava più della ricerca.
    let ids = scored.iter().map(|(_, id)| id.to_string()).collect::<Vec<_>>().join(",");
    let mut read: std::collections::HashMap<i64, Value> = rows(
        cat,
        &format!("SELECT id, name, category, source, kcal, protein, carbs, fat, fiber, sugar, saturated, salt, portion_g, portion_name FROM catalog WHERE id IN ({ids})"),
        [],
    )?
    .into_iter()
    .filter_map(|x| Some((x["id"].as_i64()?, x)))
    .collect();
    let mut out = Vec::with_capacity(scored.len());
    for (_, id) in scored {
        let mut x = read.remove(&id).ok_or_else(|| CoreError::not_found("alimento del catalogo"))?;
        let g = x["portion_g"].as_f64().filter(|p| *p > 0.0).unwrap_or(100.0);
        x["catalog_id"] = json!(id);
        // Non numerico: non si confonde con gli id degli alimenti della persona.
        x["id"] = json!(format!("usda:{id}"));
        x["default_g"] = json!(g);
        crate::nutrition::default_values(&mut x, g);
        x["recipe_id"] = Value::Null;
        out.push(x);
    }
    Ok(out)
}

/// L'alimento della persona già creato da questa voce del catalogo, se esiste ancora.
fn adopted(conn: &Connection, catalog_id: i64) -> CoreResult<Option<i64>> {
    Ok(rows(conn, "SELECT f.id FROM catalog_adopted a JOIN foods f ON f.id = a.food_id WHERE a.catalog_id = ?1", [catalog_id])?
        .first()
        .and_then(|r| r["id"].as_i64()))
}

pub fn adopt_in(conn: &Connection, cat: &Connection, catalog_id: i64) -> CoreResult<i64> {
    if let Some(id) = adopted(conn, catalog_id)? {
        return Ok(id);
    }
    let c = row(cat, "SELECT * FROM catalog WHERE id = ?1", [catalog_id], "alimento del catalogo")?;
    let tx = conn.unchecked_transaction()?;
    let n = |k: &str| c[k].as_f64();
    tx.execute(
        "INSERT INTO foods (name, kcal, protein, carbs, fat, fiber, sugar, saturated, salt, portion_g, portion_name, source, custom) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,0)",
        rusqlite::params![c["name"].as_str(), n("kcal"), n("protein"), n("carbs"), n("fat"), n("fiber"), n("sugar"), n("saturated"), n("salt"), n("portion_g"), c["portion_name"].as_str(), c["source"].as_str()],
    )?;
    let food_id = tx.last_insert_rowid();
    tx.execute("INSERT OR REPLACE INTO catalog_adopted (catalog_id, food_id) VALUES (?1, ?2)", (catalog_id, food_id))?;
    tx.commit()?;
    Ok(food_id)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{dispatch, store};

    /// Il catalogo vero, quello che finisce nell'app.
    fn catalog() -> Connection {
        open_file(concat!(env!("CARGO_MANIFEST_DIR"), "/../apple/App/foods.sqlite")).unwrap()
    }

    #[test]
    fn common_words_find_sensible_foods() {
        let cat = catalog();
        for (q, first) in [("pollo", "Pollo"), ("riso", "Riso"), ("banana", "Banana"), ("yogurt greco", "Yogurt greco"), ("Banàna", "Banana")] {
            let found = search_in(&cat, q, 10).unwrap();
            assert!(found[0]["name"].as_str().unwrap().starts_with(first), "{q}: {}", found[0]["name"]);
        }
        assert!(!search_in(&cat, "chicken breast", 10).unwrap().is_empty());
        assert!(!search_in(&cat, "uova", 10).unwrap().is_empty());
    }

    /// Con l'app in inglese si cerca il nome che si legge sullo schermo; il nome in archivio resta quello italiano.
    #[test]
    fn foods_are_found_by_their_english_name() {
        let cat = catalog();
        for (q, want) in [
            ("chicken breast", "Petto di pollo, crudo"), ("chicken", "Petto di pollo, crudo"), ("milk", "Latte intero"), ("egg", "Uovo intero, crudo"), ("eggs", "Uovo intero, crudo"),
            ("strawberry", "Fragole"), ("strawberries", "Fragole"), ("olive oil", "Olio d'oliva (anche extravergine)"), ("rice cakes", "Gallette di riso"), ("cured pork loin", "Lonza stagionata"),
            ("greek yogurt", "Yogurt greco bianco scremato"), ("peanut butter", "Burro di arachidi"), ("bread", "Pane di frumento"),
        ] {
            let got = search_in(&cat, q, 5).unwrap().first().map(|x| x["name"].as_str().unwrap().to_string()).unwrap_or_default();
            assert_eq!(got, want, "{q}");
        }
        let missing: i64 = cat.query_row("SELECT COUNT(*) FROM catalog WHERE label_en = ''", [], |r| r.get(0)).unwrap();
        assert_eq!(missing, 0);
    }

    #[test]
    fn breakfast_and_shopping_words_find_the_right_food() {
        let cat = catalog();
        let first = |q: &str| search_in(&cat, q, 5).unwrap().first().map(|x| x["name"].as_str().unwrap().to_string()).unwrap_or_default();
        for (q, want) in [
            ("muesli", "Muesli"), ("musli", "Muesli"), ("müsli", "Muesli"), ("cornflakes", "Fiocchi di mais (cornflakes)"), ("corn flakes", "Fiocchi di mais (cornflakes)"),
            ("cereali", "Fiocchi di mais (cornflakes)"), ("granola", "Granola"), ("penne", "Pasta di semola, cruda"), ("pasta", "Pasta di semola, cruda"), ("burro d'arachidi", "Burro di arachidi"),
            ("spaghetti", "Pasta di semola, cruda"), ("mele", "Mela, cruda"), ("mela", "Mela, cruda"), ("uova", "Uovo di gallina, intero"),
            ("acqua", "Acqua naturale"), ("tè", "Tè nero"), ("pane", "Pane italiano"), ("riso", "Riso bianco, crudo"), ("cetrioli", "Cetrioli, crudi"),
            ("pomodori", "Pomodori, crudi"), ("yoghurt", "Yogurt"), ("skyr", "Skyr"), ("kefir", "Kefir"), ("merendine", "Merendina"),
            ("cotoletta", "Cotoletta"), ("fesa di tacchino", "Fesa di tacchino"), ("panna da cucina", "Panna da cucina"), ("tramezzino", "Tramezzino"),
        ] {
            assert!(first(q).starts_with(want), "{q}: {}", first(q));
        }
        // I plurali trovano il singolare del catalogo e viceversa.
        assert!(!search_in(&cat, "zucchina", 5).unwrap().is_empty());
        assert!(!search_in(&cat, "biscotto", 5).unwrap().is_empty());
        assert!(!search_in(&cat, "fagiolo", 5).unwrap().is_empty());
    }

    /// Stampa i primi tre risultati di ogni ricerca di un file (una per riga): `WC_QUERIES=file cargo test print_searches -- --ignored --nocapture`.
    #[test]
    #[ignore]
    fn print_searches() {
        let cat = catalog();
        for q in std::fs::read_to_string(std::env::var("WC_QUERIES").unwrap()).unwrap().lines().filter(|l| !l.is_empty()) {
            let names: Vec<String> = search_in(&cat, q, 3).unwrap().iter().map(|x| x["name"].as_str().unwrap().to_string()).collect();
            println!("{q:24} -> {names:?}");
        }
    }

    #[test]
    fn typed_text_is_never_query_syntax() {
        let cat = catalog();
        for q in ["d'oliva", "all-bran", "\"", "pollo AND (", "*", "   ", "NEAR"] {
            search_in(&cat, q, 10).unwrap();
        }
    }

    #[test]
    fn default_portions_stay_in_bounds() {
        let cat = catalog();
        let odd = rows(&cat, "SELECT name, portion_g FROM catalog WHERE portion_g IS NOT NULL AND (portion_g < 2 OR portion_g > 250)", []).unwrap();
        assert!(odd.is_empty(), "{odd:?}");
        let pieces = rows(&cat, "SELECT name FROM catalog WHERE portion_name IN ('pezzo', 'fetta', 'tazza', 'petto', 'filetto', 'lattina')", []).unwrap();
        assert!(pieces.is_empty(), "{pieces:?}");
        for (q, grams) in [("proteine del siero in polvere (whey)", 30.0), ("whisky", 40.0), ("caffè espresso", 30.0), ("latte intero in polvere", 25.0)] {
            assert_eq!(search_in(&cat, q, 1).unwrap()[0]["default_g"].as_f64(), Some(grams), "{q}");
        }
        for q in ["petto di pollo, crudo", "pollo arrosto, solo carne", "petto di pollo a fette"] {
            let g = search_in(&cat, q, 1).unwrap()[0]["default_g"].as_f64().unwrap();
            assert!((50.0..=150.0).contains(&g), "{q}: {g}");
        }
    }

    #[test]
    fn common_foods_come_first() {
        let cat = catalog();
        let names = |q: &str| search_in(&cat, q, 5).unwrap().iter().map(|x| x["name"].as_str().unwrap().to_string()).collect::<Vec<_>>();
        assert!(names("pollo").contains(&"Petto di pollo, crudo".to_string()), "{:?}", names("pollo"));
        assert_eq!(names("banana")[0], "Banana");
    }

    #[test]
    fn extended_catalog_is_big_and_keeps_the_hand_picked_foods() {
        let cat = catalog();
        let n: i64 = cat.query_row("SELECT COUNT(*) FROM catalog", [], |r| r.get(0)).unwrap();
        assert!(n >= 5000, "{n}");
        // Gli alimenti scelti a mano (rank 1 e 2 in data/foods_it.tsv) restano con lo stesso id e lo stesso nome.
        let tsv = std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../data/foods_it.tsv")).unwrap();
        let mut manual = 0;
        for line in tsv.lines().skip(1) {
            let f: Vec<&str> = line.split('\t').collect();
            if f.len() >= 4 && (f[3] == "1" || f[3] == "2") {
                let name: String = cat.query_row("SELECT name FROM catalog WHERE id = ?1", [f[0].parse::<i64>().unwrap()], |r| r.get(0)).unwrap();
                assert_eq!(name, f[2], "{}", f[0]);
                manual += 1;
            }
        }
        assert_eq!(manual, 1458);
    }

    #[test]
    fn italian_staples_are_found_in_the_extended_catalog() {
        let cat = catalog();
        let names = |q: &str| search_in(&cat, q, 8).unwrap().iter().map(|x| x["name"].as_str().unwrap().to_string()).collect::<Vec<_>>();
        assert!(names("ricotta")[0].starts_with("Ricotta"), "{:?}", names("ricotta"));
        // Voci italiane scritte da noi: nome vero, niente rimandi a cibi americani.
        assert_eq!(names("bresaola")[0], "Bresaola");
        assert_eq!(names("friselle")[0], "Friselle");
        for q in ["piadina", "taralli", "crescenza", "stracchino", "squacquerone", "mozzarella di bufala", "burrata", "speck", "coppa", "'nduja", "mortadella", "pane carasau", "pandoro", "panettone", "cornetto", "gallette di riso"] {
            let found = search_in(&cat, q, 1).unwrap();
            assert!(!found.is_empty() && found[0]["source"].as_str().unwrap().starts_with("WellCraft"), "{q}: {found:?}");
        }
        let own: i64 = cat.query_row("SELECT COUNT(*) FROM catalog WHERE source LIKE 'WellCraft%'", [], |r| r.get(0)).unwrap();
        assert!(own >= 150, "{own}");
        assert!(names("pasta integrale")[0].starts_with("Pasta integrale"), "{:?}", names("pasta integrale"));
        assert!(names("olio extravergine")[0].starts_with("Olio extravergine"), "{:?}", names("olio extravergine"));
        // Né marchi né rank 4: il catalogo ha solo alimenti generici e schede nostre.
        let ranks: i64 = cat.query_row("SELECT COUNT(*) FROM catalog WHERE rank > 3", [], |r| r.get(0)).unwrap();
        assert_eq!(ranks, 0);
        // Nessun nome con resti del formato di composizione.
        let odd = rows(&cat, "SELECT name FROM catalog WHERE name LIKE '%{%' OR name LIKE '%@%'", []).unwrap();
        assert!(odd.is_empty(), "{odd:?}");
    }

    #[test]
    fn names_have_no_english_words_and_portions_no_ounces_or_cups() {
        let cat = catalog();
        const ENGLISH: &[&str] = &["the", "with", "without", "and", "raw", "cooked", "boiled", "fresh", "frozen", "canned", "dry", "roasted",
            "chicken", "beef", "pork", "cheese", "milk", "bread", "unprepared", "prepared", "added", "salt", "whole", "plain", "flavored", "flavor",
            "from", "made", "cup", "cups", "oz", "ounce", "ounces", "tablespoon", "tablespoons", "teaspoon", "drained", "lean", "trimmed", "separable"];
        let names = rows(&cat, "SELECT id, name FROM catalog", []).unwrap();
        let mut bad = Vec::new();
        for n in &names {
            let name = n["name"].as_str().unwrap();
            // Forestierismi entrati nell'uso italiano.
            let plain = norm(name).replace("roast beef", "").replace("corned beef", "").replace("cottage cheese", "");
            if plain.split(' ').any(|w| ENGLISH.contains(&w)) {
                bad.push(name.to_string());
            }
        }
        assert!(bad.is_empty(), "{} nomi con parole inglesi: {:?}", bad.len(), &bad[..bad.len().min(15)]);
        let units = rows(&cat, "SELECT name FROM catalog WHERE portion_name IN ('tazza', 'cup', 'oz', 'once', 'oncia', 'tazze') OR portions LIKE '%\"tazza%' OR portions LIKE '%\"cup%' OR portions LIKE '%\"oz%' OR portions LIKE '%once%'", []).unwrap();
        assert!(units.is_empty(), "{units:?}");
    }

    #[test]
    fn search_stays_under_20_ms() {
        let cat = catalog();
        for q in ["a", "p", "po", "pol", "pollo", "riso", "yogurt greco", "c", "ch"] {
            // Basta un'esecuzione sotto la soglia: con la macchina carica le prime possono aspettare la CPU,
            // una ricerca davvero lenta invece non ci scende mai.
            let mut best = std::time::Duration::MAX;
            for attempt in 0..50 {
                let t = std::time::Instant::now();
                search_in(&cat, q, 100).unwrap();
                best = best.min(t.elapsed());
                if best.as_millis() < 20 {
                    break;
                }
                std::thread::sleep(std::time::Duration::from_millis(attempt));
            }
            println!("ricerca «{q}»: {best:?}");
            assert!(best.as_millis() < 20, "{q}: {best:?}");
        }
    }

    #[test]
    fn adopt_copies_once_and_again_after_a_reset() {
        let (conn, cat) = (store::open(":memory:").unwrap(), catalog());
        let hit = search_in(&cat, "banana", 1).unwrap()[0]["catalog_id"].as_i64().unwrap();
        let id = adopt_in(&conn, &cat, hit).unwrap();
        assert_eq!(adopt_in(&conn, &cat, hit).unwrap(), id);
        let food = dispatch(&conn, "nutrition.foods.get", &json!({ "id": id })).unwrap();
        assert_eq!(food["source"], "USDA FoodData Central (CC0)");
        assert_eq!(food["custom"], 0);
        dispatch(&conn, "system.reset_all", &json!({})).unwrap();
        adopt_in(&conn, &cat, hit).unwrap();
        assert_eq!(rows(&conn, "SELECT * FROM foods", []).unwrap().len(), 1);
        assert_eq!(adopt_in(&conn, &cat, -1).unwrap_err().code, "not_found");
    }

    // Senza il catalogo globale: gli altri test girano in parallelo.
    #[test]
    fn own_foods_come_first_and_adopted_ones_are_not_repeated() {
        let (conn, cat) = (store::open(":memory:").unwrap(), catalog());
        dispatch(&conn, "nutrition.foods.save", &json!({ "name": "Banana di prova", "kcal": 90 })).unwrap();
        let hit = search_in(&cat, "banana", 1).unwrap()[0]["catalog_id"].as_i64().unwrap();
        adopt_in(&conn, &cat, hit).unwrap();
        let mut list = dispatch(&conn, "nutrition.foods.search", &json!({ "q": "banana" })).unwrap().as_array().unwrap().clone();
        append_from(&conn, &cat, "banana", &mut list).unwrap();
        assert!(list[0]["id"].is_i64() && list[1]["id"].is_i64());
        assert_eq!(list.iter().filter(|f| f["name"] == "Banana").count(), 1);
        assert!(list.len() > 2);
    }

    #[test]
    fn a_catalog_food_with_the_same_name_as_your_own_is_not_listed() {
        let (conn, cat) = (store::open(":memory:").unwrap(), catalog());
        dispatch(&conn, "nutrition.foods.save", &json!({ "name": "Banana", "kcal": 90 })).unwrap();
        let mut list = dispatch(&conn, "nutrition.foods.search", &json!({ "q": "banana" })).unwrap().as_array().unwrap().clone();
        append_from(&conn, &cat, "banana", &mut list).unwrap();
        assert_eq!(list.iter().filter(|f| f["name"] == "Banana").count(), 1);
    }

    /// Una parola in un altro alfabeto, o con l'accento in fondo, si cerca come le altre.
    #[test]
    fn words_in_any_alphabet_can_be_searched() {
        for w in ["молоко", "γάλα", "牛奶牛奶", "purée", "café", "ééééi", "ééche", "éèsé"] {
            assert_eq!(variants(w)[0], w);
        }
    }
}
