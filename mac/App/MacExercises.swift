import SwiftUI

// Gli esercizi fatti dalla persona: il riquadro con i più eseguiti e la pagina con tutti. Una lettura sola del nucleo
// (`training.exercises.mine`): si contano le sedute, senza riscaldamento. Nessun giudizio: carichi e date come sono stati registrati.

/// Che cosa si guarda di un esercizio nel tempo.
enum ExerciseMeasure: String, CaseIterable, Identifiable {
    case load = "load_kg", max = "e1rm", volume = "volume_kg", reps = "reps_total"
    var id: String { rawValue }
    var title: String { switch self { case .load: return "Carico"; case .max: return "Massimale stimato"; case .volume: return "Volume"; case .reps: return "Ripetizioni" } }
    var unit: String { self == .reps ? L10n.s("rip.") : "kg" }
    /// A corpo libero non ci sono chili: restano le ripetizioni.
    static func of(_ e: J) -> [ExerciseMeasure] { loaded(e) ? allCases : [.reps] }
    static func loaded(_ e: J) -> Bool { e["points"].array.contains { ($0["load_kg"].double ?? 0) > 0 } }
}

/// Il periodo che si guarda, in giorni; zero: sempre.
enum TrainPeriod { static let options: [(Int, String)] = [(28, "4 settimane"), (91, "3 mesi"), (182, "6 mesi"), (0, "Sempre")]
    @MainActor static func from(_ days: Int, _ core: CoreStore) -> [String: Any] { days > 0 ? ["from": MacFmt.shift(core.today, days: -days)] : [:] }
}

@MainActor enum ExerciseText {
    static func name(_ e: J) -> String { e["custom"].bool ? e["name"].str : L10n.s(e["name"].str) }
    static func times(_ e: J) -> String { let all = e["sessions"].int ?? 0, more = e["points"].array.filter { $0["imported"].bool }.count, n = all - more
        let done = n == 0 && more > 0 ? "" : n == 1 ? L10n.s("1 seduta") : String(localized: "\(n) sedute")
        return [done, more == 0 ? "" : more == 1 ? L10n.s("1 totale importato") : String(localized: "\(more) totali importati")].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    /// La serie migliore di una seduta: «62,5 kg × 8», «20 kg × 10 per lato», «11 rip.».
    static func best(_ p: J) -> String {
        // Di un totale importato si conosce al più il carico più alto, non la serie.
        if p["imported"].bool { return p["load_kg"].double.map { String(localized: "carico più alto \(Fmt.kg($0))") } ?? p["reps_total"].int.map { String(localized: "\($0) rip.") } ?? p["volume_kg"].double.map { String(localized: "volume \(MacFmt.number($0)) kg") } ?? "—" }
        let reps = p["reps"].int ?? 0, kg = p["load_kg"].double ?? 0
        guard kg > 0 else { return String(localized: "\(reps) rip.") }
        return "\(Fmt.kg(kg)) × \(reps)" + (p["per_side"].bool ? " " + L10n.s("per lato") : "")
    }
    static func chart(_ e: J, _ m: ExerciseMeasure) -> [DeskChartPoint] { DeskChart.points(e["points"].array, date: { $0["date"].str }, value: m.rawValue) }
}

/// Linea piccola senza assi: solo la forma, e solo con almeno due sedute.
struct Sparkline: View {
    let values: [Double]
    let tint: Color
    var body: some View {
        GeometryReader { g in
            let low = values.min() ?? 0, high = values.max() ?? 0, span = high - low
            Path { p in
                for (i, v) in values.enumerated() {
                    let at = CGPoint(x: g.size.width * CGFloat(i) / CGFloat(max(1, values.count - 1)), y: span > 0 ? g.size.height * (1 - CGFloat((v - low) / span)) : g.size.height / 2)
                    if i == 0 { p.move(to: at) } else { p.addLine(to: at) }
                }
            }.stroke(tint, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }.accessibilityHidden(true)
    }
}

/// Una riga dell'elenco: nome, quante sedute, la linea, l'ultimo carico.
private struct ExerciseRow: View {
    let e: J
    let on: Bool
    var room: CGFloat = 400
    /// Con lo spazio per due righe, le sedute vanno sotto il nome.
    var two = false
    /// Sul telefono: la riga si apre qui sotto. La freccia dice che si tocca e se è aperta.
    var open: Bool?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), white = TrainingWeekStrip.onAccent(t)
        let m = ExerciseMeasure.of(e)[0], values = e["points"].array.compactMap { $0[m.rawValue].double }
        let below = DeskTouch.least > 0 && type.isAccessibilitySize
        let layout = below ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 10) {
                    Text(verbatim: ExerciseText.name(e)).deskType(.body, .medium).deskName().help(ExerciseText.name(e))
                    // Con il testo molto grande la riga va in colonna: la freccia resta accanto al nome, grande quanto lui.
                    if below, let open { arrow(open, 26, t) }
                }
                if two { Text(ExerciseText.times(e)).deskType(.note).foregroundStyle(on ? white : t.sub).monospacedDigit().deskLines(1) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !two, room > 420 { Text(ExerciseText.times(e)).deskType(.note).foregroundStyle(on ? white : t.sub).monospacedDigit().fixedSize() }
            // Una seduta sola non ha un andamento: il posto resta vuoto.
            Group { if values.count > 1 { Sparkline(values: values, tint: on ? white : t.accent(.training)) } else if !below { Color.clear } }.frame(width: below ? 120 : 48, height: below ? (values.count > 1 ? 32 : 0) : 16)
            Text(verbatim: ExerciseText.best(e["last"])).deskType(.note, .semibold).monospacedDigit().lineLimit(1).frame(minWidth: room > 380 ? 136 : open == nil ? 88 : 76, alignment: .trailing).fixedSize()
            if !below, let open { arrow(open, 14, t) }
        }
        .foregroundStyle(on ? white : t.ink).padding(.horizontal, 10).padding(.vertical, below ? 10 : 0).frame(maxHeight: .infinity)
        .background(on ? t.accent(.training) : .clear, in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
    }
    private func arrow(_ open: Bool, _ size: CGFloat, _ t: CraftTheme) -> some View {
        CraftIcon(name: "down", size: size).foregroundStyle(t.sub).rotationEffect(.degrees(open ? 180 : 0)).accessibilityHidden(true)
    }
}

