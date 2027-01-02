// «Registro della tua IA» (mac/App/MacAgentLog.swift, AILog in apple/App/MorePrivacyAI.swift) e «Scritto dalla tua IA» (mac/App/MacViews.swift).
import { html, useState } from "../terze/preact-htm.js";
import { get, erroreDi, scrivi } from "../nucleo.js";
import { ritorno, titoloDi } from "../nav.js";
import { s, f, nucleo } from "../lingua.js";
import { oggi, ora, dataBreve, dataAnno, n } from "../formati.js";
import { Pagina } from "../bacheca.js";
import { Scheda, Tasto, Icona, MenuTasto, Tabella, Guasto } from "../componenti.js";
import { Chiede } from "./impostazioni-parti.js";

const TIPI = { read: ["Lettura", "Letture"], preview: ["Anteprima", "Anteprime"], write: ["Modifica", "Modifiche"], other: ["Non classificata", "Non classificate"] };
const tipo = (l) => ["read", "preview", "write"].find((k) => String(l.summary ?? "").startsWith(TIPI[k][0] + ": ")) ?? "other";
/** Il riassunto senza il prefisso del tipo; se manca, il comando. */
const detto = (l) => { const k = tipo(l), t = String(l.summary ?? ""), intera = s(t); return intera !== t ? intera.slice(intera.indexOf(": ") + 2) : nucleo((k === "other" ? t : t.slice(TIPI[k][0].length + 2)) || l.command); };
// Comandi che lasciano una voce annotata: la riga della voce prende il posto della chiamata, annotata nello stesso secondo o nei due seguenti.
const ANNOTATI = ["health.", "mind.", "training.body.", "training.photos.", "nutrition.steps.", "nutrition.weight_goals."];
const vicini = (at) => [0, 1, 2].map((k) => { const d = new Date(String(at).slice(0, 19) + "Z"); return isNaN(d) ? at : new Date(+d + k * 1000).toISOString().slice(0, 19); });
export function righeIA(chiamate, voci) {
  // Una voce sta per una chiamata sola: la prima che viene dopo di lei. Le altre, anche vicine, restano in elenco: sono altre modifiche.
  const prese = new Set(), perSecondo = Object.groupBy(chiamate.filter((l) => tipo(l) === "write" && ANNOTATI.some((p) => l.command.startsWith(p))), (l) => String(l.at).slice(0, 19) + "|" + l.client);
  for (const c of voci) { const l = vicini(c.at).map((t) => perSecondo[t + "|" + c.client]).find(Boolean)?.find((x) => !prese.has(x)); if (l) prese.add(l); }
  const resto = chiamate.filter((l) => !["file.export", "bridge.access"].includes(l.command) && !prese.has(l));
  const scritte = voci.map((c) => ({ id: "v" + c.id, at: c.at, client: c.client, command: f(c.new ? "%@: aggiunta" : "%@: modifica", s(c.what)), summary: "Modifica: " + c.title, title: c.title, nuova: c.new, annulla: c.undoable ? c.id : null }));
  return [...resto, ...scritte].sort((a, b) => (a.at < b.at ? 1 : a.at > b.at ? -1 : 0));
}
const quando = (at) => { const g = String(at).slice(0, 10), t = ora(at); return g === oggi() ? t : `${dataAnno(g)}, ${t}`; };

