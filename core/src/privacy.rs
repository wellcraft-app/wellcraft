//! Scelte di privacy: informativa letta, età, un consenso per ogni cosa e per ogni IA.
//! Ogni scelta è una riga nuova con data, versione e impronta del testo mostrato: nulla si riscrive.
//! I testi sono in bozza, da validare. L'IA non ha strumenti per dare o togliere un consenso.

use crate::store::{rows, s};
use crate::{Area, CoreError, CoreResult};
use rusqlite::Connection;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

/// Sale quando cambia un testo. Le scelte fatte prima si richiedono solo per le voci cambiate: vedi `since`.
/// 6 (24-12): nelle due app i dati passano dal Mac o da un server della persona, mai da WellCraft.
/// 7 (26-12): «Pasti e allenamenti» nomina il percorso GPS delle corse, che viaggia con la seduta. Si richiede solo quella voce.
/// 8 (26-12): ciò che la tua IA scrive in Salute vale senza conferma e si annulla dal registro. Si richiede solo «La tua IA scrive».
/// 9 (26-12): il Diario ha due permessi suoi per la tua IA. Quelli di Salute ora parlano solo di Salute, quindi non si richiedono.
/// 10 (26-12): il Diario ha un suo permesso per arrivare agli altri dispositivi; «Salute» ora parla solo di Salute. Il sì
/// di prima, che li nominava insieme, non vale come sì al Diario: si chiede. Un no di prima chiudeva tutti e due e li chiude ancora.
/// «Pasti e allenamenti» nomina il battito medio che si può scrivere nel cardio: si richiede anche quella voce.
/// 11 (27-12): l'esempio di fornitore nelle voci sulla IA è uno di quelli dell'app, e «Dove stanno i tuoi dati» dice la pagina giusta
/// per gli aggiornamenti. Ciò che si permette non cambia: nessuna voce si richiede.
/// 12 (30-12): nell'app completa «Salute sugli altri tuoi dispositivi» e «La tua IA legge Salute» nominano farmaci e
/// integratori, allergie e storia clinica: si richiedono solo queste due. La descrizione di Salute non comprende più il Diario.
/// 13 (31-12): «dal tuo computer» al posto di «dal tuo Mac»: la Desk c'è anche per Windows. Ciò che si permette non cambia: nessuna voce si richiede.
pub const VERSION: i64 = 13;

/// Quale delle due app mostra il testo: quella completa o quella dell'App Store. I testi sono diversi, quindi un sì vale solo
/// nell'app in cui è stato dato. Un no vale in tutte e due: chi toglie un consenso lo toglie e basta.
const FULL: &str = "full";
const STORE: &str = "store";
pub const EDITION: &str = if cfg!(feature = "store") { STORE } else { FULL };

/// La versione in cui il testo di una voce è cambiato l'ultima volta: una scelta più vecchia non vale più.
/// 3: le voci sui dati che vanno al server dicono chi può aprirli, che cosa parte e che cosa resta dopo la revoca.
/// 5: le voci di Salute coprono anche Psiche.
/// 6: tutti i testi sono riscritti (24-12): WellCraft non riceve nulla, quindi sono permessi della persona e non consensi dati a noi.
/// Il blocco tecnico è lo stesso: senza un sì i dati non partono. Le voci sulla IA dicono la stessa cosa con altre parole: non si richiedono.
fn since(edition: &str, purpose: &str) -> i64 {
    match (edition, purpose) {
        (_, "journal" | "daily") | (STORE, "copy") => 10,
        (FULL, "server" | "ai_read") => 12,
        (_, "mind_read" | "mind_write") => 9,
        (_, "ai_write") => 8,
        (_, "notice" | "server" | "copy") => 6,
        (STORE, "ai_read" | "ai_claude" | "ai_chatgpt") => 4,
        (STORE, _) => 2,
        _ => 2,
    }
}

/// Il Diario sugli altri dispositivi: lo stesso testo nelle due app, quindi un sì vale in tutte e due.
const JOURNAL: (&str, &str) = ("Diario sugli altri tuoi dispositivi", "Check-in, scritti e pensieri liberi arrivano agli altri tuoi dispositivi: passano cifrati dal tuo computer o dal tuo server. Se lo spegni, non partono più e ciò che è rimasto sul computer o sul server si cancella; sui dispositivi resta tutto. Se usi un tuo server e gli colleghi una IA, quel server può aprirli.");
const JOURNAL_EN: (&str, &str) = ("Journal on your other devices", "Check-ins, writings and free thoughts reach your other devices: they pass encrypted through your computer or your server. If you turn it off, they no longer leave and what was left on the computer or server is deleted; everything stays on your devices. If you use a server of yours and connect an AI to it, that server can open them.");

/// Ciò che il consenso copre, oltre a Salute.
#[cfg(not(feature = "store"))]
const BODY: &str = "Fascicolo, visite, misure e scadenze. Farmaci e integratori, con le volte in cui segni di averli presi; esami che segui; allergie, condizioni, interventi, familiarità e donazioni; composizione corporea. Anche peso, misure del corpo, passi, e data e nota delle foto dei progressi.";

