// Ciò che Pesistica, schede e seduta hanno in comune: i testi degli esercizi, le righe, i grafici, il peso in scheda e la palestra
// (mac/App/MacExercises.swift, MacProgress.swift, MacStrength.swift, MacDataCards.swift).
import { html, useEffect, useState } from "../terze/preact-htm.js";
import { get, scrivi, impostazione, imposta } from "../nucleo.js";
import { italiano, s, f } from "../lingua.js";
import { oggi, distanza, sposta, dataMedia, dataCorta, formatta, n, kg, numero, aNumero, fuori, scritto, quanti } from "../formati.js";
import { Tasto, Vuoto, Campo, Modulo, Testo, Numero, Comandi, Spunta, Glifo, useBozza, useLarga } from "../componenti.js";
import { Testata } from "../bacheca.js";
import { Guardia } from "../guardia.js";
import { Grafico, punti } from "../grafico.js";

// ── Pagine
/** Una pagina a due colonne alte quanto la finestra, ognuna con il suo scorrimento (DeskSplit). Sotto gli 860 punti una va sotto l'altra. */
export function PaginaDivisa({ titolo, indietro, coda, classe = "", children }) {
  const [d, w] = useLarga();
  return html`<div class="foglio semplice pagina-divisa area-training"><${Testata} area="training" titolo=${titolo} indietro=${indietro} coda=${coda} /><div ref=${d} class=${`parti-pagina ${classe}${w && w < 860 ? " una-colonna" : ""}`}><${Guardia}>${children}<//></div></div>`;
}
/** Niente da mostrare: un segno, un titolo, una riga (MacEmptyState). */
export const Cerchio = ({ icona, titolo, nota, children }) => html`<div class="cerchio-vuoto"><${Glifo} nome=${icona} lato=${68} /><h2 class="grande">${s(titolo)}</h2><p>${typeof children === "string" ? s(children) : children}</p>${nota && html`<span class="etichetta-vuota">${s(nota)}</span>`}</div>`;

// ── Testi
/** `Fmt.date`: «4 dicembre». */
export const data = (d) => (d ? dataMedia(d) : "—");
export const nomeEsercizio = (e) => (e?.custom ? e.name : s(e?.name ?? ""));
/** «Altro» fra gli attrezzi vuol dire altro. */
export const attrezzo = (x) => (x === "Altro" ? s("Altri accessori") : s(x ?? ""));
export const rip = (v) => f("%lld rip.", v ?? 0);
export function volte(e) {
  const piu = (e.points ?? []).filter((p) => p.imported).length, q = (e.sessions ?? 0) - piu;
  return [q === 0 && piu > 0 ? "" : quanti(q, "1 seduta", "%lld sedute"), piu === 0 ? "" : quanti(piu, "1 totale importato", "%lld totali importati")].filter(Boolean).join(" · ");
}
/** La serie migliore di una seduta: «62,5 kg × 8», «20 kg × 10 per lato», «11 rip.». */
export function migliore(p) {
  if (!p) return "—";
  // Di un totale importato si conosce al più il carico più alto, non la serie.
  if (p.imported) return p.load_kg != null ? f("carico più alto %@", kg(p.load_kg)) : p.reps_total != null ? rip(p.reps_total) : p.volume_kg != null ? f("volume %@ kg", n(p.volume_kg)) : "—";
  return p.load_kg > 0 ? `${kg(p.load_kg)} × ${p.reps ?? 0}${p.per_side ? " " + s("per lato") : ""}` : rip(p.reps);
}
export const MISURE = [["load_kg", "Carico", 2], ["e1rm", "Massimale stimato", 1], ["volume_kg", "Volume", 0], ["reps_total", "Ripetizioni", 0]];
export const conCarico = (e) => (e?.points ?? []).some((p) => p.load_kg > 0);
/** A corpo libero non ci sono chili: restano le ripetizioni. */
export const misureDi = (e) => (conCarico(e) ? MISURE : MISURE.slice(3));
/** «oggi», «mercoledì» nell'ultima settimana, poi «14 set». */
export function quandoFatta(d) { const fa = distanza(String(d).slice(0, 10), oggi()); return fa === 0 ? s("oggi") : fa > 0 && fa < 7 ? formatta(d, { weekday: "long" }) : dataCorta(d); }
export const PERIODI = [[28, "4 settimane"], [91, "3 mesi"], [182, "6 mesi"], [0, "Sempre"]];
export const daGiorni = (g) => (g > 0 ? { from: sposta(oggi(), -g) } : {});

