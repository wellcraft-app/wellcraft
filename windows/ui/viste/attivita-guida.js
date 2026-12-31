// «Nuovo programma» di cardio e di mobilità (apple/App/PlanGuide.swift): una domanda alla volta. Ciò che l'app sa già si mostra e non si chiede.
// Il programma lo compone il nucleo (`plans.generate`), che non scrive: si salva solo con «Salva e attiva».
import { html, useEffect, useLayoutEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, leggi, calcola, prova } from "../nucleo.js";
import { parteAccesa } from "../nav.js";
import { s, f, nucleo } from "../lingua.js";
import { oggi, sposta, scritto } from "../formati.js";
import { Tasto, Icona, Menu, Interruttore, Passo, Foglio, useLarga, useNonSalvato } from "../componenti.js";
import { anima } from "../movimento.js";
import { daRegistrare, sportDi, miglia, MIGLIO } from "./attivita-comune.js";
import { ZONE, nomeZona } from "./attivita-stretching.js";
import { WeekBoard, WeekIssues, voci, stessa, giorno, giorni, areaTesto, nomeSeduta, nomeProposto } from "./attivita-settimana.js";

const BASTA = 3;   // da quante registrazioni la durata si legge da lì, e «Quanto fai adesso?» non serve
/** Ciò che WellCraft sa già quando la guida si apre. */
async function sa() {
  const k = { pesi: 0, giorniPesi: [], sport: daRegistrare(), cardio: {}, recenti: {}, conPesi: parteAccesa("strength") };
  if (k.conPesi) { const p = (await leggi("training.programs.list"))?.find((x) => x.active); if (p) { const g = ((await leggi("training.programs.get", { id: p.id }))?.days ?? []).filter((x) => x.kind !== "rest"); k.pesi = g.length; k.giorniPesi = [...new Set(g.flatMap((x) => (x.weekdays ?? "").split(",").map(Number).filter(Boolean)))].sort(); } }
  if (parteAccesa("cardio")) { const p = await leggi("plans.get", { area: "cardio" }); if (p && !p.legacy) for (const x of p.sessions ?? []) if (k.sport.some((q) => q.id === x.sport)) k.cardio[x.sport] = (k.cardio[x.sport] ?? 0) + Math.max(1, (x.weekdays ?? []).length); }
  await Promise.all(k.sport.map(async (x) => { k.recenti[x.id] = ((await leggi("cardio.list", { sport: x.id, from: sposta(oggi(), -30), to: oggi() })) ?? []).filter((a) => a.duration_s > 0).length; }));
  return k;
}
const VUOTE = { goal: "regular", distance: "", counts: {}, order: [], strength: null, strengthDays: [], days: [], priority: "even", levels: {}, minutes: 30, times: 2, stretch: 5, otherCardio: false, zones: [], own: [], routine: "", when: "any" };
const conta = (a, sport, n) => { const counts = { ...a.counts }; if (n) counts[sport] = n; else delete counts[sport]; return { ...a, counts, order: n ? (a.order.includes(sport) ? a.order : [...a.order, sport]) : a.order.filter((x) => x !== sport) }; };
const tutte = (a) => Object.values(a.counts).reduce((t, x) => t + x, 0);
const pesi = (a, k) => (k.conPesi ? a.strength ?? k.pesi : 0);
const daDire = (a, k) => a.order.filter((x) => (k.recenti[x] ?? 0) < BASTA);
const cifra = (x) => { const v = String(x).trim().replace(",", "."); return v === "" || Number.isNaN(+v) ? null : +v; };
/** Le domande da fare, nell'ordine. Le altre sono già risolte. */
function passi(area, a, k) {
  const n = pesi(a, k), chiede = k.conPesi && (k.pesi === 0 || a.strength !== null);
  if (area === "cardio") return ["goal", "sports", chiede && "strength", n > 0 && (!k.giorniPesi.length || n !== k.pesi) && "strength_days", "days", n > 0 && "priority", daDire(a, k).length > 0 && "level", "minutes"].filter(Boolean);
  const noto = Object.keys(k.cardio).length > 0 && !a.otherCardio;
  return ["times", "stretch", chiede && "strength", k.sport.length > 0 && !noto && "cardio", "zones", "own", (n > 0 || tutte(a) > 0 || noto) && "when"].filter(Boolean);
}
function richiesta(area, a, k) {
  const p = passi(area, a, k), r = { area };
  if (p.includes("strength")) r.strength_sessions = pesi(a, k);
  if (p.includes("strength_days") && a.strengthDays.length) r.strength_weekdays = a.strengthDays;
  if (area === "cardio") {
    Object.assign(r, { goal: a.goal, minutes: a.minutes, weekdays: a.days });
    if (a.goal === "distance" && cifra(a.distance) !== null) r.distance_m = cifra(a.distance) * (miglia() ? MIGLIO : 1000);
    if (p.includes("priority")) r.priority = a.priority;
    r.sports = a.order.map((x) => ({ sport: x, count: a.counts[x] ?? 0, ...((k.recenti[x] ?? 0) < BASTA ? { level: a.levels[x] ?? "beginner" } : {}) }));
  } else {
    Object.assign(r, { times: a.times, minutes: a.stretch, zones: a.zones });
    if (p.includes("cardio")) r.sports = a.order.map((x) => ({ sport: x, count: a.counts[x] ?? 0 }));
    if (p.includes("when")) r.when = a.when;
    if (a.own.length) r.own = a.own.map((m) => ({ name: m.name, seconds: m.seconds, sides: m.both ? 2 : 1, ...(m.zone ? { zone: m.zone } : {}) }));
    if (a.routine.startsWith("id:")) r.routine = { id: +a.routine.slice(3) }; else if (a.routine.startsWith("key:")) r.routine = { key: a.routine.slice(4) };
  }
  return r;
}
/** Le risposte del programma attivo, se l'ha fatto la guida: si riparte da lì. Pesistica e cardio degli altri si rileggono sempre. */
function daRisposte(j, area, k) {
  let a = { ...VUOTE }; if (!j) return a;
  if (area === "cardio") {
    Object.assign(a, { goal: j.goal ?? a.goal, priority: j.priority ?? a.priority, minutes: j.minutes ?? a.minutes, days: [...new Set(j.weekdays ?? [])].sort(), distance: j.distance_m != null ? scritto(j.distance_m / (miglia() ? MIGLIO : 1000), 2) : "" });
    for (const x of j.sports ?? []) if (k.sport.some((q) => q.id === x.sport)) { a = conta(a, x.sport, x.count ?? 0); if (x.level) a.levels = { ...a.levels, [x.sport]: x.level }; }
  } else Object.assign(a, { times: j.times ?? a.times, stretch: j.minutes ?? a.stretch, when: j.when ?? a.when, zones: j.zones ?? [], own: (j.own ?? []).map((m) => ({ name: m.name, seconds: m.seconds ?? 30, both: m.sides === 2, zone: m.zone ?? "" })) });
  return a;
}
// ── Il programma proposto, con la settimana in cui cade. Finché non si salva, spostamenti e «Lascia così» restano qui.
const notaNucleo = (x, fuori) => { if (x.startsWith("Con questo tempo restano fuori")) return f("Con questo tempo restano fuori: %@.", fuori.map((z) => nomeZona(z).toLowerCase()).join(", ")); const m = /^«(.*)» dura più di una seduta/.exec(x); return m ? f("«%@» dura più di una seduta: non è entrato.", s(m[1])) : nucleo(x); };
async function componi(area, a, k) {
  const chiesto = richiesta(area, a, k), r = await calcola("plans.generate", { date: oggi(), ...chiesto }); if (!r.ok) return r;
  // Nomi salvati nella lingua di chi legge: da lì in poi sono suoi.
  const p = { ...r.data.plan, name: nomeProposto(r.data.plan.name), sessions: r.data.plan.sessions.map((x) => ({ ...x, name: nomeSeduta(x.name) })) };
  return { ok: true, data: { plan: p, week: r.data.week, strengthDays: r.data.strength_days ?? [], detto: Object.fromEntries(Object.entries(chiesto).filter(([q]) => q.startsWith("strength_"))), notes: (r.data.notes ?? []).map((x) => notaNucleo(x, r.data.left_out ?? [])), kept: [], prima: [] } };
}
async function cambiaBozza(d, i, modifica) {
  if (!d.plan.sessions[i]) return { ok: true, data: d };
  const plan = { ...d.plan, sessions: d.plan.sessions.map((x, q) => (q === i ? modifica(x) : x)) };
  // Il nome si può svuotare mentre si scrive: non deve fermare il controllo.
  const r = await calcola("week.check", { ...d.detto, plan: d.plan.name.trim() ? plan : { ...plan, name: areaTesto(plan.area) }, date: oggi() });
  return r.ok ? { ok: true, data: { ...d, plan, week: r.data, kept: [], prima: [...d.prima, { plan: d.plan, week: d.week, kept: d.kept }] } } : r;
}
const mostrata = (d) => ({ ...d.week, conflicts: (d.week.conflicts ?? []).map((c) => ({ ...c, kept: d.kept.includes(c.key) })) });
/** Salva e attiva. Ciò che era stato lasciato così si ricorda anche nella settimana vera. */
async function salvaBozza(d) {
  const r = await prova("plans.save", { ...d.plan, activate: true, date: oggi(), ...(d.plan.name.trim() ? {} : { name: areaTesto(d.plan.area) }), ...(d.strengthDays.length ? { strength_days: d.strengthDays } : {}) }); if (!r.ok) return r;
  const segno = (c) => [c.rule, c.day ?? 0, ...(c.sessions ?? []).map((x) => nomeSeduta(x.name))].join("|"), miei = new Set((d.week.conflicts ?? []).filter((c) => d.kept.includes(c.key)).map(segno));
  for (const c of r.data.conflicts ?? []) if (!c.kept && miei.has(segno(c))) await prova("week.keep", { key: c.key, date: oggi() });
  return r;
}

