// Totali importati (mac/App/MacTotals.swift): il totale di un giorno senza i suoi pasti e lo storico di allenamento senza le singole serie.
// Si mostra ciò che la fonte dichiara: nessuna serie inventata, nessun massimale stimato. Se nello stesso giorno ci sono i pasti o la seduta, valgono quelli.
import { html, useState } from "../terze/preact-htm.js";
import { get, calcola, scrivi, aggiorna, mostraErrore } from "../nucleo.js";
import { nav, titoloDi, ritorno } from "../nav.js";
import { s, f, specie } from "../lingua.js";
import { oggi, dataPiena, dataCorta, durata, n, kg, quanti, scritto, numero } from "../formati.js";
import { Scheda, Tasto, Segmenti, Apribile, Modulo, Campo, Data, MenuTasto, Gettone, useBozza } from "../componenti.js";
import { Pagina } from "../bacheca.js";
import { elimina } from "../annulla.js";
import { kc, MACRO } from "./nutrizione-comune.js";

const fonte = (x) => (!x || x === "manual" ? s("Scritto a mano") : x);
const unisci = (l, con = " · ") => l.filter(Boolean).join(con);
/** «1.850 kcal · Proteine 90 g · Grassi 60 g»: ciò che manca non si scrive. */
const cibo = (x) => unisci([`${kc(x.kcal ?? 0)} kcal`, ...MACRO.map(([t, k]) => x[k] != null && `${s(t)} ${n(x[k], 1)} g`)]);
const micro = (x) => Object.entries(x.micros ?? {}).sort(([a], [b]) => (a < b ? -1 : 1)).map(([k, v]) => `${k}: ${n(v, 2)}`).join(" · ");
/** I secondi si dicono solo se ci sono. */
const tempo = (x) => (x < 60 ? `${x} s` : x % 60 === 0 ? durata(x) : `${durata(x)} ${x % 60} s`);
const lavoro = (x) => unisci([x.sets != null && quanti(x.sets, "1 serie", "%lld serie"), x.reps != null && f("%lld rip.", x.reps), x.max_kg != null && f("carico più alto %@", kg(x.max_kg)), x.volume_kg != null && f("volume %@ kg", n(x.volume_kg, 0)), x.seconds != null && tempo(x.seconds)]);
const giorni = (q) => quanti(q, "1 giorno", "%lld giorni");
const chiave = (x) => `${x.date ?? ""}|${x.source ?? ""}|${x.name ?? ""}`;

/** Una riga con i comandi a destra; dove non ci stanno vanno sotto. */
const Riga = ({ titolo, dettaglio, prima, children }) => html`<div class=${"riga-totale" + (prima ? " prima-riga" : "")}><div><b>${titolo}</b>${dettaglio && html`<small>${dettaglio}</small>`}</div><p>${children}</p></div>`;
const Comando = ({ testo, di, fai, pericolo }) => html`<${Tasto} tipo="collega" pericolo=${pericolo} aria-label=${`${s(testo)}, ${di}`} onClick=${fai}>${testo}<//>`;
const PaginaTotali = ({ vista, children }) => html`<${Pagina} area=${vista === "nutTotals" ? "nutrition" : "training"} titolo=${titoloDi(vista)} indietro=${ritorno(vista)} larga=${900}><div class="pila-larga">${children}</div><//>`;

/** Vero se in archivio non c'è ancora un totale scritto a mano: salvare lo sostituirebbe. Si chiede al momento di salvare, perché l'elenco può non essere ancora arrivato. */
const libero = async (cmd, a) => { const r = await calcola(cmd, a); if (!r.ok) { mostraErrore(r.error); return false; } if (!r.data?.some((y) => y.source === "manual")) return true; aggiorna(); return false; };
/** Un campo facoltativo: vuoto è assente, non zero. */
const casella = (v, intero) => ({ testo: scritto(v, 3), era: v ?? null, intero });
const letto = (c) => { if (c.testo.trim() === "") return null; const v = numero(c.testo, c.era, 3); return v !== null && Number.isFinite(v) && v >= 0 && (!c.intero || Number.isInteger(v)) ? v : undefined; };
const buono = (c) => letto(c) !== undefined;
const Cifra = ({ titolo, unita, c, cambia }) => html`<${Campo} titolo=${titolo}><input type="text" inputmode="decimal" class="destra" style=${{ width: "110px" }} aria-label=${unita ? `${s(titolo)} (${unita})` : s(titolo)} aria-invalid=${buono(c) ? null : "true"} value=${c.testo} onInput=${(e) => cambia({ ...c, testo: e.currentTarget.value })} /><small class="unita-larga">${unita}</small><//>`;
const Foglietto = ({ titolo, puo, salva, chiudi, children }) => html`<div class="foglietto"><h2 class="grande">${s(titolo)}</h2><${Modulo}>${children}<//><footer class="comandi senza-margine"><span class="spazio" /><${Tasto} onClick=${chiudi}>Annulla<//><${Tasto} tipo="primario" disabled=${!puo} onClick=${salva}>Salva<//></footer></div>`;
const Nota = ({ valore, cambia }) => html`<${Campo} titolo="Nota"><textarea rows="1" class="cresce" value=${valore} onInput=${(e) => cambia(e.currentTarget.value)} /><//>`;

