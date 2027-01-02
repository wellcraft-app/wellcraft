// «Nuova scheda»: la guida passo per passo (mac/App/MacProgramGuide.swift). Passi, risposte e richiesta sono quelli dell'iPhone (apple/App/TrainingCGuide.swift);
// la scheda la compone il nucleo (`training.programs.generate`). Niente si salva finché nell'editor non si preme «Salva».
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, calcola, prova } from "../nucleo.js";
import { s, f, nucleo, specie } from "../lingua.js";
import { Icona, Tasto, Testo, Menu, Spunta, Segmenti, Interruttore, Campo, Modulo, useLarga, useNonSalvato } from "../componenti.js";
import { useCambio } from "../movimento.js";
import { Corpo } from "../figura.js";
import { attrezzo } from "./pesistica-comune.js";
import { ScegliEsercizio } from "./schede-strumenti.js";

const VUOTE = { pick: { mode: "guided", goal: "Massa", style: "any", level: "intermediate", split: "auto", minutes: "60", gym: "current", reps: "fixed", rir_weeks: "fixed", rir_sets: "fixed", deload: "none", advanced: "no", sets: "auto" },
  sessions: 4, cycles: 4, byDay: false, dayMinutes: [], gear: null, more: [], less: [], include: [], equipment: {}, accessories: {}, balance: {}, reps: {}, reps2: {}, rir: {}, name: "", color: null, icon: null };
const MUSCOLI = ["Petto", "Schiena", "Spalle", "Bicipiti", "Tricipiti", "Quadricipiti", "Femorali", "Glutei", "Polpacci", "Addome"];
const MOSSE = [["hpush", "Spinta orizzontale"], ["vpush", "Spinta verticale"], ["hpull", "Tirata orizzontale"], ["vpull", "Tirata verticale"], ["squat", "Squat e affondi"], ["hinge", "Cerniera dell’anca"], ["accessories", "Accessori"]];
const PROPORZIONI = [["upper_lower", "Parte alta", "Parte bassa"], ["upper_compound", "Parte alta: multiarticolari", "Isolamento"], ["push_pull", "Spinta", "Tirata"], ["push_angle", "Spinta orizzontale", "Verticale"], ["pull_angle", "Tirata orizzontale", "Verticale"], ["lower_compound", "Parte bassa: multiarticolari", "Isolamento"], ["hip_knee", "Anca", "Quadricipiti"]];
const DIVISIONI = { auto: ["Nessuna preferenza", "Sceglie la guida in base alle sedute."], full_body: ["Corpo intero", "Ogni seduta allena tutto."], upper_lower: ["Parte alta e parte bassa", "Si comincia dalla parte alta."], lower_upper: ["Parte bassa e parte alta", "Si comincia dalla parte bassa."],
  upper_lower_accessory: ["Alta, bassa e accessori", "Una seduta in più per i muscoli piccoli."], ppl: ["Spinta, tirata, gambe", "Una seduta per ogni tipo di movimento."], ppl_upper_lower: ["Spinta, tirata, gambe, alta, bassa", "I due schemi insieme."], movement: ["Per movimento", "Spinta, tirata, cerniera, squat e accessori."], by_muscle: ["Un muscolo a seduta", "Petto, schiena, gambe, spalle, braccia."] };
const TEMPI = [["20", "Fino a 20 min"], ["40", "20–40 min"], ["60", "40–60 min"], ["90", "60–90 min"], ["120", "90–120 min"], ["150", "Oltre 2 ore"]];
const ATTREZZI = [["", "Indifferente"], ["machines", "Macchine"], ["free", "Pesi liberi"]], RIPETIZIONI = [["", "Decide la guida"], ["very_low", "3–5"], ["low", "5–8"], ["medium", "8–12"], ["high", "12–15"], ["very_high", "15–20"]];
export const COLORI = ["blu", "verde", "ocra", "rosso", "viola", "grigio"];
const ICONE_SCHEDA = [["train", "Manubrio"], ["list", "Elenco"], ["target", "Bersaglio"], ["flag", "Bandiera"], ["flask", "Ampolla"], ["timer", "Cronometro"], ["bench", "Panca"], ["body", "Corpo"]];
const uguali = (a, b) => JSON.stringify(a) === JSON.stringify(b);

