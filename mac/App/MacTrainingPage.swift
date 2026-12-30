import SwiftUI

/// Panoramica di Allenamento: un riquadro per ogni parte accesa, con lo stesso schema (che cosa viene dopo, come va, il comando,
/// «Apri» e il grafico delle ultime settimane), poi la settimana. Il resto sta nel cruscotto di ogni parte. Carichi, settimane e sequenza li decide il nucleo.
struct MacTrainingPage: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @State private var logging: Log?

    private struct Log: Identifiable { let area: TrainArea; var id: String { area.id } }

    /// La bacheca di ogni scheda. La Panoramica tiene il nome di prima, le altre ne hanno uno loro.
    static func board(_ v: MacView) -> String { TrainArea.of(v).map { "\(CraftArea.training.rawValue).\($0.rawValue)" } ?? CraftArea.training.rawValue }
    static let board = CraftArea.training.rawValue
    static func widgets(_ core: CoreStore) -> [DeskWidget] {
        TrainAreas.active(core).map { DeskWidget("parte-\($0.rawValue)", .small) } + [DeskWidget("settimana", .small, .full, start: .full)]
    }
    static func name(_ id: String) -> String {
        if let a = TrainArea.allCases.first(where: { "parte-\($0.rawValue)" == id }) { return L10n.s(a.title) }
        return L10n.s("Settimana e costanza")
    }
    /// Quante settimane si guardano nei grafici.
    static let weeks = 12

    var body: some View {
        let week = core.get("training.history.week", ["date": core.today]), start = week["from"].str
        let from = MacFmt.shift(start, days: -7 * (Self.weeks - 1)), all = core.get("training.history.brief", ["from": from]).array
        DeskBoardPage(area: .training, title: "Allenamento", place: .training, widgets: Self.widgets(core), name: Self.name, choices: AnyView(TrainChoicesPanel()), most: 2, trail: { TrainMore().deskStay("altro") }) { id, cell in
            switch id {
            case "settimana": TrainWeekTile(week: week, all: all, cell: cell).deskSnug()
            default:
                if let a = TrainArea.allCases.first(where: { "parte-\($0.rawValue)" == id }) {
                    TrainAreaTile(area: a, rows: TrainAreas.rows(all, a, core), from: from, start: start, week: week, cell: cell, log: { logging = Log(area: a) })
                        .deskUnfold(item: Binding(get: { logging?.area == a ? logging : nil }, set: { logging = $0 }), title: a.title, bare: true) { MacCardioSheet(area: $0.area) }.deskSnug()
                }
            }
        }
    }

    // MARK: - Letture comuni

    static func lines(_ preview: J, _ core: CoreStore) -> [TrainingLine] {
        preview["exercises"].array.enumerated().map { i, e in
            TrainingLine(position: i, exercise: e, last: core.get("training.exercises.sessions", ["id": e["exercise_id"].int ?? 0]).array.last { !$0["imported"].bool } ?? J(nil))
        }
    }
    static func when(_ day: String, today: String) -> String {
        let ago = MacFmt.daysBetween(String(day.prefix(10)), today)
        if ago == 0 { return L10n.s("oggi") }
        return (1..<7).contains(ago) ? weekday(day) : Fmt.date(day, .short)
    }
    static func weekday(_ day: String) -> String { CoreStore.dayFormatter.date(from: String(day.prefix(10))).map { Fmt.italian("EEEE").string(from: $0) } ?? Fmt.date(day, .short) }
}

