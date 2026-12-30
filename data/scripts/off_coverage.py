#!/usr/bin/env python3 -I
"""Misura quanti prodotti italiani comuni hanno calorie e macro completi in Open Food Facts.

Legge solo l'API pubblica, con il limite di 15 letture di prodotto e 10 ricerche al minuto.
Nessuna email né dato personale: User-Agent generico.
I codici NON sono inventati: vengono dall'elenco pubblico di Open Food Facts, (12 marche note, 2 prodotti l'una) e, per quattro insegne (Lidl, Conad, Coop, Esselunga), 4 prodotti l'una.
Limite dichiarato: un codice che Open Food Facts elenca esiste per costruzione; la misura dice quanto sono COMPLETE
le schede dei prodotti comuni, non quanti codici qualsiasi della spesa sarebbero trovati.
Uso: off_coverage.py out.json
"""
import json, sys, time, urllib.parse, urllib.request

UA = "WellCraft/0 (misura di copertura, app per iPhone)"
FIELDS = "code,product_name,product_name_it,brands,serving_quantity,nutriments,countries_tags"
last = [0.0]

def get(url, gap):
    wait = last[0] + gap - time.time()
    if wait > 0: time.sleep(wait)
    last[0] = time.time()
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "application/json"})
    for attempt in range(4):
        try:
            with urllib.request.urlopen(req, timeout=25) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            if e.code not in (429, 500, 502, 503, 504) or attempt == 3: raise
            time.sleep(30 * (attempt + 1))  # il servizio chiede di rallentare: si aspetta, non si insiste
        last[0] = time.time()

def search(extra, size):
    q = {"page_size": str(size), "fields": "code,product_name,brands", "countries_tags_en": "italy"}
    q.update(extra)
    return get("https://world.openfoodfacts.org/api/v2/search?" + urllib.parse.urlencode(q), 7)["products"]

def complete(n):
    num = lambda k: n.get(k) if isinstance(n.get(k), (int, float)) else None
    kcal = num("energy-kcal_100g") if num("energy-kcal_100g") is not None else (num("energy_100g") / 4.184 if num("energy_100g") is not None else None)
    return kcal is not None and all(num(k) is not None for k in ("proteins_100g", "carbohydrates_100g", "fat_100g"))

def main():
    cands, seen = [], set()
    def add(items, tag, limit):
        k = 0
        for p in items:
            c = p.get("code", "")
            if c in seen or not c.isdigit() or not 8 <= len(c) <= 14: continue
            seen.add(c); cands.append((c, tag)); k += 1
            if k == limit: break
    # Le ricerche larghe (tutto l'Italia, per categoria) danno 503: si cerca per marca, con ricerche piccole.
    for brand in ("barilla", "mulino-bianco", "ferrero", "de-cecco", "rio-mare", "parmalat", "galbani", "buitoni", "mutti", "san-benedetto", "findus", "kinder"):
        add(search({"brands_tags": brand}, 15), "marca nota " + brand, 2)
    for brand in ("lidl", "conad", "coop", "esselunga"):
        add(search({"brands_tags": brand}, 25), "marca insegna " + brand, 4)
    out = []
    for code, tag in cands:
        try:
            p = get(f"https://world.openfoodfacts.org/api/v2/product/{code}.json?fields={FIELDS}", 4.5).get("product") or {}
        except Exception as e:
            out.append({"code": code, "origine": tag, "errore": str(e)}); continue
        n = p.get("nutriments") or {}
        out.append({"code": code, "origine": tag, "nome": p.get("product_name_it") or p.get("product_name"),
                    "marca": (p.get("brands") or "").split(",")[0], "completo": bool(p) and complete(n),
                    "porzione": bool(p.get("serving_quantity"))})
    json.dump(out, open(sys.argv[1], "w"), ensure_ascii=False, indent=1)
    ok = sum(1 for r in out if r.get("completo"))
    print(f"{ok}/{len(out)} completi = {100*ok/len(out):.0f}%")

main()
