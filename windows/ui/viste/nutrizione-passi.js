// Lo storico dei passi (mac/App/MacSteps.swift): grafico ed elenco per periodo. Solo ciò che è scritto: nessun traguardo, tendenza o giudizio.
import { html, useRef, useState } from "../terze/preact-htm.js";
import { get, scrivi } from "../nucleo.js";
import { s, f } from "../lingua.js";
import { oggi, daIso, iso, lunedi, sposta, distanza, dataAnno, formatta, n, numero } from "../formati.js";
import { Tasto, Data, Menu, useLarga } from "../componenti.js";
import { tacche, Detto } from "../grafico.js";
import { useScopre } from "../movimento.js";
import { PERIODI, daGiorni } from "./pesistica-comune.js";
import { PaginaAlta, TabellaPiena, Niente, conInvio, useUltimo } from "./nutrizione-pagine.js";

/** Oltre tre mesi una barra al giorno non si legge: si mostra la media dei giorni scritti, per settimana o per mese. */
function raccogli(righe) {
  const arco = righe.length ? distanza(righe[0].date, righe.at(-1).date) : 0, passo = arco <= 92 ? "giorno" : arco <= 400 ? "settimana" : "mese", gruppi = new Map();
  for (const r of righe) { const k = passo === "giorno" ? r.date.slice(0, 10) : passo === "settimana" ? lunedi(r.date) : r.date.slice(0, 7) + "-01"; gruppi.set(k, [...(gruppi.get(k) ?? []), r.count ?? 0]); }
  return { passo, barre: [...gruppi].map(([da, l]) => ({ da, v: l.reduce((a, b) => a + b, 0) / l.length })).sort((a, b) => (a.da < b.da ? -1 : 1)) };
}
/** «passi» da solo manca nei dizionari: si usa il nome del campo, in minuscolo. */
const PASSI = () => s("Passi").toLowerCase();
const DIDASCALIA = { giorno: "Passi di ogni giorno", settimana: "Media al giorno, settimana per settimana", mese: "Media al giorno, mese per mese" };
const dopo = (d, passo) => { if (passo !== "mese") return sposta(d, passo === "giorno" ? 1 : 7); const x = daIso(d); x.setMonth(x.getMonth() + 1); return iso(x); };
const detta = (b, passo) => `${passo === "giorno" ? formatta(b.da, { weekday: "short", day: "numeric", month: "short", year: "numeric" }) : passo === "settimana" ? f("Settimana del %@", dataAnno(b.da)) : formatta(b.da, { month: "long", year: "numeric" })} · ${n(b.v, 0)} ${PASSI()}`;