const sempre = () => true, scritta = (a) => a.pick.mode !== "import", guidata = (a) => a.pick.mode === "guided", forza = (a) => ["Forza", "Entrambi"].includes(a.pick.goal), forte = (a) => guidata(a) && forza(a), fine = (a) => guidata(a) && a.pick.advanced === "yes";
/** [passo, nome breve, domanda, aiuto, quando c'è, scelte [valore, titolo, spiegazione]] */
const PASSI = [
  ["mode", "Inizio", "Come vuoi cominciare?", "", sempre, [["guided", "Con la guida", "Rispondi a qualche domanda e la scheda si compone da sola."], ["zero", "Da zero", "Giorni vuoti, scegli tu ogni esercizio."], ["import", "Da un file", "CSV o JSON."]]],
  ["goal", "Obiettivo", "Qual è l’obiettivo?", "", scritta, [["Massa", "Massa muscolare"], ["Forza", "Forza"], ["Entrambi", "Entrambi"]]],
  ["style", "Tipo di forza", "Con che cosa vuoi diventare più forte?", "La forza cresce di più negli esercizi che alleni.", forte, [["barbell", "Bilanciere e pesi liberi", "Squat, panca, stacco o simili aprono le sedute."], ["machines", "Macchine", "Soprattutto macchine e cavi, quando ci sono."], ["any", "Nessuna preferenza", "Si comincia dal bilanciere, dove si può; il resto lo sceglie la guida."]]],
  ["sessions", "Sedute a settimana", "Quante sedute a settimana?", "Le sedute vanno in sequenza, senza un giorno fisso.", scritta, []],
  ["level", "Esperienza", "Da quanto ti alleni?", "", guidata, [["beginner", "Da poco", "Meno serie e più ripetizioni di riserva."], ["intermediate", "Da un po’", "Il punto di mezzo."], ["advanced", "Da molto", "Qualche serie in più."]]],
  ["split", "Divisione", "Come dividi i muscoli?", "Nelle figure, i muscoli di ogni seduta.", guidata, []],
  ["minutes", "Durata", "Quanto tempo hai?", "", guidata, []],
  ["gym", "Palestra", "Dove ti alleni?", "La scheda usa solo gli attrezzi che ci sono.", guidata, []],
  ["reps", "Ripetizioni", "Come cambiano le ripetizioni?", "Da una settimana all’altra.", guidata, [["fixed", "Fisse", "Le stesse ogni settimana."], ["linear", "In calo", "Una in meno a settimana, fino a tre."], ["reverse", "In aumento", "Una in più a settimana, fino a tre."], ["undulating", "Ondulate", "Cambiano ogni settimana: quelle indicate, 2 in meno, 2 in più, 1 in meno."]]],
  ["rir_weeks", "Riserva nelle settimane", "E la riserva, da una settimana all’altra?", "La riserva (RIR) sono le ripetizioni che potresti ancora fare a fine serie.", guidata, [["fixed", "Sempre uguale"], ["variable", "Variabile", "Una in più all’inizio, una in meno alla fine."]]],
  ["rir_sets", "Riserva nelle serie", "E da una serie all’altra?", "", guidata, [["fixed", "Sempre uguale"], ["falling", "Decrescente", "Più riserva nelle prime serie, meno nell’ultima."], ["rising", "Crescente", "La prima serie è la più impegnativa."]]],
  ["muscles", "Muscoli", "Ci sono muscoli da curare di più?", "Facoltativo. Tocca una volta per dare più spazio, due per darne meno. Fino a cinque con più spazio.", guidata, []],
  ["deload", "Scarico", "Vuoi una settimana di scarico?", "Metà delle serie e due ripetizioni di riserva in più.", guidata, [["none", "No"], ["last", "Sì, nell’ultima settimana"], ["first", "Sì, nella prima"]]],
  ["advanced", "Dettagli", "Vuoi decidere anche i dettagli?", "", guidata, [["no", "No, va bene così"], ["yes", "Sì", "Esercizi, attrezzi, proporzioni, serie, ripetizioni e riserva."]]],
  ["include", "Esercizi scelti", "Quali esercizi devono esserci?", "Entrano comunque nella scheda. Gli altri li sceglie la guida.", fine, []],
  ["equipment", "Attrezzi", "Macchine o pesi liberi?", "Per tipo di movimento. Cavi e macchine stanno insieme. Ciò che scegli qui vale più della risposta iniziale.", fine, []],
  ["accessories", "Accessori", "E gli esercizi accessori?", "Muscolo per muscolo.", fine, []],
  ["balance", "Proporzioni", "In che proporzioni?", "A metà, le due voci contano uguale.", fine, []],
  ["sets", "Serie per esercizio", "Quante serie per esercizio?", "", fine, [["auto", "Decide la guida"], ["many", "5–6 serie", "Pochi esercizi, molte serie."], ["high", "4–5 serie"], ["normal", "3 serie"], ["few", "2–3 serie"], ["min", "1–2 serie", "Molti esercizi, poche serie."]]],
  ["reps_by", "Ripetizioni per movimento", "Quante ripetizioni?", "Nel primo esercizio di ogni tipo.", fine, []],
  ["reps_secondary", "Ripetizioni dopo il primo", "E negli esercizi dopo il primo?", "Se un tipo di movimento torna nella stessa seduta.", fine, []],
  ["rir_by", "Riserva per movimento", "Quanta riserva?", "Ripetizioni che resterebbero a fine serie, per tipo di movimento.", fine, []],
  ["name", "Nome", "Come si chiama?", "Nome, colore e icona si cambiano quando vuoi.", scritta, []],
];
/** La richiesta per `training.programs.generate`. */
function richiesta(a, seme) {
  const p = a.pick, r = { goal: p.goal, sessions: a.sessions, minutes: +p.minutes || 60, experience: p.level, split: p.split, muscles: a.more, muscles_less: a.less, rep_scheme: p.reps, rir_weeks: p.rir_weeks, rir_sets: p.rir_sets, cycles: a.cycles, deload: p.deload !== "none", deload_at: p.deload === "first" ? "first" : "last", seed: seme };
  if (a.byDay) r.minutes_by_day = Array.from({ length: a.sessions }, (_, i) => a.dayMinutes[i] ?? 60);
  if (p.gym === "all") r.only_gym = false; else if (p.gym === "gear") r.gear = [...(a.gear ?? [])].sort(); else if (p.gym !== "current" && +p.gym) r.gym_id = +p.gym;
  if (forza(a)) r.strength_style = p.style;
  if (p.advanced !== "yes") return r;
  const piena = (o) => Object.keys(o).length > 0, pref = Object.fromEntries(Object.entries(a.accessories).filter(([, v]) => v === "machines" || v === "free"));
  if (a.include.length) r.include = a.include; if (piena(a.equipment)) r.equipment_pref = a.equipment; if (piena(pref)) r.accessories_pref = pref;
  if (Object.values(a.accessories).includes("none")) r.accessory_muscles = MUSCOLI.filter((m) => a.accessories[m] !== "none");
  if (piena(a.balance)) r.balance = a.balance; if (p.sets !== "auto") r.sets_per_exercise = p.sets; if (piena(a.reps)) r.reps_by = a.reps; if (piena(a.reps2)) r.reps_secondary = a.reps2;
  if (piena(a.rir)) r.rir_by = Object.fromEntries(Object.entries(a.rir).map(([k, v]) => [k, +v]));
  return r;
}
/** La risposta di un passo, in poche parole. */
function risposta(id, a) {
  const o = PASSI.find((x) => x[0] === id)?.[5].find((x) => x[0] === a.pick[id]), quante = (x) => { const n = Object.keys(x).length; return n ? f("%lld scelte", n) : s("Decide la guida"); };
  if (o) return s(o[1]);
  switch (id) {
    case "sessions": return String(a.sessions);
    case "split": return s(DIVISIONI[a.pick.split]?.[0] ?? "");
    case "minutes": return s(a.byDay ? "Diversa per seduta" : TEMPI.find((t) => t[0] === a.pick.minutes)?.[1] ?? "");
    case "gym": { const g = a.pick.gym; if (g === "all") return s("Qualsiasi palestra"); if (g === "gear") return a.gear?.length ? f("%lld tipi di attrezzi", a.gear.length) : s("Solo corpo libero"); return s((get("training.gyms.list") ?? []).find((x) => (g === "current" ? x.active : String(x.id) === g))?.name ?? "Quella in uso"); }
    case "muscles": return [...a.more.map((m) => "+ " + s(m)), ...a.less.map((m) => "− " + s(m))].join(", ") || s("Tutti uguali");
    case "include": return a.include.length ? f("%lld esercizi", a.include.length) : s("Decide la guida");
    case "equipment": return quante(a.equipment); case "accessories": return quante(a.accessories); case "balance": return quante(a.balance);
    case "reps_by": return quante(a.reps); case "reps_secondary": return quante(a.reps2); case "rir_by": return quante(a.rir);
    default: return a.name.trim() || s("Lo sceglie la guida");
  }
}
const Omini = ({ muscoli, alto }) => html`<${Corpo} livelli=${Object.fromEntries(muscoli.map((m) => [m, .8]))} largo=${alto * .95} alto=${alto} />`;
/** Colore e icona di una scheda (CKBadge). */
export const Stemma = ({ colore, icona, lato = 44 }) => html`<span class=${"stemma tinta-" + (colore ?? "blu")} style=${{ width: lato + "px", height: lato + "px", borderRadius: lato * .3 + "px" }}><${Icona} nome=${icona ?? "list"} lato=${lato * .5} /></span>`;

