//! Strumento di prova (non fa parte dell'app): esegue comandi del nucleo su un archivio.
//! `wellcraft-prova --db archivio.sqlite area.comando '{"argomento":1}'` stampa il risultato in JSON.
//! `wellcraft-prova --db nuovo.sqlite --righe` crea un archivio e legge un comando per riga, `{"cmd": …, "args": …}`; risponde una riga per volta.
//! Accetta anche `{"sql": …, "params": […]}`, solo per mettere una data passata dove il nucleo scrive sempre adesso.
//! Serve a `scripts/prova-sync.sh`, che fa scambiare dati inventati a due processi attraverso `wellcraft-relay`, e a
//! `scripts/archivio-di-prova.py`, che riempie un archivio nuovo con sei mesi inventati.
//! Non applica i limiti dell'MCP: per questo non va installato né dato a un'IA.

use serde_json::{json, Value};
use std::io::{BufRead, Write};

fn error(code: &str, message: String) -> Value {
    json!({ "error": { "code": code, "message": message } })
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let db = args.iter().position(|a| a == "--db").and_then(|i| args.get(i + 1).map(|p| (i, p)));
    let (Some((i, path)), lines) = (db, args.iter().any(|a| a == "--righe")) else { usage() };
    if lines {
        // Solo un archivio nuovo: un archivio che c'è già potrebbe essere di qualcuno.
        if std::path::Path::new(path).exists() {
            eprintln!("{path} esiste già: --righe crea solo archivi nuovi");
            std::process::exit(2);
        }
        return read_lines(path);
    }
    let Some(cmd) = args.iter().find(|a| a.contains('.') && !a.ends_with(".sqlite") && !a.starts_with('{')) else { usage() };
    let arg = args.iter().skip(i + 2).find(|a| a.starts_with('{')).map(|a| serde_json::from_str::<Value>(a).expect("JSON non valido")).unwrap_or(json!({}));
    let conn = wellcraft_core::store::open(path).expect("archivio");
    match wellcraft_core::dispatch(&conn, cmd, &arg) {
        Ok(v) => println!("{v}"),
        Err(e) => {
            println!("{}", error(&e.code, e.message));
            std::process::exit(1);
        }
    }
}

fn usage() -> ! {
    eprintln!("uso: wellcraft-prova --db archivio.sqlite area.comando ['{{json}}'], oppure --db nuovo.sqlite --righe");
    std::process::exit(2)
}

fn read_lines(path: &str) {
    let conn = wellcraft_core::store::open(path).expect("archivio");
    conn.pragma_update(None, "synchronous", "OFF").expect("archivio");
    let mut out = std::io::stdout().lock();
    for line in std::io::stdin().lock().lines().map_while(Result::ok).filter(|l| !l.trim().is_empty()) {
        let v = serde_json::from_str::<Value>(&line).unwrap_or(Value::Null);
        let reply = if let Some(sql) = v["sql"].as_str() {
            let params: Vec<String> = v["params"].as_array().into_iter().flatten().map(|p| p.as_str().map_or_else(|| p.to_string(), String::from)).collect();
            conn.execute(sql, rusqlite::params_from_iter(params)).map_or_else(|e| error("sql", e.to_string()), |n| json!({ "rows": n }))
        } else {
            wellcraft_core::dispatch(&conn, v["cmd"].as_str().unwrap_or(""), &v["args"]).unwrap_or_else(|e| error(&e.code, e.message))
        };
        writeln!(out, "{reply}").and_then(|_| out.flush()).expect("uscita");
    }
}
