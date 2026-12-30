import SwiftUI

/// Cardio e Altri sport: la settimana, l'andamento e le attività; Cardio ha in cima la programmazione. Due pagine con lo stesso disegno:
/// Cardio ha gli sport con distanza e passo, Altri sport quelli a cui il nome lo dà la persona.
struct MacMovePage: View {
    enum Kind { case cardio, sports }
    let kind: Kind
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @ObservedObject private var boards = DeskBoards.shared
    /// I filtri restano quelli scelti anche cambiando scheda.
    @AppStorage("desk.attivita.giorni") private var days = 91
    @ObservedObject private var kept = TrainKept.shared
    @State private var sheet: PageSheet?
    @State private var from = "attivita"
    /// La seduta scelta al posto della prossima.
    @State private var picked: Int?
    @State private var guide = false
    #if os(iOS)
    @EnvironmentObject private var router: CraftRouter
    #endif

    enum PageSheet: Identifiable {
        case log, all, plan, one(Int), edit(Int), done(J), choose, sessions, write(PlanEdit)
        var id: String { switch self { case .log: return "log"; case .all: return "all"; case .plan: return "plan"; case .one(let i): return "one-\(i)"; case .edit(let i): return "edit-\(i)"; case .done(let s): return "done-\(s.id)"; case .choose: return "choose"; case .sessions: return "sessions"; case .write(let d): return "write-\(d.id)" } }
    }

    private var area: TrainArea { kind == .cardio ? .cardio : .sports }
    static func widgets(_ kind: Kind, plan: Bool) -> [DeskWidget] {
        (kind == .cardio ? [DeskWidget(top: "prossima", .tall, .large, start: .large), DeskWidget(top: "programma", .tall), DeskWidget(top: "genera", .full)] : [])
            + [DeskWidget("settimana", kind == .sports ? .full : .wide)] + (plan ? [DeskWidget("piano", .small)] : []) + [DeskWidget("andamento", .large), DeskWidget("attivita", .tall)]
    }
    static let names = ["prossima": "Prossima seduta", "programma": "Programmazione attiva", "genera": "Nuova programmazione", "settimana": "Settimana", "piano": "Piano di corsa", "andamento": "Andamento", "attivita": "Attività"]