/** `domande`: si parte già dalle domande, chi preme «Genera una nuova programmazione» ha scelto la guida. */
export function Guida({ domande, fatto, daFile, chiudi }) {
  const [a, setA] = useState(VUOTE), [passo, setPasso] = useState(domande ? "goal" : "mode"), [pronta, setPronta] = useState(null), [errore, setErrore] = useState(null), [d, largo] = useLarga(), domanda = useRef(), tutto = useRef();
  const passi = PASSI.filter((p) => p[4](a)), i = Math.max(0, passi.findIndex((p) => p[0] === passo)), qui = passi[i], ultimo = i === passi.length - 1, file = a.pick.mode === "import", ampia = largo > 700 && !file;
  useNonSalvato(!uguali(a, VUOTE) || !!pronta);
  useCambio(domanda, passo, "fade"); useCambio(tutto, !!pronta, "fade");
  useEffect(() => { const t = setTimeout(() => domanda.current?.querySelector("[aria-checked=true], input[type=text]")?.focus({ preventScroll: true }), 120); return () => clearTimeout(t); }, [passo]);
  const cambia = (x) => setA((v) => ({ ...v, ...x })), scegli = (k, v) => setA((o) => ({ ...o, pick: { ...o.pick, [k]: v } }));
  const vai = (id) => { setPasso(id); setErrore(null); setPronta(null); };
  const indietro = () => { if (pronta) setPronta(null); else if (i > 0) vai(passi[i - 1][0]); };
  /** Compone la scheda e la mostra: non scrive niente nell'archivio. */
  const crea = async () => {
    const zero = a.pick.mode === "zero"; let b;
    if (zero) b = { name: s("Nuova scheda"), goal: a.pick.goal, days_per_week: a.sessions, days: Array.from({ length: a.sessions }, (_, k) => ({ name: f("Seduta %lld", k + 1), exercises: [] })) };
    else {
      const r = await calcola("training.programs.generate", richiesta(a, 1 + Math.floor(Math.random() * 1e6))); if (!r.ok) { setErrore(r.error.message); return; }
      // Nome e giorni si salvano nella lingua di chi legge: da lì in poi sono suoi.
      b = { ...r.data, name: nucleo(r.data.name ?? ""), days: (r.data.days ?? []).map((g) => ({ ...g, name: s(g.name ?? "") })) };
    }
    if (a.name.trim()) b.name = a.name.trim(); if (a.color) b.color = a.color; if (a.icon) b.icon = a.icon;
    if (zero) fatto(b); else { setErrore(null); setPronta(b); }
  };
  const avanti = () => { if (pronta) fatto(pronta); else if (file) daFile(); else if (ultimo) crea(); else vai(passi[i + 1][0]); };
  const invio = (e) => { if (e.key !== "Enter" || e.defaultPrevented || e.target.closest("select, textarea") || (e.target.closest("button") && !e.target.closest("[role=radio]"))) return; e.preventDefault(); avanti(); };
  const piede = html`${errore && html`<small class="errore" role="alert">${s(errore)}</small>`}<footer class="piede-guida"><${Tasto} onClick=${chiudi}>Annulla<//><span class="spazio" />
    ${!pronta && a.pick.mode === "guided" && i > 0 && !ultimo && html`<${Tasto} tipo="collega" onClick=${crea}>Salta e vedi l’anteprima<//>`}${(i > 0 || pronta) && html`<${Tasto} onClick=${indietro}>${pronta ? "Modifica le risposte" : "Indietro"}<//>`}
    <${Tasto} tipo="primario" onClick=${avanti}>${pronta ? "Apri la scheda" : file ? "Scegli il file" : ultimo ? "Crea la scheda" : "Avanti"}<//></footer>`;
  return html`<div class="guida-scheda" ref=${d} onKeyDown=${invio}><header><h2 class="grande">${s("Nuova scheda")}</h2>${!pronta && !file && html`<small aria-live="polite">${f("Passo %lld di %lld", i + 1, passi.length)}</small>`}</header>
    <div ref=${tutto} class="guida-tutto">${pronta ? html`<${Anteprima} p=${pronta} />${piede}` : html`${!ampia && !file && html`<div class="guida-barra" aria-hidden="true"><i style=${{ width: ((i + 1) / passi.length) * 100 + "%" }} /></div>`}
      <div class="guida-corpo">${ampia && html`<nav class="guida-risposte" aria-label=${s("Le tue risposte")}>${passi.map((p, k) => { const detta = risposta(p[0], a); return html`<button type="button" key=${p[0]} class=${k === i ? "su" : k > i ? "poi" : ""} aria-current=${k === i ? "step" : null} title=${detta} onClick=${() => vai(p[0])}><small>${s(p[1])}</small><span>${detta}</span></button>`; })}</nav>`}
        <div class="guida-domanda"><section ref=${domanda}><header><h2 class="grande">${s(qui[2])}</h2>${qui[3] && html`<p>${s(qui[3])}</p>`}</header><${Domanda} id=${qui[0]} voci=${qui[5]} a=${a} cambia=${cambia} scegli=${scegli} indietro=${indietro} largo=${largo} dire=${setErrore} /></section>${ampia && piede}</div></div>${!ampia && piede}`}</div></div>`;
}

