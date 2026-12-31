// Una scrittura che aspetta una pausa di chi scrive, e che non si perde: `subito()` manda ciò che è in sospeso, anche chiudendo o cambiando voce.
export function rimandata(scrive, ms) {
  let attesa = null, valore, corso = Promise.resolve(true);
  const subito = () => { if (attesa !== null) { clearTimeout(attesa); attesa = null; corso = corso.then(() => scrive(valore)); } return corso; };
  return { metti(x) { valore = x; clearTimeout(attesa); attesa = setTimeout(subito, ms); }, subito, lascia() { clearTimeout(attesa); attesa = null; } };
}
