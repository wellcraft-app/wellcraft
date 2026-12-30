# Sostituzione intelligente degli esercizi

Quando un esercizio non va — squat che non si vuole fare, macchina occupata, stacco da saltare —
WellCraft propone alternative dal catalogo esistente, spiegate in parole. Il punteggio interno
ordina soltanto: nell'interfaccia non compare nessun voto.

## Livelli

- **Equivalente**: stesso schema di movimento e muscolo principale. Squat → pressa/hack squat,
  panca → Smith/manubri/macchina, lat machine → trazioni.
- **Limitrofo**: obiettivo muscolare vicino, gesto diverso. Lat machine → rematore, stacco →
  hip thrust.
- **Complementare mirato**: isola il muscolo chiave con un gesto diverso. Stacco da terra per i
  femorali → leg curl; squat per i quadricipiti → leg extension. Utile, ma **non è la stessa
  cosa**: il foglio dichiara cosa si perde (cerniera d'anca, glutei ed erettori molto meno
  coinvolti, carico complessivo minore).

L'obiettivo si può spostare (`target_muscle`): lo stacco ha primario Schiena, ma se l'obiettivo
dichiarato è Femorali i suggerimenti ruotano intorno ai femorali.

## Come ordina

Solo metadati reali del catalogo: muscolo primario e secondari, attrezzo, unilaterale, codice.
Lo schema (pattern) è derivato da `smart.rs` con regole trasparenti sul codice e sul muscolo.
Fattori: muscolo obiettivo primario/secondario, sovrapposizione dei secondari, stesso schema o
schema vicino, multiarticolare vs isolato, attrezzo preferito/escluso, storico (sedute, carico
noto, salti), feedback passato su quel cambio, duplicati già in seduta esclusi, esercizi già
fatti oggi penalizzati, esotici/avanzati penalizzati. I risultati sono diversificati: i migliori
in assoluto più il migliore di ogni livello, così il complementare mirato non sparisce sotto
dieci equivalenti.

Vincoli della persona: attrezzi ammessi/esclusi/preferiti, solo la mia palestra, termini da
evitare per nome (`avoid_terms`, es. «squat»). Dolore o limitazioni entrano solo come termini
dichiarati dalla persona: nessuna diagnosi, nessun metadato clinico inventato.

## Applicazione

`training.substitute.apply` ricalcola livello e adattamento nel nucleo (il client non li
dichiara), verifica il `fingerprint` dei suggerimenti (seduta cambiata → errore `stale`),
scrive in transazione: serie già fatte intatte sotto l'esercizio precedente, superserie e
tipologie di serie conservate, ripetizioni obiettivo e carico adattati al livello
(complementare 10–15, limitrofo 8–12; un equivalente conserva ripetizioni e recupero che la persona ha già; carico prudente dallo storico proprio,
mai inventato senza storico salvo equivalente con stesso attrezzo al 90%). Nel programma si
aggiornano anche ripetizioni e recupero nella stessa transazione di `programs.replace_exercise`.
In seduta il recupero deriva dalla scheda: il valore suggerito è nel diff (`adaptation.rest_s`),
limite ereditato dichiarato.

«Non mi convince» registra un rifiuto (`substitute_feedback`): quel cambio scende nel ranking
futuro. Nessuna ML opaca: pesi fissi, leggibili in `core/src/substitute.rs`.

## Limiti dei dati

Il catalogo non ha articolazioni, difficoltà né fatica sistemica esplicite: schema, isolamento
e penalità esotiche sono derivati da codice/muscolo/attrezzo con regole testate. Esercizi
personali con nome libero possono cadere in schema «altro»: restano proponibili per muscolo,
con differenze dichiarate. L'editor programma (bozza iPhone/Desk) non è ancora collegato al
foglio: lì la sostituzione resta ricerca libera sulla bozza; il comando core programma è pronto
per MCP e per l'innesto futuro senza bypassare la bozza.
