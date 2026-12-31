// I file rimasti dopo «Cancella tutto» si dicono, e si può riprovare (ui/resti.js).
import { test } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
let restano = ["Salute/Documenti"]; const p = pagina({ "archivio.resti": () => ({ restano }) });
const N = await import("../../ui/nucleo.js"), { controllaResti } = await import("../../ui/resti.js");
test("finché resta qualcosa lo si dice; quando non resta niente non si dice niente", async () => {
  assert.equal(await controllaResti(), false); assert.equal(N.stato.errore.code, "files");
  const { riprova } = N.stato.errore; N.mostraErrore(null); restano = []; assert.equal(await riprova(), true); assert.equal(N.stato.errore, null); assert.equal(p.quante("archivio.resti"), 2);
});
