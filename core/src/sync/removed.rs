//! Voci eliminate in blocco da un altro dispositivo: da 20 in un giorno in su, qui ne resta una copia per 30 giorni.
//!
//! La copia sta in `_sync_removed`, che non si sincronizza e non si esporta: chi manda le cancellazioni non può togliere anche
//! quella. Il giorno è quello in cui le cancellazioni arrivano, non quello che il pacchetto dichiara. Le righe si segnano subito,
//! perché un blocco non sa quante ne porteranno i prossimi; se a fine giornata le voci sono meno di 20, si tolgono.
//!
//! Non si copia mai: ciò che cancella «Cancella tutto», ciò che il server toglie quando si ritira un consenso, le note (quelle
//! eliminate per sempre non devono tornare), consensi e registri. Il server dell'IA non tiene copie.

use super::*;

const MANY: usize = 20;
const KEEP_DAYS: i64 = 30;

/// Le tabelle che la persona conta come voci. Le altre righe (i giorni di una scheda, gli ingredienti di una ricetta) seguono la
/// loro voce: da sole fanno parte di una modifica, per esempio un piano importato di nuovo.
const ENTRIES: &[&str] = &[
    "exercises", "programs", "activity_plans", "workouts", "workout_sets", "timer_presets", "stretch_routines", "gyms", "body_metrics", "progress_photos",
    "foods", "diary", "quick_entries", "recipes", "saved_meals", "water", "steps", "weight_goals", "pantry_items", "pantry_batches",
    "documents", "appointments", "visit_prep", "measurements", "journal", "deadlines", "mind_checkins", "mind_entries", "reminders",
    "area_docs", "lab_results", "lab_favorites", "medicines", "medicine_doses", "about_me", "body_composition", "day_totals", "exercise_totals",
];

/// Voci che, se se ne va anche la voce a cui appartengono, non si contano a parte: 25 serie di un allenamento sono un allenamento.
const OWNED: &[(&str, &str, &str)] = &[("workout_sets", "workout_id", "workouts"), ("visit_prep", "appointment_id", "appointments"), ("foods", "recipe_id", "recipes")];

fn keepable(tbl: &str) -> bool {
    AREAS.iter().any(|a| !["privacy", "trash", "context", "sync", "pro"].contains(&a.name) && a.tables.contains(&tbl))
        && !["settings", "consents", "consent_log", "access_log", "health_trash", "ai_changes", "mcp_log"].contains(&tbl)
}

/// Da chiamare subito prima di togliere una riga cancellata da un altro dispositivo: la segna, con ciò che va via con lei.
pub(super) fn keep(conn: &Connection, all: &[Spec], s: &Spec, gid: &str, row: &Value) -> CoreResult<()> {
    if holds_for_ai(conn)? || !keepable(&s.name) {
        return Ok(());
    }
    let at = now_label();
    keep_row(conn, all, s, gid, row, &at, 0)
}

fn keep_row(conn: &Connection, all: &[Spec], s: &Spec, gid: &str, row: &Value, at: &str, depth: usize) -> CoreResult<()> {
    conn.execute(
        "INSERT OR REPLACE INTO _sync_removed (tbl, gid, day, at, row) VALUES (?1,?2,?3,?4,?5)",
        (&s.name, gid, &at[..10], at, row.to_string()),
    )?;
    let id: Option<i64> = if s.natural || depth > 4 { None } else { conn.query_row(&format!("SELECT id FROM {} WHERE gid = ?1", s.name), [gid], |r| r.get(0)).optional()? };
    let Some(id) = id else { return Ok(()) };
    for c in all.iter().filter(|c| keepable(&c.name)) {
        for rf in c.refs.iter().filter(|r| r.parent == s.name && r.kind == RefKind::Col && !r.nullable) {
            for r in rows(conn, &format!("SELECT * FROM {} WHERE {} = ?1", c.name, rf.col), [id])? {
                if let Some(g) = r["gid"].as_str() {
                    keep_row(conn, all, c, g, &pack_row(conn, c, &r)?, at, depth + 1)?;
                }
            }
        }
    }
    Ok(())
}

struct Kept {
    tbl: String,
    gid: String,
    at: String,
    row: Value,
    back: bool,
    entry: bool,
}

/// Le righe segnate, giorno per giorno, con le voci riconosciute.
fn days(conn: &Connection) -> CoreResult<BTreeMap<String, Vec<Kept>>> {
    let mut out: BTreeMap<String, Vec<Kept>> = BTreeMap::new();
    for r in rows(conn, "SELECT * FROM _sync_removed ORDER BY at", [])? {
        let t = |k: &str| r[k].as_str().unwrap_or("").to_string();
        let row = serde_json::from_str(r["row"].as_str().unwrap_or("")).unwrap_or(Value::Null);
        out.entry(t("day")).or_default().push(Kept { tbl: t("tbl"), gid: t("gid"), at: t("at"), row, back: r["back"] == 1, entry: false });
    }
    for list in out.values_mut() {
        let there: HashSet<(String, String)> = list.iter().map(|k| (k.tbl.clone(), k.gid.clone())).collect();
        for k in list.iter_mut() {
            let owned = OWNED.iter().any(|(t, col, parent)| k.tbl == *t && k.row[*col].as_str().is_some_and(|g| there.contains(&(parent.to_string(), g.to_string()))));
            k.entry = k.back || ENTRIES.contains(&k.tbl.as_str()) && !owned && !rewritten(conn, k)?;
        }
    }
    Ok(out)
}

