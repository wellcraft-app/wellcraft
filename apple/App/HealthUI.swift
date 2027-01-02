import SwiftUI

// Componenti dell'area Salute, ricavati da «Salute v6» (CSS .appbar, .card, .row, .cta, .tg, .pick, .sheet…).
// Tutto con prefisso Health: lo stesso modulo Swift è condiviso con le altre aree.

// MARK: - Colori

struct HealthPalette {
    let dark: Bool
    var bg: Color { c(0xDADEE5, 0x0A0B0E) }
    var surface: Color { c(0xFFFFFF, 0x23272F) }
    var ink: Color { c(0x12151A, 0xF2F4F7) }
    var sub: Color { c(0x444C58, 0xBDC5D0) }
    var rule: Color { c(0xD8DCE2, 0x424852) }
    var edge: Color { c(0x6F7886, 0x8792A2) }
    var action: Color { c(0x171B22, 0xEEF0F3) }
    var onAction: Color { c(0xFFFFFF, 0x12151A) }
    var health: Color { c(0x87367B, 0xE29DD5) }
    var danger: Color { c(0xB3261E, 0xFF9C94) }
    var glass: Color { dark ? Color(.sRGB, red: 42/255, green: 47/255, blue: 56/255, opacity: 0.86) : Color.white.opacity(0.83) }
    var shine: Color { Color.white.opacity(dark ? 0.21 : 0.94) }
    var shadow: Color { dark ? Color.black.opacity(0.16) : Color(.sRGB, red: 21/255, green: 27/255, blue: 38/255, opacity: 0.06) }
    /// Il colore Salute al `pct` % sulla superficie (fondi tenui del design).
    func tint(_ pct: Double, over base: UInt32? = nil) -> Color {
        let h = dark ? 0xE29DD5 : 0x87367B
        let b = base ?? (dark ? 0x23272F : 0xFFFFFF)
        func ch(_ s: Int) -> Double {
            let x = Double((h >> s) & 255), y = Double((Int(b) >> s) & 255)
            return (x * pct + y * (1 - pct)) / 255
        }
        return Color(.sRGB, red: ch(16), green: ch(8), blue: ch(0), opacity: 1)
    }
    /// Testata: dal 24 % di Salute sul fondo, verso il fondo.
    var appbarGradient: LinearGradient {
        LinearGradient(colors: [tint(0.24, over: dark ? 0x0A0B0E : 0xDADEE5), bg], startPoint: .top, endPoint: .bottom)
    }
    private func c(_ l: UInt32, _ d: UInt32) -> Color { Color(hex: dark ? d : l) }
}

// MARK: - Testo che segue Dynamic Type

struct HealthFontModifier: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    init(_ size: CGFloat, _ weight: Font.Weight) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
        self.weight = weight
    }
    func body(content: Content) -> some View { content.font(.system(size: craftSize(size), weight: weight)) }
}

extension View {
    func healthFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View { modifier(HealthFontModifier(size, weight)) }
}

// MARK: - Formati e icone

enum HealthFmt {
    private static func formatter(_ f: String) -> DateFormatter { Fmt.italian(f) }
    private static let isoFull = { () -> DateFormatter in
        let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"; return d
    }()
    private static let isoDay = { () -> DateFormatter in
        let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.dateFormat = "yyyy-MM-dd"; return d
    }()

