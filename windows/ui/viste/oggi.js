// Oggi (mac/App/MacTodayPage.swift): sei riquadri per cominciare, ognuno solo se la sua area è in uso, e un catalogo da cui aggiungere quelli delle altre pagine.
import { disco, NotaDisco } from "../disco.js";
import { sincro, NotaFermo, NotaTrattenuti } from "../sincro.js";
import { html, useState } from "../terze/preact-htm.js";
import { get, scrivi, prova, mostraErrore } from "../nucleo.js";
import { nav, aree, TITOLI } from "../nav.js";
import { s, f, italiano } from "../lingua.js";
import { oggi, adesso, sposta, distanza, dataLunga, dataMedia, dataBreve, giornoLungo, formatta, maiuscola, n, kg, quanti } from "../formati.js";
import { AREE, Riquadro, Tasto, Icona, Glifo, Anello, Macro, Scheda, Elimina } from "../componenti.js";
import { Accende } from "../movimento.js";
import { riquadro } from "../griglia.js";
import { PaginaBacheca, MenuTestata, disposizioni } from "../bacheca.js";
import { visibili } from "../griglia.js";
import { Figura } from "../figura.js";
import { Checkin } from "./checkin.js";
import { SaluteOggi, saluteCe } from "./oggi-salute.js";
import { extra, Extra } from "./oggi-extra.js";
import { Catalogo } from "./oggi-catalogo.js";
import { Chiede } from "./impostazioni-parti.js";
import { caricaProva } from "./impostazioni-dati.js";

const PROPRI = { adesso: ["Prossimo allenamento", "La prossima seduta della tua scheda, con il comando per iniziarla.", "training"], kcal: ["Nutrizione", "Calorie e macro di oggi.", "nutrition"], diario: ["Diario", "Il check-in di oggi, da fare qui.", "mind"], salute: ["Salute", "Le prossime visite e scadenze, e le ultime cose registrate.", "health"], settimana: ["La tua settimana", "In quali giorni hai registrato qualcosa, area per area.", "today"], giornata: ["La giornata", "Che cosa hai fatto oggi e che cosa resta.", "today"] };
const kc = (v) => n(Math.round(v ?? 0), 0);

export function Oggi() {
  const pag = get("today.page", { date: oggi(), now: adesso() }), a = aree(), primo = pag?.first_run === true, altri = pag && !primo ? extra() : [];
  const w = !pag || primo ? [] : [a.includes("training") && riquadro("adesso", ["tall", "large"]), a.includes("nutrition") && riquadro("kcal", ["tall", "large"]), a.includes("mind") && riquadro("diario", ["tall"]), a.includes("health") && saluteCe() && riquadro("salute", ["small", "wide"]), pag.week?.areas?.length > 0 && riquadro("settimana", ["tall", "wide"], { start: "wide" }), riquadro("giornata", ["full"]), ...altri.map((x) => x.riquadro)].filter(Boolean);
  const nome = (id) => s(PROPRI[id]?.[0] ?? altri.find((x) => x.id === id)?.nome ?? id), si = w.length ? new Set(visibili(disposizioni.di("today", w), w).map((x) => x.id)) : new Set();
  const uno = (id, c, anteprima) => ({ adesso: () => html`<${Prossimo} pag=${pag} c=${c} />`, kcal: () => html`<${Calorie} c=${c} />`, diario: () => html`<${Diario} c=${c} anteprima=${anteprima} />`, salute: () => html`<${SaluteOggi} c=${c} />`, settimana: () => html`<${Settimana} sett=${pag.week} record=${pag.record} c=${c} />`, giornata: () => html`<${Giornata} pag=${pag} si=${si} c=${c} />` })[id]?.() ?? html`<${Extra} id=${id} c=${c} anteprima=${anteprima} />`;
  const registra = [a.includes("nutrition") && { testo: "Un pasto", fai: () => nav.chiedi("food") }, a.includes("training") && { testo: "Un’attività", fai: () => nav.chiedi("activity") }, a.includes("health") && { testo: "Una misura", fai: () => nav.chiedi("measure") }, a.includes("health") && { testo: "Una visita o una scadenza", fai: () => nav.chiedi("visit") }, a.includes("mind") && { testo: "Una pagina di Diario", fai: () => nav.chiedi("write") }].filter(Boolean);
  return html`<${PaginaBacheca} area="today" titolo="Oggi" dettaglio=${dataLunga(oggi())} riquadri=${w} nome=${nome} catalogo sopra=${primo ? html`<${Comincia} a=${a} />` : (sincro.guastoOggi || sincro.trattenuti(true).length > 0 || disco.daDire) && html`<div class="avvisi-sincro"><${NotaFermo} inOggi /><${NotaTrattenuti} inOggi /><${NotaDisco} /></div>`}
    scelte=${html`<${Catalogo} pagina="today" riquadri=${w} propri=${PROPRI} altri=${altri} disegna=${(id, c) => uno(id, c, true)} />`}
    coda=${registra.length > 0 && html`<${MenuTestata} testo="Registra" icona="plus" voci=${registra} />`} contenuto=${(id, c) => uno(id, c, false)} />`;
}

