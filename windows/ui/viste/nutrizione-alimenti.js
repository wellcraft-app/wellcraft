// Alimenti (mac/App/MacNutritionMore.swift): a sinistra la tabella, a destra i valori dell'alimento scelto o il modulo di uno nuovo.
import { html, useEffect, useState } from "../terze/preact-htm.js";
import { get, scrivi } from "../nucleo.js";
import { s, f } from "../lingua.js";
import { quanti, fuori } from "../formati.js";
import { Scheda, Tasto, Segmenti, Menu, Modulo, Campo, Testo, Apribile, useBozza, usePausa } from "../componenti.js";
import { TastoTestata, MenuTestata, CercaTestata } from "../bacheca.js";
import { elimina } from "../annulla.js";
import { PASTI_MENU, giornoNut, aggiungiAl, aiPasti, vociAltro, num, proprio } from "./nutrizione-comune.js";
import { PaginaAlta, TabellaPiena, Niente, Cifra, cifra, vale, conInvio, useUltimo } from "./nutrizione-pagine.js";
import { FONTE, Online, PulsanteOnline, useOnline } from "./nutrizione-online.js";

const AMBITI = [["all", "Tutti"], ["recent", "Recenti"], ["favorite", "Preferiti"], ["mine", "Miei"]];
const nomeDi = (a) => (a.custom ? a.name : s(a.name)) ?? "";
const COLONNE = [
  { id: "name", titolo: "Alimento", peso: 260, vale: nomeDi, testo: (a) => (a.favorite ? "★ " : "") + nomeDi(a) }, { id: "brand", titolo: "Marca", peso: 110, seLargo: true, vale: (a) => a.brand ?? "", testo: (a) => a.brand ?? "" },
  { id: "kcal", titolo: "kcal", peso: 60, vale: (a) => a.kcal ?? 0, testo: (a) => num(a.kcal ?? 0) }, ...[["protein", "Prot."], ["carbs", "Carb."], ["fat", "Grassi"]].map(([k, t]) => ({ id: k, titolo: t, peso: 60, vale: (a) => a[k] ?? 0, testo: (a) => num(a[k] ?? 0, 1) })),
];

