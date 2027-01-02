// Sincronizzazione: ciò che si vede di windows/ponte/src/sync.rs (testi e stati di apple/App/SyncKit.swift) e la disposizione condivisa dei riquadri
// (mac/App/DeskShared.swift). Chiave e token non arrivano mai qui.
//   sincro.dati            lo stato grezzo di `sincro.stato` (link, host, summary, review, busy, code_note…)
//   sincro.stato …         i testi: stato, titolo, ultimo, guasto, guastoOggi, attesa, compagno, pausa, nota, codice, versioni, trattenuti(oggi)
//   await fai("crea", {…}) un comando; { ok, data | error }
//   sincronizza()          il pulsante della barra: scambia, o apre Sincronizzazione
import { motore } from "./assistente-motore.js";
import { controllaResti } from "./resti.js";
import { custode } from "./custode.js";
import { avvisi } from "./avvisi.js";
import { html } from "./terze/preact-htm.js";
import { Presenza } from "./movimento.js";
import { nav } from "./nav.js";
import { aggiorna, calcola, get, impostazione, leggi, mostraErrore, notifica, ricordo, alCambio } from "./nucleo.js";
import { s, f, nucleo } from "./lingua.js";
import { oggi, iso, dataBreve, n, quanti } from "./formati.js";
import { disposizioni, agganci } from "./bacheca.js";
import { Icona, Tasto } from "./componenti.js";

let dati = {}, arrivati, cancellati, telefoni;
const l = () => dati.link ?? {}, collegata = () => l().state === "linked", inPausa = () => l().state === "paused";
const orario = (d) => d.toLocaleTimeString("it-IT", { hour: "2-digit", minute: "2-digit" }), giorno = (x) => String(x).slice(0, 10), ore = (x) => String(x).slice(11, 16);
const daQuando = (ms) => { const d = new Date(ms), i = iso(d), t = orario(d), ieri = new Date(); ieri.setDate(ieri.getDate() - 1); return i === iso(new Date()) ? f("dalle %@", t) : i === iso(ieri) ? f("da ieri alle %@", t) : f("dal %@ alle %@", dataBreve(i), t); };

