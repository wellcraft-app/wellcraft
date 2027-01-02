//! Foto e documenti sul disco: quali servono ancora e quali si possono togliere.
//!
//! I file stanno accanto all'archivio e non si sincronizzano; le righe sì. Un file può quindi restare senza riga: eliminato
//! dall'altro dispositivo, sostituito da un'importazione, o rimasto da una chiusura a metà. L'app dice quali file ci sono,
//! qui si decide, l'app toglie.
//!
//! Da solo se ne va soltanto un file che WellCraft sa di avere scollegato, e lo sa da un segno scritto in quel momento:
//!
//! - **chiesto**: la persona ha eliminato qui la sua voce. Si toglie appena il cestino non lo usa più, e a ogni avvio finché
//!   non riesce.
//! - **scollegato**: la voce l'ha tolta, o cambiata, un altro dispositivo. Si toglie se è ancora senza voce dopo 24 ore, e solo
//!   se nessuna copia dei dati lo nomina (`unless_copied`): con quella copia si torna indietro. Le copie le guarda l'app.
//! - **confermato**: non aveva un segno, la persona l'ha visto nell'elenco e ha detto di toglierlo; oppure nel modulo ha messo un altro
//!   file al suo posto. Vale anche qui `unless_copied`.
//!
//! Un file senza voce e **senza segno** non si toglie mai: c'era prima di questo controllo, o prima di un'importazione, o non si
//! sa da dove viene. Si mostra (`held`) e decide la persona. Non serve un elenco di «quelli di prima», che si potrebbe perdere:
//! se un segno manca, il file resta.
//! Nel dubbio restano anche gli scollegati: troppi insieme, archivio che di quella cartella non sa niente, archivio rovinato.
//!
//! `_files_loose` resta su questo dispositivo: non si sincronizza e non si esporta.

use crate::store::rows;
use crate::{Area, CoreError, CoreResult};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};

pub const AREA: Area = Area {
    name: "files",
    migrations: &["CREATE TABLE _files_loose (path TEXT PRIMARY KEY, seen TEXT NOT NULL, asked INTEGER NOT NULL DEFAULT 0);"],
    tables: &[],
    handle,
    summary: |_, _| Ok(Value::Null),
    seed_demo: |_| Ok(()),
};

/// Tabella, colonna, cartella accanto all'archivio.
const PLACES: [(&str, &str, &str); 3] = [("documents", "file_path", "Salute/Documenti"), ("area_docs", "file_path", "Documenti"), ("progress_photos", "path", "Foto")];
const WAIT_HOURS: i64 = 24;
/// Più di così, e più della metà di tutti i file: qualcosa non torna, e non si tocca niente.
const FEW: usize = 3;
/// Perché un file è segnato: `asked`. 0 e 2 li scriveva la prima versione del controllo per file che non sapeva di chi fossero:
/// non valgono più, quel file è senza segno.
const ASKED: i64 = 1;
const UNLINKED: i64 = 3;
const CONFIRMED: i64 = 4;
/// Il segno che ferma tutto mentre ci sono i dati di prova: i file di prima sono della persona.
const DEMO: &str = "*";

fn now() -> String {
    chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string()
}
/// La cartella e il solo nome. `None` se il valore non indica un file delle nostre cartelle.
fn path(folder: &str, value: &str) -> Option<String> {
    let name = if folder == "Foto" { value.strip_prefix("Foto/").unwrap_or(value) } else { value };
    (!name.is_empty() && !name.contains(['/', '\\']) && name != "." && name != "..").then(|| format!("{folder}/{name}"))
}
fn folder_of(table: &str) -> Option<(&'static str, &'static str)> {
    PLACES.iter().find(|p| p.0 == table).map(|p| (p.1, p.2))
}

/// I file di una voce che c'è, compresi i documenti in arrivo ancora da controllare.
fn owned(conn: &Connection) -> CoreResult<BTreeSet<String>> {
    let mut out = BTreeSet::new();
    for (table, col, folder) in PLACES {
        for r in rows(conn, &format!("SELECT {col} AS f FROM {table} WHERE {col} <> ''"), [])? {
            out.extend(path(folder, r["f"].as_str().unwrap_or("")));
        }
    }
    for r in rows(conn, "SELECT area, file_path AS f FROM doc_queue WHERE state <> 'done' AND file_path <> ''", [])? {
        out.extend(path(if r["area"] == "health" { "Salute/Documenti" } else { "Documenti" }, r["f"].as_str().unwrap_or("")));
    }
    Ok(out)
}

