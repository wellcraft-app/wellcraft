//! L'ambiente WebView2, uno solo per tutte le finestre. Lo si crea qui, e non lo fa wry, per una ragione sola: se un processo di WebView2 si blocca,
//! Windows manda a Microsoft un pezzo della sua memoria, e lì ci sono Salute e Diario. Con `IsCustomCrashReportingEnabled` quel file resta sul
//! computer, e si cancella all'avvio e con «Cancella tutto» (`wellcraft_ponte::blocchi`).
//! Il resto è uguale a wry 0.58.3, `create_environment`: se cambia la versione, si riconfronta.
//! https://learn.microsoft.com/microsoft-edge/webview2/concepts/data-privacy

use std::cell::{Cell, RefCell};
use std::path::Path;
use std::sync::mpsc::channel;
use std::time::{Duration, Instant};
use webview2_com::{Microsoft::Web::WebView2::Win32::*, CoreWebView2EnvironmentOptions, CreateCoreWebView2EnvironmentCompletedHandler, PermissionRequestedEventHandler, ProcessFailedEventHandler};
use windows::core::{Error, Interface, HSTRING, PCWSTR};
use windows::Win32::Foundation::{E_POINTER, E_UNEXPECTED};
use windows::Win32::Globalization::GetUserDefaultLocaleName;
use windows::Win32::System::Com::{CoInitializeEx, COINIT_APARTMENTTHREADED};
use windows::Win32::System::ErrorReporting::{WerSetFlags, WER_FAULT_REPORTING_FLAG_NOHEAP};

thread_local! { static UNO: RefCell<Option<ICoreWebView2Environment>> = const { RefCell::new(None) }; }

/// SmartScreen confronta gli indirizzi con un servizio di Microsoft: qui si aprono solo pagine nostre.
/// Gli altri quattro spengono ciò che WebView2 fa da solo in rete: configurazione e misure di Edge, scarico dei suoi componenti facoltativi,
/// ricerca di un proxy. Le nostre pagine stanno dentro il programma e non usano la rete. WebView2 continua ad aggiornarsi da Windows.
/// Che cosa si collega davvero lo misura `strumenti/prova-app.ps1`.
const ARGOMENTI: &str = "--disable-features=msWebOOUI,msPdfOOUI,msSmartScreenProtection --disable-background-networking --disable-component-update --disable-domain-reliability --no-proxy-server";

/// Se cade questo processo, la segnalazione di Windows non contiene il suo heap (lo stack sì). Vale anche per il processo che legge i PDF.
/// Il programma di installazione toglie poi del tutto i nostri programmi dalle segnalazioni di questo utente (`installa.nsh`).
pub fn niente_memoria_nelle_segnalazioni() {
    let _ = unsafe { WerSetFlags(WER_FAULT_REPORTING_FLAG_NOHEAP) };
}

/// Solo dal filo della finestra: gli oggetti di WebView2 appartengono al filo che li crea.
pub fn uno(dati: &Path) -> Result<ICoreWebView2Environment, String> {
    if let Some(a) = UNO.with_borrow(Clone::clone) {
        return Ok(a);
    }
    let a = crea(dati).map_err(|e| e.to_string())?;
    UNO.set(Some(a.clone()));
    Ok(a)
}

fn crea(dati: &Path) -> webview2_com::Result<ICoreWebView2Environment> {
    let (tx, rx) = channel();
    unsafe {
        let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
        let mut lingua = [0u16; 85];
        let n = GetUserDefaultLocaleName(&mut lingua).max(1) as usize - 1;
        let o = CoreWebView2EnvironmentOptions::default();
        o.set_additional_browser_arguments(ARGOMENTI.into());
        o.set_language(String::from_utf16_lossy(&lingua[..n]));
        o.set_scroll_bar_style(COREWEBVIEW2_SCROLLBAR_STYLE_FLUENT_OVERLAY);
        o.set_is_custom_crash_reporting_enabled(true);
        CreateCoreWebView2EnvironmentWithOptions(
            PCWSTR::null(),
            &HSTRING::from(dati),
            &ICoreWebView2EnvironmentOptions::from(o),
            &CreateCoreWebView2EnvironmentCompletedHandler::create(Box::new(move |esito, ambiente| {
                tx.send(esito.and_then(|()| ambiente.ok_or_else(|| Error::from(E_POINTER)))).map_err(|_| Error::from(E_UNEXPECTED))
            })),
        )?;
    }
    Ok(webview2_com::wait_with_pump(rx)??)
}

