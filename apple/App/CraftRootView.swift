import SwiftUI
import Combine

/// Un router e uno store «di sezione» per ognuna delle cinque sezioni; solo quelli della sezione in primo piano
/// ricevono gli aggiornamenti (vedi `CraftRouter.attach`, `CoreStore.attach`). Il lavoro pesante (agganciare, rileggere,
/// cambiare area) si fa a movimento finito, mai mentre le pagine si muovono.
@MainActor
final class SectionHubs: ObservableObject {
    struct Hub { let router: CraftRouter; let core: CoreStore }
    private(set) var hubs: [CraftArea: Hub] = [:]
    private var links: [AnyCancellable] = []
    let router = CraftRouter()
    let bar: SectionBar
    let deck: SectionDeckView
    /// Vero mentre router e pagine si stanno già allineando: il cambio di uno non deve ricomandare l'altro.
    private var committing = false
    /// Vero con una schermata aperta sopra la sezione.
    private var covered = false
    init(core: CoreStore = .shared) {
        bar = SectionBar(router.area); deck = SectionDeckView(router.area)
        for a in CraftArea.allCases { hubs[a] = Hub(router: CraftRouter(mirroring: router, area: a), core: core.sectionCopy()) }
        MacNavigator.shared.router = router
        activate(router.area)
        deck.content = { [weak self] a in
            guard let h = self?.hubs[a], let deck = self?.deck else { return AnyView(EmptyView()) }
            return AnyView(SectionPage(area: a, hub: h, swipe: deck.model))
        }
        deck.dress = { [weak self] a, v in
            guard let h = self?.hubs[a] else { return v }
            return AnyView(v.environmentObject(h.router).environmentObject(h.core).environmentObject(MacNavigator.shared))
        }
        deck.canDrag = { [weak self] in self.map { $0.router.path.isEmpty && $0.router.sheet == nil } ?? false }
        deck.heading = { [weak self] a in if let b = self?.bar, b.area != a { b.area = a } }
        deck.arrived = { [weak self] a in self?.arrived(a) }
        links = [
            router.areaWillChange.sink { [weak self] a in
                guard let self, !self.committing else { return }
                // La barra o un rimando: il router sta già cambiando da sé.
                self.committing = true; self.deck.go(a); self.committing = false
            },
            // Con una schermata aperta sopra, la sezione sotto non si ricalcola a ogni scrittura (una serie segnata, un cibo):
            // si allinea a riposo o tornando indietro.
            router.$path.dropFirst().sink { [weak self] path in
                guard let self, path.isEmpty == self.covered else { return }
                self.covered = !path.isEmpty
                self.activate(self.router.area)
            },
            // Dati cambiati mentre si è su una sezione: le due vicine si aggiornano a riposo, così lo swipe le trova pronte.
            core.$revision.dropFirst().map { _ in () }.merge(with: router.$path.dropFirst().map { _ in () }, router.$sheet.dropFirst().map { _ in () })
                .debounce(for: .seconds(0.6), scheduler: RunLoop.main).sink { [weak self] in self?.freshen() },
        ]
    }
    private func arrived(_ a: CraftArea) {
        if !committing, router.area != a { committing = true; router.area = a; committing = false }
        activate(a)
        if a == .more { SyncModel.shared.reload() }   // la pagina è già pronta da prima: lo stato si rilegge arrivando
        CraftPerf.signposter.emitEvent("sezione", "\(a.rawValue, privacy: .public)")
        freshenSoon()
    }
    private func freshenSoon() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.freshen() } }
    private func freshen() {
        guard !deck.model.moving, router.sheet == nil else { return }
        for a in covered ? [deck.area] : deck.neighbors { hubs[a]?.core.sync(clock: false) }
    }
    private func activate(_ area: CraftArea) {
        for (a, h) in hubs {
            if a == area {
                h.router.attach()
                if covered { h.core.detach() } else { h.core.attach() }
            } else { h.router.detach(); h.core.detach() }
        }
    }
}

