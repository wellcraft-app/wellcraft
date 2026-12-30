#!/usr/bin/env python3
"""Genera le icone dell'app dagli SVG <symbol> del design system v6 (sola lettura).

Uso: scripts/gen-icons.py [cartella Design system v6]
Scrive apple/App/Assets.xcassets/<nome>.imageset come immagini modello vettoriali:
il tratto (1,65 su 24, estremi tondi) è quello della classe .icon dell'HTML.
"""
from pathlib import Path
import json, re, sys

root = Path(__file__).resolve().parents[1]
src = Path(sys.argv[1] if len(sys.argv) > 1 else
           Path.home() / 'design-system')
files = [src / 'Oggi v6.html'] + sorted((src / 'schermate').glob('*.html'))
out = root / 'apple/App/Assets.xcassets'
out.mkdir(parents=True, exist_ok=True)
(out / 'Contents.json').write_text(json.dumps({'info': {'author': 'xcode', 'version': 1}}, indent=2))

seen = {}
for f in files:
    for m in re.finditer(r'<symbol id="([^"]+)"([^>]*)>(.*?)</symbol>', f.read_text(), re.S):
        seen.setdefault(m.group(1), (m.group(2), m.group(3)))

# disegni rivisti o nuovi (seconda passata del 25-12-2026): vincono su quelli del design system
ours = root / 'scripts/icone'
for f in ours.glob('*.svg'):
    seen[f.stem] = ('viewBox="0 0 24 24"', re.search(r'<svg[^>]*>(.*)</svg>', f.read_text(), re.S).group(1))

for name, (attrs, body) in sorted(seen.items()):
    vb = re.search(r'viewBox="([^"]+)"', attrs).group(1)
    w, h = vb.split()[2:]
    body = body.replace('currentColor', '#000')
    svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{vb}" width="{w}" height="{h}" '
           'fill="none" stroke="#000" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round">'
           f'{body}</svg>\n')
    d = out / f'icon-{name}.imageset'
    d.mkdir(exist_ok=True)
    (d / f'{name}.svg').write_text(svg)
    (d / 'Contents.json').write_text(json.dumps({
        'images': [{'filename': f'{name}.svg', 'idiom': 'universal'}],
        'info': {'author': 'xcode', 'version': 1},
        'properties': {'preserves-vector-representation': True, 'template-rendering-intent': 'template'},
    }, indent=2))
print(f'{len(seen)} icone in {out.relative_to(root)}')
