//! Prove della copia per recuperare i dati, con una vera casella su localhost. Solo dati inventati.

use super::*;
use crate::{dispatch, store};
use std::fs;
use std::path::PathBuf;
use wellcraft_relay as relay;

fn dev() -> Connection {
    store::open(":memory:").unwrap()
}

fn run(c: &Connection, cmd: &str, args: Value) -> Value {
    dispatch(c, cmd, &args).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message))
}

fn fails(c: &Connection, cmd: &str, args: Value) -> String {
    dispatch(c, cmd, &args).unwrap_err().code
}

fn one(c: &Connection, sql: &str) -> i64 {
    c.query_row(sql, [], |r| r.get(0)).unwrap()
}

fn choose(c: &Connection, purpose: &str, yes: bool) {
    c.execute("INSERT INTO privacy_choices (purpose, granted, at, version, text_hash, edition) VALUES (?1, ?2, '2026-12-01T00:00:00', ?3, '', ?4)", (purpose, yes, crate::privacy::VERSION, crate::privacy::EDITION)).unwrap();
}

fn food(c: &Connection, name: &str) {
    run(c, "nutrition.foods.save", json!({ "name": name, "kcal": 100 }));
}

fn has(c: &Connection, name: &str) -> bool {
    one(c, &format!("SELECT COUNT(*) FROM foods WHERE name = '{name}'")) == 1
}

fn digest(c: &Connection) -> Value {
    run(c, "sync.digest", json!({ "full": true }))["content"].clone()
}

/// Un telefono collegato alla casella, con i consensi e qualche dato, Salute compresa.
struct Phone {
    db: Connection,
    h: relay::Handle,
    dir: tempfile::TempDir,
    url: String,
    key: String,
    group: String,
    token: String,
    secret: String,
    code: String,
}

impl Phone {
    fn new() -> Phone {
        Phone::with(dev())
    }
    fn with(db: Connection) -> Phone {
        let dir = tempfile::tempdir().unwrap();
        let h = relay::start(&relay::Config::new(dir.path().join("casella"), "127.0.0.1:0".parse().unwrap())).unwrap();
        let token = h.store.add_device("iphone", true).unwrap();
        let url = format!("http://{}", h.addr);
        let k = run(&db, "sync.make_key", json!({}));
        let (key, group) = (k["key"].as_str().unwrap().to_string(), k["group"].as_str().unwrap().to_string());
        run(&db, "sync.link", json!({ "key": key, "group": group, "relay": url, "slot": "iphone" }));
        for p in ["daily", "copy"] {
            choose(&db, p, true);
        }
        food(&db, "Mela inventata");
        food(&db, "Pane inventato");
        run(&db, "health.journal.save", json!({ "date": "2026-12-01", "text": "Nota inventata" }));
        run(&db, "settings.set", json!({ "key": "units.weight", "value": "lb" }));
        let c = run(&db, "sync.copy.code", json!({ "relay": url }));
        let t = |v: &Value| v.as_str().unwrap().to_string();
        Phone { secret: t(&c["secret"]), code: t(&c["code"]), db, h, dir, url, key, group, token }
    }
    fn args(&self) -> Value {
        json!({ "key": self.key, "token": self.token, "secret": self.secret, "force": true })
    }
    fn copy(&self) -> String {
        run(&self.db, "sync.copy.run", self.args())["state"].as_str().unwrap().to_string()
    }
    fn sync(&self) {
        run(&self.db, "sync.run", json!({ "key": self.key, "token": self.token }));
    }
    fn files(&self) -> Vec<PathBuf> {
        fs::read_dir(self.dir.path().join("casella/copy")).into_iter().flatten().map(|e| e.unwrap().path()).collect()
    }
    /// Un altro dispositivo del gruppo (il server dell'IA).
    fn join(&self, label: &str) -> (Connection, String) {
        let (c, t) = (dev(), self.h.store.add_device(label, false).unwrap());
        run(&c, "sync.link", json!({ "key": self.key, "group": self.group, "relay": self.url, "slot": label }));
        if label == "server" {
            receive_with_consent(&c).unwrap();
        }
        (c, t)
    }
    /// Ciò che fa l'app sul telefono nuovo: recupera, poi si collega.
    fn recover(&self, c: &Connection) -> Value {
        let r = run(c, "sync.copy.restore", json!({ "code": self.code }));
        run(c, "sync.link", json!({ "key": r["key"], "group": r["group"], "relay": r["relay"], "slot": r["slot"] }));
        run(c, "sync.net.skip", json!({ "n": r["next_n"].as_i64().unwrap() - 1 }));
        r
    }
}

