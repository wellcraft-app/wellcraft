import SwiftUI

// Allenamento B: ricerca esercizi (foglio «cerca»), scheda esercizio e creazione/modifica di un esercizio proprio.

private let kindNames = ["strength": L10n.s("Forza"), "cardio": L10n.s("Cardio"), "mobility": L10n.s("Mobilità")]
private func kindName(_ k: String) -> String { kindNames[k] ?? k.capitalizedFirst }

/// Chip che apre un menu di scelta; con una scelta attiva mostra il valore e un «×» per toglierla.
private struct LibMenuChip: View {
    let title: String
    let options: [(id: String, label: String)]
    @Binding var selection: String?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let shape = RoundedRectangle(cornerRadius: 15)
        let on = selection != nil
        let label = options.first { $0.id == selection }?.label ?? selection ?? title
        Menu {
            if on { Button("Tutti") { selection = nil } }
            ForEach(options, id: \.id) { o in Button(L10n.s(o.label)) { selection = o.id } }
        } label: {
            Text(L10n.s(on ? label + " ×" : title)).taFont(15, on ? .semibold : .regular).padding(.horizontal, 14).frame(minHeight: TAMeasure.pill)
                .background(on ? AnyView(LibMix(shape: shape, color: t.libTrain, pct: 0.10, t: t)) : AnyView(shape.fill(t.surface)))
                .overlay { shape.strokeBorder(on ? t.libTrain : t.rule, lineWidth: on ? 1.5 : 1) }
                .frame(minHeight: TAMeasure.tap).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(TAPressStyle()).foregroundStyle(t.ink).fixedSize()
        .accessibilityLabel(L10n.s(on ? String(localized: "\(L10n.s(title)): \(L10n.s(label)). Tocca per cambiare") : String(localized: "Filtro \(L10n.s(title))")))
    }
}

// MARK: - 7. Ricerca esercizi (foglio)

struct LibSearchSheet: View {
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var query = ""
    @State private var muscle: String?
    @State private var equipment: String?
    @State private var kind: String?
    @State private var lateral: String?
    @State private var onlyGym = true
    @State private var picked: [Int] = []
    @State private var request: LibPickRequest? = LibBridge.shared.pick
    @State private var editing = false
    // Letti una volta (all'apertura e a ogni cambio di filtro o di dati), mai dentro `body`:
    // prima `body` interrogava il nucleo a ogni riga e a ogni tasto.
    @State private var activeWorkout: Int?
    @State private var facets = J(nil)
    @State private var rows: [LibExRow] = []
    @State private var loaded = false

    private var pickMode: Bool { request != nil || activeWorkout != nil }
    private var single: Bool { request?.single ?? false }

    private var args: [String: Any] {
        var a: [String: Any] = ["only_gym": onlyGym]
        if !query.isEmpty { a["q"] = query }
        if let muscle { a["muscle"] = muscle }
        if let equipment { a["equipment"] = equipment }
        if let kind { a["kind"] = kind }
        if let lateral { a["unilateral"] = lateral == "one" }
        if let like = request?.like { a["like"] = like }
        return a
    }

    private func reload() {
        activeWorkout = core.get("training.workout.active")["id"].int
        if facets.isNull { facets = core.get("training.exercises.facets") }
        rows = core.get("training.exercises.browse", args).array.map(LibExRow.init).filter { $0.id != request?.like }
        loaded = true
    }
    private var filterKey: String { "\(query)|\(muscle ?? "")|\(equipment ?? "")|\(kind ?? "")|\(lateral ?? "")|\(onlyGym)" }

    private func close() { LibBridge.shared.pick = nil; dismiss() }
    private func toggle(_ id: Int) {
        if single { picked = [id]; return }
        if let i = picked.firstIndex(of: id) { picked.remove(at: i) } else { picked.append(id) }
    }
    private func openCard(_ id: Int) {
        LibBridge.shared.pick = nil
        LibBridge.shared.exerciseId = id
        dismiss()
        router.sheet = nil
        router.open("scheda")
    }
    private func confirm() {
        if let request { request.onPick(picked) }
        else if let w = activeWorkout { core.perform("training.workout.add_exercises", ["workout_id": w, "exercise_ids": picked]) }
        close()
    }

