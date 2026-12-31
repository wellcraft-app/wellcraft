// Allenamento: Panoramica, Cardio, Altri sport, Mobilità, Timer, Storico, Misure del corpo. Ogni pagina sta in un file suo (attivita-*.js, timer.js);
// qui la Panoramica (mac/App/MacTrainingPage.swift), l'elenco delle pagine e i riquadri per Oggi (mac/App/MacTodayCatalog.swift).
import { html, useState } from "../terze/preact-htm.js";
import { get, scrivi } from "../nucleo.js";
import { nav, PARTI, parteAccesa, sportAcceso } from "../nav.js";
import { s, f, iniziali } from "../lingua.js";
import { oggi, sposta, durata, maiuscola, quanti } from "../formati.js";
import { Riquadro, Tasto, Filo, Apribile } from "../componenti.js";
import { riquadro } from "../griglia.js";
import { PaginaBacheca } from "../bacheca.js";
import { Costanza } from "./costanza.js";
import { storia, righeDi, partiAccese, lontano, nomeSport, quando, giornoNome, GraficoSettimane, AltroMenu } from "./attivita-comune.js";
import { SceltaParti } from "./attivita-scelte.js";
import { Registra } from "./attivita-registra.js";
import { nomePiano } from "./attivita-piani.js";
import { Cardio, AltriSport, Settimana, PianoCorsa, AndamentoSolo } from "./attivita-cardio.js";

import { Intervalli, UltimeFatte } from "./attivita-intervalli.js";
import { Mobilita } from "./attivita-mobilita.js";
import { Storico } from "./attivita-storico.js";
import { Misure } from "./attivita-misure.js";

const RIQUADRO_SETTIMANA = "Settimana e costanza", parteDi = (id) => PARTI.find((p) => "parte-" + p[0] === id);
function Panoramica() {
  const [registra, setRegistra] = useState(null);
  const ws = [...partiAccese().map((p) => riquadro("parte-" + p[0], ["small"])), riquadro("settimana", ["small", "full"], { start: "full" })];
  return html`<${PaginaBacheca} area="training" titolo="Allenamento" luogo="training" riquadri=${ws} nome=${(id) => s(parteDi(id)?.[1] ?? RIQUADRO_SETTIMANA)} scelte=${html`<${SceltaParti} />`} max=${2} coda=${html`<${AltroMenu} />`}
    contenuto=${(id, c) => (id === "settimana" ? html`<${SettimanaCostanza} c=${c} />` : parteDi(id) && html`<${ParteApribile} parte=${parteDi(id)} c=${c} aperto=${registra} apri=${setRegistra} />`)} />`;
}
/** Un riquadro di una parte, con «Registra» che si apre al suo posto. */
const ParteApribile = ({ parte: p, c, aperto, apri }) => html`<${Apribile} aperto=${aperto === p[0] ? { id: p[0] } : null} titolo=${p[1]} chiudi=${() => apri(null)} pannello=${() => html`<${Registra} voce=${null} parte=${p[0]} />`} nudo><${Parte} parte=${p} c=${c} registra=${() => apri(p[0])} /><//>`;

