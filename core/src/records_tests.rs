use crate::{dispatch, store};
use rusqlite::Connection;
use serde_json::{json, Value};

fn new() -> Connection {
    store::open(":memory:").unwrap()
}
fn run(c: &Connection, cmd: &str, a: Value) -> Value {
    dispatch(c, cmd, &a).unwrap_or_else(|e| panic!("{cmd}: {}", e.message))
}
fn fails(c: &Connection, cmd: &str, a: Value) -> String {
    dispatch(c, cmd, &a).expect_err(cmd).message
}
fn n(c: &Connection, t: &str) -> i64 {
    c.query_row(&format!("SELECT COUNT(*) FROM {t}"), [], |r| r.get(0)).unwrap()
}

#[test]
fn a_medicine_is_kept_as_written() {
    let c = new();
    let m = run(&c, "health.medicines.save", json!({ "name": " Farmaco inventato ", "dose": "una e mezza", "unit": "compresse", "taken": "a colazione", "starts": "2026-12-01",
        "other_days": [{ "days": [7], "dose": "una" }], "prescriber": "Medico inventato", "today": "2026-12-28" }));
    assert_eq!((m["name"].as_str(), m["dose"].as_str(), m["active"].clone(), m["remind"].clone()), (Some("Farmaco inventato"), Some("una e mezza"), json!(true), json!(false)));
    assert_eq!(m["other_days"], json!([{ "days": [7], "dose": "una", "taken": null }]));
    // Si corregge solo ciò che si indica; null svuota.
    let m = run(&c, "health.medicines.save", json!({ "id": m["id"], "note": "nota inventata", "unit": null }));
    assert_eq!((m["dose"].as_str(), m["unit"].clone(), m["note"].as_str()), (Some("una e mezza"), Value::Null, Some("nota inventata")));
    // «Al» passata: conclusa da sola. Mai iniziata: non è in corso.
    let id = m["id"].clone();
    run(&c, "health.medicines.save", json!({ "id": id, "ends": "2026-12-10" }));
    run(&c, "health.medicines.save", json!({ "name": "Integratore inventato", "kind": "supplement" }));
    run(&c, "health.medicines.save", json!({ "name": "Mai iniziato", "status": "never" }));
    let l = run(&c, "health.medicines.list", json!({ "today": "2026-12-10" }));
    assert_eq!(l.as_array().unwrap().iter().map(|x| (x["name"].as_str().unwrap(), x["active"] == true)).collect::<Vec<_>>(), [("Farmaco inventato", true), ("Integratore inventato", true), ("Mai iniziato", false)]);
    let l = run(&c, "health.medicines.list", json!({ "today": "2026-12-11" }));
    assert_eq!(l[0]["name"], "Integratore inventato");
    for bad in [json!({}), json!({ "name": "  " }), json!({ "name": "X", "kind": "altro" }), json!({ "name": "X", "starts": "ieri" }), json!({ "name": "X", "starts": "2026-02-02", "ends": "2026-02-01" }),
        json!({ "name": "X", "other_days": [{ "days": [8], "dose": "1" }] }), json!({ "name": "X", "other_days": [{ "days": [1] }] }), json!({ "name": "X", "remind": true }), json!({ "name": "X", "remind_times": ["25:00"] })] {
        fails(&c, "health.medicines.save", bad);
    }
    assert_eq!(n(&c, "medicines"), 3);
}