/** Perché non si scambia più nulla e che cosa fare. */
function guasto() {
  const codice = dati.no_key ? "no_key" : dati.stop?.code; if (!collegata() || !codice || codice === "relay_closing") return null;
  const da = l().stopped_since, via = (titolo, perche) => ({ titolo: s(titolo), fare: `${s(perche)} ${s("Scollega questo Mac, poi crea di nuovo il collegamento.")}`, respinto: true, da }), poi = (titolo, fare) => ({ titolo: s(titolo), fare: nucleo(fare), respinto: false, da });
  switch (codice) {
    case "relay_unauthorized": case "relay_forbidden": case "wrong_slot": return via("Questo Mac non è più collegato", "Il suo accesso non vale più. I dati restano qui.");
    case "no_key": return via("Questo Mac non è più collegato", "Nel Portachiavi manca la sua chiave. I dati restano qui.");
    case "wrong_key": return via("Gli altri dispositivi usano un’altra chiave", "Qui non si possono leggere i loro dati. I tuoi restano qui.");
    case "relay_full": return poi("Lo spazio per lo scambio è pieno", "Apri WellCraft sull’altro dispositivo: quando ha ricevuto tutto, si riparte.");
    case "network": case "tls": return dati.hosting ? poi("La casella di questo Mac non risponde", "Forse la rete è cambiata. Torna su quella di prima e riprova, oppure scollega questo Mac e crea di nuovo il collegamento.") : poi("Il server non risponde", "Controlla la rete e che il server sia acceso. Riprovo da solo.");
    default: return poi("L'ultimo scambio non è riuscito", dati.stop.message);
  }
}
function messaggio(m) {
  if (!m) return null; if (m.testo !== undefined) return m.valori?.length ? f(m.testo, ...m.valori) : nucleo(m.testo);
  const r = m.ricevute ?? 0, i = m.inviate ?? 0, c = m.diverse ?? 0;
  return f("Sincronizzato. Ricevute %lld %@, inviate %lld %@.", r, s(r === 1 ? "modifica" : "modifiche"), i, s(i === 1 ? "voce" : "voci")) + (c > 0 ? f(" %lld %@ da rivedere.", c, s(c === 1 ? "versione diversa" : "versioni diverse")) : "") + (m.ancora ? s(" C'è ancora da inviare: tocca di nuovo «Sincronizza ora».") : "");
}
const TAVOLE = {"medicines": "Farmaci e integratori", "about_me": "Su di te", "body_composition": "Composizione corporea", "day_totals": "Totale di un giorno", "exercise_totals": "Totale di un esercizio", "foods": "Alimento", "diary": "Voce dei pasti", "workouts": "Allenamento", "workout_sets": "Serie", "programs": "Scheda", "program_days": "Giorno di una scheda", "program_exercises": "Esercizio di una scheda", "program_targets": "Settimane e nota di un esercizio", "exercises": "Esercizio", "settings": "Impostazione", "journal": "Nota", "measurements": "Misura", "appointments": "Appuntamento", "deadlines": "Scadenza", "mind_checkins": "Check-in del Diario", "mind_entries": "Voce del Diario", "mind_plan": "Piano del Diario", "mind_contacts": "Persona del Diario", "documents": "Documento", "recipes": "Ricetta", "saved_meals": "Pasto salvato", "goals": "Obiettivo", "profile": "Profilo", "water": "Acqua", "consents": "Consenso", "reminders": "Promemoria"};
const CAMPI = [["kcal", "kcal"], ["protein", "proteine"], ["carbs", "carboidrati"], ["fat", "grassi"], ["grams", "g"], ["quantity", "quantità"], ["weight_kg", "kg"], ["reps", "ripetizioni"], ["value", "valore"], ["note", "nota"], ["text", "testo"]];
const PERCHE = { cascade: "Era collegata a una voce cancellata sull'altro dispositivo.", orphan: "Mancava la voce a cui era collegata.", rejected: "L'altro dispositivo l'ha mandata ma qui non è entrata." };
function versione(c) {
  const r = c.loser_row ?? {}, tolta = c.loser_op === "del", t = TAVOLE[c.tbl] ?? c.tbl.replaceAll("_", " ").replace(/^./, (x) => x.toUpperCase());
  const d = CAMPI.map(([k, e]) => { const v = r[k]; if (v === null || v === undefined || v === "" || v === 0) return null; const q = Number(v); return Number.isFinite(q) ? `${s(e)} ${n(q, 1)}` : `${s(e)}: ${v}`; }).filter(Boolean).slice(0, 4).join(" · ");
  return { id: c.id, cosa: s(t), titolo: ["name", "title", "text", "key", "date", "at"].map((k) => r[k]).find((x) => typeof x === "string") ?? "", perche: s(c.kind === "concurrent" ? (tolta ? "È stata cancellata su un dispositivo e modificata sull'altro." : "È stata modificata su tutti e due i dispositivi.") : PERCHE[c.kind] ?? "C'erano due versioni diverse."), versione: tolta ? s("La versione messa da parte è la cancellazione.") : d ? f("Versione messa da parte: %@", d) : "", aperta: c.restored_at === null || c.restored_at === undefined };
}

