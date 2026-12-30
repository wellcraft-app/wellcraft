//! Consensi, recupero di ciò che l'IA cancella e voci scritte dall'IA in Salute. Solo dati inventati.

use super::*;
use crate::{dispatch, store};
use wellcraft_relay as relay;

fn run(c: &Connection, cmd: &str, args: Value) -> Value {
    dispatch(c, cmd, &args).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message))
}
fn n(c: &Connection, sql: &str) -> i64 {
    c.query_row(sql, [], |r| r.get(0)).unwrap_or_else(|e| panic!("{sql}: {e}"))
}
fn all(c: &Connection) -> Value {
    run(c, "sync.digest", json!({ "full": true }))["content"].clone()
}
fn consent(c: &Connection, purpose: &str, granted: bool) {
    run(c, "privacy.set", json!({ "purpose": purpose, "granted": granted }));
}

/// iPhone, Desk e server, attraverso una casella vera.
struct Trio {
    h: relay::Handle,
    dir: tempfile::TempDir,
    key: String,
    group: String,
    d: Vec<(Connection, String)>,
}
impl Trio {
    fn new() -> Trio {
        let t = Trio::without_consents();
        t.d.iter().for_each(|d| consent_for_tests(&d.0));
        t
    }
    fn without_consents() -> Trio {
        let dir = tempfile::tempdir().unwrap();
        let h = relay::start(&relay::Config::new(dir.path().join("casella"), "127.0.0.1:0".parse().unwrap())).unwrap();
        let url = format!("http://{}", h.addr);
        let k = run(&store::open(":memory:").unwrap(), "sync.make_key", json!({}));
        let mut d = Vec::new();
        for (i, slot) in ["iphone", "mac", "server"].iter().enumerate() {
            let path = dir.path().join(format!("{slot}.sqlite"));
            let c = store::open(if *slot == "server" { path.to_str().unwrap() } else { ":memory:" }).unwrap();
            let t = h.store.add_device(slot, i == 1).unwrap();
            run(&c, "sync.link", json!({ "key": k["key"], "group": k["group"], "relay": url, "slot": slot }));
            d.push((c, t));
        }
        receive_with_consent(&d[2].0).unwrap();
        Trio { h, dir, key: k["key"].as_str().unwrap().into(), group: k["group"].as_str().unwrap().into(), d }
    }
    fn sync(&self, i: usize) {
        run(&self.d[i].0, "sync.run", json!({ "key": self.key, "token": self.d[i].1 }));
    }
    fn round(&self) {
        for _ in 0..4 {
            (0..self.d.len()).for_each(|i| self.sync(i));
        }
    }
    /// Il contenuto in chiaro di tutti i blocchi che stanno sulla casella.
    fn mailbox(&self) -> String {
        let key = seal::GroupKey::parse(&self.key).unwrap();
        std::fs::read_dir(self.dir.path().join("casella/blobs")).unwrap().map(|e| {
            let b = std::fs::read(e.unwrap().path()).unwrap();
            String::from_utf8(seal::open(&key, &self.group, &b).unwrap()).unwrap()
        }).collect()
    }
    fn server_is_clean(&self) {
        let s = &self.d[2].0;
        for t in sensitive_tables() {
            assert_eq!(n(s, &format!("SELECT COUNT(*) FROM {t}")), 0, "{t}");
            for svc in ["_sync_log", "_sync_tomb", "_sync_conflicts", "_sync_pending"] {
                assert_eq!(n(s, &format!("SELECT COUNT(*) FROM {svc} WHERE tbl = '{t}'")), 0, "{svc} {t}");
            }
        }
    }
}

const SECRET: &str = "zafferanoinventato";

fn fill(c: &Connection) {
    run(c, "health.journal.save", json!({ "text": SECRET }));
    run(c, "training.body.save", json!({ "date": "2026-12-01", "kind": "weight", "value": 70, "unit": "kg" }));
    run(c, "nutrition.foods.save", json!({ "name": "Mela inventata", "kcal": 50 }));
}

#[cfg(not(feature = "store"))] // spedisce Salute: con il sì dell'App Store non esce
#[test]
fn health_leaves_only_with_consent_and_a_revoke_takes_it_off_the_server() {
    let t = Trio::new();
    let (phone, desk, server) = (&t.d[0].0, &t.d[1].0, &t.d[2].0);
    fill(phone);
    // Senza consenso: nella casella passa il resto, mai Salute, nemmeno cifrata.
    t.sync(0);
    let box1 = t.mailbox();
    assert!(box1.contains("Mela inventata") && !box1.contains(SECRET) && !box1.contains("body_metrics"));
    t.round();
    assert_eq!(n(desk, "SELECT COUNT(*) FROM journal"), 0);
    assert_eq!(n(server, "SELECT COUNT(*) FROM foods WHERE name = 'Mela inventata'"), 1);
    t.server_is_clean();
    // Prima l'informativa; chi non può leggere non può scrivere; il server non dà consensi.
    assert_eq!(dispatch(phone, "privacy.set", &json!({ "purpose": "server", "granted": true })).unwrap_err().code, "notice_first");
    consent(phone, "notice", true);
    assert_eq!(dispatch(phone, "privacy.set", &json!({ "purpose": "ai_write", "granted": true })).unwrap_err().code, "read_first");
    assert_eq!(dispatch(server, "privacy.set", &json!({ "purpose": "notice", "granted": true })).unwrap_err().code, "not_allowed");
    assert!(run(phone, "privacy.get", json!({}))["choices"].as_array().unwrap().iter().all(|c| c["granted"] == ["notice", "daily"].contains(&c["purpose"].as_str().unwrap())));
    // Anche un server che non ha ancora visto il consenso rifiuta: un pacchetto con Salute e senza consenso si scarta.
    apply(server, &export_since(phone, 0, NO_LIMIT, &[]).unwrap()).unwrap();
    t.server_is_clean();
    // Consenso: ciò che c'era già arriva ovunque, e anche ciò che scrive Desk.
    consent(phone, "server", true);
    t.round();
    // Il sì del telefono non vale per Desk: ciò che si scrive lì parte solo con il suo.
    assert!(!crate::privacy::active(desk, "server").unwrap());
    consent(desk, "server", true);
    run(desk, "health.journal.save", json!({ "text": "nota di Desk" }));
    t.round();
    for c in [phone, desk, server] {
        assert_eq!((n(c, "SELECT COUNT(*) FROM journal"), n(c, "SELECT COUNT(*) FROM body_metrics")), (2, 1));
    }
    assert_eq!(all(phone), all(desk));
    assert_eq!(all(phone), all(server));
    // Salute in viaggio (Desk spento) nel momento della revoca.
    run(phone, "health.journal.save", json!({ "text": SECRET }));
    t.sync(0);
    assert!(t.mailbox().contains(SECRET));
    let before = all(phone);
    consent(phone, "server", false);
    run(phone, "nutrition.foods.save", json!({ "name": "Pera inventata", "kcal": 57 }));
    t.sync(0);
    assert!(!t.mailbox().contains(SECRET), "la casella non ha più Salute");
    t.sync(2);
    t.server_is_clean();
    t.round();
    t.round();
    assert!(!t.mailbox().contains(SECRET));
    assert_eq!(t.h.store.usage().0, 0, "nessun blocco rimasto");
    t.server_is_clean();
    // Neanche nei file dell'archivio del server.
    for f in ["server.sqlite", "server.sqlite-wal"] {
        let b = std::fs::read(t.dir.path().join(f)).unwrap_or_default();
        assert!(!b.windows(SECRET.len()).any(|w| w == SECRET.as_bytes()), "{f}");
    }
    // Sui dispositivi resta tutto, tranne la nota che Desk non aveva ancora ricevuto.
    assert_eq!(all(phone)["journal"], before["journal"]);
    assert_eq!((n(phone, "SELECT COUNT(*) FROM journal"), n(desk, "SELECT COUNT(*) FROM journal")), (3, 2));
    for c in [phone, desk, server] {
        assert_eq!(n(c, "SELECT COUNT(*) FROM foods WHERE name = 'Pera inventata'"), 1);
    }
    // Di nuovo il consenso, su ciascuno: torna tutto.
    consent(desk, "server", true);
    t.round();
    consent(phone, "server", true);
    t.round();
    assert_eq!(all(phone), all(server));
    assert_eq!(all(desk), all(server));
    assert_eq!(n(server, "SELECT COUNT(*) FROM journal"), 3);
}

/// Il server passa dal filtro al consenso e torna indietro, senza perdere né allenamento né alimentazione.
#[cfg(not(feature = "store"))] // spedisce Salute: con il sì dell'App Store non esce
#[test]
fn the_server_switches_from_filter_to_consent_and_back() {
    let t = Trio::new();
    let (phone, server) = (&t.d[0].0, &t.d[2].0);
    stop_receiving_health(server).unwrap();
    fill(phone);
    consent(phone, "notice", true);
    consent(phone, "server", true);
    t.round();
    t.server_is_clean();
    receive_with_consent(server).unwrap();
    t.round();
    assert_eq!(all(phone), all(server));
    let before = all(phone);
    stop_receiving_health(server).unwrap();
    t.round();
    t.server_is_clean();
    assert_eq!(n(server, "SELECT COUNT(*) FROM foods WHERE name = 'Mela inventata'"), 1);
    assert_eq!(all(phone), before);
    assert_eq!(all(&t.d[1].0), before);
}

