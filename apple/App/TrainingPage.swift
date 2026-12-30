import SwiftUI

// I pezzi della pagina Allenamento comuni a Mac e iPhone: la tabella della seduta, le settimane e i giorni
// della scheda, le righe del cardio. Le parole e il disegno stanno qui; letture e azioni le mette l'app che li usa.

/// Una riga della tabella «che cosa si fa oggi». Serie e ripetizioni sono quelle della settimana in corso
/// (`training.workout.preview`), l'ultima volta è ciò che si è fatto davvero (`training.exercises.sessions`).
struct TrainingLine: Identifiable {
    let id: Int
    let name, sets, reps, last, spoken: String
    /// «3 serie da 8–10 · l’ultima volta 70 kg», per la riga del telefono.
    let detail: String

    init(position: Int, exercise e: J, last s: J) {
        id = position
        name = L10n.s(e["name"].str)
        let n = e["sets"].int ?? 0, lo = e["reps_min"].int ?? 0, hi = e["reps_max"].int ?? 0
        sets = "\(n)"
        reps = lo == hi ? "\(lo)" : "\(lo)–\(hi)"
        if s.isNull { last = "—" }
        else if let kg = s["load_kg"].double, kg > 0 { last = Fmt.kg(kg) }
        else { last = String(localized: "\(s["reps"].int ?? 0) rip.") }
        var words = [name, n == 1 ? L10n.s("1 serie") : String(localized: "\(n) serie"), String(localized: "\(reps) ripetizioni")]
        words.append(s.isNull ? L10n.s("mai fatto") : String(localized: "l’ultima volta \(last)"))
        spoken = words.joined(separator: ", ")
        detail = [n == 1 ? String(localized: "1 serie da \(reps)") : String(localized: "\(n) serie da \(reps)"),
                  s.isNull ? L10n.s("mai fatto") : String(localized: "l’ultima volta \(last)")].joined(separator: " · ")
    }
}

struct TrainingSessionTable: View {
    let lines: [TrainingLine]
    /// Sul telefono quattro colonne non ci stanno: nome sopra, il resto sotto, a ogni dimensione del testo.
    var stacked = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        if stacked { rows(t) } else { grid(t) }
    }
    private func rows(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines) { l in
                Rectangle().fill(t.rule).frame(height: 1).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(l.name).todayFont(17, .semibold)
                    Text(l.detail).todayFont(15).monospacedDigit().foregroundStyle(t.sub)
                }
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                .accessibilityElement(children: .ignore).accessibilityLabel(l.spoken)
            }
        }
    }
    private func grid(_ t: CraftTheme) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 0) {
            GridRow {
                Text("Esercizio").gridColumnAlignment(.leading)
                Text("Serie")
                Text("Ripetizioni")
                Text("L’ultima volta")
            }.todayFont(13).foregroundStyle(t.sub).padding(.bottom, 10).accessibilityHidden(true)
            ForEach(lines) { l in
                Rectangle().fill(t.rule).frame(height: 1).gridCellUnsizedAxes(.horizontal).accessibilityHidden(true)
                GridRow {
                    Text(l.name).todayFont(15, .semibold).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel(l.spoken)
                    Group { Text(l.sets); Text(l.reps); Text(l.last) }.todayFont(15).monospacedDigit().lineLimit(1).accessibilityHidden(true)
                }.padding(.vertical, 12)
            }
        }
    }
}

/// Le settimane del ciclo, con le sedute fatte su previste. Una settimana avanza solo quando le sue sedute ci sono tutte,
/// quindi quelle prima di questa sono complete; di quelle dopo si sa solo il numero.
struct TrainingWeekStrip: View {
    let week, cycles, done, total: Int
    @Environment(\.colorScheme) private var scheme
    /// Le caselle crescono con il testo: se no «2/4» si taglia.
    @ScaledMetric var chipWidth: CGFloat = 40   // non privata: chiuderebbe l’init che usano le due app
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 8) {
            if cycles > 1 {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: chipWidth), spacing: 6)], spacing: 6) {
                    ForEach(1...cycles, id: \.self) { w in
                        chip(w, t)
                    }
                }.accessibilityHidden(true)
            }
            Text(cycles > 1 ? String(localized: "Settimana \(week) di \(cycles) del ciclo, sedute fatte su previste") : String(localized: "Sedute fatte: \(done) di \(total)"))
                .todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cycles > 1 ? String(localized: "Settimana \(week) di \(cycles) del ciclo") : L10n.s("Sedute della scheda"))
        .accessibilityValue(String(localized: "\(done) sedute fatte su \(total)"))
    }
    private func chip(_ w: Int, _ t: CraftTheme) -> some View {
        let now = w == week, past = w < week
        let ink: Color = now ? Self.onAccent(t) : past ? t.accent(.training) : t.sub
        let fill: Color = now ? t.accent(.training) : past ? t.accent(.training).opacity(t.dark ? 0.2 : 0.11) : t.ink.opacity(t.dark ? 0.10 : 0.05)
        return Text(w > week ? "\(w)" : "\(past ? total : done)/\(total)").todayFont(13, w <= week ? .semibold : .regular).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(ink).frame(maxWidth: .infinity, minHeight: 36).background(fill, in: RoundedRectangle(cornerRadius: 10))
    }
    static func onAccent(_ t: CraftTheme) -> Color { t.dark ? Color(hex: 0x12151A) : .white }
}

