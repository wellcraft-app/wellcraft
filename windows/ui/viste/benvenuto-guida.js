// La guida iniziale (apple/App/GuideFlow.swift, GuideSteps.swift, GuideMap.swift, HealthGuide.swift): otto passi con le scelte di adesso, che si salvano subito.
// Si apre da sola in un archivio nuovo e si rifà da Impostazioni. Ciò che un passo apre sta al suo posto, nella stessa finestra.
import { html, useContext, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, leggi, calcola, scrivi, imposta, impostazione, accesa, aggiorna, mostraErrore, notifica, revisione } from "../nucleo.js";
import { chiusura, primaDiChiudere } from "../chiusura.js";
import { s, f, nucleo, lingueScelte, linguaScelta } from "../lingua.js";
import { oggi, adesso, n } from "../formati.js";
import { Foglio, Icona, Scheda, Segmenti, Tasto, Menu, Passo as Conto, Posto } from "../componenti.js";
import { Pannello } from "../apertura.js";
import { Presenza } from "../movimento.js";
import { sincro, fai } from "../sincro.js";
import { avvisi, doveSuonano } from "../avvisi.js";
import { annuncia } from "../annuncio.js";
import { guida, chiesto } from "./benvenuto-stato.js";
import { Corpo, Etichetta, NotaImp, Pulsante, Riga, RigaLeva, Scambia } from "./impostazioni-parti.js";
import { TabellaPermessi, ChiedePermesso, accendi, puo, AREE_IA } from "./impostazioni-permessi.js";
import { Collega, Rimando } from "./impostazioni-ia.js";
import { ia, modelli, impegno } from "./impostazioni-ia-modelli.js";
import { RiquadroAggiornamenti } from "../aggiornamenti.js";
import { INFORMATIVA, SERVE, Profilo } from "./impostazioni-privacy.js";
import { SchedaSincro, Condivisi } from "./impostazioni-sincro.js";
import { Trasferimento } from "./impostazioni-dati.js";
import { ModuloAvviso, TestoImpostazione, mettiTema, GIORNI } from "./impostazioni-preferenze.js";
import { LevaMappa } from "./attivita-cardio.js";
import { SceltaParti } from "./attivita-scelte.js";
import { Obiettivo as TempoObiettivo } from "./diario-parti.js";
import { Obiettivi } from "./nutrizione-obiettivi.js";
import { accendiOnline, avvisoOnline, onlineAcceso } from "./nutrizione-online.js";
import { impostazioniAllenamento, cambiaAllenamento } from "./timer.js";
import { FoglioPalestra, DISCHI, leggiDischi, dischiSalvati } from "./pesistica-comune.js";

const PASSI = ["areas", "training", "nutrition", "mind", "ai", "devices", "reminders", "look"];
const MANCA = "Scegli qualcosa, oppure salta questo passo.";
const TITOLI = { areas: "Le tue aree", training: "Allenamento", nutrition: "Nutrizione", mind: "Diario", ai: "La tua IA", devices: "I tuoi dispositivi", reminders: "Avvisi", look: "Aspetto" };
/** [chiave, passo, "in vista" (1) o sotto «Altre opzioni» (0), viaggia da sé sugli altri dispositivi, area]: le voci di GuideMap che esistono su Windows. */
const MAPPA = [
  ["areas.training", "areas", 1, 1], ["profile.name", "areas", 1, 1], ["apri.collega", "areas", 1, 1], ["apri.importa", "areas", 0, 1],
  ["training.area.*", "training", 1, 1], ["training.rest_s", "training", 0, 1], ["training.run.map.set", "training", 0, 0],
  ["nutrition.goals.set", "nutrition", 1, 1], ["privacy.food_online", "nutrition", 1, 0], ["nutrition.water.set_goal", "nutrition", 0, 1], ["nutrition.fast.set", "nutrition", 0, 1], ["nutrition.profile.set", "nutrition", 0, 1],
  ["mind.time_goal", "mind", 1, 1, "mind"], ["assistant.kind", "ai", 1, 0], ["assistant.model.*", "ai", 0, 0], ["apri.profilo", "ai", 0, 1], ["sync.*", "devices", 1, 0], ["desk.shared", "devices", 0, 0],
  ["reminders.enabled", "reminders", 1, 1], ["apri.promemoria", "reminders", 0, 1], ["reminders.quiet_from", "reminders", 0, 1], ["reminders.deadlines", "reminders", 0, 1, "health"], ["appearance.scheme", "look", 1, 0], ["units.distance", "look", 1, 1], ["sistema.aggiornamenti", "look", 0, 0],
];