export const sincro = {
  get dati() { return dati; }, get collegata() { return collegata(); }, get inPausa() { return inPausa(); }, get inCorso() { return !!dati.busy; }, get fallita() { return !!dati.failed; },
  get titolo() { return s(collegata() ? (guasto() ? "Fermo" : "Collegato") : inPausa() ? "In pausa" : "Non collegato"); },
  /** Una riga per il pulsante della barra: esito o ora dell'ultimo scambio. */
  get stato() {
    if (!collegata() && !inPausa()) return s("Non collegato"); if (inPausa()) return s("In pausa"); if (dati.busy) return s("Scambio in corso");
    const g = guasto(); if (g) return g.titolo; if (dati.failed && dati.message) return messaggio(dati.message);
    const t = l().last_sync_at; return t ? s("Fatto ") + (giorno(t) === oggi() ? s("oggi") : dataBreve(giorno(t))) + f(" alle %@", ore(t)) : s("Ancora nessuno scambio");
  },
  get ultimo() { const t = l().last_sync_at; return t ? s("Ultimo scambio: ") + (giorno(t) === oggi() ? f("oggi, %@", ore(t)) : `${dataBreve(giorno(t))}, ${ore(t)}`) : s("Ancora nessuno scambio"); },
  get guasto() { return guasto(); }, da: (g) => (g?.da ? f("Fermo %@.", daQuando(g.da)) : null),
  /** In Oggi solo ciò che dura: un accesso rifiutato subito, il resto dopo tre ore. */
  get guastoOggi() { const g = guasto(); return g && (g.respinto || (g.da && Date.now() - g.da >= 3 * 36e5)) ? g : null; },
  get attesa() { const o = l().outgoing ?? {}; return collegata() && o.count > 0 && o.since && Date.now() - o.since >= 36e5 ? (o.count === 1 ? f("1 modifica da inviare, %@", daQuando(o.since)) : f("%lld modifiche da inviare, %@", o.count, daQuando(o.since))) : null; },
  get compagno() { return collegata() && l().peer_name ? f("Collegato a: %@", l().peer_name) + (l().peer_trial ? ". " + s("È una copia di prova, con dati inventati.") : "") : null; },
  get pausa() { return s(l().paused_reason === "demo" ? "In pausa perché hai caricato i dati di prova. I dati di prova restano su questo dispositivo e non vengono mai inviati." : "In pausa perché hai azzerato i dati. Nulla di quello che hai cancellato qui è stato cancellato sull'altro dispositivo."); },
  /** Il messaggio dell'ultima azione, se non lo dice già `guasto`. */
  get nota() { return guasto() && dati.message?.testo === dati.stop?.message ? null : messaggio(dati.message); },
  get codice() { return dati.code_note ? dati.code_note.map(messaggio).join(" ") : null; },
  get versioni() { return (dati.review ?? []).map(versione); },
  trattenuti: (inOggi) => (collegata() ? (l().held ?? []).filter((h) => !inOggi || h.renew || ((h.elsewhere || h.purpose === "daily") && !h.revoked)) : []),
};
export const TRATTENUTO = (h) => s({ daily: "Pasti e allenamenti non partono da questo Mac.", journal: "Il Diario non parte da questo Mac." }[h.purpose] ?? "Salute e misure del corpo non partono da questo Mac.");

let testo = "", scambio = false;
/** Che cosa fare quando uno scambio finisce (SyncKit.swift:636). */
const dopoLoScambio = []; export const alloScambio = (fn) => dopoLoScambio.push(fn);
function prendi(d) {
  const t = JSON.stringify(d); if (t === testo) return; testo = t; dati = d;
  const finito = scambio && !d.busy; scambio = !!d.busy; if (finito) for (const x of dopoLoScambio) x();
  // Un telefono arrivato o scollegato cambia dove suonano i promemoria: si rileggono, e con loro gli avvisi.
  const telefono = !!d.link?.phone;
  if ((arrivati !== undefined && d.arrived !== arrivati) || (telefoni !== undefined && telefono !== telefoni)) aggiorna(); arrivati = d.arrived; telefoni = telefono;
  // Un altro dispositivo ha chiesto di cancellare tutto: via anche disposizioni, bozze e avvisi di questo.
  if (cancellati !== undefined && d.erased !== cancellati) { ripulisci(); aggiorna(); controllaResti(); } cancellati = d.erased;
  condivise.controlla(); notifica();
}
export async function rileggi() { const r = await calcola("sincro.stato"); if (r.ok) prendi(r.data); }
export async function fai(cmd, args = {}) {
  // Lo stato provvisorio non è quello letto: se la risposta è uguale a prima va ripreso lo stesso, o il pulsante resta spento.
  if (cmd === "ora" || cmd === "riprendi") { testo = ""; dati = { ...dati, busy: true, message: null }; notifica(); }
  const r = await calcola("sincro." + cmd, args); if (r.ok && r.data?.link !== undefined) prendi(r.data); else await rileggi(); return r;
}
export function sincronizza() { if (dati.busy) return; if (collegata() && !guasto()?.respinto) fai("ora").then((r) => { if (!r.ok) mostraErrore(r.error); }); else nav.chiedi("impostazione", "sync"); }
/** All'avvio: riaccende la casella ospitata e tiene la linea; poi segue lo stato. */
export function avviaSincro() {
  fai("avvia"); let attesa;
  const dopo = () => { clearTimeout(attesa); attesa = setTimeout(rileggi, 60); };
  if (window.__TAURI__?.event) window.__TAURI__.event.listen("sincro", dopo); else setInterval(() => { if (collegata() && !document.hidden) rileggi(); }, 2000);
  let invio; alCambio(() => { clearTimeout(invio); invio = setTimeout(() => collegata() && fai("manda"), 800); });
  addEventListener("focus", () => collegata() && fai("avvia"));
}

