// Il disegno di un esercizio (apple/App/FigureView.swift). I tracciati li legge il ponte (`figura`), qui si disegnano e basta. Rapporto 6:5.
//   <${Figura} nome="Panca piana" muscolo="Petto" secondari="Tricipiti, Spalle" largo=${92} animata />
//   `vista`: lato, fronte, retro · `sinistra`: il lato da mostrare (se la figura è dall'altro, si specchia)
//   Se l'esercizio non ha una figura propria si vede il corpo con il muscolo in tinta: mai l'esecuzione di un altro.
//   <${Corpo} livelli=${{ Petto: .85 }} lati=${["front", "back"]} largo alto />   il corpo con i muscoli in tinta (0…1)
//   <${FiguraStretching} nome zona largo animata sinistra />
//   figuraDi(nome)   i dati della figura (con `viste`), nullo se non c'è, undefined finché non è arrivata
import { html, useEffect, useRef } from "./terze/preact-htm.js";
import { get } from "./nucleo.js";
import { s, f, specie } from "./lingua.js";
import { calmo } from "./movimento.js";

const MUSCOLI = { petto: 11, addome: 12, schiena: 13, spalle: 14, bicipiti: 15, tricipiti: 16, quadricipiti: 17, femorali: 18, glutei: 19, polpacci: 20 };
const muscolo = (x) => MUSCOLI[String(x ?? "").trim().toLowerCase()], DIETRO = new Set([13, 16, 18, 19, 20]);
export const figuraDi = (nome, vista) => get("figura", vista ? { nome, vista } : { nome });

const percorsi = new WeakMap();
const tracciati = (d) => { let p = percorsi.get(d); if (!p) percorsi.set(d, p = Object.fromEntries(Object.entries(d).map(([k, v]) => [k, new Path2D(v)]))); return p; };
function disegna(c, x0, w, h, info, d, livelli, corpo) {
  const css = getComputedStyle(c.canvas), testo = css.getPropertyValue("--testo"), tinta = css.getPropertyValue("--training"), scuro = document.documentElement.dataset.tema === "scuro", p = tracciati(d);
  const linea = corpo ? Math.max(.75, Math.min(1.6, .55 + h * .004)) : Math.max(.75, Math.min(2, .6 + w * .005)), k = Math.min((w - 2 * linea) / info.larga, (h - 2 * linea) / info.alta), ricca = corpo ? h >= 110 : w >= 150;
  const pieno = (q, colore, a) => { if (p[q]) { c.globalAlpha = a; c.fillStyle = colore; c.fill(p[q], "evenodd"); } };
  c.save(); c.translate(x0 + (w - info.larga * k) / 2, (h - info.alta * k) / 2); c.scale(k, k);
  if (ricca) pieno(33, testo, scuro ? .1 : .07);
  pieno(32, testo, scuro ? .1 : .07); pieno(34, testo, .82);
  if (corpo || w >= 100) for (const [m, v] of Object.entries(livelli)) if (v > 0) pieno(m, tinta, v);
  if (!corpo) pieno(30, testo, scuro ? .16 : .12);
  c.globalAlpha = 1; c.strokeStyle = testo; c.lineCap = c.lineJoin = "round";
  for (const [q, spesso] of [[3, .5], [1, .7], [0, 1], [2, 1]]) if (p[q] && (q !== 3 || ricca) && !(corpo && q === 2)) { c.lineWidth = (linea * spesso) / k; c.stroke(p[q]); }
  c.restore();
}
/** Fermo all'inizio, va, fermo alla fine, torna. I fotogrammi hanno già l'andamento morbido. */
function fotogramma(t, i) {
  const n = i.fotogrammi, q = i.secondi;
  if (i.ciclo) return Math.min(n - 1, Math.floor(((t % q) / q) * n));
  if (i.sola_andata) return Math.max(0, Math.min(n - 1, Math.floor((((t % (q + 1.4)) - .5) / q) * n)));
  const fine = i.tenuta ?? .45, x = t % (2 * q + .45 + fine);
  if (x < .45) return 0;
  if (x < .45 + q) return Math.min(n - 1, Math.floor(((x - .45) / q) * n));
  if (x < .45 + fine + q) return n - 1;
  return Math.max(0, n - 1 - Math.floor(((x - .45 - fine - q) / q) * n));
}
const primaPosa = (i) => { for (let t = 0; t <= 2 * i.secondi + 1; t += 1 / 30) if (fotogramma(t, i) === i.riposo) return t; return 0; };

