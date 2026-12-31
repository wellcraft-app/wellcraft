// La griglia dei riquadri: apple/App/DeskGrid.swift riportata riga per riga. Logica pura, senza pagina: la provano strumenti/prova-griglia.mjs.
// Un riquadro: { id, spans, start, extra, after, top }. Un posto: { id, span, x, y, w, h }.
export const RIGA = 186, SPAZIO = 14, LARGA = 2600, LATO = 26;
export const TILE = { pad: 16, lato: 20, testa: 44, raggio: 22 };

export const colonneDi = (s) => (s === "full" ? 4 : s === "wide" || s === "large" || s === "big" ? 2 : 1);
export const righeDi = (s, n) => (s === "high" || s === "big" ? 3 : s === "tall" || s === "large" || (s === "full" && n < 3) ? 2 : 1);
const MISURE = ["small", "tall", "high", "wide", "large", "big", "full"];
const PROPRIE = { costanza: [["tall", "full"], "full"], sette: [["full"], "full"] };

/** riquadro("adesso", ["tall", "large"], { start, extra, after, top }) */
export function riquadro(id, spans, o = {}) {
  const propri = spans.length > 1 && Object.hasOwn(PROPRIE, id) ? PROPRIE[id] : null, lista = propri ? propri[0] : spans.length ? spans : ["small"];
  return { ...o, id, spans: lista, start: propri ? propri[1] : o.start ?? lista[0] };
}
const adatta = (salvata, w) => (w.spans.includes(salvata) ? salvata : colonneDi(salvata) >= colonneDi(w.spans.at(-1)) ? w.spans.at(-1) : w.spans[0]);
/** Il nome di una misura dipende da quante ne ha il riquadro. */
export const nomeMisura = (w, x) => { const i = w.spans.indexOf(x); return i <= 0 ? "Piccolo" : i === w.spans.length - 1 ? "Grande" : "Medio"; };

export const iniziale = (ws) => ({ order: ws.map((w) => w.id), spans: {}, hidden: [] });
export function leggiDisposizione(testo, ws) {
  let l; try { l = JSON.parse(testo); } catch { l = null; }
  if (!l || !Array.isArray(l.order)) return iniziale(ws);
  let order = [...new Set([...l.order, ...ws.map((w) => w.id)].filter(Boolean))];
  const cima = ws.filter((w) => w.top).map((w) => w.id), mancano = cima.filter((x) => !l.order.includes(x));
  if (mancano.length) { order = order.filter((x) => !mancano.includes(x)); let n = 0; while (cima.includes(order[n])) n++; order.splice(n, 0, ...mancano); }
  for (const w of ws) if (!l.order.includes(w.id) && w.after) { order = order.filter((x) => x !== w.id); const i = order.indexOf(w.after); order.splice(i < 0 ? order.length : i + 1, 0, w.id); }
  return { order: solleva(order, ws), spans: { ...l.spans }, hidden: [...(l.hidden ?? [])], ...(l.added ? { added: [...l.added] } : {}) };
}
/** «Genera» sta in cima senza una programmazione e terzo quando c'è. */
function solleva(order, ws) {
  const g = "genera", ora = ws.filter((w) => w.top).map((w) => w.id), resto = ora.filter((x) => x !== g);
  if (!ora.includes(g) || resto.length !== 2) return order;
  const miei = new Set(ws.map((w) => w.id)), fine = Math.max(0, order.findLastIndex((x) => ora.includes(x))), seguono = [];
  let ultimo = "";
  for (const id of order.slice(0, fine)) { if (ultimo && (ws.find((w) => w.id === id)?.after === ultimo || !miei.has(id))) seguono.push([id, ultimo]); ultimo = id; }
  const via = new Set(seguono.map((x) => x[0])), testa = order.filter((x) => miei.has(x) && !via.has(x)).slice(0, 3), uguale = (a, b) => a.join("\n") === b.join("\n");
  if (uguale(testa, ora) || !(uguale(testa, [g, ...resto]) || uguale(testa, [...resto, g]))) return order;
  const out = [...ora, ...order.filter((x) => !ora.includes(x) && !via.has(x))];
  for (const [id, dopo] of seguono) { const i = out.indexOf(dopo); out.splice((i < 0 ? out.length - 1 : i) + 1, 0, id); }
  return out;
}
const via = (l, w) => l.hidden.includes(w.id) || (!!w.extra && !(l.added ?? []).includes(w.id));
export const visibili = (l, ws) => l.order.map((id) => ws.find((w) => w.id === id)).filter((w) => w && !via(l, w));
export const nascosti = (l, ws) => ws.filter((w) => via(l, w));
export function maiVuota(l, ws) {
  if (!ws.length || visibili(l, ws).length) return l;
  const miei = new Set(ws.map((w) => w.id));
  return l.order.some((x) => !miei.has(x) && !l.hidden.includes(x)) ? { ...l, hidden: l.hidden.filter((x) => !miei.has(x)) } : l;
}
export const misura = (l, w) => (MISURE.includes(l.spans[w.id]) ? adatta(l.spans[w.id], w) : w.start);
/** Testo da salvare: lo stesso formato del Mac, chiavi in ordine. */
export const scriviDisposizione = (l) => JSON.stringify({ ...(l.added ? { added: [...l.added].sort() } : {}), hidden: [...l.hidden].sort(), order: l.order, spans: Object.fromEntries(Object.entries(l.spans).sort(([a], [b]) => (a < b ? -1 : 1))) });

