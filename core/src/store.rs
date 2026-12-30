//! Archivio locale SQLite: apertura, migrazioni per area, svuotamento, esportazione e importazione.
//! Le tabelle le definiscono i moduli d'area nelle loro MIGRATIONS.

use crate::{CoreError, CoreResult, AREAS};
use rusqlite::{types::ValueRef, Connection};
use serde_json::{json, Map, Value};

/// Apre l'archivio, attiva le chiavi esterne e applica in ordine le migrazioni mancanti di ogni area.
/// Una migrazione già applicata non si riesegue mai: per cambiare una tabella si aggiunge una voce
/// in coda all'elenco dell'area.
pub fn open(path: &str) -> CoreResult<Connection> {
    if path == ":memory:" {
        return open_memory();
    }
    let conn = open_plain(path)?;
    refuse_newer(&conn)?;
    migrate(&conn, true)?;
    Ok(conn)
}

/// Archivio in memoria (test, prove): si copia da un modello costruito una volta sola per processo.
/// Rifare ogni volta ~180 trigger ricarica lo schema a ogni istruzione e costava mezzo secondo per archivio.
fn open_memory() -> CoreResult<Connection> {
    use std::sync::{Mutex, OnceLock};
    static TEMPLATE: OnceLock<Mutex<Connection>> = OnceLock::new();
    let tpl = TEMPLATE.get_or_init(|| {
        let c = open_plain(":memory:").expect("modello in memoria");
        migrate(&c, true).expect("modello in memoria");
        Mutex::new(c)
    });
    let mut conn = open_plain(":memory:")?;
    {
        let src = tpl.lock().unwrap_or_else(|e| e.into_inner());
        let b = rusqlite::backup::Backup::new(&src, &mut conn)?;
        b.run_to_completion(1000, std::time::Duration::ZERO, None)?;
    }
    // Un archivio nuovo è un dispositivo nuovo.
    // Il modello è già al passo (migrazioni, trigger, catalogo): non serve altro.
    crate::sync::new_device(&conn)?;
    Ok(conn)
}

/// Apre senza applicare nulla. Serve ai test che costruiscono un archivio «della versione precedente».
pub(crate) fn open_plain(path: &str) -> CoreResult<Connection> {
    let conn = Connection::open(path)?;
    conn.execute_batch(
        // secure_delete: ciò che si cancella viene sovrascritto, non resta leggibile nelle pagine libere del file.
        "PRAGMA foreign_keys = ON;
         PRAGMA secure_delete = ON;
         PRAGMA journal_mode = WAL;
         CREATE TABLE IF NOT EXISTS migrations (area TEXT NOT NULL, version INTEGER NOT NULL, PRIMARY KEY (area, version));",
    )?;
    Ok(conn)
}

/// Un archivio con migrazioni che qui non esistono l'ha scritto un'app più recente. Le tabelle possono avere campi o significati
/// nuovi: aprirlo lo stesso rifarebbe i trigger alla vecchia maniera e perderebbe dati in silenzio. Si controlla prima di scrivere.
fn refuse_newer(conn: &Connection) -> CoreResult<()> {
    for r in rows(conn, "SELECT area, MAX(version) AS version FROM migrations GROUP BY area", [])? {
        let known = AREAS.iter().find(|a| r["area"] == a.name).map_or(0, |a| a.migrations.len() as i64);
        if r["version"].as_i64().unwrap_or(0) > known {
            return Err(CoreError::new("archive_newer", "I tuoi dati sono di una versione più recente di WellCraft. Aggiorna l'app: qui non è stato cambiato nulla."));
        }
    }
    Ok(())
}

