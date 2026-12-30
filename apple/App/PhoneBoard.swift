import SwiftUI

// La pagina di un'area sul telefono, con lo stesso stile del Mac: testata a colori, nota veloce dentro, riquadri con l'icona
// che salgono sul bordo. L'ordine e i riquadri nascosti li tiene `DeskLayout`; qui non ci sono formati.

private struct TileIconKey: EnvironmentKey { static let defaultValue: (name: String, area: CraftArea)? = nil }
extension EnvironmentValues {
    /// L'icona del riquadro che contiene questo titolo. Nullo: nessuna icona (sul Mac la disegna già il widget).
    var tileIcon: (name: String, area: CraftArea)? { get { self[TileIconKey.self] } set { self[TileIconKey.self] = newValue } }
}

/// L'icona accanto al titolo di un riquadro, nel suo quadrato colorato.
struct TileIcon: View {
    @Environment(\.tileIcon) private var icon
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if let icon {
            let c = CraftTheme(dark: scheme == .dark).accent(icon.area)
            CraftIcon(name: icon.name, size: 18).foregroundStyle(c).frame(width: 32, height: 32)
                .background(c.opacity(scheme == .dark ? 0.18 : 0.11), in: RoundedRectangle(cornerRadius: 10)).accessibilityHidden(true)
        }
    }
}

/// Titolo di un riquadro con la sua icona.
struct TileTitle: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        HStack(spacing: 10) {
            TileIcon()
            Text(L10n.s(title)).todayFont(17, .semibold).tracking(-0.3).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
        }
    }
}

#if os(iOS)
/// Un riquadro: fondo, margini e icona per il titolo che sta dentro.
struct PhoneTile<Content: View>: View {
    let icon: String, area: CraftArea
    var spacing: CGFloat = 12
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(CraftTheme(dark: scheme == .dark).surface, in: RoundedRectangle(cornerRadius: 22)).environment(\.tileIcon, (icon, area))
    }
}

struct PhoneWidget: Identifiable {
    let id: String, title: String
    init(_ id: String, _ title: String) { self.id = id; self.title = title }
    static func desk(_ l: [PhoneWidget]) -> [DeskWidget] { l.map { DeskWidget($0.id) } }
}

/// Ordine e riquadri nascosti, una disposizione per pagina, solo su questo telefono.
@MainActor final class PhoneBoards: ObservableObject {
    static let shared = PhoneBoards()
    @Published private var raw: [String: Data] = [:]
    /// Un riquadro nascosto che un altro punto dell'app ha chiesto: si vede in cima finché serve, e resta nascosto nella disposizione.
    @Published var called: [String: String] = [:]
    /// Nelle prove la disposizione resta in memoria. Con `--ricorda` va in un archivio a parte, per provare la riapertura.
    private let saved: UserDefaults? = !CraftLaunch.isTrial ? .standard : CraftLaunch.args.contains("--ricorda") ? UserDefaults(suiteName: "wellcraft.prova") : nil
    private func key(_ page: String) -> String { "phone.board.\(page)" }
    func layout(_ page: String, _ widgets: [PhoneWidget]) -> DeskLayout {
        DeskLayout.read(raw[page] ?? saved?.data(forKey: key(page)), PhoneWidget.desk(widgets))
    }
    func visible(_ page: String, _ widgets: [PhoneWidget]) -> [String] {
        let l = layout(page, widgets), desk = PhoneWidget.desk(widgets), shown = l.shown(desk).map(\.id)
        guard let id = called[page], l.put(away: desk).contains(where: { $0.id == id }) else { return shown }
        return [id] + shown
    }
    func change(_ page: String, _ widgets: [PhoneWidget], _ edit: (inout DeskLayout) -> Void) {
        var l = layout(page, widgets); edit(&l); write(page, l)
    }
    func write(_ page: String, _ l: DeskLayout) {
        raw[page] = l.data
        saved?.set(l.data, forKey: key(page))
    }
}

