//! La versione pubblica non conserva Salute, da qualunque strada arrivi. Solo dati inventati.

use super::*;
use crate::{dispatch, store};

fn run(c: &Connection, cmd: &str, args: Value) -> Value {
    dispatch(c, cmd, &args).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message))
}
fn n(c: &Connection, sql: &str) -> i64 {
    c.query_row(sql, [], |r| r.get(0)).unwrap_or_else(|e| panic!("{sql}: {e}"))
}
fn left_out(c: &Connection) -> bool {
    flag(c, HEALTH_LEFT_OUT).unwrap()
}

/// L'app completa che si apre su un archivio della pubblica si fa rimandare ciò che lì è rimasto fuori. Una volta sola.
#[cfg(not(feature = "store"))]
#[test]
fn the_full_app_asks_again_for_what_the_public_one_left_out() {
    let c = store::open(":memory:").unwrap();
    c.execute("INSERT INTO settings (key, value) VALUES (?1, 'true')", [HEALTH_LEFT_OUT]).unwrap();
    settle_consent(&c).unwrap();
    assert!(left_out(&c), "non collegato: non c'è ancora nessuno a cui chiederlo");
    c.execute("UPDATE _sync_link SET state = 'linked', want_full = 0 WHERE id = 1", []).unwrap();
    settle_consent(&c).unwrap();
    assert_eq!((n(&c, "SELECT want_full FROM _sync_link"), left_out(&c)), (1, false));
    c.execute("UPDATE _sync_link SET want_full = 0 WHERE id = 1", []).unwrap();
    settle_consent(&c).unwrap();
    assert_eq!(n(&c, "SELECT want_full FROM _sync_link"), 0);
}

#[cfg(feature = "store")]
mod public {
    use super::*;

