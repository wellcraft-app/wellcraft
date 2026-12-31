//! C'è una versione nuova? Si legge un file sul nostro sito e si risponde con il numero e la pagina da cui scaricarla.
//! Per ora non scarica e non installa: serve una chiave di firma. Il file ha già la forma che vuole l'aggiornamento automatico di Tauri
//! (`version`, `notes`, `pub_date`, `platforms.windows-x86_64.{url, signature}`), con in più `pagina`: vedi `windows/aggiornamenti/LEGGIMI.md`.

use crate::rete::{self, Guasto};
use serde_json::{json, Value};
use std::time::Duration;

pub const FILE: &str = "https://wellcraft.eu/desk/windows/aggiornamenti.json";
/// La sola parte di indirizzo che si può aprire: un file sbagliato non porta la persona altrove.
const NOSTRO: &str = "https://wellcraft.eu/";

/// `{ versione, pagina }` se ce n'è una più nuova di `mia`, altrimenti null.
pub fn cerca(mia: &str) -> Result<Value, Guasto> {
    leggi(&rete::prendi(FILE, Duration::from_secs(15), 64 << 10)?, mia)
}

pub fn leggi(testo: &[u8], mia: &str) -> Result<Value, Guasto> {
    let v: Value = serde_json::from_slice(testo).map_err(|_| Guasto::Illeggibile)?;
    let (nuova, pagina) = (v["version"].as_str().unwrap_or(""), v["pagina"].as_str().unwrap_or(""));
    let (Some(n), Some(m)) = (numeri(nuova), numeri(mia)) else { return Err(Guasto::Illeggibile) };
    if !pagina.starts_with(NOSTRO) || pagina.chars().any(|c| c.is_whitespace() || c.is_control()) {
        return Err(Guasto::Illeggibile);
    }
    Ok(if n > m { json!({ "versione": nuova, "pagina": pagina }) } else { Value::Null })
}

/// «1.2.3», e niente altro: una versione di prova («1.2.3-beta») non si annuncia a tutti.
fn numeri(v: &str) -> Option<[u32; 3]> {
    let l: Vec<u32> = v.split('.').map(|x| x.parse().ok().filter(|_| x.bytes().all(|b| b.is_ascii_digit()))).collect::<Option<_>>()?;
    l.try_into().ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn con(versione: &str, pagina: &str) -> Vec<u8> {
        json!({ "version": versione, "pagina": pagina, "platforms": {} }).to_string().into_bytes()
    }

    #[test]
    fn announces_only_a_newer_version_and_only_our_page() {
        let p = "https://wellcraft.eu/scarica.html";
        assert_eq!(leggi(&con("0.10.0", p), "0.9.9").unwrap(), json!({ "versione": "0.10.0", "pagina": p }));
        assert_eq!(leggi(&con("0.1.0", p), "0.1.0").unwrap(), Value::Null);
        assert_eq!(leggi(&con("0.0.9", p), "0.1.0").unwrap(), Value::Null);
        for (v, p) in [("1.0", p), ("1.0.0-beta", p), ("+1.0.0", p), ("", p), ("1.0.0", "http://wellcraft.eu/"), ("1.0.0", "https://wellcraft.eu.altro.example/"), ("1.0.0", "")] {
            assert_eq!(leggi(&con(v, p), "0.1.0"), Err(Guasto::Illeggibile), "{v} {p}");
        }
        assert_eq!(leggi(b"<html>404</html>", "0.1.0"), Err(Guasto::Illeggibile));
    }

    /// Il sito legge la versione nel nome del programma: dev'essere quella dell'app.
    #[test]
    fn the_name_we_send_has_the_version_of_the_app() {
        let c: Value = serde_json::from_str(include_str!("../../app/tauri.conf.json")).unwrap();
        assert_eq!(rete::NOME, format!("WellCraft/{} (app per Windows)", c["version"].as_str().unwrap()));
    }

    /// L'esempio nel repository è proprio ciò che l'app sa leggere.
    #[test]
    fn the_example_file_is_readable() {
        let e = include_bytes!("../../aggiornamenti/aggiornamenti.json");
        assert_eq!(leggi(e, "0.0.1").unwrap()["pagina"], "https://wellcraft.eu/scarica-windows.html");
    }
}
