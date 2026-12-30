//! Ciò che la tua IA cancella si può recuperare e ciò che scrive in Salute resta annotato e si può annullare.
//!
//! - `trash`: il contenuto di una voce di allenamento o nutrizione cancellata dall'IA, con tutto ciò che va via con
//!   lei (le serie di una seduta, i giorni di un programma). Le righe si conservano nella forma dei pacchetti, con gli
//!   id globali: ripristinarle è una scrittura normale e torna anche sugli altri dispositivi.
//! - `health_trash`: lo stesso per Salute, peso, misure e foto. Sta fra le tabelle di Salute, così segue gli stessi
//!   consensi e gli stessi filtri. I suoi id escono negativi, per non confondersi con quelli di `trash`.
//! - `ai_changes`: com'era una voce di Salute o del corpo prima che l'IA la scrivesse. È una tabella di Salute: segue
//!   gli stessi filtri e gli stessi consensi.

use super::*;

pub const AREA: Area = Area {
    name: "trash",
    migrations: &["CREATE TABLE trash (id INTEGER PRIMARY KEY, cmd TEXT NOT NULL, area TEXT NOT NULL, title TEXT NOT NULL,
        client TEXT NOT NULL, at TEXT NOT NULL, content TEXT NOT NULL, restored_at TEXT);"],
    tables: &["trash"],
    handle,
    summary: |_, _| Ok(Value::Null),
    seed_demo: |_| Ok(()),
};

pub struct Deletable {
    pub cmd: &'static str,
    pub area: &'static str,
    what: &'static str,
    /// Il titolo della voce, da `?1` = id (o nome).
    title: &'static str,
}

const fn d(cmd: &'static str, area: &'static str, what: &'static str, title: &'static str) -> Deletable {
    Deletable { cmd, area, what, title }
}

/// Le cancellazioni consentite all'IA: singole voci. Mai i consensi, le condivisioni, o in blocco.
pub const DELETABLE: &[Deletable] = &[
    d("training.exercises.delete", "training", "Esercizio", "SELECT name FROM exercises WHERE id = ?1"),
    d("training.programs.delete", "training", "Scheda", "SELECT name FROM programs WHERE id = ?1"),
    d("plans.delete", "training", "Programma", "SELECT name FROM activity_plans WHERE id = ?1"),
    d("training.workout.delete", "training", "Allenamento", "SELECT name || ' del ' || substr(started_at, 1, 10) FROM workouts WHERE id = ?1"),
    d("training.set.delete", "training", "Serie", "SELECT e.name || ', serie ' || s.set_index FROM workout_sets s JOIN exercises e ON e.id = s.exercise_id WHERE s.id = ?1"),
    d("training.workout.remove_exercise", "training", "Esercizio della seduta", "SELECT e.name || ' in ' || w.name || ' del ' || substr(w.started_at, 1, 10) FROM workout_sets s JOIN workouts w ON w.id = s.workout_id JOIN exercises e ON e.id = s.exercise_id WHERE s.workout_id = ?1 AND s.exercise_id = ?2"),
    d("training.timers.delete", "training", "Timer", "SELECT name FROM timer_presets WHERE id = ?1"),
    d("training.stretch.delete", "training", "Stretching", "SELECT name FROM stretch_routines WHERE id = ?1"),
    d("training.gyms.delete", "training", "Palestra", "SELECT name FROM gyms WHERE id = ?1"),
    d("nutrition.foods.delete", "nutrition", "Alimento", "SELECT name FROM foods WHERE id = ?1"),
    d("nutrition.diary.delete", "nutrition", "Diario", "SELECT f.name || ', ' || d.meal || ' del ' || d.date FROM diary d JOIN foods f ON f.id = d.food_id WHERE d.id = ?1 UNION ALL SELECT COALESCE(label, 'Voce veloce') || ', ' || meal || ' del ' || date FROM quick_entries WHERE id = -?1"),
    d("nutrition.diary.quick_delete", "nutrition", "Diario", "SELECT COALESCE(label, 'Voce veloce') || ', ' || meal || ' del ' || date FROM quick_entries WHERE id = ?1"),
    d("nutrition.recipes.delete", "nutrition", "Ricetta", "SELECT name FROM recipes WHERE id = ?1"),
    d("nutrition.meals.delete", "nutrition", "Pasto salvato", "SELECT name FROM saved_meals WHERE id = ?1"),
    d("nutrition.shopping.remove", "nutrition", "Spesa", "SELECT name FROM shopping_extra WHERE name = trim(?1)"),
    d("pantry.remove", "nutrition", "Dispensa", "SELECT name FROM pantry_items WHERE id = ?1"),
    d("pantry.batch.remove", "nutrition", "Meal-prep", "SELECT name FROM pantry_batches WHERE id = ?1"),
    d("brain.profile.delete", "training", "Profilo", "SELECT 'Il tuo profilo' FROM athlete_profile WHERE id = 1 AND ?1 IS NULL"),
    d("health.documents.delete", "health", "Documento", "SELECT title FROM documents WHERE id = ?1"),
    d("health.appointments.delete", "health", "Appuntamento", "SELECT title || ' del ' || substr(starts_at, 1, 10) FROM appointments WHERE id = ?1"),
    d("health.prep.delete", "health", "Preparazione della visita", "SELECT text FROM visit_prep WHERE id = ?1"),
    d("health.measurements.delete", "health", "Misura", "SELECT CASE kind WHEN 'pressure' THEN 'Pressione' WHEN 'heart_rate' THEN 'Battito' WHEN 'glucose' THEN 'Glicemia' WHEN 'temperature' THEN 'Temperatura' WHEN 'weight' THEN 'Peso' WHEN 'spo2' THEN 'Saturazione' WHEN 'sleep' THEN 'Sonno' ELSE 'Misura' END || ' del ' || substr(at, 1, 10) FROM measurements WHERE id = ?1"),
    d("health.journal.delete", "health", "Nota", "SELECT substr(text, 1, 60) FROM journal WHERE id = ?1"),
    d("labs.delete", "health", "Esame", "SELECT name || ' del ' || date FROM lab_results WHERE id = ?1"),
    d("health.medicines.delete", "health", "Farmaco o integratore", "SELECT name FROM medicines WHERE id = ?1"),
    d("health.about.delete", "health", "Voce di «Su di te»", "SELECT substr(text, 1, 60) FROM about_me WHERE id = ?1"),
    d("health.composition.delete", "health", "Composizione corporea", "SELECT 'Rilevazione del ' || date FROM body_composition WHERE id = ?1"),
    d("nutrition.totals.delete", "nutrition", "Totale del giorno", "SELECT 'Totale del ' || date FROM day_totals WHERE date = ?1 AND source = ?2"),
    d("training.totals.delete", "training", "Totali importati", "SELECT CASE WHEN ?3 IS NULL THEN 'Totali' ELSE name END || ' del ' || date FROM exercise_totals WHERE date = ?1 AND source = ?2 AND (?3 IS NULL OR name = ?3) LIMIT 1"),
    d("docs.delete", "training", "Documento", "SELECT title FROM area_docs WHERE id = ?1"),
    d("health.deadlines.delete", "health", "Scadenza", "SELECT title FROM deadlines WHERE id = ?1"),
    d("training.body.delete", "health", "Misura del corpo", "SELECT CASE kind WHEN 'weight' THEN 'Peso' ELSE 'Misura' END || ' del ' || date FROM body_metrics WHERE id = ?1"),
    d("training.photos.delete", "health", "Foto", "SELECT 'Foto del ' || date FROM progress_photos WHERE id = ?1"),
    d("nutrition.weight_goals.delete", "health", "Obiettivo di peso", "SELECT 'Obiettivo del ' || start_date FROM weight_goals WHERE id = ?1"),
    d("notes.delete", "training", "Nota", "SELECT substr(text, 1, 60) FROM quick_notes WHERE 'n' || id = ?1 UNION ALL SELECT substr(text, 1, 60) FROM journal WHERE sorted IS NOT NULL AND 's' || id = ?1"),
    // Si conserva nel cestino di Salute, ma il permesso è quello del Diario: vedi `list` e `area`.
    d("mind.entries.delete", "health", "Voce del Diario", "SELECT 'Voce del Diario del ' || date FROM mind_entries WHERE id = ?1"),
    d("reflections.delete", "health", "Riflessione del Diario", "SELECT 'Riflessione del ' || date FROM mind_reflections WHERE id = ?1"),
];

