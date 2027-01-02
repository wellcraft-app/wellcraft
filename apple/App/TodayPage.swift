import SwiftUI

// La pagina Oggi, uguale su Mac e iPhone: che cosa fare adesso, che cosa resta, che cosa è già fatto, la settimana.
// I dati arrivano già scelti da `today.page`; qui ci sono solo le parole e il disegno. Nessun voto: un giorno senza segno è solo un giorno senza registrazioni.

/// Dove porta un'azione di Oggi. Ogni app la traduce nella propria navigazione.
enum TodayGo: Equatable {
    case resume, session(Int), appointment(Int), deadline(Int), meal(String), checkin
    case food, activity, measure, write, visit, weight
}

/// Le parole di una voce di `today.page`.
struct TodayEntry {
    let j: J
    var area: CraftArea { CraftArea(rawValue: j["area"].str) ?? .today }
    var kind: String { j["kind"].str }

    var title: String { kind == "checkin" ? L10n.s("Come va oggi?") : L10n.s(j["title"].str) }
    /// Nel riquadro «Adesso» l'inizio è sempre lo stesso: si riconosce senza leggere il resto.
    var nowTitle: String {
        switch kind {
        case "resume": return String(localized: "In corso: \(title)")
        case "deadline" where j["overdue"].bool: return String(localized: "Da chiudere: \(title)")
        case "appointment": return j["time"].string.map { String(localized: "Alle \($0): \(title)") } ?? String(localized: "Adesso: \(title)")
        default: return String(localized: "Adesso: \(title)")
        }
    }
    @MainActor var detail: String {
        switch kind {
        case "session":
            let n = j["exercises"].int ?? 0, s = j["sets"].int ?? 0
            let ex = n == 1 ? L10n.s("1 esercizio") : String(localized: "\(n) esercizi")
            return s > 0 ? ex + ", " + (s == 1 ? L10n.s("1 serie") : String(localized: "\(s) serie")) : ex
        case "resume": return L10n.s("La seduta è rimasta aperta")
        case "meal":
            if j["planned"].bool { return L10n.s("È nel tuo piano: conferma quello che mangi") }
            if let left = j["left_kcal"].double, let goal = j["goal_kcal"].double, NutVisibility(CoreStore.shared.get("nutrition.diary.day", ["date": CoreStore.shared.today])["goal"]).kcal { return NutritionWords.amount(goal - left, of: goal) }
            return L10n.s("Scrivi che cosa mangi")
        case "checkin": return L10n.s("Cinque domande, meno di un minuto")
        case "appointment": return j["place"].str
        case "deadline":
            guard j["overdue"].bool else { return L10n.s("Scade oggi") }
            return j["precision"].str == "month" ? L10n.s("Il mese è passato") : String(localized: "Era per il \(Fmt.date(j["due"].string))")
        default: return ""
        }
    }
    /// Quando, nella colonna di sinistra di «Più tardi». Un pasto non ha un'ora: ha un momento.
    var when: String {
        switch kind {
        case "meal": switch j["title"].str { case "Colazione": return L10n.s("Mattina"); case "Pranzo": return L10n.s("A pranzo"); default: return L10n.s("Sera") }
        case "deadline": return j["overdue"].bool ? L10n.s("Scadenza superata") : L10n.s("Oggi")
        default: return j["time"].string ?? L10n.s("Oggi")
        }
    }
    var action: String {
        switch kind {
        case "session": return "Inizia seduta"
        case "resume": return "Riprendi"
        case "meal": return j["planned"].bool ? "Conferma" : "Aggiungi"
        case "checkin": return "Rispondi"
        default: return "Apri"
        }
    }
    var go: TodayGo {
        let id = j["id"].int ?? 0
        switch kind {
        case "session": return .session(id)
        case "resume": return .resume
        case "appointment": return .appointment(id)
        case "deadline": return .deadline(id)
        case "meal": return .meal(j["title"].str)
        default: return .checkin
        }
    }
    /// L'attività di un allenamento; niente per uno sport libero, che ha già il suo nome.
    static func activity(_ kind: String, _ sport: String) -> String? {
        switch kind {
        case "strength": return L10n.s("Pesistica")
        case "stretch": return L10n.s("Mobilità")
        case "timer": return L10n.s("Timer")
        case "run": return L10n.s("Corsa")
        default: return sport == "run" ? L10n.s("Corsa") : nil
        }
    }
    /// «Mobilità, Mattina»; ma «Corsa del parco» resta così.
    static func named(_ what: String, _ name: String) -> String { name.localizedCaseInsensitiveContains(what) ? name : "\(what), \(name)" }
    /// Nella riga «Già fatto» bastano una o due parole.
    var short: String {
        switch kind {
        case "checkin": return L10n.s("check-in")
        case "measure": return L10n.s("misure")
        case "meal": return title.lowercased()
        // Il nome da solo («Mattina», «Facile») non dice che cosa si è fatto: prima l'attività.
        case "workout": return Self.activity(j["type"].str, j["sport"].str).map { Self.named($0, title) } ?? title
        case "entry": return L10n.s(TodayMindCard.labels[j["title"].str] ?? j["title"].str).lowercased()
        default: return title
        }
    }
}

