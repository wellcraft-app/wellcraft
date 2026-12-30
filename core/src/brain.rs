//! Profilo descrittivo («athlete brain») e contesto degli ultimi giorni.
//!
//! Dall'idea Athlete OS: un'intervista iniziale — obiettivi, non negoziabili quotidiani,
//! contesto di vita e allenamento — salvata una volta e riletta dall'IA collegata prima
//! di fare domande, insieme ai fatti registrati negli ultimi 90 giorni. Tradotto con le
//! regole di WellCraft:
//! - solo testo descrittivo scritto o confermato dalla persona: nessun punteggio,
//!   nessuna soglia, nessuna interpretazione;
//! - Salute e Psiche NON stanno qui: restano nelle loro sezioni, con i loro permessi.
//!   Questo profilo segue il consenso «Pasti e allenamenti sul server», come il profilo
//!   nutrizionale (vedi `privacy.rs`, voce `daily`);
//! - correggibile anche via MCP: l'IA collegata può leggere, proporre, correggere e cancellare il profilo.
//!   Ciò che scrive resta «da confermare» finché la persona non lo conferma nell'app, come per le note
//!   (`context.confirm`) e per Salute (`health.ai.confirm`): `profile.confirm` non è uno strumento MCP;
//! - anteprima prima di scrivere: `profile.save` senza `preview: false` non scrive nulla. La cancellazione
//!   via MCP passa dal cestino (`trash.delete`): prima l'anteprima, poi si può recuperare.
//!
//! Il contesto (`context.get`) sono solo fatti già registrati: sedute fatte, muscoli
//! toccati e non toccati negli ultimi 7 giorni (serie dirette completate, muscolo
//! principale dichiarato dall'esercizio, riscaldamento escluso: stessa regola di
//! `training.muscles`), giorni con pasti registrati. Nessun recupero inventato,
//! nessun giudizio su ciò che manca: «non toccato» è una data, non un rimprovero.

use crate::store::rows;
use crate::{Area, CoreError, CoreResult};
use chrono::{Duration, NaiveDate};
use rusqlite::Connection;
use serde_json::{json, Value};

pub const AREA: Area = Area {
    name: "brain",
    migrations: &[
        "CREATE TABLE athlete_profile (id INTEGER PRIMARY KEY CHECK (id = 1),
        goals TEXT NOT NULL DEFAULT '', non_negotiables TEXT NOT NULL DEFAULT '',
        context TEXT NOT NULL DEFAULT '', interview_at TEXT,
        updated_at TEXT NOT NULL, written_by TEXT,
        confirmed INTEGER NOT NULL DEFAULT 1);",
    ],
    tables: &["athlete_profile"],
    handle,
    summary: |_, _| Ok(Value::Null),
    seed_demo: |_| Ok(()),
};

/// I tre campi dell'intervista, con il nome che la persona legge e il tetto di caratteri di ciascuno.
/// Il tetto è un guardrail anti-ossessione: un profilo, non un diario parallelo.
const FIELDS: [(&str, &str, usize); 3] = [
    ("goals", "Obiettivi", 1200),
    ("non_negotiables", "Non negoziabili", 1200),
    ("context", "Contesto", 2000),
];

/// Muscoli del catalogo base, nell'ordine in cui li presenta l'app.
/// Un muscolo personale fuori elenco compare comunque se è stato toccato.
const MUSCLES: [&str; 10] = [
    "Petto",
    "Schiena",
    "Spalle",
    "Bicipiti",
    "Tricipiti",
    "Quadricipiti",
    "Femorali",
    "Glutei",
    "Polpacci",
    "Addome",
];

fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    match cmd {
        // → { exists, goals, non_negotiables, context, interview_at, updated_at, written_by, confirmed }
        "profile.get" => Ok(profile(conn)?),
        // { goals?, non_negotiables?, context?, interview_at?, written_by?, preview? }
        // Campo assente = resta com'è; campo null = si svuota. Senza preview:false: solo anteprima.
        // Chi scrive con written_by (l'IA via MCP, lo mette il server) lascia il profilo
        // «da confermare», sempre.
        "profile.save" => save(conn, a),
        // Conferma ciò che l'IA ha scritto: solo dall'app.
        "profile.confirm" => {
            let n = conn.execute("UPDATE athlete_profile SET confirmed = 1 WHERE id = 1", [])?;
            if n == 0 {
                return Err(CoreError::not_found("profilo"));
            }
            Ok(profile(conn)?)
        }
        // Dall'app cancella subito (chiede conferma l'app); via MCP passa da `trash.delete`, con anteprima e recupero.
        "profile.delete" => {
            let n = conn.execute("DELETE FROM athlete_profile WHERE id = 1", [])?;
            Ok(json!({ "deleted": n > 0 }))
        }
        // { date, days?: 7…92 (90) } → profilo + fatti registrati nel periodo e negli ultimi 7 giorni.
        "context.get" => context(conn, a),
        _ => Err(CoreError::new(
            "unknown_command",
            format!("Comando sconosciuto: brain.{cmd}"),
        )),
    }
}

fn profile(conn: &Connection) -> CoreResult<Value> {
    let found = rows(conn, "SELECT goals, non_negotiables, context, interview_at, updated_at, written_by, confirmed FROM athlete_profile WHERE id = 1", [])?;
    Ok(match found.into_iter().next() {
        Some(mut r) => {
            r["exists"] = json!(true);
            r["confirmed"] = json!(r["confirmed"] == 1);
            r
        }
        None => json!({
            "exists": false, "goals": "", "non_negotiables": "", "context": "",
            "interview_at": null, "updated_at": null, "written_by": null, "confirmed": true,
        }),
    })
}

/// Un campo dell'intervista dopo la fusione con l'argomento: assente resta, null si svuota.
fn merged(current: &Value, a: &Value, field: &str, name: &str, max: usize) -> CoreResult<String> {
    let text = match a.get(field) {
        None => current[field].as_str().unwrap_or("").to_string(),
        Some(Value::Null) => String::new(),
        Some(Value::String(t)) => t.trim().to_string(),
        Some(_) => return Err(CoreError::arg(field)),
    };
    if text.chars().count() > max {
        return Err(CoreError::new(
            "invalid_argument",
            format!("«{name}» è troppo lungo: al massimo {max} caratteri. È un profilo, non un diario."),
        ));
    }
    Ok(text)
}

fn save(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let current = profile(conn)?;
    let mut next = json!({ "exists": true });
    for (field, name, max) in FIELDS {
        next[field] = json!(merged(&current, a, field, name, max)?);
    }
    if FIELDS
        .iter()
        .all(|(f, ..)| next[f].as_str().unwrap_or("").is_empty())
    {
        return Err(CoreError::new(
            "invalid_argument",
            "Il profilo è vuoto: scrivi almeno gli obiettivi, oppure cancella il profilo.",
        ));
    }
    // La data dell'intervista si registra la prima volta e si può correggere; non si inventa.
    let interview_at = match a.get("interview_at") {
        None => current["interview_at"].clone(),
        Some(Value::Null) => Value::Null,
        Some(Value::String(d)) => {
            NaiveDate::parse_from_str(d, "%Y-%m-%d").map_err(|_| CoreError::arg("interview_at"))?;
            json!(d)
        }
        Some(_) => return Err(CoreError::arg("interview_at")),
    };
    next["interview_at"] = interview_at;
    let written_by = a["written_by"].as_str().map(str::to_string);
    next["written_by"] = json!(written_by);
    // Dall'app (nessun written_by) il profilo è confermato per definizione.
    // Dall'IA resta da confermare, qualunque cosa dica la chiamata: conferma la persona, nell'app.
    let confirmed = written_by.is_none();
    next["confirmed"] = json!(confirmed);
    if a["preview"] != false {
        return Ok(json!({ "preview": true, "current": current, "would_save": next }));
    }
    let now = chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string();
    conn.execute(
        "INSERT INTO athlete_profile (id, goals, non_negotiables, context, interview_at, updated_at, written_by, confirmed)
         VALUES (1, ?1, ?2, ?3, ?4, ?5, ?6, ?7)
         ON CONFLICT (id) DO UPDATE SET goals = excluded.goals, non_negotiables = excluded.non_negotiables,
             context = excluded.context, interview_at = excluded.interview_at,
             updated_at = excluded.updated_at, written_by = excluded.written_by, confirmed = excluded.confirmed",
        (
            next["goals"].as_str().unwrap_or(""),
            next["non_negotiables"].as_str().unwrap_or(""),
            next["context"].as_str().unwrap_or(""),
            next["interview_at"].as_str(),
            &now,
            written_by.as_deref(),
            confirmed as i64,
        ),
    )?;
    profile(conn)
}

