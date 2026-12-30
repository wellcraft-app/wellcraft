//! M2, modalità professionista in locale. Clienti, piani da validare, agenda e note private.
//!
//! Le tabelle di quest'area **restano sul dispositivo**: non entrano nella sincronizzazione fra i dispositivi
//! della persona (`LOCAL_ONLY`, letto da `sync` e da `store`), non escono con `system.export_all`, non si
//! sostituiscono con `system.import_all`, non si esportano in CSV e i comandi `pro.*` sono tutti in `WITHHELD`
//! dell'MCP. Cosa passa al cliente lo decide solo `pro_exchange` (un elenco di campi, mai le note).
//!
//! Niente salvataggi distruttivi: nessun comando cancella. Un cliente si archivia, un piano rifiutato resta,
//! una correzione conserva il testo originale e ogni decisione finisce nel registro `pro_plan_reviews`.
//! Niente di qui interpreta valori medici: i piani sono testo scritto da una persona o dalla sua IA.

use crate::store::{opt_i, opt_s, row, rows, s};
use crate::{Area, CoreError, CoreResult};
use rusqlite::Connection;
use serde_json::{json, Value};

pub const AREA: Area = Area {
    name: "pro",
    migrations: &[
        "CREATE TABLE pro_profile (id INTEGER PRIMARY KEY CHECK (id = 1), name TEXT NOT NULL, title TEXT);
         CREATE TABLE pro_clients (
           id INTEGER PRIMARY KEY,
           name TEXT NOT NULL,
           goal TEXT,
           since TEXT,
           status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','archived')),
           invented INTEGER NOT NULL DEFAULT 0,
           created_at TEXT NOT NULL
         );
         CREATE TABLE pro_plans (
           id INTEGER PRIMARY KEY,
           client_id INTEGER NOT NULL REFERENCES pro_clients(id),
           kind TEXT NOT NULL CHECK (kind IN ('training','nutrition','other')),
           title TEXT NOT NULL,
           body TEXT NOT NULL,
           original_body TEXT,
           written_by TEXT NOT NULL,
           written_at TEXT NOT NULL,
           ref TEXT,
           review TEXT NOT NULL DEFAULT 'unreviewed' CHECK (review IN ('unreviewed','approved','corrected','rejected')),
           reviewed_by TEXT,
           reviewed_at TEXT,
           review_note TEXT
         );
         CREATE TABLE pro_plan_reviews (
           id INTEGER PRIMARY KEY,
           plan_id INTEGER NOT NULL REFERENCES pro_plans(id),
           decision TEXT NOT NULL CHECK (decision IN ('approved','corrected','rejected')),
           reviewed_by TEXT NOT NULL,
           reviewed_at TEXT NOT NULL,
           note TEXT,
           body_before TEXT NOT NULL,
           body_after TEXT NOT NULL
         );
         CREATE TABLE pro_notes (
           id INTEGER PRIMARY KEY,
           client_id INTEGER NOT NULL REFERENCES pro_clients(id),
           text TEXT NOT NULL,
           created_at TEXT NOT NULL,
           replaces INTEGER REFERENCES pro_notes(id),
           superseded INTEGER NOT NULL DEFAULT 0
         );
         CREATE TABLE pro_agenda (
           id INTEGER PRIMARY KEY,
           client_id INTEGER REFERENCES pro_clients(id),
           title TEXT NOT NULL,
           starts_at TEXT NOT NULL,
           minutes INTEGER NOT NULL DEFAULT 60,
           kind TEXT,
           place TEXT,
           note TEXT,
           status TEXT NOT NULL DEFAULT 'scheduled' CHECK (status IN ('scheduled','done','cancelled'))
         );
         CREATE TABLE pro_exchange_log (
           id INTEGER PRIMARY KEY,
           at TEXT NOT NULL,
           direction TEXT NOT NULL CHECK (direction IN ('out','in')),
           client_id INTEGER REFERENCES pro_clients(id),
           summary TEXT NOT NULL
         );
         CREATE TABLE plan_validations (
           id INTEGER PRIMARY KEY,
           ref TEXT NOT NULL,
           kind TEXT NOT NULL,
           title TEXT NOT NULL,
           outcome TEXT NOT NULL CHECK (outcome IN ('approved','corrected','rejected')),
           reviewed_by TEXT NOT NULL,
           reviewed_at TEXT NOT NULL,
           note TEXT,
           body TEXT NOT NULL,
           received_at TEXT NOT NULL,
           UNIQUE (ref, reviewed_at)
         );",
    ],
    tables: &["pro_profile", "pro_clients", "pro_plans", "pro_plan_reviews", "pro_notes", "pro_agenda", "pro_exchange_log", "plan_validations"],
    handle,
    summary,
    seed_demo,
};

