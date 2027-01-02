// I pasti di un giorno (MacDiaryDayView in mac/App/MacNutrition.swift): una riga per pasto, le voci si aprono sotto e allora l'elenco scorre dentro il riquadro.
// Con la voce rapida (MacQuickEntrySheet), la modifica in blocco e la proposta di scalare dalla credenza (NutPantryOffer).
import { html, useEffect, useLayoutEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, erroreDi, calcola, scrivi, aggiorna } from "../nucleo.js";
import { nav } from "../nav.js";
import { s, f, nucleo } from "../lingua.js";
import { oggi, scritto, numero, fuori } from "../formati.js";
import { Riquadro, Tasto, Icona, Spunta, MenuTasto, MenuPunto, Apribile, Campo, Modulo, Menu, Vuoto, useBozza } from "../componenti.js";
import { elimina } from "../annulla.js";
import { anima, scorri } from "../movimento.js";
import { kc, num, MACRO, mostra, PASTI, PASTI_MENU, quantita } from "./nutrizione-comune.js";
import { SceltaAlimenti, Lascia } from "./nutrizione-scelta.js";

const STATI = { skipped: "saltato", shared: "condiviso", discarded: "buttato", leftover: "avanzato" };
const chiave = (v) => String(v.id ?? "r" + v.quick_id);
const cambia = (v, args) => scrivi("nutrition.diary.update", { id: v.id, ...args });
const mangiato = (v) => cambia(v, { planned: false });
/** Toglie una voce del diario, normale o rapida, con «Annulla». */
const togliVoce = (v) => elimina(v.quick ? "nutrition.diary.quick_delete" : "nutrition.diary.delete", { id: (v.quick ? v.quick_id : v.id) ?? 0 }, s(v.name));

