// Una voce del Diario: nuova, da rileggere o da correggere (mac/App/MacPsyche.swift). Respiro e pause hanno il tempo.
import { html, useContext, useEffect, useState } from "../terze/preact-htm.js";
import { scrivi } from "../nucleo.js";
import { s, f } from "../lingua.js";
import { oggi, orologio } from "../formati.js";
import { Icona, Tasto, useNonSalvato } from "../componenti.js";
import { apertura, Pannello } from "../apertura.js";
import { elimina } from "../annulla.js";
import { titoloVoce } from "./diario-parole.js";

export function EditorVoce({ voce: v }) {
  const { gettone, chiudi } = useContext(Pannello), [testo, setTesto] = useState(v.testo), [minuti, setMinuti] = useState(v.minuti || 5), [da, setDa] = useState(null), [ora, setOra] = useState(0);
  const aTempo = !v.voce && (v.kind === "breathing" || v.kind === "pause"), nome = titoloVoce(v), resta = da === null ? 0 : Math.max(0, minuti * 60 - Math.floor((ora - da) / 1000)), puo = da === null && (aTempo || !!testo.trim());
  useNonSalvato(da !== null || testo !== v.testo);
  useEffect(() => { if (da === null) return; const t = setInterval(() => setOra(performance.now()), 250); return () => clearInterval(t); }, [da]);
  const via = () => apertura.indietro(gettone);
  const salva = async (m, completa) => { if ((await scrivi("mind.entries.save", v.voce ? { id: v.voce, body: testo } : { kind: v.kind, date: oggi(), title: v.title, prompt: v.prompt, completed: completa, body: testo, ...(aTempo ? { minutes: m } : {}) })) !== null) chiudi(); };
  return html`<div class="editor-voce area-mind" onKeyDown=${(e) => { if (e.key === "Enter" && (e.ctrlKey || e.metaKey) && puo) { e.preventDefault(); salva(minuti, true); } }}><header><h2>${nome}</h2><${Tasto} tipo="tondo" etichetta="Chiudi" onClick=${via}><${Icona} nome="x" lato=${20} /><//></header>
    ${v.domanda && html`<p class="sub">${s(v.domanda)}</p>`}
    ${aTempo && (da !== null ? html`<div class="tempo-voce"><b class="conta" role="timer" aria-label=${f("Restano %lld minuti e %lld secondi", Math.floor(resta / 60), resta % 60)}>${orologio(resta)}</b><${Tasto} tipo="primario" onClick=${() => salva(resta === 0 ? minuti : Math.round((minuti * 60 - resta) / 60), resta === 0)}>${resta === 0 ? "Fatto, salva" : "Ferma e salva"}<//></div>`
      : html`<div class="tempo-voce"><span aria-live="polite">${f("Durata: %lld %@", minuti, s(minuti === 1 ? "minuto" : "minuti"))}</span><span class="passo"><button type="button" aria-label=${f("%@: meno", s("Durata"))} disabled=${minuti <= 1} onClick=${() => setMinuti(minuti - 1)}>−</button><button type="button" aria-label=${f("%@: più", s("Durata"))} disabled=${minuti >= 60} onClick=${() => setMinuti(minuti + 1)}>+</button></span><${Tasto} tipo="primario" onClick=${() => { const t = performance.now(); setOra(t); setDa(t); }}>Inizia<//></div>`)}
    <label class="testo-voce"><span>${s(aTempo ? "Una nota, se vuoi" : "Testo")}</span><textarea aria-label=${s(aTempo ? "Nota" : "Testo della voce")} value=${testo} onInput=${(e) => setTesto(e.currentTarget.value)} /></label>
    <footer>${v.voce && html`<${Tasto} pericolo onClick=${async () => { if (await elimina("mind.entries.delete", { id: v.voce }, nome)) chiudi(); }}>Elimina<//>`}<span class="spazio" /><${Tasto} onClick=${via}>Annulla<//>${da === null && html`<${Tasto} tipo="primario" disabled=${!puo} onClick=${() => salva(minuti, true)}>${aTempo ? "Segna come fatta" : "Salva"}<//>`}</footer></div>`;
}
