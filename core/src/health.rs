//! Area Salute: fascicolo, condivisioni, appuntamenti, preparazione della visita, misure e diario,
//! scadenze, consensi con registro e revoca. Valori mostrati e datati, mai interpretati.
//! Modulo di Salute.

use crate::store::{i, opt_f, opt_i, opt_s, row, rows, s};
use crate::{Area, CoreError, CoreResult};
use rusqlite::Connection;
use serde_json::{json, Value};

pub const AREA: Area = Area {
    name: "health",
    migrations: &[r#"
CREATE TABLE documents (id INTEGER PRIMARY KEY, title TEXT NOT NULL, kind TEXT NOT NULL, date TEXT NOT NULL,
    facility TEXT, tags TEXT, file_path TEXT, file_type TEXT, note TEXT, created_at TEXT NOT NULL);
CREATE TABLE shares (id INTEGER PRIMARY KEY, document_id INTEGER NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
    recipient TEXT NOT NULL, channel TEXT NOT NULL, at TEXT NOT NULL, expires TEXT, revoked_at TEXT);
CREATE TABLE appointments (id INTEGER PRIMARY KEY, title TEXT NOT NULL, kind TEXT, professional TEXT, place TEXT,
    starts_at TEXT NOT NULL, minutes INTEGER NOT NULL DEFAULT 30, status TEXT NOT NULL DEFAULT 'scheduled',
    reminder_min INTEGER, note TEXT, cancel_reason TEXT);
CREATE TABLE visit_prep (id INTEGER PRIMARY KEY, appointment_id INTEGER NOT NULL REFERENCES appointments(id) ON DELETE CASCADE,
    kind TEXT NOT NULL, text TEXT NOT NULL, document_id INTEGER REFERENCES documents(id) ON DELETE SET NULL, done INTEGER NOT NULL DEFAULT 0);
CREATE TABLE measurements (id INTEGER PRIMARY KEY, kind TEXT NOT NULL, value REAL NOT NULL, value2 REAL, unit TEXT NOT NULL,
    at TEXT NOT NULL, source TEXT NOT NULL DEFAULT 'manual', note TEXT);
CREATE TABLE journal (id INTEGER PRIMARY KEY, at TEXT NOT NULL, text TEXT NOT NULL);
CREATE TABLE deadlines (id INTEGER PRIMARY KEY, title TEXT NOT NULL, kind TEXT NOT NULL, due TEXT NOT NULL,
    repeat_months INTEGER, remind_days INTEGER, done_at TEXT, note TEXT);
CREATE TABLE consents (id INTEGER PRIMARY KEY, title TEXT NOT NULL, counterpart TEXT NOT NULL, purpose TEXT NOT NULL,
    text TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'pending', signed_at TEXT, revoked_at TEXT);
CREATE TABLE consent_log (id INTEGER PRIMARY KEY, consent_id INTEGER NOT NULL REFERENCES consents(id) ON DELETE CASCADE,
    at TEXT NOT NULL, event TEXT NOT NULL, detail TEXT);
"#, r#"
ALTER TABLE deadlines ADD COLUMN precision TEXT;
ALTER TABLE consents ADD COLUMN role TEXT;
ALTER TABLE consents ADD COLUMN scopes TEXT;
ALTER TABLE consents ADD COLUMN doc_ids TEXT;
ALTER TABLE consents ADD COLUMN policy_version INTEGER NOT NULL DEFAULT 1;
ALTER TABLE consents ADD COLUMN signature TEXT;
"#, r#"
CREATE TABLE access_log (id INTEGER PRIMARY KEY, at TEXT NOT NULL, event TEXT NOT NULL, who TEXT NOT NULL DEFAULT '',
    what TEXT NOT NULL DEFAULT '', detail TEXT, consent_id INTEGER, document_id INTEGER);
CREATE INDEX access_log_at ON access_log(at);
INSERT INTO access_log (at, event, who, what, detail, document_id)
    SELECT s.at, 'document_shared', s.recipient, d.title, s.channel, s.document_id FROM shares s JOIN documents d ON d.id = s.document_id
    WHERE s.channel != 'Accesso con consenso';
INSERT INTO access_log (at, event, who, what, detail, consent_id)
    SELECT l.at, CASE l.event WHEN 'signed' THEN 'consent_signed' WHEN 'scopes' THEN 'consent_changed' ELSE 'consent_revoked' END,
        c.counterpart, '', l.detail, l.consent_id FROM consent_log l JOIN consents c ON c.id = l.consent_id
    WHERE l.event IN ('signed', 'scopes', 'revoked');
"#, r#"
ALTER TABLE deadlines ADD COLUMN written_by TEXT;
ALTER TABLE deadlines ADD COLUMN review TEXT NOT NULL DEFAULT 'unreviewed';
ALTER TABLE appointments ADD COLUMN written_by TEXT;
ALTER TABLE appointments ADD COLUMN review TEXT NOT NULL DEFAULT 'unreviewed';
"#, r#"
CREATE TABLE ai_changes (id INTEGER PRIMARY KEY, at TEXT NOT NULL, client TEXT NOT NULL, tbl TEXT NOT NULL, row_gid TEXT NOT NULL,
    before TEXT, after TEXT, status TEXT NOT NULL DEFAULT 'pending');
"#, r#"
CREATE TABLE health_trash (id INTEGER PRIMARY KEY, cmd TEXT NOT NULL, area TEXT NOT NULL, title TEXT NOT NULL,
    client TEXT NOT NULL, at TEXT NOT NULL, content TEXT NOT NULL, restored_at TEXT);
"#,
        // Nota veloce: `sorted` vuoto per le note di prima, che non sono da riordinare. Vedi `notes.rs`.
        "ALTER TABLE journal ADD COLUMN device TEXT; ALTER TABLE journal ADD COLUMN sorted TEXT;
         ALTER TABLE journal ADD COLUMN refs TEXT; ALTER TABLE journal ADD COLUMN sorted_at TEXT;"],
    tables: &["documents", "shares", "appointments", "visit_prep", "measurements", "journal", "deadlines", "consents", "consent_log", "access_log", "ai_changes", "health_trash",
        "medicines", "medicine_doses", "about_me", "body_composition"],
    handle,
    summary,
    seed_demo,
};

/// Canale delle condivisioni che nascono da un consenso firmato (si revocano con il consenso).
const ACCESS_CHANNEL: &str = "Accesso con consenso";

fn now() -> String {
    chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string()
}

/// Istante dell'evento: `at` se l'app lo passa (rispetta --date e --time), altrimenti l'orologio.
fn at(a: &Value) -> String {
    opt_s(a, "at").unwrap_or_else(now)
}

fn parse_dt(t: &str) -> Option<chrono::NaiveDateTime> {
    chrono::NaiveDateTime::parse_from_str(t, "%Y-%m-%dT%H:%M:%S")
        .or_else(|_| chrono::NaiveDateTime::parse_from_str(t, "%Y-%m-%dT%H:%M"))
        .ok()
}

/// Quando suona il promemoria: `reminder_min` > 0 sono i minuti prima; -1 è «il giorno prima alle 18:00».
pub fn reminder_at(starts_at: &str, reminder_min: Option<i64>) -> Option<String> {
    let start = parse_dt(starts_at)?;
    let r = match reminder_min? {
        -1 => (start.date() - chrono::Days::new(1)).and_hms_opt(18, 0, 0)?,
        m if m > 0 => start - chrono::Duration::minutes(m),
        _ => return None,
    };
    Some(r.format("%Y-%m-%dT%H:%M:%S").to_string())
}

fn with_reminder(mut ap: Value) -> Value {
    let r = reminder_at(ap["starts_at"].as_str().unwrap_or_default(), ap["reminder_min"].as_i64());
    ap["reminder_at"] = json!(r);
    ap
}

fn csv_ids(t: Option<&str>) -> Vec<i64> {
    t.unwrap_or_default().split(',').filter_map(|x| x.trim().parse().ok()).collect()
}

/// Registro degli accessi sul dispositivo: ogni uscita di dati (consenso firmato o cambiato, documento condiviso,
/// PDF esportato) e ogni revoca, con data, ora, chi e cosa. Chi e cosa restano come testo, così la riga
/// sopravvive alla cancellazione del documento o del consenso. Il lato del professionista non c'è.
#[allow(clippy::too_many_arguments)]
fn log_access(conn: &Connection, at: &str, event: &str, who: &str, what: &str, detail: Option<&str>, consent_id: Option<i64>, document_id: Option<i64>) -> CoreResult<()> {
    conn.execute("INSERT INTO access_log (at, event, who, what, detail, consent_id, document_id) VALUES (?1,?2,?3,?4,?5,?6,?7)",
        (at, event, who, what, detail, consent_id, document_id))?;
    Ok(())
}

/// «peso, misure e il documento scelto»: le voci visibili di un consenso, a parole.
fn scopes_text(scopes: &str, docs: usize) -> String {
    let set: Vec<&str> = scopes.split(',').map(str::trim).collect();
    let mut parts: Vec<String> = Vec::new();
    if set.contains(&"measures") {
        parts.push("peso".into());
        parts.push("misure".into());
    }
    if set.contains(&"diary") {
        parts.push("il diario alimentare".into());
    }
    if set.contains(&"training") {
        parts.push("gli allenamenti".into());
    }
    if set.contains(&"documents") {
        parts.push(if docs == 1 { "il documento scelto".into() } else { format!("{docs} documenti scelti") });
    }
    match parts.len() {
        0 => "nulla".into(),
        1 => parts.remove(0),
        _ => {
            let last = parts.pop().unwrap_or_default();
            format!("{} e {last}", parts.join(", "))
        }
    }
}

fn units(kind: &str) -> &'static str {
    match kind {
        "pressure" => "mmHg",
        "heart_rate" => "bpm",
        "glucose" => "mg/dL",
        "temperature" => "°C",
        "weight" => "kg",
        "spo2" => "%",
        "sleep" => "h",
        _ => "",
    }
}

/// Ogni comando è atomico: se fallisce non resta nulla di scritto. Con `"preview": true` fa gli stessi
/// controlli, risponde con lo stesso risultato (più `preview: true`) e non salva.
fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    let preview = a["preview"].as_bool() == Some(true);
    conn.execute_batch("SAVEPOINT health")?;
    // `at` finisce nei registri e ne decide l'ordine: o è una data con ora, o non si scrive nulla.
    let out = match a.get("at").filter(|t| !t.is_null()) {
        Some(t) if t.as_str().and_then(parse_dt).is_none() => Err(invalid("La data o l'ora non è valida.")),
        _ if cmd.starts_with("ai.") => crate::sync::undo::ai(conn, cmd, a),
        _ => run(conn, cmd, a),
    };
    if preview || out.is_err() {
        conn.execute_batch("ROLLBACK TO health")?;
    }
    conn.execute_batch("RELEASE health")?;
    out.map(|mut v| {
        if preview && v.is_object() {
            v["preview"] = json!(true);
        }
        v
    })
}

/// Una modifica che non tocca righe è un id sbagliato: si dice, invece di rispondere «salvato».
fn touched(changed: usize, what: &str) -> CoreResult<()> {
    if changed > 0 { Ok(()) } else { Err(CoreError::not_found(what)) }
}

fn invalid(text: &str) -> CoreError {
    CoreError::new("invalid_argument", text)
}

fn check_measure(kind: &str, value: f64, value2: Option<f64>, when: &str) -> CoreResult<()> {
    if units(kind).is_empty() {
        return Err(invalid("Tipo di misura non riconosciuto."));
    }
    if !value.is_finite() || value <= 0.0 || value2.is_some_and(|v| !v.is_finite() || v <= 0.0) {
        return Err(invalid("Inserisci un valore maggiore di zero."));
    }
    if kind == "pressure" && value2.is_none() {
        return Err(invalid("Per la pressione servono i due valori."));
    }
    if parse_dt(when).is_none() {
        return Err(invalid("La data o l'ora della misura non è valida."));
    }
    Ok(())
}

/// Voci e documenti di un consenso: solo voci note e documenti che esistono.
fn check_choice(conn: &Connection, scopes: &str, docs: &str) -> CoreResult<()> {
    for x in scopes.split(',').map(str::trim).filter(|x| !x.is_empty()) {
        if !["measures", "diary", "training", "documents"].contains(&x) {
            return Err(invalid("Voce da condividere non riconosciuta."));
        }
    }
    for x in docs.split(',').map(str::trim).filter(|x| !x.is_empty()) {
        let id: i64 = x.parse().map_err(|_| CoreError::arg("doc_ids"))?;
        row(conn, "SELECT id FROM documents WHERE id = ?1", [id], "documento")?;
    }
    Ok(())
}

/// Toglie un documento dalle scelte dei consensi (tutti, o solo quelli di una controparte).
fn drop_from_consents(conn: &Connection, doc: i64, who: Option<&str>) -> CoreResult<()> {
    for c in rows(conn, "SELECT id, doc_ids FROM consents WHERE ?1 IS NULL OR counterpart = ?1", [who])? {
        let ids = csv_ids(c["doc_ids"].as_str());
        if ids.contains(&doc) {
            let left: Vec<String> = ids.iter().filter(|x| **x != doc).map(|x| x.to_string()).collect();
            conn.execute("UPDATE consents SET doc_ids = ?1 WHERE id = ?2", (left.join(","), c["id"].as_i64()))?;
        }
    }
    Ok(())
}