/// Tabelle che non lasciano mai il dispositivo: né sincronizzazione, né esportazione intera, né CSV.
pub const LOCAL_ONLY: &[&str] = &["pro_profile", "pro_clients", "pro_plans", "pro_plan_reviews", "pro_notes", "pro_agenda", "pro_exchange_log"];

pub(crate) fn now() -> String {
    chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string()
}

fn at(a: &Value) -> String {
    opt_s(a, "at").unwrap_or_else(now)
}

fn invalid(text: &str) -> CoreError {
    CoreError::new("invalid_argument", text)
}

fn parse_dt(t: &str) -> Option<chrono::NaiveDateTime> {
    chrono::NaiveDateTime::parse_from_str(t, "%Y-%m-%dT%H:%M:%S")
        .or_else(|_| chrono::NaiveDateTime::parse_from_str(t, "%Y-%m-%dT%H:%M"))
        .ok()
}

fn parse_date(t: &str) -> bool {
    chrono::NaiveDate::parse_from_str(t, "%Y-%m-%d").is_ok()
}

fn text(a: &Value, k: &str) -> CoreResult<String> {
    let v = s(a, k)?.trim();
    if v.is_empty() { Err(CoreError::arg(k)) } else { Ok(v.to_string()) }
}

/// «Visto da Anna Rossi il 12/12/2026»: la riga che vede il cliente.
pub fn seen_label(by: &str, at: &str) -> String {
    let d = at.get(..10).and_then(|d| chrono::NaiveDate::parse_from_str(d, "%Y-%m-%d").ok());
    match d {
        Some(d) => format!("Visto da {by} il {}", d.format("%d/%m/%Y")),
        None => format!("Visto da {by}"),
    }
}

pub fn outcome_label(review: &str) -> &'static str {
    [("approved", "Approvato"), ("corrected", "Corretto"), ("rejected", "Non approvato")]
        .iter()
        .find(|(k, _)| *k == review)
        .map_or("Da validare", |(_, l)| l)
}

/// Ogni comando è atomico; con `"preview": true` fa gli stessi controlli e non salva.
fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    let preview = a["preview"].as_bool() == Some(true);
    conn.execute_batch("SAVEPOINT pro")?;
    let out = match a.get("at").filter(|t| !t.is_null()) {
        Some(t) if t.as_str().and_then(parse_dt).is_none() => Err(invalid("La data o l'ora non è valida.")),
        _ => run(conn, cmd, a),
    };
    if preview || out.is_err() {
        conn.execute_batch("ROLLBACK TO pro")?;
    }
    conn.execute_batch("RELEASE pro")?;
    out.map(|mut v| {
        if preview && v.is_object() {
            v["preview"] = json!(true);
        }
        v
    })
}

fn profile(conn: &Connection) -> CoreResult<Option<Value>> {
    Ok(rows(conn, "SELECT name, title FROM pro_profile WHERE id = 1", [])?.into_iter().next())
}

fn client_exists(conn: &Connection, id: i64) -> CoreResult<()> {
    row(conn, "SELECT id FROM pro_clients WHERE id = ?1", [id], "cliente").map(|_| ())
}

fn plan_json(mut p: Value) -> Value {
    let review = p["review"].as_str().unwrap_or("unreviewed").to_string();
    p["outcome_label"] = json!(outcome_label(&review));
    p["seen_label"] = match (p["reviewed_by"].as_str(), p["reviewed_at"].as_str()) {
        (Some(by), Some(at)) if review != "unreviewed" => json!(seen_label(by, at)),
        _ => Value::Null,
    };
    p
}

const PLAN_COLS: &str = "p.id, p.client_id, c.name AS client_name, p.kind, p.title, p.body, p.original_body, p.written_by, p.written_at, p.ref, p.review, p.reviewed_by, p.reviewed_at, p.review_note";

