// Pagina di schede (MacGrid e DeskStack in mac/App/MacKit.swift): colonne di pari larghezza riempite dall'alto in basso, in altezza il più pari possibile.
// L'ordine resta quello di lettura e della tastiera: una colonna dopo l'altra. Le schede non cambiano mai posto nella pagina: chi scrive non perde niente.
//   <${Colonne} minimo=${340}>${schede}<//>
import { html, useLayoutEffect, useRef } from "./terze/preact-htm.js";

/** Dove cominciano le colonne: tratti consecutivi [da, a), con il più alto dei tratti il più basso possibile. */
export function dividi(alte, colonne, gap) {
  if (!alte.length) return [];
  const taglia = (limite) => { const fuori = []; let da = 0, h = 0; alte.forEach((x, i) => { if (i > da && h + gap + x > limite) { fuori.push([da, i]); da = i; h = x; } else h += (i > da ? gap : 0) + x; }); return [...fuori, [da, alte.length]]; };
  const limiti = new Set(); alte.forEach((_, i) => { let h = -gap; for (const x of alte.slice(i)) { h += gap + x; limiti.add(h); } });
  const alta = Math.max(...alte), giusto = [...limiti].sort((a, b) => a - b).find((l) => l >= alta && taglia(l).length <= Math.max(1, colonne));
  return giusto === undefined ? [[0, alte.length]] : taglia(giusto);
}
export function Colonne({ minimo = 340, gap = 16, tra = gap, classe = "", children }) {
  const d = useRef(), metti = useRef(), figli = [children].flat(9).filter((x) => x && typeof x === "object");
  metti.current = () => {
    const c = d.current, w = c?.clientWidth; if (!w) return;
    const el = [...c.children]; if (!el.length) { c.style.height = "0px"; return; }
    const misura = (una) => el.map((e) => { e.style.width = una + "px"; return e.offsetHeight; });
    let n = Math.max(1, Math.min(el.length, Math.floor((w + tra) / (minimo + tra)))), una = (w - tra * (n - 1)) / n, alte = misura(una);
    const col = dividi(alte, n, gap);
    if (col.length < n) { una = (w - tra * (col.length - 1)) / col.length; alte = misura(una); }   // se ne servono meno, si allargano
    let alto = 0;
    col.forEach(([da, a], i) => { let y = 0; for (let k = da; k < a; k++) { el[k].style.transform = `translate(${i * (una + tra)}px,${y}px)`; y += alte[k] + gap; } alto = Math.max(alto, y - gap); });
    c.style.height = alto + "px";
  };
  useLayoutEffect(() => { metti.current(); });
  useLayoutEffect(() => { const o = new ResizeObserver(() => metti.current()); o.observe(d.current); return () => o.disconnect(); }, []);
  // Una scheda che cambia altezza per conto suo sposta quelle sotto.
  useLayoutEffect(() => { const o = new ResizeObserver(() => metti.current()); for (const e of d.current.children) o.observe(e); return () => o.disconnect(); }, [figli.length]);
  return html`<div class=${"colonne " + classe} ref=${d}>${figli.map((x, i) => html`<div key=${x.key ?? "n" + i}>${x}</div>`)}</div>`;
}