// ── Prossimo allenamento
/** Che cosa scrivere di un esercizio: serie, ripetizioni e l'ultima volta (TrainingLine). */
export function rigaEsercizio(e, ultima) {
  const da = e.reps_min === e.reps_max ? String(e.reps_min ?? 0) : `${e.reps_min}–${e.reps_max}`, ult = !ultima ? "—" : ultima.load_kg > 0 ? kg(ultima.load_kg) : f("%lld rip.", ultima.reps ?? 0);
  return { nome: s(e.name), serie: e.sets ?? 0, rip: da, ult, mai: !ultima };
}
export const ultimaVolta = (id) => (get("training.exercises.sessions", { id }) ?? []).findLast((x) => !x.imported) ?? null;
function quando(pag, prox) {
  if ([pag.now, ...(pag.later ?? [])].some((e) => e?.kind === "session")) return null;
  const w = get("training.history.week", { date: oggi() }), prev = w?.planned ?? 0;
  let fra = Math.max(1, (pag.done?.some((e) => e.kind === "workout") ? 1 : 0) + (prox.rest_first ? 1 : 0));
  if (prev > 0 && (w.strength_sessions ?? 0) >= prev) fra = Math.max(fra, 7 - distanza(w.from, oggi()));
  return fra === 1 ? s("Da domani") : f("Da %@", formatta(sposta(oggi(), fra), { weekday: "long", day: "numeric", month: "long" }));
}
function Prossimo({ pag, c }) {
  const att = get("training.workout.active"), prox = get("training.next"), corre = !!att, giorno = corre ? att.program_day_id : prox?.day?.id;
  const pre = giorno ? get("training.workout.preview", { program_day_id: giorno }) : null, lista = pre?.exercises ?? [], titolo = s(corre ? att.name : prox?.day?.name), q = corre || !prox ? null : quando(pag, prox);
  const azione = ["Apri", "Apri Allenamento", () => nav.mostra("trainHome")];
  if (prox === undefined || att === undefined) return html`<${Riquadro} icona="train" titolo="Prossimo allenamento" area="training" azione=${azione} />`;
  if (!corre && !prox) return html`<${Riquadro} icona="train" titolo="Prossimo allenamento" area="training" azione=${azione}><div class="pila"><b class="grande">${s("Nessuna scheda attiva")}</b><p class="sub">${s("Con una scheda, qui trovi ogni volta la seduta che viene dopo.")}</p><span class="spazio" /><${Tasto} tipo="primario" alto pieno onClick=${() => nav.chiedi("nuovaScheda")}>Crea una scheda<//></div><//>`;
  const serie = lista.reduce((t, e) => t + (e.sets ?? 0), 0), min = pre?.estimated_min ?? 0, dett = corre ? s("La seduta è rimasta aperta") : [quanti(lista.length, "1 esercizio", "%lld esercizi"), serie && quanti(serie, "1 serie", "%lld serie"), min > 0 && f("circa %lld minuti", min)].filter(Boolean).map((x) => x.replaceAll(" ", "\u00A0")).join(" · ");
  const righe = lista.slice(0, Math.max(1, c.righe(37, 156))).map((e) => rigaEsercizio(e, ultimaVolta(e.exercise_id))), passate = righe.some((r) => !r.mai), scelta = c.span === "large" && !corre;
  return html`<${Riquadro} icona="train" titolo=${corre ? "In corso" : "Prossimo allenamento"} area="training" azione=${azione}><div class=${scelta && c.dentro > 560 ? "affianca pari" : "pila"}><div class="pila">
    <div class="seduta">${lista[0] && html`<span class="figura-riquadro"><${Figura} nome=${lista[0].name} muscolo=${lista[0].muscle} largo=${82} /></span>`}<div><b class="grande">${titolo}</b>${q && html`<small class="tinta forte">${q}</small>`}<small>${dett}</small></div></div>
    ${righe.length > 0 && html`<div class="ultime">${passate && html`<small aria-hidden="true">${s("ultima volta")}</small>`}<ul class="righe">${righe.map((r) => html`<li><b>${r.nome}</b><small>${r.serie} × ${r.rip}${passate ? ` · ${r.ult}` : ""}</small></li>`)}</ul></div>`}<span class="spazio" />
    <${Tasto} tipo=${q ? "normale" : "primario"} alto pieno etichetta=${`${s(corre ? "Riprendi" : "Inizia seduta")}, ${titolo}`} onClick=${() => nav.chiedi(corre ? "resume" : "session", giorno)}>${corre ? "Riprendi" : "Inizia seduta"}<//></div>
    ${scelta && html`<${ScegliSeduta} prox=${prox} />`}</div><//>`;
}
/** Le sedute della scheda: si sceglie quella della prossima volta. Vale una volta, poi riprende il giro. */
export function ScegliSeduta({ prox, fatto = () => {} }) {
  const giorni = (get("training.programs.get", { id: prox.program_id })?.days ?? []).filter((d) => d.kind !== "rest"), turno = prox.turn?.id;
  return html`<div class="scegli-seduta"><b>${s("Quale fai la prossima volta?")}</b><small>${s("Vale una volta sola, poi la scheda riprende da dove era.")}</small><ul class="righe">${giorni.map((d) => { const su = d.id === prox.day?.id, che = d.id === turno ? s("Tocca a questa") : quanti(d.exercises?.length ?? 0, "1 esercizio", "%lld esercizi"); return html`<li key=${d.id}><button type="button" class="riga" aria-pressed=${su} onClick=${async () => { if (su || (await scrivi("training.next.choose", d.id === turno ? {} : { program_day_id: d.id }))) fatto(); }}><i class="tinta">${su ? html`<${Icona} nome="tick" lato=${18} />` : ""}</i><b>${s(d.name)}</b><small>${che}</small></button></li>`; })}</ul></div>`;
}

