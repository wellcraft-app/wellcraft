#if os(macOS)
import SwiftUI
import AppKit

// Catture del gestionale Mac senza permessi di registrazione schermo e senza finestre in vista:
// `--mac-render /cartella --mac-views trainPrograms,nutWeek --mac-role both --scheme light` disegna il guscio in una finestra
// mai mostrata, scrive un PNG per vista (nome «<vista>-<ruolo>-<tema>.png») ed esce. Usare con `--demo` (archivio temporaneo).
enum MacRender {
    /// Cattura della finestra vera (barra del titolo e degli strumenti compresi), senza permessi di registrazione schermo:
    /// `--mac-snap /file.png [--mac-size 1600x1000] [--mac-snap-delay 4]`. L'app va avviata con `-ApplePersistenceIgnoreState YES`,
    /// altrimenti il ripristino dello stato salvato può non aprire alcuna finestra.
    static func snapIfRequested() {
        guard let path = CraftLaunch.value("--mac-snap") else { return }
        let delay = Double(CraftLaunch.value("--mac-snap-delay") ?? "4") ?? 4
        var tries = 0
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { timer in
            tries += 1
            guard let win = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 300 }) else { if tries > 40 { exit(2) }; return }
            timer.invalidate()
            NSApp.activate(ignoringOtherApps: true); win.makeKeyAndOrderFront(nil)   // finestra attiva: selezioni e controlli con i colori veri
            if let size = CraftLaunch.value("--mac-size")?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
                win.setContentSize(NSSize(width: size[0], height: size[1]))
                win.center()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard let frame = win.contentView?.superview, let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { exit(2) }
                frame.cacheDisplay(in: frame.bounds, to: rep)
                let ok = (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))) != nil
                print(String(localized: "MACSNAP \(path) \(Int(win.frame.width))x\(Int(win.frame.height))"))
                fflush(stdout)
                exit(ok ? 0 : 3)
            }
        }
    }
    static func runIfRequested() {
        snapIfRequested()
        guard let dir = CraftLaunch.value("--mac-render") else { return }
        let views = (CraftLaunch.value("--mac-views") ?? "trainPrograms").split(separator: ",").map(String.init)
        let role = CraftLaunch.value("--mac-role") ?? "person"
        let dark = (CraftLaunch.value("--mac-scheme") ?? CraftLaunch.value("--scheme")) == "dark"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            NSApp.setActivationPolicy(.accessory)
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            var failed = 0
            for (i, v) in views.enumerated() {
                let root = MacRenderState.root(v).environment(\.colorScheme, dark ? .dark : .light).preferredColorScheme(dark ? .dark : .light)
                let host = NSHostingView(rootView: root)
                let size = CraftLaunch.value("--mac-size")?.split(separator: "x").compactMap { Double($0) } ?? [1280, 800]
                host.frame = NSRect(x: 0, y: 0, width: size[0], height: size[1] - 28)
                let win = NSWindow(contentRect: host.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
                win.titlebarAppearsTransparent = true; win.titleVisibility = .hidden
                win.contentView = host
                win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                _ = i
                // Ogni vista parte da una finestra nuova: gli argomenti di avvio scelgono la vista.
                UserDefaults.standard.set(v, forKey: "mac.render.view")
                // «nutHome+nutrition/credenza»: la vista e una schermata del telefono aperta.
                let parts = v.split(separator: "+", maxSplits: 1).map(String.init)
                MacRenderState.view = MacView(rawValue: parts[0]); MacRenderState.route = parts.count > 1 ? parts[1] : nil
                MacRenderState.role = MacRole(rawValue: role)
                win.layoutIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(2.5))
                host.layoutSubtreeIfNeeded()
                let frame = host.superview ?? host   // cornice della finestra: barra del titolo e degli strumenti compresi
                frame.layoutSubtreeIfNeeded()
                guard let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { failed += 1; continue }
                frame.cacheDisplay(in: frame.bounds, to: rep)
                let png = rep.representation(using: .png, properties: [:])
                let path = "\(dir)/\(v.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "~"))-\(role)-\(dark ? "scuro" : "chiaro").png"
                if (try? png?.write(to: URL(fileURLWithPath: path))) == nil { failed += 1 } else { print("MACRENDER \(path)") }
            }
            fflush(stdout)
            exit(failed == 0 ? 0 : 3)
        }
    }
}

/// Vista e ruolo richiesti dalla resa fuori schermo; il guscio li legge all'avvio.
enum MacRenderState {
    static var view: MacView?
    /// «foglio:alimento» disegna un modulo, ogni altro nome il guscio.
    @MainActor static func root(_ v: String) -> AnyView {
        guard v.hasPrefix("foglio:") else { return AnyView(MacRootView()) }
        let core = CoreStore.shared
        let form: AnyView
        switch v.dropFirst(7) {
        case "alimento": form = AnyView(MacFoodForm { _ in })
        case "esercizio": form = AnyView(MacExerciseForm(id: 0) { _ in })
        case "promemoria": form = AnyView(MacReminderForm(id: 0) {})
        case "cliente": form = AnyView(MacAppointmentForm(clientId: nil, existing: nil) {})
        case "genera": form = AnyView(MacProgramGuide(onDraft: { _ in }, onFile: {}, cancel: {}))
        case "documento": form = AnyView(DocumentForm(id: 0) {})
        case "visita": form = AnyView(AppointmentForm(id: 0) {})
        default: form = AnyView(MacQuickEntrySheet(date: core.today, existing: nil) {})
        }
        return AnyView(form.deskControls().environmentObject(core).frame(maxWidth: .infinity, maxHeight: .infinity))
    }
    static var role: MacRole?
    static var route: String?
}
#endif
