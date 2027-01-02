//! Ciò che la pagina non può fare da sola: scegliere, leggere, salvare e aprire file, aprire un indirizzo, sapere se il disco è cifrato.
//! Ogni comando accetta solo file scelti dalla persona o file delle cartelle dell'app.

use base64::{engine::general_purpose::STANDARD, Engine};
use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use tauri_plugin_dialog::DialogExt;
use wellcraft_ponte::{cartelle, files};

type Esito<T> = Result<T, Value>;
fn no(e: impl std::fmt::Display) -> Value {
    json!({ "code": "file", "message": e.to_string() })
}
fn casa() -> Esito<PathBuf> {
    wellcraft_ponte::root().ok_or_else(|| no("L'archivio non è ancora aperto."))
}

#[tauri::command(async)]
pub fn scegli_file(app: tauri::AppHandle, titolo: Option<String>, estensioni: Option<Vec<String>>, multiplo: Option<bool>) -> Value {
    let mut d = app.dialog().file();
    if let Some(t) = titolo {
        d = d.set_title(t);
    }
    if let Some(e) = estensioni.filter(|e| !e.is_empty()) {
        let e: Vec<&str> = e.iter().map(String::as_str).collect();
        d = d.add_filter(e.iter().map(|x| format!("*.{x}")).collect::<Vec<_>>().join(", "), &e);
    }
    let scelti = if multiplo == Some(true) { d.blocking_pick_files().unwrap_or_default() } else { d.blocking_pick_file().into_iter().collect() };
    files::choose(&scelti.into_iter().filter_map(|p| p.into_path().ok()).collect::<Vec<_>>())
}

#[tauri::command(async)]
pub fn leggi_testo(percorso: String) -> Esito<String> {
    files::read_chosen(&percorso).map(|b| files::text(&b)).map_err(no)
}

#[tauri::command(async)]
pub fn leggi_dati(percorso: String) -> Esito<String> {
    files::read_chosen(&percorso).map(|b| STANDARD.encode(b)).map_err(no)
}

/// Un pezzo di uno ZIP scelto: la pagina ne legge l'elenco e poi un file per volta.
#[tauri::command(async)]
pub fn leggi_pezzo(percorso: String, da: u64, lungo: u64) -> Esito<String> {
    files::read_piece(&percorso, da, lungo).map(|b| STANDARD.encode(b)).map_err(no)
}

/// Dove salvare: solo la scelta. Serve ai comandi del nucleo che scrivono da sé (copia dell'archivio, esportazioni).
#[tauri::command(async)]
pub fn scegli_destinazione(app: tauri::AppHandle, nome: String) -> Option<String> {
    let est = nome.rsplit_once('.').map(|x| x.1.to_string()).unwrap_or_default();
    let d = app.dialog().file().set_file_name(&nome).add_filter(format!("*.{est}"), &[&est]);
    d.blocking_save_file().and_then(|p| p.into_path().ok()).map(|p| {
        files::allow(&p);
        p.to_string_lossy().into_owned()
    })
}

/// Dove creare una cartella nuova chiamata `nome`: solo la scelta, il percorso comprende già il nome.
#[tauri::command(async)]
pub fn scegli_cartella(app: tauri::AppHandle, nome: String) -> Option<String> {
    let p = app.dialog().file().blocking_pick_folder()?.into_path().ok()?.join(nome.replace(['/', '\\', ':'], "-"));
    files::allow(&p);
    Some(p.to_string_lossy().into_owned())
}

#[tauri::command(async)]
pub fn salva_file(app: tauri::AppHandle, nome: String, testo: Option<String>, base64: Option<String>) -> Esito<Value> {
    let dati = match (testo, base64) {
        // Il segno iniziale serve a Excel per leggere bene gli accenti di un CSV.
        (Some(t), _) if nome.ends_with(".csv") && !t.starts_with('\u{feff}') => format!("\u{feff}{t}").into_bytes(),
        (Some(t), _) => t.into_bytes(),
        (_, Some(b)) => STANDARD.decode(b).map_err(no)?,
        _ => return Err(no("Niente da salvare.")),
    };
    let Some(p) = scegli_destinazione(app, nome) else { return Ok(Value::Null) };
    // Mai a metà: si scrive accanto e si rinomina, così il file di prima resta buono se qualcosa va storto.
    wellcraft_ponte::archivio::write(p.as_ref(), &dati).map_err(no)?;
    Ok(json!({ "percorso": p }))
}

