import SwiftUI
import Charts

// Allenamento da scrivania: libreria esercizi (1.121 voci) con filtri e pannello, storico con grafico e dettaglio,
// misure del corpo con grafico. Tutto viene dai comandi del nucleo (training.*): nessun calcolo qui.

// MARK: - Libreria esercizi

private struct ExRow: Identifiable, Hashable {
    let id: Int
    let name, muscle, equipment, kind, secondary, lastUsed: String
    let custom: Bool
    init(_ e: J) {
        id = e["id"].int ?? 0; name = e["custom"].bool ? e["name"].str : L10n.s(e["name"].str); muscle = L10n.kind(e["muscle"].str); equipment = L10n.isItalian ? e["equipment"].str : gearName(e["equipment"].str)
        kind = MacLibraryView.kindName(e["kind"].str); secondary = e["secondary"].str; lastUsed = e["last_used"].str.prefix(10).description
        custom = e["custom"].bool
    }
}

struct MacLibraryView: View {
    @EnvironmentObject private var core: CoreStore
    @State private var query = ""
    @State private var muscle = ""
    @State private var equipment = ""
    @State private var kind = ""
    @State private var onlyGym = false
    @State private var onlyMine = false
    @State private var selection: Int? = CraftLaunch.value("--mac-exercise").flatMap { Int($0) }   // argomento solo per le catture
    @State private var order = [KeyPathComparator(\ExRow.name)]
    @State private var editing: Int?        // 0 = nuovo
    static func kindName(_ k: String) -> String { ["strength": L10n.s("Forza"), "mobility": L10n.s("Mobilità"), "cardio": L10n.s("Cardio")][k] ?? k }

    var body: some View {
        let facets = core.get("training.exercises.facets")
        let rows = loadRows()
        DeskSplit {
            VStack(spacing: 0) {
                filters(facets)
                DeskTable(rows, selection: $selection, sortOrder: $order) {
                    DeskColumn("Esercizio", value: \.name) { r in Text(L10n.s(r.name + (r.custom ? L10n.s("  · tuo") : ""))).deskType(.note) }.width(min: 180, ideal: 260)
                    DeskColumn("Muscolo", value: \.muscle).width(min: 80, ideal: 110)
                    DeskColumn("Attrezzatura", value: \.equipment).width(min: 80, ideal: 110)
                    DeskColumn("Tipo", value: \.kind).width(min: 60, ideal: 80)
                    DeskColumn("Ultimo uso", value: \.lastUsed) { r in Text(L10n.s(r.lastUsed.isEmpty ? "mai" : MacFmt.date(r.lastUsed))).monospacedDigit().foregroundStyle(DeskSub()) }.width(min: 80, ideal: 100)
                }
                .overlay { if rows.isEmpty { MacEmptyState(icon: "magnifyingglass", title: "Nessun esercizio", text: "Cambia la ricerca o togli un filtro.", note: nil) } }
                HStack {
                    Text("\(rows.count) esercizi").deskType(.note).foregroundStyle(DeskSub()).monospacedDigit()
                    Spacer()
                }.padding(.horizontal, 24).padding(.bottom, 12)
            }.frame(minWidth: 560, idealWidth: 720)
            MacExercisePanel(id: selection, edit: { editing = $0 })
                .deskBelow(item: Binding(get: { editing.map { EditTarget(id: $0) } }, set: { editing = $0?.id }), title: "Esercizio", instead: true) { t in
                    MacExerciseForm(id: t.id) { saved in editing = nil; if let saved { selection = saved } }
                }
                .deskSide(300, 340, 420)
        }
        .deskBar(search: $query, prompt: "Cerca per nome, muscolo o sinonimo") { Button { editing = 0 } label: { Label("Nuovo esercizio", systemImage: "plus") }.help("Crea un esercizio tuo")
        }
    }

    private func loadRows() -> [ExRow] {
        var args: [String: Any] = ["q": query]
        if !muscle.isEmpty { args["muscle"] = muscle }
        if !equipment.isEmpty { args["equipment"] = equipment }
        if !kind.isEmpty { args["kind"] = kind }
        if onlyGym { args["only_gym"] = true }
        if onlyMine { args["custom"] = true }
        return core.get("training.exercises.list", args).array.map(ExRow.init).sorted(using: order)
    }

