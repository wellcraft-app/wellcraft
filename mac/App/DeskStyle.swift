import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// Lo stile del telefono per i controlli di Desk: pulsanti, campi, scelte, interruttori, tabelle, testate.
// Colori, molle e icone vengono da apple/App (CraftTheme, CraftMotion, CraftIcon): qui solo ciò che serve a una finestra larga.

// MARK: - Icone: quelle di linea del telefono, al posto dei simboli di sistema

struct DeskIcon: View {
    let name: String
    var size: CGFloat = 18
    /// Simboli di sistema usati nelle viste → icone di WellCraft.
    private static let map: [String: String] = [
        "dumbbell": "train", "figure.strengthtraining.traditional": "train", "fork.knife": "food", "carrot": "food", "heart.text.square": "health", "waveform.path.ecg": "health",
        "calendar": "calendar", "calendar.badge.clock": "calendar", "clock": "timer", "timer": "timer", "clock.arrow.circlepath": "timer", "clock.badge.exclamationmark": "bell", "bell": "bell",
        "doc.text": "doc", "folder": "folder", "signature": "sign", "link": "link", "list.bullet": "list", "list.bullet.rectangle": "list", "list.bullet.clipboard": "list", "list.clipboard": "list",
        "chart.bar": "week", "chart.xyaxis.line": "week", "chart.pie": "target", "target": "target", "ruler": "ruler", "scalemass": "scale", "person.2": "people", "person.crop.circle": "person",
        "gearshape": "gear", "lock": "lock", "eye": "shield", "checkmark.seal": "cert", "arrow.triangle.2.circlepath": "sync", "magnifyingglass": "search", "cart": "pot", "book": "doc", "book.closed": "doc",
        "bookmark": "pot", "tablecells": "week", "tray": "folder", "square.grid.2x2": "aspect", "paintbrush": "aspect", "photo": "photo", "books.vertical": "bench", "checkmark.circle": "check", "pencil": "pencil", "plus": "plus",
        "minus.circle": "x", "chevron.left": "left", "chevron.right": "right", "square.and.arrow.down": "upload", "square.and.arrow.up": "share",
    ]
    var body: some View {
        let craft = Self.map[name] ?? (CraftIcons.all.contains(name) ? name : nil)
        if let craft { CraftIcon(name: craft, size: size) }
        else { Image(systemName: name).font(.system(size: size * 0.82, weight: .medium)).frame(width: size, height: size).accessibilityHidden(true) }
    }
}

/// Icona in un quadratino tinto, come nelle righe del telefono.
struct DeskGlyph: View {
    let name: String, area: CraftArea
    var size: CGFloat = 34
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let tint = CraftTheme(dark: scheme == .dark).accent(area)
        DeskIcon(name: name, size: size * 0.56).foregroundStyle(tint).frame(width: size, height: size)
            .background(tint.opacity(scheme == .dark ? 0.18 : 0.11), in: RoundedRectangle(cornerRadius: size * 0.31))
    }
}

// MARK: - Misure dei testi

/// Le sole misure dei testi del Mac. `axis` vale solo per gli assi dei grafici.
enum DeskType: CGFloat {
    case title = 28, big = 22, head = 16, body = 14, note = 13, axis = 12
    /// La misura della scala più vicina: i pezzi condivisi con l'iPhone passano di qui (`craftSize`).
    static func snap(_ size: CGFloat) -> CGFloat {
        (size >= 27 ? title : size >= 19 ? big : size >= 16 ? head : size >= 14 ? body : size > 12 ? note : axis).rawValue
    }
}
#if os(macOS)
extension Text { func deskType(_ s: DeskType, _ weight: Font.Weight = .regular) -> Text { font(.system(size: s.rawValue, weight: weight)) } }
extension View {
    func deskType(_ s: DeskType, _ weight: Font.Weight = .regular) -> some View { font(.system(size: s.rawValue, weight: weight)) }
    /// L'altezza di una riga di testo. Sul telefono cresce con i caratteri scelti nel sistema.
    func deskHeight(_ h: CGFloat, _ align: Alignment = .center) -> some View { frame(height: h, alignment: align) }
    /// Una riga che, dove avanza posto, si allarga un po': il vuoto si divide fra le righe invece di restare in fondo.
    func deskLoose(_ h: CGFloat, _ align: Alignment = .center, most: CGFloat = 1.6) -> some View { frame(minHeight: h, idealHeight: h, maxHeight: h * most, alignment: align) }
    /// La larghezza di un campo per un numero. Sul telefono cresce con i caratteri.
    func deskWidth(_ w: CGFloat) -> some View { frame(width: w) }
    /// Un campo di sole cifre: sul telefono la tastiera dei numeri.
    func deskDigits() -> some View { self }
    /// Un nome in una riga: sul Mac una sola, sul telefono fino a due senza tagliarlo.
    func deskName() -> some View { lineLimit(1) }
    func deskSheetSize(_ w: CGFloat, _ h: CGFloat?) -> some View { frame(width: w, height: h) }
}
#else
/// Sul telefono i testi seguono la misura scelta nel sistema; il corpo parte da 16, che a braccio teso si legge.
private struct DeskScaled: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    init(_ s: DeskType, _ weight: Font.Weight) {
        let base: CGFloat = switch s { case .head: 17; case .body: 16; case .note: 14; default: s.rawValue }
        _size = ScaledMetric(wrappedValue: base, relativeTo: s == .title || s == .big ? .title2 : .body); self.weight = weight
    }
    func body(content: Content) -> some View { content.font(.system(size: size, weight: weight)) }
}
/// Due righe; con i caratteri molto grandi quante ne servono.
private struct DeskNameLines: ViewModifier {
    @Environment(\.dynamicTypeSize) private var type
    func body(content: Content) -> some View { content.lineLimit(type.isAccessibilitySize ? nil : 2).fixedSize(horizontal: false, vertical: true) }
}
private struct DeskNumberWidth: ViewModifier {
    @ScaledMetric private var wide: CGFloat
    init(_ w: CGFloat) { _wide = ScaledMetric(wrappedValue: w, relativeTo: .largeTitle) }
    func body(content: Content) -> some View { content.frame(width: wide) }
}
private struct DeskTallRow: ViewModifier {
    @ScaledMetric private var high: CGFloat
    let align: Alignment
    init(_ h: CGFloat, _ align: Alignment) { _high = ScaledMetric(wrappedValue: h, relativeTo: .body); self.align = align }
    func body(content: Content) -> some View { content.fixedSize(horizontal: false, vertical: true).padding(.vertical, 5).frame(minHeight: high, alignment: align)
        .fixedSize(horizontal: false, vertical: true) }   // se lo spazio offerto è meno, la riga resta intera
}
extension View {
    func deskType(_ s: DeskType, _ weight: Font.Weight = .regular) -> some View { modifier(DeskScaled(s, weight)) }
    func deskHeight(_ h: CGFloat, _ align: Alignment = .center) -> some View { modifier(DeskTallRow(h, align)) }
    func deskLoose(_ h: CGFloat, _ align: Alignment = .center, most: CGFloat = 1.6) -> some View { modifier(DeskTallRow(h, align)) }
    func deskWidth(_ w: CGFloat) -> some View { modifier(DeskNumberWidth(w)) }
    func deskDigits() -> some View { keyboardType(.decimalPad) }
    func deskName() -> some View { modifier(DeskNameLines()) }
    func deskSheetSize(_ w: CGFloat, _ h: CGFloat?) -> some View { frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top) }
}
#endif

