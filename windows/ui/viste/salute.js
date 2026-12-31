// «Salute» (mac/App/MacHealthPage.swift): una pagina sola, con i riquadri. Registra e mostra: non interpreta i valori.
// Elenchi e moduli si aprono sul posto, nel riquadro a cui appartengono; se quel riquadro non c'è, sopra la pagina.
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, erroreDi, aggiorna, mostraErrore } from "../nucleo.js";
import { nav, useRichiesta } from "../nav.js";
import { s } from "../lingua.js";
import { porta, Presenza } from "../movimento.js";
import { oggi, spostaMesi } from "../formati.js";
import { PaginaBacheca, TastoTestata, MenuTestata, disposizioni } from "../bacheca.js";
import { riquadro } from "../griglia.js";
import { Apribile, Foglio, Scheda, Tasto, useChiudi } from "../componenti.js";
import { apertura } from "../apertura.js";
import { useLasciati, ESTENSIONI, estensione } from "./salute-comune.js";
import { MisureRiquadro, AgendaRiquadro, NoteRiquadro, DocumentiRiquadro } from "./salute-riquadri.js";
import { ElencoMisure, ElencoAgenda, ElencoNote, ElencoDocumenti, Condivisioni } from "./salute-elenchi.js";
import { ModuloMisura, ModuloVisita, ModuloScadenza, ModuloNota, ModuloDocumento } from "./salute-moduli.js";
import { EsamiRiquadro, ElencoEsami, ModuloEsame, EsportaEsami } from "./salute-esami.js";
import { FarmaciRiquadro, SuDiTeRiquadro, ComposizioneRiquadro, DosiRiquadro, StoricoDosi, ElencoFarmaci, ElencoSuDiTe, ElencoComposizione, ModuloFarmaco, ModuloSuDiTe, ModuloComposizione, farmaci, dosiDelGiorno } from "./salute-registri.js";
import { Tutto } from "./salute-tutto.js";
import { Importa } from "./documenti-importa.js";
import { Documenti } from "./documenti.js";

const BASE = [riquadro("misure", ["tall", "large"]), riquadro("agenda", ["tall", "large"]), riquadro("note", ["small"]), riquadro("documenti", ["small", "wide"]), riquadro("esami", ["small", "wide"], { start: "wide" })];
const REGISTRI = { prendere: riquadro("prendere", ["small", "wide"], { top: true }), farmaci: riquadro("farmaci", ["small", "wide"]), dite: riquadro("dite", ["small", "wide"]), composizione: riquadro("composizione", ["small", "wide"], { start: "wide" }) };
const NOMI = { misure: "Ultime misure", agenda: "In agenda", note: "Note", documenti: "Documenti", esami: "Esami del sangue", prendere: "Da prendere oggi", farmaci: "Farmaci e integratori", dite: "Su di te", composizione: "Composizione corporea" };
/** Il riquadro in cui si apre ogni cosa. */
const CASE = { everything: "misure", measures: "misure", measure: "misure", labs: "esami", lab: "esami", labExport: "esami", agenda: "agenda", visit: "agenda", deadline: "agenda", notes: "note", note: "note", medicines: "farmaci", medicine: "farmaci", marks: "prendere", about: "dite", aboutItem: "dite", composition: "composizione", reading: "composizione", documents: "documenti", search: "documenti", document: "documenti", shares: "documenti", bulk: "documenti" };
const ELENCHI = { everything: Tutto, measures: ElencoMisure, labs: ElencoEsami, agenda: ElencoAgenda, notes: ElencoNote, medicines: ElencoFarmaci, about: ElencoSuDiTe, composition: ElencoComposizione, documents: ElencoDocumenti, search: ElencoDocumenti };
const LETTURE = [["health.measurements.list"], ["health.appointments.list"], ["health.deadlines.list"], ["health.journal.list"], ["health.documents.list"], ["labs.series"], ["health.medicines.list", true], ["health.about.list"], ["health.composition.list"]];

