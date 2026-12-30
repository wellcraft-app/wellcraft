import SwiftUI
import Charts

/// Un valore datato. `second` è la minima della pressione.
struct DeskChartPoint: Identifiable {
    let id: Int
    let date: Date
    let value: Double
    var second: Double? = nil
    /// Tratto di linea: cambia dopo una riga senza valore, così un dato che manca lascia un vuoto e non una linea inventata.
    var run = 0
    var secondRun = 0
    /// Da dove viene il valore: si legge col mouse, e un clic lo apre.
    var from: String? = nil
    var open: (() -> Void)? = nil
}

/// Andamento nel tempo, uguale in tutte le viste di Desk: asse delle date vero (la distanza fra due punti è il tempo
/// passato), scala dei valori che non parte da zero, ultimo valore scritto accanto al punto.
/// Mostra i valori registrati e basta: nessuna fascia, soglia o tendenza.
struct DeskChart: View {
    let points: [DeskChartPoint]
    let name: String
    let unit: String
    let tint: Color
    var digits = 1
    var secondName: String? = nil
    /// Come si scrive un valore, quando non basta «numero e unità»: per esempio un passo.
    var text: ((Double) -> String)?
    /// In poco spazio, metà delle date: non si toccano.
    var few = false
    /// La scala dei valori, quando la decide chi chiama. Senza, segue i dati.
    var scale: ClosedRange<Double>?
    @Environment(\.dynamicTypeSize) private var type
    /// Sul telefono, con i caratteri ingranditi, meno date sotto il grafico.
    private var large: Bool { DeskTouch.least > 0 && type > .large }
    private func said(_ v: Double) -> String { text?(v) ?? "\(MacFmt.number(v, digits)) \(unit)" }

