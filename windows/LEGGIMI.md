# WellCraft per Windows

L'app per Windows 10 (dalla versione 1709) e Windows 11, 64 bit. Usa lo stesso nucleo dell'app per Mac.

- `ponte/`: collega l'interfaccia al nucleo (`core/`). L'archivio vero si apre solo su Windows, in `%LOCALAPPDATA%\eu.wellcraft.windows`; altrove solo un archivio temporaneo con dati inventati. `banco` serve l'interfaccia a un browser.
- `app/`: la finestra (Tauri 2) e il programma di installazione.
- `ui/`: l'interfaccia in HTML, CSS e JavaScript, senza passaggi di compilazione né risorse da internet.
- `voce/`: il programma che trascrive la voce sul PC, con whisper.cpp.
- `aggiornamenti/`: il file che dice all'app se c'è una versione nuova.
- `strumenti/`: prove dell'interfaccia, testi, icone e licenze. Le librerie sono in [LIBRERIE.md](LIBRERIE.md).

## Compilarla

Su Windows, con Rust (MSVC), Node, CMake e gli strumenti C++ di Visual Studio. In Git: `core.autocrlf` spento. Da `windows/app`, in PowerShell:

```powershell
cargo build --release --locked --config ../.cargo/config.toml --manifest-path ../../core/Cargo.toml --bin wellcraft-mcp
New-Item -ItemType Directory -Force programmi
Copy-Item ../../core/target/release/wellcraft-mcp.exe programmi/wellcraft-mcp-x86_64-pc-windows-msvc.exe
cmake -S ../voce -B ../target/voce -A x64
cmake --build ../target/voce --config Release --target wellcraft-voce
Copy-Item ../target/voce/Release/wellcraft-voce.exe programmi/wellcraft-voce-x86_64-pc-windows-msvc.exe
npx --yes '@tauri-apps/cli@2.13.1' build --bundles nsis --config pacchetto.conf.json -- --locked
```

Il programma di installazione finisce in `windows/target/release/bundle/nsis/`.

## Prove

- Interfaccia: `node --test "windows/strumenti/prove/*.test.mjs"`
- Ponte: `cargo test --locked -p wellcraft-ponte`, da `windows/`