    private func exerciseRows(_ list: [LibExRow], _ t: CraftTheme) -> some View {
        LibCard(pad: libTight) {
            LazyVStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, e in
                    if i > 0 { Rectangle().fill(t.rule).frame(height: 1) }
                    Button { pickMode ? toggle(e.id) : openCard(e.id) } label: {
                        HStack(spacing: 11) {
                            if pickMode { tick(e.id, e.name, t) }
                            TAThumb(figure: FigureView(name: e.name, muscle: e.muscle, secondary: e.secondary ?? ""), small: true)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(L10n.s(e.name)).taFont(TAMeasure.subtitle, .medium)
                                Text(L10n.s(e.sub)).taFont(13).foregroundStyle(t.sub)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            LibPlain(icon: "info", label: String(localized: "Scheda di \(L10n.s(e.name))")) { openCard(e.id) }
                        }
                        .padding(.vertical, 6).frame(minHeight: 56).contentShape(Rectangle()).foregroundStyle(t.ink)
                    }.buttonStyle(TAPressStyle())
                }
            }
        }.padding(.top, 6)
    }
    private func tick(_ id: Int, _ name: String, _ t: CraftTheme) -> some View {
        let n = picked.firstIndex(of: id).map { $0 + 1 }
        return ZStack {
            if let n {
                RoundedRectangle(cornerRadius: 9).fill(t.action)
                Text("\(n)").taFont(17, .semibold).foregroundStyle(t.onAction)
            } else {
                RoundedRectangle(cornerRadius: 9).strokeBorder(t.edge, lineWidth: 1.5)
            }
        }.frame(width: 28, height: 28).frame(width: 44, height: 44)
            .accessibilityElement().accessibilityLabel(L10n.s(name)).accessibilityAddTraits(n != nil ? .isSelected : [])
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let list = rows
        let similar = request?.like != nil   // si sostituisce: un elenco solo, i più simili prima
        let filtered = similar || !query.isEmpty || muscle != nil || equipment != nil || kind != nil || lateral != nil
        let recent = filtered ? [] : Array(list.filter { $0.lastUsed != nil }.sorted { ($0.lastUsed ?? "") > ($1.lastUsed ?? "") }.prefix(5))
        let recentIds = Set(recent.map(\.id))
        let rest = list.filter { !recentIds.contains($0.id) }
        // Senza ricerca: prima gli esercizi comuni (catalogo base), poi gli altri.
        let common = filtered ? [] : rest.filter(\.isCommon)
        let other = filtered ? rest : rest.filter { !$0.isCommon }
        // Il nucleo ordina per nome italiano: in inglese l'alfabeto è quello del nome mostrato.
        let rare = filtered || L10n.isItalian ? other : other.sorted { L10n.s($0.name).localizedStandardCompare(L10n.s($1.name)) == .orderedAscending }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(L10n.s(request?.title ?? (pickMode ? L10n.s("Aggiungi esercizio") : L10n.s("Esercizi")))).taFont(20, .semibold).tracking(-0.64).accessibilityAddTraits(.isHeader)
                        .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                    Spacer(minLength: 8)
                    Button(action: close) { Text(L10n.s(pickMode ? L10n.s("Annulla") : L10n.s("Chiudi"))).taFont(15, .medium).lineLimit(1).fixedSize().frame(minHeight: 44) }.buttonStyle(TAPressStyle())
                }.frame(minHeight: 44).padding(.horizontal, 3)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge) // Titolo e «Annulla» sulla stessa riga: oltre non ci stanno.
                HStack(spacing: 9) {
                    CraftIcon(name: "search", size: 21).foregroundStyle(t.sub)
                    TextField("", text: $query, prompt: Text("Cerca un esercizio").foregroundColor(t.sub))
                        .textFieldStyle(.plain).taFont(15).accessibilityLabel("Cerca un esercizio")
                    if !query.isEmpty {
                        Button { query = "" } label: { CraftIcon(name: "x", size: 18).frame(width: 44, height: 44) }.buttonStyle(TAPressStyle()).accessibilityLabel("Cancella la ricerca")
                    }
                }
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 15).fill(t.surface))
                .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(t.edge, lineWidth: 1) }
                .padding(.top, 8)
                LibFlow(spacing: 6) {
                    LibMenuChip(title: "Muscolo", options: facets["muscles"].array.map { ($0["name"].str, L10n.kind($0["name"].str)) }, selection: $muscle)
                    LibChip(text: onlyGym ? L10n.s("La mia palestra ×") : L10n.s("La mia palestra"), on: onlyGym) { onlyGym.toggle() }
                    LibMenuChip(title: "Attrezzo", options: facets["equipment"].array.map { ($0.str, gearName($0.str)) }, selection: $equipment)
                    LibMenuChip(title: "Tipo", options: facets["kinds"].array.map { ($0.str, kindName($0.str)) }, selection: $kind)
                    LibMenuChip(title: "Lato", options: [("both", "Entrambi i lati"), ("one", "Un lato solo")], selection: $lateral)
                }.padding(.top, 10)
                if list.isEmpty && loaded {
                    LibMessage(icon: "search", title: "Nessun esercizio trovato",
                               text: onlyGym ? L10n.s("Prova a togliere un filtro o «La mia palestra», oppure crea un esercizio tuo.") : L10n.s("Prova a togliere un filtro o crea un esercizio tuo."),
                               action: "Togli i filtri", run: { query = ""; muscle = nil; equipment = nil; kind = nil; lateral = nil; onlyGym = false })
                        .padding(.top, 18)
                } else {
                    if !recent.isEmpty {
                        LibTitle(text: "Recenti").padding(.top, 18)
                        exerciseRows(recent, t)
                    }
                    if !common.isEmpty {
                        LibTitle(text: "Più usati", count: common.count == 1 ? L10n.s("1 esercizio") : String(localized: "\(common.count) esercizi")).padding(.top, 12)
                        exerciseRows(common, t)
                    }
                    if !rare.isEmpty {
                        LibTitle(text: filtered ? L10n.s("Risultati") : L10n.s("Altri esercizi"), count: similar ? L10n.s("i più simili prima") : filtered ? L10n.s("i più pertinenti prima") : L10n.s("in ordine alfabetico")).padding(.top, 12)
                        exerciseRows(rare, t)
                    } else if recent.isEmpty && common.isEmpty {
                        Text("Gli altri esercizi sono nei recenti.").taFont(13).foregroundStyle(t.sub).padding(.horizontal, 5).padding(.top, 6)
                    }
                }
            }
            .padding(.horizontal, TAMeasure.margin).padding(.bottom, 8).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 14) {
                LibButton(title: "Crea un esercizio tuo", style: .secondary, icon: "plus") { editing = true }
                if pickMode {
                    LibButton(title: single ? L10n.s("Scegli") : (picked.count == 1 ? L10n.s("Aggiungi 1 esercizio") : String(localized: "Aggiungi \(picked.count) esercizi")), action: confirm)
                        .opacity(picked.isEmpty ? 0.4 : 1).disabled(picked.isEmpty)
                }
            }.padding(.horizontal, TAMeasure.margin).padding(.bottom, 24).padding(.top, 8).frame(maxWidth: 620).frame(maxWidth: .infinity)
                .background(t.background.ignoresSafeArea())
        }
        .background(t.background.ignoresSafeArea())
        .foregroundStyle(t.ink).monospacedDigit()
        .sheet(isPresented: $editing) {
            LibExerciseEditor(exercise: nil) { id in if pickMode { toggle(id) } }
                .environmentObject(core).environmentObject(router)
        }
        .onAppear { if !loaded { reload() } }
        .onChange(of: filterKey) { _, _ in reload() }
        .onChange(of: core.revision) { _, _ in reload() }
        .onDisappear { LibBridge.shared.pick = nil }
    }
}