// ── Diario: salvato il check-in si legge solo «Fatto»; le risposte restano nel Diario.
function Diario({ c, anteprima }) {
  const [modifica, setModifica] = useState(false), r = get("mind.checkin.get", { date: oggi() }), fatto = !!r?.checkin;
  if (!anteprima && r !== undefined && (!fatto || modifica || nav.bozzeMente[oggi()])) return html`<${Checkin} giorno=${oggi()} modifica=${modifica} setModifica=${setModifica} cella=${c} />`;
  const vai = (t, ic, che, fn) => html`<li><button type="button" class="riga alta" onClick=${fn}><${Icona} nome=${ic} lato=${19} /><span><b>${s(t)}</b><small>${s(che)}</small></span><${Icona} nome="chev" lato=${14} /></button></li>`;
  return html`<${Riquadro} icona="mind" titolo="Diario" area="mind" azione=${["Apri", "Apri il Diario", () => nav.mostra("mindHome")]}><div class="stato"><span><${Icona} nome=${fatto ? "tick" : "mind"} lato=${26} /></span><div><b class="grande">${s(fatto ? "Check-in fatto" : "Check-in di oggi")}</b><small>${s(fatto ? "Le risposte restano nel Diario." : "Cinque domande, meno di un minuto")}</small></div></div><span class="spazio" />
    <ul class="righe">${vai("Scrivi", "pencil", "Una pagina, un ricordo, un pensiero", () => nav.chiedi("write", "journal.free"))}${vai("Medita", "lungs", "Una pausa o un percorso guidato", () => nav.chiedi("pause"))}${vai("Cambia il check-in", "swap", "Riapre le cinque domande", () => setModifica(true))}</ul><//>`;
}

