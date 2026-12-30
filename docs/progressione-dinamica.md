# Ordine esercizi e progressione dinamica

## Trascinare gli esercizi

- **Seduta in corso (iPhone):** pill «Ordine esercizi» → foglio con maniglia di
  trascinamento (`List.onMove`), azioni VoiceOver «Sposta prima/dopo», annulla
  all'ordine di apertura. L'ordine completo si scrive nel nucleo solo al rilascio:
  `training.workout.reorder_exercises {workout_id, exercise_ids, preview?}`.
- **Scheda (editor iPhone):** trascinare la card dell'esercizio nella bozza
  (drag & drop), azioni VoiceOver sposta prima/dopo; si salva col documento,
  come il resto dell'editor. Via nucleo/MCP esiste anche
  `training.programs.reorder_exercises {program_day_id, program_exercise_ids, preview?}`
  (id di riga: i duplicati restano distinti, gli extras settimane/serie/note
  seguono la riga).
- **Regole del nucleo (mai fidarsi della UI):** insieme esatto degli id o errore
  `stale`; transazione; si aggiornano solo le posizioni cambiate (sync); serie
  fatte intatte; una **superserie si muove come blocco** con lo stesso ordine
  interno — per separarla si scioglie prima, errore in parole altrimenti.
  Idempotente: riordinare nell'ordine attuale non scrive nulla.
- **Desk (seduta attiva):** drag dal titolo della card o menu «Sposta
  prima/dopo»; banner adattamento come su iPhone.

## Adattamento dinamico carico/ripetizioni

Deterministico, spiegabile, senza punteggio. Una serie fatta a `reps` con `rir`
di riserva vale circa `reps + rir` ripetizioni a cedimento; il **surplus** verso
l'obiettivo `(reps − reps_max) + (rir − rir_obiettivo)` muove il carico di circa
**2,5% per ripetizione** di surplus, entro tetti: dentro la seduta +7,5%/−10%,
tra sedute +5%/−7,5%. Arrotondamento al gradino dell'attrezzo (bilanciere 2,5,
manubri 2, macchina/cavi 2,5, kettlebell 4; `step_kg` lo dichiara se noto).

**Carichi piccoli.** Un gradino può valere più del tetto (2 kg su un manubrio da 10 sono il 20%). Fra una
seduta e l'altra quel gradino si concede, altrimenti sotto i 50 kg non si salirebbe mai. Dentro la seduta non
si sale oltre il tetto; si scende di un gradino solo se le ripetizioni sono rimaste sotto il minimo. Il carico
non si muove mai contro lo sforzo, neppure se quello di partenza non sta sui gradini (11 kg a gradini di 2).

Regole in parole:

- Dentro l'intervallo con la riserva giusta: **prima le ripetizioni** (+1),
  carico invariato (doppia progressione).
- Tetto dell'intervallo con la riserva prevista: tra sedute **+1 gradino** e
  riparti dal minimo; dentro la seduta il carico resta.
- Surplus vero (es. 9 rip. RIR 5, obiettivo 9 RIR 2 → +3): carico su entro tetto.
- Sotto obiettivo (es. 5 rip. RIR 0 → −6): carico giù entro tetto, riparti dal minimo.
- **RIR mancante:** mosse di un gradino al massimo, confidenza bassa dichiarata.
- **Warmup/back-off/drop/myo/rest-pause/failure/partials:** non guidano mai la
  progressione da soli; il loro carico segue la serie principale.
- **Corpo libero / carico assente:** solo ripetizioni obiettivo, nessun peso inventato.
- **Plateau:** 2 sedute di fila sotto obiettivo → −5%, 3 → −10%, riparti dal minimo.
- Tra sedute decide la **mediana** delle serie di lavoro; una serie sotto il
  minimo blocca la salita. A fine seduta (`workout.finish`) è questo algoritmo
  a scrivere `load_changes` col motivo in parole.

**Prima volta con un esercizio.** Il peso si cerca, non si progredisce: con almeno due ripetizioni di scarto va
subito a quello che lo sforzo indica (Epley su `reps + rir`), entro +15%/−20%.

**Prima della spunta.** Bastano peso, ripetizioni e RIR scritti: la proposta compare subito.

**Obiettivi diversi serie per serie.** Accettata la proposta, una serie con ripetizioni o RIR suoi riceve il peso
dello stesso sforzo, non una copia. Nessun calo «da fatica» calcolato in anticipo: gli studi dicono che con pause
brevi le ripetizioni calano, non di quanto nel singolo caso. Decide la serie appena fatta.

Dentro la seduta (`training.progression.adapt {set_id, preview?, step_kg?}`) è
una **proposta visibile**, solo quando cambia il carico: banner con motivo e nuove serie, si applica solo col
sì, tocca solo serie di lavoro non fatte che avevano ancora il carico di
partenza (una modifica a mano non viene sovrascritta), mai le serie fatte.
`training.progression.adapt_undo {changes}` rimette carico/ripetizioni di prima.

Esempi (obiettivo 7–9, RIR 2, gradino 2,5): 60 kg × 8 RIR 2 → resta 60, punta 9;
60 × 9 RIR 2 (fine seduta) → 62,5 × 7; 60 × 9 RIR 5 in seduta → 62,5; 60 × 5 RIR 0 → 55.

## Carico di partenza stimato

`core/src/coach.rs`, campo `estimate` di ogni esercizio in `training.workout.get`. **Una stima non è un carico:**
`suggested_kg` resta nullo senza storico, e la stima si scrive solo con «Usa». Il peso scritto nella scheda vince.

In ordine:

1. `own`: lo stesso esercizio negli ultimi 120 giorni, con almeno 3 ripetizioni di differenza dall'obiettivo di oggi.
2. `personal`: un esercizio dello stesso gruppo fatto di recente, con il rapporto fra i due che la persona ha già
   mostrato (sedute a non più di 28 giorni di distanza).
3. `published`: lo stesso, con il rapporto pubblicato dal lato prudente e un margine del 5%.

Sempre per difetto sul gradino. Un RIR sopra 4 conta come 4: lontano dal cedimento la stima è meno precisa.
Solo bilanciere e manubri; mai macchine e cavi, che cambiano da una palestra all'altra. Per i manubri il peso è di
uno solo, e il testo lo dice.

| Coppia | Rapporto fra massimali | Fonte | Solidità |
| --- | --- | --- | --- |
| Panca inclinata / piana | 0,78 a 30°, 0,71 a 45° | 30 giovani attivi, [PMC7579505](https://pmc.ncbi.nlm.nih.gov/articles/PMC7579505) | misurato; letto da un estratto |
| Panca manubri / bilanciere | 0,83 in totale | 12 uomini allenati, [Saeterbakken](https://read.qxmd.com/read/21225489/a-comparison-of-muscle-activity-and-1-rm-strength-of-three-chest-press-exercises-with-different-stability-requirements) | misurato; letto il riassunto |
| Inclinata manubri / piana | prodotto dei due | nostra inferenza | debole |
| Front squat / squat | circa 0,78 | Gullett 2009, da fonte secondaria | debole |
| Lento manubri / bilanciere | circa 0,90 in totale | Saeterbakken 2013, da fonte secondaria | debole |

Campioni piccoli e quasi solo uomini: servono a cominciare, poi contano i dati della persona. **Da far rivedere a un
professionista della forza**, come il resto dei contenuti di allenamento.
