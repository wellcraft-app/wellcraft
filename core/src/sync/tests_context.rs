//! Note di contesto fra dispositivi: i casi limite, con tre dispositivi
//! e i due ordini di consegna, più una prova a permutazioni. Solo dati inventati.

use super::*;
use crate::{dispatch, store};

fn dev() -> Connection {
    store::open(":memory:").unwrap()
}

fn run(c: &Connection, cmd: &str, args: Value) -> Value {
    dispatch(c, cmd, &args).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message))
}

fn exec(c: &Connection, sql: &str) {
    c.execute_batch(sql).unwrap();
}

fn one(c: &Connection, sql: &str) -> i64 {
    c.query_row(sql, [], |r| r.get(0)).unwrap()
}

/// Sposta in avanti l'orologio: la prossima scrittura di questo dispositivo vince. Pochi millisecondi, lontano dal limite di deriva.
fn later(c: &Connection, ms: i64) {
    exec(c, &format!("UPDATE _sync_clock SET ms = MAX(ms, {}) + {ms}", now_sql!()));
}

fn export(c: &Connection) -> Value {
    run(c, "sync.export_since", json!({ "since": 0 }))
}

fn give(from: &Connection, to: &Connection) -> Value {
    run(to, "sync.apply", json!({ "packet": export(from) }))
}

/// Tutti con tutti, più giri: alla fine ognuno ha visto tutto.
fn mesh(devs: &[&Connection]) {
    for _ in 0..3 {
        for (i, x) in devs.iter().enumerate() {
            for (j, y) in devs.iter().enumerate() {
                if i != j {
                    give(x, y);
                }
            }
        }
    }
}

/// I due ordini di consegna fra tre dispositivi, prima del giro completo.
const ORDERS: [[(usize, usize); 6]; 2] = [[(0, 1), (1, 2), (2, 0), (1, 0), (0, 2), (2, 1)], [(2, 1), (0, 2), (1, 0), (2, 0), (1, 2), (0, 1)]];

fn deliver(devs: &[&Connection; 3], order: &[(usize, usize); 6]) {
    for (i, j) in order {
        give(devs[*i], devs[*j]);
    }
    mesh(devs);
}

fn converged(devs: &[&Connection]) {
    let first = run(devs[0], "sync.digest", json!({ "full": true }));
    for d in &devs[1..] {
        let other = run(d, "sync.digest", json!({ "full": true }));
        assert_eq!(first["content"], other["content"], "contenuti diversi");
        assert_eq!(first["digest"], other["digest"]);
    }
}

/// Il testo non sta in nessuna colonna di nessuna tabella dell'archivio, tabelle di servizio comprese.
fn nowhere(c: &Connection, needle: &str) {
    let tables = crate::store::rows(c, "SELECT name FROM sqlite_master WHERE type = 'table'", []).unwrap();
    for t in tables {
        let t = t["name"].as_str().unwrap();
        for r in crate::store::rows(c, &format!("SELECT * FROM \"{t}\""), []).unwrap() {
            assert!(!r.to_string().contains(needle), "«{needle}» è ancora in {t}: {r}");
        }
    }
}

fn confirmed_note(c: &Connection, title: &str) -> Value {
    let id = run(c, "context.propose", json!({ "area": "nutrition", "kind": "preference", "title": title, "body": "corpo inventato", "preview": false }))["note"]["id"].clone();
    run(c, "context.confirm", json!({ "id": id, "version": 1, "explicit": true }));
    id
}

fn entries(c: &Connection, id: &Value) -> Vec<Value> {
    run(c, "context.list", json!({}))["notes"].as_array().unwrap().iter().filter(|n| n["id"] == *id).cloned().collect()
}

fn proposed_in_summary(c: &Connection) -> i64 {
    (crate::context::AREA.summary)(c, "2026-12-19").unwrap()["proposed"].as_i64().unwrap()
}

