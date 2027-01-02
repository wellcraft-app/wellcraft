//! Prove della credenza: lettura del testo, quantità, scalare con un pasto e convergenza fra due archivi.
//! Solo dati inventati.

use super::*;
use crate::{dispatch, store};

fn dev() -> Connection {
    store::open(":memory:").unwrap()
}
fn run(c: &Connection, cmd: &str, args: Value) -> Value {
    dispatch(c, cmd, &args).unwrap_or_else(|e| panic!("{cmd}: {} {}", e.code, e.message))
}
fn fails(c: &Connection, cmd: &str, args: Value) -> String {
    dispatch(c, cmd, &args).unwrap_err().code
}
/// Gli alimenti della persona (nella prova l'archivio parte vuoto).
fn foods(c: &Connection) {
    run(c, "nutrition.foods.save", json!({ "name": "Riso", "kcal": 360, "protein": 7, "carbs": 80, "fat": 1 }));
    run(c, "nutrition.foods.save", json!({ "name": "Uova", "kcal": 143, "protein": 12.6, "carbs": 0.7, "fat": 9.5, "portion_g": 60, "portion_name": "uovo" }));
    run(c, "nutrition.foods.set_unit", json!({ "id": 2, "unit": "pezzo", "grams": 60 }));
}
fn day() -> chrono::NaiveDate {
    chrono::NaiveDate::from_ymd_opt(2026, 12, 10).unwrap()
}
fn item(c: &Connection, name: &str) -> Value {
    run(c, "pantry.list", json!({ "date": "2026-12-10" }))["items"].as_array().unwrap().iter().find(|x| x["name"] == name).cloned().unwrap_or(Value::Null)
}
fn qty(c: &Connection, name: &str) -> f64 {
    item(c, name)["qty"].as_f64().unwrap_or(0.0)
}

#[test]
fn text_is_read_line_by_line_with_units_places_and_expiry() {
    let t = "500 g riso\n6 uova\n2 zucchine\nlatte 1,5 l scade 20/12\n1 kg di pasta\nFreezer:\npiselli surgelati 450g\n- pane\nbiscotti 300";
    let p = parse_text(t, None, day(), None).unwrap();
    let g = |i: usize, k: &str| p[i][k].clone();
    assert_eq!((g(0, "name"), g(0, "qty"), g(0, "unit")), (json!("Riso"), json!(500.0), json!("g")));
    assert_eq!((g(1, "name"), g(1, "qty"), g(1, "unit"), g(1, "place")), (json!("Uova"), json!(6.0), json!("pz"), json!("Frigo")));
    assert_eq!(g(2, "name"), json!("Zucchine"));
    assert_eq!((g(3, "name"), g(3, "qty"), g(3, "unit"), g(3, "expires")), (json!("Latte"), json!(1500.0), json!("ml"), json!("2026-12-20")));
    assert_eq!((g(4, "name"), g(4, "qty"), g(4, "unit"), g(4, "place")), (json!("Pasta"), json!(1000.0), json!("g"), json!("Dispensa")));
    assert_eq!((g(5, "name"), g(5, "qty"), g(5, "place"), g(5, "place_guessed")), (json!("Piselli surgelati"), json!(450.0), json!("Freezer"), json!(false)));
    assert_eq!((g(6, "name"), g(6, "qty")), (json!("Pane"), json!(1.0)));
    assert!(!g(6, "issues").as_array().unwrap().is_empty(), "senza quantità lo dice");
    assert_eq!((g(7, "qty"), g(7, "unit")), (json!(300.0), json!("g")));
    // scadenza già passata quest'anno → l'anno dopo
    assert_eq!(parse_text("yogurt 2 scade 5/1", None, day(), None).unwrap()[0]["expires"], "2027-01-05");
    // il 29 febbraio che quest'anno non c'è: vale se c'è il prossimo
    let on = |y: i32| chrono::NaiveDate::from_ymd_opt(y, 1, 1).unwrap();
    for (year, want) in [(2027, json!("2028-02-29")), (2028, json!("2028-02-29")), (2029, json!(null))] {
        assert_eq!(parse_text("yogurt 2 scade 29/02", None, on(year), None).unwrap()[0]["expires"], want, "{year}");
    }
}

#[test]
fn thousands_in_text_and_shopping_follow_the_language() {
    let c = dev();
    for (t, it, en, none) in [("1.500 g farro", 1500.0, 1.5, 1.5), ("farro 1,500 g", 1.5, 1500.0, 1.5), ("1,5 kg farro", 1500.0, 1500.0, 1500.0), ("1.500g farro scade 20/12", 1500.0, 1.5, 1.5)] {
        let read = |lang: Value| {
            let x = run(&c, "pantry.parse", json!({ "text": t, "date": "2026-12-10", "lang": lang }))["items"][0].clone();
            assert_eq!(x["raw"], t, "il testo resta com'è scritto");
            x["qty"].as_f64().unwrap()
        };
        assert_eq!((read(json!("it")), read(json!("en")), read(Value::Null)), (it, en, none), "{t}");
    }
    run(&c, "pantry.add_text", json!({ "text": "1.500 g farro", "date": "2026-12-10", "preview": false, "lang": "it" }));
    assert_eq!(qty(&c, "Farro"), 1500.0);
    run(&c, "nutrition.shopping.add", json!({ "name": "Orzo inventato", "quantity": "1.500 g" }));
    run(&c, "nutrition.shopping.check", json!({ "name": "orzo inventato", "checked": true }));
    for (lang, want) in [(json!("it"), 1500.0), (json!("en"), 1.5), (Value::Null, 1.5)] {
        let r = run(&c, "pantry.from_shopping", json!({ "date": "2026-12-10", "to": "2026-12-16", "preview": true, "lang": lang }));
        let x = r["items"].as_array().unwrap().iter().find(|x| x["name"] == "Orzo inventato").unwrap();
        assert_eq!(x["qty"], want, "{lang}");
    }
}

