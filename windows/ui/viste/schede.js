// Schede: l'editor della scheda di allenamento (mac/App/MacPrograms.swift). Lavora sul JSON di `training.programs.get` e lo salva con
// `training.programs.save`: gli stessi comandi di telefono e IA, nessuna logica nuova qui.
import { html, useEffect, useReducer, useRef, useState } from "../terze/preact-htm.js";
import { get, leggi, calcola, prova, scrivi, revisione, mostraErrore } from "../nucleo.js";
import { s, f, nucleo, iniziali } from "../lingua.js";
import { nav, ritorno, useRichiesta } from "../nav.js";
import { apertura } from "../apertura.js";
import { scritto, numero, aNumero, fuori } from "../formati.js";
import { Icona, Tasto, Testo, Menu, Spunta, Gettone, Apribile, Modulo, Campo, Comandi, useLarga } from "../componenti.js";
import { Testata, TastoTestata, MenuTestata } from "../bacheca.js";
import { segui, GIORNI } from "./attivita-piani.js";
import { Cerchio } from "./pesistica-comune.js";
import { Chiede, ScegliEsercizio, TabellaSettimane, Importa, esporta } from "./schede-strumenti.js";
import { Guida } from "./schede-guida.js";
import * as bozze from "./schede-bozze.js";
import { primaDiChiudere } from "../chiusura.js";
import { aTurno } from "../serratura.js";

const NATA = "Bozza generata: controllala e salvala.", RIPRESA = "Modifiche non ancora salvate, riprese da dove eri.", SALVATO = "Salvato", ALTROVE = "Questa scheda è cambiata altrove. Se salvi, vale la tua versione.", SBAGLIATE = "Un numero segnato è fuori dai limiti o non è intero: correggilo e salva.", FORSE = "Questa scheda potrebbe essere cambiata altrove. Se salvi, vale la tua versione.", NON_RILETTA = "La scheda è salvata, ma non riesco a rileggerla.";
const POCHE = 3;   // con poche schede l'elenco a sinistra è spazio sprecato: si sceglie dal menu nella testata
const COLONNE = [["sets", "Serie", 56], ["reps_min", "Rip. min", 62], ["reps_max", "Rip. max", 62], ["rir", "RIR", 50], ["rest_s", "Pausa (s)", 72], ["load_kg", "Carico (kg)", 80]], MASSIMI = { sets: 20, reps_min: 100, reps_max: 100, rir: 10, rest_s: 900, load_kg: 1000, carico: 1000 };
const PROPRIE_SERIE = new Set(["sets", "reps_min", "reps_max", "rir"]);
const uguali = (a, b) => JSON.stringify(a) === JSON.stringify(b);
/** `letta` è ancora la versione che si era mandata? Conta ciò che si scrive, non ciò che il nucleo ci aggiunge o ricalcola. */
const CALCOLATI = new Set(["id", "revision", "gid", "active", "created_at", "updated_at", "written_by", "estimated_min", "total_sets", "custom"]);
const stessa = (letta, mandata) => (Array.isArray(mandata) ? Array.isArray(letta) && letta.length === mandata.length && mandata.every((x, i) => stessa(letta[i], x))
  : mandata && typeof mandata === "object" ? !!letta && typeof letta === "object" && Object.keys(mandata).every((k) => CALCOLATI.has(k) || stessa(letta[k], mandata[k])) : (letta ?? null) === (mandata ?? null));
const nuova = () => ({ name: s("Nuova scheda"), days: [{ name: s("Giorno 1"), exercises: [] }] });
const intera = (id) => leggi("training.programs.get", { id: +id });
/** Nel menu della testata un nome lunghissimo spingerebbe la pagina fuori dalla finestra: si accorcia in mezzo. */
const breve = (n) => { const c = [...n]; return c.length <= 30 ? n : `${c.slice(0, 20).join("").trim()}…${c.slice(-8).join("").trim()}`; };
/** I giorni della settimana di una seduta: nel nucleo sono un testo, «1,4»; quelli cambiati qui diventano un elenco. */
const giorniDi = (d) => (Array.isArray(d.weekdays) ? d.weekdays : String(d.weekdays ?? "").split(",").map(Number).filter(Boolean));
/** Ciclo della scheda e valori propri dell'esercizio, per `training.programs.weeks`. */
const altriArgomenti = (p, x) => { const a = {}; for (const k of ["cycles", "deload_at", "rir_weeks", "rir_sets"]) if (p[k] != null) a[k] = p[k]; for (const k of ["weeks", "set_list", "custom"]) if (Array.isArray(x[k])) a[k] = x[k]; return a; };

/** Un numero in una cella: vale uscendo dal campo o con Invio, non a ogni battuta. Riscrivere «12» su 12 passa da «1», e non deve contare come una modifica.
 *  Un numero sbagliato resta scritto e segnato, e il valore di prima non cambia. `segna(cella, stato)`: "scrive", "sbagliata" o null. `dove`: a chi appartiene la cella; se cambia, ciò che era a metà non passa a un altro. */
