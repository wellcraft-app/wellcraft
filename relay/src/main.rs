//! `wellcraft-relay`: casella di inoltro. Vedi la documentazione in `lib.rs`.

use std::net::SocketAddr;
use std::process::exit;
use wellcraft_relay::{closing, hold, start, Config, Store};

const USAGE: &str = "wellcraft-relay: casella di inoltro per la sincronizzazione di WellCraft (conserva solo blocchi cifrati)

Uso:
  wellcraft-relay --dir CARTELLA init NOME            crea il primo dispositivo (proprietario) e stampa il suo token, una sola volta
  wellcraft-relay --dir CARTELLA token new NOME       aggiunge un dispositivo e stampa il token (con la casella spenta)
  wellcraft-relay --dir CARTELLA token list           elenca i dispositivi
  wellcraft-relay --dir CARTELLA token remove NOME    toglie un dispositivo (con la casella spenta)
  wellcraft-relay --dir CARTELLA --listen IP:PORTA serve [opzioni]
  wellcraft-relay closing-days                        quanti giorni passano fra chiusura e cancellazione

Opzioni di serve:
  --max-block-kib N    dimensione massima di un blocco (predefinito 4096)
  --max-blocks N       blocchi conservati al massimo (predefinito 4096)
  --max-mib N          spazio massimo in MiB (predefinito 512)
  --consents           conserva la prova dei consensi (solo sul server di WellCraft)
  --max-age-days N     cancella i blocchi più vecchi di N giorni, anche se non ancora ricevuti (predefinito: mai)
  --max-conns N        connessioni contemporanee (predefinito 32)
  --allow-any-address  permette 0.0.0.0 e ::, cioè tutte le reti (sconsigliato: scegli l'indirizzo di Tailscale)

L'indirizzo di ascolto va sempre scritto: non c'è un predefinito.";

fn die(msg: &str) -> ! {
    eprintln!("wellcraft-relay: {msg}");
    exit(1)
}

/// Per i comandi che cambiano i dispositivi: solo a casella spenta. Accesa, non se ne accorgerebbe e li rimetterebbe com'erano.
fn alone(cfg: &Config) -> Option<std::fs::File> {
    let held = hold(&cfg.dir).unwrap_or_else(|e| die(&e.to_string()));
    if held.is_none() {
        eprintln!("Attenzione: qui non si può controllare se la casella è accesa. Se lo è, fermala e ripeti il comando.");
    }
    held
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let opt = |flag: &str| args.iter().position(|a| a == flag).and_then(|i| args.get(i + 1).cloned());
    let num = |flag: &str, d: u64| opt(flag).map(|v| v.parse::<u64>().unwrap_or_else(|_| die(&format!("{flag}: numero non valido")))).unwrap_or(d);
    if args.iter().any(|a| a == "--help" || a == "-h") || args.is_empty() {
        println!("{USAGE}");
        return;
    }
    if args == ["closing-days"] {
        println!("{}", closing::DAYS);
        return;
    }
    let dir = opt("--dir").unwrap_or_else(|| die("manca --dir CARTELLA"));
    // Il comando è la prima parola che non è un'opzione né il suo valore.
    let flags_with_value = ["--dir", "--listen", "--max-block-kib", "--max-blocks", "--max-mib", "--max-conns", "--max-age-days"];
    let mut words = Vec::new();
    let mut skip = false;
    for a in &args {
        if skip {
            skip = false;
        } else if flags_with_value.contains(&a.as_str()) {
            skip = true;
        } else if !a.starts_with("--") {
            words.push(a.clone());
        }
    }
    let placeholder: SocketAddr = "127.0.0.1:0".parse().unwrap();
    let mut cfg = Config::new(&dir, opt("--listen").map(|l| l.parse().unwrap_or_else(|_| die("--listen: scrivi IP:PORTA, per esempio 100.64.0.1:7077"))).unwrap_or(placeholder));
    cfg.max_block = (num("--max-block-kib", 4096) as usize) * 1024;
    cfg.max_blocks = num("--max-blocks", 4096) as usize;
    cfg.max_bytes = num("--max-mib", 512) * (1 << 20);
    cfg.max_conns = num("--max-conns", 32) as usize;
    cfg.max_age = opt("--max-age-days").map(|_| std::time::Duration::from_secs(num("--max-age-days", 30).max(1) * 86_400));
    cfg.consents = args.iter().any(|a| a == "--consents");
    cfg.allow_any_address = args.iter().any(|a| a == "--allow-any-address");
    let w: Vec<&str> = words.iter().map(String::as_str).collect();
    match w.as_slice() {
        ["init", name] => {
            let _held = alone(&cfg);
            let store = Store::open(&cfg).unwrap_or_else(|e| die(&e.to_string()));
            if !store.devices().is_empty() {
                die("la casella ha già dei dispositivi: usa «token new»");
            }
            let t = store.add_device(name, true).unwrap_or_else(|e| die(&e.to_string()));
            println!("Dispositivo «{name}» creato (proprietario). Token, da conservare nel Portachiavi, non si rivede più:\n{t}");
        }
        ["token", "new", name] => {
            let _held = alone(&cfg);
            let store = Store::open(&cfg).unwrap_or_else(|e| die(&e.to_string()));
            let t = store.add_device(name, false).unwrap_or_else(|e| die(&e.to_string()));
            println!("Dispositivo «{name}» creato. Token (non si rivede più):\n{t}");
        }
        ["token", "list"] => {
            let store = Store::open(&cfg).unwrap_or_else(|e| die(&e.to_string()));
            for (l, o, a) in store.devices() {
                println!("{l}\t{}\tultimo blocco confermato: {a}", if o { "proprietario" } else { "dispositivo" });
            }
            let (n, b) = store.usage();
            println!("{n} blocchi, {b} byte");
        }
        ["token", "remove", name] => {
            let _held = alone(&cfg);
            let store = Store::open(&cfg).unwrap_or_else(|e| die(&e.to_string()));
            match store.remove_device(name) {
                Ok(true) => println!("Dispositivo «{name}» tolto"),
                Ok(false) => die("dispositivo non trovato"),
                Err(e) => die(&e.to_string()),
            }
        }
        ["serve"] => {
            if opt("--listen").is_none() {
                die("manca --listen IP:PORTA (nessun predefinito: la casella non ascolta mai a caso)");
            }
            let h = start(&cfg).unwrap_or_else(|e| die(&e.to_string()));
            println!("wellcraft-relay in ascolto su http://{} (cartella {dir})", h.addr);
            if h.store.devices().is_empty() {
                eprintln!("Attenzione: nessun dispositivo. Crea il primo con «init NOME».");
            }
            loop {
                std::thread::sleep(std::time::Duration::from_secs(3600));
            }
        }
        _ => {
            println!("{USAGE}");
            exit(2);
        }
    }
}
