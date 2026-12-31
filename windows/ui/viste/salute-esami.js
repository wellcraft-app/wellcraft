// Esami del sangue (mac/App/MacLabs.swift, MacLabsPick.swift, apple/App/LabValues.swift): i valori come li ha scritti la persona, nel tempo.
// Nessun intervallo di riferimento, nessun colore, nessuna lettura del valore. Il testo del referto è sempre quello che comanda.
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, leggi, scrivi, prova, sistema, impostazione, imposta, notifica } from "../nucleo.js";
import { s, f, italiano, locale } from "../lingua.js";
import { oggi, quanti, spostaMesi, dataAnno } from "../formati.js";
import { Campo, Comandi, Data, Icona, Interruttore, MenuTasto, Menu, Riquadro, Segmenti, Tasto, Testo, useBozza, Attesa } from "../componenti.js";
import { Colonne } from "../colonne.js";
import { Nuvola } from "../nuvola.js";
import { Presenza, useCambio, useTrapasso } from "../movimento.js";
import { Grafico, punti } from "../grafico.js";
import { elimina } from "../annulla.js";
import { giorno, lunga, unisci, detto, fileDi, apriFile, Elenco, Linea, Comando, Ancora, ModuloSalute, campo, Lungo, NotaModulo, pieno, usePorta } from "./salute-comune.js";
import { VuotoSalute } from "./salute-elenchi.js";
import { esporta } from "./salute-pdf.js";

// ── Asse e parole (LabAxis, LabUnit, LabText)
const sopra = (v) => { const p = 10 ** Math.floor(Math.log10(v)); return ([1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10, 12].find((k) => k * p > v * 1.000001) ?? 12) * p; };
/** L'asse parte da zero e finisce poco sopra il valore più alto: due esami diversi si leggono allo stesso modo. */
export function scalaEsami(v) { const min = Math.min(0, ...v), max = Math.max(0, ...v), giu = min < 0 ? -sopra(-min) : 0, su = max > 0 ? sopra(max) : min < 0 ? 0 : 1; return [giu, su]; }
export const unitaScritta = (u) => (u ?? "").replace(/\^3/g, "³").replace(/\^-1/g, "⁻¹");
/** La cifra del referto con i separatori della lingua e gli stessi decimali; se non è un numero solo, resta il testo. */
export function cifra(testo, v) {
  const t = String(testo ?? "").trim(), m = t.match(/^([^\d]*)(\d[\d.,]*)$/); if (!m || v == null || /[-−]/.test(m[1])) return t;
  const cifre = m[2].replace(/[.,]/g, ""); let posti = -1;
  for (let p = 0; p <= 6; p++) if (Math.abs(v).toFixed(p).replace(".", "") === cifre) { posti = p; break; }
  if (posti < 0) return t;
  const separa = (m[2].match(/[.,]/g) ?? []).length > (posti > 0 ? 1 : 0);
  return m[1] + new Intl.NumberFormat(locale, { minimumFractionDigits: posti, maximumFractionDigits: posti, useGrouping: separa ? "always" : false }).format(Math.abs(v));
}
export const valoreEsame = (r) => cifra(r.value_text, r.value);
export const scrittoIntero = (r) => [valoreEsame(r), unitaScritta(r.unit)].filter(Boolean).join(" ");
const numerico = (r) => r.sign == null && r.value != null;
export const PERIODI = [[6, "6 mesi"], [12, "Un anno"], [0, "Tutto"]];

