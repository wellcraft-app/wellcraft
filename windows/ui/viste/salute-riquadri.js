// I riquadri di Salute (mac/App/MacHealthTiles.swift): l'essenziale nello spazio che hanno; il resto è negli elenchi.
//   elenco(quale, voce)  apre un elenco completo, se serve già su una voce · chiedi(foglio)  apre un modulo
import { html, useRef, useState } from "../terze/preact-htm.js";
import { useTrapasso } from "../movimento.js";
import { get, scrivi } from "../nucleo.js";
import { s, f, specie } from "../lingua.js";
import { oggi, ora, quanti, formatta } from "../formati.js";
import { Riquadro, Tasto } from "../componenti.js";
import { punti } from "../grafico.js";
import { serie, misuraDetta, quandoUltimo, intero, righePerGrafico, Scintilla, agenda, aperte, inBreve, delGiorno, dettaglio, giorno, giornoInFrase, annoSe, mese, mese3, unisci, fileQui, apriFile, detto } from "./salute-comune.js";
import { CorpoSalute, collocata } from "./salute-corpo.js";
import { Mese, Legenda, TestaGiorno, GiornoVuoto, altezzaMese } from "./salute-mese.js";
import { InAttesa, quantiInAttesa } from "./documenti-coda.js";

/** Un invito quando non c'è ancora niente: si clicca tutto (DeskInvite). */
export const Invito = ({ testo, detto: d, fai }) => html`<button type="button" class="invito" aria-label=${s(d)} onClick=${fai}>${s(testo)}</button>`;
const Collega = ({ testo, fai, ...x }) => html`<${Tasto} tipo="collega" onClick=${fai} ...${x}>${testo}<//>`;
const invitoFile = "Trascina qui un PDF o una foto, oppure scegli un file";

export function MisureRiquadro({ c, elenco, chiedi }) {
  const tutte = serie(), segnate = tutte.filter((x) => collocata(x.id)), altre = tutte.filter((x) => !collocata(x.id)), apri = (id) => elenco("measures", id);
  const figura = (l, larga, alta) => html`<${CorpoSalute} larga=${Math.round(larga)} alta=${Math.round(alta)} apri=${apri} segni=${l.map((x) => ({ id: x.id, nome: s(x.id === "heart_rate" ? "Frequenza" : x.tipo.nome), valore: intero(x.righe[0]), detto: misuraDetta(x) }))} />`;
  const riga = (x, dentro, classe) => html`<li key=${x.id}><button type="button" class=${classe} title=${quandoUltimo(x)} aria-label=${misuraDetta(x)} onClick=${() => apri(x.id)}>${dentro}</button></li>`;
  const scheda = (corpo, piena) => html`<${Riquadro} icona="health" titolo="Ultime misure" area="health" classe="misure-salute" azione=${piena && ["Tutte", "Tutte le misure", () => elenco("measures")]}>${corpo}<//>`;
  if (!tutte.length) return scheda(html`<div class="pila-10">${figura([], c.dentro, c.interno - 82)}<p class="sub">${s("Qui trovi le misure che registri, ognuna con la sua data.")}</p><${Collega} testo="Registra una misura" fai=${() => chiedi({ cosa: "measure" })} /></div>`);
  if (c.dentro > 560 && altre.length) return scheda(html`<div class="figura-e-righe">${figura(segnate, 360, c.interno)}<ul class="fili">${altre.slice(0, Math.max(1, c.righe(52))).map((x) => riga(x, html`<span><b>${s(x.tipo.nome)}</b><small>${quandoUltimo(x)}</small></span>${x.righe.length > 1 && html`<${Scintilla} punti=${punti(righePerGrafico(x, 12), { data: (r) => r.at, secondo: "value2" })} larga=${84} alta=${24} />`}<strong>${intero(x.righe[0])}</strong>`, "larga"))}</ul></div>`, true);
  // Due per riga, al massimo tre righe: la figura prende il resto.
  const righe = Math.min(Math.ceil(altre.length / 2), c.interno > 330 ? 3 : 2), viste = altre.slice(0, righe * 2);
  return scheda(html`<div>${figura(segnate, c.dentro, c.interno - righe * 36 - (righe ? 6 : 0))}${righe > 0 && html`<div class="due-colonne">${[0, 1].slice(0, Math.min(2, viste.length)).map((q) => html`<ul class="fili">${viste.filter((_, i) => i % 2 === q).map((x) => riga(x, html`<b>${s(x.tipo.nome)}</b><span>${intero(x.righe[0])}</span>`, "stretta"))}</ul>`)}</div>`}</div>`, true);
}

