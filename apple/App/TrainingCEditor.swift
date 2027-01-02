import SwiftUI

// Editor del programma: giorni in schede, muscoli, esercizi con le settimane una accanto all'altra, impostazioni.
// La bozza e il salvataggio stanno in LibPreview (TrainingBPrograms.swift).

/// Giorni del programma, in fila.
struct CEDayTabs: View {
    @Binding var draft: LibDraft
    let addDay: () -> Void
    let addRest: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: TAMeasure.gap) {
                ForEach(Array(draft.days.enumerated()), id: \.element.id) { i, d in
                    let on = d.id == draft.open || (i == 0 && !draft.days.contains { $0.id == draft.open })
                    LibChip(text: d.isRest ? L10n.s(d.name) : "\(i + 1) · \(L10n.s(d.name))", on: on) { CraftMotion.run { draft.open = d.id } }
                }
                Menu {
                    Button("Una seduta", action: addDay)
                    Button("Un riposo", action: addRest)
                } label: {
                    HStack(spacing: 6) { CraftIcon(name: "plus", size: 16); Text("Aggiungi giorno").taFont(14, .semibold) }
                        .padding(.horizontal, 10).frame(minHeight: 44).foregroundStyle(t.libTrain)
                }.menuStyle(.button).buttonStyle(TAPressStyle()).fixedSize()
            }.padding(.horizontal, TAMeasure.margin).padding(.vertical, 2)
        }.padding(.horizontal, -TAMeasure.margin)
    }
}

/// Il giorno aperto.
struct CEDay: View {
    @Binding var draft: LibDraft
    let index: Int
    /// Giorno calcolato dal nucleo (durata, superserie).
    let checked: J
    let addExercises: () -> Void
    let edit: (UUID) -> Void
    let duplicate: () -> Void
    let remove: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var renaming = false
    @State private var name = ""
    @State private var whole = 0
    @State private var week: CEWeekTarget?

