#!/usr/bin/env python3
"""Controllo localizzazione WellCraft (senza Xcode).

Lingue nel pacchetto: it (sorgente) ed en. Le altre otto stanno in
apple/Localizzazioni-in-attesa (fuori da ogni gruppo sincronizzato, quindi fuori dal bundle).

Cosa verifica
1. Cataloghi attivi (apple/App/Localizable.xcstrings, InfoPlist.xcstrings,
   apple/LiveActivity/Localizable.xcstrings): solo it ed en, ogni chiave ha en,
   segnaposto coerenti con la chiave, plurali con le categorie CLDR di it/en, nessun valore vuoto.
2. Catalogo in attesa: 10 lingue per chiave, come prima, e fuori dal pacchetto.
3. Nessun secondo catalogo in mac/App (duplicherebbe nel bundle Desk).
4. Residui italiani nel codice Swift: ogni letterale che sembra italiano deve avere una chiave
   nel catalogo (le interpolazioni valgono come %@/%lld) oppure stare in
   scripts/localizzazione-ammessi.txt. Il controllo legge il codice: una chiave mancante qui
   è un errore, non una sorpresa a runtime.

Uso: python3 scripts/controllo-localizzazione.py [--strict] [--tutto] [--elenco]
  --strict  fallisce anche se restano stringhe needs_review (gate di rilascio)
  --tutto   i residui di Salute, Psiche e Desk diventano errori (di norma sono avvisi)
  --elenco  stampa ogni residuo (file:riga chiave)
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
import testi_swift as T  # noqa: E402

ACTIVE = [ROOT / "apple/App/Localizable.xcstrings", ROOT / "apple/App/InfoPlist.xcstrings",
          ROOT / "apple/LiveActivity/Localizable.xcstrings"]
PENDING = ROOT / "apple/Localizzazioni-in-attesa/Localizable.xcstrings"
FORBIDDEN = [ROOT / "mac/App/Localizable.xcstrings", ROOT / "mac/App/L10n.swift"]
BUNDLED_DIRS = ["apple/App", "apple/LiveActivity", "apple/Shared", "mac/App"]
ALLOWED = ROOT / "scripts/localizzazione-ammessi.txt"
REASONS = "apple/App/ProgressReasons.swift"
SHIPPED = ["it", "en"]
ALL_LANGS = ["it", "en", "de", "fr", "es", "pl", "nl", "ro", "pt", "el"]
PLURAL_CATS = {
    "it": {"one", "many", "other"}, "en": {"one", "other"},
    "de": {"one", "other"}, "fr": {"one", "many", "other"},
    "es": {"one", "many", "other"}, "pl": {"one", "few", "many", "other"},
    "nl": {"one", "other"}, "ro": {"one", "few", "other"},
    "pt": {"one", "many", "other"}, "el": {"one", "other"},
}
PH = r"%(?:\d+\$)?(?:lld|ld|d|u|lf|f|@|s)"
PLACEHOLDER = re.compile(PH)
STATES = {"translated", "needs_review", "new"}
DOTTED = re.compile(r"^[a-z][a-z0-9_]*(\.[a-z0-9_]+)+$")


def flat(loc):
    """Una frase con più valori (`substitutions`) come se fosse intera, una per categoria: «%#@n1@ · %2$@» → «%lld serie · %@»."""
    subs = loc.get("substitutions")
    if not subs: return loc
    text, cats = loc["stringUnit"]["value"], {}
    for cat in next(iter(subs.values()))["variations"]["plural"]:
        v = text
        for name, x in subs.items():
            v = v.replace(f"%#@{name}@", x["variations"]["plural"][cat]["stringUnit"]["value"].replace("%arg", "%" + x["formatSpecifier"]))
        cats[cat] = {"stringUnit": {"state": loc["stringUnit"]["state"], "value": re.sub(r"%\d+\$", "%", v)}}
    return {"variations": {"plural": cats}}


def units(loc):
    """(categoria|None, stato, valore) per una localizzazione xcstrings."""
    loc = flat(loc)
    if "stringUnit" in loc:
        u = loc["stringUnit"]
        yield None, u.get("state"), u.get("value", "")
    for cat, var in loc.get("variations", {}).get("plural", {}).items():
        u = var["stringUnit"]
        yield cat, u.get("state"), u.get("value", "")


