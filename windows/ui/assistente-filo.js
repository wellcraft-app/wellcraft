// I messaggi della chat: bolle, risposte, lavoro, scheda di conferma, pareri e guasti (mac/App/AssistantPanel.swift, AssistantFlow.swift, AssistantBoth.swift).
import { html, useEffect, useLayoutEffect, useRef, useState } from "./terze/preact-htm.js";
import { sistema, nellApp } from "./nucleo.js";
import { s, f } from "./lingua.js";
import { oggi, iso, dataLunga } from "./formati.js";
import { nav, CASA, VISTE } from "./nav.js";
import { AREE as ICONE_AREE, Icona, Tasto, MenuTasto } from "./componenti.js";
import { anima, tempo, calmo, Presenza, scorri } from "./movimento.js";
import { annuncia } from "./annuncio.js";
import { copia, peso } from "./viste/impostazioni-parti.js";
import { programma, etichetta, vociModelli } from "./viste/impostazioni-ia-modelli.js";
import { NOMI, PAGINE, PROPONI, areaDi, op } from "./assistente-pagine.js";
import { bastano, buona, scelto } from "./assistente-ricerca.js";
import { useFlusso, Parole, Ricco, InArrivo } from "./assistente-testo.js";
import { parole as paroleGuasto } from "./assistente-guasti.js";
import { motore } from "./assistente-motore.js";

export const Gira = ({ mini }) => html`<i class=${"ia-gira" + (mini ? " mini" : "")} aria-hidden="true" />`;
/** Un comando piccolo sotto un messaggio. */
const Comando = ({ icona, nome, fai }) => html`<button type="button" class="ia-comando premi" aria-label=${s(nome)} title=${s(nome)} onClick=${fai}><${Icona} nome=${icona} lato=${17} /></button>`;
function Copia({ x }) {
  const [fatto, set] = useState(false); useEffect(() => { if (!fatto) return; const t = setTimeout(() => set(false), 2000); return () => clearTimeout(t); }, [fatto]);
  return html`<${Comando} icona=${fatto ? "tick" : "copia"} nome=${fatto ? "Copiata" : "Copia la risposta"} fai=${async () => { if (await copia(x)) { set(true); annuncia(s("Copiata")); } }} />`;
}

// ── Gli strumenti usati, con le parole dell'app.
const PAROLE = {
  notes_list: "Le note", today_day: "Il riepilogo del giorno", nutrition_diary_day: "I pasti del giorno", nutrition_week: "La settimana dei pasti", nutrition_goals_get: "Gli obiettivi",
  nutrition_foods_search: "Gli alimenti", catalog_search: "Il catalogo degli alimenti", pantry_list: "La dispensa", training_next: "La prossima seduta", training_dashboard_get: "Il riepilogo degli allenamenti",
  training_history_list: "Lo storico degli allenamenti", training_workout_get: "Una seduta", training_exercises_list: "Gli esercizi", training_exercises_history: "L’andamento di un esercizio",
  training_programs_list: "Le schede", training_programs_get: "Una scheda", health_agenda: "L’agenda", health_appointments_list: "Le visite", health_deadlines_list: "Le scadenze",
  health_measurements_list: "Le misure", health_journal_list: "Le note di Salute", health_documents_list: "L’elenco dei documenti", mind_overview: "Il riepilogo del Diario",
  mind_entries_list: "Gli scritti del Diario", mind_checkin_list: "I check-in", docs_list: "L’elenco dei documenti", docs_get: "Un documento",
  training_programs_generate: "Una bozza di scheda", training_export_program: "Una scheda", training_gyms_list: "Le palestre", cardio_list: "Le attività", nutrition_water_day: "L’acqua del giorno",
  nutrition_recipes_list: "Le ricette", nutrition_recipes_get: "Una ricetta", nutrition_meals_list: "I pasti salvati", nutrition_shopping_list: "La lista della spesa", nutrition_plan_get: "Il piano",
  chats_search: "Le altre conversazioni", chats_read: "Un’altra conversazione", brain_profile_get: "Il tuo profilo", context_resolve: "Abitudini e note", context_list: "Abitudini e note", week_get: "La settimana", plans_list: "I programmi", plans_get: "Un programma",
  nutrition_profile_get: "Il profilo", nutrition_energy: "La stima del dispendio", nutrition_steps_list: "I passi", training_body_list: "Peso e misure", nutrition_weight_goals_list: "Gli obiettivi di peso",
  health_medicines_day: "I farmaci e gli integratori", health_medicines_history: "I farmaci e gli integratori", health_appointments_get: "Una visita", sleep_list: "Le ore di sonno",
  nutrition_totals_list: "I totali importati", training_totals_list: "I totali importati", health_medicines_list: "I farmaci e gli integratori", health_about_list: "Le voci su di te", health_composition_list: "La composizione corporea",
};
const minuscola = (x) => x.slice(0, 1).toLowerCase() + x.slice(1), nomeArea = (t) => { const a = areaDi(t); return NOMI[a] ? s(NOMI[a]) : null; };
/** «Leggo: la prossima seduta», poi «Letto: …». Niente nomi di strumenti. */
function passo(t, fatto) {
  if (op(t) !== "read") return s(fatto ? "Modifiche preparate" : "Preparo le modifiche…");
  return f(fatto ? "Letto: %@" : "Leggo: %@", minuscola(PAROLE[t] ? s(PAROLE[t]) : nomeArea(t) ?? s("I tuoi dati")));
}
const nomi = (l) => [...new Set(l.map((t) => { const suo = PAROLE[t] ? s(PAROLE[t]) : t, a = nomeArea(t); return a ? `${a}: ${minuscola(suo)}` : suo; }))];

