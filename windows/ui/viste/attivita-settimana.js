// La settimana unica di pesistica, cardio e mobilità (apple/App/WeekPlan.swift). La compone e la controlla il nucleo (`week.get`, `week.check`): qui si
// mostra, si sposta una seduta quando lo chiede la persona e si scrivono le frasi nella lingua dell'app. L'app non sposta mai niente da sola.
import { aTurno } from "../serratura.js";
import { html, useRef, useState } from "../terze/preact-htm.js";
import { get, leggi, calcola, prova, aggiorna, scrivi, mostraErrore } from "../nucleo.js";
import { offri } from "../annulla.js";
import { nav } from "../nav.js";
import { s, f, nucleo, italiano } from "../lingua.js";
import { oggi, durata } from "../formati.js";
import { Tasto, Icona, MenuTasto, Foglio, useLarga } from "../componenti.js";
import { anima } from "../movimento.js";
import { lontano } from "./attivita-comune.js";

const GIORNI = ["lunedì", "martedì", "mercoledì", "giovedì", "venerdì", "sabato", "domenica"];
export const giorno = (d) => (d >= 1 && d <= 7 ? s(GIORNI[d - 1]) : "");
export const giorni = (l) => l.map(giorno).join(", ");
export const areaTesto = (a) => s(a === "strength" ? "Pesistica" : a === "mobility" ? "Mobilità" : "Cardio");
const icona = (a) => (a === "strength" ? "train" : a === "mobility" ? "body" : "pulse");
/** Ogni seduta nel suo giorno; `day` 0 = senza giorno. */
export const voci = (w) => [...(w?.days ?? []).flatMap((d) => (d.items ?? []).map((x) => ({ ...x, day: d.day }))), ...(w?.unscheduled ?? []).map((x) => ({ ...x, day: 0 }))].map((x) => ({ ...x, index: x.index ?? 0, weekdays: x.weekdays ?? [], k: `${x.area}|${x.id ?? -1}|${x.index ?? 0}|${x.day}` }));
export const stessa = (x, j) => x.area === j.area && x.index === (j.index ?? 0) && (x.id ?? null) === (j.id ?? null);
/** Il nome di una seduta. Quelli dati dal nucleo si traducono; quelli scritti dalla persona restano com'è. */
export const nomeSeduta = (x) => { const m = !italiano && /^Mobilità (\d+)$/.exec(x ?? ""); return m ? f("Mobilità %lld", +m[1]) : s(x); };
/** «Corsa, 3 a settimana», come lo propone la guida. */
export const nomeProposto = (x) => { const m = !italiano && /^(.*), (\d+) a settimana$/.exec(x); return m ? f("%@, %lld a settimana", s(m[1]), +m[2]) : s(x); };
const dettaglio = (x) => (x.target_m != null ? lontano(x.target_m, x.sport ?? "run") : x.target_s != null ? durata(x.target_s) : areaTesto(x.area));
const primaDi = (d) => (d === 1 ? 7 : d - 1), dopo = (d) => (d % 7) + 1;

