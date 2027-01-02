// I giorni delle prove, di calendario come nell'app (ui/formati.js, `sposta`): con 24 ore fisse, al cambio dell'ora se ne salta o se ne ripete uno.
const scritto = (d) => d.toLocaleDateString("sv-SE");
export const oggi = () => scritto(new Date());
export const sposta = (giorno, n) => { const d = new Date(giorno + "T12:00"); d.setDate(d.getDate() + n); return scritto(d); };
