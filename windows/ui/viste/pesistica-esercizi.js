// Tutti gli esercizi fatti dalla persona (MacExercisesView, in mac/App/MacExercises.swift): l'elenco e, accanto, l'esercizio scelto.
import { html, useState } from "../terze/preact-htm.js";
import { get } from "../nucleo.js";
import { s, f, specie } from "../lingua.js";
import { kg, n, quanti, durata } from "../formati.js";
import { nav, ritorno, useRichiesta } from "../nav.js";
import { Apribile, Menu, Segmenti } from "../componenti.js";
import { CercaTestata, TastoTestata } from "../bacheca.js";
import { data, nomeEsercizio, attrezzo, volte, migliore, misureDi, conCarico, PERIODI, daGiorni, RigaEsercizio, GraficoEsercizio, TastoPeso, FoglioPeso, PaginaDivisa, Cerchio } from "./pesistica-comune.js";

const trova = (t, q) => t.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase().includes(q.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase());
const fonte = (x) => (!x || x === "manual" ? s("Scritto a mano") : x);
/** «4 serie · 32 rip. · carico più alto 80 kg · volume 2.560 kg · 12 min» (TotalText.work). */
const lavoro = (p) => [p.sets != null && quanti(p.sets, "1 serie", "%lld serie"), p.reps_total != null && f("%lld rip.", p.reps_total), p.load_kg != null && f("carico più alto %@", kg(p.load_kg)), p.volume_kg != null && f("volume %@ kg", n(p.volume_kg)), p.seconds != null && (p.seconds < 60 ? `${p.seconds} s` : p.seconds % 60 ? `${durata(p.seconds)} ${p.seconds % 60} s` : durata(p.seconds))].filter(Boolean).join(" · ");
/** L'esercizio guardato resta anche tornando sulla pagina. */
let ultimo = null;