fn plans(conn: &Connection, client: Option<i64>, review: Option<&str>) -> CoreResult<Vec<Value>> {
    let mut sql = format!("SELECT {PLAN_COLS} FROM pro_plans p JOIN pro_clients c ON c.id = p.client_id WHERE 1=1");
    let mut args: Vec<rusqlite::types::Value> = vec![];
    if let Some(c) = client {
        args.push(c.into());
        sql += &format!(" AND p.client_id = ?{}", args.len());
    }
    if let Some(r) = review {
        args.push(r.to_string().into());
        sql += &format!(" AND p.review = ?{}", args.len());
    }
    sql += " ORDER BY (p.review = 'unreviewed') DESC, p.written_at DESC, p.id DESC";
    Ok(rows(conn, &sql, rusqlite::params_from_iter(args))?.into_iter().map(plan_json).collect())
}

fn check_review_filter(r: &str) -> CoreResult<()> {
    if ["unreviewed", "approved", "corrected", "rejected"].contains(&r) { Ok(()) } else { Err(CoreError::arg("review")) }
}

pub(crate) fn run_pub(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    run(conn, cmd, a)
}

fn run(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        // → { name, title } oppure { profile: null }
        "profile.get" => Ok(json!({ "profile": profile(conn)? })),
        // { name!, title? } → il nome di chi valida: finisce in «Visto da …»
        "profile.set" => {
            let name = text(a, "name")?;
            conn.execute(
                "INSERT INTO pro_profile (id, name, title) VALUES (1, ?1, ?2) ON CONFLICT(id) DO UPDATE SET name = excluded.name, title = excluded.title",
                (&name, opt_s(a, "title")),
            )?;
            Ok(json!({ "profile": profile(conn)? }))
        }
        // { status?: active|archived } → [cliente + da_validare, prossimo appuntamento]
        "clients.list" => {
            let status = opt_s(a, "status");
            if let Some(st) = &status {
                if !["active", "archived"].contains(&st.as_str()) {
                    return Err(CoreError::arg("status"));
                }
            }
            let list = rows(
                conn,
                "SELECT c.id, c.name, c.goal, c.since, c.status, c.invented,
                   (SELECT COUNT(*) FROM pro_plans p WHERE p.client_id = c.id AND p.review = 'unreviewed') AS to_review,
                   (SELECT COUNT(*) FROM pro_plans p WHERE p.client_id = c.id) AS plans,
                   (SELECT MIN(g.starts_at) FROM pro_agenda g WHERE g.client_id = c.id AND g.status = 'scheduled' AND g.starts_at >= ?2) AS next_at
                 FROM pro_clients c WHERE (?1 IS NULL OR c.status = ?1) ORDER BY c.status, c.name COLLATE NOCASE",
                (status, now()),
            )?;
            Ok(json!({ "clients": list }))
        }
        // { id?, name!, goal?, since?, status?, invented? } → il cliente. Con `id` si cambia, mai si cancella.
        "clients.save" => {
            let name = text(a, "name")?;
            let status = opt_s(a, "status").unwrap_or_else(|| "active".into());
            if !["active", "archived"].contains(&status.as_str()) {
                return Err(CoreError::arg("status"));
            }
            if let Some(d) = opt_s(a, "since") {
                if !parse_date(&d) {
                    return Err(invalid("La data di inizio non è valida (AAAA-MM-GG)."));
                }
            }
            let id = if let Some(id) = opt_i(a, "id") {
                client_exists(conn, id)?;
                conn.execute(
                    "UPDATE pro_clients SET name=?1, goal=?2, since=?3, status=?4 WHERE id=?5",
                    (&name, opt_s(a, "goal"), opt_s(a, "since"), &status, id),
                )?;
                id
            } else {
                conn.execute(
                    "INSERT INTO pro_clients (name, goal, since, status, invented, created_at) VALUES (?1,?2,?3,?4,?5,?6)",
                    (&name, opt_s(a, "goal"), opt_s(a, "since"), &status, a["invented"].as_bool().unwrap_or(false) as i64, at(a)),
                )?;
                conn.last_insert_rowid()
            };
            row(conn, "SELECT id, name, goal, since, status, invented FROM pro_clients WHERE id = ?1", [id], "cliente")
        }
        // { id! } → la scheda: cliente, piani, agenda, note private (solo per chi la apre qui)
        "clients.get" => {
            let id = crate::store::i(a, "id")?;
            let client = row(conn, "SELECT id, name, goal, since, status, invented, created_at FROM pro_clients WHERE id = ?1", [id], "cliente")?;
            let agenda = rows(conn, "SELECT id, client_id, title, starts_at, minutes, kind, place, note, status FROM pro_agenda WHERE client_id = ?1 ORDER BY starts_at", [id])?;
            let notes = rows(conn, "SELECT id, text, created_at FROM pro_notes WHERE client_id = ?1 AND superseded = 0 ORDER BY created_at DESC, id DESC", [id])?;
            Ok(json!({ "client": client, "plans": plans(conn, Some(id), None)?, "agenda": agenda, "notes": notes, "notes_private": true }))
        }
        // { client_id!, kind!: training|nutrition|other, title!, body!, written_by!, written_at?, ref? }
        // Registra un piano scritto da altri (di solito l'IA del cliente) in attesa di validazione.
        "plans.add" => {
            let client_id = crate::store::i(a, "client_id")?;
            client_exists(conn, client_id)?;
            let kind = text(a, "kind")?;
            if !["training", "nutrition", "other"].contains(&kind.as_str()) {
                return Err(CoreError::arg("kind"));
            }
            let title = text(a, "title")?;
            let body = text(a, "body")?;
            let by = text(a, "written_by")?;
            conn.execute(
                "INSERT INTO pro_plans (client_id, kind, title, body, written_by, written_at, ref) VALUES (?1,?2,?3,?4,?5,?6,?7)",
                (client_id, &kind, &title, &body, &by, opt_s(a, "written_at").unwrap_or_else(|| at(a)), opt_s(a, "ref")),
            )?;
            plan_get(conn, conn.last_insert_rowid())
        }
        // { client_id?, review?: unreviewed|approved|corrected|rejected } → prima i piani da validare
        "plans.list" => {
            let r = opt_s(a, "review");
            if let Some(r) = &r {
                check_review_filter(r)?;
            }
            Ok(json!({ "plans": plans(conn, opt_i(a, "client_id"), r.as_deref())? }))
        }
        // { id! } → piano e registro delle decisioni
        "plans.get" => plan_get(conn, crate::store::i(a, "id")?),
        // { id!, decision!: approve|correct|reject, body? (obbligatorio con correct), note? (per il cliente) }
        // Serve il nome di chi valida (`profile.set`). Si può cambiare idea: ogni decisione resta nel registro.
        "plans.review" => {
            let id = crate::store::i(a, "id")?;
            let p = row(conn, "SELECT body, original_body, review FROM pro_plans WHERE id = ?1", [id], "piano")?;
            let by = profile(conn)?
                .and_then(|p| p["name"].as_str().map(str::to_string))
                .ok_or_else(|| CoreError::new("no_profile", "Prima scrivi il tuo nome: comparirà accanto a «Visto da»."))?;
            let before = p["body"].as_str().unwrap_or_default().to_string();
            let (decision, after) = match s(a, "decision")? {
                "approve" => ("approved", before.clone()),
                "reject" => ("rejected", before.clone()),
                "correct" => {
                    let b = text(a, "body")?;
                    if b == before {
                        return Err(invalid("Il testo corretto è uguale all'originale: usa «approva»."));
                    }
                    ("corrected", b)
                }
                _ => return Err(CoreError::arg("decision")),
            };
            let when = at(a);
            let note = opt_s(a, "note").map(|n| n.trim().to_string()).filter(|n| !n.is_empty());
            // Il testo di partenza (quello dell'IA) si conserva alla prima correzione e non si perde più.
            let original = p["original_body"].as_str().map(str::to_string).or_else(|| (decision == "corrected").then(|| before.clone()));
            conn.execute(
                "UPDATE pro_plans SET review=?1, body=?2, original_body=?3, reviewed_by=?4, reviewed_at=?5, review_note=?6 WHERE id=?7",
                (decision, &after, original, &by, &when, &note, id),
            )?;
            conn.execute(
                "INSERT INTO pro_plan_reviews (plan_id, decision, reviewed_by, reviewed_at, note, body_before, body_after) VALUES (?1,?2,?3,?4,?5,?6,?7)",
                (id, decision, &by, &when, &note, &before, &after),
            )?;
            plan_get(conn, id)
        }
        // { client_id!, id?, text! } → con id nasce una nuova versione, la vecchia resta (nascosta)
        "notes.save" => {
            let client_id = crate::store::i(a, "client_id")?;
            client_exists(conn, client_id)?;
            let t = text(a, "text")?;
            let replaces = opt_i(a, "id");
            if let Some(old) = replaces {
                let found = conn.execute("UPDATE pro_notes SET superseded = 1 WHERE id = ?1 AND client_id = ?2 AND superseded = 0", (old, client_id))?;
                if found == 0 {
                    return Err(CoreError::not_found("nota"));
                }
            }
            conn.execute("INSERT INTO pro_notes (client_id, text, created_at, replaces) VALUES (?1,?2,?3,?4)", (client_id, &t, at(a), replaces))?;
            row(conn, "SELECT id, client_id, text, created_at, replaces FROM pro_notes WHERE id = ?1", [conn.last_insert_rowid()], "nota")
        }
        // { client_id! } → note correnti, le più recenti prima (sono private)
        "notes.list" => {
            let client_id = crate::store::i(a, "client_id")?;
            client_exists(conn, client_id)?;
            Ok(json!({ "private": true, "notes": rows(conn, "SELECT id, text, created_at, replaces FROM pro_notes WHERE client_id = ?1 AND superseded = 0 ORDER BY created_at DESC, id DESC", [client_id])? }))
        }
        // { from?, to? (AAAA-MM-GG), client_id?, status? } → voci in ordine di data
        "agenda.list" => {
            for k in ["from", "to"] {
                if let Some(d) = opt_s(a, k) {
                    if !parse_date(&d) {
                        return Err(CoreError::arg(k));
                    }
                }
            }
            let st = opt_s(a, "status");
            if let Some(st) = &st {
                if !["scheduled", "done", "cancelled"].contains(&st.as_str()) {
                    return Err(CoreError::arg("status"));
                }
            }
            let list = rows(
                conn,
                "SELECT g.id, g.client_id, c.name AS client_name, g.title, g.starts_at, g.minutes, g.kind, g.place, g.note, g.status
                 FROM pro_agenda g LEFT JOIN pro_clients c ON c.id = g.client_id
                 WHERE (?1 IS NULL OR substr(g.starts_at,1,10) >= ?1) AND (?2 IS NULL OR substr(g.starts_at,1,10) <= ?2)
                   AND (?3 IS NULL OR g.client_id = ?3) AND (?4 IS NULL OR g.status = ?4)
                 ORDER BY g.starts_at, g.id",
                (opt_s(a, "from"), opt_s(a, "to"), opt_i(a, "client_id"), st),
            )?;
            Ok(json!({ "agenda": list }))
        }
        // { id?, client_id?, title!, starts_at!, minutes?, kind?, place?, note? }
        "agenda.save" => {
            let title = text(a, "title")?;
            let starts = text(a, "starts_at")?;
            if parse_dt(&starts).is_none() {
                return Err(invalid("La data e l'ora non sono valide (AAAA-MM-GGTHH:MM)."));
            }
            let minutes = opt_i(a, "minutes").unwrap_or(60);
            if !(5..=600).contains(&minutes) {
                return Err(invalid("La durata va da 5 a 600 minuti."));
            }
            if let Some(c) = opt_i(a, "client_id") {
                client_exists(conn, c)?;
            }
            let id = if let Some(id) = opt_i(a, "id") {
                let n = conn.execute(
                    "UPDATE pro_agenda SET client_id=?1, title=?2, starts_at=?3, minutes=?4, kind=?5, place=?6, note=?7 WHERE id=?8",
                    (opt_i(a, "client_id"), &title, &starts, minutes, opt_s(a, "kind"), opt_s(a, "place"), opt_s(a, "note"), id),
                )?;
                if n == 0 {
                    return Err(CoreError::not_found("voce d'agenda"));
                }
                id
            } else {
                conn.execute(
                    "INSERT INTO pro_agenda (client_id, title, starts_at, minutes, kind, place, note) VALUES (?1,?2,?3,?4,?5,?6,?7)",
                    (opt_i(a, "client_id"), &title, &starts, minutes, opt_s(a, "kind"), opt_s(a, "place"), opt_s(a, "note")),
                )?;
                conn.last_insert_rowid()
            };
            row(conn, "SELECT id, client_id, title, starts_at, minutes, kind, place, note, status FROM pro_agenda WHERE id = ?1", [id], "voce d'agenda")
        }
        // { id!, status!: scheduled|done|cancelled } → annullare non cancella
        "agenda.set_status" => {
            let id = crate::store::i(a, "id")?;
            let st = s(a, "status")?;
            if !["scheduled", "done", "cancelled"].contains(&st) {
                return Err(CoreError::arg("status"));
            }
            if conn.execute("UPDATE pro_agenda SET status = ?1 WHERE id = ?2", (st, id))? == 0 {
                return Err(CoreError::not_found("voce d'agenda"));
            }
            row(conn, "SELECT id, client_id, title, starts_at, minutes, kind, place, note, status FROM pro_agenda WHERE id = ?1", [id], "voce d'agenda")
        }
        // {} → carica clienti INVENTATI (segnati «invented»), solo se non ce ne sono già. Non cancella nulla.
        "demo.load" => demo(conn),
        // LATO CLIENTE. {} → decisioni ricevute dal professionista, con la riga «Visto da … il …». Dati della persona.
        "validations.list" => {
            let mut list = rows(conn, "SELECT id, ref, kind, title, outcome, reviewed_by, reviewed_at, note, body, received_at FROM plan_validations ORDER BY reviewed_at DESC, id DESC", [])?;
            for v in list.iter_mut() {
                let (by, at) = (v["reviewed_by"].as_str().unwrap_or_default().to_string(), v["reviewed_at"].as_str().unwrap_or_default().to_string());
                v["seen_label"] = json!(seen_label(&by, &at));
                v["outcome_label"] = json!(outcome_label(v["outcome"].as_str().unwrap_or_default()));
            }
            Ok(json!({ "validations": list }))
        }
        // Scambio con il cliente: vedi `pro_exchange`.
        other if other.starts_with("exchange.") => crate::pro_exchange::run(conn, other, a),
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: pro.{cmd}"))),
    }
}

