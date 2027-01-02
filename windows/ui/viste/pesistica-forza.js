// Pesistica (mac/App/MacStrength.swift, MacTrainingTiles.swift): la prossima seduta, la programmazione che si segue, «Genera», poi le statistiche e la palestra.
import { html, useRef, useState } from "../terze/preact-htm.js";
import { get, scrivi, impostazione, ricordo, notifica, erroreDi, aggiorna } from "../nucleo.js";
import { nav, useRichiesta } from "../nav.js";
import { s, f, specie } from "../lingua.js";
import { oggi, sposta, lunedi, durata, n, quanti } from "../formati.js";
import { Riquadro, Tasto, Icona, Glifo, Menu, Segmenti, Vuoto, Apribile, useLarga } from "../componenti.js";
import { riquadro, aggiungi, nascosti } from "../griglia.js";
import { SceltaParti } from "./attivita-scelte.js";
import { PaginaBacheca, TastoTestata, disposizioni } from "../bacheca.js";
import { Figura, Corpo } from "../figura.js";
import { useDisegno, Presenza, useCambio } from "../movimento.js";
import { rigaEsercizio, ultimaVolta, ScegliSeduta } from "./oggi.js";
import { PlanHead, PlanFoot, PlanGenera, generaPrima } from "./attivita-piani.js";
import { GraficoSettimane, AltroMenu, righeDi, SETTIMANE } from "./attivita-comune.js";
import { quandoFatta, nomeEsercizio, volte, misureDi, MISURE, PERIODI, daGiorni, RigaEsercizio, GraficoEsercizio, TastoPeso, FoglioPeso, FoglioPalestra, attrezzo, mostraDischi, dischiSalvati, altoTesto } from "./pesistica-comune.js";

const PAGINA = "training.strength";
const NOMI = { seduta: "Prossima seduta", programma: "Programmazione attiva", genera: "Nuova programmazione", muscoli: "Muscoli allenati", esercizi: "I tuoi esercizi", settimana: "Settimana di forza", palestra: "La mia palestra" };
const RIQUADRI = [riquadro("seduta", ["tall", "large"], { start: "large", top: true }), riquadro("programma", ["tall"], { top: true }), riquadro("genera", ["full"], { top: true }), riquadro("muscoli", ["tall", "large"]), riquadro("esercizi", ["tall", "large"], { start: "large" }), riquadro("settimana", ["small"]), riquadro("palestra", ["small"])];
/** Quante righe con il filo in mezzo stanno in `posto`. */
const quante = (posto, alta) => Math.max(0, Math.floor((posto + 1) / (alta + 1)));
export const apriScheda = (id) => nav.chiedi("scheda", id);
const righeSeduta = (pre) => { const l = (pre?.exercises ?? []).map((e) => ({ e, r: rigaEsercizio(e, ultimaVolta(e.exercise_id)) })), passate = l.some((x) => !x.r.mai); return { passate, righe: l.map(({ r }) => ({ nome: r.nome, vale: `${r.serie} × ${r.rip}${passate ? ` · ${r.ult}` : ""}` })) }; };