/// Elenco, scheda, proposte, riepilogo e resolve dicono la stessa cosa di ogni nota.
fn coherent(c: &Connection) {
    let list = run(c, "context.list", json!({}))["notes"].as_array().unwrap().clone();
    let resolved: Vec<Value> = run(c, "context.resolve", json!({ "date": "2026-12-19" }))["receipt"].as_array().unwrap().iter().map(|r| r["id"].clone()).collect();
    let mut ids: Vec<Value> = list.iter().map(|n| n["id"].clone()).collect();
    ids.dedup();
    for id in &ids {
        let mine: Vec<&Value> = list.iter().filter(|n| n["id"] == *id).collect();
        let main: Vec<&&Value> = mine.iter().filter(|n| n["status"] != "proposed").collect();
        let props: Vec<&&Value> = mine.iter().filter(|n| n["status"] == "proposed").collect();
        assert!(main.len() <= 1 && props.len() <= 1, "più voci per la stessa nota: {mine:?}");
        let g = run(c, "context.get", json!({ "id": id }));
        let head = main.first().map(|n| (**n).clone()).or_else(|| props.first().map(|n| (**n).clone())).unwrap();
        assert_eq!((&g["note"]["version"], &g["note"]["title"], &g["note"]["status"]), (&head["version"], &head["title"], &head["status"]), "scheda ed elenco diversi");
        match props.first() {
            Some(p) if !main.is_empty() => assert_eq!(g["pending"]["version"], p["version"], "proposta mostrata diversa"),
            _ => assert!(g["pending"].is_null() || main.is_empty(), "proposta in scheda ma non in elenco: {g}"),
        }
        let active = main.first().is_some_and(|n| n["status"] == "confirmed");
        assert!(active || !resolved.contains(id), "resolve usa una nota che l'elenco non dà per confermata: {mine:?}");
        if main.first().is_some_and(|n| n["status"] == "forgotten") {
            assert!(props.is_empty() && g["pending"].is_null(), "una nota dimenticata non ha proposte da decidere");
        }
    }
    let shown = list.iter().filter(|n| n["status"] == "proposed" && n["area"] != "health").count() as i64;
    assert_eq!(proposed_in_summary(c), shown, "il riepilogo conta proposte che l'elenco non mostra: {list:?}");
}

// ---------- F1 ----------

/// «Elimina per sempre» vale per la nota: una versione fatta altrove senza saperlo non la riporta, in nessun ordine.
#[test]
fn forgetting_for_good_beats_a_version_made_elsewhere() {
    for order in &ORDERS {
        for variant in ["update", "propose"] {
            let (a, b, c) = (dev(), dev(), dev());
            let id = confirmed_note(&a, "Segreto inventato uno");
            mesh(&[&a, &b, &c]);
            later(&b, 5);
            if variant == "update" {
                run(&b, "context.update", json!({ "id": id, "title": "Segreto inventato due", "preview": false, "explicit": true }));
            } else {
                run(&b, "context.propose", json!({ "id": id, "title": "Segreto inventato due", "preview": false }));
            }
            give(&b, &c);
            later(&a, 1);
            run(&a, "context.forget", json!({ "id": id, "hard": true, "explicit": true, "preview": false }));
            deliver(&[&a, &b, &c], order);
            for d in [&a, &b, &c] {
                nowhere(d, "Segreto inventato");
                nowhere(d, "corpo inventato");
                assert!(dispatch(d, "context.get", &json!({ "id": id })).is_err());
                coherent(d);
            }
            converged(&[&a, &b, &c]);
        }
    }
}

// ---------- F2 ----------

/// Copie nei conflitti di una nota eliminata per sempre: spariscono ovunque, non rientrano con un pacchetto vecchio e non si ripristinano.
#[test]
fn a_copy_kept_among_conflicts_does_not_bring_an_erased_note_back() {
    for order in &ORDERS {
        let (a, b, c) = (dev(), dev(), dev());
        let id = confirmed_note(&a, "Bozza inventata");
        mesh(&[&a, &b, &c]);
        run(&a, "context.propose", json!({ "id": id, "title": "Copia inventata da A", "preview": false }));
        later(&b, 5);
        run(&b, "context.propose", json!({ "id": id, "title": "Copia inventata da B", "preview": false }));
        give(&b, &c);
        give(&a, &c);
        assert!(run(&c, "sync.conflicts.list", json!({})).to_string().contains("Copia inventata"), "premessa: c ha una copia nei conflitti");
        let stale = export(&c);
        later(&a, 1);
        run(&a, "context.forget", json!({ "id": id, "hard": true, "explicit": true, "preview": false }));
        deliver(&[&a, &b, &c], order);
        // Un pacchetto di prima della cancellazione, consegnato di nuovo: né righe né copie rientrano.
        for d in [&a, &b] {
            run(d, "sync.apply", json!({ "packet": stale }));
        }
        mesh(&[&a, &b, &c]);
        for d in [&a, &b, &c] {
            for t in ["Bozza inventata", "Copia inventata"] {
                nowhere(d, t);
            }
        }
        converged(&[&a, &b, &c]);
        // Una copia messa a mano fra i conflitti non si ripristina.
        let row = json!({ "note_key": id, "version": 9, "title": "Resto inventato" }).to_string();
        a.execute(
            "INSERT INTO _sync_conflicts (ckey, tbl, gid, kind, detected_at, loser_op, loser_hlc, loser_origin, loser_row) VALUES ('k', 'context_notes', ?1, 'concurrent', '', 'put', '1', 'x', ?2)",
            (format!("context_notes|{}|9", id.as_str().unwrap()), row),
        )
        .unwrap();
        let cid = one(&a, "SELECT id FROM _sync_conflicts WHERE ckey = 'k'");
        assert!(dispatch(&a, "sync.conflicts.restore", &json!({ "id": cid })).is_err());
        assert_eq!(one(&a, "SELECT COUNT(*) FROM context_notes"), 0);
    }
}