    /// Righe del nucleo → punti in ordine di data. Una riga senza una data leggibile resta fuori; una senza valore interrompe la linea.
    /// Una minima a zero vale come non registrata. Chi chiama mostra il grafico solo con almeno due punti.
    static func points(_ rows: [J], date: (J) -> String, value: String, second: String? = nil) -> [DeskChartPoint] {
        let dated = rows.compactMap { r in MacFmt.moment(date(r)).map { (at: $0, row: r) } }.sorted { $0.at < $1.at }
        var out: [DeskChartPoint] = [], run = 0, secondRun = 0
        for (at, r) in dated {
            guard let v = r[value].double else { run += 1; secondRun += 1; continue }
            let low = second.flatMap { r[$0].double }.flatMap { $0 > 0 ? $0 : nil }
            if low == nil { secondRun += 1 }
            out.append(DeskChartPoint(id: out.count, date: at, value: v, second: low, run: run, secondRun: secondRun))
        }
        return out
    }
    /// Misure con unità: nel grafico entrano solo quelle nell'unità della più recente. `mixed` dice se ne sono rimaste fuori.
    /// Le altre restano come righe senza valore: `points` interrompe la linea dove c'era una misura che non si disegna.
    /// `rows` in ordine di data crescente, come le mostrano le viste.
    static func sameUnit(_ rows: [J]) -> (rows: [J], unit: String, mixed: Bool) {
        let unit = rows.last?["unit"].str ?? ""
        let out = rows.map { r in r["unit"].str == unit ? r : J(r.dict.filter { !["value", "value2"].contains($0.key) }) }
        return (out, unit, rows.contains { $0["unit"].str != unit })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Due serie: i nomi e gli ultimi valori stanno sopra, così non si coprono quando sono vicini.
            if let secondName, let last = points.last {
                HStack(spacing: 18) {
                    legend(name, last.value, dashed: false)
                    legend(secondName, last.second, dashed: true)
                }
            }
            // Con il testo molto grande i comandi sopra si prendono il posto: il riquadro cresce, il grafico non si schiaccia.
            chart.frame(minHeight: DeskTouch.least > 0 ? 170 : 150, idealHeight: 210)
        }
    }

    private func legend(_ title: String, _ value: Double?, dashed: Bool) -> some View {
        HStack(spacing: 6) {
            Path { p in p.move(to: CGPoint(x: 0, y: 5)); p.addLine(to: CGPoint(x: 22, y: 5)) }
                .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: dashed ? [5, 4] : [])).frame(width: 22, height: 10)
                .accessibilityHidden(true)
            Text(verbatim: value.map { "\(title) \(MacFmt.number($0, digits)) \(unit)" } ?? title)
                .deskType(.axis, .semibold).monospacedDigit()
        }
    }

    private var lastText: String { points.last.map { said($0.value) } ?? "" }

    private var chart: some View {
        Chart {
            ForEach(points) { p in mark(p.date, p.value, name, run: p.run, dashed: false) }
            if let secondName {
                ForEach(points) { p in if let v = p.second { mark(p.date, v, secondName, run: p.secondRun, dashed: true) } }
            } else if let last = points.last {
                label(last.date, last.value)
            }
        }
        .foregroundStyle(tint)
        .modifier(DeskChartScale(scale: scale))
        .chartXAxis {
            AxisMarks(values: longSpan ? .automatic(desiredCount: large ? 3 : 5) : .stride(by: .day, count: dayStep)) { _ in
                AxisGridLine()
                AxisValueLabel(format: longSpan ? .dateTime.month(.abbreviated).year().locale(MacFmt.it) : dayFormat)
            }
        }
        .chartYAxis {
            AxisMarks { v in
                AxisGridLine()
                if let text { AxisValueLabel { if let n = v.as(Double.self) { Text(verbatim: text(n)).deskType(.axis) } } } else { AxisValueLabel() }
            }
        }
        // Posto per l'ultimo valore, misurato sul testo.
        .chartXScale(range: .plotDimension(startPadding: 8, endPadding: secondName == nil ? CGFloat(lastText.count) * 7.5 + 14 : 14))
        .chartLegend(.hidden)
        .chartReading(points.map { p in
            ChartValue(date: p.date, value: p.value, text: "\(p.date.formatted(readFormat)) · " + (p.second.map { "\(MacFmt.number(p.value, digits))/\(MacFmt.number($0, digits)) \(unit)" } ?? said(p.value)) + (p.from.map { " · \($0)" } ?? ""), open: p.open)
        })
        .drawnOnce()
        // Oltre, le date sotto il grafico si sovrappongono. I valori per esteso stanno nella lettura al tocco e nelle righe.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
    /// Il giorno del punto letto; l'anno solo quando serve a distinguerlo.
    private var readFormat: Date.FormatStyle {
        let day = Date.FormatStyle.dateTime.day().month(.abbreviated).locale(MacFmt.it)
        return longSpan ? day.year() : day.weekday(.abbreviated)
    }

    private var spanDays: Double {
        guard let a = points.first?.date, let b = points.last?.date else { return 0 }
        return b.timeIntervalSince(a) / 86_400
    }
    private var longSpan: Bool { spanDays > 300 }
    /// A cavallo di due anni l'etichetta dice anche l'anno.
    private var dayFormat: Date.FormatStyle {
        let day = Date.FormatStyle.dateTime.day().month(.abbreviated).locale(MacFmt.it), cal = Calendar.current
        guard let a = points.first?.date, let b = points.last?.date, cal.component(.year, from: a) != cal.component(.year, from: b) else { return day }
        return day.year(.twoDigits)
    }
    /// Giorni interi fra due etichette: con pochi giorni di dati la stessa data non si ripete.
    private var dayStep: Int { max(1, Int((spanDays / (large ? 2 : few ? 3 : 5)).rounded(.up))) }
    @ChartContentBuilder private func mark(_ date: Date, _ value: Double, _ series: String, run: Int, dashed: Bool) -> some ChartContent {
        LineMark(x: .value(L10n.s("Data"), date), y: .value(series, value), series: .value(L10n.s("Misura"), "\(series) \(run)"))
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: dashed ? [5, 4] : []))
            .accessibilityHidden(true)   // i valori li legge il punto, una volta sola
        PointMark(x: .value(L10n.s("Data"), date), y: .value(series, value))
            .symbolSize(28)
            .accessibilityLabel(Text(verbatim: "\(series), \(date.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(MacFmt.it)))"))
            .accessibilityValue(Text(verbatim: said(value)))
    }
    private func label(_ date: Date, _ value: Double) -> some ChartContent {
        PointMark(x: .value(L10n.s("Data"), date), y: .value(name, value))
            .symbolSize(46)
            .annotation(position: .trailing, spacing: 6) {
                Text(verbatim: said(value)).deskType(.axis, .semibold).monospacedDigit().fixedSize()
            }
            .accessibilityHidden(true)
    }
}

private struct DeskChartScale: ViewModifier {
    let scale: ClosedRange<Double>?
    @ViewBuilder func body(content: Content) -> some View { if let scale { content.chartYScale(domain: scale) } else { content.chartYScale(domain: .automatic(includesZero: false)) } }
}

/// Il calendario dei giorni registrati. Piccolo: un mese. Grande: tre, affiancati, in riga o uno sotto l'altro secondo il posto.
struct MacConstancyTile: View {
    let area: CraftArea
    let cell: DeskCell
    var open: ((String) -> Void)?
    var body: some View {
        let wide = cell.inside >= 690, form: ConstancyView.Form = cell.span != .full ? .month : wide ? (cell.tall ? .quarter : .strip) : cell.inside >= 400 ? .strip : .quarter
        DeskTile(icon: "tick", title: "Costanza", area: area) { ConstancyView(area: area, form: form, fit: wide ? cell.inner : nil, stacked: !wide, open: open) }
    }
}

/// Sotto il grafico, quando alcune misure sono in un'altra unità.
struct DeskUnitNote: View {
    let unit: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Text("Nel grafico solo le misure in \(unit): le altre sono nella tabella.")
            .deskType(.note).foregroundStyle(CraftTheme(dark: scheme == .dark).sub).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.bottom, 10)
    }
}
