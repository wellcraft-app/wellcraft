import SwiftUI
import Combine

// Gestionale nativo per Mac.
// Una sola app, stesso nucleo, stessi dati e stesso MCP: su Mac la radice è questo guscio, su iPhone resta CraftRootView.
//
// Struttura: barra laterale nello stile della barra del telefono (aree e viste) · pagina. Il ruolo scelto (Persona, Professionista,
// Entrambi) sta nel nucleo come impostazione «app.role» e decide quali aree si vedono.

// MARK: - Ruolo

enum MacRole: String, CaseIterable, Identifiable {
    case person, professional, both
    var id: String { rawValue }
    var title: String {
        switch self { case .person: return "Persona"; case .professional: return "Professionista"; case .both: return "Entrambi" }
    }
    /// Prima versione minima: c'è solo la persona, quindi nessuna scelta.
    static var choices: [MacRole] { CraftStore.hidesUnfinished ? [] : allCases }
    var showsPerson: Bool { self != .professional }
    var showsProfessional: Bool { self != .person }
}

extension CoreStore {
    /// Ruolo scelto sul Mac. Se manca l'impostazione vale «Persona».
    var macRole: MacRole { CraftStore.hidesUnfinished ? .person : MacRole(rawValue: get("settings.get", ["key": "app.role"])["value"].str) ?? .person }
    func setMacRole(_ role: MacRole) { perform("settings.set", ["key": "app.role", "value": role.rawValue]) }
}

// MARK: - Aree e viste

enum MacArea: String, CaseIterable, Identifiable, Codable, Hashable {
    case today, training, nutrition, health, mind, more, clients, review, agenda
    var id: String { rawValue }
    static let person: [MacArea] = [.today, .training, .nutrition, .health, .mind, .more]
    static let professional: [MacArea] = [.clients, .review, .agenda]

    init(craft a: CraftArea) { self = MacArea(rawValue: a.rawValue) ?? .more }
    var title: String {
        switch self { case .clients: return "Clienti"; case .review: return "Da validare"; case .agenda: return "Agenda"; default: return craft.title }
    }
    /// Icone di linea del telefono.
    var icon: String {
        switch self { case .clients: return "people"; case .review: return "cert"; case .agenda: return "calendar"; default: return craft.icon }
    }
    /// Colore d'area del design system v6 (cobalto, muschio, prugna); le altre aree restano neutre.
    var craft: CraftArea { CraftArea(rawValue: rawValue) ?? .more }
    /// Nella barra c'è solo l'area: le altre viste si aprono dalla sua pagina o da ⌘K.
    var views: [MacView] { MacView.allCases.filter { $0.area == self && !$0.retired && !(CraftStore.hidesUnfinished && [.healthConsents, .healthAccess].contains($0)) } }
    var home: MacView { views[0] }
}

enum MacView: String, CaseIterable, Identifiable, Codable, Hashable {
    case todayDay, todayWeek, todayAdherence, todayOverview
    case trainHome, trainStrength, trainCardio, trainSports, trainIntervals, trainMobility, trainHistory, trainExercises, trainPrograms, trainLibrary, trainMeasures, trainWorkout, trainProgress, trainRun, trainTimers, trainDocs, trainTotals
    case nutHome, nutDiary, nutWeek, nutFoods, nutSaved, nutGoals, nutHydration, nutShopping, nutPlan, nutPantry, nutFast, nutDocs, nutSteps, nutTotals
    case healthOverview, healthMeasures, healthAppointments, healthDeadlines, healthDocuments, healthConsents, healthJournal, healthAccess
    case mindHome, mindCheckin, mindWrite, mindPlan, mindPeople
    case moreHome, sync, aiStatus, aiWritten, aiLog, settings
    case clients, review, agenda
    var id: String { rawValue }