/// I file di ciò che si può ancora rimettere: cestino e voci eliminate in blocco altrove. `None` se una copia non si legge.
fn kept(conn: &Connection) -> CoreResult<Option<BTreeSet<String>>> {
    let mut out = BTreeSet::new();
    let mut add = |table: &str, row: &Value| {
        if let Some((col, folder)) = folder_of(table) {
            out.extend(path(folder, row[col].as_str().unwrap_or("")));
        }
    };
    for r in rows(conn, "SELECT content FROM trash UNION ALL SELECT content FROM health_trash", [])? {
        let Ok(Value::Array(items)) = serde_json::from_str(r["content"].as_str().unwrap_or("")) else { return Ok(None) };
        for it in &items {
            for k in ["row", "before", "after"] {
                add(it["tbl"].as_str().unwrap_or(""), &it[k]);
            }
        }
    }
    for r in rows(conn, "SELECT tbl, row FROM _sync_removed WHERE row <> ''", [])? {
        let Ok(row) = serde_json::from_str::<Value>(r["row"].as_str().unwrap_or("")) else { return Ok(None) };
        add(r["tbl"].as_str().unwrap_or(""), &row);
    }
    Ok(Some(out))
}

/// La persona ha tolto la voce di questo file. `table` è quella della voce.
pub(crate) fn ask(conn: &Connection, table: &str, value: Option<&str>) -> CoreResult<()> {
    let Some(p) = folder_of(table).and_then(|(_, folder)| path(folder, value?)) else { return Ok(()) };
    conn.execute("INSERT INTO _files_loose (path, seen, asked) VALUES (?1, ?2, ?3) ON CONFLICT(path) DO UPDATE SET asked = excluded.asked", (p, now(), ASKED))?;
    Ok(())
}
/// La persona ha messo un altro file al posto di questo: se ne va, ma non finché una copia dei dati lo nomina (`unless_copied`).
pub(crate) fn replaced(conn: &Connection, table: &str, before: &str) -> CoreResult<()> {
    let Some(p) = folder_of(table).and_then(|(_, folder)| path(folder, before)) else { return Ok(()) };
    conn.execute("INSERT INTO _files_loose (path, seen, asked) VALUES (?1, ?2, ?3) ON CONFLICT(path) DO UPDATE SET asked = excluded.asked WHERE asked <> ?4", (p, now(), CONFIRMED, ASKED))?;
    Ok(())
}
/// Un altro dispositivo ha tolto questa voce (`after` vuoto), o le ha cambiato il file. `before` è com'era.
pub(crate) fn unlinked(conn: &Connection, table: &str, before: &Value, after: &Value) -> CoreResult<()> {
    let Some((col, folder)) = folder_of(table).filter(|(col, _)| before[*col] != after[*col]) else { return Ok(()) };
    let Some(p) = before[col].as_str().and_then(|f| path(folder, f)) else { return Ok(()) };
    // Il giorno comincia adesso. Ciò che ha chiesto la persona conta di più.
    conn.execute("INSERT INTO _files_loose (path, seen, asked) VALUES (?1, ?2, ?3) ON CONFLICT(path) DO UPDATE SET seen = excluded.seen, asked = excluded.asked WHERE asked <> ?4", (p, now(), UNLINKED, ASKED))?;
    Ok(())
}
/// Un file che ha di nuovo una voce non è più da togliere: è tornata dal cestino, o la persona l'ha salvata un'altra volta.
/// Lo vede anche `check`, ma prima può arrivare un'importazione, che toglie la voce e non il segno.
pub(crate) fn back(conn: &Connection) -> CoreResult<()> {
    for p in owned(conn)? {
        conn.execute("DELETE FROM _files_loose WHERE path = ?1", [p])?;
    }
    Ok(())
}
/// Un'importazione sta per sostituire i dati: dei file di adesso si riparte da capo. Resta solo ciò che la persona aveva già
/// eliminato e non ha rimesso; gli altri, se nei dati nuovi non hanno una voce, si mostrano.
pub(crate) fn start_over(conn: &Connection) -> CoreResult<()> {
    back(conn)?;
    conn.execute("DELETE FROM _files_loose WHERE asked <> ?1", [ASKED])?;
    Ok(())
}
pub(crate) fn pause_for_demo(conn: &Connection) -> CoreResult<()> {
    conn.execute("INSERT OR IGNORE INTO _files_loose (path, seen) VALUES (?1, ?2)", (DEMO, now()))?;
    Ok(())
}
pub(crate) fn forget_marks(conn: &Connection) -> CoreResult<()> {
    conn.execute("DELETE FROM _files_loose", [])?;
    Ok(())
}
/// Di questi file, quelli che non servono più a nessuno.
pub(crate) fn free(conn: &Connection, table: &str, list: Vec<String>) -> CoreResult<Vec<String>> {
    let (Some((_, folder)), Some(mut used)) = (folder_of(table), kept(conn)?) else { return Ok(Vec::new()) };
    used.extend(owned(conn)?);
    Ok(list.into_iter().filter(|f| path(folder, f).is_some_and(|p| !used.contains(&p))).collect())
}

fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        // → { files }: i file che hanno una voce. Solo questi escono in un'esportazione.
        "owned" => Ok(json!({ "files": owned(conn)? })),
        // { present: [percorsi] } → { remove, unless_copied, waiting, held?: { why, count, files } }
        "check" => check(conn, a),
        // { present, files }: la persona ha visto `files` nell'elenco e conferma di toglierli. Solo quelli che non servono al cestino
        // e non hanno una voce: può essere arrivata intanto.
        "ask" => {
            if let Some(mut used) = kept(conn)? {
                used.extend(owned(conn)?);
                let there = list(a, "present")?;
                for p in list(a, "files")?.difference(&used).filter(|p| there.contains(*p)) {
                    conn.execute("INSERT INTO _files_loose (path, seen, asked) VALUES (?1, ?2, ?3) ON CONFLICT(path) DO UPDATE SET asked = excluded.asked WHERE asked <> ?4", (p, now(), CONFIRMED, ASKED))?;
                }
            }
            check(conn, a)
        }
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: files.{cmd}"))),
    }
}

fn list(a: &Value, key: &'static str) -> CoreResult<BTreeSet<String>> {
    Ok(a[key].as_array().ok_or_else(|| CoreError::arg(key))?.iter().filter_map(|p| p.as_str().map(String::from)).collect())
}

fn check(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let present = list(a, "present")?;
    let tx = crate::store::begin(conn)?;
    if tx.query_row("SELECT EXISTS(SELECT 1 FROM _files_loose WHERE path = ?1)", [DEMO], |r| r.get(0))? {
        return Ok(json!({ "remove": [], "unless_copied": [], "waiting": 0 }));
    }
    // Le voci eliminate altrove si possono rimettere per 30 giorni se sono almeno venti; le altre solo fino a fine giornata.
    crate::sync::prune_removed(&tx)?;
    let owned = owned(&tx)?;
    let Some(kept) = kept(&tx)? else { return stopped(tx, "damaged", present.difference(&owned).count()) };
    let mut marks: BTreeMap<String, (String, i64)> = rows(&tx, "SELECT path, seen, asked FROM _files_loose", [])?
        .into_iter()
        .map(|r| (r["path"].as_str().unwrap_or("").to_string(), (r["seen"].as_str().unwrap_or("").to_string(), r["asked"].as_i64().unwrap_or(0))))
        .collect();
    // Un file che ha di nuovo una voce, o che non c'è più, non è da togliere.
    marks.retain(|p, (_, asked)| present.contains(p) && !owned.contains(p) && [ASKED, UNLINKED, CONFIRMED].contains(asked));
    let (at, limit) = (now(), (chrono::Local::now() - chrono::Duration::hours(WAIT_HOURS)).format("%Y-%m-%dT%H:%M:%S").to_string());
    for (p, (seen, _)) in &mut marks {
        // Finché serve a rimettere una voce il suo giorno non è cominciato; con l'orologio spostato indietro ricomincia.
        if kept.contains(p) || *seen > at {
            *seen = at.clone();
        }
    }
    let (mut remove, mut confirmed, mut gone, mut held, mut unknown) = (Vec::new(), Vec::new(), Vec::new(), Vec::new(), false);
    for p in present.iter().filter(|p| !owned.contains(*p) && !kept.contains(*p)) {
        match marks.get(p).map(|m| m.1) {
            Some(ASKED) => remove.push(p.clone()),
            Some(CONFIRMED) => confirmed.push(p.clone()),
            Some(_) => {
                unknown |= !known(&tx, p)?;
                gone.push(p.clone());
            }
            None => held.push(p.clone()),
        }
    }
    tx.execute("DELETE FROM _files_loose", [])?;
    for (p, (seen, asked)) in &marks {
        tx.execute("INSERT INTO _files_loose (path, seen, asked) VALUES (?1, ?2, ?3)", (p, seen, asked))?;
    }
    if unknown || gone.len() > FEW && gone.len() * 2 > present.len() {
        held.append(&mut gone);
        held.sort();
    }
    let (late, waiting): (Vec<_>, Vec<_>) = gone.into_iter().partition(|p| marks[p].0 <= limit);
    confirmed.extend(late);
    // Prima di togliere qualcosa, l'archivio deve essere sano: uno rovinato può aver perso delle righe.
    if !(remove.is_empty() && confirmed.is_empty()) && tx.query_row("PRAGMA integrity_check(1)", [], |r| r.get::<_, String>(0)).map_or(true, |x| x != "ok") {
        return stopped(tx, "damaged", remove.len() + confirmed.len());
    }
    tx.commit()?;
    confirmed.sort();
    let mut out = json!({ "remove": remove, "unless_copied": confirmed, "waiting": waiting.len() });
    if !held.is_empty() {
        out["held"] = json!({ "why": "loose", "count": held.len(), "files": held });
    }
    Ok(out)
}
/// Non si tocca niente, nemmeno i segni.
fn stopped(tx: crate::store::Tx, why: &str, count: usize) -> CoreResult<Value> {
    drop(tx);
    Ok(json!({ "remove": [], "unless_copied": [], "waiting": 0, "held": { "why": why, "count": count, "files": [] } }))
}
/// Questo archivio ha, o ha avuto, voci di quella cartella? Se no è un archivio nuovo, o un altro: i suoi file non li conosce.
fn known(conn: &Connection, p: &str) -> CoreResult<bool> {
    let Some((table, ..)) = PLACES.iter().find(|x| p.rsplit_once('/').is_some_and(|(f, _)| f == x.2)) else { return Ok(false) };
    Ok(conn.query_row(&format!("SELECT EXISTS(SELECT 1 FROM {table}) OR EXISTS(SELECT 1 FROM _sync_tomb WHERE tbl = ?1)"), [table], |r| r.get(0))?)
}

