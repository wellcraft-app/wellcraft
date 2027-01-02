// La libreria degli esercizi (MacLibraryView, MacExercisePanel e MacExerciseForm in mac/App/MacTraining.swift).
import { html, useEffect, useState } from "../terze/preact-htm.js";
import { get, leggi, scrivi } from "../nucleo.js";
import { s, f, elenco, italiano, motivo, specie } from "../lingua.js";
import { kg, n } from "../formati.js";
import { ritorno, useRichiesta } from "../nav.js";
import { elimina } from "../annulla.js";
import { Apribile, Campo, Comandi, Icona, Interruttore, Menu, MenuTasto, Modulo, Scheda, Tasto, Testo, useBozza, usePausa } from "../componenti.js";
import { CercaTestata, TastoTestata } from "../bacheca.js";
import { Grafico, punti } from "../grafico.js";
import { Figura, figuraDi } from "../figura.js";
import { attrezzo, data, PaginaDivisa, Cerchio } from "./pesistica-comune.js";

const TIPI = { strength: "Forza", mobility: "Mobilità", cardio: "Cardio" }, tipo = (k) => s(TIPI[k] ?? k ?? "");
const gear = (x) => (!x ? "" : italiano ? x : attrezzo(x)), nomeDi = (e) => (e?.custom ? e.name : s(e?.name ?? ""));
const fonte = (x) => (!x || x === "manual" ? s("Scritto a mano") : x);
const VUOTI = { muscle: "", equipment: "", kind: "", only_gym: false, custom: false };

export function Libreria() {
  const [q, setQ] = useState(""), [fil, setFil] = useState(VUOTI), [scelto, setScelto] = useState(null), [modulo, setModulo] = useState(null), [ordine, setOrdine] = useState(["name", true]), cerca = usePausa(q, 120);
  useRichiesta({ libreria: setScelto });
  const cambia = (k) => (v) => setFil({ ...fil, [k]: v }), facce = get("training.exercises.facets"), dati = get("training.exercises.list", { q: cerca, ...Object.fromEntries(Object.entries(fil).filter(([, v]) => v)) });
  const righe = (dati ?? []).map((e) => ({ id: e.id, custom: e.custom, name: nomeDi(e), muscle: specie(e.muscle ?? ""), equipment: gear(e.equipment), kind: tipo(e.kind), last: (e.last_used ?? "").slice(0, 10) }));
  // L'ordine del Mac: per codice del carattere, a parità resta quello del nucleo.
  const k = ordine[0]; righe.sort((a, b) => (a[k] < b[k] ? -1 : a[k] > b[k] ? 1 : 0) * (ordine[1] ? 1 : -1));
  const filtrato = Object.values(fil).some(Boolean);
  return html`<${PaginaDivisa} titolo="Libreria esercizi" indietro=${ritorno("trainLibrary")} classe="pagina-libreria" coda=${html`<${CercaTestata} valore=${q} cambia=${setQ} segno="Cerca per nome, muscolo o sinonimo" /><${TastoTestata} icona="plus" title=${s("Crea un esercizio tuo")} onClick=${() => setModulo({ id: 0 })}>Nuovo esercizio<//>`}>
    <div class="elenco-libreria"><div class="filtri">
        <${Menu} aria-label=${s("Muscolo")} valore=${fil.muscle} cambia=${cambia("muscle")} voci=${[["", "Tutti i muscoli"], ...(facce?.muscles ?? []).map((m) => [m.name, `${specie(m.name)} (${m.count ?? 0})`])]} />
        <${Menu} aria-label=${s("Attrezzatura")} valore=${fil.equipment} cambia=${cambia("equipment")} voci=${[["", "Tutta l'attrezzatura"], ...(facce?.equipment ?? []).map((x) => [x, x])]} />
        <${Menu} aria-label=${s("Tipo")} valore=${fil.kind} cambia=${cambia("kind")} voci=${[["", "Tutti i tipi"], ...(facce?.kinds ?? []).map((x) => [x, TIPI[x] ?? x])]} />
        <${MenuTasto} testo="Altri filtri" classe="tasto normale" voci=${[{ testo: "Solo la mia palestra", scelto: fil.only_gym, fai: () => cambia("only_gym")(!fil.only_gym) }, { testo: "Solo i miei esercizi", scelto: fil.custom, fai: () => cambia("custom")(!fil.custom) }]} />
        <span class="spazio" />${filtrato && html`<${Tasto} tipo="collega" onClick=${() => setFil(VUOTI)}>Azzera i filtri<//>`}</div>
      <${Griglia} righe=${righe} pronta=${dati !== undefined} scelto=${scelto} scegli=${setScelto} ordine=${ordine} setOrdine=${setOrdine} />
      <small class="quanti cifre">${dati !== undefined && f("%lld esercizi", righe.length)}</small></div>
    <aside class="lato-libreria"><${Apribile} invece aperto=${modulo} titolo="Esercizio" chiudi=${() => setModulo(null)} pannello=${(x) => html`<${ModuloEsercizio} id=${x.id} fatto=${(id) => { setModulo(null); if (id) setScelto(id); }} />`}><${Pannello} id=${scelto} modifica=${() => setModulo({ id: scelto })} /><//></aside><//>`;
}
const COLONNE = [["name", "Esercizio"], ["muscle", "Muscolo"], ["equipment", "Attrezzatura"], ["kind", "Tipo"], ["last", "Ultimo uso"]];
/** Righe ordinabili e selezionabili: clic e frecce (DeskTable). */
function Griglia({ righe, pronta, scelto, scegli, ordine, setOrdine }) {
  const frecce = (e) => {
    const d = { ArrowDown: 1, ArrowUp: -1 }[e.key]; if (!d || !righe.length) return; e.preventDefault();
    const i = righe.findIndex((r) => r.id === scelto), j = i < 0 ? 0 : Math.max(0, Math.min(righe.length - 1, i + d)); scegli(righe[j].id); const el = e.currentTarget.children[j]; el?.focus({ preventScroll: true }); el?.scrollIntoView({ block: "nearest" });
  };
  return html`<div class="griglia-libreria" role="table" aria-label=${s("Libreria esercizi")}><div role="row" class="testa">${COLONNE.map(([k, t]) => { const su = ordine[0] === k; return html`<span role="columnheader" aria-sort=${su ? (ordine[1] ? "ascending" : "descending") : null}><button type="button" title=${s("Ordina")} onClick=${() => setOrdine([k, su ? !ordine[1] : true])}>${s(t)}${su && html`<svg class=${ordine[1] ? "" : "giu"} width="11" height="7" viewBox="0 0 11 7" aria-hidden="true"><path d="M1.2 5.8L5.5 1.5l4.3 4.3" /></svg>`}</button></span>`; })}</div>
    ${pronta && (righe.length ? html`<div class="corpo-griglia" role="rowgroup" onKeyDown=${frecce}>${righe.map((r, i) => html`<${Riga} key=${r.id} r=${r} su=${r.id === scelto} fuoco=${r.id === scelto || (i === 0 && !righe.some((x) => x.id === scelto))} scegli=${scegli} />`)}</div>` : html`<${Cerchio} icona="search" titolo="Nessun esercizio">Cambia la ricerca o togli un filtro.<//>`)}</div>`;
}
const Riga = ({ r, su, fuoco, scegli }) => html`<div role="row" class=${su ? "su" : ""} aria-selected=${su} tabindex=${fuoco ? 0 : -1} onClick=${() => scegli(r.id)} onKeyDown=${(e) => (e.key === "Enter" || e.key === " ") && (e.preventDefault(), scegli(r.id))}><small role="cell">${r.name}${r.custom ? s("  · tuo") : ""}</small><span role="cell">${r.muscle}</span><span role="cell">${r.equipment}</span><span role="cell">${r.kind}</span><span role="cell" class="sub cifre">${r.last ? data(r.last) : s("mai")}</span></div>`;

