import SwiftUI
import Combine
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Vocabolario di movimento: poche molle con nome, uguali in tutta l'app. Si usa SEMPRE questo, mai `.easeInOut(0.3)`
/// o molle scritte a mano nelle schermate. Tutte sono interrompibili (molle: un nuovo tocco riparte dalla velocità
/// corrente), nessuna rimbalza oltre il necessario, e con «Riduci movimento» diventano una dissolvenza breve.
///
///  nome      uso                                             molla
///  .tap      pressione di pulsanti, righe, chip, interruttori  risposta 0,22 s · smorzamento 0,9
///  .section  passaggio fra Oggi, Allenamento, Nutrizione…      risposta 0,34 s · smorzamento 1 (senza rimbalzo)
///  .content  righe che entrano/escono, schede che si aprono,   risposta 0,32 s · smorzamento 0,92
///            elenchi che cambiano, barre che si riempiono
///  .sheet    fogli, menu, anteprime che salgono dal basso      risposta 0,42 s · smorzamento 0,86
///  .number   cifre e anelli che cambiano valore                risposta 0,40 s · smorzamento 1
///  .fade     comparsa/scomparsa senza spostamento (anche con   easeOut 0,18 s
///            «Riduci movimento»)
///
/// Frequenza: ciò che si fa decine di volte al giorno (sezioni, pressioni) resta breve e senza rimbalzo;
/// i rimbalzi, se servono, solo per eventi rari (fine seduta, obiettivo raggiunto).
enum CraftMotion {
    enum Kind { case tap, section, content, sheet, number, fade }

    static var reduced: Bool {
        #if canImport(UIKit)
        return UIAccessibility.isReduceMotionEnabled
        #else
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #endif
    }
    /// Niente animazioni durante le catture e nel banco di prova «--no-motion».
    static var off: Bool { (CraftLaunch.capture || CraftLaunch.args.contains("--no-motion")) && !CraftLaunch.args.contains("--con-movimento") }

    static func animation(_ kind: Kind) -> Animation? {
        if off { return nil }
        if reduced { return .easeOut(duration: 0.15) }
        switch kind {
        case .tap: return .spring(response: 0.22, dampingFraction: 0.9)
        case .section: return .spring(response: 0.34, dampingFraction: 1)
        case .content: return .spring(response: 0.32, dampingFraction: 0.92)
        case .sheet: return .spring(response: 0.42, dampingFraction: 0.86)
        case .number: return .spring(response: 0.40, dampingFraction: 1)
        case .fade: return .easeOut(duration: 0.18)
        }
    }

    // Compatibilità con il codice esistente: `standard` = .content, `quick` = .tap.
    static var standard: Animation? { animation(.content) }
    static var quick: Animation? { animation(.tap) }

    static func run(_ kind: Kind = .content, _ body: () -> Void) {
        if let a = animation(kind) { withAnimation(a, body) } else { body() }
    }

    /// Transizioni nominate. Con «Riduci movimento» solo dissolvenza.
    static func appear(from edge: Edge = .bottom) -> AnyTransition {
        reduced ? .opacity : .move(edge: edge).combined(with: .opacity)
    }
    /// Una riga o una scheda che entra: piccolo scarto e dissolvenza.
    static var item: AnyTransition { reduced ? .opacity : .offset(y: 8).combined(with: .opacity) }
    static var scaleFade: AnyTransition { reduced ? .opacity : .scale(scale: 0.96).combined(with: .opacity) }
}

extension View {
    /// Anima un cambio di valore con una molla del vocabolario.
    func craftAnimation<V: Equatable>(_ kind: CraftMotion.Kind = .content, value: V) -> some View {
        animation(CraftMotion.animation(kind), value: value)
    }
    /// Cifre che cambiano: scorrono invece di scattare.
    func craftNumber<V: Equatable>(value: V) -> some View {
        contentTransition(CraftMotion.reduced ? .identity : .numericText()).animation(CraftMotion.animation(.number), value: value)
    }
}