// Modifiche: ognuna restituisce una disposizione nuova.
export function ridimensiona(l, w, m) { if (!w.spans.includes(m)) return l; const spans = { ...l.spans }; if (m === w.start) delete spans[w.id]; else spans[w.id] = m; return { ...l, spans }; }
export const nascondi = (l, id) => (l.order.includes(id) ? { ...l, hidden: [...new Set([...l.hidden, id])], ...(l.added ? { added: l.added.filter((x) => x !== id) } : {}) } : l);
export function aggiungi(l, id) {
  if (!l.hidden.includes(id) && (l.added ?? []).includes(id)) return l;
  return { ...l, hidden: l.hidden.filter((x) => x !== id), added: [...new Set([...(l.added ?? []), id])], order: [...l.order.filter((x) => x !== id), id] };
}
export function sposta(l, id, posto, ws) {
  if (!visibili(l, ws).some((w) => w.id === id)) return l;
  const order = l.order.filter((x) => x !== id), resto = visibili({ ...l, order }, ws).map((w) => w.id), i = Math.max(0, Math.min(posto, resto.length));
  if (i < resto.length) order.splice(order.indexOf(resto[i]), 0, id); else if (resto.length) order.splice(order.indexOf(resto.at(-1)) + 1, 0, id); else order.push(id);
  return { ...l, order };
}
export function passo(l, id, di, ws) { const v = visibili(l, ws).map((w) => w.id), i = v.indexOf(id); return i < 0 || i + di < 0 || i + di >= v.length ? l : sposta(l, id, i + di, ws); }

export const colonne = (larga, max = 4) => Math.min(max, larga >= 1800 ? 4 : larga >= 900 ? 3 : larga >= 580 ? 2 : 1);

