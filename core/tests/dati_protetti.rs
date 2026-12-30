//! Misure di protezione dei dati nel nucleo.
//! Solo dati inventati, su archivi temporanei.

use serde_json::{json, Value};
use wellcraft_core::{dispatch, store};

const MARKER: &str = "SEGNO-INVENTATO-7f3a91";

fn run(c: &rusqlite::Connection, cmd: &str, args: Value) -> Value {
    dispatch(c, cmd, &args).unwrap_or_else(|e| panic!("{cmd}: {}", e.message))
}

/// Il testo si trova ancora, in chiaro, in uno dei file dell'archivio (dati, WAL)?
fn on_disk(dir: &std::path::Path) -> bool {
    std::fs::read_dir(dir).unwrap().any(|f| {
        let bytes = std::fs::read(f.unwrap().path()).unwrap();
        bytes.windows(MARKER.len()).any(|w| w == MARKER.as_bytes())
    })
}

#[test]
fn reset_all_leaves_nothing_readable_in_the_files() {
    let dir = tempfile::tempdir().unwrap();
    let c = store::open(dir.path().join("prova.sqlite").to_str().unwrap()).unwrap();
    for i in 0..200 {
        run(&c, "health.journal.save", json!({ "text": format!("{MARKER} {i}") }));
    }
    assert!(on_disk(dir.path()), "il segno deve esserci prima di cancellare");
    run(&c, "system.reset_all", json!({}));
    assert!(!on_disk(dir.path()), "dopo «Cancella tutto» il testo si legge ancora nei file");
}

#[test]
fn a_single_deletion_overwrites_the_freed_space() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("prova.sqlite");
    let c = store::open(path.to_str().unwrap()).unwrap();
    let id = run(&c, "health.journal.save", json!({ "text": MARKER }))["id"].clone();
    run(&c, "health.journal.delete", json!({ "id": id }));
    // Chiudendo, SQLite riversa il WAL nel file e lo toglie.
    drop(c);
    assert!(!on_disk(dir.path()), "la voce cancellata si legge ancora nel file");
}

#[test]
fn import_refuses_columns_that_do_not_exist() {
    let dir = tempfile::tempdir().unwrap();
    let c = store::open(dir.path().join("prova.sqlite").to_str().unwrap()).unwrap();
    run(&c, "health.journal.save", json!({ "text": "resta" }));
    let mut dump = run(&c, "system.export_all", json!({}));
    // Un nome di colonna finisce nel testo SQL: un file costruito ad arte non deve poterci scrivere dentro.
    let first = dump["tables"].as_object_mut().unwrap().values_mut().find(|v| v.as_array().is_some_and(|l| !l.is_empty())).unwrap();
    first[0].as_object_mut().unwrap().insert("id) VALUES (1); --".into(), json!(1));
    let e = dispatch(&c, "system.import_all", &dump).unwrap_err();
    assert_eq!(e.code, "invalid_file");
    let kept = run(&c, "health.journal.list", json!({}));
    assert!(kept.to_string().contains("resta"), "un file rifiutato non deve toccare i dati");
}

#[test]
fn export_and_import_still_round_trip() {
    let dir = tempfile::tempdir().unwrap();
    let c = store::open(dir.path().join("prova.sqlite").to_str().unwrap()).unwrap();
    run(&c, "system.load_demo", json!({}));
    let dump = run(&c, "system.export_all", json!({}));
    run(&c, "system.import_all", dump.clone());
    assert_eq!(dump["tables"]["documents"], run(&c, "system.export_all", json!({}))["tables"]["documents"]);
}

#[test]
fn export_carries_the_proof_of_consents_but_import_never_grants_them() {
    let dir = tempfile::tempdir().unwrap();
    let c = store::open(dir.path().join("a.sqlite").to_str().unwrap()).unwrap();
    for p in ["notice", "server"] {
        run(&c, "privacy.set", json!({ "purpose": p, "granted": true }));
    }
    run(&c, "privacy.set", json!({ "purpose": "server", "granted": false }));
    let dump = run(&c, "system.export_all", json!({}));
    let proof = dump["consents_proof"].as_array().unwrap();
    assert_eq!(proof.len(), 3);
    assert_eq!((&proof[1]["purpose"], &proof[1]["granted"], &proof[2]["granted"]), (&json!("server"), &json!(1), &json!(0)));
    assert_eq!(proof[0]["text_hash"].as_str().unwrap().len(), 64);
    let other = store::open(dir.path().join("b.sqlite").to_str().unwrap()).unwrap();
    run(&other, "system.import_all", dump);
    assert!(run(&other, "privacy.get", json!({}))["history"].as_array().unwrap().is_empty());
}