#[cfg(test)]
mod tests {
    use crate::{dispatch, store};
    use rusqlite::Connection;
    use serde_json::{json, Value};

    fn dev() -> Connection {
        store::open(":memory:").unwrap()
    }
    fn run(c: &Connection, cmd: &str, a: Value) -> Value {
        dispatch(c, cmd, &a).unwrap_or_else(|e| panic!("{cmd}: {}", e.message))
    }
    /// Un controllo con questi file sul disco.
    /// Qui le copie recenti non ci sono: i due elenchi sono uno solo.
    fn check(c: &Connection, present: &[&str]) -> Value {
        let mut r = run(c, "files.check", json!({ "present": present }));
        let more = r.as_object_mut().unwrap().remove("unless_copied").unwrap();
        r["remove"].as_array_mut().unwrap().extend(more.as_array().unwrap().clone());
        r
    }
    /// Come se fossero passate `h` ore dal primo controllo.
    fn hours(c: &Connection, h: i64) {
        let at = (chrono::Local::now() - chrono::Duration::hours(h)).format("%Y-%m-%dT%H:%M:%S").to_string();
        c.execute("UPDATE _files_loose SET seen = ?1 WHERE path <> '*'", [at]).unwrap();
    }
    fn doc(c: &Connection, file: &str) -> i64 {
        run(c, "docs.save", json!({ "area": "training", "title": file, "file_path": file, "file_type": "pdf" }))["id"].as_i64().unwrap()
    }
    fn paper(c: &Connection, file: &str) -> i64 {
        run(c, "health.documents.save", json!({ "title": file, "kind": "Referto", "date": "2026-12-01", "file_path": file, "file_type": "pdf" }))["id"].as_i64().unwrap()
    }
    fn send(from: &Connection, to: &Connection) {
        let p = run(from, "sync.export_since", json!({ "since": 0 }));
        run(to, "sync.apply", json!({ "packet": p }));
    }

    /// Caso 1: il file sta qui, la voce si elimina sull'altro dispositivo.
    #[cfg(not(feature = "store"))] // La versione pubblica scarta e non mostra Salute: la prova equivalente è in sync/tests_store.rs.
    #[test]
    fn a_file_deleted_elsewhere_goes_after_a_day() {
        let (here, there) = (dev(), dev());
        doc(&here, "resta.pdf");
        doc(&here, "via.pdf");
        paper(&here, "referto.pdf");
        send(&here, &there);
        let id = |c: &Connection, t: &str| run(c, "docs.list", json!({})).as_array().unwrap().iter().find(|d| d["title"] == t).unwrap()["id"].clone();
        run(&there, "docs.delete", json!({ "id": id(&there, "via.pdf") }));
        run(&there, "health.documents.delete", json!({ "id": 1 }));
        send(&there, &here);
        let all = ["Documenti/resta.pdf", "Documenti/via.pdf", "Salute/Documenti/referto.pdf"];
        assert_eq!(check(&here, &all), json!({ "remove": [], "waiting": 0 }), "fino a fine giornata la voce si può ancora rimettere");
        here.execute("UPDATE _sync_removed SET day = '2026-01-02', at = ?1", [chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string()]).unwrap();
        let r = check(&here, &all);
        assert_eq!((r["remove"].clone(), r["waiting"].clone()), (json!([]), json!(2)), "il giorno comincia quando la voce non si può più rimettere");
        hours(&here, 23);
        assert_eq!(check(&here, &all)["remove"], json!([]), "prima di un giorno no");
        hours(&here, 24);
        assert_eq!(check(&here, &all)["remove"], json!(["Documenti/via.pdf", "Salute/Documenti/referto.pdf"]));
        // Tolti: del segno non resta niente.
        assert_eq!(check(&here, &all[..1]), json!({ "remove": [], "waiting": 0 }));
        assert_eq!(here.query_row("SELECT COUNT(*) FROM _files_loose", [], |r| r.get::<_, i64>(0)).unwrap(), 0);
    }

