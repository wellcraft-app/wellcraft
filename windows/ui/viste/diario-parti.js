// I pezzi del Diario (apple/App/JournalPage.swift, TimeForYou.swift): campanella, settimana, righe di «Rileggi», grafico delle risposte, ciò che resta del piano.
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, calcola, scrivi, aggiorna, mostraErrore, impostazione, accesa, imposta, ricordo } from "../nucleo.js";
import { s, f } from "../lingua.js";
import { oggi, sposta, distanza, dataLunga, dataCorta, formatta, lunedi } from "../formati.js";
import { Icona, Tasto, Interruttore, MenuTasto } from "../componenti.js";
import { Nuvola } from "../nuvola.js";
import { Calendario } from "../calendario.js";
import { useScopre } from "../movimento.js";
import { offri, chiudi } from "../annulla.js";
import { annuncia } from "../annuncio.js";
import { SCALE } from "./checkin.js";
import { PRATICHE, titoloVoce, giornoLetto, detta, siToglie, togli, minuti } from "./diario-parole.js";

/** Titolo di una scheda con ciò che gli sta accanto (JournalHead). */
export const Capo = ({ titolo, children }) => html`<header class="capo"><h2>${s(titolo)}</h2><span class="spazio" />${children}</header>`;
/** Comando di testo, con un nome completo per il lettore di schermo («Apri, Gratitudine, 9:40»). */
export const Collega = ({ testo, detto, fai }) => html`<button type="button" class="collega-diario" aria-label=${detto ? `${s(testo)}, ${detto}` : null} onClick=${fai}>${s(testo)}</button>`;

// ── Promemoria. Avvisa un dispositivo solo, quello su cui la persona li ha accesi: 1 il computer, 2 il telefono.
const QUI = 1, GIORNI = ["Lunedì", "Martedì", "Mercoledì", "Giovedì", "Venerdì", "Sabato", "Domenica"];
const rigaDi = (p, righe = get("settings.reminders.list")) => (righe ?? []).find((r) => r.kind === "mind_" + p) ?? null;
const giorniScelti = (r) => { const x = new Set(String(r?.weekdays ?? "").split(",").map(Number).filter(Boolean)); return x.size ? x : new Set([1, 2, 3, 4, 5, 6, 7]); };
/** Un cambio per volta, ognuno sulla riga com'è adesso nell'archivio: con due tocchi rapidi il secondo non perde il primo. Se non si legge non si scrive.
 *  `cambia(riga)` dà che cosa scrivere, o null se non serve. Risponde con ciò che è stato scritto, o null. */
