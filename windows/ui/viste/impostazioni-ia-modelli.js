// I programmi e i modelli della propria IA (mac/App/AssistantModels.swift e la parte «Chi risponde» di AssistantTalk.swift). Le preferenze restano su questo computer.
// Serve alle Impostazioni e alla chat. I programmi li trova il nucleo di Windows (windows/ponte/src/assistente.rs).
import { calcola, notifica, ricordo } from "../nucleo.js";
import { s, f } from "../lingua.js";

export const PROGRAMMI = [
  { id: "claude", nome: "Claude", programma: "Claude Code", accesso: "claude auth login", sito: "https://claude.com/claude-code" },
  { id: "chatgpt", nome: "ChatGPT", programma: "Codex", accesso: "codex login", sito: "https://developers.openai.com/codex" },
];
export const programma = (k) => PROGRAMMI.find((p) => p.id === k) ?? null;
export const SEZIONI = [["today", "Oggi"], ["training", "Allenamento"], ["nutrition", "Nutrizione"], ["health", "Salute"], ["mind", "Diario"]];
const leggiJ = (k, d) => { try { return JSON.parse(ricordo.leggi(k)) ?? d; } catch { return d; } }, scriviJ = (k, v) => ricordo.scrivi(k, v == null ? null : JSON.stringify(v));

// ── I modelli. Claude, i nomi brevi: portano sempre all'ultima versione. Poi le versioni precise, con quella di Claude Code da cui esistono.
const BREVI = ["sonnet", "opus", "fable", "haiku"];
const PRECISI = [["claude-sonnet-5-6", "2.1.354"], ["claude-opus-5-6", "2.1.354"], ["claude-fable-5-2", "2.1.321"], ["claude-haiku-5-5", "2.1.327"], ["claude-sonnet-5-5", "2.1.327"], ["claude-opus-5-5", "2.1.327"], ["claude-fable-5-1", "2.1.257"], ["claude-fable-5", "2.1.327"],
  ["claude-sonnet-5", "2.1.327"], ["claude-opus-5", "2.1.327"], ["claude-opus-4-8", "2.1.327"], ["claude-opus-4-7", "2.1.327"], ["claude-opus-4-6", "2.1.327"], ["claude-sonnet-4-6", "2.1.327"], ["claude-opus-4-5", "2.1.327"], ["claude-haiku-4-5", "2.1.327"]];
let versione = "", codex = [];
const maiuscolo = (x) => x.charAt(0).toUpperCase() + x.slice(1);
const almeno = (v) => { if (!versione) return false; const a = versione.split(".").map(Number), b = v.split(".").map(Number); for (let i = 0; i < 3; i++) if ((a[i] || 0) !== (b[i] || 0)) return (a[i] || 0) > (b[i] || 0); return true; };
const impegni = (id) => (["claude-opus-4-5", "claude-haiku-4-5"].includes(id) ? [] : ["claude-opus-4-6", "claude-sonnet-4-6"].includes(id) ? ["low", "medium", "high", "max"] : ["low", "medium", "high", "xhigh", "max"]);
const nudo = (id) => id.replace(/\[1m\]$/, "").replace(/-\d{8}$/, "");
/** «claude-opus-5-6» → «Opus 5.6». Un nome che non è fatto così resta com'è. */
export function nomeModello(id) { if (BREVI.includes(id)) return maiuscolo(id); const p = nudo(id).split("-"); return p.length > 2 && p[0] === "claude" && p.slice(2).every((x) => /^\d+$/.test(x)) ? `${maiuscolo(p[1])} ${p.slice(2).join(".")}` : id; }
const imparati = () => { const d = leggiJ("assistant.claude.alias", {}); return versione && d.programma === versione ? d : {}; };
/** L'inizio di ogni risposta dice quale modello è partito: così «Opus» diventa «Opus 5.6». */
export function impara(chiesto, modello, versioneProgramma) {
  if (versioneProgramma) versione = versioneProgramma;
  if (BREVI.includes(chiesto) && modello.startsWith("claude-") && versione) scriviJ("assistant.claude.alias", { ...imparati(), programma: versione, [chiesto]: nudo(modello) });
}
const salvato = (k) => ricordo.leggi("assistant.model." + k);
export const breve = (m) => BREVI.includes(m.id);
/** Falso: gli ultimi modelli ci sono, ma questo Claude Code non li conosce ancora. */
export const aggiornato = () => !versione || almeno("2.1.354");
export function modelli(k) {
  if (k !== "claude") return codex.length ? codex : [{ id: "", name: "", efforts: [] }];
  const noti = imparati(), mio = salvato(k), m = (id, da = id) => ({ id, name: nomeModello(da), efforts: impegni(da) });
  const l = [...BREVI.map((a) => m(a, noti[a] ?? a)), ...PRECISI.filter(([id, da]) => id === mio || (almeno(da) && !BREVI.some((b) => noti[b] === id))).map(([id]) => m(id))];
  return mio && !l.some((x) => x.id === mio) ? [...l, m(mio)] : l;
}
export const scelta = (k, m) => { const e = ricordo.leggi(`assistant.effort.${k}.${m.id}`); return { kind: k, model: m.id, name: m.name, effort: m.efforts.includes(e) ? e : null }; };
export const etichetta = (p) => { const n = programma(p.kind)?.nome ?? p.kind; return p.name ? `${n} · ${p.name}` : n; };
export const uguale = (a, b) => a.kind === b.kind && a.model === b.model;
export const NOMI_IMPEGNO = { none: "Minimo", minimal: "Minimo", low: "Basso", medium: "Medio", high: "Elevato", xhigh: "Molto alto", max: "Massimo" };
export const impegno = (e) => (NOMI_IMPEGNO[e] ? s(NOMI_IMPEGNO[e]) : maiuscolo(e));

