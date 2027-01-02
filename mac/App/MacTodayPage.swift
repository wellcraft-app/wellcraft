import SwiftUI

/// Oggi sul Mac: sei riquadri per cominciare, ognuno solo se la sua area è in uso, e un catalogo da cui aggiungere
/// quelli delle altre pagine.
struct MacTodayPage: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @ObservedObject private var boards = DeskBoards.shared
    @ObservedObject private var sync = SyncModel.shared

    private static let own: [(id: String, area: CraftArea, name: String, about: String)] = {
        var l: [(id: String, area: CraftArea, name: String, about: String)] = [
            ("adesso", .training, "Prossimo allenamento", "La prossima seduta della tua scheda, con il comando per iniziarla."),
            ("kcal", .nutrition, "Nutrizione", "Calorie e macro di oggi."),
            ("diario", .mind, "Diario", "Il check-in di oggi, da fare qui."),
            ("settimana", .today, "La tua settimana", "In quali giorni hai registrato qualcosa, area per area."),
            ("giornata", .today, "La giornata", "Che cosa hai fatto oggi e che cosa resta."),
        ]
        #if os(macOS) || !WC_STORE
        l.insert(("salute", .health, "Salute", "Le prossime visite e scadenze, e le ultime cose registrate."), at: 3)
        #endif
        return l
    }()
    /// «Salute» c'è solo se c'è qualcosa in arrivo o di recente; gli altri se la loro area è in uso. Spenta un'area, i suoi riquadri tornano al loro posto riaccendendola.
    static func widgets(_ core: CoreStore, _ page: J) -> [DeskWidget] {
        let areas = MacShellRules.areas(core)
        var out: [DeskWidget] = []
        if areas.contains(.training) { out.append(DeskWidget("adesso", .tall, .large)) }
        if areas.contains(.nutrition) { out.append(DeskWidget("kcal", .tall, .large)) }
        if areas.contains(.mind) { out.append(DeskWidget("diario", .tall)) }
        #if os(macOS) || !WC_STORE
        if areas.contains(.health), MacTodayHealthTile.exists(core) { out.append(DeskWidget("salute", .small, .wide)) }
        #endif
        if !page["week"]["areas"].array.isEmpty { out.append(DeskWidget("settimana", .tall, .wide, start: .wide)) }
        return out + [DeskWidget("giornata", .full)] + TodayExtra.all(core).map(\.widget)
    }

    var body: some View {
        #if os(iOS)
        // Ogni minuto: quello che resta da fare segue l'ora. Sul Mac ci pensa la finestra.
        TimelineView(.periodic(from: .now, by: 60)) { _ in content }.modifier(SleepLook())
        #else
        content
        #endif
    }
    #if os(iOS)
    /// Sul telefono, sopra i riquadri: un archivio che non si legge, oppure il sonno stimato da confermare.
    private func lead(_ first: Bool, _ failure: CoreFailure?) -> AnyView? {
        if let failure { return AnyView(TodayErrorCard(message: failure.message) { core.refresh() }) }
        if first { return AnyView(TodayFirstRunCard()) }
        let held = !SyncHeldNote.list(sync, today: true).isEmpty || sync.troubleForToday != nil
        guard CraftArea.mind.isAvailable else { return held ? AnyView(VStack(spacing: 14) { SyncStopNote(today: true); SyncHeldNote(today: true) }) : nil }
        return held ? AnyView(VStack(spacing: 14) { SyncStopNote(today: true); SyncHeldNote(today: true); SleepProposal(invites: false) }) : AnyView(SleepProposal(invites: false))
    }
    private func load() -> (page: J, failure: CoreFailure?) {
        _ = core.revision
        if let e = core.openError { return (J(nil), e) }
        do { return (try core.read("today.page", ["date": core.today, "now": core.nowTime]), nil) }
        catch { return (J(nil), error as? CoreFailure ?? CoreFailure(code: "core", message: "Errore sconosciuto")) }
    }
    #else
    private func lead(_ first: Bool, _ failure: CoreFailure?) -> AnyView? {
        if first { return AnyView(TodayFirstRunCard()) }
        return SyncHeldNote.list(sync, today: true).isEmpty && sync.troubleForToday == nil ? nil : AnyView(VStack(spacing: 14) { SyncStopNote(today: true); SyncHeldNote(today: true) })
    }
    private func load() -> (page: J, failure: CoreFailure?) { (core.get("today.page", ["date": core.today, "now": core.nowTime]), nil) }
    #endif
    private var content: some View {
        let (page, failure) = load(), first = page["first_run"].bool
        let widgets = first || failure != nil ? [] : Self.widgets(core, page), seen = Set(boards.layout("today", widgets).shown(widgets).map(\.id))
        return DeskBoardPage(area: .today, title: "Oggi", detail: Self.title(core.today), place: .today, widgets: widgets, name: { Self.name($0, core) },
                      lead: lead(first, failure),
                      choices: AnyView(TodayCatalog(page: "today", widgets: widgets, own: Self.own.filter { o in widgets.contains { $0.id == o.id } }) { id, cell in AnyView(tile(id, cell, page, seen, preview: true)) }),
                      catalog: true, trail: { register.deskStay("registra con menu") }) { id, cell in tile(id, cell, page, seen, preview: false) }
    }
    @ViewBuilder private func tile(_ id: String, _ cell: DeskCell, _ page: J, _ seen: Set<String>, preview: Bool) -> some View {
        switch id {
        case "adesso": MacNextTile(page: page, cell: cell).deskSnug()
        case "kcal": MacKcalTile(cell: cell).deskSnug()
        case "diario": MacTodayJournalTile(cell: cell, preview: preview).deskSnug()
        #if os(macOS) || !WC_STORE
        case "salute": MacTodayHealthTile(cell: cell).deskSnug()
        #endif
        case "settimana": MacWeekTile(week: page["week"], record: page["record"], cell: cell).deskSnug()
        case "giornata": MacDayTile(page: page, now: page["now"].isNull ? nil : TodayEntry(j: page["now"]), seen: seen, cell: cell).deskSnug()
        default: TodayExtraTile(id: id, cell: cell, preview: preview).deskSnug()
        }
    }
    static func name(_ id: String, _ core: CoreStore) -> String {
        L10n.s(own.first { $0.id == id }?.name ?? TodayExtra.all(core).first { $0.id == id }?.name ?? id)
    }
    /// «Sabato 26 dicembre»: l'anno non serve, il giorno sì.
    static func title(_ day: String) -> String { CoreStore.dayFormatter.date(from: day).map { Fmt.italian("EEEE d MMMM").string(from: $0).capitalizedFirst } ?? "" }

    private var register: some View {
        let areas = MacShellRules.areas(core)
        return Menu {
            if areas.contains(.nutrition) { Button("Un pasto") { nav.ask(.food) } }
            if areas.contains(.training) { Button("Un’attività") { nav.ask(.activity) } }
            #if os(macOS) || !WC_STORE
            if areas.contains(.health) { Button("Una misura") { nav.ask(.measure) }; Button("Una visita o una scadenza") { nav.ask(.visit) } }
            #endif
            if areas.contains(.mind) { Button("Una pagina di Diario") { nav.ask(.write) } }
        } label: { Label("Registra", systemImage: "plus") }
    }
}

