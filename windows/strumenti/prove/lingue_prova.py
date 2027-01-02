#!/usr/bin/env python3
"""Prova lingue.py su una copia del catalogo: le frasi con più numeri nel formato nuovo, e i cataloghi che devono fermarlo. Uso: python3 lingue_prova.py"""
import importlib.util, json, pathlib, shutil, subprocess, sys, tempfile

radice = pathlib.Path(__file__).resolve().parents[3]
CHIAVE = "Restano %lld minuti e %lld secondi"


def parte(n, uno, tanti, **altre):
    frasi = {"one": uno, "other": tanti, **altre}
    return {"argNum": n, "formatSpecifier": "lld", "variations": {"plural": {k: {"stringUnit": {"state": "translated", "value": x}} for k, x in frasi.items()}}}


def lingua(testo, **parti):
    return {"stringUnit": {"state": "translated", "value": testo}, "substitutions": parti}


NUOVA = "Frase inventata: %lld di %lld"
SECONDI = parte(2, "%arg secondo", "%arg secondi", many="%arg secondi")
BUONA = lingua("%#@n1@ e %#@n2@", n1=parte(1, "Resta %arg minuto", "Restano %arg minuti", many="Restano %arg minuti"), n2=SECONDI)


def lancia(voce, chiave=CHIAVE):
    with tempfile.TemporaryDirectory() as d:
        d = pathlib.Path(d)
        (d / "windows/strumenti").mkdir(parents=True)
        (d / "windows/ui").mkdir()
        shutil.copytree(radice / "apple/App", d / "apple/App", ignore=lambda _, nomi: [n for n in nomi if not n.endswith((".json", ".xcstrings", "CoreMessages.swift"))])
        shutil.copy(radice / "windows/strumenti/lingue.py", d / "windows/strumenti/lingue.py")
        f = d / "apple/App/Localizable.xcstrings"
        c = json.loads(f.read_text())
        c["strings"].setdefault(chiave, {}).setdefault("localizations", {})["it"] = voce
        f.write_text(json.dumps(c, ensure_ascii=False))
        r = subprocess.run([sys.executable, str(d / "windows/strumenti/lingue.py")], capture_output=True, text=True)
        it = d / "windows/ui/lingue/it.js"
        return r.returncode, r.stderr, it.read_text() if it.exists() else ""


codice, errore, it = lancia(BUONA)
assert codice == 0, errore
assert '"[Restano|Resta] %lld [minuti|minuto] e %lld [secondi|secondo]"' in it, "la frase non è quella attesa"
codice, errore, it = lancia(lingua("%2$lld / %#@n1@", n1=parte(1, "%arg minuto", "%arg minuti")), NUOVA)
assert codice == 0 and '"%2$lld / %1$lld [minuti|minuto]"' in it, "con i numeri scambiati il posto resta scritto: " + errore
for perche, voce in {
    "parte che manca": lingua("%#@n1@ e %#@n2@", n2=SECONDI),
    "parte mai usata": lingua("%2$lld secondi", n2=SECONDI),
    "segno senza parti": {"stringUnit": {"state": "translated", "value": "%#@n1@ e %#@n2@"}},
    "numero non detto": lingua("%#@n1@ e %#@n2@", n1=parte(1, "un minuto", "%arg minuti"), n2=SECONDI),
    "parola prima di un numero che non è il primo": lingua("%1$lld, %#@n2@", n2=parte(2, "resta %arg secondo", "restano %arg secondi")),
    "forma che non c'è": {"variations": {"device": {}}},
}.items():
    codice, errore, it = lancia(voce, NUOVA)
    assert codice == 1 and NUOVA in errore and not it, f"{perche}: non si è fermato bene ({codice}) {errore}"
# Ogni messaggio del nucleo che arriva alla persona ha l'inglese e, se porta un numero o un nome, il suo modello: l'elenco è quello di Mac e iPhone.
sys.dont_write_bytecode = True
sys.path.insert(0, str(radice / "scripts"))
dove = importlib.util.spec_from_file_location("messaggi", radice / "scripts/messaggi-nucleo.py")
messaggi = importlib.util.module_from_spec(dove)
dove.loader.exec_module(messaggi)
leggi = lambda nome: json.loads((radice / "windows/ui/lingue" / nome).read_text().split("export default", 1)[1].strip().rstrip(";"))
inglese, modelli = {**leggi("en.js"), **leggi("windows.js")["en"]}, leggi("nucleo.js")
manca = [k for k in messaggi.chiavi() if k not in inglese or ("%@" in k and k not in modelli)]
assert not manca, f"messaggi del nucleo senza inglese: {manca}"
print("lingue.py: tutto riuscito")
