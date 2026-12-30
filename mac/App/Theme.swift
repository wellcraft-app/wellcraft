#if os(macOS)
import SwiftUI
import AppKit

// Colori, molle, icone e schermate sono quelli del telefono (apple/App, compilata anche qui).
// Di Desk resta solo l'avvio, che non deve mai aprire l'archivio dell'app iOS.

/// Argomenti di avvio. Solo in questa app: `--db` e `--demo` hanno un valore di partenza che protegge i dati veri.
/// - Mai l'archivio dell'app iOS (`~/Library/Application Support/WellCraft/`).
/// - In sviluppo (Debug) senza `--archivio` si usa l'archivio demo temporaneo.
enum CraftLaunch {
    static let args: [String] = {
        var a = ProcessInfo.processInfo.arguments
        #if WC_PROVA
        // Copia da provare a mano: anche con un doppio clic apre solo l'archivio inventato che le sta accanto, mai quello della persona.
        if !a.contains("--db") && !a.contains("--demo") { a += ["--db", Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Archivio inventato/prova.sqlite").path] }
        #endif
        #if DEBUG
        if !a.contains("--archivio") && !a.contains("--db") && !a.contains("--demo") { a.append("--demo") }
        #endif
        return a
    }()
    static func value(_ key: String) -> String? {
        if key == "--db", !args.contains("--db") { return defaultDatabase }
        guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    /// Cartella dati dell'app Mac, separata da quella dell'app iOS.
    static var defaultDatabase: String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WellCraftMac", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("wellcraft.sqlite").path
    }
    /// Cartella di foto e documenti: accanto all'archivio aperto, mai quella dell'app iOS.
    static var dataFolder: URL { URL(fileURLWithPath: value("--db") ?? defaultDatabase).deletingLastPathComponent() }
    /// Archivio di prova: `--db` o `--demo` (in sviluppo è il caso normale). Serve a tenere separate le credenziali di prova.
    static let isTrial = args.contains("--db") || args.contains("--demo")
    /// Le scelte di aspetto restano fra un avvio e l'altro: non nelle prove automatiche, sì nella copia da provare a mano, che ha un identificativo suo.
    static let remembers: Bool = {
        #if WC_PROVA
        return true
        #else
        return !isTrial
        #endif
    }()
    /// La finestra fissa da telefono non esiste in Desk.
    static var macCapture: Bool { false }
    static var capture: Bool { value("--mac-snap") != nil || value("--mac-render") != nil }
    static var scheme: ColorScheme? {
        switch value("--mac-scheme") ?? value("--scheme") { case "dark": return .dark; case "light": return .light; default: return nil }
    }
}
#endif
