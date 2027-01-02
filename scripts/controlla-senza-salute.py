#!/usr/bin/env python3
"""Versione pubblica per iPhone: i riquadri di Salute non devono esserci nemmeno nel binario, catalogo e ricerca compresi.

    python3 scripts/controlla-senza-salute.py                 controlla i sorgenti
    python3 scripts/controlla-senza-salute.py <WellCraft.app> controlla anche il programma compilato

L'elenco non si scrive a mano: sono i tipi dichiarati nei file e nei pezzi di mac/App dentro «!WC_STORE», gli identificativi dei loro riquadri e
le schermate del telefono in apple/App/Health*.swift. Quelle senza la guardia sono un errore, a meno che servano anche fuori da Salute (AMMESSI).
"""
import importlib.util, re, sys
from pathlib import Path
QUI = Path(__file__).resolve().parent
sys.path.insert(0, str(QUI))
spec = importlib.util.spec_from_file_location("chiavi", QUI / "chiavi-solo-salute.py"); chiavi = importlib.util.module_from_spec(spec); spec.loader.exec_module(chiavi)

TIPO = re.compile(r"\b(?:struct|class|enum|actor|protocol)\s+([A-Z]\w+)")
RIQUADRO = re.compile(r'"(health\.[a-z]+)"')
tipi, riquadri, errori = set(), set(), []
# Tipi dichiarati in un file di Salute ma usati anche dalle altre aree: si elencano qui uno per uno, con il motivo.
AMMESSI = {
    "HealthFiles": "elimina i file dei documenti dal cestino comune", "HealthSharing": "il foglio Condividi di tutte le aree",
}
# Pezzi d'interfaccia (schede, pulsanti, righe) che il Diario usa ancora: nessun testo né dato di Salute.
PEZZI = "HealthUI.swift"
for f in sorted((QUI.parent / "apple/App").glob("Health*.swift")):
    testo = f.read_text(encoding="utf-8"); liberi = []
    for r, dove in zip(testo.splitlines(), chiavi.zone(testo)):
        # I tipi annidati seguono quello che li contiene.
        t = {t for t in TIPO.findall(r.split("//")[0]) if t not in AMMESSI and not (dove == "tutti" and (f.name == PEZZI or r.startswith(" ")))}
        tipi |= {x for x in t if len(x) > 7}
        if dove == "tutti":
            liberi += sorted(t)
    if liberi:
        errori.append(f"apple/App/{f.name}: {len(liberi)} tipi di Salute senza «!WC_STORE»: {', '.join(liberi[:6])}")
for f in sorted((QUI.parent / "mac/App").glob("*.swift")):
    testo = f.read_text(encoding="utf-8"); z = chiavi.zone(testo)
    for n, (r, dove) in enumerate(zip(testo.splitlines(), z), 1):
        codice = r.split("//")[0]
        if dove == "salute":
            tipi |= {t for t in TIPO.findall(codice) if len(t) > 7}
            riquadri |= set(RIQUADRO.findall(codice))
    for n, (r, dove) in enumerate(zip(testo.splitlines(), z), 1):
        codice = r.split("//")[0]
        # Un file di Salute senza la guardia finirebbe nella versione pubblica senza che nessuno se ne accorga.
        if dove == "tutti" and (re.search(r"\b(?:struct|class)\s+(?:MacHealth|Health|Labs?)\w*", codice) or re.search(r'(?:DeskWidget|TodayExtra)\("(?:health\.|salute)', codice)):
            errori.append(f"{f.name}:{n}: un riquadro di Salute fuori da «!WC_STORE»: {codice.strip()[:90]}")
# Un tipo annidato («Coordinator») può chiamarsi come uno di un'altra area: il nome da solo non dice di chi è. Si toglie solo se è annidato in
# Salute e dichiarato anche fuori; il tipo che lo contiene resta controllato.
annidati, altrove = set(), set()
for f in [*(QUI.parent / "apple/App").glob("*.swift"), *(QUI.parent / "mac/App").glob("*.swift")]:
    testo = f.read_text(encoding="utf-8")
    for r, dove in zip(testo.splitlines(), chiavi.zone(testo)):
        t = set(TIPO.findall(r.split("//")[0]))
        if dove == "salute":
            annidati |= t if r.startswith(" ") else set()
        elif not f.name.startswith("Health"):
            altrove |= t