/** Serie, ripetizioni e riserva sono intere: «8,5» si segna, come nella seduta, invece di arrotondarlo. */
const spezzato = (t) => { const v = aNumero(t); return v !== null && !Number.isInteger(v) ? "true" : null; };
function Cella({ valore, cambia, segna, dove, cifre = 0, massimo, ...altro }) {
  const [t, set] = useState(null), io = useRef({ t: null }).current, sbaglio = (x) => fuori(x, massimo) ?? (cifre ? null : spezzato(x)), male = t === null ? null : sbaglio(t);
  const metti = (x) => { io.t = x; set(x); segna(io, x === null ? null : sbaglio(x) ? "sbagliata" : "scrive"); };
  const fatto = () => {
    const x = io.t; if (x === null || sbaglio(x)) return; metti(null);
    if (!x.trim()) { if (cifre && valore != null) cambia(null); return; }
    const v = numero(x, valore, cifre); if (v !== valore) cambia(v);
  };
  useEffect(() => () => { if (io.t !== null) metti(null); }, dove);
  return html`<input type="text" data-cella=${t === null ? "ferma" : "scrive"} inputmode=${cifre ? "decimal" : "numeric"} value=${t ?? (valore == null ? "" : scritto(valore, cifre))} onFocus=${(e) => e.currentTarget.select()} onInput=${(e) => metti(e.currentTarget.value)} aria-invalid=${male} onBlur=${fatto} onKeyDown=${(e) => { if (e.key === "Enter") { fatto(); e.currentTarget.select(); } }} ...${altro} />`;
}

