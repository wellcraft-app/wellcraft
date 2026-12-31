#!/usr/bin/env python3
"""Elenco delle librerie dell'app per Windows, con versione e licenza. Si ferma se una licenza non è fra quelle ammesse.

    cargo metadata --format-version 1 --locked --filter-platform x86_64-pc-windows-msvc | python3 strumenti/licenze.py > LIBRERIE.md
"""
import json, re, sys

AMMESSE = {"MIT", "Apache-2.0", "BSD-2-Clause", "BSD-3-Clause", "ISC", "Zlib", "MPL-2.0", "0BSD", "Unlicense", "CC0-1.0", "MIT-0", "BSL-1.0", "Unicode-3.0", "CDLA-Permissive-2.0"}
INTERFACCIA = [("Preact", "10", "MIT", "disegna l'interfaccia"), ("htm", "3", "Apache-2.0", "scrive l'interfaccia senza compilazione"), ("MapLibre GL JS", "6.23.1", "BSD-3-Clause", "disegna la mappa della corsa; contiene librerie ISC, BSD e MIT, elencate in `ui/terze/LICENZA-maplibre.txt`"), ("Inter", "4", "OFL-1.1", "il carattere")]
VOCE = [("whisper.cpp, con ggml", "1.9.6", "MIT", "trascrive la voce sul computer (`voce/`): programma a parte, versione e impronta fissate in `voce/CMakeLists.txt`"), ("Whisper small, 5 bit", "revisione 5359861c", "MIT", "il modello di OpenAI: non è nel programma, si scarica da Hugging Face se la persona lo chiede")]


def ammessa(e):
    """Un'espressione SPDX: con OR basta una parte, con AND servono tutte."""
    e = e.replace("/", " OR ").strip()
    while e.startswith("(") and e.endswith(")") and e.count("(") == 1:
        e = e[1:-1]
    parti = re.split(r"\s+OR\s+(?![^(]*\))", e)
    if len(parti) > 1:
        return any(ammessa(p) for p in parti)
    parti = re.split(r"\s+AND\s+(?![^(]*\))", e)
    if len(parti) > 1:
        return all(ammessa(p) for p in parti)
    return e.split(" WITH ")[0] in AMMESSE


m = json.load(sys.stdin)
usati = {n["id"] for n in m["resolve"]["nodes"]}
righe = sorted({(p["name"], p["version"], p["license"] or "?") for p in m["packages"] if p["id"] in usati and p["source"]})
fuori = [r for r in righe if not ammessa(r[2])]
if fuori:
    sys.exit("Licenze da guardare: " + ", ".join(" ".join(r) for r in fuori))
print("# Librerie usate da WellCraft Desk per Windows\n\nGenerato da `strumenti/licenze.py` a partire da `Cargo.lock`, che fissa le versioni. Nessuna licenza GPL o AGPL.\n")
print("## Interfaccia\n\n| Libreria | Versione | Licenza | A che cosa serve |\n| --- | --- | --- | --- |")
for r in INTERFACCIA:
    print("| " + " | ".join(r) + " |")
print("\n## Dettatura\n\n| Che cosa | Versione | Licenza | A che cosa serve |\n| --- | --- | --- | --- |")
for r in VOCE:
    print("| " + " | ".join(r) + " |")
print("\n## Programma\n\n| Libreria | Versione | Licenza |\n| --- | --- | --- |")
for r in righe:
    print("| " + " | ".join(r) + " |")
