<p align="center"><img src="docs/pagina/simbolo.svg" alt="" width="150"></p>

<h1 align="center">WellCraft</h1>

<p align="center">WellCraft is a personal diary that keeps your training, food, health and thoughts together.<br>Log your day in one place and find it again when you need it, on Mac and Windows, and soon on iPhone and Android.</p>

<p align="center"><b>Free, open source, no account. Your data stays on your devices.</b></p>

<p align="center"><a href="https://wellcraft.eu/scarica-mac.html"><b>Download for Mac</b></a> · <a href="https://wellcraft.eu/scarica-windows.html"><b>Download for Windows</b></a> · <a href="#a-starting-point">Take part</a> · <a href="#build-from-source">Build from source</a> · English · <a href="README.it.md">Italiano</a></p>

<p><a href="https://wellcraft.eu"><picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/pagina/apertura-en-ferma.webp"><img src="docs/pagina/apertura-en.webp" alt="WellCraft. One system for your body and mind. The Mac app with the iPhone app in front." width="100%" align="top"></picture></a><a href="https://wellcraft.eu"><img src="docs/pagina/allenamento-en.webp" alt="Training. Plans, live sessions, running, mobility, timers." width="100%" align="top"></a><a href="https://wellcraft.eu"><img src="docs/pagina/nutrizione-en.webp" alt="Nutrition. Meals, macros, recipes, pantry and shopping." width="100%" align="top"></a><a href="https://wellcraft.eu"><img src="docs/pagina/salute-en.webp" alt="Health. Visits, deadlines, readings and documents, on your Mac." width="100%" align="top"></a><a href="https://wellcraft.eu"><img src="docs/pagina/diario-en.webp" alt="Journal. How you are today, sleep, and room to write." width="100%" align="top"></a><a href="docs/mcp.md"><picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/pagina/ia-en-ferma.webp"><img src="docs/pagina/ia-en.webp" alt="Type it, or tell your AI. Claude or ChatGPT proposes a change, you confirm it." width="100%" align="top"></picture></a><a href="#your-data-stays-yours"><img src="docs/pagina/dati-en.webp" alt="Your data stays yours. No account. Sync between Mac and iPhone is encrypted." width="100%" align="top"></a><a href="#a-starting-point"><img src="docs/pagina/fine-en.webp" alt="It’s a starting point. Take it further." width="100%" align="top"></a></p>

WellCraft is a personal diary. It is not a medical device: it does not diagnose or interpret test results, and it does not replace your doctor. All data shown is invented.

## Download

| | |
| --- | --- |
| **Mac** (Apple silicon, macOS 14 or later) | [wellcraft.eu](https://wellcraft.eu/scarica-mac.html) |
| **Windows** (10 version 1709 or later, and 11, 64-bit) | [wellcraft.eu](https://wellcraft.eu/scarica-windows.html) |
| **iPhone** (iOS 17 or later) | coming soon |
| **Android** | coming soon |

## Your data stays yours

- **No account and no WellCraft server.** Your archive is a file on your own devices.
- **Sync is optional and encrypted**, between your devices or through a server you run.
- **Data leaves only if you turn a feature on**: a connected AI (what it reads goes to that AI's provider), online food lookup (Open Food Facts), the running map (Apple; OpenFreeMap on Windows). On Windows, dictation downloads one file from Hugging Face, once, if you confirm: your voice stays on the PC.
- **The Mac and Windows apps check for updates** on wellcraft.eu after you accept the terms. You can turn this off in Settings.

Your Mac archive is in `~/Library/Application Support/WellCraftMac/wellcraft.sqlite`; on Windows it is in `%LOCALAPPDATA%\eu.wellcraft.windows`. More in the [privacy page](docs/privacy-en.html).

## A starting point

I built WellCraft to look after my own body and mind, so it follows my needs. To become useful to more people, it needs yours.

- **If you use it**, tell us what is missing or gets in your way: [open an issue](https://github.com/wellcraft-app/wellcraft/issues) or write to [contatti@wellcraft.eu](mailto:contatti@wellcraft.eu).
- **If you do research** in medicine, nutrition, sports science or psychology, help us decide what is worth recording and correct what is wrong.
- **If you write code**, start from [CONTRIBUTING.md](CONTRIBUTING.md).

Never include real health data. For vulnerabilities, follow [SECURITY.md](SECURITY.md) and do not open a public issue.

## Build from source

For Mac and iPhone you need a Mac with Xcode, [Rust](https://rustup.rs) and Python 3. The apps run on iOS 17 and macOS 14 or later.

**Mac app (WellCraft Desk)** — on Apple silicon:

```bash
rustup target add aarch64-apple-darwin
```

```bash
scripts/run-desk.sh
```

This opens a temporary demo archive. To use your real one: `scripts/run-desk.sh --archivio`.

**iPhone app, in the Simulator** (install an iOS simulator runtime from Xcode first):

```bash
rustup target add aarch64-apple-ios-sim
```

```bash
scripts/run-iphone.sh
```

On an Intel Mac the targets are `x86_64-apple-darwin` and `x86_64-apple-ios`. To run on your own iPhone, open `apple/WellCraft.xcodeproj` and choose your team and your own bundle identifier (`WC_APP_ID`).

**Windows app** — on a 64-bit PC with Rust (MSVC), Node, CMake and the Visual Studio C++ tools: the commands are in [windows/LEGGIMI.md](windows/LEGGIMI.md) (in Italian).

## Repository

| Folder | Content |
| --- | --- |
| `apple` | SwiftUI code shared by iPhone and Mac |
| `mac` | Xcode project and views of the Mac app |
| `windows` | Windows app: Tauri 2, interface in HTML and JavaScript |
| `core` | Rust core: data, commands, sync, MCP server |
| `relay` | Small relay that stores only encrypted blocks, for sync |
| `data` | Catalogues and the scripts that build them |
| `scripts` | Build and test scripts |

Code comments and most documentation are in Italian.

## Licence and name

The code and the texts written by WellCraft are under the [Mozilla Public License 2.0](LICENSE): use, change and reuse them; the modified files you distribute stay open. Third-party data and libraries keep their own terms, listed in [data/NOTICE](data/NOTICE), [apple/App/licenze.txt](apple/App/licenze.txt) and [windows/ui/licenze.txt](windows/ui/licenze.txt).

WellCraft is a trademark with an application filed (Italian application no. 302026000216262). If you publish a modified version, use a different name and a different logo ([TRADEMARK.md](TRADEMARK.md)).