/** Nel passo c'è una scelta, fatta adesso o già da prima (`chosen` in GuideFlow.swift). Le aree, le attività e l'aspetto ne hanno sempre una. */
const messa = (...k) => k.some((x) => impostazione(x, null) !== null), dato = (...k) => !!get("privacy.get")?.choices?.some((c) => k.includes(c.purpose) && c.granted);
const SCELTA = {
  training: () => !!get("training.run.map.get")?.enabled,
  nutrition: () => onlineAcceso() || get("nutrition.goals.get", { date: oggi() })?.kcal != null || get("nutrition.water.day", { date: oggi() })?.goal_ml > 0 || !!get("nutrition.fast.get", { time: adesso() })?.enabled,
  mind: () => messa("mind.time_goal"),
  ai: () => !!ia.scelta || AREE_IA.some(([a]) => puo(a, "read")) || dato("ai_read", "ai_write", "mind_read", "mind_write", "ai_claude", "ai_chatgpt"),
  devices: () => sincro.collegata || dato("daily", "server", "journal", "copy"),
  reminders: () => messa("reminders.enabled", "reminders.quiet_from", "reminders.quiet_to", "reminders.deadlines") || !!get("settings.reminders.list")?.some((r) => r.enabled),
};

let aperta = null;
/** `prima`: al primo avvio. Falso: riaperta da Impostazioni. */
export function apriGuida(prima = false) { proposte = {}; aperta = { prima, da: typeof chiesto.guida === "string" ? chiesto.guida : null }; notifica(); }
export const Guida = () => aperta && html`<${Percorso} prima=${aperta.prima} da=${aperta.da} fine=${() => { if (aperta.prima) guida.segnaFatta(); aperta = null; notifica(); }} />`;
/** In Impostazioni, accanto a «Rifai la guida». */
export const riassunto = () => (guida.aperta || !TITOLI[guida.passo] ? s("Otto passi, con le scelte di adesso. Non azzera niente.") : f("Eri al passo «%@».", s(TITOLI[guida.passo])));

function Percorso({ prima, da, fine }) {
  const [m, setM] = useState(() => { const legata = sincro.collegata; return { passo: PASSI.includes(da ?? guida.passo) ? da ?? guida.passo : "areas", saltati: guida.saltati, secondo: prima && (guida.secondo || (!guida.passo && legata)), unita: legata }; });
  const [altro, setAltro] = useState(false), [porta, metti] = useState(null), [manca, setManca] = useState(false), titolo = useRef(), scorre = useRef(), toccati = useRef(new Set()), era = useRef(0);
  // Una schermata aperta da qui e usata vale come scelta: i dati, alla chiusura, sono cambiati.
  const setPorta = (p) => { if (p) era.current = revisione; else if (revisione !== era.current) toccati.current.add(m.passo); metti(p); };
  const su = (a) => (a === "health" && prima && !m.unita ? accesa("areas.health", false) : accesa("areas." + a));
  const c_e = ([, , , viaggia, area]) => !(m.secondo && viaggia) && (!area || su(area)), visibile = (p) => (!["training", "nutrition"].includes(p) || su(p)) && MAPPA.some((x) => x[1] === p && c_e(x));
  const vede = (k) => MAPPA.some((x) => x[0] === k && x[1] === m.passo && c_e(x)), ha = (v) => MAPPA.some((x) => x[1] === m.passo && x[2] === v && c_e(x));
  const passi = PASSI.filter((p) => p === m.passo || visibile(p)), i = passi.indexOf(m.passo), ultimo = i === passi.length - 1;
  const pronto = ["areas", "look"].includes(m.passo) || vede("training.area.*"), scelto = pronto || toccati.current.has(m.passo) || SCELTA[m.passo]();
  const salva = (x, aperta = prima) => guida.salva({ aperta, passo: x.passo, saltati: x.saltati, secondo: x.secondo }), vai = (x) => { const y = { ...m, ...x }; setM(y); setAltro(false); setManca(false); salva(y); };
  // L'unica cosa che scrive anche chi salta: l'area mostrata spenta resta spenta. Non se nel frattempo ci si è collegati: lì decide l'altro dispositivo.
  // Se non si riesce a leggere non si sa se è già accesa: non si spegne, si dice, e la guida resta. Falso se non è andata.
  const chiudi = async () => { if (!prima || m.unita) return true; const r = await calcola("settings.get", { key: "areas.health" }); if (!r.ok) { mostraErrore(r.error); return false; } return !!r.data?.value || (await imposta("areas.health", false)) !== null; };
  const dopo = async () => { if (!(await chiudi())) return; salva(m, false); fine(); }, avanti = async (saltati) => { if (!ultimo) return vai({ passo: passi[i + 1], saltati }); if (!(await chiudi())) return; guida.pulisci(); fine(); };
  const continua = () => { if (scelto) return avanti(senza(m.saltati)); setManca(true); annuncia(s(MANCA)); };
  const senza = (l) => { const x = new Set(l); x.delete(m.passo); return x; };
  useEffect(() => { if (prima) salva(m); }, []);
  useEffect(() => { if (sincro.collegata && !m.unita) { const x = { ...m, unita: true, ...(prima && m.passo === "areas" ? { secondo: true } : {}) }; setM(x); if (prima) salva(x); } });
  useEffect(() => { scorre.current?.scrollTo(0, 0); titolo.current?.focus({ preventScroll: true }); }, [m.passo, porta?.titolo]);
  // Invio vale «Continua», come sul Mac; su un comando o in un campo fa ciò che fa lì.
  useEffect(() => { const e = (x) => { if (x.key !== "Enter" || x.defaultPrevented || x.repeat || x.isComposing || porta || x.target.closest?.("button, a, input, textarea, select, [role=menu]") || document.querySelectorAll("dialog[open]").length > 1) return; x.preventDefault(); continua(); }; addEventListener("keydown", e); return () => removeEventListener("keydown", e); });
  const g = { ...m, prima, su, vede, ha, visibile, apri: setPorta, vai }, [testa, testo] = parole(g), extra = ha(0) && (m.passo !== "devices" || sincro.collegata);
  return html`<${Foglio} titolo=${porta ? porta.titolo : testa} senzaTesta nuda classe="benv-guida" chiudi=${() => (porta ? setPorta(null) : dopo())}>
    <header>${porta ? html`<button type="button" class="imp-indietro" onClick=${() => (porta.no ?? setPorta)(null)}><${Icona} nome="back" lato=${16} />${s("Indietro")}</button>` : html`<span>${f("Passo %lld di %lld", i + 1, passi.length)}</span><span class="spazio" /><button type="button" class="benv-dopo" title=${s("Entra in WellCraft. Riprendi da Impostazioni, con «Rifai la guida».")} onClick=${dopo}>${s("Finisco dopo")}</button>`}</header>
    <div class="benv-corpo" ref=${scorre} tabindex="-1"><${Scambia} chi=${porta ? "p" + porta.titolo : m.passo} ritmo="guida"><${Schede}>${porta ? html`<div class="benv-porta">${!porta.nudo && html`<h2 ref=${titolo} tabindex="-1">${s(porta.titolo)}</h2>`}${porta.dentro(() => setPorta(null))}</div>`
        : html`<h2 ref=${titolo} tabindex="-1">${s(testa)}</h2><p class="benv-intro">${s(testo)}</p><${InVista} g=${g} />
          ${extra && html`${ha(1) && html`<button type="button" class="benv-altro" aria-expanded=${altro} onClick=${() => setAltro(!altro)}>${s("Altre opzioni")}<span class=${"freccia" + (altro ? " su" : "")}><${Icona} nome="down" lato=${16} /></span></button>`}<${Presenza} su=${altro || !ha(1)} ritmo="guida">${(altro || !ha(1)) && html`<div><${Altre} g=${g} /></div>`}<//>`}
          ${m.passo === "look" && html`<${Riepilogo} g=${g} />`}`}<//><//></div>
    ${!porta && html`<footer>${manca && !scelto && html`<p class="benv-scegli">${s(MANCA)}</p>`}${i > 0 && html`<${Tasto} onClick=${() => vai({ passo: passi[i - 1] })}>Indietro<//>`}<span class="spazio" />${!ultimo && !pronto && html`<${Tasto} onClick=${() => avanti(new Set([...m.saltati, m.passo]))}>Salta questo passo<//>`}<${Tasto} tipo="primario" onClick=${continua}>${!ultimo ? "Continua" : prima ? "Apri WellCraft" : "Fine"}<//></footer>`}<//>`;
}
/** Qui le schede sono schede vere: il foglio non ha un bordo che le contenga. La larghezza utile è quella del foglio. */
const Schede = ({ children }) => { const p = useContext(Pannello); return html`<${Posto.Provider} value=${{ piena: 664 }}><${Pannello.Provider} value=${{ ...p, imbottito: false }}>${children}<//><//>`; };
const Card = ({ children, libera, spenta }) => html`<fieldset class=${"benv-card" + (libera ? " libera" : "")} disabled=${spenta}>${children}</fieldset>`;

