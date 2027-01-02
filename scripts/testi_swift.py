#!/usr/bin/env python3
"""Scanner dei letterali stringa Swift che sembrano testi italiani per la persona.

Usato da scripts/controllo-localizzazione.py (controllo dei residui) e da chi estrae le
chiavi. Non è un parser Swift completo: gestisce commenti, stringhe con escape,
interpolazioni annidate, stringhe multilinea e raw (#"..."#).
"""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DIRS = ["apple/App", "apple/LiveActivity", "apple/Shared", "mac/App"]

# Parole funzione italiane: bastano a distinguere una frase italiana da un identificatore.
IT_WORDS = set("""il lo la le gli un uno una di del dello della dei degli delle da dal dalla dai dalle in nel nella nei
nelle su sul sulla con per tra fra e ed o ma non che chi cui se si ti mi ci vi è sono hai ho ha hanno questo questa
questi queste quello quella più meno molto poco tutto tutti ogni altro altra altri altre già ancora solo anche
come dove quando perché quindi oppure oggi ieri domani sera mattina giorno giorni settimana settimane mese mesi
anno anni ora ore minuti secondi prima dopo durante senza sotto sopra fino mai sempre ecco ok sì no
scegli aggiungi salva annulla elimina modifica cerca apri chiudi inizia continua indietro avanti fine fatto
tuo tua tuoi tue mio mia nostro vostro suo sua loro nessuno nessuna niente qualcosa
allenamento esercizio esercizi serie ripetizioni peso pasto pasti cibo alimento alimenti dispensa ricetta ricette
colazione pranzo cena spuntino acqua sonno passi corsa riposo scheda programma seduta salute psiche altro
impostazioni dati privacy consenso consensi invito collega collegare collegato connessa connesso""".split())
def _catalog_vocabulary():
    """Parole italiane del catalogo che non compaiono nelle traduzioni inglesi: ampliano il riconoscimento."""
    import json
    f = ROOT / "apple/App/Localizable.xcstrings"
    if not f.exists():
        return set()
    it, en = set(), set()
    for k, e in json.loads(f.read_text(encoding="utf-8"))["strings"].items():
        loc = e.get("localizations", {}).get("en")
        if not loc or re.match(r"^[a-z][a-z0-9_]*(\.[a-z0-9_]+)+$", k):
            continue
        it |= {w.lower().strip("'’") for w in re.findall(r"[A-Za-zÀ-ÿ’']{4,}", k)}
        vals = [loc["stringUnit"]["value"]] if "stringUnit" in loc else [v["stringUnit"]["value"] for v in loc["variations"]["plural"].values()]
        vals += [v["stringUnit"]["value"] for x in loc.get("substitutions", {}).values() for v in x["variations"]["plural"].values()]
        for v in vals:
            en |= {w.lower().strip("'’") for w in re.findall(r"[A-Za-zÀ-ÿ’']{4,}", v)}
    return it - en


IT_WORDS |= {"rip", "riscaldam", "previste", "previsto", "prevista", "registrata", "registrate", "mangiate", "rimanenti", "oltre", "obiettivo", "alle", "dalle", "giornata", "giri", "posizioni", "blocchi", "porzioni", "porzione", "fatta", "fatte", "nessuno", "nessuna", "attivo", "attivi", "scade", "scaduta"}
IT_WORDS |= _catalog_vocabulary()
# Parole che in un identificatore minuscolo possono essere inglesi o tecniche.
AMBIGUOUS = {"e", "o", "in", "no", "ok", "si", "se", "su", "ci", "vi", "mi", "ti", "lo", "la", "le", "il", "un", "ma", "ora", "fine", "anno", "altro", "mai", "come", "per", "con", "tra", "fra", "chi", "che", "non", "ho", "ha", "sono", "cena", "salva", "dati", "prima", "dopo", "peso", "corsa", "sera", "acqua", "cui", "solo"}
ACCENT = re.compile(r"[àèéìòùÀÈÉÌÒÙ]")
WORD = re.compile(r"[A-Za-zÀ-ÿ’']+")

# Letterali che non sono testo per la persona (identificatori, chiavi, simboli, formati).
SKIP = re.compile(r"""^(
    [a-z0-9_.\-/:#@%$&+=?*\[\]{}()<>,;|\\~^!]*      # tutto minuscolo/tecnico senza spazi
  | [A-Za-z0-9_.\-/]+\.[a-z]{2,5}                    # nomi di file
  | \s*
  | https?://.*
  | [A-Z][A-Z0-9_]{1,}                               # SIGLE e costanti
)$""", re.X)


def literals(text):
    """Genera (inizio, fine, testo_interno, multilinea) per ogni letterale stringa."""
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c == "/" and text[i:i + 2] == "//":
            j = text.find("\n", i)
            i = n if j < 0 else j
        elif c == "/" and text[i:i + 2] == "/*":
            depth, i = 1, i + 2
            while i < n and depth:
                if text[i:i + 2] == "/*": depth += 1; i += 2
                elif text[i:i + 2] == "*/": depth -= 1; i += 2
                else: i += 1
        elif c == '"' or (c == "#" and re.match(r'#+"', text[i:i + 8])):
            start = i
            hashes = 0
            while text[i] == "#": hashes += 1; i += 1
            multi = text[i:i + 3] == '"""'
            i += 3 if multi else 1
            close = ('"""' if multi else '"') + "#" * hashes
            esc = "\\" + "#" * hashes
            body = i
            nested = []
            while i < n:
                if text.startswith(esc + "(", i):
                    ini = i + len(esc) + 1
                    i = skip_interp(text, ini)
                    # letterali dentro l'interpolazione: «\(n == 1 ? "ne restano" : "oltre")»
                    for s2, e2, b2, m2 in literals(text[ini:i - 1]):
                        nested.append((ini + s2, ini + e2, b2, m2))
                elif text.startswith(esc, i):
                    i += len(esc) + 1
                elif text.startswith(close, i):
                    break
                else:
                    i += 1
            yield start, i + len(close), text[body:i], multi
            yield from nested
            i += len(close)
        else:
            i += 1