tipi -= annidati & altrove
# I testi. `chiavi-solo-salute.py` toglie dal pacchetto solo quelli usati soltanto nei file di Salute: «Salute», che serve anche altrove, resta,
# e una schermata comune può mostrarla. Qui ogni testo comune che nomina Salute deve stare dietro «noHealth» o «!WC_STORE», o essere spiegato sotto.
PAROLE = re.compile(r"Salute\b|[Rr]efert[oi]|[Ee]sami del sangue|[Vv]isita\b|[Vv]isite\b|[Aa]ppuntament[oi]|[Ff]ascicolo")
TESTO = re.compile(r'"((?:[^"\\]|\\.)*)"')
NON_SI_VEDE = {
    ("AreaHelp.swift", "Salute registra"): "aiuto dell'area Salute, che qui non c'è",
    ("QuickNote.swift", "Salute"): "scelta offerta solo con `offersHealth`; una nota di Salute non arriva (sync.rs)",
    ("ContextNotesView.swift", "Salute"): "il nucleo non elenca le note di Salute (context.rs)",
    ("CoreMessages.swift", "filtro va acceso"): "errore di chi collega un server col filtro, non del telefono",
    ("DataFiles.swift", "Salute/Documenti"): "nome di una cartella, non un testo",
    ("DemoStress.swift", "Visita"): "archivio inventato delle prove",
    ("PhoneFixesCheck.swift", "Salute/Documenti"): "nome di una cartella, in una prova (solo DEBUG)",
    ("PhoneFixesCheck.swift", "Referto"): "tipo di documento per il nucleo, in una prova (solo DEBUG)",
    ("PhoneFixesCheck.swift", "Visita inventata"): "titolo inventato, in una prova degli avvisi (solo DEBUG)",
    ("PhoneFixesCheck.swift", "Appuntamenti"): "promemoria inventato, in una prova degli avvisi (solo DEBUG)",
    ("DesignSystem.swift", "Salute"): "nome dell'area, che qui non è disponibile (`isAvailable`)",
    ("MoreDataScreens.swift", "PDF di Salute"): "solo se il registro di Salute ha righe: qui è sempre vuoto",
    ("MoreLinkScreens.swift", "Salute"): "esempio per le prove della schermata, non dati",
    ("MoreServices.swift", "Salute"): "nomi di aree che il nucleo qui non elenca (settings.rs) e interruttori tolti con `noHealth`",
    ("MoreServices.swift", "Esami del sangue"): "come sopra",
    ("MoreServices.swift", "di ogni appuntamento"): "promemoria tolti con `noHealth`",
    ("MoreSettingsScreens.swift", "ora della visita"): "promemoria tolti con `noHealth`",
    ("SyncKit.swift", "Appuntamento"): "il nucleo non elenca i conflitti di Salute (sync.rs)",
    ("TodayParts.swift", ""): "riquadro dell'area Salute, che qui non è disponibile",
    ("TodayPhonePage.swift", "visita o una scadenza"): "dietro `CraftArea.health.isAvailable`",
}
usate = set()
for f in sorted((QUI.parent / "apple/App").glob("*.swift")):
    if f.name.startswith("Health"):
        continue
    righe = f.read_text(encoding="utf-8").splitlines()
    # Le schermate di Salute scritte in un file comune: chiuse da «!WC_STORE», non devono trovarsi nel programma.
    tipi |= {t for r, dove in zip(righe, chiavi.zone("\n".join(righe))) if dove == "salute" and not r.startswith(" ") for t in TIPO.findall(r.split("//")[0]) if len(t) > 7}
    for n, (r, dove) in enumerate(zip(righe, chiavi.zone("\n".join(righe))), 1):
        if dove != "tutti" or r.lstrip().startswith("//") or not PAROLE.search(r):
            continue
        # La condizione può stare nella riga prima, quando il testo è dentro un «if».
        if "noHealth" in r or (n > 2 and any("if !CraftStore.noHealth" in x and x.rstrip().endswith("{") for x in righe[n - 3:n - 1])):
            continue
        for testo in (t for t in TESTO.findall(r) if PAROLE.search(t)):
            chi = next((k for k in NON_SI_VEDE if k[0] == f.name and k[1] in testo), None)
            if chi:
                usate.add(chi)
            else:
                errori.append(f"{f.name}:{n}: un testo di Salute che la versione pubblica può mostrare: «{testo[:80]}»")
for k in NON_SI_VEDE.keys() - usate:
    errori.append(f"NON_SI_VEDE: {k} non serve più, va tolto")
if not tipi or not riquadri:
    errori.append("l'elenco dei tipi o dei riquadri di Salute è vuoto: il controllo non guarda più niente")
app = next((a for a in sys.argv[1:] if not a.startswith("--")), None)
if app:
    binari = [p for p in Path(app).rglob("*") if p.is_file() and p.open("rb").read(4) in (b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe")]
    if not binari:
        errori.append(f"nessun programma compilato in {app}")
    for b in binari:
        dati = b.read_bytes()
        # Nei metadati di Swift i nomi dei tipi sono parole intere, chiuse da zero; nei simboli hanno davanti la lunghezza.
        dentro = {t for t in tipi if b"\0" + t.encode() + b"\0" in dati or f"{len(t)}{t}".encode() in dati} | {r for r in riquadri if r.encode() in dati}
        if dentro:
            errori.append(f"{b.name}: {len(dentro)} nomi di Salute nel programma: {', '.join(sorted(dentro)[:12])}")
for e in errori:
    print("ERRORE", e)
print(f"Salute fuori dalla versione pubblica: {len(tipi)} tipi e {len(riquadri)} riquadri controllati{' nel programma' if app else ' nei sorgenti'}: {'NO' if errori else 'OK'}")
sys.exit(1 if errori else 0)