    private func filters(_ f: J) -> some View {
        HStack(spacing: 10) {
            DeskPick { Picker("Muscolo", selection: $muscle) {
                Text("Tutti i muscoli").tag("")
                ForEach(f["muscles"].array, id: \.id) { Text("\(L10n.kind($0["name"].str)) (\($0["count"].int ?? 0))").tag($0["name"].str) }
            } }
            DeskPick { Picker("Attrezzatura", selection: $equipment) {
                Text("Tutta l'attrezzatura").tag("")
                ForEach(f["equipment"].array.map { $0.str }, id: \.self) { Text(L10n.s($0)).tag($0) }
            } }
            DeskPick { Picker("Tipo", selection: $kind) {
                Text("Tutti i tipi").tag("")
                ForEach(f["kinds"].array.map { $0.str }, id: \.self) { Text(L10n.s(Self.kindName($0))).tag($0) }
            } }
            Menu("Altri filtri") {
                Toggle("Solo la mia palestra", isOn: $onlyGym).toggleStyle(.automatic)
                Toggle("Solo i miei esercizi", isOn: $onlyMine).toggleStyle(.automatic)
            }.menuStyle(.button).fixedSize()
            Spacer(minLength: 0)
            if !muscle.isEmpty || !equipment.isEmpty || !kind.isEmpty || onlyGym || onlyMine {
                Button("Azzera i filtri") { muscle = ""; equipment = ""; kind = ""; onlyGym = false; onlyMine = false }.buttonStyle(.deskLink)
            }
        }.deskType(.note).padding(.horizontal, 20).padding(.vertical, 8)
    }
}

private struct EditTarget: Identifiable { let id: Int }

/// Pannello dell'esercizio scelto: indicazioni, andamento dei carichi, registro dei cambi.
struct MacExercisePanel: View {
    let id: Int?
    let edit: (Int) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        if let id {
            let e = core.get("training.exercises.get", ["id": id])
            let h = core.get("training.exercises.history", ["id": id])
            let sessions = core.get("training.exercises.sessions", ["id": id]).array
            let prog = core.get("training.progression.get", ["exercise_id": id])
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.s(e["name"].str)).deskType(.big, .semibold)
                        Text(L10n.s([L10n.kind(e["muscle"].str), L10n.list(e["secondary"].str), L10n.isItalian ? e["equipment"].str : gearName(e["equipment"].str), MacLibraryView.kindName(e["kind"].str)].filter { !$0.isEmpty }.joined(separator: " · ")))
                            .deskType(.note).foregroundStyle(t.sub)
                    }
                    FigureAngles(exercise: e).id(id).frame(maxWidth: 320).frame(maxWidth: .infinity).padding(12)
                        .background(t.surface, in: RoundedRectangle(cornerRadius: 22))
                    if !e["instructions"].str.isEmpty { Text(L10n.s(e["instructions"].str)).deskType(.note).foregroundStyle(t.sub) }
                    if !h["best"].isNull {
                        MacCard(title: "Il tuo migliore", icon: "trophy", area: .training) {
                            Text("\(MacFmt.number(h["best"]["load_kg"].double, 1)) kg × \(h["best"]["reps"].int ?? 0)").deskType(.big, .semibold).monospacedDigit()
                            Text("Massimale stimato \(MacFmt.number(h["estimated_1rm"].double, 1)) kg · \(MacFmt.date(h["best"]["started_at"].str))").deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                        }
                    }
                    if let d = h["declared_max"]["kg"].double {
                        MacCard(title: "Carico più alto importato", icon: "trophy", area: .training) {
                            Text(verbatim: Fmt.kg(d)).deskType(.big, .semibold).monospacedDigit()
                            Text(verbatim: "\(MacFmt.date(h["declared_max"]["date"].str)) · \(TotalText.source(h["declared_max"]["source"].str))").deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                        }
                    }
                    let points = DeskChart.points(sessions, date: { $0["date"].str.isEmpty ? $0["started_at"].str : $0["date"].str }, value: "load_kg")
                    if points.count > 1 {
                        MacCard(title: "Carico per seduta", icon: "chart.xyaxis.line", area: .training) {
                            if sessions.contains(where: { $0["imported"].bool }) { Text("Compresi i totali importati").deskType(.note).foregroundStyle(t.sub) }
                            DeskChart(points: points,
                                      name: L10n.s("Carico"), unit: "kg", tint: t.accent(.training))
                                .frame(height: 140)
                        }
                    }
                    if !prog["changes"].array.isEmpty {
                        MacCard(title: "Cambi di carico", icon: "arrow.up.right", area: .training) {
                            ForEach(prog["changes"].array, id: \.id) { c in
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(MacFmt.date(c["at"].str)): \(c["from_kg"].double.map { MacFmt.number($0, 1) } ?? "—") → \(MacFmt.number(c["to_kg"].double, 1)) kg").deskType(.note, .medium).monospacedDigit()
                                    Text(L10n.reason(c["reason"].str)).deskType(.note).foregroundStyle(t.sub)
                                }
                            }
                        }
                    }
                    if e["custom"].bool { Button("Modifica l'esercizio") { edit(id) } }
                }.padding(16)
            }.background(MacStyle.window)
        } else {
            MacEmptyState(icon: "dumbbell", title: "Scegli un esercizio", text: "Indicazioni, il tuo migliore e l'andamento dei carichi compaiono qui.", note: nil)
        }
    }
}