    var body: some View {
        let board = MacTrainingPage.board(area.view), run = TrainAreas.on(core, CardioSport.of("run"))
        let next = kind == .cardio ? (try? core.read("plans.next", ["area": area.rawValue, "date": core.today])) : J(nil), plan = next ?? J(nil)
        // Il piano di corsa ora si legge in «Programmazione attiva»: il suo riquadro resta a chi lo ha in una disposizione salvata.
        let had = kind == .cardio && run && boards.layout(board, Self.widgets(kind, plan: false)).order.contains("piano")
        let widgets = Self.widgets(kind, plan: had).generateFirst(kind == .cardio && next != nil && plan.isNull)
        let all = Self.mine(kind, core.get("cardio.list", TrainPeriod.from(days, core)).array, core), pick = kept.sport[area.rawValue] ?? ""
        let list = pick.isEmpty ? all : all.filter { key($0) == pick }
        DeskBoardPage(area: .training, board: board, title: "Allenamento", place: .training, widgets: widgets, name: { L10n.s(Self.names[$0] ?? $0) }, choices: AnyView(TrainChoicesPanel()), trail: {
            Button("Registra") { open(.log, in: "settimana", board, widgets) }.accessibilityLabel(kind == .cardio ? "Registra cardio" : "Registra uno sport").deskStay("registra")
            TrainMore().deskStay("altro")
        }) { id, cell in
            Group {
                switch id {
                case "prossima":
                    PlanNextTile(area: area, next: next, picked: $picked, cell: cell, start: { start($0, plan, board, widgets) }, choose: { open(.choose, in: "prossima", board, widgets) }, generate: { guide = true })
                case "programma":
                    PlanActiveTile(area: area, next: plan, shown: PlanNextTile.session(plan, picked)["id"].int, cell: cell, edit: { write(plan["plan"], copy: false, board, widgets) }, base: { write(plan["plan"], copy: true, board, widgets) },
                                   write: { open(.write(.empty(area.rawValue)), in: "programma", board, widgets) }, pick: { choose($0, plan) }, all: { open(.sessions, in: "programma", board, widgets) })
                case "genera": PlanGenerateTile(area: area, cell: cell, run: { guide = true }, write: { open(.write(.empty(area.rawValue)), in: "genera", board, widgets) })
                case "settimana": MoveWeekTile(area: area, cell: cell)
                case "piano": RunPlanTile(cell: cell) { open(.plan, in: "piano", board, widgets) }
                case "andamento": MoveTrendTile(kind: kind, all: all, choices: Self.choices(all), cell: cell, days: $days)
                default:
                    MoveListTile(list: list, choices: Self.choices(all), pick: Binding(get: { pick }, set: { kept.sport[area.rawValue] = $0 }), days: $days, cell: cell,
                                 open: { open(.one($0), in: "attivita", board, widgets) }, all: { open(.all, in: "attivita", board, widgets) })
                }
            }
            .deskUnfold(item: Binding(get: { from == id ? sheet : nil }, set: { sheet = $0 }), title: L10n.s(area.title), bare: true) { which in panel(which, list, plan) }
            .deskSnug()
        }
        .background {
            // Con il riquadro nascosto il modulo si apre comunque, in una finestra: «Registra» non dipende dalla disposizione.
            Color.clear.sheet(item: Binding(get: { boards.layout(board, widgets).hidden.contains(from) ? sheet : nil }, set: { sheet = $0 })) { panel($0, list, plan).frame(minWidth: 640, minHeight: 560) }
        }
        .sheet(isPresented: $guide) {
            PlanGuide(area: area.rawValue) { r in
                guide = false
                if let r { PlanFlow.offer(core, r["undo"], PlanText.name(core.get("plans.get", ["id": r["id"].int ?? 0]))) }
            }
        }
        .environment(\.noteExample, kind == .cardio ? "Com’è andata? Per esempio: corsa di 5 km in 28 minuti" : "Com’è andata? Per esempio: un’ora di calcetto")
        .onAppear { take(board, widgets) }
        .onChange(of: nav.pending) { _, _ in take(board, widgets) }
    }

    @ViewBuilder private func panel(_ which: PageSheet, _ list: [J], _ plan: J) -> some View {
        switch which {
        case .log: MacCardioSheet(area: area)
        case .plan: MacTrainingListSheet(title: L10n.s("Piano di corsa"), close: { sheet = nil }) { RunPlanRows(all: core.get("training.run.plan.get")["sessions"].array, next: core.get("training.run.plan.get")["next_id"].int) }
        case .all:
            MoveAll(list: list, close: { sheet = nil }) { sheet = .one($0) }
        case .one(let id): MacActivityDetail(id: id, back: { sheet = .all }, edit: { sheet = .edit(id) }) { sheet = nil }
        case .edit(let id): MacCardioSheet(entry: core.get("cardio.get", ["id": id]))
        case .done(let s): MacCardioSheet(area: area, session: s)
        case .choose: PlanChooseSheet(next: plan, shown: PlanNextTile.session(plan, picked)["id"].int, pick: { choose($0, plan); sheet = nil }) { sheet = nil }
        case .sessions:
            MacTrainingListSheet(title: PlanText.name(plan["plan"]), close: { sheet = nil }) { PlanSessionRows(sessions: plan["sessions"].array, next: plan, shown: nil) { choose($0, plan); sheet = nil } }
        case .write(let d): PlanEditorSheet(draft: d) { sheet = nil }.padding(24)
        }
    }
    private func choose(_ id: Int, _ plan: J) { picked = id == plan["session"]["id"].int ? nil : id }
    /// La seduta con la sua programmazione: il piano di corsa si lega in un altro modo.
    private func start(_ s: J?, _ plan: J, _ board: String, _ widgets: [DeskWidget]) {
        guard let s else { return open(.log, in: "prossima", board, widgets) }
        let one = J(s.dict.merging(["legacy": plan["plan"]["legacy"].bool]) { _, m in m })
        picked = nil
        #if os(iOS)
        if s["sport"].str == "run" { TrainingRuntime.shared.runSession = one; router.open("corsa", area: .training); return }
        #endif
        open(.done(one), in: "prossima", board, widgets)
    }
    private func write(_ p: J, copy: Bool, _ board: String, _ widgets: [DeskWidget]) {
        let id = p["id"].int ?? 0
        guard let j = try? core.read(copy ? "plans.base" : "plans.get", !copy ? ["id": id] : id == 0 ? ["source": "run_plan"] : ["source": "plan", "id": id]), !j.isNull else { return }
        open(.write(.of(j, plan: copy ? nil : id, core)), in: "programma", board, widgets)
    }
    private func open(_ s: PageSheet, in widget: String, _ board: String, _ widgets: [DeskWidget]) { DeskUnfold.shared.leave { from = widget; sheet = s } }
    /// «Registra un'attività» da Oggi o da ⌘K arriva qui.
    private func take(_ board: String, _ widgets: [DeskWidget]) { if nav.take({ $0 == .activity }) != nil { open(.log, in: "settimana", board, widgets) } }
    static func mine(_ kind: Kind, _ l: [J], _ core: CoreStore) -> [J] {
        let on = Set(TrainAreas.activeSports(core).map(\.id))
        return l.filter { kind == .cardio ? on.contains($0["sport"].str) : $0["sport"].str == "other" }
    }
    private func key(_ a: J) -> String { MoveText.key(a) }
    /// Gli sport che hanno dei dati, dal più praticato.
    static func choices(_ all: [J]) -> [(String, String)] {
        Dictionary(grouping: all, by: MoveText.key).sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.map { ($0.key, $0.value.first.map(MoveText.sport) ?? $0.key) }
    }
}

