import SwiftUI

// Componenti e aiuti dell'area Nutrizione (testata muschio, riquadri, barre, tacca, dock, campi).
// Riproducono i componenti di «Nutrizione v6.html»: .top/.navrow, .card, .row, .bar, .ruler, .dock, .stepper, .chips, .field, .input.
// Tutti i nomi iniziano con «Nut» per non scontrarsi con quelli delle altre aree.

// MARK: - Rotte con parametri

/// Una rotta di Nutrizione: `nome~chiave=valore~chiave=valore`. Il router porta solo una stringa, quindi i parametri
/// (alimento, pasto, data…) stanno nell'identificativo. Gli id del riferimento (`s1`…`s9`) sono alias.
struct NutRoute {
    let name: String
    let args: [String: String]

    static let aliases: [String: String] = [
        "s1": "ingresso", "s2": L10n.s("aggiungi~meal=Cena~q=yogurt~sel=2,3"), "s3": L10n.s("scheda~food=2~grams=170~meal=Cena"),
        "s4": "codice-permesso", "s5": L10n.s("ricetta~id=1~meal=Cena"), "s6": "obiettivi", "s7": "settimana", "s8": "piano", "s9": "vuoto",
    ]

    init(_ id: String) {
        let full = NutRoute.aliases[id] ?? id
        let parts = full.split(separator: "~", omittingEmptySubsequences: true).map(String.init)
        name = parts.first ?? "ingresso"
        var d: [String: String] = [:]
        for p in parts.dropFirst() {
            let kv = p.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            if kv.count == 2 { d[kv[0]] = kv[1].removingPercentEncoding ?? kv[1] }
        }
        args = d
    }

    subscript(key: String) -> String? { args[key] }
    func int(_ key: String) -> Int? { args[key].flatMap(Int.init) }
    func double(_ key: String) -> Double? { args[key].flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) } }

    /// Costruisce l'id di una rotta: `NutRoute.id("scheda", ["food": "2", "meal": "Cena"])`.
    static func id(_ name: String, _ args: [String: String?] = [:]) -> String {
        let q = args.compactMap { k, v -> String? in
            guard let v, !v.isEmpty else { return nil }
            return "\(k)=\(v.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? v)"
        }.sorted()
        return ([name] + q).joined(separator: "~")
    }
}

/// «Aggiungi a Cena»; per un altro giorno lo dice: «Aggiungi a Cena, ieri».
@MainActor func nutAddTitle(_ meal: String, _ date: String) -> String {
    let today = CoreStore.shared.today
    if date == today { return String(localized: "Aggiungi a \(L10n.s(meal))") }
    let day = date == MacFmt.shift(today, days: -1) ? L10n.s("ieri") : date == MacFmt.shift(today, days: 1) ? L10n.s("domani") : NutritionWords.weekday(date, "EEE d MMM")
    return String(localized: "Aggiungi a \(L10n.s(meal)), \(day)")
}

private struct NutTabKey: EnvironmentKey { static let defaultValue: MacView? = nil }
extension EnvironmentValues {
    /// La scheda di Nutrizione in cui sta questa schermata: la testata è già quella dell'area.
    var nutTab: MacView? { get { self[NutTabKey.self] } set { self[NutTabKey.self] = newValue } }
}

extension CraftRouter {
    func nutOpen(_ name: String, _ args: [String: String?] = [:]) {
        #if os(iOS)
        // Ciò che adesso è una scheda si apre lì; con un pasto o un giorno scelti resta la schermata sopra.
        let tabs: [String: MacView] = ["spesa": .nutShopping, "credenza": .nutPantry, "salvati": .nutSaved]
        if let v = tabs[name], args.values.allSatisfy({ $0 == nil }) { MainActor.assumeIsolated { MacNavigator.shared.show(v) }; return }
        #endif
        open(NutRoute.id(name, args), area: .nutrition)
    }
    /// Chiude la schermata: pagina → indietro, foglio → chiude.
    func nutBack() { if sheet != nil { sheet = nil } else { back() } }
    /// Torna indietro di più pagine (dopo aver registrato un alimento: scheda + elenco).
    func nutPop(_ n: Int) { if sheet != nil { sheet = nil } else { path.removeLast(max(0, min(n, path.count))) } }
    /// Prima di aprire «Nuovo alimento» (o il codice, o l'etichetta) da una pagina con una scelta a metà: dice dove tornare. In un foglio non serve.
    func nutKeep(_ some: Bool, add: @escaping (Int) -> Void) -> String? {
        guard some, sheet == nil, !path.isEmpty else { return nil }
        NutPicker.shared.onNew[path.count] = add
        return "\(path.count)"
    }
    /// Creato l'alimento: si torna alla pagina con la scelta e lo si aggiunge. Falso se non c'era nessuna scelta.
    func nutCreated(_ id: Int, kept: Int?) -> Bool {
        guard let n = kept, sheet == nil, path.count > n, let add = NutPicker.shared.onNew[n] else { return false }
        NutPicker.shared.onNew[n] = nil
        nutPop(path.count - n); add(id)
        return true
    }
}