// MARK: - Pulsanti

struct DeskButtonStyle: ButtonStyle {
    enum Kind { case normal, primary, link, icon }
    var kind: Kind = .normal
    /// L'azione principale di un widget: più alta, da usare a tutta larghezza.
    var tall = false
    func makeBody(configuration: Configuration) -> some View { Body_(configuration: configuration, kind: kind, tall: tall) }
    private struct Body_: View {
        let configuration: Configuration, kind: Kind, tall: Bool
        @Environment(\.colorScheme) private var scheme
        @Environment(\.isEnabled) private var enabled
        @Environment(\.deskArea) private var area
        @Environment(\.deskPicked) private var picked
        @Environment(\.dynamicTypeSize) private var type
        @State private var hover = false
        var body: some View {
            let t = CraftTheme(dark: scheme == .dark)
            let danger = t.color(0xB3261E, 0xFFB4AB)
            let ink = configuration.role == .destructive ? danger : kind == .primary ? t.onAction : kind == .link ? (picked ? .white : t.accent(area)) : t.ink
            configuration.label.labelStyle(.titleAndIcon)
                .deskType(.body, kind == .primary ? .semibold : .medium).foregroundStyle(ink).lineLimit(DeskTouch.least > 0 && type.isAccessibilitySize ? 3 : 1).multilineTextAlignment(kind == .link ? .leading : .center)
                .padding(.vertical, DeskTouch.least > 0 && type.isAccessibilitySize ? 6 : 0)
                .padding(.horizontal, kind == .icon ? 0 : kind == .link ? 2 : 14)
                .frame(minWidth: kind == .icon ? max(30, DeskTouch.least) : nil, minHeight: max(DeskTouch.least, tall ? 46 : kind == .link ? 26 : kind == .icon ? 30 : 34))
                .background {
                    switch kind {
                    case .normal: RoundedRectangle(cornerRadius: 12).fill(t.surface).overlay(RoundedRectangle(cornerRadius: 12).stroke(t.rule, lineWidth: 1)).overlay(RoundedRectangle(cornerRadius: 12).fill(t.ink.opacity(hover ? 0.05 : 0)))
                    case .primary: RoundedRectangle(cornerRadius: tall ? 15 : 12).fill(t.action).opacity(hover ? 0.88 : 1)
                    case .icon: Circle().fill(t.ink.opacity(hover ? 0.08 : 0))
                    case .link: Color.clear
                    }
                }
                .contentShape(Rectangle())
                .scaleEffect(configuration.isPressed && !CraftMotion.reduced ? 0.97 : 1)
                .opacity(!enabled ? 0.45 : configuration.isPressed || (kind == .link && hover) ? 0.75 : 1)
                .animation(CraftMotion.animation(.tap), value: configuration.isPressed)
                .onHover { hover = $0 }
        }
    }
}
extension ButtonStyle where Self == DeskButtonStyle {
    static var desk: DeskButtonStyle { .init() }
    static var deskPrimary: DeskButtonStyle { .init(kind: .primary) }
    static var deskLink: DeskButtonStyle { .init(kind: .link) }
    static var deskIcon: DeskButtonStyle { .init(kind: .icon) }
}

// MARK: - Campi, scelte, interruttori

