import SwiftUI

/// Pesistica: la prossima seduta, la programmazione che si segue, «Genera», poi le statistiche e la palestra.
struct MacStrengthPage: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @ObservedObject private var boards = DeskBoards.shared
    /// Il giorno della scheda che si sta guardando; nessuno: la prossima.
    @State private var picked: Int?
    @State private var sheet: PageSheet?

    enum PageSheet: Identifiable {
        case muscles, load(Int), gym, session, days, choose
        var id: String { switch self { case .muscles: return "muscles"; case .load(let e): return "load-\(e)"; case .gym: return "gym"; case .session: return "session"; case .days: return "days"; case .choose: return "choose" } }
        /// Il riquadro in cui si apre.
        var home: String { switch self { case .muscles: return "muscoli"; case .load: return "esercizi"; case .gym: return "palestra"; case .session, .choose: return "seduta"; case .days: return "programma" } }
    }

    static let board = MacTrainingPage.board(.trainStrength)
    #if os(iOS)
    /// Sul telefono «Seduta libera» è un riquadro suo, piccolo, dopo la prossima seduta. Chi ha già una disposizione lo trova lì.
    static let widgets: [DeskWidget] = { var l = desk, w = DeskWidget("libera"); w.after = "seduta"; l.insert(w, at: 1); return l }()
    #else
    static let widgets = desk
    #endif
    private static let desk = [DeskWidget(top: "seduta", .tall, .large, start: .large), DeskWidget(top: "programma", .tall), DeskWidget(top: "genera", .full), DeskWidget("muscoli", .tall, .large), DeskWidget("esercizi", .tall, .large, start: .large), DeskWidget("settimana", .small), DeskWidget("palestra", .small)]
    static let names = ["seduta": "Prossima seduta", "programma": "Programmazione attiva", "genera": "Nuova programmazione", "muscoli": "Muscoli allenati", "esercizi": "I tuoi esercizi", "settimana": "Settimana di forza", "palestra": "La mia palestra"]

    var body: some View {
        let active = core.get("training.workout.active"), next = core.get("training.next")
        let program = next.isNull ? J(nil) : core.get("training.programs.get", ["id": next["program_id"].int ?? 0])
        let dayIDs = program["days"].array.filter { $0["kind"].str != "rest" }.compactMap { $0["id"].int }
        let shown = picked.flatMap { dayIDs.contains($0) ? $0 : nil } ?? next["day"]["id"].int
        let preview = shown.flatMap { try? core.read("training.workout.preview", ["program_day_id": active.isNull ? $0 : active["program_day_id"].int ?? $0]) } ?? J(nil)
        // Con una seduta in corso non se ne comincia un'altra.
        let widgets = Self.widgets.filter { $0.id != "libera" || active.isNull }.generateFirst(next.isNull), hidden = boards.layout(Self.board, widgets).hidden, strength = recent(), week = core.get("training.history.week", ["date": core.today])
        let days = planDays(program, next, shown ?? 0, strength, open: active["program_day_id"].int), cycles = preview["periodized"].bool ? next["cycles"].int ?? 1 : 1
        let pick = { (id: Int) in picked = id == next["day"]["id"].int ? nil : id }
        DeskBoardPage(area: .training, board: Self.board, title: "Allenamento", place: .training, widgets: widgets, name: { L10n.s($0 == "libera" ? "Seduta libera" : Self.names[$0] ?? $0) }, choices: AnyView(TrainChoicesPanel()), trail: {
            Button("Schede") { nav.show(.trainPrograms) }.deskStay("schede di forza")
            #if os(iOS)
            TrainMore(strength: true)
            #else
            Button("Esercizi") { nav.show(.trainLibrary) }.deskStay("esercizi")
            TrainMore().deskStay("altro")
            #endif
        }) { id, cell in
            Group {
                switch id {
                case "seduta":
                    // Sul telefono, e in Grande sul Mac, i giorni si guardano anche dalla fila in cima: cambiando giorno cambia solo ciò che sta sotto (revisione del 28-12).
                    MacTrainingSessionTile(active: active, next: next, preview: preview, day: shown ?? 0, strength: strength, weekHidden: hidden.contains("settimana"), cell: cell,
                                           edit: edit, all: { sheet = .session }, back: { picked = nil }, free: free, choose: dayIDs.count > 1 ? { sheet = .choose } : nil, days: DeskTouch.least > 0 || cell.span == .large ? days.filter { !$0.rest } : [], pick: pick,
                                           promote: { promote(shown ?? 0, next) })
                case "libera": FreeSessionTile(run: free)
                case "programma":
                    MacTrainingProgramTile(days: days, current: shown ?? 0, week: next["week"].int ?? 1, cycles: cycles, cell: cell, edit: { edit(program["id"].int ?? core.get("training.programs.list").array.first { $0["active"].bool }?["id"].int) }, pick: pick, all: { sheet = .days })
                case "genera": PlanGenerateTile(area: .strength, cell: cell, run: { nav.programGuide = true; nav.show(.trainPrograms); nav.newProgramRequest += 1 })
                case "muscoli": MacTrainingMusclesTile(cell: cell) { sheet = .muscles }
                case "esercizi": MacMyExercisesTile(cell: cell, load: { sheet = .load($0) })
                case "palestra": MacGymTile(cell: cell) { sheet = .gym }
                default: MacStrengthWeekTile(week: week, cell: cell)
                }
            }
            .deskUnfold(item: Binding(get: { sheet?.home == id ? sheet : nil }, set: { sheet = $0 }), title: Self.names[id] ?? id) { which in
                switch which {
                case .muscles: MacMuscleSheet { sheet = nil }
                case .load(let e): MacLoadSheet(exercise: e) { sheet = nil }
                case .gym: MacGymSettings { sheet = nil }
                case .session: MacTrainingListSheet(title: L10n.s(preview["name"].str), close: { sheet = nil }) { TrainingSessionTable(lines: MacTrainingPage.lines(preview, core)) }
                case .choose: MacTrainingListSheet(title: L10n.s("Prossima seduta"), close: { sheet = nil }) { MacNextChoices(next: next) { picked = nil; sheet = nil } }
                case .days:
                    MacTrainingListSheet(title: L10n.s(program["name"].str), close: { sheet = nil }) {
                        let training = days.filter { !$0.rest }
                        TrainingWeekStrip(week: next["week"].int ?? 1, cycles: cycles, done: training.filter(\.done).count, total: training.count)
                        TrainingDayList(days: days) { id in sheet = nil; pick(id) }
                    }
                }
            }
            .deskSnug()
        }
        .onAppear(perform: gym).onChange(of: nav.gym) { _, _ in gym() }
    }

    private func gym() {
        guard nav.gym else { return }
        nav.gym = false
        // Solo se è nascosto: rimetterlo quando c'è già lo sposterebbe in fondo e salverebbe una disposizione che nessuno ha scelto.
        if boards.layout(Self.board, Self.widgets).put(away: Self.widgets).contains(where: { $0.id == "palestra" }) { boards.change(Self.board, Self.widgets) { $0.add("palestra") } }
        sheet = .gym
    }
    /// La seduta che si guarda diventa la prossima, per una volta; quella del giro toglie la scelta fatta prima.
    private func promote(_ day: Int, _ next: J) {
        if core.perform("training.next.choose", day == next["turn"]["id"].int ? [:] : ["program_day_id": day]) != nil { picked = nil }
    }
    private func free() { if core.perform("training.workout.start", ["name": L10n.s("Seduta libera")]) != nil { nav.ask(.resume) } }
    private func edit(_ id: Int?) { nav.openProgram = id.map { "\($0)" }; nav.show(.trainPrograms) }

    /// Le sedute di forza di questo mese e del precedente: bastano per dire quando si sono fatte quelle del giro.
    private func recent() -> [J] {
        // Tolto il numero del giorno si arriva all'ultimo del mese prima, qualunque sia la sua lunghezza.
        [core.today, MacFmt.shift(core.today, days: -(Int(core.today.suffix(2)) ?? 1))].map { String($0.prefix(7)) }
            .flatMap { core.get("training.history.list", ["kind": "strength", "month": $0]).array }
    }
    private func planDays(_ program: J, _ next: J, _ shown: Int, _ history: [J], open: Int?) -> [TrainingDay] {
        let done = Set(next["done_ids"].array.compactMap(\.int))
        return program["days"].array.map { d in
            let id = d["id"].int ?? 0, made = done.contains(id)
            var when = id == open ? L10n.s("in corso") : id == next["day"]["id"].int ? L10n.s("prossima") : ""
            if made, let at = history.first(where: { $0["program_day_id"].int == id })?["started_at"].str { when = MacTrainingPage.when(at, today: core.today) }
            return TrainingDay(id: id, name: L10n.s(d["name"].str), when: when, done: made, rest: d["kind"].str == "rest", shown: id == shown && picked != nil)
        }
    }
}