/// Un testo nuovo si richiede: l'invio si ferma, ma non si cancella nulla.
#[cfg(not(feature = "store"))] // spedisce Salute: con il sì dell'App Store non esce
#[test]
fn a_new_text_stops_sending_without_erasing() {
    let t = Trio::new();
    let (phone, server) = (&t.d[0].0, &t.d[2].0);
    fill(phone);
    consent(phone, "notice", true);
    consent(phone, "server", true);
    t.round();
    for (c, _) in &t.d {
        c.execute("UPDATE privacy_choices SET version = 0", []).unwrap();
    }
    run(phone, "health.journal.save", json!({ "text": "nota nuova" }));
    t.round();
    assert_eq!(n(server, "SELECT COUNT(*) FROM journal"), 1);
    assert!(run(phone, "privacy.get", json!({}))["choices"][1]["renew"] == true);
}

#[test]
fn what_the_ai_deletes_comes_back_on_every_device() {
    let t = Trio::new();
    let (phone, desk, server) = (&t.d[0].0, &t.d[1].0, &t.d[2].0);
    let food = run(phone, "nutrition.foods.save", json!({ "name": "Mela inventata", "kcal": 50 }))["id"].clone();
    run(phone, "nutrition.diary.add", json!({ "date": "2026-12-01", "meal": "Pranzo", "items": [{ "food_id": food, "grams": 100 }] }));
    let list = json!([{ "name": "Panca piana", "sets": 2, "reps_min": 8, "reps_max": 10 }]);
    run(phone, "training.programs.apply", json!({ "dry_run": false, "activate": true, "program": { "name": "Prova", "days": [{ "name": "Uno", "exercises": list }] } }));
    let day = n(phone, "SELECT id FROM program_days");
    run(phone, "training.workout.start", json!({ "program_day_id": day }));
    phone.execute("UPDATE workouts SET status = 'done'", []).unwrap();
    run(phone, "pantry.add", json!({ "name": "Riso", "qty": 500, "unit": "g", "place": "Dispensa" }));
    t.round();
    let before = all(phone);
    assert_eq!(all(server), before);
    for (cmd, tbl) in [("nutrition.diary.delete", "diary"), ("training.programs.delete", "programs"), ("training.workout.delete", "workouts"), ("pantry.remove", "pantry_items")] {
        let id = n(server, &format!("SELECT id FROM {tbl}"));
        let ask = |preview: bool| run(server, "trash.delete", json!({ "cmd": cmd, "args": { "id": id }, "client": "Prova", "preview": preview }));
        let p = ask(true);
        assert!(p["preview"] == true && p["rows"].as_i64().unwrap() > 0, "{p}");
        let mut now = all(server);
        now.as_object_mut().unwrap().remove("trash");
        assert_eq!(now, before, "l'anteprima di {cmd} non cancella");
        ask(false);
        t.round();
        for c in [phone, desk, server] {
            assert_eq!(n(c, &format!("SELECT COUNT(*) FROM {tbl}")), 0, "{cmd}");
        }
        // Si ripristina da un altro dispositivo: torna ovunque, uguale a prima.
        let trash = run(desk, "trash.list", json!({}));
        assert_eq!((trash[0]["cmd"].clone(), trash.as_array().unwrap().len()), (json!(cmd), 1));
        run(desk, "trash.restore", json!({ "id": trash[0]["id"] }));
        t.round();
        for c in [phone, desk, server] {
            let mut now = all(c);
            now.as_object_mut().unwrap().remove("trash");
            assert_eq!(now, before, "{cmd}");
        }
        assert_eq!(dispatch(desk, "trash.restore", &json!({ "id": trash[0]["id"] })).unwrap_err().code, "already_restored");
    }
    // Consensi, condivisioni e cancellazioni in blocco no.
    for cmd in ["health.consents.delete", "health.shares.revoke", "nutrition.diary.clear_meal", "system.reset_all"] {
        assert_eq!(dispatch(server, "trash.delete", &json!({ "cmd": cmd, "args": { "id": 1 } })).unwrap_err().code, "not_allowed");
    }
    // L'alimento cancellato dopo la voce del diario: si dice, non si scrive a metà.
    let id = n(server, "SELECT id FROM diary");
    run(server, "trash.delete", json!({ "cmd": "nutrition.diary.delete", "args": { "id": id }, "client": "Prova", "preview": false }));
    let food = n(server, "SELECT id FROM foods WHERE name = 'Mela inventata'");
    run(server, "trash.delete", json!({ "cmd": "nutrition.foods.delete", "args": { "id": food }, "client": "Prova", "preview": false }));
    let list = run(server, "trash.list", json!({}));
    assert_eq!(dispatch(server, "trash.restore", &json!({ "id": list[1]["id"] })).unwrap_err().code, "not_restorable");
    run(server, "trash.restore", json!({ "id": list[0]["id"] }));
    run(server, "trash.restore", json!({ "id": list[1]["id"] }));
    assert_eq!(n(server, "SELECT COUNT(*) FROM diary"), 1);
}

/// Ogni comando consentito all'IA trova la sua voce nei dati di prova, la toglie e la rimette.
#[test]
fn every_allowed_deletion_can_be_undone() {
    let c = store::open(":memory:").unwrap();
    run(&c, "system.load_demo", json!({}));
    run(&c, "nutrition.shopping.add", json!({ "name": "Sale inventato" }));
    run(&c, "nutrition.foods.save", json!({ "name": "Alimento inventato", "kcal": 100 }));
    run(&c, "nutrition.diary.quick_save", json!({ "date": "2026-12-01", "meal": "Pranzo", "label": "Veloce", "kcal": 100 }));
    run(&c, "nutrition.meals.save", json!({ "name": "Pasto inventato", "items": [{ "food_id": 1, "grams": 50 }] }));
    run(&c, "training.exercises.save", json!({ "name": "Esercizio inventato", "muscle": "Petto", "equipment": "Manubri" }));
    run(&c, "training.stretch.save", json!({ "name": "Stretching inventato", "items": [] }));
    run(&c, "training.timers.save", json!({ "name": "Timer inventato", "mode": "tabata", "work_s": 20, "rest_s": 10, "rounds": 8 }));
    run(&c, "training.gyms.save", json!({ "name": "Palestra inventata", "equipment": [] }));
    run(&c, "pantry.add", json!({ "name": "Riso", "qty": 500, "unit": "g", "place": "Dispensa" }));
    run(&c, "health.documents.save", json!({ "title": "Documento inventato", "kind": "referto", "date": "2026-12-01" }));
    run(&c, "health.journal.save", json!({ "text": "Nota inventata" }));
    run(&c, "brain.profile.save", json!({ "goals": "Obiettivo inventato", "preview": false }));
    run(&c, "training.photos.add", json!({ "date": "2026-12-01", "path": "Foto/inventata.jpg" }));
    run(&c, "nutrition.weight_goals.save", json!({ "date": "2026-12-01", "start_kg": 80, "target_kg": 76, "weekly_kg": 0.4 }));
    run(&c, "notes.save", json!({ "text": "Nota veloce inventata", "area": "nutrition" }));
    run(&c, "labs.save", json!({ "name": "Esame inventato", "value_text": "1,5", "unit": "g/L", "date": "2026-12-01" }));
    run(&c, "health.medicines.save", json!({ "name": "Farmaco inventato", "dose": "una" }));
    let med = crate::store::rows(&c, "SELECT id FROM medicines", []).unwrap()[0]["id"].clone();
    run(&c, "health.medicines.mark", json!({ "id": med, "date": "2026-11-01", "time": "08:00" }));
    run(&c, "labs.favorites.save", json!({ "on": true, "items": [{ "name": "Esame inventato", "unit": "g/L" }] }));
    run(&c, "health.about.save", json!({ "kind": "allergy", "text": "Voce inventata" }));
    run(&c, "health.composition.save", json!({ "date": "2026-11-01", "weight_kg": 71.5, "fat_pct": 18.5, "water_l": 41 }));
    run(&c, "nutrition.totals.save", json!({ "date": "2026-11-01", "source": "Fonte inventata", "kcal": 2000 }));
    run(&c, "training.totals.save", json!({ "date": "2026-11-01", "source": "Fonte inventata", "name": "Panca inventata", "sets": 3 }));
    run(&c, "docs.save", json!({ "area": "training", "title": "Scheda inventata" }));
    run(&c, "plans.save", json!({ "area": "cardio", "name": "Programma inventato", "sessions": [{ "name": "Corsa facile", "sport": "run" }] }));
    let written = n(&c, "SELECT MIN(id) FROM mind_entries");
    run(&c, "reflections.save", json!({ "text": "Riflessione inventata", "entry_ids": [written] }));
    let live = run(&c, "training.workout.start", json!({}))["id"].as_i64().unwrap();
    run(&c, "training.set.add", json!({ "workout_id": live, "exercise_id": 16 }));
    for s in specs(&c).unwrap() {
        c.execute_batch(&format!("UPDATE {} SET gid = gid WHERE gid IS NOT NULL", s.name)).unwrap();
    }
    for x in undo::DELETABLE {
        let sql = match x.cmd {
            "training.exercises.delete" => "SELECT id FROM exercises WHERE name = 'Esercizio inventato'",
            "training.programs.delete" => "SELECT MIN(id) FROM programs",
            "plans.delete" => "SELECT MIN(id) FROM activity_plans",
            "training.workout.delete" => "SELECT MIN(id) FROM workouts",
            "training.set.delete" => "SELECT MIN(id) FROM workout_sets",
            "training.timers.delete" => "SELECT MAX(id) FROM timer_presets",
            "training.stretch.delete" => "SELECT MAX(id) FROM stretch_routines WHERE custom = 1",
            "training.gyms.delete" => "SELECT MAX(id) FROM gyms WHERE active = 0",
            "nutrition.foods.delete" => "SELECT MAX(id) FROM foods WHERE custom = 1 AND name = 'Alimento inventato'",
            "nutrition.diary.delete" => "SELECT MIN(id) FROM diary",
            "nutrition.diary.quick_delete" => "SELECT MAX(id) FROM quick_entries",
            "nutrition.recipes.delete" => "SELECT MIN(id) FROM recipes",
            "nutrition.meals.delete" => "SELECT MAX(id) FROM saved_meals",
            "pantry.remove" => "SELECT MAX(id) FROM pantry_items",
            "pantry.batch.remove" => "SELECT MIN(id) FROM pantry_batches",
            "health.documents.delete" => "SELECT MAX(id) FROM documents WHERE title = 'Documento inventato'",
            "health.appointments.delete" => "SELECT MIN(id) FROM appointments",
            "health.prep.delete" => "SELECT MIN(id) FROM visit_prep",
            "health.measurements.delete" => "SELECT MIN(id) FROM measurements",
            "health.journal.delete" => "SELECT MIN(id) FROM journal",
            "labs.delete" => "SELECT MIN(id) FROM lab_results",
            "health.medicines.delete" => "SELECT MIN(id) FROM medicines",
            "health.about.delete" => "SELECT MIN(id) FROM about_me",
            "health.composition.delete" => "SELECT MIN(id) FROM body_composition",
            "docs.delete" => "SELECT MIN(id) FROM area_docs",
            "health.deadlines.delete" => "SELECT MIN(id) FROM deadlines",
            "training.body.delete" => "SELECT MIN(id) FROM body_metrics",
            "training.photos.delete" => "SELECT MIN(id) FROM progress_photos",
            "nutrition.weight_goals.delete" => "SELECT MIN(id) FROM weight_goals",
            "mind.entries.delete" => "SELECT MIN(id) FROM mind_entries",
            "reflections.delete" => "SELECT MIN(id) FROM mind_reflections",
            _ => "SELECT 0",
        };
        let args = match x.cmd {
            "nutrition.shopping.remove" => json!({ "name": "Sale inventato" }),
            "nutrition.totals.delete" => json!({ "date": "2026-11-01", "source": "Fonte inventata" }),
            "training.totals.delete" => json!({ "date": "2026-11-01", "source": "Fonte inventata", "name": "Panca inventata" }),
            "training.workout.remove_exercise" => json!({ "workout_id": live, "exercise_id": 16 }),
            "brain.profile.delete" => json!({}),
            "notes.delete" => json!({ "id": format!("n{}", n(&c, "SELECT MAX(id) FROM quick_notes")) }),
            _ => json!({ "id": n(&c, sql) }),
        };
        let before = all(&c);
        let r = run(&c, "trash.delete", json!({ "cmd": x.cmd, "args": args, "client": "Prova", "preview": false }));
        let mut gone = all(&c);
        let bin = if x.area == "health" { "health_trash" } else { "trash" };
        assert_ne!(gone[bin], before[bin], "{}", x.cmd);
        run(&c, "trash.restore", json!({ "id": r["trash_id"] }));
        gone = all(&c);
        for (k, v) in before.as_object().unwrap() {
            if k != bin {
                assert_eq!(&gone[k], v, "{} {k}", x.cmd);
            }
        }
    }
}

