// Un programma di IA finto per le prove della chat e dei documenti: tiene il conto di ciò che è uscito, e risponde quando lo dice la prova.
export function iaFinta(SI, scelte) {
  const novita = [], avviati = [], salvate = {}, x = { avviati, salvate, guasta: false };
  let ultimo = 0, sveglia = () => {};
  const arriva = (...l) => { for (const v of l) novita.push({ n: ++ultimo, v }); sveglia(); x.avvisa?.(); };
  x.risponde = (a, testo = "Va bene.") => { if (a.chiuso) return; a.chiuso = true; arriva({ turno: a.turno, tipo: "pezzo", testo }, { turno: a.turno, tipo: "testo", testo }, { turno: a.turno, tipo: "fine", guasto: null }); };
  x.guasto = (a, tipo) => { a.chiuso = true; arriva({ turno: a.turno, tipo: "fine", guasto: { tipo, testo: "" } }); };
  x.comandi = {
    "assistente.riparti": () => ({ ultimo: 0 }), "assistente.trova": () => ({ claude: true, chatgpt: true, server: true }), "assistente.accesso": () => true, "assistente.versione": () => "2.1.400 (Claude Code)",
    "assistente.modelli": () => [{ id: "g-uno", name: "G uno", efforts: [] }, { id: "g-due", name: "G due", efforts: [] }], "assistente.conversazioni": () => [],
    "assistente.salva": ({ conversazione: c }) => { if (x.guasta) throw new Error("Disco pieno"); salvate[c.id] = c; return {}; }, "assistente.elimina": ({ id }) => { delete salvate[id]; return {}; },
    "assistente.allega": ({ nome, tipo }) => ({ id: nome, name: nome, kind: tipo, stored: nome }),
    "assistente.avvia": (a) => { avviati.push(a); return {}; }, "assistente.ferma": ({ turno }) => { const a = avviati.find((y) => y.turno === turno); if (a && !a.chiuso) { a.chiuso = true; arriva({ turno, tipo: "fine", guasto: { tipo: "stopped", testo: "" } }); } return {}; },
    "assistente.novita": async ({ da, attesa }) => { if (attesa && ultimo <= da) await new Promise((f) => { sveglia = f; setTimeout(f, 50); }); return { ultimo, novita: novita.filter((y) => y.n > da).map((y) => y.v) }; },
    "system.data_version": () => ({ version: 1 }), "settings.get": ({ key }) => ({ key, value: SI[key] ?? null }), "settings.all": () => SI, "privacy.get": () => ({ choices: scelte }),
  };
  return x;
}
/** Le preferenze di questo computer, che la pagina finta da sola non tiene. */
export const conMemoria = () => { const m = new Map(); globalThis.localStorage = { getItem: (k) => m.get(k) ?? null, setItem: (k, v) => m.set(k, String(v)), removeItem: (k) => m.delete(k) }; return m; };
