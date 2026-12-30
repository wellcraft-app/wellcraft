# Server MCP locale (Mac)

Fa leggere e scrivere WellCraft a un agente di IA, per esempio l'app Claude o Claude Code. Parla solo su stdio con il programma che lo avvia, e non usa la rete. Ciò che l'agente legge arriva però al fornitore di quell'IA.

Codice: `core/src/bin/wellcraft-mcp/`. Non contiene logica sui dati: controlla permessi e parametri e chiama `dispatch` del nucleo. Nessun crate nuovo.

## Installare e collegare

**Chi usa la Desk non installa nulla.** Il programma è dentro l'app: `WellCraft Desk.app/Contents/Helpers/wellcraft-mcp`, compilato e copiato da `scripts/build-rust-apple.sh`. In «Claude e Muse», «Collega Claude» crea un'estensione `.mcpb` e la apre nell'app Claude; i due pulsanti accanto copiano il comando per Claude Code e la configurazione per altre app. L'estensione contiene solo un avvio del programma dell'app, non una copia: così ha sempre la versione dell'archivio. Per questo l'app deve stare in Applicazioni. Tutti e tre passano `--db` con l'archivio della Desk (`~/Library/Application Support/WellCraftMac/wellcraft.sqlite`): senza, il programma aprirebbe quello predefinito, che la Desk non usa.

Il resto di questa parte serve a chi compila dal repository.

Dalla copia principale del repository (il percorso del catalogo alimenti resta quello di compilazione):

```bash
cargo build --release --manifest-path core/Cargo.toml --bin wellcraft-mcp
```

Claude Code:

```bash
claude mcp add --scope user wellcraft -- "$HOME/Developer/wellcraft/core/target/release/wellcraft-mcp"
```

Claude Desktop, in `~/Library/Application Support/Claude/claude_desktop_config.json` (con il proprio nome utente):

```json
{ "mcpServers": { "wellcraft": { "command": "/Users/NOMEUTENTE/Developer/wellcraft/core/target/release/wellcraft-mcp" } } }
```

Opzioni: `--db percorso` (predefinito `~/Library/Application Support/WellCraft/wellcraft.sqlite`) e `--catalog percorso`. Il server non crea l'archivio: prima va aperta l'app. Un'opzione che non esiste (`--version`, `--help`) ferma il programma con un errore prima di aprire l'archivio.

## Permessi

In WellCraft: Impostazioni → La tua IA. Tutto è spento di partenza e gli interruttori si rileggono a ogni chiamata.

| Interruttore | Chiave | Cosa apre |
| --- | --- | --- |
| Collegamento MCP | `mcp.enabled` | senza, ogni chiamata è rifiutata |
| Leggere, per area | `mcp.allow.<area>` | le letture dell'area: `training`, `nutrition`, `health`, `mind` (il Diario) |
| Aggiungere e modificare, per area | `mcp.allow.<area>.write` | le scritture dell'area |
| Eliminare, per area | `mcp.allow.<area>.delete` | le eliminazioni dell'area, recuperabili |

Senza «Leggere» gli altri due non valgono. Uno strumento che tocca più aree le chiede tutte. Per Salute e Diario serve anche il consenso della persona, uno per la lettura e uno per la scrittura. Le chiavi non si sincronizzano e nessuno strumento, importazione o sincronizzazione le cambia. Le regole stanno in `core/src/bin/wellcraft-mcp/permits.rs`. La chiave unica di prima, `mcp.allow.write`, serve solo alla migrazione: ogni permesso nuovo parte dal valore equivalente e, se manca, spento.

Con **Salute spenta** sono chiusi anche gli strumenti che parlano del corpo pur stando in Allenamento o Nutrizione: peso, misure, passi, foto, obiettivi di peso, dispendio calcolato dai dati (`BODY` in `main.rs`). Per tutti gli altri le tabelle di Salute e del corpo appaiono vuote, quindi non trapelano nemmeno nei numeri derivati. Un test confronta le risposte di ogni strumento su due archivi uguali in tutto tranne che lì. Il peso detto in chat si può usare in `nutrition.energy` (`weight_kg`): non viene salvato.