#[cfg(not(feature = "store"))] // La versione pubblica scarta e non mostra Salute: la prova equivalente è in sync/tests_store.rs.
#[test]
fn what_the_ai_writes_in_health_can_be_undone() {
    let c = store::open(":memory:").unwrap();
    let old = run(&c, "health.journal.save", json!({ "text": "scritta da me" }))["id"].clone();
    let list = || run(&c, "health.ai.list", json!({}));
    let ai = |cmd: &str, args: Value| undo::watched(&c, "Prova", cmd, || dispatch(&c, cmd, &args)).unwrap();
    ai("health.journal.save", json!({ "text": "anteprima", "preview": true }));
    ai("nutrition.foods.save", json!({ "name": "Mela", "kcal": 50 }));
    assert_eq!(list(), json!([]));
    ai("health.journal.save", json!({ "id": old, "text": "corretta dall'IA" }));
    ai("health.journal.save", json!({ "id": old, "text": "corretta due volte" }));
    ai("training.body.save", json!({ "date": "2026-12-01", "kind": "weight", "value": 70, "unit": "kg" }));
    let l = list();
    assert_eq!(l.as_array().unwrap().len(), 2, "{l}");
    let find = |t: &str| l.as_array().unwrap().iter().find(|x| x["tbl"] == t).unwrap().clone();
    let (j, b) = (find("journal"), find("body_metrics"));
    assert_eq!((j["new"].clone(), b["new"].clone(), b["title"].clone(), j["client"].clone()), (json!(false), json!(true), json!("Peso 70 kg"), json!("Prova")));
    run(&c, "health.ai.undo", json!({ "id": j["id"] }));
    assert_eq!(c.query_row("SELECT text FROM journal", [], |r| r.get::<_, String>(0)).unwrap(), "scritta da me");
    run(&c, "health.ai.undo", json!({ "id": b["id"] }));
    assert_eq!(n(&c, "SELECT COUNT(*) FROM body_metrics"), 0);
    ai("health.deadlines.save", json!({ "title": "Visita inventata", "kind": "checkup", "due": "2027-01-10" }));
    let id = list()[0]["id"].clone();
    c.execute("UPDATE deadlines SET note = 'cambiata da me'", []).unwrap();
    assert_eq!(dispatch(&c, "health.ai.undo", &json!({ "id": id })).unwrap_err().code, "changed");
    run(&c, "health.ai.confirm", json!({ "id": id }));
    assert_eq!(list(), json!([]));
    assert_eq!(run(&c, "health.ai.list", json!({ "all": true }))[0]["status"], "confirmed");
}

/// Annullare toglie solo ciò che ha scritto l'IA: una correzione della persona fatta fra due scritture dell'IA resta.
#[cfg(not(feature = "store"))] // La versione pubblica scarta e non mostra Salute: la prova equivalente è in sync/tests_store.rs.
#[test]
fn undo_keeps_what_the_person_wrote_between_two_ai_writes() {
    let c = store::open(":memory:").unwrap();
    let ai = |cmd: &str, args: Value| undo::watched(&c, "Prova", cmd, || dispatch(&c, cmd, &args)).unwrap();
    let id = ai("health.journal.save", json!({ "text": "dell'IA" }))["id"].clone();
    // La voce vale già prima di qualunque conferma.
    assert_eq!(run(&c, "health.journal.list", json!({}))[0]["text"], "dell'IA");
    run(&c, "health.journal.save", json!({ "id": id, "text": "corretta da me" }));
    ai("health.journal.save", json!({ "id": id, "text": "riscritta dall'IA" }));
    let l = run(&c, "health.ai.list", json!({ "all": true }));
    assert_eq!((l.as_array().unwrap().len(), l[0]["new"].clone(), l[0]["undoable"].clone()), (1, json!(false), json!(true)), "{l}");
    run(&c, "health.ai.undo", json!({ "id": l[0]["id"] }));
    assert_eq!(c.query_row("SELECT text FROM journal", [], |r| r.get::<_, String>(0)).unwrap(), "corretta da me");
    assert_eq!(run(&c, "health.ai.list", json!({ "all": true })), json!([]), "annullata, esce dall'elenco");
    // Cambiata dopo dalla persona: resta nel registro, ma non si annulla più da lì.
    ai("health.journal.save", json!({ "id": id, "text": "di nuovo l'IA" }));
    run(&c, "health.journal.save", json!({ "id": id, "text": "di nuovo io" }));
    let l = run(&c, "health.ai.list", json!({ "all": true }));
    assert!(l.as_array().unwrap().iter().all(|x| x["undoable"] == false), "{l}");
}

/// Un file esportato non porta né consensi né il modo in cui un archivio tratta Salute.
#[test]
fn a_backup_never_changes_consents_or_the_server_flag() {
    let (server, phone) = (store::open(":memory:").unwrap(), store::open(":memory:").unwrap());
    receive_with_consent(&server).unwrap();
    run(&phone, "system.import_all", run(&server, "system.export_all", json!({})));
    assert!(!is_server(&phone).unwrap());
    consent(&phone, "notice", true);
    run(&server, "system.import_all", run(&phone, "system.export_all", json!({})));
    assert!(is_server(&server).unwrap() && !crate::privacy::active(&server, "notice").unwrap());
}

/// Cancellare in Salute: passa solo col consenso, si recupera altrove, e l'accesso tolto non si riapre.
#[cfg(not(feature = "store"))] // spedisce Salute: con il sì dell'App Store non esce
#[test]
fn health_deletions_follow_the_consent_and_never_reopen_access() {
    let t = Trio::new();
    let (phone, desk) = (&t.d[0].0, &t.d[1].0);
    consent(phone, "notice", true);
    consent(phone, "server", true);
    consent(phone, "journal", true); // il cestino parla di tutte e due le aree: viaggia con tutti e due i sì
    let doc = run(phone, "health.documents.save", json!({ "title": "Referto inventato", "kind": "referto", "date": "2026-12-01", "file_path": "a.pdf", "file_type": "pdf" }))["id"].clone();
    run(phone, "health.shares.add", json!({ "document_id": doc, "recipient": "Studio inventato", "channel": "E-mail" }));
    let visit = run(phone, "health.appointments.save", json!({ "title": "Visita inventata", "starts_at": "2026-12-20T10:00:00" }))["id"].clone();
    run(phone, "health.prep.add", json!({ "appointment_id": visit, "kind": "document", "text": "Porta il referto", "document_id": doc }));
    t.round();
    consent(desk, "server", true);
    consent(desk, "journal", true);
    t.round();
    let del = |cmd: &str, sql: &str| run(desk, "trash.delete", json!({ "cmd": cmd, "args": { "id": n(desk, sql) }, "client": "Prova", "preview": false }));
    let r = del("health.documents.delete", "SELECT id FROM documents");
    assert!(r["accesses_revoked"] == 1 && r["trash_id"].as_i64().unwrap() < 0, "{r}");
    del("health.appointments.delete", "SELECT id FROM appointments");
    t.round();
    t.round();
    assert_eq!(n(phone, "SELECT (SELECT COUNT(*) FROM documents) + (SELECT COUNT(*) FROM appointments) + (SELECT COUNT(*) FROM visit_prep)"), 0);
    let list = run(phone, "trash.list", json!({}));
    assert_eq!((list.as_array().unwrap().len(), n(phone, "SELECT COUNT(*) FROM trash")), (2, 0));
    for x in list.as_array().unwrap().iter().rev() {
        run(phone, "trash.restore", json!({ "id": x["id"] }));
    }
    t.round();
    t.round();
    for c in [phone, desk] {
        assert_eq!(n(c, "SELECT COUNT(*) FROM documents WHERE file_path = 'a.pdf'"), 1);
        assert_eq!(n(c, "SELECT COUNT(*) FROM shares WHERE revoked_at IS NOT NULL"), 1);
        assert_eq!(n(c, "SELECT COUNT(*) FROM visit_prep"), 1);
    }
    assert_eq!(run(phone, "trash.empty", json!({}))["documents"], json!([]), "il file di una voce ripristinata resta");
    del("health.documents.delete", "SELECT id FROM documents");
    assert_eq!(run(desk, "trash.empty", json!({}))["documents"], json!(["a.pdf"]));
}