// ── Serie, preferiti, vista
/** Tutte le serie, dalla più recente. */
export const serieEsami = () => (get("labs.series") ?? []).filter((x) => x.rows.length).sort((a, b) => { const x = a.rows.at(-1).date, y = b.rows.at(-1).date; return x === y ? a.name.localeCompare(b.name) : x < y ? 1 : -1; });
export function preferiti(l) {
  const scelti = (get("labs.favorites.list") ?? []).map((x) => (typeof x === "string" ? x : x.key)).filter((k) => l.some((x) => x.key === k)), nuovo = !scelti.length, conPiu = l.filter((x) => x.rows.filter(numerico).length > 1), id = nuovo ? (conPiu.length ? conPiu : l).slice(0, 4).map((x) => x.key) : scelti;
  const voce = (k) => { const x = l.find((y) => y.key === k); return { name: x.name, unit: x.unit ?? "" }; };
  return { nuovo, id, serie: id.map((k) => l.find((x) => x.key === k)),
    /** La prima scelta scrive l'insieme che si vedeva: gli altri non spariscono. */
    cambia: async (k, su) => { if (!nuovo) return scrivi("labs.favorites.save", { items: [voce(k)], on: su }); const poi = su ? [...id, k] : id.filter((x) => x !== k); return poi.length ? scrivi("labs.favorites.save", { items: poi.map(voce), on: true }) : null; },
    ordina: async (chiavi) => (nuovo ? scrivi("labs.favorites.save", { items: chiavi.map(voce), on: true }) : scrivi("labs.favorites.order", { keys: chiavi })) };
}
const mesi = () => +impostazione("labs.months", 0) || 0, vista = () => (impostazione("labs.view", "charts") === "list" ? "list" : "charts"), filtro = (nuovo) => { const v = impostazione("labs.filter", ""); return ["picked", "date", "name"].includes(v) ? v : nuovo ? "date" : "picked"; };
const FILTRI = [["picked", "Preferiti"], ["date", "Per data"], ["name", "Per nome"]];
const inPeriodo = (r, m) => { if (!m) return r; const da = spostaMesi(oggi(), -m); return r.filter((x) => x.date >= da); };
const Periodo = () => html`<${Segmenti} voci=${PERIODI} scelta=${mesi()} cambia=${(k) => imposta("labs.months", String(k))} nome="Periodo" />`;
const Filtro = ({ f: v }) => html`<${Segmenti} voci=${FILTRI} scelta=${v} cambia=${(k) => imposta("labs.filter", k)} nome="Ordine" />`;
const filtrati = (l, p, v) => (v === "picked" ? p.serie : v === "name" ? [...l].sort((a, b) => a.name.localeCompare(b.name)) : l);
const VISTE = [["charts", "Grafici"], ["list", "Elenco"]];

/** Un esame: la linea nel tempo, o il valore solo quando è uno. */
function Traccia({ x, m, apri }) {
  const r = inPeriodo(x.rows, m), nome = html`<span class="nome-traccia"><b>${x.name}</b><small>${unitaScritta(x.unit)}</small></span>`, u = r.at(-1), num = r.filter(numerico);
  return html`<div class="traccia">${apri ? html`<button type="button" class="nudo" aria-label=${detto("Apri", x.name)} onClick=${apri}>${nome}</button>` : nome}${!r.length ? html`<p class="sub">${s("Nessun valore in questo periodo.")}</p>` : r.length > 1 && num.length ? html`<${GraficoEsame} r=${r} x=${x} alto=${174} />` : html`<div class="solo-valore"><b class="grande">${valoreEsame(u)}</b><small>${unisci(lunga(u.date), r.length > 1 && f("%lld valori", r.length))}</small></div>`}</div>`;
}
function GraficoEsame({ r, x, alto }) {
  const num = r.filter(numerico), fuori = r.filter((y) => !numerico(y));
  return html`${num.length > 0 && html`<${Grafico} alto=${alto} punti=${punti(r.map((y) => (numerico(y) ? y : { ...y, value: null })), { data: (y) => y.date, valore: "value", da: (y) => y.document_title, apri: (y) => { const u = fileDi(y.document_id); return u ? () => apriFile(u) : null; } })} nome=${x.name} unita=${unitaScritta(x.unit)} cifre=${2} scala=${scalaEsami(num.map((y) => y.value))} />`}${fuori.length > 0 && html`<p class="sub nota-piccola">${f("Non nel grafico: %@", fuori.map((y) => `${valoreEsame(y)} (${dataAnno(y.date)})`).join(", "))}</p>`}`;
}

