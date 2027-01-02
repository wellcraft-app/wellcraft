import SwiftUI

// Componenti condivisi di Allenamento A (stile v6, schermate/allenamento.html).

// MARK: - Tema e utilità

struct TAThemed<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder let content: (CraftTheme) -> Content
    var body: some View { content(CraftTheme(dark: scheme == .dark)) }
}

/// Misure delle schermate di Allenamento, in un posto solo (a 393 pt).
/// Sono misure visive: il bersaglio al tocco resta di 44 pt e con il testo grande le altezze crescono.
enum TAMeasure {
    static let margin: CGFloat = 16
    static let gap: CGFloat = 8
    static let tap: CGFloat = 44
    static let thumb = CGSize(width: 72, height: 62)     // la figura è 6:5: un riquadro alto la rimpicciolisce
    static let thumbGap: CGFloat = 4, thumbRadius: CGFloat = 4, thumbBar: CGFloat = 4
    static let title: CGFloat = 20, subtitle: CGFloat = 16
    static let pill: CGFloat = 37
    static let circle: CGFloat = 36
    static let field = CGSize(width: 80, height: 36)
    static let fieldRadius: CGFloat = 8
    static let pitch: CGFloat = 50
    static let check: CGFloat = 18
    static let rirDot: CGFloat = 20
}

extension CraftTheme {
    var taTrain: Color { accent(.training) }
    var taDanger: Color { color(0xB3261E, 0xFFB4AB) }
    var taShadowColor: Color { dark ? .black.opacity(0.16) : Color(hex: 0x151B26).opacity(0.06) }
    var taShadowRadius: CGFloat { 5 }
    var taShine: Color { .white.opacity(dark ? 0.21 : 0.94) }
}

extension View {
    /// color-mix(accent p%, base) del design: base piena con la tinta sopra.
    func taMixed<S: Shape>(_ shape: S, base: Color, tint: Color, _ p: Double) -> some View {
        background { shape.fill(base); shape.fill(tint.opacity(p)) }
    }
}

/// Testo che segue le dimensioni di sistema (Dynamic Type), come `healthFont` in Salute.
/// Alla dimensione normale è identico a `.system(size:)`. I numeri grandi (orologi) crescono al massimo di un terzo.
struct TAFontModifier: ViewModifier {
    @ScaledMetric private var scaled: CGFloat
    private let base: CGFloat
    private let weight: Font.Weight
    #if os(macOS)
    // Il Mac non applica le dimensioni di sistema: per le catture si usa la scala di iOS (corpo 17 → 23, 28, 33, 40).
    @Environment(\.dynamicTypeSize) private var type
    private var factor: CGFloat {
        switch type {
        case .xLarge: 19 / 17; case .xxLarge: 21 / 17; case .xxxLarge: 23 / 17
        case .accessibility1: 28 / 17; case .accessibility2: 33 / 17; case .accessibility3: 40 / 17
        default: 1
        }
    }
    #else
    private let factor: CGFloat = 1
    #endif
    init(_ size: CGFloat, _ weight: Font.Weight) {
        _scaled = ScaledMetric(wrappedValue: size, relativeTo: .body)
        base = size
        self.weight = weight
    }
    func body(content: Content) -> some View {
        content.font(.system(size: craftSize(base >= 28 ? min(scaled * factor, base * 1.35) : scaled * factor), weight: weight))
    }
}

/// Solo per le catture: `--se` (375 × 667) e `--text a3` (testo massimo della seduta).
struct TACapture: ViewModifier {
    func body(content: Content) -> some View {
        if TrainingDemoPrep.has("--se") || TrainingDemoPrep.has("--text") {
            content.frame(width: TrainingDemoPrep.has("--se") ? 375 : nil, height: TrainingDemoPrep.has("--se") ? 667 : nil)
                .dynamicTypeSize(TrainingDemoPrep.has("--text") ? .accessibility3 : .large)
        } else { content }
    }
}

extension View {
    func taFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View { modifier(TAFontModifier(size, weight)) }
}

func taTr(_ size: CGFloat, _ em: CGFloat) -> CGFloat { size * em }