/// Lo stesso ambiente, chiesto da un altro filo: la copia si fa sul filo della finestra, e lì si riconsegna.
pub fn da_un_altro_filo(app: &tauri::AppHandle, dati: std::path::PathBuf) -> Result<ICoreWebView2Environment, String> {
    struct Passa(Result<ICoreWebView2Environment, String>);
    // Passa di mano e basta: a usarlo è `WebviewWindowBuilder`, che lo riporta sul filo della finestra.
    unsafe impl Send for Passa {}
    let (tx, rx) = channel();
    app.run_on_main_thread(move || drop(tx.send(Passa(uno(&dati))))).map_err(|e| e.to_string())?;
    let p = rx.recv().map_err(|e| e.to_string())?;
    p.0
}

/// Seconda sicura per SmartScreen, finestra per finestra. Una versione vecchia di WebView2 non ha la voce: bastano gli argomenti.
pub fn senza_smartscreen(w: &tauri::WebviewWindow) {
    let _ = w.with_webview(|v| unsafe {
        let _ = v.controller().CoreWebView2().and_then(|c| c.Settings()).and_then(|s| s.cast::<ICoreWebView2Settings8>()).and_then(|s| s.SetIsReputationCheckingRequired(false));
    });
}

/// Se il processo della pagina cade, la finestra resterebbe bianca: si ricarica. I dati stanno nel nucleo, che gira in questo processo.
/// Una pagina che ricade subito non si ricarica all'infinito.
pub fn ricarica_dopo_un_blocco(w: &tauri::WebviewWindow) {
    let _ = w.with_webview(|v| unsafe {
        let Ok(pagina) = v.controller().CoreWebView2() else { return };
        let ultima = Cell::new(None::<Instant>);
        let gestore = ProcessFailedEventHandler::create(Box::new(move |pagina, evento| {
            let (Some(pagina), Some(evento)) = (pagina, evento) else { return Ok(()) };
            let mut tipo = COREWEBVIEW2_PROCESS_FAILED_KIND::default();
            evento.ProcessFailedKind(&mut tipo)?;
            if tipo != COREWEBVIEW2_PROCESS_FAILED_KIND_RENDER_PROCESS_EXITED || ultima.get().is_some_and(|t| t.elapsed() < Duration::from_secs(10)) {
                return Ok(());
            }
            ultima.set(Some(Instant::now()));
            pagina.Reload()
        }));
        let mut segno = 0;
        let _ = pagina.add_ProcessFailed(&gestore, &mut segno);
    });
}

/// La dettatura usa il microfono, dopo un clic e la nostra spiegazione: la seconda domanda di WebView2, con un indirizzo che non dice niente, non serve.
/// Resta il permesso di Windows. Tutto il resto (posizione, fotocamera, avvisi della pagina) si nega: WellCraft non lo chiede mai.
pub fn solo_il_microfono(w: &tauri::WebviewWindow) {
    let _ = w.with_webview(|v| unsafe {
        let Ok(pagina) = v.controller().CoreWebView2() else { return };
        let gestore = PermissionRequestedEventHandler::create(Box::new(move |_, evento| {
            let Some(evento) = evento else { return Ok(()) };
            let (mut tipo, mut da) = (COREWEBVIEW2_PERMISSION_KIND::default(), windows::core::PWSTR::null());
            evento.PermissionKind(&mut tipo)?;
            evento.Uri(&mut da)?;
            let nostra = webview2_com::take_pwstr(da).starts_with("http://tauri.localhost/");
            match tipo {
                COREWEBVIEW2_PERMISSION_KIND_MICROPHONE if nostra => evento.SetState(COREWEBVIEW2_PERMISSION_STATE_ALLOW),
                // Gli appunti li gestisce già wry.
                COREWEBVIEW2_PERMISSION_KIND_CLIPBOARD_READ => Ok(()),
                _ => evento.SetState(COREWEBVIEW2_PERMISSION_STATE_DENY),
            }
        }));
        let mut segno = 0;
        let _ = pagina.add_PermissionRequested(&gestore, &mut segno);
    });
}
