// La pagina di un'area (mac/App/DeskBoard.swift): testata a colori e, sotto, la bacheca dei riquadri. Si spostano, cambiano formato e si nascondono.
import { html, useEffect, useLayoutEffect, useRef, useState } from "./terze/preact-htm.js";
import * as G from "./griglia.js";
import { Icona, Tasto, MenuTasto, MenuPunto } from "./componenti.js";
import { apertura, Posto } from "./apertura.js";
import { notifica, ricordo } from "./nucleo.js";
import { s, f } from "./lingua.js";
import { Schede } from "./schede.js";
import { TastiNota, CampoNota, notaAperta } from "./nota.js";
import { annuncia } from "./annuncio.js";
import { anima, ritardo, tempo, Scorritore, useTrapasso } from "./movimento.js";
import { Guardia } from "./guardia.js";
import { useStrato } from "./palco.js";

// ── Disposizioni salvate, una per pagina, su questo computer.
const testi = new Map(), prima = new Map(), conosciuti = new Map();
/** Ciò che altri moduli mettono nella pagina, senza import circolari. */
export const agganci = { domanda: null };
export const disposizioni = {
  modifica: null, cambiata: () => {},
  salvata: (p) => (testi.has(p) ? testi.get(p) : ricordo.leggi("desk.board." + p)),
  di(p, ws) { conosciuti.set(p, ws); return G.maiVuota(G.leggiDisposizione(this.salvata(p), ws), ws); },
  tieni(p, testo) { testi.set(p, testo); ricordo.scrivi("desk.board." + p, testo); notifica(); },
  ricevi(p, testo) { prima.delete(p); this.tieni(p, testo); },
  cambia(p, ws, fn) { const l = fn(this.di(p, ws)); prima.delete(p); this.tieni(p, G.scriviDisposizione(l)); this.cambiata(p); },
  ripristina(p, ws) { const era = this.di(p, ws); this.tieni(p, G.scriviDisposizione(G.iniziale(ws))); prima.set(p, era); this.cambiata(p); },
  annulla(p) { const l = prima.get(p); if (l) { prima.delete(p); this.tieni(p, G.scriviDisposizione(l)); this.cambiata(p); } },
  pagine: () => [...conosciuti.keys()],
  puoAnnullare: (p) => prima.has(p),
  personalizza(p) { apertura.lascia(() => { this.modifica = p; notifica(); }); },
  fatto() { const p = this.modifica; this.modifica = null; prima.clear(); notifica(); if (p) this.cambiata(p); },
  uguali(p, a, b) { if (a === b) return true; const w = conosciuti.get(p); if (!w?.length) return false; const x = G.leggiDisposizione(a, w), y = G.leggiDisposizione(b, w), vx = G.visibili(x, w), vy = G.visibili(y, w); return vx.map((q) => q.id).join() === vy.map((q) => q.id).join() && vx.every((q) => G.misura(x, q) === G.misura(y, q)); },
  iniziale: (p) => (conosciuti.has(p) ? G.scriviDisposizione(G.iniziale(conosciuti.get(p))) : null),
  dimentica(pp) { for (const p of pp) { testi.delete(p); ricordo.scrivi("desk.board." + p, null); } prima.clear(); notifica(); },
};
addEventListener("keydown", (e) => { if (e.key === "Escape" && !e.defaultPrevented && disposizioni.modifica) { e.preventDefault(); disposizioni.fatto(); } });

/** Lo spazio di un riquadro: il contenuto si adatta a questo. `alta` è il massimo da cui contare quante voci mostrare. */
export const cella = (span, larga, alta) => { const interno = alta - G.TILE.pad * 2 - G.TILE.testa; return { span, larga, alta, dentro: larga - G.TILE.lato * 2, alto: alta > G.RIGA * 1.5, interno, righe: (h, meno = 0) => Math.max(0, Math.floor((interno - meno) / h)) }; };