/** Scelta singola: clic, oppure frecce. Freccia sinistra torna indietro. */
function Scelte({ voci, valore, cambia, indietro, nome }) {
  const tasti = (e) => { if (e.key === "ArrowLeft") { e.preventDefault(); indietro(); return; } const d = { ArrowDown: 1, ArrowUp: -1 }[e.key]; if (!d) return; e.preventDefault(); const i = Math.max(0, Math.min(voci.length - 1, Math.max(0, voci.findIndex((v) => v[0] === valore)) + d)); cambia(voci[i][0]); e.currentTarget.querySelectorAll("button")[i]?.focus(); };
  const uno = voci.some((v) => v[0] === valore) ? valore : voci[0]?.[0];
  return html`<div class="scheda-scelte" role="radiogroup" aria-label=${s(nome)} onKeyDown=${tasti}>${voci.map(([v, t, sub]) => html`<button type="button" role="radio" key=${v} aria-checked=${v === valore} tabindex=${v === uno ? 0 : -1} class=${v === valore ? "su" : ""} onClick=${() => cambia(v)}><span><b>${s(t)}</b>${sub && html`<small>${s(sub)}</small>`}</span><${Icona} nome="tick" lato=${18} /></button>`)}</div>`;
}
const Menuetti = ({ righe, voci, valori, cambia }) => html`<${Modulo}>${righe.map(([k, t]) => html`<${Campo} key=${k} titolo=${t}><${Menu} valore=${valori[k] ?? ""} voci=${voci} cambia=${(v) => { const n = { ...valori }; if (v) n[k] = v; else delete n[k]; cambia(n); }} /><//>`)}<//>`;