/// Parte spento, tace da solo, e il nome esce solo se la persona lo accende.
#[test]
fn a_reminder_repeats_only_what_was_chosen() {
    let c = new();
    let id = run(&c, "health.medicines.save", json!({ "name": "Farmaco inventato", "ends": "2026-12-31" }))["id"].clone();
    let rings = |day: &str, device: &str| run(&c, "health.medicines.reminders", json!({ "today": day, "device": device }));
    assert_eq!(rings("2026-12-28", "phone"), json!([]));
    assert!(fails(&c, "health.medicines.remind", json!({ "id": id, "on": true })).contains("orario"));
    run(&c, "health.medicines.remind", json!({ "id": id, "on": true, "times": ["20:00", "08:00", "08:00"], "days": [1, 3], "today": "2026-12-28" }));
    let r = rings("2026-12-28", "phone");
    assert_eq!((r[0]["name"].clone(), r[0]["times"].clone(), r[0]["days"].clone()), (Value::Null, json!(["08:00", "20:00"]), json!([1, 3])));
    assert_eq!(rings("2026-12-28", "mac"), json!([]), "suona su un dispositivo solo, se non si sceglie altro");
    run(&c, "health.medicines.remind", json!({ "id": id, "on": true, "show_name": true, "where": "both", "today": "2026-12-28" }));
    assert_eq!(rings("2026-12-31", "mac")[0]["name"], "Farmaco inventato");
    assert_eq!(rings("2027-01-01", "phone"), json!([]), "dopo «al» tace");
    assert!(fails(&c, "health.medicines.remind", json!({ "id": id, "on": true, "today": "2027-01-01" })).contains("non è in corso"));
    // Conclusa: tace, e riaperta non riparte da sola.
    run(&c, "health.medicines.save", json!({ "id": id, "status": "ended" }));
    run(&c, "health.medicines.save", json!({ "id": id, "status": "current" }));
    assert_eq!(rings("2026-12-28", "phone"), json!([]));
    // L'anteprima non accende niente.
    run(&c, "health.medicines.remind", json!({ "id": id, "on": true, "today": "2026-12-28", "preview": true }));
    assert_eq!(rings("2026-12-28", "phone"), json!([]));
}

#[test]
fn the_day_shows_what_is_written_and_what_was_marked() {
    let c = new();
    let m = run(&c, "health.medicines.save", json!({ "name": "Farmaco inventato", "dose": "una", "taken": "a colazione", "starts": "2026-12-01", "ends": "2026-12-29",
        "remind_times": ["20:00", "08:00"], "other_days": [{ "days": [7], "dose": "mezza" }] }))["id"].clone();
    let free = run(&c, "health.medicines.save", json!({ "name": "Integratore inventato", "kind": "supplement", "taken": "al bisogno" }))["id"].clone();
    run(&c, "health.medicines.save", json!({ "name": "Solo il lunedì", "remind_times": ["09:00"], "remind_days": [1] }));
    run(&c, "health.medicines.save", json!({ "name": "Mai iniziato", "status": "never", "remind_times": ["09:00"] }));
    let day = |d: &str| run(&c, "health.medicines.day", json!({ "date": d })).as_array().unwrap().clone();
    let brief = |d: &str| day(d).iter().map(|x| format!("{} {} {}", x["time"].as_str().unwrap(), x["name"].as_str().unwrap(), x["dose"].as_str().unwrap_or("-"))).collect::<Vec<_>>();
    // Domenica 27: la dose di quel giorno. Gli orari in ordine, in fondo ciò che non ne ha. Il promemoria è spento e la voce c'è lo stesso.
    assert_eq!(brief("2026-12-27"), ["08:00 Farmaco inventato mezza", "20:00 Farmaco inventato mezza", " Integratore inventato -"]);
    assert_eq!(brief("2026-12-28"), ["08:00 Farmaco inventato una", "09:00 Solo il lunedì -", "20:00 Farmaco inventato una", " Integratore inventato -"]);
    assert_eq!((brief("2026-12-30"), brief("2026-11-30").len()), (vec![" Integratore inventato -".to_string()], 2));
    // Segnato due volte allo stesso orario: un fatto solo. Dalla notifica delle 23:50 toccata dopo mezzanotte il giorno resta quello previsto.
    let t = "2026-12-28";
    run(&c, "health.medicines.mark", json!({ "id": m, "date": t, "time": "08:00", "taken_at": "2026-12-28T08:07:00", "today": t }));
    run(&c, "health.medicines.mark", json!({ "id": m, "date": t, "time": "08:00", "taken_at": "2026-12-28T08:09:00", "today": t }));
    run(&c, "health.medicines.mark", json!({ "id": m, "date": t, "time": "20:00", "taken_at": "2026-12-29T00:10:00", "today": "2026-12-29" }));
    assert_eq!((n(&c, "medicine_doses"), day(t)[0]["marks"][0]["taken_at"].as_str()), (2, Some("2026-12-28T08:07:00")));
    assert!(day("2026-12-29").iter().all(|x| x["marks"] == json!([])));
    // Senza orario si segna quante volte serve.
    for _ in 0..2 {
        run(&c, "health.medicines.mark", json!({ "id": free, "date": t, "today": t }));
    }
    assert_eq!(day(t)[3]["marks"].as_array().unwrap().len(), 2);
    fails(&c, "health.medicines.mark", json!({ "id": m, "date": "2026-12-29", "time": "08:00", "today": t }));
    fails(&c, "health.medicines.mark", json!({ "id": m, "date": t, "time": "8", "today": t }));
    fails(&c, "health.medicines.mark", json!({ "id": 99, "date": t, "today": t }));
    // Cambiano gli orari: ciò che era segnato resta scritto.
    run(&c, "health.medicines.save", json!({ "id": m, "remind_times": ["07:00"] }));
    assert_eq!(brief(t), ["07:00 Farmaco inventato una", "08:00 Farmaco inventato una", "09:00 Solo il lunedì -", "20:00 Farmaco inventato una", " Integratore inventato -"]);
    let h = run(&c, "health.medicines.history", json!({ "id": m }));
    assert_eq!(h.as_array().unwrap().iter().map(|x| x["time"].as_str().unwrap()).collect::<Vec<_>>(), ["20:00", "08:00"]);
    // Arrivato uguale da un altro dispositivo: se ne vede uno, e togliendolo vanno via tutti e due.
    c.execute("INSERT INTO medicine_doses (medicine_id, date, time, taken_at, created_at) VALUES (?1, ?2, '08:00', '2026-12-28T08:30:00', '')", (m.as_i64(), t)).unwrap();
    let seen = day(t)[1]["marks"].clone();
    assert_eq!(seen.as_array().unwrap().len(), 1);
    run(&c, "health.medicines.unmark", json!({ "mark_id": seen[0]["id"] }));
    assert_eq!(run(&c, "health.medicines.history", json!({ "id": m })).as_array().unwrap().len(), 1);
    // Eliminata la voce vanno via anche i suoi segni; ripristinata, tornano.
    let gone = run(&c, "trash.delete", json!({ "cmd": "health.medicines.delete", "args": { "id": m }, "client": "", "preview": false }));
    assert_eq!(n(&c, "medicine_doses"), 2);
    run(&c, "trash.restore", json!({ "id": gone["trash_id"] }));
    assert_eq!(n(&c, "medicine_doses"), 3);
}