// ── Esercizi
/** Linea piccola senza assi: solo la forma, e solo con almeno due sedute. */
export function Lineetta({ valori }) {
  const b = Math.min(...valori), a = Math.max(...valori), y = (v) => (a > b ? 16 * (1 - (v - b) / (a - b)) : 8);
  return html`<svg class="lineetta" width="48" height="16" aria-hidden="true"><polyline points=${valori.map((v, i) => `${(48 * i) / Math.max(1, valori.length - 1)},${y(v)}`).join(" ")} /></svg>`;
}
/** Una riga dell'elenco: nome, quante sedute, la linea, l'ultimo carico. `due`: le sedute vanno sotto il nome. */
export function RigaEsercizio({ e, su, largo = 400, due, aperta, alta, ...altro }) {
  const m = misureDi(e)[0][0], v = (e.points ?? []).map((p) => p[m]).filter((x) => x != null), nome = nomeEsercizio(e);
  return html`<button type="button" class=${"riga-esercizio" + (su ? " su" : "")} style=${{ height: alta + "px" }} aria-label=${`${nome}, ${volte(e)}, ${migliore(e.last)}`} aria-expanded=${aperta} aria-pressed=${aperta === undefined ? !!su : null} ...${altro}>
    <span><b title=${nome}>${nome}</b>${due && html`<small>${volte(e)}</small>`}</span>${!due && largo > 420 && html`<small>${volte(e)}</small>`}
    ${v.length > 1 ? html`<${Lineetta} valori=${v} />` : html`<i class="lineetta" />`}<em style=${{ minWidth: (largo > 380 ? 136 : aperta === undefined ? 88 : 76) + "px" }}>${migliore(e.last)}</em>
    ${aperta !== undefined && html`<svg class=${"icona freccia" + (aperta ? " giu" : "")} width="14" height="14" viewBox="0 0 24 24" aria-hidden="true"><path d="M6 9l6 6 6-6" /></svg>`}</button>`;
}
/** Il grafico di una misura; con un punto solo, il dato scritto. */
export function GraficoEsercizio({ e, m, poche, alto }) {
  const p = punti(e.points, { data: (x) => x.date, valore: m[0] }), solo = (e.points ?? []).at(-1);
  if (p.length > 1) return html`<${Grafico} key=${e.id + m[0]} punti=${p} nome=${m[1]} unita=${m[0] === "reps_total" ? s("rip.") : "kg"} cifre=${m[2]} poche=${poche} alto=${alto} />`;
  return solo && html`<${Vuoto}>${f(solo.imported ? "Totale importato, il %@: %@. Il grafico compare dal secondo giorno." : "Una seduta, il %@: %@. Il grafico compare dalla seconda.", data(solo.date), migliore(solo))}<//>`;
}
/** Il peso che la scheda propone per l'esercizio, da cambiare qui. Solo per gli esercizi della scheda attiva. */
export function TastoPeso({ id, fai, tipo = "collega" }) {
  const p = get("training.progression.get", { exercise_id: id });
  return p?.in_program ? html`<${Tasto} tipo=${tipo} classe="cifre" onClick=${() => fai(id)}>${p.load_kg != null ? f("Aggiorna il peso in scheda (ora %@)", kg(p.load_kg)) : s("Aggiorna il peso in scheda")}<//>` : null;
}
/** Il carico che il programma proporrà per un esercizio (MacLoadSheet). */
export function FoglioPeso({ esercizio, chiudi }) {
  const p = get("training.progression.get", { exercise_id: esercizio }), [nuovo, setNuovo] = useState(null), [motivo, setMotivo] = useState(s("Calibrazione")), ora = p?.load_kg;
  useEffect(() => { if (p !== undefined && nuovo === null) setNuovo(scritto(ora ?? 0)); }, [p]);
  const v = numero(nuovo, ora) ?? 0, ok = v > 0 && v <= 1000 && motivo.trim();
  useBozza([nuovo, motivo], nuovo !== null);
  const salva = async (e) => { e?.preventDefault(); if (ok && (await scrivi("training.load_changes.set", { exercise_id: esercizio, to_kg: v, reason: motivo }))) chiudi(); };
  return html`<form class="foglio-peso" onSubmit=${salva}><h2 class="grande">${s("Aggiorna il peso in scheda")}</h2>${ora != null && html`<p class="cifre">${v > 0 && v !== ora ? f("Da %@ a %@", kg(ora), kg(v)) : f("Ora in scheda: %@", kg(ora))}</p>`}
    <${Modulo}><${Campo} titolo="Nuovo carico (kg)"><${Testo} inputmode="decimal" aria-invalid=${fuori(nuovo, 1000)} valore=${nuovo} cambia=${setNuovo} /><//><${Campo} titolo="Motivo"><${Testo} valore=${motivo} cambia=${setMotivo} /><//><//>
    <${Comandi}><${Tasto} onClick=${chiudi}>Annulla<//><button type="submit" class="tasto primario" disabled=${!ok}>${s("Salva")}</button><//></form>`;
}

