import SwiftUI

// Le parti di Allenamento: quali sono accese, le schede nella testata e «Che cosa alleni?» dentro «Personalizza».
// Spegnere una parte toglie la scheda, i riquadri e le voci: i dati restano dove sono, e lo Storico li mostra sempre.

enum TrainArea: String, CaseIterable, Identifiable {
    case strength, cardio, sports, mobility, intervals
    var id: String { rawValue }
    var title: String { switch self { case .strength: return "Pesistica"; case .cardio: return "Cardio"; case .sports: return "Altri sport"; case .intervals: return "Timer"; case .mobility: return "Mobilità" } }
    var icon: String { switch self { case .strength: return "train"; case .cardio: return "figure.run"; case .sports: return "people"; case .intervals: return "timer"; case .mobility: return "body" } }
    var view: MacView { switch self { case .strength: return .trainStrength; case .cardio: return .trainCardio; case .sports: return .trainSports; case .intervals: return .trainIntervals; case .mobility: return .trainMobility } }
    var about: String {
        switch self {
        case .strength: return "Schede, sedute, carichi e libreria degli esercizi."
        case .cardio: return "Corsa, bici, nuoto e gli altri sport di durata."
        case .sports: return "Calcetto, tennis, arrampicata: gli sport a cui dai tu il nome."
        case .intervals: return "Tabata, EMOM, AMRAP, For Time e i tuoi intervalli."
        case .mobility: return "Sequenze di allungamento, guidate posizione per posizione."
        }
    }
    static func of(_ v: MacView) -> TrainArea? { allCases.first { $0.view == v } }
}

@MainActor enum TrainAreas {
    static func key(_ a: TrainArea) -> String { "training.area.\(a.rawValue)" }
    static func key(_ s: CardioSport) -> String { "training.sport.\(s.id)" }
    static let sports = CardioSport.all.filter { $0.id != "other" }
    /// Chi c'era già le ha tutte accese: conta solo ciò che si è spento.
    static func on(_ core: CoreStore, _ a: TrainArea) -> Bool { core.macBool(key(a), default: true) }
    static func on(_ core: CoreStore, _ s: CardioSport) -> Bool { core.macBool(key(s), default: true) }
    static func active(_ core: CoreStore) -> [TrainArea] { TrainArea.allCases.filter { on(core, $0) } }
    static func activeSports(_ core: CoreStore) -> [CardioSport] { sports.filter { on(core, $0) } }
    /// Gli sport che si possono registrare: quelli di Cardio e, se accesa, la voce libera.
    static func loggable(_ core: CoreStore) -> [CardioSport] {
        (on(core, .cardio) ? activeSports(core) : []) + (on(core, .sports) ? [CardioSport.of("other")] : [])
    }
    /// Le attività di una parte, fra quelle di `training.history.brief`. Gli sport spenti escono da Cardio, non dallo Storico.
    static func rows(_ list: [J], _ a: TrainArea, _ core: CoreStore) -> [J] {
        let off = Set(sports.filter { !on(core, $0) }.map(\.id))
        return list.filter { $0["area"].str == a.rawValue && !(a == .cardio && off.contains($0["sport"].str)) }
    }
    static func weekStart(_ core: CoreStore) -> String { core.get("training.history.week", ["date": core.today])["from"].str }
}

// MARK: - Schede

private struct DeskViewKey: EnvironmentKey { static let defaultValue: MacView? = nil }
extension EnvironmentValues { var deskView: MacView? { get { self[DeskViewKey.self] } set { self[DeskViewKey.self] = newValue } } }

