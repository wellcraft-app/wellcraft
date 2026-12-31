// Senza questa riga Windows apre anche una finestra nera del terminale.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]
//! WellCraft Desk per Windows. La finestra mostra `windows/ui`; ogni dato passa dal nucleo tramite `wellcraft-ponte`.

#[cfg(windows)]
mod ambiente;
mod avvisi;
mod sistema;

use serde_json::{json, Value};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use tauri::{Emitter, Manager};

/// Avviato solo per segnare «Preso» da un avviso: la finestra resta nascosta e il programma si chiude da sé.
static NASCOSTO: AtomicBool = AtomicBool::new(false);

/// Fuori dal filo della finestra: una lettura lenta non la blocca.
#[tauri::command(async)]
fn chiama(app: tauri::AppHandle, cmd: String, args: Value, da: Option<String>) -> Value {
    let r = wellcraft_ponte::call(&cmd, args);
    // Una scrittura riuscita: le altre finestre rileggono. `da` è quella che ha scritto, e sa già che cosa è cambiato.
    if let Some(da) = da.filter(|_| r["ok"] == true) {
        let _ = app.emit("dati", da);
    }
    r
}

/// Esito dell'apertura dell'archivio, chiesto dalla pagina prima di mostrare qualunque cosa.
#[tauri::command]
fn apertura(app: tauri::AppHandle) -> Result<Value, Value> {
    let catalog = app.path().resource_dir().ok().map(|d| d.join("foods.sqlite"));
    match wellcraft_ponte::start(demo(), catalog.as_deref()) {
        Ok(o) => Ok(json!({ "prova": o.demo })),
        Err(f) => Err(json!({ "code": f.code, "message": f.message })),
    }
}

/// Un'altra finestra con una vista sola, sullo stesso archivio. Stesse misure del Mac.
#[tauri::command(async)]
fn nuova_finestra(app: tauri::AppHandle, vista: String) -> Result<(), Value> {
    static NUMERO: AtomicU32 = AtomicU32::new(1);
    if vista.is_empty() || !vista.bytes().all(|b| b.is_ascii_alphanumeric()) {
        return Err(json!({ "code": "arg", "message": "Vista sconosciuta." }));
    }
    let nome = format!("vista-{}", NUMERO.fetch_add(1, Ordering::SeqCst));
    let pagina = tauri::WebviewUrl::App(format!("index.html?sola#{vista}").into());
    let no = |e: String| json!({ "code": "window", "message": e });
    let w = tauri::WebviewWindowBuilder::new(&app, nome, pagina)
        .title("WellCraft Desk")
        .inner_size(900.0, 680.0)
        .min_inner_size(620.0, 460.0)
        .decorations(false)
        .shadow(true)
        .visible(false)
        // Uguale a quello della finestra principale: WebView2 ne accetta uno solo per tutte.
        .scroll_bar_style(tauri::webview::ScrollBarStyle::FluentOverlay);
    #[cfg(windows)]
    let w = w.with_environment(ambiente::da_un_altro_filo(&app, app.path().app_local_data_dir().map_err(|e| no(e.to_string()))?).map_err(no)?);
    let w = w.build().map_err(|e| no(e.to_string()))?;
    #[cfg(windows)]
    ambiente::senza_smartscreen(&w);
    ambiente::ricarica_dopo_un_blocco(&w);
    #[cfg(windows)]
    ambiente::solo_il_microfono(&w);
    let _ = sullo_schermo(&w, (620.0, 460.0));
    Ok(())
}

/// La finestra principale, con le misure di `tauri.conf.json` e il nostro ambiente WebView2.
fn principale(app: &tauri::AppHandle) -> Result<(), Box<dyn std::error::Error>> {
    let c = app.config().app.windows.first().cloned().ok_or("manca la finestra")?;
    let w = tauri::WebviewWindowBuilder::from_config(app, &c)?;
    #[cfg(windows)]
    let w = {
        let dati = app.path().app_local_data_dir()?;
        // Prima che WebView2 parta: i file dei blocchi della volta scorsa.
        wellcraft_ponte::blocchi::clear(&dati);
        w.with_environment(ambiente::uno(&dati)?)
    };
    let w = w.build()?;
    #[cfg(windows)]
    ambiente::senza_smartscreen(&w);
    ambiente::ricarica_dopo_un_blocco(&w);
    #[cfg(windows)]
    ambiente::solo_il_microfono(&w);
    let _ = sullo_schermo(&w, (1024.0, 640.0));
    Ok(())
}

/// Sta tutta nello spazio libero dello schermo, sopra la barra delle applicazioni: un portatile da 1366×768 non ne ha 800 in altezza.
fn sullo_schermo(w: &tauri::WebviewWindow, minima: (f64, f64)) -> tauri::Result<()> {
    let Some(m) = w.current_monitor()?.or(w.primary_monitor()?) else { return Ok(()) };
    let (area, scala, mia, fuori, dentro) = (*m.work_area(), m.scale_factor(), w.inner_size()?, w.outer_position()?, w.inner_position()?);
    // Windows aggiunge attorno alla finestra un bordo invisibile: non si vede, e non conta né per la misura né per il centro.
    let bordo = (dentro.x - fuori.x, dentro.y - fuori.y);
    if mia.width <= area.size.width && mia.height <= area.size.height {
        return Ok(());
    }
    let libera = area.size.to_logical::<f64>(scala);
    w.set_min_size(Some(tauri::LogicalSize::new(minima.0.min(libera.width), minima.1.min(libera.height))))?;
    let (l, a) = (mia.width.min(area.size.width), mia.height.min(area.size.height - bordo.1.max(0) as u32));
    w.set_size(tauri::PhysicalSize::new(l, a))?;
    w.set_position(tauri::PhysicalPosition::new(
        area.position.x + (area.size.width - l) as i32 / 2 - bordo.0,
        area.position.y + (area.size.height - a) as i32 / 2 - bordo.1,
    ))
}