/// Il prossimo allenamento: sempre la prossima seduta della scheda, con il giorno se non è oggi. Il disegno del primo esercizio e
/// l'elenco, con quello che si è fatto l'ultima volta. Una seduta aperta viene prima. Grande: anche le altre sedute, da scegliere.
private struct MacNextTile: View {
    let page: J
    let cell: DeskCell
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), active = core.get("training.workout.active"), running = !active.isNull
        let next = core.get("training.next"), day = running ? active["program_day_id"].int : next["day"]["id"].int
        let preview = day.flatMap { try? core.read("training.workout.preview", ["program_day_id": $0]) } ?? J(nil)
        let list = preview["exercises"].array, title = running ? active["name"].str : next["day"]["name"].str, on = running ? nil : when(next)
        DeskTile(icon: "train", title: running ? "In corso" : "Prossimo allenamento", area: .training, action: ("Apri", "Apri Allenamento", { nav.show(.trainHome) })) {
            if !running, next.isNull {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Nessuna scheda attiva").deskType(.big, .semibold).tracking(-0.6)
                    Text("Con una scheda, qui trovi ogni volta la seduta che viene dopo.").deskType(.body).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { nav.show(.trainPrograms); nav.newProgramRequest += 1 } label: { Text("Crea una scheda").frame(maxWidth: .infinity) }.buttonStyle(DeskButtonStyle(kind: .primary, tall: true))
                }
            } else {
                let pick = cell.span == .large && !running, beside = pick && cell.inside > 560
                let shape = beside ? AnyLayout(HStackLayout(alignment: .top, spacing: 32)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
                shape {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 18) {
                        if let e = list.first {
                            TAExerciseFigure(name: e["name"].str, muscle: e["muscle"].str).padding(5).frame(width: 92, height: 80).background(t.dark ? t.ink.opacity(0.08) : t.background, in: RoundedRectangle(cornerRadius: 14))
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: L10n.s(title)).deskType(.big, .semibold).tracking(-0.6).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            if let on { Text(verbatim: on).deskType(.note, .semibold).foregroundStyle(t.accent(.training)) }
                            Text(verbatim: details(running, list, preview)).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if list.isEmpty { Spacer(minLength: 8) } else { rows(list, t).padding(.top, 8).padding(.bottom, 10).frame(maxHeight: .infinity, alignment: .top) }
                    Button { nav.ask(running ? .resume : .session(day ?? 0)) } label: { Text(running ? "Riprendi" : "Inizia seduta").frame(maxWidth: .infinity) }
                        .buttonStyle(DeskButtonStyle(kind: on == nil ? .primary : .normal, tall: true)).accessibilityLabel("\(L10n.s(running ? "Riprendi" : "Inizia seduta")), \(L10n.s(title))")
                }.frame(maxWidth: .infinity)
                if pick { MacNextChoices(next: next).frame(maxWidth: .infinity, alignment: .topLeading) }
                }
            }
        }
    }
    /// Quando tocca, se non è oggi. La scheda è una sequenza, non un calendario: si dice il primo giorno in cui viene, contando il riposo
    /// e le sedute già fatte in questa settimana.
    private func when(_ next: J) -> String? {
        let entries = [page["now"]] + page["later"].array
        if entries.contains(where: { $0["kind"].str == "session" }) { return nil }
        let week = core.get("training.history.week", ["date": core.today]), planned = week["planned"].int ?? 0
        let done = page["done"].array.contains { $0["kind"].str == "workout" }
        var ahead = max(1, (done ? 1 : 0) + (next["rest_first"].isNull ? 0 : 1))
        if planned > 0, (week["strength_sessions"].int ?? 0) >= planned { ahead = max(ahead, 7 - MacFmt.daysBetween(TrainAreas.weekStart(core), core.today)) }
        if ahead == 1 { return L10n.s("Da domani") }
        let d = MacFmt.shift(core.today, days: ahead)
        return CoreStore.dayFormatter.date(from: d).map { String(localized: "Da \(Fmt.italian("EEEE d MMMM").string(from: $0))") }
    }
    private func details(_ running: Bool, _ list: [J], _ preview: J) -> String {
        if running { return L10n.s("La seduta è rimasta aperta") }
        let n = list.count, s = list.reduce(0) { $0 + ($1["sets"].int ?? 0) }, m = preview["estimated_min"].int ?? 0
        return [n == 1 ? L10n.s("1 esercizio") : String(localized: "\(n) esercizi"), s == 0 ? nil : s == 1 ? L10n.s("1 serie") : String(localized: "\(s) serie"),
                // Si va a capo fra una cosa e l'altra, non fra «circa» e il numero.
                m > 0 ? String(localized: "circa \(m) minuti") : nil].compactMap { $0?.replacingOccurrences(of: " ", with: "\u{00A0}") }.joined(separator: " · ")
    }
    private func rows(_ list: [J], _ t: CraftTheme) -> some View {
        let fit = max(1, cell.rows(37, less: 88 + 8 + 10 + 50)), shown = list.count <= fit ? list : Array(list.prefix(fit))
        let lines = shown.enumerated().map { i, e in TrainingLine(position: i, exercise: e, last: core.get("training.exercises.sessions", ["id": e["exercise_id"].int ?? 0]).array.last { !$0["imported"].bool } ?? J(nil)) }, past = LastTime.any(lines)
        return VStack(spacing: 0) {
            if past { LastTime() }
            ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                if i > 0 { DeskLine() }
                DeskPair {
                    Text(line.name).deskType(.body, .medium).deskLines(DeskTouch.least > 0 ? 2 : 1).fixedSize(horizontal: false, vertical: DeskTouch.least > 0)
                } second: {
                    Text(verbatim: LastTime.value(line, past)).deskType(.note).foregroundStyle(t.sub).monospacedDigit().fixedSize()
                }.deskHeight(36).accessibilityElement(children: .ignore).accessibilityLabel(line.spoken)
            }
        }
    }
}

