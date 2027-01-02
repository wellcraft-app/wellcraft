// I pannelli che si aprono dentro la seduta (apple/App/TrainingASession.swift, TrainingAFinish.swift, TrainingReplace.swift, TrainingCGym.swift, SessionLegend.swift):
// info, obiettivi, dischi, superserie, progressione, impostazioni, palestra, scelta degli esercizi, sostituzione, come si legge.
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, prova, scrivi, impostazione, mostraErrore } from "../nucleo.js";
import { s, f, elenco, motivo, specie } from "../lingua.js";
import { dataMedia, dataCorta, numero, fuori, scritto } from "../formati.js";
import { Icona, Tasto, Testo, Spunta, Foglio, Comandi, MenuTasto, MenuPunto, useBozza } from "../componenti.js";
import { elimina } from "../annulla.js";
import { Figura } from "../figura.js";
import { impostazioniAllenamento, cambiaAllenamento } from "./timer.js";
import { attrezzo, nomeEsercizio } from "./pesistica-comune.js";
import { Chiede } from "./impostazioni-parti.js";
import { FiltriEsercizi, filtroVuoto, argomentiFiltro } from "./schede-strumenti.js";
import { num, obiettivo, quantita, classeRir, nomeRir } from "./seduta-dati.js";

/** Una pagina con il titolo al centro e il comando a destra (TASheetPage), alta quanto dice `alto`. */
export const Pagina = ({ titolo, fine = "Fine", su, alto, piede, children }) => html`<div class="pagina-seduta" style=${{ height: alto + "px" }}><header><span /><h3>${s(titolo)}</h3><button type="button" onClick=${su}>${s(fine)}</button></header>
  <div class="scorre" tabindex="-1"><div>${children}</div></div>${piede}</div>`;
export const Cartella = ({ children, classe = "" }) => html`<div class=${"cartella-seduta " + classe}>${children}</div>`;
export const Miniatura = ({ e, piccola }) => html`<span class=${"miniatura-seduta" + (piccola ? " piccola" : "")} aria-hidden="true"><${Figura} nome=${e.name} muscolo=${e.muscle} secondari=${Array.isArray(e.secondary) ? e.secondary.join(", ") : e.secondary} largo=${piccola ? 56 : 68} alto=${piccola ? 48 : 58} /></span>`;
const fatti = (e, muscolo = true) => (muscolo ? `${specie(e.muscle ?? "")} · ` : "") + attrezzo(e.equipment) + (e.unilateral ? s(" · un lato") : "");

export function Info({ id, chiudi }) {
  const e = get("training.exercises.get", { id }); if (!e) return html`<div style=${{ height: "320px" }} />`;
  return html`<${Pagina} titolo=${e.name || "Esercizio"} su=${chiudi} alto=${320}><${Cartella}><p class="medio">${fatti(e)}</p>${e.secondary && html`<small>${f("Anche: %@", elenco(e.secondary))}</small>`}<p class="testo istruzioni">${s(e.instructions || "Nessuna istruzione scritta per questo esercizio.")}</p><//><//>`;
}
export const Obiettivi = ({ e, chiudi }) => html`<${Pagina} titolo=${f("Obiettivi · %@", e.nome)} su=${chiudi} alto=${400}><${Cartella} classe="obiettivi-seduta"><p class="medio">${e.mira}</p>
  ${e.serie.map((x) => { const o = !x.calda && obiettivo(x, e); return html`<p key=${x.id}><span>${x.calda ? s("Riscaldamento") : f("Serie %@", x.nome)}</span><span class="sub">${x.calda ? quantita(x) : `${o.riga} · RIR ${o.rir}`}</span></p>`; })}<//>
  <small class="nota-seduta">${s("RIR: ripetizioni che ti restano in riserva alla fine della serie. Il peso proposto viene dalla scheda o dall’ultima seduta.")}</small><//>`;
