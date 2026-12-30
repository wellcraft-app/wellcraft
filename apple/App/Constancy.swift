import SwiftUI

// Costanza: i giorni degli ultimi tre mesi in cui c'è qualcosa di registrato, per Allenamento e Nutrizione. Pieno o vuoto e basta:
// nessuna percentuale, nessuna serie da non interrompere, nessun voto. Mai per Salute e Diario.

struct ConstancyDay: Identifiable, Equatable {
    let id: String
    let future: Bool
    /// Che cosa c'è quel giorno; vuoto: niente.
    let what: [String]
    var number: Int { Int(id.suffix(2)) ?? 0 }
    var done: Bool { !what.isEmpty }
    var name: String { CoreStore.dayFormatter.date(from: id).map { Fmt.italian("EEEE d MMMM").string(from: $0).capitalizedFirst } ?? id }
    var said: String { done ? what.joined(separator: ", ") : L10n.s("Niente di registrato") }
}
struct ConstancyMonth: Identifiable, Equatable {
    let id: String
    let days: [ConstancyDay]
    /// Quante caselle vuote prima del primo giorno, con la settimana dal lunedì.
    let lead: Int
    var title: String { CoreStore.dayFormatter.date(from: id + "-01").map { Fmt.italian("MMMM").string(from: $0).capitalizedFirst } ?? id }
}

enum Constancy {
    static let months = 3
    private static let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = CoreStore.dayFormatter.timeZone ?? .current; return c }()

    /// Tre mesi interi, dal più vecchio a quello di oggi.
    @MainActor static func read(_ core: CoreStore, _ area: CraftArea) -> [ConstancyMonth] {
        let c = calendar, f = CoreStore.dayFormatter
        guard let now = f.date(from: core.today), let this = c.date(from: c.dateComponents([.year, .month], from: now)),
              let first = c.date(byAdding: .month, value: 1 - months, to: this), let gap = c.dateComponents([.day], from: first, to: now).day else { return [] }
        let rows = core.get("today.days", ["date": core.today, "days": gap + 1, "today": core.today])["days"].array
        let kind = area == .training ? "workout" : "meal"
        var what: [String: [String]] = [:]
        for r in rows {
            for a in r["agenda"].array where a["kind"].str == kind && a["state"].str == "done" { what[r["date"].str, default: []].append(L10n.s(a["title"].str)) }
        }
        return (0..<months).compactMap { m in
            guard let start = c.date(byAdding: .month, value: m, to: first), let length = c.range(of: .day, in: .month, for: start)?.count else { return nil }
            let days = (0..<length).compactMap { c.date(byAdding: .day, value: $0, to: start) }.map { f.string(from: $0) }
            return ConstancyMonth(id: String(f.string(from: start).prefix(7)), days: days.map { ConstancyDay(id: $0, future: $0 > core.today, what: what[$0] ?? []) },
                                  lead: (c.component(.weekday, from: start) + 5) % 7)
        }
    }
}

/// Un giorno: pieno se c'è qualcosa, con il bordo se è oggi, senza fondo se deve ancora venire.
private struct ConstancyCell: View {
    let day: ConstancyDay
    let area: CraftArea
    let today: Bool, picked: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), shape = RoundedRectangle(cornerRadius: 7)
        ZStack {
            if !day.future { shape.fill(t.ink.opacity(t.dark ? 0.10 : 0.06)) }
            if day.done { shape.fill(t.accent(area)).lightsUp(after: Double(day.number) * 0.02) }
            Text(verbatim: "\(day.number)").todayFont(13, day.done || today ? .semibold : .regular).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(day.done ? (t.dark ? Color(hex: 0x12151A) : .white) : today ? t.ink : t.sub).dynamicTypeSize(...DynamicTypeSize.xLarge)
            if today || picked { shape.strokeBorder(t.ink, lineWidth: 2) }
        }
    }
}

