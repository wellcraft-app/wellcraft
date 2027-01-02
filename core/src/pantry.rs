//! Credenza: l'inventario del cibo che c'è in casa (frigo, freezer, dispensa). Area `pantry`.
//!
//! Il nucleo registra e mostra; non consiglia cosa mangiare: i suggerimenti li fa l'IA della persona.
//!
//! **Come sono fatte le quantità (e perché).** La sincronizzazione sostituisce la riga intera: chi scrive
//! per ultimo vince. Se la quantità fosse una colonna dell'alimento, due dispositivi che consumano
//! insieme farebbero perdere uno dei due consumi. Perciò la quantità non è salvata: è la **somma dei
//! movimenti** (`pantry_moves`), righe che si aggiungono e non si modificano mai (carico, consumo,
//! correzione). Due dispositivi che scrivono movimenti diversi, dopo lo scambio, hanno gli stessi
//! movimenti e quindi la stessa somma. Una correzione «ne ho 300 g» è un movimento di differenza
//! rispetto a ciò che il dispositivo vede in quel momento. Due righe uguali nate da due dispositivi
//! (stesso alimento, luogo e unità) si mostrano come una sola.
//!
//! Scritture in blocco e `consume` / `log_meal`: senza `preview: false` mostrano soltanto l'anteprima.
//!
//! **Disponibile, riservato, cotto.** Ogni movimento sta in un secchio (`bucket`): `available`
//! (libero), `reserved` (messo da parte per un pasto o un giorno, con una chiave di riserva) o
//! `cooked` (già cotto, in frigo). La quantità totale (`qty`) è la somma dei tre secchi, come prima:
//! riservare sposta fra secchi senza cambiare il totale, consumare toglie da un secchio solo.
//! Il riservato si consuma solo nominando la sua riserva (`reservation_key`), così una riserva non
//! viene mai spesa due volte in silenzio. Il meal-prep è un **batch** (`pantry_batches`): alla
//! cottura gli ingredienti si scalano una volta sola (dal disponibile o da una riserva) e nascono
//! porzioni; mangiare una porzione scala il batch, mai di nuovo gli ingredienti.

use crate::store::{f, i, opt_f, opt_i, opt_s, row, rows, s};
use crate::{calc, dispatch, Area, CoreError, CoreResult};
use rusqlite::Connection;
use serde_json::{json, Value};
use std::collections::HashMap;

pub const PLACES: [&str; 3] = ["Frigo", "Freezer", "Dispensa"];
pub const UNITS: [&str; 3] = ["g", "ml", "pz"];
pub const BUCKETS: [&str; 3] = ["available", "reserved", "cooked"];

pub const AREA: Area = Area {
    name: "pantry",
    migrations: &[
        r#"
CREATE TABLE pantry_items (id INTEGER PRIMARY KEY, place TEXT NOT NULL, name TEXT NOT NULL, unit TEXT NOT NULL DEFAULT 'g',
    food_id INTEGER REFERENCES foods(id) ON DELETE SET NULL, expires TEXT, note TEXT, created TEXT NOT NULL);
CREATE TABLE pantry_moves (id INTEGER PRIMARY KEY, item_id INTEGER NOT NULL REFERENCES pantry_items(id) ON DELETE CASCADE,
    delta REAL NOT NULL, reason TEXT NOT NULL, at TEXT NOT NULL, ref TEXT);
CREATE INDEX pantry_moves_item ON pantry_moves(item_id);
CREATE TABLE pantry_skips (key TEXT PRIMARY KEY, at TEXT NOT NULL);
"#,
        // v2: secchi disponibile/riservato/cotto, riserve con chiave e batch di meal-prep.
        // Le righe vecchie di pantry_moves valgono 'available' (il default): nessuna quantità cambia.
        r#"
ALTER TABLE pantry_moves ADD COLUMN bucket TEXT NOT NULL DEFAULT 'available';
CREATE TABLE pantry_reservations (id INTEGER PRIMARY KEY, key TEXT NOT NULL,
    item_id INTEGER NOT NULL REFERENCES pantry_items(id) ON DELETE CASCADE,
    label TEXT, for_date TEXT, created TEXT NOT NULL, closed_at TEXT);
CREATE INDEX pantry_reservations_key ON pantry_reservations(key);
CREATE TABLE pantry_batches (id INTEGER PRIMARY KEY, key TEXT, name TEXT NOT NULL, place TEXT NOT NULL,
    prepared_on TEXT NOT NULL, storage_since TEXT, expires TEXT, portions REAL NOT NULL,
    note TEXT, created TEXT NOT NULL, discarded_at TEXT);
CREATE TABLE pantry_batch_moves (id INTEGER PRIMARY KEY,
    batch_id INTEGER NOT NULL REFERENCES pantry_batches(id) ON DELETE CASCADE,
    delta REAL NOT NULL, reason TEXT NOT NULL, at TEXT NOT NULL, ref TEXT);
CREATE INDEX pantry_batch_moves_batch ON pantry_batch_moves(batch_id);
CREATE TABLE pantry_batch_items (id INTEGER PRIMARY KEY,
    batch_id INTEGER NOT NULL REFERENCES pantry_batches(id) ON DELETE CASCADE,
    item_id INTEGER REFERENCES pantry_items(id) ON DELETE SET NULL,
    name TEXT NOT NULL, qty REAL NOT NULL, unit TEXT NOT NULL, bucket TEXT NOT NULL);
"#,
    ],
    // Ordine genitori → figli: esportazione/importazione e svuotamento lo usano (al contrario per cancellare).
    tables: &[
        "pantry_items",
        "pantry_moves",
        "pantry_skips",
        "pantry_reservations",
        "pantry_batches",
        "pantry_batch_moves",
        "pantry_batch_items",
    ],
    handle,
    summary,
    seed_demo,
};

fn today() -> String {
    chrono::Local::now().format("%Y-%m-%d").to_string()
}

fn bad(msg: impl Into<String>) -> CoreError {
    CoreError::new("invalid_argument", msg)
}

fn check_date(d: &str) -> CoreResult<chrono::NaiveDate> {
    chrono::NaiveDate::parse_from_str(d, "%Y-%m-%d").map_err(|_| bad(format!("Data non valida: {d}")))
}

fn round3(x: f64) -> f64 {
    (x * 1000.0).round() / 1000.0
}

/// Positiva anche dopo l'arrotondamento a tre decimali con cui si scrive: sotto 0,0005 diventerebbe zero, e si salverebbe
/// senza movimento.
fn positive3(x: f64) -> bool {
    x.is_finite() && round3(x) > 0.0
}

fn canon_place(p: &str) -> CoreResult<&'static str> {
    let l = p.trim().to_lowercase();
    PLACES
        .into_iter()
        .find(|x| x.to_lowercase() == l)
        .or(if l == "congelatore" { Some("Freezer") } else { None })
        .ok_or_else(|| bad(format!("Luogo non valido: {p}. Scegli Frigo, Freezer o Dispensa.")))
}

fn canon_unit(u: &str) -> CoreResult<&'static str> {
    let l = u.trim().to_lowercase();
    UNITS.into_iter().find(|x| *x == l).or(if l == "pezzo" || l == "pezzi" { Some("pz") } else { None }).ok_or_else(|| bad(format!("Unità non valida: {u}. Scegli g, ml o pz.")))
}

fn canon_bucket(b: &str) -> CoreResult<&'static str> {
    let l = b.trim().to_lowercase();
    BUCKETS
        .into_iter()
        .find(|x| *x == l)
        .or(match l.as_str() {
            "disponibile" | "libero" => Some("available"),
            "riservato" => Some("reserved"),
            "cotto" => Some("cooked"),
            _ => None,
        })
        .ok_or_else(|| {
            bad(format!(
                "Secchio non valido: {b}. Scegli available, reserved o cooked."
            ))
        })
}

/// Chiave di riserva o di batch: la sceglie chi chiama (per non scrivere due volte se riprova)
/// oppure la genera il nucleo. Viaggia nel testo `ref` dei movimenti, quindi deve essere stabile
/// fra dispositivi: mai un id locale.
fn check_key(k: &str) -> CoreResult<String> {
    let k = k.trim();
    if !(8..=64).contains(&k.len())
        || !k
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
    {
        return Err(bad(
            "La chiave deve avere 8-64 lettere, cifre, trattini o underscore.",
        ));
    }
    Ok(k.to_string())
}

fn new_key() -> CoreResult<String> {
    let mut buf = [0u8; 16];
    getrandom::getrandom(&mut buf)
        .map_err(|e| CoreError::new("random", format!("Numeri casuali non disponibili: {e}")))?;
    Ok(buf.iter().map(|b| format!("{b:02x}")).collect())
}

fn reservation_ref(key: &str) -> String {
    format!("riserva:{key}")
}

/// Un movimento di credenza, con il suo secchio. È l'unico modo di scrivere quantità.
fn move_row(
    conn: &Connection,
    item_id: i64,
    delta: f64,
    reason: &str,
    at: &str,
    reference: Option<&str>,
    bucket: &str,
) -> CoreResult<()> {
    conn.execute(
        "INSERT INTO pantry_moves (item_id, delta, reason, at, ref, bucket) VALUES (?1,?2,?3,?4,?5,?6)",
        (item_id, round3(delta), reason, at, reference, bucket),
    )?;
    Ok(())
}

/// (disponibile, riservato, cotto) di una riga.
fn buckets_of(conn: &Connection, id: i64) -> CoreResult<(f64, f64, f64)> {
    let get = |b: &str| -> CoreResult<f64> {
        Ok(round3(conn.query_row(
            "SELECT COALESCE(SUM(delta), 0) FROM pantry_moves WHERE item_id = ?1 AND bucket = ?2",
            (id, b),
            |r| r.get::<_, f64>(0),
        )?))
    };
    Ok((get("available")?, get("reserved")?, get("cooked")?))
}

fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        "list" => list(conn, a),
        "add" => add_many(conn, &json!({ "items": [a.clone()], "preview": a["preview"].as_bool() == Some(true), "date": a["date"] })).map(|mut r| {
            let first = r["items"][0].clone();
            r["item"] = first;
            r
        }),
        "add_many" => add_many(conn, a),
        "parse" => {
            let t = s(a, "text")?;
            let day = a["date"].as_str().map(check_date).transpose()?.unwrap_or_else(|| chrono::Local::now().date_naive());
            Ok(json!({ "items": parse_text(t, opt_s(a, "place").as_deref(), day, calc::thousands_mark(a))? }))
        }
        "add_text" => {
            let day = a["date"].as_str().map(check_date).transpose()?.unwrap_or_else(|| chrono::Local::now().date_naive());
            let parsed = parse_text(s(a, "text")?, opt_s(a, "place").as_deref(), day, calc::thousands_mark(a))?;
            if parsed.is_empty() {
                return Err(bad("Non ho trovato nessun alimento nel testo."));
            }
            let mut r = add_many(conn, &json!({ "items": parsed, "preview": a["preview"], "date": a["date"], "reason": "carico" }))?;
            r["parsed"] = r["items"].clone();
            Ok(r)
        }
        "adjust" => adjust(conn, a),
        "set" => set_item(conn, a),
        "remove" => {
            // Ciò che si vede è la somma delle righe uguali: si toglie tutta, o la quantità delle altre resterebbe.
            let ids = same_item(conn, i(a, "id")?)?;
            // Un'istruzione sola: il cestino chiama questo comando già dentro la sua transazione.
            conn.execute("DELETE FROM pantry_items WHERE id IN (SELECT value FROM json_each(?1))", [json!(ids).to_string()])?;
            Ok(json!({ "removed": true }))
        }
        "consume" => consume_cmd(conn, a),
        "log_meal" => log_meal(conn, a),
        "from_shopping" => from_shopping(conn, a),
        "shopping" => shopping(conn, a),
        "pending" => pending(conn, a),
        "apply_pending" => apply_pending(conn, a),
        "reserve" => reserve(conn, a),
        "reservations" => reservations(conn, a),
        "release" => reservation_use(conn, a, false),
        "consume_reserved" => reservation_use(conn, a, true),
        "cook" => cook_batch(conn, a),
        "cook_item" => cook_item(conn, a),
        "batches" => batches(conn, a),
        "batch.consume" => batch_use(conn, a, false),
        "batch.discard" => batch_use(conn, a, true),
        "batch.set" => batch_set(conn, a),
        "batch.remove" => {
            let id = i(a, "id")?;
            let n = conn.execute("DELETE FROM pantry_batches WHERE id = ?1", [id])?;
            if n == 0 {
                return Err(CoreError::not_found("batch di meal-prep"));
            }
            Ok(json!({ "removed": true }))
        }
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: pantry.{cmd}"))),
    }
}

