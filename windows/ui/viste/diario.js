// «Diario» (mac/App/MacJournalPage.swift). «Come va oggi?» è sempre di oggi; il giorno che si rilegge è uno, `nav.mente`.
// Ciò che si scrive di nuovo nasce sempre oggi. Ciò che un riquadro nascosto non mostra più si apre da «Altro».
import { html, useContext, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, notifica } from "../nucleo.js";
import { nav, useRichiesta } from "../nav.js";
import { s, f } from "../lingua.js";
import { oggi, sposta, distanza } from "../formati.js";
import { PaginaBacheca, TastoTestata, MenuTestata, disposizioni } from "../bacheca.js";
import { riquadro } from "../griglia.js";
import { Apribile, Segmenti, Tasto, Vuoto, usePausa } from "../componenti.js";
import { apertura, Pannello } from "../apertura.js";
import { sincro } from "../sincro.js";
import { Checkin, SCALE } from "./checkin.js";
import { PRATICHE, SCRIVERE, daScrivere, daRileggere } from "./diario-parole.js";
import { Campanella, Capo, SettimanaDiario, PassoGiorno, ElencoGiorno, Trovate, GiaScritto, giaScritto, DURATE, giorniFino, Linee, ChiaveLinea, letturaGiorno, gira } from "./diario-parti.js";
import { rileggeIA } from "../assistente.js";
import { TempoRiquadro, ScriviRiquadro, RigheScrivi, RileggiRiquadro, RisposteRiquadro } from "./diario-riquadri.js";
import { MeditaRiquadro, ElencoPause, Seduta } from "./diario-medita.js";
import { EditorVoce } from "./diario-voce.js";

const RIQUADRI = [riquadro("tempo", ["wide"]), riquadro("checkin", ["high"]), riquadro("scrivi", ["tall", "large"]), riquadro("medita", ["small", "wide"]), riquadro("rileggi", ["small", "wide"]), riquadro("risposte", ["full"])];
const NOMI = { tempo: "Tempo per te", checkin: "Come va oggi?", scrivi: "Scrivi", medita: "Medita", rileggi: "Rileggi", risposte: "I tuoi check-in" };
/** Il riquadro in cui si apre ogni foglio. */
const CASE = { giorno: "rileggi", cerca: "rileggi", conservato: "rileggi", scrivi: "scrivi", pause: "medita", risposte: "risposte" };
const TITOLI = { giorno: "Diario", cerca: "Diario", conservato: "Diario", scrivi: "Scrivi", pause: "Medita o fai una pausa", risposte: "I tuoi check-in" };
const delGiorno = () => sposta(oggi(), nav.mente), vaiA = (g) => { nav.mente = Math.min(0, distanza(oggi(), g)); notifica(); };

/** Ciò che si apre in un riquadro: un foglio, una voce o una seduta. */
const Dentro = ({ a, ...altro }) => (a.voce ? html`<${EditorVoce} voce=${a.voce} />` : a.seduta ? html`<${Seduta} seduta=${a.seduta} />` : html`<${FoglioDiario} tipo=${a.id} ...${altro} />`);

