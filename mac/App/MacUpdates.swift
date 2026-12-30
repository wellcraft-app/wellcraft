#if os(macOS)
import SwiftUI
import AppKit
#if canImport(Sparkle)
import Sparkle
#endif

// Aggiornamenti di Desk. Dopo che le condizioni d'uso sono state accettate, a ogni apertura l'app cerca una versione nuova su wellcraft.eu, la scarica,
// ne controlla la firma e lo dice. La installa quando la persona chiude WellCraft o preme «Aggiorna e riapri». Mai da sola a app aperta.
// Sparkle c'è solo nelle build fatte da scripts/rilascio-desk.sh: nelle altre `available` è falso e non si vede nulla.

@MainActor
final class DeskUpdates: NSObject, ObservableObject {
    static let shared = DeskUpdates()

    /// Versione già scaricata e controllata, pronta da installare.
    @Published private(set) var ready: String?
    @Published private(set) var canCheck = false
    /// L'avviso all'apertura: una volta per versione, e mai sopra un allenamento o una scheda aperta. Il pulsante nella barra resta comunque.
    @Published var news: String?
    private var announced: String?
    /// Perché «Aggiorna e riapri» non è partito.
    @Published private(set) var note: String?
    private var install: (() -> Void)?

    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    /// Copia di prova di scripts/prova-aggiornamento-desk.sh: la chiave è nell'Info.plist firmato, le build vere non l'hanno.
    static let isTest = Bundle.main.object(forInfoDictionaryKey: "WCProvaAggiornamento") != nil

    /// La copia di prova si apre solo con un archivio scelto a mano: senza, si chiude prima di toccare qualunque dato.
    static func refuseStrayTest() {
        if isTest, !ProcessInfo.processInfo.arguments.contains("--db") { exit(78) }
    }

    /// Un aggiornamento riapre l'app: non durante un allenamento, né con una scheda aperta che si sta compilando.
    private var busy: String? {
        let core = CoreStore.shared
        if core.openError == nil, !core.get("training.workout.active").isNull { return L10n.s("C'è un allenamento in corso: aggiorna quando l'hai finito.") }
        if NSApp.windows.contains(where: { $0.attachedSheet != nil }) { return L10n.s("Prima chiudi la scheda aperta.") }
        return nil
    }

    func installNow() {
        note = busy
        if note == nil { install?() }
    }

    #if canImport(Sparkle)
    private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
    private var started = false

    /// Serve la chiave pubblica con cui si riconoscono gli aggiornamenti. Mai con un archivio di prova o nelle catture.
    let available: Bool = {
        guard let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String, !key.isEmpty, !CraftLaunch.capture else { return false }
        return !CraftLaunch.isTrial || DeskUpdates.isTest
    }()

    func start() {
        guard available, !started else { return }
        started = true
        // Le prove girano sul Mac di chi lavora: niente finestra e niente icona nel Dock.
        if Self.isTest {
            NSApp.setActivationPolicy(.prohibited); NSApp.windows.forEach { $0.alphaValue = 0 }
            NotificationCenter.default.addObserver(forName: NSApplication.didUpdateNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { NSApp.windows.forEach { $0.alphaValue = 0 } } }
        }
        let u = controller.updater
        do { try u.start() } catch { log("non parte: \(error.localizedDescription)"); return }
        u.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        look()
        // Solo nella copia di prova: ciò che la persona farebbe con i pulsanti.
        if Self.isTest, CraftLaunch.args.contains("--controlla-ora") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.log("chiesto dalla persona"); self.check() }
        }
        if Self.isTest, CraftLaunch.args.contains("--accetta-condizioni") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { let w = DeskTerms.words; DeskTermsRecord.shared.accept(w); self.log("condizioni accettate \(w.print)"); self.look() }
        }
    }

    /// A ogni apertura, non solo una volta al giorno. Se la persona ha spento il controllo, non parte nessuna richiesta.
    /// Prima delle condizioni d'uso nemmeno: lo ferma `mayPerform`, che vale anche per il controllo giornaliero. Si riprova appena accettate.
    func look() {
        guard started, controller.updater.automaticallyChecksForUpdates else { return }
        controller.updater.checkForUpdatesInBackground()
    }

    func check() { controller.updater.checkForUpdates() }

    var automatic: Bool {
        get { available && controller.updater.automaticallyChecksForUpdates }
        set { objectWillChange.send(); controller.updater.automaticallyChecksForUpdates = newValue }
    }
    #else
    let available = false
    func start() {}
    func look() {}
    func check() {}
    var automatic = false
    #endif

    private func log(_ s: String) { if Self.isTest { print("AGGIORNAMENTO \(s)"); fflush(stdout) } }
}