/// Scelta di un alimento per un'altra schermata (ingrediente di una ricetta, cambio nel piano): la schermata «Aggiungi»
/// in modalità `pick` chiama questa chiusura e torna indietro.
final class NutPicker {
    static let shared = NutPicker()
    var onPick: ((J) -> Void)?
    /// La scheda di un alimento già scelto cambia la sua quantità, non scrive nei pasti.
    var onGrams: ((Double) -> Void)?
    /// Le pagine con una scelta non ancora registrata, per profondità: un alimento creato da lì si aggiunge alla scelta.
    var onNew: [Int: (Int) -> Void] = [:]
}

// MARK: - Formati

/// Scala di spaziatura di Nutrizione: 8, 16, 24. I valori vicini a un gradino si allineano qui.
enum NutSpace { static let s: CGFloat = 8, m: CGFloat = 16, l: CGFloat = 24 }

enum NutFormat {
    static func g(_ v: Double?, digits: Int = 1) -> String { "\(Fmt.n(v, digits: digits)) g" }
    static func int(_ v: Double?) -> String { Fmt.n(v, digits: 0) }
    /// «+ 275» / «− 275» con il segno meno tipografico.
    static func signed(_ v: Double, digits: Int = 0) -> String {
        let a = Fmt.n(abs(v), digits: digits)
        return v < 0 ? "−\(a)" : (v > 0 ? "+ \(a)" : a)
    }
    static func minus(_ v: Double, digits: Int = 2) -> String { v < 0 ? "−" + Fmt.n(abs(v), digits: digits) : Fmt.n(v, digits: digits) }
    /// Quantità di una voce del diario: «170 g», oppure «1 porzione» per le ricette.
    static func quantity(grams: Double, portionG: Double?, recipe: Bool) -> String {
        if recipe, let p = portionG, p > 0 {
            let n = grams / p
            return n == 1 ? L10n.s("1 porzione") : String(localized: "\(Fmt.n(n, digits: 2)) porzioni")
        }
        return g(grams)
    }
    static let defaultTimes = ["Colazione": "07:30", "Pranzo": "13:00", "Cena": "20:30", "Spuntino": "17:00"]
    static let meals = ["Colazione", "Pranzo", "Cena", "Spuntino"]
    /// Ore e minuti → frazione 0…1 della tacca (06–22).
    static func rulerPos(_ time: String) -> Double? {
        let p = time.split(separator: ":").compactMap { Double($0) }
        guard p.count >= 2 else { return nil }
        return min(1, max(0, (p[0] + p[1] / 60 - 6) / 16))
    }
    /// Data ISO ± giorni.
    static func shift(_ iso: String, days: Int) -> String {
        guard let d = CoreStore.dayFormatter.date(from: iso), let n = Calendar(identifier: .gregorian).date(byAdding: .day, value: days, to: d) else { return iso }
        return CoreStore.dayFormatter.string(from: n)
    }
    /// Pasto da proporre adesso, senza un pasto già scelto.
    static func suggestedMeal(now: String) -> String {
        let h = Int(now.prefix(2)) ?? 12
        switch h { case ..<10: return "Colazione"; case 10..<16: return "Pranzo"; case 16..<18: return "Spuntino"; default: return "Cena" }
    }
}

// MARK: - Colori e tema

extension CraftTheme {
    var nutFood: Color { accent(.nutrition) }
    var nutGlass: Color { dark ? Color(hex: 0x2A2F38).opacity(0.86) : Color.white.opacity(0.83) }
    var nutShine: Color { Color.white.opacity(dark ? 0.21 : 0.94) }
    var nutShadow: Color { Color.black.opacity(dark ? 0.16 : 0.06) }
    /// Sfumatura della testata: muschio 24 % sul fondo, poi 7 %, poi il fondo (.top).
    var nutTopGradient: LinearGradient {
        let food = nutFood
        let bg = background
        func mix(_ p: Double) -> Color { food.opacity(p).blended(over: bg) }
        return LinearGradient(stops: [.init(color: mix(0.24), location: 0), .init(color: mix(0.07), location: 0.72), .init(color: bg, location: 1)], startPoint: .top, endPoint: .bottom)
    }
}

private extension Color {
    /// Colore con trasparenza steso su un fondo opaco: serve a fare le sfumature senza vedere il fondo sotto.
    func blended(over base: Color) -> Color {
        #if os(macOS)
        let a = NSColor(self).usingColorSpace(.sRGB) ?? .gray, b = NSColor(base).usingColorSpace(.sRGB) ?? .gray
        let al = a.alphaComponent
        return Color(.sRGB, red: Double(a.redComponent * al + b.redComponent * (1 - al)), green: Double(a.greenComponent * al + b.greenComponent * (1 - al)),
                     blue: Double(a.blueComponent * al + b.blueComponent * (1 - al)), opacity: 1)
        #else
        var ar: CGFloat = 0, ag: CGFloat = 0, ab: CGFloat = 0, aa: CGFloat = 0, br: CGFloat = 0, bg: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0
        UIColor(self).getRed(&ar, green: &ag, blue: &ab, alpha: &aa); UIColor(base).getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        return Color(.sRGB, red: Double(ar * aa + br * (1 - aa)), green: Double(ag * aa + bg * (1 - aa)), blue: Double(ab * aa + bb * (1 - aa)), opacity: 1)
        #endif
    }
}

