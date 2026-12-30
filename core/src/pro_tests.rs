//! Prove di M2. Solo clienti inventati.

use crate::{dispatch, store, Connection};
use serde_json::{json, Value};

fn conn() -> Connection {
    store::open(":memory:").unwrap()
}
fn run(c: &Connection, cmd: &str, a: Value) -> Value {
    dispatch(c, cmd, &a).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message))
}
fn err(c: &Connection, cmd: &str, a: Value) -> String {
    dispatch(c, cmd, &a).unwrap_err().code
}
fn client(c: &Connection) -> i64 {
    run(c, "pro.clients.save", json!({ "name": "Cliente di prova", "goal": "Prova inventata", "invented": true }))["id"].as_i64().unwrap()
}
fn plan(c: &Connection, cid: i64) -> i64 {
    run(c, "pro.plans.add", json!({ "client_id": cid, "kind": "training", "title": "Scheda", "body": "Lunedì: squat 4×8", "written_by": "Claude", "ref": "program:abc" }))["plan"]["id"].as_i64().unwrap()
}

#[test]
fn demo_gives_invented_clients_and_a_full_client_card() {
    let c = conn();
    assert_eq!(run(&c, "pro.demo.load", json!({}))["loaded"], true);
    assert_eq!(run(&c, "pro.demo.load", json!({}))["loaded"], false, "non si carica due volte");
    let list = run(&c, "pro.clients.list", json!({}));
    let list = list["clients"].as_array().unwrap();
    assert_eq!(list.len(), 3);
    assert!(list.iter().all(|x| x["invented"] == 1));
    let giulia = list.iter().find(|x| x["name"] == "Giulia Ferri").unwrap();
    assert_eq!(giulia["to_review"], 2);
    let card = run(&c, "pro.clients.get", json!({ "id": giulia["id"] }));
    assert_eq!(card["plans"].as_array().unwrap().len(), 2);
    assert_eq!(card["notes_private"], true);
    assert!(!card["agenda"].as_array().unwrap().is_empty());
    // «Da validare» in cima
    assert_eq!(run(&c, "pro.plans.list", json!({ "review": "unreviewed" }))["plans"].as_array().unwrap().len(), 2);
}

#[test]
fn acceptance_professional_approves_ai_plan_and_client_sees_seen_by() {
    // Archivio del professionista di prova
    let pro = conn();
    run(&pro, "pro.profile.set", json!({ "name": "Marta Esempio" }));
    let cid = client(&pro);
    let key = run(&pro, "pro.exchange.make_key", json!({}))["key"].as_str().unwrap().to_string();
    // Archivio del cliente di prova: l'IA ha scritto un piano, il cliente lo manda
    let cli = conn();
    let sent = run(&cli, "pro.exchange.pack_plans", json!({ "key": key, "from": "Cliente di prova", "plans": [
        { "ref": "program:abc", "kind": "training", "title": "Scheda", "body": "Lunedì: squat 4×8", "written_by": "Claude" }] }));
    let file = sent["file"].as_str().unwrap();
    // Il professionista lo importa: risulta «da validare», scritto da Claude
    assert_eq!(run(&pro, "pro.exchange.import_plans", json!({ "client_id": cid, "key": key, "file": file }))["added"], 1);
    assert_eq!(run(&pro, "pro.exchange.import_plans", json!({ "client_id": cid, "key": key, "file": file }))["skipped"], 1, "stesso ref: nessun doppione");
    let p = &run(&pro, "pro.plans.list", json!({ "review": "unreviewed" }))["plans"][0];
    assert_eq!((p["written_by"].as_str(), p["review"].as_str()), (Some("Claude"), Some("unreviewed")));
    // Lo approva
    let r = run(&pro, "pro.plans.review", json!({ "id": p["id"], "decision": "approve", "note": "Va bene.", "at": "2026-12-11T10:00:00" }));
    assert_eq!(r["plan"]["review"], "approved");
    assert_eq!(r["plan"]["seen_label"], "Visto da Marta Esempio il 11/12/2026");
    // Torna al cliente
    let back = run(&pro, "pro.exchange.pack_reviews", json!({ "client_id": cid, "key": key }));
    let got = run(&cli, "pro.exchange.import_reviews", json!({ "key": key, "file": back["file"] }));
    assert_eq!(got["saved"], 1);
    let v = run(&cli, "pro.validations.list", json!({}));
    assert_eq!(v["validations"][0]["seen_label"], "Visto da Marta Esempio il 11/12/2026");
    assert_eq!(v["validations"][0]["ref"], "program:abc");
    // Rimandare lo stesso file non duplica
    assert_eq!(run(&cli, "pro.exchange.import_reviews", json!({ "key": key, "file": back["file"] }))["skipped"], 1);
}