// ── Le frasi. In italiano sono già pronte nel nucleo; nelle altre lingue si compongono dai campi.
export const frase = (c, w) => (italiano ? c.text : componi(c, w) ?? nucleo(c.text));
function componi(c, w) {
  const tutte = voci(w), chi = c.sessions ?? [], d = c.day ?? 0, a = nomeSeduta(chi[0]?.name ?? ""), pesanti = new Set(tutte.filter((x) => x.heavy).map((x) => x.day));
  switch (c.rule) {
    case "R3": { const uno = primaDi(d); return pesanti.has(uno) ? f("«%@» è il giorno dopo le gambe (%@).", a, giorno(uno)) : f("«%@» è due giorni dopo le gambe (%@), e hai cominciato da poco con i pesi.", a, giorno(primaDi(uno))); }
    case "R6": return c.level === "conflict" ? f("«%@» e le gambe sono lo stesso giorno (%@).", a, giorno(d)) : f("Il giorno dopo «%@» ci sono le gambe (%@).", a, giorno(dopo(d)));
    case "R7": { const x = tutte.find((q) => stessa(q, chi[0] ?? {})); if (!x) return null; const pesi = new Set(tutte.filter((q) => q.area === "strength").map((q) => q.day)); return f("«%@» ha tenute di oltre 60 secondi nello stesso giorno dei pesi (%@).", a, giorni(x.weekdays.filter((q) => pesi.has(q)))); }
    case "R11": { const lungo = chi.length === 2 && tutte.find((q) => stessa(q, chi[1])), e = lungo && lungo.weekdays.find((q) => q === d || primaDi(q) === d || primaDi(d) === q); if (!e) return null; const b = nomeSeduta(chi[1].name); return e === d ? f("«%@» e «%@» sono lo stesso giorno (%@).", a, b, giorno(d)) : f("«%@» e «%@» sono in giorni attaccati (%@ e %@).", a, b, giorno(d), giorno(e)); }
    case "R4": return c.target_m != null && c.longest_m != null ? f("«%@» è di %@; la corsa più lunga degli ultimi 30 giorni è di %@.", a, lontano(c.target_m), lontano(c.longest_m)) : f("«%@» supera di oltre il 10% la corsa più lunga degli ultimi 30 giorni.", a);
    case "R12": case "R13": return s(c.text);
    default: return null;
  }
}
function etichetta(p, w) {
  if (italiano) return p.label;
  if (p.kind === "move") { const x = voci(w).find((q) => stessa(q, p)); if (x) return f("Fai «%@» %@ invece di %@", nomeSeduta(x.name), giorno(p.to), giorno(p.from)); }
  if (p.kind === "target") return f("Porta il lungo a %@", lontano(p.target_m ?? 0));
  return s(p.label);
}
const notaProposta = (p) => [p.note && s(p.note), p.new_day && s("È un giorno che non avevi indicato.")].filter(Boolean).join(" ");
function consiglio(x, w) {
  if (italiano) return x.text;
  const l = giorni(x.days ?? []);
  if (x.rule === "R2") return w.priority === "cardio" ? f("Pesistica e cardio nello stesso giorno (%@): prima il cardio, poi i pesi. Oppure lascia almeno 3 ore fra i due.", l) : f("Pesistica e cardio nello stesso giorno (%@): prima i pesi, poi il cardio. Oppure lascia almeno 3 ore fra i due.", l);
  return x.rule === "R7" ? f("Mobilità e pesistica nello stesso giorno (%@): fai la mobilità dopo i pesi.", l) : nucleo(x.text);
}
const spostata = (x, a) => (a ? f("Nuovo giorno per «%@»: %@", nomeSeduta(x.name), giorno(a)) : f("Giorno tolto a «%@»: %@", nomeSeduta(x.name), giorno(x.day)));
const aperto = (c) => c.level === "conflict" && !c.kept;
/** I conflitti aperti che riguardano un'area. Le gambe (R3, R6) sono di pesistica e cardio; il giorno libero (R12) è di tutte e due. */
const apertiDi = (w, area) => (w?.conflicts ?? []).filter((c) => aperto(c) && (["R3", "R6", "R12"].includes(c.rule) ? area === "cardio" || area === "strength" : (c.sessions ?? []).some((x) => x.area === area)));