function Diario({ da }) {
  const [aperto, apri] = useState(da ? { id: da, casa: CASE[da] } : null), [modifica, setModifica] = useState(false), [chiamato, setChiamato] = useState(false);
  const senza = disposizioni.di("mind", RIQUADRI).hidden.includes("checkin"), giorno = delGiorno();
  const mostra = (id) => apertura.lascia(() => apri({ id, casa: CASE[id] }));
  const correggi = () => { nav.mente = 0; if (senza) setChiamato(true); setModifica(true); };
  const checkin = () => apertura.lascia(() => { correggi(); setTimeout(() => document.querySelector('.posto[data-id="checkin"]')?.scrollIntoView({ block: "center" }), 60); });
  const scrivi = (k, casa = "scrivi") => apertura.lascia(async () => { nav.mente = 0; const voce = await daScrivere(k); if (voce) apri({ id: voce.id, voce, casa }); });
  const inizia = (p) => (p.seduta ? apertura.lascia(() => apri({ id: p.seduta.id, seduta: p.seduta, casa: "medita" })) : scrivi(p.id, "medita"));
  const rileggi = (e) => apertura.lascia(async () => { const voce = await daRileggere(e.id); if (voce) apri({ id: voce.id, voce, casa: "rileggi" }); });
  useRichiesta({ checkin, write: (k) => scrivi(k ?? "journal.free"), pause: (p) => (p ? inizia(p) : mostra("pause")) });
  const cambia = (v) => { setModifica(v); if (!v) setChiamato(false); };
  const contenuto = (id, c) => (id === "tempo" ? html`<${TempoRiquadro} c=${c} />`
    : id === "checkin" ? html`<${Checkin} key=${oggi()} giorno=${oggi()} modifica=${modifica} setModifica=${cambia} cella=${c} coda=${html`<span class="campanella-in-testata"><${Campanella} pratica="checkin" /></span>`} />`
    : id === "scrivi" ? html`<${ScriviRiquadro} c=${c} scrivi=${scrivi} />` : id === "medita" ? html`<${MeditaRiquadro} c=${c} inizia=${inizia} tutte=${() => mostra("pause")} />`
    : id === "rileggi" ? html`<${RileggiRiquadro} c=${c} giorno=${giorno} vai=${vaiA} apri=${rileggi} tutto=${() => mostra("giorno")} cerca=${() => mostra("cerca")} />` : html`<${RisposteRiquadro} c=${c} />`);
  const altro = [{ testo: "Check-in di oggi", fai: checkin }, { testo: "Scrivi", sotto: [...SCRIVERE.map((p) => ({ testo: PRATICHE[p][0], fai: () => scrivi(PRATICHE[p][1]) })), null, { testo: "Promemoria", fai: () => mostra("scrivi") }] }, { testo: "Medita o fai una pausa", fai: () => mostra("pause") }, null,
    { testo: "Rileggi un giorno", fai: () => mostra("giorno") }, { testo: "Cerca nel Diario", fai: () => mostra("cerca") }, rileggeIA() && { testo: "Rileggi con la tua IA", fai: rileggeIA() }, { testo: "I tuoi check-in", fai: () => mostra("risposte") }, giaScritto() && { testo: "Ciò che avevi già scritto", fai: () => mostra("conservato") }];
  return html`<${PaginaBacheca} area="mind" titolo="Diario" didascalia="Se stai male, contatta qualcuno di fiducia o i servizi di emergenza." riquadri=${RIQUADRI} nome=${(id) => s(NOMI[id])} sopra=${html`<${AvvisoSincro} />`} chiesto=${aperto?.casa ?? (chiamato ? "checkin" : null)}
    coda=${html`${chiamato && html`<${TastoTestata} onClick=${() => cambia(false)}>${f("Nascondi %@", s("Come va oggi?"))}<//>`}<${MenuTestata} testo="Altro" etichetta="Altro" voci=${altro} />`}
    contenuto=${(id, c) => html`<${Apribile} aperto=${aperto?.casa === id ? aperto : null} titolo=${NOMI[id]} chiudi=${() => apri(null)} pannello=${(a) => html`<${Dentro} a=${a} qui=${senza} correggi=${correggi} />`}>${contenuto(id, c)}<//>`} />`;
}
/** Senza il consenso il Diario resta su questo computer: lo si dice qui, dove altrimenti sembrerebbe un guasto. */
function AvvisoSincro() {
  const c = sincro.collegata && get("privacy.get")?.choices?.find((x) => x.purpose === "journal");
  return c && !c.granted ? html`<section class="avviso-sincro area-mind"><h2>${s("Il Diario non si sincronizza")}</h2><p>${f("Il permesso «%@» è spento: ciò che scrivi resta su questo dispositivo.", s(c.title ?? "Diario"))}</p><${Tasto} tipo="collega" onClick=${() => nav.chiedi("impostazione", "privacy")}>Apri i permessi<//></section>` : null;
}

