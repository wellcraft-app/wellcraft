import SwiftUI

// «Tempo per te»: quanto tempo e quante volte ci si è fermati, dalle voci che ci sono già (`mind.time`). Conta e basta:
// nessun anello, barra, serie da mantenere, confronto o commento. Un giorno vuoto resta un giorno vuoto.

enum TimeSpan: String, CaseIterable, Identifiable {
    case week, month, half
    static let key = "mind.time.span"
    var id: String { rawValue }
    var title: String { switch self { case .week: return "Settimana"; case .month: return "Mese"; case .half: return "Sei mesi" } }
    /// Settimana e mese del calendario; i sei mesi sono ventisei settimane intere, fino a questa.
    func days(_ today: String) -> [String] {
        let cal = Calendar(identifier: .iso8601), f = CoreStore.dayFormatter
        guard let now = f.date(from: today), let week = cal.dateInterval(of: .weekOfYear, for: now), let month = cal.dateInterval(of: .month, for: now) else { return [today] }
        let (first, n): (Date, Int) = self == .month ? (month.start, cal.range(of: .day, in: .month, for: now)?.count ?? 30)
            : (cal.date(byAdding: .day, value: self == .week ? 0 : -175, to: week.start) ?? week.start, self == .week ? 7 : 182)
        return (0..<n).compactMap { cal.date(byAdding: .day, value: $0, to: first).map(f.string) }
    }
}

struct TimeForYou: View {
    var wide = false
    /// Su Mac, in una riga sola della bacheca: cifre più piccole e quadretti bassi, così ci sta anche l'obiettivo.
    var short = false
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @AppStorage(TimeSpan.key) private var stored = TimeSpan.week.rawValue
    @State private var picked: String?
    private var span: TimeSpan { TimeSpan(rawValue: stored) ?? .week }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), days = span.days(core.today)
        let r = core.get("mind.time", ["from": days.first ?? core.today, "to": days.last ?? core.today])
        let on = Dictionary(r["days"].array.map { ($0["date"].str, $0) }, uniquingKeysWith: { a, _ in a })
        let shape = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 32)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
        VStack(alignment: .leading, spacing: 12) {
            #if !os(macOS)
            // Il selettore di sistema non cresce con i caratteri: questo sì, e va a capo.
            DeskSegment(selection: $stored, options: TimeSpan.allCases.map { ($0.rawValue, $0.title) }, wraps: true).accessibilityLabel("Periodo")
            #endif
            shape {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: short ? 3 : 8) {
                        // I minuti si dicono solo se ci sono: una pausa senza durata è un momento, non zero minuti.
                        if let m = r["minutes"].int, m > 0 { figure(JournalWords.duration(m), "di meditazione e pause", t) }
                        else if let p = r["pauses"].int, p > 0 { figure("\(p)", p == 1 ? "pausa" : "pause", t) }
                        // Senza voci basta la frase accanto ai quadretti: una fila di zeri sembrerebbe un rimprovero.
                        if let w = r["written"].int, w > 0 { figure("\(w)", w == 1 ? "volta in cui hai scritto" : "volte in cui hai scritto", t) }
                        if let d = r["active_days"].int, d > 0 { figure("\(d)", d == 1 ? "giorno in cui hai scritto o meditato" : "giorni in cui hai scritto o meditato", t) }
                    }
                    if !wide, short, r["moments"].int == 0 { Text("Nessuno scritto o meditazione in questo periodo.").timeFont(.note).foregroundStyle(t.sub) }
                    if wide { Spacer(minLength: 4); TimeGoal() }
                }.frame(maxWidth: wide ? 300 : .infinity, maxHeight: wide ? .infinity : nil, alignment: .leading)
                // Un riquadro stretto e basso tiene le cifre e l'obiettivo: i quadretti compaiono appena c'è posto.
                if wide || !short {
                    VStack(alignment: .leading, spacing: 6) {
                        TimeDots(days: days, span: span, short: short, on: on, today: core.today, picked: $picked)
                        let line = picked.map({ said($0, on[$0]) }) ?? L10n.s(r["moments"].int == 0 ? "Nessuno scritto o meditazione in questo periodo." : "Pieno: hai scritto o meditato. Il check-in non conta.")
                        Text(verbatim: line).timeFont(.note).foregroundStyle(t.sub).lineLimit(short ? 1 : 3)
                    }
                }
            }
            if !wide { Spacer(minLength: 0); TimeGoal() }
        }
        .onChange(of: stored) { picked = nil }
    }
    private func figure(_ n: String, _ what: String, _ t: CraftTheme) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: n).timeFont(short ? .mid : .big).monospacedDigit().contentTransition(.numericText())
            Text(L10n.s(what)).timeFont(.body).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }
    private func said(_ day: String, _ d: J?) -> String {
        guard let d else { return "\(JournalWords.day(day)): \(L10n.s("nessuno scritto o meditazione"))" }
        let p = d["pauses"].int ?? 0, w = d["written"].int ?? 0, m = d["minutes"].int ?? 0
        let parts = [m > 0 ? JournalWords.duration(m) : p > 0 ? (p == 1 ? L10n.s("1 pausa") : String(localized: "\(p) pause")) : nil, w > 0 ? (w == 1 ? L10n.s("1 scritto") : String(localized: "\(w) scritti")) : nil]
        return "\(JournalWords.day(day)): \(parts.compactMap { $0 }.joined(separator: ", "))"
    }
}