/** La figura, con gli angoli da cui si può guardare (FigureAngles). */
const ANGOLI = { lato: "Di lato", fronte: "Di fronte", retro: "Da dietro" };
export function Angoli({ e, largo }) {
  const [v, setV] = useState(null), v0 = (figuraDi(e.name)?.viste ?? []).filter(Boolean), viste = v0.length ? [null, ...v0] : [];
  return html`<div class="angoli-figura"><${Figura} nome=${e.name} muscolo=${e.muscle} secondari=${e.secondary} largo=${largo} animata vista=${v} />
    ${viste.length > 1 && html`<div role="group" aria-label=${s("Angolo della figura")}>${viste.map((x) => html`<button type="button" key=${x ?? "tre"} aria-pressed=${x === v} onClick=${() => setV(x)}><span>${s(ANGOLI[x] ?? "Tre quarti")}</span></button>`)}</div>`}</div>`;
}
/** L'esercizio scelto: indicazioni, andamento dei carichi, registro dei cambi. */
function Pannello({ id, modifica }) {
  const a = id ? { id } : null, e = a && get("training.exercises.get", a), h = a && get("training.exercises.history", a), sed = (a && get("training.exercises.sessions", a)) ?? [], prog = a && get("training.progression.get", { exercise_id: id });
  if (!id) return html`<${Cerchio} icona="train" titolo="Scegli un esercizio">Indicazioni, il tuo migliore e l'andamento dei carichi compaiono qui.<//>`;
  if (!e) return null;
  const p = punti(sed, { data: (x) => x.date || x.started_at, valore: "load_kg" }), cambi = prog?.changes ?? [];
  return html`<div class="pannello-esercizio" key=${id}><header><h2 class="grande">${nomeDi(e)}</h2><small>${[specie(e.muscle ?? ""), elenco(e.secondary ?? ""), gear(e.equipment), tipo(e.kind)].filter(Boolean).join(" · ")}</small></header>
    <div class="scheda-figura"><${Angoli} e=${e} largo=${320} /></div>${e.instructions && html`<small class="indicazioni">${s(e.instructions)}</small>`}
    ${h?.best && html`<${Scheda} titolo="Il tuo migliore" icona="trophy" area="training"><p class="grande cifre">${n(h.best.load_kg, 1)} kg × ${h.best.reps ?? 0}</p><small class="cifre">${f("Massimale stimato %@ kg · %@", n(h.estimated_1rm, 1), data(h.best.started_at))}</small><//>`}
    ${h?.declared_max?.kg != null && html`<${Scheda} titolo="Carico più alto importato" icona="trophy" area="training"><p class="grande cifre">${kg(h.declared_max.kg)}</p><small class="cifre">${data(h.declared_max.date)} · ${fonte(h.declared_max.source)}</small><//>`}
    ${p.length > 1 && html`<${Scheda} titolo="Carico per seduta" icona="week" area="training">${sed.some((x) => x.imported) && html`<small>${s("Compresi i totali importati")}</small>`}<${Grafico} punti=${p} nome="Carico" unita="kg" cifre=${1} alto=${140} /><//>`}
    ${cambi.length > 0 && html`<${Scheda} titolo="Cambi di carico" icona="up" area="training">${cambi.map((c) => html`<div key=${c.id} class="cambio-carico"><b class="cifre">${data(c.at)}: ${c.from_kg != null ? n(c.from_kg, 1) : "—"} → ${n(c.to_kg, 1)} kg</b><small>${motivo(c.reason)}</small></div>`)}<//>`}
    ${!!e.custom && html`<div><${Tasto} onClick=${modifica}>Modifica l'esercizio<//></div>`}</div>`;
}
/** Un esercizio proprio, da creare o da cambiare. `fatto(id)`: null se si annulla o si elimina. */
export function ModuloEsercizio({ id, fatto }) {
  const facce = get("training.exercises.facets"), [v, setV] = useState(id ? null : { name: "", muscle: "Petto", secondary: "", equipment: "Manubri", kind: "strength", unilateral: false, instructions: "" });
  useEffect(() => { if (id) leggi("training.exercises.get", { id }).then((e) => setV({ name: e.name ?? "", muscle: e.muscle ?? "", secondary: e.secondary ?? "", equipment: e.equipment ?? "", kind: e.kind ?? "strength", unilateral: !!e.unilateral, instructions: e.instructions ?? "" })); }, []);
  useBozza(v, v !== null);
  if (!v) return null;
  const c = (k) => (x) => setV({ ...v, [k]: x }), ok = v.name.trim();
  const salva = async (e) => { e.preventDefault(); if (!ok) return; const a = { ...v, ...(id ? { id } : {}) }; if (!a.secondary) delete a.secondary; if (!a.instructions) delete a.instructions; const r = await scrivi("training.exercises.save", a); if (r) fatto(r.id); };
  return html`<form class="modulo-esercizio" onSubmit=${salva}><h2 class="grande">${s(id ? "Modifica esercizio" : "Nuovo esercizio")}</h2><${Modulo}>
      <${Campo} titolo="Nome"><${Testo} valore=${v.name} cambia=${c("name")} autofocus /><//>
      <${Campo} titolo="Muscolo"><${Menu} valore=${v.muscle} cambia=${c("muscle")} voci=${(facce?.muscles ?? []).map((m) => [m.name, specie(m.name)])} /><//>
      <${Campo} titolo="Muscoli secondari"><${Testo} valore=${v.secondary} cambia=${c("secondary")} /><//>
      <${Campo} titolo="Attrezzatura"><${Menu} valore=${v.equipment} cambia=${c("equipment")} voci=${(facce?.equipment ?? []).map((x) => [x, x])} /><//>
      <${Campo} titolo="Tipo"><${Menu} valore=${v.kind} cambia=${c("kind")} voci=${Object.entries(TIPI)} /><//>
      <${Interruttore} titolo="Un lato alla volta" acceso=${v.unilateral} cambia=${c("unilateral")} />
      <${Campo} titolo="Indicazioni"><${Testo} righe=${3} segno="Indicazioni" valore=${v.instructions} cambia=${c("instructions")} /><//><//>
    <${Comandi} sinistra=${id !== 0 && html`<${Tasto} pericolo onClick=${async () => { if (await elimina("training.exercises.delete", { id }, v.name)) fatto(null); }}>Elimina<//>`}><${Tasto} onClick=${() => fatto(null)}>Annulla<//><button type="submit" class="tasto primario" disabled=${!ok}>${s("Salva")}</button><//></form>`;
}
