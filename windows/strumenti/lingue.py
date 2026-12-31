#!/usr/bin/env python3
"""Genera windows/ui/lingue/*.js dai cataloghi dell'app (apple/App). Nessun testo si traduce a mano qui.

it.js      solo le voci in cui l'italiano mostrato è diverso dalla chiave
en.js      tutte le voci inglesi
nomi.js    nomi inglesi di alimenti, esercizi e porzioni
windows.js  le voci che nominano il Mac, dette per Windows (nelle due lingue)
nucleo.js  modelli dei messaggi del nucleo con parametri (CoreMessages.swift)
Uso: python3 windows/strumenti/lingue.py [--controlla]
"""
import json, pathlib, re, sys

radice = pathlib.Path(__file__).resolve().parents[2]
app, fuori = radice / "apple/App", radice / "windows/ui/lingue"


def valore(v):
    if "stringUnit" in v:
        return v["stringUnit"]["value"]
    # Plurali: { "one": …, "other": … }
    return {k: x["stringUnit"]["value"] for k, x in v["variations"]["plural"].items()}


def modulo(d):
    # Una voce per riga: le differenze restano leggibili.
    righe = ",\n".join(f"{json.dumps(k, ensure_ascii=False)}:{json.dumps(v, ensure_ascii=False)}" for k, v in sorted(d.items()))
    return "// Generato da windows/strumenti/lingue.py: non modificare a mano.\nexport default {\n" + righe + "\n};\n"


voci = json.loads((app / "Localizable.xcstrings").read_text())["strings"]
lingue = {"it": {}, "en": {}}
for chiave, v in voci.items():
    for codice, x in v.get("localizations", {}).items():
        if codice in lingue:
            testo = valore(x)
            if codice == "en" or testo != chiave:
                lingue[codice][chiave] = testo

