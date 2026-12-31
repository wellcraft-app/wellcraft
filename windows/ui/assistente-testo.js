// Il testo di una risposta: come scorre mentre arriva (mac/App/AssistantFlow.swift) e come si disegna (AssistantRich.swift).
// I programmi mandano pezzi irregolari: qui entrano in coda ed escono a passo costante, a parole intere, senza righe che saltano né segni di
// formattazione a metà. La conversazione salvata ha sempre il testo intero.
import { html, useEffect, useMemo, useReducer } from "./terze/preact-htm.js";
import { calmo } from "./movimento.js";

export class Flusso {
  constructor() { this.id = null; this.tutto = ""; this.visto = ""; this.fresche = 0; this.fermo = true; this.ascolta = new Set(); this.giro = 0; }
  comincia(id) { this.smetti(); Object.assign(this, { id, tutto: "", visto: "", fresche: 0, a: 0, passo: 60, finito: false, fermo: false, detto: 0 }); this.avvisa(); }
  aggiungi(x) { this.tutto += x; this.corri(); }
  /** Il testo intero, quando il programma lo rimanda da capo: vale questo. */
  metti(x) { this.tutto = x; this.a = Math.min(this.a, x.length); this.corri(); }
  finisci() { if (this.fermo) return; this.finito = true; this.corri(); }
  smetti() { cancelAnimationFrame(this.giro); this.giro = 0; if (!this.fermo) { this.fermo = true; this.avvisa(); } }
  avvisa() { for (const f of this.ascolta) f(); }
  corri() {
    if (!this.id) return;
    // Con meno movimento, o a finestra nascosta, il testo c'è tutto subito.
    if (calmo() || document.hidden) { cancelAnimationFrame(this.giro); this.giro = 0; this.a = this.tutto.length; this.mostra(true); if (this.finito) this.smetti(); return; }
    if (this.giro) return;
    let prima = performance.now();
    const batti = (ora) => {
      if (document.hidden) { this.giro = 0; return this.corri(); }
      const dt = Math.min(0.1, Math.max(0, ora - prima) / 1000), resta = this.tutto.length - this.a; prima = ora;
      // Con più testo in coda si accelera, piano; a risposta finita la coda si svuota in meno di un secondo.
      const vuole = this.finito ? Math.max(260, resta * 5) : Math.max(70, resta * 2.2);
      this.passo += (vuole - this.passo) * Math.min(1, dt * 8); this.a = Math.min(this.tutto.length, this.a + this.passo * dt);
      if (resta <= 0) {
        if (this.fresche > 0) { this.fresche = Math.max(0, this.fresche - 3); this.avvisa(); }
        else { this.mostra(); if (this.finito) return this.smetti(); this.giro = 0; return; }
      } else this.mostra();
      this.giro = requestAnimationFrame(batti);
    };
    this.giro = requestAnimationFrame(batti);
  }
  mostra(calma) {
    const x = fermabile(this.tutto, Math.floor(this.a), this.finito && this.a >= this.tutto.length); if (x === this.visto) return;
    const cresciuto = x.length - this.visto.length; this.visto = x; this.fresche = calma ? 0 : Math.min(24, Math.max(0, Math.floor(this.fresche / 2) + cresciuto)); this.avvisa();
  }
  /** Le frasi finite e non ancora lette, per chi usa un lettore dello schermo. */
  frasi() {
    if (this.detto > this.tutto.length) this.detto = 0;
    const resto = this.tutto.slice(this.detto), i = this.finito ? resto.length - 1 : Math.max(...[".", "!", "?", "\n"].map((x) => resto.lastIndexOf(x)));
    // «1.500» o «es.» in mezzo alla frase: serve uno spazio dopo.
    if (i < 0 || !(this.finito || i + 1 === resto.length || /\s/.test(resto[i + 1]) || resto[i] === "\n")) return null;
    const x = resto.slice(0, i + 1); this.detto += x.length; return x.trim() || null;
  }
}
/** Un componente che segue il testo a ogni passo: si ridisegna lui solo. */
export function useFlusso(f) { const [, su] = useReducer((x) => x + 1, 0); useEffect(() => { f.ascolta.add(su); return () => f.ascolta.delete(su); }, [f]); return f; }

