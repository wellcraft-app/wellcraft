# Guida per disegnare un gruppo di esercizi

Regola: «devi essere sicuro sempre al 100% che stai mostrando l'esecuzione perfetta al millimetro di ogni esercizio», «non possiamo permetterci di suggerire un'esecuzione sbagliata».
Perciò: **meglio nessuna figura che una figura sbagliata o di un altro esercizio.**

## Cosa produci

Un file `groups/<gruppo>.swift` con `let groupMoves: [Move] = [...]`. Tocca solo quel file. Leggi prima `groups/base.swift` e `Bench.swift` (modelli approvati), poi `Core.swift`, `Rig.swift`, `Tools.swift`, `Rules.swift`.
Se ti serve un attrezzo o un aiuto che manca, scrivilo nel tuo file (`private` o con prefisso del gruppo). Non modificare i file comuni: segnala i difetti nel rapporto.

Assi in cm: Y in alto, la persona guarda +Z, la sua sinistra è +X. `t` va da 0 (inizio) a 1 (fine). Corpo alto circa 175 cm.
`pitch` 0 = in piedi, 90 = busto in avanti (prono), -90 = supino con la testa verso -Z.

## Parametri, non copie

Scrivi funzioni con parametri (presa, attrezzo, inclinazione, un lato, da seduto…) e ricava le varianti. Ogni variante che cambia attrezzo, presa, posizione o numero di lati è una figura a sé, con il suo `id` in inglese minuscolo.

## `covers`

Codici del catalogo (il tuo elenco è in `groups/catalogo/<gruppo>.txt`) che la figura mostra **esattamente**: stesso attrezzo, stessa posizione, stessa presa, stesso movimento. Pause e velocità diverse si possono coprire con la figura di base. Catene ed elastici aggiunti al bilanciere no: l'attrezzo deve vedersi nel disegno. Ogni codice sta in una sola figura.
Ciò che non sai rappresentare in modo corretto resta fuori: elencalo nel rapporto.

## Criteri tecnici (`rules`)

Da 5 a 10 per figura, con limiti presi dalla tecnica riconosciuta, scelti **prima** di vedere la misura. Se una misura è fuori, si corregge la posa, **mai il limite** (a meno che il limite fosse sbagliato: allora scrivi il perché in `note`).
Coprire sempre: posizione di partenza, posizione finale (ampiezza completa), traiettoria dell'attrezzo o contatto col corpo (`touchBar`, `gap`), schiena (`spine`, neutra circa -12…6), gomiti o ginocchia, presa. In piedi con pesi liberi imposta `load` (chili): controlla l'equilibrio. `Pose.balance` lo ottiene.
In `note` la fonte se l'hai letta davvero (ACE, NASM, NSCA…: puoi cercare sul web, senza riprodurre testi), altrimenti «tecnica comune, fonte non letta». Mai inventare fonti.
Controlli automatici già presenti: mani e piedi che arrivano, piede che scivola, attrezzo o avambraccio dentro il corpo, articolazioni oltre il possibile, scatti.

## Disegno

- Inquadratura: fa vedere il muscolo principale e il gesto. Davanti az 30-60, lato 90, dietro 120-150 (o 205-215); el 6-20. Se un attrezzo copre il gesto, cambia az.
- Bilanciere reale: `barbell(..., half: 80, plate: 16, collar: 65.5)`; a terra `plate: 22.5` (centro a 22,5 cm).
- Macchine: disegna solo sedile, schienale, appoggi, leva o rullo e cavo, con geometria plausibile (il perno della leva coincide con l'articolazione che si muove). Niente castelli di dettagli.
- Il corpo deve toccare davvero ciò che lo sostiene, senza affondare più di circa 1,5 cm né galleggiare.
- `frames`: 24-30; `rest`: l'istante più riconoscibile; `loop: true` per corsa e bici.
- Muscoli: `primary`/`secondary` tra petto, addome, schiena, spalle, bicipiti, tricipiti, quadricipiti, femorali, glutei, polpacci.

## Ciclo di lavoro

1. `scripts/figure/studio.sh <gruppo> <SCRATCH>/<gruppo> --misure` finché «controlli: nessun errore».
2. `... <SCRATCH>/<gruppo> [id,id] --bozza` e **guarda ogni striscia** `<id>-chiaro.png` (strumento Read; più strisce insieme con `ffmpeg ... vstack`). Domanda da farsi: un istruttore qualificato la approverebbe? Correggi braccia innaturali, corpi che si attraversano, attrezzi sospesi, linee confuse.
3. Ripeti. Prima gli esercizi più comuni, poi quelli di nicchia.

Disco: usa sempre la stessa cartella di uscita (si sovrascrive), niente `--film`, niente copie; alla fine non lasciare file tuoi oltre alle strisce finali. Mai `rm -rf`. Non fare commit, non cambiare ramo, non toccare altri file.

**Inquadratura:** mai di lato puro (az 90, el 0): gli arti si coprono e i contorni si sovrappongono. Usare tre quarti (az 55–75, el 8–17) salvo motivo preciso.
