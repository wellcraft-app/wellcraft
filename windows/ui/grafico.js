// Andamento nel tempo, uguale in tutte le pagine (mac/App/DeskChart.swift, apple/App/ChartReading.swift): asse delle date vero, scala che non parte da zero,
// ultimo valore accanto al punto. Mostra i valori registrati e basta: nessuna fascia, soglia o tendenza.
//   const p = punti(righe, { data: (r) => r.date, valore: "value", secondo: "value2" })   poi, con almeno due punti:
//   <${Grafico} punti=${p} nome="Massima" secondoNome="Minima" unita="mmHg" cifre=${0} />
// `testo(v)` scrive un valore quando non basta «numero e unità»; `scala` = [min, max] quando la decide chi chiama; `poche`: metà delle date.
import { html, useRef, useState } from "./terze/preact-htm.js";
import { formatta, n } from "./formati.js";
import { locale, s } from "./lingua.js";
import { useLarga } from "./componenti.js";
import { useScopre } from "./movimento.js";

const istante = (x) => { const [d, o = "00:00"] = String(x ?? "").split(/[T ]/), [a, m, g] = d.split("-").map(Number), [h, k] = o.split(":").map(Number); return a && m && g ? new Date(a, m - 1, g, h || 0, k || 0) : null; };
/** Righe del nucleo → punti in ordine di data. Una riga senza valore interrompe la linea: un dato che manca lascia un vuoto. Una minima a zero vale come non registrata. */
export function punti(righe, { data = (r) => r.date, valore = "value", secondo, da, apri } = {}) {
  const fuori = []; let giro = 0, giro2 = 0;
  for (const [quando, r] of (righe ?? []).map((r) => [istante(data(r)), r]).filter(([q]) => q).sort((a, b) => a[0] - b[0])) {
    const v = r[valore]; if (v === null || v === undefined || v === "") { giro++; giro2++; continue; }
    const b = secondo && +r[secondo] > 0 ? +r[secondo] : null; if (b === null) giro2++;
    fuori.push({ quando, v: +v, b, giro, giro2, da: da?.(r), apri: apri && (() => apri(r)) });
  }
  return fuori;
}
/** Nel grafico entrano solo le misure nell'unità della più recente (righe in ordine crescente). `miste`: altre sono rimaste fuori. */
export function stessaUnita(righe) { const unita = righe.at(-1)?.unit ?? ""; return { righe: righe.map((r) => (r.unit === unita ? r : { ...r, value: null, value2: null })), unita, miste: righe.some((r) => r.unit !== unita) }; }
/** Tacche tonde: 3–6 linee fra il minimo e il massimo. */
export function tacche(min, max, quante = 5) {
  if (min === max) { min -= 1; max += 1; }
  const g = (max - min) / (quante - 1), p = 10 ** Math.floor(Math.log10(g)), passo = [1, 2, 2.5, 5, 10].map((k) => k * p).find((k) => k >= g * 0.85), a = Math.floor(min / passo + 1e-9) * passo, b = Math.ceil(max / passo - 1e-9) * passo;
  return Array.from({ length: Math.round((b - a) / passo) + 1 }, (_, i) => +(a + i * passo).toFixed(6));
}
export function Grafico({ punti: p, nome, secondoNome, unita = "", cifre = 1, testo, scala, poche, alto = 150 }) {
  const [d, larga] = useLarga(), area = useRef(), [letto, setLetto] = useState(null);
  useScopre(area);
  const detto = testo ?? ((v) => `${n(v, cifre)} ${unita}`.trim()), ultimo = p.at(-1), valori = p.flatMap((x) => (x.b === null ? [x.v] : [x.v, x.b]));
  const righe = scala ? tacche(scala[0], scala[1]).filter((v) => v >= scala[0] - 1e-9 && v <= scala[1] + 1e-9) : tacche(Math.min(...valori), Math.max(...valori)), basso = scala ? scala[0] : righe[0], alta = scala ? scala[1] : righe.at(-1), posti = Math.max(...righe.map((v) => (String(+v.toFixed(Math.max(0, Math.min(3, cifre + 1)))).split(".")[1] ?? "").length)), etichetta = (v) => (testo ? testo(v) : new Intl.NumberFormat(locale, { minimumFractionDigits: posti, maximumFractionDigits: posti }).format(v));   // tutte con gli stessi decimali: «79,0» accanto a «78,5»
  const asse = Math.max(...righe.map((v) => etichetta(v).length)) * 6.6 + 8, h = alto - 18, fine = secondoNome ? 14 : detto(ultimo?.v ?? 0).length * 7.5 + 14, w = Math.max(fine + 40, larga - asse);   // mai più stretto delle sue scritte: con una larghezza negativa le date non finirebbero mai
  const t0 = +p[0].quando, t1 = +ultimo.quando, giorni = (t1 - t0) / 864e5, lungo = giorni > 300, x = (q) => 8 + ((+q - t0) / (t1 - t0 || 1)) * (w - 8 - fine), y = (v) => (1 - (v - basso) / (alta - basso)) * h;
  const segni = []; { const q = new Date(p[0].quando); q.setHours(0, 0, 0, 0); if (lungo) { const mesi = giorni / 30.4, passo = [1, 2, 3, 6, 12, 24].find((m) => mesi / m <= 6) ?? 24; q.setDate(1); while (+q < t0 || q.getMonth() % Math.min(passo, 12)) q.setMonth(q.getMonth() + 1); for (; +q <= t1; q.setMonth(q.getMonth() + passo)) segni.push(new Date(q)); } else { const passo = Math.max(1, Math.ceil(giorni / (poche ? 3 : 5))); if (+q < t0) q.setDate(q.getDate() + 1); for (; +q <= t1; q.setDate(q.getDate() + passo)) segni.push(new Date(q)); } }
  const dueAnni = p[0].quando.getFullYear() !== ultimo.quando.getFullYear(), giorno = (q) => formatta(q, lungo ? { month: "short", year: "numeric" } : dueAnni ? { day: "numeric", month: "short", year: "2-digit" } : { day: "numeric", month: "short" });
  const leggi = (q) => formatta(q, lungo ? { day: "numeric", month: "short", year: "numeric" } : { weekday: "short", day: "numeric", month: "short" });
  const linea = (c, g) => { const gruppi = new Map(); for (const q of p) if (q[c] !== null) gruppi.set(q[g], [...(gruppi.get(q[g]) ?? []), `${x(q.quando).toFixed(1)},${y(q[c]).toFixed(1)}`]); return [...gruppi.values()].filter((l) => l.length > 1); };
  const frase = (q) => `${leggi(q.quando)} · ${q.b === null ? detto(q.v) : `${n(q.v, cifre)}/${n(q.b, cifre)} ${unita}`}${q.da ? " · " + q.da : ""}`, su = letto !== null ? p[letto] : null;
  const vicino = (e) => { const mx = e.clientX - area.current.getBoundingClientRect().left; let i = 0; p.forEach((q, j) => { if (Math.abs(x(q.quando) - mx) < Math.abs(x(p[i].quando) - mx)) i = j; }); return i; };
  return html`<div class="grafico" ref=${d}>${secondoNome && html`<div class="legenda"><span><svg width="22" height="10" aria-hidden="true"><path d="M0 5h22" /></svg>${s(nome)} ${detto(ultimo.v)}</span><span><svg width="22" height="10" aria-hidden="true"><path d="M0 5h22" stroke-dasharray="5 4" /></svg>${s(secondoNome)}${ultimo.b === null ? "" : " " + detto(ultimo.b)}</span></div>`}
    <div class="area-grafico" ref=${area} style=${{ height: alto + "px" }} onPointerMove=${(e) => setLetto(vicino(e))} onPointerLeave=${() => setLetto(null)} onClick=${(e) => p[vicino(e)].apri?.()}>
    <svg width=${larga} height=${alto} role="img" aria-label=${`${s(nome)}: ${p.map(frase).join("; ")}`}>
      ${righe.map((v) => html`<line key=${"r" + v} class="tacca" x1="0" x2=${w} y1=${Math.round(y(v)) + 0.5} y2=${Math.round(y(v)) + 0.5} /><text key=${"t" + v} x=${w + 5} y=${y(v) + 4}>${etichetta(v)}</text>`)}
      ${segni.map((q) => html`<line key=${"g" + +q} class="tacca giorno" x1=${x(q)} x2=${x(q)} y1="0" y2=${h} /><text key=${"d" + +q} x=${x(q) + 4} y=${h + 15}>${giorno(q)}</text>`)}
      <g><rect width=${larga} height=${h} fill="none" />${linea("v", "giro").map((l, i) => html`<polyline key=${"a" + i} points=${l.join(" ")} />`)}${secondoNome && linea("b", "giro2").map((l, i) => html`<polyline key=${"b" + i} points=${l.join(" ")} stroke-dasharray="5 4" />`)}
        ${p.map((q, i) => html`<circle key=${"p" + i} cx=${x(q.quando)} cy=${y(q.v)} r=${!secondoNome && i === p.length - 1 ? 3.8 : 3} />${q.b !== null && html`<circle key=${"q" + i} cx=${x(q.quando)} cy=${y(q.b)} r="3" />`}`)}
        ${!secondoNome && html`<text class="ultimo" x=${x(ultimo.quando) + 10} y=${y(ultimo.v) + 4}>${detto(ultimo.v)}</text>`}</g>
      ${su && html`<line class="lettura" x1=${x(su.quando)} x2=${x(su.quando)} y1="0" y2=${h} /><circle class="lettura" cx=${x(su.quando)} cy=${y(su.v)} r="6" />`}</svg>
    ${su && html`<${Detto} x=${x(su.quando)} y=${y(su.v)} larga=${larga}>${frase(su)}<//>`}</div></div>`;
}
/** L'etichetta del punto letto: dentro il grafico, sotto il punto quando sopra non c'è posto. Serve anche ai grafici fatti a mano. */
export const Detto = ({ x, y, larga, children }) => { const w = String(children).length * 7.2 + 20, su = y - 38 >= 0; return html`<span class="detto" style=${{ left: Math.min(Math.max(x, w / 2), Math.max(w / 2, larga - w / 2)) + "px", top: (su ? y - 38 : y + 12) + "px" }}>${children}</span>`; };
