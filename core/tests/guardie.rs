//! Guardie di progetto: regole di privacy, licenze e dispositivo medico che una modifica distratta può rompere.
//! Se una fallisce, prima si decide, poi si aggiorna l'elenco.

use serde_json::Value;
use std::collections::BTreeSet;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use wellcraft_core::{dispatch, store, sync, AREAS};

fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).parent().unwrap().to_path_buf()
}

fn read(rel: &str) -> String {
    fs::read_to_string(root().join(rel)).unwrap_or_else(|e| panic!("{rel}: {e}"))
}

/// Tutti i file sotto una cartella, come percorsi relativi alla radice del repository.
fn files(rel: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut todo = vec![root().join(rel)];
    while let Some(d) = todo.pop() {
        for e in fs::read_dir(&d).unwrap().flatten() {
            let p = e.path();
            if p.is_dir() {
                todo.push(p);
            } else if p.file_name().is_some_and(|n| n != ".DS_Store") {
                out.push(p.strip_prefix(root()).unwrap().to_str().unwrap().replace(std::path::MAIN_SEPARATOR, "/"));
            }
        }
    }
    out.sort();
    out
}

fn swift() -> Vec<(String, String)> {
    ["apple/App", "mac/App"].iter().flat_map(|d| files(d)).filter(|f| f.ends_with(".swift")).map(|f| (f.clone(), read(&f))).collect()
}

/// Righe di codice (niente commenti su riga intera).
fn code(text: &str) -> impl Iterator<Item = (usize, &str)> {
    text.lines().enumerate().map(|(i, l)| (i + 1, l)).filter(|(_, l)| !l.trim_start().starts_with("//"))
}

/// I testi fra virgolette di una riga.
fn strings(line: &str) -> Vec<String> {
    line.replace("\\\"", "'").split('"').skip(1).step_by(2).map(|s| s.to_lowercase()).collect()
}

// ---------- L-01: licenze delle librerie (LIC-7) ----------

const LICENSES: &[&str] = &["MIT", "Apache-2.0", "BSD-2-Clause", "BSD-3-Clause", "ISC", "Zlib", "MPL-2.0"];
/// Fuori dall'elenco LIC-7, una libreria per volta: `unicode-ident` serve solo a compilare (da confermare);
/// `webpki-roots` è l'elenco dei certificati con cui si riconosce il server in https (ammessa).
const EXCEPTIONS: &[(&str, &str)] = &[("unicode-ident", "Unicode-3.0"), ("webpki-roots", "CDLA-Permissive-2.0")];

/// Espressione SPDX: basta un ramo di un OR, servono tutti quelli di un AND.
fn license_ok(name: &str, expr: &str) -> bool {
    let e = expr.replace('/', " OR ").replace('(', " ( ").replace(')', " ) ");
    let tokens: Vec<&str> = e.split_whitespace().collect();
    fn or(t: &[&str], i: &mut usize, n: &str) -> bool {
        let mut v = and(t, i, n);
        while t.get(*i) == Some(&"OR") {
            *i += 1;
            v |= and(t, i, n);
        }
        v
    }
    fn and(t: &[&str], i: &mut usize, n: &str) -> bool {
        let mut v = atom(t, i, n);
        while t.get(*i) == Some(&"AND") {
            *i += 1;
            v &= atom(t, i, n);
        }
        v
    }
    fn atom(t: &[&str], i: &mut usize, n: &str) -> bool {
        let Some(&x) = t.get(*i) else { return false };
        *i += 1;
        if x == "(" {
            let v = or(t, i, n);
            *i += 1;
            return v;
        }
        if t.get(*i) == Some(&"WITH") {
            *i += 2;
            return false; // un'eccezione di licenza si valuta a mano
        }
        LICENSES.contains(&x) || EXCEPTIONS.contains(&(n, x))
    }
    let mut i = 0;
    or(&tokens, &mut i, name) && i == tokens.len()
}

fn packages(manifest: &str) -> Vec<Value> {
    let out = Command::new(std::env::var("CARGO").unwrap_or("cargo".into()))
        .args(["metadata", "--format-version", "1", "--locked", "--manifest-path"])
        .arg(root().join(manifest))
        .output()
        .unwrap();
    assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stderr));
    let v: Value = serde_json::from_slice(&out.stdout).unwrap();
    v["packages"].as_array().unwrap().iter().filter(|p| !p["source"].is_null()).cloned().collect()
}

#[test]
fn spdx_expressions_are_read_correctly() {
    assert!(license_ok("x", "MIT OR Apache-2.0 OR LGPL-2.1-or-later"));
    assert!(license_ok("x", "MIT/Apache-2.0"));
    assert!(!license_ok("x", "MIT AND GPL-3.0-only"));
    assert!(!license_ok("x", "(MIT OR Apache-2.0) AND Unicode-3.0"));
    assert!(license_ok("unicode-ident", "(MIT OR Apache-2.0) AND Unicode-3.0"));
    assert!(!license_ok("x", "AGPL-3.0-only"));
    assert!(!license_ok("x", ""));
}

