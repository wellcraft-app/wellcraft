// La scheda di un esercizio nella seduta: intestazione, pannelli, tabella delle serie, tipo di serie (mac/App/MacWorkout.swift, exerciseCard, setType, rirMenu).
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { calcola, scrivi, mostraErrore } from "../nucleo.js";
import { s, f, specie } from "../lingua.js";
import { numero, aNumero, fuori, scritto } from "../formati.js";
import { Icona, Tasto, Testo, Spunta, Apribile, Comandi, MenuTasto, useBozza } from "../componenti.js";
import { elimina } from "../annulla.js";
import { useScorri } from "../movimento.js";
import { Angoli } from "./pesistica-libreria.js";
import { Info, Obiettivi, Dischi, Superserie, Progressione, Sostituisci, Miniatura, ChiedeCambio } from "./seduta-pannelli.js";
import { Chiede } from "./impostazioni-parti.js";
import { TIPI, RIR_MAX, fasciaDi, riserve, obiettivo, quantita, vicine, testoRiscaldamento, nomeRir, classeRir, dettoRir, unPosto, ripetuti, campi } from "./seduta-dati.js";

const TITOLI = { replace: "Sostituisci l'esercizio", note: "Nota per l'esercizio", info: "Info", plates: "Dischi", progression: "Progressione", goals: "Obiettivi", superset: "Superserie", warmup: "Serie di riscaldamento", figure: "Esecuzione" };

