//! Esami del sangue nel tempo. Dati di Salute: si registrano e si mostrano, senza fasce, soglie o giudizi.
//!
//! - Il valore resta scritto com'è sul referto (`value_text`). `value` è il numero per il grafico, quando c'è un numero vero.
//! - «<0,5» ha un segno: non è un punto del grafico. «negativo» non ha numero.
//! - Due righe sono la stessa serie solo con nome e unità uguali, senza badare a maiuscole e spazi. Nessuna conversione.
//! - Ciò che ha copiato un'IA entra qui solo dopo il controllo della persona (`incoming`): `checked_at` dice quando, `corrected` se l'ha cambiato.
//! - I preferiti dicono quali esami seguire e in che ordine: nome e unità sono un dato di Salute e stanno in una tabella di Salute.
//! - Gli intervalli di riferimento restano nel referto originale: qui non si scrivono.

use crate::nutrition::touched;
use crate::store::{i, opt_i, opt_s, row, rows, s};
use crate::{Area, CoreError, CoreResult};
use rusqlite::Connection;
use serde_json::{json, Value};

pub const AREA: Area = Area {
    name: "labs",
    migrations: &["CREATE TABLE lab_results (id INTEGER PRIMARY KEY, name TEXT NOT NULL, printed TEXT, value_text TEXT NOT NULL, value REAL, sign TEXT,
        unit TEXT NOT NULL DEFAULT '', date TEXT NOT NULL, lab TEXT, document_id INTEGER REFERENCES documents(id) ON DELETE SET NULL, note TEXT,
        source TEXT, created_at TEXT NOT NULL);
     CREATE INDEX lab_results_date ON lab_results(date);",
    crate::incoming::TABLE, crate::incoming::IDENTITY],
    // La tabella dei preferiti nasce in `wc329.sql`.
    tables: &["lab_results", "doc_queue", "lab_favorites"],
    handle,
    summary: |_, _| Ok(Value::Null),
    seed_demo: |_| Ok(()),
};

fn now() -> String {
    chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string()
}
fn invalid(text: &str) -> CoreError {
    CoreError::new("invalid_argument", text)
}
/// Spazi in eccesso via; il resto com'è scritto.
fn clean(x: &str) -> String {
    x.split_whitespace().collect::<Vec<_>>().join(" ")
}
fn key(name: &str, unit: &str) -> String {
    format!("{}|{}", clean(name).to_lowercase(), unit.split_whitespace().collect::<String>().to_lowercase())
}

/// Ciò che è scritto → segno e numero. «13,2» · «1.234,5» · «<0,5» · «negativo» (nessun numero).
/// Un segno solo è un decimale («13,2», «13.2»), tranne quando dopo ci sono tre cifre ed è quello che nella lingua dell'app divide le migliaia:
/// il punto in italiano («250.000»), la virgola in inglese («1,105»). Lì il numero non si indovina: resta il testo, fuori dal grafico,
/// finché la persona non lo riscrive. Con lo zero davanti («0.105», «0,105») è decimale in ogni lingua.
pub(crate) fn number(text: &str, english: bool) -> (Option<&'static str>, Option<f64>) {
    let t: String = text.split_whitespace().collect();
    let (sign, rest) = [("<=", "≤"), (">=", "≥"), ("≤", "≤"), ("≥", "≥"), ("<", "<"), (">", ">")]
        .iter()
        .find_map(|(p, out)| t.strip_prefix(p).map(|r| (Some(*out), r.to_string())))
        .unwrap_or((None, t.clone()));
    let digits = rest.strip_prefix('-').unwrap_or(&rest);
    if digits.is_empty() || !digits.chars().all(|c| c.is_ascii_digit() || c == '.' || c == ',') || !digits.starts_with(|c: char| c.is_ascii_digit()) {
        return (None, None);
    }
    let plain = match (rest.matches(',').count(), rest.matches('.').count()) {
        (0, 1) if !english && thousands_or_decimals(digits, '.') => return (None, None),
        (1, 0) if english && thousands_or_decimals(digits, ',') => return (None, None),
        // In inglese «1,234.5» si legge in un modo solo.
        (_, 1) if english && rest.rfind(',').is_some_and(|c| rest.find('.').is_some_and(|p| c < p)) => rest.replace(',', ""),
        (0, 0 | 1) => rest,
        (1, _) if rest.rfind('.').is_none_or(|p| p < rest.find(',').unwrap_or(0)) => rest.replace('.', "").replace(',', "."),
        // «1,234.5» e «1.234.567» si possono leggere in due modi: resta il testo, nessun numero indovinato.
        _ => return (None, None),
    };
    match plain.parse::<f64>() {
        Ok(v) if v.is_finite() => (sign, Some(v)),
        _ => (None, None),
    }
}