/// (scopo, titolo, testo). `notice` è una presa visione, `adult` una dichiarazione, gli altri sono consensi.
#[cfg(not(feature = "store"))]
const TEXTS: &[(&str, &str, &str)] = &[
    ("notice", "Dove stanno i tuoi dati", "I tuoi dati stanno su questo dispositivo. WellCraft non ha server né account: chi sviluppa l'app non riceve ciò che scrivi e non può leggerlo.\n\nI tuoi dati escono solo se lo decidi tu:\n• verso gli altri tuoi dispositivi, con la sincronizzazione: i dati passano cifrati dal tuo computer o da un tuo server;\n• verso la tua IA, se ne colleghi una: ciò che legge arriva al suo fornitore;\n• verso Open Food Facts, se cerchi un alimento online;\n• verso Apple, se accendi la mappa della corsa.\n\nL'app per Mac chiede anche a wellcraft.eu se c'è una versione nuova. Non manda ciò che scrivi, e puoi spegnere il controllo in Impostazioni › Preferenze.\n\nQui sotto dai i permessi, uno per volta. Finché sono spenti, quei dati non partono. Puoi cambiare idea quando vuoi: ciò che è sui tuoi dispositivi resta.\n\nPer una domanda o un'idea: contatti@wellcraft.eu. La pagina completa è su wellcraft.eu/informativa-app.html."),
    ("server", "Salute sugli altri tuoi dispositivi", "I dati di Salute, compresi peso, misure del corpo, passi, farmaci e integratori, allergie e storia clinica che hai scritto, arrivano agli altri tuoi dispositivi: passano cifrati dal tuo computer o dal tuo server. Di foto e documenti passano solo le informazioni che hai scritto, non l'immagine o il file. Se lo spegni, non partono più e ciò che è rimasto sul computer o sul server si cancella; sui dispositivi resta tutto. Se usi un tuo server e gli colleghi una IA, quel server apre i dati e chi lo amministra può leggerli. Ciò che la IA ha scritto e i tuoi dispositivi non hanno ancora ricevuto può restare cifrato sul server anche dopo: al massimo 7 giorni in attesa di partire, poi 30 in attesa che lo leggano. Chi amministra il server può aprirlo."),
    ("journal", JOURNAL.0, JOURNAL.1),
    ("ai_read", "La tua IA legge Salute", "La tua IA può leggere i dati di Salute, compresi peso, misure del corpo, passi, farmaci e integratori, allergie, storia clinica che hai scritto ed elenco delle foto dei progressi. Ciò che legge arriva al fornitore che hai scelto (per esempio Anthropic o OpenAI), che lo usa con le sue condizioni, anche fuori dall'Unione europea. Se lo spegni, si fermano le letture nuove; ciò che il fornitore ha già ricevuto resta a lui."),
    ("ai_write", "La tua IA scrive in Salute", "La tua IA può aggiungere, correggere ed eliminare dati di Salute, se in «La tua IA» lo consenti. Ciò che elimina si può ripristinare da «Eliminato dalla tua IA». Ogni voce che scrive vale subito e resta nel «Registro della tua IA», da dove puoi annullarla finché non la cambi tu."),
    ("mind_read", "La tua IA legge il Diario", "La tua IA può leggere il Diario: i check-in e tutto ciò che scrivi, pensieri liberi compresi. Ciò che legge arriva al fornitore che hai scelto (per esempio Anthropic o OpenAI), che lo usa con le sue condizioni, anche fuori dall'Unione europea. Finché è spento, la tua IA non sa nemmeno se hai scritto qualcosa. Se lo spegni, si fermano le letture nuove; ciò che il fornitore ha già ricevuto resta a lui."),
    ("mind_write", "La tua IA scrive nel Diario", "La tua IA può aggiungere, correggere ed eliminare voci del Diario, se in «La tua IA» lo consenti. Ciò che elimina si può ripristinare da «Eliminato dalla tua IA». Ogni voce che scrive vale subito e resta nel «Registro della tua IA», da dove puoi annullarla finché non la cambi tu."),
    ("daily", "Pasti e allenamenti sugli altri tuoi dispositivi", "Pasti, allenamenti (anche il percorso GPS delle corse e il battito medio, se li registri) e profilo (sesso, età, altezza, attività, variazione di peso voluta) arrivano agli altri tuoi dispositivi: passano cifrati dal tuo computer o dal tuo server. Se lo spegni, non partono più e ciò che è rimasto sul computer o sul server si cancella; sui dispositivi resta tutto. Se usi un tuo server e gli colleghi una IA, quel server apre i dati e chi lo amministra può leggerli. Ciò che la IA ha scritto e i tuoi dispositivi non hanno ancora ricevuto può restare cifrato sul server anche dopo: al massimo 7 giorni in attesa di partire, poi 30 in attesa che lo leggano. Chi amministra il server può aprirlo."),
    ("copy", "Copia per recuperare i dati", "Una copia dei tuoi dati, Salute e Diario compresi, anche di quelli che non sincronizzi, resta cifrata sul tuo computer o su un tuo server: serve a riaverli se perdi il telefono. Foto e documenti non sono compresi. Chi amministra il server non può leggerla. Per aprirla serve il tuo codice di recupero: se usi il Portachiavi iCloud arriva da solo sul telefono nuovo, altrimenti salvalo fuori dal telefono. Senza, la copia è persa. Se lo spegni, scolleghi il telefono o cancelli tutto, la copia si cancella dal computer o dal server. Se spegni solo la sincronizzazione di pasti o Salute e Diario, resta."),
    ("ai_claude", "Claude sul tuo server", "Claude può leggere e modificare i tuoi dati sul tuo server. Ciò che legge arriva ad Anthropic, che lo usa con le sue condizioni, anche fuori dall'Unione europea. Per Salute e Diario servono anche i permessi qui sopra. Se lo spegni, Claude si ferma; ciò che Anthropic ha già ricevuto resta ad Anthropic."),
    ("ai_chatgpt", "ChatGPT sul tuo server", "ChatGPT può leggere e modificare i tuoi dati sul tuo server. Ciò che legge arriva a OpenAI, che lo usa con le sue condizioni, anche fuori dall'Unione europea. Per Salute e Diario servono anche i permessi qui sopra. Se lo spegni, ChatGPT si ferma; ciò che OpenAI ha già ricevuto resta a OpenAI."),
    ("adult", "Età", "Ho almeno 18 anni."),
];