/// Dove si conserva: una nota veloce di Salute sta fra i dati di Salute anche dopo.
fn kept_in(conn: &Connection, x: &Deletable, args: &Value) -> &'static str {
    // Un documento segue la sua area anche nel cestino: chi non può leggere Nutrizione non ne vede il titolo.
    if x.cmd == "docs.delete" {
        let food = conn.query_row("SELECT area = 'nutrition' FROM area_docs WHERE id = ?1", [args["id"].as_i64()], |r| r.get(0)).unwrap_or(false);
        return if food { "nutrition" } else { "training" };
    }
    if x.cmd == "notes.delete" && args["id"].as_str().is_some_and(|i| i.starts_with('s')) { "health" } else { x.area }
}

pub fn deletable(cmd: &str) -> Option<&'static Deletable> {
    DELETABLE.iter().find(|x| x.cmd == cmd)
}

fn last_seq(conn: &Connection) -> CoreResult<i64> {
    Ok(conn.query_row("SELECT COALESCE(MAX(seq), 0) FROM _sync_log", [], |r| r.get(0))?)
}

fn touched(conn: &Connection, after: i64) -> CoreResult<Vec<(String, String)>> {
    Ok(rows(conn, "SELECT tbl, gid, MIN(seq) AS s FROM _sync_log WHERE seq > ?1 AND tbl != '_conflict' GROUP BY tbl, gid ORDER BY s", [after])?
        .iter()
        .map(|r| (r["tbl"].as_str().unwrap_or("").to_string(), r["gid"].as_str().unwrap_or("").to_string()))
        .collect())
}

const KEPT: &[&str] = &["consents", "consent_log", "access_log"];

