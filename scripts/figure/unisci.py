#!/usr/bin/env python3
"""Unisce i pacchetti dei gruppi (`part.bin`) in apple/App/figure.bin.

Uso: python3 scripts/figure/unisci.py <cartella con un part.bin per gruppo> [--scrivi]
Senza --scrivi controlla soltanto. Errori: codice inesistente, codice coperto da due figure, identificativo doppio.
"""
import json, re, struct, sys, unicodedata
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

def norm(s):
    s = unicodedata.normalize("NFD", s)
    return "".join(c for c in s if not unicodedata.combining(c)).lower().replace("’", "'").strip()

def names():
    out = {}
    for f in ("exercises_it.txt", "exercises_ext_it.txt"):
        for l in (ROOT / "core/src" / f).read_text(encoding="utf-8").splitlines():
            if l and l[0] not in "#=" and l.count("|") >= 7:
                p = l.split("|"); out[p[0]] = p[1]
    for l in (ROOT / "scripts/figure/studio/groups/catalogo/posizioni.txt").read_text(encoding="utf-8").splitlines()[1:]:
        p = l.split(" | "); out[p[0]] = p[1]
    return out

def sides():
    """Lato disegnato delle posizioni da fare per lato: righe `<id> sinistra|destra` in lati.txt."""
    f = ROOT / "scripts/figure/lati.txt"
    rows = [l.split() for l in f.read_text(encoding="utf-8").splitlines() if l.strip() and l[0] != "#"] if f.exists() else []
    assert all(len(r) == 2 and r[1] in ("sinistra", "destra") for r in rows), "lati.txt: riga non valida"
    return dict(rows)

SIDE = sides()

# mobilità continua dentro il gruppo stretching: si muove, non si tiene
MOVING = {"cat_cow", "ankle_mobility_knee_to_wall", "quadruped_thoracic_rotation", "inchworm", "superman_stretch", "scorpion_stretch",
          "thoracic_extension_roller", "foam_roll_hamstrings", "foam_roll_calves", "foam_roll_glutes", "foam_roll_quads",
          "foam_roll_rhomboids", "dynamic_chest_opener", "dynamic_back_stretch", "shoulder_shrug_raise", "supine_toe_touchers",
          "windmill_toe_touch", "crossover_reverse_lunge", "sit_to_bench_squat", "half_locust"}

def tempo(group, f):
    """Lo stretching entra piano e tiene la posizione; i cicli non hanno tenuta."""
    if group != "stretching" or f.get("loop") or f.get("oneWay"): return {}
    return {"seconds": max(f["seconds"], 2.0)} | ({} if f["id"] in MOVING else {"hold": 3.0})

def main():
    cat, figs, blob, ids, by_code, by_name, bad = names(), [], bytearray(), {}, {}, {}, []
    for part in sorted(Path(sys.argv[1]).glob("*/part.bin")):
        d = part.read_bytes(); n = struct.unpack("<I", d[:4])[0]
        for f in json.loads(d[4:4 + n]):
            if f["id"] in ids: bad.append(f"identificativo doppio: {f['id']} ({ids[f['id']]}, {part.parent.name})"); continue
            ids[f["id"]] = part.parent.name
            for c in f["covers"]:
                if c not in cat: bad.append(f"{f['id']}: codice inesistente {c}"); continue
                if c in by_code: bad.append(f"{c} coperto da {by_code[c]} e {f['id']}"); continue
                by_code[c] = f["id"]
                k = norm(cat[c])
                # stesso nome nel catalogo e fra le posizioni: vince la figura del catalogo
                if k not in by_name or not c.startswith("pos:"): by_name[k] = len(figs)
            raw = d[4 + n + f["offset"]:4 + n + f["offset"] + f["bytes"]]
            figs.append({k: f[k] for k in ("id", "bytes", "width", "height", "frames", "rest", "loop", "seconds")} | {"oneWay": f.get("oneWay", False), "offset": len(blob)} | tempo(part.parent.name, f) | ({"left": SIDE[f["id"]] == "sinistra"} if f["id"] in SIDE else {}))
            blob += raw
    ex = [c for c in cat if not c.startswith("pos:")]
    done = [c for c in ex if c in by_code]
    print(f"figure {len(figs)} · esercizi {len(done)}/{len(ex)} · posizioni {len(by_code) - len(done)}/{len(cat) - len(ex)} · {len(blob) / 1e6:.1f} MB")
    base = [l.split("|")[0] for l in (ROOT / "core/src/exercises_it.txt").read_text(encoding="utf-8").splitlines() if l and l[0] not in "#="]
    print("base scoperti:", ", ".join(c for c in base if c not in by_code) or "nessuno")
    print("posizioni scoperte:", ", ".join(c for c in cat if c.startswith("pos:") and c not in by_code) or "nessuna")
    # ogni vista in più deve avere la sua figura principale, con gli stessi fotogrammi e muscoli
    main_ = {f["id"]: f for f in figs}
    for f in figs:
        base, _, view = f["id"].partition("@")
        if view and (base not in main_ or main_[base]["frames"] != f["frames"]): bad.append(f"{f['id']}: vista senza figura principale uguale")
    for b in bad: print("ERRORE", b)
    if bad: sys.exit(1)
    if "--scrivi" in sys.argv:
        idx = json.dumps({"figures": figs, "names": by_name}, ensure_ascii=False, separators=(",", ":")).encode()
        (ROOT / "apple/App/figure.bin").write_bytes(b"WCF1" + struct.pack("<I", len(idx)) + idx + blob)
        print("scritto apple/App/figure.bin")

main()
