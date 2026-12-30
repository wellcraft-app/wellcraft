#!/usr/bin/env python3
"""Scrive apple/App/licenze.txt: nome, versione, licenza e testi di licenza delle librerie Rust dentro l'app.

Uso: scripts/licenze.py   (da rilanciare quando cambia Cargo.lock: se manca qualcosa, il test `guardie` fallisce)
Legge solo i sorgenti già scaricati da cargo. Nessuna rete.
"""
from pathlib import Path
import json, os, subprocess

root = Path(__file__).resolve().parents[1]
meta = json.loads(subprocess.check_output(
    [os.environ.get("CARGO", "cargo"), "metadata", "--format-version", "1", "--locked",
     "--manifest-path", str(root / "core/Cargo.toml")]))
packs, texts = [], {}
for p in sorted(meta["packages"], key=lambda p: (p["name"], p["version"])):
    if p["source"] is None:
        continue
    packs.append(f"{p['name']} {p['version']} — {p['license']}")
    here = Path(p["manifest_path"]).parent
    files = sorted(f for f in here.iterdir() if f.is_file() and f.name.upper().startswith(("LICENSE", "LICENCE", "COPYING", "NOTICE", "UNLICENSE")))
    # Con «MIT OR Apache-2.0» WellCraft sceglie MIT: basta quel testo.
    if "MIT" in p["license"] and " AND " not in p["license"]:
        files = [f for f in files if "MIT" in f.name.upper()] or files
    for f in files:
        t = "\n".join(l.rstrip() for l in f.read_text(errors="replace").strip().splitlines())
        texts.setdefault(t, []).append(p["name"])
out = ["Librerie di terzi dentro WellCraft", "", *packs, ""]
for t, names in sorted(texts.items(), key=lambda x: x[1]):
    out += ["=" * 8 + " " + ", ".join(names), "", t, ""]
dest = root / "apple/App/licenze.txt"
dest.write_text("\n".join(out))
print(f"{len(packs)} librerie, {len(texts)} testi, {dest.stat().st_size // 1024} KB")
missing = [p.split()[0] for p in packs if p.split()[0] not in {n for v in texts.values() for n in v}]
if missing:
    print("Senza testo di licenza nel pacchetto:", ", ".join(missing))