export function Dischi({ e, chiudi }) {
  const base = impostazioniAllenamento().bar_kg, [tot, setTot] = useState(() => scritto((e.serie.find((x) => !x.fatta && !x.calda) ?? e.lavoro[0])?.kg)), [asta, setAsta] = useState(scritto(base));
  const t = numero(tot) ?? 0, b = numero(asta) ?? base, propri = String(impostazione("training.plates", "")).split(",").map(Number).filter((x) => x > 0);
  const r = t > 0 ? get("training.plates", { total: t, bar: b, ...(propri.length ? { available: propri } : {}) }) : null, campo = (nome, v, set) => html`<label class="campo-seduta"><small>${s(nome)}</small><span><input type="text" inputmode="decimal" value=${v} onInput=${(x) => set(x.currentTarget.value)} onFocus=${(x) => x.currentTarget.select()} /></span></label>`;
  return html`<${Pagina} titolo="Dischi" su=${chiudi} alto=${340}><small class="nota-seduta prima-nota">${s("Quali dischi mettere da ogni lato del bilanciere per arrivare al carico totale.")}</small><div class="due-campi">${campo("Carico totale (kg)", tot, setTot)}${campo("Bilanciere (kg)", asta, setAsta)}</div>
    <${Cartella} classe="per-lato"><small>${s("Per lato")}</small>${t <= 0 ? html`<b>${s("Scrivi il carico")}</b>` : t <= b ? html`<b>${s("Solo il bilanciere")}</b>` : html`<b class="grande cifre">${(r?.per_side ?? []).map(num).join(" + ")} kg</b>`}${r?.remainder > 0 && html`<small>${f("Restano %@ kg che i dischi non coprono.", num(r.remainder))}</small>`}<//><//>`;
}
export function Superserie({ w, e, lista, chiudi }) {
  const con = (x) => (x.insieme ? lista.filter((y) => y.insieme === x.insieme) : [x]), miei = con(e).map((x) => x.id), altri = lista.filter((x) => !miei.includes(x.id));
  const unisci = async (o) => { if (await scrivi("training.workout.superset", { workout_id: w.id, exercise_ids: [...miei, ...con(o).map((x) => x.id)] })) chiudi(); };
  return html`<${Pagina} titolo="Superserie" fine="Annulla" su=${chiudi} alto=${360}><small class="nota-seduta prima-nota">${f("Scegli con quale esercizio alternare «%@». I due finiscono uno accanto all’altro.", e.nome)}</small>
    ${altri.length ? html`<${Cartella} classe="righe-seduta">${altri.map((o) => html`<button type="button" key=${o.id} onClick=${() => unisci(o)}><span><b>${o.nome}</b>${o.insieme && html`<small>${f("Superserie %@", o.insieme)}</small>`}</span></button>`)}<//>` : html`<small class="nota-seduta">${s("Sono già tutti nella stessa superserie.")}</small>`}<//>`;
}