#[test]
fn review_needs_a_name_keeps_original_and_logs_every_decision() {
    let c = conn();
    let cid = client(&c);
    let id = plan(&c, cid);
    assert_eq!(err(&c, "pro.plans.review", json!({ "id": id, "decision": "approve" })), "no_profile");
    run(&c, "pro.profile.set", json!({ "name": "Marta Esempio" }));
    // correggere senza testo, o con lo stesso testo, non vale
    assert_eq!(err(&c, "pro.plans.review", json!({ "id": id, "decision": "correct" })), "invalid_argument");
    assert_eq!(err(&c, "pro.plans.review", json!({ "id": id, "decision": "correct", "body": "Lunedì: squat 4×8" })), "invalid_argument");
    assert_eq!(err(&c, "pro.plans.review", json!({ "id": id, "decision": "boh" })), "invalid_argument");
    let r = run(&c, "pro.plans.review", json!({ "id": id, "decision": "correct", "body": "Lunedì: squat 3×8", "at": "2026-12-11T09:00:00" }));
    assert_eq!((r["plan"]["body"].as_str(), r["plan"]["original_body"].as_str()), (Some("Lunedì: squat 3×8"), Some("Lunedì: squat 4×8")));
    // cambio idea: rifiuto; il testo originale dell'IA resta quello di partenza
    let r = run(&c, "pro.plans.review", json!({ "id": id, "decision": "reject", "at": "2026-12-12T09:00:00" }));
    assert_eq!(r["plan"]["review"], "rejected");
    assert_eq!(r["plan"]["original_body"], "Lunedì: squat 4×8");
    assert_eq!(r["reviews"].as_array().unwrap().len(), 2, "ogni decisione resta nel registro");
    // anteprima: non salva
    let before = run(&c, "pro.plans.get", json!({ "id": id }));
    let pv = run(&c, "pro.plans.review", json!({ "id": id, "decision": "approve", "preview": true }));
    assert_eq!(pv["preview"], true);
    assert_eq!(before, run(&c, "pro.plans.get", json!({ "id": id })));
}

#[test]
fn nothing_is_destroyed() {
    let c = conn();
    for cmd in ["pro.clients.delete", "pro.plans.delete", "pro.notes.delete", "pro.agenda.delete"] {
        assert_eq!(err(&c, cmd, json!({ "id": 1 })), "unknown_command", "{cmd}");
    }
    let cid = client(&c);
    // archiviare non cancella
    run(&c, "pro.clients.save", json!({ "id": cid, "name": "Cliente di prova", "status": "archived" }));
    assert_eq!(run(&c, "pro.clients.list", json!({ "status": "archived" }))["clients"].as_array().unwrap().len(), 1);
    // una nota modificata lascia la versione vecchia nell'archivio
    let n = run(&c, "pro.notes.save", json!({ "client_id": cid, "text": "prima" }))["id"].as_i64().unwrap();
    run(&c, "pro.notes.save", json!({ "client_id": cid, "id": n, "text": "dopo" }));
    let shown = run(&c, "pro.notes.list", json!({ "client_id": cid }));
    assert_eq!(shown["notes"].as_array().unwrap().len(), 1);
    assert_eq!(shown["notes"][0]["text"], "dopo");
    let kept: i64 = c.query_row("SELECT COUNT(*) FROM pro_notes", [], |r| r.get(0)).unwrap();
    assert_eq!(kept, 2);
    // annullare un appuntamento lo segna, non lo toglie
    let g = run(&c, "pro.agenda.save", json!({ "client_id": cid, "title": "Incontro", "starts_at": "2026-12-20T10:00" }))["id"].as_i64().unwrap();
    run(&c, "pro.agenda.set_status", json!({ "id": g, "status": "cancelled" }));
    assert_eq!(run(&c, "pro.agenda.list", json!({ "status": "cancelled" }))["agenda"].as_array().unwrap().len(), 1);
    // date e durate non valide: nessuna scrittura
    assert_eq!(err(&c, "pro.agenda.save", json!({ "title": "x", "starts_at": "ieri" })), "invalid_argument");
    assert_eq!(err(&c, "pro.agenda.save", json!({ "title": "x", "starts_at": "2026-12-20T10:00", "minutes": 0 })), "invalid_argument");
    assert_eq!(err(&c, "pro.plans.add", json!({ "client_id": 999, "kind": "training", "title": "t", "body": "b", "written_by": "x" })), "not_found");
}