#[test]
fn every_library_has_an_allowed_license_and_is_listed_in_the_app() {
    let listed = read("apple/App/licenze.txt");
    for m in ["core/Cargo.toml", "relay/Cargo.toml"] {
        for p in packages(m) {
            let (name, version, lic) = (p["name"].as_str().unwrap(), p["version"].as_str().unwrap(), p["license"].as_str().unwrap_or(""));
            assert!(license_ok(name, lic), "{name}: licenza non ammessa da LIC-7: «{lic}»");
            if m.starts_with("core") {
                assert!(listed.contains(&format!("{name} {version} — ")), "{name} {version} manca in apple/App/licenze.txt: lancia scripts/licenze.py");
            }
        }
    }
}

// ---------- L-02: provenienza di ogni risorsa ----------

#[test]
fn every_asset_has_a_declared_origin() {
    let list = read("docs/compliance/provenienze.tsv");
    let known: Vec<&str> = list.lines().filter(|l| !l.starts_with('#')).filter_map(|l| l.split('\t').next()).collect();
    for f in ["apple/App", "mac/App"].iter().flat_map(|d| files(d)) {
        if f.ends_with(".swift") || f.ends_with("Contents.json") {
            continue;
        }
        let ok = known.iter().any(|k| k.strip_suffix('*').map_or(f == *k, |p| f.starts_with(p)));
        assert!(ok, "{f}: aggiungi da dove viene in docs/compliance/provenienze.tsv");
    }
}

// ---------- Niente librerie Swift di terzi, niente tracciamento, rete solo dove è dichiarata ----------

/// Speech: solo la dettatura, riconosciuta sul dispositivo. CoreMotion: solo il movimento durante il sonno.
const FRAMEWORKS: &[&str] = &[
    "AVFoundation", "ActivityKit", "AppIntents", "AppKit", "AudioToolbox", "Charts", "Combine", "Compression", "CoreImage", "CoreLocation", "CoreMotion", "CryptoKit",
    "Foundation", "HealthKit", "ImageIO", "LocalAuthentication", "MapKit", "PDFKit", "PhotosUI", "QuartzCore", "QuickLook", "Security", "Speech", "SwiftUI",
    "UIKit", "UniformTypeIdentifiers", "UserNotifications", "Vision", "VisionKit", "WellCraftCore", "WidgetKit", "os",
];
/// Indirizzi ammessi nel codice: Open Food Facts (spento di base), la casella di sincronizzazione, le pagine che si aprono nel browser
/// (fra queste l'informativa dell'app su wellcraft.eu e le pagine per installare Claude Code e Codex: si aprono nel browser e non scambiano dati).
const HOSTS: &[&str] = &["wellcraft.eu", "world.openfoodfacts.org", "search.openfoodfacts.org", "127.0.0.1", "homeserver", "chatgpt.com", "claude.ai", "claude.com", "developers.openai.com", "gemini.google.com", "muse.ai", "www.mozilla.org"];
/// Gli unici file che possono aprire connessioni.
const NETWORK: &[&str] = &["apple/App/SyncKit.swift", "apple/App/NutritionOnline.swift", "apple/App/MoreConnect.swift"];

#[test]
fn swift_uses_only_apple_frameworks() {
    for (f, text) in swift() {
        for (n, l) in code(&text) {
            let l = l.trim_start().trim_start_matches("@preconcurrency ").trim_start_matches("@testable ");
            let Some(m) = l.strip_prefix("import ") else { continue };
            let m = m.split_whitespace().find(|w| !["struct", "class", "enum", "func"].contains(w)).unwrap_or("");
            let m = m.split('.').next().unwrap();
            // Sparkle: solo gli aggiornamenti di Desk, dal sito e con firma.
            assert!(FRAMEWORKS.contains(&m) || (m == "Sparkle" && f == "mac/App/MacUpdates.swift"), "{f}:{n}: «{m}» non è in elenco. Una libreria nuova può far uscire dati: prima si decide.");
        }
    }
}

#[test]
fn network_addresses_are_all_declared() {
    for (f, text) in swift() {
        for (n, l) in code(&text) {
            assert!(!l.contains("URLSession") || NETWORK.contains(&f.as_str()), "{f}:{n}: connessione di rete fuori dai file dichiarati");
            for part in l.split("http://").skip(1).chain(l.split("https://").skip(1)) {
                let host: String = part.chars().take_while(|c| c.is_ascii_alphanumeric() || *c == '.' || *c == '-').collect();
                assert!(host.is_empty() || HOSTS.contains(&host.as_str()), "{f}:{n}: indirizzo non dichiarato «{host}»");
            }
        }
    }
}