/// Un giorno della scheda. Il segno pieno dice che in questo giro la seduta c'è.
struct TrainingDay: Identifiable {
    let id: Int
    let name: String
    /// «oggi», «mercoledì», «prossima», oppure niente.
    let when: String
    let done, rest, shown: Bool
}

struct TrainingDayList: View {
    let days: [TrainingDay]
    /// Mostra quel giorno al posto della prossima seduta.
    let pick: (Int) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 0) {
            ForEach(days) { d in
                Rectangle().fill(t.rule).frame(height: 1).accessibilityHidden(true)
                if d.rest { row(d, t).accessibilityElement(children: .combine) }
                else {
                    Button { pick(d.id) } label: { row(d, t).contentShape(Rectangle()) }
                        .buttonStyle(CraftPressStyle())
                        .accessibilityLabel(String(localized: "Mostra \(d.name)"))
                        .accessibilityValue([d.done ? L10n.s("fatta") : L10n.s("da fare"), d.when].filter { !$0.isEmpty }.joined(separator: ", "))
                        .accessibilityAddTraits(d.shown ? .isSelected : [])
                }
            }
        }
    }
    private func row(_ d: TrainingDay, _ t: CraftTheme) -> some View {
        HStack(spacing: 14) {
            ZStack {
                if d.done {
                    Circle().fill(t.accent(.training))
                    CraftIcon(name: "tick", size: 14).foregroundStyle(TrainingWeekStrip.onAccent(t))
                } else if !d.rest { Circle().strokeBorder(t.edge, lineWidth: 1.5) }
            }.frame(width: 24, height: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.name).todayFont(15, d.done || d.rest ? .regular : .semibold).foregroundStyle(d.done || d.rest ? t.sub : t.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if size.isAccessibilitySize, !d.when.isEmpty { Text(d.when).todayFont(13).foregroundStyle(t.sub) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !size.isAccessibilitySize, !d.when.isEmpty { Text(d.when).todayFont(13).foregroundStyle(t.sub).lineLimit(1).fixedSize() }
        }
        .padding(.vertical, 12).frame(minHeight: 44)
        .background(t.ink.opacity(d.shown ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Un'attività di cardio, com'è in `cardio.list`: sport, quando, per quanto, a che andatura e quanta strada.
struct TrainingCardioRow: View {
    let activity: J
    let miles: Bool
    let open: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size
    private static let symbols = ["run": "figure.run", "walk": "figure.walk", "cycle": "figure.outdoor.cycle", "swim": "figure.pool.swim", "row": "figure.rower", "elliptical": "figure.elliptical"]
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let sport = activity["sport"].str, name = CardioText.title(activity)
        let day = CoreStore.dayFormatter.date(from: String(activity["started_at"].str.prefix(10))).map { Fmt.italian("EEEE").string(from: $0) } ?? ""
        let seconds = activity["duration_s"].double ?? 0, meters = activity["distance_m"].double ?? 0
        let pace = CardioText.pace(sport, seconds: seconds, meters: meters, miles: miles) ?? ""
        let detail = [day, Fmt.duration(Int(seconds)), pace].filter { !$0.isEmpty }.joined(separator: ", ")
        let distance = meters > 0 ? CardioText.distance(meters, sport, miles: miles) : ""
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: Self.symbols[sport] ?? "figure.mixed.cardio").todayFont(18).foregroundStyle(t.accent(.training)).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).todayFont(15, .semibold).fixedSize(horizontal: false, vertical: true)
                    Text(detail).todayFont(13).foregroundStyle(t.sub)
                    if size.isAccessibilitySize, !distance.isEmpty { Text(distance).todayFont(15).monospacedDigit() }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if !size.isAccessibilitySize { Text(distance).todayFont(15).monospacedDigit().lineLimit(1).fixedSize() }
            }.padding(.vertical, 12).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(CraftPressStyle())
        .accessibilityLabel([name, detail, distance].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}
