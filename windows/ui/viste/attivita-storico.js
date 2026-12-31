// Storico (MacHistoryView e MacWorkoutPanel in mac/App/MacTraining.swift): tutto ciò che si è fatto, anche nelle parti spente, e il dettaglio accanto.
import { html, useEffect, useLayoutEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, attende, scrivi } from "../nucleo.js";
import { nav, PARTI, parteAccesa } from "../nav.js";
import { s, f } from "../lingua.js";
import { oggi, dataAnno, dataCorta, formatta, durata, n, lunedi, sposta, distanza } from "../formati.js";
import { Scheda, Segmenti, Menu, Tasto, useLarga } from "../componenti.js";
import { CercaTestata } from "../bacheca.js";
import { Detto, tacche } from "../grafico.js";
import { useScopre } from "../movimento.js";
import { NotaTotali, EserciziDelGiorno } from "./totali.js";
import { Cerchio } from "./pesistica-comune.js";
import { tenuto, sportDi, lontano, andatura } from "./attivita-comune.js";
import { PaginaPiena, TabellaScelta, inOrdine } from "./attivita-tabella.js";

const nomeParte = (a) => PARTI.find((p) => p[0] === a)?.[1] ?? "Pesistica", tipoDi = (x) => s(x.area === "cardio" ? sportDi(x.sport).nome : nomeParte(x.area));
const giornoIntero = (d) => formatta(d, { weekday: "long", day: "numeric", month: "long" }).replace(",", "");
const COLONNE = [
  { id: "data", titolo: "Data", peso: 110, vale: (r) => r.data, testo: (r) => dataAnno(r.data) }, { id: "nome", titolo: "Seduta", peso: 180, vale: (r) => r.nome, testo: (r) => r.nome }, { id: "tipo", titolo: "Tipo", peso: 96, vale: (r) => r.tipo, testo: (r) => r.tipo },
  // Serie e volume solo dove hanno senso: una corsa non ne ha zero, non ne ha.
  { id: "serie", titolo: "Serie", peso: 60, vale: (r) => r.serie, testo: (r) => (r.serie > 0 ? r.serie : "–") }, { id: "volume", titolo: "Volume (kg)", peso: 100, vale: (r) => r.volume, testo: (r) => (r.volume > 0 ? n(r.volume, 0) : "–") }, { id: "durata", titolo: "Durata", peso: 80, vale: (r) => r.secondi, testo: (r) => durata(r.secondi) }];
let ordineTenuto = ["data", false];

