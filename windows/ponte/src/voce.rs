//! La dettatura. La voce non esce dal computer: la trascrive `wellcraft-voce.exe` (windows/voce), un programma a parte che non usa la rete e riceve l'audio
//! dallo standard input. Niente audio sul disco. Dalla rete arriva una cosa sola, il modello, e solo quando la persona lo chiede.

use crate::assistente::processo::tree;
use crate::rete;
use base64::Engine;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering::SeqCst};
use std::sync::{Arc, Mutex};
use std::time::Duration;

/// Whisper «small» di OpenAI (MIT), ridotto a 5 bit da ggml-org. Versione e impronta fissate: se il file cambia non si usa.
const MODELLO: &str = "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-small-q5_1.bin";
const FILE: &str = "ggml-small-q5_1.bin";
const PESO: u64 = 190_085_487;
const IMPRONTA: &str = "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb";
/// Trenta secondi di voce, 16 bit a 16 kHz: la pagina la manda a pezzi più corti.
const AUDIO: usize = 30 * 16_000 * 2;
const MEMORIA: usize = 1536 << 20;
/// Come si scrivono i numeri di una serie e le quantità: la frase d'esempio insegna la forma, non entra nel testo.
const ESEMPI: [&str; 2] = ["Panca piana, 3 serie da 8 con 70 kg. Stacchi, squat, trazioni. 80 g di pasta.", "Bench press, 3 sets of 8 at 70 kg. Deadlifts, squats, pull-ups. 80 g of pasta."];

#[derive(Default)]
struct Scarico {
    byte: AtomicU64,
    basta: AtomicBool,
    finito: AtomicBool,
    guasto: Mutex<Option<&'static str>>,
}
static SCARICO: Mutex<Option<Arc<Scarico>>> = Mutex::new(None);
fn scarico() -> std::sync::MutexGuard<'static, Option<Arc<Scarico>>> {
    SCARICO.lock().unwrap_or_else(|e| e.into_inner())
}

/// Accanto all'archivio, anche per la prova: non è un dato della persona e pesa. Fuori da Windows solo dove lo dice chi sviluppa.
fn cartella() -> Option<PathBuf> {
    crate::data_dir().or_else(|| std::env::var_os("WC_VOCE").map(PathBuf::from)).map(|d| d.join("Voce"))
}
fn motore() -> Option<PathBuf> {
    let n = if cfg!(windows) { "wellcraft-voce.exe" } else { "wellcraft-voce" };
    std::env::current_exe().ok()?.parent().map(|d| d.join(n)).filter(|p| p.is_file())
}
/// Le istruzioni con cui è compilato il motore. Mancano nei processori di prima del 2013 circa e in alcuni ARM che imitano un x64.
fn adatto() -> bool {
    #[cfg(target_arch = "x86_64")]
    return is_x86_feature_detected!("avx2") && is_x86_feature_detected!("fma") && is_x86_feature_detected!("f16c") && is_x86_feature_detected!("bmi2");
    #[cfg(not(target_arch = "x86_64"))]
    false
}
fn modello() -> Option<PathBuf> {
    cartella().map(|d| d.join(FILE)).filter(|p| p.metadata().is_ok_and(|m| m.len() == PESO))
}

