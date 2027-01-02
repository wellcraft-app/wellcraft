#if os(macOS) || !WC_STORE
import SwiftUI

// Le voci di Salute nella guida iniziale. In un file suo: nella versione pubblica non ne resta neanche il testo.

enum HealthGuide {
    static let items: [GuideItem] = [
        GuideItem("areas.health", .areas, .shown, delicate: true),
        GuideItem("sistema.apple_salute", .mind, .more, on: .phone, travels: false, delicate: true, area: .health),
        GuideItem("docs.folder.*", .mind, .more, on: .mac, travels: false, area: .health),
        GuideItem("reminders.deadlines", .reminders, .more, area: .health),
    ]
    static var areas: String { L10n.s("WellCraft tiene insieme allenamento, pasti, diario e salute. Accendi solo ciò che ti serve: ciò che spegni non perde i dati.") }
    /// Il passo dice solo delle aree accese.
    static func title(diary: Bool) -> String { diary ? "Diario e Salute" : "Salute" }
    static func text(diary: Bool) -> String {
        diary ? L10n.s("Nel Diario scrivi, fai il check-in e ti prendi una pausa. In Salute tieni misure, visite, scadenze e documenti. WellCraft registra e mostra: non dà voti e non fa diagnosi.")
            : L10n.s("In Salute tieni misure, visite, scadenze e documenti. WellCraft registra e mostra: non dà voti e non fa diagnosi.")
    }
}

struct HealthGuideArea: View {
    @ObservedObject var m: GuideModel
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        MoreToggleRow(icon: "health", area: .health, title: "Salute", detail: "Misure, visite, documenti", isOn: Binding(get: { m.on(.health) }, set: { core.setPref("areas.health", $0 ? "true" : "false") }))
    }
}

/// Sotto «Altre opzioni» del passo di Diario e Salute.
struct HealthGuideMore: View {
    @ObservedObject var m: GuideModel
    @EnvironmentObject private var core: CoreStore
    @State private var note: String?
    @State private var busy = false
    #if os(macOS)
    @State private var folder = DocFolder.url(.health)
    #endif
    var body: some View {
        #if os(macOS)
        if m.shows("docs.folder.*") {
            MoreCard(spacing: 12) {
                MoreRow(icon: "doc", title: folder == nil ? "Guarda una cartella di documenti" : "Smetti di guardare la cartella",
                        detail: folder?.lastPathComponent ?? L10n.s("I file nuovi compaiono in «Importa documenti». Restano dove sono."), chevron: folder == nil) { folder == nil ? pick() : keep(nil) }
            }
        }
        #elseif canImport(HealthKit)
        if m.shows("sistema.apple_salute"), HealthKitBridge.available {
            MoreCard(spacing: 12) {
                MoreRow(icon: "health", title: "Leggi da Apple Salute", detail: note ?? L10n.s("Scegli tu cosa leggere: peso, pressione, frequenza, glicemia, temperatura, saturazione."), chevron: !busy) { read() }.disabled(busy)
            }
        }
        #endif
    }
    #if os(macOS)
    private func pick() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = L10n.s("Guarda questa cartella")
        if p.runModal() == .OK, let u = p.url { keep(u) }
    }
    private func keep(_ u: URL?) { DocFolder.set(u, .health); folder = DocFolder.url(.health) }
    #elseif canImport(HealthKit)
    private func read() {
        busy = true; note = nil
        Task {
            switch await HealthKitBridge.importRecent(core) {
            case .success(let r): m.touch(); note = r.added == 0 ? L10n.s("Nessun valore nuovo in Apple Salute.") : String(localized: "Valori aggiunti da Apple Salute: \(r.added).")
            case .failure(let e): note = L10n.s(e.message)
            }
            busy = false
        }
    }
    #endif
}

/// Gli avvisi delle scadenze: partono accesi, ma il permesso del sistema si chiede solo toccando la riga.
struct HealthGuideDeadlines: View {
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        MoreToggleRow(title: "Scadenze di Salute", detail: "Avvisano solo se le notifiche sono consentite.", isOn: Binding(get: { core.prefs.bool("reminders.deadlines", true) }, set: { on in
            core.perform("settings.set", ["key": "reminders.deadlines", "value": on ? "true" : "false"])
            Task {
                if on, !JournalReminders.testing { _ = await HealthReminders.requestIfNeeded() }
                await HealthReminders.sync(core)
            }
        }))
    }
}
#endif