/// Gli stessi testi in inglese. Stesso significato, quindi stessa `VERSION`: cambiare lingua non fa richiedere
/// nulla. L'impronta è quella del testo mostrato, perciò dice anche in quale lingua è stato letto.
#[cfg(not(feature = "store"))]
const BODY_EN: &str = "Records, visits, measurements and deadlines. Medications and supplements, with the times you mark them as taken; tests you follow; allergies, conditions, surgeries, family history and donations; body composition. Also weight, body measurements, steps, and date and note of progress photos.";
#[cfg(not(feature = "store"))]
const TEXTS_EN: &[(&str, &str, &str)] = &[
    ("notice", "Where your data is", "Your data is on this device. WellCraft has no servers and no accounts: the developer of the app does not receive what you write and cannot read it.\n\nYour data leaves only if you decide so:\n• to your other devices, with sync: the data passes encrypted through your computer or a server of yours;\n• to your AI, if you connect one: what it reads reaches its provider;\n• to Open Food Facts, if you search for a food online;\n• to Apple, if you turn on the run map.\n\nThe Mac app also asks wellcraft.eu whether there is a new version. It does not send what you write, and you can turn the check off in Settings › Preferences.\n\nBelow you give the permissions, one at a time. As long as they are off, that data does not leave. You can change your mind at any time: what is on your devices stays.\n\nFor a question or an idea: contatti@wellcraft.eu. The full page is at wellcraft.eu/privacy-en.html."),
    ("server", "Health on your other devices", "Your Health data, including weight, body measurements, steps, medications and supplements, allergies and medical history you wrote down, reaches your other devices: it passes encrypted through your computer or your server. Of photos and documents only the information you wrote is passed, not the image or the file. If you turn it off, that data no longer leaves and what was left on the computer or server is deleted; everything stays on your devices. If you use a server of yours and connect an AI to it, that server opens the data and whoever runs it can read it. What the AI wrote and your devices have not yet received may stay encrypted on the server even afterwards: at most 7 days waiting to be sent, then 30 waiting to be read. Whoever runs the server can open it."),
    ("journal", JOURNAL_EN.0, JOURNAL_EN.1),
    ("ai_read", "Your AI reads Health", "Your AI can read Health data, including weight, body measurements, steps, medications and supplements, allergies and medical history you wrote down, and the list of progress photos. What it reads reaches the provider you chose (for example Anthropic or OpenAI), which uses it under its own terms, also outside the European Union. If you turn this off, new reads stop; what the provider has already received stays with it."),
    ("ai_write", "Your AI writes in Health", "Your AI can add, correct and delete Health data, if you allow it in “Your AI”. What it deletes can be restored from “Deleted by your AI”. Every entry it writes counts right away and stays in “Your AI’s log”, where you can undo it until you change it yourself."),
    ("mind_read", "Your AI reads the Journal", "Your AI can read the Journal: check-ins and everything you write, free thoughts included. What it reads reaches the provider you chose (for example Anthropic or OpenAI), which uses it under its own terms, also outside the European Union. While this is off, your AI does not even know whether you wrote anything. If you turn this off, new reads stop; what the provider has already received stays with it."),
    ("mind_write", "Your AI writes in the Journal", "Your AI can add, correct and delete Journal entries, if you allow it in “Your AI”. What it deletes can be restored from “Deleted by your AI”. Every entry it writes counts right away and stays in “Your AI’s log”, where you can undo it until you change it yourself."),
    ("daily", "Meals and workouts on your other devices", "Meals, workouts (including the GPS route of your runs and your average heart rate, if you record them) and profile (sex, age, height, activity, desired weight change) reach your other devices: they pass encrypted through your computer or your server. If you turn it off, that data no longer leaves and what was left on the computer or server is deleted; everything stays on your devices. If you use a server of yours and connect an AI to it, that server opens the data and whoever runs it can read it. What the AI wrote and your devices have not yet received may stay encrypted on the server even afterwards: at most 7 days waiting to be sent, then 30 waiting to be read. Whoever runs the server can open it."),
    ("copy", "Backup to recover your data", "A copy of your data, Health and Journal included, even what you do not sync, stays encrypted on your computer or a server of yours: it is there to get your data back if you lose your phone. Photos and documents are not included. Whoever runs the server cannot read it. To open it you need your recovery code: if you use iCloud Keychain it reaches your new phone by itself, otherwise save it outside your phone. Without it, the copy is lost. If you turn this off, unlink the phone or delete everything, the copy is deleted from the computer or server. If you only turn off syncing of meals or Health and Journal, it stays."),
    ("ai_claude", "Claude on your server", "Claude can read and edit your data on your server. What it reads reaches Anthropic, which uses it under its own terms, also outside the European Union. For Health and Journal you also need the permissions above. If you turn this off, Claude stops; what Anthropic has already received stays with Anthropic."),
    ("ai_chatgpt", "ChatGPT on your server", "ChatGPT can read and edit your data on your server. What it reads reaches OpenAI, which uses it under its own terms, also outside the European Union. For Health and Journal you also need the permissions above. If you turn this off, ChatGPT stops; what OpenAI has already received stays with OpenAI."),
    ("adult", "Age", "I am at least 18 years old."),
];