/// «Altro»: ciò che non ha un riquadro, uguale in tutte le schede.
struct TrainMore: View {
    @EnvironmentObject private var nav: MacNavigator
    #if os(iOS)
    @EnvironmentObject private var router: CraftRouter
    /// In Forza c'è anche il catalogo: accanto a «Schede» non ci starebbe.
    var strength = false
    var body: some View {
        Menu {
            if strength { Button("Esercizi") { nav.show(.trainLibrary) } }
            Button("Misure del corpo") { nav.show(.trainMeasures) }
            Button("Totali importati") { nav.show(.trainTotals) }
            Button("Documenti") { nav.show(.trainDocs) }
            Divider()
            Button("Corsa con GPS e piano") { router.open("corsa", area: .training) }
            Button("Le mie palestre") { router.show("palestre", area: .training) }
            Button("Cruscotto") { router.open("cruscotto", area: .training) }
            Button("Scorciatoie") { router.show("scorciatoie", area: .training) }
        } label: { DeskOther() }.accessibilityLabel("Altro")
    }
    #else
    var body: some View { Menu("Altro") { Button("Misure del corpo") { nav.show(.trainMeasures) }; Button("Totali importati") { nav.show(.trainTotals) }; Button("Documenti") { nav.show(.trainDocs) } } }
    #endif
}

/// La settimana di un'attività, contata da `from`.
func trainWeek(_ a: J, from: String) -> Int { MacFmt.daysBetween(from, String(a["started_at"].str.prefix(10))) / 7 }

// MARK: - Una parte

struct TrainAreaTile: View {
    let area: TrainArea
    /// Le attività della parte nelle ultime settimane, dalla più recente.
    let rows: [J]
    let from: String, start: String
    let week: J
    let cell: DeskCell
    let log: () -> Void
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme

    private struct Facts { var name: String, detail = "", trend: String, button: String, spoken: String, run: () -> Void }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), f = facts, wide = cell.inside > 520
        DeskTile(icon: area.icon, title: L10n.s(area.title), area: .training, action: ("Apri", "\(L10n.s("Apri")) \(L10n.s(area.title))", { nav.show(area.view) })) {
            // Il grafico c'è appena c'è un'attività (sul Mac sempre): a fianco del testo, o sotto dove è stretto.
            HStack(alignment: .bottom, spacing: 28) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(f.name).deskType(wide ? .big : .head, .semibold).tracking(-0.4).lineLimit(2).fixedSize(horizontal: false, vertical: true).help(f.name)
                    if !f.detail.isEmpty { Text(f.detail).deskType(.note).foregroundStyle(t.sub).monospacedDigit().deskName().help(f.detail) }
                    Text(f.trend).deskType(.note).foregroundStyle(t.sub).monospacedDigit().deskName()
                    // Sul telefono, dove il riquadro è alto quanto il contenuto, dodici settimane vuote sarebbero solo spazio bianco.
                    if !wide, DeskTouch.least == 0 || !rows.isEmpty { chart.padding(.top, 10).padding(.bottom, 6) }
                    Spacer(minLength: 6)
                    Button(L10n.s(f.button), action: f.run).buttonStyle(.deskPrimary).accessibilityLabel(f.spoken)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                if wide { chart.frame(width: min(420, cell.inside * 0.5)) }
            }
        }
    }
    private var chart: some View { TrainWeeksChart(rows: rows, from: from, load: area == .strength) }
    private var facts: Facts {
        let now = rows.filter { $0["started_at"].str >= start }, last = rows.first, n = now.count
        let when = last.map { MacTrainingPage.when($0["started_at"].str, today: core.today) } ?? ""
        let time = now.reduce(0) { $0 + ($1["duration_s"].int ?? 0) }
        let plain = n == 0 ? L10n.s("Niente questa settimana") : "\(n == 1 ? L10n.s("1 volta questa settimana") : String(localized: "\(n) volte questa settimana")) · \(Fmt.duration(time))"
        func past(_ button: String, _ run: @escaping () -> Void) -> Facts {
            guard let last else { return Facts(name: L10n.s("Ancora niente di registrato"), trend: plain, button: button, spoken: "\(L10n.s(button)), \(L10n.s(area.title))", run: run) }
            let how = [when.capitalizedFirst, (last["distance_m"].double ?? 0) > 0 ? CardioText.mine(last["distance_m"].double ?? 0, last["sport"].str) : "", Fmt.duration(last["duration_s"].int)].filter { !$0.isEmpty }
            let name = L10n.s(last["name"].str), what = area == .cardio ? TodayEntry.activity(last["kind"].str, last["sport"].str) : nil
            return Facts(name: String(localized: "L’ultima: \(what.map { TodayEntry.named($0, name) } ?? name)"), detail: how.joined(separator: " · "), trend: plain, button: button, spoken: "\(L10n.s(button)), \(L10n.s(area.title))", run: run)
        }
        switch area {
        case .strength:
            let done = week["strength_sessions"].int ?? 0, aim = week["planned"].int ?? 0
            let trend = aim > 0 ? String(localized: "\(done) di \(aim) sedute questa settimana") : done == 1 ? L10n.s("1 seduta questa settimana") : String(localized: "\(done) sedute questa settimana")
            let open = core.get("training.workout.active")
            if !open.isNull {
                let name = L10n.s(open["name"].str)
                return Facts(name: name, detail: String(localized: "In corso: \(open["sets_done"].int ?? 0) serie fatte su \(open["sets_total"].int ?? 0)"), trend: trend, button: "Riprendi", spoken: "\(L10n.s("Riprendi")), \(name)") { nav.ask(.resume) }
            }
            let next = core.get("training.next")
            guard !next.isNull, let day = next["day"]["id"].int else {
                if core.get("training.programs.list").array.isEmpty {
                    return Facts(name: L10n.s("Non hai ancora una scheda"), detail: L10n.s("Con una scheda qui trovi ogni volta la seduta da fare."), trend: trend, button: "Crea una scheda", spoken: L10n.s("Crea una scheda")) {
                        nav.show(.trainPrograms); nav.newProgramRequest += 1
                    }
                }
                return Facts(name: L10n.s("Nessuna scheda attiva"), detail: L10n.s("Scegline una dal cruscotto, o allenati senza."), trend: trend, button: "Seduta libera", spoken: L10n.s("Seduta libera")) {
                    if core.perform("training.workout.start", ["name": L10n.s("Seduta libera")]) != nil { nav.ask(.resume) }
                }
            }
            let name = L10n.s(next["day"]["name"].str), minutes = next["day"]["estimated_min"].int ?? 0, many = next["day"]["exercises"].array.count
            return Facts(name: String(localized: "Prossima: \(name)"), detail: [many > 0 ? String(localized: "\(many) esercizi") : "", minutes > 0 ? String(localized: "circa \(minutes) minuti") : ""].filter { !$0.isEmpty }.joined(separator: " · "),
                         trend: trend, button: "Inizia seduta", spoken: "\(L10n.s("Inizia seduta")), \(name)") { nav.ask(.session(day)) }
        case .cardio:
            var f = past("Registra", log)
            if let next = (try? core.read("plans.next", ["area": "cardio", "date": core.today]))?["session"], !next.isNull {
                f.name = String(localized: "Prossima: \(PlanText.name(next))")
                f.detail = last.map { String(localized: "L’ultima attività: \(L10n.s($0["name"].str)), \(when)") } ?? ""
            }
            f.spoken = L10n.s("Registra cardio")
            return f
        case .sports: return past("Registra", log)
        case .intervals: return past("Scegli un timer") { nav.show(.trainIntervals) }
        case .mobility:
            var f = past("Scegli una sequenza") { nav.show(.trainMobility) }
            let k = core.get("training.stretch.consistency", ["date": core.today])
            f.trend = String(localized: "\(k["days_28"].int ?? 0) giorni negli ultimi 28")
            return f
        }
    }
}

