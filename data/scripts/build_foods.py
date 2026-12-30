#!/usr/bin/env python3
"""Genera il catalogo alimenti offline da USDA FoodData Central (CC0).

Uso (i CSV scaricati sono dati non fidati: eseguire con -I):
  python3 -I data/scripts/build_foods.py <cartella SR Legacy> <cartella Foundation>

Quali alimenti entrano e come si chiamano lo decide solo data/foods_it.tsv
(fdc_id, nome USDA, nome italiano, rank: 1 = alimento di uso comune, 2 = comune ma meno, 3 = generico, 4 = marchi,
fast food, ristorazione, piatti pronti e alimenti per l'infanzia; alias facoltativo: parole in più per la ricerca,
non visibili). Le righe nuove le propone compose_foods_it.py partendo da SR Legacy e Foundation (USDA, CC0).
Scrive data/foods.sqlite (non versionato) e la copia nel bundle, apple/App/foods.sqlite.
"""
import csv, json, shutil, sqlite3, sys, unicodedata, zlib
from pathlib import Path

DATA = Path(__file__).resolve().parent.parent
OUT = DATA / "foods.sqlite"
BUNDLE = DATA.parent / "apple" / "App" / "foods.sqlite"

CATEGORIES = {"1": "Latticini e uova", "2": "Spezie ed erbe", "4": "Oli e grassi", "5": "Pollame", "6": "Zuppe e salse",
    "7": "Salumi e insaccati", "8": "Cereali da colazione", "9": "Frutta", "10": "Maiale", "11": "Verdure", "12": "Frutta secca e semi",
    "13": "Manzo", "14": "Bevande", "15": "Pesce", "16": "Legumi", "17": "Agnello, vitello e selvaggina", "18": "Prodotti da forno",
    "19": "Dolci", "20": "Cereali e pasta", "23": "Snack",
    "3": "Alimenti per l'infanzia", "21": "Fast food", "22": "Piatti pronti", "25": "Ristorazione"}

# Porzioni in ordine di preferenza: prima parola della descrizione USDA → nome italiano. Once, libbre e «serving» si scartano.
PORTIONS = [("medium", "pezzo medio"), ("fruit", "frutto"), ("piece", "pezzo"), ("slice", "fetta"), ("fillet", "filetto"),
    ("breast", "petto"), ("thigh", "sovracoscia"), ("drumstick", "fuso"), ("leg", "coscia"), ("steak", "bistecca"), ("chop", "braciola"),
    ("patty", "hamburger"), ("link", "salsiccia"), ("large", "pezzo grande"), ("small", "pezzo piccolo"), ("bar", "barretta"),
    ("cookie", "biscotto"), ("cracker", "cracker"), ("roll", "panino"), ("croissant", "croissant"), ("doughnut", "ciambella"),
    ("pancake", "pancake"), ("waffle", "waffle"), ("tortilla", "tortilla"), ("pita", "pita"), ("container", "vasetto"),
    ("can", "lattina"), ("stalk", "gambo"), ("ear", "pannocchia"), ("leaf", "foglia"), ("tbsp", "cucchiaio"),
    ("tablespoon", "cucchiaio"), ("tsp", "cucchiaino")]  # niente tazze né once: unità poco italiane

SMALL = {"cucchiaio", "cucchiaino", "biscotto", "cracker", "foglia", "fetta"}

# Porzione proposta per categoria (grammi); dove manca, 100 g. Valori di comodo, non raccomandazioni.
STANDARD = {"Oli e grassi": 10, "Spezie ed erbe": 2, "Frutta secca e semi": 30, "Dolci": 30, "Snack": 30,
    "Cereali da colazione": 40, "Salumi e insaccati": 50, "Bevande": 200, "Alimenti per l'infanzia": 100,
    "Fast food": 150, "Piatti pronti": 250, "Ristorazione": 250}
# Nome della porzione di categoria, dove ne esiste uno più naturale di «porzione».
STANDARD_NAME = {"Oli e grassi": "cucchiaio", "Spezie ed erbe": "cucchiaino", "Frutta secca e semi": "manciata", "Bevande": "bicchiere"}