/** Quali esami seguire e in che ordine. Chi è scelto all'apertura sta in cima e non si sposta mentre si tocca. */
function Scelta({ l, p, chiudi }) {
  const [modo, setModo] = useState("pick"), [q, setQ] = useState(""), [cima] = useState(p.id), [preso, setPreso] = useState(null), [ordine, setOrdine] = useState(null), righe = useRef(), chiavi = ordine ?? p.id;
  const tutti = [...cima.map((k) => l.find((x) => x.key === k)).filter(Boolean), ...l.filter((x) => !cima.includes(x.key))].filter((x) => x.name.toLowerCase().includes(q.trim().toLowerCase()));
  const metti = (k, i) => { const v = chiavi.filter((x) => x !== k); v.splice(Math.max(0, Math.min(v.length, i)), 0, k); return v; }, salva = async (v) => { setOrdine(v); await p.ordina(v); setOrdine(null); };
  const muovi = (e) => { if (!preso) return; const y = e.clientY, i = [...righe.current.children].findIndex((r) => { const b = r.getBoundingClientRect(); return y < b.bottom; }); const v = metti(preso, i < 0 ? chiavi.length : i); if (v.join() !== chiavi.join()) setOrdine(v); };
  return html`<${Nuvola} chiudi=${chiudi} classe="nuvola scelta-esami" aria-label=${s("Scegli gli esami")}><div style=${{ height: Math.min(480, 150 + 34 * l.length) + "px" }}><${Segmenti} voci=${[["pick", "Scegli"], ["sort", "Ordine"]]} scelta=${modo} cambia=${setModo} nome="Scegli gli esami" />
    ${modo === "pick" ? html`${l.length > 8 && html`<label class="cerca-salute"><input type="text" placeholder=${s("Cerca un esame")} aria-label=${s("Cerca un esame")} value=${q} onInput=${(e) => setQ(e.currentTarget.value)} /></label>`}${p.nuovo && html`<p class="sub nota-piccola">${s("Finché non scegli, vedi i primi quattro.")}</p>`}<div class="scorre-salute">${tutti.map((x) => { const su = p.id.includes(x.key); return html`<label class="spunta" key=${x.key}><input type="checkbox" checked=${su} disabled=${su && p.nuovo && p.id.length === 1} onChange=${() => p.cambia(x.key, !su)} /><span>${x.name}</span><small class="sub">${unitaScritta(x.unit)}</small></label>`; })}</div>`
      : html`<p class="sub nota-piccola">${s("Trascina per cambiare l’ordine.")}</p><div class="scorre-salute ordine" ref=${righe} onPointerMove=${muovi} onPointerUp=${() => { if (preso) { setPreso(null); if (ordine) salva(ordine); } }}>${chiavi.map((k, i) => { const x = l.find((y) => y.key === k); return x && html`<div key=${k} class=${preso === k ? "preso" : ""} tabindex="0" role="listitem" aria-label=${x.name} onPointerDown=${(e) => { righe.current.setPointerCapture?.(e.pointerId); setPreso(k); }} onKeyDown=${(e) => { const di = { ArrowUp: -1, ArrowDown: 1 }[e.key]; if (di && e.altKey) { e.preventDefault(); salva(metti(k, i + di)); } }}><${Icona} nome="righe" lato=${15} /><span>${x.name}</span><button type="button" class="tasto tondo piccolo" disabled=${!i} aria-label=${detto("Sposta prima", x.name)} title=${s("Sposta prima")} onPointerDown=${(e) => e.stopPropagation()} onClick=${() => salva(metti(k, i - 1))}><${Icona} nome="su" lato=${13} /></button><button type="button" class="tasto tondo piccolo" disabled=${i === chiavi.length - 1} aria-label=${detto("Sposta dopo", x.name)} title=${s("Sposta dopo")} onPointerDown=${(e) => e.stopPropagation()} onClick=${() => salva(metti(k, i + 1))}><${Icona} nome="giu" lato=${13} /></button></div>`; })}</div>`}</div><//>`;
}
function TastoScelta({ l, p, su, gira }) { return html`<span class="ancora-scelta"><${Tasto} aria-expanded=${su} onClick=${() => gira(!su)}>${p.id.length === 1 ? s("1 esame scelto") : f("%lld esami scelti", p.id.length)}<${Icona} nome="down" lato=${12} /><//>${su && html`<${Scelta} l=${l} p=${p} chiudi=${() => gira(false)} />`}</span>`; }