    var area: MacArea {
        switch self {
        case .todayDay, .todayWeek, .todayAdherence, .todayOverview: return .today
        case .trainHome, .trainStrength, .trainCardio, .trainSports, .trainIntervals, .trainMobility, .trainHistory, .trainExercises, .trainPrograms, .trainLibrary, .trainMeasures, .trainWorkout,
             .trainProgress, .trainRun, .trainTimers, .trainDocs, .trainTotals: return .training
        case .nutHome, .nutDiary, .nutWeek, .nutFoods, .nutSaved, .nutGoals, .nutHydration, .nutShopping, .nutPlan, .nutPantry, .nutFast, .nutDocs, .nutSteps, .nutTotals: return .nutrition
        case .healthOverview, .healthMeasures, .healthAppointments, .healthDeadlines, .healthDocuments, .healthConsents, .healthJournal, .healthAccess: return .health
        case .mindHome, .mindCheckin, .mindWrite, .mindPlan, .mindPeople: return .mind
        case .moreHome, .sync, .aiStatus, .aiWritten, .aiLog, .settings: return .more
        case .clients: return .clients; case .review: return .review; case .agenda: return .agenda
        }
    }
    var title: String {
        switch self {
        case .todayDay: return "Panoramica"; case .todayOverview: return "Stato delle aree"; case .todayWeek: return "Settimana"; case .todayAdherence: return "Aderenza"
        case .trainHome, .nutHome, .mindHome, .moreHome: return "Panoramica"; case .sync: return "Sincronizzazione"
        case .mindCheckin: return "Check-in di oggi"; case .mindWrite: return "Scrivi o fai una pausa"
        case .mindPlan: return "Il tuo piano"; case .mindPeople: return "Persone a cui rivolgerti"
        case .trainStrength: return "Pesistica"; case .trainCardio: return "Cardio"; case .trainSports: return "Altri sport"; case .trainIntervals: return "Timer"; case .trainMobility: return "Mobilità"
        case .trainPrograms: return "Schede"; case .trainHistory: return "Storico"; case .trainProgress: return "Progressi"; case .trainExercises: return "Tutti gli esercizi"
        case .trainLibrary: return "Libreria esercizi"; case .trainMeasures: return "Misure del corpo"
        case .trainWorkout: return "Seduta"; case .trainRun: return "Corsa"; case .trainTimers: return "Timer e allungamento"
        case .nutDiary: return "Pasti del giorno"; case .nutWeek: return "Settimana dei pasti"
        case .nutFoods: return "Alimenti"; case .nutSaved: return "Ricette e pasti"; case .nutGoals: return "Obiettivi"; case .nutSteps: return "Passi"; case .nutTotals, .trainTotals: return "Totali importati"; case .nutHydration: return "Acqua"; case .nutFast: return "Digiuno intermittente"; case .nutShopping: return "Lista della spesa"; case .nutPlan: return "Piano alimentare"; case .nutPantry: return "Credenza"
        case .healthOverview: return "Panoramica"; case .healthMeasures: return "Misure"; case .healthAppointments: return "Appuntamenti"
        case .healthDeadlines: return "Scadenze"; case .healthDocuments: return "Documenti"; case .healthConsents: return "Consensi"; case .healthJournal: return "Note"; case .healthAccess: return "Registro accessi"
        case .trainDocs, .nutDocs: return "Documenti"
        case .aiStatus: return "La tua IA"; case .aiWritten: return "Scritto dalla tua IA"; case .aiLog: return "Registro della tua IA"
        case .clients: return "Clienti"; case .review: return "Da validare"; case .agenda: return "Agenda"
        case .settings: return "Preferenze"
        }
    }
    /// La pagina da cui si apre questa: ci si torna con la freccia accanto al titolo.
    var parent: MacView? {
        switch self {
        case .aiWritten: return .moreHome
        case .trainPrograms, .trainLibrary, .trainExercises: return .trainStrength
        default: return isHome || tabbed || area.home == self ? nil : area.home
        }
    }
    /// Le parti di Allenamento e di Nutrizione, sempre visibili nella testata: cambiandole resta ferma la testata.
    var tabbed: Bool { DeskTabs.all(area).contains { $0.view == self } }
    /// Il titolo della testata: con le schede è quello dell'area.
    var heading: String { tabbed ? area.title : title }
    /// Come si chiama la pagina a cui si torna.
    var back: String { self == area.home ? area.title : title }
    /// Dove portano i collegamenti a una pagina tolta.
    var successor: MacView {
        switch self {
        case .trainProgress: return .trainStrength
        case .trainRun: return .trainCardio
        case .trainTimers: return .trainIntervals
        default: return area.home
        }
    }
    /// Pagine tolte: il loro contenuto sta nella pagina dell'area. I collegamenti di prima arrivano lì (`MacNavigator.show`).
    var retired: Bool { [.todayWeek, .todayOverview, .todayAdherence, .trainTimers, .trainProgress, .trainRun, .nutDiary, .nutWeek, .nutHydration, .nutFast,
        .healthMeasures, .healthAppointments, .healthDeadlines, .healthJournal, .healthDocuments, .healthConsents, .healthAccess, .mindCheckin, .mindWrite, .aiStatus, .sync].contains(self) }
    /// Panoramica dell'area: la sezione del telefono più una colonna da scrivania.
    var isHome: Bool { [.todayDay, .trainHome, .nutHome, .healthOverview, .mindHome, .moreHome].contains(self) }
    /// Viste che disegnano da sole la testata (azioni o ricerca); alle altre la mette MacDetail.
    var hasBar: Bool {
        isHome || tabbed || [.todayOverview, .todayWeek, .todayAdherence, .trainExercises, .trainPrograms, .trainWorkout, .trainHistory, .trainLibrary, .nutDiary, .nutWeek, .nutFoods, .nutSaved, .nutPlan, .trainDocs, .nutDocs, .healthAppointments, .healthDeadlines, .healthDocuments, .healthJournal, .healthConsents, .mindHome, .mindCheckin, .mindWrite, .mindPlan, .mindPeople, .clients, .agenda].contains(self)
    }
}

// MARK: - Navigatore (uno per finestra)

