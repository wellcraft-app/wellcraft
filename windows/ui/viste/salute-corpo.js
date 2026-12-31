// La figura di Salute con i richiami alle misure (apple/App/HealthBodyMap.swift). Dice solo dove è stata presa una misura e qual era.
import { html, useEffect, useRef } from "../terze/preact-htm.js";
import { get } from "../nucleo.js";
import { s, f } from "../lingua.js";

/** Dove sta ogni misura sulla sagoma: lato, posizione (parti di larghezza e altezza), organo. */
const PUNTI = { sleep: ["sx", 0.44, 0.055, 40], spo2: ["sx", 0.42, 0.25, 42], temperature: ["sx", 0.3, 0.285], glucose: ["sx", 0.055, 0.575], heart_rate: ["dx", 0.55, 0.27, 43], pressure: ["dx", 0.8, 0.235] };
export const collocata = (id) => id in PUNTI;
const ALTA = 44, ORGANI = [40, 41, 42, 43, 44, 45, 46, 47, 48, 49];
const riquadri = new WeakMap();
/** Il riquadro della linea: i tracciati sono fatti di soli punti. */
function riquadroDi(d) {
  let r = riquadri.get(d); if (r) return r;
  const q = (d["0"] ?? "").match(/-?[\d.]+/g)?.map(Number) ?? []; let x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9;
  for (let i = 0; i + 1 < q.length; i += 2) { x0 = Math.min(x0, q[i]); x1 = Math.max(x1, q[i]); y0 = Math.min(y0, q[i + 1]); y1 = Math.max(y1, q[i + 1]); }
  r = q.length ? { x: x0, y: y0, w: x1 - x0, h: y1 - y0, vie: Object.fromEntries(Object.entries(d).map(([k, v]) => [k, new Path2D(v)])) } : { x: 0, y: 0, w: 215, h: 500, vie: {} };
  riquadri.set(d, r); return r;
}
const NIENTE = {};
function disponi(b, segni, w, h) {
  const k = Math.min((h - 6) / b.h, (w - (segni.length ? 150 : 6)) / b.w), x0 = (w - b.w * k) / 2, y0 = (h - b.h * k) / 2, lato = Math.max(66, x0 - 14), righe = [];
  for (const sx of [true, false]) {
    const l = segni.filter((m) => PUNTI[m.id] && (PUNTI[m.id][0] === "sx") === sx).map((m) => { const [, x, y] = PUNTI[m.id]; return { ...m, sx, px: x0 + x * b.w * k, py: y0 + y * b.h * k, y: y0 + y * b.h * k }; }).sort((a, z) => a.py - z.py);
    // Le etichette non si sovrappongono: scendono quanto basta, poi si risale dal fondo.
    l.forEach((q, i) => { q.y = Math.max(q.y, i ? l[i - 1].y + ALTA + 4 : ALTA / 2); });
    for (let i = l.length - 1; i >= 0; i--) l[i].y = Math.min(l[i].y, i === l.length - 1 ? h - ALTA / 2 : l[i + 1].y - ALTA - 4);
    righe.push(...l);
  }
  return { k, x0, y0, lato, righe };
}
function disegna(c, b, g, w, accesi, richiami) {
  const css = getComputedStyle(c.canvas), testo = css.getPropertyValue("--testo"), salute = css.getPropertyValue("--health"), piano = css.getPropertyValue("--piano"), linea = Math.max(1, Math.min(1.8, 0.6 + b.h * g.k * 0.003));
  const pieno = (q, a) => { if (b.vie[q]) { c.globalAlpha = a; c.fill(b.vie[q], "evenodd"); } };
  c.save(); c.translate(g.x0 - b.x * g.k, g.y0 - b.y * g.k); c.scale(g.k, g.k); c.lineCap = c.lineJoin = "round"; c.fillStyle = salute;
  pieno(31, 0.07); pieno(33, 0.07); pieno(32, 0.1); for (const o of ORGANI) pieno(o, accesi.has(o) ? 0.62 : 0.2);
  c.strokeStyle = testo; for (const [q, spesso, a] of [[50, 0.5, 0.75], [1, 0.7, 1], [0, 1, 1]]) if (b.vie[q]) { c.globalAlpha = a; c.lineWidth = (linea * spesso) / g.k; c.stroke(b.vie[q]); }
  c.restore(); if (!richiami) return;
  c.globalAlpha = 1; c.lineCap = c.lineJoin = "round";
  for (const l of g.righe) {
    const bordo = l.sx ? Math.min(g.lato + 5, l.px - 10) : Math.max(w - g.lato - 5, l.px + 10);
    c.beginPath(); c.moveTo(l.px, l.py); c.lineTo(bordo + (l.sx ? 10 : -10), l.y); c.lineTo(bordo, l.y);
    c.strokeStyle = piano; c.lineWidth = 3.5; c.stroke(); c.strokeStyle = salute; c.lineWidth = 1.2; c.stroke();
    for (const [r, col] of [[5.5, piano], [4, salute]]) { c.beginPath(); c.arc(l.px, l.py, r, 0, 7); c.fillStyle = col; c.fill(); }
  }
}
/** segni: [{ id, nome, valore, detto }]. Se la sagoma è più alta del suo posto sfuma sotto: le misure stanno tutte più su. */
export function CorpoSalute({ segni, larga, alta, apri }) {
  const h = Math.max(alta, Math.min(alta / 0.7, (larga - 216) / 0.45)), info = get("figura", { id: "health_front" }), d = info?.disegni?.[0] ?? NIENTE, b = riquadroDi(d), g = disponi(b, segni, larga, h), tela = useRef();
  const chiave = JSON.stringify(segni.map((m) => m.id));
  useEffect(() => {
    const e = tela.current, c = e.getContext("2d"), accesi = new Set(segni.map((m) => PUNTI[m.id]?.[3]).filter(Boolean));
    const via = () => { const k = devicePixelRatio || 1; e.width = Math.round(larga * k); e.height = Math.round(h * k); c.setTransform(k, 0, 0, k, 0, 0); c.clearRect(0, 0, larga, h); disegna(c, b, g, larga, accesi, segni.length > 0); };
    via(); const o = new MutationObserver(via); o.observe(document.documentElement, { attributeFilter: ["data-tema"] }); addEventListener("resize", via);
    return () => { o.disconnect(); removeEventListener("resize", via); };
  }, [d, larga, h, chiave]);
  return html`<div class=${"corpo-salute" + (h > alta + 8 ? " sfuma" : "")} style=${{ width: larga + "px", height: alta + "px" }} role=${segni.length ? "group" : "img"} aria-label=${segni.length ? f("Pannello corpo: misure registrate per %@", segni.map((m) => m.nome).join(", ")) : s("Pannello corpo: nessuna misura registrata")}>
    <canvas ref=${tela} style=${{ width: larga + "px", height: h + "px" }} aria-hidden="true" />
    ${g.righe.map((l) => html`<${Richiamo} key=${l.id} l=${l} lato=${g.lato} apri=${apri} />`)}</div>`;
}
/** Nome e valore accanto alla figura. Un valore lungo si stringe fino a tre quarti, poi si taglia. */
function Richiamo({ l, lato, apri }) {
  const d = useRef();
  useEffect(() => { for (const x of d.current.children) { x.style.fontSize = ""; const k = (lato - 1) / x.scrollWidth; if (k < 0.99) x.style.fontSize = parseFloat(getComputedStyle(x).fontSize) * Math.max(0.75, k) + "px"; } }, [l.valore, l.nome, lato]);
  return html`<button ref=${d} type="button" class=${l.sx ? "sx" : "dx"} style=${{ top: l.y - ALTA / 2 + "px", width: lato + "px" }} aria-label=${l.detto} onClick=${() => apri(l.id)}><small>${l.nome}</small><b>${l.valore}</b></button>`;
}
