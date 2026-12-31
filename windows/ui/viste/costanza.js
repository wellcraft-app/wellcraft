// Costanza (apple/App/Constancy.swift, MacConstancyTile in mac/App/DeskChart.swift): i giorni degli ultimi tre mesi in cui c'è qualcosa di registrato,
// per Allenamento e Nutrizione. Pieno o vuoto e basta: nessuna percentuale, nessuna serie da non interrompere. Mai per Salute e Diario.
//   <${RiquadroCostanza} area="nutrition" cella=${c} apri=${(giorno) => …} />
import { html, useRef, useState } from "../terze/preact-htm.js";
import { get } from "../nucleo.js";
import { s, iniziali } from "../lingua.js";
import { oggi, daIso, iso, spostaMesi, distanza, dataLunga, formatta, maiuscola } from "../formati.js";
import { Riquadro, Icona } from "../componenti.js";
import { useDisegno, ritardo } from "../movimento.js";

const MESI = 3;
export function leggiCostanza(area) {
  const primo = spostaMesi(oggi().slice(0, 8) + "01", 1 - MESI), righe = get("today.days", { date: oggi(), days: distanza(primo, oggi()) + 1, today: oggi() })?.days ?? [], tipo = area === "training" ? "workout" : "meal", cosa = {};
  for (const r of righe) for (const a of r.agenda ?? []) if (a.kind === tipo && a.state === "done") (cosa[r.date] ??= []).push(s(a.title));
  return Array.from({ length: MESI }, (_, m) => {
    const via = daIso(spostaMesi(primo, m)), quanti = new Date(via.getFullYear(), via.getMonth() + 1, 0).getDate();
    const giorni = Array.from({ length: quanti }, (_, i) => { const id = iso(new Date(via.getFullYear(), via.getMonth(), i + 1, 12)); return { id, n: i + 1, futuro: id > oggi(), cosa: cosa[id] ?? [] }; });
    return { id: iso(via).slice(0, 7), giorni, prima: (via.getDay() + 6) % 7, titolo: maiuscola(formatta(via, { month: "long" })) };
  });
}
const detto = (g) => (g.cosa.length ? g.cosa.join(", ") : s("Niente di registrato"));

/** forma: strip (una riga per mese) · month (un mese, con le frecce) · quarter (tre mesi). `posto`: l'altezza da non superare. */
export function Costanza({ area, forma, posto, impilati, apri }) {
  const d = useRef(), [p, disegna] = useDisegno(d), [letto, setLetto] = useState(null), [indietro, setIndietro] = useState(0), mesi = leggiCostanza(area);
  const alta = posto ? Math.min(34, Math.max(20, Math.floor((posto - 22 - 24 - 20) / Math.max(...mesi.map((m) => Math.floor((m.prima + m.giorni.length + 6) / 7)))))) : 34;
  const cella = (g, h) => {
    const ora = g.id === oggi(), si = g.cosa.length > 0, classe = "cella" + (g.futuro ? " futura" : "") + (si ? " si" : "") + (ora || g.id === letto ? " segnata" : "") + (ora ? " ora" : ""), dentro = html`${si && html`<i style=${{ transitionDelay: disegna ? ritardo(g.n * 0.02) : "0s" }} />`}<span>${g.n}</span>`;
    if (g.futuro) return html`<span key=${g.id} class=${classe} style=${{ height: h + "px" }} aria-hidden="true">${dentro}</span>`;
    const mouse = { onPointerEnter: () => setLetto(g.id), onPointerLeave: () => setLetto((x) => (x === g.id ? null : x)) }, nome = `${dataLunga(g.id)}: ${detto(g)}`;
    return apri ? html`<button key=${g.id} type="button" class=${classe} style=${{ height: h + "px" }} aria-label=${nome} ...${mouse} onClick=${() => apri(g.id)}>${dentro}</button>` : html`<span key=${g.id} class=${classe} style=${{ height: h + "px" }} role="img" aria-label=${nome} ...${mouse}>${dentro}</span>`;
  };
  const passo = (icona, testo, si, di) => html`<button type="button" class="passo-mese" aria-label=${s(testo)} disabled=${!si} onClick=${() => { setLetto(null); setIndietro(indietro + di); }}><${Icona} nome=${icona} lato=${18} /></button>`;
  const mese = (m, frecce) => html`<div class="mese" key=${m.id}><header><b>${m.titolo}</b>${frecce && html`${passo("left", "Mese precedente", indietro < MESI - 1, 1)}${passo("right", "Mese successivo", indietro > 0, -1)}`}</header>
    <div class="griglia-mese">${iniziali.map((x) => html`<small aria-hidden="true">${x}</small>`)}${m.prima > 0 && html`<span style=${{ gridColumn: `span ${m.prima}` }} />`}${m.giorni.map((g) => cella(g, alta - 4))}</div></div>`;
  const scelto = letto && mesi.flatMap((m) => m.giorni).find((g) => g.id === letto);
  return html`<div class=${`costanza${p ? " accesa" : ""}${disegna}`} ref=${d}>
    ${forma === "strip" ? mesi.map((m) => html`<div class="riga-mese" role="group" aria-label=${m.titolo} key=${m.id}><small>${m.titolo}</small>${Array.from({ length: 31 }, (_, i) => (m.giorni[i] ? cella(m.giorni[i], 26) : html`<span />`))}</div>`)
      : forma === "quarter" ? html`<div class=${"trimestre" + (impilati ? " impilato" : "")}>${mesi.map((m) => mese(m))}</div>` : mese(mesi[MESI - 1 - indietro], true)}
    <small class=${"leggi" + (forma !== "month" && !impilati ? " una" : "")} aria-hidden="true">${scelto ? `${dataLunga(scelto.id)}: ${detto(scelto)}` : s("Pieno: c’è qualcosa di registrato. Passa su un giorno per leggerlo.")}</small></div>`;
}
export function RiquadroCostanza({ area, cella: c, apri }) {
  const largo = c.dentro >= 690, forma = c.span !== "full" ? "month" : largo ? (c.alto ? "quarter" : "strip") : c.dentro >= 400 ? "strip" : "quarter";
  return html`<${Riquadro} icona="tick" titolo="Costanza" area=${area}><${Costanza} area=${area} forma=${forma} posto=${largo ? c.interno : null} impilati=${!largo} apri=${apri} /><//>`;
}