/// Ciò che ogni scheda di Allenamento ricorda finché l'app è aperta.
@MainActor final class TrainKept: ObservableObject {
    static let shared = TrainKept()
    @Published var sport: [String: String] = [:]
    @Published var history = "all"
    @Published var query = ""
    @Published var session: Int?
}

@MainActor enum MoveText {
    /// Uno sport con un nome scritto a mano è lo stesso anche se cambiano maiuscole e spazi.
    static func key(_ a: J) -> String { a["sport"].str == "other" ? "nome:" + a["name"].str.trimmingCharacters(in: .whitespaces).lowercased() : a["sport"].str }
    static func sport(_ a: J) -> String { a["sport"].str == "other" ? a["name"].str.trimmingCharacters(in: .whitespaces) : L10n.s(CardioSport.of(a["sport"].str).name) }
    static func line(_ a: J, _ core: CoreStore, pace: Bool = true) -> String {
        let m = a["distance_m"].double ?? 0, s = a["duration_s"].double ?? 0, sport = a["sport"].str, miles = CardioText.miles(core)
        return [m > 0 ? CardioText.distance(m, sport, miles: miles) : "", Fmt.duration(Int(s)), pace ? CardioText.pace(sport, seconds: s, meters: m, miles: miles) ?? "" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// MARK: - Settimana

struct MoveWeekTile: View {
    let area: TrainArea
    let cell: DeskCell
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), start = TrainAreas.weekStart(core)
        let from = MacFmt.shift(start, days: -7 * (MacTrainingPage.weeks - 1)), all = TrainAreas.rows(core.get("training.history.brief", ["from": from]).array, area, core)
        let now = all.filter { $0["started_at"].str >= start }, time = now.reduce(0) { $0 + ($1["duration_s"].int ?? 0) }
        // La distanza si legge sport per sport: bici e nuoto non si sommano.
        let far = Dictionary(grouping: now.filter { ($0["distance_m"].double ?? 0) > 0 }, by: MoveText.key).map { (name: MoveText.sport($0.value[0]), sport: $0.value[0]["sport"].str, m: $0.value.reduce(0) { $0 + ($1["distance_m"].double ?? 0) }) }.sorted { $0.m > $1.m }
        DeskTile(icon: "calendar", title: "Settimana", area: .training) {
            if cell.inside > 560, !all.isEmpty {
                HStack(alignment: .bottom, spacing: 36) {
                    VStack(alignment: .leading, spacing: 8) { if now.isEmpty { Text("Niente di registrato questa settimana.").deskType(.body).foregroundStyle(t.sub) } else { HStack(alignment: .top, spacing: 30) { stat(Fmt.duration(time), now.count == 1 ? L10n.s("1 attività") : String(localized: "\(now.count) attività"), t); ForEach(far.prefix(2), id: \.name) { x in stat(CardioText.mine(x.m, x.sport), x.name, t) } } } }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    TrainWeeksChart(rows: all, from: from, load: false).frame(width: min(420, cell.inside * 0.45))
                }
            } else if now.isEmpty { DeskEmpty(text: "Niente di registrato questa settimana.") }
            else {
                HStack(alignment: .top, spacing: 36) {
                    stat(Fmt.duration(time), now.count == 1 ? L10n.s("1 attività") : String(localized: "\(now.count) attività"), t)
                    if cell.inside > 420 || far.count == 1, cell.inside > 300 || far.isEmpty { ForEach(far.prefix(cell.inside > 560 ? 3 : 1), id: \.name) { x in stat(CardioText.mine(x.m, x.sport), x.name, t) } }
                }
                if cell.inside <= 300, let f = far.first { Text(verbatim: "\(f.name): \(CardioText.mine(f.m, f.sport))").deskType(.note).foregroundStyle(t.sub).monospacedDigit().deskLines(1) }
            }
            if cell.inside <= 560, !all.isEmpty { TrainWeeksChart(rows: all, from: from, load: false).padding(.top, 14) }
        }
    }
    private func stat(_ v: String, _ label: String, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v).deskType(.big, .semibold).tracking(-0.6).monospacedDigit().deskLines(1)
            Text(label).deskType(.note).foregroundStyle(t.sub).deskLines(1)
        }.fixedSize().accessibilityElement(children: .combine)
    }
}

