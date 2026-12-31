// Nutrizione (mac/App/MacNutritionPage.swift): nella testata il giorno e la nota veloce; sotto i riquadri del giorno, dei pasti, dell'acqua, del digiuno,
// del peso, dei sette giorni e della costanza. Alimenti, ricette, piano, spesa e credenza sono schede; il resto sta in «Altro».
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, notifica } from "../nucleo.js";
import { nav, useRichiesta } from "../nav.js";
import { s, f } from "../lingua.js";
import { oggi, adesso, distanza, dataMedia, formatta, maiuscola } from "../formati.js";
import { Icona } from "../componenti.js";
import { apertura } from "../apertura.js";
import { riquadro, nascosti } from "../griglia.js";
import { PaginaBacheca, MenuTestata, TastoTestata, disposizioni } from "../bacheca.js";
import { Nuvola } from "../nuvola.js";
import { porta as scorriA } from "../movimento.js";
import { RiquadroCostanza } from "./costanza.js";
import { giornoNut, titoloGiorno, vociAltro, pastoDellOra, righeSette } from "./nutrizione-comune.js";
import { riquadriNut, RiquadroGiorno, RiquadroAcqua, RiquadroDigiuno, RiquadroPeso, RiquadroSette } from "./nutrizione-riquadri.js";
import { RiquadroPasti } from "./nutrizione-pasti.js";
import { Alimenti } from "./nutrizione-alimenti.js";
import { Ricette } from "./nutrizione-ricette.js";
import { Piano } from "./nutrizione-piano.js";
import { Spesa, Credenza } from "./nutrizione-credenza.js";
import { Obiettivi } from "./nutrizione-obiettivi.js";
import { Passi } from "./nutrizione-passi.js";
import { TotaliGiorni, TotaliEsercizi } from "./totali.js";
import { Calendario } from "../calendario.js";

const vaiAl = (d) => { nav.giorno = distanza(oggi(), d); notifica(); };
const nomeSette = (sett) => { const fine = sett?.days?.at(-1)?.date ?? oggi(); return fine === oggi() ? s("Ultimi 7 giorni") : f("7 giorni fino al %@", dataMedia(fine)); };

