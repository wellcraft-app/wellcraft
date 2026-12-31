// Ciò che le pagine di Allenamento hanno in comune: sport, testi, il grafico delle settimane, i fogli (CardioForm.swift, MacMove.swift, MacTrainingPage.swift).
import { html, useRef, useState } from "../terze/preact-htm.js";
import { get, impostazione, ricordo, notifica } from "../nucleo.js";
import { nav, PARTI, parteAccesa, sportAcceso } from "../nav.js";
import { s, f } from "../lingua.js";
import { oggi, adesso, sposta, distanza, formatta, dataCorta, durata, maiuscola, n, quanti } from "../formati.js";
import { Tasto, Vuoto, useLarga } from "../componenti.js";
import { MenuTestata } from "../bacheca.js";
import { useDisegno } from "../movimento.js";

// ── Sport. `distanza`: lunga (km o miglia), corta (metri), nessuna. `suo`: il campo che ha solo questo sport.
export const SPORT = [
  { id: "run", nome: "Corsa", distanza: "lunga", suo: ["elevation_m", "Dislivello (m)", 20000] }, { id: "walk", nome: "Camminata", distanza: "lunga", suo: ["elevation_m", "Dislivello (m)", 20000] },
  { id: "cycle", nome: "Ciclismo", distanza: "lunga", suo: ["elevation_m", "Dislivello (m)", 20000] }, { id: "swim", nome: "Nuoto", distanza: "corta", suo: ["pool_m", "Vasca (m)", 100] },
  { id: "row", nome: "Canottaggio", distanza: "corta", suo: ["stroke_rate", "Colpi al minuto", 100] }, { id: "elliptical", nome: "Ellittica", distanza: "lunga", suo: ["level", "Livello", 100] },
  { id: "other", nome: "Altro sport", distanza: "", suo: ["effort", "Fatica, da 1 a 10", 10] },
];
export const sportDi = (id) => SPORT.find((x) => x.id === id) ?? SPORT[6];
const DURATA = SPORT.filter((x) => x.id !== "other");
export const sportAccesi = () => DURATA.filter((x) => sportAcceso(x.id));
/** Gli sport che si possono registrare: quelli di Cardio e, se accesa, la voce libera. */
export const daRegistrare = (parte) => (parte === "cardio" ? sportAccesi() : parte === "sports" ? [sportDi("other")] : [...(parteAccesa("cardio") ? sportAccesi() : []), ...(parteAccesa("sports") ? [sportDi("other")] : [])]);
export const partiAccese = () => PARTI.filter((p) => parteAccesa(p[0]));
/** Le attività di una parte, fra quelle di `training.history.brief`. Gli sport spenti escono da Cardio, non dallo Storico. */
export const righeDi = (lista, parte) => (lista ?? []).filter((x) => x.area === parte && !(parte === "cardio" && x.sport !== "other" && !sportAcceso(x.sport ?? "")));

// ── Distanza e andatura
export const MIGLIO = 1609.344;
export const miglia = () => impostazione("units.distance", "km") === "mi";
export const lontano = (m, sport = "run") => (sportDi(sport).distanza === "corta" ? `${n(m, 0)} m` : miglia() ? `${n(m / MIGLIO, 2)} mi` : `${n(m / 1000, 2)} km`);
export const minSec = (x) => { x = Math.round(x); return `${Math.floor(x / 60)}:${String(x % 60).padStart(2, "0")}`; };
export function andatura(sport, secondi, metri) {
  if (!(secondi > 0 && metri > 0)) return null;
  const per = (q) => minSec((secondi / metri) * q), mi = miglia();
  if (sport === "run" || sport === "walk") return mi ? f("%@ al miglio", per(MIGLIO)) : f("%@ al km", per(1000));
  if (sport === "cycle" || sport === "elliptical") { const v = (metri / secondi) * 3.6; return mi ? `${n((v / MIGLIO) * 1000, 1)} mph` : `${n(v, 1)} km/h`; }
  return sport === "swim" ? f("%@ ogni 100 m", per(100)) : sport === "row" ? f("%@ ogni 500 m", per(500)) : null;
}
/** Il nome di una corsa lo scrive la persona o viene dal suo piano: si traduce solo «Corsa», che mette l'app. */
export const titoloAttivita = (a) => (a.sport === "run" && a.name !== "Corsa" ? a.name : s(a.name));
/** Uno sport con un nome scritto a mano è lo stesso anche se cambiano maiuscole e spazi. */
export const chiaveSport = (a) => (a.sport === "other" ? "nome:" + (a.name ?? "").trim().toLowerCase() : a.sport);
export const nomeSport = (a) => (a.sport === "other" ? (a.name ?? "").trim() : s(sportDi(a.sport).nome));
export const rigaAttivita = (a, passo = true) => [a.distance_m > 0 && lontano(a.distance_m, a.sport), durata(a.duration_s ?? 0), passo && andatura(a.sport, a.duration_s, a.distance_m)].filter(Boolean).join(" · ");

