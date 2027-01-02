#if os(macOS) || !WC_STORE
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import PDFKit
import UniformTypeIdentifiers

// Esami del sangue nel tempo. Ogni valore resta scritto com'è sul referto. Niente fasce, colori, frecce, medie o commenti:
// gli intervalli di riferimento si leggono nel referto originale. Comandi `labs.*`.

/// Asse dei valori, una regola sola per tutti gli esami, a schermo e nel PDF: da zero al primo valore tondo sopra il massimo.
/// Con valori negativi comprende anche il minimo, con la stessa regola. Così la scala non dipende dall'esame e non ingrandisce le variazioni.
enum LabAxis {
    static func above(_ v: Double) -> Double {
        guard v > 0 else { return 0 }
        let p = pow(10, floor(log10(v)))
        return ([1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10, 12].first { $0 * p > v * 1.000001 } ?? 12) * p
    }
    static func domain(_ values: [Double]) -> ClosedRange<Double> {
        let top = above(values.max() ?? 0), low = -above(-(values.min() ?? 0))
        return low...(top == 0 && low == 0 ? 1 : top)
    }
}

/// L'unità come si legge: «10^3/µL» diventa «10³/µL». Solo a schermo e nel PDF: ciò che si salva, si cerca o va nel CSV resta com'è scritto.
enum LabUnit {
    private static let high: [Character: Character] = ["0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹"]
    static func shown(_ unit: String) -> String {
        var out = "", rest = unit[...]
        while let i = rest.firstIndex(of: "^") {
            out += rest[..<i]
            let after = rest[rest.index(after: i)...], minus = after.first == "-" || after.first == "−"
            let digits = (minus ? after.dropFirst() : after).prefix { high[$0] != nil }
            if digits.isEmpty { out += "^"; rest = after } else { out += (minus ? "⁻" : "") + String(digits.compactMap { high[$0] }); rest = rest[digits.endIndex...] }
        }
        return out + String(rest)
    }
}

/// Un esame con i suoi valori, dal più vecchio.
struct LabSeries: Identifiable {
    let id: String, name: String, unit: String, rows: [J]
    init(_ j: J) { id = j["key"].str; name = j["name"].str; unit = j["unit"].str; rows = j["rows"].array }
    var last: J { rows.last ?? J(nil) }
    /// Nome e unità, per chi ascolta.
    var spoken: String { unit.isEmpty ? name : "\(name), \(LabUnit.shown(unit))" }
    /// Un numero vero, da mettere nel grafico.
    static func numeric(_ r: J) -> Bool { r["sign"].isNull && r["value"].double != nil }
    @MainActor static func all(_ core: CoreStore) -> [LabSeries] { core.get("labs.series").array.map(LabSeries.init) }
    /// Prima quello con la data più recente; a pari data per nome. Mai per valore.
    static func recent(_ l: [LabSeries]) -> [LabSeries] {
        l.sorted { a, b in
            let x = a.last["date"].str, y = b.last["date"].str
            return x == y ? a.name.localizedStandardCompare(b.name) == .orderedAscending : x > y
        }
    }
    static func written(_ r: J) -> String { [figure(r["value_text"].str, r["value"].double), LabUnit.shown(r["unit"].str)].filter { !$0.isEmpty }.joined(separator: " ") }
    /// Il valore coi separatori della lingua dell'app: «1.105» in inglese si leggerebbe uno virgola uno. Stesse cifre e stessi decimali del referto;
    /// ciò che non è solo un numero, con o senza segno davanti, resta com'è scritto.
    static func figure(_ text: String, _ value: Double?, locale: Locale = L10n.locale) -> String {
        guard let value, let first = text.firstIndex(where: \.isNumber) else { return text }
        let head = String(text[..<first]), body = text[first...]
        guard !head.contains("-"), !head.contains("−"), body.allSatisfy({ $0.isNumber || $0 == "." || $0 == "," }) else { return text }
        let digits = body.filter(\.isNumber)
        guard let places = (0...6).first(where: { String(format: "%.\($0)f", locale: Locale(identifier: "en_US_POSIX"), value).filter(\.isNumber) == digits }) else { return text }
        // Le migliaia le separa sempre: l'italiano di sistema scrive «1234,5» anche dove il referto ha «1.234,5».
        let f = NumberFormatter(); f.numberStyle = .decimal; f.locale = Locale(identifier: "en_US"); f.decimalSeparator = locale.decimalSeparator ?? ","; f.groupingSeparator = locale.groupingSeparator ?? "."; f.minimumFractionDigits = places; f.maximumFractionDigits = places
        f.usesGroupingSeparator = body.filter { !$0.isNumber }.count > (places > 0 ? 1 : 0)
        return f.string(from: NSNumber(value: value)).map { head + $0 } ?? text
    }
    /// Solo i numeri veri: «<0,5» e «negativo» non sono punti, e lì la linea si interrompe.
    var points: [DeskChartPoint] { Self.points(rows) }
    static func points(_ rows: [J]) -> [DeskChartPoint] {
        var out: [DeskChartPoint] = [], run = 0
        for r in rows {
            guard r["sign"].isNull, let v = r["value"].double, let d = HealthFmt.date(r["date"].str) else { run += 1; continue }
            let doc = r["document_id"].int
            out.append(DeskChartPoint(id: out.count, date: d, value: v, run: run, from: doc == nil ? nil : r["document_title"].string, open: doc.map { id in { Task { @MainActor in open(id) } } }))
        }
        return out
    }
    @MainActor private static func open(_ doc: Int) { if let f = MacHealthFiles.url(CoreStore.shared.get("health.documents.get", ["id": doc])["file_path"].string) { macOpen(f) } }
    static func outside(_ rows: [J]) -> [J] { rows.filter { !$0["sign"].isNull || $0["value"].isNull } }
}