/// Da una a tre cifre, il segno, tre cifre. «0.125» no: nessuno scrive le migliaia cominciando da zero.
fn thousands_or_decimals(digits: &str, mark: char) -> bool {
    digits.split_once(mark).is_some_and(|(a, b)| (1..=3).contains(&a.len()) && !a.starts_with('0') && b.len() == 3)
}

/// «250.000» copiato da un documento: 250 mila o 250 virgola zero? Le due letture, che non dipendono dalla lingua dell'app.
/// Niente se il testo si legge in un modo solo.
fn both(text: &str) -> Option<(Option<&'static str>, f64, f64)> {
    let text: String = text.split_whitespace().collect();
    let digits = text.trim_start_matches(['<', '>', '=', '≤', '≥', '-', ' ']);
    let mark = [(',', '.'), ('.', ',')].into_iter().find(|(m, other)| digits.matches(*m).count() == 1 && !digits.contains(*other) && thousands_or_decimals(digits, *m))?.0;
    // Il segno e il controllo sulle cifre sono quelli di `number`: qui cambia solo che cosa vale il separatore.
    let (sign, thousands) = number(&text.replace(mark, ""), true);
    let (_, decimals) = number(&text.replace(mark, "."), true);
    Some((sign, thousands?, decimals?))
}

fn row_key(r: &Value) -> String {
    key(r["name"].as_str().unwrap_or(""), r["unit"].as_str().unwrap_or(""))
}
/// Le righe dei preferiti, in ordine. Lo stesso esame scelto su due dispositivi può averne due: vale la prima, e si tolgono insieme.
fn favorites(conn: &Connection) -> CoreResult<Vec<Value>> {
    rows(conn, "SELECT * FROM lab_favorites ORDER BY pos, created_at, id", [])
}
fn has_values(conn: &Connection, k: &str) -> CoreResult<bool> {
    Ok(rows(conn, "SELECT DISTINCT name, unit FROM lab_results", [])?.iter().any(|r| row_key(r) == k))
}
fn unfavorite(conn: &Connection, k: &str) -> CoreResult<()> {
    for f in favorites(conn)?.iter().filter(|f| row_key(f) == k) {
        conn.execute("DELETE FROM lab_favorites WHERE id = ?1", [f["id"].as_i64()])?;
    }
    Ok(())
}
/// L'esame `was` non ha più valori: il preferito segue il nuovo nome, oppure se ne va. Se il nuovo nome è già scelto ne resta uno.
fn follow(conn: &Connection, was: &str, to: Option<(&str, &str)>) -> CoreResult<()> {
    if has_values(conn, was)? {
        return Ok(());
    }
    let all = favorites(conn)?;
    match to {
        Some((name, unit)) if key(name, unit) == was || !all.iter().any(|f| row_key(f) == key(name, unit)) => {
            for f in all.iter().filter(|f| row_key(f) == was) {
                conn.execute("UPDATE lab_favorites SET name = ?1, unit = ?2 WHERE id = ?3", (name, unit, f["id"].as_i64()))?;
            }
            Ok(())
        }
        _ => unfavorite(conn, was),
    }
}

/// Una riga controllata, pronta da scrivere.
struct Row {
    name: String,
    printed: Option<String>,
    text: String,
    unit: String,
    date: String,
    lab: Option<String>,
    document: Option<i64>,
    note: Option<String>,
    source: Option<String>,
    english: bool,
    /// La risposta della persona su un numero che si legge in due modi: «thousands», «decimals», o vuoto se non ha risposto.
    choice: Option<String>,
}