// ── Progressione del carico
const Commuta = ({ titolo, nota, acceso, cambia }) => html`<label class="commuta-seduta"><span><b>${s(titolo)}</b>${nota && html`<small>${s(nota)}</small>`}</span><input type="checkbox" role="switch" checked=${!!acceso} onChange=${(e) => cambia(e.currentTarget.checked)} /></label>`;
export function Progressione({ id, chiudi }) {
  const p = get("training.progression.get", { exercise_id: id }), riempie = get("training.state.get", { key: "progression.fill" })?.value ?? true, larga = !!get("training.state.get", { key: "progression.widen" })?.value, [cambia, setCambia] = useState(false);
  if (!p) return html`<div style=${{ height: "600px" }} />`;
  const u = p.last_change, a = p.reps_min, b = p.reps_max, rip = a == null || b == null ? "" : a === b ? `${b}` : `${a}–${b}`, metti = (key, value) => scrivi("training.state.set", { key, value });
  const verso = u?.to_kg == null ? "invariato" : u.from_kg == null ? "valore iniziale" : u.to_kg > u.from_kg ? "in aumento" : u.to_kg < u.from_kg ? "in calo" : "invariato", cambi = (p.changes ?? []).slice(0, 12);
  return html`<div class="pagina-seduta progressione-seduta" style=${{ height: "600px" }}><header><button type="button" class="tondo-seduta" aria-label=${s("Indietro")} onClick=${chiudi}><${Icona} nome="left" lato=${21} /></button><h3>${s("Progressione")}</h3><span /></header><div class="scorre"><div>
    <${Cartella} classe="attuale"><small class="tinta">${f("%@ · prossima seduta", s(p.name ?? ""))}</small><b class="numerone">${p.in_program ? f("%@ kg × %@ rip.", num(p.load_kg), rip) : s("Non è nella scheda")}</b>${p.in_program && html`<p class="sub">${f("RIR %lld · %@", p.rir ?? 2, s(verso))}</p>`}
      ${p.calibrated_at && html`<small class="calibrata">${f("Calibrazione conclusa il %@", dataMedia(p.calibrated_at))}</small>`}${p.in_program && html`<button type="button" class="secondario" onClick=${() => setCambia(true)}>${s("Modifica i valori iniziali")}</button>`}<//>
    <h4>${s("Registro dei cambi")}</h4>${cambi.length ? html`<${Cartella} classe="righe-seduta">${cambi.map((c) => { const da = c.from_kg, x = c.to_kg ?? 0; return html`<div key=${c.id ?? c.at}><i class="segno-cambio" aria-hidden="true">${da == null ? "•" : x > da ? "↑" : x < da ? "↓" : "="}</i><span><b>${da == null ? f("%@ kg, valore iniziale", num(x)) : x === da ? f("%@ kg, invariato", num(x)) : `${num(da)} → ${num(x)} kg`}</b><small>${motivo(c.reason)}</small></span><small>${dataCorta(c.at)}</small></div>`; })}<//>`
      : html`<${Cartella}><small>${s("Nessun cambio ancora: il registro si riempie a ogni seduta terminata.")}</small><//>`}
    <${Cartella} classe="righe-seduta"><${Commuta} titolo="Compila durante la seduta" nota="Propone i valori nelle serie da fare" acceso=${riempie} cambia=${(v) => metti("progression.fill", v)} /><${Commuta} titolo="Allarga l’intervallo di rip." nota="Per esempio da 8–10 a 6–12" acceso=${larga} cambia=${(v) => metti("progression.widen", v)} /><//></div></div>
    ${cambia && html`<${Foglio} titolo="Valore iniziale" chiudi=${() => setCambia(false)}><${ValoreIniziale} id=${id} p=${p} chiudi=${() => setCambia(false)} /><//>`}</div>`;
}
function ValoreIniziale({ id, p, chiudi }) {
  const [t, set] = useState(scritto(p.load_kg)), v = numero(t, p.load_kg); useBozza(t);
  const salva = async () => { if (v > 0 && v <= 1000 && await scrivi("training.load_changes.set", { exercise_id: id, to_kg: v, reason: s("Valore iniziale modificato a mano") })) chiudi(); };
  return html`<div class="modulo"><label class="campo-seduta"><small>${f("%@: carico di partenza (kg)", s(p.name ?? ""))}</small><span><input type="text" inputmode="decimal" aria-invalid=${fuori(t, 1000)} value=${t} onInput=${(e) => set(e.currentTarget.value)} onKeyDown=${(e) => e.key === "Enter" && salva()} /></span></label><small>${s("Il nuovo carico vale dalla prossima seduta e resta nel registro dei cambi.")}</small>
    <${Comandi}><${Tasto} onClick=${chiudi}>Annulla<//><${Tasto} tipo="primario" disabled=${!(v > 0 && v <= 1000)} onClick=${salva}>Salva<//><//></div>`;
}