pub fn call(cmd: &str, a: &Value) -> Result<Value, (String, String)> {
    let no = |c: &str| (c.to_string(), "La dettatura non riesce.".to_string());
    match cmd {
        "voce.stato" => Ok(stato()),
        "voce.scarica" => {
            let d = cartella().ok_or_else(|| no("cartella"))?;
            let mut s = scarico();
            if modello().is_none() && !s.as_ref().is_some_and(|s| !s.finito.load(SeqCst)) {
                let mio = Arc::new(Scarico::default());
                *s = Some(mio.clone());
                std::thread::spawn(move || {
                    let esito = scarica(MODELLO, &d, PESO, IMPRONTA, &mio);
                    *mio.guasto.lock().unwrap() = esito.err();
                    mio.finito.store(true, SeqCst);
                });
            }
            drop(s);
            Ok(stato())
        }
        "voce.annulla" => {
            if let Some(s) = scarico().take() {
                s.basta.store(true, SeqCst);
            }
            Ok(stato())
        }
        "voce.togli" => {
            if let Some(p) = cartella().map(|d| d.join(FILE)).filter(|p| p.exists()) {
                std::fs::remove_file(p).map_err(|_| no("file"))?;
            }
            Ok(stato())
        }
        "voce.trascrivi" => {
            let audio = a["audio"].as_str().and_then(|t| base64::engine::general_purpose::STANDARD.decode(t).ok()).filter(|b| b.len() <= AUDIO).ok_or_else(|| no("arg"))?;
            let (m, e) = (modello().ok_or_else(|| no("modello"))?, motore().filter(|_| adatto()).ok_or_else(|| no("motore"))?);
            if muto(&audio) {
                return Ok(json!({ "testo": "" }));
            }
            let t = trascrivi(&e, &m, a["lingua"] == "en", audio, Duration::from_secs(120)).ok_or_else(|| no("motore"))?;
            Ok(json!({ "testo": pulito(&t) }))
        }
        _ => Err(no("arg")),
    }
}

fn stato() -> Value {
    let s = scarico().clone();
    json!({ "si_puo": adatto() && motore().is_some(), "pronto": modello().is_some(), "peso": PESO,
        "scarico": s.as_ref().filter(|s| !s.finito.load(SeqCst)).map(|s| s.byte.load(SeqCst)), "guasto": s.and_then(|s| *s.guasto.lock().unwrap()) })
}

/// Scarica in un file provvisorio e gli dà il nome vero solo se peso e impronta sono quelli attesi.
fn scarica(url: &str, dir: &Path, peso: u64, impronta: &str, s: &Scarico) -> Result<(), &'static str> {
    std::fs::create_dir_all(dir).map_err(|_| "disco")?;
    let a = dir.join(format!("{FILE}.{}.parte", std::process::id()));
    let esito = (|| {
        let mut da = rete::apri(url, &["huggingface.co", "hf.co"], Duration::from_secs(3600)).map_err(|_| "rete")?;
        let (mut f, mut h, mut b, mut n) = (std::fs::File::create(&a).map_err(|_| "disco")?, Sha256::new(), vec![0; 1 << 16], 0u64);
        loop {
            if s.basta.load(SeqCst) {
                return Err("annullato");
            }
            let k = da.read(&mut b).map_err(|_| "rete")?;
            if k == 0 {
                break;
            }
            n += k as u64;
            if n > peso {
                return Err("diverso");
            }
            h.update(&b[..k]);
            f.write_all(&b[..k]).map_err(|_| "disco")?;
            s.byte.store(n, SeqCst);
        }
        if n < peso {
            return Err("rete");
        }
        if format!("{:x}", h.finalize()) != impronta {
            return Err("diverso");
        }
        f.sync_all().map_err(|_| "disco")?;
        drop(f);
        std::fs::rename(&a, dir.join(FILE)).map_err(|_| "disco")
    })();
    if esito.is_err() {
        let _ = std::fs::remove_file(&a);
    }
    esito
}

fn trascrivi(motore: &Path, modello: &Path, inglese: bool, audio: Vec<u8>, attesa: Duration) -> Option<String> {
    let mut c = Command::new(motore);
    c.stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null());
    tree::prepare(&mut c);
    let (mut figlio, gruppo) = tree::spawn_within(&mut c, MEMORIA).ok()?;
    let (mut a, mut da) = (figlio.stdin.take()?, figlio.stdout.take()?);
    let mut testa = format!("{}\n{}\n{}\n", if inglese { "en" } else { "it" }, ESEMPI[inglese as usize], modello.to_str()?).into_bytes();
    std::thread::spawn(move || {
        testa.extend(audio);
        drop(a.write_all(&testa));
    });
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let mut t = vec![];
        let _ = tx.send(da.by_ref().take(1 << 16).read_to_end(&mut t).ok().map(|_| t));
    });
    let t = rx.recv_timeout(attesa).ok().flatten();
    if t.is_none() {
        gruppo.kill();
    }
    let bene = figlio.wait().is_ok_and(|s| s.success());
    t.filter(|_| bene).and_then(|t| String::from_utf8(t).ok())
}