/// Esegue la cancellazione per finta e restituisce tutto ciò che toglie o cambia, com'era prima.
fn capture(conn: &Connection, x: &Deletable, args: &Value) -> CoreResult<Vec<Value>> {
    let all = specs(conn)?;
    let spec = |t: &str| all.iter().find(|s| s.name == t);
    let area = kept_in(conn, x, args);
    let mut found = Vec::new();
    {
        let tx = conn.unchecked_transaction()?;
        let seq = last_seq(conn)?;
        dispatch(conn, x.cmd, args)?;
        for (t, g) in touched(conn, seq)? {
            if let Some(s) = spec(&t) {
                found.push((t, g.clone(), snapshot(conn, s, &g)?.map(|x| x.row)));
            }
        }
        tx.rollback()?;
    }
    let mut out = Vec::new();
    for (t, g, after) in found {
        // Registri e consensi restano come la cancellazione li lascia: il recupero non riapre un accesso.
        if KEPT.contains(&t.as_str()) {
            continue;
        }
        if area != "health" && sensitive_tables().contains(&t.as_str()) {
            return Err(CoreError::new("not_allowed", "Questa cancellazione toccherebbe dati di Salute o del corpo: si fa solo nell'app."));
        }
        let Some(before) = snapshot(conn, spec(&t).unwrap(), &g)? else { continue };
        match after {
            None => out.push(json!({ "tbl": t, "gid": g, "op": "del", "row": before.row })),
            Some(a) if a != before.row => out.push(json!({ "tbl": t, "gid": g, "op": "set", "row": before.row, "after": a })),
            _ => {}
        }
    }
    if !out.iter().any(|x| x["op"] == "del") {
        return Err(CoreError::new("not_found", "Non c'è niente da cancellare con questo id, o la voce fa parte dell'app."));
    }
    Ok(out)
}

/// `delete {cmd, args, client, preview}`: cancella una voce e ne conserva il contenuto, tutto o niente.
fn delete(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let x = deletable(crate::store::s(a, "cmd")?).ok_or_else(|| CoreError::new("not_allowed", "Questa voce si cancella solo nell'app."))?;
    let args = &a["args"];
    // Di norma la voce si indica con l'id (o il nome); un esercizio dentro una seduta, con la coppia.
    let keys: Vec<_> = if x.cmd.ends_with(".totals.delete") {
        let mut k = vec![to_sql(&args["date"]), to_sql(&args["source"])];
        if x.area == "training" {
            k.push(to_sql(&args["name"]));
        }
        k
    } else if args["workout_id"].is_null() {
        vec![to_sql(if args["id"].is_null() { &args["name"] } else { &args["id"] })]
    } else {
        vec![to_sql(&args["workout_id"]), to_sql(&args["exercise_id"])]
    };
    let title: Option<String> = conn.query_row(x.title, rusqlite::params_from_iter(keys), |r| r.get(0)).optional()?;
    let title = title.ok_or_else(|| CoreError::not_found(x.what))?;
    let items = capture(conn, x, args)?;
    let gone = items.iter().filter(|i| i["op"] == "del").count();
    let mut out = json!({ "what": x.what, "title": title, "rows": gone, "recoverable": true });
    let accesses = items.iter().filter(|i| i["tbl"] == "shares" && i["op"] == "del" && i["row"]["revoked_at"].is_null()).count();
    if accesses > 0 {
        out["accesses_revoked"] = json!(accesses);
    }
    if a["preview"] != false {
        out["preview"] = json!(true);
        return Ok(out);
    }
    // Prima di eliminare: dopo, la voce non dice più di che area era.
    let area = kept_in(conn, x, args);
    let tx = conn.unchecked_transaction()?;
    dispatch(conn, x.cmd, args)?;
    let health = area == "health";
    conn.execute(
        &format!("INSERT INTO {} (cmd, area, title, client, at, content) VALUES (?1,?2,?3,?4,?5,?6)", if health { "health_trash" } else { "trash" }),
        (x.cmd, area, &title, a["client"].as_str().unwrap_or(""), now_label(), json!(items).to_string()),
    )?;
    out["trash_id"] = json!(if health { -conn.last_insert_rowid() } else { conn.last_insert_rowid() });
    tx.commit()?;
    out["deleted"] = json!(true);
    Ok(out)
}

fn not_restorable(m: impl Into<String>) -> CoreError {
    CoreError::new("not_restorable", m)
}

/// Scrive i valori di una riga (tutte le colonne, o solo alcune) come una modifica di questo dispositivo.
fn put(conn: &Connection, s: &Spec, gid: &str, row: &Value) -> CoreResult<()> {
    let vals = match unpack_row(conn, s, row)? {
        Unpacked::Values(v) => v,
        Unpacked::Missing(..) => return Err(not_restorable("Manca qualcosa a cui questa voce era collegata, cancellato dopo: ripristina prima quello.")),
    };
    write_row(conn, s, gid, vals, None).map_err(|e| match e {
        rusqlite::Error::SqliteFailure(f, _) if f.code == rusqlite::ErrorCode::ConstraintViolation => not_restorable("Nel frattempo c'è già una voce uguale."),
        e => e.into(),
    })
}

/// Rimette una riga sparita, com'era prima della cancellazione fatta in `at`.
pub(super) fn revive(conn: &Connection, s: &Spec, gid: &str, mut row: Value, at: &str) -> CoreResult<()> {
    let exists = |sql: &str| -> CoreResult<bool> { Ok(conn.query_row(sql, [], |r| r.get(0))?) };
    // Una sola scheda in uso, una sola seduta in corso.
    if s.name == "programs" && row["active"] == 1 && exists("SELECT EXISTS(SELECT 1 FROM programs WHERE active = 1)")? {
        row["active"] = json!(0);
    }
    if s.name == "workouts" && row["status"] == "active" && exists("SELECT EXISTS(SELECT 1 FROM workouts WHERE status = 'active')")? {
        return Err(not_restorable("C'è un'altra seduta in corso: finiscila prima."));
    }
    // Chi vedeva il documento ha perso l'accesso con la cancellazione: non lo riprende da solo.
    if s.name == "shares" && row["revoked_at"].is_null() {
        row["revoked_at"] = json!(at);
    }
    put(conn, s, gid, &row)
}