#[test]
fn about_me_takes_a_year_or_a_month() {
    let c = new();
    let doc = run(&c, "health.documents.save", json!({ "title": "Referto inventato", "kind": "Referto", "date": "2026-03-01" }))["id"].clone();
    for (kind, date) in [("other", None), ("allergy", Some("2019")), ("allergy", Some("2021-05")), ("surgery", Some("2020-02-29"))] {
        run(&c, "health.about.save", json!({ "kind": kind, "text": format!("{kind} inventata"), "date": date, "document_id": doc }));
    }
    let l = run(&c, "health.about.list", json!({}));
    assert_eq!(l.as_array().unwrap().iter().map(|x| (x["kind"].as_str().unwrap(), x["date"].as_str())).collect::<Vec<_>>(), [("allergy", Some("2021-05")), ("allergy", Some("2019")), ("surgery", Some("2020-02-29")), ("other", None)]);
    assert_eq!(l[0]["document_title"], "Referto inventato");
    for bad in [json!({ "kind": "allergy" }), json!({ "kind": "x", "text": "a" }), json!({ "kind": "allergy", "text": "a", "date": "2021-13" }), json!({ "kind": "allergy", "text": "a", "date": "21" }), json!({ "kind": "allergy", "text": "a", "document_id": 99 })] {
        fails(&c, "health.about.save", bad);
    }
    // Via il documento, la voce resta.
    run(&c, "health.documents.delete", json!({ "id": doc }));
    assert_eq!((n(&c, "about_me"), run(&c, "health.about.list", json!({}))[0]["document_id"].clone()), (4, Value::Null));
}