/// La voce accesa nella barra. Sta per conto suo: al rilascio del dito si sposta subito, senza ricalcolare la radice.
@MainActor
final class SectionBar: ObservableObject {
    @Published var area: CraftArea
    init(_ a: CraftArea) { area = a }
}

/// Una sezione dentro il suo contenitore.
private struct SectionPage: View {
    let area: CraftArea
    let hub: SectionHubs.Hub
    let swipe: SectionSwipe
    var body: some View {
        root.frame(maxWidth: .infinity, maxHeight: .infinity)
            .coordinateSpace(name: "sezioni")
            // Il posto della barra in basso, che sta sopra le pagine.
            .safeAreaInset(edge: .bottom, spacing: 0) { PhoneTimerRoom(area: area) }
            .environmentObject(hub.router).environmentObject(hub.core).environmentObject(MacNavigator.shared)
            .environment(\.craftSwipe, swipe)
            .scrollIndicators(.hidden)
    }
    @ViewBuilder private var root: some View {
        switch area {
        case .today: MacDetail(view: .todayDay)
        case .training: PhoneTraining()
        case .nutrition: PhoneNutrition()
        #if os(macOS) || !WC_STORE
        case .health: HealthView()
        #else
        case .health: EmptyView()
        #endif
        case .mind: PhoneJournal()
        case .more: PhoneSettings()
        }
    }
}

struct CraftRootView: View {
    @StateObject private var hubs = SectionHubs()
    var body: some View { CraftRootContent(hubs: hubs, router: hubs.router) }
}

private struct CraftRootContent: View {
    let hubs: SectionHubs
    @ObservedObject var router: CraftRouter
    @ObservedObject private var core = CoreStore.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        NavigationStack(path: $router.path) {
            let order = visibleAreas
            ZStack {
                t.background.ignoresSafeArea()
                SectionDeck(deck: hubs.deck, order: order).ignoresSafeArea()
            }
                #if os(iOS)
                .toolbarColorScheme(.dark, for: .navigationBar)   // ora e batteria chiare sulla testata scura
                #endif
                .toolbar(.hidden)
                .navigationDestination(for: ScreenRoute.self) { route in destination(route).toolbar(.hidden).craftSwipeBack() }
                .overlay(alignment: .bottom) {
                    // Sempre al suo posto: tornando indietro col dito la barra è già sotto la schermata che esce.
                    // Sta sopra le pagine, che le lasciano lo spazio (SectionPage).
                    VStack(spacing: 0) {
                        PhoneTimerPill(bar: hubs.bar)
                        SectionTabs(bar: hubs.bar, shown: order) { router.select($0) }
                    }
                }
                // Con la tastiera aperta la barra resta sotto: salendo copriva la pagina e il pulsante «Fine».
                .ignoresSafeArea(.keyboard, edges: .bottom)
        }.undoBar(bottom: 84).environmentObject(router).environmentObject(MacNavigator.shared)
            .environmentObject(core)
            .sheet(item:$router.sheet) { route in destination(route).environmentObject(router).environmentObject(core).environmentObject(MacNavigator.shared) }
            .alert(item: $core.failure) { f in Alert(title: Text("Non è riuscito"), message: Text(L10n.s(f.message))) }
            .background(t.background)
            .overlay(alignment: .top) { if CraftPerf.hud { CraftPerfHUD() } }
            .onAppear {
                CraftBench.finger = .init(begin: { _ in hubs.deck.grab() }, move: { hubs.deck.drag($0) }, end: { hubs.deck.release(velocity: $0) })
                launch(); CraftBench.startIfRequested(router)
                #if DEBUG && os(macOS)
                CraftTapCheck.startIfRequested(router)
                #endif
            }
            .task { await prepareSections() }
    }

    /// Prepara a riposo le altre sezioni, una alla volta, così il primo tocco sulla barra non costruisce nulla.
    private func prepareSections() async {
        guard !CraftLaunch.capture, !CraftLaunch.args.contains("--no-prewarm") else { return }
        try? await Task.sleep(nanoseconds: 500_000_000)
        for a in [CraftArea.training, .nutrition, .health, .mind, .more] where visibleAreas.contains(a) && !hubs.deck.isReady(a) {
            // Sette decimi di quiete di fila: appena finito un passaggio la sezione arrivata si sta ancora disegnando.
            var calm = 0
            while calm < 7 { calm = hubs.deck.model.moving ? 0 : calm + 1; try? await Task.sleep(nanoseconds: 100_000_000) }
            hubs.deck.prepare(a)
        }
    }
    /// Promemoria ripianificati a ogni avvio. Non durante catture e dati di prova. Il primo avvio non è più qui: lo apre LaunchHost.
    private func launch() {
        guard !CraftLaunch.capture, !CraftLaunch.args.contains("--demo") else { return }
        MoreReminders.resync(core)
        Task { await NutFastReminders.renew(core) }
    }
    /// Aree mostrate nella barra: Aspetto › Aree visibili («areas.<area>» = "false» la nasconde). Oggi e Impostazioni restano sempre.
    private var visibleAreas: [CraftArea] {
        CraftArea.allCases.filter { a in
            guard a != .today, a != .more else { return true }
            if a == .health && CraftStore.noHealth { return false }
            return core.get("settings.get", ["key": "areas.\(a.rawValue)"])["value"].string != "false"
        }
    }
    @ViewBuilder private func destination(_ route: ScreenRoute) -> some View {
        if let v = PhonePages.view(route) { PhoneDetail(view: v) } else { screen(route) }
    }
    @ViewBuilder private func screen(_ route: ScreenRoute) -> some View {
        switch route.area {
        case .today: TodayScreen(id: route.screen)
        case .training: TrainingScreen(id: route.screen)
        case .nutrition: NutritionScreen(id: route.screen)
        #if os(macOS) || !WC_STORE
        case .health: HealthScreen(id: route.screen)
        #else
        case .health: EmptyView()
        #endif
        case .mind: JournalPhonePage()
        case .more: MoreScreen(id: route.screen)
        }
    }
}

