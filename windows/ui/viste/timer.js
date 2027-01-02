// Il timer (mac/App/DeskTimer.swift): Tabata, EMOM, AMRAP, For Time e misto, più le sequenze di mobilità. Il tempo si legge dall'orologio, non si
// conta: con la finestra nascosta o il computer occupato resta esatto. Lo stato è nel nucleo (`training.state`), con le stesse voci del telefono e del Mac.
//   timer            lo stato e i comandi · useTimer()  ridisegna chi lo usa quando cambia qualcosa che si vede
//   PillolaTimer     in piccolo, dalle altre pagine (sta nel guscio) · TimerInCorso{c}  in grande, dentro il suo riquadro
import { html, useEffect, useReducer, useRef, useState } from "../terze/preact-htm.js";
import { get, leggi, prova, calcola, alCambio, mostraErrore } from "../nucleo.js";
import { nav } from "../nav.js";
import { s, f } from "../lingua.js";
import { Icona, Tasto, Spunta } from "../componenti.js";
import { FiguraStretching } from "../figura.js";
import { Presenza, calmo, useTrapasso } from "../movimento.js";
import { marca } from "./attivita-comune.js";
import { posizioni, perNucleo, lati } from "./attivita-stretching.js";
import { dopoRegistrato } from "./attivita-piani.js";

export const orario = (x) => { const p = (v) => String(v).padStart(2, "0"); return x >= 3600 ? `${Math.floor(x / 3600)}:${p(Math.floor(x / 60) % 60)}:${p(x % 60)}` : `${Math.floor(x / 60)}:${p(x % 60)}`; };
const adesso = () => Date.now() / 1000, somma = (l) => l.reduce((t, x) => t + (x.secondi ?? 0), 0);

// ── Impostazioni dell'allenamento, le stesse del telefono: si riscrivono tutte insieme.
const BASE = { rest_default: 90, auto_rest: true, sound: true, bar_kg: 20, rir_default: 2, hide_warm_done: false };
const conBase = (v) => Object.fromEntries(Object.entries(BASE).map(([k, d]) => [k, v?.[k] ?? d]));
export const impostazioniAllenamento = () => conBase(get("training.state.get", { key: "settings" })?.value);
let filaAllenamento = Promise.resolve();
/** `x`: ciò che cambia, o una funzione che lo ricava dai valori di adesso. Lettura e scrittura sono un passo solo, uno alla volta: due modifiche vicine
 *  valgono entrambe. Se la lettura non riesce non si scrive, o tornerebbero i valori di partenza. */
export const cambiaAllenamento = (x) => (filaAllenamento = filaAllenamento.then(async () => {
  const l = await calcola("training.state.get", { key: "settings" }), v = conBase(l.data?.value), r = l.ok ? await prova("training.state.set", { key: "settings", value: { ...v, ...(typeof x === "function" ? x(v) : x) } }) : l;
  if (!r.ok) mostraErrore(r.error); return r;
}));

// ── Il segnale: un tocco di vetro fatto con Web Audio, al posto del «Glass» del Mac. I segnali si prenotano sull'orologio dell'audio, che non rallenta
// quando la finestra è nascosta: arrivano al secondo giusto anche così.
let audio = null, prenotati = [];
function tocco(quando) {
  const uscita = audio.createGain(); uscita.connect(audio.destination);
  for (const [hz, forza, dura] of [[1318.5, 0.26, 1.1], [2637, 0.12, 0.8], [3951, 0.06, 0.45], [6644, 0.025, 0.2]]) {
    const o = audio.createOscillator(), g = audio.createGain(); o.frequency.value = hz; g.gain.setValueAtTime(0.0001, quando); g.gain.exponentialRampToValueAtTime(forza, quando + 0.004); g.gain.exponentialRampToValueAtTime(0.0001, quando + dura);
    o.connect(g).connect(uscita); o.start(quando); o.stop(quando + dura + 0.05); prenotati.push(o);
  }
}
const zitto = () => { for (const o of prenotati) try { o.stop(); } catch { /* già finito */ } prenotati = []; };
/** Riprende l'audio (serve un gesto della persona) e prenota i segnali che mancano. */
async function prenota() {
  zitto(); if (!timer.gira) return;
  const v = (await leggi("training.state.get", { key: "settings" }))?.value; if (!conBase(v).sound || !timer.gira) return;
  audio ??= new AudioContext();
  if (audio.state !== "running") { await Promise.race([audio.resume(), new Promise((si) => setTimeout(si, 300))]).catch(() => {}); if (audio.state !== "running") { addEventListener("pointerdown", prenota, { once: true, capture: true }); addEventListener("keydown", prenota, { once: true, capture: true }); return; } }
  zitto(); if (!timer.gira) return;
  const via = timer.passati(true), ora = audio.currentTime; let fine = 0;
  for (const x of timer.passi) { if (x.secondi == null) break; fine += x.secondi; if (fine > via) tocco(ora + fine - via); }
}