/// Il grafico di un esame, uguale a schermo e nel PDF.
struct LabChart: View {
    let series: LabSeries, rows: [J]
    let tint: Color
    var body: some View {
        let points = LabSeries.points(rows)
        if !points.isEmpty {
            DeskChart(points: points, name: series.name, unit: LabUnit.shown(series.unit), tint: tint, digits: 2, scale: LabAxis.domain(points.map(\.value)))
        }
    }
}
/// Ciò che non sta nel grafico, detto con le parole del referto.
struct LabOutside: View {
    let rows: [J]
    var body: some View {
        let out = LabSeries.outside(rows)
        if !out.isEmpty {
            Text("Non nel grafico: \(out.map { "\(LabSeries.written($0)) (\(HealthFmt.short($0["date"].str)))" }.joined(separator: ", "))").deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Riquadro

/// Gli esami che la persona segue: grafici o elenco, con la stessa scelta. In piccolo, nome e ultimo valore.
struct HealthLabsTile: View {
    let cell: DeskCell
    let list: HealthOpenList
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var picking = false
    private var big: Bool { cell.span == .wide }
    var body: some View {
        let pick = LabPick(core)
        DeskTile(icon: "flask", title: "Esami del sangue", area: .health, action: pick.all.isEmpty ? nil : (title: "Aggiungi", spoken: "Aggiungi valori di un esame", run: { ask(.lab(0, nil)) })) {
            if pick.all.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Scrivi i valori di un referto e li rivedi nel tempo.").deskType(.body).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Aggiungi i primi valori") { ask(.lab(0, nil)) }.buttonStyle(.desk)
                }
            } else if big { full(pick) } else {
                // Quattro righe ci sono sempre: sono quelle con cui si parte.
                let some = pick.chosen.prefix(max(4, cell.rows(36, less: 30)))
                VStack(alignment: .leading, spacing: 0) {
                    column(some, dated: false)
                    Spacer(minLength: 4)
                    foot(pick, hidden: pick.chosen.count > some.count, to: LabPick.toStarred).modifier(LabPickerAt(open: $picking))
                }
            }
        }
    }

    @ViewBuilder private func full(_ pick: LabPick) -> some View {
        let charts = LabPrefs.charts(core), order = LabPrefs.order(core, fresh: pick.fresh), plots = charts.wrappedValue
        VStack(alignment: .leading, spacing: 0) {
            controls(pick, charts, order).padding(.bottom, 12)
            if plots {
                let plan = LabGrid.plan(cell.inside, pick.chosen.count), months = LabPrefs.months(core).wrappedValue, from = LabPrefs.from(months, core)
                LabGrid(per: plan.per) {
                    ForEach(pick.chosen.prefix(plan.shown)) { s in LabPlot(series: s, months: months, from: from) { list(.labs, $0) }.transition(.opacity) }
                }.animation(CraftMotion.animation(.content), value: pick.chosen.map(\.id) + ["\(months)"]).transition(.opacity)
                Spacer(minLength: 8)
                foot(pick, hidden: pick.chosen.count > plan.shown, to: LabPick.toCharts)
            } else { rows(pick, order.wrappedValue) }
        }.animation(CraftMotion.animation(.content), value: plots)
    }
    /// Su una riga dove ci sta; altrimenti periodo o filtro vanno sotto.
    @ViewBuilder private func controls(_ pick: LabPick, _ charts: Binding<Bool>, _ order: Binding<LabOrder>) -> some View {
        let view = DeskSegment(selection: charts, options: [(true, "Grafici"), (false, "Elenco")]).accessibilityLabel("Come vedere gli esami").animation(CraftMotion.animation(.content), value: charts.wrappedValue)
        let chooser = LabChooser(count: pick.chosen.count, open: $picking)
        if cell.inside > 640 { HStack(spacing: 12) { view; chooser; Spacer(minLength: 0); side(charts.wrappedValue, order) } }
        else { VStack(alignment: .leading, spacing: 8) { LibFlow(spacing: 8) { view; chooser }; side(charts.wrappedValue, order) } }
    }
    @ViewBuilder private func side(_ charts: Bool, _ order: Binding<LabOrder>) -> some View {
        if charts { LabPeriod() } else { LabFilter(order: order).animation(CraftMotion.animation(.content), value: order.wrappedValue) }
    }
    @ViewBuilder private func rows(_ pick: LabPick, _ order: LabOrder) -> some View {
        // Fino a sette per colonna; il riquadro è alto quanto quelli che ci sono.
        let wide = cell.inside > 560, all = order == .picked ? pick.chosen : order == .date ? LabSeries.recent(pick.all) : pick.all
        let some = all.prefix((DeskTouch.least > 0 ? 10 : 7) * (wide ? 2 : 1)), half = wide ? (some.count + 1) / 2 : some.count
        HStack(alignment: .top, spacing: 30) {
            column(some.prefix(half), dated: true); if wide { column(some.dropFirst(half), dated: true) }
        }
        Spacer(minLength: 4)
        foot(pick, hidden: all.count > some.count, to: order == .picked ? LabPick.toStarred : nil)
    }
    /// Il collegamento all'elenco esteso e, finché la persona non ha scelto, l'invito a farlo: qui sotto, così sparendo non sposta niente.
    private func foot(_ pick: LabPick, hidden: Bool, to: String?) -> some View {
        let name = !hidden ? L10n.s("Andamento ed esportazione") : to == nil ? String(localized: "Tutti gli esami (\(pick.all.count))") : String(localized: "Tutti (\(pick.chosen.count))")
        let shape = big && DeskTouch.least == 0 ? AnyLayout(HStackLayout(spacing: 18)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        return shape {
            Button(name) { list(.labs, hidden ? to : nil) }
            if pick.fresh { Button("Scegli gli esami che vuoi seguire") { picking = true } }
        }.buttonStyle(.deskLink)
    }
    private func column(_ some: ArraySlice<LabSeries>, dated: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(some.enumerated()), id: \.element.id) { i, s in
                if i > 0 { DeskLine() }
                LabRow(series: s, dated: dated) { list(.labs, s.id) }
            }
        }.frame(maxWidth: .infinity, alignment: .top)
    }
}