/// Sedute, volume e tempo della settimana. I chili sono solo della forza: non si sommano a nient'altro.
struct MacStrengthWeekTile: View {
    let week: J
    let cell: DeskCell
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), n = week["strength_sessions"].int ?? 0, aim = week["planned"].int ?? 0
        let time = core.get("training.history.brief", ["from": week["from"].str]).array.filter { $0["area"].str == TrainArea.strength.rawValue }.reduce(0) { $0 + ($1["duration_s"].int ?? 0) }
        let start = TrainAreas.weekStart(core), first = MacFmt.shift(start, days: -7 * (MacTrainingPage.weeks - 1))
        let rows = TrainAreas.rows(core.get("training.history.brief", ["from": first]).array, .strength, core)
        DeskTile(icon: "calendar", title: "Settimana di forza", area: .training) {
            VStack(alignment: .leading, spacing: 3) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(aim > 0 ? String(localized: "\(n) di \(aim) sedute") : n == 1 ? L10n.s("1 seduta") : String(localized: "\(n) sedute")).deskType(.head, .semibold).monospacedDigit().deskLines(1)
                    Text(n == 0 ? L10n.s("Niente questa settimana") : "\(String(localized: "\(MacFmt.number(week["volume_kg"].double)) kg di volume")) · \(Fmt.duration(time))").deskType(.note).foregroundStyle(t.sub).monospacedDigit().deskLines(1)
                }.accessibilityElement(children: .combine)
                if !rows.isEmpty { TrainWeeksChart(rows: rows, from: first, load: true).padding(.top, 5) }
            }
        }
    }
}