// ── Palestra
export const DISCHI = "25,20,15,10,5,2.5,1.25";
/** «20; 10; 2,5» o il testo salvato «20,10,2.5» → i dischi, dal più pesante (PlateText). */
export function leggiDischi(t) {
  t = String(t ?? ""); const larghi = /[;\s]/.test(t), pezzi = larghi ? t.split(/[;\s]+/).map((x) => x.replace(/^,+|,+$/g, "").replaceAll(",", ".")) : t.split(",");
  return [...new Set(pezzi.filter(Boolean).map(Number).filter((x) => x > 0 && x <= 100))].sort((a, b) => b - a);
}
/** Ciò che si scrive nel campo. Una virgola sola fra due cifre, senza spazi, in italiano è un decimale: «2,5» è un disco. Se ne verrebbe un peso che nessun
 *  disco ha («20,10»), separa. Nel testo salvato, invece, la virgola separa sempre. */
export function dischiScritti(t) {
  const x = String(t ?? "").trim(), solo = italiano && /^\d+,\d+$/.test(x) ? +x.replace(",", ".") : null;
  return leggiDischi(solo !== null && Number.isInteger(solo * 8) ? String(solo) : x);
}
export const mostraDischi = (l) => l.map((x) => n(x, 3)).join("; ");
export const dischiSalvati = () => leggiDischi(impostazione("training.plates", "") || DISCHI);
/** Un'impostazione salvata è un numero col punto o con la virgola, mai con le migliaia. */
const salvata = (k, base) => { const x = parseFloat(String(impostazione(k, "")).replace(",", ".")); return Number.isFinite(x) ? x : +base; };
/** Un campo che si salva con Invio o uscendo; vuoto o uguale al predefinito torna quello del nucleo. */
export function CampoImpostazione({ chiave, base, nome, massimo }) {
  const ora = salvata(chiave, base), vale = scritto(ora, 3), [v, set] = useState(null), x = v === null ? ora : aNumero(v), male = v !== null && !!fuori(v, massimo);   // non un confronto con `x`: per JavaScript null >= 0
  // Fuori dai limiti resta com'è scritto, segnato: non si salva e non si corregge da solo.
  const salva = () => { if (v === null || male) return; if (v !== vale) { if (x === null || x === +base) scrivi("settings.delete", { key: chiave }); else imposta(chiave, String(x)); } set(null); };
  return html`<input type="text" class="valore-impostazione" aria-label=${s(nome)} aria-invalid=${male ? "true" : null} value=${v ?? vale} onInput=${(e) => set(e.currentTarget.value)} onBlur=${salva} onKeyDown=${(e) => { if (e.key === "Enter") { e.preventDefault(); salva(); } }} />`;
}
export function CampoDischi() {
  const vale = dischiSalvati(), [t, set] = useState(null);
  const salva = () => { if (t === null) return; const l = dischiScritti(t); if (l.length && l.join() !== vale.join()) { if (l.join() === DISCHI) scrivi("settings.delete", { key: "training.plates" }); else imposta("training.plates", l.join()); } set(null); };
  return html`<input type="text" class="campo-dischi" aria-label=${s("Dischi (kg)")} title=${s("Per esempio 20; 10; 2,5")} value=${t ?? mostraDischi(vale)} onInput=${(e) => set(e.currentTarget.value)} onBlur=${salva} onKeyDown=${(e) => { if (e.key === "Enter") { e.preventDefault(); salva(); } }} />`;
}
/** Dischi per lato: il conto lo fa il nucleo, qui si scrive il peso totale. */
export function ProvaDischi() {
  const [t, set] = useState("60"), tot = numero(t) ?? 0, asta = salvata("training.bar_kg", 20), propri = leggiDischi(impostazione("training.plates", ""));
  const r = tot > asta ? get("training.plates", { total: tot, bar: asta, ...(propri.length ? { available: propri } : {}) }) : null, lato = r?.per_side ?? [];
  return html`<section class="pila"><h2 class="corpo-testo">${s("Quali dischi mettere")}</h2><div class="riga-campo"><span>${s("Carico totale")}</span><${Numero} valore=${t} cambia=${set} unita="kg" aria-label=${s("Carico totale")} /></div>
    ${r === undefined ? null : !r ? html`<small>${s("Il carico deve superare il peso del bilanciere.")}</small>` : html`<b class="titolo-riga cifre">${lato.length ? `${s("Per lato: ")}${lato.map((x) => n(x, 2)).join(" + ")} kg` : s("Solo il bilanciere.")}</b>${r.remainder > .001 && html`<small>${f("Restano %@ kg non coperti dai dischi.", n(r.remainder, 2))}</small>`}`}</section>`;
}
export const Attrezzi = () => html`<section class="pila"><h2 class="corpo-testo">${s("La tua palestra")}</h2><small>${s("Spegni gli attrezzi che non hai: la libreria e la creazione delle schede li escludono.")}</small>
  <div class="attrezzi">${(get("training.gym.list") ?? []).map((g) => html`<${Spunta} key=${g.name} titolo=${attrezzo(g.name)} acceso=${!!g.available} cambia=${(si) => scrivi("training.gym.set", { name: g.name, available: si })} />`)}</div></section>`;