/// Applica le migrazioni mancanti. Con `with_sync = false` salta quelle della sincronizzazione
/// (per riprodurre un archivio nato prima di S0).
pub(crate) fn migrate(conn: &Connection, with_sync: bool) -> CoreResult<()> {
    for area in AREAS {
        if area.name == "sync" && !with_sync {
            continue;
        }
        if area.name == "sync" {
            reorder_erase_cut(conn)?;
        }
        if area.name == "context" {
            crate::context::upgrade_first_draft(conn)?;
        }
        for (i, sql) in area.migrations.iter().enumerate() {
            let v = i as i64 + 1;
            let done: bool = conn.query_row(
                "SELECT EXISTS(SELECT 1 FROM migrations WHERE area = ?1 AND version = ?2)",
                (area.name, v),
                |r| r.get(0),
            )?;
            if done {
                continue;
            }
            let tx = conn.unchecked_transaction()?;
            // Una migrazione che riscrive righe uguali su ogni dispositivo non è una modifica della persona: con l'orologio nuovo
            // coprirebbe le modifiche vere fatte intanto altrove, e rimanderebbe tutto.
            let quiet = sql.contains("-- senza orologio")
                && tx.query_row("SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = '_sync_clock')", [], |r| r.get(0))?;
            // L'interruttore torna com'era: se `migrate` girasse già a trigger spenti, non li riaccende.
            let before: Option<i64> = if quiet { Some(tx.query_row("SELECT applying FROM _sync_clock", [], |r| r.get(0))?) } else { None };
            if quiet {
                tx.execute("UPDATE _sync_clock SET applying = 1", [])?;
            }
            tx.execute_batch(sql)
                .map_err(|e| CoreError::new("migration", format!("Migrazione {} v{v}: {e}", area.name)))?;
            if let Some(b) = before {
                tx.execute("UPDATE _sync_clock SET applying = ?1", [b])?;
            }
            tx.execute("INSERT INTO migrations (area, version) VALUES (?1, ?2)", (area.name, v))?;
            tx.commit()?;
        }
    }
    if with_sync {
        crate::sync::install(conn)?;
        ensure_catalog(conn)?;
        crate::sync::retry_pending(conn)?;
    } else {
        crate::training::ensure_catalog(conn)?;
    }
    Ok(())
}

/// Il primo server ha ricevuto `erase_cut` (12-12) prima delle tre voci del consenso quotidiano: là è la numero 6, qui la 9.
/// Senza questo, la 6 risulterebbe già fatta, `daily_on` mancherebbe e la 9 fallirebbe: l'archivio non si aprirebbe più.
fn reorder_erase_cut(conn: &Connection) -> CoreResult<()> {
    let has = |col: &str| -> CoreResult<bool> {
        Ok(conn.query_row("SELECT EXISTS(SELECT 1 FROM pragma_table_info('_sync_link') WHERE name = ?1)", [col], |r| r.get(0))?)
    };
    if !has("erase_cut")? || has("daily_on")? {
        return Ok(());
    }
    let tx = conn.unchecked_transaction()?;
    tx.execute_batch(
        "ALTER TABLE _sync_link ADD COLUMN daily_on INTEGER NOT NULL DEFAULT 0;
         INSERT OR IGNORE INTO migrations (area, version) VALUES ('sync', 9);",
    )?;
    Ok(tx.commit()?)
}

/// Semina il catalogo di base senza lasciare modifiche da sincronizzare: sono righe uguali su ogni dispositivo.
pub fn ensure_catalog(conn: &Connection) -> CoreResult<()> {
    crate::sync::quiet(conn, || crate::training::ensure_catalog(conn))?;
    crate::sync::heal_base_ids(conn)
}

fn all_tables() -> Vec<&'static str> {
    AREAS.iter().flat_map(|a| a.tables.iter().copied()).collect()
}

/// Le tabelle che possono uscire in un'esportazione (e che un'importazione sostituisce): non quelle solo del dispositivo,
/// né le scelte di privacy (un file vecchio riporterebbe un consenso tolto).
fn portable_tables() -> Vec<&'static str> {
    all_tables().into_iter().filter(|t| !crate::pro::LOCAL_ONLY.contains(t) && *t != "privacy_choices").collect()
}