# Ciò che su Windows si chiama in un altro modo. Si tocca solo il catalogo: un testo della persona resta com'è.
REGOLE = {
    # Le condizioni di Apple valgono solo per le app prese dal suo negozio: su Windows la frase sparisce.
    "it": [(r"^Per l’uso su questo dispositivo valgono le condizioni standard di Apple per le app\. | Per l’uso (?:su questo dispositivo )?valgono le condizioni standard di Apple per le app\.", ""), (r"\bMac\b", "PC"), (r"⌥⌘T", "Alt+Home"), (r"⇧⌘Z", "Ctrl+Y"), (r"⇧⌘", "Ctrl+Maiusc+"), (r"⌥⌘", "Ctrl+Alt+"), (r"⌘", "Ctrl+"), (r"nel Finder", "in Esplora file")],
    "en": [(r"^Apple’s standard (?:app )?terms[^.]*\. | Apple’s standard (?:app )?terms[^.]*\.", ""), (r"\bMac\b", "PC"), (r"⌥⌘T", "Alt+Home"), (r"⇧⌘Z", "Ctrl+Y"), (r"⇧⌘", "Ctrl+Shift+"), (r"⌥⌘", "Ctrl+Alt+"), (r"⌘", "Ctrl+"), (r"Ctrl\+Return", "Ctrl+Enter"), (r"in Finder", "in File Explorer")],
}
# I motivi dei cambi di carico (core/src/calc.rs, training.rs, training_a.rs): sul Mac restano in italiano anche in inglese.
MOTIVI = {
    "Due sedute di fila sotto l'obiettivo": "Two workouts in a row below the goal",
    "Obiettivo non ancora raggiunto in tutte le serie": "Goal not reached in every set yet",
    "Tutte le serie all'obiettivo con le ripetizioni in riserva previste": "Every set at the goal with the planned reps in reserve",
    "Tutte le serie all'obiettivo con le ripetizioni in riserva previste.": "Every set at the goal with the planned reps in reserve.",
    "Calibrazione conclusa": "Calibration finished",
    "Non tutte le serie previste sono state fatte": "Not all planned sets were done",
    "Nessuna serie di lavoro confrontabile in questa seduta.": "No comparable working set in this workout.",
    "Non tutte le serie sono arrivate al tetto dell'intervallo: il carico resta e si consolida.": "Not every set reached the top of the range: the load stays, to settle in.",
    "Una serie è rimasta sotto il minimo: il carico resta e si consolida.": "One set stayed below the minimum: the load stays, to settle in.",
    "Non tutte le serie sono arrivate al minimo dell'intervallo: il carico resta e si consolida.": "Not every set reached the bottom of the range: the load stays, to settle in.",
    "Senza RIR registrato si sale al massimo di un gradino.": "Without a logged RIR it goes up one step at most.",
    "Ripetizioni oltre l'intervallo, ma RIR non registrato: sale solo di un gradino.": "Reps above the range, but no RIR logged: it goes up only one step.",
    "Ripetizioni sotto l'intervallo e RIR non registrato: scende di un gradino.": "Reps below the range and no RIR logged: it goes down one step.",
    "RIR non registrato: carico invariato, obiettivo di ripetizioni prudente.": "RIR not logged: load unchanged, cautious rep goal.",
    "Obiettivo centrato: dentro la seduta il carico resta, la progressione si decide a fine seduta.": "Goal met: the load stays during the workout, progression is decided at the end.",
    "È la prima volta con questo esercizio: il peso si regola subito.": "It’s the first time with this exercise: the weight adjusts right away.",
    "%@ sedute di fila sotto l'obiettivo: scarico di circa il %@% e si riparte dal minimo dell'intervallo.": "%@ workouts in a row below the goal: deload of about %@%% and restart from the bottom of the range.",
    "%@ ripetizioni con RIR %@: dentro l'intervallo, la prossima punta a %@.": "%@ reps with RIR %@: within the range, aim for %@ next time.",
    "Tetto dell'intervallo (%@) con RIR %@: sale di un gradino e si riparte da %@.": "Top of the range (%@) with RIR %@: it goes up one step and restarts from %@.",
    "%@ ripetizioni con RIR %@ (obiettivo %@ con RIR %@): circa %@ in più del previsto.": "%@ reps with RIR %@ (goal %@ with RIR %@): about %@ more than planned.",
    "%@ ripetizioni con RIR %@ (obiettivo %@ con RIR %@): circa %@ in meno del previsto.": "%@ reps with RIR %@ (goal %@ with RIR %@): about %@ fewer than planned.",
    "%@ ripetizioni con RIR %@, obiettivo %@ con RIR %@.": "%@ reps with RIR %@, goal %@ with RIR %@.",
    "Un gradino dell'attrezzo sarebbe un salto troppo grande: il carico resta %@ kg.": "One step on this equipment would be too big a jump: the load stays at %@ kg.",
}
A_MANO = {
    "Ora, %@": ("Ora, %@", "Time, %@"),
    "Scegli qualcosa, oppure salta questo passo.": ("Scegli qualcosa, oppure salta questo passo.", "Choose something, or skip this step."),
    **{k: (k, v) for k, v in MOTIVI.items()},
    "compresse, gocce, mg…": ("compresse, gocce, mg…", "tablets, drops, mg…"),
    "ORA": ("ORA", "TIME"),
    "TIPO": ("TIPO", "TYPE"),
    "CHI": ("CHI", "WHO"),
    "letture": ("letture", "reads"),
    "anteprime": ("anteprime", "previews"),
    "ingredienti": ("ingredienti", "ingredients"),
    "Esportata la tabella %@": ("Esportata la tabella %@", "Exported the table %@"),
    "L'archivio non si apre": ("L'archivio non si apre", "The archive won’t open"),
    "I tuoi dati non sono stati cambiati. Chiudi WellCraft e riprova.": ("I tuoi dati non sono stati cambiati. Chiudi WellCraft e riprova.", "Your data hasn’t been changed. Close WellCraft and try again."),
    "Questa funzione c’è solo nell’app installata.": ("Questa funzione c’è solo nell’app installata.", "This feature is only in the installed app."),
    "Questa pagina non è ancora in WellCraft per Windows.": ("Questa pagina non è ancora in WellCraft per Windows.", "This page isn’t in WellCraft for Windows yet."),
    "%@ kcal a porzione · 1 porz.": ("%@ kcal a porzione · 1 porz.", "%@ kcal per serving · 1 serving"),
    "Esportato, ma senza %lld tra foto e documenti: su questo PC il file manca o non si legge. %@": ("Esportato, ma senza %lld tra foto e documenti: su questo PC il file manca o non si legge. %@", "Exported, but without %lld photos or documents: on this PC the file is missing or can’t be read. %@"),
    "I dati su questo PC sono cancellati, ma non è riuscito a scollegarsi dagli altri dispositivi. La sincronizzazione resta ferma, così i dati non tornano. Tocca «Riprova» per scollegarlo.": ("I dati su questo PC sono cancellati, ma non è riuscito a scollegarsi dagli altri dispositivi. La sincronizzazione resta ferma, così i dati non tornano. Tocca «Riprova» per scollegarlo.", "The data on this PC is deleted, but it couldn’t disconnect from your other devices. Sync stays off, so the data won’t come back. Select “Try again” to disconnect it."),
    "Dati importati. Nella cartella mancavano %lld tra foto e documenti: %@": ("Dati importati. Nella cartella mancavano %lld tra foto e documenti: %@", "Data imported. The folder was missing %lld photos or documents: %@"),
    "Non riesco a leggere le foto e i documenti della cartella: non è stato importato nulla.": ("Non riesco a leggere le foto e i documenti della cartella: non è stato importato nulla.", "I can’t read the photos and documents in the folder: nothing was imported."),
    "Non riesco a copiare le foto e i documenti della cartella: non è stato importato nulla. Libera un po’ di spazio e riprova.": ("Non riesco a copiare le foto e i documenti della cartella: non è stato importato nulla. Libera un po’ di spazio e riprova.", "I can’t copy the photos and documents in the folder: nothing was imported. Free up some space and try again."),
    "Il disco di questo PC non è cifrato": ("Il disco di questo PC non è cifrato", "This PC’s disk isn’t encrypted"),
    "Chi prende il PC può leggere i dati di WellCraft anche senza la tua password. Puoi accendere la crittografia nelle impostazioni di Windows, se la tua versione la prevede.": ("Chi prende il PC può leggere i dati di WellCraft anche senza la tua password. Puoi accendere la crittografia nelle impostazioni di Windows, se la tua versione la prevede.", "Anyone who takes the PC can read your WellCraft data even without your password. You can turn on encryption in Windows settings, if your edition has it."),
    "Scrivi o detta quello che vuoi ricordare": ("Scrivi quello che vuoi ricordare", "Write a quick note"),
    "Scrivi o detta una nota": ("Scrivi una nota", "Write a note"),
    "volume %@ kg": ("volume %@ kg", "volume %@ kg"),
    "1 alimento · per 100 g": ("1 alimento · per 100 g", "1 food · per 100 g"),
    "Dati di prova, inventati.": ("Dati di prova, inventati.", "Sample data, all made up."),
    "Apri le impostazioni di Windows": ("Apri le impostazioni di Windows", "Open Windows settings"),
    "Non mostrare più": ("Non mostrare più", "Don’t show again"),
    "Nel Portachiavi manca la sua chiave. I dati restano qui.": ("Manca la sua chiave. I dati restano qui.", "Its key is missing. Your data stays here."),
    "Il Portachiavi non risponde: la chiave non è stata salvata e nulla è stato collegato.": ("Windows non conserva la chiave: nulla è stato collegato.", "Windows isn’t keeping the key: nothing was connected."),
    "Windows non conserva la chiave: nulla è stato collegato.": ("Windows non conserva la chiave: nulla è stato collegato.", "Windows isn’t keeping the key: nothing was connected."),
    "questo Mac": ("questo PC", "this PC"),
    "Impostazioni › Dati sul telefono › Cancella tutto. Chiede due conferme e non si può annullare: esporta prima una copia.": ("Impostazioni › Privacy › Cancella tutto. Chiede due conferme e non si può annullare: esporta prima una copia.", "Settings › Privacy › Delete everything. It asks two confirmations and can’t be undone: export a backup first."),
    "Non riesco a copiare il testo.": ("Non riesco a copiare il testo.", "I can’t copy the text."),
    "Codice QR per collegare l'iPhone": ("Codice QR per collegare l'iPhone", "QR code to link the iPhone"),
    "Anticipo": ("Anticipo", "Notice"),
    "Invio": ("Invio", "Enter"),
    "Salva il check-in": ("Salva il check-in", "Save the check-in"),
    "%@: meno": ("%@: meno", "%@: less"),
    "Alcuni file che hai cancellato sono ancora su questo PC: forse sono aperti in un altro programma. Chiudilo e tocca «Riprova». WellCraft riprova anche al prossimo avvio.": ("Alcuni file che hai cancellato sono ancora su questo PC: forse sono aperti in un altro programma. Chiudilo e tocca «Riprova». WellCraft riprova anche al prossimo avvio.", "Some files you deleted are still on this PC: they may be open in another program. Close it and choose “Try again”. WellCraft also tries again the next time it opens."),
    # La mappa della corsa: OpenFreeMap al posto di Apple.
    "Mappa Apple": ("Mappa", "Map"),
    "Apple riceve la zona di mappa che guardi.": ("OpenFreeMap riceve la zona di mappa che guardi.", "OpenFreeMap receives the map area you look at."),
    "Per mostrare la mappa, Apple riceve la zona che guardi, cioè dove hai corso. Il percorso resta salvato qui; va agli altri tuoi dispositivi solo se accendi «Pasti e allenamenti sugli altri tuoi dispositivi».": ("Per mostrare la mappa, WellCraft chiede a OpenFreeMap (un servizio esterno) la zona che guardi, cioè dove hai corso. Il servizio vede anche l’indirizzo di rete del dispositivo. Il percorso resta salvato qui; va agli altri tuoi dispositivi solo se accendi «Pasti e allenamenti sugli altri tuoi dispositivi».", "To show the map, WellCraft asks OpenFreeMap (an external service) for the area you look at, that is where you ran. The service also sees the device’s network address. The route stays saved here; it goes to your other devices only if you turn on “Meals and workouts on your other devices”."),
    "Su Windows la mappa della corsa arriva da OpenFreeMap, non da Apple. Se scarichi la dettatura, il file arriva da Hugging Face; la tua voce resta sul PC. Anche questa app chiede a wellcraft.eu se c’è una versione nuova: lo spegni in Impostazioni › Preferenze.": ("Su Windows la mappa della corsa arriva da OpenFreeMap, non da Apple. Se scarichi la dettatura, il file arriva da Hugging Face; la tua voce resta sul PC. Anche questa app chiede a wellcraft.eu se c’è una versione nuova: lo spegni in Impostazioni › Preferenze.", "On Windows the run map comes from OpenFreeMap, not from Apple. If you download dictation, the file comes from Hugging Face; your voice stays on the PC. This app also asks wellcraft.eu whether there is a new version: turn it off in Settings › Preferences."),
    "La mappa non si carica: resta la forma del percorso.": ("La mappa non si carica: resta la forma del percorso.", "The map doesn’t load: the shape of the route stays."),
    "Avvicina": ("Avvicina", "Zoom in"),
    "Allontana": ("Allontana", "Zoom out"),
    "Tutto il percorso": ("Tutto il percorso", "Whole route"),
    # La fonte che il nucleo scrive su un alimento preso online.
    "Open Food Facts · licenza ODbL": ("Open Food Facts · licenza ODbL", "Open Food Facts · ODbL license"),
    # Dettatura: il motore è nostro e il modello si scarica.
    "Dettatura": ("Dettatura", "Dictation"),
    "%lld MB su questo PC. La voce non esce mai da qui.": ("%lld MB su questo PC. La voce non esce mai da qui.", "%lld MB on this PC. Your voice never leaves it."),
    "Su questo PC la dettatura non è disponibile. Puoi scrivere con la tastiera.": ("Su questo PC la dettatura non è disponibile. Puoi scrivere con la tastiera.", "Dictation isn’t available on this PC. You can type with the keyboard."),
    "Per dettare serve il microfono. Puoi permetterlo nelle impostazioni di Windows.": ("Per dettare serve il microfono. Puoi permetterlo nelle impostazioni di Windows.", "Dictation needs the microphone. You can allow it in Windows settings."),
    "La dettatura si è fermata. Riprova, o scrivi con la tastiera.": ("La dettatura si è fermata. Riprova, o scrivi con la tastiera.", "Dictation stopped. Try again, or type with the keyboard."),
    "Non c’è abbastanza spazio, o il disco non si può scrivere. Servono 190 MB liberi.": ("Non c’è abbastanza spazio, o il disco non si può scrivere. Servono 190 MB liberi.", "There isn’t enough space, or the disk can’t be written. 190 MB free are needed."),
    "Lo scaricamento non è riuscito. Controlla la connessione e riprova.": ("Lo scaricamento non è riuscito. Controlla la connessione e riprova.", "The download didn’t work. Check the connection and try again."),
    "Scaricare la dettatura?": ("Scaricare la dettatura?", "Download dictation?"),
    "Per scrivere ciò che dici serve un file di %lld MB. Si scarica una volta sola da Hugging Face, un servizio esterno, che vede l’indirizzo di rete del PC. La tua voce non esce mai dal PC: la trascrive WellCraft, qui. Puoi togliere il file in Impostazioni › Privacy.": ("Per scrivere ciò che dici serve un file di %lld MB. Si scarica una volta sola da Hugging Face, un servizio esterno, che vede l’indirizzo di rete del PC. La tua voce non esce mai dal PC: la trascrive WellCraft, qui. Puoi togliere il file in Impostazioni › Privacy.", "To write what you say, a %lld MB file is needed. It is downloaded only once from Hugging Face, an external service, which sees the PC’s network address. Your voice never leaves the PC: WellCraft transcribes it here. You can remove the file in Settings › Privacy."),
    "Scarica": ("Scarica", "Download"),
    "Scarico la dettatura: %lld di %lld MB": ("Scarico la dettatura: %lld di %lld MB", "Downloading dictation: %lld of %lld MB"),
    "Trascrivo…": ("Trascrivo…", "Transcribing…"),
    "La dettatura è pronta: premi il microfono e parla.": ("La dettatura è pronta: premi il microfono e parla.", "Dictation is ready: click the microphone and speak."),
    # Aggiornamenti: qui si apre la pagina, non si installa.
    "Puoi scaricare la versione %@ dalla pagina di WellCraft. I tuoi dati restano dove sono.": ("Puoi scaricare la versione %@ dalla pagina di WellCraft. I tuoi dati restano dove sono.", "You can download version %@ from the WellCraft page. Your data stays where it is."),
    "Apri la pagina": ("Apri la pagina", "Open the page"),
    "Scarica l'aggiornamento": ("Scarica l'aggiornamento", "Download the update"),
    "C'è la versione %@": ("C'è la versione %@", "Version %@ is available"),
    "Hai già l'ultima versione.": ("Hai già l'ultima versione.", "You already have the latest version."),
    "Non riesco a sapere se c'è una versione nuova. Riprova più tardi.": ("Non riesco a sapere se c'è una versione nuova. Riprova più tardi.", "I can’t find out whether there’s a new version. Try again later."),
    "WellCraft chiede a wellcraft.eu se c'è una versione nuova e te lo dice: non scarica niente da sola. Il sito riceve indirizzo di rete, ora e versione dell'app, mai ciò che scrivi.": ("WellCraft chiede a wellcraft.eu se c'è una versione nuova e te lo dice: non scarica niente da sola. Il sito riceve indirizzo di rete, ora e versione dell'app, mai ciò che scrivi.", "WellCraft asks wellcraft.eu whether there is a new version and tells you: it doesn’t download anything by itself. The site receives your network address, the time and the app version, never what you write."),
    "%@: più": ("%@: più", "%@: more"),
    "Salva le modifiche, poi aggiungi: al diario va il pasto salvato.": ("Salva le modifiche, poi aggiungi: al diario va il pasto salvato.", "Save the changes, then add it: the diary gets the saved meal."),
}
finestre = {"it": {}, "en": {}}
for chiave in voci:
    for codice, regole in REGOLE.items():
        def cambia(x):
            for da, a in regole:
                x = re.sub(da, a, x)
            return x
        v = lingue[codice].get(chiave, chiave)
        nuovo = {k: cambia(x) for k, x in v.items()} if isinstance(v, dict) else cambia(v)
        if nuovo != v:
            finestre[codice][chiave] = nuovo
