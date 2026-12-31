// «Cerca online» (apple/App/NutritionOnline.swift, NutritionAdd.swift, NutritionBarcode.swift): Open Food Facts, per nome o per codice a barre scritto a mano.
// Spento all'inizio. Parte solo da un clic, mai mentre si scrive; un codice si cerca prima fra gli alimenti di qui. In rete va il nucleo (ponte/src/online.rs), non la pagina.
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { accesa, calcola, leggi, scrivi } from "../nucleo.js";
import { s, f } from "../lingua.js";
import { Icona, Tasto } from "../componenti.js";
import { num } from "./nutrizione-comune.js";

const CHIAVE = "privacy.food_online";
export const onlineAcceso = () => accesa(CHIAVE, false);
export const accendiOnline = (si) => scrivi("settings.set_many", { values: si ? { [CHIAVE]: "true", "privacy.food_online_told": "true" } : { [CHIAVE]: "false" } });
export const avvisoOnline = () => f("Per trovare un prodotto, WellCraft chiede a Open Food Facts (un servizio esterno) solo il codice a barre o il testo che cerchi. Il servizio vede l’indirizzo di rete del dispositivo. Non parte nulla mentre scrivi: solo quando tocchi «Cerca online» o leggi un codice che non è già tra i tuoi alimenti. Puoi spegnerlo in Impostazioni › %@.", s("Privacy"));
export const FONTE = "Dati di Open Food Facts (openfoodfacts.org), contributori e licenza ODbL. Possono contenere errori; non per uso medico.";

/** Le cifre, se il testo è un codice a barre. */
export const codiceDi = (t) => { const c = t.replace(/[\s-]/g, ""); return /^\d{8,14}$/.test(c) ? c : null; };
const titolo = (p) => (p.product_name_it ?? "").trim() || (p.product_name ?? "").trim(), marca = (p) => (p.brands ?? "").split(",")[0].trim();
const guasto = (e) => (e.code === "rete" ? s("Non c’è rete, o Open Food Facts non risponde.") : e.code === "piano" ? f("Troppe richieste a Open Food Facts: riprova fra %lld secondi.", +e.message || 60) : e.code === "sconosciuto" ? s("Open Food Facts non ha questo prodotto.") : s("Open Food Facts ha risposto in modo inatteso."));

/** `trovato(alimento)`: salvato, pronto da usare. `daFinire(bozza)`: mancano dei valori, o c'è solo il codice. */
export function useOnline(testo, trovato, daFinire) {
  const [st, set] = useState({ che: "niente" }), giro = useRef(0), codice = codiceDi(testo), chiudi = () => { giro.current++; set({ che: "niente" }); };
  useEffect(() => { chiudi(); return () => { giro.current++; }; }, [testo]);
  const salva = async (p, code) => {
    const mio = giro.current, r = await scrivi("nutrition.foods.save_off", { code, product: p }); if (mio !== giro.current) return;
    if (r === null) return chiudi();
    if (r.status === "incomplete") { chiudi(); daFinire(r.draft); } else trovato(r.food);
  };
  const vai = async () => {
    const mio = ++giro.current; set({ che: "cerca" });
    const r = await calcola(codice ? "online.codice" : "online.cerca", codice ? { codice } : { testo }); if (mio !== giro.current) return;
    if (!r.ok) return set({ che: "errore", detto: guasto(r.error) });
    if (!codice) return set({ che: "trovati", lista: r.data });
    if (!r.data.product || !titolo(r.data.product)) return set({ che: "manca" });
    salva(r.data.product, codice);
  };
  const parti = async () => {
    if (codice) { const mio = ++giro.current, qui = await calcola("nutrition.foods.barcode", { code: codice }); if (mio !== giro.current) return; if (qui.ok && qui.data) return trovato(qui.data); }
    // Letto adesso: la copia in memoria è vuota subito dopo una scrittura, e l'avviso tornerebbe a chi ha già detto sì.
    const mio = ++giro.current, x = await leggi("settings.get", { key: CHIAVE }); if (mio !== giro.current) return;
    if (["1", "true", "yes"].includes(String(x?.value))) vai(); else set({ che: "chiede" });
  };
  return { ...st, testo, codice, su: st.che !== "niente", si_puo: codice !== null || (testo.length >= 2 && testo.length <= 80), parti, vai, chiudi, salva, daFinire };
}
export const PulsanteOnline = ({ o }) => !o.su && o.si_puo && html`<${Tasto} classe="cerca-online" onClick=${o.parti}><${Icona} nome="search" lato=${15} />${html`${f("Cerca «%@» online", o.testo)}`}<//>`;

export function Online({ o }) {
  const fine = html`<${Tasto} onClick=${o.chiudi}>${o.che === "chiede" ? "Non ora" : "Chiudi"}<//>`;
  if (o.che === "chiede") return html`<div class="online" role="group" aria-label=${s("Cercare online?")}><h3>${s("Cercare online?")}</h3><p>${avvisoOnline()}</p><div class="fila">${fine}<${Tasto} tipo="primario" onClick=${async () => { if ((await accendiOnline(true)) !== null) o.vai(); }}>${o.codice ? "Accendi e cerca il codice" : "Accendi e cerca"}<//></div></div>`;
  if (o.che === "cerca") return html`<div class="online fermo" role="status"><i class="gira" aria-hidden="true" /><p>${s("Cerco su Open Food Facts…")}</p></div>`;
  if (o.che === "errore") return html`<div class="online" role="alert"><p>${o.detto}</p><div class="fila">${fine}<${Tasto} tipo="primario" onClick=${o.vai}>Riprova<//></div></div>`;
  if (o.che === "manca") return html`<div class="online" role="status"><h3>${s("Prodotto non trovato")}</h3><p>${s("Non è tra i tuoi alimenti né su Open Food Facts.")}</p><div class="fila">${fine}<${Tasto} tipo="primario" onClick=${() => { o.chiudi(); o.daFinire({ barcode: o.codice }); }}>Scrivi i valori a mano<//></div></div>`;
  return html`<div class="online"><header><h3>${s("Da Open Food Facts")}</h3>${fine}</header>
    ${o.lista.length === 0 ? html`<p role="status"><b>${s("Nessun prodotto trovato")}</b><br />${s("Prova con meno parole, o crea l’alimento con i valori dell’etichetta.")}</p>`
      : html`<ul>${o.lista.map((p) => { const k = p.nutriments?.["energy-kcal_100g"]; return html`<li key=${p.code}><button type="button" onClick=${() => o.salva(p, p.code)}><span><b>${titolo(p)}</b><small>${[marca(p), typeof k === "number" ? f("%@ kcal per 100 g", num(k)) : s("valori da completare")].filter(Boolean).join(" · ")}</small></span><${Icona} nome="chev" lato=${15} /></button></li>`; })}</ul><p class="fonte">${s(FONTE)}</p>`}</div>`;
}