// MARK: - Testata

struct NutTrail {
    let icon: String
    let label: String
    var system = false
    let action: () -> Void
}

enum NutLead { case back, close, none }

/// Pulsante tondo di vetro (44 pt) della testata.
struct NutRound: View {
    let icon: String
    let label: String
    var system = false
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Button(action: action) {
            Group {
                if system { Image(systemName: icon).nutFont(17, .medium) } else { CraftIcon(name: icon, size: 21) }
            }
            .foregroundStyle(t.ink).frame(width: 44, height: 44)
            .background(Circle().fill(t.nutGlass)).overlay(Circle().stroke(t.nutShine, lineWidth: 1))
            .shadow(color: t.nutShadow, radius: 5, y: 2)
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(L10n.s(label))
    }
}

/// Testata compatta v6: titolo, al massimo un'azione, sfumatura muschio. `large` per la radice (titolo a sinistra);
/// con `collapsed` il titolo diventa centrale e piccolo (scorrendo).
/// Chi ha qualcosa da non perdere risponde qui al tocco su «Chiudi» o «Indietro».
private struct NutLeaveKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
extension EnvironmentValues { var nutLeave: (() -> Void)? { get { self[NutLeaveKey.self] } set { self[NutLeaveKey.self] = newValue } } }

struct NutTop: View {
    let title: String
    var large = false
    var collapsed = false
    var lead: NutLead = .back
    var trailing: NutTrail?
    /// Titolo che apre un menu di scelta (per esempio il pasto in «Aggiungi a …»).
    var titleMenu: (items: [String], select: (String) -> Void)?
    @Environment(\.nutLeave) private var leave
    @Environment(\.askLeave) private var ask
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let big = large && !collapsed
        HStack(spacing: 8) {
            if big {
                Text(L10n.s(title)).nutFont(28, .semibold).tracking(-1).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            } else {
                if lead != .none && !large {
                    NutRound(icon: lead == .back ? "back" : "close", label: lead == .back ? L10n.s("Indietro") : L10n.s("Chiudi")) { if let leave { leave() } else if let ask { ask { router.nutBack() } } else { router.nutBack() } }
                } else { Color.clear.frame(width: 44, height: 44) }
                Group {
                    if let titleMenu {
                        Menu { ForEach(titleMenu.items, id: \.self) { i in Button(L10n.s(i)) { titleMenu.select(i) } } } label: {
                            HStack(spacing: 4) { Text(L10n.s(title)); Image(systemName: "chevron.down").nutFont(11, .semibold) }.frame(minHeight: 44)
                        }.menuStyle(.button).buttonStyle(CraftPressStyle(scale: 1)).menuIndicator(.hidden).accessibilityLabel("\(L10n.s(title)). Cambia pasto")
                    } else { Text(L10n.s(title)) }
                }.nutFont(17, .semibold).tracking(-0.3).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
            }
            if let trailing, !large { NutRound(icon: trailing.icon, label: trailing.label, system: trailing.system, action: trailing.action) }
            else if !big, trailing == nil || !large { Color.clear.frame(width: 44, height: 44) }
        }
        .padding(.leading, big ? 18 : 14).padding(.trailing, large && trailing != nil ? 8 : 14).padding(.bottom, large ? 0 : 6).frame(minHeight: 54)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .foregroundStyle(large ? .white : t.ink)
        .craftSectionHeader(.nutrition, root: large, command: trailing?.icon) {
            if let trailing { NutRound(icon: trailing.icon, label: trailing.label, system: trailing.system, action: trailing.action) }
        }
        .background { if !large { t.nutTopGradient.ignoresSafeArea(edges: .top) } }
    }
}

private struct NutOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Pagina di Nutrizione: testata v6, scorrimento e (facoltativo) azione fissa in basso.
/// Testo che segue il Testo dinamico di iOS: alla dimensione normale è identico, poi cresce con quella scelta.
struct NutFontModifier: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    init(_ size: CGFloat, _ weight: Font.Weight) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
        self.weight = weight
    }
    func body(content: Content) -> some View { content.font(.system(size: craftSize(size), weight: weight)) }
}

/// Larghezza di una colonna che cresce con il testo.
struct NutWidthModifier: ViewModifier {
    @ScaledMetric private var width: CGFloat
    let alignment: Alignment
    init(_ width: CGFloat, _ alignment: Alignment) {
        _width = ScaledMetric(wrappedValue: width, relativeTo: .body)
        self.alignment = alignment
    }
    func body(content: Content) -> some View { content.frame(width: width, alignment: alignment) }
}