    /// La riga arriva dopo: il file è buono e il segno si toglie.
    #[test]
    fn a_row_that_arrives_later_saves_its_file() {
        let c = dev();
        doc(&c, "a.pdf");
        assert_eq!(check(&c, &["Documenti/a.pdf", "Documenti/tardi.pdf"])["held"]["count"], 1);
        doc(&c, "tardi.pdf");
        hours(&c, 48);
        assert_eq!(check(&c, &["Documenti/a.pdf", "Documenti/tardi.pdf"]), json!({ "remove": [], "waiting": 0 }));
        // Una riga sparita senza che si sappia perché: il file resta e si mostra.
        c.execute("DELETE FROM area_docs WHERE title = 'tardi.pdf'", []).unwrap();
        assert_eq!(check(&c, &["Documenti/a.pdf", "Documenti/tardi.pdf"]), json!({ "remove": [], "waiting": 0, "held": { "why": "loose", "count": 1, "files": ["Documenti/tardi.pdf"] } }));
    }

    /// Eliminato, rimesso dal cestino, poi un'importazione prima di ogni controllo: il file serve alla copia dei dati, non va via da solo.
    #[test]
    fn a_file_put_back_from_the_trash_survives_an_import() {
        for back in ["trash.restore", "salvato di nuovo"] {
            let c = dev();
            let empty = run(&c, "system.export_all", json!({}));
            let id = paper(&c, "a.pdf");
            let gone = run(&c, "trash.delete", json!({ "cmd": "health.documents.delete", "args": { "id": id }, "client": "", "preview": false }));
            if back == "trash.restore" { run(&c, back, json!({ "id": gone["trash_id"] })); } else { paper(&c, "a.pdf"); }
            assert_eq!(c.query_row("SELECT COUNT(*) FROM documents WHERE file_path = 'a.pdf'", [], |r| r.get::<_, i64>(0)).unwrap(), 1, "{back}: la voce è tornata");
            run(&c, "system.import_all", empty);
            let r = run(&c, "files.check", json!({ "present": ["Salute/Documenti/a.pdf"] }));
            assert_eq!((r["remove"].clone(), r["unless_copied"].clone(), r["held"]["files"].clone()), (json!([]), json!([]), json!(["Salute/Documenti/a.pdf"])), "{back}: {r}");
        }
        // Ciò che la persona ha eliminato e non ha rimesso va via come prima.
        let c = dev();
        let empty = run(&c, "system.export_all", json!({}));
        let id = paper(&c, "b.pdf");
        run(&c, "health.documents.delete", json!({ "id": id }));
        run(&c, "system.import_all", empty);
        assert_eq!(run(&c, "files.check", json!({ "present": ["Salute/Documenti/b.pdf"] }))["remove"], json!(["Salute/Documenti/b.pdf"]));
    }

    /// Caso 2: un'importazione o un ripristino sostituisce i dati. I file di prima restano e si mostrano, anche dopo un giorno.
    #[test]
    fn replacing_everything_keeps_the_old_files_and_shows_them() {
        let c = dev();
        doc(&c, "comune.pdf");
        let dump = run(&c, "system.export_all", json!({}));
        for i in 0..6 {
            paper(&c, &format!("vecchio{i}.pdf"));
        }
        run(&c, "training.photos.add", json!({ "date": "2026-12-01", "path": "Foto/vecchia.jpg" }));
        run(&c, "system.import_all", dump);
        let mut all = vec!["Documenti/comune.pdf".to_string(), "Foto/vecchia.jpg".into()];
        all.extend((0..6).map(|i| format!("Salute/Documenti/vecchio{i}.pdf")));
        let all: Vec<&str> = all.iter().map(String::as_str).collect();
        for h in [0, 48] {
            hours(&c, h);
            let r = check(&c, &all);
            assert_eq!((r["remove"].clone(), r["held"]["count"].clone()), (json!([]), json!(7)), "{r}");
            assert!(!r["held"]["files"].to_string().contains("comune.pdf"));
        }
        // Con la conferma vanno via, ma finché una copia li nomina l'app li tiene: per questo stanno in `unless_copied`.
        for cmd in ["files.ask", "files.check"] {
            let r = run(&c, cmd, json!({ "present": all, "files": ["Foto/vecchia.jpg"] }));
            assert_eq!((r["remove"].clone(), r["unless_copied"].clone(), r["held"]["count"].clone()), (json!([]), json!(["Foto/vecchia.jpg"]), json!(6)));
        }
        // Un altro ripristino: si riparte da capo, anche per ciò che era confermato o scollegato. Non per ciò che è eliminato.
        c.execute("INSERT INTO _files_loose (path, seen, asked) VALUES ('Salute/Documenti/vecchio0.pdf', '2026-01-01T00:00:00', 3)", []).unwrap();
        run(&c, "docs.delete", json!({ "id": 1 }));
        let dump = run(&c, "system.export_all", json!({}));
        run(&c, "system.import_all", dump);
        let r = check(&c, &all);
        assert_eq!((r["remove"].clone(), r["held"]["count"].clone()), (json!(["Documenti/comune.pdf"]), json!(7)));
        // Un'importazione che non riesce non chiede niente.
        let d = dev();
        doc(&d, "mio.pdf");
        assert!(dispatch(&d, "system.import_all", &json!({ "format": "wellcraft", "tables": { "area_docs": [{ "boh": 1 }] } })).is_err());
        assert_eq!(d.query_row("SELECT COUNT(*) FROM _files_loose", [], |r| r.get::<_, i64>(0)).unwrap(), 0);
    }