// ── Chi risponde.
const seguono = [];
/** Avvisa appena la persona cambia programma o dice «Non usarla più qui»: ciò che è in corso si ferma subito, senza aspettare un cambio nei dati. */
export const alCambioIA = (fn) => seguono.push(fn);
globalThis.addEventListener?.("storage", (e) => { if (e.key === "assistant.kind") for (const x of seguono) x(); });   // da un'altra finestra
export const ia = {
  /** Il programma scelto; null finché la persona non collega la sua IA. */
  get scelta() { const k = ricordo.leggi("assistant.kind"); return programma(k) ? k : null; },
  /** I programmi installati, collegati all'account e con «Ho controllato». Quello in uso c'è sempre. */
  pronti: new Set(),
  controllato: (k) => ricordo.leggi("assistant.checked." + k) === "sì",
  /** Gli si può mandare qualcosa: è il programma in uso, oppure un altro con «Ho controllato». Senza una IA in uso, a nessuno. */
  ammesso(k) { return this.scelta !== null && (k === this.scelta || this.controllato(k)); },
  segnaControllato(k, v) { ricordo.scrivi("assistant.checked." + k, v ? "sì" : null); notifica(); },
  /** missing | loggedOut | ready */
  async stato(k) {
    const t = await calcola("assistente.trova"); if (!t.ok || !t.data?.[k]) return "missing";
    const a = await calcola("assistente.accesso", { programma: k }); return a.ok && a.data === true ? "ready" : "loggedOut";
  },
  async guarda() {
    const fuori = new Set(); let perso = null;
    for (const { id } of PROGRAMMI) {
      const st = await this.stato(id); if (st === "missing") continue;
      if (id !== this.scelta) { if (!this.controllato(id) || st !== "ready") continue; } else if (st !== "ready") { perso = id; continue; }
      await this.carica(id); fuori.add(id);
    }
    if (perso && !fuori.size) fuori.add(perso);   // quello scelto si è scollegato: resta, e la chat dice come ricollegarlo
    this.pronti = fuori; notifica();
  },
  async carica(k) {
    if (k === "claude" && !versione) await this.rileggi();
    if (k === "chatgpt" && !codex.length) { const r = await calcola("assistente.modelli"); if (r.ok && Array.isArray(r.data)) codex = r.data.map((m) => ({ ...m, efforts: m.efforts ?? [] })); }
  },
  /** Claude Code si aggiorna anche mentre WellCraft è aperta. */
  async rileggi() { const r = await calcola("assistente.versione", { programma: "claude" }), v = String(r.data ?? "").split(" ")[0]; if (r.ok && /^\d/.test(v) && v !== versione) { versione = v; notifica(); } },
  usa(k) { if (k === this.scelta) return; ricordo.scrivi("assistant.kind", k); if (k) { this.pronti = new Set([...this.pronti, k]); this.carica(k).then(notifica); } for (const x of seguono) x(); notifica(); },
  /** Il predefinito di ogni programma, con il suo impegno. */
  ricordata(k) { const l = modelli(k), m = salvato(k); return scelta(k, l.find((x) => x.id === m) ?? l[0]); },
  /** Il modello voluto per una sola sezione; senza, vale quello di tutte. */
  propria(pagina) { const x = leggiJ("assistant.section." + pagina, null); if (!x || !programma(x.kind)) return null; const m = modelli(x.kind).find((y) => y.id === x.model); return m ? { ...x, name: m.name } : x; },
  preferita(pagina) { return this.propria(pagina) ?? this.ricordata(this.scelta ?? "claude"); },
  preferisci(p, pagina) {
    if (pagina) scriviJ("assistant.section." + pagina, p);
    else { ricordo.scrivi("assistant.model." + p.kind, p.model); ricordo.scrivi(`assistant.effort.${p.kind}.${p.model}`, p.effort); if (p.kind !== this.scelta) ricordo.scrivi("assistant.kind", p.kind); }
    notifica();
  },
  /** Tutti i modelli dei programmi collegati. */
  get scelte() { return PROGRAMMI.filter((p) => this.pronti.has(p.id)).flatMap((p) => modelli(p.id).map((m) => scelta(p.id, m))); },
  // Pareri di altri modelli.
  massimo: 3,
  get pareri() { return leggiJ("assistant.opinions", []); }, set pareri(l) { scriviJ("assistant.opinions", l); notifica(); },
  get finaleSempre() { return ricordo.leggi("assistant.final.asked") !== "sì"; }, set finaleSempre(v) { ricordo.scrivi("assistant.final.asked", v ? null : "sì"); notifica(); },
};

