//! Documenti in arrivo: file aggiunti in blocco che la persona non ha ancora controllato. Resta tutto su questo dispositivo.
//!
//! - Ciò che un'IA ha copiato sta qui, fuori da esami, grafici, esportazioni e collegamento, finché la persona non tocca «Ho controllato».
//! - Quel tocco vale per un documento solo. Una lettura nuova ne chiede un altro.
//! - `items`: [{ name, value_text, unit, date?, read: { name, value_text, unit, date } }]. `read` è ciò che aveva scritto l'IA.
//! - Il file originale non si tocca mai: `file_path` è la copia di WellCraft.

use crate::store::{i, opt_i, opt_s, row, rows, s};
use crate::{dispatch, CoreError, CoreResult};
use rusqlite::{Connection, OptionalExtension};
use serde_json::{json, Value};

pub const TABLE: &str = "CREATE TABLE doc_queue (id INTEGER PRIMARY KEY, batch TEXT NOT NULL, area TEXT NOT NULL, state TEXT NOT NULL DEFAULT 'new',
        file_path TEXT, file_type TEXT, original TEXT NOT NULL, digest TEXT, device TEXT, title TEXT NOT NULL, kind TEXT, date TEXT, author TEXT,
        text TEXT, items TEXT, read_by TEXT, trouble TEXT, doc_id INTEGER, made INTEGER NOT NULL DEFAULT 1, checked_at TEXT, created_at TEXT NOT NULL);
     ALTER TABLE lab_results ADD COLUMN checked_at TEXT;
     ALTER TABLE lab_results ADD COLUMN corrected INTEGER NOT NULL DEFAULT 0;";

/// L'identità del documento: il numero di riga SQLite lo ridà a un altro documento, `gid` no.
pub const IDENTITY: &str = "ALTER TABLE doc_queue ADD COLUMN doc_gid TEXT;";

const AREAS: [&str; 3] = ["training", "nutrition", "health"];
/// `new` da leggere · `reading` in lettura · `ready` letto, da controllare · `failed` non riuscito · `done` controllato.
const STATES: [&str; 4] = ["new", "reading", "ready", "failed"];

/// Il file di un documento in arrivo che non serve più.
fn asked(conn: &Connection, d: &Value) -> CoreResult<()> {
    crate::files::ask(conn, if d["area"] == "health" { "documents" } else { "area_docs" }, d["file_path"].as_str())
}
fn now() -> String {
    chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string()
}
fn invalid(text: &str) -> CoreError {
    CoreError::new("invalid_argument", text)
}
fn day(d: &Option<String>) -> CoreResult<()> {
    match d {
        Some(d) if chrono::NaiveDate::parse_from_str(d, "%Y-%m-%d").is_err() => Err(invalid("La data del documento non è valida.")),
        _ => Ok(()),
    }
}
fn short(a: &Value, k: &str) -> Option<String> {
    opt_s(a, k).map(|x| x.trim().chars().take(300).collect::<String>()).filter(|x| !x.is_empty())
}
fn one(conn: &Connection, id: i64) -> CoreResult<Value> {
    let mut d = row(conn, "SELECT * FROM doc_queue WHERE id = ?1", [id], "documento")?;
    d["items"] = d["items"].as_str().and_then(|t| serde_json::from_str(t).ok()).unwrap_or(json!([]));
    Ok(d)
}
fn table(area: &Value) -> &'static str {
    if area == "health" { "documents" } else { "area_docs" }
}
fn gid(conn: &Connection, area: &Value, id: Option<i64>) -> CoreResult<Option<String>> {
    Ok(conn.query_row(&format!("SELECT gid FROM {} WHERE id = ?1", table(area)), [id], |r| r.get(0)).optional()?.flatten())
}
/// Il documento di una riga, se c'è ancora: proprio quello, non un altro che ne ha preso il numero.
/// Le righe di prima non hanno `doc_gid`: lì si riconosce dal suo file, che non basta per eliminare.
fn home(conn: &Connection, d: &Value) -> CoreResult<Option<i64>> {
    let t = table(&d["area"]);
    Ok(match d["doc_gid"].as_str() {
        Some(g) => conn.query_row(&format!("SELECT id FROM {t} WHERE gid = ?1"), [g], |r| r.get(0)).optional()?,
        None => conn.query_row(&format!("SELECT id FROM {t} WHERE id = ?1 AND file_path = ?2"), (d["doc_id"].as_i64(), d["file_path"].as_str()), |r| r.get(0)).optional()?,
    })
}