export function Programmi() {
  const [, ridisegna] = useReducer((x) => x + 1, 0), dato = useRef(null), vivo = useRef(true), [corpo, largo] = useLarga();
  const e = (dato.current ??= { scelta: null, bozza: null, sporca: false, caricata: null, avviso: null, giorno: null, dettaglio: null, foglio: null, prima: [], poi: [], ultima: 0, presi: new Set(), blocco: null, domanda: null, pronta: false, vecchie: new Set(), celle: new Map() });
  // `altrove`: la scheda salvata non è più quella da cui si è partiti («forse»: una bozza vecchia non dice da quale). Non è un avviso che passa: resta finché non si sceglie, anche nella bozza.
  const metti = (x) => { Object.assign(e, x.aperta ? { altrove: false, ...x } : x); if (vivo.current) ridisegna(); };
  const schede = get("training.programs.list"), lista = schede ?? [], pochi = lista.length <= POCHE, ora = lista.find((p) => p.id === e.bozza?.id);
  /** Una scheda nuova in cui non si è scritto nulla: non c'è niente da salvare né da riprendere. */
  const intatta = () => !e.bozza || uguali(e.bozza, nuova()), daSalvare = () => e.sporca && !intatta();
  /** Le celle in cui si sta scrivendo e quelle sbagliate: non sono ancora nella bozza, ma non vanno perse in silenzio. */
  const segna = (c, stato) => { if ((e.celle.get(c) ?? null) === stato) return; if (stato) e.celle.set(c, stato); else e.celle.delete(c); if (!e.celle.size && e.dopo) { e.dopo = false; setTimeout(() => vivo.current && confronta()); } metti(e.avviso === SBAGLIATE && !sbagliate() ? { avviso: null } : {}); };
  const sbagliate = () => [...e.celle.values()].includes("sbagliata"), aperte = () => daSalvare() || e.celle.size > 0;

  // ── apertura, salvataggio
  // `aperta` cambia ogni volta che si apre un'altra cosa: una risposta lenta riconosce la scheda da cui è partita. `ultima`: la prima modifica qui fa un passo suo.
  const mostra = (p, avviso = null, aperta = {}) => metti({ aperta, ultima: 0, scelta: p.id, bozza: p, caricata: p, sporca: false, chiave: null, avviso, prima: [], poi: [], presi: new Set(), giorno: null, dettaglio: null, blocco: null });
  const apri = async (id, avviso = null) => {
    const prima = e.bozza, k = bozze.chiaveDi(id), [p, letta] = await Promise.all([intera(id), bozze.bozza(k)]); if (!p) return;
    if (!letta.ok) { mostraErrore(letta.error); return; } const b = letta.data;   // aprirla come se non ci fosse vorrebbe dire scriverci sopra
    if (e.bozza !== prima && daSalvare()) { metti({ domanda: { tipo: "altra", id } }); return; }   // intanto si è scritto in quella di prima
    mostra(p, avviso); if (b) { const { altrove, da, ...sua } = b; segnaBozza(k); metti({ bozza: { ...sua, id: p.id }, altrove: altrove || (!da ? "forse" : da !== bozze.impronta(p)), sporca: true, avviso: RIPRESA }); }
  };
  // La bozza messa da parte segue ciò che non è salvato; quella di prima va via solo dopo un salvataggio o uno scarto.
  const segnaBozza = (k = daSalvare() ? (e.bozza.id != null ? bozze.chiaveDi(e.bozza.id) : (e.chiave ??= bozze.chiaveNuova())) : null) => { if (e.tenuta && e.tenuta !== k) e.vecchie.add(e.tenuta); e.tenuta = k; e.vecchie.delete(k);
    const guasto = (r) => { if (r.ok) return true; if (vivo.current) metti({ avviso: r.error.message }); else mostraErrore(r.error); return false; };
    // Prima si scrive la nuova, poi si tolgono le vecchie: se la nuova non si scrive, la vecchia è l'unica copia.
    const via = () => { for (const x of e.vecchie) bozze.lascia(x).then((r) => { if (guasto(r) && e.tenuta !== x) e.vecchie.delete(x); }); };
    if (k && daSalvare()) bozze.tieni(k, { ...e.bozza, ...(e.altrove && { altrove: e.altrove }), ...(e.bozza.id != null && e.caricata && { da: bozze.impronta(e.caricata) }) }).then((r) => { if (guasto(r)) via(); }); else via(); };
  const scarta = () => { e.sporca = false; segnaBozza(null); };
  const vuota = () => metti({ aperta: {}, ultima: 0, chiave: null, scelta: null, bozza: null, caricata: null, sporca: false, avviso: null, prima: [], poi: [], presi: new Set() });
  const applica = (id) => (id ? apri(id) : vuota());
  /** Con la guida o l'importazione aperta: prima si chiude, chiedendo di ciò che si è scritto lì. */
  const scegli = (id) => { if (id === e.scelta || (id === null && e.foglio)) { ridisegna(); return; } apertura.lascia(() => { if (aperte()) metti({ domanda: { tipo: "altra", id } }); else applica(id); }); };
  const salva = async (attiva, comunque) => {
    document.activeElement?.blur?.();
    if (sbagliate()) { metti({ avviso: SBAGLIATE }); return false; }
    if (!attiva && !e.sporca) return true;   // riscritto lo stesso numero: non c'è niente di nuovo
    if (!e.bozza || e.salvando) return false; const aperta = e.aperta;
    e.salvando = true;
    try { return await aTurno("schede", () => scriviScheda(aperta, attiva, comunque)); } finally { e.salvando = false; }
  };
  const partenza = (p) => (e.caricata ? uguali(p, e.caricata) : stessa(p, e.inviata));
  const scriviScheda = async (aperta, attiva, comunque) => {
    // Si manda la scheda intera: prima si guarda che sia ancora quella da cui si è partiti, o quella appena mandata se non si era riusciti a rileggerla.
    let letta = null;
    if (e.bozza.id != null && !comunque) {
      const r = await calcola("training.programs.get", { id: e.bozza.id }); if (e.aperta !== aperta) return false;
      if (!r.ok) { metti({ avviso: r.error.message }); return false; }
      if (r.data && !partenza(r.data)) metti({ caricata: r.data, altrove: true });
      if (e.altrove) { metti({ domanda: { tipo: "altrove", attiva } }); return false; }
      letta = r.data?.revision ?? null;
    }
    let partita = e.bozza; const p = structuredClone(partita); delete p.revision;
    // I giorni che non si sono toccati non si rimandano: intanto possono essere cambiati nella settimana.
    if (p.id != null) for (const d of p.days ?? []) if (!Array.isArray(d.weekdays)) delete d.weekdays;
    // Fra la lettura qui sopra e la scrittura può ancora cambiare: allora il nucleo non scrive, e si chiede come sempre.
    const r = await prova("training.programs.save", { ...p, ...(letta && { expected: letta }) });
    if (r.error?.code === "changed" && letta && e.aperta === aperta) { metti({ altrove: true, domanda: { tipo: "altrove", attiva } }); return false; }
    if (!r.ok) { if (e.aperta === aperta) metti({ avviso: r.error.message }); else mostraErrore(r.error); return false; }
    if (attiva) await segui("strength", r.data.id, s(p.name ?? ""));
    const id = r.data.id ?? e.scelta; if (e.aperta === aperta) e.altrove = false;
    // Il numero vale da subito, anche se poi la scheda non si rilegge o intanto si è scritto ancora: senza, il prossimo «Salva» ne farebbe un'altra.
    if (partita.id == null && e.aperta === aperta) { const ferma = e.bozza === partita; metti({ scelta: id, bozza: { ...e.bozza, id } }); if (ferma) partita = e.bozza; }
    const ora = await intera(id);
    if (e.aperta !== aperta) return false;   // intanto si è aperta un'altra scheda: questa risposta non la riguarda
    if (!ora) { const ferma = e.bozza === partita; metti({ caricata: null, inviata: p, avviso: NON_RILETTA, ...(ferma && { sporca: false }) }); return ferma; }
    if (e.bozza === partita) { mostra(ora, SALVATO, aperta); return true; }
    metti({ scelta: ora.id, caricata: ora, bozza: { ...e.bozza, id: ora.id }, avviso: null }); return false;   // intanto si è scritto ancora: quelle modifiche restano da salvare
  };
  const guida = (domande) => metti({ foglio: domande ? "domande" : "guida", giorno: null, dettaglio: null });
  const chiediNuova = (dato) => { const d = dato === "guida"; if (aperte()) metti({ domanda: { tipo: "nuova", domande: d } }); else guida(d); };
  const importa = () => (daSalvare() ? metti({ avviso: "Salva o scarta le modifiche prima di creare una nuova scheda." }) : metti({ foglio: "importa" }));
  const elimina = async () => { metti({ domanda: null }); if (e.bozza?.id != null && (await scrivi("training.programs.delete", { id: e.bozza.id }))) vuota(); };
  const duplica = async () => { const r = await scrivi("training.programs.duplicate", { id: e.bozza.id }); if (r) apri(r.id); };

  // ── al primo disegno: la bozza lasciata a metà, poi la scheda chiesta o quella attiva
  useEffect(() => {
    if (!schede || e.avviata) return; e.avviata = true;
    (async () => {
      const r = await bozze.ultima(lista.map((p) => p.id)), u = r.data, chiesta = nav.richiesta?.tipo === "scheda";
      if (!r.ok) mostraErrore(r.error);
      if (u && !chiesta) {
        if (lista.some((p) => p.id === u.b.id)) await apri(u.b.id);
        else { delete u.b.id; delete u.b.altrove; delete u.b.da; e.tenuta = u.chiave; metti({ aperta: {}, ultima: 0, bozza: u.b, chiave: u.chiave, sporca: true, avviso: RIPRESA }); }   // eliminata nel frattempo: le modifiche restano, come scheda nuova
      }
      if (!e.bozza && lista.length && !chiesta) await apri((lista.find((p) => p.active) ?? lista[0]).id);
      metti({ pronta: true });
    })();
  }, [schede]);
  useRichiesta({ scheda: (id) => scegli(id), nuovaScheda: chiediNuova }, e.pronta);
  // Uscire dalla pagina non butta via le modifiche (A-08): si riprendono al ritorno, anche dopo aver chiuso l'app.
  useEffect(() => { vivo.current = true; return () => { vivo.current = false; document.activeElement?.blur?.(); if (e.pronta) segnaBozza(); }; }, []);   // il «blur»: una cella a metà entra nella bozza
  useEffect(() => primaDiChiudere(() => { if (e.pronta) segnaBozza(); return bozze.alSicuro(); }), []);
  // Anche mentre si scrive: una finestra chiusa di colpo non porta via niente. Si scrive senza rileggere tutto il resto.
  useEffect(() => {
    const si = daSalvare(); if (!e.pronta || (!si && !e.tenuta && !e.vecchie.size)) return;
    const t = setTimeout(() => segnaBozza(), si ? 1200 : 0); return () => clearTimeout(t);
  }, [e.bozza, e.sporca, e.pronta, e.altrove]);
  // La scheda è cambiata altrove: su un altro dispositivo, o dall'IA collegata. Con una cella a metà si aspetta (`dopo`): il suo testo non è ancora nella bozza.
  const confronta = () => {
    if (!e.pronta || e.scelta === null || !e.bozza || e.salvando) return; const id = e.scelta, aMeta = () => e.celle.size > 0 && (e.dopo = true); if (aMeta()) return;
    (async () => {
      const l = await leggi("training.programs.list"); if (!l || e.scelta !== id || e.salvando || aMeta()) return;
      if (!l.some((p) => p.id === id)) { if (!e.sporca) vuota(); else { const { id: _, ...b } = e.bozza; metti({ bozza: b, scelta: null, caricata: null, altrove: false }); } return; }
      const p = await intera(id); if (!p || e.scelta !== id || e.salvando || uguali(p, e.caricata) || aMeta()) return;
      if (e.sporca) metti({ caricata: p, altrove: e.altrove || !partenza(p) });
      else mostra(p, e.caricata ? e.avviso : SALVATO);
    })();
  };
  useEffect(confronta, [revisione]);

  // ── modifiche sulla bozza: ogni modifica mette da parte quella di prima; le battute ravvicinate contano una volta
  const cambia = (fn) => { if (!e.bozza) return; const t = Date.now(); if (t - e.ultima > 800) { e.prima.push(e.bozza); if (e.prima.length > 100) e.prima.shift(); e.poi = []; } const p = structuredClone(e.bozza); fn(p); metti({ bozza: p, sporca: true, avviso: null, ultima: t }); };
  const stacca = () => { e.ultima = 0; };
  // Se gli esercizi cambiano posto o numero, la nota aperta potrebbe essere di un altro: si chiude.
  const ordine = (p) => (p.days ?? []).map((d) => (d.exercises ?? []).map((x) => x.exercise_id ?? 0));
  const passo = (da, a) => { if (!e[da].length) return; const ora = e.bozza, poi = e[da].pop(); e[a].push(ora); metti({ bozza: { ...poi, id: ora.id }, sporca: true, ultima: 0, presi: new Set(), ...(!uguali(ordine(ora), ordine(poi)) && { dettaglio: null }) }); };
  const annulla = () => passo("prima", "poi"), ripeti = () => passo("poi", "prima");
  const esercizio = (d, i, k, v) => cambia((p) => { const x = p.days[d]?.exercises?.[i]; if (!x) return; if (PROPRIE_SERIE.has(k) && Array.isArray(x.set_list) && x[k] !== v) x.set_list = null; x[k] = v; });
  const esercizi = (d, fn) => cambia((p) => { const g = p.days[d]; if (g) fn(g.exercises ??= []); });
  const bersagli = () => [...e.presi].map((k) => k.split("-").map(Number));
  const togliPresi = () => { stacca(); cambia((p) => bersagli().sort((a, b) => b[0] - a[0] || b[1] - a[1]).forEach(([d, i]) => p.days[d]?.exercises?.splice(i, 1))); metti({ presi: new Set(), dettaglio: null }); };
  const inBlocco = (v) => {
    stacca(); cambia((p) => { for (const [d, i] of bersagli()) { const x = p.days[d]?.exercises?.[i]; if (!x) continue;
      if ([...PROPRIE_SERIE].some((k) => v[k] != null && v[k] !== x[k]) && Array.isArray(x.set_list)) x.set_list = null;   // le serie scritte una per una nasconderebbero la modifica
      for (const k of [...PROPRIE_SERIE, "rest_s"]) if (v[k] != null) x[k] = v[k]; if (v.carico != null && x.load_kg != null) x.load_kg = Math.max(0, x.load_kg + v.carico); } }); stacca(); metti({ blocco: null });
  };

  // In un campo in cui si sta scrivendo «annulla» è quello del campo. Una cella ferma non ha niente di suo da annullare: lì vale per la scheda.
  const delCampo = (n) => ["input", "textarea"].includes(n?.localName) && !["checkbox", "radio"].includes(n.type) && n.getAttribute("data-cella") !== "ferma";
  useEffect(() => {
    const t = (k) => {
      if (!(k.ctrlKey || k.metaKey) || k.altKey || document.querySelector("dialog[open]")) return; const c = k.key.toLowerCase();
      if (c === "s" && !k.shiftKey) { k.preventDefault(); if ((e.sporca || e.celle.size) && !e.foglio) salva(); }
      else if (e.foglio || delCampo(k.target)) return;
      else if (c === "z" && !k.shiftKey) { k.preventDefault(); annulla(); } else if (c === "y" || (c === "z" && k.shiftKey)) { k.preventDefault(); ripeti(); }
    };
    addEventListener("keydown", t); return () => removeEventListener("keydown", t);
  });

  const stretto = largo > 0 && largo - (pochi ? 0 : 236) - 32 < 800, testo = (t) => html`<span class=${stretto ? "nascosto" : ""}>${s(t)}</span>`, tasto = (icona, t, aiuto, fai, spento) => html`<button type="button" class="sulla-testata" title=${aiuto} aria-label=${s(t)} disabled=${spento} onClick=${fai}><${Icona} nome=${icona} lato=${17} />${testo(t)}</button>`;
  const solaIcona = (icona, t, aiuto, fai, spento) => html`<button type="button" class="sulla-testata solo-icona" title=${aiuto} aria-label=${s(t)} disabled=${spento} onClick=${fai}><${Icona} nome=${icona} lato=${20} /></button>`;
  const senzaId = e.bozza?.id == null, nonSalvata = senzaId || e.sporca || e.celle.size > 0, chiudiFoglio = () => metti({ foglio: null });
  const coda = html`${pochi && lista.length > 0 && html`<span class="scelta-scheda"><${Menu} aria-label=${s("Scheda")} title=${s("Scegli la scheda")} valore=${e.scelta ?? ""} cambia=${(v) => scegli(v ? +v : null)} voci=${[...lista.map((p) => [p.id, breve(s(p.name)) + (p.active ? s(" · attiva") : "")]), ...(e.scelta === null ? [["", "Nuova scheda"]] : [])]} /></span>`}
    ${solaIcona("ritorna", "undo.action", `${s("undo.action")} (Ctrl+Z)`, annulla, !e.prima.length || !!e.foglio)}${solaIcona("ripeti", "Ripeti", `${s("Ripeti")} (Ctrl+Y)`, ripeti, !e.poi.length || !!e.foglio)}
    ${tasto("plus", "Nuova scheda", s("Nuova scheda"), () => chiediNuova())}${tasto("salva", "Salva", `${s("Salva la scheda")} (Ctrl+S)`, () => salva(), (!e.sporca && !e.celle.size) || !!e.foglio)}
    ${!ora?.active && tasto("fatto", "Salva e attiva", s("Salva la scheda e comincia a seguirla"), () => salva(true), !e.bozza || !!e.foglio)}
    <${MenuTestata} icona="dots" etichetta="Altro" voci=${[{ testo: "Duplica", spento: nonSalvata, fai: duplica }, null, { testo: "Importa da file…", fai: importa },
      { testo: "Esporta", sotto: [...["csv", "json"].map((t) => ({ testo: `Scheda in ${t.toUpperCase()}`, spento: nonSalvata, fai: () => esporta("training.export.program", { id: e.bozza.id, format: t }) })), ...["csv", "json"].map((t) => ({ testo: `Storico in ${t.toUpperCase()}`, fai: () => esporta("training.export.history", { format: t }) }))] },
      null, { testo: "Elimina…", pericolo: true, spento: senzaId, fai: () => metti({ domanda: { tipo: "elimina" } }) }]} />`;
  const fogli = { guida: () => html`<${Guida} fatto=${(b) => { metti({ aperta: {}, ultima: 0, foglio: null, scelta: null, caricata: null, chiave: null, prima: [], poi: [], presi: new Set(), bozza: b, sporca: true, avviso: NATA }); }} daFile=${() => metti({ foglio: "importa" })} chiudi=${chiudiFoglio} />`,
    domande: () => html`<${Guida} domande fatto=${(b) => { metti({ aperta: {}, ultima: 0, foglio: null, scelta: null, caricata: null, chiave: null, prima: [], poi: [], presi: new Set(), bozza: b, sporca: true, avviso: NATA }); }} daFile=${() => metti({ foglio: "importa" })} chiudi=${chiudiFoglio} />`,
    importa: () => html`<${Importa} fatto=${(id) => { chiudiFoglio(); if (id) apri(id); }} />` };
  const q = e.domanda, via = () => metti({ domanda: null });
  return html`<div class="foglio semplice pagina-schede area-training"><${Testata} area="training" titolo="Schede" indietro=${ritorno("trainPrograms")} coda=${coda} />
    <div class=${"schede-corpo" + (pochi ? "" : " con-elenco")} ref=${corpo}>${!pochi && html`<${Elenco} lista=${lista} scelta=${e.scelta} scegli=${scegli} />`}
      <${Apribile} invece aperto=${e.foglio} titolo="Schede" chiudi=${chiudiFoglio} pannello=${(x) => fogli[x]?.()}>
        ${e.bozza ? html`<${Editor} e=${e} segna=${segna} cambia=${cambia} esercizio=${esercizio} esercizi=${esercizi} metti=${metti} togliPresi=${togliPresi} inBlocco=${inBlocco} />` : e.pronta && html`<${Cerchio} icona="list" titolo="Scegli una scheda" nota="Editor">${s("Seleziona una scheda a sinistra, oppure creane una nuova con ⇧⌘N.").replace("⇧⌘N", "Ctrl+Shift+N")}<//>`}<//></div>
    ${q?.tipo === "elimina" && html`<${Chiede} titolo="Eliminare la scheda?" testo="Lo storico delle sedute già fatte resta." chiudi=${via} voci=${[["Annulla", via], ["Elimina", elimina, "pericolo"]]} />`}
    ${q?.tipo === "altrove" && html`<${Chiede} titolo=${e.altrove === "forse" ? "Questa scheda potrebbe essere cambiata altrove." : "Questa scheda è cambiata altrove."} testo="Puoi tenere la tua versione, che sostituisce l’altra, oppure aprire quella salvata e perdere le modifiche fatte qui." chiudi=${via} voci=${[["Salva la mia versione", () => { via(); salva(q.attiva, true); }, "primo"], ["Apri quella salvata", () => { via(); scarta(); apri(e.scelta); }, "pericolo"], ["Annulla", via]]} />`}
    ${q?.tipo === "altra" && html`<${Chiede} titolo="Ci sono modifiche non salvate." chiudi=${via} voci=${[["Salva e continua", async () => { via(); if (await salva()) applica(q.id); }, "primo"], ["Scarta le modifiche", () => { via(); scarta(); applica(q.id); }, "pericolo"], ["Annulla", via]]} />`}
    ${q?.tipo === "nuova" && html`<${Chiede} titolo="Ci sono modifiche non salvate." chiudi=${via} voci=${[["Salva e continua", async () => { via(); if (await salva()) guida(q.domande); }, "primo"], ["Scarta le modifiche", async () => { via(); scarta(); if (e.scelta !== null) await apri(e.scelta); else vuota(); guida(q.domande); }, "pericolo"], ["Annulla", via]]} />`}</div>`;
}

function Elenco({ lista, scelta, scegli }) {
  const frecce = (k) => { const d = { ArrowDown: 1, ArrowUp: -1 }[k.key]; if (!d) return; k.preventDefault(); const i = lista.findIndex((p) => p.id === scelta) + d; if (lista[i]) { scegli(lista[i].id); k.currentTarget.querySelectorAll("button")[i]?.focus(); } };
  return html`<nav class="elenco-schede" aria-label=${s("Schede")} onKeyDown=${frecce}>${lista.map((p) => html`<button type="button" key=${p.id} class=${p.id === scelta ? "su" : ""} aria-current=${p.id === scelta ? "true" : null} onClick=${() => scegli(p.id)}><b>${s(p.name)}</b><small>${(p.days === 1 ? s("1 giorno") : f("%lld giorni", p.days ?? 0)) + (p.active ? s(" · attiva") : "")}</small></button>`)}</nav>`;
}

function Editor({ e, segna, cambia, esercizio, esercizi, metti, togliPresi, inBlocco }) {
  const p = e.bozza, giorni = p.days ?? [], tutti = giorni.flatMap((d) => d.exercises ?? []), serie = tutti.reduce((t, x) => t + (x.sets ?? 0), 0), schema = p.rep_scheme ?? "fixed", scarico = !!p.deload, primo = tutti[0];
  const tono = e.avviso === SALVATO ? "bene" : e.avviso === NATA || e.avviso === RIPRESA ? "" : "errore";
  return html`<div class="editor-scheda"><header><input type="text" class="nome-scheda" aria-label=${s("Nome della scheda")} placeholder=${s("Nome della scheda")} value=${p.name ?? ""} onInput=${(k) => { const v = k.currentTarget.value; cambia((b) => { b.name = v; }); }} />
      <small>${f("%lld giorni · %lld di allenamento · %lld serie in tutto", giorni.length, giorni.filter((d) => d.kind !== "rest").length, serie)}</small>
      ${p.written_by && html`<small class="scritto-ia" title=${f("Scritto da %@ tramite il collegamento.", p.written_by)}>${s("Scritto dalla tua IA")}</small>`}
      ${e.avviso && html`<small class=${"avviso-scheda " + tono} role="status">${nucleo(s(e.avviso))}</small>`}${e.altrove && html`<small class="avviso-scheda errore" role="status">${s(e.altrove === "forse" ? FORSE : ALTROVE)}</small>`}</header>
    <section class="scheda-giorno settimane-scheda"><div class="testa"><h2>${s("Settimane")}</h2><${Menu} aria-label=${s("Schema")} valore=${schema} cambia=${(v) => cambia((b) => { b.rep_scheme = v; })} voci=${[["fixed", "Fisso"], ["linear", "Lineare"], ["undulating", "Ondulato"], ...(["fixed", "linear", "undulating"].includes(schema) ? [] : [[schema, schema === "reverse" ? "In aumento" : schema]])]} />
        <${Spunta} titolo="Scarico" acceso=${scarico} cambia=${(v) => cambia((b) => { b.deload = v; })} /></div>
      ${(schema !== "fixed" || scarico || Array.isArray(primo?.weeks)) && primo ? html`<${TabellaSettimane} schema=${schema} scarico=${scarico} x=${primo} altro=${altriArgomenti(p, primo)} /><small>${s("Valori calcolati dal nucleo sul primo esercizio della scheda.")}</small>` : html`<small>${s("Con lo schema fisso le serie e le ripetizioni sono quelle scritte negli esercizi, tutte le settimane.")}</small>`}</section>
    ${e.presi.size > 0 && html`<${Apribile} sotto aperto=${e.blocco} titolo="Modifica in blocco" chiudi=${() => metti({ blocco: null })} pannello=${() => html`<${InBlocco} quanti=${e.presi.size} applica=${inBlocco} chiudi=${() => metti({ blocco: null })} />`}>
      <div class="barra-presi"><b>${f("%lld esercizi selezionati", e.presi.size)}</b><${Tasto} onClick=${() => metti({ blocco: true })}>Modifica in blocco…<//><${Tasto} pericolo onClick=${togliPresi}>Togli dalla scheda<//><span class="spazio" /><${Tasto} onClick=${() => metti({ presi: new Set() })}>Deseleziona<//></div><//>`}
    ${giorni.map((d, i) => html`<${Giorno} key=${i} d=${d} n=${i} e=${e} segna=${segna} cambia=${cambia} esercizio=${esercizio} esercizi=${esercizi} metti=${metti} />`)}
    <${Tasto} icona="plus" classe="aggiungi-giorno" onClick=${() => cambia((b) => { (b.days ??= []).push({ name: f("Giorno %lld", b.days.length + 1), exercises: [] }); })}>Aggiungi un giorno<//></div>`;
}