struct LabFilter: View {
    @Binding var order: LabOrder
    var body: some View { DeskSegment(selection: $order, options: [(.picked, "Preferiti"), (.date, "Per data"), (.name, "Per nome")], wraps: true).accessibilityLabel("Ordine") }
}

/// Nome, ultimo valore, data. Il nome si vede che è un collegamento: colore dell'area, sottolineato al passaggio.
private struct LabRow: View {
    let series: LabSeries, dated: Bool
    let open: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var hover = false
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), value = LabSeries.written(series.last), day = HealthDays.short(series.last["date"].str, today: core.today)
        let name = Text(verbatim: series.name).underline(hover)
        Button(action: open) {
            #if os(iOS)
            // Il nome intero con la data sotto: in fila con il valore si taglierebbe.
            DeskPair {
                VStack(alignment: .leading, spacing: 1) {
                    name.deskType(.body).foregroundStyle(t.accent(.health)).deskName()
                    if dated { Text(verbatim: day).deskType(.note).foregroundStyle(t.sub).monospacedDigit() }
                }.multilineTextAlignment(.leading)
            } second: { Text(verbatim: value).deskType(.body, .semibold).monospacedDigit().multilineTextAlignment(.trailing) }.deskHeight(48).contentShape(Rectangle())
            #else
            HStack(spacing: 12) {
                name.deskType(.body).foregroundStyle(t.accent(.health)).lineLimit(1)
                Spacer(minLength: 0)
                Text(verbatim: value).deskType(.body, .semibold).monospacedDigit().lineLimit(1)
                if dated { Text(verbatim: day).deskType(.note).foregroundStyle(t.sub).monospacedDigit().fixedSize() }
            }.deskHeight(35).contentShape(Rectangle())
            #endif
        }
        .buttonStyle(CraftPressStyle(scale: 1)).onHover { hover = $0 }.help(dated ? series.name : "\(series.name), \(day)")
        .accessibilityLabel(Text(verbatim: "\(series.name), \(value), \(day)")).accessibilityHint("Mostra i valori registrati")
    }
}

// MARK: - Elenco, andamento, valori

struct HealthLabsCard: View {
    @Binding var open: String?
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var query = ""
    @State private var order: LabOrder
    /// I grafici degli esami, uno accanto all'altro, al posto dell'elenco.
    @State private var charts: Bool
    init(open: Binding<String?>, ask: @escaping (HealthSheet) -> Void) {
        _open = open; self.ask = ask
        _order = State(initialValue: open.wrappedValue == LabPick.toStarred ? .picked : .date); _charts = State(initialValue: open.wrappedValue == LabPick.toCharts)
    }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), pick = LabPick(core), all = pick.all
        let q = query.trimmingCharacters(in: .whitespaces)
        // Un esame aperto da un collegamento si vede sempre, anche se non è fra i preferiti.
        let now: LabOrder = order == .picked && all.contains(where: { $0.id == open && !pick.starred($0) }) ? .date : order
        let sorted = now == .picked ? (pick.fresh ? [] : pick.chosen) : now == .date ? LabSeries.recent(all) : all
        let shown = q.isEmpty ? sorted : sorted.filter { $0.name.localizedStandardContains(q) }
        HealthPanel(title: "Esami del sangue") {
            if !all.isEmpty { Button("Esporta…") { ask(.labExport) } }
            Button("Aggiungi") { ask(.lab(0, nil)) }
        } content: {
            if all.isEmpty { DeskEmpty(text: "Ancora nessun esame. Scrivi i valori come sono sul referto.", action: (title: "Aggiungi i primi valori", run: { ask(.lab(0, nil)) })) } else {
                DeskSegment(selection: $charts.animation(CraftMotion.animation(.content)), options: [(false, "Elenco"), (true, "Grafici")]).accessibilityLabel("Come vedere gli esami").padding(.bottom, 10)
                if charts { LabTogether(pick: pick) { id in query = ""; withAnimation(CraftMotion.animation(.content)) { charts = false; open = id } }.transition(.opacity) } else {
                DeskSide(spacing: 12) {
                    TextField("Cerca un esame", text: $query).textFieldStyle(DeskFieldStyle()).frame(maxWidth: 280).accessibilityLabel("Cerca un esame")
                    Spacer(minLength: 0)
                    LabFilter(order: Binding(get: { now }, set: { new in order = new; if new == .picked { open = nil } }))
                }.padding(.bottom, 8)
                if shown.isEmpty { Text(L10n.s(now == .picked && pick.fresh ? "Ancora nessun preferito. Tocca la stella accanto a un esame." : "Nessun esame con questo nome.")).deskType(.body).foregroundStyle(t.sub).padding(.vertical, 12) }
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, s in
                    HealthLine(title: s.name, detail: s.rows.count == 1 ? L10n.s("1 valore") : String(localized: "\(s.rows.count) valori"), first: i == 0, lines: 1) {
                        Text(verbatim: HealthDays.short(s.last["date"].str, today: core.today)).deskType(.body).foregroundStyle(t.sub).monospacedDigit().deskLead(110)
                    } trail: {
                        Text(verbatim: LabSeries.written(s.last)).deskType(.body, .semibold).monospacedDigit()
                        Button(L10n.s(open == s.id ? "Chiudi" : "Andamento")) { withAnimation(CraftMotion.animation(.content)) { open = open == s.id ? nil : s.id } }
                            .accessibilityLabel(Text(verbatim: "\(L10n.s(open == s.id ? "Chiudi" : "Andamento")), \(s.name)"))
                        star(s, pick, t)
                    }.id("esame-\(s.id)")
                    if open == s.id { LabValues(series: s, ask: ask, renamed: { open = $0 }).padding(.bottom, 14).transition(.opacity) }
                }
                }
            }
        }
        .onAppear { if open == LabPick.toCharts || open == LabPick.toStarred { open = nil } }
    }
    /// Qui si parte dalle stelle che si vedono: una stella sola accende un preferito solo.
    private func star(_ s: LabSeries, _ pick: LabPick, _ t: CraftTheme) -> some View {
        let on = pick.starred(s), what = L10n.s(on ? "Togli dai preferiti" : "Aggiungi ai preferiti")
        return Button { pick.write(.save([s.id], on: !on), core) } label: { Image(systemName: on ? "star.fill" : "star").foregroundStyle(on ? t.accent(.health) : t.sub) }
            .buttonStyle(.deskIcon).help(what).accessibilityLabel(Text(verbatim: "\(what), \(s.spoken)"))
    }
}