/** Un modulo o un elenco, qualunque sia il posto in cui si apre. */
function Dentro({ a, chiedi, elenco, lasciati }) {
  const chiudi = useChiudi(), [sopra, setSopra] = useState(null), Lista = ELENCHI[a.cosa];
  // Dentro un elenco i moduli sono un secondo strato: chiudendoli si torna all'elenco.
  if (Lista) return html`<${Apribile} aperto=${sopra} titolo=${NOMI[CASE[a.cosa]]} chiudi=${() => setSopra(null)} pannello=${(b) => html`<${Dentro} a=${b} chiedi=${chiedi} elenco=${elenco} />`}><${Lista} voce=${a.voce} cerca=${a.cosa === "search"} elenco=${elenco} lasciati=${lasciati} chiedi=${(b) => (b.cosa === "ask" ? chiedi(b) : setSopra({ id: chiave(b), ...b }))} /><//>`;
  switch (a.cosa) {
    case "measure": return html`<${ModuloMisura} riga=${a.riga} che=${a.kind} chiudi=${chiudi} />`;
    case "visit": return html`<${ModuloVisita} voce=${a.voce} giorno=${a.giorno} chiudi=${chiudi} />`;
    case "deadline": return html`<${ModuloScadenza} voce=${a.voce} chiudi=${chiudi} />`;
    case "note": return html`<${ModuloNota} voce=${a.voce} chiudi=${chiudi} />`;
    case "document": return html`<${ModuloDocumento} id=${a.id ?? 0} file=${a.file} visita=${a.visita} chiudi=${chiudi} dopo=${a.dopo} />`;
    case "shares": return html`<${Apribile} aperto=${sopra} titolo="Documenti" chiudi=${() => setSopra(null)} pannello=${(b) => html`<${Dentro} a=${b} chiedi=${chiedi} elenco=${elenco} />`}><${Condivisioni} id=${a.id} chiudi=${chiudi} chiedi=${(b) => setSopra({ id: chiave(b), ...b })} /><//>`;
    case "bulk": return html`<${Importa} area="health" file=${a.file} chiudi=${chiudi} />`;
    case "lab": return html`<${ModuloEsame} id=${a.id} serie=${a.serie} chiudi=${chiudi} />`;
    case "labExport": return html`<${EsportaEsami} chiudi=${chiudi} />`;
    case "medicine": return html`<${ModuloFarmaco} id=${a.id} chiudi=${chiudi} />`;
    case "marks": return html`<${StoricoDosi} id=${a.id} chiudi=${chiudi} />`;
    case "aboutItem": return html`<${ModuloSuDiTe} voce=${a.voce} chiudi=${chiudi} />`;
    case "reading": return html`<${ModuloComposizione} voce=${a.voce} chiudi=${chiudi} />`;
  }
}
const chiave = (a) => [a.cosa, a.id ?? a.riga?.id ?? a.voce?.id ?? (typeof a.voce === "string" ? a.voce : ""), a.kind ?? "", a.giorno ?? "", a.visita ?? "", a.serie?.name ?? "", a.file?.percorso ?? a.file?.length ?? ""].join("-");
/** Visita o scadenza: due moduli diversi, si chiede quale. */
const ScegliAgenda = ({ giorno, fai, chiudi }) => html`<${Foglio} titolo="Che cosa vuoi aggiungere?" chiudi=${chiudi} nuda classe="scelta-agenda"><div class="scelte-verticali"><${Tasto} tipo="primario" alto pieno onClick=${() => fai({ cosa: "visit", giorno })}>Una visita<//><${Tasto} alto pieno onClick=${() => fai({ cosa: "deadline" })}>Una scadenza<//><${Tasto} alto pieno onClick=${chiudi}>Annulla<//></div><//>`;