/** Attrezzi, bilanciere, dischi e recupero di base. */
export function FoglioPalestra({ chiudi }) {
  return html`<div class="foglio-palestra"><h2 class="grande">${s("La mia palestra")}</h2>
    <div class="riga-campo"><span>${s("Recupero di base (s)")}</span><${CampoImpostazione} chiave="training.rest_s" base="90" massimo=${3600} nome="Recupero di base (s)" /></div>
    <div class="riga-campo"><span>${s("Peso del bilanciere (kg)")}</span><${CampoImpostazione} chiave="training.bar_kg" base="20" massimo=${100} nome="Peso del bilanciere (kg)" /></div>
    <div class="riga-campo"><span>${s("Dischi (kg)")}</span><${CampoDischi} /></div><hr /><${ProvaDischi} /><hr /><${Attrezzi} />
    <${Comandi}><${Tasto} tipo="primario" onClick=${chiudi}>Chiudi<//><//></div>`;
}

// ── Misure dei testi
let foglio;
/** Quanto è alto davvero un testo a una certa larghezza: serve per sapere quante righe restano sotto. */
export function altoTesto(t, px, peso, larga, righe = 3) {
  if (!t || larga <= 0) return 0;
  foglio ??= document.createElement("canvas").getContext("2d"); foglio.font = `${peso} ${px}px Inter`; foglio.letterSpacing = px >= 19 ? "-0.6px" : "0px";
  let r = 1, x = 0; const spazio = foglio.measureText(" ").width;
  for (const p of String(t).split(" ")) { const w = foglio.measureText(p).width; if (x && x + spazio + w > larga) { r++; x = w; } else x += (x ? spazio : 0) + w; }
  return Math.min(r, righe) * Math.ceil(px * 1.2) + 1;
}
