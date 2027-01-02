import SwiftUI

// Componenti dell'area Altro e sistema, disegnati come nell'HTML «Altro v6» (classi .card, .row, .toggle, .seg,
// .btn, .warn, .meter, .radio, .tag, .sheet).

enum MoreArea { case neutral, train, food, health, mind }

struct MoreStyle {
    let t: CraftTheme
    init(_ scheme: ColorScheme) { t = CraftTheme(dark: scheme == .dark) }
    var dark: Bool { t.dark }
    var bgHex: UInt32 { dark ? 0x0A0B0E : 0xDADEE5 }
    var surfaceHex: UInt32 { dark ? 0x23272F : 0xFFFFFF }
    var danger: Color { Color(hex: dark ? 0xFF9C93 : 0xB3261E) }
    /// Tinta grafite della testata (`--blue-source:#566072`) a una percentuale sul fondo.
    func tint(_ pct: Double) -> Color { Self.mix(0x566072, pct, over: bgHex) }
    func color(_ a: MoreArea) -> Color {
        switch a { case .neutral: return t.ink; case .train: return t.accent(.training); case .food: return t.accent(.nutrition); case .health: return t.accent(.health); case .mind: return t.accent(.mind) }
    }
    func glyphBackground(_ a: MoreArea) -> Color {
        let hex: UInt32
        switch a {
        case .neutral: hex = dark ? 0xF2F4F7 : 0x12151A
        case .train: hex = dark ? 0x8FAEFF : 0x2B52C4
        case .food: hex = dark ? 0xABCB69 : 0x4C6A14
        case .health: hex = dark ? 0xE29DD5 : 0x87367B
        case .mind: hex = dark ? 0x7FD1C0 : 0x14665A
        }
        return Self.mix(hex, 0.10, over: surfaceHex)
    }
    static func mix(_ fg: UInt32, _ pct: Double, over bg: UInt32) -> Color {
        func ch(_ s: Int) -> Double {
            let f = Double((fg >> s) & 255), b = Double((bg >> s) & 255)
            return (f * pct + b * (1 - pct)) / 255
        }
        return Color(.sRGB, red: ch(16), green: ch(8), blue: ch(0), opacity: 1)
    }
}

/// La larghezza che c'è, quando la schermata sta dentro un riquadro di Desk: niente testata, niente scorrimento, niente schede
/// nelle schede. Sul telefono non c'è mai.
private struct MoreInlineKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }
extension EnvironmentValues { var moreInline: CGFloat? { get { self[MoreInlineKey.self] } set { self[MoreInlineKey.self] = newValue } } }

