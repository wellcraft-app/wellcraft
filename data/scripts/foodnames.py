"""Nomi italiani in ordine naturale per gli alimenti USDA (giro di qualità, 9-12-2026).

name_for(desc, dizionario, vocabolario) → nome italiano, oppure None se la voce non deve entrare
(tagli importati, stagionati, marchi con parole inglesi, pezzi senza traduzione).
Le carni (manzo, maiale, agnello, vitello) si compongono dai campi: «Bistecca di fesa di manzo, solo magro, alla griglia».
Per tutto il resto resta l'ordine USDA, ripulito da gergo da tabella e da cotture ripetute.
"""
import re
from compose_base import split, PAREN, is_brand, agree, strip_marker

MEATS = {"Beef": ("manzo", "m"), "Pork": ("maiale", "m"), "Lamb": ("agnello", "m"), "Veal": ("vitello", "m")}
# Voci di carne che non entrano: importate, stagionate o speciali, o con dettagli da macelleria industriale.
MEAT_DROP = {"imported", "cured", "composite of trimmed retail cuts", "Wagyu", "grass-fed", "Denver Cut", "with added solution",
    "with added solution cooked", "New Zealand", "Australian", "carcass", "enhanced", "pickled pork hocks", "oriental style",
    "dehydrated", "retail cuts", "unspecified fat content", "bacon", "bologna", "canned", "rendered fat", "link/patty",
    "brown and serve", "reduced sodium", "reduced fat", "flaked", "chopped", "formed and thinly sliced", "unprepared",
    "composite of trimmed leg", "composite of separable fat", "breakfast strips", "frozen", "heated", "unheated"}
MEAT_NOISE = {"boneless", "bone-in", "fresh", "choice", "select", "prime", "all grades", "lip-on", "lip off", "whole", "separable fat",
    "separable lean and fat", "separable lean only", "boneless separable lean only", "separable lean and fat only", "lean only",
    "boneless separable lean and fat", "drained", "with salt", "without salt", "frenched", "fast roasted", "fast fried", "with added solution"}
COOK = {"raw": "crud{o}", "braised": "brasat{o}", "roasted": "arrosto", "cooked-roasted": "arrosto", "broiled": "alla griglia",
    "grilled": "alla griglia", "pan-fried": "in padella", "pan-broil": "in padella", "pan-broiled": "in padella",
    "simmered": "lessat{o}", "boiled": "bollit{o}", "stewed": "in umido"}
# Pezzi troppo generici da soli: si uniscono al pezzo precedente («bistecca» + «fesa» → «bistecca di fesa»).
GENERIC_CUT = {"steak", "roast", "chop", "chops", "slice", "filet", "(chops)", "(roasts)", "(steaks)", "steak/roast", "tip"}
ORGANS = {"liver": "Fegato", "heart": "Cuore", "tongue": "Lingua", "brain": "Cervella", "kidneys": "Rognoni", "kidney": "Rognone",
    "lungs": "Polmoni", "spleen": "Milza", "tripe": "Trippa", "pancreas": "Pancreas", "thymus": "Animelle", "testes": "Testicoli",
    "stomach": "Stomaco"}
FEM_E = {"noce", "coste", "costine", "costolette", "braciole", "puntine", "cosce"}

MODS = {"not breaded": "non impanat{o}", "breaded": "impanat{o}"}
SPECIAL_CUTS = {"cubed for stew (leg and shoulder)": "Spezzatino", "cubed for stew or kabob (leg and shoulder)": "Spezzatino"}
LEAN_PCT = re.compile(r"^(\d+)% lean( meat)? ?/ ?(\d+)% fat$")


def tr(part, d):
    """Traduzione di un pezzo senza marcatori di genere; None se manca."""
    t = d.get(part)
    if t is None:
        return None
    return strip_marker(t)


def gender_of(noun):
    w = noun.split()[0].lower()
    if w in FEM_E:
        return "f", 1 if w.endswith("e") and w not in {"noce"} else 0
    if w.endswith("a"):
        return "f", 0
    if w.endswith("i"):
        return "m", 1
    if w.endswith("e"):
        return "f", 1
    return "m", 0