export function Registro() {
  const [chi, setChi] = useState(null), [quale, setQuale] = useState(null), [aperte, setAperte] = useState(() => new Set()), [chiede, setChiede] = useState(null);
  const chiamate = get("settings.mcp_log.list"), voci = get("health.ai.list", { all: true, limit: 500 }), guasto = erroreDi("settings.mcp_log.list"), pronto = chiamate !== undefined && voci !== undefined;
  const tutte = pronto && !guasto ? righeIA(chiamate ?? [], voci ?? []) : [], diOggi = tutte.filter((l) => String(l.at).startsWith(oggi())), conta = (k) => diOggi.filter((l) => tipo(l) === k).length, clienti = [...new Set(tutte.map((l) => l.client))].sort();
  const righe = tutte.filter((l) => (!quale || tipo(l) === quale) && (!chi || l.client === chi)), gira = (id) => { const x = new Set(aperte); if (!x.delete(id)) x.add(id); setAperte(x); };
  const cifra = (v, t) => html`<div><b>${v}</b><small>${s(t)}</small></div>`, filtro = (t, k) => html`<button type="button" class=${"imp-filtro" + (quale === k ? " su" : "")} aria-pressed=${quale === k} onClick=${() => setQuale(quale === k ? null : k)}>${s(t)}</button>`;
  return html`<${Pagina} area="more" titolo=${titoloDi("aiLog")} indietro=${ritorno("aiLog")} larga=${2600}><div class="imp-registro"><small>${s("Tutto ciò che la tua IA ha letto o scritto, dal più recente. Con «Annulla» torna tutto com'era prima. Se dopo hai cambiato tu la voce, «Annulla» non compare: la correggi dalla sua pagina.")}</small>
    ${guasto ? html`<${Scheda}><${Guasto} errore=${guasto} /><//>` : !pronto ? null : !tutte.length ? html`<${Scheda}><h2>${s("Registro vuoto")}</h2><p class="imp-corpo">${s("Quando la tua IA legge o scrive qualcosa, lo trovi qui: chi, che cosa e quando.")}</p><//>`
      : html`<${Scheda}><div class="imp-conti">${cifra(diOggi.length, diOggi.length === 1 ? "chiamata oggi" : "chiamate oggi")}${cifra(conta("read"), "letture")}${cifra(conta("preview"), "anteprime")}${cifra(conta("write"), "modifiche")}</div><small>${f("In tutto il registro: %lld %@.", tutte.length, s(tutte.length === 1 ? "chiamata" : "chiamate"))}</small><//>
        <div class="imp-filtri">${filtro("Tutte", null)}${["read", "preview", "write"].map((k) => filtro(TIPI[k][1], k))}<span class="spazio" />${clienti.length > 1 && html`<${MenuTasto} destra classe="tasto normale imp-menu" etichetta="Filtra per chi ha chiamato" testo=${chi ? f("Chi: %@", chi) : "Chi: tutti"} voci=${[{ testo: "Tutti", scelto: !chi, fai: () => setChi(null) }, ...clienti.map((c) => ({ testo: c, scelto: chi === c, fai: () => setChi(c) }))]} />`}</div>
        <${Scheda}><div class="imp-chiamate"><div class="capo" aria-hidden="true"><span class="ora">${s("ORA")}</span><span class="cosa">${s("CHE COSA")}</span><span class="tipo">${s("TIPO")}</span><span class="chi">${s("CHI")}</span><span class="via" /></div>
          ${!righe.length && html`<p class="nessuna">${s("Nessuna chiamata con questi filtri.")}</p>`}
          ${righe.map((l) => { const su = aperte.has(l.id), k = tipo(l), t = l.title ?? detto(l); return html`<div class="chiamata" key=${l.id}><div class="riga"><button type="button" aria-expanded=${su} aria-label=${`${quando(l.at)}, ${t}, ${s(TIPI[k][0])}, ${l.client}`} title=${s(su ? "Nasconde il dettaglio" : "Mostra il dettaglio")} onClick=${() => gira(l.id)}><span class="ora">${quando(l.at)}</span><span class="cosa">${t}</span><span class=${"tipo" + (k === "write" ? " forte" : "")}>${s(TIPI[k][0])}</span><span class="chi">${s(l.client)}</span><span class=${"freccia" + (su ? " su" : "")}><${Icona} nome="chev" lato=${14} /></span></button>
              <span class="via">${l.annulla != null && html`<${Tasto} tipo="collega" aria-label=${f("Annulla: %@", l.title)} onClick=${() => setChiede(l)}>undo.action<//>`}</span></div>
            ${su && html`<div class="dettaglio"><p>${detto(l)}</p><small>${f("%@ alle %@ · comando %@ · %@", dataAnno(String(l.at).slice(0, 10)), String(l.at).slice(11, 19), l.command, l.client)}</small></div>`}</div>`; })}</div><//>`}
    ${chiede && html`<${Chiede} titolo="Annullare questa modifica?" testo=${chiede.nuova ? "La voce scritta dalla tua IA si toglie." : "La voce torna com'era prima che la tua IA la cambiasse."} fatto="Annulla la modifica" no="Lascia com'è" fai=${() => scrivi("health.ai.undo", { id: chiede.annulla })} chiudi=${() => setChiede(null)} />`}</div><//>`;
}

export function Scritto() {
  const l = get("training.programs.list")?.filter((p) => p.written_by);
  return html`<${Pagina} area="more" titolo=${titoloDi("aiWritten")} indietro=${ritorno("aiWritten")} larga=${2600}><div class="imp-scritto"><small>${s("Schede e piani scritti dalla tua IA tramite il collegamento. Restano tuoi: li puoi aprire e modificare in «Schede».")}</small>
    ${l && (l.length ? html`<${Tabella} righe=${l} colonne=${[{ id: "nome", titolo: "Scheda", testo: (p) => p.name }, { id: "autore", titolo: "Autore", testo: (p) => f("Scritto dalla tua IA · %@", p.written_by), vale: (p) => p.written_by }, { id: "data", titolo: "Data", testo: (p) => (p.created_at ? dataBreve(p.created_at.slice(0, 10)) : "—"), vale: (p) => p.created_at }, { id: "giorni", titolo: "Giorni", destra: true, testo: (p) => n(p.days), vale: (p) => p.days }]} />`
      : html`<div class="scegli imp-niente"><span class="glifo"><${Icona} nome="folder" lato=${30} /></span><h2>${s("Niente scritto dalla tua IA")}</h2><p>${s("Quando la tua IA scrive una scheda, la trovi qui con il segno «Scritto dalla tua IA».")}</p><em>${s("Nessun dato")}</em></div>`)}</div><//>`;
}
