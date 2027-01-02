// Tutti i movimenti dell'app, in un posto solo. Valori letti da mac/App/DeskMotion.swift, DeskUnfold.swift e apple/App/DesignSystem.swift (CraftMotion).
// Le molle di SwiftUI (risposta, smorzamento) diventano curve `linear()` calcolate con la stessa equazione: stessa durata, stesso leggero superamento.
//   nel CSS:  transition: transform var(--m-tap)        in JavaScript: anima(el, fotogrammi, "swap")
import { html, useEffect, useLayoutEffect, useRef, useState } from "./terze/preact-htm.js";

/** nome: [risposta, smorzamento] */
export const MOLLE = {
  tap: [0.22, 0.9], section: [0.34, 1], content: [0.32, 0.92], number: [0.4, 1], page: [0.42, 0.86],
  sheet: [0.4, 0.88], room: [0.4, 0.88], reflow: [0.4, 0.88], unfold: [0.4, 0.88], pop: [0.26, 0.9],
  bicchiere: [0.55, 0.58],   // apple/App/NutritionPage.swift, NutritionGlass
};
const ESCE = "cubic-bezier(0,0,.58,1)", ENTRA_ESCE = "cubic-bezier(.42,0,.58,1)";   // easeOut ed easeInOut di Apple
/** nome: [secondi, curva] */
export const CURVE = {
  fade: [0.18, ESCE], swap: [0.28, ENTRA_ESCE], guida: [0.18, ENTRA_ESCE], slide: [0.25, ENTRA_ESCE], apre: [0.22, ENTRA_ESCE], chiude: [0.42, ENTRA_ESCE],
  interruttore: [0.15, ESCE], disegno: [0.7, ESCE], turnEntra: [0.18, ESCE], turnEsce: [0.09, ESCE],
};
const sistema = matchMedia("(prefers-reduced-motion: reduce)"), parametri = new URLSearchParams(window.__TAURI__ ? "" : location.search);
/** Solo per le prove: `?lento=8` rallenta tutto, `?calmo` finge «Riduci movimento», `?fermo` non anima. */
const lento = +(parametri.get("lento") ?? 1), fermo = parametri.has("fermo");
export const calmo = () => sistema.matches || parametri.has("calmo");

/** Quanto manca all'arrivo dopo `t` secondi: 1 alla partenza, 0 a riposo. */
function resto([risposta, z], t) {
  const w = (2 * Math.PI) / risposta;
  if (z >= 1) return Math.exp(-w * t) * (1 + w * t);
  const d = w * Math.sqrt(1 - z * z);
  return Math.exp(-z * w * t) * (Math.cos(d * t) + ((z * w) / d) * Math.sin(d * t));
}
/** [secondi, curva] di una molla: finisce quando manca meno di un millesimo. */
export function molla(m) {
  let fine = 0; for (let t = 0; t < 3; t += 0.005) if (Math.abs(resto(m, t)) > 0.001) fine = t;
  fine = Math.ceil(fine * 100 + 1) / 100;
  // Senza `linear()` (WebView2 vecchia) una curva vicina, senza superamento.
  if (!CSS.supports("transition-timing-function", "linear(0, 1)")) return [fine * 0.8, "cubic-bezier(.22,.72,.18,1)"];
  const n = 40, p = Array.from({ length: n + 1 }, (_, i) => (i === n ? 1 : +(1 - resto(m, (fine * i) / n)).toFixed(4)));
  return [fine, `linear(${p.join(",")})`];
}
let tabella = {};
function calcola() {
  const calma = calmo();
  tabella = {};
  for (const [k, m] of Object.entries(MOLLE)) tabella[k] = fermo ? [0, "linear"] : !calma ? molla(m) : k === "room" || k === "reflow" || k === "bicchiere" ? [0, "linear"] : [0.15, ESCE];
  for (const [k, c] of Object.entries(CURVE)) tabella[k] = fermo ? [0, "linear"] : !calma ? c : k === "slide" || k === "interruttore" || k === "disegno" ? [0, "linear"] : k === "apre" || k === "chiude" || k.startsWith("turn") ? c : [Math.min(0.15, c[0]), c[1]];
  const r = document.documentElement;
  for (const [k, [t, c]] of Object.entries(tabella)) r.style.setProperty("--m-" + k, `${+(t * lento).toFixed(3)}s ${c}`);
  r.classList.toggle("calmo", calma);
}
calcola(); sistema.addEventListener?.("change", calcola);
/** Il ritardo di un disegno (`DrawIn(delay:)`, `lightsUp(after:)`): nessuno con «Riduci movimento». Per `transitionDelay` e `animationDelay`. */
export const ritardo = (secondi) => (fermo || calmo() ? 0 : +(secondi * lento).toFixed(3)) + "s";
export const tempo = (k) => (tabella[k]?.[0] ?? 0) * lento * 1000;
/** Anima con una curva dell'elenco; restituisce la promessa della fine. */
export function anima(el, fotogrammi, k, altro = {}) {
  if (!el || tempo(k) === 0) return Promise.resolve();
  const a = el.animate(fotogrammi, { duration: tempo(k), easing: tabella[k][1], fill: "both", ...altro });
  return a.finished.then(() => { if (altro.resta !== true) a.cancel(); }, () => {});
}

