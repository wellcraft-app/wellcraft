// Mobilità (MacMobilityPage in mac/App/DeskTimer.swift): la programmazione, le sequenze pronte e proprie, la guida posizione per posizione, i giorni.
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, leggi, erroreDi } from "../nucleo.js";
import { elimina } from "../annulla.js";
import { apertura } from "../apertura.js";
import { s, f } from "../lingua.js";
import { oggi } from "../formati.js";
import { Riquadro, Tasto, Apribile, Foglio } from "../componenti.js";
import { riquadro } from "../griglia.js";
import { PaginaBacheca, disposizioni } from "../bacheca.js";
import { FiguraStretching } from "../figura.js";
import { useDisegno } from "../movimento.js";
import { AltroMenu, FoglioElenco } from "./attivita-comune.js";
import { SceltaParti } from "./attivita-scelte.js";
import { PlanProssima, PlanAttiva, PlanGenera, PlanScegli, PlanSedute, sedutaDi, nomePiano, generaPrima, offriNato } from "./attivita-piani.js";
import { PlanEditor, vuota, daPiano } from "./attivita-editor.js";
import { Guida } from "./attivita-guida.js";
import { posizioni, nPosizioni, quantoDura, lati, Costruttore } from "./attivita-stretching.js";
import { UltimeFatte } from "./attivita-intervalli.js";
import { useTimer, TimerInCorso } from "./timer.js";