/// La tabella e l'id in quella tabella, da un id come esce da `list`.
fn place(id: i64) -> (&'static str, i64) {
    if id < 0 { ("health_trash", id.saturating_neg()) } else { ("trash", id) }
}

/// Che cosa può contenere una voce del cestino: ciò che `capture` ci mette. La voce arriva anche da un altro dispositivo o da
/// un file, e ripristinarla è una scrittura fatta qui: non deve poter dare un consenso o un permesso, né riscrivere un registro.
fn may_hold(conn: &Connection, table: &str, it: &Value) -> CoreResult<bool> {
    let tbl = it["tbl"].as_str().unwrap_or("");
    let ours = AREAS.iter().any(|a| !["privacy", "trash", "context", "sync", "pro"].contains(&a.name) && a.tables.contains(&tbl));
    Ok(ours
        && !KEPT.contains(&tbl)
        && !["health_trash", "ai_changes", "mcp_log"].contains(&tbl)
        && (table == "health_trash" || !sensitive_tables().contains(&tbl))
        && it["row"].is_object()
        && !device_only(it)
        && !base_row(conn, &json!({ "tbl": tbl, "gid": it["gid"], "op": "put", "row": it["row"] }))?)
}

fn put_back(conn: &Connection, id: i64) -> CoreResult<Value> {
    let (table, id) = place(id);
    let t = crate::store::row(conn, &format!("SELECT * FROM {table} WHERE id = ?1"), [id], "voce eliminata")?;
    if !t["restored_at"].is_null() {
        return Err(CoreError::new("already_restored", "Questa voce è già stata ripristinata."));
    }
    let mut items: Vec<Value> = serde_json::from_str(t["content"].as_str().unwrap_or("[]"))?;
    for it in &items {
        if !may_hold(conn, table, it)? {
            return Err(not_restorable("Versione non leggibile"));
        }
    }
    let all = specs(conn)?;
    let order = topo(&all);
    let pos = |i: &Value| order.iter().position(|x| i["tbl"] == x.as_str()).unwrap_or(usize::MAX);
    // Prima ciò che era sparito, dai genitori ai figli; poi ciò che era solo cambiato.
    items.sort_by_key(|i| (i["op"] != "del", pos(i)));
    let tx = conn.unchecked_transaction()?;
    for it in &items {
        let (tbl, gid) = (it["tbl"].as_str().unwrap_or(""), it["gid"].as_str().unwrap_or(""));
        let Some(s) = all.iter().find(|s| s.name == tbl) else { continue };
        let cur = snapshot(conn, s, gid)?;
        if it["op"] == "del" {
            if cur.is_some() {
                continue;
            }
            revive(conn, s, gid, it["row"].clone(), t["at"].as_str().unwrap_or(""))?;
        } else if let Some(cur) = cur {
            let mut back = Map::new();
            for (k, v) in it["row"].as_object().into_iter().flatten() {
                if *v != it["after"][k] && cur.row[k] == it["after"][k] {
                    back.insert(k.clone(), v.clone());
                }
            }
            if !back.is_empty() {
                put(conn, s, gid, &Value::Object(back))?;
            }
        }
    }
    conn.execute(&format!("UPDATE {table} SET restored_at = ?1 WHERE id = ?2"), (now_label(), id))?;
    crate::files::back(conn)?;
    tx.commit()?;
    Ok(json!({ "restored": true, "title": t["title"] }))
}