/// Una riga dell'elenco, letta una volta sola dal JSON del nucleo.
struct LibExRow: Identifiable, Equatable {
    let id: Int
    let name: String
    let muscle: String
    let secondary: String?
    let sub: String
    let equipment: String
    let lastUsed: String?
    let isCommon: Bool
    init(_ e: J) {
        id = e["id"].int ?? 0
        name = e["name"].str
        muscle = e["muscle"].str
        secondary = e["secondary"].string
        equipment = e["equipment"].str
        lastUsed = e["last_used"].string
        isCommon = !e["rank"].isNull
        sub = [L10n.kind(muscle), gearName(e["equipment"].str), e["unilateral"].bool ? L10n.s("un lato") : nil].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Nome mostrato di un attrezzo: il valore salvato «Altro» sono gli altri accessori.
func gearName(_ value: String) -> String { value == "Altro" ? L10n.s("Altri accessori") : L10n.s(value) }

// MARK: - 8. Scheda esercizio

struct LibExerciseCard: View {
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var bridge = LibBridge.shared
    @State private var editing = false
    @State private var adding = false
    @State private var note: String?

    /// L'esercizio scelto, altrimenti l'ultimo usato, altrimenti il primo del catalogo.
    private var exerciseId: Int? {
        if let id = bridge.exerciseId { return id }
        // Senza una scelta: il primo esercizio della prossima seduta, altrimenti il primo del catalogo.
        if let first = core.get("training.next")["day"]["exercises"][0]["exercise_id"].int { return first }
        return core.get("training.exercises.list").array.min { ($0["id"].int ?? 0) < ($1["id"].int ?? 0) }?["id"].int
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        if let id = exerciseId {
            let ex = core.get("training.exercises.get", ["id": id])
            if ex.isNull {
                LibPage(title: "Esercizio") { LibMessage(icon: "alert", title: "Esercizio non trovato", text: L10n.s("Potrebbe essere stato eliminato."), action: "Indietro", run: { router.back() }, isError: true).padding(.top, 4) }
            } else { content(ex, id: id, t: t) }
        } else {
            LibPage(title: "Esercizio") { LibMessage(icon: "train", title: "Nessun esercizio", text: "Il catalogo è vuoto. Crea un esercizio tuo dalla ricerca.").padding(.top, 4) }
        }
    }

    @ViewBuilder private func content(_ ex: J, id: Int, t: CraftTheme) -> some View {
        let hist = core.get("training.exercises.history", ["id": id])
        let sessions = core.get("training.exercises.sessions", ["id": id]).array
        let changes = core.get("training.load_changes.list", ["exercise_id": id]).array
        let best = hist["best"]
        let last = hist["sets"][0]
        let program = core.get("training.programs.list").array.first { $0["active"].bool }
        // I totali importati entrano con il carico più alto dichiarato; senza carico non c’è un punto da disegnare.
        let recent = sessions.filter { !$0["imported"].bool || $0["load_kg"].double != nil }.suffix(8), declared = hist["declared_max"]
        let model = LibChartModel.make(values: recent.map { $0["load_kg"].double ?? 0 }, dates: recent.map { $0["date"].str },
                                       steps: [1, 2.5, 5, 10, 25, 50], format: { LibNum.kg($0) }, name: "Carico", lastX: 290, nowX: 330)
        LibPage(title: ex["name"].str, trailingIcon: ex["custom"].bool ? "pencil" : nil, trailingLabel: "Modifica l’esercizio", trailingAction: { editing = true },
                actTitle: "Aggiungi a una seduta", act: { adding = true }) {
            LibCard { FigureAngles(exercise: ex).id(id).frame(maxWidth: 320).frame(maxWidth: .infinity) }.padding(.top, 4)
            if best.isNull {
                LibMessage(icon: "train", title: "Ancora nessuna serie", text: "Il grafico e il massimale stimato compaiono dopo la prima seduta con questo esercizio.").padding(.top, 4)
            } else {
                LibCard {
                    Text("\(LibNum.kg(best["load_kg"].double)) × \(best["reps"].int ?? 0) rip.").taFont(32, .semibold).tracking(-1.28).padding(.top, 4)
                    Text("Miglior serie · \(Fmt.date(best["started_at"].str, .short))").taFont(15).foregroundStyle(t.sub).padding(.top, 2)
                    LibChart(model: model).padding(.top, 8)
                }.padding(.top, 4)
            }
            LibCard(pad: libTight) {
                LibRows(items: [
                    best.isNull ? nil : LibRowItem(id: "mass", lead: AnyView(LibGlyph(icon: "scale")), title: "Massimale stimato", value: "\(Fmt.n(hist["estimated_1rm"].double, digits: 0)) kg"),
                    declared.isNull ? nil : LibRowItem(id: "declared", lead: AnyView(LibGlyph(icon: "record")), title: "Carico più alto importato",
                                                       sub: "\(Fmt.date(declared["date"].str, .short)) · \(TotalText.source(declared["source"].str))", value: LibNum.kg(declared["kg"].double)),
                    last.isNull || last == best ? nil : LibRowItem(id: "last", lead: AnyView(LibGlyph(icon: "calendar")), title: "Ultima volta",
                                                                  sub: Fmt.date(last["started_at"].str, .short), value: "\(LibNum.kg(last["load_kg"].double)) × \(last["reps"].int ?? 0)"),
                    LibRowItem(id: "muscle", lead: AnyView(LibGlyph(icon: "body")), title: ex["muscle"].str,
                               sub: ex["secondary"].isNull ? nil : String(localized: "Secondari: \(L10n.list(ex["secondary"].str))"),
                               value: gearName(ex["equipment"].str) + (ex["unilateral"].bool ? L10n.s(" · un lato") : "")),
                    LibRowItem(id: "prog", lead: AnyView(LibGlyph(icon: "train")), title: "Progressione del carico",
                               sub: (changes.first?["reason"].str).map(L10n.reason) ?? L10n.s("Nessuna variazione"), chev: true, action: { TrainingRuntime.shared.progressionExercise = id; router.open("progressione") }),
                ].compactMap { $0 })
            }.padding(.top, 12)
            if !ex["instructions"].isNull, !ex["instructions"].str.isEmpty {
                LibCard {
                    Text("Come si fa").taFont(16, .semibold).tracking(-0.512)
                    Text(L10n.s(ex["instructions"].str.replacingOccurrences(of: L10n.s(#" (?=\d\. |Errori comuni: |Indicazione chiave: )"#), with: "\n", options: .regularExpression))).taFont(15).foregroundStyle(t.sub).lineSpacing(2).padding(.top, 6)
                }.padding(.top, 12)
            }
        }
        .sheet(isPresented: $editing) { LibExerciseEditor(exercise: ex) { _ in }.environmentObject(core).environmentObject(router) }
        .confirmationDialog("Aggiungi «\(L10n.s(ex["name"].str))»", isPresented: $adding, titleVisibility: .visible) {
            if let w = core.get("training.workout.active")["id"].int {
                Button("Alla seduta in corso") { core.perform("training.workout.add_exercises", ["workout_id": w, "exercise_ids": [id]]); note = "Aggiunto alla seduta in corso." }
            }
            if let pid = program?["id"].int {
                let p = core.get("training.programs.get", ["id": pid])
                ForEach(p["days"].array) { d in
                    Button("A «\(L10n.s(d["name"].str))» di \(L10n.s(p["name"].str))") { addToDay(p, dayId: d["id"].int ?? 0, exercise: id) }
                }
            }
            Button("Annulla", role: .cancel) {}
        } message: {
            if program == nil, core.get("training.workout.active")["id"].int == nil { Text("Non c’è una seduta in corso né una scheda attiva: crea prima una scheda.") }
        }
        .alert("Fatto", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) { Button("OK") {} } message: { Text(L10n.s(note ?? "")) }
    }

    /// Aggiunge l'esercizio in coda a un giorno del programma (3 serie da 8–10) e salva il programma.
    private func addToDay(_ p: J, dayId: Int, exercise: Int) {
        var draft = LibDraft(p)
        guard let di = p["days"].array.firstIndex(where: { $0["id"].int == dayId }) else { return }
        let ex = core.get("training.exercises.get", ["id": exercise])
        draft.days[di].exercises.append(LibDraftEx(exerciseId: exercise, name: ex["name"].str, muscle: ex["muscle"].str))
        var args = draft.args
        args["activate"] = p["active"].bool
        if core.perform("training.programs.save", args) != nil { note = String(localized: "Aggiunto a «\(draft.days[di].name)».") }
    }
}

// MARK: - Creazione e modifica di un esercizio proprio

struct LibExerciseEditor: View {
    let exercise: J?
    var onSaved: (Int) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var name = ""
    @State private var muscle = "Petto"
    @State private var secondary = ""
    @State private var equipment = "Manubri"
    @State private var kind = 0
    @State private var unilateral = false
    @State private var instructions = ""
    @State private var error: String?
    @State private var confirmDelete = false
    @State private var loaded = false

    private static let muscles = ["Petto", "Schiena", "Spalle", "Bicipiti", "Tricipiti", "Quadricipiti", "Femorali", "Glutei", "Polpacci", "Addome", "Altro"]
    private static let gear = ["Bilanciere", "Manubri", "Macchina", "Cavi", "Kettlebell", "Elastici", "Corpo libero", "Altro"]
    private static let kinds = ["strength", "cardio", "mobility"]

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let facets = core.get("training.exercises.facets")
        let muscles = Array(Set(Self.muscles + facets["muscles"].array.map { $0["name"].str })).sorted()
        let gear = Array(Set(Self.gear + facets["equipment"].array.map(\.str))).sorted()
        LibSheet(title: exercise == nil ? L10n.s("Nuovo esercizio") : L10n.s("Modifica esercizio"), canConfirm: !name.trimmingCharacters(in: .whitespaces).isEmpty,
                 onConfirm: save, onCancel: { dismiss() }) {
            LibCard {
                LibField(label: "Nome", text: $name, prompt: "Per esempio Push press", align: .trailing)
                Rectangle().fill(t.rule).frame(height: 1)
                Picker("Muscolo", selection: $muscle) { ForEach(muscles, id: \.self) { Text(L10n.kind($0)).tag($0) } }.frame(minHeight: 52)
                Rectangle().fill(t.rule).frame(height: 1)
                LibField(label: "Secondari", text: $secondary, prompt: "Facoltativo")
                Rectangle().fill(t.rule).frame(height: 1)
                Picker("Attrezzo", selection: $equipment) { ForEach(gear, id: \.self) { Text(L10n.s(gearName($0))).tag($0) } }.frame(minHeight: 52)
            }
            LibCard {
                LibSeg(items: Self.kinds.map(kindName), sel: $kind)
                Toggle(isOn: $unilateral) { Text("Si esegue un lato alla volta").taFont(15, .semibold) }.toggleStyle(TASwitchStyle()).frame(minHeight: 52).padding(.top, 4)
            }
            LibCard {
                Text("Come si fa").taFont(16, .semibold).tracking(-0.512)
                TextEditor(text: $instructions).taFont(15).scrollContentBackground(.hidden).frame(minHeight: 110)
                    .padding(8).background(RoundedRectangle(cornerRadius: 13).strokeBorder(t.rule, lineWidth: 1)).padding(.top, 6)
                    .accessibilityLabel("Istruzioni dell’esercizio")
            }
            if let error { Text(L10n.s(error)).taFont(15).foregroundStyle(Color(hex: scheme == .dark ? 0xFFB4AB : 0xB3261E)).padding(.horizontal, 5) }
            if exercise != nil {
                LibButton(title: "Elimina l’esercizio", style: .secondary, icon: "trash") { confirmDelete = true }
            }
        }
        .confirmationDialog("Eliminare «\(L10n.s(name))»?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Elimina", role: .destructive) { delete() }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Se l’esercizio è in una scheda o nello storico non si può eliminare.") }
        .onAppear { load() }
    }

    private func load() {
        guard !loaded, let e = exercise else { loaded = true; return }
        loaded = true
        name = e["name"].str; muscle = e["muscle"].str; secondary = e["secondary"].str; equipment = e["equipment"].str
        kind = max(0, Self.kinds.firstIndex(of: e["kind"].str) ?? 0); unilateral = e["unilateral"].bool; instructions = e["instructions"].str
    }

    private func save() {
        var a: [String: Any] = ["name": name.trimmingCharacters(in: .whitespaces), "muscle": muscle, "equipment": equipment,
                                "kind": Self.kinds[kind], "unilateral": unilateral]
        if !secondary.isEmpty { a["secondary"] = secondary }
        if !instructions.isEmpty { a["instructions"] = instructions }
        if let id = exercise?["id"].int { a["id"] = id }
        do { let r = try core.run("training.exercises.save", a); onSaved(r["id"].int ?? 0); dismiss() }
        catch let e as CoreFailure { error = e.message } catch {}
    }

    private func delete() {
        guard let id = exercise?["id"].int else { return }
        do {
            try core.run("training.exercises.delete", ["id": id])
            LibBridge.shared.exerciseId = nil
            dismiss()
        } catch let e as CoreFailure { error = e.message } catch {}
    }
}