#[test]
fn text_is_read_in_english_too() {
    // Le stesse parole dell'esempio mostrato con l'app in inglese.
    let p = parse_text("500 g rice\n6 eggs\nFridge:\nmilk 1.5 l\nyogurt 4 expires 18/12\nCupboard: 2 cans of beans", None, day(), None).unwrap();
    let g = |i: usize, k: &str| p[i][k].clone();
    assert_eq!((g(0, "name"), g(0, "qty"), g(0, "unit")), (json!("Rice"), json!(500.0), json!("g")));
    assert_eq!((g(1, "name"), g(1, "qty"), g(1, "unit")), (json!("Eggs"), json!(6.0), json!("pz")));
    assert_eq!((g(2, "name"), g(2, "qty"), g(2, "place")), (json!("Milk"), json!(1500.0), json!("Frigo")));
    assert_eq!((g(3, "name"), g(3, "qty"), g(3, "expires")), (json!("Yogurt"), json!(4.0), json!("2026-12-18")));
    assert_eq!((g(4, "name"), g(4, "qty"), g(4, "place")), (json!("Beans"), json!(2.0), json!("Dispensa")));
}

#[test]
fn add_merges_same_food_and_keeps_every_move() {
    let c = dev();
    // senza preview:false il blocco non scrive
    let p = run(&c, "pantry.add_text", json!({ "text": "500 g riso\n6 uova" }));
    assert_eq!((p["preview"].clone(), qty(&c, "Riso")), (json!(true), 0.0));
    run(&c, "pantry.add_text", json!({ "text": "500 g riso\n6 uova", "preview": false }));
    run(&c, "pantry.add", json!({ "place": "Dispensa", "name": "riso", "qty": 250, "unit": "g", "expires": "2027-01-01" }));
    let riso = item(&c, "Riso");
    assert_eq!((riso["qty"].clone(), riso["expires"].clone()), (json!(750.0), json!("2027-01-01")));
    assert_eq!(run(&c, "pantry.list", json!({ "place": "Frigo" }))["items"].as_array().unwrap().len(), 1);
    // correzione: ne ho 300
    let r = run(&c, "pantry.adjust", json!({ "id": riso["id"], "set": 300 }));
    assert_eq!((r["before"].clone(), r["after"].clone(), r["delta"].clone()), (json!(750.0), json!(300.0), json!(-450.0)));
    assert_eq!(qty(&c, "Riso"), 300.0);
    assert_eq!(fails(&c, "pantry.adjust", json!({ "id": riso["id"], "delta": -301 })), "invalid_argument");
    assert_eq!(fails(&c, "pantry.add", json!({ "place": "Cantina", "name": "x", "qty": 1 })), "invalid_argument");
    assert_eq!(fails(&c, "pantry.add", json!({ "place": "Frigo", "name": "x", "qty": 0 })), "invalid_argument");
    // finito: non compare, ma si ritrova con empty
    run(&c, "pantry.adjust", json!({ "id": riso["id"], "set": 0 }));
    assert!(item(&c, "Riso").is_null());
    assert_eq!(run(&c, "pantry.list", json!({ "empty": true }))["items"].as_array().unwrap().len(), 2);
}

#[test]
fn cooking_asks_first_and_then_updates_diary_and_pantry_together() {
    let c = dev();
    foods(&c);
    run(&c, "pantry.add_text", json!({ "text": "500 g riso\n6 uova\n2 zucchine", "preview": false }));
    let args = |preview: bool| {
        json!({ "date": "2026-12-10", "meal": "Cena", "preview": preview,
                "items": [{ "name": "riso", "grams": 80 }, { "name": "uova", "unit": "pezzo", "amount": 2 }] })
    };
    let p = run(&c, "pantry.log_meal", args(true));
    assert_eq!((p["saved"].clone(), p["ready"].clone()), (json!(false), json!(true)), "{p}");
    assert_eq!(p["pantry"][0]["moves"][0]["delta"], -80.0);
    assert_eq!(p["pantry"][1]["moves"][0]["delta"], -2.0);
    assert_eq!((qty(&c, "Riso"), qty(&c, "Uova")), (500.0, 6.0), "l'anteprima non scrive");
    assert_eq!(run(&c, "nutrition.diary.day", json!({ "date": "2026-12-10" }))["meals"].to_string().matches("Riso").count(), 0);
    run(&c, "pantry.log_meal", args(false));
    assert_eq!((qty(&c, "Riso"), qty(&c, "Uova"), qty(&c, "Zucchine")), (420.0, 4.0, 2.0));
    assert!(run(&c, "nutrition.diary.day", json!({ "date": "2026-12-10" }))["meals"].to_string().contains("Uova"));
    // senza scalare: solo il diario
    let mut keep = args(false);
    keep["scale"] = json!(false);
    run(&c, "pantry.log_meal", keep);
    assert_eq!(qty(&c, "Riso"), 420.0);
}

#[test]
fn consuming_more_than_there_is_says_so_and_unknown_food_is_not_invented() {
    let c = dev();
    run(&c, "pantry.add_text", json!({ "text": "100 g riso", "preview": false }));
    let r = run(&c, "pantry.consume", json!({ "items": [{ "name": "riso", "grams": 150 }, { "name": "lenticchie", "grams": 50 }], "preview": false }));
    assert_eq!((r["items"][0]["status"].clone(), r["items"][0]["missing"].clone()), (json!("short"), json!(50.0)));
    assert_eq!(r["items"][1]["status"], "not_found");
    assert_eq!(qty(&c, "Riso"), 0.0);
}

