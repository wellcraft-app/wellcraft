// La seduta in corso (mac/App/MacWorkout.swift · MacWorkoutView, MacWorkoutSummary; apple/App/TrainingFocus.swift · TAFocusView).
import { html, useEffect, useLayoutEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, leggi, calcola, prova, scrivi, aggiorna } from "../nucleo.js";
import { s, f, motivo } from "../lingua.js";
import { n } from "../formati.js";
import { nav, ritorno } from "../nav.js";
import { Icona, Tasto, Testo, Segmenti, Apribile, Comandi, useBozza, useLarga } from "../componenti.js";
import { Testata, TastoTestata, MenuTestata } from "../bacheca.js";
import { offri } from "../annulla.js";
import { scorri, useCambio } from "../movimento.js";
import { impostazioniAllenamento } from "./timer.js";
import { Chiede, esporta } from "./schede-strumenti.js";
import { Esercizio } from "./seduta-esercizio.js";
import { ImpostazioniSeduta, PalestraSeduta, SceltaEsercizi, Legenda } from "./seduta-pannelli.js";
import { recupero, useBattito, RecuperoTestata, BandaRecupero, DockRecupero } from "./seduta-recupero.js";
import { COME, DOMANDA, num, minuti, eserciziDi, prossima, testoAdatta, rilascia, conteggi, rigaCambio, chiudiSeduta } from "./seduta-dati.js";

const Vuota = ({ children }) => html`<div class="foglio semplice pagina-divisa area-training"><${Testata} area="training" titolo="Seduta" indietro=${ritorno("trainWorkout")} />${children}</div>`;
export function Seduta() {
  const w = get("training.workout.active"), [fine, setFine] = useState(null), chiude = useRef(false);   // `chiude`: la seduta si sta salvando, il riepilogo arriva fra poco
  useEffect(() => { recupero.riprendiSalvato(); }, []);
  // Chiusa o scartata la seduta, «Seduta» non ha più niente da mostrare.
  useEffect(() => { if (w === null && !fine && !chiude.current) nav.arriva("trainHome"); }, [w === null, !!fine]);
  // Il riepilogo prende il posto della seduta appena chiusa.
  if (fine) return html`<${Vuota}><div class="scorre-seduta"><${Riepilogo} w=${fine.seduta} nota=${fine.nota} chiudi=${() => nav.mostra("trainHome")} /></div><//>`;
  return w ? html`<${InCorso} key=${w.id} w=${w} chiude=${chiude} finita=${setFine} />` : html`<${Vuota} />`;
}

