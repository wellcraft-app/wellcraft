#!/usr/bin/env python3
"""Genera il catalogo esteso degli esercizi (core/src/exercises_ext_it.txt).

Uso (il JSON scaricato è un dato non fidato: eseguire con -I):
  python3 -I data/scripts/build_exercises.py <cartella con exercises.json di free-exercise-db>

Fonti:
  - free-exercise-db (github.com/yuhonas/free-exercise-db, Unlicense): si prendono solo i FATTI
    (nome inglese, muscoli, attrezzo, categoria). Nessun testo della fonte viene copiato (DAT-1), nessuna immagine (DAT-4).
  - data/exercises_it.txt: nomi italiani, sinonimi e istruzioni scritti da noi, una riga per voce della fonte
    (chiave = nome inglese). Una riga con «codice esistente» in ultima colonna è un doppione: si unisce a quel codice.
  - data/exercises_extra_it.txt: esercizi che la fonte non copre (macchine, kettlebell, elastici, TRX, calisthenics,
    olimpici, strongman, CrossFit, mobilità, cardio) e i sinonimi dei 109 esercizi base.
I 109 codici di core/src/exercises_it.txt non si toccano mai.
"""
import json, re, sys, unicodedata
from pathlib import Path

DATA = Path(__file__).resolve().parent.parent
ROOT = DATA.parent
BASE = ROOT / "core" / "src" / "exercises_it.txt"
OUT = ROOT / "core" / "src" / "exercises_ext_it.txt"

MUSCLE = {"abdominals": "Addome", "abductors": "Glutei", "adductors": "Quadricipiti", "biceps": "Bicipiti", "calves": "Polpacci",
    "chest": "Petto", "forearms": "Altro", "glutes": "Glutei", "hamstrings": "Femorali", "lats": "Schiena", "lower back": "Schiena",
    "middle back": "Schiena", "neck": "Altro", "quadriceps": "Quadricipiti", "shoulders": "Spalle", "traps": "Schiena", "triceps": "Tricipiti"}
SECONDARY = dict(MUSCLE, forearms="Avambracci", neck="Collo", traps="Trapezi", **{"lower back": "Lombari"})
EQUIPMENT = {"barbell": "Bilanciere", "dumbbell": "Manubri", "machine": "Macchina", "cable": "Cavi", "kettlebells": "Kettlebell",
    "bands": "Elastici", "body only": "Corpo libero", "e-z curl bar": "Bilanciere", None: "Corpo libero"}
# Palla medica, palla da ginnastica, rullo e «other» non hanno un attrezzo proprio nel catalogo: «Altro» (altri accessori).
KIND = {"cardio": "cardio", "stretching": "mobility"}
ONE_SIDE = re.compile(r"one[- ]arm|one arm|single[- ](arm|leg)|one[- ]leg|one[- ]handed|one handed|split squat|lunge|step[- ]?ups?|unilateral|pistol", re.I)
MUSCLES = {"Petto", "Schiena", "Spalle", "Bicipiti", "Tricipiti", "Quadricipiti", "Femorali", "Glutei", "Polpacci", "Addome", "Altro"}
GEAR = {"Bilanciere", "Manubri", "Macchina", "Cavi", "Kettlebell", "Elastici", "Altro", "Corpo libero"}


def norm(s):
    s = unicodedata.normalize("NFKD", s.lower())
    return " ".join("".join(c if c.isalnum() else " " for c in s if not unicodedata.combining(c)).split())


def short(name):
    words = ["".join(c for c in unicodedata.normalize("NFKD", w) if c.isascii() and c.isalnum()) for w in name.split()]
    words = [w for w in words if w]
    s = (words[0][0] + words[1][0]) if len(words) > 1 else words[0][:2]
    return s.upper().ljust(2, "X")


GUIDES = DATA / "exercise_guides_it.txt"


def load_guides(errors):
    """Guide scritte da noi: codice|partenza|passi;|errori;|indicazione → testo unico (l'app va a capo prima di «N. », «Errori comuni:» e «Indicazione chiave:»)."""
    out = {}
    if not GUIDES.exists():
        return out
    end = lambda t: t.strip()[:1].upper() + t.strip()[1:].rstrip(".") + "."
    low = lambda t: t.strip().rstrip(".")[:1].lower() + t.strip().rstrip(".")[1:]
    for n, l in lines(GUIDES):
        f = l.split("|")
        if len(f) != 5:
            errors.append(f"exercise_guides_it.txt:{n}: attese 5 colonne, trovate {len(f)}")
            continue
        code, start, steps, mistakes, key = f
        st = [x for x in steps.split(";") if x.strip()]
        ms = [x for x in mistakes.split(";") if x.strip()]
        if not 3 <= len(st) <= 5 or len(ms) != 2 or not key.strip() or not start.strip():
            errors.append(f"exercise_guides_it.txt:{n}: {code}: servono partenza, 3-5 passi, 2 errori, 1 indicazione")
            continue
        text = "Partenza: " + end(start) + " " + " ".join(f"{i}. {end(x)}" for i, x in enumerate(st, 1))
        text += " Errori comuni: " + "; ".join(low(x) for x in ms) + "."
        text += " Indicazione chiave: " + end(key)
        out[code] = text
    return out


def lines(path):
    for n, l in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if l.strip() and not l.startswith("#"):
            yield n, l


