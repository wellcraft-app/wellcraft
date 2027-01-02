// Piano alimentare (mac/App/MacPlan.swift): la settimana scritta da un professionista o dalla IA collegata. Si accende, si registra fra i pasti, si cambia un alimento, si importa da un file.
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, leggi, calcola, scrivi, sistema, mostraErrore, notifica } from "../nucleo.js";
import { nav } from "../nav.js";
import { s, f, locale } from "../lingua.js";
import { oggi, sposta, dataLunga, dataAnno, quanti } from "../formati.js";
import { Tasto, Icona, Spunta, Apribile } from "../componenti.js";
import { TastoTestata, MenuTestata } from "../bacheca.js";
import { Nuvola } from "../nuvola.js";
import { vociAltro, num } from "./nutrizione-comune.js";
import { SceltaAlimenti, Lascia } from "./nutrizione-scelta.js";
import { PaginaAlta, Niente, Firma, useUltimo } from "./nutrizione-pagine.js";
import { Chiede } from "./impostazioni-parti.js";

const settimana = (n) => ({ date: sposta(oggi(), n * 7), scope: "week" });
/** Chiavi nell'ordine in cui compaiono, senza doppioni. */
const ordinate = (l) => [...new Set(l)];
/** Nomi in una frase: senza doppioni, in ordine alfabetico, come sul Mac. */
const inFila = (l) => ordinate(l).sort((a, b) => a.localeCompare(b, locale)).join(", ");
/** Le voci che escono, in una frase: quelle uguali insieme, con quante sono. */
const uscite = (l) => { const conto = new Map(); for (const x of l) { const t = `${s(x.name)} ${num(x.grams)} g (${dataLunga(x.date)}, ${s(x.meal)})`; conto.set(t, (conto.get(t) ?? 0) + 1); } return inFila([...conto].map(([t, q]) => (q > 1 ? `${t} × ${q}` : t))); };
/** Le voci previste di un pasto che, registrando il piano, escono e non tornano uguali: lo stesso conto del nucleo (plan_log_removes), doppioni compresi. */
export function escono(diario, piano) {
  const noti = piano.filter((v) => v.food_id != null); if (!noti.length) return [];
  const veri = diario.filter((x) => !x.quick), uguale = (x) => (y) => y.food_id === x.food_id && y.grams === x.grams, resta = new Map();
  return veri.filter((x) => x.status === "planned").filter((x) => {
    const k = x.food_id + "|" + x.grams; if (!resta.has(k)) resta.set(k, veri.some((y) => y.status === "eaten" && uguale(x)(y)) ? 0 : noti.filter(uguale(x)).length);
    const n = resta.get(k); resta.set(k, n - 1); return n <= 0;
  });
}