/** Testata a colori, uguale in tutte le pagine di un'area. `coda`: i comandi della pagina (classe `sulla-testata`). */
export function Testata({ area, titolo, dettaglio, didascalia, coda, modifica, vassoio, luogo, indietro }) {
  const nota = luogo && !modifica, qui = useRef(), stato = `${!!modifica}|${notaAperta()}`, era = useRef(!!modifica), ritmo = era.current !== !!modifica ? "pop" : "reflow";
  useEffect(() => { era.current = !!modifica; });
  // Aprendo la nota o «Personalizza» la fascia cambia altezza, il resto scende e i pezzi sfumano, tutto insieme (DeskNote.swift:37, DeskBoard.swift:236 e 320).
  useTrapasso(() => qui.current?.parentElement, stato, ritmo, { sfuma: (ritmo === "pop" ? ".testata .comandi > *, .scelte, .velo, .testata .vassoio, " : ".testata .vassoio, ") + ".testata .nota-veloce", sposta: ":scope > .testata > .schede, :scope > .corpo", altezza: ":scope > .testata > .fascia" });
  return html`<div class=${"testata" + (didascalia ? " con-frase" : "")} ref=${qui} data-tauri-drag-region><i class=${"fascia fascia-" + area} aria-hidden="true" /><div class="fila"><div class=${"titolo" + (indietro ? " con-ritorno" : "")}>${indietro && html`<button type="button" class="indietro" aria-label=${s("Indietro")} title=${s(indietro[0])} onClick=${indietro[1]}><${Icona} nome="left" lato=${16} /></button>`}<h1>${s(titolo)}</h1>${didascalia ? html`<p class="didascalia">${s(didascalia)}</p>` : indietro && !dettaglio ? null : html`<p>${dettaglio || "\u00A0"}</p>`}</div>
    <div class="comandi">${modifica || html`${nota && html`<${TastiNota} luogo=${luogo} />`}${coda}`}</div></div>
    ${vassoio}${nota && html`<${CampoNota} luogo=${luogo} />`}<${Schede} /></div>`;
}
/** Pulsante sulla testata. */
export const TastoTestata = ({ icona, lato = 17, children, principale, classe, ...altro }) => html`<button type="button" class=${"sulla-testata" + (principale ? " principale" : "") + (classe ? " " + classe : "")} ...${altro}>${icona && html`<${Icona} nome=${icona} lato=${lato} />`}<span>${typeof children === "string" ? s(children) : children}</span></button>`;
export const MenuTestata = (p) => html`<${MenuTasto} classe="sulla-testata" destra ...${p} />`;

