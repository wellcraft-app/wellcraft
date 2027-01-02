import SwiftUI

// Schermate: ingresso, vuoto, prima. Seduta in TrainingASession.swift; menu, fine, progressione in TrainingAFinish.swift.
// Fonte: schermate/allenamento.html (design v6). Dati dal nucleo.

struct TrainingHomeScreen: View {
    let id: String
    var body: some View {
        switch id {
        case "vuoto": EntryScreen(forceEmpty: true)
        case "sedute": TrainingCProgram()
        case "ordine": SessionOrderScreen()
        case "prima": BeforeSessionScreen()
        case "seduta", "unlato": TASessionScreen(id: id)
        case "menu": SessionMenuScreen()
        case "fine": SessionDoneScreen()
        case "progressione": ProgressionScreen()
        default: EntryScreen(forceEmpty: false)
        }
    }
}

// MARK: - 1 Ingresso / 16 Primo uso

private struct EntryScreen: View {
    @State private var emptyError: String?
    let forceEmpty: Bool
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var gym = false

    var body: some View {
        let _ = CraftPerf.body("allenamento")
        let active = core.get("training.workout.active")
        let next = core.get("training.next")
        let empty = forceEmpty || (next.isNull && active.isNull)
        Group {
            if empty { emptyBody } else { mainBody(active: active, next: next) }
        }
        .sheet(isPresented: $gym) { TAGymSheet { gym = false } }
    }

    private func mainBody(active: J, next: J) -> some View {
        let week = core.get("training.history.week", ["date": core.today])
        let history = core.get("training.history.list").array
        let last = history.first
        let trained = Set(history.map { String($0["started_at"].str.prefix(10)) })
        let preview = active.isNull ? core.get("training.workout.preview") : J(nil)
        let planned = week["planned"].int ?? 4
        let done = week["strength_sessions"].int ?? 0
        return TAPage(nav: TANav(title: "Allenamento", root: true,
                                 trailing: TANavButton(icon: "plus", label: "Scorciatoie") { router.show("scorciatoie") })) {
            if let emptyError { TAInlineError(title: "La seduta non è partita", message: emptyError) { startEmpty() } }
            TAThemed { t in
                TACard(current: true, top: 4) {
                    VStack(alignment: .leading, spacing: 0) {
                        if !active.isNull {
                            Text("Seduta in corso").taFont(13, .medium).foregroundStyle(t.taTrain)
                            Text(L10n.s(active["name"].str)).taFont(32, .semibold).tracking(taTr(32, -0.04)).padding(.top, 4).padding(.bottom, 2)
                            Text("\(active["sets_done"].int ?? 0) di \(active["sets_total"].int ?? 0) serie · \(taClock(active["elapsed_s"].int ?? 0)) min")
                                .taFont(15).foregroundStyle(t.sub)
                            TAPrimary(title: "Riprendi la seduta") { router.open("seduta") }
                        } else {
                            Text("Prossima seduta").taFont(13, .medium).foregroundStyle(t.taTrain)
                            Text(L10n.s(next["day"]["name"].str)).taFont(32, .semibold).tracking(taTr(32, -0.04)).padding(.top, 4).padding(.bottom, 2)
                            Text("\(preview["total_sets"].int ?? 0) serie · circa \(preview["estimated_min"].int ?? 0) min\(next["order"][1].isNull ? "" : String(localized: " · poi \(L10n.s(next["order"][1].str))"))")
                                .taFont(15).foregroundStyle(t.sub)
                            TAPrimary(title: "Inizia seduta") { router.open("prima") }
                            if next["order"].array.count > 1 { TASecondary(title: "Scegli un’altra seduta") { router.open("sedute") } }
                            if !next["rest_first"].isNull {
                                Text("Nella sequenza prima viene: \(L10n.s(next["rest_first"]["name"].str))").taFont(13).foregroundStyle(t.sub).padding(.top, 8)
                                TASecondary(title: "Segna il riposo fatto") { core.perform("training.rest.done", ["program_day_id": next["rest_first"]["id"].int ?? 0]) }
                            }
                        }
                        WeekStrip(monday: week["from"].str, trained: trained).padding(.top, 14)
                        TAPips(on: done, total: max(planned, 1), top: 10)
                        (Text("\(done) di \(planned) sedute").fontWeight(.bold) + Text(" questa settimana"))
                            .taFont(15).foregroundStyle(t.sub)
                    }
                }
            }
            TrainingHubTiles()
            TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16)) {
                TARowList(rows: [
                    TARow(lead: .glyph("target"), title: "Cruscotto", small: "Settimana, peso, abitudini, muscoli", chev: true) { router.open("cruscotto") },
                    TARow(lead: .glyph("list"), title: "Scheda", small: L10n.s(next["program"].str).replacingOccurrences(of: " · ", with: " "), chev: true) { router.open(next.isNull ? "anteprima" : "sedute") },
                    TARow(lead: .glyph("calendar"), title: "Storico", small: last.map { L10n.s($0["name"].str) } ?? "", smallOneLine: true, value: last.map { Fmt.date($0["started_at"].str, .short) } ?? "", chev: true) { router.open("storico") },
                    TARow(lead: .glyph("train"), title: "Esercizi", chev: true) { router.show("cerca") },
                    TARow(lead: .glyph("body"), title: "Muscoli", chev: true) { router.open("muscoli") },
                ])
            }
        } bottom: { EmptyView() }
    }

    private func startEmpty() {
        switch core.taTry("training.workout.start", ["name": L10n.s("Seduta libera")]) {
        case .success: emptyError = nil; router.open("seduta")
        case .failure(let e): emptyError = e.message
        }
    }

    private var emptyBody: some View {
        TAPage(nav: TANav(title: "Allenamento", root: true)) {
            TACard(top: 4) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Nessuna seduta ancora").taFont(20, .semibold).tracking(taTr(20, -0.032))
                    TAPrimary(title: "Crea una scheda") { router.open("nuovo") }
                    TASecondary(title: "Inizia una seduta vuota") { startEmpty() }
                    if let emptyError { TAInlineError(title: "La seduta non è partita", message: emptyError) { startEmpty() }.padding(.top, 10) }
                }
            }
            TrainingHubTiles()
            TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16)) {
                TARowList(rows: [
                    TARow(lead: .glyph("list"), title: "Tutte le schede", chev: true) { router.open("anteprima") },
                    TARow(lead: .glyph("share"), title: "Importa da un file", small: ".xlsx", chev: true) { router.open("importa") },
                    TARow(lead: .glyph("train"), title: "La mia palestra", chev: true) { gym = true },
                ])
            }
        } bottom: { EmptyView() }
    }
}