#[cfg(feature = "store")]
const BODY_EN: &str = "Meals, workouts, profile and permissions. Also the Journal: check-ins and everything you write. Also weight, body measurements, steps, and date and note of progress photos.";
#[cfg(feature = "store")]
const TEXTS_EN: &[(&str, &str, &str)] = &[
    ("notice", "Where your data is", "Your data is on this device. WellCraft has no servers and no accounts: the developer of the app does not receive what you write and cannot read it.\n\nYour data leaves only if you decide so:\n• to your other devices, with sync: the data passes encrypted through your computer or a server of yours;\n• to your AI, if you connect one: what it reads reaches its provider;\n• to Open Food Facts, if you search for a food online;\n• to Apple, if you turn on the run map.\n\nThe Mac app also asks wellcraft.eu whether there is a new version. It does not send what you write, and you can turn the check off in Settings › Preferences.\n\nBelow you give the permissions, one at a time. As long as they are off, that data does not leave. You can change your mind at any time: what is on your devices stays.\n\nFor a question or an idea: contatti@wellcraft.eu. The full page is at wellcraft.eu/privacy-en.html."),
    ("server", "Weight, measurements and steps on your other devices", "Weight, body measurements and steps reach your other devices: they pass encrypted through your computer or your server. Of progress photos only date and note are passed, not the image. If you turn it off, that data no longer leaves and what was left on the computer or server is deleted; everything stays on your devices. If you use a server of yours and connect an AI to it, that server opens the data and whoever runs it can read it. What the AI wrote and your devices have not yet received may stay encrypted on the server even afterwards: at most 7 days waiting to be sent, then 30 waiting to be read. Whoever runs the server can open it."),
    ("journal", JOURNAL_EN.0, JOURNAL_EN.1),
    ("ai_read", "Your AI reads your body measurements", "Your AI can read weight, body measurements, steps and the list of progress photos, not the images. What it reads reaches the provider you chose (Anthropic for Claude, OpenAI for ChatGPT), which uses it under its own terms, also outside the European Union. If you turn this off, new reads stop; what the provider has already received stays with it."),
    ("ai_write", "Your AI writes your body measurements", "Your AI can add, correct and delete weight, body measurements and steps, and delete progress photos; it cannot add them. What it deletes can be restored from “Deleted by your AI”. Every entry it writes counts right away and stays in “Your AI’s log”, where you can undo it until you change it yourself."),
    ("mind_read", "Your AI reads the Journal", "Your AI can read the Journal: check-ins and everything you write, free thoughts included. What it reads reaches the provider you chose (for example Anthropic or OpenAI), which uses it under its own terms, also outside the European Union. While this is off, your AI does not even know whether you wrote anything. If you turn this off, new reads stop; what the provider has already received stays with it."),
    ("mind_write", "Your AI writes in the Journal", "Your AI can add, correct and delete Journal entries, if you allow it in “Your AI”. What it deletes can be restored from “Deleted by your AI”. Every entry it writes counts right away and stays in “Your AI’s log”, where you can undo it until you change it yourself."),
    ("daily", "Meals and workouts on your other devices", "Meals, workouts (including the GPS route of your runs and your average heart rate, if you record them) and profile (sex, age, height, activity, desired weight change) reach your other devices: they pass encrypted through your computer or your server. If you turn it off, that data no longer leaves and what was left on the computer or server is deleted; everything stays on your devices. If you use a server of yours and connect an AI to it, that server opens the data and whoever runs it can read it. What the AI wrote and your devices have not yet received may stay encrypted on the server even afterwards: at most 7 days waiting to be sent, then 30 waiting to be read. Whoever runs the server can open it."),
    ("copy", "Backup to recover your data", "A copy of your data, Journal, body weight and measurements included, even what you do not sync, stays encrypted on your computer or a server of yours: it is there to get your data back if you lose your phone. Photos and documents are not included. It is encrypted with a key the server does not have, by design. To open it you need your recovery code: if you use iCloud Keychain it reaches your new phone by itself, otherwise save it outside your phone. Without it, the copy is lost. If you turn this off, unlink the phone or delete everything, the copy is deleted from the computer or server. If you only turn off syncing of meals or body measurements, it stays."),
    ("ai_claude", "Claude on your server", "Claude can read and edit your data on your server. What it reads reaches Anthropic, which uses it under its own terms, also outside the European Union. For body measurements you also need the permissions above. If you turn this off, Claude stops; what Anthropic has already received stays with Anthropic."),
    ("ai_chatgpt", "ChatGPT on your server", "ChatGPT can read and edit your data on your server. What it reads reaches OpenAI, which uses it under its own terms, also outside the European Union. For body measurements you also need the permissions above. If you turn this off, ChatGPT stops; what OpenAI has already received stays with OpenAI."),
    ("adult", "Age", "I am at least 18 years old."),
];

/// I testi nella lingua dell'app: la passa chi li mostra. Senza, o con una lingua che non c'è, l'italiano.
fn texts(lang: &str) -> (&'static [(&'static str, &'static str, &'static str)], &'static str) {
    if lang == "en" { (TEXTS_EN, BODY_EN) } else { (TEXTS, BODY) }
}

/// Che cos'è una voce, e in quale delle due schermate del primo avvio sta.
fn kind(purpose: &str) -> (&'static str, &'static str) {
    match purpose {
        "notice" => ("notice", ""),
        "adult" => ("declaration", ""),
        "daily" | "server" | "journal" | "copy" => ("consent", "devices"),
        _ => ("consent", "ai"),
    }
}

/// Che cosa può fare un'IA collegata al server. `provider` lo stabilisce il server, mai l'IA: «claude», «chatgpt».
/// Qualunque altro nome non ha consenso. I permessi sono gli stessi per tutte: chi legge può anche modificare.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct Allowed {
    pub read: bool,
    pub write: bool,
    pub health_read: bool,
    pub health_write: bool,
}

pub fn ai_allowed(conn: &Connection, provider: &str) -> CoreResult<Allowed> {
    let purpose = format!("ai_{provider}");
    // `ai_read` e `ai_write` sono scopi, non fornitori.
    if !matches!(provider, "claude" | "chatgpt") || !active(conn, &purpose)? {
        return Ok(Allowed::default());
    }
    let health_read = active(conn, "ai_read")?;
    Ok(Allowed { read: true, write: true, health_read, health_write: health_read && active(conn, "ai_write")? })
}


