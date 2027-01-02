//! Area Nutrizione: alimenti, diario, ricette, pasti salvati, obiettivi, settimana, dispendio e piano del nutrizionista.
//! Modulo di Nutrizione: aggiunge comandi qui e migrazioni in coda.

use crate::calc;
use crate::store::{f, i, opt_f, opt_i, opt_s, row, rows, s};
use crate::{Area, CoreError, CoreResult};
use rusqlite::Connection;
use serde_json::{json, Value};

pub const AREA: Area = Area {
    name: "nutrition",
    migrations: &[
        r#"
CREATE TABLE foods (id INTEGER PRIMARY KEY, name TEXT NOT NULL, brand TEXT, barcode TEXT UNIQUE,
    kcal REAL NOT NULL, protein REAL NOT NULL DEFAULT 0, carbs REAL NOT NULL DEFAULT 0, fat REAL NOT NULL DEFAULT 0,
    fiber REAL, sugar REAL, salt REAL, portion_g REAL, portion_name TEXT, source TEXT NOT NULL DEFAULT 'Dati di prova',
    custom INTEGER NOT NULL DEFAULT 0, recipe_id INTEGER);
CREATE TABLE diary (id INTEGER PRIMARY KEY, date TEXT NOT NULL, meal TEXT NOT NULL, time TEXT,
    food_id INTEGER NOT NULL REFERENCES foods(id), grams REAL NOT NULL, planned INTEGER NOT NULL DEFAULT 0);
CREATE TABLE recipes (id INTEGER PRIMARY KEY, name TEXT NOT NULL, servings REAL NOT NULL DEFAULT 1, note TEXT);
CREATE TABLE recipe_items (id INTEGER PRIMARY KEY, recipe_id INTEGER NOT NULL REFERENCES recipes(id) ON DELETE CASCADE,
    food_id INTEGER NOT NULL REFERENCES foods(id), grams REAL NOT NULL);
CREATE TABLE saved_meals (id INTEGER PRIMARY KEY, name TEXT NOT NULL, items TEXT NOT NULL);
CREATE TABLE goals (date_from TEXT PRIMARY KEY, kcal REAL NOT NULL, protein REAL NOT NULL, carbs REAL NOT NULL, fat REAL NOT NULL,
    visible TEXT NOT NULL DEFAULT 'kcal,protein,carbs,fat');
CREATE TABLE profile (id INTEGER PRIMARY KEY CHECK (id = 1), height_cm REAL, birth_year INTEGER, sex TEXT, activity REAL,
    weekly_change_kg REAL);
"#,
        // v2: grassi saturi e preferiti sugli alimenti; piano del nutrizionista (importato, spento di base).
        r#"
ALTER TABLE foods ADD COLUMN saturated REAL;
ALTER TABLE foods ADD COLUMN favorite INTEGER NOT NULL DEFAULT 0;
CREATE TABLE plan_items (id INTEGER PRIMARY KEY, date TEXT NOT NULL, meal TEXT NOT NULL, time TEXT, name TEXT NOT NULL,
    grams REAL NOT NULL, food_id INTEGER REFERENCES foods(id));
CREATE TABLE plan_meta (id INTEGER PRIMARY KEY CHECK (id = 1), enabled INTEGER NOT NULL DEFAULT 0, author TEXT, updated TEXT,
    share_diary INTEGER NOT NULL DEFAULT 0);
"#,
        // v3: traccia veloce, cioè energia e macro scritti a mano senza un alimento.
        r#"
CREATE TABLE quick_entries (id INTEGER PRIMARY KEY, date TEXT NOT NULL, meal TEXT NOT NULL, time TEXT, label TEXT,
    kcal REAL NOT NULL, protein REAL NOT NULL DEFAULT 0, carbs REAL NOT NULL DEFAULT 0, fat REAL NOT NULL DEFAULT 0);
"#,
        // v4: acqua bevuta per giorno e impostazioni dell'area (traguardo dell'acqua e simili).
        r#"
CREATE TABLE water (date TEXT PRIMARY KEY, ml REAL NOT NULL DEFAULT 0);
CREATE TABLE nutri_prefs (key TEXT PRIMARY KEY, value TEXT NOT NULL);
"#,
        // v5: cose già prese nella lista della spesa.
        "CREATE TABLE shopping_checked (name TEXT PRIMARY KEY);",
        // v6: quanto pesa un'unità di misura per un alimento.
        "CREATE TABLE food_units (food_id INTEGER NOT NULL, unit TEXT NOT NULL, grams REAL NOT NULL, PRIMARY KEY (food_id, unit));",
        // v7: voci della spesa scritte a mano.
        "CREATE TABLE shopping_extra (name TEXT PRIMARY KEY COLLATE NOCASE, quantity TEXT);",
        // v8: chi ha scritto obiettivi e piano (vuoto = la persona; altrimenti il client MCP) e stato di revisione.
        r#"
ALTER TABLE goals ADD COLUMN written_by TEXT;
ALTER TABLE goals ADD COLUMN review TEXT NOT NULL DEFAULT 'unreviewed';
ALTER TABLE plan_meta ADD COLUMN written_by TEXT;
ALTER TABLE plan_meta ADD COLUMN review TEXT NOT NULL DEFAULT 'unreviewed';
"#,
        // v9: alcol nelle voci veloci; obiettivo diverso per giorno della settimana (1 = lunedì) accanto alla riga di `goals`
        // con la stessa data; obiettivi di peso con lo storico; passi del giorno.
        r#"
ALTER TABLE quick_entries ADD COLUMN alcohol REAL NOT NULL DEFAULT 0;
CREATE TABLE goal_days (date_from TEXT NOT NULL, weekday INTEGER NOT NULL, kcal REAL NOT NULL, protein REAL NOT NULL, carbs REAL NOT NULL,
    fat REAL NOT NULL, PRIMARY KEY (date_from, weekday));
CREATE TABLE weight_goals (id INTEGER PRIMARY KEY, start_date TEXT NOT NULL, start_kg REAL NOT NULL, target_kg REAL NOT NULL, weekly_kg REAL,
    ended_on TEXT, end_kg REAL, written_by TEXT);
CREATE TABLE steps (date TEXT PRIMARY KEY, count INTEGER NOT NULL, source TEXT);
"#,
        // v10: indici del diario per alimento (conteggio d'uso nell'elenco alimenti) e per giorno (letture giorno per giorno).
        "CREATE INDEX IF NOT EXISTS diary_food ON diary(food_id); CREATE INDEX IF NOT EXISTS diary_date ON diary(date);",
        // v11: una voce stimata conserva quantità e natura di stima, così resta modificabile come le altre.
        "ALTER TABLE quick_entries ADD COLUMN grams REAL; ALTER TABLE quick_entries ADD COLUMN estimated INTEGER NOT NULL DEFAULT 0;",
        // v12: stato della voce (prevista, mangiata, saltata, condivisa, buttata, avanzata) su diario e voci
        // veloci. `planned` resta come specchio legacy (1 solo se status = 'planned'): le letture vecchie e i
        // dispositivi non aggiornati continuano a distinguere previsto e registrato. Nei totali conta solo
        // 'eaten'. `diary_rewrites` conserva com'era la giornata prima di una riscrittura, per annullarla:
        // contiene id locali, quindi non si sincronizza (vedi EXCLUDED in sync.rs), ma si esporta con tutto
        // l'archivio, dove gli id restano gli stessi.
        r#"
ALTER TABLE diary ADD COLUMN status TEXT NOT NULL DEFAULT 'eaten'
    CHECK (status IN ('planned','eaten','skipped','shared','discarded','leftover'));
-- senza orologio
UPDATE diary SET status = 'planned' WHERE planned = 1;
ALTER TABLE quick_entries ADD COLUMN status TEXT NOT NULL DEFAULT 'eaten'
    CHECK (status IN ('planned','eaten','skipped','shared','discarded','leftover'));
CREATE TABLE diary_rewrites (id INTEGER PRIMARY KEY, date TEXT NOT NULL, before TEXT NOT NULL,
    after TEXT NOT NULL, undone INTEGER NOT NULL DEFAULT 0);
CREATE INDEX diary_date_status ON diary(date, status);
CREATE INDEX quick_date_status ON quick_entries(date, status);
"#,
    ],
    tables: &["foods", "diary", "recipes", "recipe_items", "saved_meals", "goals", "profile", "plan_items", "plan_meta", "quick_entries", "water", "nutri_prefs", "shopping_checked", "food_units", "shopping_extra", "goal_days", "weight_goals", "steps", "diary_rewrites", "day_totals"],
    handle,
    summary,
    seed_demo,
};

const MEALS: [&str; 4] = ["Colazione", "Pranzo", "Cena", "Spuntino"];
const MONTHS: [&str; 12] = ["gen", "feb", "mar", "apr", "mag", "giu", "lug", "ago", "set", "ott", "nov", "dic"];

/// I valori oltre a energia e macro che la banca alimenti contiene (grammi). Minerali e vitamine non ci sono.
const OTHERS: [(&str, &str); 4] = [("fiber", "Fibre"), ("sugar", "Zuccheri"), ("saturated", "Grassi saturi"), ("salt", "Sale")];

pub(crate) fn r1(x: f64) -> f64 {
    (x * 10.0).round() / 10.0
}

pub(crate) fn check_meal(m: &str) -> CoreResult<()> {
    if MEALS.contains(&m) { Ok(()) } else { Err(CoreError::new("invalid_argument", format!("Pasto non valido: {m}"))) }
}

pub(crate) fn check_date(d: &str) -> CoreResult<chrono::NaiveDate> {
    chrono::NaiveDate::parse_from_str(d, "%Y-%m-%d").map_err(|_| CoreError::new("invalid_argument", format!("Data non valida: {d}")))
}

fn check_grams(g: f64) -> CoreResult<()> {
    if g.is_finite() && g > 0.0 && g <= 20000.0 { Ok(()) } else { Err(CoreError::new("invalid_argument", "La quantità deve essere maggiore di zero.")) }
}

/// Una modifica che non tocca righe è un id sbagliato: si dice, invece di rispondere «salvato».
pub(crate) fn touched(changed: usize, what: &str) -> CoreResult<()> {
    if changed > 0 { Ok(()) } else { Err(CoreError::not_found(what)) }
}

/// Le scritture che toccano più voci accettano «preview»: stessi controlli e stesso risultato, nulla di salvato.
pub(crate) fn finish(tx: rusqlite::Transaction, a: &Value) -> CoreResult<()> {
    if is_preview(a) { tx.rollback()? } else { tx.commit()? }
    Ok(())
}

pub(crate) fn is_preview(a: &Value) -> bool {
    a["preview"].as_bool() == Some(true)
}

/// Stato di una voce del diario. Solo `eaten` entra nei totali; `planned` è il previsto ancora da
/// confermare e si somma a parte (`planned_kcal`); `skipped` (saltata), `shared` (condivisa con altri),
/// `discarded` (buttata) e `leftover` (avanzata, da mangiare un'altra volta) restano nel diario come
/// memoria di che fine ha fatto quel cibo, senza contare. Per una porzione mangiata in parte si divide
/// la voce: la parte mangiata `eaten` con i suoi grammi, il resto con il suo stato.
pub(crate) const DIARY_STATUSES: [&str; 6] = [
    "planned",
    "eaten",
    "skipped",
    "shared",
    "discarded",
    "leftover",
];

/// Lo stato chiesto in `a`, se c'è: un valore fuori elenco è un errore, non un ripiego silenzioso.
fn status_arg(a: &Value) -> CoreResult<Option<&'static str>> {
    match a.get("status") {
        None | Some(Value::Null) => Ok(None),
        Some(v) => DIARY_STATUSES
            .iter()
            .find(|x| v.as_str() == Some(*x))
            .copied()
            .map(Some)
            .ok_or_else(|| {
                CoreError::new(
                    "invalid_argument",
                    format!(
                        "Stato non valido: {v} (serve uno di {})",
                        DIARY_STATUSES.join(", ")
                    ),
                )
            }),
    }
}

/// Stato per una voce nuova: `status` esplicito, oppure il legacy `planned` (true = prevista), oppure
/// mangiata. `status` e `planned` in contraddizione sono un errore: chi scrive deve dire una cosa sola.
fn new_status(a: &Value) -> CoreResult<&'static str> {
    let planned = a["planned"].as_bool();
    match (status_arg(a)?, planned) {
        (Some(s), Some(true)) if s != "planned" => Err(CoreError::new(
            "invalid_argument",
            "«planned: true» e uno stato diverso da «planned» si contraddicono.",
        )),
        (Some("planned"), Some(false)) => Err(CoreError::new(
            "invalid_argument",
            "«planned: false» e «status: planned» si contraddicono.",
        )),
        (Some(s), _) => Ok(s),
        (None, Some(true)) => Ok("planned"),
        (None, _) => Ok("eaten"),
    }
}

/// Stato per una voce che c'è già: `status` esplicito vince; `planned: true` la rimette prevista;
/// `planned: false` la registra solo se era prevista (una voce saltata non diventa mangiata di riflesso:
/// per quello serve `status: eaten`). Senza niente, lo stato resta quello che è.
fn next_status(a: &Value, current: &str) -> CoreResult<&'static str> {
    let planned = a["planned"].as_bool();
    match (status_arg(a)?, planned) {
        (Some(s), Some(true)) if s != "planned" => Err(CoreError::new(
            "invalid_argument",
            "«planned: true» e uno stato diverso da «planned» si contraddicono.",
        )),
        (Some("planned"), Some(false)) => Err(CoreError::new(
            "invalid_argument",
            "«planned: false» e «status: planned» si contraddicono.",
        )),
        (Some(s), _) => Ok(s),
        (None, Some(true)) => Ok("planned"),
        (None, Some(false)) if current == "planned" => Ok("eaten"),
        (None, _) => Ok(DIARY_STATUSES
            .iter()
            .find(|x| **x == current)
            .copied()
            .unwrap_or("eaten")),
    }
}

/// Lo specchio legacy di `planned`: 1 solo per le voci previste.
fn planned_of(status: &str) -> i64 {
    (status == "planned") as i64
}

/// Lo stato vero di una riga: una riga arrivata da un dispositivo vecchio può avere `planned = 1` e
/// `status` al valore di partenza ('eaten'): vale il previsto, come lo vedeva quel dispositivo.
fn effective_status(row: &Value) -> &'static str {
    let s = row["status"].as_str().unwrap_or("eaten");
    if s == "eaten" && row["planned"] == 1 {
        "planned"
    } else {
        DIARY_STATUSES
            .iter()
            .find(|x| **x == s)
            .copied()
            .unwrap_or("eaten")
    }
}

/// Un campo di testo che si può anche cancellare: chiave assente = non toccare (`None` fuori),
/// `null` o testo vuoto = cancella (`Some(None)`), testo = il nuovo valore. Senza questa distinzione
/// «togli il nome» e «non ho detto niente del nome» sarebbero la stessa chiamata.
fn clearable_text(a: &Value, keys: &[&str]) -> Option<Option<String>> {
    for k in keys {
        if let Some(v) = a.get(k) {
            return Some(
                v.as_str()
                    .map(|x| x.trim().to_string())
                    .filter(|x| !x.is_empty()),
            );
        }
    }
    None
}

/// Varianti di un codice a barre: i lettori danno gli UPC-A (12 cifre) come EAN-13 con uno 0 davanti.
fn barcode_variants(code: &str) -> Vec<String> {
    let c: String = code.chars().filter(|x| x.is_ascii_digit()).collect();
    let mut v = vec![c.clone()];
    if c.len() == 12 {
        v.push(format!("0{c}"));
    }
    if c.len() == 13 && c.starts_with('0') {
        v.push(c[1..].to_string());
    }
    v
}

fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        // ----- Alimenti -----
        // { q?, scope?: all|recent|favorite|mine } → alimenti (i più usati prima). Solo catalogo locale (PRI-1).
        "foods.list" => foods_list(conn, a),
        "foods.search" => foods_list(conn, a),
        // Alimenti usati di recente (esclusi i previsti): { limit?, exclude_date? }. Con «exclude_date» restano fuori
        // quelli già registrati in quel giorno: in Aggiungi alimento i recenti suggeriscono ciò che oggi non c'è ancora.
        "foods.recent" => Ok(json!(with_default_portion(rows(
            conn,
            "SELECT f.*, MAX(d.date) AS last FROM diary d JOIN foods f ON f.id = d.food_id WHERE d.status = 'eaten' AND d.planned = 0
             AND (?2 IS NULL OR f.id NOT IN (SELECT food_id FROM diary WHERE date = ?2 AND status = 'eaten' AND planned = 0))
             GROUP BY f.id ORDER BY last DESC, MAX(d.id) DESC LIMIT ?1",
            (opt_i(a, "limit").unwrap_or(20), opt_s(a, "exclude_date"))
        )?))),
        "foods.get" => row(conn, "SELECT * FROM foods WHERE id = ?1", [i(a, "id")?], "alimento"),
        // Codice a barre: { code } → alimento o null (ricerca solo locale, PRI-1). Gestisce UPC-A ed EAN-13 con zero iniziale.
        "foods.barcode" => {
            for c in barcode_variants(s(a, "code")?) {
                if c.is_empty() {
                    continue;
                }
                if let Some(x) = rows(conn, "SELECT * FROM foods WHERE barcode = ?1", [c])?.into_iter().next() {
                    return Ok(x);
                }
            }
            Ok(Value::Null)
        }
        // { id?, name, brand?, barcode?, kcal, protein?, carbs?, fat?, fiber?, sugar?, saturated?, salt?, portion_g?, portion_name? }
        "foods.save" => save_food(conn, a),
        "foods.favorite" => {
            touched(conn.execute("UPDATE foods SET favorite = ?1 WHERE id = ?2", (a["favorite"].as_bool().unwrap_or(true) as i64, i(a, "id")?))?, "alimento")?;
            Ok(json!({ "saved": true }))
        }
        // Solo gli alimenti propri non ancora usati nel diario o in una ricetta.
        "foods.delete" => {
            let id = i(a, "id")?;
            let used: i64 = conn.query_row(
                "SELECT (SELECT COUNT(*) FROM diary WHERE food_id = ?1) + (SELECT COUNT(*) FROM recipe_items WHERE food_id = ?1) + (SELECT COUNT(*) FROM plan_items WHERE food_id = ?1)",
                [id],
                |r| r.get(0),
            )?;
            if used > 0 {
                return Err(CoreError::new("in_use", "L'alimento è in un pasto registrato o in una ricetta: tolto da lì si potrà cancellare."));
            }
            let deleted = conn.execute("DELETE FROM foods WHERE id = ?1 AND custom = 1", [id])? > 0;
            if deleted {
                conn.execute("DELETE FROM food_units WHERE food_id = ?1", [id])?;
            }
            Ok(json!({ "deleted": deleted }))
        }
        // Le unità che l'alimento sa convertire in grammi: { id } → [{ unit, label, grams }]. I grammi ci sono sempre.
        "foods.units" => food_units(conn, i(a, "id")?),
        // Quanto pesa un'unità di questo alimento: { id, unit: ml|pezzo|cucchiaio|cucchiaino, grams? } (senza «grams» la toglie).
        "foods.set_unit" => {
            let id = i(a, "id")?;
            row(conn, "SELECT id FROM foods WHERE id = ?1", [id], "alimento")?;
            let unit = s(a, "unit")?;
            if !["ml", "pezzo", "cucchiaio", "cucchiaino"].contains(&unit) {
                return Err(CoreError::new("invalid_argument", "Unità non prevista."));
            }
            match opt_f(a, "grams") {
                Some(g) => {
                    let max = if unit == "ml" { 3.0 } else { 2000.0 };
                    if !(g > 0.0 && g <= max) {
                        return Err(CoreError::new("invalid_argument", format!("Il peso di 1 {unit} deve stare fra 0 e {max} g.")));
                    }
                    conn.execute("INSERT OR REPLACE INTO food_units (food_id, unit, grams) VALUES (?1,?2,?3)", (id, unit, g))?;
                }
                None => {
                    conn.execute("DELETE FROM food_units WHERE food_id = ?1 AND unit = ?2", (id, unit))?;
                }
            }
            food_units(conn, id)
        }
        // Valori per una quantità: { id, grams } → { kcal, protein, carbs, fat, ... }
        "foods.values" => {
            let food = row(conn, "SELECT * FROM foods WHERE id = ?1", [i(a, "id")?], "alimento")?;
            Ok(scaled(&food, f(a, "grams")?))
        }
        // Importa Open Food Facts da un file già sul dispositivo (JSONL, o il CSV a tabulazioni del sito; non compresso):
        // { path, preview?, all_countries? }. Senza «preview: false» conta soltanto. Non scarica nulla.
        "foods.import_off" => import_off(conn, a),
        // { code, product } → { status: saved|known|incomplete, food?, draft? }. La risposta di Open Food Facts la scarica l'app (Swift),
        // il nucleo non ha rete: qui si controlla e si salva con marca, porzione e fonte.
        "foods.save_off" => save_off(conn, a),
        // Fonti dei dati: oggi solo la banca dati locale. Le banche dati online (FoodSource) sono rimandate (PRI-1).
        "foods.sources" => Ok(json!([{ "id": "local", "name": "Banca dati sul telefono", "online": false }])),

        // ----- Diario -----
        // { date } → { meals: [{ meal, time, items: [...], kcal }], totals, goal, planned_kcal }
        "diary.day" => day(conn, s(a, "date")?),
        // { date } → la settimana lunedì–domenica che contiene la data, giorno per giorno (vista da scrivania).
        "diary.week" => diary_week(conn, s(a, "date")?),
        // { id } → voce con i valori calcolati
        "diary.entry" => {
            let id = i(a, "id")?;
            let date = if id < 0 {
                row(conn, "SELECT date FROM quick_entries WHERE id = ?1", [id.saturating_neg()], "voce del diario")?
            } else {
                row(conn, "SELECT date FROM diary WHERE id = ?1", [id], "voce del diario")?
            };
            let day = day(conn, date["date"].as_str().unwrap_or_default())?;
            for m in day["meals"].as_array().into_iter().flatten() {
                for it in m["items"].as_array().into_iter().flatten() {
                    if it["id"].as_i64() == Some(id) {
                        return Ok(it.clone());
                    }
                }
            }
            Err(CoreError::not_found("voce del diario"))
        }
        // { date, meal, time?, items: [{ food_id, grams, status? }], status?, planned? } → { saved, count, ids }
        // Lo stato vale per tutte le voci, salvo quello della singola voce. Senza stato: mangiate.
        "diary.add" => {
            check_date(s(a, "date")?)?;
            check_meal(s(a, "meal")?)?;
            let items = a["items"].as_array().ok_or_else(|| CoreError::arg("items"))?;
            if items.is_empty() {
                return Err(CoreError::new("invalid_argument", "Scegli almeno un alimento."));
            }
            let base = new_status(a)?;
            let tx = crate::store::begin(conn)?;
            let mut ids = Vec::new();
            for it in items {
                check_grams(f(it, "grams")?)?;
                let status = if it.get("status").is_some() || it.get("planned").is_some() { new_status(it)? } else { base };
                tx.execute("INSERT INTO diary (date, meal, time, food_id, grams, planned, status) VALUES (?1,?2,?3,?4,?5,?6,?7)",
                    (s(a, "date")?, s(a, "meal")?, opt_s(a, "time"), i(it, "food_id")?, f(it, "grams")?, planned_of(status), status))?;
                ids.push(tx.last_insert_rowid());
            }
            tx.commit()?;
            Ok(json!({ "saved": true, "count": items.len(), "ids": ids }))
        }
        // Modifica una voce del diario. Gli id negativi sono voci veloci/stimate: nome, grammi e valori si
        // correggono qui, senza dover conoscere un secondo comando. Se cambiano solo i grammi di una stima
        // con quantità nota, kcal e macro seguono in proporzione; valori espliciti vincono sempre.
        "diary.update" => diary_update(conn, a),
        // Elimina una voce del diario, stimata compresa (id negativo). Via MCP passa dal cestino.
        "diary.delete" => {
            let id = i(a, "id")?;
            let changed = if id < 0 {
                conn.execute("DELETE FROM quick_entries WHERE id = ?1", [id.saturating_neg()])?
            } else {
                conn.execute("DELETE FROM diary WHERE id = ?1", [id])?
            };
            touched(changed, "voce del diario")?;
            Ok(json!({ "deleted": true }))
        }
        // Svuota un pasto di un giorno: { date, meal }
        "diary.clear_meal" => {
            check_date(s(a, "date")?)?;
            check_meal(s(a, "meal")?)?;
            let tx = conn.unchecked_transaction()?;
            let n = tx.execute("DELETE FROM diary WHERE date = ?1 AND meal = ?2", (s(a, "date")?, s(a, "meal")?))?
                + tx.execute("DELETE FROM quick_entries WHERE date = ?1 AND meal = ?2", (s(a, "date")?, s(a, "meal")?))?;
            finish(tx, a)?;
            Ok(json!({ "deleted": n, "preview": is_preview(a) }))
        }
        // Copia un pasto da un giorno all'altro: { from, to, meal, to_meal?, status?, preview? } → { copied }
        // Si copia ciò che è stato mangiato (non il previsto, non il saltato): la copia nasce mangiata,
        // salvo `status` esplicito (per esempio prevista per domani).
        "diary.copy_meal" => {
            check_date(s(a, "from")?)?;
            check_date(s(a, "to")?)?;
            let to_meal = opt_s(a, "to_meal").unwrap_or_else(|| s(a, "meal").unwrap_or("").to_string());
            check_meal(&to_meal)?;
            let status = new_status(a)?;
            let tx = conn.unchecked_transaction()?;
            let n = tx.execute("INSERT INTO diary (date, meal, time, food_id, grams, planned, status) SELECT ?2, ?4, time, food_id, grams, ?5, ?6 FROM diary WHERE date = ?1 AND meal = ?3 AND status = 'eaten' AND planned = 0",
                (s(a, "from")?, s(a, "to")?, s(a, "meal")?, &to_meal, planned_of(status), status))?
                + tx.execute("INSERT INTO quick_entries (date, meal, time, label, kcal, protein, carbs, fat, alcohol, grams, estimated, status) SELECT ?2, ?4, time, label, kcal, protein, carbs, fat, alcohol, grams, estimated, ?5 FROM quick_entries WHERE date = ?1 AND meal = ?3 AND status = 'eaten'",
                (s(a, "from")?, s(a, "to")?, s(a, "meal")?, &to_meal, status))?;
            finish(tx, a)?;
            Ok(json!({ "saved": !is_preview(a), "preview": is_preview(a), "copied": n, "status": status }))
        }
        // Da nome e quantità: { date, meal, time?, items: [{ name, grams? | portions? | unit + amount, food_id?, catalog_id? }], preview? }.
        // Senza «preview: false» non scrive. Non scrive nemmeno se un nome è ambiguo, assente o senza quantità.
        // Ogni voce può avere il suo «meal» e una stima per la quantità mangiata (est_kcal, est_protein, est_carbs, est_fat):
        // la stima sceglie fra più alimenti e, se nessuno le somiglia, diventa una voce veloce «nome (stima)».
        "diary.log_text" => crate::catalog::with(|cat| log_text(conn, cat, a)),
        // Anteprima «Dopo»: { date, items: [{ food_id, grams }], exclude_id? } → { added, before, after, goal_kcal, ... }
        "diary.preview" => preview(conn, a),
        // Riscrive una giornata intera in una transazione: { date, entries, preview?, base_fingerprint? }.
        // `entries` è la giornata come deve diventare (voci con id = quelle che restano, senza id = nuove,
        // quelle assenti spariscono). Senza `preview: false` mostra solo la differenza; per scrivere serve
        // la `base_fingerprint` dell'anteprima, così una giornata cambiata nel frattempo non si sovrascrive.
        "diary.rewrite_day" => rewrite_day(conn, a),
        // Annulla una riscrittura, tutto o niente: { rewrite_id, preview?, force? }. Senza `force` annulla
        // solo se la giornata è ancora com'era subito dopo la riscrittura.
        "diary.rewrite_undo" => rewrite_undo(conn, a),
        // Le riscritture di un giorno (o le ultime): { date?, limit? } → [{ id, date, undone }]
        "diary.rewrite_list" => rewrite_list(conn, a),

        // Traccia veloce: { id?, date, meal, time?, label?, grams?, estimated?, kcal?, protein?, carbs?, fat?, status?, preview? }.
        // Con `id`, `label` assente lascia il nome com'è, `label: null` o vuota lo cancella.
        // Senza «kcal» l'energia si ricava dai macro (4 per proteine e carboidrati, 9 per i grassi) e dall'alcol (7).
        "diary.quick_save" => quick_save(conn, a),
        "diary.quick_get" => row(conn, "SELECT * FROM quick_entries WHERE id = ?1", [i(a, "id")?], "voce veloce"),
        "diary.quick_delete" => {
            touched(conn.execute("DELETE FROM quick_entries WHERE id = ?1", [i(a, "id")?])?, "voce veloce")?;
            Ok(json!({ "deleted": true }))
        }

        // ----- Acqua -----
        // { date } → { ml, goal_ml? }
        "water.day" => water_day(conn, s(a, "date")?),
        // { date, ml, preview? }: aggiunge (o toglie, se negativo) millilitri; il totale non scende sotto zero.
        "water.add" => {
            let date = s(a, "date")?;
            check_date(date)?;
            let ml = f(a, "ml")?;
            if ml == 0.0 || !(-5000.0..=5000.0).contains(&ml) {
                return Err(CoreError::new("invalid_argument", "La quantità d'acqua va da 1 a 5.000 ml."));
            }
            let tx = conn.unchecked_transaction()?;
            tx.execute("INSERT INTO water (date, ml) VALUES (?1, MAX(?2, 0)) ON CONFLICT(date) DO UPDATE SET ml = MIN(MAX(ml + ?2, 0), 20000)", (date, ml))?;
            let mut out = water_day(&tx, date)?;
            out["preview"] = json!(is_preview(a));
            finish(tx, a)?;
            Ok(out)
        }
        // { ml } traguardo scelto dalla persona; 0 lo toglie. Nessun valore consigliato.
        "water.set_goal" => {
            let ml = f(a, "ml")?;
            if !(0.0..=10000.0).contains(&ml) {
                return Err(CoreError::new("invalid_argument", "Il traguardo va da 0 a 10.000 ml."));
            }
            set_pref(conn, "water_goal_ml", (ml > 0.0).then(|| ml.to_string()))?;
            Ok(json!({ "saved": true }))
        }

        // Quote dei pasti: {} → { Colazione, Pranzo, Cena, Spuntino } in percentuale.
        "goals.meal_shares" => {
            let x = meal_shares(conn)?;
            Ok(json!({ "Colazione": x[0], "Pranzo": x[1], "Cena": x[2], "Spuntino": x[3] }))
        }
        // { Colazione, Pranzo, Cena, Spuntino }: percentuali che sommano 100.
        "goals.set_meal_shares" => {
            let mut x = [0.0; 4];
            for (n, m) in MEALS.iter().enumerate() {
                x[n] = f(a, m)?;
                if !(0.0..=100.0).contains(&x[n]) {
                    return Err(CoreError::new("invalid_argument", "Ogni quota va da 0 a 100."));
                }
            }
            if (x.iter().sum::<f64>() - 100.0).abs() > 0.5 {
                return Err(CoreError::new("invalid_argument", "Le quote dei pasti devono sommare 100."));
            }
            set_pref(conn, "meal_shares", Some(json!(x).to_string()))?;
            Ok(json!({ "saved": true }))
        }

        // ----- Digiuno a finestra (solo orari: nessuna indicazione sanitaria) -----
        // { time: HH:MM } → { enabled, from, to, eating, minutes_left } rispetto alla finestra in cui si mangia.
        "fast.get" => fast_get(conn, s(a, "time")?),
        // Gli orari dei pasti registrati negli ultimi { days? = 14 } giorni fino a { date }: solo orari, nessun confronto.
        "fast.history" => fast_history(conn, s(a, "date")?, opt_i(a, "days").unwrap_or(14)),
        // { from, to, remind? } accende; { off: true } spegne e conserva gli orari, che `fast.get` ridà. «remind»: avviso locale all'apertura e alla chiusura.
        "fast.set" => {
            if a["off"] == true {
                // Spento resta «fast_window» che manca, come lo leggono le versioni già installate: gli orari stanno a parte.
                if let Some(window) = pref(conn, "fast_window")? {
                    set_pref(conn, "fast_last", Some(window))?;
                }
                set_pref(conn, "fast_window", None)?;
                return Ok(json!({ "saved": true, "enabled": false }));
            }
            let (from, to) = (s(a, "from")?, s(a, "to")?);
            if minutes(from)? == minutes(to)? {
                return Err(CoreError::new("invalid_argument", "Inizio e fine della finestra devono essere diversi."));
            }
            set_pref(conn, "fast_window", Some(format!("{from}-{to}")))?;
            if let Some(remind) = a["remind"].as_bool() {
                set_pref(conn, "fast_remind", remind.then(|| "1".to_string()))?;
            }
            Ok(json!({ "saved": true, "enabled": true }))
        }

        // ----- Lista della spesa -----
        // { from, to, recipes?: [{ id, servings }] } → { items: [{ name, grams, checked }] }
        "shopping.list" => shopping(conn, a),
        // Voce scritta a mano: { name, quantity? }. Riscriverla aggiorna la quantità.
        "shopping.add" => {
            let name = s(a, "name")?.trim();
            if name.is_empty() {
                return Err(CoreError::new("invalid_argument", "Scrivi che cosa comprare."));
            }
            let quantity = opt_s(a, "quantity").map(|q| q.trim().to_string()).filter(|q| !q.is_empty());
            conn.execute("INSERT INTO shopping_extra (name, quantity) VALUES (?1,?2) ON CONFLICT(name) DO UPDATE SET quantity = ?2", (name, quantity))?;
            Ok(json!({ "saved": true }))
        }
        "shopping.remove" => {
            let name = s(a, "name")?.trim();
            touched(conn.execute("DELETE FROM shopping_extra WHERE name = ?1", [name])?, "voce della spesa")?;
            conn.execute("DELETE FROM shopping_checked WHERE name = ?1", [name.to_lowercase()])?;
            Ok(json!({ "deleted": true }))
        }
        // La scelta delle ricette resta: { id, servings } (0 la toglie).
        "shopping.set_recipe" => {
            let (id, servings) = (i(a, "id")?, f(a, "servings")?);
            if !(0.0..=100.0).contains(&servings) {
                return Err(CoreError::new("invalid_argument", "Le porzioni vanno da 0 a 100."));
            }
            let mut saved = saved_recipes(conn)?;
            saved.retain(|x| x["id"].as_i64() != Some(id));
            if servings > 0.0 {
                recipe(conn, id)?;
                saved.push(json!({ "id": id, "servings": servings }));
            }
            set_pref(conn, "shopping_recipes", Some(Value::Array(saved).to_string()))?;
            Ok(json!({ "saved": true }))
        }
        // { name, checked }
        "shopping.check" => {
            let name = s(a, "name")?.trim().to_lowercase();
            if name.is_empty() {
                return Err(CoreError::arg("name"));
            }
            if a["checked"].as_bool().unwrap_or(true) {
                conn.execute("INSERT OR IGNORE INTO shopping_checked (name) VALUES (?1)", [name])?;
            } else {
                conn.execute("DELETE FROM shopping_checked WHERE name = ?1", [name])?;
            }
            Ok(json!({ "saved": true }))
        }

        // ----- Ricette e pasti salvati -----
        // Ogni ricetta con porzioni e valori per porzione calcolati: { id, name, servings, per_serving, food_id }
        "recipes.list" => {
            let mut out = Vec::new();
            for r in rows(conn, "SELECT id FROM recipes ORDER BY name", [])? {
                let mut x = recipe(conn, r["id"].as_i64().unwrap_or(0))?;
                x["food_id"] = conn.query_row("SELECT id FROM foods WHERE recipe_id = ?1", [x["id"].as_i64().unwrap_or(0)], |r| r.get::<_, i64>(0)).map(|v| json!(v)).unwrap_or(Value::Null);
                out.push(x);
            }
            Ok(json!(out))
        }
        // Valori calcolati di una ricetta in modifica, senza salvarla: { servings, items }
        "recipes.preview" => recipe_preview(conn, a),
        "recipes.get" => {
            let mut x = recipe(conn, i(a, "id")?)?;
            x["food_id"] = conn.query_row("SELECT id FROM foods WHERE recipe_id = ?1", [i(a, "id")?], |r| r.get::<_, i64>(0)).map(|v| json!(v)).unwrap_or(Value::Null);
            Ok(x)
        }
        // { id?, name, servings, items: [{ food_id, grams }] } → crea anche l'alimento «per porzione» collegato
        "recipes.save" => save_recipe(conn, a),
        "recipes.delete" => {
            let id = i(a, "id")?;
            conn.execute("DELETE FROM foods WHERE recipe_id = ?1 AND id NOT IN (SELECT food_id FROM diary) AND id NOT IN (SELECT food_id FROM recipe_items)", [id])?;
            conn.execute("UPDATE foods SET recipe_id = NULL WHERE recipe_id = ?1", [id])?;
            touched(conn.execute("DELETE FROM recipes WHERE id = ?1", [id])?, "ricetta")?;
            Ok(json!({ "deleted": true }))
        }
        // Pasti salvati con nomi degli alimenti e kcal: [{ id, name, items, names, kcal }], nell'ordine in cui sono stati salvati (design).
        "meals.list" => {
            let mut out = Vec::new();
            for m in rows(conn, "SELECT * FROM saved_meals ORDER BY id", [])? {
                out.push(saved_meal(conn, &m)?);
            }
            Ok(json!(out))
        }
        "meals.get" => saved_meal(conn, &row(conn, "SELECT * FROM saved_meals WHERE id = ?1", [i(a, "id")?], "pasto salvato")?),
        // { name, items: [{ food_id, grams }] }
        "meals.save" => {
            let name = s(a, "name")?.trim().to_string();
            if name.is_empty() {
                return Err(CoreError::new("invalid_argument", "Dai un nome al pasto."));
            }
            if a["items"].as_array().map(|x| x.is_empty()).unwrap_or(true) {
                return Err(CoreError::new("invalid_argument", "Il pasto non ha alimenti."));
            }
            for it in a["items"].as_array().into_iter().flatten() {
                check_grams(f(it, "grams")?)?;
                row(conn, "SELECT id FROM foods WHERE id = ?1", [i(it, "food_id")?], "alimento")?;
            }
            // Con «id» il pasto salvato si modifica (nome e alimenti); senza, se ne crea uno nuovo.
            if let Some(id) = opt_i(a, "id") {
                touched(conn.execute("UPDATE saved_meals SET name = ?1, items = ?2 WHERE id = ?3", (name, a["items"].to_string(), id))?, "pasto salvato")?;
                return Ok(json!({ "id": id }));
            }
            conn.execute("INSERT INTO saved_meals (name, items) VALUES (?1, ?2)", (name, a["items"].to_string()))?;
            Ok(json!({ "id": conn.last_insert_rowid() }))
        }
        "meals.rename" => {
            let name = s(a, "name")?.trim();
            if name.is_empty() {
                return Err(CoreError::new("invalid_argument", "Dai un nome al pasto."));
            }
            touched(conn.execute("UPDATE saved_meals SET name = ?1 WHERE id = ?2", (name, i(a, "id")?))?, "pasto salvato")?;
            Ok(json!({ "saved": true }))
        }
        // Salva come pasti i pasti registrati del giorno: { date, meal? } → { saved: n }
        "meals.save_day" => {
            let date = s(a, "date")?;
            let d = day(conn, date)?;
            let nd = check_date(date)?;
            let label = format!("{} {}", chrono::Datelike::day(&nd), MONTHS[(chrono::Datelike::month(&nd) - 1) as usize]);
            let mut n = 0;
            for m in d["meals"].as_array().into_iter().flatten() {
                let name = m["meal"].as_str().unwrap_or_default();
                if m["items"].as_array().map(|x| x.is_empty()).unwrap_or(true) || opt_s(a, "meal").map(|x| x != name).unwrap_or(false) {
                    continue;
                }
                // In un pasto salvato entra solo ciò che è stato mangiato davvero.
                let items: Vec<Value> = m["items"].as_array().unwrap().iter().filter(|x| x["quick"] != true && x["status"] == "eaten").map(|x| json!({ "food_id": x["food_id"], "grams": x["grams"] })).collect();
                if items.is_empty() {
                    continue;
                }
                conn.execute("INSERT INTO saved_meals (name, items) VALUES (?1, ?2)", (format!("{name} del {label}"), json!(items).to_string()))?;
                n += 1;
            }
            Ok(json!({ "saved": n }))
        }
        // { id, date, meal, time?, status?, planned? } → aggiunge gli alimenti del pasto salvato al diario
        "meals.add_to_diary" => {
            check_date(s(a, "date")?)?;
            check_meal(s(a, "meal")?)?;
            let status = new_status(a)?;
            let m = saved_meal(conn, &row(conn, "SELECT * FROM saved_meals WHERE id = ?1", [i(a, "id")?], "pasto salvato")?)?;
            let tx = conn.unchecked_transaction()?;
            let mut n = 0;
            for it in m["items"].as_array().into_iter().flatten() {
                // Un alimento cancellato nel frattempo si salta.
                let exists: i64 = tx.query_row("SELECT COUNT(*) FROM foods WHERE id = ?1", [it["food_id"].as_i64().unwrap_or(0)], |r| r.get(0))?;
                if exists == 0 {
                    continue;
                }
                tx.execute("INSERT INTO diary (date, meal, time, food_id, grams, planned, status) VALUES (?1,?2,?3,?4,?5,?6,?7)",
                    (s(a, "date")?, s(a, "meal")?, opt_s(a, "time"), it["food_id"].as_i64(), it["grams"].as_f64(), planned_of(status), status))?;
                n += 1;
            }
            finish(tx, a)?;
            Ok(json!({ "saved": !is_preview(a), "preview": is_preview(a), "count": n }))
        }
        "meals.delete" => {
            touched(conn.execute("DELETE FROM saved_meals WHERE id = ?1", [i(a, "id")?])?, "pasto salvato")?;
            Ok(json!({ "deleted": true }))
        }

        // ----- Obiettivi, profilo, settimana -----
        // Senza data: l'obiettivo di base, non quello di un giorno della settimana.
        "goals.get" => match opt_s(a, "date") {
            Some(d) => goal_for(conn, &d),
            None => {
                let g = goal_for(conn, "9999-12-31")?;
                Ok(if g["base"].is_null() { g } else { g["base"].clone() })
            }
        },
        // { date_from, kcal, protein, carbs, fat, visible? } con «visible» = elenco di: kcal, macros, weight, bars
        "goals.set" => {
            check_date(s(a, "date_from")?)?;
            if f(a, "kcal")? < 500.0 || f(a, "kcal")? > 10000.0 {
                return Err(CoreError::new("invalid_argument", "L'obiettivo di energia deve stare fra 500 e 10.000 kcal."));
            }
            for k in ["protein", "carbs", "fat"] {
                if f(a, k)? < 0.0 {
                    return Err(CoreError::arg(k));
                }
            }
            // `written_by`: il client MCP che scrive (vuoto = la persona). Ogni scrittura lo rimette, salvo una:
            // se la persona tocca solo che cosa vedere e i numeri restano quelli in vigore, chi li ha scritti resta.
            let mut by = opt_s(a, "written_by");
            let date_from = s(a, "date_from")?;
            let g = goal_for(conn, date_from)?;
            let same = |x: &Value| ["kcal", "protein", "carbs", "fat"].iter().all(|k| x[*k].as_f64() == Some(f(a, k).unwrap_or(f64::NAN)));
            // Con un programma per giorno «gli stessi numeri» sono quelli di oggi o quelli di base: il programma resta.
            let kept = !g.is_null() && (same(&g) || same(&g["base"]));
            if by.is_none() && kept {
                by = g["written_by"].as_str().map(str::to_string);
            }
            let src = if kept && !g["base"].is_null() { &g["base"] } else { a };
            let tx = crate::store::begin(conn)?;
            if !kept {
                tx.execute("DELETE FROM goal_days WHERE date_from = ?1", [date_from])?;
            } else if g["date_from"] != date_from {
                tx.execute("DELETE FROM goal_days WHERE date_from = ?1", [date_from])?;
                tx.execute("INSERT INTO goal_days (date_from, weekday, kcal, protein, carbs, fat) SELECT ?1, weekday, kcal, protein, carbs, fat FROM goal_days WHERE date_from = ?2", (date_from, g["date_from"].as_str()))?;
            }
            tx.execute("INSERT INTO goals (date_from, kcal, protein, carbs, fat, visible, written_by, review) VALUES (?1,?2,?3,?4,?5,?6,?7,'unreviewed')
                ON CONFLICT(date_from) DO UPDATE SET kcal=excluded.kcal, protein=excluded.protein, carbs=excluded.carbs, fat=excluded.fat, visible=excluded.visible,
                    written_by=excluded.written_by, review='unreviewed'",
                (date_from, f(src, "kcal")?, f(src, "protein")?, f(src, "carbs")?, f(src, "fat")?, opt_s(a, "visible").unwrap_or("kcal,macros,bars".into()), by))?;
            tx.commit()?;
            Ok(json!({ "saved": true }))
        }
        // { date_from, kcal?, protein?, carbs?, fat?, on: [..], off: [..] }: solo ciò che la persona ha toccato; `on` e `off` sono ciò che si vede.
        // Il resto è quello in vigore adesso, letto qui: la pagina può averne in mano di vecchio, se intanto è arrivato uno scambio.
        // → { saved }, falso senza obiettivi.
        "goals.change" => {
            let from = s(a, "date_from")?;
            check_date(from)?;
            let words = |k: &'static str| -> CoreResult<Vec<String>> {
                a[k].as_array().ok_or_else(|| CoreError::arg(k))?.iter().map(|x| x.as_str().filter(|x| ["kcal", "macros", "weight", "bars"].contains(x)).map(String::from).ok_or_else(|| CoreError::arg(k))).collect()
            };
            let (on, off) = (words("on")?, words("off")?);
            let tx = crate::store::begin(conn)?;
            let g = goal_for(conn, from)?;
            if g.is_null() {
                return Ok(json!({ "saved": false }));
            }
            let old = g["visible"].as_str().unwrap_or("");
            // Le prime versioni scrivevano i tre nutrienti uno per uno.
            let has = |k: &str| old.split(',').map(str::trim).any(|x| x == k || k == "macros" && x == "protein");
            let visible = ["kcal", "macros", "weight", "bars"].into_iter().filter(|k| on.iter().any(|x| x == k) || has(k) && !off.iter().any(|x| x == k)).collect::<Vec<_>>().join(",");
            let numbers = ["kcal", "protein", "carbs", "fat"];
            if numbers.iter().any(|k| !a[*k].is_null()) {
                // Un numero toccato: vale la regola di `goals.set`, anche per il programma per giorno e per chi ha scritto.
                let mut all = json!({ "date_from": from, "visible": visible });
                for k in numbers {
                    all[k] = if a[k].is_null() { g[k].clone() } else { json!(f(a, k)?) };
                }
                let out = handle(conn, "goals.set", &all)?;
                tx.commit()?;
                return Ok(out);
            }
            if g["date_from"] != from {
                tx.execute("INSERT INTO goals (date_from, kcal, protein, carbs, fat, visible, written_by, review) SELECT ?1, kcal, protein, carbs, fat, visible, written_by, review FROM goals WHERE date_from = ?2", (from, g["date_from"].as_str()))?;
                tx.execute("DELETE FROM goal_days WHERE date_from = ?1", [from])?;
                tx.execute("INSERT INTO goal_days (date_from, weekday, kcal, protein, carbs, fat) SELECT ?1, weekday, kcal, protein, carbs, fat FROM goal_days WHERE date_from = ?2", (from, g["date_from"].as_str()))?;
            }
            tx.execute("UPDATE goals SET visible = ?1 WHERE date_from = ?2", (visible, from))?;
            tx.commit()?;
            Ok(json!({ "saved": true }))
        }
        "profile.get" => Ok(rows(conn, "SELECT * FROM profile WHERE id = 1", [])?.into_iter().next().unwrap_or(Value::Null)),
        "profile.set" => {
            if let Some(h) = opt_f(a, "height_cm") {
                if !(100.0..=250.0).contains(&h) {
                    return Err(CoreError::new("invalid_argument", "L'altezza deve stare fra 100 e 250 cm."));
                }
            }
            if let Some(y) = opt_i(a, "birth_year") {
                if !(1900..=2026).contains(&y) {
                    return Err(CoreError::new("invalid_argument", "Anno di nascita non valido."));
                }
            }
            if let Some(x) = a["sex"].as_str() {
                if x != "M" && x != "F" {
                    return Err(CoreError::new("invalid_argument", "Sesso non valido."));
                }
            }
            if opt_f(a, "activity").is_some_and(|x| !(1.0..=2.5).contains(&x)) {
                return Err(CoreError::new("invalid_argument", "Livello di attività non valido."));
            }
            if opt_f(a, "weekly_change_kg").is_some_and(|x| !(-1.5..=1.5).contains(&x)) {
                return Err(CoreError::new("invalid_argument", "La variazione di peso deve stare fra −1,5 e +1,5 kg a settimana."));
            }
            conn.execute("INSERT INTO profile (id, height_cm, birth_year, sex, activity, weekly_change_kg) VALUES (1,?1,?2,?3,?4,?5)
                ON CONFLICT(id) DO UPDATE SET height_cm=excluded.height_cm, birth_year=excluded.birth_year, sex=excluded.sex, activity=excluded.activity, weekly_change_kg=excluded.weekly_change_kg",
                (opt_f(a, "height_cm"), opt_i(a, "birth_year"), opt_s(a, "sex"), opt_f(a, "activity"), opt_f(a, "weekly_change_kg")))?;
            Ok(json!({ "saved": true }))
        }
        // Dispendio stimato dal profilo e dall'ultimo peso: { date, weight_kg? } → { bmr, tdee, target_kcal, delta_kcal } o null
        "energy" => energy(conn, s(a, "date")?, opt_f(a, "weight_kg")),
        // Dispendio che si adatta a ciò che si mangia e al peso misurato: { date } → vedi `adaptive`.
        "energy.adaptive" => {
            let end = check_date(s(a, "date")?)?;
            let mut out = adaptive(conn, end)?;
            // Una stima per settimana nelle ultime 12, dove i dati bastano: serve al grafico.
            let mut series = Vec::new();
            for k in (0..12).rev() {
                let d = end - chrono::Duration::days(7 * k);
                let x = adaptive(conn, d)?;
                if x["enough"] == true {
                    series.push(json!({ "date": d.to_string(), "value": x["expenditure_kcal"], "low": x["low_kcal"], "high": x["high_kcal"] }));
                }
            }
            out["series"] = json!(series);
            out["weight_trend"] = json!(weight_trend(conn, end)?);
            Ok(out)
        }
        // Le abitudini degli ultimi 30 giorni fino a { date }: quando si è registrato qualcosa e quando ci si è pesati.
        "habits" => habits(conn, s(a, "date")?),
        // Sette giorni che finiscono in { date }: kcal e macro per giorno, media, giorni registrati, stima del dispendio.
        "week" => week(conn, s(a, "date")?),

        // ----- Piano del nutrizionista (spento finché non lo accendi; importabile da file) -----
        // { date, scope?: day|week } → { enabled, author, updated, share_diary, items }
        "plan.get" => plan_get(conn, s(a, "date")?, opt_s(a, "scope").as_deref() == Some("week")),
        "plan.set_enabled" => {
            plan_meta(conn)?;
            conn.execute("UPDATE plan_meta SET enabled = ?1 WHERE id = 1", [a["enabled"].as_bool().unwrap_or(true) as i64])?;
            Ok(json!({ "saved": true }))
        }
        "plan.set_share" => {
            plan_meta(conn)?;
            conn.execute("UPDATE plan_meta SET share_diary = ?1 WHERE id = 1", [a["share"].as_bool().unwrap_or(false) as i64])?;
            Ok(json!({ "saved": true }))
        }
        // { author, updated?, written_by?, items: [{ date, meal, time?, name, grams }] } sostituisce il piano e lo accende.
        // Risponde anche con ciò che sostituisce (`previous_author`, `replaced`): l'anteprima lo deve dire.
        "plan.import" => {
            let items = a["items"].as_array().ok_or_else(|| CoreError::arg("items"))?;
            if items.is_empty() {
                return Err(CoreError::new("invalid_argument", "Il file non contiene alimenti del piano."));
            }
            let previous = rows(conn, "SELECT author FROM plan_meta WHERE id = 1", [])?.into_iter().next().map(|m| m["author"].clone()).unwrap_or(Value::Null);
            for it in items {
                check_date(s(it, "date")?)?;
                check_meal(s(it, "meal")?)?;
                check_grams(f(it, "grams")?)?;
                if s(it, "name")?.trim().is_empty() {
                    return Err(CoreError::arg("name"));
                }
            }
            // Ogni voce → (nome, alimento): prima i propri per nome esatto, poi `food_id`, `catalog_id` o il nome nel catalogo.
            // Una voce del catalogo entra fra gli alimenti della persona solo quando si scrive davvero.
            let mut unknown: Vec<String> = Vec::new();
            let mut candidates = serde_json::Map::new();
            let mut known: Vec<(String, Value)> = Vec::new();
            for it in items {
                let name = s(it, "name")?.trim().to_string();
                let by_id = opt_i(it, "food_id").is_some() || opt_i(it, "catalog_id").is_some();
                let own = if by_id { None } else { rows(conn, "SELECT * FROM foods WHERE lower(name) = lower(?1) LIMIT 1", [&name])?.into_iter().next() };
                let found = match own {
                    Some(food) => Ok(food),
                    None => crate::catalog::with(|cat| -> CoreResult<_> {
                        Ok(match find_food(conn, cat, it, None)? {
                            // Senza identificativo vale solo il nome identico: un nome solo simile si propone, non si sceglie.
                            Ok(food) if !by_id && crate::catalog::norm(food["name"].as_str().unwrap_or_default()) != crate::catalog::norm(&name) => Err(vec![food]),
                            // In anteprima non ha ancora un posto fra gli alimenti della persona.
                            Ok(mut food) if opt_i(&food, "catalog_id").is_some() && is_preview(a) => {
                                food["id"] = Value::Null;
                                Ok(food)
                            }
                            Ok(mut food) if opt_i(&food, "catalog_id").is_some() => {
                                let cat = cat.ok_or_else(|| CoreError::new("no_catalog", "Il catalogo alimenti non è disponibile."))?;
                                food["id"] = json!(crate::catalog::adopt_in(conn, cat, i(&food, "catalog_id")?)?);
                                Ok(food)
                            }
                            other => other,
                        })
                    })?,
                };
                match found {
                    Ok(food) => known.push((food["name"].as_str().unwrap_or(&name).to_string(), food)),
                    Err(list) => {
                        if !unknown.contains(&name) {
                            unknown.push(name.clone());
                            candidates.insert(name.clone(), list.iter().map(|x| x["name"].clone()).collect());
                        }
                        known.push((name, Value::Null));
                    }
                }
            }
            let tx = conn.unchecked_transaction()?;
            let replaced = tx.execute("DELETE FROM plan_items", [])?;
            let mut daily: std::collections::BTreeMap<String, [f64; 4]> = Default::default();
            for (it, (name, food)) in items.iter().zip(&known) {
                tx.execute("INSERT INTO plan_items (date, meal, time, name, grams, food_id) VALUES (?1,?2,?3,?4,?5,?6)",
                    (s(it, "date")?, s(it, "meal")?, opt_s(it, "time"), name, f(it, "grams")?, food["id"].as_i64()))?;
                let sum = daily.entry(s(it, "date")?.to_string()).or_default();
                for (t, k) in sum.iter_mut().zip(["kcal", "protein", "carbs", "fat"]) {
                    *t += calc::per_quantity(food[k].as_f64().unwrap_or(0.0), f(it, "grams")?);
                }
            }
            let daily: Vec<Value> = daily.into_iter().map(|(date, t)| {
                let g = goal_for(&tx, &date)?;
                Ok(json!({ "date": date, "kcal": t[0].round(), "protein": r1(t[1]), "carbs": r1(t[2]), "fat": r1(t[3]),
                    "goal": if g.is_null() { Value::Null } else { json!({ "kcal": g["kcal"], "protein": g["protein"], "carbs": g["carbs"], "fat": g["fat"] }) } }))
            }).collect::<CoreResult<_>>()?;
            tx.execute("INSERT INTO plan_meta (id, enabled, author, updated, share_diary, written_by, review) VALUES (1, 1, ?1, ?2, 0, ?3, 'unreviewed')
                ON CONFLICT(id) DO UPDATE SET enabled = 1, author = excluded.author, updated = excluded.updated, written_by = excluded.written_by, review = 'unreviewed'",
                (s(a, "author")?, opt_s(a, "updated"), opt_s(a, "written_by")))?;
            finish(tx, a)?;
            let days: std::collections::BTreeSet<&str> = items.iter().filter_map(|it| it["date"].as_str()).collect();
            Ok(json!({ "saved": !is_preview(a), "preview": is_preview(a), "count": items.len(), "days": days.len(),
                "replaced": replaced, "previous_author": previous, "unknown": unknown, "candidates": candidates, "daily": daily }))
        }
        // Cambia un alimento del piano con un altro del catalogo: { id, food_id, grams? }
        "plan.swap" => {
            let food = row(conn, "SELECT * FROM foods WHERE id = ?1", [i(a, "food_id")?], "alimento")?;
            if let Some(g) = opt_f(a, "grams") {
                check_grams(g)?;
            }
            touched(conn.execute("UPDATE plan_items SET name = ?1, food_id = ?2, grams = COALESCE(?3, grams) WHERE id = ?4",
                (food["name"].as_str(), i(a, "food_id")?, opt_f(a, "grams"), i(a, "id")?))?, "alimento del piano")?;
            Ok(json!({ "saved": true }))
        }
        // Registra nel diario i pasti previsti del giorno (tutti o uno): { date, meal? } → { logged, skipped: [nomi] }
        "plan.log" => {
            check_date(s(a, "date")?)?;
            let items = rows(conn, "SELECT * FROM plan_items WHERE date = ?1 AND (?2 IS NULL OR meal = ?2) ORDER BY id", (s(a, "date")?, opt_s(a, "meal")))?;
            let (mut logged, mut skipped) = (0, Vec::new());
            let tx = conn.unchecked_transaction()?;
            let mut cleared: Vec<String> = Vec::new();
            // Ciò che era già registrato prima di ora non si registra una seconda volta.
            let done = rows(&tx, "SELECT meal, food_id, grams FROM diary WHERE date = ?1 AND status = 'eaten' AND planned = 0", [s(a, "date")?])?;
            for it in &items {
                let Some(food) = it["food_id"].as_i64() else {
                    skipped.push(it["name"].clone());
                    continue;
                };
                let meal = it["meal"].as_str().unwrap_or("Cena").to_string();
                if !cleared.contains(&meal) {
                    // Solo le voci ancora previste lasciano il posto al piano: una voce segnata saltata,
                    // condivisa o avanzata è una decisione della persona e resta.
                    tx.execute("DELETE FROM diary WHERE date = ?1 AND meal = ?2 AND (status = 'planned' OR planned = 1)", (s(a, "date")?, &meal))?;
                    cleared.push(meal.clone());
                }
                if done.iter().any(|d| d["meal"] == meal.as_str() && d["food_id"] == food && d["grams"] == it["grams"]) {
                    continue;
                }
                tx.execute("INSERT INTO diary (date, meal, time, food_id, grams, planned, status) VALUES (?1,?2,?3,?4,?5,0,'eaten')",
                    (s(a, "date")?, &meal, it["time"].as_str(), food, it["grams"].as_f64()))?;
                logged += 1;
            }
            finish(tx, a)?;
            Ok(json!({ "logged": logged, "skipped": skipped, "preview": is_preview(a) }))
        }
        _ => crate::nutrition_b::handle(conn, cmd, a),
    }
}

fn scaled(food: &Value, grams: f64) -> Value {
    let k = |n: &str| food[n].as_f64().map(|v| r1(calc::per_quantity(v, grams)));
    json!({ "grams": grams, "kcal": k("kcal").map(f64::round), "protein": k("protein"), "carbs": k("carbs"), "fat": k("fat"), "fiber": k("fiber"),
            "sugar": k("sugar"), "saturated": k("saturated"), "salt": food["salt"].as_f64().map(|v| (calc::per_quantity(v, grams) * 100.0).round() / 100.0) })
}

/// L'alimento di una richiesta scritta a parole. Ok(alimento) se non ci sono dubbi, altrimenti i candidati.
/// `est`: valori stimati per 100 g da chi scrive (kcal, proteine, carboidrati, grassi). Fra più candidati sceglie
/// quello che ci somiglia; se nessuno somiglia, restituisce i candidati come senza stima.
fn find_food(conn: &Connection, cat: Option<&Connection>, it: &Value, est: Option<&[Option<f64>; 4]>) -> CoreResult<Result<Value, Vec<Value>>> {
    if let Some(id) = opt_i(it, "food_id") {
        return Ok(Ok(row(conn, "SELECT * FROM foods WHERE id = ?1", [id], "alimento")?));
    }
    if let Some(id) = opt_i(it, "catalog_id") {
        let cat = cat.ok_or_else(|| CoreError::new("no_catalog", "Il catalogo alimenti non è disponibile."))?;
        let mut x = row(cat, "SELECT * FROM catalog WHERE id = ?1", [id], "alimento del catalogo")?;
        x["catalog_id"] = json!(id);
        return Ok(Ok(x));
    }
    let name = s(it, "name")?;
    let wanted = crate::catalog::norm(name);
    if wanted.is_empty() {
        return Err(CoreError::new("invalid_argument", "Scrivi il nome dell'alimento."));
    }
    // Prima i propri alimenti (le voci del catalogo hanno id non numerico), poi il catalogo.
    // Non `foods_list`: quella aggiunge il catalogo riprendendone il blocco, che qui è già preso.
    let mut found = rows(conn, "SELECT * FROM foods ORDER BY favorite DESC, name COLLATE NOCASE", [])?;
    found.retain(|f| {
        let hay = crate::catalog::norm(&format!("{} {}", f["name"].as_str().unwrap_or_default(), f["brand"].as_str().unwrap_or_default()));
        wanted.split(' ').all(|w| hay.contains(w))
    });
    if let Some(cat) = cat {
        let own: Vec<String> = found.iter().map(|f| crate::catalog::norm(f["name"].as_str().unwrap_or_default())).collect();
        found.extend(crate::catalog::search_in(cat, name, if est.is_some() { 60 } else { 10 })?.into_iter()
            .filter(|x| !own.contains(&crate::catalog::norm(x["name"].as_str().unwrap_or_default()))));
    }
    // Un solo nome identico, oppure un solo risultato: si sceglie. In ogni altro caso si chiede.
    let exact: Vec<&Value> = found.iter().filter(|f| crate::catalog::norm(f["name"].as_str().unwrap_or_default()) == wanted).collect();
    Ok(match (exact.as_slice(), found.len()) {
        ([one], _) => Ok((*one).clone()),
        _ if est.is_some() => {
            // I primi dell'elenco sono i propri alimenti e poi i nomi più vicini: a parità vince chi viene prima.
            // Dal catalogo solo ciò che comincia come la richiesta (singolare o plurale): «insalata» non è «Condimento per insalata».
            let first = wanted.split(' ').next().unwrap_or_default();
            let stem: String = first.chars().take(first.chars().count().saturating_sub(1).max(3)).collect();
            let mut best: Option<(f64, &Value)> = None;
            for x in &found {
                if x["catalog_id"].is_i64() && !crate::catalog::norm(x["name"].as_str().unwrap_or_default()).starts_with(&stem) {
                    continue;
                }
                if let Some(d) = distance(x, est.unwrap_or(&[None; 4])) {
                    if best.is_none_or(|(b, _)| d < b) {
                        best = Some((d, x));
                    }
                }
            }
            match best {
                Some((_, x)) => Ok(x.clone()),
                None => Err(found.into_iter().take(5).collect()),
            }
        }
        (_, 1) => Ok(found[0].clone()),
        _ => Err(found.into_iter().take(5).collect()),
    })
}

/// Quanto un alimento è lontano dai valori stimati per 100 g; None se è un'altra cosa (oltre un quarto delle kcal
/// o 8 g di un macro): meglio la stima di chi scrive che l'alimento sbagliato.
fn distance(food: &Value, est: &[Option<f64>; 4]) -> Option<f64> {
    let kcal = est[0]?;
    let gap = (food["kcal"].as_f64()? - kcal).abs();
    if gap > (kcal * 0.25).max(15.0) {
        return None;
    }
    let mut d = gap / kcal.max(20.0);
    for (k, e) in ["protein", "carbs", "fat"].iter().zip(&est[1..]) {
        if let Some(e) = e {
            let g = (food[*k].as_f64().unwrap_or(0.0) - e).abs();
            if g > 8.0 {
                return None;
            }
            d += g / 50.0;
        }
    }
    Some(d)
}