function InCorso({ w, chiude, finita }) {
  const imp = impostazioniAllenamento(), lista = eserciziDi(w, imp.rir_default), wid = w.id, [rif, larga] = useLarga(), stretta = larga > 0 && larga < 1120, scorre = useRef();
  const [sopra, setSopra] = useState(null), [pann, setPann] = useState(null), [chiede, setChiede] = useState(null), [aggiunge, setAggiunge] = useState(false), [legenda, setLegenda] = useState(false), [concentra, setConcentra] = useState(false);
  const [corrente, setCorrente] = useState(null), [ignote, setIgnote] = useState(() => new Set()), [proposta, setProposta] = useState(null), [applicate, setApplicate] = useState(null), [guasto, setGuasto] = useState(null);
  const fatte = useRef(); useCambio(fatte, w.sets_done ?? 0);
  const aperto = (e) => e.serie.some((x) => !x.fatta), ora = lista.find((e) => e.id === corrente && aperto(e)) ?? lista.find(aperto) ?? lista.at(-1), base = ora?.recupero ?? imp.rest_default, poi = prossima(lista, ora?.id), testo = prossima(lista, ora?.id, null, false);

  // ── Serie
  const rirVisto = (x, e) => x.rir ?? (x.calda || x.fatta || ignote.has(x.id) ? null : x.miraRir ?? e?.rir);
  const nonIndicata = (id, si) => setIgnote((v) => { const k = new Set(v); if (si) k.add(id); else k.delete(id); return k; });
  /** Falso se non si è salvata: il motivo resta sotto la testata, con «Riprova». */
  const segnaUna = async (x, e, si, riprova) => {
    const rir = rirVisto(x, e), r = await prova("training.set.update", { id: x.id, done: si, ...(si && x.rir == null && !x.calda && rir != null ? { rir } : {}) });
    if (!r.ok) { setGuasto({ testo: r.error.message, riprova }); aggiorna(); return false; } setGuasto(null); return true;
  };
  /** Dopo una serie fatta, o appena se ne scrive la riserva: il carico delle prossime, da accettare. */
  const proponi = async (x) => {
    setApplicate(null); const r = x.tipo === "working" ? await calcola("training.progression.adapt", { set_id: x.id, preview: true }) : null, a = r?.ok && r.data;
    setProposta(a && ["increase", "decrease"].includes(a.action) && a.changes?.length ? { testo: testoAdatta(a), cambi: a.changes } : null);
  };
  /** Che cosa viene dopo e quanto recuperare lo decide il nucleo. */
  const dopo = async (x, e) => {
    proponi(x); const r = await leggi("training.workout.after_set", { set_id: x.id }); if (!r) return;
    const q = r.next?.exercise_id ?? null; setCorrente(q ?? e?.id);
    recupero.dopoSerie(r.rest_s ?? e?.recupero ?? 0, imp.auto_rest, prossima(eserciziDi(await leggi("training.workout.active"), imp.rir_default), q, x.id, false));
  };
  const segna = async (x, e, si) => { if (await segnaUna(x, e, si, () => segna(x, e, si)) && si) dopo(x, e); };
  /** Tutte le serie da fare, con un recupero solo; se sono già fatte, tornano da fare. */
  const tutte = async (e) => { const da = e.serie.filter((x) => !x.fatta), l = da.length ? da : e.serie; for (const x of l) if (!(await segnaUna(x, e, da.length > 0, () => tutte(e)))) return; if (da.length) dopo(da.at(-1), e); };

  // ── Riquadri. Quello di un esercizio lo segue se cambia posto e si chiude se non c'è più (lo stesso esercizio può comparire due volte).
  const chiavi = lista.map((e, i) => `${e.id}/${lista.slice(0, i).filter((y) => y.id === e.id).length}`);
  useEffect(() => { if (pann && !chiavi.includes(pann.a)) setPann(null); }, [chiavi.join()]);
  useLayoutEffect(() => { if (sopra) scorri(scorre.current, 0, "fade"); }, [sopra]);
  const via = () => setSopra(null), scarta = () => setChiede("scarta"), niente = () => setChiede(null);

  // ── Trascinare un esercizio su un altro, con gli eventi del puntatore (il trascinamento HTML5 non arriva nella finestra Tauri).
  const [presa, setPresa] = useState(null);
  const prendi = (ev, e) => {
    if (ev.button !== 0) return; ev.preventDefault();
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
    <${MenuTestata} icona="dots" testo=${parola("Altro")} etichetta="Altro" classe=${"sulla-testata" + solo} voci=${[{ testo: "Vista concentrata", fai: () => setConcentra(true) }, null, { testo: "Rinomina la seduta", fai: () => setSopra("rename") }, { testo: "Impostazioni allenamento", fai: () => setSopra("settings") }, { testo: "Palestra", fai: () => setSopra("gym") }, null,
      { testo: "Esporta in CSV", fai: () => esporta("training.export.history", { id: wid, format: "csv" }) }, { testo: "Esporta in JSON", fai: () => esporta("training.export.history", { id: wid, format: "json" }) }, null, { testo: "Azzera la seduta…", fai: () => setChiede("azzera") }]} />
    ${comando("trash", 22, " butta-seduta", s("Scarta la seduta"), "Scarta", scarta)}${comando("fatto", 17, " principale termina-seduta", s("Termina la seduta"), "Termina", () => setSopra("finish"), { "aria-expanded": sopra === "finish" })}`;
  const titoloSopra = { finish: "Termina la seduta", rename: "Nome della seduta", settings: "Impostazioni allenamento", gym: "Palestra" }[sopra] ?? "";
  const pannelloSopra = (x) => (x.id === "finish" ? html`<${Termina} w=${w} chiude=${chiude} chiudi=${via} scarta=${scarta} finita=${(r) => { recupero.salta(); finita(r); }} />` : x.id === "rename" ? html`<${Rinomina} w=${w} chiudi=${via} />` : x.id === "settings" ? html`<${ImpostazioniSeduta} chiudi=${via} />` : html`<${PalestraSeduta} w=${w} chiudi=${via} />`);
  const chiudiSotto = () => { setAggiunge(false); setLegenda(false); };

  return html`<div class="foglio semplice pagina-divisa pagina-allenamento area-training" ref=${rif}><${Testata} area="training" titolo="Seduta" indietro=${ritorno("trainWorkout")} coda=${coda} />
    <div class="corpo-seduta"><div class="sotto-seduta" inert=${concentra}>
      <div class="nome-seduta"><h2 class="grande">${s(w.name ?? "")}</h2><${Cronometro} w=${w} /><span class="spazio" /><small class="cifre" ref=${fatte}>${f("%lld / %lld serie · %@ kg", w.sets_done ?? 0, w.sets_total ?? 0, n(w.volume_kg ?? 0, 0))}</small></div>
      ${proposta ? html`<div class="avviso-seduta" role="status"><p>${proposta.testo}</p><${Tasto} onClick=${async () => { if (await scrivi("training.progression.adapt_apply", { changes: proposta.cambi })) { setApplicate(proposta.cambi); setProposta(null); } }}>Applica<//><${Tasto} onClick=${() => setProposta(null)}>No<//></div>`
        : applicate && html`<div class="avviso-seduta" role="status"><p>${s("Serie successive adattate.")}</p><${Tasto} onClick=${() => { scrivi("training.progression.adapt_undo", { changes: applicate }); setApplicate(null); }}>Annulla<//><${Tasto} onClick=${() => setApplicate(null)}>Chiudi<//></div>`}
      ${guasto && html`<${Guasta} guasto=${guasto} />`}${recupero.fine != null && html`<${BandaRecupero} />`}
      <div class="scorre-seduta" ref=${scorre}><div class="pagina-serie">
        <div class=${"sopra-seduta " + (sopra ?? "")}><${Apribile} sotto aperto=${sopra && { id: sopra }} titolo=${titoloSopra} chiudi=${via} pannello=${pannelloSopra} /></div>
        <div class="esercizi-seduta">${lista.map((e, i) => html`<div key=${chiavi[i]} class=${presa?.meta === e.id ? "meta" : ""}><${Esercizio} w=${w} e=${e} lista=${lista} nascondi=${imp.hide_warm_done} pannello=${pann?.a === chiavi[i] ? pann : null} apri=${(che, t) => setPann(che && { a: chiavi[i], che, testo: t })} azioni=${{ segna, tutte, proponi, rirVisto, nonIndicata }} presa=${prendi} /></div>`)}</div>
        <${Apribile} sotto aperto=${aggiunge ? { id: "aggiungi" } : legenda ? { id: "legenda" } : null} titolo=${aggiunge ? "Aggiungi esercizi" : "Come si legge"} chiudi=${chiudiSotto} pannello=${(x) => (x.id === "aggiungi"
          ? html`<div class="modulo-seduta"><${SceltaEsercizi} titolo="Aggiungi esercizi" piu alto=${560} escludi=${new Set(lista.map((e) => e.id))} annulla=${chiudiSotto} prendi=${async (ids) => { if (!ids.length || await scrivi("training.workout.add_exercises", { workout_id: wid, exercise_ids: ids, sets: 3 })) chiudiSotto(); }} /><${Comandi}><${Tasto} onClick=${chiudiSotto}>Annulla<//><//></div>`
          : html`<div class="come-si-legge"><header><b>${s("Come si legge")}</b><${Tasto} onClick=${chiudiSotto}>Chiudi<//></header><${Legenda} /></div>`)}>
          <div class="fondo-seduta"><${Tasto} icona="plus" aria-expanded=${aggiunge} onClick=${() => { setLegenda(false); setAggiunge(true); }}>Aggiungi esercizi<//><${Tasto} tipo="collega" aria-expanded=${legenda} onClick=${() => { setAggiunge(false); setLegenda(!legenda); }}>Come si legge<//></div><//></div></div></div>
      ${concentra && html`<div class="posto-concentrata"><${Concentrata} e=${ora} base=${base} poi=${poi} testo=${testo} fatta=${(x, e) => segna(x, e, true)} chiudi=${() => setConcentra(false)} guasto=${guasto} /></div>`}</div>
    ${presa && html`<div class="nome-in-mano" style=${{ transform: `translate(${presa.x + 10}px, ${presa.y - 14}px)` }}>${presa.nome}</div>`}
    ${chiede === "azzera" && html`<${Chiede} titolo="Azzerare la seduta?" testo="Le serie spuntate tornano da fare e il tempo riparte da zero. Esercizi e carichi restano." chiudi=${niente} voci=${[["Annulla", niente], ["Azzera", async () => { niente(); if (await scrivi("training.workout.reset", { id: wid })) { recupero.salta(); setProposta(null); setApplicate(null); } }, "pericolo"]]} />`}
    ${chiede === "scarta" && html`<${Chiede} titolo="Scartare la seduta?" testo="La seduta e le serie scritte finora si cancellano e non si possono recuperare." chiudi=${niente} colonna voci=${[["Scarta la seduta", async () => { niente(); if (await scrivi("training.workout.discard", { id: wid })) recupero.salta(); }, "pericolo"], ["Annulla", niente]]} />`}</div>`;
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
function Termina({ w, chiude, chiudi, scarta, finita }) {
  const [b, set] = useState({ come: w.feel ?? "", nota: w.note ?? "", tieni: null }), [errore, setErrore] = useState(null), [va, setVa] = useState(false), p = get("training.workout.plan_changes", { workout_id: w.id }), righe = p?.plan != null ? (p.changes ?? []).map(rigaCambio) : []; useBozza(b);
  const salva = async () => {
    if (va) return; setVa(true); chiude.current = true; const r = await chiudiSeduta(w, b, p?.plan); chiude.current = false; setVa(false);
    if (!r.ok) return setErrore(r.perche);
    if (r.items) offri(s("Scheda"), () => scrivi("trash.flip", { items: r.items, to: "before" }), "Scheda aggiornata");
    chiudi(); finita(r);
  };
  if (!w.sets_done) return html`<div class="riquadro-seduta"><b class="testa">${s("Termina la seduta")}</b><p>${conteggi(w)}</p><${Comandi}><${Tasto} onClick=${chiudi}>Annulla<//><${Tasto} pericolo onClick=${scarta}>Scarta la seduta…<//><//></div>`;
  return html`<div class="riquadro-seduta"><b class="testa">${s("Termina la seduta")}</b><p>${conteggi(w)}</p><div><${Segmenti} nome="Com’è andata?" voci=${COME} scelta=${b.come} cambia=${(v) => set({ ...b, come: v === b.come ? "" : v })} /></div>
    <${Testo} valore=${b.nota} cambia=${(v) => set({ ...b, nota: v })} righe=${2} segno="Nota sulla seduta" aria-label=${s("Nota sulla seduta")} />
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

/** Una serie alla volta, grande. Lo schermo resta acceso. */
function Concentrata({ e, base, poi, testo, fatta, chiudi, guasto }) {
  const d = useRef(), x = e?.serie.find((y) => !y.fatta), conto = useRef(null);
  // Due pressioni rapide si sommano, anche se la prima non è ancora tornata dal nucleo.
  const premi = async (k, ora, di, altro) => {
    const chi = `${x.id}/${k}`, v = Math.max(0, (conto.current?.chi === chi ? conto.current.v : ora) + di), mio = (conto.current = { chi, v }); await scrivi("training.set.update", { id: x.id, [k]: v, ...altro }); setTimeout(() => { if (conto.current === mio) conto.current = null; }, 300);
  };
  useEffect(() => {
    let blocco = null, vivo = true; const chiedi = () => { if (document.visibilityState === "visible") navigator.wakeLock?.request("screen").then((b) => { if (vivo) blocco = b; else b.release(); }, () => {}); };
    chiedi(); document.addEventListener("visibilitychange", chiedi); d.current?.focus({ preventScroll: true }); return () => { vivo = false; document.removeEventListener("visibilitychange", chiedi); blocco?.release(); };
  }, []);
  const passo = (valore, meno, piu, nome, fai) => html`<div class="passo-grande"><button type="button" class="secondario" aria-label=${f("Meno, %@", s(nome))} onClick=${() => fai(-1)}>${meno}</button><b class="cifre">${valore}</b><button type="button" class="secondario" aria-label=${f("Più, %@", s(nome))} onClick=${() => fai(1)}>${piu}</button></div>`;
  return html`<section class="concentrata" ref=${d} tabindex="-1" aria-label=${s("Vista concentrata")} onKeyDown=${(k) => { if (k.key === "Escape" && !k.defaultPrevented) { k.preventDefault(); k.stopPropagation(); chiudi(); } }}><header><small>${s("Vista concentrata")}</small><button type="button" class="tondo-seduta" title=${s("Esci dalla vista concentrata")} aria-label=${s("Esci dalla vista concentrata")} onClick=${chiudi}><${Icona} nome="x" lato=${21} /></button></header>
    <div class="centro-concentrata">${x ? html`<h2>${e.nome}</h2><p>${(x.calda ? s("Riscaldamento") : f("Serie %@ di %lld", x.nome, e.lavoro.length)) + (e.insieme ? f(" · superserie %@", e.insieme) : "")}</p>
      ${passo(x.kg != null ? `${num(x.kg)} kg` : s("Peso"), "−2,5", "+2,5", "Peso", (di) => premi("load_kg", x.kg ?? e.propostoKg ?? 0, di * 2.5, { propagate: true }))}<small>${s("Cambiando i kg cambiano anche le serie dopo, non fatte, che avevano lo stesso carico.")}</small>
      ${passo(f("%lld rip.", x.rip ?? 0), "−1", "+1", "Ripetizioni", (di) => premi("reps", x.rip ?? 0, di))}<button type="button" class="grosso-seduta" onClick=${() => fatta(x, e)}>${s("Serie fatta")}</button>`
      : html`<h2>${s("Seduta completa")}</h2><button type="button" class="grosso-seduta" onClick=${chiudi}>${s("Torna alla seduta")}</button>`}</div>
    ${guasto && html`<${Guasta} guasto=${guasto} />`}<${DockRecupero} base=${base} poi=${poi} testo=${testo} /></section>`;
}