/** Un allegato, con il nome intero al passaggio. */
export function Allegato({ x, togli }) {
  // Il nome si accorcia al centro: l'inizio cede, la fine con l'estensione resta.
  const i = Math.max(0, x.name.length - 9);
  return html`<span class="ia-allegato" role="group" aria-label=${f("Allegato %@", x.name)} title=${x.name}><${Icona} nome=${x.sort === "image" ? "photo" : "doc"} lato=${15} /><b><span>${x.name.slice(0, i)}</span><span>${x.name.slice(i)}</span></b><small>${peso(x.bytes)}</small>
    ${togli && html`<button type="button" aria-label=${f("Togli %@", x.name)} title=${s("Togli")} onClick=${togli}><${Icona} nome="x" lato=${13} /></button>`}</span>`;
}
const Riga = ({ children }) => html`<div class="ia-giorno"><i /><span>${children}</span><i /></div>`;

// ── Il filo.
export function Filo({ c }) {
  const sc = useRef(), dentro = useRef(), segue = useRef(c.inFondo), prima = useRef(0), [lontano, setLontano] = useState(false);
  const m = c.chat.messages, giu = () => { const e = sc.current; if (e) { e.scrollTop = e.scrollHeight; prima.current = e.scrollTop; } }, metti = (si) => { segue.current = si; setLontano(!si); };
  useLayoutEffect(() => {
    const e = sc.current, r = !c.inFondo && c.leggeva && e.querySelector(`[data-id="${c.leggeva}"]`);
    if (r) { e.scrollTop += r.getBoundingClientRect().top - e.getBoundingClientRect().top; metti(false); } else { metti(true); giu(); }
    prima.current = e.scrollTop;
    const o = new ResizeObserver(() => { if (segue.current) giu(); }); o.observe(dentro.current); o.observe(e);
    return () => { o.disconnect(); const alto = e.getBoundingClientRect().top; c.inFondo = segue.current; c.leggeva = segue.current ? null : [...e.querySelectorAll("[data-id]")].find((x) => x.getBoundingClientRect().bottom > alto)?.dataset.id ?? null; };
  }, []);
  // Chi sta rileggendo più in alto non viene trascinato giù; chi scrive sì.
  const mio = m.findLast((x) => x.author === "person")?.id, coda = c.fila.length, primo = useRef(true);
  useLayoutEffect(() => { if (primo.current) { primo.current = false; return; } metti(true); giu(); }, [mio, coda]);
  useLayoutEffect(() => { if (segue.current) giu(); });
  const scorre = () => {
    const e = sc.current, resta = e.scrollHeight - e.scrollTop - e.clientHeight;
    if (resta < 60) { if (!segue.current) metti(true); } else if (e.scrollTop < prima.current - 1 && segue.current) metti(false);
    prima.current = e.scrollTop;
  };
  const risposta = m.findLast((x) => x.author === "ai" && !x.card && !x.work)?.id, lavoro = m.findLast((x) => x.work)?.id;
  const giornoDi = (i) => { const at = m[i].at; if (!at) return null; const g = iso(new Date(at)), b = m.slice(0, i).findLast((x) => x.at)?.at; return b && iso(new Date(b)) === g ? null : g === oggi() ? s("Oggi") : dataLunga(g); };
  const attivo = c.corre && !c.aspetta && !m.at(-1)?.pair && !c.scrive && (c.riprova || c.strumento === PROPONI || !m.at(-1)?.work?.steps.length);
  const corregge = c.corregge, correggi = (t) => c.correggi(t), rimanda = () => { if (corregge?.trim()) c.rimanda(corregge); };   // sta nella conversazione: cambiando sezione resta
  const riga = (x) => x.card ? html`<${SchedaConferma} c=${c} m=${x} />` : x.pair ? html`<${Pareri} c=${c} m=${x} />` : x.author === "line" ? html`<${Riga}>${x.text}<//>`
    : x.author === "person" ? (x.id === mio && corregge !== null ? html`<${Correggi} x=${corregge} cambia=${correggi} manda=${rimanda} />`
      : html`<div class="ia-mio"><div class="ia-bolla" role="group" aria-label=${s("Tu")}>${x.files?.map((a) => html`<${Allegato} key=${a.id} x=${a} />`)}${x.text && html`<p>${x.text}</p>`}</div>${x.id === mio && c.siRifa && x.text && html`<${Comando} icona="pencil" nome="Modifica il messaggio" fai=${() => correggi(x.text)} />`}</div>`)
    : x.work ? x.work.steps.length > 0 && html`<${Lavoro} w=${x.work} flusso=${c.flusso} preso=${c.corre && x.id === lavoro && !c.scrive && !c.aspetta && !x.work.over} />`
    : (x.text || x.id === c.flusso.id) && html`<${Risposta} c=${c} m=${x} ultima=${x.id === risposta} />`;
  return html`<div class="ia-filo"><div class="ia-scorre" ref=${sc} onScroll=${scorre} tabindex="-1"><div class="ia-messaggi" ref=${dentro}>
      ${c.vuota && !c.fila.length && html`<${Idee} c=${c} />`}
      ${m.map((x, i) => { const g = giornoDi(i), r = riga(x); return (g || r) && html`<div class="ia-messaggio" key=${x.id} data-id=${x.id}>${g && html`<${Riga}>${g}<//>`}${r}</div>`; })}
      ${attivo && html`<div class="ia-attivita"><${Gira} /><span>${faccio(c)}</span></div>`}
      ${c.guasto && html`<${Guasto} c=${c} key=${c.guasto.tipo} />`}
      ${c.fila.map((q) => html`<div class="ia-in-fila" role="group" key=${q.id}><div><small>${s(c.corre ? "In fila: parte dopo questa risposta" : "In fila: parte quando un’altra sezione ha finito")}</small>${q.file.map((a) => html`<${Allegato} key=${a.id} x=${a} />`)}${q.testo && html`<p>${q.testo}</p>`}</div>
        <button type="button" class="tasto tondo" aria-label=${s("Togli dalla fila")} title=${s("Togli dalla fila")} onClick=${() => c.togli(q)}><${Icona} nome="x" lato=${15} /></button></div>`)}
    </div></div>
    <${Presenza} su=${lontano} ritmo="pop" classe="ia-giu"><button type="button" class="premi" aria-label=${s("Vai all’ultimo messaggio")} title=${s("Vai all’ultimo messaggio")} onClick=${() => { metti(true); scorri(sc.current, sc.current.scrollHeight, "pop"); }}><${Icona} nome="down" lato=${16} /></button><//></div>`;
}
function faccio(c) {
  if (c.riprova) return s("Connessione lenta, riprovo…"); if (!c.strumento) return s("Ci penso…");
  if (c.strumento === PROPONI || op(c.strumento) !== "read") return s("Preparo le modifiche…");
  const a = nomeArea(c.strumento); return a ? f("Leggo %@…", a) : s("Leggo le note…");
}
/** Si corregge nel suo posto: la risposta di prima sparisce quando si rimanda. */
function Correggi({ x, cambia, manda }) {
  const d = useRef(); useEffect(() => { d.current.focus(); d.current.setSelectionRange(x.length, x.length); }, []);
  useLayoutEffect(() => cresce(d.current, 10), [x]);
  return html`<div class="ia-correggi" onKeyDown=${(e) => { if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); cambia(null); } }}><textarea ref=${d} rows="1" aria-label=${s("Messaggio alla tua IA")} value=${x} onInput=${(e) => cambia(e.currentTarget.value)} onKeyDown=${(e) => { if (invio(e)) { e.preventDefault(); manda(); } }} />
    <div><${Tasto} onClick=${() => cambia(null)}>Annulla<//><${Tasto} tipo="primario" disabled=${!x.trim()} onClick=${manda}>Rimanda<//></div></div>`;
}
/** Invio manda, Maiusc+Invio va a capo; mentre si compone un accento o un ideogramma non manda. */
export const invio = (e) => e.key === "Enter" && !e.shiftKey && !e.isComposing;
export function cresce(e, righe) { if (!e) return; const c = getComputedStyle(e), h = parseFloat(c.lineHeight) * righe + parseFloat(c.paddingTop) + parseFloat(c.paddingBottom); e.style.height = "auto"; const x = e.scrollHeight; e.style.height = Math.min(x, h) + "px"; e.style.overflowY = x > h + 1 ? "auto" : "hidden"; }
/** Pagina vuota: le domande pronte dicono da sole che cosa si può chiedere. */
const Idee = ({ c }) => html`<div class="ia-idee"><h3>${s("Per cominciare")}</h3>${PAGINE[c.chat.page].idee.map((x) => html`<button type="button" class="premi" key=${x} disabled=${c.prepara > 0} onClick=${() => c.manda(s(x))}>${s(x)}</button>`)}
  <p>${s("Ciò che legge per risponderti arriva al suo fornitore. Prima di scrivere ti mostra sempre che cosa cambia.")}</p></div>`;