const segni = (x, che) => x.split(che).length - 1;
/** Dove si può fermare chi legge: a fine parola; elenchi, tabelle e codice entrano a righe o blocchi interi. */
export function fermabile(x, n, finito) {
  if (finito) return x;
  if (n <= 0 || !x) return "";
  const fine = Math.min(n, x.length), prima = x.slice(0, fine), inizio = prima.lastIndexOf("\n") + 1, chiude = (da) => x.indexOf("\n", da);
  // Dentro un blocco di codice: tutto o niente.
  if (segni(prima, "```") % 2 === 1) { const apre = prima.lastIndexOf("```"), c = x.indexOf("```", apre + 3); return x.slice(0, c < 0 ? apre : c + 3); }
  const riga = x.slice(inizio, chiude(inizio) < 0 ? undefined : chiude(inizio)), nuda = riga.trimStart(), barra = (da) => /^ *\|/.test(x.slice(da, da + 40));
  if (nuda.startsWith("|")) {
    let da = inizio;
    while (da > 0) { const su = x.lastIndexOf("\n", da - 2) + 1; if (su >= da || !barra(su)) break; da = su; }   // la prima riga della tabella
    for (let a = inizio; ;) { const e = chiude(a); if (e < 0 || e + 1 === x.length) return x.slice(0, da); if (!barra(e + 1)) return x.slice(0, e); a = e + 1; }
  }
  // Un segno d'elenco appena cominciato, un titolo o una riga di trattini: si aspetta di sapere che cos'è.
  if (/^([-*•]|[0-9]{1,3}[.)]) /.test(nuda) || nuda.startsWith("#") || /^[-*•#`0-9.)]{1,3}$/.test(nuda)) return x.slice(0, chiude(inizio) < 0 ? inizio : chiude(inizio));
  if (fine === x.length || !/\s/.test(x[fine])) { const p = x.slice(inizio, fine).search(/\s\S*$/); return p < 0 ? x.slice(0, inizio) : chiuso(x.slice(0, inizio + p)); }
  return chiuso(prima);
}
/** Un grassetto non ancora chiuso si chiude qui: così non si vedono gli asterischi e il testo non cambia peso. */
export function chiuso(x) {
  const i = x.lastIndexOf("\n\n") + 1 ? x.lastIndexOf("\n\n") + 2 : 0; let coda = x.slice(i);
  for (const m of ["**", "`"]) if (segni(coda, m) % 2 === 1) coda = coda.endsWith(m) ? coda.slice(0, -m.length) : coda.trimEnd() + m;
  return x.slice(0, i) + coda;
}

// ── Dal testo ai blocchi.
const celle = (x) => x.trim().replace(/^\|/, "").replace(/\|$/, "").split("|").map((c) => c.trim());
export function blocchi(x) {
  const fuori = [], righe = x.split("\n"); let para = [], codice = null;
  const versa = () => { if (para.length) { fuori.push({ tipo: "testo", x: para.join("\n") }); para = []; } };
  for (let i = 0; i < righe.length;) {
    const cruda = righe[i], l = cruda.trim(); i++;
    if (l.startsWith("```")) { if (codice) { fuori.push({ tipo: "codice", x: codice.join("\n") }); codice = null; } else { versa(); codice = []; } continue; }
    if (codice) { codice.push(cruda); continue; }
    if (!l) { versa(); continue; }
    // Una tabella comincia con due righe: intestazione e trattini.
    if (l.startsWith("|") && i < righe.length && righe[i].includes("|") && /^\|?[ :|-]*-[ :|-]*$/.test(righe[i].trim())) {
      versa(); const r = [celle(l)]; i++;
      while (i < righe.length && righe[i].trim().startsWith("|")) r.push(celle(righe[i++]));
      fuori.push({ tipo: "tabella", r: r.map((c) => r[0].map((_, k) => c[k] ?? "")) }); continue;
    }
    const titolo = /^#{1,6} +/.exec(l), segno = /^([-*•]|[0-9]{1,3}[.)]) +/.exec(l), livello = Math.min(2, Math.floor(/^ */.exec(cruda)[0].length / 2));
    if (titolo) { versa(); fuori.push({ tipo: "titolo", x: l.slice(titolo[0].length) }); continue; }
    if (segno) { versa(); fuori.push({ tipo: "voce", x: l.slice(segno[0].length), segno: /\d/.test(segno[1]) ? segno[1] : "•", livello }); continue; }
    if (/^([-*_])( ?\1){2,}$/.test(l)) { versa(); continue; }
    para.push(cruda);
  }
  if (codice) fuori.push({ tipo: "codice", x: codice.join("\n") });
  versa(); return fuori;
}
/** Grassetti e corsivi sì; i collegamenti no: un indirizzo scritto dall'IA non deve portare fuori dati con un clic. → [{x, b, i, c, d}] */
export function tratti(x, stile = {}) {
  const fuori = []; let piano = "";
  const versa = () => { if (piano) { fuori.push({ x: piano, ...stile }); piano = ""; } };
  for (let i = 0; i < x.length;) {
    const r = x.slice(i), prima = x[i - 1] ?? " "; let m;
    if ((m = /^\\([!-/:-@[-`{-~])/.exec(r))) { piano += m[1]; i += 2; continue; }
    if ((m = /^(`+)([^]*?[^`])\1(?!`)/.exec(r))) { versa(); fuori.push({ x: m[2].replace(/^ (.*[^ ].*) $/s, "$1"), ...stile, c: true }); i += m[0].length; continue; }
    if ((m = /^(\*\*|__)(?=\S)([^]*?\S)\1(?!\*)/.exec(r)) && (m[1] === "**" || !/\w/.test(prima))) { versa(); fuori.push(...tratti(m[2], { ...stile, b: true })); i += m[0].length; continue; }
    if ((m = /^~~(?=\S)([^]*?\S)~~/.exec(r))) { versa(); fuori.push(...tratti(m[1], { ...stile, d: true })); i += m[0].length; continue; }
    if ((m = /^\*(?=[^\s*])([^*]*?[^\s*])\*(?!\*)/.exec(r)) || (!/\w/.test(prima) && (m = /^_(?=[^\s_])([^_]*?[^\s_])_(?!\w)/.exec(r)))) { versa(); fuori.push(...tratti(m[1], { ...stile, i: true })); i += m[0].length; continue; }
    if ((m = /^!?\[([^\]]*)\]\((?:[^()\s]|\([^()]*\))*(?:\s+"[^"]*")?\)/.exec(r))) { versa(); fuori.push(...tratti(m[1], stile)); i += m[0].length; continue; }
    if ((m = /^<(https?:[^\s<>]+)>/.exec(r))) { piano += m[1]; i += m[0].length; continue; }
    piano += x[i++];
  }
  versa(); return fuori;
}
export const senzaSegni = (x) => tratti(x).map((t) => t.x).join("");

// ── Il disegno.
const veste = (t, k, o) => { let x = o < 1 ? html`<span style=${{ opacity: o }}>${t.x}</span>` : t.x; if (t.c) x = html`<code>${x}</code>`; if (t.d) x = html`<s>${x}</s>`; if (t.i) x = html`<em>${x}</em>`; return t.b ? html`<strong key=${k}>${x}</strong>` : html`<span key=${k}>${x}</span>`; };
/** Un testo le cui ultime `fresche` lettere stanno ancora comparendo. Quattro gradini bastano: l'occhio vede una dissolvenza. */
export function Parole({ x, fresche = 0 }) {
  const l = tratti(x); if (!fresche) return l.map((t, k) => veste(t, k, 1));
  const passo = Math.max(1, Math.floor(fresche / 4)), tot = l.reduce((a, t) => a + t.x.length, 0), fuori = []; let a = 0;
  // Dal fondo: 0,25 · 0,45 · 0,65 · 0,85, poi pieno.
  const opaco = (p) => { const g = Math.floor((tot - 1 - p) / passo); return g < 4 ? 0.25 + 0.2 * g : 1; };
  for (const t of l) {
    let i = 0;
    while (i < t.x.length) { const o = opaco(a + i); let j = i + 1; while (j < t.x.length && opaco(a + j) === o) j++; fuori.push(veste({ ...t, x: t.x.slice(i, j) }, fuori.length, o)); i = j; }
    a += t.x.length;
  }
  return fuori;
}
const numeri = (r, k) => k > 0 && r.length > 1 && r.slice(1).every((c) => !c[k] || /^[\p{N}+\-−<>~≈]/u.test(c[k]));
/** Una tabella piccola: va a capo nelle celle; se le colonne sono tante scorre di lato. */
const Tabella = ({ r }) => html`<div class=${"ia-tabella" + (r[0].length > 4 ? " larga" : "")} tabindex=${r[0].length > 4 ? 0 : null}><table><thead><tr>${r[0].map((c, k) => html`<th key=${k} scope="col" class=${numeri(r, k) ? "destra" : ""}><${Parole} x=${c} /></th>`)}</tr></thead>
  <tbody>${r.slice(1).map((riga, i) => html`<tr key=${i}>${riga.map((c, k) => html`<td key=${k} class=${numeri(r, k) ? "destra" : ""}><${Parole} x=${c} /></td>`)}</tr>`)}</tbody></table></div>`;
/** Il testo di una risposta. `ferma`: mentre arriva non si seleziona. */
export const Ricco = ({ x, ferma, fresche = 0 }) => useMemo(() => {
  const l = blocchi(x);
  return html`<div class=${"ia-ricco" + (ferma ? " ferma" : "")}>${l.map((b, i) => {
    const n = i === l.length - 1 ? fresche : 0;
    if (b.tipo === "titolo") return html`<h4 key=${i}><${Parole} x=${b.x} /></h4>`;
    if (b.tipo === "voce") return html`<div key=${i} class="voce" style=${{ marginLeft: b.livello * 16 + "px" }}><span class="segno" aria-hidden=${b.segno === "•" ? "true" : null}>${b.segno}</span><p><${Parole} x=${b.x} fresche=${n} /></p></div>`;
    if (b.tipo === "tabella") return html`<${Tabella} key=${i} r=${b.r} />`;
    if (b.tipo === "codice") return html`<pre key=${i} tabindex="0"><code>${b.x}</code></pre>`;
    return html`<p key=${i}><${Parole} x=${b.x} fresche=${n} /></p>`;
  })}</div>`;
}, [x, ferma, fresche]);
/** Una risposta mentre arriva. La parte già ferma si divide in blocchi una volta sola; si ricalcola solo l'ultimo pezzo. */
export function InArrivo({ flusso }) {
  const { visto, fresche } = useFlusso(flusso), i = visto.lastIndexOf("\n\n"), taglia = i >= 0 && segni(visto.slice(0, i), "```") % 2 === 0;
  // Chi ascolta lo schermo riceve le frasi finite, non ogni parola.
  return html`<div class="ia-arrivo" aria-hidden="true">${taglia && html`<${Ricco} x=${visto.slice(0, i)} ferma />`}${visto && html`<${Ricco} key="coda" x=${taglia ? visto.slice(i + 2) : visto} ferma fresche=${fresche} />`}</div>`;
}
