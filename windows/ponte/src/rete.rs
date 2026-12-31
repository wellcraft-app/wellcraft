//! Le richieste che WellCraft fa a un sito, tutte da qui: la pagina non può uscire in rete (la sua CSP lo vieta).
//! Solo HTTPS, senza cookie, senza seguire rimandi verso altri siti, con un limite di tempo e di peso.

use std::sync::OnceLock;
use std::time::Duration;

#[derive(Debug, Clone, PartialEq)]
pub enum Guasto {
    /// Il sito non risponde, o il computer non è in rete.
    SenzaRete,
    /// Il sito ha risposto, ma con un codice diverso da 200.
    Risposta(u16),
    /// Troppo pesante, o interrotta a metà.
    Illeggibile,
}

/// Nome generico del programma: niente che distingua una persona o un computer.
pub const NOME: &str = concat!("WellCraft/", env!("CARGO_PKG_VERSION"), " (app per Windows)");

fn agente() -> &'static ureq::Agent {
    static A: OnceLock<ureq::Agent> = OnceLock::new();
    A.get_or_init(|| ureq::Agent::config_builder().https_only(true).max_redirects(0).user_agent(NOME).accept("*/*").http_status_as_error(false).build().into())
}

/// Una lettura. `massimo` in byte: oltre, si rinuncia.
pub fn prendi(url: &str, tempo: Duration, massimo: u64) -> Result<Vec<u8>, Guasto> {
    let mut r = agente().get(url).config().timeout_global(Some(tempo)).build().call().map_err(|_| Guasto::SenzaRete)?;
    match r.status().as_u16() {
        200 => r.body_mut().with_config().limit(massimo).read_to_vec().map_err(|_| Guasto::Illeggibile),
        n => Err(Guasto::Risposta(n)),
    }
}

/// Una lettura lunga, a pezzi. Segue al più tre rimandi, solo in HTTPS e solo verso `case` e i loro sottodomini.
pub fn apri(url: &str, case: &[&str], tempo: Duration) -> Result<impl std::io::Read, Guasto> {
    let mut url = url.to_string();
    for _ in 0..4 {
        if !in_casa(&url, case) {
            return Err(Guasto::Illeggibile);
        }
        let r = agente().get(&url).config().timeout_connect(Some(Duration::from_secs(20))).timeout_recv_response(Some(Duration::from_secs(30))).timeout_global(Some(tempo)).build().call().map_err(|_| Guasto::SenzaRete)?;
        match r.status().as_u16() {
            200 => return Ok(r.into_body().into_reader()),
            301 | 302 | 303 | 307 | 308 => {
                let a = r.headers().get("location").and_then(|l| l.to_str().ok()).ok_or(Guasto::Illeggibile)?;
                url = if a.starts_with('/') && !a.starts_with("//") { format!("https://{}{a}", casa(&url).unwrap_or_default()) } else { a.to_string() };
            }
            n => return Err(Guasto::Risposta(n)),
        }
    }
    Err(Guasto::Illeggibile)
}
fn casa(url: &str) -> Option<&str> {
    url.strip_prefix("https://")?.split(['/', '?', '#']).next()
}
fn in_casa(url: &str, case: &[&str]) -> bool {
    casa(url).is_some_and(|h| case.iter().any(|c| h == *c || h.strip_suffix(c).is_some_and(|p| p.ends_with('.') && !p.contains(['@', ':', '\\']))))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_https() {
        assert_eq!(prendi("http://127.0.0.1:9/", Duration::from_secs(2), 10), Err(Guasto::SenzaRete));
    }

    #[test]
    fn a_redirect_stays_with_the_same_provider() {
        for (u, si) in [("https://hf.co/a", true), ("https://cas-bridge.xethub.hf.co/a?b", true), ("http://hf.co/a", false), ("https://nonhf.co/a", false), ("https://altrove.example/hf.co", false), ("https://altrove.example@hf.co.example/", false), ("https://x@altrove.example:1\\.hf.co/", false)] {
            assert_eq!(in_casa(u, &["hf.co"]), si, "{u}");
        }
    }

    /// Va in rete: `cargo test -p wellcraft-ponte -- --ignored rete_vera`.
    #[test]
    #[ignore]
    fn rete_vera() {
        assert!(prendi("https://wellcraft.eu/", Duration::from_secs(15), 4 << 20).is_ok());
        assert_eq!(prendi("https://wellcraft.eu/", Duration::from_secs(15), 10), Err(Guasto::Illeggibile));
        assert!(matches!(prendi("https://wellcraft.eu/non-esiste-davvero.json", Duration::from_secs(15), 1 << 20), Err(Guasto::Risposta(_))));
    }
}