// ── Il riquadro
export function EsamiRiquadro({ c, elenco, chiedi }) {
  const l = serieEsami(), p = preferiti(l), [sceglie, setSceglie] = useState(false), aggiungi = () => chiedi({ cosa: "lab" }), grande = c.span === "wide", v = vista(), fi = filtro(p.nuovo), apri = (x) => elenco("labs", x.key);
  const qui = useRef(); useCambio(qui, v); useTrapasso(() => qui.current, p.id.join(), "content", { sfuma: ":scope > .traccia", sposta: ":scope > .traccia" });
  const riga = (x, conData) => { const u = x.rows.at(-1); return html`<li key=${x.key} class="riga-esame"><button type="button" onClick=${() => apri(x)} aria-label=${`${x.name}, ${scrittoIntero(u)}, ${giorno(u.date)}`}><span>${x.name}</span></button><b>${scrittoIntero(u)}</b>${conData && html`<small>${giorno(u.date)}</small>`}</li>`; };
  const scheda = (corpo) => html`<${Riquadro} icona="flask" titolo="Esami del sangue" area="health" azione=${l.length > 0 && ["Aggiungi", "Aggiungi valori di un esame", aggiungi]}><div class="corpo-riquadro">${corpo}</div><//>`;
  if (!l.length) return scheda(html`<div class="vuoto-salute"><p>${s("Scrivi i valori di un referto e li rivedi nel tempo.")}</p><${Tasto} onClick=${aggiungi}>Aggiungi i primi valori<//></div>`);
  const scelte = !grande || v === "charts" ? p.serie : filtrati(l, p, fi), due = c.dentro > 560;
  let mostrate, corpo;
  if (!grande) { mostrate = scelte.slice(0, Math.max(4, c.righe(36, 30))); corpo = html`<ul class="fili" ref=${qui}>${mostrate.map((x) => riga(x))}</ul>`; }
  else if (v === "charts") {
    const stanno = Math.max(1, Math.floor((c.dentro + 28) / 308)); mostrate = scelte.slice(0, stanno === 1 ? 4 : stanno * 3); const linee = Math.ceil(mostrate.length / stanno), per = Math.ceil(mostrate.length / linee);
    corpo = html`<div class="tracce" ref=${qui} style=${{ gridTemplateColumns: `repeat(${per}, minmax(0, 1fr))` }}>${mostrate.map((x) => html`<${Traccia} key=${x.key} x=${x} m=${mesi()} apri=${() => apri(x)} />`)}</div>`;
  } else { mostrate = scelte.slice(0, due ? 14 : 7); const meta = due ? Math.ceil(mostrate.length / 2) : mostrate.length; corpo = html`<div class="affianca-30" ref=${qui}><ul class="fili">${mostrate.slice(0, meta).map((x) => riga(x, true))}</ul>${due && html`<ul class="fili">${mostrate.slice(meta).map((x) => riga(x, true))}</ul>`}</div>`; }
  const nascosti = l.length > mostrate.length;
  return scheda(html`${grande && html`<div class=${"comandi-esami" + (c.dentro > 640 ? "" : " due-righe")}><${Segmenti} voci=${VISTE} scelta=${v} cambia=${(x) => imposta("labs.view", x)} nome="Come vedere gli esami" /><${TastoScelta} l=${l} p=${p} su=${sceglie} gira=${setSceglie} /><span class="spazio" />${v === "charts" ? html`<${Periodo} />` : html`<${Filtro} f=${fi} />`}</div>`}${corpo}
    <div class="fila stretta"><${Tasto} tipo="collega" onClick=${() => elenco("labs")}>${!nascosti ? "Andamento ed esportazione" : grande ? f("Tutti gli esami (%lld)", l.length) : f("Tutti (%lld)", l.length)}<//>${p.nuovo && grande && html`<${Tasto} tipo="collega" onClick=${() => setSceglie(true)}>Scegli gli esami che vuoi seguire<//>`}</div>`);
}

// ── L'elenco
export function ElencoEsami({ voce, chiedi }) {
  const l = serieEsami(), p = preferiti(l), [su, setSu] = useState(["charts", "picked"].includes(voce) ? null : voce ?? null), [v, setV] = useState(voce === "charts" ? "charts" : "list"), [fi, setF] = useState(voce === "picked" ? "picked" : "date"), [q, setQ] = useState(""), [sceglie, setSceglie] = useState(false), aggiungi = () => chiedi({ cosa: "lab" });
  usePorta(su && "esame-" + su, "start");
  const qui = useRef(); useTrapasso(() => qui.current?.parentElement, v, "content", { sfuma: ":scope > :not(header, .scelta-vista)" });
  useTrapasso(() => qui.current?.parentElement, p.id.join(), "content", { sfuma: ".traccia", sposta: ".traccia" });
  const mostrati = filtrati(l, p.nuovo && fi === "picked" ? { serie: [] } : p, fi).filter((x) => x.name.toLowerCase().includes(q.trim().toLowerCase()));
  return html`<${Elenco} titolo="Esami del sangue" classe="esami" comandi=${html`${l.length > 0 && html`<${Comando} testo="Esporta…" fai=${() => chiedi({ cosa: "labExport" })} />`}<${Comando} testo="Aggiungi" nome=${s("Esami del sangue")} fai=${aggiungi} />`}>${!l.length ? html`<${VuotoSalute} testo="Ancora nessun esame. Scrivi i valori come sono sul referto." azione="Aggiungi i primi valori" fai=${aggiungi} />` : html`
    <div class="scelta-vista" ref=${qui}><${Segmenti} voci=${[["list", "Elenco"], ["charts", "Grafici"]]} scelta=${v} cambia=${setV} nome="Come vedere gli esami" /></div>
    ${v === "charts" ? html`<div class="comandi-esami sui-grafici"><${TastoScelta} l=${l} p=${p} su=${sceglie} gira=${setSceglie} /><span class="spazio" /><${Periodo} /></div><${Colonne} minimo=${340} gap=${24} tra=${28}>${p.serie.map((x) => html`<${Traccia} key=${x.key} x=${x} m=${mesi()} apri=${() => { setV("list"); setSu(x.key); }} />`)}<//>`
      : html`<div class="comandi-esami"><label class="cerca-salute larga"><input type="text" placeholder=${s("Cerca un esame")} aria-label=${s("Cerca un esame")} value=${q} onInput=${(e) => setQ(e.currentTarget.value)} /></label><span class="spazio" /><${Segmenti} voci=${FILTRI} scelta=${fi} cambia=${setF} nome="Ordine" /></div>
      ${!mostrati.length && html`<p class="sub primo">${s(fi === "picked" && !pieno(q) ? "Ancora nessun preferito. Tocca la stella accanto a un esame." : "Nessun esame con questo nome.")}</p>`}<div class="linee">${mostrati.map((x) => { const u = x.rows.at(-1), sua = !p.nuovo && p.id.includes(x.key), aperto = su === x.key; return html`<div key=${x.key} id=${"esame-" + x.key} class="voce-aperta"><${Linea} larga=${110} guida=${html`<span class="sub">${giorno(u.date)}</span>`} titolo=${x.name} dettaglio=${quanti(x.rows.length, "1 valore", "%lld valori")} onClick=${() => setSu(aperto ? null : x.key)}
        comandi=${html`<b>${scrittoIntero(u)}</b><${Comando} testo=${aperto ? "Chiudi" : "Andamento"} nome=${x.name} aria-expanded=${aperto} fai=${() => setSu(aperto ? null : x.key)} /><button type="button" class=${"stella" + (sua ? " su" : "")} aria-pressed=${sua} aria-label=${`${s(sua ? "Togli dai preferiti" : "Aggiungi ai preferiti")}, ${x.name}`} title=${s(sua ? "Togli dai preferiti" : "Aggiungi ai preferiti")} onClick=${(e) => { e.stopPropagation(); scrivi("labs.favorites.save", { items: [{ name: x.name, unit: x.unit ?? "" }], on: !sua }); }}><${Icona} nome=${sua ? "stella-piena" : "stella"} lato=${19} /></button>`} />
        <${Presenza} su=${aperto} tipo="opacita">${aperto && html`<div><${Andamento} x=${x} chiedi=${chiedi} rinominato=${setSu} /></div>`}<//></div>`; })}</div>`}`}<//>`;
}
function Andamento({ x, chiedi, rinominato }) {
  const [q, setQ] = useState(12), [nuovo, setNuovo] = useState(null), m = mesi(), r = inPeriodo(x.rows, m), giu = [...x.rows].reverse(), grafico = useRef();
  useCambio(grafico, m);
  const salva = async (e) => { e.preventDefault(); const a = nuovo.trim(), esito = await scrivi("labs.rename", { name: x.name, unit: x.unit ?? "", to: a }); if (esito !== null) { setNuovo(null); const poi = (await leggi("labs.series"))?.find((y) => y.name.toLowerCase() === a.toLowerCase() && (y.unit ?? "") === (x.unit ?? "")); if (poi) rinominato(poi.key); } };
  return html`<div class="andamento">${x.rows.length > 1 && html`<div class="fila"><${Periodo} /></div>${r.length ? html`<div ref=${grafico}><${GraficoEsame} r=${r} x=${x} alto=${190} /></div>` : html`<p class="sub">${s("Nessun valore in questo periodo.")}</p>`}`}
    <div class="linee">${giu.slice(0, q).map((y) => { const nome = `${x.name}, ${lunga(y.date)}`, file = fileDi(y.document_id); return html`<${Linea} key=${y.id} larga=${170} guida=${html`<span class="sub">${lunga(y.date)}</span>`} titolo=${scrittoIntero(y)} dettaglio=${unisci(y.lab, y.document_title, y.note)} comandi=${html`${file && html`<${Comando} testo="Referto" nome=${nome} fai=${() => apriFile(file)} />`}<${Comando} testo="Modifica" nome=${nome} fai=${() => chiedi({ cosa: "lab", id: y.id })} /><${Comando} testo="Elimina" nome=${nome} pericolo fai=${() => elimina("labs.delete", { id: y.id }, nome)} />`} />`; })}</div><${Ancora} restano=${giu.length - q} fai=${() => setQ(q + 50)} />
    ${nuovo === null ? html`<div class="fila"><${Comando} testo="Aggiungi un valore" nome=${x.name} fai=${() => chiedi({ cosa: "lab", serie: { name: x.name, unit: x.unit ?? "" } })} /><${Comando} testo="Rinomina…" nome=${x.name} fai=${() => setNuovo(x.name)} /></div>` : html`<form class="fila prepara" onSubmit=${salva} onKeyDown=${(e) => { if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); setNuovo(null); } }}><${Testo} valore=${nuovo} cambia=${setNuovo} autofocus aria-label=${s("Nome dell’esame")} /><${Tasto} onClick=${() => setNuovo(null)}>Annulla<//><button type="submit" class="tasto" disabled=${!pieno(nuovo) || nuovo.trim() === x.name}>${s("Rinomina")}</button></form><p class="sub nota-piccola">${s("Se scrivi il nome di un altro esame con la stessa unità, i valori diventano una serie sola. Il nome sul referto resta annotato.")}</p>`}</div>`;
}

