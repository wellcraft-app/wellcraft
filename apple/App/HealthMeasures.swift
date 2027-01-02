#if os(macOS) || !WC_STORE
import SwiftUI
#if canImport(HealthKit) && !WC_STORE
import HealthKit
#endif

// Misure (pressione, glicemia, sonno…), grafico, note, lettura facoltativa da Apple Salute.
// Il sonno è un dato solo, quello del Diario: si legge e si scrive con `sleep.*`. Il peso non è fra le misure di Salute.
// Valori mostrati e datati, mai interpretati: niente intervalli, colori di giudizio o «normale».

// MARK: - Formati dei valori

enum HealthValue {
    /// «78,0» · «121/78» · «7,5».
    static func number(_ m: J, kind: String) -> String {
        let spec = HealthKinds.measure(kind)
        // Mai meno cifre di quelle scritte: 5,6 mmol/L non diventa «6».
        func show(_ v: Double) -> String { let r = pow(10, Double(spec.digits)); return (v * r).rounded() == v * r ? HealthFmt.fixed(v, digits: spec.digits) : Fmt.n(v, digits: 3) }
        let v = show(m["value"].double ?? 0)
        return kind == "pressure" ? v + (m["value2"].double.map { "/" + show($0) } ?? "") : v
    }
    /// 432 → «7 h 12 min».
    static func night(_ minutes: Int) -> String { minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min" }
    /// «78,0 kg».
    static func full(_ m: J, kind: String) -> String { "\(number(m, kind: kind)) \(m["unit"].str.isEmpty ? HealthKinds.measure(kind).unit : m["unit"].str)" }
    static func source(_ m: J) -> String { m["source"].str == "apple_health" ? L10n.s("da Apple Salute") : L10n.s("inserito da te") }
}

// MARK: - Grafico (svg .chart di Salute v6: 333 × 166)

struct HealthChart: View {
    struct Point: Identifiable { let id: Int; let at: Date; let value: Double; let label: String }
    let points: [Point]
    let today: Date
    let unit: String
    let summary: String
    @Environment(\.colorScheme) private var scheme
    /// I testi seguono Dynamic Type fino a 24 pt: oltre, cinque etichette non stanno nella larghezza dello schermo.
    /// I valori si leggono comunque a misura piena nell'elenco sotto.
    @ScaledMetric(relativeTo: .body) private var label: CGFloat = 13

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        let f = min(max(label, 13), 24) / 13
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                let k = g.size.width / 333
                Canvas { ctx, _ in draw(ctx, k, f, p) }.drawnOnce().frame(width: g.size.width, height: Self.height(f) * k)
                    .overlay { ChartProbe(spots: points.map { ChartSpot(x: x($0.at.timeIntervalSince1970, k), y: y($0.value, k, f), text: "\(HealthFmt.shortDM(HealthFmt.iso($0.at))) · \($0.label) \(unit)") }) }
            }.aspectRatio(333.0 / Self.height(f), contentMode: .fit)
                .accessibilityElement().accessibilityLabel(L10n.s(summary))
            Text(L10n.s(points.count > 1 ? String(localized: "Valori in \(unit). Scala adattata: non parte da zero.") : String(localized: "Valore in \(unit)."))).healthFont(13).foregroundStyle(p.sub)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(.horizontal, 17).padding(.top, 6).padding(.bottom, 14)
    }

    // Quote del disegno, in unità del design; `f` è quanto crescono i testi (1 = misura normale).
    private static func top(_ f: CGFloat) -> CGFloat { 4 + 40 * f }
    private static func axis(_ f: CGFloat) -> CGFloat { top(f) + 64 + 28 * f }
    private static func height(_ f: CGFloat) -> CGFloat { axis(f) + 30 * f }

    private func x(_ t: TimeInterval, _ k: CGFloat) -> CGFloat {
        let t0 = points.first!.at.timeIntervalSince1970, tEnd = max(points.last!.at.timeIntervalSince1970, today.timeIntervalSince1970)
        return (tEnd > t0 ? 34 + (t - t0) / (tEnd - t0) * 264 : 166) * k
    }
    private func y(_ v: Double, _ k: CGFloat, _ f: CGFloat) -> CGFloat {
        let vmin = points.map(\.value).min()!, vmax = points.map(\.value).max()!, top = Self.top(f)
        return (vmax > vmin ? top + (vmax - v) / (vmax - vmin) * 64 : top + 32) * k
    }
    private func draw(_ ctx: GraphicsContext, _ k: CGFloat, _ f: CGFloat, _ p: HealthPalette) {
        guard !points.isEmpty else { return }
        let axisY = Self.axis(f) * k
        func x(_ t: TimeInterval) -> CGFloat { self.x(t, k) }
        func y(_ v: Double) -> CGFloat { self.y(v, k, f) }
        // Mai sotto i 13 punti, anche sugli schermi stretti.
        let font = Font.system(size: 13 * f * max(k, 1))
        func text(_ s: String, _ c: Color, _ pt: CGPoint, weight: Font.Weight = .regular) {
            let t = ctx.resolve(Text(L10n.s(s)).font(font.weight(weight)).foregroundColor(c))
            let half = t.measure(in: CGSize(width: 333 * k, height: 100)).width / 2
            ctx.draw(t, at: CGPoint(x: min(max(pt.x, half), 333 * k - half), y: pt.y), anchor: .center)
        }
        // asse
        var axis = Path(); axis.move(to: CGPoint(x: 10 * k, y: axisY)); axis.addLine(to: CGPoint(x: 323 * k, y: axisY))
        ctx.stroke(axis, with: .color(p.edge), lineWidth: 1)
        // Oggi
        // Con un valore di oggi la riga ci passa sopra: a mezzanotte starebbe prima del valore e ne taglierebbe la scritta.
        let last = points.last!.at, now = Calendar.current.isDate(last, inSameDayAs: today) ? max(last, today) : today
        let tx = x(now.timeIntervalSince1970)
        var mark = Path(); mark.move(to: CGPoint(x: tx, y: (4 + 20 * f) * k)); mark.addLine(to: CGPoint(x: tx, y: axisY))
        ctx.stroke(mark, with: .color(p.ink), lineWidth: 2 * k)
        let pillW = 48 * f * k, pillX = min(max(tx - pillW / 2, 0), 333 * k - pillW)
        ctx.fill(Path(roundedRect: CGRect(x: pillX, y: 4 * k, width: pillW, height: 21 * f * k), cornerRadius: 7 * k), with: .color(p.ink))
        text("Oggi", p.surface, CGPoint(x: pillX + pillW / 2, y: (4 + 10.5 * f) * k), weight: .medium)
        // linea
        var line = Path()
        for (i, pt) in points.enumerated() {
            let c = CGPoint(x: x(pt.at.timeIntervalSince1970), y: y(pt.value))
            if i == 0 { line.move(to: c) } else { line.addLine(to: c) }
        }
        if points.count > 1 { ctx.stroke(line, with: .color(p.ink), style: StrokeStyle(lineWidth: 1.8 * k, lineCap: .round, lineJoin: .round)) }
        // punti, valori e date: con i testi ingranditi si saltano le etichette che si toccherebbero, mai l'ultima.
        var lastDateX: CGFloat = -100, lastLabelX: CGFloat = -100
        let endX = x(points.last!.at.timeIntervalSince1970)
        for (i, pt) in points.enumerated() {
            let c = CGPoint(x: x(pt.at.timeIntervalSince1970), y: y(pt.value))
            let dot = Path(ellipseIn: CGRect(x: c.x - 4.5 * k, y: c.y - 4.5 * k, width: 9 * k, height: 9 * k))
            ctx.fill(dot, with: .color(p.surface)); ctx.stroke(dot, with: .color(p.ink), lineWidth: 1.8 * k)
            let isLast = i == points.count - 1 && points.count > 1
            let room = 58 * f * k
            if f <= 1.15 || isLast || (c.x - lastLabelX >= room && endX - c.x >= room) {
                text(pt.label, p.ink, CGPoint(x: isLast ? c.x - 27 * f * k : c.x, y: isLast ? c.y + 17 * f * k : c.y - 16 * f * k))
                lastLabelX = c.x
            }
            if i == points.count - 1 || (c.x - lastDateX >= 46 * f * k && (f <= 1.15 || endX - c.x >= 46 * f * k)) {
                text(HealthFmt.shortDM(HealthFmt.iso(pt.at)), p.sub, CGPoint(x: c.x, y: axisY + 11 * f * k))
                lastDateX = c.x
            }
        }
    }
}