@MainActor
final class MacNavigator: ObservableObject {
    @Published var view: MacView = .todayDay
    /// Settimana del diario rispetto a quella corrente (0 = questa, -1 = la scorsa).
    @Published var weekOffset = 0
    /// Giorno del diario rispetto a oggi.
    @Published var dayOffset = 0
    /// Le bozze delle schede come questa finestra le ha lette o scritte per ultima, per chiave.
    var drafts: [String: String] = [:]
    /// Cresce a ogni richiesta «Nuova scheda» (menu, scorciatoia): l'editor dei programmi la ascolta.
    @Published var newProgramRequest = 0 {
        didSet {
            #if os(iOS)
            phoneProgram()
            #endif
        }
    }
    /// La richiesta arriva da «Genera una nuova programmazione»: la guida parte dalle domande.
    var programGuide = false
    /// Scheda da aprire nell'editor dei programmi.
    @Published var openProgram: String?
    /// Giorno della roadmap Psiche rispetto a oggi.
    @Published var mindOffset = 0
    /// Bozze di Psiche non ancora salvate: una per giorno, così una bozza non finisce mai su un altro giorno
    /// e resta se si cambia sezione. Non pubblicate: scrivere non ridisegna la finestra.
    var mindDrafts: [String: PsycheDraft] = [:]
    /// Lo stesso per ricette e pasti salvati: una bozza per voce («r12», «m0» per un pasto nuovo), con com'era quando si è aperta.
    var savedDrafts: [String: (now: MacSavedDraft, was: MacSavedDraft)] = [:]
    private var forget: AnyCancellable?
    /// Le finestre, anche quelle chiuse con una bozza dentro: la prossima che si apre la riprende.
    static let all = NSHashTable<MacNavigator>.weakObjects()
    private static var closed: [MacNavigator] = []
    /// Che cosa si perderebbe chiudendo l'app adesso.
    static var unsaved: [String] {
        let l = all.allObjects
        return [l.contains { !$0.mindDrafts.isEmpty } ? L10n.s("Un check-in del Diario non è ancora salvato. Se esci, si perde.") : nil,
                l.contains { !$0.savedDrafts.isEmpty } ? L10n.s("Una ricetta o un pasto non è ancora salvato. Se esci, si perde.") : nil].compactMap { $0 }
    }
    /// La finestra si chiude.
    func close() { if !Self.closed.contains(where: { $0 === self }) { Self.closed.append(self) } }
    /// Il navigatore di una finestra nuova, con le bozze di quelle chiuse.
    static func opened() -> MacNavigator {
        let n = MacNavigator(); n.adopt(); return n
    }
    /// Una finestra di una sola vista riprende le bozze della sua area.
    static func opened(_ area: MacArea) -> MacNavigator {
        let n = MacNavigator(); n.adopt(mind: area == .mind || area == .today, saved: area == .nutrition); return n
    }
    /// Prende le bozze delle finestre chiuse, senza coprire le proprie: quelle restano fra le chiuse, e uscendo si chiede.
    private func adopt(mind: Bool = true, saved: Bool = true) {
        for c in Self.closed.reversed() where c !== self {
            if mind { for (k, v) in c.mindDrafts where mindDrafts[k] == nil { mindDrafts[k] = v; c.mindDrafts[k] = nil } }
            if saved { for (k, v) in c.savedDrafts where savedDrafts[k] == nil { savedDrafts[k] = v; c.savedDrafts[k] = nil } }
        }
        Self.closed.removeAll { $0.mindDrafts.isEmpty && $0.savedDrafts.isEmpty }
    }
    init() { Self.all.add(self); forget = NotificationCenter.default.publisher(for: OpenDrafts.gone).sink { [weak self] _ in MainActor.assumeIsolated { self?.mindDrafts = [:]; self?.savedDrafts = [:] } } }
    /// ⌘K ed elenco delle scorciatoie: solo nella finestra principale.
    @Published var palette = false
    @Published var shortcuts = false
    var main = false
    #if os(iOS)
    weak var router: CraftRouter?
    #endif
    var area: MacArea { view.area }

