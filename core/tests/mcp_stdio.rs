//! Prova end-to-end del server MCP via stdio, su un archivio temporaneo e con dati inventati.
//! Passa sempre `--db`: il percorso predefinito è l'archivio vero.

use serde_json::{json, Value};
use std::io::{BufRead, BufReader, Write};
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};
use wellcraft_core::{dispatch, store};

struct Server {
    child: Child,
    input: ChildStdin,
    output: BufReader<ChildStdout>,
    id: i64,
}

impl Server {
    fn start(db: &str) -> Self {
        let mut child = Command::new(env!("CARGO_BIN_EXE_wellcraft-mcp"))
            .args(["--db", db])
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        let input = child.stdin.take().unwrap();
        let output = BufReader::new(child.stdout.take().unwrap());
        Server { child, input, output, id: 0 }
    }
    fn send(&mut self, method: &str, params: Value) -> Value {
        self.id += 1;
        writeln!(self.input, "{}", json!({ "jsonrpc": "2.0", "id": self.id, "method": method, "params": params })).unwrap();
        let mut line = String::new();
        self.output.read_line(&mut line).unwrap();
        let reply: Value = serde_json::from_str(&line).unwrap();
        assert_eq!(reply["id"], self.id);
        reply
    }
    /// (è un errore, dati)
    fn tool(&mut self, name: &str, args: Value) -> (bool, Value) {
        let r = self.send("tools/call", json!({ "name": name, "arguments": args }));
        let text = r["result"]["content"][0]["text"].as_str().unwrap_or_else(|| panic!("{r}"));
        (r["result"]["isError"].as_bool().unwrap(), serde_json::from_str(text).unwrap())
    }
    fn ok(&mut self, name: &str, args: Value) -> Value {
        let (failed, data) = self.tool(name, args);
        assert!(!failed, "{name}: {data}");
        data
    }
}

impl Drop for Server {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

#[test]
fn server_over_stdio() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("wc.sqlite");
    let db = path.to_str().unwrap();
    // La connessione «dell'app», che resta aperta mentre il server lavora.
    let app = store::open(db).unwrap();
    let wait: i64 = app.query_row("PRAGMA busy_timeout", [], |r| r.get(0)).unwrap();
    assert_eq!(wait, 5000);
    let set = |k: &str, v: &str| dispatch(&app, "settings.set", &json!({ "key": k, "value": v })).unwrap();