const NOMI = { prossima: "Prossima seduta", programma: "Programmazione attiva", genera: "Nuova programmazione", sequenze: "Sequenze", costanza: "Giorni di mobilità", fatte: "Ultime volte" };
const RIQUADRI = [riquadro("prossima", ["tall", "large"], { start: "large", top: true }), riquadro("programma", ["tall"], { top: true }), riquadro("genera", ["full"], { top: true }), riquadro("sequenze", ["large"]), riquadro("costanza", ["small"]), riquadro("fatte", ["small"])];
/** Le proprie, poi quelle pronte. Uguale posizione per posizione: basta la propria. Se cambia qualcosa restano tutte e due, e la propria ha il segno «Tua». */
function sequenze() {
  const cat = get("training.stretch.positions"), mie = get("training.stretch.list"), pronte = get("training.stretch.library"); if (!cat || !mie || !pronte) return [];
  const uguale = (x) => x.items.map((p) => `${p.key || p.name}|${p.seconds}|${lati(p)}`).join(), miei = mie.map((x) => ({ id: "mine-" + x.id, nome: x.name, riassunto: "", items: posizioni(x.items, cat), sequenza: x.id }));
  return [...miei, ...pronte.map((x) => ({ id: "lib-" + x.key, nome: s(x.name), riassunto: s(x.summary ?? ""), items: posizioni(x.items, cat), pronta: true })).filter((r) => !miei.some((m) => uguale(m) === uguale(r)))];
}
export function Mobilita() {
  const t = useTimer(), [foglio, setFoglio] = useState(null), [da, setDa] = useState("sequenze"), [scelta, setScelta] = useState(null), [guida, setGuida] = useState(false);
  const arg = { area: "mobility", date: oggi() }, piano = get("plans.next", arg), guasto = !!erroreDi("plans.next", arg), pagina = "training.mobility", w = piano === undefined ? [] : generaPrima(RIQUADRI, !guasto && piano === null), nascosti = w.length ? disposizioni.di(pagina, w).hidden : [];
  // Una seduta cominciata dal suo riquadro va avanti lì; se il riquadro è nascosto, fra le sequenze.
  const sopra = t.prevista && !nascosti.includes("prossima");
  const apri = (x, dove) => apertura.lascia(() => { setDa(dove); setFoglio(x); }), chiudi = () => setFoglio(null), scegli = (id) => setScelta(id === piano?.session?.id ? null : id);
  const inizia = async (x) => { if (!x) return apri({ id: "all" }, "prossima"); if (await t.segui(nomePiano(x), posizioni(x.items), x.id)) setScelta(null); };
  /** L'editor con ciò che risponde il nucleo: il programma stesso, o una copia da cambiare. Da una sequenza si resta nel riquadro da cui la si guardava. */
  const scrivi = async (cmd, a, qui) => { const j = await leggi(cmd, a); if (!j) return; const b = daPiano(j, cmd === "plans.get" ? a.id : null), x = { id: "write-" + b.k, che: "write", bozza: b }; if (qui) setFoglio(x); else apri(x, "programma"); };
  const nuova = (dove) => { const b = vuota("mobility"); apri({ id: "write-" + b.k, che: "write", bozza: b }, dove); }, guarda = (d, gia) => { const x = { id: "look-" + d.id, che: "look", d }; if (gia) setFoglio(x); else apri(x, "sequenze"); };
  const elenco = (gia) => html`<div class="sequenze">${sequenze().map((d) => html`<div key=${d.id}><button type="button" title=${d.riassunto || null} onClick=${() => guarda(d, gia)}>${d.items[0] && html`<${FiguraStretching} nome=${d.items[0].figure} zona=${d.items[0].zone} largo=${44} />`}<span><b><span class="tronca">${d.nome}</span>${!d.pronta && html`<em>${s("Tua")}</em>`}</b><small>${nPosizioni(d.items)}</small></span></button><${Tasto} disabled=${!!t.tipo} aria-label=${`${s("Inizia")}, ${d.nome}`} onClick=${() => { if (gia) chiudi(); t.segui(d.nome, d.items); }}>Inizia<//></div>`)}</div>`;
  const pannello = (x) => { switch (x.che ?? x.id) {
    case "look": return html`<${Sequenza} d=${x.d} occupato=${!!t.tipo} modifica=${() => setFoglio({ id: "build-" + x.d.id, che: "build", d: x.d })} inizia=${() => { chiudi(); t.segui(x.d.nome, x.d.items); }} base=${() => scrivi("plans.base", x.d.sequenza ? { source: "routine", id: x.d.sequenza } : { source: "ready", key: x.d.id.slice(4) }, true)} chiudi=${chiudi} />`;
    case "build": return html`<div class="dentro-costruttore"><${Costruttore} bozza=${x.d} chiudi=${chiudi} /></div>`;
    case "all": return html`<${FoglioElenco} titolo=${s("Sequenze")} chiudi=${chiudi}>${elenco(true)}<//>`;
    case "choose": return html`<${PlanScegli} piano=${piano} mostrata=${sedutaDi(piano, scelta)?.id} scegli=${(id) => { scegli(id); chiudi(); }} chiudi=${chiudi} />`;
    case "sessions": return html`<${FoglioElenco} titolo=${nomePiano(piano?.plan)} chiudi=${chiudi}><${PlanSedute} sedute=${piano?.sessions ?? []} piano=${piano} scegli=${(id) => { scegli(id); chiudi(); }} /><//>`;
    case "write": return html`<div class="editor-nudo"><${PlanEditor} bozza=${x.bozza} chiudi=${chiudi} /></div>`; } };
  const inCorso = (c) => html`<${Riquadro} icona="body" titolo=${t.nome} area="training"><${TimerInCorso} c=${c} /><//>`;
  const uno = (id, c) => { switch (id) {
    case "prossima": return sopra ? inCorso(c) : html`<${PlanProssima} area="mobility" piano=${piano} guasto=${guasto} scelta=${scelta} scegli=${setScelta} occupato=${!!t.tipo} inizia=${inizia} altre=${() => apri({ id: "choose" }, id)} genera=${() => setGuida(true)} />`;
    case "programma": return html`<${PlanAttiva} area="mobility" piano=${piano} mostrata=${sedutaDi(piano, scelta)?.id} c=${c} modifica=${() => scrivi("plans.get", { id: piano.plan.id })} base=${() => scrivi("plans.base", { source: "plan", id: piano.plan.id })} scriviTu=${() => nuova(id)} scegli=${scegli} tutte=${() => apri({ id: "sessions" }, id)} />`;
    case "genera": return html`<${PlanGenera} area="mobility" c=${c} genera=${() => setGuida(true)} scriviTu=${() => nuova(id)} />`;
    case "sequenze": return t.tipo === "stretch" && !sopra ? inCorso(c) : html`<${Riquadro} icona="body" titolo="Sequenze" area="training" azione=${["Nuova sequenza", "Nuova sequenza", () => apri({ id: "build-new", che: "build", d: { id: "new", nome: "", items: [] } }, id)]}>${elenco(false)}<//>`;
    case "costanza": return html`<${Giorni} />`;
    default: return html`<${UltimeFatte} parte="mobility" titolo="Ultime volte" c=${c} />`; } };
  const fuori = foglio && nascosti.includes(da);
  return html`<${PaginaBacheca} area="training" pagina=${pagina} titolo="Allenamento" luogo="training" riquadri=${w} nome=${(id) => s(NOMI[id] ?? id)} scelte=${html`<${SceltaParti} />`} coda=${html`<${AltroMenu} />`}
    contenuto=${(id, c) => (id === "costanza" || id === "fatte" ? uno(id, c) : html`<${Apribile} aperto=${da === id ? foglio : null} titolo=${NOMI[id]} chiudi=${chiudi} pannello=${pannello} nudo>${uno(id, c)}<//>`)}
    piede=${(fuori || guida) && html`${fuori && html`<${Foglio} titolo="Mobilità" chiudi=${chiudi} senzaTesta classe="riquadro-sciolto area-training">${pannello(foglio)}<//>`}${guida && html`<${Guida} area="mobility" fatto=${(r) => { setGuida(false); if (r) offriNato(r); }} />`}`} />`;
}
/** Quanti giorni, e settimana per settimana. Nessuna serie da non interrompere. */
function Giorni() {
  const k = get("training.stretch.consistency", { date: oggi() }), v = (k?.weeks ?? []).map((x) => x.days ?? 0), alto = Math.max(...v, 0.001), d = useRef(), [p, disegna] = useDisegno(d);
  return html`<${Riquadro} icona="calendar" titolo="Giorni di mobilità" area="training"><div class="giorni-mobilita" ref=${d}>${k && html`<p><strong>${k.days_28 ?? 0}</strong><small>${s("negli ultimi 28 giorni")}</small></p><div class=${"colonnine" + disegna} aria-hidden="true">${v.map((x, i) => html`<i class=${`${x > 0 ? "" : "vuota-sett"}${i === v.length - 1 ? " su" : ""}`} style=${{ height: (x > 0 ? Math.max(5, ((64 * x) / alto) * p) : 2) + "px" }} />`)}</div>`}</div><//>`;
}
/** Le posizioni di una sequenza prima di cominciarla. */
function Sequenza({ d, occupato, modifica, inizia, base, chiudi }) {
  return html`<div class="guarda-sequenza"><header><div class="tre"><h2 class="grande">${d.nome}</h2><small>${[d.riassunto, nPosizioni(d.items)].filter(Boolean).join(" ")}</small></div><span class="spazio" />${d.sequenza && html`<${Tasto} tipo="collega" pericolo onClick=${async () => (await elimina("training.stretch.delete", { id: d.sequenza }, d.nome)) && chiudi()}>Elimina<//><${Tasto} onClick=${modifica}>Modifica<//>`}<${Tasto} onClick=${chiudi}>Chiudi<//><${Tasto} tipo="primario" disabled=${occupato} onClick=${inizia}>Inizia<//></header>
    <ul>${d.items.map((p, i) => html`<li key=${i}><${FiguraStretching} nome=${p.figure} zona=${p.zone} largo=${60} /><div><b>${s(p.name)}</b><small>${quantoDura(p)}</small><small class="come">${s(p.how)}</small></div></li>`)}</ul><div><${Tasto} tipo="collega" title=${s("Ne fa una programmazione da cambiare: la sequenza resta com’è")} onClick=${base}>Usa come base<//></div></div>`;
}