// Archivio App Store: l'app non ha Salute. Peso, misure del corpo, passi e foto dei progressi restano, con i loro
// consensi, ma nei testi non si chiamano «Salute». Si compila con `--features store` (scripts/archivio-app-store.sh).
// Testi in bozza, da validare dalla sessione giuridica; l'impronta registrata è quella di questi testi.
#[cfg(feature = "store")]
const BODY: &str = "Pasti, allenamenti, profilo e permessi. Anche il Diario: check-in e tutto ciò che scrivi. Anche peso, misure del corpo, passi, e data e nota delle foto dei progressi.";

// Correzioni della sessione giuridica del 14-12 (nota «Testi dei consensi Store…», punti 1-9), applicate solo qui.
// Punto 5, `notice`: riscritto il 24-12; il testo completo sta nella pagina wellcraft.eu/informativa-app.html, che va
// pubblicata prima dell'invio.
// Segnato, dipende da prove non fatte: punto 4 (chiave al server dopo lo scollegamento: da confermare con la sessione del server);
// punto 7 (`copy`: «secondo il progetto» finché la copia non è provata su un server vero; poi si può tornare a «Chi amministra il server non può leggerla»).
// Punto 3: la IA può elencare ed eliminare le foto dei progressi, non aggiungerle (BODY in wellcraft-mcp/main.rs).
// Punto 9: `adult` resta com'è.
#[cfg(feature = "store")]
const TEXTS: &[(&str, &str, &str)] = &[
    ("notice", "Dove stanno i tuoi dati", "I tuoi dati stanno su questo dispositivo. WellCraft non ha server né account: chi sviluppa l'app non riceve ciò che scrivi e non può leggerlo.\n\nI tuoi dati escono solo se lo decidi tu:\n• verso gli altri tuoi dispositivi, con la sincronizzazione: i dati passano cifrati dal tuo computer o da un tuo server;\n• verso la tua IA, se ne colleghi una: ciò che legge arriva al suo fornitore;\n• verso Open Food Facts, se cerchi un alimento online;\n• verso Apple, se accendi la mappa della corsa.\n\nL'app per Mac chiede anche a wellcraft.eu se c'è una versione nuova. Non manda ciò che scrivi, e puoi spegnere il controllo in Impostazioni › Preferenze.\n\nQui sotto dai i permessi, uno per volta. Finché sono spenti, quei dati non partono. Puoi cambiare idea quando vuoi: ciò che è sui tuoi dispositivi resta.\n\nPer una domanda o un'idea: contatti@wellcraft.eu. La pagina completa è su wellcraft.eu/informativa-app.html."),
    ("server", "Peso, misure e passi sugli altri tuoi dispositivi", "Peso, misure del corpo e passi arrivano agli altri tuoi dispositivi: passano cifrati dal tuo computer o dal tuo server. Delle foto dei progressi passano solo data e nota, non l'immagine. Se lo spegni, non partono più e ciò che è rimasto sul computer o sul server si cancella; sui dispositivi resta tutto. Se usi un tuo server e gli colleghi una IA, quel server apre i dati e chi lo amministra può leggerli. Ciò che la IA ha scritto e i tuoi dispositivi non hanno ancora ricevuto può restare cifrato sul server anche dopo: al massimo 7 giorni in attesa di partire, poi 30 in attesa che lo leggano. Chi amministra il server può aprirlo."),
    ("journal", JOURNAL.0, JOURNAL.1),
    ("ai_read", "La tua IA legge le misure del corpo", "La tua IA può leggere peso, misure del corpo, passi e l'elenco delle foto dei progressi, non le immagini. Ciò che legge arriva al fornitore che hai scelto (Anthropic per Claude, OpenAI per ChatGPT), che lo usa con le sue condizioni, anche fuori dall'Unione europea. Se lo spegni, si fermano le letture nuove; ciò che il fornitore ha già ricevuto resta a lui."),
    ("ai_write", "La tua IA scrive le misure del corpo", "La tua IA può aggiungere, correggere ed eliminare peso, misure del corpo e passi, ed eliminare le foto dei progressi; non può aggiungerle. Ciò che elimina si può ripristinare da «Eliminato dalla tua IA». Ogni voce che scrive vale subito e resta nel «Registro della tua IA», da dove puoi annullarla finché non la cambi tu."),
    ("mind_read", "La tua IA legge il Diario", "La tua IA può leggere il Diario: i check-in e tutto ciò che scrivi, pensieri liberi compresi. Ciò che legge arriva al fornitore che hai scelto (per esempio Anthropic o OpenAI), che lo usa con le sue condizioni, anche fuori dall'Unione europea. Finché è spento, la tua IA non sa nemmeno se hai scritto qualcosa. Se lo spegni, si fermano le letture nuove; ciò che il fornitore ha già ricevuto resta a lui."),
    ("mind_write", "La tua IA scrive nel Diario", "La tua IA può aggiungere, correggere ed eliminare voci del Diario, se in «La tua IA» lo consenti. Ciò che elimina si può ripristinare da «Eliminato dalla tua IA». Ogni voce che scrive vale subito e resta nel «Registro della tua IA», da dove puoi annullarla finché non la cambi tu."),
    ("daily", "Pasti e allenamenti sugli altri tuoi dispositivi", "Pasti, allenamenti (anche il percorso GPS delle corse e il battito medio, se li registri) e profilo (sesso, età, altezza, attività, variazione di peso voluta) arrivano agli altri tuoi dispositivi: passano cifrati dal tuo computer o dal tuo server. Se lo spegni, non partono più e ciò che è rimasto sul computer o sul server si cancella; sui dispositivi resta tutto. Se usi un tuo server e gli colleghi una IA, quel server apre i dati e chi lo amministra può leggerli. Ciò che la IA ha scritto e i tuoi dispositivi non hanno ancora ricevuto può restare cifrato sul server anche dopo: al massimo 7 giorni in attesa di partire, poi 30 in attesa che lo leggano. Chi amministra il server può aprirlo."),
    ("copy", "Copia per recuperare i dati", "Una copia dei tuoi dati, Diario, peso e misure del corpo compresi, anche di quelli che non sincronizzi, resta cifrata sul tuo computer o su un tuo server: serve a riaverli se perdi il telefono. Foto e documenti non sono compresi. È cifrata con una chiave che il server non ha, secondo il progetto. Per aprirla serve il tuo codice di recupero: se usi il Portachiavi iCloud arriva da solo sul telefono nuovo, altrimenti salvalo fuori dal telefono. Senza, la copia è persa. Se lo spegni, scolleghi il telefono o cancelli tutto, la copia si cancella dal computer o dal server. Se spegni solo la sincronizzazione di pasti o misure del corpo, resta."),
    ("ai_claude", "Claude sul tuo server", "Claude può leggere e modificare i tuoi dati sul tuo server. Ciò che legge arriva ad Anthropic, che lo usa con le sue condizioni, anche fuori dall'Unione europea. Per le misure del corpo servono anche i permessi qui sopra. Se lo spegni, Claude si ferma; ciò che Anthropic ha già ricevuto resta ad Anthropic."),
    ("ai_chatgpt", "ChatGPT sul tuo server", "ChatGPT può leggere e modificare i tuoi dati sul tuo server. Ciò che legge arriva a OpenAI, che lo usa con le sue condizioni, anche fuori dall'Unione europea. Per le misure del corpo servono anche i permessi qui sopra. Se lo spegni, ChatGPT si ferma; ciò che OpenAI ha già ricevuto resta a OpenAI."),
    ("adult", "Età", "Ho almeno 18 anni."),
];
pub const AREA: Area = Area {
    name: "privacy",
    migrations: &["CREATE TABLE privacy_choices (id INTEGER PRIMARY KEY, purpose TEXT NOT NULL, granted INTEGER NOT NULL,
        at TEXT NOT NULL, version INTEGER NOT NULL, text_hash TEXT NOT NULL);",
        // L'app che ha mostrato il testo. Senza valore: scelte di prima, vedi `edition_of`.
        "ALTER TABLE privacy_choices ADD COLUMN edition TEXT;"],
    tables: &["privacy_choices"],
    handle,
    summary: |_, _| Ok(Value::Null),
    seed_demo: |_| Ok(()),
};

