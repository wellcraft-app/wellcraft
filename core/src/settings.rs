//! Area «Altro e sistema»: impostazioni, promemoria, registro MCP, spazio occupato, esportazione CSV
//! e importazione degli allenamenti da CSV.
//!
//! Chiavi note di `settings` (valori sempre testo; i booleani sono "true"/"false"):
//! `appearance.scheme` system|light|dark · `app.role` person|professional|both (ruolo scelto nel gestionale Mac, vale «person» se manca) · `units.weight` kg|lb · `units.height` cm|ftin · `units.distance` km|mi ·
//! `profile.name`, `profile.height_cm`, `profile.birth_year` · `areas.<training|nutrition|health>` true|false ·
//! `training.rest_s`, `training.bar_kg` (gli stessi delle impostazioni della seduta, vedi `training_a::TWINS`), `training.plates` («20,10,5,2.5,1.25») ·
//! `reminders.enabled`, `reminders.encourage`, `reminders.deadlines`, `reminders.quiet_from`, `reminders.quiet_to` ·
//! `privacy.lock`, `privacy.analytics` · `onboarding.done` · `mcp.enabled`, `mcp.allow.<area>` (legge), `mcp.allow.<area>.write`, `mcp.allow.<area>.delete` ·
//! `sync.*`, `bridge.*`, `account.*` (stato locale delle interfacce sostituibili, vedi MoreServices.swift).
//! Le altre chiavi sono libere: `set` salva qualunque coppia, ma controlla i valori delle chiavi note.

use crate::store::{i, rows, s};
use crate::{Area, CoreError, CoreResult};
use rusqlite::{Connection, OptionalExtension};
use serde_json::{json, Map, Value};
use std::collections::BTreeMap;

pub const AREA: Area = Area {
    name: "settings",
    migrations: &[
        "CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
         CREATE TABLE reminders (id INTEGER PRIMARY KEY, kind TEXT NOT NULL, title TEXT NOT NULL,
             time TEXT, weekdays TEXT, enabled INTEGER NOT NULL DEFAULT 1);
         CREATE TABLE mcp_log (id INTEGER PRIMARY KEY, at TEXT NOT NULL, client TEXT NOT NULL,
             command TEXT NOT NULL, summary TEXT NOT NULL);",
        "ALTER TABLE reminders ADD COLUMN body TEXT;
         ALTER TABLE reminders ADD COLUMN lead_days INTEGER;",
        // Dai permessi della tua IA di prima (un'area sì o no, più «modificare» per tutte) a quelli per area.
        // Non allarga mai: ogni permesso nuovo parte dal valore equivalente di prima; se manca, resta spento.
        "INSERT OR IGNORE INTO settings (key, value) SELECT 'mcp.allow.mind', value FROM settings WHERE key = 'mcp.allow.health';
         INSERT OR IGNORE INTO settings (key, value) SELECT a.key || '.write', 'true' FROM settings a
             WHERE a.key IN ('mcp.allow.training', 'mcp.allow.nutrition', 'mcp.allow.health', 'mcp.allow.mind') AND a.value = 'true'
             AND EXISTS (SELECT 1 FROM settings w WHERE w.key = 'mcp.allow.write' AND w.value = 'true');
         INSERT OR IGNORE INTO settings (key, value) SELECT replace(key, '.write', '.delete'), value FROM settings WHERE key LIKE 'mcp.allow.%.write';
         DELETE FROM settings WHERE key = 'mcp.allow.write';",
    ],
    tables: &["settings", "reminders", "mcp_log"],
    handle,
    summary,
    seed_demo,
};

/// Valori ammessi per le chiavi con elenco chiuso.
const ENUMS: &[(&str, &[&str])] = &[
    ("appearance.scheme", &["system", "light", "dark"]),
    ("app.role", &["person", "professional", "both"]),
    ("units.weight", &["kg", "lb"]),
    ("units.height", &["cm", "ftin"]),
    ("units.distance", &["km", "mi"]),
];
const BOOLS: &[&str] = &[
    "areas.training", "areas.nutrition", "areas.health", "areas.mind", "reminders.enabled", "reminders.encourage",
    "privacy.lock", "privacy.analytics", "privacy.food_online", "onboarding.done", "reminders.deadlines", "mcp.enabled",
];
const KINDS: &[&str] = &["training", "nutrition", "appointment", "backup", "custom",
    "mind_checkin", "mind_journal", "mind_gratitude", "mind_values", "mind_evening", "mind_day", "mind_time"];
/// Ciò che un promemoria del Diario mostra sulla schermata di blocco: sempre questo, chiunque lo scriva. Il tipo dice alla pagina di che
/// voce si tratta; `lead_days`, che qui non ha altro uso, dice quale dispositivo avvisa (1 Mac, 2 iPhone), così non suonano tutti e due.
const NEUTRAL: (&str, &str) = ("WellCraft", "È l’ora che hai scelto.");

fn valid_time(t: &str) -> bool {
    let b = t.as_bytes();
    b.len() == 5
        && b[2] == b':'
        && t[..2].parse::<u32>().map_or(false, |h| h < 24)
        && t[3..].parse::<u32>().map_or(false, |m| m < 60)
}

fn check_setting(key: &str, value: &str) -> CoreResult<()> {
    if let Some((_, ok)) = ENUMS.iter().find(|(k, _)| *k == key) {
        if !ok.contains(&value) {
            return Err(CoreError::new("invalid_argument", format!("Valore non ammesso per {key}: {value}")));
        }
    }
    // `training.area.*` e `training.sport.*`: che cosa si allena. Senza la chiave è acceso; spegnere non tocca i dati.
    if (BOOLS.contains(&key) || ["mcp.allow.", "training.area.", "training.sport."].iter().any(|p| key.starts_with(p))) && value != "true" && value != "false" {
        return Err(CoreError::new("invalid_argument", format!("{key} vale true o false")));
    }
    if (key == "reminders.quiet_from" || key == "reminders.quiet_to") && !valid_time(value) {
        return Err(CoreError::new("invalid_argument", format!("{key} vuole un'ora HH:MM")));
    }
    for k in ["training.rest_s", "training.bar_kg", "profile.height_cm", "profile.birth_year"] {
        if key == k && !value.is_empty() && value.replace(',', ".").parse::<f64>().map_or(true, |v| v < 0.0) {
            return Err(CoreError::new("invalid_argument", format!("{key} vuole un numero positivo")));
        }
    }
    Ok(())
}

fn put(conn: &Connection, key: &str, value: &str) -> CoreResult<()> {
    check_setting(key, value)?;
    conn.execute(
        "INSERT INTO settings (key, value) VALUES (?1, ?2) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
        (key, value),
    )?;
    crate::training_a::twin_from_general(conn, key)
}

fn text_of(v: &Value) -> CoreResult<String> {
    match v {
        Value::String(x) => Ok(x.clone()),
        Value::Null => Err(CoreError::arg("value")),
        other => Ok(other.to_string()),
    }
}

/// Comandi (argomenti → risultato):
/// - `get {key}` → {value|null}; `set {key, value}` (controlla le chiavi note); `set_many {values:{k:v}}` (tutto o niente);
///   `delete {key}`; `all` → {chiave: valore}.
/// - `reminders.list` → [righe]; `reminders.get {id}`; `reminders.save {id?, kind, title, time?, weekdays?, enabled?, body?, lead_days?}`;
///   `reminders.set_enabled {id, enabled}`; `reminders.delete {id}`; `reminders.summary` → {enabled, active, total}.
/// - `reminders.on_computer` → {rings, others}: se su un computer suonano i promemoria che non sono del Diario. Suonano quando non c'è un
///   telefono collegato, che altrimenti li darebbe anche lui. Il telefono non lo chiede: lì suonano sempre.
///   `others`: c'è un altro computer collegato. Senza un telefono suonano tutti e due.
/// - `mcp_log.list {limit?}`; `mcp_log.add {client, command, summary}`; `mcp_log.clear`.
/// - `storage` → {total_bytes, areas:[{area, bytes, rows, tables:[{name, rows}]}]} (stima dalle righe).
/// - `export.csv {table}` → {file, csv, rows}.
/// - `import.csv_preview {csv}` e `import.csv_apply {csv}` (allenamenti: data, esercizio, carico, unità, ripetizioni);
///   `import.last` e `import.undo {id?}` (annulla l'ultima importazione; con l'`id` di `import.last`, solo se è ancora quella).
/// - `sync.fingerprint {dump?}` → {fingerprint} (dei dati attuali, o di un'esportazione data);
///   `sync.mark {fingerprint?, at?}` registra l'ultima copia nota (`sync.base`, `sync.base_at`);
///   `sync.compare {copy?}` → {state, local, copy, base, base_at}, con `state` come in `sync_state`.
fn handle(conn: &Connection, cmd: &str, args: &Value) -> CoreResult<Value> {
    match cmd {
        "get" => {
            let k = s(args, "key")?;
            let v: Option<String> = conn.query_row("SELECT value FROM settings WHERE key = ?1", [k], |r| r.get(0)).optional()?;
            let v = crate::training_a::twin_text(conn, k).or(v);
            Ok(json!({ "value": v }))
        }
        "set" => {
            put(conn, s(args, "key")?, &text_of(&args["value"])?)?;
            Ok(json!({ "saved": true }))
        }
        "set_many" => {
            let m = args["values"].as_object().ok_or_else(|| CoreError::arg("values"))?;
            for (k, v) in m {
                check_setting(k, &text_of(v)?)?;
            }
            let tx = conn.unchecked_transaction()?;
            for (k, v) in m {
                put(&tx, k, &text_of(v)?)?;
            }
            tx.commit()?;
            Ok(json!({ "saved": m.len() }))
        }
        "delete" => {
            conn.execute("DELETE FROM settings WHERE key = ?1", [s(args, "key")?])?;
            crate::training_a::twin_from_general(conn, s(args, "key")?)?;
            Ok(json!({ "deleted": true }))
        }
        "all" => {
            let mut m = Map::new();
            // L'elenco delle serie importate serve solo all'annullamento, e può essere lungo.
            for r in rows(conn, "SELECT key, value FROM settings WHERE key <> 'import.last'", [])? {
                m.insert(r["key"].as_str().unwrap_or_default().into(), r["value"].clone());
            }
            // Recupero e bilanciere: il valore che vale anche per la seduta. L'ultimo valore comune è un appunto interno.
            for (key, same) in crate::training_a::twin_keys() {
                m.remove(same);
                if let Some(x) = crate::training_a::twin_text(conn, key) { m.insert(key.into(), json!(x)); }
            }
            Ok(Value::Object(m))
        }
        "reminders.list" => Ok(json!(rows(conn, "SELECT * FROM reminders ORDER BY id", [])?)),
        "reminders.get" => crate::store::row(conn, "SELECT * FROM reminders WHERE id = ?1", [i(args, "id")?], "promemoria"),
        "reminders.save" => save_reminder(conn, args),
        "reminders.set_enabled" => {
            let n = conn.execute(
                "UPDATE reminders SET enabled = ?1 WHERE id = ?2",
                (args["enabled"].as_bool().ok_or_else(|| CoreError::arg("enabled"))? as i64, i(args, "id")?),
            )?;
            if n == 0 {
                return Err(CoreError::not_found("promemoria"));
            }
            Ok(json!({ "saved": true }))
        }
        "reminders.delete" => {
            conn.execute("DELETE FROM reminders WHERE id = ?1", [i(args, "id")?])?;
            Ok(json!({ "deleted": true }))
        }
        "reminders.summary" => {
            let enabled = master_enabled(conn)?;
            let active: i64 = conn.query_row("SELECT COUNT(*) FROM reminders WHERE enabled = 1", [], |r| r.get(0))?;
            let total: i64 = conn.query_row("SELECT COUNT(*) FROM reminders", [], |r| r.get(0))?;
            Ok(json!({ "enabled": enabled, "active": if enabled { active } else { 0 }, "total": total }))
        }
        "reminders.on_computer" => Ok(json!({ "rings": !crate::sync::phone_linked(conn)?, "others": crate::sync::computer_linked(conn)? })),
        "mcp_log.list" => {
            let limit = args["limit"].as_i64().unwrap_or(-1);
            let mut list = rows(conn, "SELECT * FROM mcp_log ORDER BY at DESC, id DESC LIMIT ?1", [limit])?;
            // L'app dell'App Store non ha Salute: la riga resta, senza dire che cosa era.
            if cfg!(feature = "store") {
                for r in list.iter_mut().filter(|r| r["command"].as_str().is_some_and(|c| c.starts_with("health.") || c.starts_with("labs."))) {
                    r["command"] = json!("wellcraft");
                    r["summary"] = json!("Altri dati");
                }
            }
            Ok(json!(list))
        }
        "mcp_log.add" => {
            conn.execute(
                "INSERT INTO mcp_log (at, client, command, summary) VALUES (?1, ?2, ?3, ?4)",
                (args["at"].as_str().map(str::to_string).unwrap_or_else(now), s(args, "client")?, s(args, "command")?, s(args, "summary")?),
            )?;
            Ok(json!({ "id": conn.last_insert_rowid() }))
        }
        "mcp_log.clear" => {
            let n = conn.execute("DELETE FROM mcp_log", [])?;
            Ok(json!({ "deleted": n }))
        }
        "storage" => storage(conn),
        "export.csv" => export_csv(conn, s(args, "table")?),
        "import.csv_preview" => Ok(csv_preview(conn, s(args, "csv")?)?.to_json()),
        "import.csv_apply" => csv_apply(conn, s(args, "csv")?),
        "import.last" => {
            let v: Option<String> = conn.query_row("SELECT value FROM settings WHERE key = 'import.last'", [], |r| r.get(0)).optional()?;
            let mut last = v.and_then(|t| serde_json::from_str::<Value>(&t).ok()).unwrap_or(Value::Null);
            if let Some(m) = last.as_object_mut() { m.retain(|k, _| k != "added" && k != "made" && k != "named"); }
            Ok(last)
        }
        "import.undo" => csv_undo(conn, args["id"].as_str()),
        "sync.fingerprint" => {
            let f = match args.get("dump") {
                Some(d) if !d.is_null() => fingerprint(d),
                _ => fingerprint(&crate::store::export_all(conn)?),
            };
            Ok(json!({ "fingerprint": f }))
        }
        "sync.mark" => {
            let f = match args["fingerprint"].as_str() {
                Some(f) => f.to_string(),
                None => fingerprint(&crate::store::export_all(conn)?),
            };
            let at = args["at"].as_str().map(str::to_string).unwrap_or_else(now);
            put(conn, "sync.base", &f)?;
            put(conn, "sync.base_at", &at)?;
            Ok(json!({ "fingerprint": f, "at": at }))
        }
        "sync.compare" => {
            let local = fingerprint(&crate::store::export_all(conn)?);
            let copy = match args.get("copy") {
                Some(d) if !d.is_null() => Some(fingerprint(d)),
                _ => None,
            };
            let get = |k: &str| -> CoreResult<Option<String>> {
                Ok(conn.query_row("SELECT value FROM settings WHERE key = ?1", [k], |r| r.get(0)).optional()?)
            };
            let base = get("sync.base")?;
            let state = sync_state(base.as_deref(), &local, copy.as_deref());
            Ok(json!({ "state": state, "local": local, "copy": copy, "base": base, "base_at": get("sync.base_at")? }))
        }
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: settings.{cmd}"))),
    }
}