struct MacExerciseForm: View {
    let id: Int
    let done: (Int?) -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var name = ""
    @State private var muscle = "Petto"
    @State private var secondary = ""
    @State private var equipment = "Manubri"
    @State private var kind = "strength"
    @State private var unilateral = false
    @State private var instructions = ""
    var body: some View {
        let f = core.get("training.exercises.facets")
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.s(id == 0 ? L10n.s("Nuovo esercizio") : L10n.s("Modifica esercizio"))).deskType(.big, .semibold)
            DeskForm {
                TextField("Nome", text: $name, prompt: Text("")).deskRow("Nome")
                Picker("Muscolo", selection: $muscle) { ForEach(f["muscles"].array.map { $0["name"].str }, id: \.self) { Text(L10n.kind($0)).tag($0) } }.deskRow("Muscolo", menu: true)
                TextField("Muscoli secondari", text: $secondary, prompt: Text("")).deskRow("Muscoli secondari")
                Picker("Attrezzatura", selection: $equipment) { ForEach(f["equipment"].array.map { $0.str }, id: \.self) { Text(L10n.s($0)).tag($0) } }.deskRow("Attrezzatura", menu: true)
                Picker("Tipo", selection: $kind) { ForEach(["strength", "mobility", "cardio"], id: \.self) { Text(L10n.s(MacLibraryView.kindName($0))).tag($0) } }.deskRow("Tipo", menu: true)
                Toggle("Un lato alla volta", isOn: $unilateral)
                TextField("Indicazioni", text: $instructions, axis: .vertical).lineLimit(3...6).deskRow("Indicazioni", multiline: true)
            }
            HStack {
                if id != 0 {
                    Button("Elimina", role: .destructive) { if UndoCenter.shared.remove(core, "training.exercises.delete", ["id": id], name: name) { done(nil) } }
                }
                Spacer()
                Button("Annulla") { done(nil) }.deskCancel()
                Button("Salva") {
                    var a: [String: Any] = ["name": name, "muscle": muscle, "equipment": equipment, "kind": kind, "unilateral": unilateral]
                    if !secondary.isEmpty { a["secondary"] = secondary }
                    if !instructions.isEmpty { a["instructions"] = instructions }
                    if id != 0 { a["id"] = id }
                    if let r = core.perform("training.exercises.save", a) { done(r["id"].int) }
                }.buttonStyle(.deskPrimary).keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .deskDraft([name, muscle, secondary, equipment, kind, "\(unilateral)", instructions]).deskSheet(width: 460, pad: 24)
        .onAppear {
            guard id != 0 else { return }
            let e = core.get("training.exercises.get", ["id": id])
            name = e["name"].str; muscle = e["muscle"].str; secondary = e["secondary"].str; equipment = e["equipment"].str
            kind = e["kind"].str; unilateral = e["unilateral"].bool; instructions = e["instructions"].str
        }
    }
}