// ---------- Lettura ----------

fn qty_of(conn: &Connection, id: i64) -> CoreResult<f64> {
    Ok(round3(conn.query_row("SELECT COALESCE(SUM(delta), 0) FROM pantry_moves WHERE item_id = ?1", [id], |r| r.get::<_, f64>(0))?))
}

/// Righe grezze con la quantità, come stanno nell'archivio (una per riga).
fn raw_items(conn: &Connection) -> CoreResult<Vec<Value>> {
    rows(
        conn,
        "SELECT i.id, i.place, i.name, i.unit, i.food_id, i.expires, i.note, i.created,
                COALESCE((SELECT SUM(m.delta) FROM pantry_moves m WHERE m.item_id = i.id), 0) AS qty,
                COALESCE((SELECT SUM(m.delta) FROM pantry_moves m WHERE m.item_id = i.id AND m.bucket = 'available'), 0) AS available,
                COALESCE((SELECT SUM(m.delta) FROM pantry_moves m WHERE m.item_id = i.id AND m.bucket = 'reserved'), 0) AS reserved,
                COALESCE((SELECT SUM(m.delta) FROM pantry_moves m WHERE m.item_id = i.id AND m.bucket = 'cooked'), 0) AS cooked
         FROM pantry_items i ORDER BY i.id",
        [],
    )
}

/// Una riga per (nome, luogo, unità): se due dispositivi hanno creato lo stesso alimento le quantità si sommano.
/// `id` è quello della riga più vecchia, `ids` tutti.
fn grouped(conn: &Connection) -> CoreResult<Vec<Value>> {
    let mut out: Vec<Value> = Vec::new();
    for r in raw_items(conn)? {
        let key = (r["name"].as_str().unwrap_or("").to_lowercase(), r["place"].clone(), r["unit"].clone());
        let found = out.iter().position(|o| (o["name"].as_str().unwrap_or("").to_lowercase(), o["place"].clone(), o["unit"].clone()) == key);
        match found {
            Some(p) => {
                let o = &mut out[p];
                for k in ["qty", "available", "reserved", "cooked"] {
                    o[k] = json!(round3(
                        o[k].as_f64().unwrap_or(0.0) + r[k].as_f64().unwrap_or(0.0)
                    ));
                }
                o["ids"].as_array_mut().unwrap().push(r["id"].clone());
                for k in ["food_id", "note"] {
                    if o[k].is_null() {
                        o[k] = r[k].clone();
                    }
                }
                // vale la scadenza più vicina
                if let Some(e) = r["expires"].as_str() {
                    if o["expires"].as_str().map_or(true, |x| e < x) {
                        o["expires"] = json!(e);
                    }
                }
            }
            None => {
                let mut o = r.clone();
                for k in ["qty", "available", "reserved", "cooked"] {
                    o[k] = json!(round3(r[k].as_f64().unwrap_or(0.0)));
                }
                o["ids"] = json!([r["id"].clone()]);
                out.push(o);
            }
        }
    }
    Ok(out)
}

/// Tutte le righe che si vedono come una sola con `id`; `id` è la prima.
fn same_item(conn: &Connection, id: i64) -> CoreResult<Vec<i64>> {
    let mut ids: Vec<i64> = grouped(conn)?
        .iter()
        .map(|g| g["ids"].as_array().into_iter().flatten().filter_map(Value::as_i64).collect::<Vec<_>>())
        .find(|l| l.contains(&id))
        .ok_or_else(|| CoreError::not_found("alimento della credenza"))?;
    ids.sort_by_key(|x| *x != id);
    Ok(ids)
}

fn list(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let day = check_date(&opt_s(a, "date").unwrap_or_else(today))?;
    let place = a["place"].as_str().map(canon_place).transpose()?;
    let q = opt_s(a, "q").unwrap_or_default().trim().to_lowercase();
    let with_empty = a["empty"].as_bool() == Some(true);
    let within = opt_i(a, "expiring_within");
    let mut items = Vec::new();
    let mut counts: HashMap<&str, i64> = HashMap::new();
    for mut x in grouped(conn)? {
        let qty = x["qty"].as_f64().unwrap_or(0.0);
        let held = x["reserved"].as_f64().unwrap_or(0.0) + x["cooked"].as_f64().unwrap_or(0.0);
        if qty <= 0.0 && held <= 0.0 && !with_empty {
            continue;
        }
        if qty > 0.0 {
            if let Some(p) = PLACES.iter().find(|p| x["place"] == **p) {
                *counts.entry(p).or_default() += 1;
            }
        }
        if place.is_some_and(|p| x["place"] != p) || (!q.is_empty() && !x["name"].as_str().unwrap_or("").to_lowercase().contains(&q)) {
            continue;
        }
        let left = x["expires"].as_str().and_then(|e| chrono::NaiveDate::parse_from_str(e, "%Y-%m-%d").ok()).map(|e| (e - day).num_days());
        x["days_left"] = json!(left);
        if let Some(w) = within {
            if !left.is_some_and(|l| l <= w) {
                continue;
            }
        }
        items.push(x);
    }
    items.sort_by_key(|x| {
        (
            x["expires"].as_str().unwrap_or("9999-99-99").to_string(),
            PLACES.iter().position(|p| x["place"] == *p),
            x["name"].as_str().unwrap_or("").to_lowercase(),
        )
    });
    Ok(json!({ "items": items, "places": PLACES.iter().map(|p| json!({ "place": p, "count": counts.get(p).copied().unwrap_or(0) })).collect::<Vec<_>>() }))
}

fn summary(conn: &Connection, date: &str) -> CoreResult<Value> {
    let l = list(conn, &json!({ "date": date }))?;
    let items = l["items"].as_array().cloned().unwrap_or_default();
    let soon = items
        .iter()
        .filter(|x| x["days_left"].as_i64().is_some_and(|d| d <= 3))
        .count();
    let reserved = items
        .iter()
        .filter(|x| x["reserved"].as_f64().is_some_and(|q| q > 0.0))
        .count();
    let batches = batch_rows(conn, date)?;
    let active: Vec<&Value> = batches
        .iter()
        .filter(|b| matches!(b["status"].as_str(), Some("active") | Some("expired")))
        .collect();
    let batches_soon = active
        .iter()
        .filter(|b| b["days_left"].as_i64().is_some_and(|d| d <= 3))
        .count();
    Ok(
        json!({ "items": items.len(), "expiring": soon, "reserved": reserved,
               "batches": active.len(), "batches_expiring": batches_soon }),
    )
}

// ---------- Scritture ----------

fn finish(tx: rusqlite::Transaction, preview: bool) -> CoreResult<()> {
    if preview { tx.rollback()? } else { tx.commit()? }
    Ok(())
}

fn is_preview(a: &Value) -> bool {
    a["preview"].as_bool() != Some(false)
}

fn capitalize(n: &str) -> String {
    let n = n.trim();
    let mut c = n.chars();
    match c.next() {
        Some(x) => x.to_uppercase().collect::<String>() + c.as_str(),
        None => String::new(),
    }
}

/// Un alimento della credenza con lo stesso nome (senza maiuscole) nello stesso luogo e unità: la riga più vecchia.
fn find_row(conn: &Connection, name: &str, place: &str, unit: &str) -> CoreResult<Option<i64>> {
    Ok(rows(conn, "SELECT id FROM pantry_items WHERE lower(name) = lower(?1) AND place = ?2 AND unit = ?3 ORDER BY id LIMIT 1", (name, place, unit))?
        .first()
        .and_then(|r| r["id"].as_i64()))
}

/// Se il nome coincide per intero con un solo alimento della persona, lo collega (serve a convertire le unità).
fn link_food(conn: &Connection, name: &str) -> CoreResult<Option<i64>> {
    let found = rows(conn, "SELECT id FROM foods WHERE lower(name) = lower(?1)", [name])?;
    Ok(if found.len() == 1 { found[0]["id"].as_i64() } else { None })
}

fn add_one(conn: &Connection, it: &Value, date: &str, reason: &str) -> CoreResult<Value> {
    let name = capitalize(s(it, "name")?);
    if name.is_empty() || name.chars().count() > 80 {
        return Err(bad("Serve il nome dell'alimento (al massimo 80 lettere)."));
    }
    let qty = f(it, "qty")?;
    if !(positive3(qty) && qty <= 100_000.0) {
        return Err(bad(format!("La quantità di {name} deve essere almeno 0,001.")));
    }
    let unit = canon_unit(it["unit"].as_str().unwrap_or("g"))?;
    let place = canon_place(s(it, "place")?)?;
    // Il riservato nasce solo da una riserva con chiave: caricarlo a mano lo renderebbe inspendibile.
    let bucket = canon_bucket(it["bucket"].as_str().unwrap_or("available"))?;
    if bucket == "reserved" {
        return Err(bad(
            "Per mettere da parte usa pantry.reserve: il riservato ha bisogno di una riserva.",
        ));
    }
    let expires = match it["expires"].as_str().filter(|e| !e.is_empty()) {
        Some(e) => {
            check_date(e)?;
            Some(e.to_string())
        }
        None => None,
    };
    let (id, merged) = match find_row(conn, &name, place, unit)? {
        Some(id) => {
            if let Some(e) = &expires {
                let old: Option<String> = conn.query_row("SELECT expires FROM pantry_items WHERE id = ?1", [id], |r| r.get(0))?;
                if old.as_deref().map_or(true, |o| e.as_str() < o) {
                    conn.execute("UPDATE pantry_items SET expires = ?1 WHERE id = ?2", (e, id))?;
                }
            }
            (id, true)
        }
        None => {
            let food = match opt_i(it, "food_id") {
                Some(f) => Some(f),
                None => link_food(conn, &name)?,
            };
            conn.execute(
                "INSERT INTO pantry_items (place, name, unit, food_id, expires, note, created) VALUES (?1,?2,?3,?4,?5,?6,?7)",
                (place, &name, unit, food, &expires, it["note"].as_str(), date),
            )?;
            (conn.last_insert_rowid(), false)
        }
    };
    move_row(
        conn,
        id,
        qty,
        it["reason"].as_str().unwrap_or(reason),
        date,
        it["ref"].as_str(),
        bucket,
    )?;
    let mut out = row(conn, "SELECT id, place, name, unit, food_id, expires, note FROM pantry_items WHERE id = ?1", [id], "alimento")?;
    out["qty"] = json!(qty_of(conn, id)?);
    let (available, reserved, cooked) = buckets_of(conn, id)?;
    out["available"] = json!(available);
    out["reserved"] = json!(reserved);
    out["cooked"] = json!(cooked);
    out["bucket"] = json!(bucket);
    out["added"] = json!(round3(qty));
    out["merged"] = json!(merged);
    Ok(out)
}