#[test]
fn units_convert_through_the_food_when_it_knows_the_weight() {
    let c = dev();
    foods(&c);
    // le uova sono in pezzi; il diario le registra in grammi (60 g a uovo)
    run(&c, "pantry.add_text", json!({ "text": "6 uova", "preview": false }));
    let r = run(&c, "pantry.consume", json!({ "items": [{ "name": "uova", "grams": 120 }], "preview": false }));
    assert_eq!(r["items"][0]["status"], "ok", "{r}");
    assert_eq!(qty(&c, "Uova"), 4.0);
    // una pasta senza alimento collegato non si converte da pezzi a grammi
    run(&c, "pantry.add", json!({ "place": "Dispensa", "name": "Biscotti strani", "qty": 3, "unit": "pz" }));
    let r = run(&c, "pantry.consume", json!({ "items": [{ "name": "biscotti strani", "grams": 30 }], "preview": false }));
    assert_eq!(r["items"][0]["status"], "no_conversion");
    assert_eq!(qty(&c, "Biscotti strani"), 3.0);
}

#[test]
fn what_expires_first_is_used_first() {
    let c = dev();
    run(&c, "pantry.add", json!({ "place": "Frigo", "name": "Latte", "qty": 500, "unit": "ml", "expires": "2026-12-20" }));
    run(&c, "pantry.add", json!({ "place": "Dispensa", "name": "Latte", "qty": 1000, "unit": "ml", "expires": "2026-12-12" }));
    let r = run(&c, "pantry.consume", json!({ "items": [{ "name": "latte", "amount": 1200, "unit": "ml" }], "preview": true }));
    let m = r["items"][0]["moves"].as_array().unwrap();
    assert_eq!((m[0]["place"].clone(), m[0]["delta"].clone(), m[1]["delta"].clone()), (json!("Dispensa"), json!(-1000.0), json!(-200.0)));
    let soon = run(&c, "pantry.list", json!({ "date": "2026-12-10", "expiring_within": 3 }));
    assert_eq!(soon["items"].as_array().unwrap().len(), 1);
    assert_eq!(soon["items"][0]["days_left"], 2);
}

#[test]
fn checked_shopping_goes_to_the_pantry_once() {
    let c = dev();
    run(&c, "nutrition.shopping.add", json!({ "name": "Biscotti", "quantity": "2 confezioni" }));
    run(&c, "nutrition.shopping.add", json!({ "name": "Farro", "quantity": "500 g" }));
    run(&c, "nutrition.shopping.check", json!({ "name": "biscotti", "checked": true }));
    run(&c, "nutrition.shopping.check", json!({ "name": "farro", "checked": true }));
    let p = run(&c, "pantry.from_shopping", json!({ "date": "2026-12-10" }));
    assert_eq!((p["preview"].clone(), qty(&c, "Farro")), (json!(true), 0.0));
    run(&c, "pantry.from_shopping", json!({ "date": "2026-12-10", "preview": false }));
    assert_eq!((qty(&c, "Biscotti"), qty(&c, "Farro")), (2.0, 500.0));
    // seconda volta: già passate, niente doppioni
    let again = run(&c, "pantry.from_shopping", json!({ "date": "2026-12-11", "preview": false }));
    assert!(again["items"].as_array().unwrap().iter().all(|x| x["already"] == true));
    assert_eq!(qty(&c, "Farro"), 500.0);
}

// ---------- Due archivi ----------

fn sync_pair(a: &Connection, b: &Connection) {
    let pa = run(a, "sync.export_since", json!({ "since": 0 }));
    let pb = run(b, "sync.export_since", json!({ "since": 0 }));
    run(a, "sync.apply", json!({ "packet": pb }));
    run(b, "sync.apply", json!({ "packet": pa }));
}

fn same_pantry(a: &Connection, b: &Connection) {
    let strip = |c: &Connection| -> Vec<(String, String, f64)> {
        let mut v: Vec<_> = run(c, "pantry.list", json!({ "empty": true }))["items"]
            .as_array()
            .unwrap()
            .iter()
            .map(|x| (x["name"].as_str().unwrap().to_string(), x["place"].as_str().unwrap().to_string(), x["qty"].as_f64().unwrap()))
            .collect();
        v.sort_by(|p, q| p.partial_cmp(q).unwrap());
        v
    };
    assert_eq!(strip(a), strip(b));
}

#[test]
fn two_devices_consuming_at_the_same_time_both_count() {
    let (a, b) = (dev(), dev());
    run(&a, "pantry.add_text", json!({ "text": "500 g riso\n6 uova", "preview": false }));
    sync_pair(&a, &b);
    same_pantry(&a, &b);
    assert_eq!(qty(&b, "Riso"), 500.0);
    // offline: A cucina 100 g, B ne usa 150 g e corregge le uova
    run(&a, "pantry.consume", json!({ "items": [{ "name": "riso", "grams": 100 }], "preview": false }));
    run(&b, "pantry.consume", json!({ "items": [{ "name": "riso", "grams": 150 }], "preview": false }));
    run(&b, "pantry.adjust", json!({ "id": item(&b, "Uova")["id"], "delta": -1 }));
    sync_pair(&a, &b);
    sync_pair(&a, &b);
    same_pantry(&a, &b);
    assert_eq!((qty(&a, "Riso"), qty(&b, "Riso")), (250.0, 250.0));
    assert_eq!((qty(&a, "Uova"), qty(&b, "Uova")), (5.0, 5.0));
}