fn hash(purpose: &str, lang: &str) -> String {
    let (texts, body) = texts(lang);
    let all = texts.iter().find(|t| t.0 == purpose).map(|t| format!("{}\n{}\n{body}", t.1, t.2)).unwrap_or_default();
    Sha256::digest(all.as_bytes()).iter().map(|b| format!("{b:02x}")).collect()
}

/// Le scelte che valgono in questo archivio. Sui dispositivi un sì arrivato da fuori conta solo dopo un sì dato qui
/// (`_sync_given`): chi scrive la scelta dice da sé chi è, e un server con la chiave del gruppo potrebbe fingersi il telefono.
/// Un no vale da chiunque arrivi, perché chiude soltanto. Informativa letta ed età non fanno partire nulla.
/// Sul server, dove nessuno può confermare, valgono le scelte ricevute.
fn valid(conn: &Connection) -> CoreResult<&'static str> {
    Ok(if crate::sync::holds_for_ai(conn)? { "1" } else { "(granted = 0 OR purpose IN ('notice', 'adult') OR gid IN (SELECT gid FROM _sync_given))" })
}

/// Le righe che parlano di uno scopo (`?1`). Per il Diario anche i no a «Salute e Diario» scritti con il testo di prima: chi
/// revoca da un dispositivo non ancora aggiornato vuole fermare anche il Diario.
const ABOUT: &str = "(purpose = ?1 OR ?1 = 'journal' AND purpose = 'server' AND granted = 0 AND version < 10)";

/// L'ultima scelta che vale qui: conta l'orologio della sincronizzazione, non l'ora scritta dal dispositivo.
fn last(conn: &Connection, purpose: &str) -> CoreResult<Option<Value>> {
    let valid = valid(conn)?;
    Ok(rows(conn, &format!("SELECT * FROM privacy_choices WHERE {ABOUT} AND {valid} ORDER BY hlc DESC, id DESC LIMIT 1"), [purpose])?.into_iter().next())
}

/// L'ultima scelta scritta è un sì, anche se dato altrove e non ancora confermato qui.
pub(crate) fn said_yes(conn: &Connection, purpose: &str) -> CoreResult<bool> {
    Ok(rows(conn, &format!("SELECT granted FROM privacy_choices WHERE {ABOUT} ORDER BY hlc DESC, id DESC LIMIT 1"), [purpose])?.first().is_some_and(|r| r["granted"] == 1))
}

/// L'app che ha mostrato il testo di una scelta. Quelle registrate prima di `edition` si riconoscono dalla versione: la 4 è
/// esistita solo nell'app dell'App Store (quella completa è passata dalla 3 alla 5). Dalla 6 ogni app scrive il proprio nome:
/// se manca, o non è uno dei due, non si sa quale testo sia stato mostrato e il sì non vale per nessuna.
fn edition_of(r: &Value) -> Option<&'static str> {
    match (r["edition"].as_str(), r["version"].as_i64().unwrap_or(0)) {
        (Some(STORE), _) | (None, 4) => Some(STORE),
        (Some(FULL), _) | (None, ..=5) => Some(FULL),
        _ => None,
    }
}

