// Il mese di «In agenda» (mac/App/HealthMonth.swift): mostra solo ciò che è registrato. Una scadenza che si ripete compare alla sua data, non a quelle future.
import { html, useRef } from "../terze/preact-htm.js";
import { s } from "../lingua.js";
import { oggi, sposta, spostaMesi, daIso, dataLunga, dueCifre, formatta } from "../formati.js";
import { Icona, Tasto } from "../componenti.js";
import { useCambio } from "../movimento.js";
import { mese as nomeMese, delGiorno } from "./salute-comune.js";

export const altezzaMese = (riga) => 34 + 22 + riga * 6;
/** Visita, scadenza, voce chiusa: tre forme diverse, non solo tre colori. */
export const Segno = ({ che }) => html`<i class=${"segno " + che} aria-hidden="true" />`;
const cheE = (x) => (x.chiusa ? "chiusa" : x.visita ? "visita" : "scadenza");
const settimane = (m) => { const primo = daIso(m + "-01"), vuote = (primo.getDay() + 6) % 7, giorni = new Date(primo.getFullYear(), primo.getMonth() + 1, 0).getDate(), l = [...Array(vuote).fill(null), ...Array.from({ length: giorni }, (_, i) => `${m}-${dueCifre(i + 1)}`)]; while (l.length % 7) l.push(null); return l; };
export function Mese({ voci, mese, cambia, giorno, scegli, riga = 40 }) {
  const griglia = useRef(), celle = settimane(mese), qui = oggi().slice(0, 7), attivo = giorno ?? (qui === mese ? oggi() : mese + "-01");
  useCambio(griglia, mese);
  // Un giorno scelto appartiene al suo mese: cambiando mese la scelta si toglie e l'elenco torna intero.
  const vai = (m) => { cambia(m); if (giorno && giorno.slice(0, 7) !== m) scegli(null); };
  const tasti = (e) => {
    const di = { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -7, ArrowDown: 7 }[e.key]; if (!di) return; e.preventDefault();
    const a = giorno ? sposta(giorno, di) : attivo; cambia(a.slice(0, 7)); scegli(a); setTimeout(() => griglia.current?.querySelector(`[data-g="${a}"]`)?.focus(), 30);
  };
  const letto = (g, mie) => [dataLunga(g), g === oggi() && s("Oggi"), ...(mie.length ? mie.map((x) => `${s(x.visita ? "Visita" : "Scadenza")}: ${x.titolo}${x.chiusa ? ", " + s(x.visita && x.j.status === "cancelled" ? "Annullata" : "Fatta") : ""}`) : [s("niente in agenda")])].filter(Boolean).join(", ");
  const freccia = (icona, nome, di) => html`<button type="button" class="tasto tondo freccia" aria-label=${s(nome)} title=${s(nome)} onClick=${() => vai(spostaMesi(mese + "-01", di).slice(0, 7))}><${Icona} nome=${icona} lato=${20} /></button>`;
  return html`<div class="mese-salute"><header><b role="heading" aria-level="3">${nomeMese(mese + "-01")}</b>${mese !== qui && html`<${Tasto} tipo="collega" aria-label=${s("Torna al mese di oggi")} onClick=${() => vai(qui)}>Oggi<//>`}${freccia("back", "Mese prima", -1)}${freccia("chev", "Mese dopo", 1)}</header>
    <div class="iniziali" aria-hidden="true">${[0, 1, 2, 3, 4, 5, 6].map((i) => html`<small>${formatta(sposta("2026-11-30", i), { weekday: "narrow" }).toUpperCase()}</small>`)}</div>
    <div class="giorni" ref=${griglia} style=${{ height: riga * 6 + "px", gridAutoRows: riga + "px" }} onKeyDown=${tasti}>${celle.map((g, i) => {
      if (!g) return html`<span key=${"v" + i} />`;
      const mie = delGiorno(g, voci), su = g === giorno;
      return html`<button type="button" key=${g} data-g=${g} tabindex=${g === attivo ? 0 : -1} class=${[g === oggi() && "oggi", su && "su", mie.length ? "piena" : g < oggi() && "passato"].filter(Boolean).join(" ")} aria-pressed=${su} aria-label=${letto(g, mie)} title=${mie.map((x) => x.titolo).join("\n") || null} onClick=${() => scegli(su ? null : g)}><span>${+g.slice(8)}</span><em>${mie.slice(0, 3).map((x) => html`<${Segno} che=${cheE(x)} />`)}</em></button>`;
    })}</div></div>`;
}
export const Legenda = () => html`<div class="legenda-salute" aria-hidden="true">${[["visita", "Visita"], ["scadenza", "Scadenza"], ["chiusa", "Fatta o annullata"]].map(([k, t]) => html`<small><${Segno} che=${k} />${s(t)}</small>`)}</div>`;
export const TestaGiorno = ({ giorno, indietro }) => html`<div class="testa-giorno"><b role="heading" aria-level="3">${dataLunga(giorno)}</b><${Tasto} tipo="collega" onClick=${indietro}>Mostra tutto<//></div>`;
export const GiornoVuoto = ({ aggiungi }) => html`<div class="giorno-vuoto"><p class="sub">${s("Niente in agenda in questo giorno.")}</p><${Tasto} tipo="collega" onClick=${aggiungi}>Aggiungi una visita<//></div>`;