def skip_interp(text, i):
    """i è subito dopo '\\(': ritorna l'indice dopo la ')' di chiusura."""
    depth = 1
    n = len(text)
    while i < n and depth:
        c = text[i]
        if c == "(": depth += 1; i += 1
        elif c == ")": depth -= 1; i += 1
        elif c == '"':
            for s, e, _, _ in literals(text[i:]):
                i += e
                break
            else:
                i += 1
        else:
            i += 1
    return i


def interp_to_key(body):
    """Corpo del letterale -> (testo con \\(…) sostituito da {}, numero di interpolazioni)."""
    out, i, k = [], 0, 0
    while i < len(body):
        if body.startswith("\\(", i):
            j = skip_interp(body, i + 2)
            out.append("{}"); k += 1; i = j
        elif body.startswith("\\", i) and i + 1 < len(body):
            esc = body[i + 1]
            out.append({"n": "\n", "t": "\t", '"': '"', "\\": "\\", "'": "'"}.get(esc, esc)); i += 2
        else:
            out.append(body[i]); i += 1
    return "".join(out), k


def looks_italian(plain):
    """Euristica: il testo è italiano per la persona (non un identificatore, né un URL)."""
    s = plain.replace("{}", " ").strip()
    if s and "{}" in plain and SKIP.match(s):
        # «{} di {}», «previste {}»: minuscolo e senza spazi dopo aver tolto i valori, ma italiano.
        return any(w in IT_WORDS and w not in AMBIGUOUS for w in re.findall(r"[a-zà-ÿ]+", s))
    if not s or SKIP.match(s):
        return False
    if re.fullmatch(r"[\d\s.,:;%/+\-–—·•×x()€°]*", s):
        return False
    words = WORD.findall(s)
    if not words:
        return False
    if ACCENT.search(s):
        return True
    low = [w.lower().strip("'’") for w in words]
    if any(w in IT_WORDS for w in low):
        return True
    # Parola singola o frase capitalizzata (etichetta): candidata, la rifinisce l'elenco degli ammessi.
    return bool(re.match(r"[A-ZÀ-Ý]", s)) and len(s) >= 3 and not re.search(r"[._/]", s)


def scan(root=ROOT, dirs=DIRS):
    """Lista di dict: file, riga, chiave (testo con {}), interpolazioni, multilinea, offset."""
    res = []
    for d in dirs:
        for p in sorted((root / d).rglob("*.swift")):
            text = p.read_text(encoding="utf-8")
            for s, e, body, multi in literals(text):
                key, k = interp_to_key(body)
                if looks_italian(key):
                    line = text.count("\n", 0, s) + 1
                    res.append({"file": str(p.relative_to(root)), "line": line, "key": key,
                                "interp": k, "multi": multi, "start": s, "end": e})
    return res


_EN_WORDS = None
# Sigle, unità e marchi che non sono parole inglesi ma nemmeno italiane.
TECH_WORDS = {"kg", "km", "kcal", "kj", "json", "csv", "pdf", "fps", "ms", "min", "ml", "wellcraft", "iphone", "ipad", "app", "mcp",
              "rir", "usda", "bpm", "uid", "ics", "xlsx", "mac", "ai", "id", "wc", "http", "https", "html", "api", "url", "qr", "ok",
              "lb", "ftin", "cm", "mm", "hh", "wcenc", "rust", "swiftui", "tailscale", "claude", "chatgpt", "muse", "gemini", "anthropic", "openai", "mozilla", "mpl", "wcrecupero", "wcinvito", "wcsync", "gb", "xxxx"}


def english_words():
    global _EN_WORDS
    if _EN_WORDS is None:
        try:
            _EN_WORDS = {w.strip().lower() for w in open("/usr/share/dict/words", encoding="latin-1")}
        except OSError:
            _EN_WORDS = set()
    return _EN_WORDS


def unknown_words(key):
    """Parole della chiave (compilatore: segnaposto %@ %lld) che non sono inglesi né sigle note."""
    ws = re.findall(r"[A-Za-zàèéìòù]{2,}", re.sub(r"%(?:\d+\$)?(?:l?l?d|@|u|lf|f)", " ", key))
    en = english_words()
    return [w for w in ws if w.lower() not in en and w.lower() not in TECH_WORDS]


def compiler_keys(root=ROOT):
    """Chiavi che il compilatore ha estratto dai letterali localizzabili (build con SWIFT_EMIT_LOC_STRINGS=YES, solo iPhone)."""
    import glob
    out = {}
    for p in glob.glob(str(root / "build/DerivedData*/Build/Intermediates.noindex/**/*.stringsdata"), recursive=True):
        if "DerivedDataMac" in p: continue
        d = json.load(open(p))
        rel = d.get("source", "").split("/" + root.name + "/")[-1]
        if not rel.startswith("apple/App/"): rel = d.get("source", "")
        for e in d.get("tables", {}).get("Localizable", []):
            out.setdefault(e["key"], (rel, e["location"]["startingLine"]))
    return out


if __name__ == "__main__":
    import sys, collections
    r = scan()
    keys = collections.Counter(x["key"] for x in r)
    per = collections.Counter(x["file"] for x in r)
    print(f"letterali italiani: {len(r)} · chiavi uniche: {len(keys)} · con interpolazione: {sum(1 for x in r if x['interp'])}")
    if "--files" in sys.argv:
        for f, c in per.most_common(): print(c, f)
