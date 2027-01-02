// Timer (MacIntervalsPage in mac/App/DeskTimer.swift, TimerSetup in apple/App/TrainingTimer.swift): si imposta, si avvia, si salvano i propri.
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, scrivi } from "../nucleo.js";
import { elimina } from "../annulla.js";
import { nav } from "../nav.js";
import { s, f } from "../lingua.js";
import { durata, aNumero } from "../formati.js";
import { Riquadro, Tasto, Segmenti, Icona, MenuTasto } from "../componenti.js";
import { riquadro } from "../griglia.js";
import { PaginaBacheca } from "../bacheca.js";
import { useCambio } from "../movimento.js";
import { quando, tenuto, AltroMenu, Niente } from "./attivita-comune.js";
import { SceltaParti } from "./attivita-scelte.js";
import { timer, useTimer, orario, TimerInCorso } from "./timer.js";

// ── Impostazione rapida: tutti i valori dei cinque modi, il modo scelto decide quali contano.
const MODI = [["tabata", "Tabata"], ["emom", "EMOM"], ["amrap", "AMRAP"], ["fortime", "For Time"], ["mixed", "Misto"]];
let conta = 0; const blocco = (riposo, secondi, volte = 1) => ({ k: ++conta, riposo, secondi, volte });
const nuovo = () => ({ modo: "tabata", lavoro: 20, recupero: 10, giri: 8, amrap: 12, ogni: 60, emomGiri: 10, tetto: 0, conto: 10, blocchi: [blocco(false, 180), blocco(true, 60), blocco(false, 180)] });
const configura = (x) => ({ ...(x.modo === "amrap" ? { duration_s: x.amrap * 60 } : x.modo === "emom" ? { interval_s: x.ogni, rounds: x.emomGiri } : x.modo === "fortime" ? (x.tetto > 0 ? { cap_s: x.tetto * 60 } : {}) : x.modo === "mixed" ? { blocks: x.blocchi.map((b) => ({ label: s(b.riposo ? "Riposo" : "Lavoro"), seconds: b.secondi, kind: b.riposo ? "rest" : "work", repeat: b.volte })) } : { work_s: x.lavoro, rest_s: x.recupero, rounds: x.giri }), countdown_s: x.conto });
function inTutto(x) { const b = x.modo === "amrap" ? x.amrap * 60 : x.modo === "emom" ? x.ogni * x.emomGiri : x.modo === "fortime" ? (x.tetto > 0 ? x.tetto * 60 : null) : x.modo === "mixed" ? x.blocchi.reduce((t, q) => t + q.secondi * q.volte, 0) : x.giri * x.lavoro + Math.max(x.giri - 1, 0) * x.recupero; return b === null ? null : b + x.conto; }
const nomeTimer = (x) => x.modo === "amrap" ? `AMRAP ${x.amrap}` : x.modo === "emom" ? (x.ogni === 60 ? `EMOM ${x.emomGiri}` : f("EMOM %lld s × %lld", x.ogni, x.emomGiri)) : x.modo === "fortime" ? (x.tetto > 0 ? f("For Time, tetto %lld min", x.tetto) : s("For Time")) : x.modo === "mixed" ? f("Misto, %lld blocchi", x.blocchi.length) : x.recupero > 0 ? `Tabata ${x.lavoro}/${x.recupero} × ${x.giri}` : `Tabata ${x.lavoro} s × ${x.giri}`;
function daConfig(m, c = {}) {
  const x = nuovo(); x.modo = m === "custom" ? "tabata" : m; x.conto = c.countdown_s ?? 10;
  if (x.modo === "amrap") x.amrap = Math.max(1, Math.trunc((c.duration_s ?? 720) / 60)); else if (x.modo === "emom") { x.ogni = c.interval_s ?? 60; x.emomGiri = c.rounds ?? 10; } else if (x.modo === "fortime") x.tetto = Math.trunc((c.cap_s ?? 0) / 60);
  else if (x.modo === "mixed") { if (c.blocks?.length) x.blocchi = c.blocks.map((b) => blocco(b.kind === "rest", b.seconds ?? 60, b.repeat ?? 1)); } else { x.lavoro = c.work_s ?? 20; x.recupero = c.rest_s ?? 0; x.giri = c.rounds ?? 1; }
  return x;
}
const secondi = (x) => (x % 60 === 0 && x >= 60 ? `${x / 60} min` : x > 60 ? orario(x) : `${x} s`);
const riassunto = (x) => x.modo === "amrap" ? f("%lld min, conta i giri", x.amrap) : x.modo === "emom" ? f("ogni %@ × %lld", secondi(x.ogni), x.emomGiri) : x.modo === "fortime" ? (x.tetto > 0 ? f("tetto %lld min", x.tetto) : s("tempo libero")) : x.modo === "mixed" ? f("%lld blocchi", x.blocchi.length) : f("%lld s lavoro", x.lavoro) + (x.recupero > 0 ? f(" · %lld s recupero", x.recupero) : "") + f(" · %lld giri", x.giri);
const CHE = { fortime: "Il tempo corre finché dici «Ho finito». Con un tetto, si ferma da solo.", amrap: "Quanti giri riesci a fare nel tempo che scegli: li segni tu.", emom: "A ogni segnale ricomincia il lavoro.", tabata: "Lavoro e recupero che si alternano.", mixed: "Blocchi di lavoro e di riposo, nell’ordine che vuoi." };
const CAMPI = { amrap: [["Durata", "amrap", 1, 1, 120, "min"]], emom: [["Ogni", "ogni", 10, 10, 600, "s"], ["Giri", "emomGiri", 1, 1, 60, ""]], fortime: [["Tetto, zero per nessuno", "tetto", 1, 0, 180, "min"]], mixed: [], tabata: [["Lavoro", "lavoro", 5, 5, 900, "s"], ["Recupero", "recupero", 5, 0, 900, "s"], ["Giri", "giri", 1, 1, 60, ""]] };