// ── Calorie e macro, come la persona ha scelto di vederli.
/** Il totale del giorno: quello importato, se conta. */
export const totaliDi = (g) => (g?.imported?.counts ? g.imported : g?.totals) ?? {};
export const MACRO = [["Proteine", "protein"], ["Carboidrati", "carbs"], ["Grassi", "fat"]];
export function Calorie({ c }) {
  const g = get("nutrition.diary.day", { date: oggi() }), ob = g?.goal, t = totaliDi(g), mostra = (k) => !ob || (ob.visible ?? "kcal macros").includes(k), mira = ob?.kcal ?? 0;
  const grande = c.span === "large", largo = grande && c.dentro > 560, lato = !c.alto ? 124 : largo ? 200 : Math.min(176, italiano && ob?.carbs && c.dentro < 320 ? Math.max(118, c.dentro * 0.41) : Math.max(124, c.dentro * 0.46)), scritta = html`<b class="grande">${kc(t.kcal)}</b><small>${mira > 0 ? f("di %@ kcal", kc(mira)) : s("kcal oggi")}</small>`;
  // Chi ha nascosto le calorie non le trova neanche qui: resta se il pasto è registrato o previsto (MacKcalTile).
  const delPasto = (m) => (m.eaten_kcal > 0 ? (mostra("kcal") ? `${kc(m.eaten_kcal)} kcal` : s("Registrato")) : m.planned_kcal > 0 ? (mostra("kcal") ? f("%@ pianificate", kc(m.planned_kcal)) : s("Nel tuo piano")) : "—");
  const pasti = html`<ul class="righe pasti">${(g?.meals ?? []).map((m) => html`<li><b>${s(m.meal)}</b><small>${delPasto(m)}</small></li>`)}</ul>`;
  return html`<${Riquadro} icona="food" titolo="Nutrizione" area="nutrition" azione=${["Apri", "Apri Nutrizione", () => nav.mostra("nutHome")]}>${g && html`<div class=${"calorie" + (largo ? " larga" : "")}>
    ${mostra("kcal") && (mira > 0 ? html`<${Anello} valore=${t.kcal ?? 0} traguardo=${mira} lato=${lato}>${scritta}<//>` : html`<div class="anello" style=${{ width: lato + "px", height: lato + "px" }}><div>${scritta}</div></div>`)}
    ${mostra("macros") && html`<div class="macri">${MACRO.map(([nome, k]) => html`<${Macro} key=${k} nome=${nome} valore=${t[k] ?? 0} traguardo=${ob?.[k]} />`)}</div>`}${largo && pasti}</div>
    ${!largo && (grande || c.alto) && pasti}${g.imported?.counts && html`<small>${s("Totale importato")}</small>`}${mira === 0 && html`<p><${Tasto} tipo="collega" onClick=${() => nav.mostra("nutHome")}>Scegli un obiettivo<//></p>`}`}<//>`;
}