fn add_many(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let list = a["items"].as_array().filter(|l| !l.is_empty()).ok_or_else(|| bad("Serve almeno un alimento."))?;
    if list.len() > 200 {
        return Err(bad("Al massimo 200 alimenti alla volta."));
    }
    let preview = is_preview(a);
    let date = opt_s(a, "date").unwrap_or_else(today);
    check_date(&date)?;
    let reason = opt_s(a, "reason").unwrap_or_else(|| "carico".into());
    let tx = conn.unchecked_transaction()?;
    let mut out = Vec::new();
    for it in list {
        out.push(add_one(conn, it, &date, &reason)?);
    }
    finish(tx, preview)?;
    Ok(json!({ "preview": preview, "saved": !preview, "items": out }))
}

/// Correzione o consumo di un alimento: `delta` (negativo = tolto) oppure `set` (quanto ce n'è ora).
fn adjust(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let id = i(a, "id")?;
    let item = row(conn, "SELECT id, place, name, unit FROM pantry_items WHERE id = ?1", [id], "alimento della credenza")?;
    // Ciò che si vede è la somma delle righe uguali: la correzione ragiona su quella.
    // La correzione tocca il disponibile: riservato e cotto non si correggono di riflesso.
    let group = grouped(conn)?.into_iter().find(|g| {
        g["ids"]
            .as_array()
            .is_some_and(|l| l.iter().any(|x| x.as_i64() == Some(id)))
    });
    let shown: f64 = group
        .as_ref()
        .and_then(|g| g["qty"].as_f64())
        .unwrap_or_else(|| qty_of(conn, id).unwrap_or(0.0));
    let (available, reserved, cooked) = match &group {
        Some(g) => (
            g["available"].as_f64().unwrap_or(0.0),
            g["reserved"].as_f64().unwrap_or(0.0),
            g["cooked"].as_f64().unwrap_or(0.0),
        ),
        None => buckets_of(conn, id)?,
    };
    let delta =
        match (opt_f(a, "delta"), opt_f(a, "set")) {
            (Some(d), None) => d,
            (None, Some(t)) => t - shown,
            _ => return Err(bad(
                "Indica `delta` (quanto aggiungere o togliere) oppure `set` (quanto ce n'è ora).",
            )),
        };
    if !delta.is_finite() || delta.abs() > 100_000.0 {
        return Err(bad("Quantità non valida."));
    }
    if available + delta < -1e-9 {
        return Err(bad(format!(
            "La correzione tocca solo il disponibile ({available} {}): riservato {reserved} e cotto {cooked} restano. Rilascia prima la riserva, o consuma il cotto.",
            item["unit"].as_str().unwrap_or("g")
        )));
    }
    let preview = is_preview_adjust(a);
    let tx = conn.unchecked_transaction()?;
    if delta.abs() > 1e-9 {
        let reason = opt_s(a, "reason").unwrap_or_else(|| {
            if a["set"].is_null() {
                "correzione".into()
            } else {
                "correzione".into()
            }
        });
        // Una parte per riga: nessuna scende sotto zero, o i movimenti direbbero che mancava del cibo che c'era.
        let mut left = delta;
        if delta < 0.0 {
            for row in same_item(conn, id)? {
                let take = (-left).min(buckets_of(conn, row)?.0);
                if take > 1e-9 {
                    move_row(conn, row, -take, &reason, &today(), a["ref"].as_str(), "available")?;
                    left += take;
                }
            }
        }
        if left.abs() > 1e-9 {
            move_row(conn, id, left, &reason, &today(), a["ref"].as_str(), "available")?;
        }
    }
    let after = round3(shown + delta);
    finish(tx, preview)?;
    Ok(
        json!({ "preview": preview, "saved": !preview, "id": id, "name": item["name"], "place": item["place"], "unit": item["unit"], "before": shown, "after": after, "delta": round3(delta),
                "available_before": available, "available_after": round3(available + delta), "reserved": reserved, "cooked": cooked }),
    )
}

/// Una correzione di un solo alimento si scrive subito, a meno che la persona chieda l'anteprima.
fn is_preview_adjust(a: &Value) -> bool {
    a["preview"].as_bool() == Some(true)
}

fn set_item(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let id = i(a, "id")?;
    row(conn, "SELECT id FROM pantry_items WHERE id = ?1", [id], "alimento della credenza")?;
    // Ciò che si vede è la somma delle righe uguali: la modifica vale per tutte, e tutta insieme.
    let ids = same_item(conn, id)?;
    let tx = crate::store::begin(conn)?;
    let all = json!(ids).to_string();
    if let Some(p) = a["place"].as_str() {
        conn.execute("UPDATE pantry_items SET place = ?1 WHERE id IN (SELECT value FROM json_each(?2))", (canon_place(p)?, &all))?;
    }
    if let Some(n) = a["name"].as_str() {
        let n = capitalize(n);
        if n.is_empty() {
            return Err(bad("Il nome non può essere vuoto."));
        }
        conn.execute("UPDATE pantry_items SET name = ?1 WHERE id IN (SELECT value FROM json_each(?2))", (n, &all))?;
    }
    if a.get("expires").is_some() {
        match a["expires"].as_str().filter(|e| !e.is_empty()) {
            Some(e) => {
                check_date(e)?;
                conn.execute("UPDATE pantry_items SET expires = ?1 WHERE id IN (SELECT value FROM json_each(?2))", (e, &all))?;
            }
            None => {
                conn.execute("UPDATE pantry_items SET expires = NULL WHERE id IN (SELECT value FROM json_each(?1))", [&all])?;
            }
        }
    }
    if let Some(n) = a.get("note").filter(|n| n.is_string() || n.is_null()) {
        let t = n.as_str().map(str::trim).filter(|t| !t.is_empty());
        conn.execute("UPDATE pantry_items SET note = ?1 WHERE id IN (SELECT value FROM json_each(?2))", (t, &all))?;
    }
    if let Some(fid) = opt_i(a, "food_id") {
        conn.execute("UPDATE pantry_items SET food_id = ?1 WHERE id IN (SELECT value FROM json_each(?2))", (fid, &all))?;
    }
    tx.commit()?;
    let mut out = row(conn, "SELECT id, place, name, unit, food_id, expires, note FROM pantry_items WHERE id = ?1", [id], "alimento")?;
    let (mut available, mut reserved, mut cooked) = (0.0, 0.0, 0.0);
    for row in &ids {
        let b = buckets_of(conn, *row)?;
        (available, reserved, cooked) = (available + b.0, reserved + b.1, cooked + b.2);
    }
    out["qty"] = json!(round3(available + reserved + cooked));
    out["available"] = json!(round3(available));
    out["reserved"] = json!(round3(reserved));
    out["cooked"] = json!(round3(cooked));
    Ok(out)
}

// ---------- Scrittura veloce: testo libero ----------

/// Parole delle unità, italiane e inglesi: (parole, unità della credenza, quante unità vale una).
const UNIT_WORDS: &[(&[&str], &str, f64)] = &[
    (&["g", "gr", "grammo", "grammi", "gram", "grams"], "g", 1.0),
    (&["kg", "chilo", "chili", "kilo", "chilogrammo", "chilogrammi", "kilos", "kilogram", "kilograms"], "g", 1000.0),
    (&["hg", "etto", "etti"], "g", 100.0),
    (&["ml", "millilitro", "millilitri", "milliliter", "milliliters"], "ml", 1.0),
    (&["cl"], "ml", 10.0),
    (&["dl"], "ml", 100.0),
    (&["l", "lt", "litro", "litri", "liter", "liters"], "ml", 1000.0),
    (
        &[
            "pz", "pezzo", "pezzi", "confezione", "confezioni", "conf", "pacco", "pacchi", "pacchetto", "pacchetti", "scatola", "scatole", "busta", "buste",
            "bottiglia", "bottiglie", "vasetto", "vasetti", "barattolo", "barattoli", "lattina", "lattine", "fetta", "fette",
            "pcs", "piece", "pieces", "pack", "packs", "box", "boxes", "bag", "bags", "bottle", "bottles", "jar", "jars", "can", "cans", "slice", "slices",
        ],
        "pz",
        1.0,
    ),
];

fn unit_word(w: &str) -> Option<(&'static str, f64)> {
    UNIT_WORDS.iter().find(|(words, _, _)| words.contains(&w)).map(|(_, u, k)| (*u, *k))
}

fn parse_number(t: &str) -> Option<f64> {
    let t = t.replace(',', ".");
    if t.is_empty() || !t.chars().all(|c| c.is_ascii_digit() || c == '.') || t.matches('.').count() > 1 {
        return None;
    }
    t.parse().ok()
}

/// «500g» → «500», «g»; «1,5l» → «1,5», «l». Le altre parole restano com'erano.
fn tokens(line: &str) -> Vec<String> {
    let mut out = Vec::new();
    for w in line.split_whitespace() {
        let w = w.trim_matches(|c: char| c == ',' || c == ';');
        let split = w.find(|c: char| !(c.is_ascii_digit() || c == ',' || c == '.'));
        match split {
            Some(p) if p > 0 && w[..p].chars().any(|c| c.is_ascii_digit()) && unit_word(&w[p..].to_lowercase()).is_some() => {
                out.push(w[..p].to_string());
                out.push(w[p..].to_string());
            }
            _ => out.push(w.to_string()),
        }
    }
    out.retain(|t| !t.is_empty());
    out
}

fn parse_expiry(t: &str, today: chrono::NaiveDate) -> Option<String> {
    use chrono::{Datelike, NaiveDate};
    if let Ok(d) = NaiveDate::parse_from_str(t, "%Y-%m-%d") {
        return Some(d.to_string());
    }
    let sep = if t.contains('/') { '/' } else if t.contains('-') { '-' } else { return None };
    let p: Vec<i32> = t.split(sep).map(|x| x.parse().ok()).collect::<Option<_>>()?;
    match p.as_slice() {
        [d, m] => {
            // «29/02» può non esistere quest'anno ed esistere il prossimo.
            let on = |y: i32| NaiveDate::from_ymd_opt(y, *m as u32, *d as u32);
            Some([today.year(), today.year() + 1].into_iter().filter_map(on).find(|d| *d >= today)?.to_string())
        }
        [d, m, y] => {
            let y = if *y < 100 { 2000 + *y } else { *y };
            Some(NaiveDate::from_ymd_opt(y, *m as u32, *d as u32)?.to_string())
        }
        _ => None,
    }
}

const STOP: [&str; 9] = ["di", "d'", "del", "della", "dei", "delle", "un", "una", "of"];

fn guess_place(name: &str) -> &'static str {
    let n = name.to_lowercase();
    if ["surgelat", "gelato", "ghiaccio", "congelat"].iter().any(|k| n.contains(k)) {
        return "Freezer";
    }
    const STEMS: [&str; 34] = [
        "latt", "yogurt", "formagg", "mozzarell", "ricott", "burro", "panna", "uov", "pollo", "manzo", "maiale", "tacchin", "pesce", "salmon", "prosciutt", "salam",
        "bresaol", "insalat", "zucchin", "carot", "pomodor", "banan", "aranc", "limon", "spinac", "verdur", "frutt", "skyr", "kefir", "tofu", "affettat", "hummus",
        "fragol", "mirtill",
    ];
    for w in n.split(|c: char| !c.is_alphanumeric()) {
        if STEMS.iter().any(|k| w.starts_with(k)) || matches!(w, "mela" | "mele" | "pera" | "pere") {
            return "Frigo";
        }
    }
    "Dispensa"
}