#[test]
fn same_food_added_on_two_devices_is_shown_once_and_summed() {
    let (a, b) = (dev(), dev());
    run(&a, "pantry.add", json!({ "place": "Frigo", "name": "Yogurt", "qty": 4, "unit": "pz", "expires": "2026-12-18" }));
    run(&b, "pantry.add", json!({ "place": "Frigo", "name": "yogurt", "qty": 2, "unit": "pz", "expires": "2026-12-15" }));
    sync_pair(&a, &b);
    sync_pair(&a, &b);
    same_pantry(&a, &b);
    let y = item(&a, "Yogurt");
    assert_eq!((y["qty"].clone(), y["expires"].clone(), y["ids"].as_array().unwrap().len()), (json!(6.0), json!("2026-12-15"), 2));
    // una correzione sulla somma mostrata vale sulla somma
    run(&a, "pantry.adjust", json!({ "id": y["id"], "set": 5 }));
    sync_pair(&a, &b);
    assert_eq!((qty(&a, "Yogurt"), qty(&b, "Yogurt")), (5.0, 5.0));
}

#[test]
fn pantry_is_exported_and_summarised() {
    let c = dev();
    run(&c, "system.load_demo", json!({}));
    assert!(qty(&c, "Riso") > 0.0);
    let s = run(&c, "system.summaries", json!({ "date": today() }));
    assert!(s["pantry"]["items"].as_i64().unwrap() >= 6);
    let dump = run(&c, "system.export_all", json!({}));
    assert!(dump["tables"]["pantry_items"].as_array().is_some_and(|l| !l.is_empty()));
    assert!(dump["tables"]["pantry_moves"].as_array().is_some_and(|l| !l.is_empty()));
}

#[test]
fn meals_already_logged_are_offered_once_and_never_scaled_silently() {
    let c = dev();
    foods(&c);
    run(&c, "pantry.add_text", json!({ "text": "500 g riso\n6 uova", "preview": false }));
    run(&c, "nutrition.diary.add", json!({ "date": "2026-12-10", "meal": "Cena", "items": [{ "food_id": 1, "grams": 80 }, { "food_id": 2, "grams": 120 }] }));
    // un pasto solo previsto non conta
    run(&c, "nutrition.diary.add", json!({ "date": "2026-12-10", "meal": "Pranzo", "planned": true, "items": [{ "food_id": 1, "grams": 90 }] }));
    let p = run(&c, "pantry.pending", json!({ "date": "2026-12-10" }));
    assert_eq!(p["items"].as_array().unwrap().len(), 2, "{p}");
    assert_eq!(qty(&c, "Riso"), 500.0, "proporre non scrive");
    let r = run(&c, "pantry.apply_pending", json!({ "date": "2026-12-10", "preview": true }));
    assert_eq!(r["saved"], false);
    assert_eq!(qty(&c, "Riso"), 500.0);
    // si scala il riso, le uova si scartano
    let riso_key = p["items"].as_array().unwrap().iter().find(|x| x["name"] == "Riso").unwrap()["key"].clone();
    let uova_key = p["items"].as_array().unwrap().iter().find(|x| x["name"] == "Uova").unwrap()["key"].clone();
    run(&c, "pantry.apply_pending", json!({ "date": "2026-12-10", "keys": [riso_key], "preview": false }));
    run(&c, "pantry.apply_pending", json!({ "date": "2026-12-10", "keys": [uova_key], "skip": true, "preview": false }));
    assert_eq!((qty(&c, "Riso"), qty(&c, "Uova")), (420.0, 6.0));
    assert!(run(&c, "pantry.pending", json!({ "date": "2026-12-10" }))["items"].as_array().unwrap().is_empty(), "non si ripropone");
}

#[test]
fn shopping_says_where_each_item_comes_from_and_what_is_at_home() {
    let c = dev();
    foods(&c);
    run(&c, "pantry.add_text", json!({ "text": "200 g riso", "preview": false }));
    run(&c, "nutrition.diary.add", json!({ "date": "2026-12-11", "meal": "Cena", "planned": true, "items": [{ "food_id": 1, "grams": 90 }] }));
    run(&c, "nutrition.shopping.add", json!({ "name": "Detersivo", "quantity": "1" }));
    let l = run(&c, "pantry.shopping", json!({ "from": "2026-12-10", "to": "2026-12-14" }));
    let find = |n: &str| l["items"].as_array().unwrap().iter().find(|x| x["name"] == n).cloned().unwrap();
    assert_eq!(find("Riso")["sources"], json!(["Pasti previsti"]));
    assert_eq!(find("Riso")["in_pantry"][0]["qty"], 200.0);
    assert_eq!(find("Detersivo")["sources"], json!(["Scritto da te"]));
}

// ---------- Disponibile, riservato, cotto e meal-prep (dati inventati) ----------

fn buckets(c: &Connection, name: &str) -> (f64, f64, f64, f64) {
    // Crudo in dispensa e cotto in frigo sono due righe dello stesso alimento.
    let list = run(c, "pantry.list", json!({ "date": "2026-12-10" }));
    let sum = |k: &str| list["items"].as_array().unwrap().iter().filter(|x| x["name"] == name).map(|x| x[k].as_f64().unwrap_or(0.0)).sum::<f64>();
    (sum("qty"), sum("available"), sum("reserved"), sum("cooked"))
}