    static func date(_ iso: String?) -> Date? {
        guard let iso, !iso.isEmpty else { return nil }
        if iso.count >= 19, let d = isoFull.date(from: String(iso.prefix(19))) { return d }
        if iso.count >= 16, let d = isoFull.date(from: String(iso.prefix(16)) + ":00") { return d }
        return isoDay.date(from: String(iso.prefix(10)))
    }
    static func iso(_ d: Date) -> String { isoFull.string(from: d) }
    /// La stessa ora scritta in altri fusi, per riconoscere una misura già importata prima di un viaggio.
    static func iso(_ d: Date, in zones: [String]) -> [String] {
        zones.compactMap(TimeZone.init(identifier:)).map { z in
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"; f.timeZone = z
            return f.string(from: d)
        }
    }
    static func day(_ d: Date) -> String { isoDay.string(from: d) }
    /// «12 novembre 2026»
    static func long(_ iso: String?) -> String { date(iso).map { formatter("d MMMM yyyy").string(from: $0) } ?? "—" }
    /// «12 novembre»
    static func dayMonth(_ iso: String?) -> String { date(iso).map { formatter("d MMMM").string(from: $0) } ?? "—" }
    /// «Giugno 2029»
    static func monthYear(_ iso: String?) -> String { date(iso).map { formatter("LLLL yyyy").string(from: $0).capitalizedFirst } ?? "—" }
    /// «2 dic 2026»
    static func short(_ iso: String?) -> String { date(iso).map { formatter("d MMM yyyy").string(from: $0) } ?? "—" }
    /// «6 nov»
    static func shortDM(_ iso: String?) -> String { date(iso).map { formatter("d MMM").string(from: $0) } ?? "—" }
    /// «12/11/2026»
    static func slashDate(_ iso: String?) -> String { date(iso).map { formatter("dd/MM/yyyy").string(from: $0) } ?? "—" }
    /// «Lun 18 gen 2027»
    static func weekdayShort(_ iso: String?) -> String { date(iso).map { formatter(L10n.s("EEE d MMM yyyy")).string(from: $0).capitalizedFirst } ?? "—" }
    /// «Mercoledì 9 dicembre, 18:00»
    static func weekdayTime(_ iso: String?) -> String { date(iso).map { formatter(L10n.s("EEEE d MMMM, HH:mm")).string(from: $0).capitalizedFirst } ?? "—" }
    /// «12 novembre, 10:30»
    static func dayMonthTime(_ iso: String?) -> String { date(iso).map { formatter("d MMMM, HH:mm").string(from: $0) } ?? "—" }
    /// «4 dicembre, 17:20»
    static func eventTime(_ iso: String?) -> String { dayMonthTime(iso) }
    static func time(_ iso: String?) -> String { date(iso).map { formatter("HH:mm").string(from: $0) } ?? "—" }
    static func weekday3(_ iso: String?) -> String { date(iso).map { formatter("EEE").string(from: $0) } ?? "" }
    static func dayNumber(_ iso: String?) -> String { date(iso).map { formatter("d").string(from: $0) } ?? "" }
    static func month3(_ iso: String?) -> String { date(iso).map { formatter("MMM").string(from: $0) } ?? "" }
    static func year(_ iso: String?) -> String { String((iso ?? "").prefix(4)) }

    /// Distanza dalla data di oggi: «oggi», «domani», «tra 3 giorni», «3 giorni fa». Nil oltre 90 giorni.
    static func relative(_ iso: String?, today: String) -> String? {
        guard let d = date(iso), let t = date(today) else { return nil }
        let n = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: t), to: Calendar.current.startOfDay(for: d)).day ?? 0
        if abs(n) > 90 { return nil }
        switch n {
        case 0: return L10n.s("oggi")
        case 1: return L10n.s("domani")
        case -1: return L10n.s("ieri")
        case let k where k > 1: return String(localized: "tra \(k) giorni")
        default: return String(localized: "\(-n) giorni fa")
        }
    }
    /// «Oggi», «Domani», «12 gen», «12 mar 2027»: l'anno solo quando serve per capirsi.
    static func near(_ iso: String, today: String) -> String {
        guard let n = days(iso, today) else { return "—" }
        switch n {
        case 0: return L10n.s("Oggi"); case 1: return L10n.s("Domani"); case -1: return L10n.s("Ieri")
        default: return year(iso) == year(today) || abs(n) < 60 ? shortDM(iso) : short(iso)
        }
    }
    /// «Oggi, 08:10», «3 dicembre, 19:40», «3 dicembre 2025, 19:40». Senza ora se non c'è.
    static func stamp(_ iso: String, today: String) -> String {
        let n = days(iso, today), day = n == 0 ? L10n.s("Oggi") : n == -1 ? L10n.s("Ieri") : year(iso) == year(today) ? dayMonth(iso) : long(iso)
        return iso.count >= 16 ? "\(day), \(time(iso))" : day
    }
    private static func days(_ iso: String, _ today: String) -> Int? {
        guard let a = date(today), let b = date(iso) else { return nil }
        return Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: a), to: Calendar.current.startOfDay(for: b)).day
    }
    /// «30» → «un mese prima».
    static func lead(days: Int?) -> String? {
        guard let d = days, d > 0 else { return nil }
        switch d {
        case 1: return "il giorno prima"
        case 7: return "una settimana prima"
        case 14: return "due settimane prima"
        case 30, 31: return "un mese prima"
        default: return String(localized: "\(d) giorni prima")
        }
    }
    static func num(_ v: Double?, digits: Int = 1) -> String { Fmt.n(v, digits: digits) }
    static func fixed(_ v: Double, digits: Int = 1) -> String {
        let f = NumberFormatter(); f.locale = L10n.locale; f.numberStyle = .decimal
        f.minimumFractionDigits = digits; f.maximumFractionDigits = digits
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }
    /// L'istante «adesso» dell'app (rispetta --date e --time), in formato del nucleo.
    @MainActor static func nowISO(_ core: CoreStore) -> String { String(localized: "\(core.today)T\(core.nowTime):00") }
}