**Server che non conserva Salute.** `wellcraft-mcp sync without-health --db FILE`, solo su un archivio che non ha ancora dati di Salute: da lì in poi ciò che arriva dalla sincronizzazione per Salute e corpo (`sync::sensitive_tables`) si scarta. L'impostazione `sync.without_health` vale solo su quel dispositivo e dall'MCP non si cambia. Dal consenso in poi (sotto) i dispositivi senza consenso non spediscono Salute nemmeno cifrata.

**Server che tiene Salute col consenso**. `wellcraft-mcp sync with-consent --db FILE` toglie il filtro: Salute e corpo entrano solo se la persona ha dato nell'app il consenso «Salute sul server» (tabella `privacy_choices`, a sole aggiunte). Alla revoca il server cancella quelle tabelle e i loro registri, la casella perde i blocchi e i dispositivi tengono tutto. `sync stop-health` rimette il filtro. `mcp.allow.health` vale solo con il consenso «La tua IA legge Salute»; le scritture in Salute e sul corpo solo con «La tua IA scrive in Salute», valgono subito e restano nel «Registro della tua IA» (`ai_changes`), da dove la persona le annulla. Nessuno strumento MCP dà o toglie questi consensi, né conferma. Le cancellazioni di singole voci valgono anche in Salute: il contenuto va in `health_trash`, che segue gli stessi consensi; gli accessi a un documento eliminato restano revocati anche se lo si ripristina.

