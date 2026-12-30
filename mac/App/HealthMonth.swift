#if os(macOS) || !WC_STORE
import SwiftUI

// Il mese di «In agenda» in Salute: accanto all'elenco nel riquadro largo e nell'agenda aperta.
// Mostra solo ciò che è registrato: una scadenza che si ripete compare alla sua data, non a quelle future. Nessun giudizio.

/// I conti sui giorni, separati dal disegno così si provano da soli.
enum HealthMonthDays {
    /// «2026-12» spostato di `n` mesi.
    static func step(_ month: String, _ n: Int) -> String {
        let p = month.split(separator: "-").compactMap { Int($0) }
        guard p.count == 2 else { return month }
        let k = p[0] * 12 + p[1] - 1 + n
        return String(format: "%04d-%02d", k / 12, k % 12 + 1)
    }
    /// Le settimane del mese, dal primo giorno scelto sul Mac. Le caselle fuori dal mese sono vuote.
    static func weeks(_ month: String, first: Int = Calendar.current.firstWeekday) -> [[String?]] {
        guard let d = CoreStore.dayFormatter.date(from: "\(month)-01"), let n = Calendar.current.range(of: .day, in: .month, for: d)?.count else { return [] }
        let lead = (Calendar.current.component(.weekday, from: d) - first + 7) % 7
        let all: [String?] = Array(repeating: nil, count: lead) + (1...n).map { String(format: "%@-%02d", month, $0) }
        return stride(from: 0, to: all.count, by: 7).map { i in let w = Array(all[i..<min(i + 7, all.count)]); return w + Array(repeating: nil, count: 7 - w.count) }
    }
    /// Le iniziali dei giorni nello stesso ordine.
    static func initials(first: Int = Calendar.current.firstWeekday) -> [String] { let l = L10n.weekdayInitials; return (0..<7).map { l[($0 + first + 5) % 7] } }
    /// Le voci con un giorno preciso. Quelle con il solo mese o senza data non finiscono mai su un giorno.
    static func on(_ day: String, _ items: [HealthAgendaItem]) -> [HealthAgendaItem] {
        items.filter { !$0.month && !$0.when.isEmpty && $0.when.prefix(10) == day }.sorted { ($0.when, $0.id) < ($1.when, $1.id) }
    }
}

