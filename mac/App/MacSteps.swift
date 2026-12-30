import SwiftUI
import Charts

// Lo storico dei passi: grafico ed elenco per periodo, su Mac e iPhone. Solo ciò che è scritto: nessun traguardo, tendenza o giudizio.

/// I passi scritti in un periodo, e come si raggruppano nel grafico.
struct StepsPeriod {
    struct Bar { let start: Date, value: Double, days: Int }
    enum Unit { case day, week, month }
    let rows: [J], unit: Unit, bars: [Bar]

    @MainActor init(_ core: CoreStore, days: Int) {
        rows = core.get("nutrition.steps.list", TrainPeriod.from(days, core).merging(["to": core.today]) { a, _ in a }).array
        let dated = rows.compactMap { r in MacFmt.moment(r["date"].str).map { ($0, r["count"].double ?? 0) } }
        let span = dated.isEmpty ? 0 : dated[dated.count - 1].0.timeIntervalSince(dated[0].0) / 86_400
        // Oltre tre mesi una barra al giorno non si legge: si mostra la media dei giorni scritti, per settimana o per mese.
        let unit: Unit = span <= 92 ? .day : span <= 400 ? .week : .month
        let by = Dictionary(grouping: dated) { Self.calendar.dateInterval(of: Self.component(unit), for: $0.0)?.start ?? $0.0 }
        self.unit = unit
        bars = by.map { Bar(start: $0.key, value: $0.value.reduce(0) { $0 + $1.1 } / Double($0.value.count), days: $0.value.count) }.sorted { $0.start < $1.start }
    }
    static let calendar = Calendar(identifier: .iso8601)
    static func component(_ u: Unit) -> Calendar.Component { u == .day ? .day : u == .week ? .weekOfYear : .month }

    var average: Double { rows.isEmpty ? 0 : rows.reduce(0) { $0 + ($1["count"].double ?? 0) } / Double(rows.count) }
    var summary: String { rows.count == 1 ? String(localized: "1 giorno scritto · \(MacFmt.number(average)) passi") : String(localized: "\(rows.count) giorni scritti · \(MacFmt.number(average)) passi al giorno in media") }
    var caption: String {
        switch unit {
        case .day: L10n.s("Passi di ogni giorno")
        case .week: L10n.s("Media al giorno, settimana per settimana")
        case .month: L10n.s("Media al giorno, mese per mese")
        }
    }
    func said(_ b: Bar) -> String {
        let n = "\(MacFmt.number(b.value)) \(L10n.s("passi"))"
        switch unit {
        case .day: return "\(b.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year().locale(MacFmt.it))) · \(n)"
        case .week: return "\(String(localized: "Settimana del \(b.start.formatted(.dateTime.day().month(.abbreviated).year().locale(MacFmt.it)))")) · \(n)"
        case .month: return "\(b.start.formatted(.dateTime.month(.wide).year().locale(MacFmt.it))) · \(n)"
        }
    }
}

/// Barre da zero, con date vere: un giorno senza passi scritti lascia il suo posto vuoto.
struct StepsChart: View {
    let period: StepsPeriod
    let tint: Color
    var body: some View {
        let part = StepsPeriod.component(period.unit), cal = StepsPeriod.calendar
        Chart(period.bars, id: \.start) { b in
            BarMark(x: .value(L10n.s("Data"), b.start, unit: part, calendar: cal), y: .value(L10n.s("Passi"), b.value)).foregroundStyle(tint)
                .accessibilityLabel(Text(verbatim: period.said(b)))
        }
        .chartYScale(domain: .automatic(includesZero: true))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: period.unit == .month ? .dateTime.month(.abbreviated).year(.twoDigits).locale(MacFmt.it) : .dateTime.day().month(.abbreviated).locale(MacFmt.it))
            }
        }
        .chartReading(period.bars.map { b in
            // La barra occupa il suo periodo: il punto da leggere è a metà.
            let half = (cal.dateInterval(of: part, for: b.start)?.duration ?? 86_400) / 2
            return ChartValue(date: b.start.addingTimeInterval(half), value: b.value, text: period.said(b))
        })
        .drawnOnce()
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

struct MacStepsView: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var days = 28
    @State private var date = Date()
    @State private var value: Int?

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), period = StepsPeriod(core, days: days)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                DatePicker("Data", selection: $date, in: ...Date(), displayedComponents: .date).labelsHidden().deskDate()
                TextField("Passi", value: $value, format: .number).accessibilityLabel("Passi").textFieldStyle(DeskFieldStyle()).frame(width: 100).multilineTextAlignment(.trailing)
                Text("passi").foregroundStyle(DeskSub())
                Button("Salva") {
                    if let v = value, core.perform("nutrition.steps.save", ["date": CoreStore.dayFormatter.string(from: date), "count": v]) != nil { value = nil }
                }.disabled(!(0...200_000).contains(value ?? -1))
                Spacer()
                DeskPick { Picker("Periodo", selection: $days) { ForEach(TrainPeriod.options, id: \.0) { Text(L10n.s($0.1)).tag($0.0) } } }.fixedSize()
            }.deskType(.note).padding(.horizontal, 24).padding(.vertical, 12)
            if !period.rows.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: period.summary).deskType(.body, .semibold).monospacedDigit()
                    if period.bars.count > 1 {
                        Text(verbatim: period.caption).deskType(.note).foregroundStyle(t.sub)
                        StepsChart(period: period, tint: t.accent(.nutrition)).frame(height: 190)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(18).deskPanel().padding(.horizontal, 16).padding(.bottom, 12)
            }
            DeskTable(period.rows.reversed().map(StepsRow.init), selection: Binding<String?>.constant(nil)) {
                DeskColumn("Data") { r in Text(L10n.s(MacFmt.date(r.id))).monospacedDigit() }.width(min: 90, ideal: 130)
                DeskColumn("Passi") { r in Text(verbatim: MacFmt.number(r.count)).monospacedDigit() }.width(min: 70, ideal: 100)
                DeskColumn("Fonte") { r in Text(L10n.s(r.source)).foregroundStyle(DeskSub()) }.width(min: 70, ideal: 120)
            }
            // Con pochi giorni il riquadro finisce dopo l'ultima riga.
            .frame(maxHeight: period.rows.isEmpty ? .infinity : 68 + 40 * CGFloat(period.rows.count))
            .overlay { if period.rows.isEmpty { MacEmptyState(icon: "tick", title: "Nessun passo in questo periodo", text: "I passi scritti giorno per giorno compaiono qui.", note: nil) } }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .onAppear { date = MacFmt.moment(core.today) ?? Date() }
    }
}
private struct StepsRow: Identifiable {
    let id: String, count: Double, source: String
    init(_ j: J) { id = j["date"].str; count = j["count"].double ?? 0; source = j["source"].str }
}