export function Piano() {
  // `ferma`: la settimana chiesta non è ancora arrivata. Si vedono le righe di prima, che non si possono toccare.
  const letto = get("nutrition.plan.get", settimana(nav.settimana)), ferma = letto === undefined, piano = useUltimo(letto), voci = (piano?.items ?? []).map((v) => ({ ...v, k: `${v.id}|${v.date}|${v.meal}` })), [segnate, setScelte] = useState(() => new Set()), [attiva, setAttiva] = useState(null), [cambia, setCambia] = useState(null), [arrivo, setArrivo] = useState(null), [detto, setDetto] = useState(null), [menu, setMenu] = useState(null), [chiede, setChiede] = useState(null), ultima = useRef(null), ancora = useRef(null), elenco = useRef();
  // Valgono solo le righe che ci sono ancora, e nello stesso pasto: il piano può cambiare altrove. `attiva` è dove sta la tastiera, per chi ascolta; `ancora` è la riga da cui parte la scelta con Maiusc.
  const scelte = new Set(voci.filter((v) => !ferma && segnate.has(v.k)).map((v) => v.k)), sta = (k, conMaiusc) => { ultima.current = k; if (!conMaiusc) ancora.current = k; setAttiva(k); }, idScelto = () => voci.find((v) => scelte.has(v.k)).id;
  // Le righe scelte sono di questa settimana: cambiandola non restano.
  const vai = (n) => { nav.settimana = n; sta(null); setScelte(new Set()); setDetto(null); setCambia(null); setMenu(null); setChiede(null); notifica(); };
  const accendi = (enabled) => scrivi("nutrition.plan.set_enabled", { enabled });
  // I pasti (giorno e pasto) delle righe scelte. Se il piano toglie voci previste che poi non rimette, prima si chiede.
  const registra = async (ids) => { if (ferma) return; const quale = nav.settimana, pasti = [...new Map(voci.filter((v) => ids.has(v.k)).map((v) => [v.date + "|" + v.meal, v])).values()]; setDetto(null); if (pasti.length) await scrive(pasti, [], quale); };
  /** Le voci che uscirebbero adesso, lette dal piano e dai pasti; null se non si leggono. */
  const usciranno = async (pasti, quale) => {
    const l = await calcola("nutrition.plan.get", settimana(quale)), tolte = []; if (!l.ok) return mostraErrore(l.error), null;
    for (const d of new Set(pasti.map((v) => v.date))) {
      const r = await calcola("nutrition.diary.day", { date: d }); if (!r.ok) return mostraErrore(r.error), null;
      for (const v of pasti.filter((x) => x.date === d)) tolte.push(...escono(r.data?.meals?.find((m) => m.meal === v.meal)?.items ?? [], (l.data?.items ?? []).filter((x) => x.date === d && x.meal === v.meal)).map((x) => ({ ...x, date: d, meal: v.meal })));
    }
    return tolte;
  };
  /** `quale`: la settimana di quei pasti, anche se intanto se ne guarda un'altra. `viste`: ciò che si è già confermato. Si riconta subito prima di scrivere: se esce altro, si chiede di nuovo. */
  const scrive = async (pasti, viste, quale) => {
    const tolte = await usciranno(pasti, quale), conto = (l) => l.map((x) => [x.date, x.meal, x.id, x.food_id, x.grams].join("|")).sort().join(); if (!tolte) return; if (tolte.length && conto(tolte) !== conto(viste)) return setChiede({ pasti, tolte, quale });
    let tutti = 0, guasto = false; const fuori = [];
    for (const v of pasti) { const r = await scrivi("nutrition.plan.log", { date: v.date, meal: v.meal }); if (!r) { guasto = true; continue; } tutti += r.logged ?? 0; fuori.push(...(r.skipped ?? [])); }
    setDetto([tutti > 0 && f("Registrati %lld alimenti fra i pasti.", tutti), fuori.length > 0 && f("Non registrati, perché non sono in catalogo: %@.", inFila(fuori.map((x) => s(x)))), !tutti && !fuori.length && !guasto && s("Quei pasti sono già registrati.")].filter(Boolean).join(" ") || null);
  };
  const scegliFile = async () => {
    const r = await sistema("scegli_file", { titolo: s("Importa il piano"), estensioni: ["json"] }); if (!r.ok) { mostraErrore(r.error); return; } if (!r.data?.length) return;
    const t = await sistema("leggi_testo", { percorso: r.data[0].percorso }); let a = null; try { a = JSON.parse(t.data); } catch { /* sotto */ }
    if (!t.ok || !a || typeof a !== "object" || Array.isArray(a)) { setDetto(s("Il file non è un JSON del piano.")); return; }
    const p = await scrivi("nutrition.plan.import", { ...a, preview: true }); if (p) setArrivo({ p, a });
  };
  /** Dall'ancora a questa riga, in un verso o nell'altro. */
  const tra = (k) => { const ids = voci.map((v) => v.k), [a, b] = [ids.indexOf(ancora.current), ids.indexOf(k)].sort((x, y) => x - y); return new Set(ids.slice(a, b + 1)); };
  const clic = (id, e) => {
    if (ferma) return;
    elenco.current.focus({ preventScroll: true });
    if (e.shiftKey && voci.some((v) => v.k === ancora.current)) { sta(id, true); return setScelte(tra(id)); }
    sta(id); setScelte((l) => { const n = new Set(l); if (e.ctrlKey || e.metaKey) { if (!n.delete(id)) n.add(id); return n; } return new Set([id]); });
  };
  const tasti = (e) => {
    if (e.target !== e.currentTarget || !voci.length || ferma) return;
    if (e.key === "Enter" && scelte.size === 1) { e.preventDefault(); setCambia(idScelto()); return; }
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "a") { e.preventDefault(); setScelte(new Set(voci.map((v) => v.k))); return; }
    const di = { ArrowDown: 1, ArrowUp: -1 }[e.key]; if (!di) return; e.preventDefault();
    const i = voci.findIndex((v) => v.k === ultima.current), v = voci[i < 0 ? 0 : Math.min(voci.length - 1, Math.max(0, i + di))]; if (e.shiftKey && !voci.some((x) => x.k === ancora.current)) ancora.current = voci[Math.max(0, i)].k;
    sta(v.k, e.shiftKey); setScelte(e.shiftKey ? tra(v.k) : new Set([v.k]));
    requestAnimationFrame(() => elenco.current?.querySelector(`[data-k="${v.id}"]`)?.scrollIntoView({ block: "nearest" }));
  };
  const freccia = (icona, testo, di) => html`<${TastoTestata} icona=${icona} lato=${21} classe="freccia" aria-label=${s(testo)} title=${s(testo)} onClick=${() => vai(nav.settimana + di)} />`;
  const coda = html`<span class="tre-giorni">${freccia("left", "Settimana precedente", -1)}</span>${nav.settimana !== 0 && html`<${TastoTestata} icona="calendar" lato=${19} onClick=${() => vai(0)}>Questa settimana<//>`}<span class="tre-giorni">${freccia("right", "Settimana successiva", 1)}</span><${TastoTestata} icona="salva" lato=${19} onClick=${scegliFile}>Importa il piano<//><${MenuTestata} testo="Altro" voci=${vociAltro()} />`;
  const giorni = ordinate(voci.map((v) => v.date)), scelta = cambia !== null ? voci.find((v) => v.id === cambia) : null;
  return html`<${PaginaAlta} vista="nutPlan" classe="una parti-piano" coda=${coda}>
    ${chiede && html`<${Chiede} titolo=${s("Registrare fra i pasti?")} testo=${f("Registrando il piano, queste voci previste escono dai pasti: %@.", uscite(chiede.tolte))} fatto="Registra e togli" fai=${() => scrive(chiede.pasti, chiede.tolte, chiede.quale)} chiudi=${() => setChiede(null)} />`}
    <div class="barra-piano"><${Spunta} titolo="Piano acceso" acceso=${piano?.enabled} disabled=${!piano?.has_plan} cambia=${accendi} /><span class="spazio" />${piano?.author && html`<small>${piano.author}${piano.updated ? f(" · aggiornato %@", dataAnno(piano.updated)) : ""}</small>`}<${Firma} da=${piano?.written_by} /></div>
    ${piano?.has_plan && !piano.enabled && html`<div class="avviso-piano"><${Icona} nome="pausa-tonda" lato=${18} /><span>${s("Il piano è spento: non compare in Oggi e non conta nei pasti. Qui lo vedi come anteprima.")}</span><${Tasto} onClick=${() => accendi(true)}>Accendi il piano<//></div>`}
    <${Apribile} sotto classe="azioni-piano" aperto=${arrivo ? { id: "arrivo" } : scelta ? { id: "cambia-" + cambia } : null} titolo=${arrivo ? "Importa il piano" : "Sostituisci l'alimento"} chiudi=${() => (arrivo ? setArrivo(null) : setCambia(null))} pannello=${() => (arrivo ? html`<${Arrivo} ...${arrivo} chiudi=${() => setArrivo(null)} />` : html`<div class="foglietto cambia-piano"><h3 class="nut-testa">${s("Sostituisci l'alimento")}</h3><${SceltaAlimenti} uno aggiungi=${async ([x]) => { if (!x || !(await scrivi("nutrition.plan.swap", { id: cambia, food_id: x.id, grams: x.grammi }))) return false; setCambia(null); return true; }} /><p class="destra-riga"><${Lascia} chiudi=${() => setCambia(null)} /></p></div>`)}>
      <div class="barra-azioni"><small role="status">${scelte.size ? quanti(scelte.size, "1 selezionata", "%lld selezionate") : s("Seleziona una o più righe per agire sui pasti.")}</small>${detto && html`<small role="status">${detto}</small>`}<span class="spazio" />
        <${Tasto} disabled=${scelte.size !== 1} onClick=${() => { setArrivo(null); setCambia(idScelto()); }}>Sostituisci…<//><${Tasto} disabled=${!scelte.size} onClick=${() => registra(scelte)}>Registra fra i pasti<//></div><//>
    <div class="pannello-elenco"><div class="elenco-alto elenco-piano" ref=${elenco} role="listbox" aria-busy=${ferma} aria-multiselectable="true" aria-label=${s("Piano alimentare")} aria-activedescendant=${voci.some((v) => v.k === attiva) ? "piano-" + attiva.split("|")[0] : null} tabindex="0" onKeyDown=${tasti}>${giorni.map((d) => { const suoi = voci.filter((v) => v.date === d); return html`<section key=${d} role="group" aria-label=${dataLunga(d)}><h3>${dataLunga(d)}</h3>${ordinate(suoi.map((v) => v.meal)).map((m) => { const righe = suoi.filter((v) => v.meal === m);
      return html`<h4 key=${"m" + m}>${s(m)} <small>${righe[0].time ?? ""}</small></h4>${righe.map((v) => { const su = scelte.has(v.k); return html`<div key=${v.id} id=${"piano-" + v.id} data-k=${v.id} role="option" aria-selected=${su} class=${"voce-piano" + (su ? " su" : "") + (v.food_id == null ? " ignota" : "")} onClick=${(e) => clic(v.k, e)} onDblClick=${() => !ferma && setCambia(v.id)} onContextMenu=${(e) => { e.preventDefault(); if (ferma) return; const ids = su ? scelte : new Set([v.k]); if (!su) { sta(v.k); setScelte(ids); } const b = e.currentTarget.getBoundingClientRect(); setMenu({ k: v.id, x: e.clientX - b.left, y: e.clientY - b.top, ids }); }}><span>${s(v.name)}</span><b>${num(v.grams)} g</b>
        ${menu?.k === v.id && html`<span class="menu qui" style=${{ left: menu.x + "px", top: menu.y + "px" }} onClick=${(e) => e.stopPropagation()} onKeyDown=${(e) => { if (e.key === "Escape") { e.stopPropagation(); setMenu(null); elenco.current.focus(); } }}><${Nuvola} classe="tendina" role="menu" chiudi=${() => setMenu(null)}>${menu.ids.size === 1 && html`<button type="button" role="menuitem" onClick=${() => { setMenu(null); setCambia(v.id); }}>${s("Sostituisci l'alimento…")}</button>`}<button type="button" role="menuitem" onClick=${() => { const ids = menu.ids; setMenu(null); registra(ids); }}>${s("Registra fra i pasti")}</button><//></span>`}</div>`; })}`; })}</section>`; })}</div>
      ${piano && !voci.length && html`<${SenzaPasti} piano=${piano} vai=${vai} />`}</div><//>`;
}
/** Settimana vuota: si propone la più vicina, avanti o indietro fino a un anno, che ha pasti nel piano. */
function SenzaPasti({ piano, vai }) {
  const [vicina, setVicina] = useState(null), da = nav.settimana;
  useEffect(() => { let vivo = true; setVicina(null); if (piano.has_plan) (async () => { for (let d = 1; vivo && d <= 52; d++) for (const n of [da + d, da - d]) if ((await leggi("nutrition.plan.get", settimana(n)))?.items?.length) { if (vivo) setVicina(n); return; } })(); return () => { vivo = false; }; }, [da, piano.has_plan]);
  return !piano.has_plan ? html`<${Niente} icona="list" titolo="Nessun piano" testo="Importa un piano alimentare da un file JSON." />`
    : html`<${Niente} icona="list" titolo="Nessun pasto in questa settimana" testo=${vicina === null ? "Cambia settimana con le frecce." : "Il piano ha pasti in un'altra settimana."}>${vicina !== null && html`<${Tasto} tipo="primario" onClick=${() => vai(vicina)}>Vai alla settimana del piano<//>`}<//>`;
}
const Arrivo = ({ p, a, chiudi }) => html`<div class="foglietto arrivo-piano"><h3 class="grande">${s("Importa il piano")}</h3><small class="scuro">${f("%lld alimenti in %lld giorni.", p.count ?? 0, p.days ?? 0)}</small>${p.previous_author && html`<small class="scuro">${f("Sostituisce il piano di %@ (%lld voci).", p.previous_author, p.replaced ?? 0)}</small>`}${p.unknown?.length > 0 && html`<small>${s("Non in catalogo: ")}${p.unknown.join(", ")}</small>`}
  <p class="destra-riga"><${Tasto} onClick=${chiudi}>Annulla<//><${Tasto} tipo="primario" onClick=${async () => { if (await scrivi("nutrition.plan.import", { ...a, preview: false })) chiudi(); }}>Importa<//></p></div>`;