pub fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        // { area, batch? } → le righe ancora da controllare, più quelle già controllate dei blocchi non finiti e di `batch`.
        "list" => {
            let ids = rows(conn, "SELECT id FROM doc_queue q WHERE area = ?1 AND (state != 'done' OR batch = ?2
                OR EXISTS (SELECT 1 FROM doc_queue o WHERE o.batch = q.batch AND o.state != 'done')) ORDER BY id", (s(a, "area")?, opt_s(a, "batch")))?;
            Ok(json!(ids.iter().map(|x| one(conn, x["id"].as_i64().unwrap_or(0))).collect::<CoreResult<Vec<_>>>()?))
        }
        // { digest, area } → { title } se quel contenuto è già in arrivo o già fra i documenti; altrimenti niente.
        "twin" => {
            for d in rows(conn, "SELECT * FROM doc_queue WHERE digest = ?1 AND area = ?2", (s(a, "digest")?, s(a, "area")?))? {
                if d["state"] != "done" || home(conn, &d)?.is_some() {
                    return Ok(json!({ "title": d["title"] }));
                }
            }
            Ok(Value::Null)
        }
        // { area, batch, original, title, file_path, file_type, digest?, device?, kind?, date?, author? } oppure { area, batch, doc_id } per un documento già salvato.
        "add" => {
            let area = s(a, "area")?;
            if !AREAS.contains(&area) {
                return Err(CoreError::arg("area"));
            }
            let mut d = a.clone();
            let known = opt_i(a, "doc_id");
            if let Some(id) = known {
                d = dispatch(conn, if area == "health" { "health.documents.get" } else { "docs.get" }, &json!({ "id": id }))?;
                if d["area"].as_str().is_some_and(|x| x != area) {
                    return Err(CoreError::not_found("documento"));
                }
                d["original"] = d["title"].clone();
                if area == "health" { d["author"] = d["facility"].clone(); }
                conn.execute("DELETE FROM doc_queue WHERE area = ?1 AND doc_id = ?2 AND state != 'done' AND made = 0", (area, id))?;
            }
            let file = short(&d, "file_path").ok_or_else(|| CoreError::arg("file_path"))?;
            if file.contains('/') || file.contains('\\') || file.contains("..") {
                return Err(invalid("Il file va indicato con il solo nome."));
            }
            let title = short(&d, "title").ok_or_else(|| invalid("Scrivi un nome per il documento."))?;
            let date = short(&d, "date");
            day(&date)?;
            conn.execute("INSERT INTO doc_queue (batch, area, file_path, file_type, original, digest, device, title, kind, date, author, doc_id, made, created_at, doc_gid) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15)",
                (s(a, "batch")?, area, file, short(&d, "file_type"), short(&d, "original").unwrap_or_else(|| title.clone()), short(&d, "digest"), short(&d, "device"), &title, short(&d, "kind"), date, short(&d, "author"), known, known.is_none(), now(), gid(conn, &json!(area), known)?))?;
            one(conn, conn.last_insert_rowid())
        }
        // { id, state?, title?, kind?, date?, author?, text?, items?, read_by?, trouble? }: cambia ciò che è indicato, finché non è controllato.
        "set" => {
            let id = i(a, "id")?;
            if one(conn, id)?["state"] == "done" {
                return Err(invalid("Questo documento è già stato controllato."));
            }
            if opt_s(a, "state").is_some_and(|x| !STATES.contains(&x.as_str())) {
                return Err(CoreError::arg("state"));
            }
            day(&short(a, "date"))?;
            if a.get("items").is_some_and(|l| l.as_array().is_none_or(|l| l.len() > 300)) {
                return Err(CoreError::arg("items"));
            }
            for k in ["state", "title", "kind", "date", "author", "text", "read_by", "trouble", "items"] {
                let Some(v) = a.get(k) else { continue };
                let v = match k {
                    "items" => Some(v.to_string()),
                    "text" => v.as_str().map(|t| t.chars().take(200_000).collect()),
                    _ => short(a, k),
                };
                if v.is_none() && ["state", "title"].contains(&k) { continue; }
                conn.execute(&format!("UPDATE doc_queue SET {k} = ?1 WHERE id = ?2"), (v, id))?;
            }
            one(conn, id)
        }
        // { id } «Ho controllato»: il documento entra fra gli altri, e i suoi valori fra gli esami. → { doc_id, saved, empty, twins }
        "check" => {
            let id = i(a, "id")?;
            let d = one(conn, id)?;
            if d["state"] == "done" {
                return Err(invalid("Questo documento è già stato controllato."));
            }
            if d["state"] == "reading" {
                return Err(invalid("La lettura non è ancora finita."));
            }
            let health = d["area"] == "health";
            if health && d["date"].is_null() {
                return Err(invalid("Manca la data del documento: scrivila com'è sull'originale."));
            }
            let tx = crate::store::begin(conn)?;
            let before = home(conn, &d)?;
            if !d["doc_id"].is_null() && before.is_none() {
                return Err(invalid("Il documento da cui viene questa lettura non c'è più."));
            }
            let mut doc = json!({ "title": d["title"], "date": d["date"] });
            if let Some(x) = before { doc["id"] = json!(x); }
            else { for k in ["file_path", "file_type"] { doc[k] = d[k].clone(); } }
            let doc_id = if health {
                doc["kind"] = if d["kind"].is_null() { json!("Altro") } else { d["kind"].clone() };
                doc["facility"] = d["author"].clone();
                if let Some(x) = before {
                    let old = dispatch(conn, "health.documents.get", &json!({ "id": x }))?;
                    for k in ["tags", "note"] { doc[k] = old[k].clone(); }
                }
                dispatch(conn, "health.documents.save", &doc)?["id"].clone()
            } else {
                doc["author"] = d["author"].clone();
                if d["doc_id"].is_null() { doc["area"] = d["area"].clone(); doc["device"] = d["device"].clone(); }
                let x = dispatch(conn, "docs.save", &doc)?["id"].clone();
                if d["text"].as_str().is_some_and(|t| !t.trim().is_empty()) {
                    dispatch(conn, "docs.tidy", &json!({ "id": x, "text": d["text"], "by": d["read_by"] }))?;
                }
                x
            };
            let (when, mut saved, mut empty, mut twins) = (now(), 0, 0, 0);
            let mut items = d["items"].as_array().cloned().unwrap_or_default();
            if health && !items.is_empty() {
                // Una lettura nuova, controllata per intero, prende il posto di quella di prima.
                conn.execute("DELETE FROM lab_results WHERE document_id = ?1 AND source = 'ai'", [doc_id.as_i64()])?;
                for x in items.iter_mut() {
                    if ["name", "value_text"].iter().any(|k| x[*k].as_str().is_none_or(|t| t.trim().is_empty())) {
                        empty += 1;
                        continue;
                    }
                    let mut one = json!({ "name": x["name"], "value_text": x["value_text"], "unit": x["unit"], "date": d["date"], "lab": d["author"], "document_id": doc_id, "source": "ai" });
                    if x["date"].as_str().is_some_and(|t| !t.is_empty()) { one["date"] = x["date"].clone(); }
                    if !x["as"].is_null() { one["as"] = x["as"].clone(); }
                    let read = &x["read"];
                    if read["name"].as_str().is_some_and(|t| !t.is_empty() && x["name"] != t) { one["printed"] = read["name"].clone(); }
                    let r = dispatch(conn, "labs.save_many", &json!({ "items": [one], "lang": a["lang"] }))?;
                    let Some(row) = r["ids"][0].as_i64() else {
                        // Resta scritto nella coda: alla fine si dice quanti c'erano già.
                        x["twin"] = json!(true);
                        twins += 1;
                        continue;
                    };
                    let fixed = read.is_object() && ["name", "value_text", "unit"].iter().any(|k| read[*k].as_str().unwrap_or("").trim() != x[*k].as_str().unwrap_or("").trim())
                        || read.is_null();
                    conn.execute("UPDATE lab_results SET checked_at = ?1, corrected = ?2 WHERE id = ?3", (&when, fixed, row))?;
                    saved += 1;
                }
            }
            if twins > 0 {
                conn.execute("UPDATE doc_queue SET items = ?1 WHERE id = ?2", (json!(items).to_string(), id))?;
            }
            conn.execute("UPDATE doc_queue SET state = 'done', doc_id = ?1, checked_at = ?2, trouble = NULL, doc_gid = ?4 WHERE id = ?3", (doc_id.as_i64(), &when, id, gid(conn, &d["area"], doc_id.as_i64())?))?;
            tx.commit()?;
            Ok(json!({ "doc_id": doc_id, "saved": saved, "empty": empty, "twins": twins }))
        }
        // { id }: questo file non entra. → { file_path } da togliere; niente se il documento c'era già.
        "drop" => {
            let id = i(a, "id")?;
            let d = one(conn, id)?;
            if d["state"] == "done" {
                return Err(invalid("Questo documento è già stato controllato."));
            }
            conn.execute("DELETE FROM doc_queue WHERE id = ?1", [id])?;
            if d["made"] == 1 { asked(conn, &d)?; }
            Ok(json!({ "file_path": if d["made"] == 1 { d["file_path"].clone() } else { Value::Null } }))
        }
        // { batch, preview? } «Annulla importazione»: via tutto il blocco, con i valori che ne sono nati. → { docs, values, files, kept }
        // `kept`: documenti che restano, perché la riga è di prima e non dice con certezza quale documento era.
        "undo" => {
            let batch = s(a, "batch")?;
            let tx = crate::store::begin(conn)?;
            let (mut docs, mut values, mut kept, mut files) = (0, 0, 0, Vec::new());
            for d in rows(conn, "SELECT * FROM doc_queue WHERE batch = ?1", [batch])? {
                let health = d["area"] == "health";
                if let (true, Some(id)) = (d["state"] == "done", home(conn, &d)?) {
                    if d["doc_gid"].is_null() {
                        kept += 1;
                        continue;
                    }
                    if health { values += conn.execute("DELETE FROM lab_results WHERE document_id = ?1 AND source = 'ai'", [id])?; }
                    if d["made"] == 1 {
                        dispatch(conn, if health { "health.documents.delete" } else { "docs.delete" }, &json!({ "id": id, "preview": false }))?;
                        docs += 1;
                    }
                }
                if d["made"] == 1 { asked(conn, &d)?; files.push(d["file_path"].clone()); }
            }
            conn.execute("DELETE FROM doc_queue WHERE batch = ?1", [batch])?;
            if a["preview"] != true { tx.commit()?; }
            Ok(json!({ "docs": docs, "values": values, "files": files, "kept": kept }))
        }
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: labs.queue.{cmd}"))),
    }
}