/// - `delete {cmd, args, client, preview?}`: per il collegamento dell'IA e, con `client` vuoto, per «Annulla» nell'app.
/// - `forget`: toglie per sempre ciò che ha eliminato la persona; risponde come `empty`.
/// - `list {areas?}` → ciò che si può recuperare, dal più recente. `area {id}` → l'area di una voce, e chi l'ha eliminata.
/// - `flip {items, to}`: «Annulla» e «Ripristina» di una scheda della chat, tutto o niente.
/// - `restore {id}`; `empty`: elimina per sempre → {deleted, documents, photos}: i nomi dei file che l'app deve togliere.
fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        "delete" => delete(conn, a),
        "list" => {
            let mut list = rows(conn, "SELECT id, cmd, area, title, client, at, id AS n FROM trash WHERE restored_at IS NULL AND client != ''
                UNION ALL SELECT -id, cmd, area, title, client, at, id FROM health_trash WHERE restored_at IS NULL AND client != '' ORDER BY at DESC, n DESC", [])?;
            // Il Diario si conserva nel cestino di Salute ma ha il suo permesso.
            for r in &mut list {
                if r["cmd"].as_str().is_some_and(|c| c.starts_with("mind.") || c.starts_with("reflections.")) {
                    r["area"] = json!("mind");
                }
            }
            if cfg!(feature = "store") {
                list.retain(|r| r["area"] != "health");
            }
            if let Some(areas) = a["areas"].as_array() {
                list.retain(|r| areas.contains(&r["area"]));
            }
            for r in &mut list {
                r.as_object_mut().map(|m| m.remove("n"));
                r["what"] = json!(deletable(r["cmd"].as_str().unwrap_or("")).map_or("Voce", |x| x.what));
            }
            Ok(json!(list))
        }
        "area" => {
            let (table, id) = place(crate::store::i(a, "id")?);
            crate::store::row(conn, &format!("SELECT CASE WHEN cmd LIKE 'mind.%' OR cmd LIKE 'reflections.%' THEN 'mind' ELSE area END AS area, client FROM {table} WHERE id = ?1"), [id], "voce eliminata")
        }
        "restore" => put_back(conn, crate::store::i(a, "id")?),
        "flip" => flip(conn, a),
        // `forget`: ciò che ha eliminato la persona (`client` vuoto) resta recuperabile solo per i secondi di «Annulla», poi va via.
        "empty" | "forget" => {
            // Ciò che l'app dell'App Store non elenca, «Svuota» non lo elimina.
            let shown = if cfg!(feature = "store") { "NOT (area = 'health' AND cmd NOT LIKE 'mind.%' AND cmd NOT LIKE 'reflections.%')" } else { "1" };
            let only = &format!("WHERE {shown}{}", if cmd == "forget" { " AND client = ''" } else { "" });
            let (mut docs, mut photos, mut own) = (Vec::new(), Vec::new(), Vec::new());
            for r in rows(conn, &format!("SELECT content FROM health_trash {only} UNION ALL SELECT content FROM trash {only}"), [])? {
                // Una voce che non si legge si elimina lo stesso.
                let items: Vec<Value> = serde_json::from_str(r["content"].as_str().unwrap_or("[]")).unwrap_or_default();
                for it in items.iter().filter(|i| i["op"] == "del") {
                    let (col, list) = match it["tbl"].as_str() {
                        Some("documents") => ("file_path", &mut docs),
                        Some("progress_photos") => ("path", &mut photos),
                        Some("area_docs") => ("file_path", &mut own),
                        _ => continue,
                    };
                    let Some(file) = it["row"][col].as_str().filter(|f| !f.is_empty()) else { continue };
                    list.push(file.to_string());
                }
            }
            for l in [&mut docs, &mut photos, &mut own] {
                l.sort();
                l.dedup();
            }
            let tx = conn.unchecked_transaction()?;
            let n = conn.execute(&format!("DELETE FROM trash {only}"), [])? + conn.execute(&format!("DELETE FROM health_trash {only}"), [])?;
            // Un file ancora in uso (voce ripristinata, o altra copia che si può rimettere) non si tocca. Gli altri restano segnati
            // finché l'app non li ha tolti davvero: se si chiude a metà, ci riprova all'avvio.
            for (tbl, l) in [("documents", &mut docs), ("progress_photos", &mut photos), ("area_docs", &mut own)] {
                *l = crate::files::free(&tx, tbl, std::mem::take(l))?;
                for f in l.iter() {
                    crate::files::ask(&tx, tbl, Some(f))?;
                }
            }
            tx.commit()?;
            Ok(json!({ "deleted": n, "documents": docs, "photos": photos, "area_docs": own }))
        }
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: trash.{cmd}"))),
    }
}

// ---------- «Annulla» e «Ripristina» nella chat ----------

/// Ciò che accompagna una scrittura e non è una scelta della persona: torna indietro con lei, ma non la blocca se è cambiato.
const BESIDE: &[&str] = &["trash", "health_trash", "ai_changes"];

/// Fin dove è arrivato il registro delle scritture: da qui `flip_record` guarda che cosa è cambiato.
pub fn mark(conn: &Connection) -> CoreResult<i64> {
    last_seq(conn)
}

/// Ciò che «Annulla» può toccare: i dati della persona. Consensi, permessi, registri e stato della sincronizzazione mai.
fn may_flip(it: &Value) -> bool {
    let tbl = it["tbl"].as_str().unwrap_or("");
    let ours = AREAS.iter().any(|a| !["privacy", "context", "sync", "pro"].contains(&a.name) && a.tables.contains(&tbl));
    (ours || BESIDE.contains(&tbl)) && !KEPT.contains(&tbl) && tbl != "mcp_log"
        && ["before", "after"].iter().all(|k| !device_only(&json!({ "tbl": tbl, "gid": it["gid"], "row": it[*k] })))
}

/// Le voci cambiate dopo `since`, con com'erano (in `old`, una copia fatta prima) e come sono: [{tbl, gid, before, after}].
/// `None` se una non si può riportare indietro: allora «Annulla» non si promette.
pub fn flip_record(conn: &Connection, old: &Connection, since: i64) -> CoreResult<Option<Vec<Value>>> {
    let all = specs(conn)?;
    let mut out = Vec::new();
    for (t, g) in touched(conn, since)? {
        // I registri di ciò che è stato fatto restano: annullare non cancella la traccia.
        if ["access_log", "mcp_log"].contains(&t.as_str()) {
            continue;
        }
        let Some(s) = all.iter().find(|s| s.name == t) else { return Ok(None) };
        let (before, after) = (snapshot(old, s, &g)?.map(|x| x.row), snapshot(conn, s, &g)?.map(|x| x.row));
        if before != after {
            let it = json!({ "tbl": t, "gid": g, "before": before, "after": after });
            if !may_flip(&it) {
                return Ok(None);
            }
            out.push(it);
        }
    }
    Ok(Some(out))
}