/// Il sì che vale qui: l'ultimo dato nell'app `edition` (o in una qualunque) dopo l'ultimo no, sul testo di adesso o su uno
/// più nuovo, visto da un dispositivo più aggiornato. Con iPhone App Store e Desk completa sullo stesso gruppo i due sì
/// convivono: guardare solo l'ultima scelta li farebbe annullare a vicenda.
fn given(conn: &Connection, purpose: &str, edition: Option<&str>) -> CoreResult<bool> {
    // Lo stesso testo nelle due app.
    let edition = edition.filter(|_| !matches!(purpose, "adult" | "journal"));
    let valid = valid(conn)?;
    let list = rows(conn, &format!("SELECT granted, version, edition FROM privacy_choices WHERE {ABOUT} AND {valid} ORDER BY hlc DESC, id DESC"), [purpose])?;
    // Per ciascuna app conta il suo ultimo sì.
    let ok = |e: &str| list.iter().take_while(|r| r["granted"] == 1).find(|r| edition_of(r) == Some(e))
        .is_some_and(|r| r["version"].as_i64().unwrap_or(0) >= since(e, purpose));
    Ok(match edition {
        Some(e) => ok(e),
        None => ok(FULL) || ok(STORE),
    })
}

/// Il consenso c'è ed è dato sul testo che questa app mostra. La copia sul server non mostra testi: lì vale il sì dato in una
/// qualunque delle due app. Fa eccezione l'IA su Salute: se la persona manda al server Salute e Psiche (consenso dell'app
/// completa), non basta il sì dell'App Store, che parla solo di peso, misure, passi e foto. Lo stesso finché sul server ne resta
/// qualcosa: tolto il consenso, Salute si cancella solo dopo averla restituita, e un sì dell'App Store può arrivare prima.
pub fn active(conn: &Connection, purpose: &str) -> CoreResult<bool> {
    if !crate::sync::holds_for_ai(conn)? {
        return given(conn, purpose, Some(EDITION));
    }
    let whole = matches!(purpose, "ai_read" | "ai_write") && (server_covers_health(conn)? || crate::sync::holds_health(conn)?);
    given(conn, purpose, whole.then_some(FULL))
}

/// Sul server possono stare Salute e Psiche: lo dice solo il testo dell'app completa.
pub(crate) fn server_covers_health(conn: &Connection) -> CoreResult<bool> {
    given(conn, "server", Some(FULL))
}

/// La persona ha tolto il consenso: l'ultima scelta è un no. Diverso da non averlo mai dato, o da un testo cambiato.
pub(crate) fn revoked(conn: &Connection, purpose: &str) -> CoreResult<bool> {
    Ok(last(conn, purpose)?.is_some_and(|r| r["granted"] == 0))
}

/// Pasti e allenamenti sul server: che cosa può fare un'IA, qualunque sia. Detto un no, niente; senza un
/// sì può leggere ma non scrivere, perché ciò che scrive non arriverebbe ai dispositivi. Sui dispositivi può tutto.
/// → (legge, scrive)
pub fn daily_allowed(conn: &Connection) -> CoreResult<(bool, bool)> {
    if !crate::sync::holds_for_ai(conn)? {
        return Ok((true, true));
    }
    Ok((!revoked(conn, "daily")?, active(conn, "daily")?))
}

/// La persona ha detto no a questa IA. Con `--owner`, esente dal consenso mai chiesto, un no detto vale comunque.
/// Un fornitore senza una sua voce (Muse) non si può rifiutare.
pub fn ai_refused(conn: &Connection, provider: &str) -> CoreResult<bool> {
    match provider {
        "claude" => revoked(conn, "ai_claude"),
        "chatgpt" => revoked(conn, "ai_chatgpt"),
        _ => Ok(false),
    }
}

/// L'ultima revoca di un consenso: (id globale, dispositivo che l'ha fatta).
pub(crate) fn last_revoke(conn: &Connection, purpose: &str) -> CoreResult<Option<(String, String)>> {
    Ok(last_revoke_at(conn, purpose)?.map(|(g, o, _)| (g, o)))
}

/// Con la data.
pub(crate) fn last_revoke_at(conn: &Connection, purpose: &str) -> CoreResult<Option<(String, String, String)>> {
    let r = rows(conn, &format!("SELECT gid, origin, at FROM privacy_choices WHERE {ABOUT} AND granted = 0 ORDER BY hlc DESC, id DESC LIMIT 1"), [purpose])?;
    Ok(r.first().and_then(|r| Some((r["gid"].as_str()?.to_string(), r["origin"].as_str().unwrap_or("").to_string(), r["at"].as_str().unwrap_or("").to_string()))))
}

/// Perché un sì già detto qui non vale: (il testo è cambiato o era quello dell'altra app, è stato dato solo su un altro
/// dispositivo). Mai tutti e due. Lo usano la pagina dei permessi e l'avviso della sincronizzazione (`sync::held`).
pub(crate) fn why_not(conn: &Connection, purpose: &str) -> CoreResult<(bool, bool)> {
    if active(conn, purpose)? {
        return Ok((false, false));
    }
    let renew = last(conn, purpose)?.is_some_and(|r| r["granted"] == 1);
    Ok((renew, !renew && said_yes(conn, purpose)?))
}