#[test]
fn reserving_moves_between_buckets_without_changing_the_total() {
    let c = dev();
    run(
        &c,
        "pantry.add_text",
        json!({ "text": "500 g riso\n370 g pollo", "preview": false }),
    );
    // anteprima: non scrive
    let p = run(
        &c,
        "pantry.reserve",
        json!({ "key": "pranzo-giovedi-1", "label": "Pranzo di giovedì",
        "for_date": "2026-12-17", "items": [{ "name": "riso", "grams": 120 }, { "name": "pollo", "grams": 185 }] }),
    );
    assert_eq!(
        (p["preview"].clone(), p["ready"].clone()),
        (json!(true), json!(true)),
        "{p}"
    );
    assert_eq!(buckets(&c, "Riso"), (500.0, 500.0, 0.0, 0.0));
    let r = run(
        &c,
        "pantry.reserve",
        json!({ "key": "pranzo-giovedi-1", "label": "Pranzo di giovedì",
        "for_date": "2026-12-17", "preview": false,
        "items": [{ "name": "riso", "grams": 120 }, { "name": "pollo", "grams": 185 }] }),
    );
    assert_eq!(r["saved"], true, "{r}");
    assert_eq!(buckets(&c, "Riso"), (500.0, 380.0, 120.0, 0.0));
    assert_eq!(buckets(&c, "Pollo"), (370.0, 185.0, 185.0, 0.0));
    // stessa chiave: non riserva due volte
    let again = run(
        &c,
        "pantry.reserve",
        json!({ "key": "pranzo-giovedi-1", "preview": false,
        "items": [{ "name": "riso", "grams": 120 }] }),
    );
    assert_eq!(again["already"], true);
    assert_eq!(buckets(&c, "Riso"), (500.0, 380.0, 120.0, 0.0));
    // il consumo normale prende solo dal disponibile e dice che il resto è riservato
    let short = run(
        &c,
        "pantry.consume",
        json!({ "items": [{ "name": "riso", "grams": 450 }], "preview": true }),
    );
    assert_eq!(short["items"][0]["status"], "short", "{short}");
    assert_eq!(short["items"][0]["missing"], 70.0);
    // il riservato senza chiave non si spende
    assert_eq!(
        fails(
            &c,
            "pantry.consume",
            json!({ "items": [{ "name": "riso", "grams": 10, "bucket": "reserved" }], "preview": false })
        ),
        "invalid_argument"
    );
    // rilascio parziale, poi consumo del resto della riserva
    let riso_id = item(&c, "Riso")["id"].clone();
    run(
        &c,
        "pantry.release",
        json!({ "key": "pranzo-giovedi-1", "preview": false,
        "items": [{ "item_id": riso_id, "amount": 20 }] }),
    );
    assert_eq!(buckets(&c, "Riso"), (500.0, 400.0, 100.0, 0.0));
    run(
        &c,
        "pantry.consume_reserved",
        json!({ "key": "pranzo-giovedi-1", "preview": false }),
    );
    assert_eq!(buckets(&c, "Riso"), (400.0, 400.0, 0.0, 0.0));
    assert_eq!(buckets(&c, "Pollo"), (185.0, 185.0, 0.0, 0.0));
    let list = run(&c, "pantry.reservations", json!({ "status": "done" }));
    assert_eq!(list["reservations"].as_array().unwrap().len(), 1);
    // rilasciare di nuovo non crea quantità dal nulla
    let again = run(
        &c,
        "pantry.release",
        json!({ "key": "pranzo-giovedi-1", "preview": false }),
    );
    assert_eq!(again["already"], true);
    assert_eq!(buckets(&c, "Riso"), (400.0, 400.0, 0.0, 0.0));
}

#[test]
fn reserving_more_than_available_writes_nothing_and_adjust_respects_reserved() {
    let c = dev();
    run(
        &c,
        "pantry.add_text",
        json!({ "text": "200 g riso", "preview": false }),
    );
    let r = run(
        &c,
        "pantry.reserve",
        json!({ "key": "troppo-riso-01", "preview": false,
        "items": [{ "name": "riso", "grams": 250 }] }),
    );
    assert_eq!(
        (r["ready"].clone(), r["saved"].clone()),
        (json!(false), json!(false)),
        "{r}"
    );
    assert_eq!(buckets(&c, "Riso"), (200.0, 200.0, 0.0, 0.0));
    run(
        &c,
        "pantry.reserve",
        json!({ "key": "cena-venerdi-01", "preview": false,
        "items": [{ "name": "riso", "grams": 150 }] }),
    );
    // «ne ho 100 in tutto» toccherebbe il riservato: si rifiuta e si spiega
    let id = item(&c, "Riso")["id"].clone();
    assert_eq!(
        fails(&c, "pantry.adjust", json!({ "id": id, "set": 100 })),
        "invalid_argument"
    );
    // correggere il disponibile sì: totale 180 = 30 liberi + 150 riservati
    let a = run(&c, "pantry.adjust", json!({ "id": id, "set": 180 }));
    assert_eq!(a["available_after"], 30.0, "{a}");
    assert_eq!(buckets(&c, "Riso"), (180.0, 30.0, 150.0, 0.0));
}

