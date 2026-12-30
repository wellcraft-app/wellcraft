import SwiftUI

// La testata colorata delle sezioni. Ognuna ha il suo colore, Oggi li tiene tutti. Passando da una all'altra la testata resta ferma e cambia
// colore, titolo e comandi (`SectionDeckView`).

private struct SectionSwipeKey: EnvironmentKey { static let defaultValue: SectionSwipe? = nil }
extension EnvironmentValues {
    /// Presente solo nelle cinque radici: lì la testata comune sta dietro la pagina, che resta trasparente.
    var craftSwipe: SectionSwipe? {
        get { self[SectionSwipeKey.self] }
        set { self[SectionSwipeKey.self] = newValue }
    }
}

/// I colori della testata, gli stessi su Mac e telefono. Oggi li tiene tutti e quattro.
extension CraftArea {
    var bandStops: [Gradient.Stop] {
        func s(_ c: UInt32, _ at: CGFloat) -> Gradient.Stop { .init(color: Color(hex: c), location: at) }
        switch self {
        case .today: return [s(0x2746B4, 0), s(0x2C3E8C, 0.26), s(0x3F5434, 0.55), s(0x5A4350, 0.76), s(0x6B2F63, 1)]
        case .training: return [s(0x2C52C6, 0), s(0x22398A, 1)]
        case .nutrition: return [s(0x4F6E18, 0), s(0x33480F, 1)]
        case .health: return [s(0x87367B, 0), s(0x5B2A5A, 1)]
        case .mind: return [s(0x17705F, 0), s(0x0E4239, 1)]
        default: return [s(0x4A5464, 0), s(0x2E3642, 1)]
        }
    }
}

/// Il fondo sul telefono: le sfumature di tutte le sezioni una sull'altra. A mescolarsi sono solo le opacità. La sfumatura è orizzontale,
/// così da fermi la testata e la fascia della nota, che scorre con la pagina, combaciano. Durante un passaggio il fondo è uno solo.
struct CraftBannerFill: View {
    let width: CGFloat
    let weight: (CraftArea) -> Double
    var body: some View {
        ZStack {
            Color(hex: 0x1B2440)
            ForEach([CraftArea.today, .training, .nutrition, .health, .mind, .more]) { a in
                LinearGradient(stops: a.bandStops, startPoint: .leading, endPoint: .trailing).opacity(weight(a))
            }
        }
    }
}

private let bannerShape = UnevenRoundedRectangle(bottomLeadingRadius: 23, bottomTrailingRadius: 23)

/// Testata ferma di Allenamento, Nutrizione, Salute e Altro: titolo e, a destra, al massimo un comando.
/// Nelle radici la pagina ne tiene solo il posto: a disegnarla è il contenitore delle sezioni, sopra le pagine.
private struct SectionHeader<Command: View>: ViewModifier {
    let area: CraftArea
    let key: String?
    let command: Command
    @Environment(\.craftSwipe) private var swipe
    func body(content: Content) -> some View {
        HStack(spacing: 0) {
            content.frame(maxWidth: .infinity)
            if key != nil { command.padding(.trailing, 14) }
        }
        .opacity(swipe == nil ? 1 : 0).accessibilityHidden(swipe != nil).allowsHitTesting(swipe == nil)
        .frame(minHeight: 60).padding(.bottom, 6).foregroundStyle(.white)
        .background {
            // Fuori dalle radici (catture, rimandi) il fondo se lo disegna da sé.
            if swipe == nil {
                GeometryReader { g in CraftBannerFill(width: g.size.width) { $0 == area ? 1 : 0 }.clipShape(bannerShape) }
                    .ignoresSafeArea(edges: .top)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("sezioni")).maxY } action: { swipe?.report(area, height: $0) }
        .padding(.bottom, 8)
    }
}