    let mut s = Server::start(db);
    let init = s.send("initialize", json!({ "protocolVersion": "2025-06-18", "clientInfo": { "name": "prova" } }));
    assert_eq!(init["result"]["serverInfo"]["name"], "wellcraft");
    assert!(init["result"]["capabilities"]["prompts"].is_object());
    writeln!(s.input, r#"{{"jsonrpc":"2.0","method":"notifications/initialized"}}"#).unwrap();

    let list = s.send("tools/list", json!({}));
    let names: Vec<&str> = list["result"]["tools"].as_array().unwrap().iter().map(|t| t["name"].as_str().unwrap()).collect();
    assert!(names.contains(&"nutrition_diary_add"));
    // Consensi e condivisioni con altri non si offrono più dal collegamento.
    for hidden in ["health_consents_sign", "health_consents_revoke", "system_reset_all", "health_consents_set_scopes", "health_consents_delete", "training_run_map_set", "nutrition_diary_clear_meal"] {
        assert!(!names.contains(&hidden), "{hidden}");
        assert!(s.send("tools/call", json!({ "name": hidden, "arguments": {} }))["error"].is_object());
    }

    // Guide per l'IA: rileggere il Diario, allenamento e nutrizione; nessuna per la salute.
    let prompts = s.send("prompts/list", json!({}));
    let pnames: Vec<&str> = prompts["result"]["prompts"].as_array().unwrap().iter().map(|p| p["name"].as_str().unwrap()).collect();
    assert_eq!(pnames, ["rileggi_diario", "imposta_tutto", "crea_scheda", "cucina_con_la_credenza"]);
    let guide = s.send("prompts/get", json!({ "name": "crea_scheda", "arguments": { "obiettivo": "mettere massa" } }));
    let text = guide["result"]["messages"][0]["content"]["text"].as_str().unwrap();
    assert!(text.contains("Obiettivo: mettere massa.") && text.contains("training_programs_apply"), "{text}");
    // Nessuna guida prepara piani alimentari.
    assert!(s.send("prompts/get", json!({ "name": "crea_piano_alimentare" }))["error"].is_object());
    assert!(s.send("prompts/get", json!({ "name": "salute" }))["error"].is_object());

    // Spento di partenza, anche lo strumento di avvio.
    assert_eq!(list["result"]["tools"][0]["name"], "imposta_tutto");
    assert!(s.tool("imposta_tutto", json!({})).0);
    let day = json!({ "date": "2026-12-04" });
    let (failed, e) = s.tool("nutrition_diary_day", day.clone());
    assert!(failed && e["code"] == "not_allowed", "{e}");
    set("mcp.enabled", "true");
    assert!(s.tool("nutrition_diary_day", day.clone()).0);
    // La guida non apre il Diario: senza il suo permesso le voci non si leggono.
    assert_eq!(s.tool("mind_entries_list", json!({})).1["code"], "not_allowed");
    set("mcp.allow.nutrition", "true");
    s.ok("nutrition_diary_day", day.clone());
    assert!(s.tool("training_history_list", json!({})).0);
    assert!(s.tool("today_day", day.clone()).0);

    // Scrittura: serve il suo interruttore.
    let food = json!({ "name": "Pane inventato", "kcal": 250 });
    assert!(s.tool("nutrition_foods_save", food.clone()).0);
    set("mcp.allow.nutrition.write", "true");
    let id = s.ok("nutrition_foods_save", food)["id"].clone();
    let items = json!([{ "food_id": id, "grams": 80 }]);
    assert_eq!(s.ok("nutrition_diary_preview", json!({ "date": "2026-12-04", "items": items }))["added"]["kcal"], 200.0);
    s.ok("nutrition_diary_add", json!({ "date": "2026-12-04", "meal": "Pranzo", "items": items }));
    // L'app, con la sua connessione, vede la scrittura.
    assert_eq!(dispatch(&app, "nutrition.diary.day", &day).unwrap()["totals"]["kcal"], 200.0);
    // E il server vede quelle dell'app.
    dispatch(&app, "nutrition.diary.add", &json!({ "date": "2026-12-04", "meal": "Cena", "items": items })).unwrap();
    assert_eq!(s.ok("nutrition_diary_day", day.clone())["totals"]["kcal"], 400.0);

    // `at` e chiavi in più rifiutati, anche dentro gli elenchi; l'IA non si dà permessi.
    set("mcp.allow.health", "true");
    set("mcp.allow.health.write", "true");
    for p in ["notice", "ai_read", "ai_write"] {
        dispatch(&app, "privacy.set", &json!({ "purpose": p, "granted": true })).unwrap();
    }
    assert!(s.tool("health_journal_save", json!({ "text": "x", "at": "2020-01-01T00:00:00" })).0);
    assert!(s.tool("nutrition_diary_add", json!({ "date": "2026-12-04", "meal": "Cena", "items": [{ "food_id": id, "grams": 1, "at": "x" }] })).0);
    assert!(s.tool("settings_set", json!({ "key": "mcp.allow.training", "value": "true" })).0);
    assert!(s.tool("settings_set_many", json!({ "values": { "units.weight": "kg", "privacy.lock": "false" } })).0);
    s.ok("settings_set", json!({ "key": "units.weight", "value": "lb" }));

    // Anteprima della salute: stessi controlli, nulla di salvato.
    s.ok("health_journal_save", json!({ "text": "nota inventata", "preview": true }));
    assert_eq!(s.ok("health_journal_list", json!({})), json!([]));
    s.ok("health_measurements_save", json!({ "kind": "weight", "value": 70 }));
    assert_eq!(s.ok("health_measurements_list", json!({})).as_array().unwrap().len(), 1);

    // Programma: senza dry_run:false non scrive.
    set("mcp.allow.training", "true");
    set("mcp.allow.training.write", "true");
    let program = json!({ "format": "wellcraft-program", "version": 2, "name": "Inventato", "days": [{ "name": "A", "exercises": [{ "name": "Esercizio finto", "sets": 3, "reps": 10 }] }] });
    assert_eq!(s.ok("training_programs_apply", json!({ "program": program, "create_missing": true }))["applied"], false);
    assert_eq!(s.ok("training_programs_apply", json!({ "program": program, "create_missing": true, "dry_run": false }))["applied"], true);
    s.ok("today_day", day.clone());

    // Provenienza: il programma porta il nome del client.
    let pid = s.ok("training_programs_list", json!({})).as_array().unwrap().iter().find(|p| p["name"] == "Inventato").unwrap()["id"].clone();
    assert_eq!(dispatch(&app, "training.programs.get", &json!({ "id": pid })).unwrap()["written_by"], "prova");

    // Piano alimentare e agenda in blocco: anteprima obbligatoria, poi scrittura con il segno del client.
    let items = json!([{ "date": "2026-12-08", "meal": "Cena", "name": "Pane inventato", "grams": 60 }]);
    let p = s.ok("nutrition_plan_import", json!({ "items": items }));
    assert_eq!((p["preview"].clone(), p["unknown"].clone()), (json!(true), json!([])));
    assert_eq!(dispatch(&app, "nutrition.plan.get", &json!({ "date": "2026-12-08" })).unwrap()["has_plan"], false);
    assert!(s.tool("nutrition_plan_import", json!({ "items": items, "author": "io" })).0);
    s.ok("nutrition_plan_import", json!({ "items": items, "preview": false }));
    let plan = dispatch(&app, "nutrition.plan.get", &json!({ "date": "2026-12-08" })).unwrap();
    assert_eq!((plan["written_by"].as_str(), plan["enabled"].as_bool()), (Some("prova"), Some(true)));
    // Un alimento del catalogo, per identificativo o per nome esatto, entra da solo fra quelli della persona; uno
    // solo simile si propone. I conti del giorno stanno accanto all'obiettivo.
    let rice = s.ok("catalog_search", json!({ "q": "riso bianco a chicco lungo, crudo" }))[0].clone();
    let items = json!([
        { "date": "2026-12-08", "meal": "Cena", "name": "riso", "grams": 100, "catalog_id": rice["catalog_id"] },
        { "date": "2026-12-08", "meal": "Pranzo", "name": rice["name"], "grams": 50 },
        { "date": "2026-12-09", "meal": "Pranzo", "name": "Pane", "grams": 50 }]);
    let before = dispatch(&app, "nutrition.foods.list", &json!({ "scope": "mine" })).unwrap();
    // Ora un piano c'è, e importare lo sostituisce: serve anche il permesso di eliminare.
    assert_eq!(s.tool("nutrition_plan_import", json!({ "items": items, "preview": false })).1["code"], "not_allowed");
    set("mcp.allow.nutrition.delete", "true");
    let p = s.ok("nutrition_plan_import", json!({ "items": items }));
    assert_eq!(p["unknown"], json!(["Pane"]), "{p}");
    assert!(p["candidates"]["Pane"].as_array().unwrap().contains(&json!("Pane inventato")), "{p}");
    assert_eq!(p["daily"][0]["kcal"].as_f64().unwrap(), (rice["kcal"].as_f64().unwrap() * 1.5).round(), "{p}");
    assert_eq!(dispatch(&app, "nutrition.foods.list", &json!({ "scope": "mine" })).unwrap(), before, "l'anteprima non adotta");
    s.ok("nutrition_plan_import", json!({ "items": items, "preview": false }));
    let l = dispatch(&app, "nutrition.plan.log", &json!({ "date": "2026-12-08" })).unwrap();
    assert_eq!((l["logged"].as_i64(), l["skipped"].clone()), (Some(2), json!([])), "{l}");

    let agenda = json!({ "deadlines": [{ "title": "Scadenza inventata", "kind": "Altro", "due": "2027-01-10" }] });
    assert_eq!(s.ok("health_agenda_import", agenda.clone())["preview"], true);
    assert_eq!(dispatch(&app, "health.deadlines.list", &json!({})).unwrap(), json!([]));
    let mut go = agenda;
    go["preview"] = json!(false);
    s.ok("health_agenda_import", go);
    assert_eq!(dispatch(&app, "health.deadlines.list", &json!({})).unwrap()[0]["written_by"], "prova");

    // Registro leggibile dall'app; spegnere ha effetto subito.
    let log = dispatch(&app, "settings.mcp_log.list", &json!({})).unwrap();
    assert!(log.as_array().unwrap().iter().any(|e| e["command"] == "nutrition.diary.add" && e["client"] == "prova"));
    set("mcp.enabled", "false");
    assert!(s.tool("system_ping", json!({})).0);
}

/// La credenza dal collegamento: «ho 500 g di riso, 6 uova, 2 zucchine; mettimi a cena riso e uova».
/// Si legge, si anticipa, e la credenza cala solo dopo la conferma.
#[test]
fn pantry_from_a_client_previews_then_scales_after_confirmation() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("wc.sqlite");
    let db = path.to_str().unwrap();
    let app = store::open(db).unwrap();
    for k in ["mcp.enabled", "mcp.allow.nutrition", "mcp.allow.nutrition.write"] {
        dispatch(&app, "settings.set", &json!({ "key": k, "value": true })).unwrap();
    }
    dispatch(&app, "nutrition.foods.save", &json!({ "name": "Riso", "kcal": 360, "protein": 7, "carbs": 80, "fat": 1 })).unwrap();
    let eggs = dispatch(&app, "nutrition.foods.save", &json!({ "name": "Uova", "kcal": 143, "protein": 12.6, "carbs": 0.7, "fat": 9.5, "portion_g": 60 })).unwrap()["id"].clone();
    dispatch(&app, "nutrition.foods.set_unit", &json!({ "id": eggs, "unit": "pezzo", "grams": 60 })).unwrap();
    let mut s = Server::start(db);
    s.send("initialize", json!({ "protocolVersion": "2025-06-18", "clientInfo": { "name": "prova" } }));
    let qty = |s: &mut Server, name: &str| {
        s.ok("pantry_list", json!({}))["items"].as_array().unwrap().iter().find(|x| x["name"] == name).map_or(0.0, |x| x["qty"].as_f64().unwrap())
    };
    // aggiunta in blocco: prima l'anteprima, poi la scrittura
    let text = "500 g di riso\n6 uova\n2 zucchine";
    let p = s.ok("pantry_add_text", json!({ "text": text }));
    assert_eq!(p["preview"], true);
    assert_eq!(qty(&mut s, "Riso"), 0.0);
    s.ok("pantry_add_text", json!({ "text": text, "preview": false }));
    assert_eq!((qty(&mut s, "Riso"), qty(&mut s, "Uova"), qty(&mut s, "Zucchine")), (500.0, 6.0, 2.0));
    // a cena riso e uova: senza preview:false non cambia nulla, né il diario né la credenza
    let meal = json!({ "date": "2026-12-10", "meal": "Cena", "items": [{ "name": "riso", "grams": 80 }, { "name": "uova", "unit": "pezzo", "amount": 2 }] });
    let p = s.ok("pantry_log_meal", meal.clone());
    assert_eq!((p["preview"].clone(), p["saved"].clone(), p["ready"].clone()), (json!(true), json!(false), json!(true)), "{p}");
    assert_eq!(qty(&mut s, "Riso"), 500.0);
    assert_eq!(dispatch(&app, "nutrition.diary.day", &json!({ "date": "2026-12-10" })).unwrap()["totals"]["kcal"], 0.0);
    let mut go = meal;
    go["preview"] = json!(false);
    s.ok("pantry_log_meal", go);
    assert_eq!((qty(&mut s, "Riso"), qty(&mut s, "Uova"), qty(&mut s, "Zucchine")), (420.0, 4.0, 2.0));
    assert!(dispatch(&app, "nutrition.diary.day", &json!({ "date": "2026-12-10" })).unwrap()["totals"]["kcal"].as_f64().unwrap() > 400.0);
    // le cancellazioni in blocco, dei consensi e delle condivisioni non sono esposte
    for name in ["nutrition_diary_clear_meal", "health_consents_delete", "health_shares_revoke", "system_reset_all", "privacy_set", "health_ai_confirm", "trash_empty"] {
        assert!(s.send("tools/call", json!({ "name": name, "arguments": { "id": 1 } }))["error"].is_object(), "{name}");
    }
}

