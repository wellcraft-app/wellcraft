// Pesistica, schede, esercizi e seduta. Ogni pagina sta in un file suo; qui l'elenco.
//   PAGINE = { nomeVista: Componente } (i nomi sono quelli di nav.js) · EXTRA = riquadri da aggiungere a Oggi
import { html, useState } from "../terze/preact-htm.js";
import { get } from "../nucleo.js";
import { oggi } from "../formati.js";
import { riquadro } from "../griglia.js";
import { parteAccesa } from "../nav.js";
import { Apribile } from "../componenti.js";
import { Forza, Muscoli, FoglioMuscoli, Esercizi, SettimanaForza, Palestra } from "./pesistica-forza.js";
import { TuttiGliEsercizi } from "./pesistica-esercizi.js";
import { Libreria } from "./pesistica-libreria.js";
import { Programmi } from "./schede.js";
import { Seduta } from "./seduta.js";
import { FoglioPeso, FoglioPalestra } from "./pesistica-comune.js";

export const PAGINE = { trainStrength: Forza, trainExercises: TuttiGliEsercizi, trainLibrary: Libreria, trainPrograms: Programmi, trainWorkout: Seduta };

/** Un riquadro di Pesistica messo in Oggi: il suo dettaglio si apre lì. */
function Ospite({ titolo, disegna, pannello }) {
  const [su, set] = useState(null), chiudi = () => set(null);
  return html`<${Apribile} aperto=${su} titolo=${titolo} chiudi=${chiudi} pannello=${(x) => pannello(x, chiudi)}>${disegna(set)}<//>`;
}
const forza = () => parteAccesa("strength"), voce = (id, nome, che, misure, start, disegna) => ({ id, nome, che, area: "training", se: forza, riquadro: riquadro(id, misure, { extra: true, ...(start ? { start } : {}) }), disegna });
export const EXTRA = [
  voce("train.muscoli", "Muscoli allenati", "Le serie di ogni muscolo in questa settimana.", ["tall", "large"], null, (c) => html`<${Ospite} titolo="Muscoli allenati" disegna=${(apri) => html`<${Muscoli} c=${c} tutto=${() => apri(true)} />`} pannello=${(x, chiudi) => html`<${FoglioMuscoli} chiudi=${chiudi} />`} />`),
  voce("train.esercizi", "I tuoi esercizi", "Il carico negli esercizi che fai di più.", ["tall", "large"], "large", (c) => html`<${Ospite} titolo="I tuoi esercizi" disegna=${(apri) => html`<${Esercizi} c=${c} peso=${apri} />`} pannello=${(x, chiudi) => html`<${FoglioPeso} esercizio=${x} chiudi=${chiudi} />`} />`),
  voce("train.forza", "Settimana di forza", "Sedute, tempo e volume della settimana.", ["small"], null, () => html`<${SettimanaForza} sett=${get("training.history.week", { date: oggi() })} />`),
  voce("train.palestra", "La mia palestra", "Attrezzi, dischi e recupero di base.", ["small"], null, () => html`<${Ospite} titolo="La mia palestra" disegna=${(apri) => html`<${Palestra} apri=${() => apri(true)} />`} pannello=${(x, chiudi) => html`<${FoglioPalestra} chiudi=${chiudi} />`} />`),
];
