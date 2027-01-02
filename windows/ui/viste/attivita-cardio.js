// Cardio e Altri sport (mac/App/MacMove.swift): la settimana, l'andamento e le attività; Cardio ha in cima la programmazione. Due pagine con lo stesso disegno:
// Cardio ha gli sport con distanza e passo, Altri sport quelli a cui il nome lo dà la persona.
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, leggi, scrivi, erroreDi, attende } from "../nucleo.js";
import { apriMappa } from "../mappa-corsa.js";
import { useRichiesta, sportAcceso } from "../nav.js";
import { apertura } from "../apertura.js";
import { s, f } from "../lingua.js";
import { oggi, durata, maiuscola, n, orologio, quanti, dataLunga } from "../formati.js";
import { Icona, Riquadro, Tasto, Menu, Segmenti, Apribile, Foglio, Interruttore, useLarga } from "../componenti.js";
import { riquadro } from "../griglia.js";
import { PaginaBacheca, TastoTestata, disposizioni } from "../bacheca.js";
import { Grafico, punti } from "../grafico.js";
import { useCambio } from "../movimento.js";
import { righeDi, lontano, andatura, titoloAttivita, chiaveSport, nomeSport, rigaAttivita, quando, PERIODI, daPeriodo, periodo, tenuto, miglia, MIGLIO, sportDi, storia, GraficoSettimane, AltroMenu, Cifra, FoglioElenco, Niente } from "./attivita-comune.js";
import { Chiede } from "./impostazioni-parti.js";
import { Rimando } from "./impostazioni-ia.js";
import { SceltaParti } from "./attivita-scelte.js";
import { Registra } from "./attivita-registra.js";
import { PlanProssima, PlanAttiva, PlanGenera, PlanScegli, PlanSedute, sedutaDi, nomePiano, generaPrima, offriNato } from "./attivita-piani.js";
import { PlanEditor, vuota, daPiano } from "./attivita-editor.js";
import { Guida } from "./attivita-guida.js";

const NOMI = { prossima: "Prossima seduta", programma: "Programmazione attiva", genera: "Nuova programmazione", settimana: "Settimana", piano: "Piano di corsa", andamento: "Andamento", attivita: "Attività" };
const riquadri = (parte, piano) => [...(parte === "cardio" ? [riquadro("prossima", ["tall", "large"], { start: "large", top: true }), riquadro("programma", ["tall"], { top: true }), riquadro("genera", ["full"], { top: true })] : []), riquadro("settimana", [parte === "sports" ? "full" : "wide"]), ...(piano ? [riquadro("piano", ["small"])] : []), riquadro("andamento", ["large"]), riquadro("attivita", ["tall"])];
/** Le attività di una pagina e gli sport che hanno dei dati, dal più praticato. */
const mie = (parte, l) => (l ?? []).filter((a) => (parte === "cardio" ? a.sport !== "other" && sportAcceso(a.sport) : a.sport === "other"));
const scelteDi = (tutte) => { const m = new Map(); for (const a of tutte) { const k = chiaveSport(a); m.set(k, { nome: m.get(k)?.nome ?? nomeSport(a), q: (m.get(k)?.q ?? 0) + 1 }); } return [...m].sort((a, b) => b[1].q - a[1].q || (a[0] < b[0] ? -1 : 1)).map(([k, v]) => [k, v.nome]); };

