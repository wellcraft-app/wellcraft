//! Sigillo dei pacchetti: crittografia autenticata con XChaCha20-Poly1305 (crate `chacha20poly1305`,
//! RustCrypto), chiavi derivate con HKDF-SHA256. Nessuna primitiva scritta a mano.
//!
//! Formato di un blocco (tutto ciò che il server di inoltro vede):
//! ```text
//! "WCSB" | versione (1) | algoritmo (1) | id chiave (8) | nonce (24) | testo cifrato + etichetta (16)
//! ```
//! L'intestazione (magia, versione, algoritmo, id chiave) e l'id del gruppo sono dati associati (AAD):
//! alterarli fa fallire l'apertura. Il pacchetto vero (dispositivo, punti di scambio, date, modifiche) sta
//! tutto nel testo cifrato: chi conserva i blocchi non vede nemmeno i nomi delle tabelle.
//!
//! Il nonce da 24 byte è 16 byte casuali dal sistema operativo + un contatore da 8 byte che il dispositivo
//! conserva nell'archivio e fa avanzare a ogni sigillo: non si ripete nemmeno se il caso desse due volte lo
//! stesso valore.
//!
//! La chiave del gruppo (32 byte) non entra mai nell'archivio, nei log o nelle esportazioni: la passa
//! l'app a ogni chiamata, di norma dal Portachiavi.

use crate::{CoreError, CoreResult};
use base64::{engine::general_purpose::URL_SAFE_NO_PAD as B64, Engine};
use chacha20poly1305::aead::{Aead, KeyInit, Payload};
use chacha20poly1305::{XChaCha20Poly1305, XNonce};
use hkdf::Hkdf;
use sha2::Sha256;
use zeroize::Zeroize;

const MAGIC: &[u8; 4] = b"WCSB";
const VERSION: u8 = 1;
const ALG_XCHACHA20POLY1305: u8 = 1;
const HEAD: usize = 4 + 1 + 1 + 8;
const NONCE: usize = 24;
/// Blocco più piccolo possibile: intestazione, nonce ed etichetta di autenticazione (16).
pub const MIN_BLOCK: usize = HEAD + NONCE + 16;

/// Chiave del gruppo: 32 byte casuali che due dispositivi si passano all'abbinamento.
pub struct GroupKey([u8; 32]);

impl Drop for GroupKey {
    fn drop(&mut self) {
        self.0.zeroize();
    }
}

impl GroupKey {
    pub fn generate() -> CoreResult<Self> {
        let mut k = [0u8; 32];
        getrandom::getrandom(&mut k).map_err(|e| CoreError::new("random", format!("Numeri casuali non disponibili: {e}")))?;
        Ok(Self(k))
    }

    pub fn parse(text: &str) -> CoreResult<Self> {
        let bytes = B64.decode(text.trim()).map_err(|_| CoreError::new("invalid_key", "Chiave non valida"))?;
        let arr: [u8; 32] = bytes.try_into().map_err(|_| CoreError::new("invalid_key", "Chiave non valida"))?;
        Ok(Self(arr))
    }

    pub fn encode(&self) -> String {
        B64.encode(self.0)
    }

    fn expand(&self, info: &[u8], out: &mut [u8]) {
        Hkdf::<Sha256>::new(Some(b"wellcraft-sync-v1"), &self.0).expand(info, out).expect("lunghezza HKDF valida");
    }

    /// Identificativo breve della chiave (non la rivela): serve a dire «chiave sbagliata» invece di «alterato».
    pub fn id(&self) -> [u8; 8] {
        let mut id = [0u8; 8];
        self.expand(b"key-id", &mut id);
        id
    }

    pub fn id_hex(&self) -> String {
        self.id().iter().map(|b| format!("{b:02x}")).collect()
    }

    /// Una chiave ricavata da questa per un altro uso: non si confonde con quella dei blocchi.
    pub fn derive(&self, info: &[u8]) -> GroupKey {
        let mut k = [0u8; 32];
        self.expand(info, &mut k);
        GroupKey(k)
    }

    pub fn hex(&self) -> String {
        self.0.iter().map(|b| format!("{b:02x}")).collect()
    }

    fn cipher(&self) -> XChaCha20Poly1305 {
        let mut k = [0u8; 32];
        self.expand(b"seal", &mut k);
        let c = XChaCha20Poly1305::new((&k).into());
        k.zeroize();
        c
    }
}

fn aad(head: &[u8], group: &str) -> Vec<u8> {
    let mut a = head.to_vec();
    a.extend_from_slice(group.as_bytes());
    a
}

/// Sigilla `plain`. `counter` è il contatore del dispositivo (da far avanzare ogni volta).
pub fn seal(key: &GroupKey, group: &str, counter: u64, plain: &[u8]) -> CoreResult<Vec<u8>> {
    let mut nonce = [0u8; NONCE];
    getrandom::getrandom(&mut nonce[..16]).map_err(|e| CoreError::new("random", format!("Numeri casuali non disponibili: {e}")))?;
    nonce[16..].copy_from_slice(&counter.to_be_bytes());
    let mut out = Vec::with_capacity(HEAD + NONCE + plain.len() + 16);
    out.extend_from_slice(MAGIC);
    out.push(VERSION);
    out.push(ALG_XCHACHA20POLY1305);
    out.extend_from_slice(&key.id());
    let ct = key
        .cipher()
        .encrypt(XNonce::from_slice(&nonce), Payload { msg: plain, aad: &aad(&out, group) })
        .map_err(|_| CoreError::new("seal", "Cifratura non riuscita"))?;
    out.extend_from_slice(&nonce);
    out.extend_from_slice(&ct);
    Ok(out)
}

/// Apre un blocco. Errori: `bad_block` (non è un blocco o è di una versione che non conosco),
/// `wrong_key` (id chiave diverso), `auth_failed` (alterato, o gruppo sbagliato).
pub fn open(key: &GroupKey, group: &str, block: &[u8]) -> CoreResult<Vec<u8>> {
    if block.len() < MIN_BLOCK || &block[..4] != MAGIC {
        return Err(CoreError::new("bad_block", "Non è un blocco di WellCraft"));
    }
    if block[4] != VERSION || block[5] != ALG_XCHACHA20POLY1305 {
        return Err(CoreError::new("bad_block", "Blocco di una versione di WellCraft che questa app non conosce: aggiornala"));
    }
    if block[6..HEAD] != key.id() {
        return Err(CoreError::new("wrong_key", "La chiave non è quella di questo gruppo"));
    }
    let nonce = &block[HEAD..HEAD + NONCE];
    key.cipher()
        .decrypt(XNonce::from_slice(nonce), Payload { msg: &block[HEAD + NONCE..], aad: &aad(&block[..HEAD], group) })
        .map_err(|_| CoreError::new("auth_failed", "Blocco alterato o di un altro gruppo: scartato"))
}

/// Il nonce di un blocco (per le prove).
#[cfg(test)]
pub fn nonce_of(block: &[u8]) -> &[u8] {
    &block[HEAD..HEAD + NONCE]
}