// ── I giorni: sette colonne, o un elenco dove non ci stanno. `sposta(x, giorno | null)`.
export function WeekBoard({ settimana: w, fuoco, movibile = (x) => x.id != null, sposta }) {
  const [d, larga] = useLarga(), [sopra, setSopra] = useState(null), tutte = voci(w), colonne = !larga || larga > 760, ordine = (w.order ?? []).map((o) => tutte.find((x) => stessa(x, o))).filter(Boolean), senza = (ordine.length ? ordine : tutte).filter((x) => !x.day);
  const tinta = (x) => (!fuoco || fuoco === x.area ? "" : " spenta");
  const menu = (x) => [...[1, 2, 3, 4, 5, 6, 7].filter((q) => !x.weekdays.includes(q)).map((q) => ({ testo: giorno(q), fai: () => sposta(x, q) })), ...(x.day > 0 ? [null, { testo: x.weekdays.length > 1 ? "Togli da questo giorno" : "Senza giorno", fai: () => sposta(x, null) }] : [])];
  // Si trascina con il puntatore, non con il trascinamento del browser: nella finestra di Windows quello è riservato ai file. Dalla tastiera c'è il menu.
  const mano = useRef(null), giornoSotto = (e) => +([...d.current.querySelectorAll("section[data-giorno]")].find((q) => { const r = q.getBoundingClientRect(); return e.clientX >= r.left && e.clientX < r.right && e.clientY >= r.top && e.clientY < r.bottom; })?.dataset.giorno ?? 0);
  function posa(e, vale) {
    const m = mano.current; if (!m) return; mano.current = null; removeEventListener("keydown", m.esc, true);
    if (!m.mosso) return;
    const q = vale ? giornoSotto(e) : 0, si = q && !m.x.weekdays.includes(q), da = m.el.style.translate; m.el.classList.remove("in-mano"); m.el.style.translate = ""; setSopra(null);
    // Il clic che segue il rilascio non deve aprire il menu.
    const zitto = (c) => { c.stopPropagation(); c.preventDefault(); }; addEventListener("click", zitto, { capture: true, once: true }); setTimeout(() => removeEventListener("click", zitto, true), 50);
    if (si) sposta(m.x, q); else anima(m.el, [{ translate: da }, { translate: "0px 0px" }], "pop");
  }
  const prendi = (x) => (movibile(x) ? {
    onPointerDown: (e) => { if (e.button !== 0 || mano.current) return; const esc = (k) => { if (k.key === "Escape" && mano.current?.mosso) { k.preventDefault(); k.stopPropagation(); posa(k, false); } }; mano.current = { x, el: e.currentTarget, id: e.pointerId, da: [e.clientX, e.clientY], mosso: false, esc }; addEventListener("keydown", esc, true); },
    onPointerMove: (e) => { const m = mano.current; if (!m || m.id !== e.pointerId) return; if (!e.buttons) return posa(e, false); const dx = e.clientX - m.da[0], dy = e.clientY - m.da[1]; if (!m.mosso) { if (Math.hypot(dx, dy) < 5) return; m.mosso = true; m.el.setPointerCapture(e.pointerId); m.el.classList.add("in-mano"); } m.el.style.translate = `${dx}px ${dy}px`; const q = giornoSotto(e); setSopra(q && !m.x.weekdays.includes(q) ? q : null); },
    onPointerUp: (e) => posa(e, true), onPointerCancel: (e) => posa(e, false) } : {});
  const parole = (x) => html`<span class="parole-voce"><b>${nomeSeduta(x.name)}</b><small>${dettaglio(x)}</small></span>`;
  const riga = (x, numero) => { const dentro = html`${numero && html`<em>${numero}</em>`}<${Icona} nome=${icona(x.area)} lato=${18} />${parole(x)}`;
    return movibile(x) ? html`<div class=${"voce-riga mobile" + tinta(x)} key=${x.k} ...${prendi(x)}>${dentro}<${Icona} nome="down" lato=${14} /><${MenuTasto} classe="copre" etichetta=${f("Cambia giorno, %@", nomeSeduta(x.name))} voci=${menu(x)} /></div>` : html`<div class=${"voce-riga" + tinta(x)} key=${x.k}>${dentro}</div>`; };
  return html`<div class="settimana-piani" ref=${d}>${colonne ? html`<div class="sette">${[1, 2, 3, 4, 5, 6, 7].map((q) => { const l = tutte.filter((x) => x.day === q); return html`<section key=${q} class=${sopra === q ? "sopra" : ""} aria-label=${giorno(q)} data-giorno=${q}><h3>${giorno(q)}</h3>${!l.length && html`<small>${s("Libero")}</small>`}
      ${l.map((x) => html`<div class=${"voce-giorno" + (movibile(x) ? " mobile" : "") + tinta(x)} key=${x.k} ...${prendi(x)}>${parole(x)}<div><${Icona} nome=${icona(x.area)} lato=${15} />${movibile(x) && html`<${MenuTasto} icona="down" destra classe="tasto normale freccia" etichetta=${f("Cambia giorno, %@", nomeSeduta(x.name))} voci=${menu(x)} />`}</div></div>`)}</section>`; })}</div>`
    : w.has_days && html`<div class="elenco-giorni">${[1, 2, 3, 4, 5, 6, 7].map((q) => { const l = tutte.filter((x) => x.day === q); return html`<section key=${q} aria-label=${giorno(q)} data-giorno=${q}><h3>${giorno(q)}</h3>${l.length ? l.map((x) => riga(x)) : html`<p class="sub">${s("Libero")}</p>`}</section>`; })}</div>`}
    ${senza.length > 0 && html`<div class=${"senza-giorno" + (colonne ? " stretto-qui" : "")}><div><h2>${s("Senza giorno")}</h2><small>${s(ordine.length ? "Nell’ordine consigliato. Falle quando vuoi, oppure scegli un giorno." : "Falle quando vuoi, oppure scegli un giorno.")}</small></div>${senza.map((x, i) => riga(x, ordine.length ? i + 1 : null))}</div>`}</div>`;
}