/// Una cancellazione che arriva da altrove non salva la riga intera di una nota fra i conflitti.
#[test]
fn a_removal_from_elsewhere_keeps_no_copy_of_a_note() {
    // Cancellazione più recente e più vecchia della modifica: con `REMOVAL_WINS` vince in entrambi i casi.
    for shift in [1000i64, -1000] {
        let (a, b) = (dev(), dev());
        let id = confirmed_note(&a, "Riga inventata");
        give(&a, &b);
        later(&b, 5);
        run(&b, "context.propose", json!({ "id": id, "title": "Modifica inventata", "preview": false }));
        let (gid, hlc): (String, String) = b.query_row("SELECT gid, hlc FROM context_notes WHERE version = 2", [], |r| Ok((r.get(0)?, r.get(1)?))).unwrap();
        let (ms, _) = parse_hlc(&hlc).unwrap();
        let packet = json!({ "format": "wellcraft-sync", "version": 1, "device": "dispositivo-inventato", "created_at": "", "since": 0, "cursor": 1,
            "encryption": { "alg": "none" },
            "content": { "changes": [{ "tbl": "context_notes", "gid": gid, "op": "del", "hlc": format!("{:015}.{:010}.dispositivo-inventato", (ms + shift) as u64, 0), "origin": "dispositivo-inventato" }],
                "seen": {}, "conflicts": [] } });
        run(&b, "sync.apply", json!({ "packet": packet }));
        assert!(!run(&b, "sync.conflicts.list", json!({ "all": true })).to_string().contains("Modifica inventata"), "spostamento {shift}");
        assert_eq!(one(&b, "SELECT COUNT(*) FROM _sync_conflicts WHERE loser_row LIKE '%Modifica inventata%'"), 0, "spostamento {shift}");
    }
}

// ---------- F3 ----------

/// Dimenticare su un dispositivo mentre un altro, senza saperlo, cambia la nota: tutti mostrano la stessa nota,
/// la scheda «Dimenticate» mostra la confermata e il ripristino riporta proprio quella.
#[test]
fn forgetting_here_and_changing_there_agree_everywhere() {
    for order in &ORDERS {
        for variant in ["update", "propose"] {
            let (a, b, c) = (dev(), dev(), dev());
            let id = confirmed_note(&a, "Prima inventata");
            mesh(&[&a, &b, &c]);
            run(&a, "context.forget", json!({ "id": id, "preview": false, "explicit": true }));
            later(&b, 5);
            if variant == "update" {
                run(&b, "context.update", json!({ "id": id, "title": "Seconda inventata", "preview": false, "explicit": true }));
            } else {
                run(&b, "context.propose", json!({ "id": id, "title": "Proposta inventata", "preview": false }));
            }
            deliver(&[&a, &b, &c], order);
            converged(&[&a, &b, &c]);
            for d in [&a, &b, &c] {
                coherent(d);
                let e = entries(d, &id);
                if variant == "propose" {
                    // Una proposta non tocca lo stato della nota: resta dimenticata, con il testo confermato.
                    assert_eq!((e.len(), &e[0]["status"], &e[0]["title"]), (1, &json!("forgotten"), &json!("Prima inventata")), "{e:?}");
                    assert_eq!(proposed_in_summary(d), 0);
                } else {
                    // Due scritture dello stato della nota: vince la più recente, l'altra resta fra i conflitti.
                    assert_eq!((e.len(), &e[0]["status"], &e[0]["title"]), (1, &json!("confirmed"), &json!("Seconda inventata")), "{e:?}");
                    assert!(run(d, "sync.conflicts.list", json!({})).as_array().unwrap().iter().any(|x| x["tbl"] == "context_note_heads"));
                }
            }
            if variant == "propose" {
                let shown = entries(&c, &id)[0]["title"].clone();
                run(&c, "context.restore", json!({ "id": id, "explicit": true }));
                assert_eq!(run(&c, "context.get", json!({ "id": id }))["note"]["title"], shown, "il ripristino riporta ciò che la scheda mostrava");
                assert_eq!(run(&c, "context.get", json!({ "id": id }))["pending"]["title"], "Proposta inventata", "e la proposta torna da decidere");
                coherent(&c);
            }
        }
    }
}