/// L'app dell'App Store recupera la copia di quella completa: Salute non entra, il resto sì, e la copia, che può essere
/// l'unico posto dove Salute è rimasta, non viene sostituita finché la persona non lo chiede.
#[cfg(feature = "store")]
#[test]
fn the_public_app_leaves_health_in_the_copy_and_does_not_replace_it() {
    let p = Phone::new();
    assert_eq!(p.copy(), "saved");
    let before = p.files();
    let new = dev();
    let r = p.recover(&new);
    assert_eq!(one(&new, "SELECT COUNT(*) FROM journal"), 0);
    assert!(has(&new, "Mela inventata") && has(&new, "Pane inventato"));
    let args = json!({ "key": r["key"], "token": r["token"], "secret": p.secret, "force": true });
    run(&new, "sync.run", args.clone());
    food(&new, "Scritto dopo");
    for _ in 0..2 {
        assert_eq!(run(&new, "sync.copy.run", args.clone())["state"], "fuller");
        assert_eq!(p.files(), before, "la copia di prima è ancora lì");
    }
    let mut chosen = args.clone();
    chosen["replace"] = json!(true);
    assert_eq!(run(&new, "sync.copy.run", chosen)["state"], "saved");
    assert_ne!(p.files(), before);
    food(&new, "Scritto dopo ancora");
    assert_eq!(run(&new, "sync.copy.run", args)["state"], "saved", "da qui è la sua");
}

#[cfg(not(feature = "store"))] // l'app dell'App Store non riprende Salute
#[test]
fn a_new_phone_gets_everything_back_and_the_lost_one_is_out() {
    let p = Phone::new();
    run(&p.db, "nutrition.foods.delete", json!({ "id": one(&p.db, "SELECT id FROM foods WHERE name = 'Pane inventato'") }));
    let before = digest(&p.db);
    assert_eq!(p.copy(), "saved");
    let new = dev();
    let r = p.recover(&new);
    assert_eq!(digest(&new), before, "stessi dati, Salute e consensi compresi");
    assert_eq!((r["rejected"].as_i64(), r["pending"].as_i64()), (Some(0), Some(0)));
    assert_eq!(one(&new, "SELECT COUNT(*) FROM journal WHERE text = 'Nota inventata'"), 1);
    assert!(crate::privacy::active(&new, "copy").unwrap() && crate::privacy::active(&new, "daily").unwrap(), "i sì dati sul telefono perso valgono sul nuovo");
    assert!(dispatch(&p.db, "sync.run", &json!({ "key": p.key, "token": p.token })).is_err(), "il telefono perso non entra più");
    // Il telefono nuovo continua da solo: scambia e rifà la copia.
    let args = json!({ "key": r["key"], "token": r["token"], "secret": p.secret });
    run(&new, "sync.run", args.clone());
    assert_eq!(run(&new, "sync.copy.run", args.clone())["state"], "saved");
    assert_eq!(run(&new, "sync.copy.run", args)["state"], "wait");
}

/// L'app nuova ha già fatto il suo primo avvio: ciò che ha scritto da sé non copre le scelte della persona.
#[test]
fn the_first_launch_of_the_new_phone_does_not_win_over_the_copy() {
    let p = Phone::new();
    let set = |c: &Connection, k: &str, v: &str| run(c, "settings.set", json!({ "key": k, "value": v }));
    set(&p.db, "areas.health", "true");
    run(&p.db, "nutrition.profile.set", json!({ "height_cm": 180 }));
    p.copy();
    let new = dev();
    set(&new, "areas.health", "false");
    set(&new, "units.weight", "kg");
    run(&new, "nutrition.profile.set", json!({ "height_cm": 150 }));
    choose(&new, "notice", true);
    food(&new, "Scritto sul telefono nuovo");
    let r = p.recover(&new);
    let get = |k: &str| run(&new, "settings.get", json!({ "key": k }))["value"].clone();
    assert_eq!((get("areas.health"), get("units.weight")), (json!("true"), json!("lb")));
    assert_eq!(one(&new, "SELECT COUNT(*) FROM profile WHERE height_cm = 180"), 1);
    assert!(has(&new, "Scritto sul telefono nuovo") && has(&new, "Mela inventata"));
    assert_eq!(one(&new, "SELECT COUNT(*) FROM _sync_conflicts"), 0);
    // E da qui le scelte nuove tornano a valere e a viaggiare.
    set(&new, "units.weight", "kg");
    let (ai, ta) = p.join("server");
    for _ in 0..3 {
        run(&new, "sync.run", json!({ "key": r["key"], "token": r["token"] }));
        run(&ai, "sync.run", json!({ "key": p.key, "token": ta }));
    }
    assert_eq!(run(&ai, "settings.get", json!({ "key": "units.weight" }))["value"], "kg");
}