const nienteInAgenda = "Niente in programma. Le visite e le scadenze che aggiungi stanno qui, in ordine di data.";
const fatta = (x) => (x.visita ? scrivi("health.appointments.status", { id: x.j.id, status: "done" }) : scrivi("health.deadlines.done", { id: x.j.id, date: oggi() }));
function Casella({ x }) {
  const vuota = !x.quando, grande = vuota ? "–" : x.mese ? mese3(x.quando) : String(+x.quando.slice(8, 10)), piccola = vuota ? s("da fissare") : x.mese ? x.quando.slice(0, 4) : [mese3(x.quando), annoSe(x.quando)].filter(Boolean).join(" ");
  return html`<div class="casella-data" role="img" aria-label=${vuota ? s("Senza data") : x.mese ? mese(x.quando) : giorno(x.quando)}><b>${grande}</b><small>${piccola}</small></div>`;
}
function sotto(x, ampia) {
  const t = x.passata ? [] : [x.visita && ora(x.quando) && f("Ore %@", ora(x.quando)), x.mese && s("Entro il mese"), ampia && x.visita && x.j.professional && f("Con %@", x.j.professional)];
  return unisci(...t, dettaglio(x)) || specie(x.j.kind ?? "");
}
const VoceAgenda = ({ x, ampia, elenco }) => { const che = sotto(x, ampia); return html`<li class=${"voce-agenda" + (ampia ? " ampia" : "")}><${Casella} x=${x} /><div><b title=${x.titolo}>${x.titolo}</b><small title=${che}>${che}</small></div>
  <span>${(x.passata || (ampia && !x.visita)) && html`<${Collega} testo="Segna fatta" fai=${() => fatta(x)} aria-label=${detto("Segna fatta", x.titolo)} />`}<${Collega} testo="Apri" fai=${() => elenco("agenda", x.id)} aria-label=${detto("Apri", x.titolo)} /></span></li>`; };
export function AgendaRiquadro({ c, elenco, aggiungi, nelGiorno }) {
  const [scelto, setMese] = useState(null), m = scelto ?? oggi().slice(0, 7), [g, setGiorno] = useState(null), tutte = agenda(), poi = aperte(tutte), RIGA = 70;
  const lato = useRef(); useTrapasso(() => lato.current, g, "content", { sfuma: ":scope > *" });
  const colonna = (l, ampia) => html`<ul class="fili">${l.map((x) => html`<${VoceAgenda} key=${x.id} x=${x} ampia=${ampia} elenco=${elenco} />`)}</ul>`;
  const invito = html`<${Invito} testo=${nienteInAgenda} detto="Aggiungi una visita o una scadenza" fai=${aggiungi} />`;
  const scheda = (corpo) => html`<${Riquadro} icona="calendar" titolo="In agenda" area="health" classe="agenda-salute" azione=${["Aggiungi", "Aggiungi una visita o una scadenza", aggiungi]}>${corpo}<//>`;
  // Il mese quando c'è posto per tutte e due le cose; più stretto resta l'elenco.
  if (c.dentro > 600 && c.interno >= altezzaMese(27)) {
    const riga = Math.min(38, (c.interno - 56 - (c.interno > 290 ? 22 : 0)) / 6), stanno = Math.max(1, c.righe(RIGA, 30 + (g ? 34 : 0))), viste = g ? delGiorno(g, tutte) : inBreve(poi, stanno);
    return scheda(html`<div class="mese-e-voci"><div style=${{ width: Math.min(330, c.dentro * 0.44) + "px" }}><${Mese} voci=${tutte} mese=${m} cambia=${setMese} giorno=${g} scegli=${setGiorno} riga=${riga} />${c.interno > 290 && html`<${Legenda} />`}</div>
      <div ref=${lato} class=${viste.length ? "" : "senza"}>${g && html`<${TestaGiorno} giorno=${g} indietro=${() => setGiorno(null)} />`}${viste.length ? colonna(viste.slice(0, stanno), false) : g ? html`<${GiornoVuoto} aggiungi=${() => nelGiorno(g)} />` : invito}
        <${Collega} testo="Tutta l’agenda" fai=${() => elenco("agenda", g && viste.length > stanno ? viste[0].id : null)} /></div></div>`);
  }
  const nude = c.righe(RIGA), largo = c.dentro > 560, stanno = Math.max(1, nude > 1 ? c.righe(RIGA, 30) : nude), due = largo && poi.length > stanno, viste = inBreve(poi, due ? stanno * 2 : stanno);
  return scheda(html`<div class="corpo-riquadro">${!poi.length ? invito : html`<div class="affianca-30">${colonna(viste.slice(0, stanno), largo && !due)}${due && colonna(viste.slice(stanno), false)}</div>`}<${Collega} testo="Tutta l’agenda" fai=${() => elenco("agenda")} /></div>`);
}

