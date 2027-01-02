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


def valore(chiave, v):
    """Il testo di una lingua: una frase, oppure { "one": …, "other": … } quando un numero solo cambia tutta la frase."""
    if "stringUnit" in v:
        testo = v["stringUnit"]["value"]
        return componi(chiave, testo, v["substitutions"]) if "substitutions" in v else testo
    if set(v.get("variations", {})) != {"plural"}:
        sys.exit(f"Catalogo: «{chiave}» ha una forma che non so leggere: {', '.join(v.get('variations', v))}")
    return {k: x["stringUnit"]["value"] for k, x in v["variations"]["plural"].items()}


def componi(chiave, testo, parti):
    """«%#@n1@ in %#@n2@.» con le parole di ogni numero → «%lld [alimenti|alimento] in %lld [giorni|giorno].», i segni che legge `f` in ui/lingua.js."""
    def sbaglia(perche):
        sys.exit(f"Catalogo: «{chiave}»: {perche}")

    def una(m):
        p = parti.get(m[1]) or sbaglia(f"manca la parte «{m[1]}»")
        if set(p["variations"]) != {"plural"}:
            sbaglia(f"«{m[1]}» non è un plurale")
        forme = {k: x["stringUnit"]["value"] for k, x in p["variations"]["plural"].items()}
        tanti, uno = forme["other"], forme.get("one", forme["other"])
        if set(forme) - {"one", "other", "many"} or forme.get("many", tanti) != tanti:
            sbaglia(f"«{m[1]}» ha più di due forme")
        if tanti.count("%arg") != 1 or uno.count("%arg") != 1:
            sbaglia(f"«{m[1]}» non dice il suo numero una volta sola")
        (pt, dt), (pu, du) = tanti.split("%arg"), uno.split("%arg")
        # `f` dà alla parola il numero che la precede; prima del numero può stare solo la parola che apre la frase.
        if pt != pu and (p["argNum"] != 1 or "%" in testo[: m.start()]):
            sbaglia(f"«{m[1]}» cambia una parola prima del suo numero, e non è il primo della frase")
        return scelta(pt, pu) + f"%{p['argNum']}${p['formatSpecifier']}" + scelta(dt, du)

    usate = re.findall(r"%#@(\w+)@", testo)
    if sorted(usate) != sorted(parti):
        sbaglia("le parti dette e quelle usate non sono le stesse")
    testo = re.sub(r"%#@(\w+)@", una, testo)
    # I posti in ordine non si scrivono, come nelle altre voci.
    posti = re.findall(r"%(\d+)\$", testo)
    return re.sub(r"%\d+\$", "%", testo) if posti == [str(i + 1) for i in range(len(posti))] else testo


def scelta(tanti, uno):
    if tanti == uno:
        return tanti
    a = " " if tanti[:1] == uno[:1] == " " else ""
    b = " " if tanti[-1:] == uno[-1:] == " " else ""
    return f"{a}[{tanti.strip(' ')}|{uno.strip(' ')}]{b}"


def controlla(chiave, v, dove):
    """Un segno che `f` non conosce arriverebbe alla persona com'è: meglio fermarsi qui."""
    for x in v.values() if isinstance(v, dict) else [v]:
        if re.search(r"%#|%arg|@n\d+@", x):
            sys.exit(f"Segno non tradotto ({dove}): «{chiave}» → «{x}»")


def modulo(d):
    # Una voce per riga: le differenze restano leggibili.
    righe = ",\n".join(f"{json.dumps(k, ensure_ascii=False)}:{json.dumps(v, ensure_ascii=False)}" for k, v in sorted(d.items()))
    return "// Generato da windows/strumenti/lingue.py: non modificare a mano.\nexport default {\n" + righe + "\n};\n"