export function Passi() {
  const [giorni, setGiorni] = useState(28), [altra, setData] = useState(null), data = altra ?? oggi(), [testo, setTesto] = useState(""), righe = useUltimo(get("nutrition.steps.list", { ...daGiorni(giorni), to: oggi() })), l = righe ?? [], q = numero(testo.replace(/\s(?=\d{3}$)/, "")), puo = Number.isInteger(q) && q >= 0 && q <= 200000 && data && data <= oggi();
  const salva = async () => { if (puo && (await scrivi("nutrition.steps.save", { date: data, count: q }))) setTesto((t) => (t === testo ? "" : t)); }, { passo, barre } = raccogli(l), media = l.length ? l.reduce((a, r) => a + (r.count ?? 0), 0) / l.length : 0;
  return html`<${PaginaAlta} vista="nutSteps" classe="una parti-passi">
    <div class="barra-passi" onKeyDown=${conInvio(salva)}><${Data} aria-label=${s("Data")} max=${oggi()} valore=${data} cambia=${setData} /><input type="text" inputmode="numeric" class="destra" style=${{ width: "100px" }} placeholder=${s("Passi")} aria-label=${s("Passi")} aria-invalid=${testo.trim() !== "" && !(Number.isInteger(q) && q >= 0 && q <= 200000) ? "true" : null} value=${testo} onInput=${(e) => setTesto(e.currentTarget.value)} /><small>${PASSI()}</small><${Tasto} disabled=${!puo} onClick=${salva}>Salva<//><span class="spazio" /><${Menu} aria-label=${s("Periodo")} valore=${giorni} cambia=${(v) => setGiorni(+v)} voci=${PERIODI} /></div>
    ${l.length > 0 && html`<section class="pannello-passi"><b class="cifre">${l.length === 1 ? f("1 giorno scritto · %@ passi", n(media, 0)) : f("%lld giorni scritti · %@ passi al giorno in media", l.length, n(media, 0))}</b>${barre.length > 1 && html`<small>${s(DIDASCALIA[passo])}</small><${Barre} key=${giorni} barre=${barre} passo=${passo} />`}</section>`}
    <${TabellaPiena} nome="Passi" alta=${l.length ? 52 + 40 * l.length : 0} righe=${[...l].reverse()} chiave=${(r) => r.date} colonne=${[{ id: "d", titolo: "Data", peso: 130, testo: (r) => dataAnno(r.date) }, { id: "p", titolo: "Passi", peso: 100, testo: (r) => n(r.count, 0) }, { id: "f", titolo: "Fonte", peso: 120, sub: true, testo: (r) => s(r.source ?? "") }]} vuoto=${righe && html`<${Niente} icona="tick" titolo="Nessun passo in questo periodo" testo="I passi scritti giorno per giorno compaiono qui." />`} /><//>`;
}
/** Barre da zero, con date vere: un giorno senza passi scritti lascia il suo posto vuoto. */
function Barre({ barre, passo }) {
  const [d, larga] = useLarga(), area = useRef(), figura = useRef(), [letta, setLetta] = useState(null), alto = 190, h = alto - 20;
  const t0 = barre[0].da, arco = distanza(t0, dopo(barre.at(-1).da, passo)), righe = tacche(0, Math.max(1, ...barre.map((b) => b.v))), cima = righe.at(-1), asse = Math.max(...righe.map((v) => n(v, 0).length)) * 6.6 + 8, w = Math.max(40, larga - asse);
  const x = (g) => (distanza(t0, g) / arco) * w, y = (v) => 1 + (1 - v / cima) * (h - 2), su = letta === null ? null : barre[letta], mezzo = (b) => (x(b.da) + x(dopo(b.da, passo))) / 2;
  const segni = []; if (passo === "mese") { const mesi = arco / 30.4, ogni = [1, 2, 3, 6, 12, 24].find((m) => mesi / m <= 4.5) ?? 24; let g = t0; for (let i = 0; distanza(g, dopo(barre.at(-1).da, passo)) > 0; i++, g = dopo(g, "mese")) if (i % ogni === 0) segni.push(g); } else { const ogni = [1, 2, 3, 7, 14, 28, 56, 91].find((m) => arco / m <= 5) ?? 91; for (let g = ogni >= 7 ? sposta(lunedi(t0), lunedi(t0) < t0 ? 7 : 0) : t0; distanza(t0, g) < arco; g = sposta(g, ogni)) segni.push(g); }
  useScopre(figura);
  const vicina = (e) => { const mx = e.clientX - area.current.getBoundingClientRect().left; let i = 0; barre.forEach((b, j) => { if (Math.abs(mezzo(b) - mx) < Math.abs(mezzo(barre[i]) - mx)) i = j; }); return i; };
  return html`<div class="grafico" ref=${d}><div class="area-grafico" ref=${area} style=${{ height: alto + "px" }} onPointerMove=${(e) => setLetta(vicina(e))} onPointerLeave=${() => setLetta(null)}><svg ref=${figura} width=${larga} height=${alto} role="img" aria-label=${barre.map((b) => detta(b, passo)).join("; ")}>
    ${righe.map((v) => html`<line key=${"r" + v} class="tacca" x1="0" x2=${w} y1=${Math.round(y(v)) + 0.5} y2=${Math.round(y(v)) + 0.5} /><text key=${"t" + v} x=${w + 5} y=${y(v) + 4}>${n(v, 0)}</text>`)}
    ${segni.map((g) => html`<line key=${"g" + g} class="tacca giorno" x1=${x(g)} x2=${x(g)} y1="0" y2=${h} /><text key=${"d" + g} x=${x(g) + 4} y=${h + 15}>${formatta(g, passo === "mese" ? { month: "short", year: "2-digit" } : { day: "numeric", month: "short" })}</text>`)}
    <g class="barre-passi">${barre.map((b) => { const a = x(b.da), z = x(dopo(b.da, passo)); return html`<rect key=${b.da} class="barra-passi-1" x=${a + (z - a) * 0.1} width=${Math.max(1, (z - a) * 0.8)} y=${y(b.v)} height=${Math.max(0, y(0) - y(b.v))} />`; })}</g>
    ${su && html`<line class="lettura" x1=${mezzo(su)} x2=${mezzo(su)} y1="0" y2=${h} /><circle class="lettura" cx=${mezzo(su)} cy=${y(su.v)} r="6" />`}</svg>${su && html`<${Detto} x=${mezzo(su)} y=${y(su.v)} larga=${larga}>${detta(su, passo)}<//>`}</div></div>`;
}