/** riquadri: da `riquadro(id, misure)`. nome(id) → testo. contenuto(id, cella) → il riquadro. */
export function PaginaBacheca({ area, pagina = area, titolo, dettaglio, didascalia, luogo = area, riquadri, nome, sopra, chiesto, scelte, catalogo, max = 4, piede, coda, contenuto, indietro }) {
  const modifica = disposizioni.modifica === pagina;
  useEffect(() => () => { if (disposizioni.modifica === pagina) disposizioni.fatto(); }, [pagina]);
  // Il comando premuto sparisce con «Personalizza» e con «Fatto»: con la tastiera si riparte da quello che ne prende il posto.
  const era = useRef(modifica);
  useEffect(() => { if (era.current === modifica) return; era.current = modifica; if (document.activeElement === document.body) document.querySelector(modifica ? ".testata .sulla-testata.principale" : ".testata .personalizza")?.focus(); }, [modifica]);
  const nascosti = catalogo || !modifica ? [] : G.nascosti(disposizioni.di(pagina, riquadri), riquadri);
  const fuori = (e) => { if (modifica && !e.target.closest(".posto, .testata, .scelte, button, input")) disposizioni.fatto(); };
  return html`<div class=${`foglio area-${area}${modifica ? " modifica" : ""}`} onClick=${fuori}>
    <${Testata} area=${area} titolo=${titolo} dettaglio=${dettaglio} didascalia=${didascalia} luogo=${luogo} indietro=${indietro}
      coda=${html`${coda}${riquadri.length > 0 && html`<${TastoTestata} icona="gear" lato=${24} classe="personalizza" title=${s("Sposta, ridimensiona o nascondi i riquadri")} onClick=${() => disposizioni.personalizza(pagina)}>Personalizza<//>`}`}
      modifica=${modifica && html`${disposizioni.puoAnnullare(pagina) ? html`<${TastoTestata} onClick=${() => disposizioni.annulla(pagina)}>Annulla il ripristino<//>` : html`<${TastoTestata} title=${s("Torna alla disposizione iniziale")} onClick=${() => disposizioni.ripristina(pagina, riquadri)}>Ripristina<//>`}<${TastoTestata} principale onClick=${() => disposizioni.fatto()}>Fatto<//>`}
      vassoio=${modifica && html`<div class="vassoio"><span>${s("Trascina i riquadri, scegli il formato o nascondili.")}</span>${nascosti.map((w) => html`<${TastoTestata} key=${w.id} aria-label=${`${s("Aggiungi")}, ${nome(w.id)}`} onClick=${() => disposizioni.cambia(pagina, riquadri, (l) => G.aggiungi(l, w.id))} icona="plus">${nome(w.id)}<//>`)}</div>`} />
    <div class="corpo">${!modifica && agganci.domanda && html`<${agganci.domanda} />`}${sopra}${modifica && scelte && html`<div class="scelte">${scelte}</div>`}${riquadri.length > 0 && html`<${Bacheca} pagina=${pagina} riquadri=${riquadri} nome=${nome} chiesto=${chiesto} max=${max} contenuto=${contenuto} />`}${piede && html`<div class="piede">${piede}</div>`}</div></div>`;
}
/** Una pagina senza bacheca (DeskPage): stessa testata, contenuto largo al massimo `larga`. */
export const Pagina = ({ area, titolo, dettaglio, didascalia, luogo = null, coda, indietro, larga = 1096, children }) => html`<div class=${"foglio semplice area-" + area}><${Testata} area=${area} titolo=${titolo} dettaglio=${dettaglio} didascalia=${didascalia} luogo=${luogo} coda=${coda} indietro=${indietro} /><div class="corpo pagina" style=${{ maxWidth: larga + 52 + "px" }}><${Guardia}>${children}<//></div></div>`;

let bacheche = 0;
const altezze = new Map();   // ricordate finché l'app è aperta: tornando sulla pagina niente si sposta
export function Bacheca({ pagina, riquadri, nome, chiesto, fissa, riga = G.RIGA, max = 4, contenuto }) {
  // Cambiando vista, per un attimo la bacheca che esce e quella che entra ci sono tutte e due, anche con lo stesso nome (Diario): ognuna ha il suo riquadro aperto.
  const [mia] = useState(() => pagina + "#" + ++bacheche), aperta = "aperto/" + mia;
  const d = useRef(), [larga, setLarga] = useState(0), [, ridisegna] = useState(0), [presa, setPresa] = useState(null), [posa, setPosa] = useState(null), gesto = useRef(null), mossa = useRef(false);
  const n = G.colonne(larga, max), modifica = !fissa && disposizioni.modifica === pagina, sopra = apertura.inCima(mia), gap = G.SPAZIO;
  const disp = disposizioni.di(pagina, riquadri);
  const lista = G.visibili(disp, riquadri).map((w) => ({ id: w.id, span: G.misura(disp, w) }));
  if (chiesto && !lista.some((l) => l.id === chiesto)) { const w = riquadri.find((x) => x.id === chiesto); if (w) lista.unshift({ id: w.id, span: G.misura(disp, w) }); }
  const fondo = (p) => Math.max(p.h, G.righeDi(p.span, n)), chiave = (p) => `${pagina}/${p.id}/${p.span}/${p.w}x${fondo(p)}/${Math.round(larga / 40)}`;
  const limite = (p) => fondo(p) * (riga + gap) - gap, alto = fissa ? null : (p) => altezze.get(chiave(p)) ?? null;
  const chiusa = larga ? G.mappa(lista, n, larga, riga, gap, alto) : { posti: [], cornici: {}, alto: 0, righe: [], gap };
  const m = sopra && larga ? G.mappa(lista, n, larga, riga, gap, alto, { id: sopra.tile, grande: sopra.grande, alto: altezze.get(aperta) ?? 0 }) : chiusa;

  // Larghezza della bacheca.
  useLayoutEffect(() => { const o = new ResizeObserver(([e]) => setLarga(Math.floor(e.contentRect.width))); o.observe(d.current); setLarga(Math.floor(d.current.clientWidth)); return () => o.disconnect(); }, []);
  // Le altezze vere: si misura quanto sarebbe alto ogni contenuto da solo. Si rifà a ogni disegno e quando un riquadro cambia per conto suo.
  const misura = useRef(); misura.current = () => {
    if (!d.current || !larga) return;
    const nodi = [...d.current.querySelectorAll(":scope > .posto > .dentro")];
    d.current.classList.add("misura");
    const h = nodi.map((x) => Math.ceil(x.getBoundingClientRect().height));
    d.current.classList.remove("misura");
    let cambia = false;
    nodi.forEach((x, i) => { const k = x.dataset.aperto ? aperta : x.dataset.chiave; if (!(h[i] > 0) || Math.abs((altezze.get(k) ?? -9) - h[i]) < 1) return;
      // Contenuto cambiato: le altezze prese alle altre larghezze sono di prima, e l'incastro dipenderebbe da quale dato è arrivato per primo.
      if (altezze.has(k) && !x.dataset.aperto) { const suo = k.split("/", 2).join("/") + "/"; for (const v of [...altezze.keys()]) if (v !== k && v.startsWith(suo)) altezze.delete(v); }
      altezze.set(k, h[i]); cambia = true; });
    if (cambia) ridisegna((v) => v + 1);
  };
  useLayoutEffect(() => { misura.current(); });
  useEffect(() => {
    let attesa = 0; const poi = () => { if (!attesa) attesa = requestAnimationFrame(() => { attesa = 0; misura.current(); }); };
    const o = new MutationObserver(poi); o.observe(d.current, { childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ["hidden", "rows", "open"] });
    const el = d.current; el.addEventListener("load", poi, true); el.addEventListener("input", poi);
    const t = setTimeout(() => { mossa.current = true; el.classList.add("mossa"); }, 1000);
    return () => { altezze.delete(aperta); o.disconnect(); el.removeEventListener("load", poi, true); el.removeEventListener("input", poi); cancelAnimationFrame(attesa); clearTimeout(t); };
  }, []);

  // Un riquadro aggiunto o nascosto compare o sfuma mentre gli altri si spostano; i dati che arrivano da soli non animano.
  useTrapasso(() => d.current, disposizioni.salvata(pagina) ?? "", "reflow", { sfuma: ":scope > .posto" });
  const cambia = (fn) => disposizioni.cambia(pagina, riquadri, fn);
  const passo = (id, di) => { cambia((l) => G.passo(l, id, di, riquadri)); const v = G.visibili(disposizioni.di(pagina, riquadri), riquadri).map((w) => w.id); annuncia(f("%@, posto %lld di %lld", nome(id), v.indexOf(id) + 1, v.length)); };
  const formato = (w, x) => { cambia((l) => G.ridimensiona(l, w, x)); annuncia(`${nome(w.id)}, ${s(G.nomeMisura(w, x))}`); };
  const via = (id) => { cambia((l) => G.nascondi(l, id)); annuncia(f("%@, nascosto", nome(id))); };

  // Il menu di un riquadro, solo dove la griglia si personalizza e nessuno è aperto.
  const [menu, setMenu] = useState(null);
  const chiede = (e) => {
    const p = e.target.closest(".posto"); if (fissa || sopra || !p || e.defaultPrevented || e.target.closest("input, textarea, [contenteditable]")) return;
    e.preventDefault(); clearTimeout(gesto.current?.tempo); gesto.current = null;
    const r = p.getBoundingClientRect(), tasti = !e.clientX && !e.clientY; setMenu({ id: p.dataset.id, x: tasti ? r.left + 24 : e.clientX, y: tasti ? r.top + 24 : e.clientY });
  };
  const vociMenu = (id) => {
    const w = riquadri.find((x) => x.id === id), i = lista.findIndex((l) => l.id === id); if (!w || i < 0) return [];
    return [{ testo: "Sposta prima", spento: i === 0, fai: () => passo(id, -1) }, { testo: "Sposta dopo", spento: i === lista.length - 1, fai: () => passo(id, 1) },
      ...(w.spans.length > 1 ? [null, { titolo: "Formato" }, ...w.spans.map((x) => ({ testo: G.nomeMisura(w, x), scelto: x === lista[i].span, fai: () => formato(w, x) })), null] : []),
      { testo: "Nascondi", fai: () => via(id) }, null, { testo: "Personalizza la pagina", fai: () => disposizioni.personalizza(pagina) }];
  };

  // ── Trascinare: in modifica subito, fuori tenendo premuto da fermi.
  const punto = (e) => { const r = d.current.getBoundingClientRect(); return { x: e.clientX - r.left, y: e.clientY - r.top }; };
  const giu = (e) => {
    if (fissa || e.button !== 0 || apertura.strati.length || e.target.closest(".strumenti") || (!modifica && e.target.closest("button, input, select, textarea, a, label, [role=menuitem]"))) return;
    const id = e.target.closest(".posto")?.dataset.id; if (!id) return;
    const g = gesto.current = { id, da: punto(e), puntatore: e.pointerId, pronto: modifica, mappa: chiusa };
    if (!modifica) g.tempo = setTimeout(() => { if (gesto.current === g && !g.morto) { g.pronto = true; disposizioni.personalizza(pagina); } }, 450);
  };
  const muovi = (e) => {
    const g = gesto.current; if (!g || g.morto) return;
    const p = punto(e), lontano = Math.hypot(p.x - g.da.x, p.y - g.da.y);
    if (!g.pronto) { if (lontano > 8) { g.morto = true; clearTimeout(g.tempo); } return; }
    if (!g.preso) { if (lontano <= 3) return; g.preso = p; g.mappa = chiusa; g.cornice = chiusa.cornici[g.id]; d.current.setPointerCapture?.(g.puntatore); }
    segui(g, p);
  };
  const segui = (g, p) => {
    g.ultimo = p;
    setPresa({ id: g.id, x: g.cornice.x + p.x - g.preso.x, y: g.cornice.y + p.y - g.preso.y });
    const una = (larga - gap * (n - 1)) / n + gap, i = G.bersaglio(g.id, p.x / una, G.linea(g.mappa, p.y), g.mappa.posti);
    if (G.visibili(disposizioni.di(pagina, riquadri), riquadri).findIndex((w) => w.id === g.id) !== i) cambia((l) => G.sposta(l, g.id, i, riquadri));
  };
  const su = () => { const g = gesto.current; if (g) clearTimeout(g.tempo); gesto.current = null; if (presa) { setPosa(presa.id); setPresa(null); setTimeout(() => setPosa(null), tempo("pop")); } };
  // Vicino al bordo la pagina scorre da sola, finché si trascina.
  useEffect(() => {
    if (!presa) return;
    const sc = d.current.closest(".strato") ?? document.querySelector("main"); let vivo = true, y = 0;
    const segna = (e) => { y = e.clientY; }; addEventListener("pointermove", segna);
    const giro = () => { if (!vivo) return; const r = sc.getBoundingClientRect(), v = y ? Math.min(1, Math.max(0, (y - r.bottom + 70) / 70)) - Math.min(1, Math.max(0, (r.top + 70 - y) / 70)) : 0; if (v) { const era = sc.scrollTop; sc.scrollTop += v * 14; const g = gesto.current; if (g?.ultimo && sc.scrollTop !== era) segui(g, { x: g.ultimo.x, y: g.ultimo.y + sc.scrollTop - era }); } requestAnimationFrame(giro); };
    requestAnimationFrame(giro);
    return () => { vivo = false; removeEventListener("pointermove", segna); };
  }, [!!presa]);

  const pronta = larga > 0 && (fissa || sopra || chiusa.posti.every((p) => altezze.has(chiave(p))));
  // I riquadri entrano uno dopo l'altro solo quando si apre l'app o una finestra: da una pagina all'altra c'è già la dissolvenza (DeskEnter).
  const strato = useStrato(), entrati = useRef(false);
  useLayoutEffect(() => {
    if (!pronta || entrati.current) return; entrati.current = true;
    if (fissa || !strato || strato.prima) return;
    for (const e of d.current.querySelectorAll(":scope > .posto")) anima(e, [{ opacity: 0 }, { opacity: 1 }], "page", { delay: 1000 * parseFloat(ritardo(Math.min(8, Math.max(0, lista.findIndex((l) => l.id === e.dataset.id))) * 0.035)) });
  }, [pronta]);
  // Il riquadro aperto si porta in vista; chiudendo la pagina torna dov'era.
  const corsa = useRef(null), su0 = sopra && m.cornici[sopra.tile], altoAperto = sopra ? altezze.get(aperta) ?? 0 : 0;
  useEffect(() => {
    const sc = d.current.closest(".strato") ?? document.querySelector("main"); if (!sc) return;
    if (su0) { if (altoAperto) (corsa.current ??= new Scorritore()).mostra(sc, d.current, su0.y, su0.y + su0.h); } else corsa.current?.torna(sc);
  }, [sopra?.tile, sopra?.gettone, altoAperto]);
  return html`<div ref=${d} class=${"bacheca" + (pronta ? "" : " nasce")} style=${{ height: (m.posti.length ? m.alto : larga ? 150 : 1) + "px" }} onPointerDown=${giu} onPointerMove=${muovi} onPointerUp=${su} onPointerCancel=${su} onContextMenu=${chiede}>${menu && html`<div class="menu-riquadro"><${MenuPunto} punto=${menu} voci=${vociMenu(menu.id)} chiudi=${() => setMenu(null)} /></div>`}
    ${larga > 0 && !m.posti.length && html`<div class="tutti-nascosti"><p>${s("Hai nascosto tutti i riquadri di questa pagina.")}</p><${Tasto} onClick=${() => disposizioni.ripristina(pagina, riquadri)}>Ripristina la disposizione iniziale<//></div>`}
    ${presa && m.cornici[presa.id] && html`<div class="vuota" style=${stile(m.cornici[presa.id])} />`}
    ${[...m.posti].sort((a, b) => a.y - b.y || a.x - b.x).map((p) => {
      const c = m.cornici[p.id], w = riquadri.find((x) => x.id === p.id), mio = sopra?.tile === p.id, q = (mio && chiusa.posti.find((x) => x.id === p.id)) || p, chiusaLarga = ((mio && chiusa.cornici[p.id]) || c).w, alzato = presa?.id === p.id;
      return html`<div key=${p.id} data-id=${p.id} class=${"posto" + (alzato ? " alzato" : posa === p.id ? " posa" : "") + (mio ? " mio" : "")} role="group" aria-label=${nome(p.id)} style=${stile(alzato ? { ...c, x: presa.x, y: presa.y } : c)}>
        <div class="dentro" data-chiave=${chiave(q)} data-aperto=${mio ? "1" : null} style=${{ width: c.w + "px" }} inert=${modifica}><${Posto.Provider} value=${{ pagina: mia, tile: p.id, larga: chiusaLarga, piena: larga }}><${Guardia} titolo=${nome(p.id)}>${contenuto(p.id, cella(p.span, chiusaLarga, limite(q)))}<//><//></div>
        ${modifica && html`<div class="velo" tabindex="0" role="group" aria-label=${nome(p.id)} title=${s("Trascina per spostare")} onKeyDown=${(e) => { if (e.target !== e.currentTarget) return; const k = e.key, fa = k === "ArrowLeft" || k === "ArrowUp" ? () => passo(p.id, -1) : k === "ArrowRight" || k === "ArrowDown" ? () => passo(p.id, 1) : k === " " ? () => formato(w, w.spans[(w.spans.indexOf(p.span) + 1) % w.spans.length]) : k === "Delete" || k === "Backspace" ? () => via(p.id) : null; if (fa) { e.preventDefault(); fa(); } }}>
          <div class="strumenti">${w.spans.length > 1 && w.spans.map((x) => html`<button type="button" class=${x === p.span ? "su" : ""} aria-pressed=${x === p.span} aria-label=${`${s("Formato")} ${s(G.nomeMisura(w, x))}, ${nome(p.id)}`} onClick=${() => formato(w, x)}>${s(G.nomeMisura(w, x))}</button>`)}<button type="button" aria-label=${`${s("Nascondi")}, ${nome(p.id)}`} onClick=${() => via(p.id)}>${s("Nascondi")}</button></div></div>`}</div>`;
    })}</div>`;
}
const stile = (c) => ({ transform: `translate(${c.x}px,${c.y}px)`, width: c.w + "px", height: c.h + "px" });
/** La ricerca nella testata, larga quanto i due comandi delle altre schede. */
export const CercaTestata = ({ valore, cambia, segno = "Cerca" }) => html`<label class="cerca-testata"><${Icona} nome="search" lato=${16} /><input type="text" placeholder=${s(segno)} aria-label=${s(segno)} value=${valore} onInput=${(e) => cambia(e.currentTarget.value)} />${valore && html`<button type="button" aria-label=${s("Cancella la ricerca")} onClick=${() => cambia("")}><${Icona} nome="x" lato=${13} /></button>`}</label>`;
/** Nessuna molla mentre la persona allarga o stringe la finestra. */
let ferma = 0; addEventListener("resize", () => { document.documentElement.classList.add("ridimensiona"); clearTimeout(ferma); ferma = setTimeout(() => document.documentElement.classList.remove("ridimensiona"), 160); });