#[cfg(test)]
mod tests {
    use crate::{dispatch, store};
    use serde_json::{json, Value};

    fn run(c: &rusqlite::Connection, cmd: &str, a: Value) -> Value {
        dispatch(c, cmd, &a).unwrap_or_else(|e| panic!("{cmd}: {}", e.message))
    }
    fn add(c: &rusqlite::Connection, area: &str, name: &str) -> i64 {
        run(c, "labs.queue.add", json!({ "area": area, "batch": "b1", "original": format!("{name}.pdf"), "title": name, "file_path": format!("{name}.pdf"), "file_type": "pdf", "digest": format!("d-{name}") }))["id"].as_i64().unwrap()
    }
    fn count(c: &rusqlite::Connection, cmd: &str) -> usize {
        run(c, cmd, json!({})).as_array().unwrap().len()
    }

    /// Un valore copiato dall'IA non esiste per grafico, elenco ed esportazioni finché quel documento non è controllato.
    #[test]
    fn values_enter_only_after_the_person_checked_that_document() {
        let c = store::open(":memory:").unwrap();
        let (a, b) = (add(&c, "health", "uno"), add(&c, "health", "due"));
        let read = |v: &str| json!({ "name": "Esame inventato A", "value_text": v, "unit": "mg/dL" });
        for id in [a, b] {
            run(&c, "labs.queue.set", json!({ "id": id, "state": "ready", "date": "2026-03-11", "author": "Laboratorio inventato", "read_by": "Claude", "items": [
                { "name": "Esame inventato A", "value_text": if id == a { "54" } else { "58" }, "unit": "mg/dL", "read": read(if id == a { "5,4" } else { "58" }) },
                { "name": "Esame inventato B", "value_text": "", "unit": "U/L", "read": { "name": "Esame inventato B", "value_text": "", "unit": "U/L" } }] }));
        }
        assert_eq!((count(&c, "labs.list"), count(&c, "labs.series"), count(&c, "health.documents.list")), (0, 0, 0));
        let r = run(&c, "labs.queue.check", json!({ "id": a }));
        assert_eq!((r["saved"].clone(), r["empty"].clone()), (json!(1), json!(1)), "ciò che non si legge resta fuori");
        let l = run(&c, "labs.list", json!({}));
        assert_eq!((l.as_array().unwrap().len(), l[0]["value_text"].clone(), l[0]["corrected"].clone(), l[0]["document_id"].clone()), (1, json!("54"), json!(1), r["doc_id"].clone()));
        assert!(l[0]["checked_at"].is_string());
        // Si riprende da dov'era: uno fatto, uno no.
        let q = run(&c, "labs.queue.list", json!({ "area": "health" }));
        assert_eq!((q[0]["state"].clone(), q[1]["state"].clone(), q[1]["items"][0]["value_text"].clone()), (json!("done"), json!("ready"), json!("58")));
        assert!(dispatch(&c, "labs.queue.set", &json!({ "id": a, "title": "x" })).is_err() && dispatch(&c, "labs.queue.check", &json!({ "id": a })).is_err());
        // Una correzione dopo il controllo resta controllata, e si vede.
        run(&c, "labs.queue.check", json!({ "id": b }));
        let x = run(&c, "labs.list", json!({})).as_array().unwrap().iter().find(|x| x["corrected"] == 0).cloned().unwrap();
        let y = run(&c, "labs.save", json!({ "id": x["id"], "value_text": "59" }));
        assert_eq!((y["corrected"].clone(), y["checked_at"].clone()), (json!(1), x["checked_at"].clone()));
        // Una lettura nuova dello stesso documento chiede un tocco nuovo, e fino ad allora restano i valori di prima.
        let again = run(&c, "labs.queue.add", json!({ "area": "health", "batch": "b2", "doc_id": r["doc_id"] }))["id"].clone();
        run(&c, "labs.queue.set", json!({ "id": again, "state": "ready", "items": [{ "name": "Esame inventato A", "value_text": "55", "unit": "mg/dL", "read": read("55") }] }));
        assert_eq!(count(&c, "labs.list"), 2);
        run(&c, "labs.queue.check", json!({ "id": again }));
        let l = run(&c, "labs.list", json!({}));
        assert!(l.as_array().unwrap().iter().any(|x| x["value_text"] == "55") && !l.as_array().unwrap().iter().any(|x| x["value_text"] == "54"));
        // Annullare toglie il blocco intero, non gli altri.
        run(&c, "labs.save", json!({ "name": "A mano", "value_text": "1", "date": "2026-01-01" }));
        assert_eq!(run(&c, "labs.queue.undo", json!({ "batch": "b1", "preview": true }))["docs"], 2);
        assert_eq!(count(&c, "health.documents.list"), 2);
        let u = run(&c, "labs.queue.undo", json!({ "batch": "b1" }));
        assert_eq!((u["docs"].clone(), u["files"].clone()), (json!(2), json!(["uno.pdf", "due.pdf"])));
        assert_eq!((count(&c, "health.documents.list"), count(&c, "labs.list")), (0, 1));
    }

