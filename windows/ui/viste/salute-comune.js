// Salute: ciò che riquadri, elenchi e moduli hanno in comune (mac/App/MacHealthPage.swift, MacHealthSheets.swift, HealthKinds.swift).
// Si registra e si mostra: nessun voto, soglia, colore di giudizio o consiglio.
import { html, useContext, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, sistema, nellApp, notifica, mostraErrore, revisione } from "../nucleo.js";
import { s, f } from "../lingua.js";
import { porta } from "../movimento.js";
import { oggi, distanza, dataMedia, dataAnno, dataCorta, mese, formatta, maiuscola, n, ora } from "../formati.js";
import { Tasto, MenuTasto, Comandi, Campo, useLarga } from "../componenti.js";
import { Colonne } from "../colonne.js";
import { Pannello } from "../apertura.js";

// ── Giorni a parole (HealthDays, HealthFmt)
const fa = (d) => distanza(oggi(), String(d).slice(0, 10));
/** L'anno, solo quando serve a capire la data: «12 gen» a dicembre si capisce da sé. */
export const annoSe = (d) => (String(d).slice(0, 4) === oggi().slice(0, 4) || Math.abs(fa(d)) < 60 ? "" : String(d).slice(0, 4));
/** «Oggi», «Domani», «12 gen», «12 mar 2027». */
export const giorno = (d) => { if (!d) return ""; const q = fa(d); return q === 0 ? s("Oggi") : q === 1 ? s("Domani") : q === -1 ? s("Ieri") : annoSe(d) ? dataAnno(d) : dataCorta(d); };
/** Dentro una frase: solo le parole vanno in minuscolo, in inglese i mesi no. */
export const giornoInFrase = (d) => (d && Math.abs(fa(d)) < 2 ? giorno(d).toLowerCase() : giorno(d));
/** «12 novembre 2026» */
export const lunga = (d) => formatta(d, { day: "numeric", month: "long", year: "numeric" });
/** «4 dicembre», con l'anno se è un altro (MacFmt.date). */
export const data = (d) => (!d ? "" : String(d).slice(0, 4) === oggi().slice(0, 4) ? dataMedia(d) : lunga(d));
/** «Oggi, 08:10», «3 dicembre, 19:40»; senza ora se non c'è. */
export const timbro = (d) => { const q = fa(d), g = q === 0 ? s("Oggi") : q === -1 ? s("Ieri") : data(d), t = ora(d); return t ? `${g}, ${t}` : g; };
/** «Mercoledì 9 dicembre, 18:00» */
export const giornoEOra = (d) => `${maiuscola(formatta(d, { weekday: "long", day: "numeric", month: "long" }).replace(",", ""))}, ${ora(d)}`;
/** «Lun 18 gen 2027» */
export const giornoCorto = (d) => maiuscola(formatta(d, { weekday: "short", day: "numeric", month: "short", year: "numeric" }).replace(/\./g, ""));
export const mese3 = (d) => formatta(d, { month: "short" }).replace(".", "");
export { mese };
export const unisci = (...x) => x.flat().filter(Boolean).join(" · ");
/** Solo per i collegamenti: «Modifica, Pressione». La chiave è quella del Mac. */
export const detto = (chiave, nome) => f(chiave + ", %@", nome);

// ── Misure
export const TIPI = [
  ["pressure", "Pressione", "mmHg"], ["sleep", "Sonno", "h", "sonno"], ["heart_rate", "Frequenza cardiaca", "bpm"], ["glucose", "Glicemia", "mg/dL"], ["temperature", "Temperatura", "°C"], ["spo2", "Saturazione", "%"],
  ["waist", "Vita", "cm", "corpo"], ["chest", "Torace", "cm", "corpo"], ["hips", "Fianchi", "cm", "corpo"], ["arm", "Braccio", "cm", "corpo"], ["thigh", "Coscia", "cm", "corpo"], ["body_fat", "Grasso corporeo", "%", "corpo"],
].map(([id, nome, unita, da = "salute"]) => ({ id, nome, unita, da }));
export const tipo = (id) => TIPI.find((t) => t.id === id) ?? { id, nome: id, unita: "", da: "corpo" };
/** 432 → «7 h 12 min». */
export const notte = (m) => (m % 60 ? `${Math.floor(m / 60)} h ${m % 60} min` : `${m / 60} h`);
const lettura = (x, t) => (t.da === "sonno" ? { id: +String(x.date).replace(/\D/g, ""), at: x.date, value: (x.minutes ?? 0) / 60, value2: null, unit: "h", source: x.source ?? "", note: "", notte: x.minutes ?? 0, start_at: x.start_at ?? null, end_at: x.end_at ?? null }
  : { id: x.id, at: (t.da === "corpo" ? x.date : x.at) ?? "", value: x.value ?? 0, value2: x.value2 ?? null, unit: x.unit ?? "", source: x.source ?? "", note: x.note ?? "" });
