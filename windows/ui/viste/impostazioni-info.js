// «Fonti e licenze» (apple/App/MoreInfoScreens.swift) e le condizioni da rileggere (DeskTermsAgain in mac/App/Terms.swift).
import { html, useEffect, useState } from "../terze/preact-htm.js";
import { get, sistema } from "../nucleo.js";
import { s, f } from "../lingua.js";
import { Icona, Logo, Tasto } from "../componenti.js";
import { Presenza } from "../movimento.js";
import { Affiancate, Corpo, Etichetta, Lista, NotaImp, Passo, Riga } from "./impostazioni-parti.js";
import { Rimando } from "./impostazioni-ia.js";
import { Condizioni } from "./benvenuto.js";
import { accettazione, quandoAccettata } from "./benvenuto-stato.js";

const DOMANDE = [
  ["Dove sono i miei dati?", "In un archivio su questo dispositivo: WellCraft funziona senza rete e senza account. Escono solo se lo scegli tu: con la sincronizzazione vanno, cifrati, ai tuoi altri dispositivi; con la tua IA accesa, ciò che legge arriva al suo fornitore; con «Cerca alimenti online» esce il testo cercato."],
  ["Come faccio una copia?", "Impostazioni › Importa ed esporta › Esporta tutto: salva i dati in un file .json, o in una cartella se ci sono foto e documenti. Si rimettono con «Importa da un file»."],
  ["Come cancello tutto?", "Impostazioni › Dati sul telefono › Cancella tutto. Chiede due conferme e non si può annullare: esporta prima una copia."],
  ["Le notifiche non arrivano", "Controlla che i promemoria siano accesi e che il sistema consenta le notifiche a WellCraft. Le ore di silenzio spostano le notifiche alla fine della fascia."],
  ["Cosa fa la mia IA con MCP?", "Se lo accendi tu, legge solo le categorie che consenti, modifica solo se consenti anche quello, e ogni azione finisce nel registro. Di base è spento."],
];
export function CondizioniAncora() {
  const [su, set] = useState(false), u = accettazione();
  return html`<section class="imp-condizioni"><h3 class="imp-capo">${s("Condizioni d'uso")}</h3>${u && html`<small>${f("Accettate il %@", quandoAccettata(u))}</small>`}<div><${Tasto} tipo="collega" onClick=${() => set(!su)}>${su ? "Chiudi le condizioni" : "Leggi le condizioni"}<//></div>
    <${Presenza} su=${su} ritmo="apre">${su && html`<div class="imp-condizioni-testo"><${Condizioni} /></div>`}<//></section>`;
}
export function Fonti({ vai, guida }) {
  const [aperte, setAperte] = useState(() => new Set()), [app, setApp] = useState("—"), v = get("system.ping")?.version ?? "—", gira = (i) => { const x = new Set(aperte); if (!x.delete(i)) x.add(i); setAperte(x); };
  // La versione dell'app è quella del pacchetto installato; il nucleo ha la sua.
  useEffect(() => { sistema("plugin:app|version").then((r) => r.ok && setApp(r.data)); }, []);
  return html`<div><${Affiancate}><div><${Lista}><div class="imp-riga"><span class="glifo area-more" style=${{ width: "32px", height: "32px" }}><${Logo} largo=${20} /></span><span class="nome"><b>WellCraft</b><small>${f("Versione %@", app)}</small></span></div><${Riga} icona="gear" titolo="Nucleo di calcolo" dettaglio=${f("Rust, versione %@", v)} /><//>
        <${Etichetta}>Licenza<//><${Lista} piena><b class="imp-capo">Mozilla Public License 2.0 (MPL-2.0)</b><${Corpo}>Il codice di WellCraft è aperto: puoi leggerlo, usarlo e modificarlo. I file che modifichi e distribuisci restano sotto la stessa licenza.<//>
          <${Corpo}>Vale anche per i dati scritti da WellCraft: nomi italiani di alimenti ed esercizi, istruzioni e programmi. I dati di altri restano sotto la loro licenza. Il nome WellCraft e il logo sono riservati.<//><div class="imp-link"><${Rimando} url="https://www.mozilla.org/MPL/2.0/">Leggi il testo della licenza<//></div><//></div>
      <div><${Etichetta}>Fonti dei dati<//><${Lista} piena><${Corpo} pieno>Alimenti: U.S. Department of Agriculture, Agricultural Research Service. FoodData Central, fdc.nal.usda.gov (SR Legacy 2018 e Foundation Foods 2024). Dati di pubblico dominio (CC0). I nomi italiani sono nostri. La banca dati è dentro l'app: la ricerca non usa la rete.<//>
          <${Corpo} pieno>${html`${f("Prodotti con codice a barre: Open Food Facts (openfoodfacts.org), dati dei contributori sotto licenza ODbL. Si consulta solo se accendi «Cerca alimenti online» in %@: esce soltanto il codice o il testo cercato. I prodotti che salvi riportano la fonte. Le schede possono contenere errori.", s("Privacy"))}`}<//>
          <${Corpo} pieno>Valori indicativi, possono contenere errori; non per uso medico.<//><${Corpo} pieno>Esercizi: i fatti di base (nome inglese, muscoli, attrezzo) vengono da free-exercise-db, di pubblico dominio (Unlicense). Nomi italiani, istruzioni e programmi sono scritti da WellCraft.<//>
          <${Corpo} pieno>${html`${s("Salute e misure: solo quelli che inserisci tu, che scegli di leggere da Apple Salute su iPhone o che la tua IA scrive con il tuo permesso. ") + s("I calcoli (per esempio la stima del massimale) sono formule dichiarate nelle schermate.")}`}<//><${Corpo}>WellCraft non è un dispositivo medico e non dà consigli clinici.<//><//></div><//>
    <${Affiancate}><div><${Etichetta}>Librerie di terzi<//><${Lista}><${Riga} icona="doc" titolo="Librerie e licenze" dettaglio="Codice scritto da altri dentro WellCraft" fai=${() => vai("librerie")} /><//></div>
      <div><${Etichetta}>Aiuto<//><${Lista}>${DOMANDE.map(([d, r], i) => { const su = aperte.has(i); return html`<div class="imp-domanda-aiuto" key=${i}><button type="button" aria-expanded=${su} onClick=${() => gira(i)}><b>${s(d)}</b><${Icona} nome=${su ? "down" : "right"} lato=${16} /></button>${su && html`<${Corpo}>${r}<//>`}</div>`; })}<//></div><//>
    <${Lista}><${Riga} icona="flag" titolo="Rivedi il primo avvio" fai=${guida} /><//></div>`;
}
export function Librerie({ indietro }) {
  const [testo, setTesto] = useState(undefined);
  useEffect(() => { fetch(new URL("../licenze.txt", import.meta.url)).then((r) => (r.ok ? r.text() : "")).then(setTesto, () => setTesto("")); }, []);
  return html`<${Passo} titolo="Librerie e licenze" indietro=${indietro}>${testo === "" ? html`<${NotaImp}>L’elenco delle librerie non è in questa versione.<//>` : testo && html`<div class="imp-librerie" tabindex="0" role="group" aria-label=${s("Librerie e licenze")}>${testo.split("======== ").map((p, i) => html`<${Lista} piena key=${i}><p>${p.trim()}</p><//>`)}</div>`}<//>`;
}
