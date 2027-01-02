// Ricette e pasti salvati in modifica (mac/App/MacSavedEdit.swift): elenco a sinistra, editor a destra. I valori per porzione li calcola il nucleo.
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, calcola, scrivi, revisione } from "../nucleo.js";
import { s, f } from "../lingua.js";
import { quanti } from "../formati.js";
import { Scheda, Tasto, Icona, Segmenti, Menu, Testo, Apribile } from "../componenti.js";
import { TastoTestata, MenuTestata } from "../bacheca.js";
import { apertura, useProtetta } from "../apertura.js";
import { elimina } from "../annulla.js";
import { PASTI_MENU, giornoNut, aggiungiAl, aiPasti, vociAltro, num } from "./nutrizione-comune.js";
import { SceltaAlimenti, Lascia } from "./nutrizione-scelta.js";
import { PaginaAlta, Elenco, Niente, Cifra, cifra, vale, conInvio, useUltimo } from "./nutrizione-pagine.js";

export function Ricette() {
  const [che, setChe] = useState("recipes"), [scelta, setScelta] = useState(undefined), [crea, setCrea] = useState(false), ricette = get("nutrition.recipes.list"), pasti = get("nutrition.meals.list"), mie = che === "recipes", lista = (mie ? ricette : pasti) ?? [];
  // Finché non si sceglie, vale la prima: appena l'elenco arriva.
  useEffect(() => { if (scelta === undefined && ricette) setScelta(ricette[0]?.id ?? null); }, [ricette]);
  const cambia = (k) => apertura.lascia(() => { setChe(k); setCrea(false); setScelta(((k === "recipes" ? ricette : pasti) ?? [])[0]?.id ?? null); }), finito = (id) => { setCrea(false); setScelta(id ?? null); }, quale = crea ? 0 : scelta;
  const coda = html`<${TastoTestata} icona="plus" lato=${20} title=${s("Ne crea uno nuovo")} onClick=${() => !crea && apertura.lascia(() => { setCrea(true); setScelta(null); })}>${mie ? "Nuova ricetta" : "Nuovo pasto"}<//><${MenuTestata} testo="Altro" voci=${vociAltro()} />`;
  return html`<${PaginaAlta} vista="nutSaved" classe="due parti-ricette" coda=${coda}>
    <div class="colonna-alta"><div class="barra-elenco al-centro"><${Segmenti} nome="Ricette e pasti salvati" voci=${[["recipes", "Ricette"], ["meals", "Pasti salvati"]]} scelta=${che} cambia=${cambia} /></div>
      <${Elenco} nome=${mie ? "Ricette" : "Pasti salvati"} righe=${lista} scelta=${crea ? null : scelta} scegli=${(k) => { if (crea || k !== scelta) apertura.lascia(() => { setScelta(k); setCrea(false); }); }} disegna=${(r) => html`<span><b>${s(r.name)}</b><small>${mie ? ((r.servings ?? 1) === 1 ? f("%@ kcal a porzione · 1 porz.", num(r.per_serving?.kcal ?? 0)) : f("%@ kcal a porzione · %@ porz.", num(r.per_serving?.kcal ?? 0), num(r.servings, 1))) : f("%lld alimenti · %@ kcal", r.names?.length ?? 0, num(r.kcal ?? 0))}</small></span>`}
        vuoto=${(mie ? ricette : pasti) && html`<${Niente} icona="pot" titolo=${mie ? "Nessuna ricetta" : "Nessun pasto salvato"} testo="Con «Nuovo» ne crei uno." />`} /></div>
    <aside class="lato-alto">${quale != null ? html`<${Editor} key=${che + quale} ricetta=${mie} id=${crea ? null : scelta} fatto=${finito} />` : scelta === null && html`<${Niente} icona="pot" titolo="Scegli un elemento" testo="Ingredienti, grammi e valori per porzione compaiono qui, in modifica." />`}</aside><//>`;
}
let conta = 0;
const ingrediente = (x) => ({ k: ++conta, food_id: x.food_id ?? 0, name: x.name, g: cifra(x.grams ?? 0) });
/** Grammi, togli, aggiungi con la ricerca degli alimenti. */
function Ingredienti({ voci, cambia }) {
  const [apre, setApre] = useState(false), chiudi = () => setApre(false);
  return html`<div class="ingredienti">${voci.map((v) => html`<div key=${v.k} class="ingrediente"><span>${s(v.name)}</span><${Cifra} nome=${f("Grammi, %@", s(v.name))} largo=${70} c=${v.g} cambia=${(g) => cambia(voci.map((x) => (x.k === v.k ? { ...x, g } : x)))} /><small>g</small><${Tasto} tipo="tondo" aria-label=${f("Togli %@", s(v.name))} title=${s("Toglie l'ingrediente")} onClick=${() => cambia(voci.filter((x) => x.k !== v.k))}><${Icona} nome="meno-tondo" lato=${19} /><//></div>`)}
    ${!voci.length && html`<p class="sub">${s("Nessun alimento.")}</p>`}
    <${Apribile} sotto aperto=${apre || null} titolo="Aggiungi alimento" chiudi=${chiudi} pannello=${() => html`<div class="aggiungi-ingrediente"><${SceltaAlimenti} aggiungi=${async (scelti) => { cambia([...voci, ...scelti.map((x) => ingrediente({ food_id: x.id, name: x.name, grams: x.grammi }))]); chiudi(); return true; }} /><p class="destra-riga"><${Lascia} chiudi=${chiudi} /></p></div>`}><${Tasto} onClick=${() => setApre(!apre)} aria-expanded=${apre}><${Icona} nome="plus" lato=${19} />${s("Aggiungi alimento")}<//><//></div>`;
}
/** Ciò che si modifica qui, come sta nell'archivio: se cambia, è stata un'altra finestra, un altro dispositivo o l'IA. */
const salvata = (r) => JSON.stringify([r.name, r.servings ?? 1, (r.items ?? []).map((x) => [x.food_id, x.grams])]);
function Editor({ ricetta, id, fatto }) {
  const [nome, setNome] = useState(""), [porzioni, setPorzioni] = useState(cifra(1)), [voci, setVoci] = useState([]), [pronto, setPronto] = useState(id === null), [pasto, setPasto] = useState("Pranzo"), [detto, setDetto] = useState(null), comando = ricetta ? "nutrition.recipes." : "nutrition.meals.";
  const [errore, setErrore] = useState(null), [altrove, setAltrove] = useState(null), [giro, setGiro] = useState(0), letta = useRef(null), tolta = useRef(false), toccata = useRef(false), salvato = useRef(null), occupato = useRef(false);
  // Si rilegge a ogni cambiamento dell'archivio: senza modifiche si aggiorna, con modifiche non salvate lo si dice.
  useEffect(() => {
    if (id === null || occupato.current) return; let via = false;
    calcola(comando + "get", { id }).then((r) => {
      if (via || occupato.current) return;
      if (!r.ok) {
        if (r.error.code !== "not_found") { if (letta.current === null) setErrore(r.error.message); return; }
        if (!toccata.current) return fatto(null);
        tolta.current = true; return setAltrove("Questa voce è stata eliminata altrove. Se salvi, torna come nuova.");
      }
      const ora = salvata(r.data), prima = letta.current; setErrore(null); if (tolta.current) { tolta.current = false; setAltrove(null); } if (ora === prima) return; letta.current = ora;
      if (prima !== null && toccata.current) return setAltrove("Questa voce è cambiata altrove. Se salvi, vale la tua versione.");
      salvato.current = null; setNome(r.data.name ?? ""); setPorzioni(cifra(r.data.servings ?? 1)); setVoci((r.data.items ?? []).map(ingrediente)); setAltrove(null); setPronto(true);
    });
    return () => { via = true; };
  }, [revisione, giro]);
  const q = vale(porzioni), items = voci.map((v) => ({ food_id: v.food_id, grams: vale(v.g) })), giusti = items.every((x) => x.grams !== null), stima = get(ricetta && items.length && q > 0 && giusti ? "nutrition.recipes.preview" : "nutrition.recipes.list", ricetta && items.length && q > 0 && giusti ? { servings: q, items } : {});
  const ultima = useUltimo(Array.isArray(stima) ? undefined : stima), p = items.length && q > 0 ? ultima?.per_serving : null, puo = nome.trim() && items.length > 0 && giusti && (!ricetta || q !== null);
  // Che cosa è salvato: si confronta ciò che si vede, non il numero interno delle righe.
  const adesso = JSON.stringify([nome, ricetta ? q ?? porzioni.testo : 1, voci.map((v) => [v.food_id, vale(v.g) ?? v.g.testo])]);
  if (pronto && salvato.current === null) salvato.current = adesso;
  const diverso = (toccata.current = pronto && adesso !== salvato.current), chiede = useProtetta(diverso);
  const salva = async () => { if (!puo || occupato.current) return; occupato.current = true; try { const a = { name: nome, items, ...(ricetta ? { servings: q } : {}), ...(id !== null && !tolta.current ? { id } : {}) }, r = await scrivi(comando + "save", a); if (r) { salvato.current = adesso; const ora = id !== null && !tolta.current ? await calcola(comando + "get", { id }) : null; if (ora?.ok) letta.current = salvata(ora.data); setDetto(null); setAltrove(null); fatto(r.id ?? id); } } finally { occupato.current = false; } };
  const invio = (e) => { if (!e.target.closest(".scelta-alimenti")) conInvio(salva)(e); };
  if (!pronto) return errore && html`<div class="pila-lato larga-lato"><div class="esito-lettura" role="alert"><${Icona} nome="alert" lato=${20} /><div><p>${errore}</p><${Tasto} onClick=${() => { setErrore(null); setGiro(giro + 1); }}>Riprova<//></div></div></div>`;
  return html`<div class="pila-lato larga-lato" onKeyDown=${invio}>${chiede}${altrove && html`<small role="status">${s(altrove)}</small>`}<${Scheda} titolo=${ricetta ? (id === null ? "Nuova ricetta" : "Ricetta (cucina)") : id === null ? "Nuovo pasto" : "Pasto salvato"} icona=${ricetta ? "ricetta" : "pot"} area="nutrition">
      <div class="fila"><${Testo} segno=${ricetta ? "Nome della ricetta" : "Nome del pasto"} aria-label=${s(ricetta ? "Nome della ricetta" : "Nome del pasto")} valore=${nome} cambia=${setNome} />${ricetta && html`<small>${s("Porzioni")}</small><${Cifra} nome="Porzioni" largo=${60} c=${porzioni} cambia=${setPorzioni} />`}</div><${Ingredienti} voci=${voci} cambia=${setVoci} /><//>
    ${ricetta && html`<${Scheda} titolo="Per porzione" icona="target" area="nutrition">${p ? html`<b class="grande">${num(p.kcal ?? 0)} kcal</b><small>${f("Proteine %@ g · Carboidrati %@ g · Grassi %@ g · %@ g a porzione", num(p.protein ?? 0, 1), num(p.carbs ?? 0, 1), num(p.fat ?? 0, 1), num(p.grams ?? 0))}</small>` : html`<p class="sub">${s("Aggiungi un ingrediente per vedere i valori.")}</p>`}<//>`}
    ${!ricetta && id !== null && html`<${Scheda} titolo=${aiPasti()} icona="piu-tondo" area="nutrition"><div class="fila"><${Menu} aria-label=${s("Pasto")} valore=${pasto} cambia=${setPasto} voci=${PASTI_MENU} /><${Tasto} disabled=${diverso} onClick=${async () => { const r = await scrivi("nutrition.meals.add_to_diary", { id, date: giornoNut(), meal: pasto }); if (r) setDetto(f("Aggiunti %lld alimenti a %@.", r.count ?? 0, s(pasto))); }}>${aggiungiAl()}<//></div>${diverso ? html`<small role="status">${s("Salva le modifiche, poi aggiungi: al diario va il pasto salvato.")}</small>` : detto && html`<small role="status">${detto}</small>`}<//>`}
    <div class="fila">${id !== null && html`<${Tasto} tipo="tondo" pericolo etichetta="Elimina" onClick=${async () => { if (await elimina(comando + "delete", { id }, nome)) fatto(null); }}><${Icona} nome="trash" lato=${19} /><//>`}<span class="spazio" /><${Tasto} tipo="primario" disabled=${!puo} onClick=${salva}>Salva<//></div></div>`;
}