/// `"WellCraft Desk.exe" --demo`: archivio temporaneo con dati inventati, senza toccare quello vero.
fn demo() -> bool {
    std::env::args().any(|a| a == "--demo")
}

fn main() {
    #[cfg(windows)]
    ambiente::niente_memoria_nelle_segnalazioni();
    // Un secondo processo che legge un PDF e basta: vedi `wellcraft_ponte::pdf`.
    if wellcraft_ponte::pdf::child() {
        return;
    }
    let mut contesto = tauri::generate_context!();
    // La prova è un programma a parte: può stare aperta accanto a WellCraft, con una finestra e preferenze sue.
    if demo() {
        contesto.config_mut().identifier.push_str(".prova");
    }
    tauri::Builder::default()
        // Una sola copia aperta: la seconda porta in primo piano la prima.
        .plugin(tauri_plugin_single_instance::init(|app, args, _| {
            if let Some(c) = avvisi::preso(&args) {
                let app = app.clone();
                std::thread::spawn(move || {
                    avvisi::segna(&c);
                    let _ = app.emit("dati", ());
                });
                return;
            }
            NASCOSTO.store(false, Ordering::SeqCst);
            if let Some(w) = app.get_webview_window("main") {
                let _ = w.show();
                let _ = w.unminimize();
                let _ = w.set_focus();
            }
        }))
        .plugin(tauri_plugin_dialog::init())
        // La finestra nasce nascosta e si mostra a pagina caricata: niente lampo bianco all'avvio.
        .on_page_load(|w, p| {
            if matches!(p.event(), tauri::webview::PageLoadEvent::Finished) && !NASCOSTO.load(Ordering::SeqCst) {
                let _ = w.window().show();
            }
        })
        // Un file trascinato nella finestra è un file scelto dalla persona.
        .on_window_event(|w, e| {
            // Chi leggeva le risposte della tua IA non c'è più: ciò che era in corso si ferma.
            if let tauri::WindowEvent::Destroyed = e {
                let nome = w.label().to_string();
                std::thread::spawn(move || wellcraft_ponte::assistente::gone(&nome));
            }
            if let tauri::WindowEvent::DragDrop(tauri::DragDropEvent::Drop { paths, position }) = e {
                let _ = w.emit("file_lasciati", json!({ "file": wellcraft_ponte::files::choose(paths), "x": position.x, "y": position.y }));
            }
        })
        .invoke_handler(tauri::generate_handler![
            chiama,
            apertura,
            nuova_finestra,
            sistema::scegli_file,
            sistema::leggi_testo,
            sistema::leggi_dati,
            sistema::scegli_destinazione,
            sistema::scegli_cartella,
            sistema::salva_file,
            sistema::aggiungi_documento,
            sistema::testo_pdf,
            sistema::vedi_pdf,
            sistema::guarda_cartella,
            sistema::cartella_guardata,
            sistema::non_guardare,
            sistema::file_nuovi,
            sistema::leggi_documento,
            sistema::apri_documento,
            sistema::mostra_documento,
            sistema::togli_file,
            sistema::elenca_file,
            sistema::controlla_file,
            sistema::apri_indirizzo,
            sistema::disco_cifrato,
            sistema::cerca_aggiornamenti,
            sistema::impostazioni_disco,
            sistema::impostazioni_microfono,
            sistema::percorsi_ia,
            avvisi::avvisi,
            avvisi::dimentica_avvisi,
            avvisi::avviso_recupero,
            sistema::impostazioni_avvisi
        ])
        .setup(|app| {
            let app = app.handle().clone();
            if let Some(c) = avvisi::preso(&std::env::args().collect::<Vec<_>>()) {
                NASCOSTO.store(true, Ordering::SeqCst);
                let app = app.clone();
                std::thread::spawn(move || {
                    if apertura(app.clone()).is_ok() {
                        avvisi::segna(&c);
                    }
                    // Se nel frattempo la persona ha aperto WellCraft, resta aperto.
                    if NASCOSTO.load(Ordering::SeqCst) {
                        app.exit(0);
                    }
                });
            }
            let ia = app.clone();
            wellcraft_ponte::assistente::on_change(move || drop(ia.emit("assistente", ())));
            let sincro = app.clone();
            wellcraft_ponte::sync::on_change(move || drop(sincro.emit("sincro", ())));
            principale(&app)
        })
        .build(contesto)
        .expect("la finestra non si apre")
        .run(|_, e| {
            if let tauri::RunEvent::Exit = e {
                wellcraft_ponte::cleanup();
            }
        });
}