#[test]
fn weight_and_fat_are_written_once() {
    let c = new();
    let mine = run(&c, "training.body.save", json!({ "date": "2026-11-01", "kind": "weight", "value": 71.5, "unit": "kg" }))["id"].clone();
    let r = run(&c, "health.composition.save", json!({ "date": "2026-11-01", "method": "Apparecchio A", "weight_kg": 71.5, "fat_pct": 18.5, "lean_kg": 58.2 }));
    assert_eq!((r["weight_id"].clone(), r["weight_own"].clone(), r["fat_own"].clone(), n(&c, "body_metrics")), (mine.clone(), json!(0), json!(1), 2));
    assert_eq!((r["weight_kg"].as_f64(), r["fat_pct"].as_f64()), (Some(71.5), Some(18.5)));
    let id = r["id"].clone();
    // Corretta in Misure, cambia anche qui; cambiata la data qui, la misura nata qui la segue e l'altra no.
    run(&c, "training.body.save", json!({ "id": r["fat_id"], "date": "2026-11-01", "kind": "body_fat", "value": 19, "unit": "%" }));
    let r = run(&c, "health.composition.save", json!({ "id": id, "date": "2026-11-02" }));
    assert_eq!((r["fat_pct"].as_f64(), r["lean_kg"].as_f64(), n(&c, "body_metrics")), (Some(19.0), Some(58.2), 2));
    let dates: Vec<Value> = run(&c, "training.body.list", json!({})).as_array().unwrap().iter().map(|x| x["date"].clone()).collect();
    assert_eq!(dates, [json!("2026-11-02"), json!("2026-11-01")]);
    // Tolto il valore, se ne va la riga nata qui; eliminata la rilevazione, resta il peso che c'era prima.
    run(&c, "health.composition.save", json!({ "id": id, "fat_pct": null }));
    assert_eq!(n(&c, "body_metrics"), 1);
    run(&c, "health.composition.save", json!({ "id": id, "fat_pct": 20 }));
    run(&c, "health.composition.delete", json!({ "id": id }));
    assert_eq!((n(&c, "body_composition"), n(&c, "body_metrics")), (0, 1));
    for bad in [json!({ "date": "2026-11-01" }), json!({ "lean_kg": 50 }), json!({ "date": "2026-11-01", "lean_pct": 101 }), json!({ "date": "2026-11-01", "lean_kg": 0 }), json!({ "date": "2999-01-01", "lean_kg": 50 })] {
        fails(&c, "health.composition.save", bad);
    }
    assert_eq!((n(&c, "body_composition"), n(&c, "body_metrics")), (0, 1), "un errore non lascia niente");
}

#[test]
fn two_methods_are_two_lines() {
    let c = new();
    for (d, m, v) in [("2026-10-01", "Apparecchio A", 58.0), ("2026-10-15", "Plicometria", 57.0), ("2026-11-01", "apparecchio a", 58.5)] {
        run(&c, "health.composition.save", json!({ "date": d, "method": m, "lean_kg": v }));
    }
    let s = run(&c, "health.composition.series", json!({}));
    assert_eq!((s.as_array().unwrap().len(), s[0]["key"].as_str(), s[0]["methods"].as_array().unwrap().len()), (1, Some("lean_kg"), 2));
    assert_eq!(s[0]["methods"][0]["points"].as_array().unwrap().iter().map(|p| p["value"].as_f64().unwrap()).collect::<Vec<_>>(), [58.0, 58.5]);
}

#[test]
fn importing_twice_updates() {
    let c = new();
    let go = |dose: &str, lean: f64| {
        [run(&c, "health.medicines.save_many", json!({ "source": "Fonte inventata", "items": [{ "name": "Farmaco inventato", "dose": dose }, { "name": "Altro inventato" }] })),
         run(&c, "health.about.save_many", json!({ "source": "Fonte inventata", "items": [{ "kind": "family", "text": "Voce inventata", "note": dose }] })),
         run(&c, "health.composition.save_many", json!({ "source": "Fonte inventata", "items": [{ "date": "2026-10-01", "method": "Apparecchio A", "lean_kg": lean, "fat_pct": 18 }] }))]
    };
    assert_eq!(go("una", 58.0).map(|x| (x["added"].clone(), x["updated"].clone())), [(json!(2), json!(0)), (json!(1), json!(0)), (json!(1), json!(0))]);
    assert_eq!(go("due", 59.0).map(|x| (x["added"].clone(), x["updated"].clone())), [(json!(0), json!(2)), (json!(0), json!(1)), (json!(0), json!(1))]);
    assert_eq!((n(&c, "medicines"), n(&c, "about_me"), n(&c, "body_composition"), n(&c, "body_metrics")), (2, 1, 1, 1));
    assert_eq!(run(&c, "health.composition.list", json!({}))[0]["lean_kg"], 59.0);
    // Una riga sbagliata: niente di niente.
    assert!(fails(&c, "health.medicines.save_many", json!({ "source": "Fonte inventata", "items": [{ "name": "Terzo" }, { "name": "" }] })).starts_with("Riga 2:"));
    assert_eq!(n(&c, "medicines"), 2);
}