// MARK: - Il riquadro

struct MacMyExercisesTile: View {
    let cell: DeskCell
    let load: (Int) -> Void
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    @AppStorage("desk.esercizi.quanti") private var most = 5
    @AppStorage("desk.esercizi.giorni") private var days = 91
    @State private var chosen: Int?
    @State private var measure = ExerciseMeasure.load

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let all = core.get("training.exercises.mine", TrainPeriod.from(days, core)).array, big = cell.span == .large, wide = big && cell.inside > 620
        // Dove il grafico non sta a fianco, sta sotto la riga: Piccolo parte con le righe chiuse, Grande con la prima aperta.
        let folds = DeskTouch.least > 0 || big && !wide
        let controls: CGFloat = 40, two = most == 5 && cell.inner - controls >= 5 * 46, row: CGFloat = two ? 46 : 30, fit = min(most, max(1, Int((cell.inner - controls) / row))), list = Array(all.prefix(fit))
        let now = list.first { $0["id"].int == chosen } ?? list.first
        DeskTile(icon: "week", title: "I tuoi esercizi", area: .training, action: ("Tutti gli esercizi", "Tutti gli esercizi", { nav.exercise = nil; nav.show(.trainExercises) })) {
            VStack(alignment: .leading, spacing: 0) {
                DeskMenus(high: controls - 8) {
                    DeskPick { Picker("Quanti", selection: $most) { Text("I primi 5").tag(5); Text("I primi 10").tag(10) } }.fixedSize()
                    DeskPick { Picker("Periodo", selection: $days) { ForEach(TrainPeriod.options, id: \.0) { Text(L10n.s($0.1)).tag($0.0) } } }.fixedSize()
                    Spacer(minLength: 0)
                    if wide, let now, ExerciseMeasure.of(now).count > 1 { DeskPick { Picker("Misura", selection: $measure) { ForEach(ExerciseMeasure.of(now)) { Text(L10n.s($0.title)).tag($0) } } }.fixedSize() }
                }.padding(.bottom, 8)
                if list.isEmpty { DeskEmpty(text: days > 0 ? "Nessun esercizio fatto in questo periodo." : "Compaiono dopo la prima seduta, dal più eseguito.") }
                else {
                    HStack(alignment: .top, spacing: 26) {
                        VStack(spacing: 0) {
                            ForEach(list, id: \.id) { e in
                                let on = wide && e["id"].int == now?["id"].int, open: Bool? = folds ? chosen.map { $0 == e["id"].int } ?? (big && e["id"].int == list.first?["id"].int) : nil
                                Button {
                                    if let open { withAnimation(DeskMotion.pop) { chosen = open ? -1 : e["id"].int }; return }
                                    // Senza il grafico accanto, un clic porta alla pagina dell'esercizio.
                                    if wide { withAnimation(DeskMotion.pop) { chosen = e["id"].int } } else { nav.exercise = e["id"].int; nav.show(.trainExercises) }
                                } label: { ExerciseRow(e: e, on: on, room: wide ? cell.inside * 0.52 : cell.inside, two: two, open: open).deskHeight(row) }
                                    .buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel("\(ExerciseText.name(e)), \(ExerciseText.times(e)), \(ExerciseText.best(e["last"]))").accessibilityAddTraits(on ? .isSelected : [])
                                    .accessibilityValue(open.map { L10n.s($0 ? "aperto" : "chiuso") } ?? "")
                                if open == true { below(e, t).padding(.horizontal, 10).padding(.bottom, 12).transition(.opacity) }
                            }
                        }.padding(.horizontal, -10).frame(width: wide ? cell.inside * 0.52 : nil).frame(maxWidth: wide ? nil : .infinity)
                        if wide, let now { side(now, t).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) }
                    }
                }
            }
        }
    }
    /// Il grafico sotto la riga toccata, con le stesse scelte che sul Mac stanno di fianco.
    private func below(_ e: J, _ t: CraftTheme) -> some View {
        let options = ExerciseMeasure.of(e), m = options.contains(measure) ? measure : options[0]
        return VStack(alignment: .leading, spacing: 10) {
            if options.count > 1 { DeskPick { Picker("Misura", selection: $measure) { ForEach(options) { Text(L10n.s($0.title)).tag($0) } } }.fixedSize() } else { Text(L10n.s(m.title)).deskType(.note).foregroundStyle(t.sub) }
            ExerciseChart(e: e, m: m, few: true).id("\(e.id)-\(m.id)").frame(height: 190)
            VStack(alignment: .leading, spacing: 0) {
                ExerciseLoadButton(id: e["id"].int ?? 0, load: load)
                Button("Dettagli") { nav.exercise = e["id"].int; nav.show(.trainExercises) }.accessibilityLabel("\(L10n.s("Dettagli")), \(ExerciseText.name(e))")
            }.buttonStyle(.deskLink)
        }
    }
    @ViewBuilder private func links(_ e: J) -> some View {
        Button("Dettagli") { nav.exercise = e["id"].int; nav.show(.trainExercises) }.accessibilityLabel("\(L10n.s("Dettagli")), \(ExerciseText.name(e))")
        ExerciseLoadButton(id: e["id"].int ?? 0, load: load)
    }
    private func side(_ e: J, _ t: CraftTheme) -> some View {
        let options = ExerciseMeasure.of(e), m = options.contains(measure) ? measure : options[0]
        return VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: "\(ExerciseText.name(e)) · \(L10n.s(m.title))").deskType(.note).foregroundStyle(t.sub).lineLimit(1).padding(.top, 4)
            ExerciseChart(e: e, m: m, few: true).id("\(e.id)-\(m.id)").transition(.opacity)
            // Se non stanno in fila vanno uno sotto l'altro: il peso in scheda si legge sempre per intero.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { links(e) }.fixedSize()
                VStack(alignment: .leading, spacing: 4) { links(e) }
            }.buttonStyle(.deskLink)
        }
    }
}