// ── La stessa disposizione dei riquadri su tutti i dispositivi: «layout.<pagina>», una pagina per volta. Mai il contenuto di un riquadro.
const PAGINE = ["today", "training", "nutrition", "health", "mind", "impostazioni"], tutte = () => [...new Set([...PAGINE, ...["strength", "cardio", "sports", "mobility", "intervals"].map((x) => "training." + x), ...disposizioni.pagine()])];
const leggibile = (t) => { try { const v = JSON.parse(t); return v && typeof v.id === "string" && typeof v.layout === "string" ? v : null; } catch { return null; } };
const base = (p) => leggibile(ricordo.leggi("desk.shared." + p)), tieni = (p, v) => ricordo.scrivi("desk.shared." + p, v ? JSON.stringify(v) : null);
/** Che cosa fare di una pagina. Logica pura (DeskSharedStep.of). */
export function passo({ locale, condivisa, base: b, pronta, riacceso, uguali = (x, y) => x === y }) {
  if (!condivisa) return b ? "dimentica" : locale !== null && pronta ? ["manda", null] : "niente";
  if (uguali(locale, condivisa.layout)) return b && b.id === condivisa.id && b.layout === condivisa.layout && (b.prev ?? null) === (condivisa.prev ?? null) ? "niente" : "accordo";
  if (riacceso) return "chiedi";
  if (!b) return locale === null ? "prendi" : "chiedi";
  const toccata = !uguali(locale, b.layout);
  if (condivisa.id === b.id) return toccata ? ["manda", condivisa.id] : "niente";
  if (!condivisa.prev && locale !== null) return "chiedi";
  return toccata ? ["manda", condivisa.id] : "prendi";
}
let attesa, inCorso = false;
export const condivise = {
  domande: new Set(),
  get accese() { return ricordo.leggi("desk.shared") !== "no"; },
  leggi: async (p) => (await leggi("settings.get", { key: "layout." + p }))?.value ?? "",
  async controlla(pagine) {
    if (inCorso) return; if (!this.accese || !collegata()) { if (this.domande.size) { this.domande = new Set(); notifica(); } return; }
    inCorso = true; const chiedi = new Set(this.domande), pronta = dati.exchanged > 0, riacceso = ricordo.leggi("desk.shared.again") !== null;
    try {
      for (const p of pagine ?? tutte()) {
        if (disposizioni.modifica === p) continue;
        const t = await this.leggi(p), c = leggibile(t), locale = disposizioni.salvata(p) ?? null; if (!c && t) continue;
        chiedi.delete(p); const q = passo({ locale, condivisa: c, base: base(p), pronta, riacceso, uguali: (x, y) => disposizioni.uguali(p, x, y) });
        if (q === "accordo") { if (c.layout !== locale) disposizioni.ricevi(p, c.layout); tieni(p, c); }
        else if (q === "dimentica") tieni(p, null); else if (q === "prendi") this.prendi(p, c); else if (q === "chiedi") chiedi.add(p); else if (Array.isArray(q)) await this.manda(p, q[1]);
      }
    } finally { inCorso = false; }
    if ([...chiedi].join() !== [...this.domande].join()) { this.domande = chiedi; notifica(); }
    if (!chiedi.size && pronta && riacceso) ricordo.scrivi("desk.shared.again", null);
  },
  prendi(p, c) { if (!c) return; disposizioni.ricevi(p, c.layout); tieni(p, c); },
  async manda(p, prev) { const layout = disposizioni.salvata(p) ?? disposizioni.iniziale(p); if (!layout) return; const c = { id: crypto.randomUUID().toUpperCase(), ...(prev ? { prev } : {}), layout }; if ((await calcola("settings.set", { key: "layout." + p, value: JSON.stringify(c) })).ok) { tieni(p, c); if (collegata()) fai("manda"); } },
  cambiata() { if (!this.accese) return; clearTimeout(attesa); attesa = setTimeout(() => this.controlla(), 600); },
  async scegli(mie) {
    for (const p of this.domande) { const c = leggibile(await this.leggi(p)); if (!mie) this.prendi(p, c); else if (!disposizioni.salvata(p) && !disposizioni.iniziale(p)) tieni(p, c); else await this.manda(p, c?.id ?? null); }
    ricordo.scrivi("desk.shared.again", null); this.domande = new Set(); notifica(); this.controlla();
  },
  accendi(v) { if (v === this.accese) return; ricordo.scrivi("desk.shared", v ? null : "no"); clearTimeout(attesa); if (v) { tutte().forEach((p) => tieni(p, null)); ricordo.scrivi("desk.shared.again", "sì"); this.controlla(); } else this.domande = new Set(); notifica(); },
  scollegate() { tutte().forEach((p) => tieni(p, null)); this.domande = new Set(); },
  cancellate() { clearTimeout(attesa); this.scollegate(); disposizioni.dimentica(tutte()); motore.azzera(); },
};
/** I dati non ci sono più: via ciò che tiene la pagina (riquadri, bozze, avvisi). Detto al ponte solo alla fine: se il programma si chiude prima, lo si
 *  rifà all'avvio (windows/ponte/src/interrotta.rs). */