/// Una giornata del diario riscritta toglie le voci e le rimette uguali con un altro id: quelle non mancano.
fn rewritten(conn: &Connection, k: &Kept) -> CoreResult<bool> {
    let v = |c: &str| to_sql(&k.row[c]);
    Ok(match k.tbl.as_str() {
        "diary" => conn.query_row(
            "SELECT EXISTS(SELECT 1 FROM diary d JOIN foods f ON f.id = d.food_id WHERE d.date IS ?1 AND d.meal IS ?2 AND f.gid IS ?3 AND d.grams IS ?4)",
            [v("date"), v("meal"), v("food_id"), v("grams")],
            |r| r.get(0),
        )?,
        "quick_entries" => conn.query_row(
            "SELECT EXISTS(SELECT 1 FROM quick_entries WHERE date IS ?1 AND meal IS ?2 AND label IS ?3 AND kcal IS ?4)",
            [v("date"), v("meal"), v("label"), v("kcal")],
            |r| r.get(0),
        )?,
        _ => false,
    })
}

/// Toglie le copie scadute e i giorni passati rimasti sotto soglia.
pub(super) fn prune(conn: &Connection) -> CoreResult<()> {
    if conn.query_row("SELECT NOT EXISTS(SELECT 1 FROM _sync_removed)", [], |r| r.get::<_, bool>(0))? {
        return Ok(());
    }
    conn.execute("DELETE FROM _sync_removed WHERE at < ?1", [days_ago(KEEP_DAYS)])?;
    let today = now_label()[..10].to_string();
    for (day, list) in days(conn)? {
        if day != today && list.iter().filter(|k| k.entry).count() < MANY {
            conn.execute("DELETE FROM _sync_removed WHERE day = ?1", [day])?;
        }
    }
    Ok(())
}

/// Ciò che si può rimettere: i giorni con almeno 20 voci, senza quelle già tornate.
fn waiting_back(conn: &Connection) -> CoreResult<Vec<Kept>> {
    prune(conn)?;
    Ok(days(conn)?.into_values().filter(|l| l.iter().filter(|k| k.entry).count() >= MANY).flatten().filter(|k| !k.back).collect())
}

/// `removed.get` → {count, at, days}: una riga sola, anche se i giorni sono più d'uno.
pub(super) fn get(conn: &Connection) -> CoreResult<Value> {
    let list = waiting_back(conn)?;
    let at = list.iter().filter(|k| k.entry).map(|k| k.at.as_str()).max();
    Ok(json!({ "count": list.iter().filter(|k| k.entry).count(), "at": at, "days": KEEP_DAYS }))
}

/// `removed.restore` → {restored, left}: rimette le voci come una modifica di questo dispositivo, quindi tornano anche sugli
/// altri. Una voce che non può tornare (per esempio ce n'è già una uguale) resta nella copia e non ferma le altre.
pub(super) fn restore_all(conn: &Connection) -> CoreResult<Value> {
    let tx = conn.unchecked_transaction()?;
    let mut list = waiting_back(conn)?;
    let all = specs(conn)?;
    let order = topo(&all);
    list.sort_by_key(|k| order.iter().position(|t| *t == k.tbl).unwrap_or(usize::MAX));
    let mut here: HashSet<(String, String)> = HashSet::new();
    let (mut restored, mut left) = (0, 0);
    for k in &list {
        let Some(s) = all.iter().find(|s| s.name == k.tbl) else { continue };
        // Una riga che non è una voce torna solo con la sua.
        let follows = s.refs.iter().any(|r| r.kind == RefKind::Col && !r.nullable && k.row[&r.col].as_str().is_some_and(|g| here.contains(&(r.parent.clone(), g.to_string()))))
            || OWNED.iter().any(|(t, col, parent)| k.tbl == *t && k.row[*col].as_str().is_some_and(|g| here.contains(&(parent.to_string(), g.to_string()))));
        if !k.entry && !follows {
            continue;
        }
        conn.execute_batch("SAVEPOINT back")?;
        let done = match snapshot(conn, s, &k.gid)? {
            Some(_) => Ok(()),
            None => undo::revive(conn, s, &k.gid, k.row.clone(), &k.at),
        };
        match done {
            Ok(()) => {
                conn.execute_batch("RELEASE back")?;
                // Il contenuto è tornato: qui resta solo il segno, che tiene il conto del giorno.
                if k.entry {
                    conn.execute("UPDATE _sync_removed SET back = 1, row = '' WHERE tbl = ?1 AND gid = ?2", (&k.tbl, &k.gid))?;
                } else {
                    conn.execute("DELETE FROM _sync_removed WHERE tbl = ?1 AND gid = ?2", (&k.tbl, &k.gid))?;
                }
                here.insert((k.tbl.clone(), k.gid.clone()));
                restored += k.entry as i64;
            }
            Err(e) if e.code == "not_restorable" => {
                conn.execute_batch("ROLLBACK TO back; RELEASE back")?;
                left += k.entry as i64;
            }
            Err(e) => return Err(e),
        }
    }
    tx.commit()?;
    Ok(json!({ "restored": restored, "left": left }))
}
