#!/usr/bin/env python3
"""Nomi inglesi di alimenti ed esercizi del catalogo, per l'app in inglese.

I dati restano in italiano: cambia solo ciò che si legge sullo schermo e che si può cercare.
Scrive apple/App/names_en.json (nome italiano → nome inglese, lo legge L10n), core/src/exercises_names_en.txt
(codice|nome inglese, per la ricerca) e, nel catalogo già costruito
(apple/App/foods.sqlite), la colonna `label_en` e il testo di ricerca. Si può rilanciare: il risultato è lo stesso.

Uso: python3 -I data/scripts/build_names_en.py            (dopo build_foods.py, patch_catalog.py o build_exercises.py)
     python3 -I data/scripts/build_names_en.py --verifica  (non scrive: dice se i file sono da rifare)
"""
import csv, importlib.util, json, re, sqlite3, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
spec = importlib.util.spec_from_file_location("build_foods", HERE / "build_foods.py")
bf = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bf)
OUT = ROOT / "apple" / "App" / "names_en.json"
CORE = ROOT / "core" / "src" / "exercises_names_en.txt"

# Prima parola dei nomi USDA che dice solo il reparto: «Nuts, almonds, oil roasted» → «Almonds, oil roasted».
AISLES = ("Beverages", "Spices", "Snacks", "Candies", "Fish", "Nuts", "Seeds", "Crustaceans", "Mollusks", "Alcoholic beverages",
          "Alcoholic beverage", "Alcoholic Beverage", "Game meat", "Cereals ready-to-eat", "Leavening agents")


def lines(path):
    return [l for l in path.read_text(encoding="utf-8").splitlines() if l.strip() and not l.startswith("#")]


def clean(en):
    """Nome USDA senza le parti che non servono a riconoscere l'alimento."""
    s = re.sub(r"\s*\(Includes foods for USDA's Food Distribution Program\)", "", en)
    s = s.replace(", separable lean and fat", "").replace("separable lean only", "lean only").replace("broilers or fryers, ", "").replace("broiler or fryers, ", "")
    for a in AISLES:
        if s.startswith(a + ", "):
            s = s[len(a) + 2:]
            break
    s = " ".join(s.split())
    return s[:1].upper() + s[1:]


def food_names():
    hand, keys = {}, {}
    for l in lines(bf.DATA / "foods_en.txt"):
        it, en, k = l.split("|")
        if it in hand:
            sys.exit(f"Nome doppio in foods_en.txt: {it}")
        hand[it] = en
        if k:
            keys[it] = [bf.norm(x) for x in k.split(",")]
    with open(bf.DATA / "foods_it.tsv", newline="", encoding="utf-8") as fh:
        usda = [(r["it"], r["en"], r["rank"]) for r in csv.DictReader(fh, delimiter="\t", quoting=csv.QUOTE_NONE)]
    own = [o["name"] for o in bf.own_foods()]
    missing = [it for it, _, rank in usda if rank == "1" and it not in hand] + [n for n in own if n not in hand]
    unknown = set(hand) - {it for it, _, _ in usda} - set(own)
    if missing or unknown:
        sys.exit(f"foods_en.txt: mancano {missing}; non esistono {sorted(unknown)}")
    short = [clean(en) for it, en, _ in usda if it not in hand]
    names = dict(hand)
    for it, en, _ in usda:
        if it not in hand:
            c = clean(en)
            names[it] = c if short.count(c) == 1 else re.sub(r"\s+", " ", en)
    return names, keys


def exercise_names():
    hand = dict(l.split("|") for l in lines(bf.DATA / "exercises_en.txt"))
    source = {f[1]: f[0] for f in (l.split("|") for l in lines(bf.DATA / "exercises_it.txt")) if f[1]}
    names, codes = {}, []
    for file in ("exercises_it.txt", "exercises_ext_it.txt"):
        for l in lines(ROOT / "core" / "src" / file):
            if l.startswith("="):
                continue
            code, it = l.split("|")[:2]
            en = hand.pop(code, None) or source.get(it)
            if not en:
                sys.exit(f"Esercizio senza nome inglese: {code} ({it})")
            names[it] = en
            codes.append(f"{code}|{en}")
    if hand:
        sys.exit(f"exercises_en.txt: codici che non esistono {sorted(hand)}")
    head = "# GENERATO da data/scripts/build_names_en.py: non modificare a mano. Colonne: codice|nome inglese\n"
    return names, head + "\n".join(codes) + "\n"