const CORTE = { goal: "Obiettivo", sports: "Attività", strength: "Pesistica", strength_days: "Giorni di pesistica", days: "Giorni di cardio", priority: "Che cosa viene prima", level: "Quanto fai adesso", minutes: "Durata", times: "Volte a settimana", stretch: "Durata", cardio: "Cardio", zones: "Zone", own: "Esercizi tuoi", when: "Momento" };
const TITOLI = { goal: "Che cosa vuoi fare?", sports: "Quali attività, e quante volte ciascuna?", strength: "Quante volte fai pesistica?", strength_days: "In quali giorni fai pesistica?", days: "Quali giorni hai per il cardio?", priority: "Che cosa viene prima?", level: "Quanto fai adesso?", minutes: "Quanto tempo hai per seduta?", times: "Quante volte a settimana?", stretch: "Quanto tempo ogni volta?", cardio: "Che cardio fai, e quante volte?", zones: "Zone su cui vuoi lavorare", own: "Vuoi inserire esercizi tuoi?", when: "Quando preferisci farla?" };
const AIUTI = { sports: "In una settimana. Si possono unire più attività.", strength: "Vale solo per questa proposta: la tua scheda non cambia.", strength_days: "Servono a mettere il cardio nei giorni giusti. Salvando si scrivono anche nella tua scheda.", days: "Scegli i giorni che hai, oppure lascia le sedute in sequenza.", priority: "Conta quando pesistica e cardio cadono nello stesso giorno.", level: "Serve a scegliere la durata di partenza.", times: "Due volte è un punto di partenza: si cambia quando vuoi.", cardio: "In una settimana. Se non ne fai, vai avanti.", zones: "Scegline quante vuoi.", own: "Facoltativo. Entrano per primi, il resto viene dal catalogo." };
const LIVELLI = [["beginner", "Comincio ora"], ["sometimes", "Ogni tanto"], ["regular", "Con regolarità"]];
const CAMPO = { goal: "goal", priority: "priority", when: "when", stretch: "stretch", minutes: "minutes" };
const opzioni = (p) => p === "goal" ? [["regular", s("Muovermi con regolarità")], ["endurance", s("Avere più resistenza")], ["distance", s("Arrivare a una distanza")]] : p === "priority" ? [["strength", s("La pesistica")], ["cardio", s("Il cardio")], ["even", s("Alla pari")]]
  : p === "when" ? [["after", s("Dopo l’allenamento")], ["apart", s("In un momento a parte"), s("Nei giorni con meno sedute.")], ["any", s("È indifferente")]] : p === "stretch" ? [5, 10, 15].map((n) => [n, f("%lld minuti", n)]) : p === "minutes" ? [...[20, 30, 45].map((n) => [n, f("%lld minuti", n)]), [60, s("60 minuti o più")]] : [];