// ── Il modulo
/** Un numero che può voler dire due cose: «1.234» in italiano, «1,234» in inglese. */
export function dubbio(v) { const t = String(v).trim(), sep = italiano ? "." : ","; if (!new RegExp(`^[<>≤≥]?=?-?[1-9][0-9]{0,2}[${sep}][0-9]{3}$`).test(t)) return null; return [t.replace(sep, ""), t.replace(sep, italiano ? "," : ".")]; }
const Dubbio = ({ v }) => { const d = dubbio(v); return d && html`<${NotaModulo}>${html`${f("«%@» può voler dire migliaia o decimali. Per vederlo nel grafico scrivi %@ oppure %@.", v.trim(), d[0], d[1])}`}<//>`; };
let conta = 0; const rigaVuota = (x = {}) => ({ k: ++conta, nome: "", valore: "", unita: "", ...x });
export function ModuloEsame({ id, serie: gia, chiudi }) { const l = id ? get("labs.list") : []; if (id && l === undefined) return html`<${Attesa} />`; return html`<${EsamePieno} r=${id ? (l ?? []).find((x) => x.id === id) : null} gia=${gia} chiudi=${chiudi} />`; }
function EsamePieno({ r, gia, chiudi }) {
  const [x, set] = useState({ data: r?.date ?? oggi(), lab: r?.lab ?? "", doc: r?.document_id ?? "", nota: r?.note ?? "" }), y = (q) => set({ ...x, ...q }), [righe, setRighe] = useState(() => [rigaVuota(r ? { nome: r.name, valore: r.value_text ?? "", unita: r.unit ?? "" } : gia ? { nome: gia.name, unita: gia.unit } : {})]), [detto1, setDetto] = useState(""), griglia = useRef();
  const documenti = get("health.documents.list") ?? [], note = get("labs.series") ?? []; useBozza({ x, righe: righe.map(({ k, ...q }) => q) });
  const cambia = (k, q) => setRighe((l) => l.map((z) => (z.k === k ? { ...z, ...q } : z)));
  // L'unità si riempie quando quel nome ne ha una sola.
  const nome = (z, v) => { const noti = note.filter((n) => n.name.toLowerCase() === v.trim().toLowerCase()); cambia(z.k, { nome: v, ...(!pieno(z.unita) && noti.length === 1 && { unita: noti[0].unit ?? "" }) }); };
  const usate = righe.filter((z) => pieno(z.nome) || pieno(z.valore)), pronto = !!x.data && x.data <= oggi() && usate.length > 0 && usate.every((z) => pieno(z.nome) && pieno(z.valore));
  const salva = async () => {
    const comune = { date: x.data, lab: x.lab.trim(), document_id: +x.doc || null }, voce = (z) => ({ name: z.nome.trim(), value_text: z.valore.trim(), unit: z.unita.trim() });
    if (r) { if ((await scrivi("labs.save", { id: r.id, ...voce(righe[0]), ...comune, note: x.nota.trim() })) !== null) chiudi(); return; }
    const e = await scrivi("labs.save_many", { items: usate.map(voce), ...comune }); if (e === null) return; const g = Array.isArray(e.twins) ? e.twins.length : e.twins ?? 0; if (!g) return chiudi();
    setDetto(g === 1 ? s("1 valore era già registrato: non è stato scritto due volte.") : f("%lld valori erano già registrati: non sono stati scritti due volte.", g)); setRighe([rigaVuota()]);
  };
  const nuova = () => { setRighe([...righe, rigaVuota()]); setTimeout(() => [...griglia.current.querySelectorAll(".primo-campo")].at(-1)?.focus(), 30); };
  return html`<${ModuloSalute} titolo=${r ? "Modifica il valore" : "Aggiungi valori"} pronto=${pronto} salva=${salva} chiudi=${chiudi} sinistra=${!r && html`<${Tasto} tipo="collega" onClick=${nuova}>Aggiungi una riga<//>`} sotto=${html`<p class="sub nota-piccola">${s("Scrivi il valore com’è sul referto, anche «<0,5» o «negativo».")}</p>
      <div class="griglia-esami" ref=${griglia}><small>${s("Esame")}</small><small>${s("Valore")}</small><small>${s("Unità")}</small><i />${righe.map((z, i) => html`<input key=${"n" + z.k} autofocus=${i === 0} type="text" class="primo-campo" list="nomi-esami" placeholder=${s("Come sul referto")} aria-label=${s("Esame")} value=${z.nome} onInput=${(e) => nome(z, e.currentTarget.value)} /><input key=${"v" + z.k} type="text" aria-label=${`${s("Valore")}, ${z.nome}`} value=${z.valore} onInput=${(e) => cambia(z.k, { valore: e.currentTarget.value })} /><input key=${"u" + z.k} type="text" aria-label=${`${s("Unità")}, ${z.nome}`} value=${z.unita} onInput=${(e) => cambia(z.k, { unita: e.currentTarget.value })} />${righe.length > 1 ? html`<button key=${"x" + z.k} type="button" class="tasto tondo piccolo" aria-label=${f("Togli la riga, %@", z.nome)} onClick=${() => setRighe(righe.filter((q) => q.k !== z.k))}><${Icona} nome="x" lato=${13} /></button>` : html`<i key=${"x" + z.k} />`}${dubbio(z.valore) && html`<div key=${"d" + z.k} class="intera"><${Dubbio} v=${z.valore} /></div>`}`)}</div>
      <datalist id="nomi-esami">${[...new Set(note.map((n) => n.name))].map((n) => html`<option value=${n} />`)}</datalist>${detto1 && html`<p class="nota-piccola" role="status">${detto1}</p>`}`}>
    ${campo("Data del prelievo", html`<${Data} valore=${x.data} max=${oggi()} cambia=${(v) => y({ data: v })} />`)}${campo("Laboratorio", html`<${Testo} valore=${x.lab} cambia=${(lab) => y({ lab })} segno="Facoltativo" />`)}
    ${campo("Referto", html`<${Menu} valore=${x.doc} cambia=${(doc) => y({ doc })} voci=${[["", s("Nessuno")], ...documenti.map((d) => [d.id, `${d.title} · ${dataAnno(d.date)}`])]} />`)}${r && campo("Nota", html`<${Lungo} valore=${x.nota} cambia=${(nota) => y({ nota })} />`, { blocco: true })}<//>`;
}