const SCARTO = { opacita: {}, pop: { transform: "scale(.97)" }, basso: { transform: "translateY(12px)" }, sotto: { transform: "translateY(100%)" }, lato: { transform: "translateX(100%)" } };
/** Che cosa si sposta se `w` occupa o lascia il suo posto: gli altri pezzi fino al riquadro, e la scheda che lo contiene (fuori dai riquadri della bacheca, che hanno già la loro misura). */
function intorno(w) {
  const parti = []; let e = w, scheda = null;
  while (e.parentElement && !e.matches(".dentro, .strato, dialog")) {
    for (const x of e.parentElement.children) if (x !== e && !x.matches(".copie")) parti.push(x);
    e = e.parentElement; if (e.closest(".bacheca") || e.matches(".strato, dialog")) continue;
    const st = getComputedStyle(e); if (st.boxShadow !== "none" || !/^(transparent|rgba\(0, 0, 0, 0\))$/.test(st.backgroundColor)) { scheda = e; break; }
  }
  const mis = () => { const o = e.getBoundingClientRect().top; return [parti.map((x) => x.getBoundingClientRect().top - o), scheda?.getBoundingClientRect().height]; };
  const con = mis(); w.style.display = "none"; const senza = mis(); w.style.display = "";
  return { con, senza, scorre(da, a, ritmo) {
    parti.forEach((x, i) => { const d = da[0][i] - a[0][i]; if (Math.abs(d) > 0.5) anima(x, [{ transform: `translateY(${d}px)` }, { transform: "none" }], ritmo); });
    if (scheda && Math.abs(da[1] - a[1]) > 0.5) anima(scheda, [{ height: da[1] + "px" }, { height: a[1] + "px" }], ritmo);
  } };
}
/** Un elemento che compare e scompare come con `.transition`. In dissolvenza lascia subito il posto: sfuma dov'era mentre il resto scorre (come in SwiftUI);
 *  con gli altri tipi resta fino alla fine del movimento.
 *  <${Presenza} su=${vero} tipo="pop" ritmo="pop">contenuto<//> */
