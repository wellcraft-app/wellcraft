// Che cosa può fare la tua IA (mac/App/MacPermits.swift): quattro aree per tre permessi, spenti finché non li accende la persona. Li fa valere il server MCP.
// Prima di aprire una lettura si passa dall'avviso e, per Salute e Diario, dal testo del consenso, che viene dal nucleo.
import { html, useLayoutEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, accesa, scrivi, leggi } from "../nucleo.js";
import { s, f, italiano, nucleo } from "../lingua.js";
import { Foglio, Tasto } from "../componenti.js";
import { Leva } from "./impostazioni-parti.js";

export const AZIONI = [["read", "Leggere"], ["write", "Aggiungere e modificare"], ["delete", "Eliminare"]];
export const AREE_IA = [["training", "Allenamento"], ["nutrition", "Nutrizione"], ["health", "Salute"], ["mind", "Diario"]];
const chiave = (area, op) => `mcp.allow.${area}${op === "read" ? "" : "." + op}`;
/** Salute e Diario hanno un consenso proprio, per leggere e per scrivere. */
const consenso = (area, op) => ({ health: op === "read" ? "ai_read" : "ai_write", mind: op === "read" ? "mind_read" : "mind_write" })[area] ?? null;
const scelte = () => get("privacy.get")?.choices ?? [], dato = (p, l = scelte()) => l.some((c) => c.purpose === p && c.granted);
const su = (area, op) => accesa(chiave(area, op), false) && (!consenso(area, op) || dato(consenso(area, op)));
/** Acceso davvero: collegamento, lettura dell'area, permesso e consenso. */
export const puo = (area, op) => accesa("mcp.enabled", false) && su(area, "read") && (op === "read" || su(area, op));
/** Le caselle che dipendono da un consenso di Privacy; null per gli altri consensi. */
export const caselle = (scopo) => { const l = AREE_IA.flatMap(([a]) => AZIONI.map(([o]) => [a, o])).filter(([a, o]) => consenso(a, o) === scopo); return l.length ? l : null; };
/** I testi da leggere prima di accendere: solo quelli a cui non è già stato detto sì. */
export function testiDa(chieste, l = scelte()) {
  const mancano = chieste.map(([a, o]) => consenso(a, o)).filter((p) => p && !dato(p, l));
  if (mancano.length && !dato("notice", l)) mancano.unshift("notice");
  return l.filter((c) => mancano.includes(c.purpose));
}
const tutteSpente = () => Object.fromEntries([["mcp.enabled", "false"], ...AREE_IA.flatMap(([a]) => AZIONI.map(([o]) => [chiave(a, o), "false"]))]);
const vera = async (k) => ["1", "true", "yes"].includes(String((await leggi("settings.get", { key: k }))?.value ?? ""));

export async function accendi(chieste) {
  const p = await leggi("privacy.get"); if (!p) return false;
  for (const c of testiDa(chieste, p.choices)) if ((await scrivi("privacy.set", { purpose: c.purpose, granted: true })) === null) return false;
  // A collegamento spento possono esserci scelte di prima: si riparte da zero, altrimenti si riaccenderebbero da sole.
  const v = (await vera("mcp.enabled")) ? {} : tutteSpente();
  v["mcp.enabled"] = "true"; for (const [a, o] of chieste) v[chiave(a, o)] = "true";
  return (await scrivi("settings.set_many", { values: v })) !== null;
}
export async function spegni(area, op) {
  if ((await scrivi("settings.set_many", { values: Object.fromEntries((op === "read" ? AZIONI.map((x) => x[0]) : [op]).map((o) => [chiave(area, o), "false"])) })) === null) return;
  // Il consenso segue la tabella: chi spegne «Leggere» lo ritira, chi non lascia scrivere né eliminare ritira l'altro.
  const p = consenso(area, op); if (!p) return;
  const resta = op !== "read" && ((await vera(chiave(area, "write"))) || (await vera(chiave(area, "delete"))));
  if (!resta && dato(p, (await leggi("privacy.get"))?.choices ?? [])) await scrivi("privacy.set", { purpose: p, granted: false });
}