/// Le sedute della scheda: si tocca quella da fare la prossima volta. Vale una volta, poi riprende il giro; toccando quella del giro si annulla.
struct MacNextChoices: View {
    let next: J
    var done: () -> Void = {}
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), turn = next["turn"]["id"].int, now = next["day"]["id"].int
        let days = core.get("training.programs.get", ["id": next["program_id"].int ?? 0])["days"].array.filter { $0["kind"].str != "rest" }
        VStack(alignment: .leading, spacing: 0) {
            Text("Quale fai la prossima volta?").deskType(.body, .semibold).accessibilityAddTraits(.isHeader)
            Text("Vale una volta sola, poi la scheda riprende da dove era.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 2).padding(.bottom, 8)
            ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                let id = d["id"].int, on = id == now, n = d["exercises"].array.count, name = L10n.s(d["name"].str)
                let about = id == turn ? L10n.s("Tocca a questa") : n == 1 ? L10n.s("1 esercizio") : String(localized: "\(n) esercizi")
                if i > 0 { DeskLine() }
                Button { if on || core.perform("training.next.choose", id == turn ? [:] : ["program_day_id": id ?? 0]) != nil { done() } } label: {
                    HStack(spacing: 12) {
                        CraftIcon(name: "tick", size: 18).foregroundStyle(t.accent(.training)).opacity(on ? 1 : 0).frame(width: 20)
                        DeskPair { Text(verbatim: name).deskType(.body, on ? .semibold : .medium).deskLines(1) } second: { Text(verbatim: about).deskType(.note).foregroundStyle(t.sub).fixedSize() }
                    }.deskHeight(40).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel("\(name), \(about)").accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// Il check-in di oggi, fatto qui. Una volta salvato si legge solo «Fatto»: risposte e testi restano nel Diario.
private struct MacTodayJournalTile: View {
    let cell: DeskCell
    var preview = false
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var open = OpenDrafts.shared
    @State private var editing = false
    var body: some View {
        let saved = core.get("mind.checkin.get", ["date": core.today])["checkin"]
        if !preview, saved.isNull || editing || nav.mindDrafts[core.today] != nil {
            MacJournalCheckin(date: core.today, saved: saved, editing: $editing, cell: cell).id("\(core.today) \(open.era)")
        } else {
            let t = CraftTheme(dark: scheme == .dark)
            DeskTile(icon: "mind", title: "Diario", area: .mind, action: ("Apri", "Apri il Diario", { nav.show(.mindHome) })) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 14) {
                        CraftIcon(name: saved.isNull ? "mind" : "tick", size: 26).foregroundStyle(t.dark ? Color(hex: 0x12151A) : .white).frame(width: 52, height: 52).background(t.accent(.mind), in: Circle()).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(saved.isNull ? "Check-in di oggi" : "Check-in fatto").deskType(.big, .semibold).tracking(-0.6)
                            Text(saved.isNull ? "Cinque domande, meno di un minuto" : "Le risposte restano nel Diario.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                        }
                    }.accessibilityElement(children: .combine)
                    Spacer(minLength: 12)
                    VStack(spacing: 0) {
                        go("Scrivi", "pencil", "Una pagina, un ricordo, un pensiero", t) { nav.write("journal.free") }
                        DeskLine()
                        go("Medita", "lungs", "Una pausa o un percorso guidato", t) { nav.pause(nil) }
                        DeskLine()
                        go("Cambia il check-in", "swap", "Riapre le cinque domande", t) { editing = true }
                    }
                }
            }
        }
    }
    private func go(_ title: String, _ icon: String, _ about: String, _ t: CraftTheme, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 12) {
                CraftIcon(name: icon, size: 19).foregroundStyle(t.accent(.mind)).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) { Text(L10n.s(title)).deskType(.body, .medium); Text(L10n.s(about)).deskType(.note).foregroundStyle(t.sub).lineLimit(1) }
                Spacer(minLength: 4)
                CraftIcon(name: "chev", size: 14).foregroundStyle(t.sub)
            }.deskHeight(54).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(L10n.s(title)).accessibilityHint(L10n.s(about))
    }
}