/// Un client senza nome lascia comunque il segno «Client MCP».
#[test]
fn empty_client_name_still_marks_writes() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("wc.sqlite");
    let db = path.to_str().unwrap();
    let app = store::open(db).unwrap();
    for k in ["mcp.enabled", "mcp.allow.health", "mcp.allow.health.write"] {
        dispatch(&app, "settings.set", &json!({ "key": k, "value": true })).unwrap();
    }
    for p in ["notice", "ai_read", "ai_write"] {
        dispatch(&app, "privacy.set", &json!({ "purpose": p, "granted": true })).unwrap();
    }
    let mut s = Server::start(db);
    s.send("initialize", json!({ "protocolVersion": "2025-06-18", "clientInfo": { "name": "  " } }));
    s.ok("health_agenda_import", json!({ "deadlines": [{ "title": "Inventata", "kind": "Altro" }], "preview": false }));
    assert_eq!(dispatch(&app, "health.deadlines.list", &json!({})).unwrap()[0]["written_by"], "Client MCP");
}

#[test]
fn does_not_create_a_database() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("assente.sqlite");
    let out = Command::new(env!("CARGO_BIN_EXE_wellcraft-mcp")).args(["--db", path.to_str().unwrap()]).output().unwrap();
    assert!(!out.status.success());
    assert!(!path.exists());
}