function Domanda({ id, voci, a, cambia, scegli, indietro, largo, dire }) {
  const titolo = PASSI.find((p) => p[0] === id)[2];
  if (voci.length) return html`<${Scelte} nome=${titolo} voci=${voci} valore=${a.pick[id]} cambia=${(v) => scegli(id, v)} indietro=${indietro} />
    ${id === "reps" && html`<div class="passo-guida"><span>${f("Settimane del ciclo: %lld", a.cycles)}</span><button type="button" class="tasto normale" aria-label=${s("Meno")} disabled=${a.cycles <= 1} onClick=${() => cambia({ cycles: a.cycles - 1 })}><${Icona} nome="meno" lato=${20} /></button><button type="button" class="tasto normale" aria-label=${s("Più")} disabled=${a.cycles >= 12} onClick=${() => cambia({ cycles: a.cycles + 1 })}><${Icona} nome="plus" lato=${20} /></button></div>`}`;
  if (id === "sessions") return html`<${Sedute} a=${a} cambia=${cambia} nome=${titolo} />`;
  if (id === "split") {
    const l = get("training.programs.splits", { sessions: a.sessions }) ?? [], giorni = l.find((x) => x.id === a.pick.split)?.days ?? [];
    return html`<${Scelte} nome=${titolo} voci=${l.map((x) => [x.id, ...(DIVISIONI[x.id] ?? [x.id, ""])])} valore=${a.pick.split} cambia=${(v) => scegli("split", v)} indietro=${indietro} />
      ${giorni.length > 0 && html`<div class="omini">${giorni.map((g, i) => html`<div key=${i}><${Omini} muscoli=${g.muscles} alto=${84} /><small>${s(g.name.split(" · ").at(-1))}</small></div>`)}</div>`}`;
  }
  if (id === "minutes") return html`<div class="interruttore-guida"><${Interruttore} titolo="Un tempo diverso per seduta" acceso=${a.byDay} cambia=${(si) => cambia({ byDay: si, ...(si ? { dayMinutes: Array(a.sessions).fill(+a.pick.minutes || 60) } : {}) })} /></div>
    ${a.byDay ? html`<${Modulo}>${Array.from({ length: a.sessions }, (_, i) => html`<${Campo} key=${i} titolo=${f("Seduta %lld", i + 1)}><${Menu} valore=${a.dayMinutes[i] ?? 60} voci=${TEMPI} cambia=${(v) => cambia({ dayMinutes: Array.from({ length: Math.max(a.sessions, a.dayMinutes.length) }, (_, k) => (k === i ? +v : a.dayMinutes[k] ?? 60)) })} /><//>`)}<//>` : html`<${Scelte} nome=${titolo} voci=${TEMPI} valore=${a.pick.minutes} cambia=${(v) => scegli("minutes", v)} indietro=${indietro} />`}`;
  if (id === "gym") return html`<${Palestre} a=${a} cambia=${cambia} scegli=${scegli} indietro=${indietro} nome=${titolo} dire=${dire} />`;
  if (id === "muscles") {
    const tono = (m) => { const n = a.more.includes(m) ? 10 : a.less.includes(m) ? 0 : 1; return n ? Math.min(.95, .2 + .075 * n) : 0; };
    const metti = (m, v) => { if (v === 1 && !a.more.includes(m) && a.more.length >= 5) return; const senza = (l) => l.filter((x) => x !== m); cambia({ more: v === 1 ? [...senza(a.more), m] : senza(a.more), less: v === -1 ? [...senza(a.less), m] : senza(a.less) }); };
    return html`<div class="muscoli-guida">${largo > 560 && html`<div class="mappa-corpo" style=${{ width: "170px" }} aria-hidden="true"><${Corpo} livelli=${Object.fromEntries(MUSCOLI.map((m) => [m, tono(m)]))} largo=${170} alto=${170 * 1.08} /><div><small>${s("Fronte")}</small><small>${s("Retro")}</small></div></div>`}
      <div>${MUSCOLI.map((m) => html`<div class="muscolo-guida" key=${m}><span>${s(m)}</span><${Segmenti} nome=${m} voci=${[[-1, "Meno"], [0, "Uguale"], [1, "Più"]]} scelta=${a.more.includes(m) ? 1 : a.less.includes(m) ? -1 : 0} cambia=${(v) => metti(m, v)} /></div>`)}</div></div>`;
  }
  if (id === "include") return html`<div class="inclusi">${a.include.map((x) => html`<${Incluso} key=${x} id=${x} via=${() => cambia({ include: a.include.filter((y) => y !== x) })} />`)}${a.include.length > 0 && html`<hr />`}<${ScegliEsercizio} scegli=${(x) => a.include.includes(x.id) || cambia({ include: [...a.include, x.id] })} /></div>`;
  if (id === "equipment") return html`<${Menuetti} righe=${MOSSE} voci=${ATTREZZI} valori=${a.equipment} cambia=${(v) => cambia({ equipment: v })} />`;
  if (id === "accessories") return html`<${Menuetti} righe=${MUSCOLI.map((m) => [m, m])} voci=${[...ATTREZZI, ["none", "Nessuno"]]} valori=${a.accessories} cambia=${(v) => cambia({ accessories: v })} />`;
  if (id === "reps_by") return html`<${Menuetti} righe=${MOSSE} voci=${RIPETIZIONI} valori=${a.reps} cambia=${(v) => cambia({ reps: v })} />`;
  if (id === "reps_secondary") return html`<${Menuetti} righe=${MOSSE} voci=${RIPETIZIONI} valori=${a.reps2} cambia=${(v) => cambia({ reps2: v })} />`;
  if (id === "rir_by") return html`<${Menuetti} righe=${MOSSE} voci=${[["", "Decide la guida"], ...[0, 1, 2, 3, 4, 5].map((n) => [String(n), f("%lld di riserva", n)])]} valori=${a.rir} cambia=${(v) => cambia({ rir: v })} />`;
  if (id === "balance") return html`<div class="proporzioni">${PROPORZIONI.map(([k, x, y]) => { const v = a.balance[k] ?? 50; return html`<label key=${k}><span><b>${s(x)} ${v}%</b><b>${s(y)} ${100 - v}%</b></span><input type="range" min="0" max="100" step="5" value=${v} style=${{ "--quanto": v + "%" }} aria-label=${f("%@ rispetto a %@", s(x), s(y))} aria-valuetext=${v + "%"} onInput=${(e) => { const n = { ...a.balance }, q = +e.currentTarget.value; if (q === 50) delete n[k]; else n[k] = q; cambia({ balance: n }); }} /></label>`; })}</div>`;
  return html`<div class="nome-guida"><${Testo} valore=${a.name} cambia=${(v) => cambia({ name: v })} segno="Lo sceglie la guida" aria-label=${s("Nome della scheda")} />
    <small>${s("Colore")}</small><div class="tinte" role="group" aria-label=${s("Colore")}>${COLORI.map((c) => html`<button type="button" key=${c} class=${(a.color ?? "blu") === c ? "su" : ""} aria-pressed=${(a.color ?? "blu") === c} aria-label=${s(c[0].toUpperCase() + c.slice(1))} onClick=${() => cambia({ color: c })}><i class=${"tinta-" + c} /></button>`)}</div>
    <small>${s("Icona")}</small><div class=${"tinte tinta-" + (a.color ?? "blu")} role="group" aria-label=${s("Icona")}>${ICONE_SCHEDA.map(([k, t]) => html`<button type="button" key=${k} class=${(a.icon ?? "list") === k ? "su" : ""} aria-pressed=${(a.icon ?? "list") === k} aria-label=${s(t)} title=${s(t)} onClick=${() => cambia({ icon: k })}><${Icona} nome=${k} lato=${22} /></button>`)}</div></div>`;
}
function Sedute({ a, cambia, nome }) {
  const metti = (n) => cambia({ sessions: n, pick: { ...a.pick, split: "auto" } }), tasti = (e) => { const d = { ArrowRight: 1, ArrowLeft: -1 }[e.key]; if (!d) return; e.preventDefault(); const n = Math.min(7, Math.max(1, a.sessions + d)); metti(n); e.currentTarget.querySelectorAll("button")[n - 1]?.focus(); };
  return html`<div class="sedute-guida" role="radiogroup" aria-label=${s(nome)} onKeyDown=${tasti}>${[1, 2, 3, 4, 5, 6, 7].map((n) => html`<button type="button" role="radio" key=${n} aria-checked=${n === a.sessions} tabindex=${n === a.sessions ? 0 : -1} class=${n === a.sessions ? "su" : ""} aria-label=${n === 1 ? s("1 seduta") : f("%lld sedute", n)} onClick=${() => metti(n)}>${n}</button>`)}</div>`;
}
function Incluso({ id, via }) { const e = get("training.exercises.get", { id }), n = s(e?.name ?? ""); return html`<p><b>${n}</b><small>${specie(e?.muscle ?? "")}</small><button type="button" class="tasto-icona" aria-label=${f("Togli %@", n)} onClick=${via}><${Icona} nome="x" lato=${15} /></button></p>`; }