/// Migliaia con il punto, come nel design (1.000 kg).
func taThousands(_ n: Int) -> String {
    let s = String(n)
    guard s.count > 3 else { return s }
    var out = "", c = 0
    for ch in s.reversed() { if c == 3 { out.append("."); c = 0 }; out.append(ch); c += 1 }
    return String(out.reversed())
}

// MARK: - Testata

struct TANavButton {
    let icon: String
    let label: String
    let action: () -> Void
}

struct TAPlainButton: View {
    let item: TANavButton
    var body: some View {
        TAThemed { t in
            Button(action: item.action) {
                CraftIcon(name: item.icon, size: 21).foregroundStyle(t.ink)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(t.surface).shadow(color: t.taShadowColor, radius: t.taShadowRadius, y: 3))
            }.buttonStyle(CraftPressStyle()).accessibilityLabel(L10n.s(item.label))
        }
    }
}

struct TANav: View {
    let title: String
    var root = false
    var leading: TANavButton?
    var trailing: TANavButton?
    var body: some View {
        TAThemed { t in
            HStack(spacing: 10) {
                if !root {
                    if let leading { TAPlainButton(item: leading) } else { Color.clear.frame(width: 44, height: 44) }
                }
                if root {
                    Text(L10n.s(title)).taFont(28, .semibold).tracking(taTr(28, -0.04))
                        .accessibilityAddTraits(.isHeader)
                        .padding(.leading, 4).frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
                } else {
                    Text(L10n.s(title)).taFont(17, .semibold).tracking(taTr(17, -0.025))
                        .frame(maxWidth: .infinity).lineLimit(1)
                }
                if let trailing, !root { TAPlainButton(item: trailing) }
                else if !root { Color.clear.frame(width: 44, height: 44) }
            }
            .padding(.horizontal, 14).frame(minHeight: 52).foregroundStyle(root ? .white : t.ink)
            .craftSectionHeader(.training, root: root, command: trailing?.icon) { if let trailing { TAPlainButton(item: trailing) } }
            .background {
                if !root { LinearGradient(stops: [.init(color: t.taTrain.opacity(0.20), location: 0),
                                       .init(color: t.taTrain.opacity(0.05), location: 0.8),
                                       .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .background(t.background).ignoresSafeArea(edges: .top) }
            }
            .accessibilityAddTraits(root ? [] : .isHeader)
        }
    }
}

// MARK: - Pagina

struct TAPage<Content: View, Bottom: View>: View {
    let nav: TANav
    @ViewBuilder let content: Content
    @ViewBuilder let bottom: Bottom
    var body: some View {
        TAThemed { t in
            VStack(spacing: 0) {
                nav
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) { content }
                        .padding(.horizontal, TAMeasure.margin).padding(.bottom, 24)
                        .frame(maxWidth: 620).frame(maxWidth: .infinity)
                }
            }
            .modifier(TACapture())
            .craftPageBackground(t.background, root: nav.root)
            .foregroundStyle(t.ink).monospacedDigit()
            .craftDock(Bottom.self != EmptyView.self) { bottom }
        }
    }
}

// MARK: - Componenti

struct TACard<Content: View>: View {
    var current = false
    var padding = EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)
    var top: CGFloat = 12
    @ViewBuilder let content: Content
    var body: some View {
        TAThemed { t in
            let shape = RoundedRectangle(cornerRadius: 22)
            content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
                .background(shape.fill(t.surface).shadow(color: t.taShadowColor, radius: t.taShadowRadius, y: 3))
                .overlay {
                    if current {
                        shape.strokeBorder(t.surface, lineWidth: 1)
                        shape.strokeBorder(t.taTrain.opacity(0.30), lineWidth: 1)
                    }
                }
                .padding(.top, top)
        }
    }
}

