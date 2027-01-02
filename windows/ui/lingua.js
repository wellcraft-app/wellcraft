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
/** Vale dalla riapertura della pagina, come sul Mac. Dove si può star scrivendo si passa da `chiusura.cambiaLingua`. */
export function scegliLingua(v) { if (v === "system") localStorage.removeItem("lingua"); else localStorage.setItem("lingua", v); location.reload(); }

// «Annulla» che rimette com'era ha due voci sue (in inglese «Undo», non «Cancel»): il testo di partenza c'è anche senza catalogo.
let voci = { "undo.action": "Annulla", "undo.done": "Annullato" }, nomi = {}, modelli = [];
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
/** Un muscolo, un tipo, un reparto: qui «Altro» è una voce, non il menu «Altro», che in inglese è «More» (L10n.kind). */
export const specie = (x) => (x === "Altro" && !italiano ? "Other" : s(x));
/** Elenco di muscoli separato da virgole: si traduce voce per voce. */
export const elenco = (x) => (x ?? "").split(", ").map(specie).join(", ");

const plurali = new Intl.PluralRules(locale);
const SEGNO = /\[([^[\]|]*)\|([^[\]|]*)\]|%(?:(\d+)\$)?(?:lld|ld|d|@|(?:\.(\d+))?l?f)|%%/g;
/** Il numero che decide fra plurale e singolare: anche già scritto come testo («1»); un intervallo («8–10») è plurale. */
const conto = (x) => (typeof x === "number" ? x : /^\s*1\s*$/.test(x ?? "") ? 1 : 2);
/** «[alimenti|alimento]» segue il numero che lo precede; in testa alla frase, il primo che viene. I segni li mette strumenti/lingue.py (SINGOLARI). */
export function f(chiave, ...valori) {
  let v = ha(voci, chiave) ? voci[chiave] : chiave;
  const primo = valori.find((x) => typeof x === "number") ?? conto(valori[0]);
  if (typeof v !== "string") v = v[plurali.select(primo)] ?? v.other;
  let i = 0, ultimo = primo;
  return v.replace(SEGNO, (m, tanti, uno, posto, cifre) => {
    if (uno !== undefined) return plurali.select(ultimo) === "one" ? uno : tanti;
    if (m === "%%") return "%";
    const x = valori[posto ? posto - 1 : i++]; ultimo = conto(x);
    return typeof x === "number" ? new Intl.NumberFormat(locale, { maximumFractionDigits: cifre ? +cifre : 6, useGrouping: m.endsWith("ld") && "auto" }).format(x) : x ?? "";
  });
}
/** Il nucleo scrive minuscoli muscoli e obiettivi, che nel catalogo hanno l'iniziale maiuscola. */
const parola = (a) => { const d = specie(a); if (d !== a) return d; const g = a.slice(0, 1).toUpperCase() + a.slice(1), t = specie(g); return t === g ? a : t.slice(0, 1).toLowerCase() + t.slice(1); };
export function nucleo(x) {
  if (italiano || !x || ha(voci, x)) return s(x);
  for (const [re, k] of modelli) { const m = re.exec(x); if (m) return f(k, ...m.slice(1).map((p) => p.split(", ").map(parola).join(", "))); }
  return x;
}
/** Il motivo di un cambio di carico: più frasi del nucleo una dopo l'altra, ognuna tradotta per sé. */
export const motivo = (x) => (italiano || !x ? x ?? "" : x.split(/(?<=\.)\s+(?=[A-ZÈ\d])/).map(nucleo).join(" ").replace(/(\d),(\d)/g, "$1.$2"));
export const iniziali = italiano ? ["L", "M", "M", "G", "V", "S", "D"] : ["M", "T", "W", "T", "F", "S", "S"];