export const Cardio = () => html`<${Muoversi} parte="cardio" />`;
export const AltriSport = () => html`<${Muoversi} parte="sports" />`;
function Muoversi({ parte }) {
  const vista = parte === "cardio" ? "trainCardio" : "trainSports", pagina = "training." + parte, [foglio, setFoglio] = useState(null), [da, setDa] = useState("attivita"), [scelta, setScelta] = useState(null), [guida, setGuida] = useState(false);
  const arg = { area: "cardio", date: oggi() }, piano = parte === "cardio" ? get("plans.next", arg) : null, guasto = parte === "cardio" && !!erroreDi("plans.next", arg);
  // Il piano di corsa si legge in «Programmazione attiva»: il suo riquadro resta a chi lo ha in una disposizione salvata.
  const aveva = parte === "cardio" && sportAcceso("run") && disposizioni.di(pagina, riquadri(parte, false)).order.includes("piano");
  const w = piano === undefined ? [] : generaPrima(riquadri(parte, aveva), parte === "cardio" && !guasto && piano === null);
  const letta = get("cardio.list", daPeriodo(periodo.v)), tutte = mie(parte, letta), filtro = tenuto.sport[parte] ?? "", lista = filtro ? tutte.filter((a) => chiaveSport(a) === filtro) : tutte;
  const apri = (x, dove) => apertura.lascia(() => { setDa(dove); setFoglio(x); }), chiudi = () => setFoglio(null), scegli = (id) => setScelta(id === piano?.session?.id ? null : id);
  const inizia = (x) => { if (!x) return apri({ id: "log" }, "prossima"); setScelta(null); apri({ id: "done-" + x.id, che: "done", seduta: { ...x, legacy: !!piano.plan?.legacy } }, "prossima"); };
  const scrivi = async (copia) => { const id = piano?.plan?.id ?? 0, j = await leggi(copia ? "plans.base" : "plans.get", !copia ? { id } : id === 0 ? { source: "run_plan" } : { source: "plan", id }); if (j) { const b = daPiano(j, copia ? null : id); apri({ id: "write-" + b.k, che: "write", bozza: b }, "programma"); } };
  const nuova = (dove) => { const b = vuota("cardio"); apri({ id: "write-" + b.k, che: "write", bozza: b }, dove); };
  useRichiesta({ activity: () => apri({ id: "log" }, "settimana") });
  const pannello = (x) => { switch (x.che ?? x.id) {
    case "log": return html`<${Registra} voce=${null} parte=${parte} />`;
    case "plan": { const p = get("training.run.plan.get"); return html`<${FoglioElenco} titolo=${s("Piano di corsa")} chiudi=${chiudi}><${CorseDelPiano} tutte=${p?.sessions ?? []} prossima=${p?.next_id} /><//>`; }
    case "all": return html`<${Tutte} lista=${lista} chiudi=${chiudi} apri=${(id) => setFoglio({ id: "one-" + id, che: "one", n: id })} />`;
    case "one": return html`<${Dettaglio} id=${x.n} indietro=${() => setFoglio({ id: "all" })} correggi=${() => setFoglio({ id: "edit-" + x.n, che: "edit", n: x.n })} chiudi=${chiudi} />`;
    case "edit": return html`<${Registra} voce=${get("cardio.get", { id: x.n })} />`;
    case "done": return html`<${Registra} voce=${null} parte=${parte} seduta=${x.seduta} />`;
    case "choose": return html`<${PlanScegli} piano=${piano} mostrata=${sedutaDi(piano, scelta)?.id} scegli=${(id) => { scegli(id); chiudi(); }} chiudi=${chiudi} />`;
    case "sessions": return html`<${FoglioElenco} titolo=${nomePiano(piano?.plan)} chiudi=${chiudi}><${PlanSedute} sedute=${piano?.sessions ?? []} piano=${piano} scegli=${(id) => { scegli(id); chiudi(); }} /><//>`;
    case "write": return html`<div class="editor-nudo"><${PlanEditor} bozza=${x.bozza} chiudi=${chiudi} /></div>`; } };
  const uno = (id, c) => { switch (id) {
    case "prossima": return html`<${PlanProssima} area="cardio" piano=${piano} guasto=${guasto} scelta=${scelta} scegli=${setScelta} inizia=${inizia} altre=${() => apri({ id: "choose" }, "prossima")} genera=${() => setGuida(true)} />`;
    case "programma": return html`<${PlanAttiva} area="cardio" piano=${piano} mostrata=${sedutaDi(piano, scelta)?.id} c=${c} modifica=${() => scrivi(false)} base=${() => scrivi(true)} scriviTu=${() => nuova("programma")} scegli=${scegli} tutte=${() => apri({ id: "sessions" }, "programma")} />`;
    case "genera": return html`<${PlanGenera} area="cardio" c=${c} genera=${() => setGuida(true)} scriviTu=${() => nuova("genera")} />`;
    case "settimana": return html`<${Settimana} parte=${parte} c=${c} />`;
    case "piano": return html`<${PianoCorsa} tutto=${() => apri({ id: "plan" }, "piano")} />`;
    case "andamento": return html`<${Andamento} tutte=${tutte} pronta=${!attende(letta)} c=${c} />`;
    default: return html`<${Attivita} lista=${lista} pronta=${!attende(letta)} scelte=${scelteDi(tutte)} filtro=${filtro} filtra=${(k) => tenuto.cambia({ sport: { ...tenuto.sport, [parte]: k } })} c=${c} apri=${(id) => apri({ id: "one-" + id, che: "one", n: id }, "attivita")} tutto=${() => apri({ id: "all" }, "attivita")} />`; } };
  const nascosto = foglio && w.length > 0 && disposizioni.di(pagina, w).hidden.includes(da);
  return html`<${PaginaBacheca} area="training" pagina=${pagina} titolo="Allenamento" luogo="training" riquadri=${w} nome=${(id) => s(NOMI[id] ?? id)} scelte=${html`<${SceltaParti} />`}
    coda=${html`<${TastoTestata} aria-label=${s(parte === "cardio" ? "Registra cardio" : "Registra uno sport")} onClick=${() => apri({ id: "log" }, "settimana")}>Registra<//><${AltroMenu} />`}
    contenuto=${(id, c) => html`<${Apribile} aperto=${da === id ? foglio : null} titolo=${parte === "cardio" ? "Cardio" : "Altri sport"} chiudi=${chiudi} pannello=${pannello} nudo>${uno(id, c)}<//>`}
    piede=${(nascosto || guida) && html`${nascosto && html`<${Foglio} titolo=${parte === "cardio" ? "Cardio" : "Altri sport"} chiudi=${chiudi} senzaTesta classe="riquadro-sciolto area-training">${pannello(foglio)}<//>`}${guida && html`<${Guida} area="cardio" fatto=${(r) => { setGuida(false); if (r) offriNato(r); }} />`}`} />`;
}

// ── Settimana
export function Settimana({ parte, c }) {
  const { sett, da, tutte } = storia(), righe = righeDi(tutte, parte);
  if (!sett || !tutte) return html`<${Riquadro} icona="calendar" titolo="Settimana" area="training" />`;
  const ora = righe.filter((x) => x.started_at >= sett.from), tempo = ora.reduce((t, x) => t + (x.duration_s ?? 0), 0), m = new Map();
  // La distanza si legge sport per sport: bici e nuoto non si sommano.
  for (const x of ora) if (x.distance_m > 0) { const k = chiaveSport(x), v = m.get(k) ?? { nome: nomeSport(x), sport: x.sport, m: 0 }; v.m += x.distance_m; m.set(k, v); }
  const lunghi = [...m.values()].sort((a, b) => b.m - a.m), larga = c.dentro > 560, primo = html`<${Cifra} valore=${durata(tempo)} nome=${quanti(ora.length, "1 attività", "%lld attività")} />`, altri = (q) => lunghi.slice(0, q).map((x) => html`<${Cifra} key=${x.nome} valore=${lontano(x.m, x.sport)} nome=${x.nome} />`), grafico = html`<${GraficoSettimane} righe=${righe} da=${da} />`;
  return html`<${Riquadro} icona="calendar" titolo="Settimana" area="training">${larga && righe.length ? html`<div class="settimana-larga"><div>${ora.length ? html`<div class="cifre-larghe">${primo}${altri(2)}</div>` : html`<p class="sub">${s("Niente di registrato questa settimana.")}</p>`}</div><div style=${{ width: Math.min(420, c.dentro * 0.45) + "px" }}>${grafico}</div></div>`
    : html`${ora.length ? html`<div class="cifre-fila">${primo}${c.dentro > 300 && (c.dentro > 420 || lunghi.length === 1) && altri(larga ? 3 : 1)}</div>${c.dentro <= 300 && lunghi[0] && html`<small class="tronca">${lunghi[0].nome}: ${lontano(lunghi[0].m, lunghi[0].sport)}</small>`}` : html`<${Niente}>Niente di registrato questa settimana.<//>`}${!larga && righe.length > 0 && html`<div class="sotto-cifre">${grafico}</div>`}`}<//>`;
}

// ── Piano di corsa
/** Le corse del piano. Il nome è quello scritto dalla persona: tradurne solo alcuni li mescolava. */
export const CorseDelPiano = ({ tutte, prossima }) => html`<ul class="righe corse">${tutte.map((x) => { const su = x.id === prossima, q = x.done_count ?? 0, m = x.target_m != null ? lontano(x.target_m) : x.target_s != null ? durata(x.target_s) : ""; return html`<li key=${x.id} class=${su ? "su" : ""}><b title=${x.name}>${x.name}</b><small>${[m, su ? s("prossima") : q === 1 ? s("1 volta") : q > 1 ? f("%lld volte", q) : ""].filter(Boolean).join(" · ")}</small></li>`; })}</ul>`;
export function PianoCorsa({ tutto }) {
  const p = get("training.run.plan.get"), tutte = p?.sessions ?? [], da = Math.max(0, Math.min(Math.max(0, tutte.findIndex((x) => x.id === p?.next_id)), tutte.length - 4));
  return html`<${Riquadro} icona="flag" titolo="Piano di corsa" area="training" azione=${tutte.length > 4 && ["Vedi tutto", "Tutto il piano di corsa", tutto]}>${p === undefined ? null : tutte.length ? html`<${CorseDelPiano} tutte=${tutte.slice(da, da + 4)} prossima=${p.next_id} />` : html`<${Niente}>Nessun piano di corsa. In Cardio puoi generare una programmazione o scriverla tu.<//>`}<//>`;
}

// ── Andamento: una misura alla volta, per uno sport alla volta.
const MenuPeriodo = () => html`<${Menu} aria-label=${s("Periodo")} valore=${periodo.v} cambia=${(v) => periodo.cambia(v)} voci=${PERIODI} />`;
/** Un'attività senza distanza resta fuori da distanza e passo, e la linea lì si interrompe. */
function serie(lista, sport, misura) {
  const mi = miglia(), corta = sportDi(sport).distanza === "corta", km = mi ? MIGLIO : 1000, per = sport === "swim" ? 100 : sport === "row" ? 500 : km, veloce = sport === "cycle" || sport === "elliptical";
  const p = punti(lista.map((a) => { const m = a.distance_m ?? 0, t = a.duration_s ?? 0; return { at: a.started_at, v: misura === "time" ? (t > 0 ? t / 60 : null) : m <= 0 || (t <= 0 && misura === "pace") ? null : misura === "distance" ? (corta ? m : m / km) : veloce ? ((m / t) * 3600) / km : ((t / m) * per) / 60 }; }), { data: (r) => r.at, valore: "v" });
  if (misura === "time") return { p, nome: "Durata", unita: "min", cifre: 0, testo: (v) => durata(Math.round(v * 60)) };
  if (misura === "distance") return { p, nome: "Distanza", unita: corta ? "m" : mi ? "mi" : "km", cifre: corta ? 0 : 1 };
  if (veloce) return { p, nome: "Velocità", unita: mi ? "mph" : "km/h", cifre: 1 };
  const coda = sport === "swim" ? "/100 m" : sport === "row" ? "/500 m" : mi ? "/mi" : "/km"; return { p, nome: "Passo", unita: coda, cifre: 1, testo: (v) => { const x = Math.round(v * 60); return `${Math.floor(x / 60)}:${String(x % 60).padStart(2, "0")} ${coda}`; } };
}
function Andamento({ tutte, pronta, c }) {
  const [sport, setSport] = useState(""), [misura, setMisura] = useState("distance"), scelte = scelteDi(tutte), ora = scelte.some((x) => x[0] === sport) ? sport : scelte[0]?.[0] ?? "", lista = tutte.filter((a) => chiaveSport(a) === ora).reverse();
  const id = lista[0]?.sport ?? "other", conDistanza = !!sportDi(id).distanza, m = conDistanza ? misura : "time", g = serie(lista, id, m), stretto = c.dentro <= 620, d = useRef();
  useCambio(d, `${ora}-${m}-${periodo.v}`);
  const nomi = scelte.length > 1 ? html`<${Menu} aria-label=${s("Sport")} valore=${ora} cambia=${setSport} voci=${scelte} />` : scelte[0] && html`<b>${scelte[0][1]}</b>`, misure = conDistanza ? html`<${Segmenti} nome="Misura" scelta=${misura} cambia=${setMisura} voci=${[["distance", "Distanza"], ["time", "Tempo"], ["pace", id === "cycle" || id === "elliptical" ? "Velocità" : "Passo"]]} />` : scelte.length > 0 && html`<small>${s("Durata di ogni volta")}</small>`;
  return html`<${Riquadro} icona="week" titolo="Andamento" area="training">${pronta && html`<div class="andamento-corpo">${stretto ? html`<div class="comandi-andamento stretti"><div>${nomi}<span class="spazio" /><${MenuPeriodo} /></div>${misure}</div>` : html`<div class="comandi-andamento">${nomi}${misure}<span class="spazio" /><${MenuPeriodo} /></div>`}
    <div ref=${d} class="disegno-andamento">${!lista.length ? html`<${Niente}>Compare dalla seconda attività registrata.<//>` : g.p.length > 1 ? html`<${Grafico} key=${`${ora}-${m}-${periodo.v}`} punti=${g.p} nome=${s(g.nome)} unita=${g.unita} cifre=${g.cifre} testo=${g.testo} />` : html`<${Niente}>${m !== "time" && !g.p.length ? "Le attività registrate non hanno la distanza." : "Compare dalla seconda attività registrata."}<//>`}</div></div>`}<//>`;
}
/** L'andamento del cardio fuori dalla sua pagina: si legge da sé le attività, con lo stesso periodo. */
export function AndamentoSolo({ c }) { const l = get("cardio.list", daPeriodo(periodo.v)); return html`<${Andamento} tutte=${mie("cardio", l)} pronta=${l !== undefined} c=${c} />`; }

// ── Attività
const Riga = ({ a, apri }) => { const g = quando(a.started_at), p = andatura(a.sport, a.duration_s, a.distance_m); return html`<li><button type="button" class="attivita-riga" aria-label=${`${titoloAttivita(a)}, ${g}, ${rigaAttivita(a)}`} onClick=${() => apri(a.id)}><span><b title=${titoloAttivita(a)}>${titoloAttivita(a)}</b><small>${[maiuscola(g), p].filter(Boolean).join(" · ")}</small></span><small>${rigaAttivita(a, false)}</small></button></li>`; };
function Attivita({ lista, pronta, scelte, filtro, filtra, c, apri, tutto }) {
  const entra = Math.max(1, Math.floor((c.interno - 42) / 46));
  return html`<${Riquadro} icona="list" titolo="Attività" area="training" azione=${lista.length > entra && ["Vedi tutto", "Tutte le attività", tutto]}>${pronta && html`<div class="filtri-attivita">${scelte.length > 1 && html`<${Menu} aria-label=${s("Sport")} valore=${filtro} cambia=${filtra} voci=${[["", "Tutti gli sport"], ...scelte]} />`}<${MenuPeriodo} /></div>
    ${!lista.length && html`<${Niente}>${periodo.v > 0 ? "Niente in questo periodo." : "Ancora niente. Comincia da «Registra»."}<//>`}<ul class="attivita-elenco">${lista.slice(0, entra).map((a) => html`<${Riga} key=${a.id} a=${a} apri=${apri} />`)}</ul>`}<//>`;
}
const Tutte = ({ lista, chiudi, apri }) => html`<div class="tutte-attivita"><header><h2 class="grande">${s("Tutte le attività")}</h2><${Tasto} onClick=${chiudi}>Chiudi<//></header><ul class="attivita-elenco scorri">${lista.map((a) => html`<${Riga} key=${a.id} a=${a} apri=${apri} />`)}</ul></div>`;

/** Un'attività: numeri, percorso e parziali quando ci sono, «Correggi». Del percorso si vede la forma; con la mappa accesa, la mappa. */
export function Dettaglio({ id, indietro, correggi, chiudi }) {
  const a = get("cardio.get", { id }), r = a && (a.has_route || a.sport === "run") ? get("training.run.summary", { id }) : null;
  if (!a) return html`<div class="dettaglio-attivita" />`;
  const [chiave, etichetta] = sportDi(a.sport).suo, parziali = (r?.splits_s ?? []).filter((x) => x != null), tratti = trattiDi(r?.segments), passo = andatura(a.sport, a.duration_s, a.distance_m), voce = (t, v) => html`<div><small>${s(t)}</small><b>${v}</b></div>`;
  return html`<div class="dettaglio-attivita"><header><${Tasto} tipo="collega" onClick=${indietro}>Tutte le attività<//><span class="spazio" /><${Tasto} onClick=${correggi}>Correggi<//><${Tasto} onClick=${chiudi}>Chiudi<//></header>
    <div class="dettaglio-corpo"><div class="dettaglio-testo"><div class="tre"><h2 class="grande">${titoloAttivita(a)}</h2><small>${dataLunga(a.started_at).toLowerCase()}</small></div>
      <div class="numeri-attivita">${voce("Durata", durata(a.duration_s))}${a.distance_m > 0 && voce("Distanza", lontano(a.distance_m, a.sport))}${passo && voce("Andatura", passo)}${a[chiave] > 0 && voce(etichetta, n(a[chiave], 1))}${a.avg_bpm > 0 && voce("Battito medio", n(a.avg_bpm, 0))}</div>
      ${a.note && html`<p class="testo">${a.note}</p>`}
      ${parziali.length > 0 && html`<div class="parziali"><small class="forte">${s("Parziali per chilometro")}</small><div>${parziali.map((x, i) => html`<small key=${i}>km ${i + 1}  ${orologio(Math.trunc(x))}</small>`)}</div></div>`}</div>
      ${tratti.length > 0 && html`<div class="percorso-lato"><${PercorsoVisto} key=${id} tratti=${tratti} /><${LevaMappa} /></div>`}</div></div>`;
}
/** I tratti di una corsa: un punto nullo separa un tratto dall'altro (la pausa). */
export const trattiDi = (seg) => (seg ?? []).map((t) => t.filter(Boolean).map((p) => (Array.isArray(p) ? p : [p.lat, p.lon])).filter((p) => p[0] != null && p[1] != null)).filter((t) => t.length > 1);
const mappaAccesa = () => !!get("training.run.map.get")?.enabled;
/** L'interruttore, con la domanda prima di accendere. Sta anche nella guida. */
export function LevaMappa() {
  const [chiede, setChiede] = useState(false), si = mappaAccesa(), metti = (v) => scrivi("training.run.map.set", { enabled: v });
  return html`<div class="leva-mappa"><label><span><b>${s("Mappa Apple")}</b><small>${s(si ? "Apple riceve la zona di mappa che guardi." : "Spenta: del percorso si vede solo la forma.")}</small></span><input type="checkbox" role="switch" checked=${si} aria-label=${s("Mappa Apple")} onChange=${(e) => { const v = e.currentTarget.checked; e.currentTarget.checked = si; if (v) setChiede(true); else metti(false); }} /></label>
    ${chiede && html`<${Chiede} titolo="Accendere la mappa?" testo="Per mostrare la mappa, Apple riceve la zona che guardi, cioè dove hai corso. Il percorso resta salvato qui; va agli altri tuoi dispositivi solo se accendi «Pasti e allenamenti sugli altri tuoi dispositivi»." fatto="Accendi" pericolo=${false} fai=${() => { setChiede(false); metti(true); }} chiudi=${() => setChiede(false)} />`}</div>`;
}
function PercorsoVisto({ tratti }) {
  const si = mappaAccesa(), [guasta, setGuasta] = useState(false), d = useRef(), m = useRef(), scuro = document.documentElement.dataset.tema === "scuro", forma = JSON.stringify(tratti);   // a ogni disegno l'elenco è nuovo: conta ciò che contiene
  useEffect(() => { if (!si) return setGuasta(false); if (guasta) return; let via = false;
    apriMappa(d.current, tratti, { scuro, colore: getComputedStyle(d.current).getPropertyValue("--tono").trim(), guasta: () => !via && setGuasta(true) }).then((x) => { if (via) x?.via(); else m.current = x; });
    return () => { via = true; m.current?.via(); m.current = null; }; }, [si, guasta, scuro, forma]);
  if (!si || guasta) return html`<${Percorso} tratti=${tratti} />${guasta && html`<p class="mappa-guasta" role="status"><small>${s("La mappa non si carica: resta la forma del percorso.")}</small><${Tasto} tipo="collega" onClick=${() => setGuasta(false)}>Riprova<//></p>`}`;
  const tasto = (nome, segno, fai) => html`<button type="button" aria-label=${s(nome)} title=${s(nome)} onClick=${() => m.current?.[fai]()}>${segno}</button>`;
  return html`<div class="percorso con-mappa" role="group" aria-label=${s("Percorso sulla mappa")}><div class="mappa" ref=${d} /><div class="mappa-tasti">${tasto("Avvicina", "+", "piu")}${tasto("Allontana", "−", "meno")}${tasto("Tutto il percorso", html`<${Icona} nome="run" lato=${15} />`, "tutta")}</div></div>
    <p class="mappa-fonte"><${Rimando} url="https://openfreemap.org">${html`OpenFreeMap`}<//> <${Rimando} url="https://www.openmaptiles.org/">${html`© OpenMapTiles`}<//> Data from <${Rimando} url="https://www.openstreetmap.org/copyright">${html`OpenStreetMap`}<//></p>`;
}
export function Percorso({ tratti }) {
  const [d, w] = useLarga(), h = 240, tutti = tratti.flat(), la = tutti.map((p) => p[0]), lo = tutti.map((p) => p[1]), k = Math.cos((la[0] * Math.PI) / 180), minA = Math.min(...la), maxA = Math.max(...la), minO = Math.min(...lo), maxO = Math.max(...lo), dx = (maxO - minO) * k, dy = maxA - minA, q = Math.min((w - 24) / Math.max(dx, 0.0005), (h - 24) / Math.max(dy, 0.0005));
  const punto = ([a, o]) => `${(w / 2 + ((o - (minO + maxO) / 2) * k) * q).toFixed(1)},${(h / 2 - (a - (minA + maxA) / 2) * q).toFixed(1)}`;
  return html`<div class="percorso" ref=${d} role="img" aria-label=${s("Forma del percorso")}>${w > 0 && html`<svg width=${w} height=${h}>${tratti.map((t, i) => html`<polyline key=${i} points=${t.map(punto).join(" ")} />`)}</svg>`}</div>`;
}