let turno = Promise.resolve();
const salvaPromemoria = (p, cambia) => (turno = turno.then(async () => {
  const l = await calcola("settings.reminders.list"); if (!l.ok) { mostraErrore(l.error); return null; }
  const era = rigaDi(p, l.data), x = cambia(era); if (!x) return null; const g = x.giorni ?? era?.weekdays;
  return (await scrivi("settings.reminders.save", { kind: "mind_" + p, title: "WellCraft", time: x.ora, enabled: x.su, lead_days: x.dove ?? QUI, ...(era ? { id: era.id } : {}), ...(g ? { weekdays: g } : {}) })) && x;
}));
/** L'ora in cui arriva davvero, se cade nelle ore di silenzio; altrimenti nulla. */
function spostata(ora) {
  const m = (x) => { const p = String(x).split(":").map(Number); return p.length === 2 && p.every((v) => !Number.isNaN(v)) ? p[0] * 60 + p[1] : null; }, t = m(ora), a = m(impostazione("reminders.quiet_from", "22:00")), b = m(impostazione("reminders.quiet_to", "08:00"));
  if (t === null || a === null || b === null || a === b || !(a < b ? t >= a && t < b : t >= a || t < b)) return null;
  return `${String(Math.floor(b / 60)).padStart(2, "0")}:${String(b % 60).padStart(2, "0")}`;
}
/** La campanella: spenta, o con l'ora. */
export function Campanella({ pratica }) {
  const [su, set] = useState(false), d = useRef(), r = rigaDi(pratica), acceso = !!r?.enabled, titolo = s(PRATICHE[pratica][0]);
  const via = () => { set(false); d.current?.querySelector("button")?.focus({ preventScroll: true }); };
  return html`<span class="campanella" ref=${d} onKeyDown=${(e) => { if (su && e.key === "Escape") { e.preventDefault(); e.stopPropagation(); via(); } }}><button type="button" class=${acceso ? "su" : ""} title=${s(acceso ? "Promemoria di ogni giorno" : "Ricordamelo ogni giorno")} aria-haspopup="dialog" aria-expanded=${su} aria-label=${`${f("Promemoria, %@", titolo)}: ${!acceso ? s("Spento") : r.weekdays ? r.time : f("Ogni giorno alle %@", r.time)}`} onClick=${() => set(!su)}><${Icona} nome="bell" lato=${17} />${acceso && html`<b>${r.time}</b>`}</button>
    ${su && html`<${Nuvola} classe="nuvola promemoria area-mind" role="dialog" aria-label=${titolo} chiudi=${() => set(false)}><${ModuloPromemoria} pratica=${pratica} /><//>`}</span>`;
}
function ModuloPromemoria({ pratica }) {
  const r = rigaDi(pratica), acceso = !!r?.enabled, [ora, setOra] = useState(() => r?.time ?? PRATICHE[pratica][2]), d = useRef(), ultima = useRef(), mostrata = useRef(ora);
  // `mostrata`: l'ora letta o salvata per ultima. Se nel campo c'è ancora quella, la persona non l'ha toccata: vale quella dell'archivio, che può essere cambiata altrove.
  const salva = async (cambia) => {
    const toccata = ora && ora !== mostrata.current, x = await salvaPromemoria(pratica, (era) => { const y = cambia(era); return y && { ora: toccata ? ora : era?.time ?? PRATICHE[pratica][2], ...y }; });
    if (x) { mostrata.current = x.ora; setOra((o) => o === ora ? x.ora : o); }
  };
  useEffect(() => { if (r?.time && (ora === mostrata.current || ora === r.time)) { mostrata.current = r.time; setOra(r.time); } }, [r?.time, ora]);
  // L'ora si salva quando si smette di cambiarla, o chiudendo: ogni tasto riscriverebbe la riga e gli avvisi.
  ultima.current = () => { if (ora && ora !== mostrata.current) salva((era) => era?.enabled && era.time !== ora ? { su: true, dove: era.lead_days } : null); };
  useEffect(() => { const t = setTimeout(() => ultima.current(), 500); return () => clearTimeout(t); }, [ora]);
  useEffect(() => { d.current.querySelector("input")?.focus(); return () => ultima.current(); }, []);
  const gira = (su) => salva(() => ({ su })), giorni = giorniScelti(r), arriva = spostata(ora);
  const nota = (t) => html`<small>${s(t)}</small>`;
  return html`<div ref=${d}><h2>${s(PRATICHE[pratica][0])}</h2><${Interruttore} titolo=${pratica === "time" ? "Ricordamelo" : "Ricordamelo ogni giorno"} acceso=${acceso} cambia=${gira} />
    ${pratica === "time" && html`<div class="giorni">${GIORNI.map((g, i) => { const k = i + 1, su = giorni.has(k); return html`<button type="button" class=${su ? "su" : ""} aria-pressed=${su} aria-label=${s(g)} onClick=${() => salva((era) => { const x = giorniScelti(era); if (!x.has(k)) x.add(k); else if (x.size > 1) x.delete(k); return { su: !!era?.enabled, dove: era?.lead_days, giorni: [...x].sort().join(",") }; })}>${s(g)[0]}</button>`; })}</div>`}
    <label class="ora-promemoria"><span>${s("Ora")}</span><input type="time" value=${ora} onInput=${(e) => setOra(e.currentTarget.value)} /></label>
    ${acceso && !accesa("reminders.enabled") ? html`${nota("I promemoria di WellCraft sono spenti: questo non arriva finché non li riaccendi.")}<${Collega} testo="Riaccendi i promemoria" fai=${() => imposta("reminders.enabled", true)} />`
      : acceso && r.lead_days !== QUI ? html`${nota("L’avviso arriva sull’iPhone, dove l’hai acceso.")}<${Collega} testo="Avvisami qui" fai=${() => gira(true)} />`
      : html`${arriva && html`<small class="piena">${f("Cade nelle ore di silenzio: arriva alle %@.", arriva)}</small>`}${nota("L’avviso non dice di che cosa si tratta.")}`}</div>`;
}