// ── Conflitti e consigli
export function WeekIssues({ settimana: w, fai, tieni }) {
  const tutti = w.conflicts ?? [], tenuti = tutti.filter((c) => c.kept), aperti = tutti.filter(aperto), note = tutti.filter((c) => !c.kept && c.level !== "conflict"), consigli = w.tips ?? [];
  if (!tutti.length && !consigli.length) return null;
  const scheda = (c) => { const t = frase(c, w); return html`<div class="conflitto" role="group" key=${c.key}><p><b>${t}</b><small>${s(c.reason)}</small></p>${(c.proposals ?? []).map((p) => { const nota = notaProposta(p); return html`<button type="button" class="proposta" onClick=${() => fai(c, p)}><b>${etichetta(p, w)}</b>${nota && html`<small>${nota}</small>`}</button>`; })}<${Tasto} tipo="collega" aria-label=${`${s("Lascia così")}, ${t}`} onClick=${() => tieni(c, true)}>Lascia così<//></div>`; };
  const gruppo = (titolo, x) => html`<section><h2>${s(titolo)}</h2>${x}</section>`;
  return html`<div class="punti-settimana">${aperti.length > 0 && gruppo("Da guardare", aperti.map(scheda))}${note.length > 0 && gruppo("Da sapere", note.map(scheda))}
    ${consigli.length > 0 && gruppo("Consigli", consigli.map((x) => html`<p class="consiglio"><${Icona} nome="info" lato=${14} />${consiglio(x, w)}</p>`))}
    ${tenuti.length > 0 && gruppo("Lasciati così", tenuti.map((c) => { const t = frase(c, w); return html`<p class="tenuto"><span class="sub">${t}</span><${Tasto} tipo="collega" aria-label=${`${s("Riapri")}, ${t}`} onClick=${() => tieni(c, false)}>Riapri<//></p>`; }))}</div>`;
}