export function Forza() {
  const [guardata, setGuardata] = useState(null), [foglio, setFoglio] = useState(null);
  const att = get("training.workout.active"), prox = get("training.next"), prog = prox ? get("training.programs.get", { id: prox.program_id }) : null, sett = get("training.history.week", { date: oggi() });
  const allena = (prog?.days ?? []).filter((d) => d.kind !== "rest").map((d) => d.id), voluta = guardata !== null && allena.includes(guardata) ? guardata : prox?.day?.id ?? null;
  // Finché l'anteprima della seduta scelta non è letta resta quella di prima: un riquadro mezzo vuoto farebbe cambiare incastro alla bacheca.
  const tenuta = useRef(null), letta = voluta === null || get("training.workout.preview", { program_day_id: voluta }) !== undefined;
  if (letta || !allena.includes(tenuta.current) || erroreDi("training.workout.preview", { program_day_id: voluta })) tenuta.current = voluta;
  const mostrata = tenuta.current;
  const giornoPre = att ? att.program_day_id ?? mostrata : mostrata, pre = giornoPre ? get("training.workout.preview", { program_day_id: giornoPre }) : null;
  // Le sedute di forza di questo mese e del precedente: bastano per dire quando si sono fatte quelle del giro.
  const forza = [oggi(), sposta(oggi(), -+oggi().slice(8))].flatMap((d) => get("training.history.list", { kind: "strength", month: d.slice(0, 7) }) ?? []);
  const fatte = new Set(prox?.done_ids ?? []), giorni = (prog?.days ?? []).map((d) => {
    const fatta = fatte.has(d.id), quando = fatta && forza.find((x) => x.program_day_id === d.id)?.started_at;
    return { id: d.id, nome: s(d.name), quando: quando ? quandoFatta(quando) : d.id === att?.program_day_id ? s("in corso") : d.id === prox?.day?.id ? s("prossima") : "", fatta, riposo: d.kind === "rest", su: d.id === mostrata && guardata !== null };
  });
  const cicli = pre?.periodized ? prox?.cycles ?? 1 : 1, scegli = (id) => setGuardata(id === prox?.day?.id ? null : id), chiudi = () => setFoglio(null);
  const riquadri = generaPrima(RIQUADRI, prox === null), nasc = new Set(nascosti(disposizioni.di(PAGINA, riquadri), riquadri).map((w) => w.id));
  // Solo se è nascosto: rimetterlo quando c'è già lo sposterebbe in fondo.
  useRichiesta({ palestra: () => { if (nasc.has("palestra")) disposizioni.cambia(PAGINA, riquadri, (l) => aggiungi(l, "palestra")); setFoglio({ id: "palestra" }); } });
  const libera = async () => { if (await scrivi("training.workout.start", { name: s("Seduta libera") })) nav.chiedi("resume"); };
  // La seduta che si guarda diventa la prossima, per una volta; quella del giro toglie la scelta fatta prima.
  const promuovi = async () => { if (await scrivi("training.next.choose", mostrata === prox.turn?.id ? {} : { program_day_id: mostrata })) setGuardata(null); };
  const uno = {
    seduta: (c) => html`<${Seduta} ...${{ att, prox, pre, giorno: mostrata, forza, sett, c, libera, promuovi, scegli, sottinteso: nasc.has("settimana") }} giorni=${c.span === "large" ? giorni.filter((d) => !d.riposo) : []} indietro=${() => setGuardata(null)} tutte=${() => setFoglio({ id: "seduta", che: "lista" })} altra=${allena.length > 1 && (() => setFoglio({ id: "seduta", che: "scegli" }))} />`,
    programma: (c) => html`<${Programma} giorni=${giorni} attuale=${mostrata} settimana=${prox?.week ?? 1} cicli=${cicli} c=${c} scegli=${scegli} tutto=${() => setFoglio({ id: "programma" })} modifica=${() => apriScheda(prog?.id ?? (get("training.programs.list") ?? []).find((p) => p.active)?.id)} />`,
    genera: (c) => html`<${PlanGenera} area="strength" c=${c} genera=${() => nav.chiedi("nuovaScheda", "guida")} />`,
    muscoli: (c) => html`<${Muscoli} c=${c} tutto=${() => setFoglio({ id: "muscoli" })} />`,
    esercizi: (c) => html`<${Esercizi} c=${c} peso=${(id) => setFoglio({ id: "esercizi", dato: id })} />`,
    palestra: (c) => html`<${Palestra} c=${c} apri=${() => setFoglio({ id: "palestra" })} />`,
    settimana: (c) => html`<${SettimanaForza} sett=${sett} c=${c} />`,
  };
  const pannello = {
    seduta: (x) => (x.che === "scegli" ? html`<${FoglioLista} titolo=${s("Prossima seduta")} chiudi=${chiudi}><${ScegliSeduta} prox=${prox} fatto=${() => { setGuardata(null); chiudi(); }} /><//>` : html`<${FoglioLista} titolo=${s(pre?.name)} chiudi=${chiudi}><${TabellaSeduta} pre=${pre} /><//>`),
    programma: () => html`<${FoglioLista} titolo=${s(prog?.name)} chiudi=${chiudi}><${StrisciaSettimane} settimana=${prox?.week ?? 1} cicli=${cicli} fatte=${giorni.filter((d) => !d.riposo && d.fatta).length} tutte=${allena.length} /><${ListaGiorni} giorni=${giorni} scegli=${(id) => { chiudi(); scegli(id); }} /><//>`,
    muscoli: () => html`<${FoglioMuscoli} chiudi=${chiudi} />`, esercizi: (x) => html`<${FoglioPeso} esercizio=${x.dato} chiudi=${chiudi} />`, palestra: () => html`<${FoglioPalestra} chiudi=${chiudi} />`,
  };
  return html`<${PaginaBacheca} area="training" pagina=${PAGINA} titolo="Allenamento" luogo="training" riquadri=${riquadri} nome=${(id) => s(NOMI[id] ?? id)} scelte=${html`<${SceltaParti} />`} coda=${html`<${TastoTestata} onClick=${() => nav.mostra("trainPrograms")}>Schede<//><${TastoTestata} onClick=${() => nav.mostra("trainLibrary")}>Esercizi<//><${AltroMenu} />`}
    contenuto=${(id, c) => html`<${Apribile} aperto=${foglio?.id === id ? foglio : null} titolo=${NOMI[id]} chiudi=${chiudi} pannello=${pannello[id] ?? (() => null)}>${uno[id](c)}<//>`} />`;
}

// ── Seduta
/** Con le righe alte 32 ne stanno cinque nel formato Alto, come nel disegno. */
const STRETTA = 32, PIEDE = 28, ULTIMA = 18;
function Seduta({ att, prox, pre, giorno, forza, sett, c, giorni, libera, promuovi, scegli, sottinteso, indietro, tutte, altra }) {
  const schede = prox === null && att === null ? get("training.programs.list") : null, spostata = att === null && prox && giorno !== prox.day?.id;
  const azione = spostata ? (giorni.length ? ["Rendila la prossima", "Rendila la prossima", promuovi] : ["Torna alla prossima", "Torna alla prossima", indietro]) : att === null && prox && altra ? ["Scegli un’altra", "Scegli un’altra seduta", altra] : null;
  const guasto = erroreDi("training.programs.list");
  let x = null;
  if (att) {
    const nome = s(att.name), esercizi = att.exercises ?? [], piano = att.program_day_id && pre?.exercises?.length;
    x = { nome, dettaglio: f("La seduta è in corso: %lld serie fatte su %lld", att.sets_done ?? 0, att.sets_total ?? 0), note: [], tasto: "Riprendi", fai: () => nav.chiedi("resume"), primo: piano ? pre.exercises[0] : esercizi[0], altre: piano };
    // Una seduta libera non ha una scheda da mostrare: gli esercizi scelti, con le serie fatte.
    Object.assign(x, piano ? righeSeduta(pre) : { righe: esercizi.map((e) => { const l = (e.sets ?? []).filter((q) => q.set_type !== "warmup"); return { nome: s(e.name), vale: `${l.filter((q) => q.done).length} / ${l.length}` }; }) });
  } else if (prox) {
    const nome = s(pre?.name ?? ""), sua = giorno === prox.day?.id, minuti = pre?.estimated_min ?? 0, oggiFatta = forza.find((q) => q.started_at?.startsWith(oggi()));
    x = { nome, dettaglio: [minuti > 0 && f("Circa %lld minuti", minuti), pre?.deload && s("settimana di scarico")].filter(Boolean).join(" · "), note: [], tasto: "Inizia seduta", fai: () => nav.chiedi("session", giorno), primo: pre?.exercises?.[0], altre: true, libera: true, ...righeSeduta(pre) };
    if (!sua) x.note = [s("Non è la prossima seduta: l’ordine della scheda non cambia.")]; else if (oggiFatta) x.note = [f("Oggi hai già fatto %@. Questa è la prossima.", s(oggiFatta.name))]; else if (sottinteso && sett?.planned > 0 && (sett.strength_sessions ?? 0) >= sett.planned) x.note = [s("Da lunedì hai già fatto tutte le sedute previste in una settimana.")];
    if (sua && prox.rest_first) x.riposo = prox.rest_first;
    x.vuota = pre !== undefined && !x.righe.length;
  } else if (schede) {
    const ora = schede.find((p) => p.active), che = s("Con una scheda qui trovi ogni volta la seduta da fare.");
    x = { righe: [], note: [], libera: true, ...(ora ? { nome: s("La scheda è ancora vuota"), dettaglio: f("«%@» non ha ancora giorni con esercizi.", s(ora.name)), tasto: "Modifica scheda", fai: () => apriScheda(ora.id) } : schede.length ? { nome: s("Nessuna scheda attiva"), dettaglio: che, tasto: "Scegli una scheda", fai: () => nav.mostra("trainPrograms") } : { nome: s("Non hai ancora una scheda"), dettaglio: che, tasto: "Crea una scheda", fai: () => nav.chiedi("nuovaScheda") }) };
  }
  return html`<${Riquadro} icona="train" titolo=${att ? "In corso" : spostata ? "Seduta" : "Prossima seduta"} area="training" azione=${azione}>
    ${!x && guasto ? html`<${Vuoto} azione=${["Riprova", aggiorna]}>Non sono riuscito a leggere la scheda.<//>` : x && html`<div class="prossima-forza">
      ${prox && !att && giorni.length > 1 && html`<div class="capsule">${giorni.map((d) => { const su = d.id === giorno; return html`<button type="button" key=${d.id} class=${su ? "su" : ""} aria-pressed=${su} aria-label=${f("Mostra %@", d.nome)} aria-description=${[s(d.fatta ? "fatta" : "da fare"), d.quando].filter(Boolean).join(", ")} onClick=${() => !su && scegli(d.id)}>${d.fatta && html`<${Icona} nome="tick" lato=${14} />`}<span>${d.nome}</span></button>`; })}</div>`}
      <${Disposta} x=${x} c=${c} meno=${prox && !att && giorni.length > 1 ? 44 : 0} libera=${libera} tutte=${tutte} /></div>`}<//>`;
}
function Disposta({ x, c, libera, tutte }) {
  const largo = c.dentro > 560 && x.righe.length > 0, figura = (w, h) => html`<${Figura} nome=${x.primo.name} muscolo=${x.primo.muscle} largo=${w} alto=${h} />`;
  const testoRiposo = x.riposo && f("Nella scheda prima c’è un riposo: %@.", s(x.riposo.name));
  const parole = html`<div class="parole"><b class="grande" title=${x.nome}>${x.nome}</b>${x.dettaglio && html`<small>${x.dettaglio}</small>`}</div>`;
  const sotto = html`${x.note.map((t) => html`<small class="nota-seduta">${t}</small>`)}${x.riposo && html`<div class="nota-seduta"><small>${testoRiposo}</small><${Tasto} tipo="collega" onClick=${() => scrivi("training.rest.done", { program_day_id: x.riposo.id })}>Segna il riposo fatto<//></div>`}`;
  const tasti = html`<div class="tasti-seduta"><${Tasto} tipo="primario" alto etichetta=${`${s(x.tasto)}${x.righe.length ? ", " + x.nome : ""}`} onClick=${x.fai}>${x.tasto}<//>${x.libera && html`<${Tasto} tipo="collega" onClick=${libera}>Seduta libera<//>`}</div>`;
  const lista = (posto) => {
    if (x.passate) posto -= ULTIMA;
    const q = quante(posto, STRETTA) >= x.righe.length ? x.righe.length : quante(x.altre ? posto - PIEDE : posto, STRETTA), resto = x.righe.length - q;
    return html`<div class="lista-seduta">${q > 0 && html`${x.passate && html`<small class="ultima-volta" aria-hidden="true">${s("ultima volta")}</small>`}<ul class="righe strette">${x.righe.slice(0, q).map((r) => html`<li><b title=${r.nome}>${r.nome}</b><small>${r.vale}</small></li>`)}</ul>`}${resto > 0 && x.altre && html`<${Tasto} tipo="collega" onClick=${tutte}>${f("Mostra altri %lld", resto)}<//>`}</div>`;
  };
  if (largo) return html`<div class="seduta-larga"><div><${FiguraPiena} e=${x.primo} />${parole}${sotto}${tasti}</div>${lista(c.interno)}</div>`;
  // Un nome lungo prende tutta la larghezza al posto della figura.
  const w = c.dentro, disegnata = x.primo && altoTesto(x.nome, 22, 600, w - 110, 9) < 60, fianco = disegnata ? w - 110 : w;
  const usato = Math.max(disegnata ? 80 : 0, altoTesto(x.nome, 22, 600, fianco) + altoTesto(x.dettaglio, 13, 400, fianco) + 3) + x.note.reduce((t, q) => t + altoTesto(q, 13, 400, w) + 8, 0) + (x.riposo ? altoTesto(testoRiposo, 13, 400, w) + 34 : 0) + 64;
  return html`<div class="seduta-stretta"><div class="testa-seduta">${disegnata && html`<span class="figura-riquadro">${figura(82, 70)}</span>`}${parole}</div>${sotto}${x.vuota && html`<${Vuoto}>Questo giorno non ha ancora esercizi.<//>`}${x.righe.length ? lista(c.interno - usato) : html`<span class="spazio" />`}${tasti}</div>`;
}
/** Il disegno riempie lo spazio che resta sopra il nome. */
function FiguraPiena({ e }) {
  const [d, w] = useLarga(), h = d.current?.clientHeight ?? 150;
  return html`<div class="figura-piena" ref=${d}>${w > 0 && e && html`<${Figura} nome=${e.name} muscolo=${e.muscle} largo=${w} alto=${Math.max(50, h - 10)} />`}</div>`;
}