def main(folder):
    fedb = json.loads((Path(folder) / "exercises.json").read_text(encoding="utf-8"))
    by_name = {x["name"]: x for x in fedb}
    base = [l.split("|") for _, l in lines(BASE)]
    base_codes = {r[0] for r in base}
    used_names = {norm(r[1]) for r in base}
    used_codes = set(base_codes)
    errors0 = []
    guides = load_guides(errors0)
    extra_syn = {}  # codice base → sinonimi aggiunti
    rows, errors, seen_src = [], [], set()

    def add_syn(code, text):
        extra_syn.setdefault(code, [])
        for s in [t.strip() for t in text.split(",") if t.strip()]:
            if norm(s) not in {norm(x) for x in extra_syn[code]}:
                extra_syn[code].append(s)

    for n, l in lines(DATA / "exercises_it.txt"):
        f = l.split("|")
        en = f[0]
        if en not in by_name:
            errors.append(f"exercises_it.txt:{n}: «{en}» non è nella fonte")
            continue
        seen_src.add(en)
        code = f[-1] if len(f) > 1 else ""
        if code and not code.startswith("1."):  # doppione di un codice esistente: il nome italiano resta quello base
            if code not in base_codes:
                errors.append(f"exercises_it.txt:{n}: codice esistente sconosciuto «{code}»")
                continue
            add_syn(code, en)
            continue
        if len(f) != 5:
            errors.append(f"exercises_it.txt:{n}: attese 5 colonne, trovate {len(f)}")
            continue
        _, it, syn, instr, _ = f
        x = by_name[en]
        if x["category"] not in ("strength", "stretching", "plyometrics", "powerlifting", "olympic weightlifting", "strongman", "cardio"):
            errors.append(f"{en}: categoria sconosciuta {x['category']}")
        muscle = MUSCLE[x["primaryMuscles"][0]]
        sec = [SECONDARY[m] for m in x["secondaryMuscles"] if m in SECONDARY and SECONDARY[m] != muscle]
        sec = list(dict.fromkeys(sec))
        code = "fx_" + re.sub(r"[^a-z0-9]+", "_", x["id"].lower()).strip("_")
        syns = [en.lower()] + [s.strip() for s in syn.split(",") if s.strip()]
        rows.append([code, it, short(it), muscle, ", ".join(sec), EQUIPMENT.get(x["equipment"], "Altro"),
                     KIND.get(x["category"], "strength"), "1" if ONE_SIDE.search(en) else "0", instr, ", ".join(syns)])
    for en in by_name:
        if en not in seen_src:
            errors.append(f"«{en}» è nella fonte ma non in exercises_it.txt (aggiungere una riga o un doppione)")

    for n, l in lines(DATA / "exercises_extra_it.txt"):
        f = l.split("|")
        if l.startswith("="):
            code = f[0][1:]
            if code not in base_codes:
                errors.append(f"exercises_extra_it.txt:{n}: codice base sconosciuto «{code}»")
            else:
                add_syn(code, f[1])
            continue
        if len(f) != 9:
            errors.append(f"exercises_extra_it.txt:{n}: attese 9 colonne, trovate {len(f)} ({f[0]})")
            continue
        code, it, muscle, sec, gear, kind, uni, syn, instr = f
        if muscle not in MUSCLES or gear not in GEAR or kind not in ("strength", "cardio", "mobility") or uni not in ("0", "1") or not instr:
            errors.append(f"exercises_extra_it.txt:{n}: valori non validi ({code})")
            continue
        rows.append([code, it, short(it), muscle, sec, gear, kind, uni, instr, syn])

    for r in rows:
        if r[0] in used_codes:
            errors.append(f"codice doppio: {r[0]}")
        used_codes.add(r[0])
        k = norm(r[1])
        if k in used_names:
            errors.append(f"nome italiano doppio: {r[1]} ({r[0]})")
        used_names.add(k)
        if any("|" in c for c in r):
            errors.append(f"carattere «|» in {r[0]}")
    errors += errors0
    for r in rows:
        g = guides.pop(r[0], None) or guides.pop(r[0].removeprefix("fx_"), None)
        if g:
            r[8] = g
    # I 109 esercizi base: si riscrive solo la colonna delle istruzioni, i codici non cambiano.
    new_base, n_base = [], 0
    for l in BASE.read_text(encoding="utf-8").splitlines():
        f = l.split("|")
        if l.strip() and not l.startswith("#") and f[0] in guides:
            f[8] = guides.pop(f[0])
            n_base += 1
        new_base.append("|".join(f))
    for code in guides:
        errors.append(f"exercise_guides_it.txt: codice sconosciuto «{code}»")
    if errors:
        sys.exit("\n".join(errors[:60]) + (f"\n… e altri {len(errors) - 60}" if len(errors) > 60 else ""))

    head = ("# Catalogo esteso degli esercizi di WellCraft. GENERATO da data/scripts/build_exercises.py: non modificare a mano.\n"
            "# Fatti (muscoli, attrezzo, tipo) da free-exercise-db (Unlicense); nomi italiani, sinonimi e istruzioni scritti da noi (DAT-1).\n"
            "# DA RILEGGERE da una persona competente. Non sono consigli medici.\n"
            "# Colonne: codice|nome|sigla|muscolo|secondari|attrezzo|tipo|un lato (0/1)|istruzioni|sinonimi\n"
            "# Righe «=codice|sinonimi»: sinonimi di ricerca dei 109 esercizi base (i loro codici non cambiano mai).\n")
    body = [f"={c}|{', '.join(s)}" for c, s in sorted(extra_syn.items())]
    body += ["|".join(r) for r in rows]
    BASE.write_text("\n".join(new_base) + "\n", encoding="utf-8")
    OUT.write_text(head + "\n".join(body) + "\n", encoding="utf-8")
    print(f"{len(base)} base + {len(rows)} nuovi = {len(base) + len(rows)} esercizi; sinonimi aggiunti a {len(extra_syn)} esercizi base → {OUT}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