    /// «250.000» e «1,105» su un documento possono essere migliaia o decimali, e la lingua dell'app non c'entra: lo dice la persona.
    #[test]
    fn an_ambiguous_number_waits_for_the_person_in_both_languages() {
        for lang in ["it", "en"] {
            let c = store::open(":memory:").unwrap();
            let id = add(&c, "health", "dubbi");
            let item = |name: &str, v: &str, choice: Value| {
                let mut x = json!({ "name": name, "value_text": v, "unit": "U/L", "read": { "name": name, "value_text": v, "unit": "U/L" } });
                if !choice.is_null() { x["as"] = choice; }
                x
            };
            run(&c, "labs.queue.set", json!({ "id": id, "state": "ready", "date": "2026-03-11", "read_by": "Claude", "items": [
                item("A", "250.000", Value::Null), item("B", "250,000", Value::Null), item("C", "250.000", json!("thousands")), item("D", "1,105", json!("decimals")),
                item("E", "1.105", json!("decimals")), item("F", "< 1,105", json!("thousands")), item("G", "0.105", Value::Null), item("H", "13,2", json!("")), item("I", "1.234,5", Value::Null)] }));
            assert_eq!(run(&c, "labs.queue.check", json!({ "id": id, "lang": lang }))["saved"], 9, "si può controllare anche senza rispondere");
            let l = run(&c, "labs.list", json!({}));
            let of = |n: &str| l.as_array().unwrap().iter().find(|x| x["name"] == n).cloned().unwrap();
            for (n, v) in [("A", Value::Null), ("B", Value::Null), ("C", json!(250000.0)), ("D", json!(1.105)), ("E", json!(1.105)), ("F", json!(1105.0)), ("G", json!(0.105)), ("H", json!(13.2)), ("I", json!(1234.5))] {
                assert_eq!(of(n)["value"], v, "{lang} {n}");
                assert_eq!(of(n)["corrected"], 0, "rispondere non è correggere");
            }
            assert_eq!((of("A")["value_text"].clone(), of("F")["sign"].clone()), (json!("250.000"), json!("<")));
            // Dopo: una nota non cambia il numero, in nessuna lingua; la risposta si può dare, cambiare o togliere.
            let save = |n: &str, mut a: Value| { a["id"] = of(n)["id"].clone(); run(&c, "labs.save", a)["value"].clone() };
            for other in ["it", "en"] {
                assert_eq!((save("A", json!({ "note": "nota", "lang": other })), save("D", json!({ "note": "nota", "lang": other }))), (Value::Null, json!(1.105)));
            }
            assert_eq!((save("A", json!({ "as": "thousands", "lang": lang })), save("C", json!({ "as": "decimals", "lang": lang })), save("D", json!({ "as": "", "lang": lang }))), (json!(250000.0), json!(250.0), Value::Null));
            assert_eq!(save("A", json!({ "value_text": "1,250", "lang": lang })), Value::Null, "un altro numero dubbio, un'altra domanda");
            assert!(dispatch(&c, "labs.save", &json!({ "id": of("A")["id"], "as": "forse" })).is_err());
        }
    }

