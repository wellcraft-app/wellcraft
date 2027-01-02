// Scegliere alimenti e quantità (mac/App/MacFoodPicker.swift): più di uno, anche con ricerche diverse, poi un solo «Aggiungi».
// La stessa scelta serve ai pasti, alle ricette e ai pasti salvati; nel piano se ne sostituisce uno solo (`uno`).
//   <${SceltaAlimenti} verso="Pranzo" giorno=${data} aggiungi=${async (scelti) => vero se è andata} />     scelti: [{ id, name, grammi }]
import { html, useEffect, useLayoutEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, leggi } from "../nucleo.js";
import { s, f, locale } from "../lingua.js";
import { Icona, Tasto, Menu, useDomandaQui, useEsci } from "../componenti.js";
import { aNumero } from "../formati.js";
import { Presenza } from "../movimento.js";
import { num, proprio } from "./nutrizione-comune.js";
import { Online, PulsanteOnline, useOnline } from "./nutrizione-online.js";
import { NuovoAlimento } from "./nutrizione-alimenti.js";

const scrivo = (v) => new Intl.NumberFormat(locale, { minimumFractionDigits: 0, maximumFractionDigits: 2, useGrouping: false }).format(v);
const valore = (p) => aNumero(p.testo);
/** `g`: i grammi veri, finché non si tocca il numero. Cambiando unità il numero scritto è arrotondato (0,33 porzioni), i grammi no. */
const grammi = (p) => p.g ?? Math.round((valore(p) ?? 0) * p.per * 100) / 100;
const pronto = (p) => grammi(p) > 0 && grammi(p) <= 10000;
const detto = (p) => (p.unita === "g" ? `${num(grammi(p))} g` : `${scrivo(valore(p) ?? 0)} ${s(p.unita)} · ${num(grammi(p))} g`);
/** Un alimento proprio e uno del catalogo possono avere lo stesso numero. */
const posto = (a) => `${a.id ?? 0}|${a.catalog_id ?? 0}`;
export const nonAggiunti = (n) => (n === 1 ? s("Non hai ancora aggiunto 1 alimento") : f("Non hai ancora aggiunto %lld alimenti", n));
/** «Annulla» in cima a un riquadro aperto: se c'è qualcosa di non salvato lo chiede, come Esc. */
export function Lascia() { return html`<${Tasto} onClick=${useEsci()}>Annulla<//>`; }