#[tauri::command(async)]
pub fn aggiungi_documento(cartella: String, percorso: Option<String>, nome: Option<String>, base64: Option<String>) -> Esito<Value> {
    match (percorso, nome, base64) {
        (Some(p), None, None) => files::add(&casa()?, &cartella, &p).map_err(no),
        (None, Some(n), Some(b)) => files::add_bytes(&casa()?, &cartella, &n, STANDARD.decode(b).map_err(no)?).map_err(no),
        _ => Err(no("Niente da salvare.")),
    }
}

/// L'inizio del testo di un nostro PDF, per proporre data e tipo. Vuoto se non si legge.
#[tauri::command(async)]
pub fn testo_pdf(cartella: String, file: String) -> Esito<String> {
    let b = std::fs::read(mio(&cartella, &file)?).map_err(no)?;
    Ok(wellcraft_ponte::pdf::text(&std::env::current_exe().map_err(no)?, b, std::time::Duration::from_secs(8)))
}

/// Un nostro PDF da mostrare nella pagina: una copia senza script. L'originale resta com'è.
#[tauri::command(async)]
pub fn vedi_pdf(cartella: String, file: String) -> Esito<String> {
    let b = std::fs::read(mio(&cartella, &file)?).map_err(no)?;
    wellcraft_ponte::pdf::view(&std::env::current_exe().map_err(no)?, b, std::time::Duration::from_secs(20)).map(|b| STANDARD.encode(b)).ok_or_else(|| no("Il file non si apre."))
}

/// La persona sceglie una cartella da guardare per quell'area. Risponde col nome, nullo se ci ripensa.
#[tauri::command(async)]
pub fn guarda_cartella(app: tauri::AppHandle, area: String, titolo: String) -> Esito<Option<String>> {
    let Some(p) = app.dialog().file().set_title(titolo).blocking_pick_folder().and_then(|p| p.into_path().ok()) else { return Ok(None) };
    let casa = casa()?;
    cartelle::set(&casa, &area, Some(&p)).map_err(no)?;
    cartelle::name(&casa, &area).map_err(no)
}
#[tauri::command(async)]
pub fn cartella_guardata(area: String) -> Esito<Option<String>> {
    cartelle::name(&casa()?, &area).map_err(no)
}
#[tauri::command(async)]
pub fn non_guardare(area: String) -> Esito<()> {
    cartelle::set(&casa()?, &area, None).map_err(no)
}
#[tauri::command(async)]
pub fn file_nuovi(area: String, estensioni: Vec<String>) -> Esito<Value> {
    cartelle::fresh(&casa()?, &area, &estensioni).map_err(no)
}
/// Importato, o da non proporre più: la prossima volta non torna.
#[tauri::command(async)]
pub fn file_visto(area: String, percorso: String, segno: String) -> Esito<()> {
    cartelle::saw(&casa()?, &area, Path::new(&percorso), &segno).map_err(no)
}

fn mio(cartella: &str, file: &str) -> Esito<PathBuf> {
    files::own(&casa()?, cartella, file).filter(|p| p.is_file()).ok_or_else(|| no("Il file non è su questo computer."))
}

#[tauri::command(async)]
pub fn leggi_documento(cartella: String, file: String) -> Esito<String> {
    std::fs::read(mio(&cartella, &file)?).map(|b| STANDARD.encode(b)).map_err(no)
}

/// Lo apre con il programma scelto in Windows per quel tipo di file. I tipi ammessi sono solo documenti, mai programmi.
#[tauri::command(async)]
pub fn apri_documento(cartella: String, file: String) -> Esito<()> {
    esplora(|c| c.arg(mio(&cartella, &file)?).spawn().map(drop).map_err(no))
}

#[tauri::command(async)]
pub fn mostra_documento(cartella: String, file: String) -> Esito<()> {
    let p = mio(&cartella, &file)?;
    esplora(|c| {
        let mut a = std::ffi::OsString::from("/select,");
        a.push(p);
        c.arg(a).spawn().map(drop).map_err(no)
    })
}

#[tauri::command(async)]
pub fn togli_file(files: Vec<String>) -> Esito<Vec<String>> {
    Ok(files::remove(&casa()?, &files))
}