/// I sette giorni della settimana: pieni quelli con un allenamento, cerchiato oggi. Solo lettura.
private struct WeekStrip: View {
    @EnvironmentObject private var core: CoreStore
    let monday: String
    let trained: Set<String>
    var body: some View {
        let f = CoreStore.dayFormatter
        let days: [String] = f.date(from: monday).map { m in (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: m).map(f.string(from:)) } } ?? []
        let letters = L10n.weekdayInitials, names = ["lunedì", "martedì", "mercoledì", "giovedì", "venerdì", "sabato", "domenica"].map { L10n.s($0) }
        TAThemed { t in
            HStack(spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.element) { k, d in
                    let on = trained.contains(d), today = d == core.today
                    VStack(spacing: 3) {
                        Text(letters[k]).taFont(13, today ? .bold : .regular).foregroundStyle(today ? t.ink : t.sub)
                        Text("\(Int(d.suffix(2)) ?? 0)").taFont(15, on || today ? .semibold : .regular)
                            .foregroundStyle(on ? t.surface : t.ink).frame(width: 34, height: 34)
                            .background(on ? t.taTrain : Color.clear, in: Circle())
                            .overlay { if today { Circle().strokeBorder(t.taTrain, lineWidth: 2).padding(on ? -3 : 0) } }
                    }.frame(maxWidth: .infinity)
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge) // sette colonne: oltre non ci stanno
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.s("Giorni allenati questa settimana: ") + (days.contains(where: trained.contains) ? days.enumerated().filter { trained.contains($0.element) }.map { names[$0.offset] }.joined(separator: ", ") : L10n.s("nessuno")))
    }
}

// MARK: - 2 Prima della seduta