#[test]
fn professional_tables_never_enter_personal_sync_export_or_csv() {
    let a = conn();
    run(&a, "pro.demo.load", json!({}));
    run(&a, "settings.set", json!({ "key": "units.weight", "value": "kg" }));
    // 1) nessun gid né trigger: la tabella non è nella sincronizzazione
    for t in super::LOCAL_ONLY {
        let cols: Vec<String> = a.prepare(&format!("PRAGMA table_info({t})")).unwrap().query_map([], |r| r.get::<_, String>(1)).unwrap().map(|x| x.unwrap()).collect();
        assert!(!cols.contains(&"gid".to_string()), "{t} ha un gid");
        let trig: i64 = a.query_row("SELECT COUNT(*) FROM sqlite_master WHERE type='trigger' AND tbl_name=?1", [t], |r| r.get(0)).unwrap();
        assert_eq!(trig, 0, "{t} ha trigger di sincronizzazione");
    }
    // 2) un pacchetto completo non contiene nulla dei clienti e un altro archivio non li riceve
    let packet = run(&a, "sync.export_since", json!({ "since": 0 }));
    let text = packet.to_string();
    for needle in ["Giulia Ferri", "Marco Bellini", "pro_clients", "pro_notes", "pro_plans", "pro_agenda", "Marta Esempio", "Scheda a tre giorni"] {
        assert!(!text.contains(needle), "il pacchetto contiene {needle}");
    }
    let b = conn();
    run(&b, "sync.apply", json!({ "packet": packet }));
    assert_eq!(b.query_row("SELECT COUNT(*) FROM pro_clients", [], |r| r.get::<_, i64>(0)).unwrap(), 0);
    assert_eq!(run(&b, "settings.get", json!({ "key": "units.weight" }))["value"], "kg", "il resto invece viaggia");
    // 3) l'impronta e l'esportazione intera non le vedono; l'importazione non le cancella
    let dump = run(&a, "system.export_all", json!({}));
    for t in super::LOCAL_ONLY {
        assert!(dump["tables"].get(*t).is_none(), "export_all contiene {t}");
    }
    run(&a, "system.import_all", dump);
    assert_eq!(run(&a, "pro.clients.list", json!({}))["clients"].as_array().unwrap().len(), 3);
    // 4) niente CSV
    assert_eq!(err(&a, "settings.export.csv", json!({ "table": "pro_notes" })), "not_found");
    // 5) «Azzera tutto» invece li toglie davvero
    run(&a, "system.reset_all", json!({}));
    assert_eq!(run(&a, "pro.clients.list", json!({}))["clients"].as_array().unwrap().len(), 0);
}

#[test]
fn plan_validations_belong_to_the_person_and_do_sync() {
    // Le decisioni ricevute sono dati del cliente: viaggiano fra i suoi dispositivi, a differenza dei dati da professionista.
    let a = conn();
    let b = conn();
    let key = run(&a, "pro.exchange.make_key", json!({}))["key"].as_str().unwrap().to_string();
    let pro = conn();
    run(&pro, "pro.profile.set", json!({ "name": "Marta Esempio" }));
    let cid = client(&pro);
    let id = plan(&pro, cid);
    run(&pro, "pro.plans.review", json!({ "id": id, "decision": "approve", "at": "2026-12-11T10:00:00" }));
    let file = run(&pro, "pro.exchange.pack_reviews", json!({ "client_id": cid, "key": key }))["file"].clone();
    run(&a, "pro.exchange.import_reviews", json!({ "key": key, "file": file }));
    run(&b, "sync.apply", json!({ "packet": run(&a, "sync.export_since", json!({ "since": 0 })) }));
    assert_eq!(run(&b, "pro.validations.list", json!({}))["validations"][0]["seen_label"], "Visto da Marta Esempio il 11/12/2026");
}