pub(crate) fn log_text(conn: &Connection, cat: Option<&Connection>, a: &Value) -> CoreResult<Value> {
    let date = s(a, "date")?;
    check_date(date)?;
    let meal = s(a, "meal")?;
    check_meal(meal)?;
    // Di norma è un racconto di ciò che si è mangiato; `status`/`planned` servono a dettare un previsto.
    new_status(a)?;
    let items = a["items"]
        .as_array()
        .filter(|x| !x.is_empty())
        .ok_or_else(|| CoreError::new("invalid_argument", "Scegli almeno un alimento."))?;
    let preview = a["preview"].as_bool() != Some(false);
    let reference = |f: &Value| if f["catalog_id"].is_i64() { json!({ "catalog_id": f["catalog_id"] }) } else { json!({ "food_id": f["id"] }) };
    // Ogni voce può avere il suo pasto: una giornata raccontata in una volta è una sola chiamata.
    let meal_of = |it: &Value| opt_s(it, "meal").unwrap_or_else(|| meal.to_string());
    for it in items {
        check_meal(&meal_of(it))?;
    }
    let (mut out, mut writes, mut quick, mut totals) = (Vec::new(), Vec::new(), Vec::new(), [0.0f64; 4]);
    for it in items {
        let query = it["name"].clone();
        let est = ["est_kcal", "est_protein", "est_carbs", "est_fat"].map(|k| opt_f(it, k));
        let per_100 = opt_f(it, "grams").filter(|g| *g > 0.0 && est[0].is_some()).map(|g| est.map(|v| v.map(|v| v * 100.0 / g)));
        let food = match find_food(conn, cat, it, per_100.as_ref())? {
            Ok(food) => food,
            // Con una stima non si resta fermi: diventa una voce veloce, riconoscibile come stima (almeno 1 kcal).
            Err(_) if est[0].is_some() => {
                let est = [est[0].map(|k| k.max(1.0)), est[1], est[2], est[3]];
                let label = format!("{} (stima)", query.as_str().unwrap_or("Alimento").trim());
                let v = json!({ "date": date, "meal": meal_of(it), "time": a["time"], "label": label, "grams": it["grams"], "estimated": true, "kcal": est[0], "protein": est[1], "carbs": est[2], "fat": est[3], "status": a["status"], "planned": a["planned"] });
                let mut check = v.clone();
                check["preview"] = json!(true);
                quick_save(conn, &check)?;
                for (t, e) in totals.iter_mut().zip(&est) {
                    *t += e.unwrap_or(0.0);
                }
                out.push(json!({ "query": query, "status": "estimated", "name": label, "grams": it["grams"], "kcal": est[0], "protein": est[1], "carbs": est[2], "fat": est[3] }));
                quick.push(v);
                continue;
            }
            Err(candidates) => {
                let list: Vec<Value> = candidates.iter().map(|c| {
                    let mut x = reference(c);
                    for k in ["name", "brand", "kcal", "portion_g"] { x[k] = c[k].clone(); }
                    x
                }).collect();
                let status = if list.is_empty() { "not_found" } else { "ambiguous" };
                out.push(json!({ "query": query, "status": status, "candidates": list }));
                continue;
            }
        };
        let mut line = reference(&food);
        line["query"] = query;
        line["name"] = food["name"].clone();
        // Con un'unità si usa il peso che l'alimento conosce; se non lo conosce la quantità manca e va chiesta.
        let by_unit = match (opt_s(it, "unit"), opt_f(it, "amount")) {
            (Some(unit), Some(amount)) => {
                let units = match food["id"].as_i64() {
                    Some(id) if !food["catalog_id"].is_i64() => food_units(conn, id)?,
                    // Una voce del catalogo non ha ancora unità scritte: valgono i grammi e la sua porzione.
                    _ => json!([{ "unit": "g", "grams": 1.0 }, { "unit": "porzione", "grams": food["portion_g"] }]),
                };
                units.as_array().and_then(|u| u.iter().find(|u| u["unit"] == unit.as_str())).and_then(|u| u["grams"].as_f64()).map(|g| g * amount)
            }
            _ => None,
        };
        let grams = opt_f(it, "grams").or(by_unit).or_else(|| Some(opt_f(it, "portions")? * food["portion_g"].as_f64().filter(|p| *p > 0.0)?))
            // Alimento noto e quantità no: dalle calorie stimate.
            .or_else(|| Some((est[0]? * 100.0 / food["kcal"].as_f64().filter(|k| *k >= 5.0)?).round()).filter(|g| *g >= 1.0));
        let Some(grams) = grams else {
            line["status"] = json!("need_quantity");
            line["portion_g"] = food["portion_g"].clone();
            out.push(line);
            continue;
        };
        check_grams(grams)?;
        line["status"] = json!("ok");
        line["grams"] = json!(grams);
        for (n, k) in ["kcal", "protein", "carbs", "fat"].into_iter().enumerate() {
            let v = food[k].as_f64().map(|v| calc::per_quantity(v, grams));
            totals[n] += v.unwrap_or(0.0);
            line[k] = json!(v.map(r1));
        }
        writes.push((reference(&food), grams, meal_of(it)));
        out.push(line);
    }
    let ready = writes.len() + quick.len() == items.len();
    let save = ready && !preview;
    if save {
        // Le voci del catalogo diventano alimenti della persona solo quando si scrive davvero.
        let mut entries: Vec<(String, Vec<Value>)> = Vec::new();
        for (food, grams, meal) in &writes {
            let id = match (opt_i(food, "catalog_id"), cat) {
                (Some(c), Some(cat)) => crate::catalog::adopt_in(conn, cat, c)?,
                _ => i(food, "food_id")?,
            };
            let entry = json!({ "food_id": id, "grams": grams });
            match entries.iter_mut().find(|(m, _)| m == meal) {
                Some((_, list)) => list.push(entry),
                None => entries.push((meal.clone(), vec![entry])),
            }
        }
        for (meal, list) in entries {
            handle(
                conn,
                "diary.add",
                &json!({ "date": date, "meal": meal, "time": a["time"], "items": list, "status": a["status"], "planned": a["planned"] }),
            )?;
        }
        for v in &quick {
            quick_save(conn, v)?;
        }
    }
    Ok(json!({ "ready": ready, "preview": preview, "saved": save, "items": out,
               "totals": { "kcal": totals[0].round(), "protein": r1(totals[1]), "carbs": r1(totals[2]), "fat": r1(totals[3]) } }))
}

/// Fonte scritta su ogni alimento importato: la licenza ODbL chiede di dirla.
pub(crate) const OFF_SOURCE: &str = "Open Food Facts · licenza ODbL";

/// Una riga di Open Food Facts → campi per 100 g, oppure None se mancano nome, codice, energia o macro.
fn off_food(p: &Value) -> Option<Value> {
    let text = |k: &str| p[k].as_str().map(str::trim).filter(|x| !x.is_empty()).map(str::to_string);
    let n = p.get("nutriments").unwrap_or(p);
    let num = |k: &str| n[k].as_f64().or_else(|| n[k].as_str()?.trim().parse().ok()).filter(|v| v.is_finite() && *v >= 0.0);
    let grams = |k: &str| num(k).filter(|v| *v <= 100.0);
    let code: String = p["code"].as_str()?.chars().filter(|c| c.is_ascii_digit()).collect();
    if !(8..=14).contains(&code.len()) {
        return None;
    }
    let kcal = num("energy-kcal_100g").or_else(|| num("energy_100g").map(|kj| kj / 4.184)).filter(|v| *v <= 900.0)?;
    let serving = num("serving_quantity").or_else(|| p["serving_quantity"].as_str()?.trim().replace(',', ".").parse().ok()).filter(|g| (1.0..=1000.0).contains(g));
    let brand = text("brands").and_then(|b| b.split(',').map(str::trim).find(|x| !x.is_empty()).map(str::to_string));
    Some(json!({ "barcode": code, "name": text("product_name_it").or_else(|| text("product_name"))?, "brand": brand, "portion_g": serving,
        "kcal": r1(kcal), "protein": grams("proteins_100g")?, "carbs": grams("carbohydrates_100g")?, "fat": grams("fat_100g")?,
        "fiber": grams("fiber_100g"), "sugar": grams("sugars_100g"), "saturated": grams("saturated-fat_100g"), "salt": grams("salt_100g") }))
}

/// Una risposta di Open Food Facts (scaricata dall'app, il nucleo non ha rete) → un alimento della persona.
/// `{ code, product }` (`product` è l'oggetto «product» della risposta, o la risposta intera) →
/// `{ status: saved|known|incomplete, food?, draft? }`. Incompleto = mancano energia o macro, o non tornano i conti:
/// la bozza serve a completare i valori dall'etichetta, non si salva niente.
fn save_off(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let code: String = s(a, "code")?.chars().filter(|c| c.is_ascii_digit()).collect();
    if !(8..=14).contains(&code.len()) {
        return Err(CoreError::new("invalid_argument", "Il codice a barre ha da 8 a 14 cifre."));
    }
    let given = a.get("product").cloned().unwrap_or(Value::Null);
    let mut p = if given["product"].is_object() { given["product"].clone() } else { given };
    if !p.is_object() || (given_status_not_found(&a["product"])) {
        return Err(CoreError::new("not_found", "Open Food Facts non ha questo prodotto."));
    }
    // Il prodotto deve essere quello chiesto (anche con lo zero davanti dei lettori UPC).
    let theirs: String = p["code"].as_str().unwrap_or(&code).chars().filter(|c| c.is_ascii_digit()).collect();
    if !barcode_variants(&code).iter().any(|c| barcode_variants(&theirs).contains(c)) {
        return Err(CoreError::new("invalid_argument", "La risposta è di un altro prodotto."));
    }
    p["code"] = json!(code);
    for v in barcode_variants(&code) {
        if let Some(x) = rows(conn, "SELECT * FROM foods WHERE barcode = ?1", [v])?.into_iter().next() {
            return Ok(json!({ "status": "known", "food": x }));
        }
    }
    let name = |p: &Value| ["product_name_it", "product_name"].iter().find_map(|k| p[k].as_str().map(str::trim).filter(|x| !x.is_empty()).map(|x| x.chars().take(120).collect::<String>()));
    let complete = off_food(&p).filter(|x| {
        let m = |k: &str| x[k].as_f64().unwrap_or(0.0);
        m("protein") + m("carbs") + m("fat") <= 100.5 && m("sugar") <= m("carbs") + 0.5 && m("saturated") <= m("fat") + 0.5
    });
    let Some(x) = complete else {
        let n = p.get("nutriments").unwrap_or(&p);
        let num = |k: &str| n[k].as_f64().or_else(|| n[k].as_str()?.trim().parse().ok()).filter(|v| v.is_finite() && (0.0..=900.0).contains(v));
        let Some(name) = name(&p) else {
            return Err(CoreError::new("not_found", "Il prodotto non ha un nome: inseriscilo a mano."));
        };
        return Ok(json!({ "status": "incomplete", "draft": { "barcode": code, "name": name,
            "brand": p["brands"].as_str().and_then(|b| b.split(',').next()).map(str::trim),
            "kcal": num("energy-kcal_100g"), "protein": num("proteins_100g"), "carbs": num("carbohydrates_100g"), "fat": num("fat_100g"),
            "fiber": num("fiber_100g"), "sugar": num("sugars_100g"), "saturated": num("saturated-fat_100g"), "salt": num("salt_100g") } }));
    };
    let v = |k: &str| x[k].as_f64();
    let portion_name = v("portion_g").map(|_| "porzione");
    conn.execute("INSERT INTO foods (name, brand, barcode, kcal, protein, carbs, fat, fiber, sugar, saturated, salt, portion_g, portion_name, source, custom) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,0)",
        rusqlite::params![x["name"].as_str().map(|n| n.chars().take(120).collect::<String>()), x["brand"].as_str(), code, v("kcal"), v("protein"), v("carbs"), v("fat"), v("fiber"), v("sugar"), v("saturated"), v("salt"), v("portion_g"), portion_name, OFF_SOURCE])?;
    let id = conn.last_insert_rowid();
    Ok(json!({ "status": "saved", "food": row(conn, "SELECT * FROM foods WHERE id = ?1", [id], "alimento")? }))
}

/// Open Food Facts risponde `{ "status": 0 }` (o `status_verbose: product not found`) per un codice che non conosce.
fn given_status_not_found(v: &Value) -> bool {
    v["status"].as_i64() == Some(0) || v["status"].as_str() == Some("0")
}

fn import_off(conn: &Connection, a: &Value) -> CoreResult<Value> {
    use std::io::BufRead;
    let path = s(a, "path")?;
    let unreadable = || CoreError::new("invalid_argument", "Il file non si legge: serve un JSONL o un CSV di Open Food Facts, non compresso.");
    let file = std::fs::File::open(path).map_err(|_| unreadable())?;
    let mut lines = std::io::BufReader::new(file).split(b'\n')
        .map(|l| l.map(|b| String::from_utf8_lossy(&b).trim_end_matches('\r').to_string()));
    let first = lines.next().transpose().map_err(|_| unreadable())?.ok_or_else(unreadable)?;
    let jsonl = first.trim_start().starts_with('{');
    let header: Vec<String> = first.split('\t').map(str::to_string).collect();
    if !jsonl && !header.iter().any(|h| h == "code") {
        return Err(unreadable());
    }
    let preview = a["preview"].as_bool() != Some(false);
    let all = a["all_countries"].as_bool() == Some(true);
    let (mut read, mut added, mut duplicates, mut incomplete, mut abroad) = (0, 0, 0, 0, 0);
    let tx = conn.unchecked_transaction()?;
    for line in jsonl.then(|| Ok(first.clone())).into_iter().chain(lines) {
        let line = line.map_err(|_| unreadable())?;
        if line.trim().is_empty() {
            continue;
        }
        read += 1;
        let product: Value = if jsonl {
            serde_json::from_str(&line).unwrap_or(Value::Null)
        } else {
            Value::Object(header.iter().cloned().zip(line.split('\t').map(|v| json!(v))).collect())
        };
        // Il file pubblico è mondiale: si tengono i prodotti venduti in Italia, quando il paese è indicato.
        let countries = &product["countries_tags"];
        let countries = countries.as_str().map(str::to_string)
            .or_else(|| countries.as_array().map(|v| v.iter().filter_map(Value::as_str).collect::<Vec<_>>().join(",")));
        if !all && countries.is_some_and(|c| !c.is_empty() && !c.contains("en:italy")) {
            abroad += 1;
            continue;
        }
        let Some(x) = off_food(&product) else {
            incomplete += 1;
            continue;
        };
        // Un codice già presente (anche di un alimento della persona) non si tocca.
        let code = x["barcode"].as_str().unwrap_or_default();
        let mut known = false;
        for c in barcode_variants(code) {
            known |= tx.query_row("SELECT COUNT(*) FROM foods WHERE barcode = ?1", [c], |r| r.get::<_, i64>(0))? > 0;
        }
        if known {
            duplicates += 1;
            continue;
        }
        let v = |k: &str| x[k].as_f64();
        tx.execute("INSERT INTO foods (name, brand, barcode, kcal, protein, carbs, fat, fiber, sugar, saturated, salt, source, custom) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,0)",
            rusqlite::params![x["name"].as_str(), x["brand"].as_str(), code, v("kcal"), v("protein"), v("carbs"), v("fat"), v("fiber"), v("sugar"), v("saturated"), v("salt"), OFF_SOURCE])?;
        added += 1;
    }
    if preview { tx.rollback()? } else { tx.commit()? }
    Ok(json!({ "preview": preview, "read": read, "added": added, "duplicates": duplicates, "incomplete": incomplete, "other_countries": abroad, "source": OFF_SOURCE }))
}

/// Si offre un'unità solo se se ne conosce il peso: dalla porzione dell'alimento o scritto dalla persona (che vince).
fn food_units(conn: &Connection, id: i64) -> CoreResult<Value> {
    let food = row(conn, "SELECT portion_g, portion_name FROM foods WHERE id = ?1", [id], "alimento")?;
    let mut found: Vec<(&str, String, f64)> = vec![("g", "g".into(), 1.0)];
    if let Some(g) = food["portion_g"].as_f64().filter(|g| *g > 0.0) {
        let name = food["portion_name"].as_str().unwrap_or("").trim().to_string();
        let unit = match name.as_str() {
            "cucchiaio" => "cucchiaio",
            "cucchiaino" => "cucchiaino",
            "frutto" => "pezzo",
            n if n.starts_with("pezzo") => "pezzo",
            _ => "porzione",
        };
        found.push((unit, if name.is_empty() { "porzione".into() } else { name }, g));
    }
    for r in rows(conn, "SELECT unit, grams FROM food_units WHERE food_id = ?1", [id])? {
        let Some(unit) = ["ml", "pezzo", "cucchiaio", "cucchiaino"].into_iter().find(|u| r["unit"] == *u) else { continue };
        found.retain(|x| x.0 != unit);
        found.push((unit, unit.into(), r["grams"].as_f64().unwrap_or(0.0)));
    }
    let order = ["g", "ml", "porzione", "pezzo", "cucchiaio", "cucchiaino"];
    found.sort_by_key(|x| order.iter().position(|u| *u == x.0));
    Ok(json!(found.into_iter().map(|(unit, label, grams)| json!({ "unit": unit, "label": label, "grams": grams })).collect::<Vec<_>>()))
}