voci = json.loads((app / "Localizable.xcstrings").read_text())["strings"]
lingue = {"it": {}, "en": {}}
for chiave, v in voci.items():
    for codice, x in v.get("localizations", {}).items():
        if codice in lingue:
            testo = valore(chiave, x)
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
    # Errori delle righe di un file importato con un numero o un nome: le stesse frasi di Mac e iPhone.
    "Manca l’unità del carico: «%@»": "Load unit missing: “%@”",
    "Manca nel ciclo %@": "Missing in cycle %@",
    "Ciclo %@: ripetizioni o RIR non leggibili": "Cycle %@: reps or RIR not readable",
    "Manca il ciclo %@": "Cycle %@ is missing",
    "%@ non valide": "%@ not valid",
    "Serie per serie": "Set by set",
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
    # La sigla del riscaldamento: sul Mac è «R» anche in inglese.
    "R": ("R", "W"),
    # «Annulla» ha due sensi: chiudere senza salvare resta «Cancel», rimettere com'era è «Undo». Stessi nomi sul Mac (2/1/2027).
    "undo.action": ("Annulla", "Undo"),
    "undo.done": ("Annullato", "Undone"),
    # Nel catalogo del Mac dal ramo delle correzioni: qui finché i rami non si uniscono.
    "Gli orari di questa notte non tornano con la durata nuova: se salvi, restano solo le ore.": ("Gli orari di questa notte non tornano con la durata nuova: se salvi, restano solo le ore.", "This night’s times don’t match the new duration: if you save, only the hours are kept."),
    # Registrare un pasto del piano: stessi testi sul Mac (2/1/2027).
    "Registrare fra i pasti?": ("Registrare fra i pasti?", "Log to your meals?"),
    "Registrando il piano, queste voci previste escono dai pasti: %@.": ("Registrando il piano, queste voci previste escono dai pasti: %@.", "Logging the plan removes these planned items from your meals: %@."),
    "Registra e togli": ("Registra e togli", "Log and remove"),
    "Non registrati, perché non sono in catalogo: %@.": ("Non registrati, perché non sono in catalogo: %@.", "Not logged, because they aren’t in the catalog: %@."),
    # Manca nel catalogo del Mac; «reps/side», accanto, c'è.
    "kg/lato": ("kg/lato", "kg/side"),
    "Non riesco a leggere i documenti in arrivo. Riprova.": ("Non riesco a leggere i documenti in arrivo. Riprova.", "I can’t read the incoming documents. Try again."),
    "Questo documento non è più fra quelli da controllare.": ("Questo documento non è più fra quelli da controllare.", "This document is no longer waiting to be checked."),
    "Questo documento è cambiato in un’altra finestra: guardalo e conferma di nuovo.": ("Questo documento è cambiato in un’altra finestra: guardalo e conferma di nuovo.", "This document changed in another window: look at it and confirm again."),
    "Questa seduta è cambiata altrove: la proposta non vale più.": ("Questa seduta è cambiata altrove: la proposta non vale più.", "This session changed elsewhere, so the suggestion no longer applies."),
    # Vista concentrata: le stesse voci di `5dbbdd5e`, finché il catalogo di questo ramo non le ha.
    "Esercizio precedente": ("Esercizio precedente", "Previous exercise"),
    "Esercizio successivo": ("Esercizio successivo", "Next exercise"),
    "Torna all’esercizio in corso": ("Torna all’esercizio in corso", "Back to the current exercise"),
    # Le risposte del nucleo nelle importazioni (`eb87df7b`).
    "Nel frattempo c'è stata un'altra importazione. Non ho toccato nulla.": ("Nel frattempo c'è stata un'altra importazione. Non ho toccato nulla.", "Another import happened in the meantime. Nothing was changed."),
    **{k: (k, v) for k, v in {"Serie non valide": "Invalid sets", "Ripetizioni non valide": "Invalid reps", "RIR non valido": "Invalid RIR", "Carico non valido": "Invalid load", "Recupero non valido": "Invalid rest"}.items()},
    "I dati di prova non ci sono più: non è stato cancellato nulla.": ("I dati di prova non ci sono più: non è stato cancellato nulla.", "The sample data is no longer here: nothing was deleted."),
    "Più valori che colonne: un numero con la virgola va tra virgolette": ("Più valori che colonne: un numero con la virgola va tra virgolette", "More values than columns: a number with a comma needs quotation marks"),
    "Attività senza serie: da qui si importano solo i pesi": ("Attività senza serie: da qui si importano solo i pesi", "Activity without sets: only strength workouts are imported from here"),
    "Per modificare un programma che c’è già serve «expected»: è la «revision» dell’anteprima. Mostra l’anteprima, poi salva.": ("Per modificare un programma che c’è già serve «expected»: è la «revision» dell’anteprima. Mostra l’anteprima, poi salva.", "Changing a plan that already exists needs “expected”: it’s the “revision” from the preview. Show the preview, then save."),
    "Questa scheda è cambiata altrove dopo che l’hai aperta: non è stato salvato nulla. Chiudi e riaprila per vedere com’è ora.": ("Questa scheda è cambiata altrove dopo che l’hai aperta: non è stato salvato nulla. Chiudi e riaprila per vedere com’è ora.", "This program changed elsewhere after you opened it: nothing was saved. Close it and open it again to see it as it is now."),
    "Questa programmazione è cambiata altrove dopo che l’hai aperta: non è stato salvato nulla. Chiudi e riaprila per vedere com’è ora.": ("Questa programmazione è cambiata altrove dopo che l’hai aperta: non è stato salvato nulla. Chiudi e riaprila per vedere com’è ora.", "This plan changed elsewhere after you opened it: nothing was saved. Close it and open it again to see it as it is now."),
    "La bozza di questa scheda è cambiata in un’altra finestra: le modifiche fatte qui non sono al sicuro finché non salvi.": ("La bozza di questa scheda è cambiata in un’altra finestra: le modifiche fatte qui non sono al sicuro finché non salvi.", "This program’s draft changed in another window: the changes made here aren’t safe until you save."),
    "Ora, %@": ("Ora, %@", "Time, %@"),
    # La fila della chat, la chiusura della finestra e l'annullo dei documenti (revisione del 1/1/2027).
    "Il messaggio non è partito: %@ non è attivo in WellCraft. Scegli un altro modello qui sotto.": ("Il messaggio non è partito: %@ non è attivo in WellCraft. Scegli un altro modello qui sotto.", "The message wasn’t sent: %@ isn’t active in WellCraft. Choose another model below."),
    "Non riesco a salvare la conversazione su questo PC: forse il disco è pieno. Riprovo da sola. Se chiudi WellCraft adesso, gli ultimi messaggi si perdono.": ("Non riesco a salvare la conversazione su questo PC: forse il disco è pieno. Riprovo da sola. Se chiudi WellCraft adesso, gli ultimi messaggi si perdono.", "This conversation can’t be saved on this PC: the disk may be full. WellCraft keeps trying. If you close it now, the latest messages will be lost."),
    "Nella chat c’è un testo o un allegato non inviato.": ("Nella chat c’è un testo o un allegato non inviato.", "The chat has text or an attachment that hasn’t been sent."),
    "Non inviato": ("Non inviato", "Not sent"),
    "In un documento importato c’è una correzione che non si può salvare.": ("In un documento importato c’è una correzione che non si può salvare.", "An imported document has an edit that can’t be saved."),
    "Questa scheda potrebbe essere cambiata altrove.": ("Questa scheda potrebbe essere cambiata altrove.", "This program may have been changed elsewhere."),
    "Questa scheda potrebbe essere cambiata altrove. Se salvi, vale la tua versione.": ("Questa scheda potrebbe essere cambiata altrove. Se salvi, vale la tua versione.", "This program may have been changed elsewhere. If you save, your version is kept."),
    "Nella chat ci sono messaggi in fila, non ancora partiti.": ("Nella chat ci sono messaggi in fila, non ancora partiti.", "The chat has queued messages that haven’t been sent yet."),
    "Questa distanza è cambiata altrove: è rimasta com’è ora.": ("Questa distanza è cambiata altrove: è rimasta com’è ora.", "This distance was changed elsewhere: it stays as it is now."),
    "Questa scheda è cambiata altrove.": ("Questa scheda è cambiata altrove.", "This program was changed elsewhere."),
    "Puoi tenere la tua versione, che sostituisce l’altra, oppure aprire quella salvata e perdere le modifiche fatte qui.": ("Puoi tenere la tua versione, che sostituisce l’altra, oppure aprire quella salvata e perdere le modifiche fatte qui.", "You can keep your version, which replaces the other one, or open the saved one and lose the changes you made here."),
    "Salva la mia versione": ("Salva la mia versione", "Save my version"),
    "Apri quella salvata": ("Apri quella salvata", "Open the saved one"),
    "Cambiare lingua senza salvare?": ("Cambiare lingua senza salvare?", "Change language without saving?"),
    "Ciò che hai appena scritto non è ancora salvato. Se cambi lingua adesso, si perde.": ("Ciò che hai appena scritto non è ancora salvato. Se cambi lingua adesso, si perde.", "What you just wrote isn’t saved yet. If you change language now, it will be lost."),
    "Cambia senza salvare": ("Cambia senza salvare", "Change without saving"),
    "C’è un check-in non ancora salvato.": ("C’è un check-in non ancora salvato.", "There’s a check-in that isn’t saved yet."),
    "Nel frattempo questa notte è cambiata, e i suoi orari non tornano con la durata nuova. Controlla, poi salva di nuovo.": ("Nel frattempo questa notte è cambiata, e i suoi orari non tornano con la durata nuova. Controlla, poi salva di nuovo.", "This night changed in the meantime, and its times don’t match the new duration. Check it, then save again."),
    "Queste ore vengono da Salute: qui non si possono togliere.": ("Queste ore vengono da Salute: qui non si possono togliere.", "These hours come from Health: you can’t remove them here."),
    "Se salvi, questa notte si toglie dal Diario, orari compresi.": ("Se salvi, questa notte si toglie dal Diario, orari compresi.", "If you save, this night is removed from the Journal, times included."),
    "Intanto in credenza la quantità è cambiata: resta quella nuova.": ("Intanto in credenza la quantità è cambiata: resta quella nuova.", "The quantity in the pantry has changed in the meantime: the new one stays."),
    "Nel frattempo questa notte è cambiata. Controlla quella nuova, poi salva di nuovo.": ("Nel frattempo questa notte è cambiata. Controlla quella nuova, poi salva di nuovo.", "This night has changed in the meantime. Check the new one, then save again."),
    "Intanto qui è stato scritto altro: resta quello.": ("Intanto qui è stato scritto altro: resta quello.", "Something else was written here in the meantime: that stays."),
    "Intanto per questa notte sono state scritte altre ore: restano quelle.": ("Intanto per questa notte sono state scritte altre ore: restano quelle.", "Other hours were entered for this night in the meantime: those stay."),
    "Intanto per questo giorno è stato scritto un altro check-in: resta quello.": ("Intanto per questo giorno è stato scritto un altro check-in: resta quello.", "Another check-in was entered for this day in the meantime: that one stays."),
    "Il check-in è aggiornato, le ore di sonno no: %@": ("Il check-in è aggiornato, le ore di sonno no: %@", "The check-in is updated, the hours of sleep are not: %@"),
    "senza risposta": ("senza risposta", "no answer"),
    "Togliere tutte le copie di «%@»?": ("Togliere tutte le copie di «%@»?", "Remove every copy of “%@”?"),
    "Questo esercizio è più volte nella seduta: si tolgono tutte le copie, con le serie già segnate.": ("Questo esercizio è più volte nella seduta: si tolgono tutte le copie, con le serie già segnate.", "This exercise appears more than once in the workout: every copy is removed, along with the sets you’ve already logged."),
    "Sostituire tutte le copie di «%@»?": ("Sostituire tutte le copie di «%@»?", "Replace every copy of “%@”?"),
    "Questo esercizio è più volte nella seduta: cambiano tutte le copie, nelle serie ancora da fare.": ("Questo esercizio è più volte nella seduta: cambiano tutte le copie, nelle serie ancora da fare.", "This exercise appears more than once in the workout: every copy changes, in the sets still to do."),
    "Togli tutte": ("Togli tutte", "Remove all"),
    "Gli avvisi delle scadenze sono spenti in Impostazioni: questo resta salvato ma non suona.": ("Gli avvisi delle scadenze sono spenti in Impostazioni: questo resta salvato ma non suona.", "Deadline alerts are off in Settings: this one stays saved but won’t ring."),
    "Non partita: %@ non è attivo in WellCraft": ("Non partita: %@ non è attivo in WellCraft", "Not sent: %@ is not active in WellCraft"),
    "Non partita: adesso è chiuso %@": ("Non partita: adesso è chiuso %@", "Not sent: %@ is now closed"),
    "Preparo l’allegato: potrai inviare appena è pronto.": ("Preparo l’allegato: potrai inviare appena è pronto.", "Preparing the attachment: you can send as soon as it’s ready."),
    "Nel frattempo questo check-in è cambiato, e non è stato eliminato. Controlla quello nuovo, poi eliminalo di nuovo.": ("Nel frattempo questo check-in è cambiato, e non è stato eliminato. Controlla quello nuovo, poi eliminalo di nuovo.", "This check-in has changed in the meantime and was not deleted. Check the new one, then delete it again."),
    "Nel frattempo questa notte è cambiata, e non è stata tolta. Controlla quella nuova, poi toglila di nuovo.": ("Nel frattempo questa notte è cambiata, e non è stata tolta. Controlla quella nuova, poi toglila di nuovo.", "This night has changed in the meantime and was not removed. Check the new one, then remove it again."),
    "Chiudere senza salvare?": ("Chiudere senza salvare?", "Close without saving?"),
    "Ciò che hai appena scritto non è ancora salvato. Se chiudi adesso, si perde.": ("Ciò che hai appena scritto non è ancora salvato. Se chiudi adesso, si perde.", "What you just wrote isn’t saved yet. If you close now, it will be lost."),
    "Non riesco a leggere i documenti in arrivo: la correzione non è salvata. Riprova.": ("Non riesco a leggere i documenti in arrivo: la correzione non è salvata. Riprova.", "The incoming documents can’t be read: your correction isn’t saved. Try again."),
    "Non riesco a leggere i documenti in arrivo: non ho tolto niente. Riprova.": ("Non riesco a leggere i documenti in arrivo: non ho tolto niente. Riprova.", "The incoming documents can’t be read: nothing was removed. Try again."),
    "Scegli qualcosa, oppure salta questo passo.": ("Scegli qualcosa, oppure salta questo passo.", "Choose something, or skip this step."),
    **{k: (k, v) for k, v in MOTIVI.items()},
    "compresse, gocce, mg…": ("compresse, gocce, mg…", "tablets, drops, mg…"),
    "«%@» può voler dire migliaia o decimali. Scrivi %@ oppure %@.": ("«%@» può voler dire migliaia o decimali. Scrivi %@ oppure %@.", "“%@” could mean thousands or decimals. Write %@ or %@."),
    "La scheda è salvata, ma non riesco a rileggerla.": ("La scheda è salvata, ma non riesco a rileggerla.", "The program is saved, but it can’t be read back."),
    "Un numero segnato è fuori dai limiti o non è intero: correggilo e salva.": ("Un numero segnato è fuori dai limiti o non è intero: correggilo e salva.", "A marked number is out of range or not whole: correct it, then save."),
    "Con le tue ore di silenzio questo avviso non può suonare.": ("Con le tue ore di silenzio questo avviso non può suonare.", "With your quiet hours, this reminder can’t sound."),
    "L’ora di questo avviso è già passata: non suonerà.": ("L’ora di questo avviso è già passata: non suonerà.", "This reminder’s time has already passed, so it won’t sound."),
    "Il file è cambiato dopo l’anteprima: non è stato importato nulla. Sceglilo di nuovo.": ("Il file è cambiato dopo l’anteprima: non è stato importato nulla. Sceglilo di nuovo.", "The file changed after the preview: nothing was imported. Choose it again."),
    "CSV o JSON.": ("CSV o JSON.", "CSV or JSON."),   # la Desk non legge i file Excel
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
    "Dati importati. Non ho trovato %lld tra foto e documenti: %@": ("Dati importati. Non ho trovato %lld tra foto e documenti: %@", "Data imported. I couldn’t find %lld photos or documents: %@"),
    "Il file è salvato, ma non è stato scritto nel Registro delle uscite.": ("Il file è salvato, ma non è stato scritto nel Registro delle uscite.", "The file is saved, but it wasn’t written to the log of exports."),
    "Recupero finito, tocca a te": ("Recupero finito, tocca a te", "Rest is over, you’re up"),
    "Sono salvate in una cartella del PC, non cifrate: chi usa il tuo account di Windows può leggerle.": ("Sono salvate in una cartella del PC, non cifrate: chi usa il tuo account di Windows può leggerle.", "They’re saved in a folder on this PC, unencrypted: anyone using your Windows account can read them."),
    "Le pagine dell’app sono mostrate da WebView2, un componente di Microsoft. Windows può inviare a Microsoft dati di diagnosi su questo componente, secondo le tue impostazioni in Privacy e sicurezza › Diagnostica e feedback.": ("Le pagine dell’app sono mostrate da WebView2, un componente di Microsoft. Windows può inviare a Microsoft dati di diagnosi su questo componente, secondo le tue impostazioni in Privacy e sicurezza › Diagnostica e feedback.", "The app’s pages are shown by WebView2, a Microsoft component. Windows may send Microsoft diagnostic data about this component, depending on your settings in Privacy & security › Diagnostics & feedback."),
    "Esportato un file: %@": ("Esportato un file: %@", "Exported a file: %@"),
    "Questa voce è cambiata altrove. Se salvi, vale la tua versione.": ("Questa voce è cambiata altrove. Se salvi, vale la tua versione.", "This item changed elsewhere. If you save, your version wins."),
    "Questa voce è stata eliminata altrove. Se salvi, torna come nuova.": ("Questa voce è stata eliminata altrove. Se salvi, torna come nuova.", "This item was deleted elsewhere. If you save, it comes back as a new one."),
    "Non riesco a leggere le foto e i documenti della cartella: non è stato importato nulla.": ("Non riesco a leggere le foto e i documenti della cartella: non è stato importato nulla.", "I can’t read the photos and documents in the folder: nothing was imported."),
    "Non riesco a copiare le foto e i documenti della cartella: non è stato importato nulla. Libera un po’ di spazio e riprova.": ("Non riesco a copiare le foto e i documenti della cartella: non è stato importato nulla. Libera un po’ di spazio e riprova.", "I can’t copy the photos and documents from the folder: nothing was imported. Free up some space and try again."),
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
    "Un numero scritto in una serie non è salvato: lo trovi segnato nel suo campo.": ("Un numero scritto in una serie non è salvato: lo trovi segnato nel suo campo.", "A number you typed in a set isn’t saved: it’s marked in its field."),
    # Dove suonano i promemoria (68c778cd sul Mac).
    "Questi promemoria suonano su questo Mac. Se colleghi un telefono, suonano lì.": ("Questi promemoria suonano su questo PC. Se colleghi un telefono, suonano lì.", "These reminders go off on this PC. If you connect a phone, they go off there instead."),
    "Questi promemoria suonano sul telefono collegato, non su questo Mac.": ("Questi promemoria suonano sul telefono collegato, non su questo PC.", "These reminders go off on your connected phone, not on this PC."),
    "Questi promemoria suonano su ogni computer collegato. Se colleghi un telefono, suonano lì.": ("Questi promemoria suonano su ogni computer collegato. Se colleghi un telefono, suonano lì.", "These reminders go off on every connected computer. If you connect a phone, they go off there instead."),
    "Questo promemoria suona su questo Mac. Se colleghi un telefono, suona lì.": ("Questo promemoria suona su questo PC. Se colleghi un telefono, suona lì.", "This reminder goes off on this PC. If you connect a phone, it goes off there instead."),
    "Questo promemoria suona sul telefono collegato, non su questo Mac.": ("Questo promemoria suona sul telefono collegato, non su questo PC.", "This reminder goes off on your connected phone, not on this PC."),
    "Questo promemoria suona su ogni computer collegato. Se colleghi un telefono, suona lì.": ("Questo promemoria suona su ogni computer collegato. Se colleghi un telefono, suona lì.", "This reminder goes off on every connected computer. If you connect a phone, it goes off there instead."),
    "Gli avvisi di allenamento e pasti arrivano su questo Mac. Se colleghi un telefono, arrivano lì. Quelli del Diario arrivano dove li accendi.": ("Gli avvisi di allenamento e pasti arrivano su questo PC. Se colleghi un telefono, arrivano lì. Quelli del Diario arrivano dove li accendi.", "Training and meal notifications arrive on this PC. If you connect a phone, they arrive there instead. Journal ones arrive where you turn them on."),
    "Gli avvisi di allenamento e pasti arrivano sul telefono collegato, non su questo Mac. Quelli del Diario arrivano dove li accendi.": ("Gli avvisi di allenamento e pasti arrivano sul telefono collegato, non su questo PC. Quelli del Diario arrivano dove li accendi.", "Training and meal notifications arrive on your connected phone, not on this PC. Journal ones arrive where you turn them on."),
    "Gli avvisi di allenamento e pasti arrivano su ogni computer collegato. Se colleghi un telefono, arrivano lì. Quelli del Diario arrivano dove li accendi.": ("Gli avvisi di allenamento e pasti arrivano su ogni computer collegato. Se colleghi un telefono, arrivano lì. Quelli del Diario arrivano dove li accendi.", "Training and meal notifications arrive on every connected computer. If you connect a phone, they arrive there instead. Journal ones arrive where you turn them on."),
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
# I conteggi: quale parola cambia quando il numero che la precede è 1. Nel testo diventa «[plurale|singolare]», e sceglie `f` in ui/lingua.js.
# Sul Mac molti di questi testi hanno solo il plurale («1 foods»): vedi DIFETTI-MAC.md. Italiano, poi inglese; vuoto se la parola non cambia.
SINGOLARI = {
    " · %lld giri": ("giri=giro", "rounds=round"),
    "%@ kcal a porzione · %@ porz.": ("", "servings=serving"),
    "%@ kg × %@ rip.": ("", "reps=rep"),
    "%@ litri": ("litri=litro", "litres=litre"),
    "%@ porzioni": ("porzioni=porzione", "servings=serving"),
    "%@: da %lld a %lld serie": ("", "sets=set"),
    "%lld / %lld serie · %@ kg": ("", "sets=set"),
    "%lld alimenti in %lld giorni.": ("alimenti=alimento giorni=giorno", "foods=food days=day"),
    "%lld alimenti · %@ kcal": ("alimenti=alimento", "foods=food"),
    "%lld attività": ("", "activities=activity"),
    "%lld attività questa settimana": ("", "activities=activity"),
    "%lld blocchi": ("blocchi=blocco", "blocks=block"),
    "%lld di %lld sedute": ("sedute=seduta", "workouts=workout"),
    "%lld di %lld sedute questa settimana": ("sedute=seduta", "workouts=workout"),
    "%lld documenti": ("documenti=documento", "documents=document"),
    "%lld documenti già aggiunti restano fra i documenti: non è certo che siano di questa importazione. Se non ti servono, eliminali da lì.": ("documenti=documento aggiunti=aggiunto restano=resta siano=sia servono=serve eliminali=eliminalo", "documents=document stay=stays they=it them=it them=it"),
    "%lld es. · %lld serie": ("", "sets=set"),
    "%lld esercizi": ("esercizi=esercizio", "exercises=exercise"),
    "%lld esercizi selezionati": ("esercizi=esercizio selezionati=selezionato", "exercises=exercise"),
    "%lld esercizi · %lld serie": ("esercizi=esercizio", "exercises=exercise sets=set"),
    "%lld fatti": ("fatti=fatto", ""),
    "%lld giorni": ("giorni=giorno", "days=day"),
    "%lld giorni negli ultimi 28": ("giorni=giorno", "days=day"),
    "%lld giorni prima": ("giorni=giorno", "days=day"),
    "%lld giorni · %lld di allenamento · %lld serie in tutto": ("giorni=giorno", "days=day sets=set"),
    "%lld giri segnati": ("giri=giro segnati=segnato", "rounds=round"),
    "%lld minuti": ("minuti=minuto", "minutes=minute"),
    "%lld minuti prima": ("minuti=minuto", "minutes=minute"),
    "%lld modifiche da inviare, %@": ("modifiche=modifica", "changes=change"),
    "%lld posizioni": ("posizioni=posizione", "positions=position"),
    "%lld posizioni · %@": ("posizioni=posizione", "positions=position"),
    "%lld righe non valide, saltate:": ("righe=riga valide=valida saltate=saltata", "rows=row"),
    "%lld righe. I dati attuali vengono sostituiti da quelli del file. Una copia dei dati attuali resta accanto all'archivio. Se questo Mac è collegato ad altri dispositivi, la sostituzione arriva anche lì.": ("righe=riga", "rows=row"),
    "%lld rip.": ("", "reps=rep"),
    "%lld ripetizioni": ("ripetizioni=ripetizione", "reps=rep"),
    "%lld ripetizioni con %@": ("ripetizioni=ripetizione", "reps=rep"),
    "%lld risposte di partenza": ("risposte=risposta", "answers=answer"),
    "%lld scelte": ("scelte=scelta", "choices=choice"),
    "%lld secondi": ("secondi=secondo", "seconds=second"),
    "%lld sedute · volume %@ kg": ("sedute=seduta", "workouts=workout"),
    "%lld serie": ("", "sets=set"),
    "%lld serie da fare · %@ rip. · %@": ("", "sets=set reps=rep"),
    "%lld serie valide in %lld sedute (%lld righe).": ("valide=valida sedute=seduta righe=riga", "sets=set workouts=workout rows=row"),
    "%lld serie · %@ a settimana": ("", "sets=set"),
    "%lld settimane": ("settimane=settimana", "weeks=week"),
    "%lld tipi di attrezzi": ("tipi=tipo", "types=type"),
    "%lld valori erano già registrati: non sono stati scritti due volte.": ("valori=valore erano=era registrati=registrato sono=è stati=stato scritti=scritto", "values=value were=was they=it weren't=wasn't"),
    "%lld voci ricevute non si possono ancora mostrare.": ("voci=voce ricevute=ricevuta possono=può", "items=item"),
    "%lld volte": ("volte=volta", "times=time"),
    "Aggiunti %lld alimenti a %@.": ("Aggiunti=Aggiunto alimenti=alimento", "foods=food"),
    "Aggiunto: %@, %lld serie": ("", "sets=set"),
    "Anticipo: %lld giorni": ("giorni=giorno", "days=day"),
    "Circa %lld minuti": ("minuti=minuto", "minutes=minute"),
    "Escono da WellCraft anche %lld documenti già aggiunti.": ("Escono=Esce documenti=documento aggiunti=aggiunto", "documents=document leave=leaves"),
    "Importate %lld serie in %lld sedute.": ("Importate=Importata sedute=seduta", "sets=set workouts=workout"),
    "In uso · %lld tipi di attrezzi": ("tipi=tipo", "types=type"),
    "In corso: %lld serie fatte su %lld": ("fatte=fatta", "sets=set"),
    "La seduta è in corso: %lld serie fatte su %lld": ("fatte=fatta", "sets=set"),
    "Misto, %lld blocchi": ("blocchi=blocco", "blocks=block"),
    "Obiettivo: %@ rip.%@, RIR %@": ("", "reps=rep"),
    "Prossime serie: %@ rip.": ("", "reps=rep"),
    "Questa settimana: %lld attività · %@ kg di volume · %@": ("", "activities=activity"),
    "Registrati %lld alimenti fra i pasti.": ("Registrati=Registrato alimenti=alimento", "foods=food"),
    "Restano %lld minuti e %lld secondi": ("Restano=Resta minuti=minuto secondi=secondo", "minutes=minute seconds=second"),
    "Servono più giorni registrati e più pesate: finora %lld giorni e %lld pesate.": ("giorni=giorno pesate=pesata", "days=day weigh-ins=weigh-in"),
    "Sostituisce il piano di %@ (%lld voci).": ("voci=voce", "items=item"),
    "Troppe richieste a Open Food Facts: riprova fra %lld secondi.": ("secondi=secondo", "seconds=second"),
    "Vale per %lld esercizi. I campi vuoti restano com'erano.": ("esercizi=esercizio", "exercises=exercise"),
    "circa %lld minuti": ("minuti=minuto", "minutes=minute"),
    "ogni %lld mesi": ("mesi=mese", "months=month"),
    "promemoria %lld giorni prima": ("giorni=giorno", "days=day"),
    "promemoria %lld minuti prima": ("minuti=minuto", "minutes=minute"),
    "scaduto da %lld giorni": ("giorni=giorno", "days=day"),
    "serie %@ · %@%lld rip.%@": ("", "reps=rep"),
}