// ── Impostazioni e palestra
export function ImpostazioniSeduta({ chiudi }) {
  const v = impostazioniAllenamento(), fra = (x, a, b) => Math.min(b, Math.max(a, x));
  const passo = (nome, vale, nota, k, di, a, b) => html`<div class="passo-seduta"><span><b>${s(nome)}</b><small>${s(nota)}</small></span><button type="button" aria-label=${f("Meno, %@", s(nome))} onClick=${() => cambiaAllenamento((v) => ({ [k]: fra(v[k] - di, a, b) }))}>−</button><b>${vale}</b><button type="button" aria-label=${f("Più, %@", s(nome))} onClick=${() => cambiaAllenamento((v) => ({ [k]: fra(v[k] + di, a, b) }))}>+</button></div>`;
  return html`<${Pagina} titolo="Impostazioni allenamento" su=${chiudi} alto=${480}><${Cartella} classe="righe-seduta"><${Commuta} titolo="Recupero automatico" nota="Parte quando spunti una serie. Spento, lo avvii tu" acceso=${v.auto_rest} cambia=${(x) => cambiaAllenamento({ auto_rest: x })} />
      <${Commuta} titolo="Suono e vibrazione" nota="A fine recupero e a ogni fase del timer" acceso=${v.sound} cambia=${(x) => cambiaAllenamento({ sound: x })} /><${Commuta} titolo="Nascondi il riscaldamento fatto" nota="Le serie di riscaldamento spuntate escono dalla tabella" acceso=${v.hide_warm_done} cambia=${(x) => cambiaAllenamento({ hide_warm_done: x })} /><//>
    <${Cartella} classe="passi-seduta">${passo("Recupero predefinito", `${v.rest_default} s`, "Per gli esercizi senza recupero nella scheda", "rest_default", 15, 15, 600)}${passo("RIR predefinito", v.rir_default, "Scritto se spunti una serie senza RIR", "rir_default", 1, 0, 5)}${passo("Bilanciere", `${num(v.bar_kg)} kg`, "Per il calcolo dei dischi", "bar_kg", 2.5, 5, 30)}<//><//>`;
}
/** Il nucleo sostituisce per esercizio, non per posto: se compare più volte cambiano tutte le copie, e prima lo si dice. Testi comuni con Android. */
export const ChiedeCambio = ({ nome, fai, chiudi }) => html`<${Chiede} titolo=${f("Sostituire tutte le copie di «%@»?", nome)} testo="Questo esercizio è più volte nella seduta: cambiano tutte le copie, nelle serie ancora da fare." fatto="Continua" pericolo=${false} fai=${fai} chiudi=${chiudi} />`;
export function PalestraSeduta({ w, chiudi }) {
  const [doppio, setDoppio] = useState(null), sostituisci = (e) => scrivi("training.workout.replace_exercise", { workout_id: w.id, from_exercise_id: e.exercise_id, to_exercise_id: e.alternative.exercise_id });
  const mie = get("training.gyms.list") ?? [], attrezzi = get("training.gym.list") ?? [], ora = mie.find((g) => g.active), manca = (ora?.id != null && get("training.gyms.check", { gym_id: ora.id, workout_id: w.id })) || [], [cambia, setCambia] = useState(null);
  return html`<${Pagina} titolo="Palestra" su=${chiudi} alto=${480}><${Cartella} classe="righe-seduta">${mie.map((g) => html`<div key=${g.id ?? "unica"} class="riga-palestra"><button type="button" aria-pressed=${!!g.active} onClick=${() => !g.active && g.id != null && scrivi("training.gyms.activate", { id: g.id })}><span><b>${s(g.name)}</b><small>${g.active ? s("In uso") : (g.equipment ?? []).length === 1 ? s("1 tipo di attrezzi") : f("%lld tipi di attrezzi", (g.equipment ?? []).length)}</small></span>${g.active && html`<${Icona} nome="check" lato=${18} />`}</button>
      ${g.id != null && html`<${MenuTasto} icona="dots" etichetta=${f("Azioni per %@", s(g.name))} classe="tasto-icona" destra voci=${[{ testo: "Modifica", fai: () => setCambia(g) }, !g.active && { testo: "Elimina", pericolo: true, fai: () => elimina("training.gyms.delete", { id: g.id }, s(g.name)) }]} />`}</div>`)}<//>
    <button type="button" class="fantasma-seduta" onClick=${() => setCambia({})}><${Icona} nome="plus" lato=${21} />${s("Aggiungi una palestra")}</button>
    ${manca.length > 0 && html`<h4>${manca.length === 1 ? s("Un esercizio qui non si può fare") : f("%lld esercizi qui non si possono fare", manca.length)}</h4><${Cartella} classe="righe-seduta">${manca.map((e) => { const a = e.alternative?.exercise_id; return a == null ? html`<div key=${e.exercise_id}><span><b>${s(e.name)}</b><small>${s("Nessuna alternativa con questi attrezzi")}</small></span></div>`
      : html`<button type="button" key=${e.exercise_id} onClick=${() => (w.exercises.filter((y) => y.exercise_id === e.exercise_id).length > 1 ? setDoppio(e) : sostituisci(e))}><span><b>${s(e.name)}</b><small>${f("Sostituisci con %@", s(e.alternative.name))}</small></span><small>${s("Sostituisci")}</small></button>`; })}<//>`}
    ${attrezzi.length ? html`<h4>${s("Attrezzi di questa palestra")}</h4><${Cartella} classe="righe-seduta sei">${attrezzi.map((g) => html`<${Commuta} key=${g.name} titolo=${attrezzo(g.name)} acceso=${!!g.available} cambia=${(si) => scrivi("training.gym.set", { name: g.name, available: si })} />`)}<//>` : html`<small class="nota-seduta">${s("Nessun attrezzo nel profilo.")}</small>`}
    ${doppio && html`<${ChiedeCambio} nome=${s(doppio.name)} fai=${() => sostituisci(doppio)} chiudi=${() => setDoppio(null)} />`}
    ${cambia && html`<${Foglio} titolo=${cambia.id == null ? "Nuova palestra" : "Palestra"} chiudi=${() => setCambia(null)}><${ModuloPalestra} g=${cambia} tutti=${attrezzi.map((x) => x.name)} chiudi=${() => setCambia(null)} /><//>`}<//>`;
}
function ModuloPalestra({ g, tutti, chiudi }) {
  const [nome, setNome] = useState(g.name ?? ""), [su, setSu] = useState(() => new Set(g.id == null ? tutti : g.equipment ?? [])), [errore, setErrore] = useState(null); useBozza([nome, [...su].sort()]);
  const salva = async () => { const r = await prova("training.gyms.save", { ...(g.id != null ? { id: g.id } : {}), name: nome, equipment: tutti.filter((x) => su.has(x)) }); if (r.ok) chiudi(); else setErrore(r.error.message); };
  const gira = (x, si) => setSu((v) => { const c = new Set(v); if (si) c.add(x); else c.delete(x); return c; });
  return html`<div class="modulo"><${Testo} valore=${nome} cambia=${setNome} segno="Per esempio «Casa»" aria-label=${s("Nome della palestra")} />${errore && html`<small class="errore" role="alert">${errore}</small>`}<h3>${s("Attrezzi")}</h3><div class="spunte-guida">${tutti.map((x) => html`<${Spunta} key=${x} titolo=${attrezzo(x)} acceso=${su.has(x)} cambia=${(si) => gira(x, si)} />`)}</div>
    <${Comandi}><${Tasto} onClick=${chiudi}>Annulla<//><${Tasto} tipo="primario" disabled=${!nome.trim()} onClick=${salva}>Salva<//><//></div>`;
}