export function Alimenti() {
  const [ambito, setAmbito] = useState("all"), [q, setQ] = useState(""), [scelto, setScelto] = useState(null), [ordine, setOrdine] = useState(["name", true]), [crea, setCrea] = useState(false), cerca = usePausa(q, 120);
  const lista = useUltimo(get("nutrition.foods.list", { q: cerca, scope: ambito })), tutti = lista ?? [], righe = tutti.slice(0, 500), voce = tutti.find((a) => String(a.id) === scelto);
  const online = useOnline(q.trim(), (a) => { setQ(""); setCrea(false); setScelto(String(a.id)); }, setCrea);
  const coda = html`<${CercaTestata} valore=${q} cambia=${setQ} segno="Cerca un alimento" /><${TastoTestata} icona="plus" lato=${20} title=${s("Crea un alimento tuo")} onClick=${() => setCrea(true)}>Nuovo alimento<//><${MenuTestata} testo="Altro" voci=${vociAltro()} />`;
  return html`<${PaginaAlta} vista="nutFoods" classe="due parti-alimenti" coda=${coda}>
    <div class="colonna-alta"><div class="barra-elenco"><${Segmenti} nome="Alimenti" voci=${AMBITI} scelta=${ambito} cambia=${setAmbito} /><span class="spazio" /><small role="status">${lista && (tutti.length > 500 ? f("Primi 500 di %lld · per 100 g", tutti.length) : quanti(tutti.length, "1 alimento · per 100 g", "%lld alimenti · per 100 g"))}</small></div>
      ${online.su ? html`<div class="online-pagina"><${Online} o=${online} /></div>` : html`<${TabellaPiena} nome="Alimenti" righe=${righe} colonne=${COLONNE} chiave=${(a) => String(a.id)} scelta=${scelto} scegli=${setScelto} ordine=${ordine} setOrdine=${setOrdine} vuoto=${lista && html`<${Niente} icona="food" titolo="Nessun alimento" testo="Cambia la ricerca o l'elenco." />`} />`}<${PulsanteOnline} o=${online} /></div>
    <aside class="lato-alto"><${Apribile} invece aperto=${crea || null} titolo="Nuovo alimento" chiudi=${() => setCrea(false)} pannello=${() => html`<${NuovoAlimento} bozza=${crea === true ? null : crea} fatto=${(id) => { setCrea(false); if (id) setScelto(String(id)); }} />`}>
      ${scelto !== null ? html`<${SchedaAlimento} key=${scelto} id=${scelto} voce=${voce} via=${() => setScelto(null)} />` : html`<${Niente} icona="food" titolo="Scegli un alimento" testo="Valori per 100 g, porzione e aggiunta ai pasti compaiono qui." />`}<//></aside><//>`;
}
function SchedaAlimento({ id, voce, via }) {
  // Una voce del catalogo diventa un alimento proprio solo quando si usa: fino ad allora si legge dalla riga dell'elenco.
  const mio = /^\d+$/.test(id), letto = get("nutrition.foods.get", { id: mio ? +id : 0 }), a = useUltimo(mio ? letto : voce) ?? {}, [pasto, setPasto] = useState("Pranzo"), [grammi, setGrammi] = useState(null), g = grammi ?? cifra(a.portion_g ?? 100);
  const idSuo = async () => (mio ? +id : (await proprio(voce))?.id), riga = (nome, valore) => html`<div class="valore"><span>${s(nome)}</span><b>${valore}</b></div>`, gr = (v, cifre = 1) => (v == null ? "—" : `${num(v, cifre)} g`), q = vale(g);
  const aggiungi = async () => { const x = q > 0 && (await idSuo()); if (x) await scrivi("nutrition.diary.add", { date: giornoNut(), meal: pasto, items: [{ food_id: x, grams: q }] }); };
  if (!a.name) return null;
  return html`<div class="pila-lato"><header><h2 class="grande">${nomeDi(a)}</h2><small>${[a.brand, a.source && s(a.source)].filter(Boolean).join(" · ")}</small></header>
    <${Scheda} titolo="Per 100 g" icona="scale" area="nutrition">${riga("Energia", `${num(a.kcal ?? 0)} kcal`)}${[["Proteine", "protein"], ["Carboidrati", "carbs"], ["Grassi", "fat"], ["Fibre", "fiber"], ["Zuccheri", "sugar"], ["Grassi saturi", "saturated"], ["Sale", "salt"]].map(([t, k]) => riga(t, gr(a[k], k === "salt" ? 2 : 1)))}
      ${a.portion_g != null && html`<hr />${riga("Porzione", `${num(a.portion_g)} g${a.portion_name ? ` (${s(a.portion_name)})` : ""}`)}`}<//>
    <${Scheda} titolo=${aiPasti()} icona="piu-tondo" area="nutrition"><div class="fila"><span>${s("Pasto")}</span><${Menu} aria-label=${s("Pasto")} valore=${pasto} cambia=${setPasto} voci=${PASTI_MENU} /></div>
      <div class="fila" onKeyDown=${conInvio(aggiungi)}><${Cifra} nome="Quantità" c=${g} cambia=${setGrammi} /><span class="sub">g</span><span class="spazio" /><${Tasto} disabled=${!(q > 0)} onClick=${aggiungi}>${aggiungiAl()}<//></div><//>
    <div class="fila"><${Tasto} onClick=${async () => { const x = await idSuo(); if (x) await scrivi("nutrition.foods.favorite", { id: x, favorite: !a.favorite }); }}>${a.favorite ? "Togli dai preferiti" : "Aggiungi ai preferiti"}<//>${!!a.custom && html`<${Tasto} pericolo onClick=${async () => { if (await elimina("nutrition.foods.delete", { id: +id }, a.name)) via(); }}>Elimina<//>`}</div></div>`;
}
/** I limiti del nucleo, per 100 g. */
const tetto = (k) => (k === "kcal" ? 900 : 1000);
/** `bozza`: un prodotto di Open Food Facts a cui mancano dei valori, o il solo codice a barre. Un valore che manca resta vuoto, non zero. */
export function NuovoAlimento({ fatto, bozza }) {
  const [nome, setNome] = useState(bozza?.name ?? ""), [marca, setMarca] = useState(bozza?.brand ?? ""), da = (k) => (bozza && bozza[k] == null ? { ...cifra(0), testo: "" } : cifra(bozza?.[k] ?? 0)), [x, setX] = useState(() => ({ kcal: da("kcal"), protein: da("protein"), carbs: da("carbs"), fat: da("fat"), portion_g: cifra(0) }));
  useBozza([nome, marca, ...Object.values(x).map((c) => c.testo)]);
  const v = Object.fromEntries(Object.entries(x).map(([k, c]) => [k, vale(c)])), puo = nome.trim() && Object.entries(v).every(([k, y]) => y !== null && y >= 0 && y <= tetto(k)) && (!bozza || Object.values(x).every((c) => c.testo.trim() !== ""));
  const salva = async () => { if (!puo) return; const a = { name: nome, kcal: v.kcal, protein: v.protein, carbs: v.carbs, fat: v.fat }; if (marca) a.brand = marca; if (v.portion_g > 0) a.portion_g = v.portion_g; for (const k of ["barcode", "fiber", "sugar", "saturated", "salt"]) if (bozza?.[k] != null) a[k] = bozza[k]; const r = await scrivi("nutrition.foods.save", a); if (r) fatto(r.id); };
  return html`<div class="modulo-lato" onKeyDown=${conInvio(salva)}><h2 class="grande">${s(bozza?.name ? "Completa i valori" : "Nuovo alimento")}</h2>${bozza?.name && html`<p class="sub">${s("Trovato su Open Food Facts, ma mancano dei valori. Completali dall’etichetta prima di salvare.")}</p><p class="sub">${s(FONTE)}</p>`}${bozza?.barcode && html`<p class="sub">${s("Codice a barre")} ${bozza.barcode}</p>`}<${Modulo}><${Campo} titolo="Nome"><${Testo} valore=${nome} cambia=${setNome} /><//><${Campo} titolo="Marca"><${Testo} valore=${marca} cambia=${setMarca} /><//>
    ${[["kcal per 100 g", "kcal"], ["Proteine (g)", "protein"], ["Carboidrati (g)", "carbs"], ["Grassi (g)", "fat"], ["Porzione (g)", "portion_g"]].map(([t, k]) => html`<${Campo} key=${k} titolo=${t}><input type="text" inputmode="decimal" aria-invalid=${fuori(x[k].testo, tetto(k))} value=${x[k].testo} onFocus=${(e) => e.currentTarget.select()} onInput=${(e) => setX({ ...x, [k]: { ...x[k], testo: e.currentTarget.value } })} /><//>`)}<//>
    <footer class="comandi senza-margine"><span class="spazio" /><${Tasto} onClick=${() => fatto(null)}>Annulla<//><${Tasto} tipo="primario" disabled=${!puo} onClick=${salva}>Salva<//></footer></div>`;
}