#[tauri::command(async)]
pub fn elenca_file() -> Esito<Vec<String>> {
    files::present(&casa()?).map_err(no)
}

/// Controlla i file rimasti senza una voce. Nullo con i dati di prova: lì non si tocca nessun file.
#[tauri::command(async)]
pub fn controlla_file(chiesti: Vec<String>) -> Esito<Option<serde_json::Value>> {
    if super::demo() {
        return Ok(None);
    }
    files::keep(&casa()?, &chiesti).map(Some).map_err(|e| no(e.message))
}

#[tauri::command(async)]
pub fn apri_indirizzo(url: String) -> Esito<()> {
    if !(url.starts_with("https://") || url.starts_with("mailto:")) || url.contains(['"', '\n', '\r']) {
        return Err(no("Indirizzo non ammesso."));
    }
    esplora(|c| c.arg(&url).spawn().map(drop).map_err(no))
}

/// La pagina di Windows dove si riaccendono le notifiche.
#[tauri::command]
pub fn impostazioni_avvisi() -> Esito<()> {
    esplora(|c| c.arg("ms-settings:notifications").spawn().map(drop).map_err(no))
}

/// La pagina di Windows dove si permette il microfono ai programmi.
#[tauri::command]
pub fn impostazioni_microfono() -> Esito<()> {
    esplora(|c| c.arg("ms-settings:privacy-microphone").spawn().map(drop).map_err(no))
}

fn esplora(f: impl FnOnce(&mut std::process::Command) -> Esito<()>) -> Esito<()> {
    let win = std::env::var_os("SystemRoot").map(PathBuf::from).ok_or_else(|| no("Solo su Windows."))?;
    f(&mut std::process::Command::new(win.join("explorer.exe")))
}

/// La pagina di Windows sulla crittografia del dispositivo.
#[tauri::command]
pub fn impostazioni_disco() -> Esito<()> {
    esplora(|c| c.arg("ms-settings:deviceencryption").spawn().map(drop).map_err(no))
}

/// C'è una versione nuova sul nostro sito? Nullo se questa è l'ultima. Chi chiama decide se e quando: qui non parte niente da solo.
#[tauri::command(async)]
pub fn cerca_aggiornamenti(app: tauri::AppHandle) -> Esito<Value> {
    wellcraft_ponte::aggiornamenti::cerca(&app.package_info().version.to_string()).map_err(|g| json!({ "code": "rete", "message": format!("{g:?}") }))
}

/// Il disco dei dati è cifrato? Nullo se Windows non lo dice. Non serve essere amministratori.
#[tauri::command(async)]
pub fn disco_cifrato() -> Option<bool> {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        let root = wellcraft_ponte::root()?;
        let disco: String = root.to_string_lossy().chars().take(2).collect();
        if !(disco.ends_with(':') && disco.starts_with(|c: char| c.is_ascii_alphabetic())) {
            return None;
        }
        let ps = PathBuf::from(std::env::var_os("SystemRoot")?).join(r"System32\WindowsPowerShell\v1.0\powershell.exe");
        let q = format!("(New-Object -ComObject Shell.Application).NameSpace('{disco}').Self.ExtendedProperty('System.Volume.BitLockerProtection')");
        let out = std::process::Command::new(ps).args(["-NoProfile", "-NonInteractive", "-Command", &q]).creation_flags(0x0800_0000).output().ok()?;
        // 1 attiva, 3 in corso, 5 sospesa, 6 attiva e bloccata; 0 non prevista, 2 spenta, 4 si sta togliendo.
        match String::from_utf8_lossy(&out.stdout).trim() {
            "1" | "3" | "5" | "6" => Some(true),
            "0" | "2" | "4" => Some(false),
            _ => None,
        }
    }
    #[cfg(not(windows))]
    None
}

/// Il server per la propria IA sta accanto all'app; l'archivio è quello aperto adesso.
#[tauri::command(async)]
pub fn percorsi_ia() -> Value {
    let exe = std::env::current_exe().ok().and_then(|p| p.parent().map(|d| d.join("wellcraft-mcp.exe"))).filter(|p| p.is_file());
    json!({ "server": exe.map(|p| p.to_string_lossy().into_owned()), "archivio": wellcraft_ponte::archive().map(|p| p.to_string_lossy().into_owned()) })
}