/// L'IA resta collegata mentre il telefono è perso: ciò che ha scritto o cancellato dopo la copia vale.
#[test]
fn what_the_ai_did_after_the_copy_survives() {
    let p = Phone::new();
    let (ai, ta) = p.join("server");
    let talk = || run(&ai, "sync.run", json!({ "key": p.key, "token": ta }));
    for _ in 0..3 {
        p.sync();
        talk();
    }
    assert_eq!(p.copy(), "saved");
    // Dopo la copia: il telefono aggiunge una voce che l'IA riceve, e molte altre spedizioni restano in casella.
    for i in 0..8 {
        food(&p.db, &format!("Dopo {i}"));
        p.sync();
    }
    run(&ai, "nutrition.foods.delete", json!({ "id": one(&ai, "SELECT id FROM foods WHERE name = 'Pane inventato'") }));
    ai.execute("UPDATE foods SET kcal = 77 WHERE name = 'Mela inventata'", []).unwrap();
    let new = dev();
    let r = p.recover(&new);
    assert!(has(&new, "Pane inventato"), "la copia è di prima");
    for _ in 0..4 {
        talk();
        run(&new, "sync.run", json!({ "key": r["key"], "token": r["token"] }));
    }
    for c in [&ai, &new] {
        assert!(!has(c, "Pane inventato"), "una cancellazione non torna indietro");
        assert_eq!(one(c, "SELECT COUNT(*) FROM foods WHERE name = 'Mela inventata' AND kcal = 77"), 1);
        assert!((0..8).all(|i| has(c, &format!("Dopo {i}"))), "ciò che l'IA aveva ricevuto torna al telefono nuovo");
    }
    food(&new, "Dal telefono nuovo");
    run(&new, "sync.run", json!({ "key": r["key"], "token": r["token"] }));
    talk();
    assert!(has(&ai, "Dal telefono nuovo"));
}

/// Il telefono nuovo parte da un backup di iCloud più vecchio della copia: stesso id, dati vecchi, chiavi perse.
#[test]
fn a_phone_restored_from_an_older_backup_catches_up() {
    let dir = tempfile::tempdir().unwrap();
    let (live, backup) = (dir.path().join("a.sqlite"), dir.path().join("b.sqlite"));
    let p = Phone::with(store::open(live.to_str().unwrap()).unwrap());
    p.copy();
    p.db.execute("VACUUM INTO ?1", [backup.to_str().unwrap()]).unwrap();
    food(&p.db, "Dopo il backup");
    run(&p.db, "nutrition.foods.delete", json!({ "id": one(&p.db, "SELECT id FROM foods WHERE name = 'Pane inventato'") }));
    assert_eq!(p.copy(), "saved");
    let new = store::open(backup.to_str().unwrap()).unwrap();
    // Se il vecchio token funzionasse ancora, l'archivio vecchio non deve coprire la copia più recente.
    assert_eq!(run(&new, "sync.copy.run", p.args())["state"], "other");
    run(&new, "sync.unlink", json!({}));
    p.recover(&new);
    assert!(has(&new, "Dopo il backup") && !has(&new, "Pane inventato"));
    assert_eq!(digest(&new), digest(&p.db));
}