/// Serie dirette completate per muscolo principale tra due date incluse, con sedute e ultima data.
/// Stessa regola di `training.muscles`: sedute fatte, serie spuntate, riscaldamento fuori.
fn muscles(conn: &Connection, from: &str, to: &str) -> CoreResult<Vec<Value>> {
    rows(
        conn,
        "SELECT e.muscle AS muscle, COUNT(*) AS sets_done, COUNT(DISTINCT w.id) AS sessions,
                MAX(substr(w.started_at, 1, 10)) AS last_date
         FROM workout_sets s JOIN workouts w ON w.id = s.workout_id JOIN exercises e ON e.id = s.exercise_id
         WHERE w.status = 'done' AND s.done = 1 AND s.set_type != 'warmup'
           AND substr(w.started_at, 1, 10) BETWEEN ?1 AND ?2
         GROUP BY e.muscle ORDER BY last_date DESC, muscle",
        (from, to),
    )
}

fn context(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let date = a["date"].as_str().ok_or_else(|| CoreError::arg("date"))?;
    let on = NaiveDate::parse_from_str(date, "%Y-%m-%d").map_err(|_| CoreError::arg("date"))?;
    let days = a["days"].as_i64().unwrap_or(90);
    if !(7..=92).contains(&days) {
        return Err(CoreError::arg("days"));
    }
    let fmt = |d: NaiveDate| d.format("%Y-%m-%d").to_string();
    let from = fmt(on - Duration::days(days - 1));
    let week_from = fmt(on - Duration::days(6));

    let week = muscles(conn, &week_from, date)?;
    let touched: Vec<&str> = week.iter().filter_map(|m| m["muscle"].as_str()).collect();
    // «Non toccato» è solo un fatto: nessun muscolo è dovuto, il riposo è una scelta.
    let untouched: Vec<&str> = MUSCLES
        .iter()
        .copied()
        .filter(|m| !touched.contains(m))
        .collect();

    let training = rows(
        conn,
        "SELECT COUNT(*) AS workouts_done, MAX(substr(started_at, 1, 10)) AS last_workout_date
         FROM workouts WHERE status = 'done' AND substr(started_at, 1, 10) BETWEEN ?1 AND ?2",
        (&from, date),
    )?
    .into_iter()
    .next()
    .unwrap_or_else(|| json!({ "workouts_done": 0, "last_workout_date": null }));
    // Pasti registrati (non pianificati): giorni distinti con almeno una voce mangiata.
    // Via MCP il server mette `nutrition: false` se la categoria Nutrizione è chiusa
    // all'IA: il conteggio non esce da un interruttore spento. Nell'app vale sempre.
    let nutrition = if a["nutrition"] == false {
        json!({ "days_logged": null, "last_logged_date": null, "hidden": true })
    } else {
        rows(
            conn,
            "SELECT COUNT(DISTINCT date) AS days_logged, MAX(date) AS last_logged_date
         FROM diary WHERE planned = 0 AND date BETWEEN ?1 AND ?2",
            (&from, date),
        )?
        .into_iter()
        .next()
        .unwrap_or_else(|| json!({ "days_logged": 0, "last_logged_date": null }))
    };

    Ok(json!({
        "date": date,
        "from": from,
        "days": days,
        "profile": profile(conn)?,
        "training": {
            "workouts_done": training["workouts_done"],
            "last_workout_date": training["last_workout_date"],
            "muscles_period": muscles(conn, &from, date)?,
            "muscles_week": {
                "from": week_from,
                "to": date,
                "touched": week,
                "untouched": untouched,
            },
        },
        "nutrition": nutrition,
        // Detto nel payload, così chi legge via MCP non lo trasforma in un voto.
        "note": "Fatti registrati, senza punteggio né giudizio. Salute e Diario non sono qui: stanno nelle loro sezioni, con i loro permessi. Se il profilo è da confermare, chiedi alla persona prima di usarlo.",
    }))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::dispatch;

    fn conn() -> Connection {
        crate::store::open(":memory:").unwrap()
    }

    fn call(c: &Connection, cmd: &str, args: Value) -> Value {
        dispatch(c, cmd, &args).unwrap()
    }

    #[test]
    fn empty_profile_is_honest() {
        let c = conn();
        let p = call(&c, "brain.profile.get", json!({}));
        assert_eq!(p["exists"], false);
        assert_eq!(p["goals"], "");
    }

    #[test]
    fn preview_does_not_write_then_save_merges_and_clears() {
        let c = conn();
        // Dati inventati.
        let args = json!({ "goals": "Correre 10 km in primavera", "non_negotiables": "Sonno prima di tutto; domenica libera" });
        let preview = call(&c, "brain.profile.save", args.clone());
        assert_eq!(preview["preview"], true);
        assert_eq!(
            call(&c, "brain.profile.get", json!({}))["exists"],
            false,
            "l'anteprima non scrive"
        );

        let mut go = args;
        go["preview"] = json!(false);
        go["interview_at"] = json!("2026-12-19");
        let saved = call(&c, "brain.profile.save", go);
        assert_eq!(saved["exists"], true);
        assert_eq!(saved["confirmed"], true, "dall'app è confermato");
        assert_eq!(saved["interview_at"], "2026-12-19");

        // Campo assente resta, campo null si svuota (correggibilità).
        let edited = call(
            &c,
            "brain.profile.save",
            json!({ "preview": false, "non_negotiables": null, "context": "Palestra 3 volte a settimana" }),
        );
        assert_eq!(edited["goals"], "Correre 10 km in primavera");
        assert_eq!(edited["non_negotiables"], "");
        assert_eq!(edited["context"], "Palestra 3 volte a settimana");
        assert_eq!(
            edited["interview_at"], "2026-12-19",
            "la data dell'intervista resta"
        );
    }

    #[test]
    fn ai_write_stays_unconfirmed_until_the_person_confirms() {
        let c = conn();
        let saved = call(&c, "brain.profile.save", json!({ "preview": false, "goals": "Forza generale", "written_by": "Claude", "confirmed": true }));
        assert_eq!(saved["confirmed"], false, "chi scrive non si conferma da solo");
        assert_eq!(saved["written_by"], "Claude");
        assert_eq!(call(&c, "brain.profile.confirm", json!({}))["confirmed"], true);
        // Una correzione dell'IA riapre la conferma.
        let again = call(&c, "brain.profile.save", json!({ "preview": false, "goals": "Altro obiettivo", "written_by": "Claude" }));
        assert_eq!(again["confirmed"], false);
    }

    #[test]
    fn delete_works_and_empty_profile_is_refused() {
        let c = conn();
        assert!(dispatch(&c, "brain.profile.save", &json!({ "preview": false, "goals": "  " })).is_err());
        call(&c, "brain.profile.save", json!({ "preview": false, "goals": "Obiettivo inventato" }));
        assert_eq!(call(&c, "brain.profile.delete", json!({}))["deleted"], true);
        assert_eq!(call(&c, "brain.profile.get", json!({}))["exists"], false);
        assert_eq!(call(&c, "brain.profile.delete", json!({}))["deleted"], false);
    }

    #[test]
    fn field_caps_and_bad_dates_are_refused() {
        let c = conn();
        let long = "x".repeat(1201);
        assert!(dispatch(
            &c,
            "brain.profile.save",
            &json!({ "preview": false, "goals": long })
        )
        .is_err());
        assert!(dispatch(
            &c,
            "brain.profile.save",
            &json!({ "preview": false, "goals": "Ok", "interview_at": "19/12/2026" })
        )
        .is_err());
        assert!(dispatch(
            &c,
            "brain.context.get",
            &json!({ "date": "2026-12-19", "days": 365 })
        )
        .is_err());
    }

    #[test]
    fn context_reports_facts_and_untouched_muscles_without_a_score() {
        let c = conn();
        // Seduta inventata: petto toccato il 2026-12-18, gambe il 2026-11-01 (fuori settimana, dentro 90 giorni).
        let ex = |name: &str, muscle: &str| -> i64 {
            c.execute(
                "INSERT INTO exercises (name, short, muscle, equipment, custom) VALUES (?1, ?1, ?2, 'Altro', 1)",
                (name, muscle),
            )
            .unwrap();
            c.last_insert_rowid()
        };
        let (petto, gambe) = (
            ex("Spinte inventate", "Petto"),
            ex("Squat inventato", "Quadricipiti"),
        );
        for (at, exercise, sets) in [
            ("2026-12-18T18:00:00", petto, 3),
            ("2026-11-01T18:00:00", gambe, 4),
        ] {
            c.execute(
                "INSERT INTO workouts (name, started_at, status) VALUES ('Inventata', ?1, 'done')",
                [at],
            )
            .unwrap();
            let w = c.last_insert_rowid();
            for k in 0..sets {
                c.execute(
                    "INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, done) VALUES (?1, ?2, 0, ?3, 1)",
                    (w, exercise, k),
                )
                .unwrap();
            }
            // Una serie di riscaldamento e una non spuntata: non contano.
            c.execute(
                "INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, set_type, done) VALUES (?1, ?2, 0, 9, 'warmup', 1)",
                (w, exercise),
            )
            .unwrap();
            c.execute(
                "INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, done) VALUES (?1, ?2, 0, 10, 0)",
                (w, exercise),
            )
            .unwrap();
        }

        let ctx = call(&c, "brain.context.get", json!({ "date": "2026-12-19" }));
        assert_eq!(ctx["days"], 90);
        assert_eq!(ctx["from"], "2026-09-21");
        assert_eq!(ctx["training"]["workouts_done"], 2);
        assert_eq!(ctx["training"]["last_workout_date"], "2026-12-18");
        let week = &ctx["training"]["muscles_week"];
        assert_eq!(week["from"], "2026-12-13");
        assert_eq!(week["touched"].as_array().unwrap().len(), 1);
        assert_eq!(week["touched"][0]["muscle"], "Petto");
        assert_eq!(
            week["touched"][0]["sets_done"], 3,
            "riscaldamento e non spuntate fuori"
        );
        assert_eq!(week["touched"][0]["last_date"], "2026-12-18");
        let untouched: Vec<&str> = week["untouched"]
            .as_array()
            .unwrap()
            .iter()
            .filter_map(|m| m.as_str())
            .collect();
        assert!(
            untouched.contains(&"Quadricipiti"),
            "gambe non toccate questa settimana: {untouched:?}"
        );
        assert!(!untouched.contains(&"Petto"));
        assert_eq!(ctx["nutrition"]["days_logged"], 0);
        let hidden = call(
            &c,
            "brain.context.get",
            json!({ "date": "2026-12-19", "nutrition": false }),
        );
        assert_eq!(hidden["nutrition"]["hidden"], true);
        assert!(hidden["nutrition"]["days_logged"].is_null());
        // Nessun campo che somigli a un voto, in tutto il payload.
        let text = ctx.to_string().to_lowercase();
        for banned in [
            "score",
            "readiness",
            "voto",
            "punteggio_di",
            "recovery_score",
        ] {
            assert!(
                !text.contains(banned),
                "campo vietato nel contesto: {banned}"
            );
        }
    }
    #[test]
    fn profile_travels_with_daily_data_not_with_health_and_exports() {
        let c = conn();
        call(
            &c,
            "brain.profile.save",
            json!({ "preview": false, "goals": "Obiettivo inventato" }),
        );
        // Non è Salute/Psiche: non sta nelle tabelle sensibili, segue il consenso quotidiano.
        assert!(!crate::sync::sensitive_tables().contains(&"athlete_profile"));
        let dump = call(&c, "system.export_all", json!({}));
        assert_eq!(
            dump["tables"]["athlete_profile"][0]["goals"],
            "Obiettivo inventato"
        );
        call(&c, "system.reset_all", json!({}));
        assert_eq!(call(&c, "brain.profile.get", json!({}))["exists"], false);
        call(&c, "system.import_all", dump);
        assert_eq!(
            call(&c, "brain.profile.get", json!({}))["goals"],
            "Obiettivo inventato"
        );
    }
}
