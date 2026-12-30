//! Primitive per OAuth: casualità del sistema, SHA-256, confronto a tempo costante, base64url, PKCE.
//! Crittografia solo da crate riconosciuti (`sha2`, `getrandom`, `subtle`); qui c'è solo la colla.

use sha2::{Digest, Sha256};
use subtle::ConstantTimeEq;

pub fn sha256(data: &[u8]) -> [u8; 32] {
    Sha256::digest(data).into()
}

pub fn sha256_hex(text: &str) -> String {
    sha256(text.as_bytes()).iter().map(|b| format!("{b:02x}")).collect()
}

/// Confronto a tempo costante. Le lunghezze diverse sono subito diverse (la lunghezza non è un segreto qui).
pub fn ct_eq(a: &[u8], b: &[u8]) -> bool {
    a.len() == b.len() && bool::from(a.ct_eq(b))
}

pub fn random_bytes<const N: usize>() -> [u8; N] {
    let mut buf = [0u8; N];
    getrandom::getrandom(&mut buf).expect("casualità del sistema non disponibile");
    buf
}

const B64: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

/// Base64 URL-safe, senza riempimento (RFC 4648 §5).
pub fn b64url(data: &[u8]) -> String {
    let mut out = String::with_capacity(data.len().div_ceil(3) * 4);
    for chunk in data.chunks(3) {
        let n = chunk.iter().enumerate().fold(0u32, |acc, (i, b)| acc | (u32::from(*b) << (16 - 8 * i)));
        for i in 0..=chunk.len() {
            out.push(B64[((n >> (18 - 6 * i)) & 63) as usize] as char);
        }
    }
    out
}

/// Segreto casuale di 256 bit con prefisso riconoscibile, per esempio `wca_…`.
pub fn secret(prefix: &str) -> String {
    format!("{prefix}{}", b64url(&random_bytes::<32>()))
}

/// Identificativo breve e casuale (esadecimale).
pub fn short_id(prefix: &str) -> String {
    format!("{prefix}{}", random_bytes::<8>().iter().map(|b| format!("{b:02x}")).collect::<String>())
}

/// `code_challenge` S256 di un `code_verifier` (RFC 7636).
pub fn pkce_challenge(verifier: &str) -> String {
    b64url(&sha256(verifier.as_bytes()))
}

pub fn valid_verifier(v: &str) -> bool {
    (43..=128).contains(&v.len()) && v.bytes().all(|b| b.is_ascii_alphanumeric() || b"-._~".contains(&b))
}

pub fn valid_challenge(c: &str) -> bool {
    c.len() == 43 && c.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}

// ---------- Codifica degli URL e dei moduli ----------

pub fn url_decode(s: &str, plus_is_space: bool) -> Option<String> {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        match b[i] {
            b'%' => {
                let hex = s.get(i + 1..i + 3)?;
                out.push(u8::from_str_radix(hex, 16).ok()?);
                i += 3;
                continue;
            }
            b'+' if plus_is_space => out.push(b' '),
            c => out.push(c),
        }
        i += 1;
    }
    String::from_utf8(out).ok()
}

pub fn url_encode(s: &str) -> String {
    let mut out = String::new();
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || b"-._~".contains(&b) {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

/// «a=1&b=2» → coppie. `None` se la codifica è rotta o una chiave compare due volte
/// (un parametro doppio è ambiguo e serve ad aggirare i controlli).
pub fn parse_form(text: &str) -> Option<Vec<(String, String)>> {
    let mut out: Vec<(String, String)> = Vec::new();
    for pair in text.split('&').filter(|p| !p.is_empty()) {
        let (k, v) = pair.split_once('=').unwrap_or((pair, ""));
        let (k, v) = (url_decode(k, true)?, url_decode(v, true)?);
        if out.iter().any(|(ek, _)| *ek == k) {
            return None;
        }
        out.push((k, v));
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pkce_matches_rfc7636_appendix_b() {
        assert_eq!(pkce_challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM");
    }

    #[test]
    fn base64url_vectors() {
        assert_eq!(b64url(b""), "");
        assert_eq!(b64url(b"f"), "Zg");
        assert_eq!(b64url(b"fo"), "Zm8");
        assert_eq!(b64url(b"foo"), "Zm9v");
        assert_eq!(b64url(b"foob"), "Zm9vYg");
        assert_eq!(b64url(&[0xfb, 0xff, 0xfe]), "-__-");
    }

    #[test]
    fn sha256_vector_and_ct_eq() {
        assert_eq!(sha256_hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
        assert!(ct_eq(b"abc", b"abc"));
        assert!(!ct_eq(b"abc", b"abd"));
        assert!(!ct_eq(b"abc", b"abcd"));
    }

    #[test]
    fn secrets_are_long_and_distinct() {
        let (a, b) = (secret("wca_"), secret("wca_"));
        assert!(a.starts_with("wca_") && a.len() == 4 + 43);
        assert_ne!(a, b);
    }

    #[test]
    fn forms_decode_and_refuse_duplicates() {
        let f = parse_form("a=1&b=x%20y+z&c=").unwrap();
        assert_eq!(f, vec![("a".into(), "1".into()), ("b".into(), "x y z".into()), ("c".into(), "".into())]);
        assert!(parse_form("a=1&a=2").is_none());
        assert!(parse_form("a=%zz").is_none());
        assert_eq!(url_encode("a b&c/ü"), "a%20b%26c%2F%C3%BC");
        assert_eq!(url_decode(&url_encode("https://x.y/z?q=1"), false).as_deref(), Some("https://x.y/z?q=1"));
    }
}