#if os(macOS) || !WC_STORE
enum HealthKinds {
    static let documentKinds = ["Referto", "Ricetta", "Certificato", "Esame", "Vaccinazione", "Altro"]
    static let appointmentKinds = ["Controllo", "Visita specialistica", "Prelievo", "Dentista", "Terapia", "Vaccino"]
    static let deadlineKinds = ["Controllo", "Rinnovo", "Vaccino", "Altro"]

    static func documentIcon(kind: String, title: String) -> String {
        let t = title.lowercased()
        if kind == "Certificato" { return "cert" }
        if kind == "Vaccinazione" { return "syringe" }
        if t.contains("analisi") || t.contains("sangue") || kind == "Esame" { return "flask" }
        if t.contains("visita") { return "steth" }
        return "doc"
    }
    static func appointmentIcon(kind: String?, title: String) -> String {
        let k = (kind ?? "").lowercased(), t = title.lowercased()
        if k.contains("prelievo") || t.contains("prelievo") || t.contains("analisi") { return "flask" }
        if k.contains("dentist") || t.contains("dentist") { return "tooth" }
        if k.contains("vaccin") || t.contains("vaccin") { return "syringe" }
        return "steth"
    }
    static func deadlineIcon(kind: String, title: String) -> String {
        let t = title.lowercased()
        if t.contains("dentist") { return "tooth" }
        if t.contains("certificat") || kind == "Rinnovo" { return "cert" }
        if kind == "Vaccino" || t.contains("richiamo") || t.contains("vaccin") { return "syringe" }
        return "steth"
    }

    struct Measure: Identifiable, Hashable {
        let id: String, label: String, unit: String, digits: Int
        /// Icona della misura, dello stesso tratto delle altre.
        var icon: String {
            switch id {
            case "pressure": "cuff"
            case "sleep": "moon"
            case "heart_rate": "pulse"
            case "glucose": "drop"
            case "temperature": "thermo"
            case "spo2": "lungs"
            default: "scale"
            }
        }
    }
    static let measures: [Measure] = [
        .init(id: "weight", label: "Peso", unit: "kg", digits: 1),
        .init(id: "pressure", label: "Pressione", unit: "mmHg", digits: 0),
        .init(id: "sleep", label: "Sonno", unit: "h", digits: 1),
        .init(id: "heart_rate", label: "Frequenza cardiaca", unit: "bpm", digits: 0),
        .init(id: "glucose", label: "Glicemia", unit: "mg/dL", digits: 0),
        .init(id: "temperature", label: "Temperatura", unit: "°C", digits: 1),
        .init(id: "spo2", label: "Saturazione", unit: "%", digits: 0),
    ]
    /// Quelle che Salute mostra e fa scrivere. Il peso non c'è: sta in Allenamento e Nutrizione (`measures` lo tiene per i dati già scritti).
    static let listed = measures.filter { $0.id != "weight" }
    static func measure(_ id: String) -> Measure { measures.first { $0.id == id } ?? measures[0] }

    static let scopes: [(id: String, label: String, icon: String)] = [
        ("measures", "Peso e misure", "scale"), ("diary", "Diario alimentare", "food"),
        ("training", "Allenamenti", "train"), ("documents", "Documenti scelti", "doc"),
    ]
}
#endif

// MARK: - Pagina con testata Salute