/// Cancella tutti i dati (non lo schema). Ordine inverso per rispettare le chiavi esterne.
/// La transazione la apre chi chiama (`wipe_local`).
pub(crate) fn clear(tx: &Connection) -> CoreResult<()> {
    tx.execute_batch("PRAGMA defer_foreign_keys = ON;")?;
    for t in all_tables().iter().rev() {
        tx.execute(&format!("DELETE FROM {t}"), [])?;
    }
    // Lo storico dei conflitti e le modifiche in attesa contengono copie delle righe: se i dati si cancellano, vanno via anche loro.
    // (Registro e lapidi restano: portano solo identificativi e servono a far arrivare le cancellazioni agli altri dispositivi.)
    let _ = tx.execute_batch("DELETE FROM _sync_conflicts; DELETE FROM _sync_pending; DELETE FROM _sync_removed;");
    Ok(())
}

/// Dopo aver cancellato tutto: ricompatta il file e svuota il WAL, così nei file non resta nulla di leggibile.
/// `false` se un altro processo (per esempio il server MCP) tiene aperto l'archivio: i dati sono comunque cancellati.
pub(crate) fn compact(conn: &Connection) -> bool {
    if conn.execute_batch("VACUUM;").is_err() {
        return false;
    }
    // La prima colonna di wal_checkpoint dice se un altro processo lo ha impedito.
    conn.query_row("PRAGMA wal_checkpoint(TRUNCATE)", [], |r| r.get::<_, i64>(0)).is_ok_and(|busy| busy == 0)
}

/// Esporta tutte le tabelle come JSON aperto: { "format": "wellcraft", "version": 1, "tables": { nome: [righe] } }.
/// Una lettura sola: se intanto scrive un altro programma, la copia resta quella dell'inizio.
pub fn export_all(conn: &Connection) -> CoreResult<Value> {
    let tx = if conn.is_autocommit() { Some(conn.unchecked_transaction()?) } else { None };
    let all = export(conn)?;
    if let Some(tx) = tx {
        tx.commit()?;
    }
    Ok(all)
}

fn export(conn: &Connection) -> CoreResult<Value> {
    let mut tables = Map::new();
    for t in portable_tables() {
        #[cfg(test)]
        tests_copy::between(t);
        let mut list = rows(conn, &format!("SELECT * FROM {t} ORDER BY rowid"), [])?;
        // Permessi dell'IA, collegamento e blocco valgono solo qui: un'importazione non li leggerebbe.
        if t == "settings" {
            list.retain(|r| !r["key"].as_str().is_some_and(crate::sync::guarded_setting));
        }
        // Gli orologi di sincronizzazione non fanno parte del contenuto; `gid` sì: è l'identità della riga.
        for r in list.iter_mut() {
            if let Some(m) = r.as_object_mut() {
                m.remove("hlc");
                m.remove("origin");
            }
        }
        tables.insert(t.into(), Value::Array(list));
    }
    // La prova dei consensi (art. 7, par. 1 GDPR) esce con i dati, ma fuori da `tables`: un'importazione non la legge,
    // perché un file non può dare né togliere un consenso.
    let proof = rows(conn, "SELECT purpose, granted, at, version, text_hash FROM privacy_choices WHERE purpose <> 'erase_all' ORDER BY id", [])?;
    // Quali righe sono dati di prova: riportate da questo file, lo restano e non arrivano agli altri dispositivi. C'è sempre, anche
    // vuoto: se manca, il file è di una versione che non lo scriveva.
    let demo = crate::sync::demo_rows(conn)?;
    Ok(json!({ "format": "wellcraft", "version": 1, "tables": tables, "consents_proof": proof, "demo": demo }))
}

#[cfg(test)]
#[path = "store/tests_copy.rs"]
mod tests_copy;

/// Una transazione che può stare dentro un'altra: da sola è una transazione, dentro è un punto di ritorno.
/// Senza `commit` si annulla.
pub(crate) struct Tx<'a> {
    conn: &'a Connection,
    /// Come si conferma; vuoto quando è finita.
    end: &'static str,
}

pub(crate) fn begin(conn: &Connection) -> CoreResult<Tx<'_>> {
    // IMMEDIATE: chi legge e poi scrive non perde il turno a metà, se intanto scrive un altro programma.
    let (start, end) = if conn.is_autocommit() { ("BEGIN IMMEDIATE", "COMMIT") } else { ("SAVEPOINT wc_tx", "RELEASE wc_tx") };
    conn.execute_batch(start)?;
    Ok(Tx { conn, end })
}

