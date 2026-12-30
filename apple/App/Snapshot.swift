import SwiftUI
#if os(macOS)
import AppKit
#endif

// Autocattura per i confronti con il design, senza permessi di registrazione schermo:
// `--snapshot /percorso/file.png` fotografa la propria finestra dopo `--snapshot-delay` secondi (2 di base) ed esce.
// Uso tipico: scripts/snap.sh training/seduta dark /tmp/seduta-scuro.png
enum Snapshot {
    static func scheduleIfRequested() {
        guard let path = CraftLaunch.value("--snapshot") else { return }
        let delay = Double(CraftLaunch.value("--snapshot-delay") ?? "2") ?? 2
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            #if os(macOS)
            guard let view = NSApp.windows.first(where: { $0.isVisible })?.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(2) }
            view.cacheDisplay(in: view.bounds, to: rep)
            let data = rep.representation(using: .png, properties: [:])
            exit((try? data?.write(to: URL(fileURLWithPath: path))) != nil ? 0 : 3)
            #else
            // Sul simulatore si usa `xcrun simctl io booted screenshot file.png`.
            exit(0)
            #endif
        }
    }
}