/** Ciò che non sta in un riquadro: un giorno intero, la ricerca, tutte le pause, i promemoria, il grafico grande, le cose conservate. */
function FoglioDiario({ tipo, qui, correggi }) {
  const { gettone, chiudi } = useContext(Pannello), [dentro, setDentro] = useState(null), scrivi = async (k) => { nav.mente = 0; const voce = await daScrivere(k); if (voce) setDentro({ id: voce.id, voce }); };
  const inizia = (p) => (p.seduta ? setDentro({ id: p.seduta.id, seduta: p.seduta }) : scrivi(p.id)), apri = async (e) => { const voce = await daRileggere(e.id); if (voce) setDentro({ id: voce.id, voce }); };
  return html`<${Apribile} aperto=${dentro} titolo=${dentro?.seduta ? "Meditazione guidata" : "Diario"} chiudi=${() => setDentro(null)} pannello=${(a) => html`<${Dentro} a=${a} />`}><div class="foglio-diario area-mind"><header><h2>${s(TITOLI[tipo])}</h2><${Tasto} onClick=${() => apertura.indietro(gettone)}>Chiudi<//></header>
    ${tipo === "scrivi" ? html`<div class="promemoria-scrivi"><${RigheScrivi} dettaglio scrivi=${scrivi} /></div>` : tipo === "pause" ? html`<${ElencoPause} inizia=${inizia} />` : tipo === "risposte" ? html`<${Risposte} />` : tipo === "conservato" ? html`<${GiaScritto} solo />`
      : html`<${Giorno} cercaSubito=${tipo === "cerca"} qui=${qui} apri=${apri} correggi=${() => { chiudi(); correggi(); }} chiudi=${chiudi} />`}</div><//>`;
}
function Giorno({ cercaSubito, qui, apri, correggi, chiudi }) {
  const [cerca, setCerca] = useState(cercaSubito), [testo, setTesto] = useState(""), q = usePausa(testo.trim(), 250), [corregge, setCorregge] = useState(null), scheda = useRef();
  const giorno = delGiorno(), o = get("mind.overview", { date: giorno }), eOggi = giorno === oggi(), basta = () => { setCerca(false); setTesto(""); };
  const checkin = o && (eOggi ? qui : !o.checkin || corregge === giorno || !!nav.bozzeMente[giorno]);
  const aCheckin = () => { if (eOggi && !qui) correggi(); else { setCorregge(giorno); setTimeout(() => scheda.current?.scrollIntoView({ block: "nearest" }), 60); } };
  return html`${!cerca && html`<${SettimanaDiario} giorni=${o?.week ?? []} scelto=${giorno} scegli=${vaiA} />${checkin && html`<div ref=${scheda}><${Checkin} key=${giorno} giorno=${giorno} modifica=${corregge === giorno} setModifica=${(v) => setCorregge(v ? giorno : null)} coda=${eOggi && html`<${Campanella} pratica="checkin" />`} /></div>`}`}
    <section class="rileggi-giorno"><${Capo} titolo="Rileggi">${cerca ? html`<${Tasto} tipo="collega" onClick=${basta}>Chiudi la ricerca<//>` : html`<${PassoGiorno} giorno=${giorno} vai=${vaiA} /><${Tasto} tipo="collega" onClick=${() => setCerca(true)}>Cerca<//>`}<//>
      ${cerca ? html`<${CampoCerca} valore=${testo} cambia=${setTesto} />${q && testo.trim() && html`<${Trovate} q=${q} vai=${(g) => { basta(); vaiA(g); }} />`}` : html`<${ElencoGiorno} giorno=${giorno} apri=${apri} checkin=${aCheckin} />${rileggeIA() && html`<${Tasto} tipo="collega" onClick=${() => { const chiedi = rileggeIA(); chiudi(); chiedi?.(); }}>Rileggi con la tua IA<//>`}`}</section>
    ${!cerca && html`${giaScritto() && html`<${GiaScritto} />`}<p class="aiuto-diario">${s("Il Diario registra e mostra: non fa diagnosi e non sostituisce una persona o un professionista. Se stai male, contatta qualcuno di fiducia o i servizi di emergenza.")}</p>`}`;
}
function CampoCerca({ valore, cambia }) {
  const d = useRef(); useEffect(() => { d.current.focus({ preventScroll: true }); }, []);
  return html`<input ref=${d} type="text" placeholder=${s("Una parola che hai scritto")} aria-label=${s("Cerca nel Diario")} value=${valore} onInput=${(e) => cambia(e.currentTarget.value)} />`;
}
/** Tutte le risposte: le domande si accendono e si spengono, puntando un giorno si legge. */
function Risposte() {
  const [quanti, setQuanti] = useState(28), [accese, setAccese] = useState(["mood", "stress"]), [puntato, punta] = useState(null), giorni = giorniFino(quanti), fra = { from: giorni[0], to: giorni.at(-1), limit: 92 };
  const r = get("mind.checkin.list", fra), righe = new Map((r?.checkins ?? []).map((x) => [x.date, x])), notti = get("sleep.list", fra);
  return html`<div class="tutte-risposte"><${Segmenti} voci=${DURATE} scelta=${quanti} nome="Periodo" cambia=${(v) => { punta(null); setQuanti(v); }} />
    ${r && (!righe.size ? html`<${Vuoto}>In questo periodo non ci sono check-in. Quando ne salvi uno, le risposte compaiono qui.<//>` : html`<div class="gettoni-linea">${SCALE.map(([k, t]) => { const su = accese.includes(k); return html`<button type="button" key=${k} class=${`linea-${k}${su ? " su" : ""}`} aria-pressed=${su} aria-label=${f("Linea %@", s(t))} onClick=${() => setAccese(gira(accese, k))}><${ChiaveLinea} k=${k} larga=${24} />${s(t)}</button>`; })}</div>
      <div class="grafico-risposte"><${Linee} righe=${righe} giorni=${giorni} accese=${accese} puntato=${puntato} punta=${punta} tacche=${[1, 2, 3, 4, 5]} margini=${[14, 22]} segno=${quanti > 28 ? 22 : 50} sigla=${13} nome="I tuoi check-in" /></div>
      <small>${puntato ? letturaGiorno(puntato, righe, accese, notti?.find((x) => x.date === puntato)?.minutes) : s("Sono le tue risposte. Dove manca il check-in, la linea si interrompe.")}</small>`)}</div>`;
}

export const PAGINE = { mindHome: () => html`<${Diario} key="diario" />`, mindPlan: () => html`<${Diario} key="piano" da="conservato" />`, mindPeople: () => html`<${Diario} key="persone" da="conservato" />` };
const extra = (id, nome, che, misure, disegna) => ({ id, nome, che, area: "mind", riquadro: riquadro(id, misure, { extra: true }), disegna });
export const EXTRA = [
  extra("mind.tempo", "Tempo per te", "I minuti dedicati a scrittura e meditazione.", ["wide"], (c) => html`<${TempoRiquadro} c=${c} />`),
  extra("mind.scrivi", "Scrivi", "Le pratiche di scrittura, da aprire con un clic.", ["tall", "large"], (c) => html`<${ScriviRiquadro} c=${c} scrivi=${(k) => nav.chiedi("write", k)} />`),
  extra("mind.medita", "Medita", "Le pause e le meditazioni guidate.", ["small", "wide"], (c) => html`<${MeditaRiquadro} c=${c} inizia=${(p) => nav.chiedi("pause", p)} tutte=${() => nav.chiedi("pause")} />`),
  extra("mind.checkin", "I tuoi check-in", "Una linea per domanda, nel periodo che scegli.", ["full"], (c) => html`<${RisposteRiquadro} c=${c} />`),
];