// MARK: - Storico sedute

private struct SessionRow: Identifiable, Hashable {
    let id: Int
    let date, name, kind: String
    let sets: Int
    let volume: Double
    let minutes: Double
    init(_ w: J) {
        id = w["id"].int ?? 0; date = w["started_at"].str; name = L10n.s(w["name"].str)
        let area = TrainArea(rawValue: w["area"].str) ?? .strength
        kind = area == .cardio ? L10n.s(CardioSport.of(w["sport"].str).name) : L10n.s(area.title); sets = w["sets"].int ?? 0; volume = w["volume_kg"].double ?? 0
        minutes = (w["duration_s"].double ?? 0) / 60
    }
    /// Un giorno importato per totali: id negativo, così non si confonde con una seduta.
    init(total d: J, _ n: Int) {
        id = -n - 1; date = d["date"].str; name = L10n.s("Totali importati"); kind = L10n.s(TrainArea.strength.title); sets = d["sets"].int ?? 0
        volume = d["volume_kg"].double ?? 0; minutes = (d["seconds"].double ?? 0) / 60
    }
}

struct MacHistoryView: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    /// Filtro, ricerca e seduta scelta restano anche cambiando scheda.
    @ObservedObject private var kept = TrainKept.shared
    @State private var order = [KeyPathComparator(\SessionRow.date, order: .reverse)]

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        // Lo Storico mostra tutto ciò che si è fatto, anche nelle parti spente.
        let every = core.get("training.history.brief").array, kind = kept.history, query = kept.query, list = kind == "all" ? every : every.filter { $0["area"].str == kind }
        let areas = TrainArea.allCases.filter { a in TrainAreas.on(core, a) || every.contains { $0["area"].str == a.rawValue } }
        let totals = kind == "all" || kind == "strength" ? core.get("training.totals.days").array : []
        let whole = totals.enumerated().map { SessionRow(total: $1, $0) }, real = list.map(SessionRow.init).filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        let rows = (list.map(SessionRow.init) + whole).filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }.sorted(using: order)
        DeskSplit {
            VStack(spacing: 0) {
                HStack {
                    ViewThatFits(in: .horizontal) {
                        DeskSegment(selection: $kept.history, options: [("all", "Tutte")] + areas.map { ($0.rawValue, $0.title) })
                        DeskPick { Picker("Tipo", selection: $kept.history) { Text("Tutte").tag("all"); ForEach(areas) { Text(L10n.s($0.title)).tag($0.rawValue) } } }.fixedSize()
                    }
                    Spacer()
                    Text(verbatim: kind == "all" || kind == "strength" ? String(localized: "\(real.count) sedute · volume \(MacFmt.number(real.reduce(0) { $0 + $1.volume })) kg") : String(localized: "\(real.count) attività")).deskType(.note).foregroundStyle(DeskSub()).monospacedDigit()
                }.padding(.horizontal, 20).padding(.vertical, 8)
                let wk = core.get("training.history.week", ["date": core.today])
                Text("Questa settimana: \(wk["sessions"].int ?? 0) attività · \(MacFmt.number(wk["volume_kg"].double)) kg di volume · \(Fmt.duration(wk["duration_s"].int))")
                    .deskType(.note).foregroundStyle(DeskSub()).monospacedDigit().frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 8)
                // Una barra per settimana (somma del volume): con centinaia di sedute una barra ciascuna costava ~800 ms a ogni apertura.
                // Un giorno importato che ha anche la sua seduta non si somma due volte.
                let weeks = Self.weeks(rows.filter { $0.id >= 0 || totals[-$0.id - 1]["counts"].bool })
                TotalsNote(days: totals).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 8)
                if weeks.count > 1, weeks.contains(where: { $0.volume > 0 }) {
                    Chart(weeks, id: \.start) { w in
                        // Date vere: una settimana senza sedute lascia il suo posto vuoto.
                        BarMark(x: .value(L10n.s("Settimana"), MacFmt.moment(w.start) ?? .distantPast, unit: .weekOfYear, calendar: Self.isoWeek), y: .value(L10n.s("Volume (kg)"), w.volume)).foregroundStyle(t.accent(.training))
                            .accessibilityLabel(Text(verbatim: "\(L10n.s("Settimana")) \(MacFmt.date(w.start))"))
                            .accessibilityValue(Text(verbatim: "\(MacFmt.number(w.volume)) kg"))
                    }
                    .chartXAxis { AxisMarks(values: .stride(by: .weekOfYear, count: Self.weekStep(weeks), calendar: Self.isoWeek)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(MacFmt.it)) } }
                    .chartReading(weeks.compactMap { w in
                        // La barra occupa la settimana: il punto da leggere è a metà.
                        MacFmt.moment(w.start).map { ChartValue(date: $0.addingTimeInterval(3.5 * 86_400), value: w.volume, text: "\(String(localized: "Settimana del \(MacFmt.date(w.start))")) · \(MacFmt.number(w.volume)) kg") }
                    })
                    .drawnOnce()
                    .frame(height: 120).padding(16).deskPanel().padding(.horizontal, 16).padding(.bottom, 12)
                }
                DeskTable(rows, selection: $kept.session, sortOrder: $order) {
                    DeskColumn("Data", value: \.date) { r in Text(L10n.s(MacFmt.date(r.date))).monospacedDigit() }.width(min: 90, ideal: 110)
                    DeskColumn("Seduta", value: \.name).width(min: 120, ideal: 180)
                    DeskColumn("Tipo", value: \.kind).width(min: 84, ideal: 96)
                    // Serie e volume solo dove hanno senso: una corsa non ne ha zero, non ne ha.
                    DeskColumn("Serie", value: \.sets) { r in Text(verbatim: r.sets > 0 ? "\(r.sets)" : "–").monospacedDigit() }.width(min: 50, ideal: 60)
                    DeskColumn("Volume (kg)", value: \.volume) { r in Text(verbatim: r.volume > 0 ? MacFmt.number(r.volume) : "–").monospacedDigit() }.width(min: 80, ideal: 100)
                    DeskColumn("Durata", value: \.minutes) { r in Text(verbatim: Fmt.duration(Int(r.minutes * 60))).monospacedDigit() }.width(min: 70, ideal: 80)
                }
                .overlay { if rows.isEmpty { MacEmptyState(icon: "clock.arrow.circlepath", title: "Nessuna seduta", text: "Le sedute concluse compaiono qui, con serie e volume.", note: nil) } }
            }.frame(minWidth: 520, idealWidth: 680)
            if let n = kept.session, n < 0 { totalPanel(totals.indices.contains(-n - 1) ? totals[-n - 1] : J(nil)).deskSide(300, 340, 420) } else { MacWorkoutPanel(id: kept.session, brief: every.first { $0["id"].int == kept.session } ?? J(nil)) { kept.session = nil }.deskSide(300, 340, 420) }
        }
        .deskBar(search: $kept.query, prompt: "Cerca una seduta")
        .onAppear { if kept.session == nil { kept.session = rows.first?.id } }
    }
    private func totalPanel(_ d: J) -> some View {
        let rows = d.isNull ? [] : core.get("training.totals.list", ["from": d["date"].str, "to": d["date"].str]).array.filter { $0["source"].str == d["source"].str }
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: MacFmt.longDate(d["date"].str)).deskType(.big, .semibold)
                MacCard(area: .training) { ExerciseTotalsOf(day: d, rows: rows) }
                Button("Modifica i totali importati") { nav.show(.trainTotals) }
            }.padding(16)
        }.background(MacStyle.window)
    }
    private static let isoWeek = Calendar(identifier: .iso8601)
    /// Settimane fra due etichette: cadono sempre di lunedì, circa sei in tutto.
    private static func weekStep(_ weeks: [(start: String, volume: Double)]) -> Int {
        guard let a = weeks.first.flatMap({ MacFmt.moment($0.start) }), let b = weeks.last.flatMap({ MacFmt.moment($0.start) }) else { return 1 }
        return max(1, Int((b.timeIntervalSince(a) / 604_800 / 6).rounded(.up)))
    }
    /// Volume per settimana (da lunedì), in ordine di data. `start` è il lunedì in AAAA-MM-GG.
    private static func weeks(_ rows: [SessionRow]) -> [(start: String, volume: Double)] {
        var cal = Calendar(identifier: .iso8601); cal.timeZone = TimeZone(identifier: "UTC")!
        let f = DateFormatter(); f.calendar = cal; f.timeZone = cal.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        var sum: [String: Double] = [:]
        for r in rows {
            guard let d = f.date(from: String(r.date.prefix(10))), let monday = cal.dateInterval(of: .weekOfYear, for: d)?.start else { continue }
            sum[f.string(from: monday), default: 0] += r.volume
        }
        return sum.keys.sorted().map { ($0, sum[$0]!) }
    }
}