/// Chiavi che non fanno parte dei dati da confrontare: lo stato della sincronizzazione stessa
/// e il promemoria dell'ultima importazione CSV.
fn volatile_setting(key: &str) -> bool {
    key.starts_with("sync.") || key == "import.last"
}

/// Scrittura canonica: chiavi ordinate, numeri interi senza «.0» (un 78.0 che passa da Swift torna 78).
fn canonical(v: &Value, out: &mut String) {
    match v {
        Value::Null => out.push_str("null"),
        Value::Bool(b) => out.push_str(if *b { "true" } else { "false" }),
        Value::Number(n) => match n.as_f64() {
            Some(f) if f.fract() == 0.0 && f.abs() < 1e15 => out.push_str(&format!("{}", f as i64)),
            Some(f) => out.push_str(&format!("{f}")),
            None => out.push_str(&n.to_string()),
        },
        Value::String(s) => out.push_str(&serde_json::to_string(s).unwrap_or_default()),
        Value::Array(a) => {
            out.push('[');
            for (i, x) in a.iter().enumerate() {
                if i > 0 {
                    out.push(',');
                }
                canonical(x, out);
            }
            out.push(']');
        }
        Value::Object(m) => {
            let mut keys: Vec<&String> = m.keys().collect();
            keys.sort();
            out.push('{');
            for (i, k) in keys.iter().enumerate() {
                if i > 0 {
                    out.push(',');
                }
                out.push_str(&serde_json::to_string(k).unwrap_or_default());
                out.push(':');
                canonical(&m[*k], out);
            }
            out.push('}');
        }
    }
}

/// Impronta dei dati di un'esportazione (`{tables:{…}}`): FNV-1a a 64 bit sulla scrittura canonica,
/// senza le chiavi volatili e senza le tabelle vuote (così un archivio con una tabella in più ma vuota resta uguale).
/// Due esportazioni con le stesse righe, qualunque sia l'ordine dei campi e il modo di scrivere i numeri.
pub(crate) fn same_tables(a: &Value, b: &Value) -> bool {
    let text = |d: &Value| {
        let mut t = String::new();
        canonical(&d["tables"], &mut t);
        t
    };
    text(a) == text(b)
}

fn fingerprint(dump: &Value) -> String {
    let mut tables = Map::new();
    if let Some(t) = dump["tables"].as_object() {
        for (name, rows) in t {
            let list: Vec<Value> = rows
                .as_array()
                .map(|a| {
                    a.iter()
                        .filter(|r| !(name == "settings" && r["key"].as_str().map_or(false, |k| volatile_setting(k) || crate::sync::guarded_setting(k))))
                        .map(|r| {
                            // Le colonne di sincronizzazione non cambiano il contenuto: l'impronta resta quella di prima.
                            let mut r = r.clone();
                            if let Some(m) = r.as_object_mut() {
                                for k in ["gid", "hlc", "origin"] {
                                    m.remove(k);
                                }
                            }
                            r
                        })
                        .collect()
                })
                .unwrap_or_default();
            if !list.is_empty() {
                tables.insert(name.clone(), Value::Array(list));
            }
        }
    }
    let mut text = String::new();
    canonical(&Value::Object(tables), &mut text);
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in text.bytes() {
        h ^= b as u64;
        h = h.wrapping_mul(0x0100_0000_01b3);
    }
    format!("{h:016x}")
}

/// Confronto a tre vie fra l'ultima copia nota (`base`), questo dispositivo (`local`) e la copia (`copy`):
/// `no_copy`, `same`, `local_changed` (la copia è quella nota, qui ci sono modifiche), `copy_changed`
/// (qui nulla di nuovo, la copia è cambiata) oppure `conflict` (cambiati tutti e due, o storia sconosciuta).
pub fn sync_state(base: Option<&str>, local: &str, copy: Option<&str>) -> &'static str {
    match (base, copy) {
        (_, None) => "no_copy",
        (_, Some(c)) if c == local => "same",
        (None, Some(_)) => "conflict",
        (Some(b), Some(c)) if c == b => "local_changed",
        (Some(b), Some(_)) if local == b => "copy_changed",
        _ => "conflict",
    }
}

fn now() -> String {
    chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string()
}

fn master_enabled(conn: &Connection) -> CoreResult<bool> {
    let v: Option<String> = conn.query_row("SELECT value FROM settings WHERE key = 'reminders.enabled'", [], |r| r.get(0)).optional()?;
    Ok(v.as_deref() != Some("false"))
}

fn save_reminder(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let kind = s(a, "kind")?;
    if !KINDS.contains(&kind) {
        return Err(CoreError::new("invalid_argument", format!("Tipo di promemoria non valido: {kind}")));
    }
    let private = kind.starts_with("mind_");
    let title = if private { NEUTRAL.0.to_string() } else { s(a, "title")?.trim().to_string() };
    if title.is_empty() {
        return Err(CoreError::new("invalid_argument", "Il promemoria ha bisogno di un titolo"));
    }
    let time = a["time"].as_str().filter(|t| !t.is_empty());
    if let Some(t) = time {
        if !valid_time(t) {
            return Err(CoreError::new("invalid_argument", "L'ora va scritta come HH:MM"));
        }
    }
    if time.is_none() && kind != "appointment" {
        return Err(CoreError::new("invalid_argument", "Il promemoria ha bisogno di un'ora"));
    }
    let weekdays = a["weekdays"].as_str().filter(|w| !w.is_empty());
    if let Some(w) = weekdays {
        let ok = w.split(',').all(|d| d.trim().parse::<u32>().map_or(false, |n| (1..=7).contains(&n)));
        if !ok {
            return Err(CoreError::new("invalid_argument", "I giorni vanno da 1 (lunedì) a 7 (domenica)"));
        }
    }
    let enabled = a["enabled"].as_bool().unwrap_or(true) as i64;
    let body = if private { Some(NEUTRAL.1) } else { a["body"].as_str().filter(|b| !b.is_empty()) };
    let lead = a["lead_days"].as_i64();
    if let Some(id) = a["id"].as_i64() {
        let n = conn.execute(
            "UPDATE reminders SET kind=?1, title=?2, time=?3, weekdays=?4, enabled=?5, body=?6, lead_days=?7 WHERE id=?8",
            (kind, &title, time, weekdays, enabled, body, lead, id),
        )?;
        if n == 0 {
            return Err(CoreError::not_found("promemoria"));
        }
        Ok(json!({ "id": id }))
    } else {
        conn.execute(
            "INSERT INTO reminders (kind, title, time, weekdays, enabled, body, lead_days) VALUES (?1,?2,?3,?4,?5,?6,?7)",
            (kind, &title, time, weekdays, enabled, body, lead),
        )?;
        Ok(json!({ "id": conn.last_insert_rowid() }))
    }
}

// ---------- Spazio occupato ----------

fn area_of(table_area: &str) -> &str {
    if table_area.starts_with("training") { "training" } else { table_area }
}