/** `azioni`: { segna(serie, esercizio, si), tutte(esercizio), proponi(serie), rirVisto(serie, esercizio), scegliRir(serie, riserva) } · `presa`: chi sposta gli esercizi. */
export function Esercizio({ w, e, lista, pannello, apri, azioni, presa, nascondi }) {
  const x = e.json, nome = e.nome, chiudi = () => apri(null), [tipo, setTipo] = useState(null), [tutte, setTutte] = useState(null), suTipo = e.serie.find((y) => y.id === tipo), wid = w.id, solo = lista.length < 2, doppi = ripetuti(lista);
  const serie = nascondi ? e.serie.filter((y) => !(y.calda && y.fatta)) : e.serie, primaDaFare = e.lavoro.find((y) => !y.fatta);
  const riscalda = async () => {
    const r = await calcola("training.workout.warmup", { workout_id: wid, exercise_id: e.id, preview: true });
    // Senza un carico il nucleo dà lo stesso il piano, con i pesi da compilare. Un errore è un errore: lo si dice e non si aggiunge niente.
    if (r.ok) apri("warmup", testoRiscaldamento(r.data)); else mostraErrore(r.error);
  };
  // Il nucleo toglie e sostituisce per esercizio, non per posto: se compare più volte vale per tutte le copie, e prima lo si dice. Testi comuni con Android.
  const copie = (che, fai) => (lista.filter((y) => y.id === e.id).length > 1 ? setTutte(che) : fai());
  const togli = () => elimina("training.workout.remove_exercise", { workout_id: wid, exercise_id: e.id }, nome);
  const sposta = (di) => { const ids = unPosto(lista, e.id, di); if (ids) scrivi("training.workout.reorder_exercises", { workout_id: wid, exercise_ids: ids }); };
  const aggiungi = () => scrivi("training.set.add", { workout_id: wid, exercise_id: e.id });
  const voci = [{ testo: "Info", fai: () => apri("info") }, { testo: "Obiettivi", fai: () => apri("goals") }, { testo: "Progressione", fai: () => apri("progression") }, !e.lato && { testo: "Dischi", fai: () => apri("plates") }, null,
    { testo: "Riscaldamento", fai: riscalda }, { testo: "Aggiungi serie", fai: aggiungi }, { testo: e.serie.every((y) => y.fatta) ? "Segna tutte da fare" : "Segna tutte come fatte", spento: !e.serie.length, fai: () => azioni.tutte(e) }, null,
    { testo: "Sposta prima", spento: doppi, fai: () => sposta(-1) }, { testo: "Sposta dopo", spento: doppi, fai: () => sposta(1) }, !solo && { testo: "Superserie con…", spento: doppi, fai: () => apri("superset") }, !!e.insieme && { testo: "Togli dalla superserie", fai: () => scrivi("training.workout.superset", { workout_id: wid, exercise_ids: [e.id] }) }, null,
    { testo: "Nota per l'esercizio…", fai: () => apri("note") }, { testo: "Sostituisci…", fai: () => copie("cambia", () => apri("replace")) }, !solo && { testo: "Togli dalla seduta", pericolo: true, fai: () => { chiudi(); copie("togli", togli); } }].filter((v) => v !== false);
  const mostra = () => {
    switch (pannello.che) {
      case "replace": return html`<${Sostituisci} w=${w} e=${e} escludi=${new Set(lista.map((y) => y.id))} chiudi=${chiudi} />`;
      case "note": return html`<${NotaEsercizio} w=${w} e=${e} chiudi=${chiudi} />`;
      case "figure": return html`<div class="esecuzione-seduta"><header><span><b>${nome}</b>${e.muscolo && html`<small>${specie(e.muscolo)}</small>`}</span><${Tasto} onClick=${chiudi}>Chiudi<//></header><div><${Angoli} e=${x} largo=${420} /></div></div>`;
      case "info": return html`<${Info} id=${e.id} chiudi=${chiudi} />`;
      case "plates": return html`<${Dischi} e=${e} chiudi=${chiudi} />`;
      case "progression": return html`<${Progressione} id=${e.id} chiudi=${chiudi} />`;
      case "goals": return html`<${Obiettivi} e=${e} chiudi=${chiudi} />`;
      case "superset": return html`<${Superserie} w=${w} e=${e} lista=${lista} chiudi=${chiudi} />`;
      default: return html`<div class="modulo-seduta"><b>${s("Serie di riscaldamento")}</b><p class="a-capo">${pannello.testo}</p><${Comandi}><${Tasto} onClick=${chiudi}>Annulla<//><${Tasto} tipo="primario" onClick=${async () => { if (await scrivi("training.workout.warmup", { workout_id: wid, exercise_id: e.id })) chiudi(); }}>Aggiungi<//><//></div>`;
    }
  };
  return html`<article class="esercizio-seduta" data-esercizio=${e.id} aria-label=${nome}>
    ${tutte === "togli" && html`<${Chiede} titolo=${f("Togliere tutte le copie di «%@»?", nome)} testo="Questo esercizio è più volte nella seduta: si tolgono tutte le copie, con le serie già segnate." fatto="Togli tutte" fai=${togli} chiudi=${() => setTutte(null)} />`}
    ${tutte === "cambia" && html`<${ChiedeCambio} nome=${nome} fai=${() => apri("replace")} chiudi=${() => setTutte(null)} />`}
    <${Apribile} sotto aperto=${pannello && { id: pannello.che }} titolo=${pannello ? TITOLI[pannello.che] : ""} chiudi=${chiudi} pannello=${mostra}><header>
      <button type="button" class="apre-figura" title=${s("Mostra l’esecuzione")} aria-label=${`${s("Mostra l’esecuzione")}, ${nome}`} aria-expanded=${pannello?.che === "figure"} onClick=${() => (pannello?.che === "figure" ? chiudi() : apri("figure"))}><${Miniatura} e=${x} /></button>
      <h2 class="grande" title=${doppi ? null : s("Trascina sull'esercizio di destinazione per cambiare l'ordine")} onPointerDown=${(ev) => presa(ev, e)}>${nome}</h2>${e.insieme && html`<small>${f("superserie %@", e.insieme)}</small>`}<span class="spazio" />
      ${x.goal && html`<small class="cifre mira">${f("Obiettivo %@ · RIR %@", fasciaDi(x.goal), riserve(x.goal))}</small>`}<${MenuTasto} icona="down" etichetta=${f("Altro, %@", nome)} voci=${voci} classe="tasto menu-esercizio" destra /></header><//>
    ${x.program_note && html`<p class="sub">${s(x.program_note)}</p>`}${x.note && html`<small class="nota-esercizio"><${Icona} nome="note" lato=${15} />${s(x.note)}</small>`}
    ${e.chiediPeso && html`<small>${s("Scrivi il peso della prima serie: le altre e il riscaldamento si compilano da sole.")}</small>`}
    ${e.stima && primaDaFare && html`<div class="stima-seduta"><small>${e.stima.testo}</small><${Tasto} onClick=${() => scrivi("training.set.update", { id: primaDaFare.id, load_kg: e.stima.kg, propagate: true })}>Usa<//></div>`}
    <${Apribile} sotto aperto=${suTipo ? { id: suTipo.id } : null} titolo="Tipo di serie" chiudi=${() => setTipo(null)} pannello=${() => suTipo && html`<${TipoSerie} x=${suTipo} e=${e} chiudi=${() => setTipo(null)} />`}><${Tabella} e=${e} serie=${serie} azioni=${azioni} tipo=${setTipo} aperta=${tipo} /><//>
    <button type="button" class="cerchio-serie piu-serie" title=${s("Aggiungi una serie")} aria-label=${s("Aggiungi una serie")} onClick=${aggiungi}><${Icona} nome="plus" lato=${18} /></button></article>`;
}

function Tabella({ e, serie, azioni, tipo, aperta }) {
  const d = useScorri(serie.map((x) => x.id).join(), "content");
  /** Falso se non si è salvato. */
  const scrivo = async (x, k, v) => {
    if (v < 0) { mostraErrore({ code: "invalid_argument", message: s("Carico e ripetizioni non possono essere negativi.") }); return false; }
    if (!(await scrivi("training.set.update", { id: x.id, [k]: v, ...(k === "load_kg" ? { propagate: true } : {}) }))) return false; if (x.rir != null) azioni.proponi(x); return true;
  };
  const rirNuovo = (x, v) => () => azioni.scegliRir(x, v);
  return html`<div class="serie-seduta" role="table" aria-label=${s("Serie")} ref=${d}><div role="row" class="riga-serie nomi-serie">${["Serie", "Obiettivo", e.lato ? "kg/lato" : "kg", e.lato ? "rip./lato" : "Rip.", "Fatta"].map((t) => html`<small role="columnheader" key=${t}>${s(t)}</small>`)}<span role="columnheader" /></div>
    ${serie.map((x) => { const rir = azioni.rirVisto(x, e), o = !x.calda && obiettivo(x, e), calde = e.serie.filter((y) => y.calda), nome = calde.length > 1 && x.calda ? x.nome + (calde.indexOf(x) + 1) : x.nome, detto = f("Serie %@", nome), fiamma = s(x.calda ? "Segna come serie di lavoro" : "Segna come riscaldamento");
      return html`<div role="row" class="riga-serie" key=${x.id} data-k=${x.id}><button type="button" class=${"cerchio-serie" + (x.calda ? " calda" : "")} aria-label=${detto} title=${s("Tipo di serie")} aria-expanded=${aperta === x.id} onClick=${() => tipo(aperta === x.id ? null : x.id)}>${x.nome}</button>
        <div class="mira-serie cifre"><span>${x.calda ? quantita(x) : o.riga + (o.conPeso ? "" : s(" rip."))}</span><small>${x.calda ? s("riscaldamento") : `RIR ${o.rir}` + (x.prima ? f(" · prima %@", x.prima) : "")}</small></div>
        <${CampoSerie} serie=${x.id} campo="load_kg" valore=${x.kg} etichetta=${`${detto}, ${s("Carico (kg)")}`} salva=${(v) => scrivo(x, "load_kg", v)} />
        <span class="campo-rip"><${CampoSerie} serie=${x.id} campo="reps" valore=${x.rip} intero etichetta=${`${detto}, ${s("Ripetizioni")}`} salva=${(v) => scrivo(x, "reps", v)} />
          ${!x.calda && html`<${MenuTasto} testo=${nomeRir(rir)} etichetta=${s(x.fatta ? "Riserva fatta: " : "Riserva prevista: ") + dettoRir(rir)} classe=${classeRir(rir)} destra voci=${[...Array.from({ length: RIR_MAX + 1 }, (_, v) => ({ testo: f("RIR %@", nomeRir(v)), fai: rirNuovo(x, v) })), { testo: "Non indicata", fai: rirNuovo(x, null) }]} />`}</span>
        <span class="fatta-serie"><${Spunta} muta titolo=${x.fatta ? f("Serie %@ fatta, tocca per togliere la spunta", nome) : f("Serie %@ da fare, tocca per spuntarla", nome)} acceso=${x.fatta} cambia=${(si) => azioni.segna(x, e, si)} /></span>
        <span class="gesti-serie"><button type="button" class="tasto-icona" title=${fiamma} aria-label=${`${detto}, ${fiamma}`} onClick=${() => scrivi("training.set.update", { id: x.id, set_type: x.calda ? "work" : "warmup" })}><${Icona} nome="fiamma" lato=${17} /></button>
          <button type="button" class="tasto-icona pericolo" title=${s("Elimina la serie")} aria-label=${`${detto}, ${s("Elimina la serie")}`} onClick=${() => elimina("training.set.delete", { id: x.id }, f("una serie di %@", e.nome))}><${Icona} nome="meno-tondo" lato=${16} /></button></span></div>`; })}</div>`;
}
/** Si salva uscendo o con Invio, come il campo del Mac; svuotato torna com'era. Un testo che non è un numero, un numero che non si può usare o che non si riesce a salvare
 *  resta scritto e segnato, anche se si esce dalla pagina e si torna: Invio, o uscire di nuovo dal campo, riprova; e riprova chi segna la serie o chiude la seduta (`campi`). */
function CampoSerie({ valore, intero, etichetta, salva, serie, campo }) {
  const [t, set] = useState(() => campi.rimasto(serie, campo)), [perso, setPerso] = useState(t), lascia = useRef(false), adesso = useRef(t), va = useRef(null), fine = useRef(null), io = useRef({}).current;
  const sbagliato = (x) => (x.trim() && x.trim() !== scritto(valore) && (fuori(x, intero ? 200 : 1000) || (intero && !Number.isInteger(aNumero(x)))) ? "true" : null);
  const metti = (v) => { adesso.current = v; set(v); if (v === null) campi.lascia(io); else campi.tieni(io, { serie, campo, testo: () => adesso.current, butta: () => metti(null), salva: async () => { while (adesso.current !== null) if (!(await fine.current())) return false; return true; } }); };
  // `mandato`: l'ultimo numero mandato, finché la pagina non mostra quello nuovo. Chi torna al numero di prima mentre si salva lo cambia davvero.
  if (io.mandato && !va.current && valore !== io.mandato.da) io.mandato = null;
  /** Falso se il numero non è salvato. */
  fine.current = async () => {
    const t = adesso.current; if (t === null) return true; if (lascia.current) { lascia.current = false; metti(null); return true; }
    while (va.current && va.current.t !== t) await va.current.esito;   // una scrittura per volta, nell'ordine in cui si è scritto
    if (va.current) return va.current.esito;   // Invio e poi l'uscita dal campo: una scrittura sola
    if (adesso.current === null) return true;
    if (sbagliato(t)) return false;
    const k = numero(t, valore); if (k != null && k !== (io.mandato ? io.mandato.v : valore)) { const prima = io.mandato, esito = salva(k); io.mandato = { v: k, da: valore }; va.current = { t, esito }; const si = await esito; va.current = null; if (!si) io.mandato = prima; setPerso(si ? null : t); if (!si) return false; }
    if (adesso.current === t) metti(null); campi.salvato(serie, campo, t); return true;   // ciò che si scrive intanto resta
  };
  useEffect(() => { if (adesso.current !== null) { campi.prendi(serie, campo); metti(adesso.current); } }, []);
  return html`<input type="text" inputmode=${intero ? "numeric" : "decimal"} class="campo-serie" value=${t ?? scritto(valore)} aria-label=${etichetta} aria-invalid=${t === null ? null : t === perso ? "true" : sbagliato(t)} onFocus=${(e) => e.currentTarget.select()} onInput=${(e) => metti(e.currentTarget.value)} onBlur=${() => fine.current()}
    onKeyDown=${(e) => { if (e.key === "Enter") { e.preventDefault(); fine.current(); e.currentTarget.select(); } else if (e.key === "Escape" && adesso.current !== null) { e.preventDefault(); e.stopPropagation(); lascia.current = true; e.currentTarget.blur(); } }} />`;
}
function NotaEsercizio({ w, e, chiudi }) {
  const [t, set] = useState(e.json.note ?? ""); useBozza(t);
  return html`<div class="modulo-seduta"><b>${f("Nota per «%@»", e.nome)}</b><${Testo} valore=${t} cambia=${set} righe=${2} segno="Per esempio: presa più larga" aria-label=${s("Nota per l'esercizio")} /><${Comandi}><${Tasto} onClick=${chiudi}>Annulla<//><${Tasto} tipo="primario" onClick=${async () => { if (await scrivi("training.exercise.note", { workout_id: w.id, exercise_id: e.id, note: t })) chiudi(); }}>Salva<//><//></div>`;
}
function TipoSerie({ x, e, chiudi }) {
  const v = vicine(x, e), muovi = async (onto) => { if (await scrivi("training.set.move", { id: x.id, onto })) chiudi(); };
  return html`<div class="modulo-seduta tipo-serie"><b class="testa">${f("Serie %@", x.nome)}</b><div>${TIPI.map(([k, t, che]) => html`<button type="button" key=${k} aria-pressed=${x.tipo === k} onClick=${() => { scrivi("training.set.update", { id: x.id, set_type: k }); chiudi(); }}><b>${s(t)}${x.tipo === k && html`<${Icona} nome="check" lato=${18} />`}</b><small>${s(che)}</small></button>`)}</div>
    <footer class="comandi"><${Tasto} pericolo onClick=${() => { chiudi(); elimina("training.set.delete", { id: x.id }, f("Serie %@", x.nome)); }}>Elimina la serie<//>${v.prima != null && html`<${Tasto} onClick=${() => muovi(v.prima)}>Sposta prima<//>`}${v.dopo != null && html`<${Tasto} onClick=${() => muovi(v.dopo)}>Sposta dopo<//>`}<span class="spazio" /><${Tasto} onClick=${chiudi}>Annulla<//></footer></div>`;
}