/// Un'opzione che non esiste ferma il programma prima di aprire un archivio: quello predefinito è quello vero.
#[test]
fn an_unknown_option_opens_no_archive() {
    let home = tempfile::tempdir().unwrap();
    let dir = home.path().join("Library/Application Support/WellCraft");
    std::fs::create_dir_all(&dir).unwrap();
    let db = dir.join("wellcraft.sqlite");
    std::fs::write(&db, b"").unwrap();
    for args in [vec!["--version"], vec!["--help"], vec!["-v"], vec!["versione"], vec!["--dbb", "x"], vec!["--db"]] {
        let out = Command::new(env!("CARGO_BIN_EXE_wellcraft-mcp")).args(&args).env("HOME", home.path()).stdin(Stdio::null()).output().unwrap();
        assert!(!out.status.success(), "{args:?}");
        assert_eq!(std::fs::metadata(&db).unwrap().len(), 0, "{args:?}: archivio aperto");
        assert_eq!(std::fs::read_dir(&dir).unwrap().count(), 1, "{args:?}");
    }
}

/// Annullare una riscrittura e registrare il piano possono togliere voci del diario: serve il permesso di eliminare.
#[test]
fn what_removes_diary_entries_needs_the_permission_to_delete() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("wc.sqlite");
    let db = path.to_str().unwrap();
    let app = store::open(db).unwrap();
    let go = |c: &str, a: Value| dispatch(&app, c, &a).unwrap_or_else(|e| panic!("{c}: {} {}", e.code, e.message));
    let day = "2026-12-08";
    go("settings.set_many", json!({ "values": { "mcp.enabled": "true", "mcp.allow.nutrition": "true", "mcp.allow.nutrition.write": "true", "mcp.allow.nutrition.delete": "false" } }));
    let food = go("nutrition.foods.save", json!({ "name": "Pane inventato", "kcal": 250 }))["id"].clone();
    let other = go("nutrition.foods.save", json!({ "name": "Riso inventato", "kcal": 350 }))["id"].clone();
    let count = || go("nutrition.diary.day", json!({ "date": day })).to_string().matches("inventat").count();

    let mut whole = json!({ "date": day, "entries": [{ "food_id": food, "meal": "Pranzo", "grams": 50 }], "preview": true });
    whole["base_fingerprint"] = go("nutrition.diary.rewrite_day", whole.clone())["base_fingerprint"].clone();
    whole["preview"] = json!(false);
    let r = go("nutrition.diary.rewrite_day", whole);
    go("nutrition.diary.add", json!({ "date": day, "meal": "Cena", "items": [{ "food_id": other, "grams": 80 }] }));
    let before = count();
    let mut s = Server::start(db);
    s.send("initialize", json!({ "protocolVersion": "2025-06-18", "clientInfo": { "name": "prova" } }));
    let undo = json!({ "rewrite_id": r["rewrite_id"], "force": true, "preview": false });
    let (failed, why) = s.tool("nutrition_diary_rewrite_undo", undo.clone());
    assert!(failed && why["code"] == "not_allowed", "{why}");
    assert_eq!(count(), before, "il pasto aggiunto dopo c'è ancora");

    // Il piano: se rimette uguali le voci previste, o non ce ne sono, basta modificare. Se ne toglie una no.
    let item = |d: &str| json!({ "date": d, "meal": "Cena", "name": "Pane inventato", "food_id": food, "grams": 60 });
    let planned = |d: &str, items: Value| go("nutrition.diary.add", json!({ "date": d, "meal": "Cena", "items": items, "planned": true }));
    go("nutrition.plan.import", json!({ "author": "Prova inventata", "items": [item(day), item("2026-12-09"), item("2026-12-10"), item("2026-12-11")], "preview": false }));
    s.ok("nutrition_plan_log", json!({ "date": "2026-12-09" }));
    planned("2026-12-10", json!([{ "food_id": food, "grams": 60 }]));
    s.ok("nutrition_plan_log", json!({ "date": "2026-12-10" }));
    planned("2026-12-11", json!([{ "food_id": food, "grams": 60 }, { "food_id": food, "grams": 60 }]));
    let (failed, why) = s.tool("nutrition_plan_log", json!({ "date": "2026-12-11" }));
    assert!(failed && why["code"] == "not_allowed", "di due voci uguali ne resterebbe una: {why}");
    planned(day, json!([{ "food_id": other, "grams": 90 }]));
    let before = count();
    let (failed, why) = s.tool("nutrition_plan_log", json!({ "date": day }));
    assert!(failed && why["code"] == "not_allowed", "{why}");
    assert_eq!(count(), before, "la voce prevista c'è ancora");

    go("settings.set", json!({ "key": "mcp.allow.nutrition.delete", "value": "true" }));
    s.ok("nutrition_plan_log", json!({ "date": day }));
    s.ok("nutrition_diary_rewrite_undo", undo);
}