fn storage(conn: &Connection) -> CoreResult<Value> {
    let mut by_area: BTreeMap<String, (i64, i64, Vec<Value>)> = BTreeMap::new();
    for a in crate::AREAS {
        let key = area_of(a.name).to_string();
        for t in a.tables {
            // Il catalogo base e la palestra di partenza sono dell'app, non dati della persona.
            let mine = match *t { "exercises" => " WHERE code IS NULL", "gym_equipment" => " WHERE available = 0", _ => "" };
            let list = rows(conn, &format!("SELECT * FROM {t}{mine}"), [])?;
            let bytes: usize = list.iter().map(|r| r.to_string().len()).sum();
            let e = by_area.entry(key.clone()).or_insert((0, 0, vec![]));
            e.0 += bytes as i64;
            e.1 += list.len() as i64;
            e.2.push(json!({ "name": t, "rows": list.len() }));
        }
    }
    let total: i64 = by_area.values().map(|e| e.0).sum();
    // Nell'app dell'App Store Salute non ha una sezione: il suo spazio resta nel totale, le sue tabelle non si elencano.
    if cfg!(feature = "store") {
        let hidden = crate::sync::health_tables();
        by_area.remove("health");
        for e in by_area.values_mut() {
            e.2.retain(|t| !hidden.contains(&t["name"].as_str().unwrap_or("")));
            e.1 = e.2.iter().filter_map(|t| t["rows"].as_i64()).sum();
        }
        by_area.retain(|_, e| !e.2.is_empty());
    }
    let areas: Vec<Value> = by_area
        .into_iter()
        .map(|(k, (b, r, t))| json!({ "area": k, "bytes": b, "rows": r, "tables": t }))
        .collect();
    Ok(json!({ "total_bytes": total, "areas": areas, "health_rows": crate::sync::health_rows(conn)? }))
}

// ---------- CSV ----------

fn csv_quote(v: &str) -> String {
    if v.contains([',', '"', '\n', '\r', ';']) { format!("\"{}\"", v.replace('"', "\"\"")) } else { v.to_string() }
}

fn export_csv(conn: &Connection, table: &str) -> CoreResult<Value> {
    if !crate::AREAS.iter().any(|a| a.tables.contains(&table)) || crate::pro::LOCAL_ONLY.contains(&table) {
        return Err(CoreError::not_found("tabella"));
    }
    let stmt = conn.prepare(&format!("SELECT * FROM {table} ORDER BY rowid"))?;
    // Le colonne di sincronizzazione sono interne: non escono nei file.
    let names: Vec<String> = stmt.column_names().map(|n| n.to_string()).filter(|n| !["gid", "hlc", "origin"].contains(&n.as_str())).collect();
    let data = rows(conn, &format!("SELECT * FROM {table} ORDER BY rowid"), [])?;
    let mut out = names.join(",") + "\n";
    for r in &data {
        let line: Vec<String> = names
            .iter()
            .map(|n| match &r[n] {
                Value::Null => String::new(),
                Value::String(x) => csv_quote(x),
                other => other.to_string(),
            })
            .collect();
        out += &(line.join(",") + "\n");
    }
    Ok(json!({ "file": format!("{table}.csv"), "csv": out, "rows": data.len() }))
}

/// Legge un CSV con virgolette; separatore «,» o «;» (rilevato dall'intestazione).
fn parse_csv(text: &str) -> Vec<Vec<String>> {
    let text = text.trim_start_matches('\u{feff}');
    let first = text.lines().next().unwrap_or("");
    let sep = if first.matches(';').count() > first.matches(',').count() { ';' } else { ',' };
    let (mut out, mut row, mut cell, mut quoted) = (Vec::new(), Vec::new(), String::new(), false);
    let mut chars = text.chars().peekable();
    while let Some(c) = chars.next() {
        match c {
            '"' if quoted && chars.peek() == Some(&'"') => {
                cell.push('"');
                chars.next();
            }
            '"' => quoted = !quoted,
            c if c == sep && !quoted => row.push(std::mem::take(&mut cell)),
            '\r' if !quoted => {}
            '\n' if !quoted => {
                row.push(std::mem::take(&mut cell));
                out.push(std::mem::take(&mut row));
            }
            c => cell.push(c),
        }
    }
    if !cell.is_empty() || !row.is_empty() {
        row.push(cell);
        out.push(row);
    }
    out.into_iter().filter(|r| r.iter().any(|c| !c.trim().is_empty())).collect()
}

struct ParsedSet {
    date: String,
    /// Il nome nella colonna «Seduta»; vuoto se la colonna non c'è o non dice niente.
    session: String,
    exercise: String,
    /// Vuoto solo nell'esportazione di WellCraft: a corpo libero.
    load_kg: Option<f64>,
    reps: i64,
    set_type: &'static str,
    rir: Option<i64>,
    per_side: bool,
}
struct BadRow {
    line: usize,
    exercise: String,
    reason: String,
}
struct Preview {
    sets: Vec<ParsedSet>,
    bad: Vec<BadRow>,
    rows: usize,
}

impl Preview {
    fn sessions(&self) -> usize {
        let mut d: Vec<(&str, &str)> = self.sets.iter().map(|s| (s.date.as_str(), s.session.as_str())).collect();
        d.sort_unstable();
        d.dedup();
        d.len()
    }
    fn to_json(&self) -> Value {
        json!({
            "rows": self.rows,
            "sessions": self.sessions(),
            "sets": self.sets.len(),
            "bad": self.bad.iter().map(|b| json!({ "line": b.line, "exercise": b.exercise, "reason": b.reason })).collect::<Vec<_>>(),
        })
    }
}

/// «10:00», «10:00:00», «10:00:00.000Z», «10:00:00+01:00»: l'ora che può seguire la data.
fn iso_time(t: &str) -> bool {
    t.get(..5).is_some_and(|h| chrono::NaiveTime::parse_from_str(h, "%H:%M").is_ok() && t[5..].chars().all(|c| c.is_ascii_digit() || ":.+-Z".contains(c)))
}

/// «2026-12-04», anche con l'ora dopo, o «04/12/2026» → «2026-12-04».
fn parse_date(t: &str) -> Option<String> {
    let t = t.trim();
    let (y, m, d) = if let Some((y, rest)) = t.split_once('-') {
        let (m, d) = rest.split_once('-')?;
        let d = match d.split_once(['T', ' ']) {
            Some((d, time)) if iso_time(time) => d,
            Some(_) => return None,
            None => d,
        };
        (y.parse::<i32>().ok()?, m.parse::<u32>().ok()?, Some(d).filter(|x| x.len() <= 2)?.parse::<u32>().ok()?)
    } else {
        let mut p = t.split('/');
        let d = p.next()?.parse::<u32>().ok()?;
        let m = p.next()?.parse::<u32>().ok()?;
        let y = p.next()?.parse::<i32>().ok()?;
        if p.next().is_some() {
            return None;
        }
        (y, m, d)
    };
    chrono::NaiveDate::from_ymd_opt(y, m, d).map(|x| x.format("%Y-%m-%d").to_string())
}

fn csv_preview(conn: &Connection, csv: &str) -> CoreResult<Preview> {
    let _ = conn;
    let table = parse_csv(csv);
    let Some(head) = table.first() else {
        return Err(CoreError::new("invalid_file", "Il file è vuoto."));
    };
    let norm = |x: &str| x.trim().to_lowercase().replace('à', "a");
    let col = |names: &[&str]| head.iter().position(|h| names.contains(&norm(h).as_str()));
    // «Carico (kg)» è l'intestazione della nostra esportazione: l'unità è già scritta lì.
    const LOAD: &[&str] = &["carico", "load", "carico (kg)"];
    let in_kg = col(LOAD).is_some_and(|c| norm(&head[c]) == "carico (kg)");
    let missing: Vec<&str> = [("data", &["data", "date"][..]), ("esercizio", &["esercizio", "exercise"]), ("carico", LOAD), ("unita", &["unita", "unit"]), ("ripetizioni", &["ripetizioni", "reps"])]
        .iter()
        .filter(|(l, n)| col(n).is_none() && !(in_kg && *l == "unita"))
        .map(|(l, _)| *l)
        .collect();
    if let Some(m) = missing.first() {
        let shown = if *m == "unita" { "unità" } else { m };
        return Err(CoreError::new("invalid_file", format!("Nel file manca la colonna «{shown}». Non è stato salvato nulla.")));
    }
    let (cd, ce, cl, cu, cr) = (
        col(&["data", "date"]).unwrap(), col(&["esercizio", "exercise"]).unwrap(), col(LOAD).unwrap(),
        col(&["unita", "unit"]), col(&["ripetizioni", "reps"]).unwrap(),
    );
    let (ct, ci, cp) = (col(&["tipo serie"]), col(&["rir"]), col(&["per lato"]));
    let (cs, ck, cm) = (col(&["seduta"]), col(&["tipo"]), col(&["distanza (km)"]));
    let width = head.iter().rposition(|h| !h.trim().is_empty()).map_or(0, |i| i + 1);
    let mark = crate::calc::csv_thousands(&table, &[cl]);
    let mut p = Preview { sets: vec![], bad: vec![], rows: table.len() - 1 };
    for (n, r) in table.iter().enumerate().skip(1) {
        let line = n + 1;
        let get = |c: usize| r.get(c).map(|x| x.trim()).unwrap_or("");
        let opt = |c: Option<usize>| c.map(&get).unwrap_or("");
        let exercise = get(ce).to_string();
        let session = opt(cs).to_string();
        // Una virgola dei decimali in un file diviso da virgole sposta tutto di una colonna: «62,5» diventerebbe 62 kg per 5.
        if r.iter().skip(width).any(|x| !x.trim().is_empty()) {
            p.bad.push(BadRow { line, exercise, reason: "Più valori che colonne: un numero con la virgola va tra virgolette".into() });
            continue;
        }
        if exercise.is_empty() && get(cl).is_empty() && get(cr).is_empty() {
            // Una corsa dello storico non entra da qui, e si dice; una seduta di pesi vuota non ha niente da importare.
            if !matches!(opt(ck), "" | "strength") || !opt(cm).is_empty() {
                p.bad.push(BadRow { line, exercise: session, reason: "Attività senza serie: da qui si importano solo i pesi".into() });
            } else {
                p.rows -= 1;
            }
            continue;
        }
        let mut bad = |reason: &str| p.bad.push(BadRow { line, exercise: exercise.clone(), reason: reason.into() });
        if exercise.is_empty() {
            bad("Manca l’esercizio");
            continue;
        }
        let Some(date) = parse_date(get(cd)) else { bad("Data non leggibile"); continue };
        let raw = crate::calc::join_thousands(get(cl), mark).replace(',', ".");
        let free = in_kg && raw.is_empty();
        let Some(load) = raw.parse::<f64>().ok().or(free.then_some(0.0)).filter(|v| v.is_finite()) else { bad("Carico non leggibile"); continue };
        let unit = opt(cu).to_lowercase();
        let load_kg = match unit.as_str() {
            "" if in_kg => load,
            "kg" => load,
            "lb" | "lbs" => (load * 0.45359237 * 100.0).round() / 100.0,
            "" => {
                bad(&format!("Manca l’unità del carico: «{}»", get(cl)));
                continue;
            }
            _ => {
                bad("Unità del carico non riconosciuta");
                continue;
            }
        };
        let Ok(reps) = get(cr).parse::<i64>() else { bad("Ripetizioni vuote"); continue };
        let kind = match opt(ct) { "" => Some("working"), t => crate::program::set_type(&json!(t)) };
        let rir = match opt(ci) { "" => Some(None), t => t.parse::<i64>().ok().filter(|v| (0..=10).contains(v)).map(Some) };
        let side = match opt(cp).to_lowercase().as_str() { "" | "no" => Some(false), "sì" | "si" | "yes" => Some(true), _ => None };
        let (Some(set_type), Some(rir), Some(per_side), true) = (kind, rir, side, reps > 0 && load_kg >= 0.0) else {
            bad("Valori non validi");
            continue;
        };
        p.sets.push(ParsedSet { date, session, exercise, load_kg: (!free).then_some(load_kg), reps, set_type, rir, per_side });
    }
    Ok(p)
}