extension View {
    func nutFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View { modifier(NutFontModifier(size, weight)) }
    func nutWidth(_ width: CGFloat, _ alignment: Alignment = .center) -> some View { modifier(NutWidthModifier(width, alignment)) }
}

/// In riga alle dimensioni normali, in colonna con i caratteri di accessibilità.
struct NutStack<Content: View>: View {
    var alignment: VerticalAlignment = .center
    var spacing: CGFloat?
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
        layout { content }
    }
}

/// Le letture di Nutrizione passano da qui: se una fallisce, la pagina in composizione lo sa e lo dice.
/// «Non trovato» non conta: ha già il suo stato nelle schermate.
@MainActor enum NutReadLog {
    private static var failure: CoreFailure?
    static func note(_ e: CoreFailure) { if e.code != "not_found" { failure = e } }
    static func take() -> CoreFailure? { defer { failure = nil }; return failure }
}

extension CoreStore {
    @MainActor func nutGet(_ cmd: String, _ args: [String: Any] = [:]) -> J {
        _ = revision
        // «--nut-fail 1» simula l'archivio che non risponde, per vedere lo stato d'errore.
        if CraftLaunch.value("--nut-fail") != nil { NutReadLog.note(CoreFailure(code: "store", message: "Errore simulato per la prova.")); return J(nil) }
        do { return try read(cmd, args) } catch let e as CoreFailure { NutReadLog.note(e); return J(nil) } catch { return J(nil) }
    }
}

struct NutScreen<Content: View, Dock: View>: View {
    let title: String
    var large = false
    var lead: NutLead = .back
    var trailing: NutTrail?
    var titleMenu: (items: [String], select: (String) -> Void)?
    /// Riga che compare sotto la testata quando si scorre (per esempio calorie e macro del diario).
    var pinned: AnyView?
    let content: Content
    let dock: Dock
    /// Pagina di primo livello: la barra in basso si nasconde scorrendo e si trascina per aggiornare.
    private var isHome = false
    @State private var lastY: CGFloat = 0
    @State private var dockHidden = false
    func home() -> Self { var c = self; c.isHome = true; return c }
    /// Una lettura del nucleo fallita mentre si componeva la pagina: al suo posto si dice l'errore.
    let failure: CoreFailure?
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var collapsed = false
    @State private var showPinned = false
    init(title: String, large: Bool = false, lead: NutLead = .back, trailing: NutTrail? = nil, titleMenu: (items: [String], select: (String) -> Void)? = nil, pinned: AnyView? = nil, @ViewBuilder content: () -> Content, @ViewBuilder dock: () -> Dock) {
        self.title = title; self.large = large; self.lead = lead; self.trailing = trailing; self.titleMenu = titleMenu; self.pinned = pinned
        self.content = content(); self.dock = dock()
        failure = NutReadLog.take()
    }
    #if os(iOS)
    @Environment(\.nutTab) private var tab
    @ObservedObject private var nav = MacNavigator.shared
    /// Con la tastiera aperta i pulsanti fissi coprirebbero ciò che si sta scrivendo.
    @State private var typing = false
    @ViewBuilder var body: some View { if let tab { inTab(tab) } else { page } }