function parole({ passo, secondo, su }) {
  const t = TITOLI[passo];
  switch (passo) {
    case "areas": return [t, secondo ? "Dispositivo collegato: le scelte fatte sull’altro arrivano da sole. Restano poche cose, solo per questo." : "WellCraft tiene insieme allenamento, pasti, diario e salute. Accendi solo ciò che ti serve: ciò che spegni non perde i dati."];
    case "training": return [t, "Segui una scheda, registra le serie, tieni il conto di corsa e altri sport, usa timer e sequenze di mobilità. Scegli che cosa fai."];
    case "nutrition": return [t, "Scrivi i pasti, guarda calorie e macro, tieni acqua, ricette e dispensa. Gli obiettivi li decidi tu e li cambi quando vuoi."];
    case "mind": return !su("health") ? [t, "Nel Diario scrivi, fai il check-in e ti prendi una pausa. WellCraft registra e mostra: non dà voti."] : su("mind") ? ["Diario e Salute", "Nel Diario scrivi, fai il check-in e ti prendi una pausa. In Salute tieni misure, visite, scadenze e documenti. WellCraft registra e mostra: non dà voti e non fa diagnosi."]
      : ["Salute", "In Salute tieni misure, visite, scadenze e documenti. WellCraft registra e mostra: non dà voti e non fa diagnosi."];
    case "ai": return [t, "Claude o ChatGPT possono lavorare sui tuoi dati, col tuo abbonamento. Ciò che leggono arriva ad Anthropic o a OpenAI. Decidi tu, area per area, che cosa possono leggere, modificare ed eliminare."];
    case "devices": return [t, "Mac e iPhone possono scambiarsi i dati, cifrati. È facoltativo: ogni dispositivo funziona anche da solo."];
    case "reminders": return [t, "WellCraft può ricordarti una seduta, un pasto o un momento per te. Gli avvisi del Diario non dicono di che cosa si tratta."];
    default: return [t, "Ultime scelte: come si presenta WellCraft. Puoi cambiare tutto quando vuoi, in Impostazioni."];
  }
}