/// Crea sedute concluse con le serie valide, una per giorno, o una per giorno e nome se il file ha la colonna «Seduta»; le righe errate restano fuori.
/// Tutto in una transazione; gli id creati restano in `import.last` per l'annullamento.
fn csv_apply(conn: &Connection, csv: &str) -> CoreResult<Value> {
    let p = csv_preview(conn, csv)?;
    if p.sets.is_empty() {
        return Err(CoreError::new("invalid_file", "Nel file non c'è nessuna serie valida. Non è stato salvato nulla."));
    }
    let tx = conn.unchecked_transaction()?;
    let (mut workouts, mut exercises): (Vec<i64>, Vec<i64>) = (vec![], vec![]);
    // Com'era ogni serie scritta: [id, gid, esercizio, carico, ripetizioni, tipo, RIR, per lato, posizione]. E ogni esercizio creato: [id, gid, nome].
    let (mut added, mut made): (Vec<Value>, Vec<Value>) = (vec![], vec![]);
    let mut named: Vec<Value> = Vec::new();
    let mut by_day: BTreeMap<(&str, &str), i64> = BTreeMap::new();
    let mut ex_ids: BTreeMap<String, i64> = BTreeMap::new();
    let mut position: BTreeMap<(i64, i64), i64> = BTreeMap::new();
    for st in &p.sets {
        let wid = match by_day.get(&(st.date.as_str(), st.session.as_str())) {
            Some(w) => *w,
            None => {
                tx.execute(
                    "INSERT INTO workouts (name, kind, started_at, ended_at, status, note) VALUES (?2, 'strength', ?1, ?1, 'done', 'Importata da file')",
                    (format!("{}T12:00:00", st.date), if st.session.is_empty() { "Seduta importata" } else { st.session.as_str() }),
                )?;
                let id = tx.last_insert_rowid();
                workouts.push(id);
                let (gid, name): (Option<String>, String) = tx.query_row("SELECT gid, name FROM workouts WHERE id = ?1", [id], |r| Ok((r.get(0)?, r.get(1)?)))?;
                named.push(json!([id, gid, name]));
                by_day.insert((st.date.as_str(), st.session.as_str()), id);
                id
            }
        };
        let key = st.exercise.to_lowercase();
        let eid = match ex_ids.get(&key) {
            Some(e) => *e,
            None => {
                let found: Option<i64> = tx.query_row("SELECT id FROM exercises WHERE lower(name) = ?1", [&key], |r| r.get(0)).optional()?;
                let id = match found {
                    Some(id) => id,
                    None => {
                        tx.execute(
                            "INSERT INTO exercises (name, short, muscle, equipment, kind, custom) VALUES (?1, ?1, 'altro', 'altro', 'strength', 1)",
                            [&st.exercise],
                        )?;
                        let id = tx.last_insert_rowid();
                        let gid: Option<String> = tx.query_row("SELECT gid FROM exercises WHERE id = ?1", [id], |r| r.get(0))?;
                        made.push(json!([id, gid, st.exercise]));
                        exercises.push(id);
                        id
                    }
                };
                ex_ids.insert(key, id);
                id
            }
        };
        let idx = position.entry((wid, eid)).or_insert(0);
        *idx += 1;
        let pos: i64 = tx.query_row("SELECT COALESCE(MAX(position), 0) + 1 FROM workout_sets WHERE workout_id = ?1 AND exercise_id != ?2", (wid, eid), |r| r.get(0))?;
        let same: Option<i64> = tx.query_row("SELECT MIN(position) FROM workout_sets WHERE workout_id = ?1 AND exercise_id = ?2", (wid, eid), |r| r.get(0)).optional()?.flatten();
        tx.execute(
            "INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, set_type, load_kg, reps, done, done_at, rir, per_side) VALUES (?1,?2,?3,?4,?5,?6,?7,1,?8,?9,?10)",
            (wid, eid, same.unwrap_or(pos), *idx, st.set_type, st.load_kg, st.reps, format!("{}T12:00:00", st.date), st.rir, st.per_side),
        )?;
        let id = tx.last_insert_rowid();
        let gid: Option<String> = tx.query_row("SELECT gid FROM workout_sets WHERE id = ?1", [id], |r| r.get(0))?;
        added.push(json!([id, gid, eid, st.load_kg, st.reps, st.set_type, st.rir, st.per_side as i64, same.unwrap_or(pos)]));
    }
    // Con due finestre aperte, «Annulla» riguarda l'importazione che si è confermata, non un'altra arrivata dopo.
    let import_id: String = tx.query_row("SELECT lower(hex(randomblob(8)))", [], |r| r.get(0))?;
    let last = json!({ "id": import_id, "made": made, "named": named, "workouts": workouts, "exercises": exercises, "sets": p.sets.len(), "bad": p.bad.len(), "added": added });
    tx.execute(
        "INSERT INTO settings (key, value) VALUES ('import.last', ?1) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
        [last.to_string()],
    )?;
    tx.commit()?;
    Ok(json!({ "id": import_id, "sessions": workouts.len(), "sets": p.sets.len(), "bad": p.to_json()["bad"], "exercises_created": exercises.len() }))
}

/// Toglie ciò che l'importazione ha scritto e che la persona non ha toccato: le serie aggiunte a mano restano, e così
/// quelle importate che poi ha corretto o annotato. Una seduta va via se resta senza serie, a meno che non porti una sua nota
/// o una sua valutazione. Un esercizio creato dal file resta se la persona lo ha rinominato o completato. → {removed_sessions, removed_sets, kept_sets}
fn csv_undo(conn: &Connection, id: Option<&str>) -> CoreResult<Value> {
    // Prima di leggere: un altro programma può importare proprio adesso.
    let tx = crate::store::begin(conn)?;
    let v: Option<String> = conn.query_row("SELECT value FROM settings WHERE key = 'import.last'", [], |r| r.get(0)).optional()?;
    let last: Value = v.and_then(|t| serde_json::from_str(&t).ok()).ok_or_else(|| CoreError::not_found("importazione da annullare"))?;
    if id.is_some() && id != last["id"].as_str() {
        return Err(CoreError::new("changed", "Nel frattempo c'è stata un'altra importazione. Non ho toccato nulla."));
    }
    let ids = |k: &str| last[k].as_array().into_iter().flatten().filter_map(Value::as_i64).collect::<Vec<_>>();
    // Gli id si riusano: una seduta vale solo se è ancora quella dell'importazione.
    let mut workouts = Vec::new();
    for id in ids("workouts") {
        if tx.query_row("SELECT EXISTS(SELECT 1 FROM workouts WHERE id = ?1 AND ended_at = started_at AND started_at LIKE '%T12:00:00')", [id], |r| r.get(0))? {
            workouts.push(id);
        }
    }
    let mut removed_sets = 0;
    match last["added"].as_array() {
        Some(list) => {
            for s in list {
                // Un'importazione di prima non dice tipo, RIR, lato e posizione: i primi tre erano sempre gli stessi, la posizione non si confronta.
                removed_sets += tx.execute(
                    "DELETE FROM workout_sets WHERE id = ?1 AND gid IS ?2 AND exercise_id = ?3 AND load_kg IS ?4 AND reps IS ?5 AND set_type = ?6 AND rir IS ?7
                     AND per_side = ?8 AND (?9 IS NULL OR position = ?9) AND note IS NULL AND done = 1",
                    (s[0].as_i64(), s[1].as_str(), s[2].as_i64(), s[3].as_f64(), s[4].as_i64(), s[5].as_str().unwrap_or("working"), s[6].as_i64(), s[7].as_i64().unwrap_or(0), s[8].as_i64()),
                )?;
            }
        }
        // Un'importazione fatta prima di questa versione non dice quali serie ha scritto: si riconoscono dall'ora che ha messo lei.
        None => {
            for w in &workouts {
                removed_sets += tx.execute(
                    "DELETE FROM workout_sets WHERE workout_id = ?1 AND done_at = (SELECT started_at FROM workouts WHERE id = ?1)
                     AND set_type = 'working' AND rir IS NULL AND per_side = 0 AND note IS NULL AND done = 1",
                    [w],
                )?;
            }
        }
    }
    let (mut removed_sessions, mut kept_sets) = (0, 0);
    for w in &workouts {
        // Una seduta a cui la persona ha dato un nome resta. Un'importazione di prima non dice che nome aveva.
        let as_made = last["named"].as_array().into_iter().flatten().find(|m| m[0].as_i64() == Some(*w));
        let gone = tx.execute(
            "DELETE FROM workouts WHERE id = ?1 AND note IS 'Importata da file' AND feel IS NULL AND NOT EXISTS (SELECT 1 FROM workout_sets WHERE workout_id = ?1)
             AND (?2 IS NULL OR gid = ?2) AND (?3 IS NULL OR name = ?3)",
            (w, as_made.and_then(|m| m[1].as_str()), as_made.and_then(|m| m[2].as_str())),
        )?;
        removed_sessions += gone;
        if gone == 0 {
            // Le serie rimaste si rinumerano da 1, nello stesso ordine.
            let mut next: BTreeMap<i64, i64> = BTreeMap::new();
            for s in rows(&tx, "SELECT id, exercise_id, set_index FROM workout_sets WHERE workout_id = ?1 ORDER BY set_index, id", [w])? {
                kept_sets += 1;
                let n = next.entry(s["exercise_id"].as_i64().unwrap_or(0)).or_insert(0);
                *n += 1;
                if s["set_index"] != json!(*n) {
                    tx.execute("UPDATE workout_sets SET set_index = ?1 WHERE id = ?2", (*n, s["id"].as_i64()))?;
                }
            }
        }
    }
    for id in ids("exercises") {
        // Un esercizio creato dall'importazione si toglie solo se è com'era e nessuno lo usa più: una serie, una scheda, un cambio di carico.
        // Un'importazione di prima non ne dice il nome: lì si guardano gli altri campi.
        let as_made = last["made"].as_array().into_iter().flatten().find(|m| m[0].as_i64() == Some(id));
        match tx.execute(
            "DELETE FROM exercises WHERE id = ?1 AND custom = 1 AND NOT EXISTS (SELECT 1 FROM workout_sets WHERE exercise_id = ?1)
             AND NOT EXISTS (SELECT 1 FROM program_targets WHERE exercise_id = ?1)
             AND (?2 IS NULL OR gid = ?2) AND (?3 IS NULL OR name = ?3) AND short = name AND muscle = 'altro' AND equipment = 'altro'
             AND kind = 'strength' AND unilateral = 0 AND secondary IS NULL AND instructions IS NULL",
            (id, as_made.and_then(|m| m[1].as_str()), as_made.and_then(|m| m[2].as_str())),
        ) {
            Err(rusqlite::Error::SqliteFailure(e, _)) if e.code == rusqlite::ErrorCode::ConstraintViolation => {}
            r => {
                r?;
            }
        }
    }
    tx.execute("DELETE FROM settings WHERE key = 'import.last'", [])?;
    tx.commit()?;
    Ok(json!({ "removed_sessions": removed_sessions, "removed_sets": removed_sets, "kept_sets": kept_sets }))
}