#[test]
fn meal_prep_batch_scales_ingredients_once_and_portions_afterwards() {
    let c = dev();
    run(
        &c,
        "pantry.add_text",
        json!({ "text": "700 g riso\n740 g pollo\n400 g zucchine", "preview": false }),
    );
    run(
        &c,
        "pantry.reserve",
        json!({ "key": "prep-domenica-1", "label": "Meal-prep domenica",
        "for_date": "2026-12-13", "preview": false,
        "items": [{ "name": "riso", "grams": 353 }, { "name": "pollo", "grams": 370 }] }),
    );
    let cook = json!({ "name": "Pollo e riso", "portions": 4, "place": "Freezer",
        "prepared_on": "2026-12-13", "expires": "2027-01-13", "key": "batch-prep-0001",
        "items": [{ "name": "riso", "grams": 353, "reservation_key": "prep-domenica-1" },
                  { "name": "pollo", "grams": 370, "reservation_key": "prep-domenica-1" },
                  { "name": "zucchine", "grams": 200 }] });
    let mut preview = cook.clone();
    preview["preview"] = json!(true);
    let p = run(&c, "pantry.cook", preview);
    assert_eq!(
        (p["ready"].clone(), p["saved"].clone()),
        (json!(true), json!(false)),
        "{p}"
    );
    assert_eq!(
        buckets(&c, "Riso"),
        (700.0, 347.0, 353.0, 0.0),
        "l'anteprima non cucina"
    );
    let mut commit = cook.clone();
    commit["preview"] = json!(false);
    let r = run(&c, "pantry.cook", commit.clone());
    assert_eq!(r["saved"], true, "{r}");
    let batch_id = r["batch"]["id"].clone();
    assert_eq!(buckets(&c, "Riso"), (347.0, 347.0, 0.0, 0.0));
    assert_eq!(buckets(&c, "Pollo"), (370.0, 370.0, 0.0, 0.0));
    assert_eq!(buckets(&c, "Zucchine"), (200.0, 200.0, 0.0, 0.0));
    // stessa chiave: non cucina due volte
    let again = run(&c, "pantry.cook", commit);
    assert_eq!(again["already"], true);
    assert_eq!(buckets(&c, "Riso"), (347.0, 347.0, 0.0, 0.0));
    // scongelare: freezer → frigo, scadenza più vicina
    run(
        &c,
        "pantry.batch.set",
        json!({ "id": batch_id, "place": "Frigo",
        "expires": "2026-12-16", "date": "2026-12-14", "preview": false }),
    );
    let list = run(&c, "pantry.batches", json!({ "date": "2026-12-14" }));
    let b = &list["batches"][0];
    assert_eq!(
        (
            b["place"].clone(),
            b["remaining"].clone(),
            b["status"].clone(),
            b["days_left"].clone()
        ),
        (json!("Frigo"), json!(4.0), json!("active"), json!(2)),
        "{b}"
    );
    assert_eq!(b["ingredients"].as_array().unwrap().len(), 3);
    // mangiare due porzioni scala solo il batch, mai di nuovo gli ingredienti
    run(
        &c,
        "pantry.batch.consume",
        json!({ "id": batch_id, "portions": 2, "preview": false }),
    );
    assert_eq!(buckets(&c, "Riso"), (347.0, 347.0, 0.0, 0.0));
    assert_eq!(buckets(&c, "Pollo"), (370.0, 370.0, 0.0, 0.0));
    // scaduto si vede; buttare il resto chiude il batch
    let expired = run(
        &c,
        "pantry.batches",
        json!({ "date": "2026-12-20", "status": "expired" }),
    );
    assert_eq!(expired["batches"][0]["remaining"], 2.0);
    run(
        &c,
        "pantry.batch.discard",
        json!({ "id": batch_id, "preview": false }),
    );
    let done = run(
        &c,
        "pantry.batches",
        json!({ "date": "2026-12-20", "status": "discarded" }),
    );
    assert_eq!(done["batches"][0]["remaining"], 0.0);
    assert_eq!(
        fails(
            &c,
            "pantry.batch.consume",
            json!({ "id": batch_id, "portions": 1, "preview": false })
        ),
        "invalid_argument"
    );
}

#[test]
fn cooking_a_single_food_uses_the_cooked_bucket_with_yield() {
    let c = dev();
    run(
        &c,
        "pantry.add_text",
        json!({ "text": "500 g riso", "preview": false }),
    );
    let r = run(
        &c,
        "pantry.cook_item",
        json!({ "name": "riso", "grams": 100,
        "cooked_qty": 260, "expires": "2026-12-14", "preview": false }),
    );
    assert_eq!(r["saved"], true, "{r}");
    // il crudo in dispensa cala; il cotto sta in frigo, secchio cooked
    assert_eq!(buckets(&c, "Riso"), (660.0, 400.0, 0.0, 260.0));
    run(
        &c,
        "pantry.consume",
        json!({ "items": [{ "name": "riso", "grams": 130, "bucket": "cooked" }], "preview": false }),
    );
    assert_eq!(buckets(&c, "Riso"), (530.0, 400.0, 0.0, 130.0));
    // caricare riservato a mano è rifiutato
    assert_eq!(
        fails(
            &c,
            "pantry.add",
            json!({ "place": "Frigo", "name": "Pollo", "qty": 100, "bucket": "reserved" })
        ),
        "invalid_argument"
    );
}

#[test]
fn cooking_from_two_rows_yields_the_whole_amount() {
    let c = dev();
    for (place, qty) in [("Dispensa", 60), ("Freezer", 60)] {
        run(&c, "pantry.add", json!({ "place": place, "name": "Riso", "qty": qty, "unit": "g" }));
    }
    let r = run(&c, "pantry.cook_item", json!({ "name": "riso", "grams": 100, "preview": false }));
    assert_eq!(r["saved"], true, "{r}");
    assert_eq!(buckets(&c, "Riso"), (120.0, 20.0, 0.0, 100.0));
}

#[test]
fn logging_a_reserved_meal_scales_the_reservation_not_the_available() {
    let c = dev();
    foods(&c);
    run(
        &c,
        "pantry.add_text",
        json!({ "text": "500 g riso\n6 uova", "preview": false }),
    );
    run(
        &c,
        "pantry.reserve",
        json!({ "key": "cena-martedi-01", "for_date": "2026-12-10",
        "preview": false, "items": [{ "name": "riso", "grams": 80 }, { "name": "uova", "amount": 2, "unit": "pz" }] }),
    );
    let r = run(
        &c,
        "pantry.log_meal",
        json!({ "date": "2026-12-10", "meal": "Cena",
        "reservation_key": "cena-martedi-01", "preview": false,
        "items": [{ "name": "riso", "grams": 80 }, { "name": "uova", "unit": "pezzo", "amount": 2 }] }),
    );
    assert_eq!(r["saved"], true, "{r}");
    assert_eq!(buckets(&c, "Riso"), (420.0, 420.0, 0.0, 0.0));
    assert_eq!(buckets(&c, "Uova"), (4.0, 4.0, 0.0, 0.0));
}

