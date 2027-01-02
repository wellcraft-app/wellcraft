// La programmazione di un'area di Allenamento (mac/App/MacPlans.swift): seguirne una con «Annulla», il nome con il menu per cambiarla, la prossima
// seduta, «Genera» e la domanda dopo una registrazione. L'editor è in attivita-editor.js, la settimana in attivita-settimana.js, la guida in attivita-guida.js.
//   PlanHead, PlanFoot, PlanGenera servono anche alla Pesistica.
import { html, useState } from "../terze/preact-htm.js";
import { get, leggi, prova, scrivi, calcola, aggiorna, notifica, ricordo, mostraErrore } from "../nucleo.js";
import { offri, chiudi as chiudiAnnulla } from "../annulla.js";
import { s, f, nucleo } from "../lingua.js";
import { oggi, durata } from "../formati.js";
import { Riquadro, Tasto, MenuTasto, Icona, Foglio } from "../componenti.js";
import { Figura, FiguraStretching } from "../figura.js";
import { PARTI } from "../nav.js";
import { aTurno } from "../serratura.js";
import { sportDi, lontano, FoglioElenco, Niente } from "./attivita-comune.js";
import { posizioni, nPosizioni } from "./attivita-stretching.js";
import { WeekWarning, WeekPlan } from "./attivita-settimana.js";

/** I nomi proposti da WellCraft si leggono nella lingua dell'app; quelli scritti dalla persona restano com'erano. */
export const nomePiano = (p) => nucleo(p?.name ?? "");
export const INTENTI = [["easy", "Facile"], ["long", "Lunga"], ["hard", "Intensa"]];
export const GIORNI = ["lunedì", "martedì", "mercoledì", "giovedì", "venerdì", "sabato", "domenica"];
/** «Corsa · 5 km · 30 min · facile», oppure «6 posizioni · 8 min». */
export function fatti(x) {
  if (x.sport) { const i = INTENTI.find(([k]) => k === x.intent); return [s(sportDi(x.sport).nome), x.target_m > 0 && lontano(x.target_m, x.sport), x.target_s > 0 && durata(x.target_s), i && s(i[1]).toLowerCase()].filter(Boolean).join(" · "); }
  const p = posizioni(x.items); return p.length ? nPosizioni(p) : "";
}
export const giorniDi = (x) => (x.weekdays ?? []).filter((d) => d >= 1 && d <= 7).map((d) => s(GIORNI[d - 1])).join(", ");

// ── Seguire, ricominciare, allungare
export async function segui(area, id, nome) { const r = await scrivi("plans.activate", { id, area, date: oggi() }); if (r) offriPiano(r.undo, nome); return !!r; }
/** Il piano di corsa finito riparte da capo, come copia: ciò che si è già corso resta com'è. */
async function ricomincia() { const r = await scrivi("plans.restart_run", { date: oggi() }); if (r) offriPiano(r.undo, nomePiano(r)); }
export async function offriPiano(undo, nome) { if (!undo) return; await chiudiAnnulla(); offri(nome, () => scrivi("plans.undo_activate", undo), f("Ora segui «%@».", nome)); }
/** Il programma nato dalla guida: «Ora segui …». */
export async function offriNato(r) { const p = await leggi("plans.get", { id: r.id }); offriPiano(r.undo, nomePiano(p)); }
/** Si riscrivono tutte le sedute con il loro id, perché quelle che mancano verrebbero tolte. */
const allunga = (piano, g) => aTurno("piani", async () => {
  const p = await leggi("plans.get", { id: piano.id });
  if (!g.field || g.to == null || !p?.sessions?.length) return;
  // La proposta parte da un valore: se intanto è cambiato, scriverla lo riporterebbe indietro.
  if (p.sessions.find((x) => x.id === g.session_id)?.[g.field] !== g.from) { mostraErrore({ code: "stale", message: s("Questa seduta è cambiata altrove: la proposta non vale più.") }); aggiorna(); return; }
  await scrivi("plans.save", { id: p.id, area: p.area, name: p.name, expected: p.revision, sessions: p.sessions.map((x) => ({ id: x.id, name: x.name, ...(x.id === g.session_id ? { [g.field]: g.to } : {}) })) });
});