export function Storico() {
  const letta = get("training.history.brief"), tutte = letta ?? [], sett = get("training.history.week", { date: oggi() }), importati = get("training.totals.days"), [ordine, setOrdine] = useState(ordineTenuto);
  const quale = tenuto.storico, q = tenuto.cerca.trim().toLowerCase(), forza = quale === "all" || quale === "strength", totali = forza ? importati ?? [] : [], trova = (r) => !q || r.nome.toLowerCase().includes(q);
  const parti = PARTI.filter((p) => parteAccesa(p[0]) || tutte.some((x) => x.area === p[0]));
  const vere = tutte.filter((x) => quale === "all" || x.area === quale).map((x) => ({ id: x.id, data: x.started_at, nome: s(x.name), tipo: tipoDi(x), serie: x.sets ?? 0, volume: x.volume_kg ?? 0, secondi: x.duration_s ?? 0 })).filter(trova);
  // Un giorno importato per totali ha un id negativo: non si confonde con una seduta.
  const giorni = totali.map((d, i) => ({ id: -i - 1, data: d.date, nome: s("Totali importati"), tipo: s("Pesistica"), serie: d.sets ?? 0, volume: d.volume_kg ?? 0, secondi: d.seconds ?? 0, conta: d.counts })).filter(trova);
  const righe = inOrdine([...vere, ...giorni], COLONNE, ordine), scelta = tenuto.seduta, scegli = (id) => tenuto.cambia({ seduta: id }), pronte = !attende(letta, importati);
  useEffect(() => { if (pronte && tenuto.seduta === null && righe.length) scegli(righe[0].id); }, [pronte]);
  const conto = forza ? f("%lld sedute · volume %@ kg", vere.length, n(vere.reduce((t, r) => t + r.volume, 0), 0)) : f("%lld attività", vere.length), giorno = scelta < 0 ? totali[-scelta - 1] : null;
  return html`<${PaginaPiena} titolo="Allenamento" luogo="training" due coda=${html`<${CercaTestata} valore=${tenuto.cerca} cambia=${(v) => tenuto.cambia({ cerca: v })} segno="Cerca una seduta" />`}>
    <section class="elenco-storico"><${Filtro} voci=${[["all", "Tutte"], ...parti.map((p) => [p[0], p[1]])]} scelta=${quale} cambia=${(v) => tenuto.cambia({ storico: v })} conto=${conto} />
      ${sett && html`<small class="settimana-storico">${f("Questa settimana: %lld attività · %@ kg di volume · %@", sett.sessions ?? 0, n(sett.volume_kg ?? 0, 0), durata(sett.duration_s ?? 0))}</small>`}<${NotaTotali} giorni=${totali} />
      <${VolumeSettimane} righe=${[...vere, ...giorni.filter((r) => r.conta)]} />
      <${TabellaScelta} nome="Storico" righe=${righe} colonne=${COLONNE} scelte=${new Set(scelta === null ? [] : [scelta])} scegli=${scegli} ordine=${ordine} ordina=${(o) => { ordineTenuto = o; setOrdine(o); }} vuota=${pronte && html`<${Cerchio} icona="timer" titolo="Nessuna seduta">Le sedute concluse compaiono qui, con serie e volume.<//>`} /></section>
    <aside class="lato-storico">${giorno ? html`<${GiornoImportato} key=${scelta} d=${giorno} />` : html`<${PannelloSeduta} key=${scelta} id=${scelta < 0 ? null : scelta} breve=${tutte.find((x) => x.id === scelta)} tolta=${() => scegli(null)} />`}</aside><//>`;
}
/** Le parti in fila, se ci stanno accanto al conto; altrimenti un menu (ViewThatFits). */
function Filtro({ voci, scelta, cambia, conto }) {
  const [d, w] = useLarga(), prova = useRef(), nota = useRef(), [ci, set] = useState(false);
  useLayoutEffect(() => { if (w) set(prova.current.offsetWidth + nota.current.offsetWidth + 16 <= w); });
  const fila = html`<${Segmenti} voci=${voci} scelta=${scelta} cambia=${cambia} nome="Tipo" />`;
  return html`<div class="filtro-storico" ref=${d}><div class="prova-fila" ref=${prova} aria-hidden="true" inert>${fila}</div>${ci ? fila : html`<${Menu} valore=${scelta} cambia=${cambia} voci=${voci} aria-label=${s("Tipo")} />`}<span class="spazio" /><small ref=${nota}>${conto}</small></div>`;
}
/** Una barra per settimana, con date vere: una settimana senza sedute lascia il suo posto vuoto. */
function VolumeSettimane({ righe }) {
  const somma = new Map(); for (const r of righe) { const l = lunedi(String(r.data).slice(0, 10)); somma.set(l, (somma.get(l) ?? 0) + r.volume); }
  const v = [...somma].sort(([a], [b]) => (a < b ? -1 : 1)); return v.length > 1 && v.some(([, x]) => x > 0) ? html`<${Barre} v=${v} />` : null;
}
function Barre({ v }) {
  const [d, larga] = useLarga(), area = useRef(), [letta, setLetta] = useState(null), h = 100, quante = distanza(v[0][0], v.at(-1)[0]) / 7 + 1, segni = tacche(0, Math.max(...v.map(([, x]) => x)), 4), cima = segni.at(-1), asse = Math.max(...segni.map((x) => n(x, 0).length)) * 6.6 + 8;
  useScopre(area);
  const w = Math.max(40, larga - asse), passo = w / quante, posto = (l) => (distanza(v[0][0], l) / 7) * passo, y = (x) => 1 + (1 - x / cima) * (h - 2), ogni = Math.max(1, Math.ceil((quante - 1) / 6)), su = letta === null ? null : v[letta];
  const detto = ([l, x]) => `${f("Settimana del %@", dataAnno(l))} · ${n(x, 0)} kg`, vicina = (e) => { const x = e.clientX - area.current.getBoundingClientRect().left; let i = 0; v.forEach(([l], j) => { if (Math.abs(posto(l) + passo / 2 - x) < Math.abs(posto(v[i][0]) + passo / 2 - x)) i = j; }); return i; };
  return html`<div class="volume-settimane"><div class="grafico" ref=${d}><div class="area-grafico" ref=${area} style=${{ height: "120px" }} onPointerMove=${(e) => setLetta(vicina(e))} onPointerLeave=${() => setLetta(null)}>${larga > 0 && html`<svg width=${larga} height="120" role="img" aria-label=${`${s("Volume (kg)")}: ${v.map(detto).join("; ")}`}>
    ${segni.map((x) => html`<line key=${"r" + x} class="tacca" x1="0" x2=${w} y1=${Math.round(y(x)) + 0.5} y2=${Math.round(y(x)) + 0.5} /><text key=${"t" + x} x=${w + 5} y=${y(x) + 4}>${n(x, 0)}</text>`)}
    ${Array.from({ length: Math.ceil(quante / ogni) }, (_, i) => sposta(v[0][0], i * ogni * 7)).map((l) => html`<line key=${"g" + l} class="tacca" x1=${Math.round(posto(l)) + 0.5} x2=${Math.round(posto(l)) + 0.5} y1="0" y2=${h} /><text key=${"d" + l} x=${posto(l) + 4} y=${h + 15}>${dataCorta(l)}</text>`)}
    <g><rect width=${larga} height=${h} fill="none" />${v.map(([l, x]) => x > 0 && html`<rect key=${l} class="barra-volume" x=${posto(l) + passo * 0.1} width=${passo * 0.8} y=${y(x)} height=${y(0) - y(x)} rx=${Math.min(4, passo * 0.2)} />`)}</g>
    ${su && html`<line class="lettura" x1=${posto(su[0]) + passo / 2} x2=${posto(su[0]) + passo / 2} y1="0" y2=${h} />`}</svg>`}${su && html`<${Detto} x=${posto(su[0]) + passo / 2} y=${y(su[1])} larga=${larga}>${detto(su)}<//>`}</div></div></div>`;
}
function GiornoImportato({ d }) {
  const righe = (get("training.totals.list", { from: d.date, to: d.date }) ?? []).filter((x) => x.source === d.source);
  return html`<div class="pannello-seduta"><h2 class="grande">${giornoIntero(d.date)}</h2><${Scheda} area="training"><${EserciziDelGiorno} giorno=${d} righe=${righe} /><//><div><${Tasto} onClick=${() => nav.mostra("trainTotals")}>Modifica i totali importati<//></div></div>`;
}
/** La seduta scelta: gli esercizi con le loro serie; per un'attività senza serie, i suoi dati. */
function PannelloSeduta({ id, breve, tolta }) {
  const w = get("training.workout.get", { id: id ?? 0 }), [chiede, setChiede] = useState(false), d = useRef(); useEffect(() => { if (chiede) { d.current.scrollIntoView({ block: "nearest" }); d.current.querySelector("button").focus(); } }, [chiede]);
  if (id === null) return html`<${Cerchio} icona="timer" titolo="Scegli una seduta">Esercizi, carichi e ripetizioni compaiono qui.<//>`;
  if (!w) return null;
  const passo = breve && andatura(breve.sport, breve.duration_s, breve.distance_m), fatti = breve && !w.exercises?.length && [["Tipo", tipoDi(breve)], ["Durata", durata(breve.duration_s ?? 0)], breve.distance_m > 0 && ["Distanza", lontano(breve.distance_m, breve.sport)], passo && ["Andatura", passo]].filter(Boolean);
  const elimina = async () => { setChiede(false); if (await scrivi("training.workout.delete", { id })) tolta(); };
  return html`<div class="pannello-seduta"><h2 class="grande">${s(w.name)}</h2><small>${giornoIntero(w.started_at)} · ${durata(breve?.duration_s ?? w.elapsed_s ?? 0)}</small>
    ${fatti && html`<${Scheda} area="training"><dl class="dati-attivita">${fatti.map(([t, v]) => html`<div key=${t}><dt>${s(t)}</dt><dd>${v}</dd></div>`)}</dl><//>`}
    ${(w.exercises ?? []).map((x) => html`<${Scheda} key=${x.id} icona="train" titolo=${x.name} area="training"><ul class="serie-storico">${x.sets.map((r, i) => html`<li key=${i}><span>${r.set_type === "warmup" ? s("Riscaldamento") : f("Serie %lld", i + 1)}</span><b>${n(r.load_kg, 2)} kg × ${r.reps ?? 0}${r.rir != null ? ` · RIR ${r.rir}` : ""}</b></li>`)}</ul><//>`)}
    ${w.note && html`<small>${s(w.note)}</small>`}
    ${chiede ? html`<div class="chiede-elimina" role="alertdialog" aria-label=${s("Eliminare questa seduta dallo storico?")} ref=${d} onKeyDown=${(e) => { if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); setChiede(false); } }}><b>${s("Eliminare questa seduta dallo storico?")}</b><small>${s("Non si può annullare.")}</small><p><${Tasto} onClick=${() => setChiede(false)}>Annulla<//><${Tasto} pericolo onClick=${elimina}>Elimina<//></p></div>` : html`<div><${Tasto} pericolo onClick=${() => setChiede(true)}>Elimina la seduta<//></div>`}</div>`;
}
