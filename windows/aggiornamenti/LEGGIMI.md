# Il file degli aggiornamenti per Windows

L'app lo legge a `https://wellcraft.eu/desk/windows/aggiornamenti.json`. È pubblicato dal 31/12/2026 con la 1.0.0. Se non risponde l'app non dice niente, salvo a chi tocca «Controlla ora». Il programma sta su `https://wellcraft.it/windows/`: su wellcraft.eu lo spazio non bastava.

## Che cosa c'è dentro

| Campo | Che cosa ci va | Oggi |
| --- | --- | --- |
| `version` | tre numeri, come `1.2.0`. Se è più alto di quello installato, l'app avvisa | usato |
| `pagina` | la pagina da cui si scarica, che comincia con `https://wellcraft.eu/`. Un altro indirizzo viene rifiutato | usato |
| `notes`, `pub_date` | che cosa cambia, e quando (`2026-12-31T00:00:00Z`) | per dopo |
| `platforms.windows-x86_64.url` | l'indirizzo diretto del programma di installazione | per dopo |
| `platforms.windows-x86_64.signature` | la firma fatta con la chiave di chi pubblica | per dopo |

Va servito come file normale, con risposta 200, senza rimandi verso un altro indirizzo e sotto i 64 KB. Si cambia **dopo** aver messo online il programma di installazione, mai prima.

## Per passare all'installazione automatica

1. Chi pubblica crea la chiave: `cargo tauri signer generate`. La parte segreta resta fuori dal repository.
2. Si aggiunge `tauri-plugin-updater` (MIT o Apache-2.0), con la chiave pubblica in `tauri.conf.json` e questo stesso indirizzo.
3. Si riempiono `url` e `signature`: il resto del file va già bene.
4. In `ui/aggiornamenti.js` `apri()` diventa «Aggiorna e riapri», e tornano le parole del Mac.