// ── Esportazione
export function EsportaEsami({ chiudi }) {
  const l = serieEsami().sort((a, b) => a.name.localeCompare(b.name)), [x, set] = useState({ tutto: true, da: spostaMesi(oggi(), -12), a: oggi(), nome: "", originali: false }), y = (q) => set({ ...x, ...q }), [no, setNo] = useState([]), [errore, setErrore] = useState(""), [fa, setFa] = useState(false);
  const nel = (r) => x.tutto || (r.date >= x.da && r.date <= x.a), voci = l.map((q) => ({ ...q, rows: q.rows.filter(nel) })).filter((q) => q.rows.length), scelte = voci.filter((q) => !no.includes(q.key)), pronto = scelte.length > 0 && !fa && (x.tutto || (x.da && x.a && x.da <= x.a));
  const salva = async (tipo) => { setFa(true); setErrore(""); try { const e = await esporta(tipo, scelte, { ...x, periodo: x.tutto ? null : [x.da, x.a] }); if (e === true) chiudi(); else if (e) setErrore(e); } finally { setFa(false); } };
  return html`<section class="modulo-salute esporta-esami area-health"><h2 class="grande">${s("Esporta gli esami")}</h2><div class="campi"><${Colonne} minimo=${380} gap=${10} tra=${32}><div key="periodo" class="campo"><span>${s("Periodo")}</span><div><${Segmenti} voci=${[["1", "Tutto"], ["0", "Un periodo"]]} scelta=${x.tutto ? "1" : "0"} cambia=${(v) => y({ tutto: v === "1" })} nome="Periodo" /></div></div>
      ${!x.tutto && html`${campo("Dal", html`<${Data} valore=${x.da} max=${x.a} cambia=${(da) => y({ da })} />`)}${campo("Al", html`<${Data} valore=${x.a} min=${x.da} max=${oggi()} cambia=${(a) => y({ a })} />`)}`}${campo("Nome sul documento", html`<${Testo} valore=${x.nome} cambia=${(nome) => y({ nome })} segno="Facoltativo" />`)}<${Interruttore} key="originali" titolo="Referti originali in coda" acceso=${x.originali} cambia=${(originali) => y({ originali })} /><//></div>
    <div class="fila tra"><b>${s("Quali esami")}</b><span class="fila"><${Tasto} tipo="collega" onClick=${() => setNo([])}>Tutti<//><${Tasto} tipo="collega" onClick=${() => setNo(voci.map((q) => q.key))}>Nessuno<//></span></div>
    ${voci.length ? html`<div class="spunte-esami">${voci.map((q) => html`<label class="spunta" key=${q.key}><input type="checkbox" checked=${!no.includes(q.key)} onChange=${() => setNo(no.includes(q.key) ? no.filter((k) => k !== q.key) : [...no, q.key])} /><span>${q.name} (${q.rows.length})</span></label>`)}</div>` : html`<p class="sub">${s("Nessun valore in questo periodo.")}</p>`}
    <p class="sub nota-piccola">${s("Il documento riporta i valori come li hai scritti, senza interpretarli. Lo salvi tu e lo dai a chi vuoi.")}</p>${errore && html`<p class="errore-campo" role="alert">${s(errore)}</p>`}
    <${Comandi}><${Tasto} onClick=${chiudi}>Annulla<//><${Tasto} disabled=${!pronto} onClick=${() => salva("csv")}>Salva CSV…<//><${Tasto} tipo="primario" disabled=${!pronto} onClick=${() => salva("pdf")}>Salva PDF…<//><//></section>`;
}