export const valore = (r) => (r.notte !== undefined ? notte(r.notte) : n(r.value, 2) + (r.value2 != null ? "/" + n(r.value2, 2) : ""));
export const intero = (r) => (r.notte !== undefined ? valore(r) : `${valore(r)} ${r.unit}`);
/** Ogni tipo con i suoi valori, dal più recente. Il peso no: sta in Nutrizione. Le notti le dà `sleep.list`, senza doppioni. */
export function serie() {
  const per = (l) => { const m = {}; for (const x of l ?? []) (m[x.kind] ??= []).push(x); return m; };
  const salute = per(get("health.measurements.list")), corpo = per(get("training.body.list")), notti = get("sleep.list", { limit: 1000 }) ?? [];
  const altri = Object.keys(corpo).filter((k) => k !== "weight" && !TIPI.some((t) => t.id === k)).sort().map(tipo);
  return [...TIPI, ...altri].map((t) => ({ id: t.id, tipo: t, righe: (t.da === "sonno" ? notti : (t.da === "corpo" ? corpo : salute)[t.id] ?? []).map((x) => lettura(x, t)) })).filter((x) => x.righe.length);
}
/** Quando è stato preso l'ultimo valore: l'ora solo se è di oggi. */
export const quandoUltimo = (x) => { const at = x.righe[0].at; return timbro(at.slice(0, 10) === oggi() ? at : at.slice(0, 10)); };
export const misuraDetta = (x) => `${s(x.tipo.nome)}, ${intero(x.righe[0])}, ${quandoUltimo(x)}`;
/** Gli ultimi `quanti` valori in ordine di data, nell'unità del più recente: le altre interrompono la linea. */
export const righePerGrafico = (x, quanti) => x.righe.slice(0, quanti).reverse().map((r) => (r.unit === x.righe[0].unit ? r : { ...r, value: null, value2: null }));

/** La linea piccola sotto un valore: alla distanza vera fra le date. Un valore solo non fa una linea. */
export function Scintilla({ punti: p, larga, alta = 26 }) {
  const [d, w0] = useLarga(), w = larga ?? w0, a = p[0]?.quando.getTime(), b = p.at(-1)?.quando.getTime(), P = 4;
  const tutti = p.flatMap((x) => (x.b == null ? [x.v] : [x.v, x.b])), min = Math.min(...tutti), max = Math.max(...tutti);
  const x = (q) => P + ((w - P * 2) * (q.getTime() - a)) / (b - a), y = (v) => (max === min ? alta / 2 : P + (alta - P * 2) * (1 - (v - min) / (max - min)));
  const linea = (k, forza) => {
    let via = "", giro; for (const q of p) { if (q[k] == null) { giro = undefined; continue; } via += `${giro === q.giro ? "L" : "M"}${x(q.quando).toFixed(1)} ${y(q[k]).toFixed(1)}`; giro = q.giro; }
    const u = p.at(-1); return html`<path d=${via} opacity=${forza} />${u[k] != null && html`<circle cx=${x(u.quando)} cy=${y(u[k])} r="3" opacity=${forza} />`}`;
  };
  return html`<span class="scintilla" ref=${d} style=${{ height: alta + "px", width: larga ? larga + "px" : null }} aria-hidden="true">${w > 0 && p.length > 1 && b > a && html`<svg width=${w} height=${alta}>${linea("b", 0.5)}${linea("v", 1)}</svg>`}</span>`;
}