def meat(parts, d):
    animal_it, _ = MEATS[parts[0]]
    rest = parts[1:]
    if any(p in MEAT_DROP or p.startswith("composite") for p in rest):
        return None
    lean = None
    cooks, chain, pct, mods = [], [], None, []
    for p in rest:
        if p == "separable lean only" or p == "boneless separable lean only" or p == "lean only":
            lean = "solo magro"
        elif p == "separable fat":
            lean = "solo grasso"
        elif re.match(r'^trimmed to', p) or p in MEAT_NOISE:
            continue
        elif p in COOK:
            cooks.append(COOK[p])
        elif p == "cooked":
            cooks.append("cott{o}")
        elif LEAN_PCT.match(p):
            m = LEAN_PCT.match(p)
            pct = f"{m.group(1)}% magro, {m.group(3)}% grasso"
        elif p.startswith("small end") or p.startswith("large end") or p.startswith("whole"):
            continue
        elif p in MODS:
            mods.append(MODS[p])
        else:
            chain.append(p)
    # Abats: «Fegato di manzo».
    if "variety meats and by-products" in chain:
        organ = [ORGANS[p] for p in chain if p in ORGANS]
        if not organ:
            return None
        cut_it, g, n = organ[0], *gender_of(organ[0])
        chain = []
    elif not chain:
        return None
    else:
        names = []
        for p in chain:
            t = SPECIAL_CUTS.get(p) or tr(p, d)
            if t is None:
                return None
            names.append((p, t.lower() if not p[:1].isupper() else t))
        if chain[0] == "ground":
            cut_it = "Macinato"
        else:
            last_p, last_t = names[-1]
            if last_p in GENERIC_CUT and len(names) > 1:
                cut_it = f"{last_t} di {names[-2][1]}"
            else:
                cut_it = last_t
            cut_it = cut_it[:1].upper() + cut_it[1:]
        cut_it = re.sub(r"\s*\([^)]*\)", "", cut_it).strip()
        g, n = gender_of(cut_it)
    cut_it = agree(cut_it, g, n)
    name = f"{cut_it} di {animal_it}"
    if pct:
        name += f" ({pct})"
    out = [name]
    if lean:
        out.append(lean)
    out += [agree(m, g, n) for m in mods]
    if cooks:
        # cotto + metodo → solo il metodo; se c'è solo «cotto» resta.
        specific = [c for c in cooks if c != "cott{o}"] or cooks
        phrase = agree(specific[0], g, n)
        out.append("al forno" if phrase == "arrosto" and cut_it.lower().startswith("arrosto") else phrase)
    return ", ".join(out)


DROP_PARTS = {"commercially prepared", "enriched", "unenriched", "regular", "all varieties", "all commercial varieties",
    "year round average", "drained", "NFS", "unspecified", "generic", "type of kernels unspecified", "not specified"}
GENERIC_HEADS = {"Beverages", "Snacks", "Nuts", "Seeds", "Spices", "Candies", "Cereals", "Cereals ready-to-eat", "Fish", "Alcoholic beverage"}
CONTAINS_COOK = {"boiled", "braised", "roasted", "baked", "fried", "broiled", "grilled", "steamed", "stewed", "simmered", "microwaved"}


def generic(parts, d, vocab):
    keep = [p for p in parts]
    # «cooked, boiled, drained» → «boiled»; «cooked, roasted» → «roasted».
    low = [p.lower() for p in keep]
    if "cooked" in low and any(c in low for c in CONTAINS_COOK):
        keep = [p for p in keep if p.lower() != "cooked"]
        if "boiled" in low:
            keep = [p for p in keep if p.lower() != "drained"]
    keep = [p for i, p in enumerate(keep) if i == 0 or (p not in DROP_PARTS and not p.startswith("("))]
    if len(keep) > 1 and keep[0] in GENERIC_HEADS:
        keep = keep[1:]
    return keep


_GENDERS = {}
M_E = {"latte", "pane", "sale", "caffè", "miele", "burro", "tè", "succo", "olio", "frutto"}


def infer_gender(t, d):
    """Genere e numero del primo nome quando il dizionario non li dà: prima dagli altri nomi marcati, poi dalla desinenza."""
    if not _GENDERS:
        for v in d.values():
            m = re.search(r"@(m|f)(p?)\s*$", v)
            if m:
                w = re.sub(r"\s*@.*$", "", v).split()[0].lower()
                _GENDERS.setdefault(w, (m.group(1), int(bool(m.group(2)))))
    w = t.split()[0].lower().strip(",")
    if w in _GENDERS:
        return _GENDERS[w]
    if w.endswith("a"):
        return "f", 0
    if w.endswith("o"):
        return "m", 0
    if w.endswith("i"):
        return "m", 1
    if w in M_E:
        return "m", 0
    if w.endswith("e"):
        return "f", 1
    return "m", 0


def name_for(desc, d, vocab):
    parts = split(PAREN.sub("", desc).strip())
    if not parts:
        return None
    if parts[0] in MEATS:
        return meat(parts, d)
    parts = generic(parts, d, vocab)
    out, gender, plural, adj = [], "m", 0, []
    for i, p in enumerate(parts):
        copied = False
        if p in d:
            t = d[p]
        elif is_brand(p):
            t = "="
        else:
            return None
        if t == "=":
            return None  # «=» nel dizionario vuol dire marchio o nome proprio: i marchi non entrano più
        t, g, pl = strip_marker(t, True)
        adj.append("{" in t and " " not in t.strip())
        if i == 0:
            gender, plural = (g, pl) if g else infer_gender(t, d)
        if i > 0 and not copied and p[:1].isupper() and t[:1].isupper() and t[1:2].islower() and t not in KEEP_CASE:
            t = t[0].lower() + t[1:]
        out.append(t.strip())
    # «Condimento per insalata, condimento caesar»: il nome del gruppo si ripete, basta il secondo.
    if len(out) > 1 and out[0].split()[0].lower() == out[1].split()[0].lower() and out[0].split()[0].lower() in {"condimento", "salsa", "zuppa", "budino", "torta", "biscotti", "cracker"}:
        out, adj = out[1:], adj[1:]
    out = [agree(x, gender, plural) for x in out]
    # Aggettivi singoli subito dopo il nome restano attaccati («Cavolo rosso bollito, con sale»).
    name, joined = out[0], True
    for x, is_adj in zip(out[1:], adj[1:]):
        if joined and is_adj:
            name += " " + x
        else:
            joined = False
            name += ", " + x
    return name[:1].upper() + name[1:]


KEEP_CASE = {"Nuova Zelanda", "Stato di New York", "California e Arizona", "Virginia", "Florida", "Groenlandia"}