/// Le ultime settimane di una parte: una barra ciascuna, il valore sull'ultima, le date agli estremi. Col puntatore o con un tocco si legge una settimana.
struct TrainWeeksChart: View {
    private let from: String, load: Bool
    private var kilos: [Double], time: [Double], times: [Int]
    /// `load`: i chili al posto del tempo. Chi si allena solo a corpo libero non ne ha: resta il tempo.
    init(rows: [J], from: String, load: Bool) {
        self.from = from; kilos = Array(repeating: 0, count: MacTrainingPage.weeks); time = kilos; times = Array(repeating: 0, count: MacTrainingPage.weeks)
        for r in rows { let i = trainWeek(r, from: from); if times.indices.contains(i) { kilos[i] += r["volume_kg"].double ?? 0; time[i] += r["duration_s"].double ?? 0; times[i] += 1 } }
        self.load = load && kilos.contains { $0 > 0 }
    }
    private var values: [Double] { load ? kilos : time }
    private var caption: String { load ? L10n.s("Volume, ultime 12 settimane") : L10n.s("Tempo, ultime 12 settimane") }
    private func short(_ v: Double) -> String { load ? "\(MacFmt.number(v)) kg" : Fmt.duration(Int(v)) }
    /// Che cosa si è fatto in una settimana.
    private func about(_ i: Int) -> String {
        [times[i] == 1 ? L10n.s("1 volta") : String(localized: "\(times[i]) volte"), time[i] > 0 ? Fmt.duration(Int(time[i])) : "", load && kilos[i] > 0 ? "\(MacFmt.number(kilos[i])) kg" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var picked: Int?
    private let high: CGFloat = 64, head: CGFloat = 20
    private func said(_ i: Int) -> String { "\(Fmt.date(MacFmt.shift(from, days: i * 7), .short)): \(about(i))" }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), on = picked ?? values.count - 1
        VStack(alignment: .leading, spacing: 5) {
            GeometryReader { g in
                let step = (g.size.width + 4) / CGFloat(max(1, values.count)), v = values.indices.contains(on) ? values[on] : 0, text = short(v)
                ZStack(alignment: .bottomLeading) {
                    TrainBars(values: values, tint: t.accent(.training), on: on).frame(height: high)
                    if v > 0 {
                        // Sta sopra la sua barra senza uscire dai bordi: mezza larghezza stimata sul testo.
                        let half = min(g.size.width / 2, CGFloat(text.count) * 4), x = step * (CGFloat(on) + 0.5) - 2
                        Text(verbatim: text).deskType(.axis, .semibold).monospacedDigit().fixedSize().position(x: min(max(x, half), g.size.width - half), y: head + high - high * v / max(values.max() ?? 0, 0.001) - 10)
                    }
                }.frame(width: g.size.width, height: g.size.height, alignment: .bottomLeading).contentShape(Rectangle())
                #if os(macOS)
                .onContinuousHover { p in if case .active(let at) = p { picked = index(at.x, step) } else { picked = nil } }
                #else
                .onTapGesture { at in let i = index(at.x, step); picked = picked == i ? nil : i }
                #endif
            }.frame(height: high + head)
            HStack { Text(verbatim: Fmt.date(from, .short)); Spacer(minLength: 8); Text(verbatim: Fmt.date(core.today, .short)) }.deskType(.axis).foregroundStyle(t.sub).monospacedDigit()
            Text(verbatim: picked.map(said) ?? caption).deskType(.note).foregroundStyle(t.sub).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .ignore).accessibilityLabel(caption).accessibilityValue(values.indices.contains(on) ? said(on) : "")
        .accessibilityAdjustableAction { d in picked = min(values.count - 1, max(0, on + (d == .increment ? 1 : -1))) }
    }
    private func index(_ x: CGFloat, _ step: CGFloat) -> Int { min(values.count - 1, max(0, Int(x / step))) }
}

/// Barre piccole, una per settimana; piena quella che si legge, all'inizio l'ultima, che è in corso. Una settimana vuota resta vuota, con il suo posto segnato.
struct TrainBars: View {
    let values: [Double]
    let tint: Color
    var on: Int?
    var body: some View {
        let top = max(values.max() ?? 0, 0.001), on = on ?? values.count - 1
        GeometryReader { g in
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                    DrawIn { p in
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 3).fill(v > 0 ? tint.opacity(i == on ? 1 : 0.55) : tint.opacity(0.18)).frame(height: v > 0 ? max(5, (g.size.height) * v / top * p) : 2)
                        }
                    }
                }
            }
        }.frame(minHeight: 44).accessibilityHidden(true)
    }
}