/** Un foglio da disegno nitido a ogni scala dello schermo, che si ridisegna quando cambia il tema. */
function useTela(largo, alto, fai, dipende) {
  const d = useRef();
  useEffect(() => {
    const e = d.current; if (!e) return; const c = e.getContext("2d"); let ferma = () => {};
    const via = () => { ferma(); const k = devicePixelRatio || 1; e.width = Math.round(largo * k); e.height = Math.round(alto * k); const pulito = (g) => { c.setTransform(k, 0, 0, k, 0, 0); c.clearRect(0, 0, largo, alto); g(c); }; ferma = fai(pulito) ?? (() => {}); };
    via(); const o = new MutationObserver(via); o.observe(document.documentElement, { attributeFilter: ["data-tema"] }); addEventListener("resize", via);
    return () => { ferma(); o.disconnect(); removeEventListener("resize", via); };
  }, dipende);
  return d;
}
export function Corpo({ livelli, lati = ["front", "back"], largo = 92, alto = 80, etichetta }) {
  const parti = lati.map((l) => get("figura", { id: "body_" + l })), liv = {};
  for (const [m, v] of Object.entries(livelli)) { const q = muscolo(m) ?? (Number(m) || null); if (q) liv[q] = Math.max(liv[q] ?? 0, v); }
  const d = useTela(largo, alto, (pulito) => pulito((c) => parti.forEach((i, n) => i && disegna(c, (n * largo) / lati.length, largo / lati.length, alto, i, i.disegni[0], liv, true))), [largo, alto, JSON.stringify(liv), ...parti]);
  return html`<canvas ref=${d} class="figura" style=${{ width: largo + "px", height: alto + "px" }} role=${etichetta ? "img" : null} aria-label=${etichetta} aria-hidden=${etichetta ? null : "true"} />`;
}
export function Figura({ nome, muscolo: m = "", secondari = "", largo = 92, alto = largo / 1.2, animata, vista, sinistra, muta = true }) {
  const mossa = animata && !calmo(), ferma = figuraDi(nome, vista), tutta = mossa && ferma && ferma.fotogrammi > 1 ? get("figura", { nome, ...(vista ? { vista } : {}), tutti: true }) : null, i = tutta || ferma, liv = {};
  for (const x of Array.isArray(secondari) ? secondari : String(secondari ?? "").split(",")) if (muscolo(x)) liv[muscolo(x)] = .28;
  if (muscolo(m)) liv[muscolo(m)] = .85;
  const d = useTela(largo, alto, (pulito) => {
    if (!i) return;
    if (!tutta) return pulito((c) => disegna(c, 0, largo, alto, i, i.disegni[0], liv));
    const da = performance.now() / 1000 - primaPosa(i); let giro, prima = -1;
    const passo = () => { const q = fotogramma(performance.now() / 1000 - da, i); if (q !== prima) { prima = q; pulito((c) => disegna(c, 0, largo, alto, i, i.disegni[q], liv)); } giro = requestAnimationFrame(passo); };
    passo(); return () => cancelAnimationFrame(giro);
  }, [i, largo, alto, JSON.stringify(liv)]);
  if (ferma === null) return html`<${Corpo} livelli=${Object.fromEntries(Object.entries(liv))} lati=${[DIETRO.has(muscolo(m)) ? "back" : "front"]} largo=${largo} alto=${alto} etichetta=${muta ? null : f("Muscolo: %@", specie(m))} />`;
  const specchio = sinistra !== undefined && sinistra !== null && i?.sinistra != null && i.sinistra !== sinistra;
  return html`<canvas ref=${d} class="figura" style=${{ width: largo + "px", height: alto + "px", transform: specchio ? "scaleX(-1)" : null }} role=${muta ? null : "img"} aria-label=${muta ? null : f("Figura: %@", s(nome))} aria-hidden=${muta ? "true" : null} />`;
}
export const FiguraStretching = ({ nome, zona, largo = 56, animata, sinistra }) => html`<${Figura} nome=${nome} muscolo=${["spalle", "petto", "schiena", "polpacci"].includes(zona) ? zona : ""} largo=${largo} animata=${animata} sinistra=${sinistra} />`;
