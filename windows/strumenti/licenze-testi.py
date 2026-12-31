#!/usr/bin/env python3
"""Scrive windows/ui/licenze.txt: i testi di licenza delle librerie dentro WellCraft per Windows, da mostrare in «Fonti e licenze» › «Librerie e licenze».

    python3 strumenti/licenze-testi.py <cartella windows> > ui/licenze.txt     (dove cargo ha già scaricato i sorgenti: nessuna rete, nessuna compilazione)

Come scripts/licenze.py, che lo fa per il nucleo del Mac: stesso formato, un blocco per testo con i nomi di chi lo usa. Da rilanciare quando cambia Cargo.lock.
"""
import json, subprocess, sys
from pathlib import Path

qui = Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
m = json.loads(subprocess.check_output(["cargo", "metadata", "--format-version", "1", "--locked", "--offline", "--filter-platform", "x86_64-pc-windows-msvc", "--manifest-path", str(qui / "Cargo.toml")]))
usati = {n["id"] for n in m["resolve"]["nodes"]}
STESSO = {"adobe-cmap-parser": "pdf-extract", "type1-encoding-parser": "pdf-extract", "webview2-com-macros": "webview2-com", "webview2-com-sys": "webview2-com", "tauri-plugin": "tauri", "selectors": "cssparser"}
dopo = []
nomi, testi, senza = ["Preact 10 — MIT", "htm 3.1.1 — Apache-2.0", "MapLibre GL JS 6.23.1 — BSD-3-Clause", "whisper.cpp 1.9.6 — MIT", "Whisper small — MIT", "Inter 4 — OFL-1.1"], {(qui / f"ui/{f}").read_text().strip(): [n] for f, n in (("caratteri/LICENZA-Inter.txt", "Inter"), ("terze/LICENZA-preact.txt", "Preact"), ("terze/LICENZA-htm.txt", "htm"), ("terze/LICENZA-maplibre.txt", "MapLibre GL JS"), ("terze/LICENZA-whisper.txt", "whisper.cpp"))}, []
for p in sorted(m["packages"], key=lambda p: (p["name"], p["version"])):
    if p["source"] is None or p["id"] not in usati:
        continue
    lic = p["license"] or "?"
    nomi.append(f"{p['name']} {p['version']} — {lic}")
    file = sorted(f for f in Path(p["manifest_path"]).parent.iterdir() if f.is_file() and f.name.upper().startswith(("LICENSE", "LICENCE", "COPYING", "NOTICE", "UNLICENSE")))
    if "MIT" in lic and " AND " not in lic:   # con «MIT OR Apache-2.0» si sceglie MIT: basta quel testo
        file = [f for f in file if "MIT" in f.name.upper()] or file
    if not file:   # il pacchetto non lo porta: vale quello del suo repository, copiato in licenze-mancanti/ o già presente con un altro nome
        file = [f for f in [Path(__file__).parent / "licenze-mancanti" / f"{STESSO.get(p['name'], p['name'])}.txt"] if f.is_file()]
    if not file and p["name"] in STESSO:
        dopo.append((p["name"], STESSO[p["name"]]))
    elif not file:
        senza.append(p["name"])
    for f in file:
        testi.setdefault("\n".join(r.rstrip() for r in f.read_text(errors="replace").strip().splitlines()), []).append(p["name"])
for n, altro in dopo:
    simili = [chi for chi in testi.values() if altro in chi]
    [chi.append(n) for chi in simili] or senza.append(n)
print("\n".join(["Librerie di terzi dentro WellCraft", "", *nomi, ""]))
for t, chi in sorted(testi.items(), key=lambda x: x[1]):
    print("=" * 8 + " " + ", ".join(dict.fromkeys(chi)) + "\n\n" + t + "\n")
print(f"{len(nomi)} librerie, {len(testi)} testi. Senza testo nel pacchetto: {', '.join(senza) or 'nessuna'}", file=sys.stderr)