fn read(conn: &Connection, a: &Value, old: &Value) -> CoreResult<Row> {
    let pick = |k: &str| match a.get(k) {
        None => old[k].as_str().map(String::from),
        Some(_) => opt_s(a, k).map(|x| clean(&x).chars().take(200).collect::<String>()).filter(|x| !x.is_empty()),
    };
    let name = pick("name").ok_or_else(|| invalid("Scrivi il nome dell'esame."))?;
    let text = pick("value_text").ok_or_else(|| invalid("Scrivi il valore com'è sul referto."))?;
    let date = pick("date").ok_or_else(|| CoreError::arg("date"))?;
    if chrono::NaiveDate::parse_from_str(&date, "%Y-%m-%d").is_err() {
        return Err(invalid("La data del prelievo non è valida."));
    }
    let document = if a.get("document_id").is_some() { opt_i(a, "document_id") } else { old["document_id"].as_i64() };
    if let Some(d) = document {
        row(conn, "SELECT id FROM documents WHERE id = ?1", [d], "documento")?;
    }
    let choice = opt_s(a, "as");
    if choice.as_deref().is_some_and(|c| !["", "thousands", "decimals"].contains(&c)) {
        return Err(CoreError::arg("as"));
    }
    Ok(Row { name, printed: pick("printed"), text, unit: pick("unit").unwrap_or_default(), date, lab: pick("lab"), document, note: pick("note"), source: pick("source"), english: a["lang"] == "en", choice })
}

