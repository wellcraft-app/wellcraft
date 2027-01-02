// Obiettivi e fabbisogno (MacGoalsView in mac/App/MacNutrition.swift, MacNeedsCards in MacPlan.swift). I valori li calcola il nucleo, qui si mostrano.
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, erroreDi, scrivi, aggiorna } from "../nucleo.js";
import { ritorno } from "../nav.js";
import { s, f, locale, nucleo } from "../lingua.js";
import { oggi, dataAnno } from "../formati.js";
import { Scheda, Tasto, Menu } from "../componenti.js";
import { Pagina } from "../bacheca.js";
import { Colonne } from "../colonne.js";
import { num } from "./nutrizione-comune.js";
import { Cifra, cifra, vale, conInvio, Firma } from "./nutrizione-pagine.js";

const VOCI = [["Energia", "kcal", "kcal"], ["Proteine", "protein", "g"], ["Carboidrati", "carbs", "g"], ["Grassi", "fat", "g"]];
const ATTIVITA = [1.2, 2].map((x) => new Intl.NumberFormat(locale, { minimumFractionDigits: 1 }).format(x)).join(" – ");
const vuote = () => Object.fromEntries(VOCI.map(([, k]) => [k, cifra(0)]));

export function Obiettivi() {
  const ob = get("nutrition.goals.get", { date: oggi() }), rotta = erroreDi("nutrition.goals.get", { date: oggi() }), letta = ob !== undefined && !rotta, [x, setX] = useState(vuote), [pronta, setPronta] = useState(false), [detto, setDetto] = useState(null), base = useRef({});
  // Finché gli obiettivi non sono letti non si salva: proteine, carboidrati e grassi andrebbero a zero. «Nessun obiettivo» è una lettura riuscita.
  useEffect(() => { if (letta) setPronta(true); }, [letta]);
  // Obiettivi cambiati altrove con la pagina aperta: i campi non toccati seguono, quelli toccati restano come li ha scritti la persona.
  useEffect(() => { if (!ob) return; const prima = base.current; base.current = ob; setX((v) => Object.fromEntries(VOCI.map(([, k]) => [k, vale(v[k]) === (prima[k] ?? 0) ? cifra(ob[k] ?? 0) : v[k]]))); }, [VOCI.map(([, k]) => ob?.[k]).join()]);
  const v = Object.fromEntries(Object.entries(x).map(([k, c]) => [k, vale(c)])), kcalMale = v.kcal < 500 || v.kcal > 10000, puo = letta && pronta && v.kcal !== null && !kcalMale && Object.values(v).every((y) => y !== null && y >= 0);
  const salva = async () => { if (puo) setDetto((await scrivi("nutrition.goals.set", { date_from: oggi(), ...v, ...(typeof ob?.visible === "string" ? { visible: ob.visible } : {}) })) ? s("Salvato") : null); };
  return html`<${Pagina} area="nutrition" titolo="Obiettivi" indietro=${ritorno("nutGoals")} larga=${9999}><div class="pagina-obiettivi"><${Colonne} minimo=${380}>
    <${Scheda} titolo="Obiettivi giornalieri" icona="target" area="nutrition"><div class="griglia-campi" onKeyDown=${conInvio(salva)}>${VOCI.map(([t, k, u]) => html`<span key=${"n" + k}>${s(t)}</span><${Cifra} key=${k} nome=${t} largo=${90} male=${v[k] < 0 || (k === "kcal" && kcalMale)} c=${x[k]} cambia=${(c) => setX((l) => ({ ...l, [k]: c }))} /><small>${u}</small>`)}</div>
      <p class="fila"><${Tasto} tipo="primario" disabled=${!puo} onClick=${salva}>Salva da oggi<//>${detto && html`<small role="status">${detto}</small>`}</p>${rotta && html`<${Rotta} e=${rotta} />`}<small>${s("Vale da oggi in avanti; i giorni passati restano con gli obiettivi di allora.")}</small><//>
    <${Fabbisogno} usa=${(q) => setX((l) => ({ ...l, kcal: cifra(q) }))} />
    <${Adattivo} usa=${(q) => setX((l) => ({ ...l, kcal: cifra(q) }))} />
    <${Scheda} titolo="In vigore" icona="calendar" area="nutrition">${letta && html`<span>${ob ? f("Dal %@", dataAnno(ob.date_from)) : s("Nessun obiettivo impostato.")}</span>${ob && html`<span class="cifre">${num(ob.kcal)} kcal · ${s("P")} ${num(ob.protein)} g · ${s("C")} ${num(ob.carbs)} g · ${s("G")} ${num(ob.fat)} g</span><${Firma} da=${ob.written_by} />`}`}<//><//></div><//>`;
}
/** La lettura non è riuscita: lo si dice, e si riprova. */
const Rotta = ({ e }) => html`<p class="fila" role="alert"><small class="errore-campo">${nucleo(e.message)}</small><${Tasto} onClick=${aggiorna}>Riprova<//></p>`;
function Fabbisogno({ usa }) {
  const profilo = get("nutrition.profile.get"), rotta = erroreDi("nutrition.profile.get"), e = get("nutrition.energy", { date: oggi() }), [p, setP] = useState(null), [detto, setDetto] = useState(null), base = useRef(null);
  // Come per gli obiettivi: se il profilo cambia altrove i campi non toccati seguono. Nullo dopo la prima volta: non si è letto, resta ciò che c'è.
  useEffect(() => {
    if (rotta || profilo === undefined || (!profilo && base.current)) return; const q = profilo ?? {}, prima = base.current;
    const nuovo = base.current = { height_cm: cifra(q.height_cm ?? 0), birth_year: cifra(q.birth_year ?? 0, 0), sex: q.sex || "M", activity: cifra(q.activity ?? 1.4), weekly_change_kg: cifra(q.weekly_change_kg ?? 0) };
    setP((v) => (!v || !prima ? nuovo : Object.fromEntries(Object.keys(nuovo).map((k) => [k, (v[k].testo ?? v[k]) === (prima[k].testo ?? prima[k]) ? nuovo[k] : v[k]]))));
  }, [profilo, rotta]);
  if (!p) return html`<${Scheda} titolo="Fabbisogno" icona="funzione" area="nutrition">${rotta && html`<${Rotta} e=${rotta} />`}<//>`;
  // «−0,25» si può scrivere con il trattino o con il segno meno.
  const segno = (c) => vale({ ...c, testo: c.testo.replace("−", "-") }), v = { height_cm: vale(p.height_cm), activity: vale(p.activity), weekly_change_kg: segno(p.weekly_change_kg), birth_year: vale(p.birth_year) }, puo = !rotta && Object.values(v).every((y) => y !== null) && Number.isInteger(v.birth_year);
  const salva = async () => { if (!puo) return; const { birth_year, ...a } = v; setDetto((await scrivi("nutrition.profile.set", { ...a, sex: p.sex, ...(birth_year > 0 ? { birth_year } : {}) })) ? s("Profilo salvato") : null); };
  const riga = (t, k, u) => html`<span>${s(t)}</span><${Cifra} nome=${t} c=${p[k]} cambia=${(c) => setP((l) => ({ ...l, [k]: c }))} /><small>${u}</small>`;
  return html`<${Scheda} titolo="Fabbisogno" icona="funzione" area="nutrition"><div class="griglia-campi fitta" onKeyDown=${conInvio(salva)}>${riga("Altezza", "height_cm", "cm")}${riga("Anno di nascita", "birth_year", "")}<span>${s("Sesso")}</span><${Menu} aria-label=${s("Sesso")} valore=${p.sex} cambia=${(sex) => setP((l) => ({ ...l, sex }))} voci=${[["M", "Uomo"], ["F", "Donna"]]} /><small />${riga("Attività", "activity", ATTIVITA)}${riga("Variazione di peso", "weekly_change_kg", s("kg a settimana"))}</div>
    <p class="fila"><${Tasto} disabled=${!puo} onClick=${salva}>Salva il profilo<//>${detto && html`<small role="status">${detto}</small>`}</p>${rotta && html`<${Rotta} e=${rotta} />`}
    ${e === null ? html`<small>${s("Con altezza, anno di nascita e un peso registrato il nucleo calcola il fabbisogno.")}</small>` : e && html`<hr /><small class="scuro cifre">${f("Peso %@ kg · metabolismo basale %@ · fabbisogno %@ kcal", num(e.weight_kg), num(e.bmr), num(e.tdee))}</small><b class="cifre">${f("Con la variazione scelta: %@ kcal al giorno (%@)", num(e.target_kcal), num(e.delta_kcal))}</b><p><${Tasto} onClick=${() => usa(e.target_kcal ?? 0)}>${f("Usa %@ kcal come obiettivo", num(e.target_kcal))}<//></p>`}<//>`;
}
function Adattivo({ usa }) {
  const a = get("nutrition.energy.adaptive", { date: oggi() });
  return html`<${Scheda} titolo="Dispendio che si adatta" icona="andamento" area="nutrition">${a && (a.enough ? html`<b class="grande cifre">${f("%@ kcal al giorno", num(a.expenditure_kcal))}</b><small class="cifre">${f("Fra %@ e %@ · media assunta %@ kcal · peso %@ kg a settimana", num(a.low_kcal), num(a.high_kcal), num(a.average_kcal), num(a.weekly_change_kg, 2))}</small>${a.target_kcal != null && html`<p><${Tasto} onClick=${() => usa(a.target_kcal)}>${f("Usa %@ kcal come obiettivo", num(a.target_kcal))}<//></p>`}`
    : html`<small class="cifre">${f("Servono più giorni registrati e più pesate: finora %lld giorni e %lld pesate.", a.logged_days ?? 0, a.weighings ?? 0)}</small>`)}<//>`;
}