/// Il comando bianco sulla testata.
struct PhoneBandLabel: View {
    let title: String
    var icon = "plus"
    var body: some View {
        HStack(spacing: 6) { CraftIcon(name: icon, size: 16); Text(L10n.s(title)) }
            .todayFont(15, .semibold).foregroundStyle(.white).lineLimit(1).fixedSize().padding(.horizontal, 14).frame(minHeight: 44)
            .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 14)).contentShape(Rectangle())
    }
}

/// Testata ferma di Allenamento, Nutrizione, Salute e Diario, con al massimo un comando a destra.
/// Titolo e riga sotto (il giorno), alti uguali in tutte le sezioni anche quando la riga è vuota: il campo della nota sta sempre nello stesso
/// punto.
struct PhoneTitle: View {
    let title: String, detail: String
    /// Solo in Oggi: sopra il titolo il logo con il nome, e la data accanto al titolo. Le due righe sono le stesse, scambiate: l'altezza non cambia.
    var brand = false
    /// Fra le due righe, e sopra la prima.
    private static let air: CGFloat = 8
    var body: some View {
        VStack(alignment: .leading, spacing: Self.air) {
            if brand {
                HStack(spacing: 8) {
                    CraftLogoMark(lineWidth: 2.8).frame(width: 26, height: 19).padding(.vertical, -4)
                    Text(verbatim: "WellCraft").todayFont(15, .medium)
                }
                HStack(alignment: .firstTextBaseline, spacing: 14) { name.fixedSize(); day }
            } else { name; day }
        }.dynamicTypeSize(...DynamicTypeSize.xxxLarge).padding(.leading, 18).padding(.top, 4).frame(maxWidth: .infinity, alignment: .leading)
    }
    private var name: some View { Text(L10n.s(title)).todayFont(28, .semibold).tracking(-0.9).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader) }
    private var day: some View {
        Text(verbatim: detail.isEmpty ? " " : detail).todayFont(15, .medium).opacity(0.92).lineLimit(1).minimumScaleFactor(0.7).accessibilityHidden(detail.isEmpty)
    }
}
struct PhoneHeader: View {
    /// Spazio sotto il titolo: gli angoli tondi della testata. La pagina comincia da qui e, scorrendo, non arriva al titolo.
    static let under: CGFloat = 24
    let title: String, area: CraftArea
    var detail = ""
    var command: (icon: String, label: String, run: () -> Void)?
    var body: some View {
        PhoneTitle(title: title, detail: detail).padding(.trailing, 14).padding(.bottom, Self.under)
            .craftSectionHeader(area, command: command?.icon) {
                if let command {
                    Button(action: command.run) {
                        CraftIcon(name: command.icon, size: 20).foregroundStyle(.white).frame(width: 44, height: 44)
                            .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 14)).contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle()).accessibilityLabel(L10n.s(command.label)).padding(.bottom, Self.under)
                }
            }
    }
}

/// La pagina. `hero`: la testata scorre con la pagina (Oggi); altrimenti `header` sta fermo e la pagina ci passa sotto.
struct PhoneBoardPage<Header: View, Lead: View, Content: View, Tail: View>: View {
    let area: CraftArea
    let place: QuickNoteField.Place
    let widgets: [PhoneWidget]
    var hero = false
    @ViewBuilder let header: (CGFloat) -> Header
    @ViewBuilder let lead: Lead
    @ViewBuilder let content: (String) -> Content
    @ViewBuilder let tail: Tail
    @ObservedObject private var boards = PhoneBoards.shared
    @Environment(\.colorScheme) private var scheme
    @State private var arranging = false
    /// In Oggi la testata scorre via: da lì in poi l'ora ha bisogno di un fondo suo.
    @State private var passed = false