for chiave, (it, en) in A_MANO.items():
    finestre["it"][chiave], finestre["en"][chiave] = it, en

swift = (app / "CoreMessages.swift").read_text()
blocco = swift[swift.index("templates: [String] = ["):]
blocco = blocco[: blocco.index("\n    ]")]
modelli = [json.loads(m) for m in re.findall(r'^\s*("(?:[^"\\]|\\.)*"),?\s*$', blocco, re.M)]
modelli += [k for k in MOTIVI if "%@" in k]
modelli.sort(key=lambda m: -len(m.replace("%@", "")))

file = {
    "it.js": modulo(lingue["it"]),
    "en.js": modulo(lingue["en"]),
    "windows.js": "// Generato da windows/strumenti/lingue.py: non modificare a mano.\nexport default " + json.dumps(finestre, ensure_ascii=False, indent=0, sort_keys=True) + ";\n",
    "nomi.js": modulo(json.loads((app / "names_en.json").read_text())),
    "nucleo.js": "// Generato da windows/strumenti/lingue.py: non modificare a mano.\nexport default " + json.dumps(modelli, ensure_ascii=False, indent=0) + ";\n",
}
vecchi = [n for n, t in file.items() if not (fuori / n).exists() or (fuori / n).read_text() != t]
if "--controlla" in sys.argv:
    sys.exit(f"Da rigenerare: {', '.join(vecchi)}" if vecchi else 0)
fuori.mkdir(exist_ok=True)
for n, t in file.items():
    (fuori / n).write_text(t)
print({n: len(t) for n, t in file.items()}, "voci", {k: len(v) for k, v in lingue.items()}, "modelli", len(modelli))