const PLACE_WORDS: &[(&[&str], &str)] = &[(&["frigo", "frigorifero", "fridge"], "Frigo"), (&["freezer", "congelatore"], "Freezer"), (&["dispensa", "credenza", "cupboard", "pantry"], "Dispensa")];

fn alias_place(l: &str) -> Option<&'static str> {
    let l = l.trim().trim_end_matches(':').to_lowercase();
    PLACE_WORDS.iter().find(|(words, _)| words.contains(&l.as_str())).map(|(_, p)| *p)
}

/// Più righe di testo, una per alimento («500 g riso», «6 uova», «latte 1 l», «yogurt 2 scade 20/12»).
/// `mark` è il segno delle migliaia (`calc::thousands_mark`). Una riga «Frigo:» cambia il luogo delle righe che seguono. Restituisce ciò che ha capito; non scrive.
pub fn parse_text(text: &str, default_place: Option<&str>, today: chrono::NaiveDate, mark: Option<char>) -> CoreResult<Vec<Value>> {
    let mut current: Option<&'static str> = default_place.map(canon_place).transpose()?;
    let mut out = Vec::new();
    for raw in text.lines().flat_map(|l| l.split(';')) {
        let mut line = raw.trim().trim_start_matches(|c: char| matches!(c, '-' | '•' | '*' | '–' | '·') || c.is_whitespace()).trim().to_string();
        if line.is_empty() {
            continue;
        }
        if let Some((head, rest)) = line.split_once(':') {
            if let Some(p) = alias_place(head) {
                if rest.trim().is_empty() {
                    current = Some(p);
                    continue;
                }
                current = Some(p);
                line = rest.trim().to_string();
            }
        }
        let mut toks = tokens(&calc::join_thousands(&line, mark));
        // scadenza: «scade 20/12», «scad. 2026-12-20» o «expires 20/12»
        let mut expires = None;
        if let Some(p) = toks.iter().position(|t| {
            let t = t.to_lowercase();
            t.starts_with("scad") || t == "expires"
        }) {
            if let Some(d) = toks.get(p + 1).and_then(|d| parse_expiry(d, today)) {
                expires = Some(d);
                toks.drain(p..=p + 1);
            } else {
                toks.remove(p);
            }
        }
        let mut notes: Vec<&str> = Vec::new();
        let (mut qty, mut unit, mut factor) = (None, "pz", 1.0);
        let mut name_toks = toks.clone();
        if let Some(n) = toks.first().and_then(|t| parse_number(t).or_else(|| matches!(t.to_lowercase().as_str(), "un" | "uno" | "una").then_some(1.0))) {
            qty = Some(n);
            name_toks.remove(0);
            if let Some((u, k)) = name_toks.first().and_then(|t| unit_word(&t.to_lowercase())) {
                unit = u;
                factor = k;
                name_toks.remove(0);
            }
        } else if let Some(n) = toks.last().and_then(|t| parse_number(t)) {
            qty = Some(n);
            name_toks.pop();
        } else if toks.len() >= 2 {
            let (a, b) = (&toks[toks.len() - 2], &toks[toks.len() - 1]);
            if let (Some(n), Some((u, k))) = (parse_number(a), unit_word(&b.to_lowercase())) {
                qty = Some(n);
                unit = u;
                factor = k;
                name_toks.truncate(toks.len() - 2);
            }
        }
        // «riso 500 g»: il numero può stare dopo il nome
        if qty.is_none() {
            if let Some(p) = toks.iter().position(|t| parse_number(t).is_some()) {
                qty = parse_number(&toks[p]);
                name_toks.remove(p);
                if let Some((u, k)) = name_toks.get(p).and_then(|t| unit_word(&t.to_lowercase())) {
                    unit = u;
                    factor = k;
                    name_toks.remove(p);
                }
            }
        }
        while name_toks.first().is_some_and(|t| STOP.contains(&t.to_lowercase().as_str())) {
            name_toks.remove(0);
        }
        let name = capitalize(&name_toks.join(" ").replace("d' ", "d'"));
        let mut value = qty.map(|q| q * factor).unwrap_or(1.0);
        if qty.is_none() {
            notes.push("quantità non indicata: ne ho messa una");
        } else if unit == "pz" && factor == 1.0 && value >= 50.0 {
            // «500 riso» senza unità: sono grammi
            unit = "g";
            notes.push("unità non indicata: ho messo i grammi");
        }
        value = (value * 1000.0).round() / 1000.0;
        let mut issues: Vec<String> = notes.into_iter().map(String::from).collect();
        if name.is_empty() {
            issues.push("manca il nome".into());
        }
        if !(value > 0.0 && value <= 100_000.0) {
            issues.push("quantità non valida".into());
        }
        let (place, guessed) = match current {
            Some(p) => (p, false),
            None => (guess_place(&name), true),
        };
        out.push(json!({ "raw": raw.trim(), "name": name, "qty": value, "unit": unit, "place": place, "place_guessed": guessed, "expires": expires, "issues": issues }));
    }
    // Le righe con problemi gravi si segnalano, non si scartano in silenzio: l'anteprima le mostra.
    Ok(out)
}

// ---------- Nomi e conversioni ----------

fn stem(w: &str) -> String {
    let w = w.to_lowercase();
    let n = w.chars().count();
    if n > 3 && w.ends_with(['a', 'e', 'i', 'o']) {
        w[..w.len() - w.chars().last().map_or(0, char::len_utf8)].to_string()
    } else {
        w
    }
}

fn stems(name: &str) -> Vec<String> {
    name.split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty() && !STOP.contains(w) && !matches!(*w, "d" | "al" | "alla" | "con" | "e" | "in" | "da"))
        .map(stem)
        .collect()
}

/// 0 = stesse parole, 1 = tutte le parole dell'uno stanno nell'altro («Riso» e «Riso basmati»), None = diversi.
fn name_rank(item: &str, wanted: &str) -> Option<u8> {
    let (a, b) = (stems(item), stems(wanted));
    if a.is_empty() || b.is_empty() {
        return None;
    }
    let (a_in_b, b_in_a) = (a.iter().all(|w| b.contains(w)), b.iter().all(|w| a.contains(w)));
    match (a_in_b, b_in_a) {
        (true, true) => Some(0),
        (true, false) | (false, true) => Some(1),
        _ => None,
    }
}

/// Grammi di un'unità per un alimento (peso di 1 ml o di 1 pezzo), dalle unità note all'alimento.
fn grams_per(conn: &Connection, food_id: Option<i64>, unit: &str) -> Option<f64> {
    let id = food_id?;
    let units = dispatch(conn, "nutrition.foods.units", &json!({ "id": id })).ok()?;
    let wanted: &[&str] = if unit == "pz" { &["pezzo", "porzione"] } else { &["ml"] };
    for w in wanted {
        if let Some(g) = units.as_array()?.iter().find(|u| u["unit"] == *w).and_then(|u| u["grams"].as_f64()).filter(|g| *g > 0.0) {
            return Some(g);
        }
    }
    None
}

/// Converte una quantità fra le unità della credenza. Fra unità diverse serve un alimento che sappia i pesi.
fn convert(conn: &Connection, amount: f64, from: &str, to: &str, food_id: Option<i64>) -> Option<f64> {
    if from == to {
        return Some(amount);
    }
    let grams = if from == "g" { amount } else { amount * grams_per(conn, food_id, from)? };
    if to == "g" {
        Some(grams)
    } else {
        Some(grams / grams_per(conn, food_id, to)?)
    }
}

// ---------- Scalare quando si cucina ----------

struct Want {
    item_id: Option<i64>,
    food_id: Option<i64>,
    names: Vec<String>,
    amount: f64,
    unit: String,
    label: String,
    reference: Option<String>,
    /// Secchio da cui prendere: di base il disponibile, mai il riservato di un altro pasto.
    bucket: String,
    /// Se presente, il secchio è `reserved` e si spende solo quella riserva.
    reservation_key: Option<String>,
}

fn wants_from(list: &[Value]) -> CoreResult<Vec<Want>> {
    let mut out = Vec::new();
    for it in list {
        let (amount, unit) = match (opt_f(it, "amount"), opt_f(it, "grams")) {
            (Some(a), _) => (a, canon_unit(it["unit"].as_str().unwrap_or("g"))?.to_string()),
            (None, Some(g)) => (g, "g".to_string()),
            _ => return Err(bad("Per ogni alimento serve `amount` (con `unit`) o `grams`.")),
        };
        if !(positive3(amount) && amount <= 100_000.0) {
            return Err(bad("La quantità da scalare deve essere almeno 0,001."));
        }
        let mut names: Vec<String> = Vec::new();
        for k in ["name", "query"] {
            if let Some(n) = it[k].as_str().filter(|n| !n.trim().is_empty()) {
                names.push(n.to_string());
            }
        }
        let item_id = opt_i(it, "item_id");
        if item_id.is_none() && names.is_empty() && opt_i(it, "food_id").is_none() {
            return Err(bad("Per ogni alimento serve `item_id`, `food_id` o `name`."));
        }
        let label = names.first().cloned().unwrap_or_default();
        let reservation_key = opt_s(it, "reservation_key")
            .map(|k| check_key(&k))
            .transpose()?;
        let bucket = match (&reservation_key, it["bucket"].as_str()) {
            (Some(_), _) => "reserved".to_string(),
            (None, Some(b)) => canon_bucket(b)?.to_string(),
            (None, None) => "available".to_string(),
        };
        if bucket == "reserved" && reservation_key.is_none() {
            return Err(bad(
                "Il riservato si spende solo con la sua `reservation_key` (o si rilascia con pantry.release).",
            ));
        }
        out.push(Want {
            item_id,
            food_id: opt_i(it, "food_id"),
            names,
            amount,
            unit,
            label,
            reference: opt_s(it, "ref"),
            bucket,
            reservation_key,
        });
    }
    Ok(out)
}

