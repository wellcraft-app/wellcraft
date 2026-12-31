// Il passaggio da una pagina all'altra (DeskStage in mac/App/DeskMotion.swift): dissolvenza sola. Ciò che le due pagine hanno uguale e nello stesso punto resta fermo;
// fascia a colori e fondo della nota sono uno solo, sotto alle pagine, e passano da una misura all'altra.
import { html, createContext, useContext, useLayoutEffect, useReducer, useRef } from "./terze/preact-htm.js";
import { anima, tempo } from "./movimento.js";
import { areaDi } from "./nav.js";

/** La pagina di cui si fa parte: { vista, viva, prima }. */
export const Strato = createContext(null);
export const useStrato = () => useContext(Strato);

const PEZZI = ".testata .titolo, .testata .comandi > *, .testata .vassoio, .testata .nota-veloce, .testata .schede, .corpo";
const nome = (e) => (e.classList.contains("schede") ? "schede" : e.className + "|" + e.textContent);
let conta = 0;
export function Palco({ vista, pagine }) {
  const strati = useRef([{ k: conta, vista, viva: true, prima: null }]), d = useRef(), fascia = useRef(), nota = useRef(), [, ridisegna] = useReducer((x) => x + 1, 0);
  const l = strati.current;
  if (l.at(-1).vista !== vista) { const prima = l.at(-1).vista; l.forEach((x) => { x.viva = false; }); l.push({ k: ++conta, vista, viva: true, prima, nuova: true }); if (l.length > 4) l.splice(0, l.length - 4); }
  useLayoutEffect(() => {
    const mia = l.at(-1); if (!mia.nuova) return;
    mia.nuova = false;
    const nodo = (x) => d.current.querySelector(`[data-strato="${x.k}"]`), qui = d.current.getBoundingClientRect(), nuova = nodo(mia), altre = l.slice(0, -1).map(nodo).filter(Boolean);
    if (tempo("swap") === 0 || !altre.length) { strati.current = [mia]; ridisegna(); return; }
    const stesso = (a, b) => ["left", "top", "width"].every((k) => Math.abs(a[k] - b[k]) < 0.6), pezzi = [...nuova.querySelectorAll(PEZZI)], vecchia = altre.at(-1), suoi = [...vecchia.querySelectorAll(PEZZI)], fermi = new Set();
    for (const p of pezzi) { const u = suoi.find((x) => nome(x) === nome(p) && !p.matches(".corpo") && stesso(x.getBoundingClientRect(), p.getBoundingClientRect())); if (u) { fermi.add(p); fermi.add(u); } }
    // Esce nel primo terzo, entra dopo: i testi delle due pagine non si mescolano.
    for (const p of pezzi) if (!fermi.has(p)) anima(p, [{ opacity: 0 }, { opacity: 0, offset: 0.3 }, { opacity: 1, offset: 0.9 }, { opacity: 1 }], "swap");
    for (const v of altre) for (const p of v.querySelectorAll(PEZZI)) {
      if (fermi.has(p)) { p.style.opacity = 0; continue; }
      const o = +getComputedStyle(p).opacity; p.getAnimations().forEach((a) => a.cancel()); anima(p, [{ opacity: o }, { opacity: 0, offset: 1 / 3 }, { opacity: 0 }], "swap", { resta: true });
    }
    const fine = (n) => (n.querySelector(".testata")?.getBoundingClientRect().bottom ?? qui.top) - qui.top, f = fascia.current, inMoto = d.current.classList.contains("muove"), da = inMoto ? f.getBoundingClientRect().height : fine(vecchia);
    const tinte = [...f.children], sopra = tinte.at(-1);
    f.getAnimations().forEach((a) => a.cancel()); f.style.height = fine(nuova) + "px"; d.current.classList.add("muove");
    anima(f, [{ height: Math.max(0, da) + "px" }, { height: fine(nuova) + "px" }], "swap"); anima(sopra, [{ opacity: 0 }, { opacity: 1 }], "swap");
    const r1 = nuova.querySelector(".campo-nota")?.getBoundingClientRect(), r0 = vecchia.querySelector(".campo-nota")?.getBoundingClientRect(), t = nota.current, posto = (r) => ({ transform: `translate(${r.left - qui.left}px,${r.top - qui.top}px)`, width: r.width + "px", height: r.height + "px" });
    t.hidden = !r1 && !r0;
    if (r1 && r0 && Math.abs(r1.top - r0.top) < 40) { Object.assign(t.style, posto(r1)); anima(t, [{ ...posto(r0), opacity: 1 }, { ...posto(r1), opacity: 1 }], "swap"); }
    else if (r1 || r0) { Object.assign(t.style, posto(r1 ?? r0)); anima(t, [{ opacity: r1 ? 0 : 1 }, { opacity: r1 ? 1 : 0 }], "swap", { resta: !r1 }); }
    setTimeout(() => { if (strati.current.at(-1) !== mia) return; strati.current = [mia]; d.current?.classList.remove("muove"); t.getAnimations().forEach((a) => a.cancel()); ridisegna(); }, tempo("swap") + 150);
  }, [vista]);
  return html`<div class="palco" ref=${d}><div class="fascia-comune" ref=${fascia} aria-hidden="true">${l.map((x) => html`<i key=${x.k} class=${"fascia-" + areaDi(x.vista)} />`)}</div><div class="nota-comune" ref=${nota} hidden aria-hidden="true" />
    ${l.map((x) => { const Pagina = pagine[x.vista]; return html`<div class="strato" key=${x.k} data-strato=${x.k} inert=${!x.viva}><${Strato.Provider} value=${x}><${Pagina} /><//></div>`; })}</div>`;
}