function Salute() {
  const [aperto, setAperto] = useState(null), [scelta, setScelta] = useState(null), g = oggi(), l = farmaci(), errore = LETTURE.some(([c, conOggi]) => erroreDi(c, conOggi ? { today: g } : undefined));
  const ci = { prendere: l.some((m) => m.active) || dosiDelGiorno().length > 0, farmaci: l.length > 0, dite: (get("health.about.list") ?? []).length > 0, composizione: (get("health.composition.list") ?? []).length > 0 };
  // Un riquadro che perde i suoi dati mentre è aperto resta finché non si chiude.
  const c_e = (id) => !REGISTRI[id] || ci[id] || (aperto?.casa === id && !aperto.fuori), riquadri = [...(c_e("prendere") ? [REGISTRI.prendere] : []), ...BASE, ...["farmaci", "dite", "composizione"].filter(c_e).map((id) => REGISTRI[id])];
  const chiedi = (a) => apertura.lascia(() => { if (a.cosa === "ask") return setScelta(a); setScelta(null); const casa = CASE[a.cosa]; setAperto({ ...a, id: chiave(a), dato: a.id, casa, fuori: !!REGISTRI[casa] && !ci[casa] }); });
  const elenco = (cosa, voce) => chiedi({ cosa, voce }), chiudi = () => setAperto(null), nuovaInAgenda = () => chiedi({ cosa: "ask" });
  /** Da un'altra pagina: si va al riquadro; se è nascosto si apre l'elenco. */
  const vaiA = (id, cosa) => { if (disposizioni.di("health", riquadri).hidden.includes(id)) return elenco(cosa); setTimeout(() => porta(document.querySelector(`.posto[data-id="${id}"]`), "inizio"), 120); };
  const daFuori = ({ apri, id, voce }) => ({ documento: () => chiedi({ cosa: "document", id: id || 0 }), documenti: () => vaiA("documenti", "documents"), misura: () => elenco("measures", id), misure: () => (id ? elenco("measures", id) : vaiA("misure", "measures")), esami: () => (voce ?? id ? elenco("labs", voce ?? id) : vaiA("esami", "labs")), agenda: () => elenco("agenda", voce), note: () => elenco("notes"), nota: () => chiedi({ cosa: "note" }), esame: () => chiedi({ cosa: "lab" }), farmaco: () => chiedi({ cosa: "medicine", id }), farmaci: () => elenco("medicines"), dosi: () => chiedi({ cosa: "marks", id }), importa: () => chiedi({ cosa: "bulk" }) }[apri] ?? (() => {}))();
  useRichiesta({ appointment: (id) => elenco("agenda", "v" + id), deadline: (id) => elenco("agenda", "d" + id), measure: (k) => chiedi({ cosa: "measure", kind: typeof k === "string" ? k : "" }), visit: nuovaInAgenda, salute: (x) => daFuori(x ?? {}) });
  // File trascinati: uno apre il suo modulo e gli altri aspettano; tanti insieme, o uno ZIP, vanno nell'importazione.
  const coda = useRef([]), prossimo = () => { const x = coda.current.shift(); if (x) setTimeout(() => chiedi({ cosa: "document", file: x, dopo: prossimo }), 50); };
  const occupato = !!aperto && ["document", "bulk"].includes(aperto.cosa), sopra = useLasciati((file) => { const buoni = file.filter((x) => ESTENSIONI.includes(estensione(x.nome)) || estensione(x.nome) === "zip"); if (!buoni.length) return mostraErrore({ message: s("Si può aggiungere un PDF o un’immagine.") }); if (buoni.length > 1 || estensione(buoni[0].nome) === "zip") chiedi({ cosa: "bulk", file: buoni }); else { coda.current = buoni; prossimo(); } }, !occupato);
  const pannello = (a) => html`<${Dentro} key=${a.id} a=${{ ...a, id: a.dato }} chiedi=${chiedi} elenco=${elenco} lasciati=${sopra} />`, p = { elenco, chiedi };
  const contenuto = { misure: (c) => html`<${MisureRiquadro} c=${c} ...${p} />`, agenda: (c) => html`<${AgendaRiquadro} c=${c} ...${p} aggiungi=${nuovaInAgenda} nelGiorno=${(giorno) => chiedi({ cosa: "visit", giorno })} />`, note: (c) => html`<${NoteRiquadro} c=${c} ...${p} />`, documenti: (c) => html`<${DocumentiRiquadro} c=${c} ...${p} />`, esami: (c) => html`<${EsamiRiquadro} c=${c} ...${p} />`, prendere: (c) => html`<${DosiRiquadro} c=${c} ...${p} />`, farmaci: (c) => html`<${FarmaciRiquadro} c=${c} ...${p} />`, dite: (c) => html`<${SuDiTeRiquadro} c=${c} ...${p} />`, composizione: (c) => html`<${ComposizioneRiquadro} c=${c} ...${p} />` };
  const voci = [["Una misura", { cosa: "measure" }], ["Valori di un esame", { cosa: "lab" }], ["Una visita", { cosa: "visit" }], ["Una scadenza", { cosa: "deadline" }], ["Una nota", { cosa: "note" }], ["Un documento", { cosa: "document" }], ["Un farmaco o un integratore", { cosa: "medicine" }], ["Una voce su di te", { cosa: "aboutItem" }], ["Una composizione corporea", { cosa: "reading" }], ["Tanti documenti insieme", { cosa: "bulk" }]].map(([testo, a]) => ({ testo, fai: () => chiedi(a) }));
  const elenchi = [["Tutti i miei dati", "everything"], ["Tutte le misure", "measures"], ["Tutti gli esami del sangue", "labs"], ["Tutta l’agenda", "agenda"], ["Tutte le note", "notes"], ["Tutti i documenti", "documents"], ["Farmaci e integratori", "medicines"], ["Su di te", "about"], ["Composizione corporea", "composition"]].map(([testo, k]) => ({ testo, fai: () => elenco(k) }));
  const titolo = aperto && (aperto.cosa === "everything" ? "Tutti i miei dati" : NOMI[aperto.casa]);
  return html`<div class=${"pagina-salute" + (sopra && !occupato ? " trascina" : "")}><${PaginaBacheca} area="health" titolo="Salute" riquadri=${errore ? [] : riquadri} nome=${(id) => s(NOMI[id])} chiesto=${aperto && !aperto.fuori ? aperto.casa : null}
    sopra=${errore && html`<${Scheda} area="health"><p>${s("Non riesco a leggere i dati di Salute.")}</p><div><${Tasto} onClick=${aggiorna}>Riprova<//></div><//>`}
    coda=${html`<${TastoTestata} onClick=${() => elenco("everything")}>Tutti i miei dati<//><${MenuTestata} testo="Aggiungi" icona="plus" etichetta="Aggiungi" voci=${[...voci, null, { testo: "Elenchi completi", sotto: elenchi }]} />`}
    piede=${html`<p class="aiuto-salute">${s("Salute registra e mostra: non interpreta i valori e non sostituisce il medico. Se hai un dubbio su una misura o un sintomo, contatta il tuo medico. In un’emergenza chiama i servizi di emergenza.")}</p>`}
    contenuto=${(id, c) => html`<${Apribile} aperto=${aperto?.casa === id && !aperto.fuori ? aperto : null} titolo=${titolo ?? NOMI[id]} chiudi=${chiudi} pannello=${pannello}>${contenuto[id](c)}<//>`} />
    ${aperto?.fuori && html`<${Foglio} key=${aperto.id} titolo=${NOMI[aperto.casa]} chiudi=${chiudi} senzaTesta largo classe="foglio-salute">${pannello(aperto)}<//>`}
    ${scelta && html`<${ScegliAgenda} giorno=${scelta.giorno} fai=${chiedi} chiudi=${() => setScelta(null)} />`}
    <${Presenza} su=${sopra && !occupato} ritmo="fade"><div class="lascia-qui" aria-hidden="true"><b>${s("Rilascia per aggiungerlo ai documenti")}</b></div><//></div>`;
}