def main(check):
    foods, keys = food_names()
    exercises, codes = exercise_names()
    words = dict(l.split("|") for l in lines(bf.DATA / "words_en.txt"))
    clash = {n for a, b in ((foods, exercises), (foods, words), (exercises, words)) for n in a.keys() & b.keys() if a[n] != b[n]}
    names = foods | exercises | words
    # L'app può passare due volte dalla traduzione: un nome inglese non deve essere anche un nome italiano con un'altra traduzione.
    again = {(it, en, names[en]) for it, en in names.items() if en in names and names[en] != en}
    if clash or again:
        sys.exit(f"Nomi in conflitto: {sorted(clash)} {sorted(again)}")
    text = json.dumps({k: v for k, v in sorted(names.items()) if k != v}, ensure_ascii=False, indent=0) + "\n"

    db = sqlite3.connect(f"file:{bf.BUNDLE}?mode={'ro' if check else 'rw'}", uri=True)
    columns = [r[1] for r in db.execute("PRAGMA table_info(catalog)")]
    has = "norm_en" in columns
    if check:
        ok = OUT.exists() and OUT.read_text(encoding="utf-8") == text and CORE.read_text(encoding="utf-8") == codes and has and all(foods.get(n) == l for n, l in db.execute("SELECT name, label_en FROM catalog"))
        sys.exit(0 if ok else "Nomi inglesi da rifare: python3 -I data/scripts/build_names_en.py")
    OUT.write_text(text, encoding="utf-8")
    CORE.write_text(codes, encoding="utf-8")
    for col in ("label_en", "norm_en"):  # il nome che si legge e la sua forma per la ricerca
        if col not in columns:
            db.execute(f"ALTER TABLE catalog ADD COLUMN {col} TEXT NOT NULL DEFAULT ''")
    with open(bf.DATA / "foods_it.tsv", newline="", encoding="utf-8") as fh:
        alias = {r["it"]: r["alias"] or "" for r in csv.DictReader(fh, delimiter="\t", quoting=csv.QUOTE_NONE)}
    own_alias = {o["name"]: o["alias"] for o in bf.own_foods()}
    # Il testo di ricerca (FTS senza contenuto) si rifà tutto: com'era alla costruzione, più il nome e le chiavi inglesi.
    db.execute("INSERT INTO catalog_fts (catalog_fts) VALUES ('delete-all')")
    for fid, name, en, old in db.execute("SELECT id, name, name_en, keys FROM catalog ORDER BY id").fetchall():
        k = [x for x in old.split("|") if x] + [x for x in keys.get(name, []) if x not in old.split("|")]
        it = name + (" uova" if fid < bf.OWN_BASE and "uovo" in bf.norm(name).split() else "")
        it += " " + (alias.get(name, "") if fid < bf.OWN_BASE else own_alias.get(name, "")) + " " + " ".join(k)
        db.execute("UPDATE catalog SET label_en = ?, norm_en = ?, keys = ? WHERE id = ?", (foods[name], bf.norm(foods[name]), "|".join(k), fid))
        db.execute("INSERT INTO catalog_fts (rowid, name, name_en) VALUES (?,?,?)", (fid, " ".join(it.split()), (foods[name] + " " + en).strip()))
    db.execute("INSERT INTO catalog_fts (catalog_fts) VALUES ('optimize')")
    db.commit()
    db.execute("VACUUM")
    print(f"nomi inglesi: {len(foods)} alimenti, {len(exercises)} esercizi")


if __name__ == "__main__":
    main("--verifica" in sys.argv[1:])
