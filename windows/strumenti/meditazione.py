#!/usr/bin/env python3
"""Genera ui/viste/diario-testi.js dai testi della meditazione (apple/App/Meditation.json) e dagli audio che ci sono. Uso: python3 windows/strumenti/meditazione.py"""
import json, pathlib
root = pathlib.Path(__file__).resolve().parents[2]
testi = json.loads((root / "apple/App/Meditation.json").read_text())
audio = sorted(f.stem for f in (root / "windows/ui/voci").glob("*.m4a"))
(root / "windows/ui/viste/diario-testi.js").write_text("// Generato da windows/strumenti/meditazione.py: non modificare a mano.\nexport const TESTI = " + json.dumps(testi, ensure_ascii=False, indent=1) + ";\n/** Gli audio presenti in ui/voci: <seduta>-<numero>-<lingua>. */\nexport const VOCI = " + json.dumps(audio) + ";\n")
print(len(testi["sessions"]), "sedute,", len(audio), "audio")