function Casa() {
  const giorno = giornoNut(), sett = get("nutrition.week", { date: nav.giorno < -6 ? giorno : oggi() }), ws = riquadriNut(sett?.goal), via = nascosti(disposizioni.di("nutrition", ws), ws).map((w) => w.id);
  const [fuori, setFuori] = useState(null), [chiesto, setChiesto] = useState(null), [stretta, setStretta] = useState(false), [minima, setMinima] = useState(false), [calendario, setCalendario] = useState(false), radice = useRef();
  const nome = (id) => (id === "sette" ? nomeSette(sett) : s({ oggi: "Calorie e macro", pasti: "Pasti", acqua: "Acqua", digiuno: "Digiuno", peso: "Peso", costanza: "Costanza" }[id]));
  const strato = () => radice.current?.closest(".strato") ?? radice.current, porta = (id) => requestAnimationFrame(() => scorriA(strato()?.querySelector(`.posto[data-id="${id}"]`)));
  useEffect(() => { const e = strato(), m = () => { setStretta(e.clientWidth > 0 && e.clientWidth < 1130); setMinima(e.clientWidth > 0 && e.clientWidth < 900); }, o = new ResizeObserver(m); m(); o.observe(e); return () => o.disconnect(); }, []);
  useEffect(() => { if (fuori && !via.includes(fuori)) setFuori(null); }, [via.join()]);
  // Da Oggi, da «Registra» o dalla ricerca: un pasto preciso, oppure quello proposto dall'ora. Un riquadro nascosto compare in cima finché serve.
  const vedi = (id, poi) => { if (via.includes(id)) { setFuori(id); if (poi) setTimeout(poi, 120); } else { porta(id); poi?.(); } };
  useRichiesta({ meal: (p) => vedi("pasti", () => setChiesto({ pasto: p, cibo: false })), food: () => vedi("pasti", () => setChiesto({ pasto: pastoDellOra(adesso()), cibo: true })), acqua: () => vedi("acqua"), digiuno: () => vedi("digiuno") }, sett !== undefined);
  useEffect(() => { if (nav.richiesta?.tipo === "weight" && via.includes("peso")) setFuori("peso"); });
  const nascostiMiei = via.filter((id) => !ws.find((w) => w.id === id)?.extra), metti = nascostiMiei.map((id) => ({ testo: nome(id), fai: () => apertura.lascia(() => setFuori(id)) }));
  const tasto = (icona, testo, fai) => html`<${TastoTestata} icona=${icona} lato=${icona === "calendario-pieno" ? 17 : 21} classe=${icona === "calendario-pieno" ? "" : "freccia"} aria-label=${s(testo)} title=${s(testo)} onClick=${fai} />`, passo = (di) => { nav.giorno += di; notifica(); };
  // Chiuso dalla tastiera o scegliendo un giorno, il fuoco torna sul comando che lo ha aperto.
  const scelta = useRef(), chiudiCalendario = () => { setCalendario(false); scelta.current?.querySelector("button")?.focus({ preventScroll: true }); };
  const nascondi = () => apertura.lascia(() => setFuori(null));
  // Sotto 900 punti «Nascondi…» coprirebbe la data: sta nel menu.
  const coda = html`${fuori && !minima && html`<${TastoTestata} onClick=${nascondi}>${f("Nascondi %@", nome(fuori))}<//>`}${nav.giorno !== 0 && html`<${TastoTestata} icona="ritorna" lato=${19} onClick=${() => { nav.giorno = 0; notifica(); }}>Torna a oggi<//>`}
    <span class="tre-giorni">${tasto("left", "Giorno precedente", () => passo(-1))}<span class="menu" ref=${scelta}>${tasto("calendario-pieno", "Scegli un giorno", () => setCalendario(!calendario))}${calendario && html`<${Nuvola} classe="nuvola calendario-nuvola" chiudi=${() => setCalendario(false)}><${Calendario} giorno=${giorno} scegli=${(d) => { chiudiCalendario(); vaiAl(d); }} chiudi=${chiudiCalendario} /><//>`}</span>${tasto("right", "Giorno successivo", () => passo(1))}</span>
    <${MenuTestata} testo="Altro" voci=${[...vociAltro(), ...(fuori && minima ? [null, { testo: f("Nascondi %@", nome(fuori)), fai: nascondi }] : []), ...(stretta && metti.length ? [null, ...metti] : [])]} />${!stretta && metti.length > 0 && html`<${MenuTestata} testo="Nascosti" etichetta="Apri un riquadro nascosto" voci=${metti} />`}`;
  const contenuto = (id, c) => ({
    oggi: () => html`<${RiquadroGiorno} giorno=${get("nutrition.diary.day", { date: giorno })} titolo=${{ 0: s("Oggi"), "-1": s("Ieri"), 1: s("Domani") }[nav.giorno] ?? maiuscola(formatta(giorno, { weekday: c.dentro < 310 ? "short" : "long", day: "numeric" }))} eOggi=${nav.giorno === 0} c=${c} obiettivi=${() => nav.mostra("nutGoals")} />`,
    pasti: () => html`<${RiquadroPasti} giorno=${giorno} c=${c} chiesto=${chiesto} preso=${() => setChiesto(null)} dentro />`, acqua: () => html`<${RiquadroAcqua} giorno=${giorno} c=${c} />`, digiuno: () => html`<${RiquadroDigiuno} c=${c} />`, peso: () => html`<${RiquadroPeso} c=${c} ascolta />`,
    sette: () => html`<${RiquadroSette} sett=${sett} titolo=${nomeSette(sett)} scelto=${giorno} c=${c} apri=${(d) => { setFuori(null); vaiAl(d); }} />`, costanza: () => html`<${RiquadroCostanza} area="nutrition" cella=${c} apri=${(d) => { setFuori(null); vaiAl(d); }} />`,
  })[id]?.();
  return html`<span ref=${radice} hidden /><${PaginaBacheca} area="nutrition" titolo="Nutrizione" dettaglio=${titoloGiorno(stretta)} riquadri=${sett === undefined ? [] : ws} nome=${nome} chiesto=${fuori} coda=${coda} contenuto=${contenuto} />`;
}

export const PAGINE = { nutHome: Casa, nutFoods: Alimenti, nutSaved: Ricette, nutPlan: Piano, nutShopping: Spesa, nutPantry: Credenza, nutGoals: Obiettivi, nutSteps: Passi, nutTotals: TotaliGiorni, trainTotals: TotaliEsercizi };

// ── I riquadri di Nutrizione che si possono aggiungere a Oggi (mac/App/MacTodayCatalog.swift).
const extra = (id, nome, che, misure, disegna, se) => ({ id: "nut." + id, nome, che, area: "nutrition", se, riquadro: riquadro("nut." + id, misure, { extra: true }), disegna });
const apri = (d) => { nav.giorno = distanza(oggi(), d); nav.mostra("nutHome"); };
export const EXTRA = [
  extra("pasti", "Pasti", "I pasti di oggi, con il comando per aggiungere.", ["tall", "large"], (c) => html`<${RiquadroPasti} giorno=${oggi()} c=${c} />`),
  extra("acqua", "Acqua", "Quanto hai bevuto oggi, e i bicchieri da aggiungere.", ["small", "wide"], (c) => html`<${RiquadroAcqua} giorno=${oggi()} c=${c} />`),
  extra("digiuno", "Digiuno", "Da che ora a che ora mangi, e quanto manca.", ["small", "wide"], (c) => html`<${RiquadroDigiuno} c=${c} />`),
  extra("peso", "Peso", "L’ultimo peso e la sua linea.", ["small", "wide"], (c) => html`<${RiquadroPeso} c=${c} />`),
  extra("sette", "Ultimi 7 giorni", "Calorie e macro, un giorno accanto all’altro.", ["full"], (c) => { const w = get("nutrition.week", { date: oggi() }); return html`<${RiquadroSette} sett=${w} titolo=${nomeSette(w)} scelto=${oggi()} c=${c} apri=${apri} />`; }, () => righeSette(get("nutrition.week", { date: oggi() })?.goal).length > 0),
  extra("costanza", "Costanza in Nutrizione", "In quali giorni hai registrato qualcosa.", ["full", "tall"], (c) => html`<${RiquadroCostanza} area="nutrition" cella=${c} apri=${apri} />`),
];