/// Due parti una sotto l'altra; affiancate dove lo spazio basta.
struct MoreColumns<A: View, B: View>: View {
    @ViewBuilder var first: A
    @ViewBuilder var second: B
    @Environment(\.moreInline) private var inline
    var body: some View {
        let l = (inline ?? 0) >= 760 ? AnyLayout(HStackLayout(alignment: .top, spacing: 44)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        l {
            VStack(alignment: .leading, spacing: 0) { first }.frame(maxWidth: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 0) { second }.frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

// MARK: - Pagina

enum MorePageKind { case root, inner, modal, step }

/// Pagina con testata come nel design: titolo grande (radice e primo avvio) o pulsante tondo + titolo centrato.
struct MorePage<Content: View, Foot: View>: View {
    let title: String
    var kind: MorePageKind = .inner
    var onBack: (() -> Void)?
    @ViewBuilder var content: Content
    @ViewBuilder var foot: Foot
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.askLeave) private var ask
    @Environment(\.colorScheme) private var scheme
    @Environment(\.moreInline) private var inline

    @ViewBuilder var body: some View { if inline == nil { page } else { inside } }

    /// Dentro un riquadro: il titolo del riquadro c'è già. Un passo in più ha il suo, con «Indietro».
    private var inside: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !router.path.isEmpty || onBack != nil {
                HStack(spacing: 10) {
                    Button(action: goBack) { HStack(spacing: 6) { CraftIcon(name: "back", size: 16).accessibilityHidden(true); Text("Indietro") }.todayFont(14, .semibold).frame(minHeight: max(32, DeskTouch.least)).contentShape(Rectangle()) }.buttonStyle(.plain)
                    Text(L10n.s(title)).todayFont(15, .semibold).accessibilityAddTraits(.isHeader)
                }.padding(.bottom, 8)
            }
            content
            if Foot.self != EmptyView.self { VStack(alignment: .leading, spacing: 0) { foot }.padding(.top, 8) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading).foregroundStyle(MoreStyle(scheme).t.ink).monospacedDigit()
    }

    private var page: some View {
        let st = MoreStyle(scheme)
        return VStack(spacing: 0) {
            header(st)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content }
                    .padding(.horizontal, 14).padding(.top, kind == .root ? 4 : 8).padding(.bottom, 24)
                    .frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
            if Foot.self != EmptyView.self {
                VStack(spacing: 0) { foot }
                    .padding(.horizontal, 14).padding(.bottom, 14).padding(.top, 4)
                    .frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(st.t.ink).monospacedDigit()
        .craftPageBackground(st.t.background, root: kind == .root)
        .background(alignment: .top) {
            if kind != .root { LinearGradient(stops: kind == .step
                           ? [.init(color: st.tint(0.24), location: 0), .init(color: st.tint(0.13), location: 0.55), .init(color: st.t.background, location: 1)]
                           : [.init(color: st.tint(0.20), location: 0), .init(color: st.tint(0.05), location: 0.8), .init(color: st.t.background, location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: kind == .step ? 150 : 120).ignoresSafeArea(edges: .top) }
        }
    }

    private func goBack() {
        let go = { if let onBack { onBack() } else if router.sheet != nil { dismiss() } else { router.back() } }
        if let ask { ask(go) } else { go() }
    }

    @ViewBuilder private func header(_ st: MoreStyle) -> some View {
        switch kind {
        case .root:
            Text(L10n.s(title)).todayFont(28, .semibold).tracking(-1)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 18).frame(maxWidth: .infinity, alignment: .leading)
                .craftSectionHeader(.more)
        case .step:
            VStack(alignment: .leading, spacing: 0) {
                if onBack != nil { roundButton(st, icon: "back", label: "Indietro") }
                else { Color.clear.frame(height: 44) }
                Text(L10n.s(title)).todayFont(32, .semibold).tracking(-1.1)
                    .accessibilityAddTraits(.isHeader).padding(.horizontal, 4).padding(.top, 2).padding(.bottom, 12)
            }.padding(.horizontal, 14).frame(maxWidth: .infinity, alignment: .leading)
        case .inner, .modal:
            HStack(spacing: 10) {
                roundButton(st, icon: kind == .modal ? "close" : "back", label: kind == .modal ? L10n.s("Chiudi") : L10n.s("Indietro"))
                Text(L10n.s(title)).todayFont(17, .semibold).tracking(-0.4).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
                Color.clear.frame(width: 44, height: 44)
            }.padding(.horizontal, 14).frame(minHeight: 52)
        }
    }

    private func roundButton(_ st: MoreStyle, icon: String, label: String) -> some View {
        Button(action: goBack) {
            CraftIcon(name: icon, size: 21).frame(width: 44, height: 44)
                .background(Circle().fill(st.t.surface).shadow(color: .black.opacity(st.dark ? 0.16 : 0.06), radius: 5, y: 2))
        }.buttonStyle(.plain).accessibilityLabel(L10n.s(label))
    }
}

extension MorePage where Foot == EmptyView {
    init(title: String, kind: MorePageKind = .inner, onBack: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, kind: kind, onBack: onBack, content: content, foot: { EmptyView() })
    }
}

// MARK: - Schede, etichette, righe

private struct MoreDividedStack: _VariadicView_UnaryViewRoot {
    func body(children: _VariadicView.Children) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(children.enumerated()), id: \.offset) { i, c in
                if i > 0 { MoreDivider() }
                c
            }
        }
    }
}

struct MoreDivider: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View { Rectangle().fill(MoreStyle(scheme).t.rule).frame(height: 1) }
}