/** Ognuno nel primo posto libero in cui sta; i buchi rimasti in mezzo li copre un vicino, allargandosi. `lista`: [{ id, span }]. */
export function impila(lista, n, larghi = {}, bassi = new Set()) {
  n = Math.max(1, n);
  const out = [], g = [];
  const libero = (x, y) => y >= g.length || g[y][x] === null;
  const prendi = (i) => { const p = out[i]; while (g.length < p.y + p.h) g.push(Array(n).fill(null)); for (let y = p.y; y < p.y + p.h; y++) for (let x = p.x; x < p.x + p.w; x++) g[y][x] = i; };
  const tutti = (a, da, prova) => { for (let i = 0; i < a; i++) if (!prova(da + i)) return false; return true; };
  for (const { id, span } of lista) {
    const w = Math.min(n, colonneDi(span) + (larghi[id] ?? 0)), h = bassi.has(id) ? 1 : righeDi(span, n);
    cerca: for (let y = 0; ; y++) for (let x = 0; x <= n - w; x++) if (tutti(h, y, (cy) => tutti(w, x, (cx) => libero(cx, cy)))) { out.push({ id, span, x, y, w, h }); prendi(out.length - 1); break cerca; }
  }
  const cresci = (i, dx, dy, dw, dh) => {
    if (i === null || i === undefined) return false;
    const q = out[i], p = { ...q, x: q.x + dx, y: q.y + dy, w: q.w + dw, h: q.h + dh };
    if (p.y + p.h > g.length) return false;
    for (let cy = p.y; cy < p.y + p.h; cy++) for (let cx = p.x; cx < p.x + p.w; cx++) if (!(libero(cx, cy) || g[cy][cx] === i)) return false;
    out[i] = p; prendi(i); return true;
  };
  for (let y = 0; y < g.length - 1; y++) for (let x = 0; x < n; x++) {
    if (g[y][x] !== null) continue;
    if (x > 0 && cresci(g[y][x - 1], 0, 0, 1, 0)) continue;
    if (x < n - 1 && cresci(g[y][x + 1], -1, 0, 1, 0)) continue;
    if (y > 0 && cresci(g[y - 1][x], 0, 0, 0, 1)) continue;
    if (cresci(g[y + 1][x], 0, -1, 0, 1)) continue;
    const i = n > 1 ? g[y][x > 0 ? x - 1 : x + 1] : null;
    if (i !== null && out[i].w < n && Object.values(larghi).reduce((a, b) => a + b, 0) < lista.length * n) return impila(lista, n, { ...larghi, [out[i].id]: (larghi[out[i].id] ?? 0) + 1 }, bassi);
  }
  const y = g.length - 1;
  if (y >= 0) for (let x = 0; x < n; x++) {
    if (g[y][x] !== null) continue;
    for (const i of [x > 0 ? g[y][x - 1] : null, x < n - 1 ? g[y][x + 1] : null]) {
      if (i === null) continue;
      const p = out[i];
      if (!tutti(p.h, p.y, (cy) => g[cy][x] === null)) continue;
      out[i] = { ...p, x: Math.min(p.x, x), w: p.w + 1 }; prendi(i); break;
    }
  }
  return out;
}
const somma = (righe, da, a, gap) => righe.slice(da, a).reduce((t, h) => t + h + gap, 0);

/** Quanto è alta ogni riga. `alto(p)`: l'altezza del contenuto, o null se non si sa ancora. */
export function righe(posti, riga, gap, alto) {
  const n = Math.max(0, ...posti.map((p) => p.y + p.h));
  if (!alto) return Array(n).fill(riga);
  const out = Array(n).fill(0);
  for (const p of posti) if (p.h === 1) out[p.y] = Math.max(out[p.y], alto(p) ?? riga);
  for (const p of posti.filter((q) => q.h > 1).sort((a, b) => a.y + a.h - b.y - b.h)) {
    const piu = Math.max(0, (alto(p) ?? p.h * (riga + gap) - gap) - (somma(out, p.y, p.y + p.h, gap) - gap));
    const solo = posti.every((q) => q.h === 1 || q.y >= p.y + p.h || q.y + q.h <= p.y || (q.y === p.y && q.h === p.h));
    for (let y = solo ? p.y : p.y + p.h - 1; y < p.y + p.h; y++) out[y] += solo ? piu / p.h : piu;
  }
  return out;
}
const VUOTO = 90;
function incastro(lista, n, riga, gap, alto) {
  const niente = { bassi: new Set(), larghi: {} };
  if (n <= 1) return niente;
  const parte = impila(lista, n), propria = {};
  for (const p of parte) { const h = alto(p); if (h != null) propria[p.id] = h; }
  const vuoto = (posti) => {
    const a = (p) => alto(p) ?? propria[p.id] ?? null, rr = righe(posti, riga, gap, a);
    let max = 0, tot = 0;
    for (const p of posti) { const e = Math.max(0, somma(rr, p.y, p.y + p.h, gap) - gap - (a(p) ?? Infinity)); max = Math.max(max, e); tot += e * e * p.w; }
    return { max, tot };
  };
  let ora = niente, minimo = vuoto(parte);
  if (!(minimo.max > VUOTO)) return niente;
  const bassi = lista.filter((l) => righeDi(l.span, n) > 1 && (propria[l.id] ?? Infinity) <= riga * 1.5).map((l) => l.id);
  const larghi = lista.filter((l) => colonneDi(l.span) > 1 && colonneDi(l.span) < n).map((l) => ({ bassi: new Set(), larghi: { [l.id]: n - colonneDi(l.span) } }));
  const insieme = (a, b) => ({ bassi: new Set([...a.bassi, ...b.bassi]), larghi: { ...b.larghi, ...a.larghi } });
  const firma = (a) => JSON.stringify([[...a.bassi].sort(), Object.entries(a.larghi).sort()]);
  const coppie = larghi.flatMap((a, i) => larghi.slice(i + 1).map((b) => insieme(a, b)));
  for (const mosse of [[...bassi.map((x) => ({ bassi: new Set([x]), larghi: {} })), { bassi: new Set(bassi), larghi: {} }], [...larghi, ...coppie]]) while (minimo.max > VUOTO) {
    let migliore = null;
    for (const m of mosse) { const x = insieme(ora, m); if (firma(x) === firma(ora)) continue; const e = vuoto(impila(lista, n, x.larghi, x.bassi)); if (!migliore || e.tot < migliore[1].tot) migliore = [x, e]; }
    if (!migliore || !(migliore[1].tot < minimo.tot * 0.8)) break;
    [ora, minimo] = migliore;
  }
  return ora;
}

