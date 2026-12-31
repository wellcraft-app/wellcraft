// I riquadri delle altre pagine che si possono aggiungere a Oggi (mac/App/MacTodayCatalog.swift). Ogni pagina, quando è pronta, porta qui i suoi.
//   { id, nome, che, area, riquadro: riquadro(id, misure, { extra: true }), disegna(cella, anteprima) }
export const REGISTRO = [];
import { aree } from "../nav.js";
export const extra = () => { const a = aree(); return REGISTRO.filter((x) => a.includes(x.area) && (!x.se || x.se())); };
export const Extra = ({ id, c, anteprima }) => REGISTRO.find((x) => x.id === id)?.disegna(c, anteprima) ?? null;