// MARK: - Settimana e costanza

/// Piccolo: i sette giorni. Grande: anche i tre mesi, accanto o sotto. Quanto ci si è allenati, qualunque cosa si sia fatta.
struct TrainWeekTile: View {
    let week: J
    let all: [J]
    let cell: DeskCell
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let days = (0..<7).map { MacFmt.shift(week["from"].str, days: $0) }, done = all.sorted { $0["started_at"].str < $1["started_at"].str }
        let made: [[String]] = days.map { d in done.filter { $0["started_at"].str.hasPrefix(d) }.map { L10n.s($0["name"].str) } }
        DeskTile(icon: "calendar", title: "Settimana e costanza", area: .training) {
            if cell.span != .full { strip(days, made, t) }
            else if cell.inside > 980 { HStack(alignment: .top, spacing: 36) { strip(days, made, t).frame(width: 330); ConstancyView(area: .training, form: .strip) } }
            else {
                let wide = cell.inside >= 400
                VStack(alignment: .leading, spacing: wide ? 12 : 18) { strip(days, made, t); DeskLine(); ConstancyView(area: .training, form: wide ? .strip : .quarter, stacked: !wide) }
            }
        }
    }
    private func strip(_ days: [String], _ made: [[String]], _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 4) {
                ForEach(Array(zip(days, made)), id: \.0) { d, names in column(d, names, t).frame(maxWidth: .infinity) }
            }.accessibilityElement(children: .ignore).accessibilityLabel("Giorni della settimana").accessibilityValue(spoken(days, made))
            Text(caption).deskType(.note).foregroundStyle(t.sub).monospacedDigit().lineLimit(4).minimumScaleFactor(0.9).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func column(_ d: String, _ names: [String], _ t: CraftTheme) -> some View {
        let on = !names.isEmpty, now = d == core.today, tint = t.accent(.training)
        return VStack(spacing: 5) {
            Text(TodayWeekGrid.day(d).prefix(1).uppercased()).deskType(.note, now ? .bold : .regular).foregroundStyle(now ? t.ink : t.sub)
            Text(verbatim: "\(Int(d.suffix(2)) ?? 0)").deskType(.note, .semibold).monospacedDigit()
                .foregroundStyle(on ? TrainingWeekStrip.onAccent(t) : t.ink).dynamicTypeSize(...DynamicTypeSize.xLarge).frame(width: 32, height: 32)
                .background(on ? tint : now ? tint.opacity(0.12) : t.ink.opacity(t.dark ? 0.10 : 0.06), in: Circle())
                .overlay { if now { Circle().strokeBorder(on ? t.ink : tint, lineWidth: 2) } }
        }.help(names.joined(separator: ", "))
    }
    /// Quante attività e quanto tempo; se in questi giorni c'è una parte spenta, lo si dice: i giorni contano tutto.
    private var caption: String {
        let n = week["sessions"].int ?? 0
        var out = n == 0 ? L10n.s("Niente questa settimana") : "\(n == 1 ? L10n.s("1 attività questa settimana") : String(localized: "\(n) attività questa settimana")) · \(Fmt.duration(week["duration_s"].int))"
        let off = TrainArea.allCases.filter { a in !TrainAreas.on(core, a) && all.contains { $0["area"].str == a.rawValue } }.map { L10n.s($0.title) }
        if !off.isEmpty { out += ". " + String(localized: "I giorni contano anche ciò che hai spento: \(off.joined(separator: ", ")).") }
        return out
    }
    private func spoken(_ days: [String], _ made: [[String]]) -> String {
        let said = zip(days, made).filter { !$1.isEmpty }.map { "\(MacTrainingPage.weekday($0)): \($1.joined(separator: ", "))" }
        return said.isEmpty ? TodayWeekGrid.spoken(days, made.map { !$0.isEmpty }) : said.joined(separator: "; ")
    }
}