fn plan_get(conn: &Connection, id: i64) -> CoreResult<Value> {
    let sql = format!("SELECT {PLAN_COLS} FROM pro_plans p JOIN pro_clients c ON c.id = p.client_id WHERE p.id = ?1");
    let p = plan_json(row(conn, &sql, [id], "piano")?);
    let log = rows(conn, "SELECT id, decision, reviewed_by, reviewed_at, note, body_before, body_after FROM pro_plan_reviews WHERE plan_id = ?1 ORDER BY id", [id])?;
    Ok(json!({ "plan": p, "reviews": log }))
}

fn summary(conn: &Connection, _date: &str) -> CoreResult<Value> {
    let n = |sql: &str| conn.query_row(sql, [], |r| r.get::<_, i64>(0));
    Ok(json!({
        "clients": n("SELECT COUNT(*) FROM pro_clients WHERE status = 'active'")?,
        "to_review": n("SELECT COUNT(*) FROM pro_plans WHERE review = 'unreviewed'")?,
    }))
}

/// I dati di prova generali non portano clienti: si caricano a parte con `pro.demo.load`.
fn seed_demo(_conn: &Connection) -> CoreResult<()> {
    Ok(())
}

fn demo(conn: &Connection) -> CoreResult<Value> {
    let have: i64 = conn.query_row("SELECT COUNT(*) FROM pro_clients", [], |r| r.get(0))?;
    if have > 0 {
        return Ok(json!({ "loaded": false, "reason": "Ci sono già dei clienti: non aggiungo nulla." }));
    }
    let today = chrono::Local::now().date_naive();
    let day = |n: i64, h: u32, m: u32| -> String {
        (today + chrono::Duration::days(n)).and_hms_opt(h, m, 0).unwrap().format("%Y-%m-%dT%H:%M:%S").to_string()
    };
    let ago = |n: i64| day(-n, 9, 30);
    if profile(conn)?.is_none() {
        conn.execute("INSERT INTO pro_profile (id, name, title) VALUES (1, 'Marta Esempio', 'Professionista di prova (nome inventato)')", [])?;
    }
    let add_client = |name: &str, goal: &str, since: i64| -> CoreResult<i64> {
        conn.execute(
            "INSERT INTO pro_clients (name, goal, since, status, invented, created_at) VALUES (?1,?2,?3,'active',1,?4)",
            (name, goal, (today - chrono::Duration::days(since)).format("%Y-%m-%d").to_string(), ago(since)),
        )?;
        Ok(conn.last_insert_rowid())
    };
    let giulia = add_client("Giulia Ferri", "Tornare ad allenarsi tre volte a settimana", 40)?;
    let marco = add_client("Marco Bellini", "Preparare una mezza maratona in primavera", 120)?;
    let sara = add_client("Sara Conti", "Organizzare i pasti della settimana di lavoro", 15)?;
    let add_plan = |client: i64, kind: &str, title: &str, body: &str, days_ago: i64| -> CoreResult<i64> {
        conn.execute(
            "INSERT INTO pro_plans (client_id, kind, title, body, written_by, written_at, ref) VALUES (?1,?2,?3,?4,'Claude',?5,?6)",
            (client, kind, title, body, ago(days_ago), format!("demo-{client}-{title}")),
        )?;
        Ok(conn.last_insert_rowid())
    };
    add_plan(giulia, "training", "Scheda a tre giorni",
        "Lunedì: squat 4×8, panca 4×8, rematore 3×10\nMercoledì: stacco 3×6, trazioni assistite 3×8, plank 3×40 s\nVenerdì: affondi 3×10, military press 3×8, camminata 20 min", 2)?;
    add_plan(giulia, "nutrition", "Idee per la settimana",
        "Colazione: yogurt, fiocchi d'avena, frutta\nPranzo: riso, legumi, verdure\nCena: pesce o uova, verdure, pane", 1)?;
    let p = add_plan(marco, "training", "Corsa: quattro settimane",
        "Settimana 1: 3 uscite da 40 min a ritmo facile\nSettimana 2: 3 uscite, una con 6×400 m\nSettimana 3: 4 uscite, lungo da 70 min\nSettimana 4: scarico, 3 uscite da 35 min", 20)?;
    run(conn, "plans.review", &json!({ "id": p, "decision": "approve", "note": "Va bene così, ci vediamo giovedì per il lungo.", "at": ago(18) }))?;
    let p = add_plan(sara, "nutrition", "Menu del pranzo in ufficio",
        "Lunedì: insalata di farro, ceci, rucola\nMartedì: riso freddo, tonno, verdure\nMercoledì: frittata, pane, insalata\nGiovedì: pasta integrale, pomodoro, ricotta\nVenerdì: zuppa di legumi, pane", 6)?;
    run(conn, "plans.review", &json!({ "id": p, "decision": "correct", "note": "Ho scambiato mercoledì e giovedì: la pasta si prepara meglio la sera prima.",
        "body": "Lunedì: insalata di farro, ceci, rucola\nMartedì: riso freddo, tonno, verdure\nMercoledì: pasta integrale, pomodoro, ricotta\nGiovedì: frittata, pane, insalata\nVenerdì: zuppa di legumi, pane", "at": ago(4) }))?;
    for (c, t, d) in [
        (giulia, "Prima verifica della scheda", ago(1)),
        (marco, "Il ritmo dopo le ripetute: com'è andata", ago(5)),
        (sara, "Ha chiesto un menu per i giorni di rientro in ufficio", ago(3)),
    ] {
        conn.execute("INSERT INTO pro_notes (client_id, text, created_at) VALUES (?1,?2,?3)", (c, t, d))?;
    }
    for (c, title, start, kind, place) in [
        (Some(giulia), "Incontro: scheda a tre giorni", day(1, 17, 30), "Incontro", "Studio"),
        (Some(marco), "Corsa lunga insieme", day(2, 8, 0), "Allenamento", "Parco"),
        (Some(sara), "Revisione del menu", day(3, 12, 30), "Videochiamata", "Online"),
        (None, "Aggiornare i modelli dei piani", day(4, 10, 0), "Lavoro", "Studio"),
        (Some(giulia), "Incontro di inizio percorso", day(-30, 18, 0), "Incontro", "Studio"),
    ] {
        let status = if start < now() { "done" } else { "scheduled" };
        conn.execute(
            "INSERT INTO pro_agenda (client_id, title, starts_at, minutes, kind, place, status) VALUES (?1,?2,?3,60,?4,?5,?6)",
            (c, title, start, kind, place, status),
        )?;
    }
    Ok(json!({ "loaded": true, "clients": 3, "invented": true }))
}

#[cfg(test)]
#[path = "pro_tests.rs"]
mod tests;