export function Presenza({ su, tipo = "opacita", ritmo = "content", classe = "", children }) {
  const d = useRef(), ultimo = useRef(null), prima = useRef(null), [ce, setCe] = useState(!!su);
  if (su) ultimo.current = children;
  if (su && !ce) setCe(true);
  useLayoutEffect(() => {
    const w = d.current, el = w?.firstElementChild ?? w, nasce = prima.current === null; if (!el) { prima.current = !!su; return; }
    const via = { opacity: 0, ...(calmo() ? {} : SCARTO[tipo]) }, qui = { opacity: 1, transform: "none" };
    if (su) {
      w.style.display = ""; if (prima.current === true) return; prima.current = true;
      if (tipo === "opacita" && !nasce && tempo(ritmo)) senzaRischio(() => { const x = intorno(w); x.scorre(x.senza, x.con, ritmo); });
      anima(el, [via, qui], ritmo); return;
    }
    prima.current = false;
    if (tipo === "opacita") {
      if (tempo(ritmo)) senzaRischio(() => { const c = fotografa(el), x = intorno(w); w.style.display = "none"; x.scorre(x.con, x.senza, ritmo); sfumaVia(w.parentElement, [c], ritmo); });
      setCe(false); return;
    }
    let vivo = true; anima(el, [qui, via], ritmo, { resta: true }).then(() => vivo && setCe(false));
    return () => { vivo = false; el.getAnimations().forEach((a) => a.cancel()); };
  }, [!!su, ce]);
  return su || ce ? html`<div class=${"presenza " + classe} ref=${d} inert=${!su}>${su ? children : ultimo.current}</div>` : null;
}
/** Anelli e barre si disegnano una volta, la prima volta che si vedono (DrawIn): [quanto, classe]. Dopo, un dato che cambia usa la molla di sempre. */
export function useDisegno(d) {
  const [p, set] = useState(() => (fermo || calmo() ? 2 : 0));
  useEffect(() => {
    if (p === 2 || !d.current) return; let t = 0;
    const o = new IntersectionObserver(([e]) => { if (!e.isIntersecting) return; o.disconnect(); requestAnimationFrame(() => { set(1); t = setTimeout(() => set(2), tempo("disegno")); }); });
    o.observe(d.current); return () => { o.disconnect(); clearTimeout(t); };
  }, []);
  return [p ? 1 : 0, p === 2 ? "" : " disegna"];
}
/** Un grafico che si scopre una volta da sinistra a destra, un decimo dopo che lo si vede (`drawnOnce`, apple/App/DrawIn.swift: 0,7 s, ritardo 0,1 s). */
export function useScopre(d) {
  useLayoutEffect(() => {
    const e = d.current; if (!e || fermo || calmo()) return;
    e.style.clipPath = "inset(-40px 100% -40px -40px)";
    const o = new IntersectionObserver(([x]) => { if (!x.isIntersecting) return; o.disconnect(); e.style.clipPath = ""; anima(e, [{ clipPath: "inset(-40px 100% -40px -40px)" }, { clipPath: "inset(-40px -40px -40px -40px)" }], "disegno", { delay: 100 * lento }); });
    o.observe(e.parentElement); return () => o.disconnect();
  }, []);
}
/** Un segno che si accende dopo quelli che lo precedono, la prima volta che lo si vede (`lightsUp(after:)`, apple/App/DrawIn.swift). */
export function Accende({ dopo, children }) {
  const d = useRef();
  useLayoutEffect(() => {
    const e = d.current; if (fermo || calmo()) return;
    e.style.opacity = "0";
    const o = new IntersectionObserver(([x]) => { if (!x.isIntersecting) return; o.disconnect(); e.style.opacity = ""; anima(e, [{ opacity: 0, transform: "scale(.6)" }, { opacity: 1, transform: "none" }], "disegno", { delay: dopo * 1000 * lento }); });
    o.observe(e); return () => o.disconnect();
  }, []);
  return html`<span class="accende" ref=${d}>${children}</span>`;
}
/** Fa scorrere una pagina come `DeskScroller` (mac/App/DeskBoard.swift): 0,36 s, veloce all'inizio; se la persona scorre, comanda lei. */
export class Scorritore {
  inizio = null; arrivo = null; giro = 0;
  /** Porta in vista da `alto` a `basso` (dentro `el`); se non ci sta tutto vale l'inizio. */
  mostra(sc, el, alto, basso) {
    const zero = el.getBoundingClientRect().top - sc.getBoundingClientRect().top + sc.scrollTop, ora = sc.scrollTop, su = zero + alto - 14 - coperto(sc), giu = zero + basso + 14 - sc.clientHeight;
    const a = su < ora ? su : giu > ora ? Math.min(su, giu) : ora;
    this.inizio ??= ora; this.arrivo = a;
    if (Math.abs(a - ora) > 1) this.vai(sc, a);
  }
  /** Chiudendo si torna dove si era, se nel frattempo la persona non è andata altrove. */
  torna(sc) {
    const { inizio, arrivo } = this; if (inizio === null) return;
    this.inizio = this.arrivo = null;
    const y = sc.scrollTop, fine = Math.max(0, sc.scrollHeight - sc.clientHeight);
    if (this.giro || Math.abs(y - arrivo) < 3 || Math.abs(y - Math.min(arrivo, fine)) < 3) this.vai(sc, inizio);
  }
  vai(sc, a) {
    cancelAnimationFrame(this.giro);
    const da = sc.scrollTop, inizio = performance.now(), lungo = fermo || calmo() ? 1 : 360 * lento; let ultimo = da;
    const passo = (t) => {
      if (Math.abs(sc.scrollTop - ultimo) > 2) { this.giro = 0; return; }
      const k = Math.max(0, Math.min(1, (t - inizio) / lungo)); sc.scrollTop = da + (a - da) * (1 - (1 - k) ** 3); ultimo = sc.scrollTop;
      if (k < 1) this.giro = requestAnimationFrame(passo); else { this.giro = 0; if (this.arrivo !== null) this.arrivo = ultimo; }
    };
    this.giro = requestAnimationFrame(passo);
  }
}
// ── Ciò che esce: una copia ferma, sopra al resto, che sfuma mentre il nuovo entra (le due metà di `.transition(.opacity)`).
/** Un movimento che non riesce non deve mai fermare la schermata: si cambia di colpo. */
const senzaRischio = (fai) => { try { return fai(); } catch { return null; } };
const copia = (e) => senzaRischio(() => fotografa(e));
function fotografa(e) {
  const c = e.cloneNode(true), r = e.getBoundingClientRect(), veri = e.querySelectorAll("input, textarea, select, canvas"), finti = c.querySelectorAll("input, textarea, select, canvas");
  veri.forEach((v, i) => { const f = finti[i]; if (v.tagName === "CANVAS") { try { f.getContext("2d")?.drawImage(v, 0, 0); } catch {} } else { f.removeAttribute("name"); f.value = v.type === "file" ? "" : v.value; f.checked = v.checked; } });
  for (const x of [c, ...c.querySelectorAll("*")]) for (const a of ["id", "autofocus", "data-id", "data-k", "data-g", "data-riga", "data-pasto", "data-casella", "data-tauri-drag-region"]) x.removeAttribute(a);
  c.querySelectorAll("iframe, video, audio").forEach((x) => x.remove());
  const st = getComputedStyle(e); Object.assign(c.style, { position: "absolute", margin: "0", display: st.display, width: r.width + "px", height: r.height + "px", maxWidth: "none", minHeight: "0", transform: "none", animation: "none", visibility: "visible" });
  return { e, c, r, testo: e.textContent, opacita: +st.opacity };
}
/** Mette le copie dentro `dove` nel punto in cui stavano gli originali e le fa sfumare. */
function sfumaVia(dove, copie, ritmo) {
  if (!dove || !copie.length) return;
  const f = document.createElement("div"); f.className = "copie"; f.inert = true; f.setAttribute("aria-hidden", "true"); dove.append(f);
  const o = f.getBoundingClientRect();
  for (const { c, r, opacita, casa, o: era } of copie) { const q = casa === dove ? era : o; c.style.left = r.left - q.left + "px"; c.style.top = r.top - q.top + "px"; f.append(c); anima(c, [{ opacity: opacita }, { opacity: 0 }], ritmo, { resta: true }); }
  setTimeout(() => f.remove(), tempo(ritmo));
}
/** Un cambio di stato dentro `radice()`: le parti `sfuma` che spariscono si dissolvono e quelle nuove compaiono, le parti `sposta` scorrono dal posto di prima,
 *  le parti `altezza` cambiano misura; tutto con la stessa curva. La fotografia di prima si prende durante il disegno, quando la pagina è ancora quella vecchia. */