impl Tx<'_> {
    pub(crate) fn commit(mut self) -> CoreResult<()> {
        self.conn.execute_batch(self.end)?;
        self.end = "";
        Ok(())
    }
}

impl std::ops::Deref for Tx<'_> {
    type Target = Connection;
    fn deref(&self) -> &Connection {
        self.conn
    }
}

impl Drop for Tx<'_> {
    fn drop(&mut self) {
        let undo = match self.end {
            "" => return,
            "COMMIT" => "ROLLBACK",
            _ => "ROLLBACK TO wc_tx; RELEASE wc_tx",
        };
        // Se un errore di SQLite ha già annullato tutto, qui non c'è più nulla da fare.
        if !self.conn.is_autocommit() {
            let _ = self.conn.execute_batch(undo);
        }
    }
}

/// Esegue `f`, che sostituisce i dati, solo se `copy` è una copia buona di quelli che ci sono adesso: si importa davvero in un archivio
/// temporaneo, e nel frattempo nessuno ha scritto. Il confronto e `f` stanno nella stessa transazione. Codici: `no_copy`, `changed`.
pub(crate) fn replacing<R>(conn: &Connection, copy: &Value, f: impl FnOnce(&Connection) -> CoreResult<R>) -> CoreResult<R> {
    let trial = open(":memory:")?;
    import_all(&trial, copy).map_err(|_| CoreError::new("no_copy", "La copia dei dati attuali non si riesce a rileggere: non è stato cambiato nulla."))?;
    let tx = begin(conn)?;
    if crate::settings::same_tables(&export_all(&tx)?, copy) {
        let r = f(&tx)?;
        tx.commit()?;
        return Ok(r);
    }
    Err(CoreError::new("changed", "I dati sono cambiati durante la copia: non è stato cambiato nulla. Riprova."))
}

