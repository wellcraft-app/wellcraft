// I riquadri di Nutrizione (mac/App/MacNutritionTiles.swift, MacFastTile.swift): il giorno, l'acqua, il digiuno, il peso e i sette giorni.
// Nessun colore di giudizio: oltre l'obiettivo una barra resta solo piena. Servono anche a Oggi, con le stesse misure.
import { html, useEffect, useLayoutEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, scrivi } from "../nucleo.js";
import { nav, useRichiesta } from "../nav.js";
import { s, f } from "../lingua.js";
import { oggi, adesso, sposta, distanza, dataMedia, dataCorta, formatta, n, scritto, numero } from "../formati.js";
import { Riquadro, Tasto, Glifo, Anello, Macro, Apribile, useBozza } from "../componenti.js";
import { riquadro } from "../griglia.js";
import { disposizioni } from "../bacheca.js";
import { Detto } from "../grafico.js";
import { useDisegno, useCambio, ritardo } from "../movimento.js";
import { kc, MACRO, mostra, righeSette, litri, breve, conGiorno, num } from "./nutrizione-comune.js";
import { TotaleGiorno } from "./totali.js";

const invio = (fn) => (e) => { if (e.key === "Enter") { e.preventDefault(); fn(); } };

/** I riquadri della pagina. I sette giorni ci sono solo se la persona vuole vedere calorie o barre; il digiuno si vede da solo a chi l'ha acceso. */
export function riquadriNut(ob) {
  const digiuno = get("nutrition.fast.get", { time: "12:00" })?.enabled === true;
  return [riquadro("oggi", ["tall", "large"]), riquadro("pasti", ["tall", "large"]), riquadro("acqua", ["small", "wide"]), riquadro("digiuno", ["small", "wide"], { after: "acqua", ...(digiuno ? {} : { extra: true }) }),
    riquadro("peso", ["small", "wide"]), ...(righeSette(ob).length ? [riquadro("sette", ["full"])] : []), riquadro("costanza", ["full", "tall"])];
}

// ── Il giorno: calorie, macro e altri valori. Più largo, gli altri valori si vedono subito.
/** Quanto vale un giorno: i pasti, oppure il totale importato quando pasti non ce ne sono. Mai la somma. */
export const totaliDi = (g) => (g?.imported?.counts ? g.imported : g?.totals) ?? {};
export function RiquadroGiorno({ giorno: g, titolo, eOggi, c, obiettivi }) {
  const [altri, setAltri] = useState(false), ob = g?.goal, valori = g?.nutrients ?? [], t = totaliDi(g), kcal = mostra(ob, "kcal"), macro = mostra(ob, "macros");
  const largo = c.dentro > 560, posto = largo || !kcal || !macro, cambiati = altri && !posto, piccolo = c.dentro < 310, vai = ob ? "Obiettivi" : "Imposta un obiettivo", mira = ob?.kcal ?? 0, lato = piccolo ? 104 : largo ? 150 : 124;
  const cambio = useRef(); useCambio(cambio, !!cambiati);
  const riga = (nome, v) => html`<div class="valore"><span>${s(nome)}</span><b>${v}</b></div>`;
  const elenco = html`<div class="valori">${valori.map((x) => riga(x.label, x.grams === null || x.grams === undefined ? "—" : `${n(x.grams, x.key === "salt" ? 2 : 1)} g`))}</div>`;
  const uno = ([nome, k]) => { const v = t[k], rif = ob?.[k] > 0 ? ob[k] : null; return v !== null && v !== undefined && rif && mostra(ob, "bars") ? html`<${Macro} key=${k} nome=${nome} valore=${v} traguardo=${rif} />` : riga(nome, `${v === null || v === undefined ? "—" : num(v)}${rif ? ` / ${num(rif)}` : ""} g`); };
  const scritta = html`<b class="grande">${kc(t.kcal)}</b><small>${mira > 0 ? f("di %@ kcal", kc(mira)) : eOggi ? s("kcal oggi") : "kcal"}</small>`;
  const prev = g?.planned_kcal ?? 0, nota = kcal && prev > 0 && !cambiati ? f("%@ kcal pianificate, escluse dal totale", kc(prev)) : null, comando = !posto && valori.length > 0;
  return html`<${Riquadro} icona="food" titolo=${titolo} area="nutrition" azione=${[vai, vai, obiettivi]}>${g === null ? html`<b class="grande" aria-hidden="true">—</b>` : g && html`<div class="nut-giorno">
    ${cambiati ? html`<div key="valori" class="cambia" ref=${cambio}>${elenco}</div>` : html`<div key="calorie" ref=${cambio} class=${`cambia calorie-nut${largo ? " larga" : piccolo || !kcal ? " in-pila" : ""}${piccolo ? " piccola" : ""}`}>
      ${kcal && (mira > 0 ? html`<${Anello} valore=${t.kcal ?? 0} traguardo=${mira} lato=${lato}>${scritta}<//>` : html`<div class="anello" style=${{ width: lato + "px", height: lato + "px", margin: "6px" }}><div>${scritta}</div></div>`)}
      ${macro && html`<div class="macri">${MACRO.map(uno)}</div>`}${posto && elenco}</div>`}</div>
    ${g.imported && html`<${TotaleGiorno} importato=${g.imported} />`}
    ${(nota || comando) && html`<hr /><div class="piede-giorno">${nota && html`<small>${nota}</small>`}${comando && html`<${Tasto} tipo="collega" onClick=${() => setAltri(!altri)}>${altri ? "Nascondi gli altri valori" : "Altri valori"}<//>`}</div>`}`}<//>`;
}