/// Le calorie e i macro di oggi, come la persona ha scelto di vederli. Grande: anche i pasti, a fianco o sotto se è stretto.
private struct MacKcalTile: View {
    let cell: DeskCell
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), tint = t.accent(.nutrition), stacked = DeskTouch.least > 0 && type.isAccessibilitySize
        let day = core.get("nutrition.diary.day", ["date": core.today]), goal = day["goal"], sum = DayTotals.of(day)
        let shows = { (k: String) in goal.isNull || goal["visible"].string?.contains(k) ?? true }
        let kcal = sum["kcal"].double ?? 0, aim = goal["kcal"].double ?? 0
        let big = cell.span == .large, wide = big && cell.inside > 560, ring: CGFloat = stacked ? 190 : !cell.tall || DeskTouch.least > 0 ? 124 : wide ? 200 : min(176, max(124, cell.inside * 0.46))
        DeskTile(icon: "food", title: "Nutrizione", area: .nutrition, action: ("Apri", "Apri Nutrizione", { nav.show(.nutHome) })) {
            VStack(alignment: .leading, spacing: 0) {
                let shape = stacked ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: wide ? 26 : 18))
                shape {
                    if shows("kcal") {
                        ZStack {
                            if aim > 0 { MacRing(value: kcal, goal: aim, tint: tint) }
                            VStack(spacing: 1) {
                                Text(NutritionWords.kcal(kcal)).deskType(.big, .semibold).tracking(-0.6).monospacedDigit()
                                Text(aim > 0 ? String(localized: "di \(NutritionWords.kcal(aim)) kcal") : L10n.s("kcal oggi")).deskType(.note).foregroundStyle(t.sub)
                            }
                        }.dynamicTypeSize(...DynamicTypeSize.accessibility1).frame(width: ring, height: ring).padding(6).accessibilityElement(children: .combine)
                    }
                    if shows("macros") {
                        VStack(spacing: 14) {
                            ForEach([("Proteine", "protein"), ("Carboidrati", "carbs"), ("Grassi", "fat")], id: \.1) { m in MacMacroBar(name: m.0, value: sum[m.1].double ?? 0, goal: goal[m.1].double, tint: tint) }
                        }.frame(maxWidth: .infinity)
                    }
                    if wide { meals(day, t).frame(maxWidth: .infinity) }
                }.frame(maxHeight: .infinity)
                // Sul Mac anche in Piccolo, quando è alto: altrimenti attorno all'anello resta solo spazio vuoto (revisione del 28-12).
                if !wide, big || cell.tall && DeskTouch.least == 0 { meals(day, t).padding(.top, 12) }
                if day["imported"]["counts"].bool { Text("Totale importato").deskType(.note).foregroundStyle(t.sub).padding(.top, 6) }
                if aim == 0 {
                    Button("Scegli un obiettivo") { nav.show(.nutHome) }.buttonStyle(.deskLink)
                }
            }
        }
    }
    private func meals(_ day: J, _ t: CraftTheme) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(day["meals"].array.enumerated()), id: \.offset) { i, m in
                if i > 0 { DeskLine() }
                // Chi ha nascosto le calorie non le trova neanche qui: resta se il pasto è registrato o previsto.
                let shown = NutVisibility(day["goal"]).kcal, k = m["eaten_kcal"].double ?? 0, next = m["planned_kcal"].double ?? 0
                HStack { Text(L10n.s(m["meal"].str)).deskType(.body, .medium); Spacer(); Text(k > 0 ? (shown ? String(localized: "\(NutritionWords.kcal(k)) kcal") : L10n.s("Registrato")) : next > 0 ? (shown ? String(localized: "\(NutritionWords.kcal(next)) pianificate") : L10n.s("Nel tuo piano")) : "—").deskType(.note).foregroundStyle(t.sub).monospacedDigit() }.deskHeight(36).accessibilityElement(children: .combine)
            }
        }
    }
}