/// Sostituisce i dati con quelli di un'esportazione. Tutto o niente.
pub fn import_all(conn: &Connection, dump: &Value) -> CoreResult<()> {
    if dump["format"] != "wellcraft" {
        return Err(CoreError::new("invalid_file", "Il file non è un'esportazione di WellCraft"));
    }
    let tables = dump["tables"].as_object().ok_or_else(|| CoreError::arg("tables"))?;
    // Prima di cancellare qualunque cosa: un formato più nuovo, o righe di tabelle che qui non esistono, andrebbero persi in silenzio.
    let known = all_tables();
    let unknown = |(t, list): (&String, &Value)| !known.contains(&t.as_str()) && list.as_array().is_none_or(|l| !l.is_empty());
    if dump["version"].as_f64().is_some_and(|v| v > 1.0) || tables.iter().any(unknown) {
        return Err(CoreError::new("invalid_file", "Il file viene da una versione più recente di WellCraft. Non è stato salvato nulla."));
    }
    // Una tabella che manca è vuota (i file vecchi non le hanno tutte); una che c'è ma non è un elenco è un file rovinato.
    if tables.values().any(|l| !l.is_array()) {
        return Err(CoreError::new("invalid_file", "Il file non è un'esportazione di WellCraft"));
    }
    let tx = begin(conn)?;
    tx.execute_batch("PRAGMA defer_foreign_keys = ON;")?;
    crate::files::start_over(&tx)?;
    for t in portable_tables().iter().rev() {
        // Ciò che è stato eliminato per sempre resta eliminato, anche se il file è di prima: le due memorie si uniscono.
        if crate::context::ERASURES.contains(t) {
            continue;
        }
        // La mappa della corsa si accende e si spegne solo su questo dispositivo.
        if *t == "training_state" {
            tx.execute("DELETE FROM training_state WHERE key <> 'run_map'", [])?;
            continue;
        }
        // Permessi dell'IA, collegamento e blocco dell'app non si sostituiscono con quello che c'è scritto in un file.
        if *t != "settings" {
            tx.execute(&format!("DELETE FROM {t}"), [])?;
            continue;
        }
        for r in rows(&tx, "SELECT key FROM settings", [])? {
            if let Some(k) = r["key"].as_str().filter(|k| !crate::sync::guarded_setting(k)) {
                tx.execute("DELETE FROM settings WHERE key = ?1", [k])?;
            }
        }
    }
    for t in portable_tables() {
        let Some(list) = tables.get(t).and_then(Value::as_array) else { continue };
        // I nomi di colonna finiscono nel testo SQL: si accettano solo quelli che la tabella ha davvero.
        let known: Vec<String> = tx.prepare(&format!("PRAGMA table_info({t})"))?.query_map([], |r| r.get(1))?.collect::<Result<_, _>>()?;
        for row in list {
            let obj = row.as_object().ok_or_else(|| CoreError::arg(t))?;
            if t == "settings" && obj.get("key").and_then(Value::as_str).is_some_and(|k| crate::sync::guarded_setting(k) || k == "import.last")
                || t == "training_state" && obj.get("key").and_then(Value::as_str) == Some("run_map") {
                continue;
            }
            let cols: Vec<&String> = obj.keys().collect();
            if cols.iter().any(|c| !known.contains(c)) {
                return Err(CoreError::new("invalid_file", format!("Nel file la tabella «{t}» ha campi che WellCraft non conosce. Non è stato salvato nulla.")));
            }
            let sql = format!(
                "INSERT {}INTO {t} ({}) VALUES ({})",
                if crate::context::ERASURES.contains(&t) { "OR IGNORE " } else { "" },
                cols.iter().map(|c| c.as_str()).collect::<Vec<_>>().join(", "),
                (1..=cols.len()).map(|i| format!("?{i}")).collect::<Vec<_>>().join(", ")
            );
            let vals: Vec<rusqlite::types::Value> = cols.iter().map(|c| to_sql(&obj[*c])).collect();
            tx.execute(&sql, rusqlite::params_from_iter(vals))?;
        }
    }
    // Un'esportazione di prima degli stati del diario non ha `status`: le voci previste arrivano con
    // `planned = 1` e lo stato al valore di partenza. Si rimette lo stato dal previsto, e lo specchio
    // `planned` si riallinea allo stato (in un'esportazione nuova è già così: nessuna riga cambia).
    tx.execute_batch(
        "UPDATE diary SET status = 'planned' WHERE planned = 1 AND status = 'eaten';
         UPDATE diary SET planned = (status = 'planned');",
    )?;
    crate::context::erase_again(&tx)?;
    crate::sync::own_again(&tx, &dump["demo"])?;
    tx.commit()?;
    Ok(())
}

pub(crate) fn to_sql(v: &Value) -> rusqlite::types::Value {
    use rusqlite::types::Value as S;
    match v {
        Value::Null => S::Null,
        Value::Bool(b) => S::Integer(*b as i64),
        Value::Number(n) => n.as_i64().map(S::Integer).unwrap_or_else(|| S::Real(n.as_f64().unwrap_or(0.0))),
        Value::String(s) => S::Text(s.clone()),
        other => S::Text(other.to_string()),
    }
}

/// Esegue una SELECT e restituisce le righe come oggetti JSON (nomi di colonna → valori).
/// Aiuto comune per i moduli d'area.
pub fn rows<P: rusqlite::Params>(conn: &Connection, sql: &str, params: P) -> CoreResult<Vec<Value>> {
    let mut stmt = conn.prepare(sql)?;
    let names: Vec<String> = stmt.column_names().map(|s| s.to_string()).collect();
    let mut out = Vec::new();
    let mut q = stmt.query(params)?;
    while let Some(r) = q.next()? {
        let mut m = Map::new();
        for (i, n) in names.iter().enumerate() {
            let v = match r.get_ref(i)? {
                ValueRef::Null => Value::Null,
                ValueRef::Integer(x) => json!(x),
                ValueRef::Real(x) => json!(x),
                ValueRef::Text(t) => Value::String(String::from_utf8_lossy(t).into_owned()),
                ValueRef::Blob(b) => json!(b),
            };
            m.insert(n.clone(), v);
        }
        out.push(Value::Object(m));
    }
    Ok(out)
}

