//! Documenti di Allenamento e di Nutrizione: schede seguite in passato, piani ricevuti, appunti. Restano com'erano.
//!
//! - Il file sta solo sul dispositivo in cui è stato caricato; la riga viaggia, e dice da dove viene (`device`).
//! - `tidied` è la versione riordinata, che la persona ha controllato e salvato: non sostituisce l'originale.
//! - Un documento non diventa mai attivo da solo: `program_id` e `applied_at` si scrivono dopo che la persona ha scelto di usarlo.
//! - I documenti di Salute stanno in `documents`, con i loro consensi. Qui non passano.

use crate::store::{i, opt_i, opt_s, row, rows, s};
use crate::{Area, CoreError, CoreResult};
use rusqlite::Connection;
use serde_json::{json, Value};

pub const AREA: Area = Area {
    name: "docs",
    migrations: &["CREATE TABLE area_docs (id INTEGER PRIMARY KEY, area TEXT NOT NULL, title TEXT NOT NULL, date TEXT, author TEXT, note TEXT,
        file_path TEXT, file_type TEXT, device TEXT, tidied TEXT, tidied_by TEXT, tidied_at TEXT,
        program_id INTEGER REFERENCES programs(id) ON DELETE SET NULL, applied_at TEXT, created_at TEXT NOT NULL);"],
    tables: &["area_docs"],
    handle,
    summary: |_, _| Ok(Value::Null),
    seed_demo: |_| Ok(()),
};

const AREAS: [&str; 2] = ["training", "nutrition"];
/// Un documento lungo resta un documento: oltre, è un file da leggere altrove.
const LONGEST: usize = 200_000;

fn now() -> String {
    chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string()
}
fn invalid(text: &str) -> CoreError {
    CoreError::new("invalid_argument", text)
}
fn short(a: &Value, k: &str) -> Option<String> {
    opt_s(a, k).map(|x| x.trim().chars().take(300).collect::<String>()).filter(|x| !x.is_empty())
}
/// Le aree che chi chiama può vedere: le aggiunge il collegamento dell'IA. Dall'app manca, e si vede tutto.
fn visible(d: &Value, a: &Value) -> bool {
    a["allowed_areas"].as_array().is_none_or(|open| open.contains(&d["area"]))
}
fn get(conn: &Connection, id: i64, a: &Value) -> CoreResult<Value> {
    let d = row(conn, "SELECT * FROM area_docs WHERE id = ?1", [id], "documento")?;
    if visible(&d, a) { Ok(d) } else { Err(CoreError::not_found("documento")) }
}

fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        // { area?, q? } → dal più recente; quelli senza data in fondo. `tidied` non c'è: dice solo se esiste.
        "list" => {
            if let Some(x) = opt_s(a, "area") {
                if !AREAS.contains(&x.as_str()) {
                    return Err(CoreError::arg("area"));
                }
            }
            let q = format!("%{}%", opt_s(a, "q").unwrap_or_default().trim());
            let list = rows(conn, "SELECT id, area, title, date, author, note, file_path, file_type, device, tidied IS NOT NULL AS has_tidied, tidied_by, tidied_at, program_id, applied_at, created_at
                FROM area_docs WHERE (?1 IS NULL OR area = ?1) AND (title LIKE ?2 OR author LIKE ?2 OR note LIKE ?2 OR tidied LIKE ?2)
                ORDER BY date IS NULL, date DESC, id DESC", (opt_s(a, "area"), q))?;
            Ok(json!(list.into_iter().filter(|d| visible(d, a)).collect::<Vec<_>>()))
        }
        "get" => get(conn, i(a, "id")?, a),
        // { id?, area, title, date?, author?, note?, file_path?, file_type?, device? }. Con `id` cambia ciò che è indicato; `null` lo svuota.
        // Il file si mette una volta sola, alla creazione: un file diverso è un documento diverso.
        "save" => {
            let old = opt_i(a, "id").map(|id| get(conn, id, &Value::Null)).transpose()?;
            let pick = |k: &str| match (&old, a.get(k)) {
                (Some(o), None) => o[k].as_str().map(String::from),
                _ => short(a, k),
            };
            let title = pick("title").ok_or_else(|| invalid("Scrivi un nome per il documento."))?;
            let date = pick("date");
            if date.as_deref().is_some_and(|d| chrono::NaiveDate::parse_from_str(d, "%Y-%m-%d").is_err()) {
                return Err(invalid("La data del documento non è valida."));
            }
            if let Some(o) = &old {
                let id = o["id"].as_i64().unwrap_or(0);
                conn.execute("UPDATE area_docs SET title = ?1, date = ?2, author = ?3, note = ?4 WHERE id = ?5", (title, date, pick("author"), pick("note"), id))?;
                return get(conn, id, &Value::Null);
            }
            let area = s(a, "area")?;
            if !AREAS.contains(&area) {
                return Err(CoreError::arg("area"));
            }
            let file = short(a, "file_path");
            if file.as_deref().is_some_and(|p| p.contains('/') || p.contains('\\') || p.contains("..")) {
                return Err(invalid("Il file va indicato con il solo nome."));
            }
            conn.execute("INSERT INTO area_docs (area, title, date, author, note, file_path, file_type, device, created_at) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9)",
                (area, title, date, pick("author"), pick("note"), file, short(a, "file_type"), short(a, "device"), now()))?;
            get(conn, conn.last_insert_rowid(), &Value::Null)
        }
        // { id, text, by? }: la versione riordinata, dopo il controllo della persona. Vuota la toglie. L'originale non cambia.
        "tidy" => {
            let id = i(a, "id")?;
            get(conn, id, &Value::Null)?;
            let text = opt_s(a, "text").map(|t| t.trim().to_string()).filter(|t| !t.is_empty());
            if text.as_ref().is_some_and(|t| t.len() > LONGEST) {
                return Err(invalid("Il testo è troppo lungo."));
            }
            let when = text.as_ref().map(|_| now());
            conn.execute("UPDATE area_docs SET tidied = ?1, tidied_by = ?2, tidied_at = ?3 WHERE id = ?4", (&text, text.as_ref().and_then(|_| short(a, "by")), when, id))?;
            get(conn, id, &Value::Null)
        }
        // { id, program_id? }: la persona l'ha usato come scheda o come piano, passando dall'anteprima di quel comando.
        "used" => {
            let id = i(a, "id")?;
            let d = get(conn, id, &Value::Null)?;
            let program = opt_i(a, "program_id");
            if program.is_some() && d["area"] != "training" {
                return Err(CoreError::arg("program_id"));
            }
            if let Some(p) = program {
                row(conn, "SELECT id FROM programs WHERE id = ?1", [p], "scheda")?;
            }
            conn.execute("UPDATE area_docs SET program_id = ?1, applied_at = ?2 WHERE id = ?3", (program, now(), id))?;
            get(conn, id, &Value::Null)
        }
        // { id } → { deleted, file_path }: il file lo toglie l'app, quando non serve più nemmeno al cestino.
        "delete" => {
            let id = i(a, "id")?;
            let d = get(conn, id, &Value::Null)?;
            conn.execute("DELETE FROM area_docs WHERE id = ?1", [id])?;
            crate::files::ask(conn, "area_docs", d["file_path"].as_str())?;
            Ok(json!({ "deleted": true, "file_path": d["file_path"] }))
        }
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: docs.{cmd}"))),
    }
}

#[cfg(test)]
mod tests {
    use crate::{dispatch, store};
    use serde_json::{json, Value};

    fn run(c: &rusqlite::Connection, cmd: &str, a: Value) -> Value {
        dispatch(c, cmd, &a).unwrap_or_else(|e| panic!("{cmd}: {}", e.message))
    }