/// La settimana per area: in quali giorni c'è qualcosa di registrato. Nessun conteggio e nessuna percentuale.
private struct MacWeekTile: View {
    let week: J, record: J
    let cell: DeskCell
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    /// Sul telefono il nome dell'area sta accanto ai segni; se è stretto o i caratteri sono grandi, sopra.
    private var above: Bool { DeskTouch.least > 0 && cell.inside <= 560 && (cell.inside < 296 || type > .xLarge) }
    private var big: Bool { cell.span == .wide }
    private var beside: Bool { cell.inside > 560 || big && !above || DeskTouch.least > 0 && !above }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), days = week["days"].array.map(\.str), size: CGFloat = DeskTouch.least > 0 && above ? 30 : 24
        DeskTile(icon: "calendar", title: "La tua settimana") {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    HStack(spacing: DeskTouch.least > 0 ? 4 : 6) {
                        name(nil, t)
                        ForEach(days, id: \.self) { d in Text(TodayWeekGrid.day(d).prefix(1).uppercased()).deskType(.note, d == core.today ? .bold : .regular).foregroundStyle(d == core.today ? t.ink : t.sub).dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(maxWidth: .infinity) }
                    }.frame(minHeight: 26, maxHeight: .infinity).accessibilityHidden(true)
                    ForEach(week["areas"].array, id: \.id) { a in
                        let area = CraftArea(rawValue: a["area"].str) ?? .today, done = a["done"].array.map(\.bool)
                        VStack(alignment: .leading, spacing: 4) { if above { Text(L10n.s(area.title)).deskType(.note, .medium).padding(.top, 6) }
                        HStack(spacing: DeskTouch.least > 0 ? 4 : 6) {
                            name(area, t)
                            ForEach(Array(zip(days, done)), id: \.0) { d, on in dot(on, d == core.today, t.accent(area), size, t).frame(maxWidth: .infinity) }
                        } }.frame(minHeight: size + 8, maxHeight: .infinity).accessibilityElement(children: .ignore).accessibilityLabel(L10n.s(area.title)).accessibilityValue(TodayWeekGrid.spoken(days, done))
                    }
                }
                if big, !record.isNull { DeskLine().padding(.vertical, 8); TodayRecord(record: record) }
            }
        }
    }
    /// Il segno dell'area; dove c'è posto, anche il nome.
    private func name(_ a: CraftArea?, _ t: CraftTheme) -> some View {
        HStack(spacing: DeskTouch.least > 0 ? 7 : 10) {
            CraftIcon(name: a?.icon ?? "calendar", size: 19).foregroundStyle(t.accent(a ?? .today)).opacity(a == nil ? 0 : 1)
            if beside { Text(L10n.s(a?.title ?? "")).deskType(DeskTouch.least > 0 ? .note : .body, .medium).lineLimit(1).frame(width: 96, alignment: .leading) }
        }.help(L10n.s(a?.title ?? "")).fixedSize()
    }
    private func dot(_ on: Bool, _ now: Bool, _ tint: Color, _ size: CGFloat, _ t: CraftTheme) -> some View {
        Circle().fill(on ? tint : now ? tint.opacity(0.12) : t.ink.opacity(t.dark ? 0.10 : 0.06))
            .overlay { if on { CraftIcon(name: "tick", size: size * 0.63).foregroundStyle(t.dark ? Color(hex: 0x12151A) : .white).lightsUp(after: 0.2) } else if now { Circle().strokeBorder(tint, lineWidth: 2) } }
            .frame(width: size, height: size)
    }
}

