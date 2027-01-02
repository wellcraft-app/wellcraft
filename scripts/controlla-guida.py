#!/usr/bin/env python3
"""La guida iniziale e le impostazioni: ogni impostazione scritta nel codice sta in un passo della guida, o fra le escluse con il motivo.

    python3 scripts/controlla-guida.py            controlla i sorgenti
    python3 scripts/controlla-guida.py --elenco   stampa anche dove è scritta ogni chiave

L'elenco è in apple/App/GuideMap.swift e HealthGuide.swift. Se cade: aggiungi la voce al suo passo (e la riga in GuideSteps.swift), oppure
una riga «// fuori: chiave — motivo». Una chiave scritta con una variabile va dichiarata qui sotto, in VARIABILI, dicendo quali chiavi sono.
"""
import re, sys
from fnmatch import fnmatchcase
from pathlib import Path
R = Path(__file__).resolve().parent.parent
MAPPA = ["GuideMap.swift", "HealthGuide.swift"]

# (file, espressione) -> chiavi che può valere. Una lista vuota: non è un'impostazione, e il commento dice che cos'è.
VARIABILI = {
    ("*", "NutOnline.enabledKey"): ["privacy.food_online"], ("NutritionOnline.swift", "enabledKey"): ["privacy.food_online"], ("NutritionOnline.swift", "toldKey"): ["privacy.food_online_told"],
    ("DeskTimer.swift", "String(d.id.dropFirst(4))"): [], ("PlanGuide.swift", "*"): [], ("WeekPlan.swift", "*"): [],   # chiavi di conflitti e di sequenze, non impostazioni
    ("SyncKit.swift", "*"): ["sync.*"], ("AssistantModels.swift", "learnedKey"): ["assistant.claude.alias"], ("AssistantModels.swift", "k"): ["assistant.effort.*"],
    ("TimeForYou.swift", "Self.key"): ["mind.time_goal"], ("*", "TimeSpan.key"): ["mind.time.span"],
    ("MacPermits.swift", "Self.key(area"): ["mcp.allow.*"], ("MacPalette.swift", "TrainAreas.key(*"): ["training.area.*"],
    ("TrainAreas.swift", "*"): ["training.area.*", "training.sport.*"],
    ("MoreSettingsScreens.swift", "key"): ["profile.name"],      # altezza e anno passano da nutrition.profile.set
    ("MoreServices.swift", "key"): [], ("MacMore.swift", "key"): [],   # setPref, setting, put: le chiavi si leggono da chi li chiama
    ("MoreDataCopy.swift", "key"): ["copy.wipe"], ("MoreDataCopy.swift", "r"): [],   # la chiave di collegamento, non un'impostazione
    ("MoreDataCopy.swift", "Self.wipeKey"): ["copy.wipe"],
    ("TrainingFocusPhone.swift", "Self.seenKey"): ["seduta.concentrata.kg.letto"],
    ("MacWorkout.swift", "key"): [],   # il campo di una serie non salvata, non un'impostazione
    ("MacPrograms.swift", "key"): [], ("MacPrograms.swift", "Self.deskList"): [],   # bozze delle schede e il loro elenco (training_state)
    ("TrainingARuntime.swift", "key"): [], ("TrainingStretch.swift", "key"): [],   # training_state: sotto, da TASettings
    ("MedicineAlerts.swift", "waiting"): [],                     # tocchi su «Preso» in attesa di essere segnati, non un'impostazione
    ("MacLabs.swift", "s.id"): [],                               # nome di un esame, non di un'impostazione
    ("*", "LabRead.key"): ["labs.read.trial"], ("OnboardingFlow.swift", "*"): ["wc.onboarding.*"], ("MacWelcome.swift", "Self.key"): ["desk.welcome.done"],
    ("GuideFlow.swift", "Self.*"): ["guide.*"], ("GuideFlow.swift", "k"): ["guide.*"], ("GuideFlow.swift", "now"): ["wc.onboarding.*"], ("GuideFlow.swift", "old"): ["wc.onboarding.*"],
    ("HealthConsents.swift", "*"): ["health.consent.drafts"], ("Terms.swift", "Self.key"): ["desk.terms.accepted"], ("Terms.swift", "Self.seen"): ["desk.benvenuto.visto"],
    ("DeskBoard.swift", "key*"): ["desk.board.*"], ("PhoneBoard.swift", "key*"): ["desk.board.*"], ("DeskNote.swift", "key"): ["desk.note"],
    ("DocQueue.swift", "key(a*"): ["docs.folder.*"], ("MacSignals.swift", "key"): ["desk.sidebar.collapsed"], ("LaunchSplash.swift", "key"): ["wc.splash.seen.3"],
    ("Meditation.swift", "key"): ["meditation.*"],
    ("*", "AssistantStore.unsaved"): ["assistant.unsaved"], ("AssistantSession.swift", "unsaved"): ["assistant.unsaved"],
    ("L10n.swift", "*"): [],                                     # traduzioni; la lingua è AppleLanguages, scritta per intero
    ("MacArchiveCopy.swift", "*"): [],                           # segno di una copia già fatta
    ("TrainingLibrary.swift", "key"): [],                        # impronta del catalogo già caricato
    ("AssistantSession.swift", ".*"): [], ("DeskGrid.swift", ".*"): [], ("AssistantCodex.swift", "id"): [],   # campi di un archivio JSON, non UserDefaults
    ("FigureStore.swift", "*"): [], ("MoreSettingsScreens.swift", "field"): [],
}
# Parole che somigliano a una chiave e non lo sono.
NON_CHIAVI = {"nut.sette", "train.settimana", "settings.set", "settings.set_many", "privacy.set", "training.state.set", "settings.reminders.save", "path", "alpha", "x", "y", "id",
              "areas.*",                    # solo letta, per l'area aperta: le aree si scrivono una per una
              "nutrition.dashboard.get"}    # un comando di lettura