// ── Scheda
function Programma({ giorni, attuale, settimana, cicli, c, scegli, tutto, modifica }) {
  // Le settimane del ciclo stanno nel foglio: qui solo a che punto si è. Dove non ci stanno tutti, i giorni intorno alla prossima.
  const colonne = c.dentro > 560 ? 2 : 1, testa = 86, elenco = get("training.programs.list"), piede = cicli > 1 || giorni.length > quante(c.interno - testa, 36) * colonne, detto = c.alto ? 44 : 0;
  const per = Math.max(1, quante(c.interno - testa - detto - (piede ? PIEDE : 0), 36)), massimo = per * colonne, da = Math.max(0, Math.min(Math.max(0, giorni.findIndex((d) => d.id === attuale)), giorni.length - massimo)), vedi = giorni.slice(da, da + massimo);
  return html`<${Riquadro} icona="doc" titolo="Programmazione attiva" area="training" azione=${elenco?.some((p) => p.active) && ["Modifica", "Modifica scheda", modifica]}><div class="programma">
    ${elenco && (elenco.length ? html`<${PlanHead} area="strength" lista=${elenco} />` : html`<${Vuoto}>Nessuna scheda. Generane una, o scrivila tu da «Schede».<//>`)}
    ${giorni.length > 0 && html`<div class="giorni-scheda" style=${{ maxHeight: Math.min(per, vedi.length) * 58.6 - 1 + detto + (piede ? PIEDE : 0) + "px" }}><div class="colonne-giorni">${Array.from({ length: Math.ceil(vedi.length / per) }, (_, k) => html`<ul>${vedi.slice(k * per, k * per + per).map((d) => { const riga = html`${d.fatta && html`<i class="tinta"><${Icona} nome="tick" lato=${16} /></i>`}<b>${d.nome}</b><small>${d.quando}</small>`; return html`<li key=${d.id} class=${(d.fatta || d.riposo ? "sub" : "") + (d.su ? " su" : "")}>${d.riposo ? html`<div>${riga}</div>` : html`<button type="button" title=${d.nome} aria-pressed=${d.su} aria-label=${f("Mostra %@", d.nome)} aria-description=${[s(d.fatta ? "fatta" : "da fare"), d.quando].filter(Boolean).join(", ")} onClick=${() => scegli(d.id)}>${riga}</button>`}</li>`; })}</ul>`)}</div>
      ${detto > 0 && html`<small class="spunte">${s("Le spunte seguono il giro della scheda, non la settimana: le sedute saltate restano le prossime.")}</small>`}
      ${piede && html`<div class="piede-scheda">${cicli > 1 && html`<small class="cifre">${f("Settimana %lld di %lld del ciclo", settimana, cicli)}</small>`}<${Tasto} tipo="collega" etichetta="Tutta la scheda" onClick=${tutto}>Vedi tutto<//></div>`}</div>`}<${PlanFoot} area="strength" /></div><//>`;
}
/** Un titolo, l'elenco intero e «Chiudi» (MacTrainingListSheet). */
export const FoglioLista = ({ titolo, chiudi, children }) => html`<div class="foglio-lista"><h2 class="grande">${titolo}</h2><div class="scheda-lista">${children}</div><footer><${Tasto} onClick=${chiudi}>Chiudi<//></footer></div>`;

/** Gli esercizi della seduta, con serie, ripetizioni e l'ultima volta. */
export const TabellaSeduta = ({ pre }) => html`<table class="tabella-seduta"><thead><tr><th>${s("Esercizio")}</th><th>${s("Serie")}</th><th>${s("Ripetizioni")}</th><th>${s("L’ultima volta")}</th></tr></thead><tbody>${(pre?.exercises ?? []).map((e, i) => { const r = rigaEsercizio(e, ultimaVolta(e.exercise_id)); return html`<tr key=${i}><th scope="row">${r.nome}</th><td>${r.serie}</td><td>${r.rip}</td><td>${r.ult}</td></tr>`; })}</tbody></table>`;
/** Le settimane del ciclo, con le sedute fatte su previste. Una settimana avanza solo quando le sue sedute ci sono tutte. */
const StrisciaSettimane = ({ settimana, cicli, fatte, tutte }) => html`<div class="settimane-ciclo">${cicli > 1 && html`<div aria-hidden="true">${Array.from({ length: cicli }, (_, i) => i + 1).map((w) => html`<i class=${w === settimana ? "ora" : w < settimana ? "passata" : ""}>${w > settimana ? w : `${w < settimana ? tutte : fatte}/${tutte}`}</i>`)}</div>`}<small>${cicli > 1 ? f("Settimana %lld di %lld del ciclo, sedute fatte su previste", settimana, cicli) : f("Sedute fatte: %lld di %lld", fatte, tutte)}</small></div>`;
const ListaGiorni = ({ giorni, scegli }) => html`<ul class="lista-giorni">${giorni.map((d) => { const riga = html`<i class=${d.riposo ? "niente" : d.fatta ? "fatta" : ""} aria-hidden="true">${d.fatta && html`<${Icona} nome="tick" lato=${14} />`}</i><b>${d.nome}</b><small>${d.quando}</small>`; return html`<li key=${d.id} class=${(d.fatta || d.riposo ? "sub" : "") + (d.su ? " su" : "")}>${d.riposo ? html`<div>${riga}</div>` : html`<button type="button" aria-pressed=${d.su} aria-label=${f("Mostra %@", d.nome)} aria-description=${[s(d.fatta ? "fatta" : "da fare"), d.quando].filter(Boolean).join(", ")} onClick=${() => scegli(d.id)}>${riga}</button>`}</li>`; })}</ul>`;

// ── Muscoli
const toni = (l) => Object.fromEntries(l.map((m) => [m.muscle, m.sets ? Math.min(.95, .2 + .065 * m.sets) : 0]));
const Mappa = ({ lista, largo }) => html`<div class="mappa-corpo" style=${{ width: largo + "px" }}><${Corpo} livelli=${toni(lista)} largo=${largo} alto=${largo * 1.08} etichetta=${s("Mappa del corpo, fronte e retro: più piena la tinta, più serie. I numeri sono nell'elenco.")} /><div aria-hidden="true"><small>${s("Fronte")}</small><small>${s("Retro")}</small></div></div>`;
function BarraSerie({ m, massimo, classe, children }) { return html`<li class=${classe}><div>${children}</div><${Striscia} q=${m.sets / massimo} /></li>`; }
function Striscia({ q }) { const [d, w] = useLarga(), [p, disegna] = useDisegno(d); return html`<div ref=${d} class=${"striscia" + disegna} aria-hidden="true"><i style=${{ width: Math.max(4, w * q * p) + "px" }} /></div>`; }
export function Muscoli({ c, tutto }) {
  const largo = c.dentro > 560, lista = get("training.muscles", { from: sposta(oggi(), -28), to: oggi() }), l = lista ?? [];
  // Accanto alla figura ci stanno tante righe quante l'altezza; sotto, quelle che le lasciano almeno 180 punti.
  const posto = c.interno - 22, q = Math.max(1, Math.floor((largo ? posto : posto - 180) / 36)), vedi = l.slice(0, q), figura = largo ? c.interno : posto - Math.max(1, vedi.length) * 36, mappa = Math.max(60, Math.min(largo ? 300 : c.dentro, (figura - 28) / 1.08)), massimo = Math.max(1, ...vedi.map((m) => m.sets));
  return html`<${Riquadro} icona="body" titolo="Muscoli allenati" area="training" azione=${["Dettagli", "Serie per muscolo", tutto]}>${lista && html`<div class=${"muscoli" + (largo ? " larga" : "")}><${Mappa} lista=${l} largo=${mappa} /><div><small class="periodo">${s("Ultime 4 settimane")}</small>${!l.length ? html`<p class="sub">${s("Nessuna serie nel periodo.")}</p>` : html`<ul>${vedi.map((m) => html`<${BarraSerie} key=${m.muscle} m=${m} massimo=${massimo}><span>${specie(m.muscle)}</span><b>${largo ? f("%lld serie · %@ a settimana", m.sets, n(m.per_week, 1)) : quanti(m.sets, "1 serie", "%lld serie")}</b><//>`)}</ul>`}</div></div>`}<//>`;
}
export function FoglioMuscoli({ chiudi }) {
  const [giorni, set] = useState(28), [d, w] = useLarga(), l = get("training.muscles", { from: sposta(oggi(), -giorni), to: oggi() }), massimo = Math.max(1, ...(l ?? []).map((m) => m.sets)), fianco = w >= 740;
  return html`<div class="foglio-muscoli area-training" ref=${d}><header><${Glifo} nome="body" /><h2>${s("Serie per muscolo")}</h2><${Tasto} tipo="collega" onClick=${chiudi}>Chiudi<//></header><div><${Segmenti} nome="Periodo" scelta=${giorni} cambia=${set} voci=${[[28, "4 settimane"], [84, "12 settimane"], [182, "6 mesi"]]} /></div>
    ${l && w > 0 && (!l.length ? html`<p class="sub">${s("Nessuna serie nel periodo.")}</p>` : html`<div class=${"muscoli-larghi" + (fianco ? "" : " in-colonna")}><${Mappa} lista=${l} largo=${fianco ? 340 : 280} /><ul>${l.map((m) => html`<${BarraSerie} key=${m.muscle} m=${m} massimo=${massimo}><span>${specie(m.muscle)}</span><small>${f("%lld serie · %@ a settimana", m.sets, n(m.per_week, 1))}</small><//>`)}</ul></div>`)}</div>`;
}

// ── I tuoi esercizi
const tieni = (k, v) => { ricordo.scrivi(k, String(v)); notifica(); };
export function Esercizi({ c, peso }) {
  const tanti = +(ricordo.leggi("desk.esercizi.quanti") ?? 5), giorni = +(ricordo.leggi("desk.esercizi.giorni") ?? 91), [scelto, setScelto] = useState(null), [misura, setMisura] = useState("load_kg");
  const lato = useRef(); useCambio(lato, scelto, "pop");
  const tutti = get("training.exercises.mine", daGiorni(giorni)), grande = c.span === "large", largo = grande && c.dentro > 620, piega = grande && !largo;
  const due = tanti === 5 && c.interno - 40 >= 230, riga = due ? 46 : 30, q = Math.min(tanti, Math.max(1, Math.floor((c.interno - 40) / riga))), lista = (tutti ?? []).slice(0, q), ora = lista.find((e) => e.id === scelto) ?? lista[0];
  const misure = (e) => misureDi(e), della = (e) => misure(e).find((m) => m[0] === misura) ?? misure(e)[0], menu = (e) => html`<${Menu} aria-label=${s("Misura")} valore=${della(e)[0]} cambia=${setMisura} voci=${misure(e)} />`;
  const vai = (e) => nav.chiedi("esercizio", e.id), dettagli = (e) => html`<${Tasto} tipo="collega" etichetta=${`${s("Dettagli")}, ${nomeEsercizio(e)}`} onClick=${() => vai(e)}>Dettagli<//>`;
  const premi = (e, aperta) => (piega ? setScelto(aperta ? -1 : e.id) : largo ? setScelto(e.id) : vai(e)), stanza = largo ? c.dentro * .52 : c.dentro;
  return html`<${Riquadro} icona="week" titolo="I tuoi esercizi" area="training" azione=${["Tutti gli esercizi", "Tutti gli esercizi", () => nav.mostra("trainExercises")]}>
    <div class="menu-esercizi"><${Menu} aria-label=${s("Quanti")} valore=${tanti} cambia=${(v) => tieni("desk.esercizi.quanti", v)} voci=${[[5, "I primi 5"], [10, "I primi 10"]]} /><${Menu} aria-label=${s("Periodo")} valore=${giorni} cambia=${(v) => tieni("desk.esercizi.giorni", v)} voci=${PERIODI} /><span class="spazio" />${largo && ora && misure(ora).length > 1 && menu(ora)}</div>
    ${tutti && (!lista.length ? html`<${Vuoto}>${giorni > 0 ? "Nessun esercizio fatto in questo periodo." : "Compaiono dopo la prima seduta, dal più eseguito."}<//>` : html`<div class="due-esercizi"><div style=${largo ? { width: stanza + 20 + "px" } : null}>${lista.map((e, i) => { const aperta = piega ? (scelto === null ? i === 0 : scelto === e.id) : undefined; return html`<div key=${e.id}><${RigaEsercizio} e=${e} su=${largo && e.id === ora.id} largo=${stanza} due=${due} aperta=${aperta} alta=${riga} onClick=${() => premi(e, aperta)} />
      ${piega && html`<${Presenza} su=${aperta} ritmo="pop"><div class="sotto-esercizio">${misure(e).length > 1 ? html`<div>${menu(e)}</div>` : html`<small>${s(della(e)[1])}</small>`}<${GraficoEsercizio} e=${e} m=${della(e)} poche alto=${190} /><div class="collegamenti colonna"><${TastoPeso} id=${e.id} fai=${peso} />${dettagli(e)}</div></div><//>`}</div>`; })}</div>
      ${largo && html`<div class="lato-esercizio"><small>${`${nomeEsercizio(ora)} · ${s(della(ora)[1])}`}</small><div ref=${lato}><${GraficoEsercizio} key=${ora.id + della(ora)[0]} e=${ora} m=${della(ora)} poche alto=${Math.max(120, lista.length * riga - 75)} /></div><div class="collegamenti">${dettagli(ora)}<${TastoPeso} id=${ora.id} fai=${peso} /></div></div>`}</div>`)}<//>`;
}