// MARK: - s6 Misure

struct HealthMeasuresScreen: View {
    let kind: String?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var selected: String?
    @State private var limit = 20
    @State private var importing = false
    @State private var importMessage: String?

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        let asked = selected ?? kind ?? ""
        let spec = HealthKinds.listed.first { $0.id == asked } ?? HealthKinds.listed[0], sel = spec.id
        let nights = sel == "sleep"
        let all = nights ? core.get("sleep.list", ["limit": 1000]).array : core.get("health.measurements.list", ["kind": sel]).array
        HealthPage(title: "Misure", trailingIcon: "plus", trailingAction: { router.show("s6a:\(sel)") }) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(HealthKinds.listed) { m in
                        HealthChip(title: m.label, on: m.id == sel, hugs: true) { selected = m.id; limit = 20 }
                    }
                }.padding(.vertical, 6)
            }.scrollClipDisabled().padding(.top, -2)
            HealthCard {
                if let latest = all.first {
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: text(latest, sel)).healthFont(38, .semibold).tracking(-1.5).fixedSize(horizontal: false, vertical: true)
                            Text(verbatim: when(latest, nights)).healthFont(13).foregroundStyle(p.sub).fixedSize(horizontal: false, vertical: true)
                        }.padding(.horizontal, 17).padding(.top, 15)
                        HealthChart(points: points(all, sel), today: HealthFmt.date(core.today) ?? Date(), unit: nights ? L10n.s("ore") : unit(latest, spec), summary: summary(all, spec))
                    }
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Nessun valore").healthFont(24, .semibold).tracking(-0.8)
                        HealthCTA(title: "Registra la prima misura", icon: "plus", top: 14) { router.show("s6a:\(sel)") }
                    }.padding(.horizontal, 17).padding(.vertical, 15)
                }
            }
            if !all.isEmpty {
                HealthCard {
                    VStack(spacing: 0) {
                        HealthCardHead(title: "Tutti i valori", count: "\(all.count)")
                        HealthRows {
                            ForEach(Array(all.prefix(limit)), id: \.rowKey) { m in
                                HealthRow(title: text(m, sel), sub: when(m, nights), trailing: .chevron) { router.show(nights ? "s6s:\(m["date"].str)" : "s6e:\(m["id"].int ?? 0)") }
                                    .rowSwipe(delete: nights && m["source"].str == "health" ? nil : { remove(m, spec, night: nights) })
                            }
                            if all.count > limit { HealthRow(title: String(localized: "Mostra ancora (\(all.count - limit))"), trailing: .none, emphasis: true) { limit += 50 } }
                        }
                    }
                }
            }
            appleHealth(p)
        }
    }

    private func remove(_ m: J, _ spec: HealthKinds.Measure, night: Bool) {
        let undo = UndoCenter.shared, name = L10n.s(spec.label)
        guard night else { undo.remove(core, "health.measurements.delete", ["id": m["id"].int ?? 0], name: name); return }
        // Il sonno non passa dal cestino: si riscrive uguale.
        _ = SleepTimes.remove(core, m["date"].str, name: name)
    }
    private func text(_ m: J, _ kind: String) -> String { kind == "sleep" ? HealthValue.night(m["minutes"].int ?? 0) : HealthValue.full(m, kind: kind) }
    private func when(_ m: J, _ night: Bool) -> String {
        if night { return String(localized: "Notte finita il \(HealthFmt.year(m["date"].str) == HealthFmt.year(core.today) ? HealthFmt.dayMonth(m["date"].string) : HealthFmt.long(m["date"].string))") }
        return [HealthFmt.stamp(m["at"].str, today: core.today), HealthValue.source(m), m["note"].str].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    private func unit(_ m: J, _ spec: HealthKinds.Measure) -> String { m["unit"].str.isEmpty ? spec.unit : m["unit"].str }

    /// Gli ultimi cinque, nell'unità del più recente: valori in unità diverse non stanno sulla stessa scala.
    private func recent(_ all: [J]) -> [J] { all.prefix(5).filter { $0["unit"].str == all[0]["unit"].str }.reversed() }
    private func points(_ all: [J], _ kind: String) -> [HealthChart.Point] {
        recent(all).enumerated().compactMap { i, m in
            guard let d = HealthFmt.date(m[kind == "sleep" ? "date" : "at"].string) else { return nil }
            if kind == "sleep" { let n = m["minutes"].int ?? 0; return .init(id: i, at: d, value: Double(n) / 60, label: "\(n / 60):" + String(format: "%02d", n % 60)) }
            return m["value"].double.map { .init(id: i, at: d, value: $0, label: HealthValue.number(m, kind: kind)) }
        }
    }
    private func summary(_ all: [J], _ spec: HealthKinds.Measure) -> String {
        L10n.s(spec.label) + ": " + recent(all).map { "\(text($0, spec.id)), \(HealthFmt.dayMonth($0[spec.id == "sleep" ? "date" : "at"].string))" }.joined(separator: "; ")
    }

    @ViewBuilder private func appleHealth(_ p: HealthPalette) -> some View {
        #if canImport(HealthKit) && os(iOS) && !WC_STORE
        if HealthKitBridge.available {
            HealthCard {
                HealthRows {
                    HealthRow(icon: "health", title: "Leggi da Apple Salute",
                              sub: importMessage ?? L10n.s("Scegli tu cosa leggere: peso, pressione, frequenza, glicemia, temperatura, saturazione."),
                              trailing: importing ? .view(AnyView(ProgressView())) : .chevron) { importFromHealth() }
                }
            }
            if importMessage != nil, importMessage?.contains("manca") == true || importMessage?.contains(L10n.s("Non")) == true {
                HealthFoot(text: "Puoi sempre inserire i valori a mano con il pulsante +.")
            }
        }
        #endif
    }

    private func importFromHealth() {
        #if canImport(HealthKit) && os(iOS) && !WC_STORE
        guard !importing else { return }
        importing = true; importMessage = nil
        Task {
            let r = await HealthKitBridge.importRecent(core)
            importing = false
            switch r {
            case .success(let r):
                let n = r.added
                importMessage = [n == 0 ? L10n.s("Nessun valore nuovo in Apple Salute.") : String(localized: "Aggiunti \(n) \(n == 1 ? "valore" : L10n.s("valori")) da Apple Salute."),
                                 r.refused == 0 ? nil : r.refused == 1 ? L10n.s("Un valore non era valido e non è entrato.") : String(localized: "\(r.refused) valori non erano validi e non sono entrati."),
                                 r.capped ? L10n.s("Di ogni misura si leggono i 100 valori più recenti.") : nil,
                                 r.missed ? L10n.s("Alcune misure non si sono lette: riprova.") : nil].compactMap { $0 }.joined(separator: " ")
            case .failure(let e): importMessage = e.message
            }
        }
        #endif
    }
}