#if canImport(Sparkle)
extension DeskUpdates: SPUUpdaterDelegate {
    /// Durante un allenamento non si cerca nulla: nessuna finestra può comparire in mezzo a una serie.
    /// Prima che le condizioni d'uso siano accettate nessuna richiesta parte da sola; «Controlla aggiornamenti…» sì, perché la chiede la persona.
    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        if updateCheck != .updates, DeskTermsRecord.shared.needed {
            log("rimandato: condizioni da accettare")
            throw NSError(domain: "it.wellcraft.aggiornamenti", code: 2)
        }
        if CoreStore.shared.openError == nil, !CoreStore.shared.get("training.workout.active").isNull {
            log("rimandato: allenamento in corso")
            throw NSError(domain: "it.wellcraft.aggiornamenti", code: 1, userInfo: [NSLocalizedDescriptionKey: L10n.s("C'è un allenamento in corso: aggiorna quando l'hai finito.")])
        }
    }

    /// Scaricata e controllata in silenzio. Si installa alla chiusura dell'app; `immediateInstallHandler` la anticipa.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        install = immediateInstallHandler
        ready = item.displayVersionString
        log("pronta \(item.displayVersionString)")
        if announced != ready, busy == nil { announced = ready; news = ready; log("annunciata \(item.displayVersionString)") }
        if Self.isTest, CraftLaunch.args.contains("--aggiorna-subito") { installNow(); if let note { log("fermo: \(note)") } }
        return true
    }

    /// Dalla finestra di «Controlla aggiornamenti»: se intanto è cominciato un allenamento, si aspetta il pulsante.
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard let why = busy else { return false }
        install = installHandler; ready = item.displayVersionString; note = why
        return true
    }

    /// Chi riapre l'app è un altro processo, fuori dall'isolamento delle prove: la copia di prova non si riapre da sola.
    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool { !Self.isTest }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        let e = error as NSError
        log("interrotto: \(e.domain) \(e.code) \(e.localizedDescription)")
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) { log("controllo finito") }
}
#endif

// MARK: - Avviso

/// «È disponibile un nuovo aggiornamento». Invio sceglie «Più tardi»: chi sta scrivendo non si trova l'app chiusa.
struct DeskUpdateNews: ViewModifier {
    @ObservedObject private var updates = DeskUpdates.shared
    func body(content: Content) -> some View {
        content.background {
            Color.clear.alert("È disponibile un nuovo aggiornamento", isPresented: Binding(get: { updates.news != nil && !DeskUpdates.isTest }, set: { if !$0 { updates.news = nil } }), presenting: updates.news) { _ in
                Button("Aggiorna e riapri") { updates.news = nil; updates.installNow() }
                Button("Più tardi", role: .cancel) { updates.news = nil }.keyboardShortcut(.defaultAction)
            } message: { v in Text("La versione \(v) è pronta. Con «Più tardi» si installa quando chiudi l'app.") }
        }
    }
}

// MARK: - Pulsanti

/// Menu WellCraft Desk. Resta attivo anche quando l'archivio non si apre: una versione nuova può essere la soluzione.
struct DeskUpdateMenu: View {
    @ObservedObject private var updates = DeskUpdates.shared
    var body: some View {
        if updates.available {
            if updates.ready != nil { Button("Aggiorna e riapri") { updates.installNow() } }
            else { Button("Controlla aggiornamenti…") { updates.check() }.disabled(!updates.canCheck) }
        }
    }
}

/// In fondo alla barra laterale, solo quando una versione nuova è pronta.
struct DeskUpdateButton: View {
    var small = false
    @ObservedObject private var updates = DeskUpdates.shared
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if let v = updates.ready {
            let t = CraftTheme(dark: scheme == .dark)
            Button { updates.installNow() } label: {
                HStack(spacing: 11) {
                    Image(systemName: "arrow.down.circle").deskType(.head).frame(width: 20, height: 20)
                    if !small {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Aggiorna e riapri").deskType(.body, .semibold)
                            Text(updates.note ?? String(localized: "La versione \(v) è pronta")).deskType(.note).foregroundStyle(t.sub).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                    }
                }.foregroundStyle(t.ink).padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 56)
                    .background(t.surface, in: RoundedRectangle(cornerRadius: 18)).contentShape(RoundedRectangle(cornerRadius: 18))
            }.buttonStyle(CraftPressStyle(scale: 0.98)).padding(.bottom, 8)
                .accessibilityLabel("Aggiorna e riapri").accessibilityValue(updates.note ?? String(localized: "La versione \(v) è pronta"))
                .help(updates.note ?? String(localized: "La versione \(v) è pronta"))
        }
    }
}

struct DeskUpdateCard: View {
    @ObservedObject private var updates = DeskUpdates.shared
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if updates.available {
            let t = CraftTheme(dark: scheme == .dark)
            MacCard(title: "Aggiornamenti", icon: "arrow.down.circle", area: .today) {
                HStack {
                    Text("Cerca aggiornamenti all'apertura").deskType(.body); Spacer()
                    Toggle("Cerca aggiornamenti all'apertura", isOn: Binding(get: { updates.automatic }, set: { updates.automatic = $0 })).toggleStyle(DeskSwitch(bare: true)).accessibilityLabel("Cerca aggiornamenti all'apertura")
                }
                Text("WellCraft chiede a wellcraft.eu se c'è una versione nuova e la scarica. Il sito riceve indirizzo di rete, ora, versione dell'app e lingua, mai ciò che scrivi.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(String(localized: "Versione \(DeskUpdates.version)")).deskType(.note).foregroundStyle(t.sub); Spacer()
                    if updates.ready != nil { Button("Aggiorna e riapri") { updates.installNow() }.buttonStyle(.deskPrimary) }
                    else { Button("Controlla ora") { updates.check() }.buttonStyle(.deskLink).disabled(!updates.canCheck) }
                }
                if let note = updates.note { Text(note).deskType(.note).foregroundStyle(t.sub) }
            }
        }
    }
}
#endif