/** Che cosa viene dopo, come va, il comando e il grafico delle ultime settimane. */
function Parte({ parte: [id, titolo, icona, vista], c, registra }) {
  const { sett, da, tutte } = storia(), righe = righeDi(tutte, id), x = fatti(id, titolo, sett, righe, registra), larga = c.dentro > 520;
  const grafico = da && tutte !== undefined && html`<${GraficoSettimane} righe=${righe} da=${da} carico=${id === "strength"} />`;
  return html`<${Riquadro} icona=${icona} titolo=${titolo} area="training" azione=${["Apri", `${s("Apri")} ${s(titolo)}`, () => nav.mostra(vista)]}>${x && html`<div class=${"parte" + (larga ? " larga" : "")}>
    <div><b class=${"nome-parte" + (larga ? " grande" : "")} title=${x.nome}>${x.nome}</b>${x.dettaglio && html`<small title=${x.dettaglio}>${x.dettaglio}</small>`}<small>${x.come}</small>${!larga && html`<div class="grafico-parte">${grafico}</div>`}<span class="spazio" />
      <${Tasto} tipo="primario" aria-label=${x.detto} onClick=${x.fai}>${x.tasto}<//></div>${larga && html`<div style=${{ width: Math.min(420, c.dentro * 0.5) + "px" }}>${grafico}</div>`}</div>`}<//>`;
}
function fatti(id, titolo, sett, righe, registra) {
  const attiva = id === "strength" ? get("training.workout.active") : null, segue = id === "strength" ? get("training.next") : null, schede = id === "strength" ? get("training.programs.list") : null, piano = id === "cardio" ? get("plans.next", { area: "cardio", date: oggi() }) : null, giorni = id === "mobility" ? get("training.stretch.consistency", { date: oggi() }) : null;
  if (!sett || [attiva, segue, schede, piano, giorni].includes(undefined)) return null;
  const ora = righe.filter((x) => x.started_at >= sett.from), u = righe[0], q = u ? quando(u.started_at) : "";
  const semplice = !ora.length ? s("Niente questa settimana") : `${quanti(ora.length, "1 volta questa settimana", "%lld volte questa settimana")} · ${durata(ora.reduce((t, x) => t + (x.duration_s ?? 0), 0))}`;
  const passata = (tasto, fai) => {
    const x = { nome: s("Ancora niente di registrato"), come: semplice, tasto, detto: `${s(tasto)}, ${s(titolo)}`, fai }; if (!u) return x;
    // «Corsa, Giro al parco»: il tipo davanti, se il nome non lo dice già.
    const nome = s(u.name), tipo = id === "cardio" ? nomeSport(u) : null, chi = tipo && !nome.toLowerCase().includes(tipo.toLowerCase()) ? `${tipo}, ${nome}` : nome;
    return { ...x, nome: f("L’ultima: %@", chi), dettaglio: [maiuscola(q), u.distance_m > 0 && lontano(u.distance_m, u.sport), durata(u.duration_s ?? 0)].filter(Boolean).join(" · ") };
  };
  if (id === "strength") {
    const fatte = sett.strength_sessions ?? 0, come = sett.planned > 0 ? f("%lld di %lld sedute questa settimana", fatte, sett.planned) : quanti(fatte, "1 seduta questa settimana", "%lld sedute questa settimana"), libera = s("Seduta libera");
    if (attiva) return { nome: s(attiva.name), dettaglio: f("In corso: %lld serie fatte su %lld", attiva.sets_done ?? 0, attiva.sets_total ?? 0), come, tasto: "Riprendi", detto: `${s("Riprendi")}, ${s(attiva.name)}`, fai: () => nav.chiedi("resume") };
    if (segue?.day?.id == null) return !schede?.length ? { nome: s("Non hai ancora una scheda"), dettaglio: s("Con una scheda qui trovi ogni volta la seduta da fare."), come, tasto: "Crea una scheda", detto: s("Crea una scheda"), fai: () => nav.chiedi("nuovaScheda") }
      : { nome: s("Nessuna scheda attiva"), dettaglio: s("Scegline una dal cruscotto, o allenati senza."), come, tasto: "Seduta libera", detto: libera, fai: async () => (await scrivi("training.workout.start", { name: libera })) && nav.chiedi("resume") };
    const g = segue.day, nome = s(g.name), quante = g.exercises?.length ?? 0;
    return { nome: f("Prossima: %@", nome), dettaglio: [quante > 0 && f("%lld esercizi", quante), g.estimated_min > 0 && f("circa %lld minuti", g.estimated_min)].filter(Boolean).join(" · "), come, tasto: "Inizia seduta", detto: `${s("Inizia seduta")}, ${nome}`, fai: () => nav.chiedi("session", g.id) };
  }
  if (id === "cardio") return { ...passata("Registra", registra), ...(piano?.session ? { nome: f("Prossima: %@", nomePiano(piano.session)), dettaglio: u ? f("L’ultima attività: %@, %@", s(u.name), q) : "" } : {}), detto: s("Registra cardio") };
  if (id === "sports") return passata("Registra", registra);
  if (id === "intervals") return passata("Scegli un timer", () => nav.mostra("trainIntervals"));
  return { ...passata("Scegli una sequenza", () => nav.mostra("trainMobility")), come: f("%lld giorni negli ultimi 28", giorni?.days_28 ?? 0) };
}

