//! Gli avvisi di Windows. Che cosa suona e quando lo decide `wellcraft_ponte::avvisi`; qui si programmano, così suonano anche a finestra
//! chiusa, e si riceve «Preso» senza aprire WellCraft (come `DoseAction` sul Mac).
//! L'avviso apre l'indirizzo `wellcraft-desk:`, registrato dal programma di installazione (`installa.nsh`).

use serde_json::{json, Value};
use std::sync::atomic::{AtomicBool, Ordering};

/// La lingua scelta nella pagina, che la dice all'avvio insieme agli avvisi.
static INGLESE: AtomicBool = AtomicBool::new(false);
pub fn italiano() -> bool {
    !INGLESE.load(Ordering::SeqCst)
}

const SCHEME: &str = "wellcraft-desk:";

/// Fra gli argomenti di avvio c'è un «Preso»: il suo codice.
pub fn preso(args: &[String]) -> Option<String> {
    let c = args.iter().find_map(|a| a.strip_prefix(SCHEME)?.trim_start_matches('/').strip_prefix("preso/"))?.trim_end_matches('/');
    (c.len() == 32 && c.bytes().all(|b| b.is_ascii_hexdigit())).then(|| c.to_string())
}

/// Segna la dose di quel codice e rimette a posto gli avvisi.
pub fn segna(code: &str) {
    if wellcraft_ponte::avvisi::took(code, wellcraft_ponte::avvisi::now()) {
        programma(&wellcraft_ponte::avvisi::lang());
    }
}

/// Riprogramma tutti gli avvisi dall'archivio: si può chiamare quante volte si vuole. `spenti`: Windows non li lascia passare.
#[tauri::command(async)]
pub fn avvisi(lingua: String) -> Value {
    INGLESE.store(lingua != "it", Ordering::SeqCst);
    if super::demo() {
        return json!({ "spenti": false, "programmati": 0 });   // i dati inventati non devono suonare
    }
    programma(&lingua)
}

/// I dati sono stati cancellati o sostituiti: via anche gli avvisi già sullo schermo, i loro codici e il recupero in corso.
#[tauri::command(async)]
pub fn dimentica_avvisi() {
    if !super::demo() {
        // Anche se il piano nuovo è uguale a quello di prima, i codici non valgono più: si rifà tutto.
        #[cfg(windows)]
        let mut last = LAST.lock().unwrap_or_else(|e| e.into_inner());
        wellcraft_ponte::avvisi::forget();
        #[cfg(windows)]
        {
            *last = (None, 0);
            let _ = sistema::svuota();
        }
    }
}

/// Fine del recupero fra due serie (`TrainingNotifier` sul Mac): suona anche a finestra chiusa. Uno solo; con zero secondi si toglie.
#[tauri::command(async)]
pub fn avviso_recupero(titolo: String, testo: String, secondi: u32) {
    if !super::demo() {
        #[cfg(windows)]
        let _ = sistema::recupero(&titolo, &testo, secondi);
        #[cfg(not(windows))]
        let _ = (titolo, testo, secondi);
    }
}

#[cfg(not(windows))]
fn programma(_: &str) -> Value {
    json!({ "spenti": false, "programmati": 0 })
}

/// L'impronta dell'ultimo piano consegnato per intero, e quanti avvisi ha Windows.
#[cfg(windows)]
static LAST: std::sync::Mutex<(Option<u64>, usize)> = std::sync::Mutex::new((None, 0));

#[cfg(windows)]
fn programma(lang: &str) -> Value {
    use wellcraft_ponte::avvisi as regole;
    let mut last = LAST.lock().unwrap_or_else(|e| e.into_inner());
    let (now, it) = (regole::now(), lang != "en");
    let esito = |n: usize, da_rifare: usize, errore: Option<String>| json!({ "spenti": sistema::spenti(), "programmati": n, "da_rifare": da_rifare, "errore": errore });
    let mut plan = match regole::plan(now, it) {
        Ok(p) => p,
        // Non si sa che cosa deve suonare: restano gli avvisi di prima, e si riprova.
        Err(e) => return esito(last.1, 1, Some(e.message)),
    };
    plan.truncate(2000);
    let print = regole::print(&plan);
    for tag in regole::settled(now) {
        let _ = sistema::togli(&tag);
    }
    if last.0 != Some(print) {
        let codes = regole::register(&plan, now, lang);
        match sistema::rimetti(&plan, &codes, regole::taken(it)) {
            Ok((n, 0)) => *last = (Some(print), n),
            Ok((n, falliti)) => {
                *last = (None, n);
                return esito(n, falliti, None);
            }
            Err(e) => {
                last.0 = None;
                return esito(last.1, 1, Some(e.message()));
            }
        }
    }
    esito(last.1, 0, None)
}

#[cfg(windows)]
mod sistema {
    use std::collections::HashSet;
    use wellcraft_ponte::avvisi::{after, close, instant, millis, now, same, Alert};
    use windows::core::{Result, HSTRING};
    use windows::Data::Xml::Dom::XmlDocument;
    use windows::Foundation::DateTime;
    use windows::UI::Notifications::{NotificationSetting, ScheduledToastNotification, ToastNotificationManager, ToastNotifier};