// MARK: - Piano di corsa

struct RunPlanTile: View {
    let cell: DeskCell
    /// Tutto il piano, quando nel riquadro non ci sta.
    var whole: () -> Void = {}
    @EnvironmentObject private var core: CoreStore
    #if os(iOS)
    @EnvironmentObject private var router: CraftRouter
    #endif
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), plan = core.get("training.run.plan.get"), all = plan["sessions"].array, now = all.firstIndex { $0["id"].int == plan["next_id"].int } ?? 0
        // Alto quanto le uscite, fino a un tetto che non stacca i vicini; il resto è in «Vedi tutto».
        let fit = DeskTouch.least > 0 ? 8 : 4, from = max(0, min(now, all.count - fit))
        DeskTile(icon: "flag", title: "Piano di corsa", area: .training, action: all.count > fit ? ("Vedi tutto", "Tutto il piano di corsa", whole) : nil) {
            if all.isEmpty { DeskEmpty(text: DeskTouch.least > 0 ? "Nessun piano. Lo scrivi tu da «Corsa con GPS»." : "Nessun piano di corsa. In Cardio puoi generare una programmazione o scriverla tu.") }
            else { RunPlanRows(all: Array(all.dropFirst(from).prefix(fit)), next: plan["next_id"].int) }
            #if os(iOS)
            Button { router.open("corsa", area: .training) } label: { Text("Corsa con GPS").frame(maxWidth: .infinity) }.buttonStyle(DeskButtonStyle(kind: .primary, tall: true)).padding(.top, 12)
            #endif
        }
    }
}