/// «Adesso»: una cosa sola, con l'unico pulsante pieno della pagina.
struct TodayNow: View {
    let entry: TodayEntry?
    let go: (TodayGo) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), running = entry?.kind == "resume"
        let day = running ? core.get("training.workout.active")["program_day_id"].int : entry?.kind == "session" ? entry?.j["id"].int : nil
        // La scheda può essere appena stata cancellata, e la voce mostrata è ancora quella di prima: non è un errore da mostrare.
        let first = day.flatMap { try? core.read("training.workout.preview", ["program_day_id": $0]) }?["exercises"].array.first
        TileTitle(running ? "In corso" : "Adesso")
        HStack(spacing: 16) {
            // Il disegno del primo esercizio; con i caratteri molto grandi lascia il posto alle parole.
            if let first, !type.isAccessibilitySize {
                SessionFigure(exercise: first)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(entry?.title ?? L10n.s("Per oggi è tutto")).todayFont(22, .semibold).tracking(-0.6).fixedSize(horizontal: false, vertical: true)
                let d = entry?.detail ?? L10n.s("Non c’è altro in programma.")
                if !d.isEmpty { Text(d).todayFont(15).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
            }
        }
        if let entry {
            Button { go(entry.go) } label: {
                Text(L10n.s(entry.action)).todayFont(17, .semibold).foregroundStyle(t.onAction).multilineTextAlignment(.center).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 50).background(t.action, in: RoundedRectangle(cornerRadius: 16)).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle()).accessibilityLabel("\(L10n.s(entry.action)), \(entry.title)")
        }
    }
}

/// Il disegno del primo esercizio della seduta: lo stesso in Oggi e in Allenamento.
struct SessionFigure: View {
    let exercise: J
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        TAExerciseFigure(name: exercise["name"].str, muscle: exercise["muscle"].str).padding(5).frame(width: 92, height: 80)
            .background(t.dark ? t.ink.opacity(0.08) : t.background, in: RoundedRectangle(cornerRadius: 14)).accessibilityHidden(true)
    }
}

/// Le calorie e i macro di oggi, come la persona ha scelto di vederli. Solo ciò che è stato mangiato.
struct TodayKcal: View {
    let open: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), tint = t.accent(.nutrition)
        let day = core.get("nutrition.diary.day", ["date": core.today]), goal = day["goal"], sum = DayTotals.of(day)
        let shows = { (k: String) in goal.isNull || goal["visible"].string?.contains(k) ?? true }
        let kcal = sum["kcal"].double ?? 0, aim = goal["kcal"].double ?? 0
        HStack {
            TileTitle("Nutrizione")
            Spacer(minLength: 8)
            Button(action: open) { Text("Apri").todayFont(15, .semibold).foregroundStyle(tint).frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(Rectangle()) }
                .buttonStyle(CraftPressStyle()).accessibilityLabel("Apri Nutrizione")
        }.frame(minHeight: 32)
        let row = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(spacing: 20))
        row {
            if shows("kcal") {
                NutritionRing(kcal: kcal, aim: aim)
            }
            if shows("macros") {
                VStack(spacing: 12) {
                    ForEach([("Proteine", "protein"), ("Carboidrati", "carbs"), ("Grassi", "fat")], id: \.1) { m in bar(m.0, sum[m.1].double ?? 0, goal[m.1].double, tint, t) }
                }.frame(maxWidth: .infinity)
            }
        }
    }
    private func bar(_ name: String, _ v: Double, _ goal: Double?, _ tint: Color, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(L10n.s(name)).foregroundStyle(t.sub)
                Spacer(minLength: 4)
                Text(verbatim: Fmt.n(v, digits: 0) + (goal.map { " / \(Fmt.n($0, digits: 0))" } ?? "") + " g").fontWeight(.medium).monospacedDigit()
            }.todayFont(13).lineLimit(1).minimumScaleFactor(0.75)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(tint.opacity(0.16))
                    DrawIn { p in Capsule().fill(tint).frame(width: g.size.width * CGFloat(goal.map { $0 > 0 ? min(1, v / $0) : 0 } ?? 0) * p) }
                }
            }.frame(height: 7)
        }.accessibilityElement(children: .combine)
    }
}