// ── Le righe in vista
const Chiave = ({ k, base = true, ...r }) => html`<${RigaLeva} ...${r} acceso=${accesa(k, base)} cambia=${(v) => imposta(k, v)} />`;
const Numero = ({ titolo, detto, valore, min, max, passo, metti }) => html`<div class="benv-numero"><span><b>${s(titolo)}</b><small>${detto}</small></span><${Conto} nome=${titolo} testo="" valore=${valore} min=${min} max=${max} passo=${passo} cambia=${metti} /></div>`;
const Divise = ({ titolo, voci, scelta, cambia, children }) => html`<${Card} libera><b>${s(titolo)}</b><div class="benv-segmenti"><${Segmenti} voci=${voci} scelta=${scelta} cambia=${cambia} nome=${titolo} /></div>${children}<//>`;

function InVista({ g }) {
  const { passo, vede, su, apri } = g;
  const obiettivi = () => apri({ titolo: "I tuoi obiettivi", dentro: () => html`<${Obiettivi} />` });
  if (passo === "areas") return html`${vede("areas.training") && html`<${Card}><${Chiave} k="areas.training" icona="train" area="training" titolo="Allenamento" dettaglio="Sedute, schede, corsa" /><${Chiave} k="areas.nutrition" icona="food" area="nutrition" titolo="Nutrizione" dettaglio="Diario dei pasti, acqua, ricette" /><${Chiave} k="areas.mind" icona="mind" area="mind" titolo="Diario" dettaglio="Check-in, diario, pause" />
        <${RigaLeva} icona="health" area="health" titolo="Salute" dettaglio="Misure, visite, documenti" acceso=${su("health")} cambia=${(v) => imposta("areas.health", v)} /><//><${Card} libera><b aria-hidden="true">${s("Nome")}</b><${TestoImpostazione} chiave="profile.name" titolo="Nome" segno="Come ti chiami" classe="benv-nome" /><//>`}
      ${vede("apri.collega") && !sincro.collegata && html`<${Card}><${Riga} icona="sync" titolo="Usi già WellCraft su un altro dispositivo?" dettaglio="Collegalo: ritrovi qui le scelte già fatte." fai=${() => apri({ titolo: "Sincronizzazione", dentro: () => html`<${SchedaSincro} />` })} /><//>`}`;
  if (passo === "training") return vede("training.area.*") && html`<${Card} libera><${SceltaParti} primo /><//>`;
  if (passo === "nutrition") {
    const kcal = get("nutrition.goals.get", { date: oggi() })?.kcal;
    return html`${vede("nutrition.goals.set") && html`<${Card}><${Riga} icona="flag" area="nutrition" titolo=${kcal ? "I tuoi obiettivi" : "Imposta i tuoi obiettivi"} dettaglio=${kcal ? `${n(kcal, 0)} kcal` : "Calorie e macro del giorno. Per ora nessuno."} fai=${() => obiettivi()} /><//>`}
      ${vede("privacy.food_online") && html`<${Card} libera><${RigaLeva} titolo="Cerca alimenti online" acceso=${onlineAcceso()} cambia=${accendiOnline} /><${Corpo}>${html`${avvisoOnline()}`}<//><${NotaImp}>Vale solo su questo dispositivo.<//><//>`}`;
  }
  if (passo === "mind") return vede("mind.time_goal") && html`<${Card} libera><b>${s("Tempo per te")}</b><${Corpo}>Quante volte a settimana vuoi scrivere, meditare o fermarti. È facoltativo.<//><div class="area-mind benv-tempo"><${TempoObiettivo} /></div><//>`;
  if (passo === "ai") return html`<div class="benv-ia"><${Collega} largo=${false} /><${Scheda}><${TabellaPermessi} chiedi=${(l) => apri({ titolo: "Permessi e informativa", nudo: true, dentro: (via) => html`<${ChiedePermesso} chieste=${l} fatto=${async (si) => { if (si) await accendi(l); via(); }} />` })} /><//></div>`;
  if (passo === "devices") return html`<div class="benv-ia"><${SchedaSincro} /></div>${sincro.collegata ? html`<${Consensi} scopi=${["daily", "server", "journal"]} />` : html`<${NotaImp}>Che cosa può passare lo scegli dopo il collegamento, una voce per volta.<//>`}`;
  if (passo === "reminders") return html`<${Avvisi} g=${g} />`;
  return html`<${Divise} titolo="Tema" voci=${[["system", "Automatico"], ["light", "Chiaro"], ["dark", "Scuro"]]} scelta=${impostazione("appearance.scheme") || "system"} cambia=${mettiTema} /><${Divise} titolo="Lingua" voci=${lingueScelte} scelta=${linguaScelta()} cambia=${(v) => chiusura.cambiaLingua(v)} />
    ${vede("units.distance") && html`<${Divise} titolo="Distanza" voci=${[["km", "km"], ["mi", "mi"]]} scelta=${impostazione("units.distance") || "km"} cambia=${(v) => imposta("units.distance", v)} />`}`;
}
/** Le modifiche ai promemoria, una per volta: ognuna parte da com'è adesso e cambia solo ciò che dice, così l'ora e l'interruttore non si sovrascrivono. */
let fila = Promise.resolve();
const attesi = new Set();
const inFila = (fai) => { const r = (fila = fila.then(fai, fai)), via = () => attesi.delete(r); attesi.add(r); r.then(via, via); return r; };
// Chiudendo la finestra si aspettano tutte, comprese quelle che partono uscendo dal campo.
primaDiChiudere(async () => { let bene = true; while (attesi.size) if ((await Promise.all(attesi)).includes(null)) bene = false; return bene; });
const correggi = (id, cambi) => inFila(async () => { const r = await leggi("settings.reminders.get", { id }); return r && scrivi("settings.reminders.save", { id, kind: r.kind, title: r.title, time: r.time, weekdays: r.weekdays ?? "", body: r.body ?? "", enabled: !!r.enabled, ...(r.lead_days == null ? {} : { lead_days: r.lead_days }), ...cambi }); });
/** Accende una proposta. Se intanto ce n'è già uno di quel tipo (un secondo clic, un altro dispositivo) non se ne fa un altro: si mostra quello. */
const crea = (kind, x) => inFila(async () => { const r = await calcola("settings.reminders.list"); if (!r.ok) { mostraErrore(r.error); return null; } if (r.data?.some((y) => y.kind === kind)) { aggiorna(); return {}; } return scrivi("settings.reminders.save", { kind, ...x }); });
/** L'ora di una proposta ancora spenta: vale quando la si accende, e resta finché la guida è aperta. */
let proposte = {};
/** L'ora accanto all'interruttore. Si salva quando ci si ferma o si esce dal campo; lasciata a metà, torna quella di prima. */
function OraRiga({ nome, valore, metti }) {
  const [v, setV] = useState(null), r = useRef({}); r.current.valore = valore; r.current.metti = metti;
  if (v !== null && v === valore) setV(null);
  const salva = async () => { const o = r.current, x = o.nuova; clearTimeout(o.attesa); o.nuova = null; if (!x || x === (o.scrive ?? o.valore)) return true;
    o.scrive = x; let si; try { si = (await o.metti(x)) !== null; } finally { if (o.scrive === x) o.scrive = null; } if (si) return true;   // mentre si scrive, l'ora di prima è di nuovo una modifica
    // Non si è salvata. Mentre si chiude resta scritta, così «Riprova» la salva davvero; se no torna quella di prima.
    if (chiusura.corso || chiusura.domanda) o.nuova ??= x; else if (!o.nuova) setV(null);
    return false; };
  useEffect(() => { const togli = primaDiChiudere(() => !r.current.nuova || salva()); return () => { togli(); salva(); }; }, []);
  return html`<input type="time" required value=${v ?? valore} aria-label=${f("Ora, %@", s(nome))} onInput=${(e) => { const x = e.currentTarget.value, o = r.current; setV(x); clearTimeout(o.attesa); o.nuova = x; if (x) o.attesa = setTimeout(salva, 600); }} onBlur=${() => { if (r.current.nuova === "") { r.current.nuova = null; setV(null); } else salva(); }} />`;
}
const ARRIVANO = {
  qui: "Gli avvisi di allenamento e pasti arrivano su questo Mac. Se colleghi un telefono, arrivano lì. Quelli del Diario arrivano dove li accendi.",
  computer: "Gli avvisi di allenamento e pasti arrivano su ogni computer collegato. Se colleghi un telefono, arrivano lì. Quelli del Diario arrivano dove li accendi.",
  telefono: "Gli avvisi di allenamento e pasti arrivano sul telefono collegato, non su questo Mac. Quelli del Diario arrivano dove li accendi.",
};
/** Quelli che ci sono già: quello del Diario, acceso qui, suona qui (`lead_days` 1, come in diario-parti.js). Se non ce n'è, una proposta spenta che non scrive niente finché non si accende. */
function Avvisi({ g }) {
  const lista = get("settings.reminders.list") ?? [], attivi = accesa("reminders.enabled");
  const giorni = (r) => { const d = String(r.weekdays ?? "").split(",").map(Number).filter(Boolean).sort(); return !d.length || d.length === 7 ? s("Ogni giorno") : d.map((x) => s(GIORNI[x - 1])).join(", "); };
  const righe = (tipo, area, icona, titolo, base, altro = {}) => {
    const l = lista.filter((r) => r.kind === tipo), mente = tipo === "mind_time", ora = proposte[tipo] ?? base;
    return l.length ? l.map((r) => { const nome = mente ? titolo : r.title; return html`<${RigaLeva} key=${r.id} icona=${icona} area=${area} titolo=${nome} dettaglio=${!mente && tipo === "training" && r.body ? s(r.body) : giorni(r)} acceso=${!!r.enabled} cambia=${(v) => correggi(r.id, { enabled: v, ...(mente && (v || r.lead_days == null) ? { lead_days: 1 } : {}) })}><${OraRiga} nome=${nome} valore=${r.time ?? ""} metti=${(time) => correggi(r.id, { time })} /><//>`; })
      : html`<${RigaLeva} key=${tipo} icona=${icona} area=${area} titolo=${titolo} dettaglio="Ogni giorno" acceso=${false} cambia=${() => crea(tipo, { title: s(titolo), time: proposte[tipo] ?? base, enabled: true, ...altro })}><${OraRiga} nome=${titolo} valore=${ora} metti=${(time) => { proposte[tipo] = time; notifica(); }} /><//>`; };
  return html`<${Card}><${Chiave} k="reminders.enabled" icona="bell" titolo="Promemoria attivi" dettaglio="Spento, non arriva nessun avviso." /><//>
    <${Card} spenta=${!attivi}>${g.su("training") && righe("training", "training", "train", "Allenamento", "18:00")}${g.su("nutrition") && righe("nutrition", "nutrition", "food", "Pasti", "13:00")}
      ${g.su("mind") && righe("mind_time", "mind", "mind", "Un momento per te", "21:00", { title: "WellCraft", lead_days: 1 })}<//>
    ${doveSuonano() && html`<${NotaImp}>${ARRIVANO[doveSuonano()]}<//>`}
    ${attivi && avvisi.spenti && html`<${NotaImp}>Le notifiche di WellCraft sono bloccate. Consentile nelle impostazioni del sistema, poi riaccendi il promemoria.<//><${Pulsante} onClick=${() => avvisi.impostazioni()}>Apri le impostazioni di sistema<//>`}`;
}
/** I consensi, uno per scheda, con il testo intero sotto gli occhi. Mai già accesi, e nessun «accetta tutto». */
function Consensi({ scopi }) {
  const l = get("privacy.get")?.choices; if (!l) return null;
  const avviso = l.find((c) => c.purpose === "notice") ?? {}, letta = !!avviso.granted;
  const metti = async (purpose, granted) => { if ((await scrivi("privacy.set", { purpose, granted })) !== null && purpose !== "notice" && sincro.collegata) fai("ora"); };
  return html`${!letta && html`<${Card} libera><b>${nucleo(avviso.title ?? "")}</b><${Corpo}>${html`${nucleo(avviso.text ?? "")}`}<//><${NotaImp}>Su Windows la mappa della corsa arriva da OpenFreeMap, non da Apple. Se scarichi la dettatura, il file arriva da Hugging Face; la tua voce resta sul PC. Anche questa app chiede a wellcraft.eu se c’è una versione nuova: lo spegni in Impostazioni › Preferenze.<//><div class="imp-link"><${Rimando} url=${INFORMATIVA}>Leggi la pagina completa<//></div><${Pulsante} stile="primario" onClick=${() => metti("notice", true)}>${avviso.renew ? "Ho letto il testo nuovo" : "Ho letto"}<//><//><${NotaImp}>Prima leggi «Dove stanno i tuoi dati».<//>`}
    ${scopi.map((p) => l.find((c) => c.purpose === p)).filter(Boolean).map((c) => { const serve = SERVE[c.purpose] && l.find((x) => x.purpose === SERVE[c.purpose]), fermo = !letta || (serve && !serve.granted);
      return html`<${Card} libera key=${c.purpose}><${RigaLeva} titolo=${nucleo(c.title)} acceso=${!!c.granted} spenta=${!c.granted && fermo} cambia=${(v) => metti(c.purpose, v)} /><${Corpo}>${html`${nucleo(c.text)}`}<//>
        ${c.elsewhere ? html`<${NotaImp}>L'hai acceso su un altro dispositivo. Per farlo valere anche qui, accendilo.<//>` : !c.granted && letta && serve && fermo && html`<${NotaImp}>${html`${f("Prima accendi «%@».", nucleo(serve.title))}`}<//>`}<//>`; })}`;
}

// ── «Altre opzioni»
function Altre({ g }) {
  const { passo, vede, apri } = g;
  if (passo === "areas") return html`<${Card}><${Riga} icona="down2" titolo="Importa i dati da un file" dettaglio="Sedute da un’altra app, o una copia di WellCraft." fai=${() => apri({ titolo: "Importa ed esporta", dentro: () => html`<${Trasferimento} />` })} /><//><${NotaImp}>Ogni pagina è fatta di riquadri. Con «Personalizza», in cima alla pagina, scegli quali vedere e in che ordine.<//>`;
  if (passo === "training") return html`<${AltreAllenamento} g=${g} />`;
  if (passo === "nutrition") {
    const ml = get("nutrition.water.day", { date: oggi() })?.goal_ml ?? 0;
    return html`${vede("nutrition.water.set_goal") && html`<${Card}><${Numero} titolo="Acqua al giorno" detto=${ml ? `${n(ml, 0)} ml` : s("Nessun traguardo")} valore=${ml} min=${0} max=${10000} passo=${250} metti=${(v) => scrivi("nutrition.water.set_goal", { ml: v })} /><//>`}${vede("nutrition.fast.set") && html`<${Card}><${Digiuno} /><//>`}
      ${(vede("nutrition.goals.set") || vede("nutrition.profile.set")) && html`<${Card}>${vede("nutrition.goals.set") && html`<${Riga} titolo="Cosa vedere" dettaglio="Calorie, macronutrienti, peso e barre" fai=${() => apri({ titolo: "Cosa vedere", dentro: () => html`<${Obiettivi} />` })} />`}${vede("nutrition.profile.set") && html`<${Riga} titolo="Dati per il calcolo" dettaglio="Altezza, anno di nascita, attività" fai=${() => apri({ titolo: "Dati per il calcolo", dentro: () => html`<${Obiettivi} />` })} />`}<//>`}`;
  }
  if (passo === "ai") return html`<${Card} libera><${ScegliModello} /><//>${vede("apri.profilo") && html`<${Card}><${Riga} icona="flag" titolo="Il tuo profilo" dettaglio="Obiettivi e punti fermi, per la tua IA" fai=${() => apri({ titolo: "Il tuo profilo", dentro: () => html`<${Profilo} />` })} /><//>`}<${Etichetta}>Se la IA legge da un tuo server<//><${Consensi} scopi=${["ai_claude", "ai_chatgpt"]} />`;
  if (passo === "devices") return html`<${Card} libera><${Condivisi} /><//>`;
  if (passo === "look") return html`<div class="benv-ia"><${RiquadroAggiornamenti} /></div>`;
  return html`<${Card}>${vede("apri.promemoria") && html`<${Riga} titolo="Nuovo promemoria" dettaglio="Con l’ora, i giorni e il testo che vuoi." fai=${() => apri({ titolo: "Nuovo promemoria", nudo: true, dentro: (via) => html`<${InPorta} chiudi=${via}><${ModuloAvviso} id=${0} /><//>` })} />`}
    ${vede("reminders.quiet_from") && html`<${Riga} titolo="Ore di silenzio" valore=${`${impostazione("reminders.quiet_from") || "22:00"}–${impostazione("reminders.quiet_to") || "08:00"}`} fai=${() => apri({ titolo: "Ore di silenzio", dentro: (via) => html`<${Silenzio} fatto=${via} />` })} />`}
    ${vede("reminders.deadlines") && html`<${Chiave} k="reminders.deadlines" titolo="Scadenze di Salute" dettaglio="Avvisano solo se le notifiche sono consentite." />`}<//>`;
}
/** Il modulo si chiude tornando al passo, non chiudendo la guida. */
const InPorta = ({ chiudi, children }) => { const p = useContext(Pannello); return html`<${Pannello.Provider} value=${{ ...p, chiudi, esci: chiudi }}>${children}<//>`; };
/** Cambia un'impostazione partendo da com'è nell'archivio, una modifica per volta: due tocchi vicini valgono entrambi. */
const ritocca = (key, fai) => inFila(async () => { const r = await calcola("settings.get", { key }); if (!r.ok) { mostraErrore(r.error); return null; } const v = fai(r.data?.value ?? ""); return v === null ? {} : imposta(key, v); });
const fra = (x, min, max) => Math.min(max, Math.max(min, x));
function AltreAllenamento({ g }) {
  const rec = parseFloat(impostazione("training.rest_s")) || 90, asta = parseFloat(impostazione("training.bar_kg") || "20"), scelti = dischiSalvati(), tutti = [...new Set([...leggiDischi(DISCHI), ...scelti])].sort((a, b) => b - a);
  const v = impostazioniAllenamento(), metti = cambiaAllenamento;
  return html`${g.vede("training.rest_s") && html`<${Card}><${Numero} titolo="Recupero fra le serie" detto=${`${n(rec, 0)} s`} valore=${rec} min=${15} max=${600} passo=${15} metti=${(x) => ritocca("training.rest_s", (v) => String(Math.round(fra((parseFloat(v) || 90) + x - rec, 15, 600))))} /><${Numero} titolo="Bilanciere" detto=${`${n(asta, 2)} kg`} valore=${asta} min=${0} max=${40} passo=${2.5} metti=${(x) => ritocca("training.bar_kg", (v) => String(fra(parseFloat(v || "20") + x - asta, 0, 40)))} />
        <div class="benv-dischi"><b>${s("Dischi disponibili (kg)")}</b><div>${tutti.map((x) => { const si = scelti.includes(x); return html`<button type="button" key=${x} class=${si ? "su" : ""} aria-pressed=${si} onClick=${() => ritocca("training.plates", (v) => { const ora = leggiDischi(v || DISCHI), l = (si ? ora.filter((y) => y !== x) : [...new Set([...ora, x])]).sort((a, b) => b - a); return l.length ? l.join() : null; })}>${n(x, 2)}</button>`; })}</div></div><//>
      <${Card}><${RigaLeva} titolo="Recupero automatico" dettaglio="Parte quando spunti una serie." acceso=${v.auto_rest} cambia=${(x) => metti({ auto_rest: x })} /><${RigaLeva} titolo="Suono e vibrazione" acceso=${v.sound} cambia=${(x) => metti({ sound: x })} /><${RigaLeva} titolo="Nascondi il riscaldamento fatto" acceso=${v.hide_warm_done} cambia=${(x) => metti({ hide_warm_done: x })} />
        <${Numero} titolo="RIR predefinito" detto=${String(v.rir_default)} valore=${v.rir_default} min=${0} max=${5} passo=${1} metti=${(x) => metti((y) => ({ rir_default: fra(y.rir_default + x - v.rir_default, 0, 5) }))} /><//>
      <${Card}><${Riga} icona="train" area="training" titolo="La mia palestra" dettaglio="Gli attrezzi che hai" fai=${() => g.apri({ titolo: "La mia palestra", nudo: true, dentro: (via) => html`<div class="area-training"><${FoglioPalestra} chiudi=${via} /></div>` })} /><//>`}${g.vede("training.run.map.set") && html`<${Card} libera><${LevaMappa} /><//>`}`;
}
/** Una modifica al digiuno per volta, sopra gli orari di adesso: due vicine valgono entrambe. Un'ora cambiata dopo averlo spento non lo riaccende. */
const cambiaDigiuno = (x, accende) => inFila(async () => { const r = await calcola("nutrition.fast.get", { time: adesso() }), d = r.data ?? {}; if (!r.ok) { mostraErrore(r.error); return null; } if (!accende && !d.enabled) return {}; return scrivi("nutrition.fast.set", { from: d.from ?? "12:00", to: d.to ?? "20:00", remind: !!d.remind, ...x }); });
function Digiuno() {
  const d = get("nutrition.fast.get", { time: adesso() }) ?? {}, a = d.from ?? "12:00", b = d.to ?? "20:00", salva = cambiaDigiuno, ora = (t, v, k) => html`<label class="benv-ora"><span>${s(t)}</span><input type="time" value=${v} onChange=${(e) => e.currentTarget.value && salva({ [k]: e.currentTarget.value })} /></label>`;
  return html`<${RigaLeva} titolo="Digiuno a finestra" dettaglio="Solo orari, nessun consiglio" acceso=${!!d.enabled} cambia=${(v) => (v ? salva({}, true) : inFila(() => scrivi("nutrition.fast.set", { off: true })))} />${d.enabled && html`${ora("Si mangia dalle", a, "from")}${ora("Fino alle", b, "to")}`}`;
}
function Silenzio({ fatto }) {
  const [da, setDa] = useState(impostazione("reminders.quiet_from") || "22:00"), [a, setA] = useState(impostazione("reminders.quiet_to") || "08:00"), ora = (t, v, set) => html`<label class="benv-ora"><span>${s(t)}</span><input type="time" value=${v} onInput=${(e) => set(e.currentTarget.value)} /></label>`;
  return html`<${Card}>${ora("Dalle", da, setDa)}${ora("Alle", a, setA)}<//><${NotaImp}>In questa fascia le notifiche non suonano: quelle previste arrivano alla fine. Vale anche oltre la mezzanotte.<//><${Pulsante} stile="primario" disabled=${!da || !a} onClick=${async () => { if ((await scrivi("settings.set_many", { values: { "reminders.quiet_from": da, "reminders.quiet_to": a } })) !== null) fatto(); }}>Salva<//>`;
}
function ScegliModello() {
  const k = ia.scelta; useEffect(() => { if (k) ia.carica(k).then(notifica); }, [k]);
  if (!k) return html`<p>${s("Modello e impegno si scelgono dopo aver collegato la tua IA.")}</p>`;
  const l = modelli(k), ora = ia.ricordata(k), m = l.find((x) => x.id === ora.model), sforzi = m?.efforts ?? [];
  if (l.length < 2 && !sforzi.length) return html`<p>${s("Usa il modello scelto nel suo programma.")}</p>`;
  return html`${l.length > 1 && html`<label class="benv-ora"><span>${s("Modello")}</span><${Menu} valore=${ora.model} voci=${l.map((x) => [x.id, x.name])} cambia=${(id) => { const x = l.find((y) => y.id === id); ia.preferisci({ ...ora, model: id, name: x.name, effort: null }); }} /></label>`}
    ${sforzi.length > 0 && html`<label class="benv-ora"><span>${s("Impegno")}</span><${Menu} valore=${ora.effort ?? ""} voci=${[["", "Predefinito"], ...sforzi.map((e) => [e, impegno(e)])]} cambia=${(e) => ia.preferisci({ ...ora, effort: e || null })} /></label>`}`;
}
function Riepilogo({ g }) {
  const saltati = PASSI.filter((p) => g.saltati.has(p) && p !== g.passo && g.visibile(p));
  const attive = [["training", "Allenamento"], ["nutrition", "Nutrizione"], ["mind", "Diario"], ["health", "Salute"]].filter(([a]) => g.su(a)).map(([, t]) => s(t)); if (ia.scelta) attive.push(ia.scelta === "claude" ? "Claude" : "ChatGPT");
  if (sincro.collegata) attive.push(s("Sincronizzazione"));
  return html`<${Etichetta}>Riepilogo<//><${Card}><${Riga} icona="tick" titolo="Acceso" dettaglio=${attive.join(", ") || "Niente, per ora"} />${saltati.map((p) => html`<${Riga} key=${p} titolo=${parole({ ...g, passo: p })[0]} dettaglio="Saltato" valore="Apri" fai=${() => g.vai({ passo: p })} />`)}<//>`;
}
