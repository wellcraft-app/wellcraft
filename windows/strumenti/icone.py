#!/usr/bin/env python3
"""Genera ui/icone.js dalle icone di linea dell'app (apple/App/Assets.xcassets/icon-*). Uso: python3 windows/strumenti/icone.py"""
import json, pathlib, re
root = pathlib.Path(__file__).resolve().parents[2]
out = {}
# Sul Mac sono simboli di sistema (figure.run, play.fill) o disegni in codice: qui tracciati propri, nello stesso stile di linea.
PROPRIE = {
    "pennello": '<path d="M19.6 4.4c-3.600 1.200-7.600 4.600-9.800 8.200l1.600 1.600c3.600-2.200 7-6.200 8.200-9.800ZM9.200 13.600c-2.600-.3-3.900 1.300-4 3.200-.1 1.500-.7 2.400-1.700 2.800 3.700 1 7-.4 7-3.600"/>',
    "busta": '<rect x="3.5" y="5.500" width="17" height="13" rx="2.6"/><path d="m4.400 7.200 6.200 5.200a2.200 2.200 0 0 0 2.800 0l6.200-5.200"/>',
    "persona-tonda": '<circle cx="12" cy="12" r="9"/><circle cx="12" cy="9.800" r="3"/><path d="M6.300 18.900c.9-2.600 3.100-4 5.700-4s4.800 1.400 5.700 4"/>',
    "importa-pila": '<path d="M9.2 6.8H6.4A2.4 2.400 0 0 0 4 9.200v5.600a2.400 2.400 0 0 0 2.400 2.400h7.200a2.400 2.400 0 0 0 2.400-2.400V9.200a2.400 2.400 0 0 0-2.400-2.400h-2.800M10 2.800v9.400M7.200 9.600 10 12.400l2.800-2.800M16 10.200h1.600a2.400 2.400 0 0 1 2.400 2.400v5.800a2.400 2.400 0 0 1-2.400 2.400h-7.200A2.400 2.400 0 0 1 8 18.400v-1.200"/>',
    "copia": '<rect x="8.4" y="8.4" width="11.6" height="11.6" rx="2.6"/><path d="M15.6 8.4V6.6A2.6 2.6 0 0 0 13 4H6.6A2.6 2.6 0 0 0 4 6.6V13a2.6 2.6 0 0 0 2.6 2.6h1.8"/>',
    "rifai": '<path d="M19 12a7 7 0 1 1-2.05-4.95L19 9.1M19 4.8v4.3h-4.3"/>',
    "graffetta": '<path d="M19 11.4 11.6 18.8a4.6 4.6 0 0 1-6.5-6.5l7.8-7.8a3.1 3.1 0 0 1 4.4 4.4l-7.6 7.6a1.5 1.5 0 0 1-2.2-2.2l6.6-6.6"/>',
    "stella": '<path d="m12 3.8 2.5 5.2 5.7.8-4.1 4 1 5.7L12 16.8l-5.1 2.7 1-5.7-4.1-4 5.7-.8Z"/>',
    "stella-piena": '<path d="m12 3.8 2.5 5.2 5.7.8-4.1 4 1 5.7L12 16.8l-5.1 2.7 1-5.7-4.1-4 5.7-.8Z" fill="currentColor"/>',
    "righe": '<path d="M5 8h14M5 12h14M5 16h14"/>',
    "occhio": '<path d="M2.8 12S6.2 5.8 12 5.8 21.2 12 21.2 12 17.8 18.2 12 18.2 2.8 12 2.8 12Z"/><circle cx="12" cy="12" r="2.8"/>',
    "clessidra": '<path d="M6.5 3.5h11M6.5 20.5h11M8 3.5v3.6c0 2 4 3.4 4 4.9 0-1.5 4-2.9 4-4.9V3.5M8 20.5v-3.6c0-2 4-3.4 4-4.9 0 1.5 4 2.9 4 4.9v3.6"/>',
    "sun": '<circle cx="12" cy="12" r="4"/><path d="M19.00 12.00L21.00 12.00 M16.95 16.95L18.36 18.36 M12.00 19.00L12.00 21.00 M7.05 16.95L5.64 18.36 M5.00 12.00L3.00 12.00 M7.05 7.05L5.64 5.64 M12.00 5.00L12.00 3.00 M16.95 7.05L18.36 5.64"/>',
    "compass": '<circle cx="12" cy="12" r="9"/><path d="M15.6 8.4 13.4 13.4 8.4 15.6 10.6 10.6Z"/>',
    "pausa-piena": '<path d="M7.5 5.5h2.6v13H7.5ZM13.9 5.5h2.6v13h-2.6Z" fill="currentColor"/>',
    "note": '<rect x="3" y="4" width="18" height="16.4" rx="2.4"/><path d="M3 6h18" stroke-width="4" stroke-linecap="butt"/><path d="M7.6 11.4h8.8M7.6 15h6" stroke-width="1.4"/>',
    "calendario-pieno": '<rect x="3" y="4" width="18" height="16.4" rx="2.4"/><path d="M3 6h18" stroke-width="4" stroke-linecap="butt"/><path d="M10.6 10.8h.01M13.5 10.8h.01M16.4 10.8h.01M7.7 13.5h.01M10.6 13.5h.01M13.5 13.5h.01M16.4 13.5h.01M7.7 16.2h.01M10.6 16.2h.01M13.5 16.2h.01" stroke-width="1.9"/>',
    "sidebar": '<rect x="3.5" y="5" width="17" height="14" rx="2.6"/><path d="M9.3 5v14M5.9 8.2h1.2M5.9 10.6h1.2M5.9 13h1.2"/>',
    "run": '<circle cx="14.5" cy="4.6" r="1.8"/><path d="M6.2 11.2 9 8.2l3.8.6 2.4 3.4h3.3M12.8 8.8l-2 5 3.6 2.4.6 4.6M10.6 14.6 8.8 18H5"/>',
    "play": '<path d="M8 5.2v13.6L18.6 12Z" fill="currentColor"/>',
    "giu": '<path d="m6 9.4 6 5.6 6-5.6"/>',
    "su": '<path d="m6 14.6 6-5.6 6 5.6"/>',
    "meno": '<path d="M5 12h14"/>',
    "meno-tondo": '<circle cx="12" cy="12" r="9"/><path d="M8 12h8"/>',
    "piu-tondo": '<circle cx="12" cy="12" r="9"/><path d="M8 12h8M12 8v8"/>',
    "giu-tondo": '<circle cx="12" cy="12" r="9"/><path d="M12 7.800v8.200M8.600 12.800l3.400 3.400 3.400-3.400"/>',
    "pausa-tonda": '<circle cx="12" cy="12" r="9"/><path d="M10 9v6M14 9v6"/>',
    "espandi": '<path d="M10.6 10.6 4.8 4.8M4.8 9.6V4.8h4.8M13.4 13.4l5.8 5.8M19.2 14.4v4.8h-4.8"/>',
    "ritorna": '<path d="M8.6 5 4.6 9l4 4M4.6 9H14a5.3 5.3 0 0 1 0 10.6h-3.6"/>',
    "ripeti": '<path d="M15.4 5 19.4 9l-4 4M19.4 9H10a5.3 5.3 0 0 0 0 10.6h3.6"/>',
    "salva": '<path d="M8.6 9.4H7.4A2.4 2.4 0 0 0 5 11.800v6A2.4 2.4 0 0 0 7.400 20.200h9.200a2.400 2.400 0 0 0 2.400-2.400v-6a2.400 2.400 0 0 0-2.400-2.400h-1.200M12 3.600v11.200M8.900 11.900l3.100 3.100 3.100-3.100"/>',
    "fiamma": '<path d="M7.200 2.700c6.800-.1 12 4.600 12 10.800a7.200 7.600 0 0 1-14.400.6c0-2.600 1.600-4.200 1.500-6.900 1.300.6 2.300 1.900 2.700 3.700 1.500-2.800.6-5.900-1.800-8.200Z"/><path d="M11.900 11.200c.3 1.700 3.100 2.700 3.100 5.300a3 3 0 0 1-6 0c0-1.300.6-2 1.300-2.700.1.700.4 1.100.8 1.300.3-1.300.1-2.600.8-3.900Z" fill="currentColor" stroke="none"/>',
    "recupero": '<path d="M12 7V3.400A8.600 8.600 0 1 1 6.300 5.600"/><path d="M7.900 7.900 13.200 11a1.400 1.400 0 0 1-2.200 2.200Z" fill="currentColor"/>',
    "fatto": '<circle cx="12" cy="12" r="9"/><path d="m8 12.4 2.800 2.800 5.200-6"/>',
    "nota-vuota": '<rect x="3.55" y="4.3" width="16.9" height="15.4" rx="1.6" stroke-width="1.85"/><path d="M3.6 6.1h16.8" stroke-width="3.7" stroke-linecap="butt"/>',
    "frigo": '<rect x="5.300" y="1.500" width="13.400" height="21" rx="2"/><path d="M5.300 9.300h13.400M5.300 19.300h13.400M8.200 4.600v2.200M8.200 11.600v2.600"/>',
    "ricetta": '<g transform="translate(-2.400 -2.400) scale(1.200)"><path d="M6.400 5.300 14.200 4a1.700 1.700 0 0 1 2 1.700v11.500a1.700 1.700 0 0 1-1.500 1.700L7 19.900a1.700 1.700 0 0 1-2-1.700V7a1.700 1.700 0 0 1 1.400-1.700ZM19 6.200v12a2 2 0 0 1-1.700 2l-4.800.7M7.900 9l5.400-.8M7.900 11.900l5.400-.8M7.900 14.800l3-.4"/></g>',
    "andamento": '<path d="M4 4.500V19.500H20.500M4 14.200l4-4.300 4 3.600 6.400-6.200M14.200 6.600l4.900-.4-.4 4.900"/>',
    "photo-piu": '<path d="M12.4 19H6.500a3 3 0 0 1-3-3V7.500a3 3 0 0 1 3-3h11a3 3 0 0 1 3 3v4.200M4 17l5-5 3.600 3.600"/><circle cx="15.500" cy="9" r="1.300"/><circle cx="17.800" cy="17.200" r="4.600" fill="currentColor" stroke="none"/><path d="M15.600 17.200h4.400M17.800 15v4.400" stroke="var(--piano)" stroke-width="1.400"/>',
    "funzione": '<g transform="translate(-4.200 -4.200) scale(1.330)"><path d="M9.4 6.6c-1.6-.9-2.7-.1-3.1 1.9L4.6 17.4M4.2 11h4.6M12.4 8c-1.5 2.6-1.5 6 0 8.6M14.2 10.4l3.6 4.4M17.8 10.4l-3.6 4.4M19.6 8c1.5 2.6 1.5 6 0 8.6"/></g>',
    "record": '<circle cx="12" cy="14.6" r="5.6"/><path d="M8.6 10 5.6 3.6h4l2.4 4.8 2.4-4.8h4L15.4 10"/>',
}
for svg in sorted(root.glob("apple/App/Assets.xcassets/icon-*.imageset/*.svg")):
    out[svg.stem] = re.search(r"<svg[^>]*>(.*)</svg>", svg.read_text(), re.S).group(1).strip().replace("#000", "currentColor")
out = dict(sorted({**out, **PROPRIE}.items()))
text = "// Generato da windows/strumenti/icone.py: non modificare a mano.\nexport const ICONE = " + json.dumps(out, ensure_ascii=False, indent=1) + ";\n"
(root / "windows/ui/icone.js").write_text(text)
print(len(out), "icone")
