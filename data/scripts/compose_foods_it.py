#!/usr/bin/env python3
"""Aggiunge a data/foods_it.tsv gli alimenti USDA non ancora presenti, con nome italiano composto a pezzi.

Uso (i CSV scaricati sono dati non fidati: eseguire con -I):
  python3 -I data/scripts/compose_foods_it.py <SR Legacy> <Foundation>

Le righe già presenti nel TSV non si toccano (nomi e rank scritti a mano restano). Per ogni alimento nuovo la
descrizione USDA («Beef, chuck, ... cooked, braised») si divide alle virgole fuori dalle parentesi e ogni pezzo si traduce
con data/foods_parts_it.txt (scritto da WellCraft: «inglese|italiano»). Nel dizionario:
  {o}   desinenza che concorda con il primo pezzo (o/a/i/e); {e} → e/i
  @m @f @mp @fp   genere e numero del primo pezzo (il «capo»)
  =     il pezzo resta com'è (marchi, nomi propri)
Sono esclusi: categoria 24 (cibi nativi americani), alimenti senza energia o macro, doppioni (stesso nome italiano e
valori quasi uguali). Rank 3: alimenti generici. Non entrano marchi, fast food, ristorazione, piatti pronti e alimenti per l'infanzia USA.
"""
import csv, re, sys
from pathlib import Path

DATA = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_foods import norm  # noqa: E402

sys.path.insert(0, str(Path(__file__).resolve().parent))
from compose_base import split, is_brand  # noqa: E402,F401
from foodnames import name_for  # noqa: E402

LOW_RANK_CATEGORIES = {"3", "21", "22", "25"}  # infanzia, fast food, piatti pronti, ristorazione
SKIP_CATEGORIES = {"24", "26", "27"}


def rd(folder, name):
    with open(Path(folder) / name, newline="", encoding="utf-8") as fh:
        yield from csv.DictReader(fh)


def dictionary():
    d = {}
    for line in (DATA / "foods_parts_it.txt").read_text(encoding="utf-8").splitlines():
        if "|" in line:
            k, v = line.split("|", 1)
            d[k] = v
    return d


def english_vocab(d):
    words = set()
    for k, v in d.items():
        if v != "=" and v != k:
            words.update(w for w in re.findall(r"[a-z]{4,}", k.lower()))
    return words


def main(sr_dir, fo_dir):
    path = DATA / "foods_it.tsv"
    with open(path, newline="", encoding="utf-8") as fh:
        rows = list(csv.DictReader(fh, delimiter="\t", quoting=csv.QUOTE_NONE))
    # Rank 1 e 2: scelti e nominati a mano, non si toccano. Il rank 3 si rigenera da zero a ogni esecuzione.
    manual = [r for r in rows if r["rank"] in ("1", "2")]
    have_ids = {r["fdc_id"] for r in manual}
    taken = {norm(r["it"]) for r in manual}
    d = dictionary()
    vocab = english_vocab(d)

    cands = []
    for folder, only_foundation in ((sr_dir, False), (fo_dir, True)):
        for r in rd(folder, "food.csv"):
            if only_foundation and r["data_type"] != "foundation_food":
                continue
            if r["fdc_id"] in have_ids or r["food_category_id"] in SKIP_CATEGORIES | LOW_RANK_CATEGORIES:
                continue
            cands.append(r)
    wanted = {r["fdc_id"] for r in cands}
    nutr = {}
    for folder in (sr_dir, fo_dir):
        for r in rd(folder, "food_nutrient.csv"):
            if r["fdc_id"] in wanted and r["amount"] and r["nutrient_id"] in ("1008", "2047", "2048", "1003", "1004", "1005"):
                nutr.setdefault(r["fdc_id"], {})[r["nutrient_id"]] = float(r["amount"])

    new, dropped_name, dropped_data, dups = [], 0, 0, 0
    seen = set()
    for r in sorted(cands, key=lambda c: int(c["fdc_id"])):
        n = nutr.get(r["fdc_id"], {})
        kcal = next((n[k] for k in ("1008", "2048", "2047") if k in n), None)
        if kcal is None or any(k not in n for k in ("1003", "1004", "1005")):
            dropped_data += 1
            continue
        if is_brand(r["description"]):
            continue
        it = name_for(r["description"], d, vocab)
        if it is None:
            dropped_name += 1
            continue
        if it.count(",") > 4 or len(it) > 95:  # troppo da tabella: meglio non averla
            dropped_name += 1
            continue
        key = norm(it)
        if key in taken or key in seen:
            dups += 1
            continue
        seen.add(key)
        new.append({"fdc_id": r["fdc_id"], "en": r["description"], "it": it, "rank": "3"})

    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write("fdc_id\ten\tit\trank\talias\n")
        for r in manual:
            fh.write("\t".join([r["fdc_id"], r["en"], r["it"], r["rank"], r.get("alias") or ""]) + "\n")
        for x in new:
            fh.write(f"{x['fdc_id']}\t{x['en']}\t{x['it']}\t{x['rank']}\t\n")
    print(f"manuali {len(manual)}; generici {len(new)}; senza energia/macro {dropped_data}; esclusi dal nome (carni importate, marchi, senza traduzione) {dropped_name}; stesso nome {dups}")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(*sys.argv[1:])