/// Più esami insieme: un grafico per esame, mai due scale nello stesso. Il periodo è uno per tutti. Quali esami, e in che ordine, lo dice la
/// tabella dei preferiti, che è un dato di Salute: la stessa scelta del riquadro. Nelle preferenze i nomi degli esami non ci sono.
struct LabTogether: View {
    let pick: LabPick
    let open: (String) -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var picking = false
    var body: some View {
        let months = LabPrefs.months(core).wrappedValue, from = LabPrefs.from(months, core)
        VStack(alignment: .leading, spacing: 14) {
            DeskSide(spacing: 12) {
                LabChooser(count: pick.chosen.count, open: $picking)
                Spacer(minLength: 0)
                LabPeriod()
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: DeskTouch.least > 0 ? 260 : 340), spacing: 28, alignment: .top)], alignment: .leading, spacing: 24) {
                ForEach(pick.chosen) { s in LabPlot(series: s, months: months, from: from, open: open) }
            }.animation(CraftMotion.animation(.content), value: pick.chosen.map(\.id) + ["\(months)"])
        }
    }
}

struct LabValues: View {
    let series: LabSeries
    let ask: (HealthSheet) -> Void
    let renamed: (String?) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var naming = false
    @State private var name = ""
    @State private var limit = 12
    /// Mesi da mostrare; zero è tutto.
    @State private var months = 0
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), from = months == 0 ? "" : healthDay.string(from: Calendar.current.date(byAdding: .month, value: -months, to: healthDay.date(from: core.today) ?? Date()) ?? Date())
        let seen = series.rows.filter { $0["date"].str >= from }, rows = Array(seen.reversed()), points = LabSeries.points(seen)
        VStack(alignment: .leading, spacing: 10) {
            if series.rows.count > 1 { DeskSegment(selection: $months.animation(CraftMotion.animation(.content)), options: [(6, "6 mesi"), (12, "Un anno"), (0, "Tutto")]).accessibilityLabel("Periodo") }
            if rows.isEmpty { Text("Nessun valore in questo periodo.").deskType(.body).foregroundStyle(t.sub) }
            LabChart(series: series, rows: seen, tint: t.accent(.health)).frame(height: points.isEmpty ? 0 : 190).id(months).transition(.opacity)
            LabOutside(rows: seen)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.prefix(limit).enumerated()), id: \.element.id) { i, r in
                    let say = "\(series.name), \(HealthFmt.long(r["date"].str))"
                    HealthLine(title: LabSeries.written(r), detail: [r["lab"].str, r["document_title"].str, r["note"].str, Self.origin(r)].filter { !$0.isEmpty }.joined(separator: " · "), first: i == 0) {
                        Text(verbatim: HealthFmt.long(r["date"].str)).deskType(.body).foregroundStyle(t.sub).monospacedDigit().deskLead(170)
                    } trail: {
                        if let d = r["document_id"].int, let f = MacHealthFiles.url(core.get("health.documents.get", ["id": d])["file_path"].string) { Button("Referto") { macOpen(f) }.accessibilityLabel(Text("Apri il referto, \(say)")) }
                        Button("Modifica") { ask(.lab(r["id"].int ?? 0, nil)) }.accessibilityLabel(Text("Modifica, \(say)"))
                        Button("Elimina", role: .destructive) { UndoCenter.shared.remove(core, "labs.delete", ["id": r["id"].int ?? 0], name: say) }.accessibilityLabel(Text("Elimina, \(say)"))
                    }
                }
            }
            HealthMoreRows(left: rows.count - limit) { limit += 50 }
            if naming {
                DeskSide(spacing: 10) {
                    TextField("Nome dell’esame", text: $name).textFieldStyle(DeskFieldStyle()).frame(maxWidth: 300).accessibilityLabel("Nome dell’esame").onSubmit(rename)
                    Button("Annulla") { naming = false }.buttonStyle(.deskLink)
                    Button("Rinomina", action: rename).buttonStyle(.desk).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("Se scrivi il nome di un altro esame con la stessa unità, i valori diventano una serie sola. Il nome sul referto resta annotato.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            } else {
                DeskLinks {
                    Button("Aggiungi un valore") { ask(.lab(0, series.id)) }
                    Button("Rinomina…") { name = series.name; naming = true }
                }.buttonStyle(.deskLink)
            }
        }.padding(.top, 4)
    }
    /// Da dove viene il valore: si dice solo dove esiste la lettura con l'IA.
    static func origin(_ r: J) -> String {
        #if WC_REFERTI
        return r["source"].str == "ai" && !r["checked_at"].str.isEmpty ? DocNotice.checked(HealthFmt.short(String(r["checked_at"].str.prefix(10))), corrected: r["corrected"].int == 1) : ""
        #else
        return ""
        #endif
    }
    private func rename() {
        guard core.perform("labs.rename", ["name": series.name, "unit": series.unit, "to": name]) != nil else { return }
        naming = false
        let now = name.split(separator: " ").joined(separator: " ").lowercased()
        renamed(LabSeries.all(core).first { $0.name.lowercased() == now && $0.unit == series.unit }?.id)
    }
}

// MARK: - Scrivere i valori

