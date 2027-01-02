// Date e numeri nella lingua dell'app (Fmt in apple/App/Core.swift, MacFmt). Le date del nucleo sono AAAA-MM-GG locali: mai passare da UTC.
import { locale, italiano, f as tf, s } from "./lingua.js";

export const dueCifre = (v) => String(v).padStart(2, "0");
export const daIso = (x) => { const [a, m, g] = String(x).slice(0, 10).split("-").map(Number); return new Date(a, m - 1, g, 12); };
export const iso = (d) => `${d.getFullYear()}-${dueCifre(d.getMonth() + 1)}-${dueCifre(d.getDate())}`;
// Solo nel banco di prova: «?data=2026-12-04&ora=17:12» ferma il giorno su quello dei dati inventati.
const fermo = window.__TAURI__ ? new URLSearchParams() : new URLSearchParams(location.search);
export const oggi = () => fermo.get("data") ?? iso(new Date());
export const adesso = () => { if (fermo.get("ora")) return fermo.get("ora"); const d = new Date(); return `${dueCifre(d.getHours())}:${dueCifre(d.getMinutes())}`; };
export const sposta = (data, giorni) => { const d = daIso(data); d.setDate(d.getDate() + giorni); return iso(d); };
export const spostaMesi = (data, mesi) => { const d = daIso(data), g = d.getDate(); d.setDate(1); d.setMonth(d.getMonth() + mesi); d.setDate(Math.min(g, new Date(d.getFullYear(), d.getMonth() + 1, 0).getDate())); return iso(d); };
/** Giorni da `da` ad `a`. */
export const distanza = (da, a) => Math.round((daIso(a) - daIso(da)) / 864e5);
export const maiuscola = (x) => (x ? x[0].toUpperCase() + x.slice(1) : "");

const fatti = new Map();
/** formatta("2026-12-04", { weekday: "long" }) */
export const formatta = (x, o) => { if (!x) return "—"; const k = JSON.stringify(o); if (!fatti.has(k)) fatti.set(k, new Intl.DateTimeFormat(locale, o)); return fatti.get(k).format(x instanceof Date ? x : daIso(x)).replace(/\bSept\b/, "Sep"); };   // «Sept» è solo del browser: il Mac scrive «Sep»
export const dataLunga = (d) => maiuscola(formatta(d, { weekday: "long", day: "numeric", month: "long" }).replace(",", ""));       // Venerdì 4 dicembre
export const dataPiena = (d) => maiuscola(formatta(d, { weekday: "long", day: "numeric", month: "long", year: "numeric" }).replace(",", ""));
export const dataMedia = (d) => formatta(d, { day: "numeric", month: "long" });                                                      // 4 dicembre
export const dataCorta = (d) => formatta(d, { day: "numeric", month: "short" });                                                     // 4 dic
export const dataAnno = (d) => formatta(d, { day: "numeric", month: "short", year: "numeric" });                                     // 4 dic 2026
/** «4 dic», con l'anno solo se non è quello di oggi. */
export const dataBreve = (d) => (d ? (String(d).slice(0, 4) === oggi().slice(0, 4) ? dataCorta(d) : dataAnno(d)) : "—");
export const giornoBreve = (d) => maiuscola(formatta(d, { weekday: "short" }));
export const giornoLungo = (d) => maiuscola(formatta(d, { weekday: "long" }));
export const mese = (d) => maiuscola(formatta(d, { month: "long", year: "numeric" }));
export const ora = (x) => (x && x.length >= 16 ? x.slice(11, 16) : "");
export const lunedi = (d) => sposta(d, -((daIso(d).getDay() + 6) % 7));