# Scritte dal nucleo o con set_many, che i sorgenti Swift nominano solo dentro un elenco.
GRUPPI = [("mac/App/MacPermits.swift", '"mcp.allow.', "mcp.allow.*"), ("apple/App/MoreSettingsScreens.swift", '"reminders.quiet_from"', "reminders.quiet_from"), ("apple/App/MoreSettingsScreens.swift", '"reminders.quiet_to"', "reminders.quiet_to"),
          ("apple/App/SleepProposal.swift", '"sleep.proposal"', "sleep.proposal"), ("mac/App/DeskShared.swift", '"desk.shared"', "desk.shared"), ("mac/App/DeskBoard.swift", '"desk.board.', "desk.board.*")]


def senza_commenti(t):
    return "\n".join("" if r.lstrip().startswith("//") else r for r in t.splitlines())


def raccogli(sorgenti, settings_rs, privacy_rs, runtime):
    """Le chiavi scritte nel codice, con il file. Una parte variabile diventa «*»."""
    trovate, errori, usate = {}, [], set()

    def metti(k, f):
        k = re.sub(r"\\\(.*?(?:\)|$)", "*", k)
        k = re.sub(r"\*[^.]*$", "*", k) if "*" in k else k
        if k not in NON_CHIAVI:
            trovate.setdefault(k, set()).add(f)

    def variabile(e, f):
        e = e.strip()
        chi = [v for v in VARIABILI if fnmatchcase(f, v[0]) and (v[1] == e or fnmatchcase(e, v[1]))]
        if not chi:
            errori.append(f"{f}: una chiave scritta con «{e}»: dichiarala in VARIABILI, in scripts/controlla-guida.py")
        for v in chi[:1]:
            usate.add(v)
            for k in VARIABILI[v]:
                metti(k, f)

    for f, t in sorgenti:
        t = senza_commenti(t)
        for m in re.finditer(r'\bkey:\s*"([a-z]\w*\.[\w.]+)"', t): metti(m[1], f)
        for m in re.finditer(r'(?:\.flag|\.setPref|\.put|\.setting|\.macBool)\(\s*"([^"]+)"|\b(?:picker|toggle|text|field)\([^)\n]*?"([a-z]\w*\.[\w.]+)"', t):
            k = m[1] or m[2]
            if "." in k: metti(k, f)
        for m in re.finditer(r'(?<!training\.state\.get", \[)"key":\s*"([^"]+)"', t): metti(m[1], f)
        for m in re.finditer(r'"key":\s*([A-Za-z.][\w.]*(?:\([^,\]]*)?)', t): variabile(m[1], f)
        for m in re.finditer(r'(?:\.flag|\.setPref|\.put|\.setting|\.macBool)\(\s*([A-Za-z.][\w.]*(?:\([^,)]*)?)\s*[,)]', t):
            if ":" not in m[0]: variabile(m[1], f)
        for m in re.finditer(r'@AppStorage\(\s*(?:"([^"]+)"|([^,)]+))', t): metti(m[1], f) if m[1] else variabile(m[2], f)
        if "UserDefaults" in t or "forKey" in t:
            for m in re.finditer(r'forKey:\s*(?:"((?:[^"\\]|\\\([^"]*?\)|\\.)+)"|([A-Za-z.][\w.]*(?:\([^,)]*)?))', t): metti(m[1], f) if m[1] else variabile(m[2], f)
        for m in re.finditer(r'"((?:[a-z_]+\.)+(?:set|set_\w+|activate))"', t): metti(m[1], f)
    for nome, segno, k in GRUPPI:
        if any(nome.endswith("/" + f) and segno in t for f, t in sorgenti): metti(k, nome.split("/")[-1])
        else: errori.append(f"{nome}: non trovo più {segno}: aggiorna GRUPPI")
    # Dal nucleo: ciò che accetta un valore fisso, i consensi, e la seduta.
    for nome in ("ENUMS", "BOOLS"):
        blocco = re.search(rf"const {nome}:.*?=\s*&\[(.*?)\n\];", settings_rs, re.S)
        for k in re.findall(r'\(\s*"([a-z.]+\.[a-z_]+)"' if nome == "ENUMS" else r'"([a-z]+\.[a-z_.]+)"', blocco[1]): metti(k, "settings.rs")
    for k in re.findall(r'^    \("([a-z_]+)",', privacy_rs[:privacy_rs.index("];")], re.M): metti("consenso." + k, "privacy.rs")
    blocco = re.search(r"func save\(_ core: CoreStore\).*?core\.taSave\(\"settings\", \[(.*?)\]\)", runtime, re.S)
    for k in re.findall(r'"(\w+)":', blocco[1]): metti("seduta." + k, "TrainingARuntime.swift")
    return trovate, errori, set(VARIABILI) - usate