/// Prima riga di una SELECT, o errore not_found.
pub fn row<P: rusqlite::Params>(conn: &Connection, sql: &str, params: P, what: &str) -> CoreResult<Value> {
    rows(conn, sql, params)?.into_iter().next().ok_or_else(|| CoreError::not_found(what))
}

/// Aiuti per leggere gli argomenti dei comandi.
pub fn s<'a>(args: &'a Value, k: &str) -> CoreResult<&'a str> {
    args[k].as_str().ok_or_else(|| CoreError::arg(k))
}
pub fn i(args: &Value, k: &str) -> CoreResult<i64> {
    args[k].as_i64().ok_or_else(|| CoreError::arg(k))
}
pub fn f(args: &Value, k: &str) -> CoreResult<f64> {
    args[k].as_f64().ok_or_else(|| CoreError::arg(k))
}
pub fn opt_s(args: &Value, k: &str) -> Option<String> {
    args[k].as_str().map(str::to_string)
}
pub fn opt_f(args: &Value, k: &str) -> Option<f64> {
    args[k].as_f64()
}
pub fn opt_i(args: &Value, k: &str) -> Option<i64> {
    args[k].as_i64()
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Un archivio scritto da un'app più recente non si apre e non si tocca: qui le tabelle avrebbero un significato che non si conosce.
    #[test]
    fn an_archive_from_a_newer_app_is_refused_and_left_as_it_was() {
        let dir = tempfile::tempdir().unwrap();
        for (k, newer) in ["INSERT INTO migrations (area, version) VALUES ('sync', 900)", "INSERT INTO migrations (area, version) VALUES ('area_futura', 1)"].iter().enumerate() {
            let path = dir.path().join(format!("{k}.sqlite"));
            let p = path.to_str().unwrap();
            {
                let c = open(p).unwrap();
                c.execute_batch(&format!("INSERT INTO foods (name, kcal) VALUES ('Mela inventata', 52); DROP TRIGGER IF EXISTS sync_foods_u; {newer};")).unwrap();
            }
            let before = std::fs::read(&path).unwrap();
            assert_eq!(open(p).map(|_| ()).unwrap_err().code, "archive_newer");
            assert!(std::fs::read(&path).unwrap() == before, "il file è cambiato");
            // Tolto il segno, lo stesso archivio si riapre con i suoi dati.
            Connection::open(p).unwrap().execute("DELETE FROM migrations WHERE version = 900 OR area = 'area_futura'", []).unwrap();
            assert_eq!(open(p).unwrap().query_row("SELECT COUNT(*) FROM foods WHERE name = 'Mela inventata'", [], |r| r.get::<_, i64>(0)).unwrap(), 1);
        }
    }

    /// Un'esportazione di un formato più nuovo, o con tabelle piene che qui non esistono, si rifiuta prima di cancellare i dati.
    #[test]
    fn an_export_from_a_newer_app_changes_nothing() {
        let c = open(":memory:").unwrap();
        c.execute("INSERT INTO foods (name, kcal) VALUES ('Mela inventata', 52)", []).unwrap();
        let good = export_all(&c).unwrap();
        let foods = || c.query_row("SELECT COUNT(*) FROM foods", [], |r| r.get::<_, i64>(0)).unwrap();
        let before = foods();
        let mut version = good.clone();
        version["version"] = json!(2);
        version["tables"] = json!({});
        let mut table = good.clone();
        table["tables"] = json!({ "tabella_futura": [{ "id": 1 }] });
        for bad in [version, table] {
            assert_eq!(import_all(&c, &bad).unwrap_err().code, "invalid_file");
            assert_eq!(foods(), before);
        }
        // Una tabella sconosciuta ma vuota non toglie nulla: si importa.
        let mut empty = good.clone();
        empty["tables"]["tabella_futura"] = json!([]);
        import_all(&c, &empty).unwrap();
        import_all(&c, &good).unwrap();
        assert_eq!(foods(), before);
    }
}
