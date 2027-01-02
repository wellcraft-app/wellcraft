// Collegamento con il nucleo Rust, con le regole di apple/App/Core.swift.
//   get(cmd, args)      lettura dentro il disegno: il dato, oppure `undefined` finché non è arrivato. Resta in memoria finché i dati non cambiano.
//   attende(...)        vero se una delle letture non è ancora arrivata
//   erroreDi(cmd, args) l'errore di una lettura, da mostrare sul posto
//   await prova(…)      scrittura: { ok, data | error }, per gestire l'errore sul posto
//   await scrivi(…)     scrittura: i dati, oppure null se il nucleo rifiuta (l'errore appare in una finestra)
//   await leggi(…)      lettura fuori dal disegno (per esempio dentro un clic)
import { oggi, adesso } from "./formati.js";
import { nucleo as traduci, lingua, s } from "./lingua.js";

const tauri = window.__TAURI__?.core;
export const nellApp = !!tauri;

// ── Ridisegno: una sola iscrizione, alla radice. Le notifiche dello stesso istante diventano un solo disegno.
let disegna = () => {}, inCoda = false;
export const alDisegno = (fn) => { disegna = fn; };
export function notifica() { if (inCoda) return; inCoda = true; queueMicrotask(() => { inCoda = false; disegni++; disegna(); }); }

const GIORNO = new Set(["today.day", "today.days", "today.month"]);
// I testi dei permessi, e le quantità scritte a mano: «1.500 g» vale come nei campi (`aNumero`), dove decide solo la lingua dell'app.
const LINGUA = /^((privacy|labs)\.|pantry\.(parse|add_text|from_shopping)$|nutrition\.diary\.parse_text$)/;
const completa = (cmd, args) => ({ ...(GIORNO.has(cmd) ? { today: oggi() } : {}), ...(LINGUA.test(cmd) ? { lang: lingua } : {}), ...args });
/** Questa finestra, fra quelle aperte: dopo una scrittura il programma avvisa le altre con l'evento `dati`. */
const io = Math.random().toString(36).slice(2);
async function chiama(cmd, args, da = null) {
  try {
    const q = { cmd, args: completa(cmd, args), ...(tauri && da ? { da } : {}) };
    const r = tauri ? await tauri.invoke("chiama", q) : await (await fetch("/chiama", { method: "POST", body: JSON.stringify(q) })).json();
    return r.ok ? r : { ok: false, error: { code: r.error?.code ?? "core", message: r.error?.message ? traduci(r.error.message) : s("Errore sconosciuto") } };
  } catch { return { ok: false, error: { code: "core", message: s("Il nucleo non ha risposto") } }; }
}
/** Funzioni del computer (file, appunti, collegamenti): solo dentro l'app. */
export async function sistema(cmd, args = {}) {
  if (!tauri) return { ok: false, error: { code: "solo_app", message: s("Questa funzione c’è solo nell’app installata.") } };
  try { return { ok: true, data: await tauri.invoke(cmd, args) }; }
  catch (e) { return { ok: false, error: typeof e === "object" && e ? e : { code: "sistema", message: String(e) } }; }
}

// ── Letture in memoria. Dopo una scrittura il dato di prima resta in vista mentre si rilegge: niente lampeggi.
export let revisione = 0;
const memoria = new Map();
/** L'ora serve al calcolo ma non è un altro dato: al cambio di minuto si rilegge e intanto resta ciò che c'era. */
const ORA = { "today.page": "now", "today.day": "now", "nutrition.fast.get": "time" };
let disegni = 0, segna = () => {};
/** guardia.js: chi sta leggendo che cosa. */
export const alLeggere = (fn) => { segna = fn; };
function voce(cmd, args) {
  const o = ORA[cmd], { [o]: ora, ...resto } = args, k = cmd + "|" + JSON.stringify(o ? resto : args);
  let v = memoria.get(k);
  if (!v) { if (memoria.size > 900) for (const [q, x] of memoria) if (x.rev !== revisione) memoria.delete(q); memoria.set(k, v = { rev: -1 }); }
  v.visto = disegni;
  if (v.rev !== revisione || v.ora !== ora) { v.ora = ora; v.leggi = () => rileggi(v, cmd, args); v.leggi().then((nuova) => nuova && notifica()); }
  return v;
}
/** Vero se è arrivato qualcosa di diverso. */
async function rileggi(v, cmd, args) {
  const mia = (v.giro = (v.giro ?? 0) + 1); v.rev = revisione;
  const r = await chiama(cmd, args), testo = JSON.stringify(r);
  if (v.giro !== mia || testo === v.testo) return false;   // nel frattempo i dati sono cambiati: arriva la lettura nuova
  v.testo = testo; v.pronta = true; v.dati = r.ok ? r.data : null; v.errore = r.ok ? null : r.error;
  return true;
}
export const get = (cmd, args = {}) => { const v = voce(cmd, args); segna(v); return v.dati; };
/** Chi chiede l'errore lo mostra da sé: la guardia del riquadro non interviene. */
export const erroreDi = (cmd, args = {}) => { const v = voce(cmd, args); segna(v, true); return v.errore ?? null; };
export const attende = (...x) => x.some((v) => v === undefined);
export const leggi = async (cmd, args = {}) => { const r = await chiama(cmd, args); return r.ok ? r.data : null; };
/** Come `leggi`, con l'errore: per i calcoli e le anteprime, che non cambiano i dati. */
export const calcola = (cmd, args = {}) => chiama(cmd, args);