def leggi_mappa(testi):
    voci, fuori, errori = {}, {}, []
    for t in testi:
        for r in t.splitlines():
            if m := re.match(r'\s*GuideItem\("([^"]+)", \.(\w+), \.(shown|more)(.*)\),$', r):
                if m[1] in voci: errori.append(f"«{m[1]}» è due volte nella guida")
                voci[m[1]] = m[4]
            elif re.match(r'\s*GuideItem\("', r): errori.append(f"riga che non so leggere: {r.strip()}")
            elif m := re.match(r"\s*// fuori: (\S+)(?:\s+—\s*(.*))?$", r):
                if not (m[2] or "").strip(): errori.append(f"«{m[1]}» è esclusa senza un motivo")
                if m[1] in fuori: errori.append(f"«{m[1]}» è esclusa due volte")
                fuori[m[1]] = m[2]
    return voci, fuori, errori


def confronta(trovate, voci, fuori):
    errori, viste = [], set()
    for k, dove in sorted(trovate.items()):
        chi = {v for v in [*voci, *fuori] if v == k or fnmatchcase(k, v)}
        # Vince la voce scritta per intero: «desk.shared» non è «desk.shared.*».
        chi = {v for v in chi if v == k} or chi
        viste |= chi
        if not chi: errori.append(f"«{k}» ({', '.join(sorted(dove))}) non è né nella guida né fra le escluse")
        elif chi & voci.keys() and chi & fuori.keys(): errori.append(f"«{k}» è sia nella guida sia fra le escluse")
    for v in [*voci, *fuori]:
        if v not in viste and not v.startswith(("apri.", "sistema.")): errori.append(f"«{v}» è nell'elenco ma nel codice non c'è più")
    for v, resto in voci.items():
        if v.startswith(("consenso.", "mcp.", "privacy.")) and "delicate: true" not in resto: errori.append(f"«{v}» è un consenso o un permesso: va segnato «delicate: true»")
        if v.startswith(("consenso.", "mcp.", "privacy.")) and "travels: false" not in resto: errori.append(f"«{v}» vale solo dove è dato: va segnato «travels: false»")
    return errori