// ── «Tempo per te»: conta e basta. Nessun anello, barra, serie da mantenere, confronto o commento.
export const PERIODI = [["week", "Settimana"], ["month", "Mese"], ["half", "Sei mesi"]];
export const periodo = () => { const v = ricordo.leggi("mind.time.span"); return PERIODI.some(([k]) => k === v) ? v : "week"; };
/** Settimana e mese del calendario; i sei mesi sono ventisei settimane intere, fino a questa. */
function giorniDi(p) {
  const g = oggi(), lun = lunedi(g), [a, m] = g.split("-").map(Number), da = p === "month" ? g.slice(0, 8) + "01" : p === "week" ? lun : sposta(lun, -175), q = p === "month" ? new Date(a, m, 0).getDate() : p === "week" ? 7 : 182;
  return Array.from({ length: q }, (_, i) => sposta(da, i));
}
export function TempoPerTe({ c, quale }) {
  const largo = c.dentro > 480, basso = !c.alto, giorni = giorniDi(quale), r = get("mind.time", { from: giorni[0], to: giorni.at(-1) }), [puntato, punta] = useState(null), si = new Map((r?.days ?? []).map((d) => [d.date, d]));
  useEffect(() => punta(null), [quale]);
  const cifra = (v, che) => html`<p><b>${v}</b><span>${s(che)}</span></p>`, vuoto = "Nessuno scritto o meditazione in questo periodo.";
  const detto = (g) => { const d = si.get(g), p = d?.pauses ?? 0, w = d?.written ?? 0, m = d?.minutes ?? 0; return `${dataLunga(g)}: ${d ? [m > 0 ? minuti(m) : p > 0 && (p === 1 ? s("1 pausa") : f("%lld pause", p)), w > 0 && (w === 1 ? s("1 scritto") : f("%lld scritti", w))].filter(Boolean).join(", ") : s("nessuno scritto o meditazione")}`; };
  return html`<div class=${`tempo${largo ? " largo" : ""}${basso ? " basso" : ""}`}><div class="conti"><div class="cifre-diario">
      ${r?.minutes > 0 ? cifra(minuti(r.minutes), "di meditazione e pause") : r?.pauses > 0 && cifra(r.pauses, r.pauses === 1 ? "pausa" : "pause")}${r?.written > 0 && cifra(r.written, r.written === 1 ? "volta in cui hai scritto" : "volte in cui hai scritto")}${r?.active_days > 0 && cifra(r.active_days, r.active_days === 1 ? "giorno in cui hai scritto o meditato" : "giorni in cui hai scritto o meditato")}</div>
      ${!largo && basso && r?.moments === 0 && html`<small>${s(vuoto)}</small>`}${largo && html`<span class="spazio" /><${Obiettivo} />`}</div>
    ${(largo || !basso) && html`<div class="giorni-tempo"><${Quadretti} giorni=${giorni} quale=${quale} basso=${basso} si=${si} puntato=${puntato} punta=${punta} /><small>${r && (puntato ? detto(puntato) : s(r.moments === 0 ? vuoto : "Pieno: hai scritto o meditato. Il check-in non conta."))}</small></div>`}
    ${!largo && html`<span class="spazio" /><${Obiettivo} />`}</div>`;
}
/** I giorni del periodo, pieni o vuoti: un solo colore, nessuna intensità. */
function Quadretti({ giorni, quale, basso, si, puntato, punta }) {
  const g = oggi(), fitto = basso && quale === "month", vuoti = quale === "month" ? distanza(lunedi(giorni[0]), giorni[0]) : 0;
  return html`<div class=${`quadretti ${quale}${fitto ? " fitti" : ""}`} role="img" aria-label=${`${s("Giorni in cui hai scritto o meditato")}: ${si.size ? [...si.keys()].sort().slice(-31).map(dataLunga).join(", ") : s("Nessuno")}`} onPointerLeave=${() => punta(null)}>
    ${quale !== "half" && !fitto && GIORNI.map((x) => html`<small key=${x}>${s(x)[0]}</small>`)}${Array.from({ length: vuoti }, (_, i) => html`<span key=${"v" + i} />`)}
    ${giorni.map((d) => html`<i key=${d} class=${`${si.has(d) ? "pieno" : d > g ? "poi" : ""}${d === g ? " oggi" : ""}${d === puntato ? " puntato" : ""}`} onPointerEnter=${() => punta(d > g ? null : d)} onClick=${() => d <= g && punta(d)} />`)}</div>`;
}
/** Quante volte alla settimana, se la persona lo vuole. Spento finché non lo accende. */
export function Obiettivo() {
  const q = parseInt(impostazione("mind.time_goal", "0"), 10) || 0, w = giorniDi("week"), fatti = q > 0 ? get("mind.time", { from: w[0], to: w[6] })?.moments ?? 0 : 0, voce = (k) => ({ testo: k === 0 ? "Nessun obiettivo" : k === 1 ? "1 momento a settimana" : f("%lld momenti a settimana", k), fai: () => imposta("mind.time_goal", String(k)) });
  return html`<div class="obiettivo">${q > 0 && html`<span>${fatti === 1 ? f("1 momento su %lld questa settimana", q) : f("%lld momenti su %lld questa settimana", fatti, q)}</span>`}<${MenuTasto} classe="collega-tempo" testo=${q > 0 ? "Cambia" : "Scegli un obiettivo"} voci=${[0, 1, 2, 3, 4, 5, 6, 7].map(voce)} /><span class="spazio" /><${Campanella} pratica="time" /></div>`;
}