/// Una riga del modulo.
/// «250.000» può essere migliaia o decimali (in inglese «250,000»): il nucleo non lo indovina, e qui si dice come scriverlo.
struct LabUnclear: View {
    let values: [String]
    static func unclear(_ s: String, english: Bool = !L10n.isItalian) -> Bool { s.filter { !$0.isWhitespace }.range(of: "^[<>≤≥]?=?-?[1-9][0-9]{0,2}[\(english ? "," : ".")][0-9]{3}$", options: .regularExpression) != nil }
    var body: some View {
        if let v = values.first(where: { Self.unclear($0) })?.trimmingCharacters(in: .whitespaces) {
            Text("«\(v)» può voler dire migliaia o decimali. Per vederlo nel grafico scrivi \(v.filter { $0 != "." && $0 != "," }) oppure \(L10n.isItalian ? v.replacingOccurrences(of: ".", with: ",") : v.replacingOccurrences(of: ",", with: ".")).")
                .deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Un valore letto da un documento: «250.000» o «1,105» può essere migliaia o decimali in qualunque lingua sia stampato. Lo dice la persona,
/// guardando l'originale. Nessuna delle due risposte è già scelta, e si può non rispondere: il valore resta com'è scritto, fuori dal grafico.
struct LabAsk: View {
    let name: String, value: String
    /// «thousands», «decimals» o vuoto. È ciò che si salva: non dipende dalla lingua dell'app.
    @Binding var choice: String
    @Environment(\.colorScheme) private var scheme

    static func doubtful(_ s: String) -> Bool { LabUnclear.unclear(s, english: true) || LabUnclear.unclear(s, english: false) }
    /// Le due letture, a parole: «250 mila» e «250 virgola 0».
    static func readings(_ s: String) -> (thousands: String, decimals: String) {
        let t = s.filter { !$0.isWhitespace }, first = t.firstIndex(where: \.isNumber) ?? t.startIndex
        let head = String(t[..<first]), n = t[first...].split(whereSeparator: { $0 == "." || $0 == "," }).map(String.init)
        guard n.count == 2 else { return (s, s) }
        return (n[1] == "000" && n[0] != "1" ? String(localized: "\(head + n[0]) mila") : head + n[0] + n[1],
                String(localized: "\(head + n[0]) virgola \(n[1] == "000" ? "0" : n[1])"))
    }
    var body: some View {
        if Self.doubtful(value) {
            let r = Self.readings(value)
            VStack(alignment: .leading, spacing: 6) {
                Text("Sul documento c’è \(value.trimmingCharacters(in: .whitespaces)). È \(r.thousands) o \(r.decimals)?").deskType(.note).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) { answer("thousands", r.thousands); answer("decimals", r.decimals) }
            }.padding(.bottom, 6)
        }
    }
    private func answer(_ key: String, _ text: String) -> some View {
        let on = choice == key
        return Button { choice = on ? "" : key } label: { Label { Text(verbatim: text) } icon: { Image(systemName: on ? "checkmark.circle.fill" : "circle") } }
            .buttonStyle(.desk).accessibilityLabel(Text(verbatim: "\(name), \(text)")).accessibilityAddTraits(on ? .isSelected : [])
    }
    /// Sotto la tabella, finché manca una risposta.
    static func note(_ open: Bool) -> some View {
        Group { if open { Text("Se non scegli, il valore resta com’è scritto e fuori dal grafico.").deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true) } }
    }
}

struct LabDraft: Identifiable, Equatable {
    let id = UUID()
    var name = ""
    var value = "" { didSet { if value != oldValue { choice = "" } } }
    var unit = "", choice = ""
    var blank: Bool { [name, value].allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }
    var ready: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && !value.trimmingCharacters(in: .whitespaces).isEmpty }
}

