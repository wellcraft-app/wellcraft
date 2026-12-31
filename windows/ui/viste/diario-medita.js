// «Medita» (mac/App/MacJournalTiles.swift, apple/App/Meditation.swift): percorsi letti frase per frase, respiri e pause. Il testo si legge sempre; i silenzi li tiene l'app.
import { html, useContext, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, scrivi, ricordo, nellApp } from "../nucleo.js";
import { s, f, italiano } from "../lingua.js";
import { oggi, adesso, orologio } from "../formati.js";
import { Icona, Tasto, Riquadro, Scheda } from "../componenti.js";
import { apertura, Pannello } from "../apertura.js";
import { useCambio } from "../movimento.js";
import { annuncia } from "../annuncio.js";
import { TESTI, VOCI } from "./diario-testi.js";

const L = italiano ? "it" : "en", audio = (x, i) => `${x.id}-${String(i + 1).padStart(2, "0")}-${L}`, haVoce = (x) => x.phrases.every((_, i) => VOCI.includes(audio(x, i)));
/** Nella versione da distribuire un percorso compare solo quando ha tutti i suoi audio (Meditation.swift:24); nel browser di prova anche senza, come nelle immagini del Mac. */
const percorsi = () => TESTI.paths.filter((p) => (!nellApp && !new URLSearchParams(location.search).has("pubblica")) || TESTI.sessions.filter((x) => x.path === p.id).every(haVoce));
const minutiDi = (x) => Math.max(1, Math.round(x.phrases.reduce((t, p) => t + p["voice_" + L] + p.pause, 0) / 60));
/** Prima i percorsi, con la seduta che tocca (la prima fra le meno ascoltate), poi i respiri e le pause. */
export function pause() {
  const fatte = {}; for (const e of get("mind.entries.list", { kind: "pause", limit: 200 })?.entries ?? []) if (e.prompt) fatte[e.prompt] = (fatte[e.prompt] ?? 0) + 1;
  const guidate = percorsi().map((p) => {
    const l = TESTI.sessions.filter((x) => x.path === p.id), q = (x) => fatte["guided:" + x.id] ?? 0, meno = Math.min(...l.map(q)), i = l.findIndex((x) => q(x) === meno), x = l[i], m = minutiDi(x);
    return { id: p.id, titolo: p[L], dettaglio: `${l.length > 1 ? f("Giorno %lld di %lld: %@", i + 1, l.length, x[L]) : p["about_" + L]} · ${f("%lld min", m)}`, icona: "mind", seduta: x, minuti: m };
  });
  return [...guidate, ...(get("mind.prompts")?.prompts ?? []).filter((p) => p.kind === "breathing" || p.kind === "pause").map((p) => ({ id: p.key, titolo: s(p.title), dettaglio: s(p.text), icona: p.kind === "pause" ? "pause" : "lungs" }))];
}
export function MeditaRiquadro({ c, inizia, tutte }) {
  const l = pause(), lato = c.dentro > 480, colonne = c.dentro > 640 ? 2 : 1, righe = lato ? c.righe(36) : c.righe(36, 124), p = l[0];
  return html`<${Riquadro} icona="lungs" titolo="Medita" area="mind"><div class=${`medita${lato ? " di-lato" : righe ? " con-righe" : ""}`}>
    ${p && html`<div class="medita-prossima"><b class="grande">${p.titolo}</b><small class="taglia" style=${{ WebkitLineClamp: 2 }}>${p.dettaglio}</small><span class="spazio" /><div><${Tasto} tipo="collega" etichetta=${`${s("Inizia")}, ${p.titolo}`} onClick=${() => inizia(p)}>Inizia<//><${Tasto} tipo="collega" onClick=${tutte}>Tutti i percorsi<//></div></div>`}
    ${righe > 0 && html`<ul style=${{ gridTemplateColumns: `repeat(${colonne}, minmax(0, 1fr))` }}>${l.slice(1, 1 + righe * colonne).map((x) => html`<li key=${x.id}><button type="button" title=${x.dettaglio} onClick=${() => inizia(x)}><${Icona} nome=${x.icona} lato=${18} /><b>${x.titolo}</b>${x.minuti && html`<small>${f("%lld min", x.minuti)}</small>`}</button></li>`)}</ul>`}</div><//>`;
}
/** Tutti i percorsi, i respiri e le pause, nel loro foglio. */
export function ElencoPause({ inizia }) {
  const l = pause(), gruppo = (titolo, voci) => voci.length > 0 && html`<${Scheda} titolo=${titolo} area="mind"><ul class="righe-pausa">${voci.map((p) => html`<li key=${p.id}><div><b>${p.titolo}</b><small>${p.dettaglio}</small></div><${Tasto} tipo="collega" etichetta=${`${s("Inizia")}, ${p.titolo}`} onClick=${() => inizia(p)}>Inizia<//></li>`)}</ul><//>`;
  return html`${gruppo("Meditazione guidata", l.filter((p) => p.seduta))}${gruppo("Respiro e pause", l.filter((p) => !p.seduta))}`;
}