// ── La settimana: un segno dove c'è qualcosa. I giorni che devono venire hanno solo il nome.
export const SettimanaDiario = ({ giorni, scelto, scegli }) => html`<div class="settimana-diario">${giorni.map((d) => { const poi = d.date > oggi(), dentro = html`<span>${formatta(d.date, { weekday: "short" }).replace(".", "").toLowerCase()}</span><i class=${`${d.done ? "fatto" : ""}${d.date === scelto ? " scelto" : ""}`} hidden=${poi}>${d.done && html`<${Icona} nome="tick" lato=${13} />`}</i>${poi && html`<em />`}`; return poi ? html`<div class="poi" aria-hidden="true" key=${d.date}>${dentro}</div>` : html`<button type="button" key=${d.date} class=${d.date === scelto ? "su" : ""} aria-pressed=${d.date === scelto} aria-label=${`${dataLunga(d.date)}: ${s(d.done ? "C’è qualcosa" : "Nessuna spunta")}`} onClick=${() => scegli(d.date)}>${dentro}</button>`; })}</div>`;

/** Il giorno che si rilegge: prima, dopo, o scelto dal calendario. */
export function PassoGiorno({ giorno, vai }) {
  const [su, set] = useState(false), d = useRef(), eOggi = giorno === oggi(), detto = eOggi ? s("Oggi") : dataLunga(giorno);
  const via = () => { set(false); d.current?.querySelector(".quale")?.focus({ preventScroll: true }); };
  return html`<span class="passo-giorno" ref=${d} onKeyDown=${(e) => { if (su && e.key === "Escape") { e.preventDefault(); e.stopPropagation(); via(); } }}><${Tasto} tipo="tondo" etichetta="Giorno precedente" onClick=${() => vai(sposta(giorno, -1))}><${Icona} nome="back" lato=${16} /><//>
    <span><button type="button" class="quale" title=${s("Scegli un giorno")} aria-haspopup="dialog" aria-expanded=${su} aria-label=${`${s("Scegli un giorno")}: ${detto}`} onClick=${() => set(!su)}>${detto}</button>${su && html`<${Nuvola} classe="nuvola calendario area-mind" role="dialog" aria-label=${s("Scegli un giorno")} chiudi=${() => set(false)}><${Calendario} giorno=${giorno} fine=${oggi()} scegli=${(x) => { vai(x); via(); }} />${!eOggi && html`<${Tasto} tipo="collega" onClick=${() => { vai(oggi()); via(); }}>Torna a oggi<//>`}<//>`}</span>
    <${Tasto} tipo="tondo" etichetta="Giorno successivo" disabled=${eOggi} onClick=${() => vai(sposta(giorno, 1))}><${Icona} nome="right" lato=${16} /><//></span>`;
}
// ── Le righe di un giorno e della ricerca
const Riga = ({ ora, testo, che, righe, children, colonna = true }) => html`<li class="riga-diario">${colonna && html`<span class="ora">${ora}</span>`}<div><p class=${"testo" + (righe ? " taglia" : "")} style=${righe ? { WebkitLineClamp: righe } : null}>${testo}</p>${che && html`<small>${che}</small>`}</div><span class="comandi-riga">${children}</span></li>`;
const lunga = (v) => v.testo.length > 600 || v.testo.split("\n").length > 12;
/** Tutto ciò che c'è in un giorno, con «Apri» e «Elimina». Cinquanta voci alla volta. */
export function ElencoGiorno({ giorno, apri, checkin }) {
  const { voci } = giornoLetto(giorno), [quante, setQuante] = useState(50), [intere, setIntere] = useState(() => new Set());
  useEffect(() => setQuante(50), [giorno]);
  if (!voci) return null;
  if (!voci.length) return html`<p class="sub niente">${s(giorno === oggi() ? "Oggi non c’è ancora niente." : "In questo giorno non hai scritto.")}</p>`;
  return html`<div class="elenco-giorno"><ul>${voci.slice(0, quante).map((v) => html`<${Riga} key=${v.id} ora=${v.ora} testo=${v.testo} che=${v.che} righe=${intere.has(v.id) || (v.tipo === "riflessione" && !lunga(v)) ? null : 12}>
      ${v.tipo === "voce" ? html`<${Collega} testo="Apri" detto=${detta(v)} fai=${() => apri(v.riga)} />` : v.tipo !== "riflessione" ? html`<${Collega} testo="Modifica" detto=${detta(v)} fai=${checkin} />` : lunga(v) && !intere.has(v.id) && html`<${Collega} testo="Mostra tutto" detto=${detta(v)} fai=${() => setIntere(new Set([...intere, v.id]))} />`}
      ${siToglie(v) && html`<button type="button" class="cestino" title=${s("Elimina")} aria-label=${f("Elimina, %@", detta(v))} onClick=${() => togli(v, giorno)}><${Icona} nome="trash" lato=${16} /></button>`}<//>${v.tipo === "riflessione" && html`<${Fonti} key=${v.id + "-fonti"} voci=${v.riga.entries ?? []} apri=${apri} />`}`)}</ul>
    ${voci.length > quante && html`<${Collega} testo="Mostra altre voci" fai=${() => setQuante(quante + 50)} />`}</div>`;
}
/** Gli scritti da cui nasce una riflessione. Se uno è stato eliminato il nucleo non lo dà più, e qui non c'è. */
function Fonti({ voci, apri }) {
  const [tutte, setTutte] = useState(false); if (!voci.length) return null;
  return html`<li class="fonti"><small>${s("Nasce da questi scritti")}</small>${(tutte ? voci : voci.slice(0, 4)).map((e) => { const parole = (e.body ?? "").trim() || titoloVoce(e), g = formatta(e.date, { day: "numeric", month: "long", year: "numeric" }); return html`<button type="button" key=${e.id} aria-label=${[s("Apri"), parole.slice(0, 60), g].join(", ")} onClick=${() => apri(e)}><b>${parole}</b><small>${g}</small></button>`; })}${voci.length > 4 && !tutte && html`<${Collega} testo=${f("Mostra tutti: %lld", voci.length)} fai=${() => setTutte(true)} />`}</li>`;
}
/** «Cerca»: le voci e le note dei check-in con tutte le parole chieste, in qualunque anno. Il nucleo dà le voci a pagine di cinquanta. */
export function Trovate({ q, vai }) {
  const [quante, setQuante] = useState(50); useEffect(() => setQuante(50), [q]);
  const pagine = Array.from({ length: quante / 50 }, (_, i) => get("mind.entries.list", { q, limit: 50, offset: i * 50 })), righe = pagine.flatMap((p) => p?.entries ?? []), totale = pagine[0]?.total ?? 0;
  if (pagine[0] === undefined) return null;
  if (!totale) return html`<p class="sub niente">${s("Nessuna voce con queste parole.")}</p>`;
  return html`<div class="elenco-giorno"><small role="status">${totale === 1 ? s("1 voce") : f("%lld voci", totale)}</small><ul>${righe.map((e, i) => { const nome = e.kind === "checkin" ? s("Check-in") : titoloVoce(e), quando = formatta(e.date, { weekday: "long", day: "numeric", month: "long", year: "numeric" }).replace(",", ""); return html`<${Riga} key=${i} colonna=${false} testo=${e.body || nome} che=${`${nome} · ${quando}`} righe=${4}><${Collega} testo="Vai al giorno" detto=${`${nome}, ${quando}`} fai=${() => vai(e.date)} /><//>`; })}</ul>${totale > quante && html`<${Collega} testo="Mostra altre voci" fai=${() => setQuante(quante + 50)} />`}</div>`;
}

// ── Le risposte nel tempo. Dove manca la risposta la linea si interrompe: un vuoto resta un vuoto.
export const DURATE = [[7, "7 giorni"], [28, "28 giorni"], [90, "90 giorni"]];
/** Colore, tratto e segno restano sempre gli stessi: dicono la domanda, mai se la risposta è buona. */
const SEGNI = { mood: "tondo", energy: "quadro", stress: "rombo", sleep: "triangolo", mental_load: "croce" }, tratto = (k) => (k === "sleep" || k === "mental_load" ? "5 4" : null);
/** Un segno centrato in (x, y) con l'area di Swift Charts. */
function Segno({ k, x, y, area }) {
  const r = Math.sqrt(area / Math.PI), l = Math.sqrt(area) / 2;
  if (k === "mood") return html`<circle cx=${x} cy=${y} r=${r} />`;
  if (k === "energy") return html`<rect x=${x - l} y=${y - l} width=${2 * l} height=${2 * l} />`;
  if (k === "stress") { const q = l * Math.SQRT2; return html`<path d=${`M${x} ${y - q}L${x + q} ${y}L${x} ${y + q}L${x - q} ${y}Z`} />`; }
  if (k === "sleep") { const q = r * 1.35; return html`<path d=${`M${x} ${y - q}L${x + q} ${y + q * 0.75}H${x - q}Z`} />`; }
  const a = l * 1.15, b = a * 0.42; return html`<path transform=${`rotate(45 ${x} ${y})`} d=${`M${x - b} ${y - a}h${2 * b}v${a - b}h${a - b}v${2 * b}h${b - a}v${a - b}h${-2 * b}v${b - a}h${b - a}v${-2 * b}h${a - b}Z`} />`;
}
export const ChiaveLinea = ({ k, larga }) => html`<svg class="chiave" width=${larga} height="12" viewBox=${`0 0 ${larga} 12`} aria-hidden="true"><path class="tratto" d=${`M0 6H${larga}`} stroke-dasharray=${tratto(k)} /><${Segno} k=${k} x=${larga / 2} y=${6} area=${larga > 20 ? 64 : 50} /></svg>`;
export const giorniFino = (q) => Array.from({ length: q }, (_, i) => sposta(oggi(), i - q + 1));
/** `margini` [a sinistra, a destra] dentro l'area del disegno; `sigla`: misura dei numeri. */
export function Linee({ righe, giorni, accese, puntato, punta, tacche, margini, segno, sigla, nome }) {
  const d = useRef(), pieno = useRef(), [mis, setMis] = useState([0, 0]); useScopre(pieno);
  useEffect(() => { const o = new ResizeObserver(([e]) => setMis([e.contentRect.width, e.contentRect.height])); o.observe(d.current); return () => o.disconnect(); }, []);
  const [W, A] = mis, x0 = sigla === 12 ? 12 : 13, H = A - 19, passo = (W - x0 - margini[0] - margini[1]) / giorni.length, x = (i) => x0 + margini[0] + (i + 0.5) * passo, y = (v) => ((5.3 - v) / 4.6) * H, date = giorni.length === 7 ? 6 : 4;
  const vicino = (e) => { const i = Math.floor((e.clientX - d.current.getBoundingClientRect().left - x0 - margini[0]) / passo); punta(giorni[Math.max(0, Math.min(giorni.length - 1, i))]); };
  return html`<div class="grafico-linee" ref=${d} onPointerMove=${vicino} onPointerLeave=${() => punta(null)}>${W > 0 && A > 30 && html`<svg ref=${pieno} width=${W} height=${A} role="img" aria-label=${`${s(nome)}. ${accese.map((k) => `${s(SCALE.find((q) => q[0] === k)[1])}: ${giorni.filter((g) => righe.get(g)?.[k] != null).map((g) => `${dataCorta(g)} ${f("%lld su 5", righe.get(g)[k])}`).join(", ") || s("nessuna risposta")}`).join(". ")}`}>
    ${tacche.map((v) => html`<line key=${"r" + v} class="tacca" x1=${x0} x2=${W} y1=${Math.round(y(v)) + 0.5} y2=${Math.round(y(v)) + 0.5} /><text key=${"n" + v} x=${x0 - 4.5} y=${y(v) + sigla * 0.36} text-anchor="end" font-size=${sigla}>${v}</text>`)}
    ${Array.from({ length: date + 1 }, (_, k) => Math.floor((k * (giorni.length - 1)) / date)).map((i) => html`<text key=${"d" + i} x=${x(i) + 4} y=${H + 15} font-size=${sigla}>${dataCorta(giorni[i])}</text>`)}
    ${puntato && html`<line class="puntato" x1=${x(giorni.indexOf(puntato))} x2=${x(giorni.indexOf(puntato))} y1="0" y2=${H} />`}
    ${SCALE.map(([k]) => k).filter((k) => accese.includes(k)).map((k) => { const scarto = (SCALE.findIndex((q) => q[0] === k) - 2) * 0.05, punti = giorni.map((g, i) => [i, righe.get(g)?.[k] ?? null]), tratti = [[]]; for (const [i, v] of punti) { if (v === null) tratti.push([]); else tratti.at(-1).push(`${x(i).toFixed(1)},${y(v + scarto).toFixed(1)}`); }
      return html`<g key=${k} class=${"linea-" + k}>${tratti.filter((t) => t.length > 1).map((t, i) => html`<polyline key=${i} points=${t.join(" ")} stroke-dasharray=${tratto(k)} />`)}${punti.filter(([, v]) => v !== null).map(([i, v]) => html`<${Segno} key=${"s" + i} k=${k} x=${x(i)} y=${y(v + scarto)} area=${segno} />`)}</g>`; })}</svg>`}</div>`;
}
/** «Venerdì 4 dicembre: Umore 4 · Stress 2 · Ore di sonno 7 h» */
export function letturaGiorno(g, righe, accese, notte) {
  const dette = SCALE.filter(([k]) => accese.includes(k) && righe.get(g)?.[k] != null).map(([k, t]) => `${s(t)} ${righe.get(g)[k]}`); if (notte != null) dette.push(`${s("Ore di sonno")} ${minuti(notte)}`);
  return `${dataLunga(g)}: ${dette.length ? dette.join(" · ") : s("nessuna risposta")}`;
}
export const gira = (l, k) => (l.includes(k) ? l.filter((x) => x !== k) : [...l, k]);

// ── Ciò che era scritto nel piano e fra le persone: si legge, si copia e si elimina. La tua IA non ci arriva.
const CAMPI = [["early_signals", "Segnali precoci che riconosci"], ["what_helps", "Che cosa ti aiuta"], ["what_to_avoid", "Che cosa preferisci evitare"], ["first_steps", "Primi passi concreti"], ["evening_routine", "Routine serale"]];
const pieni = (m) => CAMPI.filter(([k]) => (m?.plan?.[k] ?? "").trim());
export const giaScritto = () => { const m = get("mind.plan.get"); return !!m && ((m.contacts ?? []).length > 0 || pieni(m).length > 0); };
/** Un campo solo: gli altri si leggono dall'archivio subito prima, uno alla volta, perché `mind.plan.save` li riscrive tutti. Se non si leggono non si scrive.
 *  `seVuoto`: solo se intanto non ci si è scritto altro. Risponde con ciò che c'era nel campo, o null se non si è scritto. */
let turnoPiano = Promise.resolve();
const scriviCampo = (k, testo, seVuoto) => (turnoPiano = turnoPiano.then(async () => {
  const l = await calcola("mind.plan.get"); if (!l.ok) { mostraErrore(l.error); return null; }
  const piano = Object.fromEntries(CAMPI.map(([q]) => [q, l.data?.plan?.[q] ?? ""]));
  if (seVuoto && piano[k].trim()) { aggiorna(); mostraErrore({ code: "changed", message: s("Intanto qui è stato scritto altro: resta quello.") }); return null; }
  return (await scrivi("mind.plan.save", { ...piano, [k]: testo })) && piano[k];
}));
export function GiaScritto({ solo }) {
  const [su, set] = useState(!!solo), m = get("mind.plan.get"), piano = pieni(m), persone = m?.contacts ?? [];
  const togliCampo = async (k, nome) => { await chiudi(); const era = await scriviCampo(k, ""); if (era !== null) offri(nome, () => scriviCampo(k, era, true)); };
  const togliPersona = async (c) => { await chiudi(); if (await scrivi("mind.contacts.delete", { id: c.id })) offri(c.name, () => scrivi("mind.contacts.save", Object.fromEntries(["name", "role", "phone", "note", "sort"].filter((k) => c[k] != null).map((k) => [k, c[k]])))); };
  const copia = async (testo) => { try { await navigator.clipboard.writeText(testo); annuncia(s("Copiato")); } catch { /* il computer non lo permette: niente da dire di falso */ } };
  const riga = (k, testo, che, persona, via) => html`<li key=${k}><p class="testo">${testo}</p>${che && html`<small class="testo">${che}</small>`}<span class="fila"><${Collega} testo="Copia" detto=${persona ? testo : che} fai=${() => copia(persona ? [testo, che].filter(Boolean).join("\n") : testo)} /><${Collega} testo="Elimina" detto=${persona ? testo : che} fai=${via} /></span></li>`;
  return html`<div class="gia-scritto"><${Capo} titolo="Ciò che avevi già scritto">${!solo && html`<${Collega} testo=${su ? "Chiudi" : "Apri"} detto=${s("Ciò che avevi già scritto")} fai=${() => set(!su)} />`}<//>
    <p class="sub">${s("«Il tuo piano» e «Persone a cui rivolgerti» non si compilano più. Quello che c’era resta qui, e la tua IA non lo legge.")}</p>
    ${su && html`${piano.length > 0 && html`<h3>${s("Il tuo piano")}</h3><ul>${piano.map(([k, t]) => riga(k, m.plan[k], s(t), false, () => togliCampo(k, s(t))))}</ul>`}${persone.length > 0 && html`<h3>${s("Persone a cui rivolgerti")}</h3><ul>${persone.map((c) => riga(c.id, c.name, [c.role, c.phone, c.note].filter(Boolean).join(" · "), true, () => togliPersona(c)))}</ul>`}`}</div>`;
}