/// Il testo secondario di WellCraft: il grigio di sistema in chiaro ha un contrasto di 3,25 a 1.
struct DeskSub: ShapeStyle {
    func resolve(in e: EnvironmentValues) -> Color { e.deskPicked ? .white : CraftTheme(dark: e.colorScheme == .dark).sub }
}
struct DeskFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View { configuration.textFieldStyle(.plain).modifier(DeskFieldBox()) }
}
struct DeskFieldBox: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let t = CraftTheme(dark: scheme == .dark)
        content.deskType(.body).padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: max(34, DeskTouch.least))
            .background(t.dark ? t.ink.opacity(0.09) : Color(hex: 0xEEF0F4), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Scelta fra poche voci, come le capsule del telefono.
struct DeskSegment<V: Hashable>: View {
    @Binding var selection: V
    let options: [(V, String)]
    var fill = false
    /// Sul telefono va a capo quando non ci sta: una voce fuori dal bordo non si trova.
    var wraps = false
    @Namespace private var space
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), many = wraps && DeskTouch.least > 0, row = many ? AnyLayout(LibFlow(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        row {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                let on = o.0 == selection
                Button { withAnimation(CraftMotion.animation(.content)) { selection = o.0 } } label: {
                    Text(L10n.s(o.1)).deskType(.body, on ? .semibold : .regular).foregroundStyle(on ? t.ink : t.sub).lineLimit(1)
                        .padding(.horizontal, 14).frame(maxWidth: fill ? .infinity : nil, minHeight: max(30, DeskTouch.least - 6))
                        .background { if on { Capsule().fill(t.dark ? t.color(0, 0x515967) : t.surface).shadow(color: .black.opacity(t.dark ? 0 : 0.10), radius: 2, y: 1).matchedGeometryEffect(id: "seg", in: space) } }
                        .contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }.padding(3).background(t.ink.opacity(t.dark ? 0.10 : 0.07), in: many ? AnyShape(RoundedRectangle(cornerRadius: 22)) : AnyShape(Capsule()))
            // Il nome dato al selettore resta al gruppo: senza, VoiceOver lo leggeva al posto di ogni scelta.
            .accessibilityElement(children: .contain)
    }
}

extension View {
    /// Una fila più larga dello schermo: sul telefono scorre col dito, sul Mac resta com'è.
    @ViewBuilder func deskSlides() -> some View {
        #if os(iOS)
        ScrollView(.horizontal, showsIndicators: false) { self }.scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        #else
        self
        #endif
    }
}

/// Menu di scelta: il controllo di sistema senza bordo, dentro un campo di WellCraft.
struct DeskPick<P: View>: View {
    @ViewBuilder let picker: P
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        picker.pickerStyle(.menu).buttonStyle(.borderless).labelsHidden().tint(t.ink).deskType(.body)
            .padding(.horizontal, 8).frame(minHeight: 34).fixedSize()
            .background(t.surface, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(t.rule, lineWidth: 1))
    }
}

/// Modulo di un foglio: righe con il nome a sinistra e il controllo a destra, in una scheda bianca come sul telefono.
struct DeskForm<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.deskPanelToken) private var token
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if token == nil { ViewThatFits(in: .vertical) { rows; ScrollView { rows } } }
        // In un riquadro aperto le righe si dividono in due colonne dove c'è posto, su un fondo più scuro della scheda.
        else {
            DeskStack(minimum: 380, gap: 10, across: 32) { content.toggleStyle(DeskSwitch()) }.padding(14)
                .background(CraftTheme(dark: scheme == .dark).background, in: RoundedRectangle(cornerRadius: 16))
        }
    }
    private var rows: some View {
        VStack(alignment: .leading, spacing: 10) { content.toggleStyle(DeskSwitch()) }
            .frame(maxWidth: .infinity, alignment: .leading).padding(18).deskPanel()
    }
}
extension View {
    /// Riga di `DeskForm`.
    func deskRow(_ title: String, multiline: Bool = false, menu: Bool = false, named: Bool = true) -> some View {
        DeskRowShape(multiline: multiline) {
            Text(L10n.s(title)).deskType(.body).fixedSize(horizontal: false, vertical: true).deskRowName().padding(.top, multiline ? 8 : 0)
            Group { if menu { DeskPick { self } } else { labelsHidden().modifier(DeskFieldName(name: named ? title : nil)) } }.deskRowField()
        }.frame(minHeight: max(36, DeskTouch.least)).accessibilityElement(children: .contain).accessibilityLabel(L10n.s(title))
    }
}
#if os(macOS)
private struct DeskRowShape<Content: View>: View {
    let multiline: Bool
    @ViewBuilder let content: Content
    var body: some View { HStack(alignment: multiline ? .top : .center, spacing: 16) { content } }
}
private extension View {
    func deskRowName() -> some View { frame(width: 150, alignment: .leading) }
    func deskRowField() -> some View { frame(maxWidth: .infinity, alignment: .trailing) }
}
#else
/// Il nome accanto al controllo; se non ci stanno, o con i caratteri molto grandi, il controllo va sotto. È una disposizione sola:
/// il campo resta lo stesso anche quando cambia posto, e la tastiera non si chiude mentre si scrive.
private struct DeskRowShape<Content: View>: View {
    let multiline: Bool
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var type
    var body: some View { DeskRowFit(top: multiline, stacked: type.isAccessibilitySize) { content } }
}
private struct DeskRowFit: Layout {
    let top: Bool, stacked: Bool
    private let gap: CGFloat = 12
    private func plan(_ w: CGFloat, _ s: Subviews) -> (name: CGSize, field: CGSize, under: Bool) {
        let first = (w * 0.4).rounded(), rest = w - first - gap
        let name = s[0].sizeThatFits(ProposedViewSize(width: first, height: nil)), field = s[1].sizeThatFits(ProposedViewSize(width: rest, height: nil))
        if !stacked, field.width <= rest + 0.5 { return (name, field, false) }
        return (s[0].sizeThatFits(ProposedViewSize(width: w, height: nil)), s[1].sizeThatFits(ProposedViewSize(width: w, height: nil)), true)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 300, p = plan(w, s)
        return CGSize(width: w, height: p.under ? p.name.height + 6 + p.field.height : max(p.name.height, p.field.height))
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews s: Subviews, cache: inout ()) {
        let p = plan(b.width, s)
        if p.under {
            s[0].place(at: b.origin, anchor: .topLeading, proposal: ProposedViewSize(width: b.width, height: p.name.height))
            s[1].place(at: CGPoint(x: b.minX, y: b.minY + p.name.height + 6), anchor: .topLeading, proposal: ProposedViewSize(width: b.width, height: p.field.height))
        } else {
            s[0].place(at: CGPoint(x: b.minX, y: top ? b.minY : b.midY), anchor: top ? .topLeading : .leading, proposal: ProposedViewSize(p.name))
            s[1].place(at: CGPoint(x: b.maxX, y: top ? b.minY : b.midY), anchor: top ? .topTrailing : .trailing, proposal: ProposedViewSize(width: b.width - (b.width * 0.4).rounded() - gap, height: p.field.height))
        }
    }
}
private extension View {
    func deskRowName() -> some View { self }
    func deskRowField() -> some View { self }
}
#endif
/// Il nome del campo per VoiceOver: senza, un campo con il segnaposto vuoto non ne ha uno. No dove la riga contiene più elementi.
private struct DeskFieldName: ViewModifier {
    let name: String?
    @ViewBuilder func body(content: Content) -> some View { if let name { content.accessibilityLabel(L10n.s(name)) } else { content } }
}
/// Giorno e ora in una riga di `DeskForm`. Sul telefono sono due selettori affiancati: quello unico del sistema, in inglese, tronca il giorno («04/12/20…»).
struct DeskMoment: View {
    let title: String
    @Binding var date: Date
    var time = true
    var until = Date.distantFuture
    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let shape = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        shape {
            DatePicker(L10n.s(title), selection: $date, in: ...until, displayedComponents: .date).labelsHidden().accessibilityLabel(L10n.s(title))
            if time { DatePicker("Ora", selection: $date, in: ...until, displayedComponents: .hourAndMinute).labelsHidden().accessibilityLabel(L10n.s("Ora")) }
        }.fixedSize(horizontal: !type.isAccessibilitySize, vertical: false).deskRow(title, named: false)
    }
    #else
    var body: some View { DatePicker(L10n.s(title), selection: $date, in: ...until, displayedComponents: time ? [.date, .hourAndMinute] : .date).deskRow(title) }
    #endif
}
/// Numero con meno e più.
struct DeskStep: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    init(_ title: String, value: Binding<Int>, in range: ClosedRange<Int>, step: Int = 1) { self.title = title; _value = value; self.range = range; self.step = step }
    var body: some View {
        HStack(spacing: 8) {
            Text(L10n.s(title)).deskType(.body).monospacedDigit(); Spacer()
            Button { value = max(range.lowerBound, value - step) } label: { Image(systemName: "minus").frame(width: 12) }.disabled(value <= range.lowerBound).accessibilityLabel("Meno")
            Button { value = min(range.upperBound, value + step) } label: { Image(systemName: "plus").frame(width: 12) }.disabled(value >= range.upperBound).accessibilityLabel("Più")
        }.buttonStyle(.desk).frame(minHeight: 36)
    }
}