#[test]
fn every_ai_needs_its_own_consent_and_a_revoke_stops_only_that_one() {
    use wellcraft_core::privacy::{ai_allowed, Allowed};
    let c = store::open(":memory:").unwrap();
    let give = |p: &str, on: bool| run(&c, "privacy.set", json!({ "purpose": p, "granted": on }));
    let no = Allowed::default();
    for p in ["claude", "chatgpt"] {
        assert_eq!(ai_allowed(&c, p).unwrap(), no, "{p}: spento all'inizio");
    }
    assert_eq!(dispatch(&c, "privacy.set", &json!({ "purpose": "ai_claude", "granted": true })).unwrap_err().code, "notice_first");
    give("adult", true); // una dichiarazione: non richiede l'informativa e non si toglie
    assert!(dispatch(&c, "privacy.set", &json!({ "purpose": "adult", "granted": false })).is_err());
    for p in ["notice", "ai_claude", "ai_read"] {
        give(p, true);
    }
    assert_eq!(ai_allowed(&c, "claude").unwrap(), Allowed { read: true, write: true, health_read: true, health_write: false });
    // Nessun altro passa: né un fornitore senza consenso, né uno inventato, né il nome di uno scopo.
    for p in ["chatgpt", "muse", "read", "", "CLAUDE"] {
        assert_eq!(ai_allowed(&c, p).unwrap(), no, "{p}");
    }
    give("ai_chatgpt", true);
    give("ai_claude", false);
    assert_eq!(ai_allowed(&c, "claude").unwrap(), no);
    assert!(ai_allowed(&c, "chatgpt").unwrap().read);
    give("ai_read", false);
    assert!(!ai_allowed(&c, "chatgpt").unwrap().health_read);
}

/// Un testo cambiato richiede di nuovo il suo consenso, e non gli altri: b4962e1 ha registrato la versione 2.
#[test]
fn only_the_changed_text_is_asked_again() {
    let c = store::open(":memory:").unwrap();
    for p in ["notice", "adult", "server", "ai_read", "ai_write"] {
        run(&c, "privacy.set", json!({ "purpose": p, "granted": true }));
    }
    c.execute("UPDATE privacy_choices SET version = 2", []).unwrap();
    let renew = |c: &_| run(c, "privacy.get", json!({}))["choices"].as_array().unwrap().iter().filter(|x| x["renew"] == true).map(|x| x["purpose"].as_str().unwrap().to_string()).collect::<Vec<_>>();
    // La 4 (app ridotta) e la 5 (app completa) hanno cambiato i testi delle IA; la 6 da dove passano i dati, informativa compresa.
    let (changed, same): (&[&str], &[&str]) = (&["notice", "server", "ai_read", "ai_write"], &["adult"]);
    assert_eq!(renew(&c), changed);
    for p in same {
        assert!(wellcraft_core::privacy::active(&c, p).unwrap(), "{p}");
    }
    for p in changed {
        assert!(!wellcraft_core::privacy::active(&c, p).unwrap(), "{p}");
        run(&c, "privacy.set", json!({ "purpose": p, "granted": true }));
    }
    assert!(changed.iter().all(|p| wellcraft_core::privacy::active(&c, p).unwrap()) && renew(&c).is_empty());
}

/// L'esenzione di `--owner` copre il consenso mai chiesto, non un no detto.
#[test]
fn an_explicit_no_stops_that_ai_even_for_the_owner() {
    use wellcraft_core::privacy::ai_refused;
    let c = store::open(":memory:").unwrap();
    let give = |p: &str, on: bool| run(&c, "privacy.set", json!({ "purpose": p, "granted": on }));
    for p in ["claude", "chatgpt", "muse"] {
        assert!(!ai_refused(&c, p).unwrap(), "{p}: mai chiesto");
    }
    for p in ["notice", "ai_claude"] {
        give(p, true);
    }
    give("ai_claude", false);
    assert_eq!(["claude", "chatgpt", "muse"].map(|p| ai_refused(&c, p).unwrap()), [true, false, false]);
    give("ai_claude", true);
    c.execute("UPDATE privacy_choices SET version = 0", []).unwrap(); // dato su un testo che nel frattempo è cambiato
    assert!(!ai_refused(&c, "claude").unwrap());
    run(&c, "privacy.disconnect_all", json!({}));
    assert!(ai_refused(&c, "claude").unwrap());
}

/// «Scollega tutto» toglie anche il consenso alla copia, così il telefono la cancella dal server.
#[test]
fn disconnecting_everything_also_withdraws_the_copy() {
    let c = store::open(":memory:").unwrap();
    for p in ["notice", "copy"] {
        run(&c, "privacy.set", json!({ "purpose": p, "granted": true }));
    }
    assert!(wellcraft_core::privacy::active(&c, "copy").unwrap());
    run(&c, "privacy.disconnect_all", json!({}));
    assert!(!wellcraft_core::privacy::active(&c, "copy").unwrap());
}

#[test]
fn the_first_run_screens_find_their_consents() {
    let c = store::open(":memory:").unwrap();
    let got = run(&c, "privacy.get", json!({}));
    let of = |g: &str| got["choices"].as_array().unwrap().iter().filter(|x| x["group"] == g).map(|x| x["purpose"].as_str().unwrap().to_string()).collect::<Vec<_>>();
    // Il Diario ha il suo consenso: fra i dispositivi sono quattro.
    let mut devices = of("devices");
    devices.sort();
    assert_eq!(devices, ["copy", "daily", "journal", "server"]);
    // E la tua IA legge e scrive il Diario con due sì a parte.
    let mut ai = of("ai");
    ai.sort();
    assert_eq!(ai, ["ai_chatgpt", "ai_claude", "ai_read", "ai_write", "mind_read", "mind_write"]);
    assert!(got["choices"].as_array().unwrap().iter().all(|x| x["granted"] == false && !x["text"].as_str().unwrap().is_empty()));
}