    /// La stessa schermata dentro una scheda: testata dell'area al posto della sua, e il suo comando accanto ad «Altro».
    private func inTab(_ tab: MacView) -> some View {
        let t = CraftTheme(dark: scheme == .dark), dated = tab == .nutFoods || tab == .nutSaved
        let list = VStack(alignment: .leading, spacing: 8) { column(t) }
            .buttonStyle(.automatic).textFieldStyle(.automatic).toggleStyle(.automatic)
            .foregroundStyle(t.ink).monospacedDigit().environment(\.nutTab, nil)
        return DeskBoardPage(area: .nutrition, board: "nutrition.scheda", title: "Nutrizione", detail: NutDay.title(core.today, dated ? nav.dayOffset : 0, short: false), place: .nutrition, widgets: [], name: { $0 }, lead: AnyView(list), trail: {
            if let trailing {
                Button(action: trailing.action) { if trailing.system { Image(systemName: trailing.icon) } else { CraftIcon(name: trailing.icon, size: 18) } }.accessibilityLabel(L10n.s(trailing.label))
            }
            NutMore()
        }) { _, _ in EmptyView() }
        .craftDock(Dock.self != EmptyView.self && failure == nil && !typing) {
            dock.padding(.horizontal, 8).padding(.bottom, 8).frame(maxWidth: 620).environment(\.nutTab, nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
    }
    #else
    var body: some View { page }
    #endif
    @ViewBuilder private func column(_ t: CraftTheme) -> some View {
        if let failure {
            NutCard(pad: true) {
                Text("Non riesco a leggere i dati").nutFont(20, .semibold).tracking(-0.6)
                Text(L10n.s(failure.message)).nutFont(15).foregroundStyle(t.sub).padding(.top, 6)
                NutButton(title: "Riprova") { core.refresh() }.padding(.top, 12)
            }
        } else { content }
    }
    private var page: some View {
        let t = CraftTheme(dark: scheme == .dark)
        return VStack(spacing: 0) {
            NutTop(title: title, large: large, collapsed: collapsed, lead: lead, trailing: trailing, titleMenu: titleMenu)
            if showPinned, let pinned { pinned }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) { column(t) }
                    .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 24)
                    .frame(maxWidth: 620).frame(maxWidth: .infinity)
                    .background(GeometryReader { g in Color.clear.preference(key: NutOffsetKey.self, value: g.frame(in: .named("nutscroll")).minY) })
            }
            .modifier(NutRefresh(on: isHome) { core.refresh() })
            .coordinateSpace(name: "nutscroll")
            .onPreferenceChange(NutOffsetKey.self) { y in
                if isHome, abs(y - lastY) > 12 {
                    let hide = y < lastY && y < -60
                    lastY = y
                    if hide != dockHidden { withAnimation(.easeOut(duration: 0.2)) { dockHidden = hide } }
                }
                // Due soglie diverse: mostrare la riga sposta il contenuto e con una sola si accenderebbe a intermittenza.
                if pinned != nil { if y < -230 { showPinned = true } else if y > -150 { showPinned = false } }
                if large { let c = y < -24; if c != collapsed { withAnimation(.easeOut(duration: 0.15)) { collapsed = c } } } }
            .craftDock(Dock.self != EmptyView.self && failure == nil) {
                dock.padding(.horizontal, 8).padding(.bottom, 8).frame(maxWidth: 620)
                    .offset(y: dockHidden ? 90 : 0).opacity(dockHidden ? 0 : 1).allowsHitTesting(!dockHidden)
            }
        }
        .craftPageBackground(t.background, root: large).foregroundStyle(t.ink).monospacedDigit()
    }
}

private struct NutRefresh: ViewModifier {
    let on: Bool
    let action: () -> Void
    func body(content: Content) -> some View { if on { content.refreshable { action() } } else { content } }
}

extension NutScreen where Dock == EmptyView {
    init(title: String, large: Bool = false, lead: NutLead = .back, trailing: NutTrail? = nil, titleMenu: (items: [String], select: (String) -> Void)? = nil, pinned: AnyView? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.large = large; self.lead = lead; self.trailing = trailing; self.titleMenu = titleMenu; self.pinned = pinned; self.content = content(); self.dock = EmptyView(); failure = NutReadLog.take()
    }
}

/// Azione fissa in basso (.dock): vetro con pulsante e, se serve, titolo e barra.
struct NutDock<Content: View>: View {
    var solid = false
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let shape = RoundedRectangle(cornerRadius: 28)
        VStack(alignment: .leading, spacing: 0) { content }.dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background {
                if solid || reduceTransparency { shape.fill(t.surface) } else { shape.fill(.regularMaterial); shape.fill(t.nutGlass) }
            }
            .overlay(shape.stroke(t.nutShine, lineWidth: 1))
            .craftGlassShadow(shape, .black.opacity(t.dark ? 0.28 : 0.15), radius: 8, y: 5)
    }
}

// MARK: - Riquadri e righe

struct NutCard<Content: View>: View {
    var pad = false
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 0) { content }.dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.horizontal, 16).padding(.vertical, pad ? 16 : 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22).fill(t.surface).shadow(color: t.nutShadow, radius: 5, y: 2))
    }
}

struct NutLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(L10n.s(text)).nutFont(16, .semibold).tracking(-0.3).padding(.horizontal, 3).padding(.top, 8).accessibilityAddTraits(.isHeader) }
}

struct NutNote: View {
    let text: String
    var center = false
    init(_ text: String, center: Bool = false) { self.text = text; self.center = center }
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Text(L10n.s(text)).nutFont(13).foregroundStyle(CraftTheme(dark: scheme == .dark).sub)
            .frame(maxWidth: .infinity, alignment: center ? .center : .leading).multilineTextAlignment(center ? .center : .leading).padding(.horizontal, 5)
    }
}

/// Quadratino con icona tinta del colore d'area (.glyph).
struct NutGlyph: View {
    let name: String
    var size: CGFloat = 32
    var tint: Color?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let c = tint ?? t.nutFood
        CraftIcon(name: name, size: size * 0.56).foregroundStyle(c)
            .frame(width: size, height: size).background(c.opacity(0.1), in: RoundedRectangle(cornerRadius: size * 0.31))
    }
}

/// Controllo compatto: si vede alto 38 pt, si tocca su almeno 44.
let nutControl: CGFloat = 38
extension View {
    func nutTap() -> some View { frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
    /// Filetto sopra la riga (tutte tranne la prima).
    func nutTopRule(_ show: Bool = true) -> some View { modifier(NutTopRule(show: show)) }
}
private struct NutTopRule: ViewModifier {
    let show: Bool
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) { if show { Rectangle().fill(CraftTheme(dark: scheme == .dark).rule).frame(height: 1) } }
    }
}

