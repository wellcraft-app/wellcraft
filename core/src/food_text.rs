//! Una frase su ciò che si è mangiato → voci con nome e quantità. Nessuna rete, nessun modello: regole fisse.

use serde_json::{json, Value};

fn number_word(w: &str) -> Option<f64> {
    Some(match w {
        "un" | "uno" | "una" | "un'" => 1.0,
        "due" => 2.0,
        "tre" => 3.0,
        "quattro" => 4.0,
        "cinque" => 5.0,
        "sei" => 6.0,
        "mezzo" | "mezza" | "½" => 0.5,
        _ => w.replace(',', ".").parse::<f64>().ok().filter(|x| x.is_finite() && *x > 0.0)?,
    })
}

/// Unità scritta → (campo, unità, fattore).
fn unit_word(w: &str) -> Option<(&'static str, &'static str, f64)> {
    Some(match w {
        "g" | "gr" | "gr." | "grammi" | "grammo" => ("grams", "", 1.0),
        "kg" | "chilo" | "chili" => ("grams", "", 1000.0),
        "hg" | "etto" | "etti" => ("grams", "", 100.0),
        "ml" | "millilitri" => ("amount", "ml", 1.0),
        "cl" => ("amount", "ml", 10.0),
        "l" | "litro" | "litri" => ("amount", "ml", 1000.0),
        "cucchiaio" | "cucchiai" => ("amount", "cucchiaio", 1.0),
        "cucchiaino" | "cucchiaini" => ("amount", "cucchiaino", 1.0),
        "pezzo" | "pezzi" => ("amount", "pezzo", 1.0),
        "porzione" | "porzioni" | "fetta" | "fette" | "vasetto" | "vasetti" | "tazza" | "tazze" | "bicchiere" | "bicchieri" | "piatto" | "piatti" | "ciotola" | "ciotole" | "manciata" => ("portions", "", 1.0),
        _ => return None,
    })
}

/// Una frase come «100 g di riso, due uova e una mela» → le voci che `diary.log_text` sa leggere.
/// Regole fisse, senza rete né modelli: separa, cerca una quantità, il resto è il nome.
pub(crate) fn parse_foods(text: &str) -> Vec<Value> {
    // Una virgola fra due cifre è un decimale, non una separazione.
    let chars: Vec<char> = text.to_lowercase().replace('’', "'").chars().collect();
    let mut clean = String::new();
    for (n, c) in chars.iter().enumerate() {
        let digit = |k: Option<&char>| k.is_some_and(|x| x.is_ascii_digit());
        let (before, after) = (n.checked_sub(1).and_then(|k| chars.get(k)), chars.get(n + 1));
        match c {
            ',' | '.' if digit(before) && digit(after) => clean.push('.'),
            ',' | ';' | '+' | '\n' | '.' => clean.push('\n'),
            // «100g» → «100 g»
            c if c.is_alphabetic() && digit(before) => {
                clean.push(' ');
                clean.push(*c);
            }
            c => clean.push(*c),
        }
    }
    for sep in [" e ", " con ", " poi ", " più "] {
        clean = clean.replace(sep, "\n");
    }
    let mut out = Vec::new();
    for part in clean.split('\n') {
        let mut words: Vec<&str> = part.split_whitespace().collect();
        while let Some(w) = words.first() {
            let skip = ["ho", "mangiato", "bevuto", "preso", "poi", "anche", "e", "a", "come", "colazione", "pranzo", "cena", "spuntino", "per", "oggi"].contains(w);
            if !skip {
                break;
            }
            words.remove(0);
        }
        let mut item = json!({});
        if let Some(n) = words.iter().position(|w| number_word(w).is_some()) {
            let amount = number_word(words[n]).unwrap_or(1.0);
            let unit = words.get(n + 1).and_then(|w| unit_word(w));
            words.drain(n..n + 1 + unit.is_some() as usize);
            match unit {
                Some(("grams", _, k)) => item["grams"] = json!(amount * k),
                Some(("amount", u, k)) => {
                    item["unit"] = json!(u);
                    item["amount"] = json!(amount * k);
                }
                _ => item["portions"] = json!(amount),
            }
        } else {
            item["portions"] = json!(1.0);
        }
        while words.first().is_some_and(|w| ["di", "del", "della", "dello", "dei", "delle", "degli", "il", "la", "lo", "i", "gli", "le"].contains(w)) {
            words.remove(0);
        }
        let name = words.join(" ");
        let name = name.trim_start_matches("d'").trim_start_matches("dell'").trim_start_matches("un'").trim();
        if name.chars().any(char::is_alphabetic) {
            item["name"] = json!(name);
            out.push(item);
        }
    }
    out
}
