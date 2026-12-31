// La pagina di ogni vista. Quelle non ancora portate lo dicono: non mostrano dati finti e non perdono niente.
import { html } from "./terze/preact-htm.js";
import { sospese } from "./nucleo.js";
import { VISTE, titoloDi, ritorno, inSchede, areaDi } from "./nav.js";
import { Pagina } from "./bacheca.js";
import { Vuoto } from "./componenti.js";
import { REGISTRO } from "./viste/oggi-extra.js";
import { Oggi } from "./viste/oggi.js";
import * as nutrizione from "./viste/nutrizione.js";
import * as attivita from "./viste/attivita.js";
import * as pesistica from "./viste/pesistica.js";
import * as salute from "./viste/salute.js";
import * as diario from "./viste/diario.js";
import * as impostazioni from "./viste/impostazioni.js";

const manca = (v) => () => html`<${Pagina} area=${areaDi(v)} titolo=${titoloDi(v)} indietro=${ritorno(v)} luogo=${inSchede(v) ? areaDi(v) : null}><${Vuoto}>Questa pagina non è ancora in WellCraft per Windows.<//><//>`;
export const PAGINE = Object.fromEntries(Object.keys(VISTE).map((v) => [v, manca(v)]));
Object.assign(PAGINE, { todayDay: Oggi }, nutrizione.PAGINE, attivita.PAGINE, pesistica.PAGINE, salute.PAGINE, diario.PAGINE, impostazioni.PAGINE);
REGISTRO.push(...nutrizione.EXTRA, ...attivita.EXTRA, ...pesistica.EXTRA, ...salute.EXTRA, ...diario.EXTRA, ...impostazioni.EXTRA);
// Una seduta si avvia solo se c'è la pagina per seguirla e chiuderla.
if (!pesistica.PAGINE.trainWorkout) sospese.add("training.workout.start");