struct HealthDock {
    let title: String
    var icon: String?
    var enabled = true
    let action: () -> Void
}

/// Pagina Salute: testata sfumata (.appbar), contenuto che scorre, azione principale fissa in basso (.dock).
struct HealthPage<Content: View>: View {
    let title: String
    var subtitle: String?
    var root = false
    var trailingIcon: String?
    var trailingLabel = "Aggiungi"
    var trailingAction: (() -> Void)?
    var trailingMenu: AnyView?
    var dock: HealthDock?
    var showsBack = true
    /// Colore e testata della sezione: Psiche usa la stessa pagina.
    var area: CraftArea = .health
    @ViewBuilder let content: Content
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        VStack(spacing: 0) {
            appbar(p)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) { content }
                    .padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 24)
                    .frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
        }
        .craftPageBackground(p.bg, root: root).foregroundStyle(p.ink).monospacedDigit()
        .craftDock(dock != nil) {
            if let dock { HealthDockBar(dock: dock) }
        }
    }

    private func appbar(_ p: HealthPalette) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if root {
                    HStack(spacing: 8) {
                        Text(L10n.s(title)).healthFont(28, .semibold).tracking(-1).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                    }.padding(.leading, 4)
                    Spacer(minLength: 0)
                } else {
                    Group {
                        if showsBack { HealthRoundButton(icon: "back", label: "Indietro") { router.back() } }
                        else { Color.clear.frame(width: 44, height: 44) }
                    }
                    Text(L10n.s(title)).healthFont(17, .semibold).tracking(-0.3).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
                    Group {
                        if trailingIcon != nil || trailingMenu != nil { trailing(p) } else { Color.clear.frame(width: 44, height: 44) }
                    }
                }
            }.frame(minHeight: 48)
            if let subtitle {
                Text(L10n.s(subtitle)).healthFont(13).foregroundStyle(p.sub).frame(maxWidth: .infinity).multilineTextAlignment(.center).padding(.horizontal, 4)
            }
        }.padding(.horizontal, 14).padding(.top, 4).padding(.bottom, root ? 4 : 6)
            .craftSectionHeader(area, root: root, command: trailingIcon ?? (trailingMenu == nil ? nil : "plus")) { trailing(p) }
            .background { if !root { p.appbarGradient.ignoresSafeArea(edges: .top) } }
    }

    @ViewBuilder private func trailing(_ p: HealthPalette) -> some View {
        if let trailingMenu { trailingMenu }
        else if let trailingIcon { HealthRoundButton(icon: trailingIcon, label: trailingLabel) { trailingAction?() } }
    }
}

/// Pulsante tondo 44 pt della testata (.hbtn).
struct HealthRoundButton: View {
    let icon: String
    let label: String
    var plain = false
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View { Button(action: action) { HealthRoundGlyph(icon: icon, plain: plain) }.buttonStyle(CraftPressStyle()).accessibilityLabel(L10n.s(label)) }
}

struct HealthRoundGlyph: View {
    let icon: String
    var plain = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        CraftIcon(name: icon, size: 21).frame(width: 44, height: 44)
            .background(plain ? p.surface : p.glass, in: Circle())
            .overlay(Circle().stroke(plain ? Color.clear : p.shine, lineWidth: 1))
            .shadow(color: plain ? .clear : p.shadow, radius: 5, y: 2)
            .foregroundStyle(p.ink).contentShape(Circle())
    }
}

struct HealthDockBar: View {
    let dock: HealthDock
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        HealthCTA(title: dock.title, icon: dock.icon, enabled: dock.enabled, top: 0, action: dock.action)
            .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 10)
            .background(LinearGradient(colors: [p.bg.opacity(0), p.bg], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3)))
    }
}

// MARK: - Superfici

struct HealthCard<Content: View>: View {
    var padding: EdgeInsets = EdgeInsets()
    var tint = false
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22).fill(tint ? p.tint(0.08) : p.surface).shadow(color: p.shadow, radius: 5, y: 3))
    }
}

/// Testata di scheda (.card-head): titolo a sinistra, conteggio a destra.
struct HealthCardHead: View {
    let title: String
    var count = ""
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(L10n.s(title)).healthFont(17, .semibold).tracking(-0.5).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if !count.isEmpty { Text(L10n.s(count)).healthFont(13).foregroundStyle(p.sub) }
        }.padding(.horizontal, 17).padding(.top, 14).padding(.bottom, 4)
    }
}