    private var day: LibDraftDay { draft.days.indices.contains(index) ? draft.days[index] : LibDraftDay(name: "") }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(L10n.s(day.name)).taFont(TAMeasure.title, .semibold).tracking(-0.4).accessibilityAddTraits(.isHeader)
                    Text(L10n.s(subtitle)).taFont(15).foregroundStyle(t.sub)
                }.frame(maxWidth: .infinity, alignment: .leading)
                menu
            }.padding(.leading, 5).padding(.top, 6)
            if day.isRest {
                LibCard { Text("Giorno di riposo nella sequenza. Se aggiungi un esercizio diventa una seduta.").taFont(15).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Giorni, se vuoi").taFont(13).foregroundStyle(t.sub)
                    PlanDays(days: Binding(get: { day.weekdays }, set: { new in
                        guard draft.days.indices.contains(index) else { return }
                        draft.days[index].weekdays = new; draft.days[index].weekdaysMine = true
                    }))
                }.padding(.horizontal, 5)
                if draft.days.contains(where: { !$0.exercises.isEmpty }) { muscles(t) }
                ForEach(day.exercises) { e in
                    exercise(e, t)
                        // Trascinare per riordinare nella bozza: si salva col documento, come il resto dell'editor.
                        // Una superserie spezzata la normalizza il nucleo in anteprima (checked), mai in silenzio al salvataggio strict.
                        .draggable(e.id.uuidString)
                        .dropDestination(for: String.self) { items, _ in
                            guard let raw = items.first, let from = day.exercises.firstIndex(where: { $0.id.uuidString == raw }),
                                  let to = day.exercises.firstIndex(where: { $0.id == e.id }), from != to,
                                  draft.days.indices.contains(index) else { return false }
                            withAnimation(CraftMotion.standard) {
                                draft.days[index].exercises.move(fromOffsets: IndexSet(integer: from),
                                                                 toOffset: to > from ? to + 1 : to)
                            }
                            return true
                        }
                        .accessibilityActions {
                            Button("Sposta prima") { if draft.days.indices.contains(index) { libMove(&draft.days[index].exercises, day.exercises.firstIndex { $0.id == e.id } ?? 0, by: -1) } }
                            Button("Sposta dopo") { if draft.days.indices.contains(index) { libMove(&draft.days[index].exercises, day.exercises.firstIndex { $0.id == e.id } ?? 0, by: 1) } }
                        }
                }
                if day.exercises.isEmpty { LibCard { Text("Nessun esercizio in questo giorno.").taFont(15).foregroundStyle(t.sub) } }
            }
            Button(action: addExercises) {
                HStack(spacing: 8) { CraftIcon(name: "plus", size: 18); Text("Aggiungi un esercizio").taFont(15, .semibold) }.frame(maxWidth: .infinity, minHeight: 44)
            }.buttonStyle(TAPressStyle()).foregroundStyle(t.libTrain)
        }
        .alert("Nome del giorno", isPresented: $renaming) {
            TextField("Nome", text: $name)
            Button("Salva") { let n = name.trimmingCharacters(in: .whitespaces); if !n.isEmpty, draft.days.indices.contains(index) { draft.days[index].name = n } }
            Button("Annulla", role: .cancel) {}
        }
        .sheet(item: $week) { w in CEWeekSheet(draft: $draft, target: w).environmentObject(core) }
        .onAppear { if TrainingDemoPrep.has("--weeksheet"), let e = day.exercises.first { week = CEWeekTarget(day: day.id, ex: e.id, week: 2) } }
    }

    private var subtitle: String {
        if day.isRest { return "Riposo" }
        var s = String(localized: "\(day.totalSets) serie")
        if let m = checked["estimated_min"].int, m > 0 { s += String(localized: " · circa \(m) min") }
        if let g = day.gym { s += " · \(g)" }
        return s
    }

    private var menu: some View {
        let gyms = core.get("training.gyms.list").array.filter { !$0["id"].isNull }
        return Menu {
            Button("Rinomina") { name = day.name; renaming = true }
            if !day.isRest, !gyms.isEmpty {
                Menu("Palestra") {
                    Button(L10n.s(day.gym == nil ? L10n.s("Quella in uso ✓") : L10n.s("Quella in uso"))) { draft.days[index].gym = nil }
                    ForEach(gyms) { g in Button(L10n.s(g["name"].str + (day.gym == g["name"].str ? " ✓" : ""))) { draft.days[index].gym = g["name"].str } }
                }
            }
            Button("Duplica il giorno", action: duplicate)
            Button("Sposta prima") { libMove(&draft.days, index, by: -1) }.disabled(index == 0)
            Button("Sposta dopo") { libMove(&draft.days, index, by: 1) }.disabled(index == draft.days.count - 1)
            if !day.isRest, day.exercises.isEmpty { Button("Fanne un riposo") { draft.days[index].isRest = true; draft.days[index].name = "Riposo" } }
            Button("Elimina il giorno", role: .destructive, action: remove)
        } label: { CraftIcon(name: "dots", size: 21).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .menuStyle(.button).buttonStyle(TAPressStyle()).accessibilityLabel("Azioni per \(day.name)")
    }

    private func muscles(_ t: CraftTheme) -> some View {
        let list = whole == 0 ? day.exercises : draft.days.flatMap(\.exercises)
        var sets: [String: Int] = [:], count: [String: Int] = [:]
        for e in list where !e.muscle.isEmpty { sets[e.muscle, default: 0] += e.sets; count[e.muscle, default: 0] += 1 }
        let order = sets.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
        return LibCard {
            LibSeg(items: ["Questa seduta", "Tutto il ciclo"], sel: $whole)
            HStack(alignment: .center, spacing: 14) {
                TABodyMapView(sets: sets)
                VStack(spacing: 0) {
                    ForEach(order, id: \.key) { m in
                        HStack(spacing: 6) {
                            Text(L10n.s(m.key)).taFont(15, .medium).frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(count[m.key] ?? 0) es. · \(m.value) serie").taFont(13).foregroundStyle(t.sub)
                        }.frame(minHeight: 30).accessibilityElement(children: .combine)
                    }
                }
            }.padding(.top, 12)
        }
    }

    private func exercise(_ e: LibDraftEx, _ t: CraftTheme) -> some View {
        let k = day.exercises.firstIndex { $0.id == e.id } ?? 0
        let sup = checked["exercises"][k]["superset"].string
        var args = draft.planArgs
        args.merge(["sets": e.sets, "reps_min": e.repsMin, "reps_max": max(e.repsMax, e.repsMin), "rir": e.rir]) { a, _ in a }
        if !e.custom.isEmpty { args["custom"] = e.customArgs }
        args.merge(e.ownArgs) { a, _ in a }
        let ownWeeks = e.ownWeeks
        let weeks = core.get("training.programs.weeks", args).array
        // Settimane tutte uguali: un riquadro solo, e gli altri si aprono toccandolo.
        let shown = draft.periodized || !e.custom.isEmpty || !ownWeeks.isEmpty ? weeks : Array(weeks.prefix(1))
        return LibCard(pad: EdgeInsets(top: 10, leading: 16, bottom: 14, trailing: 16)) {
            HStack(spacing: 11) {
                TAThumb(figure: FigureView(name: e.name, muscle: e.muscle), small: true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(L10n.s(e.name)).taFont(16, .semibold).fixedSize(horizontal: false, vertical: true)
                    if !e.note.isEmpty { Text(L10n.s(e.note)).taFont(14).fixedSize(horizontal: false, vertical: true) }
                    Text(L10n.s([L10n.kind(e.muscle), e.loadKg.map { LibNum.kg($0) }, sup.map { String(localized: "superserie \($0)") }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))).taFont(13).foregroundStyle(t.sub)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button { edit(e.id) } label: { CraftIcon(name: "pencil", size: 18).foregroundStyle(t.sub).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(TAPressStyle()).accessibilityLabel("Modifica \(L10n.s(e.name))")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(shown) { w in
                        let n = w["week"].int ?? 1
                        Button { week = CEWeekTarget(day: day.id, ex: e.id, week: n) } label: { box(w, title: shown.count == 1 && draft.cycles > 1 ? L10n.s("Ogni settimana") : w["deload"].bool ? String(localized: "Settimana \(n) · scarico") : String(localized: "Settimana \(n)"), mine: e.custom[n] != nil || ownWeeks.contains(n), t) }
                            .buttonStyle(TAPressStyle())
                    }
                }.padding(.horizontal, 16)
            }.padding(.horizontal, -16).padding(.top, 6)
        }
    }

    private func box(_ w: J, title: String, mine: Bool, _ t: CraftTheme) -> some View {
        let sets = w["list"].array.map(LibSetTarget.init)
        // Serie tutte uguali: basta una riga.
        let same = sets.allSatisfy { $0 == sets.first }
        return VStack(alignment: .leading, spacing: 4) {
            Text(L10n.s(title + (mine ? L10n.s(" · tua") : ""))).taFont(13).foregroundStyle(mine ? t.libTrain : t.sub)
            if same, let s = sets.first {
                HStack(spacing: 10) {
                    Text("\(sets.count) × \(s.reps)").taFont(17, .semibold).fixedSize()
                    Spacer(minLength: 0)
                    TARirDot(rir: s.rir)
                }
            } else { TASetLines(sets: sets) }
        }
        .padding(12).frame(minWidth: 128, alignment: .topLeading)
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(mine ? t.libTrain : t.rule, lineWidth: 1) }
        .contentShape(Rectangle()).foregroundStyle(t.ink)
        .accessibilityElement(children: .combine).accessibilityHint("Modifica le serie di questa settimana")
    }
}