// ── Agenda
const passato = (x) => !x.chiusa && !!x.quando && (x.mese ? x.quando.slice(0, 7) < oggi().slice(0, 7) : x.quando.slice(0, 10) < oggi());
const ordine = (x) => (!x.quando ? "9999" : x.mese ? x.quando.slice(0, 7) + "-99" : x.quando);
export const inOrdine = (a, b) => { const x = ordine(a), y = ordine(b); return x === y ? (a.id < b.id ? -1 : 1) : x < y ? -1 : 1; };
/** Visite e scadenze: `v3` o `d3`, titolo, quando, solo mese, chiusa, passata. */
export function agenda() {
  const v = (get("health.appointments.list") ?? []).map((j) => ({ id: "v" + j.id, visita: true, j, titolo: j.title, quando: j.starts_at ?? "", mese: false, chiusa: j.status !== "scheduled" }));
  const d = (get("health.deadlines.list") ?? []).map((j) => ({ id: "d" + j.id, visita: false, j, titolo: j.title, quando: j.due ?? "", mese: j.precision === "month", chiusa: !!j.done_at }));
  return [...v, ...d].map((x) => ({ ...x, passata: passato(x) }));
}
export const aperte = (l = agenda()) => l.filter((x) => !x.chiusa).sort(inOrdine);
/** Le prime `q` per il riquadro: ciò che è passato sta in cima ma prende al massimo metà dei posti. */
export function inBreve(l, q) { const via = l.filter((x) => x.passata), poi = l.filter((x) => !x.passata), avanti = Math.min(poi.length, Math.max(q - via.length, q - Math.floor(q / 2))), dietro = q - avanti; return [...(dietro > 0 ? via.slice(-dietro) : []), ...poi.slice(0, avanti)]; }
/** Le voci con un giorno preciso. Quelle con il solo mese o senza data non finiscono mai su un giorno. */
export const delGiorno = (g, l) => l.filter((x) => !x.mese && x.quando && x.quando.slice(0, 10) === g).sort((a, b) => (a.quando + a.id < b.quando + b.id ? -1 : 1));
export const visita = (id) => get("health.appointments.get", { id }) ?? {};
/** Che cosa c'è da sapere, in una riga. */
export function dettaglio(x) {
  const j = x.j;
  if (x.visita) {
    const doc = x.chiusa ? 0 : (visita(j.id).prep ?? []).filter((p) => p.kind === "document").length;
    return unisci(x.chiusa ? [s(j.status === "cancelled" ? "Annullata" : "Fatta"), j.cancel_reason] : x.passata && s("La data è passata, risulta ancora in programma"), doc ? (doc === 1 ? s("1 documento da portare") : f("%lld documenti da portare", doc)) : j.place);
  }
  const m = j.repeat_months;
  return unisci(x.chiusa ? f("Fatta il %@", data(j.done_at)) : x.passata && s("Scadenza superata"), m > 0 && (m === 1 ? s("Si ripete ogni mese") : f("Si ripete ogni %lld mesi", m)));
}

// ── Documenti
export const TIPI_SCADENZA = ["Controllo", "Rinnovo", "Vaccino", "Altro"];
export const TIPI_DOCUMENTO = ["Referto", "Esame", "Prescrizione", "Certificato", "Vaccino", "Fattura", "Altro"];
export function iconaDocumento(d) {
  const t = String(d.title ?? "").toLowerCase();
  return d.kind === "Certificato" ? "cert" : ["Vaccinazione", "Vaccino"].includes(d.kind) ? "syringe" : d.kind === "Esame" || /analisi|sangue/.test(t) ? "flask" : t.includes("visita") ? "steth" : "doc";
}

// ── File accanto all'archivio. Nel browser di prova i file non ci sono: conta solo il nome scritto nella riga.
let presenti = null, prima = "", letto = -1;
function elenco() {
  if (letto !== revisione) { letto = revisione; sistema("elenca_file").then((r) => { const ora = JSON.stringify(r.data); if (r.ok && ora !== prima) { prima = ora; presenti = new Set(r.data.map((x) => x.split("/").at(-1))); notifica(); } }); }
  return presenti;
}
export const fileQui = (file) => (!file ? false : !nellApp ? true : !!elenco()?.has(file));
export const SALUTE = "Salute/Documenti", AREA = "Documenti";
const chiama = async (cmd, args) => { const r = await sistema(cmd, args); if (!r.ok) mostraErrore(r.error); return r.ok; };
export const apriFile = (file, cartella = SALUTE) => chiama("apri_documento", { cartella, file });
export const mostraFile = (file, cartella = SALUTE) => chiama("mostra_documento", { cartella, file });
/** Apre il documento di Salute con quell'id, se il suo file è qui. */
export const fileDi = (id) => { const x = id ? get("health.documents.get", { id })?.file_path : null; return fileQui(x) ? x : null; };
export const ESTENSIONI = ["pdf", "jpg", "jpeg", "png", "webp", "gif", "bmp", "heic", "heif", "tif", "tiff"];
export const estensione = (nome) => (String(nome).split(".").at(-1) ?? "").toLowerCase();
export const senzaEstensione = (nome) => String(nome).replace(/\.[^.]+$/, "");
/** I file lasciati sulla finestra. `fai([{ percorso, nome, byte }])`; torna vero mentre si trascina sopra. */
export function useLasciati(fai, viva = true) {
  const [sopra, set] = useState(false), ora = useRef(); ora.current = fai;
  useEffect(() => {
    const ev = window.__TAURI__?.event; if (!ev || !viva) return;
    const via = [["file_lasciati", (e) => { set(false); if (e.payload?.file?.length) ora.current(e.payload.file); }], ["tauri://drag-enter", () => set(true)], ["tauri://drag-leave", () => set(false)]].map(([k, fn]) => ev.listen(k, fn));
    return () => via.forEach((p) => p.then((x) => x()));
  }, [viva]);
  return sopra;
}