struct LabForm: View {
    let id: Int
    /// L'esame da cui si arriva: nome e unità sono già scritti.
    var series: String?
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var rows = [LabDraft()]
    @State private var date = Date()
    @State private var lab = ""
    @State private var document = 0
    @State private var note = ""
    @State private var twins: Int?
    @State private var loaded = false
    @State private var unread = false
    /// Il valore viene da un documento letto dalla tua IA: se si può leggere in due modi si chiede, come nel controllo.
    @State private var copied = false
    @FocusState private var focus: UUID?

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), known = LabSeries.all(core)
        let used = rows.filter { !$0.blank }, ready = !used.isEmpty && used.allSatisfy(\.ready)
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.s(id == 0 ? "Aggiungi valori" : "Modifica il valore")).deskType(.big, .semibold).accessibilityAddTraits(.isHeader)
            if unread { Text(verbatim: CoreStore.unread).deskType(.body, .medium).fixedSize(horizontal: false, vertical: true) }
            DeskForm {
                DatePicker("Data del prelievo", selection: $date, in: ...Date(), displayedComponents: .date).deskRow("Data del prelievo")
                TextField("Laboratorio", text: $lab, prompt: Text("Facoltativo")).deskRow("Laboratorio")
                Picker("Referto", selection: $document) {
                    Text("Nessuno").tag(0)
                    ForEach(core.get("health.documents.list").array) { d in Text(verbatim: "\(d["title"].str) · \(HealthFmt.short(d["date"].str))").tag(d["id"].int ?? 0) }
                }.deskRow("Referto", menu: true)
                if id != 0 { TextField("Nota", text: $note, prompt: Text("")).deskRow("Nota") }
            }
            Text("Scrivi il valore com’è sul referto, anche «<0,5» o «negativo».").deskType(.note).foregroundStyle(t.sub)
            #if os(iOS)
            ForEach($rows) { $r in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("Esame", text: $r.name, prompt: Text("Esame, come sul referto")).textFieldStyle(DeskFieldStyle()).focused($focus, equals: r.id).accessibilityLabel("Esame")
                            .onChange(of: r.name) { _, now in if r.unit.isEmpty, let s = known.filter({ $0.name.lowercased() == now.lowercased() }).only { r.unit = s.unit } }
                        if rows.count > 1 { Button { rows.removeAll { $0.id == r.id } } label: { CraftIcon(name: "x", size: 14) }.buttonStyle(.deskIcon).accessibilityLabel(Text("Togli la riga, \(r.name)")) }
                    }
                    HStack(spacing: 8) {
                        TextField("Valore", text: $r.value, prompt: Text("Valore")).textFieldStyle(DeskFieldStyle()).accessibilityLabel("Valore")
                        TextField("Unità", text: $r.unit, prompt: Text("Unità")).textFieldStyle(DeskFieldStyle()).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityLabel("Unità")
                    }
                    if copied { LabAsk(name: r.name, value: r.value, choice: $r.choice) }
                }.padding(.bottom, 6)
            }
            #else
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow { ForEach(["Esame", "Valore", "Unità"], id: \.self) { Text(L10n.s($0)).deskType(.note).foregroundStyle(t.sub) }; Text("") }
                ForEach($rows) { $r in
                    GridRow {
                        TextField("Esame", text: $r.name, prompt: Text("Come sul referto")).textFieldStyle(DeskFieldStyle()).focused($focus, equals: r.id).accessibilityLabel("Esame")
                            .onChange(of: r.name) { _, now in if r.unit.isEmpty, let s = known.filter({ $0.name.lowercased() == now.lowercased() }).only { r.unit = s.unit } }
                        TextField("Valore", text: $r.value, prompt: Text("")).textFieldStyle(DeskFieldStyle()).frame(width: 130).accessibilityLabel("Valore")
                        TextField("Unità", text: $r.unit, prompt: Text("")).textFieldStyle(DeskFieldStyle()).frame(width: 130).accessibilityLabel("Unità")
                        if rows.count > 1 { Button { rows.removeAll { $0.id == r.id } } label: { CraftIcon(name: "x", size: 14) }.buttonStyle(.deskIcon).accessibilityLabel(Text("Togli la riga, \(r.name)")) } else { Text(verbatim: "") }
                    }
                    if copied { LabAsk(name: r.name, value: r.value, choice: $r.choice).gridCellColumns(4).gridCellUnsizedAxes(.horizontal) }
                }
            }
            #endif
            if copied { LabAsk.note(rows.contains { LabAsk.doubtful($0.value) && $0.choice.isEmpty }) } else { LabUnclear(values: rows.map(\.value)) }
            if let twins, twins > 0 { Text(twins == 1 ? L10n.s("1 valore era già registrato: non è stato scritto due volte.") : String(localized: "\(twins) valori erano già registrati: non sono stati scritti due volte.")).deskType(.note) }
            #if os(iOS)
            if id == 0 { Button("Aggiungi una riga") { let n = LabDraft(); rows.append(n); focus = n.id }.buttonStyle(.deskLink) }
            #endif
            HStack(spacing: 12) {
                if id == 0, DeskTouch.least == 0 { Button("Aggiungi una riga") { let n = LabDraft(); rows.append(n); focus = n.id }.buttonStyle(.deskLink) }
                Spacer()
                Button("Annulla", action: close).deskCancel()
                Button("Salva", action: save).buttonStyle(.deskPrimary).disabled(!ready || unread)
            }
        }
        .deskSheet(width: 720, pad: 24)
        .onAppear(perform: load)
        .deskDraft(rows.map { "\($0.name)|\($0.value)|\($0.unit)|\($0.choice)" } + [healthDay.string(from: date), lab, "\(document)", note])
    }
    private func load() {
        guard !loaded else { return }
        loaded = true
        if id != 0 {
            guard let r = core.opened("labs.list", id: id) else { unread = true; return }
            rows = [LabDraft(name: r["name"].str, value: r["value_text"].str, unit: r["unit"].str)]
            copied = r["source"].str == "ai"
            if copied, LabAsk.doubtful(rows[0].value), let v = r["value"].double { rows[0].choice = abs(v) == Double(rows[0].value.filter(\.isNumber)) ?? .nan ? "thousands" : "decimals" }
            date = healthDay.date(from: r["date"].str) ?? date; lab = r["lab"].str; document = r["document_id"].int ?? 0; note = r["note"].str
        } else if let s = LabSeries.all(core).first(where: { $0.id == series }) { rows = [LabDraft(name: s.name, unit: s.unit)] }
        if DeskTouch.least == 0 { focus = rows[0].id }   // sul telefono la tastiera coprirebbe il modulo appena aperto
    }
    private func save() {
        let day = healthDay.string(from: date), doc: Any = document == 0 ? NSNull() : document
        if id != 0 {
            let r = rows[0]
            var a: [String: Any] = ["id": id, "name": r.name, "value_text": r.value, "unit": r.unit, "date": day, "lab": lab, "document_id": doc, "note": note]
            if copied { a["as"] = r.choice }
            if core.perform("labs.save", a) != nil { close() }
            return
        }
        let items = rows.filter { !$0.blank }.map { r -> [String: Any] in
            ["name": r.name, "value_text": r.value, "unit": r.unit]
        }
        guard let out = core.perform("labs.save_many", ["items": items, "date": day, "lab": lab, "document_id": doc]) else { return }
        let again = out["twins"].array.count
        // I doppioni si dicono: se erano tutti già scritti, il modulo resta aperto a spiegarlo.
        if again == 0 { close() } else { twins = again; rows = [LabDraft()] }
    }
}
private extension Array { var only: Element? { count == 1 ? self[0] : nil } }

// MARK: - Esportare