    /// Stesso testo e risposta diversa non è un doppione: restano tutti e due, ciascuno col suo documento. Uguali davvero: uno solo, e si dice.
    #[test]
    fn a_different_choice_on_the_same_text_is_not_a_twin() {
        let c = store::open(":memory:").unwrap();
        let import = |name: &str, how: &str| {
            let id = add(&c, "health", name);
            run(&c, "labs.queue.set", json!({ "id": id, "state": "ready", "date": "2026-03-11", "read_by": "Claude", "items": [
                { "name": "Esame inventato", "value_text": "1,105", "unit": "U/L", "as": how, "read": { "name": "Esame inventato", "value_text": "1,105", "unit": "U/L" } }] }));
            run(&c, "labs.queue.check", json!({ "id": id, "lang": "it" }))
        };
        let (a, b) = (import("uno", "decimals"), import("due", "thousands"));
        assert_eq!((b["saved"].clone(), b["twins"].clone()), (json!(1), json!(0)), "{b}");
        let l = run(&c, "labs.list", json!({}));
        let of = |v: f64| l.as_array().unwrap().iter().find(|x| x["value"] == json!(v)).map(|x| x["document_id"].clone());
        assert_eq!((of(1.105), of(1105.0)), (Some(a["doc_id"].clone()), Some(b["doc_id"].clone())), "{l}");
        let again = import("tre", "thousands");
        assert_eq!((again["saved"].clone(), again["twins"].clone(), count(&c, "labs.list")), (json!(0), json!(1), 2), "lo stesso numero non entra due volte");
        // Quali righe c'erano già si legge anche dopo, dalla coda.
        let q = run(&c, "labs.queue.list", json!({ "area": "health", "batch": "b1" }));
        let marks: Vec<bool> = q.as_array().unwrap().iter().map(|d| d["items"][0]["twin"] == true).collect();
        assert_eq!(marks, [false, false, true], "{q}");
    }