/// Elenco di righe con filetti (.rows); ogni riga è già una vista completa.
struct HealthRows<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        _VariadicView.Tree(HealthDividedLayout(rule: p.rule)) { content }.padding(.horizontal, 15)
    }
}

private struct HealthDividedLayout: _VariadicView_UnaryViewRoot {
    let rule: Color
    @ViewBuilder func body(children: _VariadicView.Children) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(children.enumerated()), id: \.offset) { i, child in
                if i > 0 { Rectangle().fill(rule).frame(height: 1) }
                child
            }
        }
    }
}

enum HealthTrailing {
    case none, chevron
    case value(String)
    case view(AnyView)
}

/// Quadratino con icona (.glyph) nel colore Salute.
struct HealthGlyph: View {
    let icon: String
    var size: CGFloat = 32
    var iconSize: CGFloat = 18
    var radius: CGFloat = 10
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        CraftIcon(name: icon, size: iconSize).foregroundStyle(p.health)
            .frame(width: size, height: size).background(p.tint(0.10), in: RoundedRectangle(cornerRadius: radius))
    }
}

/// Riga (.row): glifo opzionale, titolo, dettaglio, a destra freccia, valore o controllo.
struct HealthRow: View {
    var icon: String?
    let title: String
    var sub: String?
    var trailing: HealthTrailing = .none
    var emphasis = false
    var action: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        let label = HStack(spacing: 11) {
            if let icon { HealthGlyph(icon: icon) }
            VStack(alignment: .leading, spacing: 0) {
                Text(L10n.s(title)).healthFont(15, .semibold).foregroundStyle(p.ink).fixedSize(horizontal: false, vertical: true)
                if let sub, !sub.isEmpty { Text(L10n.s(sub)).healthFont(13).foregroundStyle(p.sub).fixedSize(horizontal: false, vertical: true) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            switch trailing {
            case .none: EmptyView()
            case .chevron: CraftIcon(name: "right", size: 16).foregroundStyle(p.sub)
            case .value(let v): Text(L10n.s(v)).healthFont(13).foregroundStyle(p.sub).lineLimit(1).fixedSize()
            case .view(let v): v
            }
        }.padding(.vertical, 7).frame(minHeight: 56).contentShape(Rectangle())
        if let action {
            Button(action: action) { label }.buttonStyle(CraftPressStyle(scale: 1))
        } else { label }
    }
}

// MARK: - Controlli

/// Interruttore (.tg) 50 × 30 nei colori del design.
struct HealthSwitch: View {
    @Binding var isOn: Bool
    let label: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        Button { isOn.toggle() } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? p.action : p.edge).frame(width: 50, height: 30)
                Circle().fill(isOn ? p.onAction : Color.white).frame(width: 26, height: 26).padding(2)
            }.frame(width: 50, height: 44).contentShape(Rectangle())
                // Area di tocco 44 pt, ma nella riga conta 30: righe da 56 come nel design.
                .padding(.vertical, -7)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isOn)
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(L10n.s(label))
            .accessibilityValue(L10n.s(isOn ? "attivo" : "spento")).accessibilityAddTraits(.isToggle)
    }
}

/// Cerchio di selezione (.pick) 24 pt.
struct HealthPick: View {
    let on: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        ZStack {
            Circle().fill(on ? p.action : Color.clear)
            Circle().stroke(on ? p.action : p.edge, lineWidth: 1.5)
            if on { CraftIcon(name: "check", size: 15).foregroundStyle(p.onAction) }
        }.frame(width: 24, height: 24).accessibilityHidden(true)
    }
}

/// Un'azione non riuscita: il messaggio e che cosa rifare.
struct HealthFailed {
    let message: String
    let retry: () -> Void
}

extension CoreStore {
    /// Scrittura con l'errore da mostrare sul posto: `nil` se è riuscita, altrimenti il messaggio.
    func healthTry(_ cmd: String, _ args: [String: Any]) -> String? {
        do { try run(cmd, args); return nil } catch let e as CoreFailure { return e.message } catch { return error.localizedDescription }
    }
}