// ── Nutrizione
export function TotaliGiorni() {
  const [aperto, setAperto] = useState(null), [quante, setQuante] = useState(60), l = get("nutrition.totals.list") ?? [], chiudi = () => setAperto(null);
  const modulo = (voce) => html`<${ModuloGiorno} voce=${voce} chiudi=${chiudi} />`;
  return html`<${PaginaTotali} vista="nutTotals"><${Scheda} area="nutrition"><p class="sub">${s("Per i giorni di cui conosci solo il totale, senza i singoli pasti. Se in un giorno ci sono anche i pasti, valgono i pasti: il totale resta qui e non si somma.")}</p>
      <${Apribile} sotto aperto=${aperto === "nuovo" || null} titolo="Totale di un giorno" chiudi=${chiudi} pannello=${() => modulo(null)}><${Tasto} tipo="primario" onClick=${() => setAperto("nuovo")}>Aggiungi un totale<//><//><//>
    ${l.length > 0 && html`<${Scheda} titolo=${quanti(l.length, "1 totale importato", "%lld totali importati")} area="nutrition"><div>${l.slice(0, quante).map((x, i) => { const k = chiave(x), g = dataPiena(x.date), perche = x.has_meals ? s("Ci sono i pasti: valgono quelli") : x.counts ? "" : s("Vale il totale aggiunto per ultimo");
      return html`<${Apribile} key=${k} sotto aperto=${aperto === k || null} titolo="Totale di un giorno" chiudi=${chiudi} pannello=${() => modulo(x)}><${Riga} prima=${i === 0} titolo=${g} dettaglio=${unisci([cibo(x), micro(x), unisci([fonte(x.source), perche, x.note])], "\n")}><${Comando} testo="Modifica" di=${g} fai=${() => setAperto(k)} /><${Comando} testo="Elimina" di=${g} pericolo fai=${() => elimina("nutrition.totals.delete", { date: x.date, source: x.source }, `${s("Totale importato")}, ${dataCorta(x.date)}`)} /><//><//>`; })}</div>
      ${l.length > quante && html`<div><${Tasto} tipo="collega" onClick=${() => setQuante(quante + 60)}>Mostra altri giorni<//></div>`}<//>`}<//>`;
}
function ModuloGiorno({ voce, chiudi }) {
  const [altra, setData] = useState(null), data = altra ?? oggi(), [x, setX] = useState(() => ({ kcal: casella(voce?.kcal), protein: casella(voce?.protein), carbs: casella(voce?.carbs), fat: casella(voce?.fat), nota: voce?.note ?? "" }));
  // Il giorno ha già un totale scritto a mano: salvando si sostituisce, e va detto.
  const preso = !voce && data && (get("nutrition.totals.list", { from: data, to: data }) ?? []).some((y) => y.source === "manual"), metti = (k) => (v) => setX({ ...x, [k]: v });
  useBozza([altra, x.kcal.testo, x.protein.testo, x.carbs.testo, x.fat.testo, x.nota]);
  const puo = letto(x.kcal) != null && [x.protein, x.carbs, x.fat].every(buono) && !preso && (voce || (data && data <= oggi()));
  const salva = async () => { if (puo && (voce || (await libero("nutrition.totals.list", { from: data, to: data }))) && (await scrivi("nutrition.totals.save", { date: voce?.date ?? data, source: voce?.source ?? "manual", kcal: letto(x.kcal), protein: letto(x.protein), carbs: letto(x.carbs), fat: letto(x.fat), note: x.nota }))) chiudi(); };
  return html`<${Foglietto} titolo=${voce ? "Modifica il totale" : "Totale di un giorno"} puo=${puo} salva=${salva} chiudi=${chiudi}>${voce ? html`<b class="riga-modulo">${dataPiena(voce.date)}</b>` : html`<${Campo} titolo="Data"><${Data} valore=${data} cambia=${setData} max=${oggi()} /><//>`}
    <${Cifra} titolo="Calorie" unita="kcal" c=${x.kcal} cambia=${metti("kcal")} />${MACRO.map(([t, k]) => html`<${Cifra} key=${k} titolo=${t} unita="g" c=${x[k]} cambia=${metti(k)} />`)}<${Nota} valore=${x.nota} cambia=${metti("nota")} />
    <small>${s(preso ? "Questo giorno ha già un totale: modificalo dall’elenco." : "Proteine, carboidrati e grassi possono mancare: restano vuoti, non diventano zero.")}</small><//>`;
}
/** La riga del giorno in Nutrizione: c'è solo se quel giorno ha un totale importato, anche quando valgono i pasti. */
export const TotaleGiorno = ({ importato: x }) => html`<div class="totale-giorno"><small class="scuro">${s("Totale importato")}: ${cibo(x)}</small><p><small>${x.has_meals ? s("Ci sono i pasti: valgono quelli") : fonte(x.source)}</small><${Tasto} tipo="collega" etichetta="Apri i totali importati" onClick=${() => nav.mostra("nutTotals")}>Apri<//></p></div>`;

