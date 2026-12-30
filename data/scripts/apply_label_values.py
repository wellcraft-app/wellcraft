#!/usr/bin/env python3
"""Applica a data/foods_own_it.txt le medie dei valori letti sulle etichette dei produttori.

Legge data/foods_own_sources_it.txt, una riga per (voce, produttore):
  nome|produttore|url|data di lettura|proteine|carboidrati|grassi|fibre|zuccheri|saturi|sale
(valori per 100 g, vuoto = non indicato in etichetta). Per le voci con almeno 2 produttori sostituisce nel file delle schede
i valori con la media (i campi non indicati da nessun produttore restano la stima di prima). Le altre voci restano «stima».
Solo siti dei produttori: niente CREA, BDA IEO, Open Food Facts né aggregatori.
Uso: python3 data/scripts/apply_label_values.py
"""
import sys
from pathlib import Path

DATA = Path(__file__).resolve().parent.parent
SRC, OWN = DATA / "foods_own_sources_it.txt", DATA / "foods_own_it.txt"
FIELDS = list(range(4, 11))  # indici nel file sorgente → colonne 2..8 di foods_own_it.txt (proteine…sale)


def fmt(x):
    return f"{x:.2f}".rstrip("0").rstrip(".") if x != int(x) else str(int(x))


def main():
    by = {}
    for n, l in enumerate(SRC.read_text(encoding="utf-8").splitlines(), 1):
        if not l.strip() or l.startswith("#"):
            continue
        f = l.split("|")
        if len(f) != 11:
            sys.exit(f"{SRC.name}:{n}: attese 11 colonne, trovate {len(f)}")
        by.setdefault(f[0], []).append(f)
    out, done, seen = [], 0, set()
    for l in OWN.read_text(encoding="utf-8").splitlines():
        f = l.split("|")
        if not l.strip() or l.startswith("#") or len(f) != 12 or f[0] not in by:
            out.append(l)
            continue
        rows = by[f[0]]
        seen.add(f[0])
        if len({r[1] for r in rows}) >= 2:
            for k, idx in enumerate(FIELDS):
                vals = [float(r[idx].replace(",", ".")) for r in rows if r[idx].strip()]
                if vals:
                    f[2 + k] = fmt(sum(vals) / len(vals))
            done += 1
        out.append("|".join(f))
    for name in by.keys() - seen:
        sys.exit(f"Voce sconosciuta in {SRC.name}: {name}")
    OWN.write_text("\n".join(out) + "\n", encoding="utf-8")
    print(f"{done} schede con media di almeno 2 produttori")


if __name__ == "__main__":
    main()