private struct BeforeSessionScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var startError = TrainingDemoPrep.failure
    @State private var dayId: Int?
    @State private var loaded = false
    /// Esercizi in più, solo per questa volta: si aggiungono alla seduta quando comincia.
    @State private var extra: [Int] = []

    private func start(_ dayId: Int, resume: Bool) {
        if !resume {
            switch core.taTry("training.workout.start", ["program_day_id": dayId]) {
            case .failure(let e): startError = e.message; return
            case .success(let w):
                if !extra.isEmpty, let id = w["id"].int { core.perform("training.workout.add_exercises", ["workout_id": id, "exercise_ids": extra]); extra = [] }
            }
        }
        startError = nil
        router.root(); router.open("seduta")
    }

    /// Un esercizio con tutte le sue serie: ripetizioni, riserva e peso proposto.
    private func exercise(_ e: J) -> some View {
        let unit = e["equipment"].str == "Manubri" ? L10n.s(" per mano") : e["unilateral"].bool ? L10n.s(" per lato") : ""
        let info = [e["load_kg"].double.map { "\(taNum($0)) kg\(unit)" }, e["superset"].string.map { String(localized: "superserie \($0)") }].compactMap { $0 }.joined(separator: " · ")
        return TAThemed { t in
            HStack(alignment: .center, spacing: 12) {
                TAThumb(figure: FigureView(exercise: e))
                VStack(alignment: .leading, spacing: 4) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(L10n.s(e["name"].str)).taFont(TAMeasure.subtitle, .medium).fixedSize(horizontal: false, vertical: true)
                        if let note = e["note"].string, !note.isEmpty { Text(L10n.s(note)).taFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
                        if !info.isEmpty { Text(L10n.s(info)).taFont(13).foregroundStyle(t.sub) }
                    }
                    TASetLines(sets: e["list"].array.map(LibSetTarget.init))
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.vertical, 12)
        }
    }

    var body: some View {
        // Al primo disegno la scelta non è ancora passata in `dayId`.
        let chosen = loaded ? dayId : TrainingRuntime.shared.chosenDay
        let p = core.get("training.workout.preview", chosen.map { ["program_day_id": $0] } ?? [:])
        let active = core.get("training.workout.active")
        let next = core.get("training.next")["day"]
        let otherOpen = !active.isNull && active["program_day_id"].int != p["program_day_id"].int
        let sets = Dictionary(uniqueKeysWithValues: p["muscles"].array.map { ($0["muscle"].str, $0["sets"].int ?? 0) })
        return TAPage(nav: TANav(title: p["name"].str.isEmpty ? L10n.s("Seduta") : p["name"].str,
                                 leading: TANavButton(icon: "left", label: "Indietro") { router.back() },
                                 trailing: TANavButton(icon: "pencil", label: "Modifica la seduta") {
                                     // Si apre il programma di questa seduta, non un'eventuale bozza lasciata a metà.
                                     LibBridge.shared.programId = core.get("training.programs.list").array.first { $0["active"].bool }?["id"].int
                                     router.open("anteprima")
                                 })) {
            if p.isNull {
                TACard(top: 12) { TANote(text: "Nessuna scheda attiva: creane o attivane una per vedere la prossima seduta.") }
            } else {
                TAThemed { t in
                    Text(String(localized: "\(p["total_sets"].int ?? 0) serie · circa \(p["estimated_min"].int ?? 0) min · RIR \(p["rir"].int ?? 2)")
                         + (p["periodized"].bool ? String(localized: " · settimana \(p["week"].int ?? 1) di \(p["cycles"].int ?? 4)") + (p["deload"].bool ? L10n.s(", scarico") : "") : ""))
                        .taFont(15).foregroundStyle(t.sub).frame(maxWidth: .infinity)
                }
                if otherOpen {
                    TACard(top: 10) { TANote(text: String(localized: "È già in corso «\(L10n.s(active["name"].str))». Per fare questa seduta, prima finisci o scarta quella.")) }
                } else if active.isNull, !next.isNull, next["id"].int != p["program_day_id"].int {
                    TACard(top: 10) { TANote(text: String(localized: "Solo questa volta: l’ordine della scheda non cambia. Dopo, la prossima resta «\(L10n.s(next["name"].str))».")) }
                }
                if let gym = p["gym"]["id"].int {
                    TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16), top: 10) {
                        TARowList(rows: [TARow(lead: .glyph("train"), title: String(localized: "Questa seduta è in «\(L10n.s(p["gym"]["name"].str))»"), small: "Tocca per passare a questa palestra") { core.perform("training.gyms.activate", ["id": gym]) }])
                    }
                }
                TACard(padding: EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)) {
                    HStack(spacing: 14) {
                        TABodyMapView(sets: sets)
                        TARowList(rows: p["muscles"].array.map { TARow(title: $0["muscle"].str, value: String(localized: "\($0["sets"].int ?? 0) serie")) },
                                  minHeight: 34, vpad: 2).frame(maxWidth: .infinity)
                    }
                }
                TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16)) {
                    CKLines(count: p["exercises"].array.count) { k in exercise(p["exercises"].array[k]) }
                }
                if !extra.isEmpty {
                    TASection(text: "Solo questa volta")
                    TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16), top: 6) {
                        TARowList(rows: extra.map { id in
                            let e = core.get("training.exercises.get", ["id": id])
                            return TARow(lead: .figure(FigureView(exercise: e)), title: e["name"].str, small: "3 serie · tocca per togliere") { extra.removeAll { $0 == id } }
                        })
                    }
                }
                if active.isNull {
                    TAGhost(title: "Aggiungi un esercizio", icon: "plus") {
                        LibBridge.shared.pick = LibPickRequest(title: "Aggiungi alla seduta") { ids in for id in ids where !extra.contains(id) { extra.append(id) } }
                        router.show("cerca")
                    }
                }
            }
        } bottom: {
            if !p.isNull {
                VStack(spacing: 8) {
                    if let startError {
                        TAInlineError(title: "La seduta non è partita", message: startError) { start(p["program_day_id"].int ?? 0, resume: !active.isNull) }
                    }
                    TAPrimary(title: active.isNull ? L10n.s("Inizia") : otherOpen ? String(localized: "Riprendi «\(L10n.s(active["name"].str))»") : L10n.s("Riprendi"), top: 0, shadow: true) { start(p["program_day_id"].int ?? 0, resume: !active.isNull) }
                }.padding(.horizontal, TAMeasure.margin).padding(.bottom, 24).frame(maxWidth: 620)
            }
        }
        .onAppear {
            guard !loaded else { return }
            if TrainingDemoPrep.has("--open") { extra = [12] }
            dayId = TrainingRuntime.shared.chosenDay
            TrainingRuntime.shared.chosenDay = nil
            loaded = true
        }
    }
}

