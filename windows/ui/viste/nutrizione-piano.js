// Piano alimentare (mac/App/MacPlan.swift): la settimana scritta da un professionista o dalla IA collegata. Si accende, si registra fra i pasti, si cambia un alimento, si importa da un file.
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, leggi, scrivi, sistema, mostraErrore, notifica } from "../nucleo.js";
import { nav } from "../nav.js";
import { s, f } from "../lingua.js";
import { oggi, sposta, dataLunga, dataAnno, quanti } from "../formati.js";
import { Tasto, Icona, Spunta, Apribile } from "../componenti.js";
import { TastoTestata, MenuTestata } from "../bacheca.js";
import { Nuvola } from "../nuvola.js";
import { vociAltro, num } from "./nutrizione-comune.js";
import { SceltaAlimenti, Lascia } from "./nutrizione-scelta.js";
import { PaginaAlta, Niente, Firma, useUltimo } from "./nutrizione-pagine.js";

const settimana = (n) => ({ date: sposta(oggi(), n * 7), scope: "week" });
/** Chiavi nell'ordine in cui compaiono, senza doppioni. */
const ordinate = (l) => [...new Set(l)];

export function Piano() {
  const letto = get("nutrition.plan.get", settimana(nav.settimana)), piano = useUltimo(letto), voci = piano?.items ?? [], [scelte, setScelte] = useState(() => new Set()), [cambia, setCambia] = useState(null), [arrivo, setArrivo] = useState(null), [detto, setDetto] = useState(null), [menu, setMenu] = useState(null), ultima = useRef(null), elenco = useRef();
  // Le righe scelte sono di questa settimana: cambiandola non restano.
  const vai = (n) => { nav.settimana = n; setScelte(new Set()); setDetto(null); setCambia(null); notifica(); };
  const accendi = (enabled) => scrivi("nutrition.plan.set_enabled", { enabled });
  const registra = async (ids) => { const fatti = new Set(); let tutti = 0; for (const v of voci) { const k = v.date + "|" + v.meal; if (!ids.has(v.id) || fatti.has(k)) continue; fatti.add(k); tutti += (await scrivi("nutrition.plan.log", { date: v.date, meal: v.meal }))?.logged ?? 0; } setDetto(tutti > 0 ? f("Registrati %lld alimenti fra i pasti.", tutti) : s("Quei pasti sono già registrati.")); };
  const scegliFile = async () => {
    const r = await sistema("scegli_file", { titolo: s("Importa il piano"), estensioni: ["json"] }); if (!r.ok) { mostraErrore(r.error); return; } if (!r.data?.length) return;
    const t = await sistema("leggi_testo", { percorso: r.data[0].percorso }); let a = null; try { a = JSON.parse(t.data); } catch { /* sotto */ }
    if (!t.ok || !a || typeof a !== "object" || Array.isArray(a)) { setDetto(s("Il file non è un JSON del piano.")); return; }
    const p = await scrivi("nutrition.plan.import", { ...a, preview: true }); if (p) setArrivo({ p, a });
  };
  const clic = (id, e) => {
    elenco.current.focus({ preventScroll: true });
    setScelte((l) => { const ids = voci.map((v) => v.id), n = new Set(l); if (e.shiftKey && ultima.current !== null) { const [a, b] = [ids.indexOf(ultima.current), ids.indexOf(id)].sort((x, y) => x - y); return new Set(ids.slice(Math.max(0, a), b + 1)); } ultima.current = id; if (e.ctrlKey || e.metaKey) { if (!n.delete(id)) n.add(id); return n; } return new Set([id]); });
  };
  const tasti = (e) => {
    if (e.target !== e.currentTarget || !voci.length) return;
    if (e.key === "Enter" && scelte.size === 1) { e.preventDefault(); setCambia([...scelte][0]); return; }
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "a") { e.preventDefault(); setScelte(new Set(voci.map((v) => v.id))); return; }
    const di = { ArrowDown: 1, ArrowUp: -1 }[e.key]; if (!di) return; e.preventDefault();
    const i = voci.findIndex((v) => v.id === ultima.current), v = voci[i < 0 ? 0 : Math.min(voci.length - 1, Math.max(0, i + di))]; ultima.current = v.id; setScelte((l) => (e.shiftKey ? new Set([...l, v.id]) : new Set([v.id])));
    requestAnimationFrame(() => elenco.current?.querySelector(`[data-k="${v.id}"]`)?.scrollIntoView({ block: "nearest" }));
  };
  const freccia = (icona, testo, di) => html`<${TastoTestata} icona=${icona} lato=${21} classe="freccia" aria-label=${s(testo)} title=${s(testo)} onClick=${() => vai(nav.settimana + di)} />`;
  const coda = html`<span class="tre-giorni">${freccia("left", "Settimana precedente", -1)}</span>${nav.settimana !== 0 && html`<${TastoTestata} icona="calendar" lato=${19} onClick=${() => vai(0)}>Questa settimana<//>`}<span class="tre-giorni">${freccia("right", "Settimana successiva", 1)}</span><${TastoTestata} icona="salva" lato=${19} onClick=${scegliFile}>Importa il piano<//><${MenuTestata} testo="Altro" voci=${vociAltro()} />`;
  const giorni = ordinate(voci.map((v) => v.date)), scelta = cambia !== null ? voci.find((v) => v.id === cambia) : null;
  return html`<${PaginaAlta} vista="nutPlan" classe="una parti-piano" coda=${coda}>
    <div class="barra-piano"><${Spunta} titolo="Piano acceso" acceso=${piano?.enabled} disabled=${!piano?.has_plan} cambia=${accendi} /><span class="spazio" />${piano?.author && html`<small>${piano.author}${piano.updated ? f(" · aggiornato %@", dataAnno(piano.updated)) : ""}</small>`}<${Firma} da=${piano?.written_by} /></div>
    ${piano?.has_plan && !piano.enabled && html`<div class="avviso-piano"><${Icona} nome="pausa-tonda" lato=${18} /><span>${s("Il piano è spento: non compare in Oggi e non conta nei pasti. Qui lo vedi come anteprima.")}</span><${Tasto} onClick=${() => accendi(true)}>Accendi il piano<//></div>`}
    <${Apribile} sotto classe="azioni-piano" aperto=${arrivo ? { id: "arrivo" } : scelta ? { id: "cambia-" + cambia } : null} titolo=${arrivo ? "Importa il piano" : "Sostituisci l'alimento"} chiudi=${() => (arrivo ? setArrivo(null) : setCambia(null))} pannello=${() => (arrivo ? html`<${Arrivo} ...${arrivo} chiudi=${() => setArrivo(null)} />` : html`<div class="foglietto cambia-piano"><h3 class="nut-testa">${s("Sostituisci l'alimento")}</h3><${SceltaAlimenti} uno aggiungi=${async ([x]) => { if (!x || !(await scrivi("nutrition.plan.swap", { id: cambia, food_id: x.id, grams: x.grammi }))) return false; setCambia(null); return true; }} /><p class="destra-riga"><${Lascia} chiudi=${() => setCambia(null)} /></p></div>`)}>
      <div class="barra-azioni"><small role="status">${scelte.size ? quanti(scelte.size, "1 selezionata", "%lld selezionate") : s("Seleziona una o più righe per agire sui pasti.")}</small>${detto && html`<small role="status">${detto}</small>`}<span class="spazio" />
        <${Tasto} disabled=${scelte.size !== 1} onClick=${() => { setArrivo(null); setCambia([...scelte][0]); }}>Sostituisci…<//><${Tasto} disabled=${!scelte.size} onClick=${() => registra(scelte)}>Registra fra i pasti<//></div><//>
    <div class="pannello-elenco"><div class="elenco-alto elenco-piano" ref=${elenco} role="listbox" aria-multiselectable="true" aria-label=${s("Piano alimentare")} tabindex="0" onKeyDown=${tasti}>${giorni.map((d) => { const suoi = voci.filter((v) => v.date === d); return html`<section key=${d}><h3>${dataLunga(d)}</h3>${ordinate(suoi.map((v) => v.meal)).map((m) => { const righe = suoi.filter((v) => v.meal === m);
      return html`<h4 key=${"m" + m}>${s(m)} <small>${righe[0].time ?? ""}</small></h4>${righe.map((v) => { const su = scelte.has(v.id); return html`<div key=${v.id} data-k=${v.id} role="option" aria-selected=${su} class=${"voce-piano" + (su ? " su" : "") + (v.food_id == null ? " ignota" : "")} onClick=${(e) => clic(v.id, e)} onDblClick=${() => setCambia(v.id)} onContextMenu=${(e) => { e.preventDefault(); const ids = su ? scelte : new Set([v.id]); if (!su) { ultima.current = v.id; setScelte(ids); } const b = e.currentTarget.getBoundingClientRect(); setMenu({ k: v.id, x: e.clientX - b.left, y: e.clientY - b.top, ids }); }}><span>${s(v.name)}</span><b>${num(v.grams)} g</b>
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
