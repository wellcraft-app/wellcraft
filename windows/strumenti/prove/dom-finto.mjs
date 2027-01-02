// Una pagina minima per provare le viste vere senza browser: quanto basta a Preact per disegnare, e ai gesti per arrivare ai loro comandi.
//   const p = pagina({ comando: (args) => dati });  p.mostra(html`…`);  await p.quieto();  p.trova("nome accessibile")
/** I blocchi fra finestre: WebView2 li ha, Node solo dalla 24. Dove mancano, una coda per nome, così la prova guarda l'app e non la versione di Node. */
const code = new Map(), blocchi = { request: (nome, a, b) => {
  const fai = b ?? a; if (b && a.ifAvailable && code.has(nome)) return Promise.resolve(fai(null));
  const io = (code.get(nome) ?? Promise.resolve()).then(() => fai({ name: nome })), dopo = io.catch(() => {}).then(() => { if (code.get(nome) === dopo) code.delete(nome); }); code.set(nome, dopo); return io;
} };
export function pagina(nucleo) {
  const niente = () => {};
  if (!globalThis.navigator?.locks) Object.defineProperty(globalThis.navigator, "locks", { value: blocchi, configurable: true });
  class Nodo {
    constructor(nome, testo) { Object.assign(this, { nodeName: nome, localName: nome, nodeType: testo === undefined ? 1 : 3, childNodes: [], attributes: [], attr: {}, ascolta: {}, parentNode: null, dataset: {}, clientHeight: 600, classList: { toggle: niente, add: niente, remove: niente, contains: () => false } }); if (testo !== undefined) this.data = testo; else if (["input", "textarea", "select"].includes(nome)) Object.assign(this, { value: "", checked: false, disabled: false }); if (testo === undefined) this.style = { setProperty: niente, cssText: "" }; }
    get ownerDocument() { return document; } get firstChild() { return this.childNodes[0] ?? null; } get lastChild() { return this.childNodes.at(-1) ?? null; } get nextSibling() { const l = this.parentNode?.childNodes ?? []; return l[l.indexOf(this) + 1] ?? null; } get parentElement() { return this.parentNode; } get isConnected() { return true; } get children() { return this.childNodes.filter((x) => x.nodeType === 1); }
    insertBefore(n, r) { n.parentNode?.removeChild(n); const i = r ? this.childNodes.indexOf(r) : -1; this.childNodes.splice(i < 0 ? this.childNodes.length : i, 0, n); n.parentNode = this; return n; }
    appendChild(n) { return this.insertBefore(n, null); } append(...l) { l.forEach((n) => this.appendChild(n)); } removeChild(n) { this.childNodes = this.childNodes.filter((x) => x !== n); n.parentNode = null; return n; } remove() { this.parentNode?.removeChild(this); }
    setAttribute(k, v) { this.attr[k] = String(v); } removeAttribute(k) { delete this.attr[k]; } getAttribute(k) { return this.attr[k] ?? null; } hasAttribute(k) { return k in this.attr; }
    addEventListener(t, f) { this.ascolta[t] = f; } removeEventListener(t) { delete this.ascolta[t]; }
    querySelector() { return null; } querySelectorAll() { return []; } closest() { return null; } matches() { return false; } contains(n) { for (; n; n = n.parentNode) if (n === this) return true; return false; }
    getBoundingClientRect() { return { x: 0, y: 0, top: 0, left: 0, right: 900, bottom: 600, width: 900, height: 600 }; } animate() { return { finished: Promise.resolve(), cancel: niente, play: niente, addEventListener: niente }; } getAnimations() { return []; }
    focus() {} blur() {} select() {} scrollIntoView() {} scrollTo() {} showModal() { this.open = true; } close() { this.open = false; }
    get textContent() { return this.nodeType === 3 ? this.data : this.childNodes.map((x) => x.textContent).join(""); } set textContent(v) { this.childNodes = []; }
    get tutti() { return [this, ...this.childNodes.flatMap((x) => x.tutti)]; }
    /** Un gesto: `n.gesto("click")`, `n.scrive("testo")`. Come nel browser, un comando spento non risponde. */
    gesto(tipo, altro = {}) { if ((this.disabled || this.attr.disabled !== undefined) && tipo === "click") return; const e = { type: tipo, target: this, currentTarget: this, preventDefault: niente, stopPropagation: niente, ...altro }; return this.ascolta[tipo]?.call(this, e); }
    scrive(v) { this.value = v; return this.gesto("input"); }
  }
  // Preact guarda se il gesto esiste sull'elemento per scriverne il nome in minuscolo.
  for (const g of ["click", "input", "change", "keydown", "keyup", "focus", "blur", "submit", "pointerdown", "pointerup", "pointermove", "pointerenter", "contextmenu"]) Nodo.prototype["on" + g] = null;
  const radice = new Nodo("div"), chiamate = [];
  const document = { createElement: (n) => new Nodo(n), createElementNS: (_, n) => new Nodo(n), createTextNode: (t) => new Nodo("#text", String(t)), addEventListener: niente, removeEventListener: niente, querySelector: () => null, querySelectorAll: () => [], documentElement: new Nodo("html"), body: new Nodo("body"), activeElement: null, hidden: false };
  Object.assign(globalThis, { window: globalThis, document, location: { search: "", hash: "" }, addEventListener: niente, removeEventListener: niente, matchMedia: () => ({ matches: false, addEventListener: niente }), localStorage: { getItem: () => null, setItem: niente, removeItem: niente }, requestAnimationFrame: (f) => setTimeout(() => f(performance.now()), 0), cancelAnimationFrame: clearTimeout, CSS: { supports: () => true }, getComputedStyle: () => ({ getPropertyValue: () => "" }),
    ResizeObserver: class { constructor(f) { this.f = f; } observe() { this.f([{ contentRect: { width: 1200, height: 700 } }]); } disconnect() {} }, IntersectionObserver: class { observe() {} disconnect() {} }, MutationObserver: class { observe() {} disconnect() {} } });
  globalThis.fetch = async (_, { body }) => {
    const { cmd, args } = JSON.parse(body); chiamate.push({ cmd, args });
    let r; try { r = { ok: true, data: (await nucleo[cmd]?.(args)) ?? null }; } catch (e) { r = { ok: false, error: { code: e.code ?? "store", message: e.message } }; }
    return { json: async () => JSON.parse(JSON.stringify(r)) };
  };
  return {
    radice, chiamate, quieto: (ms = 60) => new Promise((f) => setTimeout(f, ms)), quante: (cmd) => chiamate.filter((c) => c.cmd === cmd).length,
    /** Il comando o campo con quel nome accessibile, titolo o testo. */
    trova: (nome, dove = radice) => dove.tutti.find((n) => n.nodeType === 1 && ["button", "input", "textarea", "select", "form"].includes(n.nodeName) && [n.attr["aria-label"], n.attr.title, n.title, n.textContent.trim()].includes(nome)),
  };
}
/** Lo stato di `training.state`, come nel nucleo. */
export const statoFinto = (v = {}) => ({ v, "training.state.get": ({ key }) => ({ key, value: v[key] ?? null }), "training.state.set": ({ key, value }) => { v[key] = value; return {}; }, "training.state.clear": ({ key }) => { delete v[key]; return {}; } });
export const lento = (ms) => new Promise((f) => setTimeout(f, ms));