    #[test]
    fn a_date_is_never_invented_and_twins_are_seen() {
        let c = store::open(":memory:").unwrap();
        let id = add(&c, "health", "senza data");
        assert!(dispatch(&c, "labs.queue.check", &json!({ "id": id })).unwrap_err().message.starts_with("Manca la data"));
        assert_eq!(run(&c, "labs.queue.twin", json!({ "area": "health", "digest": "d-senza data" }))["title"], "senza data");
        assert_eq!(run(&c, "labs.queue.twin", json!({ "area": "training", "digest": "d-senza data" })), Value::Null);
        run(&c, "labs.queue.set", json!({ "id": id, "date": "2026-02-01" }));
        let doc = run(&c, "labs.queue.check", json!({ "id": id }))["doc_id"].clone();
        assert_eq!(run(&c, "labs.queue.twin", json!({ "area": "health", "digest": "d-senza data" }))["title"], "senza data");
        run(&c, "health.documents.delete", json!({ "id": doc }));
        assert_eq!(run(&c, "labs.queue.twin", json!({ "area": "health", "digest": "d-senza data" })), Value::Null, "tolto il documento, si può rimettere");
        for bad in [json!({ "area": "mind", "batch": "b", "title": "x", "file_path": "x" }), json!({ "area": "health", "batch": "b", "title": "x", "file_path": "../x" }), json!({ "area": "health", "batch": "b", "title": "x", "file_path": "x", "date": "ieri" })] {
            assert!(dispatch(&c, "labs.queue.add", &bad).is_err(), "{bad}");
        }
    }