const vuotoN = (v) => v === null || v === undefined || v === "" || Number.isNaN(+v);
/** Come NumberFormatter sul Mac: a metà si va al pari, sul numero scritto (0,65 → 0,6). 1320 → «1.320», 62.5 → «62,5» con cifre ≥ 1: anche le migliaia a quattro cifre, come nell'app. */
export const n = (v, cifre = 1) => (vuotoN(v) ? "—" : new Intl.NumberFormat(locale, { maximumFractionDigits: cifre, useGrouping: "always", roundingMode: "halfEven" }).format(String(+v)));
export const kcal = (v) => `${n(v, 0)} kcal`;
export const kg = (v) => `${n(v, 2)} kg`;
/** Per un campo che si riscrive: niente migliaia, virgola in italiano e punto in inglese. `numero` lo rilegge uguale. */
export const scritto = (v, cifre = 2) => (vuotoN(v) ? "" : new Intl.NumberFormat(italiano ? "it-IT" : "en-US", { maximumFractionDigits: cifre, useGrouping: false, roundingMode: "halfEven" }).format(String(+v)));
/** Solo cifre e un decimale: «1e3» e «0x10» per JavaScript sono numeri, per chi scrive in un campo no. */
const CIFRE = /^[+-]?(\d+\.?\d*|\.\d+)$/;
/** Un numero scritto a mano, o null. In italiano il punto seguito da gruppi di tre cifre divide le migliaia («1.850» = 1850), altrimenti è un decimale («1.5», «0.125»); la virgola è
 *  sempre decimale. In inglese il contrario: «1,850» = 1850 e il punto è sempre decimale. */
export const aNumero = (x, it = italiano) => {
  const t = String(x ?? "").trim(), g = (it ? /^([+-]?[1-9]\d{0,2}(?:\.\d{3})+)(?:,(\d*))?$/ : /^([+-]?[1-9]\d{0,2}(?:,\d{3})+)(?:\.(\d*))?$/).exec(t);
  const v = g ? `${g[1].replace(/[.,]/g, "")}.${g[2] ?? ""}` : t.replace(",", "."); return CIFRE.test(v) ? +v : null;
};
/** Chilometri e miglia: «1.850» può voler dire 1 km e 850 m, quindi il punto e la virgola sono sempre decimali, in tutte e due le lingue. */
export const decimale = (x) => { const v = String(x ?? "").trim().replace(",", "."); return CIFRE.test(v) ? +v : null; };
/** Un numero che può voler dire due cose, «1.234» in italiano e «1,234» in inglese: i due modi di scriverlo senza dubbi, o null. Negli Esami e nelle misure lo dice la persona. */
export function dubbio(v, it = italiano) { const t = String(v ?? "").trim(), sep = it ? "." : ","; if (!new RegExp(`^[<>≤≥]?=?[+-]?[1-9][0-9]{0,2}[${sep}][0-9]{3}$`).test(t)) return null; return [t.replace(sep, ""), t.replace(sep, it ? "," : ".")]; }
/** Per `aria-invalid`: "true" se ciò che è scritto non è un numero o sta fuori dai limiti; un campo vuoto va bene. */
export const fuori = (t, max = Infinity, min = 0) => { const x = aNumero(t); return String(t ?? "").trim() !== "" && !(x !== null && x >= min && x <= max) ? "true" : null; };
/** Testo di un campo → numero o null. `era`: se il campo non è stato toccato torna il numero di partenza, con tutte le sue cifre. */
export const numero = (x, era, cifre = 2, legge = aNumero) => { const t = String(x ?? "").trim(); if (era !== undefined && era !== null && t === scritto(era, cifre)) return era; return legge(t); };

/** Secondi → «54 min», «2 h 42 min». */
export const durata = (x) => { if (vuotoN(x)) return "—"; x = Math.round(x); const h = Math.floor(x / 3600), m = Math.floor((x % 3600) / 60); return h ? (m ? `${h} h ${m} min` : `${h} h`) : `${m} min`; };
/** Secondi → «26:20», «1:02:05». */
export const orologio = (x) => { x = Math.max(0, Math.round(x || 0)); const h = Math.floor(x / 3600), m = Math.floor((x % 3600) / 60); return h ? `${h}:${dueCifre(m)}:${dueCifre(x % 60)}` : `${m}:${dueCifre(x % 60)}`; };
/** quanti(3, "1 serie", "%lld serie"): il singolare è un testo a sé, come sul Mac. */
export const quanti = (q, uno, tanti) => (q === 1 ? s(uno) : tf(tanti, q));
/** Senza accenti e maiuscole, per cercare. */
export const piatto = (x) => String(x ?? "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replaceAll("’", "'").trim();
export { italiano };