/// Scelta a capsula: piena quando è accesa.
struct DeskChip: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View { Mark(c: c) }
    private struct Mark: View {
        let c: ToggleStyleConfiguration
        @Environment(\.colorScheme) private var scheme
        var body: some View {
            let t = CraftTheme(dark: scheme == .dark)
            Button { c.isOn.toggle() } label: {
                c.label.deskType(.body, .medium).lineLimit(1).fixedSize().padding(.horizontal, 12).frame(height: 34)
                    .foregroundStyle(c.isOn ? t.onAction : t.ink).background(c.isOn ? t.action : t.surface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(c.isOn ? .clear : t.rule, lineWidth: 1))
            }.buttonStyle(CraftPressStyle()).accessibilityAddTraits(c.isOn ? [.isToggle, .isSelected] : .isToggle)
        }
    }
}

/// Casella di spunta di WellCraft.
struct DeskCheck: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View { Mark(c: c) }
    private struct Mark: View {
        let c: ToggleStyleConfiguration
        @Environment(\.colorScheme) private var scheme
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            let t = CraftTheme(dark: scheme == .dark)
            Button { c.isOn.toggle() } label: {
                HStack(spacing: 9) {
                    RoundedRectangle(cornerRadius: 7).fill(c.isOn ? t.action : t.surface)
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(c.isOn ? .clear : t.edge, lineWidth: 1.2))
                        .overlay { if c.isOn { Image(systemName: "checkmark").deskType(.axis, .bold).foregroundStyle(t.onAction) } }
                        .frame(width: 20, height: 20)
                        .animation(CraftMotion.animation(.content), value: c.isOn)
                    c.label
                }.frame(minWidth: DeskTouch.least, minHeight: DeskTouch.least, alignment: .leading).contentShape(Rectangle()).opacity(enabled ? 1 : 0.45)
            }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityAddTraits(.isToggle).accessibilityValue(L10n.s(c.isOn ? L10n.s("Sì") : L10n.s("No")))
        }
    }
}

struct DeskSwitch: ToggleStyle {
    /// Senza il nome accanto. VoiceOver non lo legge più da solo: chi lo usa mette `.accessibilityLabel`.
    var bare = false
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            if !bare { configuration.label; Spacer(minLength: 8) }
            MoreSwitch(isOn: configuration.$isOn, label: "").accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine).accessibilityValue(L10n.s(configuration.isOn ? L10n.s("Acceso") : L10n.s("Spento"))).accessibilityAddTraits(.isButton)
    }
}

