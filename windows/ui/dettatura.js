// Dettatura (apple/App/Dictation.swift): un clic avvia, un clic ferma. Il testo si vede prima di mandarlo.
// La voce non esce dal computer: la trascrive un programma a parte (windows/voce), un pezzo a ogni pausa. L'audio sta solo in memoria.
// Su Windows il riconoscimento di sistema passa dalla rete: per questo c'è un motore nostro, con un modello da scaricare una volta, se la persona vuole.
import { html, useEffect, useReducer, useRef } from "./terze/preact-htm.js";
import { calcola, sistema, nellApp } from "./nucleo.js";
import { s, f, lingua } from "./lingua.js";
import { calmo } from "./movimento.js";
import { Icona, Tasto } from "./componenti.js";
import { Chiede } from "./viste/impostazioni-parti.js";

const HZ = 16000, PASSO = 1024 / HZ, PAUSA = 0.8, MINIMO = 4, MASSIMO = 27, PRIMA = 5;
export const megabyte = (b) => Math.round(b / 1e6);
const base64 = (b) => { let t = ""; for (let i = 0; i < b.length; i += 8192) t += String.fromCharCode(...b.subarray(i, i + 8192)); return btoa(t); };

/** Taglia l'ascolto in pezzi: uno finisce a una pausa, se dura almeno quattro secondi, o a ventisette. Il silenzio non si trascrive. */
export class Pezzi {
  constructor(pronto) { this.pronto = pronto; this.fondo = -60; this.nuovo(); }
  nuovo() { this.l = []; this.voce = 0; this.zitto = 0; }
  /** Un pezzetto da 64 ms. Dà il volume in decibel. */
  metti(x) {
    let q = 0; for (const v of x) q += v * v; const db = 20 * Math.log10(Math.max(1e-6, Math.sqrt(q / x.length)));
    // Il rumore della stanza: scende subito, risale piano.
    this.fondo = db < this.fondo ? db : Math.min(-35, this.fondo + 0.05); const parla = db > Math.max(-55, this.fondo + 9);
    this.l.push(x); if (parla) { this.voce++; this.zitto = 0; } else this.zitto++;
    if (!this.voce) { if (this.l.length > PRIMA) this.l.shift(); } else if (this.l.length * PASSO >= MASSIMO || (this.zitto * PASSO >= PAUSA && this.l.length * PASSO >= MINIMO)) this.chiudi();
    return db;
  }
  chiudi() {
    const { l, voce } = this; this.nuovo(); if (voce < 3) return;   // meno di due decimi: un colpo, non una parola
    const p = new Int16Array(l.length * 1024); l.forEach((x, i) => x.forEach((v, j) => { p[i * 1024 + j] = Math.max(-1, Math.min(1, v)) * 32767; })); this.pronto(p);
  }
}

export const unisci = (a, b) => (!a.trim() ? b : !b ? a : a.trimEnd() + " " + b);
let corrente = null;   // un solo campo ascolta alla volta
export class Dettatura {
  fase = "ferma"; guasto = null; permesso = false; pronta = false; scarico = null; peso = 0; livello = 0; #giro = 0; #fila = []; #lavora = false; #chiudi = null; #scritto = "";
  constructor(cambia) { this.cambia = cambia; }
  get viva() { return this.fase === "ascolta" || this.fase === "scrive"; }
  #vai(x) { Object.assign(this, x); this.cambia(); }

