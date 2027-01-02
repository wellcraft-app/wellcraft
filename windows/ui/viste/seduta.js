// La seduta in corso (mac/App/MacWorkout.swift · MacWorkoutView, MacWorkoutSummary; apple/App/TrainingFocus.swift · TAFocusView).
import { html, useEffect, useLayoutEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, erroreDi, leggi, prova, scrivi, aggiorna, revisione } from "../nucleo.js";
import { s, f, motivo } from "../lingua.js";
import { n } from "../formati.js";
import { nav, ritorno } from "../nav.js";
import { Icona, Tasto, Testo, Segmenti, Apribile, Comandi, useBozza, useLarga } from "../componenti.js";
import { Testata, TastoTestata, MenuTestata } from "../bacheca.js";
import { offri } from "../annulla.js";
import { scorri, useCambio, useTrapasso } from "../movimento.js";
import { impostazioniAllenamento } from "./timer.js";
import { Chiede, esporta } from "./schede-strumenti.js";
import { Esercizio } from "./seduta-esercizio.js";
import { ImpostazioniSeduta, PalestraSeduta, SceltaEsercizi, Legenda } from "./seduta-pannelli.js";
import { recupero, useBattito, RecuperoTestata, BandaRecupero, DockRecupero } from "./seduta-recupero.js";
import { COME, DOMANDA, num, minuti, eserciziDi, prossima, rilascia, ripetuti, conteggi, rigaCambio, chiudiSeduta, campi, NON_SALVATO, comeAndata, dettoRir, RIR_TASTI } from "./seduta-dati.js";
import { Proposta, chiaviDi, sguardo, useProposte } from "./seduta-proposte.js";

const Vuota = ({ children }) => html`<div class="foglio semplice pagina-divisa area-training"><${Testata} area="training" titolo="Seduta" indietro=${ritorno("trainWorkout")} />${children}</div>`;
export function Seduta() {
  const w = get("training.workout.active"), [fine, setFine] = useState(null), chiude = useRef(false), andata = useRef(false);   // `chiude`: la seduta si sta salvando, il riepilogo arriva fra poco
  useEffect(() => { recupero.riprendiSalvato(); }, [revisione]);   // una volta letto non si rilegge: serve se la prima lettura non è riuscita
  // Chiusa o scartata la seduta, «Seduta» non ha più niente da mostrare. Una lettura non riuscita dà `null` anche lei, ma la seduta c'è ancora: i numeri scritti restano, e la pagina dice l'errore con «Riprova» (guardia.js).
  useEffect(() => { const nessuna = w === null && !erroreDi("training.workout.active"), via = nessuna && !fine && !chiude.current; if (nessuna) campi.restano([]); if (via && !andata.current) nav.arriva("trainHome"); andata.current = via; });
  // Il riepilogo prende il posto della seduta appena chiusa.
  if (fine) return html`<${Vuota}><div class="scorre-seduta"><${Riepilogo} w=${fine.seduta} nota=${fine.nota} chiudi=${() => nav.mostra("trainHome")} /></div><//>`;
  return w ? html`<${InCorso} key=${w.id} w=${w} chiude=${chiude} finita=${setFine} />` : html`<${Vuota} />`;
}