/** Le voci del menu dei modelli, divise per programma: di Claude prima i nomi che seguono l'ultima versione, poi le versioni precise. */
export function vociModelli(ora, scegli) {
  return PROGRAMMI.filter((p) => ia.pronti.has(p.id)).flatMap((p) => {
    const tutti = modelli(p.id), precisi = p.id === "claude" ? tutti.filter((m) => !breve(m)) : [], voce = (m) => ({ testo: m.name || p.nome, scelto: ora?.kind === p.id && ora.model === m.id, fai: () => scegli(scelta(p.id, m)) });
    return [{ titolo: p.id === "claude" ? "Claude, sempre l’ultima versione" : p.nome }, ...tutti.filter((m) => !precisi.includes(m)).map(voce), ...(precisi.length ? [{ titolo: "Claude, versione precisa" }, ...precisi.map(voce)] : []), ...(p.id === "claude" && !aggiornato() ? [{ titolo: "Per Opus 5.6 e Sonnet 5.6 aggiorna Claude Code" }] : [])];
  });
}
/** Quanto ragiona. */
export const vociImpegno = (m, ora, scegli) => [{ testo: m.effort ? f("Predefinito (%@)", impegno(m.effort).toLowerCase()) : "Predefinito", scelto: !ora, fai: () => scegli(null) }, ...m.efforts.map((e) => ({ testo: impegno(e), scelto: ora === e, fai: () => scegli(e) })), null, { titolo: "Più impegno: più lento, e consuma di più il tuo abbonamento" }];
/** Le spunte su chi dà un parere. */
export const vociPareri = (scelte, accese, metti) => PROGRAMMI.flatMap((p) => { const l = scelte.filter((x) => x.kind === p.id); return l.length ? [{ titolo: p.nome }, ...l.map((x) => { const si = accese.some((y) => uguale(x, y)); return { testo: x.name || p.nome, scelto: si, spento: !si && accese.length >= ia.massimo, fai: () => metti(x, !si) }; })] : []; });