#[test]
fn private_notes_and_agenda_never_enter_the_client_file() {
    let c = conn();
    run(&c, "pro.profile.set", json!({ "name": "Marta Esempio" }));
    let cid = client(&c);
    let other = run(&c, "pro.clients.save", json!({ "name": "Altro Cliente Inventato" }))["id"].as_i64().unwrap();
    let id = plan(&c, cid);
    run(&c, "pro.notes.save", json!({ "client_id": cid, "text": "NOTA-PRIVATA-SEGRETA" }));
    run(&c, "pro.agenda.save", json!({ "client_id": cid, "title": "Incontro", "starts_at": "2026-12-20T10:00", "note": "AGENDA-PRIVATA" }));
    run(&c, "pro.plans.review", json!({ "id": id, "decision": "approve", "note": "Messaggio per il cliente", "at": "2026-12-11T10:00:00" }));
    let key = run(&c, "pro.exchange.make_key", json!({}))["key"].as_str().unwrap().to_string();
    let out = run(&c, "pro.exchange.pack_reviews", json!({ "client_id": cid, "key": key }));
    let file = out["file"].as_str().unwrap();
    // il file non contiene nulla in chiaro...
    for needle in ["NOTA-PRIVATA", "Altro Cliente", "Cliente di prova", "Messaggio"] {
        assert!(!file.contains(needle));
    }
    // ...e aperto con la chiave contiene solo i campi previsti
    let payload = super::super::pro_exchange::open_for_test(&key, "wcpro/1/reviews", file);
    let text = payload.to_string();
    for needle in ["NOTA-PRIVATA", "AGENDA-PRIVATA", "Altro Cliente", "Cliente di prova", "pro_notes"] {
        assert!(!text.contains(needle), "il pacchetto contiene {needle}");
    }
    let fields: Vec<&str> = payload["reviews"][0].as_object().unwrap().keys().map(|k| k.as_str()).collect();
    let mut want = vec!["body", "kind", "note", "outcome", "ref", "reviewed_at", "reviewed_by", "title"];
    let mut got = fields.clone();
    got.sort();
    want.sort();
    assert_eq!(got, want);
    // anche l'anteprima mostra gli stessi campi e non cifra nulla
    let pv = run(&c, "pro.exchange.pack_reviews", json!({ "client_id": cid, "key": key, "preview": true }));
    assert!(pv["file"].is_null() && pv["count"] == 1);
    let _ = other;
}

#[test]
fn exchange_file_is_sealed_with_a_key_that_is_not_in_it() {
    let c = conn();
    let k1 = run(&c, "pro.exchange.make_key", json!({}));
    let k2 = run(&c, "pro.exchange.make_key", json!({}));
    let (key, other) = (k1["key"].as_str().unwrap(), k2["key"].as_str().unwrap());
    let plans = json!([{ "ref": "r", "kind": "other", "title": "t", "body": "TESTO-DEL-PIANO", "written_by": "Claude" }]);
    let f = run(&c, "pro.exchange.pack_plans", json!({ "key": key, "plans": plans }))["file"].as_str().unwrap().to_string();
    assert!(f.starts_with("WCPRO1.") && !f.contains(key) && !f.contains("TESTO-DEL-PIANO"));
    assert_eq!(run(&c, "pro.exchange.peek", json!({ "file": f }))["key_id"], k1["key_id"]);
    let cid = client(&c);
    // chiave sbagliata, file alterato, direzione sbagliata, file che non è nostro
    assert_eq!(err(&c, "pro.exchange.import_plans", json!({ "client_id": cid, "key": other, "file": f })), "wrong_key");
    let mut bytes = f.clone().into_bytes();
    let n = bytes.len() - 5;
    bytes[n] = if bytes[n] == b'A' { b'B' } else { b'A' };
    assert_eq!(err(&c, "pro.exchange.import_plans", json!({ "client_id": cid, "key": key, "file": String::from_utf8(bytes).unwrap() })), "auth_failed");
    assert_eq!(err(&c, "pro.exchange.import_reviews", json!({ "key": key, "file": f })), "auth_failed");
    assert_eq!(err(&c, "pro.exchange.import_plans", json!({ "client_id": cid, "key": key, "file": "ciao" })), "bad_file");
    assert_eq!(err(&c, "pro.exchange.import_plans", json!({ "client_id": cid, "key": "non-una-chiave", "file": f })), "invalid_key");
    // niente da inviare se nulla è validato
    assert_eq!(err(&c, "pro.exchange.pack_reviews", json!({ "client_id": cid, "key": key })), "nothing_to_send");
    // la chiave non finisce nell'archivio
    let dump: String = c.prepare("SELECT group_concat(summary) FROM pro_exchange_log").unwrap().query_row([], |r| r.get::<_, Option<String>>(0)).unwrap().unwrap_or_default();
    assert!(!dump.contains(key));
}

#[test]
fn no_text_interprets_values() {
    // I piani sono testo di una persona o della sua IA: il nucleo non aggiunge giudizi. Le uniche etichette sono queste.
    for r in ["unreviewed", "approved", "corrected", "rejected"] {
        let l = super::outcome_label(r).to_lowercase();
        for w in ["normale", "alto", "basso", "rischio", "salute", "sano", "grave", "diagnosi"] {
            assert!(!l.contains(w), "{l}");
        }
    }
}