export function TuttiGliEsercizi() {
  const [q, setQ] = useState(""), [muscolo, setMuscolo] = useState(""), [ordine, setOrdine] = useState("sessions"), [giorni, setGiorni] = useState(0), [misura, setMisura] = useState("load_kg"), [scelto, setScelto] = useState(ultimo);
  const scegli = (id) => { ultimo = id; setScelto(id); };
  useRichiesta({ esercizio: scegli });
  const dati = get("training.exercises.mine", daGiorni(giorni)), tutti = dati ?? [], muscoli = [...new Set(tutti.map((e) => e.muscle).filter(Boolean))].sort((a, b) => specie(a).localeCompare(specie(b)));
  const lista = tutti.filter((e) => (!muscolo || e.muscle === muscolo) && (!q || trova(nomeEsercizio(e), q)));
  if (ordine === "date") lista.sort((a, b) => (b.last?.date ?? "").localeCompare(a.last?.date ?? "")); else if (ordine === "name") lista.sort((a, b) => nomeEsercizio(a).localeCompare(nomeEsercizio(b), undefined, { numeric: true }));
  const ora = lista.find((e) => e.id === scelto) ?? lista[0];
  const frecce = (e) => { const d = { ArrowDown: 1, ArrowUp: -1 }[e.key]; if (!d) return; e.preventDefault(); const i = lista.indexOf(ora) + d; if (lista[i]) { scegli(lista[i].id); e.currentTarget.querySelectorAll("button")[i]?.focus(); } };
  return html`<${PaginaDivisa} titolo="Tutti gli esercizi" indietro=${ritorno("trainExercises")} classe="pagina-esercizi" coda=${html`<${CercaTestata} valore=${q} cambia=${setQ} segno="Cerca un esercizio" /><${TastoTestata} title=${s("Tutti gli esercizi del catalogo, anche mai fatti")} onClick=${() => nav.mostra("trainLibrary")}>Libreria<//>`}>
    <div class="elenco-esercizi"><div class="filtri">
        <${Menu} aria-label=${s("Muscolo")} valore=${muscolo} cambia=${setMuscolo} voci=${[["", "Tutti i muscoli"], ...muscoli.map((m) => [m, m])]} />
        <${Menu} aria-label=${s("Ordine")} valore=${ordine} cambia=${setOrdine} voci=${[["sessions", "Più eseguiti"], ["date", "Più recenti"], ["name", "Nome"]]} />
        <${Menu} aria-label=${s("Periodo")} valore=${giorni} cambia=${(v) => setGiorni(+v)} voci=${PERIODI} /></div>
      ${dati !== undefined && (lista.length ? html`<div class="foglio-bianco" onKeyDown=${frecce}>${lista.map((e) => html`<${RigaEsercizio} key=${e.id} e=${e} alta=${38} su=${e === ora} onClick=${() => scegli(e.id)} />`)}</div>` : html`<${Cerchio} icona="search" titolo="Nessun esercizio">${tutti.length ? "Cambia la ricerca o togli un filtro." : "Qui trovi gli esercizi che hai fatto, dal più eseguito."}<//>`)}</div>
    ${ora ? html`<${Dettaglio} key=${ora.id} e=${ora} misura=${misura} setMisura=${setMisura} />` : html`<div class="dettaglio-esercizio" />`}<//>`;
}
function Dettaglio({ e, misura, setMisura }) {
  const [peso, setPeso] = useState(null), scelte = misureDi(e), m = scelte.find((x) => x[0] === misura) ?? scelte[0], carico = conCarico(e), punti = e.points ?? [];
  const massimo = (l, v) => l.reduce((a, b) => (a === null || v(b) >= v(a) ? b : a), null);
  const vere = punti.filter((p) => !p.imported), dichiarato = massimo(punti.filter((p) => p.imported && p.load_kg != null), (p) => p.load_kg), cima = massimo(vere, (p) => (carico ? p.e1rm : p.reps) ?? 0);
  return html`<div class="dettaglio-esercizio"><${Apribile} sotto aperto=${peso} titolo="Aggiorna il peso in scheda" chiudi=${() => setPeso(null)} pannello=${(x) => html`<${FoglioPeso} esercizio=${x} chiudi=${() => setPeso(null)} />`}>
      <header><div><h2 class="grande">${nomeEsercizio(e)}</h2><small>${[specie(e.muscle ?? ""), e.equipment && attrezzo(e.equipment), volte(e)].filter(Boolean).join(" · ")}</small></div><${TastoPeso} tipo="normale" id=${e.id} fai=${setPeso} /></header><//>
    <section class="pannello"><div class="misura-esercizio">${scelte.length > 1 ? html`<${Segmenti} nome="Misura" voci=${scelte.map((x) => [x[0], x[1]])} scelta=${m[0]} cambia=${setMisura} />` : html`<b>${s("Ripetizioni")}</b>`}
      <div class="grafico-alto"><${GraficoEsercizio} e=${e} m=${m} alto=${240} /></div>${m[0] === "e1rm" && html`<small>${s("È una stima dalla serie migliore di ogni seduta, non un carico provato.")}</small>`}</div></section>
    ${cima && html`<section class="pannello righe-testo"><h3>${s("La serie migliore")}</h3><p class="cifre">${migliore(cima)} · ${data(cima.date)}</p>${cima.e1rm != null && html`<small class="cifre">${f("Massimale stimato: %@ kg", n(cima.e1rm, 1))}</small>`}</section>`}
    ${dichiarato && html`<section class="pannello righe-testo"><h3>${s("Carico più alto importato")}</h3><p class="cifre">${kg(dichiarato.load_kg)} · ${data(dichiarato.date)}</p><small>${s("Dichiarato dalla fonte")}: ${fonte(dichiarato.source)}</small></section>`}
    <section class="pannello sedute-esercizio"><h3>${s("Sedute")}</h3><ul>${[...punti].reverse().map((p, i) => html`<li key=${i}><b>${data(p.date)}</b><small class="cifre">${p.imported ? `${s("Totale importato")} · ${lavoro(p)}` : [migliore(p), quanti(p.sets ?? 0, "1 serie", "%lld serie"), p.volume_kg != null ? `${n(p.volume_kg)} kg` : f("%lld rip.", p.reps_total ?? 0)].join(" · ")}</small></li>`)}</ul></section></div>`;
}