function Giorno({ d, n, e, segna, cambia, esercizio, esercizi, metti }) {
  const riposo = d.kind === "rest", ex = d.exercises ?? [], scelti = giorniDi(d), nel = ex.findIndex((_, i) => e.dettaglio === `${n}-${i}`), via = () => metti({ dettaglio: null });
  const presa = (k, si) => { const x = new Set(e.presi); if (si) x.add(k); else x.delete(k); metti({ presi: x }); };
  // Spunte e nota aperta sono posizioni: quando le righe cambiano posto seguono il loro esercizio. `dove(i)` dà il posto nuovo, null se non c'è più.
  const seguono = (dove) => { const k = (x) => { if (!x) return x; const [g, i] = x.split("-").map(Number); if (g !== n) return x; const j = dove(i); return j === null ? null : `${n}-${j}`; }; metti({ presi: new Set([...e.presi].map(k).filter(Boolean)), dettaglio: k(e.dettaglio) }); };
  const sposta = (i, di) => { if (!ex[i + di]) return; esercizi(n, (l) => { [l[i], l[i + di]] = [l[i + di], l[i]]; }); seguono((x) => (x === i ? i + di : x === i + di ? i : x)); };
  const togli = (i) => { esercizi(n, (l) => l.splice(i, 1)); seguono((x) => (x === i ? null : x > i ? x - 1 : x)); };
  const riga = (x, i) => {
    const k = `${n}-${i}`, nome = s(x.name ?? ""), segnata = !!x.note || Array.isArray(x.weeks) || Array.isArray(x.set_list);
    return html`<div class="riga-scheda" role="row" key=${i}><div role="cell" class="nome"><${Spunta} muta titolo=${`${s("Seleziona per la modifica in blocco")}: ${nome}`} acceso=${e.presi.has(k)} cambia=${(si) => presa(k, si)} /><span title=${nome}>${nome}</span>
        <button type="button" class=${"tasto-icona" + (segnata ? "" : " tenue")} title=${s("Nota e settimane")} aria-label=${f("Nota e settimane di %@", nome)} aria-expanded=${e.dettaglio === k} onClick=${() => metti({ dettaglio: e.dettaglio === k ? null : k })}><${Icona} nome=${segnata ? "note" : "nota-vuota"} lato=${18} /></button></div>
      ${COLONNE.map(([c, t]) => html`<div role="cell" key=${c}><${Cella} aria-label=${`${s(t)}, ${nome}`} cifre=${c === "load_kg" ? 2 : 0} massimo=${MASSIMI[c]} segna=${segna} dove=${[e.aperta, x.exercise_id, x.name]} valore=${c === "load_kg" ? x[c] : x[c] ?? 0} cambia=${(v) => esercizio(n, i, c, v)} /></div>`)}
      <div role="cell" class="mosse"><button type="button" class="tasto-icona" aria-label=${f("Sposta su %@", nome)} disabled=${i === 0} onClick=${() => sposta(i, -1)}><${Icona} nome="su" lato=${21} /></button><button type="button" class="tasto-icona" aria-label=${f("Sposta giù %@", nome)} disabled=${i === ex.length - 1} onClick=${() => sposta(i, 1)}><${Icona} nome="giu" lato=${21} /></button>
        <button type="button" class="tasto-icona pericolo" aria-label=${f("Togli %@", nome)} onClick=${() => togli(i)}><${Icona} nome="meno-tondo" lato=${17} /></button></div></div>`;
  };
  return html`<section class="scheda-giorno"><${Apribile} sotto aperto=${e.giorno === n ? n + 1 : null} titolo="Aggiungi un esercizio" chiudi=${() => metti({ giorno: null })} pannello=${() => html`<${ScegliEsercizio} chiudi=${() => metti({ giorno: null })} scegli=${(x) => { esercizi(n, (l) => l.push({ exercise_id: x.id, name: x.name, sets: 3, reps_min: 8, reps_max: 12, rir: 2, rest_s: 120 })); metti({ giorno: null }); }} />`}>
      <div class="testa"><input type="text" class="nome-giorno" aria-label=${s("Nome del giorno")} placeholder=${s("Nome del giorno")} value=${d.name ?? ""} onInput=${(k) => { const v = k.currentTarget.value; cambia((b) => { b.days[n].name = v; }); }} />
        ${!riposo && html`<small>${f("%lld serie", ex.reduce((t, x) => t + (x.sets ?? 0), 0))}</small><${Tasto} icona="plus" aria-expanded=${e.giorno === n} onClick=${() => metti({ giorno: e.giorno === n ? null : n })}>Esercizio<//>`}
        <button type="button" class="tasto normale pericolo cestino-giorno" title=${s("Elimina il giorno")} aria-label=${`${s("Elimina il giorno")}: ${s(d.name ?? "")}`} onClick=${() => { cambia((b) => b.days.splice(n, 1)); const k = senzaGiorno(n); metti({ presi: new Set([...e.presi].map(k).filter(Boolean)), dettaglio: k(e.dettaglio), giorno: null }); }}><${Icona} nome="trash" lato=${17} /></button></div><//>
    ${!riposo && html`<div class="giorni-seduta" role="group" aria-label=${s("Giorni della settimana")}><small>${s("Giorni, se vuoi")}</small>${GIORNI.map((g, i) => html`<${Gettone} key=${g} su=${scelti.includes(i + 1)} aria-label=${s(g)} title=${s(g)} onClick=${() => cambia((b) => { b.days[n].weekdays = scelti.includes(i + 1) ? scelti.filter((x) => x !== i + 1) : [...scelti, i + 1].sort(); })}>${iniziali[i]}<//>`)}</div>`}
    ${riposo ? html`<small>${s("Giorno di riposo")}</small>` : !ex.length ? html`<small>${s("Nessun esercizio. Aggiungine uno con «Esercizio».")}</small>` : html`<${Apribile} sotto aperto=${nel >= 0 ? e.dettaglio : null} titolo="Nota e settimane" chiudi=${via} pannello=${() => ex[nel] && html`<${DettaglioEsercizio} p=${e.bozza} x=${ex[nel]} cambia=${(k, v) => esercizio(n, nel, k, v)} chiudi=${via} />`}>
      <div class="tabella-scheda" role="table" aria-label=${s(d.name ?? "")}><div class="riga-scheda nomi-colonne" role="row"><small role="columnheader">${s("Esercizio")}</small>${COLONNE.map(([c, t]) => html`<small role="columnheader" key=${c}>${s(t)}</small>`)}<small role="columnheader" /></div>${ex.map(riga)}</div><//>`}</section>`;
}
/** Tolto il giorno `n`, dove va una spunta o una nota «giorno-riga»: quelle di dopo salgono di uno, le sue spariscono. */
export const senzaGiorno = (n) => (x) => { if (!x) return null; const [g, i] = x.split("-").map(Number); return g === n ? null : `${g > n ? g - 1 : g}-${i}`; };
/** Nota e settimane di un esercizio: si apre sotto la tabella del giorno. */
const DettaglioEsercizio = ({ p, x, cambia, chiudi }) => html`<div class="dettaglio-scheda"><h3>${s(x.name ?? "")}</h3>
  <${Testo} righe=${1} segno="Nota: presa, tempo, variante" aria-label=${s("Nota: presa, tempo, variante")} maxlength="200" valore=${x.note ?? ""} cambia=${(v) => cambia("note", v.slice(0, 200) || null)} />
  <${TabellaSettimane} schema=${p.rep_scheme ?? "fixed"} scarico=${!!p.deload} x=${x} altro=${altriArgomenti(p, x)} />
  ${Array.isArray(x.weeks) && html`<div><${Tasto} onClick=${() => cambia("weeks", null)}>Togli i valori delle settimane<//></div>`}
  ${Array.isArray(x.set_list) && html`<small>${s("Ogni serie ha il suo obiettivo: cambiando serie, ripetizioni o RIR diventano tutte uguali.")}</small>`}
  <${Comandi}><${Tasto} onClick=${chiudi}>Chiudi<//><//></div>`;
const BLOCCO = [["sets", "Serie"], ["reps_min", "Ripetizioni minime"], ["reps_max", "Ripetizioni massime"], ["rir", "RIR"], ["rest_s", "Pausa (s)"], ["carico", "Carico: aggiungi o togli (kg)"]];
function InBlocco({ quanti, applica, chiudi }) {
  const [v, set] = useState({}), male = (k) => fuori(v[k], MASSIMI[k], k === "carico" ? -1000 : 0) ?? (k === "carico" ? null : spezzato(v[k])), num = (k) => numero(v[k]);
  return html`<form class="in-blocco" onSubmit=${(k) => { k.preventDefault(); if (!BLOCCO.some(([c]) => male(c))) applica(Object.fromEntries(BLOCCO.map(([c]) => [c, num(c)]))); }}><h3>${s("Modifica in blocco")}</h3><small>${f("Vale per %lld esercizi. I campi vuoti restano com'erano.", quanti)}</small>
    <${Modulo}>${BLOCCO.map(([k, t]) => html`<${Campo} key=${k} titolo=${t}><${Testo} inputmode="decimal" aria-label=${s(t)} aria-invalid=${male(k)} valore=${v[k]} cambia=${(x) => set({ ...v, [k]: x })} /><//>`)}<//>
    <${Comandi}><${Tasto} onClick=${chiudi}>Annulla<//><button type="submit" class="tasto primario" disabled=${BLOCCO.some(([c]) => male(c))}>${s("Applica")}</button><//></form>`;
}