fn summary(conn: &Connection, _date: &str) -> CoreResult<Value> {
    let enabled = master_enabled(conn)?;
    let active: i64 = conn.query_row("SELECT COUNT(*) FROM reminders WHERE enabled = 1", [], |r| r.get(0))?;
    Ok(json!({ "reminders_active": if enabled { active } else { 0 } }))
}

fn seed_demo(conn: &Connection) -> CoreResult<()> {
    conn.execute_batch(
        "INSERT INTO settings (key, value) VALUES ('units.weight','kg'), ('units.height','cm'), ('units.distance','km'),
             ('appearance.scheme','system'), ('reminders.enabled','true'), ('reminders.encourage','false'),
             ('reminders.quiet_from','22:00'), ('reminders.quiet_to','08:00'),
             ('privacy.lock','false'), ('privacy.analytics','false'),
             ('onboarding.done','true'), ('mcp.enabled','false'), ('demo.loaded','true');
         INSERT INTO reminders (kind, title, body, time, weekdays, lead_days, enabled) VALUES
             ('training','Allenamento','«Spinta A è pronta, quando vuoi»','18:30','1,3,5',NULL,1),
             ('nutrition','Cena',NULL,'20:30',NULL,NULL,1),
             ('appointment','Appuntamenti',NULL,NULL,NULL,1,0),
             ('backup','Copia dei dati',NULL,'10:00',NULL,NULL,0);",
    )?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{dispatch, store};

    fn conn() -> Connection {
        store::open(":memory:").unwrap()
    }
    fn call(c: &Connection, cmd: &str, a: Value) -> CoreResult<Value> {
        dispatch(c, &format!("settings.{cmd}"), &a)
    }

    #[test]
    fn settings_roundtrip_and_validation() {
        let c = conn();
        assert_eq!(call(&c, "get", json!({"key":"units.weight"})).unwrap()["value"], Value::Null);
        call(&c, "set", json!({"key":"units.weight","value":"lb"})).unwrap();
        call(&c, "set", json!({"key":"privacy.lock","value":true})).unwrap();
        call(&c, "set", json!({"key":"profile.name","value":"Marta"})).unwrap();
        let all = call(&c, "all", json!({})).unwrap();
        assert_eq!(all["units.weight"], "lb");
        assert_eq!(all["privacy.lock"], "true");
        assert_eq!(call(&c, "set", json!({"key":"units.weight","value":"stone"})).unwrap_err().code, "invalid_argument");
        assert_eq!(call(&c, "set", json!({"key":"privacy.lock","value":"forse"})).unwrap_err().code, "invalid_argument");
        assert_eq!(call(&c, "set", json!({"key":"reminders.quiet_from","value":"25:00"})).unwrap_err().code, "invalid_argument");
        assert_eq!(call(&c, "set", json!({"key":"x"})).unwrap_err().code, "invalid_argument");
        call(&c, "delete", json!({"key":"profile.name"})).unwrap();
        assert_eq!(call(&c, "get", json!({"key":"profile.name"})).unwrap()["value"], Value::Null);
    }

    #[test]
    fn app_role_accepts_only_the_three_roles() {
        let c = conn();
        assert_eq!(call(&c, "get", json!({"key":"app.role"})).unwrap()["value"], Value::Null);
        for role in ["person", "professional", "both"] {
            call(&c, "set", json!({"key":"app.role","value":role})).unwrap();
            assert_eq!(call(&c, "get", json!({"key":"app.role"})).unwrap()["value"], role);
        }
        assert_eq!(call(&c, "set", json!({"key":"app.role","value":"medico"})).unwrap_err().code, "invalid_argument");
        // Un valore rifiutato non cambia quello salvato.
        assert_eq!(call(&c, "get", json!({"key":"app.role"})).unwrap()["value"], "both");
    }

    #[test]
    fn set_many_is_all_or_nothing() {
        let c = conn();
        let bad = call(&c, "set_many", json!({"values":{"units.weight":"lb","units.distance":"parsec"}}));
        assert!(bad.is_err());
        assert_eq!(call(&c, "get", json!({"key":"units.weight"})).unwrap()["value"], Value::Null);
        call(&c, "set_many", json!({"values":{"units.weight":"lb","units.distance":"mi"}})).unwrap();
        assert_eq!(call(&c, "get", json!({"key":"units.distance"})).unwrap()["value"], "mi");
    }

    #[test]
    fn reminders_crud_and_validation() {
        let c = conn();
        let id = call(&c, "reminders.save", json!({"kind":"custom","title":"Acqua","time":"11:00","weekdays":"1,2,3"})).unwrap()["id"].as_i64().unwrap();
        let r = call(&c, "reminders.get", json!({"id":id})).unwrap();
        assert_eq!(r["title"], "Acqua");
        assert_eq!(r["enabled"], 1);
        call(&c, "reminders.save", json!({"id":id,"kind":"custom","title":"Bere","time":"11:30","enabled":false,"body":"Un bicchiere"})).unwrap();
        let r = call(&c, "reminders.get", json!({"id":id})).unwrap();
        assert_eq!((r["title"].as_str(), r["time"].as_str(), r["enabled"].as_i64(), r["body"].as_str()), (Some("Bere"), Some("11:30"), Some(0), Some("Un bicchiere")));
        call(&c, "reminders.set_enabled", json!({"id":id,"enabled":true})).unwrap();
        assert_eq!(call(&c, "reminders.summary", json!({})).unwrap()["active"], 1);
        for bad in [
            json!({"kind":"x","title":"a","time":"10:00"}),
            json!({"kind":"custom","title":" ","time":"10:00"}),
            json!({"kind":"custom","title":"a","time":"1000"}),
            json!({"kind":"custom","title":"a"}),
            json!({"kind":"custom","title":"a","time":"10:00","weekdays":"8"}),
        ] {
            assert_eq!(call(&c, "reminders.save", bad).unwrap_err().code, "invalid_argument");
        }
        assert_eq!(call(&c, "reminders.save", json!({"id":999,"kind":"custom","title":"a","time":"10:00"})).unwrap_err().code, "not_found");
        assert_eq!(call(&c, "reminders.set_enabled", json!({"id":999,"enabled":true})).unwrap_err().code, "not_found");
        call(&c, "reminders.delete", json!({"id":id})).unwrap();
        assert_eq!(call(&c, "reminders.list", json!({})).unwrap().as_array().unwrap().len(), 0);
        // un promemoria di appuntamento non ha bisogno di un'ora (segue la visita)
        call(&c, "reminders.save", json!({"kind":"appointment","title":"Visite","lead_days":1})).unwrap();
    }

    #[test]
    fn journal_reminders_never_say_what_they_are() {
        let c = conn();
        for kind in ["mind_checkin", "mind_journal", "mind_gratitude", "mind_values", "mind_evening", "mind_day", "mind_time"] {
            let id = call(&c, "reminders.save", json!({"kind":kind,"title":"Diario","body":"testo inventato riservato","time":"21:30","lead_days":1})).unwrap()["id"].clone();
            let r = call(&c, "reminders.get", json!({"id":id})).unwrap();
            assert_eq!((r["kind"].as_str(), r["title"].as_str(), r["body"].as_str(), r["lead_days"].as_i64()), (Some(kind), Some("WellCraft"), Some("È l’ora che hai scelto."), Some(1)));
        }
        assert_eq!(call(&c, "reminders.save", json!({"kind":"mind_journal"})).unwrap_err().code, "invalid_argument", "serve l'ora");
        assert_eq!(call(&c, "reminders.save", json!({"kind":"mind_altro","time":"21:30"})).unwrap_err().code, "invalid_argument");
    }

    #[test]
    fn reminders_master_switch_and_demo_counts() {
        let c = conn();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        let s = call(&c, "reminders.summary", json!({})).unwrap();
        assert_eq!((s["active"].as_i64(), s["total"].as_i64()), (Some(2), Some(4)));
        call(&c, "set", json!({"key":"reminders.enabled","value":"false"})).unwrap();
        assert_eq!(call(&c, "reminders.summary", json!({})).unwrap()["active"], 0);
        let sums = dispatch(&c, "system.summaries", &json!({"date":"2026-12-04"})).unwrap();
        assert_eq!(sums["settings"]["reminders_active"], 0);
    }

    #[test]
    fn mcp_log_add_list_clear() {
        let c = conn();
        call(&c, "mcp_log.add", json!({"client":"Prova locale","command":"training.history.list","summary":"Letti gli allenamenti","at":"2026-12-04T11:02:00"})).unwrap();
        call(&c, "mcp_log.add", json!({"client":"Prova locale","command":"training.next","summary":"Letto il programma","at":"2026-12-03T18:40:00"})).unwrap();
        let l = call(&c, "mcp_log.list", json!({})).unwrap();
        assert_eq!(l[0]["summary"], "Letti gli allenamenti");
        assert_eq!(call(&c, "mcp_log.list", json!({"limit":1})).unwrap().as_array().unwrap().len(), 1);
        assert_eq!(call(&c, "mcp_log.add", json!({"client":"x"})).unwrap_err().code, "invalid_argument");
        assert_eq!(call(&c, "mcp_log.clear", json!({})).unwrap()["deleted"], 2);
        assert_eq!(call(&c, "mcp_log.list", json!({})).unwrap().as_array().unwrap().len(), 0);
    }

    /// Da ogni stato di prima, i permessi nuovi non aprono nulla che fosse chiuso.
    #[test]
    fn old_ai_permissions_become_the_new_ones_without_opening_anything() {
        let values = [None, Some("true"), Some("false")];
        let areas = ["training", "nutrition", "health"];
        for n in 0..81usize {
            let old = [values[n % 3], values[n / 3 % 3], values[n / 9 % 3], values[n / 27 % 3]];
            let c = conn();
            c.execute_batch("DELETE FROM settings WHERE key LIKE 'mcp.%';").unwrap();
            for (k, v) in areas.iter().chain(&["write"]).zip(old) {
                if let Some(v) = v {
                    c.execute("INSERT INTO settings (key, value) VALUES (?1, ?2)", (format!("mcp.allow.{k}"), v)).unwrap();
                }
            }
            c.execute_batch(AREA.migrations[2]).unwrap();
            let on = |k: String| c.query_row("SELECT value FROM settings WHERE key = ?1", [k], |r| r.get::<_, String>(0)).is_ok_and(|v| v == "true");
            for (k, was) in ["training", "nutrition", "health", "mind"].iter().zip([old[0], old[1], old[2], old[2]]) {
                let read = was == Some("true");
                let write = read && old[3] == Some("true");
                assert_eq!((on(format!("mcp.allow.{k}")), on(format!("mcp.allow.{k}.write")), on(format!("mcp.allow.{k}.delete"))), (read, write, write), "{old:?} {k}");
            }
            assert!(!on("mcp.allow.write".into()));
        }
    }

    #[cfg(not(feature = "store"))] // La versione pubblica scarta e non mostra Salute: la prova equivalente è in sync/tests_store.rs.
    #[test]
    fn storage_groups_training_tables() {
        let c = conn();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        let st = call(&c, "storage", json!({})).unwrap();
        let areas = st["areas"].as_array().unwrap();
        let names: Vec<&str> = areas.iter().map(|a| a["area"].as_str().unwrap()).collect();
        assert!(names.contains(&"training") && names.contains(&"nutrition") && names.contains(&"health"));
        assert_eq!(names.iter().filter(|n| **n == "training").count(), 1);
        let sum: i64 = areas.iter().map(|a| a["bytes"].as_i64().unwrap()).sum();
        assert_eq!(sum, st["total_bytes"].as_i64().unwrap());
        assert!(st["total_bytes"].as_i64().unwrap() > 0);
    }

    #[test]
    fn csv_export_quotes_and_rejects_unknown_tables() {
        let c = conn();
        call(&c, "set", json!({"key":"profile.name","value":"Rossi, \"Mario\""})).unwrap();
        let e = call(&c, "export.csv", json!({"table":"settings"})).unwrap();
        assert_eq!(e["file"], "settings.csv");
        assert_eq!(e["csv"], "key,value\nprofile.name,\"Rossi, \"\"Mario\"\"\"\n");
        assert_eq!(call(&c, "export.csv", json!({"table":"sqlite_master"})).unwrap_err().code, "not_found");
    }

    const CSV: &str = "data,esercizio,carico,unità,ripetizioni\n\
        2026-11-02,Panca piana,60,kg,8\n\
        2026-11-02,Panca piana,60,kg,7\n\
        02/11/2026,Rematore,\"62,5\",kg,10\n\
        2026-11-04,Squat,100,lb,5\n\
        2026-11-04,Squat,62.5,,5\n\
        non-una-data,Squat,80,kg,5\n\
        2026-11-04,Stacco,90,kg,\n";

    #[test]
    fn csv_preview_finds_good_and_bad_rows() {
        let c = conn();
        let p = call(&c, "import.csv_preview", json!({"csv": CSV})).unwrap();
        assert_eq!((p["rows"].as_i64(), p["sessions"].as_i64(), p["sets"].as_i64()), (Some(7), Some(2), Some(4)));
        let bad = p["bad"].as_array().unwrap();
        assert_eq!(bad.len(), 3);
        assert_eq!(bad[0]["line"], 6);
        assert_eq!(bad[0]["reason"], "Manca l’unità del carico: «62.5»");
        assert_eq!(bad[1]["reason"], "Data non leggibile");
        assert_eq!(bad[2]["reason"], "Ripetizioni vuote");
        let e = call(&c, "import.csv_preview", json!({"csv": "data,esercizio\n2026-11-02,Panca"})).unwrap_err();
        assert_eq!((e.code.as_str(), e.message.as_str()), ("invalid_file", "Nel file manca la colonna «carico». Non è stato salvato nulla."));
        assert_eq!(call(&c, "import.csv_preview", json!({"csv": ""})).unwrap_err().code, "invalid_file");
        // separatore punto e virgola
        let semi = "data;esercizio;carico;unita;ripetizioni\n2026-11-02;Panca;60;kg;8\n";
        assert_eq!(call(&c, "import.csv_preview", json!({"csv": semi})).unwrap()["sets"], 1);
    }

    /// Il punto è delle migliaia o dei decimali secondo il file.
    #[test]
    fn csv_reads_thousands_from_the_file() {
        for (sep, one, two, want) in [(";", "56.699", "60", 56.699), (";", "56.699", "62.5", 56.699), (";", "1.250", "62,5", 1250.0), (";", "1.250,5", "60", 1250.5), (",", "1.250", "\"62,5\"", 1250.0), (",", "1.250", "62.5", 1.25), (",", "1.250", "60", 1.25)] {
            let csv = ["data,esercizio,carico,unita,ripetizioni".replace(',', sep), ["2026-11-02", "Panca", one, "kg", "8"].join(sep), ["2026-11-02", "Panca", two, "kg", "8"].join(sep)].join("\n");
            let p = csv_preview(&conn(), &csv).unwrap();
            assert_eq!((p.sets.len(), p.sets[0].load_kg), (2, Some(want)), "{csv}");
        }
        // Nello stesso file tutti e due i segni: il punto resta decimale.
        let both = "data;esercizio;carico;unita;ripetizioni\n2026-11-02;Panca;56.699;kg;8\n2026-11-02;Panca;62,5;kg;8\n2026-11-02;Panca;62.5;kg;8\n";
        assert_eq!(csv_preview(&conn(), both).unwrap().sets.iter().map(|x| x.load_kg).collect::<Vec<_>>(), [Some(56.699), Some(62.5), Some(62.5)]);
        // Una durata con la virgola non dice niente dei carichi.
        let long = "data;esercizio;carico;unita;ripetizioni;durata\n2026-11-02;Panca;56.699;kg;8;1,5\n";
        assert_eq!(csv_preview(&conn(), long).unwrap().sets[0].load_kg, Some(56.699));
    }

    /// «nan», «inf» e un giorno di tre cifre non sono valori: si segnalano, non si salvano come altro.
    #[test]
    fn csv_refuses_numbers_and_dates_that_are_not() {
        let c = conn();
        for (row, why) in [("2026-11-02;Panca;nan;kg;8", "Carico non leggibile"), ("2026-11-02;Panca;inf;kg;8", "Carico non leggibile"), ("2026-11-023;Panca;60;kg;8", "Data non leggibile")] {
            let p = call(&c, "import.csv_preview", json!({ "csv": format!("data;esercizio;carico;unita;ripetizioni\n{row}\n") })).unwrap();
            assert_eq!((p["sets"].as_i64(), p["bad"][0]["reason"].as_str()), (Some(0), Some(why)), "{row}");
        }
        let ok = "data;esercizio;carico;unita;ripetizioni\n2026-11-02T10:00:00;Panca;60;kg;8\n";
        assert_eq!(call(&c, "import.csv_preview", json!({ "csv": ok })).unwrap()["sets"], 1);
    }

    #[test]
    fn csv_dates_end_where_they_end() {
        for good in ["2026-12-04", "04/12/2026", "2026-12-04T10:00", "2026-12-04T10:00:00.000Z", "2026-12-04T10:00:00+01:00", "2026-12-04 10:00:00"] {
            assert_eq!(parse_date(good).as_deref(), Some("2026-12-04"), "{good}");
        }
        for bad in ["2026-12-04errore", "2026-12-04Terrore", "2026-12-04T10:00 errore", "2026-12-04-05", "04/12/2026/2025", "04/12", "2026-02-29", ""] {
            assert_eq!(parse_date(bad), None, "{bad}");
        }
    }

    /// Lo storico esportato rientra: unità nell'intestazione, corse senza errori, tipo di serie, RIR, lato e corpo libero.
    #[test]
    fn exported_history_comes_back() {
        let from = conn();
        dispatch(&from, "system.load_demo", &json!({})).unwrap();
        from.execute("UPDATE workout_sets SET set_type = 'warmup', per_side = 1 WHERE id = (SELECT MIN(s.id) FROM workout_sets s JOIN workouts w ON w.id = s.workout_id WHERE w.status = 'done' AND s.done = 1 AND s.reps > 0)", []).unwrap();
        let csv = dispatch(&from, "training.export.history", &json!({ "format": "csv" })).unwrap()["text"].as_str().unwrap().to_string();
        let sets = "SELECT substr(w.started_at, 1, 10) AS day, e.name, s.set_type, s.load_kg, s.reps, s.rir, s.per_side FROM workout_sets s
            JOIN workouts w ON w.id = s.workout_id JOIN exercises e ON e.id = s.exercise_id WHERE w.status = 'done' AND s.done = 1 AND s.reps > 0
            ORDER BY day, e.name, s.set_index, s.id";
        let to = conn();
        let p = call(&to, "import.csv_preview", json!({ "csv": csv })).unwrap();
        // La corsa della demo non entra, e si dice.
        let bad = p["bad"].as_array().unwrap();
        assert_eq!(bad.iter().map(|b| (b["exercise"].as_str(), b["reason"].as_str())).collect::<Vec<_>>(), [(Some("Corsa"), Some("Attività senza serie: da qui si importano solo i pesi"))], "{csv}");
        assert_eq!(p["rows"].as_u64().unwrap(), p["sets"].as_u64().unwrap() + 1);
        call(&to, "import.csv_apply", json!({ "csv": csv })).unwrap();
        let back = rows(&to, sets, []).unwrap();
        assert!(!back.is_empty() && back.iter().any(|s| s["set_type"] == "warmup" && s["per_side"] == 1));
        assert_eq!(back, rows(&from, sets, []).unwrap());
        // Ciò che è rientrato com'era si annulla per intero.
        assert_eq!(call(&to, "import.undo", json!({})).unwrap()["kept_sets"], 0);
        assert_eq!(rows(&to, sets, []).unwrap().len(), 0);
    }

    #[test]
    fn history_rows_without_an_exercise_are_skipped_only_when_empty() {
        let head = "Data;Seduta;Tipo;Esercizio;Serie;Tipo serie;Carico (kg);Ripetizioni;RIR;Per lato;Durata (min);Distanza (km)";
        let csv = format!("{head}\n2026-11-02;Corsa;run;;;;;;;;26,33;5\n2026-11-03;A;strength;Trazioni inventate;1;working;;8;2;no;;\n2026-11-03;A;strength;;1;working;50;8;2;no;;\n2026-11-03;A;strength;Panca inventata;1;boh;50;8;2;no;;\n");
        let p = csv_preview(&conn(), &csv).unwrap();
        assert_eq!((p.rows, p.sets.len(), p.sets[0].load_kg, p.sets[0].rir), (4, 1, None, Some(2)));
        assert_eq!(p.bad.iter().map(|b| (b.line, b.reason.as_str())).collect::<Vec<_>>(), [(2, "Attività senza serie: da qui si importano solo i pesi"), (4, "Manca l’esercizio"), (5, "Valori non validi")]);
        // Una seduta di pesi senza serie resta ignorata, anche con la sua durata.
        let p = csv_preview(&conn(), &format!("{head}\n2026-11-02;Vuota inventata;strength;;;;;;;;26,33;\n")).unwrap();
        assert_eq!((p.rows, p.sets.len(), p.bad.len()), (0, 0, 0));
        // Fuori dalla nostra esportazione un carico vuoto resta un errore.
        assert_eq!(csv_preview(&conn(), "data;esercizio;carico;unita;ripetizioni\n2026-11-02;Trazioni;;kg;8\n").unwrap().bad[0].reason, "Carico non leggibile");
    }

    /// «62,5» senza virgolette in un file diviso da virgole non entra come 62 kg per 5.
    #[test]
    fn rows_wider_than_the_header_are_refused() {
        let head = "data,esercizio,carico (kg),ripetizioni,serie";
        let p = csv_preview(&conn(), &format!("{head}\n2026-12-04,Panca inventata,62,5,8,1\n2026-12-04,Panca inventata,\"62,5\",8,1,,\n")).unwrap();
        assert_eq!((p.rows, p.sets.len(), p.sets[0].load_kg, p.sets[0].reps), (2, 1, Some(62.5), 8));
        assert_eq!((p.bad.len(), p.bad[0].line, p.bad[0].exercise.as_str()), (1, 2, "Panca inventata"));
        assert_eq!(p.bad[0].reason, "Più valori che colonne: un numero con la virgola va tra virgolette");
        // Una colonna senza intestazione in fondo non allarga la tabella.
        let p = csv_preview(&conn(), "data,esercizio,carico (kg),ripetizioni,\n2026-12-04,Panca,62,5,8\n").unwrap();
        assert_eq!((p.sets.len(), p.bad.len()), (0, 1));
    }

    /// Due sedute nello stesso giorno restano due, con il loro nome e con tutte le cifre dei carichi.
    #[test]
    fn sessions_and_loads_survive_export_and_import() {
        let from = conn();
        from.execute_batch("INSERT INTO exercises (id, name, short, muscle, equipment, kind, custom) VALUES (9001, 'Panca inventata', 'Panca', 'altro', 'altro', 'strength', 1);
            INSERT INTO workouts (id, name, kind, started_at, ended_at, status) VALUES (9001, 'Mattina inventata', 'strength', '2026-11-02T08:00:00', '2026-11-02T09:00:00', 'done'), (9002, 'Sera inventata', 'strength', '2026-11-02T18:00:00', '2026-11-02T19:00:00', 'done');
            INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, set_type, load_kg, reps, done) VALUES (9001, 9001, 1, 1, 'working', 56.699, 8, 1), (9002, 9001, 1, 1, 'working', 1250.125, 5, 1);").unwrap();
        let csv = dispatch(&from, "training.export.history", &json!({ "format": "csv" })).unwrap()["text"].as_str().unwrap().to_string();
        let to = conn();
        assert_eq!(call(&to, "import.csv_preview", json!({ "csv": csv })).unwrap()["sessions"], 2);
        assert_eq!(call(&to, "import.csv_apply", json!({ "csv": csv })).unwrap()["sessions"], 2);
        let back = rows(&to, "SELECT w.name, s.set_index, s.load_kg, s.reps FROM workout_sets s JOIN workouts w ON w.id = s.workout_id ORDER BY w.name", []).unwrap();
        assert_eq!(json!(back), json!([{ "name": "Mattina inventata", "set_index": 1, "load_kg": 56.699, "reps": 8 }, { "name": "Sera inventata", "set_index": 1, "load_kg": 1250.125, "reps": 5 }]), "{csv}");
        assert_eq!(call(&to, "import.undo", json!({})).unwrap()["removed_sessions"], 2);
        // Un nome vuoto nella colonna vale come nessun nome; senza la colonna c'è una seduta per giorno.
        let none = "data;seduta;esercizio;carico;unità;ripetizioni\n2026-11-02;;Panca inventata;50;kg;8\n2026-11-02;;Panca inventata;50;kg;7\n";
        for csv in [none.to_string(), none.replace("seduta;", "").replace(";;", ";")] {
            let c = conn();
            assert_eq!(call(&c, "import.csv_preview", json!({ "csv": csv })).unwrap()["sessions"], 1);
            call(&c, "import.csv_apply", json!({ "csv": csv })).unwrap();
            assert_eq!(json!(rows(&c, "SELECT name FROM workouts", []).unwrap()), json!([{ "name": "Seduta importata" }]));
        }
    }

    #[test]
    fn csv_apply_creates_sessions_and_undo_removes_them() {
        let c = conn();
        let before = dispatch(&c, "system.export_all", &json!({})).unwrap();
        let r = call(&c, "import.csv_apply", json!({"csv": CSV})).unwrap();
        assert_eq!((r["sessions"].as_i64(), r["sets"].as_i64(), r["exercises_created"].as_i64()), (Some(2), Some(4), Some(1)));
        let n: i64 = c.query_row("SELECT COUNT(*) FROM workout_sets WHERE done = 1", [], |r| r.get(0)).unwrap();
        assert_eq!(n, 4);
        // 100 lb = 45,36 kg
        let kg: f64 = c.query_row("SELECT load_kg FROM workout_sets ws JOIN exercises e ON e.id = ws.exercise_id WHERE e.name = 'Squat'", [], |r| r.get(0)).unwrap();
        assert_eq!(kg, 45.36);
        // il secondo insieme della Panca sta nella stessa posizione del primo
        let pos: Vec<i64> = rows(&c, "SELECT position FROM workout_sets ws JOIN exercises e ON e.id = ws.exercise_id WHERE e.name = 'Panca piana' ORDER BY set_index", []).unwrap().iter().map(|r| r["position"].as_i64().unwrap()).collect();
        assert_eq!(pos, vec![1, 1]);
        assert_eq!(call(&c, "import.last", json!({})).unwrap()["sets"], 4);
        call(&c, "import.undo", json!({})).unwrap();
        let mut after = dispatch(&c, "system.export_all", &json!({})).unwrap();
        // import.last viene tolto dall'annullamento: le tabelle tornano come prima
        assert_eq!(before["tables"]["workouts"], after["tables"]["workouts"]);
        assert_eq!(before["tables"]["exercises"], after["tables"]["exercises"]);
        after["tables"]["settings"] = before["tables"]["settings"].clone();
        assert_eq!(before["tables"], after["tables"]);
        assert_eq!(call(&c, "import.undo", json!({})).unwrap_err().code, "not_found");
    }

    /// Annullare l'importazione toglie solo ciò che veniva dal file.
    #[test]
    fn undoing_an_import_keeps_what_the_person_added_or_changed() {
        let c = conn();
        let n = |sql: &str| c.query_row(sql, [], |r| r.get::<_, i64>(0)).unwrap();
        let day = |d: u32| format!("2026-11-{d:02};Panca inventata;50;kg;8\n2026-11-{d:02};Panca inventata;50;kg;7\n2026-11-{d:02};Remata inventata;40;kg;10\n");
        let r = call(&c, "import.csv_apply", json!({ "csv": format!("data;esercizio;carico;unità;ripetizioni\n{}{}{}{}", day(2), day(3), day(4), day(5)) })).unwrap();
        assert_eq!((r["sessions"].as_i64(), r["sets"].as_i64()), (Some(4), Some(12)));
        assert!(!call(&c, "import.last", json!({})).unwrap().to_string().contains("added") && call(&c, "all", json!({})).unwrap()["import.last"].is_null());
        let w = |d: u32| n(&format!("SELECT id FROM workouts WHERE started_at LIKE '2026-11-{d:02}%'"));
        let bench = n("SELECT id FROM exercises WHERE name = 'Panca inventata'");
        // Giorno 2: una serie aggiunta a mano. Giorno 3: una serie importata corretta. Giorno 4: solo una nota. Giorno 5: niente.
        c.execute("INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, set_type, load_kg, reps, done) VALUES (?1, ?2, 1, 3, 'working', 60, 5, 1)", (w(2), bench)).unwrap();
        c.execute("UPDATE workout_sets SET reps = 9 WHERE workout_id = ?1 AND exercise_id = ?2 AND set_index = 2", (w(3), bench)).unwrap();
        c.execute("UPDATE workouts SET note = 'Spalla stanca, nota inventata' WHERE id = ?1", [w(4)]).unwrap();
        let r = call(&c, "import.undo", json!({})).unwrap();
        assert_eq!(r, json!({ "removed_sessions": 1, "removed_sets": 11, "kept_sets": 2 }));
        let left = rows(&c, "SELECT substr(w.started_at, 1, 10) AS d, s.load_kg, s.reps, s.set_index FROM workouts w LEFT JOIN workout_sets s ON s.workout_id = w.id ORDER BY d", []).unwrap();
        assert_eq!(json!(left), json!([
            { "d": "2026-11-02", "load_kg": 60.0, "reps": 5, "set_index": 1 }, { "d": "2026-11-03", "load_kg": 50.0, "reps": 9, "set_index": 1 },
            { "d": "2026-11-04", "load_kg": null, "reps": null, "set_index": null }]));
        assert_eq!((n("SELECT COUNT(*) FROM exercises WHERE name = 'Panca inventata'"), n("SELECT COUNT(*) FROM exercises WHERE name = 'Remata inventata'")), (1, 0));
    }

    /// Anche il lato e la posizione sono correzioni della persona, e un esercizio rinominato o completato è suo.
    #[test]
    fn undoing_an_import_keeps_side_position_and_edited_exercises() {
        const HEAD: &str = "data;esercizio;carico;unità;ripetizioni\n";
        let names = ["Alfa inventato", "Beta inventato", "Gamma inventato", "Delta inventato"];
        let csv = names.iter().fold(HEAD.to_string(), |t, n| t + &format!("2026-11-02;{n};50;kg;8\n"));
        // `old`: un'importazione fatta prima, senza identificatore e senza i campi nuovi.
        for old in [false, true] {
            let c = conn();
            let n = |sql: &str| c.query_row(sql, [], |r| r.get::<_, i64>(0)).unwrap();
            call(&c, "import.csv_apply", json!({ "csv": csv })).unwrap();
            if old {
                let text: String = c.query_row("SELECT value FROM settings WHERE key = 'import.last'", [], |r| r.get(0)).unwrap();
                let mut v: Value = serde_json::from_str(&text).unwrap();
                v.as_object_mut().unwrap().retain(|k, _| k != "id" && k != "made");
                for s in v["added"].as_array_mut().unwrap() { s.as_array_mut().unwrap().truncate(5); }
                c.execute("UPDATE settings SET value = ?1 WHERE key = 'import.last'", [v.to_string()]).unwrap();
            }
            let set = |name: &str, what: &str| c.execute(&format!("UPDATE workout_sets SET {what} WHERE exercise_id = (SELECT id FROM exercises WHERE name = ?1)"), [name]).unwrap();
            set(names[0], "per_side = 1");
            if !old { set(names[1], "position = 9"); }
            let gamma = n("SELECT id FROM exercises WHERE name = 'Gamma inventato'");
            call_training(&c, json!({ "id": gamma, "name": "Gamma mio inventato", "muscle": "Petto", "equipment": "Manubri" }));
            let r = call(&c, "import.undo", json!({})).unwrap();
            let kept = if old { 1 } else { 2 };
            assert_eq!(r, json!({ "removed_sessions": 0, "removed_sets": 4 - kept, "kept_sets": kept }), "old: {old}");
            assert_eq!(n("SELECT COUNT(*) FROM exercises WHERE name = 'Gamma mio inventato'"), 1);
            assert_eq!(n("SELECT COUNT(*) FROM exercises WHERE name = 'Delta inventato'"), 0);
        }
        // Basta il nome cambiato, con il resto com'era.
        let c = conn();
        call(&c, "import.csv_apply", json!({ "csv": csv })).unwrap();
        c.execute("UPDATE exercises SET name = 'Delta mio', short = 'Delta mio' WHERE name = 'Delta inventato'", []).unwrap();
        call(&c, "import.undo", json!({})).unwrap();
        assert_eq!(c.query_row("SELECT COUNT(*) FROM exercises WHERE name = 'Delta mio'", [], |r| r.get::<_, i64>(0)).unwrap(), 1);
    }
    fn call_training(c: &Connection, a: Value) {
        dispatch(c, "training.exercises.save", &a).unwrap();
    }

    /// Una seduta a cui la persona ha dato un nome è sua: restano il nome e il giorno.
    #[test]
    fn undoing_an_import_keeps_a_renamed_session() {
        let c = conn();
        let csv = "data;esercizio;carico;unità;ripetizioni\n2026-11-02;Panca inventata;50;kg;8\n2026-11-03;Panca inventata;50;kg;8\n";
        call(&c, "import.csv_apply", json!({ "csv": csv })).unwrap();
        assert!(!call(&c, "import.last", json!({})).unwrap().to_string().contains("named"));
        let id: i64 = c.query_row("SELECT id FROM workouts WHERE started_at LIKE '2026-11-02%'", [], |r| r.get(0)).unwrap();
        dispatch(&c, "training.workout.rename", &json!({ "id": id, "name": "Prima gara inventata" })).unwrap();
        let r = call(&c, "import.undo", json!({})).unwrap();
        assert_eq!((r["removed_sessions"].as_i64(), r["removed_sets"].as_i64()), (Some(1), Some(2)));
        let left = rows(&c, "SELECT name FROM workouts", []).unwrap();
        assert_eq!(json!(left), json!([{ "name": "Prima gara inventata" }]));
    }

    /// Un altro programma importa mentre qui si annulla: la sua importazione resta annullabile.
    #[test]
    fn undoing_waits_for_an_import_in_progress() {
        let dir = std::env::temp_dir().join(format!("wc-annulla-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let db = dir.join("a.sqlite").to_str().unwrap().to_string();
        let a = crate::store::open(&db).unwrap();
        let csv = |d: &str| json!({ "csv": format!("data;esercizio;carico;unità;ripetizioni\n{d};Panca inventata;50;kg;8\n") });
        let first = call(&a, "import.csv_apply", csv("2026-11-02")).unwrap()["id"].clone();
        let b = crate::store::open(&db).unwrap();
        a.execute_batch("BEGIN IMMEDIATE; UPDATE settings SET value = json_set(value, '$.id', 'altra') WHERE key = 'import.last'").unwrap();
        let other = std::thread::spawn(move || {
            call(&b, "import.undo", json!({ "id": first })).map_err(|e| e.code)
        });
        std::thread::sleep(std::time::Duration::from_millis(600));
        a.execute_batch("COMMIT").unwrap();
        assert_eq!(other.join().unwrap().unwrap_err(), "changed");
        assert_eq!(call(&a, "import.last", json!({})).unwrap()["id"], "altra");
        drop(a);
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// Due finestre: «Annulla» vale per l'importazione confermata, non per quella arrivata nel frattempo.
    #[test]
    fn undo_refuses_another_import() {
        let c = conn();
        let csv = |d: &str| json!({ "csv": format!("data;esercizio;carico;unità;ripetizioni\n{d};Panca inventata;50;kg;8\n") });
        let first = call(&c, "import.csv_apply", csv("2026-11-02")).unwrap()["id"].clone();
        assert!(first.is_string() && call(&c, "import.last", json!({})).unwrap()["id"] == first);
        let second = call(&c, "import.csv_apply", csv("2026-11-03")).unwrap()["id"].clone();
        assert_ne!(first, second);
        assert_eq!(call(&c, "import.undo", json!({ "id": first })).unwrap_err().code, "changed");
        assert_eq!(c.query_row("SELECT COUNT(*) FROM workouts", [], |r| r.get::<_, i64>(0)).unwrap(), 2);
        assert_eq!(call(&c, "import.undo", json!({ "id": second })).unwrap()["removed_sessions"], 1);
    }

    /// Gli id liberati si riusano: una seduta nuova non va via al posto di quella importata, e un esercizio messo in una scheda resta.
    #[test]
    fn undoing_an_import_never_touches_what_came_after() {
        let c = conn();
        let n = |sql: &str| c.query_row(sql, [], |r| r.get::<_, i64>(0)).unwrap();
        call(&c, "import.csv_apply", json!({ "csv": "data;esercizio;carico;unità;ripetizioni\n2026-11-02;Panca inventata;50;kg;8\n" })).unwrap();
        c.execute("DELETE FROM workouts", []).unwrap();
        c.execute("INSERT INTO workouts (name, started_at, status) VALUES ('Seduta mia inventata', '2026-11-09T10:00:00', 'done')", []).unwrap();
        let (w, e) = (n("SELECT id FROM workouts"), n("SELECT id FROM exercises WHERE name = 'Panca inventata'"));
        c.execute("INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, set_type, load_kg, reps, done) VALUES (?1, ?2, 1, 1, 'working', 50, 8, 1)", (w, e)).unwrap();
        c.execute("INSERT INTO load_changes (exercise_id, at, to_kg, reason) VALUES (?1, '2026-11-09', 52, 'prova')", [e]).unwrap();
        assert_eq!(call(&c, "import.undo", json!({})).unwrap()["removed_sets"], 0);
        assert_eq!((n("SELECT COUNT(*) FROM workouts"), n("SELECT COUNT(*) FROM workout_sets")), (1, 1));
        // Usato solo da un cambio di carico: l'annullamento riesce lo stesso e l'esercizio resta.
        call(&c, "import.csv_apply", json!({ "csv": "data;esercizio;carico;unità;ripetizioni\n2026-11-03;Remata inventata;50;kg;8\n" })).unwrap();
        let e = n("SELECT id FROM exercises WHERE name = 'Remata inventata'");
        c.execute("INSERT INTO load_changes (exercise_id, at, to_kg, reason) VALUES (?1, '2026-11-09', 52, 'prova')", [e]).unwrap();
        assert_eq!(call(&c, "import.undo", json!({})).unwrap()["removed_sets"], 1);
        assert_eq!((n("SELECT COUNT(*) FROM workouts"), n("SELECT COUNT(*) FROM exercises WHERE name = 'Remata inventata'")), (1, 1));
    }

    #[test]
    fn csv_apply_reuses_existing_exercises_and_keeps_nothing_on_error() {
        let c = conn();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        let name: String = c.query_row("SELECT name FROM exercises LIMIT 1", [], |r| r.get(0)).unwrap();
        let ex_before: i64 = c.query_row("SELECT COUNT(*) FROM exercises", [], |r| r.get(0)).unwrap();
        let csv = format!("data,esercizio,carico,unità,ripetizioni\n2026-11-02,{name},50,kg,8\n");
        let r = call(&c, "import.csv_apply", json!({"csv": csv})).unwrap();
        assert_eq!(r["exercises_created"], 0);
        let ex_after: i64 = c.query_row("SELECT COUNT(*) FROM exercises", [], |r| r.get(0)).unwrap();
        assert_eq!(ex_before, ex_after);
        let w_before: i64 = c.query_row("SELECT COUNT(*) FROM workouts", [], |r| r.get(0)).unwrap();
        let err = call(&c, "import.csv_apply", json!({"csv": "data,esercizio,carico,unità,ripetizioni\nx,Panca,1,kg,1\n"})).unwrap_err();
        assert_eq!(err.code, "invalid_file");
        let w_after: i64 = c.query_row("SELECT COUNT(*) FROM workouts", [], |r| r.get(0)).unwrap();
        assert_eq!(w_before, w_after);
    }

    #[test]
    fn full_export_import_keeps_settings_and_reminders() {
        let c = conn();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        call(&c, "set", json!({"key":"units.weight","value":"lb"})).unwrap();
        let dump = dispatch(&c, "system.export_all", &json!({})).unwrap();
        dispatch(&c, "system.reset_all", &json!({})).unwrap();
        assert_eq!(call(&c, "reminders.list", json!({})).unwrap().as_array().unwrap().len(), 0);
        assert_eq!(call(&c, "storage", json!({})).unwrap()["total_bytes"], 0);
        dispatch(&c, "system.import_all", &dump).unwrap();
        assert_eq!(call(&c, "get", json!({"key":"units.weight"})).unwrap()["value"], "lb");
        assert_eq!(call(&c, "reminders.list", json!({})).unwrap().as_array().unwrap().len(), 4);
        let bad = dispatch(&c, "system.import_all", &json!({"format":"altro","tables":{}}));
        assert_eq!(bad.unwrap_err().code, "invalid_file");
        // l'importazione fallita non ha toccato nulla
        assert_eq!(call(&c, "reminders.list", json!({})).unwrap().as_array().unwrap().len(), 4);
    }

    #[test]
    fn sync_state_three_way() {
        assert_eq!(sync_state(Some("a"), "a", None), "no_copy");
        assert_eq!(sync_state(None, "a", None), "no_copy");
        assert_eq!(sync_state(Some("a"), "b", Some("b")), "same");
        assert_eq!(sync_state(Some("a"), "b", Some("a")), "local_changed");
        assert_eq!(sync_state(Some("a"), "a", Some("c")), "copy_changed");
        assert_eq!(sync_state(Some("a"), "b", Some("c")), "conflict");
        assert_eq!(sync_state(None, "b", Some("c")), "conflict");
        assert_eq!(sync_state(None, "b", Some("b")), "same");
    }

    #[test]
    fn fingerprint_survives_round_trip_and_ignores_sync_keys() {
        let c = conn();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        let f1 = call(&c, "sync.fingerprint", json!({})).unwrap()["fingerprint"].clone();
        // le chiavi di sincronizzazione non cambiano l'impronta
        call(&c, "sync.mark", json!({"at":"2026-12-04T17:05:00"})).unwrap();
        call(&c, "set", json!({"key":"sync.local","value":"true"})).unwrap();
        assert_eq!(call(&c, "sync.fingerprint", json!({})).unwrap()["fingerprint"], f1);
        // esporta, importa in un archivio nuovo, riesporta: stessa impronta
        let dump = dispatch(&c, "system.export_all", &json!({})).unwrap();
        let d = conn();
        dispatch(&d, "system.import_all", &dump).unwrap();
        assert_eq!(call(&d, "sync.fingerprint", json!({})).unwrap()["fingerprint"], f1);
        // un 78.0 che torna 78 (passaggio da Swift) non cambia l'impronta
        let a = json!({"tables":{"m":[{"v":78.0,"k":"x"}]}});
        let b = json!({"tables":{"m":[{"k":"x","v":78}]}});
        assert_eq!(fingerprint(&a), fingerprint(&b));
        assert_ne!(fingerprint(&a), fingerprint(&json!({"tables":{"m":[{"k":"x","v":78.5}]}})));
        // l'impronta di un'esportazione data coincide con quella calcolata sull'archivio
        assert_eq!(call(&c, "sync.fingerprint", json!({"dump": dump})).unwrap()["fingerprint"], f1);
    }

    #[test]
    fn sync_compare_reports_changes_on_each_side() {
        let c = conn();
        dispatch(&c, "system.load_demo", &json!({})).unwrap();
        assert_eq!(call(&c, "sync.compare", json!({})).unwrap()["state"], "no_copy");
        // copia fatta: base = dati attuali
        let copy = dispatch(&c, "system.export_all", &json!({})).unwrap();
        call(&c, "sync.mark", json!({"at":"2026-12-04T17:05:00"})).unwrap();
        let r = call(&c, "sync.compare", json!({"copy": copy})).unwrap();
        assert_eq!(r["state"], "same");
        assert_eq!(r["base_at"], "2026-12-04T17:05:00");
        // modifica qui: la copia è rimasta quella nota
        call(&c, "set", json!({"key":"units.weight","value":"lb"})).unwrap();
        assert_eq!(call(&c, "sync.compare", json!({"copy": copy})).unwrap()["state"], "local_changed");
        // la copia cambia altrove (un'altra copia con dati diversi): tutti e due cambiati
        let mut other = copy.clone();
        other["tables"]["reminders"] = json!([]);
        assert_eq!(call(&c, "sync.compare", json!({"copy": other})).unwrap()["state"], "conflict");
        // senza modifiche qui, solo la copia cambiata
        call(&c, "set", json!({"key":"units.weight","value":"kg"})).unwrap();
        assert_eq!(call(&c, "sync.compare", json!({"copy": other})).unwrap()["state"], "copy_changed");
        // senza una base nota e con dati diversi: conflitto
        call(&c, "delete", json!({"key":"sync.base"})).unwrap();
        assert_eq!(call(&c, "sync.compare", json!({"copy": other})).unwrap()["state"], "conflict");
    }
}