function InCorso({ w, chiude, finita }) {
  const imp = impostazioniAllenamento(), lista = eserciziDi(w, imp.rir_default), wid = w.id, [rif, larga] = useLarga(), stretta = larga > 0 && larga < 1120, scorre = useRef();
  const [sopra, setSopra] = useState(null), [pann, setPann] = useState(null), [chiede, setChiede] = useState(null), [aggiunge, setAggiunge] = useState(false), [legenda, setLegenda] = useState(false), [concentra, setConcentra] = useState(false);
  const [corrente, setCorrente] = useState(null), [ignote, setIgnote] = useState(() => new Set()), [guarda, setGuarda] = useState(null), proposte = useProposte(lista), [guasto, setGuasto] = useState(null), [salva, setSalva] = useState(false), giro = useRef(0);   // `salva`: «Termina» sta salvando
  useEffect(() => campi.restano((w.exercises ?? []).flatMap((e) => (e.sets ?? []).map((x) => x.id))), [w]);
  const scelte = useRef(new Map()).current, fatte = useRef(); useCambio(fatte, w.sets_done ?? 0);
  const aperto = (e) => e.serie.some((x) => !x.fatta), ora = lista.find((e) => e.id === corrente && aperto(e)) ?? lista.find(aperto) ?? lista.at(-1), base = ora?.recupero ?? imp.rest_default, poi = prossima(lista, ora?.id), testo = prossima(lista, ora?.id, null, false);

  // ── Serie
  const rirVisto = (x, e) => x.rir ?? (x.calda || x.fatta || ignote.has(x.id) ? null : x.miraRir ?? e?.rir);
  const nonIndicata = (id, si) => setIgnote((v) => { const k = new Set(v); if (si) k.add(id); else k.delete(id); return k; });
  // La riserva scelta nella tabella vale subito: una spunta data prima che la pagina si ridisegni non deve scrivere quella prevista.
  const scegliRir = async (x, v) => {
    const mia = { v }; scelte.set(x.id, mia); nonIndicata(x.id, v === null); const r = await scrivi("training.set.update", { id: x.id, rir: v }); if (r && v !== null) proponi(x);
    const via = () => { if (scelte.get(x.id) === mia) scelte.delete(x.id); }; if (r) setTimeout(via, 300); else via();
  };
  /** Falso se non si è salvata: il motivo resta sotto la testata, con «Riprova». */
  const segnaUna = async (x, e, si, riprova) => {
    if (si && !(await campi.salva(x.id))) { setGuasto({ testo: s(NON_SALVATO), riprova }); return false; }   // si segna fatta con i numeri che si vedono
    const scelta = scelte.get(x.id), rir = scelta ? scelta.v : rirVisto(x, e), r = await prova("training.set.update", { id: x.id, done: si, ...(si && x.rir == null && !x.calda && rir != null ? { rir } : {}) });
    if (!r.ok) { setGuasto({ testo: r.error.message, riprova }); aggiorna(); return false; } setGuasto(null); return true;
  };
  /** Dopo una serie fatta, o appena se ne scrive la riserva: il carico delle prossime, da accettare. */
  const proponi = (x) => proposte.proponi(x);
  /** Che cosa viene dopo e quanto recuperare lo decide il nucleo. */
  const dopo = async (x, e) => {
    const mio = giro.current; proponi(x); const r = await leggi("training.workout.after_set", { set_id: x.id }); if (!r) return;
    // Fatta una serie la seduta prosegue da qui; se intanto si è passati a guardarne un altro, si resta lì.
    const q = r.next?.exercise_id ?? null; setCorrente(q ?? e?.id); setGuarda((g) => (g === guarda ? null : g));
    const testo = prossima(eserciziDi(await leggi("training.workout.active"), imp.rir_default), q, x.id, false);
    if (mio === giro.current) recupero.dopoSerie(r.rest_s ?? e?.recupero ?? 0, imp.auto_rest, testo);   // se intanto la seduta è finita, il recupero non riparte
  };
  /** La seduta è finita, scartata o azzerata: via il recupero, anche quello che una risposta in arrivo farebbe partire. */
  const ferma = () => { giro.current++; recupero.salta(); };
  const segna = async (x, e, si) => { if (await segnaUna(x, e, si, () => segna(x, e, si)) && si) dopo(x, e); };
  /** Tutte le serie da fare, con un recupero solo; se sono già fatte, tornano da fare. */
  const tutte = async (e) => { const da = e.serie.filter((x) => !x.fatta), l = da.length ? da : e.serie; for (const x of l) if (!(await segnaUna(x, e, da.length > 0, () => tutte(e)))) return; if (da.length) dopo(da.at(-1), e); };

  // ── Riquadri. Quello di un esercizio lo segue se cambia posto e si chiude se non c'è più (lo stesso esercizio può comparire due volte).
  const chiavi = chiaviDi(lista);
  useEffect(() => { if (pann && !chiavi.includes(pann.a)) setPann(null); }, [chiavi.join()]);
  useLayoutEffect(() => { if (sopra) scorri(scorre.current, 0, "fade"); }, [sopra]);
  const via = () => setSopra(null), scarta = () => setChiede("scarta"), niente = () => setChiede(null);

  // ── Trascinare un esercizio su un altro, con gli eventi del puntatore (il trascinamento HTML5 non arriva nella finestra Tauri).
  const [presa, setPresa] = useState(null);
  const prendi = (ev, e) => {
    if (ev.button !== 0 || ripetuti(lista)) return; ev.preventDefault();
    const x0 = ev.clientX, y0 = ev.clientY; let su = false, meta = null;
    const muovi = (m) => {
      if (!su && Math.hypot(m.clientX - x0, m.clientY - y0) < 5) return; su = true;
      const c = document.elementFromPoint(m.clientX, m.clientY)?.closest("[data-esercizio]"); meta = c && +c.dataset.esercizio !== e.id ? +c.dataset.esercizio : null; setPresa({ nome: e.nome, x: m.clientX, y: m.clientY, meta });
    };
    const smetti = () => { removeEventListener("pointermove", muovi); removeEventListener("pointerup", posa); removeEventListener("pointercancel", smetti); removeEventListener("keydown", esc, true); setPresa(null); };
    const posa = () => { smetti(); const ids = su && meta != null && rilascia(lista, e.id, meta); if (ids) scrivi("training.workout.reorder_exercises", { workout_id: wid, exercise_ids: ids }); };
    const esc = (k) => { if (k.key === "Escape") { k.preventDefault(); k.stopPropagation(); smetti(); } };
    addEventListener("pointermove", muovi); addEventListener("pointerup", posa); addEventListener("pointercancel", smetti); addEventListener("keydown", esc, true);
  };

  // ── Testata: lo stesso ordine del telefono
  const parola = (t) => (stretta ? "" : t), solo = stretta ? " solo-icona" : "", pausa = !!w.paused, dettoPausa = s(pausa ? "Riprendi la seduta" : "Metti in pausa la seduta");
  const comando = (icona, lato, classe, detto, t, fai, altro = {}) => html`<${TastoTestata} icona=${icona} lato=${lato} class=${"sulla-testata" + classe + solo} aria-label=${detto} title=${detto} onClick=${fai} ...${altro}>${parola(t)}<//>`;
  const coda = html`<${RecuperoTestata} base=${base} testo=${testo} />${comando("timer", 22, " senza-fondo", s("Timer"), "Timer", () => nav.mostra("trainIntervals"))}
    ${comando(pausa ? "play" : "pausa-piena", 19, "", dettoPausa, pausa ? "Riprendi" : "Pausa", () => scrivi(pausa ? "training.workout.resume" : "training.workout.pause", { id: wid }))}
    <${MenuTestata} icona="dots" testo=${parola("Altro")} etichetta="Altro" classe=${"sulla-testata" + solo} voci=${[{ testo: "Vista concentrata", fai: () => { setGuarda(null); setConcentra(true); } }, null, { testo: "Rinomina la seduta", fai: () => setSopra("rename") }, { testo: "Impostazioni allenamento", fai: () => setSopra("settings") }, { testo: "Palestra", fai: () => setSopra("gym") }, null,
      { testo: "Esporta in CSV", fai: () => esporta("training.export.history", { id: wid, format: "csv" }) }, { testo: "Esporta in JSON", fai: () => esporta("training.export.history", { id: wid, format: "json" }) }, null, { testo: "Azzera la seduta…", fai: () => setChiede("azzera") }]} />
    ${comando("trash", 22, " butta-seduta", s("Scarta la seduta"), "Scarta", scarta)}${comando("fatto", 17, " principale termina-seduta", s("Termina la seduta"), "Termina", () => setSopra("finish"), { "aria-expanded": sopra === "finish" })}`;
  const titoloSopra = { finish: "Termina la seduta", rename: "Nome della seduta", settings: "Impostazioni allenamento", gym: "Palestra" }[sopra] ?? "";
  const pannelloSopra = (x) => (x.id === "finish" ? html`<${Termina} w=${w} chiude=${chiude} chiudi=${via} scarta=${scarta} va=${salva} setVa=${setSalva} finita=${(r) => { ferma(); finita(r); }} />` : x.id === "rename" ? html`<${Rinomina} w=${w} chiudi=${via} />` : x.id === "settings" ? html`<${ImpostazioniSeduta} chiudi=${via} />` : html`<${PalestraSeduta} w=${w} chiudi=${via} />`);
  const chiudiSotto = () => { setAggiunge(false); setLegenda(false); };

  // Mentre si termina è ferma tutta la seduta: un numero scritto adesso resterebbe fuori. Se non si salva, torna come prima.
  return html`<div class="foglio semplice pagina-divisa pagina-allenamento area-training" ref=${rif} inert=${salva}><${Testata} area="training" titolo="Seduta" indietro=${ritorno("trainWorkout")} coda=${coda} />
    <div class="corpo-seduta"><div class="sotto-seduta" inert=${concentra}>
      <div class="nome-seduta"><h2 class="grande">${s(w.name ?? "")}</h2><${Cronometro} w=${w} /><span class="spazio" /><small class="cifre" ref=${fatte}>${f("%lld / %lld serie · %@ kg", w.sets_done ?? 0, w.sets_total ?? 0, n(w.volume_kg ?? 0, 0))}</small></div>
      ${!concentra && html`<${Proposta} proposte=${proposte} chiave=${proposte.ultima} classe="avviso-seduta" />`}
      ${guasto && html`<${Guasta} guasto=${guasto} />`}${recupero.fine != null && html`<${BandaRecupero} />`}
      <div class="scorre-seduta" ref=${scorre}><div class="pagina-serie">
        <div class=${"sopra-seduta " + (sopra ?? "")}><${Apribile} sotto aperto=${sopra && { id: sopra }} titolo=${titoloSopra} chiudi=${via} pannello=${pannelloSopra} /></div>
        <div class="esercizi-seduta">${lista.map((e, i) => html`<div key=${chiavi[i]} class=${presa?.meta === e.id ? "meta" : ""}><${Esercizio} w=${w} e=${e} lista=${lista} nascondi=${imp.hide_warm_done} pannello=${pann?.a === chiavi[i] ? pann : null} apri=${(che, t) => setPann(che && { a: chiavi[i], che, testo: t })} azioni=${{ segna, tutte, proponi, rirVisto, scegliRir }} presa=${prendi} /></div>`)}</div>
        <${Apribile} sotto aperto=${aggiunge ? { id: "aggiungi" } : legenda ? { id: "legenda" } : null} titolo=${aggiunge ? "Aggiungi esercizi" : "Come si legge"} chiudi=${chiudiSotto} pannello=${(x) => (x.id === "aggiungi"
          ? html`<div class="modulo-seduta"><${SceltaEsercizi} titolo="Aggiungi esercizi" piu alto=${560} escludi=${new Set(lista.map((e) => e.id))} annulla=${chiudiSotto} prendi=${async (ids) => { if (!ids.length || await scrivi("training.workout.add_exercises", { workout_id: wid, exercise_ids: ids, sets: 3 })) chiudiSotto(); }} /><${Comandi}><${Tasto} onClick=${chiudiSotto}>Annulla<//><//></div>`
          : html`<div class="come-si-legge"><header><b>${s("Come si legge")}</b><${Tasto} onClick=${chiudiSotto}>Chiudi<//></header><${Legenda} /></div>`)}>
          <div class="fondo-seduta"><${Tasto} icona="plus" aria-expanded=${aggiunge} onClick=${() => { setLegenda(false); setAggiunge(true); }}>Aggiungi esercizi<//><${Tasto} tipo="collega" aria-expanded=${legenda} onClick=${() => { setAggiunge(false); setLegenda(!legenda); }}>Come si legge<//></div><//></div></div></div>
      ${concentra && html`<div class="posto-concentrata"><${Concentrata} v=${sguardo(lista, ora, guarda)} vai=${setGuarda} base=${base} poi=${poi} testo=${testo} fatta=${(x, e) => segna(x, e, true)} chiudi=${() => { setConcentra(false); setGuarda(null); }} guasto=${guasto} proposte=${proposte} rirVisto=${rirVisto} nonIndicata=${nonIndicata} /></div>`}</div>
    ${presa && html`<div class="nome-in-mano" style=${{ transform: `translate(${presa.x + 10}px, ${presa.y - 14}px)` }}>${presa.nome}</div>`}
    ${chiede === "azzera" && html`<${Chiede} titolo="Azzerare la seduta?" testo="Le serie spuntate tornano da fare e il tempo riparte da zero. Esercizi e carichi restano." chiudi=${niente} voci=${[["Annulla", niente], ["Azzera", async () => { niente(); if (await scrivi("training.workout.reset", { id: wid })) { ferma(); proposte.vuota(); } }, "pericolo"]]} />`}
    ${chiede === "scarta" && html`<${Chiede} titolo="Scartare la seduta?" testo="La seduta e le serie scritte finora si cancellano e non si possono recuperare." chiudi=${niente} colonna voci=${[["Scarta la seduta", async () => { niente(); if (await scrivi("training.workout.discard", { id: wid })) ferma(); }, "pericolo"], ["Annulla", niente]]} />`}</div>`;
}
const Guasta = ({ guasto }) => html`<div class="guasto-serie" role="alert"><span><b>${s("La serie non è stata salvata")}</b><small>${guasto.testo}</small></span><button type="button" class="secondario" onClick=${guasto.riprova}>${s("Riprova")}</button></div>`;

/** Il tempo lo dà il nucleo (`elapsed_s`); qui si aggiunge quello passato da quando ha risposto. */
function Cronometro({ w }) {
  useBattito(); const [da, set] = useState(() => ({ s: w.elapsed_s ?? 0, t: performance.now() })), pausa = !!w.paused;
  useEffect(() => { let vivo = true; leggi("training.workout.active").then((x) => vivo && x && set({ s: x.elapsed_s ?? 0, t: performance.now() })); return () => { vivo = false; }; }, [pausa, w.started_at, w.paused_s]);
  return html`<span class="tempo-seduta cifre" role="timer">${minuti(pausa ? w.elapsed_s : da.s + (performance.now() - da.t) / 1000) + (pausa ? s(" · in pausa") : "")}</span>`;
}

function Rinomina({ w, chiudi }) {
  const [t, set] = useState(w.name ?? ""); useBozza(t); const salva = async () => { if (await scrivi("training.workout.rename", { id: w.id, name: t })) chiudi(); };
  return html`<div class="riquadro-seduta" onKeyDown=${(e) => e.key === "Enter" && e.target.tagName === "INPUT" && salva()}><b class="testa">${s("Nome della seduta")}</b><${Testo} valore=${t} cambia=${set} segno="Nome" aria-label=${s("Nome della seduta")} /><${Comandi}><${Tasto} onClick=${chiudi}>Annulla<//><${Tasto} tipo="primario" onClick=${salva}>Salva<//><//></div>`;
}
function Termina({ w, chiude, chiudi, scarta, finita, va, setVa }) {
  // `null`: non toccato qui. Si vede, e resta, ciò che c'è nell'archivio, anche se lo cambia un'altra finestra.
  const [b, set] = useState({ come: null, nota: null, tieni: null }), come = b.come ?? w.feel ?? "", nota = b.nota ?? w.note ?? "", tocca = (k, v, era) => set((x) => ({ ...x, [k]: v === (era ?? "") ? null : v })), [errore, setErrore] = useState(null), p = get("training.workout.plan_changes", { workout_id: w.id }), righe = p?.plan != null ? (p.changes ?? []).map(rigaCambio) : []; useBozza(b);
  const salva = async () => {
    if (va) return; setVa(true); if (!(await campi.salva())) { setVa(false); return setErrore(s(NON_SALVATO)); } chiude.current = true; const r = await chiudiSeduta(w, b, p?.plan); chiude.current = false; setVa(false);
    if (!r.ok) return setErrore(r.perche);
    if (r.items) offri(s("Scheda"), () => scrivi("trash.flip", { items: r.items, to: "before" }), "Scheda aggiornata");
    chiudi(); finita(r);
  };
  if (!w.sets_done) return html`<div class="riquadro-seduta"><b class="testa">${s("Termina la seduta")}</b><p>${conteggi(w)}</p><${Comandi}><${Tasto} onClick=${chiudi}>Annulla<//><${Tasto} pericolo onClick=${scarta}>Scarta la seduta…<//><//></div>`;
  return html`<div class="riquadro-seduta"><b class="testa">${s("Termina la seduta")}</b><p>${conteggi(w)}</p><div><${Segmenti} nome="Com’è andata?" voci=${COME} scelta=${come} cambia=${(v) => tocca("come", v === come ? "" : v, w.feel)} /></div>
    <${Testo} valore=${nota} cambia=${(v) => tocca("nota", v, w.note)} righe=${2} segno="Nota sulla seduta" aria-label=${s("Nota sulla seduta")} />
    ${righe.length > 0 && html`<div class="domanda-scheda"><b>${s(DOMANDA)}</b>${righe.map((r, i) => html`<p key=${i}>${r}</p>`)}<div><${Segmenti} nome=${DOMANDA} voci=${[[false, "No"], [true, "Sì"]]} scelta=${b.tieni} cambia=${(v) => set({ ...b, tieni: v })} /></div><small>${s("Senza una risposta la scheda resta com’è.")}</small></div>`}
    <small>${s("I carichi della scheda si aggiornano con la progressione.")}</small>${errore && html`<p class="errore" role="alert">${f("La seduta non è stata salvata: %@", errore)}</p>`}
    <${Comandi}><${Tasto} onClick=${chiudi}>Annulla<//><${Tasto} tipo="primario" disabled=${va} onClick=${salva}>Termina e salva<//><//></div>`;
}
function Riepilogo({ w, nota, chiudi }) {
  const [copiato, setCopiato] = useState(false), riga = `${s(w.name ?? "")} · ${minuti(w.duration_s)} · ${f("%lld serie", w.sets_done ?? 0)} · ${n(w.volume_kg ?? 0, 0)} kg`;
  const condividi = async () => { try { await navigator.clipboard.writeText(riga); setCopiato(true); setTimeout(() => setCopiato(false), 2500); } catch { /* gli appunti non sono disponibili */ } };
  return html`<div class="riepilogo-seduta"><h2 class="grande">${s("Seduta salvata")}</h2><small class="cifre">${riga}</small>${w.records?.length > 0 && html`<h3>${s("Record")}</h3>${w.records.map((r, i) => html`<small key=${i} class="cifre">${f("%@: massimale stimato %@ kg", s(r.name ?? ""), n(r.estimated_1rm, 1))}</small>`)}`}
    ${w.load_changes?.length > 0 && html`<h3>${s("Carichi della scheda")}</h3>${w.load_changes.map((c, i) => html`<small key=${i} class="cifre">${c.from_kg == null ? "—" : n(c.from_kg, 1)} → ${n(c.to_kg, 1)} kg · ${motivo(c.reason)}</small>`)}`}${nota && html`<p>${nota}</p>`}
    <footer class="comandi"><${Tasto} icona="share" onClick=${condividi}>${copiato ? "Copiato" : "Condividi il riepilogo"}<//><span class="spazio" /><${Tasto} tipo="primario" onClick=${chiudi}>Chiudi<//></footer></div>`;
}