// ── Acqua
/** Il bicchiere che si riempie: l'acqua sale, oscilla appena e si ferma (NutritionGlass). */
export function Bicchiere({ livello, larga = 50, alta = 80, linea = 3 }) {
  const dentro = larga * 0.11, forma = `M0 0 L${dentro} ${alta} L${larga - dentro} ${alta} L${larga} 0Z`, y = livello > 0 ? alta - alta * 0.9 * Math.min(1, livello) : alta * 1.04, o = alta * 0.035, [id] = useState(() => "bicchiere-" + Math.random().toString(36).slice(2, 8));
  return html`<svg class="bicchiere area-training" width=${larga} height=${alta} viewBox=${`0 0 ${larga} ${alta}`} aria-hidden="true"><clipPath id=${id}><path d=${forma} /></clipPath>
    <g clip-path=${`url(#${id})`}><path class="acqua" style=${{ transform: `translateY(${y}px)` }} d=${`M0 0C${larga * 0.35} ${-o} ${larga * 0.65} ${o} ${larga} 0V${alta * 1.4}H0Z`} /></g><path class="vetro" d=${forma} stroke-width=${linea} /></svg>`;
}
export function RiquadroAcqua({ giorno, c, apri = false }) {
  const [imposta, setImposta] = useState(apri), a = get("nutrition.water.day", { date: giorno }), ml = a?.ml ?? 0, mira = a?.goal_ml > 0 ? a.goal_ml : null, largo = c.dentro > 520;
  const metti = (q) => scrivi("nutrition.water.add", { date: giorno, ml: q });
  return html`<${Apribile} aperto=${imposta} titolo="Acqua" dentro minimo=${230} chiudi=${() => setImposta(false)} pannello=${() => html`<${ModuloAcqua} chiudi=${() => setImposta(false)} />`}>
    <${Riquadro} icona="drop" titolo="Acqua" area="nutrition" azione=${["Traguardo", "Traguardo dell’acqua", () => setImposta(true)]}>${a !== undefined && html`<div class=${"due-parti" + (largo ? " larghe" : "")}><div class="acqua-ora">
      <${Bicchiere} livello=${mira ? ml / mira : ml > 0 ? 0.5 : 0} />
      <div><b class="grande">${ml === 1000 ? s("1 litro") : f("%@ litri", litri(ml, 1))}</b>${mira && html`<small>${mira === 1000 ? s("di 1 litro") : f("di %@ litri", litri(mira, 0))}</small>`}<span class="spazio" />
        <p class="comandi-acqua"><${Tasto} tipo="collega" etichetta="Aggiungi 250 ml d’acqua" onClick=${() => metti(250)}>+ 250 ml<//>${ml > 0 && html`<${Tasto} tipo="collega" etichetta="Togli 250 ml" onClick=${() => metti(-250)}>− 250 ml<//>`}</p></div></div>
      ${largo && html`<${GiorniAcqua} giorno=${giorno} mira=${mira} />`}</div>`}<//><//>`;
}
function GiorniAcqua({ giorno, mira }) {
  const lista = Array.from({ length: 7 }, (_, i) => sposta(giorno, i - 6)).map((d) => ({ d, ml: get("nutrition.water.day", { date: d })?.ml ?? 0 })), cima = Math.max(mira ?? 0, ...lista.map((x) => x.ml), 1);
  return html`<div class="giorni-acqua area-training">${lista.map((x) => html`<div key=${x.d} class=${x.d === giorno ? "su" : ""} role="img" aria-label=${`${conGiorno(x.d)}: ${f("%@ litri", litri(x.ml, 1))}`}><small class=${x.ml > 0 ? "c-e" : ""}>${x.ml > 0 ? litri(x.ml, 1) : "—"}</small><i><b style=${{ height: (Math.max(0, x.ml) / cima) * 100 + "%" }} /></i><em>${x.d === oggi() ? s("oggi") : breve(x.d)}</em></div>`)}</div>`;
}
/** Il traguardo dell'acqua: lo scrive la persona, nessuno lo propone. Vuoto, si toglie. */
function ModuloAcqua({ chiudi }) {
  const a = get("nutrition.water.day", { date: oggi() }), mira = a?.goal_ml > 0 ? a.goal_ml : null, [testo, setTesto] = useState(null), [sbagliato, setSbagliato] = useState(false), v = testo ?? scritto(mira, 0);
  useBozza(v, a !== undefined);
  const salva = async () => { const q = v.trim() === "" ? 0 : numero(v, mira, 0); if (q === null || q < 0 || q > 10000) return setSbagliato(true); if (await scrivi("nutrition.water.set_goal", { ml: q })) chiudi(); };
  return html`<div class="modulo-nut"><h2>${s("Traguardo dell’acqua")}</h2><label class="con-unita"><input type="text" inputmode="numeric" class="destra" style=${{ width: "120px" }} placeholder=${s("Traguardo in millilitri")} aria-label=${s("Traguardo in millilitri")} value=${v} autofocus onInput=${(e) => setTesto(e.currentTarget.value)} onKeyDown=${invio(salva)} />${s("ml al giorno")}</label>
    <small class="scuro" role=${sbagliato ? "alert" : null}>${s(sbagliato ? "Scrivi un numero fra 0 e 10.000." : "Vuoto, nessun traguardo.")}</small><p class="destra-riga"><${Tasto} onClick=${chiudi}>Annulla<//><${Tasto} tipo="primario" onClick=${salva}>Salva<//></p></div>`;
}

// ── Digiuno: solo orari e tempo che manca. Da spento gli orari restano nel nucleo, e il riquadro resta dov'è.
const leggiDigiuno = () => get("nutrition.fast.get", { time: adesso() });
function sistemaDigiuno(fai) {
  const ws = riquadriNut(get("nutrition.week", { date: oggi() })?.goal), era = JSON.stringify(disposizioni.di("nutrition", ws)), poi = fai(JSON.parse(era));
  if (JSON.stringify(poi) !== era) disposizioni.cambia("nutrition", ws, () => poi);
}
async function accendi(da, a) {
  if (!(await scrivi("nutrition.fast.set", { from: da, to: a }))) return false;
  sistemaDigiuno((l) => ({ ...l, hidden: l.hidden.filter((x) => x !== "digiuno") })); return true;   // chi lo accende da «Nascosti» lo vuole vedere
}
async function spegni() {
  if (await scrivi("nutrition.fast.set", { off: true })) sistemaDigiuno((l) => (l.hidden.includes("digiuno") ? l : { ...l, added: [...new Set([...(l.added ?? []), "digiuno"])] }));
}
const tempoLungo = (m) => (m >= 60 ? `${Math.floor(m / 60)} h ${m % 60} min` : `${m} min`);
export function RiquadroDigiuno({ c, apri = false }) {
  const [orari, setOrari] = useState(apri), [, batti] = useState(0), d = leggiDigiuno(), si = d?.enabled === true, da = d?.from ?? "", a = d?.to ?? "", largo = c.dentro > 520;
  // Il conto scorre da solo, allo scoccare di ogni minuto.
  useEffect(() => { let t; const giro = () => { t = setTimeout(() => { batti((x) => x + 1); giro(); }, 60000 - (Date.now() % 60000) + 50); }; giro(); return () => clearTimeout(t); }, []);
  const storico = largo ? get("nutrition.fast.history", { date: oggi(), days: Math.min(7, Math.max(1, c.righe(20))) })?.days ?? [] : [];
  return html`<${Apribile} aperto=${orari} titolo="Digiuno" dentro minimo=${230} chiudi=${() => setOrari(false)} pannello=${() => html`<${ModuloDigiuno} chiudi=${() => setOrari(false)} />`}>
    <${Riquadro} icona="timer" titolo="Digiuno" area="nutrition" azione=${["Orari", "Orari del digiuno", () => setOrari(true)]}>${d && html`<div class=${"due-parti" + (largo ? " larghe" : "")}><div class="digiuno-ora">
      <b class="grande">${!si ? s("Spento") : d.eating ? f("Si mangia fino alle %@", a) : f("Digiuno fino alle %@", da)}</b>${si && html`<small>${f("Mancano %@", tempoLungo(d.minutes_left ?? 0))}</small>`}<small>${da ? f("Si mangia dalle %@ alle %@", da, a) : s("Scegli da che ora a che ora mangi.")}</small><span class="spazio" />
      <p><${Tasto} tipo="collega" etichetta=${si ? "Spegni il digiuno" : "Accendi il digiuno"} onClick=${() => (si ? spegni() : da ? accendi(da, a) : setOrari(true))}>${si ? "Spegni" : "Accendi"}<//></p></div>
      ${largo && html`<ul class="orari">${storico.map((x) => html`<li key=${x.date} aria-label=${`${conGiorno(x.date)}: ${x.times?.length ? f("Pasti alle %@", x.times.join(", ")) : s("Nessun orario")}`}><small>${x.date === oggi() ? s("oggi") : formatta(x.date, { weekday: "short", day: "numeric" })}</small><span>${x.times?.length ? x.times.join(" · ") : "—"}</span></li>`)}</ul>`}</div>`}<//><//>`;
}
/** «9:30» si scrive anche senza lo zero. */
const orario = (x) => { const p = x.trim().replaceAll(".", ":").split(":").filter(Boolean).map(Number); return p.length === 2 && p.every(Number.isInteger) && p[0] >= 0 && p[0] < 24 && p[1] >= 0 && p[1] < 60 ? p.map((v) => String(v).padStart(2, "0")).join(":") : null; };
function ModuloDigiuno({ chiudi }) {
  const d = leggiDigiuno(), [scelti, setScelti] = useState({}), [nota, setNota] = useState(""), da = scelti.da ?? (d?.from || "12:00"), a = scelti.a ?? (d?.to || "20:00");
  useBozza([da, a], !!d);
  const salva = async () => { const x = orario(da), y = orario(a); if (!x || !y || x === y) return setNota("Scrivi due orari diversi, per esempio 12:00 e 20:00."); if (await accendi(x, y)) chiudi(); };
  const campo = (nome, k, v) => html`<input type="text" style=${{ width: "70px" }} aria-label=${s(nome)} value=${v} autofocus=${k === "da"} onInput=${(e) => setScelti({ ...scelti, [k]: e.currentTarget.value })} onKeyDown=${invio(salva)} />`;
  return html`<div class="modulo-nut"><h2>${s("Orari in cui mangi")}</h2><p class="con-unita">${campo("Dalle", "da", da)}<span class="sub" aria-hidden="true">${s("alle")}</span>${campo("Alle", "a", a)}</p>${nota && html`<small class="scuro" role="alert">${s(nota)}</small>`}
    <p class="destra-riga"><${Tasto} onClick=${chiudi}>Annulla<//><${Tasto} tipo="primario" onClick=${salva}>${d?.enabled ? "Salva" : "Accendi"}<//></p></div>`;
}

// ── Peso: l'ultimo misurato, il confronto con quattro settimane prima e la linea. Nessun commento.
/** Una pesata per giorno, dalla più recente, in chilogrammi. */
export function pesate() {
  const visti = new Set();
  return (get("training.body.list", { kind: "weight" }) ?? []).filter((r) => r.value !== null && r.value !== undefined && !visti.has(r.date) && visti.add(r.date)).map((r) => ({ id: r.id, date: r.date, kg: r.unit === "lb" ? r.value * 0.45359237 : r.value }));
}
const fa = (d) => distanza(d, oggi());
export function RiquadroPeso({ c, apri = false, ascolta }) {
  const [pesa, setPesa] = useState(apri), largo = c.dentro > 520, lette = get("training.body.list", { kind: "weight" }), lista = pesate(), ultimo = lista[0], fine = lista.findIndex((x) => fa(x.date) > (largo ? 91 : 35)), punti = (fine < 0 ? lista : lista.slice(0, fine)).toReversed?.() ?? [...(fine < 0 ? lista : lista.slice(0, fine))].reverse();
  // Un attimo dopo: il riquadro deve già stare al suo posto perché il modulo si apra lì.
  useRichiesta({ weight: () => setTimeout(() => setPesa(true), 120) }, !!ascolta);
  const di = lista.find((x) => fa(x.date) >= 28), allora = di && fa(di.date) <= 35 && di.id !== ultimo.id ? f("%@ kg quattro settimane fa", n(di.kg, 1)) : null, quando = ultimo && f("Ultima misura: %@", dataMedia(ultimo.date)), note = largo ? [allora, quando].filter(Boolean) : [allora ?? quando];
  const ancora = ultimo?.date === oggi(), linea = punti.length > 1;
  return html`<${Apribile} aperto=${pesa} titolo="Peso" dentro minimo=${230} chiudi=${() => setPesa(false)} pannello=${() => html`<${ModuloPeso} ultimo=${ultimo} punti=${linea && largo ? punti : null} largo=${largo} chiudi=${() => setPesa(false)} />`}>
    <${Riquadro} icona="scale" titolo="Peso" area="nutrition" azione=${[ancora ? "Correggi" : "Registra", ancora ? "Correggi il peso di oggi" : "Registra il peso", () => setPesa(true)]}>${ultimo ? html`<div class=${"nut-peso" + (largo ? " largo" : "")}><div style=${linea ? { width: (largo ? 210 : 116) + "px" } : null}><b class="grande">${n(ultimo.kg, 1)} kg</b>${note.map((x) => html`<small key=${x}>${x}</small>`)}</div>
      ${linea && html`<div class="linea-peso"><${LineaPeso} punti=${punti} />${largo && html`<p aria-hidden="true"><span>${dataCorta(punti[0].date)}</span><span>${dataCorta(ultimo.date)}</span></p>`}</div>`}</div>` : lette !== undefined && html`<p class="sub">${s("Nessun peso registrato.")}</p>`}<//><//>`;
}
/** La linea: almeno due chili di scala, perché mezzo chilo di differenza non sembri un precipizio. */
function LineaPeso({ punti }) {
  const d = useRef(), [p, disegna] = useDisegno(d), [[w, h], setMisura] = useState([0, 0]), [letto, setLetto] = useState(null);
  useLayoutEffect(() => { const e = d.current, m = () => setMisura((x) => (x[0] === e.clientWidth && x[1] === e.clientHeight ? x : [e.clientWidth, e.clientHeight])); m(); const o = new ResizeObserver(m); o.observe(e); return () => o.disconnect(); }, []);
  const valori = punti.map((x) => x.kg), basso = Math.min(...valori), alto = Math.max(...valori), scala = Math.max(alto - basso, 2), base = (basso + alto - scala) / 2, primo = fa(punti[0].date), lungo = Math.max(1, primo - fa(punti.at(-1).date));
  const at = punti.map((x) => ({ x: 6 + (w - 12) * ((primo - fa(x.date)) / lungo), y: 6 + (h - 12) * (1 - (x.kg - base) / scala), testo: `${dataCorta(x.date)} · ${n(x.kg, 1)} kg` })), fine = at.at(-1), su = letto !== null ? at[letto] : null;
  const vicino = (e) => { const x = e.clientX - d.current.getBoundingClientRect().left; let i = 0; at.forEach((q, j) => { if (Math.abs(q.x - x) < Math.abs(at[i].x - x)) i = j; }); setLetto(i); };
  return html`<div class=${"tela-peso" + disegna + (p ? " accesa" : "")} ref=${d} role="img" aria-label=${`${s("Andamento del peso")}: ${f("Da %@ a %@ kg", n(valori[0], 1), n(valori.at(-1), 1))}`} onPointerMove=${vicino} onPointerLeave=${() => setLetto(null)}>${w > 0 && html`<svg width=${w} height=${h}><polyline points=${at.map((q) => `${q.x.toFixed(2)},${q.y.toFixed(2)}`).join(" ")} pathLength="1" stroke-dasharray=${p && !disegna ? null : "1 1.2"} stroke-dashoffset=${1 - p} />
    <circle class="punto" cx=${fine.x} cy=${fine.y} r="5.5" style=${{ transitionDelay: disegna ? ritardo(0.6) : "0s" }} />${su && html`<line class="lettura" x1=${su.x} x2=${su.x} y1="0" y2=${h} /><circle class="lettura" cx=${su.x} cy=${su.y} r="6" />`}</svg>${su && html`<${Detto} x=${su.x} y=${su.y} larga=${w}>${su.testo}<//>`}`}</div>`;
}
/** Il peso di oggi: se c'è già si corregge quella misura, senza aggiungerne una seconda. Titolo e linea restano. */
function ModuloPeso({ ultimo, punti, largo, chiudi }) {
  const diOggi = ultimo?.date === oggi() ? ultimo : null, [testo, setTesto] = useState(() => scritto(diOggi?.kg, 1)), [sbagliato, setSbagliato] = useState(false);
  useBozza(testo);
  const salva = async () => { const v = numero(testo, diOggi?.kg, 1); if (v === null || v < 25 || v > 350) return setSbagliato(true); if (await scrivi("training.body.save", { date: oggi(), kind: "weight", value: v, unit: "kg", source: "manual", ...(diOggi ? { id: diOggi.id } : {}) })) chiudi(); };
  return html`<div class="modulo-nut peso-ora"><header><${Glifo} nome="scale" area="nutrition" /><h2>${s("Peso")}</h2></header>${punti && html`<div class="linea-ferma"><${LineaPeso} punti=${punti} /></div>`}
    <div class=${"riga-peso" + (largo ? " larga" : "")}><label class="con-unita"><input type="text" inputmode="decimal" class="destra" style=${{ width: "80px" }} aria-label=${s("Peso in chilogrammi")} value=${testo} autofocus onInput=${(e) => setTesto(e.currentTarget.value)} onKeyDown=${invio(salva)} />kg</label>${ultimo && html`<small>${f("Ultimo: %@ kg, %@", n(ultimo.kg, 1), dataMedia(ultimo.date))}</small>`}
      <p class="destra-riga"><${Tasto} onClick=${chiudi}>Annulla<//><${Tasto} tipo="primario" disabled=${!testo.trim()} onClick=${salva}>Salva<//></p></div>${sbagliato && html`<small class="scuro" role="alert">${s("Scrivi un peso fra 25 e 350 kg.")}</small>`}</div>`;
}

// ── Sette giorni, una colonna per giorno. Una colonna apre il suo giorno.
export function RiquadroSette({ sett, titolo, scelto, c, apri }) {
  const d = useRef(), [p, disegna] = useDisegno(d), ob = sett?.goal, giorni = sett?.days ?? [], righe = righeSette(ob), colonna = (c.dentro - 84 - 56) / 7, stretti = colonna < 38, due = (c.alto || stretti) && colonna < 100, testa = due ? 36 : 18, quante = Math.max(1, righe.length), alta = Math.min(stretti ? 24 : c.alto ? 46 : 34, Math.max(12, (c.interno - testa - (stretti ? 21 : 5) * quante) / quante)), qualcosa = giorni.some((x) => x.logged);
  const detto = (x) => (x.imported ? s("Totale importato") + ": " : "") + (x.logged ? righe.map(([nome, k]) => (x[k] === null || x[k] === undefined ? `${s(nome)} —` : k === "kcal" ? `${kc(x[k])} kcal` : `${s(nome)} ${num(x[k])} g`)).join(", ") : s("Niente di registrato"));
  const uno = (x, i) => { const su = x.date === scelto, tot = x.logged && mostra(ob, "kcal") ? kc(x.kcal) : null; return html`<button type="button" key=${x.date} class=${`giorno-sette${su ? " su" : ""}${x.logged ? "" : " vuoto-sette"}`} title=${`${conGiorno(x.date)}: ${detto(x)}`} aria-label=${`${f("Apri %@", conGiorno(x.date))}: ${detto(x)}`} aria-pressed=${su} onClick=${() => apri(x.date)}>
    <span class=${"nome-sette" + (due ? " due" : "")} style=${{ height: testa + "px" }}><b>${x.date === oggi() ? s("oggi") : breve(x.date)}</b>${tot && (due || colonna >= 100) && html`<em>${colonna >= 130 ? `${tot} kcal` : tot}</em>`}${x.imported && html`<u />`}</span>
    ${righe.map(([, k]) => { const pieno = ob?.[k] > 0 ? ob[k] : Math.max(1, ...giorni.map((g) => g[k] ?? 0)); return html`<i key=${k} style=${{ height: alta + "px" }}><b style=${{ width: (x.logged ? Math.min(1, Math.max(0, (x[k] ?? 0) / pieno)) * 100 * p : 0) + "%", transitionDelay: disegna ? ritardo(i * 0.05) : "0s" }} /></i>`; })}</button>`; };
  const piena = s(ob ? "Barra piena: l’obiettivo" : "Barra piena: il giorno più alto");
  return html`<${Riquadro} icona="week" titolo=${titolo} area="nutrition" coda=${c.dentro > 480 && qualcosa && html`<small>${piena}</small>`}><div ref=${d}>${!qualcosa ? sett && html`<p class="sub">${s("Qui compaiono i giorni in cui registri i pasti.")}</p>` : html`<div class=${"sette-nut" + (stretti ? " stretti" : "") + disegna}><div class="nomi-sette" aria-hidden="true"><span style=${{ height: testa + "px" }} />${righe.map(([nome]) => html`<small style=${{ height: alta + "px" }}>${s(nome)}</small>`)}</div>${giorni.map(uno)}</div>
    ${giorni.some((x) => x.imported) && html`<p class="nota-sette"><small>${s("Una lineetta sotto il giorno: totale importato")}</small></p>`}`}</div><//>`;
}