// ── Allenamento
export function TotaliEsercizi() {
  const [perNome, setPerNome] = useState(false), [aperto, setAperto] = useState(null), [quanti_, setQuanti] = useState(40), gg = get("training.totals.days") ?? [], chiudi = () => setAperto(null), modulo = (v) => html`<${ModuloEsercizio} voce=${v} chiudi=${chiudi} />`;
  return html`<${PaginaTotali} vista="trainTotals"><${Scheda} area="training"><p class="sub">${s("Lo storico di cui conosci solo i totali, senza le singole serie. Se in un giorno c’è anche una seduta di forza, vale la seduta: il totale resta qui e non si somma.")}</p>
      <${Apribile} sotto aperto=${aperto === "nuovo" || null} titolo="Totale di un esercizio" chiudi=${chiudi} pannello=${() => modulo(null)}><${Tasto} tipo="primario" onClick=${() => setAperto("nuovo")}>Aggiungi un totale<//><//><//>
    ${gg.length > 0 && html`<div><${Segmenti} nome="Come vedere i totali" scelta=${perNome} cambia=${setPerNome} voci=${[[false, "Per giorno"], [true, "Per esercizio"]]} /></div>${perNome ? html`<${NomiFonte} />` : html`<${PerGiorno} gg=${gg} quanti=${quanti_} altri=${() => setQuanti(quanti_ + 40)} aperto=${aperto} apri=${setAperto} chiudi=${chiudi} modulo=${modulo} />`}`}<//>`;
}
function PerGiorno({ gg, quanti: q, altri, aperto, apri, chiudi, modulo }) {
  const visti = gg.slice(0, q), righe = Object.groupBy(get("training.totals.list", { from: visti.at(-1)?.date ?? "" }) ?? [], (x) => `${x.date}|${x.source}`);
  return html`${visti.map((d) => html`<${Scheda} key=${chiave(d)} titolo=${dataPiena(d.date)} area="training"><${EserciziDelGiorno} giorno=${d} righe=${righe[`${d.date}|${d.source}`] ?? []} modifica=${(x) => apri(chiave(x))} sotto=${(x, riga) => html`<${Apribile} key=${chiave(x)} sotto aperto=${aperto === chiave(x) || null} titolo="Totale di un esercizio" chiudi=${chiudi} pannello=${() => modulo(x)}>${riga}<//>`} /><//>`)}
    ${gg.length > q && html`<div><${Tasto} tipo="collega" onClick=${altri}>Mostra altri giorni<//></div>`}`;
}
/** Gli esercizi di un giorno importato, come li dà la fonte. Serve anche allo Storico, senza `modifica`. */
export function EserciziDelGiorno({ giorno: d, righe, modifica, sotto = (x, riga) => riga }) {
  const perche = d.has_session ? s("C’è una seduta: vale quella") : d.counts ? "" : s("Vale il totale aggiunto per ultimo");
  return html`<div><small>${unisci([s("Totali importati"), fonte(d.source), perche])}</small>${righe.map((x, i) => { const di = !x.exercise || s(x.exercise) === x.name ? "" : s(x.exercise);
    return sotto(x, html`<${Riga} prima=${i === 0} titolo=${x.name} dettaglio=${unisci([di, lavoro(x), x.note], "\n")}>${modifica && html`<${Comando} testo="Modifica" di=${x.name} fai=${() => modifica(x)} /><${Comando} testo="Elimina" di=${x.name} pericolo fai=${() => elimina("training.totals.delete", { date: x.date, source: x.source, name: x.name }, x.name)} />`}<//>`); })}</div>`;
}
function NomiFonte() {
  const [lega, setLega] = useState(null), unisciA = (x, id) => scrivi("training.totals.link", { source: x.source, name: x.name, exercise_id: id });
  return html`<${Scheda} titolo="Nomi della fonte" area="training"><small>${s("Collega un nome al suo esercizio della libreria: i giorni importati compaiono nel suo grafico. Decidi tu, l’app non collega da sola.")}</small><div>${(get("training.totals.names") ?? []).map((x, i) => { const k = chiave(x), si = x.exercise_id != null;
    return html`<${Apribile} key=${k} sotto aperto=${lega === k || null} titolo="Collega un esercizio" chiudi=${() => setLega(null)} pannello=${() => html`<${ScegliEsercizio} chiudi=${() => setLega(null)} scegli=${async (e) => { await unisciA(x, e.id); setLega(null); }} />`}><${Riga} prima=${i === 0} titolo=${x.name} dettaglio=${unisci([si ? f("Collegato a %@", s(x.exercise)) : s("Non collegato"), giorni(x.days ?? 0), fonte(x.source)])}><${Comando} testo=${si ? "Cambia" : "Collega"} di=${x.name} fai=${() => setLega(k)} />${si && html`<${Comando} testo="Scollega" di=${x.name} fai=${() => unisciA(x, null)} />`}<//><//>`; })}</div><//>`;
}
function ModuloEsercizio({ voce, chiudi }) {
  const [altra, setData] = useState(null), data = altra ?? oggi(), [nome, setNome] = useState(voce?.name ?? ""), [esercizio, setEsercizio] = useState(null), [cerca, setCerca] = useState(false), [nota, setNota] = useState(voce?.note ?? "");
  const [x, setX] = useState(() => ({ sets: casella(voce?.sets, true), reps: casella(voce?.reps, true), max_kg: casella(voce?.max_kg), volume_kg: casella(voce?.volume_kg), min: casella(voce?.seconds == null ? null : voce.seconds / 60) }));
  const tutte = Object.values(x), pulito = nome.split(/\s+/).filter(Boolean).join(" "), preso = !voce && pulito && data && (get("training.totals.list", { from: data, to: data, name: pulito }) ?? []).some((y) => y.source === "manual");
  useBozza([altra, nome, nota, ...tutte.map((c) => c.testo)]);
  const puo = pulito && tutte.every(buono) && tutte.some((c) => c.testo.trim() !== "") && !preso && (voce || (data && data <= oggi())), cifra = (titolo, unita, k) => html`<${Cifra} titolo=${titolo} unita=${unita} c=${x[k]} cambia=${(v) => setX({ ...x, [k]: v })} />`;
  const salva = async () => { if (!puo) return; const m = letto(x.min), a = { date: voce?.date ?? data, source: voce?.source ?? "manual", name: voce?.name ?? pulito, sets: letto(x.sets), reps: letto(x.reps), max_kg: letto(x.max_kg), volume_kg: letto(x.volume_kg), seconds: m === null ? null : Math.round(m * 60), note: nota }; if (!voce && esercizio !== null) a.exercise_id = esercizio; if (!voce && !(await libero("training.totals.list", { from: data, to: data, name: pulito }))) return; if (await scrivi("training.totals.save", a)) chiudi(); };
  return html`<${Foglietto} titolo=${voce ? "Modifica il totale" : "Totale di un esercizio"} puo=${puo} salva=${salva} chiudi=${chiudi}>
    ${voce ? html`<b class="riga-modulo">${voce.name} · ${dataPiena(voce.date)}</b>` : [html`<${Campo} key="data" titolo="Data"><${Data} valore=${data} cambia=${setData} max=${oggi()} /><//>`, html`<${Campo} key="nome" titolo="Esercizio"><input type="text" value=${nome} onInput=${(e) => { setNome(e.currentTarget.value); setEsercizio(null); }} /><//>`,
      html`<${Apribile} key="scegli" sotto aperto=${cerca || null} titolo="Scegli un esercizio" chiudi=${() => setCerca(false)} pannello=${() => html`<${ScegliEsercizio} chiudi=${() => setCerca(false)} scegli=${(e) => { setNome(s(e.name)); setEsercizio(e.id); setCerca(false); }} />`}><${Tasto} tipo="collega" onClick=${() => setCerca(true)}>Scegli dalla libreria<//><//>`]}
    ${cifra("Serie", "", "sets")}${cifra("Ripetizioni", "", "reps")}${cifra("Carico più alto", "kg", "max_kg")}${cifra("Volume", "kg", "volume_kg")}${cifra("Durata", "min", "min")}<${Nota} valore=${nota} cambia=${setNota} />
    <small>${s(preso ? "Questo esercizio ha già un totale in quel giorno: modificalo dall’elenco." : "Scrivi solo ciò che sai: il resto resta vuoto.")}</small><//>`;
}
/** Un esercizio della libreria (MacExercisePicker in mac/App/MacPrograms.swift): ricerca, attrezzo, lato e la propria palestra. */
export function ScegliEsercizio({ scegli, chiudi }) {
  const [q, setQ] = useState(""), [attrezzo, setAttrezzo] = useState(""), [lato, setLato] = useState(""), [mia, setMia] = useState(false), testo = q.trim().toLowerCase();
  const tutti = get("training.exercises.list", { only_gym: mia, ...(attrezzo ? { equipment: attrezzo } : {}), ...(lato ? { unilateral: lato === "one" } : {}) }) ?? [], visti = tutti.filter((e) => !testo || [e.name, s(e.name), e.muscle].some((t) => (t ?? "").toLowerCase().includes(testo))).slice(0, 80);
  const LATI = [["", "Uno o due lati"], ["one", "Un lato alla volta"], ["two", "Due lati insieme"]], nomeA = (x) => (x === "Altro" ? "Altri accessori" : x), attrezzi = get("training.exercises.facets")?.equipment ?? [];
  return html`<div class="scegli-totali area-training"><input type="text" autofocus placeholder=${s("Cerca un esercizio o un muscolo")} aria-label=${s("Cerca un esercizio o un muscolo")} value=${q} onInput=${(e) => setQ(e.currentTarget.value)} />
    <div class="gettoni"><${MenuTasto} classe=${"gettone" + (attrezzo ? " su" : "")} testo=${attrezzo ? nomeA(attrezzo) : "Attrezzo"} voci=${[["", "Tutti gli attrezzi"], ...attrezzi.map((x) => [x, nomeA(x)])].map(([v, t]) => ({ testo: t, scelto: v === attrezzo, fai: () => setAttrezzo(v) }))} /><${MenuTasto} classe=${"gettone" + (lato ? " su" : "")} testo=${lato ? LATI.find((x) => x[0] === lato)[1] : "Lato"} voci=${LATI.map(([v, t]) => ({ testo: t, scelto: v === lato, fai: () => setLato(v) }))} /><${Gettone} su=${mia} onClick=${() => setMia(!mia)}>La mia palestra<//></div>
    <ul>${visti.map((e) => html`<li key=${e.id}><button type="button" onClick=${() => scegli(e)}><span>${s(e.name)}</span><small>${specie(e.muscle)}</small></button></li>`)}</ul><small class="centro">${tutti.length > 80 && !testo ? f("Primi 80 di %lld: scrivi per cercare.", tutti.length) : quanti(visti.length, "1 esercizio", "%lld esercizi")}</small>${chiudi && html`<p class="destra-riga"><${Tasto} onClick=${chiudi}>Annulla<//></p>`}</div>`;
}
/** «Totali importati» nello Storico: quanti giorni, e il collegamento alla pagina. Senza dati non c'è. */
export const NotaTotali = ({ giorni: gg }) => (gg?.length ? html`<p class="fila nota-totali"><small>${s("Totali importati")}: ${giorni(new Set(gg.map((x) => x.date)).size)}</small><${Tasto} tipo="collega" etichetta="Apri i totali importati" onClick=${() => nav.mostra("trainTotals")}>Apri<//></p>` : null);