/// «Più tardi» e «Già fatto».
struct TodayRest: View {
    let page: J
    let go: (TodayGo) -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let later = page["later"].array.map(TodayEntry.init), done = page["done"].array.map(TodayEntry.init)
        VStack(alignment: .leading, spacing: 0) {
            TileTitle("La giornata").padding(.bottom, 4)
            if !later.isEmpty {
                ForEach(Array(later.enumerated()), id: \.offset) { i, e in
                    if i > 0 { line(t) }
                    row(e, t)
                }
                if let n = page["more"].int, n > 0 {
                    Text(n == 1 ? L10n.s("E un’altra cosa, nella pagina della sua area.") : String(localized: "E altre \(n), nelle pagine delle loro aree.")).todayFont(13).foregroundStyle(t.sub).padding(.bottom, 12)
                }
            }
            if !done.isEmpty {
                if !later.isEmpty { line(t) }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    CraftIcon(name: "tick", size: 14).foregroundStyle(t.onAction).frame(width: 24, height: 24).background(t.action, in: Circle()).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }.accessibilityHidden(true)
                    Text(String(localized: "Già fatto: \(Self.words(done))")).todayFont(15).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                }.padding(.top, 16).padding(.bottom, 2)
            }
        }
    }
    static func words(_ done: [TodayEntry]) -> String {
        var seen = Set<String>()
        return done.map(\.short).filter { seen.insert($0).inserted }.joined(separator: " · ")
    }
    private func line(_ t: CraftTheme) -> some View { Rectangle().fill(t.rule).frame(height: 1).accessibilityHidden(true) }
    private func row(_ e: TodayEntry, _ t: CraftTheme) -> some View {
        HStack(spacing: 12) {
            Text(e.when).todayFont(14).foregroundStyle(t.sub).monospacedDigit().frame(width: 72, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(e.title).todayFont(16, .semibold).fixedSize(horizontal: false, vertical: true)
                if !e.detail.isEmpty { Text(e.detail).todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { go(e.go) } label: {
                Text(L10n.s(e.kind == "session" ? "Inizia" : e.action)).todayFont(15, .semibold).foregroundStyle(t.accent(e.area)).lineLimit(1).fixedSize()
                    .padding(.leading, 12).frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle()).accessibilityLabel("\(L10n.s(e.action)), \(e.title)")
        }.padding(.vertical, 6)
    }
}

/// «La tua settimana»: per ogni area, in quali giorni c'è qualcosa di registrato. Fatto o niente, senza conteggi e senza percentuali.
struct TodayWeekGrid: View {
    let week: J
    let today: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let days = week["days"].array.map(\.str)
        VStack(alignment: .leading, spacing: 8) {
            TileTitle("La tua settimana").padding(.bottom, 2)
            // Prima i nomi, interi; i giorni si dividono quello che resta.
            HStack(spacing: 6) {
                name("")
                ForEach(days, id: \.self) { d in
                    Text(Self.day(d)).todayFont(13, d == today ? .bold : .regular).foregroundStyle(d == today ? t.ink : t.sub).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
                }
            }.accessibilityHidden(true)
            ForEach(week["areas"].array, id: \.id) { a in
                let area = CraftArea(rawValue: a["area"].str) ?? .today, done = a["done"].array.map(\.bool)
                HStack(spacing: 6) {
                    name(L10n.s(area.title))
                    ForEach(Array(zip(days, done)), id: \.0) { d, on in cell(on, d == today, area, t) }
                }.accessibilityElement(children: .ignore).accessibilityLabel(L10n.s(area.title)).accessibilityValue(Self.spoken(days, done))
            }
        }
    }
    /// La colonna è larga quanto il nome più lungo, in ogni riga.
    private func name(_ s: String) -> some View {
        ZStack(alignment: .leading) {
            ForEach(week["areas"].array, id: \.id) { Text(L10n.s((CraftArea(rawValue: $0["area"].str) ?? .today).title)).hidden() }
            Text(verbatim: s)
        }.todayFont(14).lineLimit(1).fixedSize().padding(.trailing, 6)
    }
    private func cell(_ on: Bool, _ now: Bool, _ area: CraftArea, _ t: CraftTheme) -> some View {
        let s = RoundedRectangle(cornerRadius: 8)
        return s.fill(on ? t.accent(area) : t.ink.opacity(t.dark ? 0.10 : 0.05))
            .overlay { if on { CraftIcon(name: "tick", size: 14).foregroundStyle(t.dark ? Color(hex: 0x12151A) : .white) } else if now { s.strokeBorder(t.accent(area), lineWidth: 1.5) } }
            .frame(maxWidth: .infinity).frame(height: 27)
    }
    static func day(_ iso: String) -> String { CoreStore.dayFormatter.date(from: iso).map { Fmt.italian("EEE").string(from: $0).lowercased() } ?? "" }
    static func spoken(_ days: [String], _ done: [Bool]) -> String {
        let on = zip(days, done).filter(\.1).compactMap { CoreStore.dayFormatter.date(from: $0.0).map { Fmt.italian("EEEE").string(from: $0) } }
        return on.isEmpty ? L10n.s("Niente di registrato questa settimana") : String(localized: "Registrato: \(on.joined(separator: ", "))")
    }
}

/// Il record della settimana, con il suo disegno. Senza record non occupa posto.
struct TodayRecord: View {
    let record: J
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(spacing: 14) {
            CraftIcon(name: "record", size: 44).foregroundStyle(t.accent(.training)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(String(localized: "Record: \(L10n.s(record["name"].str)), \(Fmt.n(record["load_kg"].double, digits: 2)) kg × \(record["reps"].int ?? 0)")).todayFont(16, .semibold).fixedSize(horizontal: false, vertical: true)
                Text(CoreStore.dayFormatter.date(from: record["date"].str).map { Fmt.italian("EEEE").string(from: $0).capitalizedFirst } ?? "").todayFont(13).foregroundStyle(t.sub)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}