// ── La settimana per area: nessun conteggio e nessuna percentuale.
function Settimana({ sett, record, c }) {
  const nomi = c.dentro > 560 || c.span === "wide", giorni = sett.days ?? [];
  return html`<${Riquadro} icona="calendar" titolo="La tua settimana"><table class=${"settimana" + (nomi ? "" : " senza-nomi")}><thead><tr><td />${giorni.map((d) => html`<th scope="col" class=${d === oggi() ? "oggi" : ""} aria-label=${dataLunga(d)}>${giornoLungo(d)[0]}</th>`)}</tr></thead>
    <tbody>${sett.areas.map((a) => html`<tr key=${a.area} class=${"area-" + a.area}><th scope="row" title=${s(TITOLI[a.area])}><${Icona} nome=${AREE[a.area][1]} lato=${19} /><span class=${nomi ? "" : "solo-voce"}>${s(TITOLI[a.area])}</span></th>${giorni.map((d, i) => html`<td><i class=${a.done[i] ? "si" : d === oggi() ? "oggi" : ""} role="img" aria-label=${s(a.done[i] ? "Registrato" : "Niente")}>${a.done[i] && html`<${Accende} dopo=${0.2}><${Icona} nome="tick" lato=${15} /><//>`}</i></td>`)}</tr>`)}</tbody></table>
    ${c.span === "wide" && record && html`<hr /><div class="record area-training"><${Icona} nome="record" lato=${40} /><div><b>${f("Record: %@, %@ kg × %lld", s(record.name), n(record.load_kg, 2), record.reps ?? 0)}</b><small>${giornoLungo(record.date)}</small></div></div>`}<//>`;
}

// ── La giornata
const ATTIVITA = { strength: "Pesistica", stretch: "Mobilità", timer: "Timer", run: "Corsa" };
const VOCI_DIARIO = { gratitude: "Gratitudine", thought_dump: "Pensiero libero", journal: "Scrittura", breathing: "Respiro", pause: "Pausa", reframe: "Un altro punto di vista" };
function voce(e) {
  const titolo = e.kind === "checkin" ? s("Come va oggi?") : s(e.title), att = ATTIVITA[e.type] ?? (e.sport === "run" ? "Corsa" : null), qnd = e.kind === "meal" ? s({ Colazione: "Mattina", Pranzo: "A pranzo" }[e.title] ?? "Sera") : e.kind === "deadline" ? s(e.overdue ? "Scadenza superata" : "Oggi") : e.time ?? s("Oggi");
  const corta = { checkin: () => s("check-in"), measure: () => s("misure"), meal: () => titolo.toLowerCase(), entry: () => s(VOCI_DIARIO[e.title] ?? e.title).toLowerCase(), workout: () => (!att ? titolo : titolo.toLowerCase().includes(s(att).toLowerCase()) ? titolo : `${s(att)}, ${titolo}`) }[e.kind]?.() ?? titolo;
  const dett = { session: () => [quanti(e.exercises ?? 0, "1 esercizio", "%lld esercizi"), e.sets > 0 && quanti(e.sets, "1 serie", "%lld serie")].filter(Boolean).join(", "), resume: () => s("La seduta è rimasta aperta"), appointment: () => e.place ?? "" }[e.kind]?.() ?? "";
  return { e, titolo, corta, quando: qnd, dett, azione: { session: "Inizia", resume: "Riprendi", meal: e.planned ? "Conferma" : "Aggiungi", checkin: "Rispondi" }[e.kind] ?? "Apri", vai: () => nav.chiedi({ session: "session", resume: "resume", appointment: "appointment", deadline: "deadline", meal: "meal" }[e.kind] ?? "checkin", e.kind === "meal" ? e.title : e.id) };
}
export function Giornata({ pag, si, c }) {
  const diario = get("nutrition.diary.day", { date: oggi() }), calorie = !!diario && (diario.goal?.visible ?? "kcal").includes("kcal");
  const g = get("today.day", { date: oggi(), now: adesso() }), doppia = (e) => (["session", "resume"].includes(e.kind) ? si.has("adesso") : e.kind === "checkin" && si.has("diario"));
  const fatte = (pag.done ?? []).map(voce), poi = [pag.now, ...(pag.later ?? [])].filter((e) => e && !doppia(e)).map(voce), per = Math.max(1, Math.floor((c.dentro + 10) / 262)), posto = per * Math.max(2, Math.floor((c.interno - 66) / 54));
  const aperte = poi.slice(0, posto), tenute = posto > aperte.length ? fatte.slice(-(posto - aperte.length)) : [], resto = fatte.slice(0, fatte.length - tenute.length), piu = (pag.more ?? 0) + poi.length - aperte.length, voci = [...tenute.map((v) => [v, true]), ...aperte.map((v) => [v, false])];
  const conta = [...resto.reduce((m, v) => m.set(v.corta, (m.get(v.corta) ?? 0) + 1), new Map())].map(([k, q]) => (q > 1 ? `${k} (${q})` : k)).join(", ");
  const riassunto = [conta && f("Già fatto: %@", conta), piu === 1 ? s("E un’altra cosa, nella pagina della sua area.") : piu > 1 && f("E altre %lld, nelle pagine delle loro aree.", piu)].filter(Boolean).join(" · ");
  const sotto = ([v, ok]) => { const e = v.e; if (!ok) return e.kind === "meal" && e.planned ? s("Nel tuo piano") : e.kind === "checkin" ? s("Cinque domande") : e.kind === "deadline" ? v.quando : [v.quando, e.kind === "meal" ? "" : v.dett].filter(Boolean).join(" · "); const k = e.kind === "meal" && calorie ? (g?.timeline ?? g?.agenda ?? []).find((x) => x.kind === "meal" && x.title === e.title)?.kcal : null; return [e.time, k != null && `${kc(k)} kcal`].filter(Boolean).join(" · ") || s("Fatto oggi"); };
  return html`<${Riquadro} icona="timer" titolo="La giornata" coda=${c.dentro > 560 && riassunto && html`<small class="riassunto">${riassunto}</small>`}>${c.dentro <= 560 && riassunto && html`<small class="riassunto alto">${riassunto}</small>`}<${Righello} r=${g?.ruler} />
    ${!voci.length && html`<p class="sub">${s("Oggi non c’è ancora niente di registrato.")}</p>`}<ul class="giornata" style=${{ gridTemplateColumns: `repeat(${Math.min(per, Math.max(1, voci.length))}, minmax(0, 1fr))` }}>${voci.map((x, i) => { const [v, ok] = x; return html`<li class=${"area-" + v.e.area + (i % Math.min(per, voci.length) ? "" : " prima")}><${Glifo} nome=${AREE[v.e.area]?.[1] ?? "calendar"} /><span><b>${ok ? maiuscola(v.corta) : v.titolo}</b><small>${sotto(x)}</small></span>${ok ? html`<span class="tinta" role="img" aria-label=${s("Fatto")}><${Icona} nome="tick" lato=${18} /></span>` : html`<${Tasto} tipo="collega" etichetta=${`${s(v.azione)}, ${v.titolo}`} onClick=${v.vai}>${v.azione}<//>`}</li>`; })}</ul><//>`;
}
/** Dalle 6 alle 22: pieno ciò che è registrato, tratteggiato ciò che è previsto. */
const Righello = ({ r }) => html`<div class="righello" aria-hidden="true"><s />${Array.from({ length: 65 }, (_, i) => html`<i class=${i % 8 ? "" : "lunga"} style=${{ left: (i / 64) * 100 + "%" }} />`)}${Array.from({ length: 9 }, (_, i) => html`<em style=${{ left: (i / 8) * 100 + "%" }}>${String(6 + i * 2).padStart(2, "0")}</em>`)}${(r?.events ?? []).map((e) => html`<b class=${`area-${e.area}${e.planned ? " previsto" : ""}`} style=${{ left: (e.pos ?? 0) * 100 + "%" }} />`)}${r?.now?.in_range && html`<u style=${{ left: r.now.pos * 100 + "%" }} /><strong style=${{ left: `clamp(24px, ${r.now.pos * 100}%, calc(100% - 24px))` }}>${r.now.time}</strong>`}</div>`;

// ── Archivio ancora vuoto
function Comincia({ a }) {
  const [chiede, setChiede] = useState(false), invito = (area, titolo, che, fn) => html`<li class=${"area-" + area}><button type="button" onClick=${fn}><${Icona} nome=${AREE[area]?.[1] ?? "more"} lato=${20} /><span><b>${s(titolo)}</b><small>${s(che)}</small></span><${Icona} nome="chev" lato=${14} /></button></li>`;
  return html`<${Scheda} classe="comincia"><h2>${s("Comincia da qui")}</h2><p class="sub">${s("Non c'è ancora niente da mostrare. Aggiungi qualcosa e la giornata prende forma.")}</p><ul>${a.includes("nutrition") && invito("nutrition", "Aggiungi un pasto", "Registra cosa mangi e vedi le kcal sull'obiettivo", () => nav.chiedi("food"))}${a.includes("training") && invito("training", "Crea una scheda", "La prossima seduta comparirà qui", () => nav.chiedi("nuovaScheda"))}${a.includes("health") && invito("health", "Apri Salute", "Appuntamenti, documenti e scadenze", () => nav.mostra("healthOverview"))}
      ${invito("more", "Carica i dati di prova", "Una giornata inventata per provare l'app; si cancellano da Impostazioni", () => setChiede(true))}</ul>
    <button type="button" class="piu-tardi" onClick=${() => scrivi("today.first_run.done")}>${s("Più tardi")}</button>
    ${chiede && html`<${Chiede} titolo="Caricare i dati di prova?" testo="I dati di prova prendono il posto dell'archivio attuale. L'app prova prima a salvarne una copia di sicurezza." fatto="Sostituisci con i dati di prova" fai=${caricaProva} chiudi=${() => setChiede(false)} />`}<//>`;
}