/// La giornata: il righello con quello che c'è, e sotto le voci fatte e da fare.
private struct MacDayTile: View {
    let page: J
    let now: TodayEntry?
    /// I riquadri che si vedono: la seduta e il check-in, se hanno il loro, qui non si ripetono.
    let seen: Set<String>
    let cell: DeskCell
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    private func twice(_ e: TodayEntry) -> Bool { ["session", "resume"].contains(e.kind) ? seen.contains("adesso") : e.kind == "checkin" && seen.contains("diario") }

    private struct Item: Identifiable { let id: Int; let entry: TodayEntry; let done: Bool }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let day = core.get("today.day", ["date": core.today, "now": core.nowTime])
        let done = page["done"].array.map(TodayEntry.init), later = ((now.map { [$0] } ?? []) + page["later"].array.map(TodayEntry.init)).filter { !twice($0) }
        let across = max(1, Int((cell.inside + 10) / 262)), room = across * max(2, Int((cell.inner - 66) / 54))
        // Prima quello che resta da fare; delle cose fatte, le ultime che ci stanno. Le altre sono scritte accanto al titolo.
        let open = later.prefix(room), kept = done.suffix(room - open.count), rest = done.dropLast(kept.count)
        let items = (kept.map { ($0, true) } + open.map { ($0, false) }).enumerated().map { Item(id: $0.offset, entry: $0.element.0, done: $0.element.1) }
        let more = (page["more"].int ?? 0) + later.count - open.count
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                DeskGlyph(name: "timer", area: .today, size: 32)
                Text("La giornata").deskType(.head, .semibold).tracking(-0.3).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                if cell.inside > 560 { summary(Array(rest), more, t) }
            }.deskHeight(32)
            if cell.inside <= 560, !rest.isEmpty || more > 0 { summary(Array(rest), more, t).padding(.top, 6) }
            MacDayRuler(ruler: day["ruler"]).padding(.horizontal, 8).padding(.top, 2)
            if items.isEmpty { Text("Oggi non c’è ancora niente di registrato.").deskType(.body).foregroundStyle(t.sub).padding(.top, 8) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0, alignment: .leading), count: min(across, max(1, items.count))), alignment: .leading, spacing: 8) {
                ForEach(items) { row($0, day, first: $0.id % across == 0, t) }
            }.padding(.top, 8)
        }.frame(maxHeight: .infinity, alignment: .top).padding(.vertical, DeskTileMetrics.pad).padding(.horizontal, DeskTileMetrics.side).foregroundStyle(t.ink)
    }
    /// Quello che non ci sta: accanto al titolo, o sotto se il riquadro è stretto.
    private func summary(_ rest: [TodayEntry], _ more: Int, _ t: CraftTheme) -> some View {
        Text([rest.isEmpty ? nil : String(localized: "Già fatto: \(TodayRest.words(rest))"),
                      more == 0 ? nil : more == 1 ? L10n.s("E un’altra cosa, nella pagina della sua area.") : String(localized: "E altre \(more), nelle pagine delle loro aree.")].compactMap { $0 }.joined(separator: " · "))
                    .deskType(.note).foregroundStyle(t.sub).lineLimit(cell.inside > 560 ? 1 : 3)
    }
    private func row(_ i: Item, _ day: J, first: Bool, _ t: CraftTheme) -> some View {
        let e = i.entry
        return HStack(spacing: 12) {
            if !first { Rectangle().fill(t.rule).frame(width: 1, height: 38).padding(.trailing, 6).accessibilityHidden(true) }
            DeskGlyph(name: e.area.icon, area: e.area, size: 32)
            let words = VStack(alignment: .leading, spacing: 1) {
                Text(i.done ? e.short.capitalizedFirst : e.title).deskType(.body, .semibold).deskLines(1)
                Text(under(i, day)).deskType(.note).foregroundStyle(t.sub).monospacedDigit().deskLines(1)
            }
            if i.done { words; Spacer(minLength: 4); CraftIcon(name: "tick", size: 18).foregroundStyle(t.accent(e.area)).accessibilityHidden(true) }
            else {
                DeskPair(least: 4) { words } second: {
                    Button(L10n.s(e.kind == "session" ? "Inizia" : e.action)) { nav.ask(e.go) }.buttonStyle(.deskLink).fixedSize().accessibilityLabel("\(L10n.s(e.action)), \(e.title)")
                }
            }
        }.padding(.trailing, 14).deskHeight(44).environment(\.deskArea, e.area).accessibilityElement(children: i.done ? .combine : .contain).accessibilityValue(i.done ? L10n.s("Fatto") : "")
    }
    private func under(_ i: Item, _ day: J) -> String {
        let e = i.entry
        guard i.done else { return e.kind == "meal" && e.j["planned"].bool ? L10n.s("Nel tuo piano") : e.kind == "checkin" ? L10n.s("Cinque domande") : e.kind == "deadline" ? e.when : [e.when, e.kind == "meal" ? "" : e.detail].filter { !$0.isEmpty }.joined(separator: " · ") }
        let kcal = e.kind == "meal" && NutVisibility(core.get("nutrition.diary.day", ["date": core.today])["goal"]).kcal ? day["timeline"].array.first { $0["kind"].str == "meal" && $0["title"].str == e.j["title"].str }?["kcal"].double : nil
        let s = [e.j["time"].string, kcal.map { "\(NutritionWords.kcal($0)) kcal" }].compactMap { $0 }.joined(separator: " · ")
        return s.isEmpty ? L10n.s("Fatto oggi") : s
    }
}