// MARK: - Apple Salute (facoltativo, solo iPhone)

#if canImport(HealthKit) && os(iOS) && !WC_STORE
/// Lettura da Apple Salute dietro un'interfaccia sostituibile. Senza il permesso o senza l'entitlement HealthKit
/// restituisce un errore leggibile e l'app continua con l'inserimento manuale.
@MainActor
enum HealthKitBridge {
    struct Failure: Error { let message: String }
    /// `refused`: valori non validi, saltati. `capped`: di una misura ce n'erano più di quante se ne leggono. `missed`: una lettura non è riuscita.
    struct Report { var added = 0, refused = 0, capped = false, missed = false }
    private static let limit = 100
    /// I fusi da cui questo telefono ha già importato, con quello di adesso.
    private static func zones() -> [String] {
        let now = TimeZone.current.identifier, was = UserDefaults.standard.stringArray(forKey: "health.import.zones") ?? []
        if !was.contains(now) { UserDefaults.standard.set(was + [now], forKey: "health.import.zones") }
        return was.filter { $0 != now }
    }
    static var available: Bool { HKHealthStore.isHealthDataAvailable() }
    private static let store = HKHealthStore()

    static func importRecent(_ core: CoreStore) async -> Result<Report, Failure> {
        guard available else { return .failure(Failure(message: "Apple Salute non è disponibile su questo dispositivo.")) }
        let types: Set<HKObjectType> = [HKQuantityType(.bodyMass), HKQuantityType(.heartRate), HKQuantityType(.bloodGlucose), HKQuantityType(.bodyTemperature),
                                        HKQuantityType(.oxygenSaturation), HKCorrelationType(.bloodPressure), HKQuantityType(.bloodPressureSystolic), HKQuantityType(.bloodPressureDiastolic)]
        do {
            try await store.requestAuthorization(toShare: [], read: types)
        } catch {
            return .failure(Failure(message: "Non posso leggere da Apple Salute: manca il permesso di sistema per questa versione dell'app. Inserisci i valori a mano."))
        }
        let since = Calendar.current.date(byAdding: .day, value: -60, to: Date()) ?? Date()
        var items: [[String: Any]] = []
        var report = Report()
        let zones = Self.zones()
        func read(_ type: HKSampleType) async -> [HKSample] {
            guard let list = await samples(type, since) else { report.missed = true; return [] }
            report.capped = report.capped || list.count > limit
            return Array(list.prefix(limit))
        }
        func add(_ kind: String, _ v: Double, _ v2: Double? = nil, _ at: Date) {
            var d: [String: Any] = ["kind": kind, "value": v, "at": HealthFmt.iso(at)]
            if let v2 { d["value2"] = v2 }
            if !zones.isEmpty { d["same_at"] = HealthFmt.iso(at, in: zones) }
            items.append(d)
        }
        let specs: [(HKQuantityTypeIdentifier, String, HKUnit)] = [
            (.bodyMass, "weight", .gramUnit(with: .kilo)), (.heartRate, "heart_rate", HKUnit.count().unitDivided(by: .minute())),
            (.bloodGlucose, "glucose", HKUnit(from: "mg/dL")), (.bodyTemperature, "temperature", .degreeCelsius()), (.oxygenSaturation, "spo2", .percent())]
        for (id, kind, unit) in specs {
            for s in await read(HKQuantityType(id)) as? [HKQuantitySample] ?? [] {
                var v = s.quantity.doubleValue(for: unit)
                if kind == "spo2" { v *= 100 }
                if kind == "weight" || kind == "temperature" { v = (v * 10).rounded() / 10 }
                add(kind, v.rounded() == v ? v : (v * 10).rounded() / 10, nil, s.startDate)
            }
        }
        for s in await read(HKCorrelationType(.bloodPressure)) as? [HKCorrelation] ?? [] {
            let sys = (s.objects(for: HKQuantityType(.bloodPressureSystolic)).first as? HKQuantitySample)?.quantity.doubleValue(for: .millimeterOfMercury())
            let dia = (s.objects(for: HKQuantityType(.bloodPressureDiastolic)).first as? HKQuantitySample)?.quantity.doubleValue(for: .millimeterOfMercury())
            if let sys, let dia { add("pressure", sys.rounded(), dia.rounded(), s.startDate) }
        }
        guard !items.isEmpty else {
            return report.missed ? .failure(Failure(message: L10n.s("Apple Salute non ha risposto: riprova."))) : .success(report)
        }
        do {
            let r = try core.run("health.measurements.import", ["items": items])
            report.added = r["added"].int ?? 0; report.refused = r["refused"].int ?? 0
            return .success(report)
        }
        catch let e as CoreFailure { return .failure(Failure(message: e.message)) }
        catch { return .failure(Failure(message: "Non sono riuscito a salvare i valori.")) }
    }