// ── Catalogo e sostituzione
const ALTA = 44;
/** Il catalogo con la ricerca (TAExercisePicker): oltre mille righe, si disegnano solo quelle in vista. `simile`: prima i più vicini a quell'esercizio. */
export function SceltaEsercizi({ titolo, piu, escludi, simile, fine, alto, annulla, prendi }) {
  const [q, setQ] = useState(""), [filtro, setFiltro] = useState(filtroVuoto), [scelti, setScelti] = useState([]), [da, setDa] = useState(0), d = useRef();
  const l = get("training.exercises.list", { ...argomentiFiltro(filtro), q, ...(simile ? { like: simile } : {}) }), ultimo = useRef([]); if (l) ultimo.current = l;
  const lista = ultimo.current.filter((e) => !escludi.has(e.id)); if (!simile) lista.sort((a, b) => nomeEsercizio(a).localeCompare(nomeEsercizio(b)));
  const tocca = (id) => (piu ? setScelti((v) => (v.includes(id) ? v.filter((x) => x !== id) : [...v, id])) : prendi([id]));
  const guarda = () => { const e = d.current; if (e) setDa(Math.max(0, Math.floor((e.closest(".scorre").scrollTop - e.offsetTop) / ALTA) - 6)); };
  useEffect(() => { const e = d.current?.closest(".scorre"); if (!e) return; e.addEventListener("scroll", guarda, { passive: true }); return () => e.removeEventListener("scroll", guarda); }, [lista.length > 0]);
  useEffect(() => { const e = d.current?.closest(".scorre"); if (e) e.scrollTop = 0; setDa(0); }, [q, filtro]);
  // Con le frecce si passa da una riga all'altra, anche fuori da quelle disegnate.
  const tasti = (e) => { const g = { ArrowDown: 1, ArrowUp: -1 }[e.key], i = +(document.activeElement?.dataset.i ?? NaN); if (!g || Number.isNaN(i)) return; e.preventDefault(); d.current.querySelector(`[data-i="${i + g}"]`)?.focus(); };
  return html`<${Pagina} titolo=${titolo} fine=${piu ? "Aggiungi" : fine ?? "Annulla"} su=${() => (piu ? prendi(scelti) : annulla())} alto=${alto}><label class="campo-seduta cerca-seduta"><span><input type="text" value=${q} placeholder=${s("Cerca un esercizio")} aria-label=${s("Cerca un esercizio")} onInput=${(e) => setQ(e.currentTarget.value)} /></span></label><${FiltriEsercizi} filtro=${filtro} cambia=${setFiltro} />
    ${l && !lista.length ? html`<small class="nota-seduta">${q ? f("Nessun esercizio trovato per «%@».", q) : s("Nessun altro esercizio con questi filtri.")}</small>` : html`<${Cartella} classe="catalogo-seduta"><div ref=${d} style=${{ height: lista.length * ALTA + "px" }} onKeyDown=${tasti}>${lista.slice(da, da + Math.ceil(alto / ALTA) + 12).map((e, k) => { const i = da + k, su = scelti.includes(e.id); return html`<button type="button" key=${e.id} data-i=${i} aria-pressed=${piu ? su : null} style=${{ transform: `translateY(${i * ALTA}px)` }} onClick=${() => tocca(e.id)}>
      <${Figura} nome=${e.name} muscolo=${e.muscle} secondari=${e.secondary} largo=${40} /><span><b>${nomeEsercizio(e)}</b><small>${fatti(e)}</small></span>${su && html`<${Icona} nome="check" lato=${20} />`}</button>`; })}</div><//>`}<//>`;
}
const GRUPPI = [["equivalente", "Quasi uguali", "Stesso movimento"], ["limitrofo", "Simili", "Movimento diverso, lavoro vicino"], ["complementare", "Mirati", "Isolano il muscolo: sono più leggeri"]], ATTREZZI = ["Macchina", "Cavi", "Manubri", "Bilanciere", "Corpo libero"];
/** Tre gruppi di proposte: l'ordine e i livelli li decide il nucleo, nessun punteggio mostrato. */
export function Sostituisci({ w, e, escludi, chiudi }) {
  const [gear, setGear] = useState(""), [muscolo, setMuscolo] = useState(""), [scelta, setScelta] = useState(null), [aperti, setAperti] = useState([]), [cerca, setCerca] = useState(false), muscoli = (get("training.exercises.facets")?.muscles ?? []).map((m) => m.name).filter((m) => m !== e.muscolo);
  const r = get("training.substitute.suggest", { from_exercise_id: e.id, workout_id: w.id, limit: 12, ...(gear ? { equipment_allow: [gear] } : {}), ...(muscolo ? { target_muscle: muscolo } : {}) }), lista = r?.suggestions ?? [], da = r?.from ?? e.json;
  const fai = async (cmd, a) => { const x = await prova(cmd, a); if (x.ok) return chiudi(); if (x.error.code === "stale") setScelta(null); mostraErrore(x.error); };   // se non riesce il pannello resta aperto: la seduta non è cambiata
  const meno = async (id) => { await scrivi("training.substitute.feedback", { from_exercise_id: e.id, to_exercise_id: id, accepted: false }); if (scelta?.x.exercise_id === id) setScelta(null); };
  if (cerca) return html`<${SceltaEsercizi} titolo=${f("Sostituisci %@", e.nome)} escludi=${escludi} simile=${e.id} fine="Indietro" alto=${600} annulla=${() => setCerca(false)} prendi=${([to]) => fai("training.workout.replace_exercise", { workout_id: w.id, from_exercise_id: e.id, to_exercise_id: to })} />`;
  const muta = (x) => { const altri = x.secondary ?? [], persi = (da.secondary ?? []).filter?.((m) => m !== x.muscle && !altri.includes(m)).map((m) => specie(m).toLowerCase()) ?? []; return [x.muscle !== da.muscle && f("Soprattutto %@", specie(x.muscle).toLowerCase()), persi.length > 0 && f("Meno lavoro per %@", persi.join(", "))].filter(Boolean).join(" · "); };
  const filtro = (fn) => (v) => { fn(v); setScelta(null); }, attrezzoSu = filtro(setGear), riga = (x) => { const su = scelta?.x.exercise_id === x.exercise_id, c = muta(x); return html`<button type="button" key=${x.exercise_id} aria-pressed=${su} onClick=${() => setScelta(su ? null : { x, segno: r.fingerprint })} onContextMenu=${(ev) => { ev.preventDefault(); setMenu({ x: ev.clientX, y: ev.clientY, id: x.exercise_id }); }}>
    <${Miniatura} e=${x} piccola /><span><b>${s(x.name)}</b><small>${fatti(x, false)}</small>${c && html`<small>${c}</small>`}</span><i class=${"scelto-seduta" + (su ? " su" : "")} aria-hidden="true">${su && html`<${Icona} nome="check" lato=${14} />`}</i></button>`; };
  const [menu, setMenu] = useState(null), a = scelta?.x.adaptation, resta = e.lavoro.filter((x) => !x.fatta).length;
  return html`<${Pagina} titolo="Sostituisci" fine="Annulla" su=${chiudi} alto=${600} piede=${scelta && html`<footer><div><b>${s(scelta.x.name)}</b><small>${f("%lld serie da fare · %@ rip. · %@", resta, a?.reps_min === a?.reps_max ? `${a?.reps_min ?? 0}` : `${a.reps_min}–${a.reps_max}`, a?.load_kg != null ? `${num(a.load_kg)} kg` : s("carico da scegliere"))}</small>${e.lavoro.some((x) => x.fatta) && html`<small>${f("Le serie già fatte restano a %@.", e.nome)}</small>`}
      <button type="button" class="grosso-seduta" onClick=${() => fai("training.substitute.apply", { workout_id: w.id, from_exercise_id: e.id, to_exercise_id: scelta.x.exercise_id, fingerprint: scelta.segno, target_muscle: muscolo })}>${s("Sostituisci")}</button></div></footer>`}>
    <div class="al-posto"><${Miniatura} e=${{ ...e.json, ...da }} piccola /><p><small>${s("Al posto di")}</small><b class="grande">${e.nome}</b></p></div>
    <div class="filtri-esercizi filtri-sostituisci"><button type="button" class="pastiglia" title=${s("Ricerca libera in tutto il catalogo")} onClick=${() => setCerca(true)}><${Icona} nome="search" lato=${16} />${s("Cerca")}</button>
      <label class=${"pastiglia" + (muscolo ? " su" : "")}><select aria-label=${f("Muscolo: %@", specie(muscolo || e.muscolo))} value=${muscolo} onChange=${(ev) => filtro(setMuscolo)(ev.currentTarget.value)}><option value="" selected=${!muscolo}>${specie(e.muscolo)}</option>${muscoli.map((m) => html`<option key=${m} value=${m} selected=${m === muscolo}>${specie(m)}</option>`)}</select><${Icona} nome="target" lato=${16} /><span aria-hidden="true">${specie(muscolo || e.muscolo)}</span></label>
      ${ATTREZZI.map((g) => html`<button type="button" key=${g} class=${"pastiglia" + (gear === g ? " su" : "")} aria-pressed=${gear === g} onClick=${() => attrezzoSu(gear === g ? "" : g)}>${attrezzo(g)}</button>`)}</div>
    ${r && !lista.length && html`<small class="nota-seduta">${s("Nessuna proposta con questi filtri. Cambia attrezzo o cerca nel catalogo.")}</small>`}
    ${GRUPPI.map(([k, t, sotto]) => { const l = lista.filter((x) => x.level === k), tutti = aperti.includes(k); return l.length > 0 && html`<section key=${k}><h4>${s(t)}</h4><small>${s(sotto)}</small><${Cartella} classe="righe-seduta proposte">${l.slice(0, tutti ? l.length : 3).map(riga)}${!tutti && l.length > 3 && html`<button type="button" class="mostra-altri" onClick=${() => setAperti([...aperti, k])}>${f("Mostra altri %lld", l.length - 3)}</button>`}<//></section>`; })}
    ${menu && html`<${MenuPunto} punto=${menu} chiudi=${() => setMenu(null)} voci=${[{ testo: "Proponi meno spesso", fai: () => meno(menu.id) }]} />`}<//>`;
}

/** Il numero colorato, la «R», la fiamma (SessionLegend). */
export const Legenda = () => { const riga = (segno, t) => html`<p>${segno}<span>${s(t)}</span></p>`, p = (r) => html`<i class=${classeRir(r)} aria-hidden="true">${nomeRir(r)}</i>`; return html`<div class="legenda-seduta"><p>${s("Il numero colorato è la riserva (RIR): quante ripetizioni avresti ancora potuto fare. Prima della spunta è quella prevista, dopo è quella fatta.")}</p>
  ${riga(p(0), "0 e 1: al limite o quasi")}${riga(p(2), "2 e 3: impegnativo ma controllato")}${riga(p(4), "4 e 5: lontano dal limite")}${riga(p(6), "6 o più: serie leggera")}${riga(p(null), "Riserva non indicata")}
  ${riga(html`<i class="segno-r" aria-hidden="true">${s("R")}</i>`, "Serie di riscaldamento: non conta nel volume.")}${riga(html`<i class="segno-fiamma" aria-hidden="true"><${Icona} nome="fiamma" lato=${19} /></i>`, "La fiamma cambia il tipo della serie: da lavoro a riscaldamento, e viceversa.")}</div>`; };