/** Una serie alla volta, grande. Lo schermo resta acceso. `v`: l'esercizio che si guarda, con le frecce per gli altri (`seduta-proposte.js`). */
function Concentrata({ v, vai, base, poi, testo, fatta, chiudi, guasto, proposte, rirVisto, nonIndicata }) {
  const d = useRef(), corpo = useRef(), e = v.e, x = e?.serie.find((y) => !y.fatta), conto = useRef(new Map()).current, scelta = useRef(null), frecce = useRef(null), voli = useRef(new Map()).current;
  useTrapasso(() => corpo.current, v.chiave ?? "", "swap", { sfuma: ":scope > *" });
  // Le pressioni rapide si sommano, anche se la prima non è ancora tornata dal nucleo: un conto per ogni serie e campo.
  // Il numero rimasto scritto nella tabella se ne va solo quando questo è salvato, e se intanto non se ne è scritto un altro.
  const premi = (k, ora, di, altro) => {
    const chi = `${x.id}/${k}`, n = Math.max(0, (conto.get(chi)?.v ?? ora) + di), mio = { v: n }, testo = campi.rimasto(x.id, k); conto.set(chi, mio);
    const mia = (async () => {
      const r = await scrivi("training.set.update", { id: x.id, [k]: n, ...altro }); if (r) { if (testo !== null) campi.salvato(x.id, k, testo); proposte.cambiata(x); }
      if (voli.get(chi) === mia) voli.delete(chi); setTimeout(() => { if (conto.get(chi) === mio) conto.delete(chi); }, 300); return !!r;
    })(); voli.set(chi, mia);
  };
  // Aspetta l'ultima pressione di ogni campo: il numero che sostituisce non deve tornare, e se non si salva la serie non si segna (il perché lo dice già `scrivi`).
  const segna = async () => { const y = x.rir == null && scelta.current?.id === x.id ? { ...x, rir: scelta.current.rir } : x, mie = [...voli].filter(([chi]) => chi.startsWith(`${x.id}/`)).map(([, v]) => v);
    if (!mie.length || (await Promise.all(mie)).every(Boolean)) fatta(y, e); };
  // La riserva scelta vale subito: «Serie fatta» premuto prima che la pagina si ridisegni non deve scrivere quella prevista.
  const riserva = async (n) => {
    const mia = (scelta.current = { id: x.id, rir: n }); nonIndicata(x.id, false); const r = await scrivi("training.set.update", { id: x.id, rir: n }); if (r) proposte.proponi(x);
    if (!r && scelta.current === mia) scelta.current = null; setTimeout(() => { if (scelta.current === mia) scelta.current = null; }, 300);
  };
  const gira = (verso) => verso && vai(verso()); frecce.current = (k) => {
    const verso = { ArrowLeft: v.prima, ArrowRight: v.dopo }[k.key]; if (verso === undefined || k.defaultPrevented || k.ctrlKey || k.altKey || k.metaKey || k.shiftKey || k.target?.closest?.("input, textarea, select, [contenteditable], [role=menu], [role=radiogroup], [role=tablist], dialog, .assistente")) return;
    k.preventDefault(); gira(verso);
  };
  useEffect(() => { const t = (k) => frecce.current(k); addEventListener("keydown", t); return () => removeEventListener("keydown", t); }, []);
  useEffect(() => {
    let blocco = null, vivo = true; const chiedi = () => { if (document.visibilityState === "visible") navigator.wakeLock?.request("screen").then((b) => { if (vivo) blocco = b; else b.release(); }, () => {}); };
    chiedi(); document.addEventListener("visibilitychange", chiedi); d.current?.focus({ preventScroll: true }); return () => { vivo = false; document.removeEventListener("visibilitychange", chiedi); blocco?.release(); };
  }, []);
  const passo = (valore, meno, piu, nome, fai) => html`<div class="passo-grande"><button type="button" class="secondario" aria-label=${f("Meno, %@", s(nome))} onClick=${() => fai(-1)}>${meno}</button><b class="cifre">${valore}</b><button type="button" class="secondario" aria-label=${f("Più, %@", s(nome))} onClick=${() => fai(1)}>${piu}</button></div>`;
  const dove = v.posto < 0 ? s("Seduta completa") : f("Esercizio %lld di %lld", v.posto + 1, v.quanti), rir = x && !x.calda ? rirVisto(x, e) : null, accesa = rir == null ? null : Math.min(Math.max(0, rir), RIR_TASTI);
  // In fondo la freccia si spegne ma tiene la tastiera: `disabled` la farebbe cadere sulla pagina.
  const freccia = (icona, nome, verso) => html`<button type="button" title=${s(nome)} aria-label=${`${s(nome)}, ${dove}`} aria-disabled=${!verso} onClick=${() => gira(verso)}><${Icona} nome=${icona} lato=${19} /></button>`;
  const finale = (t, fai) => html`<button type="button" class="grosso-seduta" onClick=${fai}>${s(t)}</button>`;
  return html`<section class="concentrata" ref=${d} tabindex="-1" aria-label=${s("Vista concentrata")} onKeyDown=${(k) => { if (k.key === "Escape" && !k.defaultPrevented) { k.preventDefault(); k.stopPropagation(); chiudi(); } }}><header><small>${s("Vista concentrata")}</small><span class="spazio" />
      ${v.quanti > 1 && html`<span class="frecce-concentrata">${freccia("left", "Esercizio precedente", v.prima)}${freccia("right", "Esercizio successivo", v.dopo)}</span>`}<button type="button" class="tondo-seduta" title=${s("Esci dalla vista concentrata")} aria-label=${s("Esci dalla vista concentrata")} onClick=${chiudi}><${Icona} nome="x" lato=${21} /></button></header>
    <div class="corpo-concentrata" ref=${corpo}><div class="visto-concentrata" key=${v.chiave ?? ""}><div class="centro-concentrata">${x ? html`<h2>${e.nome}</h2><p>${(x.calda ? s("Riscaldamento") : f("Serie %@ di %lld", x.nome, e.lavoro.length)) + (e.insieme ? f(" · superserie %@", e.insieme) : "")}</p>
      ${passo(x.kg != null ? `${num(x.kg)} kg` : s("Peso"), "−2,5", "+2,5", "Peso", (di) => premi("load_kg", x.kg ?? e.propostoKg ?? 0, di * 2.5, { propagate: true }))}<small>${s("Cambiando i kg cambiano anche le serie dopo, non fatte, che avevano lo stesso carico.")}</small>
      ${passo(f("%lld rip.", x.rip ?? 0), "−1", "+1", "Ripetizioni", (di) => premi("reps", x.rip ?? 0, di))}
      ${!x.calda && html`<div class="riserva-concentrata" role="group" aria-label=${s("In riserva")}><small>${s("In riserva")}</small>${Array.from({ length: RIR_TASTI + 1 }, (_, n) => html`<button type="button" key=${n} aria-pressed=${accesa === n} aria-label=${n === RIR_TASTI ? s("4 o più ripetizioni in riserva") : dettoRir(n)} onClick=${() => { if (n !== RIR_TASTI || (rir ?? 0) <= n) riserva(n); }}>${n === RIR_TASTI ? "4+" : n}</button>`)}</div>`}
      ${finale("Serie fatta", segna)}`
      : e ? html`<h2>${e.nome}</h2><p>${s("Tutte le serie fatte")}</p><div class="fatte-concentrata">${e.serie.map((y) => html`<p key=${y.id}><span>${y.calda ? s("Riscaldamento") : f("Serie %@", y.nome)}</span><span class="cifre">${comeAndata(y)}</span></p>`)}</div>${v.resta ? finale("Torna all’esercizio in corso", () => vai(null)) : finale("Torna alla seduta", chiudi)}`
      : html`<h2>${s("Seduta completa")}</h2>${finale("Torna alla seduta", chiudi)}`}</div>
      ${e && html`<div class="lato-concentrata"><${Proposta} proposte=${proposte} chiave=${v.chiave} classe="proposta-concentrata" /></div>`}</div></div>
    ${guasto && html`<${Guasta} guasto=${guasto} />`}<${DockRecupero} base=${base} poi=${poi} testo=${testo} /></section>`;
}