export function NoteRiquadro({ c, elenco, chiedi }) {
  const tutte = get("health.journal.list") ?? [], resto = tutte.length > c.righe(36), h = resto && !c.alto ? 28 : 36, viste = tutte.slice(0, Math.max(1, resto ? c.righe(h, 26) : tutte.length)), scriviNota = () => chiedi({ cosa: "note" });
  return html`<${Riquadro} icona="pencil" titolo="Note" area="health" azione=${["Scrivi", "Scrivi", scriviNota]}><div class="corpo-riquadro">${!tutte.length ? html`<${Invito} testo="Qui trovi ciò che annoti, anche dal campo in alto." detto="Scrivi" fai=${scriviNota} />` : html`<ul class="fili">${viste.map((x) => { const t = x.text.split(/\n+/).join(" "), stato = x.sorted === "open" ? s("Da riordinare") : "", g = giorno(x.at);
    return html`<li key=${x.id}><button type="button" class="nota-salute" style=${{ height: h - 1 + "px" }} title=${t.slice(0, 300)} aria-label=${[t.slice(0, 200), g, stato].filter(Boolean).join(", ")} onClick=${() => elenco("notes")}><span>${t}</span>${stato && html`<small>${stato}</small>`}<small>${g}</small></button></li>`; })}</ul>`}${resto && html`<${Collega} testo="Tutte le note" fai=${() => elenco("notes")} />`}</div><//>`;
}

export function DocumentiRiquadro({ c, elenco, chiedi }) {
  const tutti = get("health.documents.list") ?? [], grande = c.span === "wide", largo = grande && c.dentro > 560, aggiungi = () => chiedi({ cosa: "document" });
  const apri = (d) => fileQui(d.file_path) && html`<${Collega} testo="Apri" fai=${() => apriFile(d.file_path)} aria-label=${detto("Apri", d.title)} />`;
  const righe = () => html`<ul class="fili">${tutti.slice(0, 3).map((d) => html`<li key=${d.id} class="riga-documento"><span title=${d.title}>${d.title}</span><small>${giorno(d.date)}</small>${apri(d)}</li>`)}</ul>`;
  const conto = tutti.length > 0 && html`<div class="conto"><button type="button" title=${tutti[0].title} aria-label=${quanti(tutti.length, "1 documento", "%lld documenti")} onClick=${() => elenco("documents")}><b class="grande">${tutti.length}</b>${!grande && html`<small>${f("Ultimo: %@, %@", tutti[0].title, giornoInFrase(tutti[0].date))}</small>`}</button>${!grande && apri(tutti[0])}</div>`;
  const fondo = quantiInAttesa("health") > 0 ? html`<${InAttesa} area="health" riprendi=${() => chiedi({ cosa: "bulk" })} />` : !tutti.length ? html`<${Invito} testo=${invitoFile} detto="Aggiungi un documento" fai=${aggiungi} />` : html`<button type="button" class="porta-file" aria-label=${s("Aggiungi un documento")} onClick=${aggiungi}><small>${s(invitoFile)}</small></button>`;
  return html`<${Riquadro} icona="doc" titolo="Documenti" area="health" azione=${tutti.length > 0 && ["Cerca", "Cerca un documento", () => elenco("search")]}><div class="affianca-30 documenti-salute"><div class=${largo && tutti.length ? "colonna-conto" : ""}>${tutti.length ? conto : html`<p>${s("Ancora nessun documento.")}</p>`}${grande && !largo && tutti.length > 0 && html`<div class="ultimi">${righe()}</div>`}<span class="stacco" />${fondo}</div>${largo && tutti.length > 0 && righe()}</div><//>`;
}