// MARK: - Testata di pagina

private struct DeskTitleKey: EnvironmentKey { static let defaultValue = "" }
private struct DeskAreaKey: EnvironmentKey { static let defaultValue = CraftArea.today }
private struct DeskParentKey: EnvironmentKey { static let defaultValue: MacView? = nil }
extension EnvironmentValues {
    var deskTitle: String { get { self[DeskTitleKey.self] } set { self[DeskTitleKey.self] = newValue } }
    var deskParent: MacView? { get { self[DeskParentKey.self] } set { self[DeskParentKey.self] = newValue } }
    var deskArea: CraftArea { get { self[DeskAreaKey.self] } set { self[DeskAreaKey.self] = newValue } }
}

/// Il menu con gli altri comandi di una riga o di un riquadro: la sola freccetta, in un pulsante come gli altri, tutto da premere (42 × 34).
/// Il menu senza bordo di sistema rispondeva solo in una striscia alta una dozzina di punti.
struct DeskMoreMenu<Content: View>: View {
    /// Di che cosa: VoiceOver legge «Altro, Pressa».
    let of: String
    @ViewBuilder let content: Content
    var body: some View {
        Menu { content } label: { CraftIcon(name: "down", size: 14, said: String(localized: "Altro, \(of)")) }
            .menuStyle(.button).buttonStyle(.desk).menuIndicator(.hidden).fixedSize()
    }
}

/// Freccia per tornare alla pagina dell'area, nelle viste che si aprono da lì.
struct DeskBack: View {
    @Environment(\.deskParent) private var parent
    @EnvironmentObject private var nav: MacNavigator
    var body: some View {
        if let parent, nav.main {
            Button { nav.show(parent) } label: { CraftIcon(name: "left", size: 18) }
                .buttonStyle(DeskBandButton()).help(L10n.s(parent.back)).accessibilityLabel(String(localized: "Torna a \(L10n.s(parent.back))"))
        }
    }
}

/// Il secondo largo quanto il primo, che non si vede.
private struct DeskSameWidth: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { subviews.first?.sizeThatFits(.unspecified) ?? .zero }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for v in subviews { v.place(at: CGPoint(x: b.midX, y: b.midY), anchor: .center, proposal: ProposedViewSize(b.size)) }
    }
}

