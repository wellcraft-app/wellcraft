// La mappa sotto il percorso di una corsa, quando la persona l'accende: MapLibre (incluso, in terze/) disegna, i riquadri arrivano dal nucleo (ponte/src/mappa.rs).
// La pagina non esce in rete. Lo stile è nostro, con i colori dell'app; i nomi si scrivono con Inter: nessun carattere e nessun simbolo da fuori.
import { calcola } from "./nucleo.js";
import { lingua } from "./lingua.js";

let pronta;
/** Un megabyte e mezzo: si legge solo la prima volta che una mappa si vede. */
const libreria = () => (pronta ??= import("./terze/maplibre-gl.js").then((M) => {
  M.setWorkerUrl(new URL("./terze/maplibre-gl-worker.js", import.meta.url).href);
  M.addProtocol("riquadro", async ({ url }) => {
    const [z, x, y] = url.split("//")[1].split("/").map(Number), r = await calcola("mappa.riquadro", { z, x, y });
    if (!r.ok) throw Error(r.error.code);
    return { data: Uint8Array.from(atob(r.data.dati), (c) => c.charCodeAt(0)).buffer };
  });
  return M;
}).catch((e) => { pronta = null; throw e; }));

const CHIARO = { terra: "#F1F0EB", verde: "#D5E5C6", case: "#E1DED6", acqua: "#A9CBE3", strada: "#FFFFFF", bordo: "#CFCBC1", sentiero: "#B3A78F", ferro: "#B8B5AE", confine: "#A8A4B4", nome: "#4A4F58", alone: "#F8F7F3", nomeAcqua: "#35607F" };
const SCURO = { terra: "#1B1F25", verde: "#22332A", case: "#282D35", acqua: "#1D3A4F", strada: "#3E4550", bordo: "#15181D", sentiero: "#5A5F55", ferro: "#4B515B", confine: "#5B6070", nome: "#C9D0DA", alone: "#1B1F25", nomeAcqua: "#8DB9D8" };