/// Nessun decimo di secondo sopra i -55 dB: non ha parlato nessuno, e il modello inventerebbe.
fn muto(audio: &[u8]) -> bool {
    let c: Vec<f64> = audio.chunks_exact(2).map(|b| i16::from_le_bytes([b[0], b[1]]) as f64 / 32768.0).collect();
    c.chunks(1600).all(|x| (x.iter().map(|v| v * v).sum::<f64>() / x.len() as f64).sqrt() < 0.00178)
}

/// Nel silenzio il modello a volte inventa le frasi con cui finiscono i video da cui ha imparato: non le ha dette la persona.
fn pulito(t: &str) -> String {
    let t = t.split_whitespace().collect::<Vec<_>>().join(" ");
    let b = t.to_lowercase();
    if ["amara.org", "sottotitoli creati", "sottotitoli e revisione", "sottotitoli a cura", "grazie per la visione", "grazie per aver guardato", "thanks for watching", "thank you for watching", "subtitles by"].iter().any(|x| b.contains(x)) || !t.chars().any(char::is_alphanumeric) {
        return String::new();
    }
    t
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn what_nobody_said_is_dropped() {
        assert_eq!(pulito(" Sottotitoli creati dalla comunità Amara.org"), "");
        assert_eq!(pulito(" ..."), "");
        assert_eq!(pulito("  Oggi 3 serie\n da 8. "), "Oggi 3 serie da 8.");
    }

    #[test]
    fn silence_is_never_sent_to_the_model() {
        let suono = |v: i16| (0..16_000).flat_map(|i| (if i % 2 == 0 { v } else { -v }).to_le_bytes()).collect::<Vec<u8>>();
        assert!(muto(&[]) && muto(&suono(0)) && muto(&suono(40)));
        assert!(!muto(&suono(400)));
        let mut parola = suono(0);
        parola.extend(suono(900).iter().take(6400));
        assert!(!muto(&parola));
    }

    #[test]
    fn audio_too_long_or_without_a_model_is_refused() {
        let c = |a: Value| call("voce.trascrivi", &a).unwrap_err().0;
        assert_eq!(c(json!({})), "arg");
        assert_eq!(c(json!({ "audio": base64::engine::general_purpose::STANDARD.encode(vec![0; AUDIO + 2]) })), "arg");
        if cartella().is_none() {
            assert_eq!(c(json!({ "audio": "AAAA" })), "modello");
        }
    }

    /// Va in rete: il modello più piccolo dello stesso deposito, con l'impronta giusta e con una sbagliata. Non lascia avanzi.
    #[test]
    #[ignore]
    fn rete_vera() {
        let (d, u) = (tempfile::tempdir().unwrap(), "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-tiny-q5_1.bin");
        let (n, h) = (32_152_673, "818710568da3ca15689e31a743197b520007872ff9576237bda97bd1b469c3d7");
        assert_eq!(scarica(u, d.path(), n, &"0".repeat(64), &Scarico::default()), Err("diverso"));
        let fermo = Scarico::default();
        fermo.basta.store(true, SeqCst);
        assert_eq!(scarica(u, d.path(), n, h, &fermo), Err("annullato"));
        assert_eq!(std::fs::read_dir(d.path()).unwrap().count(), 0);
        assert_eq!(scarica(u, d.path(), n, h, &Scarico::default()), Ok(()));
        assert_eq!(std::fs::read_dir(d.path()).unwrap().count(), 1);
    }
}