// MARK: - 4 Ordine delle sedute

private struct SessionOrderScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var days: [J] = []
    @State private var saveError: String?

    /// Ordine salvato nell'archivio.
    private func saved() -> (program: Int, days: [J]) {
        let id = core.get("training.next")["program_id"].int ?? 0
        return (id, id == 0 ? [] : core.get("training.programs.get", ["id": id])["days"].array)
    }

    private func move(_ from: Int, to: Int) {
        guard days.indices.contains(from), days.indices.contains(to), from != to else { return }
        CraftMotion.run { let d = days.remove(at: from); days.insert(d, at: to) }
        AccessibilityNotification.Announcement(String(localized: "\(L10n.s(days[to]["name"].str)), posizione \(to + 1) di \(days.count)")).post()
    }

    private func save() {
        let old = saved(), ids = days.compactMap { $0["id"].int }
        switch core.taTry("training.programs.reorder", ["id": old.program, "day_ids": ids]) {
        case .success:
            TrainingRuntime.shared.previousOrder = (old.program, old.days.compactMap { $0["id"].int })
            core.taReorderDraft(old.program, ids)
            router.back()
        case .failure(let e): saveError = e.message
        }
    }

    var body: some View {
        let next = core.get("training.next")
        let done = Set(next["done_ids"].array.compactMap(\.int))
        // La prossima con l'ordine che si sta provando: la prima non ancora fatta in questo giro.
        let first = days.first { $0["kind"].str != "rest" && !done.contains($0["id"].int ?? 0) }?["id"].int ?? days.first { $0["kind"].str != "rest" }?["id"].int
        let changed = !days.isEmpty && days.map(\.id) != saved().days.map(\.id)
        return TAPage(nav: TANav(title: "Ordine della scheda", leading: TANavButton(icon: "left", label: changed ? L10n.s("Indietro senza salvare") : L10n.s("Indietro")) { router.back() })) {
            TANote(text: "Vale per tutte le settimane della scheda. Le sedute già fatte e quella in corso non cambiano.").padding(.horizontal, 5).padding(.top, 8)
            TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 4)) {
                VStack(spacing: 0) {
                    ForEach(Array(days.enumerated()), id: \.element.id) { k, d in row(k, d, isNext: d["id"].int == first) }
                }
            }
        } bottom: {
            VStack(spacing: 8) {
                if let saveError {
                    TAInlineError(title: "L’ordine non è stato salvato", message: saveError) { self.saveError = nil; days = saved().days }
                }
                TAPrimary(title: "Salva l’ordine", top: 0, shadow: changed) { save() }.disabled(!changed).opacity(changed ? 1 : 0.4)
            }.padding(.horizontal, TAMeasure.margin).padding(.bottom, 24).frame(maxWidth: 620)
        }
        .onAppear { if days.isEmpty { days = saved().days } }
    }

    private func row(_ k: Int, _ d: J, isNext: Bool) -> some View {
        let name = d["name"].str
        let small = isNext ? L10n.s("Prossima") : ""
        return TAThemed { t in
            HStack(spacing: 4) {
                TARowList(rows: []).row(TARow(lead: .sig("\(k + 1)"), title: name, small: small), t)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(k + 1), \(L10n.s(name))" + (isNext ? L10n.s(", prossima") : ""))
                    .accessibilityAction(named: "Sposta su") { move(k, to: k - 1) }
                    .accessibilityAction(named: "Sposta giù") { move(k, to: k + 1) }
                    .draggable(d.id)
                mover(up: true, name, t, enabled: k > 0) { move(k, to: k - 1) }
                mover(up: false, name, t, enabled: k < days.count - 1) { move(k, to: k + 1) }
            }
            .overlay(alignment: .top) { if k > 0 { Rectangle().fill(t.rule).frame(height: 1) } }
            .dropDestination(for: String.self) { items, _ in
                guard let from = days.firstIndex(where: { $0.id == items.first }) else { return false }
                move(from, to: k)
                return true
            }
        }
    }

    private func mover(up: Bool, _ name: String, _ t: CraftTheme, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            CraftIcon(name: "right", size: 18).rotationEffect(.degrees(up ? -90 : 90)).foregroundStyle(t.ink)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(TAPressStyle()).disabled(!enabled).accessibilityLabel(L10n.s((up ? L10n.s("Sposta su ") : L10n.s("Sposta giù ")) + name))
    }
}