/// A-03: ciò che elimina la persona si può riavere finché «Annulla» è a schermo; non compare fra le voci dell'IA e poi va via davvero.
#[test]
fn a_person_can_undo_a_deletion_and_then_it_is_gone() {
    let c = store::open(":memory:").unwrap();
    let ex = run(&c, "training.exercises.save", json!({ "name": "Esercizio inventato", "muscle": "Petto", "equipment": "Manubri" }))["id"].clone();
    let del = |client: &str| run(&c, "trash.delete", json!({ "cmd": "training.exercises.delete", "args": { "id": n(&c, "SELECT id FROM exercises WHERE name = 'Esercizio inventato'") }, "client": client, "preview": false }))["trash_id"].clone();
    assert!(!ex.is_null());
    let id = del("");
    assert_eq!(run(&c, "trash.list", json!({})), json!([]));
    run(&c, "trash.restore", json!({ "id": id }));
    assert_eq!(n(&c, "SELECT COUNT(*) FROM exercises WHERE name = 'Esercizio inventato'"), 1);
    del("");
    assert_eq!(run(&c, "trash.forget", json!({}))["deleted"], 2);
    assert_eq!(n(&c, "SELECT (SELECT COUNT(*) FROM trash) + (SELECT COUNT(*) FROM exercises WHERE name = 'Esercizio inventato')"), 0);
}

/// Annullare una voce nuova dell'IA non porta via ciò che la persona vi ha collegato dopo.
#[cfg(not(feature = "store"))] // La versione pubblica scarta e non mostra Salute: la prova equivalente è in sync/tests_store.rs.
#[test]
fn undoing_a_new_entry_never_takes_away_what_the_person_added() {
    let c = store::open(":memory:").unwrap();
    let ai = |cmd: &str, args: Value| undo::watched(&c, "Prova", cmd, || dispatch(&c, cmd, &args)).unwrap()["id"].clone();
    let doc = ai("health.documents.save", json!({ "title": "Referto inventato", "kind": "referto", "date": "2026-12-01" }));
    let visit = ai("health.appointments.save", json!({ "title": "Visita inventata", "starts_at": "2026-12-20T10:00:00" }));
    let free = ai("health.documents.save", json!({ "title": "Libero", "kind": "referto", "date": "2026-12-01" }));
    run(&c, "health.shares.add", json!({ "document_id": doc, "recipient": "Studio inventato", "channel": "E-mail" }));
    let prep = run(&c, "health.prep.add", json!({ "appointment_id": visit, "kind": "question", "text": "Domanda mia" }))["id"].clone();
    let undo = |tbl: &str, row: &Value| {
        let list = run(&c, "health.ai.list", json!({}));
        let x = list.as_array().unwrap().iter().find(|x| x["tbl"] == tbl && x["row_id"] == *row).unwrap()["id"].clone();
        dispatch(&c, "health.ai.undo", &json!({ "id": x }))
    };
    assert_eq!(undo("documents", &doc).unwrap_err().code, "changed");
    assert_eq!(undo("appointments", &visit).unwrap_err().code, "changed");
    assert_eq!(n(&c, "SELECT (SELECT COUNT(*) FROM shares) + (SELECT COUNT(*) FROM visit_prep)"), 2);
    undo("documents", &free).unwrap();
    run(&c, "health.prep.delete", json!({ "id": prep }));
    undo("appointments", &visit).unwrap();
    assert_eq!(n(&c, "SELECT (SELECT COUNT(*) FROM documents) * 10 + (SELECT COUNT(*) FROM appointments)"), 10);
}

/// Senza il consenso pasti e allenamenti non partono, e nessuno se ne accorge come di un errore; il sì vale
/// per il dispositivo che lo dà e per il server, e fa partire anche ciò che era stato scritto prima.
#[cfg(not(feature = "store"))] // spedisce Salute: con il sì dell'App Store non esce
#[test]
fn meals_and_training_wait_for_consent_everywhere() {
    let t = Trio::without_consents();
    let (phone, desk, server) = (&t.d[0].0, &t.d[1].0, &t.d[2].0);
    let foods = |c: &Connection, name: &str| n(c, &format!("SELECT COUNT(*) FROM foods WHERE name = '{name}'"));
    fill(phone);
    run(server, "nutrition.foods.save", json!({ "name": "Noce inventata", "kcal": 654 }));
    t.round();
    assert!(!t.mailbox().contains("inventata"));
    assert_eq!((foods(desk, "Mela inventata"), foods(phone, "Noce inventata")), (0, 0));
    // Salute ha il suo consenso: non porta con sé il resto.
    consent(phone, "notice", true);
    consent(phone, "server", true);
    t.round();
    assert_eq!((n(desk, "SELECT COUNT(*) FROM journal"), foods(desk, "Mela inventata")), (1, 0));
    run(desk, "nutrition.foods.save", json!({ "name": "Fico inventato", "kcal": 47 }));
    consent(phone, "daily", true);
    t.round();
    assert_eq!((foods(desk, "Mela inventata"), foods(phone, "Noce inventata")), (1, 1));
    assert_eq!((foods(phone, "Fico inventato"), foods(server, "Fico inventato")), (0, 0), "Desk manda solo col suo sì");
    consent(desk, "daily", true);
    t.round();
    for c in [phone, desk, server] {
        assert_eq!((foods(c, "Mela inventata"), foods(c, "Noce inventata"), foods(c, "Fico inventato")), (1, 1, 1));
    }
    assert_eq!(all(phone), all(desk));
    assert_eq!(all(phone), all(server));
    // Tolto: via dalla casella e dal server, Salute esclusa; sui dispositivi resta tutto, e nulla torna come eliminazione.
    let (a, b) = (all(phone), all(desk));
    consent(desk, "daily", false);
    run(phone, "nutrition.foods.save", json!({ "name": "Kiwi inventato", "kcal": 61 })); // il telefono non lo sa ancora
    t.sync(0);
    t.sync(1);
    t.sync(2);
    t.round();
    t.round();
    assert_eq!(n(server, "SELECT COUNT(*) FROM foods WHERE name LIKE '%inventat%'"), 0);
    assert!(!t.mailbox().contains("inventat"));
    assert!(n(server, "SELECT COUNT(*) FROM exercises") > 0, "il catalogo di base resta");
    assert_eq!(n(server, "SELECT COUNT(*) FROM journal"), 1, "Salute ha il suo consenso");
    for t in ["_sync_log", "_sync_tomb", "_sync_conflicts", "_sync_pending"] {
        assert_eq!(n(server, &format!("SELECT COUNT(*) FROM {t} WHERE tbl = 'foods'")), 0, "{t}");
    }
    let f = std::fs::read(t.dir.path().join("server.sqlite")).unwrap();
    assert!(!f.windows(14).any(|w| w == b"Mela inventata"), "si legge ancora nel file");
    for (c, before) in [(phone, &a), (desk, &b)] {
        for (tbl, rows) in before.as_object().unwrap().iter().filter(|(t, _)| *t != "privacy_choices") {
            let now = all(c);
            let lost = rows.as_array().unwrap().iter().find(|r| !now[tbl].as_array().unwrap().contains(r));
            assert!(lost.is_none(), "{tbl}: un dispositivo ha perso {lost:?}");
        }
    }
    run(phone, "nutrition.foods.save", json!({ "name": "Pera inventata", "kcal": 57 }));
    t.round();
    assert_eq!((foods(desk, "Pera inventata"), foods(server, "Mela inventata")), (0, 0));
    // Di nuovo dato: arriva ciò che era rimasto indietro.
    consent(desk, "daily", true);
    t.round();
    consent(phone, "daily", true);
    t.round();
    t.round();
    for c in [phone, desk, server] {
        assert_eq!((foods(c, "Pera inventata"), foods(c, "Mela inventata"), foods(c, "Noce inventata")), (1, 1, 1));
    }
    assert_eq!(all(phone), all(desk));
    assert_eq!(all(phone), all(server));
    // Tolto e ridato prima che gli altri se ne accorgano: alla fine c'è tutto, ovunque.
    consent(phone, "daily", false);
    consent(phone, "daily", true);
    t.round();
    consent(desk, "daily", true);
    t.round();
    assert_eq!(all(phone), all(desk));
    assert_eq!(all(phone), all(server));
}