struct TAPrimary: View {
    let title: String
    var top: CGFloat = 14
    var shadow = false
    var action: () -> Void
    var body: some View {
        TAThemed { t in
            Button(action: action) {
                Text(L10n.s(title)).taFont(17, .semibold).foregroundStyle(t.onAction)
                    .frame(maxWidth: .infinity, minHeight: 52).padding(.horizontal, 12)
                    .background(RoundedRectangle(cornerRadius: 17).fill(t.action))
            }.buttonStyle(CraftPressStyle())
                .shadow(color: shadow ? .black.opacity(t.dark ? 0.28 : 0.15) : .clear, radius: 8, y: 5)
                .padding(.top, top)
        }
    }
}

struct TASecondary: View {
    let title: String
    var top: CGFloat = 8
    var minHeight: CGFloat = 52
    var size: CGFloat = 17
    var action: () -> Void = {}
    var body: some View {
        TAThemed { t in
            Button(action: action) {
                Text(L10n.s(title)).taFont(size, .medium).foregroundStyle(t.ink)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: minHeight).padding(.horizontal, 12)
                    .background(RoundedRectangle(cornerRadius: 17).fill(t.surface))
                    .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(t.edge, lineWidth: 1))
            }.buttonStyle(TAPressStyle()).padding(.top, top)
        }
    }
}

struct TAGhost: View {
    let title: String
    let icon: String
    var action: () -> Void = {}
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                CraftIcon(name: icon, size: 21)
                Text(L10n.s(title)).taFont(15, .medium)
            }.frame(maxWidth: .infinity, minHeight: 44)
        }.buttonStyle(CraftPressStyle()).padding(.top, 4)
    }
}

struct TAPips: View {
    let on: Int
    var total = 4
    var top: CGFloat = 10
    var body: some View {
        TAThemed { t in
            HStack(spacing: 5) {
                ForEach(0..<max(total, 1), id: \.self) { i in
                    RoundedRectangle(cornerRadius: 4)
                        .fill(i < on ? t.taTrain : Color.clear).frame(height: 8)
                        .overlay { if i >= on { RoundedRectangle(cornerRadius: 4).strokeBorder(t.edge, lineWidth: 1) } }
                }
            }.padding(.top, top).padding(.bottom, 4).accessibilityHidden(true)
        }
    }
}

struct TARow: Identifiable {
    enum Lead { case none, glyph(String), sig(String), figure(FigureView) }
    let id = UUID()
    var lead: Lead = .none
    var title: String
    var small = ""
    /// `small` su una riga sola, tagliata in fondo: per i nomi scritti dalla persona.
    var smallOneLine = false
    var value = ""
    var chev = false
    var toggle: Binding<Bool>?
    var action: (() -> Void)?
}

struct TASwitch: View {
    let on: Bool
    var body: some View {
        TAThemed { t in
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule().fill(on ? t.action : t.rule)
                    .overlay { if !on { Capsule().strokeBorder(t.edge, lineWidth: 1) } }
                Circle().fill(t.surface).frame(width: 24, height: 24).padding(3)
            }.frame(width: 50, height: 30)
        }
    }
}

/// L'unico interruttore di Allenamento, anche per i `Toggle`.
struct TASwitchStyle: ToggleStyle {
    /// Solo l'interruttore, quando l'etichetta la mostra già la riga.
    var bare = false
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 11) {
                if !bare { configuration.label.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading) }
                TASwitch(on: configuration.isOn)
            }.frame(minHeight: TAMeasure.tap).contentShape(Rectangle())
        }.buttonStyle(TAPressStyle()).accessibilityAddTraits(.isToggle).accessibilityValue(L10n.s(configuration.isOn ? L10n.s("Attivo") : L10n.s("Spento")))
    }
}