    /// Con modifiche non salvate in un riquadro aperto, prima decide la persona.
    func go(_ a: MacArea) { DeskUnfold.shared.leave { self.turn(to: a.home) } }
    /// Sul Mac cambia la pagina della finestra; sul telefono la sezione, oppure si apre una schermata sopra (`PhoneNav.swift`).
    private func turn(to v: MacView) {
        #if os(iOS)
        phone(v)
        #else
        // Prima che la pagina si apra: una già aperta non vedrebbe la bozza e la coprirebbe.
        if main, v != view { adopt() }
        view = v
        #endif
    }
    func show(_ v: MacView) { DeskUnfold.shared.leave { self.arrive(v) } }
    private func arrive(_ v: MacView) {
        #if os(macOS) || !WC_STORE
        HealthSpot.shared.ask(for: v)
        #endif
        nutritionSpot = v == .nutHydration ? "acqua" : v == .nutFast ? "digiuno" : nil
        if v == .sync { settings = .sync }
        if v != .trainExercises { exercise = nil }
        var to = v.retired ? v.successor : v
        // «Seduta» esiste solo con una seduta aperta: senza, si torna alla Panoramica.
        if to == .trainWorkout, CoreStore.shared.get("training.workout.active").isNull { to = .trainHome }
        turn(to: to)
    }
    /// Il riquadro di Impostazioni da aprire: Sincronizzazione, Privacy… non sono più pagine.
    @Published var settings: SettingsTile?
    func open(_ s: SettingsTile) { DeskUnfold.shared.leave { self.turn(to: .moreHome); self.settings = s } }
    /// L'esercizio da mostrare in «Tutti gli esercizi»; nessuno: il più eseguito.
    @Published var exercise: Int?
    /// Chi cerca attrezzi, dischi o recupero arriva qui.
    @Published var gym = false
    /// «Acqua» e «Digiuno intermittente» sono riquadri: Nutrizione si apre su quello chiesto.
    @Published var nutritionSpot: String?
    #if os(iOS)
    /// Sul telefono `view` è la scheda di Allenamento; quella di Nutrizione si ricorda a parte, così passando da una sezione all'altra nessuna si perde.
    @Published var nutTab: MacView = .nutHome
    #endif
    /// ⌘[ e ⌘]: un giorno in Nutrizione (anche in Alimenti e Ricette, restando lì) e nel Diario, una settimana nel piano. Altrove, Spesa e Credenza comprese, non c'è un giorno da cambiare.
    func step(_ by: Int) { DeskUnfold.shared.leave { self.turn(by) } }
    private func turn(_ by: Int) {
        switch view.area {
        case .mind: turn(to: .mindHome); mindOffset = min(0, mindOffset + by)
        case .nutrition where view == .nutPlan: weekOffset += by
        case .nutrition where view == .nutFoods || view == .nutSaved: dayOffset += by
        case .nutrition where view == .nutShopping || view == .nutPantry: break
        case .nutrition: show(.nutHome); dayOffset += by
        default: break
        }
    }

    /// Ciò che una pagina deve aprire appena compare: la richiesta parte da Oggi, da «Registra» o da ⌘K, e la pagina la consuma con `take`.
    @Published var pending: TodayGo?
    /// Che cosa aprire nel Diario, chiesto da Oggi: una pagina da scrivere, una pausa, o tutte le pause.
    enum JournalGo { case write(String), pause(MacJournalPause?) }
    @Published var journal: JournalGo?
    func write(_ prompt: String) { DeskUnfold.shared.leave { self.mindOffset = 0; self.turn(to: .mindHome); self.journal = .write(prompt) } }
    func pause(_ p: MacJournalPause?) { DeskUnfold.shared.leave { self.mindOffset = 0; self.turn(to: .mindHome); self.journal = .pause(p) } }
    func ask(_ g: TodayGo) { DeskUnfold.shared.leave { self.send(g) } }
    private func send(_ g: TodayGo) {
        let core = CoreStore.shared
        #if os(iOS)
        if phone(g) { return }
        #endif
        switch g {
        case .session(let day): if core.perform("training.workout.start", ["program_day_id": day]) != nil { show(.trainWorkout) }; return
        case .resume: show(.trainWorkout); return
        case .activity: show(TrainAreas.on(core, .cardio) || !TrainAreas.on(core, .sports) ? .trainCardio : .trainSports)
        case .meal, .food, .weight: dayOffset = 0; show(.nutHome)
        case .appointment, .deadline, .measure, .visit: show(.healthOverview)
        case .checkin, .write: mindOffset = 0; show(.mindHome)
        }
        pending = g
    }
    /// La pagina di un'area prende la richiesta che la riguarda; una volta presa non si ripete.
    func take(_ mine: (TodayGo) -> Bool) -> TodayGo? {
        guard let p = pending, mine(p) else { return nil }
        pending = nil; return p
    }


    /// Argomenti di avvio per le catture: `--mac-view <vista>`, `--mac-week <n>`.
    func applyLaunchArguments() {
        if let raw = CraftLaunch.value("--mac-view"), let v = MacView(rawValue: raw) { show(v) }
        #if os(macOS)
        if let v = MacRenderState.view { show(v) }
        #endif
        if let n = CraftLaunch.value("--mac-week").flatMap(Int.init) { weekOffset = n }
    }
}

#if os(macOS)
private struct MacNavigatorKey: FocusedValueKey { typealias Value = MacNavigator }
extension FocusedValues {
    var macNav: MacNavigator? {
        get { self[MacNavigatorKey.self] }
        set { self[MacNavigatorKey.self] = newValue }
    }
}

// MARK: - Radice