/// Errore in linea con «Riprova».
struct HealthRetry: View {
    let failed: HealthFailed
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.s(failed.message)).healthFont(13).foregroundStyle(p.danger).fixedSize(horizontal: false, vertical: true)
            Button { failed.retry() } label: {
                Text("Riprova").healthFont(15, .semibold).foregroundStyle(p.ink).frame(minWidth: 44, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle(scale: 1))
        }.padding(.horizontal, 6)
    }
}

enum HealthCTAKind { case primary, alt, danger }

/// Pulsante largo (.cta / .alt / .danger).
struct HealthCTA: View {
    let title: String
    var icon: String?
    var kind: HealthCTAKind = .primary
    var enabled = true
    var top: CGFloat = 12
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { CraftIcon(name: icon, size: 21) }
                Text(L10n.s(title)).healthFont(17, .semibold)
            }.frame(maxWidth: .infinity, minHeight: 50).padding(.horizontal, 8)
                .foregroundStyle(foreground(p)).background(background(p), in: RoundedRectangle(cornerRadius: 17))
                .overlay { overlay(p) }.contentShape(RoundedRectangle(cornerRadius: 17))
        }.buttonStyle(CraftPressStyle(scale: 1)).padding(.top, top).disabled(!enabled)
            .accessibilityHint(L10n.s(enabled ? "" : L10n.s("Non ancora disponibile")))
    }
    private func foreground(_ p: HealthPalette) -> Color {
        guard enabled else { return p.sub }
        switch kind { case .primary: return p.onAction; case .alt: return p.ink; case .danger: return p.danger }
    }
    private func background(_ p: HealthPalette) -> Color {
        guard enabled else { return p.rule }
        switch kind { case .primary: return p.action; case .alt: return p.surface; case .danger: return .clear }
    }
    @ViewBuilder private func overlay(_ p: HealthPalette) -> some View {
        if !enabled || kind == .alt { RoundedRectangle(cornerRadius: 17).stroke(p.edge, lineWidth: 1) }
    }
}

/// Nota a piè (.foot): centrata, 13 pt, con icona opzionale.
struct HealthFoot: View {
    let text: String
    var icon: String?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        HStack(spacing: 6) {
            if let icon { CraftIcon(name: icon, size: 16) }
            Text(L10n.s(text)).multilineTextAlignment(.center)
        }.healthFont(13).foregroundStyle(p.sub).frame(maxWidth: .infinity).padding(.horizontal, 8).padding(.top, 4)
    }
}

/// Nota in scheda (.note).
struct HealthNote<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        HealthCard { content.healthFont(14).foregroundStyle(p.sub).padding(.horizontal, 16).padding(.vertical, 13).fixedSize(horizontal: false, vertical: true) }
    }
}

struct HealthLabel: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Text(L10n.s(text)).healthFont(13).foregroundStyle(HealthPalette(dark: scheme == .dark).sub).padding(.horizontal, 6).padding(.top, 6)
    }
}