/// Riga del design: glifo facoltativo, titolo e sottotitolo, valore e freccia.
struct NutRow: View {
    var glyph: String?
    let title: String
    var detail: String?
    var value: String?
    var chevron = false
    var minHeight: CGFloat = 50
    var action: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let inner = HStack(spacing: 12) {
            if let glyph { NutGlyph(name: glyph) }
            VStack(alignment: .leading, spacing: 0) {
                Text(L10n.s(title)).nutFont(15, .medium).foregroundStyle(t.ink)
                if let detail { Text(L10n.s(detail)).nutFont(13).foregroundStyle(t.sub).lineLimit(type.isAccessibilitySize ? nil : 2).fixedSize(horizontal: false, vertical: true) }
                if type.isAccessibilitySize, let value { Text(L10n.s(value)).nutFont(13).foregroundStyle(t.sub) }
            }
            Spacer(minLength: 6)
            if !type.isAccessibilitySize, let value { Text(L10n.s(value)).nutFont(13).foregroundStyle(t.sub).lineLimit(1) }
            if chevron { CraftIcon(name: "chev", size: 16).foregroundStyle(t.sub) }
        }.padding(.vertical, 3).frame(minHeight: minHeight).contentShape(Rectangle())
        if let action { Button(action: action) { inner }.buttonStyle(CraftPressStyle(scale: 1)) } else { inner }
    }
}

// MARK: - Pulsanti

enum NutButtonStyle { case primary, ghost, text, danger }

struct NutButton: View {
    let title: String
    var style: NutButtonStyle = .primary
    var enabled = true
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Button(action: action) {
            Text(L10n.s(title)).nutFont(15, .semibold).multilineTextAlignment(.center).padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: nutControl).padding(.horizontal, 16)
                .foregroundStyle(fg(t)).background { bg(t) }.nutTap()
        }.buttonStyle(CraftPressStyle()).disabled(!enabled).opacity(enabled ? 1 : 0.5)
    }
    private func fg(_ t: CraftTheme) -> Color {
        switch style { case .primary: return t.onAction; case .ghost, .text: return t.ink; case .danger: return Color(hex: t.dark ? 0xFF8A80 : 0xB3261E) }
    }
    @ViewBuilder private func bg(_ t: CraftTheme) -> some View {
        switch style {
        case .primary: Capsule().fill(t.action)
        case .ghost: Capsule().fill(t.surface).overlay(Capsule().strokeBorder(t.edge, lineWidth: 1))
        case .danger: Capsule().fill(t.surface).overlay(Capsule().strokeBorder(t.edge, lineWidth: 1))
        case .text: Color.clear
        }
    }
}

// MARK: - Barre, tacca, passo, interruttore

/// Barra di avanzamento. `value` 0…1; `add` = fine del tratto «aggiunto» a righe (anteprima del dopo).
struct NutBar: View {
    let value: Double
    var add: Double?
    var height: CGFloat = 10
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        GeometryReader { g in
            let w = g.size.width
            let v = min(max(value, 0), 1) * w
            let a = min(max(add ?? value, 0), 1) * w
            ZStack(alignment: .leading) {
                Capsule().fill(t.background)
                if a > v {
                    Canvas { ctx, size in
                        ctx.clip(to: Path(CGRect(x: v, y: 0, width: a - v, height: size.height)))
                        var x: CGFloat = v - size.height
                        var i = 0
                        while x < a + size.height {
                            var p = Path(); p.move(to: .init(x: x, y: size.height)); p.addLine(to: .init(x: x + size.height, y: 0)); p.addLine(to: .init(x: x + size.height + 3, y: 0)); p.addLine(to: .init(x: x + 3, y: size.height)); p.closeSubpath()
                            ctx.fill(p, with: .color(i % 2 == 0 ? t.action : t.edge)); x += 6; i += 1
                        }
                    }.clipShape(Capsule())
                }
                Capsule().fill(t.action).frame(width: v)
            }
        }.frame(height: height).accessibilityHidden(true)
    }
}