fn run(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        // ----- Ingresso -----
        // { date, now? } → { next_appointment, upcoming_count, documents_count, latest_documents, next_deadline,
        //                    weight, active_consents, empty }
        "overview" => {
            let date = s(a, "date")?;
            let n = opt_s(a, "now").unwrap_or_else(|| format!("{date}T00:00:00"));
            let next = rows(conn, "SELECT * FROM appointments WHERE status = 'scheduled' AND starts_at >= ?1 ORDER BY starts_at LIMIT 1", [&n])?;
            let count = |sql: &str| -> CoreResult<i64> { Ok(conn.query_row(sql, [], |r| r.get(0))?) };
            let upcoming: i64 = conn.query_row("SELECT COUNT(*) FROM appointments WHERE status = 'scheduled' AND starts_at >= ?1", [&n], |r| r.get(0))?;
            let docs = count("SELECT COUNT(*) FROM documents")?;
            let total = docs + count("SELECT COUNT(*) FROM appointments")? + count("SELECT COUNT(*) FROM deadlines")?
                + count("SELECT COUNT(*) FROM measurements")? + count("SELECT COUNT(*) FROM journal")? + count("SELECT COUNT(*) FROM consents")?;
            Ok(json!({
                "next_appointment": next.into_iter().next().map(with_reminder),
                "upcoming_count": upcoming,
                "documents_count": docs,
                "latest_documents": rows(conn, "SELECT * FROM documents ORDER BY date DESC, id DESC LIMIT 2", [])?,
                "next_deadline": rows(conn, "SELECT * FROM deadlines WHERE done_at IS NULL AND due != '' AND due >= ?1 ORDER BY due LIMIT 1", [date])?.first(),
                "weight": rows(conn, "SELECT * FROM measurements WHERE kind = 'weight' ORDER BY at DESC LIMIT 1", [])?.first(),
                "active_consents": count("SELECT COUNT(*) FROM consents WHERE status = 'signed'")?,
                "empty": total == 0,
            }))
        }
        // Panoramica Salute (ispirazione MediFlex, meccanismo adattato): card misure, trend e pannello corpo
        // descrittivo in un colpo solo. Solo valori registrati e datati: nessuna soglia, nessuna
        // interpretazione clinica, nessuno score. Archivio personale, fuori App Store.
        // { limit? = 12 } → { cards: [{ kind, unit, latest, previous, count, points, delta, delta2 }],
        //                     zones: [{ id, kinds }], recorded_kinds, empty }
        "dashboard" => {
            let limit = opt_i(a, "limit").unwrap_or(12).clamp(1, 60);
            // Ordine stabile delle card, come HealthKinds.measures in app.
            let kinds = ["weight", "pressure", "sleep", "heart_rate", "glucose", "temperature", "spo2"];
            let mut cards = Vec::new();
            let mut recorded: Vec<&str> = Vec::new();
            for kind in kinds {
                let count: i64 = conn.query_row("SELECT COUNT(*) FROM measurements WHERE kind = ?1", [kind], |r| r.get(0))?;
                if count == 0 { continue; }
                recorded.push(kind);
                let mut pts = rows(conn, "SELECT id, at, value, value2, unit, source FROM measurements WHERE kind = ?1 ORDER BY at DESC, id DESC LIMIT ?2", (kind, limit))?;
                let latest = pts.first().cloned();
                let previous = pts.get(1).cloned();
                // Differenza fattuale tra ultima e penultima registrazione: un fatto, non un giudizio.
                // Con unità diverse, o senza uno dei due valori, non c'è differenza da dire. `delta2` è la minima della pressione.
                let change = |field: &str| match (&latest, &previous) {
                    (Some(l), Some(prev)) if l["unit"] == prev["unit"] => match (l[field].as_f64(), prev[field].as_f64()) {
                        (Some(now), Some(before)) => json!(now - before),
                        _ => Value::Null,
                    },
                    _ => Value::Null,
                };
                let (delta, delta2) = (change("value"), change("value2"));
                pts.reverse();
                cards.push(json!({ "kind": kind, "unit": latest.as_ref().and_then(|l| l["unit"].as_str()).unwrap_or(units(kind)),
                    "latest": latest, "previous": previous, "count": count, "points": pts, "delta": delta, "delta2": delta2 }));
            }
            // Zone del pannello corpo: solo quali tipi di misura esistono in archivio, per ancorare
            // visivamente le card. Nessuna mappa anatomica, nessuna lettura del corpo.
            let zone = |id: &str, ks: &[&str]| json!({ "id": id,
                "kinds": ks.iter().filter(|k| recorded.contains(k)).collect::<Vec<_>>() });
            Ok(json!({
                "cards": cards,
                "zones": [zone("petto", &["heart_rate", "pressure", "spo2"]),
                          zone("corpo", &["weight", "temperature"]),
                          zone("giornata", &["sleep", "glucose"])],
                "recorded_kinds": recorded,
                "empty": recorded.is_empty(),
            }))
        }
        // Elenco unico di Scadenze: prossimi appuntamenti + scadenze non fatte, per data; senza data in fondo.
        // { now } → [{ type: "appointment"|"deadline", id, title, kind, when, place?, remind_days?, precision?, note? }]
        "agenda" => {
            let n = opt_s(a, "now").ok_or_else(|| CoreError::arg("now"))?;
            let mut out: Vec<Value> = rows(conn, "SELECT * FROM appointments WHERE status = 'scheduled' AND starts_at >= ?1", [&n])?
                .into_iter()
                .map(|ap| json!({ "type": "appointment", "id": ap["id"], "title": ap["title"], "kind": ap["kind"], "when": ap["starts_at"], "place": ap["place"], "note": ap["note"],
                    "written_by": ap["written_by"], "review": ap["review"] }))
                .collect();
            for d in rows(conn, "SELECT * FROM deadlines WHERE done_at IS NULL", [])? {
                out.push(json!({ "type": "deadline", "id": d["id"], "title": d["title"], "kind": d["kind"], "when": d["due"], "remind_days": d["remind_days"],
                    "repeat_months": d["repeat_months"], "precision": d["precision"], "note": d["note"], "written_by": d["written_by"], "review": d["review"] }));
            }
            // «Senza data» in fondo: la chiave vuota ordina per ultima.
            out.sort_by_key(|x| {
                let w = x["when"].as_str().unwrap_or_default().to_string();
                (w.is_empty(), w)
            });
            Ok(json!(out))
        }
        // Più scadenze e appuntamenti in un colpo, tutto o niente (con `preview` nulla si salva).
        // Stessi controlli di deadlines.save e appointments.save; `written_by` vale per tutte le voci.
        // { deadlines?: [voce di deadlines.save], appointments?: [voce di appointments.save], written_by? }
        //   → { deadlines: n, appointments: n, items: [{ type, title, when }] }
        "agenda.import" => {
            let list = |k: &str| -> CoreResult<Vec<Value>> {
                match &a[k] {
                    Value::Null => Ok(Vec::new()),
                    v => v.as_array().cloned().ok_or_else(|| CoreError::arg(k)),
                }
            };
            let (deadlines, appointments) = (list("deadlines")?, list("appointments")?);
            if deadlines.is_empty() && appointments.is_empty() {
                return Err(invalid("Non c'è nessuna voce da scrivere."));
            }
            let mut items = Vec::new();
            for (kind, cmd, when, voices) in [("deadline", "deadlines.save", "due", &deadlines), ("appointment", "appointments.save", "starts_at", &appointments)] {
                for (n, v) in voices.iter().enumerate() {
                    let mut v = v.clone();
                    let obj = v.as_object_mut().ok_or_else(|| CoreError::arg(kind))?;
                    // Solo voci nuove: per correggere una voce che c'è già si usa il suo comando, con l'id.
                    obj.remove("id");
                    obj.insert("written_by".into(), a["written_by"].clone());
                    let what = if kind == "deadline" { "Scadenza" } else { "Appuntamento" };
                    run(conn, cmd, &v).map_err(|e| CoreError::new(&e.code, format!("{what} {}: {}", n + 1, e.message)))?;
                    items.push(json!({ "type": kind, "title": v["title"], "when": v[when] }));
                }
            }
            Ok(json!({ "deadlines": deadlines.len(), "appointments": appointments.len(), "items": items, "saved": a["preview"] != true }))
        }

        // ----- Fascicolo -----
        // { q?, kind? } cerca in titolo, tipo, struttura, etichette (non dentro i file).
        // Con un testo, prima i documenti il cui nome comincia con quel testo, poi gli altri; dentro, dal più recente.
        "documents.list" => {
            let text = opt_s(a, "q").unwrap_or_default();
            let q = format!("%{text}%");
            let starts = format!("{text}%");
            Ok(json!(rows(conn, "SELECT d.*, (SELECT COUNT(*) FROM shares s WHERE s.document_id = d.id AND s.revoked_at IS NULL) AS shared
                FROM documents d WHERE (title LIKE ?1 OR kind LIKE ?1 OR facility LIKE ?1 OR tags LIKE ?1) AND (?2 IS NULL OR kind = ?2)
                ORDER BY title LIKE ?3 DESC, date DESC, id DESC", (q, opt_s(a, "kind"), starts))?))
        }
        // { q?, kind? } → [{ year, count, items }] dal più recente
        "documents.by_year" => {
            let list = handle(conn, "documents.list", a)?;
            let mut groups: Vec<Value> = Vec::new();
            for d in list.as_array().cloned().unwrap_or_default() {
                let y = d["date"].as_str().unwrap_or_default().get(..4).unwrap_or("").to_string();
                if let Some(g) = groups.iter_mut().find(|g| g["year"] == json!(y)) {
                    g["items"].as_array_mut().unwrap().push(d);
                } else {
                    groups.push(json!({ "year": y, "items": [d] }));
                }
            }
            for g in groups.iter_mut() {
                g["count"] = json!(g["items"].as_array().map(|x| x.len()).unwrap_or(0));
            }
            Ok(json!(groups))
        }
        "documents.get" => {
            let id = i(a, "id")?;
            let mut d = row(conn, "SELECT * FROM documents WHERE id = ?1", [id], "documento")?;
            d["shares"] = json!(rows(conn, "SELECT * FROM shares WHERE document_id = ?1 ORDER BY at DESC", [id])?);
            Ok(d)
        }
        // { id?, title, kind, date, facility?, tags?, file_path?, file_type?, note? }
        // file_path è un nome relativo alla cartella dei documenti dell'app, mai un percorso assoluto.
        "documents.save" => {
            let title = s(a, "title")?.trim().to_string();
            if title.is_empty() {
                return Err(CoreError::new("invalid_argument", "Scrivi un nome per il documento."));
            }
            let date = s(a, "date")?;
            if chrono::NaiveDate::parse_from_str(date, "%Y-%m-%d").is_err() {
                return Err(CoreError::new("invalid_argument", "La data del documento non è valida."));
            }
            if opt_s(a, "file_path").is_some_and(|p| p.contains('/') || p.contains('\\') || p.contains("..")) {
                return Err(invalid("Il file va indicato con il solo nome."));
            }
            let v = (title, s(a, "kind")?, date, opt_s(a, "facility"), opt_s(a, "tags"), opt_s(a, "file_path"), opt_s(a, "file_type"), opt_s(a, "note"));
            if let Some(id) = opt_i(a, "id") {
                let old = rows(conn, "SELECT file_path FROM documents WHERE id = ?1", [id])?;
                touched(conn.execute("UPDATE documents SET title=?1, kind=?2, date=?3, facility=?4, tags=?5, file_path=COALESCE(?6, file_path), file_type=COALESCE(?7, file_type), note=?8 WHERE id=?9",
                    (&v.0, v.1, v.2, &v.3, &v.4, &v.5, &v.6, &v.7, id))?, "documento")?;
                // Un file nuovo al posto di quello di prima, o nessuno: tolto, è chiesto.
                if let Some(before) = old.first().and_then(|o| o["file_path"].as_str()).filter(|o| v.5.as_deref().is_some_and(|new| new != *o)) {
                    if v.5.as_deref() == Some("") {
                        crate::files::ask(conn, "documents", Some(before))?;
                    } else {
                        crate::files::replaced(conn, "documents", before)?;
                    }
                }
                Ok(json!({ "id": id }))
            } else {
                conn.execute("INSERT INTO documents (title, kind, date, facility, tags, file_path, file_type, note, created_at) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9)",
                    (v.0, v.1, v.2, v.3, v.4, v.5, v.6, v.7, at(a)))?;
                Ok(json!({ "id": conn.last_insert_rowid() }))
            }
        }
        // { id, preview? } → { deleted, file_path, active_shares, in_visits }
        "documents.delete" => {
            let id = i(a, "id")?;
            let d = row(conn, "SELECT file_path,
                (SELECT COUNT(*) FROM shares WHERE document_id = documents.id AND revoked_at IS NULL) AS active_shares,
                (SELECT COUNT(*) FROM visit_prep WHERE document_id = documents.id) AS in_visits
                FROM documents WHERE id = ?1", [id], "documento")?;
            // Un documento visibile con un consenso smette di esserlo: nel registro resta la revoca.
            for x in rows(conn, "SELECT s.recipient, d.title FROM shares s JOIN documents d ON d.id = s.document_id
                WHERE s.document_id = ?1 AND s.channel = ?2 AND s.revoked_at IS NULL", (id, ACCESS_CHANNEL))? {
                log_access(conn, &at(a), "share_revoked", x["recipient"].as_str().unwrap_or_default(), x["title"].as_str().unwrap_or_default(), Some("Documento eliminato"), None, Some(id))?;
            }
            drop_from_consents(conn, id, None)?;
            conn.execute("DELETE FROM documents WHERE id = ?1", [id])?;
            crate::files::ask(conn, "documents", d["file_path"].as_str())?;
            // Il file lo cancella l'app (percorso restituito).
            Ok(json!({ "deleted": true, "file_path": d["file_path"], "active_shares": d["active_shares"], "in_visits": d["in_visits"] }))
        }
        // { document_id, recipient, channel, expires?, at? }
        "shares.add" => {
            let (doc, who, channel, when) = (i(a, "document_id")?, s(a, "recipient")?, s(a, "channel")?, at(a));
            if who.trim().is_empty() || channel.trim().is_empty() {
                return Err(invalid("Scrivi a chi va il documento e con quale mezzo."));
            }
            let d = row(conn, "SELECT title FROM documents WHERE id = ?1", [doc], "documento")?;
            conn.execute("INSERT INTO shares (document_id, recipient, channel, at, expires) VALUES (?1,?2,?3,?4,?5)",
                (doc, who, channel, &when, opt_s(a, "expires")))?;
            let id = conn.last_insert_rowid();
            log_access(conn, &when, "document_shared", who, d["title"].as_str().unwrap_or_default(), Some(channel), None, Some(doc))?;
            Ok(json!({ "id": id }))
        }
        // { id, at? }
        "shares.revoke" => {
            let id = i(a, "id")?;
            let when = at(a);
            let sh = rows(conn, "SELECT s.document_id, s.recipient, s.channel, d.title FROM shares s JOIN documents d ON d.id = s.document_id WHERE s.id = ?1 AND s.revoked_at IS NULL", [id])?;
            // Revocare due volte non fa nulla; un id inesistente è un errore.
            row(conn, "SELECT id FROM shares WHERE id = ?1", [id], "condivisione")?;
            conn.execute("UPDATE shares SET revoked_at = ?1 WHERE id = ?2 AND revoked_at IS NULL", (&when, id))?;
            for x in &sh {
                if x["channel"] == ACCESS_CHANNEL {
                    drop_from_consents(conn, x["document_id"].as_i64().unwrap_or_default(), x["recipient"].as_str())?;
                }
                log_access(conn, &when, "share_revoked", x["recipient"].as_str().unwrap_or_default(), x["title"].as_str().unwrap_or_default(), None, None, x["document_id"].as_i64())?;
            }
            Ok(json!({ "saved": true }))
        }
        // Revoca gli accessi attivi di un documento verso un destinatario: { document_id, recipient?, at? } → { revoked }
        "shares.revoke_all" => {
            let (doc, who, when) = (i(a, "document_id")?, opt_s(a, "recipient"), at(a));
            let active = rows(conn, "SELECT DISTINCT s.recipient, d.title FROM shares s JOIN documents d ON d.id = s.document_id
                WHERE s.document_id = ?1 AND s.revoked_at IS NULL AND (?2 IS NULL OR s.recipient = ?2)", (doc, &who))?;
            let n = conn.execute("UPDATE shares SET revoked_at = ?1 WHERE document_id = ?2 AND revoked_at IS NULL AND (?3 IS NULL OR recipient = ?3)",
                (&when, doc, &who))?;
            row(conn, "SELECT id FROM documents WHERE id = ?1", [doc], "documento")?;
            for x in &active {
                // Chi aveva l'accesso per un consenso non deve ritrovarlo alla prossima modifica delle voci.
                drop_from_consents(conn, doc, x["recipient"].as_str())?;
                log_access(conn, &when, "share_revoked", x["recipient"].as_str().unwrap_or_default(), x["title"].as_str().unwrap_or_default(), None, None, Some(doc))?;
            }
            Ok(json!({ "revoked": n }))
        }
        // Registro degli accessi sul dispositivo, dal più recente: { who?, limit? } → [{ id, at, event, who, what, detail, … }]
        // event: consent_signed | consent_changed | consent_revoked | document_shared | share_revoked | pdf_exported
        "access_log.list" => {
            let limit = opt_i(a, "limit").unwrap_or(-1);
            Ok(json!(rows(conn, "SELECT * FROM access_log WHERE ?1 IS NULL OR who = ?1 ORDER BY at DESC, id DESC LIMIT ?2", (opt_s(a, "who"), limit))?))
        }
        // Uscite che il nucleo non vede da sé (l'app ha davvero inviato il PDF): { event: "pdf_exported", what, who?, detail?, at? }
        "access_log.add" => {
            let event = s(a, "event")?;
            if event != "pdf_exported" {
                return Err(CoreError::new("invalid_argument", "Si registra a mano solo l'esportazione di un PDF."));
            }
            let what = s(a, "what")?.trim().to_string();
            if what.is_empty() {
                return Err(CoreError::arg("what"));
            }
            log_access(conn, &at(a), event, opt_s(a, "who").unwrap_or_default().trim(), &what, opt_s(a, "detail").as_deref(), None, None)?;
            Ok(json!({ "id": conn.last_insert_rowid() }))
        }

        // ----- Appuntamenti -----
        // { when?: "future"|"past", now? } (con reminder_at calcolato)
        "appointments.list" => {
            let w = opt_s(a, "when");
            let n = opt_s(a, "now").unwrap_or_else(now);
            let list = rows(conn, "SELECT * FROM appointments WHERE (?1 IS NULL OR (?1 = 'future' AND starts_at >= ?2 AND status = 'scheduled') OR (?1 = 'past' AND (starts_at < ?2 OR status != 'scheduled')))
                ORDER BY CASE WHEN ?1 = 'past' THEN '' ELSE starts_at END, starts_at DESC", (w, n))?;
            Ok(json!(list.into_iter().map(with_reminder).collect::<Vec<_>>()))
        }
        "appointments.get" => {
            let id = i(a, "id")?;
            let mut ap = with_reminder(row(conn, "SELECT * FROM appointments WHERE id = ?1", [id], "appuntamento")?);
            ap["prep"] = json!(rows(conn, "SELECT p.*, d.title AS document_title, d.date AS document_date FROM visit_prep p LEFT JOIN documents d ON d.id = p.document_id WHERE appointment_id = ?1 ORDER BY p.id", [id])?);
            Ok(ap)
        }
        // { id?, title, kind?, professional?, place?, starts_at, minutes?, reminder_min?, note? }
        // Con `id`, un campo facoltativo che manca resta com'era; `null` lo svuota (A-01).
        "appointments.save" => {
            let mut a = a.clone();
            if let Some(id) = opt_i(&a, "id") {
                let old = row(conn, "SELECT * FROM appointments WHERE id = ?1", [id], "appuntamento")?;
                for k in ["kind", "professional", "place", "minutes", "reminder_min", "note"] {
                    if a.get(k).is_none() {
                        a[k] = old[k].clone();
                    }
                }
            }
            let a = &a;
            let title = s(a, "title")?.trim().to_string();
            if title.is_empty() {
                return Err(CoreError::new("invalid_argument", "Scrivi un titolo per l'appuntamento."));
            }
            let starts = s(a, "starts_at")?;
            if parse_dt(starts).is_none() {
                return Err(CoreError::new("invalid_argument", "La data o l'ora dell'appuntamento non è valida."));
            }
            let v = (title, opt_s(a, "kind"), opt_s(a, "professional"), opt_s(a, "place"), starts, opt_i(a, "minutes").unwrap_or(30), opt_i(a, "reminder_min"), opt_s(a, "note"));
            if v.5 <= 0 {
                return Err(invalid("La durata deve essere maggiore di zero."));
            }
            // Chi scrive: il client MCP (vuoto = la persona). Ogni salvataggio intero lo rimette.
            let by = opt_s(a, "written_by");
            if let Some(id) = opt_i(a, "id") {
                touched(conn.execute("UPDATE appointments SET title=?1, kind=?2, professional=?3, place=?4, starts_at=?5, minutes=?6, reminder_min=?7, note=?8,
                    written_by=?9, review='unreviewed' WHERE id=?10",
                    (v.0, v.1, v.2, v.3, v.4, v.5, v.6, v.7, by, id))?, "appuntamento")?;
                Ok(json!({ "id": id }))
            } else {
                conn.execute("INSERT INTO appointments (title, kind, professional, place, starts_at, minutes, reminder_min, note, written_by) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9)",
                    (v.0, v.1, v.2, v.3, v.4, v.5, v.6, v.7, by))?;
                Ok(json!({ "id": conn.last_insert_rowid() }))
            }
        }
        // Promemoria della sola visita (interruttore di «Prepara la visita»): { id, reminder_min? } (assente = spento)
        "appointments.reminder" => {
            touched(conn.execute("UPDATE appointments SET reminder_min = ?1 WHERE id = ?2", (opt_i(a, "reminder_min"), i(a, "id")?))?, "appuntamento")?;
            Ok(json!({ "saved": true }))
        }
        // { id, status: "scheduled"|"done"|"cancelled", reason? }
        "appointments.status" => {
            let st = s(a, "status")?;
            if !["scheduled", "done", "cancelled"].contains(&st) {
                return Err(CoreError::arg("status"));
            }
            touched(conn.execute("UPDATE appointments SET status = ?1, cancel_reason = ?2 WHERE id = ?3", (st, opt_s(a, "reason"), i(a, "id")?))?, "appuntamento")?;
            Ok(json!({ "saved": true }))
        }
        // { id, preview? } → { deleted, prep_items }
        "appointments.delete" => {
            let id = i(a, "id")?;
            let n: i64 = conn.query_row("SELECT COUNT(*) FROM visit_prep WHERE appointment_id = ?1", [id], |r| r.get(0))?;
            touched(conn.execute("DELETE FROM appointments WHERE id = ?1", [id])?, "appuntamento")?;
            Ok(json!({ "deleted": true, "prep_items": n }))
        }
        // Contenuto del riepilogo per la visita (quello del PDF): solo valori elencati e datati.
        // { id } → { title, starts_at, place, questions, symptoms, medications, documents, measures: [{ kind, unit, points }] }
        // `documents` sono quelli spuntati; `id` è la voce di preparazione.
        "appointments.summary" => {
            let ap = run(conn, "appointments.get", a)?;
            let prep = ap["prep"].as_array().cloned().unwrap_or_default();
            let of = |k: &str| -> Vec<Value> { prep.iter().filter(|p| p["kind"] == k && (k != "document" || p["done"] == 1)).cloned().collect() };
            let mut measures = Vec::new();
            for kind in ["weight", "pressure"] {
                let s = run(conn, "measurements.series", &json!({ "kind": kind, "limit": 5 }))?;
                if s["count"].as_i64().unwrap_or(0) > 0 {
                    measures.push(json!({ "kind": kind, "unit": s["unit"], "points": s["points"] }));
                }
            }
            Ok(json!({ "title": ap["title"], "starts_at": ap["starts_at"], "place": ap["place"], "questions": of("question"),
                "symptoms": of("symptom"), "medications": of("medication"), "documents": of("document"), "measures": measures }))
        }
        // Prepara la visita: { appointment_id, kind: "question"|"symptom"|"document"|"medication", text, document_id? }
        "prep.add" => {
            let text = s(a, "text")?.trim().to_string();
            if text.is_empty() {
                return Err(CoreError::new("invalid_argument", "Scrivi il testo."));
            }
            let kind = s(a, "kind")?;
            if !["question", "symptom", "document", "medication"].contains(&kind) {
                return Err(CoreError::arg("kind"));
            }
            row(conn, "SELECT id FROM appointments WHERE id = ?1", [i(a, "appointment_id")?], "appuntamento")?;
            if let Some(d) = opt_i(a, "document_id") {
                row(conn, "SELECT id FROM documents WHERE id = ?1", [d], "documento")?;
            }
            conn.execute("INSERT INTO visit_prep (appointment_id, kind, text, document_id) VALUES (?1,?2,?3,?4)",
                (i(a, "appointment_id")?, s(a, "kind")?, text, opt_i(a, "document_id")))?;
            Ok(json!({ "id": conn.last_insert_rowid() }))
        }
        // Corregge il testo di una voce senza toccare la spunta né il documento collegato: { id, text }
        "prep.update" => {
            let text = s(a, "text")?.trim().to_string();
            if text.is_empty() {
                return Err(CoreError::new("invalid_argument", "Scrivi il testo."));
            }
            touched(conn.execute("UPDATE visit_prep SET text = ?1 WHERE id = ?2", (text, i(a, "id")?))?, "voce")?;
            Ok(json!({ "saved": true }))
        }
        "prep.toggle" => {
            touched(conn.execute("UPDATE visit_prep SET done = 1 - done WHERE id = ?1", [i(a, "id")?])?, "voce")?;
            Ok(json!({ "saved": true }))
        }
        "prep.delete" => {
            touched(conn.execute("DELETE FROM visit_prep WHERE id = ?1", [i(a, "id")?])?, "voce")?;
            Ok(json!({ "deleted": true }))
        }

        // ----- Misure e diario -----
        // { kind? } kind: pressure (value/value2 mmHg), heart_rate, glucose, temperature, weight, spo2, sleep (ore)
        "measurements.list" => Ok(json!(rows(conn, "SELECT * FROM measurements WHERE ?1 IS NULL OR kind = ?1 ORDER BY at DESC, id DESC", [opt_s(a, "kind")])?)),
        "measurements.latest" => Ok(json!(rows(conn, "SELECT m.* FROM measurements m WHERE m.at = (SELECT MAX(at) FROM measurements x WHERE x.kind = m.kind) ORDER BY kind", [])?)),
        // Serie per il grafico, dal più vecchio: { kind, limit? = 5 } → { kind, unit, points, latest, count }
        "measurements.series" => {
            let kind = s(a, "kind")?;
            let limit = opt_i(a, "limit").unwrap_or(5).max(1);
            let mut pts = rows(conn, "SELECT id, at, value, value2, unit, source FROM measurements WHERE kind = ?1 ORDER BY at DESC, id DESC LIMIT ?2", (kind, limit))?;
            let count: i64 = conn.query_row("SELECT COUNT(*) FROM measurements WHERE kind = ?1", [kind], |r| r.get(0))?;
            let latest = pts.first().cloned();
            pts.reverse();
            Ok(json!({ "kind": kind, "unit": latest.as_ref().and_then(|l| l["unit"].as_str()).unwrap_or(units(kind)), "points": pts, "latest": latest, "count": count }))
        }
        "measurements.save" => {
            let kind = s(a, "kind")?;
            let value = crate::store::f(a, "value")?;
            check_measure(kind, value, opt_f(a, "value2"), s(a, "at")?)?;
            let unit = opt_s(a, "unit").unwrap_or_else(|| units(kind).to_string());
            let v = (kind, value, opt_f(a, "value2"), unit, s(a, "at")?, opt_s(a, "source").unwrap_or("manual".into()), opt_s(a, "note"));
            if let Some(id) = opt_i(a, "id") {
                touched(conn.execute("UPDATE measurements SET kind=?1, value=?2, value2=?3, unit=?4, at=?5, source=?6, note=?7 WHERE id=?8", (v.0, v.1, v.2, v.3, v.4, v.5, v.6, id))?, "misura")?;
                Ok(json!({ "id": id }))
            } else {
                conn.execute("INSERT INTO measurements (kind, value, value2, unit, at, source, note) VALUES (?1,?2,?3,?4,?5,?6,?7)", v)?;
                Ok(json!({ "id": conn.last_insert_rowid() }))
            }
        }
        // Importazione da Apple Salute senza doppioni: { items: [{ kind, value, value2?, unit?, at, same_at? }] } → { added, skipped, refused }
        // `same_at`: la stessa ora scritta negli altri fusi da cui si è già importato. Dopo un viaggio la misura già entrata si riconosce da lì.
        // `refused`: valori non validi, saltati senza fermare gli altri.
        "measurements.import" => {
            let (mut added, mut skipped, mut refused) = (0, 0, 0);
            // Gli altri fusi si cercano solo fra le misure che c'erano già: due misure di questo giro non sono mai la stessa.
            let last: i64 = conn.query_row("SELECT COALESCE(MAX(id), 0) FROM measurements", [], |r| r.get(0))?;
            for it in a["items"].as_array().ok_or_else(|| CoreError::arg("items"))? {
                let kind = s(it, "kind")?;
                let (value, when) = (crate::store::f(it, "value")?, s(it, "at")?);
                if check_measure(kind, value, opt_f(it, "value2"), when).is_err() {
                    refused += 1;
                    continue;
                }
                let mut dup: i64 = conn.query_row("SELECT COUNT(*) FROM measurements WHERE kind = ?1 AND at = ?2 AND value = ?3 AND value2 IS ?4", (kind, when, value, opt_f(it, "value2")), |r| r.get(0))?;
                for other in it["same_at"].as_array().into_iter().flatten().filter_map(Value::as_str) {
                    dup += conn.query_row("SELECT COUNT(*) FROM measurements WHERE kind = ?1 AND at = ?2 AND value = ?3 AND value2 IS ?4 AND source = 'apple_health' AND id <= ?5",
                        (kind, other, value, opt_f(it, "value2"), last), |r| r.get::<_, i64>(0))?;
                }
                if dup > 0 {
                    skipped += 1;
                    continue;
                }
                conn.execute("INSERT INTO measurements (kind, value, value2, unit, at, source) VALUES (?1,?2,?3,?4,?5,'apple_health')",
                    (kind, value, opt_f(it, "value2"), opt_s(it, "unit").unwrap_or_else(|| units(kind).to_string()), when))?;
                added += 1;
            }
            Ok(json!({ "added": added, "skipped": skipped, "refused": refused }))
        }
        "measurements.delete" => {
            touched(conn.execute("DELETE FROM measurements WHERE id = ?1", [i(a, "id")?])?, "misura")?;
            Ok(json!({ "deleted": true }))
        }
        "journal.list" => Ok(json!(rows(conn, "SELECT * FROM journal ORDER BY at DESC, id DESC", [])?)),
        "journal.save" => {
            let text = s(a, "text")?.trim().to_string();
            if text.is_empty() {
                return Err(CoreError::new("invalid_argument", "Scrivi qualcosa nella nota."));
            }
            if opt_s(a, "at").is_some_and(|t| parse_dt(&t).is_none()) {
                return Err(invalid("La data o l'ora della nota non è valida."));
            }
            if let Some(id) = opt_i(a, "id") {
                touched(conn.execute("UPDATE journal SET text = ?1, at = COALESCE(?2, at) WHERE id = ?3", (text, opt_s(a, "at"), id))?, "nota")?;
                Ok(json!({ "id": id }))
            } else {
                conn.execute("INSERT INTO journal (at, text) VALUES (?1, ?2)", (at(a), text))?;
                Ok(json!({ "id": conn.last_insert_rowid() }))
            }
        }
        "journal.delete" => {
            touched(conn.execute("DELETE FROM journal WHERE id = ?1", [i(a, "id")?])?, "nota")?;
            Ok(json!({ "deleted": true }))
        }

        // ----- Scadenze -----
        // due vuoto = «nessuna data»; precision "month" = solo mese e anno
        "deadlines.list" => Ok(json!(rows(conn, "SELECT * FROM deadlines ORDER BY done_at IS NOT NULL, due = '', due", [])?)),
        "deadlines.save" => {
            let title = s(a, "title")?.trim().to_string();
            if title.is_empty() {
                return Err(CoreError::new("invalid_argument", "Scrivi un titolo per la scadenza."));
            }
            let due = opt_s(a, "due").unwrap_or_default();
            if !due.is_empty() && chrono::NaiveDate::parse_from_str(&due, "%Y-%m-%d").is_err() {
                return Err(CoreError::new("invalid_argument", "La data della scadenza non è valida."));
            }
            if opt_i(a, "repeat_months").is_some_and(|m| m <= 0 || m > 1200) || opt_i(a, "remind_days").is_some_and(|d| d < 0) {
                return Err(invalid("La ripetizione o il preavviso non sono validi."));
            }
            if opt_s(a, "precision").is_some_and(|p| p != "month") {
                return Err(CoreError::arg("precision"));
            }
            let v = (title, s(a, "kind")?, due, opt_i(a, "repeat_months"), opt_i(a, "remind_days"), opt_s(a, "note"), opt_s(a, "precision"), opt_s(a, "written_by"));
            if let Some(id) = opt_i(a, "id") {
                touched(conn.execute("UPDATE deadlines SET title=?1, kind=?2, due=?3, repeat_months=?4, remind_days=?5, note=?6, precision=?7, written_by=?8, review='unreviewed' WHERE id=?9",
                    (v.0, v.1, v.2, v.3, v.4, v.5, v.6, v.7, id))?, "scadenza")?;
                Ok(json!({ "id": id }))
            } else {
                conn.execute("INSERT INTO deadlines (title, kind, due, repeat_months, remind_days, note, precision, written_by) VALUES (?1,?2,?3,?4,?5,?6,?7,?8)", v)?;
                Ok(json!({ "id": conn.last_insert_rowid() }))
            }
        }
        // Segna fatta; se si ripete (e ha una data) crea la successiva, se non ce n'è già una uguale, aperta o fatta: { id, date }
        "deadlines.done" => {
            let id = i(a, "id")?;
            let d = row(conn, "SELECT * FROM deadlines WHERE id = ?1", [id], "scadenza")?;
            if !d["done_at"].is_null() {
                return Err(CoreError::new("invalid_state", "La scadenza è già segnata come fatta."));
            }
            if chrono::NaiveDate::parse_from_str(s(a, "date")?, "%Y-%m-%d").is_err() {
                return Err(invalid("La data non è valida."));
            }
            conn.execute("UPDATE deadlines SET done_at = ?1 WHERE id = ?2", (s(a, "date")?, id))?;
            let due_s = d["due"].as_str().unwrap_or_default();
            if let (Some(m), false) = (d["repeat_months"].as_i64(), due_s.is_empty()) {
                let due = chrono::NaiveDate::parse_from_str(due_s, "%Y-%m-%d").map_err(|_| CoreError::arg("due"))?;
                let next = due.checked_add_months(chrono::Months::new(m as u32)).unwrap_or(due);
                // La successiva è la stessa voce che si ripete: tiene chi l'ha scritta e il suo stato.
                // Dopo «Riapri» la successiva c'è già, aperta o fatta: non se ne crea una seconda.
                conn.execute("INSERT INTO deadlines (title, kind, due, repeat_months, remind_days, note, precision, written_by, review) SELECT ?1,?2,?3,?4,?5,?6,?7,?8,?9
                    WHERE NOT EXISTS (SELECT 1 FROM deadlines WHERE title = ?1 AND kind = ?2 AND due = ?3 AND repeat_months = ?4)",
                    (d["title"].as_str(), d["kind"].as_str(), next.to_string(), m, d["remind_days"].as_i64(), d["note"].as_str(), d["precision"].as_str(),
                     d["written_by"].as_str(), d["review"].as_str().unwrap_or("unreviewed")))?;
            }
            Ok(json!({ "saved": true }))
        }
        // Riapre una scadenza segnata fatta per errore (la successiva già creata resta).
        "deadlines.reopen" => {
            touched(conn.execute("UPDATE deadlines SET done_at = NULL WHERE id = ?1", [i(a, "id")?])?, "scadenza")?;
            Ok(json!({ "saved": true }))
        }
        "deadlines.delete" => {
            touched(conn.execute("DELETE FROM deadlines WHERE id = ?1", [i(a, "id")?])?, "scadenza")?;
            Ok(json!({ "deleted": true }))
        }

        // ----- Consensi -----
        // scopes: elenco di "measures"|"diary"|"training"|"documents"; doc_ids: documenti scelti
        "consents.list" => Ok(json!(rows(conn, "SELECT * FROM consents ORDER BY status = 'pending' DESC, signed_at DESC, id", [])?)),
        "consents.get" => {
            let id = i(a, "id")?;
            let mut c = row(conn, "SELECT * FROM consents WHERE id = ?1", [id], "consenso")?;
            c["log"] = json!(rows(conn, "SELECT * FROM consent_log WHERE consent_id = ?1 ORDER BY at DESC, id DESC", [id])?);
            c["documents"] = json!(csv_ids(c["doc_ids"].as_str()).into_iter()
                .filter_map(|d| rows(conn, "SELECT id, title, date, kind FROM documents WHERE id = ?1", [d]).ok().and_then(|r| r.into_iter().next())).collect::<Vec<_>>());
            Ok(c)
        }
        // Nuovo consenso (da firmare): { counterpart, role?, purpose?, text?, policy_version?, scopes?, doc_ids? }
        "consents.save" => {
            let who = s(a, "counterpart")?.trim().to_string();
            if who.is_empty() {
                return Err(CoreError::new("invalid_argument", "Scrivi a chi dai accesso."));
            }
            let title = format!("Accesso ai dati per {who}");
            let text = opt_s(a, "text").unwrap_or_else(|| format!("Informativa di {who}, versione {} (esempio): testo dimostrativo, nessun dato reale.", opt_i(a, "policy_version").unwrap_or(1)));
            check_choice(conn, &opt_s(a, "scopes").unwrap_or_default(), &opt_s(a, "doc_ids").unwrap_or_default())?;
            conn.execute("INSERT INTO consents (title, counterpart, purpose, text, role, scopes, doc_ids, policy_version) VALUES (?1,?2,?3,?4,?5,?6,?7,?8)",
                (title, who, opt_s(a, "purpose").unwrap_or_default(), text, opt_s(a, "role"), opt_s(a, "scopes"), opt_s(a, "doc_ids"), opt_i(a, "policy_version").unwrap_or(1)))?;
            let id = conn.last_insert_rowid();
            conn.execute("INSERT INTO consent_log (consent_id, at, event, detail) VALUES (?1,?2,'created',NULL)", (id, at(a)))?;
            Ok(json!({ "id": id }))
        }
        // Firma dimostrativa locale: { id, scopes, doc_ids?, signature?, method?, at? }. Serve almeno una voce.
        // Per ogni documento scelto registra una condivisione «Accesso con consenso».
        "consents.sign" => {
            let id = i(a, "id")?;
            let c = row(conn, "SELECT * FROM consents WHERE id = ?1", [id], "consenso")?;
            if c["status"] == "signed" {
                return Err(CoreError::new("invalid_state", "Il consenso è già firmato: cambia le voci o revoca."));
            }
            let scopes = opt_s(a, "scopes").unwrap_or_default();
            if scopes.split(',').all(|x| x.trim().is_empty()) {
                return Err(CoreError::new("invalid_argument", "Scegli almeno una voce da condividere."));
            }
            let when = at(a);
            let docs = opt_s(a, "doc_ids").unwrap_or_default();
            check_choice(conn, &scopes, &docs)?;
            conn.execute("UPDATE consents SET status = 'signed', signed_at = ?1, revoked_at = NULL, scopes = ?2, doc_ids = ?3, signature = ?4 WHERE id = ?5",
                (&when, &scopes, &docs, opt_s(a, "signature"), id))?;
            let detail = format!("{} · informativa v. {}", opt_s(a, "method").unwrap_or_else(|| "Firma sul telefono (dimostrativa)".into()), c["policy_version"].as_i64().unwrap_or(1));
            conn.execute("INSERT INTO consent_log (consent_id, at, event, detail) VALUES (?1,?2,'signed',?3)", (id, &when, &detail))?;
            let who = c["counterpart"].as_str().unwrap_or_default();
            log_access(conn, &when, "consent_signed", who, &scopes_text(&scopes, csv_ids(Some(&docs)).len()),
                Some(&format!("informativa v. {}", c["policy_version"].as_i64().unwrap_or(1))), Some(id), None)?;
            let revoked = sync_access_shares(conn, who, &csv_ids(Some(&docs)), &when)?;
            Ok(json!({ "saved": true, "documents": csv_ids(Some(&docs)).len(), "documents_revoked": revoked }))
        }
        // Cambia le voci visibili di un consenso già firmato: { id, scopes, doc_ids?, at? }
        "consents.set_scopes" => {
            let id = i(a, "id")?;
            let c = row(conn, "SELECT * FROM consents WHERE id = ?1", [id], "consenso")?;
            if c["status"] != "signed" {
                return Err(CoreError::new("invalid_state", "Il consenso non è attivo."));
            }
            let scopes = opt_s(a, "scopes").unwrap_or_default();
            if scopes.split(',').all(|x| x.trim().is_empty()) {
                return Err(CoreError::new("invalid_argument", "Lascia almeno una voce, oppure revoca l'accesso."));
            }
            let when = at(a);
            let docs = opt_s(a, "doc_ids").unwrap_or_default();
            check_choice(conn, &scopes, &docs)?;
            conn.execute("UPDATE consents SET scopes = ?1, doc_ids = ?2 WHERE id = ?3", (&scopes, &docs, id))?;
            conn.execute("INSERT INTO consent_log (consent_id, at, event, detail) VALUES (?1,?2,'scopes',?3)", (id, &when, &scopes))?;
            let who = c["counterpart"].as_str().unwrap_or_default();
            log_access(conn, &when, "consent_changed", who, &scopes_text(&scopes, csv_ids(Some(&docs)).len()), None, Some(id), None)?;
            let revoked = sync_access_shares(conn, who, &csv_ids(Some(&docs)), &when)?;
            Ok(json!({ "saved": true, "documents": csv_ids(Some(&docs)).len(), "documents_revoked": revoked }))
        }
        // Revoca: l'accesso finisce, registro e firma restano. { id, reason?, at? }
        "consents.revoke" => {
            let id = i(a, "id")?;
            let c = row(conn, "SELECT * FROM consents WHERE id = ?1", [id], "consenso")?;
            if c["status"] == "revoked" {
                return Err(CoreError::new("invalid_state", "L'accesso è già stato revocato."));
            }
            let when = at(a);
            conn.execute("UPDATE consents SET status = 'revoked', revoked_at = ?1 WHERE id = ?2", (&when, id))?;
            conn.execute("INSERT INTO consent_log (consent_id, at, event, detail) VALUES (?1,?2,'revoked',?3)", (id, &when, opt_s(a, "reason")))?;
            let who = c["counterpart"].as_str().unwrap_or_default();
            if c["status"] == "signed" {
                let what = scopes_text(c["scopes"].as_str().unwrap_or_default(), csv_ids(c["doc_ids"].as_str()).len());
                log_access(conn, &when, "consent_revoked", who, &what, None, Some(id), None)?;
            }
            let n = sync_access_shares(conn, who, &[], &when)?;
            Ok(json!({ "saved": true, "documents_revoked": n }))
        }
        // Toglie un consenso mai firmato (o già revocato): { id }
        "consents.delete" => {
            let c = row(conn, "SELECT status FROM consents WHERE id = ?1", [i(a, "id")?], "consenso")?;
            if c["status"] == "signed" {
                return Err(CoreError::new("invalid_state", "Un consenso attivo si revoca prima di toglierlo."));
            }
            conn.execute("DELETE FROM consents WHERE id = ?1", [i(a, "id")?])?;
            Ok(json!({ "deleted": true }))
        }
        _ => crate::records::handle(conn, cmd, a),
    }
}

/// Porta le condivisioni «Accesso con consenso» di una controparte a coincidere con i documenti scelti.
fn sync_access_shares(conn: &Connection, who: &str, docs: &[i64], when: &str) -> CoreResult<usize> {
    let mut revoked = 0;
    let active = rows(conn, "SELECT id, document_id FROM shares WHERE recipient = ?1 AND channel = ?2 AND revoked_at IS NULL", (who, ACCESS_CHANNEL))?;
    for sh in &active {
        if !docs.contains(&sh["document_id"].as_i64().unwrap_or(-1)) {
            revoked += conn.execute("UPDATE shares SET revoked_at = ?1 WHERE id = ?2", (when, sh["id"].as_i64()))?;
        }
    }
    for d in docs {
        if !active.iter().any(|sh| sh["document_id"].as_i64() == Some(*d)) {
            conn.execute("INSERT INTO shares (document_id, recipient, channel, at) VALUES (?1,?2,?3,?4)", (d, who, ACCESS_CHANNEL, when))?;
        }
    }
    Ok(revoked)
}

/// Riepilogo per Oggi: { next_appointment, today: [appuntamenti del giorno], deadlines_soon: [..] }
fn summary(conn: &Connection, date: &str) -> CoreResult<Value> {
    let next = rows(conn, "SELECT * FROM appointments WHERE status = 'scheduled' AND substr(starts_at,1,10) >= ?1 ORDER BY starts_at LIMIT 1", [date])?;
    Ok(json!({
        "next_appointment": next.first(),
        "today": rows(conn, "SELECT * FROM appointments WHERE status = 'scheduled' AND substr(starts_at,1,10) = ?1 ORDER BY starts_at", [date])?,
        "deadlines_soon": rows(conn, "SELECT * FROM deadlines WHERE done_at IS NULL AND due != '' AND due >= ?1 ORDER BY due LIMIT 3", [date])?,
    }))
}

fn seed_demo(conn: &Connection) -> CoreResult<()> {
    conn.execute_batch(r#"
INSERT INTO documents (id, title, kind, date, facility, tags, file_type, note, created_at) VALUES
 (1,'Visita di controllo','Referto','2026-11-12','Studio A','controllo','pdf',NULL,'2026-11-12T11:30:00'),
 (2,'Analisi del sangue','Referto','2026-10-03','Studio B','sangue, emocromo','pdf',NULL,'2026-10-03T12:00:00'),
 (3,'Certificato sportivo','Certificato','2026-03-12','Centro di medicina dello sport','agonistico','pdf','Valido un anno','2026-03-12T11:00:00'),
 (4,'Ricetta fisioterapia','Ricetta','2026-03-03','Studio A','spalla','image',NULL,'2026-03-03T17:10:00'),
 (5,'Visita ortopedica','Referto','2026-03-03','Studio A','spalla','pdf',NULL,'2026-03-03T17:00:00'),
 (6,'Richiesta di analisi','Ricetta','2026-02-10',NULL,'sangue','pdf',NULL,'2026-02-10T09:00:00'),
 (7,'Radiografia del ginocchio','Referto','2026-01-15','Studio C','ginocchio','image',NULL,'2026-01-15T16:00:00'),
 (8,'Ricetta','Ricetta','2025-11-20','Studio A','','pdf',NULL,'2025-11-20T10:00:00'),
 (9,'Ecografia','Referto','2025-06-08','Studio B','addome','pdf',NULL,'2025-06-08T10:00:00'),
 (10,'Radiografia panoramica','Referto','2025-05-06','Studio C','denti','image',NULL,'2025-05-06T18:30:00'),
 (11,'Analisi del sangue','Referto','2025-04-14','Studio B','sangue','pdf',NULL,'2025-04-14T12:00:00'),
 (12,'Richiamo antitetanico','Vaccinazione','2025-02-04','Farmacia','vaccino','pdf',NULL,'2025-02-04T09:00:00');
INSERT INTO shares (document_id, recipient, channel, at) VALUES (5,'Fisioterapista','Condivisione del sistema','2026-03-05T09:00:00');
INSERT INTO access_log (at, event, who, what, detail, document_id) VALUES ('2026-03-05T09:00:00','document_shared','Fisioterapista','Visita ortopedica','Condivisione del sistema',5);
INSERT INTO appointments (id, title, kind, professional, place, starts_at, minutes, status, reminder_min) VALUES
 (1,'Visita di controllo','Controllo','Medico di base','Studio A','2026-12-10T16:00:00',30,'scheduled',-1),
 (2,'Visita di controllo','Controllo','Medico di base','Studio A','2026-11-12T10:30:00',30,'done',NULL),
 (3,'Prelievo','Prelievo',NULL,'Studio B','2026-10-03T08:15:00',15,'done',NULL),
 (4,'Dentista','Dentista','Dentista','Studio C','2026-05-06T18:00:00',45,'done',NULL);
INSERT INTO visit_prep (appointment_id, kind, text, document_id, done) VALUES
 (1,'question','Posso aumentare i carichi?',NULL,0),
 (1,'question','Il certificato va rinnovato?',NULL,0),
 (1,'question','Quando ripetere le analisi?',NULL,0),
 (1,'document','Analisi del sangue',2,1),
 (1,'document','Certificato sportivo',3,0);
INSERT INTO measurements (kind, value, value2, unit, at) VALUES
 ('weight',78.8,NULL,'kg','2026-11-06T07:10:00'),('weight',78.6,NULL,'kg','2026-11-13T07:10:00'),('weight',78.4,NULL,'kg','2026-11-20T07:10:00'),
 ('weight',78.2,NULL,'kg','2026-11-27T07:10:00'),('weight',78.0,NULL,'kg','2026-12-04T07:10:00'),
 ('pressure',118,76,'mmHg','2026-12-01T08:00:00'),('pressure',121,78,'mmHg','2026-12-04T08:05:00'),
 ('heart_rate',58,NULL,'bpm','2026-12-04T08:05:00'),('temperature',36.5,NULL,'°C','2026-11-28T20:00:00'),
 ('sleep',5.5,NULL,'h','2026-11-28T07:00:00'),('sleep',7.5,NULL,'h','2026-12-01T07:00:00'),('sleep',7.0,NULL,'h','2026-12-02T07:00:00'),
 ('sleep',7.2,NULL,'h','2026-12-03T07:00:00'),('sleep',6.8,NULL,'h','2026-12-04T07:00:00');
INSERT INTO journal (at, text) VALUES ('2026-12-03T21:00:00','Fastidio al ginocchio dopo la corsa'),('2026-11-28T08:00:00','Dormito poco');
INSERT INTO deadlines (title, kind, due, repeat_months, remind_days, note, precision) VALUES
 ('Certificato sportivo','Rinnovo','2027-03-12',12,30,NULL,NULL),
 ('Richiamo antitetanico','Vaccino','2029-06-15',NULL,30,'Data inserita da te','month'),
 ('Controllo dentista','Controllo','',NULL,NULL,NULL,NULL);
INSERT INTO consents (id, title, counterpart, purpose, text, status, role, scopes, doc_ids, policy_version) VALUES
 (1,'Accesso ai dati per Studio A','Studio A','Piano alimentare e controlli','Informativa dello Studio A, versione 2 (esempio): testo dimostrativo, nessun dato reale. Lo studio vede solo le voci che scegli e solo dopo la tua firma.','pending','nutrizionista','','',2);
INSERT INTO consent_log (consent_id, at, event, detail) VALUES (1,'2026-12-04T17:00:00','created',NULL);
"#)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use crate::{dispatch, store};
    use serde_json::{json, Value};

    fn demo() -> rusqlite::Connection {
        let c = store::open(":memory:").unwrap();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        c
    }
    fn run(c: &rusqlite::Connection, cmd: &str, a: Value) -> Value {
        dispatch(c, cmd, &a).unwrap()
    }
    fn fails(c: &rusqlite::Connection, cmd: &str, a: Value) -> String {
        dispatch(c, cmd, &a).unwrap_err().message
    }
    const NOW: &str = "2026-12-04T17:12:00";

    #[test]
    fn agenda_import_writes_all_or_nothing() {
        let c = store::open(":memory:").unwrap();
        let batch = json!({ "written_by": "Claude",
            "deadlines": [{ "title": "Rinnovo tessera inventato", "kind": "Altro", "due": "2027-03-01", "repeat_months": 12 },
                          { "title": "Voce senza data", "kind": "Altro" }],
            "appointments": [{ "title": "Visita inventata", "starts_at": "2027-01-15T09:30:00", "place": "Studio Z" }] });
        let mut p = batch.clone();
        p["preview"] = json!(true);
        let r = run(&c, "health.agenda.import", p);
        assert_eq!((r["deadlines"].clone(), r["appointments"].clone(), r["preview"].clone(), r["saved"].clone()), (json!(2), json!(1), json!(true), json!(false)));
        assert_eq!(r["items"][2], json!({ "type": "appointment", "title": "Visita inventata", "when": "2027-01-15T09:30:00" }));
        assert_eq!(run(&c, "health.deadlines.list", json!({})), json!([]));
        run(&c, "health.agenda.import", batch.clone());
        let agenda = run(&c, "health.agenda", json!({ "now": NOW }));
        assert_eq!(agenda.as_array().unwrap().len(), 3);
        assert!(agenda.as_array().unwrap().iter().all(|x| x["written_by"] == "Claude" && x["review"] == "unreviewed"), "{agenda}");
        // Una voce sbagliata: non si scrive nessuna, e l'errore dice quale.
        let bad = json!({ "deadlines": [{ "title": "Buona", "kind": "Altro" }], "appointments": [{ "title": "Rotta", "starts_at": "domani" }] });
        let e = fails(&c, "health.agenda.import", bad);
        assert!(e.starts_with("Appuntamento 1:"), "{e}");
        assert_eq!(run(&c, "health.deadlines.list", json!({})).as_array().unwrap().len(), 2);
        assert!(dispatch(&c, "health.agenda.import", &json!({ "deadlines": [] })).is_err());
        // Non corregge voci esistenti: un `id` passato viene ignorato e si crea una voce nuova.
        run(&c, "health.agenda.import", json!({ "deadlines": [{ "id": 1, "title": "Altra", "kind": "Altro" }] }));
        assert_eq!(run(&c, "health.deadlines.list", json!({})).as_array().unwrap().len(), 3);
        // La successiva di una scadenza che si ripete tiene chi l'ha scritta; la persona che corregge la fa sua.
        let id = run(&c, "health.deadlines.list", json!({})).as_array().unwrap().iter().find(|d| d["repeat_months"] == 12).unwrap()["id"].clone();
        run(&c, "health.deadlines.done", json!({ "id": id, "date": "2027-03-01" }));
        let next = run(&c, "health.deadlines.list", json!({})).as_array().unwrap().iter().find(|d| d["due"] == "2028-03-01").cloned().unwrap();
        assert_eq!(next["written_by"], "Claude");
        run(&c, "health.deadlines.save", json!({ "id": next["id"], "title": "Rinnovo tessera inventato", "kind": "Altro", "due": "2028-03-01" }));
        assert!(run(&c, "health.deadlines.list", json!({})).as_array().unwrap().iter().any(|d| d["id"] == next["id"] && d["written_by"].is_null()));
    }

    /// Un archivio creato prima di questi campi li riceve all'apertura, con i valori di partenza.
    #[test]
    fn old_archives_get_the_new_fields() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("vecchio.sqlite");
        let db = path.to_str().unwrap();
        {
            let c = store::open(db).unwrap();
            c.execute_batch("
                ALTER TABLE deadlines DROP COLUMN written_by; ALTER TABLE deadlines DROP COLUMN review;
                ALTER TABLE appointments DROP COLUMN written_by; ALTER TABLE appointments DROP COLUMN review;
                ALTER TABLE goals DROP COLUMN written_by; ALTER TABLE goals DROP COLUMN review;
                ALTER TABLE plan_meta DROP COLUMN written_by; ALTER TABLE plan_meta DROP COLUMN review;
                ALTER TABLE programs DROP COLUMN written_by; ALTER TABLE programs DROP COLUMN review;
                DELETE FROM migrations WHERE (area, version) IN (VALUES ('health', 4), ('nutrition', 8), ('training_b', 4));
                INSERT INTO deadlines (title, kind, due) VALUES ('Vecchia', 'Altro', '2027-01-01');
                INSERT INTO programs (name, created_at) VALUES ('Vecchio', '2026-01-01T00:00:00');").unwrap();
        }
        let c = store::open(db).unwrap();
        let d = &run(&c, "health.deadlines.list", json!({}))[0];
        assert!(d["written_by"].is_null() && d["review"] == "unreviewed", "{d}");
        let p = &run(&c, "training.programs.list", json!({}))[0];
        assert!(p["written_by"].is_null() && p["review"] == "unreviewed", "{p}");
    }

    #[test]
    fn dashboard_is_descriptive_only() {
        // Archivio vuoto: empty onesto, nessuna card inventata.
        let c = store::open(":memory:").unwrap();
        let d = run(&c, "health.dashboard", json!({}));
        assert_eq!(d["empty"], json!(true));
        assert_eq!(d["cards"], json!([]));
        // Dati inventati: card solo per i tipi registrati, delta fattuale, zone di sola presenza.
        run(&c, "health.measurements.save", json!({ "kind": "weight", "value": 80.0, "at": "2026-12-01T08:00:00" }));
        run(&c, "health.measurements.save", json!({ "kind": "weight", "value": 79.5, "at": "2026-12-08T08:00:00" }));
        run(&c, "health.measurements.save", json!({ "kind": "heart_rate", "value": 60.0, "at": "2026-12-08T08:05:00" }));
        let d = run(&c, "health.dashboard", json!({}));
        assert_eq!(d["empty"], json!(false));
        assert_eq!(d["recorded_kinds"], json!(["weight", "heart_rate"]));
        let w = &d["cards"][0];
        assert_eq!(w["kind"], json!("weight"));
        assert_eq!(w["count"], json!(2));
        assert_eq!(w["latest"]["value"], json!(79.5));
        assert_eq!(w["delta"], json!(-0.5));
        assert_eq!(w["points"].as_array().unwrap().len(), 2);
        // Una sola registrazione: nessun delta, nessun giudizio.
        assert_eq!(d["cards"][1]["delta"], Value::Null);
        assert_eq!(d["zones"][0], json!({ "id": "petto", "kinds": ["heart_rate"] }));
        assert_eq!(d["zones"][2], json!({ "id": "giornata", "kinds": [] }));
        // Pressione: differenza di massima e minima. Unità diverse: nessuna differenza.
        run(&c, "health.measurements.save", json!({ "kind": "pressure", "value": 120.0, "value2": 80.0, "at": "2026-12-01T08:00:00" }));
        run(&c, "health.measurements.save", json!({ "kind": "pressure", "value": 118.0, "value2": 83.0, "at": "2026-12-08T08:00:00" }));
        run(&c, "health.measurements.save", json!({ "kind": "glucose", "value": 90.0, "at": "2026-12-01T08:00:00" }));
        run(&c, "health.measurements.save", json!({ "kind": "glucose", "value": 5.0, "at": "2026-12-08T08:00:00" }));
        c.execute("UPDATE measurements SET unit = 'mmol/L' WHERE kind = 'glucose' AND value = 5.0", []).unwrap();
        let d = run(&c, "health.dashboard", json!({}));
        let card = |k: &str| d["cards"].as_array().unwrap().iter().find(|x| x["kind"] == k).unwrap().clone();
        assert_eq!((card("pressure")["delta"].clone(), card("pressure")["delta2"].clone()), (json!(-2.0), json!(3.0)));
        assert_eq!(card("glucose")["delta"], Value::Null);
        // Nessuna chiave di score/giudizio in tutta la risposta.
        let text = d.to_string();
        for banned in ["score", "readiness", "buono", "cattivo", "rischio"] {
            assert!(!text.contains(banned), "{banned} in {text}");
        }
    }

    #[test]
    fn next_appointment_is_10_dec() {
        let c = demo();
        let s = run(&c, "system.summaries", json!({ "date": "2026-12-04" }));
        assert_eq!(s["health"]["next_appointment"]["starts_at"], "2026-12-10T16:00:00");
        let o = run(&c, "health.overview", json!({ "date": "2026-12-04", "now": NOW }));
        assert_eq!(o["next_appointment"]["starts_at"], "2026-12-10T16:00:00");
        assert_eq!(o["next_appointment"]["place"], "Studio A");
        assert_eq!(o["upcoming_count"], 1);
        assert_eq!(o["documents_count"], 12);
        assert_eq!(o["weight"]["value"], 78.0);
        assert_eq!(o["next_deadline"]["title"], "Certificato sportivo");
        assert_eq!(o["next_deadline"]["due"], "2027-03-12");
        assert_eq!(o["active_consents"], 0);
        assert_eq!(o["empty"], false);
        assert_eq!(o["latest_documents"][0]["title"], "Visita di controllo");
        assert_eq!(o["latest_documents"][1]["title"], "Analisi del sangue");
    }

    #[test]
    fn overview_of_empty_archive_is_empty() {
        let c = store::open(":memory:").unwrap();
        let o = run(&c, "health.overview", json!({ "date": "2026-12-04", "now": NOW }));
        assert_eq!(o["empty"], true);
        assert!(o["next_appointment"].is_null());
        assert!(o["next_deadline"].is_null());
        assert_eq!(o["upcoming_count"], 0);
    }

    #[test]
    fn appointment_in_the_past_is_not_upcoming() {
        let c = demo();
        // Dopo il 10-12 la visita non è più «in arrivo».
        let o = run(&c, "health.overview", json!({ "date": "2026-12-11", "now": "2026-12-11T09:00:00" }));
        assert!(o["next_appointment"].is_null());
        assert_eq!(o["upcoming_count"], 0);
        let past = run(&c, "health.appointments.list", json!({ "when": "past", "now": "2026-12-11T09:00:00" }));
        assert_eq!(past.as_array().unwrap().len(), 4);
    }

    #[test]
    fn reminder_times_are_computed() {
        assert_eq!(super::reminder_at("2026-12-10T16:00:00", Some(-1)).unwrap(), "2026-12-09T18:00:00");
        assert_eq!(super::reminder_at("2026-12-10T16:00:00", Some(120)).unwrap(), "2026-12-10T14:00:00");
        assert_eq!(super::reminder_at("2026-12-10T16:00:00", None), None);
        assert_eq!(super::reminder_at("2026-12-10T16:00:00", Some(0)), None);
        let c = demo();
        let ap = run(&c, "health.appointments.get", json!({ "id": 1 }));
        assert_eq!(ap["reminder_at"], "2026-12-09T18:00:00");
        assert_eq!(ap["prep"].as_array().unwrap().len(), 5);
    }

    #[test]
    fn appointment_create_edit_status_delete() {
        let c = demo();
        let id = run(&c, "health.appointments.save", json!({ "title": "Controllo dentista", "kind": "Dentista", "place": "Studio C",
            "starts_at": "2027-01-18T09:30:00", "minutes": 30, "reminder_min": -1, "note": "Portare la radiografia" }))["id"].as_i64().unwrap();
        let list = run(&c, "health.appointments.list", json!({ "when": "future", "now": NOW }));
        assert_eq!(list.as_array().unwrap().len(), 2);
        assert_eq!(list[1]["reminder_at"], "2027-01-17T18:00:00");
        run(&c, "health.appointments.save", json!({ "id": id, "title": "Controllo dentista", "starts_at": "2027-01-19T10:00:00" }));
        // A-01: chi sposta solo la data non perde luogo, tipo, promemoria e nota; un campo svuotato di proposito si svuota.
        let moved = run(&c, "health.appointments.get", json!({ "id": id }));
        assert_eq!(moved["starts_at"], "2027-01-19T10:00:00");
        assert_eq!((&moved["kind"], &moved["place"], &moved["note"], &moved["reminder_min"], &moved["minutes"]),
            (&json!("Dentista"), &json!("Studio C"), &json!("Portare la radiografia"), &json!(-1), &json!(30)));
        run(&c, "health.appointments.save", json!({ "id": id, "title": "Controllo dentista", "starts_at": "2027-01-19T10:00:00", "place": null, "reminder_min": null }));
        let less = run(&c, "health.appointments.get", json!({ "id": id }));
        assert!(less["place"].is_null() && less["reminder_min"].is_null() && less["note"] == "Portare la radiografia", "{less}");
        run(&c, "health.appointments.status", json!({ "id": id, "status": "cancelled", "reason": "Spostato" }));
        let o = run(&c, "health.overview", json!({ "date": "2026-12-04", "now": NOW }));
        assert_eq!(o["upcoming_count"], 1);
        assert_eq!(run(&c, "health.appointments.get", json!({ "id": id }))["cancel_reason"], "Spostato");
        assert!(fails(&c, "health.appointments.status", json!({ "id": id, "status": "boh" })).contains("status"));
        run(&c, "health.appointments.delete", json!({ "id": id }));
        assert!(dispatch(&c, "health.appointments.get", &json!({ "id": id })).is_err());
        assert!(fails(&c, "health.appointments.save", json!({ "title": "  ", "starts_at": "2027-01-19T10:00:00" })).contains("titolo"));
        assert!(fails(&c, "health.appointments.save", json!({ "title": "X", "starts_at": "domani" })).contains("non è valida"));
    }

    #[test]
    fn appointment_reminder_toggle() {
        let c = demo();
        run(&c, "health.appointments.reminder", json!({ "id": 1 }));
        assert!(run(&c, "health.appointments.get", json!({ "id": 1 }))["reminder_at"].is_null());
        run(&c, "health.appointments.reminder", json!({ "id": 1, "reminder_min": 120 }));
        assert_eq!(run(&c, "health.appointments.get", json!({ "id": 1 }))["reminder_at"], "2026-12-10T14:00:00");
    }

    #[test]
    fn prep_checklist() {
        let c = demo();
        let id = run(&c, "health.prep.add", json!({ "appointment_id": 1, "kind": "symptom", "text": "Fastidio alla spalla" }))["id"].as_i64().unwrap();
        run(&c, "health.prep.toggle", json!({ "id": id }));
        let ap = run(&c, "health.appointments.get", json!({ "id": 1 }));
        let p = ap["prep"].as_array().unwrap();
        assert_eq!(p.len(), 6);
        assert_eq!(p.iter().find(|x| x["id"] == id).unwrap()["done"], 1);
        assert_eq!(p[3]["document_title"], "Analisi del sangue");
        run(&c, "health.prep.toggle", json!({ "id": id }));
        run(&c, "health.prep.delete", json!({ "id": id }));
        assert_eq!(run(&c, "health.appointments.get", json!({ "id": 1 }))["prep"].as_array().unwrap().len(), 5);
        assert!(fails(&c, "health.prep.add", json!({ "appointment_id": 1, "kind": "question", "text": " " })).contains("Scrivi"));
        // Cancellare l'appuntamento toglie la preparazione.
        run(&c, "health.appointments.delete", json!({ "id": 1 }));
        let n: i64 = c.query_row("SELECT COUNT(*) FROM visit_prep", [], |r| r.get(0)).unwrap();
        assert_eq!(n, 0);
    }

    #[test]
    fn prep_text_can_be_corrected() {
        let c = demo();
        let id = run(&c, "health.prep.add", json!({ "appointment_id": 1, "kind": "question", "text": "Domanda inventta" }))["id"].as_i64().unwrap();
        run(&c, "health.prep.toggle", json!({ "id": id }));
        run(&c, "health.prep.update", json!({ "id": id, "text": "  Domanda inventata " }));
        let ap = run(&c, "health.appointments.get", json!({ "id": 1 }));
        let p = ap["prep"].as_array().unwrap().iter().find(|x| x["id"] == id).unwrap().clone();
        assert_eq!((p["text"].clone(), p["done"].clone(), p["kind"].clone()), (json!("Domanda inventata"), json!(1), json!("question")));
        assert!(fails(&c, "health.prep.update", json!({ "id": id, "text": " " })).contains("Scrivi"));
        fails(&c, "health.prep.update", json!({ "id": 999, "text": "X" }));
    }

    #[test]
    fn documents_by_year_and_search() {
        let c = demo();
        let g = run(&c, "health.documents.by_year", json!({}));
        assert_eq!(g[0]["year"], "2026");
        assert_eq!(g[0]["count"], 7);
        assert_eq!(g[1]["year"], "2025");
        assert_eq!(g[1]["count"], 5);
        assert_eq!(g[0]["items"][2]["title"], "Certificato sportivo");
        assert_eq!(g[1]["items"][1]["title"], "Ecografia");
        assert_eq!(run(&c, "health.documents.list", json!({ "q": "analisi" })).as_array().unwrap().len(), 3);
        assert_eq!(run(&c, "health.documents.list", json!({ "kind": "Referto" })).as_array().unwrap().len(), 7);
        assert_eq!(run(&c, "health.documents.list", json!({ "kind": "Ricetta" })).as_array().unwrap().len(), 3);
        assert_eq!(run(&c, "health.documents.list", json!({ "q": "Studio B", "kind": "Referto" })).as_array().unwrap().len(), 3);
        assert_eq!(run(&c, "health.documents.list", json!({ "q": "zzz" })).as_array().unwrap().len(), 0);
    }

    #[test]
    fn documents_save_edit_delete() {
        let c = demo();
        assert_eq!(run(&c, "health.documents.list", json!({ "q": "spalla" })).as_array().unwrap().len(), 2);
        let id = run(&c, "health.documents.save", json!({ "title": "Ricetta", "kind": "Ricetta", "date": "2026-12-02", "facility": "Studio B",
            "file_path": "abc.pdf", "file_type": "pdf" }))["id"].as_i64().unwrap();
        // Modificare non perde il file.
        run(&c, "health.documents.save", json!({ "id": id, "title": "Ricetta dermatologo", "kind": "Ricetta", "date": "2026-12-02" }));
        let d = run(&c, "health.documents.get", json!({ "id": id }));
        assert_eq!(d["title"], "Ricetta dermatologo");
        assert_eq!(d["file_path"], "abc.pdf");
        let del = run(&c, "health.documents.delete", json!({ "id": id }));
        assert_eq!(del["file_path"], "abc.pdf");
        run(&c, "health.documents.delete", json!({ "id": 4 }));
        assert_eq!(run(&c, "health.documents.list", json!({ "q": "spalla" })).as_array().unwrap().len(), 1);
        assert!(fails(&c, "health.documents.save", json!({ "title": "", "kind": "Referto", "date": "2026-12-02" })).contains("nome"));
        assert!(fails(&c, "health.documents.save", json!({ "title": "X", "kind": "Referto", "date": "02/12/2026" })).contains("data"));
    }

    #[test]
    fn shares_are_logged_and_revoked() {
        let c = demo();
        let d = run(&c, "health.documents.get", json!({ "id": 1 }));
        assert_eq!(d["shares"].as_array().unwrap().len(), 0);
        let s1 = run(&c, "health.shares.add", json!({ "document_id": 1, "recipient": "Studio A", "channel": "Condivisione del sistema", "at": "2026-12-04T17:20:00" }))["id"].as_i64().unwrap();
        run(&c, "health.shares.add", json!({ "document_id": 1, "recipient": "Altro", "channel": "Condivisione del sistema", "at": "2026-12-04T17:21:00" }));
        let l = run(&c, "health.documents.list", json!({ "q": "Visita di controllo" }));
        assert_eq!(l[0]["shared"], 2);
        run(&c, "health.shares.revoke", json!({ "id": s1, "at": "2026-12-05T08:00:00" }));
        let d = run(&c, "health.documents.get", json!({ "id": 1 }));
        let sh = d["shares"].as_array().unwrap();
        assert_eq!(sh.iter().find(|x| x["id"] == s1).unwrap()["revoked_at"], "2026-12-05T08:00:00");
        // Una revoca ripetuta non cambia la data.
        run(&c, "health.shares.revoke", json!({ "id": s1, "at": "2026-12-06T08:00:00" }));
        let again = run(&c, "health.documents.get", json!({ "id": 1 }));
        assert_eq!(again["shares"].as_array().unwrap().iter().find(|x| x["id"] == s1).unwrap()["revoked_at"], "2026-12-05T08:00:00");
        let r = run(&c, "health.shares.revoke_all", json!({ "document_id": 1 }));
        assert_eq!(r["revoked"], 1);
        assert_eq!(run(&c, "health.documents.list", json!({ "q": "Visita di controllo" }))[0]["shared"], 0);
    }

    #[test]
    fn measurement_series_and_validation() {
        let c = demo();
        let s = run(&c, "health.measurements.series", json!({ "kind": "weight" }));
        let pts = s["points"].as_array().unwrap();
        assert_eq!(pts.len(), 5);
        assert_eq!(pts[0]["at"], "2026-11-06T07:10:00");
        assert_eq!(pts[4]["value"], 78.0);
        assert_eq!(s["latest"]["at"], "2026-12-04T07:10:00");
        assert_eq!(s["unit"], "kg");
        assert_eq!(s["count"], 5);
        let two = run(&c, "health.measurements.series", json!({ "kind": "weight", "limit": 2 }));
        assert_eq!(two["points"].as_array().unwrap().len(), 2);
        assert_eq!(two["count"], 5);
        let empty = run(&c, "health.measurements.series", json!({ "kind": "glucose" }));
        assert_eq!(empty["points"].as_array().unwrap().len(), 0);
        assert_eq!(empty["unit"], "mg/dL");
        assert!(empty["latest"].is_null());
        assert!(fails(&c, "health.measurements.save", json!({ "kind": "weight", "value": 0, "at": "2026-12-04T08:00:00" })).contains("maggiore di zero"));
        assert!(fails(&c, "health.measurements.save", json!({ "kind": "pressure", "value": 120, "at": "2026-12-04T08:00:00" })).contains("due valori"));
    }

    #[test]
    fn measurement_add_edit_delete() {
        let c = demo();
        let id = run(&c, "health.measurements.save", json!({ "kind": "glucose", "value": 92.0, "at": "2026-12-04T09:00:00", "note": "A digiuno" }))["id"].as_i64().unwrap();
        let l = run(&c, "health.measurements.list", json!({ "kind": "glucose" }));
        assert_eq!(l[0]["unit"], "mg/dL");
        assert_eq!(l[0]["source"], "manual");
        run(&c, "health.measurements.save", json!({ "id": id, "kind": "glucose", "value": 95.0, "at": "2026-12-04T09:00:00" }));
        assert_eq!(run(&c, "health.measurements.list", json!({ "kind": "glucose" }))[0]["value"], 95.0);
        run(&c, "health.measurements.delete", json!({ "id": id }));
        assert_eq!(run(&c, "health.measurements.list", json!({ "kind": "glucose" })).as_array().unwrap().len(), 0);
        let lat = run(&c, "health.measurements.latest", json!({}));
        assert!(lat.as_array().unwrap().iter().any(|m| m["kind"] == "weight" && m["value"] == 78.0));
    }

    #[test]
    fn apple_health_import_skips_duplicates() {
        let c = demo();
        let items = json!({ "items": [
            { "kind": "weight", "value": 77.9, "at": "2026-12-05T07:00:00" },
            { "kind": "weight", "value": 78.0, "at": "2026-12-04T07:10:00" },
            { "kind": "pressure", "value": 119.0, "value2": 77.0, "at": "2026-12-05T08:00:00" } ] });
        let r = run(&c, "health.measurements.import", items.clone());
        assert_eq!((r["added"].as_i64().unwrap(), r["skipped"].as_i64().unwrap()), (2, 1));
        let r = run(&c, "health.measurements.import", items);
        assert_eq!((r["added"].as_i64().unwrap(), r["skipped"].as_i64().unwrap()), (0, 3));
        let w = run(&c, "health.measurements.series", json!({ "kind": "weight", "limit": 1 }));
        assert_eq!(w["latest"]["source"], "apple_health");
        assert_eq!(w["latest"]["value"], 77.9);
        // Stessa massima e stessa ora, minima diversa: è un'altra misura.
        let r = run(&c, "health.measurements.import", json!({ "items": [{ "kind": "pressure", "value": 119.0, "value2": 85.0, "at": "2026-12-05T08:00:00" }] }));
        assert_eq!((r["added"].as_i64().unwrap(), r["skipped"].as_i64().unwrap()), (1, 0));
        assert!(fails(&c, "health.measurements.import", json!({})).contains("items"));
    }

    #[test]
    fn apple_health_import_after_a_trip_and_with_a_bad_value() {
        let c = demo();
        let go = |items: Value| { let r = run(&c, "health.measurements.import", json!({ "items": items })); [&r["added"], &r["skipped"], &r["refused"]].map(|n| n.as_i64().unwrap()) };
        assert_eq!(go(json!([{ "kind": "heart_rate", "value": 61.0, "at": "2026-12-05T13:00:00" }])), [1, 0, 0]);
        // La stessa misura, letta sei ore più a ovest.
        assert_eq!(go(json!([{ "kind": "heart_rate", "value": 61.0, "at": "2026-12-05T07:00:00", "same_at": ["2026-12-05T13:00:00"] }])), [0, 1, 0]);
        // Un valore diverso è un'altra misura, e così una scritta a mano alla stessa ora.
        assert_eq!(go(json!([{ "kind": "heart_rate", "value": 62.0, "at": "2026-12-05T07:00:00", "same_at": ["2026-12-05T13:00:00"] }])), [1, 0, 0]);
        run(&c, "health.measurements.save", json!({ "kind": "glucose", "value": 92.0, "at": "2026-12-05T13:00:00" }));
        assert_eq!(go(json!([{ "kind": "glucose", "value": 92.0, "at": "2026-12-05T07:00:00", "same_at": ["2026-12-05T13:00:00"] }])), [1, 0, 0]);
        // Due misure uguali dello stesso giro entrano tutte e due, anche a sei ore esatte.
        assert_eq!(go(json!([{ "kind": "spo2", "value": 98.0, "at": "2026-12-06T13:00:00" }, { "kind": "spo2", "value": 98.0, "at": "2026-12-06T07:00:00", "same_at": ["2026-12-06T13:00:00"] }])), [2, 0, 0]);
        // Un valore a zero si salta e si conta: gli altri entrano.
        assert_eq!(go(json!([{ "kind": "weight", "value": 0.0, "at": "2026-12-07T07:00:00" }, { "kind": "weight", "value": 77.5, "at": "2026-12-07T07:10:00" }])), [1, 0, 1]);
    }

    #[test]
    fn journal_crud() {
        let c = demo();
        assert_eq!(run(&c, "health.journal.list", json!({})).as_array().unwrap().len(), 2);
        let id = run(&c, "health.journal.save", json!({ "text": "Ho dormito bene", "at": "2026-12-04T08:00:00" }))["id"].as_i64().unwrap();
        run(&c, "health.journal.save", json!({ "id": id, "text": "Ho dormito molto bene" }));
        let l = run(&c, "health.journal.list", json!({}));
        assert_eq!(l[0]["text"], "Ho dormito molto bene");
        assert_eq!(l[0]["at"], "2026-12-04T08:00:00");
        run(&c, "health.journal.delete", json!({ "id": id }));
        assert_eq!(run(&c, "health.journal.list", json!({})).as_array().unwrap().len(), 2);
        assert!(fails(&c, "health.journal.save", json!({ "text": "  " })).contains("Scrivi"));
    }

    #[test]
    fn agenda_merges_appointments_and_deadlines() {
        let c = demo();
        let a = run(&c, "health.agenda", json!({ "now": NOW }));
        let titles: Vec<&str> = a.as_array().unwrap().iter().map(|x| x["title"].as_str().unwrap()).collect();
        assert_eq!(titles, ["Visita di controllo", "Certificato sportivo", "Richiamo antitetanico", "Controllo dentista"]);
        assert_eq!(a[0]["type"], "appointment");
        assert_eq!(a[1]["remind_days"], 30);
        assert_eq!(a[2]["precision"], "month");
        assert_eq!(a[3]["when"], "");
    }

    #[test]
    fn repeating_deadline_creates_next() {
        let c = demo();
        let list = run(&c, "health.deadlines.list", json!({}));
        assert_eq!(list[0]["title"], "Certificato sportivo");
        assert_eq!(list[2]["due"], "", "le scadenze senza data stanno in fondo");
        let id = list[0]["id"].clone();
        run(&c, "health.deadlines.done", json!({ "id": id, "date": "2027-03-10" }));
        let after = run(&c, "health.deadlines.list", json!({}));
        assert!(after.as_array().unwrap().iter().any(|d| d["due"] == "2028-03-12" && d["done_at"].is_null()));
        assert!(after.as_array().unwrap().iter().any(|d| d["done_at"] == "2027-03-10"));
        // Riaprirla la rimette in elenco.
        run(&c, "health.deadlines.reopen", json!({ "id": id }));
        assert!(run(&c, "health.deadlines.list", json!({})).as_array().unwrap().iter().filter(|d| d["done_at"].is_null()).count() >= 4);
        // Segnata fatta di nuovo, la successiva resta una sola.
        let next = || run(&c, "health.deadlines.list", json!({})).as_array().unwrap().iter().filter(|d| d["due"] == "2028-03-12").count();
        run(&c, "health.deadlines.done", json!({ "id": id, "date": "2027-03-11" }));
        assert_eq!(next(), 1);
        // Nemmeno se la successiva è già stata fatta.
        let second = run(&c, "health.deadlines.list", json!({})).as_array().unwrap().iter().find(|d| d["due"] == "2028-03-12").unwrap()["id"].clone();
        run(&c, "health.deadlines.done", json!({ "id": second, "date": "2028-03-10" }));
        run(&c, "health.deadlines.reopen", json!({ "id": id }));
        run(&c, "health.deadlines.done", json!({ "id": id, "date": "2028-03-11" }));
        assert_eq!(next(), 1);
    }

    #[test]
    fn deadline_without_date_and_month_precision() {
        let c = demo();
        let list = run(&c, "health.deadlines.list", json!({}));
        let dentist = list.as_array().unwrap().iter().find(|d| d["title"] == "Controllo dentista").unwrap().clone();
        // Aggiungere la data; poi segnarla fatta non crea la successiva (non si ripete).
        run(&c, "health.deadlines.save", json!({ "id": dentist["id"], "title": "Controllo dentista", "kind": "Controllo", "due": "2027-01-18", "remind_days": 7 }));
        let s = run(&c, "health.overview", json!({ "date": "2026-12-04", "now": NOW }));
        assert_eq!(s["next_deadline"]["title"], "Controllo dentista");
        run(&c, "health.deadlines.done", json!({ "id": dentist["id"], "date": "2027-01-18" }));
        assert_eq!(run(&c, "health.deadlines.list", json!({})).as_array().unwrap().len(), 3);
        // Senza data si può segnare fatta senza errori.
        let id = run(&c, "health.deadlines.save", json!({ "title": "Visita oculistica", "kind": "Controllo" }))["id"].clone();
        run(&c, "health.deadlines.done", json!({ "id": id, "date": "2026-12-05" }));
        run(&c, "health.deadlines.delete", json!({ "id": id }));
        assert!(fails(&c, "health.deadlines.save", json!({ "title": "X", "kind": "Controllo", "due": "tra poco" })).contains("data"));
        assert!(fails(&c, "health.deadlines.save", json!({ "title": "", "kind": "Controllo" })).contains("titolo"));
    }

    #[test]
    fn consent_sign_and_revoke_are_logged() {
        let c = demo();
        let g = run(&c, "health.consents.get", json!({ "id": 1 }));
        assert_eq!(g["status"], "pending");
        assert_eq!(g["policy_version"], 2);
        // Senza voci non si firma.
        assert!(fails(&c, "health.consents.sign", json!({ "id": 1, "scopes": "" })).contains("almeno una voce"));
        run(&c, "health.consents.sign", json!({ "id": 1, "scopes": "measures,documents", "doc_ids": "1", "signature": "[[0,0],[5,5]]", "at": "2026-12-04T17:20:00" }));
        let g = run(&c, "health.consents.get", json!({ "id": 1 }));
        assert_eq!(g["status"], "signed");
        assert_eq!(g["signed_at"], "2026-12-04T17:20:00");
        assert_eq!(g["documents"][0]["title"], "Visita di controllo");
        assert_eq!(g["log"][0]["event"], "signed");
        assert_eq!(g["log"][0]["detail"], "Firma sul telefono (dimostrativa) · informativa v. 2");
        // Il documento scelto risulta condiviso con Studio A.
        let d = run(&c, "health.documents.get", json!({ "id": 1 }));
        assert_eq!(d["shares"][0]["recipient"], "Studio A");
        assert!(d["shares"][0]["revoked_at"].is_null());
        assert_eq!(run(&c, "health.overview", json!({ "date": "2026-12-04" }))["active_consents"], 1);
        run(&c, "health.consents.revoke", json!({ "id": 1, "reason": "prova", "at": "2026-12-05T10:00:00" }));
        let g = run(&c, "health.consents.get", json!({ "id": 1 }));
        assert_eq!(g["status"], "revoked");
        assert_eq!(g["log"].as_array().unwrap().len(), 3);
        // Firma e registro restano; l'accesso al documento finisce.
        assert_eq!(g["signature"], "[[0,0],[5,5]]");
        let d = run(&c, "health.documents.get", json!({ "id": 1 }));
        assert_eq!(d["shares"][0]["revoked_at"], "2026-12-05T10:00:00");
        assert_eq!(run(&c, "health.overview", json!({ "date": "2026-12-04" }))["active_consents"], 0);
        // Si può firmare di nuovo: torna attivo.
        run(&c, "health.consents.sign", json!({ "id": 1, "scopes": "measures" }));
        assert_eq!(run(&c, "health.consents.get", json!({ "id": 1 }))["status"], "signed");
    }

    #[test]
    fn consent_scopes_change_is_logged_and_syncs_documents() {
        let c = demo();
        assert!(fails(&c, "health.consents.set_scopes", json!({ "id": 1, "scopes": "measures" })).contains("non è attivo"));
        run(&c, "health.consents.sign", json!({ "id": 1, "scopes": "measures,documents", "doc_ids": "1,2" }));
        run(&c, "health.consents.set_scopes", json!({ "id": 1, "scopes": "measures,documents", "doc_ids": "2" }));
        assert_eq!(run(&c, "health.documents.get", json!({ "id": 1 }))["shares"][0]["revoked_at"].is_null(), false);
        assert!(run(&c, "health.documents.get", json!({ "id": 2 }))["shares"][0]["revoked_at"].is_null());
        assert!(fails(&c, "health.consents.set_scopes", json!({ "id": 1, "scopes": "" })).contains("almeno una voce"));
        let g = run(&c, "health.consents.get", json!({ "id": 1 }));
        assert_eq!(g["log"][0]["event"], "scopes");
        assert_eq!(g["log"].as_array().unwrap().len(), 3);
    }

    #[test]
    fn consent_new_and_delete() {
        let c = demo();
        let id = run(&c, "health.consents.save", json!({ "counterpart": "Studio D", "role": "fisioterapista", "policy_version": 1 }))["id"].as_i64().unwrap();
        let l = run(&c, "health.consents.list", json!({}));
        assert_eq!(l.as_array().unwrap().len(), 2);
        assert_eq!(run(&c, "health.consents.get", json!({ "id": id }))["role"], "fisioterapista");
        run(&c, "health.consents.sign", json!({ "id": id, "scopes": "diary" }));
        assert!(fails(&c, "health.consents.delete", json!({ "id": id })).contains("revoca"));
        run(&c, "health.consents.revoke", json!({ "id": id }));
        run(&c, "health.consents.delete", json!({ "id": id }));
        assert_eq!(run(&c, "health.consents.list", json!({})).as_array().unwrap().len(), 1);
        assert!(fails(&c, "health.consents.save", json!({ "counterpart": " " })).contains("a chi"));
    }

    #[test]
    fn demo_export_import_round_trip() {
        let c = demo();
        let dump = run(&c, "system.export_all", json!({}));
        let c2 = store::open(":memory:").unwrap();
        run(&c2, "system.import_all", dump);
        let o = run(&c2, "health.overview", json!({ "date": "2026-12-04", "now": NOW }));
        assert_eq!(o["documents_count"], 12);
        assert_eq!(o["next_appointment"]["starts_at"], "2026-12-10T16:00:00");
        // Anche il registro degli accessi viaggia con l'esportazione.
        assert_eq!(run(&c2, "health.access_log.list", json!({})).as_array().unwrap().len(), 1);
    }

    #[test]
    fn search_puts_title_matches_first() {
        let c = demo();
        let l = run(&c, "health.documents.list", json!({ "q": "analisi" }));
        let got: Vec<(&str, &str)> = l.as_array().unwrap().iter().map(|d| (d["title"].as_str().unwrap(), d["date"].as_str().unwrap())).collect();
        assert_eq!(got, [("Analisi del sangue", "2026-10-03"), ("Analisi del sangue", "2025-04-14"), ("Richiesta di analisi", "2026-02-10")]);
        assert!(l[2]["facility"].is_null());
    }

    #[test]
    fn access_log_records_every_exit_and_revocation() {
        let c = demo();
        // Dati di prova: solo la copia al fisioterapista; nulla per Studio A (s8 dice «Nessun accesso»).
        let all = run(&c, "health.access_log.list", json!({}));
        assert_eq!(all.as_array().unwrap().len(), 1);
        assert_eq!(all[0]["who"], "Fisioterapista");
        assert_eq!(run(&c, "health.access_log.list", json!({ "who": "Studio A" })).as_array().unwrap().len(), 0);

        // Firma: una riga sola, anche con più documenti.
        run(&c, "health.consents.sign", json!({ "id": 1, "scopes": "measures,documents", "doc_ids": "1,2", "at": "2026-12-04T17:20:00" }));
        let a = run(&c, "health.access_log.list", json!({ "who": "Studio A" }));
        assert_eq!(a.as_array().unwrap().len(), 1);
        assert_eq!(a[0]["event"], "consent_signed");
        assert_eq!(a[0]["at"], "2026-12-04T17:20:00");
        assert_eq!(a[0]["what"], "peso, misure e 2 documenti scelti");
        assert_eq!(a[0]["detail"], "informativa v. 2");

        run(&c, "health.consents.set_scopes", json!({ "id": 1, "scopes": "measures,documents", "doc_ids": "1", "at": "2026-12-04T18:00:00" }));
        assert_eq!(run(&c, "health.access_log.list", json!({ "who": "Studio A", "limit": 1 }))[0]["what"], "peso, misure e il documento scelto");

        // Copia inviata e revoca della condivisione.
        let sh = run(&c, "health.shares.add", json!({ "document_id": 3, "recipient": "Copia inviata", "channel": "Mail", "at": "2026-12-05T08:00:00" }))["id"].clone();
        let l = run(&c, "health.access_log.list", json!({ "limit": 1 }));
        assert_eq!((l[0]["event"].as_str().unwrap(), l[0]["what"].as_str().unwrap(), l[0]["detail"].as_str().unwrap()), ("document_shared", "Certificato sportivo", "Mail"));
        run(&c, "health.shares.revoke", json!({ "id": sh, "at": "2026-12-05T08:10:00" }));
        run(&c, "health.shares.revoke", json!({ "id": sh, "at": "2026-12-05T08:20:00" }));
        let revs: Vec<Value> = run(&c, "health.access_log.list", json!({})).as_array().unwrap().iter().filter(|e| e["event"] == "share_revoked").cloned().collect();
        assert_eq!(revs.len(), 1, "una revoca ripetuta non si registra due volte");
        run(&c, "health.shares.revoke_all", json!({ "document_id": 5, "recipient": "Fisioterapista", "at": "2026-12-05T09:00:00" }));
        assert_eq!(run(&c, "health.access_log.list", json!({ "who": "Fisioterapista", "limit": 1 }))[0]["event"], "share_revoked");

        // PDF esportato (lo registra l'app dopo l'invio).
        run(&c, "health.access_log.add", json!({ "event": "pdf_exported", "what": "Riepilogo visita del 10/12/2026", "detail": "Mail", "at": "2026-12-05T10:00:00" }));
        assert_eq!(run(&c, "health.access_log.list", json!({ "limit": 1 }))[0]["event"], "pdf_exported");
        assert!(fails(&c, "health.access_log.add", json!({ "event": "consent_signed", "what": "x" })).contains("PDF"));
        assert!(fails(&c, "health.access_log.add", json!({ "event": "pdf_exported", "what": " " })).contains("what"));

        // Revoca del consenso: registrata; il registro resta anche se il consenso si toglie.
        run(&c, "health.consents.revoke", json!({ "id": 1, "at": "2026-12-06T09:30:00" }));
        let a = run(&c, "health.access_log.list", json!({ "who": "Studio A" }));
        assert_eq!(a[0]["event"], "consent_revoked");
        assert_eq!(a[0]["what"], "peso, misure e il documento scelto");
        run(&c, "health.consents.delete", json!({ "id": 1 }));
        run(&c, "health.documents.delete", json!({ "id": 3 }));
        assert_eq!(run(&c, "health.access_log.list", json!({ "who": "Studio A" })).as_array().unwrap().len(), 3);
        assert_eq!(run(&c, "health.access_log.list", json!({})).as_array().unwrap().len(), 8);
    }

    #[test]
    fn access_log_migration_backfills_existing_data() {
        let path = std::env::temp_dir().join(format!("wc-health-mig-{}.sqlite", std::process::id()));
        let p = path.to_str().unwrap();
        {
            let c = store::open(p).unwrap();
            dispatch(&c, "system.load_demo", &json!({})).unwrap();
            run(&c, "health.consents.sign", json!({ "id": 1, "scopes": "measures", "at": "2026-12-04T17:20:00" }));
            // Come un archivio di prima: senza registro e senza la migrazione 3.
            c.execute_batch("DROP TABLE access_log; DELETE FROM migrations WHERE area = 'health' AND version = 3;").unwrap();
        }
        let c = store::open(p).unwrap();
        let l = run(&c, "health.access_log.list", json!({}));
        let events: Vec<&str> = l.as_array().unwrap().iter().map(|e| e["event"].as_str().unwrap()).collect();
        assert_eq!(events, ["consent_signed", "document_shared"]);
        assert_eq!(l[0]["who"], "Studio A");
        drop(c);
        for ext in ["", "-wal", "-shm"] {
            let _ = std::fs::remove_file(format!("{p}{ext}"));
        }
    }

    #[test]
    fn scopes_text_reads_like_the_design() {
        assert_eq!(super::scopes_text("measures", 0), "peso e misure");
        assert_eq!(super::scopes_text("measures,documents", 1), "peso, misure e il documento scelto");
        assert_eq!(super::scopes_text("diary", 0), "il diario alimentare");
        assert_eq!(super::scopes_text("", 0), "nulla");
    }

    #[test]
    fn unknown_command_is_an_error() {
        let c = demo();
        assert!(fails(&c, "health.nope", json!({})).contains("health.nope"));
    }
    #[test]
    fn wrong_ids_and_values_are_refused() {
        let c = demo();
        for cmd in ["documents.delete", "appointments.delete", "prep.toggle", "prep.delete", "measurements.delete", "journal.delete", "deadlines.delete", "deadlines.reopen", "shares.revoke"] {
            assert!(dispatch(&c, &format!("health.{cmd}"), &json!({ "id": 999 })).is_err(), "{cmd}");
        }
        fails(&c, "health.documents.save", json!({ "title": "X", "kind": "Referto", "date": "2026-01-01", "file_path": "../x.pdf" }));
        fails(&c, "health.measurements.save", json!({ "kind": "altro", "value": 1.0, "at": "2026-12-04T10:00:00" }));
        fails(&c, "health.deadlines.save", json!({ "title": "X", "kind": "Altro", "due": "2026-12-04", "repeat_months": 0 }));
        fails(&c, "health.consents.sign", json!({ "id": 1, "scopes": "documents", "doc_ids": "999" }));
        // Un'importazione a cui manca un campo non lascia nulla.
        let before = run(&c, "health.measurements.list", json!({})).as_array().unwrap().len();
        fails(&c, "health.measurements.import", json!({ "items": [{ "kind": "weight", "value": 70.0, "at": "2026-12-01T08:00:00" }, { "kind": "weight", "at": "2026-12-01T09:00:00" }] }));
        assert_eq!(run(&c, "health.measurements.list", json!({})).as_array().unwrap().len(), before);
        run(&c, "health.consents.sign", json!({ "id": 1, "scopes": "measures" }));
        fails(&c, "health.consents.sign", json!({ "id": 1, "scopes": "measures" }));
        run(&c, "health.consents.revoke", json!({ "id": 1 }));
        fails(&c, "health.consents.revoke", json!({ "id": 1 }));
    }

    #[test]
    fn preview_writes_nothing_and_revoked_documents_leave_the_consent() {
        let c = demo();
        let p = run(&c, "health.documents.delete", json!({ "id": 5, "preview": true }));
        assert_eq!((p["preview"].clone(), p["active_shares"].clone()), (json!(true), json!(1)));
        run(&c, "health.documents.get", json!({ "id": 5 }));
        run(&c, "health.consents.sign", json!({ "id": 1, "scopes": "documents", "doc_ids": "1,2" }));
        let p = run(&c, "health.consents.revoke", json!({ "id": 1, "preview": true }));
        assert_eq!(p["documents_revoked"], 2);
        assert_eq!(run(&c, "health.consents.get", json!({ "id": 1 }))["status"], "signed");
        run(&c, "health.shares.revoke_all", json!({ "document_id": 1, "recipient": "Studio A" }));
        assert_eq!(run(&c, "health.consents.get", json!({ "id": 1 }))["doc_ids"], "2");
        run(&c, "health.documents.delete", json!({ "id": 2 }));
        assert_eq!(run(&c, "health.access_log.list", json!({ "who": "Studio A" }))[0]["detail"], "Documento eliminato");
        fails(&c, "health.consents.revoke", json!({ "id": 1, "at": "ieri" }));
        assert_eq!(run(&c, "health.consents.get", json!({ "id": 1 }))["doc_ids"], "");
        let s = run(&c, "health.appointments.summary", json!({ "id": 1 }));
        assert_eq!(s["measures"][0]["kind"], "weight");
    }

}