/** Il lettore: una linea del tempo sola, fatta di voce e silenzi. Mettere in pausa ferma tutt'e due. */
function lettore(x, cambiato) {
  const inizi = []; let durata = 0; for (const p of x.phrases) { inizi.push(durata); durata += p["voice_" + L] + p.pause; }
  const chiave = "meditation.at." + x.id, frase = (t) => Math.max(0, inizi.findLastIndex((v) => v <= t + 0.01));
  let da = 0, era = 0, battito = 0, visto = 0, voce = null, detta = -1;
  const m = {
    inizi, durata, suona: false, i: 0, finita: false, qui: 0,
    vai(i) { m.finita = false; zitta(); m.i = i; m.qui = era = inizi[i]; if (m.suona) { da = performance.now(); parla(); } cambiato(); },
    inizia() {
      if (m.suona) return; if (m.finita) m.vai(0);
      m.suona = true; era = m.qui; da = visto = performance.now();
      if (voce && detta === m.i && voce.currentTime > 0) voce.play().catch(() => {}); else parla();
      battito = setInterval(batti, 250); cambiato();
    },
    ferma() { if (!m.suona) return; conta(); fermo(); voce?.pause(); if (!m.finita) ricordo.scrivi(chiave, String(m.qui)); cambiato(); },
    chiudi() { m.ferma(); zitta(); },
  };
  const zitta = () => { voce?.pause(); voce = null; detta = -1; }, fermo = () => { m.suona = false; clearInterval(battito); };
  const parla = () => { zitta(); detta = m.i; const a = audio(x, m.i); if (VOCI.includes(a)) { voce = new Audio(`voci/${a}.m4a`); voce.play().catch(() => {}); } };
  // Se dall'ultimo battito è passato troppo, il computer dormiva o l'app era ferma: quel tempo non si è ascoltato.
  const batti = () => { const t = performance.now(); if (t - visto > 5000) { fermo(); voce?.pause(); ricordo.scrivi(chiave, String(m.qui)); } else { visto = t; conta(); } cambiato(); };
  const conta = () => { m.qui = Math.min(durata, era + (performance.now() - da) / 1000); const i = frase(m.qui); if (i !== m.i) { m.i = i; parla(); } if (m.qui >= durata) { fermo(); m.finita = true; ricordo.scrivi(chiave, null); } };
  // Dove si era rimasti: solo su questo computer, perché dice che cosa si è fatto nel Diario.
  const t = +(ricordo.leggi(chiave) ?? 0); if (t > 5 && t < durata - 5) { m.i = frase(t); m.qui = era = inizi[m.i]; }
  return m;
}
export function Seduta({ seduta }) {
  const [, ridisegna] = useState(0), [m] = useState(() => lettore(seduta, () => ridisegna((v) => v + 1))), [legge, setLegge] = useState(false), [salvata, setSalvata] = useState(false), g = useContext(Pannello)?.gettone, d = useRef();
  useEffect(() => () => m.chiudi(), []);
  useEffect(() => { if (m.finita) scrivi("mind.entries.save", { kind: "pause", title: seduta[L], prompt: "guided:" + seduta.id, minutes: minutiDi(seduta), completed: true, date: oggi(), at: `${oggi()}T${adesso()}:00` }).then((r) => { setSalvata(r !== null); annuncia(s("Finita.")); }); }, [m.finita]);
  useCambio(d, m.i, "fade");
  const gira = () => (m.suona ? m.ferma() : m.inizia()), spazio = (e) => { if (e.key === " " && !e.target.closest("button")) { e.preventDefault(); gira(); } };
  // Lo spazio vale anche quando il fuoco è altrove nella pagina.
  useEffect(() => { const k = (e) => { if (!e.defaultPrevented && !e.target.closest?.("input, textarea, select, dialog")) spazio(e); }; addEventListener("keydown", k); return () => removeEventListener("keydown", k); }, []);
  return html`<section class="meditazione area-mind"><header><h2>${seduta[L]}</h2><button type="button" onClick=${() => apertura.indietro(g)}>${s("Chiudi")}</button></header>
    <div class="scena">${legge ? html`<ol>${seduta.phrases.map((p, i) => html`<li key=${i}><button type="button" class=${i === m.i ? "su" : ""} aria-current=${i === m.i ? "true" : null} title=${s("Riparte da questa frase")} onClick=${() => m.vai(i)}>${p[L]}</button></li>`)}</ol>` : html`<p ref=${d} aria-live="polite">${m.finita ? s(salvata ? "Finita. È fra le voci di oggi nel Diario." : "Finita.") : seduta.phrases[m.i][L]}</p>`}</div>
    <div class="avanza" role="progressbar" aria-label=${s("Avanzamento")} aria-valuemin="0" aria-valuemax=${Math.round(m.durata)} aria-valuenow=${Math.round(m.qui)} aria-valuetext=${f("%@ di %@", orologio(Math.floor(m.qui)), orologio(Math.floor(m.durata)))}><i><b style=${{ width: `max(5px, ${(m.qui / Math.max(1, m.durata)) * 100}%)` }} /></i><span><small>${orologio(Math.floor(m.qui))}</small><small>${orologio(Math.floor(m.durata))}</small></span></div>
    <div class="comandi-medita"><button type="button" class="suona" onClick=${gira}><${Icona} nome=${m.suona ? "pausa-piena" : "play"} lato=${22} />${s(m.suona ? "Pausa" : m.finita ? "Ricomincia" : m.qui > 0 ? "Riprendi" : "Inizia")}</button><button type="button" class="testo-intero" onClick=${() => setLegge(!legge)}>${s(legge ? "Una frase alla volta" : "Leggi tutto il testo")}</button></div>
    <small>${s(haVoce(seduta) ? "La voce è generata con l’IA." : "Versione di prova: la voce non c’è ancora.")}</small></section>`;
}