**Scambi interrotti**. Un consenso tolto sul telefono arriva al server dalla casella: se la casella tace, il server non può saperlo. Dopo 24 ore senza uno scambio riuscito ogni chiamata agli strumenti risponde `sync_stale` (motivo in italiano e in inglese) e non legge né scrive; al primo scambio riuscito l'IA riparte da sola. Telefono o Desk spenti non contano: basta che la casella risponda. L'ultimo contatto sta in `sync.contact`, in ora UTC, con l'ora più avanti già vista: un orologio portato indietro ferma l'IA, non le allunga il tempo. Conta come interrotto anche uno scambio che lascia da parte un blocco (illeggibile, o scritto da un dispositivo con la data avanti di oltre un'ora). Non vale per l'IA locale (stdio) né senza sincronizzazione.

**Cancellare**. Singole voci di allenamento e nutrizione (`sync::undo::DELETABLE`): senza `preview: false` solo anteprima. Il contenuto resta in `trash`, che si sincronizza; `trash.restore` lo riporta su tutti i dispositivi.

Servono Allenamento, Nutrizione e Salute per Oggi, i riepiloghi, i promemoria e lo spazio occupato. Il Diario chiuso lì non compare, e la risposta non dice che esiste. L'elenco degli strumenti si vede sempre; è la chiamata a essere rifiutata.

Ogni chiamata riuscita finisce nel registro che si legge nell'app, con client, comando e tipo (lettura, anteprima, modifica). I rifiuti non si registrano.

## Modalità remota (HTTP con OAuth)

`wellcraft-mcp --http 127.0.0.1:PORTA` espone gli stessi strumenti su `/mcp` (Streamable HTTP), per Claude e ChatGPT remoti. Qui conta una regola: **le scritture sono spente di partenza**, qualunque cosa dica l'interruttore «Modificare i dati» nell'archivio; si accendono solo avviando il server con `--allow-writes`, e anche allora serve `mcp.allow.write`. Gli interruttori per area e `mcp.enabled` valgono come in locale e si rileggono a ogni chiamata.

## Strumenti

Un comando del nucleo per strumento, con i punti sostituiti da `_` (`nutrition.diary.add` → `nutrition_diary_add`). Nomi, descrizioni e parametri sono in `tools.rs`. I parametri non previsti sono rifiutati.

Anteprime: `preview` nelle scritture di Salute e in `nutrition.diary.copy_meal`, `meals.add_to_diary`, `plan.log`; `dry_run` (predefinito sì) in `training.programs.apply`; comandi a parte per diario, ricette e importazioni.

Anteprima obbligatoria (il server mette `preview: true` se non arriva `preview: false`): `health.consents.sign`, `health.consents.revoke`, `nutrition.plan.import`, `nutrition.goals.set_program`, `nutrition.weight_goals.save`, `health.agenda.import`, e della credenza `pantry.add_text`, `pantry.add_many`, `pantry.consume`, `pantry.log_meal`, `pantry.from_shopping`, `pantry.apply_pending`, `pantry.reserve`, `pantry.release`, `pantry.consume_reserved`, `pantry.cook`, `pantry.cook_item`, `pantry.batch.consume`, `pantry.batch.set`, `pantry.batch.discard` (cancellare un batch passa dal cestino come `pantry.batch.remove`).

**Credenza** (cibo in casa: frigo, freezer, dispensa; area Nutrizione). WellCraft registra e mostra; i suggerimenti su cosa cucinare li fa l'IA della persona. Letture: `pantry.list` (`expiring_within`, `place`, `q`, `empty`), `pantry.parse` (come verrebbe letto un testo, senza salvare), `pantry.pending` (pasti già registrati che si potrebbero scalare), `pantry.shopping` (la spesa con `sources`, da dove arriva ogni voce, e `in_pantry`). Scritture: `pantry.add` (una voce, subito), `pantry.add_text` e `pantry.add_many` (in blocco, anteprima), `pantry.adjust` (`delta` o `set`), `pantry.set` (luogo, nome, scadenza, nota), `pantry.consume` (toglie ciò che si è usato, partendo da ciò che scade prima), `pantry.log_meal` (registra il pasto nel diario **e** scala la credenza, i due effetti insieme in anteprima; `scale:false` per non scalare), `pantry.from_shopping`, `pantry.apply_pending`. Quantità in tre secchi: `available` (libero), `reserved` (messo da parte con `pantry.reserve` per un pasto o un giorno, chiave di riserva; si rilascia con `pantry.release`, si consuma con `pantry.consume_reserved` o `pantry.log_meal` con `reservation_key`) e `cooked` (già cotto, da `pantry.cook_item` con la resa). Meal-prep: `pantry.cook` scala gli ingredienti una volta sola e crea un batch di porzioni (luogo, preparazione, scadenza, stato); `pantry.batches` li mostra, `pantry.batch.consume` mangia porzioni senza scalare di nuovo gli ingredienti, `pantry.batch.set` sposta il batch (freezer → frigo), `pantry.batch.discard` butta porzioni. Alimenti non trovati, quantità insufficienti e unità non convertibili (per esempio pezzi → grammi senza un peso noto) sono sempre segnalati, mai scalati in silenzio. Guida: `cucina_con_la_credenza`.

Come sono salvate le quantità: sono la somma di movimenti che si aggiungono e non si cambiano (`pantry_moves`, ognuno con il suo secchio), non una colonna: due dispositivi che consumano insieme, dopo la sincronizzazione, hanno entrambi i consumi. Una correzione è un movimento di differenza sul disponibile. Anche le porzioni rimaste di un batch sono la somma dei suoi movimenti (`pantry_batch_moves`).

Chi ha scritto (fase 1 del piano IA, 9-12-2026): programmi, obiettivi, piano alimentare, scadenze e appuntamenti scritti dal collegamento portano `written_by` = nome del client MCP e `review` = `unreviewed`. Li mette il server in `call()`; come parametro sono rifiutati. Una scrittura intera fatta dalla persona nell'app toglie `written_by`. Il piano alimentare prende come `author` il nome del client.

**Impostare tutto da una chat vuota.** Lo strumento `imposta_tutto` (non è un comando del nucleo: è in `main.rs`) restituisce la traccia dell'intervista, i permessi e ciò che c'è già. Serve perché le guide MCP sul telefono non sempre si vedono. Le istruzioni del server dicono di chiamarlo per primo. La traccia è `SETUP_GUIDE` in `prompts.rs`, la stessa per la guida `imposta_tutto`.

Guide (MCP prompts): `imposta_tutto`, `crea_scheda` e `crea_piano_alimentare`, in `prompts.rs`. Nessuna guida per la Salute, di proposito. Un test verifica che nomi, descrizioni e guide non contengano parole che suggeriscono che cosa controllare.

## Non esposto, in attesa di decisione

L'elenco esatto è `WITHHELD` in `tools.rs`. Un test fallisce se un comando nuovo del nucleo non è né esposto né lì.

| Gruppo | Cosa |
| --- | --- |
| Cancellazioni | `system.reset_all`, `system.erase_everywhere`, `settings.delete`, `settings.reminders.delete`, `workout.discard`, `workout.reset`, `diary.clear_meal`, `mcp_log.clear`, annullamento dell'importazione. Le singole voci si eliminano, con anteprima, e si recuperano con `trash.restore` |
| Sostituzioni in blocco | `system.import_all`, `system.load_demo`, `training.run.plan.save` |
| Consensi e condivisioni | `consents.save`, `set_scopes`, `delete` (`sign` e `revoke` sono esposti, con anteprima obbligatoria); `shares.*`; `plan.set_share`; `run.map.set` |
| Esportazioni intere | `system.export_all`, `settings.export.csv`: porterebbero fuori impostazioni riservate, firme dei consensi e registri. Lo storico e i programmi si esportano con `training.export.*` |
| Registri | `health.access_log.add`, `settings.mcp_log.add` |
| Parametro `at` | mai accettato. `health.measurements.save` registra solo misure «adesso», senza correzioni; `measurements.import` è fuori |
| Impostazioni | `mcp.*` non si possono cambiare; `privacy.*`, `profile.*`, `sync.*`, `account.*`, `bridge.*` non si leggono né si cambiano |
| Interni all'app o al dispositivo | `training.state.*`, `run.track`, `programs.save`, `photos.add`, `catalog.open`, `sync.*`, `first_run.done`; il file dei documenti |

Esposte ma da sapere: `training.programs.apply` su un programma esistente toglie giorni ed esercizi assenti dal documento; i `save` con `id` sostituiscono la scheda intera; `nutrition.plan.log` sostituisce le voci previste dei pasti che registra; `recipes.save` con `id` riscrive gli ingredienti; chiudere una seduta toglie le serie non fatte; `workout.start` e `activity.save` accettano l'ora di inizio, quindi anche passata.

## Contesto: abitudini e note

`context_list`, `context_get`, `context_resolve`, `context_conflicts`, `context_propose`,
`context_forget`, `context_export`. Il permesso segue
l'area della nota con gli stessi interruttori e consensi: Salute chiusa di default, dispensa
segue Nutrizione, generale richiede Nutrizione o Allenamenti. Senza `area`/`id` il
collegamento filtra sulle aree consentite; un id di area chiusa risponde «non trovato».
L'IA propone con anteprima obbligatoria e non può confermare, rifiutare, modificare
direttamente, ripristinare, importare né dimenticare per sempre: sono azioni della persona
nell'app (`WITHHELD`). Prima di pianificare si chiama `context_resolve` e si citano id+versione
della ricevuta; con conflitti da decidere ci si ferma e si chiede.

## App aperta e server insieme

L'archivio è SQLite in modalità WAL, con attesa di 5 secondi sul blocco (predefinito di rusqlite). Un test controlla che due connessioni vedano l'una le scritture dell'altra. Su Mac l'app rilegge i dati quando torna in primo piano. Se resta in primo piano mentre l'agente scrive, bisogna cambiare finestra e tornare. Non è stato provato a mano con l'app aperta.

Server e app vanno compilati dallo stesso commit: chi apre l'archivio applica le migrazioni.

I promemoria salvati dal server non vengono ripianificati subito come notifiche (inferenza dalla lettura di `MoreServices.swift`).

## Prove

```bash
cargo test --manifest-path core/Cargo.toml
```

`core/tests/mcp_stdio.rs` avvia il server vero con un archivio temporaneo e dati inventati. Il collegamento con l'app Claude non è stato provato.