/// Dopo «Scollega tutto» sulla casella non resta nulla di leggibile, il server perde Salute, i professionisti
/// perdono l'accesso, e sul telefono resta tutto.
#[cfg(not(feature = "store"))] // spedisce Salute: con il sì dell'App Store non esce
#[test]
fn disconnect_all_stops_everyone_and_keeps_the_data_here() {
    let t = Trio::new();
    let (phone, desk, server) = (&t.d[0].0, &t.d[1].0, &t.d[2].0);
    fill(phone);
    for p in ["notice", "server", "ai_claude", "ai_read", "ai_write"] {
        consent(phone, p, true);
    }
    let doc = run(phone, "health.documents.save", json!({ "title": "Referto inventato", "kind": "referto", "date": "2026-12-01" }))["id"].clone();
    run(phone, "health.shares.add", json!({ "document_id": doc, "recipient": "Studio inventato", "channel": "Prova" }));
    t.round();
    assert_eq!(n(server, "SELECT COUNT(*) FROM journal"), 1);
    assert_eq!(dispatch(server, "privacy.disconnect_all", &json!({})).unwrap_err().code, "not_allowed");
    // Qualcosa di nuovo resta in viaggio nel momento in cui si scollega.
    run(phone, "nutrition.foods.save", json!({ "name": "Pera inventata", "kcal": 57 }));
    run(phone, "health.journal.save", json!({ "text": SECRET }));
    t.sync(0);
    assert!(t.mailbox().contains("Pera inventata") && t.mailbox().contains(SECRET));
    let r = run(phone, "privacy.disconnect_all", json!({}));
    assert_eq!((r["professionals"].as_i64(), r["consents"].as_i64()), (Some(1), Some(5)));
    assert!(!crate::privacy::ai_allowed(phone, "claude").unwrap().read);
    t.sync(0);
    assert!(!t.mailbox().contains("inventata") && !t.mailbox().contains(SECRET));
    t.round();
    t.server_is_clean();
    run(phone, "nutrition.foods.save", json!({ "name": "Noce inventata", "kcal": 654 }));
    t.round();
    assert_eq!(n(desk, "SELECT COUNT(*) FROM foods WHERE name IN ('Pera inventata', 'Noce inventata')"), 0);
    assert_eq!((n(phone, "SELECT COUNT(*) FROM journal"), n(phone, "SELECT COUNT(*) FROM shares WHERE revoked_at IS NULL")), (2, 0));
    assert_eq!(n(phone, "SELECT COUNT(*) FROM foods WHERE name LIKE '%inventata'"), 3);
    // Rifarlo non aggiunge nulla.
    assert_eq!(run(phone, "privacy.disconnect_all", json!({})), json!({ "consents": 0, "professionals": 0 }));
}

/// Il server riceve la revoca ma non riesce a spedire: in chiaro non resta nulla, c'è solo il pacchetto sigillato.
fn only_sealed(t: &Trio, text: &str) {
    let server = &t.d[2].0;
    run(server, "sync.run", json!({ "key": t.key, "token": t.d[2].1, "max_blocks": 0 }));
    assert!(n(server, "SELECT COUNT(*) FROM _sync_return") > 0);
    for f in ["server.sqlite", "server.sqlite-wal"] {
        let b = std::fs::read(t.dir.path().join(f)).unwrap_or_default();
        assert!(!b.windows(text.len()).any(|w| w == text.as_bytes()), "{f}: si legge ancora");
    }
}

/// Ciò che l'IA ha scritto sul server e che nessun dispositivo ha ancora ricevuto torna indietro, poi si cancella.
#[test]
fn a_revoke_never_destroys_what_the_devices_have_not_seen() {
    let t = Trio::without_consents();
    let (phone, server) = (&t.d[0].0, &t.d[2].0);
    consent(phone, "notice", true);
    t.round();
    // Finestra lunga: senza consenso il server trattiene ciò che l'IA scrive; un sì seguito subito da un no lo cancella.
    run(server, "nutrition.foods.save", json!({ "name": "Noce inventata", "kcal": 654 }));
    t.round();
    consent(phone, "daily", true);
    consent(phone, "daily", false);
    t.sync(0);
    only_sealed(&t, "Noce inventata");
    assert_eq!(n(server, "SELECT COUNT(*) FROM foods WHERE name = 'Noce inventata'"), 0);
    t.round();
    assert_eq!(n(phone, "SELECT COUNT(*) FROM foods WHERE name = 'Noce inventata'"), 1);
    assert_eq!((n(server, "SELECT COUNT(*) FROM foods WHERE name = 'Noce inventata'"), n(server, "SELECT COUNT(*) FROM _sync_return")), (0, 0));
}

/// Lo stesso difetto per Salute: finestra breve, con il consenso attivo.
#[cfg(not(feature = "store"))] // La versione pubblica scarta e non mostra Salute: la prova equivalente è in sync/tests_store.rs.
#[test]
fn a_health_revoke_never_destroys_what_the_devices_have_not_seen() {
    let t = Trio::new();
    let (phone, server) = (&t.d[0].0, &t.d[2].0);
    consent(phone, "notice", true);
    consent(phone, "server", true);
    t.round();
    run(server, "health.journal.save", json!({ "text": SECRET }));
    consent(phone, "server", false);
    t.sync(0);
    only_sealed(&t, SECRET);
    t.server_is_clean();
    t.round();
    assert_eq!((n(phone, "SELECT COUNT(*) FROM journal"), n(server, "SELECT COUNT(*) FROM _sync_return")), (1, 0));
    t.server_is_clean();
}

/// Dopo 7 giorni senza riuscire a spedire, il server cancella comunque.
#[test]
fn what_cannot_be_returned_goes_away_after_seven_days() {
    let t = Trio::new();
    let (phone, server) = (&t.d[0].0, &t.d[2].0);
    t.round();
    run(server, "nutrition.foods.save", json!({ "name": "Noce inventata", "kcal": 654 }));
    consent(phone, "daily", false);
    t.sync(0);
    only_sealed(&t, "Noce inventata");
    let age = |days: i64| server.execute("UPDATE _sync_return SET at = ?1", [days_ago(days)]).unwrap();
    age(6);
    run(server, "sync.net.link", json!({ "key": t.key }));
    assert_eq!(n(server, "SELECT COUNT(*) FROM _sync_return"), 1);
    age(8);
    run(server, "sync.net.link", json!({ "key": t.key }));
    assert_eq!(n(server, "SELECT COUNT(*) FROM _sync_return"), 0);
    t.round();
    assert_eq!(n(phone, "SELECT COUNT(*) FROM foods WHERE name = 'Noce inventata'"), 0);
}

/// «Scollega tutto» toglie il server dalla casella solo quando ha restituito: prima, l'app sa di dover aspettare.
#[test]
fn disconnecting_waits_for_the_server_to_give_back() {
    let t = Trio::without_consents();
    let (phone, server) = (&t.d[0].0, &t.d[2].0);
    let done = |c: &Connection| run(c, "privacy.get", json!({}))["server_done"] == true;
    t.round();
    run(server, "nutrition.foods.save", json!({ "name": "Noce inventata", "kcal": 654 }));
    t.round();
    assert!(!done(phone));
    run(phone, "privacy.disconnect_all", json!({}));
    t.sync(0);
    assert!(!done(phone), "il server non ha ancora risposto");
    t.sync(2);
    t.sync(0);
    assert!(done(phone));
    assert_eq!(n(phone, "SELECT COUNT(*) FROM foods WHERE name = 'Noce inventata'"), 1);
    assert_eq!(n(server, "SELECT COUNT(*) FROM foods WHERE name = 'Noce inventata'"), 0);
    // Un server spento da troppo tempo non tiene in ostaggio nessuno.
    let (c, _) = &Trio::without_consents().d[0];
    run(c, "privacy.disconnect_all", json!({}));
    assert!(!done(c));
    c.execute("UPDATE privacy_choices SET at = ?1", [days_ago(8)]).unwrap();
    assert!(done(c));
}

/// Sul server l'IA scrive pasti e allenamenti solo con un sì, e con un no non li legge; sui dispositivi può sempre.
#[test]
fn the_ai_on_the_server_follows_the_consent_for_meals_and_training() {
    use crate::privacy::daily_allowed;
    let t = Trio::without_consents();
    let (phone, server) = (&t.d[0].0, &t.d[2].0);
    consent(phone, "notice", true);
    t.round();
    assert_eq!(daily_allowed(server).unwrap(), (true, false), "mai chiesto");
    for (on, want) in [(true, (true, true)), (false, (false, false)), (true, (true, true))] {
        consent(phone, "daily", on);
        t.round();
        assert_eq!(daily_allowed(server).unwrap(), want, "{on}");
        assert_eq!(daily_allowed(phone).unwrap(), (true, true));
    }
    server.execute("UPDATE privacy_choices SET version = 0 WHERE purpose = 'daily'", []).unwrap();
    assert_eq!(daily_allowed(server).unwrap(), (true, false), "testo cambiato");
}

/// Una voce del Diario tolta dalla tua IA sta nella tabella del cestino di Salute, ma con l'area sua: il collegamento la elenca e la recupera.
#[test]
fn a_journal_entry_deleted_by_the_ai_is_listed_under_its_area() {
    let c = store::open(":memory:").unwrap();
    let id = run(&c, "mind.entries.save", json!({ "kind": "journal", "body": "voce inventata" }))["entry"]["id"].clone();
    let r = run(&c, "trash.delete", json!({ "cmd": "mind.entries.delete", "args": { "id": id }, "client": "Prova", "preview": false }));
    let l = run(&c, "trash.list", json!({ "areas": ["mind"] }));
    assert_eq!(l.as_array().unwrap().len(), 1, "{l}");
    assert!(!l.to_string().contains("voce inventata"), "il titolo non mostra il testo");
    run(&c, "trash.restore", json!({ "id": r["trash_id"] }));
    assert_eq!(run(&c, "mind.entries.list", json!({}))["entries"][0]["body"], "voce inventata");
}