sorgenti = [(f.name, f.read_text(encoding="utf-8")) for d in ("apple/App", "mac/App") for f in sorted((R / d).glob("*.swift")) if "Check" not in f.name and f.name not in MAPPA]
rs = lambda n: (R / "core/src" / n).read_text(encoding="utf-8")
runtime = (R / "apple/App/TrainingARuntime.swift").read_text(encoding="utf-8")
trovate, errori, vecchie = raccogli(sorgenti, rs("settings.rs"), rs("privacy.rs"), runtime)
voci, fuori, e = leggi_mappa([(R / "apple/App" / n).read_text(encoding="utf-8") for n in MAPPA])
errori += e + [f"VARIABILI: {v} non serve più, va tolta" for v in vecchie] + confronta(trovate, voci, fuori)

# Una riga chiesta con una chiave che non c'è sparirebbe in silenzio.
for n in ("GuideSteps.swift", "HealthGuide.swift"):
    for k in re.findall(r'\bshows\("([^"]+)"\)', (R / "apple/App" / n).read_text(encoding="utf-8")):
        if k not in voci: errori.append(f"{n}: shows(\"{k}\") non è una voce della guida")

# La prova della prova: un'impostazione nuova, in ognuno dei modi in cui si scrive, deve far cadere il controllo.
for finta in ('core.setPref("prova.finta", "true")', 'core.perform("settings.set", ["key": "prova.finta", "value": "1"])', '@AppStorage("prova.finta") var x = 1', 'UserDefaults.standard.set(1, forKey: "prova.finta")', 'core.put("prova.finta", "1")', 'core.perform("prova.finta.set")'):
    n, _, _ = raccogli(sorgenti + [("Finto.swift", finta)], rs("settings.rs"), rs("privacy.rs"), runtime)
    if not any("prova.finta" in x for x in confronta(n, voci, fuori)): errori.append(f"il controllo non vede un'impostazione nuova scritta così: {finta}")
_, n, _ = raccogli(sorgenti + [("Finto.swift", "core.setPref(chiaveNuova, v)")], rs("settings.rs"), rs("privacy.rs"), runtime)
if not any("chiaveNuova" in x for x in n): errori.append("il controllo non vede una chiave scritta con una variabile nuova")
n, _, _ = raccogli(sorgenti, rs("settings.rs").replace("const BOOLS: &[&str] = &[", 'const BOOLS: &[&str] = &["prova.finta",'), rs("privacy.rs"), runtime)
if not any("prova.finta" in x for x in confronta(n, voci, fuori)): errori.append("il controllo non vede un'impostazione nuova del nucleo")

if "--elenco" in sys.argv:
    for k in sorted(trovate): print(k, "|", ", ".join(sorted(trovate[k])))
for x in errori: print("ERRORE", x)
print(f"Guida iniziale: {len(voci)} voci nei passi, {len(fuori)} escluse con motivo, {len(trovate)} chiavi nel codice: {'NO' if errori else 'OK'}")
sys.exit(1 if errori else 0)