function Palestre({ a, cambia, scegli, indietro, nome, dire }) {
  const [nuova, setNuova] = useState(null), mie = get("training.gyms.list") ?? [], generi = get("training.programs.gear") ?? [], attrezzi = get("training.gym.list") ?? [];
  const voci = [...mie.map((g) => [g.active ? "current" : String(g.id), g.name, f(g.active ? "In uso · %lld tipi di attrezzi" : "%lld tipi di attrezzi", (g.equipment ?? []).length)]), ["all", "Qualsiasi palestra", "Tutti gli attrezzi del catalogo."], ["gear", "Scelgo gli attrezzi", "Uno per uno, solo per questa scheda."]];
  const prendi = (v) => { if (v === "gear" && !a.gear) cambia({ gear: generi.filter((g) => g.on).map((g) => g.id), pick: { ...a.pick, gym: v } }); else scegli("gym", v); };
  const salva = async () => { const r = await prova("training.gyms.save", { name: nuova.nome.trim(), equipment: [...nuova.su].sort() }); if (!r.ok) { dire(r.error.message); return; } if (r.data?.id != null) scegli("gym", String(r.data.id)); setNuova(null); dire(null); };
  const giro = (l, x, si) => (si ? [...l, x] : l.filter((y) => y !== x));
  return html`<${Scelte} nome=${nome} voci=${voci} valore=${a.pick.gym} cambia=${prendi} indietro=${indietro} />
    ${nuova ? html`<div class="nuova-palestra"><${Testo} valore=${nuova.nome} cambia=${(v) => setNuova({ ...nuova, nome: v })} segno="Per esempio «Casa»" aria-label=${s("Nome della palestra")} /><div class="scheda-spunte">${attrezzi.map((g) => html`<${Spunta} key=${g.name} titolo=${attrezzo(g.name)} acceso=${nuova.su.includes(g.name)} cambia=${(si) => setNuova({ ...nuova, su: giro(nuova.su, g.name, si) })} />`)}</div>
      <p><${Tasto} onClick=${() => setNuova(null)}>Annulla<//><${Tasto} disabled=${!nuova.nome.trim()} onClick=${salva}>Salva la palestra<//></p></div>` : html`<div><${Tasto} icona="plus" onClick=${() => setNuova({ nome: "", su: attrezzi.map((g) => g.name) })}>Aggiungi una palestra<//></div>`}
    ${a.pick.gym === "gear" && html`<div class="scheda-spunte">${generi.map((g) => html`<${Spunta} key=${g.id} titolo=${g.label} acceso=${(a.gear ?? []).includes(g.id)} cambia=${(si) => cambia({ gear: giro(a.gear ?? [], g.id, si) })} />`)}</div><small>${s("La scheda userà solo esercizi con gli attrezzi scelti. Gli esercizi a corpo libero ci sono sempre.")}</small>`}`;
}

/** La scheda composta, prima di aprirla nell'editor. */
const Anteprima = ({ p }) => html`<div class="anteprima-scheda"><div class="testa-anteprima"><${Stemma} colore=${p.color} icona=${p.icon} /><div><h2 class="grande">${s(p.name)}</h2><small>${s("È una bozza: nell’editor la controlli e decidi se salvarla.")}</small></div></div>
  ${(p.warnings ?? []).map((w) => html`<small class="medio" key=${w}>${nucleo(w)}</small>`)}
  <div class="giorni-anteprima">${(p.days ?? []).map((d, i) => { const l = d.exercises ?? []; return html`<section key=${i}><header><div><h3>${s(d.name)}</h3><small>${f("%lld esercizi · %lld serie", l.length, l.reduce((t, x) => t + (x.sets ?? 0), 0))}</small></div><${Omini} muscoli=${[...new Set(l.map((x) => x.muscle))]} alto=${52} /></header>
    <ul>${l.map((x, k) => { const da = x.reps_min ?? 0, a = x.reps_max ?? da; return html`<li key=${k}><span>${s(x.name)}</span><em>${x.sets ?? 0} × ${da === a ? da : `${da}–${a}`}</em></li>`; })}</ul></section>`; })}</div>
  ${(p.applied ?? []).length > 0 && html`<div class="costruito"><b>${s("Come è stato costruito")}</b>${p.applied.map((t) => html`<p key=${t}><${Icona} nome="tick" lato=${13} />${nucleo(t)}</p>`)}</div>`}</div>`;