#[test]
fn a_wrong_code_or_a_damaged_copy_changes_nothing() {
    let p = Phone::new();
    assert_eq!(fails(&dev(), "sync.copy.restore", json!({ "code": p.code })), "no_copy");
    for i in 0..4000 {
        p.db.execute("INSERT INTO foods (name, kcal) VALUES (?1, 1)", [format!("Cibo inventato numero {i} {}", "x".repeat(200))]).unwrap();
    }
    assert_eq!(p.copy(), "saved");
    assert!(p.files().len() > 2, "più parti");
    let new = dev();
    let empty = digest(&new);
    let other = run(&new, "sync.copy.code", json!({ "relay": p.url }))["code"].clone();
    assert_eq!(fails(&new, "sync.copy.restore", json!({ "code": other })), "no_copy");
    // Anche la chiave del gruppo, che il server dell'IA conosce, non la apre.
    let group = run(&new, "sync.copy.code", json!({ "relay": p.url, "secret": p.key }))["code"].clone();
    assert_eq!(fails(&new, "sync.copy.restore", json!({ "code": group })), "no_copy");
    for c in ["", "WCRECUPERO1.", "WCRECUPERO1.e30", "WCSYNC1.abc"] {
        assert_eq!(fails(&new, "sync.copy.restore", json!({ "code": c })), "invalid_code", "{c}");
    }
    let mut parts: Vec<PathBuf> = p.files().into_iter().filter(|f| f.extension().is_some_and(|e| e == "part")).collect();
    parts.sort();
    let good: Vec<Vec<u8>> = parts.iter().map(|f| fs::read(f).unwrap()).collect();
    let mut bad = good[1].clone();
    *bad.last_mut().unwrap() ^= 1;
    // Alterata; scambiata con un'altra; accorciata.
    for evil in [bad, good[0].clone(), good[1][..40].to_vec()] {
        fs::write(&parts[1], evil).unwrap();
        let e = fails(&new, "sync.copy.restore", json!({ "code": p.code }));
        assert!(e == "auth_failed" || e == "bad_block", "{e}");
    }
    // Una parte in meno, dichiarata nel manifesto.
    fs::write(&parts[1], &good[1]).unwrap();
    let mf = p.dir.path().join("casella/copy/manifest.json");
    let text = fs::read_to_string(&mf).unwrap();
    let mut m: Value = serde_json::from_str(&text).unwrap();
    m["parts"] = json!(parts.len() - 1);
    fs::write(&mf, m.to_string()).unwrap();
    assert_eq!(fails(&new, "sync.copy.restore", json!({ "code": p.code })), "auth_failed");
    assert_eq!(digest(&new), empty, "nulla è stato scritto");
    p.sync(); // il telefono vecchio è ancora al suo posto
    fs::write(&mf, text).unwrap();
    p.recover(&new);
    if cfg!(feature = "store") {
        // La versione pubblica non riprende la nota di Salute; gli alimenti ci sono tutti.
        assert_eq!(one(&new, "SELECT COUNT(*) FROM journal"), 0);
        assert_eq!(one(&new, "SELECT COUNT(*) FROM foods"), one(&p.db, "SELECT COUNT(*) FROM foods"));
    } else {
        assert_eq!(digest(&new), digest(&p.db));
    }
}

/// Un telefono già collegato che prova a recuperare: se non riesce resta collegato, e nulla cambia.
#[test]
fn a_failed_recovery_leaves_the_phone_linked() {
    let p = Phone::new();
    p.copy();
    let new = dev();
    run(&new, "sync.link", json!({ "key": p.key, "group": p.group, "relay": p.url, "slot": "iphone" }));
    food(&new, "Solo qui");
    let before = digest(&new);
    let go = |code: &Value| dispatch(&new, "sync.copy.restore", &json!({ "code": code }));
    let same = |why: &str| {
        assert_eq!(one(&new, "SELECT COUNT(*) FROM _sync_link WHERE state = 'linked' AND relay IS NOT NULL"), 1, "{why}");
        assert_eq!(digest(&new), before, "{why}");
    };
    let made = |relay: &str| run(&new, "sync.copy.code", json!({ "relay": relay, "secret": p.secret }))["code"].clone();
    assert!(go(&made("http://127.0.0.1:1")).is_err());
    same("senza rete");
    assert_eq!(go(&run(&new, "sync.copy.code", json!({ "relay": p.url }))["code"]).unwrap_err().code, "no_copy");
    same("codice di un'altra copia");
    let part = p.files().into_iter().find(|f| f.extension().is_some_and(|e| e == "part")).unwrap();
    let good = fs::read(&part).unwrap();
    let mut bad = good.clone();
    *bad.last_mut().unwrap() ^= 1;
    fs::write(&part, bad).unwrap();
    assert_eq!(go(&json!(p.code)).unwrap_err().code, "auth_failed");
    same("copia rovinata");
    fs::write(&part, good).unwrap();
    // La casella non riesce a cambiare il posto: la copia era buona, ma qui non si è scritto nulla.
    let stuck = p.dir.path().join("casella/state.tmp");
    fs::create_dir(&stuck).unwrap();
    assert_eq!(go(&json!(p.code)).unwrap_err().code, "relay_error");
    same("casella bloccata");
    fs::remove_dir(&stuck).unwrap();
    run(&new, "sync.run", json!({ "key": p.key, "token": p.token }));
    // E quando riesce prende il posto, senza scollegare prima a mano.
    let r = p.recover(&new);
    assert!(has(&new, "Solo qui") && has(&new, "Mela inventata"));
    run(&new, "sync.run", json!({ "key": r["key"], "token": r["token"] }));
    assert!(dispatch(&p.db, "sync.run", &json!({ "key": p.key, "token": p.token })).is_err(), "il telefono perso è fuori");
}