    /// Caso 3 e 4: l'app si è chiusa prima di togliere il file, o non ci è riuscita. Al controllo dopo si riprova, senza aspettare.
    #[test]
    fn what_the_person_deleted_is_tried_again() {
        let c = dev();
        doc(&c, "resta.pdf");
        let id = doc(&c, "via.pdf");
        let all = ["Documenti/resta.pdf", "Documenti/via.pdf"];
        run(&c, "trash.delete", json!({ "cmd": "docs.delete", "args": { "id": id }, "client": "", "preview": false }));
        assert_eq!(check(&c, &all)["remove"], json!([]), "finché c'è «Annulla» il file serve");
        assert_eq!(run(&c, "trash.forget", json!({}))["area_docs"], json!(["via.pdf"]));
        for _ in 0..2 {
            assert_eq!(check(&c, &all)["remove"], json!(["Documenti/via.pdf"]), "finché il file c'è, si riprova");
        }
        // Lo stesso per i documenti in arrivo: tolti uno per uno o tutti insieme.
        for (n, cmd) in [("uno", "labs.queue.drop"), ("tutti", "labs.queue.undo")] {
            let q = run(&c, "labs.queue.add", json!({ "area": "health", "batch": n, "original": "x.pdf", "title": n, "file_path": format!("{n}.pdf"), "file_type": "pdf" }));
            let p = format!("Salute/Documenti/{n}.pdf");
            assert_eq!(check(&c, &["Documenti/resta.pdf", &p]), json!({ "remove": [], "waiting": 0 }), "in arrivo: il file serve");
            run(&c, cmd, if n == "uno" { json!({ "id": q["id"] }) } else { json!({ "batch": n }) });
            assert_eq!(check(&c, &["Documenti/resta.pdf", &p])["remove"], json!([p]));
        }
        // Il file di un documento cambiato con un altro.
        let old = paper(&c, "prima.pdf");
        run(&c, "health.documents.save", json!({ "id": old, "title": "x", "kind": "Referto", "date": "2026-12-01", "file_path": "dopo.pdf", "file_type": "pdf" }));
        assert_eq!(check(&c, &["Salute/Documenti/prima.pdf", "Salute/Documenti/dopo.pdf"])["remove"], json!(["Salute/Documenti/prima.pdf"]));
    }

    /// Sostituito nel modulo: va via solo se nessuna copia lo nomina. Tolto, o eliminato con il documento: va via e basta.
    #[test]
    fn a_file_replaced_in_the_form_waits_for_the_copies() {
        let c = dev();
        let save = |id: i64, file: &str| run(&c, "health.documents.save", json!({ "id": id, "title": "x", "kind": "Referto", "date": "2026-12-01", "file_path": file, "file_type": "pdf" }));
        let lists = |p: &str| {
            let r = run(&c, "files.check", json!({ "present": [p] }));
            (r["remove"].clone(), r["unless_copied"].clone())
        };
        let (none, one) = (json!([]), |p: &str| json!([p]));
        let id = paper(&c, "prima.pdf");
        save(id, "dopo.pdf");
        for _ in 0..2 {
            assert_eq!(lists("Salute/Documenti/prima.pdf"), (none.clone(), one("Salute/Documenti/prima.pdf")));
        }
        save(id, "");
        assert_eq!(lists("Salute/Documenti/dopo.pdf"), (one("Salute/Documenti/dopo.pdf"), none.clone()), "tolto dalla persona");
        let id = paper(&c, "altro.pdf");
        run(&c, "health.documents.delete", json!({ "id": id }));
        assert_eq!(lists("Salute/Documenti/altro.pdf"), (one("Salute/Documenti/altro.pdf"), none), "eliminato con il documento");
    }