// ---------- F5 e F6 ----------

/// Proposte rimaste da altri dispositivi: una sola da decidere, le altre non si contano né si confermano,
/// e dopo la conferma non resta nulla in attesa.
#[test]
fn proposals_left_over_by_other_devices_are_not_pending() {
    for order in &ORDERS {
        let (a, b, c) = (dev(), dev(), dev());
        let id = confirmed_note(&a, "Base inventata");
        mesh(&[&a, &b, &c]);
        run(&a, "context.propose", json!({ "id": id, "title": "A due inventata", "preview": false }));
        run(&a, "context.reject", json!({ "id": id, "version": 2, "explicit": true }));
        run(&a, "context.propose", json!({ "id": id, "title": "A tre inventata", "preview": false }));
        later(&b, 5);
        run(&b, "context.propose", json!({ "id": id, "title": "B due inventata", "preview": false }));
        deliver(&[&a, &b, &c], order);
        converged(&[&a, &b, &c]);
        for d in [&a, &b, &c] {
            coherent(d);
            let g = run(d, "context.get", json!({ "id": id }));
            assert_eq!(g["pending"]["version"], 3, "{g}");
            assert_eq!(dispatch(d, "context.confirm", &json!({ "id": id, "version": 2, "explicit": true })).unwrap_err().code, "changed");
        }
        run(&c, "context.confirm", json!({ "id": id, "version": 3, "explicit": true }));
        mesh(&[&a, &b, &c]);
        for d in [&a, &b, &c] {
            coherent(d);
            assert_eq!(proposed_in_summary(d), 0);
            let g = run(d, "context.get", json!({ "id": id, "history": true }));
            assert_eq!((&g["note"]["title"], &g["pending"]), (&json!("A tre inventata"), &Value::Null));
            assert!(g["history"].as_array().unwrap().iter().all(|h| h["status"] != "proposed"), "{g}");
        }
    }
}

/// Una proposta fatta sulla base vecchia non si conferma sopra una conferma più recente fatta altrove.
#[test]
fn a_proposal_on_an_old_base_cannot_replace_a_newer_confirmation() {
    for order in &ORDERS {
        let (a, b, c) = (dev(), dev(), dev());
        let id = confirmed_note(&a, "Uno inventato");
        run(&a, "context.propose", json!({ "id": id, "title": "Due inventato", "preview": false }));
        mesh(&[&a, &b, &c]);
        later(&b, 5);
        run(&b, "context.propose", json!({ "id": id, "title": "Tre inventato", "preview": false }));
        run(&a, "context.confirm", json!({ "id": id, "version": 2, "explicit": true }));
        deliver(&[&a, &b, &c], order);
        converged(&[&a, &b, &c]);
        for d in [&a, &b, &c] {
            coherent(d);
            let g = run(d, "context.get", json!({ "id": id }));
            assert_eq!((&g["note"]["title"], &g["pending"]), (&json!("Due inventato"), &Value::Null), "{g}");
            assert_eq!(dispatch(d, "context.confirm", &json!({ "id": id, "version": 3, "explicit": true })).unwrap_err().code, "changed");
        }
    }
}