/// Scheda con righe separate da una linea (`.card` + `.rows`).
struct MoreCard<Content: View>: View {
    var dense = false
    var pad = false
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme
    @Environment(\.moreInline) private var inline
    @ViewBuilder var body: some View {
        if inline == nil { card } else {
            VStack(alignment: .leading, spacing: 0) {
                MoreDivider()
                if pad { VStack(alignment: .leading, spacing: 0) { content }.padding(.vertical, 12) } else { _VariadicView.Tree(MoreDividedStack()) { content } }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, spacing > 0 ? 6 : 0)
        }
    }
    private var card: some View {
        Group {
            if pad { VStack(alignment: .leading, spacing: 0) { content }.padding(17) }
            else { _VariadicView.Tree(MoreDividedStack()) { content }.padding(.vertical, 4).padding(.horizontal, 16) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22).fill(MoreStyle(scheme).t.surface).shadow(color: .black.opacity(scheme == .dark ? 0.16 : 0.05), radius: 5, y: 2))
        .padding(.top, spacing)
    }
}

struct MoreLabel: View {
    let text: String
    /// Schermate `.dense` del design: 15 pt e 11 pt sopra.
    var dense = false
    @Environment(\.moreInline) private var inline
    var body: some View {
        Text(L10n.s(text)).todayFont(dense ? 15 : 16, .semibold).tracking(-0.3)
            .padding(.top, dense ? 11 : 16).padding(.horizontal, inline == nil ? 3 : 0).padding(.bottom, -4).accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MoreNote: View {
    let text: String
    var body: some View {
        Text(L10n.s(text)).todayFont(13).foregroundStyle(MoreStyle(scheme).t.sub)
            .padding(.top, 9).padding(.bottom, inline != nil && DeskTouch.least > 0 ? 8 : 0).padding(.horizontal, inline == nil ? 5 : 0).frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
    @Environment(\.colorScheme) private var scheme
    @Environment(\.moreInline) private var inline
}

/// Tessera con icona del design (`.glyph`).
struct MoreGlyph: View {
    let icon: String
    var area: MoreArea = .neutral
    var size: CGFloat = 32
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let st = MoreStyle(scheme)
        CraftIcon(name: icon, size: size * 0.56).foregroundStyle(st.color(area))
            .frame(width: size, height: size).background(st.glyphBackground(area), in: RoundedRectangle(cornerRadius: size * 0.31))
    }
}

struct MoreRowLabel: View {
    var icon: String?
    var area: MoreArea = .neutral
    let title: String
    var detail: String?
    var value: String?
    var chevron = false
    var danger = false
    var minHeight: CGFloat = 52
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let st = MoreStyle(scheme), big = type.isAccessibilitySize   // col testo molto grande il valore va sotto il titolo, o le parole si spezzano
        HStack(spacing: 11) {
            if let icon { MoreGlyph(icon: icon, area: area) }
            VStack(alignment: .leading, spacing: 0) {
                Text(L10n.s(title)).todayFont(15, .medium).foregroundStyle(danger ? st.danger : st.t.ink)
                if let detail, !detail.isEmpty {
                    Text(L10n.s(detail)).todayFont(13).foregroundStyle(st.t.sub).fixedSize(horizontal: false, vertical: true)
                }
                if big, let value, !value.isEmpty { Text(L10n.s(value)).todayFont(13).foregroundStyle(st.t.sub) }
            }
            Spacer(minLength: 6)
            if !big, let value, !value.isEmpty { Text(L10n.s(value)).todayFont(13).foregroundStyle(st.t.sub).multilineTextAlignment(.trailing) }
            if chevron { CraftIcon(name: "right", size: 16).foregroundStyle(st.t.sub) }
        }
        .padding(.vertical, minHeight < 52 ? 2 : 6).frame(minHeight: minHeight).contentShape(Rectangle())
    }
}

/// Riga che si tocca.
struct MoreRow: View {
    var icon: String?
    var area: MoreArea = .neutral
    let title: String
    var detail: String?
    var value: String?
    var chevron = true
    var danger = false
    var dense = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            MoreRowLabel(icon: icon, area: area, title: title, detail: detail, value: value, chevron: chevron, danger: danger, minHeight: dense ? 44 : 52)
        }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

/// Riga informativa (nessuna azione).
struct MoreInfoRow: View {
    var icon: String?
    var area: MoreArea = .neutral
    let title: String
    var detail: String?
    var value: String?
    var body: some View {
        MoreRowLabel(icon: icon, area: area, title: title, detail: detail, value: value).accessibilityElement(children: .combine)
    }
}

/// Riga con interruttore.
struct MoreToggleRow: View {
    var icon: String?
    var area: MoreArea = .neutral
    let title: String
    var detail: String?
    @Binding var isOn: Bool
    var enabled = true
    var dense = false
    var body: some View {
        Toggle(isOn: $isOn) {
            MoreRowLabel(icon: icon, area: area, title: title, detail: detail, minHeight: dense ? 44 : 52)
        }.toggleStyle(MoreToggleStyle()).disabled(!enabled)
    }
}

/// Solo l'interruttore (51 × 31) del design, per le righe in cui il resto della riga fa un'altra cosa.
struct MoreSwitch: View {
    @Binding var isOn: Bool
    var label: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let t = MoreStyle(scheme).t
        Button { isOn.toggle() } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? t.action : t.edge)
                Circle().fill(isOn ? t.onAction : Color.white).frame(width: 27, height: 27).padding(2)
            }.frame(width: 51, height: 31)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isOn)
                .opacity(isEnabled ? 1 : 0.45).frame(minWidth: 51, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(L10n.s(label)).accessibilityValue(L10n.s(isOn ? L10n.s("Acceso") : L10n.s("Spento")))
            .accessibilityAddTraits(.isButton)
    }
}