    /// `nil` se la lettura non riesce. Uno in più del limite, per sapere se ce n'erano altri.
    private static func samples(_ type: HKSampleType, _ since: Date) async -> [HKSample]? {
        await withCheckedContinuation { cont in
            let pred = HKQuery.predicateForSamples(withStart: since, end: nil)
            store.execute(HKSampleQuery(sampleType: type, predicate: pred, limit: limit + 1, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]) { _, r, _ in
                cont.resume(returning: r)
            })
        }
    }
}
#endif

// MARK: - s6a / s6e / s6s Misura e notte (nuova e modifica)

struct HealthMeasureFormScreen: View {
    let routeID: String
    let kind: String
    let measurementID: Int?
    /// La notte da correggere, con il giorno del risveglio.
    var night: String?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    /// I valori com'erano, con tutte le cifre.
    @State private var was: (Double?, Double?) = (nil, nil)
    @State private var loaded = false
    @State private var unread = false
    /// La notte com'era, con i suoi orari.
    @State private var slept = J(nil)
    @State private var type = "pressure"
    @State private var value = ""
    @State private var value2 = ""
    @State private var date = Date()
    @State private var note = ""
    @State private var unit = ""
    @State private var source = "manual"
    @State private var error: String?

    private var isNew: Bool { measurementID == nil && night == nil }
    private var day: String { night ?? HealthFmt.day(date) }
    /// La notte che si cambia: quella aperta, o quella che nel giorno scelto c'è già. Anche così gli orari restano, se tornano.
    private var old: J { isNew ? JournalCheckin.sleep(core, day) : slept }
    private var sleep: Bool { type == "sleep" }
    /// Per il sonno: ore e minuti, uno dei due può mancare.
    private var minutes: Int? {
        func part(_ s: String) -> Int? { let x = s.trimmingCharacters(in: .whitespaces); return x.isEmpty ? 0 : Int(x) }
        guard let h = part(value), let m = part(value2), (0...24).contains(h), (0...59).contains(m), (1...1440).contains(h * 60 + m) else { return nil }
        return h * 60 + m
    }
    private var ready: Bool { sleep ? minutes != nil : !HealthNumberAsk.open(value, was.0) && !(type == "pressure" && HealthNumberAsk.open(value2, was.1)) && parse(value) != nil && (type != "pressure" || parse(value2) != nil) }
    private var stored: J { night.map { core.get("sleep.list", ["from": $0, "to": $0])[0] } ?? J(nil) }

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        let spec = HealthKinds.measure(type)
        HealthSheetHost(routeID, parent: { HealthMeasuresScreen(kind: type) }) {
            HealthSheetBody(title: isNew ? L10n.s("Nuova misura") : L10n.s("Modifica misura"), onClose: { healthClose(router) }) {
                HealthCard {
                    HealthRows {
                        HealthField(label: "Tipo") {
                            if isNew {
                                Menu {
                                    ForEach(HealthKinds.listed) { m in Button(L10n.s(m.label)) { if type != m.id { type = m.id; value = ""; value2 = "" } } }
                                } label: {
                                    HStack(spacing: 6) { Text(L10n.s(spec.label)); CraftIcon(name: "down", size: 14) }.foregroundStyle(p.ink).frame(minHeight: 44).contentShape(Rectangle())
                                }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                            } else { Text(L10n.s(spec.label)) }
                        }
                        if sleep { nightFields(p) } else { valueFields(spec, p) }
                    }
                }
                if sleep, isNew, let m = old["minutes"].int {
                    // Una notte è una riga sola: scrivere di nuovo la stessa la cambia, e va detto prima.
                    caption(String(localized: "Per questa notte c’è già \(HealthValue.night(m)). Se salvi, il valore nuovo prende il suo posto."), p.sub)
                }
                if let error { caption(L10n.s(error), p.danger) }
                if unread { Text(verbatim: CoreStore.unread).healthFont(13).foregroundStyle(HealthPalette(dark: scheme == .dark).danger).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 6) }
                if sleep, SleepTimes.lost(old, minutes) { caption(SleepTimes.note, HealthPalette(dark: scheme == .dark).sub) }
                HealthCTA(title: "Salva", enabled: ready && !unread, top: 2) { save() }
                // Una notte scritta fra le misure di Salute prima del Diario si può correggere, non togliere: `sleep.delete` non la tocca.
                if measurementID != nil || (night != nil && stored["source"].str != "health") { HealthCTA(title: "Elimina misura", kind: .danger, top: 0) { remove() } }
                AIHealthMark(tbl: "measurements", id: measurementID)
                if sleep { HealthFoot(text: "È lo stesso sonno che vedi nel Diario.") }
            }
        }.onAppear { load() }.leaveAsks([type, value, value2, "\(date)", note])
    }

    @ViewBuilder private func nightFields(_ p: HealthPalette) -> some View {
        number("Ore", $value, "h", p)
        number("Minuti", $value2, "min", p)
        HealthField(label: "Giorno del risveglio") {
            if isNew { HealthDateValue(date: $date, display: HealthFmt.weekdayShort(HealthFmt.day(date)), until: Date()) }
            else { Text(verbatim: HealthFmt.long(night)) }
        }
    }
    @ViewBuilder private func valueFields(_ spec: HealthKinds.Measure, _ p: HealthPalette) -> some View {
        let u = isNew || unit.isEmpty ? spec.unit : unit
        number(type == "pressure" ? "Massima" : "Valore", $value, u, p)
        HealthNumberAsk(text: $value, was: was.0)
        if type == "pressure" { number("Minima", $value2, u, p); HealthNumberAsk(text: $value2, was: was.1) }
        HealthField(label: "Data e ora") {
            HealthDateValue(date: $date, display: "\(HealthFmt.short(HealthFmt.day(date))), \(HealthFmt.time(HealthFmt.iso(date)))", components: [.date, .hourAndMinute], until: max(date, Date()))
        }
        HealthField(label: "Nota") { HealthTextValue(placeholder: "Facoltativa", text: $note) }
    }
    private func number(_ label: String, _ text: Binding<String>, _ unit: String, _ p: HealthPalette) -> some View {
        HealthField(label: label) {
            HStack(spacing: 6) {
                HealthTextValue(placeholder: "", text: text, keyboardNumber: true).accessibilityLabel(Text(verbatim: "\(L10n.s(label)), \(unit)"))
                Text(verbatim: unit).foregroundStyle(p.sub).accessibilityHidden(true)
            }
        }
    }
    private func caption(_ s: String, _ c: Color) -> some View {
        Text(verbatim: s).healthFont(13).foregroundStyle(c).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 6)
    }

    /// Accetta virgola e punto.
    private func parse(_ t: String, _ was: Double? = nil) -> Double? {
        Fmt.read(t, was: was, digits: 3).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        type = HealthKinds.listed.contains { $0.id == kind } ? kind : HealthKinds.listed[0].id
        date = min(HealthFmt.date("\(core.today)T\(core.nowTime):00") ?? Date(), Date())
        if night != nil {
            guard let m = stored["minutes"].int else { type = "sleep"; unread = true; return }
            slept = stored
            type = "sleep"; value = "\(m / 60)"; value2 = "\(m % 60)"
        } else if let id = measurementID {
            guard let m = core.opened("health.measurements.list", id: id) else { unread = true; return }
            type = m["kind"].str; unit = m["unit"].str; note = m["note"].str; source = m["source"].str
            was = (m["value"].double, m["value2"].double)
            value = m["value"].double.map { Fmt.typed($0, digits: 3) } ?? ""; value2 = m["value2"].double.map { Fmt.typed($0, digits: 3) } ?? ""
            date = HealthFmt.date(m["at"].string) ?? date
        }
    }

    private func save() {
        guard ready else { return }
        var cmd = "sleep.save", args: [String: Any] = [:]
        if sleep {
            var night = old
            if isNew { do { guard let n = try SleepTimes.now(core, day, seen: old) else { return }; night = n } catch { self.error = error.localizedDescription; return } }
            args = SleepTimes.args(day, minutes ?? 0, old: night)
        } else {
            cmd = "health.measurements.save"
            args = ["kind": type, "value": parse(value, was.0) ?? 0, "unit": isNew || unit.isEmpty ? HealthKinds.measure(type).unit : unit, "at": HealthFmt.iso(date), "source": source.isEmpty ? "manual" : source, "note": note]
            if type == "pressure", let low = parse(value2, was.1) { args["value2"] = low }
            if let id = measurementID { args["id"] = id }
        }
        if let m = core.healthTry(cmd, args) { error = m } else { healthClose(router) }
    }
    private func remove() {
        let undo = UndoCenter.shared, name = L10n.s(HealthKinds.measure(type).label)
        if let night {
            guard SleepTimes.remove(core, night, name: name) else { return }
        } else if let id = measurementID { guard undo.remove(core, "health.measurements.delete", ["id": id], name: name) else { return } }
        healthClose(router)
    }
}

