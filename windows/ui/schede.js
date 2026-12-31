// Le parti di Allenamento e di Nutrizione nella testata (DeskTabRow in mac/App/TrainAreas.swift). La fila resta ferma, cambia solo il contenuto.
import { html, useEffect, useLayoutEffect, useRef, useState } from "./terze/preact-htm.js";
import { nav, SCHEDE, PARTI, parteAccesa, inSchede, areaDi } from "./nav.js";
import { get } from "./nucleo.js";
import { useStrato } from "./palco.js";
import { s } from "./lingua.js";
import { Icona, MenuTasto } from "./componenti.js";

export function Schede() {
  const strato = useStrato(), v = strato?.vista ?? nav.vista, d = useRef(), [segno, setSegno] = useState(null), [forma, setForma] = useState(0), serve = inSchede(v), stretto = forma === 2;
  // L'indicatore nasce sulla scheda da cui si arriva e scorre fino a quella aperta.
  const [accesa, setAccesa] = useState(() => (inSchede(strato?.prima) && areaDi(strato.prima) === areaDi(v) ? strato.prima : v));
  useEffect(() => { if (accesa === v) return; const a = requestAnimationFrame(() => requestAnimationFrame(() => setAccesa(v))); return () => cancelAnimationFrame(a); }, [v]);
  const area = areaDi(v), voci = !serve ? [] : SCHEDE[area].filter(([x]) => { const p = PARTI.find((q) => q[3] === x); return !p || parteAccesa(p[0]) || x === v; });
  const aperta = serve && area === "training" && !!get("training.workout.active");
  const firma = voci.map((x) => x[0]).join() + accesa + aperta;
  useLayoutEffect(() => {
    if (!serve) return;
    const guarda = () => { const fila = d.current?.querySelector(".fila-schede"), su = fila?.querySelector(".su"); if (!fila) return; const posto = d.current.clientWidth - (aperta ? 130 : 0) + 1; let k = 0; fila.classList.remove("fitta"); if (fila.scrollWidth > posto) { k = 1; fila.classList.add("fitta"); if (fila.scrollWidth > posto) k = 2; } setForma(k); if (su) setSegno({ left: su.offsetLeft + "px", width: su.offsetWidth + "px" }); };
    guarda(); const o = new ResizeObserver(guarda); o.observe(d.current); return () => o.disconnect();
  }, [firma]);
  if (!serve) return null;
  const nome = s(area === "nutrition" ? "Parti di Nutrizione" : "Parti di Allenamento");
  return html`<div class=${"schede" + (stretto ? " strette" : "")} ref=${d}>
    <div class=${"fila-schede" + (forma ? " fitta" : "")} role="tablist" aria-label=${nome} aria-hidden=${stretto}>${segno && html`<i style=${segno} />`}${voci.map(([x, t]) => html`<button type="button" role="tab" key=${x} class=${x === accesa ? "su" : ""} aria-selected=${x === v} tabindex=${stretto ? -1 : 0} onClick=${() => x !== v && nav.mostra(x)}>${s(t)}</button>`)}</div>
    ${stretto && html`<${MenuTasto} classe="sulla-testata principale" testo=${voci.find((x) => x[0] === v)?.[1]} etichetta=${nome} voci=${voci.map(([x, t]) => ({ testo: t, scelto: x === v, fai: () => nav.mostra(x) }))} />`}
    ${aperta && html`<button type="button" class="sulla-testata principale" title=${s("Torna alla seduta aperta")} onClick=${() => nav.chiedi("resume")}><${Icona} nome="play" lato=${15} /><span>${s("Riprendi")}</span></button>`}</div>`;
}