export const PAGINE = { healthOverview: () => html`<${Salute} />`, trainDocs: () => html`<${Documenti} key="training" area="training" />`, nutDocs: () => html`<${Documenti} key="nutrition" area="nutrition" />` };

// ── I riquadri di Salute che si possono aggiungere a Oggi (mac/App/MacTodayCatalog.swift)
const daOggi = (tipo) => ({ elenco: (cosa, voce) => nav.chiedi("salute", { measures: { apri: "misure", id: voce }, agenda: { apri: "agenda", voce }, notes: { apri: "note" }, documents: { apri: "documenti" }, search: { apri: "documenti" }, labs: { apri: "esami", voce }, medicines: { apri: "farmaci" } }[cosa]), chiedi: (a) => (a.cosa === "measure" ? nav.chiedi("measure", a.kind) : nav.chiedi("salute", { note: { apri: "nota" }, document: { apri: "documento", id: a.id ?? 0 }, bulk: { apri: "importa" }, lab: { apri: "esame" }, medicine: { apri: "farmaco", id: a.id }, marks: { apri: "dosi", id: a.id } }[a.cosa])), aggiungi: () => nav.chiedi("visit"), nelGiorno: () => nav.chiedi("visit") });
const extra = (id, nome, che, misure, Vista, altro = {}) => ({ id, nome, che, area: "health", riquadro: riquadro(id, misure, { extra: true, ...altro }), disegna: (c) => html`<${Vista} c=${c} ...${daOggi(id)} />` });
export const EXTRA = [
  extra("health.misure", "Ultime misure", "L’ultimo valore di ogni misura, con la sua data.", ["tall", "large"], MisureRiquadro), extra("health.agenda", "In agenda", "Tutte le visite e le scadenze aperte.", ["tall", "large"], AgendaRiquadro),
  extra("health.note", "Note di Salute", "Le ultime note che hai scritto.", ["small"], NoteRiquadro), extra("health.documenti", "Documenti di Salute", "Gli ultimi documenti aggiunti.", ["small", "wide"], DocumentiRiquadro),
  extra("health.esami", "Esami del sangue", "I valori copiati dai tuoi referti.", ["small", "wide"], EsamiRiquadro, { start: "wide" }), extra("health.dosi", "Da prendere oggi", "Farmaci e integratori di oggi, da segnare quando li prendi.", ["small", "wide"], DosiRiquadro),
];
