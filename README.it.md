<p align="center"><img src="docs/pagina/simbolo.svg" alt="" width="150"></p>

<h1 align="center">WellCraft</h1>

<p align="center">WellCraft è un diario personale che tiene insieme allenamento, alimentazione, salute e pensieri.<br>Registri la giornata in un posto solo e la ritrovi quando ti serve, su Mac e Windows e presto su iPhone e Android.</p>

<p align="center"><b>Gratis, open source, senza account. I dati restano sui tuoi dispositivi.</b></p>

<p align="center"><a href="https://wellcraft.it/scarica-mac.html"><b>Scarica per Mac</b></a> · <a href="https://wellcraft.it/scarica-windows.html"><b>Scarica per Windows</b></a> · <a href="#un-punto-di-partenza">Partecipa</a> · <a href="#compilare-dal-codice">Compila dal codice</a> · <a href="README.md">English</a> · Italiano</p>

<p><a href="https://wellcraft.it"><picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/pagina/apertura-it-ferma.webp"><img src="docs/pagina/apertura-it.webp" alt="WellCraft. Un solo sistema per corpo e mente. L’app per Mac con davanti quella per iPhone." width="100%" align="top"></picture></a><a href="https://wellcraft.it"><img src="docs/pagina/allenamento-it.webp" alt="Allenamento. Schede, sedute, corsa, mobilità e timer." width="100%" align="top"></a><a href="https://wellcraft.it"><img src="docs/pagina/nutrizione-it.webp" alt="Nutrizione. Pasti, macro, ricette, credenza e spesa." width="100%" align="top"></a><a href="https://wellcraft.it"><img src="docs/pagina/salute-it.webp" alt="Salute. Visite, scadenze, misure e documenti, sul Mac." width="100%" align="top"></a><a href="https://wellcraft.it"><img src="docs/pagina/diario-it.webp" alt="Diario. Come stai oggi, il sonno e lo spazio per scrivere." width="100%" align="top"></a><a href="docs/mcp.md"><picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/pagina/ia-it-ferma.webp"><img src="docs/pagina/ia-it.webp" alt="Scrivi tu, o lo dici alla tua IA. Claude o ChatGPT propone una modifica, tu la confermi." width="100%" align="top"></picture></a><a href="#i-tuoi-dati-restano-tuoi"><img src="docs/pagina/dati-it.webp" alt="I tuoi dati restano tuoi. Niente account. La sincronizzazione fra Mac e iPhone è cifrata." width="100%" align="top"></a><a href="#un-punto-di-partenza"><img src="docs/pagina/fine-it.webp" alt="È un punto di partenza. Portalo più lontano." width="100%" align="top"></a></p>

WellCraft è un diario personale. Non è un dispositivo medico: non fa diagnosi, non interpreta gli esami e non sostituisce il medico. Tutti i dati mostrati sono inventati.

## Scaricare

| | |
| --- | --- |
| **Mac** (chip Apple, da macOS 14) | [wellcraft.it](https://wellcraft.it/scarica-mac.html) |
| **Windows** (10 dalla versione 1709 e 11, 64 bit) | [wellcraft.it](https://wellcraft.it/scarica-windows.html) |
| **iPhone** (da iOS 17) | in arrivo |
| **Android** | in arrivo |

## I tuoi dati restano tuoi

- **Nessun account e nessun server di WellCraft.** L'archivio è un file sui tuoi dispositivi.
- **La sincronizzazione è facoltativa e cifrata**, fra i tuoi dispositivi o attraverso un server tuo.
- **I dati escono solo se accendi una funzione**: una IA collegata (ciò che legge arriva al suo fornitore), la ricerca di alimenti online (Open Food Facts), la mappa della corsa (Apple; su Windows OpenFreeMap). Su Windows la dettatura scarica una volta un file da Hugging Face, se lo confermi: la voce resta sul PC.
- **Le app per Mac e Windows cercano gli aggiornamenti** su wellcraft.eu dopo che hai accettato le condizioni. Puoi spegnere il controllo nelle Impostazioni.

L'archivio del Mac è in `~/Library/Application Support/WellCraftMac/wellcraft.sqlite`, quello di Windows in `%LOCALAPPDATA%\eu.wellcraft.windows`. Il resto è nell'[informativa](docs/informativa-app.html).

## Un punto di partenza

Ho costruito WellCraft per seguire il mio benessere fisico e mentale, quindi segue le mie esigenze. Per servire a più persone ha bisogno delle tue.

- **Se la usi**, dicci che cosa manca o che cosa ti intralcia: [apri una segnalazione](https://github.com/wellcraft-app/wellcraft/issues) o scrivi a [contatti@wellcraft.eu](mailto:contatti@wellcraft.eu).
- **Se fai ricerca** in medicina, nutrizione, scienze motorie o psicologia, aiutaci a capire che cosa vale la pena registrare e correggi ciò che è sbagliato.
- **Se scrivi codice**, parti da [CONTRIBUTING.md](CONTRIBUTING.md).

Non inserire mai dati sanitari reali. Per le vulnerabilità segui [SECURITY.md](SECURITY.md) e non aprire una segnalazione pubblica.

## Compilare dal codice

Per Mac e iPhone servono un Mac con Xcode, [Rust](https://rustup.rs) e Python 3. Le app girano da iOS 17 e macOS 14.

**App per Mac (WellCraft Desk)** — su Apple silicon:

```bash
rustup target add aarch64-apple-darwin
```

```bash
scripts/run-desk.sh
```

Si apre un archivio demo temporaneo. Per quello vero: `scripts/run-desk.sh --archivio`.

**App per iPhone, nel Simulatore** (prima installa da Xcode un runtime iOS):

```bash
rustup target add aarch64-apple-ios-sim
```

```bash
scripts/run-iphone.sh
```

Su un Mac Intel i target sono `x86_64-apple-darwin` e `x86_64-apple-ios`. Per provarla sul tuo iPhone, apri `apple/WellCraft.xcodeproj` e scegli il tuo team e un tuo identificativo (`WC_APP_ID`).

**App per Windows** — su un PC a 64 bit, con Rust (MSVC), Node, CMake e gli strumenti C++ di Visual Studio: i comandi sono in [windows/LEGGIMI.md](windows/LEGGIMI.md).

## Il repository

| Cartella | Contenuto |
| --- | --- |
| `apple` | Codice SwiftUI comune a iPhone e Mac |
| `mac` | Progetto Xcode e viste dell'app per Mac |
| `windows` | App per Windows: Tauri 2, interfaccia in HTML e JavaScript |
| `core` | Nucleo in Rust: dati, comandi, sincronizzazione, server MCP |
| `relay` | Piccola casella che conserva solo blocchi cifrati, per la sincronizzazione |
| `data` | Cataloghi e script che li preparano |
| `scripts` | Script di build e verifica |

## Licenza e nome

Il codice e i testi scritti da WellCraft hanno la [Mozilla Public License 2.0](LICENSE): puoi usarli, modificarli e riutilizzarli; i file modificati che distribuisci restano aperti. Dati e librerie di terzi tengono le loro condizioni, elencate in [data/NOTICE](data/NOTICE), [apple/App/licenze.txt](apple/App/licenze.txt) e [windows/ui/licenze.txt](windows/ui/licenze.txt).

WellCraft è un marchio depositato (domanda italiana n. 302026000216262). Se pubblichi una versione modificata, usa un altro nome e un altro logo ([TRADEMARK.md](TRADEMARK.md)).