/// Esegue una modifica e annota ogni voce toccata, per `flip`: prima la fa per finta, così sa che cosa guardare com'era.
/// `f` si esegue due volte: deve solo scrivere nell'archivio, senza aprire una transazione sua.
pub fn recorded(conn: &Connection, f: impl Fn() -> CoreResult<()>) -> CoreResult<String> {
    let all = specs(conn)?;
    let row_of = |t: &str, g: &str| -> CoreResult<Option<Value>> {
        let s = all.iter().find(|s| s.name == t).ok_or_else(|| not_restorable("Questa modifica non si potrebbe annullare."))?;
        Ok(snapshot(conn, s, g)?.map(|x| x.row))
    };
    let seen = {
        let tx = conn.unchecked_transaction()?;
        let seq = last_seq(conn)?;
        f()?;
        let seen = touched(conn, seq)?;
        tx.rollback()?;
        seen
    };
    let tx = conn.unchecked_transaction()?;
    let mut before: HashMap<(String, String), Option<Value>> = HashMap::new();
    for (t, g) in seen {
        let row = row_of(&t, &g)?;
        before.insert((t, g), row);
    }
    let seq = last_seq(conn)?;
    f()?;
    let mut items = Vec::new();
    for (t, g) in touched(conn, seq)? {
        // Una riga nuova ha un id globale nuovo a ogni giro: prima non c'era.
        let (was, now) = (before.remove(&(t.clone(), g.clone())).flatten(), row_of(&t, &g)?);
        if was != now {
            items.push(json!({ "tbl": t, "gid": g, "before": was, "after": now }));
        }
    }
    tx.commit()?;
    Ok(json!(items).to_string())
}

/// `flip {items, to: "before" | "after"}`: riporta le voci a com'erano prima della modifica, o di nuovo a come le aveva lasciate.
/// Tutto o niente. Se una voce non è più come la modifica l'aveva lasciata, o se tornando indietro si toccherebbe
/// qualcosa che la modifica non aveva toccato, non si scrive: è lavoro della persona.
fn flip(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let (from, to) = match crate::store::s(a, "to")? {
        "before" => ("after", "before"),
        "after" => ("before", "after"),
        _ => return Err(CoreError::arg("to")),
    };
    // Arrivano come testo, così come il cancello li ha scritti: passando per l'app 77.0 diventerebbe 77 e sembrerebbe cambiato.
    let items: Vec<Value> = match &a["items"] {
        Value::String(s) => serde_json::from_str(s)?,
        v => v.as_array().cloned().unwrap_or_default(),
    };
    if items.is_empty() {
        return Err(CoreError::arg("items"));
    }
    let all = specs(conn)?;
    let order = topo(&all);
    let mut plan = Vec::new();
    for it in &items {
        let (t, g) = (it["tbl"].as_str().unwrap_or(""), it["gid"].as_str().unwrap_or(""));
        if !may_flip(it) {
            return Err(CoreError::new("not_allowed", "Questa modifica si cambia solo dalla sua pagina."));
        }
        let s = all.iter().find(|s| s.name == t).ok_or_else(|| not_restorable("Versione non leggibile"))?;
        let now = snapshot(conn, s, g)?.map(|x| x.row).unwrap_or(Value::Null);
        if now != it[from] && !BESIDE.contains(&t) {
            let shown = if now.is_null() { &it[from] } else { &now };
            let name = ["name", "title", "text", "label"].iter().find_map(|k| shown[*k].as_str().filter(|x| !x.is_empty()));
            let Some(n) = name.map(|n| n.chars().take(60).collect::<String>()) else {
                return Err(CoreError::new("changed", "Una delle voci è cambiata dopo questa modifica. Non ho toccato nulla."));
            };
            return Err(CoreError::new("changed", format!("«{n}» è cambiato dopo questa modifica. Non ho toccato nulla.")));
        }
        plan.push((order.iter().position(|x| x == t).unwrap_or(usize::MAX), s, g, now, &it[to]));
    }
    let tx = conn.unchecked_transaction()?;
    let seq = last_seq(conn)?;
    // Prima spariscono i figli, poi i genitori; poi tornano i genitori, poi i figli.
    plan.sort_by_key(|p| p.0);
    for (_, s, g, now, goal) in plan.iter().rev() {
        if goal.is_null() && !now.is_null() {
            conn.execute(&format!("DELETE FROM {} WHERE gid = ?1", s.name), [g])?;
        }
    }
    // Una sola scheda in uso: prima si spegne quella che lascia il posto.
    plan.sort_by_key(|p| (p.0, p.4["active"] == 1));
    for (_, s, g, _, goal) in plan.iter().filter(|p| !p.4.is_null()) {
        put(conn, s, g, goal)?;
    }
    // Descriverebbe serie che non ci sono più, e «Annulla importazione» le cercherebbe ancora.
    if items.iter().any(|i| i["tbl"] == "workout_sets") {
        conn.execute("DELETE FROM settings WHERE key = 'import.last'", [])?;
    }
    let ours: HashSet<(&str, &str)> = items.iter().map(|i| (i["tbl"].as_str().unwrap_or(""), i["gid"].as_str().unwrap_or(""))).collect();
    if touched(conn, seq)?.iter().any(|(t, g)| !ours.contains(&(t.as_str(), g.as_str())) && !BESIDE.contains(&t.as_str())) {
        return Err(CoreError::new("changed", "Dopo questa modifica hai aggiunto altro che andrebbe perso. Non ho toccato nulla."));
    }
    for (_, s, g, _, goal) in &plan {
        if snapshot(conn, s, g)?.map(|x| x.row).unwrap_or(Value::Null) != **goal && !BESIDE.contains(&s.name.as_str()) {
            return Err(not_restorable("Non riesco a riportare tutto com'era. Non ho toccato nulla."));
        }
    }
    crate::files::back(conn)?;
    tx.commit()?;
    Ok(json!({ "to": to, "rows": items.len() }))
}

// ---------- Salute: ciò che l'IA ha scritto ----------