// ── Dopo una registrazione. «Era «Il lungo»?»: il legame si scrive solo con un sì.
export const domandaPiano = { voce: null };
export async function dopoRegistrato(allenamento, area, seduta = null) {
  domandaPiano.voce = null;
  // L'attività è già salvata: un legame che non riesce non deve sembrare un salvataggio fallito.
  if (seduta != null && (await prova("plans.link", { workout_id: allenamento, session_id: seduta })).ok) return;
  const r = await calcola("plans.suggest", { workout_id: allenamento });
  if (r.ok && r.data?.session?.id != null) domandaPiano.voce = { area, allenamento, seduta: r.data.session.id, nome: nomePiano(r.data.session) };
  notifica();
}
export function DomandaPiano({ area, fatto = () => {} }) {
  const v = domandaPiano.voce; if (!v || v.area !== area) return null;
  const rispondi = async (si) => { if (si && !(await scrivi("plans.link", { workout_id: v.allenamento, session_id: v.seduta }))) return; domandaPiano.voce = null; notifica(); fatto(); };
  return html`<div class="chiede-piano" role="group"><p><b>${f("Era «%@»?", v.nome)}</b><small>${s("Se sì, la seduta risulta fatta.")}</small></p>
    <div class="fila"><${Tasto} tipo="primario" aria-label=${f("Sì, era «%@»", v.nome)} onClick=${() => rispondi(true)}>Sì<//><${Tasto} aria-label=${f("No, non era «%@»", v.nome)} onClick=${() => rispondi(false)}>No<//></div></div>`;
}