/// Prepara cosa togliere dalla credenza, senza scrivere. Più righe uguali o più luoghi si consumano
/// a partire da ciò che scade prima. Ciò che non si trova o non si può convertire si dice.
fn plan_consume(conn: &Connection, wants: &[Want]) -> CoreResult<Vec<Value>> {
    // Quanto resta, per riga e secchio. Il riservato di una singola riserva si conta a parte,
    // dai suoi movimenti: è quello che si può spendere nominandola.
    let mut left: HashMap<(i64, String), f64> = HashMap::new();
    let all = raw_items(conn)?;
    for it in &all {
        let id = it["id"].as_i64().unwrap_or(0);
        for b in BUCKETS {
            left.insert((id, b.to_string()), it[b].as_f64().unwrap_or(0.0));
        }
    }
    let mut left_reservation: HashMap<(String, i64), f64> = HashMap::new();
    for r in rows(
        conn,
        "SELECT item_id, ref, SUM(delta) AS qty FROM pantry_moves
         WHERE bucket = 'reserved' AND ref LIKE 'riserva:%' GROUP BY item_id, ref",
        [],
    )? {
        if let (Some(id), Some(reference)) = (r["item_id"].as_i64(), r["ref"].as_str()) {
            left_reservation.insert(
                (reference.to_string(), id),
                round3(r["qty"].as_f64().unwrap_or(0.0)),
            );
        }
    }
    let have_of = |left: &HashMap<(i64, String), f64>,
                   left_reservation: &HashMap<(String, i64), f64>,
                   w: &Want,
                   id: i64|
     -> f64 {
        match &w.reservation_key {
            Some(k) => left_reservation
                .get(&(reservation_ref(k), id))
                .copied()
                .unwrap_or(0.0),
            None => left.get(&(id, w.bucket.clone())).copied().unwrap_or(0.0),
        }
    };
    let mut out = Vec::new();
    for w in wants {
        let mut cands: Vec<(u8, &Value)> = Vec::new();
        for it in &all {
            let id = it["id"].as_i64().unwrap_or(0);
            let rank = if w.item_id == Some(id) {
                Some(0)
            } else if w.item_id.is_some() {
                None
            } else if w.food_id.is_some() && it["food_id"].as_i64() == w.food_id {
                Some(0)
            } else {
                w.names.iter().filter_map(|n| name_rank(it["name"].as_str().unwrap_or(""), n)).min()
            };
            if let Some(r) = rank {
                if have_of(&left, &left_reservation, w, id) > 1e-9 {
                    cands.push((r, it));
                }
            }
        }
        // se c'è un'uguaglianza vera, le somiglianze si lasciano stare
        if let Some(best) = cands.iter().map(|c| c.0).min() {
            cands.retain(|c| c.0 == best);
        }
        cands.sort_by_key(|(_, it)| {
            (
                it["expires"].as_str().unwrap_or("9999-99-99").to_string(),
                it["id"].as_i64().unwrap_or(0),
            )
        });
        let mut line = json!({ "query": w.label, "amount": w.amount, "unit": w.unit, "moves": [], "ref": w.reference,
                                "bucket": w.bucket, "reservation_key": w.reservation_key });
        // Quanto dello stesso alimento sta negli altri secchi: chi legge l'anteprima lo vede.
        for b in BUCKETS {
            if b != w.bucket {
                let total: f64 = all
                    .iter()
                    .filter(|it| {
                        let id = it["id"].as_i64().unwrap_or(0);
                        w.item_id == Some(id)
                            || (w.item_id.is_none()
                                && ((w.food_id.is_some() && it["food_id"].as_i64() == w.food_id)
                                    || w.names.iter().any(|n| {
                                        name_rank(it["name"].as_str().unwrap_or(""), n) == Some(0)
                                    })))
                    })
                    .map(|it| it[b].as_f64().unwrap_or(0.0))
                    .sum();
                if total > 1e-9 {
                    line[format!("{b}_elsewhere")] = json!(round3(total));
                }
            }
        }
        if cands.is_empty() {
            // C'è, ma è riservato o cotto: si dice, non si prende in silenzio.
            let elsewhere: Vec<Value> = all
                .iter()
                .filter(|it| {
                    let id = it["id"].as_i64().unwrap_or(0);
                    let rank = if w.item_id == Some(id) {
                        Some(0)
                    } else if w.item_id.is_some() {
                        None
                    } else if w.food_id.is_some() && it["food_id"].as_i64() == w.food_id {
                        Some(0)
                    } else {
                        w.names
                            .iter()
                            .filter_map(|n| name_rank(it["name"].as_str().unwrap_or(""), n))
                            .min()
                    };
                    rank == Some(0)
                })
                .map(|it| json!({ "item_id": it["id"], "name": it["name"], "place": it["place"], "unit": it["unit"],
                                   "available": it["available"], "reserved": it["reserved"], "cooked": it["cooked"] }))
                .collect();
            if !elsewhere.is_empty() {
                line["elsewhere"] = json!(elsewhere);
            }
            line["status"] = json!("not_found");
            out.push(line);
            continue;
        }
        let mut remaining = w.amount; // nell'unità richiesta
        let mut unconvertible = false;
        let mut moves = Vec::new();
        for (rank, it) in cands {
            if remaining <= 1e-9 {
                break;
            }
            let id = it["id"].as_i64().unwrap_or(0);
            let unit = it["unit"].as_str().unwrap_or("g");
            let food = it["food_id"].as_i64().or(w.food_id);
            let Some(need) = convert(conn, remaining, &w.unit, unit, food) else {
                unconvertible = true;
                continue;
            };
            let have = have_of(&left, &left_reservation, w, id);
            let take = need.min(have);
            let back = if need > 0.0 { remaining * take / need } else { 0.0 };
            remaining -= back;
            if let Some(k) = &w.reservation_key {
                let slot = left_reservation
                    .entry((reservation_ref(k), id))
                    .or_insert(0.0);
                *slot = round3(*slot - take);
            }
            let slot = left.entry((id, w.bucket.clone())).or_insert(0.0);
            *slot = round3(*slot - take);
            moves.push(json!({ "item_id": id, "name": it["name"], "place": it["place"], "unit": unit, "delta": -round3(take), "before": round3(have), "after": round3(have - take), "bucket": w.bucket,
                               "ref": w.reservation_key.as_ref().map(|k| reservation_ref(k)), "match": if rank == 0 { "same" } else { "similar" } }));
        }
        let status = if moves.is_empty() && unconvertible {
            "no_conversion"
        } else if remaining > 1e-6 * w.amount.max(1.0) {
            "short"
        } else {
            "ok"
        };
        line["status"] = json!(status);
        line["moves"] = json!(moves);
        if status == "short" {
            line["missing"] = json!(round3(remaining));
        }
        out.push(line);
    }
    Ok(out)
}

fn apply_plan(conn: &Connection, plan: &[Value], reason: &str, reference: Option<&str>) -> CoreResult<usize> {
    let mut n = 0;
    for line in plan {
        for m in line["moves"].as_array().into_iter().flatten() {
            move_row(
                conn,
                m["item_id"].as_i64().unwrap_or(0),
                m["delta"].as_f64().unwrap_or(0.0),
                reason,
                &today(),
                m["ref"].as_str().or(line["ref"].as_str()).or(reference),
                m["bucket"].as_str().unwrap_or("available"),
            )?;
            n += 1;
        }
    }
    Ok(n)
}

fn consume_cmd(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let list = a["items"].as_array().filter(|l| !l.is_empty()).ok_or_else(|| bad("Serve almeno un alimento."))?;
    let wants = wants_from(list)?;
    let preview = is_preview(a);
    // Chi scrive conta dentro la sua transazione: un altro programma non può usare intanto la stessa quantità.
    let tx = if preview { None } else { Some(crate::store::begin(conn)?) };
    let plan = plan_consume(conn, &wants)?;
    let mut written = 0;
    if let Some(tx) = tx {
        written = apply_plan(conn, &plan, a["reason"].as_str().unwrap_or("pasto"), a["ref"].as_str())?;
        tx.commit()?;
    }
    Ok(json!({ "preview": preview, "saved": !preview, "items": plan, "moves_written": written }))
}

/// Dalla credenza al diario: registra un pasto e, se la persona lo vuole (`scale`, di base sì), toglie dalla credenza
/// ciò che si è usato. Senza `preview: false` non scrive niente e mostra i due effetti insieme.
fn log_meal(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let preview = is_preview(a);
    let scale = a["scale"].as_bool() != Some(false);
    // Pasto già messo da parte: si scala la riserva, non il disponibile (niente doppio conteggio).
    let reservation_key = opt_s(a, "reservation_key")
        .map(|k| check_key(&k))
        .transpose()?;
    let items = a["items"]
        .as_array()
        .filter(|l| !l.is_empty())
        .ok_or_else(|| bad("Scegli almeno un alimento."))?
        .clone();
    // Prima l'anteprima del diario: dice se tutto è chiaro (alimenti trovati, quantità note).
    let mut preview_args = json!({ "date": a["date"], "meal": a["meal"], "items": items, "preview": true });
    if !a["time"].is_null() {
        preview_args["time"] = a["time"].clone();
    }
    let diary = dispatch(conn, "nutrition.diary.log_text", &preview_args)?;
    let mut wants = Vec::new();
    for (idx, line) in diary["items"].as_array().into_iter().flatten().enumerate() {
        if line["status"] != "ok" {
            continue;
        }
        let src = &items[idx.min(items.len() - 1)];
        let mut w = json!({ "food_id": line["food_id"], "name": line["name"], "query": src["name"] });
        // con un'unità propria della credenza (pezzi, ml, grammi) si scala quella, senza passare dai grammi
        let native = match (src["unit"].as_str(), src["amount"].as_f64()) {
            (Some("pezzo"), Some(n)) => Some((n, "pz")),
            (Some("ml"), Some(n)) => Some((n, "ml")),
            (Some("g"), Some(n)) => Some((n, "g")),
            _ => None,
        };
        match native {
            Some((n, u)) => {
                w["amount"] = json!(n);
                w["unit"] = json!(u);
            }
            None => w["grams"] = line["grams"].clone(),
        }
        if let Some(k) = &reservation_key {
            w["reservation_key"] = json!(k);
        }
        wants.push(w);
    }
    let ready = diary["ready"] == true;
    // Come in `consume_cmd`; il pasto e ciò che toglie dalla credenza si salvano insieme.
    let tx = if !preview && ready { Some(crate::store::begin(conn)?) } else { None };
    let plan = if scale { plan_consume(conn, &wants_from(&wants)?)? } else { Vec::new() };
    let mut saved = false;
    if let Some(tx) = tx {
        let mut args = preview_args.clone();
        args["preview"] = json!(false);
        dispatch(conn, "nutrition.diary.log_text", &args)?;
        apply_plan(conn, &plan, "pasto", a["ref"].as_str())?;
        tx.commit()?;
        saved = true;
    }
    Ok(
        json!({ "preview": preview, "saved": saved, "ready": ready, "diary": diary, "pantry": plan, "scale": scale, "reservation_key": reservation_key }),
    )
}

// ---------- Dalla spesa alla credenza ----------

fn shift(date: chrono::NaiveDate, days: i64) -> String {
    (date + chrono::Duration::days(days)).to_string()
}

/// Le voci spuntate della spesa (cioè comprate) che si possono mettere in credenza. `names` sceglie quali;
/// senza, valgono tutte tranne quelle già passate. Senza `preview: false` mostra soltanto.
fn from_shopping(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let day = check_date(&opt_s(a, "date").unwrap_or_else(today))?;
    let from = opt_s(a, "from").unwrap_or_else(|| day.to_string());
    let to = opt_s(a, "to").unwrap_or_else(|| shift(day, 13));
    let shop = dispatch(conn, "nutrition.shopping.list", &json!({ "from": from, "to": to }))?;
    let chosen: Option<Vec<String>> = a["names"].as_array().map(|l| l.iter().filter_map(|x| x.as_str().map(|s| s.to_lowercase())).collect());
    let default_place = a["place"].as_str().map(canon_place).transpose()?;
    let mut out = Vec::new();
    let mut to_add = Vec::new();
    for it in shop["items"].as_array().into_iter().flatten() {
        if it["checked"] != true {
            continue;
        }
        let name = it["name"].as_str().unwrap_or("").to_string();
        let key = format!("spesa:{}", name.to_lowercase());
        let already: i64 = conn.query_row("SELECT COUNT(*) FROM pantry_moves WHERE ref = ?1 AND at >= ?2", (&key, shift(day, -7)), |r| r.get(0))?;
        let (qty, unit) = if it["manual"] == true { shop_quantity(&calc::join_thousands(it["quantity"].as_str().unwrap_or(""), calc::thousands_mark(a))) } else { (it["grams"].as_f64().unwrap_or(1.0), "g") };
        let place = default_place.unwrap_or_else(|| guess_place(&name));
        let include = match &chosen {
            Some(list) => list.contains(&name.to_lowercase()),
            None => already == 0,
        };
        out.push(json!({ "name": name, "qty": qty, "unit": unit, "place": place, "already": already > 0, "included": include, "department": it["department"] }));
        if include {
            to_add.push(json!({ "name": name, "qty": qty, "unit": unit, "place": place, "reason": "spesa", "ref": key }));
        }
    }
    let preview = is_preview(a);
    let mut saved = Value::Array(Vec::new());
    if !to_add.is_empty() {
        let r = add_many(conn, &json!({ "items": to_add, "preview": preview, "date": day.to_string(), "reason": "spesa" }))?;
        saved = r["items"].clone();
    }
    Ok(json!({ "preview": preview, "saved": !preview && !to_add.is_empty(), "items": out, "result": saved }))
}