/// Tabella e nome della voce. I registri (accessi, consensi) non si annullano.
const WATCHED: &[(&str, &str)] = &[
    ("documents", "Documento"), ("appointments", "Appuntamento"), ("visit_prep", "Preparazione della visita"), ("measurements", "Misura"),
    ("journal", "Nota"), ("deadlines", "Scadenza"), ("lab_results", "Esame"), ("medicines", "Farmaco o integratore"), ("medicine_doses", "Assunzione segnata"), ("about_me", "Voce di «Su di te»"), ("body_composition", "Composizione corporea"), ("consents", "Consenso"), ("body_metrics", "Misura del corpo"), ("steps", "Passi"),
    ("weight_goals", "Obiettivo di peso"), ("progress_photos", "Foto"),
    ("mind_checkins", "Check-in del Diario"), ("mind_entries", "Voce del Diario"), ("mind_sleep", "Ore di sonno"), ("mind_reflections", "Riflessione del Diario"),
];

/// Esegue una scrittura dell'IA e annota ogni voce di Salute o del corpo che ha aggiunto o cambiato, con com'era prima: da lì
/// si annulla (non c'è più una conferma; `pending` vuol dire «si può ancora annullare»).
/// Tutto o niente: se l'annotazione non si scrive, non resta nemmeno la modifica.
pub fn watched(conn: &Connection, client: &str, cmd: &str, f: impl FnOnce() -> CoreResult<Value>) -> CoreResult<Value> {
    // I comandi che scrivono in quelle tabelle possono stare dentro una transazione; gli altri aprono la loro.
    let whole = ["health.", "mind.", "sleep.", "reflections.", "training.body.", "training.photos.", "nutrition.steps.", "nutrition.weight_goals.", "notes."].iter().any(|p| cmd.starts_with(p));
    let outer = if whole { Some(crate::store::begin(conn)?) } else { None };
    let all = specs(conn)?;
    let mut before: HashMap<(String, String), Value> = HashMap::new();
    for s in all.iter().filter(|s| WATCHED.iter().any(|w| w.0 == s.name)) {
        for r in rows(conn, &format!("SELECT * FROM {}", s.name), [])? {
            before.insert((s.name.clone(), r["gid"].as_str().unwrap_or("").to_string()), pack_row(conn, s, &r)?);
        }
    }
    let seq = last_seq(conn)?;
    let out = f()?;
    let tx = crate::store::begin(conn)?;
    for (t, g) in touched(conn, seq)? {
        if !WATCHED.iter().any(|w| w.0 == t) {
            continue;
        }
        let Some(s) = all.iter().find(|s| s.name == t) else { continue };
        let after = snapshot(conn, s, &g)?.map(|x| x.row);
        let old = before.remove(&(t.clone(), g.clone()));
        if after == old {
            continue;
        }
        let text = |v: &Option<Value>| v.as_ref().map(Value::to_string);
        // Già in attesa: resta com'era prima della prima scrittura dell'IA. Se in mezzo l'ha cambiata la persona, si riparte da lì:
        // annullare non deve togliere ciò che ha scritto lei.
        let last: Option<Option<String>> = conn.query_row("SELECT after FROM ai_changes WHERE tbl = ?1 AND row_gid = ?2 AND status = 'pending'", (&t, &g), |r| r.get(0)).optional()?;
        if let Some(last) = last {
            if last.as_deref().and_then(|x| serde_json::from_str::<Value>(x).ok()) != old {
                conn.execute("UPDATE ai_changes SET before = ?1 WHERE tbl = ?2 AND row_gid = ?3 AND status = 'pending'", (text(&old), &t, &g))?;
            }
        }
        let n = conn.execute("UPDATE ai_changes SET after = ?1, at = ?2, client = ?3 WHERE tbl = ?4 AND row_gid = ?5 AND status = 'pending'", (text(&after), now_label(), client, &t, &g))?;
        if n == 0 {
            conn.execute(
                "INSERT INTO ai_changes (at, client, tbl, row_gid, before, after) VALUES (?1,?2,?3,?4,?5,?6)",
                (now_label(), client, &t, &g, text(&old), text(&after)),
            )?;
        }
    }
    tx.commit()?;
    if let Some(outer) = outer {
        outer.commit()?;
    }
    Ok(out)
}

fn ai_title(tbl: &str, r: &Value) -> String {
    let t = |k: &str| r[k].as_str().filter(|x| !x.is_empty()).map(str::to_string);
    let n = |k: &str| r[k].as_f64().map(|x| format!("{x}").replace('.', ",")).unwrap_or_default();
    match tbl {
        "measurements" => {
            let kind = match r["kind"].as_str().unwrap_or("") {
                "pressure" => "Pressione", "heart_rate" => "Battito", "glucose" => "Glicemia", "temperature" => "Temperatura",
                "weight" => "Peso", "spo2" => "Saturazione", "sleep" => "Sonno", _ => "Misura",
            };
            let second = if r["value2"].is_null() { String::new() } else { format!("/{}", n("value2")) };
            format!("{kind} {}{second} {}", n("value"), r["unit"].as_str().unwrap_or(""))
        }
        "body_metrics" => format!("{} {} {}", if r["kind"] == "weight" { "Peso" } else { "Misura" }, n("value"), r["unit"].as_str().unwrap_or("")),
        "steps" => format!("{} passi del {}", n("count"), r["date"].as_str().unwrap_or("")),
        "medicines" => t("name").unwrap_or_else(|| "Voce".into()),
        "medicine_doses" => format!("Segnato il {}", r["date"].as_str().unwrap_or("")),
        "body_composition" => format!("Rilevazione del {}", r["date"].as_str().unwrap_or("")),
        "weight_goals" => format!("Traguardo {} kg", n("target_kg")),
        "mind_checkins" => format!("Check-in del Diario del {}", r["date"].as_str().unwrap_or("")),
        "mind_reflections" => format!("Riflessione del {}", r["date"].as_str().unwrap_or("")),
        "mind_sleep" => format!("Sonno del {}", r["date"].as_str().unwrap_or("")),
        "mind_entries" => format!("Voce del Diario del {}", r["date"].as_str().unwrap_or("")),
        _ => t("title").or_else(|| t("text")).unwrap_or_else(|| "Voce".into()),
    }
}