/** Come ci è arrivata: i passi e, dove si può, il riassunto del ragionamento. */
function Lavoro({ w, flusso, preso }) {
  useFlusso(flusso); const [voluto, set] = useState(null), su = voluto ?? preso, letture = w.steps.filter((x) => x.tool).length;
  const riga = f(w.steps.some((x) => !x.tool) ? "Ha ragionato per %lld s" : "Ci ha messo %lld s", w.seconds) + (letture ? " · " + (letture === 1 ? s("1 lettura") : f("%lld letture", letture)) : "");
  return html`<div class="ia-lavoro"><button type="button" aria-expanded=${su} onClick=${() => set(!su)}><span>${preso ? s("Sto lavorando") : riga}</span><${Icona} nome="chev" lato=${11} /></button>
    <${Presenza} su=${su} ritmo="pop"><div class="ia-passi">${w.steps.map((x) => {
      if (x.tool) return html`<div class="ia-passo" key=${x.id}><i>${preso && !x.done ? html`<${Gira} mini />` : html`<${Icona} nome=${x.done ? "tick" : "x"} lato=${13} />`}</i><span>${passo(x.tool, x.done)}</span></div>`;
      const vivo = flusso.id === x.id && !flusso.fermo; return html`<p key=${x.id}><${Parole} x=${vivo ? flusso.visto : x.text} fresche=${vivo ? flusso.fresche : 0} /></p>`;
    })}</div><//></div>`;
}
/** Una risposta: il testo, chi l'ha scritta, che cosa ha letto, e i comandi per copiarla o rifarla. */
function Risposta({ c, m, ultima }) {
  useFlusso(c.flusso); const [su, set] = useState(false);
  if (c.flusso.id === m.id && !c.flusso.fermo) return html`<${InArrivo} flusso=${c.flusso} />`;
  return html`<div class="ia-risposta"><${Ricco} x=${m.text} />${!(ultima && c.corre) && html`<div class="ia-comandi">${m.by && html`<small aria-label=${f("Risposta di %@", etichetta(m.by))}>${etichetta(m.by)}</small>`}<${Copia} x=${m.text} />
      ${ultima && c.siRifa && html`<${Comando} icona="rifai" nome="Rifai la risposta" fai=${() => c.rifai()} /><${MenuTasto} classe="ia-comando premi" etichetta="Rifai con un altro modello" voci=${vociModelli(m.by, (p) => c.rifai(p))}><${Icona} nome="swap" lato=${15} /><//>`}<span class="spazio" />
      ${m.read?.length > 0 && html`<button type="button" class="ia-letto" aria-expanded=${su} onClick=${() => set(!su)}><span>${s("Che cosa ha letto")}</span><${Icona} nome="chev" lato=${11} /></button>`}</div>
    ${m.read && html`<${Presenza} su=${su} ritmo="pop"><div class="ia-elenco-letto">${nomi(m.read).map((x) => html`<small key=${x}>${x}</small>`)}</div><//>`}`}</div>`;
}