/// Casella (.chip) con quattro stati: normale e attiva.
struct HealthChip: View {
    let title: String
    let on: Bool
    /// Larga quanto il testo, per le righe che scorrono; altrimenti riempie lo spazio.
    var hugs = false
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        Button(action: action) {
            Text(L10n.s(title)).healthFont(13, on ? .semibold : .regular).foregroundStyle(on ? p.health : p.ink).lineLimit(1).minimumScaleFactor(hugs ? 1 : 0.8)
                .frame(maxWidth: hugs ? nil : .infinity, minHeight: 44).padding(.horizontal, hugs ? 16 : 6).fixedSize(horizontal: hugs, vertical: false)
                .background(on ? p.tint(0.09) : p.surface, in: RoundedRectangle(cornerRadius: 15))
                .overlay(RoundedRectangle(cornerRadius: 15).stroke(on ? p.health : Color.clear, lineWidth: 1))
                .shadow(color: p.shadow, radius: 5, y: 3)
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Campo di ricerca (.search): vetro, lente, testo.
struct HealthSearchBar: View {
    @Binding var text: String
    var placeholder = "Cerca nei documenti"
    var focused: FocusState<Bool>.Binding?
    var action: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        HStack(spacing: 9) {
            CraftIcon(name: "search", size: 21).foregroundStyle(p.sub)
            if let action {
                Button(action: action) {
                    Text(L10n.s(placeholder)).healthFont(15).foregroundStyle(p.sub).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(CraftPressStyle(scale: 1))
            } else {
                searchField(p)
                if !text.isEmpty {
                    Button { text = "" } label: { CraftIcon(name: "x", size: 21).frame(width: 44, height: 44) }
                        .buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel("Svuota la ricerca").foregroundStyle(p.ink)
                }
            }
        }.padding(.horizontal, 15).frame(minHeight: 48)
            .background(p.glass, in: RoundedRectangle(cornerRadius: 17))
            .overlay(RoundedRectangle(cornerRadius: 17).stroke(p.shine, lineWidth: 1))
            .shadow(color: p.dark ? Color.black.opacity(0.28) : Color(.sRGB, red: 18/255, green: 21/255, blue: 26/255, opacity: 0.15), radius: 8, y: 5)
            .padding(.top, 4)
    }
    @ViewBuilder private func searchField(_ p: HealthPalette) -> some View {
        let f = TextField(L10n.s(placeholder), text: $text).healthFont(15).foregroundStyle(p.ink).textFieldStyle(.plain)
        if let focused { f.focused(focused) } else { f }
    }
}

/// Foglio di carta di prova (.paper) su fondo tenue (.preview). Con `image` mostra la prima pagina vera.
struct HealthPaper: View {
    let title: String
    let line1: String
    var line2 = ""
    var image: Image?
    var body: some View {
        let paperInk = Color(hex: 0x444C58), bar = Color(hex: 0xD8DCE2)
        HealthCard(tint: true) {
            Group {
                if let image {
                    image.resizable().scaledToFit().frame(maxWidth: 220, maxHeight: 260).background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 6)).shadow(color: .black.opacity(0.2), radius: 8, y: 4)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        Capsule().fill(bar).frame(width: 109, height: 6).padding(.bottom, 9)
                        Capsule().fill(bar).frame(height: 6).padding(.bottom, 9)
                        Capsule().fill(bar).frame(width: 109, height: 6)
                        VStack(spacing: 0) {
                            Text(L10n.s(title)).todayFont(20, .semibold).padding(.top, 18).padding(.bottom, 4)
                            Text(L10n.s(line1)).todayFont(13)
                            if !line2.isEmpty { Text(L10n.s(line2)).todayFont(13) }
                        }.frame(maxWidth: .infinity).multilineTextAlignment(.center)
                        Spacer(minLength: 18)
                        Capsule().fill(bar).frame(width: 109, height: 6).padding(.bottom, 9)
                        Capsule().fill(bar).frame(height: 6).padding(.bottom, 9)
                        Capsule().fill(bar).frame(width: 109, height: 6)
                    }.foregroundStyle(paperInk)
                        .padding(.horizontal, 18).padding(.vertical, 20).frame(width: 180, height: 216).background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 6)).shadow(color: .black.opacity(0.2), radius: 8, y: 4)
                }
            }.frame(maxWidth: .infinity).padding(.vertical, 14)
        }
    }
}

/// Riga di modulo (.field): etichetta a sinistra, valore a destra.
struct HealthField<Value: View>: View {
    let label: String
    @ViewBuilder let value: Value
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        let name = Text(L10n.s(label)).healthFont(15).foregroundStyle(p.sub).fixedSize(horizontal: false, vertical: true)
        Group {
            // Con i testi molto grandi il valore va sotto: accanto resterebbero poche lettere per riga.
            if type.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) { name; value.healthFont(15, .medium).frame(minHeight: 44) }.padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 12) { name; Spacer(minLength: 8); value.healthFont(15, .medium).multilineTextAlignment(.trailing).frame(minHeight: 44) }
            }
        }.frame(minHeight: 50)
    }
}

/// Campo di testo a destra del modulo.
struct HealthTextValue: View {
    let placeholder: String
    @Binding var text: String
    var keyboardNumber = false
    var body: some View {
        let f = TextField("", text: $text, prompt: Text(L10n.s(placeholder)).foregroundStyle(.secondary)).textFieldStyle(.plain).multilineTextAlignment(.trailing)
        #if os(iOS)
        f.keyboardType(keyboardNumber ? .decimalPad : .default)
        #else
        f
        #endif
    }
}