/// Le corse del piano. Il nome è quello scritto dalla persona: tradurne solo alcuni li mescolava.
struct RunPlanRows: View {
    let all: [J]
    let next: Int?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 0) {
            ForEach(Array(all.enumerated()), id: \.element.id) { i, s in
                if i > 0 { DeskLine() }
                let on = s["id"].int == next, times = s["done_count"].int ?? 0, far = s["target_m"].double.map { CardioText.mine($0) } ?? s["target_s"].int.map { Fmt.duration($0) } ?? ""
                DeskPair(spacing: 10) {
                    Text(verbatim: s["name"].str).deskType(.body, on ? .semibold : .medium).deskName().help(s["name"].str)
                } second: {
                    Text([far, on ? L10n.s("prossima") : times == 1 ? L10n.s("1 volta") : times > 1 ? String(localized: "\(times) volte") : ""].filter { !$0.isEmpty }.joined(separator: " · ")).deskType(.note).foregroundStyle(on ? t.accent(.training) : t.sub).monospacedDigit().fixedSize()
                }.deskHeight(37).accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - Andamento

/// Una misura alla volta, per uno sport alla volta: sport diversi non finiscono mai nella stessa linea.
private struct MoveTrendTile: View {
    let kind: MacMovePage.Kind
    let all: [J]
    let choices: [(String, String)]
    let cell: DeskCell
    @Binding var days: Int
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var sport = ""
    @State private var measure = "distance"

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), now = choices.contains { $0.0 == sport } ? sport : choices.first?.0 ?? "", list = Array(all.filter { MoveText.key($0) == now }.reversed())
        let id = list.first?["sport"].str ?? "other", far = CardioSport.of(id).distance != .none, m = far ? measure : "time"
        let series = MoveSeries(list, id, m, miles: CardioText.miles(core))
        DeskTile(icon: "week", title: "Andamento", area: .training) {
            VStack(alignment: .leading, spacing: 10) {
                // Sul telefono, e dove è stretto, le tre misure stanno su una riga loro: accanto allo sport si tagliavano.
                let phone = DeskTouch.least > 0 || cell.inside <= 620, layout = phone ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    DeskMenus {
                        if choices.count > 1 { DeskPick { Picker("Sport", selection: Binding(get: { now }, set: { sport = $0 })) { ForEach(choices, id: \.0) { Text(verbatim: $0.1).tag($0.0) } } }.fixedSize() } else if let only = choices.first { Text(verbatim: only.1).deskType(.body, .semibold) }
                        if phone { Spacer(minLength: 0); DeskPick { Picker("Periodo", selection: $days) { ForEach(TrainPeriod.options, id: \.0) { Text(L10n.s($0.1)).tag($0.0) } } }.fixedSize() }
                    }
                    if far { DeskSegment(selection: $measure, options: [("distance", "Distanza"), ("time", "Tempo"), ("pace", id == "cycle" || id == "elliptical" ? "Velocità" : "Passo")], wraps: true) } else if !choices.isEmpty { Text("Durata di ogni volta").deskType(.note).foregroundStyle(t.sub) }
                    if !phone { Spacer(minLength: 0) }
                    if !phone { DeskPick { Picker("Periodo", selection: $days) { ForEach(TrainPeriod.options, id: \.0) { Text(L10n.s($0.1)).tag($0.0) } } }.fixedSize() }
                }
                if list.isEmpty { DeskEmpty(text: "Compare dalla seconda attività registrata.") }
                else if series.points.count > 1 { DeskChart(points: series.points, name: series.name, unit: series.unit, tint: t.accent(.training), digits: series.digits, text: series.text).id("\(now)-\(m)-\(days)").transition(.opacity).frame(maxWidth: .infinity, maxHeight: .infinity) }
                else { DeskEmpty(text: m != "time" && series.points.isEmpty ? "Le attività registrate non hanno la distanza." : "Compare dalla seconda attività registrata.") }
            }
        }
    }
}
/// L'andamento del cardio fuori dalla sua pagina: si legge da sé le attività, con lo stesso periodo.
struct MoveTrendAlone: View {
    let cell: DeskCell
    @EnvironmentObject private var core: CoreStore
    @AppStorage("desk.attivita.giorni") private var days = 91
    var body: some View {
        let all = MacMovePage.mine(.cardio, core.get("cardio.list", TrainPeriod.from(days, core)).array, core)
        MoveTrendTile(kind: .cardio, all: all, choices: MacMovePage.choices(all), cell: cell, days: $days)
    }
}
/// I punti di una misura. Un'attività senza distanza resta fuori da distanza e passo, e la linea lì si interrompe.
private struct MoveSeries {
    var points: [DeskChartPoint], name: String, unit: String, digits = 1, text: ((Double) -> String)?
    init(_ list: [J], _ sport: String, _ measure: String, miles: Bool) {
        let short = CardioSport.of(sport).distance == .short, per: Double = sport == "swim" ? 100 : sport == "row" ? 500 : miles ? CardioText.mile : 1000, fast = sport == "cycle" || sport == "elliptical"
        let rows = list.map { a -> J in
            let m = a["distance_m"].double ?? 0, s = a["duration_s"].double ?? 0
            let v: Double? = measure == "time" ? (s > 0 ? s / 60 : nil) : m <= 0 || s <= 0 && measure == "pace" ? nil : measure == "distance" ? (short ? m : m / (miles ? CardioText.mile : 1000)) : fast ? m / s * 3600 / (miles ? CardioText.mile : 1000) : s / m * per / 60
            return J(["at": a["started_at"].str, "v": v as Any? ?? NSNull()] as [String: Any])
        }
        points = DeskChart.points(rows, date: { $0["at"].str }, value: "v")
        switch measure {
        case "time": name = L10n.s("Durata"); unit = "min"; digits = 0; text = { Fmt.duration(Int(($0 * 60).rounded())) }
        case "distance": name = L10n.s("Distanza"); unit = short ? "m" : miles ? "mi" : "km"; digits = short ? 0 : 1; text = nil
        default:
            if fast { name = L10n.s("Velocità"); unit = miles ? "mph" : "km/h"; text = nil }
            else {
                let tail = sport == "swim" ? "/100 m" : sport == "row" ? "/500 m" : miles ? "/mi" : "/km"
                name = L10n.s("Passo"); unit = tail; text = { v in let s = Int((v * 60).rounded()); return String(format: "%d:%02d", s / 60, s % 60) + " " + tail }
            }
        }
    }
}