/// Il testo di una voce scritta a mano («2 confezioni», «1 kg») → quantità e unità; senza numero vale 1 pezzo.
fn shop_quantity(text: &str) -> (f64, &'static str) {
    let toks = tokens(text);
    match toks.first().and_then(|t| parse_number(t)) {
        Some(n) => match toks.get(1).and_then(|t| unit_word(&t.to_lowercase())) {
            Some((u, k)) => (n * k, u),
            None => (n, "pz"),
        },
        None => (1.0, "pz"),
    }
}

// ---------- Pasti già registrati: proposta di scalare ----------

fn meal_key(date: &str, meal: &str, name: &str) -> String {
    format!("diario:{date}:{meal}:{}", name.to_lowercase())
}

/// Gli alimenti registrati nel diario di un giorno che corrispondono a qualcosa in credenza e che non sono stati
/// ancora scalati né scartati. Non scrive: la persona decide (con `apply_pending`). Mai in silenzio.
fn pending(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let date = opt_s(a, "date").unwrap_or_else(today);
    check_date(&date)?;
    let eaten = rows(
        conn,
        "SELECT d.meal AS meal, f.id AS food_id, f.name AS name, SUM(d.grams) AS grams FROM diary d JOIN foods f ON f.id = d.food_id
         WHERE d.date = ?1 AND d.status = 'eaten' AND d.planned = 0 GROUP BY d.meal, f.id ORDER BY MIN(d.id)",
        [&date],
    )?;
    let mut keys = Vec::new();
    let mut wants = Vec::new();
    for e in &eaten {
        let key = meal_key(&date, e["meal"].as_str().unwrap_or(""), e["name"].as_str().unwrap_or(""));
        let done: i64 = conn.query_row(
            "SELECT (SELECT COUNT(*) FROM pantry_moves WHERE ref = ?1) + (SELECT COUNT(*) FROM pantry_skips WHERE key = ?1)",
            [&key],
            |r| r.get(0),
        )?;
        if done == 0 {
            wants.push(json!({ "food_id": e["food_id"], "name": e["name"], "grams": e["grams"], "ref": key }));
            keys.push((key, e.clone()));
        }
    }
    let plan = if wants.is_empty() { Vec::new() } else { plan_consume(conn, &wants_from(&wants)?)? };
    let mut items = Vec::new();
    for (line, (key, e)) in plan.into_iter().zip(keys) {
        if !matches!(line["status"].as_str(), Some("ok") | Some("short")) {
            continue;
        }
        items.push(json!({ "key": key, "meal": e["meal"], "name": e["name"], "grams": e["grams"], "status": line["status"], "missing": line["missing"], "moves": line["moves"],
                           "reserved_elsewhere": line["reserved_elsewhere"], "cooked_elsewhere": line["cooked_elsewhere"] }));
    }
    Ok(json!({ "date": date, "items": items }))
}

/// Scala (o scarta) le proposte di `pending`. `keys` sceglie quali (senza, tutte). Con `skip: true` non si scala e
/// non si ripropone. Senza `preview: false` mostra soltanto.
fn apply_pending(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let date = opt_s(a, "date").unwrap_or_else(today);
    let p = pending(conn, &json!({ "date": date }))?;
    let chosen: Option<Vec<String>> = a["keys"].as_array().map(|l| l.iter().filter_map(|x| x.as_str().map(str::to_string)).collect());
    let picked: Vec<&Value> = p["items"].as_array().into_iter().flatten().filter(|x| chosen.as_ref().map_or(true, |c| c.iter().any(|k| x["key"] == k.as_str()))).collect();
    let preview = is_preview(a);
    let skip = a["skip"].as_bool() == Some(true);
    if !preview {
        let tx = conn.unchecked_transaction()?;
        for x in &picked {
            if skip {
                conn.execute("INSERT OR IGNORE INTO pantry_skips (key, at) VALUES (?1, ?2)", (x["key"].as_str(), today()))?;
            } else {
                apply_plan(conn, &[json!({ "moves": x["moves"], "ref": x["key"] })], "pasto", None)?;
            }
        }
        tx.commit()?;
    }
    Ok(json!({ "preview": preview, "saved": !preview, "skipped": skip, "items": picked }))
}

// ---------- La spesa, con da dove arrivano le voci e cosa c'è già in casa ----------

fn recipe_names(conn: &Connection, id: i64) -> Vec<String> {
    dispatch(conn, "nutrition.recipes.get", &json!({ "id": id }))
        .ok()
        .map(|r| r["items"].as_array().into_iter().flatten().filter_map(|x| x["name"].as_str().map(|n| n.to_lowercase())).collect())
        .unwrap_or_default()
}

/// Come `nutrition.shopping.list`, con in più per ogni voce: `sources` (da dove arriva) e `in_pantry` (quanto ce n'è già).
fn shopping(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let mut list = dispatch(conn, "nutrition.shopping.list", a)?;
    let (from, to) = (s(a, "from")?, s(a, "to")?);
    let mut by_name: HashMap<String, Vec<String>> = HashMap::new();
    let mut put = |name: &str, src: String| {
        let e = by_name.entry(name.to_lowercase()).or_default();
        if !e.contains(&src) {
            e.push(src);
        }
    };
    for x in rows(
        conn,
        "SELECT DISTINCT f.name AS name, f.recipe_id AS recipe_id FROM diary d JOIN foods f ON f.id = d.food_id WHERE (d.status = 'planned' OR d.planned = 1) AND d.date >= ?1 AND d.date <= ?2",
        (from, to),
    )? {
        match x["recipe_id"].as_i64() {
            Some(rid) => recipe_names(conn, rid).iter().for_each(|n| put(n, "Pasti previsti".into())),
            None => put(x["name"].as_str().unwrap_or(""), "Pasti previsti".into()),
        }
    }
    let plan_on = rows(conn, "SELECT enabled FROM plan_meta WHERE id = 1", [])?.first().is_some_and(|m| m["enabled"] == 1);
    if plan_on {
        for x in rows(conn, "SELECT DISTINCT name FROM plan_items WHERE date >= ?1 AND date <= ?2", (from, to))? {
            put(x["name"].as_str().unwrap_or(""), "Piano alimentare".into());
        }
    }
    for r in list["recipes"].as_array().cloned().unwrap_or_default() {
        if let Some(id) = r["id"].as_i64() {
            let title = dispatch(conn, "nutrition.recipes.get", &json!({ "id": id })).ok().and_then(|x| x["name"].as_str().map(str::to_string)).unwrap_or_default();
            for n in recipe_names(conn, id) {
                put(&n, format!("Ricetta: {title}"));
            }
        }
    }
    let stock = grouped(conn)?;
    for it in list["items"].as_array_mut().into_iter().flatten() {
        let name = it["name"].as_str().unwrap_or("").to_string();
        let mut sources = by_name.get(&name.to_lowercase()).cloned().unwrap_or_default();
        if it["manual"] == true {
            sources.insert(0, "Scritto da te".into());
        }
        it["sources"] = json!(sources);
        let have: Vec<Value> = stock
            .iter()
            .filter(|x| {
                x["qty"].as_f64().unwrap_or(0.0) > 0.0
                    && name_rank(x["name"].as_str().unwrap_or(""), &name) == Some(0)
            })
            .map(|x| json!({ "place": x["place"], "qty": x["qty"], "available": x["available"], "reserved": x["reserved"], "cooked": x["cooked"], "unit": x["unit"] }))
            .collect();
        it["in_pantry"] = json!(have);
    }
    Ok(list)
}

// ---------- Riserve: mettere da parte per un pasto o un giorno ----------

/// Le riserve raggruppate per chiave, con quanto resta di ognuna. Il resto si ricava dai movimenti
/// `reserved` con `ref = riserva:<chiave>`: rilasciare, consumare e cucinare da una riserva sono
/// movimenti negativi su quel ref, quindi due dispositivi convergono come per le quantità.
fn reservation_groups(conn: &Connection) -> CoreResult<Vec<Value>> {
    let rows = rows(
        conn,
        "SELECT r.key AS key, r.item_id AS item_id, r.label AS label, r.for_date AS for_date,
                r.created AS created, r.closed_at AS closed_at,
                i.name AS name, i.place AS place, i.unit AS unit,
                COALESCE((SELECT SUM(m.delta) FROM pantry_moves m
                          WHERE m.item_id = r.item_id AND m.bucket = 'reserved'
                            AND m.ref = 'riserva:' || r.key AND m.delta > 0), 0) AS initial,
                COALESCE((SELECT SUM(m.delta) FROM pantry_moves m
                          WHERE m.item_id = r.item_id AND m.bucket = 'reserved'
                            AND m.ref = 'riserva:' || r.key), 0) AS remaining
         FROM pantry_reservations r JOIN pantry_items i ON i.id = r.item_id
         ORDER BY r.created, r.key, r.id",
        [],
    )?;
    let mut out: Vec<Value> = Vec::new();
    for r in rows {
        let item = json!({ "item_id": r["item_id"], "name": r["name"], "place": r["place"], "unit": r["unit"],
                           "initial": round3(r["initial"].as_f64().unwrap_or(0.0)),
                           "remaining": round3(r["remaining"].as_f64().unwrap_or(0.0)) });
        match out.iter_mut().find(|g| g["key"] == r["key"]) {
            Some(g) => {
                // Stesso alimento riservato due volte nella stessa riserva: una riga sola.
                let items = g["items"].as_array_mut().unwrap();
                match items.iter_mut().find(|x| x["item_id"] == r["item_id"]) {
                    Some(x) => {
                        for k in ["initial", "remaining"] {
                            x[k] = json!(round3(
                                x[k].as_f64().unwrap_or(0.0) + item[k].as_f64().unwrap_or(0.0)
                            ));
                        }
                    }
                    None => items.push(item),
                }
                if g["closed_at"].is_null() {
                    g["closed_at"] = r["closed_at"].clone();
                }
            }
            None => out.push(json!({ "key": r["key"], "label": r["label"], "for_date": r["for_date"],
                                     "created": r["created"], "closed_at": r["closed_at"], "items": [item] })),
        }
    }
    for g in &mut out {
        let remaining: f64 = g["items"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|x| x["remaining"].as_f64().unwrap_or(0.0))
            .sum();
        g["status"] = json!(if remaining > 1e-9 { "active" } else { "done" });
    }
    Ok(out)
}

fn reservations(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let for_date = opt_s(a, "for_date");
    if let Some(d) = &for_date {
        check_date(d)?;
    }
    let status = opt_s(a, "status");
    let list: Vec<Value> = reservation_groups(conn)?
        .into_iter()
        .filter(|g| {
            for_date
                .as_ref()
                .is_none_or(|d| g["for_date"] == d.as_str())
        })
        .filter(|g| status.as_ref().is_none_or(|st| g["status"] == st.as_str()))
        .collect();
    Ok(json!({ "reservations": list }))
}