struct MacRootView: View {
    @StateObject private var nav = MacNavigator.opened()
    @StateObject private var router = CraftRouter()
    @ObservedObject private var core = CoreStore.shared
    @ObservedObject private var local = DeskLocal.shared
    @ObservedObject private var ai = Assistant.shared
    @State private var width: CGFloat = 0
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let role = core.macRole
        // Lo spazio che la pagina avrà a movimento finito: chi si dispone in colonne lo sa subito, senza inseguire i fotogrammi.
        let free = width - DeskSidebar.width(local.collapsed), fits = free >= ai.width + AssistantDock.beside
        let docked = fits && ai.open(on: nav.view), room = width > 0 ? free - (docked ? ai.width : 0) : nil
        HStack(spacing: 0) {
            DeskSidebar(role: role)
            ZStack(alignment: .trailing) {
                DeskStage(current: nav.view).padding(.trailing, docked ? ai.width : 0).environment(\.deskRoom, room)
                AssistantDock()
            }
            .overlay(alignment: .bottomLeading) { DeskTimerPill().padding(22).animation(DeskMotion.pop, value: nav.view) }
        }
        .animation(DeskMotion.room, value: docked)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: fits, initial: true) { _, f in ai.fits = f }
        .allowsHitTesting(!nav.palette).accessibilityHidden(nav.palette)
        .overlay { if nav.palette { DeskPalette().transition(DeskMotion.popIn) } }
        .animation(DeskMotion.pop, value: nav.palette)
        .background(t.background)
        .ignoresSafeArea()
        .deskControls().foregroundStyle(t.ink)
        .modifier(MacWelcomeGate())
        .onAppear { DeskTimer.shared.wake() }.onDisappear { nav.close() }
        .sheet(isPresented: $nav.shortcuts) { DeskShortcutsSheet { nav.shortcuts = false } }
        .sheet(item: $router.sheet) { r in
            DeskPhone { DeskRoute(route: r) }.environmentObject(router).environmentObject(core).frame(width: 480, height: 720)
                .background { Button("") { router.sheet = nil }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
        }
        .environmentObject(nav).environmentObject(core).environmentObject(router)
        .focusedSceneValue(\.macNav, nav)
        .undoBar(bottom: 24).environmentObject(core)
        .alert(item: $core.failure) { f in Alert(title: Text("Non è riuscito"), message: Text(L10n.s(f.message))) }
        .modifier(EraseAsked())
        .frame(minWidth: 1040, minHeight: 640)
        .onAppear {
            if let r = MacRenderState.role ?? CraftLaunch.value("--mac-role").flatMap(MacRole.init(rawValue:)) { core.setMacRole(r) }
            if let m = CraftLaunch.value("--mac-scheme") { core.put("appearance.scheme", m) }   // solo per le catture, con --demo
            nav.main = true
            router.divert = { [weak router] r in
                if r.area == .more, let s = SettingsTile(screen: r.screen) { nav.open(s) }
                else if r.area == .training, r.screen == "storico" { nav.show(.trainHistory) }
                else { router?.sheet = r }
                return true
            }
            #if DEBUG
            DeskSeed.run(core)
            MacDeskCheck.startIfRequested(nav, router)
            SharedLinkCheck.start { [weak nav] in nav?.show($0) }
            #endif
            if CraftLaunch.value("--mac-palette") != nil { nav.palette = true }
            nav.applyLaunchArguments()
            fitArea(core.macRole)
            router.area = nav.area.craft
            if let r = MacRenderState.route ?? CraftLaunch.value("--mac-route") {   // catture: apre una schermata del telefono («nutrition/credenza»)
                let parts = r.split(separator: "/", maxSplits: 1).map(String.init)
                if parts.count == 2, let a = CraftArea(rawValue: parts[0]) { router.open(parts[1], area: a) }
            }
        }
        .onChange(of: core.macRole) { _, r in fitArea(r) }
        // Una schermata del telefono che porta in un'altra area (per esempio da Oggi a «Peso e misure») la apre anche qui.
        .onReceive(router.areaWillChange) { a in if nav.area.craft != a { nav.go(MacArea(craft: a)) } }
        .onChange(of: nav.view) { _, v in
            if router.area != v.area.craft { router.select(v.area.craft) } else if !v.isHome { router.root() }
            if v.area == .more { SyncModel.shared.reload() }
        }
    }

    /// Se il ruolo nasconde l'area corrente, si passa alla prima visibile.
    private func fitArea(_ role: MacRole) {
        let visible = MacShellRules.visible(role)
        if !visible.contains(nav.area), let first = visible.first { nav.go(first) }
    }
}
#endif

enum MacShellRules {
    /// Come sul telefono: Aspetto › Aree visibili può nascondere Allenamento, Nutrizione, Salute e Psiche.
    @MainActor static func areas(_ core: CoreStore) -> [MacArea] {
        visible(core.macRole).filter { a in ![.training, .nutrition, .health, .mind].contains(a) || core.macBool("areas.\(a.rawValue)", default: true) }.filter { $0 != .health || !CraftStore.noHealth }
    }
    /// Aree raggiungibili in un ruolo, nell'ordine della barra laterale. «Altro» c'è sempre.
    static func visible(_ role: MacRole) -> [MacArea] {
        (role.showsPerson ? MacArea.person.dropLast() : []) + (role.showsProfessional ? MacArea.professional : []) + [.more]
    }
}

#if os(macOS)
// MARK: - Barra laterale: la barra del telefono, in verticale

/// Voce della barra raggiungibile da tastiera.
enum DeskSideKey: Hashable { case area(MacArea) }

