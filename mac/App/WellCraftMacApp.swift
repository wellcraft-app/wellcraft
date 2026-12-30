#if os(macOS)
import SwiftUI
import AppKit

@main
struct WellCraftMacApp: App {
    // Barre di scorrimento sottili, visibili solo mentre si scorre: vale per questa app, senza cambiare le preferenze del Mac.
    private let bars: Void = {
        let d = UserDefaults.standard
        d.setVolatileDomain(d.volatileDomain(forName: UserDefaults.argumentDomain).merging(["AppleShowScrollBars": "WhenScrolling"]) { _, n in n }, forName: UserDefaults.argumentDomain)
    }()
    // Prima di `core`, che apre l'archivio: l'ordine delle proprietà conta.
    private let copy: Void = { DeskUpdates.refuseStrayTest(); MacOldPreferences.bringOver(); MacArchiveCopy.beforeOpening() }()
    @ObservedObject private var core = CoreStore.shared
    private let render: Void = MacRender.runIfRequested()   // catture (MacRender.swift): non fa nulla senza argomenti
    private let doses: Void = DoseAction.listen()   // «Preso» sulla notifica può avviare l'app: chi risponde deve esserci già
    #if DEBUG
    private let syncCheck: Void = MacSyncCheck.runIfRequested()
    #endif

    private static let beside = Timer.publish(every: 2, tolerance: 0.5, on: .main, in: .common).autoconnect()

    var body: some Scene {
        WindowGroup("WellCraft Desk") {
            Group {
                if let e = core.openError { ArchiveClosedView(failure: e) }
                else { DeskTermsFirst { MacRootView().onAppear { SyncModel.shared.start(); FileKeeper.shared.start(core); MacHealthAlerts.changed(core); JournalReminders.schedule(core) } } }
            }
                .onAppear { DeskUpdates.shared.start() }
                .modifier(DeskUpdateNews())
                .preferredColorScheme(CraftLaunch.scheme ?? Self.scheme(core))
                .environment(\.locale, L10n.locale)
                // La tua IA (server MCP) può aver scritto nell'archivio: si rilegge tornando nell'app.
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await Assistant.shared.reread() }; core.refreshIfChanged(); MacHealthAlerts.changed(core) }
                // Un promemoria acceso dalla chat, o rimesso con «Annulla» da un'altra pagina, vale subito. Due secondi raccolgono più modifiche in un giro.
                .task(id: core.revision) { try? await Task.sleep(nanoseconds: 2_000_000_000); if !Task.isCancelled { MacHealthAlerts.changed(core) } }
                // Con la chat accanto, in primo piano c'è l'altra app: la finestra di Desk in vista si aggiorna da sola.
                // Costa una lettura della versione dei dati; ridisegna solo se è cambiata.
                .onReceive(Self.beside) { _ in
                    if !NSApp.isActive, NSApp.occlusionState.contains(.visible) { core.refreshIfChanged() }
                }
        }
        .defaultSize(width: 1280, height: 800).windowStyle(.hiddenTitleBar)
        .commands { MacCommands() }
        MacDetailScene()
    }

    /// Tema scelto nelle impostazioni (`appearance.scheme`): sistema, chiaro o scuro.
    static func scheme(_ core: CoreStore) -> ColorScheme? {
        switch core.setting("appearance.scheme") { case "dark": return .dark; case "light": return .light; default: return nil }
    }
}
#endif
