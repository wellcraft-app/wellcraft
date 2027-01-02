#!/usr/bin/env python3
"""Elenco delle chiavi del catalogo usate solo da Salute (scripts/chiavi-solo-salute.txt).

La build Store non ha Salute, ma con l'italiano come chiave i loro testi entrano nel catalogo e nei
`.lproj`. La fase di build «Archivio App Store: senza stringhe Salute» li toglie con questo elenco
(scripts/togli-chiavi-salute.py). Si rigenera quando cambiano i testi di Salute:
    python3 scripts/chiavi-solo-salute.py          riscrive l'elenco
    python3 scripts/chiavi-solo-salute.py --verifica  fallisce se l'elenco è vecchio
Una chiave usata anche altrove nell'app del telefono (anche una sola volta) NON è nell'elenco.
"""
import collections, json, re, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
import testi_swift as T

OUT = T.ROOT / "scripts/chiavi-solo-salute.txt"
SOLO = ("Health",)   # il Diario è anche nella versione pubblica


def norm(k):
    return re.sub(r"%(?:\d+\$)?(?:l?l?d|@|u|lf|f)", "%@", k.replace("%%", "%")).replace("{}", "%@")


def zone(testo):
    """Per ogni riga di un file di mac/App: «salute» (fuori dalla versione pubblica), «mac» (solo sul computer) o «tutti»."""
    pila, out = [], []
    for r in testo.splitlines() + [""]:
        t = r.strip()
        if t.startswith("#if "):
            pila.append("salute" if "!WC_STORE" in t else "mac" if "os(macOS)" in t or "WC_REFERTI" in t else "tutti")
        elif t.startswith(("#else", "#elseif")) and pila:
            # Il ramo contrario: del telefono, se prima era del Mac.
            pila[-1] = "tutti"
        elif t.startswith("#endif") and pila:
            pila.pop()
        out.append("mac" if "mac" in pila else "salute" if "salute" in pila else "tutti")
    return out


def calcola():
    cat = json.loads((T.ROOT / "apple/App/Localizable.xcstrings").read_text(encoding="utf-8"))["strings"]
    by_norm = collections.defaultdict(list)
    for k in cat:
        by_norm[norm(k)].append(k)
    usi = collections.defaultdict(set)   # chiave normalizzata -> file che la usano
    # Le prove (*Check.swift) nominano i testi di Salute ma non li mostrano: non contano.
    for x in T.scan(dirs=["apple/App", "apple/LiveActivity", "apple/Shared"]):
        if x["file"].endswith("Check.swift"):
            continue
        usi[norm(x["key"])].add(x["file"].split("/")[-1])
    # Le pagine del Mac usate anche dal telefono. Un file o un pezzo dentro «!WC_STORE» è di Salute; un file solo Mac non conta.
    fuori = {}
    for x in T.scan(dirs=["mac/App"]):
        f = x["file"]
        if f.endswith("Check.swift"):
            continue
        if f not in fuori:
            fuori[f] = zone((T.ROOT / f).read_text(encoding="utf-8"))
        z = fuori[f][x["line"] - 1]
        if z != "mac":
            usi[norm(x["key"])].add("Health:" + f if z == "salute" else f.split("/")[-1])
    for k, (rel, _) in T.compiler_keys().items():
        usi[norm(k)].add(rel.split("/")[-1])
    keys = []
    for n, ks in by_norm.items():
        files = usi.get(n)
        if not files or any(not f.startswith(SOLO) for f in files):
            continue
        keys += ks
    return sorted(set(keys))


if __name__ == "__main__":
    keys = calcola()
    testo = "\n".join(json.dumps(k, ensure_ascii=False) for k in keys) + "\n"
    if "--verifica" in sys.argv:
        if not OUT.exists() or OUT.read_text(encoding="utf-8") != testo:
            print("ERRORE scripts/chiavi-solo-salute.txt non è aggiornato: lanciare scripts/chiavi-solo-salute.py"); sys.exit(1)
        print(f"chiavi solo Salute: {len(keys)}"); sys.exit(0)
    OUT.write_text(testo, encoding="utf-8")
    print(f"scritte {len(keys)} chiavi in {OUT.name}")