export async function ripulisci() { condivise.cancellate(); await avvisi.dimentica(); await calcola("archivio.finita"); }
disposizioni.cambiata = () => condivise.cambiata();
custode.occupato = () => sincro.inCorso;

/** Due dispositivi hanno riquadri diversi e nessuno dei due può decidere da solo. */
export const DomandaRiquadri = ({ scheda = true }) => html`<${Presenza} su=${condivise.domande.size > 0} ritmo="pop">${condivise.domande.size > 0 && html`<section class=${"domanda-riquadri" + (scheda ? " scheda" : "")}><h3>${s("I tuoi dispositivi hanno riquadri diversi")}</h3><p>${s("Scegli quali tenere: poi saranno uguali ovunque. I dati non cambiano.")}</p>
  <div class="comandi"><${Tasto} onClick=${() => condivise.scegli(true)}>${s("Tieni questi")}<//><${Tasto} onClick=${() => condivise.scegli(false)}>${s("Usa quelli dell’altro dispositivo")}<//></div></section>`}<//>`;
export const Avviso = ({ children }) => html`<section class="nota-sincro"><${Icona} nome="alert" lato=${20} /><div>${children}</div></section>`;
agganci.domanda = DomandaRiquadri;
/** La sincronizzazione è ferma: che cosa è successo, da quando, che cosa fare. */
export function NotaFermo({ inOggi }) {
  const g = inOggi ? sincro.guastoOggi : sincro.guasto; if (!g) return null;
  return html`<${Avviso}><b>${g.titolo}</b>${g.da && html`<small>${sincro.da(g)}</small>`}<small>${g.fare}</small>${inOggi && html`<${Tasto} tipo="collega" onClick=${() => nav.chiedi("impostazione", "sync")}>${s("Apri Sincronizzazione")}<//>`}<//>`;
}
/** Dati che non partono perché manca un permesso. */
export function NotaTrattenuti({ inOggi }) {
  const h = sincro.trattenuti(inOggi); if (!h.length) return null;
  // Motivi diversi in un avviso solo: si dice ciò che è vero per tutti.
  const perche = h.every((x) => x.elsewhere) ? "L'hai acceso su un altro dispositivo. Per farlo valere anche qui, accendilo." : h.some((x) => x.elsewhere) ? "Manca il tuo permesso." : h.some((x) => x.renew) ? "Il testo del permesso è cambiato: serve di nuovo il tuo sì." : h.every((x) => x.revoked) ? "Hai tolto il permesso. Puoi ridarlo quando vuoi." : "Manca il tuo permesso.";
  return html`<${Avviso}>${h.map((x) => html`<b>${TRATTENUTO(x)}</b>`)}<small>${s(perche)}</small><${Tasto} tipo="collega" onClick=${() => nav.chiedi("impostazione", "privacy")}>${s("Apri i permessi")}<//><//>`;
}
