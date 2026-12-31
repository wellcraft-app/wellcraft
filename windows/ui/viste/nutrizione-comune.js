// Parole e numeri di Nutrizione, uguali in tutte le sue pagine (NutritionWords, NutDay, NutMore in mac/App/MacNutritionPage.swift e apple/App/NutritionPage.swift).
import { scrivi } from "../nucleo.js";
import { nav } from "../nav.js";
import { s, f, locale } from "../lingua.js";
import { oggi, sposta, formatta, maiuscola, n } from "../formati.js";

export const kc = (v) => n(Math.round(v ?? 0), 0);
export const PASTI = ["Colazione", "Pranzo", "Spuntino", "Cena"];            // nell'ordine della giornata
export const PASTI_MENU = ["Colazione", "Pranzo", "Cena", "Spuntino"].map((x) => [x, x]);
export const MACRO = [["Proteine", "protein"], ["Carboidrati", "carbs"], ["Grassi", "fat"]];
/** «Cosa vedere», scelto negli obiettivi: kcal, macros, bars. Senza obiettivo si vede tutto. */
export const mostra = (ob, k) => !ob || (ob.visible ?? "kcal macros bars").includes(k);
/** Le righe dei sette giorni. */
export const righeSette = (ob) => [...(mostra(ob, "kcal") ? [["Calorie", "kcal"]] : []), ...(mostra(ob, "macros") && mostra(ob, "bars") ? MACRO : [])];
export const litri = (ml, minimo) => new Intl.NumberFormat(locale, { minimumFractionDigits: minimo, maximumFractionDigits: 2 }).format(ml / 1000);
export const breve = (d) => formatta(d, { weekday: "short" });
export const conGiorno = (d) => formatta(d, { weekday: "long", day: "numeric" });
/** Un numero che può mancare: vuoto, non «—» (MacFmt.number). */
export const num = (v, cifre = 0) => (v === null || v === undefined ? "" : n(v, cifre));
export const pastoDellOra = (ora) => { const h = parseInt(ora, 10); return h < 10 ? "Colazione" : h < 16 ? "Pranzo" : h < 18 ? "Spuntino" : "Cena"; };

export const giornoNut = () => sposta(oggi(), nav.giorno);
const sera = (d, corto) => formatta(d, { weekday: "long", day: "numeric", month: corto ? "short" : "long", ...(d.slice(0, 4) === oggi().slice(0, 4) ? {} : { year: "numeric" }) }).replace(",", "");
export function titoloGiorno(corto) { const d = sera(giornoNut(), corto); return nav.giorno === 0 ? f("Oggi, %@", d) : nav.giorno === -1 ? f("Ieri, %@", d) : nav.giorno === 1 ? f("Domani, %@", d) : maiuscola(d); }
const quel = () => formatta(giornoNut(), { weekday: "long", day: "numeric", month: "short" }).replace(",", "");
/** Il pulsante dice dove finisce ciò che si aggiunge. */
export const aggiungiAl = () => (nav.giorno === 0 ? s("Aggiungi") : nav.giorno === -1 ? s("Aggiungi a ieri") : nav.giorno === 1 ? s("Aggiungi a domani") : f("Aggiungi a %@", quel()));
export const aiPasti = () => (nav.giorno === 0 ? s("Aggiungi ai pasti di oggi") : nav.giorno === -1 ? s("Aggiungi ai pasti di ieri") : nav.giorno === 1 ? s("Aggiungi ai pasti di domani") : f("Aggiungi ai pasti di %@", quel()));
/** «Altro», uguale in tutte le schede: ciò che non è una scheda. */
export const vociAltro = () => [["Obiettivi", "nutGoals"], ["Passi", "nutSteps"], ["Totali importati", "nutTotals"], ["Documenti", "nutDocs"]].map(([testo, v]) => ({ testo, fai: () => nav.mostra(v) }));

// ── Credenza (apple/App/NutritionPantry.swift)
export const LUOGHI = ["Frigo", "Freezer", "Dispensa"];
export const quantita = (q, unita) => (unita === "g" ? (q >= 1000 ? `${n(q / 1000, 2)} kg` : `${n(q, 0)} g`) : unita === "ml" ? (q >= 1000 ? `${n(q / 1000, 2)} l` : `${n(q, 0)} ml`) : q === 1 ? s("1 pezzo") : f("%@ pezzi", n(q, Number.isInteger(q) ? 0 : 1)));
export const scade = (g) => (g === null || g === undefined ? null : g === -1 ? s("scaduto ieri") : g < 0 ? f("scaduto da %lld giorni", -g) : g === 0 ? s("scade oggi") : g === 1 ? s("scade domani") : f("scade fra %lld giorni", g));
/** Passo del + e del − per unità. */
export const passoDi = (unita, q) => (unita === "pz" ? 1 : unita === "ml" ? (q >= 1000 ? 250 : 100) : q >= 1000 ? 250 : 50);

/** L'alimento con un id proprio: una voce del catalogo mai usata si crea adesso (`catalog.adopt`), come fa l'iPhone (A-04). */
export async function proprio(a) {
  if (Number.isInteger(a?.id)) return a;
  if (!Number.isInteger(a?.catalog_id)) return null;
  const r = await scrivi("catalog.adopt", { id: a.catalog_id });
  return r?.food_id ? { ...a, id: r.food_id, catalog_id: undefined } : null;
}
