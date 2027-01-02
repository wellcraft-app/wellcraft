// «Chiudere senza salvare?»: compare solo se, chiudendo la finestra, ciò che si stava scrivendo non si è salvato, o solo la persona può salvarlo.
import { html, useEffect } from "./terze/preact-htm.js";
import { s } from "./lingua.js";
import { Foglio, Tasto } from "./componenti.js";
import { chiusura } from "./chiusura.js";

export function DomandaChiusura() {
  useEffect(() => { chiusura.mostrata = true; return () => { chiusura.mostrata = false; }; }, []);
  const d = chiusura.domanda; if (!d) return null;
  return html`<${Foglio} titolo=${d.lingua ? "Cambiare lingua senza salvare?" : "Chiudere senza salvare?"} nuda chiudi=${() => chiusura.resta()}><p>${s(d.lingua ? "Ciò che hai appena scritto non è ancora salvato. Se cambi lingua adesso, si perde." : "Ciò che hai appena scritto non è ancora salvato. Se chiudi adesso, si perde.")}</p>${d.perche.map((t) => html`<p class="sub nota-piccola">${s(t)}</p>`)}
    <footer class="comandi"><${Tasto} tipo=${d.riprova ? "normale" : "primario"} autofocus=${!d.riprova} onClick=${() => chiusura.resta()}>Annulla<//><${Tasto} pericolo onClick=${() => chiusura.esci()}>${d.lingua ? "Cambia senza salvare" : "Chiudi senza salvare"}<//>${d.riprova && html`<${Tasto} tipo="primario" autofocus onClick=${() => chiusura.riprova()}>Riprova<//>`}</footer><//>`;
}