/// Un testo cambiato si chiede di nuovo, gli altri no: dalla 5 cambia da dove passano i dati, dalla 3 anche ciò che copre Psiche.
#[test]
fn a_changed_text_asks_again_only_for_itself() {
    let c = store::open(":memory:").unwrap();
    for p in ["notice", "server", "daily", "copy", "ai_claude", "ai_read", "ai_write"] {
        run(&c, "privacy.set", json!({ "purpose": p, "granted": true }));
        assert!(crate::privacy::active(&c, p).unwrap(), "{p}: un consenso appena dato vale");
    }
    let on = |p: &str| crate::privacy::active(&c, p).unwrap();
    c.execute("UPDATE privacy_choices SET version = 5", []).unwrap();
    for p in ["notice", "server", "daily", "copy"] {
        assert!(!on(p), "{p}");
    }
    assert!(on("ai_claude"));
    // Dalla 12 i due permessi di Salute dell'app completa nominano farmaci, allergie e storia clinica.
    assert_eq!(on("ai_read"), cfg!(feature = "store"));
    // Dalla 8 ciò che scrive la tua IA vale senza conferma: si richiede solo quel permesso.
    assert!(!on("ai_write"));
    c.execute("UPDATE privacy_choices SET version = 7", []).unwrap();
    // Dalla 10 i pasti e gli allenamenti nominano la frequenza cardiaca, e la copia dell'app ridotta il Diario.
    let again: &[&str] = if cfg!(feature = "store") { &["daily", "copy", "ai_write"] } else { &["server", "daily", "ai_read", "ai_write"] };
    assert_eq!(["notice", "server", "daily", "copy", "ai_claude", "ai_read", "ai_write"].into_iter().filter(|p| !on(p)).collect::<Vec<_>>(), again);
    if cfg!(feature = "store") {
        return; // nell'app ridotta Salute non c'è
    }
    c.execute("UPDATE privacy_choices SET version = 3", []).unwrap();
    assert!(!on("ai_read") && !on("ai_write") && on("ai_claude"));
}

/// Aggiornando l'app il consenso vecchio non vale più: Psiche si ferma, il resto no. Riaccettato, ogni dispositivo
/// manda anche ciò che era stato scritto prima; il sì dato sull'altro non basta.
#[cfg(not(feature = "store"))]
#[test]
fn accepting_the_new_text_sends_what_was_held_back_device_by_device() {
    let t = Trio::new();
    consent(&t.d[0].0, "notice", true);
    consent(&t.d[0].0, "journal", true);
    consent(&t.d[1].0, "notice", true);
    consent(&t.d[1].0, "journal", true);
    t.round();
    for c in [&t.d[0].0, &t.d[1].0, &t.d[2].0] {
        assert!(crate::privacy::active(c, "journal").unwrap());
        c.execute("UPDATE privacy_choices SET version = 4 WHERE purpose = 'journal'", []).unwrap();
        super::settle_consent(c).unwrap();
    }
    run(&t.d[0].0, "mind.checkin.save", json!({ "date": "2026-12-16", "stress": 2 }));
    run(&t.d[1].0, "mind.checkin.save", json!({ "date": "2026-12-17", "stress": 4 }));
    for _ in 0..3 { t.round(); }
    assert_eq!((n(&t.d[0].0, "SELECT COUNT(*) FROM mind_checkins"), n(&t.d[1].0, "SELECT COUNT(*) FROM mind_checkins")), (1, 1));
    consent(&t.d[0].0, "journal", true);
    for _ in 0..3 { t.round(); }
    assert_eq!((n(&t.d[0].0, "SELECT COUNT(*) FROM mind_checkins"), n(&t.d[1].0, "SELECT COUNT(*) FROM mind_checkins")), (1, 2));
    consent(&t.d[1].0, "journal", true);
    for _ in 0..3 { t.round(); }
    assert_eq!((n(&t.d[0].0, "SELECT COUNT(*) FROM mind_checkins"), n(&t.d[1].0, "SELECT COUNT(*) FROM mind_checkins")), (2, 2));
}

/// Una scelta fatta nell'altra app, con la versione dei suoi testi.
fn other_app(c: &Connection, purpose: &str, granted: bool) {
    let (edition, version) = (if cfg!(feature = "store") { "full" } else { "store" }, crate::privacy::VERSION);
    c.execute("INSERT INTO privacy_choices (purpose, granted, at, version, text_hash, edition) VALUES (?1, ?2, '2026-12-23T10:00:00', ?3, '', ?4)", (purpose, granted, version, edition)).unwrap();
}
fn choice(c: &Connection, purpose: &str) -> Value {
    run(c, "privacy.get", json!({}))["choices"].as_array().unwrap().iter().find(|x| x["purpose"] == purpose).unwrap().clone()
}

/// I testi delle due app sono diversi, quindi passando dall'una all'altra il consenso si chiede di nuovo.
#[test]
fn a_consent_given_in_the_other_app_is_asked_again() {
    let c = store::open(":memory:").unwrap();
    let all = ["notice", "server", "daily", "copy", "ai_claude", "ai_chatgpt", "ai_read", "ai_write"];
    for p in all.iter().chain(&["adult"]) {
        other_app(&c, p, true);
    }
    for p in all {
        assert!(!crate::privacy::active(&c, p).unwrap(), "{p}");
        assert_eq!((choice(&c, p)["granted"].clone(), choice(&c, p)["renew"].clone()), (json!(false), json!(true)), "{p}");
    }
    assert!(crate::privacy::active(&c, "adult").unwrap(), "l'età è lo stesso testo");
    assert!(withheld(&c).unwrap().contains(&"diary"), "finché non si accetta non parte nulla");
    // Anche l'informativa è un'altra: si legge prima.
    assert_eq!(dispatch(&c, "privacy.set", &json!({ "purpose": "daily", "granted": true })).unwrap_err().code, "notice_first");
    for p in all {
        consent(&c, p, true);
        assert!(crate::privacy::active(&c, p).unwrap(), "{p}");
    }
    // Le scelte registrate prima che si scrivesse l'app si riconoscono dalla versione: la 4 era solo dell'app ridotta.
    for (version, store) in [(4, true), (5, false)] {
        c.execute("UPDATE privacy_choices SET edition = NULL, version = ?1", [version]).unwrap();
        assert_eq!(crate::privacy::active(&c, "ai_claude").unwrap(), store == cfg!(feature = "store"), "{version}");
        assert!(!crate::privacy::active(&c, "daily").unwrap(), "testo cambiato");
    }
}

/// iPhone dell'App Store e Desk completa insieme: ognuno chiede una volta, il sì dell'uno non toglie quello dell'altro.
/// Un no, dato dove si vuole, vale per tutti e due.
#[test]
fn the_two_apps_keep_their_own_yes_and_share_a_no() {
    let c = store::open(":memory:").unwrap();
    consent(&c, "notice", true);
    consent(&c, "daily", true);
    other_app(&c, "daily", true);
    assert!(crate::privacy::active(&c, "daily").unwrap() && choice(&c, "daily")["renew"] == false);
    other_app(&c, "daily", false);
    assert!(!crate::privacy::active(&c, "daily").unwrap() && crate::privacy::revoked(&c, "daily").unwrap());
    // Ridato di là, qui va richiesto.
    other_app(&c, "daily", true);
    assert!(!crate::privacy::active(&c, "daily").unwrap() && choice(&c, "daily")["renew"] == true);
}

/// Il server non mostra testi: accetta il sì di tutte e due le app. L'IA legge Salute e Psiche solo con quello dell'app completa.
#[test]
fn the_server_takes_either_yes_but_the_ai_needs_the_one_that_covers_health() {
    let c = store::open(":memory:").unwrap();
    let add = |p: &str, edition: &str| {
        c.execute("INSERT INTO privacy_choices (purpose, granted, at, version, text_hash, edition) VALUES (?1, 1, '2026-12-23T10:00:00', ?2, '', ?3)", (p, crate::privacy::VERSION, edition)).unwrap();
    };
    c.execute("INSERT INTO settings (key, value) VALUES (?1, 'true')", [SERVER]).unwrap();
    for p in ["server", "daily", "ai_claude", "ai_read", "ai_write"] {
        add(p, "store");
        assert!(crate::privacy::active(&c, p).unwrap(), "{p}");
    }
    assert!(crate::privacy::ai_allowed(&c, "claude").unwrap().health_write);
    add("server", "full");
    let a = crate::privacy::ai_allowed(&c, "claude").unwrap();
    assert!(a.read && !a.health_read && !a.health_write);
    add("ai_read", "full");
    add("ai_write", "full");
    assert!(crate::privacy::ai_allowed(&c, "claude").unwrap().health_write);
}

/// Passando di app, ciò che era rimasto fermo riparte dall'inizio dopo il sì nuovo, anche se nessuno scambio c'è stato in mezzo.
#[test]
fn a_new_yes_after_changing_app_sends_from_the_start() {
    let c = store::open(":memory:").unwrap();
    for p in ["notice", "server", "daily"] {
        other_app(&c, p, true);
    }
    c.execute("UPDATE _sync_link SET health_on = ?1, daily_on = 1, out_cursor = 7", [if cfg!(feature = "store") { 1 } else { 2 }]).unwrap();
    consent(&c, "notice", true);
    c.execute("UPDATE _sync_link SET out_cursor = 7", []).unwrap();
    consent(&c, "daily", true);
    assert_eq!(n(&c, "SELECT out_cursor FROM _sync_link"), 0);
    c.execute("UPDATE _sync_link SET out_cursor = 7", []).unwrap();
    consent(&c, "server", true);
    assert_eq!(n(&c, "SELECT out_cursor FROM _sync_link"), 0);
}