#if os(macOS)
struct DeskHeader<Lead: View, Trail: View>: View {
    var search: Binding<String>?
    var prompt = "Cerca"
    @ViewBuilder let lead: Lead
    @ViewBuilder let trail: Trail
    @Environment(\.deskTitle) private var title
    @Environment(\.deskView) private var view
    @Environment(\.deskArea) private var area
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var notes = DeskNotes.shared
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        // Una scheda fra le altre ha gli stessi comandi: «Nota +», «Chiedi», e la ricerca al posto di «Altro» e «Personalizza».
        let note = DeskTabs.place(view)
        VStack(alignment: .leading, spacing: 14) {
        HStack(alignment: .center, spacing: note == nil ? 10 : 16) {
            // Fra le schede di un'area il titolo sta dove lo hanno le altre: passando non si sposta.
            if view?.tabbed == true { DeskHeading(title: title) } else {
                DeskBack().deskPart(.head)
                Text(L10n.s(title)).deskType(.title, .semibold).tracking(-0.9).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader).deskStay("titolo \(title)")
            }
            lead.padding(.leading, 6).deskPart(.head)
            if note == nil { Spacer(minLength: 12) }
            if let note {
                ViewThatFits(in: .horizontal) { tools(note, search, t); tools(note, search, t, bare: true) }
            } else if let search {
                HStack(spacing: 8) {
                    CraftIcon(name: "search", size: 16).foregroundStyle(t.sub).accessibilityHidden(true)
                    TextField(L10n.s(prompt), text: search).accessibilityLabel(L10n.s(prompt)).textFieldStyle(.plain).deskType(.body)
                    if !search.wrappedValue.isEmpty {
                        Button { search.wrappedValue = "" } label: { CraftIcon(name: "x", size: 13).foregroundStyle(t.sub) }.buttonStyle(.plain).accessibilityLabel("Cancella la ricerca")
                    }
                }.foregroundStyle(t.ink).padding(.horizontal, 14).frame(width: 270, height: 36).background(t.surface, in: RoundedRectangle(cornerRadius: 12)).deskPart(.head)
            }
            if note == nil { trail.deskPart(.head) }
        }.frame(minHeight: 36)
        if let note, notes.open(note) { QuickNoteField(place: note).environment(\.onBand, true).transition(.opacity).deskPart(.head) }
        DeskTabRow().deskStay("schede")
        }
        .buttonStyle(DeskBandButton()).foregroundStyle(.white)
        .padding(.horizontal, view?.tabbed == true ? DeskBoardMetrics.side + 12 : 34).padding(.top, 20).padding(.bottom, 18).frame(maxWidth: .infinity, alignment: .leading)
        // La stessa testata a colori delle pagine principali, senza la nota: qui si lavora su un elenco.
        .background {
            DeskBandFill(area: area).clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28)).padding(.horizontal, 14).ignoresSafeArea().deskPart(.band)
        }.deskBand().padding(.bottom, 12)
    }
    private func tools(_ note: QuickNoteField.Place, _ search: Binding<String>?, _ t: CraftTheme, bare: Bool = false) -> some View {
        HStack(spacing: 12) {
            Spacer(minLength: 0)
            DeskNoteButtons(place: note).environment(\.deskBandBare, bare)
            // Larga quanto i due pulsanti delle altre schede: passando, «Nota +» e «Chiedi» non si spostano.
            if let search {
                DeskSameWidth {
                    HStack(spacing: 12) { Button("Altro") {}; Button {} label: { Label("Personalizza", image: "icon-gear") } }.fixedSize().hidden()
                    field(search, t)
                }
            }
            trail.environment(\.deskBandBare, bare).deskPart(.head)
        }.fixedSize(horizontal: false, vertical: true)
    }
    private func field(_ search: Binding<String>, _ t: CraftTheme) -> some View {
        HStack(spacing: 8) {
            CraftIcon(name: "search", size: 16).foregroundStyle(t.sub).accessibilityHidden(true)
            TextField(L10n.s(prompt), text: search).accessibilityLabel(L10n.s(prompt)).textFieldStyle(.plain).deskType(.body)
            if !search.wrappedValue.isEmpty {
                Button { search.wrappedValue = "" } label: { CraftIcon(name: "x", size: 13).foregroundStyle(t.sub) }.buttonStyle(.plain).accessibilityLabel("Cancella la ricerca")
            }
        }.foregroundStyle(t.ink).padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36).background(t.surface, in: RoundedRectangle(cornerRadius: 12)).deskPart(.head)
    }
}
#else
/// La testata di una pagina aperta sopra la sezione: freccia e nome, sotto i comandi e la ricerca a tutta larghezza.
struct DeskHeader<Lead: View, Trail: View>: View {
    var search: Binding<String>?
    var prompt = "Cerca"
    @ViewBuilder let lead: Lead
    @ViewBuilder let trail: Trail
    @Environment(\.deskTitle) private var title
    @Environment(\.deskView) private var view
    @Environment(\.deskArea) private var area
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject private var nav: MacNavigator
    @ObservedObject private var notes = DeskNotes.shared
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let note = DeskTabs.place(view)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                if view?.tabbed != true {
                    Button { DeskUnfold.shared.leave { nav.back() } } label: { CraftIcon(name: "left", size: 20).frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("Indietro")
                }
                Text(L10n.s(title)).deskType(.title, .semibold).tracking(-0.9).lineLimit(2).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            }.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { if let note { DeskNoteButtons(place: note) }; lead; trail; Spacer(minLength: 0) }
                ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 10) { if let note { DeskNoteButtons(place: note) }; lead; trail } }.scrollBounceBehavior(.basedOnSize, axes: .horizontal).environment(\.deskBandScrolls, true)
            }
            if let search {
                HStack(spacing: 8) {
                    CraftIcon(name: "search", size: 16).foregroundStyle(t.sub).accessibilityHidden(true)
                    TextField(L10n.s(prompt), text: search).accessibilityLabel(L10n.s(prompt)).textFieldStyle(.plain).deskType(.body)
                    if !search.wrappedValue.isEmpty {
                        Button { search.wrappedValue = "" } label: { CraftIcon(name: "x", size: 14).foregroundStyle(t.sub).frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel("Cancella la ricerca")
                    }
                }.foregroundStyle(t.ink).padding(.leading, 14).frame(minHeight: 44).background(t.surface, in: RoundedRectangle(cornerRadius: 12))
            }
            if let note, notes.open(note) { QuickNoteField(place: note).environment(\.onBand, true).fixedSize(horizontal: false, vertical: true).transition(.opacity) }
            DeskTabRow()
        }
        .buttonStyle(DeskBandButton()).foregroundStyle(.white)
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 16).frame(maxWidth: .infinity, alignment: .leading)
        .background { DeskBandFill(area: area).clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 23, bottomTrailingRadius: 23)).ignoresSafeArea(edges: .top) }
        .padding(.bottom, 12)
    }
}
#endif

extension View {
    /// Testata con titolo, azioni e ricerca (al posto della barra degli strumenti di sistema).
    func deskBar<L: View, T: View>(search: Binding<String>? = nil, prompt: String = "Cerca", @ViewBuilder lead: () -> L, @ViewBuilder trail: () -> T) -> some View {
        VStack(spacing: 0) { DeskHeader(search: search, prompt: prompt, lead: lead, trail: trail); frame(maxWidth: .infinity, maxHeight: .infinity).deskPart(.body) }
    }
    func deskBar<T: View>(search: Binding<String>? = nil, prompt: String = "Cerca", @ViewBuilder trail: () -> T) -> some View {
        deskBar(search: search, prompt: prompt, lead: { EmptyView() }, trail: trail)
    }
    func deskBar(search: Binding<String>, prompt: String) -> some View { deskBar(search: search, prompt: prompt, lead: { EmptyView() }, trail: { EmptyView() }) }

    /// Controlli di Desk in tutta una finestra o in un foglio.
    func deskControls() -> some View {
        buttonStyle(.desk).textFieldStyle(DeskFieldStyle()).toggleStyle(DeskCheck()).scrollContentBackground(.hidden).monospacedDigit()
    }
    /// Foglio di Desk: fondo e controlli dell'app.
    func deskSheet() -> some View { modifier(DeskSheetModifier()) }
    /// Elenco di sistema dentro una scheda bianca.
    func deskList() -> some View { deskInset().scrollContentBackground(.hidden).padding(6).deskPanel().padding(.leading, 16).padding(.bottom, 16) }
    /// Riga scelta di un elenco: nel colore dell'area, con tutto il testo bianco. Vale anche quando l'elenco non è attivo.
    func deskSelected(_ on: Bool) -> some View { modifier(DeskSelectedRow(on: on)) }
    /// Scheda bianca intorno a un elenco.
    func deskPanel() -> some View { modifier(DeskPanelModifier()) }
}
private struct DeskSheetModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View { content.deskControls().background(CraftTheme(dark: scheme == .dark).background) }
}
private struct DeskPanelModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let t = CraftTheme(dark: scheme == .dark)
        content.clipShape(RoundedRectangle(cornerRadius: 22)).background(t.surface, in: RoundedRectangle(cornerRadius: 22))
            .shadow(color: .black.opacity(t.dark ? 0 : 0.06), radius: 5, y: 2)
    }
}