/// `ai.list {all?, limit?}` → [{id, at, client, tbl, row_id, what, title, new, status}]; `ai.confirm {id}`; `ai.undo {id}`.
pub(crate) fn ai(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    if cmd == "ai.list" {
        let all = specs(conn)?;
        let sql = format!("SELECT * FROM ai_changes {} ORDER BY at DESC, id DESC LIMIT {}", if a["all"] == true { "WHERE status != 'undone'" } else { "WHERE status = 'pending'" }, a["limit"].as_i64().unwrap_or(-1));
        let mut out = Vec::new();
        for c in rows(conn, &sql, [])? {
            let (tbl, gid) = (c["tbl"].as_str().unwrap_or(""), c["row_gid"].as_str().unwrap_or(""));
            let (Some(s), Some((_, what))) = (all.iter().find(|s| s.name == tbl), WATCHED.iter().find(|w| w.0 == tbl)) else { continue };
            if cfg!(feature = "store") && super::health_tables().contains(&tbl) {
                continue;
            }
            let cur = snapshot(conn, s, gid)?.map(|x| x.row);
            // Una voce cancellata dopo non ha più nulla da confermare.
            if cur.is_none() && !c["after"].is_null() {
                continue;
            }
            // Si annulla solo se la voce è ancora come l'ha lasciata l'IA (stessa regola di `ai.undo`).
            let same = cur == c["after"].as_str().and_then(|t| serde_json::from_str::<Value>(t).ok());
            let undoable = same && c["status"] == "pending" && tbl != "consents";
            let row_id: Option<i64> = conn.query_row(&format!("SELECT rowid FROM {tbl} WHERE gid = ?1"), [gid], |r| r.get(0)).optional()?;
            let shown = cur.or_else(|| c["before"].as_str().and_then(|t| serde_json::from_str(t).ok())).unwrap_or(Value::Null);
            out.push(json!({ "id": c["id"], "at": c["at"], "client": c["client"], "tbl": tbl, "row_id": row_id, "what": what,
                "title": ai_title(tbl, &shown), "new": c["before"].is_null(), "status": c["status"], "undoable": undoable }));
        }
        return Ok(json!(out));
    }
    let id = crate::store::i(a, "id")?;
    let c = crate::store::row(conn, "SELECT * FROM ai_changes WHERE id = ?1 AND status = 'pending'", [id], "voce da confermare")?;
    let status = match cmd {
        "ai.confirm" => "confirmed",
        "ai.undo" => "undone",
        _ => return Err(CoreError::new("unknown_command", format!("Comando sconosciuto: health.{cmd}"))),
    };
    if status == "undone" {
        let (tbl, gid) = (c["tbl"].as_str().unwrap_or(""), c["row_gid"].as_str().unwrap_or(""));
        if tbl == "consents" {
            return Err(CoreError::new("not_allowed", "Un consenso si revoca dalla sua pagina."));
        }
        let all = specs(conn)?;
        let s = all.iter().find(|s| s.name == tbl && WATCHED.iter().any(|w| w.0 == tbl)).ok_or_else(|| CoreError::not_found("voce"))?;
        let read = |k: &str| c[k].as_str().map(serde_json::from_str::<Value>).transpose();
        if snapshot(conn, s, gid)?.map(|x| x.row) != read("after")? {
            return Err(CoreError::new("changed", "Questa voce è cambiata dopo: correggila dalla sua pagina."));
        }
        match read("before")? {
            None if tbl == "documents" => {
                let used: bool = conn.query_row("SELECT EXISTS(SELECT 1 FROM shares s JOIN documents d ON d.id = s.document_id WHERE d.gid = ?1)
                    OR EXISTS(SELECT 1 FROM visit_prep p JOIN documents d ON d.id = p.document_id WHERE d.gid = ?1)", [gid], |r| r.get(0))?;
                if used {
                    return Err(CoreError::new("changed", "Questo documento è già condiviso o collegato a una visita: eliminalo dalla sua pagina."));
                }
                // Il comando toglie anche il documento dai consensi che lo mostravano.
                let doc: i64 = conn.query_row("SELECT id FROM documents WHERE gid = ?1", [gid], |r| r.get(0))?;
                dispatch(conn, "health.documents.delete", &json!({ "id": doc }))?;
            }
            None => {
                let prepared: bool = tbl == "appointments" && conn.query_row("SELECT EXISTS(SELECT 1 FROM visit_prep p JOIN appointments a ON a.id = p.appointment_id WHERE a.gid = ?1)", [gid], |r| r.get(0))?;
                if prepared {
                    return Err(CoreError::new("changed", "Questa visita ha già una preparazione: eliminala dalla sua pagina."));
                }
                conn.execute(&format!("DELETE FROM {tbl} WHERE gid = ?1"), [gid])?;
            }
            Some(row) => put(conn, s, gid, &row)?,
        }
    }
    conn.execute("UPDATE ai_changes SET status = ?1 WHERE id = ?2", (status, id))?;
    Ok(json!({ "id": id, "status": status }))
}