    fn exec(c: &Connection, sql: &str) {
        c.execute_batch(sql).unwrap_or_else(|e| panic!("{sql}: {e}"));
    }
    fn packet(c: &Connection) -> Value {
        export_since(c, 0, NO_LIMIT, &[]).unwrap()
    }
    fn travelling() -> Vec<&'static str> {
        health_tables().into_iter().filter(|t| !EXCLUDED.contains(t)).collect()
    }
    fn count(c: &Connection, t: &str) -> i64 {
        n(c, &format!("SELECT COUNT(*) FROM {t}"))
    }
    /// Né righe né tracce nelle tabelle di servizio.
    fn clean(c: &Connection) {
        for t in travelling() {
            assert_eq!(count(c, t), 0, "{t}");
            for svc in ["_sync_log", "_sync_tomb", "_sync_conflicts", "_sync_pending"] {
                assert_eq!(n(c, &format!("SELECT COUNT(*) FROM {svc} WHERE tbl = '{t}'")), 0, "{svc} {t}");
            }
            assert_eq!(n(c, &format!("SELECT COUNT(*) FROM _sync_log WHERE gid LIKE '{t}|%'")), 0, "_sync_log {t}");
        }
    }
    fn content(c: &Connection) -> Value {
        run(c, "sync.digest", json!({ "full": true }))["content"].clone()
    }
    /// L'archivio di un'app completa, con almeno una riga in ogni tabella di Salute che viaggia.
    fn full() -> Connection {
        let c = store::open(":memory:").unwrap();
        run(&c, "system.load_demo", json!({}));
        run(&c, "sleep.save", json!({ "date": "2026-12-02", "minutes": 430 }));
        run(&c, "labs.save", json!({ "name": "Esame inventato", "value_text": "4,2", "unit": "g/L", "date": "2026-12-02" }));
        let med = run(&c, "health.medicines.save", json!({ "name": "Farmaco inventato", "dose": "una" }))["id"].clone();
        run(&c, "health.medicines.mark", json!({ "id": med, "date": "2026-12-01", "time": "08:00" }));
        run(&c, "health.about.save", json!({ "kind": "allergy", "text": "Voce inventata" }));
        run(&c, "health.composition.save", json!({ "date": "2026-12-01", "fat_pct": 18.5, "lean_kg": 58.2 }));
        run(&c, "labs.favorites.save", json!({ "on": true, "items": [{ "name": "Esame inventato", "unit": "g/L" }] }));
        run(&c, "nutrition.steps.save", json!({ "date": "2026-12-01", "count": 4000 }));
        run(&c, "training.body.save", json!({ "date": "2026-12-01", "kind": "weight", "value": 70, "unit": "kg" }));
        for hard in [false, true] {
            let note = run(&c, "context.propose", json!({ "area": "health", "kind": "note", "title": format!("Nota inventata {hard}"), "preview": false }))["note"]["id"].clone();
            run(&c, "context.forget", json!({ "id": note, "hard": hard, "preview": false, "explicit": true }));
        }
        exec(&c, "INSERT INTO ai_changes (at, client, tbl, row_gid) VALUES ('2026-12-01T10:00:00', 'Prova', 'journal', 'x');
                  INSERT INTO health_trash (cmd, area, title, client, at, content) VALUES ('health.journal.delete', 'health', 'Voce inventata', 'Prova', '2026-12-01T10:00:00', '{}');");
        // I dati di prova non viaggiano: così diventano righe vere.
        exec(&c, "DELETE FROM _sync_local");
        for s in specs(&c).unwrap() {
            exec(&c, &format!("UPDATE {0} SET gid = gid WHERE gid IS NOT NULL", s.name));
        }
        let out = packet(&c);
        for t in travelling() {
            assert!(count(&c, t) > 0 && out["content"]["changes"].as_array().unwrap().iter().any(|x| x["tbl"] == t), "prova a vuoto: {t}");
        }
        c
    }

    #[test]
    fn health_never_gets_in_and_everything_else_does() {
        let (desk, phone) = (full(), store::open(":memory:").unwrap());
        run(&desk, "settings.set", json!({ "key": "units.weight", "value": "lb" }));
        let before = content(&desk);
        assert!(!left_out(&phone));
        apply(&phone, &packet(&desk)).unwrap();
        clean(&phone);
        assert!(left_out(&phone));
        let health = travelling();
        // Nulla di ciò che resta dipende da Salute: aspetterebbe per sempre.
        assert_eq!(n(&phone, "SELECT COUNT(*) FROM _sync_pending"), 0);
        let mine = content(&phone);
        for s in specs(&desk).unwrap().iter().filter(|s| !health.contains(&s.name.as_str()) && s.name != "settings") {
            assert_eq!(mine[&s.name], before[&s.name], "{}", s.name);
        }
        // Le impostazioni scritte dai dati di prova restano dov'erano: quella scelta dalla persona arriva.
        assert_eq!(run(&phone, "settings.get", json!({ "key": "units.weight" }))["value"], "lb");
        for t in ["body_metrics", "steps", "mind_entries", "mind_sleep", "foods", "workouts"] {
            assert!(count(&phone, t) > 0, "{t} deve arrivare");
        }
        // Modifiche e cancellazioni di Salute, con ciò che risponde il telefono: agli altri non torna indietro niente.
        exec(&desk, "UPDATE measurements SET note = 'cambiata'; DELETE FROM journal;");
        let before = content(&desk);
        for _ in 0..2 {
            apply(&phone, &packet(&desk)).unwrap();
            let back = packet(&phone);
            for c in back["content"]["changes"].as_array().unwrap().iter().chain(back["content"]["conflicts"].as_array().unwrap()) {
                assert!(!health.contains(&c["tbl"].as_str().unwrap()), "{c}");
            }
            let r = apply(&desk, &back).unwrap();
            assert_eq!((r["conflicts"].as_i64(), r["conflicts_received"].as_i64()), (Some(0), Some(0)));
            assert_eq!(content(&desk), before);
        }
        clean(&phone);
    }

    /// Chi passa dall'app completa ha già Salute nell'archivio: resta com'è, non cambia e non esce.
    #[test]
    fn health_already_here_stays_untouched() {
        let (desk, phone) = (full(), full());
        for p in ["notice", "server", "journal", "daily"] {
            run(&phone, "privacy.set", json!({ "purpose": p, "granted": true }));
        }
        let here = |c: &Connection| travelling().into_iter().map(|t| content(c)[t].clone()).collect::<Vec<_>>();
        let before = here(&phone);
        exec(&desk, "UPDATE measurements SET note = 'cambiata'; DELETE FROM journal;");
        apply(&phone, &packet(&desk)).unwrap();
        assert_eq!(here(&phone), before);
        let out = export_since(&phone, 0, NO_LIMIT, &withheld(&phone).unwrap()).unwrap();
        assert!(out["rows"].as_i64().unwrap() > 0);
        assert!(out["content"]["changes"].as_array().unwrap().iter().all(|c| !travelling().contains(&c["tbl"].as_str().unwrap())));
    }

    /// Chi viene dall'app completa: le schermate comuni non elencano Salute, ma il file di «Esporta tutto» la contiene ancora.
    #[test]
    fn shared_screens_never_name_health() {
        let c = full();
        exec(&c, "INSERT INTO ai_changes (at, client, tbl, row_gid, after) SELECT '2026-12-01T10:00:00', 'Prova', 'measurements', gid, '{}' FROM measurements LIMIT 1;
                  INSERT INTO health_trash (cmd, area, title, client, at, content) VALUES ('mind.entries.delete', 'health', 'Pagina inventata', 'Prova', '2026-12-01T10:00:00', '[]');
                  INSERT INTO trash (cmd, area, title, client, at, content) VALUES ('nutrition.foods.delete', 'nutrition', 'Mela inventata', 'Prova', '2026-12-01T10:00:00', '[]');
                  INSERT INTO _sync_conflicts (ckey, tbl, gid, kind, detected_at, loser_op, note) VALUES ('uno', 'documents', 'x', 'row', '2026-12-01', 'upsert', ''), ('due', 'foods', 'y', 'row', '2026-12-01', 'upsert', '');");
        run(&c, "settings.mcp_log.add", json!({ "client": "Prova", "command": "health.measurements.list", "summary": "Lette le misure di Salute" }));
        run(&c, "settings.mcp_log.add", json!({ "client": "Prova", "command": "nutrition.week", "summary": "Letta la settimana" }));

        let st = run(&c, "settings.storage", json!({}));
        assert!(st["health_rows"].as_i64().unwrap() > 0);
        for a in st["areas"].as_array().unwrap() {
            assert_ne!(a["area"], "health");
            for t in a["tables"].as_array().unwrap() {
                assert!(!health_tables().contains(&t["name"].as_str().unwrap()), "{t}");
            }
        }
        let trash = run(&c, "trash.list", json!({}));
        let titles: Vec<_> = trash.as_array().unwrap().iter().map(|r| r["title"].as_str().unwrap()).collect();
        assert!(titles.contains(&"Mela inventata") && titles.contains(&"Pagina inventata") && !titles.contains(&"Voce inventata"), "{titles:?}");
        let log = run(&c, "settings.mcp_log.list", json!({}));
        assert_eq!(log.as_array().unwrap().len(), 2, "le righe restano tutte");
        assert!(log.to_string().contains("Letta la settimana"));
        let notes = run(&c, "context.list", json!({}));
        assert!(notes["notes"].as_array().unwrap().iter().all(|n| n["area"] != "health"));
        for (area, text) in [("health", "nota rapida inventata"), ("training", "corsa inventata")] {
            run(&c, "notes.save", json!({ "text": text, "area": area }));
        }
        let quick = run(&c, "notes.list", json!({}));
        assert_eq!((quick["open"].as_i64(), quick["notes"][0]["text"].as_str(), quick["notes"].as_array().unwrap().len()), (Some(1), Some("corsa inventata"), 1));
        let review = run(&c, "sync.conflicts.list", json!({}));
        assert_eq!(review.as_array().unwrap().iter().map(|r| r["tbl"].as_str().unwrap()).collect::<Vec<_>>(), ["foods"]);
        for (what, v) in [("storage", &st), ("trash", &trash), ("log", &log), ("ai", &run(&c, "health.ai.list", json!({ "all": true })))] {
            for word in ["Salute", "health.measurements", "health.journal", "measurements", "documents", "appointments"] {
                assert!(!v.to_string().contains(word), "{what}: {word}");
            }
        }

        // «Svuota» toglie solo ciò che si vede.
        run(&c, "trash.empty", json!({}));
        assert_eq!(n(&c, "SELECT COUNT(*) FROM health_trash WHERE title = 'Voce inventata'"), 1);
        assert_eq!(n(&c, "SELECT COUNT(*) FROM health_trash WHERE title = 'Pagina inventata'") + count(&c, "trash"), 0);
        let file = store::export_all(&c).unwrap().to_string();
        assert!(file.contains("Esame inventato"), "«Esporta tutto» porta con sé tutto");
    }

    /// L'avviso compare solo se Salute c'è davvero: peso, passi e Diario non bastano.
    #[test]
    fn health_rows_counts_only_health() {
        let c = store::open(":memory:").unwrap();
        assert_eq!(health_rows(&c).unwrap(), 0);
        run(&c, "training.body.save", json!({ "date": "2026-12-01", "kind": "weight", "value": 70, "unit": "kg" }));
        run(&c, "sleep.save", json!({ "date": "2026-12-02", "minutes": 430 }));
        exec(&c, "INSERT INTO ai_changes (at, client, tbl, row_gid) VALUES ('2026-12-01T10:00:00', 'Prova', 'mind_entries', 'x'), ('2026-12-01T10:00:00', 'Prova', 'body_metrics', 'y');
                  INSERT INTO health_trash (cmd, area, title, client, at, content) VALUES ('mind.entries.delete', 'health', 'Pagina', 'Prova', '2026-12-01T10:00:00', '[]');");
        assert_eq!(health_rows(&c).unwrap(), 0);
        run(&c, "labs.save", json!({ "name": "Esame inventato", "value_text": "4,2", "unit": "g/L", "date": "2026-12-02" }));
        assert!(health_rows(&c).unwrap() > 0);
    }

    /// Senza Salute in arrivo non c'è niente da richiedere.
    #[test]
    fn nothing_is_marked_when_nothing_was_left_out() {
        let (desk, phone) = (store::open(":memory:").unwrap(), store::open(":memory:").unwrap());
        run(&desk, "nutrition.foods.save", json!({ "name": "Mela inventata", "kcal": 50 }));
        apply(&phone, &packet(&desk)).unwrap();
        assert_eq!((left_out(&phone), n(&phone, "SELECT COUNT(*) FROM foods WHERE name = 'Mela inventata'")), (false, 1));
    }
}