/// Due o tre parti affiancate, senza il separatore di sistema.
struct DeskSplit<Content: View>: View {
    /// Falso dove le colonne si adattano già da sole.
    var stacks = true
    @ViewBuilder let content: Content
    @Environment(\.deskRoom) private var room
    /// Sotto questa larghezza due colonne non ci stanno (per esempio con la chat aperta): una va sotto l'altra.
    static var least: CGFloat { 860 }
    var body: some View {
        let l = stacks && (room ?? .infinity) < Self.least ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
        l { content }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
extension View {
    /// La colonna di lato di `DeskSplit`: stretta accanto, a tutta larghezza quando sta sotto.
    @MainActor func deskSide(_ min: CGFloat, _ ideal: CGFloat, _ max: CGFloat) -> some View { modifier(DeskSideColumn(min: min, ideal: ideal, max: max)) }
}
private struct DeskSideColumn: ViewModifier {
    let min: CGFloat, ideal: CGFloat, max: CGFloat
    @Environment(\.deskRoom) private var room
    func body(content: Content) -> some View {
        let below = (room ?? .infinity) < DeskSplit<EmptyView>.least
        content.frame(minWidth: min, idealWidth: ideal, maxWidth: below ? .infinity : max)
    }
}

// MARK: - Tabella nello stile del telefono

struct DeskColumn<Row: Identifiable> {
    let title: String
    var weight: CGFloat = 160
    var fixed: CGFloat?
    let comparator: KeyPathComparator<Row>?
    let cell: (Row) -> AnyView

    init<C: View>(_ title: String, @ViewBuilder content: @escaping (Row) -> C) { self.title = title; comparator = nil; cell = { AnyView(content($0)) } }
    init<V: Comparable, C: View>(_ title: String, value: KeyPath<Row, V>, @ViewBuilder content: @escaping (Row) -> C) {
        self.title = title; comparator = KeyPathComparator(value); cell = { AnyView(content($0)) }
    }
    init<C: View>(_ title: String, value: KeyPath<Row, String>, @ViewBuilder content: @escaping (Row) -> C) {
        self.title = title; comparator = KeyPathComparator(value); cell = { AnyView(content($0)) }
    }
    init(_ title: String, value: KeyPath<Row, String>) { self.title = title; comparator = KeyPathComparator(value); cell = { AnyView(Text($0[keyPath: value])) } }
    init<C: View>(_ title: String, sortUsing c: KeyPathComparator<Row>, @ViewBuilder content: @escaping (Row) -> C) { self.title = title; comparator = c; cell = { AnyView(content($0)) } }

    func width(min: CGFloat? = nil, ideal: CGFloat? = nil, max: CGFloat? = nil) -> Self { var c = self; c.weight = ideal ?? min ?? 160; return c }
    func width(_ w: CGFloat) -> Self { var c = self; c.fixed = w; return c }
}

@resultBuilder enum DeskColumnBuilder<Row: Identifiable> {
    static func buildExpression(_ c: DeskColumn<Row>) -> [DeskColumn<Row>] { [c] }
    static func buildBlock(_ c: [DeskColumn<Row>]...) -> [DeskColumn<Row>] { c.flatMap { $0 } }
}

/// Righe ordinabili e selezionabili: clic, ⌘ clic, frecce. Stesse chiamate della tabella di sistema.
struct DeskTable<Row: Identifiable>: View {
    let rows: [Row]
    let columns: [DeskColumn<Row>]
    private var one: Binding<Row.ID?>?
    private var many: Binding<Set<Row.ID>>?
    private var order: Binding<[KeyPathComparator<Row>]>?
    private var menu: ((Row.ID) -> AnyView)?
    @State private var hover: Row.ID?
    @FocusState private var focus: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.deskArea) private var area

    init(_ rows: [Row], selection: Binding<Row.ID?>? = nil, sortOrder: Binding<[KeyPathComparator<Row>]>? = nil, @DeskColumnBuilder<Row> columns: () -> [DeskColumn<Row>]) {
        self.rows = rows; one = selection; order = sortOrder; self.columns = columns()
    }
    init(_ rows: [Row], selection: Binding<Set<Row.ID>>, sortOrder: Binding<[KeyPathComparator<Row>]>? = nil, @DeskColumnBuilder<Row> columns: () -> [DeskColumn<Row>]) {
        self.rows = rows; many = selection; order = sortOrder; self.columns = columns()
    }
    func rowMenu<M: View>(@ViewBuilder _ m: @escaping (Row.ID) -> M) -> Self { var c = self; c.menu = { AnyView(m($0)) }; return c }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        GeometryReader { g in
            let w = widths(g.size.width - 44)
            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    header(w, t)
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { r in row(r, w, t).id(r.id) }
                        }.padding(.horizontal, 8).padding(.bottom, 10)
                    }
                }
                #if os(macOS)
                .onMoveCommand { d in if let id = step(d == .down ? 1 : d == .up ? -1 : 0) { proxy.scrollTo(id) } }
                #endif
            }
        }
        .deskPanel().padding(.horizontal, 16).padding(.bottom, 16)
        .focusable(one != nil || many != nil).focused($focus).focusEffectDisabled()
    }

    private func widths(_ total: CGFloat) -> [CGFloat] {
        let gaps = CGFloat(max(0, columns.count - 1)) * 12
        let fixed = columns.compactMap(\.fixed).reduce(0, +)
        let sum = max(1, columns.filter { $0.fixed == nil }.map(\.weight).reduce(0, +))
        let free = max(0, total - gaps - fixed)
        return columns.map { $0.fixed ?? free * $0.weight / sum }
    }
    private func header(_ w: [CGFloat], _ t: CraftTheme) -> some View {
        HStack(spacing: 12) {
            ForEach(Array(columns.enumerated()), id: \.offset) { i, c in
                let current = order?.wrappedValue.first
                let on = c.comparator != nil && current?.keyPath == c.comparator?.keyPath
                Group {
                    if let k = c.comparator, order != nil {
                        Button { sort(k) } label: {
                            HStack(spacing: 4) {
                                Text(L10n.s(c.title)).lineLimit(1)
                                if on { Image(systemName: current?.order == .reverse ? "chevron.down" : "chevron.up").deskType(.axis, .bold) }
                            }.foregroundStyle(on ? t.ink : t.sub).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityHint("Ordina")
                    } else { Text(L10n.s(c.title)).foregroundStyle(t.sub).lineLimit(1) }
                }.deskType(.note, on ? .semibold : .medium).frame(width: w[i], alignment: .leading)
            }
        }.padding(.horizontal, 22).frame(height: 42).overlay(alignment: .bottom) { Rectangle().fill(t.rule).frame(height: 1).padding(.horizontal, 14) }
    }
    private func row(_ r: Row, _ w: [CGFloat], _ t: CraftTheme) -> some View {
        let on = isOn(r.id), text: Color? = on ? .white : nil
        return HStack(spacing: 12) {
            ForEach(Array(columns.enumerated()), id: \.offset) { i, c in c.cell(r).lineLimit(2).frame(width: w[i], alignment: .leading) }
        }
        .deskType(.body).padding(.horizontal, 14).frame(minHeight: 40)
        .foregroundStyle(text ?? t.ink).environment(\.deskPicked, on)
        .background(RoundedRectangle(cornerRadius: 12).fill(on ? DeskPicked.fill(area, t) : hover == r.id ? t.ink.opacity(0.04) : .clear))
        .contentShape(Rectangle())
        .onHover { inside in if inside { hover = r.id } else if hover == r.id { hover = nil } }
        .onTapGesture { pick(r.id); focus = true }
        .contextMenu { if let menu { menu(r.id) } }
        .accessibilityElement(children: .contain).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func isOn(_ id: Row.ID) -> Bool { one?.wrappedValue == id && one != nil || many?.wrappedValue.contains(id) == true }
    private func pick(_ id: Row.ID) {
        if let one { one.wrappedValue = id }
        if let many {
            if DeskPicked.adding { if many.wrappedValue.contains(id) { many.wrappedValue.remove(id) } else { many.wrappedValue.insert(id) } }
            else { many.wrappedValue = [id] }
        }
    }
    private func step(_ by: Int) -> Row.ID? {
        guard by != 0, !rows.isEmpty else { return nil }
        let now = one?.wrappedValue ?? many?.wrappedValue.first
        let i = rows.firstIndex { $0.id == now }.map { min(max($0 + by, 0), rows.count - 1) } ?? 0
        pick(rows[i].id); return rows[i].id
    }
    private func sort(_ k: KeyPathComparator<Row>) {
        guard let order else { return }
        if let c = order.wrappedValue.first, c.keyPath == k.keyPath { var n = c; n.order = c.order == .forward ? .reverse : .forward; order.wrappedValue = [n] }
        else { order.wrappedValue = [k] }
    }
}

/// La riga scelta, in elenchi e tabelle.
enum DeskPicked {
    /// ⌘ premuto: la riga si aggiunge alla scelta.
    static var adding: Bool {
        #if os(macOS)
        return NSEvent.modifierFlags.contains(.command)
        #else
        return false
        #endif
    }
    /// Il colore dell'area. Con il tema scuro è una sua tonalità intermedia: si stacca dal fondo e il bianco sopra resta oltre 4,5 a 1.
    static func fill(_ a: CraftArea, _ t: CraftTheme) -> Color {
        switch a {
        case .training, .today: return t.color(0x2B52C4, 0x476CD5)
        case .nutrition: return t.color(0x4C6A14, 0x5D7B23)
        case .health: return t.color(0x87367B, 0xA35697)
        case .mind: return t.color(0x14665A, 0x2C7E70)
        case .more: return t.color(0x12151A, 0x6A727D)
        }
    }
}
private struct DeskPickedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Vero dentro una riga scelta: i testi secondari e i collegamenti diventano bianchi.
    var deskPicked: Bool { get { self[DeskPickedKey.self] } set { self[DeskPickedKey.self] = newValue } }
}

private struct DeskSelectedRow: ViewModifier {
    let on: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.deskArea) private var area
    func body(content: Content) -> some View {
        let t = CraftTheme(dark: scheme == .dark)
        content.foregroundStyle(on ? .white : t.ink).environment(\.deskPicked, on).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 5)
            .background(on ? DeskPicked.fill(area, t) : .clear, in: RoundedRectangle(cornerRadius: 12))
            #if os(macOS)
            .background(DeskPlainSelection())
            #endif
    }
}
#if os(macOS)
/// Toglie l'evidenziazione disegnata da AppKit; la scelta, le frecce e VoiceOver restano quelli dell'elenco.
private struct DeskPlainSelection: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            var v: NSView? = superview
            while let x = v, !(x is NSTableView) { v = x.superview }
            (v as? NSTableView)?.selectionHighlightStyle = .none
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
}
#endif