/// I giorni del periodo, pieni o vuoti: un solo colore, nessuna intensità.
private struct TimeDots: View {
    let days: [String], span: TimeSpan, short: Bool, on: [String: J], today: String
    @Binding var picked: String?
    @Environment(\.colorScheme) private var scheme
    private static let letters = ["Lunedì", "Martedì", "Mercoledì", "Giovedì", "Venerdì", "Sabato", "Domenica"]
    /// Quanti posti vuoti prima del primo giorno, nel mese.
    private var lead: Int {
        guard span == .month, let d = days.first.flatMap(CoreStore.dayFormatter.date(from:)) else { return 0 }
        return (Calendar(identifier: .iso8601).component(.weekday, from: d) + 5) % 7
    }
    /// Il mese in una riga sola della bacheca: sei settimane devono starci, le iniziali dei giorni no.
    private var low: Bool { short && span == .month }
    private var side: CGFloat { span == .half || low ? 10 : 20 }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Group {
            if span == .half {
                HStack(spacing: 3) {
                    ForEach(0..<(days.count / 7), id: \.self) { w in VStack(spacing: 3) { ForEach(days[(w * 7)..<(w * 7 + 7)], id: \.self) { dot($0, 3, t) } } }
                }.frame(maxWidth: 26 * 17)
            } else {
                let gap: CGFloat = low ? 3 : 6
                VStack(spacing: gap) {
                    if !low { HStack(spacing: gap) { ForEach(0..<7, id: \.self) { Text(L10n.s(Self.letters[$0]).prefix(1)).timeFont(.note).foregroundStyle(t.sub).frame(maxWidth: .infinity) } }.accessibilityHidden(true) }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: 7), spacing: gap) {
                        ForEach(0..<lead, id: \.self) { _ in Color.clear.frame(height: side) }
                        ForEach(days, id: \.self) { dot($0, low ? 3 : 6, t) }
                    }
                }.frame(maxWidth: 300)
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Giorni in cui hai scritto o meditato")
        .accessibilityValue(on.isEmpty ? L10n.s("Nessuno") : on.keys.sorted().suffix(31).map(JournalWords.day).joined(separator: ", "))
    }
    private func dot(_ day: String, _ r: CGFloat, _ t: CraftTheme) -> some View {
        let full = on[day] != nil, later = day > today
        return RoundedRectangle(cornerRadius: r).fill(full ? t.accent(.mind) : t.ink.opacity(later ? 0.03 : t.dark ? 0.14 : 0.08))
            .overlay { if day == today || day == picked { RoundedRectangle(cornerRadius: r).strokeBorder(t.ink.opacity(day == picked ? 0.9 : 0.45), lineWidth: 1.5) } }
            .frame(minWidth: 6, maxWidth: .infinity).frame(height: side).contentShape(Rectangle())
            .onTapGesture { if !later { picked = picked == day ? nil : day } }
            #if os(macOS)
            .onHover { over in if later { return }; if over { picked = day } else if picked == day { picked = nil } }
            #endif
    }
}

/// Quante volte alla settimana, se la persona lo vuole. Spento finché non lo accende.
struct TimeGoal: View {
    static let key = "mind.time_goal"
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), goal = Int(core.prefs.str(Self.key, "0")) ?? 0, week = TimeSpan.week.days(core.today)
        HStack(spacing: 8) {
            if goal > 0 {
                let done = core.get("mind.time", ["from": week.first ?? core.today, "to": week.last ?? core.today])["moments"].int ?? 0
                // Il numero è quello vero anche oltre l'obiettivo: ogni scritto, meditazione o pausa è un momento.
                Text(done == 1 ? String(localized: "1 momento su \(goal) questa settimana") : String(localized: "\(done) momenti su \(goal) questa settimana"))
                    .timeFont(.body).monospacedDigit().fixedSize(horizontal: false, vertical: true).layoutPriority(1)
            }
            Menu {
                Button("Nessun obiettivo") { set(0) }
                ForEach(1...7, id: \.self) { n in Button(n == 1 ? L10n.s("1 momento a settimana") : String(localized: "\(n) momenti a settimana")) { set(n) } }
            } label: { Text(L10n.s(goal > 0 ? "Cambia" : "Scegli un obiettivo")) }
                .menuStyle(.button).buttonStyle(.plain).foregroundStyle(t.accent(.mind)).timeFont(.body).fixedSize().accessibilityLabel("Obiettivo della settimana").accessibilityValue(goal > 0 ? "\(goal)" : L10n.s("Spento"))
            Spacer(minLength: 0)
            JournalBell(practice: .time)
        }
    }
    private func set(_ n: Int) { core.perform("settings.set", ["key": Self.key, "value": "\(n)"]) }
}

private enum TimeText { case big, mid, body, note }
private extension View {
    @ViewBuilder func timeFont(_ k: TimeText) -> some View {
        switch k { case .big: deskType(.big, .semibold); case .mid: deskType(.head, .semibold); case .body: deskType(.body); case .note: deskType(.note) }
    }
}