// MARK: - Attività

private struct MoveRow: View {
    let a: J
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), day = MacTrainingPage.when(a["started_at"].str, today: core.today)
        let pace = CardioText.pace(a["sport"].str, seconds: a["duration_s"].double ?? 0, meters: a["distance_m"].double ?? 0, miles: CardioText.miles(core))
        DeskPair {
            VStack(alignment: .leading, spacing: 1) {
                Text(CardioText.title(a)).deskType(.body, .medium).deskName().help(CardioText.title(a))
                Text(verbatim: [day.capitalizedFirst, pace ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).deskType(.note).foregroundStyle(t.sub).monospacedDigit().deskLines(1)
            }
        } second: {
            Text(verbatim: MoveText.line(a, core, pace: false)).deskType(.note).foregroundStyle(t.sub).monospacedDigit().fixedSize()
        }.frame(maxHeight: .infinity).contentShape(Rectangle()).accessibilityElement(children: .ignore).accessibilityLabel("\(CardioText.title(a)), \(day), \(MoveText.line(a, core))")
    }
}
private struct MoveListTile: View {
    let list: [J]
    let choices: [(String, String)]
    @Binding var pick: String
    @Binding var days: Int
    let cell: DeskCell
    let open: (Int) -> Void, all: () -> Void
    var body: some View {
        let high: CGFloat = 46, fit = max(1, Int((cell.inner - 42) / high))
        DeskTile(icon: "list", title: "Attività", area: .training, action: list.count > fit ? ("Vedi tutto", "Tutte le attività", all) : nil) {
            VStack(alignment: .leading, spacing: 0) {
                DeskMenus(high: 32, spacing: 8) {
                    if choices.count > 1 { DeskPick { Picker("Sport", selection: $pick) { Text("Tutti gli sport").tag(""); ForEach(choices, id: \.0) { Text(verbatim: $0.1).tag($0.0) } } }.fixedSize() }
                    DeskPick { Picker("Periodo", selection: $days) { ForEach(TrainPeriod.options, id: \.0) { Text(L10n.s($0.1)).tag($0.0) } } }.fixedSize()
                }.padding(.bottom, 8)
                if list.isEmpty { DeskEmpty(text: days > 0 ? "Niente in questo periodo." : "Ancora niente. Comincia da «Registra».") }
                ForEach(Array(list.prefix(fit).enumerated()), id: \.element.id) { i, a in
                    if i > 0 { DeskLine() }
                    Button { open(a["id"].int ?? 0) } label: { MoveRow(a: a).deskHeight(high - 1) }.buttonStyle(CraftPressStyle(scale: 1))
                }
            }
        }
    }
}
private struct MoveAll: View {
    let list: [J]
    let close: () -> Void, open: (Int) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("Tutte le attività").deskType(.big, .semibold).tracking(-0.6).accessibilityAddTraits(.isHeader); Spacer(); Button("Chiudi", action: close).buttonStyle(.desk).deskCancel() }
            // Largo quanto si legge e alto quanto le righe: si scorre solo oltre il limite.
            DeskScrollOnMac(high: 560) {
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, a in
                        if i > 0 { DeskLine() }
                        Button { open(a["id"].int ?? 0) } label: { MoveRow(a: a).deskHeight(45) }.buttonStyle(CraftPressStyle(scale: 1))
                    }
                }
            }
        }.frame(maxWidth: 560, alignment: .topLeading).padding(20).frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// Un'attività: numeri, percorso e parziali quando ci sono, «Correggi». La mappa resta spenta finché non la si accende.