// ── Pezzi degli elenchi
/** Titolo, comandi e contenuto di un elenco; dentro un riquadro aperto si chiude da qui. */
export function Elenco({ titolo, comandi, classe = "", children }) {
  const p = useContext(Pannello);
  return html`<section class=${"elenco-salute area-health " + classe}><header><h2>${s(titolo)}</h2>${comandi}${p && html`<${Tasto} onClick=${p.esci}>Chiudi<//>`}</header>${children}</section>`;
}
/** Riga di un elenco: quando o che cosa, titolo e dettaglio come li ha scritti la persona, i comandi. */
export const Linea = ({ guida, larga, titolo, dettaglio: d, comandi, righe = 2, ...altro }) => html`<div class="linea-salute" ...${altro}><div class="guida" style=${{ width: larga + "px" }}>${guida}</div>
  <div class="parole"><b class=${"in-" + righe} title=${titolo}>${titolo}</b>${d && html`<small>${d}</small>`}</div><div class="fatti">${comandi}</div></div>`;
export const Comando = ({ testo, nome, pericolo, fai, ...altro }) => html`<${Tasto} tipo="collega" pericolo=${pericolo} onClick=${(e) => { e.stopPropagation(); fai(); }} aria-label=${nome ? detto(testo, nome) : null} ...${altro}>${testo}<//>`;
export const Ancora = ({ restano, fai }) => restano > 0 && html`<div class="ancora"><${Tasto} tipo="collega" onClick=${fai}>${f("Mostra ancora (%lld)", restano)}<//></div>`;
export const Altro = ({ nome, voci }) => html`<${MenuTasto} icona="dots" classe="tasto tondo" destra etichetta=${f("Altro, %@", nome)} voci=${voci} />`;
export const Gruppo = ({ children }) => html`<h3 class="gruppo-salute">${s(children)}</h3>`;
/** Porta alla voce aperta, un giro dopo: prima deve esserci. */
export function usePorta(id, dove = "center") {
  useEffect(() => { if (!id) return; const t = setTimeout(() => porta(document.getElementById(id), { center: "centro", start: "inizio" }[dove] ?? "vicino"), 250); return () => clearTimeout(t); }, []);
}

// ── Moduli: titolo, campi in colonne, Annulla e Salva
export function ModuloSalute({ titolo, pronto, salva, chiudi, children, sotto, sinistra, comandi, testo = "Salva", larga = 380 }) {
  const [salvo, set] = useState(false);
  const invia = async (e) => { e.preventDefault(); if (!pronto || salvo) return; set(true); try { await salva(); } finally { set(false); } };
  return html`<form class="modulo-salute area-health" onSubmit=${invia}><h2 class="grande">${s(titolo)}</h2><div class="campi"><${Colonne} minimo=${larga} gap=${10} tra=${32}>${children}<//></div>${sotto}
    <${Comandi} sinistra=${sinistra}><${Tasto} onClick=${chiudi}>Annulla<//>${comandi}<button type="submit" class="tasto primario" disabled=${!pronto || salvo}>${s(testo)}</button><//></form>`;
}
/** Un campo con la sua chiave: aggiungendone un altro sopra, chi scrive non perde il cursore. */
export const campo = (titolo, dentro, altro = {}) => html`<${Campo} key=${altro.chiave ?? titolo} titolo=${titolo} ...${altro}>${dentro}<//>`;
export const Misurato = ({ valore: v, cambia, unita, nome, male }) => html`<span class="misurato"><input type="text" inputmode="decimal" value=${v} aria-label=${s(nome)} aria-invalid=${male ? "true" : null} onInput=${(e) => cambia(e.currentTarget.value)} /><em>${unita}</em></span>`;
/** Un campo di testo che cresce con ciò che si scrive. */
export const Lungo = ({ valore: v, cambia, da = 2, a = 4, segno, nome = "Nota", primo }) => html`<textarea class="lungo" autofocus=${primo} rows=${da} style=${{ "--da": da, "--a": a }} value=${v} aria-label=${s(nome)} placeholder=${segno && s(segno)} onInput=${(e) => cambia(e.currentTarget.value)} />`;
export const NotaModulo = ({ children }) => html`<p class="nota-modulo">${typeof children === "string" ? s(children) : children}</p>`;
export const pieno = (x) => String(x ?? "").trim() !== "";
/** Le scelte di un menu, con in più il valore scritto altrove se non c'è. */
export const conQuello = (voci, v, dice) => (voci.some(([k]) => String(k) === String(v)) ? voci : [...voci, [v, dice]]);