fn get(conn: &Connection, lang: &str) -> CoreResult<Value> {
    let (texts, body) = texts(lang);
    let mut list = Vec::new();
    for (p, title, text) in texts {
        let l = last(conn, p)?;
        let on = active(conn, p)?;
        // Accettato, ma su un testo di prima o nell'altra app: si chiede di nuovo. Acceso su un altro dispositivo: qui serve un
        // sì a parte.
        let (old, elsewhere) = why_not(conn, p)?;
        list.push(json!({ "purpose": p, "kind": kind(p).0, "group": kind(p).1, "title": title, "text": text, "granted": on, "renew": old, "elsewhere": elsewhere,
            "at": l.as_ref().map(|r| r["at"].clone()), "version": l.as_ref().map(|r| r["version"].clone()) }));
    }
    let history = rows(conn, "SELECT purpose, granted, at, version, text_hash FROM privacy_choices WHERE purpose <> 'erase_all' ORDER BY hlc DESC, id DESC", [])?;
    Ok(json!({ "draft": true, "version": VERSION, "covers": body, "choices": list, "history": history, "erasing": crate::sync::erase_pending(conn)?, "server_done": crate::sync::server_done(conn)? }))
}

fn add(conn: &Connection, purpose: &str, granted: bool, lang: &str) -> CoreResult<()> {
    conn.execute(
        "INSERT INTO privacy_choices (purpose, granted, at, version, text_hash, edition) VALUES (?1,?2,?3,?4,?5,?6)",
        (purpose, granted as i64, chrono::Local::now().format("%Y-%m-%dT%H:%M:%S").to_string(), VERSION, hash(purpose, lang), EDITION),
    )?;
    Ok(())
}

/// «Scollega tutto»: toglie ogni consenso e ogni accesso dei professionisti, e fa cancellare i blocchi sulla
/// casella al prossimo scambio. Funziona senza rete; sui dispositivi non cambia nulla. → {consents, professionals}
fn disconnect_all(conn: &Connection, lang: &str) -> CoreResult<Value> {
    if crate::sync::is_server(conn)? {
        return Err(CoreError::new("not_allowed", "I permessi si danno e si tolgono solo dall'app."));
    }
    let ids = |sql: &str| -> CoreResult<Vec<i64>> { Ok(rows(conn, sql, [])?.iter().filter_map(|r| r["id"].as_i64()).collect()) };
    let mut professionals = 0;
    // Prima i consensi firmati, che portano via le loro condivisioni; poi quelle rimaste.
    for id in ids("SELECT id FROM consents WHERE status = 'signed'")? {
        crate::dispatch(conn, "health.consents.revoke", &json!({ "id": id }))?;
        professionals += 1;
    }
    for id in ids("SELECT id FROM shares WHERE revoked_at IS NULL")? {
        crate::dispatch(conn, "health.shares.revoke", &json!({ "id": id }))?;
        professionals += 1;
    }
    let mut consents = 0;
    for (p, ..) in TEXTS.iter().filter(|t| kind(t.0).0 == "consent") {
        if said_yes(conn, p)? {
            add(conn, p, false, lang)?;
            consents += 1;
        }
    }
    // Anche un no mai detto, per questi: è ciò che fa restituire e cancellare al server.
    for p in ["server", "journal", "daily"] {
        if !revoked(conn, p)? {
            add(conn, p, false, lang)?;
        }
    }
    crate::sync::settle_consent(conn)?;
    crate::sync::erase_mailbox(conn)?;
    Ok(json!({ "consents": consents, "professionals": professionals }))
}

/// `set {purpose, granted}`: una riga nuova. Si chiama solo dalle app.
fn set(conn: &Connection, a: &Value) -> CoreResult<Value> {
    let purpose = s(a, "purpose")?;
    let granted = a["granted"].as_bool().ok_or_else(|| CoreError::arg("granted"))?;
    if !TEXTS.iter().any(|t| t.0 == purpose) {
        return Err(CoreError::arg("purpose"));
    }
    if crate::sync::is_server(conn)? {
        return Err(CoreError::new("not_allowed", "I permessi si danno e si tolgono solo dall'app."));
    }
    if kind(purpose).0 != "consent" && !granted {
        return Err(CoreError::arg("granted"));
    }
    if granted && kind(purpose).0 == "consent" && !active(conn, "notice")? {
        return Err(CoreError::new("notice_first", "Prima leggi «Dove stanno i tuoi dati»."));
    }
    if granted && purpose == "ai_write" && !active(conn, "ai_read")? {
        return Err(CoreError::new("read_first", "Prima serve il permesso perché la tua IA legga Salute."));
    }
    if granted && purpose == "mind_write" && !active(conn, "mind_read")? {
        return Err(CoreError::new("read_first", "Prima serve il permesso perché la tua IA legga il Diario."));
    }
    // Se il consenso di prima non vale più (testo cambiato, altra app) lo si registra adesso: altrimenti il sì nuovo sembrerebbe
    // la continuazione di quello vecchio, e ciò che intanto è rimasto indietro non ripartirebbe.
    crate::sync::settle_consent(conn)?;
    let lang = a["lang"].as_str().unwrap_or("it");
    let add = |p: &str, g: bool| add(conn, p, g, lang);
    let was = said_yes(conn, purpose)?;
    let tx = conn.unchecked_transaction()?;
    if granted && !active(conn, purpose)? || !granted && was {
        add(purpose, granted)?;
    }
    // Chi non può leggere non può nemmeno scrivere.
    for (read, write) in [("ai_read", "ai_write"), ("mind_read", "mind_write")] {
        if purpose == read && !granted && said_yes(conn, write)? {
            add(write, false)?;
        }
    }
    tx.commit()?;
    crate::sync::settle_consent(conn)?;
    get(conn, lang)
}

fn handle(conn: &Connection, cmd: &str, a: &Value) -> CoreResult<Value> {
    let lang = a["lang"].as_str().unwrap_or("it");
    match cmd {
        "get" => get(conn, lang),
        "set" => set(conn, a),
        "disconnect_all" => disconnect_all(conn, lang),
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: privacy.{cmd}"))),
    }
}
