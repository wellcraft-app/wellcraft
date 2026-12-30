#!/usr/bin/env python3
"""Genera core/src/exercises_prev_it.txt: i testi di istruzioni delle versioni già pubblicate del catalogo.

Serve a ensure_catalog per aggiornare gli archivi esistenti senza toccare i testi cambiati dalla persona.
Uso (dalla radice del repository, dopo build_exercises.py): python3 data/scripts/build_prev_instructions.py
"""
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
FILES = ["core/src/exercises_it.txt", "core/src/exercises_ext_it.txt"]


def git(*a):
    return subprocess.run(["git", *a], capture_output=True, text=True, cwd=ROOT, check=True).stdout


def rows(text):
    d = {}
    for l in text.splitlines():
        if l.strip() and not l.startswith(("#", "=")):
            f = l.split("|")
            if len(f) >= 9 and f[8]:
                d[f[0]] = f[8]
    return d


cur = {}
for f in FILES:
    cur.update(rows((ROOT / f).read_text(encoding="utf-8")))
prev = {}
for rev in git("log", "--format=%h", "--", *FILES).split():
    old = {}
    for f in FILES:
        try:
            old.update(rows(git("show", f"{rev}:{f}")))
        except subprocess.CalledProcessError:
            pass
    for code, t in old.items():
        if code in cur and cur[code] != t:
            prev.setdefault(code, set()).add(t)
out = ["# Testi di istruzioni delle versioni precedenti del catalogo, per aggiornare gli archivi esistenti.",
       "# Se l'istruzione salvata di un esercizio è identica a una di queste righe, la persona non l'ha cambiata e si sostituisce.",
       "# Colonne: codice|testo vecchio. GENERATO da data/scripts/build_prev_instructions.py: non modificare a mano."]
out += [f"{c}|{t}" for c in sorted(prev) for t in sorted(prev[c])]
(ROOT / "core/src/exercises_prev_it.txt").write_text("\n".join(out) + "\n", encoding="utf-8")
print(len(prev), "esercizi con testi precedenti")