struct DeskSidebar: View {
    let role: MacRole
    @EnvironmentObject private var nav: MacNavigator
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @Namespace private var pill
    @Namespace private var ringSpace
    @ObservedObject private var local = DeskLocal.shared
    @ObservedObject private var ai = Assistant.shared
    @ObservedObject private var sync = SyncModel.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// Tastiera (specifica Desk §3.1): ↑/↓ spostano l'anello di fuoco, Invio o spazio aprono la voce.
    @FocusState private var focused: Bool
    @State private var cursor: DeskSideKey?
    /// L'anello si vede solo a chi usa la tastiera: compare con Tab o le frecce, sparisce al primo clic.
    @State private var clicks: Any?
    @State private var pressed = false
    static func width(_ small: Bool) -> CGFloat { small ? 84 : 224 }
    /// Barra ridotta alle icone.
    private var small: Bool { local.collapsed }
    /// «Riduci trasparenza»: superficie piena al posto del vetro. In Debug si forza con `--mac-reduce-transparency`.
    private var solid: Bool {
        #if DEBUG
        if CraftLaunch.args.contains("--mac-reduce-transparency") { return true }
        #endif
        return reduceTransparency
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 0) {
            let toggle = Button { local.collapsed.toggle() } label: { Image(systemName: "sidebar.left").deskType(.body).foregroundStyle(t.sub) }
                .buttonStyle(.deskIcon).help("\(small ? L10n.s("Apri") : L10n.s("Riduci")) la barra (\(DeskKey.sidebar.text))").accessibilityLabel(L10n.s(small ? L10n.s("Apri la barra laterale") : L10n.s("Riduci la barra laterale")))
            Group {
                if small { VStack(spacing: 10) { CraftLogoMark(lineWidth: 2.8).frame(width: 27, height: 19); toggle }.frame(maxWidth: .infinity).padding(.bottom, 8) }
                else {
                    HStack(spacing: 9) {
                        CraftLogoMark(lineWidth: 2.8).frame(width: 27, height: 19)
                        Text("WellCraft").deskType(.head, .semibold).tracking(-0.4)
                        Spacer(minLength: 0); toggle
                    }.padding(.leading, 12).padding(.bottom, 12)
                }
            }.padding(.top, 44)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(MacShellRules.areas(core)) { a in
                        areaRow(a, t)
                    }
                }.padding(.bottom, 10).padding(.top, 3).padding(.horizontal, 3)   // l'anello di fuoco sta dentro lo scorrimento
                .focusable(interactions: .edit).focused($focused).focusEffectDisabled()
                .onKeyPress(.upArrow) { move(-1) }
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.return) { activate() }
                .onKeyPress(.space) { activate() }
                .accessibilityElement(children: .contain).accessibilityLabel("Barra laterale")
            }.padding(.horizontal, -3)
            DeskUpdateButton(small: small)
            DeskSyncButton(small: small)
        }
        .padding(.horizontal, 10).padding(.bottom, 10).frame(width: Self.width(small))
        .background {
            let shape = UnevenRoundedRectangle(bottomTrailingRadius: 26, topTrailingRadius: 26)
            // Nelle catture fuori schermo il vetro non si disegna: un colore pieno equivalente.
            Group {
                if solid { shape.fill(t.surface) }
                else if CraftLaunch.capture { shape.fill(t.surface.opacity(t.dark ? 0.55 : 0.72)) } else { shape.fill(.regularMaterial) }
            }.overlay(shape.stroke(.white.opacity(t.dark ? 0.10 : 0.9))).compositingGroup().shadow(color: .black.opacity(0.10), radius: 8, x: 2)
        }
        // Una sola curva per il riempimento, l'etichetta e le sottovoci: si muovono insieme.
        .animation(DeskMotion.slide, value: nav.view)
        .animation(DeskMotion.slide, value: cursor)
        .animation(DeskMotion.slide, value: focused)
        .animation(DeskMotion.room, value: local.collapsed)
        .onChange(of: focused) { _, f in
            if f, cursor == nil { cursor = current }
            // Premendo una voce il fuoco arriva da lì, anche se l'ultimo tasto toccato era Tab.
            if pressed { pressed = false; return }
            local.keyed = f && NSApp.currentEvent.map { $0.type == .keyDown && $0.keyCode == 48 } == true
        }
        .onAppear { if clicks == nil { clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { e in DeskLocal.shared.keyed = false; return e } } }
        .onDisappear { clicks.map(NSEvent.removeMonitor); clicks = nil }
        .onChange(of: nav.view) { _, _ in cursor = current }
    }

    // MARK: tastiera
    /// Voci nell'ordine in cui si vedono.
    private var keys: [DeskSideKey] {
        MacShellRules.areas(core).map { .area($0) }
    }
    private var current: DeskSideKey { .area(nav.area) }
    private func move(_ by: Int) -> KeyPress.Result {
        let k = keys
        guard !nav.palette, !k.isEmpty else { return .ignored }
        let i = k.firstIndex(of: cursor ?? current) ?? 0
        // La prima freccia, se l'anello non si vedeva, lo mostra già sulla voce accanto.
        local.keyed = true
        cursor = k[max(0, min(k.count - 1, i + by))]
        return .handled
    }
    private func activate() -> KeyPress.Result {
        guard !nav.palette else { return .ignored }
        open(cursor ?? current)
        return .handled
    }
    private func open(_ k: DeskSideKey) {
        router.root()
        switch k { case .area(let a): nav.go(a) }
    }
    /// Anello di fuoco sulla sezione scelta da tastiera, solo mentre la barra ha il fuoco. Una sola forma che scorre da una sezione all'altra.
    @ViewBuilder private func ring(_ a: MacArea, _ t: CraftTheme) -> some View {
        if focused, local.keyed, cursor == .area(a) {
            // Attaccato alla voce, senza stacco, e di un colore che non è né il suo né quello del fondo.
            RoundedRectangle(cornerRadius: 18).strokeBorder(t.accent(.today), lineWidth: 3).padding(-3)
                .matchedGeometryEffect(id: "ring", in: ringSpace)
                .transition(.asymmetric(insertion: .opacity, removal: .identity)).allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private func areaRow(_ a: MacArea, _ t: CraftTheme) -> some View {
        let on = nav.area == a, page = AssistantPage(rawValue: a.craft.rawValue)
        // La tua IA aspetta una conferma, o sta rispondendo, in una sezione che non si vede.
        let asks = !on && page.map(ai.asking.contains) == true, busy = !on && page.map(ai.busy.contains) == true
        let state = asks ? L10n.s("La tua IA aspetta la tua conferma") : busy ? L10n.s("La tua IA sta rispondendo") : nil
        // Un punto e una riga accanto a «Impostazioni», solo se la sincronizzazione ha bisogno di te.
        let notice = a == .more ? DeskSignal.problems(sync).first.map { L10n.s($0.title) } : nil
        return Button { local.keyed = false; pressed = !focused; focused = true; cursor = .area(a); open(.area(a)) } label: {
            HStack(spacing: 11) {
                CraftIcon(name: a.icon, size: 20)
                if !small {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(L10n.s(a.title)).deskType(.body, on ? .semibold : .medium)
                        if let notice { Text(notice).deskType(.note).opacity(0.75).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                }
            }.frame(maxWidth: .infinity)
            .foregroundStyle(on ? t.onAction : t.ink).padding(.horizontal, 12).frame(height: 44)
            .background {
                if on { RoundedRectangle(cornerRadius: 15).fill(t.action).matchedGeometryEffect(id: "pill", in: pill) }
            }.contentShape(Rectangle())
            .overlay { ring(a, t) }
            .overlay(alignment: small ? .topTrailing : .trailing) { if notice != nil { Circle().fill(on ? t.onAction : t.color(0xB3261E, 0xFFB4AB)).frame(width: 7, height: 7).padding(small ? 9 : 14).accessibilityHidden(true) } }
            .overlay(alignment: small ? .topTrailing : .trailing) { if asks { Circle().fill(page.map { t.accent($0.area) } ?? t.ink).frame(width: 8, height: 8).padding(small ? 9 : 14).accessibilityHidden(true) } else if busy { ProgressView().controlSize(.mini).padding(small ? 6 : 12).accessibilityHidden(true) } }
        }.buttonStyle(CraftPressStyle(scale: 0.98)).help(notice ?? state ?? L10n.s(small ? a.title : "")).accessibilityLabel(L10n.s(a.title)).accessibilityValue(notice ?? state ?? "").accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// «Sincronizza», sempre in vista in fondo alla barra: stato, ora dell'ultimo scambio ed esito.
struct DeskSyncButton: View {
    var small = false
    @ObservedObject private var sync = SyncModel.shared
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Button { sync.isLinked && sync.trouble?.rejected != true ? { Task { await sync.syncNow() } }() : nav.show(.sync) } label: {
            HStack(spacing: 11) {
                Group { if sync.busy { ProgressView().controlSize(.small) } else { CraftIcon(name: "sync", size: 20) } }.frame(width: 20, height: 20)
                if !small { VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.s(sync.busy ? L10n.s("Sincronizzo…") : L10n.s("Sincronizza"))).deskType(.body, .semibold)
                    Text(L10n.s(sync.shortStatus)).deskType(.note).foregroundStyle(sync.failed || sync.trouble != nil ? t.color(0xB3261E, 0xFFB4AB) : t.sub).lineLimit(2).multilineTextAlignment(.leading)
                    if let w = sync.waitingText { Text(w).deskType(.note).foregroundStyle(t.sub).lineLimit(2).multilineTextAlignment(.leading) }
                }
                Spacer(minLength: 0) }
                else if sync.failed || sync.trouble != nil { Circle().fill(t.color(0xB3261E, 0xFFB4AB)).frame(width: 7, height: 7) }
            }.foregroundStyle(t.ink).padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 56)
                .background(t.surface, in: RoundedRectangle(cornerRadius: 18)).contentShape(RoundedRectangle(cornerRadius: 18))
        }.buttonStyle(CraftPressStyle(scale: 0.98)).disabled(sync.busy)
            .accessibilityLabel("Sincronizza").accessibilityValue([L10n.s(sync.shortStatus), sync.waitingText].compactMap { $0 }.joined(separator: ". "))
            .help(L10n.s(small ? String(localized: "Sincronizza: \(sync.shortStatus)") : sync.isLinked ? L10n.s("Scambia i dati con l'iPhone (⇧⌘S)") : L10n.s("Collega l'iPhone")))
            .contextMenu { Button("Apri Sincronizzazione") { nav.show(.sync) } }
    }
}