def in_order(key, value):
    """I segnaposto del valore. Se sono tutti numerati («%2$@ … %1$@») e la chiave no, valgono come quelli della
    chiave solo se la numerazione va da 1 a n, una volta ciascuno, e ogni numero ha il tipo di quel posto."""
    have, want = PLACEHOLDER.findall(value), PLACEHOLDER.findall(key)
    numbered = [re.fullmatch(r"%(\d+)\$(.+)", p) for p in have]
    if not have or not all(numbered) or any("$" in p for p in want): return have
    by_place = {int(m[1]): "%" + m[2] for m in numbered}
    return want if len(have) == len(want) and by_place == dict(enumerate(want, 1)) else have


def reason_pairs(errors):
    """I testi tradotti dentro ProgressReasons.swift, a coppie («italiano», «inglese»), una per riga: (italiano + inglese).
    Una coppia con l'inglese vuoto, uguale all'italiano o con segnaposto diversi è un errore e non conta come tradotta."""
    path, done = ROOT / REASONS, set()
    if not path.exists(): return done
    for it, en in re.findall(r'^\s*\("((?:[^"\\]|\\.)*)", "((?:[^"\\]|\\.)*)"\),$', path.read_text(encoding="utf-8"), re.M):
        if not en.strip() or en == it or PLACEHOLDER.findall(en) != PLACEHOLDER.findall(it):
            errors.append(f"{path.name}: {it!r}: traduzione {en!r} mancante o con segnaposto diversi"); continue
        done |= {T.interp_to_key(it)[0], T.interp_to_key(en)[0]}
    return done


def check_catalog(path, langs, errors, label, source_implicit=True):
    """Controlla un catalogo; ritorna (dati, numero needs_review)."""
    review = 0
    data = json.loads(path.read_text(encoding="utf-8"))
    if data.get("sourceLanguage") != "it":
        errors.append(f"{label}: sourceLanguage deve essere it")
    for key, entry in sorted(data["strings"].items()):
        locs = entry.get("localizations", {})
        for lang in sorted(set(locs) - set(langs)):
            errors.append(f"{label}: {key!r}: lingua {lang} non ammessa")
        for lang in langs:
            if lang not in locs:
                # le chiavi in italiano hanno l'italiano nella chiave stessa; le chiavi con punto no
                if lang == "it" and source_implicit and not DOTTED.match(key):
                    continue
                errors.append(f"{label}: {key!r}: manca {lang}")
                continue
            cats = set()
            for cat, state, value in units(locs[lang]):
                if cat: cats.add(cat)
                if state not in STATES:
                    errors.append(f"{label}: {key!r}/{lang}: stato {state!r}")
                if state == "needs_review": review += 1
                if not value.strip():
                    errors.append(f"{label}: {key!r}/{lang}: valore vuoto")
            if cats and cats != PLURAL_CATS[lang]:
                errors.append(f"{label}: {key!r}/{lang}: plurali {sorted(cats)} != {sorted(PLURAL_CATS[lang])}")
        # segnaposto coerenti con la chiave (le chiavi in italiano contengono già i segnaposto)
        src = None
        if "it" in locs:
            vals = [v for c, _, v in units(locs["it"]) if c in (None, "other")]
            src = vals[0] if vals else None
        source = key if src is None else src
        src = sorted(PLACEHOLDER.findall(source))
        for lang in langs:
            if lang == "it" or lang not in locs: continue
            for cat, _, value in units(locs[lang]):
                have = sorted(in_order(source, value))
                if cat in (None, "other") and have != src:
                    errors.append(f"{label}: {key!r}/{lang}: segnaposto {have} != {src}")
                elif cat and set(have) - set(src):
                    errors.append(f"{label}: {key!r}/{lang}/{cat}: segnaposto {sorted(set(have) - set(src))} non nella sorgente {src}")
    return data, review


def norm(key):
    """Chiave di catalogo -> forma confrontabile con il letterale Swift (segnaposto -> {})."""
    return re.sub(PH, "{}", key.replace("%%", "%"))


def load_allowed():
    files, keys, regs = set(), set(), []
    if ALLOWED.exists():
        for raw in ALLOWED.read_text(encoding="utf-8").splitlines():
            line = raw.rstrip("\n")
            if not line.strip() or line.lstrip().startswith("#"): continue
            kind, _, val = line.partition(":")
            if kind == "file": files.add(val.strip())
            elif kind == "key": keys.add(val.replace("\\n", "\n"))
            elif kind == "re": regs.append(re.compile(val))
    return files, keys, regs


def area(rel):
    b = rel.split("/")[-1]
    if rel.startswith("mac/"): return "desk"
    if b.startswith(("Health", "Psyche")): return "salute-psiche"
    return "store"