struct MoreToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
            MoreSwitch(isOn: configuration.$isOn, label: "").accessibilityHidden(true)
        }
        .contentShape(Rectangle()).onTapGesture { if isEnabled { configuration.isOn.toggle() } }
        .accessibilityElement(children: .combine)
        .accessibilityValue(L10n.s(configuration.isOn ? L10n.s("Acceso") : L10n.s("Spento")))
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Pulsanti e controlli

enum MoreButtonStyle { case primary, ghost, text, danger, off, dangerGhost }

struct MoreButton: View {
    let title: String
    var style: MoreButtonStyle = .primary
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.moreInline) private var inline
    @ViewBuilder var body: some View {
        #if os(macOS)
        // In un riquadro di Desk i pulsanti sono quelli di Desk: larghi quanto il nome, non quanto la riga.
        if inline != nil {
            let red = style == .danger || style == .dangerGhost
            Group {
                if style == .text || style == .danger { Button(L10n.s(title), role: red ? .destructive : nil, action: action).buttonStyle(.deskLink) }
                else { Button(L10n.s(title), role: red ? .destructive : nil, action: action).buttonStyle(DeskButtonStyle(kind: style == .primary ? .primary : .normal)) }
            }.fixedSize().padding(.top, 10)
        } else { capsule }
        #else
        capsule
        #endif
    }
    private var capsule: some View {
        let st = MoreStyle(scheme), t = st.t
        let (fg, bg, stroke, h): (Color, Color, Color?, CGFloat) = {
            switch style {
            case .primary: return (t.onAction, t.action, nil, 52)
            case .ghost: return (t.ink, t.surface, t.edge, 52)
            case .dangerGhost: return (st.danger, t.surface, t.edge, 52)
            case .text: return (t.ink, .clear, nil, 44)
            case .danger: return (st.danger, .clear, nil, 44)
            case .off: return (t.sub, t.background, t.edge, 52)
            }
        }()
        return Button(action: action) {
            Text(L10n.s(title)).todayFont(style == .text || style == .danger ? 15 : 17, style == .text || style == .danger ? .medium : .semibold)
                .multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: h).padding(.horizontal, 16)
                .foregroundStyle(fg).background(bg, in: Capsule())
                .overlay { if let stroke { Capsule().strokeBorder(stroke, lineWidth: 1) } }
                .clipShape(Capsule())
                .opacity(isEnabled || style == .off ? 1 : 0.5)
        }.buttonStyle(CraftPressStyle()).padding(.top, style == .text || style == .danger ? 6 : (style == .primary ? 14 : 8))
    }
}