// MARK: - La mia palestra

/// Attrezzi, bilanciere, dischi e recupero di base: prima stavano in Impostazioni.
struct MacGymTile: View {
    let cell: DeskCell
    let open: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), gear = core.get("training.gym.list").array, have = gear.filter { $0["available"].bool }.count
        let bar = core.setting("training.bar_kg"), rest = core.setting("training.rest_s"), plates = core.setting("training.plates")
        DeskTile(icon: "bench", title: "La mia palestra", area: .training, action: ("Modifica", "Modifica la mia palestra", open)) {
            VStack(alignment: .leading, spacing: 0) {
                line("Attrezzi", have == gear.count ? L10n.s("tutti") : String(localized: "\(have) su \(gear.count)"), t)
                line("Bilanciere", "\(bar.isEmpty ? "20" : bar) kg", t)
                line("Dischi", PlateText.shown(PlateText.read(plates.isEmpty ? MacPlatesField.base : plates)), t)
                line("Recupero", "\(rest.isEmpty ? "90" : rest) s", t)
            }
        }
    }
    private func line(_ name: String, _ value: String, _ t: CraftTheme) -> some View {
        HStack(spacing: 12) {
            Text(L10n.s(name)).deskType(.note).foregroundStyle(t.sub).fixedSize()
            Spacer(minLength: 0)
            Text(verbatim: value).deskType(.note, .semibold).monospacedDigit().deskLines(1).multilineTextAlignment(.trailing).help(value)
        }.deskLoose(26).accessibilityElement(children: .combine)
    }
}
struct MacGymSettings: View {
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("La mia palestra").deskType(.big, .semibold).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    field("Recupero di base (s)", "training.rest_s", "90"); field("Peso del bilanciere (kg)", "training.bar_kg", "20"); HStack { Text("Dischi (kg)").deskType(.body); Spacer(); MacPlatesField().accessibilityLabel("Dischi (kg)").accessibilityHint("Separati da punto e virgola") }
                    DeskLine(); MacPlatesTry()
                    DeskLine(); MacGymGear()
                }
            }
            HStack { Spacer(); Button("Chiudi", action: close).buttonStyle(.deskPrimary).deskCancel() }
        }.deskSheet(width: 520, height: 680, pad: 24, inside: 760)
    }
    private func field(_ title: String, _ key: String, _ fallback: String) -> some View {
        HStack { Text(L10n.s(title)).deskType(.body); Spacer(); MacSettingText(key: key, fallback: fallback).accessibilityLabel(L10n.s(title)) }
    }
}