/// La tacca: righello 06–22 con i pasti e il segno «adesso».
struct NutRuler: View {
    let events: [(pos: Double, planned: Bool)]
    var now: (time: String, pos: Double)?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 4) {
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .topLeading) {
                    // scala: 32 tacche e filo di base
                    Canvas { ctx, size in
                        let y = size.height
                        var line = Path(); line.move(to: .init(x: 0, y: y - 0.5)); line.addLine(to: .init(x: size.width, y: y - 0.5))
                        ctx.stroke(line, with: .color(t.edge), lineWidth: 1)
                        for k in 0..<32 {
                            let x = size.width * CGFloat(k) / 32
                            var p = Path(); p.move(to: .init(x: x + 0.5, y: y - 5)); p.addLine(to: .init(x: x + 0.5, y: y))
                            ctx.stroke(p, with: .color(t.edge), lineWidth: 1)
                        }
                    }.frame(height: 19).offset(y: 30)
                    ForEach(Array(events.enumerated()), id: \.offset) { _, e in
                        RoundedRectangle(cornerRadius: 3).fill(e.planned ? t.surface : t.nutFood)
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(t.nutFood, style: StrokeStyle(lineWidth: 1.5, dash: e.planned ? [2, 2] : [])))
                            .frame(width: 9, height: 9).position(x: w * e.pos, y: 30 + 3 + 4.5)
                    }
                    if let now {
                        Rectangle().fill(t.ink).frame(width: 2, height: 49 - 0).position(x: w * now.pos, y: 24.5)
                        Text(L10n.s(now.time)).nutFont(13, .medium).foregroundStyle(t.surface)
                            .padding(.horizontal, 8).padding(.vertical, 2).background(t.ink, in: RoundedRectangle(cornerRadius: 8))
                            .fixedSize().position(x: min(max(w * now.pos, 24), w - 24), y: 12)
                    }
                }
            }.frame(height: 49)
            HStack { ForEach(["06", "10", "14", "18", "22"], id: \.self) { h in Text(L10n.s(h)).frame(maxWidth: .infinity, alignment: h == "06" ? .leading : (h == "22" ? .trailing : .center)) } }
                .nutFont(13).foregroundStyle(t.sub)
        }.accessibilityElement(children: .ignore).accessibilityLabel(L10n.s(now.map { String(localized: "Pasti della giornata, adesso sono le \($0.time)") } ?? L10n.s("Pasti della giornata")))
    }
}

/// Passo con – e + (.stepper): titolo centrale e riga piccola facoltativa.
struct NutStepper: View {
    let title: String
    var sub: String?
    let minus: () -> Void
    let plus: () -> Void
    var onTitleTap: (() -> Void)?
    var minusLabel = "Diminuisci"
    var plusLabel = "Aumenta"
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack {
            circle("−", minus, minusLabel, t)
            Spacer(minLength: 0)
            if let onTitleTap {
                Button(action: onTitleTap) { center(t, editable: true) }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityHint("Scrivi il valore")
            } else {
                center(t, editable: false).accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
            circle("+", plus, plusLabel, t)
        }.dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
    private func center(_ t: CraftTheme, editable: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(L10n.s(title)).nutFont(22, .semibold)
                if editable { CraftIcon(name: "pencil", size: 14).foregroundStyle(t.sub).accessibilityHidden(true) }
            }
            if let sub { Text(L10n.s(sub)).nutFont(13).foregroundStyle(t.sub) }
        }.frame(minHeight: 44).contentShape(Rectangle())
    }
    private func circle(_ s: String, _ a: @escaping () -> Void, _ label: String, _ t: CraftTheme) -> some View {
        Button(action: a) {
            Text(L10n.s(s)).nutFont(22, .regular).foregroundStyle(t.ink).frame(width: nutControl, height: nutControl)
                .background(Circle().fill(t.surface)).overlay(Circle().strokeBorder(t.edge, lineWidth: 1)).nutTap()
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(L10n.s(label))
    }
}

struct NutToggleStyle: ToggleStyle {
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        let t = CraftTheme(dark: scheme == .dark)
        Button { configuration.isOn.toggle() } label: {
            HStack { configuration.label; Spacer(minLength: 8)
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(configuration.isOn ? t.action : t.edge).frame(width: 51, height: 31)
                    Circle().fill(configuration.isOn ? t.onAction : Color.white).frame(width: 27, height: 27).padding(2)
                }
            }.contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityValue(L10n.s(configuration.isOn ? "acceso" : "spento")).accessibilityAddTraits(.isToggle)
    }
}

struct NutCheck: View {
    let on: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        RoundedRectangle(cornerRadius: 8).strokeBorder(on ? t.action : t.edge, lineWidth: 2).background(RoundedRectangle(cornerRadius: 8).fill(on ? t.action : Color.clear))
            .overlay { if on { CraftIcon(name: "tick", size: 17).foregroundStyle(t.onAction) } }
            .frame(width: 26, height: 26).accessibilityHidden(true)
    }
}

/// Voci affiancate (.chips). Il tocco sceglie.
struct NutChips: View {
    let items: [String]
    @Binding var selection: Int
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, s in
                let sel = selection == i
                Button { selection = i } label: {
                    Text(L10n.s(s)).nutFont(14, sel ? .semibold : .regular).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: nutControl).foregroundStyle(sel ? t.nutFood : t.ink)
                        .background(Capsule().fill(sel ? t.nutFood.opacity(0.1) : t.surface).overlay(Capsule().fill(sel ? t.surface.opacity(0) : Color.clear)))
                        .background(Capsule().fill(t.surface))
                        .overlay(Capsule().stroke(sel ? t.nutFood : Color.clear, lineWidth: 1))
                        .shadow(color: t.nutShadow, radius: 3, y: 1).nutTap()
                }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityAddTraits(sel ? [.isSelected] : [])
            }
        }.dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// Campo numerico con unità (.input): tratteggiato se vuoto.
