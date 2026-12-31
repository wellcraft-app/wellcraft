// Chiaro, scuro o come il sistema (`appearance.scheme`).
// Con il contrasto elevato decide Windows: un tema chiaro scelto qui lascerebbe icone e figure scure su fondo nero.
const sistemaScuro = matchMedia("(prefers-color-scheme: dark)"), contrasto = matchMedia("(forced-colors: active)");
let scelta = "system";
const metti = () => { document.documentElement.dataset.tema = (contrasto.matches ? sistemaScuro.matches : scelta === "dark" || (scelta !== "light" && sistemaScuro.matches)) ? "scuro" : "chiaro"; };
sistemaScuro.onchange = contrasto.onchange = metti;
export function applicaTema(v) { const forzato = window.__TAURI__ ? null : new URLSearchParams(location.search).get("tema"); v = forzato ?? v ?? "system"; if (v !== scelta || !document.documentElement.dataset.tema) { scelta = v; metti(); } }