struct CEWeekTarget: Identifiable { let day: UUID, ex: UUID; var week: Int; var id: String { "\(ex)\(week)" } }

/// Le serie di un esercizio in una settimana, una per una.
struct CEWeekSheet: View {
    @Binding var draft: LibDraft
    let target: CEWeekTarget
    @EnvironmentObject private var core: CoreStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var sets: [LibSetTarget] = []
    @State private var start: [LibSetTarget] = []

    private var path: (Int, Int)? {
        guard let d = draft.days.firstIndex(where: { $0.id == target.day }), let e = draft.days[d].exercises.firstIndex(where: { $0.id == target.ex }) else { return nil }
        return (d, e)
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        if let (d, e) = path {
            let ex = draft.days[d].exercises[e]
            LibSheet(title: String(localized: "Settimana \(target.week)"), confirm: "Fatto", onConfirm: {
                if sets != start { draft.days[d].exercises[e].custom[target.week] = sets }
                dismiss()
            }, onCancel: { dismiss() }) {
                Text(L10n.s(ex.name)).taFont(20, .semibold).tracking(-0.6).padding(.horizontal, 5)
                ForEach(sets.indices, id: \.self) { i in
                    LibCard(pad: EdgeInsets(top: 10, leading: 16, bottom: 4, trailing: 16)) {
                        HStack {
                            Text("Serie \(i + 1)").taFont(13).foregroundStyle(t.sub).frame(maxWidth: .infinity, alignment: .leading)
                            if sets.count > 1 {
                                Button { sets.remove(at: i) } label: { CraftIcon(name: "x", size: 16).foregroundStyle(t.sub).frame(width: 44, height: 32).contentShape(Rectangle()) }
                                    .buttonStyle(TAPressStyle()).accessibilityLabel("Togli la serie \(i + 1)")
                            }
                        }
                        LibStep(label: "Ripetizioni da", value: at(i, \.repsMin), range: 1...50)
                        LibStep(label: "a", value: at(i, \.repsMax), range: 1...50)
                        LibStep(label: "Riserva", value: at(i, \.rir), range: 0...5)
                    }
                }
                LibButton(title: "Aggiungi una serie", style: .secondary, icon: "plus") { sets.append(sets.last ?? LibSetTarget(repsMin: ex.repsMin, repsMax: ex.repsMax, rir: ex.rir)) }
                    .disabled(sets.count >= 12)
                LibCard(pad: libTight) {
                    LibRows(items: [
                        LibRowItem(id: "all", title: "Copia in tutte le settimane", action: {
                            for w in 1...draft.cycles { draft.days[d].exercises[e].custom[w] = sets }
                            dismiss()
                        }),
                    ] + (ex.custom[target.week] == nil ? [] : [
                        LibRowItem(id: "auto", title: "Torna alle serie calcolate", sub: "Toglie le tue modifiche a questa settimana", action: {
                            draft.days[d].exercises[e].custom[target.week] = nil
                            dismiss()
                        }),
                    ]))
                }
            }
            .onAppear {
                guard sets.isEmpty else { return }
                var a = draft.planArgs
                a.merge(["sets": ex.sets, "reps_min": ex.repsMin, "reps_max": max(ex.repsMax, ex.repsMin), "rir": ex.rir]) { x, _ in x }
                if !ex.custom.isEmpty { a["custom"] = ex.customArgs }
                a.merge(ex.ownArgs) { x, _ in x }
                sets = core.get("training.programs.weeks", a).array.first { $0["week"].int == target.week }?["list"].array.map(LibSetTarget.init) ?? []
                start = sets
            }
        } else { Color.clear.onAppear { dismiss() } }
    }

