//! Alimenti da Open Food Facts (apple/App/NutritionOnline.swift), per codice a barre e per nome.
//! Esce solo il codice o il testo cercato, e solo se «Cerca alimenti online» è acceso: lo si controlla anche qui, non solo nella pagina.
//! La ricerca per nome usa `search.openfoodfacts.org`: quella vecchia (`/cgi/search.pl`, ancora su iPhone) ormai chiede un account.

use crate::rete::{self, Guasto};
use serde_json::{json, Value};
use std::sync::Mutex;
use std::time::{Duration, Instant};

const CAMPI: &str = "code,product_name,product_name_it,brands,serving_quantity,nutriments";
const MINUTO: Duration = Duration::from_secs(60);

/// Al massimo tante richieste al minuto: sotto i limiti del servizio (15 letture e 10 ricerche per indirizzo).
struct Cancello {
    limite: usize,
    fatte: Mutex<(Vec<Instant>, Option<Instant>)>,
}
impl Cancello {
    const fn new(limite: usize) -> Self {
        Self { limite, fatte: Mutex::new((Vec::new(), None)) }
    }
    /// Si può partire, oppure i secondi da aspettare.
    fn passa(&self, ora: Instant) -> Result<(), u64> {
        let mut g = self.fatte.lock().unwrap_or_else(|e| e.into_inner());
        let mancano = |fine: Instant| fine.saturating_duration_since(ora).as_secs_f64().ceil().max(1.0) as u64;
        if let Some(fine) = g.1.filter(|f| *f > ora) {
            return Err(mancano(fine));
        }
        g.0.retain(|t| ora.duration_since(*t) < MINUTO);
        if g.0.len() >= self.limite {
            return Err(mancano(g.0[0] + MINUTO));
        }
        g.0.push(ora);
        Ok(())
    }
    fn fermo(&self, ora: Instant) {
        self.fatte.lock().unwrap_or_else(|e| e.into_inner()).1 = Some(ora + MINUTO);
    }
}
static LETTURE: Cancello = Cancello::new(10);
static RICERCHE: Cancello = Cancello::new(5);

type Esito = Result<Value, (String, String)>;
fn no(codice: &str, detto: impl ToString) -> (String, String) {
    (codice.into(), detto.to_string())
}

/// `online.cerca {testo}` → [prodotto]; `online.codice {codice}` → la risposta del servizio. Ciò che torna va dato a `nutrition.foods.save_off`.
pub fn call(cmd: &str, a: &Value) -> Esito {
    let acceso = wellcraft_core::call("settings.get", &json!({ "key": "privacy.food_online" })).ok();
    if !acceso.is_some_and(|v| matches!(v["value"].as_str(), Some("1" | "true" | "yes"))) {
        return Err(no("spento", "La ricerca online è spenta."));
    }
    match cmd {
        "online.cerca" => {
            let url = indirizzo_ricerca(a["testo"].as_str().unwrap_or("")).ok_or_else(|| no("sconosciuto", ""))?;
            Ok(prodotti(&chiedi(&url, &RICERCHE)?))
        }
        "online.codice" => chiedi(&indirizzo_codice(a["codice"].as_str().unwrap_or("")).ok_or_else(|| no("sconosciuto", ""))?, &LETTURE),
        _ => Err(no("unknown_command", cmd)),
    }
}

fn chiedi(url: &str, c: &Cancello) -> Esito {
    c.passa(Instant::now()).map_err(|s| no("piano", s))?;
    match rete::prendi(url, Duration::from_secs(10), 2_000_000) {
        Ok(b) => serde_json::from_slice(&b).map_err(|_| no("inatteso", "")),
        Err(Guasto::Risposta(404)) => Ok(json!({ "status": 0 })),
        Err(Guasto::Risposta(429)) => {
            c.fermo(Instant::now());
            Err(no("piano", 60))
        }
        Err(Guasto::SenzaRete) => Err(no("rete", "")),
        Err(_) => Err(no("inatteso", "")),
    }
}

pub fn indirizzo_codice(codice: &str) -> Option<String> {
    let c: String = codice.chars().filter(char::is_ascii_digit).collect();
    (8..=14).contains(&c.len()).then(|| format!("https://world.openfoodfacts.org/api/v2/product/{c}.json?fields={CAMPI}"))
}

/// Le parole della persona e i prodotti venduti in Italia. I segni che la ricerca leggerebbe come comandi diventano spazi.
pub fn indirizzo_ricerca(testo: &str) -> Option<String> {
    let n = testo.trim().chars().count();
    let parole: Vec<String> = testo.split(|c: char| !(c.is_alphanumeric() || c == '%' || c == ',' || c == '.')).filter(|x| x.chars().any(char::is_alphanumeric)).map(str::to_lowercase).collect();
    if !(2..=80).contains(&n) || parole.is_empty() {
        return None;
    }
    let q = format!("{} countries:\"en:italy\"", parole.join(" "));
    Some(format!("https://search.openfoodfacts.org/search?q={}&langs=it,en&page_size=20&fields={CAMPI}", codifica(&q)))
}
fn codifica(t: &str) -> String {
    t.bytes().map(|b| if b.is_ascii_alphanumeric() || b"-._~".contains(&b) { (b as char).to_string() } else { format!("%{b:02X}") }).collect()
}