struct ConstancyView: View {
    /// Un mese per riga, un mese solo, oppure i tre mesi affiancati.
    enum Form { case strip, month, quarter }
    let area: CraftArea
    let form: Form
    /// Quanto spazio c'è in tutto: i tre mesi si stringono quanto basta perché anche un mese di sei settimane ci stia, con il suo margine.
    var fit: CGFloat?
    /// I tre mesi uno sotto l'altro, dove affiancati non ci stanno.
    var stacked = false
    /// Apre un giorno, dove la pagina lo sa fare. Solo con il mouse: sul telefono il tocco legge.
    var open: ((String) -> Void)?
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var picked: String?
    @State private var back = 0

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), months = Constancy.read(core, area)
        VStack(alignment: .leading, spacing: 6) {
            if form == .strip { ForEach(months) { strip($0, t) } }
            else if form == .quarter { (stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(alignment: .top, spacing: 28))) { ForEach(months) { m in VStack(alignment: .leading, spacing: 6) { month(m, t, arrows: false, tight: tight(months)) }.frame(maxWidth: .infinity) } } }
            else if let m = months.dropLast(back).last { month(m, t) }
            Text(reading(months)).todayFont(13).foregroundStyle(t.sub).lineLimit(form != .month && !stacked ? 1 : DeskTouch.least > 0 ? 5 : 2).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).accessibilityHidden(true)
        }
    }
    /// L'altezza di una settimana: tolti la riga che legge il giorno, il nome del mese e le iniziali.
    private func tight(_ months: [ConstancyMonth]) -> CGFloat? {
        guard let fit else { return nil }
        let weeks = months.map { ($0.lead + $0.days.count + 6) / 7 }.max() ?? 6
        return min(34, max(20, ((fit - 22 - 24 - 20) / CGFloat(weeks)).rounded(.down)))
    }
    private func reading(_ months: [ConstancyMonth]) -> String {
        if let picked, let d = months.flatMap(\.days).first(where: { $0.id == picked }) { return "\(d.name): \(d.said)" }
        #if os(macOS)
        return L10n.s("Pieno: c’è qualcosa di registrato. Passa su un giorno per leggerlo.")
        #else
        return L10n.s("Pieno: c’è qualcosa di registrato. Tocca un giorno per leggerlo.")
        #endif
    }

    /// Un mese per riga: trentuno caselle, larghe quanto c'è posto.
    private func strip(_ m: ConstancyMonth, _ t: CraftTheme) -> some View {
        HStack(spacing: 3) {
            Text(m.title).todayFont(13).foregroundStyle(t.sub).lineLimit(1).frame(width: 78, alignment: .leading)
            ForEach(0..<31, id: \.self) { i in
                if i < m.days.count { cell(m.days[i], 26) } else { Color.clear.frame(maxWidth: .infinity).frame(height: 26).accessibilityHidden(true) }
            }
        }.accessibilityElement(children: .contain).accessibilityLabel(m.title)
    }
    @ViewBuilder private func month(_ m: ConstancyMonth, _ t: CraftTheme, arrows: Bool = true, tight: CGFloat? = nil) -> some View {
        #if os(iOS)
        let side: CGFloat = 44, high: CGFloat = 44
        #else
        let side: CGFloat = 28, high: CGFloat = tight ?? 34
        #endif
        HStack(spacing: 4) {
            Text(m.title).todayFont(15, .semibold).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
            if arrows {
                step("left", "Mese precedente", side, back < Constancy.months - 1) { back += 1 }
                step("right", "Mese successivo", side, back > 0) { back -= 1 }
            }
        }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
            ForEach(0..<7, id: \.self) { i in
                Text(verbatim: Self.letters[i]).todayFont(13).foregroundStyle(t.sub).dynamicTypeSize(...DynamicTypeSize.xLarge).frame(height: 20).accessibilityHidden(true)
            }
            ForEach(0..<m.lead, id: \.self) { i in Color.clear.frame(height: high).id(-1 - i).accessibilityHidden(true) }
            ForEach(m.days) { cell($0, high - 4).padding(2) }
        }.id(m.id)
    }
    /// Lunedì, martedì…: le iniziali nella lingua dell'app.
    private static let letters: [String] = {
        let s = Fmt.italian("EEEEE").veryShortStandaloneWeekdaySymbols ?? ["D", "L", "M", "M", "G", "V", "S"]
        return Array(s[1...] + s[..<1]).map { $0.uppercased() }
    }()
    private func step(_ icon: String, _ label: String, _ side: CGFloat, _ on: Bool, _ run: @escaping () -> Void) -> some View {
        Button { picked = nil; run() } label: { CraftIcon(name: icon, size: 18).frame(width: side, height: side).contentShape(Rectangle()) }
            .buttonStyle(CraftPressStyle()).disabled(!on).opacity(on ? 1 : 0.3).accessibilityLabel(L10n.s(label))
    }

    @ViewBuilder private func cell(_ d: ConstancyDay, _ height: CGFloat) -> some View {
        let look = ConstancyCell(day: d, area: area, today: d.id == core.today, picked: d.id == picked).frame(maxWidth: .infinity).frame(height: height).contentShape(Rectangle())
        if d.future { look.accessibilityHidden(true) }
        else {
            #if os(macOS)
            Group {
                if let open { Button { open(d.id) } label: { look }.buttonStyle(CraftPressStyle(scale: 1)) } else { look.accessibilityElement() }
            }.onHover { on in if on { picked = d.id } else if picked == d.id { picked = nil } }.accessibilityLabel(d.name).accessibilityValue(d.said)
            #else
            Button { picked = picked == d.id ? nil : d.id } label: { look }.buttonStyle(CraftPressStyle()).accessibilityLabel(d.name).accessibilityValue(d.said)
            #endif
        }
    }
}