    private func at(_ i: Int, _ k: WritableKeyPath<LibSetTarget, Int>) -> Binding<Int> {
        Binding(get: { sets.indices.contains(i) ? sets[i][keyPath: k] : 0 }, set: { v in
            guard sets.indices.contains(i) else { return }
            sets[i][keyPath: k] = v
            // Minimo e massimo non si scavalcano.
            if sets[i].repsMax < sets[i].repsMin { if k == \.repsMin { sets[i].repsMax = v } else { sets[i].repsMin = v } }
        })
    }
}

/// «Come è stato costruito»: le scelte che il programma ha considerato.
struct CEApplied: View {
    let lines: [String]
    @State var open = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        LibCard(pad: EdgeInsets(top: 4, leading: 16, bottom: open ? 14 : 4, trailing: 16)) {
            Button { CraftMotion.run { open.toggle() } } label: {
                HStack {
                    Text("Come è stato costruito").taFont(16, .semibold).frame(maxWidth: .infinity, alignment: .leading)
                    CraftIcon(name: "right", size: 16).foregroundStyle(t.sub).rotationEffect(.degrees(open ? 90 : 0))
                }.frame(minHeight: 48).contentShape(Rectangle())
            }.buttonStyle(TAPressStyle()).accessibilityValue(L10n.s(open ? L10n.s("Espanso") : L10n.s("Compresso")))
            if open {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(lines, id: \.self) { l in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            CraftIcon(name: "check", size: 14).foregroundStyle(t.libTrain)
                            Text(L10n.core(l)).taFont(15).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }
}

/// Impostazioni del programma.
struct CESettings: View {
    @Binding var draft: LibDraft
    let sessions: Int
    let regenerates: Bool
    let setSessions: (Int) -> Void
    var export: (() -> Void)?
    var duplicate: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var turningOff = false

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        LibSheet(title: "Impostazioni", confirm: nil, onCancel: { dismiss() }, cancel: "Chiudi") {
            LibCard {
                LibField(label: "Nome", text: $draft.name)
                CKLookPicker(color: $draft.color, icon: $draft.icon).padding(.top, 6)
            }
            LibCard(pad: libTight) {
                LibStep(label: "Sedute a settimana", value: Binding(get: { sessions }, set: { setSessions($0) }), range: 1...7)
                Text(L10n.s(regenerates ? L10n.s("Cambia il numero e la scheda si ricalcola con le tue scelte.") : L10n.s("Aggiunge una seduta vuota o toglie l’ultima se è vuota.")))
                    .taFont(13).foregroundStyle(t.sub).padding(.bottom, 10)
                Rectangle().fill(t.rule).frame(height: 1)
                LibStep(label: "Settimane del ciclo", value: $draft.cycles, range: 1...12)
            }
            LibCard(pad: libTight) {
                CKToggle(title: "Settimane diverse fra loro", sub: "Ripetizioni, riserva e scarico cambiano nel ciclo.",
                         on: Binding(get: { draft.periodized }, set: { on in if on { draft.repScheme = "linear" } else { turningOff = true } }))
                if draft.periodized {
                    Rectangle().fill(t.rule).frame(height: 1)
                    CKMenuRow(title: "Ripetizioni", options: [("fixed", "Fisse"), ("linear", "In calo"), ("reverse", "In aumento"), ("undulating", "Ondulate")], value: $draft.repScheme)
                    Rectangle().fill(t.rule).frame(height: 1)
                    CKMenuRow(title: "Riserva fra le settimane", options: [("fixed", "Uguale"), ("variable", "Variabile")], value: $draft.rirWeeks)
                    Rectangle().fill(t.rule).frame(height: 1)
                    CKMenuRow(title: "Riserva fra le serie", options: [("fixed", "Uguale"), ("falling", "Decrescente"), ("rising", "Crescente")], value: $draft.rirSets)
                    Rectangle().fill(t.rule).frame(height: 1)
                    CKMenuRow(title: "Scarico", sub: "Metà serie, due di riserva in più", options: [("none", "Nessuno"), ("first", "Prima settimana"), ("last", "Ultima settimana")],
                              value: Binding(get: { draft.deload ? draft.deloadAt : "none" }, set: { draft.deload = $0 != "none"; if $0 != "none" { draft.deloadAt = $0 } }))
                }
            }
            if draft.days.count > 1 {
                LibTitle(text: "Ordine dei giorni")
                LibCard(pad: libTight) {
                    CKLines(count: draft.days.count) { i in
                        HStack(spacing: 4) {
                            Text("\(i + 1) · \(L10n.s(draft.days[i].name))").taFont(15, .semibold).frame(maxWidth: .infinity, alignment: .leading)
                            arrow("Sposta prima", -90, i, -1, t)
                            arrow("Sposta dopo", 90, i, 1, t)
                        }.frame(minHeight: 52)
                    }
                }
            }
            if export != nil || duplicate != nil {
                LibCard(pad: libTight) {
                    LibRows(items: [export.map { LibRowItem(id: "export", title: "Esporta", chev: true, action: $0) },
                                    duplicate.map { LibRowItem(id: "dup", title: "Duplica la scheda", action: $0) }].compactMap { $0 })
                }
            }
        }
        .confirmationDialog("Rendere uguali tutte le settimane?", isPresented: $turningOff, titleVisibility: .visible) {
            Button("Sì, tutte uguali", role: .destructive) {
                draft.repScheme = "fixed"; draft.deload = false; draft.rirWeeks = "fixed"; draft.rirSets = "fixed"
                for d in draft.days.indices { for e in draft.days[d].exercises.indices { draft.days[d].exercises[e].custom = [:]; draft.days[d].exercises[e].clear("weeks") } }
            }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Si tolgono andamento, scarico e le serie che hai scritto per le singole settimane.") }
    }

    private func arrow(_ label: String, _ deg: Double, _ i: Int, _ by: Int, _ t: CraftTheme) -> some View {
        let off = !draft.days.indices.contains(i + by)
        return Button { CraftMotion.run { libMove(&draft.days, i, by: by) } } label: {
            CraftIcon(name: "right", size: 18).rotationEffect(.degrees(deg)).frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(TAPressStyle()).disabled(off).opacity(off ? 0.3 : 1).accessibilityLabel("\(L10n.s(label)): \(L10n.s(draft.days[i].name))")
    }
}