/// Mette da parte alimenti disponibili per un pasto o un giorno. Anteprima senza `preview: false`;
/// se qualcosa manca non scrive nulla (`ready: false`). Con la stessa `key` non riserva due volte.
fn reserve(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let key = match opt_s(a, "key") {
        Some(k) => check_key(&k)?,
        None => new_key()?,
    };
    if let Some(existing) = reservation_groups(conn)?
        .into_iter()
        .find(|g| g["key"] == key.as_str())
    {
        return Ok(
            json!({ "preview": false, "saved": false, "already": true, "ready": true,
                          "key": key, "reservation": existing }),
        );
    }
    let list = a["items"]
        .as_array()
        .filter(|l| !l.is_empty())
        .ok_or_else(|| bad("Serve almeno un alimento da mettere da parte."))?;
    let mut wants = wants_from(list)?;
    for w in &mut wants {
        if w.bucket != "available" {
            return Err(bad(
                "Si riserva solo dal disponibile: il cotto e il già riservato restano dove sono.",
            ));
        }
        w.bucket = "available".into();
    }
    let label = opt_s(a, "label").map(|l| l.trim().chars().take(80).collect::<String>());
    let for_date = opt_s(a, "for_date");
    if let Some(d) = &for_date {
        check_date(d)?;
    }
    let date = opt_s(a, "date").unwrap_or_else(today);
    check_date(&date)?;
    let plan = plan_consume(conn, &wants)?;
    let ready = plan.iter().all(|l| l["status"] == "ok");
    let preview = is_preview(a);
    let mut saved = false;
    if !preview && ready {
        let reference = reservation_ref(&key);
        let tx = conn.unchecked_transaction()?;
        for line in &plan {
            for m in line["moves"].as_array().into_iter().flatten() {
                let item_id = m["item_id"].as_i64().unwrap_or(0);
                let qty = -m["delta"].as_f64().unwrap_or(0.0);
                conn.execute(
                    "INSERT INTO pantry_reservations (key, item_id, label, for_date, created) VALUES (?1,?2,?3,?4,?5)",
                    (&key, item_id, &label, &for_date, &date),
                )?;
                move_row(
                    conn,
                    item_id,
                    -qty,
                    "riserva",
                    &date,
                    Some(&reference),
                    "available",
                )?;
                move_row(
                    conn,
                    item_id,
                    qty,
                    "riserva",
                    &date,
                    Some(&reference),
                    "reserved",
                )?;
            }
        }
        tx.commit()?;
        saved = true;
    }
    let reservation = if saved {
        reservation_groups(conn)?
            .into_iter()
            .find(|g| g["key"] == key.as_str())
    } else {
        None
    };
    Ok(
        json!({ "preview": preview, "saved": saved, "ready": ready, "key": key,
               "label": label, "for_date": for_date, "items": plan, "reservation": reservation }),
    )
}

/// Rilascia una riserva (torna disponibile) o la consuma (esce dalla credenza), tutta o in parte.
/// Le quantità parziali sono nell'unità dell'alimento, per `item_id`. Anteprima senza `preview: false`.
fn reservation_use(conn: &Connection, a: &Value, consume: bool) -> CoreResult<Value> {
    let key = check_key(&s(a, "key")?)?;
    let group = reservation_groups(conn)?
        .into_iter()
        .find(|g| g["key"] == key.as_str())
        .ok_or_else(|| CoreError::not_found("riserva"))?;
    let items = group["items"].as_array().cloned().unwrap_or_default();
    let wanted: Vec<(i64, f64)> = match a["items"].as_array().filter(|l| !l.is_empty()) {
        Some(list) => {
            let mut out: Vec<(i64, f64)> = Vec::new();
            for it in list {
                let id = i(it, "item_id")?;
                let amount = f(it, "amount")?;
                if !positive3(amount) {
                    return Err(bad("La quantità deve essere almeno 0,001."));
                }
                match out.iter_mut().find(|(x, _)| *x == id) {
                    Some(slot) => slot.1 += amount,
                    None => out.push((id, amount)),
                }
            }
            out
        }
        None => items
            .iter()
            .filter_map(|x| {
                let remaining = x["remaining"].as_f64().unwrap_or(0.0);
                (remaining > 1e-9).then(|| (x["item_id"].as_i64().unwrap_or(0), remaining))
            })
            .collect(),
    };
    if wanted.is_empty() {
        return Ok(
            json!({ "preview": false, "saved": false, "already": true, "key": key,
                          "reservation": group }),
        );
    }
    let mut detail = Vec::new();
    for (id, amount) in &wanted {
        let item = items
            .iter()
            .find(|x| x["item_id"].as_i64() == Some(*id))
            .ok_or_else(|| bad(format!("L'alimento {id} non è in questa riserva.")))?;
        let remaining = item["remaining"].as_f64().unwrap_or(0.0);
        if *amount > remaining + 1e-9 {
            return Err(bad(format!(
                "Nella riserva di {} restano {remaining} {}, non {amount}.",
                item["name"].as_str().unwrap_or(""),
                item["unit"].as_str().unwrap_or("")
            )));
        }
        detail.push(json!({ "item_id": id, "name": item["name"], "place": item["place"], "unit": item["unit"],
                            "amount": round3(*amount), "before": remaining, "after": round3(remaining - amount) }));
    }
    let preview = is_preview(a);
    let date = opt_s(a, "date").unwrap_or_else(today);
    check_date(&date)?;
    let mut saved = false;
    if !preview {
        let reference = reservation_ref(&key);
        let tx = conn.unchecked_transaction()?;
        for (id, amount) in &wanted {
            move_row(
                conn,
                *id,
                -*amount,
                if consume { "pasto" } else { "rilascio" },
                &date,
                Some(&reference),
                "reserved",
            )?;
            if !consume {
                move_row(
                    conn,
                    *id,
                    *amount,
                    "rilascio",
                    &date,
                    Some(&reference),
                    "available",
                )?;
            }
        }
        let left: f64 = reservation_groups(conn)?
            .iter()
            .find(|g| g["key"] == key.as_str())
            .map(|g| {
                g["items"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .map(|x| x["remaining"].as_f64().unwrap_or(0.0))
                    .sum()
            })
            .unwrap_or(0.0);
        if left <= 1e-9 {
            conn.execute(
                "UPDATE pantry_reservations SET closed_at = ?1 WHERE key = ?2 AND closed_at IS NULL",
                (&date, &key),
            )?;
        }
        tx.commit()?;
        saved = true;
    }
    let reservation = if saved {
        reservation_groups(conn)?
            .into_iter()
            .find(|g| g["key"] == key.as_str())
    } else {
        Some(group)
    };
    Ok(json!({ "preview": preview, "saved": saved, "key": key,
               "action": if consume { "consume" } else { "release" },
               "items": detail, "reservation": reservation }))
}

// ---------- Meal-prep: batch di porzioni già cotte ----------

/// I batch con porzioni rimaste, scadenza e ingredienti usati. Lo stato si ricava: buttato,
/// finito, scaduto (si può ancora consumare, ma si vede) o attivo.
fn batch_rows(conn: &Connection, date: &str) -> CoreResult<Vec<Value>> {
    let day = check_date(date)?;
    let mut out = rows(
        conn,
        "SELECT b.id, b.key, b.name, b.place, b.prepared_on, b.storage_since, b.expires,
                b.portions, b.note, b.created, b.discarded_at,
                COALESCE((SELECT SUM(m.delta) FROM pantry_batch_moves m WHERE m.batch_id = b.id), 0) AS remaining
         FROM pantry_batches b ORDER BY b.expires IS NULL, b.expires, b.id",
        [],
    )?;
    for b in &mut out {
        let remaining = round3(b["remaining"].as_f64().unwrap_or(0.0));
        b["remaining"] = json!(remaining);
        let left = b["expires"]
            .as_str()
            .and_then(|e| chrono::NaiveDate::parse_from_str(e, "%Y-%m-%d").ok())
            .map(|e| (e - day).num_days());
        b["days_left"] = json!(left);
        b["status"] = json!(if !b["discarded_at"].is_null() {
            "discarded"
        } else if remaining <= 1e-9 {
            "finished"
        } else if left.is_some_and(|d| d < 0) {
            "expired"
        } else {
            "active"
        });
        b["ingredients"] = json!(rows(
            conn,
            "SELECT item_id, name, qty, unit, bucket FROM pantry_batch_items WHERE batch_id = ?1 ORDER BY id",
            [b["id"].as_i64().unwrap_or(0)],
        )?);
    }
    Ok(out)
}

fn batches(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let date = opt_s(a, "date").unwrap_or_else(today);
    check_date(&date)?;
    let place = a["place"].as_str().map(canon_place).transpose()?;
    let status = opt_s(a, "status");
    let list: Vec<Value> = batch_rows(conn, &date)?
        .into_iter()
        .filter(|b| place.is_none_or(|p| b["place"] == p))
        .filter(|b| status.as_ref().is_none_or(|st| b["status"] == st.as_str()))
        .collect();
    Ok(json!({ "batches": list }))
}

/// Cucina un batch di meal-prep: scala gli ingredienti una volta sola (disponibile, cotto o una
/// riserva nominata) e crea le porzioni. Se un ingrediente manca non scrive nulla (`ready: false`).
/// Anteprima senza `preview: false`. Con la stessa `key` non cucina due volte.
fn cook_batch(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let key = opt_s(a, "key").map(|k| check_key(&k)).transpose()?;
    if let Some(k) = &key {
        if let Some(existing) = batch_rows(conn, &today())?
            .into_iter()
            .find(|b| b["key"] == k.as_str())
        {
            return Ok(
                json!({ "preview": false, "saved": false, "already": true, "ready": true,
                              "key": k, "batch": existing }),
            );
        }
    }
    let name = capitalize(s(a, "name")?);
    if name.is_empty() || name.chars().count() > 80 {
        return Err(bad("Serve il nome del batch (al massimo 80 lettere)."));
    }
    let portions = f(a, "portions")?;
    if !(positive3(portions) && portions <= 10_000.0) {
        return Err(bad("Le porzioni devono essere almeno 0,001."));
    }
    let place = canon_place(a["place"].as_str().unwrap_or("Frigo"))?;
    let prepared_on = opt_s(a, "prepared_on")
        .or_else(|| opt_s(a, "date"))
        .unwrap_or_else(today);
    check_date(&prepared_on)?;
    let expires = match a["expires"].as_str().filter(|e| !e.is_empty()) {
        Some(e) => {
            if check_date(e)? < check_date(&prepared_on)? {
                return Err(bad("La scadenza è prima della preparazione."));
            }
            Some(e.to_string())
        }
        None => None,
    };
    let list = a["items"]
        .as_array()
        .filter(|l| !l.is_empty())
        .ok_or_else(|| bad("Serve almeno un ingrediente."))?;
    let wants = wants_from(list)?;
    let plan = plan_consume(conn, &wants)?;
    let ready = plan.iter().all(|l| l["status"] == "ok");
    let preview = is_preview(a);
    let days_left = expires
        .as_deref()
        .and_then(|e| chrono::NaiveDate::parse_from_str(e, "%Y-%m-%d").ok())
        .map(|e| (e - chrono::Local::now().date_naive()).num_days());
    let ingredients: Vec<Value> = plan
        .iter()
        .flat_map(|l| l["moves"].as_array().cloned().unwrap_or_default())
        .map(|m| {
            json!({ "item_id": m["item_id"], "name": m["name"],
                         "qty": round3(-m["delta"].as_f64().unwrap_or(0.0)),
                         "unit": m["unit"], "bucket": m["bucket"] })
        })
        .collect();
    let mut batch = json!({ "key": key, "name": name, "place": place, "prepared_on": prepared_on,
                            "storage_since": prepared_on, "expires": expires, "portions": round3(portions),
                            "remaining": round3(portions), "days_left": days_left,
                            "status": if days_left.is_some_and(|d| d < 0) { "expired" } else { "active" },
                            "note": a["note"], "ingredients": ingredients });
    let mut saved = false;
    if !preview && ready {
        let reference = key.as_ref().map(|k| format!("batch:{k}"));
        let tx = conn.unchecked_transaction()?;
        apply_plan(conn, &plan, "meal-prep", reference.as_deref())?;
        conn.execute(
            "INSERT INTO pantry_batches (key, name, place, prepared_on, storage_since, expires, portions, note, created)
             VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9)",
            (&key, &name, place, &prepared_on, &prepared_on, &expires, round3(portions), a["note"].as_str(), today()),
        )?;
        let batch_id = conn.last_insert_rowid();
        conn.execute(
            "INSERT INTO pantry_batch_moves (batch_id, delta, reason, at, ref) VALUES (?1,?2,'preparato',?3,?4)",
            (batch_id, round3(portions), &prepared_on, &reference),
        )?;
        for line in &plan {
            for m in line["moves"].as_array().into_iter().flatten() {
                conn.execute(
                    "INSERT INTO pantry_batch_items (batch_id, item_id, name, qty, unit, bucket) VALUES (?1,?2,?3,?4,?5,?6)",
                    (batch_id, m["item_id"].as_i64(), m["name"].as_str().unwrap_or(""),
                     round3(-m["delta"].as_f64().unwrap_or(0.0)), m["unit"].as_str().unwrap_or("g"),
                     m["bucket"].as_str().unwrap_or("available")),
                )?;
            }
        }
        tx.commit()?;
        saved = true;
        if let Some(found) = batch_rows(conn, &today())?
            .into_iter()
            .find(|b| b["id"].as_i64() == Some(batch_id))
        {
            batch = found;
        }
    }
    Ok(json!({ "preview": preview, "saved": saved, "ready": ready, "batch": batch, "items": plan }))
}