/// Le schede di ogni area che ne ha, in ordine e con il loro nome: un elenco solo per testata, navigatore e telefono.
enum DeskTabs {
    struct Tab: Identifiable { let view: MacView, title: String; var id: String { view.rawValue } }
    static let training: [Tab] = [Tab(view: .trainHome, title: "Panoramica")] + TrainArea.allCases.map { Tab(view: $0.view, title: $0.title) } + [Tab(view: .trainHistory, title: "Storico")]
    static let nutrition: [Tab] = [Tab(view: .nutHome, title: "Panoramica"), Tab(view: .nutFoods, title: "Alimenti"), Tab(view: .nutSaved, title: "Ricette"),
                            Tab(view: .nutPlan, title: "Piano alimentare"), Tab(view: .nutShopping, title: "Spesa"), Tab(view: .nutPantry, title: "Credenza")]
    static func all(_ a: MacArea) -> [Tab] { switch a { case .training: return training; case .nutrition: return nutrition; default: return [] } }
    /// Quelle da mostrare adesso. Una parte di Allenamento spenta ma aperta (per esempio dal timer in corso) si vede finché ci si sta.
    @MainActor static func shown(_ core: CoreStore, now: MacView) -> [Tab] {
        all(now.area).filter { t in TrainArea.of(t.view).map { TrainAreas.on(core, $0) || $0.view == now } ?? true }
    }
    /// La nota veloce della testata di una scheda.
    static func place(_ v: MacView?) -> QuickNoteField.Place? { v?.tabbed == true ? (v?.area == .nutrition ? .nutrition : .training) : nil }
}

/// Le parti dell'area nella testata: quella aperta è piena, la fila resta ferma mentre cambia solo il contenuto.
/// Se non ci sta, prima si stringono i comandi a destra, poi le schede diventano un menu: nessun nome si taglia.
struct DeskTabRow: View {
    @Environment(\.deskView) private var view
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.deskLayer) private var layer
    @Namespace private var space
    /// La scheda su cui sta l'indicatore: nasce su quella da cui si arriva e scorre fino a quella aperta.
    @State private var lit: MacView?
    #if os(iOS)
    /// Sul telefono la fila rinasce con ogni scheda: qui resta quella di prima, area per area.
    private static var last: [MacArea: MacView] = [:]
    /// Di quanto è scorsa la fila: la sua copia, durante un passaggio fra sezioni, sta nello stesso punto.
    fileprivate static var slid: [MacArea: CGFloat] = [:]
    /// La copia: stessa fila, ferma.
    private let still: Bool
    init(still: Bool = false) { self.still = still }
    private var before: MacView? { view.flatMap { Self.last[$0.area] } }
    #else
    private var before: MacView? { layer?.before }
    #endif

    typealias Tab = DeskTabs.Tab

    var body: some View {
        if let view, view.tabbed {
            // «Riprendi» è di Allenamento.
            let tabs = DeskTabs.shown(core, now: view), open = view.area == .training && !core.get("training.workout.active").isNull
            #if os(iOS)
            // Sul telefono la fila scorre col dito e tiene in vista la scheda aperta.
            if still { row(tabs, view, open, pad: 14).fixedSize().offset(x: Self.slid[view.area] ?? 0).frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).dynamicTypeSize(...DynamicTypeSize.accessibility2) }
            else { ScrollViewReader { r in
                ScrollView(.horizontal, showsIndicators: false) {
                    row(tabs, view, open, pad: 14).onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("schede")).minX } action: { Self.slid[view.area] = $0 }
                }.coordinateSpace(name: "schede").scrollClipDisabled()
                    .onAppear {
                        r.scrollTo(before ?? view, anchor: .center)
                        DispatchQueue.main.async { withAnimation(DeskMotion.slide) { r.scrollTo(view, anchor: .center) } }
                    }.onChange(of: view) { _, v in withAnimation(DeskMotion.pop) { r.scrollTo(v, anchor: .center) } }
            }.dynamicTypeSize(...DynamicTypeSize.accessibility2) }
            #else
            ViewThatFits(in: .horizontal) {
                row(tabs, view, open, pad: 14)
                row(tabs, view, open, pad: 10)
                menu(tabs, view, open)
            }.frame(maxWidth: .infinity, alignment: .leading)
            #endif
        }
    }
    private func row(_ tabs: [Tab], _ now: MacView, _ open: Bool, pad: CGFloat) -> some View {
        let from = before.flatMap { b in tabs.contains { $0.view == b } ? b : nil }, on = lit ?? from ?? now
        return HStack(spacing: 4) {
            HStack(spacing: 4) {
                ForEach(tabs) { x in
                    Button(L10n.s(x.title)) { if x.view != now { nav.show(x.view) } }.buttonStyle(DeskTabButton(on: x.view == on, pad: pad)).matchedGeometryEffect(id: x.view, in: space).accessibilityAddTraits(x.view == now ? .isSelected : []).id(x.view)
                }
            }.background { Capsule().fill(.white).matchedGeometryEffect(id: on, in: space, isSource: false).accessibilityHidden(true) }
            .accessibilityElement(children: .contain).accessibilityLabel(Self.said(now))
            .onAppear { DispatchQueue.main.async { DispatchQueue.main.async { withAnimation(DeskMotion.slide) { lit = now }; remember(now) } } }
            .onChange(of: now) { _, v in withAnimation(DeskMotion.slide) { lit = v }; remember(v) }
            Spacer(minLength: 12)
            commands(open)
        }.fixedSize(horizontal: false, vertical: true)
    }
    private func remember(_ v: MacView) {
        #if os(iOS)
        Self.last[v.area] = v
        #endif
    }
    private static func said(_ v: MacView) -> String { v.area == .nutrition ? L10n.s("Parti di Nutrizione") : L10n.s("Parti di Allenamento") }
    private func menu(_ tabs: [Tab], _ now: MacView, _ open: Bool) -> some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(tabs) { x in Button(L10n.s(x.title)) { nav.show(x.view) } }
            } label: { Text(L10n.s(tabs.first { $0.view == now }?.title ?? "Panoramica")) }.menuStyle(.button).buttonStyle(DeskBandButton(main: true)).fixedSize().accessibilityLabel(Self.said(now))
            Spacer(minLength: 8)
            commands(open)
        }
    }
    @ViewBuilder private func commands(_ open: Bool) -> some View {
        if open { Button { nav.ask(.resume) } label: { Label("Riprendi", systemImage: "play.fill") }.buttonStyle(DeskBandButton(main: true)).fixedSize().help("Torna alla seduta aperta") }
    }
}

