// Lingua dell'app: come apple/App/L10n.swift. La chiave è il testo italiano; senza voce il testo resta com'è,
// così i nomi scritti dalla persona non si traducono mai.
//   s("Oggi")                     testo del catalogo, poi nomi di alimenti ed esercizi
//   f("%lld esercizi", 5)         testo con valori: gli stessi segnaposto del catalogo
//   nucleo("Non trovato: x")      messaggio scritto dal nucleo
const SCELTE = ["system", "it", "en"];
const ricorda = (k) => { try { return localStorage.getItem(k); } catch { return null; } };
export const lingueScelte = [["system", "Automatico"], ["it", "Italiano"], ["en", "English"]];
export const linguaScelta = () => { const v = new URLSearchParams(window.__TAURI__ ? "" : location.search).get("lingua") ?? ricorda("lingua"); return SCELTE.includes(v) ? v : "system"; };
export const lingua = linguaScelta() !== "system" ? linguaScelta() : (navigator.language || "it").toLowerCase().startsWith("it") ? "it" : "en";
export const italiano = lingua === "it";
export const locale = italiano ? "it-IT" : "en-GB";
/** Vale dalla riapertura della pagina, come sul Mac. */
export function scegliLingua(v) { if (v === "system") localStorage.removeItem("lingua"); else localStorage.setItem("lingua", v); location.reload(); }

let voci = {}, nomi = {}, modelli = [];
export async function caricaLingua() {
  document.documentElement.lang = lingua;
  voci = { ...(await import(`./lingue/${lingua}.js`)).default, ...(await import("./lingue/windows.js")).default[lingua] };
  if (italiano) return;
  nomi = (await import("./lingue/nomi.js")).default;
  modelli = (await import("./lingue/nucleo.js")).default.map((k) => [new RegExp("^" + k.split("%@").map((p) => p.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join("([^]+?)") + "$"), k]);
}

const ha = (o, k) => Object.prototype.hasOwnProperty.call(o, k);
const nome = (x) => (ha(nomi, x) ? nomi[x] : ha(nomi, x.replaceAll("’", "'")) ? nomi[x.replaceAll("’", "'")] : null);
export function s(x) {
  if (!x) return x ?? "";
  if (ha(voci, x)) { const v = voci[x]; return typeof v === "string" ? v : v.other; }
  return italiano ? x : nome(x) ?? x;
}
/** Elenco separato da virgole: si traduce voce per voce. */
export const elenco = (x) => (x ?? "").split(", ").map(s).join(", ");

const plurali = new Intl.PluralRules(locale);
const SEGNO = /%(?:(\d+)\$)?(?:lld|ld|d|@|(?:\.(\d+))?l?f)|%%/g;
export function f(chiave, ...valori) {
  let v = ha(voci, chiave) ? voci[chiave] : chiave;
  if (typeof v !== "string") { const q = valori.find((x) => typeof x === "number") ?? 0; v = v[plurali.select(q)] ?? v.other; }
  let i = 0;
  return v.replace(SEGNO, (m, posto, cifre) => {
    if (m === "%%") return "%";
    const x = valori[posto ? posto - 1 : i++];
    return typeof x === "number" ? new Intl.NumberFormat(locale, { maximumFractionDigits: cifre ? +cifre : 6, useGrouping: m.endsWith("ld") && "auto" }).format(x) : x ?? "";
  });
}
/** Il nucleo scrive minuscoli muscoli e obiettivi, che nel catalogo hanno l'iniziale maiuscola. */
const parola = (a) => { const d = s(a); if (d !== a) return d; const g = a.slice(0, 1).toUpperCase() + a.slice(1), t = s(g); return t === g ? a : t.slice(0, 1).toLowerCase() + t.slice(1); };
export function nucleo(x) {
  if (italiano || !x || ha(voci, x)) return s(x);
  for (const [re, k] of modelli) { const m = re.exec(x); if (m) return f(k, ...m.slice(1).map((p) => p.split(", ").map(parola).join(", "))); }
  return x;
}
/** Il motivo di un cambio di carico: più frasi del nucleo una dopo l'altra, ognuna tradotta per sé. */
export const motivo = (x) => (italiano || !x ? x ?? "" : x.split(/(?<=\.)\s+(?=[A-ZÈ\d])/).map(nucleo).join(" ").replace(/(\d),(\d)/g, "$1.$2"));
export const iniziali = italiano ? ["L", "M", "M", "G", "V", "S", "D"] : ["M", "T", "W", "T", "F", "S", "S"];