// ── La scheda di conferma: che cosa cambia, riga per riga, e le due scelte. Dopo resta come ricevuta, con «Annulla».
const SEGNO = { add: ["plus", "Aggiungi"], change: ["pencil", "Cambia"], remove: ["trash", "Elimina"] };
const NotaScheda = ({ icona, children }) => html`<p class="ia-nota"><${Icona} nome=${icona} lato=${15} /><span>${children}</span></p>`;
function SchedaConferma({ c, m }) {
  const k = m.card, d = useRef(), stato = useRef(k.state); useEffect(() => { if (stato.current === k.state) return; stato.current = k.state; anima(d.current, [{ opacity: 0.4 }, { opacity: 1 }], "content"); }, [k.state]);
  const via = k.rows.filter((r) => r.kind === "remove").length, tutte = via > 0 && via === k.rows.length, segni = k.rows.some((r) => r.kind);
  const titolo = ["waiting", "writing"].includes(k.state) ? (tutte ? (via === 1 ? s("Elimino questa voce?") : f("Elimino queste %lld voci?", via)) : s(k.rows.length === 1 ? "Confermi questa modifica?" : "Confermi queste modifiche?"))
    : s({ done: "Fatto", declined: "Non scritto", editing: tutte ? "Non eliminato: dimmi quali togliere e quali tenere" : "Non scritto: dimmi che cosa cambiare", expired: "Non scritto: la richiesta è scaduta. Chiedilo di nuovo.", failed: "Non è riuscito", undone: "undo.done" }[k.state]);
  const programmi = () => nav.chiedi("scheda", k.program), apri = (r) => (k.program ? programmi() : nav.mostra(VISTE[r.page] ? r.page : CASA[r.area] ?? CASA.today));
  const vai = k.stale && k.rows[0] && html`<${Tasto} etichetta=${f("Apri %@", k.rows[0].title)} onClick=${() => apri(k.rows[0])}>Apri<//>`;
  return html`<section class="ia-scheda" role="group" aria-label=${titolo}><h3>${titolo}</h3>
    <div class=${"ia-righe" + (["declined", "editing", "expired", "undone"].includes(k.state) ? " spente" : "")}>${k.rows.map((r) => { const luogo = r.area !== "today" && NOMI[r.area], dopo = r.old ? f("Dopo: %@", r.sub) : r.sub, righe = r.sub ? dopo.split("\n") : [];
      return html`<div class=${"ia-riga area-" + (ICONE_AREE[r.area] ? r.area : "today")} key=${r.id}>${segni && html`<i>${r.kind && html`<${Icona} nome=${SEGNO[r.kind][0]} lato=${15} />`}</i>`}<div>
        ${r.kind && html`<small>${s(SEGNO[r.kind][1])}${luogo && " · " + s(luogo)}</small>`}${r.about && html`<small>${r.about}</small>`}<b class=${(luogo ? "tinta" : "") + (r.kind === "remove" ? " barrato" : "")}>${r.title}</b>
        ${r.old && html`<p>${f("Prima: %@", r.old)}</p>`}${righe.length > 0 && html`<div class=${"ia-dopo" + (righe.length > 1 ? " molte" : "") + (r.old ? " forte-dopo" : "")}>${righe.map((x, i) => html`<p key=${i}>${x}</p>`)}</div>`}</div></div>`; })}</div>
    ${k.error && html`<${NotaScheda} icona="alert">${k.error}<//>`}
    <div class="ia-esito" ref=${d}>${k.state === "waiting" ? html`
      ${k.bin && html`<${NotaScheda} icona="trash">${s("Ciò che elimini va nel cestino e si può recuperare.")}<//>`}${!k.undoable && html`<${NotaScheda} icona="info">${s("Dopo la conferma non si annulla da qui: si corregge dalla sua pagina.")}<//>`}
      ${k.canActivate && html`<label class="ia-attiva"><input type="checkbox" checked=${k.activate === true} onChange=${(e) => c.attiva(m.id, e.currentTarget.checked)} /><span><b>${s("Rendila la scheda attiva")}</b><small>${s("Quella di adesso resta fra le tue schede.")}</small></span></label>`}
      <div class="ia-scelte-scheda"><${Tasto} tipo="collega" title=${s("Non scrive niente")} onClick=${() => c.lascia()}>Lascia stare<//>${(!tutte || via > 1) && html`<${Tasto} title=${s("Non scrive niente e torna al messaggio")} onClick=${() => c.modifica()}>${tutte ? "Scegli quali" : "Modifica"}<//>`}<${Tasto} tipo="primario" title=${s("Scrive queste modifiche in WellCraft")} onClick=${() => c.conferma()}>Conferma<//></div>`
    : k.state === "writing" ? html`<div class="ia-attivita"><${Gira} /><span>${s("Scrivo…")}</span></div>`
    : ["done", "failed"].includes(k.state) ? (vai || k.flip || k.program) && html`<div class="ia-scelte-scheda">${vai || html`${k.program && html`<${Tasto} onClick=${programmi}>Apri la scheda<//>`}${k.flip && html`<${Tasto} etichetta="Annulla queste modifiche" disabled=${c.corre} onClick=${() => c.annulla(m.id)}>undo.action<//>`}`}</div>`
    : k.state === "undone" && (vai || k.flip) && html`<div class="ia-scelte-scheda">${vai || html`<${Tasto} etichetta="Ripristina queste modifiche" disabled=${c.corre} onClick=${() => c.ripristina(m.id)}>Ripristina<//>`}</div>`}</div></section>`;
}

/** Che cosa non va e come se ne esce. */
function Guasto({ c }) {
  const p = c.chat.pick, k = programma(p.kind), g = paroleGuasto(c.guasto, p); useEffect(() => { annuncia(g.titolo); }, []);
  return html`<section class="ia-scheda guasto-ia" role="group" aria-label=${g.titolo}><h3><${Icona} nome="alert" lato=${16} /><span>${g.titolo}</span></h3>${g.corpo && html`<p class="testo">${g.corpo}</p>`}
    <div>${c.guasto.tipo === "model" && p.kind === "claude" && html`<${MenuTasto} classe="tasto normale" voci=${vociModelli(p, (x) => { motore.scegli(x); c.ritenta(); }).filter((v, i, l) => soloClaude(l, i))}><span>${s("Scegli un altro modello")}</span><${Icona} nome="down" lato=${12} /><//>`}
      <${Tasto} onClick=${() => c.ritenta()}>Riprova<//>${c.guasto.tipo === "missing" && html`<${Tasto} tipo="collega" onClick=${() => (nellApp ? sistema("apri_indirizzo", { url: k.sito }) : window.open(k.sito, "_blank", "noopener"))}>Apri il sito ufficiale<//>`}
      ${c.guasto.tipo === "loggedOut" && html`<${Tasto} tipo="collega" onClick=${() => copia(k.accesso)}>Copia il comando<//>`}</div></section>`;
}
/** Le voci del menu che stanno sotto un titolo di Claude. */
const soloClaude = (l, i) => !["ChatGPT"].includes(l.slice(0, i + 1).findLast((x) => x?.titolo)?.titolo);

// ── Più risposte alla stessa domanda.
function Pareri({ c, m }) {
  const p = m.pair, d = useRef(), [largo, setLargo] = useState(0), [voluto, set] = useState(null), su = voluto ?? p.decided == null;
  useLayoutEffect(() => { const x = () => setLargo(d.current.clientWidth); x(); const o = new ResizeObserver(x); o.observe(d.current); return () => o.disconnect(); }, []);
  const nome = (x) => (p.sides.filter((y) => y.by.kind === x.by.kind).length > 1 ? etichetta(x.by) : programma(x.by.kind).nome), fatta = scelto(p), tenuto = (x) => p.keptSide === x.letter;
  return html`<div class="ia-pareri" ref=${d}>${p.decided != null && html`<button type="button" class="ia-partenza" aria-expanded=${su} onClick=${() => set(!su)}><${Icona} nome=${su ? "down" : "right"} lato=${11} /><span>${f("%lld risposte di partenza", p.sides.length)}: ${p.sides.map((x) => `${x.letter} ${etichetta(x.by)}`).join(", ")}</span></button>`}
    <${Presenza} su=${su} ritmo="sheet"><div class="ia-lati">${p.alone && html`<small>${s("Chi dà un parere ha ricevuto solo la domanda: questa conversazione ha toccato Salute o il Diario.")}</small>`}
      <div class=${"ia-accanto" + (largo >= 280 * p.sides.length ? " affiancati" : "")}>${p.sides.map((x) => html`<section key=${x.letter} role="group" aria-label=${f("Risposta di %@", etichetta(x.by))} class=${"ia-lato" + (fatta && !tenuto(x) ? " spento" : "")}><h3>${x.letter ? x.letter + " · " : ""}${etichetta(x.by)}</h3><${Parere} x=${x} />
        ${buona(x) && html`<div class="ia-comandi">${fatta && tenuto(x) ? html`<small>${s("Si continua da qui")}</small>` : !fatta && p.decided == null && html`<${Tasto} disabled=${c.corre} onClick=${() => c.continua(m.id, x)}>${f("Continua con %@", nome(x))}<//>`}<span class="spazio" /><${Copia} x=${x.text} /></div>${x.read.length > 0 && html`<small>${f("Ha letto: %@", nomi(x.read).join(", "))}</small>`}`}</section>`)}</div>
      ${p.compared && html`<section class="ia-lato" role="group" aria-label=${s("A confronto")}><h3>${s("A confronto")}</h3><${Parere} x=${p.compared} /></section>`}
      ${bastano(p) && (p.decided == null || !p.compared) && html`<div class="fila">${p.decided == null && html`<${Tasto} disabled=${c.corre} title=${s("La scrive chi risponde in questa chat, dopo averle lette tutte")} onClick=${() => c.decidi(m.id)}>Scrivi la risposta finale<//>`}${!p.compared && html`<${Tasto} disabled=${c.corre} title=${s("Dice dove concordano e dove no, senza scegliere")} onClick=${() => c.paragona(m.id)}>Metti a confronto<//>`}</div>`}</div><//></div>`;
}
const Parere = ({ x }) => html`${x.text && html`<${Ricco} x=${x.text} />`}${x.running && html`<div class="ia-attivita"><${Gira} /><span>${s(x.queued ? "In fila…" : x.text ? "Scrivo…" : "Ci penso…")}</span></div>`}${x.failed && html`<${NotaScheda} icona="alert">${x.failed}<//>`}`;