#[test]
fn reservations_and_batches_converge_between_two_devices() {
    let (a, b) = (dev(), dev());
    run(
        &a,
        "pantry.add_text",
        json!({ "text": "500 g riso", "preview": false }),
    );
    sync_pair(&a, &b);
    run(
        &a,
        "pantry.reserve",
        json!({ "key": "pranzo-sync-001", "preview": false,
        "items": [{ "name": "riso", "grams": 200 }] }),
    );
    sync_pair(&a, &b);
    sync_pair(&a, &b);
    assert_eq!(buckets(&b, "Riso"), (500.0, 300.0, 200.0, 0.0));
    // B cucina da quella riserva; A intanto consuma dal disponibile
    run(
        &b,
        "pantry.cook",
        json!({ "name": "Riso cotto", "portions": 2, "key": "batch-sync-0001",
        "preview": false, "items": [{ "name": "riso", "grams": 200, "reservation_key": "pranzo-sync-001" }] }),
    );
    run(
        &a,
        "pantry.consume",
        json!({ "items": [{ "name": "riso", "grams": 50 }], "preview": false }),
    );
    sync_pair(&a, &b);
    sync_pair(&a, &b);
    assert_eq!(buckets(&a, "Riso"), (250.0, 250.0, 0.0, 0.0));
    assert_eq!(buckets(&b, "Riso"), (250.0, 250.0, 0.0, 0.0));
    let batches = run(&a, "pantry.batches", json!({}));
    assert_eq!(batches["batches"][0]["remaining"], 2.0, "{batches}");
    run(
        &a,
        "pantry.batch.consume",
        json!({ "id": batches["batches"][0]["id"], "portions": 1, "preview": false }),
    );
    sync_pair(&a, &b);
    assert_eq!(
        run(&b, "pantry.batches", json!({}))["batches"][0]["remaining"],
        1.0
    );
}

#[test]
fn batch_delete_goes_through_trash_and_restores() {
    let c = dev();
    run(
        &c,
        "pantry.add_text",
        json!({ "text": "300 g riso", "preview": false }),
    );
    let r = run(
        &c,
        "pantry.cook",
        json!({ "name": "Riso cotto", "portions": 3,
        "preview": false, "items": [{ "name": "riso", "grams": 300 }] }),
    );
    let id = r["batch"]["id"].clone();
    let p = run(
        &c,
        "trash.delete",
        json!({ "cmd": "pantry.batch.remove",
        "args": { "id": id }, "client": "prova", "preview": true }),
    );
    assert_eq!(p["preview"], true, "{p}");
    let d = run(
        &c,
        "trash.delete",
        json!({ "cmd": "pantry.batch.remove",
        "args": { "id": id }, "client": "prova", "preview": false }),
    );
    assert!(run(&c, "pantry.batches", json!({}))["batches"]
        .as_array()
        .unwrap()
        .is_empty());
    run(&c, "trash.restore", json!({ "id": d["trash_id"] }));
    let back = run(&c, "pantry.batches", json!({}));
    assert_eq!(back["batches"][0]["remaining"], 3.0, "{back}");
    assert_eq!(back["batches"][0]["ingredients"][0]["qty"], 300.0);
}

#[test]
fn pantry_buckets_and_batches_are_exported_and_summarised() {
    let c = dev();
    run(&c, "system.load_demo", json!({}));
    // demo: 100 g di riso riservati su 500, un batch da 4 porzioni
    assert_eq!(buckets(&c, "Riso"), (500.0, 400.0, 100.0, 0.0));
    let s = run(&c, "system.summaries", json!({ "date": today() }));
    assert_eq!(s["pantry"]["reserved"], 1, "{s}");
    assert_eq!(s["pantry"]["batches"], 1, "{s}");
    let dump = run(&c, "system.export_all", json!({}));
    for t in [
        "pantry_reservations",
        "pantry_batches",
        "pantry_batch_moves",
        "pantry_batch_items",
    ] {
        assert!(
            dump["tables"][t].as_array().is_some_and(|l| !l.is_empty()),
            "{t}"
        );
    }
    assert!(dump["tables"]["pantry_moves"]
        .as_array()
        .unwrap()
        .iter()
        .any(|m| m["bucket"] == "reserved"));
    // giro completo: importare l'esportazione ritrova riserva e batch
    run(&c, "system.reset_all", json!({}));
    run(&c, "system.import_all", dump);
    assert_eq!(buckets(&c, "Riso"), (500.0, 400.0, 100.0, 0.0));
    assert_eq!(
        run(&c, "pantry.batches", json!({}))["batches"][0]["remaining"],
        4.0
    );
}

/// Quantità che l'arrotondamento a tre decimali porterebbe a zero: rifiutate con un errore, mai «salvato» senza movimento.
#[test]
fn quantities_that_round_to_zero_are_refused() {
    let c = dev();
    assert_eq!(fails(&c, "pantry.add", json!({ "place": "Frigo", "name": "Sale", "qty": 0.0004, "unit": "g" })), "invalid_argument");
    run(&c, "pantry.add", json!({ "place": "Dispensa", "name": "Riso", "qty": 500, "unit": "g" }));
    assert_eq!(fails(&c, "pantry.consume", json!({ "items": [{ "name": "riso", "grams": 0.0004 }], "preview": false })), "invalid_argument");
    assert_eq!(fails(&c, "pantry.cook", json!({ "name": "Riso bollito", "portions": 0.0004, "items": [{ "name": "riso", "grams": 100 }], "preview": false })), "invalid_argument");
    let r = run(&c, "pantry.cook", json!({ "name": "Riso bollito", "portions": 2, "items": [{ "name": "riso", "grams": 100 }], "preview": false }));
    assert_eq!(r["saved"], true, "{r}");
    assert_eq!(fails(&c, "pantry.batch.consume", json!({ "id": r["batch"]["id"], "portions": 0.0004, "preview": false })), "invalid_argument");
}