struct MacWorkoutPanel: View {
    let id: Int?
    /// La riga dello Storico: per un'attività senza serie, sport, distanza e andatura.
    var brief = J(nil)
    /// Dopo «Elimina»: la selezione si azzera, così il pannello non rilegge una seduta che non c'è più.
    var deleted: () -> Void = {}
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var confirmDelete = false
    private func facts() -> [(String, String)]? {
        guard !brief.isNull, let area = TrainArea(rawValue: brief["area"].str) else { return nil }
        let sport = brief["sport"].str, m = brief["distance_m"].double ?? 0, s = brief["duration_s"].double ?? 0, miles = CardioText.miles(core)
        var out = [("Tipo", area == .cardio ? L10n.s(CardioSport.of(sport).name) : L10n.s(area.title)), ("Durata", Fmt.duration(Int(s)))]
        if m > 0 { out.append(("Distanza", CardioText.distance(m, sport, miles: miles))) }
        if let p = CardioText.pace(sport, seconds: s, meters: m, miles: miles) { out.append(("Andatura", p)) }
        return out
    }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        if let id {
            let w = core.get("training.workout.get", ["id": id])
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L10n.s(w["name"].str)).deskType(.big, .semibold)
                    Text("\(MacFmt.longDate(w["started_at"].str)) · \(Fmt.duration(brief["duration_s"].int ?? w["elapsed_s"].int ?? 0))").deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                    if w["exercises"].array.isEmpty, let facts = facts() {
                        MacCard(area: .training) { VStack(spacing: 10) { ForEach(facts, id: \.0) { f in HStack { Text(L10n.s(f.0)).foregroundStyle(t.sub); Spacer(); Text(verbatim: f.1).monospacedDigit() }.deskType(.note).accessibilityElement(children: .combine) } } }
                    }
                    ForEach(w["exercises"].array, id: \.id) { ex in
                        MacCard(title: ex["name"].str, icon: "dumbbell", area: .training) {
                            ForEach(Array(ex["sets"].array.enumerated()), id: \.offset) { i, s in
                                HStack {
                                    Text(L10n.s(s["set_type"].str == "warmup" ? L10n.s("Riscaldamento") : String(localized: "Serie \(i + 1)"))).deskType(.note).foregroundStyle(t.sub)
                                    Spacer()
                                    Text("\(MacFmt.number(s["load_kg"].double, 2)) kg × \(s["reps"].int ?? 0)" + (s["rir"].int.map { " · RIR \($0)" } ?? "")).deskType(.note).monospacedDigit()
                                }
                            }
                        }
                    }
                    if !w["note"].str.isEmpty { Text(L10n.s(w["note"].str)).deskType(.note).foregroundStyle(t.sub) }
                    Button("Elimina la seduta", role: .destructive) { confirmDelete = true }
                }.padding(16)
            }
            .background(MacStyle.window)
            .confirmationDialog("Eliminare questa seduta dallo storico?", isPresented: $confirmDelete) {
                Button("Elimina", role: .destructive) { if core.perform("training.workout.delete", ["id": id]) != nil { deleted() } }
            } message: { Text("Non si può annullare.") }
        } else {
            MacEmptyState(icon: "clock.arrow.circlepath", title: "Scegli una seduta", text: "Esercizi, carichi e ripetizioni compaiono qui.", note: nil)
        }
    }
}

