#!/usr/bin/env python3
"""Toglie da Localizable.strings e Localizable.stringsdict di ogni .lproj le chiavi di scripts/chiavi-solo-salute.txt.

Uso (fase di build dell'archivio Store): togli-chiavi-salute.py <cartella risorse dell'app>
Riscrive anche i permessi di foto e fotocamera in InfoPlist.strings, che hanno la precedenza su Info.plist: nella versione
completa parlano di fascicolo e documenti. L'italiano è lo stesso testo che la fase di build mette in Info.plist.
Con --controlla non scrive nulla e stampa quante chiavi restano (esce 1 se ce n'è).
"""
import json, plistlib, sys
from pathlib import Path

PERMESSI = {
    "it": {"NSCameraUsageDescription": "WellCraft usa la fotocamera per leggere i codici a barre degli alimenti e per le foto che scegli di salvare. Le foto restano sul dispositivo, a meno che tu non attivi la sincronizzazione.",
           "NSPhotoLibraryUsageDescription": "WellCraft legge solo le foto che scegli di aggiungere. Restano sul dispositivo, a meno che tu non attivi la sincronizzazione."},
    "en": {"NSCameraUsageDescription": "WellCraft uses the camera to read food barcodes and to take the photos you choose to save. Photos stay on the device unless you turn on sync.",
           "NSPhotoLibraryUsageDescription": "WellCraft reads only the photos you choose to add. They stay on the device unless you turn on sync."},
}
elenco = {json.loads(r) for r in Path(__file__).with_name("chiavi-solo-salute.txt").read_text(encoding="utf-8").splitlines() if r.strip()}
controlla = "--controlla" in sys.argv
cartella = Path([a for a in sys.argv[1:] if not a.startswith("--")][0])
restano = 0
for nome in ("Localizable.strings", "Localizable.stringsdict"):
    for f in sorted(cartella.glob(f"*.lproj/{nome}")):
        with f.open("rb") as h:
            d = plistlib.load(h)
        trovate = [k for k in d if k in elenco]
        restano += len(trovate)
        if controlla or not trovate:
            continue
        for k in trovate:
            del d[k]
        with f.open("wb") as h:
            plistlib.dump(d, h, fmt=plistlib.FMT_BINARY)
diversi = 0
for f in sorted(cartella.glob("*.lproj/InfoPlist.strings")):
    with f.open("rb") as h:
        d = plistlib.load(h)
    # Una lingua senza testi suoi prende quelli inglesi: meglio dell'altra versione.
    testi = PERMESSI.get(f.parent.stem, PERMESSI["en"])
    vecchie = [k for k in d if k.startswith("NSHealth") or k in testi and d[k] != testi[k]]
    diversi += len(vecchie)
    if controlla or not vecchie:
        continue
    d = {k: testi.get(k, v) for k, v in d.items() if not k.startswith("NSHealth")}
    with f.open("wb") as h:
        plistlib.dump(d, h, fmt=plistlib.FMT_BINARY)
if controlla:
    print(f"permessi con i testi della versione completa: {diversi}")
    print(f"chiavi solo Salute/Psiche rimaste nel pacchetto: {restano}")
    sys.exit(1 if restano or diversi else 0)