/// Il righello dalle 6 alle 22: pieno ciò che è registrato, tratteggiato ciò che è previsto.
private struct MacDayRuler: View {
    let ruler: J
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), now = ruler["now"]
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .topLeading) {
                Path { p in
                    p.move(to: .init(x: 0, y: 32)); p.addLine(to: .init(x: w, y: 32))
                    for i in 0...64 { let x = w * Double(i) / 64; p.move(to: .init(x: x, y: 32)); p.addLine(to: .init(x: x, y: i % 8 == 0 ? 41 : 38)) }
                }.stroke(t.edge.opacity(0.7), lineWidth: 1)
                ForEach(0..<9, id: \.self) { i in Text(verbatim: String(format: "%02d", 6 + i * 2)).deskType(.axis).foregroundStyle(t.sub).monospacedDigit().position(x: w * Double(i) / 8, y: 50) }
                ForEach(Array(ruler["events"].array.enumerated()), id: \.offset) { _, e in
                    let planned = e["planned"].bool, tint = t.accent(CraftArea(rawValue: e["area"].str) ?? .nutrition)
                    Circle().fill(planned ? t.surface : tint).overlay(Circle().strokeBorder(tint, style: StrokeStyle(lineWidth: 2, dash: planned ? [3, 2.5] : [])))
                        .frame(width: 14, height: 14).padding(3).background(t.surface, in: Circle()).position(x: w * (e["pos"].double ?? 0), y: 32)
                }
                if !now.isNull, now["in_range"].bool {
                    let x = w * (now["pos"].double ?? 0)
                    Rectangle().fill(t.action).frame(width: 2, height: 22).position(x: x, y: 27)
                    Text(now["time"].str).deskType(.note, .semibold).monospacedDigit().foregroundStyle(t.onAction).padding(.horizontal, 9).frame(height: 21).background(t.action, in: RoundedRectangle(cornerRadius: 7)).position(x: min(max(x, 24), w - 24), y: 10)
                }
            }
        }.frame(height: 58).dynamicTypeSize(...DynamicTypeSize.xLarge).accessibilityHidden(true)
    }
}