extension View {
    /// Ombra di una superficie di vetro (barra, ricerca): disegnata una volta sola come immagine, vuota sotto il vetro.
    /// `.shadow` sul vetro intero la ricalcolerebbe a ogni fotogramma in cui si muove quello che c'è dietro.
    func craftGlassShadow<S: Shape>(_ shape: S, _ color: Color, radius: CGFloat, y: CGFloat) -> some View {
        background {
            shape.fill(.black).shadow(color: color, radius: radius, y: y)
                .overlay { shape.fill(.black).blendMode(.destinationOut) }
                .padding(30).drawingGroup().padding(-30)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// Pressione dei pulsanti: si abbassano appena e si attenuano, poi tornano con una molla breve.
/// Solo trasformazioni e opacità (GPU), mai il layout.
struct CraftPressStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !CraftMotion.reduced ? scale : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(CraftMotion.animation(.tap), value: configuration.isPressed)
    }
}

/// Pagine pubbliche di WellCraft citate nell'app (linea guida 5.1.1(i): l'informativa deve essere raggiungibile dall'app).
enum CraftLinks {
    static var privacy: URL { URL(string: "https://wellcraft.eu/\(L10n.isItalian ? "informativa-app" : "privacy-en").html")! }
    static let contact = "contatti@wellcraft.eu"
}

/// Archivio App Store: compilato con `WC_STORE`, l'app non mostra né usa Salute. Il Diario c'è. Le altre build restano come sono.
enum CraftStore {
    #if WC_STORE
    static let noHealth = true
    #else
    static let noHealth = false
    #endif
    /// Prima versione minima: professionisti, inviti, servizi ospitati da WellCraft e piani di prova arrivano dopo.
    /// Vale per tutte le build, iPhone e Desk; per lavorarci si compila con `WC_PROS`. I dati già scritti restano nell'archivio.
    #if WC_PROS
    static let hidesUnfinished = false
    #else
    static let hidesUnfinished = true
    #endif
}

enum CraftArea: String, CaseIterable, Identifiable {
    case today, training, nutrition, health, mind, more
    var id: String { rawValue }
    /// Salute non esiste nella build Store: nessun percorso (pulsante, avviso, argomento di avvio) deve aprirle.
    var isAvailable: Bool { !(CraftStore.noHealth && self == .health) }
    var title: String {
        switch self { case .today: return "Oggi"; case .training: return "Allenamento"; case .nutrition: return "Nutrizione"; case .health: return "Salute"; case .mind: return "Diario"; case .more: return "Impostazioni" }
    }
    var icon: String {
        switch self { case .today: return "calendar"; case .training: return "train"; case .nutrition: return "food"; case .health: return "health"; case .mind: return "mind"; case .more: return "gear" }
    }
}

struct CraftTheme {
    let dark: Bool
    var background: Color { color(0xDADEE5, 0x0A0B0E) }
    var surface: Color { color(0xFFFFFF, 0x23272F) }
    var ink: Color { color(0x12151A, 0xF2F4F7) }
    var sub: Color { color(0x444C58, 0xBDC5D0) }
    var rule: Color { color(0xD8DCE2, 0x424852) }
    var edge: Color { color(0x6F7886, 0x8792A2) }
    var action: Color { color(0x171B22, 0xEEF0F3) }
    var onAction: Color { color(0xFFFFFF, 0x12151A) }
    func accent(_ area: CraftArea) -> Color {
        switch area {
        case .training, .today: return color(0x2B52C4, 0x8FAEFF)
        case .nutrition: return color(0x4C6A14, 0xABCB69)
        case .health: return color(0x87367B, 0xE29DD5)
        case .mind: return color(0x14665A, 0x7FD1C0)
        case .more: return ink
        }
    }
    func color(_ light: UInt32, _ dark: UInt32) -> Color { Color(hex: self.dark ? dark : light) }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255,
                  green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1)
    }
}

struct ScreenRoute: Hashable, Identifiable {
    let area: CraftArea
    let screen: String
    var id: String { area.rawValue + "/" + screen }
}

#if !WELLCRAFT_DESK   // Desk ha il suo, che protegge l'archivio vero (mac/App/Theme.swift)
/// Avvio diretto per il confronto con il design: `--screen training/seduta --scheme dark`.
enum CraftLaunch {
    static var args: [String] { ProcessInfo.processInfo.arguments }
    /// Avvio di prova: dati inventati o archivio indicato a mano. Niente promemoria veri.
    static let isTrial = args.contains("--demo") || args.contains("--db")
    /// Le scelte di aspetto restano fra un avvio e l'altro; nelle prove solo con `--ricorda`.
    static let remembers = !isTrial || args.contains("--ricorda")
    static func value(_ key: String) -> String? {
        guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    /// Cartella di foto e documenti.
    static var dataFolder: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("WellCraft", isDirectory: true) }
    static var capture: Bool { value("--screen") != nil || value("--scheme") != nil }
    /// Finestra fissa 390 × 844 solo su Mac: su iPhone la vista occupa lo schermo.
    static var macCapture: Bool {
        #if os(macOS)
        return capture
        #else
        return false
        #endif
    }
    static var scheme: ColorScheme? {
        switch value("--scheme") { case "dark": return .dark; case "light": return .light; default: return nil }
    }
}
#endif

final class CraftRouter: ObservableObject {
    /// Non è @Published: nessuna vista la legge, e pubblicarla ricalcolerebbe la radice alla fine di ogni swipe.
    var area: CraftArea = .today { willSet { areaWillChange.send(newValue) } }
    let areaWillChange = PassthroughSubject<CraftArea, Never>()
    @Published var path: [ScreenRoute] = [] { didSet { if let t = target, t.path != path { t.path = path } } }
    @Published var sheet: ScreenRoute? { didSet { if let t = target, t.sheet != sheet { t.sheet = sheet } } }