/** La bacheca in punti. `aperto`: { id, grande, alto } di un riquadro aperto sul posto. Restituisce { posti, cornici, righe, alto }. */
export function mappa(lista, n, larga, riga, gap, alto, aperto) {
  n = Math.max(1, n);
  const una = (larga - gap * (n - 1)) / n, inc = alto ? incastro(lista, n, riga, gap, alto) : { bassi: new Set(), larghi: {} };
  const chiusi = impila(lista, n, inc.larghi, inc.bassi), rr = righe(chiusi, riga, gap, alto);
  const cornice = (p, r) => ({ x: p.x * (una + gap), y: somma(r, 0, p.y, gap), w: p.w * (una + gap) - gap, h: somma(r, p.y, p.y + p.h, gap) - gap });
  let out = { posti: chiusi, cornici: Object.fromEntries(chiusi.map((p) => [p.id, cornice(p, rr)])), righe: rr, gap };
  const p = aperto && chiusi.find((q) => q.id === aperto.id);
  if (p && aperto.grande) {
    let taglio = p.y;
    for (;;) { const su = chiusi.filter((q) => q.id !== p.id && q.y < taglio && q.y + q.h > taglio).map((q) => q.y); if (!su.length) break; taglio = Math.min(...su); }
    const sopra = chiusi.filter((q) => q.id !== p.id && q.y + q.h <= taglio), restano = new Set(sopra.map((q) => q.id));
    const sotto = impila(lista.filter((l) => l.id !== p.id && !restano.has(l.id)), n, inc.larghi, inc.bassi);
    const cima = somma(rr, 0, taglio, gap), h = Math.max(aperto.alto, alto ? 60 : riga), rs = righe(sotto, riga, gap, alto);
    out = { posti: [...sopra, { ...p, x: 0, y: taglio, w: n, h: 1 }, ...sotto], cornici: { [p.id]: { x: 0, y: cima, w: larga, h } }, righe: rr, gap };
    for (const a of sopra) out.cornici[a.id] = cornice(a, rr);
    for (const b of sotto) { const c = cornice(b, rs); c.y += cima + h + gap; out.cornici[b.id] = c; }
  } else if (p) {
    const ultima = p.y + p.h - 1, piu = Math.max(0, aperto.alto - cornice(p, rr).h);
    for (const q of chiusi) { if (q.y > ultima) out.cornici[q.id].y += piu; else if (q.y + q.h > ultima) out.cornici[q.id].h += piu; }
  }
  out.alto = Math.max(0, ...Object.values(out.cornici).map((c) => c.y + c.h));
  return out;
}
/** Un'altezza in punti, contata in righe con i decimali. */
export function linea(m, y) { let su = 0; for (let i = 0; i < m.righe.length; i++) { const h = m.righe[i] + m.gap; if (y < su + h) return i + (y - su) / h; su += h; } return m.righe.length + Math.max(0, y - su) / 200; }
/** Dove cade un riquadro trascinato: x e y in celle, con i decimali. */
export function bersaglio(id, x, y, posti) {
  const resto = posti.filter((p) => p.id !== id), sopra = posti.find((p) => x >= p.x && x < p.x + p.w && y >= p.y && y < p.y + p.h), da = posti.findIndex((p) => p.id === id);
  if (!sopra) return resto.filter((p) => p.y + p.h <= y || (p.y <= y && p.x + p.w / 2 < x)).length;
  if (sopra.id === id) return da < 0 ? resto.length : da;
  const i = resto.indexOf(sopra);
  return Math.max(0, da) <= i ? i + 1 : i;
}