    /// Un altro dispositivo mette un file nuovo nella stessa voce: quello di prima è scollegato. Due versioni in contrasto no:
    /// quella di qui si può ancora scegliere.
    #[cfg(not(feature = "store"))] // La versione pubblica scarta e non mostra Salute: la prova equivalente è in sync/tests_store.rs.
    #[test]
    fn a_file_replaced_elsewhere_goes_after_a_day() {
        let (here, there) = (dev(), dev());
        paper(&here, "prima.pdf");
        send(&here, &there);
        let new = |file: &str| json!({ "id": 1, "title": "x", "kind": "Referto", "date": "2026-12-01", "file_path": file, "file_type": "pdf" });
        run(&there, "health.documents.save", new("dopo.pdf"));
        send(&there, &here);
        let all = ["Salute/Documenti/dopo.pdf", "Salute/Documenti/prima.pdf"];
        assert_eq!(check(&here, &all), json!({ "remove": [], "waiting": 1 }));
        hours(&here, 24);
        assert_eq!(check(&here, &all)["remove"], json!(["Salute/Documenti/prima.pdf"]));

        let (a, b) = (dev(), dev());
        paper(&a, "prima.pdf");
        send(&a, &b);
        run(&a, "health.documents.save", new("mia.pdf"));
        run(&b, "health.documents.save", new("sua.pdf"));
        send(&b, &a);
        let all = ["Salute/Documenti/mia.pdf", "Salute/Documenti/sua.pdf"];
        check(&a, &all);
        hours(&a, 48);
        assert_eq!(check(&a, &all)["remove"], json!([]), "la versione in contrasto non si toglie da sola");
    }

    /// Rimessa la voce, il file è di nuovo suo.
    #[cfg(not(feature = "store"))] // La versione pubblica scarta e non mostra Salute: la prova equivalente è in sync/tests_store.rs.
    #[test]
    fn a_restored_entry_keeps_its_file() {
        let c = dev();
        let id = paper(&c, "a.pdf");
        run(&c, "trash.delete", json!({ "cmd": "health.documents.delete", "args": { "id": id }, "client": "Claude", "preview": false }));
        hours(&c, 100);
        assert_eq!(check(&c, &["Salute/Documenti/a.pdf"])["remove"], json!([]), "nel cestino dell'IA");
        let t = run(&c, "trash.list", json!({}))[0]["id"].clone();
        run(&c, "trash.restore", json!({ "id": t }));
        hours(&c, 100);
        assert_eq!(check(&c, &["Salute/Documenti/a.pdf"]), json!({ "remove": [], "waiting": 0 }));
        assert_eq!(run(&c, "trash.empty", json!({}))["documents"], json!([]));
        assert_eq!(check(&c, &["Salute/Documenti/a.pdf"])["remove"], json!([]));
    }

    /// Venti voci eliminate altrove si possono rimettere per 30 giorni: i loro file restano.
    #[test]
    fn files_of_a_recoverable_bulk_removal_stay() {
        let (here, there) = (dev(), dev());
        for i in 0..25 {
            doc(&here, &format!("{i}.pdf"));
        }
        send(&here, &there);
        for d in run(&there, "docs.list", json!({})).as_array().unwrap() {
            run(&there, "docs.delete", json!({ "id": d["id"] }));
        }
        send(&there, &here);
        let all: Vec<String> = (0..25).map(|i| format!("Documenti/{i}.pdf")).collect();
        let all: Vec<&str> = all.iter().map(String::as_str).collect();
        assert_eq!(run(&here, "docs.list", json!({})), json!([]));
        assert_eq!(check(&here, &all), json!({ "remove": [], "waiting": 0 }));
        let mut sorted = all.clone();
        sorted.sort();
        // Passati i 30 giorni sono sciolti, ma sono tutti: non si toglie niente e lo si dice.
        here.execute("DELETE FROM _sync_removed", []).unwrap();
        check(&here, &all);
        hours(&here, 48);
        let r = check(&here, &all);
        assert_eq!((r["remove"].clone(), r["held"].clone()), (json!([]), json!({ "why": "loose", "count": 25, "files": sorted })));
        // La persona lo legge e decide.
        assert_eq!(run(&here, "files.ask", json!({ "present": all, "files": all }))["unless_copied"].as_array().unwrap().len(), 25);
    }