// MARK: - Schermate del telefono dentro Desk

/// Le schermate di apple/App hanno i loro controlli: qui non valgono gli stili di Desk.
struct DeskPhone<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View { content.buttonStyle(.borderless).textFieldStyle(.plain).toggleStyle(.switch).tint(nil) }
}
struct DeskRoute: View {
    let route: ScreenRoute
    var body: some View {
        switch route.area {
        case .today: TodayScreen(id: route.screen)
        case .training: TrainingScreen(id: route.screen)
        case .nutrition: NutritionScreen(id: route.screen)
        case .health: HealthScreen(id: route.screen)
        case .mind: PsycheView()
        case .more: MoreScreen(id: route.screen)
        }
    }
}

// MARK: - Finestra di una sola vista

struct MacStandaloneView: View {
    let initial: MacView
    @StateObject private var nav: MacNavigator
    @StateObject private var router = CraftRouter()
    @ObservedObject private var core = CoreStore.shared
    @Environment(\.colorScheme) private var scheme

    init(initial: MacView) { self.initial = initial; _nav = StateObject(wrappedValue: MacNavigator.opened(initial.area)) }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        MacDetail(view: initial)
            .background(t.background).ignoresSafeArea()
            .deskControls().foregroundStyle(t.ink)
            .sheet(item: $router.sheet) { r in DeskPhone { DeskRoute(route: r) }.environmentObject(router).environmentObject(core).frame(width: 480, height: 720)
                .background { Button("") { router.sheet = nil }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) } }
            .environmentObject(nav).environmentObject(core).environmentObject(router)
            .focusedSceneValue(\.macNav, nav)
            .navigationTitle(L10n.s(initial.title))
            .preferredColorScheme(WellCraftMacApp.scheme(core))
            .frame(minWidth: 620, minHeight: 460)
            .alert(item: $core.failure) { f in Alert(title: Text("Non è riuscito"), message: Text(L10n.s(f.message))) }
            .onDisappear { nav.close() }
            .onAppear { router.area = initial.area.craft; router.divert = { [weak router] r in router?.sheet = r; return true } }
    }
}