struct SectionTabs: View {
    /// Spazio che la barra occupa sopra l'area sicura: 6 + (5 + 46 + 5) + 8.
    static let height: CGFloat = 70
    @ObservedObject var bar: SectionBar
    let shown: [CraftArea]
    let select: (CraftArea) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Namespace private var tabPill
    /// Sezione sotto il dito mentre si trascina sulla barra: l'indicatore la segue in tempo reale.
    /// Di gesto: torna vuota da sola anche se il sistema interrompe il trascinamento.
    @GestureState private var dragArea: CraftArea?
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        // Larghezze proporzionali ai nomi: «Impostazioni» è lungo quanto «Allenamento».
        // In inglese i nomi si somigliano di più: con le misure italiane «Today» e «Health» toccavano il bordo.
        let all: [CGFloat] = !L10n.isItalian ? [0.95, 1.2, 1.25, 1.05, 1.1, 1.2] : [0.7, 1.5, 1.25, 0.85, 0.9, 1.55]
        let weights = shown.map { all[CraftArea.allCases.firstIndex(of: $0)!] }
        return GeometryReader { g in
            // Sezione sotto il dito; nessuna se il dito è uscito dalla barra.
            let area: (CGPoint) -> CraftArea? = { p in
                guard p.y > -24, p.y < 88 else { return nil }
                var x = p.x
                for (i, a) in shown.enumerated() {
                    let w = (g.size.width - 4) * weights[i] / weights.reduce(0, +)
                    if x < w { return a }
                    x -= w + 1
                }
                return shown.last
            }
            HStack(spacing:1) {
                ForEach(Array(shown.enumerated()), id:\.element) { i, area in
                    let current = (dragArea ?? bar.area) == area
                    Button { select(area) } label: {
                        VStack(spacing:3) {
                            // L'ingranaggio vero: i cursori sono di «Personalizza», nelle testate.
                            let side: CGFloat = dynamicType.isAccessibilitySize ? 22 : 19
                            if area == .more { Image(systemName: "gearshape").font(.system(size: side - 2)).frame(width: side, height: side).accessibilityHidden(true) } else { CraftIcon(name: area.icon, size: side) }
                            Text(L10n.s(area.title)).font(.system(size:dynamicType.isAccessibilitySize ? 14 : 13)).tracking(-0.3).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 2)
                        }.frame(maxWidth:.infinity,minHeight:dynamicType.isAccessibilitySize ? 54 : 46)
                            .foregroundStyle(current ? (t.dark ? Color(hex:0xF2F4F7) : t.onAction) : t.sub)
                            .background {
                                if current {
                                    // L'indicatore scivola da una voce all'altra.
                                    pill(t).matchedGeometryEffect(id: "pill", in: tabPill)
                                }
                            }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(current ? [.isSelected] : [])
                        .frame(width:(g.size.width - 4) * weights[i] / weights.reduce(0,+))
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 8)
                    .updating($dragArea) { v, dragged, _ in dragged = area(v.location) }
                    .onEnded { v in if let a = area(v.location), a != bar.area { select(a) } }
            )
        }.frame(height:dynamicType.isAccessibilitySize ? 54 : 46).padding(.vertical,5).padding(.horizontal,3)
            .modifier(SectionTabsGlass(solid: reduceTransparency || contrast == .increased, surface: t.surface, dark: t.dark))
            .craftGlassShadow(RoundedRectangle(cornerRadius:26), .black.opacity(0.12), radius:8, y:5)
            .animation(CraftMotion.animation(.section), value: bar.area)
            .animation(CraftMotion.animation(.section), value: dragArea)
            .sensoryFeedback(.selection, trigger: bar.area)
            .padding(.horizontal,8).padding(.bottom,8).padding(.top,6)
            // La pagina sfuma nel suo fondo prima di finire sotto la barra e sotto il bordo dello schermo.
            .background {
                LinearGradient(stops: [.init(color: t.background.opacity(0), location: 0), .init(color: t.background, location: 0.42), .init(color: t.background, location: 1)], startPoint: .top, endPoint: .bottom)
                    .padding(.top, -14).ignoresSafeArea(edges: .bottom).allowsHitTesting(false).accessibilityHidden(true)
            }
    }

    /// Indicatore di selezione: Liquid Glass tinto su iOS 26, pieno altrove e con trasparenza ridotta o contrasto aumentato.
    @ViewBuilder private func pill(_ t: CraftTheme) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *), !reduceTransparency, contrast != .increased {
            RoundedRectangle(cornerRadius: 20).fill(.clear)
                .glassEffect(.regular.tint(Color(hex: 0x171B22).opacity(0.82)).interactive(), in: RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(t.dark ? 0.25 : 0.35), lineWidth: 1))
        } else { solidPill(t) }
        #else
        solidPill(t)
        #endif
    }
    private func solidPill(_ t: CraftTheme) -> some View {
        RoundedRectangle(cornerRadius: 20).fill(Color(hex: 0x171B22))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(t.dark ? t.edge : .clear, lineWidth: 1))
    }
}

/// Isoletta della barra: Liquid Glass nativo su iOS 26, materiale o superficie piena come fallback.
private struct SectionTabsGlass: ViewModifier {
    let solid: Bool, surface: Color, dark: Bool
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *), !solid {
            // Il vetro da solo lascia leggere il testo che scorre sotto, che si mescola alle voci.
            content.glassEffect(.regular.tint(surface.opacity(0.9)).interactive(), in: RoundedRectangle(cornerRadius: 26))
        } else { fallback(content) }
        #else
        fallback(content)
        #endif
    }
    private func fallback(_ content: Content) -> some View {
        content.background {
            if solid { RoundedRectangle(cornerRadius: 26).fill(surface) }
            else { RoundedRectangle(cornerRadius: 26).fill(.regularMaterial); RoundedRectangle(cornerRadius: 26).fill(surface.opacity(0.86)) }
        }.overlay(RoundedRectangle(cornerRadius: 26).stroke(.white.opacity(dark ? 0.21 : 0.94)))
    }
}