// ── Date
export const giornoNome = (d) => formatta(d, { weekday: "long" });
/** «oggi», «mercoledì» nell'ultima settimana, poi «14 set». */
export function quando(d) { const fa = distanza(String(d).slice(0, 10), oggi()); return fa === 0 ? s("oggi") : fa > 0 && fa < 7 ? giornoNome(d) : dataCorta(d); }
/** Adesso, nel giorno dell'app (nel banco il giorno è fermo). */
export const istante = () => { const d = new Date(), [a, m, g] = oggi().split("-").map(Number), [h, k] = adesso().split(":").map(Number); return new Date(a, m - 1, g, h, k, d.getSeconds()); };
export const marca = (d) => { const p = (x) => String(x).padStart(2, "0"); return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}T${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`; };
export const PERIODI = [[28, "4 settimane"], [91, "3 mesi"], [182, "6 mesi"], [0, "Sempre"]];
export const daPeriodo = (giorni) => (giorni > 0 ? { from: sposta(oggi(), -giorni) } : {});
export const periodo = { get v() { return +(ricordo.leggi("desk.attivita.giorni") ?? 91); }, cambia(v) { ricordo.scrivi("desk.attivita.giorni", String(v)); notifica(); } };
/** Ciò che ogni scheda ricorda finché l'app è aperta. */
export const tenuto = { sport: {}, storico: "all", cerca: "", seduta: null, cambia(x) { Object.assign(this, x); notifica(); } };

// ── Letture della settimana
export const SETTIMANE = 12;
/** La settimana, le attività delle ultime dodici e da quando. */
export function storia() { const sett = get("training.history.week", { date: oggi() }), da = sett ? sposta(sett.from, -7 * (SETTIMANE - 1)) : null; return { sett, da, tutte: da ? get("training.history.brief", { from: da }) : undefined }; }

/** Le ultime settimane: una barra ciascuna, il valore sull'ultima, le date agli estremi. Col puntatore o con le frecce si legge una settimana. */
export function GraficoSettimane({ righe, da, carico }) {
  const chili = Array(SETTIMANE).fill(0), tempo = Array(SETTIMANE).fill(0), volte = Array(SETTIMANE).fill(0);
  for (const r of righe) { const i = Math.floor(distanza(da, String(r.started_at).slice(0, 10)) / 7); if (i >= 0 && i < SETTIMANE) { chili[i] += r.volume_kg ?? 0; tempo[i] += r.duration_s ?? 0; volte[i]++; } }
  carico = carico && chili.some((x) => x > 0);
  const v = carico ? chili : tempo, alto = Math.max(...v, 0.001), [letta, setLetta] = useState(null), [d, larga] = useLarga(), area = useRef(), [p, disegna] = useDisegno(area), su = letta ?? SETTIMANE - 1, passo = (larga + 4) / SETTIMANE;
  const corto = (x) => (carico ? `${n(x, 0)} kg` : durata(Math.trunc(x))), didascalia = s(carico ? "Volume, ultime 12 settimane" : "Tempo, ultime 12 settimane");
  const detto = (i) => `${dataCorta(sposta(da, i * 7))}: ${[quanti(volte[i], "1 volta", "%lld volte"), tempo[i] > 0 && durata(Math.trunc(tempo[i])), carico && chili[i] > 0 && `${n(chili[i], 0)} kg`].filter(Boolean).join(" · ")}`;
  const testo = corto(v[su]), mezza = Math.min(larga / 2, testo.length * 4), x = passo * (su + 0.5) - 2, dove = (e) => Math.min(SETTIMANE - 1, Math.max(0, Math.floor((e.clientX - area.current.getBoundingClientRect().left) / passo)));
  const tasti = (e) => { const m = { ArrowLeft: -1, ArrowDown: -1, ArrowRight: 1, ArrowUp: 1 }[e.key]; if (m) { e.preventDefault(); setLetta(Math.min(SETTIMANE - 1, Math.max(0, su + m))); } };
  return html`<div class="settimane" ref=${d} role="slider" tabindex="0" aria-label=${didascalia} aria-valuemin="1" aria-valuemax=${SETTIMANE} aria-valuenow=${su + 1} aria-valuetext=${detto(su)} onKeyDown=${tasti} onBlur=${() => setLetta(null)}>
    <div class=${"colonnine" + disegna} ref=${area} onPointerMove=${(e) => setLetta(dove(e))} onPointerLeave=${() => setLetta(null)}>${v.map((y, i) => html`<i class=${`${y > 0 ? "" : "vuota-sett"}${i === su ? " su" : ""}`} style=${{ height: (y > 0 ? Math.max(5, ((64 * y) / alto) * p) : 2) + "px" }} />`)}
      ${v[su] > 0 && larga > 0 && html`<b style=${{ left: Math.min(Math.max(x, mezza), larga - mezza) + "px", top: 84 - (64 * v[su]) / alto - 10 + "px" }}>${testo}</b>`}</div>
    <div class="estremi"><span>${dataCorta(da)}</span><span>${dataCorta(oggi())}</span></div><small>${letta === null ? didascalia : detto(letta)}</small></div>`;
}

// ── Pezzi
/** «Altro»: ciò che non ha un riquadro, uguale in tutte le schede. */
export const AltroMenu = () => html`<${MenuTestata} testo="Altro" voci=${[{ testo: "Misure del corpo", fai: () => nav.mostra("trainMeasures") }, { testo: "Totali importati", fai: () => nav.mostra("trainTotals") }, { testo: "Documenti", fai: () => nav.mostra("trainDocs") }]} />`;
/** Un numero grande con la sua didascalia. */
export const Cifra = ({ valore, nome }) => html`<div class="cifra"><b class="grande cifre">${valore}</b><small>${nome}</small></div>`;
/** Un elenco dentro un riquadro aperto: titolo, scheda grigia, «Chiudi» (MacTrainingListSheet). */
export const FoglioElenco = ({ titolo, chiudi, children }) => html`<div class="foglio-elenco"><h2 class="grande">${titolo}</h2><div class="scorri">${children}</div><footer><${Tasto} onClick=${chiudi}>Chiudi<//></footer></div>`;
/** Un riquadro senza niente da mostrare, con l'aria del Mac (DeskEmpty). */
export const Niente = ({ azione, children }) => html`<div class="ancora-niente"><${Vuoto} azione=${azione}>${children}<//></div>`;
export const Sotto = ({ children }) => html`<p class="sub">${typeof children === "string" ? s(children) : children}</p>`;
export { maiuscola };