fn foods_list(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let q = opt_s(a, "q").unwrap_or_default().trim().to_lowercase();
    let scope = opt_s(a, "scope").unwrap_or_else(|| "all".into());
    let mut sql = String::from("SELECT f.*, (SELECT COUNT(*) FROM diary d WHERE d.food_id = f.id) AS uses,
        (SELECT d.grams FROM diary d WHERE d.food_id = f.id AND d.status = 'eaten' AND d.planned = 0 ORDER BY d.date DESC, d.id DESC LIMIT 1) AS last_g FROM foods f WHERE 1 = 1");
    let mut params: Vec<String> = Vec::new();
    match scope.as_str() {
        "favorite" => sql.push_str(" AND f.favorite = 1"),
        "mine" => sql.push_str(" AND f.custom = 1"),
        "recent" => sql.push_str(
            " AND f.id IN (SELECT food_id FROM diary WHERE status = 'eaten' AND planned = 0)",
        ),
        _ => {}
    }
    for w in q.split_whitespace() {
        params.push(format!("%{w}%"));
        sql.push_str(&format!(" AND (lower(f.name) LIKE ?{0} OR lower(COALESCE(f.brand,'')) LIKE ?{0})", params.len()));
    }
    sql.push_str(" ORDER BY uses DESC, f.favorite DESC, f.name COLLATE NOCASE LIMIT 100");
    let mut out = with_default_portion(rows(conn, &sql, rusqlite::params_from_iter(params.iter()))?);
    // Cercando fra tutti: dopo i propri alimenti quelli del catalogo sul telefono.
    if scope == "all" && !q.is_empty() {
        crate::catalog::append_matches(conn, &q, &mut out)?;
    }
    Ok(json!(out))
}

/// Aggiunge a ogni alimento la quantità di partenza (la porzione, se c'è, altrimenti 100 g) e le sue kcal.
fn with_default_portion(list: Vec<Value>) -> Vec<Value> {
    list.into_iter().map(|mut x| {
        let g = x["portion_g"].as_f64().filter(|p| *p > 0.0).unwrap_or(100.0);
        x["default_g"] = json!(g);
        default_values(&mut x, g);
        x
    }).collect()
}

/// kcal, macro e fibre della quantità di partenza: la riga di un risultato li mostra senza rifare i conti.
pub(crate) fn default_values(x: &mut Value, g: f64) {
    x["default_kcal"] = json!(calc::per_quantity(x["kcal"].as_f64().unwrap_or(0.0), g).round());
    for (from, to) in [("protein", "default_protein"), ("carbs", "default_carbs"), ("fat", "default_fat"), ("fiber", "default_fiber")] {
        x[to] = json!(x[from].as_f64().map(|v| r1(calc::per_quantity(v, g))));
    }
}

fn save_food(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let name = s(a, "name")?.trim().to_string();
    if name.is_empty() {
        return Err(CoreError::new("invalid_argument", "Scrivi il nome dell'alimento."));
    }
    let kcal = f(a, "kcal")?;
    if !(0.0..=900.0).contains(&kcal) {
        return Err(CoreError::new("invalid_argument", "L'energia per 100 g deve stare fra 0 e 900 kcal."));
    }
    for k in ["protein", "carbs", "fat", "fiber", "sugar", "saturated", "salt", "portion_g"] {
        if opt_f(a, k).map(|v| v < 0.0 || v > 1000.0).unwrap_or(false) {
            return Err(CoreError::new("invalid_argument", format!("Valore non valido: {k}")));
        }
    }
    // Il codice a barre è unico: se è già di un altro alimento lo si dice, invece di un errore dell'archivio.
    // Si salvano solo le cifre, come le cerca il lettore (spazi e trattini dell'etichetta si tolgono).
    let barcode = opt_s(a, "barcode").map(|b| b.trim().to_string()).filter(|b| !b.is_empty());
    let barcode = match barcode {
        Some(raw) => {
            let digits: String = raw.chars().filter(|c| c.is_ascii_digit()).collect();
            if !(3..=14).contains(&digits.len()) || raw.chars().any(|c| !(c.is_ascii_digit() || c == ' ' || c == '-')) {
                return Err(CoreError::new("invalid_argument", "Il codice a barre ha da 3 a 14 cifre."));
            }
            Some(digits)
        }
        None => None,
    };
    for b in barcode.iter().flat_map(|b| barcode_variants(b)) {
        let other: Option<String> = conn.query_row("SELECT name FROM foods WHERE barcode = ?1 AND id IS NOT ?2", (b, opt_i(a, "id")), |r| r.get(0)).ok();
        if let Some(n) = other {
            return Err(CoreError::new("duplicate_barcode", format!("Questo codice è già assegnato a «{n}».")));
        }
    }
    let pn = opt_s(a, "portion_name").map(|x| x.trim().to_string()).filter(|x| !x.is_empty());
    let brand = opt_s(a, "brand").map(|x| x.trim().to_string()).filter(|x| !x.is_empty());
    let p = (opt_f(a, "protein").unwrap_or(0.0), opt_f(a, "carbs").unwrap_or(0.0), opt_f(a, "fat").unwrap_or(0.0));
    let ex = (opt_f(a, "fiber"), opt_f(a, "sugar"), opt_f(a, "saturated"), opt_f(a, "salt"), opt_f(a, "portion_g").filter(|v| *v > 0.0));
    if let Some(id) = opt_i(a, "id") {
        touched(conn.execute("UPDATE foods SET name=?1, brand=?2, barcode=?3, kcal=?4, protein=?5, carbs=?6, fat=?7, fiber=?8, sugar=?9, saturated=?10, salt=?11, portion_g=?12, portion_name=?13 WHERE id=?14",
            (&name, &brand, &barcode, kcal, p.0, p.1, p.2, ex.0, ex.1, ex.2, ex.3, ex.4, &pn, id))?, "alimento")?;
        Ok(json!({ "id": id }))
    } else {
        conn.execute("INSERT INTO foods (name, brand, barcode, kcal, protein, carbs, fat, fiber, sugar, saturated, salt, portion_g, portion_name, source, custom) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,'Inserito da te',1)",
            (&name, &brand, &barcode, kcal, p.0, p.1, p.2, ex.0, ex.1, ex.2, ex.3, ex.4, &pn))?;
        Ok(json!({ "id": conn.last_insert_rowid() }))
    }
}

pub(crate) fn goal_for(conn: &Connection, date: &str) -> CoreResult<Value> {
    use chrono::Datelike;
    let mut g = rows(conn, "SELECT * FROM goals WHERE date_from <= ?1 ORDER BY date_from DESC LIMIT 1", [date])?.into_iter().next().unwrap_or(Value::Null);
    // Se quel giorno della settimana ha i suoi numeri valgono quelli; «base» dice quelli di partenza.
    if let (Some(from), Ok(d)) = (g["date_from"].as_str().map(str::to_string), check_date(date)) {
        let special = rows(conn, "SELECT * FROM goal_days WHERE date_from = ?1 AND weekday = ?2", (&from, d.weekday().number_from_monday()))?;
        if let Some(x) = special.first() {
            g["base"] = g.clone();
            for k in ["kcal", "protein", "carbs", "fat"] {
                g[k] = x[k].clone();
            }
        }
    }
    Ok(g)
}

/// La giornata del diario. Nei `totals` entra solo ciò che è stato mangiato (`status: eaten`); il previsto
/// si somma a parte (`planned_kcal`, `planned_totals`) e gli altri stati stanno in `status_totals`, così
/// previsto e mangiato non si mescolano mai. Ogni voce porta `status` e lo specchio legacy `planned`
/// (1 solo se prevista); ogni pasto porta `kcal` come prima (mangiato + previsto, la grandezza del pasto
/// che l'interfaccia mostra) più `eaten_kcal`, `planned_kcal`, `other_kcal` e `status_counts`.
fn day(conn: &Connection, date: &str) -> CoreResult<Value> {
    let items = rows(conn, "SELECT d.*, f.name, f.brand, f.recipe_id, f.kcal AS kcal100, f.protein AS p100, f.carbs AS c100, f.fat AS f100, f.portion_g, f.portion_name,
        f.fiber AS fiber100, f.sugar AS sugar100, f.saturated AS saturated100, f.salt AS salt100
        FROM diary d JOIN foods f ON f.id = d.food_id WHERE d.date = ?1 ORDER BY d.time, d.id", [date])?;
    let quick = rows(conn, "SELECT * FROM quick_entries WHERE date = ?1 ORDER BY time, id", [date])?;
    let mut meals = Vec::new();
    // Per stato: [voci, kcal, proteine, carboidrati, grassi].
    let mut by_status: std::collections::BTreeMap<&str, [f64; 5]> =
        DIARY_STATUSES.iter().map(|s| (*s, [0.0; 5])).collect();
    for m in MEALS {
        let mut list: Vec<Value> = items
            .iter()
            .filter(|x| x["meal"] == m)
            .map(|x| {
                let g = x["grams"].as_f64().unwrap_or(0.0);
                let mut y = x.clone();
                let status = effective_status(x);
                y["status"] = json!(status);
                y["planned"] = json!(planned_of(status));
                y["kcal"] =
                    json!(calc::per_quantity(x["kcal100"].as_f64().unwrap_or(0.0), g).round());
                y["protein"] = json!(calc::per_quantity(x["p100"].as_f64().unwrap_or(0.0), g));
                y["carbs"] = json!(calc::per_quantity(x["c100"].as_f64().unwrap_or(0.0), g));
                y["fat"] = json!(calc::per_quantity(x["f100"].as_f64().unwrap_or(0.0), g));
                for (k, _) in OTHERS {
                    y[k] = json!(x[format!("{k}100")]
                        .as_f64()
                        .map(|v| calc::per_quantity(v, g)));
                }
                y
            })
            .collect();
        // Le voci veloci stanno nel pasto con id negativo, per non confondersi con quelle del diario.
        list.extend(quick.iter().filter(|x| x["meal"] == m).map(|x| {
            let mut y = x.clone();
            let status = effective_status(x);
            y["quick_id"] = x["id"].clone();
            y["id"] = json!(-x["id"].as_i64().unwrap_or(0));
            y["quick"] = json!(true);
            y["estimated"] = json!(x["estimated"].as_i64() == Some(1));
            y["name"] = json!(x["label"].as_str().unwrap_or("Traccia veloce"));
            y["status"] = json!(status);
            y["planned"] = json!(planned_of(status));
            y
        }));
        let mut counts = serde_json::Map::new();
        let (mut eaten_kcal, mut planned_kcal, mut other_kcal) = (0.0, 0.0, 0.0);
        for x in &list {
            let status = x["status"].as_str().unwrap_or("eaten");
            let v = |k: &str| x[k].as_f64().unwrap_or(0.0);
            let e = by_status
                .entry(
                    DIARY_STATUSES
                        .iter()
                        .find(|s| **s == status)
                        .copied()
                        .unwrap_or("eaten"),
                )
                .or_default();
            e[0] += 1.0;
            e[1] += v("kcal");
            e[2] += v("protein");
            e[3] += v("carbs");
            e[4] += v("fat");
            match status {
                "eaten" => eaten_kcal += v("kcal"),
                "planned" => planned_kcal += v("kcal"),
                _ => other_kcal += v("kcal"),
            }
            let n = counts.entry(status.to_string()).or_insert_with(|| json!(0));
            *n = json!(n.as_i64().unwrap_or(0) + 1);
        }
        if list.is_empty() {
            meals.push(json!({ "meal": m, "items": [], "kcal": 0, "eaten_kcal": 0, "planned_kcal": 0, "other_kcal": 0,
                               "status_counts": {}, "planned": false, "time": null }));
            continue;
        }
        let is_planned = list.iter().all(|x| x["status"] == "planned");
        let time = list[0]["time"].clone();
        meals.push(json!({ "meal": m, "items": list, "kcal": eaten_kcal + planned_kcal, "eaten_kcal": eaten_kcal,
                           "planned_kcal": planned_kcal, "other_kcal": other_kcal, "status_counts": Value::Object(counts),
                           "planned": is_planned, "time": time }));
    }
    // Gli altri valori del giorno (solo ciò che è mangiato). «missing» = voci di cui il dato non c'è: il totale è per difetto.
    let eaten: Vec<&Value> = meals
        .iter()
        .flat_map(|m| m["items"].as_array().into_iter().flatten())
        .filter(|x| x["status"] == "eaten")
        .collect();
    let nutrients: Vec<Value> = OTHERS.iter().map(|(k, label)| {
        let known: Vec<f64> = eaten.iter().filter_map(|x| x[*k].as_f64()).collect();
        let sum: f64 = known.iter().sum();
        json!({ "key": k, "label": label, "grams": (!known.is_empty()).then(|| (sum * 100.0).round() / 100.0), "missing": eaten.len() - known.len() })
    }).collect();
    let totals_of = |s: &str| {
        let e = by_status[s];
        json!({ "count": e[0] as i64, "kcal": e[1], "protein": r1(e[2]), "carbs": r1(e[3]), "fat": r1(e[4]) })
    };
    let status_totals: serde_json::Map<String, Value> = DIARY_STATUSES
        .iter()
        .map(|s| (s.to_string(), totals_of(s)))
        .collect();
    let goal = goal_for(conn, date)?;
    if let Some(kcal) = goal["kcal"].as_f64() {
        meal_targets(&mut meals, kcal, by_status["eaten"][1], &meal_shares(conn)?);
    }
    Ok(json!({ "date": date, "meals": meals,
               "totals": { "kcal": by_status["eaten"][1], "protein": r1(by_status["eaten"][2]), "carbs": r1(by_status["eaten"][3]), "fat": r1(by_status["eaten"][4]) },
               "planned_kcal": by_status["planned"][1], "planned_totals": totals_of("planned"),
               "status_totals": Value::Object(status_totals), "goal": goal, "nutrients": nutrients,
               // Il totale importato del giorno, anche quando non conta perché ci sono i pasti: vedi `totals.rs`.
               "imported": crate::totals::of_day(conn, date)?,
               "logged_meals": meals.iter().filter(|m| m["status_counts"]["eaten"].as_i64().unwrap_or(0) > 0).count() }))
}

/// Settimana del diario (lunedì–domenica) con i pasti di ogni giorno: stessi dati di `diary.day`, in una chiamata.
fn diary_week(conn: &Connection, date: &str) -> CoreResult<Value> {
    use chrono::Datelike;
    let d = check_date(date)?;
    let monday = d - chrono::Duration::days(d.weekday().num_days_from_monday() as i64);
    let mut days = Vec::new();
    for k in 0..7 {
        days.push(day(conn, &(monday + chrono::Duration::days(k)).to_string())?);
    }
    // I pasti del giorno, oppure il totale importato quando pasti non ce ne sono: mai tutti e due.
    let logged: Vec<f64> = days.iter().filter_map(|x| if x["logged_meals"].as_u64().unwrap_or(0) > 0 { x["totals"]["kcal"].as_f64() } else if x["imported"]["counts"] == true { x["imported"]["kcal"].as_f64() } else { None }).collect();
    let avg = if logged.is_empty() { 0.0 } else { logged.iter().sum::<f64>() / logged.len() as f64 };
    Ok(json!({ "from": monday.to_string(), "to": (monday + chrono::Duration::days(6)).to_string(), "days": days,
               "logged_days": logged.len(), "average_kcal": avg.round() }))
}

pub(crate) fn pref(conn: &Connection, key: &str) -> CoreResult<Option<String>> {
    Ok(rows(conn, "SELECT value FROM nutri_prefs WHERE key = ?1", [key])?.first().and_then(|r| r["value"].as_str().map(String::from)))
}

pub(crate) fn set_pref(conn: &Connection, key: &str, value: Option<String>) -> CoreResult<()> {
    match value {
        Some(v) => conn.execute("INSERT INTO nutri_prefs (key, value) VALUES (?1, ?2) ON CONFLICT(key) DO UPDATE SET value = excluded.value", (key, v))?,
        None => conn.execute("DELETE FROM nutri_prefs WHERE key = ?1", [key])?,
    };
    Ok(())
}

fn water_day(conn: &Connection, date: &str) -> CoreResult<Value> {
    check_date(date)?;
    let ml: f64 = rows(conn, "SELECT ml FROM water WHERE date = ?1", [date])?.first().and_then(|r| r["ml"].as_f64()).unwrap_or(0.0);
    Ok(json!({ "date": date, "ml": ml, "goal_ml": pref(conn, "water_goal_ml")?.and_then(|v| v.parse::<f64>().ok()) }))
}

/// Quote dei pasti sull'energia del giorno, in percentuale (Colazione, Pranzo, Cena, Spuntino). È una convenzione modificabile.
const DEFAULT_SHARES: [f64; 4] = [25.0, 35.0, 30.0, 10.0];

fn meal_shares(conn: &Connection) -> CoreResult<[f64; 4]> {
    let saved = pref(conn, "meal_shares")?.and_then(|v| serde_json::from_str::<[f64; 4]>(&v).ok());
    Ok(saved.unwrap_or(DEFAULT_SHARES))
}

/// A ogni pasto il suo «target_kcal»: per quelli già registrati è la quota dell'obiettivo; per quelli ancora da
/// mangiare si divide ciò che resta in proporzione alle loro quote, così l'obiettivo si ricalcola durante il giorno.
fn meal_targets(meals: &mut [Value], goal: f64, eaten: f64, shares: &[f64; 4]) {
    // Aperto = non ancora mangiato e non chiuso in altro modo: un pasto saltato non riceve una quota.
    let open = |m: &Value| {
        m["items"]
            .as_array()
            .is_none_or(|x| x.iter().all(|i| i["status"] == "planned"))
    };
    let open_share: f64 = meals
        .iter()
        .zip(shares)
        .filter(|(m, _)| open(m))
        .map(|(_, s)| s)
        .sum();
    let left = (goal - eaten).max(0.0);
    for (m, share) in meals.iter_mut().zip(shares) {
        let target = if open(m) { if open_share > 0.0 { left * share / open_share } else { 0.0 } } else { goal * share / 100.0 };
        m["target_kcal"] = json!(target.round());
    }
}

fn minutes(hhmm: &str) -> CoreResult<i64> {
    let bad = || CoreError::new("invalid_argument", format!("Ora non valida: {hhmm} (serve HH:MM)."));
    let (h, m) = hhmm.split_once(':').ok_or_else(bad)?;
    let (h, m): (i64, i64) = (h.parse().map_err(|_| bad())?, m.parse().map_err(|_| bad())?);
    if (0..24).contains(&h) && (0..60).contains(&m) { Ok(h * 60 + m) } else { Err(bad()) }
}

fn fast_get(conn: &Connection, time: &str) -> CoreResult<Value> {
    let now = minutes(time)?;
    let Some(window) = pref(conn, "fast_window")? else {
        // Gli ultimi orari, se ci sono: riaccendendo si riparte da lì.
        let last = pref(conn, "fast_last")?;
        let hours = last.as_deref().and_then(|w| w.split_once('-'));
        return Ok(json!({ "enabled": false, "from": hours.map(|h| h.0), "to": hours.map(|h| h.1) }));
    };
    let (from, to) = window.split_once('-').unwrap_or(("12:00", "20:00"));
    let (a, b) = (minutes(from)?, minutes(to)?);
    // La finestra può passare la mezzanotte (per esempio 18:00–02:00).
    let day = 24 * 60;
    let into = (now - a).rem_euclid(day);
    let length = (b - a).rem_euclid(day);
    let eating = into < length;
    let left = if eating { length - into } else { day - into };
    Ok(json!({ "enabled": true, "from": from, "to": to, "eating": eating, "minutes_left": left, "window_minutes": length, "remind": pref(conn, "fast_remind")?.is_some() }))
}

/// Per ogni giorno, gli orari dei pasti registrati, in ordine e senza ripetizioni. Né dentro né fuori, e nessun conteggio.
fn fast_history(conn: &Connection, date: &str, days: i64) -> CoreResult<Value> {
    let end = check_date(date)?;
    let mut out = Vec::new();
    for k in (0..days.clamp(1, 90)).rev() {
        let d = (end - chrono::Duration::days(k)).to_string();
        let times = rows(conn, "SELECT time FROM diary WHERE date = ?1 AND status = 'eaten' AND planned = 0 AND time IS NOT NULL UNION SELECT time FROM quick_entries WHERE date = ?1 AND status = 'eaten' AND time IS NOT NULL", [&d])?;
        let mut at: Vec<i64> = times.iter().filter_map(|t| minutes(t["time"].as_str()?).ok()).collect();
        at.sort_unstable();
        at.dedup();
        let at: Vec<String> = at.iter().map(|m| format!("{:02}:{:02}", m / 60, m % 60)).collect();
        out.push(json!({ "date": d, "times": at }));
    }
    Ok(json!({ "enabled": pref(conn, "fast_window")?.is_some(), "days": out }))
}

/// Somma ciò che serve: i pasti previsti nel diario, il piano del nutrizionista (se acceso, dove il diario non ha già
/// previsto quel pasto) e le ricette scelte. Una ricetta prevista si scompone nei suoi ingredienti.
fn shopping(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let (from, to) = (s(a, "from")?, s(a, "to")?);
    if check_date(to)? < check_date(from)? {
        return Err(CoreError::new("invalid_argument", "La fine viene prima dell'inizio."));
    }
    let mut need: std::collections::BTreeMap<String, (String, f64)> = Default::default();
    let mut add = |name: &str, grams: f64| {
        let e = need.entry(name.to_lowercase()).or_insert_with(|| (name.to_string(), 0.0));
        e.1 += grams;
    };
    let mut food = |id: i64, name: &str, grams: f64| -> CoreResult<()> {
        let recipe_id: Option<i64> = conn.query_row("SELECT recipe_id FROM foods WHERE id = ?1", [id], |r| r.get(0)).ok().flatten();
        match recipe_id {
            Some(rid) => {
                let r = recipe(conn, rid)?;
                let total = r["total"]["grams"].as_f64().unwrap_or(0.0);
                for it in r["items"].as_array().into_iter().flatten() {
                    if total > 0.0 {
                        add(it["name"].as_str().unwrap_or_default(), it["grams"].as_f64().unwrap_or(0.0) * grams / total);
                    }
                }
            }
            None => add(name, grams),
        }
        Ok(())
    };
    let planned = rows(conn, "SELECT d.date, d.meal, d.grams, d.food_id, f.name FROM diary d JOIN foods f ON f.id = d.food_id WHERE (d.status = 'planned' OR d.planned = 1) AND d.date >= ?1 AND d.date <= ?2", (from, to))?;
    for x in &planned {
        food(x["food_id"].as_i64().unwrap_or(0), x["name"].as_str().unwrap_or_default(), x["grams"].as_f64().unwrap_or(0.0))?;
    }
    let plan_on = rows(conn, "SELECT enabled FROM plan_meta WHERE id = 1", [])?.first().is_some_and(|m| m["enabled"] == 1);
    if plan_on {
        for x in rows(conn, "SELECT * FROM plan_items WHERE date >= ?1 AND date <= ?2", (from, to))? {
            if planned.iter().any(|p| p["date"] == x["date"] && p["meal"] == x["meal"]) {
                continue;
            }
            food(x["food_id"].as_i64().unwrap_or(0), x["name"].as_str().unwrap_or_default(), x["grams"].as_f64().unwrap_or(0.0))?;
        }
    }
    // Senza «recipes» valgono quelle scelte e salvate (una ricetta cancellata si ignora).
    let wanted = match a["recipes"].as_array() {
        Some(list) => list.clone(),
        None => saved_recipes(conn)?.into_iter().filter(|x| x["id"].as_i64().is_some_and(|id| recipe(conn, id).is_ok())).collect(),
    };
    for want in &wanted {
        let r = recipe(conn, i(want, "id")?)?;
        let servings = f(want, "servings")?;
        if !(servings > 0.0 && servings <= 100.0) {
            return Err(CoreError::new("invalid_argument", "Le porzioni devono essere almeno una."));
        }
        let factor = servings / r["servings"].as_f64().unwrap_or(1.0).max(1e-9);
        for it in r["items"].as_array().into_iter().flatten() {
            food(it["food_id"].as_i64().unwrap_or(0), it["name"].as_str().unwrap_or_default(), it["grams"].as_f64().unwrap_or(0.0) * factor)?;
        }
    }
    let checked = rows(conn, "SELECT name FROM shopping_checked", [])?;
    let is_checked = |key: &str| checked.iter().any(|c| c["name"] == key);
    let computed: Vec<String> = need.keys().cloned().collect();
    let mut items: Vec<Value> = need.into_iter().map(|(key, (name, grams))| {
        json!({ "name": name, "grams": grams.round(), "checked": is_checked(&key), "department": department(&name), "manual": false })
    }).collect();
    for x in rows(conn, "SELECT * FROM shopping_extra ORDER BY name", [])? {
        let name = x["name"].as_str().unwrap_or_default();
        if !computed.contains(&name.to_lowercase()) {
            items.push(json!({ "name": name, "quantity": x["quantity"], "checked": is_checked(&name.to_lowercase()), "department": department(name), "manual": true }));
        }
    }
    items.sort_by_key(|x| (DEPARTMENTS.iter().position(|d| x["department"] == *d), x["name"].as_str().unwrap_or_default().to_lowercase()));
    Ok(json!({ "from": from, "to": to, "items": items, "recipes": wanted }))
}

fn saved_recipes(conn: &Connection) -> CoreResult<Vec<Value>> {
    Ok(pref(conn, "shopping_recipes")?.and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default())
}

const DEPARTMENTS: [&str; 7] = ["Frutta e verdura", "Carne e pesce", "Latticini e uova", "Pane e cereali", "Dispensa", "Bevande", "Altro"];

/// Il reparto dal nome, per parole intere. L'ordine conta: «olio d'oliva» è dispensa, «pane integrale» è pane.
fn department(name: &str) -> &'static str {
    const WORDS: [(usize, &str); 6] = [
        (4, "olio aceto sale zucchero miele marmellata passata pelati tonno legumi lenticchie ceci fagioli mandorle noci nocciole cioccolato spezie salsa pesto brodo"),
        (5, "acqua succo caffe te tisana vino birra bibita"),
        (2, "latte yogurt formaggio mozzarella parmigiano grana ricotta burro panna uovo uova skyr kefir"),
        (1, "pollo tacchino manzo vitello maiale carne pesce salmone merluzzo orata branzino gamberi prosciutto bresaola salame"),
        (3, "pane pasta riso orzo farro avena fiocchi farina cereali crackers fette gnocchi couscous quinoa"),
        (0, "mela mele pera pere banana banane arancia arance kiwi fragole mirtilli uva limone frutta verdura verdure insalata lattuga pomodoro pomodori zucchine zucchina carote carota patate patata cipolla cipolle spinaci broccoli peperoni melanzane"),
    ];
    let plain = crate::catalog::norm(name);
    let found = WORDS.iter().find(|(_, list)| list.split(' ').any(|w| plain.split(' ').any(|p| p == w)));
    DEPARTMENTS[found.map_or(6, |x| x.0)]
}

/// `diary.update {id, grams?, meal?, time?, status?, planned?, label?|name?, kcal?, protein?, carbs?, fat?, alcohol?}`.
/// Id positivo: voce da alimento (grammi/pasto/orario/stato). Id negativo: voce veloce o stimata, con
/// nome, quantità e valori propri. Cambiare i soli grammi di una stima nota riscalda i valori in proporzione.
/// `label`/`name` assente lascia il nome, `null` o vuoto lo cancella; `time: null` toglie l'orario.
/// `planned` resta accettato come legacy (vedi `next_status`); lo stato nuovo si dice con `status`.
fn diary_update(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let id = i(a, "id")?;
    if let Some(g) = opt_f(a, "grams") {
        check_grams(g)?;
    }
    if let Some(m) = opt_s(a, "meal") {
        check_meal(&m)?;
    }
    status_arg(a)?;
    // Orario: assente = resta, null/vuoto = si toglie, testo = il nuovo.
    let time = clearable_text(a, &["time"]);
    if id >= 0 {
        if [
            "label", "name", "kcal", "protein", "carbs", "fat", "alcohol",
        ]
        .iter()
        .any(|k| !a[*k].is_null())
        {
            return Err(CoreError::new("invalid_argument", "Nome e valori si correggono sulle voci stimate (id negativo); per un alimento cambia i grammi o sostituisci la voce."));
        }
        let old = row(
            conn,
            "SELECT * FROM diary WHERE id = ?1",
            [id],
            "voce del diario",
        )?;
        let status = next_status(a, effective_status(&old))?;
        let new_time = match &time {
            None => old["time"].as_str().map(str::to_string),
            Some(x) => x.clone(),
        };
        touched(conn.execute("UPDATE diary SET grams = COALESCE(?1, grams), meal = COALESCE(?2, meal), planned = ?3, status = ?4, time = ?5 WHERE id = ?6",
            (opt_f(a, "grams"), opt_s(a, "meal"), planned_of(status), status, &new_time, id))?, "voce del diario")?;
        return Ok(json!({ "saved": true, "id": id, "status": status }));
    }
    let qid = id.saturating_neg();
    let old = row(
        conn,
        "SELECT * FROM quick_entries WHERE id = ?1",
        [qid],
        "voce del diario",
    )?;
    let status = next_status(a, effective_status(&old))?;
    let label = match clearable_text(a, &["label", "name"]) {
        None => old["label"].as_str().map(str::to_string),
        Some(x) => x,
    };
    let new_time = match &time {
        None => old["time"].as_str().map(str::to_string),
        Some(x) => x.clone(),
    };
    let grams = opt_f(a, "grams").or_else(|| old["grams"].as_f64());
    let scale = match (opt_f(a, "grams"), old["grams"].as_f64()) {
        (Some(new), Some(old_g)) if old_g > 0.0 => new / old_g,
        _ => 1.0,
    };
    let value = |k: &str| opt_f(a, k).unwrap_or_else(|| old[k].as_f64().unwrap_or(0.0) * scale);
    let (kcal, protein, carbs, fat, alcohol) = (
        value("kcal"),
        value("protein"),
        value("carbs"),
        value("fat"),
        value("alcohol"),
    );
    if !(1.0..=10000.0).contains(&kcal)
        || [protein, carbs, fat]
            .iter()
            .any(|v| !(0.0..=1000.0).contains(v))
        || !(0.0..=500.0).contains(&alcohol)
    {
        return Err(CoreError::new(
            "invalid_argument",
            "Valori fuori intervallo: kcal 1–10.000, macro 0–1.000 g, alcol 0–500 g.",
        ));
    }
    touched(conn.execute(
        "UPDATE quick_entries SET meal = COALESCE(?1, meal), time = ?2, label = ?3, grams = ?4, kcal = ?5, protein = ?6, carbs = ?7, fat = ?8, alcohol = ?9, status = ?10 WHERE id = ?11",
        (opt_s(a, "meal"), &new_time, &label, grams, kcal, protein, carbs, fat, alcohol, status, qid))?, "voce del diario")?;
    Ok(
        json!({ "saved": true, "id": id, "quick_id": qid, "estimated": old["estimated"].as_i64() == Some(1), "grams": grams,
               "label": label, "status": status,
               "kcal": kcal, "protein": protein, "carbs": carbs, "fat": fat }),
    )
}

/// Traccia veloce. Con `id` corregge la voce che c'è: `label` assente lascia il nome com'è,
/// `label: null` o vuota lo cancella davvero (prima il nome non si poteva togliere); lo stesso vale per
/// `time`. `status` assente lascia lo stato; senza `id` la voce nasce mangiata, salvo `status`/`planned`.
fn quick_save(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let date = s(a, "date")?;
    check_date(date)?;
    let meal = s(a, "meal")?;
    check_meal(meal)?;
    let mut m = [0.0; 3];
    for (n, k) in ["protein", "carbs", "fat"].iter().enumerate() {
        m[n] = opt_f(a, k).unwrap_or(0.0);
        if !(0.0..=1000.0).contains(&m[n]) {
            return Err(CoreError::new("invalid_argument", "Ogni macro va da 0 a 1.000 g."));
        }
    }
    let alcohol = opt_f(a, "alcohol").unwrap_or(0.0);
    if !(0.0..=500.0).contains(&alcohol) {
        return Err(CoreError::new("invalid_argument", "L'alcol va da 0 a 500 g."));
    }
    let from_macros = (4.0 * m[0] + 4.0 * m[1] + 9.0 * m[2] + 7.0 * alcohol).round();
    let kcal = opt_f(a, "kcal").unwrap_or(from_macros);
    if !(1.0..=10000.0).contains(&kcal) {
        return Err(CoreError::new("invalid_argument", "Scrivi le calorie (fino a 10.000) o almeno un macro."));
    }
    if let Some(g) = opt_f(a, "grams") {
        check_grams(g)?;
    }
    let label_arg = clearable_text(a, &["label"]);
    let time_arg = clearable_text(a, &["time"]);
    let tx = conn.unchecked_transaction()?;
    let before = day(&tx, date)?["totals"]["kcal"].as_f64().unwrap_or(0.0);
    let (id, status, label) = match opt_i(a, "id") {
        Some(id) => {
            let old = row(
                &tx,
                "SELECT * FROM quick_entries WHERE id = ?1",
                [id],
                "voce veloce",
            )?;
            let status = next_status(a, effective_status(&old))?;
            let label = match &label_arg {
                None => old["label"].as_str().map(str::to_string),
                Some(x) => x.clone(),
            };
            let time = match &time_arg {
                None => old["time"].as_str().map(str::to_string),
                Some(x) => x.clone(),
            };
            touched(tx.execute("UPDATE quick_entries SET date=?1, meal=?2, time=?3, label=?4, kcal=?5, protein=?6, carbs=?7, fat=?8, alcohol=COALESCE(?10, alcohol), grams=COALESCE(?11, grams), estimated=COALESCE(?12, estimated), status=?13 WHERE id=?9",
                rusqlite::params![date, meal, &time, &label, kcal, m[0], m[1], m[2], id, opt_f(a, "alcohol"), opt_f(a, "grams"), a["estimated"].as_bool().map(|b| b as i64), status])?, "voce veloce")?;
            (id, status, label)
        }
        None => {
            let status = new_status(a)?;
            let label = label_arg.clone().flatten();
            let time = time_arg.clone().flatten();
            tx.execute("INSERT INTO quick_entries (date, meal, time, label, kcal, protein, carbs, fat, alcohol, grams, estimated, status) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12)",
                rusqlite::params![date, meal, &time, &label, kcal, m[0], m[1], m[2], alcohol, opt_f(a, "grams"), a["estimated"].as_bool().unwrap_or(false) as i64, status])?;
            (tx.last_insert_rowid(), status, label)
        }
    };
    let d = day(&tx, date)?;
    let out = json!({ "saved": !is_preview(a), "preview": is_preview(a), "id": if is_preview(a) { Value::Null } else { json!(id) }, "kcal": kcal, "macro_kcal": from_macros,
                      "label": label, "status": status,
                      "before": before, "after": d["totals"]["kcal"], "goal_kcal": d["goal"]["kcal"] });
    finish(tx, a)?;
    Ok(out)
}

/// Fotografia grezza di una giornata (solo le colonne del diario, senza quelle di sincronizzazione):
/// è ciò che la riscrittura confronta, conserva e rimette a posto. Stato e specchio `planned` sono
/// normalizzati, così una riga di un dispositivo vecchio non sembra cambiata a ogni lettura.
fn day_snapshot(conn: &Connection, date: &str) -> CoreResult<Value> {
    let mut diary = rows(conn, "SELECT id, date, meal, time, food_id, grams, planned, status FROM diary WHERE date = ?1 ORDER BY id", [date])?;
    for r in &mut diary {
        let status = effective_status(r);
        r["status"] = json!(status);
        r["planned"] = json!(planned_of(status));
    }
    let mut quick = rows(conn, "SELECT id, date, meal, time, label, kcal, protein, carbs, fat, alcohol, grams, estimated, status FROM quick_entries WHERE date = ?1 ORDER BY id", [date])?;
    for r in &mut quick {
        r["status"] = json!(effective_status(r));
    }
    Ok(json!({ "date": date, "diary": diary, "quick": quick }))
}

/// Impronta stabile di una fotografia: dice «la giornata è ancora questa» senza rimandarla intera.
/// Non è una firma di sicurezza, solo un confronto (FNV-1a sul JSON canonico delle righe ordinate).
fn snapshot_fingerprint(snap: &Value) -> String {
    let text = snap.to_string();
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for b in text.bytes() {
        hash ^= b as u64;
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    format!("{hash:016x}")
}

/// Le voci di una fotografia in forma leggibile (id con segno, come in `diary.day`), per la differenza.
fn snapshot_entries(conn: &Connection, snap: &Value) -> CoreResult<Vec<Value>> {
    let mut out = Vec::new();
    for r in snap["diary"].as_array().into_iter().flatten() {
        let name = rows(
            conn,
            "SELECT name FROM foods WHERE id = ?1",
            [r["food_id"].as_i64().unwrap_or(0)],
        )?
        .first()
        .map(|f| f["name"].clone())
        .unwrap_or(Value::Null);
        out.push(json!({ "id": r["id"], "kind": "food", "name": name, "food_id": r["food_id"], "meal": r["meal"],
                         "time": r["time"], "grams": r["grams"], "status": r["status"] }));
    }
    for r in snap["quick"].as_array().into_iter().flatten() {
        out.push(json!({ "id": -r["id"].as_i64().unwrap_or(0), "kind": "quick", "name": r["label"], "label": r["label"],
                         "meal": r["meal"], "time": r["time"], "grams": r["grams"], "kcal": r["kcal"],
                         "protein": r["protein"], "carbs": r["carbs"], "fat": r["fat"], "alcohol": r["alcohol"],
                         "estimated": r["estimated"].as_i64() == Some(1), "status": r["status"] }));
    }
    Ok(out)
}

/// Che cosa cambia fra due fotografie: voci aggiunte, tolte e cambiate campo per campo.
fn snapshot_diff(conn: &Connection, before: &Value, after: &Value) -> CoreResult<Value> {
    let b = snapshot_entries(conn, before)?;
    let a = snapshot_entries(conn, after)?;
    fn find(list: &[Value], id: i64) -> Option<&Value> {
        list.iter().find(|x| x["id"].as_i64() == Some(id))
    }
    let (mut added, mut removed, mut changed, mut unchanged) =
        (Vec::new(), Vec::new(), Vec::new(), 0);
    for x in &a {
        match find(&b, x["id"].as_i64().unwrap_or(0)) {
            None => added.push(x.clone()),
            Some(old) if old != x => {
                let mut fields = serde_json::Map::new();
                for (k, v) in x.as_object().into_iter().flatten() {
                    if old[k] != *v {
                        fields.insert(k.clone(), json!({ "from": old[k], "to": v }));
                    }
                }
                changed.push(
                    json!({ "id": x["id"], "name": x["name"], "fields": Value::Object(fields) }),
                );
            }
            Some(_) => unchanged += 1,
        }
    }
    for x in &b {
        if find(&a, x["id"].as_i64().unwrap_or(0)).is_none() {
            removed.push(x.clone());
        }
    }
    Ok(json!({ "added": added, "removed": removed, "changed": changed, "unchanged": unchanged }))
}

/// I numeri che contano di una giornata, per l'anteprima di una riscrittura o di un annullamento.
fn day_numbers(conn: &Connection, date: &str) -> CoreResult<Value> {
    let d = day(conn, date)?;
    Ok(
        json!({ "totals": d["totals"], "planned_kcal": d["planned_kcal"], "status_totals": d["status_totals"] }),
    )
}

/// `diary.rewrite_day {date, entries, preview?, base_fingerprint?}`: la giornata diventa esattamente
/// `entries`, in una sola transazione (tutto o niente, anche in anteprima: si applica e si annulla).
/// - voce con `id` (negativo = veloce): resta, con le correzioni indicate (pasto, orario, grammi, stato;
///   per le veloci anche nome e valori; `label: null` cancella il nome, `time: null` l'orario);
/// - voce senza `id` con `food_id`: nuova voce da alimento; senza `food_id`: nuova voce veloce
///   (`label`, `kcal`/macro come in `diary.quick_save`);
/// - le voci di quel giorno assenti da `entries` vengono tolte.
/// Per scrivere (`preview: false`) serve la `base_fingerprint` restituita dall'anteprima: se la giornata
/// è cambiata nel frattempo la scrittura si ferma con errore `changed` invece di sovrascrivere alla cieca.
/// La fotografia di prima resta in `diary_rewrites`: `diary.rewrite_undo` la rimette a posto.
fn rewrite_day(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let date = s(a, "date")?;
    check_date(date)?;
    let entries = a["entries"]
        .as_array()
        .ok_or_else(|| CoreError::arg("entries"))?;
    if entries.len() > 200 {
        return Err(CoreError::new(
            "invalid_argument",
            "Una giornata riscritta ha al massimo 200 voci.",
        ));
    }
    let before = day_snapshot(conn, date)?;
    let base = snapshot_fingerprint(&before);
    if !is_preview(a) {
        match a["base_fingerprint"].as_str() {
            None => return Err(CoreError::new("invalid_argument", "Prima l'anteprima: per scrivere serve la base_fingerprint che restituisce.")),
            Some(x) if x != base => return Err(CoreError::new("changed", "La giornata è cambiata dopo l'anteprima: rifai l'anteprima e conferma la nuova differenza.")),
            _ => {}
        }
    }
    let numbers_before = day_numbers(conn, date)?;
    let tx = conn.unchecked_transaction()?;
    let mut kept: Vec<i64> = Vec::new();
    for e in entries {
        if !e.is_object() {
            return Err(CoreError::arg("entries"));
        }
        if let Some(m) = opt_s(e, "meal") {
            check_meal(&m)?;
        }
        if let Some(g) = opt_f(e, "grams") {
            check_grams(g)?;
        }
        status_arg(e)?;
        match opt_i(e, "id") {
            Some(id) if id > 0 => {
                if kept.contains(&id) {
                    return Err(CoreError::new(
                        "invalid_argument",
                        format!("Voce {id} ripetuta nella riscrittura."),
                    ));
                }
                let old = before["diary"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .find(|r| r["id"].as_i64() == Some(id))
                    .ok_or_else(|| {
                        CoreError::new(
                            "invalid_argument",
                            format!("La voce {id} non è in questa giornata."),
                        )
                    })?;
                if [
                    "label", "name", "kcal", "protein", "carbs", "fat", "alcohol",
                ]
                .iter()
                .any(|k| !e[*k].is_null())
                {
                    return Err(CoreError::new("invalid_argument", "Nome e valori stanno sulle voci veloci; per un alimento cambia grammi, pasto, orario o stato."));
                }
                if let Some(food_id) = opt_i(e, "food_id") {
                    row(
                        &tx,
                        "SELECT id FROM foods WHERE id = ?1",
                        [food_id],
                        "alimento",
                    )?;
                }
                let status = next_status(e, old["status"].as_str().unwrap_or("eaten"))?;
                let time = match clearable_text(e, &["time"]) {
                    None => old["time"].as_str().map(str::to_string),
                    Some(x) => x,
                };
                tx.execute("UPDATE diary SET meal = COALESCE(?1, meal), time = ?2, food_id = COALESCE(?3, food_id), grams = COALESCE(?4, grams), planned = ?5, status = ?6 WHERE id = ?7 AND date = ?8",
                    (opt_s(e, "meal"), &time, opt_i(e, "food_id"), opt_f(e, "grams"), planned_of(status), status, id, date))?;
                kept.push(id);
            }
            Some(id) if id < 0 => {
                if kept.contains(&id) {
                    return Err(CoreError::new(
                        "invalid_argument",
                        format!("Voce {id} ripetuta nella riscrittura."),
                    ));
                }
                let qid = id.saturating_neg();
                let old = before["quick"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .find(|r| r["id"].as_i64() == Some(qid))
                    .ok_or_else(|| {
                        CoreError::new(
                            "invalid_argument",
                            format!("La voce {id} non è in questa giornata."),
                        )
                    })?;
                if !e["food_id"].is_null() {
                    return Err(CoreError::new("invalid_argument", "Una voce veloce non ha un alimento: toglila e aggiungi la voce da alimento."));
                }
                let status = next_status(e, old["status"].as_str().unwrap_or("eaten"))?;
                let label = match clearable_text(e, &["label", "name"]) {
                    None => old["label"].as_str().map(str::to_string),
                    Some(x) => x,
                };
                let time = match clearable_text(e, &["time"]) {
                    None => old["time"].as_str().map(str::to_string),
                    Some(x) => x,
                };
                // Come in diary.update: i soli grammi nuovi riscalano i valori di una stima nota.
                let scale = match (opt_f(e, "grams"), old["grams"].as_f64()) {
                    (Some(new), Some(old_g)) if old_g > 0.0 => new / old_g,
                    _ => 1.0,
                };
                let value =
                    |k: &str| opt_f(e, k).unwrap_or_else(|| old[k].as_f64().unwrap_or(0.0) * scale);
                let (kcal, protein, carbs, fat, alcohol) = (
                    value("kcal"),
                    value("protein"),
                    value("carbs"),
                    value("fat"),
                    value("alcohol"),
                );
                if !(1.0..=10000.0).contains(&kcal)
                    || [protein, carbs, fat]
                        .iter()
                        .any(|v| !(0.0..=1000.0).contains(v))
                    || !(0.0..=500.0).contains(&alcohol)
                {
                    return Err(CoreError::new(
                        "invalid_argument",
                        "Valori fuori intervallo: kcal 1–10.000, macro 0–1.000 g, alcol 0–500 g.",
                    ));
                }
                tx.execute("UPDATE quick_entries SET meal = COALESCE(?1, meal), time = ?2, label = ?3, grams = COALESCE(?4, grams), kcal = ?5, protein = ?6, carbs = ?7, fat = ?8, alcohol = ?9, estimated = COALESCE(?10, estimated), status = ?11 WHERE id = ?12 AND date = ?13",
                    rusqlite::params![opt_s(e, "meal"), &time, &label, opt_f(e, "grams"), kcal, protein, carbs, fat, alcohol,
                     e["estimated"].as_bool().map(|b| b as i64), status, qid, date])?;
                kept.push(id);
            }
            Some(_) => {
                return Err(CoreError::new(
                    "invalid_argument",
                    "Id 0 non è una voce del diario.",
                ))
            }
            None => {
                let meal = s(e, "meal")?;
                let status = new_status(e)?;
                let time = clearable_text(e, &["time"]).flatten();
                if let Some(food_id) = opt_i(e, "food_id") {
                    row(
                        &tx,
                        "SELECT id FROM foods WHERE id = ?1",
                        [food_id],
                        "alimento",
                    )?;
                    tx.execute("INSERT INTO diary (date, meal, time, food_id, grams, planned, status) VALUES (?1,?2,?3,?4,?5,?6,?7)",
                        (date, meal, &time, food_id, f(e, "grams")?, planned_of(status), status))?;
                } else {
                    let mut m = [0.0; 3];
                    for (n, k) in ["protein", "carbs", "fat"].iter().enumerate() {
                        m[n] = opt_f(e, k).unwrap_or(0.0);
                        if !(0.0..=1000.0).contains(&m[n]) {
                            return Err(CoreError::new(
                                "invalid_argument",
                                "Ogni macro va da 0 a 1.000 g.",
                            ));
                        }
                    }
                    let alcohol = opt_f(e, "alcohol").unwrap_or(0.0);
                    if !(0.0..=500.0).contains(&alcohol) {
                        return Err(CoreError::new(
                            "invalid_argument",
                            "L'alcol va da 0 a 500 g.",
                        ));
                    }
                    let kcal = opt_f(e, "kcal").unwrap_or_else(|| {
                        (4.0 * m[0] + 4.0 * m[1] + 9.0 * m[2] + 7.0 * alcohol).round()
                    });
                    if !(1.0..=10000.0).contains(&kcal) {
                        return Err(CoreError::new(
                            "invalid_argument",
                            "Scrivi le calorie (fino a 10.000) o almeno un macro.",
                        ));
                    }
                    let label = clearable_text(e, &["label", "name"]).flatten();
                    tx.execute("INSERT INTO quick_entries (date, meal, time, label, kcal, protein, carbs, fat, alcohol, grams, estimated, status) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12)",
                        rusqlite::params![date, meal, &time, &label, kcal, m[0], m[1], m[2], alcohol, opt_f(e, "grams"),
                         e["estimated"].as_bool().unwrap_or(false) as i64, status])?;
                }
            }
        }
    }
    // Ciò che non è stato nominato sparisce: è il senso di riscrivere la giornata intera.
    for r in before["diary"].as_array().into_iter().flatten() {
        let id = r["id"].as_i64().unwrap_or(0);
        if !kept.contains(&id) {
            tx.execute("DELETE FROM diary WHERE id = ?1 AND date = ?2", (id, date))?;
        }
    }
    for r in before["quick"].as_array().into_iter().flatten() {
        let id = -r["id"].as_i64().unwrap_or(0);
        if !kept.contains(&id) {
            tx.execute(
                "DELETE FROM quick_entries WHERE id = ?1 AND date = ?2",
                (r["id"].as_i64().unwrap_or(0), date),
            )?;
        }
    }
    let after = day_snapshot(&tx, date)?;
    let diff = snapshot_diff(&tx, &before, &after)?;
    let numbers_after = day_numbers(&tx, date)?;
    let mut out = json!({ "date": date, "preview": is_preview(a), "saved": !is_preview(a),
                          "base_fingerprint": base, "fingerprint": snapshot_fingerprint(&after),
                          "diff": diff, "before": numbers_before, "after": numbers_after, "rewrite_id": Value::Null });
    if is_preview(a) {
        tx.rollback()?;
    } else {
        tx.execute(
            "INSERT INTO diary_rewrites (date, before, after) VALUES (?1, ?2, ?3)",
            (date, before.to_string(), after.to_string()),
        )?;
        out["rewrite_id"] = json!(tx.last_insert_rowid());
        tx.commit()?;
    }
    Ok(out)
}

/// `plan.log` toglierebbe dal diario voci previste che il piano non rimette uguali.
pub fn plan_log_removes(conn: &Connection, a: &Value) -> CoreResult<bool> {
    Ok(conn.query_row(
        // Si contano anche le voci uguali: due previste e una sola nel piano, una sparisce. Se è già mangiata, il piano non la rimette.
        "SELECT EXISTS(SELECT 1 FROM diary d WHERE d.date = ?1 AND (?2 IS NULL OR d.meal = ?2) AND (d.status = 'planned' OR d.planned = 1)
           AND EXISTS(SELECT 1 FROM plan_items p WHERE p.date = d.date AND COALESCE(p.meal, 'Cena') = d.meal AND p.food_id IS NOT NULL)
           AND (SELECT COUNT(*) FROM diary x WHERE x.date = d.date AND x.meal = d.meal AND x.food_id = d.food_id AND x.grams = d.grams AND (x.status = 'planned' OR x.planned = 1))
             > CASE WHEN EXISTS(SELECT 1 FROM diary x WHERE x.date = d.date AND x.meal = d.meal AND x.food_id = d.food_id AND x.grams = d.grams AND x.status = 'eaten' AND x.planned = 0) THEN 0
               ELSE (SELECT COUNT(*) FROM plan_items p WHERE p.date = d.date AND COALESCE(p.meal, 'Cena') = d.meal AND p.food_id = d.food_id AND p.grams = d.grams) END)",
        (a["date"].as_str(), a["meal"].as_str()),
        |r| r.get(0),
    )?)
}

/// `diary.rewrite_undo {rewrite_id, preview?, force?}`: rimette la giornata com'era prima della
/// riscrittura, in una sola transazione. Senza `force` si ferma (errore `changed`) se nel frattempo la
/// giornata è stata toccata: annullare non deve cancellare correzioni più nuove. Gli id originali si
/// rimettono se sono liberi; se un id è stato riusato la voce torna con un id nuovo e `remapped` lo dice.
fn rewrite_undo(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let id = i(a, "rewrite_id")?;
    let rw = row(
        conn,
        "SELECT * FROM diary_rewrites WHERE id = ?1",
        [id],
        "riscrittura",
    )?;
    if rw["undone"].as_i64() == Some(1) {
        return Err(CoreError::new(
            "invalid_state",
            "Questa riscrittura è già stata annullata.",
        ));
    }
    let date = rw["date"].as_str().unwrap_or_default().to_string();
    let before: Value = serde_json::from_str(rw["before"].as_str().unwrap_or("{}"))?;
    let after: Value = serde_json::from_str(rw["after"].as_str().unwrap_or("{}"))?;
    let current = day_snapshot(conn, &date)?;
    let untouched = snapshot_fingerprint(&current) == snapshot_fingerprint(&after);
    if !untouched && a["force"].as_bool() != Some(true) && !is_preview(a) {
        return Err(CoreError::new("changed", "La giornata è cambiata dopo la riscrittura: l'anteprima mostra che cosa tornerebbe indietro, `force: true` lo fa comunque."));
    }
    let numbers_before = day_numbers(conn, &date)?;
    let tx = conn.unchecked_transaction()?;
    tx.execute("DELETE FROM diary WHERE date = ?1", [&date])?;
    tx.execute("DELETE FROM quick_entries WHERE date = ?1", [&date])?;
    let mut remapped = Vec::new();
    for r in before["diary"].as_array().into_iter().flatten() {
        let old_id = r["id"].as_i64().unwrap_or(0);
        let free: i64 =
            tx.query_row("SELECT COUNT(*) FROM diary WHERE id = ?1", [old_id], |x| {
                x.get(0)
            })?;
        if free == 0 {
            tx.execute("INSERT INTO diary (id, date, meal, time, food_id, grams, planned, status) VALUES (?1,?2,?3,?4,?5,?6,?7,?8)",
                (old_id, &date, r["meal"].as_str(), r["time"].as_str(), r["food_id"].as_i64(), r["grams"].as_f64(),
                 r["planned"].as_i64().unwrap_or(0), r["status"].as_str().unwrap_or("eaten")))?;
        } else {
            tx.execute("INSERT INTO diary (date, meal, time, food_id, grams, planned, status) VALUES (?1,?2,?3,?4,?5,?6,?7)",
                (&date, r["meal"].as_str(), r["time"].as_str(), r["food_id"].as_i64(), r["grams"].as_f64(),
                 r["planned"].as_i64().unwrap_or(0), r["status"].as_str().unwrap_or("eaten")))?;
            remapped.push(json!({ "from": old_id, "to": tx.last_insert_rowid() }));
        }
    }
    for r in before["quick"].as_array().into_iter().flatten() {
        let old_id = r["id"].as_i64().unwrap_or(0);
        let free: i64 = tx.query_row(
            "SELECT COUNT(*) FROM quick_entries WHERE id = ?1",
            [old_id],
            |x| x.get(0),
        )?;
        let vals = (
            &date,
            r["meal"].as_str(),
            r["time"].as_str(),
            r["label"].as_str(),
            r["kcal"].as_f64(),
            r["protein"].as_f64(),
            r["carbs"].as_f64(),
            r["fat"].as_f64(),
            r["alcohol"].as_f64(),
            r["grams"].as_f64(),
            r["estimated"].as_i64().unwrap_or(0),
            r["status"].as_str().unwrap_or("eaten"),
        );
        if free == 0 {
            tx.execute("INSERT INTO quick_entries (id, date, meal, time, label, kcal, protein, carbs, fat, alcohol, grams, estimated, status) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13)",
                rusqlite::params![old_id, vals.0, vals.1, vals.2, vals.3, vals.4, vals.5, vals.6, vals.7, vals.8, vals.9, vals.10, vals.11])?;
        } else {
            tx.execute("INSERT INTO quick_entries (date, meal, time, label, kcal, protein, carbs, fat, alcohol, grams, estimated, status) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12)", vals)?;
            remapped.push(json!({ "from": -old_id, "to": -tx.last_insert_rowid() }));
        }
    }
    let restored = day_snapshot(&tx, &date)?;
    let diff = snapshot_diff(&tx, &current, &restored)?;
    let numbers_after = day_numbers(&tx, &date)?;
    let out = json!({ "date": date, "rewrite_id": id, "preview": is_preview(a), "undone": !is_preview(a),
                      "untouched": untouched, "remapped": remapped, "diff": diff,
                      "before": numbers_before, "after": numbers_after });
    if is_preview(a) {
        tx.rollback()?;
    } else {
        tx.execute("UPDATE diary_rewrites SET undone = 1 WHERE id = ?1", [id])?;
        tx.commit()?;
    }
    Ok(out)
}

/// `diary.rewrite_list {date?, limit?}`: le riscritture che si possono ancora annullare (e quelle già
/// annullate, marcate), dalla più recente.
fn rewrite_list(conn: &Connection, a: &Value) -> CoreResult<Value> {
    if let Some(d) = opt_s(a, "date") {
        check_date(&d)?;
    }
    let limit = opt_i(a, "limit").unwrap_or(20).clamp(1, 100);
    let list = rows(conn, "SELECT id, date, undone FROM diary_rewrites WHERE (?1 IS NULL OR date = ?1) ORDER BY id DESC LIMIT ?2",
        (opt_s(a, "date"), limit))?;
    Ok(json!(list.iter().map(|r| json!({ "id": r["id"], "date": r["date"], "undone": r["undone"].as_i64() == Some(1) })).collect::<Vec<_>>()))
}

fn preview(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let date = s(a, "date")?;
    let d = day(conn, date)?;
    let (mut k, mut p, mut c, mut fa) = (0.0, 0.0, 0.0, 0.0);
    for it in a["items"].as_array().into_iter().flatten() {
        let food = row(conn, "SELECT * FROM foods WHERE id = ?1", [i(it, "food_id")?], "alimento")?;
        let g = f(it, "grams")?;
        k += calc::per_quantity(food["kcal"].as_f64().unwrap_or(0.0), g).round();
        p += calc::per_quantity(food["protein"].as_f64().unwrap_or(0.0), g);
        c += calc::per_quantity(food["carbs"].as_f64().unwrap_or(0.0), g);
        fa += calc::per_quantity(food["fat"].as_f64().unwrap_or(0.0), g);
    }
    let mut before = d["totals"]["kcal"].as_f64().unwrap_or(0.0);
    if let Some(ex) = opt_i(a, "exclude_id") {
        for m in d["meals"].as_array().into_iter().flatten() {
            for it in m["items"].as_array().into_iter().flatten() {
                if it["id"].as_i64() == Some(ex) && it["status"] == "eaten" {
                    before -= it["kcal"].as_f64().unwrap_or(0.0);
                }
            }
        }
    }
    let goal = d["goal"]["kcal"].as_f64();
    let frac = |x: f64| goal.map(|g| (x / g).clamp(0.0, 1.0));
    Ok(json!({ "added": { "kcal": k, "protein": r1(p), "carbs": r1(c), "fat": r1(fa) }, "before": before, "after": before + k, "goal_kcal": goal,
               "goal": d["goal"], "before_fraction": frac(before), "after_fraction": frac(before + k), "over": goal.map(|g| before + k > g).unwrap_or(false) }))
}

fn recipe(conn: &Connection, id: i64) -> CoreResult<Value> {
    let mut r = row(conn, "SELECT * FROM recipes WHERE id = ?1", [id], "ricetta")?;
    let items = rows(conn, "SELECT ri.*, f.name, f.kcal AS kcal100, f.protein AS p100, f.carbs AS c100, f.fat AS f100 FROM recipe_items ri JOIN foods f ON f.id = ri.food_id WHERE ri.recipe_id = ?1 ORDER BY ri.id", [id])?;
    fill_recipe(&mut r, items);
    Ok(r)
}

/// Valori di una ricetta non ancora salvata: { servings, items: [{ food_id, grams }] } → come recipes.get, senza scrivere.
fn recipe_preview(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let servings = f(a, "servings")?;
    if !(servings > 0.0 && servings <= 100.0) {
        return Err(CoreError::new("invalid_argument", "Le porzioni devono essere almeno una."));
    }
    let mut items = Vec::new();
    for it in a["items"].as_array().ok_or_else(|| CoreError::arg("items"))? {
        let mut x = row(conn, "SELECT id AS food_id, name, kcal AS kcal100, protein AS p100, carbs AS c100, fat AS f100 FROM foods WHERE id = ?1", [i(it, "food_id")?], "alimento")?;
        x["grams"] = json!(f(it, "grams")?);
        items.push(x);
    }
    let mut r = json!({ "servings": servings });
    fill_recipe(&mut r, items);
    Ok(r)
}

fn fill_recipe(r: &mut Value, items: Vec<Value>) {
    let items: Vec<Value> = items.into_iter().map(|mut x| {
        let g = x["grams"].as_f64().unwrap_or(0.0);
        x["kcal"] = json!(calc::per_quantity(x["kcal100"].as_f64().unwrap_or(0.0), g).round());
        x["protein"] = json!(calc::per_quantity(x["p100"].as_f64().unwrap_or(0.0), g));
        x["carbs"] = json!(calc::per_quantity(x["c100"].as_f64().unwrap_or(0.0), g));
        x["fat"] = json!(calc::per_quantity(x["f100"].as_f64().unwrap_or(0.0), g));
        x
    }).collect();
    // «+ 0.0»: la somma di nessun ingrediente è -0.0 e a schermo diventa «-0 kcal».
    let tot = |k: &str| items.iter().map(|x| x[k].as_f64().unwrap_or(0.0)).sum::<f64>() + 0.0;
    let servings = r["servings"].as_f64().unwrap_or(1.0).max(1e-9);
    let grams: f64 = items.iter().map(|x| x["grams"].as_f64().unwrap_or(0.0)).sum::<f64>() + 0.0;
    r["total"] = json!({ "grams": grams, "kcal": tot("kcal"), "protein": tot("protein"), "carbs": tot("carbs"), "fat": tot("fat") });
    r["per_serving"] = json!({ "grams": grams / servings, "kcal": (tot("kcal") / servings).round(), "protein": tot("protein") / servings, "carbs": tot("carbs") / servings, "fat": tot("fat") / servings });
    r["items"] = json!(items);
}

fn save_recipe(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let name = s(a, "name")?.trim().to_string();
    if name.is_empty() {
        return Err(CoreError::new("invalid_argument", "Scrivi il nome della ricetta."));
    }
    let servings = f(a, "servings")?;
    if !(servings > 0.0 && servings <= 100.0) {
        return Err(CoreError::new("invalid_argument", "Le porzioni devono essere almeno una."));
    }
    let list = a["items"].as_array().ok_or_else(|| CoreError::arg("items"))?;
    if list.is_empty() {
        return Err(CoreError::new("invalid_argument", "Aggiungi almeno un ingrediente."));
    }
    let tx = conn.unchecked_transaction()?;
    let id = if let Some(id) = opt_i(a, "id") {
        touched(tx.execute("UPDATE recipes SET name=?1, servings=?2 WHERE id=?3", (&name, servings, id))?, "ricetta")?;
        tx.execute("DELETE FROM recipe_items WHERE recipe_id = ?1", [id])?;
        id
    } else {
        tx.execute("INSERT INTO recipes (name, servings) VALUES (?1, ?2)", (&name, servings))?;
        tx.last_insert_rowid()
    };
    for it in list {
        check_grams(f(it, "grams")?)?;
        tx.execute("INSERT INTO recipe_items (recipe_id, food_id, grams) VALUES (?1,?2,?3)", (id, i(it, "food_id")?, f(it, "grams")?))?;
    }
    tx.commit()?;
    // Alimento collegato: valori per 100 g della ricetta, porzione = una porzione. Si aggiorna se esiste già.
    let r = recipe(conn, id)?;
    let g = r["total"]["grams"].as_f64().unwrap_or(0.0).max(1e-9);
    let per100 = |k: &str| r["total"][k].as_f64().unwrap_or(0.0) * 100.0 / g;
    let exists: i64 = conn.query_row("SELECT COUNT(*) FROM foods WHERE recipe_id = ?1", [id], |x| x.get(0))?;
    if exists == 0 {
        conn.execute("INSERT INTO foods (name, kcal, protein, carbs, fat, portion_g, portion_name, source, custom, recipe_id) VALUES (?1,?2,?3,?4,?5,?6,'porzione','Ricetta',1,?7)",
            (&name, per100("kcal"), per100("protein"), per100("carbs"), per100("fat"), r["per_serving"]["grams"].as_f64(), id))?;
    } else {
        conn.execute("UPDATE foods SET name=?1, kcal=?2, protein=?3, carbs=?4, fat=?5, portion_g=?6 WHERE recipe_id=?7",
            (&name, per100("kcal"), per100("protein"), per100("carbs"), per100("fat"), r["per_serving"]["grams"].as_f64(), id))?;
    }
    Ok(json!({ "id": id }))
}

fn saved_meal(conn: &Connection, m: &Value) -> CoreResult<Value> {
    let raw: Vec<Value> = serde_json::from_str(m["items"].as_str().unwrap_or("[]")).unwrap_or_default();
    let mut items = Vec::new();
    let (mut kcal, mut names) = (0.0, Vec::new());
    for it in raw {
        let Some(food) = rows(conn, "SELECT * FROM foods WHERE id = ?1", [it["food_id"].as_i64().unwrap_or(0)])?.into_iter().next() else { continue };
        let g = it["grams"].as_f64().unwrap_or(0.0);
        let k = calc::per_quantity(food["kcal"].as_f64().unwrap_or(0.0), g).round();
        kcal += k;
        names.push(food["name"].clone());
        items.push(json!({ "food_id": food["id"], "name": food["name"], "grams": g, "kcal": k }));
    }
    Ok(json!({ "id": m["id"], "name": m["name"], "items": items, "names": names, "kcal": kcal }))
}

/// Macro che danno quelle calorie: proteine 1,6 g per kg di peso, grassi 30 %, il resto carboidrati (4, 9 e 4 kcal per grammo).
fn suggested_macros(kcal: f64, kg: f64) -> Value {
    let protein = (1.6 * kg).min(kcal * 0.35 / 4.0).round();
    let fat = (kcal * 0.3 / 9.0).round();
    json!({ "protein": protein, "fat": fat, "carbs": ((kcal - protein * 4.0 - fat * 9.0) / 4.0).max(0.0).round() })
}

fn energy(conn: &Connection, date: &str, weight: Option<f64>) -> CoreResult<Value> {
    let p = rows(conn, "SELECT * FROM profile WHERE id = 1", [])?.into_iter().next();
    let w: Option<f64> = weight.or_else(|| conn.query_row("SELECT CASE WHEN unit = 'lb' THEN value * 0.45359237 ELSE value END FROM body_metrics WHERE kind = 'weight' AND date <= ?1 ORDER BY date DESC, id DESC LIMIT 1", [date], |r| r.get(0)).ok());
    let (Some(p), Some(w)) = (p, w) else { return Ok(Value::Null) };
    let (Some(h), Some(by)) = (p["height_cm"].as_f64(), p["birth_year"].as_i64()) else { return Ok(Value::Null) };
    let year = i64::from(chrono::Datelike::year(&check_date(date)?));
    let b = calc::bmr(w, h, year - by, p["sex"] == "M");
    let t = calc::tdee(b, p["activity"].as_f64().unwrap_or(1.4));
    let delta = calc::daily_delta_for_weekly_change(p["weekly_change_kg"].as_f64().unwrap_or(0.0));
    Ok(json!({ "weight_kg": w, "bmr": b.round(), "tdee": t.round(), "delta_kcal": delta.round(), "target_kcal": (t + delta).round(),
        "target_macros": suggested_macros((t + delta).round(), w) }))
}

/// Giorni considerati e minimi per dare una cifra.
const WINDOW_DAYS: i64 = 28;
const MIN_LOGGED: usize = 6;
const MIN_WEIGHINGS: usize = 4;
const MIN_SPAN_DAYS: f64 = 14.0;

/// Dispendio = media mangiata − (variazione di peso al giorno × 7.700 kcal).
/// La variazione è la pendenza della retta (minimi quadrati) sulle pesate; la fascia è circa il 95 % e tiene conto di
/// quanto variano i giorni mangiati e di quanto le pesate si scostano dalla retta. Non vede i pasti non registrati.
/// Il giorno `end` è in corso e resta fuori dalla media.
pub(crate) fn adaptive(conn: &Connection, end: chrono::NaiveDate) -> CoreResult<Value> {
    let start = end - chrono::Duration::days(WINDOW_DAYS);
    let eaten = crate::nutrition_b::totals_between(conn, &start.to_string(), &(end - chrono::Duration::days(1)).to_string())?;
    let intake: Vec<f64> = eaten.values().map(|v| v[0]).filter(|k| *k > 0.0).collect();
    let points: Vec<(f64, f64)> = rows(conn, "SELECT date, CASE WHEN unit = 'lb' THEN value * 0.45359237 ELSE value END AS value FROM body_metrics WHERE kind = 'weight' AND date >= ?1 AND date <= ?2 ORDER BY date, id", (start.to_string(), end.to_string()))?
        .iter()
        .filter_map(|r| Some(((check_date(r["date"].as_str()?).ok()? - start).num_days() as f64, r["value"].as_f64()?)))
        .collect();
    let span = points.last().map_or(0.0, |p| p.0) - points.first().map_or(0.0, |p| p.0);
    let mut out = json!({ "enough": false, "window_days": WINDOW_DAYS, "logged_days": intake.len(), "weighings": points.len(),
                          "need_logged_days": MIN_LOGGED, "need_weighings": MIN_WEIGHINGS, "need_span_days": MIN_SPAN_DAYS });
    if intake.len() < MIN_LOGGED || points.len() < MIN_WEIGHINGS || span < MIN_SPAN_DAYS {
        return Ok(out);
    }
    let mean = |v: &mut dyn Iterator<Item = f64>, n: usize| v.sum::<f64>() / n as f64;
    let n = points.len();
    let (mx, my) = (mean(&mut points.iter().map(|p| p.0), n), mean(&mut points.iter().map(|p| p.1), n));
    let sxx: f64 = points.iter().map(|p| (p.0 - mx).powi(2)).sum();
    let slope = points.iter().map(|p| (p.0 - mx) * (p.1 - my)).sum::<f64>() / sxx;
    let residual: f64 = points.iter().map(|p| (p.1 - my - slope * (p.0 - mx)).powi(2)).sum();
    let se_slope = (residual / (n - 2) as f64 / sxx).sqrt();
    let avg = mean(&mut intake.iter().copied(), intake.len());
    let var = intake.iter().map(|x| (x - avg).powi(2)).sum::<f64>() / (intake.len() - 1) as f64;
    let expenditure = avg - slope * 7700.0;
    let half = 1.96 * ((7700.0 * se_slope).powi(2) + var / intake.len() as f64).sqrt();
    out["enough"] = json!(true);
    out["average_kcal"] = json!(avg.round());
    out["weekly_change_kg"] = json!((slope * 7.0 * 100.0).round() / 100.0);
    out["from_weight_kcal"] = json!((-slope * 7700.0).round());
    out["expenditure_kcal"] = json!(expenditure.round());
    // L'obiettivo che ne viene: il dispendio misurato più la variazione di peso scelta nel profilo (0 se non c'è).
    let wanted: f64 = conn.query_row("SELECT weekly_change_kg FROM profile WHERE id = 1", [], |r| r.get::<_, Option<f64>>(0)).ok().flatten().unwrap_or(0.0);
    out["target_kcal"] = json!((expenditure + calc::daily_delta_for_weekly_change(wanted)).round());
    out["low_kcal"] = json!((expenditure - half).round());
    out["high_kcal"] = json!((expenditure + half).round());
    Ok(out)
}

/// Peso di fondo, giorno per giorno nelle ultime 12 settimane: media mobile esponenziale (un decimo del nuovo valore
/// al giorno), con i giorni senza pesata riempiti in linea retta. `weight` è la pesata di quel giorno, se c'è.
pub(crate) fn weight_trend(conn: &Connection, end: chrono::NaiveDate) -> CoreResult<Vec<Value>> {
    let start = end - chrono::Duration::days(83);
    let weighings: Vec<(chrono::NaiveDate, f64)> = rows(conn, "SELECT date, CASE WHEN unit = 'lb' THEN value * 0.45359237 ELSE value END AS value FROM body_metrics WHERE kind = 'weight' AND date <= ?1 ORDER BY date, id", [end.to_string()])?
        .iter()
        .filter_map(|r| Some((check_date(r["date"].as_str()?).ok()?, r["value"].as_f64()?)))
        .collect();
    let mut by_day: std::collections::BTreeMap<chrono::NaiveDate, f64> = Default::default();
    for (d, w) in weighings {
        by_day.insert(d, w);
    }
    let known: Vec<(chrono::NaiveDate, f64)> = by_day.into_iter().collect();
    let (Some(first), Some(last)) = (known.first().copied(), known.last().copied()) else { return Ok(Vec::new()) };
    let (mut day, mut trend, mut next, mut out) = (first.0, first.1, 0, Vec::new());
    while day <= last.0 {
        while known[next].0 < day {
            next += 1;
        }
        let measured = (known[next].0 == day).then_some(known[next].1);
        let filled = measured.unwrap_or_else(|| {
            let (a, b) = (known[next - 1], known[next]);
            a.1 + (b.1 - a.1) * (day - a.0).num_days() as f64 / (b.0 - a.0).num_days() as f64
        });
        trend += 0.1 * (filled - trend);
        if day >= start {
            out.push(json!({ "date": day.to_string(), "weight": measured, "trend": (trend * 100.0).round() / 100.0 }));
        }
        day = day.succ_opt().ok_or_else(|| CoreError::arg("date"))?;
    }
    Ok(out)
}

pub(crate) fn habits(conn: &Connection, date: &str) -> CoreResult<Value> {
    let end = check_date(date)?;
    let has = |sql: &str, d: &str| -> CoreResult<bool> { Ok(conn.query_row(sql, [d], |r| r.get::<_, i64>(0))? > 0) };
    let mut days = Vec::new();
    for k in (0..30).rev() {
        let d = (end - chrono::Duration::days(k)).to_string();
        let logged = has("SELECT (SELECT COUNT(*) FROM diary WHERE date = ?1 AND status = 'eaten' AND planned = 0) + (SELECT COUNT(*) FROM quick_entries WHERE date = ?1 AND status = 'eaten')", &d)?;
        let weighed = has(
            "SELECT COUNT(*) FROM body_metrics WHERE kind = 'weight' AND date = ?1",
            &d,
        )?;
        days.push(json!({ "date": d, "logged": logged, "weighed": weighed }));
    }
    let count = |k: &str| days.iter().filter(|d| d[k] == true).count();
    Ok(json!({ "days": days, "logged_days": count("logged"), "weighed_days": count("weighed") }))
}

fn week(conn: &Connection, date: &str) -> CoreResult<Value> {
    let end = check_date(date)?;
    let mut days = Vec::new();
    for k in (0..7).rev() {
        let d = (end - chrono::Duration::days(k)).to_string();
        let dd = day(conn, &d)?;
        let imported = dd["imported"]["counts"] == true;
        let v = if imported { &dd["imported"] } else { &dd["totals"] };
        days.push(json!({ "date": d, "kcal": v["kcal"], "protein": v["protein"], "carbs": v["carbs"], "fat": v["fat"], "logged": imported || dd["logged_meals"].as_u64().unwrap_or(0) > 0, "imported": imported }));
    }
    let logged: Vec<&Value> = days.iter().filter(|d| d["logged"] == true).collect();
    let avg = if logged.is_empty() { 0.0 } else { logged.iter().map(|d| d["kcal"].as_f64().unwrap()).sum::<f64>() / logged.len() as f64 };
    // Stima del dispendio: media dei giorni completi (l'ultimo, in corso, è fuori) + kcal/giorno corrispondenti al cambio di peso a settimana.
    let complete: Vec<&Value> = days[..6].iter().filter(|d| d["logged"] == true).collect();
    let avg_c = if complete.is_empty() { 0.0 } else { complete.iter().map(|d| d["kcal"].as_f64().unwrap()).sum::<f64>() / complete.len() as f64 };
    let weekly = rows(conn, "SELECT weekly_change_kg FROM profile WHERE id = 1", [])?.into_iter().next().and_then(|p| p["weekly_change_kg"].as_f64());
    let estimate = match weekly {
        Some(w) if complete.len() >= 3 => {
            let delta = calc::daily_delta_for_weekly_change(w);
            json!({ "enough": true, "complete_days": complete.len(), "average_kcal": avg_c.round(), "weekly_change_kg": w,
                    "weekly_kcal": (w.abs() * 7700.0).round(), "delta_kcal": delta.round(), "expenditure_kcal": (avg_c - delta).round() })
        }
        _ => json!({ "enough": false, "complete_days": complete.len(), "average_kcal": avg_c.round(), "weekly_change_kg": weekly }),
    };
    Ok(json!({ "days": days, "average_kcal": avg.round(), "logged_days": logged.len(), "goal": goal_for(conn, date)?, "energy": energy(conn, date, None)?, "estimate": estimate }))
}

fn plan_meta(conn: &Connection) -> CoreResult<()> {
    conn.execute("INSERT OR IGNORE INTO plan_meta (id, enabled) VALUES (1, 0)", [])?;
    Ok(())
}

fn plan_get(conn: &Connection, date: &str, week: bool) -> CoreResult<Value> {
    let start = check_date(date)?;
    let end = if week { start + chrono::Duration::days(6) } else { start };
    let meta = rows(conn, "SELECT * FROM plan_meta WHERE id = 1", [])?.into_iter().next();
    let items = rows(conn, "SELECT * FROM plan_items WHERE date >= ?1 AND date <= ?2 ORDER BY date, time, id", (start.to_string(), end.to_string()))?;
    let total: i64 = conn.query_row("SELECT COUNT(*) FROM plan_items", [], |r| r.get(0))?;
    let m = meta.unwrap_or_else(|| json!({ "enabled": 0, "author": null, "updated": null, "share_diary": 0, "written_by": null, "review": "unreviewed" }));
    Ok(json!({ "enabled": m["enabled"] == 1, "author": m["author"], "updated": m["updated"], "share_diary": m["share_diary"] == 1, "has_plan": total > 0, "items": items,
        "written_by": m["written_by"], "review": m["review"] }))
}

/// Riepilogo per Oggi: { kcal, goal_kcal, meals: [{ meal, time, kcal, planned }] }
fn summary(conn: &Connection, date: &str) -> CoreResult<Value> {
    let d = day(conn, date)?;
    let meals: Vec<Value> = d["meals"].as_array().unwrap().iter().filter(|m| !m["items"].as_array().unwrap().is_empty())
        .map(|m| json!({ "meal": m["meal"], "time": m["time"], "kcal": m["kcal"], "eaten_kcal": m["eaten_kcal"], "planned_kcal": m["planned_kcal"], "planned": m["planned"] })).collect();
    Ok(
        json!({ "kcal": d["totals"]["kcal"], "goal_kcal": d["goal"]["kcal"], "totals": d["totals"], "planned_kcal": d["planned_kcal"],
               "status_totals": d["status_totals"], "goal": d["goal"], "meals": meals, "logged_meals": d["logged_meals"] }),
    )
}

fn seed_demo(conn: &Connection) -> CoreResult<()> {
    // Valori per 100 g, indicativi e inventati per la prova. Alcuni (yogurt, ricetta) sono tarati sul design v6.
    conn.execute_batch(r#"
INSERT INTO foods (id, name, brand, barcode, kcal, protein, carbs, fat, fiber, sugar, saturated, salt, portion_g, portion_name) VALUES
 (1,'Fiocchi d’avena',NULL,'8000000000011',370,13.5,28,20,10,1,3.2,0.02,50,'porzione'),
 (2,'Yogurt greco',NULL,'8000000000028',94.1,10,4.1,4.1,0,4.1,2.65,0.12,170,'vasetto'),
 (3,'Banana',NULL,NULL,89,1.1,22.8,0.3,2.6,12.2,0.1,0,120,'media'),
 (4,'Mirtilli',NULL,NULL,60,0.7,9.6,0.3,2.4,7,0,0,125,'vaschetta'),
 (5,'Pasta di semola',NULL,'8000000000035',359,12.5,71,1.5,3,3,0.3,0.01,90,'porzione'),
 (6,'Petto di pollo',NULL,NULL,140.6,26.5,0,3.5,0,0,1,0.15,150,'filetto'),
 (7,'Olio d’oliva',NULL,NULL,884,0,0,100,0,0,14,0,10,'cucchiaio'),
 (8,'Zucchine',NULL,NULL,20,1.2,3.1,0.3,1,2.5,0.1,0,200,'porzione'),
 (9,'Pane integrale',NULL,NULL,238,12,25,26,7,3,3,1.1,40,'fetta'),
 (10,'Salmone',NULL,NULL,208,20,0,13,0,0,3,0.1,150,'trancio'),
 (11,'Riso basmati',NULL,'8000000000042',350,8,77,0.6,1,0.2,0.2,0,80,'porzione'),
 (12,'Mela',NULL,NULL,53,0.3,9.4,0.2,2.4,10,0,0,150,'media'),
 (13,'Mandorle',NULL,NULL,600,21,22,50,12,4,4,0,20,'manciata'),
 (14,'Uova',NULL,NULL,143,12.6,0.7,9.5,0,0.4,3,0.35,60,'uovo'),
 (15,'Latte parzialmente scremato',NULL,'8000000000059',46,3.3,4.9,1.6,0,4.9,1,0.1,250,'tazza'),
 (16,'Pomodori',NULL,NULL,18,0.9,3.9,0.2,1.2,2.6,0,0,150,'porzione'),
 (17,'Ceci lessati',NULL,NULL,139,7.4,18,2.4,7.6,3,0.3,0.02,150,'porzione'),
 (18,'Parmigiano',NULL,NULL,392,33,0,29,0,0,19,1.6,10,'cucchiaio'),
 (19,'Yogurt bianco intero',NULL,'8000000000066',64,3.8,4.7,3.6,0,4.7,2.3,0.1,125,'vasetto'),
 (20,'Yogurt da bere',NULL,NULL,72,3,12,1.5,0,11,1,0.1,200,'bottiglietta'),
 (21,'Pesce bianco',NULL,NULL,82,18,0,0.7,0,0,0.2,0.2,180,'filetto'),
 (22,'Patate',NULL,NULL,77,2,17,0.1,2.2,0.8,0,0,250,'porzione'),
 (23,'Verdure di stagione',NULL,NULL,25,1.8,3.5,0.3,2.5,2,0,0.05,200,'porzione'),
 (24,'Fette di segale',NULL,'8001234567890',340,9,66,2,9,3,0.4,1.1,30,'fetta');
INSERT INTO goals (date_from, kcal, protein, carbs, fat, visible) VALUES ('2026-11-01', 2200, 130, 250, 70, 'kcal,macros,bars');
INSERT INTO profile (id, height_cm, birth_year, sex, activity, weekly_change_kg) VALUES (1, 178, 1996, 'M', 1.55, -0.25);
INSERT INTO plan_meta (id, enabled, author, updated, share_diary) VALUES (1, 0, 'Studio A', '2026-12-01', 0);
INSERT INTO plan_items (date, meal, time, name, grams, food_id) VALUES
 ('2026-12-04','Cena','20:30','Pesce bianco',180,21),('2026-12-04','Cena','20:30','Patate',250,22),
 ('2026-12-04','Cena','20:30','Verdure di stagione',200,23),('2026-12-04','Cena','20:30','Olio d’oliva',10,7),
 ('2026-12-05','Colazione','07:30','Yogurt greco',170,2),('2026-12-05','Colazione','07:30','Fiocchi d’avena',50,1),
 ('2026-12-05','Pranzo','13:00','Pasta di semola',90,5),('2026-12-05','Pranzo','13:00','Zucchine',200,8),
 ('2026-12-05','Cena','20:30','Petto di pollo',150,6),('2026-12-05','Cena','20:30','Verdure di stagione',200,23);
"#)?;
    // Ricette: Riso e pollo (2 porzioni, 720 kcal a porzione) e Zuppa di legumi (390 kcal). Creano anche l'alimento «per porzione».
    let riso = save_recipe(conn, &json!({ "name": "Riso e pollo", "servings": 2, "items": [
        { "food_id": 11, "grams": 200 }, { "food_id": 6, "grams": 320 }, { "food_id": 8, "grams": 300 }, { "food_id": 7, "grams": 26 }] }))?;
    save_recipe(conn, &json!({ "name": "Zuppa di legumi", "servings": 1, "items": [
        { "food_id": 17, "grams": 169 }, { "food_id": 8, "grams": 200 }, { "food_id": 16, "grams": 150 }, { "food_id": 7, "grams": 10 }] }))?;
    let riso_food: i64 = conn.query_row("SELECT id FROM foods WHERE recipe_id = ?1", [riso["id"].as_i64().unwrap()], |r| r.get(0))?;
    let riso_g = recipe(conn, riso["id"].as_i64().unwrap())?["per_serving"]["grams"].as_f64().unwrap();
    conn.execute_batch(r#"
INSERT INTO saved_meals (name, items) VALUES
 ('Colazione solita','[{"food_id":2,"grams":170},{"food_id":1,"grams":50},{"food_id":4,"grams":125}]'),
 ('Spuntino','[{"food_id":3,"grams":120},{"food_id":13,"grams":20}]'),
 ('Pane e mela','[{"food_id":9,"grams":40},{"food_id":12,"grams":160}]');
"#)?;
    // 4-12-2026: colazione 420 kcal e pranzo 900 kcal (420 + 900 = 1.320, Direzione v6); cena prevista alle 20:30.
    let entries: &[(&str, &str, &str, i64, f64, i64)] = &[
        ("2026-12-04", "Colazione", "07:30", 2, 170.0, 0), ("2026-12-04", "Colazione", "07:30", 1, 50.0, 0), ("2026-12-04", "Colazione", "07:30", 4, 125.0, 0),
        ("2026-12-04", "Pranzo", "13:00", riso_food, riso_g, 0), ("2026-12-04", "Pranzo", "13:00", 9, 40.0, 0), ("2026-12-04", "Pranzo", "13:00", 12, 160.0, 0),
        ("2026-12-04", "Cena", "20:30", 21, 180.0, 1), ("2026-12-04", "Cena", "20:30", 22, 250.0, 1), ("2026-12-04", "Cena", "20:30", 23, 200.0, 1), ("2026-12-04", "Cena", "20:30", 7, 10.0, 1),
    ];
    for (d, m, t, food, g, p) in entries {
        conn.execute("INSERT INTO diary (date, meal, time, food_id, grams, planned, status) VALUES (?1,?2,?3,?4,?5,?6,?7)",
            (d, m, t, food, g, p, if *p == 1 { "planned" } else { "eaten" }))?;
    }
    // Sei giorni precedenti, con le kcal del grafico della settimana (28 nov – 3 dic: 2.100, 2.350, 2.050, 2.180, 2.240, 2.120).
    // Ogni giorno scala le quantità e poi aggiusta la pasta del pranzo perché il totale sia esatto.
    let base: &[(&str, &str, i64, f64)] = &[("Colazione", "07:30", 1, 50.0), ("Colazione", "07:30", 15, 250.0), ("Pranzo", "13:00", 17, 150.0), ("Pranzo", "13:00", 7, 15.0),
        ("Cena", "20:30", 6, 200.0), ("Cena", "20:30", 11, 80.0), ("Cena", "20:30", 8, 200.0), ("Spuntino", "17:00", 12, 150.0), ("Spuntino", "17:00", 13, 30.0)];
    let kcal100 = |id: i64| -> f64 { conn.query_row("SELECT kcal FROM foods WHERE id = ?1", [id], |r| r.get(0)).unwrap_or(0.0) };
    let pasta = kcal100(5);
    let base_total: f64 = base.iter().map(|(_, _, id, g)| calc::per_quantity(kcal100(*id), *g).round()).sum::<f64>() + calc::per_quantity(pasta, 100.0).round();
    // Il 3 dicembre lo spuntino è banana e mandorle, scritti per ultimi: sono i «Recenti» di Aggiungi alimento nel design
    // (gli alimenti già registrati oggi restano fuori). La pasta pareggia comunque il totale del giorno.
    for (date, target) in [("2026-11-28", 2100.0), ("2026-11-29", 2350.0), ("2026-11-30", 2050.0), ("2026-12-01", 2180.0), ("2026-12-02", 2240.0), ("2026-12-03", 2120.0)] {
        let k = target / base_total;
        let last_day = date == "2026-12-03";
        let list: Vec<(&str, &str, i64, f64)> = if last_day {
            base.iter().filter(|x| x.0 != "Spuntino").cloned().chain([("Spuntino", "17:00", 13, 30.0), ("Spuntino", "17:00", 3, 150.0)]).collect()
        } else {
            base.to_vec()
        };
        let grams: Vec<f64> = list.iter().map(|(_, _, _, g)| (g * k).round().max(1.0)).collect();
        let sum: f64 = list.iter().zip(&grams).map(|((_, _, food, _), gg)| calc::per_quantity(kcal100(*food), *gg).round()).sum();
        let g_pasta = ((target - sum) * 100.0 / pasta * 10.0).round() / 10.0;
        let mut pasta_done = false;
        for ((m, t, food, _), gg) in list.iter().zip(&grams) {
            if *m == "Spuntino" && !pasta_done {
                conn.execute("INSERT INTO diary (date, meal, time, food_id, grams, planned) VALUES (?1,'Pranzo','13:00',5,?2,0)", (date, g_pasta))?;
                pasta_done = true;
            }
            conn.execute("INSERT INTO diary (date, meal, time, food_id, grams, planned) VALUES (?1,?2,?3,?4,?5,0)", (date, m, t, food, gg))?;
        }
        if !pasta_done {
            conn.execute("INSERT INTO diary (date, meal, time, food_id, grams, planned) VALUES (?1,'Pranzo','13:00',5,?2,0)", (date, g_pasta))?;
        }
    }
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
    fn empty() -> rusqlite::Connection {
        store::open(":memory:").unwrap()
    }
    fn run(c: &rusqlite::Connection, cmd: &str, a: Value) -> Value {
        dispatch(c, &format!("nutrition.{cmd}"), &a).unwrap()
    }
    fn fails(c: &rusqlite::Connection, cmd: &str, a: Value) -> String {
        dispatch(c, &format!("nutrition.{cmd}"), &a).unwrap_err().code
    }

    #[test]
    fn the_list_says_the_last_amount_eaten() {
        let c = empty();
        let id = dispatch(&c, "nutrition.foods.save", &json!({"name":"Zz inventato","kcal":50,"portion_g":150})).unwrap()["id"].clone();
        let row = |c: &rusqlite::Connection| dispatch(c, "nutrition.foods.list", &json!({"q":"zz inventato"})).unwrap()[0].clone();
        assert!(row(&c)["last_g"].is_null());
        for (day, g, planned) in [("2026-12-03", 80.0, false), ("2026-12-04", 62.5, false), ("2026-12-05", 300.0, true)] {
            dispatch(&c, "nutrition.diary.add", &json!({"date":day,"meal":"Colazione","planned":planned,"items":[{"food_id":id,"grams":g}]})).unwrap();
        }
        assert_eq!((row(&c)["last_g"].as_f64(), row(&c)["default_g"].as_f64()), (Some(62.5), Some(150.0)), "il previsto non è mangiato");
    }

    #[test]
    fn design_day_sums_to_1320() {
        let c = demo();
        let d = run(&c, "diary.day", json!({ "date": "2026-12-04" }));
        assert_eq!(d["meals"][0]["kcal"], 420.0);
        assert_eq!(d["meals"][1]["kcal"], 900.0);
        assert_eq!(d["totals"]["kcal"], 1320.0);
        assert_eq!(d["logged_meals"], 2);
        assert_eq!(d["meals"][2]["planned"], true);
        assert_eq!(d["meals"][2]["time"], "20:30");
        assert_eq!(d["goal"]["kcal"], 2200.0);
        // Voci del design: yogurt 160, fiocchi 185, mirtilli 75; riso e pollo 720, pane 95, mela 85.
        let k: Vec<f64> = d["meals"][0]["items"].as_array().unwrap().iter().chain(d["meals"][1]["items"].as_array().unwrap()).map(|x| x["kcal"].as_f64().unwrap()).collect();
        assert_eq!(k, vec![160.0, 185.0, 75.0, 720.0, 95.0, 85.0]);
        // Macro del design: 82 g di proteine, 140 di carboidrati, 48 di grassi (arrotondati).
        let t = &d["totals"];
        assert_eq!(t["protein"].as_f64().unwrap().round(), 82.0);
        assert_eq!(t["carbs"].as_f64().unwrap().round(), 140.0);
        assert_eq!(t["fat"].as_f64().unwrap().round(), 48.0);
        assert_eq!(d["planned_kcal"].as_f64().unwrap().round(), 479.0);
    }

    #[test]
    fn add_update_delete_entry() {
        let c = demo();
        run(&c, "diary.add", json!({ "date": "2026-12-05", "meal": "Spuntino", "items": [{ "food_id": 12, "grams": 150 }] }));
        let d = run(&c, "diary.day", json!({ "date": "2026-12-05" }));
        assert_eq!(d["totals"]["kcal"], 80.0);
        let id = d["meals"][3]["items"][0]["id"].clone();
        run(&c, "diary.update", json!({ "id": id, "grams": 300 }));
        assert_eq!(run(&c, "diary.day", json!({ "date": "2026-12-05" }))["totals"]["kcal"], 159.0);
        assert_eq!(run(&c, "diary.entry", json!({ "id": id }))["grams"], 300.0);
        run(&c, "diary.delete", json!({ "id": id }));
        assert_eq!(run(&c, "diary.day", json!({ "date": "2026-12-05" }))["totals"]["kcal"], 0.0);
        assert_eq!(fails(&c, "diary.entry", json!({ "id": id })), "not_found");
    }

    #[test]
    fn estimated_entry_is_editable_and_deletable_by_its_day_id() {
        let c = empty();
        // Caso inventato: una voce stimata nasce con quantità e valori propri.
        run(
            &c,
            "diary.quick_save",
            json!({ "date": "2026-12-05", "meal": "Pranzo", "label": "Panino inventato (stima)",
            "grams": 200, "estimated": true, "kcal": 500, "protein": 20, "carbs": 60, "fat": 20 }),
        );
        let d = run(&c, "diary.day", json!({ "date": "2026-12-05" }));
        let item = &d["meals"][1]["items"][0];
        let id = item["id"].clone();
        assert!(id.as_i64().unwrap() < 0);
        assert_eq!(
            (item["grams"].as_f64(), item["estimated"].as_bool()),
            (Some(200.0), Some(true))
        );
        assert_eq!(
            run(&c, "diary.entry", json!({ "id": id }))["name"],
            "Panino inventato (stima)"
        );
        // Cambiare i soli grammi riscalda i valori: metà quantità, metà energia e macro.
        run(&c, "diary.update", json!({ "id": id, "grams": 100 }));
        let item = run(&c, "diary.entry", json!({ "id": id }));
        assert_eq!(
            (
                item["kcal"].as_f64(),
                item["protein"].as_f64(),
                item["carbs"].as_f64(),
                item["fat"].as_f64()
            ),
            (Some(250.0), Some(10.0), Some(30.0), Some(10.0))
        );
        // Nome e valori espliciti vincono sulla proporzione.
        run(
            &c,
            "diary.update",
            json!({ "id": id, "label": "Panino corretto (stima)", "grams": 120, "kcal": 330, "protein": 15, "carbs": 40, "fat": 12 }),
        );
        let item = run(&c, "diary.entry", json!({ "id": id }));
        assert_eq!(
            (
                item["name"].as_str(),
                item["grams"].as_f64(),
                item["kcal"].as_f64()
            ),
            (Some("Panino corretto (stima)"), Some(120.0), Some(330.0))
        );
        // Eliminazione vera con lo stesso id del giorno: nessun residuo da 1 g.
        run(&c, "diary.delete", json!({ "id": id }));
        assert_eq!(
            run(&c, "diary.day", json!({ "date": "2026-12-05" }))["totals"]["kcal"],
            0.0
        );
        assert_eq!(fails(&c, "diary.delete", json!({ "id": id })), "not_found");
    }

    #[test]
    fn diary_rejects_bad_input() {
        let c = demo();
        assert_eq!(fails(&c, "diary.add", json!({ "date": "2026-12-05", "meal": "Brunch", "items": [{ "food_id": 1, "grams": 10 }] })), "invalid_argument");
        assert_eq!(fails(&c, "diary.add", json!({ "date": "05/12", "meal": "Cena", "items": [{ "food_id": 1, "grams": 10 }] })), "invalid_argument");
        assert_eq!(fails(&c, "diary.add", json!({ "date": "2026-12-05", "meal": "Cena", "items": [{ "food_id": 1, "grams": 0 }] })), "invalid_argument");
        assert_eq!(fails(&c, "diary.add", json!({ "date": "2026-12-05", "meal": "Cena", "items": [] })), "invalid_argument");
        assert_eq!(fails(&c, "diary.update", json!({ "id": 1, "meal": "Brunch" })), "invalid_argument");
    }

    #[test]
    fn diary_week_runs_monday_to_sunday() {
        let c = demo();
        // 2026-12-04 è un venerdì: la settimana va da lunedì 30-11 a domenica 6-12.
        let w = run(&c, "diary.week", json!({ "date": "2026-12-04" }));
        assert_eq!((w["from"].as_str(), w["to"].as_str()), (Some("2026-11-30"), Some("2026-12-06")));
        assert_eq!(w["days"].as_array().unwrap().len(), 7);
        assert_eq!(w["days"][4]["date"], "2026-12-04");
        assert_eq!(w["days"][4]["totals"]["kcal"], 1320.0);
        assert_eq!(w["days"][4]["meals"][0]["meal"], "Colazione");
        assert_eq!(fails(&c, "diary.week", json!({ "date": "ieri" })), "invalid_argument");
    }

    #[test]
    fn quick_entries_count_in_the_day_and_preview_writes_nothing() {
        let c = demo();
        let p = run(&c, "diary.quick_save", json!({ "date": "2026-12-04", "meal": "Cena", "kcal": 300, "preview": true }));
        assert_eq!((p["before"].as_f64(), p["after"].as_f64()), (Some(1320.0), Some(1620.0)));
        assert_eq!(run(&c, "diary.day", json!({ "date": "2026-12-04" }))["totals"]["kcal"], 1320.0);
        // Dai soli macro: 4×10 + 4×20 + 9×5. La cena prevista resta prevista, non mangiata.
        let r = run(&c, "diary.quick_save", json!({ "date": "2026-12-04", "meal": "Cena", "protein": 10, "carbs": 20, "fat": 5, "label": "Pizza al bar" }));
        assert_eq!(r["kcal"], 165.0);
        let d = run(&c, "diary.day", json!({ "date": "2026-12-04" }));
        assert_eq!(d["totals"]["kcal"], 1485.0);
        assert_eq!(d["planned_kcal"], 479.0);
        assert_eq!(run(&c, "week", json!({ "date": "2026-12-04" }))["days"][6]["kcal"], 1485.0);
        run(&c, "diary.quick_save", json!({ "id": r["id"], "date": "2026-12-04", "meal": "Spuntino", "kcal": 200 }));
        assert_eq!(run(&c, "diary.copy_meal", json!({ "from": "2026-12-04", "to": "2026-12-05", "meal": "Spuntino" }))["copied"], 1);
        run(&c, "diary.clear_meal", json!({ "date": "2026-12-05", "meal": "Spuntino" }));
        assert_eq!(run(&c, "diary.day", json!({ "date": "2026-12-05" }))["totals"]["kcal"], 0.0);
        run(&c, "diary.quick_delete", json!({ "id": r["id"] }));
        assert_eq!(run(&c, "diary.day", json!({ "date": "2026-12-04" }))["totals"]["kcal"], 1320.0);
        assert_eq!(fails(&c, "diary.quick_save", json!({ "date": "2026-12-04", "meal": "Cena" })), "invalid_argument");
    }

    #[test]
    fn water_adds_removes_and_keeps_a_goal() {
        let c = demo();
        assert_eq!(run(&c, "water.add", json!({ "date": "2026-12-04", "ml": 250, "preview": true }))["ml"], 250.0);
        assert_eq!(run(&c, "water.day", json!({ "date": "2026-12-04" }))["ml"], 0.0);
        run(&c, "water.add", json!({ "date": "2026-12-04", "ml": 250 }));
        run(&c, "water.add", json!({ "date": "2026-12-04", "ml": 500 }));
        assert_eq!(run(&c, "water.add", json!({ "date": "2026-12-04", "ml": -250 }))["ml"], 500.0);
        assert_eq!(run(&c, "water.add", json!({ "date": "2026-12-04", "ml": -5000 }))["ml"], 0.0);
        assert!(run(&c, "water.day", json!({ "date": "2026-12-04" }))["goal_ml"].is_null());
        run(&c, "water.set_goal", json!({ "ml": 1500 }));
        assert_eq!(run(&c, "water.day", json!({ "date": "2026-12-04" }))["goal_ml"], 1500.0);
        run(&c, "water.set_goal", json!({ "ml": 0 }));
        assert!(run(&c, "water.day", json!({ "date": "2026-12-04" }))["goal_ml"].is_null());
        assert_eq!(fails(&c, "water.add", json!({ "date": "2026-12-04", "ml": 0 })), "invalid_argument");
    }

    #[test]
    fn meal_targets_follow_what_was_eaten() {
        let c = demo();
        let d = run(&c, "diary.day", json!({ "date": "2026-12-04" }));
        // Registrati colazione e pranzo (quota piena); le 880 kcal rimaste vanno a cena e spuntino, 30 e 10.
        assert_eq!(d["meals"][0]["target_kcal"], 550.0);
        assert_eq!(d["meals"][1]["target_kcal"], 770.0);
        assert_eq!(d["meals"][2]["target_kcal"], 660.0);
        assert_eq!(d["meals"][3]["target_kcal"], 220.0);
        run(&c, "goals.set_meal_shares", json!({ "Colazione": 20, "Pranzo": 40, "Cena": 40, "Spuntino": 0 }));
        assert_eq!(run(&c, "diary.day", json!({ "date": "2026-12-04" }))["meals"][2]["target_kcal"], 880.0);
        assert_eq!(fails(&c, "goals.set_meal_shares", json!({ "Colazione": 50, "Pranzo": 40, "Cena": 40, "Spuntino": 0 })), "invalid_argument");
        assert!(run(&empty(), "diary.day", json!({ "date": "2026-12-04" }))["meals"][0]["target_kcal"].is_null());
    }

    #[test]
    fn day_adds_up_fiber_sugar_saturated_salt_and_says_what_is_missing() {
        let c = empty();
        let a = run(&c, "foods.save", json!({ "name": "Con dati", "kcal": 100, "fiber": 4, "salt": 1 }))["id"].clone();
        let b = run(&c, "foods.save", json!({ "name": "Senza dati", "kcal": 100 }))["id"].clone();
        run(&c, "diary.add", json!({ "date": "2026-12-04", "meal": "Cena", "items": [{ "food_id": a, "grams": 200 }, { "food_id": b, "grams": 100 }] }));
        let n = run(&c, "diary.day", json!({ "date": "2026-12-04" }))["nutrients"].clone();
        assert_eq!((n[0]["grams"].as_f64(), n[0]["missing"].as_i64()), (Some(8.0), Some(1)));
        assert_eq!(n[3]["grams"], 2.0);
        assert!(n[1]["grams"].is_null());
    }

    #[test]
    fn fasting_window_also_across_midnight() {
        let c = empty();
        assert_eq!(run(&c, "fast.get", json!({ "time": "17:12" }))["enabled"], false);
        run(&c, "fast.set", json!({ "from": "12:00", "to": "20:00" }));
        let x = run(&c, "fast.get", json!({ "time": "17:12" }));
        assert_eq!((x["eating"].as_bool(), x["minutes_left"].as_i64()), (Some(true), Some(168)));
        assert_eq!(run(&c, "fast.get", json!({ "time": "20:00" }))["minutes_left"], 960);
        run(&c, "fast.set", json!({ "from": "18:00", "to": "02:00" }));
        assert_eq!(run(&c, "fast.get", json!({ "time": "01:00" }))["eating"], true);
        assert_eq!(run(&c, "fast.get", json!({ "time": "03:00" }))["minutes_left"], 900);
        assert_eq!(fails(&c, "fast.set", json!({ "from": "25:00", "to": "20:00" })), "invalid_argument");
        run(&c, "fast.set", json!({ "off": true }));
        assert_eq!(run(&c, "fast.get", json!({ "time": "17:12" }))["enabled"], false);
        run(&c, "fast.set", json!({ "from": "12:00", "to": "20:00", "remind": true }));
        assert_eq!(run(&c, "fast.get", json!({ "time": "17:12" }))["remind"], true);
        run(&c, "fast.set", json!({ "from": "12:00", "to": "20:00" }));
        assert_eq!(run(&c, "fast.get", json!({ "time": "17:12" }))["remind"], true, "senza «remind» resta com'era");
        for (date, time) in [("2026-12-02", "13:00"), ("2026-12-03", "08:00"), ("2026-12-03", "20:00")] {
            run(&c, "diary.quick_save", json!({ "date": date, "meal": "Spuntino", "time": time, "kcal": 100 }));
        }
        let h = run(&c, "fast.history", json!({ "date": "2026-12-04", "days": 3 }));
        // Si vedono gli orari, non quanti giorni sono «dentro la finestra».
        assert_eq!((&h["days"][0]["times"], &h["days"][1]["times"], &h["days"][2]["times"]), (&json!(["13:00"]), &json!(["08:00", "20:00"]), &json!([])));
        assert!(h["within"].is_null() && h["days"][1]["outside"].is_null());
    }

    /// Spegnere il digiuno conserva gli orari, e per le versioni già installate resta spento.
    #[test]
    fn turning_fasting_off_keeps_the_hours() {
        let c = empty();
        let get = || run(&c, "fast.get", json!({ "time": "09:00" }));
        assert!(get()["from"].is_null(), "mai acceso: nessun orario");
        run(&c, "fast.set", json!({ "from": "10:30", "to": "18:30", "remind": true }));
        run(&c, "fast.set", json!({ "off": true }));
        let x = get();
        assert_eq!((x["enabled"].as_bool(), x["from"].as_str(), x["to"].as_str()), (Some(false), Some("10:30"), Some("18:30")));
        // Chi ha una versione di prima guarda solo questa riga: se manca, è spento.
        assert!(super::pref(&c, "fast_window").unwrap().is_none());
        run(&c, "fast.set", json!({ "off": true }));
        assert_eq!(get()["from"], "10:30", "spegnere due volte non li perde");
        run(&c, "fast.set", json!({ "from": "12:00", "to": "20:00" }));
        assert_eq!((get()["enabled"].as_bool(), get()["from"].as_str(), get()["remind"].as_bool()), (Some(true), Some("12:00"), Some(true)));
        // Gli orari dei pasti si leggono anche da spento.
        run(&c, "fast.set", json!({ "off": true }));
        run(&c, "diary.quick_save", json!({ "date": "2026-12-04", "meal": "Pranzo", "time": "13:10", "kcal": 100 }));
        assert_eq!(run(&c, "fast.history", json!({ "date": "2026-12-04", "days": 1 }))["days"][0]["times"], json!(["13:10"]));
    }

    #[test]
    fn shopping_list_sums_planned_meals_plan_and_recipes_once() {
        let c = demo();
        let grams = |v: &Value, name: &str| v["items"].as_array().unwrap().iter().find(|x| x["name"] == name).and_then(|x| x["grams"].as_f64());
        // Solo la cena prevista di oggi: il piano è spento.
        let l = run(&c, "shopping.list", json!({ "from": "2026-12-04", "to": "2026-12-05" }));
        assert_eq!(l["items"].as_array().unwrap().len(), 4);
        // Piano acceso: la cena di oggi non si conta due volte, quella di domani sì.
        run(&c, "plan.set_enabled", json!({ "enabled": true }));
        let l = run(&c, "shopping.list", json!({ "from": "2026-12-04", "to": "2026-12-05" }));
        assert_eq!(grams(&l, "Pesce bianco"), Some(180.0));
        assert_eq!(grams(&l, "Verdure di stagione"), Some(400.0));
        assert_eq!(grams(&l, "Petto di pollo"), Some(150.0));
        // Quattro porzioni di Riso e pollo (ricetta per 2): ingredienti doppi, sommati al piano.
        let l = run(&c, "shopping.list", json!({ "from": "2026-12-04", "to": "2026-12-05", "recipes": [{ "id": 1, "servings": 4 }] }));
        assert_eq!(grams(&l, "Petto di pollo"), Some(790.0));
        run(&c, "shopping.check", json!({ "name": "Patate", "checked": true }));
        let l = run(&c, "shopping.list", json!({ "from": "2026-12-04", "to": "2026-12-04" }));
        assert!(l["items"].as_array().unwrap().iter().any(|x| x["name"] == "Patate" && x["checked"] == true));
        assert_eq!(fails(&c, "shopping.list", json!({ "from": "2026-12-05", "to": "2026-12-04" })), "invalid_argument");
    }

    #[test]
    fn adaptive_expenditure_follows_weight_and_has_a_band() {
        let c = demo();
        let e = run(&c, "energy.adaptive", json!({ "date": "2026-12-04" }));
        assert_eq!(e["enough"], true);
        assert_eq!((e["logged_days"].as_i64(), e["weighings"].as_i64()), (Some(6), Some(5)));
        // Media dei sei giorni completi 2.173; il peso scende di 0,3 kg a settimana: +330 kcal.
        assert_eq!(e["average_kcal"], 2173.0);
        assert_eq!(e["weekly_change_kg"], -0.3);
        assert_eq!(e["expenditure_kcal"], 2503.0);
        let (low, high) = (e["low_kcal"].as_f64().unwrap(), e["high_kcal"].as_f64().unwrap());
        assert!(low < 2503.0 && high > 2503.0 && high - low < 300.0);
        assert_eq!(e["series"].as_array().unwrap().len(), 1);
        assert_eq!(run(&empty(), "energy.adaptive", json!({ "date": "2026-12-04" }))["enough"], false);
        let h = run(&c, "habits", json!({ "date": "2026-12-04" }));
        assert_eq!(h["days"].as_array().unwrap().len(), 30);
        assert_eq!((h["logged_days"].as_i64(), h["weighed_days"].as_i64()), (Some(7), Some(5)));
    }

    #[test]
    fn log_text_with_estimates_needs_one_call() {
        let c = empty();
        for (n, kcal, carbs) in [("Panettone di prova", 360, 52), ("Pane di prova", 270, 55), ("Mela di prova", 52, 14)] {
            run(&c, "foods.save", json!({ "name": n, "kcal": kcal, "protein": 5, "carbs": carbs, "fat": 1 }));
        }
        let items = json!([
            { "name": "pane", "grams": 50, "est_kcal": 135, "est_carbs": 27 },               // due candidati: sceglie il più simile
            { "name": "insalata mista", "grams": 100, "est_kcal": 20, "meal": "Cena" },       // nessuno: stima, in un altro pasto
            { "name": "mela di prova", "est_kcal": 78 },                                      // noto, quantità dalle calorie
            { "name": "panettone", "grams": 100, "est_kcal": 30 },                            // trovato ma non somiglia
            { "name": "acqua tonica zero", "grams": 200, "est_kcal": 0 },
        ]);
        let ask = |preview: bool| run(&c, "diary.log_text", json!({ "date": "2026-12-04", "meal": "Pranzo", "items": items, "preview": preview }));
        let count = |t: &str| c.query_row(&format!("SELECT COUNT(*) FROM {t}"), [], |r| r.get::<_, i64>(0)).unwrap();
        let p = ask(true);
        assert_eq!((p["ready"].as_bool(), count("diary"), count("quick_entries")), (Some(true), 0, 0));
        let r = ask(false);
        assert_eq!(r["saved"], true, "{r}");
        let status: Vec<_> = r["items"].as_array().unwrap().iter().map(|x| x["status"].as_str().unwrap()).collect();
        assert_eq!(status, ["ok", "estimated", "ok", "estimated", "estimated"]);
        assert_eq!((r["items"][0]["name"].as_str(), r["items"][2]["grams"].as_f64()), (Some("Pane di prova"), Some(150.0)));
        assert_eq!((count("diary"), count("quick_entries")), (2, 3));
        let dinner: String = c.query_row("SELECT label FROM quick_entries WHERE meal = 'Cena'", [], |r| r.get(0)).unwrap();
        assert_eq!(dinner, "insalata mista (stima)");
    }

    #[test]
    fn log_text_asks_when_unsure_and_writes_only_when_told() {
        use super::log_text;
        use rusqlite::Connection;
        let c = empty();
        for n in ["Yogurt bianco", "Yogurt greco", "Banana"] {
            run(&c, "foods.save", json!({ "name": n, "kcal": 100, "portion_g": 125 }));
        }
        let args = |items: Value, preview: bool| json!({ "date": "2026-12-04", "meal": "Cena", "items": items, "preview": preview });
        let entries = |c: &Connection| c.query_row("SELECT COUNT(*) FROM diary", [], |r| r.get::<_, i64>(0)).unwrap();
        // Un nome vago non scrive, nemmeno chiedendo di scrivere.
        let r = run(&c, "diary.log_text", args(json!([{ "name": "banana", "grams": 100 }, { "name": "yogurt", "grams": 100 }]), false));
        assert_eq!((r["ready"].as_bool(), r["saved"].as_bool(), entries(&c)), (Some(false), Some(false), 0));
        assert_eq!(r["items"][1]["status"], "ambiguous");
        assert_eq!(r["items"][1]["candidates"].as_array().unwrap().len(), 2);
        let r = run(&c, "diary.log_text", args(json!([{ "name": "kiwi", "grams": 80 }, { "name": "banana" }]), false));
        assert_eq!((r["items"][0]["status"].as_str(), r["items"][1]["status"].as_str()), (Some("not_found"), Some("need_quantity")));
        // Di base è un'anteprima.
        let items = json!([{ "name": "Yogurt greco", "portions": 2 }]);
        let r = run(&c, "diary.log_text", json!({ "date": "2026-12-04", "meal": "Cena", "items": items }));
        assert_eq!((r["ready"].as_bool(), r["totals"]["kcal"].as_f64(), entries(&c)), (Some(true), Some(250.0), 0));
        assert_eq!(run(&c, "diary.log_text", args(items, false))["saved"], true);
        assert_eq!(entries(&c), 1);
        // Con un'unità: si converte solo se il peso è noto.
        let id = run(&c, "foods.save", json!({ "name": "Olio di prova", "kcal": 900 }))["id"].clone();
        let spoon = json!([{ "name": "olio di prova", "unit": "cucchiaio", "amount": 2 }]);
        assert_eq!(run(&c, "diary.log_text", args(spoon.clone(), true))["items"][0]["status"], "need_quantity");
        run(&c, "foods.set_unit", json!({ "id": id, "unit": "cucchiaio", "grams": 10 }));
        assert_eq!(run(&c, "diary.log_text", args(spoon, true))["items"][0]["grams"], 20.0);
        run(&c, "foods.delete", json!({ "id": id }));
        // Dal catalogo vero: l'anteprima non crea alimenti, la scrittura sì.
        let cat = crate::catalog::open_file(concat!(env!("CARGO_MANIFEST_DIR"), "/../apple/App/foods.sqlite")).unwrap();
        let foods = |c: &Connection| c.query_row("SELECT COUNT(*) FROM foods", [], |r| r.get::<_, i64>(0)).unwrap();
        let first = crate::catalog::search_in(&cat, "riso", 1).unwrap()[0]["catalog_id"].clone();
        let pick = json!([{ "catalog_id": first, "grams": 80 }]);
        assert_eq!(log_text(&c, Some(&cat), &args(pick.clone(), true)).unwrap()["ready"], true);
        assert_eq!(foods(&c), 3);
        assert_eq!(log_text(&c, Some(&cat), &args(pick, false)).unwrap()["saved"], true);
        assert_eq!((foods(&c), entries(&c)), (4, 2));
    }

    #[test]
    fn open_food_facts_import_keeps_what_is_there() {
        let c = empty();
        run(&c, "foods.save", json!({ "name": "Mio biscotto", "kcal": 400, "barcode": "0012345678905" }));
        // Cinque righe inventate: buona, doppione della persona (UPC-A), doppione nel file, senza energia, altro paese.
        let rows = [
            ("8000000000017", "Fette inventate", "380", "en:italy"),
            ("012345678905", "Biscotto altrui", "450", "en:italy"),
            ("8000000000017", "Fette inventate bis", "380", "en:italy"),
            ("8000000000024", "Senza energia", "", "en:italy"),
            ("8000000000031", "Prodotto estero", "100", "en:france"),
        ];
        let dir = std::env::temp_dir().join(format!("wc-off-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let jsonl: String = rows.iter().map(|(code, name, kcal, land)| format!("{}\n", json!({ "code": code, "product_name": name, "brands": "Marca finta", "countries_tags": [land],
            "nutriments": { "energy-kcal_100g": kcal.parse::<f64>().ok(), "proteins_100g": 10, "carbohydrates_100g": 70, "fat_100g": 5 } }))).collect();
        let tsv = "code\tproduct_name\tbrands\tcountries_tags\tenergy-kcal_100g\tproteins_100g\tcarbohydrates_100g\tfat_100g\n".to_string()
            + &rows.iter().map(|(code, name, kcal, land)| format!("{code}\t{name}\tMarca finta\t{land}\t{kcal}\t10\t70\t5\n")).collect::<String>();
        let count = |c: &rusqlite::Connection| c.query_row("SELECT COUNT(*) FROM foods", [], |r| r.get::<_, i64>(0)).unwrap();
        for (file, text) in [("off.jsonl", jsonl), ("off.csv", tsv)] {
            let path = dir.join(file);
            std::fs::write(&path, text).unwrap();
            let r = run(&c, "foods.import_off", json!({ "path": path.to_str() }));
            let n = |k: &str| r[k].as_i64().unwrap();
            if file == "off.jsonl" {
                assert_eq!((n("read"), n("added"), n("duplicates"), n("incomplete"), n("other_countries")), (5, 1, 2, 1, 1));
                assert_eq!(count(&c), 1, "l'anteprima non scrive");
                run(&c, "foods.import_off", json!({ "path": path.to_str(), "preview": false }));
            } else {
                assert_eq!((n("added"), n("duplicates")), (0, 3), "una seconda importazione non crea doppioni");
            }
            assert_eq!(count(&c), 2);
        }
        let food = run(&c, "foods.barcode", json!({ "code": "8000000000017" }));
        assert_eq!((food["source"].as_str(), food["custom"].as_i64()), (Some("Open Food Facts · licenza ODbL"), Some(0)));
        assert_eq!(run(&c, "foods.barcode", json!({ "code": "012345678905" }))["name"], "Mio biscotto");
        assert_eq!(fails(&c, "foods.import_off", json!({ "path": dir.join("manca").to_str() })), "invalid_argument");
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn online_barcode_answers_are_checked_and_saved_with_brand_portion_and_source() {
        let c = store::open(":memory:").unwrap();
        // Risposte inventate nel formato dell'API di Open Food Facts: nessuna rete nei test.
        let ok = json!({ "status": 1, "code": "8001111222233", "product": { "code": "8001111222233", "product_name": "Fette di prova", "product_name_it": "Fette di prova integrali",
            "brands": "Marca finta, Altra marca", "serving_quantity": "30", "nutriments": { "energy-kcal_100g": 410, "proteins_100g": 11.5, "carbohydrates_100g": "68", "fat_100g": 9, "sugars_100g": 5, "saturated-fat_100g": 1.2, "salt_100g": 1.1, "fiber_100g": 6 } } });
        let r = run(&c, "foods.save_off", json!({ "code": "8001111222233", "product": ok }));
        assert_eq!(r["status"], "saved");
        let f = &r["food"];
        assert_eq!((f["name"].as_str(), f["brand"].as_str(), f["portion_g"].as_f64(), f["portion_name"].as_str()), (Some("Fette di prova integrali"), Some("Marca finta"), Some(30.0), Some("porzione")));
        assert_eq!((f["source"].as_str(), f["custom"].as_i64(), f["barcode"].as_str()), (Some("Open Food Facts · licenza ODbL"), Some(0), Some("8001111222233")));
        // Una seconda scansione trova l'alimento già salvato, anche con lo zero dei lettori UPC, e non lo duplica.
        let again = run(&c, "foods.save_off", json!({ "code": "8001111222233", "product": ok }));
        assert_eq!((again["status"].as_str(), again["food"]["id"].clone()), (Some("known"), f["id"].clone()));
        assert_eq!(crate::store::rows(&c, "SELECT * FROM foods", []).unwrap().len(), 1);
        // Mancano i macro: nulla viene salvato, la bozza serve a completare dall'etichetta.
        let partial = json!({ "product": { "code": "8002222333344", "product_name": "Senza macro", "brands": "Marca finta", "nutriments": { "energy-kcal_100g": 300 } } });
        let r = run(&c, "foods.save_off", json!({ "code": "8002222333344", "product": partial }));
        assert_eq!((r["status"].as_str(), r["draft"]["name"].as_str(), r["draft"]["kcal"].as_f64(), r["draft"]["protein"].is_null()), (Some("incomplete"), Some("Senza macro"), Some(300.0), true));
        // Valori che non tornano (oltre 100 g su 100 g) non si salvano.
        let wrong = json!({ "product": { "code": "8003333444455", "product_name": "Sbagliato", "nutriments": { "energy-kcal_100g": 300, "proteins_100g": 60, "carbohydrates_100g": 60, "fat_100g": 20 } } });
        assert_eq!(run(&c, "foods.save_off", json!({ "code": "8003333444455", "product": wrong }))["status"], "incomplete");
        assert_eq!(crate::store::rows(&c, "SELECT * FROM foods", []).unwrap().len(), 1);
        // Prodotto sconosciuto, di un altro codice, senza nome, o codice non valido.
        assert_eq!(fails(&c, "foods.save_off", json!({ "code": "8004444555566", "product": { "status": 0, "status_verbose": "product not found" } })), "not_found");
        assert_eq!(fails(&c, "foods.save_off", json!({ "code": "8004444555566", "product": { "product": { "code": "9999999999999", "product_name": "Altro" } } })), "invalid_argument");
        assert_eq!(fails(&c, "foods.save_off", json!({ "code": "8004444555566", "product": { "product": { "code": "8004444555566", "nutriments": {} } } })), "not_found");
        assert_eq!(fails(&c, "foods.save_off", json!({ "code": "12", "product": {} })), "invalid_argument");
        // Il codice con lo zero davanti (UPC-A) trova un prodotto salvato a 12 cifre.
        let upc = json!({ "product": { "code": "012345678905", "product_name": "Biscotto UPC", "nutriments": { "energy-kcal_100g": 450, "proteins_100g": 6, "carbohydrates_100g": 70, "fat_100g": 15 } } });
        assert_eq!(run(&c, "foods.save_off", json!({ "code": "012345678905", "product": upc }))["status"], "saved");
        assert_eq!(run(&c, "foods.save_off", json!({ "code": "0012345678905", "product": upc }))["status"], "known");
    }

    #[test]
    fn units_are_offered_only_with_a_known_weight() {
        let c = empty();
        let id = run(&c, "foods.save", json!({ "name": "Olio di prova", "kcal": 900 }))["id"].clone();
        let names = |v: &Value| v.as_array().unwrap().iter().map(|u| u["unit"].as_str().unwrap().to_string()).collect::<Vec<_>>();
        assert_eq!(names(&run(&c, "foods.units", json!({ "id": id }))), ["g"]);
        run(&c, "foods.set_unit", json!({ "id": id, "unit": "cucchiaio", "grams": 10 }));
        let u = run(&c, "foods.set_unit", json!({ "id": id, "unit": "ml", "grams": 0.92 }));
        assert_eq!(names(&u), ["g", "ml", "cucchiaio"]);
        assert_eq!(fails(&c, "foods.set_unit", json!({ "id": id, "unit": "ml", "grams": 20 })), "invalid_argument");
        assert_eq!(names(&run(&c, "foods.set_unit", json!({ "id": id, "unit": "ml" }))), ["g", "cucchiaio"]);
        let fruit = run(&c, "foods.save", json!({ "name": "Frutto", "kcal": 50, "portion_g": 120, "portion_name": "frutto" }))["id"].clone();
        let u = run(&c, "foods.units", json!({ "id": fruit }));
        assert_eq!((u[1]["unit"].as_str(), u[1]["grams"].as_f64()), (Some("pezzo"), Some(120.0)));
        run(&c, "foods.delete", json!({ "id": id }));
        assert_eq!(c.query_row("SELECT COUNT(*) FROM food_units", [], |r| r.get::<_, i64>(0)).unwrap(), 0);
    }

    #[test]
    fn shopping_keeps_manual_items_recipes_and_departments() {
        let c = demo();
        let list = |c: &rusqlite::Connection| run(c, "shopping.list", json!({ "from": "2026-12-04", "to": "2026-12-04" }));
        let find = |v: &Value, n: &str| v["items"].as_array().unwrap().iter().find(|x| x["name"] == n).cloned();
        assert_eq!(find(&list(&c), "Pesce bianco").unwrap()["department"], "Carne e pesce");
        assert_eq!(find(&list(&c), "Olio d’oliva").map(|x| x["department"].clone()).unwrap_or(json!("Dispensa")), "Dispensa");
        run(&c, "shopping.add", json!({ "name": "Detersivo", "quantity": "1 flacone" }));
        run(&c, "shopping.add", json!({ "name": "detersivo", "quantity": "2" }));
        let x = find(&list(&c), "Detersivo").unwrap();
        assert_eq!((x["department"].as_str(), x["quantity"].as_str()), (Some("Altro"), Some("2")));
        run(&c, "shopping.set_recipe", json!({ "id": 1, "servings": 4 }));
        assert_eq!(list(&c)["recipes"][0]["servings"], 4.0);
        run(&c, "shopping.set_recipe", json!({ "id": 1, "servings": 0 }));
        assert_eq!(list(&c)["recipes"], json!([]));
        run(&c, "shopping.remove", json!({ "name": "Detersivo" }));
        assert!(find(&list(&c), "Detersivo").is_none());
        assert_eq!(fails(&c, "shopping.add", json!({ "name": "  " })), "invalid_argument");
    }

    #[test]
    fn weight_trend_is_daily_and_smooths_over_weeks() {
        let c = empty();
        // Otto settimane inventate: il peso scende di 0,25 kg a settimana con oscillazioni.
        let start = chrono::NaiveDate::from_ymd_opt(2026, 10, 10).unwrap();
        for k in 0..28 {
            let d = start + chrono::Duration::days(k * 2);
            let w = 80.0 - 0.25 * (k * 2) as f64 / 7.0 + if k % 2 == 0 { 0.4 } else { -0.4 };
            c.execute("INSERT INTO body_metrics (date, kind, value, unit) VALUES (?1, 'weight', ?2, 'kg')", (d.to_string(), w)).unwrap();
        }
        let e = run(&c, "energy.adaptive", json!({ "date": "2026-12-04" }));
        let t = e["weight_trend"].as_array().unwrap();
        assert_eq!(t.len(), 55, "un punto al giorno dalla prima all'ultima pesata");
        assert!(t[1]["weight"].is_null() && t[2]["weight"].is_number());
        let jumps = t.windows(2).map(|w| (w[1]["trend"].as_f64().unwrap() - w[0]["trend"].as_f64().unwrap()).abs()).fold(0.0, f64::max);
        assert!(jumps < 0.15, "la media non salta come le pesate: {jumps}");
        assert!(t[54]["trend"].as_f64().unwrap() < t[0]["trend"].as_f64().unwrap() - 1.0);
        assert_eq!(run(&empty(), "energy.adaptive", json!({ "date": "2026-12-04" }))["weight_trend"], json!([]));
    }

    #[test]
    fn empty_recipe_is_zero_not_minus_zero() {
        let p = run(&empty(), "recipes.preview", json!({ "servings": 1, "items": [] }));
        assert!(p["per_serving"]["kcal"].as_f64().unwrap().is_sign_positive(), "{p}");
        assert!(p["per_serving"]["protein"].as_f64().unwrap().is_sign_positive());
    }

    #[test]
    fn copy_and_clear_meal() {
        let c = demo();
        let r = run(&c, "diary.copy_meal", json!({ "from": "2026-12-04", "to": "2026-12-05", "meal": "Colazione" }));
        assert_eq!(r["copied"], 3);
        assert_eq!(run(&c, "diary.day", json!({ "date": "2026-12-05" }))["meals"][0]["kcal"], 420.0);
        // Copia in un altro pasto; i previsti non si copiano.
        assert_eq!(run(&c, "diary.copy_meal", json!({ "from": "2026-12-04", "to": "2026-12-06", "meal": "Cena", "to_meal": "Pranzo" }))["copied"], 0);
        run(&c, "diary.copy_meal", json!({ "from": "2026-12-04", "to": "2026-12-06", "meal": "Colazione", "to_meal": "Spuntino" }));
        assert_eq!(run(&c, "diary.day", json!({ "date": "2026-12-06" }))["meals"][3]["kcal"], 420.0);
        run(&c, "diary.clear_meal", json!({ "date": "2026-12-06", "meal": "Spuntino" }));
        assert_eq!(run(&c, "diary.day", json!({ "date": "2026-12-06" }))["totals"]["kcal"], 0.0);
    }

    #[test]
    fn preview_after_matches_design() {
        let c = demo();
        // Aggiungi alimento: yogurt greco 170 g (160 kcal) + banana 120 g (107 kcal) = 267 → dopo 1.587.
        let p = run(&c, "diary.preview", json!({ "date": "2026-12-04", "items": [{ "food_id": 2, "grams": 170 }, { "food_id": 3, "grams": 120 }] }));
        assert_eq!(p["added"]["kcal"], 267.0);
        assert_eq!(p["after"], 1587.0);
        assert_eq!(p["goal_kcal"], 2200.0);
        assert_eq!(p["over"], false);
        let p = run(&c, "diary.preview", json!({ "date": "2026-12-04", "items": [{ "food_id": 2, "grams": 170 }] }));
        assert_eq!(p["after"], 1480.0);
        // Modifica di una voce esistente: la voce attuale esce dal «prima».
        let d = run(&c, "diary.day", json!({ "date": "2026-12-04" }));
        let id = d["meals"][0]["items"][0]["id"].clone();
        let p = run(&c, "diary.preview", json!({ "date": "2026-12-04", "exclude_id": id, "items": [{ "food_id": 2, "grams": 340 }] }));
        assert_eq!(p["after"], 1480.0);
        let big = run(&c, "diary.preview", json!({ "date": "2026-12-04", "items": [{ "food_id": 13, "grams": 2000 }] }));
        assert_eq!(big["over"], true);
        assert_eq!(big["after_fraction"], 1.0);
    }

    #[test]
    fn food_catalog_search_scopes_and_barcode() {
        let c = demo();
        let r = run(&c, "foods.list", json!({ "q": "yogurt" }));
        let names: Vec<&str> = r.as_array().unwrap().iter().map(|x| x["name"].as_str().unwrap()).collect();
        assert_eq!(names, vec!["Yogurt greco", "Yogurt bianco intero", "Yogurt da bere"]);
        assert_eq!(run(&c, "foods.list", json!({ "q": "pollo  petto" })).as_array().unwrap().len(), 1);
        assert_eq!(run(&c, "foods.search", json!({ "q": "zzz" })).as_array().unwrap().len(), 0);
        assert_eq!(run(&c, "foods.list", json!({ "scope": "favorite" })).as_array().unwrap().len(), 0);
        run(&c, "foods.favorite", json!({ "id": 3, "favorite": true }));
        assert_eq!(run(&c, "foods.list", json!({ "scope": "favorite" }))[0]["name"], "Banana");
        let mine = run(&c, "foods.list", json!({ "scope": "mine" }));
        assert!(mine.as_array().unwrap().iter().all(|x| x["custom"] == 1));
        assert!(!run(&c, "foods.recent", json!({})).as_array().unwrap().is_empty());
        assert!(run(&c, "foods.list", json!({ "scope": "recent" })).as_array().unwrap().iter().all(|x| x["uses"].as_i64().unwrap() > 0));
        let y = run(&c, "foods.list", json!({ "q": "yogurt greco" }));
        assert_eq!(y[0]["default_g"], 170.0);
        assert_eq!(y[0]["default_kcal"], 160.0);
        assert_eq!(run(&c, "foods.list", json!({ "q": "pasta di semola" }))[0]["default_kcal"], 323.0);
        assert_eq!(run(&c, "foods.barcode", json!({ "code": "8000000000028" }))["name"], "Yogurt greco");
        assert_eq!(run(&c, "foods.barcode", json!({ "code": "8001234567890" }))["name"], "Fette di segale");
        assert!(run(&c, "foods.barcode", json!({ "code": "123" })).is_null());
        assert!(run(&c, "foods.barcode", json!({ "code": "" })).is_null());
        assert_eq!(run(&c, "foods.sources", json!({}))[0]["online"], false);
    }

    #[test]
    fn recent_without_today_matches_design() {
        // Aggiungi alimento (s2): i recenti senza gli alimenti già registrati oggi sono Banana e Mandorle.
        let c = demo();
        let r = run(&c, "foods.recent", json!({ "limit": 2, "exclude_date": "2026-12-04" }));
        let names: Vec<&str> = r.as_array().unwrap().iter().map(|x| x["name"].as_str().unwrap()).collect();
        assert_eq!(names, vec!["Banana", "Mandorle"]);
        assert_eq!(r[0]["default_g"], 120.0);
        assert_eq!(r[0]["default_kcal"], 107.0);
        assert_eq!(r[1]["default_g"], 20.0);
        assert_eq!(r[1]["default_kcal"], 120.0);
        // Senza esclusione i primi sono quelli di oggi.
        assert_eq!(run(&c, "foods.recent", json!({ "limit": 1 }))[0]["name"], "Fiocchi d’avena");
    }

    #[test]
    fn unknown_barcode_new_food_then_diary() {
        // Codice sconosciuto → «Crea l’alimento» con il codice → scheda → aggiunta a Cena; poi il codice si ritrova.
        let c = demo();
        let code = "8009876543210";
        assert!(run(&c, "foods.barcode", json!({ "code": code })).is_null());
        let id = run(&c, "foods.save", json!({ "name": "Biscotti della casa", "kcal": 450, "protein": 7, "carbs": 68, "fat": 16, "barcode": code, "portion_g": 30 }))["id"].clone();
        assert_eq!(run(&c, "foods.barcode", json!({ "code": code }))["id"], id);
        assert_eq!(run(&c, "foods.list", json!({ "scope": "mine", "q": "biscotti" }))[0]["default_kcal"], 135.0);
        run(&c, "diary.add", json!({ "date": "2026-12-04", "meal": "Spuntino", "time": "17:12", "items": [{ "food_id": id, "grams": 30 }] }));
        let d = run(&c, "diary.day", json!({ "date": "2026-12-04" }));
        assert_eq!(d["totals"]["kcal"], 1455.0);
        assert_eq!(d["meals"][3]["items"][0]["name"], "Biscotti della casa");
        // Usato nel diario: non si cancella più.
        assert_eq!(fails(&c, "foods.delete", json!({ "id": id })), "in_use");
    }

    #[test]
    fn barcode_upca_and_ean13_variants() {
        let c = empty();
        run(&c, "foods.save", json!({ "name": "Biscotti", "kcal": 450, "barcode": "012345678905" }));
        // Il lettore dà l'UPC-A come EAN-13 con lo zero davanti.
        assert_eq!(run(&c, "foods.barcode", json!({ "code": "0012345678905" }))["name"], "Biscotti");
        assert_eq!(run(&c, "foods.barcode", json!({ "code": " 012345678905 " }))["name"], "Biscotti");
        run(&c, "foods.save", json!({ "name": "Cracker", "kcal": 420, "barcode": "9780201379624" }));
        assert_eq!(run(&c, "foods.barcode", json!({ "code": "9780201379624" }))["name"], "Cracker");
    }

    #[test]
    fn custom_food_save_edit_delete() {
        let c = empty();
        let id = run(&c, "foods.save", json!({ "name": "  Biscotti della casa ", "kcal": 450, "protein": 7, "carbs": 68, "fat": 16, "salt": 0.5, "sugar": 20, "saturated": 6, "barcode": "8001234567890", "portion_g": 30 }))["id"].clone();
        let food = run(&c, "foods.get", json!({ "id": id }));
        assert_eq!(food["name"], "Biscotti della casa");
        assert_eq!(food["custom"], 1);
        assert_eq!(food["salt"], 0.5);
        assert_eq!(food["saturated"], 6.0);
        let v = run(&c, "foods.values", json!({ "id": id, "grams": 30 }));
        assert_eq!(v["kcal"], 135.0);
        assert_eq!(v["salt"], 0.15);
        // Modifica: il nome cambia, il codice resta; barcode vuoto = nessun codice.
        run(&c, "foods.save", json!({ "id": id, "name": "Biscotti", "kcal": 400, "barcode": "" }));
        assert!(run(&c, "foods.get", json!({ "id": id }))["barcode"].is_null());
        // Due alimenti senza codice non si scontrano; lo stesso codice due volte sì.
        run(&c, "foods.save", json!({ "name": "Senza codice", "kcal": 10 }));
        run(&c, "foods.save", json!({ "name": "Senza codice 2", "kcal": 10, "barcode": "" }));
        run(&c, "foods.save", json!({ "name": "A", "kcal": 10, "barcode": "111" }));
        assert_eq!(fails(&c, "foods.save", json!({ "name": "B", "kcal": 10, "barcode": "111" })), "duplicate_barcode");
        assert_eq!(fails(&c, "foods.save", json!({ "name": "", "kcal": 10 })), "invalid_argument");
        assert_eq!(fails(&c, "foods.save", json!({ "name": "X", "kcal": -1 })), "invalid_argument");
        assert_eq!(fails(&c, "foods.save", json!({ "name": "X", "kcal": 5000 })), "invalid_argument");
        // Un alimento usato nel diario non si cancella; poi sì.
        run(&c, "diary.add", json!({ "date": "2026-12-05", "meal": "Cena", "items": [{ "food_id": id, "grams": 30 }] }));
        assert_eq!(fails(&c, "foods.delete", json!({ "id": id })), "in_use");
        let e = run(&c, "diary.day", json!({ "date": "2026-12-05" }))["meals"][2]["items"][0]["id"].clone();
        run(&c, "diary.delete", json!({ "id": e }));
        assert_eq!(run(&c, "foods.delete", json!({ "id": id }))["deleted"], true);
        assert_eq!(fails(&c, "foods.get", json!({ "id": id })), "not_found");
    }

    #[test]
    fn recipe_per_serving_and_barcode() {
        let c = demo();
        let id = c.query_row("SELECT id FROM recipes WHERE name = 'Riso e pollo'", [], |r| r.get::<_, i64>(0)).unwrap();
        let r = run(&c, "recipes.get", json!({ "id": id }));
        assert_eq!(r["total"]["grams"], 846.0);
        assert_eq!(r["total"]["kcal"], 1440.0);
        assert_eq!(r["per_serving"]["kcal"], 720.0);
        assert_eq!(r["servings"], 2.0);
        assert_eq!(r["per_serving"]["protein"].as_f64().unwrap().round(), 52.0);
        assert_eq!(r["per_serving"]["carbs"].as_f64().unwrap().round(), 82.0);
        assert_eq!(r["per_serving"]["fat"].as_f64().unwrap().round(), 20.0);
        let ks: Vec<f64> = r["items"].as_array().unwrap().iter().map(|x| x["kcal"].as_f64().unwrap()).collect();
        assert_eq!(ks, vec![700.0, 450.0, 60.0, 230.0]);
        // Zuppa di legumi: 390 kcal a porzione.
        let list = run(&c, "recipes.list", json!({}));
        assert_eq!(list.as_array().unwrap().len(), 2);
        let zuppa = list.as_array().unwrap().iter().find(|x| x["name"] == "Zuppa di legumi").unwrap();
        assert_eq!(zuppa["per_serving"]["kcal"], 390.0);
    }

    #[test]
    fn recipe_create_edit_delete_keeps_linked_food_in_sync() {
        let c = demo();
        // Nuova ricetta: l'alimento «per porzione» compare nel catalogo e si può mettere nel diario.
        let id = run(&c, "recipes.save", json!({ "name": "Pasta e zucchine", "servings": 2, "items": [{ "food_id": 5, "grams": 180 }, { "food_id": 8, "grams": 200 }] }))["id"].clone();
        let r = run(&c, "recipes.get", json!({ "id": id }));
        let fid = r["food_id"].as_i64().unwrap();
        assert_eq!(r["per_serving"]["kcal"], 343.0);
        let food = run(&c, "foods.get", json!({ "id": fid }));
        assert_eq!(food["source"], "Ricetta");
        assert_eq!(food["portion_name"], "porzione");
        run(&c, "diary.add", json!({ "date": "2026-12-07", "meal": "Pranzo", "items": [{ "food_id": fid, "grams": food["portion_g"] }] }));
        let before = run(&c, "diary.day", json!({ "date": "2026-12-07" }))["totals"]["kcal"].as_f64().unwrap();
        assert_eq!(before, r["per_serving"]["kcal"].as_f64().unwrap());
        // Cambio le porzioni a 1 con la stessa lista: l'alimento già nel diario si aggiorna, non resta con i valori vecchi.
        run(&c, "recipes.save", json!({ "id": id, "name": "Pasta e zucchine (rev.)", "servings": 1, "items": [{ "food_id": 5, "grams": 90 }, { "food_id": 8, "grams": 100 }] }));
        let food = run(&c, "foods.get", json!({ "id": fid }));
        assert_eq!(food["name"], "Pasta e zucchine (rev.)");
        assert_eq!(food["portion_g"], 190.0);
        let r2 = run(&c, "recipes.get", json!({ "id": id }));
        assert_eq!(r2["per_serving"]["kcal"], (359.0_f64 * 0.9 + 20.0).round());
        // Cancellando la ricetta, l'alimento usato nel diario resta (ma non è più legato).
        run(&c, "recipes.delete", json!({ "id": id }));
        assert_eq!(fails(&c, "recipes.get", json!({ "id": id })), "not_found");
        assert!(run(&c, "foods.get", json!({ "id": fid }))["recipe_id"].is_null());
        // Una ricetta mai usata si porta via anche il suo alimento.
        let id2 = run(&c, "recipes.save", json!({ "name": "Prova", "servings": 1, "items": [{ "food_id": 3, "grams": 100 }] }))["id"].clone();
        let fid2 = run(&c, "recipes.get", json!({ "id": id2 }))["food_id"].as_i64().unwrap();
        run(&c, "recipes.delete", json!({ "id": id2 }));
        assert_eq!(fails(&c, "foods.get", json!({ "id": fid2 })), "not_found");
    }

    #[test]
    fn recipe_preview_matches_saved_values() {
        let c = demo();
        let p = run(&c, "recipes.preview", json!({ "servings": 2, "items": [{ "food_id": 11, "grams": 200 }, { "food_id": 6, "grams": 320 }, { "food_id": 8, "grams": 300 }, { "food_id": 7, "grams": 26 }] }));
        assert_eq!(p["total"]["kcal"], 1440.0);
        assert_eq!(p["per_serving"]["kcal"], 720.0);
        assert_eq!(p["per_serving"]["grams"], 423.0);
        // Una porzione sola e nessun ingrediente: tutto a zero, senza errori.
        let z = run(&c, "recipes.preview", json!({ "servings": 1, "items": [] }));
        assert_eq!(z["per_serving"]["kcal"], 0.0);
        assert_eq!(fails(&c, "recipes.preview", json!({ "servings": 0, "items": [] })), "invalid_argument");
        assert_eq!(fails(&c, "recipes.preview", json!({ "servings": 1, "items": [{ "food_id": 9999, "grams": 1 }] })), "not_found");
    }

    #[test]
    fn recipe_validation() {
        let c = demo();
        assert_eq!(fails(&c, "recipes.save", json!({ "name": "", "servings": 1, "items": [{ "food_id": 3, "grams": 100 }] })), "invalid_argument");
        assert_eq!(fails(&c, "recipes.save", json!({ "name": "X", "servings": 0, "items": [{ "food_id": 3, "grams": 100 }] })), "invalid_argument");
        assert_eq!(fails(&c, "recipes.save", json!({ "name": "X", "servings": 1, "items": [] })), "invalid_argument");
        assert_eq!(fails(&c, "recipes.save", json!({ "name": "X", "servings": 1, "items": [{ "food_id": 3, "grams": -5 }] })), "invalid_argument");
    }

    #[test]
    fn saved_meals_list_apply_and_save_day() {
        let c = demo();
        let l = run(&c, "meals.list", json!({}));
        let order: Vec<&str> = l.as_array().unwrap().iter().map(|x| x["name"].as_str().unwrap()).collect();
        assert_eq!(order, vec!["Colazione solita", "Spuntino", "Pane e mela"]);
        let m = l.as_array().unwrap().iter().find(|x| x["name"] == "Colazione solita").unwrap();
        assert_eq!(m["kcal"], 420.0);
        assert_eq!(m["names"], json!(["Yogurt greco", "Fiocchi d’avena", "Mirtilli"]));
        let sp = l.as_array().unwrap().iter().find(|x| x["name"] == "Spuntino").unwrap();
        assert_eq!(sp["kcal"], 227.0);
        assert_eq!(l.as_array().unwrap().iter().find(|x| x["name"] == "Pane e mela").unwrap()["kcal"], 180.0);
        // Modifica di un pasto salvato: nome e alimenti cambiano, l'id resta.
        let sid = run(&c, "meals.save", json!({ "id": sp["id"], "name": "Spuntino salato", "items": [{ "food_id": 18, "grams": 20 }] }));
        assert_eq!(sid["id"], sp["id"]);
        let g = run(&c, "meals.get", json!({ "id": sp["id"] }));
        assert_eq!((g["name"].as_str(), g["items"].as_array().unwrap().len()), (Some("Spuntino salato"), 1));
        assert_eq!(fails(&c, "meals.save", json!({ "id": 9999, "name": "x", "items": [{ "food_id": 18, "grams": 20 }] })), "not_found");
        run(&c, "meals.save", json!({ "id": sp["id"], "name": "Spuntino", "items": sp["items"] }));
        let r = run(&c, "meals.add_to_diary", json!({ "id": m["id"], "date": "2026-12-08", "meal": "Colazione", "time": "08:00" }));
        assert_eq!(r["count"], 3);
        assert_eq!(run(&c, "diary.day", json!({ "date": "2026-12-08" }))["meals"][0]["kcal"], 420.0);
        // «Salva i pasti di oggi»: un pasto salvato per ogni pasto registrato, i previsti no.
        let n = run(&c, "meals.save_day", json!({ "date": "2026-12-04" }));
        assert_eq!(n["saved"], 2);
        let names: Vec<String> = run(&c, "meals.list", json!({})).as_array().unwrap().iter().map(|x| x["name"].as_str().unwrap().to_string()).collect();
        assert!(names.contains(&"Colazione del 4 dic".to_string()) && names.contains(&"Pranzo del 4 dic".to_string()));
        assert!(!names.contains(&"Cena del 4 dic".to_string()));
        // Salva, rinomina, cancella.
        let id = run(&c, "meals.save", json!({ "name": "Mio", "items": [{ "food_id": 3, "grams": 100 }] }))["id"].clone();
        run(&c, "meals.rename", json!({ "id": id, "name": "Mio 2" }));
        assert_eq!(run(&c, "meals.get", json!({ "id": id }))["name"], "Mio 2");
        run(&c, "meals.delete", json!({ "id": id }));
        assert_eq!(fails(&c, "meals.get", json!({ "id": id })), "not_found");
        assert_eq!(fails(&c, "meals.save", json!({ "name": " ", "items": [{ "food_id": 3, "grams": 100 }] })), "invalid_argument");
        assert_eq!(fails(&c, "meals.save", json!({ "name": "Vuoto", "items": [] })), "invalid_argument");
    }

    #[test]
    fn saved_meal_skips_deleted_food() {
        let c = empty();
        let a = run(&c, "foods.save", json!({ "name": "A", "kcal": 100 }))["id"].clone();
        let b = run(&c, "foods.save", json!({ "name": "B", "kcal": 100 }))["id"].clone();
        let id = run(&c, "meals.save", json!({ "name": "AB", "items": [{ "food_id": a, "grams": 100 }, { "food_id": b, "grams": 100 }] }))["id"].clone();
        run(&c, "foods.delete", json!({ "id": b }));
        assert_eq!(run(&c, "meals.get", json!({ "id": id }))["kcal"], 100.0);
        assert_eq!(run(&c, "meals.add_to_diary", json!({ "id": id, "date": "2026-12-08", "meal": "Cena" }))["count"], 1);
    }

    #[test]
    fn goals_profile_and_visibility() {
        let c = demo();
        let g = run(&c, "goals.get", json!({ "date": "2026-12-04" }));
        assert_eq!(g["kcal"], 2200.0);
        assert_eq!(g["visible"], "kcal,macros,bars");
        run(&c, "goals.set", json!({ "date_from": "2026-12-05", "kcal": 2300, "protein": 140, "carbs": 260, "fat": 75, "visible": "kcal,macros,weight" }));
        assert_eq!(run(&c, "goals.get", json!({ "date": "2026-12-05" }))["kcal"], 2300.0);
        assert_eq!(run(&c, "goals.get", json!({ "date": "2026-12-04" }))["kcal"], 2200.0);
        assert_eq!(run(&c, "diary.day", json!({ "date": "2026-12-05" }))["goal"]["visible"], "kcal,macros,weight");
        assert_eq!(fails(&c, "goals.set", json!({ "date_from": "2026-12-05", "kcal": 100, "protein": 1, "carbs": 1, "fat": 1 })), "invalid_argument");
        assert_eq!(fails(&c, "goals.set", json!({ "date_from": "2026-12-05", "kcal": 2000, "protein": -1, "carbs": 1, "fat": 1 })), "invalid_argument");
        let empty = empty();
        assert!(run(&empty, "goals.get", json!({ "date": "2026-12-04" })).is_null());
        // Profilo.
        assert_eq!(run(&c, "profile.get", json!({}))["height_cm"], 178.0);
        run(&c, "profile.set", json!({ "height_cm": 180, "birth_year": 1990, "sex": "F", "activity": 1.4, "weekly_change_kg": 0 }));
        assert_eq!(run(&c, "profile.get", json!({}))["sex"], "F");
        assert_eq!(fails(&c, "profile.set", json!({ "height_cm": 20 })), "invalid_argument");
        assert_eq!(fails(&c, "profile.set", json!({ "sex": "X" })), "invalid_argument");
        assert_eq!(fails(&c, "profile.set", json!({ "birth_year": 1800 })), "invalid_argument");
        assert!(run(&empty, "profile.get", json!({})).is_null());
    }

    #[test]
    fn energy_from_profile_and_weight() {
        let c = demo();
        // Mifflin–St Jeor: 10·78 + 6,25·178 − 5·30 + 5 = 1.747,5 → 1.748; × 1,55 = 2.708,6 → 2.709.
        let e = run(&c, "energy", json!({ "date": "2026-12-04" }));
        assert_eq!(e["weight_kg"], 78.0);
        assert_eq!(e["bmr"], 1748.0);
        assert_eq!(e["tdee"], 2709.0);
        assert_eq!(e["delta_kcal"], -275.0);
        assert_eq!(e["target_kcal"], 2434.0);
        // Con un peso scelto a mano e senza profilo completo.
        assert_eq!(run(&c, "energy", json!({ "date": "2026-12-04", "weight_kg": 70 }))["bmr"], 1668.0);
        let e2 = empty();
        assert!(run(&e2, "energy", json!({ "date": "2026-12-04" })).is_null());
        run(&e2, "profile.set", json!({ "height_cm": 170, "birth_year": 1990, "sex": "F", "activity": 1.2 }));
        assert!(run(&e2, "energy", json!({ "date": "2026-12-04" })).is_null());
        assert!(run(&e2, "energy", json!({ "date": "2026-12-04", "weight_kg": 60 }))["tdee"].as_f64().unwrap() > 1000.0);
    }

    #[test]
    fn week_matches_design_chart_and_estimate() {
        let c = demo();
        let w = run(&c, "week", json!({ "date": "2026-12-04" }));
        let k: Vec<f64> = w["days"].as_array().unwrap().iter().map(|d| d["kcal"].as_f64().unwrap()).collect();
        assert_eq!(k, vec![2100.0, 2350.0, 2050.0, 2180.0, 2240.0, 2120.0, 1320.0]);
        assert_eq!(w["days"][0]["date"], "2026-11-28");
        assert_eq!(w["logged_days"], 7);
        assert_eq!(w["energy"]["delta_kcal"], -275.0);
        let e = &w["estimate"];
        assert_eq!(e["enough"], true);
        assert_eq!(e["complete_days"], 6);
        assert_eq!(e["average_kcal"], 2173.0);
        assert_eq!(e["weekly_kcal"], 1925.0);
        assert_eq!(e["delta_kcal"], -275.0);
        assert_eq!(e["expenditure_kcal"], 2448.0);
    }

    #[test]
    fn week_estimate_needs_data() {
        let c = empty();
        let w = run(&c, "week", json!({ "date": "2026-12-04" }));
        assert_eq!(w["estimate"]["enough"], false);
        assert_eq!(w["logged_days"], 0);
        assert_eq!(w["average_kcal"], 0.0);
        assert!(w["goal"].is_null());
        assert_eq!(fails(&c, "week", json!({ "date": "ieri" })), "invalid_argument");
    }

    #[test]
    fn plan_off_import_log_and_swap() {
        let c = demo();
        let p = run(&c, "plan.get", json!({ "date": "2026-12-04" }));
        assert_eq!(p["enabled"], false);
        assert_eq!(p["author"], "Studio A");
        assert_eq!(p["share_diary"], false);
        assert_eq!(p["items"].as_array().unwrap().len(), 4);
        assert_eq!(p["items"][0]["name"], "Pesce bianco");
        assert_eq!(run(&c, "plan.get", json!({ "date": "2026-12-04", "scope": "week" }))["items"].as_array().unwrap().len(), 10);
        run(&c, "plan.set_enabled", json!({ "enabled": true }));
        assert_eq!(run(&c, "plan.get", json!({ "date": "2026-12-04" }))["enabled"], true);
        run(&c, "plan.set_share", json!({ "share": true }));
        assert_eq!(run(&c, "plan.get", json!({ "date": "2026-12-04" }))["share_diary"], true);
        // «Cambia un alimento»: pesce → salmone, 150 g.
        let id = p["items"][0]["id"].clone();
        run(&c, "plan.swap", json!({ "id": id, "food_id": 10, "grams": 150 }));
        let p2 = run(&c, "plan.get", json!({ "date": "2026-12-04" }));
        assert_eq!(p2["items"][0]["name"], "Salmone");
        assert_eq!(p2["items"][0]["grams"], 150.0);
        // «Registra nel diario»: i previsti diventano registrati e il totale sale.
        let r = run(&c, "plan.log", json!({ "date": "2026-12-04", "meal": "Cena" }));
        assert_eq!(r["logged"], 4);
        let d = run(&c, "diary.day", json!({ "date": "2026-12-04" }));
        assert_eq!(d["meals"][2]["planned"], false);
        assert_eq!(d["logged_meals"], 3);
        assert!(d["totals"]["kcal"].as_f64().unwrap() > 1320.0);
        assert_eq!(d["planned_kcal"], 0.0);
        assert_eq!(d["meals"][2]["items"].as_array().unwrap().len(), 4);
    }

    #[test]
    fn plan_import_replaces_and_skips_unknown_foods() {
        let c = demo();
        let r = run(&c, "plan.import", json!({ "author": "Dott.ssa Rossi", "updated": "2026-12-07", "items": [
            { "date": "2026-12-08", "meal": "Pranzo", "time": "13:00", "name": "Pasta di semola", "grams": 80 },
            { "date": "2026-12-08", "meal": "Pranzo", "name": "quinoa rossa", "grams": 60 }] }));
        assert_eq!(r["count"], 2);
        let p = run(&c, "plan.get", json!({ "date": "2026-12-08" }));
        assert_eq!(p["enabled"], true);
        assert_eq!(p["author"], "Dott.ssa Rossi");
        assert_eq!(p["items"].as_array().unwrap().len(), 2);
        assert_eq!(run(&c, "plan.get", json!({ "date": "2026-12-04" }))["items"].as_array().unwrap().len(), 0);
        // L'alimento senza corrispondenza nel catalogo non si registra e viene segnalato.
        let l = run(&c, "plan.log", json!({ "date": "2026-12-08" }));
        assert_eq!(l["logged"], 1);
        assert_eq!(l["skipped"], json!(["quinoa rossa"]));
        assert_eq!(fails(&c, "plan.import", json!({ "author": "X", "items": [] })), "invalid_argument");
        assert_eq!(fails(&c, "plan.import", json!({ "author": "X", "items": [{ "date": "x", "meal": "Cena", "name": "A", "grams": 1 }] })), "invalid_argument");
        // Piano mai importato: spento e vuoto.
        let e = empty();
        let p = run(&e, "plan.get", json!({ "date": "2026-12-04" }));
        assert_eq!(p["enabled"], false);
        assert_eq!(p["has_plan"], false);
    }

    #[test]
    fn plan_and_goals_record_who_wrote_them() {
        let c = demo();
        let items = json!([{ "date": "2026-12-08", "meal": "Pranzo", "name": "Pasta di semola", "grams": 80 },
            { "date": "2026-12-09", "meal": "Cena", "name": "Alimento inventato", "grams": 50 }]);
        // L'anteprima dice cosa sostituisce e cosa non trova, e non scrive.
        let p = run(&c, "plan.import", json!({ "author": "La tua IA (Claude)", "written_by": "Claude", "preview": true, "items": items }));
        assert_eq!((p["previous_author"].clone(), p["replaced"].clone(), p["days"].clone()), (json!("Studio A"), json!(10), json!(2)));
        assert_eq!(p["unknown"], json!(["Alimento inventato"]));
        assert!(run(&c, "plan.get", json!({ "date": "2026-12-04" }))["written_by"].is_null());
        run(&c, "plan.import", json!({ "author": "La tua IA (Claude)", "written_by": "Claude", "items": items }));
        let g = run(&c, "plan.get", json!({ "date": "2026-12-08" }));
        assert_eq!((g["written_by"].as_str(), g["review"].as_str(), g["author"].as_str()), (Some("Claude"), Some("unreviewed"), Some("La tua IA (Claude)")));
        // Un piano importato dalla persona (file del nutrizionista) non ha il segno.
        run(&c, "plan.import", json!({ "author": "Studio B", "items": items }));
        assert!(run(&c, "plan.get", json!({ "date": "2026-12-08" }))["written_by"].is_null());
        // Obiettivi: chi scrive per ultimo.
        let goal = json!({ "date_from": "2026-12-05", "kcal": 2300, "protein": 140, "carbs": 260, "fat": 75 });
        let mut by_ai = goal.clone();
        by_ai["written_by"] = json!("Claude");
        run(&c, "goals.set", by_ai);
        assert_eq!(run(&c, "goals.get", json!({ "date": "2026-12-05" }))["written_by"], "Claude");
        // Cambiare solo che cosa si vede, anche in un altro giorno, non toglie il segno.
        let mut look = goal.clone();
        look["visible"] = json!("kcal");
        run(&c, "goals.set", look.clone());
        look["date_from"] = json!("2026-12-07");
        run(&c, "goals.set", look);
        assert_eq!(run(&c, "goals.get", json!({ "date": "2026-12-07" }))["written_by"], "Claude");
        // Numeri diversi dalla persona: l'obiettivo è suo.
        let mut mine = goal.clone();
        mine["kcal"] = json!(2250);
        run(&c, "goals.set", mine);
        let g = run(&c, "goals.get", json!({ "date": "2026-12-05" }));
        assert!(g["written_by"].is_null() && g["review"] == "unreviewed", "{g}");
    }

    /// Cambiare che cosa si vede non tocca i numeri, il segno di chi li ha scritti né il programma per giorno.
    #[test]
    fn what_is_shown_changes_alone() {
        let c = empty();
        let look = |day: &str, on: Value, off: Value| run(&c, "goals.change", json!({ "date_from": day, "on": on, "off": off }))["saved"].clone();
        assert_eq!(look("2026-12-05", json!(["weight"]), json!([])), json!(false), "senza obiettivi non se ne inventano");
        run(&c, "goals.set", json!({ "date_from": "2026-12-01", "kcal": 2345, "protein": 151, "carbs": 260, "fat": 77, "visible": "kcal,macros", "written_by": "Claude" }));
        c.execute("INSERT INTO goal_days (date_from, weekday, kcal, protein, carbs, fat) VALUES ('2026-12-01', 6, 2600, 151, 320, 80)", []).unwrap();
        assert_eq!(look("2026-12-05", json!(["weight"]), json!(["macros"])), json!(true));
        let g = |day: &str| run(&c, "goals.get", json!({ "date": day }));
        let sat = g("2026-12-05"); // un sabato
        assert_eq!((sat["date_from"].as_str(), sat["visible"].as_str(), sat["written_by"].as_str(), sat["kcal"].as_f64(), sat["base"]["kcal"].as_f64()), (Some("2026-12-05"), Some("kcal,weight"), Some("Claude"), Some(2600.0), Some(2345.0)));
        assert_eq!(g("2026-12-04")["visible"], "kcal,macros", "i giorni passati restano");
        look("2026-12-05", json!([]), json!(["kcal"]));
        assert_eq!((g("2026-12-05")["visible"].clone(), g("2026-12-06")["fat"].clone()), (json!("weight"), json!(77.0)));
        assert_eq!(fails(&c, "goals.change", json!({ "date_from": "2026-12-05", "on": ["altro"], "off": [] })), "invalid_argument");
        // Un archivio delle prime versioni: i tre nutrienti contano come uno.
        run(&c, "goals.set", json!({ "date_from": "2026-12-08", "kcal": 2000, "protein": 100, "carbs": 250, "fat": 65, "visible": "kcal,protein,carbs,fat" }));
        look("2026-12-08", json!(["bars"]), json!([]));
        assert_eq!(g("2026-12-08")["visible"], "kcal,macros,bars");
    }

    /// Un numero toccato: gli altri sono quelli in vigore. Il programma per giorno segue la regola di `goals.set`.
    #[test]
    fn only_the_touched_number_changes() {
        let c = empty();
        run(&c, "goals.set", json!({ "date_from": "2026-12-01", "kcal": 2345, "protein": 151, "carbs": 260, "fat": 77, "visible": "kcal,macros", "written_by": "Claude" }));
        c.execute("INSERT INTO goal_days (date_from, weekday, kcal, protein, carbs, fat) VALUES ('2026-12-01', 6, 2600, 151, 320, 80)", []).unwrap();
        let days = |from: &str| c.query_row("SELECT COUNT(*) FROM goal_days WHERE date_from = ?1", [from], |r| r.get::<_, i64>(0)).unwrap();
        let set = |mut a: Value| { a["on"] = json!([]); a["off"] = json!([]); run(&c, "goals.change", a) };
        // Lo stesso numero di adesso (un sabato): niente cambia, il programma resta.
        set(json!({ "date_from": "2026-12-05", "kcal": 2600 }));
        let g = run(&c, "goals.get", json!({ "date": "2026-12-05" }));
        assert_eq!((g["kcal"].as_f64(), g["base"]["kcal"].as_f64(), g["written_by"].as_str(), days("2026-12-05")), (Some(2600.0), Some(2345.0), Some("Claude"), 1));
        // Un numero diverso: gli altri tre restano, l'obiettivo è della persona e il programma non vale più.
        set(json!({ "date_from": "2026-12-06", "kcal": 2100 }));
        let g = run(&c, "goals.get", json!({ "date": "2026-12-06" }));
        assert_eq!((g["kcal"].as_f64(), g["protein"].as_f64(), g["carbs"].as_f64(), g["fat"].as_f64(), g["visible"].as_str()), (Some(2100.0), Some(151.0), Some(260.0), Some(77.0), Some("kcal,macros")));
        assert!(g["written_by"].is_null() && days("2026-12-06") == 0, "{g}");
        assert_eq!(fails(&c, "goals.change", json!({ "date_from": "2026-12-06", "kcal": 100, "on": [], "off": [] })), "invalid_argument");
        assert_eq!(run(&c, "goals.get", json!({ "date": "2026-12-06" }))["kcal"], 2100.0);
    }

    #[test]
    fn summary_for_today_unchanged() {
        let c = demo();
        let s = dispatch(&c, "system.summaries", &json!({ "date": "2026-12-04" })).unwrap();
        assert_eq!(s["nutrition"]["kcal"], 1320.0);
        assert_eq!(s["nutrition"]["goal_kcal"], 2200.0);
        assert_eq!(s["nutrition"]["meals"].as_array().unwrap().len(), 3);
    }

    #[test]
    fn wrong_ids_and_values_are_refused() {
        let conn = crate::store::open(":memory:").unwrap();
        let run = |cmd: &str, a: Value| crate::dispatch(&conn, cmd, &a);
        for (cmd, a) in [
            ("nutrition.foods.favorite", json!({ "id": 999 })),
            ("nutrition.diary.update", json!({ "id": 999, "grams": 10 })),
            ("nutrition.diary.delete", json!({ "id": 999 })),
            ("nutrition.diary.clear_meal", json!({ "date": "ieri", "meal": "Cena" })),
            ("nutrition.meals.save", json!({ "name": "X", "items": [{ "food_id": 999, "grams": 10 }] })),
            ("nutrition.meals.rename", json!({ "id": 999, "name": "X" })),
            ("nutrition.meals.delete", json!({ "id": 999 })),
            ("nutrition.foods.save", json!({ "id": 999, "name": "X", "kcal": 1 })),
            ("nutrition.recipes.delete", json!({ "id": 999 })),
            ("nutrition.profile.set", json!({ "activity": 9 })),
            ("nutrition.profile.set", json!({ "weekly_change_kg": -5 })),
        ] {
            assert!(run(cmd, a.clone()).is_err(), "{cmd} {a}");
        }
    }

    #[test]
    fn logging_the_plan_twice_does_not_double_the_meals() {
        let conn = crate::store::open(":memory:").unwrap();
        let run = |cmd: &str, a: Value| crate::dispatch(&conn, cmd, &a).unwrap();
        let id = run("nutrition.foods.save", json!({ "name": "Riso", "kcal": 350 }))["id"].clone();
        run("nutrition.plan.import", json!({ "author": "Studio", "items": [{ "date": "2026-12-04", "meal": "Cena", "name": "Riso", "grams": 80 }] }));
        assert_eq!(run("nutrition.plan.log", json!({ "date": "2026-12-04" }))["logged"], 1);
        assert_eq!(run("nutrition.plan.log", json!({ "date": "2026-12-04" }))["logged"], 0);
        let day = run("nutrition.diary.day", json!({ "date": "2026-12-04" }));
        assert_eq!(day["totals"]["kcal"], 280.0, "{id}");
    }

    #[test]
    fn barcodes_are_stored_as_digits_and_stay_unique() {
        let conn = crate::store::open(":memory:").unwrap();
        let save = |name: &str, code: &str| crate::dispatch(&conn, "nutrition.foods.save", &json!({ "name": name, "kcal": 100, "barcode": code }));
        save("A", "0 12345 67890 5").unwrap();
        assert_eq!(crate::dispatch(&conn, "nutrition.foods.barcode", &json!({ "code": "012345678905" })).unwrap()["name"], "A");
        // Lo stesso UPC scritto come EAN-13 è lo stesso prodotto.
        assert!(save("B", "012345678905").is_err());
        assert!(save("D", "ciao").is_err());
    }

    #[test]
    fn preview_reports_without_writing() {
        let conn = crate::store::open(":memory:").unwrap();
        let run = |cmd: &str, a: Value| crate::dispatch(&conn, cmd, &a).unwrap();
        let plan = json!({ "author": "Studio", "preview": true, "items": [{ "date": "2026-12-04", "meal": "Cena", "name": "Orzo", "grams": 80 }] });
        let p = run("nutrition.plan.import", plan);
        assert_eq!((p["count"].clone(), p["unknown"][0].clone()), (json!(1), json!("Orzo")));
        assert_eq!((p["saved"].clone(), p["preview"].clone()), (json!(false), json!(true)));
        assert_eq!(run("nutrition.plan.get", json!({ "date": "2026-12-04" }))["has_plan"], false);
        let id = run("nutrition.foods.save", json!({ "name": "Riso", "kcal": 350 }))["id"].clone();
        run("nutrition.diary.add", json!({ "date": "2026-12-04", "meal": "Cena", "items": [{ "food_id": id, "grams": 80 }] }));
        assert_eq!(run("nutrition.diary.clear_meal", json!({ "date": "2026-12-04", "meal": "Cena", "preview": true }))["deleted"], 1);
        assert_eq!(run("nutrition.diary.copy_meal", json!({ "from": "2026-12-04", "to": "2026-12-05", "meal": "Cena", "preview": true }))["copied"], 1);
        assert_eq!(run("nutrition.diary.day", json!({ "date": "2026-12-04" }))["totals"]["kcal"], 280.0);
        assert_eq!(run("nutrition.diary.day", json!({ "date": "2026-12-05" }))["totals"]["kcal"], 0.0);
    }

    // ----- Stati della voce, riscrittura della giornata, nome cancellabile (dati inventati) -----

    fn status_food(c: &rusqlite::Connection) -> Value {
        run(
            c,
            "foods.save",
            json!({ "name": "Prova", "kcal": 200, "protein": 10, "carbs": 20, "fat": 5 }),
        )["id"]
            .clone()
    }

    #[test]
    fn only_eaten_entries_count_in_the_totals() {
        let c = empty();
        let food = status_food(&c);
        for status in [
            "planned",
            "eaten",
            "skipped",
            "shared",
            "discarded",
            "leftover",
        ] {
            run(
                &c,
                "diary.add",
                json!({ "date": "2027-01-04", "meal": "Pranzo", "status": status,
                "items": [{ "food_id": food, "grams": 100 }] }),
            );
        }
        run(
            &c,
            "diary.quick_save",
            json!({ "date": "2027-01-04", "meal": "Cena", "label": "Previsto fuori", "kcal": 500, "status": "planned" }),
        );
        run(
            &c,
            "diary.quick_save",
            json!({ "date": "2027-01-04", "meal": "Cena", "label": "Saltato", "kcal": 300, "status": "skipped" }),
        );
        let d = run(&c, "diary.day", json!({ "date": "2027-01-04" }));
        assert_eq!(d["totals"]["kcal"], 200.0);
        assert_eq!(d["totals"]["protein"], 10.0);
        assert_eq!(d["planned_kcal"], 700.0);
        assert_eq!(d["planned_totals"]["count"], 2);
        assert_eq!(d["status_totals"]["eaten"]["count"], 1);
        assert_eq!(d["status_totals"]["leftover"]["kcal"], 200.0);
        assert_eq!(d["logged_meals"], 1);
        let lunch = &d["meals"][1];
        assert_eq!(
            (
                lunch["eaten_kcal"].clone(),
                lunch["planned_kcal"].clone(),
                lunch["other_kcal"].clone()
            ),
            (json!(200.0), json!(200.0), json!(800.0))
        );
        // Il legacy resta: previsto = planned 1, tutto il resto 0, pasto non «planned» se c'è altro.
        assert_eq!(lunch["planned"], false);
        assert!(lunch["items"]
            .as_array()
            .unwrap()
            .iter()
            .all(|x| (x["status"] == "planned") == (x["planned"] == 1)));
        // Cruscotto e abitudini vedono solo il mangiato.
        let dash = run(&c, "dashboard.get", json!({ "date": "2027-01-04" }));
        assert_eq!(dash["week"][0]["kcal"], 200.0);
    }

    #[test]
    fn status_transitions_and_legacy_planned() {
        let c = empty();
        let food = status_food(&c);
        let id = run(
            &c,
            "diary.add",
            json!({ "date": "2027-01-04", "meal": "Cena", "planned": true,
            "items": [{ "food_id": food, "grams": 100 }] }),
        )["ids"][0]
            .clone();
        assert_eq!(
            run(&c, "diary.entry", json!({ "id": id }))["status"],
            "planned"
        );
        // planned:false registra ciò che era previsto, come faceva l'interfaccia.
        run(&c, "diary.update", json!({ "id": id, "planned": false }));
        assert_eq!(
            run(&c, "diary.day", json!({ "date": "2027-01-04" }))["totals"]["kcal"],
            200.0
        );
        run(
            &c,
            "diary.update",
            json!({ "id": id, "status": "leftover" }),
        );
        assert_eq!(
            run(&c, "diary.day", json!({ "date": "2027-01-04" }))["totals"]["kcal"],
            0.0
        );
        // planned:false non resuscita una voce avanzata in mangiata: serve dirlo.
        run(&c, "diary.update", json!({ "id": id, "planned": false }));
        assert_eq!(
            run(&c, "diary.entry", json!({ "id": id }))["status"],
            "leftover"
        );
        run(&c, "diary.update", json!({ "id": id, "status": "eaten" }));
        assert_eq!(
            run(&c, "diary.day", json!({ "date": "2027-01-04" }))["totals"]["kcal"],
            200.0
        );
        assert_eq!(
            fails(&c, "diary.update", json!({ "id": id, "status": "forse" })),
            "invalid_argument"
        );
        assert_eq!(
            fails(
                &c,
                "diary.update",
                json!({ "id": id, "status": "eaten", "planned": true })
            ),
            "invalid_argument"
        );
        assert_eq!(
            fails(
                &c,
                "diary.add",
                json!({ "date": "2027-01-04", "meal": "Cena", "status": "planned", "planned": false,
            "items": [{ "food_id": food, "grams": 10 }] })
            ),
            "invalid_argument"
        );
    }

    #[test]
    fn quick_label_absent_keeps_null_or_empty_clears() {
        let c = empty();
        let q = run(
            &c,
            "diary.quick_save",
            json!({ "date": "2027-01-04", "meal": "Pranzo", "label": "Pizza", "kcal": 600 }),
        );
        let qid = q["id"].as_i64().unwrap();
        // Omissione: il nome resta.
        run(
            &c,
            "diary.quick_save",
            json!({ "id": qid, "date": "2027-01-04", "meal": "Pranzo", "kcal": 650 }),
        );
        assert_eq!(
            run(&c, "diary.quick_get", json!({ "id": qid }))["label"],
            "Pizza"
        );
        // Vuoto esplicito: il nome si cancella.
        run(
            &c,
            "diary.quick_save",
            json!({ "id": qid, "date": "2027-01-04", "meal": "Pranzo", "label": "", "kcal": 650 }),
        );
        assert!(run(&c, "diary.quick_get", json!({ "id": qid }))["label"].is_null());
        // Di nuovo un nome, poi null da diary.update (id negativo).
        run(
            &c,
            "diary.update",
            json!({ "id": -qid, "label": "Pizza al bar" }),
        );
        assert_eq!(
            run(&c, "diary.entry", json!({ "id": -qid }))["label"],
            "Pizza al bar"
        );
        run(&c, "diary.update", json!({ "id": -qid, "label": null }));
        let e = run(&c, "diary.entry", json!({ "id": -qid }));
        assert!(e["label"].is_null());
        assert_eq!(e["name"], "Traccia veloce");
        // Una voce veloce può essere prevista e poi mangiata, come le altre.
        run(
            &c,
            "diary.update",
            json!({ "id": -qid, "status": "planned" }),
        );
        assert_eq!(
            run(&c, "diary.day", json!({ "date": "2027-01-04" }))["totals"]["kcal"],
            0.0
        );
        run(&c, "diary.update", json!({ "id": -qid, "planned": false }));
        assert_eq!(
            run(&c, "diary.day", json!({ "date": "2027-01-04" }))["totals"]["kcal"],
            650.0
        );
    }

    #[test]
    fn copy_meal_copies_only_what_was_eaten() {
        let c = empty();
        let food = status_food(&c);
        run(
            &c,
            "diary.add",
            json!({ "date": "2027-01-04", "meal": "Pranzo", "items": [{ "food_id": food, "grams": 100 }] }),
        );
        run(
            &c,
            "diary.add",
            json!({ "date": "2027-01-04", "meal": "Pranzo", "status": "skipped", "items": [{ "food_id": food, "grams": 50 }] }),
        );
        run(
            &c,
            "diary.quick_save",
            json!({ "date": "2027-01-04", "meal": "Pranzo", "kcal": 100, "status": "leftover" }),
        );
        let r = run(
            &c,
            "diary.copy_meal",
            json!({ "from": "2027-01-04", "to": "2027-01-05", "meal": "Pranzo", "status": "planned" }),
        );
        assert_eq!(r["copied"], 1);
        let d = run(&c, "diary.day", json!({ "date": "2027-01-05" }));
        assert_eq!(
            (d["totals"]["kcal"].clone(), d["planned_kcal"].clone()),
            (json!(0.0), json!(200.0))
        );
    }

    #[test]
    fn rewrite_day_preview_write_and_atomic_undo() {
        let c = empty();
        let food = status_food(&c);
        let keep = run(&c, "diary.add", json!({ "date": "2027-01-04", "meal": "Pranzo", "items": [{ "food_id": food, "grams": 100 }] }))["ids"][0].clone();
        let drop = run(&c, "diary.add", json!({ "date": "2027-01-04", "meal": "Cena", "items": [{ "food_id": food, "grams": 100 }] }))["ids"][0].clone();
        let entries = json!([
            { "id": keep, "grams": 150, "status": "eaten" },
            { "meal": "Cena", "label": "Fuori", "kcal": 400, "status": "eaten" },
            { "meal": "Spuntino", "food_id": food, "grams": 50, "status": "leftover" }
        ]);
        // Anteprima: differenza chiara, nulla scritto.
        let p = run(
            &c,
            "diary.rewrite_day",
            json!({ "date": "2027-01-04", "entries": entries, "preview": true }),
        );
        assert_eq!(p["saved"], false);
        assert_eq!(p["diff"]["removed"][0]["id"], drop);
        assert_eq!(
            p["diff"]["changed"][0]["fields"]["grams"],
            json!({ "from": 100.0, "to": 150.0 })
        );
        assert_eq!(p["diff"]["added"].as_array().unwrap().len(), 2);
        assert_eq!(p["before"]["totals"]["kcal"], 400.0);
        assert_eq!(p["after"]["totals"]["kcal"], 700.0);
        assert_eq!(
            run(&c, "diary.day", json!({ "date": "2027-01-04" }))["totals"]["kcal"],
            400.0
        );
        // Scrivere senza impronta, o con un'impronta vecchia, si ferma.
        assert_eq!(
            fails(
                &c,
                "diary.rewrite_day",
                json!({ "date": "2027-01-04", "entries": entries, "preview": false })
            ),
            "invalid_argument"
        );
        assert_eq!(
            fails(
                &c,
                "diary.rewrite_day",
                json!({ "date": "2027-01-04", "entries": entries, "preview": false,
            "base_fingerprint": "0000000000000000" })
            ),
            "changed"
        );
        let w = run(
            &c,
            "diary.rewrite_day",
            json!({ "date": "2027-01-04", "entries": entries, "preview": false,
            "base_fingerprint": p["base_fingerprint"] }),
        );
        let rewrite_id = w["rewrite_id"].clone();
        assert_eq!(
            run(&c, "diary.day", json!({ "date": "2027-01-04" }))["totals"]["kcal"],
            700.0
        );
        assert_eq!(
            run(&c, "diary.rewrite_list", json!({ "date": "2027-01-04" }))[0]["undone"],
            false
        );
        // Annullamento: torna tutto com'era, id compresi.
        let u = run(
            &c,
            "diary.rewrite_undo",
            json!({ "rewrite_id": rewrite_id, "preview": true }),
        );
        assert_eq!(u["untouched"], true);
        assert_eq!(
            run(&c, "diary.day", json!({ "date": "2027-01-04" }))["totals"]["kcal"],
            700.0
        );
        run(
            &c,
            "diary.rewrite_undo",
            json!({ "rewrite_id": rewrite_id }),
        );
        let d = run(&c, "diary.day", json!({ "date": "2027-01-04" }));
        assert_eq!(d["totals"]["kcal"], 400.0);
        assert_eq!(
            run(&c, "diary.entry", json!({ "id": drop }))["grams"],
            100.0
        );
        assert_eq!(
            fails(
                &c,
                "diary.rewrite_undo",
                json!({ "rewrite_id": rewrite_id })
            ),
            "invalid_state"
        );
    }

    #[test]
    fn rewrite_undo_stops_if_the_day_moved_on_unless_forced() {
        let c = empty();
        let food = status_food(&c);
        run(
            &c,
            "diary.add",
            json!({ "date": "2027-01-04", "meal": "Pranzo", "items": [{ "food_id": food, "grams": 100 }] }),
        );
        let entries = json!([{ "meal": "Pranzo", "label": "Altro", "kcal": 100 }]);
        let p = run(
            &c,
            "diary.rewrite_day",
            json!({ "date": "2027-01-04", "entries": entries, "preview": true }),
        );
        let w = run(
            &c,
            "diary.rewrite_day",
            json!({ "date": "2027-01-04", "entries": entries, "preview": false,
            "base_fingerprint": p["base_fingerprint"] }),
        );
        // Una correzione più nuova: annullare senza force la cancellerebbe, quindi si ferma.
        run(
            &c,
            "diary.quick_save",
            json!({ "date": "2027-01-04", "meal": "Cena", "kcal": 50 }),
        );
        assert_eq!(
            fails(
                &c,
                "diary.rewrite_undo",
                json!({ "rewrite_id": w["rewrite_id"] })
            ),
            "changed"
        );
        run(
            &c,
            "diary.rewrite_undo",
            json!({ "rewrite_id": w["rewrite_id"], "force": true }),
        );
        assert_eq!(
            run(&c, "diary.day", json!({ "date": "2027-01-04" }))["totals"]["kcal"],
            200.0
        );
    }

    #[test]
    fn rewrite_day_is_all_or_nothing() {
        let c = empty();
        let food = status_food(&c);
        let id = run(&c, "diary.add", json!({ "date": "2027-01-04", "meal": "Pranzo", "items": [{ "food_id": food, "grams": 100 }] }))["ids"][0].clone();
        // Alimento inesistente nella seconda voce: la prima correzione non deve restare.
        let bad =
            json!([{ "id": id, "grams": 999 }, { "meal": "Cena", "food_id": 424242, "grams": 10 }]);
        assert_eq!(
            fails(
                &c,
                "diary.rewrite_day",
                json!({ "date": "2027-01-04", "entries": bad, "preview": true })
            ),
            "not_found"
        );
        assert_eq!(run(&c, "diary.entry", json!({ "id": id }))["grams"], 100.0);
        let dup = json!([{ "id": id }, { "id": id }]);
        assert_eq!(
            fails(
                &c,
                "diary.rewrite_day",
                json!({ "date": "2027-01-04", "entries": dup, "preview": true })
            ),
            "invalid_argument"
        );
        let alien = json!([{ "id": 424242 }]);
        assert_eq!(
            fails(
                &c,
                "diary.rewrite_day",
                json!({ "date": "2027-01-04", "entries": alien, "preview": true })
            ),
            "invalid_argument"
        );
    }

    #[test]
    fn migration_v12_backfills_status_from_planned() {
        // Archivio «di prima»: migrazioni fino alla v11, una voce prevista e una registrata.
        let c = crate::store::open_plain(":memory:").unwrap();
        for (i, sql) in super::AREA.migrations[..11].iter().enumerate() {
            c.execute_batch(sql).unwrap();
            c.execute(
                "INSERT INTO migrations (area, version) VALUES ('nutrition', ?1)",
                [i as i64 + 1],
            )
            .unwrap();
        }
        c.execute_batch("INSERT INTO foods (id, name, kcal) VALUES (1, 'Prova', 200);
            INSERT INTO diary (date, meal, food_id, grams, planned) VALUES ('2027-01-04', 'Cena', 1, 100, 1);
            INSERT INTO diary (date, meal, food_id, grams, planned) VALUES ('2027-01-04', 'Pranzo', 1, 100, 0);
            INSERT INTO quick_entries (date, meal, label, kcal) VALUES ('2027-01-04', 'Spuntino', 'Bar', 100);").unwrap();
        crate::store::migrate(&c, false).unwrap();
        let d = run(&c, "diary.day", json!({ "date": "2027-01-04" }));
        assert_eq!(d["totals"]["kcal"], 300.0);
        assert_eq!(d["planned_kcal"], 200.0);
        assert_eq!(d["status_totals"]["planned"]["count"], 1);
        assert_eq!(d["status_totals"]["eaten"]["count"], 2);
    }

    #[test]
    fn legacy_planned_row_from_an_old_device_reads_as_planned() {
        let c = empty();
        let food = status_food(&c);
        // Come la scriverebbe un dispositivo senza stati: planned = 1, status al valore di partenza.
        c.execute("INSERT INTO diary (date, meal, food_id, grams, planned) VALUES ('2027-01-04', 'Cena', ?1, 100, 1)",
            [food.as_i64().unwrap()]).unwrap();
        let d = run(&c, "diary.day", json!({ "date": "2027-01-04" }));
        assert_eq!(d["totals"]["kcal"], 0.0);
        assert_eq!(d["planned_kcal"], 200.0);
        assert_eq!(d["meals"][2]["items"][0]["status"], "planned");
    }
}