// MARK: - Misure del corpo

struct MacBodyMeasuresView: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var kind = "weight"
    @State private var value: Double?
    @State private var date = Date()
    @State private var picked: Set<String> = []
    @State private var confirmDelete = false
    static let kinds: [(String, String, String)] = [("weight", "Peso", "kg"), ("waist", "Vita", "cm"), ("chest", "Torace", "cm"), ("hips", "Fianchi", "cm"), ("arm", "Braccio", "cm"), ("thigh", "Coscia", "cm"), ("body_fat", "Grasso corporeo", "%")]
    static func label(_ k: String) -> String { kinds.first { $0.0 == k }?.1 ?? k }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let all = core.get("training.body.list").array
        let series = all.filter { $0["kind"].str == kind }.reversed()
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                DeskPick { Picker("Misura", selection: $kind) { ForEach(Self.kinds, id: \.0) { Text(L10n.s($0.1)).tag($0.0) } } }
                DatePicker("Data", selection: $date, in: ...Date(), displayedComponents: .date).labelsHidden().deskDate()
                TextField("Valore", value: $value, format: .number).accessibilityLabel("Valore").textFieldStyle(DeskFieldStyle()).frame(width: 90).multilineTextAlignment(.trailing)
                Text(L10n.s(Self.kinds.first { $0.0 == kind }?.2 ?? "")).foregroundStyle(DeskSub()).frame(width: 28, alignment: .leading)
                Button("Aggiungi") {
                    let unit = Self.kinds.first { $0.0 == kind }?.2 ?? "cm"
                    if let v = value, core.perform("training.body.save", ["date": CoreStore.dayFormatter.string(from: date), "kind": kind, "value": v, "unit": unit]) != nil { value = nil }
                }.disabled((value ?? 0) <= 0 || (kind == "body_fat" && (value ?? 0) > 100))
                Spacer()
                Button(role: .destructive) { confirmDelete = true } label: { Label("Elimina", systemImage: "trash") }.disabled(picked.isEmpty)
            }.deskType(.note).padding(.horizontal, 24).padding(.vertical, 12)
            let same = DeskChart.sameUnit(Array(series))
            let points = DeskChart.points(same.rows, date: { $0["date"].str }, value: "value")
            if points.count > 1 {
                DeskChart(points: points,
                          name: L10n.s(Self.label(kind)), unit: same.unit, tint: t.accent(.training), digits: 2)
                    .frame(height: 170).padding(18).deskPanel().padding(.horizontal, 16).padding(.bottom, 12)
                if same.mixed { DeskUnitNote(unit: same.unit) }
            }
            MacPhotosStrip().padding(.bottom, 10)
            #if os(macOS) || !WC_STORE
            BodyFromHealth().padding(.horizontal, 16).padding(.bottom, 12)
            #endif
            DeskTable(all, selection: $picked) {
                DeskColumn("Data") { m in Text(L10n.s(MacFmt.date(m["date"].str))).monospacedDigit() }.width(min: 90, ideal: 110)
                DeskColumn("Misura") { m in Text(L10n.s(Self.label(m["kind"].str))) }.width(min: 80, ideal: 120)
                DeskColumn("Valore") { m in Text(L10n.s(MacFmt.number(m["value"].double, 2))).monospacedDigit() }.width(min: 70, ideal: 90)
                DeskColumn("Unità") { m in Text(L10n.s(m["unit"].str)) }.width(min: 50, ideal: 60)
                DeskColumn("Fonte") { m in Text(L10n.s(m["source"].str == "manual" ? L10n.s("A mano") : m["source"].str)).foregroundStyle(DeskSub()) }.width(min: 70, ideal: 90)
            }
            .rowMenu { id in
                Button("Elimina", role: .destructive) { if !picked.contains(id) { picked = [id] }; confirmDelete = true }
            }
            .confirmationDialog("Eliminare \(picked.count == 1 ? L10n.s("la misura") : String(localized: "\(picked.count) misure"))?", isPresented: $confirmDelete) {
                Button("Elimina", role: .destructive) { for id in picked { core.perform("training.body.delete", ["id": Int(id) ?? 0]) }; picked = [] }
                Button("Annulla", role: .cancel) {}
            }
            .overlay { if all.isEmpty { MacEmptyState(icon: "ruler", title: "Nessuna misura", text: "Peso e misure del corpo registrati compaiono qui.", note: nil) } }
        }
    }
}
