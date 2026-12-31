// Messaggi per chi usa un lettore di schermo.
let nodo;
export function annuncia(testo) {
  if (!nodo) { nodo = document.createElement("div"); nodo.className = "solo-voce"; nodo.setAttribute("aria-live", "polite"); document.body.append(nodo); }
  nodo.textContent = ""; setTimeout(() => { nodo.textContent = testo; }, 30);
}