// ── Settimana e palestra
/** Sedute, volume e tempo della settimana. I chili sono solo della forza: non si sommano a nient'altro. */
export function SettimanaForza({ sett }) {
  const da = sposta(lunedi(oggi()), -7 * (SETTIMANE - 1)), q = sett?.strength_sessions ?? 0, mira = sett?.planned ?? 0, righe = righeDi(get("training.history.brief", { from: da }), "strength"), tempo = righe.filter((r) => sett && r.started_at.slice(0, 10) >= sett.from).reduce((t, r) => t + (r.duration_s ?? 0), 0);
  return html`<${Riquadro} icona="calendar" titolo="Settimana di forza" area="training">${sett && html`<div class="settimana-forza"><b class="titolo-riga cifre">${mira > 0 ? f("%lld di %lld sedute", q, mira) : quanti(q, "1 seduta", "%lld sedute")}</b><small>${q === 0 ? s("Niente questa settimana") : `${f("%@ kg di volume", n(sett.volume_kg))} · ${durata(tempo)}`}</small>${righe.length > 0 && html`<${GraficoSettimane} righe=${righe} da=${da} carico />`}</div>`}<//>`;
}
export function Palestra({ apri }) {
  const l = get("training.gym.list"), ci = (l ?? []).filter((g) => g.available).length;
  const riga = (nome, vale) => html`<li><small>${s(nome)}</small><b title=${vale}>${vale}</b></li>`;
  return html`<${Riquadro} icona="bench" titolo="La mia palestra" area="training" azione=${["Modifica", "Modifica la mia palestra", apri]}>${l && html`<ul class="palestra">${riga("Attrezzi", ci === l.length ? s("tutti") : f("%lld su %lld", ci, l.length))}${riga("Bilanciere", `${impostazione("training.bar_kg", "") || "20"} kg`)}${riga("Dischi", mostraDischi(dischiSalvati()))}${riga("Recupero", `${impostazione("training.rest_s", "") || "90"} s`)}</ul>`}<//>`;
}
export { attrezzo };