#if os(iOS)
/// La fila delle schede com'è alla partenza di un passaggio fra sezioni: `moving` la fa ridisegnare nel punto in cui è scorsa.
struct DeskTabStill: View {
    @ObservedObject var swipe: SectionSwipe
    var body: some View { DeskTabRow(still: true).id(swipe.moving) }
}
#endif

/// «Timer» dentro la seduta, anche con la scheda «Timer» spenta. Nella testata c'è già la scheda.
struct DeskTimerButton: View {
    var words = true
    @EnvironmentObject private var nav: MacNavigator
    var body: some View {
        Button { if nav.view != .trainIntervals { nav.show(.trainIntervals) } } label: { if words { Label("Timer", image: "icon-timer") } else { Label("Timer", image: "icon-timer").labelStyle(.iconOnly) } }
            .buttonStyle(DeskTabButton(on: false, pad: 12, bare: !words)).fixedSize().accessibilityLabel("Timer").help("Apri il timer")
    }
}

private struct DeskTabButton: ButtonStyle {
    let on: Bool, pad: CGFloat
    var bare = false
    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration, on: on, pad: pad, bare: bare) }
    private struct Look: View {
        let configuration: Configuration, on: Bool, pad: CGFloat, bare: Bool
        @State private var hover = false
        var body: some View {
            Group { if bare { configuration.label.labelStyle(.iconOnly) } else { configuration.label.labelStyle(.titleAndIcon) } }
                .deskType(.body, .semibold).lineLimit(1).fixedSize()
                .foregroundStyle(on ? Color(hex: 0x12151A) : .white).padding(.horizontal, bare ? 10 : pad).frame(minHeight: max(34, DeskTouch.least))
                .background(.white.opacity(hover && !on ? 0.22 : 0), in: Capsule()).contentShape(Capsule())
                .scaleEffect(configuration.isPressed && !CraftMotion.reduced ? 0.97 : 1).animation(CraftMotion.animation(.tap), value: configuration.isPressed)
                .onHover { hover = $0 }
        }
    }
}