/// Selettore a segmenti (`.seg`).
struct MoreSegments<V: Hashable>: View {
    let options: [(V, String)]
    @Binding var selection: V
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = MoreStyle(scheme).t
        HStack(spacing: 3) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                let on = o.0 == selection
                Button { selection = o.0 } label: {
                    Text(L10n.s(o.1)).todayFont(15, on ? .semibold : .regular).frame(maxWidth: .infinity, minHeight: 44)
                        .background { if on { Capsule().fill(t.surface) } }
                        .overlay { if on { Capsule().strokeBorder(t.ink, lineWidth: 1.5) } }
                        .contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }.padding(3).background(t.background, in: Capsule()).padding(.vertical, 8)
    }
}

struct MoreRadio: View {
    var on: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = MoreStyle(scheme).t
        Circle().strokeBorder(on ? t.action : t.edge, lineWidth: on ? 7 : 2).frame(width: 22, height: 22).accessibilityHidden(true)
    }
}

struct MoreTag: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = MoreStyle(scheme).t
        Text(L10n.s(text)).todayFont(13).foregroundStyle(t.sub).padding(.horizontal, 7).padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(t.edge, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
    }
}

/// Riquadro di avviso con bordo grafite (`.warn`).
struct MoreWarn: View {
    let lead: String
    var strong: String = ""
    var tail: String = ""
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = MoreStyle(scheme).t
        HStack(alignment: .top, spacing: 10) {
            CraftIcon(name: "alert", size: 20)
            (Text(L10n.s(lead)) + Text(L10n.s(strong)).fontWeight(.bold) + Text(L10n.s(tail))).todayFont(14).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.padding(.horizontal, 14).padding(.vertical, 13).frame(maxWidth: .infinity, alignment: .leading)
            .background(t.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(t.ink, lineWidth: 1.5)).padding(.top, 12)
            .accessibilityElement(children: .combine)
    }
}

/// Barra con segmenti per area (`.meter`).
struct MoreMeter: View {
    let parts: [(MoreArea, Double)]
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let st = MoreStyle(scheme)
        let total = max(parts.reduce(0) { $0 + $1.1 }, 1)
        GeometryReader { g in
            HStack(spacing: 2) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                    Rectangle().fill(st.color(p.0)).frame(width: max(0, (g.size.width - CGFloat(parts.count - 1) * 2) * p.1 / total))
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.frame(height: 10).background(st.t.background).clipShape(RoundedRectangle(cornerRadius: 6)).padding(.top, 12).padding(.bottom, 6)
            .accessibilityHidden(true)
    }
}

/// Foglio di conferma dal basso con sfondo scurito (`.dim` + `.sheet`), disegnato qui per restare identico nelle catture.
struct MoreConfirmSheet<Content: View>: View {
    var onDismiss: () -> Void
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme
    @Environment(\.moreInline) private var inline
    @ViewBuilder var body: some View {
        if inline == nil { sheet } else {
            // Nel riquadro la domanda sta sotto il comando che l'ha fatta, e la pagina scorre finché si vede.
            VStack(alignment: .leading, spacing: 0) { content }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(MoreStyle(scheme).danger, lineWidth: 1.5)).background(DeskInView()).padding(.top, 14).transition(.opacity)
        }
    }
    private var sheet: some View {
        let t = MoreStyle(scheme).t
        return ZStack(alignment: .bottom) {
            Color(hex: 0x0A0B0E).opacity(0.52).ignoresSafeArea().onTapGesture(perform: onDismiss).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Capsule().fill(t.edge).frame(width: 38, height: 5).frame(maxWidth: .infinity).padding(.bottom, 14)
                content
            }.padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 14)
                .background(t.surface, in: RoundedRectangle(cornerRadius: 30))
                .overlay(RoundedRectangle(cornerRadius: 30).strokeBorder(.white.opacity(scheme == .dark ? 0.21 : 0.94)))
                .shadow(color: .black.opacity(0.18), radius: 12, y: 5).padding(8)
                .frame(maxWidth: 560)
                .accessibilityAddTraits(.isModal)
        }.transition(.opacity)
    }
}

/// Testo con una parte in grassetto, come nelle note dell'HTML.
struct MoreBody: View {
    let text: String
    var sub = true
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Text(L10n.s(text)).todayFont(15).foregroundStyle(sub ? MoreStyle(scheme).t.sub : MoreStyle(scheme).t.ink)
            .fixedSize(horizontal: false, vertical: true).padding(.top, 6).frame(maxWidth: .infinity, alignment: .leading)
    }
}