    /// Router vero: legge gli argomenti di avvio.
    init() {
        if let target = CraftLaunch.value("--screen") {
            let parts = target.split(separator: "/").map(String.init)
            if let a = CraftArea(rawValue: parts[0]), a.isAvailable { area = a }
            if parts.count > 1, parts[1] != "ingresso", MacView(rawValue: parts[1])?.tabbed != true { path = [ScreenRoute(area: area, screen: parts[1])] }
        }
    }

    // MARK: Copia per sezione
    // Ogni sezione viva sotto la barra riceve una copia del router che si aggiorna solo mentre la sezione è in primo
    // piano: così le sezioni nascoste non ricalcolano la vista a ogni cambio di stato. Le azioni vanno sempre al router vero.
    private var target: CraftRouter?
    private var link: [AnyCancellable] = []
    /// L'area della copia è quella della sua sezione e non cambia mai. Non va copiata da `parent.$area`: la copia si
    /// aggancia dentro quell'emissione, riceve il valore vecchio e apre le schermate nell'area sbagliata.
    init(mirroring parent: CraftRouter, area: CraftArea) { target = parent; self.area = area }
    func attach() {
        guard let t = target, link.isEmpty else { return }
        // La sezione non ha bisogno di sapere quali schermate ha sopra: ricalcolarla mentre una si apre farebbe scattare
        // l'apertura. Si rinfresca quando ci si torna (timer partiti, sedute iniziate), ad animazione finita.
        link = [t.$path.map(\.isEmpty).merge(with: t.$sheet.map { $0 == nil }).dropFirst(2).filter { $0 }
            .debounce(for: .seconds(0.5), scheduler: DispatchQueue.main).sink { [weak self] _ in self?.objectWillChange.send() }]
    }
    func detach() { link.removeAll() }

    /// Su Mac una schermata del telefono non si impila: ha un riquadro nelle Impostazioni, una pagina sua, o un foglio.
    var divert: ((ScreenRoute) -> Bool)?
    func open(_ screen: String, area: CraftArea? = nil) {
        if let t = target { t.open(screen, area: area ?? self.area); return }
        guard (area ?? shownArea).isAvailable else { return }
        let r = ScreenRoute(area: area ?? shownArea, screen: screen)
        if divert?(r) != true { path.append(r) }
    }
    func show(_ screen: String, area: CraftArea? = nil) {
        if let t = target { t.show(screen, area: area ?? self.area); return }
        guard (area ?? shownArea).isAvailable else { return }
        sheet = ScreenRoute(area: area ?? shownArea, screen: screen)
    }
    /// Area della schermata in vista: può essere diversa dalla sezione (da Nutrizione a «La tua IA», che è in Altro).
    private var shownArea: CraftArea { path.last?.area ?? area }
    func select(_ area: CraftArea) {
        if let t = target { t.select(area); return }
        guard area.isAvailable else { return }
        if !path.isEmpty { path = [] }
        self.area = area   // l'animazione è della radice (SectionDeckView)
    }
    /// Passa a un'area e apre subito una sua schermata interna (per esempio da Oggi a «Prima della seduta»).
    func go(_ area: CraftArea, _ screen: String) {
        if let t = target { t.go(area, screen); return }
        guard area.isAvailable else { return }
        let r = ScreenRoute(area: area, screen: screen)
        sheet = nil; path = []; self.area = area
        if divert?(r) != true { path = [r] }
    }
    /// Una richiesta di Oggi per la pagina di un'altra area («Rispondi», «Una pagina di Diario»): la pagina la prende quando compare.
    private(set) var pending: TodayGo?
    func ask(_ area: CraftArea, _ go: TodayGo) {
        if let t = target { t.ask(area, go); return }
        pending = go; select(area)
    }
    func take(_ wanted: (TodayGo) -> Bool) -> TodayGo? {
        if let t = target { return t.take(wanted) }
        guard let p = pending, wanted(p) else { return nil }
        pending = nil; return p
    }
    /// Torna alla radice dell'area (per esempio dopo «Fatto» a fine seduta).
    func root() {
        if let t = target { t.root(); return }
        sheet = nil; path = []
    }
    func back() {
        if let t = target { t.back(); return }
        if !path.isEmpty { path.removeLast() }
    }
}

struct CraftCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    var inset: CGFloat = 16
    @ViewBuilder let content: Content
    var body: some View {
        content.padding(inset).frame(maxWidth: .infinity, alignment: .leading)
            .background(CraftTheme(dark: scheme == .dark).surface, in: RoundedRectangle(cornerRadius: 22))
    }
}