/** Avvisa quando i dati cambiano (la sincronizzazione spedisce poco dopo). */
const alcambio = []; export const alCambio = (fn) => alcambio.push(fn);
/** Si rilegge tutto ciò che è in vista e si ridisegna una volta sola, come sul Mac: mai un interruttore che torna indietro per un attimo. */
export function aggiorna() {
  revisione++; for (const x of alcambio) x();
  const vive = [...memoria.values()].filter((v) => v.visto >= disegni && v.leggi), mia = revisione;
  const disegnaOra = () => { if (mia === revisione) notifica(); }; let tardi = false;
  // Una lettura più lenta dell'attesa si fa vedere da sé quando arriva, o resterebbe il dato di prima.
  const tutte = vive.map((v) => v.leggi().then((nuova) => { if (tardi && nuova) disegnaOra(); }));
  Promise.race([Promise.all(tutte), new Promise((f) => setTimeout(f, 250))]).then(() => { tardi = true; disegnaOra(); });
}
/** Un'altra finestra dello stesso programma, o un avviso, ha scritto: `system.data_version` non lo direbbe, la connessione è la stessa. */
export const daFuori = (chi) => { if (chi !== io) aggiorna(); };
/** Le scritture vanno una dopo l'altra, nell'ordine dei gesti. Fuori dalla fila quelle che possono durare: rete e risposte dell'IA. */
let fila = Promise.resolve();
/** Comandi che aprirebbero qualcosa senza ancora la pagina per chiuderlo (mappa.js). */
export const sospese = new Set();
const LUNGHE = /^(sincro|assistente|archivio|sync)\./;
export async function prova(cmd, args = {}) {
  controllaGiorno();
  if (sospese.has(cmd)) return { ok: false, error: { code: "non_pronta", message: s("Questa pagina non è ancora in WellCraft per Windows.") } };
  const r = await (LUNGHE.test(cmd) ? chiama(cmd, args, io) : (fila = fila.then(() => chiama(cmd, args, io))));
  if (r.ok) aggiorna();
  return r;
}
/** Quando le scritture già chieste sono finite, comprese quelle arrivate nel frattempo. */
export const scritte = async () => { for (let f; f !== fila;) { f = fila; await f; } };
export async function scrivi(cmd, args = {}) { const r = await prova(cmd, args); if (!r.ok) { mostraErrore(r.error); return null; } return r.data ?? {}; }

export const stato = { errore: null };
export function mostraErrore(e) { stato.errore = e; notifica(); }

/** Un'impostazione del nucleo (`settings.get`): testo, oppure `predefinito`. */
export const impostazione = (k, predefinito = "") => get("settings.get", { key: k })?.value ?? predefinito;
export const accesa = (k, predefinito = true) => { const v = impostazione(k, null); return v === null ? predefinito : ["1", "true", "yes"].includes(String(v)); };
export const imposta = (k, v) => scrivi("settings.set", { key: k, value: typeof v === "boolean" ? String(v) : v });

// L'IA collegata (server MCP) e la sincronizzazione scrivono da un altro processo: si rilegge solo se qualcosa è cambiato, o se è cambiato il giorno.
let versione, giorno = oggi(), minuto = adesso();
/** Dopo mezzanotte la pagina passa al giorno nuovo. Avvio.js lo chiede anche a ogni tasto e clic, prima che arrivi al suo comando: ciò che si scrive va su oggi. */
export function controllaGiorno() { if (giorno === oggi()) return false; giorno = oggi(); revisione++; notifica(); for (const x of alcambio) x(); return true; }
/** La prima volta va chiamata prima di disegnare. Le proprie scritture non cambiano la versione. */
export async function controllaCambi() {
  controllaGiorno();
  if (minuto !== adesso()) { minuto = adesso(); notifica(); }   // a finestra ferma gli orari vanno avanti lo stesso
  const r = await chiama("system.data_version", {});
  if (!r.ok || r.data.version === versione) return;
  versione = r.data.version; aggiorna();
}

// ── Preferenze di questo computer (disposizioni, barra): non sono dati della persona e non viaggiano.
export const ricordo = {
  leggi: (k) => { try { return localStorage.getItem(k); } catch { return null; } },
  scrivi: (k, v) => { try { if (v === null || v === undefined) localStorage.removeItem(k); else localStorage.setItem(k, v); } catch { /* resta in memoria */ } },
};
