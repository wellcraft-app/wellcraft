#if os(iOS)
import SwiftUI

// Il navigatore del Mac sul telefono. Le pagine chiedono le stesse viste; qui si decide se è una sezione della barra o una schermata
// da aprire sopra, con il ritorno dal bordo.

enum PhonePages {
    /// Le sezioni già costruite con le pagine del Mac. Nelle altre le richieste vanno ancora alla pagina di prima.
    static let shared: Set<CraftArea> = [.today, .training, .nutrition, .mind, .health, .more]
    private static let mark = "desk~"
    static func route(_ v: MacView) -> ScreenRoute { ScreenRoute(area: v.area.craft, screen: mark + v.rawValue) }
    static func view(_ r: ScreenRoute) -> MacView? { r.screen.hasPrefix(mark) ? MacView(rawValue: String(r.screen.dropFirst(mark.count))) : nil }
    /// Le viste che il telefono ha da sé: la seduta dal vivo con GPS e recupero, e ciò che non è ancora stato convertito.
    @MainActor static func screen(_ v: MacView) -> ScreenRoute? {
        switch v {
        case .trainWorkout: return ScreenRoute(area: .training, screen: "seduta")
        // Schede, catalogo e misure hanno già schermate fatte per una mano, con le stesse funzioni.
        case .trainPrograms: return ScreenRoute(area: .training, screen: "anteprima")
        case .trainMeasures: return ScreenRoute(area: .training, screen: "misure")
        case .nutGoals: return nutrition("obiettivi")
        case .nutSteps: return nutrition("passi")
        // Che cosa ha fatto la tua IA: un elenco solo, con «Annulla».
        case .aiLog, .aiWritten: return ScreenRoute(area: .more, screen: "s8c")
        default: return nil
        }
    }
    private static func nutrition(_ name: String, _ args: [String: String?] = [:]) -> ScreenRoute { ScreenRoute(area: .nutrition, screen: NutRoute.id(name, args)) }
}

extension MacNavigator {
    func back() { if let router, !router.path.isEmpty { router.path.removeLast() } }
    /// Nelle prove `--screen training/trainStrength` apre quella scheda.
    static let shared: MacNavigator = {
        let n = MacNavigator()
        if let v = CraftLaunch.value("--screen")?.split(separator: "/").last.flatMap({ MacView(rawValue: String($0)) }), v.tabbed { if v.area == .nutrition { n.nutTab = v } else { n.view = v } }
        return n
    }()
    func phone(_ v: MacView) {
        guard let router, v.area.craft.isAvailable else { return }
        if v.isHome || v.tabbed {
            if v.area == .training, view != v { view = v }
            if v.area == .nutrition, nutTab != v { nutTab = v }
            router.select(v.area.craft)
        } else if [.sync, .aiStatus, .settings].contains(v) {
            if v == .sync { settings = .sync }
            router.select(.more)   // sono riquadri di Impostazioni: la sincronizzazione si apre, il resto è già in vista
        } else if v == .trainLibrary {
            router.show("cerca", area: .training)
        } else {
            if v == .trainPrograms { LibBridge.shared.programId = openProgram.flatMap(Int.init); openProgram = nil }
            let r = PhonePages.screen(v) ?? PhonePages.route(v)
            if router.path.last != r { router.path.append(r) }
        }
    }
    /// «Nuova scheda» e «Genera una nuova programmazione»: la guida del telefono, al posto dell'elenco appena aperto.
    func phoneProgram() {
        guard let router else { return }
        programGuide = false
        if router.path.last?.screen == "anteprima" { router.path.removeLast() }
        router.open("nuovo", area: .training)
    }
    /// Vero se la richiesta la prende una schermata del telefono.
    func phone(_ g: TodayGo) -> Bool {
        guard let router else { return true }
        switch g {
        case .resume: router.go(.training, "seduta"); return true
        case .session(let day): TrainingRuntime.shared.chosenDay = day; router.go(.training, "prima"); return true
        // Un pasto pianificato si apre nella pagina, per confermarlo; altrimenti si aggiunge.
        case .meal(let m):
            let core = CoreStore.shared, items = core.get("nutrition.diary.day", ["date": core.today])["meals"].array.first { $0["meal"].str == m }?["items"].array ?? []
            if items.contains(where: { $0["planned"].int == 1 }) { return false }
            dayOffset = 0; router.go(.nutrition, NutRoute.id("aggiungi", ["meal": m])); return true
        case .food: dayOffset = 0; router.go(.nutrition, "aggiungi"); return true
        case .appointment where !PhonePages.shared.contains(.health), .deadline where !PhonePages.shared.contains(.health),
             .measure where !PhonePages.shared.contains(.health), .visit where !PhonePages.shared.contains(.health): router.ask(.health, g); return true
        case .checkin where !PhonePages.shared.contains(.mind), .write where !PhonePages.shared.contains(.mind): router.ask(.mind, g); return true
        default: return false
        }
    }
}

/// Una pagina del Mac aperta sopra la sezione: stessa fascia colorata, con la freccia per tornare.
struct PhoneDetail: View {
    let view: MacView
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        MacDetail(view: view).background(CraftTheme(dark: scheme == .dark).background.ignoresSafeArea())
            .scrollIndicators(.hidden)
    }
}
#endif
