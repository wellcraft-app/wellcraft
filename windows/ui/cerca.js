// Ctrl+K: cerca una vista, una scheda o un'azione (DeskPalette in mac/App/MacPalette.swift).
import { html, useEffect, useRef, useState } from "./terze/preact-htm.js";
import { nav, aree, VISTE, CASA, TITOLI, PARTI, parteAccesa, sportAcceso } from "./nav.js";
import { get, imposta, notifica } from "./nucleo.js";
import { s, f } from "./lingua.js";
import { piatto } from "./formati.js";
import { AREE, Icona } from "./componenti.js";
import { TASTI } from "./tasti.js";
import { anima, calmo, tempo } from "./movimento.js";
import { disposizioni } from "./bacheca.js";
import { SPORT } from "./viste/attivita-comune.js";
import { RIQUADRI } from "./viste/impostazioni-elenco.js";

// Sul Mac le viste stanno nell'ordine di MacView: gli Obiettivi prima della Lista della spesa, il Piano dopo.
const ORDINE = Object.keys(VISTE), PRIMA = ["nutGoals", "nutShopping", "nutPlan"];
ORDINE.splice(ORDINE.indexOf("nutSaved") + 1, 0, ...PRIMA.map((v) => ORDINE.splice(ORDINE.indexOf(v), 1)[0]));
const DURATA = SPORT.filter((x) => x.id !== "other");
function voci(cercato) {
  const o = [], a = aree(), chiudi = (fn) => () => fn(), metti = (id, titolo, gruppo, icona, fai, tasto = "") => o.push({ id, titolo: s(titolo), gruppo: s(gruppo), icona, fai: chiudi(fai), tasto });
  for (const v of ORDINE) {
    const [area, titolo] = VISTE[v];
    const p = PARTI.find((q) => q[3] === v);
    if (!a.includes(area) || (p && !parteAccesa(p[0])) || (v === "trainWorkout" && !get("training.workout.active"))) continue;
    metti("vista:" + v, v === CASA[area] ? TITOLI[area] : titolo, v === CASA[area] ? "Area" : TITOLI[area], AREE[area][1], () => nav.mostra(v));
  }
  for (const [id, titolo, icona] of RIQUADRI) metti("impostazioni:" + id, titolo, "Impostazioni", icona, () => nav.chiedi("impostazione", id));
  const az = (k, icona) => metti(k, TASTI[k].titolo, "Azione", icona, TASTI[k].fai, TASTI[k].tasto);
  az("sync", "sync");
  if (a.includes("training")) az("nuova", "plus");
  if (a.includes("nutrition")) { metti("acqua", "Acqua", "Nutrizione", "drop", () => nav.chiedi("acqua")); metti("digiuno", "Digiuno intermittente", "Nutrizione", "timer", () => nav.chiedi("digiuno")); }
  if (a.includes("health")) metti("esami", "Esami del sangue", "Salute", "flask", () => nav.chiedi("salute", { apri: "esami" }));
  az("dati", "sync"); metti("barra", nav.stretta ? "Apri la barra laterale" : "Riduci la barra laterale", "Azione", "list", TASTI.barra.fai, TASTI.barra.tasto); az("finestra", "aspect"); az("tasti", "info");
  if (cercato && a.includes("training")) {
    for (const p of PARTI) if (!parteAccesa(p[0])) metti("accendi:" + p[0], f("Accendi %@", s(p[1])), "Allenamento", "plus", async () => { await imposta("training.area." + p[0], true); nav.mostra(p[3]); });
    for (const x of DURATA) if (!sportAcceso(x.id) || !parteAccesa("cardio")) metti("accendi:" + x.id, f("Accendi %@", s(x.nome)), "Allenamento", "plus", async () => { await imposta("training.area.cardio", true); await imposta("training.sport." + x.id, true); nav.mostra("trainCardio"); });
    metti("palestra", "La mia palestra: attrezzi, bilanciere, dischi, recupero di base", "Allenamento", "bench", () => nav.chiedi("palestra"));
    metti("alleni", "Che cosa alleni?", "Allenamento", "gear", () => { nav.mostra("trainHome"); setTimeout(() => disposizioni.personalizza("training"), 420); });
    for (const p of get("training.programs.list") ?? []) metti("scheda:" + p.id, p.name, "Scheda", "list", () => nav.chiedi("scheda", p.id));
  }
  const parole = piatto(cercato).split(/\s+/).filter(Boolean), si = o.filter((x) => parole.every((p) => piatto(x.titolo + " " + x.gruppo).includes(p)));
  return parole.length ? [...si.filter((x) => piatto(x.titolo).startsWith(parole[0])), ...si.filter((x) => !piatto(x.titolo).startsWith(parole[0]))] : si;
}
/** Uscendo resta un'immagine che sfuma: la pagina sotto è già attiva, come sul Mac. */
function sfuma(e) {
  if (tempo("pop") === 0) return;
  const velo = document.createElement("div"), c = e.cloneNode(true); velo.className = "velo-cerca"; velo.inert = true; velo.append(c); document.body.append(velo);
  c.style.animation = "none"; const l = c.querySelector("#trovate"), era = e.querySelector("#trovate"); if (l && era) l.scrollTop = era.scrollTop;
  if (!calmo()) anima(c, [{ transform: "none" }, { transform: "scale(.97)" }], "pop", { resta: true });
  anima(velo, [{ opacity: 1 }, { opacity: 0 }], "pop", { resta: true }).then(() => velo.remove());
}
export function Cerca() {
  const d = useRef(), [q, setQ] = useState(""), [i, setI] = useState(0), lista = voci(q), via = () => { const e = d.current; sfuma(e); e.close(); nav.palette = false; notifica(); };
  useEffect(() => { d.current.showModal(); d.current.querySelector("input").focus(); }, []);
  useEffect(() => { d.current.querySelector(".su")?.scrollIntoView({ block: "nearest" }); }, [i]);
  const fai = (x) => { if (!x) return; via(); x.fai(); };
  const tasti = (e) => { const m = { ArrowDown: 1, ArrowUp: -1 }[e.key]; if (m) { e.preventDefault(); setI(Math.max(0, Math.min(lista.length - 1, i + m))); } else if (e.key === "Enter") { e.preventDefault(); fai(lista[i]); } };
  return html`<dialog ref=${d} class="cerca" aria-label=${s("Cerca e vai")} onCancel=${(e) => { e.preventDefault(); via(); }} onClick=${(e) => { if (e.target === d.current) via(); }}>
    <label><${Icona} nome="search" lato=${18} /><input type="text" role="combobox" aria-expanded="true" aria-controls="trovate" aria-activedescendant=${lista[i] && "voce-" + i} placeholder=${s("Cerca una vista, una scheda o un'azione")} aria-label=${s("Cerca una vista, una scheda o un'azione")} value=${q} onInput=${(e) => { setQ(e.currentTarget.value); setI(0); }} onKeyDown=${tasti} /></label>
    <div id="trovate" role="listbox">${lista.map((x, k) => html`<button type="button" role="option" id=${"voce-" + k} key=${x.id} tabindex="-1" aria-selected=${k === i} class=${k === i ? "su" : ""} onClick=${() => fai(x)}><${Icona} nome=${x.icona} lato=${18} /><span>${x.titolo}</span><small>${x.tasto || x.gruppo}</small></button>`)}${!lista.length && html`<p class="vuoto">${s("Nessun risultato.")}</p>`}</div></dialog>`;
}