    var body: some View {
        Group {
            if hero {
                GeometryReader { g in
                    ScrollView { VStack(spacing: 0) {
                        header(g.safeAreaInsets.top)
                        page(lift: -24)
                    } }.modifier(PhonePlainTop()).ignoresSafeArea(edges: .top)
                        .overlay(alignment: .top) {
                            CraftTheme(dark: scheme == .dark).background.frame(height: g.safeAreaInsets.top).frame(maxHeight: .infinity, alignment: .top)
                                .ignoresSafeArea(edges: .top).opacity(passed ? 1 : 0).allowsHitTesting(false).accessibilityHidden(true)
                        }
                }
            } else {
                VStack(spacing: 0) {
                    header(0)
                    // Il fondo della testata sta dietro la pagina: partendo un po' più su, la fascia della nota ne è la continuazione.
                    ScrollView { page(lift: 0) }.padding(.top, -34)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $arranging) { PhoneArrange(page: area.rawValue, widgets: widgets) }
    }

    private func page(lift: CGFloat) -> some View {
        let t = CraftTheme(dark: scheme == .dark)
        return VStack(spacing: 0) {
            QuickNoteField(place: place).environment(\.onBand, true).padding(.horizontal, 16).frame(maxWidth: 620)
                .padding(.top, hero ? 26 : 8).padding(.bottom, 46).frame(maxWidth: .infinity)
                .background {
                    GeometryReader { g in
                        CraftBannerFill(width: g.size.width) { $0 == area ? 1 : 0 }.frame(height: g.size.height + (hero ? 0 : 500))
                            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 23, bottomTrailingRadius: 23)).offset(y: hero ? 0 : -500)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("sezioni")).maxY } action: { y in
                    if hero, passed != (y <= 0) { passed = y <= 0 }
                }
                .padding(.top, lift)
            VStack(alignment: .leading, spacing: 14) {
                lead
                ForEach(boards.visible(area.rawValue, widgets), id: \.self) { id in content(id).id(id) }
                tail
                if !widgets.isEmpty {
                    Button { arranging = true } label: {
                        HStack(spacing: 8) { CraftIcon(name: "gear", size: 18).accessibilityHidden(true); Text("Personalizza") }.todayFont(15, .medium)
                            .frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(t.sub).contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle()).accessibilityHint(L10n.s("Scegli i riquadri e il loro ordine"))
                }
            }
            .padding(.horizontal, 16).padding(.top, -28).padding(.bottom, 24).frame(maxWidth: 620)
        }.frame(maxWidth: .infinity)
    }
}

/// Senza la velatura che iOS mette sotto la barra di stato: lì c'è già la testata a colori.
struct PhonePlainTop: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content.scrollEdgeEffectHidden(true, for: .top) } else { content }
    }
}

/// Ordine e riquadri visibili di una pagina. Nascondere non cancella niente.
struct PhoneArrange: View {
    let page: String, widgets: [PhoneWidget]
    @ObservedObject private var boards = PhoneBoards.shared
    @Environment(\.dismiss) private var dismiss
    /// La disposizione di prima di «Ripristina».
    @State private var before: DeskLayout?

    var body: some View {
        let desk = PhoneWidget.desk(widgets), l = boards.layout(page, widgets)
        let shown = l.shown(desk).map(\.id), hidden = l.put(away: desk).map(\.id)
        NavigationStack {
            List {
                Section {
                    ForEach(shown, id: \.self) { id in row(id, on: true) }
                        .onMove { from, to in
                            guard let i = from.first else { return }
                            edit { $0.move(shown[i], to: to > i ? to - 1 : to, desk) }
                        }
                } footer: { Text("Trascina per cambiare l’ordine. Nascondere un riquadro non cancella i dati.") }
                if !hidden.isEmpty { Section("Nascosti") { ForEach(hidden, id: \.self) { id in row(id, on: false) } } }
                Section {
                    if let before { Button("Annulla il ripristino") { boards.write(page, before); self.before = nil } }
                    else { Button("Ripristina la disposizione iniziale") { before = l; boards.write(page, .initial(desk)) }.disabled(l == .initial(desk)) }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Personalizza").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fatto") { dismiss() } } }
        }
        .presentationDetents([.medium, .large]).presentationBackground(Color(uiColor: .systemGroupedBackground))
    }
    private func edit(_ change: (inout DeskLayout) -> Void) { before = nil; boards.change(page, widgets, change) }
    private func row(_ id: String, on: Bool) -> some View {
        let title = L10n.s(widgets.first { $0.id == id }?.title ?? id)
        return Toggle(title, isOn: Binding(get: { on }, set: { v in withAnimation(CraftMotion.standard) { edit { if v { $0.add(id) } else { $0.hide(id) } } } })).frame(minHeight: 44)
    }
}
#endif