// MARK: - s6n / s6m Nota

struct HealthNoteFormScreen: View {
    let routeID: String
    let noteID: Int?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var loaded = false
    @State private var unread = false
    @State private var text = ""
    @State private var date = Date()
    @State private var error: String?

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        HealthSheetHost(routeID, parent: { HealthView() }) {
            HealthSheetBody(title: noteID == nil ? L10n.s("Nuova nota") : L10n.s("Modifica nota"), onClose: { healthClose(router) }) {
                HealthCard {
                    VStack(spacing: 0) {
                        HealthRows { HealthField(label: "Data") { HealthDateValue(date: $date, display: HealthFmt.long(HealthFmt.day(date)), components: [.date]) } }
                        Rectangle().fill(p.rule).frame(height: 1).padding(.horizontal, 15)
                        TextField("Cosa vuoi annotare?", text: $text, axis: .vertical).lineLimit(3...12).healthFont(15).padding(16).textFieldStyle(.plain)
                    }
                }
                if let error { Text(L10n.s(error)).healthFont(13).foregroundStyle(p.danger).padding(.horizontal, 6) }
                if unread { Text(verbatim: CoreStore.unread).healthFont(13).foregroundStyle(HealthPalette(dark: scheme == .dark).danger).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 6) }
                HealthCTA(title: "Salva", enabled: !unread && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, top: 2) { save() }
                if noteID != nil { HealthCTA(title: "Elimina nota", kind: .danger, top: 0) { remove() } }
                AIHealthMark(tbl: "journal", id: noteID)
                HealthFoot(text: "Agli altri tuoi dispositivi arriva solo se hai acceso la sincronizzazione di Salute.", icon: "lock")
            }
        }.onAppear { load() }.leaveAsks([text, "\(date)"])
    }

    private func remove() {
        if let id = noteID, UndoCenter.shared.remove(core, "health.journal.delete", ["id": id], name: L10n.s("Nota")) { healthClose(router) }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let id = noteID {
            guard let n = core.opened("health.journal.list", id: id) else { unread = true; return }
            text = n["text"].str; date = HealthFmt.date(n["at"].string) ?? Date()
        } else { date = HealthFmt.date(String(localized: "\(core.today)T\(core.nowTime):00")) ?? Date() }
    }

    private func save() {
        var args: [String: Any] = ["text": text, "at": HealthFmt.iso(date)]
        if let id = noteID { args["id"] = id }
        do { try core.run("health.journal.save", args); healthClose(router) }
        catch let e as CoreFailure { error = e.message } catch { self.error = error.localizedDescription }
    }
}
#endif