    /// Schede e piani: un controllo solo, il testo resta accanto all'originale e niente diventa attivo.
    #[test]
    fn plans_and_programs_are_checked_too_and_never_active() {
        let c = store::open(":memory:").unwrap();
        let id = add(&c, "training", "scheda vecchia");
        run(&c, "labs.queue.set", json!({ "id": id, "state": "ready", "text": "# Scheda inventata", "read_by": "Claude" }));
        assert_eq!(count(&c, "docs.list"), 0);
        let doc = run(&c, "labs.queue.check", json!({ "id": id }))["doc_id"].clone();
        let d = run(&c, "docs.get", json!({ "id": doc }));
        assert_eq!((d["tidied"].clone(), d["program_id"].clone(), d["applied_at"].clone(), d["date"].clone()), (json!("# Scheda inventata"), Value::Null, Value::Null, Value::Null));
        let other = add(&c, "nutrition", "da non tenere");
        assert_eq!(run(&c, "labs.queue.drop", json!({ "id": other }))["file_path"], "da non tenere.pdf");
        assert_eq!(run(&c, "labs.queue.undo", json!({ "batch": "b1" }))["docs"], 1);
        assert_eq!(count(&c, "docs.list"), 0);
    }

    /// SQLite ridà il numero di una riga tolta: «Annulla importazione» non deve portarsi via il referto che l'ha preso dopo.
    #[test]
    fn undo_never_takes_a_document_that_only_got_the_same_number() {
        let c = store::open(":memory:").unwrap();
        for (area, save, delete, list) in [("health", "health.documents.save", "health.documents.delete", "health.documents.list"), ("training", "docs.save", "docs.delete", "docs.list")] {
            let (a, _) = (add(&c, area, "A"), add(&c, area, "B"));
            run(&c, "labs.queue.set", json!({ "id": a, "date": "2026-02-01" }));
            let first = run(&c, "labs.queue.check", json!({ "id": a }))["doc_id"].clone();
            run(&c, delete, json!({ "id": first, "preview": false }));
            let other = run(&c, save, json!({ "area": area, "title": "Un altro inventato", "kind": "Referto", "date": "2026-03-01", "file_path": "altro.pdf", "file_type": "pdf" }))["id"].clone();
            assert_eq!(first, other, "{area}: la prova vale solo se il numero è lo stesso");
            assert_eq!(run(&c, "labs.queue.twin", json!({ "area": area, "digest": "d-A" })), Value::Null, "{area}: A non c'è più, si può rimettere");
            assert_eq!(run(&c, "labs.queue.undo", json!({ "batch": "b1", "preview": true }))["docs"], 0, "{area}: l'anteprima non lo conta");
            run(&c, "labs.queue.undo", json!({ "batch": "b1" }));
            let left = run(&c, list, json!({ "area": area }));
            assert_eq!((left.as_array().unwrap().len(), left[0]["title"].clone()), (1, json!("Un altro inventato")), "{area}");
        }
    }