/// Il grafico di una misura; con un punto solo, il dato scritto.
struct ExerciseChart: View {
    let e: J
    let m: ExerciseMeasure
    var few = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let points = ExerciseText.chart(e, m)
        if points.count > 1 { DeskChart(points: points, name: L10n.s(m.title), unit: m.unit, tint: CraftTheme(dark: scheme == .dark).accent(.training), digits: m == .load ? 2 : m == .max ? 1 : 0, few: few).frame(maxWidth: .infinity, maxHeight: .infinity) }
        else if let only = e["points"].array.last {
            DeskEmpty(text: only["imported"].bool ? String(localized: "Totale importato, il \(Fmt.date(only["date"].str)): \(ExerciseText.best(only)). Il grafico compare dal secondo giorno.") : String(localized: "Una seduta, il \(Fmt.date(only["date"].str)): \(ExerciseText.best(only)). Il grafico compare dalla seconda.")).frame(maxHeight: few ? nil : .infinity, alignment: .top)
        }
    }
}

/// Il peso che la scheda propone per l'esercizio, da cambiare qui. Solo per gli esercizi della scheda attiva.
struct ExerciseLoadButton: View {
    let id: Int
    let load: (Int) -> Void
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        let p = core.get("training.progression.get", ["exercise_id": id])
        if p["in_program"].bool {
            Button { load(id) } label: { Text(p["load_kg"].double.map { String(localized: "Aggiorna il peso in scheda (ora \(Fmt.kg($0)))") } ?? L10n.s("Aggiorna il peso in scheda")).monospacedDigit() }
        }
    }
}