const volte = (n) => (n === 1 ? s("1 volta a settimana") : f("%lld volte a settimana", n));
const elencoSport = (q, ordine) => ordine.filter((x) => q[x]).map((x) => `${s(sportDi(x).nome)} ${q[x]}`).join(", ");

/** La finestra della guida: 980 × 720. `fatto(risposta | null)`. */
export const Guida = ({ area, fatto }) => html`<${Foglio} titolo=${area === "cardio" ? "Nuovo programma di cardio" : "Nuovo programma di mobilità"} chiudi=${() => fatto(null)} senzaTesta classe="stanza area-training"><${Domande} area=${area} fatto=${fatto} /><//>`;
function Domande({ area, fatto }) {
  const [k, setK] = useState(null), [a, setA] = useState(VUOTE), [passo, setPasso] = useState(""), [bozza, setBozza] = useState(null), [errore, setErrore] = useState(null), [mio, setMio] = useState({ name: "", seconds: 30, both: false, zone: "" }), prima = useRef(VUOTE), [d, larga] = useLarga(), q = useRef(), vista = useRef("");
  useEffect(() => { (async () => { const x = await sa(), ora = await leggi("plans.get", { area }), r = daRisposte(ora?.answers, area, x); prima.current = r; setA(r); setK(x); setPasso(passi(area, r, x)[0]); })(); }, []);
  useNonSalvato(k && (bozza || JSON.stringify(a) !== JSON.stringify(prima.current)));
  // La domanda nuova compare in dissolvenza e la tastiera va lì.
  const chiave = bozza ? "pronto" : passo;
  useLayoutEffect(() => { if (vista.current && vista.current !== chiave) anima(q.current, [{ opacity: 0 }, { opacity: 1 }], "fade"); vista.current = chiave; q.current?.querySelector("[data-fuoco]")?.focus({ preventScroll: true }); }, [chiave]);
  if (!k) return html`<div ref=${d} />`;
  const lista = passi(area, a, k), i = Math.max(0, lista.indexOf(passo)), ultimo = i === lista.length - 1, ampia = larga > 700, metti = (x) => setA((v) => ({ ...v, ...x }));
  const vai = (p) => { setPasso(p); setErrore(null); setBozza(null); }, indietro = () => (bozza ? vai(lista.at(-1)) : i > 0 && vai(lista[i - 1]));
  const manca = passo === "goal" && a.goal === "distance" && !((m) => m >= 100 && m <= 500000)((cifra(a.distance) ?? 0) * (miglia() ? MIGLIO : 1000)) ? "Scrivi a che distanza vuoi arrivare." : passo === "sports" && !tutte(a) ? "Scegli almeno una seduta." : null;
  const aggiungiMio = (v = a) => { const n = mio.name.trim(); if (!n) return v; const x = { ...v, own: [...v.own, { ...mio, name: n.slice(0, 80) }] }; setA(x); setMio({ name: "", seconds: 30, both: false, zone: "" }); return x; };
  async function avanti() {
    if (bozza) { const r = await salvaBozza(bozza); if (r.ok) fatto(r.data); else setErrore(r.error.message); return; }
    const v = passo === "own" ? aggiungiMio() : a;
    if (manca) return setErrore(s(manca));
    if (!ultimo) return vai(lista[i + 1]);
    if (area === "cardio" && !tutte(v)) { vai("sports"); return setErrore(s("Scegli almeno una seduta.")); }
    const r = await componi(area, v, k); if (r.ok) { setBozza(r.data); setErrore(null); } else setErrore(r.error.message);
  }
  const cambia = async (fn) => { const r = await fn(bozza); if (r.ok) { setBozza(r.data); setErrore(null); } else setErrore(r.error.message); };
  const tieni = (c, si) => setBozza({ ...bozza, kept: si ? [...bozza.kept, c.key] : bozza.kept.filter((x) => x !== c.key) });
  const muovi = (x, g) => x.area === area && (x.day || g) && cambia((b) => cambiaBozza(b, x.index, (z) => ({ ...z, weekdays: [...new Set([...x.weekdays.filter((v) => v !== x.day), ...(g ? [g] : [])])].sort() })));
  const fai = (c, p) => { if (p.kind === "move") { const x = voci(bozza.week).find((v) => stessa(v, p) && v.day === p.from); if (x && p.to) muovi(x, p.to); } else if (p.kind === "order") tieni(c, true); else if (p.kind === "target") { if (p.index != null && p.target_m != null) cambia((b) => cambiaBozza(b, p.index, (z) => ({ ...z, target_m: p.target_m }))); } else vai(area === "cardio" ? "sports" : "times"); };
  const sequenze = [...(get("training.stretch.list") ?? []).map((x) => ["id:" + x.id, x.name]), ...(get("training.stretch.library") ?? []).map((x) => ["key:" + x.key, x.name])];
  const risposta = (p) => { switch (p) {
    case "goal": case "priority": case "minutes": case "stretch": case "when": return opzioni(p).find((o) => o[0] === a[CAMPO[p]])?.[1] ?? "";
    case "sports": case "cardio": return tutte(a) ? elencoSport(a.counts, a.order) : s("Nessuno");
    case "strength": return volte(pesi(a, k)); case "strength_days": return a.strengthDays.length ? giorni(a.strengthDays) : s("Non ho giorni fissi"); case "days": return a.days.length ? giorni(a.days) : s("In sequenza"); case "times": return volte(a.times);
    case "zones": return a.zones.length ? a.zones.map(nomeZona).join(", ") : s("Un po’ tutto"); case "own": { const r = sequenze.find((x) => x[0] === a.routine), l = [...a.own.map((m) => m.name), ...(r ? [s(r[1])] : [])]; return l.length ? l.join(", ") : s("Nessuno"); }
    default: return daDire(a, k).map((x) => s(LIVELLI.find((l) => l[0] === (a.levels[x] ?? "beginner"))[1])).join(", "); } };
  const piede = html`${errore && html`<small class="errore" role="alert">${errore}</small>`}<footer><${Tasto} onClick=${() => fatto(null)}>Annulla<//><span class="spazio" />${(i > 0 || bozza) && html`<${Tasto} onClick=${indietro}>${bozza ? "Modifica le risposte" : "Indietro"}<//>`}<button type="submit" class="tasto primario">${s(bozza ? "Salva e attiva" : ultimo ? "Vedi la settimana" : "Avanti")}</button></footer>`;
  return html`<div ref=${d}><form class="guida" onSubmit=${(e) => { e.preventDefault(); avanti(); }}><header><h2 class="sub">${s(area === "cardio" ? "Nuovo programma di cardio" : "Nuovo programma di mobilità")}</h2>${!bozza && html`<small>${f("Passo %lld di %lld", i + 1, lista.length)}</small>`}</header>
    ${bozza ? html`<div class="proposta-piano" ref=${q}>${proposta()}</div>${piede}` : html`${!ampia && html`<div class="avanzamento" aria-hidden="true"><i style=${{ width: ((i + 1) / lista.length) * 100 + "%" }} /></div>`}<div class="guida-corpo">
      ${ampia && html`<nav class="risposte">${lista.map((p, n) => html`<button type="button" key=${p} class=${n === i ? "su" : ""} disabled=${n > i} title=${n > i ? null : risposta(p)} aria-current=${n === i ? "step" : null} onClick=${() => vai(p)}><small>${s(CORTE[p])}</small><span>${n > i ? "—" : risposta(p)}</span></button>`)}</nav>`}
      <div class="domanda-guida"><div class="quesito" ref=${q} key="q"><div class="testa-quesito"><h2 class="grande">${s(TITOLI[passo])}</h2>${AIUTI[passo] && html`<p class="sub">${s(AIUTI[passo])}</p>`}</div>${passo === lista.find((x) => x === "sports" || x === "times") && noto()}${contenuto()}</div>${piede}</div></div>`}</form></div>`;

  /** Ciò che l'app sa già: si vede, e si cambia solo se serve. */
  function noto() {
    const p = k.conPesi && k.pesi > 0 && a.strength === null, c = area === "mobility" && Object.keys(k.cardio).length > 0 && !a.otherCardio;
    const riga = (titolo, testo, fn) => html`<div><p><b>${s(titolo)}</b><small>${testo}</small></p><${Tasto} tipo="collega" aria-label=${`${s("Cambia")}, ${s(titolo)}`} onClick=${fn}>Cambia<//></div>`;
    return (p || c) && html`<div class="gia-noto"><small class="forte">${s("WellCraft lo sa già")}</small>
      ${p && riga("Pesistica", (k.pesi === 1 ? s("Hai 1 seduta a settimana") : f("Hai %lld sedute a settimana", k.pesi)) + (k.giorniPesi.length ? ": " + giorni(k.giorniPesi) : ""), () => { metti({ strength: k.pesi }); vai("strength"); })}
      ${c && riga("Cardio", elencoSport(k.cardio, k.sport.map((x) => x.id)), () => { let v = { ...a, otherCardio: true }; for (const x of k.sport) v = conta(v, x.id, k.cardio[x.id] ?? 0); setA(v); vai("cardio"); })}</div>`;
  }
  /** Scelta singola: tocco, oppure frecce e Invio. */
  function scelte(p) {
    const l = opzioni(p), v = a[CAMPO[p]], tasti = (e) => { const g = { ArrowUp: -1, ArrowDown: 1 }[e.key]; if (g) { e.preventDefault(); metti({ [CAMPO[p]]: l[Math.min(l.length - 1, Math.max(0, l.findIndex((o) => o[0] === v) + g))][0] }); } else if (e.key === "ArrowLeft") { e.preventDefault(); indietro(); } else if (e.key === "Enter" && e.target === e.currentTarget) { e.preventDefault(); avanti(); } };
    return html`<div class="guida-scelte" role="radiogroup" tabindex="0" data-fuoco aria-label=${s(TITOLI[p])} onKeyDown=${tasti}>${l.map((o) => html`<button type="button" tabindex="-1" role="radio" key=${o[0]} aria-checked=${o[0] === v} class=${o[0] === v ? "su" : ""} onClick=${() => { metti({ [CAMPO[p]]: o[0] }); setErrore(null); }}><span><b>${o[1]}</b>${o[2] && html`<small>${o[2]}</small>`}</span><${Icona} nome="tick" lato=${18} /></button>`)}</div>`;
  }
  function numeri(da, fino, v, set) {
    const tasti = (e) => { const g = { ArrowLeft: -1, ArrowRight: 1 }[e.key]; if (g) { e.preventDefault(); set(Math.min(fino, Math.max(da, v + g))); } else if (e.key === "Enter" && e.target === e.currentTarget) { e.preventDefault(); avanti(); } };
    return html`<div class="guida-numeri" role="radiogroup" tabindex="0" data-fuoco aria-label=${s(TITOLI[passo])} onKeyDown=${tasti}>${Array.from({ length: fino - da + 1 }, (_, n) => da + n).map((n) => html`<button type="button" tabindex="-1" role="radio" key=${n} aria-checked=${n === v} aria-label=${volte(n)} class=${n === v ? "su" : ""} onClick=${() => set(n)}>${n}</button>`)}</div>`;
  }
  /** Scelte che si accendono e si spengono: giorni e zone. */
  function spunte(l, su, tocca) { return html`<div class=${"guida-spunte" + (l.length === 1 ? " una" : "")}>${l.map(([v, t]) => html`<button type="button" key=${v} aria-pressed=${su(v)} class=${su(v) ? "su" : ""} onClick=${() => tocca(v)}><span>${t}</span><${Icona} nome="tick" lato=${15} /></button>`)}</div>`; }
  function sette(v, set) { return spunte([1, 2, 3, 4, 5, 6, 7].map((g) => [g, giorno(g)]), (g) => v.includes(g), (g) => set(v.includes(g) ? v.filter((x) => x !== g) : [...v, g].sort())); }
  function contenuto() { switch (passo) {
    case "goal": return html`${scelte("goal")}${a.goal === "distance" && html`<div class="fila distanza-guida"><input type="text" inputmode="decimal" aria-label=${s("Distanza da raggiungere")} placeholder=${s(miglia() ? "Miglia" : "Chilometri")} value=${a.distance} onInput=${(e) => metti({ distance: e.currentTarget.value })} /><span class="sub">${miglia() ? "mi" : "km"}</span></div>`}`;
    case "sports": case "cardio": return html`<div class="contatori">${k.sport.map((x) => { const n = a.counts[x.id] ?? 0, nome = s(x.nome); return html`<div key=${x.id}><span class=${n ? "forte" : ""}>${nome}</span><button type="button" class="tasto normale" disabled=${!n} aria-label=${`${s("Meno")}, ${nome}`} onClick=${() => setA(conta(a, x.id, n - 1))}><${Icona} nome="meno" lato=${17} /></button><b aria-label=${`${nome}, ${volte(n)}`}>${n}</b><button type="button" class="tasto normale" disabled=${n >= 7 || tutte(a) >= 14} aria-label=${`${s("Più")}, ${nome}`} onClick=${() => { setA(conta(a, x.id, n + 1)); setErrore(null); }}><${Icona} nome="plus" lato=${17} /></button></div>`; })}</div>`;
    case "strength": return numeri(0, 7, pesi(a, k), (n) => metti({ strength: n }));
    case "strength_days": return html`${spunte([["0", s("Non ho giorni fissi")]], () => !a.strengthDays.length, () => metti({ strengthDays: [] }))}${sette(a.strengthDays, (v) => metti({ strengthDays: v }))}${a.strengthDays.length > 0 && a.strengthDays.length !== pesi(a, k) && html`<small>${s("Giorni e sedute non sono in numero uguale: ogni seduta può cadere in uno di questi giorni.")}</small>`}`;
    case "days": return html`${spunte([["0", s("In sequenza")]], () => !a.days.length, () => metti({ days: [] }))}${sette(a.days, (v) => metti({ days: v }))}`;
    case "level": { const resto = a.order.filter((x) => (k.recenti[x] ?? 0) >= BASTA); return html`${daDire(a, k).map((x) => html`<div class="livello" role="group" key=${x} aria-label=${s(sportDi(x).nome)}><b>${s(sportDi(x).nome)}</b>${spunte(LIVELLI.map(([v, t]) => [v, s(t)]), (v) => (a.levels[x] ?? "beginner") === v, (v) => metti({ levels: { ...a.levels, [x]: v } }))}</div>`)}${resto.length > 0 && html`<small>${f("Per %@ la durata parte dalle tue registrazioni degli ultimi 30 giorni.", resto.map((x) => s(sportDi(x).nome)).join(", "))}</small>`}`; }
    case "times": return numeri(1, 7, a.times, (n) => metti({ times: n }));
    case "zones": return html`${spunte([["", s("Un po’ tutto")]], () => !a.zones.length, () => metti({ zones: [] }))}${spunte(ZONE.map((z) => [z, nomeZona(z)]), (z) => a.zones.includes(z), (z) => metti({ zones: a.zones.includes(z) ? a.zones.filter((x) => x !== z) : [...a.zones, z] }))}`;
    case "own": return html`${a.own.length > 0 && html`<div class="contatori">${a.own.map((m, n) => html`<div key=${n + m.name}><span><b>${m.name}</b><small>${[f("%lld secondi", m.seconds), m.both && s("due lati"), m.zone && nomeZona(m.zone)].filter(Boolean).join(" · ")}</small></span><button type="button" class="tasto tondo" aria-label=${f("Togli %@", m.name)} title=${s("Togli")} onClick=${() => metti({ own: a.own.filter((_, q) => q !== n) })}><${Icona} nome="x" lato=${15} /></button></div>`)}</div>`}
      <div class="proprio"><input type="text" aria-label=${s("Nome dell’esercizio")} placeholder=${s("Nome dell’esercizio")} value=${mio.name} onInput=${(e) => setMio({ ...mio, name: e.currentTarget.value })} /><div class="riga-modulo"><span>${f("%lld secondi", mio.seconds)}</span><${Passo} valore=${mio.seconds} passo=${5} min=${5} max=${600} nome="Durata" testo="" cambia=${(v) => setMio({ ...mio, seconds: v })} /></div>
        <${Interruttore} titolo="Un lato e poi l’altro" acceso=${mio.both} cambia=${(v) => setMio({ ...mio, both: v })} /><label class="riga-modulo"><span>${s("Zona")}</span><${Menu} valore=${mio.zone} cambia=${(v) => setMio({ ...mio, zone: v })} voci=${[["", "Nessuna"], ...ZONE.map((z) => [z, nomeZona(z)])]} /></label><div><${Tasto} disabled=${!mio.name.trim()} onClick=${() => aggiungiMio()}>Aggiungi l’esercizio<//></div></div>
      <label class="riga-modulo"><span>${s("Copia una sequenza")}</span><${Menu} valore=${a.routine} cambia=${(v) => metti({ routine: v })} voci=${[["", "Nessuna"], ...sequenze]} /></label>`;
    default: return scelte(passo); } }
  function proposta() {
    const w = mostrata(bozza);
    return html`<div class="testa-quesito"><h2 class="grande">${s("La tua settimana")}</h2><p class="sub">${s("È una proposta: non è ancora salvata. Qui si spostano solo le sedute del programma nuovo.")}</p></div>
      <label class="nome-programma"><small aria-hidden="true">${s("Nome del programma")}</small><input type="text" aria-label=${s("Nome del programma")} maxlength="80" value=${bozza.plan.name} onInput=${(e) => setBozza({ ...bozza, plan: { ...bozza.plan, name: e.currentTarget.value } })} /></label>
      <${WeekBoard} settimana=${w} fuoco=${area} movibile=${(x) => x.area === area} sposta=${muovi} />
      ${bozza.prima.length > 0 && html`<div><${Tasto} onClick=${() => { const p = bozza.prima.at(-1); setBozza({ ...bozza, plan: { ...p.plan, name: bozza.plan.name }, week: p.week, kept: p.kept, prima: bozza.prima.slice(0, -1) }); }}>Annulla l’ultima modifica<//></div>`}
      <${WeekIssues} settimana=${w} fai=${fai} tieni=${tieni} />
      ${area === "mobility" && html`<div class="esercizi-proposti"><h2>${s("Gli esercizi")}</h2>${bozza.plan.sessions.map((x, n) => html`<p key=${n}><b>${x.name}</b><span class="sub">${(x.items ?? []).map((q) => s(q.name)).join(", ")}</span></p>`)}</div>`}
      <div class="note-proposta">${bozza.notes.map((x) => html`<small key=${x}>${x}</small>`)}</div>`;
  }
}