/// Chi viene dall'app completa ha ancora Salute e Psiche nell'archivio: il sì dell'App Store non le fa uscire.
#[test]
fn the_app_store_yes_covers_only_the_body() {
    let c = store::open(":memory:").unwrap();
    consent(&c, "notice", true);
    consent(&c, "server", true);
    let hide = withheld(&c).unwrap();
    assert!(!hide.contains(&"body_metrics") && !hide.contains(&"progress_photos"));
    for t in ["mind_entries", "measurements", "context_health_notes"] {
        assert!(sensitive_tables().contains(&t), "{t}");
        assert_eq!(hide.contains(&t), t == "mind_entries" || cfg!(feature = "store"), "{t}");
    }
    // Il Diario ha il suo sì, uguale nelle due app.
    consent(&c, "journal", true);
    assert!(!withheld(&c).unwrap().contains(&"mind_entries"));
}

/// Lo stesso, attraverso una casella vera: il peso viaggia e la revoca lo toglie dal server, il diario di Salute non esce mai.
#[cfg(feature = "store")]
#[test]
fn with_the_app_store_yes_weight_travels_and_health_never_does() {
    let t = Trio::new();
    let (phone, desk, server) = (&t.d[0].0, &t.d[1].0, &t.d[2].0);
    fill(phone);
    consent(phone, "notice", true);
    t.round();
    t.server_is_clean();
    consent(phone, "server", true);
    t.sync(0);
    assert!(t.mailbox().contains("body_metrics") && !t.mailbox().contains(SECRET));
    t.round();
    for c in [desk, server] {
        assert_eq!((n(c, "SELECT COUNT(*) FROM body_metrics"), n(c, "SELECT COUNT(*) FROM journal")), (1, 0));
    }
    consent(phone, "server", false);
    t.round();
    t.round();
    t.server_is_clean();
    assert_eq!((n(phone, "SELECT COUNT(*) FROM body_metrics"), n(phone, "SELECT COUNT(*) FROM journal"), n(desk, "SELECT COUNT(*) FROM body_metrics")), (1, 1, 1));
}

/// Una scelta scritta com'è, con l'app e la versione indicate.
fn raw_choice(c: &Connection, purpose: &str, granted: bool, version: i64, edition: Option<&str>) {
    c.execute("INSERT INTO privacy_choices (purpose, granted, at, version, text_hash, edition) VALUES (?1, ?2, '2026-12-24T10:00:00', ?3, '', ?4)", (purpose, granted, version, edition)).unwrap();
}

/// Tolto il consenso nell'app completa e dato subito in quella dell'App Store: finché il server non ha cancellato Salute, l'IA
/// non la legge. Il sì dell'App Store parla solo di peso, misure, passi e foto.
#[test]
fn a_store_yes_never_opens_health_still_waiting_to_be_erased() {
    let now = crate::privacy::VERSION;
    let c = store::open(":memory:").unwrap();
    c.execute("INSERT INTO settings (key, value) VALUES (?1, 'true')", [SERVER]).unwrap();
    for p in ["server", "ai_claude", "ai_read", "ai_write"] {
        raw_choice(&c, p, true, now, Some("full"));
    }
    run(&c, "health.journal.save", json!({ "text": SECRET }));
    let health = || { let a = crate::privacy::ai_allowed(&c, "claude").unwrap(); (a.health_read, a.health_write) };
    assert_eq!(health(), (true, true), "premessa");
    for p in ["server", "ai_read", "ai_write"] {
        raw_choice(&c, p, false, now, Some("full"));
        raw_choice(&c, p, true, now, Some("store"));
    }
    assert_eq!(n(&c, "SELECT COUNT(*) FROM journal"), 1, "la cancellazione aspetta lo scambio");
    assert_eq!(health(), (false, false));
    // Lo stesso se il sì dell'app completa non vale più solo perché il testo è cambiato: lì non si cancella nulla.
    c.execute("DELETE FROM privacy_choices WHERE purpose = 'server'", []).unwrap();
    raw_choice(&c, "server", true, 5, Some("full"));
    raw_choice(&c, "server", true, now, Some("store"));
    assert_eq!(health(), (false, false));
    // Cancellata Salute, il sì dell'App Store torna a valere per ciò che copre.
    super::wipe_sensitive(&c).unwrap();
    assert_eq!(health(), (true, true));
}

/// Con il solo sì dell'App Store il server tiene peso, misure, passi e foto, e scarta Salute e Psiche in arrivo da un dispositivo
/// che non sa ancora della revoca. Ridato il sì dell'app completa, chiede di rimandare ciò che ha scartato.
#[test]
fn the_server_keeps_only_what_the_yes_covers() {
    let now = crate::privacy::VERSION;
    let (server, desk) = (store::open(":memory:").unwrap(), store::open(":memory:").unwrap());
    server.execute("INSERT INTO settings (key, value) VALUES (?1, 'true')", [SERVER]).unwrap();
    raw_choice(&server, "server", true, now, Some("store"));
    super::settle_consent(&server).unwrap();
    fill(&desk);
    let packet = export_since(&desk, 0, NO_LIMIT, &[]).unwrap();
    apply(&server, &packet).unwrap();
    assert_eq!((n(&server, "SELECT COUNT(*) FROM body_metrics"), n(&server, "SELECT COUNT(*) FROM journal")), (1, 0));
    assert!(withheld(&server).unwrap().contains(&"journal"));
    server.execute("UPDATE _sync_link SET want_full = 0", []).unwrap();
    raw_choice(&server, "server", true, now, Some("full"));
    super::settle_consent(&server).unwrap();
    assert_eq!(n(&server, "SELECT want_full FROM _sync_link"), 1);
    apply(&server, &packet).unwrap();
    assert_eq!(n(&server, "SELECT COUNT(*) FROM journal"), 1);
}

/// Una scelta di cui non si riconosce l'app non vale come sì di nessuna delle due. Un no vale sempre.
#[test]
fn a_yes_from_an_unknown_app_counts_for_nobody() {
    let now = crate::privacy::VERSION;
    for server in [false, true] {
        let c = store::open(":memory:").unwrap();
        if server {
            c.execute("INSERT INTO settings (key, value) VALUES (?1, 'true')", [SERVER]).unwrap();
        }
        let on = |p: &str| crate::privacy::active(&c, p).unwrap();
        raw_choice(&c, "server", true, now, Some("inventata"));
        assert!(!on("server"), "nome sconosciuto");
        // Dalla 6 ogni app scrive il proprio nome: se manca, la riga è passata da una versione che non lo conosce.
        raw_choice(&c, "daily", true, now, None);
        assert!(!on("daily"), "nome mancante");
        raw_choice(&c, "copy", true, now, Some(crate::privacy::EDITION));
        assert!(on("copy"));
        raw_choice(&c, "copy", true, now, Some("inventata"));
        assert!(on("copy"), "non copre il sì che c'era");
        raw_choice(&c, "copy", false, now, Some("inventata"));
        assert!(!on("copy"), "un no vale ovunque");
    }
}

/// La 12 cambia due permessi di Salute dell'app completa: chi aveva scelto con la 11 ripete solo quelli.
#[test]
fn version_twelve_asks_again_only_the_two_health_permissions() {
    let c = store::open(":memory:").unwrap();
    let all = ["notice", "adult", "server", "journal", "daily", "copy", "ai_read", "ai_write", "mind_read", "mind_write", "ai_claude", "ai_chatgpt"];
    for p in all {
        raw_choice(&c, p, true, 11, Some(crate::privacy::EDITION));
    }
    let list = run(&c, "privacy.get", json!({}));
    let asked: Vec<_> = list["choices"].as_array().unwrap().iter().filter(|x| x["renew"] == true).map(|x| x["purpose"].as_str().unwrap()).collect();
    assert_eq!(asked, if cfg!(feature = "store") { vec![] } else { vec!["server", "ai_read"] });
    assert_eq!(list["choices"].as_array().unwrap().iter().filter(|x| x["granted"] == true).count(), all.len() - asked.len());
    for p in asked {
        consent(&c, p, true);
        assert!(crate::privacy::active(&c, p).unwrap(), "{p}");
    }
    if !cfg!(feature = "store") {
        let (it, en) = (run(&c, "privacy.get", json!({ "lang": "it" })), run(&c, "privacy.get", json!({ "lang": "en" })));
        assert!(!it["covers"].as_str().unwrap().contains("iario") && !en["covers"].as_str().unwrap().to_lowercase().contains("journal"));
        for (v, words) in [(&it, "farmaci e integratori, allergie"), (&en, "medications and supplements, allergies and medical history you wrote down")] {
            let with: Vec<_> = v["choices"].as_array().unwrap().iter().filter(|x| x["text"].as_str().unwrap().contains(words)).map(|x| x["purpose"].clone()).collect();
            assert_eq!(with, [json!("server"), json!("ai_read")], "{words}");
        }
    }
    for lang in ["it", "en"] {
        let text = run(&c, "privacy.get", json!({ "lang": lang })).to_string();
        assert!(!text.contains("Meta)") && !text.contains("Aggiornamenti.") && !text.contains("Updates."), "{lang}");
    }
}