/// Bozze non salvate dei programmi: una per programma, più una per il programma nuovo (A-08). Prima ce n'era una sola in
/// `program.draft` e aprirne un'altra la sostituiva: quella rimasta lì si legge ancora.
extension CoreStore {
    private func taDraftKey(_ id: Int?) -> String { id.map { "program.draft.\($0)" } ?? "program.draft" }
    func taDraft(_ id: Int?) -> J {
        let old = taGet("program.draft")
        guard let id else { return old["id"].int == nil ? old : J(nil) }
        let own = taGet(taDraftKey(id))
        return own.isNull && old["id"].int == id ? old : own
    }
    func taKeepDraft(_ id: Int?, _ draft: [String: Any]) {
        // Una bozza vecchia di un altro programma passa al suo posto, prima di scrivere sopra quello comune.
        let old = taGet("program.draft")
        if let other = old["id"].int {
            // Se non si è potuta spostare resta dov'è: la nuova non le scrive sopra.
            if other != id, taGet(taDraftKey(other)).isNull, taSet(taDraftKey(other), old.dict) != nil {
                if id != nil { taSet(taDraftKey(id), draft) }
                return
            }
            if taSet(taDraftKey(id), draft) == nil, id != nil { taClear("program.draft") }
            return
        }
        taSet(taDraftKey(id), draft)
    }
    func taDropDraft(_ id: Int?) {
        if let id { taClear(taDraftKey(id)) }
        if taGet("program.draft")["id"].int == id { taClear("program.draft") }
    }
}

extension CoreStore {
    /// Se di questo programma c'è una bozza non salvata, ne allinea l'ordine: salvarla non deve rimettere quello vecchio.
    /// I giorni nuovi della bozza restano dopo il giorno che li precede.
    func taReorderDraft(_ program: Int, _ ids: [Int]) {
        var draft = taDraft(program).dict
        guard !draft.isEmpty else { return }
        var last = -1.0, step = 0.0
        let keyed = J(draft)["days"].array.map { d -> (Double, Any) in
            if let id = d["id"].int, let k = ids.firstIndex(of: id) { last = Double(k); step = 0 } else { step += 0.01 }
            return (last + step, d.raw as Any)
        }
        draft["days"] = keyed.sorted { $0.0 < $1.0 }.map(\.1)
        taKeepDraft(program, draft)
    }
}