struct TARowList: View {
    let rows: [TARow]
    var minHeight: CGFloat = 56
    var vpad: CGFloat = 6
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        TAThemed { t in
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                    Group {
                        if let toggle = r.toggle {
                            Button { toggle.wrappedValue.toggle() } label: { row(r, t) }.buttonStyle(TAPressStyle())
                                .accessibilityAddTraits(toggle.wrappedValue ? .isSelected : [])
                        } else if let action = r.action {
                            Button(action: action) { row(r, t) }.buttonStyle(TAPressStyle())
                        } else { row(r, t) }
                    }
                    .overlay(alignment: .top) { if i > 0 { Rectangle().fill(t.rule).frame(height: 1) } }
                }
            }
        }
    }
    func row(_ r: TARow, _ t: CraftTheme) -> some View {
        HStack(spacing: 11) {
            switch r.lead {
            case .glyph(let name):
                CraftIcon(name: name, size: 18).foregroundStyle(t.taTrain).frame(width: 32, height: 32)
                    .taMixed(RoundedRectangle(cornerRadius: 10), base: t.surface, tint: t.taTrain, 0.10)
            case .sig(let s):
                Text(L10n.s(s)).taFont(13, .semibold).foregroundStyle(t.taTrain).frame(width: 40, height: 40)
                    .taMixed(RoundedRectangle(cornerRadius: 12), base: t.surface, tint: t.taTrain, 0.10)
                    .accessibilityHidden(true)
            case .figure(let f):
                f.frame(width: 48).accessibilityHidden(true)
            case .none: EmptyView()
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(L10n.s(r.title)).taFont(15, .medium)
                if !r.small.isEmpty {
                    Text(L10n.s(r.small)).taFont(13).foregroundStyle(t.sub).lineLimit(r.smallOneLine ? 1 : nil).fixedSize(horizontal: false, vertical: true)
                }
                // Misure di accessibilità: il valore va sotto il titolo, altrimenti lo schiaccia («Sto/ric/o»).
                if typeSize.isAccessibilitySize, !r.value.isEmpty {
                    Text(L10n.s(r.value)).taFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !r.value.isEmpty, !typeSize.isAccessibilitySize {
                Text(L10n.s(r.value)).taFont(13).foregroundStyle(t.sub).multilineTextAlignment(.trailing).lineLimit(1)
                    .layoutPriority(1)
            }
            if let toggle = r.toggle { TASwitch(on: toggle.wrappedValue) }
            if r.chev { CraftIcon(name: "right", size: 16).foregroundStyle(t.sub) }
        }
        .padding(.vertical, vpad).frame(minHeight: minHeight).contentShape(Rectangle())
    }
}

struct TASection: View {
    let text: String
    var body: some View {
        Text(L10n.s(text)).taFont(16, .semibold).tracking(taTr(16, -0.032))
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 5).padding(.top, 18).padding(.trailing, 5)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Aggiunte condivise dalle schermate di Allenamento A

/// Foglio con titolo e pulsante di chiusura (impostazioni, note, selezione).
struct TASheetPage<Content: View>: View {
    let title: String
    var doneTitle = "Fine"
    /// `false` quando il contenuto scorre già da sé (un elenco).
    var scrolls = true
    var onDone: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        TAThemed { t in
            VStack(spacing: 0) {
                Group {
                    if typeSize.isAccessibilitySize {
                        // Coi caratteri molto grandi titolo e pulsante non stanno sulla stessa riga: il titolo va sotto, per intero.
                        VStack(alignment: .leading, spacing: 0) {
                            done(t).frame(maxWidth: .infinity, alignment: .trailing)
                            heading.fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
                        }.dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    } else {
                        HStack(spacing: 10) {
                            Color.clear.frame(width: 60, height: 44)
                            heading.frame(maxWidth: .infinity).lineLimit(1)
                            done(t).layoutPriority(1)
                        }
                    }
                }.padding(.horizontal, 14).frame(minHeight: 52)
                if scrolls {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) { content }
                            .padding(.horizontal, TAMeasure.margin).padding(.bottom, 24).frame(maxWidth: 620).frame(maxWidth: .infinity)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 0) { content }
                        .padding(.horizontal, TAMeasure.margin).frame(maxWidth: 620).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
            .background(t.background.ignoresSafeArea()).foregroundStyle(t.ink).monospacedDigit()
        }
    }
    private var heading: some View {
        Text(L10n.s(title)).taFont(17, .semibold).tracking(taTr(17, -0.025)).accessibilityAddTraits(.isHeader)
    }
    /// Largo almeno 60; un nome più lungo prende il suo posto e non si taglia.
    private func done(_ t: CraftTheme) -> some View {
        Button(action: onDone) {
            Text(L10n.s(doneTitle)).taFont(17, .semibold).foregroundStyle(t.taTrain).lineLimit(1)
                .frame(minWidth: 60, minHeight: 44, alignment: .trailing).contentShape(Rectangle())
        }.buttonStyle(TAPressStyle())
    }
}

/// Campo di testo nel registro del design: superficie, filo, raggio 11.
struct TAInput: View {
    /// Vuoto: niente nome sopra il campo, resta l'invito dentro.
    let title: String
    @Binding var text: String
    var prompt = ""
    var numeric = false
    var body: some View {
        TAThemed { t in
            VStack(alignment: .leading, spacing: 4) {
                if !title.isEmpty { Text(L10n.s(title)).taFont(13).foregroundStyle(t.sub) }
                TextField("", text: $text, prompt: Text(L10n.s(prompt)).foregroundStyle(t.sub))
                    .accessibilityLabel(L10n.s(title.isEmpty ? prompt : title))
                    #if os(iOS)
                    .keyboardType(numeric ? .decimalPad : .default)
                    #endif
                    .taFont(17, .medium).padding(.horizontal, 12).frame(minHeight: 48)
                    .background(RoundedRectangle(cornerRadius: 12).fill(t.surface))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(t.edge, lineWidth: 1))
            }
        }
    }
}