/// Tutti passano alla 12 senza aver ancora risposto: Salute si ferma, il resto viaggia, e dopo il sì arriva ciò che è stato scritto
/// nel frattempo, da una parte e dall'altra. Nulla si cancella.
#[cfg(not(feature = "store"))]
#[test]
fn health_waits_for_the_new_yes_and_then_loses_nothing() {
    let t = Trio::new();
    let (phone, desk, server) = (&t.d[0].0, &t.d[1].0, &t.d[2].0);
    fill(phone);
    for p in ["notice", "server", "daily", "ai_claude", "ai_read"] {
        consent(phone, p, true);
    }
    consent(desk, "notice", true);
    consent(desk, "server", true);
    for _ in 0..3 { t.round(); }
    let journal = |c: &Connection| n(c, "SELECT COUNT(*) FROM journal");
    assert_eq!((journal(phone), journal(desk), journal(server)), (1, 1, 1), "premessa");
    assert!(crate::privacy::ai_allowed(server, "claude").unwrap().health_read, "premessa");
    for (c, ..) in &t.d {
        c.execute("UPDATE privacy_choices SET version = 11", []).unwrap();
    }
    run(phone, "health.journal.save", json!({ "text": "scritto sul telefono, inventato" }));
    run(desk, "health.journal.save", json!({ "text": "scritto sul Mac, inventato" }));
    let w = |c: &Connection| n(c, "SELECT COUNT(*) FROM foods WHERE name = 'Pane inventato'");
    run(phone, "nutrition.foods.save", json!({ "name": "Pane inventato", "kcal": 250, "protein": 8, "carbs": 50, "fat": 2 }));
    for _ in 0..3 { t.round(); }
    assert_eq!((journal(phone), journal(desk), journal(server)), (2, 2, 1), "Salute aspetta e nulla si cancella");
    assert_eq!((w(desk), w(server)), (1, 1), "pasti e allenamenti continuano");
    assert!(!crate::privacy::ai_allowed(server, "claude").unwrap().health_read);
    for p in ["server", "ai_read"] {
        consent(phone, p, true);
    }
    consent(desk, "server", true);
    for _ in 0..4 { t.round(); }
    assert_eq!((journal(phone), journal(desk), journal(server)), (3, 3, 3));
    assert!(crate::privacy::ai_allowed(server, "claude").unwrap().health_read);
}

/// I permessi in inglese: stesse voci dell'italiano, impronta del testo mostrato, e cambiare lingua non fa richiedere nulla.
#[test]
fn permissions_speak_the_language_of_the_app() {
    let c = store::open(":memory:").unwrap();
    let list = |lang: &str| run(&c, "privacy.get", json!({ "lang": lang }));
    let (it, en, none, other) = (list("it"), list("en"), run(&c, "privacy.get", json!({})), list("de"));
    assert_eq!((&it, &it), (&none, &other), "senza una lingua nota, l'italiano");
    let field = |v: &Value, k: &str| v["choices"].as_array().unwrap().iter().map(|x| x[k].as_str().unwrap().to_string()).collect::<Vec<_>>();
    assert_eq!(field(&it, "purpose"), field(&en, "purpose"));
    for k in ["title", "text"] {
        assert!(field(&it, k).iter().zip(field(&en, k)).all(|(a, b)| !b.is_empty() && *a != b), "{k}");
    }
    assert_ne!(it["covers"], en["covers"]);
    let row = |p: &str| c.query_row("SELECT text_hash, count(*) OVER () FROM privacy_choices WHERE purpose = ?1 ORDER BY id DESC", [p], |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?))).unwrap();
    run(&c, "privacy.set", json!({ "purpose": "notice", "granted": true, "lang": "en" }));
    run(&c, "privacy.set", json!({ "purpose": "daily", "granted": true, "lang": "en" }));
    let english = row("daily");
    // Con l'app in italiano il sì vale ancora: ridirlo non aggiunge una riga.
    let on = |v: &Value, p: &str| v["choices"].as_array().unwrap().iter().any(|x| x["purpose"] == p && x["granted"] == true && x["renew"] == false);
    assert!(on(&list("it"), "daily") && on(&list("en"), "daily"));
    run(&c, "privacy.set", json!({ "purpose": "daily", "granted": true, "lang": "it" }));
    assert_eq!(row("daily"), english);
    run(&c, "privacy.set", json!({ "purpose": "daily", "granted": false, "lang": "it" }));
    run(&c, "privacy.set", json!({ "purpose": "daily", "granted": true, "lang": "it" }));
    assert_ne!(row("daily").0, english.0, "l'impronta dice quale testo è stato letto");
}

fn think(c: &Connection, text: &str) {
    run(c, "mind.entries.save", json!({ "kind": "thought_dump", "body": text }));
}

/// Il Diario viaggia con il suo sì anche senza quello di Salute, e la revoca toglie dalla casella e dal server solo lui.
/// Vale nelle due app: chi usa quella pubblica non ha Salute.
#[test]
fn the_journal_travels_with_its_own_yes() {
    let t = Trio::new();
    let (phone, desk, server) = (&t.d[0].0, &t.d[1].0, &t.d[2].0);
    fill(phone);
    think(phone, "cedroinventato");
    t.round();
    assert!(!t.mailbox().contains("cedroinventato"), "senza un sì non parte");
    t.server_is_clean();
    consent(phone, "notice", true);
    consent(phone, "journal", true);
    t.sync(0);
    let sent = t.mailbox();
    assert!(sent.contains("cedroinventato") && !sent.contains(SECRET) && !sent.contains("body_metrics"));
    t.round();
    for c in [desk, server] {
        assert_eq!((n(c, "SELECT COUNT(*) FROM mind_entries"), n(c, "SELECT COUNT(*) FROM journal"), n(c, "SELECT COUNT(*) FROM body_metrics")), (1, 0, 0));
    }
    // Aggiunto il sì del corpo e poi tolto quello del Diario: il resto rimane.
    consent(phone, "server", true);
    t.round();
    assert_eq!(n(server, "SELECT COUNT(*) FROM body_metrics"), 1);
    consent(phone, "journal", false);
    t.round();
    t.round();
    assert!(!t.mailbox().contains("cedroinventato"));
    assert_eq!((n(server, "SELECT COUNT(*) FROM mind_entries"), n(server, "SELECT COUNT(*) FROM body_metrics")), (0, 1));
    assert_eq!((n(phone, "SELECT COUNT(*) FROM mind_entries"), n(desk, "SELECT COUNT(*) FROM mind_entries")), (1, 1), "sui dispositivi resta");
}

/// Il sì di prima nominava insieme Salute e Diario: per il Diario non si dà per acquisito. Un no di prima, invece, lo chiude ancora,
/// anche se arriva da un dispositivo non aggiornato dopo il sì nuovo.
#[test]
fn an_old_yes_never_opens_the_journal_and_an_old_no_closes_it() {
    let c = store::open(":memory:").unwrap();
    let on = |p: &str| crate::privacy::active(&c, p).unwrap();
    raw_choice(&c, "notice", true, crate::privacy::VERSION, Some(crate::privacy::EDITION));
    raw_choice(&c, "server", true, 9, Some(crate::privacy::EDITION));
    // Nell'app completa il sì a Salute si richiede dalla 12.
    assert_eq!((on("server"), on("journal")), (cfg!(feature = "store"), false));
    assert!(withheld(&c).unwrap().contains(&"mind_entries"));
    consent(&c, "journal", true);
    assert!(on("journal"));
    raw_choice(&c, "server", false, 9, Some(crate::privacy::EDITION));
    assert!(!on("server") && !on("journal"));
    // Un no detto con il testo nuovo riguarda solo Salute.
    consent(&c, "journal", true);
    consent(&c, "server", true);
    consent(&c, "server", false);
    assert!(!on("server") && on("journal"));
}

/// Senza un permesso lo stato dice che cosa resta fermo, e solo se c'è davvero qualcosa. Ridato il permesso, un dispositivo nuovo
/// non rivede ciò che era stato cancellato nel frattempo.
#[test]
fn what_a_missing_consent_holds_back_is_said_and_its_deletions_travel_later() {
    let t = Trio::without_consents();
    let (phone, desk) = (&t.d[0].0, &t.d[1].0);
    let held = |c: &Connection| run(c, "sync.status", json!({}))["link"]["held"].as_array().unwrap().iter().map(|h| (h["purpose"].as_str().unwrap().to_string(), h["revoked"] == true, h["renew"] == true)).collect::<Vec<_>>();
    assert!(held(desk).is_empty(), "un archivio vuoto non ha niente di fermo: {:?}", held(desk));
    run(desk, "nutrition.foods.save", json!({ "name": "Pera inventata", "kcal": 50 }));
    assert_eq!(held(desk), [("daily".to_string(), false, false)]);
    for p in ["notice", "daily"] {
        consent(desk, p, true);
        consent(phone, p, true);
    }
    assert!(held(desk).is_empty());
    t.sync(1);
    assert!(t.mailbox().contains("Pera inventata"));
    // Il testo cambia (o si passa all'altra app): il sì di prima non vale più e si deve dire.
    desk.execute("UPDATE privacy_choices SET version = 1 WHERE purpose = 'daily'", []).unwrap();
    assert_eq!(held(desk), [("daily".to_string(), false, true)]);
    t.sync(1);
    let id = n(desk, "SELECT id FROM foods WHERE name = 'Pera inventata'");
    run(desk, "nutrition.foods.delete", json!({ "id": id }));
    // Un altro permesso manda avanti il punto di invio mentre i pasti restano fermi.
    consent(desk, "server", true);
    run(desk, "training.body.save", json!({ "date": "2026-12-01", "kind": "weight", "value": 70, "unit": "kg" }));
    t.sync(1);
    assert_eq!(held(desk).len(), 1);
    consent(desk, "daily", true);
    t.sync(1);
    assert!(held(desk).is_empty());
    // Il telefono si collega adesso: riceve la voce vecchia e la sua cancellazione.
    t.sync(0);
    t.sync(0);
    assert_eq!(n(phone, "SELECT COUNT(*) FROM foods WHERE name = 'Pera inventata'"), 0);
    // Detto un no, si dice che è una scelta.
    run(desk, "nutrition.foods.save", json!({ "name": "Uva inventata", "kcal": 50 }));
    consent(desk, "daily", false);
    assert_eq!(held(desk), [("daily".to_string(), true, false)]);
}
