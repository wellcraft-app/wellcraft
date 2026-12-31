// Il recupero fra le serie (apple/App/TrainingARuntime.swift · TrainingRuntime; TrainingASession.swift · RestDock, TARestLine, TARestNotch).
// La data di fine sta nel nucleo (`training.state`, chiave `rest`), la stessa del telefono e del Mac: sopravvive al riavvio.
import { html, useEffect, useReducer } from "../terze/preact-htm.js";
import { leggi, prova, notifica, sistema } from "../nucleo.js";
import { s, f } from "../lingua.js";
import { Icona, Tasto } from "../componenti.js";
import { TastoTestata } from "../bacheca.js";
import { avvisi } from "../avvisi.js";
import { impostazioniAllenamento } from "./timer.js";
import { minuti } from "./seduta-dati.js";

const adesso = () => Date.now() / 1000;
/** Ridisegna ogni secondo: solo le parti piccole che mostrano un tempo. */
export function useBattito() { const [, giu] = useReducer((x) => x + 1, 0); useEffect(() => { const t = setInterval(giu, 1000); return () => clearInterval(t); }, []); }

// Il segnale di fine recupero, al posto del «Glass» del Mac. Si prenota sull'orologio dell'audio: suona al secondo giusto anche con la finestra nascosta.
let audio = null, note = [];
const zitto = () => { for (const o of note) try { o.stop(); } catch { /* già finita */ } note = []; };
async function prenota(fine) {
  zitto(); if (!fine || !(await leggi("training.state.get", { key: "settings" }).then((r) => r?.value?.sound ?? true))) return;
  try {
    audio ??= new AudioContext(); if (audio.state !== "running") await Promise.race([audio.resume(), new Promise((si) => setTimeout(si, 300))]);
    if (audio.state !== "running" || recupero.fine !== fine || recupero.fermo != null) return;
    zitto(); const quando = audio.currentTime + fine - adesso(); if (quando <= audio.currentTime) return;
    for (const [hz, forza, dura] of [[1318.5, .26, 1.1], [2637, .12, .8], [3951, .06, .45], [6644, .025, .2]]) {
      const o = audio.createOscillator(), g = audio.createGain(); o.frequency.value = hz; g.gain.setValueAtTime(1e-4, quando); g.gain.exponentialRampToValueAtTime(forza, quando + .004); g.gain.exponentialRampToValueAtTime(1e-4, quando + dura);
      o.connect(g).connect(audio.destination); o.start(quando); o.stop(quando + dura + .05); note.push(o);
    }
  } catch { /* senza audio resta il conto sullo schermo */ }
}

// Togliere e rimettere l'avviso di Windows sono due comandi vicini: vanno in fila, o il secondo può arrivare prima.
let fila = Promise.resolve();
const avvisa = (titolo, testo, secondi) => { fila = fila.then(() => sistema("avviso_recupero", { titolo, testo: testo ?? "", secondi })).catch(() => {}); };

let sveglia = 0, letto = false;
export const recupero = {
  /** Fine del recupero (secondi dal 1970), nullo se non ce n'è. Resta a recupero finito, fino alla serie dopo. */
  fine: null, totale: 0, fermo: null, testo: "",
  restano() { return this.fermo ?? (this.fine ? Math.max(0, Math.ceil(this.fine - adesso())) : 0); },
  async riprendiSalvato() {
    if (letto) return; letto = true;
    const v = (await leggi("training.state.get", { key: "rest" }))?.value; if (!v?.end || this.fine) return;
    this.testo = v.body ?? "";
    if (v.paused > 0) { this.fermo = v.paused; this.totale = v.total ?? v.paused; this.fine = adesso() + v.paused; } else if (v.end - adesso() > -3600) { this.fine = v.end; this.totale = v.total ?? Math.max(1, Math.round(v.end - adesso())); this.arma(); } else prova("training.state.clear", { key: "rest" });
    notifica();
  },
  avvia(secondi, testo, intero) { this.fine = adesso() + secondi; this.totale = intero ?? secondi; this.fermo = null; this.testo = testo; this.salva(); this.arma(); },
  dopoSerie(secondi, automatico, testo) { if (secondi <= 0) this.salta(); else if (automatico) this.avvia(secondi, testo); },
  /** In pausa non suona niente: né l'app né l'avviso già programmato. */
  pausa() { const r = this.restano(); if (this.fermo != null || r <= 0) return; this.disarma(); this.fermo = r; this.salva(); },
  riprendi() { if (this.fermo != null) this.avvia(this.fermo, this.testo, this.totale); },
  premi(base, testo) { if (this.fermo != null) this.riprendi(); else if (this.restano() > 0) this.pausa(); else this.avvia(Math.max(base, 1), testo); },
  ritocca(di) {
    if (!this.fine) return; const r = this.restano() + di; if (r <= 0) return this.salta();
    this.fine = adesso() + r; this.totale = Math.max(this.totale, r); if (this.fermo != null) this.fermo = r; else this.arma(); this.salva();
  },
  salta() { this.disarma(); this.fine = this.fermo = null; this.totale = 0; prova("training.state.clear", { key: "rest" }); notifica(); },
  salva() { prova("training.state.set", { key: "rest", value: { end: this.fine, total: this.totale, body: this.testo, ...(this.fermo != null ? { paused: this.fermo } : {}) } }); notifica(); },
  arma() {
    this.disarma(); const fine = this.fine, manca = fine - adesso(); if (manca <= 0) return;
    prenota(fine); avvisa(s("Recupero finito"), this.testo, Math.round(manca));
    sveglia = setTimeout(() => { prova("training.state.clear", { key: "rest" }); notifica(); }, manca * 1000);
  },
  disarma() { clearTimeout(sveglia); zitto(); avvisa("", "", 0); },
  get tasto() { return this.fermo != null ? ["play", s("Riprendi il recupero")] : this.restano() > 0 ? ["pausa-piena", s("Metti in pausa il recupero")] : ["play", s("Avvia il recupero")]; },
};