    /// Lo stesso nome che il programma di installazione dà al collegamento nel menu Start: senza, Windows non mostra nulla.
    const APP: &str = "eu.wellcraft.windows";
    const GROUP: &str = "wellcraft";
    /// Vive per conto suo: riprogrammare gli altri avvisi non lo tocca.
    const REST: &str = "recupero";

    fn notifier() -> Result<ToastNotifier> {
        ToastNotificationManager::CreateToastNotifierWithId(&HSTRING::from(APP))
    }
    pub fn spenti() -> bool {
        notifier().and_then(|n| n.Setting()).is_ok_and(|s| s != NotificationSetting::Enabled)
    }
    fn xml(s: &str) -> String {
        s.chars().filter(|c| !c.is_control()).map(|c| match c {
            '&' => "&amp;".into(), '<' => "&lt;".into(), '>' => "&gt;".into(), '"' => "&quot;".into(), '\'' => "&apos;".into(), c => c.to_string(),
        }).collect()
    }

    /// Risponde con quanti sono programmati e quanti Windows ha rifiutato.
    pub fn rimetti(plan: &[Alert], codes: &[String], taken: &str) -> Result<(usize, usize)> {
        let n = notifier()?;
        let kept = clear(&n, false, Some(plan))?;
        Ok(wellcraft_ponte::avvisi::deliver(plan, now, |i, a| {
            if kept.contains(&a.id) {
                return true;
            }
            let code = &codes[i];
            let button = if code.is_empty() { String::new() } else {
                format!(r#"<actions><action content="{}" activationType="protocol" arguments="wellcraft-desk:preso/{code}"/></actions>"#, xml(taken))
            };
            toast(&a.id, &a.title, &a.body, &button, millis(a.at)).and_then(|t| n.AddToSchedule(&t)).is_ok()
        }))
    }
    /// Via dal programma l'avviso del recupero, oppure tutti gli altri. Con un piano restano, e si restituiscono, quelli sul punto di suonare:
    /// se sono ancora nel piano, uguali e per le stesse dosi, o se la loro ora è appena passata e Windows non li ha ancora consegnati.
    fn clear(n: &ToastNotifier, rest: bool, plan: Option<&[Alert]>) -> Result<HashSet<String>> {
        let (here, mut kept) = (instant(), HashSet::new());
        for old in n.GetScheduledToastNotifications()? {
            let tag = old.Tag()?.to_string();
            if (tag == REST) != rest {
                continue;
            }
            let at = old.DeliveryTime()?.UniversalTime / 10_000 - 11_644_473_600_000;
            let content = || old.Content().and_then(|c| c.GetXml()).map(|x| x.to_string()).unwrap_or_default();
            if plan.is_some_and(|p| close(at, here) && (at <= here || p.iter().any(|a| a.id == tag && same(&content(), at, a)))) {
                kept.insert(tag);
            } else {
                n.RemoveFromSchedule(&old)?;
            }
        }
        Ok(kept)
    }
    fn toast(tag: &str, title: &str, body: &str, button: &str, at: i64) -> Result<ScheduledToastNotification> {
        let doc = XmlDocument::new()?;
        doc.LoadXml(&HSTRING::from(format!(
            r#"<toast activationType="protocol" launch="wellcraft-desk:apri"><visual><binding template="ToastGeneric"><text>{}</text>{}</binding></visual>{button}</toast>"#,
            xml(title), if body.is_empty() { String::new() } else { format!("<text>{}</text>", xml(body)) }
        )))?;
        // Windows conta i decimi di microsecondo dal 1601.
        let at = DateTime { UniversalTime: (at + 11_644_473_600_000) * 10_000 };
        let t = ScheduledToastNotification::CreateScheduledToastNotification(&doc, at)?;
        t.SetTag(&HSTRING::from(tag))?;
        t.SetGroup(&HSTRING::from(GROUP))?;
        Ok(t)
    }
    pub fn recupero(title: &str, body: &str, seconds: u32) -> Result<()> {
        let n = notifier()?;
        clear(&n, true, None)?;
        let _ = togli(REST);
        if seconds > 0 {
            n.AddToSchedule(&toast(REST, title, body, "", after(seconds))?)?;
        }
        Ok(())
    }
    pub fn togli(tag: &str) -> Result<()> {
        ToastNotificationManager::History()?.RemoveGroupedTagWithId(&HSTRING::from(tag), &HSTRING::from(GROUP), &HSTRING::from(APP))
    }
    pub fn svuota() -> Result<()> {
        let n = notifier()?;
        // Anche il recupero della seduta di prima; se uno dei due giri non riesce, l'altro si fa lo stesso.
        let (alerts, rest) = (clear(&n, false, None), clear(&n, true, None));
        alerts.and(rest)?;
        ToastNotificationManager::History()?.ClearWithId(&HSTRING::from(APP))
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn only_a_whole_code_counts() {
        let a = |s: &str| super::preso(&["x.exe".into(), s.into()]);
        let c = "0123456789abcdef0123456789abcdef";
        assert_eq!(a(&format!("wellcraft-desk:preso/{c}")).as_deref(), Some(c));
        assert_eq!(a(&format!("wellcraft-desk://preso/{c}/")).as_deref(), Some(c));
        assert!(a("wellcraft-desk:apri").is_none() && a("wellcraft-desk:preso/../x").is_none() && a("--demo").is_none());
    }
}