OVERRIDES = [
    (lambda w: "polvere" in w and "proteine" in w, 30),
    (lambda w: "polvere" in w and ("caffe" in w or "solubile" in w or "stevia" in w), 2),
    (lambda w: "polvere" in w and "latte" in w, 25),
    (lambda w: "preparato" in w and "cioccolata" in w, 25),
    (lambda w: "gelatina" in w and "polvere" in w, 10),
    (lambda w: "condensato" in w or "evaporato" in w, 30),
    (lambda w: "espresso" in w, 30),
    (lambda w: w[0] in ("superalcolici", "distillati", "rum", "vodka", "whisky", "liquore"), 40),
    (lambda w: w[0] in ("vino", "sake"), 125),
]


def default_portion(name, category, ps):
    """La porzione USDA vale solo per unità naturali e in scala (frutto, uovo, vasetto, cucchiaio);
    pezzi, fette, tazze e tagli interi lasciano il posto alla porzione di categoria."""
    g = dict((p, v[1]) for p, v in ps)
    words = norm(name).split()
    natural = []
    if category in ("Frutta", "Verdure"):
        natural = [("pezzo medio", 30, 250), ("frutto", 30, 250)]
    elif category == "Latticini e uova":
        natural = [("vasetto", 100, 200)]
        if words[0] in ("uovo", "uova"):
            natural = [("pezzo grande", 35, 80), ("pezzo medio", 35, 80)]
    elif category in ("Oli e grassi", "Dolci"):
        natural = [("cucchiaio", 8, 25)]
    for unit, low, high in natural:
        if low <= g.get(unit, 0) <= high:
            return g[unit], unit
    grams = STANDARD.get(category)
    if category == "Cereali e pasta" and words[-1] in ("crudo", "cruda", "crudi", "crude", "secchi"):
        grams = 80
    if category == "Latticini e uova" and words[0] in ("latte", "latticello"):
        grams = 200
    # Polveri, concentrati e alcolici: una porzione da bicchiere sarebbe fuori scala.
    for test, value in OVERRIDES:
        if test(words):
            grams = value
            break
    return (grams, STANDARD_NAME.get(category, "porzione") if grams == STANDARD.get(category) else "porzione") if grams else (None, None)


def norm(s):
    s = unicodedata.normalize("NFKD", s.lower())
    return " ".join("".join(c if c.isalnum() else " " for c in s if not unicodedata.combining(c)).split())


OWN_SOURCE = "WellCraft, stima indicativa (non verificata su etichette)"
OWN_SOURCE_LABELS = "WellCraft, media delle etichette di {n} produttori (lette il {date}), indicativa"
OWN_BASE = 9_000_000  # id delle schede nostre: 9.000.000 + CRC del nome, stabili anche se si aggiungono voci


def label_sources():
    """nome → (n. produttori, data più recente) dalle righe di data/foods_own_sources_it.txt."""
    path = DATA / "foods_own_sources_it.txt"
    by = {}
    if path.exists():
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.strip() and not line.startswith("#"):
                f = line.split("|")
                by.setdefault(f[0], []).append((f[1], f[3]))
    return {k: (len({p for p, _ in v}), max(d for _, d in v)) for k, v in by.items()}


def own_foods():
    """Schede italiane scritte da WellCraft (data/foods_own_it.txt), alimenti che USDA non ha."""
    out, labels = [], label_sources()
    for line in (DATA / "foods_own_it.txt").read_text(encoding="utf-8").splitlines():
        if not line.strip() or line.startswith("#"):
            continue
        f = line.split("|")
        if len(f) != 12:
            sys.exit(f"Scheda con colonne sbagliate: {line}")
        name, cat = f[0], f[1]
        alias, _, keys = f[11].partition(" # ")
        p, c, fa, fib, sug, sat, salt, grams = (float(x) for x in f[2:10])
        kcal = round(4 * p + 4 * c + 9 * fa + 2 * fib)
        out.append({"id": OWN_BASE + zlib.crc32(name.encode()) % 900_000, "name": name, "category": cat, "kcal": kcal, "protein": p,
            "carbs": c, "fat": fa, "fiber": fib, "sugar": sug, "saturated": sat, "salt": salt, "portion_g": grams, "portion_name": f[10], "alias": alias.strip(), "keys": "|".join(norm(k) for k in keys.split(",") if k.strip()),
            "source": OWN_SOURCE_LABELS.format(n=labels[name][0], date=labels[name][1]) if name in labels and labels[name][0] >= 2 else OWN_SOURCE})
    ids = [o["id"] for o in out]
    if len(set(ids)) != len(ids) or len({norm(o["name"]) for o in out}) != len(out):
        sys.exit("Schede proprie con id o nome doppio")
    return out