/// Il segno e il numero di questa riga, con la risposta della persona se c'è. L'ultimo valore dice se ha risposto.
type Reading = ((Option<&'static str>, Option<f64>), bool);
fn reading(r: &Row) -> CoreResult<Reading> {
    let copied = r.source.as_deref() == Some("ai");
    let answer = r.choice.as_deref().filter(|c| copied || !c.is_empty());
    // Una scelta che non si può applicare non si lascia cadere: il numero salvato sarebbe un altro.
    if answer.is_some_and(|c| !c.is_empty()) && both(&r.text).is_none() {
        return Err(invalid("La scelta fra migliaia e decimali non vale per questo valore. Ricontrollalo sull'originale."));
    }
    Ok(match (both(&r.text), answer) {
        (Some((sign, v, _)), Some("thousands")) => ((sign, Some(v)), true),
        (Some((sign, _, v)), Some("decimals")) => ((sign, Some(v)), true),
        // Copiato da un documento e senza risposta: resta com'è scritto, fuori dal grafico.
        (Some(_), a) if copied => ((None, None), a.is_some()),
        _ => (number(&r.text, r.english), false),
    })
}

fn write(conn: &Connection, id: Option<i64>, r: &Row) -> CoreResult<i64> {
    // Se il testo non cambia resta anche il numero letto allora: correggere una nota in un'altra lingua non sposta un punto del grafico.
    let ((sign, value), told) = reading(r)?;
    if let Some(id) = id {
        conn.execute("UPDATE lab_results SET corrected = 1 WHERE id = ?1 AND source = 'ai' AND (name != ?2 OR value_text != ?3 OR unit != ?4 OR date != ?5)", (id, &r.name, &r.text, &r.unit, &r.date))?;
        touched(conn.execute("UPDATE lab_results SET name=?1, printed=?2, value_text=?3, value=CASE WHEN value_text=?3 AND NOT ?13 THEN value ELSE ?4 END, sign=CASE WHEN value_text=?3 AND NOT ?13 THEN sign ELSE ?5 END, unit=?6, date=?7, lab=?8, document_id=?9, note=?10, source=?11 WHERE id=?12",
            (&r.name, &r.printed, &r.text, value, sign, &r.unit, &r.date, &r.lab, r.document, &r.note, &r.source, id, told))?, "esame")?;
        return Ok(id);
    }
    conn.execute("INSERT INTO lab_results (name, printed, value_text, value, sign, unit, date, lab, document_id, note, source, created_at) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12)",
        (&r.name, &r.printed, &r.text, value, sign, &r.unit, &r.date, &r.lab, r.document, &r.note, &r.source, now()))?;
    Ok(conn.last_insert_rowid())
}

/// Già registrato: stesso esame, stessa unità, stesso giorno, stesso testo e stesso numero. «1,105» letto come migliaia e come decimale
/// sono due valori: restano tutti e due.
fn twin(conn: &Connection, r: &Row) -> CoreResult<bool> {
    let (k, (sign, value)) = (key(&r.name, &r.unit), reading(r)?.0);
    Ok(rows(conn, "SELECT name, unit, value_text, value, sign FROM lab_results WHERE date = ?1", [&r.date])?
        .iter()
        .any(|x| key(x["name"].as_str().unwrap_or(""), x["unit"].as_str().unwrap_or("")) == k && x["value_text"] == json!(r.text) && x["value"].as_f64() == value && x["sign"].as_str() == sign))
}

fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        // { from?, to? } → tutte le righe, dalla più recente.
        "list" => Ok(json!(rows(conn, "SELECT l.*, d.title AS document_title FROM lab_results l LEFT JOIN documents d ON d.id = l.document_id
            WHERE (?1 IS NULL OR l.date >= ?1) AND (?2 IS NULL OR l.date <= ?2) ORDER BY l.date DESC, l.name COLLATE NOCASE, l.id", (opt_s(a, "from"), opt_s(a, "to")))?)),
        // { from?, to? } → [{ key, name, unit, count, last, rows }] in ordine alfabetico; `rows` dalla più vecchia. Il nome è quello scritto per ultimo.
        "series" => {
            let mut out: Vec<Value> = Vec::new();
            for r in handle(conn, "list", a)?.as_array().cloned().unwrap_or_default().into_iter().rev() {
                let k = key(r["name"].as_str().unwrap_or(""), r["unit"].as_str().unwrap_or(""));
                match out.iter_mut().find(|x| x["key"] == json!(k)) {
                    Some(x) => {
                        x["name"] = r["name"].clone();
                        x["last"] = r.clone();
                        x["rows"].as_array_mut().unwrap().push(r);
                    }
                    None => out.push(json!({ "key": k, "name": r["name"], "unit": r["unit"], "last": r, "rows": [r] })),
                }
            }
            for x in out.iter_mut() {
                x["count"] = json!(x["rows"].as_array().map_or(0, |l| l.len()));
            }
            out.sort_by_key(|x| x["key"].as_str().unwrap_or("").to_string());
            Ok(json!(out))
        }
        // { id?, name, value_text, unit?, date, printed?, lab?, document_id?, note?, source?, lang? }. `lang` è la lingua dell'app: decide come si legge «1.105». Con `id` cambia ciò che è indicato.
        "save" => {
            let id = opt_i(a, "id");
            let old = id.map(|id| row(conn, "SELECT * FROM lab_results WHERE id = ?1", [id], "esame")).transpose()?.unwrap_or(Value::Null);
            let tx = crate::store::begin(conn)?;
            let id = write(conn, id, &read(conn, a, &old)?)?;
            let new = row(conn, "SELECT * FROM lab_results WHERE id = ?1", [id], "esame")?;
            if !old.is_null() && row_key(&old) != row_key(&new) {
                follow(conn, &row_key(&old), Some((new["name"].as_str().unwrap_or(""), new["unit"].as_str().unwrap_or(""))))?;
            }
            tx.commit()?;
            Ok(new)
        }
        // { items, date?, lab?, document_id?, source?, preview? } → righe scritte, tutte o nessuna. `twins`: posizioni già registrate, che non si riscrivono.
        "save_many" => {
            let items = a["items"].as_array().filter(|l| !l.is_empty() && l.len() <= 300).ok_or_else(|| CoreError::arg("items"))?;
            let tx = crate::store::begin(conn)?;
            let (mut saved, mut twins) = (Vec::new(), Vec::new());
            for (n, it) in items.iter().enumerate() {
                let mut one = it.clone();
                for k in ["date", "lab", "document_id", "source", "lang"] {
                    if one[k].is_null() && !a[k].is_null() {
                        one[k] = a[k].clone();
                    }
                }
                let r = read(conn, &one, &Value::Null).map_err(|e| CoreError::new("invalid_argument", format!("Riga {}: {}", n + 1, e.message)))?;
                if twin(conn, &r)? {
                    twins.push(n);
                } else {
                    saved.push(write(conn, None, &r)?);
                }
            }
            tx.commit()?;
            Ok(json!({ "ids": saved, "twins": twins }))
        }
        // { name, unit?, to }: lo stesso esame scritto in due modi diventa una serie sola. Lo decide la persona; l'unità non cambia.
        "rename" => {
            let to = clean(s(a, "to")?);
            if to.is_empty() {
                return Err(invalid("Scrivi il nome dell'esame."));
            }
            let k = key(s(a, "name")?, &opt_s(a, "unit").unwrap_or_default());
            let tx = crate::store::begin(conn)?;
            let mut n = 0;
            for r in rows(conn, "SELECT id, name, unit FROM lab_results", [])? {
                if key(r["name"].as_str().unwrap_or(""), r["unit"].as_str().unwrap_or("")) == k {
                    n += conn.execute("UPDATE lab_results SET name = ?1, printed = COALESCE(printed, name) WHERE id = ?2", (&to, r["id"].as_i64()))?;
                }
            }
            follow(conn, &k, Some((&to, &opt_s(a, "unit").unwrap_or_default())))?;
            tx.commit()?;
            touched(n, "esame")?;
            Ok(json!({ "renamed": n }))
        }
        "delete" => {
            let old = row(conn, "SELECT * FROM lab_results WHERE id = ?1", [i(a, "id")?], "esame")?;
            let tx = crate::store::begin(conn)?;
            touched(conn.execute("DELETE FROM lab_results WHERE id = ?1", [old["id"].as_i64()])?, "esame")?;
            follow(conn, &row_key(&old), None)?;
            tx.commit()?;
            Ok(json!({ "deleted": true }))
        }
        // → [{ key, name, unit }] nell'ordine della persona. Un preferito senza valori (non ancora arrivati, o tolti altrove) non esce.
        "favorites.list" => {
            let mut out: Vec<Value> = Vec::new();
            for f in favorites(conn)? {
                let k = row_key(&f);
                if !out.iter().any(|x| x["key"] == k.as_str()) && has_values(conn, &k)? {
                    out.push(json!({ "key": k, "name": f["name"], "unit": f["unit"] }));
                }
            }
            Ok(json!(out))
        }
        // { items: [{ name, unit? }], on }: aggiunge in fondo, nell'ordine dato, oppure toglie. Ripetere non cambia niente.
        "favorites.save" => {
            let on = a["on"].as_bool().ok_or_else(|| CoreError::arg("on"))?;
            let items = a["items"].as_array().filter(|l| !l.is_empty() && l.len() <= 300).ok_or_else(|| CoreError::arg("items"))?;
            let tx = crate::store::begin(conn)?;
            for it in items {
                let (name, unit) = (clean(s(it, "name")?), clean(&opt_s(it, "unit").unwrap_or_default()));
                let k = key(&name, &unit);
                if !on {
                    unfavorite(conn, &k)?;
                } else if !has_values(conn, &k)? {
                    return Err(CoreError::not_found("esame"));
                } else if !favorites(conn)?.iter().any(|f| row_key(f) == k) {
                    conn.execute("INSERT INTO lab_favorites (name, unit, pos, created_at) VALUES (?1, ?2, (SELECT COALESCE(MAX(pos), 0) + 1 FROM lab_favorites), ?3)", (&name, &unit, now()))?;
                }
            }
            tx.commit()?;
            handle(conn, "favorites.list", a)
        }
        // { keys }: il nuovo ordine. Chi non è nell'elenco (arrivato nel frattempo da un altro dispositivo) resta, in fondo.
        "favorites.order" => {
            let keys: Vec<&str> = a["keys"].as_array().ok_or_else(|| CoreError::arg("keys"))?.iter().filter_map(Value::as_str).collect();
            let mut all = favorites(conn)?;
            all.sort_by_key(|f| keys.iter().position(|k| *k == row_key(f)).unwrap_or(usize::MAX));
            let tx = crate::store::begin(conn)?;
            for (n, f) in all.iter().enumerate() {
                conn.execute("UPDATE lab_favorites SET pos = ?1 WHERE id = ?2 AND pos != ?1", (n as i64 + 1, f["id"].as_i64()))?;
            }
            tx.commit()?;
            handle(conn, "favorites.list", a)
        }
        _ if cmd.starts_with("queue.") => crate::incoming::handle(conn, &cmd[6..], a),
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: labs.{cmd}"))),
    }
}

#[cfg(test)]
mod tests {
    use super::number;
    use crate::{dispatch, store};
    use serde_json::{json, Value};

    fn run(c: &rusqlite::Connection, cmd: &str, a: Value) -> Value {
        dispatch(c, cmd, &a).unwrap_or_else(|e| panic!("{cmd}: {}", e.message))
    }

    #[test]
    fn values_are_read_without_guessing() {
        assert_eq!(number("13,2", false), (None, Some(13.2)));
        assert_eq!(number(" 1.234,5 ", false), (None, Some(1234.5)));
        assert_eq!(number("13.2", false), (None, Some(13.2)));
        assert_eq!(number("0.125", false), (None, Some(0.125)));
        assert_eq!(number("1,005", false), (None, Some(1.005)));
        assert_eq!(number("250.000,0", false), (None, Some(250000.0)));
        assert_eq!(number("-2,1", false), (None, Some(-2.1)));
        assert_eq!(number("< 0,5", false), (Some("<"), Some(0.5)));
        assert_eq!(number(">=90", false), (Some("≥"), Some(90.0)));
        for t in ["negativo", "tracce", "250.000", "1.005", "<1.105", "-1.105", "1,234.5", "1.234.567", "12-14", "", "<", "13,2 g/dL", ".", "1/80", "NaN", "inf"] {
            assert_eq!(number(t, false), (None, None), "{t}");
        }
        // In inglese la regola si specchia: la virgola con tre cifre è dubbia, il punto è un decimale.
        for t in ["1,105", "250,000", "<1,105", "-1,105", "1.234,5,6", "1,234,567"] {
            assert_eq!(number(t, true), (None, None), "{t}");
        }
        for (t, v) in [("1.105", 1.105), ("1.005", 1.005), ("13,2", 13.2), ("13.2", 13.2), ("0,105", 0.105), ("0.105", 0.105), ("1,234.5", 1234.5), ("1.234,5", 1234.5), ("1105", 1105.0)] {
            assert_eq!(number(t, true), (None, Some(v)), "{t}");
        }
        for t in ["0,105", "0.105"] {
            assert_eq!(number(t, false), (None, Some(0.105)), "{t}");
        }
    }

    #[test]
    fn the_app_language_decides_what_is_ambiguous_and_an_untouched_value_stays() {
        let c = store::open(":memory:").unwrap();
        let save = |v: &str, lang: &str| run(&c, "labs.save", json!({ "name": "Esame inventato", "value_text": v, "unit": "U/L", "date": "2026-03-01", "lang": lang }));
        assert_eq!((save("1,105", "it")["value"].clone(), save("1,105", "en")["value"].clone()), (json!(1.105), Value::Null));
        let x = save("250.000", "it");
        assert_eq!((x["value"].clone(), x["value_text"].clone()), (Value::Null, json!("250.000")));
        let y = run(&c, "labs.save", json!({ "id": x["id"], "note": "nota inventata", "lang": "en" }));
        assert_eq!((y["value"].clone(), y["note"].clone()), (Value::Null, json!("nota inventata")));
        assert_eq!(run(&c, "labs.save", json!({ "id": x["id"], "value_text": "250000", "lang": "en" }))["value"], json!(250000.0));
        let many = run(&c, "labs.save_many", json!({ "date": "2026-04-01", "lang": "en", "items": [{ "name": "Altro inventato", "value_text": "1,105", "unit": "U/L" }] }));
        assert_eq!(run(&c, "labs.list", json!({ "from": "2026-04-01" }))[0]["value"], Value::Null, "{many}");
    }

    #[test]
    fn a_series_needs_the_same_name_and_unit() {
        let c = store::open(":memory:").unwrap();
        let r = run(&c, "labs.save_many", json!({ "date": "2026-03-01", "lab": "Laboratorio inventato", "items": [
            { "name": "Ferritina", "value_text": "40", "unit": "ng/mL" }, { "name": "Glucosio", "value_text": "88", "unit": "mg/dL" }, { "name": "PCR", "value_text": "<0,5", "unit": "mg/L" }] }));
        assert_eq!(r["ids"].as_array().unwrap().len(), 3);
        run(&c, "labs.save", json!({ "name": "  ferritina ", "value_text": "52,5", "unit": "ng / mL", "date": "2026-09-01" }));
        run(&c, "labs.save", json!({ "name": "Glucosio", "value_text": "4,9", "unit": "mmol/L", "date": "2026-09-01" }));
        run(&c, "labs.save", json!({ "name": "Glicemia", "value_text": "90", "unit": "mg/dL", "date": "2026-09-01" }));
        let s = run(&c, "labs.series", json!({}));
        let named = |n: &str, u: &str| s.as_array().unwrap().iter().find(|x| x["name"] == n && x["unit"] == u).cloned().unwrap_or(Value::Null);
        assert_eq!((named("ferritina", "ng/mL")["count"].clone(), named("ferritina", "ng/mL")["last"]["value"].clone()), (json!(2), json!(52.5)));
        assert_eq!((named("Glucosio", "mg/dL")["count"].clone(), named("Glucosio", "mmol/L")["count"].clone()), (json!(1), json!(1)), "unità diverse non si mescolano");
        assert_eq!((named("PCR", "mg/L")["last"]["sign"].clone(), named("PCR", "mg/L")["last"]["value_text"].clone()), (json!("<"), json!("<0,5")));
        // La persona dice che è lo stesso esame.
        assert_eq!(run(&c, "labs.rename", json!({ "name": "glicemia", "unit": "mg/dl", "to": "Glucosio" }))["renamed"], 1);
        let s = run(&c, "labs.series", json!({}));
        let g = s.as_array().unwrap().iter().find(|x| x["unit"] == "mg/dL").unwrap();
        assert_eq!((g["count"].clone(), g["last"]["printed"].clone()), (json!(2), json!("Glicemia")), "il nome del referto resta");
    }

    #[test]
    fn favorites_follow_names_and_values() {
        let c = store::open(":memory:").unwrap();
        run(&c, "labs.save_many", json!({ "date": "2026-03-01", "items": [{ "name": "Alfa", "value_text": "1", "unit": "%" }, { "name": "Alfa", "value_text": "2", "unit": "g/dL" },
            { "name": "Beta", "value_text": "3", "unit": "U/L" }, { "name": "Gamma", "value_text": "negativo" }] }));
        let keys = |v: Value| v.as_array().unwrap().iter().map(|x| x["key"].as_str().unwrap().to_string()).collect::<Vec<_>>();
        let now = || keys(run(&c, "labs.favorites.list", json!({})));
        assert!(now().is_empty());
        // Stesso nome, unità diversa: due esami. Un valore solo, anche senza numero, si può seguire.
        let r = run(&c, "labs.favorites.save", json!({ "on": true, "items": [{ "name": "Gamma" }, { "name": " alfa ", "unit": "G / dL" }, { "name": "Beta", "unit": "U/L" }] }));
        assert_eq!(keys(r), ["gamma|", "alfa|g/dl", "beta|u/l"]);
        run(&c, "labs.favorites.save", json!({ "on": true, "items": [{ "name": "Gamma" }] }));
        assert_eq!(now().len(), 3, "ripetere non raddoppia");
        assert!(dispatch(&c, "labs.favorites.save", &json!({ "on": true, "items": [{ "name": "Mai visto" }] })).is_err());
        assert_eq!(keys(run(&c, "labs.favorites.order", json!({ "keys": ["beta|u/l", "gamma|"] }))), ["beta|u/l", "gamma|", "alfa|g/dl"]);
        // Rinominato: il preferito lo segue, allo stesso posto. Unito a un altro già scelto: ne resta uno.
        run(&c, "labs.rename", json!({ "name": "Beta", "unit": "U/L", "to": "Delta" }));
        assert_eq!(now(), ["delta|u/l", "gamma|", "alfa|g/dl"]);
        run(&c, "labs.save", json!({ "name": "Epsilon", "value_text": "4", "unit": "U/L", "date": "2026-04-01" }));
        run(&c, "labs.favorites.save", json!({ "on": true, "items": [{ "name": "Epsilon", "unit": "U/L" }] }));
        run(&c, "labs.rename", json!({ "name": "Epsilon", "unit": "U/L", "to": "Delta" }));
        assert_eq!(now(), ["delta|u/l", "gamma|", "alfa|g/dl"]);
        // Corretto il nome dell'unico valore: lo segue. Finché resta un valore il preferito resta; tolto l'ultimo se ne va, e con «Annulla» torna.
        let id = |n: &str| run(&c, "labs.list", json!({})).as_array().unwrap().iter().find(|x| x["name"] == n).unwrap()["id"].clone();
        run(&c, "labs.save", json!({ "id": id("Gamma"), "name": "Zeta" }));
        assert_eq!(now(), ["delta|u/l", "zeta|", "alfa|g/dl"]);
        run(&c, "labs.delete", json!({ "id": id("Delta") }));
        assert_eq!(now().len(), 3);
        let gone = run(&c, "trash.delete", json!({ "cmd": "labs.delete", "args": { "id": id("Delta") }, "client": "", "preview": false }));
        assert_eq!(now(), ["zeta|", "alfa|g/dl"]);
        run(&c, "trash.restore", json!({ "id": gone["trash_id"] }));
        assert_eq!(now(), ["delta|u/l", "zeta|", "alfa|g/dl"]);
        run(&c, "labs.favorites.save", json!({ "on": false, "items": [{ "name": "Zeta" }, { "name": "Mai visto" }] }));
        assert_eq!(now(), ["delta|u/l", "alfa|g/dl"]);
        // Lo stesso esame scelto su due dispositivi: una voce sola, che si toglie con un tocco.
        c.execute("INSERT INTO lab_favorites (name, unit, pos, created_at) VALUES ('ALFA', 'g/dL', 9, '2026-01-01T00:00:00')", []).unwrap();
        assert_eq!(now(), ["delta|u/l", "alfa|g/dl"]);
        run(&c, "labs.favorites.save", json!({ "on": false, "items": [{ "name": "Alfa", "unit": "g/dL" }] }));
        assert_eq!(now(), ["delta|u/l"]);
    }

    #[test]
    fn many_rows_are_all_or_nothing_and_twins_are_skipped() {
        let c = store::open(":memory:").unwrap();
        let good = json!({ "date": "2026-03-01", "items": [{ "name": "A", "value_text": "1" }, { "name": "B", "value_text": "negativo" }] });
        run(&c, "labs.save_many", good.clone());
        assert_eq!(run(&c, "labs.save_many", good), json!({ "ids": [], "twins": [0, 1] }));
        let e = dispatch(&c, "labs.save_many", &json!({ "date": "2026-04-01", "items": [{ "name": "C", "value_text": "1" }, { "name": "D" }] })).unwrap_err();
        assert!(e.message.starts_with("Riga 2:"), "{}", e.message);
        assert_eq!(run(&c, "labs.list", json!({})).as_array().unwrap().len(), 2);
        for bad in [json!({ "name": "A", "value_text": "1", "date": "ieri" }), json!({ "name": "A", "value_text": "1" }), json!({ "name": "A", "value_text": "1", "date": "2026-01-01", "document_id": 99 })] {
            assert!(dispatch(&c, "labs.save", &bad).is_err(), "{bad}");
        }
        // Una correzione rilegge il numero; ciò che non si indica resta.
        let id = run(&c, "labs.list", json!({}))[0]["id"].clone();
        let r = run(&c, "labs.save", json!({ "id": id, "value_text": "2,5" }));
        assert_eq!((r["value"].clone(), r["date"].clone()), (json!(2.5), json!("2026-03-01")));
        run(&c, "labs.delete", json!({ "id": id }));
        assert!(dispatch(&c, "labs.delete", &json!({ "id": id })).is_err());
    }

    #[test]
    fn the_report_can_go_and_the_values_stay() {
        let c = store::open(":memory:").unwrap();
        let d = run(&c, "health.documents.save", json!({ "title": "Referto inventato", "kind": "Referto", "date": "2026-03-01" }))["id"].clone();
        run(&c, "labs.save", json!({ "name": "A", "value_text": "1", "date": "2026-03-01", "document_id": d }));
        assert_eq!(run(&c, "labs.list", json!({}))[0]["document_title"], "Referto inventato");
        run(&c, "health.documents.delete", json!({ "id": d }));
        assert_eq!(run(&c, "labs.list", json!({}))[0]["document_id"], Value::Null);
    }

    /// Gli spazi non contano, né per capire se un numero è dubbio né per leggerlo; una scelta che non si può applicare è un errore.
    #[test]
    fn the_choice_of_the_person_is_never_dropped() {
        let c = store::open(":memory:").unwrap();
        for lang in ["it", "en"] {
            let save = |v: &str, how: &str| dispatch(&c, "labs.save", &json!({ "name": "Esame inventato", "date": "2025-03-01", "value_text": v, "source": "ai", "as": how, "lang": lang }));
            for (v, t, d) in [("1, 105", 1105.0, 1.105), ("1 ,105", 1105.0, 1.105), ("1 . 105", 1105.0, 1.105), ("< 250 .000", 250000.0, 250.0), ("- 1, 105", -1105.0, -1.105)] {
                assert_eq!(save(v, "thousands").unwrap()["value"], json!(t), "{lang} {v}");
                assert_eq!(save(v, "decimals").unwrap()["value"], json!(d), "{lang} {v}");
                assert_eq!(save(v, "").unwrap()["value"], Value::Null, "{lang} {v}: senza risposta resta fuori dal grafico");
            }
            let before = run(&c, "labs.list", json!({})).as_array().unwrap().len();
            for v in ["13,2", "negativo", "1.234,5", "0,105"] {
                assert_eq!(save(v, "thousands").unwrap_err().code, "invalid_argument", "{lang} {v}");
            }
            assert_eq!(run(&c, "labs.list", json!({})).as_array().unwrap().len(), before);
        }
    }
}