// MARK: - Tutti gli esercizi

struct MacExercisesView: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    @State private var query = ""
    @State private var muscle = ""
    @State private var order = "sessions"
    @State private var days = 0
    @State private var measure = ExerciseMeasure.load
    @State private var loading: Loading?
    private struct Loading: Identifiable { let id: Int }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let all = core.get("training.exercises.mine", TrainPeriod.from(days, core)).array
        let muscles = Array(Set(all.map { $0["muscle"].str }.filter { !$0.isEmpty })).sorted { L10n.s($0) < L10n.s($1) }
        let list = sorted(all.filter { (muscle.isEmpty || $0["muscle"].str == muscle) && (query.isEmpty || ExerciseText.name($0).localizedStandardContains(query)) })
        // Sul telefono si vede una cosa alla volta: l'elenco, poi l'esercizio.
        let phone = DeskTouch.least > 0, picks = phone ? AnyLayout(LibFlow(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        let now = phone ? all.first { $0["id"].int == nav.exercise } : list.first { $0["id"].int == nav.exercise } ?? list.first
        DeskSplit {
            if !phone || now == nil { VStack(spacing: 0) {
                picks {
                    DeskPick { Picker("Muscolo", selection: $muscle) { Text("Tutti i muscoli").tag(""); ForEach(muscles, id: \.self) { Text(L10n.kind($0)).tag($0) } } }.fixedSize()
                    DeskPick { Picker("Ordine", selection: $order) { Text("Più eseguiti").tag("sessions"); Text("Più recenti").tag("date"); Text("Nome").tag("name") } }.fixedSize()
                    DeskPick { Picker("Periodo", selection: $days) { ForEach(TrainPeriod.options, id: \.0) { Text(L10n.s($0.1)).tag($0.0) } } }.fixedSize()
                    if !phone { Spacer(minLength: 0) }
                }.frame(maxWidth: phone ? .infinity : nil, alignment: .leading).padding(.horizontal, phone ? 16 : 20).padding(.vertical, 10)
                if list.isEmpty {
                    MacEmptyState(icon: "magnifyingglass", title: "Nessun esercizio", text: all.isEmpty ? "Qui trovi gli esercizi che hai fatto, dal più eseguito." : "Cambia la ricerca o togli un filtro.").frame(maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(list, id: \.id) { e in
                                let on = e["id"].int == now?["id"].int
                                Button { nav.exercise = e["id"].int } label: { if phone { ExerciseRow(e: e, on: false, room: 340, two: true).deskHeight(56) } else { ExerciseRow(e: e, on: on).deskHeight(38) } }.buttonStyle(CraftPressStyle(scale: 1))
                                    .accessibilityLabel("\(ExerciseText.name(e)), \(ExerciseText.times(e)), \(ExerciseText.best(e["last"]))").accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }.padding(8)
                    }.deskPanel().padding(.leading, 16).padding(.trailing, phone ? 16 : 0).padding(.bottom, 16)
                }
            }.frame(minWidth: phone ? nil : 400, idealWidth: phone ? nil : 520, maxWidth: phone ? .infinity : 620) }
            if let now { detail(now, t).id(now.id).frame(maxWidth: .infinity) } else if !phone { Spacer(minLength: 0) }
        }
        .deskBar(search: $query, prompt: "Cerca un esercizio") { Button("Libreria") { nav.show(.trainLibrary) }.help("Tutti gli esercizi del catalogo, anche mai fatti") }
    }
    private func sorted(_ l: [J]) -> [J] {
        switch order {
        case "date": return l.sorted { $0["last"]["date"].str > $1["last"]["date"].str }
        case "name": return l.sorted { ExerciseText.name($0).localizedStandardCompare(ExerciseText.name($1)) == .orderedAscending }
        default: return l   // il nucleo li dà già dal più eseguito
        }
    }

    private func detail(_ e: J, _ t: CraftTheme) -> some View {
        let options = ExerciseMeasure.of(e), m = options.contains(measure) ? measure : options[0], sessions = Array(e["points"].array.reversed())
        let loaded = ExerciseMeasure.loaded(e)
        let real = e["points"].array.filter { !$0["imported"].bool }, declared = e["points"].array.filter { $0["imported"].bool && $0["load_kg"].double != nil }.max { ($0["load_kg"].double ?? 0) < ($1["load_kg"].double ?? 0) }
        let top = real.max { a, b in loaded ? (a["e1rm"].double ?? 0) < (b["e1rm"].double ?? 0) : (a["reps"].int ?? 0) < (b["reps"].int ?? 0) } ?? J(nil)
        let phone = DeskTouch.least > 0, head = phone ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if phone { Button { DeskUnfold.shared.leave { nav.exercise = nil } } label: { Label("Tutti gli esercizi", systemImage: "chevron.left") }.buttonStyle(.deskLink) }
                head {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: ExerciseText.name(e)).deskType(.big, .semibold).tracking(-0.6).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                        Text([L10n.kind(e["muscle"].str), L10n.isItalian ? e["equipment"].str : gearName(e["equipment"].str), ExerciseText.times(e)].filter { !$0.isEmpty }.joined(separator: " · ")).deskType(.note).foregroundStyle(t.sub)
                    }
                    if !phone { Spacer(minLength: 0) }
                    ExerciseLoadButton(id: e["id"].int ?? 0) { loading = Loading(id: $0) }.buttonStyle(.desk)
                }.deskBelow(item: $loading, title: "Aggiorna il peso in scheda") { x in MacLoadSheet(exercise: x.id) { loading = nil } }
                VStack(alignment: .leading, spacing: 12) {
                    if options.count > 1 { DeskSegment(selection: Binding(get: { m }, set: { measure = $0 }), options: options.map { ($0, $0.title) }, wraps: true) } else { Text("Ripetizioni").deskType(.body, .semibold) }
                    ExerciseChart(e: e, m: m, few: phone).id(m).frame(height: 240)
                    if m == .max { Text("È una stima dalla serie migliore di ogni seduta, non un carico provato.").deskType(.note).foregroundStyle(t.sub) }
                }.padding(18).deskPanel()
                if !real.isEmpty { VStack(alignment: .leading, spacing: 4) {
                    Text("La serie migliore").deskType(.body, .semibold)
                    Text(verbatim: "\(ExerciseText.best(top)) · \(Fmt.date(top["date"].str))").deskType(.body).monospacedDigit()
                    if let x = top["e1rm"].double { Text("Massimale stimato: \(MacFmt.number(x, 1)) kg").deskType(.note).foregroundStyle(t.sub).monospacedDigit() }
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading).deskPanel() }
                if let declared {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Carico più alto importato").deskType(.body, .semibold)
                        Text(verbatim: "\(Fmt.kg(declared["load_kg"].double)) · \(Fmt.date(declared["date"].str))").deskType(.body).monospacedDigit()
                        Text(verbatim: "\(L10n.s("Dichiarato dalla fonte")): \(TotalText.source(declared["source"].str))").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                    }.padding(18).frame(maxWidth: .infinity, alignment: .leading).deskPanel()
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text("Sedute").deskType(.body, .semibold).padding(.bottom, 8)
                    ForEach(Array(sessions.enumerated()), id: \.offset) { i, p in
                        if i > 0 { DeskLine() }
                        HStack(spacing: 14) {
                            Text(Fmt.date(p["date"].str)).deskType(.body, .medium).monospacedDigit()
                            Spacer(minLength: 8)
                            Text(verbatim: p["imported"].bool ? "\(L10n.s("Totale importato")) · \(TotalText.work(J(["sets": p["sets"].int as Any, "reps": p["reps_total"].int as Any, "max_kg": p["load_kg"].double as Any, "volume_kg": p["volume_kg"].double as Any, "seconds": p["seconds"].int as Any].compactMapValues { ($0 as? NSNumber) } as [String: Any])))" : [ExerciseText.best(p), (p["sets"].int ?? 0) == 1 ? L10n.s("1 serie") : String(localized: "\(p["sets"].int ?? 0) serie"), p["volume_kg"].double.map { "\(MacFmt.number($0)) kg" } ?? String(localized: "\(p["reps_total"].int ?? 0) rip.")].joined(separator: " · "))
                                .deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                        }.frame(minHeight: 36).accessibilityElement(children: .combine)
                    }
                }.padding(18).deskPanel()
            }.padding(.horizontal, phone ? 16 : 20).padding(.vertical, 10)
        }
    }
}