// ── Lo stato
const VOCI = { timer: "timer2", stretch: "stretch" }, ascolta = new Set(), avvisa = () => { for (const x of ascolta) x(); };
let orologio = null, scritture = 0;
const metti = async (k, value) => { scritture++; try { return await (value ? prova("training.state.set", { key: VOCI[k], value }) : prova("training.state.clear", { key: VOCI[k] })); } finally { scritture--; } };
const riposo = () => ({ tipo: null, nome: "", modo: "", passi: [], items: [], giri: [], base: null, finitoA: null, trascorsi: 0, pausa: false, guasto: null, riprova: null, registrata: null, fase: {} });
let parte = false, salvando = false, riprovo = null;
export const timer = {
  ...riposo(),
  get totale() { return this.passi.some((x) => x.secondi == null) ? null : somma(this.passi); },
  /** La sequenza in corso è una seduta della programmazione. */
  get prevista() { return this.tipo === "stretch" && this.base?.plan_session_id != null; },
  get vista() { return this.tipo === "stretch" ? "trainMobility" : "trainIntervals"; },
  get gira() { return !!this.tipo && !this.pausa && !this.fase.finito; },
  passati(esatti) { const x = Math.max(0, (this.base.paused_at ?? adesso()) - this.base.start - (this.base.paused_total ?? 0)); return esatti ? x : Math.floor(x); },

  /** All'avvio, o quando lo stato è cambiato altrove: un timer lasciato acceso riprende dal punto giusto. */
  async sveglia() {
    if (scritture || this.riprova) return;   // ciò che non è ancora scritto vale più di ciò che c'è nell'archivio
    const lette = await Promise.all(["interval", VOCI.timer, VOCI.stretch].map((key) => calcola("training.state.get", { key }))); if (scritture || this.riprova) return;
    if (lette.some((r) => !r.ok)) { riprovo ??= setTimeout(() => { riprovo = null; this.sveglia(); }, 5000); return; }   // «non si legge» non è «non c'è»: resta com'è
    const [vecchio, a, b] = lette.map((r) => r.data);
    if (vecchio?.value) prova("training.state.clear", { key: "interval" });
    const tipo = a?.value ? "timer" : b?.value ? "stretch" : null, base = a?.value ?? b?.value ?? null;
    if (!tipo) { if (this.tipo) this.riposa(); } else if (tipo !== this.tipo || JSON.stringify(base) !== JSON.stringify(this.base)) await this.carica(tipo, base);
  },
  /** Falso se ce n'è già uno in corso, o se il nucleo rifiuta le misure. */
  async avvia(nome, modo, config) {
    if (this.tipo || parte) return false; parte = true;
    try {
      const r = await calcola("training.timer.build", { ...config, mode: modo }); if (!r.ok) { this.guasto = r.error.message; avvisa(); return false; }
      return await this.comincia("timer", { name: nome, mode: modo, segments: r.data.segments ?? [], total_s: r.data.total_s ?? null, laps: [] });
    } finally { parte = false; }
  },
  /** `seduta`: quella della programmazione da cui si parte, che alla fine risulta fatta. */
  async segui(nome, items, seduta = null) {
    if (this.tipo || parte || !items.length) return false; parte = true;
    try { return await this.comincia("stretch", { name: nome, items: items.map(perNucleo), ...(seduta != null ? { plan_session_id: seduta } : {}) }); } finally { parte = false; }
  },
  /** Parte solo se è scritto. `start` si sposta saltando le fasi; `started` è l'ora vera, quella dello Storico. */
  async comincia(tipo, dati) {
    const via = adesso(), base = { ...dati, start: via, started: via, paused_total: 0 }, r = await metti(tipo, base); if (!r.ok) { mostraErrore(r.error); return false; }
    await this.carica(tipo, base); return true;
  },
  alterna() { const b = { ...this.base }; if (b.paused_at != null) { b.paused_total = (b.paused_total ?? 0) + adesso() - b.paused_at; delete b.paused_at; } else b.paused_at = adesso(); this.salvaStato(b); },
  avanti() { if (this.fase.restano != null) this.salvaStato({ ...this.base, start: this.base.start - this.fase.restano }); },
  /** All'inizio di questa fase, o di quella prima se è appena cominciata. */
  indietro() { const i = this.fase.dentro > 2 ? this.fase.i : Math.max(0, this.fase.i - 1); this.salvaStato({ ...this.base, start: (this.base.paused_at ?? adesso()) - (this.base.paused_total ?? 0) - somma(this.passi.slice(0, i)) }); },
  giro() { this.giri = [...this.giri, this.passati()]; this.salvaStato(this.base); },
  /** For Time e AMRAP: la persona ha finito. */
  fine() { this.finitoA = this.passati(); this.salvaStato(this.base); },
  async scarta() { const t = this.tipo; if (!t) return true; const r = await metti(t, null); if (!r.ok) { this.fallito(r.error, () => this.scarta()); return false; } this.riposa(); return true; },
  /** Non è scritto: il timer resta com'è sullo schermo e si può riprovare. */
  fallito(e, riprova) { this.guasto = e.message; this.riprova = riprova; avvisa(); },
  /** Scrive l'attività nello Storico. Se non riesce, il timer resta dov'è e lo si può riprovare. Il nucleo non riconosce i doppioni: due clic valgono uno. */
  async salva() {
    if (salvando) return; salvando = true; avvisa();
    try { await this.registra(); } finally { salvando = false; avvisa(); }
  },
  get salvando() { return salvando; },
  /** Una finestra alla volta: con due, tutte e due guarderebbero lo Storico prima che l'altra abbia scritto. */
  registra() { const fai = () => this.registraSolo(); return globalThis.navigator?.locks ? navigator.locks.request("wellcraft.timer", fai) : fai(); },
  async registraSolo() {
    const { tipo, base, giri, modo } = this; if (!tipo) return;
    const c = await calcola("training.state.get", { key: VOCI[tipo] }); if (!c.ok) { this.fallito(c.error, () => this.salva()); return; }
    if (c.data?.value?.started !== base.started) { this.guasto = this.riprova = null; return this.sveglia(); }   // un'altra finestra l'ha già salvato e chiuso
    const a = { kind: tipo, name: modo === "amrap" && giri.length ? this.nome + f(" · %lld giri", giri.length) : this.nome, started_at: marca(new Date((base.started ?? base.start) * 1000)), duration_s: Math.min(this.finitoA ?? this.passati(), this.totale ?? Infinity) };
    if (modo === "fortime" && giri.length) a.splits_s = giri.map((x, i) => x - (giri[i - 1] ?? 0));
    if (this.registrata === null) {
      // Salvato prima di una chiusura, ma il timer era rimasto acceso: l'attività c'è già, e si riconosce dall'ora d'inizio al secondo.
      const l = await calcola("training.history.list", { kind: tipo, month: a.started_at.slice(0, 7) }); if (!l.ok) { this.fallito(l.error, () => this.salva()); return; }
      this.registrata = (l.data ?? []).find((x) => String(x.started_at).slice(0, 19) === a.started_at)?.id ?? null;
    }
    if (this.registrata === null) {
      scritture++; let r; try { r = await prova("training.activity.save", a); } finally { scritture--; }
      if (!r.ok) { this.fallito(r.error, () => this.salva()); return; } this.registrata = r.data?.id ?? 0;
    }
    const id = this.registrata, r = await metti(tipo, null); if (!r.ok) { this.fallito(r.error, () => this.salva()); return; }   // è già nello Storico: riprovando si chiude soltanto
    this.riposa(); if (tipo === "stretch") dopoRegistrato(id, "mobility", base.plan_session_id ?? null);
  },
  async carica(tipo, base) {
    const cat = tipo === "stretch" ? await leggi("training.stretch.positions") : null;
    Object.assign(this, riposo(), { tipo, base, nome: base.name ?? "", modo: tipo === "stretch" ? "stretch" : base.mode ?? "", giri: base.laps ?? [], finitoA: base.ended_s ?? null });
    if (tipo === "timer") this.passi = (base.segments ?? []).map((x) => ({ testo: s(x.label ?? ""), che: x.kind, secondi: x.seconds ?? null, giro: x.round ?? 0, giri: x.rounds ?? 0 }));
    else { this.items = posizioni(base.items, cat ?? []); this.passi = this.items.flatMap((p) => Array.from({ length: lati(p) }, (_, i) => ({ testo: s(p.name), che: "work", secondi: p.seconds, giro: lati(p) > 1 ? i + 1 : 0, giri: lati(p) > 1 ? 2 : 0 }))); }
    this.batti(true); this.corri();
  },
  riposa() { clearInterval(orologio); orologio = null; Object.assign(this, riposo()); zitto(); avvisa(); },
  salvaStato(b) {
    const extra = this.tipo === "timer" ? { laps: this.giri, ...(this.finitoA != null ? { ended_s: this.finitoA } : {}) } : {};
    this.base = { ...b, ...extra }; this.batti(true); this.corri(); return this.scrivi();
  },
  async scrivi() {
    const { tipo, base } = this, r = await metti(tipo, base); if (this.base !== base) return;   // intanto è cambiato ancora: conta l'ultima scrittura
    if (r.ok) { this.guasto = this.riprova = null; avvisa(); } else this.fallito(r.error, () => this.scrivi());
  },
  /** L'orologio gira solo quando serve. */
  corri() { clearInterval(orologio); orologio = this.gira ? setInterval(() => this.batti(), 100) : null; prenota(); },
  batti(sempre) {
    // Finito con l'app chiusa: il conto si ferma alla fine del timer, non all'ora in cui la si riapre.
    const ora = Math.min(this.finitoA ?? this.passati(), this.totale ?? Infinity); if (!sempre && ora === this.trascorsi) return;
    this.trascorsi = ora; this.pausa = this.base.paused_at != null; this.fase = this.dove(ora);
    if (this.fase.finito && orologio) { clearInterval(orologio); orologio = null; }
    avvisa();
  },
  /** Dove si è dopo `x` secondi. */
  dove(x) {
    let via = 0;
    for (const [i, p] of this.passi.entries()) {
      if (p.secondi != null && x >= via + p.secondi) { via += p.secondi; continue; }
      const poi = this.passi[i + 1];
      return { testo: p.testo, che: p.che, poi: poi ? (poi.secondi != null ? `${poi.testo}, ${orario(poi.secondi)}` : poi.testo) : "", restano: p.secondi != null ? via + p.secondi - x : null, dentro: x - via, giro: p.giro, giri: p.giri, i, finito: this.finitoA != null };
    }
    return { testo: s("Finito"), che: "", poi: "", restano: null, dentro: 0, giro: 0, giri: 0, i: Math.max(0, this.passi.length - 1), finito: true };
  },
};
export function useTimer() { const [, su] = useReducer((x) => x + 1, 0); useEffect(() => { ascolta.add(su); return () => ascolta.delete(su); }, []); return timer; }
let svegliato = false;
/** Il guscio lo chiama una volta: riprende un timer lasciato acceso e segue ciò che arriva dagli altri dispositivi. */
export function accendiTimer() { if (svegliato) return; svegliato = true; timer.sveglia(); alCambio(() => timer.sveglia()); }
const cifre = (p) => orario(p.finito ? timer.trascorsi : p.restano ?? p.dentro);