/// Scelta di esami e periodo, poi un PDF ordinato o un CSV. Il file lo salva e lo consegna la persona: da qui non parte niente.
struct LabExportForm: View {
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var off: Set<String> = []
    @State private var all = true
    @State private var from = Calendar.current.date(byAdding: .year, value: -1, to: Date()) ?? Date()
    @State private var to = Date()
    @State private var who = ""
    @State private var originals = false
    @State private var trouble: String?

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), series = LabExport.pick(LabSeries.all(core), from: all ? nil : healthDay.string(from: from), to: all ? nil : healthDay.string(from: to)), on = series.filter { !off.contains($0.id) }
        VStack(alignment: .leading, spacing: 12) {
            Text("Esporta gli esami").deskType(.big, .semibold).accessibilityAddTraits(.isHeader)
            DeskForm {
                DeskSegment(selection: $all, options: [(true, "Tutto"), (false, "Un periodo")]).deskRow("Periodo", named: false)
                if !all {
                    DatePicker("Dal", selection: $from, in: ...to, displayedComponents: .date).deskRow("Dal")
                    DatePicker("Al", selection: $to, in: from..., displayedComponents: .date).deskRow("Al")
                }
                TextField("Nome sul documento", text: $who, prompt: Text("Facoltativo")).deskRow("Nome sul documento")
                Toggle("Referti originali in coda", isOn: $originals).deskType(.body).frame(minHeight: 36)
            }
            HStack { Text("Quali esami").deskType(.body, .semibold); Spacer(); Button("Tutti") { off = [] }.buttonStyle(.deskLink); Button("Nessuno") { off = Set(series.map(\.id)) }.buttonStyle(.deskLink) }
            if series.isEmpty { Text("Nessun valore in questo periodo.").deskType(.body).foregroundStyle(t.sub) }
            DeskScrollOnMac(high: 180) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), alignment: .leading)], alignment: .leading, spacing: 8) {
                    ForEach(series) { s in
                        Toggle(isOn: Binding(get: { !off.contains(s.id) }, set: { if $0 { off.remove(s.id) } else { off.insert(s.id) } })) { Text(verbatim: "\(s.name) (\(s.rows.count))").deskType(.body).deskName() }.toggleStyle(DeskCheck())
                    }
                }.padding(.vertical, 2)
            }
            if let trouble { Text(verbatim: trouble).deskType(.note) }
            Text("Il documento riporta i valori come li hai scritti, senza interpretarli. Lo salvi tu e lo dai a chi vuoi.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            DeskLinks(spacing: 10) {
                if DeskTouch.least == 0 { Spacer() }
                Button("Annulla", action: close).deskCancel()
                Button("Salva CSV…") { MacExport.save(name: LabExport.name(core.today) + ".csv", text: LabExport.csv(on)) }.disabled(on.isEmpty)
                Button("Salva PDF…") { pdf(on) }.buttonStyle(.deskPrimary).disabled(on.isEmpty)
            }
        }.deskSheet(width: 640, pad: 24)
    }
    private func pdf(_ on: [LabSeries]) {
        guard let d = LabExport.pdf(on, who: who, period: all ? nil : (healthDay.string(from: from), healthDay.string(from: to)), originals: originals ? LabExport.files(on, core) : [], today: core.today) else { trouble = L10n.s("Non riesco a creare il PDF."); return }
        #if os(iOS)
        // Il modulo resta aperto: il pannello di condivisione sta sopra di lui.
        guard PhoneFiles.share(d, name: LabExport.name(core.today) + ".pdf") != nil else { trouble = L10n.s("Non riesco a creare il PDF."); return }
        core.perform("health.access_log.add", ["event": "pdf_exported", "what": L10n.s("Esami del sangue"), "detail": L10n.s("PDF creato")])
        #else
        let p = NSSavePanel(); p.allowedContentTypes = [.pdf]; p.nameFieldStringValue = LabExport.name(core.today) + ".pdf"
        guard p.runModal() == .OK, let u = p.url else { return }
        do { try d.write(to: u, options: .atomic) } catch { trouble = L10n.s("Non riesco a salvare il file in quella cartella."); return }
        core.perform("health.access_log.add", ["event": "pdf_exported", "what": L10n.s("Esami del sangue"), "detail": L10n.s("PDF creato")])
        close()
        #endif
    }
}