function stile(scuro) {
  const c = scuro ? SCURO : CHIARO, largo = (...v) => ["interpolate", ["exponential", 1.5], ["zoom"], ...v], nome = ["coalesce", ["get", "name:" + lingua], ["get", "name"]];
  const strato = (id, type, sorgente, paint, altro = {}) => ({ id, type, source: "terra", "source-layer": sorgente, paint, ...altro }), linea = { layout: { "line-cap": "round", "line-join": "round" } };
  const scritta = (id, sorgente, size, colore, altro) => strato(id, "symbol", sorgente, { "text-color": colore, "text-halo-color": c.alone, "text-halo-width": 1.4 }, { ...altro, layout: { "text-field": nome, "text-font": ["Inter"], "text-size": size, "text-max-width": 8, ...altro?.layout } });
  const grandi = ["motorway", "trunk", "primary"], medie = ["secondary", "tertiary"], piccole = ["minor", "service", "busway"], in_ = (l) => ["in", ["get", "class"], ["literal", l]];
  const strade = [["piccole", piccole, 12, largo(12, 0.5, 15, 3, 18, 14)], ["medie", medie, 9, largo(9, 0.6, 14, 4, 18, 20)], ["grandi", grandi, 5, largo(5, 0.6, 12, 3, 14, 5.5, 18, 26)]];
  return { version: 8, sources: { terra: { type: "vector", tiles: ["riquadro://{z}/{x}/{y}"], maxzoom: 14 } }, layers: [
    { id: "fondo", type: "background", paint: { "background-color": c.terra } },
    strato("verde", "fill", "landcover", { "fill-color": c.verde, "fill-opacity": 0.75 }, { filter: in_(["wood", "grass", "wetland"]) }), strato("prati", "fill", "landuse", { "fill-color": c.verde, "fill-opacity": 0.75 }, { filter: in_(["pitch", "track", "cemetery", "stadium"]) }), strato("parchi", "fill", "park", { "fill-color": c.verde, "fill-opacity": 0.5 }),
    strato("acqua", "fill", "water", { "fill-color": c.acqua }), strato("fiumi", "line", "waterway", { "line-color": c.acqua, "line-width": largo(10, 0.8, 18, 8) }),
    strato("case", "fill", "building", { "fill-color": c.case }, { minzoom: 14 }), strato("confini", "line", "boundary", { "line-color": c.confine, "line-dasharray": [3, 2], "line-width": 1 }, { filter: ["<=", ["get", "admin_level"], 4] }),
    strato("sentieri", "line", "transportation", { "line-color": c.sentiero, "line-width": largo(13, 0.7, 18, 3), "line-dasharray": [2, 1.4] }, { minzoom: 13, filter: in_(["path", "track"]) }), strato("ferrovie", "line", "transportation", { "line-color": c.ferro, "line-width": largo(10, 0.6, 18, 3) }, { filter: in_(["rail", "transit"]) }),
    ...strade.map(([id, l, da, w]) => strato("bordo-" + id, "line", "transportation", { "line-color": c.bordo, "line-width": 1, "line-gap-width": w }, { minzoom: Math.max(da, 11), filter: in_(l), ...linea })), ...strade.map(([id, l, da, w]) => strato(id, "line", "transportation", { "line-color": c.strada, "line-width": w }, { minzoom: da, filter: in_(l), ...linea })),
    scritta("nomi-acqua", "water_name", 12, c.nomeAcqua), scritta("vie", "transportation_name", ["interpolate", ["linear"], ["zoom"], 13, 11, 18, 14], c.nome, { minzoom: 13, layout: { "symbol-placement": "line", "text-max-width": 99 } }), scritta("parchi-nomi", "park", 11, c.nome, { minzoom: 13 }),
    scritta("luoghi", "place", ["interpolate", ["linear"], ["zoom"], 5, 11, 14, 15], c.nome, { filter: in_(["city", "town", "village", "suburb", "neighbourhood", "quarter", "hamlet"]), layout: { "symbol-sort-key": ["coalesce", ["get", "rank"], 99] } }),
  ] };
}

/** Disegna la mappa in `dove`, con i tratti [[lat, lon], …] nel colore dell'area. `guasta()` se non si può: resta la forma. */
export async function apriMappa(dove, tratti, { scuro, colore, guasta }) {
  try {
    const M = await libreria(); if (!dove.isConnected) return null;
    const punti = tratti.map((t) => t.map(([a, o]) => [o, a])), tutti = punti.flat(), lo = tutti.map((p) => p[0]), la = tutti.map((p) => p[1]), bordi = [[Math.min(...lo), Math.min(...la)], [Math.max(...lo), Math.max(...la)]];
    const m = new M.Map({ container: dove, style: stile(scuro), bounds: bordi, fitBoundsOptions: { padding: 28, maxZoom: 16 }, maxZoom: 18, attributionControl: false, dragRotate: false, pitchWithRotate: false, touchPitch: false, renderWorldCopies: false, fadeDuration: 0, localIdeographFontFamily: false });
    m.touchZoomRotate.disableRotation(); m.keyboard.disableRotation();
    let vista = false; m.on("sourcedata", (e) => { if (e.tile) vista = true; }); m.on("error", (e) => { if (!vista) guasta(); else console.warn("mappa", e.error?.message); });
    m.on("load", () => { m.addSource("corsa", { type: "geojson", data: { type: "MultiLineString", coordinates: punti } }); m.addLayer({ id: "corsa", type: "line", source: "corsa", paint: { "line-color": colore, "line-width": 4 }, layout: { "line-cap": "round", "line-join": "round" } }); });
    return { piu: () => m.zoomIn(), meno: () => m.zoomOut(), tutta: () => m.fitBounds(bordi, { padding: 28, maxZoom: 16 }), via: () => m.remove() };
  } catch (e) { console.warn("mappa", e?.message); guasta(); return null; }
}