export function SceltaAlimenti({ verso = "", giorno, uno, aggiungi }) {
  const [cerca, setCerca] = useState(""), [scelti, setScelti] = useState([]), [attivo, setAttivo] = useState(null), [su, setSu] = useState(0), [nellaRicerca, setNellaRicerca] = useState(true);
  const campo = useRef(), elenco = useRef(), prima = useRef([]), occupato = useRef(false), testo = cerca.trim();
  const lette = get("nutrition.foods.list", { q: testo, scope: testo === "" ? "recent" : "all" });
  if (lette) prima.current = lette;   // finché arriva la ricerca nuova resta quella di prima: niente lampeggi
  const [preso, setPreso] = useState(null), [bozza, setBozza] = useState(null);   // un prodotto trovato in rete, e uno a cui mancano dei valori
  const tutti = preso && testo === preso.name.trim() && !prima.current.some((a) => a.id === preso.id) ? [preso, ...prima.current] : prima.current, visti = tutti.slice(0, 60), tuttiPronti = scelti.length > 0 && scelti.every(pronto);
  const chiede = useDomandaQui(scelti.length > 0, uno ? s("Non hai ancora sostituito l'alimento") : nonAggiunti(scelti.length));
  useEffect(() => { if (!bozza) campo.current.focus({ preventScroll: true }); }, [!!bozza]);
  useLayoutEffect(() => { const e = elenco.current, r = e?.children[su]; if (!r || !nellaRicerca) return; if (r.offsetTop < e.scrollTop) e.scrollTop = r.offsetTop - 4; else if (r.offsetTop + r.offsetHeight > e.scrollTop + e.clientHeight) e.scrollTop = r.offsetTop + r.offsetHeight + 4 - e.clientHeight; }, [su]);

  const cambia = (id, fai) => setScelti((l) => l.map((x) => (x.id === id ? { ...x, ...fai(x) } : x)));
  const torna = () => { setAttivo(null); campo.current?.focus({ preventScroll: true }); campo.current?.select(); };
  const togli = (id) => { setScelti((l) => l.filter((x) => x.id !== id)); torna(); };
  const alCampo = (id) => setTimeout(() => { const c = elenco.current?.querySelector(`[data-quanto="${id}"]`); c?.focus({ preventScroll: true }); c?.select(); }, 60);
  /** Un clic sceglie, un altro toglie. Con Invio dalla ricerca (`tieni`) un alimento già scelto riapre la sua quantità. */
  const scegli = async (riga, tieni) => {
    if (Number.isInteger(riga.id) && scelti.some((x) => x.id === riga.id)) { if (tieni) { setAttivo(riga.id); alCampo(riga.id); } else togli(riga.id); return; }
    if (occupato.current) return; occupato.current = true;
    const a = await proprio(riga); occupato.current = false; if (!a) return;
    const via = a.last_g > 0 ? a.last_g : a.default_g ?? (a.portion_g > 0 ? a.portion_g : 100), nuovo = { id: a.id, name: a.name, testo: scrivo(via), unita: "g", per: 1 };
    setScelti((l) => (uno ? [nuovo] : [...l.filter((x) => x.id !== a.id), nuovo])); setAttivo(a.id); alCampo(a.id);
  };
  const trovato = (a) => { setPreso(a); setCerca(a.name); setSu(0); setNellaRicerca(false); scegli(a, true); }, online = useOnline(testo, trovato, setBozza);
  const manda = async () => { if (!tuttiPronti || occupato.current) return; occupato.current = true; const fatto = await aggiungi(scelti.map((x) => ({ id: x.id, name: x.name, grammi: grammi(x) }))); occupato.current = false; if (fatto) { setScelti([]); setAttivo(null); } };
  /** Invio nella quantità: si torna a cercare, con il testo di prima già selezionato. */
  const avanti = () => { const p = scelti.find((x) => x.id === (attivo ?? scelti.at(-1)?.id)); if (!p || (attivo !== null && !pronto(p))) return; if (uno) manda(); else torna(); };

  const quantita = (id, nome, nellElenco) => {
    const unita = get("nutrition.foods.units", { id }) ?? [], p = scelti.find((x) => x.id === id);
    return html`<span class="quantita"><input type="text" inputmode="decimal" class="destra" data-quanto=${nellElenco ? id : null} aria-label=${f("Quantità, %@", nome)} aria-invalid=${p.testo.trim() !== "" && !pronto(p) ? "true" : null} value=${p.testo} onInput=${(e) => { const v = e.currentTarget.value.replace(/[^\d.,]/g, "").slice(0, 8); e.currentTarget.value = v; cambia(id, () => ({ testo: v, g: null })); }} onKeyDown=${(e) => { if (e.key === "Enter" && !e.ctrlKey && !e.metaKey) { e.preventDefault(); avanti(); } }} />
      ${unita.length > 1 ? html`<${Menu} aria-label=${f("Unità, %@", nome)} valore=${p.unita} voci=${unita.map((u) => [u.unit, u.label])} cambia=${(v) => { const u = unita.find((x) => x.unit === v); if (u) cambia(id, (x) => { const per = u.grams ?? 1, g = grammi(x); return { unita: v, per, g, testo: scrivo(Math.round((g / per) * 100) / 100) }; }); }} />${p.unita !== "g" && html`<small>${num(grammi(p))} g</small>`}` : html`<small>g</small>`}</span>`;
  };
  const riga = (a, i) => {
    const p = Number.isInteger(a.id) ? scelti.find((x) => x.id === a.id) : null, aperta = p && attivo === a.id, nome = s(a.name), valori = p ? detto(p) : f("%@ kcal per 100 g", num(a.kcal));
    return html`<li key=${posto(a)} class=${p ? "scelto" : i === su && nellaRicerca ? "su" : ""}><button type="button" title=${nome} aria-label=${`${nome}, ${valori}`} aria-pressed=${!!p} onClick=${() => scegli(a, false)}><${Icona} nome="tick" lato=${15} /><span><b>${nome}</b>${a.brand && html`<small>${a.brand}</small>`}</span>${!aperta && html`<small class="valori-riga">${valori}</small>`}</button>${aperta && quantita(a.id, nome, true)}</li>`;
  };
  const somma = tuttiPronti && giorno ? get("nutrition.diary.preview", { date: giorno, items: scelti.map((x) => ({ food_id: x.id, grams: grammi(x) })) })?.added : null;
  const alto = (scelti.length === 0 || uno ? 280 : 210) + "px", comando = uno ? s("Sostituisci") : !verso ? (scelti.length < 2 ? s("Aggiungi 1 alimento") : f("Aggiungi %lld alimenti", scelti.length)) : !scelti.length ? s("Aggiungi") : scelti.length === 1 ? f("Aggiungi 1 alimento a %@", verso) : f("Aggiungi %lld alimenti a %@", scelti.length, verso);
  const tasti = (e) => {
    if (online.su) return;
    if (e.key === "ArrowDown") { e.preventDefault(); setSu(Math.min(su + 1, Math.max(0, visti.length - 1))); } else if (e.key === "ArrowUp") { e.preventDefault(); setSu(Math.max(su - 1, 0)); }
    else if (e.key === "Enter" && !e.ctrlKey && !e.metaKey) { e.preventDefault(); if (visti[su] && (testo !== "" || su > 0 || !scelti.length)) scegli(visti[su], true); }
  };
  if (bozza) return html`<div class="scelta-alimenti area-nutrition"><${NuovoAlimento} bozza=${bozza} fatto=${async (id) => { const a = id && (await leggi("nutrition.foods.get", { id })); setBozza(null); if (a) trovato(a); }} /></div>`;
  return html`<div class="scelta-alimenti area-nutrition" onKeyDown=${(e) => { if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) { e.preventDefault(); manda(); } }}>
    <input ref=${campo} type="text" autofocus placeholder=${s("Cerca un alimento")} aria-label=${s("Cerca un alimento")} value=${cerca} onInput=${(e) => { setCerca(e.currentTarget.value); setSu(0); setAttivo(null); if (elenco.current) elenco.current.scrollTop = 0; }} onFocus=${() => setNellaRicerca(true)} onBlur=${() => setNellaRicerca(false)} onKeyDown=${tasti} />
    <small role="status">${testo === "" ? s("Alimenti usati di recente: scrivi per cercare.") : tutti.length === 1 ? s("1 risultato") : f("%lld risultati", tutti.length)}</small>
    ${online.su ? html`<div class="trovati" style=${{ height: alto }}><${Online} o=${online} /></div>` : html`<ul class="trovati" ref=${elenco} style=${{ height: alto }}>${visti.map(riga)}</ul>`}<${PulsanteOnline} o=${online} />
    <${Presenza} su=${!uno && scelti.length > 0} tipo="opacita" ritmo="content">${scelti.length > 0 && html`<div class="nut-scelti"><b role="heading" aria-level="3">${scelti.length === 1 ? s("1 alimento scelto") : f("%lld alimenti scelti", scelti.length)}</b><ul style=${{ height: Math.min(scelti.length, 4) * 40 + "px" }}>${scelti.map((p) => html`<li key=${p.id}><span title=${s(p.name)}>${s(p.name)}</span>${attivo === p.id ? html`<em>${detto(p)}</em>` : quantita(p.id, s(p.name), false)}<${Tasto} tipo="tondo" etichetta=${f("Togli %@", s(p.name))} title=${s("Togli")} onClick=${() => togli(p.id)}><${Icona} nome="x" lato=${15} /><//></li>`)}</ul></div>`}<//>
    <div class=${"piede-scelta" + (chiede ? " chiede-qui" : "")}><div>${somma ? html`<b class="nut-testa">${num(somma.kcal)} kcal</b><small>${f("Proteine %@ g · Carboidrati %@ g · Grassi %@ g", num(somma.protein), num(somma.carbs), num(somma.fat))}</small>` : scelti.length > 0 && !tuttiPronti && html`<small class="scuro">${s("Scrivi una quantità maggiore di zero.")}</small>`}</div><p><${Tasto} tipo="primario" disabled=${!tuttiPronti} onClick=${manda}>${html`${comando}`}<//></p>${chiede}</div></div>`;
}