#[test]
fn nothing_leaves_without_consent_and_a_refusal_erases_it() {
    let p = Phone::new();
    choose(&p.db, "copy", false);
    assert_eq!(p.copy(), "erased");
    assert_eq!(p.copy(), "off");
    assert!(p.files().is_empty());
    assert_eq!(fails(&p.db, "sync.copy.pack", p.args()), "no_consent");
    choose(&p.db, "copy", true);
    assert_eq!(p.copy(), "saved");
    assert!(!p.files().is_empty());
    choose(&p.db, "copy", false);
    assert_eq!(p.copy(), "erased");
    assert!(p.files().is_empty(), "dal disco della casella sparisce subito");
    assert_eq!(fails(&dev(), "sync.copy.restore", json!({ "code": p.code })), "no_copy");
}

/// L'aggiornamento cambia il testo del consenso: finché la persona non risponde, la copia resta e non si aggiorna.
#[test]
fn a_changed_consent_text_keeps_the_copy() {
    let p = Phone::new();
    assert_eq!(p.copy(), "saved");
    let files = p.files();
    p.db.execute("UPDATE privacy_choices SET version = 5 WHERE purpose = 'copy'", []).unwrap();
    food(&p.db, "Scritto dopo l'aggiornamento");
    assert_eq!(p.copy(), "off");
    assert_eq!(p.files(), files);
    assert_eq!(fails(&p.db, "sync.copy.pack", p.args()), "no_consent");
    choose(&p.db, "copy", true);
    assert_eq!(p.copy(), "saved");
    choose(&p.db, "copy", false);
    assert_eq!(p.copy(), "erased");
    assert!(p.files().is_empty());
}

/// App reinstallata e invito usato di nuovo, senza recuperare: la copia buona non si cancella e non si copre da sola.
#[test]
fn a_fresh_install_does_not_destroy_the_copy() {
    let p = Phone::new();
    p.copy();
    let files = p.files();
    let new = dev();
    run(&new, "sync.link", json!({ "key": p.key, "group": p.group, "relay": p.url, "slot": "iphone" }));
    let go = |extra: Value| {
        let mut a = p.args();
        a.as_object_mut().unwrap().extend(extra.as_object().unwrap().clone());
        run(&new, "sync.copy.run", a)["state"].clone()
    };
    assert_eq!(go(json!({})), "off");
    choose(&new, "copy", true);
    assert_eq!(go(json!({})), "other");
    assert_eq!(p.files(), files);
    assert_eq!(go(json!({ "replace": true })), "saved");
}

#[test]
fn the_server_holds_nothing_readable_and_the_archive_holds_no_key() {
    let p = Phone::new();
    p.copy();
    for f in p.files() {
        let bytes = fs::read(&f).unwrap();
        for needle in ["inventat", "foods", "journal", "wellcraft-sync", p.key.as_str(), p.secret.as_str()] {
            assert!(!bytes.windows(needle.len()).any(|w| w == needle.as_bytes()), "{needle} leggibile");
        }
    }
    let all = run(&p.db, "system.export_all", json!({})).to_string() + &digest(&p.db).to_string();
    assert!(!all.contains(&p.secret) && !all.contains(&p.token) && !all.contains(&p.key));
    // Se la copia sparisce dal server (server rifatto), il telefono la rimanda.
    assert_eq!(run(&p.db, "sync.copy.run", json!({ "key": p.key, "token": p.token, "secret": p.secret }))["state"], "wait");
    for f in p.files() {
        fs::remove_file(f).unwrap();
    }
    p.db.execute("DELETE FROM settings WHERE key = 'sync.copy.checked'", []).unwrap();
    assert_eq!(run(&p.db, "sync.copy.run", json!({ "key": p.key, "token": p.token, "secret": p.secret }))["state"], "saved");
}

