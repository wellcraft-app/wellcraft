// «Aggiungi un riquadro», in cima a Oggi mentre si personalizza (TodayCatalog in mac/App/MacTodayCatalog.swift): chiuso è una riga, aperto si divide per area e si cerca.
import { html, useRef, useState, useLayoutEffect } from "../terze/preact-htm.js";
import { s, f } from "../lingua.js";
import { piatto } from "../formati.js";
import { TITOLI } from "../nav.js";
import { Icona, Tasto, Testo } from "../componenti.js";
import { disposizioni, cella } from "../bacheca.js";
import { Presenza } from "../movimento.js";
import { annuncia } from "../annuncio.js";
import * as G from "../griglia.js";

/** Il riquadro vero, rimpicciolito: si vede che cosa si aggiunge, con i propri dati. Non si tocca e non si legge due volte. */
function Miniatura({ w, disegna }) {
  const d = useRef(), [k, setK] = useState(0), larga = w.start !== "small" && w.start !== "tall" ? 700 : 400, alta = G.righeDi(w.start, 3) > 1 ? 386 : 186;
  useLayoutEffect(() => { const m = () => setK(Math.min((d.current.clientWidth - 16) / larga, 128 / alta)); m(); const o = new ResizeObserver(m); o.observe(d.current); return () => o.disconnect(); }, []);
  return html`<div class="miniatura" ref=${d} inert aria-hidden="true"><div style=${{ width: larga + "px", height: alta + "px", transform: `translate(-50%, -50%) scale(${k})` }}>${disegna(w.id, cella(w.start, larga, alta))}</div></div>`;
}
export function Catalogo({ pagina, riquadri, propri, altri, disegna }) {
  const [aperto, setAperto] = useState(false), [q, setQ] = useState(""), si = new Set(G.visibili(disposizioni.di(pagina, riquadri), riquadri).map((w) => w.id));
  const voci = !aperto ? [] : riquadri.map((w) => { const p = propri[w.id], x = altri.find((y) => y.id === w.id); return { w, nome: s(p?.[0] ?? x?.nome ?? w.id), che: s(p?.[1] ?? x?.che ?? ""), area: p?.[2] ?? x?.area ?? "today" }; }).filter((v) => piatto(`${v.nome} ${v.che} ${s(TITOLI[v.area])}`).includes(piatto(q.trim())));
  const aree = Object.keys(TITOLI).filter((a) => voci.some((v) => v.area === a));
  return html`<section class="catalogo"><header><div><h2>${s("Aggiungi un riquadro")}</h2><small>${s("Da tutte le aree che usi. Resta anche nella sua pagina.")}</small></div>
    ${aperto && html`<${Testo} valore=${q} cambia=${setQ} segno="Cerca un riquadro" aria-label=${s("Cerca un riquadro")} />`}<${Tasto} etichetta=${aperto ? "Chiudi il catalogo" : "Sfoglia i riquadri"} onClick=${() => { setAperto(!aperto); setQ(""); }}>${aperto ? "Chiudi" : "Sfoglia"}<//></header>
    ${aperto && html`<div class="scorre">${!voci.length && html`<p class="sub">${s("Nessun riquadro con queste parole.")}</p>`}${aree.map((a) => html`<section key=${a} class=${"area-" + a}><h3>${s(TITOLI[a])}</h3><ul>${voci.filter((v) => v.area === a).map(({ w, nome, che }) => html`<li key=${w.id}><${Miniatura} w=${w} disegna=${disegna} /><div class="dice"><span><b>${nome}</b><small>${che}</small></span>
      ${si.has(w.id) ? html`<small class="ce-gia"><${Icona} nome="tick" lato=${15} />${s("C’è già")}</small>` : html`<${Tasto} etichetta=${`${s("Aggiungi")}, ${nome}`} onClick=${() => { disposizioni.cambia(pagina, riquadri, (l) => G.aggiungi(l, w.id)); annuncia(f("%@, aggiunto in fondo", nome)); }}>Aggiungi<//>`}</div></li>`)}</ul></section>`)}</div>`}</section>`;
}