/// Consegna un pezzo di testata al contenitore delle sezioni. Passa a ogni ricalcolo della pagina, mai mentre il dito si muove.
struct HeadPort {
    let swipe: SectionSwipe
    let area: CraftArea
    let title: AnyView
    @MainActor func send() { swipe.setHead(area, title) }
}
struct RowPort {
    let swipe: SectionSwipe
    let area: CraftArea
    let row: AnyView, more: AnyView
    @MainActor func send() { swipe.setRow(area, row, more) }
}
#if os(iOS)
extension HeadPort: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { let v = UIView(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v: UIView, context: Context) { send() }
}
extension RowPort: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { let v = UIView(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v: UIView, context: Context) { send() }
}
#else
extension HeadPort: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ v: NSView, context: Context) { send() }
}
#endif

private struct SectionHeaderHost<Title: View, Command: View>: View {
    let area: CraftArea
    let title: Title
    let key: String?
    let command: Command
    @Environment(\.craftSwipe) private var swipe
    var body: some View {
        title.modifier(SectionHeader(area: area, key: key, command: command))
            .background {
                if let swipe {
                    HeadPort(swipe: swipe, area: area, title: AnyView(title.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, 6).foregroundStyle(.white))).accessibilityHidden(true)
                }
            }
    }
}

/// Fondo della testata di Oggi: da fermo scorre con la pagina.
struct TodayBanner: View {
    let topInset: CGFloat
    /// Sotto continua la fascia dei comandi: gli angoli tondi li ha lei. Con quelli anche qui restava scoperta una scheggia bianca ai lati.
    var continues = false
    @Environment(\.craftSwipe) private var swipe
    var body: some View {
        // Il fondo continua sopra la testata: trascinando verso il basso lo scorrimento scopre una copia
        // speculare della sfumatura (uguale al bordo, quindi senza giunzione) e non la fascia vuota.
        GeometryReader { g in
            let fill = CraftBannerFill(width: g.size.width) { $0 == .today ? 1 : 0 }.frame(width: g.size.width, height: g.size.height)
            ZStack(alignment: .top) {
                fill.scaleEffect(x: 1, y: -1).offset(y: -g.size.height)
                if continues { fill } else { fill.clipShape(bannerShape) }
            }
        }
        .ignoresSafeArea(edges: .top)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("sezioni")) } action: { r in
            swipe?.report(.today, height: r.height - topInset)
        }
    }
}

private struct SectionPageBackground: ViewModifier {
    let color: Color
    let root: Bool
    @Environment(\.craftSwipe) private var swipe
    func body(content: Content) -> some View { content.background((root && swipe != nil ? .clear : color).ignoresSafeArea()) }
}

/// Titolo di una sezione senza comandi a destra: sta fermo sulla fascia colorata mentre la pagina scorre.
struct SectionTitle: View {
    let title: String, area: CraftArea
    var body: some View {
        Text(L10n.s(title)).todayFont(28, .semibold).tracking(-1.1).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.leading, 18).padding(.trailing, 14).frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .craftSectionHeader(area)
    }
}

extension View {
    /// Testata di una sezione (solo la sua radice): testo bianco sul colore della sezione.
    @ViewBuilder func craftSectionHeader(_ area: CraftArea, root: Bool = true) -> some View {
        if root { SectionHeaderHost(area: area, title: self, key: nil, command: EmptyView()) } else { self }
    }
    /// Con un comando a destra. `command` nil: nessuno. Nelle radici sull'iPhone il titolo sta da solo: i comandi hanno la loro fila.
    @ViewBuilder func craftSectionHeader<C: View>(_ area: CraftArea, root: Bool = true, command key: String?, @ViewBuilder _ view: () -> C) -> some View {
        if root { SectionHeaderHost(area: area, title: self, key: key, command: view()) } else { self }
    }
    /// Fondo di una pagina; la radice di una sezione resta trasparente, sotto c'è la testata comune.
    func craftPageBackground(_ color: Color, root: Bool) -> some View { modifier(SectionPageBackground(color: color, root: root)) }
}