/** chiesto: { pasto, cibo } da un'altra pagina, `preso()` lo azzera. intero: i quattro pasti aperti su tutta la riga, con la funzione che chiude. */
export function RiquadroPasti({ giorno, c, chiesto, preso, intero, dentro, prova }) {
  const [tutti, setTutti] = useState(prova === "tutti"), [aggiunge, setAggiunge] = useState(null), [aperti, setAperti] = useState([]), [ultimo, setUltimo] = useState(null), [rapida, setRapida] = useState(null), [sceglie, setSceglie] = useState(false), [scelte, setScelte] = useState([]), [conferma, setConferma] = useState(false);
  const g = get("nutrition.diary.day", { date: giorno }), pasti = g?.meals ?? [], voci = pasti.flatMap((m) => m.items), largo = c.dentro > 560, scorre = useRef();
  const inAttesa = (get("pantry.pending", { date: giorno })?.items ?? []).length > 0, scorrono = !intero && pasti.some((m) => m.items.length > 0 && (sceglie || aperti.includes(m.meal)));
  useEffect(() => { setScelte([]); }, [giorno]);
  const mostraPasto = (n) => { setAperti((l) => [...new Set([...l, n])]); setUltimo(n); }, gira = (n) => { if (aperti.includes(n)) { setAperti(aperti.filter((x) => x !== n)); setUltimo(null); } else mostraPasto(n); };
  // Un pasto già previsto si apre per confermarlo; `cibo` chiede comunque di aggiungere un alimento.
  useEffect(() => { if (!chiesto || !g) return; preso(); if (!chiesto.cibo && pasti.find((m) => m.meal === chiesto.pasto)?.items.some((v) => v.planned === 1)) mostraPasto(chiesto.pasto); else setAggiunge(chiesto.pasto); }, [chiesto, !!g]);
  // Richiuso a tutta riga, la bacheca rimette il riquadro al suo posto e il fuoco si perde: torna sul comando che lo aveva aperto.
  const comandi = useRef(), eraAperto = useRef(false);
  useEffect(() => { if (tutti) { eraAperto.current = true; return; } if (!eraAperto.current) return; eraAperto.current = false; const t = setTimeout(() => { if (document.activeElement === document.body) comandi.current?.querySelector(":scope > button:last-of-type")?.focus({ preventScroll: true }); }, 60); return () => clearTimeout(t); }, [tutti]);
  // L'ultimo pasto aperto: l'elenco ci arriva da solo.
  useLayoutEffect(() => { const e = scorre.current, r = ultimo && e?.querySelector(`[data-pasto="${ultimo}"]`); if (!r) return; const da = e.scrollTop, a = Math.min(r.offsetTop, e.scrollHeight - e.clientHeight); if (a <= da && r.offsetTop >= da || Math.abs(a - da) < 1) return; scorri(e, a); }, [ultimo, scorrono]);
  // Ctrl+L, come dice l'elenco delle scorciatoie: vale anche quando «Voce rapida» sta nel menu.
  useEffect(() => { if (!dentro && !intero) return; const k = (e) => { if ((e.ctrlKey || e.metaKey) && !e.altKey && !e.shiftKey && e.key.toLowerCase() === "l" && !e.defaultPrevented && !document.querySelector("dialog[open]")) { e.preventDefault(); setRapida({ id: "nuova" }); } }; addEventListener("keydown", k); return () => removeEventListener("keydown", k); }, [dentro, !!intero]);

  const inizia = (si) => { setSceglie(si); setScelte([]); }, menu = [{ testo: "Voce rapida", fai: () => setRapida({ id: "nuova" }) }, { testo: "Seleziona", fai: () => inizia(true) }];
  const coda = html`<div class="coda-pasti" ref=${comandi}>${sceglie ? html`<${Tasto} tipo="collega" onClick=${() => inizia(false)}>Fine selezione<//>` : largo ? html`<span class="due-comandi">${menu.map((x) => html`<${Tasto} tipo="collega" onClick=${x.fai}>${x.testo}<//>`)}</span>` : html`<${MenuTasto} classe="tasto tondo" destra icona="dots" etichetta="Altri comandi dei pasti" voci=${menu} />`}
    ${intero ? html`<${Tasto} tipo="collega" onClick=${intero}>Chiudi<//>` : html`<${Tasto} tipo="tondo" etichetta="Apri tutti i pasti" onClick=${() => setTutti(true)}><${Icona} nome="espandi" lato=${19} /><//>`}</div>`;
  const kcal = mostra(g?.goal, "kcal"), riga = (m, i) => html`<${Pasto} key=${m.meal} m=${m} primo=${i === 0} riempie=${!intero && !scorrono} aperto=${m.items.length > 0 && (!!intero || sceglie || aperti.includes(m.meal))} intero=${!!intero} largo=${largo} kcal=${kcal} eOggi=${giorno === oggi()} sceglie=${sceglie} scelte=${scelte} segna=${(k, si) => setScelte(si ? [...scelte, k] : scelte.filter((x) => x !== k))} gira=${() => gira(m.meal)} aggiungi=${() => setAggiunge(m.meal)} modifica=${(v) => setRapida(v)} />`;
  const contenuto = html`<${Riquadro} icona="pot" titolo="Pasti" area="nutrition" coda=${coda}>${g === null ? html`<${Vuoto} azione=${["Riprova", aggiorna]}>Non riesco a leggere i pasti.<//>` : g && html`<div class=${"pasti-giorno" + (scorrono ? " scorrono" : intero ? " interi" : "")}>
    ${sceglie && html`<${Blocco} voci=${voci} scelte=${scelte} scegli=${setScelte} largo=${largo} conferma=${conferma} chiedi=${setConferma} />`}
    <div class="elenco-pasti" ref=${scorre}>${PASTI.map((n) => pasti.find((m) => m.meal === n)).filter(Boolean).map(riga)}</div>
    ${intero ? html`<${Scala} giorno=${giorno} nuda />` : inAttesa && html`<p class="scala-link"><${Tasto} tipo="collega" onClick=${() => setTutti(true)}>Scala dalla credenza…<//></p>`}</div>`}<//>`;
  const verso = aggiunge && s(aggiunge);
  return html`<${Apribile} aperto=${aggiunge} titolo="Aggiungi un alimento" dentro chiudi=${() => setAggiunge(null)} pannello=${() => html`<div class="aggiungi-alimento"><header><h2>${f("Aggiungi a %@", verso)}</h2><${Lascia} /></header>
      <${SceltaAlimenti} verso=${verso} giorno=${giorno} aggiungi=${async (l) => { if (!(await scrivi("nutrition.diary.add", { date: giorno, meal: aggiunge, items: l.map((x) => ({ food_id: x.id, grams: x.grammi })) }))) return false; mostraPasto(aggiunge); setAggiunge(null); return true; }} /></div>`}>
    <${Apribile} aperto=${rapida} titolo="Voce rapida" dentro minimo=${440} chiudi=${() => setRapida(null)} pannello=${(v) => html`<${VoceRapida} giorno=${giorno} voce=${v?.quick ? v : null} chiudi=${() => setRapida(null)} />`}>
      ${intero ? contenuto : html`<${Apribile} aperto=${tutti} titolo="Pasti" nudo chiudi=${() => setTutti(false)} pannello=${() => html`<${TuttiInteri} giorno=${giorno} chiudi=${() => setTutti(false)} />`}>${contenuto}<//>`}<//><//>`;
}
/** I quattro pasti interi, con quantità, calorie e macro. */
function TuttiInteri({ giorno, chiudi }) {
  const d = useRef(), [w, setW] = useState(900);
  useLayoutEffect(() => { setW(d.current.clientWidth); }, []);
  return html`<div ref=${d}><${RiquadroPasti} giorno=${giorno} intero=${chiudi} c=${{ span: "full", dentro: w - 40, larga: w }} /></div>`;
}

/** Modifica in blocco: gli stessi comandi della riga, applicati a più voci. */
function Blocco({ voci, scelte, scegli, largo, conferma, chiedi }) {
  const mie = voci.filter((v) => scelte.includes(chiave(v))), normali = mie.filter((v) => !v.quick), previste = normali.filter((v) => v.planned === 1);
  // Al primo errore ci si ferma: le voci non fatte restano scelte, per riprovare.
  const tuttePer = async (lista, fai) => { scegli([]); for (const [i, v] of lista.entries()) if ((await fai(v)) === null) return scegli(lista.slice(i).map(chiave)); };
  return html`<div class="blocco-pasti"><p><b role="status">${!scelte.length ? s("Seleziona le voci") : scelte.length === 1 ? s("1 selezionata") : f("%lld selezionate", scelte.length)}</b><span class="spazio" /><${Tasto} tipo="collega" onClick=${() => scegli(voci.map(chiave))}>Tutte<//><${Tasto} tipo="collega" disabled=${!scelte.length} onClick=${() => scegli([])}>Nessuna<//></p>
    ${conferma && mie.length ? html`<p class="chiede-togli" role="alertdialog"><b>${mie.length === 1 ? s("Togliere la voce dai pasti?") : f("Togliere %lld voci dai pasti?", mie.length)}</b><span class="spazio" /><${Tasto} tipo="collega" autofocus onClick=${() => chiedi(false)}>Annulla<//><${Tasto} tipo="collega" pericolo onClick=${() => { chiedi(false); tuttePer(mie, (v) => scrivi(v.quick ? "nutrition.diary.quick_delete" : "nutrition.diary.delete", { id: (v.quick ? v.quick_id : v.id) ?? 0 })); }}>Togli<//></p>`
      : html`<p>${normali.length ? html`<${MenuTasto} classe="tasto collega" testo="Sposta in…" voci=${PASTI.map((x) => ({ testo: x, fai: () => tuttePer(normali, (v) => cambia(v, { meal: x })) }))} />` : html`<${Tasto} tipo="collega" disabled>Sposta in…<//>`}
        <${Tasto} tipo="collega" etichetta="Segna come mangiate" disabled=${!previste.length} onClick=${() => tuttePer(previste, mangiato)}>${largo ? "Segna come mangiate" : "Mangiate"}<//><${Tasto} tipo="collega" pericolo etichetta="Togli dai pasti" disabled=${!mie.length} onClick=${() => chiedi(true)}>${largo ? "Togli dai pasti" : "Togli"}<//></p>`}</div>`;
}

function Pasto({ m, primo, riempie, aperto, intero, largo, kcal, eOggi, sceglie, scelte, segna, gira, aggiungi, modifica }) {
  const nome = s(m.meal), voci = m.items, fatte = m.eaten_kcal ?? 0, previste = m.planned_kcal ?? 0, daFare = voci.filter((v) => v.planned === 1 && !v.quick), aggiungiA = f("Aggiungi a %@", nome);
  const tutto = !kcal ? "" : fatte > 0 && previste > 0 ? f("%@ kcal, %@ pianificate", kc(fatte), kc(previste)) : fatte > 0 || previste === 0 ? `${kc(fatte)} kcal` : f("%@ kcal pianificate", kc(previste));
  const colonna = [...(fatte > 0 || previste === 0 ? [`${kc(fatte)} kcal`] : []), ...(previste > 0 ? [f("%@ pianificate", kc(previste))] : [])];
  const nomi = voci.slice(0, 6).map((v) => s(v.name)).join(", "), dettaglio = largo ? voci.slice(0, 6).map((v) => s(v.name) + (v.quick ? "" : ` ${num(v.grams)} g`)).join(", ") : nomi;
  const testa = voci.length === 0 ? html`<div class="testa-pasto"><span><b>${nome}</b><small>${s(eOggi ? "Da registrare" : "Niente registrato.")}</small></span><${Tasto} tipo="collega" aria-label=${aggiungiA} onClick=${aggiungi}>Aggiungi<//></div>`
    : html`<div class="testa-pasto"><button type="button" aria-expanded=${aperto} aria-label=${[nome, nomi, tutto].filter(Boolean).join(", ")} title=${s(aperto ? "Chiude le voci" : "Mostra le voci")} onClick=${gira}><b>${nome}<${Icona} nome=${aperto ? "su" : "giu"} lato=${18} /></b><small class=${riempie ? "due-righe" : ""}>${dettaglio}</small></button>
      <div class=${"lato-pasto" + (largo ? " largo" : "")}>${(!kcal ? [] : largo ? [tutto] : colonna).map((x) => html`<span aria-hidden="true" onClick=${gira}>${x}</span>`)}${daFare.length > 0 && !sceglie && html`<${Tasto} tipo="collega" aria-label=${f("Mangiato, %@", nome)} onClick=${async () => { for (const v of daFare) if ((await mangiato(v)) === null) return; }}>Mangiato<//>`}</div>
      <${Tasto} tipo="tondo" aria-label=${aggiungiA} title=${aggiungiA} onClick=${aggiungi}><${Icona} nome="plus" lato=${20} /><//></div>`;
  // Una voce aggiunta entra con la dissolvenza degli elenchi; aprendo un pasto le sue voci ci sono e basta.
  const viste = useRef(null), gia = viste.current; useEffect(() => { viste.current = new Set(voci.map(chiave)); });
  const macro = () => { const l = voci.filter((v) => v.status === "eaten"); return MACRO.map(([t, k]) => `${s(t)} ${num(l.reduce((q, v) => q + (v[k] ?? 0), 0))} g`).join(" · "); };
  return html`<div class="pasto" data-pasto=${m.meal}>${!primo && html`<hr />`}${testa}${aperto && html`<div class=${"voci-pasto" + (largo ? " larghe" : "")}>${voci.map((v) => html`<${Voce} key=${chiave(v)} v=${v} nuova=${gia !== null && !gia.has(chiave(v))} largo=${largo} kcal=${kcal} sceglie=${sceglie} su=${scelte.includes(chiave(v))} segna=${(si) => segna(chiave(v), si)} modifica=${() => modifica({ ...v, id: "q" + v.quick_id })} />`)}
    ${intero && html`<small class="scuro forte">${macro()}</small>`}${kcal && m.target_kcal !== null && m.target_kcal !== undefined && html`<small>${f("Riferimento del pasto: %@ kcal", kc(m.target_kcal))}</small>`}</div>`}</div>`;
}

function Voce({ v, nuova, largo, kcal, sceglie, su, segna, modifica }) {
  const [menu, setMenu] = useState(null), d = useRef(), nome = s(v.name), prevista = v.planned === 1, stato = !prevista && STATI[v.status];
  useLayoutEffect(() => { if (nuova) anima(d.current, [{ opacity: 0 }, { opacity: 1 }], "content"); }, []);
  const parole = html`<div class="parole-cibo"><span class=${prevista ? "prevista" : ""} title=${nome}>${nome}</span>${prevista ? html`<p><small>${s("pianificato")}</small>${!v.quick && html`<${Tasto} tipo="collega" aria-label=${f("Mangiato, %@", nome)} onClick=${() => mangiato(v)}>Mangiato<//>`}</p>` : stato && html`<small>${s(stato)}</small>`}</div>`;
  const quanto = v.quick ? html`<${Tasto} tipo="tondo" aria-label=${f("Modifica, %@", nome)} title=${s("Modifica la voce rapida")} onClick=${modifica}><${Icona} nome="edit" lato=${16} /><//>` : html`<${Grammi} grammi=${v.grams ?? 0} nome=${f("Grammi, %@", nome)} salva=${(g) => cambia(v, { grams: g })} /><small>g</small>`;
  const energia = kcal && html`<small class="kcal-voce">${num(v.kcal)} kcal</small>`;
  const apri = (e) => { e.preventDefault(); setMenu({ x: e.clientX, y: e.clientY }); };
  return html`<div class="voce-pasto" ref=${d} onContextMenu=${apri}>${sceglie && html`<${Spunta} muta titolo=${f("Seleziona, %@", nome)} acceso=${su} cambia=${segna} />`}
    ${largo ? html`${parole}${quanto}${energia}` : html`<div class="colonna-voce">${parole}<div>${quanto}<span class="spazio" />${energia}</div></div>`}
    <${Tasto} tipo="tondo" pericolo aria-label=${f("Togli, %@", nome)} title=${s("Togli dai pasti")} onClick=${() => togliVoce(v)}><${Icona} nome="meno-tondo" lato=${18} /><//>
    ${menu && html`<${MenuPunto} punto=${menu} chiudi=${() => setMenu(null)} voci=${[...(v.quick ? [] : [{ titolo: "Sposta in…" }, ...PASTI.map((x) => ({ testo: x, fai: () => cambia(v, { meal: x }) })), null]), { testo: "Togli dai pasti", pericolo: true, fai: () => togliVoce(v) }]} />`}</div>`;
}

/** Campo dei grammi di una voce: salva con Invio e quando si va altrove (A-09). */
export function Grammi({ grammi, nome, salva, larga = 64 }) {
  const [testo, setTesto] = useState(null), stato = useRef({}).current, va = useRef(null); Object.assign(stato, { testo, grammi, salva });
  const lascia = () => { setTesto(null); stato.testo = null; };
  // Il testo va via solo quando è salvato, e se intanto non se n'è scritto un altro. `va`: ciò che si sta salvando, che non si rimanda.
  const fatto = async () => {
    const { testo: t, grammi: era, salva: fai } = stato; if (t === null || va.current?.t === t) return; const v = numero(t, era, 2); if (v > 10000) return; if (!(v > 0) || v === (va.current?.v ?? era)) return lascia();
    const mio = (va.current = { t, v }), r = await fai(v); if (va.current === mio) va.current = null; if (r && stato.testo === t) lascia();
  };
  useEffect(() => () => fatto(), []);
  return html`<input type="text" inputmode="decimal" class="destra" style=${{ width: larga + "px" }} aria-label=${nome} aria-invalid=${testo === null ? null : fuori(testo, 10000)} value=${testo ?? scritto(grammi, 2)} onInput=${(e) => { stato.testo = e.currentTarget.value; setTesto(stato.testo); }} onFocus=${(e) => e.currentTarget.select()} onKeyDown=${(e) => { if (e.key === "Enter") { e.preventDefault(); fatto(); } }} onBlur=${fatto} />`;
}

/** Voce rapida, solo calorie e macro: `nutrition.diary.quick_save` (con `id` modifica), `quick_delete` la toglie. */
export function VoceRapida({ giorno, voce, chiudi }) {
  const [x, setX] = useState({ meal: "Pranzo", label: "", time: "", kcal: "0", protein: "0", carbs: "0", fat: "0" }), [letta, setLetta] = useState(!voce), [errore, setErrore] = useState(null), alcol = useRef(0), letti = useRef({}), va = useRef(false);   // `letti`: un numero non toccato torna com'era, con tutte le sue cifre
  // Finché la voce non è letta non si salva: i macro andrebbero a zero.
  const prendi = () => { setErrore(null); calcola("nutrition.diary.quick_get", { id: voce.quick_id }).then(({ ok, data: q, error }) => { if (!ok || !q) return setErrore(error?.message ?? "Non riesco a leggere i dati"); setX({ meal: q.meal || "Pranzo", label: q.label ?? "", time: q.time ?? "", ...Object.fromEntries(["kcal", "protein", "carbs", "fat"].map((k) => [k, scritto(q[k] ?? 0, 2)])) }); alcol.current = q.alcohol ?? 0; letti.current = q; setLetta(true); }); };
  useEffect(() => { if (voce) prendi(); }, []);
  useBozza(x, letta);
  const v = Object.fromEntries(["kcal", "protein", "carbs", "fat"].map((k) => [k, numero(x[k], letti.current[k], 2) ?? 0])), tetto = (k) => (k === "kcal" ? 10000 : 1000), pronta = letta && Object.keys(v).every((k) => !fuori(x[k], tetto(k))) && (v.kcal > 0 || v.protein + v.carbs + v.fat > 0);
  // Senza le kcal le calcola il nucleo: gli serve anche l'alcol che la voce ha già, e che qui non si vede. Un secondo clic mentre si salva farebbe due voci.
  const salva = async () => { if (!pronta || va.current) return; va.current = true; const a = { date: giorno, meal: x.meal, protein: v.protein, carbs: v.carbs, fat: v.fat }; if (v.kcal > 0) a.kcal = v.kcal; else if (alcol.current > 0) a.alcohol = alcol.current; if (voce || x.label) a.label = x.label; if (voce || x.time) a.time = x.time; if (voce) a.id = voce.quick_id; if (await scrivi("nutrition.diary.quick_save", a)) chiudi(); else va.current = false; };
  const testo = (nome, k, cifra) => html`<${Campo} titolo=${nome}><input type="text" inputmode=${cifra ? "decimal" : null} aria-invalid=${cifra ? fuori(x[k], tetto(k)) : null} value=${x[k]} onFocus=${cifra ? (e) => e.currentTarget.select() : null} onInput=${(e) => setX({ ...x, [k]: e.currentTarget.value })} /><//>`;
  if (errore) return html`<div class="voce-rapida"><h2 class="grande">${s("Modifica la voce rapida")}</h2><div class="esito-lettura" role="alert"><${Icona} nome="alert" lato=${20} /><div><p>${nucleo(errore)}</p><${Tasto} onClick=${prendi}>Riprova<//></div></div><footer class="comandi senza-margine"><span class="spazio" /><${Tasto} onClick=${chiudi}>Annulla<//></footer></div>`;
  return html`<div class="voce-rapida" onKeyDown=${(e) => { if (e.key === "Enter" && e.target.tagName === "INPUT") { e.preventDefault(); salva(); } }}><h2 class="grande">${s(voce ? "Modifica la voce rapida" : "Voce rapida")}</h2><small>${s("Per quando non hai un alimento da cercare: scrivi le calorie, oppure solo i macro e le calorie le calcola il nucleo.")}</small>
    <${Modulo}><${Campo} titolo="Pasto"><${Menu} valore=${x.meal} voci=${PASTI_MENU} cambia=${(m) => setX({ ...x, meal: m })} /><//>${testo("Nome (facoltativo)", "label")}${testo("Orario (HH:MM, facoltativo)", "time")}${testo("kcal", "kcal", true)}${testo("Proteine (g)", "protein", true)}${testo("Carboidrati (g)", "carbs", true)}${testo("Grassi (g)", "fat", true)}<//>
    <footer class="comandi senza-margine">${voce && html`<${Tasto} pericolo onClick=${async () => { chiudi(); await elimina("nutrition.diary.quick_delete", { id: voce.quick_id }, x.label || s("Voce rapida")); }}>Elimina<//>`}<span class="spazio" /><${Tasto} onClick=${chiudi}>Annulla<//><${Tasto} tipo="primario" disabled=${!pronta} onClick=${salva}>Salva<//></footer></div>`;
}

/** «Hai registrato riso a cena: scalarlo dalla credenza?» Mai in silenzio: si scala solo con un clic, e si può scartare. */
export function Scala({ giorno, nuda }) {
  const l = get("pantry.pending", { date: giorno })?.items ?? [];
  if (!l.length) return null;
  const fai = (skip) => scrivi("pantry.apply_pending", { date: giorno, skip, preview: false }), minuscolo = (x) => s(x).toLowerCase();
  return html`<section class=${nuda ? "scala nuda" : "scala scheda"}>${nuda && html`<hr />`}<h2>${s("Scalare dalla credenza?")}</h2><small>${s("Hai registrato questi alimenti e li hai anche in casa.")}</small><ul>${l.map((v) => { const m = v.moves?.[0] ?? {}; return html`<li key=${v.key}><b>${s(v.name)} · ${minuscolo(v.meal)}</b><small>${f("%@ da %@ (%@): resterebbero %@", quantita(Math.abs(m.delta ?? 0), m.unit), s(m.name), minuscolo(m.place), quantita(m.after ?? 0, m.unit))}</small>${v.status === "short" && html`<small>${s("In casa ne avevi meno: la credenza va a zero.")}</small>`}</li>`; })}</ul>
    <p class="fila"><${Tasto} tipo="primario" onClick=${() => fai(false)}>Scala<//><${Tasto} onClick=${() => fai(true)}>Non scalare<//></p></section>`;
}