def conta(testo, regole):
    """Mette «[plurale|singolare]» al posto di ogni parola delle regole: prima quella subito dopo un numero, altrimenti la prima che si trova."""
    fatte = []
    for tanti, uno in (r.split("=") for r in regole.split()):
        dove = re.search(r"(?:(?<=%lld )|(?<=%@ ))" + re.escape(tanti) + r"(?!\w)", testo) or re.search(r"(?<!\w)" + re.escape(tanti) + r"(?!\w)", testo)
        if not dove:
            sys.exit(f"Conteggio: «{tanti}» non è in «{testo}»")
        fatte.append(f"[{tanti}|{uno}]")
        testo = testo[: dove.start()] + chr(0xE000 + len(fatte) - 1) + testo[dove.end():]
    return re.sub("[\ue000-\ue0ff]", lambda m: fatte[ord(m[0]) - 0xE000], testo)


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
for chiave, regole in SINGOLARI.items():
    if chiave not in voci and chiave not in A_MANO:
        sys.exit(f"Conteggio: «{chiave}» non è nel catalogo")
    for codice, r in zip(("it", "en"), regole):
        v = finestre[codice].get(chiave, lingue[codice].get(chiave, chiave))
        # Dove il catalogo ha già il suo singolare (`59b3ccc7`) vale quello; restano le parole che lui non cambia, come «rip.» dopo un testo.
        gia = [] if isinstance(v, dict) else re.findall(r"\[([^[\]|]*)\|", v)
        r = "" if isinstance(v, dict) else " ".join(x for x in r.split() if not any(re.search(r"(?<!\w)" + re.escape(x.split("=")[0]) + r"(?!\w)", g) for g in gia))
        if r:
            finestre[codice][chiave] = conta(v, r)
for dove, gruppo in (("catalogo", lingue), ("Windows", finestre)):
    for codice, d in gruppo.items():
        for chiave, v in d.items():
            controlla(chiave, v, f"{dove}, {codice}")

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
