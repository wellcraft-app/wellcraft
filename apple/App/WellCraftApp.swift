import SwiftUI

@main
struct WellCraftApp: App {
    private let session = DemoSession()
    #if os(macOS) || !WC_STORE
    private let doses: Void = DoseAction.listen()   // qui e non in `onAppear`: un tocco su «Preso» può avviare l'app senza finestra
    #endif
    @ObservedObject private var core = CoreStore.shared

    var body: some Scene {
        WindowGroup("WellCraft") {
            Group {
                if ProcessInfo.processInfo.arguments.contains("--technical-trial") { SessionView(session: session) }
                else if let e = core.openError { ArchiveClosedView(failure: e) }
                else { LaunchHost() }
            }
                // Tema: argomento di avvio, altrimenti la scelta in Impostazioni › Aspetto. Va tenuto qui:
                // senza questo modificatore la finestra Mac ripristinata non si riapre.
                #if os(iOS)
                // Dalla finestra e non con `preferredColorScheme`, che terrebbe nere ora e batteria anche sulle testate scure.
                .background(WindowTheme(scheme: CraftLaunch.scheme ?? MoreAppearance.scheme(core)))
                #else
                .preferredColorScheme(CraftLaunch.scheme ?? MoreAppearance.scheme(core))
                #endif
                // Date, numeri e selettori seguono la lingua dell'app (it/en), non quella del telefono.
                .environment(\.locale, L10n.locale)
                .frame(width: CraftLaunch.macCapture ? 390 : nil, height: CraftLaunch.macCapture ? 844 : nil)
                #if os(macOS)
                // La tua IA (server MCP) può aver scritto nell'archivio: si rilegge tornando nell'app.
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in core.refresh() }
                #else
                // Un giorno nuovo, a mezzanotte o riaprendo l'app il mattino dopo: le pagine non restano su ieri.
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification).merge(with: NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification))) { _ in core.refreshIfNewDay() }
                #endif
                .onAppear {
                    #if os(iOS)
                    PhoneKeyboard.start()
                    #endif
                    if core.openError == nil {
                        core.refreshIfNewDay()   // segna il giorno dell'avvio
                        MoreData.finishWipe(core)
                        SyncModel.shared.start()
                        DataFiles.cleanTemporary()
                        MoreData.pruneCopies(core)
                        FileKeeper.shared.start(core)
                        // Una visita scritta altrove avvisa anche se il telefono era spento quando è arrivata.
                        #if os(macOS) || !WC_STORE
                        if !CraftStore.noHealth, !CraftLaunch.isTrial { Task { await HealthReminders.sync(core) } }
                        #endif
                    }
                    Snapshot.scheduleIfRequested()
                    #if DEBUG && os(iOS)
                    CaptureFilm.start(); PhoneNoteCheck.start(); GuidePhoneCheck.start(); WeekPhoneCheck.start(); PhoneDeckCheck.start(); PhoneTabsCheck.start(); JournalCurveCheck.start(); PhoneRowsCheck.start(); TASessionCheck.start(); PhoneSettingsCheck.start(); PhoneFixesCheck.start(); SharedLinkCheck.start { MacNavigator.shared.show($0) }
                    #endif
                    // Verifica opt-in nel vero processo SwiftUI, senza screenshot.
                    if ProcessInfo.processInfo.arguments.contains("--verify-demo") {
                        precondition(session.sets.count == 3)
                        precondition(session.sets.map(\.repetitions) == [10, 8, 6])
                        precondition(session.sets.map(\.loadKg) == [40, 45, 50])
                        precondition(session.volumeKg == 1_060)
                        print("WELLCRAFT_DEMO_OK sets=3 volume_kg=1060")
                        fflush(stdout)
                    }
                }
        }
        #if os(macOS)
        .defaultSize(width: 430, height: 850)
        .windowResizability(CraftLaunch.macCapture ? .contentSize : .automatic)
        #endif
    }
}

#if os(iOS)
/// Il tema scelto in Impostazioni › Aspetto, sulla finestra intera: fogli e avvisi compresi.
private struct WindowTheme: UIViewRepresentable {
    let scheme: ColorScheme?
    final class Probe: UIView {
        var style = UIUserInterfaceStyle.unspecified { didSet { apply() } }
        override func didMoveToWindow() { super.didMoveToWindow(); apply() }
        private func apply() { if let window, window.overrideUserInterfaceStyle != style { window.overrideUserInterfaceStyle = style } }
    }
    func makeUIView(context: Context) -> Probe { let v = Probe(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v: Probe, context: Context) { v.style = scheme == .dark ? .dark : scheme == .light ? .light : .unspecified }
}
#endif