@MainActor enum LabExport {
    static let page = CGSize(width: 595, height: 842), margin: CGFloat = 44
    static func name(_ today: String) -> String { L10n.s("Esami del sangue") + " " + today }
    static func pick(_ all: [LabSeries], from: String?, to: String?) -> [LabSeries] {
        all.compactMap { s in
            let r = s.rows.filter { (from == nil || $0["date"].str >= from!) && (to == nil || $0["date"].str <= to!) }
            return r.isEmpty ? nil : LabSeries(J(["key": s.id, "name": s.name, "unit": s.unit, "rows": r.map(\.dict)]))
        }
    }
    static func files(_ on: [LabSeries], _ core: CoreStore) -> [URL] {
        var seen = Set<Int>(), out: [(String, URL)] = []
        for r in on.flatMap(\.rows) { if let d = r["document_id"].int, seen.insert(d).inserted { let j = core.get("health.documents.get", ["id": d]); if let u = MacHealthFiles.url(j["file_path"].string) { out.append((j["date"].str, u)) } } }
        return out.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// Una riga per valore, con il testo del referto. Una cella che un foglio di calcolo prenderebbe per formula diventa testo.
    static func csv(_ on: [LabSeries]) -> String {
        func cell(_ s: String) -> String {
            let risky = s.first.map { "=+-@\t\r".contains($0) } == true && Double(s.replacingOccurrences(of: ",", with: ".")) == nil
            return "\"" + ((risky ? "'" : "") + s).replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let head = ["Esame", "Data", "Valore", "Unità", "Laboratorio", "Referto", "Nota"].map(L10n.s)
        let rows = on.flatMap { s in s.rows.map { r in [s.name, r["date"].str, r["value_text"].str, r["unit"].str, r["lab"].str, r["document_title"].str, r["note"].str] } }
        return "\u{FEFF}" + ([head] + rows).map { $0.map(cell).joined(separator: ";") }.joined(separator: "\r\n") + "\r\n"
    }

    /// Pagine A4 vere: un esame comincia su una pagina nuova solo se non ci sta; una tabella lunga continua, con la sua intestazione.
    static func pdf(_ on: [LabSeries], who: String, period: (String, String)?, originals: [URL], today: String) -> Data? {
        let room = page.height - margin * 2 - 24, first = room - 92
        var pages: [[LabBlock]] = [[]], left = first
        for s in on {
            var rows = Array(s.rows.reversed()), top = true
            while !rows.isEmpty {
                let chart = top && !LabSeries.points(s.rows).isEmpty, head = LabBlock.head(chart, outside: top && !LabSeries.outside(s.rows).isEmpty)
                if left < head + LabBlock.row * CGFloat(min(3, rows.count)) { pages.append([]); left = room; continue }
                let n = min(rows.count, max(1, Int((left - head) / LabBlock.row)))
                let b = LabBlock(series: s, rows: Array(rows.prefix(n)), chart: chart, more: !top); pages[pages.count - 1].append(b)
                left -= head + LabBlock.row * CGFloat(n); rows.removeFirst(n); top = false
            }
        }
        pages.removeAll(where: \.isEmpty)
        let data = NSMutableData(); var box = CGRect(origin: .zero, size: page)
        guard let to = CGDataConsumer(data: data), let c = CGContext(consumer: to, mediaBox: &box, [kCGPDFContextTitle as String: L10n.s("Esami del sangue")] as CFDictionary) else { return nil }
        for (i, blocks) in pages.enumerated() {
            let r = ImageRenderer(content: LabPage(blocks: blocks, first: i == 0, who: who, period: period, today: today, number: i + 1, of: pages.count).frame(width: page.width, height: page.height).environment(\.colorScheme, .light))
            r.render { _, draw in c.beginPDFPage(nil); draw(c); c.endPDFPage() }
        }
        for u in originals { append(u, c) }
        c.closePDF(); return data as Data
    }
    /// L'originale com'è, una pagina per pagina; una foto si adatta al foglio.
    private static func append(_ u: URL, _ c: CGContext) {
        if let d = CGPDFDocument(u as CFURL) {
            for n in 1...max(1, d.numberOfPages) {
                guard let p = d.page(at: n) else { continue }
                // Una pagina girata si raddrizza: il foglio prende le misure di come si legge.
                let r = p.getBoxRect(.cropBox), side = p.rotationAngle % 180 != 0
                var box = CGRect(x: 0, y: 0, width: side ? r.height : r.width, height: side ? r.width : r.height)
                c.beginPage(mediaBox: &box); c.saveGState(); c.concatenate(p.getDrawingTransform(.cropBox, rect: box, rotate: 0, preserveAspectRatio: true)); c.drawPDFPage(p); c.restoreGState(); c.endPage()
            }
        } else if let i = DeskPhoto.pixels(u) {
            var box = CGRect(origin: .zero, size: page)
            let k = min((page.width - 40) / CGFloat(i.width), (page.height - 40) / CGFloat(i.height)), w = CGFloat(i.width) * k, h = CGFloat(i.height) * k
            c.beginPage(mediaBox: &box); c.draw(i, in: CGRect(x: (page.width - w) / 2, y: (page.height - h) / 2, width: w, height: h)); c.endPage()
        }
    }
}

struct LabBlock: Identifiable {
    let id = UUID()
    let series: LabSeries, rows: [J], chart: Bool, more: Bool
    static let row: CGFloat = 19
    static func head(_ chart: Bool, outside: Bool) -> CGFloat { 26 + 20 + 22 + (chart ? 138 : 0) + (outside ? 30 : 0) }
}
private struct LabPage: View {
    let blocks: [LabBlock], first: Bool, who: String, period: (String, String)?, today: String, number: Int, of: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if first {
                Text("Esami del sangue nel tempo").font(.system(size: 20, weight: .semibold))
                Text(verbatim: [who.trimmingCharacters(in: .whitespaces), period.map { String(localized: "dal \(HealthFmt.long($0.0)) al \(HealthFmt.long($0.1))") } ?? "", String(localized: "creato il \(HealthFmt.long(today))")].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 11)).padding(.top, 4)
                Text("Valori trascritti dalla persona, come scritti sui referti. Nessuna interpretazione. Gli intervalli di riferimento sono nei referti originali.").font(.system(size: 10)).foregroundStyle(.black.opacity(0.65)).padding(.top, 4)
                Spacer().frame(height: 18)
            }
            ForEach(blocks) { b in block(b) }
            Spacer(minLength: 0)
            HStack { Text(verbatim: "WellCraft"); Spacer(); Text("Pagina \(number) di \(of)") }.font(.system(size: 9)).foregroundStyle(.black.opacity(0.65))
        }.padding(LabExport.margin).foregroundStyle(.black).background(.white)
    }
    private func block(_ b: LabBlock) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: b.series.name + (b.series.unit.isEmpty ? "" : " (\(LabUnit.shown(b.series.unit)))") + (b.more ? " · " + L10n.s("continua") : "")).font(.system(size: 13, weight: .semibold)).lineLimit(1).frame(height: 26, alignment: .leading)
            if b.chart { LabChart(series: b.series, rows: b.series.rows, tint: .black).frame(height: 130).padding(.bottom, 8) }
            if !b.more, !LabSeries.outside(b.series.rows).isEmpty { LabOutside(rows: b.series.rows).lineLimit(2).frame(height: 30, alignment: .topLeading) }
            line(L10n.s("Data"), L10n.s("Valore"), L10n.s("Laboratorio"), head: true)
            ForEach(b.rows) { r in line(HealthFmt.long(r["date"].str), LabSeries.written(r), [r["lab"].str, r["note"].str, LabValues.origin(r)].filter { !$0.isEmpty }.joined(separator: " · ")) }
            Spacer().frame(height: 22)
        }
    }
    private func line(_ a: String, _ b: String, _ c: String, head: Bool = false) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: a).frame(width: 130, alignment: .leading); Text(verbatim: b).fontWeight(head ? .regular : .semibold).frame(width: 130, alignment: .leading); Text(verbatim: c).frame(maxWidth: .infinity, alignment: .leading)
        }.font(.system(size: 10.5)).monospacedDigit().lineLimit(1).foregroundStyle(.black.opacity(head ? 0.65 : 1)).frame(height: head ? 20 : LabBlock.row)
            .overlay(alignment: .bottom) { Rectangle().fill(.black.opacity(0.12)).frame(height: 0.5) }
    }
}
#endif