struct CraftButton: View {
    let title: String
    var secondary = false
    var destructive = false
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Button(action: action) {
            Text(L10n.s(title)).todayFont(17, .semibold)
                .frame(maxWidth: .infinity).padding(.vertical, 14)
                .foregroundStyle(destructive ? Color.red : secondary ? t.ink : t.onAction)
                .background(destructive || secondary ? Color.clear : t.action, in: RoundedRectangle(cornerRadius: 16))
        }.buttonStyle(CraftPressStyle())
    }
}

struct CraftRow: View {
    let title: String
    var detail = ""
    var value = ""
    var icon = ""
    var action: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Group {
            if let action { Button(action: action) { row(t) }.buttonStyle(.plain) }
            else { row(t) }
        }
    }
    private func row(_ t: CraftTheme) -> some View {
        HStack(spacing: 12) {
            if !icon.isEmpty { Image(systemName: icon).frame(width: 24).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.s(title)).todayFont(15, .medium)
                if !detail.isEmpty { Text(L10n.s(detail)).todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 4)
            if !value.isEmpty { Text(L10n.s(value)).todayFont(13).foregroundStyle(t.sub).multilineTextAlignment(.trailing) }
            if action != nil { Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(t.sub).accessibilityHidden(true) }
        }.frame(minHeight: 44).contentShape(Rectangle()).foregroundStyle(t.ink)
    }
}

struct CraftHeader: View {
    let title: String
    var root = false
    var trailingIcon: String?
    var trailingAction: (() -> Void)?
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(spacing: 12) {
            if !root {
                Button { if router.sheet != nil { dismiss() } else { router.back() } } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }.buttonStyle(.plain).accessibilityLabel("Indietro")
            }
            Text(L10n.s(title)).todayFont(20, .semibold).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let trailingIcon {
                Button { trailingAction?() } label: { Image(systemName: trailingIcon).frame(width: 44, height: 44) }
                    .buttonStyle(.plain).accessibilityLabel(L10n.s(trailingIcon == "plus" ? L10n.s("Aggiungi") : L10n.s("Modifica")))
            }
        }.padding(.horizontal, root ? 20 : 6).padding(.vertical, 4)
            .foregroundStyle(t.ink).background(t.background)
    }
}

extension View {
    /// Azione fissa in basso solo se la pagina ne ha una: sul Mac un `safeAreaInset` vuoto su uno
    /// scorrimento blocca i clic su tutto il contenuto.
    @ViewBuilder func craftDock(_ shown: Bool, @ViewBuilder _ dock: () -> some View) -> some View {
        if shown { safeAreaInset(edge: .bottom, spacing: 0, content: dock) } else { self }
    }
}

struct CraftPage<Content: View>: View {
    let title: String
    var root = false
    var trailingIcon: String?
    var trailingAction: (() -> Void)?
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 0) {
            CraftHeader(title: title, root: root, trailingIcon: trailingIcon, trailingAction: trailingAction)
            ScrollView { VStack(alignment: .leading, spacing: 14) { content }.padding(14).frame(maxWidth: 620).frame(maxWidth: .infinity) }
        }.background(t.background).foregroundStyle(t.ink).monospacedDigit()
    }
}

struct CraftMark: Shape {
    func path(in r: CGRect) -> Path {
        let pts: [CGPoint] = [.init(x:36,y:250),.init(x:80,y:250),.init(x:143,y:138),.init(x:270,y:459),.init(x:465,y:36),.init(x:663,y:459),.init(x:810,y:77),.init(x:895,y:250),.init(x:958,y:250)]
        var p = Path(); p.addLines(pts)
        return p.applying(CGAffineTransform(scaleX: r.width/994, y: r.height/495))
    }
}

/// Logo: la W a battito con la sfumatura ciano → magenta (Logo/vettoriale del design system v6).
/// Per tornare alla 24A in monocromia basta passare `CraftLogoMark(gradient: false)`.
struct CraftLogoMark: View {
    var lineWidth: CGFloat = 2.8
    var gradient = true
    var color: Color = .white
    static let stops: [Gradient.Stop] = [
        .init(color: Color(hex: 0x00C4F0), location: 0), .init(color: Color(hex: 0x00C6EE), location: 0.272),
        .init(color: Color(hex: 0x24E0C0), location: 0.468), .init(color: Color(hex: 0xF02AD4), location: 0.667),
        .init(color: Color(hex: 0xF62AD8), location: 1),
    ]
    var body: some View {
        let style = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
        Group {
            if gradient { CraftMark().stroke(LinearGradient(stops: Self.stops, startPoint: .leading, endPoint: .trailing), style: style) }
            else { CraftMark().stroke(color, style: style) }
        }.accessibilityHidden(true)
    }
}