/// Due conferme fatte insieme su due dispositivi: vince l'ultima scrittura ovunque, l'altra resta fra i conflitti e si ripristina.
#[test]
fn two_confirmations_made_apart_pick_the_same_winner_and_keep_the_other() {
    for order in &ORDERS {
        let (a, b, c) = (dev(), dev(), dev());
        let id = confirmed_note(&a, "Inizio inventato");
        run(&a, "context.propose", json!({ "id": id, "title": "Proposta inventata", "preview": false }));
        mesh(&[&a, &b, &c]);
        run(&a, "context.confirm", json!({ "id": id, "version": 2, "explicit": true }));
        later(&b, 5);
        run(&b, "context.update", json!({ "id": id, "title": "Modifica inventata", "preview": false, "explicit": true }));
        deliver(&[&a, &b, &c], order);
        converged(&[&a, &b, &c]);
        for d in [&a, &b, &c] {
            coherent(d);
            assert_eq!(run(d, "context.get", json!({ "id": id }))["note"]["title"], "Modifica inventata");
        }
        let lost = run(&c, "sync.conflicts.list", json!({})).as_array().unwrap().iter().find(|x| x["tbl"] == "context_note_heads").cloned().expect("la conferma perdente resta fra i conflitti");
        run(&c, "sync.conflicts.restore", json!({ "id": lost["id"] }));
        mesh(&[&a, &b, &c]);
        converged(&[&a, &b, &c]);
        for d in [&a, &b, &c] {
            coherent(d);
            assert_eq!(run(d, "context.get", json!({ "id": id }))["note"]["title"], "Proposta inventata");
        }
    }
}

// ---------- Permutazioni ----------

/// Generatore deterministico: le stesse sequenze a ogni esecuzione.
struct Lcg(u64);
impl Lcg {
    fn next(&mut self, n: u64) -> u64 {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (self.0 >> 33) % n
    }
}

/// Proposte, conferme, rifiuti, modifiche, dimenticanze, ripristini ed eliminazioni su tre dispositivi, con scambi parziali
/// in ordini diversi: dopo ogni passo elenco, proposte e riepilogo coincidono; alla fine tutti hanno la stessa impronta.
#[test]
fn note_operations_in_any_order_converge() {
    let allowed = ["changed", "not_allowed", "not_found", "invalid_argument"];
    let mut done: BTreeMap<String, usize> = BTreeMap::new();
    for seed in 0..60u64 {
        let mut g = Lcg(seed * 7919 + 1);
        let devs = [dev(), dev(), dev()];
        let ds: [&Connection; 3] = [&devs[0], &devs[1], &devs[2]];
        let id = confirmed_note(ds[0], "Nota inventata 0");
        mesh(&ds);
        let mut erased = false;
        for step in 0..16 {
            let d = ds[g.next(3) as usize];
            later(d, g.next(4) as i64);
            let title = format!("Nota inventata {seed}-{step}");
            let pending = dispatch(d, "context.get", &json!({ "id": id })).ok().and_then(|x| x["pending"]["version"].as_i64());
            let (cmd, args) = match g.next(10) {
                0 | 1 => ("context.propose", json!({ "id": id, "title": title, "preview": false })),
                2 => ("context.confirm", json!({ "id": id, "version": pending.unwrap_or(1 + g.next(4) as i64), "explicit": true })),
                3 => ("context.reject", json!({ "id": id, "version": pending.unwrap_or(1 + g.next(4) as i64), "explicit": true })),
                4 => ("context.update", json!({ "id": id, "title": title, "preview": false, "explicit": true })),
                5 => ("context.forget", json!({ "id": id, "preview": false, "explicit": true })),
                6 => ("context.restore", json!({ "id": id, "explicit": true })),
                7 if step > 10 && g.next(3) == 0 => ("context.forget", json!({ "id": id, "hard": true, "preview": false, "explicit": true })),
                _ => {
                    let (i, j) = (g.next(3) as usize, g.next(3) as usize);
                    if i != j {
                        give(ds[i], ds[j]);
                    }
                    ("", Value::Null)
                }
            };
            if !cmd.is_empty() {
                match dispatch(d, cmd, &args) {
                    Ok(_) => {
                        erased |= args["hard"] == true;
                        *done.entry(format!("{cmd}{}", if args["hard"] == true { " hard" } else { "" })).or_default() += 1;
                    }
                    Err(e) => assert!(allowed.contains(&e.code.as_str()), "seme {seed} passo {step} {cmd}: {} {}", e.code, e.message),
                }
            }
            for x in ds {
                coherent(x);
            }
        }
        mesh(&ds);
        converged(&ds);
        for x in ds {
            coherent(x);
            if erased {
                nowhere(x, "Nota inventata");
            }
        }
    }
    // La prova non passa a vuoto: ogni operazione è riuscita più volte.
    for cmd in ["context.propose", "context.confirm", "context.reject", "context.update", "context.forget", "context.restore", "context.forget hard"] {
        assert!(done.get(cmd).is_some_and(|n| *n >= 3), "{cmd} quasi mai riuscita: {done:?}");
    }
}