def main():
    strict = "--strict" in sys.argv
    full = "--tutto" in sys.argv
    show = "--elenco" in sys.argv
    errors = []
    review = 0
    for p in FORBIDDEN:
        if p.exists():
            errors.append(f"{p.relative_to(ROOT)} duplica apple/App nel bundle Desk: rimuoverlo")
    keys = set()
    for path in ACTIVE:
        if not path.exists():
            errors.append(f"manca {path.relative_to(ROOT)}"); continue
        data, r = check_catalog(path, SHIPPED, errors, path.name)
        review += r
        if path.name == "Localizable.xcstrings" and path.parent.name == "App":
            keys |= {norm(k) for k in data["strings"]}
        print(f"{path.relative_to(ROOT)}: chiavi {len(data['strings'])} · lingue {SHIPPED}")
    if PENDING.exists():
        data, _ = check_catalog(PENDING, ALL_LANGS, errors, "in-attesa")
        print(f"{PENDING.relative_to(ROOT)}: chiavi {len(data['strings'])} · lingue {len(ALL_LANGS)} (fuori dal pacchetto)")
        if any(str(PENDING.relative_to(ROOT)).startswith(d + "/") for d in BUNDLED_DIRS):
            errors.append("il catalogo in attesa sta in una cartella del pacchetto")
    else:
        errors.append("manca il catalogo in attesa")
    # messaggi d'errore del nucleo Rust: elenco dei modelli aggiornato, inglese per ogni messaggio
    import subprocess
    r = subprocess.run([sys.executable, str(ROOT / "scripts/messaggi-nucleo.py"), "--verifica"], capture_output=True, text=True)
    print(r.stdout.strip().splitlines()[-1] if r.stdout.strip() else "messaggi del nucleo: ?")
    for line in r.stdout.splitlines():
        if line.startswith("ERRORE"): errors.append(line[7:])
    r = subprocess.run([sys.executable, str(ROOT / "scripts/chiavi-solo-salute.py"), "--verifica"], capture_output=True, text=True)
    if r.stdout.strip(): print(r.stdout.strip().splitlines()[-1])
    if T.compiler_keys():
        for line in r.stdout.splitlines():
            if line.startswith("ERRORE"): errors.append(line[7:])
    # residui italiani nel codice
    a_files, a_keys, a_regs = load_allowed()
    reasons = reason_pairs(errors)
    resid = {"store": [], "salute-psiche": [], "desk": []}
    for x in T.scan():
        base = x["file"].split("/")[-1].replace(".swift", "")
        if base in a_files or x["file"] in a_files: continue
        if norm(x["key"].replace("{}", "%@")) in keys or x["key"] in keys: continue
        if x["key"] in a_keys or any(r.search(x["key"]) for r in a_regs): continue
        if x["file"] == REASONS and x["key"] in reasons: continue
        resid[area(x["file"])].append(x)
    # chiavi del compilatore (build con SWIFT_EMIT_LOC_STRINGS=YES): ogni chiave senza voce e con parole non inglesi
    ck = T.compiler_keys()
    if not ck:
        print("residui dal compilatore: nessun .stringsdata (build iPhone con SWIFT_EMIT_LOC_STRINGS=YES per averli)")
    seen_resid = {(x["file"], x["key"]) for ar in resid.values() for x in ar}
    for k, (rel, line) in ck.items():
        base = rel.split("/")[-1].replace(".swift", "")
        if base in a_files or rel in a_files: continue
        plain = re.sub(r"%(?:\d+\$)?(?:l?l?d|@|u|lf|f)", "{}", k)
        if norm(k) in keys or k in keys or k in a_keys or plain in a_keys or any(r.search(k) or r.search(plain) for r in a_regs): continue
        if not T.unknown_words(k): continue
        if any((rel, plain) == s for s in seen_resid): continue
        resid[area(rel)].append({"file": rel, "line": line, "key": plain})
    for ar, lst in resid.items():
        uniq = len({x["key"] for x in lst})
        print(f"residui italiani · {ar}: {len(lst)} letterali, {uniq} chiavi uniche")
        if show:
            for x in lst: print(f"   {x['file']}:{x['line']}  {x['key'][:100]!r}")
    blocking = len(resid["store"]) + (len(resid["salute-psiche"]) + len(resid["desk"]) if full else 0)
    if len(resid["store"]):
        errors.append(f"{len(resid['store'])} testi italiani senza chiave nello Store (usa --elenco)")
    if full:
        for ar in ("salute-psiche", "desk"):
            if resid[ar]: errors.append(f"{len(resid[ar])} testi italiani senza chiave in {ar}")
    for e in errors: print("ERRORE", e)
    if strict and review:
        print(f"ERRORE strict: {review} stringhe da revisione madrelingua")
        return 1
    print("OK" if not errors else f"{len(errors)} errori")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
