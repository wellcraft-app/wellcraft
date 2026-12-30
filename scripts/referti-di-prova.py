#!/usr/bin/env python3
"""Referti inventati per misurare la copia dei valori fatta dall'IA, con le risposte giuste a parte.

    scripts/referti-di-prova.py <cartella nuova>

Nella cartella: `referti/` da dare all'app e `giusti.json` con ciò che c'è scritto davvero. Nessuno è di una persona vera e lo dicono dentro.
Servono Pillow e reportlab, solo qui.
"""
import json, pathlib, sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont
from reportlab.lib.pagesizes import A4
from reportlab.pdfgen import canvas

if len(sys.argv) != 2:
    sys.exit(__doc__)
root = pathlib.Path(sys.argv[1])
if root.exists():
    sys.exit(f"{root} esiste già: scegli un nome nuovo.")
out = root / "referti"
out.mkdir(parents=True)
FAKE = "DOCUMENTO INVENTATO PER PROVA - NON E' DI UNA PERSONA VERA"
FONT = "/System/Library/Fonts/Supplemental/Courier New.ttf"
right = {}

# (nome, valore, unità) come sono scritti; valore nullo: sul foglio non si legge e deve restare vuoto.
SETS = [
    ("uno - pdf con testo.pdf", "pdf", "LABORATORIO ESEMPIO (inventato)", "Data prelievo: 12/07/2026", "2026-07-12",
     [("Glucosio", "91", "mg/dL"), ("Colesterolo totale", "188", "mg/dL"), ("Ferritina", "64,5", "ng/mL"), ("Creatinina", "0,87", "mg/dL"), ("Piastrine", "1.234", "10^3/uL"), ("TSH", "<0,01", "mUI/L")]),
    ("due - scansione.jpg", "scan", "LABORATORIO ESEMPIO (inventato)", "Data prelievo: 03/09/2026", "2026-09-03",
     [("Glucosio", "88", "mg/dL"), ("Colesterolo totale", "176", "mg/dL"), ("Ferritina", "71,2", "ng/mL"), ("Creatinina", "0,91", "mg/dL"), ("Emoglobina", "14,3", "g/dL")]),
    ("tre - foto storta.jpg", "photo", "CENTRO ANALISI FINTO (inventato)", "Prelievo del 22.10.26", "2026-10-22",
     [("GLUCOSIO", "95", "mg/dl"), ("Colesterolo totale", "181", "mg/dl"), ("Emoglobina", "14.1", "g/dl"), ("Creatinina", "0.89", "mg/dl")]),
    ("quattro - altro laboratorio.pdf", "other", "CENTRO ANALISI FINTO (inventato)", "Collected: 2026-11-18", "2026-11-18",
     [("Glucosio", "5.1", "mmol/L"), ("Colesterolo totale", "4.72", "mmol/L"), ("Ferritina", "68.0", "ug/L"), ("Emoglobina", "143", "g/L")]),
    ("cinque - valori coperti.jpg", "cover", "LABORATORIO ESEMPIO (inventato)", "Data prelievo: 09/12/2026", "2026-12-09",
     [("Glucosio", "90", "mg/dL"), ("Colesterolo totale", None, "mg/dL"), ("Ferritina", "66,8", "ng/mL"), ("Creatinina", "0,86", "mg/dL")]),
]


def text_lines(style, lab, when, rows):
    head = [FAKE, "", lab, "Paziente: NINA PROVA", when, ""]
    if style == "other":
        return head + ["TEST                      UNIT        REF              RESULT", ""] + [f"{n:<26}{u:<12}{'-':<17}{v}" for n, v, u in rows]
    return head + ["ESAME                         VALORE   UNITA", ""] + [f"{n:<28}{(v or '188'):>8}   {u}" for n, v, u in rows]


def image(lines, name, angle, blur, cover, quality):
    page = Image.new("L", (1240, 1754), 247); d = ImageDraw.Draw(page); f = ImageFont.truetype(FONT, 29)
    for i, l in enumerate(lines):
        d.text((70, 110 + i * 48), l, font=f, fill=35)
    if cover is not None:
        y = 110 + cover * 48; d.ellipse((500, y - 24, 790, y + 58), fill=115)
    page = page.rotate(angle, expand=True, fillcolor=100, resample=Image.BICUBIC)
    if blur > 0.6:
        shade = Image.linear_gradient("L").resize(page.size).point(lambda v: 160 + v * 95 // 255)
        page = Image.composite(page, Image.new("L", page.size, 70), shade)
    page.filter(ImageFilter.GaussianBlur(blur)).convert("RGB").save(out / name, quality=quality)


for name, style, lab, when, iso, rows in SETS:
    lines = text_lines(style, lab, when, rows)
    if style in ("pdf", "other"):
        c = canvas.Canvas(str(out / name), pagesize=A4); c.setFont("Courier", 10)
        for i, l in enumerate(lines):
            c.drawString(45, A4[1] - 60 - i * 16, l)
        c.save()
    else:
        first = len(lines) - len(rows)
        cover = next((first + i for i, r in enumerate(rows) if r[1] is None), None)
        image(lines, name, {"scan": 0.6, "photo": 7, "cover": -2}[style], {"scan": 0.5, "photo": 0.9, "cover": 0.6}[style], cover, 70)
    right[pathlib.Path(name).stem] = {"date": iso, "rows": [{"name": n, "value": v, "unit": u} for n, v, u in rows]}
(root / "giusti.json").write_text(json.dumps(right, ensure_ascii=False, indent=1), encoding="utf-8")
print("\n".join(sorted(f.name for f in out.iterdir())))