/// Punto 12 della revisione del 28/12: «Elimina» toglieva una sola delle righe che l'elenco mostra unite.
#[test]
fn removing_an_item_removes_every_joined_row_and_undo_brings_them_back() {
    let (a, b) = (dev(), dev());
    for c in [&a, &b] {
        run(c, "pantry.add", json!({ "place": "Dispensa", "name": "Riso", "qty": 300, "unit": "g" }));
    }
    sync_pair(&a, &b);
    sync_pair(&a, &b);
    let it = item(&a, "Riso");
    assert_eq!((it["ids"].as_array().unwrap().len(), it["qty"].as_f64()), (2, Some(600.0)), "due dispositivi, una voce sola");
    let gone = run(&a, "trash.delete", json!({ "cmd": "pantry.remove", "args": { "id": it["id"] }, "client": "", "preview": false }));
    assert!(item(&a, "Riso").is_null(), "non ne resta metà: {}", item(&a, "Riso"));
    run(&a, "trash.restore", json!({ "id": gone["trash_id"] }));
    assert_eq!(qty(&a, "Riso"), 600.0, "«Annulla» rimette tutta la quantità");
}

/// Due righe uguali, come le lasciano due dispositivi.
fn twins(c: &Connection, each: f64) -> i64 {
    for n in ["Farro", "Farro gemello"] {
        run(c, "pantry.add", json!({ "place": "Dispensa", "name": n, "qty": each, "unit": "g" }));
    }
    c.execute("UPDATE pantry_items SET name = 'Farro' WHERE name = 'Farro gemello'", []).unwrap();
    item(c, "Farro")["id"].as_i64().unwrap()
}
fn lowest(c: &Connection) -> f64 {
    c.query_row("SELECT MIN(q) FROM (SELECT SUM(delta) AS q FROM pantry_moves GROUP BY item_id)", [], |r| r.get(0)).unwrap()
}

#[test]
fn a_correction_never_sends_one_of_the_equal_rows_below_zero() {
    let c = dev();
    let id = twins(&c, 300.0);
    let r = run(&c, "pantry.adjust", json!({ "id": id, "set": 100 }));
    assert_eq!((r["before"].as_f64(), r["after"].as_f64(), qty(&c, "Farro")), (Some(600.0), Some(100.0), 100.0));
    assert_eq!(lowest(&c), 0.0);
    run(&c, "pantry.adjust", json!({ "id": id, "delta": 50 }));
    assert_eq!(qty(&c, "Farro"), 150.0);
}

#[test]
fn moving_an_item_moves_all_of_it_or_nothing() {
    let c = dev();
    let id = twins(&c, 300.0);
    assert!(fails(&c, "pantry.set", json!({ "id": id, "place": "Frigo", "expires": "2027-02-30" })) != "");
    assert_eq!(item(&c, "Farro")["place"], "Dispensa", "un errore non lascia metà della modifica");
    let r = run(&c, "pantry.set", json!({ "id": id, "place": "Freezer", "expires": "2027-02-20", "name": "Farro perlato" }));
    assert_eq!((r["qty"].as_f64(), r["place"].as_str()), (Some(600.0), Some("Freezer")));
    let all = rows(&c, "SELECT DISTINCT place, name, expires FROM pantry_items", []).unwrap();
    assert_eq!(json!(all), json!([{ "place": "Freezer", "name": "Farro perlato", "expires": "2027-02-20" }]));
}

/// Due programmi insieme: il secondo conta ciò che ha tolto il primo.
#[test]
fn two_programs_never_use_more_than_there_is() {
    let dir = std::env::temp_dir().join(format!("wc-credenza-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let db = dir.join("a.sqlite").to_str().unwrap().to_string();
    let a = store::open(&db).unwrap();
    foods(&a);
    for (cmd, args) in [
        ("pantry.consume", json!({ "items": [{ "name": "Riso", "amount": 80, "unit": "g" }], "preview": false })),
        ("pantry.log_meal", json!({ "date": "2026-12-10", "meal": "Pranzo", "items": [{ "name": "Riso", "grams": 80 }], "preview": false })),
    ] {
        a.execute_batch("DELETE FROM pantry_moves; DELETE FROM pantry_items;").unwrap();
        run(&a, "pantry.add", json!({ "place": "Dispensa", "name": "Riso", "qty": 100, "unit": "g" }));
        let id = item(&a, "Riso")["id"].as_i64().unwrap();
        let b = store::open(&db).unwrap();
        a.execute_batch("BEGIN IMMEDIATE").unwrap();
        move_row(&a, id, -80.0, "pasto", "2026-12-10", None, "available").unwrap();
        let other = std::thread::spawn(move || {
            dispatch(&b, cmd, &args).map(|_| ()).map_err(|e| e.message)
        });
        std::thread::sleep(std::time::Duration::from_millis(600));
        a.execute_batch("COMMIT").unwrap();
        other.join().unwrap().unwrap();
        assert!(lowest(&a) >= 0.0, "{cmd}: {}", lowest(&a));
    }
    drop(a);
    let _ = std::fs::remove_dir_all(&dir);
}