// MARK: - Che cosa alleni?

/// Le parti e gli sport, accesi e spenti. Sta in «Personalizza», e al primo avvio; mai in Impostazioni.
struct TrainChoices: View {
    /// Al primo avvio non c'è ancora niente da rimettere a posto: si tace dove si riaccende.
    var first = false
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    /// L'ultima cosa spenta, per dire dove si riaccende e rimetterla subito.
    @State private var last: (key: String, name: String)?

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), on = TrainAreas.active(core), sports = TrainAreas.activeSports(core)
        VStack(alignment: .leading, spacing: 12) {
            if !first {
                Text("Che cosa alleni?").deskType(.head, .semibold).accessibilityAddTraits(.isHeader)
                Text("Una parte spenta sparisce da qui, ma i suoi dati restano: lo Storico li mostra e riaccendendola torna tutto.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                ForEach(Array(TrainArea.allCases.enumerated()), id: \.element) { i, a in
                    if i > 0 { DeskLine() }
                    let lit = on.contains(a)
                    line(L10n.s(a.title), L10n.s(a.about), lit, only: lit && on.count == 1, icon: a.icon, t) { set(TrainAreas.key(a), $0, L10n.s(a.title)) }
                    if a == .cardio, lit {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 8) {
                            ForEach(TrainAreas.sports) { s in
                                let lit = sports.contains(s)
                                Toggle(L10n.s(s.name), isOn: Binding(get: { lit }, set: { set(TrainAreas.key(s), $0, L10n.s(s.name)) })).toggleStyle(DeskCheck()).disabled(lit && sports.count == 1)
                            }
                        }.padding(.leading, 44).padding(.bottom, 12)
                    }
                }
            }
            if let last {
                HStack(spacing: 12) {
                    Text(first ? String(localized: "\(last.name): spento. Lo riaccendi quando vuoi da Allenamento, in «Personalizza».") : String(localized: "\(last.name): spento. Si riaccende da qui.")).deskType(.body).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("undo.action") { core.put(last.key, "true"); withAnimation(DeskMotion.pop) { self.last = nil } }.buttonStyle(.deskLink)
                }.padding(12).background(t.background, in: RoundedRectangle(cornerRadius: 14)).transition(.opacity)
            }
        }.foregroundStyle(t.ink).environment(\.deskArea, .training)
    }
    private func line(_ name: String, _ about: String, _ lit: Bool, only: Bool, icon: String, _ t: CraftTheme, _ change: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 12) {
            DeskGlyph(name: icon, area: .training, size: 32).opacity(lit ? 1 : 0.5)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).deskType(.body, .semibold)
                Text(only ? L10n.s("Almeno una parte resta accesa.") : about).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            }.accessibilityHidden(true)
            Spacer(minLength: 12)
            if lit { Toggle(name, isOn: Binding(get: { true }, set: change)).toggleStyle(DeskSwitch(bare: true)).disabled(only).accessibilityLabel(name).accessibilityHint(about) }
            else { Button("Aggiungi") { change(true) }.buttonStyle(.desk).accessibilityLabel("\(L10n.s("Aggiungi")), \(name)").accessibilityHint(about) }
        }.padding(.vertical, 10)
    }
    private func set(_ key: String, _ on: Bool, _ name: String) {
        core.put(key, on ? "true" : "false")
        withAnimation(DeskMotion.pop) { last = on ? nil : (key, name) }
    }
}

/// `TrainChoices` come riquadro sopra la bacheca, mentre si personalizza.
struct TrainChoicesPanel: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        TrainChoices().padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .background(CraftTheme(dark: scheme == .dark).surface, in: RoundedRectangle(cornerRadius: DeskTileMetrics.radius))
    }
}