struct MacDetailScene: Scene {
    var body: some Scene {
        WindowGroup("WellCraft Desk", id: "vista", for: MacView.self) { $view in
            DeskTermsFirst { MacStandaloneView(initial: view ?? .todayDay) }
        }
        .defaultSize(width: 900, height: 680).windowStyle(.hiddenTitleBar)
    }
}

// MARK: - Menu e scorciatoie

struct MacCommands: Commands {
    @FocusedValue(\.macNav) private var nav
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .appInfo) { DeskUpdateMenu() }
        CommandGroup(after: .newItem) {
            Button("Apri la vista in una finestra") { if let nav { openWindow(id: "vista", value: nav.view) } }
                .deskKey(.window).disabled(nav == nil)
            Button("Nuova scheda") {
                guard let nav else { return }
                nav.show(.trainPrograms); nav.newProgramRequest += 1
            }.deskKey(.newProgram).disabled(nav == nil)
        }
        CommandGroup(replacing: .appSettings) {
            Button("Impostazioni…") { nav?.show(.moreHome) }.deskKey(.settings).disabled(nav == nil)
            Button("Collega la tua IA…") { nav?.show(.moreHome) }.disabled(nav == nil)
        }
        CommandMenu("Vai") {
            Button("Cerca e vai…") { nav?.palette.toggle() }.deskKey(.palette).disabled(nav?.main != true)
            Divider()
            ForEach(Array(MacArea.person.enumerated()), id: \.element) { i, a in
                Button(L10n.s(a.title)) { nav?.go(a) }
                    .deskKey(.area(i, a))
                    .disabled(nav == nil || !MacShellRules.visible(CoreStore.shared.macRole).contains(a))
            }
            Divider()
            Button("Giorno o settimana precedente") { nav?.step(-1) }
                .deskKey(.previous).disabled(nav == nil)
            Button("Giorno o settimana successiva") { nav?.step(1) }
                .deskKey(.next).disabled(nav == nil)
            Button("Torna a oggi") { guard let nav else { return }; nav.weekOffset = 0; nav.dayOffset = 0; nav.mindOffset = 0 }
                .deskKey(.now).disabled(nav == nil)
        }
        if !CraftStore.hidesUnfinished { CommandMenu("Ruolo") {
            ForEach(Array(MacRole.choices.enumerated()), id: \.element) { i, r in
                Button(L10n.s(r.title + (CoreStore.shared.macRole == r ? "  ✓" : ""))) { CoreStore.shared.setMacRole(r) }
                    .deskKey(.role(i, r))
            }
        } }
        CommandGroup(replacing: .help) {
            Button("Scorciatoie da tastiera") { nav?.shortcuts = true }.deskKey(.shortcuts).disabled(nav?.main != true)
        }
        CommandGroup(after: .toolbar) {
            Button("Riduci o apri la barra laterale") { DeskLocal.shared.collapsed.toggle() }.deskKey(.sidebar).disabled(nav?.main != true)
            Button("Sincronizza ora") { if SyncModel.shared.isLinked { Task { await SyncModel.shared.syncNow() } } else { nav?.show(.sync) } }.deskKey(.sync).disabled(nav == nil)
            Button("Aggiorna i dati") { CoreStore.shared.refresh() }.deskKey(.refresh)
        }
    }
}
#endif