def apply_keys(db):
    """Colonna `keys`: i nomi esatti con cui si cerca un alimento, separati da «|» (vengono per primi nella ricerca).
    Vengono dalle schede proprie (dopo « # » nell'ultima colonna) e da data/foods_keys_it.txt (alimenti già nel catalogo)."""
    if "keys" not in [r[1] for r in db.execute("PRAGMA table_info(catalog)")]:
        db.execute("ALTER TABLE catalog ADD COLUMN keys TEXT NOT NULL DEFAULT ''")
    for o in own_foods():
        if o["keys"]:
            db.execute("UPDATE catalog SET keys = ? WHERE id = ?", (o["keys"], o["id"]))  # già nel testo di ricerca dall'inserimento
    with open(DATA / "foods_it.tsv", newline="", encoding="utf-8") as fh:
        alias = {int(r["fdc_id"]): r["alias"] for r in csv.DictReader(fh, delimiter="\t", quoting=csv.QUOTE_NONE)}
    for line in (DATA / "foods_keys_it.txt").read_text(encoding="utf-8").splitlines():
        if line.strip() and not line.startswith("#"):
            f = line.split("|")
            row = db.execute("SELECT id, name, name_en, keys FROM catalog WHERE name = ?", (f[0],)).fetchall()
            if len(row) != 1:
                sys.exit(f"Chiave per un alimento che non c'è (o doppio): {f[0]}")
            fid, name, en, old = row[0]
            if fid not in alias:
                sys.exit(f"Chiavi solo per voci USDA di foods_it.tsv: {f[0]}")
            keys = "|".join(norm(k) for k in f[1:])
            # Il testo di ricerca (FTS senza contenuto) si rifà com'era alla costruzione, più le chiavi.
            base = name + (" uova" if "uovo" in norm(name).split() else "") + (" " + alias[fid] if alias[fid] else "")
            if old != keys:
                db.execute("INSERT INTO catalog_fts (catalog_fts, rowid, name, name_en) VALUES ('delete', ?, ?, ?)", (fid, base + (" " + old.replace("|", " ") if old else ""), en))
                db.execute("INSERT INTO catalog_fts (rowid, name, name_en) VALUES (?,?,?)", (fid, base + " " + keys.replace("|", " "), en))
                db.execute("UPDATE catalog SET keys = ? WHERE id = ?", (keys, fid))


def read(folder, name):
    with open(Path(folder) / name, newline="", encoding="utf-8") as fh:
        yield from csv.DictReader(fh)