// ── Programmazione attiva
/** Il nome della programmazione che si segue e, se ce n'è più di una, il menu per cambiarla. `lista`: {id, name, active}. */
export function PlanHead({ area, lista, dettaglio }) {
  const nome = (p) => (area === "strength" ? s(p.name) : nomePiano(p)), ora = lista.find((p) => p.active), vai = (p) => segui(area, p.id, nome(p));
  return html`<div class="piano-testa"><div>${ora ? html`<b class="grande" title=${nome(ora)}>${nome(ora)}</b>` : html`<b>${s("Nessuna programmazione attiva")}</b>`}${dettaglio && html`<small>${dettaglio}</small>`}</div>
    ${lista.length > 1 ? html`<${MenuTasto} icona="down" etichetta="Cambia programmazione" classe="tasto normale freccia" destra voci=${lista.map((p) => ({ testo: nome(p), scelto: !!p.active, fai: () => !p.active && vai(p) }))} />` : !ora && lista[0] && html`<${Tasto} aria-label=${f("Segui «%@»", nome(lista[0]))} onClick=${() => vai(lista[0])}>Segui<//>`}</div>`;
}
/** I conflitti ancora aperti e la settimana, da riaprire quando si vuole. */
export function PlanFoot({ area }) {
  const [su, set] = useState(false);
  return html`<div class="piano-piede"><${WeekWarning} area=${area} /><${Tasto} tipo="collega" onClick=${() => set(true)}>La tua settimana<//>${su && html`<${Foglio} titolo="La tua settimana" chiudi=${() => set(false)} senzaTesta classe="stanza area-training"><${WeekPlan} fuoco=${area} chiudi=${() => set(false)} /><//>`}</div>`;
}
export function PlanAttiva({ area, piano, mostrata, c, modifica, base, scriviTu, scegli, tutte }) {
  const lista = get("plans.list", { area }) ?? [], sedute = piano?.sessions ?? [], quante = c.alto ? 5 : 2;
  // Se non ci stanno tutte, quelle intorno alla prossima.
  const da = Math.max(0, Math.min(Math.max(0, sedute.findIndex((x) => x.id === piano?.session?.id)), sedute.length - quante));
  return html`<${Riquadro} icona="doc" titolo="Programmazione attiva" area="training" azione=${piano && ["Modifica", "Modifica la programmazione", modifica]}><div class="piano-attivo">
    ${lista.length ? html`<${PlanHead} area=${area} lista=${lista} />` : html`<${Niente} azione=${["Scrivila tu", scriviTu]}>Nessuna programmazione. Generane una, o scrivila tu.<//>`}
    ${sedute.length > 0 && html`<${PlanSedute} sedute=${sedute.slice(da, da + quante)} piano=${piano} mostrata=${mostrata} scegli=${scegli} />
      <div class="legami">${sedute.length > quante && html`<${Tasto} tipo="collega" etichetta="Tutte le sedute" onClick=${tutte}>Vedi tutto<//>`}<${Tasto} tipo="collega" title=${s("Ne fa una copia da cambiare: questa resta com’è")} onClick=${base}>Usa come base<//></div>`}
    <${PlanFoot} area=${area} /></div><//>`;
}
export function PlanSedute({ sedute, piano, mostrata, scegli }) {
  const fatte = piano?.done_ids ?? [];
  return html`<ul class="sedute-piano">${sedute.map((x) => {
    const fatta = fatte.includes(x.id), prossima = x.id === piano?.session?.id, nome = nomePiano(x), che = [fatti(x), giorniDi(x)].filter(Boolean).join(" · ");
    return html`<li key=${x.id}><button type="button" class=${`${x.id === mostrata ? "su" : ""}${fatta ? " fatta" : ""}${prossima ? " la-prossima" : ""}`} title=${nome} aria-pressed=${x.id === mostrata} aria-label=${[f("Mostra %@", nome), fatta ? s("fatta") : s("da fare"), prossima && s("prossima"), che].filter(Boolean).join(", ")} onClick=${() => scegli(x.id)}>
      <${Icona} nome="tick" lato=${16} /><span><b>${nome}</b>${che && html`<small>${che}</small>`}</span>${prossima && html`<em>${s("prossima")}</em>`}</button></li>`; })}</ul>`;
}

// ── Prossima seduta
export const sedutaDi = (n, scelta) => n?.sessions?.find((x) => x.id === scelta) ?? n?.session ?? null;
/** `piano`: `plans.next`, nullo senza programmazione. `guasto`: non si è letto. Scegliendone un'altra cambia solo ciò che si fa adesso. */
export function PlanProssima({ area, piano: n, guasto, scelta, scegli, occupato, inizia, altre, genera }) {
  const [no, setNo] = useState(() => ricordo.leggi("desk.programmi.no") ?? ""), icona = PARTI.find((p) => p[0] === area)[2];
  if (n === undefined) return html`<${Riquadro} icona=${icona} titolo="Prossima seduta" area="training" />`;
  const x = sedutaDi(n, scelta), altra = !!x && x.id !== n?.session?.id;
  const azione = altra ? ["Torna alla prossima", "Torna alla prossima", () => scegli(null)] : n?.sessions?.length > 1 ? ["Scegli un’altra", "Scegli un’altra seduta", altre] : null;
  const principale = (testo, voce, fai, spento) => html`<${Tasto} tipo="primario" alto pieno disabled=${spento} aria-label=${voce} onClick=${fai}>${testo}<//>`;
  let dentro;
  if (guasto) dentro = html`<${Niente} azione=${["Riprova", aggiorna]}>Non sono riuscito a leggere la programmazione.<//>`;
  else if (!n) dentro = html`<p class="sub">${s("Con una programmazione qui trovi ogni volta la seduta da fare.")}</p>${area === "mobility" ? principale("Inizia una sequenza", s("Inizia una sequenza"), () => inizia(null)) : principale("Registra", s("Registra un’attività di cardio"), () => inizia(null))}`;
  else if (!x) dentro = html`<div class="tre"><b class="grande">${f("Hai finito «%@»", nomePiano(n.plan))}</b><small>${s("Puoi ricominciarlo da capo o farne uno nuovo.")}</small></div>${principale("Ricomincia il piano", null, ricomincia)}<${Tasto} alto pieno onClick=${genera}>Genera una nuova programmazione<//>`;
  else {
    const nome = nomePiano(x), p = posizioni(x.items), g = n.grow, k = g && `${n.plan?.id ?? 0}-${g.session_id ?? 0}-${g.to ?? ""}`, parola = s(area === "mobility" ? "Inizia" : "Registra");
    dentro = html`<div class="seduta-prossima">${p[0] && html`<${FiguraStretching} nome=${p[0].name} zona=${p[0].zone} largo=${64} />`}<div class="tre">${n.today && !altra && html`<small class="tinta forte">${s("Oggi")}</small>`}<b class="grande">${nome}</b><small>${fatti(x)}</small></div></div>
      ${x.note && html`<p>${nucleo(x.note)}</p>`}${p.length > 0 && html`<small class="quattro-righe">${p.map((q) => s(q.name)).join(", ")}</small>`}
      ${g && no !== k && !altra && html`<div class="allunga" role="group"><b>${nucleo(g.text)}</b><div class="fila"><${Tasto} tipo="primario" onClick=${() => allunga(n.plan, g)}>Sì, allunga<//><${Tasto} onClick=${() => { ricordo.scrivi("desk.programmi.no", k); setNo(k); }}>Lascia così<//></div></div>`}
      ${principale(parola, `${parola}, ${nome}`, () => inizia(x), occupato)}`;
  }
  return html`<${Riquadro} icona=${icona} titolo="Prossima seduta" area="training" azione=${azione}><div class="piano-prossima"><${DomandaPiano} area=${area} />${dentro}</div><//>`;
}
/** Le sedute fra cui scegliere quella da fare adesso. */
export const PlanScegli = ({ piano, mostrata, scegli, chiudi }) => html`<${FoglioElenco} titolo=${s("Quale fai adesso?")} chiudi=${chiudi}><small class="avverte">${s("Vale per questa volta: l’ordine della programmazione non cambia.")}</small><${PlanSedute} sedute=${piano?.sessions ?? []} piano=${piano} mostrata=${mostrata} scegli=${scegli} /><//>`;

// ── Genera
const GENERA = {
  strength: ["Obiettivo, giorni e attrezzi: rispondi a poche domande e la scheda è pronta, da cambiare come vuoi.", [["Squat", "Quadricipiti"], ["Panca piana", "Petto"], ["Lat machine", "Schiena"]]],
  mobility: ["Scegli le zone e il tempo che hai: le sequenze le prepara WellCraft.", ["Cane a testa in giù", "Fianco in affondo", "Farfalla"]],
  cardio: ["Scegli attività e volte: la settimana si adatta alla tua pesistica.", [["Tapis roulant", "Altro"], ["Cyclette", "Altro"], ["Vogatore", "Altro"]]],
};
// Sul Mac la riga unica parte da 620 punti: lì al testo ne restano sessanta. Qui parte da 840.
export function PlanGenera({ area, c, genera, scriviTu }) {
  const [testo, figure] = GENERA[area];
  return html`<${Riquadro} icona="plus" titolo="Nuova programmazione" area="training"><div class=${`genera${c.dentro > 840 ? " larga" : ""}${c.dentro > 480 ? " accanto" : ""}`}>
    <div><span class="figure-genera" aria-hidden="true">${figure.map((x) => (area === "mobility" ? html`<${FiguraStretching} nome=${x} largo=${72} />` : html`<${Figura} nome=${x[0]} muscolo=${x[1]} largo=${72} />`))}</span><p>${s(testo)}</p></div>
    <div class="legami"><${Tasto} tipo="primario" onClick=${genera}>Genera una nuova programmazione<//>${scriviTu && html`<${Tasto} tipo="collega" etichetta="Scrivi tu una programmazione" onClick=${scriviTu}>Scrivila tu<//>`}</div></div><//>`;
}
/** Senza una programmazione «Genera» sale al primo posto. Vale per chi non ha mai spostato niente. */
export const generaPrima = (ws, si) => (si ? [...ws.filter((w) => w.id === "genera"), ...ws.filter((w) => w.id !== "genera")] : ws);