// MARK: - Foglio

/// Corpo di un foglio (.sheet): maniglia, titolo, pulsante di chiusura tondo.
struct HealthSheetBody<Content: View>: View {
    let title: String
    var onClose: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.askLeave) private var ask
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        VStack(spacing: 0) {
            Capsule().fill(p.edge).frame(width: 38, height: 5).padding(.top, 8).padding(.bottom, 4).accessibilityHidden(true)
            HStack(spacing: 10) {
                Text(L10n.s(title)).healthFont(19, .semibold).tracking(-0.4).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { if let ask { ask(onClose) } else { onClose() } } label: {
                    CraftIcon(name: "x", size: 21).frame(width: 44, height: 44).background(p.surface, in: Circle()).foregroundStyle(p.ink)
                }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel("Chiudi")
            }.frame(minHeight: 48).padding(.leading, 4).padding(.horizontal, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) { content }.padding(.horizontal, 14).padding(.bottom, 26)
                    .frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
        }.background(p.bg).foregroundStyle(p.ink).monospacedDigit()
    }
}

/// Un foglio d'area: se la rotta è presentata come foglio mostra solo il corpo; se è spinta come pagina
/// (confronti con `--screen`) disegna la pagina di sotto, il velo e il foglio ancorato in basso.
struct HealthSheetHost<Parent: View, Body: View>: View {
    let routeID: String
    let parent: Parent
    let sheet: Body
    @EnvironmentObject private var router: CraftRouter
    init(_ id: String, @ViewBuilder parent: () -> Parent, @ViewBuilder sheet: () -> Body) {
        routeID = id; self.parent = parent(); self.sheet = sheet()
    }
    var body: some View {
        if router.sheet?.screen == routeID { sheet }
        else {
            ZStack(alignment: .bottom) {
                parent.allowsHitTesting(false)
                Color(.sRGB, red: 10/255, green: 11/255, blue: 14/255, opacity: 0.46).ignoresSafeArea()
                sheet.fixedSize(horizontal: false, vertical: true).clipShape(UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28))
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
    }
}

// MARK: - Chiusura

/// Chiude il foglio (se la rotta è un foglio) oppure torna indietro (se è spinta come pagina).
@MainActor func healthClose(_ router: CraftRouter) {
    if router.sheet != nil { router.sheet = nil } else { router.back() }
}

// MARK: - Stati

/// Scheda di stato vuoto o di errore (.empty).
struct HealthEmptyCard<Actions: View>: View {
    let title: String
    let text: String
    var icon: String?
    @ViewBuilder let actions: Actions
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        HealthCard {
            VStack(spacing: 0) {
                if let icon { HealthGlyph(icon: icon, size: 64, iconSize: 32, radius: 20).padding(.bottom, 14) }
                Text(L10n.s(title)).healthFont(20, .semibold).tracking(-0.4).multilineTextAlignment(.center)
                Text(L10n.s(text)).healthFont(15).foregroundStyle(p.sub).multilineTextAlignment(.center).padding(.top, 6)
                actions
            }.frame(maxWidth: .infinity).padding(.horizontal, 22).padding(.top, 24).padding(.bottom, 18)
        }
    }
}

extension HealthEmptyCard where Actions == EmptyView {
    init(title: String, text: String, icon: String? = nil) { self.init(title: title, text: text, icon: icon) { EmptyView() } }
}

#if os(macOS) || !WC_STORE
extension CoreStore {
    /// La visita, o niente se è appena stata eliminata: la riga può rileggerla un attimo prima di sparire, e non è un errore da mostrare.
    func appointment(_ id: Int) -> J { (try? read("health.appointments.get", ["id": id])) ?? J(nil) }
}

/// Le prime `n` voci di un'agenda in ordine di data, su iPhone e Mac: quelle passate stanno in cima e prendono al massimo metà dei posti.
func healthAgendaBrief<T>(_ open: [T], _ n: Int, late: (T) -> Bool) -> [T] {
    let old = open.filter(late), next = open.filter { !late($0) }
    let ahead = min(next.count, max(n - old.count, n - n / 2))
    return Array(old.suffix(n - ahead) + next.prefix(ahead))
}
#endif