struct NutInput: View {
    @Binding var text: String
    var unit: String
    var placeholder = "facoltativo"
    var width: CGFloat = 86
    var label: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let empty = text.trimmingCharacters(in: .whitespaces).isEmpty
        HStack(spacing: 5) {
            TextField(L10n.s(placeholder), text: $text)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .multilineTextAlignment(.trailing).nutFont(15).textFieldStyle(.plain)
                .frame(minWidth: 40)
            Text(L10n.s(unit)).nutFont(13).foregroundStyle(t.sub)
        }.padding(.horizontal, 12).frame(minWidth: width, minHeight: nutControl).fixedSize(horizontal: true, vertical: false)
            .background(RoundedRectangle(cornerRadius: 8).fill(t.background))
            .overlay { if empty { RoundedRectangle(cornerRadius: 8).strokeBorder(t.edge, style: StrokeStyle(lineWidth: 1, dash: [3, 2])) } }
            .nutTap()
            .accessibilityElement(children: .contain).accessibilityLabel(L10n.s(label))
    }
}

/// Campo di testo grande (.field).
struct NutField<Trailing: View>: View {
    var icon: String?
    var label: String?
    let placeholder: String
    @Binding var text: String
    @ViewBuilder var trailing: Trailing
    var onSubmit: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(spacing: 10) {
            if let icon { CraftIcon(name: icon, size: 21).foregroundStyle(t.ink) }
            if let label { Text(L10n.s(label)).nutFont(15).foregroundStyle(t.sub) }
            TextField(L10n.s(placeholder), text: $text).textFieldStyle(.plain).nutFont(15).onSubmit { onSubmit?() }.tint(t.nutFood)
            trailing
        }.padding(.horizontal, 12).frame(minHeight: nutControl)
            .background(RoundedRectangle(cornerRadius: 8).fill(t.surface)).overlay(RoundedRectangle(cornerRadius: 8).stroke(t.edge, lineWidth: 1)).nutTap()
    }
}

extension NutField where Trailing == EmptyView {
    init(icon: String? = nil, label: String? = nil, placeholder: String, text: Binding<String>, onSubmit: (() -> Void)? = nil) {
        self.icon = icon; self.label = label; self.placeholder = placeholder; self._text = text; self.trailing = EmptyView(); self.onSubmit = onSubmit
    }
}

/// Riga «tre valori» (.trio): proteine, carboidrati, grassi.
struct NutTrio: View {
    let items: [(String, String)]
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, it in
                VStack(spacing: 0) {
                    Text(L10n.s(it.0)).nutFont(13).foregroundStyle(t.sub)
                    Text(L10n.s(it.1)).nutFont(17, .semibold).foregroundStyle(t.ink)
                }.frame(maxWidth: .infinity).overlay(alignment: .leading) { if i > 0 { Rectangle().fill(t.rule).frame(width: 1) } }
            }
        }.padding(.top, 12).nutTopRule().padding(.top, 0)
    }
}

/// Stato vuoto (.empty-art): tessera con icona, titolo, testo.
struct NutEmpty: View {
    var icon = "food"
    let title: String
    var text: String?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 6) {
            CraftIcon(name: icon, size: 34).foregroundStyle(t.nutFood).frame(width: 62, height: 62)
                .background(t.nutFood.opacity(0.1), in: RoundedRectangle(cornerRadius: 16)).padding(.bottom, 8)
            Text(L10n.s(title)).nutFont(20, .semibold).tracking(-0.6).multilineTextAlignment(.center)
            if let text { Text(L10n.s(text)).nutFont(15).foregroundStyle(t.sub).multilineTextAlignment(.center) }
        }.frame(maxWidth: .infinity)
    }
}

/// Messaggio di errore o di avviso in riquadro (.warn).
struct NutWarn: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(alignment: .top, spacing: 10) {
            CraftIcon(name: "info", size: 20).foregroundStyle(t.ink)
            Text(L10n.s(text)).nutFont(14).foregroundStyle(t.ink).fixedSize(horizontal: false, vertical: true)
        }.padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
            .background(t.surface, in: RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).stroke(t.ink, lineWidth: 1.5))
    }
}

/// Voce «Dopo» del dock: totale e barra con il tratto aggiunto a righe.
struct NutAfterBar: View {
    let preview: J
    var title: String?
    var detail: String?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let after = preview["after"].double ?? 0
        let goal = preview["goal_kcal"].double
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.s(title ?? (goal != nil ? String(localized: "Dopo: \(NutFormat.int(after)) di \(NutFormat.int(goal)) kcal") : String(localized: "Dopo: \(NutFormat.int(after)) kcal")))).nutFont(17, .semibold)
                Spacer(minLength: 4)
                if let detail { Text(L10n.s(detail)).nutFont(13).foregroundStyle(CraftTheme(dark: scheme == .dark).sub) }
            }
            if goal != nil {
                NutBar(value: preview["before_fraction"].double ?? 0, add: preview["after_fraction"].double).padding(.top, 8)
            }
        }
    }
}