def main(folders):
    with open(DATA / "foods_it.tsv", newline="", encoding="utf-8") as fh:
        wanted = {r["fdc_id"]: r for r in csv.DictReader(fh, delimiter="\t", quoting=csv.QUOTE_NONE)}
    names = [norm(r["it"]) for r in wanted.values()]
    dup = sorted({n for n in names if names.count(n) > 1})
    if dup:
        sys.exit(f"Nomi italiani doppi: {dup}")

    foods, nutrients, portions = {}, {}, {}
    for d in folders:
        for r in read(d, "food.csv"):
            if r["fdc_id"] in wanted:
                foods[r["fdc_id"]] = (r["food_category_id"], r["description"])
        for r in read(d, "food_nutrient.csv"):
            if r["fdc_id"] in wanted and r["amount"]:
                nutrients.setdefault(r["fdc_id"], {})[r["nutrient_id"]] = float(r["amount"])
        units = {r["id"]: r["name"] for r in read(d, "measure_unit.csv")}
        for r in read(d, "food_portion.csv"):
            if r["fdc_id"] not in wanted or not r["gram_weight"]:
                continue
            unit = units.get(r["measure_unit_id"], "")
            text = " ".join(x for x in (unit if unit != "undetermined" else "", r["modifier"], r["portion_description"]) if x).lower()
            word = text.replace(",", " ").split(" ")[0] if text else ""
            for rank, (key, it) in enumerate(PORTIONS):
                if word in (key, key + "s"):
                    amount = float(r["amount"] or 1) or 1.0
                    grams = round(float(r["gram_weight"]) / amount, 1)
                    # Sotto i 10 g solo le unità che lo sono davvero (cucchiai, biscotti): il resto confonde.
                    if (10 if it not in SMALL else 0) < grams <= 1000:
                        portions.setdefault(r["fdc_id"], {}).setdefault(it, (rank, grams))
                    break

    missing = sorted(set(wanted) - set(foods))
    if missing:
        sys.exit(f"fdc_id assenti dai CSV: {missing}")

    OUT.unlink(missing_ok=True)
    db = sqlite3.connect(OUT)
    db.executescript("""
        CREATE TABLE catalog (id INTEGER PRIMARY KEY, name TEXT NOT NULL, name_en TEXT NOT NULL, norm TEXT NOT NULL,
            category TEXT NOT NULL, source TEXT NOT NULL, kcal REAL NOT NULL, protein REAL NOT NULL, carbs REAL NOT NULL, fat REAL NOT NULL,
            fiber REAL, sugar REAL, saturated REAL, salt REAL, portion_g REAL, portion_name TEXT, portions TEXT NOT NULL, rank INTEGER NOT NULL);
        CREATE VIRTUAL TABLE catalog_fts USING fts5(name, name_en, content='', tokenize='unicode61 remove_diacritics 2', prefix='1 2 3');
    """)
    skipped = []
    for fid in sorted(wanted, key=int):
        w, (cat, en), n = wanted[fid], foods[fid], nutrients.get(fid, {})
        # Energia: 1008; nei Foundation spesso solo le righe Atwater (specifiche, poi generali).
        kcal = next((n[k] for k in ("1008", "2048", "2047") if k in n), None)
        if kcal is None or any(k not in n for k in ("1003", "1004", "1005")):
            skipped.append(f"{fid} {w['it']}")
            continue
        r = lambda x: None if x is None else round(max(x, 0.0), 2)
        sodium = n.get("1093")
        ps = sorted(portions.get(fid, {}).items(), key=lambda p: p[1][0])
        db.execute("INSERT INTO catalog VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", (
            int(fid), w["it"], en, norm(w["it"]), CATEGORIES.get(cat, "Altro"), "USDA FoodData Central (CC0)",
            r(kcal), r(n["1003"]), r(n["1005"]), r(n["1004"]), r(n.get("1079")), r(n.get("2000", n.get("1063"))), r(n.get("1258")),
            None if sodium is None else round(sodium * 2.5 / 1000, 3),
            *default_portion(w["it"], CATEGORIES.get(cat, "Altro"), ps),
            json.dumps([{"name": p, "grams": v[1]} for p, v in ps[:4]], ensure_ascii=False), int(w["rank"])))
        db.execute("INSERT INTO catalog_fts (rowid, name, name_en) VALUES (?,?,?)", (int(fid), w["it"] + (" uova" if "uovo" in norm(w["it"]).split() else "") + (" " + w["alias"] if w.get("alias") else ""), en))
    usda_names = {norm(w["it"]): (fid, w["rank"]) for fid, w in wanted.items()}
    added = 0
    for o in own_foods():
        key = norm(o["name"])
        if key in usda_names:
            fid, rank = usda_names[key]
            if rank in ("1", "2"):
                print(f"  scheda propria saltata, esiste a mano in USDA: {o['name']}")
                continue
            db.execute("DELETE FROM catalog WHERE id = ?", (int(fid),))
            db.execute("INSERT INTO catalog_fts (catalog_fts, rowid, name, name_en) VALUES ('delete', ?, ?, ?)", (int(fid), wanted[fid]["it"], foods[fid][1]))
        db.execute("INSERT INTO catalog VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", (
            o["id"], o["name"], "", key, o["category"], o["source"], o["kcal"], o["protein"], o["carbs"], o["fat"], o["fiber"], o["sugar"],
            o["saturated"], o["salt"], o["portion_g"], o["portion_name"], "[]", 1))
        db.execute("INSERT INTO catalog_fts (rowid, name, name_en) VALUES (?,?,?)", (o["id"], o["name"] + " " + o["alias"] + " " + o["keys"].replace("|", " "), ""))
        added += 1
    print(f"schede italiane proprie: {added}")
    apply_keys(db)
    db.execute("INSERT INTO catalog_fts (catalog_fts) VALUES ('optimize')")
    db.commit()
    db.execute("VACUUM")
    count = db.execute("SELECT COUNT(*) FROM catalog").fetchone()[0]
    db.close()
    shutil.copyfile(OUT, BUNDLE)
    print(f"{count} alimenti, {OUT.stat().st_size / 1e6:.2f} MB. Saltati senza energia o macro: {len(skipped)}")
    for s in skipped:
        print("  ", s)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1:])