/// Mangia porzioni di un batch (scala solo il batch: gli ingredienti sono già usciti alla cottura)
/// oppure le butta. Anteprima senza `preview: false`.
fn batch_use(conn: &Connection, a: &Value, discard: bool) -> CoreResult<Value> {
    let id = i(a, "id")?;
    let date = opt_s(a, "date").unwrap_or_else(today);
    check_date(&date)?;
    let batch = batch_rows(conn, &date)?
        .into_iter()
        .find(|b| b["id"].as_i64() == Some(id))
        .ok_or_else(|| CoreError::not_found("batch di meal-prep"))?;
    let remaining = batch["remaining"].as_f64().unwrap_or(0.0);
    let portions = match opt_f(a, "portions") {
        Some(p) => p,
        None if discard => remaining,
        None => 1.0,
    };
    if discard && remaining <= 1e-9 {
        return Ok(json!({ "preview": false, "saved": false, "already": true, "batch": batch }));
    }
    if !positive3(portions) {
        return Err(bad("Le porzioni devono essere almeno 0,001."));
    }
    if portions > remaining + 1e-9 {
        return Err(bad(format!(
            "Di {} restano {remaining} porzioni, non {portions}.",
            batch["name"].as_str().unwrap_or("")
        )));
    }
    let preview = is_preview(a);
    let mut saved = false;
    if !preview {
        let tx = conn.unchecked_transaction()?;
        conn.execute(
            "INSERT INTO pantry_batch_moves (batch_id, delta, reason, at, ref) VALUES (?1,?2,?3,?4,?5)",
            (id, -round3(portions), if discard { "buttato" } else { "pasto" }, &date, a["ref"].as_str()),
        )?;
        if discard && portions >= remaining - 1e-9 {
            conn.execute(
                "UPDATE pantry_batches SET discarded_at = ?1 WHERE id = ?2 AND discarded_at IS NULL",
                (&date, id),
            )?;
        }
        tx.commit()?;
        saved = true;
    }
    let after = if saved {
        batch_rows(conn, &date)?
            .into_iter()
            .find(|b| b["id"].as_i64() == Some(id))
            .unwrap_or(batch)
    } else {
        let mut b = batch;
        b["remaining"] = json!(round3(remaining - portions));
        b
    };
    Ok(json!({ "preview": preview, "saved": saved,
               "action": if discard { "discard" } else { "consume" },
               "portions": round3(portions), "batch": after }))
}

/// Sposta un batch (freezer → frigo per scongelare), cambia scadenza, nome o nota.
/// Anteprima senza `preview: false`; `storage_since` segna da quando sta nel nuovo luogo.
fn batch_set(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let id = i(a, "id")?;
    row(
        conn,
        "SELECT id FROM pantry_batches WHERE id = ?1",
        [id],
        "batch di meal-prep",
    )?;
    let date = opt_s(a, "date").unwrap_or_else(today);
    check_date(&date)?;
    let preview = is_preview(a);
    let tx = conn.unchecked_transaction()?;
    if let Some(p) = a["place"].as_str() {
        conn.execute(
            "UPDATE pantry_batches SET place = ?1, storage_since = ?2 WHERE id = ?3",
            (canon_place(p)?, &date, id),
        )?;
    }
    if let Some(n) = a["name"].as_str() {
        let n = capitalize(n);
        if n.is_empty() {
            return Err(bad("Il nome non può essere vuoto."));
        }
        conn.execute("UPDATE pantry_batches SET name = ?1 WHERE id = ?2", (n, id))?;
    }
    if a.get("expires").is_some() {
        match a["expires"].as_str().filter(|e| !e.is_empty()) {
            Some(e) => {
                check_date(e)?;
                conn.execute(
                    "UPDATE pantry_batches SET expires = ?1 WHERE id = ?2",
                    (e, id),
                )?;
            }
            None => {
                conn.execute(
                    "UPDATE pantry_batches SET expires = NULL WHERE id = ?1",
                    [id],
                )?;
            }
        }
    }
    if let Some(n) = a.get("note").filter(|n| n.is_string() || n.is_null()) {
        let t = n.as_str().map(str::trim).filter(|t| !t.is_empty());
        conn.execute("UPDATE pantry_batches SET note = ?1 WHERE id = ?2", (t, id))?;
    }
    let batch = batch_rows(conn, &date)?
        .into_iter()
        .find(|b| b["id"].as_i64() == Some(id));
    finish(tx, preview)?;
    Ok(json!({ "preview": preview, "saved": !preview, "batch": batch }))
}

/// Cuoce un singolo alimento: esce dal disponibile (o da una riserva) e rientra come cotto,
/// con la resa dichiarata (`cooked_qty`, di base uguale). Per piatti composti usa `cook`.
fn cook_item(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let mut want_args = json!({ "item_id": a["item_id"], "food_id": a["food_id"], "name": a["name"],
                                "amount": a["amount"], "grams": a["grams"], "unit": a["unit"],
                                "bucket": a["from_bucket"], "reservation_key": a["reservation_key"] });
    if want_args["bucket"].is_null() && want_args["reservation_key"].is_null() {
        want_args["bucket"] = json!("available");
    }
    if want_args["bucket"] == "cooked" {
        return Err(bad(
            "È già cotto: consumalo con pantry.consume e bucket cooked.",
        ));
    }
    let wants = wants_from(&[want_args])?;
    let plan = plan_consume(conn, &wants)?;
    let ready = plan.iter().all(|l| l["status"] == "ok");
    let preview = is_preview(a);
    let date = opt_s(a, "date").unwrap_or_else(today);
    check_date(&date)?;
    let source = plan[0]["moves"].as_array().and_then(|m| m.first()).cloned();
    let mut cooked = Value::Null;
    let mut saved = false;
    if ready {
        let src = source.clone().unwrap_or(Value::Null);
        // Il crudo può venire da più righe (due scadenze, due luoghi): la resa di base è la somma, non la prima.
        let taken: Vec<&Value> = plan[0]["moves"].as_array().into_iter().flatten().collect();
        let amount: f64 = -taken.iter().map(|m| m["delta"].as_f64().unwrap_or(0.0)).sum::<f64>();
        if opt_f(a, "cooked_qty").is_none() && taken.iter().any(|m| m["unit"] != src["unit"]) {
            return Err(bad("Il crudo è segnato in unità diverse: scrivi quanto pesa da cotto (cooked_qty)."));
        }
        let cooked_qty = opt_f(a, "cooked_qty").unwrap_or(amount);
        if !(positive3(cooked_qty) && cooked_qty <= 100_000.0) {
            return Err(bad("La quantità cotta deve essere almeno 0,001."));
        }
        let target = json!({ "name": opt_s(a, "target_name").unwrap_or_else(|| src["name"].as_str().unwrap_or("").to_string()),
                             "place": a["place"].as_str().unwrap_or("Frigo"),
                             "qty": cooked_qty,
                             "unit": a["cooked_unit"].as_str().unwrap_or_else(|| src["unit"].as_str().unwrap_or("g")),
                             "expires": a["expires"], "note": a["note"], "bucket": "cooked", "reason": "cottura" });
        let tx = conn.unchecked_transaction()?;
        apply_plan(conn, &plan, "cottura", None)?;
        cooked = add_one(conn, &target, &date, "cottura")?;
        finish(tx, preview)?;
        saved = !preview;
    }
    Ok(
        json!({ "preview": preview, "saved": saved, "ready": ready, "items": plan, "cooked": cooked }),
    )
}

// ---------- Dati di prova ----------

fn seed_demo(conn: &Connection) -> CoreResult<()> {
    let day = today();
    let soon = shift(chrono::Local::now().date_naive(), 2);
    let items: [(&str, &str, &str, f64, Option<&str>); 6] = [
        ("Frigo", "Uova", "pz", 6.0, None),
        ("Frigo", "Zucchine", "pz", 2.0, Some(soon.as_str())),
        ("Frigo", "Latte", "ml", 1000.0, Some(soon.as_str())),
        ("Dispensa", "Riso", "g", 500.0, None),
        ("Dispensa", "Pasta", "g", 800.0, None),
        ("Freezer", "Piselli surgelati", "g", 450.0, None),
    ];
    let mut rice_id = 0;
    for (place, name, unit, qty, exp) in items {
        conn.execute("INSERT INTO pantry_items (place, name, unit, expires, created) VALUES (?1,?2,?3,?4,?5)", (place, name, unit, exp, &day))?;
        let id = conn.last_insert_rowid();
        if name == "Riso" {
            rice_id = id;
        }
        move_row(conn, id, qty, "carico", &day, None, "available")?;
    }
    // Un batch di meal-prep e una riserva, per vedere subito come si mostrano.
    conn.execute(
        "INSERT INTO pantry_batches (key, name, place, prepared_on, storage_since, expires, portions, created)
         VALUES ('demo-batch-1', 'Minestra di verdure', 'Frigo', ?1, ?1, ?2, 4, ?1)",
        (&day, &soon),
    )?;
    let batch_id = conn.last_insert_rowid();
    conn.execute(
        "INSERT INTO pantry_batch_moves (batch_id, delta, reason, at, ref) VALUES (?1, 4, 'preparato', ?2, 'batch:demo-batch-1')",
        (batch_id, &day),
    )?;
    conn.execute(
        "INSERT INTO pantry_batch_items (batch_id, name, qty, unit, bucket) VALUES (?1, 'Zucchine', 2, 'pz', 'available')",
        [batch_id],
    )?;
    conn.execute(
        "INSERT INTO pantry_reservations (key, item_id, label, for_date, created) VALUES ('demo-riserva-1', ?1, 'Pranzo di domani', ?2, ?3)",
        (rice_id, shift(chrono::Local::now().date_naive(), 1), &day),
    )?;
    move_row(
        conn,
        rice_id,
        -100.0,
        "riserva",
        &day,
        Some("riserva:demo-riserva-1"),
        "available",
    )?;
    move_row(
        conn,
        rice_id,
        100.0,
        "riserva",
        &day,
        Some("riserva:demo-riserva-1"),
        "reserved",
    )?;
    Ok(())
}

#[cfg(test)]
mod tests;