/// Visita, scadenza, voce chiusa: tre forme diverse, non solo tre colori.
struct HealthMark: View {
    enum Kind { case visit, deadline, closed }
    let kind: Kind
    var size: CGFloat = 7
    @Environment(\.colorScheme) private var scheme
    init(_ k: Kind, size: CGFloat = 7) { kind = k; self.size = size }
    init(_ x: HealthAgendaItem) { kind = x.closed ? .closed : x.visit ? .visit : .deadline }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), tint = t.accent(.health)
        Group { switch kind {
        case .visit: Circle().fill(tint)
        case .deadline: RoundedRectangle(cornerRadius: 1).strokeBorder(tint, lineWidth: 1.8).rotationEffect(.degrees(45))
        case .closed: Capsule().fill(t.sub).frame(height: 2)
        } }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct HealthMonth: View {
    let items: [HealthAgendaItem]
    @Binding var month: String
    @Binding var day: String?
    /// Altezza di una settimana.
    var row: CGFloat = 40
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focused: Bool

    static func height(_ row: CGFloat) -> CGFloat { 34 + 22 + row * 6 }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), weeks = HealthMonthDays.weeks(month)
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Text(verbatim: HealthFmt.monthYear("\(month)-01")).deskType(.body, .semibold).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 6)
                if month != String(core.today.prefix(7)) { Button("Oggi") { go(String(core.today.prefix(7))) }.buttonStyle(.deskLink).padding(.trailing, 6).accessibilityLabel("Torna al mese di oggi") }
                arrow("chevron.left", "Mese prima", -1)
                arrow("chevron.right", "Mese dopo", 1)
            }.frame(height: max(34, DeskTouch.least))
            HStack(spacing: 0) { ForEach(Array(HealthMonthDays.initials().enumerated()), id: \.offset) { _, n in Text(verbatim: n).deskType(.note).foregroundStyle(t.sub).frame(maxWidth: .infinity) } }
                .frame(height: 22).accessibilityHidden(true)
            VStack(spacing: 0) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, w in
                    HStack(spacing: 0) { ForEach(Array(w.enumerated()), id: \.offset) { _, d in if let d { cell(d, t) } else { Color.clear.frame(maxWidth: .infinity).frame(height: row) } } }
                }
                // Sei righe sempre: cambiando mese ciò che sta sotto non salta.
                if weeks.count < 6 { Color.clear.frame(height: row * CGFloat(6 - weeks.count)) }
            }
            // Un solo arresto del tabulatore: fra i giorni ci si muove con le frecce.
            .focusable().focused($focused).focusEffectDisabled()
            #if os(macOS)
            .onMoveCommand { d in move(d == .left ? -1 : d == .right ? 1 : d == .up ? -7 : 7) }
            #endif
        }.dynamicTypeSize(...DynamicTypeSize.xxLarge)   // sette colonne: più grandi i giorni si tagliano
    }

    private func arrow(_ icon: String, _ name: LocalizedStringKey, _ n: Int) -> some View {
        Button { go(HealthMonthDays.step(month, n)) } label: { Image(systemName: icon).frame(width: max(28, DeskTouch.least), height: max(28, DeskTouch.least)).contentShape(Rectangle()) }
            .buttonStyle(.deskIcon).help(Text(name)).accessibilityLabel(Text(name))
    }
    /// Un giorno scelto appartiene al suo mese: cambiando mese la scelta si toglie e l'elenco torna intero.
    private func go(_ m: String) { withAnimation(CraftMotion.animation(.content)) { month = m; if day?.prefix(7) != m.prefix(7) { day = nil } } }
    private func move(_ n: Int) {
        let to = day.map { MacFmt.shift($0, days: n) } ?? (core.today.prefix(7) == month ? String(core.today.prefix(10)) : "\(month)-01")
        withAnimation(CraftMotion.animation(.content)) { month = String(to.prefix(7)); day = to }
    }

    private func cell(_ d: String, _ t: CraftTheme) -> some View {
        let mine = HealthMonthDays.on(d, items), now = d == core.today.prefix(10), on = d == day, past = d < core.today.prefix(10)
        let shape = RoundedRectangle(cornerRadius: 10)
        return Button { withAnimation(CraftMotion.animation(.content)) { day = on ? nil : d } } label: {
            VStack(spacing: 3) {
                Text(verbatim: "\(Int(d.suffix(2)) ?? 0)").deskType(.note, now || !mine.isEmpty ? .semibold : .regular).monospacedDigit().foregroundStyle(past && mine.isEmpty ? t.sub : t.ink)
                HStack(spacing: 3) { ForEach(mine.prefix(3)) { HealthMark($0) } }.frame(height: 8)
            }
            .frame(maxWidth: .infinity).frame(height: row - 4)
            .background(on ? t.accent(.health).opacity(t.dark ? 0.3 : 0.16) : .clear, in: shape)
            .overlay { if now { shape.strokeBorder(t.ink, lineWidth: 1.5) } else if on, focused { shape.strokeBorder(t.accent(.health), lineWidth: 1.5) } }
            .padding(2).contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false).help(mine.map(\.title).joined(separator: "\n"))
        .accessibilityLabel(Text(verbatim: spoken(d, now, mine))).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func spoken(_ d: String, _ now: Bool, _ mine: [HealthAgendaItem]) -> String {
        let what = mine.map { "\(L10n.s($0.visit ? "Visita" : "Scadenza")): \($0.title)" + ($0.closed ? ", \(L10n.s($0.visit && $0.j["status"].str == "cancelled" ? "Annullata" : "Fatta"))" : "") }
        return ([MacFmt.longDate(d)] + (now ? [L10n.s("Oggi")] : []) + (what.isEmpty ? [L10n.s("niente in agenda")] : what)).joined(separator: ", ")
    }
}

/// Che cosa vogliono dire i segni.
struct HealthMonthLegend: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        DeskLinks(spacing: 14) { item(.visit, "Visita"); item(.deadline, "Scadenza"); item(.closed, "Fatta o annullata") }
            .foregroundStyle(CraftTheme(dark: scheme == .dark).sub).accessibilityHidden(true)
    }
    private func item(_ k: HealthMark.Kind, _ name: LocalizedStringKey) -> some View { HStack(spacing: 6) { HealthMark(k); Text(name).deskType(.note).lineLimit(1) } }
}

/// Sopra l'elenco quando è scelto un giorno: quale giorno è e come tornare a tutto.
struct HealthDayHead: View {
    let day: String
    let back: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Text(verbatim: MacFmt.longDate(day).capitalizedFirst).deskType(.body, .semibold).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            Button("Mostra tutto", action: back).buttonStyle(.deskLink)
        }.frame(minHeight: 34)
    }
}
struct HealthDayEmpty: View {
    let add: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Niente in agenda in questo giorno.").deskType(.body).foregroundStyle(CraftTheme(dark: scheme == .dark).sub)
            Button("Aggiungi una visita", action: add).buttonStyle(.deskLink)
        }.padding(.top, 6)
    }
}
#endif