/// «1:24» da secondi.
func taClock(_ s: Int) -> String { String(format: "%d:%02d", max(0, s) / 60, max(0, s) % 60) }

/// Numero con la virgola, senza zeri inutili: 62.5 → «62,5», 24 → «24».
func taNum(_ v: Double?, digits: Int = 2) -> String { Fmt.n(v, digits: digits) }

/// Legge un numero scritto a mano (accetta virgola e punto).
func taParse(_ text: String, thousands: Bool = true) -> Double? {
    Fmt.plain(text, thousands: thousands)
}

func taDismissKeyboard() {
    #if os(iOS)
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    #endif
}

/// Avviso di errore o di stato in una riga di testo (permesso negato, dato mancante).
struct TANote: View {
    let text: String
    var body: some View {
        TAThemed { t in
            Text(L10n.s(text)).taFont(13).foregroundStyle(t.sub).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Errore nel punto dell'azione

/// Cosa non è riuscito, perché, e «Riprova»: resta dove è stata fatta l'azione.
/// Riscontro di pressione per righe e pulsanti secondari: come `CraftPressStyle`, ma un pulsante spento resta visibilmente spento.
struct TAPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Dimmed(configuration: configuration) }
    private struct Dimmed: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            CraftPressStyle().makeBody(configuration: configuration).opacity(enabled ? 1 : 0.4)
        }
    }
}

struct TAInlineError: View {
    let title: String
    let message: String
    var retry: () -> Void
    var body: some View {
        TAThemed { t in
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s(title)).taFont(15, .semibold).foregroundStyle(t.taDanger)
                    Text(L10n.s(message)).taFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                TASecondary(title: "Riprova", top: 0, minHeight: 44, size: 15, action: retry).fixedSize()
            }
            .padding(12)
            .background(t.surface, in: RoundedRectangle(cornerRadius: 17))
            .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(t.taDanger, lineWidth: 1))
            .accessibilityElement(children: .contain)
        }
    }
}

extension CoreStore {
    /// L'anteprima del riscaldamento. Se non riesce si dice perché, e la seduta resta com'è.
    func taWarmup(_ workout: Int, _ exercise: Int) -> J? {
        switch taTry("training.workout.warmup", ["workout_id": workout, "exercise_id": exercise, "preview": true]) {
        case .success(let r): return r
        case .failure(let f): failure = f; return nil
        }
    }
    /// Come `perform`, ma l'errore torna a chi chiama invece di finire nell'alert globale.
    func taTry(_ cmd: String, _ args: [String: Any] = [:]) -> Result<J, CoreFailure> {
        do { return .success(try run(cmd, args)) }
        catch let e as CoreFailure { return .failure(e) }
        catch { return .failure(CoreFailure(code: "core", message: error.localizedDescription)) }
    }
}