struct MacActivityDetail: View {
    let id: Int
    let back: () -> Void, edit: () -> Void, close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var askMap = false

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), a = core.get("cardio.get", ["id": id]), sport = a["sport"].str, own = CardioSport.of(sport).own
        let r = a["has_route"].bool || sport == "run" ? core.get("training.run.summary", ["id": id]) : J(nil)
        let segs = macRunSegments(r["segments"].array.flatMap { $0.array + [J(nil)] }), splits = r["splits_s"].array.compactMap(\.double), on = core.get("training.run.map.get")["enabled"].bool
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Button("Tutte le attività", action: back).buttonStyle(.deskLink)
                Spacer()
                Button("Correggi", action: edit).buttonStyle(.desk)
                Button("Chiudi", action: close).buttonStyle(.desk).deskCancel()
            }
            HStack(alignment: .top, spacing: 32) {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(CardioText.title(a)).deskType(.big, .semibold).tracking(-0.6).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                        Text(MacFmt.longDate(a["started_at"].str)).deskType(.note).foregroundStyle(t.sub)
                    }
                    let m = a["distance_m"].double ?? 0, s = a["duration_s"].double ?? 0, miles = CardioText.miles(core)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .topLeading)], alignment: .leading, spacing: 14) {
                        stat("Durata", Fmt.duration(Int(s)), t)
                        if m > 0 { stat("Distanza", CardioText.distance(m, sport, miles: miles), t) }
                        if let p = CardioText.pace(sport, seconds: s, meters: m, miles: miles) { stat("Andatura", p, t) }
                        if let v = a[own.key].double, v > 0 { stat(own.label, MacFmt.number(v, 1), t) }
                        if let b = a["avg_bpm"].double, b > 0 { stat("Battito medio", MacFmt.number(b), t) }
                    }
                    if !a["note"].str.isEmpty { Text(verbatim: a["note"].str).deskType(.body).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
                    if !splits.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Parziali per chilometro").deskType(.note, .semibold)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)], alignment: .leading, spacing: 4) {
                                ForEach(Array(splits.enumerated()), id: \.offset) { i, v in Text(verbatim: "km \(i + 1)  \(String(format: "%d:%02d", Int(v) / 60, Int(v) % 60))").deskType(.note).foregroundStyle(t.sub).monospacedDigit() }
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .topLeading)
                if !segs.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        MacRunRoute(segments: segs, mapOn: on).frame(height: 240).clipShape(RoundedRectangle(cornerRadius: 14))
                        Toggle(isOn: Binding(get: { on }, set: { $0 ? (askMap = true) : setMap(false) })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Mappa Apple").deskType(.note, .medium)
                                Text(on ? "Apple riceve la zona di mappa che guardi." : "Spenta: del percorso si vede solo la forma.").deskType(.note).foregroundStyle(t.sub)
                            }
                        }.toggleStyle(DeskSwitch())
                        .alert("Accendere la mappa?", isPresented: $askMap) {
                            Button("Accendi") { setMap(true) }; Button("Annulla", role: .cancel) {}
                        } message: { Text("Per mostrare la mappa, Apple riceve la zona che guardi, cioè dove hai corso. Il percorso resta salvato qui; va agli altri tuoi dispositivi solo se accendi «Pasti e allenamenti sugli altri tuoi dispositivi».") }
                    }.frame(maxWidth: 420)
                }
            }
        }.padding(20)
    }
    private func setMap(_ v: Bool) { _ = core.perform("training.run.map.set", ["enabled": v]); core.refresh() }
    private func stat(_ label: String, _ v: String, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(L10n.s(label)).deskType(.note).foregroundStyle(t.sub); Text(verbatim: v).deskType(.head, .semibold).monospacedDigit() }.accessibilityElement(children: .combine)
    }
}