    /// Una lettura nuova di un documento che non c'è più non scrive sopra quello che ha preso il suo numero.
    #[test]
    fn a_new_reading_never_lands_on_another_document() {
        let c = store::open(":memory:").unwrap();
        let save = |t: &str| run(&c, "health.documents.save", json!({ "title": t, "kind": "Referto", "date": "2026-03-01", "file_path": format!("{t}.pdf"), "file_type": "pdf" }))["id"].clone();
        let first = save("Primo");
        let q = run(&c, "labs.queue.add", json!({ "area": "health", "batch": "b2", "doc_id": first }))["id"].clone();
        run(&c, "health.documents.delete", json!({ "id": first }));
        assert_eq!(save("Secondo"), first);
        run(&c, "labs.queue.set", json!({ "id": q, "state": "ready", "title": "Primo riletto" }));
        assert!(dispatch(&c, "labs.queue.check", &json!({ "id": q })).is_err());
        assert_eq!(run(&c, "health.documents.get", json!({ "id": first }))["title"], "Secondo");
    }

    /// Le righe scritte prima di questo controllo non dicono di quale documento erano: da sole non eliminano niente, e si dice.
    #[test]
    fn a_row_without_identity_deletes_nothing() {
        let c = store::open(":memory:").unwrap();
        let (a, b) = (add(&c, "health", "vecchio"), add(&c, "health", "in attesa"));
        run(&c, "labs.queue.set", json!({ "id": a, "date": "2026-02-01" }));
        run(&c, "labs.queue.check", json!({ "id": a }));
        c.execute("UPDATE doc_queue SET doc_gid = NULL", []).unwrap();
        assert_eq!(run(&c, "labs.queue.twin", json!({ "area": "health", "digest": "d-vecchio" }))["title"], "vecchio", "lo stesso file c'è già");
        let u = run(&c, "labs.queue.undo", json!({ "batch": "b1" }));
        assert_eq!((u["docs"].clone(), u["kept"].clone(), u["files"].clone()), (json!(0), json!(1), json!(["in attesa.pdf"])));
        assert_eq!(count(&c, "health.documents.list"), 1);
        let _ = b;
    }
}
