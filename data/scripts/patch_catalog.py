#!/usr/bin/env python3
"""Aggiunge al catalogo già costruito (apple/App/foods.sqlite) le schede nuove di data/foods_own_it.txt e le chiavi di ricerca,
senza rifare tutto da USDA (non servono i CSV). Si può rilanciare: ciò che c'è già non si duplica.

Uso: python3 -I data/scripts/patch_catalog.py
Per una ricostruzione completa resta valido build_foods.py, che fa le stesse cose.
"""
import importlib.util, sqlite3, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("build_foods", HERE / "build_foods.py")
bf = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bf)


def main():
    db = sqlite3.connect(bf.BUNDLE)
    have = {r[0] for r in db.execute("SELECT id FROM catalog")}
    names = {r[0] for r in db.execute("SELECT norm FROM catalog")}
    added = 0
    for o in bf.own_foods():
        key = bf.norm(o["name"])
        if o["id"] in have:
            continue
        if key in names:
            continue  # come in build_foods.py: se il nome c'è già (voce USDA scelta a mano) la scheda propria non entra
        db.execute("INSERT INTO catalog (id,name,name_en,norm,category,source,kcal,protein,carbs,fat,fiber,sugar,saturated,salt,portion_g,portion_name,portions,rank) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", (
            o["id"], o["name"], "", key, o["category"], o["source"], o["kcal"], o["protein"], o["carbs"], o["fat"], o["fiber"], o["sugar"],
            o["saturated"], o["salt"], o["portion_g"], o["portion_name"], "[]", 1))
        db.execute("INSERT INTO catalog_fts (rowid, name, name_en) VALUES (?,?,?)", (o["id"], o["name"] + " " + o["alias"] + " " + o["keys"].replace("|", " "), ""))
        added += 1
    bf.apply_keys(db)
    db.execute("INSERT INTO catalog_fts (catalog_fts) VALUES ('optimize')")
    db.commit()
    db.execute("VACUUM")
    n = db.execute("SELECT COUNT(*) FROM catalog").fetchone()[0]
    print(f"schede aggiunte: {added}; alimenti nel catalogo: {n}")


if __name__ == "__main__":
    main()