    #[test]
    fn a_document_stays_as_it_was_and_is_never_active_by_itself() {
        let c = store::open(":memory:").unwrap();
        let d = run(&c, "docs.save", json!({ "area": "nutrition", "title": " Piano inventato ", "date": "2024-03-01", "author": "Studio Z", "file_path": "a.pdf", "file_type": "pdf", "device": "Mac di prova" }));
        let id = d["id"].clone();
        assert_eq!((d["title"].clone(), d["applied_at"].clone()), (json!("Piano inventato"), Value::Null));
        run(&c, "docs.tidy", json!({ "id": id, "text": "Colazione: 40 g di avena", "by": "Claude" }));
        // Il piano di oggi non cambia: né la versione riordinata né il documento lo toccano.
        assert_eq!(run(&c, "nutrition.plan.get", json!({ "date": "2026-12-01" }))["enabled"].as_bool().unwrap_or(false), false);
        let e = run(&c, "docs.save", json!({ "id": id, "note": "Seguito per due mesi" }));
        assert_eq!((e["title"].clone(), e["author"].clone(), e["file_path"].clone(), e["tidied"].clone()), (json!("Piano inventato"), json!("Studio Z"), json!("a.pdf"), json!("Colazione: 40 g di avena")));
        assert_eq!(run(&c, "docs.save", json!({ "id": id, "date": null }))["date"], Value::Null);
        let l = run(&c, "docs.list", json!({ "area": "nutrition", "q": "avena" }));
        assert_eq!((l[0]["has_tidied"].clone(), l[0].get("tidied").is_none()), (json!(1), true));
        assert_eq!(run(&c, "docs.tidy", json!({ "id": id, "text": "" }))["tidied_by"], Value::Null);
        assert_eq!(run(&c, "docs.delete", json!({ "id": id }))["file_path"], "a.pdf");
        assert_eq!(run(&c, "docs.list", json!({})), json!([]));
    }

    #[test]
    fn each_area_sees_its_own_and_bad_values_are_refused() {
        let c = store::open(":memory:").unwrap();
        let t = run(&c, "docs.save", json!({ "area": "training", "title": "Scheda vecchia inventata" }))["id"].clone();
        run(&c, "docs.save", json!({ "area": "nutrition", "title": "Piano" }));
        assert_eq!(run(&c, "docs.list", json!({ "allowed_areas": ["nutrition"] })).as_array().unwrap().len(), 1);
        // Nel cestino il documento resta della sua area, e il suo file si toglie solo quando non serve più.
        let n = run(&c, "docs.save", json!({ "area": "nutrition", "title": "Da togliere", "file_path": "z.pdf" }))["id"].clone();
        let gone = run(&c, "trash.delete", json!({ "cmd": "docs.delete", "args": { "id": n }, "client": "", "preview": false }))["trash_id"].clone();
        assert_eq!(run(&c, "trash.area", json!({ "id": gone }))["area"], "nutrition");
        run(&c, "trash.restore", json!({ "id": gone }));
        assert_eq!(run(&c, "trash.forget", json!({}))["area_docs"], json!([]));
        run(&c, "trash.delete", json!({ "cmd": "docs.delete", "args": { "id": n }, "client": "", "preview": false }));
        assert_eq!(run(&c, "trash.forget", json!({}))["area_docs"], json!(["z.pdf"]));
        assert_eq!(dispatch(&c, "docs.get", &json!({ "id": t, "allowed_areas": ["nutrition"] })).unwrap_err().code, "not_found");
        for bad in [json!({ "area": "health", "title": "X" }), json!({ "area": "training", "title": " " }), json!({ "area": "training", "title": "X", "date": "ieri" }), json!({ "area": "training", "title": "X", "file_path": "../x" })] {
            assert!(dispatch(&c, "docs.save", &bad).is_err(), "{bad}");
        }
        assert!(dispatch(&c, "docs.used", &json!({ "id": t, "program_id": 999 })).is_err());
        // Tolta la scheda che ne è nata, il documento resta.
        run(&c, "system.load_demo", json!({}));
        let t = run(&c, "docs.save", json!({ "area": "training", "title": "Scheda" }))["id"].clone();
        let p = run(&c, "training.programs.duplicate", json!({ "id": run(&c, "training.programs.list", json!({}))[0]["id"] }))["id"].clone();
        assert_eq!(run(&c, "docs.used", json!({ "id": t, "program_id": p }))["program_id"], p);
        run(&c, "training.programs.delete", json!({ "id": p }));
        assert_eq!(run(&c, "docs.get", json!({ "id": t }))["program_id"], Value::Null);
    }
}