/// Ogni prodotto nella forma che il nucleo accetta. Qui le marche arrivano come elenco («xx:tre-mulini»): diventano un testo.
pub fn prodotti(r: &Value) -> Value {
    let marca = |x: &str| x.split_once(':').map_or(x, |y| y.1).replace('-', " ").split_whitespace().map(|p| {
        let mut l = p.chars();
        l.next().map(|c| c.to_uppercase().chain(l).collect::<String>()).unwrap_or_default()
    }).collect::<Vec<_>>().join(" ");
    r["hits"].as_array().into_iter().flatten().filter_map(|h| {
        let nome = |k: &str| h[k].as_str().map(str::trim).filter(|x| !x.is_empty());
        h["code"].as_str().filter(|c| !c.is_empty())?;
        nome("product_name_it").or(nome("product_name"))?;
        let mut h = h.clone();
        if let Some(l) = h["brands"].as_array() {
            h["brands"] = json!(l.iter().filter_map(Value::as_str).map(marca).filter(|x| !x.is_empty()).collect::<Vec<_>>().join(", "));
        }
        Some(h)
    }).collect()
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    #[test]
    fn asks_only_for_the_code_or_the_words() {
        assert_eq!(indirizzo_codice(" 8076-8095 13753 ").unwrap(), format!("https://world.openfoodfacts.org/api/v2/product/8076809513753.json?fields={CAMPI}"));
        assert_eq!(indirizzo_codice("1234567"), None);
        let q = |t| indirizzo_ricerca(t).map(|u| u.split("q=").nth(1).unwrap().split('&').next().unwrap().to_string());
        assert_eq!(q("Olio d'oliva").unwrap(), "olio%20d%20oliva%20countries%3A%22en%3Aitaly%22");
        // Niente di ciò che si scrive diventa un comando della ricerca.
        assert_eq!(q("a\") OR code:* NOT (b").unwrap(), "a%20or%20code%20not%20b%20countries%3A%22en%3Aitaly%22");
        for t in ["", "a", "  *: ", &"x".repeat(81)] {
            assert_eq!(q(t), None, "{t}");
        }
    }

    #[test]
    fn waits_instead_of_asking_too_often() {
        let (c, t) = (Cancello::new(2), Instant::now());
        let dopo = |s| t + Duration::from_secs(s);
        assert_eq!((c.passa(t), c.passa(dopo(10)), c.passa(dopo(20))), (Ok(()), Ok(()), Err(40)));
        assert_eq!(c.passa(dopo(61)), Ok(()));
        c.fermo(dopo(100));
        assert_eq!((c.passa(dopo(130)), c.passa(dopo(161))), (Err(30), Ok(())));
    }

    #[test]
    fn reads_the_answers_of_the_search() {
        let r = json!({ "hits": [
            { "code": "8017596064332", "brands": ["xx:eurospin", "xx:tre-mulini"], "product_name": "Fette biscottate", "nutriments": { "energy-kcal_100g": 405.0 } },
            { "code": "1", "product_name": "" }, { "product_name": "Senza codice" }] });
        let l = prodotti(&r);
        assert_eq!((l.as_array().unwrap().len(), l[0]["brands"].as_str()), (1, Some("Eurospin, Tre Mulini")));
        assert_eq!(prodotti(&json!({ "errors": [] })), json!([]));
    }

    /// Dentro l'unico test che apre l'archivio (`lib.rs`): spento non parte niente, e un prodotto trovato si salva.
    pub fn nothing_leaves_when_off_and_a_product_is_saved() {
        assert_eq!(crate::call("online.cerca", json!({ "testo": "riso" }))["error"]["code"], "spento");
        let p = prodotti(&json!({ "hits": [{ "code": "8000000000994", "brands": ["xx:marca-finta"], "product_name_it": "Biscotto finto", "nutriments": { "energy-kcal_100g": 400, "proteins_100g": 7, "carbohydrates_100g": 70, "fat_100g": 10 } }] }));
        let r = crate::call("nutrition.foods.save_off", json!({ "code": "8000000000994", "product": p[0] }));
        assert_eq!((r["data"]["status"].as_str(), r["data"]["food"]["brand"].as_str()), (Some("saved"), Some("Marca Finta")), "{r}");
    }

    /// Va in rete: `cargo test -p wellcraft-ponte -- --ignored servizio_vero`.
    #[test]
    #[ignore]
    fn servizio_vero() {
        let l = prodotti(&chiedi(&indirizzo_ricerca("fette biscottate").unwrap(), &RICERCHE).unwrap());
        assert!(l.as_array().unwrap().len() > 3, "{l}");
        assert_eq!(chiedi(&indirizzo_codice("8076809513753").unwrap(), &LETTURE).unwrap()["product"]["brands"], "Barilla");
        assert_eq!(chiedi(&indirizzo_codice("00000000").unwrap(), &LETTURE).unwrap()["status"], 0);
    }
}
