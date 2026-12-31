// Che cosa la persona ha accettato, e quando; e se il benvenuto e la guida sono dovuti (DeskTermsRecord in mac/App/Terms.swift, GuideState in apple/App/GuideFlow.swift).
// Resta su questo computer, fuori dall'archivio: non si sincronizza e non si esporta. Ogni accettazione è una riga nuova.
import { ricordo, leggi, nellApp } from "../nucleo.js";
import { formatta, oggi, adesso } from "../formati.js";
import { italiano } from "../lingua.js";
import { VERSIONE, IT, EN, parole, impronta } from "./benvenuto-testi.js";

const ACCETTATE = "desk.terms.accepted", VISTO = "desk.benvenuto.visto", FATTA = "desk.welcome.done";
const elenco = () => { try { return JSON.parse(ricordo.leggi(ACCETTATE)) ?? []; } catch { return []; } };
/** Le impronte del testo di oggi, nelle due lingue: si calcolano una volta all'avvio. */
const valide = new Set(await Promise.all([impronta(IT), impronta(EN)]));
/** L'ultima accettazione del testo di oggi. Quella di un testo diverso resta scritta ma non basta. */
export const accettazione = () => elenco().filter((x) => x.version === String(VERSIONE) && valide.has(x.fingerprint)).at(-1) ?? null;
export async function accetta() { ricordo.scrivi(ACCETTATE, JSON.stringify([...elenco(), { version: String(VERSIONE), at: new Date().toISOString(), fingerprint: await impronta(parole), language: italiano ? "it" : "en" }])); }
export const quandoAccettata = (x) => formatta(new Date(x.at), { day: "numeric", month: "long", year: "numeric", hour: "numeric", minute: "2-digit" });
export const maiAccettato = () => elenco().length === 0;
export const benvenutoVisto = { get si() { return ricordo.leggi(VISTO) === "1"; }, segna() { ricordo.scrivi(VISTO, "1"); } };
export const haDati = async () => !(await leggi("today.page", { date: oggi(), now: adesso() }))?.first_run;

// La guida: aperta, passo, passi saltati, secondo dispositivo.
export const guida = {
  get aperta() { return ricordo.leggi("guide.open") === "1"; }, get passo() { return ricordo.leggi("guide.step"); }, get saltati() { return new Set((ricordo.leggi("guide.skipped") ?? "").split(",").filter(Boolean)); }, get secondo() { return ricordo.leggi("guide.second") === "1"; },
  salva({ aperta, passo, saltati, secondo }) { ricordo.scrivi("guide.open", aperta ? "1" : null); ricordo.scrivi("guide.step", passo); ricordo.scrivi("guide.skipped", [...saltati].sort().join(",") || null); ricordo.scrivi("guide.second", secondo ? "1" : null); },
  pulisci() { for (const k of ["open", "step", "skipped", "second"]) ricordo.scrivi("guide." + k, null); },
  get fatta() { return ricordo.leggi(FATTA) === "1"; }, segnaFatta() { ricordo.scrivi(FATTA, "1"); },
};
// Nel banco e con i dati di prova niente si mette davanti alle pagine, se non lo si chiede: ?condizioni, ?benvenuto, ?guida (anche ?guida=ai).
const p = new URLSearchParams(nellApp ? "" : location.search);
export const chiesto = { condizioni: p.has("condizioni") || p.has("benvenuto"), benvenuto: p.has("benvenuto"), guida: p.has("guida") ? p.get("guida") || true : null };
export const condizioniDovute = (prova) => !accettazione() && (chiesto.condizioni || (nellApp && !prova));
/** Chi usa già l'app non la vede da sola: si apre in un archivio nuovo, o se era rimasta a metà. */
export const guidaDovuta = async (prova) => !!chiesto.guida || (nellApp && !prova && (guida.aperta || (!guida.fatta && !(await haDati()))));