let ultimo = nuovo();   // ciò che si stava impostando resta anche cambiando scheda
export function Intervalli() {
  const t = useTimer(), [x, set] = useState(ultimo), metti = (v) => { ultimo = v; set(v); };
  const contenuto = (id, c) => id === "timer" ? html`<${Riquadro} icona="timer" titolo=${t.tipo === "timer" ? t.nome : "Timer"} area="training">${t.tipo === "timer" ? html`<${TimerInCorso} c=${c} />` : t.tipo ? html`<${Niente} azione=${["Vai alla sequenza", () => nav.mostra("trainMobility")]}>Stai seguendo una sequenza di mobilità: finiscila o fermala, poi avvia il timer.<//>` : html`<${Imposta} x=${x} metti=${metti} />`}<//>`
    : id === "pronti" ? html`<${Pronti} c=${c} modifica=${metti} />` : html`<${UltimeFatte} parte="intervals" titolo="Sedute fatte" c=${c} />`;
  return html`<${PaginaBacheca} area="training" pagina="training.intervals" titolo="Allenamento" luogo="training" riquadri=${[riquadro("timer", ["large"]), riquadro("pronti", ["tall"]), riquadro("fatti", ["full"])]} nome=${(id) => s({ timer: "Timer", pronti: "Timer pronti", fatti: "Sedute fatte" }[id] ?? id)} scelte=${html`<${SceltaParti} />`} coda=${html`<${AltroMenu} />`} contenuto=${contenuto} />`;
}
const intero = (t) => Math.trunc(aNumero(t) ?? NaN);
/** Un numero con il suo passo: si scrive, o si cambia con − e + (anche con le frecce). */
function Misura({ titolo, valore, passo, min, max, unita, cambia }) {
  const [t, setT] = useState(null), dentro = (v) => Math.min(max, Math.max(min, Math.round(v))), gira = (d) => { setT(null); cambia(dentro(valore + d * passo)); }, nome = s(titolo);
  return html`<div class="misura-timer"><span title=${nome}>${nome}</span><input type="text" inputmode="numeric" role="spinbutton" aria-label=${nome} aria-valuenow=${valore} aria-valuemin=${min} aria-valuemax=${max} value=${t ?? valore} onInput=${(e) => { setT(e.currentTarget.value); const v = intero(e.currentTarget.value); if (v >= min && v <= max) cambia(v); }} onBlur=${() => { if (t !== null && !Number.isNaN(intero(t))) cambia(dentro(intero(t))); setT(null); }}
      onKeyDown=${(e) => { const d = { ArrowUp: 1, ArrowDown: -1 }[e.key]; if (d) { e.preventDefault(); gira(d); } }} /><small>${unita}</small><span class="gradini"><button type="button" tabindex="-1" aria-label=${`${s("Più")}, ${nome}`} disabled=${valore >= max} onClick=${() => gira(1)}><${Icona} nome="chev" lato=${15} /></button><button type="button" tabindex="-1" aria-label=${`${s("Meno")}, ${nome}`} disabled=${valore <= min} onClick=${() => gira(-1)}><${Icona} nome="chev" lato=${15} /></button></span></div>`;
}
const Cifra = ({ nome, valore, largo, cambia }) => { const [t, setT] = useState(null); return html`<input type="text" inputmode="numeric" class="destra" style=${{ width: largo + "px" }} aria-label=${s(nome)} value=${t ?? valore} onInput=${(e) => { setT(e.currentTarget.value); const v = intero(e.currentTarget.value); if (v >= 0) cambia(v); }} onBlur=${() => setT(null)} />`; };
function Imposta({ x, metti }) {
  const [salvato, setSalvato] = useState(false), campi = useRef(), che = useRef(), t = inTutto(x), cambia = (v) => { setSalvato(false); timer.guasto = null; metti({ ...x, ...v }); };
  // Cambiando tipo i campi non si spostano: compaiono i nuovi al loro posto.
  useCambio(campi, x.modo); useCambio(che, x.modo);
  const blocchi = (l) => cambia({ blocchi: l }), uno = (b, v) => blocchi(x.blocchi.map((q) => (q.k === b.k ? { ...q, ...v } : q)));
  const salva = async () => (await scrivi("training.timer.preset.save", { name: nomeTimer(x), mode: x.modo, config: configura(x) })) && setSalvato(true);
  return html`<div class="imposta-timer"><${Segmenti} nome="Tipo" scelta=${x.modo} cambia=${(modo) => cambia({ modo })} voci=${MODI} /><small ref=${che}>${s(CHE[x.modo])}</small>
    <div ref=${campi}><div class="misure-timer">${[...CAMPI[x.modo], ["Conto alla rovescia", "conto", 5, 0, 60, "s"]].map(([titolo, k, passo, min, max, unita]) => html`<${Misura} key=${k} titolo=${titolo} valore=${x[k]} passo=${passo} min=${min} max=${max} unita=${unita} cambia=${(v) => cambia({ [k]: v })} />`)}</div>
      ${x.modo === "mixed" && html`<div class="blocchi">${x.blocchi.map((b) => html`<div key=${b.k}><${Segmenti} nome="Tipo" scelta=${b.riposo ? "si" : "no"} cambia=${(v) => uno(b, { riposo: v === "si" })} voci=${[["no", "Lavoro"], ["si", "Riposo"]]} /><${Cifra} nome="Secondi" largo=${66} valore=${b.secondi} cambia=${(v) => uno(b, { secondi: v })} /><small>${s("s, per")}</small><${Cifra} nome="Volte" largo=${48} valore=${b.volte} cambia=${(v) => uno(b, { volte: v })} /><small>${s(b.volte === 1 ? "volta" : "volte")}</small><span class="spazio" /><button type="button" class="tasto tondo" aria-label=${s("Togli il blocco")} title=${s("Togli il blocco")} onClick=${() => blocchi(x.blocchi.filter((q) => q.k !== b.k))}><${Icona} nome="x" lato=${15} /></button></div>`)}
        <div><${Tasto} tipo="collega" onClick=${() => blocchi([...x.blocchi, blocco(!(x.blocchi.at(-1)?.riposo ?? true), 60)])}>Aggiungi un blocco<//></div></div>`}</div>
    ${timer.guasto && html`<small role="alert">${timer.guasto}</small>`}
    <div class="avvia-timer"><${Tasto} tipo="primario" disabled=${x.modo === "mixed" && !x.blocchi.length} onClick=${() => timer.avvia(nomeTimer(x), x.modo, configura(x))}>Avvia<//><${Tasto} tipo="collega" disabled=${salvato} onClick=${salva}>${salvato ? "Salvato fra i tuoi" : "Salva fra i tuoi"}<//><span class="spazio" /><small>${t === null ? s("Senza limite di tempo") : f("In tutto %@", orario(t))}</small></div></div>`;
}

