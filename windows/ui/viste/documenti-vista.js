// Il file di un documento dentro la pagina (MacDocFile) e il testo riordinato (DocSheet, DocTable in mac/App/DocTidy.swift).
import { html, useEffect, useState } from "../terze/preact-htm.js";
import { sistema } from "../nucleo.js";
import { s } from "../lingua.js";
import { Tasto } from "../componenti.js";
import { estensione } from "./salute-comune.js";
import { byte } from "./documenti-coda.js";

const MIME = { pdf: "application/pdf", png: "image/png", gif: "image/gif", webp: "image/webp", bmp: "image/bmp" };
/** Il PDF lo mostra il lettore di Windows, in una copia senza script; se la pagina non può, resta «Apri il file originale». */
export function FileVisto({ file, cartella, titolo, apri }) {
  const [x, set] = useState(null), [no, setNo] = useState(false), e = estensione(file);
  useEffect(() => {
    let vivo = true, url; set(null); setNo(false);
    const bloccato = (q) => q.violatedDirective?.startsWith("frame-src") && setNo(true); document.addEventListener("securitypolicyviolation", bloccato);
    sistema(e === "pdf" ? "vedi_pdf" : "leggi_documento", { cartella, file }).then((r) => {
      if (!vivo) return; if (!r.ok) return setNo(true); const b = byte(r.data);
      if (["txt", "csv", "md", "json"].includes(e)) { let t; try { t = new TextDecoder("utf-8", { fatal: true }).decode(b); } catch { t = new TextDecoder("windows-1252").decode(b); } return set({ testo: t }); }
      url = URL.createObjectURL(new Blob([b], { type: MIME[e] ?? "image/jpeg" })); set({ url });
    });
    return () => { vivo = false; document.removeEventListener("securitypolicyviolation", bloccato); if (url) URL.revokeObjectURL(url); };
  }, [file, cartella]);
  if (no) return html`<div class="file-muto"><p class="sub">${s("Il file non si apre.")}</p>${apri && html`<${Tasto} onClick=${apri}>Apri il file originale<//>`}</div>`;
  if (!x) return html`<div class="attesa" aria-busy="true" />`;
  return x.testo !== undefined ? html`<div class=${"file-testo testo" + (e === "csv" ? " mono" : "")} tabindex="0"><p>${x.testo}</p></div>` : e === "pdf" ? html`<iframe class="file-pdf" src=${x.url + "#toolbar=0&navpanes=0"} title=${titolo} />` : html`<div class="file-foto"><img src=${x.url} alt=${titolo} onError=${() => setNo(true)} /></div>`;
}

// ── Testo riordinato: titoli, elenchi, tabelle e paragrafi. I punti illeggibili si dicono.
export const ILLEGGIBILE = "[non si legge]";
export function blocchi(testo) {
  const out = [], righe = String(testo ?? "").split("\n"), celle = (r) => r.trim().replace(/^\||\|$/g, "").split("|").map((c) => c.trim());
  for (let i = 0; i < righe.length; i++) {
    const r = righe[i].trim(); if (!r) continue;
    if (r.startsWith("|")) { const t = []; while (i < righe.length && righe[i].trim().startsWith("|")) { const c = celle(righe[i++]); if (!c.every((q) => /^:?-+:?$/.test(q))) t.push(c); } i--; const n = t[0].length; out.push({ tabella: t.map((q) => Array.from({ length: n }, (_, k) => q[k] ?? "")) }); }
    else if (/^#+\s/.test(r)) out.push({ titolo: r.replace(/^#+\s+/, "") }); else if (/^([-*•]|\d+[.)])\s/.test(r)) out.push({ voce: r.replace(/^([-*•]|\d+[.)])\s+/, "") }); else out.push({ testo: r });
  }
  return out;
}
/** La tabella che si può usare come scheda o come piano, se c'è. */
export const tabellaUtile = (testo, area) => blocchi(testo).find((b) => b.tabella?.length > 1 && (area === "training" ? ["esercizio", "serie", "ripetizioni"] : ["pasto", "alimento", "grammi"]).every((k) => b.tabella[0].some((c) => c.toLowerCase() === k)))?.tabella ?? null;
const parole = (t) => t.replaceAll(ILLEGGIBILE, `**${s("non si legge")}**`).split(/\*\*(.+?)\*\*/g).map((p, i) => (i % 2 ? html`<b>${p}</b>` : p));
function Voci({ t }) {
  const testa = t[0].map((c) => c.toLowerCase()), g = testa.indexOf("giorno"), nome = [testa.indexOf("esercizio"), testa.indexOf("alimento"), testa.findIndex((_, i) => i !== g)].find((i) => i >= 0) ?? 0; let ultimo = "";
  return html`<div class="tabella-riordinata">${t.slice(1).map((r) => { const d = g >= 0 ? r[g] : "", nuovo = d && d !== ultimo; if (nuovo) ultimo = d; return html`${nuovo && html`<h4>${parole(d)}</h4>`}<div><b>${parole(r[nome] || "–")}</b><small>${r.map((c, i) => (i !== nome && i !== g && c ? html`<span>${s(t[0][i])} ${parole(c)}</span>` : null))}</small></div>`; })}</div>`;
}
export const Riordinato = ({ testo }) => html`<div class="riordinato testo">${blocchi(testo).map((b) => (b.tabella ? html`<${Voci} t=${b.tabella} />` : b.titolo ? html`<h3>${parole(b.titolo)}</h3>` : b.voce ? html`<p class="voce-elenco">${parole(b.voce)}</p>` : html`<p>${parole(b.testo)}</p>`))}</div>`;