#[test]
fn privacy_manifest_declares_no_tracking() {
    let p = read("apple/App/PrivacyInfo.xcprivacy").split_whitespace().collect::<String>();
    assert!(p.contains("<key>NSPrivacyTracking</key><false/>"));
    // Nessun server di WellCraft, quindi nessun dato raccolto. Se torna un servizio ospitato, qui si dichiarano i tipi.
    assert!(p.contains("<key>NSPrivacyCollectedDataTypes</key><array/>"));
    let shown = read("apple/App/DesignSystem.swift").split_whitespace().collect::<String>();
    assert!(shown.contains("#ifWC_PROSstaticlethidesUnfinished=false#elsestaticlethidesUnfinished=true"), "inviti e servizi ospitati sono nascosti di base");
}

// ---------- Ogni tabella è classificata ----------

#[test]
fn every_table_is_classified() {
    let list = read("docs/compliance/tabelle.tsv");
    let rows: Vec<Vec<&str>> = list.lines().filter(|l| !l.starts_with('#') && !l.is_empty()).map(|l| l.split('\t').collect()).collect();
    let named: BTreeSet<&str> = rows.iter().map(|r| r[0]).collect();
    let real: BTreeSet<&str> = AREAS.iter().flat_map(|a| a.tables.iter().copied()).collect();
    assert_eq!(named, real, "docs/compliance/tabelle.tsv e le tabelle del nucleo non coincidono");

    let health: BTreeSet<&str> = rows.iter().filter(|r| r[1] == "salute").map(|r| r[0]).collect();
    assert_eq!(health, sync::sensitive_tables().into_iter().collect(), "le tabelle «salute» devono essere quelle di sync::sensitive_tables");

    let c = store::open(":memory:").unwrap();
    let dump = dispatch(&c, "system.export_all", &Value::Null).unwrap();
    let out: BTreeSet<&str> = dump["tables"].as_object().unwrap().keys().map(String::as_str).collect();
    let declared: BTreeSet<&str> = rows.iter().filter(|r| r[2] == "sì").map(|r| r[0]).collect();
    assert_eq!(declared, out, "colonna «esporta»");
}

// ---------- Dispositivo medico. Parole che darebbero a WellCraft una destinazione d'uso medica ----------

/// Locuzioni della nota del 7-12-2026. Solo quelle non ambigue: «normale», «rischio», «recupero» servono anche per altro.
const MEDICAL: &[&str] = &[
    "diagnosi", "diagnostic", "riabilitazion", "recupero da infortun", "medico personale", "assistente sanitario", "monitora la tua salute",
    "anomali", "fuori norma", "fuori dalla norma", "valori normali", "valore normale", "intervallo di riferimento", "valori di riferimento",
    "rischio cardio", "rischio di malatt", "ovulazion", "fertilit", "interazioni tra farmaci", "dose consigliata", "cura la ", "previene",
];
/// Frasi che contengono una di quelle parole per negarla.
const DENIALS: &[&str] = &["non è un dispositivo medico", "non è destinat", "non fa diagnosi", "non dà consigli clinici", "nessuna diagnosi"];

fn medical(text: &str) -> Option<&'static str> {
    let t = text.to_lowercase();
    if DENIALS.iter().any(|d| t.contains(d)) {
        return None;
    }
    MEDICAL.iter().find(|w| t.contains(*w)).copied()
}

#[test]
fn no_text_gives_the_app_a_medical_purpose() {
    assert_eq!(medical("Valori normali"), Some("valori normali"));
    assert_eq!(medical("WellCraft non è un dispositivo medico e non fa diagnosi"), None);
    for (f, text) in swift() {
        for (n, l) in code(&text) {
            for s in strings(l) {
                if let Some(w) = medical(&s) {
                    panic!("{f}:{n}: «{w}» in «{s}»");
                }
            }
        }
    }
    // Ciò che legge la tua IA: descrizioni degli strumenti e guide.
    for f in ["core/src/bin/wellcraft-mcp/tools.rs", "core/src/bin/wellcraft-mcp/prompts.rs"] {
        for (n, l) in read(f).lines().enumerate() {
            for s in strings(l) {
                if let Some(w) = medical(&s) {
                    panic!("{f}:{}: «{w}» in «{s}»", n + 1);
                }
            }
        }
    }
}

#[test]
fn the_tools_for_the_ai_keep_saying_not_to_interpret_health() {
    let main = read("core/src/bin/wellcraft-mcp/main.rs");
    assert!(main.contains("non interpretare valori né dare indicazioni mediche"), "istruzioni MCP");
    assert!(read("apple/App/MoreInfoScreens.swift").contains("WellCraft non è un dispositivo medico"), "«Fonti e licenze»");
}

/// Un'impostazione nuova entra nella guida iniziale o fra le escluse, con il suo motivo.
#[test]
fn every_setting_is_in_the_first_guide_or_excluded_with_a_reason() {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).parent().unwrap();
    let out = std::process::Command::new("python3").arg("scripts/controlla-guida.py").current_dir(root).output().expect("python3");
    assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stdout));
}