// ── La settimana attiva
export function WeekPlan({ fuoco, chiudi }) {
  const w = get("week.get", { date: oggi() }), [errore, setErrore] = useState(null);
  /** Una scrittura chiesta dalla persona. Se intanto è cambiato qualcosa, si rilegge e si dice. */
  const scrittura = async (cmd, a) => { const r = await prova(cmd, { date: oggi(), ...a }); setErrore(r.ok ? null : r.error.message); if (!r.ok) aggiorna(); return r.ok ? r.data ?? {} : null; };
  const sposta = async (x, a) => { if (x.id == null || (!x.day && !a)) return; const r = await scrittura("week.move", { area: x.area, id: x.id, ...(x.day ? { from: x.day } : {}), ...(a ? { to: a } : {}) }); if (r?.undo) offri(nomeSeduta(x.name), () => scrivi("week.move", { date: oggi(), ...r.undo }), spostata(x, a)); };
  const tieni = (c, si) => scrittura("week.keep", { key: c.key, on: si });
  /** La distanza di una seduta: si salva il programma intero, perché una seduta non nominata si toglierebbe. */
  const lungo = (p) => aTurno("piani", async () => {
    const piano = await leggi("plans.get", { area: "cardio" }), era = piano?.sessions ?? [], i = era.findIndex((x) => x.id === p.id); if (i < 0 || p.target_m == null) return;
    const testa = { id: piano.id, area: "cardio", name: piano.name, expected: piano.revision }, nome = nomeSeduta(era[i].name);
    if (await scrittura("plans.save", { ...testa, sessions: era.map((x, k) => (k === i ? { ...x, target_m: p.target_m } : x)) })) offri(nome, () => riporta(piano.id, p, era[i].target_m ?? null), f("«%@» è di %@", nome, lontano(p.target_m)));
  });
  /** «Annulla» rimette la sola distanza, nel programma com'è adesso: le sedute aggiunte o cambiate intanto restano. */
  const riporta = (id, p, metri) => aTurno("piani", async () => {
    const r = await calcola("plans.get", { id }); if (!r.ok) return mostraErrore(r.error); const ora = r.data, x = ora?.sessions?.find((q) => q.id === p.id);
    if (x?.target_m !== p.target_m) return mostraErrore({ code: "changed", message: "Questa distanza è cambiata altrove: è rimasta com’è ora." });
    await scrivi("plans.save", { id: ora.id, area: "cardio", name: ora.name, expected: ora.revision, sessions: ora.sessions.map((q) => (q.id === p.id ? { ...q, target_m: metri } : q)) });
  });
  const fai = (c, p) => { if (p.kind === "move") { const x = voci(w).find((q) => stessa(q, p) && q.day === p.from); if (x) sposta(x, p.to); } else if (p.kind === "order") tieni(c, true); else if (p.kind === "target") lungo(p); else { chiudi(); nav.mostra(p.area === "mobility" ? "trainMobility" : "trainCardio"); } };
  return html`<div class="settimana-attiva"><header><h2 class="grande">${s("La tua settimana")}</h2><${Tasto} onClick=${chiudi}>Fine<//></header>${errore && html`<small class="errore" role="alert">${errore}</small>`}
    ${w === undefined ? null : w === null ? html`<p class="sub">${s("La settimana non si legge adesso.")}</p>` : !voci(w).length ? html`<p class="sub">${s("Qui compaiono le sedute dei programmi attivi.")}</p>` : html`<${WeekBoard} settimana=${w} fuoco=${fuoco} sposta=${sposta} /><${WeekIssues} settimana=${w} fai=${fai} tieni=${tieni} />`}</div>`;
}
/** I conflitti aperti di un'area, in una riga. Senza conflitti non occupa spazio. */
export function WeekWarning({ area }) {
  const w = get("week.get", { date: oggi() }), l = apertiDi(w, area), [su, set] = useState(false);
  // Finché la settimana è aperta la riga resta: risolto l'ultimo conflitto, il foglio non si chiude da solo.
  return (l.length > 0 || su) && html`<div class="avviso-settimana"><${Icona} nome="calendar" lato=${15} /><small>${l.length < 2 ? l[0] && frase(l[0], w) : f("Nella settimana ci sono %lld punti da guardare.", l.length)}</small><${Tasto} tipo="collega" onClick=${() => set(true)}>Vedi la settimana<//>
    ${su && html`<${Foglio} titolo="La tua settimana" chiudi=${() => set(false)} senzaTesta classe="stanza area-training"><${WeekPlan} fuoco=${area} chiudi=${() => set(false)} /><//>`}</div>`;
}