/** Nella testata: il tempo e il suo comando. */
export function RecuperoTestata({ base, testo }) {
  useBattito(); const c = recupero.fine != null, t = minuti(c ? recupero.restano() : base), [icona, nome] = recupero.tasto;
  return html`<div class="recupero-testata"><b class=${c ? "" : "fermo"} role="timer" aria-label=${c ? f("Recupero, restano %@", t) : f("Recupero di %@, non avviato", t)}>${t}</b><${TastoTestata} icona=${icona} lato=${19} class="sulla-testata solo-icona" aria-label=${nome} title=${nome} onClick=${() => recupero.premi(base, testo)} /></div>`;
}
/** Sotto il nome della seduta: a che punto è e come ritoccarlo. */
export function BandaRecupero() {
  useBattito(); const r = recupero.restano(), q = recupero.totale > 0 ? (recupero.totale - r) / recupero.totale : 0;
  return html`<div class=${"banda-recupero" + (r > 0 ? "" : " finito")} role="status"><${Icona} nome="recupero" lato=${18} /><b>${s(recupero.fermo != null ? "Recupero in pausa" : r > 0 ? "Recupero" : "Recupero finito")}</b>
    <i class="linea-recupero" aria-hidden="true"><i style=${{ transform: `scaleX(${q})` }} /></i><span class="spazio" />${r > 0 && html`<${Tasto} onClick=${() => recupero.ritocca(-15)}>−15 s<//><${Tasto} onClick=${() => recupero.ritocca(15)}>+15 s<//>`}<${Tasto} onClick=${() => recupero.salta()}>Salta<//></div>`;
}
/** In fondo alla vista concentrata. */
export function DockRecupero({ base, poi, testo }) {
  useBattito();
  const c = recupero.fine != null, r = c ? recupero.restano() : base, tot = c ? Math.max(recupero.totale, 1) : Math.max(base, 1), q = c ? (tot - r) / tot : 0, finito = c && r === 0, tasto = (t, fai) => html`<button type="button" class="secondario" key=${t} onClick=${fai}>${s(t)}</button>`;
  return html`<div class="dock-recupero"><div><p><small class=${finito ? "tinta" : ""}>${s(finito ? "Recupero finito" : recupero.fermo != null ? "In pausa" : "Recupero")}</small><b role="timer" aria-label=${c ? f("Restano %@ di %@", minuti(r), minuti(tot)) : f("Recupero di %@, non avviato", minuti(tot))}>${minuti(r)}</b></p>
      <div><div class="righello-recupero" aria-hidden="true">${Array.from({ length: 12 }, (_, i) => html`<i key=${i} style=${{ left: (i / 12) * 100 + "%" }} />`)}<em style=${{ width: q * 100 + "%" }} /><b style=${{ left: `min(${q * 100}%, 100% - 2px)` }} /></div><small class="estremi-recupero"><span>0:00</span><span>${minuti(tot)} min</span></small>
        <small class="una-riga">${c ? poi : s(impostazioniAllenamento().auto_rest ? "Parte da solo quando spunti una serie" : "Avvio automatico spento")}</small></div></div>
    <div class="tasti-recupero">${c && !finito ? [tasto(recupero.fermo != null ? "Riprendi" : "Pausa", () => (recupero.fermo != null ? recupero.riprendi() : recupero.pausa())), tasto("−15 s", () => recupero.ritocca(-15)), tasto("+15 s", () => recupero.ritocca(15)), tasto("Salta", () => recupero.salta())] : tasto("Avvia recupero", () => recupero.avvia(Math.max(base, 1), testo))}</div>
    ${avvisi.spenti && html`<small>${s("Notifiche spente nelle impostazioni: il segnale di fine recupero arriva solo con l’app aperta.")}</small>`}</div>`;
}