function SettimanaCostanza({ c }) {
  const { sett, tutte } = storia(); if (!sett || !tutte) return html`<${Riquadro} icona="calendar" titolo=${RIQUADRO_SETTIMANA} area="training" />`;
  const giorni = [0, 1, 2, 3, 4, 5, 6].map((i) => sposta(sett.from, i)), fatte = [...tutte].sort((a, b) => (a.started_at < b.started_at ? -1 : 1)), nomi = giorni.map((g) => fatte.filter((x) => x.started_at.startsWith(g)).map((x) => s(x.name))), q = sett.sessions ?? 0;
  const spente = PARTI.filter((p) => !parteAccesa(p[0]) && tutte.some((x) => x.area === p[0])).map((p) => s(p[1])), detto = giorni.map((g, i) => nomi[i].length && `${giornoNome(g)}: ${nomi[i].join(", ")}`).filter(Boolean).join("; ");
  const strip = html`<div class="sette-giorni"><div role="img" aria-label=${`${s("Giorni della settimana")}: ${detto || s("Niente questa settimana")}`}>${giorni.map((g, i) => html`<span key=${g} class=${(nomi[i].length ? "si" : "") + (g === oggi() ? " ora" : "")} title=${nomi[i].join(", ") || null}><small>${iniziali[i]}</small><i>${+g.slice(8)}</i></span>`)}</div>
    <small>${!q ? s("Niente questa settimana") : `${quanti(q, "1 attività questa settimana", "%lld attività questa settimana")} · ${durata(sett.duration_s ?? 0)}`}${spente.length > 0 && ". " + f("I giorni contano anche ciò che hai spento: %@.", spente.join(", "))}</small></div>`;
  const largo = c.dentro >= 400;
  return html`<${Riquadro} icona="calendar" titolo=${RIQUADRO_SETTIMANA} area="training">${c.span !== "full" ? strip : c.dentro > 980 ? html`<div class="settimana-costanza">${strip}<${Costanza} area="training" forma="strip" /></div>` : html`<div class=${"settimana-costanza in-pila" + (largo ? "" : " stretta")}>${strip}<${Filo} /><${Costanza} area="training" forma=${largo ? "strip" : "quarter"} impilati=${!largo} /></div>`}<//>`;
}

export const PAGINE = { trainHome: Panoramica, trainCardio: Cardio, trainSports: AltriSport, trainMobility: Mobilita, trainIntervals: Intervalli, trainHistory: Storico, trainMeasures: Misure };

// ── I riquadri per Oggi
/** Una parte in Oggi: «Registra» si apre lì, non nell'anteprima del catalogo. */
function ParteInOggi({ parte, c, anteprima }) { const [su, set] = useState(null); return anteprima ? html`<${Parte} parte=${parte} c=${c} registra=${() => {}} />` : html`<${ParteApribile} parte=${parte} c=${c} aperto=${su} apri=${set} />`; }
const cardio = () => parteAccesa("cardio"), voce = (id, nome, che, misure, disegna, se, start) => ({ id: "train." + id, nome, che, area: "training", se, riquadro: riquadro("train." + id, misure, { extra: true, ...(start ? { start } : {}) }), disegna });
export const EXTRA = [
  ...PARTI.map((p) => voce("parte." + p[0], p[1], "La prossima cosa da fare, la settimana e il comando per registrare.", ["small"], (c, anteprima) => html`<${ParteInOggi} parte=${p} c=${c} anteprima=${anteprima} />`, () => parteAccesa(p[0]))),
  voce("settimana", RIQUADRO_SETTIMANA, "Che cosa hai fatto, giorno per giorno.", ["small", "full"], (c) => html`<${SettimanaCostanza} c=${c} />`, null, "full"),
  voce("cardio", "Settimana di cardio", "Volte, tempo e distanza, sport per sport.", ["wide"], (c) => html`<${Settimana} parte="cardio" c=${c} />`, cardio),
  voce("passo", "Andamento del cardio", "Distanza, tempo o passo nel periodo che scegli.", ["large"], (c) => html`<${AndamentoSolo} c=${c} />`, cardio),
  voce("corsa", "Piano di corsa", "Le uscite del piano, dalla prossima.", ["small"], () => html`<${PianoCorsa} tutto=${() => nav.mostra("trainCardio")} />`, () => cardio() && sportAcceso("run")),
  voce("mobilita", "Mobilità, le ultime volte", "Le sequenze fatte, dalla più recente.", ["small"], (c) => html`<${UltimeFatte} parte="mobility" titolo="Mobilità, le ultime volte" c=${c} />`, () => parteAccesa("mobility")),
];