  async tocca(leggi, scrivi) {
    if (this.fase === "ascolta") return this.ferma(); if (this.fase !== "ferma") return;
    if (corrente && corrente !== this) corrente.lascia(); corrente = this; const giro = ++this.#giro; this.#vai({ fase: "prepara", guasto: null, permesso: false, pronta: false });
    const r = await calcola("voce.stato", {}); if (giro !== this.#giro) return;
    if (!r.ok || !r.data.si_puo) return this.#vai({ fase: "ferma", guasto: "Su questo PC la dettatura non è disponibile. Puoi scrivere con la tastiera." });
    if (!r.data.pronto) { this.#vai({ fase: "ferma", peso: r.data.peso }); return r.data.scarico != null ? this.#segui() : this.#vai({ fase: "chiede" }); }
    this.leggi = leggi; this.scrivi = scrivi; this.#scritto = leggi(); this.#fila = [];
    let flusso;
    try {
      flusso = await navigator.mediaDevices.getUserMedia({ audio: { channelCount: 1 } }); const a = new AudioContext({ sampleRate: HZ });
      this.#chiudi = () => { this.#chiudi = null; flusso.getTracks().forEach((t) => t.stop()); a.close().catch(() => {}); };
      if (giro !== this.#giro) return this.#chiudi();
      await a.audioWorklet.addModule(new URL("./ascolto.js", import.meta.url).href); if (giro !== this.#giro) return this.#chiudi?.();
      const pezzi = (this.pezzi = new Pezzi((p) => { this.#fila.push(p); this.#trascrivi(giro); })), nodo = new AudioWorkletNode(a, "ascolto", { numberOfOutputs: 0 });
      nodo.port.onmessage = ({ data }) => { if (giro !== this.#giro || this.fase !== "ascolta") return; this.livello = Math.max(0, Math.min(1, (pezzi.metti(data) + 52) / 40)); this.barre?.(this.livello); };
      a.createMediaStreamSource(flusso).connect(nodo); flusso.getTracks()[0].onended = () => this.ferma(); await a.resume(); this.#vai({ fase: "ascolta" });
    } catch (e) {
      this.#chiudi?.(); flusso?.getTracks().forEach((t) => t.stop()); if (giro !== this.#giro) return; const no = e?.name === "NotAllowedError";
      this.#vai({ fase: "ferma", permesso: no, guasto: no ? "Per dettare serve il microfono. Puoi permetterlo nelle impostazioni di Windows." : "Il microfono non risponde. Controlla che sia collegato e riprova." });
    }
  }
  /** Un pezzo alla volta, nell'ordine in cui è stato detto. */
  async #trascrivi(giro) {
    if (this.#lavora) return; this.#lavora = true;
    while (this.#fila.length && giro === this.#giro) {
      const p = this.#fila.shift(), r = await calcola("voce.trascrivi", { lingua, audio: base64(new Uint8Array(p.buffer)) }); if (giro !== this.#giro) break;
      if (!r.ok) { this.lascia(); this.#vai({ guasto: "La dettatura si è fermata. Riprova, o scrivi con la tastiera." }); break; }
      if (r.data.testo) { this.#scritto = unisci(this.leggi(), r.data.testo); this.scrivi(this.#scritto); }
    }
    this.#lavora = false; if (this.#fila.length) return this.#trascrivi(this.#giro);
    if (this.fase === "scrive") this.#vai({ fase: "ferma" });
  }
  /** Smette di ascoltare e finisce di scrivere ciò che è già stato detto. */
  ferma() { if (this.fase !== "ascolta") return; this.#chiudi?.(); this.barre?.(0); this.#vai({ fase: "scrive" }); this.pezzi.chiudi(); if (!this.#lavora && !this.#fila.length) this.#vai({ fase: "ferma" }); }
  /** Smette e basta: la persona scrive a mano, o ha cambiato conversazione. */
  lascia() { if (!this.viva && this.fase !== "prepara") return; this.#giro++; this.#fila = []; this.#chiudi?.(); this.barre?.(0); if (corrente === this) corrente = null; this.#vai({ fase: "ferma" }); }
  cambiato(t) { if (this.viva && t !== this.#scritto) this.lascia(); }

  no() { this.#vai({ fase: "ferma" }); }
  async scarica() { this.#vai({ fase: "ferma", guasto: null }); await calcola("voce.scarica", {}); return this.#segui(); }
  async #segui() {
    const giro = this.#giro; this.#vai({ scarico: this.scarico ?? 0 });
    for (;;) {
      const r = await calcola("voce.stato", {}); if (giro !== this.#giro) return; const d = r.data;
      if (!r.ok || d.scarico == null) return this.#vai({ scarico: null, pronta: !!d?.pronto, guasto: d?.pronto || (d && !d.guasto) ? null : d?.guasto === "disco" ? "Non c’è abbastanza spazio, o il disco non si può scrivere. Servono 190 MB liberi." : "Lo scaricamento non è riuscito. Controlla la connessione e riprova." });
      this.#vai({ scarico: d.scarico }); await new Promise((x) => setTimeout(x, 400));
    }
  }
  async annulla() { await calcola("voce.annulla", {}); this.#giro++; this.#vai({ scarico: null }); }
  via() { this.lascia(); this.#giro++; }
}
/** `chat`: cambiando conversazione si smette, e il testo già scritto resta dov'era. */
export function useDettatura(chat) {
  const [, su] = useReducer((x) => x + 1, 0), d = useRef(); d.current ??= new Dettatura(su);
  useEffect(() => () => { d.current.cambia = () => {}; d.current.via(); }, []); useEffect(() => () => d.current.lascia(), [chat]); return d.current;
}

const FORMA = [0.45, 0.8, 1, 0.7, 0.4], FERME = [0.35, 0.65, 0.9, 0.55, 0.3];
/** Cinque barre che seguono la voce: si muovono da sole, senza ridisegnare il campo. */
function Barre({ voce }) {
  const d = useRef();
  useEffect(() => {
    const l = [...d.current.children], v = [0, 0, 0, 0, 0], metti = (i, x) => l[i].style.setProperty("height", 4 + 14 * x + "px");
    if (calmo()) return FERME.forEach((x, i) => metti(i, x));
    voce.barre = (x) => FORMA.forEach((k, i) => { const a = Math.min(1, x * k * (0.8 + Math.random() * 0.35)); v[i] += (a - v[i]) * (a > v[i] ? 0.7 : 0.35); metti(i, v[i]); }); voce.barre(voce.livello); return () => { voce.barre = null; };
  }, []);
  return html`<span class="voce-barre" aria-hidden="true" ref=${d}>${FORMA.map((_, i) => html`<i key=${i} />`)}</span>`;
}
export function TastoDetta({ voce, leggi, scrivi }) {
  const su = voce.fase === "ascolta", nome = su ? "Ferma la dettatura" : "Detta";
  useEffect(() => { if (!su) return; const k = (e) => { if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); voce.ferma(); } }; addEventListener("keydown", k, true); return () => removeEventListener("keydown", k, true); }, [su]);
  return html`<button type="button" class=${"voce-tasto premi" + (su ? " su" : "")} aria-label=${s(nome)} title=${s(nome)} aria-pressed=${su} disabled=${voce.fase === "scrive" || voce.scarico != null} onClick=${() => voce.tocca(leggi, scrivi)}>${su ? html`<${Barre} voce=${voce} />` : html`<${Icona} nome="mic" lato=${18} />`}${su && calmo() && html`<span>${s("In ascolto")}</span>`}</button>`;
}
/** Sotto il campo: che cosa sta succedendo, o perché non si può dettare. */
export function VoceSotto({ voce }) {
  const mb = megabyte(voce.peso);
  return html`${voce.fase === "chiede" && html`<${Chiede} titolo="Scaricare la dettatura?" testo=${f("Per scrivere ciò che dici serve un file di %lld MB. Si scarica una volta sola da Hugging Face, un servizio esterno, che vede l’indirizzo di rete del PC. La tua voce non esce mai dal PC: la trascrive WellCraft, qui. Puoi togliere il file in Impostazioni › Privacy.", mb)} fatto="Scarica" pericolo=${false} fai=${() => voce.scarica()} chiudi=${() => voce.no()} />`}
    <div class="voce-sotto" role="status">${voce.scarico != null ? html`<p>${f("Scarico la dettatura: %lld di %lld MB", megabyte(voce.scarico), mb)}</p><progress max=${voce.peso} value=${voce.scarico} /><${Tasto} tipo="collega" onClick=${() => voce.annulla()}>Annulla<//>` : voce.fase === "scrive" ? html`<p>${s("Trascrivo…")}</p>` : voce.pronta ? html`<p>${s("La dettatura è pronta: premi il microfono e parla.")}</p>` : voce.guasto ? html`<p>${s(voce.guasto)}</p>${voce.permesso && nellApp && html`<${Tasto} tipo="collega" onClick=${() => sistema("impostazioni_microfono")}>Apri le impostazioni di sistema<//>`}` : null}</div>`;
}