/** I propri, poi quelli pronti: un clic avvia; «Modifica» li porta nel riquadro del timer. */
function Pronti({ c, modifica }) {
  const t = useTimer(), fai = (id, j, mio) => { const x = daConfig(j.mode, j.config); return { id, nome: s(j.name), x, mio, chiave: x.modo + JSON.stringify(configura(x)) }; };
  // Un timer pronto con gli stessi valori di uno proprio si vede una volta sola, fra i propri.
  const miei = (get("training.timer.presets") ?? []).map((j) => fai("mio-" + j.id, j, j.id)), pronti = (get("training.timer.library") ?? []).map((j) => fai("pronto-" + j.key, j, null)).filter((r) => !miei.some((m) => m.chiave === r.chiave));
  const riga = (r) => html`<li key=${r.id}><span><b title=${r.nome}>${r.nome}</b><small>${riassunto(r.x)}</small></span><${MenuTasto} icona="dots" destra classe="tasto tondo" etichetta=${f("Altre azioni per %@", r.nome)} voci=${[{ testo: "Modifica", fai: () => modifica(r.x) }, ...(r.mio != null ? [{ testo: "Elimina", pericolo: true, fai: () => elimina("training.timers.delete", { id: r.mio }, r.nome) }] : [])]} /><${Tasto} disabled=${!!t.tipo} aria-label=${`${s("Avvia")}, ${r.nome}`} onClick=${() => timer.avvia(r.nome, r.x.modo, configura(r.x))}>Avvia<//></li>`;
  return html`<${Riquadro} icona="list" titolo="Timer pronti" area="training"><div class="timer-pronti" style=${{ maxHeight: c.interno + "px" }}>${miei.length > 0 && html`<h3>${s("I tuoi")}</h3><ul>${miei.map(riga)}</ul>`}${miei.length > 0 && pronti.length > 0 && html`<h3 class="poi">${s("Pronti")}</h3>`}<ul>${pronti.map(riga)}</ul></div><//>`;
}
/** Le ultime tre volte di una parte senza dettagli da aprire: giorno, nome, durata. Le altre sono nello Storico. */
export function UltimeFatte({ parte, titolo, c }) {
  const letta = get("training.history.brief"), tutte = (letta ?? []).filter((x) => x.area === parte), lista = tutte.slice(0, 3), n = Math.min(3, Math.max(1, Math.floor(c.dentro / 300))), ogni = Math.ceil(3 / n), colonne = [];
  for (let i = 0; i < lista.length; i += ogni) colonne.push(lista.slice(i, i + ogni));
  return html`<${Riquadro} icona="calendar" titolo=${titolo} area="training" azione=${tutte.length > 3 && ["Vedi tutto", "Storico", () => { tenuto.storico = parte; nav.mostra("trainHistory"); }]}>${letta === undefined ? null : lista.length ? html`<div class="ultime-fatte">${colonne.map((l) => html`<ul>${l.map((a) => html`<li key=${a.id}><b title=${s(a.name)}>${s(a.name)}</b><small>${quando(a.started_at)} · ${durata(a.duration_s ?? 0)}</small></li>`)}</ul>`)}</div>` : html`<${Niente}>Compaiono qui quando ne salvi una.<//>`}<//>`;
}