    /// Un archivio nuovo accanto a file vecchi: l'archivio vero può essere altrove, i file non si toccano.
    #[test]
    fn a_new_archive_never_touches_files_it_does_not_know() {
        let c = dev();
        for h in [0, 48] {
            hours(&c, h);
            let r = check(&c, &["Salute/Documenti/a.pdf"]);
            assert_eq!(r["remove"], json!([]));
            assert_eq!(r["held"], json!({ "why": "loose", "count": 1, "files": ["Salute/Documenti/a.pdf"] }));
        }
        // Dati di prova: i file di prima sono della persona, e non se ne parla.
        let d = dev();
        doc(&d, "mio.pdf");
        run(&d, "system.load_demo", json!({}));
        assert_eq!(check(&d, &["Documenti/mio.pdf"]), json!({ "remove": [], "waiting": 0 }));
        hours(&d, 48);
        assert_eq!(check(&d, &["Documenti/mio.pdf"]), json!({ "remove": [], "waiting": 0 }));
    }

    /// Una copia che non si legge potrebbe usare qualunque file.
    #[test]
    fn an_unreadable_copy_stops_everything() {
        let c = dev();
        doc(&c, "a.pdf");
        c.execute("INSERT INTO trash (cmd, area, title, client, at, content) VALUES ('docs.delete', 'training', 'x', 'Claude', '2026-12-01', '[{rotto')", []).unwrap();
        check(&c, &["Documenti/a.pdf", "Documenti/b.pdf"]);
        hours(&c, 48);
        let r = check(&c, &["Documenti/a.pdf", "Documenti/b.pdf"]);
        assert_eq!((r["remove"].clone(), r["held"]["why"].clone()), (json!([]), json!("damaged")));
    }

    #[test]
    fn owned_lists_only_files_with_an_entry() {
        let c = dev();
        doc(&c, "a.pdf");
        let id = paper(&c, "b.pdf");
        run(&c, "training.photos.add", json!({ "date": "2026-12-01", "path": "Foto/c.jpg" }));
        run(&c, "labs.queue.add", json!({ "area": "training", "batch": "b", "original": "d.pdf", "title": "d", "file_path": "d.pdf", "file_type": "pdf" }));
        assert_eq!(run(&c, "files.owned", json!({}))["files"], json!(["Documenti/a.pdf", "Documenti/d.pdf", "Foto/c.jpg", "Salute/Documenti/b.pdf"]));
        run(&c, "health.documents.delete", json!({ "id": id }));
        assert!(!run(&c, "files.owned", json!({}))["files"].to_string().contains("b.pdf"));
        // I nomi arrivano anche da altri dispositivi: niente percorsi.
        c.execute("INSERT INTO progress_photos (date, path) VALUES ('2026-12-01', 'Foto/../wellcraft.sqlite')", []).unwrap();
        assert!(!run(&c, "files.owned", json!({}))["files"].to_string().contains("wellcraft"));
    }

    /// Chi aggiorna: i file che erano già senza una voce non si tolgono mai da soli, nemmeno dopo un giorno e un riavvio.
    /// Un documento eliminato davvero invece va via.
    #[test]
    fn files_already_without_an_entry_are_never_removed_alone() {
        let dir = std::env::temp_dir().join(format!("wc-file-di-prima-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let db = dir.join("a.sqlite");
        let open = || store::open(db.to_str().unwrap()).unwrap();
        let all = ["Documenti/mio.pdf", "Documenti/prima.pdf", "Documenti/via.pdf"];
        let c = open();
        doc(&c, "mio.pdf");
        let id = doc(&c, "via.pdf");
        assert_eq!(check(&c, &all)["remove"], json!([]));
        hours(&c, 12);
        drop(c);
        let c = open(); // riavvio in mezzo
        check(&c, &all);
        hours(&c, 25);
        drop(c);
        let c = open();
        let r = check(&c, &all);
        assert_eq!(r["remove"], json!([]), "c'era già: resta");
        assert_eq!(r["held"]["files"], json!(["Documenti/prima.pdf"]), "e si mostra");
        run(&c, "docs.delete", json!({ "id": id }));
        let r = check(&c, &all);
        assert_eq!((r["remove"].clone(), r["held"]["files"].clone()), (json!(["Documenti/via.pdf"]), json!(["Documenti/prima.pdf"])), "quello eliminato va via, l'altro no");
        // Va via solo quello che la persona ha confermato.
        assert_eq!(run(&c, "files.ask", json!({ "present": all[..2], "files": ["Documenti/mio.pdf"] }))["unless_copied"], json!([]), "uno con la voce no");
        assert_eq!(run(&c, "files.ask", json!({ "present": all[..2], "files": ["Documenti/prima.pdf"] }))["unless_copied"], json!(["Documenti/prima.pdf"]));
        drop(c);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