/** La tabella: la stessa nel primo avvio e in Impostazioni. `righe`: le altezze da provare, dalla più comoda; `chiedi`: chi mostra la domanda al posto della finestra. */
export function TabellaPermessi({ righe, chiedi }) {
  const [domanda, setDomanda] = useState(null), d = useRef(), [alta, setAlta] = useState(righe?.at(-1) ?? 48);
  // Le righe si allargano quanto serve a riempire il riquadro (ViewThatFits), senza lasciare vuoto in fondo.
  useLayoutEffect(() => {
    if (!righe) return; const posto = d.current.closest(".posto"), box = d.current.closest(".riquadro"); if (!posto || !box) return;
    const prova = () => { const spazio = parseFloat(posto.style.height) - 32, e = d.current; if (!e) return; const senza = (e.parentElement.getBoundingClientRect().bottom - box.getBoundingClientRect().top) - 16 - 4 * e.querySelector("tbody tr").getBoundingClientRect().height; setAlta(righe.find((r) => senza + 4 * r <= spazio) ?? righe.at(-1)); };
    prova(); const o = new ResizeObserver(prova); o.observe(posto); return () => o.disconnect();
  }, []);
  const cambia = async (area, op, v) => {
    if (!v) return spegni(area, op);
    // L'avviso c'è a ogni lettura che si apre; per il resto si chiede solo se manca un consenso.
    if (op === "read" || testiDa([[area, op]]).length) (chiedi ?? setDomanda)([[area, op]]); else await accendi([[area, op]]);
  };
  return html`<div class="imp-permessi" ref=${d}><table><thead aria-hidden="true"><tr><th>${s("Area")}</th>${AZIONI.map(([, t]) => html`<th>${s(t)}</th>`)}</tr></thead>
    <tbody>${AREE_IA.map(([a, t]) => html`<tr key=${a} style=${{ height: alta + 1 + "px" }}><th scope="row">${s(t)}</th>${AZIONI.map(([o, nome]) => html`<td><${Leva} acceso=${puo(a, o)} spenta=${o !== "read" && !puo(a, "read")} etichetta=${`${s(t)}: ${s(nome)}`} cambia=${(v) => cambia(a, o, v)} /></td>`)}</tr>`)}</tbody></table>
    <small>${s("WellCraft chiede alla tua IA di mostrarti che cosa cambia e di aspettare il tuo sì. Ciò che elimina si può recuperare.")}</small>
    <small>${s("Può sbagliare e non sostituisce un professionista. Ciò che legge arriva al suo fornitore.")}</small>
    <small>${s("Se serve, rilegge anche le altre conversazioni avute qui, comprese quelle con un altro programma: solo se toccano aree che può leggere.")}</small>
    ${domanda && html`<${Foglio} titolo=${titoloDomanda(domanda)} nuda senzaTesta classe="imp-prima" chiudi=${() => setDomanda(null)}><${ChiedePermesso} chieste=${domanda} fatto=${async (si) => { setDomanda(null); if (si) await accendi(domanda); }} /><//>`}</div>`;
}
const legge = (chieste) => chieste.some(([, o]) => o === "read"), titoloDomanda = (c) => (legge(c) ? "Prima di attivarla" : "Serve il tuo sì");

/** Avviso e, se servono, i testi dei consensi. Prima di «Attiva» non cambia niente. */
export function ChiedePermesso({ chieste, fatto }) {
  const testi = testiDa(chieste), nomi = new Intl.ListFormat(italiano ? "it" : "en", { type: "conjunction" }).format(AREE_IA.filter(([a]) => chieste.some(([x]) => x === a)).map(([, t]) => s(t)));
  return html`<div class="imp-chiede"><h2>${s(titoloDomanda(chieste))}</h2>
    ${legge(chieste) && html`<p>${s("Usa l'IA con attenzione. Può sbagliare e non sostituisce un personal trainer, un nutrizionista, un medico o uno psicologo. Se ti segue un professionista di fiducia, decidete insieme come usarla.")}</p>`}
    ${testi.length > 0 && html`<div class=${"imp-testi" + (testi.length > 1 ? " due" : "")} tabindex="0" role="group" aria-label=${s("Permessi e informativa")}>${testi.map((c) => html`<section key=${c.purpose}><b>${nucleo(c.title)}</b><p>${nucleo(c.text)}</p></section>`)}</div>`}
    <footer class="comandi"><${Tasto} autofocus onClick=${() => fatto(false)}>Annulla<//><${Tasto} tipo="primario" onClick=${() => fatto(true)}>${f("Attiva per %@", nomi)}<//></footer></div>`;
}