export function useTrapasso(radice, chiave, ritmo, { sfuma, sposta, altezza, soloEsce } = {}) {
  const era = useRef(chiave), foto = useRef(null), di = (r, q) => (q ? [...r.querySelectorAll(q)].filter((e) => !e.closest(".copie")) : []);
  if (era.current !== chiave && !foto.current && tempo(ritmo)) {
    const r = radice(); if (r) foto.current = senzaRischio(() => { const o = r.getBoundingClientRect(); return { copie: di(r, sfuma).flatMap((e) => { const c = copia(e), p = di(r, sposta).find((x) => x.contains(e)); return c && p ? { ...c, casa: p, o: p.getBoundingClientRect() } : c ?? []; }), posti: di(r, sposta).map((e) => { const q = e.getBoundingClientRect(); return [e, q.top - o.top, q.left - o.left]; }), alte: di(r, altezza).map((e) => [e, e.getBoundingClientRect().height]) }; });
  }
  useLayoutEffect(() => {
    if (era.current === chiave) return;
    era.current = chiave; const q = foto.current, r = radice(); foto.current = null; if (!q || !r) return;
    const o = r.getBoundingClientRect(), ora = di(r, sfuma), restano = new Set(q.copie.filter((x) => ora.includes(x.e) && x.testo === x.e.textContent).map((x) => x.e));
    for (const [e, y, x] of q.posti) { if (!e.isConnected) continue; const u = e.getBoundingClientRect(), dy = y - (u.top - o.top), dx = x - (u.left - o.left); if (Math.abs(dy) > 0.5 || Math.abs(dx) > 0.5) anima(e, [{ transform: `translate(${dx}px, ${dy}px)` }, { transform: "none" }], ritmo); }
    for (const [e, h] of q.alte) { const n = e.isConnected ? e.getBoundingClientRect().height : h; if (Math.abs(n - h) > 0.5) anima(e, [{ height: h + "px" }, { height: n + "px" }], ritmo); }
    if (!soloEsce) for (const e of ora) if (!restano.has(e)) anima(e, [{ opacity: 0 }, { opacity: 1 }], ritmo);
    // Ciò che stava dentro una parte che scorre sfuma scorrendo con lei; il resto sfuma dov'era.
    const via = q.copie.filter((x) => !restano.has(x.e)), case_ = new Set(via.map((x) => (x.casa?.isConnected ? x.casa : null)));
    for (const c of case_) sfumaVia(c ?? r, via.filter((x) => (x.casa?.isConnected ? x.casa : null) === c), ritmo);
  });
}
/** Fa scorrere `sc` fino ad `a` con una curva dell'elenco (`withAnimation { proxy.scrollTo }`). Se nel frattempo scorre la persona, comanda lei. */
const corse = new WeakMap();
function quanto(k) {
  const m = MOLLE[k], [t, c] = tabella[k];
  if (c.startsWith("linear(")) return (p) => (p >= 1 ? 1 : 1 - resto(m, p * t));
  const n = c.match(/cubic-bezier\(([^)]+)\)/)?.[1].split(",").map(Number); if (!n) return (p) => p;
  const B = (a, b, x) => 3 * a * x * (1 - x) ** 2 + 3 * b * x * x * (1 - x) + x ** 3;
  return (p) => { let giu = 0, su = 1; for (let i = 0; i < 22; i++) { const x = (giu + su) / 2; if (B(n[0], n[2], x) < p) giu = x; else su = x; } return B(n[1], n[3], (giu + su) / 2); };
}
export function scorri(sc, a, k = "content") {
  if (!sc) return; const da = sc.scrollTop, fine = Math.max(0, Math.min(a, sc.scrollHeight - sc.clientHeight)), ms = tempo(k); cancelAnimationFrame(corse.get(sc) ?? 0);
  if (Math.abs(fine - da) < 1) return; if (!ms) { sc.scrollTop = fine; return; }
  const q = quanto(k), inizio = performance.now(); let ultimo = da;
  const passo = (t) => { if (Math.abs(sc.scrollTop - ultimo) > 2) return; const p = Math.max(0, Math.min(1, (t - inizio) / ms)); sc.scrollTop = da + (fine - da) * q(p); ultimo = sc.scrollTop; if (p < 1) corse.set(sc, requestAnimationFrame(passo)); };
  corse.set(sc, requestAnimationFrame(passo));
}
/** Quanto, in alto, resta coperto dalla striscia dei pulsanti della finestra. */
const coperto = (sc) => parseFloat(getComputedStyle(sc).scrollPaddingTop) || 0;
/** Porta un elemento in vista: `inizio`, `centro` o `vicino` (il meno possibile). */
export function porta(e, dove = "centro", k = "content") {
  if (!e) return; let sc = e.parentElement; while (sc && !(/auto|scroll/.test(getComputedStyle(sc).overflowY) && sc.scrollHeight > sc.clientHeight)) sc = sc.parentElement; if (!sc) return;
  const r = e.getBoundingClientRect(), y = sc.scrollTop + r.top - sc.getBoundingClientRect().top, h = sc.clientHeight, c = coperto(sc);
  scorri(sc, dove === "inizio" ? y - c : dove === "centro" ? y - (h + c - r.height) / 2 : y - c < sc.scrollTop ? y - c : y + r.height > sc.scrollTop + h ? Math.min(y - c, y + r.height - h) : sc.scrollTop, k);
}
/** Quando `chiave` cambia, il contenuto di prima sfuma e al suo posto compare il nuovo; la prima volta no. */
export function useCambio(d, chiave, ritmo = "content") {
  const era = useRef(chiave), foto = useRef(null);
  if (era.current !== chiave && !foto.current && d.current && tempo(ritmo)) foto.current = copia(d.current);
  useLayoutEffect(() => { if (era.current === chiave) return; era.current = chiave; const q = foto.current; foto.current = null; if (!q || !d.current) return; anima(d.current, [{ opacity: 0 }, { opacity: 1 }], ritmo); sfumaVia(d.current.parentElement, [q], ritmo); });
}
/** Le righe di un modulo (figli con `data-k`) che si aggiungono, si tolgono o si scambiano scorrono al loro posto; la nuova compare e quella tolta sfuma
 *  (`withAnimation(DeskMotion.reflow)`, mac/App/MacPlanEditor.swift). Restituisce il riferimento per il contenitore. */
export function useScorri(chiave, ritmo = "reflow") {
  const d = useRef(), era = useRef(null), ultima = useRef(chiave);
  useLayoutEffect(() => {
    const righe = [...(d.current?.querySelectorAll(":scope > [data-k]") ?? [])], ora = new Map(righe.map((e) => [e.dataset.k, { e, y: e.offsetTop }])), prima = era.current; era.current = ora;
    if (!prima || ultima.current === chiave) return;
    ultima.current = chiave;
    for (const [k, { e, y }] of ora) { const v = prima.get(k); if (!v) anima(e, [{ opacity: 0 }, { opacity: 1 }], ritmo); else if (v.y !== y) anima(e, [{ transform: `translateY(${v.y - y}px)` }, { transform: "none" }], ritmo); }
    for (const [k, v] of prima) if (!ora.has(k) && tempo(ritmo)) { const c = v.e.cloneNode(true); c.removeAttribute("data-k"); c.inert = true; Object.assign(c.style, { position: "absolute", top: v.y + "px", left: "0", right: "0", pointerEvents: "none" }); d.current.append(c); anima(c, [{ opacity: 1 }, { opacity: 0 }], ritmo).then(() => c.remove()); }
  });
  return d;
}