/// Un sì arrivato da fuori e mai confermato sul telefono perso non diventa valido passando dalla copia.
#[test]
fn a_yes_never_confirmed_stays_unconfirmed_after_a_recovery() {
    let p = Phone::new();
    let (ai, ta) = p.join("server");
    ai.execute("INSERT INTO privacy_choices (purpose, granted, at, version, text_hash, edition) VALUES ('ai_claude', 1, '2026-12-26T10:00:00', ?1, '', ?2)", (crate::privacy::VERSION, crate::privacy::EDITION)).unwrap();
    for _ in 0..3 {
        run(&ai, "sync.run", json!({ "key": p.key, "token": ta }));
        p.sync();
    }
    assert_eq!(one(&p.db, "SELECT COUNT(*) FROM privacy_choices WHERE purpose = 'ai_claude'"), 1);
    assert_eq!(p.copy(), "saved");
    let new = dev();
    p.recover(&new);
    assert_eq!(one(&new, "SELECT COUNT(*) FROM privacy_choices WHERE purpose = 'ai_claude'"), 1);
    assert!(!crate::privacy::active(&new, "ai_claude").unwrap() && crate::privacy::active(&new, "copy").unwrap());
}

/// La copia viene da un'app più nuova: qui una tabella, o una colonna, non si conosce e resta fuori. La copia può essere l'unico
/// posto dove quei dati sono rimasti: non si sostituisce da sola, ma la persona può sempre farne una nuova.
#[test]
fn a_copy_this_version_cannot_fully_read_is_not_replaced_by_itself() {
    for case in ["tabella", "colonna"] {
        let p = Phone::new();
        assert_eq!(p.copy(), "saved");
        // Si riapre la copia, ci si mette ciò che scriverebbe un'app più nuova e si richiude.
        let part = p.files().into_iter().find(|f| f.extension().is_some_and(|e| e == "part")).unwrap();
        let m: Value = serde_json::from_str(&fs::read_to_string(p.dir.path().join("casella/copy/manifest.json")).unwrap()).unwrap();
        assert_eq!(m["parts"], 1);
        let key = super::seal::GroupKey::parse(&p.secret).unwrap().derive(b"copy-seal");
        let name = format!("copia|{}|0|1", m["gen"].as_str().unwrap());
        let mut v: Value = serde_json::from_slice(&super::seal::open(&key, &name, &fs::read(&part).unwrap()).unwrap()).unwrap();
        let list = v["packet"]["content"]["changes"].as_array_mut().unwrap();
        let apple = list.iter_mut().find(|c| c["tbl"] == "foods" && c["row"]["name"] == "Mela inventata").unwrap();
        if case == "colonna" {
            apple["row"]["colonna_futura"] = json!("valore inventato");
        } else {
            let mut c = apple.clone();
            c["tbl"] = json!("tabella_futura");
            c["gid"] = json!("riga-futura");
            list.push(c);
        }
        fs::write(&part, super::seal::seal(&key, &name, 0, v.to_string().as_bytes()).unwrap()).unwrap();
        let before: Vec<Vec<u8>> = p.files().iter().map(|f| fs::read(f).unwrap()).collect();

        let new = dev();
        let r = p.recover(&new);
        assert!(has(&new, "Mela inventata"), "{case}: ciò che si conosce arriva");
        food(&new, "Scritto dopo");
        let args = json!({ "key": r["key"], "token": r["token"], "secret": p.secret, "force": true });
        let state = if cfg!(feature = "store") { "fuller" } else { "other" }; // lì manca anche Salute
        for _ in 0..2 {
            assert_eq!(run(&new, "sync.copy.run", args.clone())["state"], state, "{case}: la copia completa è stata sostituita");
        }
        assert_eq!(p.files().iter().map(|f| fs::read(f).unwrap()).collect::<Vec<_>>(), before, "{case}");
        // La persona sceglie: la copia nuova è la sua, e da lì si aggiorna da sola.
        let mut chosen = args.clone();
        chosen["replace"] = json!(true);
        assert_eq!(run(&new, "sync.copy.run", chosen)["state"], "saved", "{case}");
        food(&new, "Scritto dopo ancora");
        assert_eq!(run(&new, "sync.copy.run", args)["state"], "saved", "{case}");
    }
}
