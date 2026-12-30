"""Funzioni di base condivise da compose_foods_it.py e foodnames.py."""
import re

PAREN = re.compile(r"\s*\((Includes foods for USDA's Food Distribution Program|Includes USDA commodity food[^)]*)\)", re.I)
BRAND = re.compile(r"\b[A-Z][A-Z'&.-]{2,}\b|M&M|McD|Mc[A-Z]")


def split(desc):
    out, cur, depth = [], "", 0
    for ch in desc:
        depth += ch == "("
        depth = max(0, depth - (ch == ")"))
        if ch == "," and depth == 0:
            out.append(cur.strip())
            cur = ""
        else:
            cur += ch
    out.append(cur.strip())
    return [p for p in out if p]


def is_brand(p):
    return (p.upper() == p and any(c.isalpha() for c in p)) or bool(BRAND.search(p))


def agree(text, gender, plural):
    o = {("m", 0): "o", ("f", 0): "a", ("m", 1): "i", ("f", 1): "e"}[(gender, plural)]
    return text.replace("{o}", o).replace("{e}", "i" if plural else "e")


def strip_marker(t, parse=False):
    """Toglie «@m/@f/@mp/@fp»; con parse=True restituisce anche genere e numero (None se assente)."""
    m = re.search(r"\s*@(m|f)(p?)\s*$", t)
    if not m:
        return (t, None, 0) if parse else t
    t = t[: m.start()]
    return (t, m.group(1), int(bool(m.group(2)))) if parse else t