// ── In piccolo
/** Il timer in corso quando si guarda altro: fase e secondi, un clic e si torna lì. */
export function PillolaTimer() {
  const t = useTimer(), p = t.fase; useEffect(accendiTimer, []);
  return html`<${Presenza} su=${!!t.tipo && nav.vista !== t.vista} tipo="basso" ritmo="pop" classe="posto-pillola">${t.tipo && html`<button type="button" class="pillola-timer area-training" title=${s("Torna al timer")} aria-label=${`${s("Timer")}, ${t.nome}, ${p.testo}`} onClick=${() => nav.mostra(t.vista)}><${Icona} nome=${t.pausa ? "pause" : "timer"} lato=${17} /><span>${p.testo}</span><b class="cifre">${cifre(p)}</b></button>`}<//>`;
}

// ── In grande
/** La fase in corso, leggibile da lontano, con i soli comandi che servono adesso. */
export function TimerInCorso({ c }) {
  const t = useTimer(), p = t.fase, aperta = !!get("training.workout.active"), suono = impostazioniAllenamento().sound, [ferma, setFerma] = useState(false), domanda = useRef(), tela = useRef();
  useTrapasso(() => tela.current, ferma, "pop", { sfuma: ":scope > .comandi-timer" });
  useEffect(() => { if (ferma) domanda.current?.querySelector("button")?.focus(); }, [ferma]);
  if (!t.tipo) return null;
  let i = p.i, item = null; if (t.tipo === "stretch") { for (const x of t.items) { if (i < lati(x)) { item = x; break; } i -= lati(x); } item ??= t.items.at(-1); }
  const sotto = p.finito ? t.nome : [t.tipo === "stretch" ? p.giri === 2 && s(p.giro === 1 ? "primo lato" : "secondo lato") : p.giri > 1 && f("Giro %lld di %lld", p.giro, p.giri), t.giri.length > 0 && f("%lld giri segnati", t.giri.length), p.poi && f("Poi: %@", p.poi)].filter(Boolean).join(" · ") || t.nome;
  const comandi = () => html`<div class="comandi-timer"><${Tasto} tipo="primario" onClick=${() => t.alterna()}><${Icona} nome=${t.pausa ? "play" : "pausa-piena"} lato=${19} />${s(t.pausa ? "Riprendi il timer" : "Pausa")}<//>
    ${(t.modo === "fortime" || t.modo === "amrap") && html`<${Tasto} onClick=${() => t.giro()}>Segna un giro<//>`}${t.modo === "fortime" && html`<${Tasto} onClick=${() => t.fine()}>Ho finito<//>`}
    ${t.passi.length > 1 && html`<button type="button" class="tasto tondo" aria-label=${s("Fase precedente")} title=${s("Fase precedente")} onClick=${() => t.indietro()}><${Icona} nome="left" lato=${17} /></button><button type="button" class="tasto tondo" disabled=${p.restano == null} aria-label=${s("Fase successiva")} title=${s("Fase successiva")} onClick=${() => t.avanti()}><${Icona} nome="right" lato=${17} /></button>`}
    <span class="spazio" /><${Spunta} titolo="Suono" acceso=${suono} cambia=${async (v) => { await cambiaAllenamento({ sound: v }); prenota(); }} /><${Tasto} onClick=${() => setFerma(true)}>Ferma<//></div>`;
  const chiede = () => html`<div class="comandi-timer" ref=${domanda} role="group" aria-label=${s("Fermare il timer?")} onKeyDown=${(e) => { if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); setFerma(false); } }}><b>${s("Fermare il timer?")}</b><span class="spazio" /><${Tasto} onClick=${() => setFerma(false)}>Continua<//><${Tasto} pericolo onClick=${() => t.scarta()}>Ferma senza salvare<//><${Tasto} tipo="primario" disabled=${t.trascorsi < 10 || t.salvando} onClick=${() => t.salva()}>Ferma e salva<//></div>`;
  // Con una seduta aperta il timer ne fa parte: si chiude e basta, ma lo si può salvare a parte.
  const finito = () => html`<div class="comandi-timer">${aperta && html`<small>${s("Hai una seduta aperta: questo timer ne fa già parte.")}</small>`}<span class="spazio" /><${Tasto} disabled=${t.salvando} onClick=${() => (aperta ? t.salva() : t.scarta())}>${aperta ? "Salva a parte" : "Non salvare"}<//><${Tasto} tipo="primario" disabled=${t.salvando} onClick=${() => (aperta ? t.scarta() : t.salva())}>${aperta ? "Chiudi" : "Salva nello storico"}<//></div>`;
  return html`<div class="timer-in-corso" ref=${tela}><div class="fase" role="timer" aria-label=${`${p.testo}, ${orario(p.restano ?? t.trascorsi)}. ${sotto}`}>${item && c.dentro > 520 && html`<${FiguraStretching} nome=${item.name} zona=${item.zone} largo=${Math.min(210, c.interno - 76)} animata=${!t.pausa && !calmo()} sinistra=${p.giri === 2 ? p.giro === 2 : undefined} />`}
      <div><b class="grande" aria-hidden="true">${p.testo}</b><strong aria-hidden="true" class=${`${c.alto ? "alte" : ""}${p.che === "rest" || p.finito ? " ferme" : ""}`}>${cifre(p)}</strong><p class="sub cifre" aria-hidden="true">${sotto}</p>${item && !p.finito && html`<p class="come">${s(item.how)}</p>`}</div></div>
    ${!p.finito && t.totale > 0 && html`<div class="passati" aria-hidden="true"><i style=${{ width: Math.min(1, t.trascorsi / t.totale) * 100 + "%" }} /></div>`}${t.guasto && html`<small class="timer-guasto" role="alert">${t.guasto}${t.riprova && html`<${Tasto} disabled=${t.salvando} onClick=${() => t.riprova?.()}>Riprova<//>`}</small>`}
    ${p.finito ? finito() : ferma ? chiede() : comandi()}</div>`;
}
