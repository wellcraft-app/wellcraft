import SwiftUI
import UniformTypeIdentifiers

// Allenamento B: nuovo programma (guidato, da zero, importa), anteprima e modifica, libreria dei programmi.

/// Scelta degli attrezzi del programma guidato, uno per uno.
struct LibGearSheet: View {
    let list: [J]
    @Binding var selected: Set<String>
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        LibSheet(title: "Attrezzi", confirm: "Fatto", onConfirm: { dismiss() }, onCancel: { dismiss() }) {
            HStack(spacing: 6) {
                LibChip(text: "Tutti", on: selected.count == list.count) { selected = Set(list.map { $0["id"].str }) }
                LibChip(text: "Nessuno (corpo libero)", on: selected.isEmpty) { selected = [] }
            }
            LibCard(pad: libTight) {
                LibRows(items: list.map { g in
                    let id = g["id"].str
                    return LibRowItem(id: id, title: g["label"].str, sub: g["count"].int.map { String(localized: "\($0) esercizi") },
                                      trailing: AnyView(Toggle("", isOn: Binding(
                                        get: { selected.contains(id) },
                                        set: { if $0 { selected.insert(id) } else { selected.remove(id) } })).toggleStyle(TASwitchStyle(bare: true))
                                        .accessibilityLabel(L10n.s(g["label"].str))))
                })
            }
            Text("La scheda userà solo esercizi con gli attrezzi scelti. Gli esercizi a corpo libero ci sono sempre.")
                .taFont(14).foregroundStyle(t.sub).padding(.horizontal, 5)
        }
    }
}

// MARK: - 10b. Anteprima del programma

/// Sposta un elemento di un array (frecce su/giù).
func libMove<T>(_ a: inout [T], _ i: Int, by d: Int) {
    let j = i + d
    guard a.indices.contains(i), a.indices.contains(j) else { return }
    a.swapAt(i, j)
}

struct LibPreview: View {
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var draft: LibDraft?
    @State private var loaded = false
    @State private var editing: LibEditTarget?
    @State private var exporting = false
    @State private var exportFormat = "csv"
    @State private var exportDoc = LibTextDocument(text: "")
    @State private var exportFile = "programma.csv"
    @State private var showExport = false
    @State private var settings = false
    @State private var leaving = false
    @State private var error: String?
    /// Cambiata altrove e non salvata: si sceglie quale tenere. Il valore è se si stava anche attivando.
    @State private var conflict: Bool?

    /// La bozza modificata si conserva nell'archivio finché non si salva o si scarta.
    @State private var original: LibDraft?
    @State private var restored = false
    /// Chi ha scritto il programma, se è stata la tua IA (vedi AIMark.swift). Salvare dall'app lo fa tuo.
    @State private var writtenBy: String?
    @State private var removingDay: Int?
    @State private var undo: LibUndo?
    /// Istantanea della bozza appena generata dal programma guidato: finché non cambia, il numero di sedute rigenera il programma.
    @State private var generatedSnap: String?

    private func snapshot(_ d: LibDraft) -> String {
        (try? JSONSerialization.data(withJSONObject: d.args, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    private func keep(_ d: LibDraft?) {
        guard let d else { return }
        if let o = original, o.programId == d.programId, snapshot(o) == snapshot(d) {
            core.taDropDraft(d.programId)
        } else {
            // Il muscolo non va al nucleo con il salvataggio, ma serve per ridisegnare la bozza.
            var a = d.args
            a["days"] = d.days.map { day -> [String: Any] in
                var j = day.args
                if let id = day.dayId { j["id"] = id }
                if !day.weekdaysMine, !day.weekdays.isEmpty { j["weekdays"] = day.weekdays.map(String.init).joined(separator: ",") }
                j["exercises"] = day.exercises.map { e -> [String: Any] in var x = e.args; x["muscle"] = e.muscle; x["name"] = e.name; return x }
                return j
            }
            if let r = d.revision { a["revision"] = r }
            core.taKeepDraft(d.programId, a)
        }
    }
    private func discardChanges() {
        core.taDropDraft(draft?.programId); restored = false
        if let id = draft?.programId { open(id) } else { draft = nil; router.back() }
    }

    struct LibEditTarget: Identifiable { let day: UUID; let ex: UUID; var id: UUID { ex } }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let d = LibBridge.shared.draft {
            // Un programma nuovo prende il posto della bozza nuova di prima: per qualche secondo si può riavere.
            let before = d.programId == nil ? core.taDraft(nil) : J(nil)
            draft = d; LibBridge.shared.draft = nil; keep(d)
            if !before.isNull {
                UndoCenter.shared.offer(core, name: L10n.s("la bozza precedente")) { core.taKeepDraft(nil, before.dict); generatedSnap = nil; original = nil; restored = true; draft = LibDraft(before) }
            }
            generatedSnap = d.generator == nil ? nil : snapshot(d)
            return
        }
        let list = core.get("training.programs.list").array
        // Senza un programma chiesto si riprende la bozza di quello nuovo; le altre tornano aprendo il loro programma.
        let saved = core.taDraft(nil)
        if !saved.isNull, LibBridge.shared.programId == nil { draft = LibDraft(saved); restored = true; return }
        let id = LibBridge.shared.programId ?? list.first { $0["active"].bool }?["id"].int ?? list.first?["id"].int
        LibBridge.shared.programId = nil
        if let id { open(id) }
    }
    private func open(_ id: Int) {
        let p = core.get("training.programs.get", ["id": id])
        guard !p.isNull else { return }
        var d = LibDraft(p)
        writtenBy = p["written_by"].string
        d.replaces = core.get("training.programs.list").array.first { $0["active"].bool && $0["id"].int != id }?["name"].string
        original = d
        draft = d
        // Se di questo programma ci sono modifiche non salvate, si riprendono.
        let saved = core.taDraft(id)
        restored = !saved.isNull
        if restored {
            var edited = LibDraft(saved)
            edited.wasActive = d.wasActive
            edited.replaces = d.replaces
            draft = edited
        }
    }

    private func save(activate: Bool) {
        guard var d = draft else { return }
        var a = d.args
        a["activate"] = activate
        let before = core.get("training.programs.list").array.first { $0["active"].bool }?["id"].int
        let r: J
        switch core.taTry("training.programs.save", a) {
        case .success(let x): r = x
        case .failure(let f): if f.code == "changed" { conflict = activate } else { core.failure = f }; return
        }
        core.taDropDraft(d.programId); d.revision = r["revision"].string
        writtenBy = nil
        d.programId = r["id"].int
        original = d
        draft = d
        restored = false
        router.root()
        // Ciò che si seguiva prima torna con «Annulla»; la scheda salvata resta nella raccolta.
        if activate, let id = d.programId, id != before {
            PlanFlow.offer(core, J(["area": "strength", "now": id, "program_id": before.map { $0 as Any } ?? NSNull()] as [String: Any]), L10n.s(d.name))
        }
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let programs = core.get("training.programs.list").array
        Group {
            if let d = draft {
                page(d, programs: programs, t)
            } else if loaded {
                LibPage(title: "Schede") {
                    LibMessage(icon: "list", title: "Nessuna scheda", text: "Crea una scheda guidata, partendo da zero o da un file, e comparirà qui.",
                               action: "Crea una scheda", run: { router.open("nuovo") }).padding(.top, 4)
                }
            } else { Color.clear }
        }
        .onAppear {
            load()
            // Cattura della ripresa di una bozza: `--draft` con `--demo` e `--snapshot`.
            if TrainingDemoPrep.has("--weeks") { draft?.repScheme = "undulating"; draft?.deload = true }
            if TrainingDemoPrep.has("--settings") { settings = true }
            if TrainingDemoPrep.has("--undo"), let d = draft, let day = d.days.first, !day.exercises.isEmpty { undo = LibUndo(day: day.id, index: 0, exercise: draft!.days[0].exercises.remove(at: 0)) }
            if TrainingDemoPrep.has("--draft"), var d = draft, !d.days.isEmpty { d.days[0].name = "Spinta B"; draft = d; restored = true }
        }
        .onChange(of: draft) { _, d in keep(d) }
        .onReceive(NotificationCenter.default.publisher(for: .libOpenSearch)) { _ in router.show("cerca") }
        .fileExporter(isPresented: $showExport, document: exportDoc, contentType: exportFormat == "json" ? .json : .commaSeparatedText, defaultFilename: exportFile) { r in
            if case .failure(let e) = r { error = String(localized: "Non sono riuscito a salvare il file: \(e.localizedDescription)") }
        }
        .alert("Non è riuscito", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("OK") {} } message: { Text(L10n.s(error ?? "")) }
    }

    @ViewBuilder private func page(_ d: LibDraft, programs: [J], _ t: CraftTheme) -> some View {
        let isActive = d.wasActive
        // Serie e durata di ogni giorno le calcola il nucleo, anche per le modifiche non salvate.
        let estimates = core.get("training.programs.apply", ["program": d.args, "strict": false])["preview"]["days"].array
        let others = programs.filter { $0["id"].int != d.programId }
        let k = d.days.firstIndex { $0.id == d.open } ?? 0
        LibPage(title: d.name, trailingIcon: "gear", trailingLabel: "Impostazioni della scheda", trailingAction: { settings = true },
                actTitle: isActive ? L10n.s("Salva") : L10n.s("Attiva"), act: { save(activate: true) }, onBack: { leave(d) }) {
            if restored {
                LibCard(pad: EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)) {
                    HStack(spacing: 10) {
                        Text("Hai modifiche non salvate, riprese da dove eri.").taFont(13).foregroundStyle(t.sub).frame(maxWidth: .infinity, alignment: .leading)
                        Button("Scartale") { discardChanges() }.buttonStyle(TAPressStyle()).taFont(15, .semibold).foregroundStyle(t.libTrain).frame(minHeight: 44)
                    }
                }.padding(.vertical, 4)
            }
            CEDayTabs(draft: bound(d), addDay: addDay, addRest: addRest)
            if d.days.isEmpty {
                LibMessage(icon: "list", title: "La scheda è vuota", text: "Aggiungi un giorno per cominciare.").padding(.top, 8)
            } else if d.days.indices.contains(k) {
                CEDay(draft: bound(d), index: k, checked: k < estimates.count ? estimates[k] : J(nil),
                      addExercises: { addExercises(to: d.days[k].id) }, edit: { editing = LibEditTarget(day: d.days[k].id, ex: $0) },
                      duplicate: { duplicateDay(k) }, remove: { removingDay = k })
            }
            if !isActive { LibButton(title: "Salva nella raccolta", style: .secondary) { save(activate: false) }.padding(.top, 14) }
            if !d.applied.isEmpty { CEApplied(lines: d.applied).padding(.top, 12) }
            AIWrittenMark(by: writtenBy)
            if let r = d.replaces, !isActive {
                Text("«\(r)» resta nella raccolta.").taFont(13).foregroundStyle(t.sub).padding(.horizontal, 5).padding(.top, 8)
            }
            ForEach(d.warnings, id: \.self) { w in Text(L10n.core(w)).taFont(13).foregroundStyle(t.sub).padding(.horizontal, 5).padding(.top, 4) }
            if !others.isEmpty {
                LibTitle(text: "Raccolta", count: others.count == 1 ? L10n.s("1 altra scheda") : String(localized: "\(others.count) altre schede")).padding(.top, 18)
                LibCard(pad: libTight) {
                    LibRows(items: others.map { p in
                        LibRowItem(id: p["id"].str, lead: AnyView(LibGlyph(icon: "list")), title: p["name"].str,
                                   sub: String(localized: "\(p["days"].int ?? 0) giorni") + (p["active"].bool ? L10n.s(" · attivo") : ""),
                                   trailing: AnyView(libMenu(p)), chev: false, action: { open(p["id"].int ?? 0) }, delete: .init { remove(p) })
                    })
                }.padding(.top, 6)
            }
        }
        .sheet(isPresented: $settings) {
            CESettings(draft: bound(d), sessions: trainingCount(d), regenerates: pristine(d), setSessions: setSessions,
                       export: d.programId == nil ? nil : { settings = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exporting = true } },
                       duplicate: d.programId == nil ? nil : { settings = false; duplicate(d) }).environmentObject(core)
        }
        .confirmationDialog("Questa scheda è cambiata altrove", isPresented: Binding(get: { conflict != nil }, set: { if !$0 { conflict = nil } }), titleVisibility: .visible, presenting: conflict) { on in
            Button("Salva la mia versione") {
                guard let id = draft?.programId else { return }
                do { draft?.revision = try core.read("training.programs.get", ["id": id])["revision"].str; save(activate: on) } catch { core.failure = error as? CoreFailure }
            }
            Button("Apri quella nuova", role: .destructive) { discardChanges() }
            Button("Annulla", role: .cancel) {}
        } message: { _ in Text("Le tue modifiche non sono ancora salvate. Salvando la tua versione, i cambiamenti fatti altrove si perdono.") }
        .confirmationDialog("Uscire senza salvare?", isPresented: $leaving, titleVisibility: .visible) {
            if fromGuide { Button("Torna alla guida") { router.back() } }
            Button("Esci e riprendi dopo") { fromGuide ? router.root() : router.back() }
            Button("Esci e scarta le modifiche", role: .destructive) {
                core.taDropDraft(d.programId); original = nil; draft = nil
                fromGuide ? router.root() : router.back()
            }
            Button("Resta qui", role: .cancel) {}
        } message: { Text("Le modifiche restano in sospeso finché non le salvi o le scarti.") }
        .sheet(item: $editing) { target in
            LibExerciseEditSheet(draft: Binding(get: { draft ?? d }, set: { draft = $0 }), target: target, removed: { undo = $0 }).environmentObject(core)
        }
        .overlay(alignment: .bottom) { LibUndoBar(undo: $undo, days: draft?.days.map(\.id) ?? []) { u in if var d = draft { u.restore(&d); draft = d } }.padding(.bottom, 92) }
        .confirmationDialog("Eliminare il giorno?", isPresented: Binding(get: { removingDay != nil }, set: { if !$0 { removingDay = nil } }), titleVisibility: .visible) {
            Button("Elimina il giorno", role: .destructive) { if let i = removingDay, d.days.indices.contains(i) { draft?.days.remove(at: i); draft?.perWeek = max(1, draft.map { trainingCount($0) } ?? 1) } }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Si tolgono anche i suoi esercizi.") }
        .confirmationDialog("Esporta «\(d.name)»", isPresented: $exporting, titleVisibility: .visible) {
            Button("CSV (Excel)") { export("csv") }
            Button("JSON") { export("json") }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Si esporta la versione salvata, senza le modifiche non ancora salvate.") }
    }

    /// Le sedute già fatte restano nello storico.
    private func remove(_ p: J) {
        guard let id = p["id"].int, UndoCenter.shared.remove(core, "training.programs.delete", ["id": id], name: L10n.s(p["name"].str)), draft?.programId == id else { return }
        core.taDropDraft(id); draft = nil; router.root()
    }
    private func libMenu(_ p: J) -> some View {
        Menu {
            Button("Apri") { open(p["id"].int ?? 0) }
            if !p["active"].bool { Button("Attiva") { PlanFlow.follow(core, "strength", id: p["id"].int ?? 0, name: L10n.s(p["name"].str)); if let i = draft?.programId, i == p["id"].int { draft?.wasActive = true } } }
            Button("Duplica") { core.perform("training.programs.duplicate", ["id": p["id"].int ?? 0]) }
            Button("Elimina", role: .destructive) { remove(p) }
        } label: { CraftIcon(name: "dots", size: 21).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .menuStyle(.button).buttonStyle(TAPressStyle()).accessibilityLabel("Azioni per \(L10n.s(p["name"].str))")
    }

    private func export(_ format: String) {
        guard let id = draft?.programId else { error = "Salva la scheda prima di esportarla."; return }
        let r: J
        do { r = try core.call("training.export.program", ["id": id, "format": format]) }
        catch let e as CoreFailure { error = String(localized: "Esportazione non riuscita. \(e.message)"); return }
        catch { self.error = "Esportazione non riuscita."; return }
        exportFormat = format
        exportFile = r["filename"].str
        exportDoc = LibTextDocument(text: r["text"].str, type: format == "json" ? .json : .commaSeparatedText)
        showExport = true
    }

    private func trainingCount(_ d: LibDraft) -> Int { d.days.filter { !$0.isRest }.count }
    private func pristine(_ d: LibDraft) -> Bool { d.generator != nil && generatedSnap == snapshot(d) }

    private func bound(_ d: LibDraft) -> Binding<LibDraft> { Binding(get: { draft ?? d }, set: { draft = $0 }) }

    /// Si arriva qui dalla guida: «indietro» può tornarci con le risposte ancora lì.
    private var fromGuide: Bool { router.path.dropLast().last?.screen == "nuovo" }

    private func leave(_ d: LibDraft) {
        if let o = original, snapshot(o) == snapshot(d) { router.back() } else { leaving = true }
    }

    /// Sul programma appena generato rigenera con le stesse scelte; altrimenti aggiunge una seduta vuota o toglie l'ultima.
    private func setSessions(_ target: Int) {
        guard let d = draft else { return }
        let n = trainingCount(d)
        guard target != n, (1...7).contains(target) else { return }
        if pristine(d), let g = d.generator, let data = g.data(using: .utf8), var a = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            a["sessions"] = target
            if let r = try? core.call("training.programs.generate", a) {
                var nd = LibDraft(r)
                nd.name = d.name; nd.color = d.color; nd.icon = d.icon
                nd.replaces = d.replaces
                nd.generator = (try? JSONSerialization.data(withJSONObject: a, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) }
                generatedSnap = snapshot(nd)
                draft = nd
                return
            }
        }
        if target > n {
            addDay()
        } else if let i = d.days.lastIndex(where: { !$0.isRest }) {
            if d.days[i].exercises.isEmpty { draft?.days.remove(at: i); draft?.perWeek = target } else { removingDay = i }
        }
    }

    private func addDay() {
        guard draft != nil else { return }
        let n = LibDraftDay(name: String(localized: "Seduta \((draft?.days.count ?? 0) + 1)"))
        draft?.days.append(n)
        draft?.open = n.id
        draft?.perWeek = draft.map { trainingCount($0) } ?? 1
    }

    private func addRest() {
        guard draft != nil else { return }
        let rest = LibDraftDay(name: "Riposo", isRest: true)
        draft?.days.append(rest)
        draft?.open = rest.id
    }

    /// La copia parte dalla versione salvata e si apre subito.
    private func duplicate(_ d: LibDraft) {
        guard let id = d.programId, let r = core.perform("training.programs.duplicate", ["id": id]), let new = r["id"].int else { return }
        open(new)
    }

    private func duplicateDay(_ i: Int) {
        guard var copy = draft?.days[i] else { return }
        copy.id = UUID(); copy.dayId = nil; copy.name += " (copia)"; copy.weekdays = []; copy.weekdaysMine = false
        copy.exercises = copy.exercises.map { var e = $0; e.id = UUID(); return e }
        draft?.days.insert(copy, at: i + 1)
        draft?.open = copy.id
    }

    private func addExercises(to day: UUID) {
        LibBridge.shared.pick = LibPickRequest(title: "Aggiungi al giorno") { ids in
            guard let di = draft?.days.firstIndex(where: { $0.id == day }) else { return }
            for id in ids {
                let e = core.get("training.exercises.get", ["id": id])
                if e.isNull { continue }
                draft?.days[di].isRest = false
                draft?.days[di].exercises.append(LibDraftEx(exerciseId: id, name: e["name"].str, muscle: e["muscle"].str, restS: 90))
            }
        }
        router.show("cerca")
    }
}

// MARK: - Modifica di un esercizio del programma

/// Un esercizio appena tolto da un giorno della bozza.
struct LibUndo: Equatable {
    let day: UUID, index: Int, exercise: LibDraftEx
    func restore(_ d: inout LibDraft) {
        guard let k = d.days.firstIndex(where: { $0.id == day }) else { return }
        d.days[k].exercises.insert(exercise, at: min(index, d.days[k].exercises.count))
        d.open = day
    }
}

/// «Tolto … · Annulla», in fondo alla pagina per dieci secondi.
struct LibUndoBar: View {
    @Binding var undo: LibUndo?
    /// I giorni del programma aperto: se quello dell'esercizio non c'è più, «Annulla» non avrebbe dove rimetterlo.
    let days: [UUID]
    let restore: (LibUndo) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack { bar }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: undo)
            .onChange(of: days) { _, now in if let u = undo, !now.contains(u.day) { undo = nil } }
    }

    @ViewBuilder private var bar: some View {
        let t = CraftTheme(dark: scheme == .dark)
        if let u = undo {
            HStack(spacing: 10) {
                Text("Tolto: \(L10n.s(u.exercise.name))").taFont(15).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                Button { restore(u); undo = nil } label: { Text("undo.action").taFont(15, .semibold).frame(minHeight: TAMeasure.tap).contentShape(Rectangle()) }.buttonStyle(TAPressStyle())
            }
            .foregroundStyle(t.onAction).padding(.horizontal, 16).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 17).fill(t.action))
            .padding(.horizontal, TAMeasure.margin).frame(maxWidth: 620)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            .onAppear { AccessibilityNotification.Announcement(String(localized: "Tolto \(L10n.s(u.exercise.name)). Puoi annullare.")).post() }
            .task(id: u.exercise.id) {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                if !Task.isCancelled { undo = nil }
            }
        }
    }
}

struct LibExerciseEditSheet: View {
    @Binding var draft: LibDraft
    let target: LibPreview.LibEditTarget
    var removed: (LibUndo) -> Void = { _ in }
    /// Toccato «Fatto», anche senza cambiare niente.
    var confirmed: () -> Void = {}
    @EnvironmentObject private var core: CoreStore
    @Environment(\.dismiss) private var dismiss
    @State private var load = ""
    /// Serie, ripetizioni e riserva all'apertura: se cambiano, le serie scritte una per una non valgono più.
    @State private var before: LibDraftEx?
    @State private var confirmRemove = false
    @Environment(\.colorScheme) private var scheme

    private var di: Int? { draft.days.firstIndex { $0.id == target.day } }
    private var ei: Int? { di.flatMap { d in draft.days[d].exercises.firstIndex { $0.id == target.ex } } }

    var body: some View {
        if let d = di, let e = ei {
            let ex = draft.days[d].exercises[e]
            LibSheet(title: ex.name, confirm: "Fatto", onConfirm: { confirmed(); commit(d, e) }, onCancel: { dismiss() }) {
                LibCard {
                    LibStep(label: "Serie", value: $draft.days[d].exercises[e].sets, range: 1...12)
                    Rectangle().fill(CraftTheme(dark: scheme == .dark).rule).frame(height: 1)
                    LibStep(label: "Ripetizioni da", value: $draft.days[d].exercises[e].repsMin, range: 1...50)
                    LibStep(label: "a", value: $draft.days[d].exercises[e].repsMax, range: 1...50)
                    LibStep(label: "Ripetizioni in riserva", value: $draft.days[d].exercises[e].rir, range: 0...5)
                    LibStep(label: "Recupero", value: $draft.days[d].exercises[e].restS, range: 15...600, step: 15, unit: " s")
                    LibField(label: "Carico di partenza (kg)", text: $load, prompt: "Come l’ultima volta", numeric: true)
                    LibField(label: "Nota", text: noteText, prompt: "Presa, tempo, variante")
                    if ex.own["set_list"] != nil {
                        Text("Ogni serie ha il suo obiettivo. Se cambi serie, ripetizioni o riserva qui, diventano tutte uguali.")
                            .taFont(13).foregroundStyle(CraftTheme(dark: scheme == .dark).sub).padding(.top, 6)
                    }
                }
                LibCard(pad: libTight) {
                    LibRows(items: [
                        LibRowItem(id: "superset", title: ex.superset != nil ? L10n.s("Togli dalla superserie") : L10n.s("Superserie con il successivo"),
                                   sub: ex.superset == nil && e == draft.days[d].exercises.count - 1 ? L10n.s("Serve un esercizio dopo questo") : nil,
                                   action: { toggleSuperset(d, e) }),
                        LibRowItem(id: "up", title: "Sposta su", action: { libMove(&draft.days[d].exercises, e, by: -1); dismiss() }),
                        LibRowItem(id: "down", title: "Sposta giù", action: { libMove(&draft.days[d].exercises, e, by: 1); dismiss() }),
                        LibRowItem(id: "swap", title: "Sostituisci con un altro esercizio", chev: true, action: { replace(d, e) }),
                    ])
                }
                LibButton(title: "Togli dal giorno", style: .secondary, icon: "trash") { confirmRemove = true }
            }
            .confirmationDialog("Togliere «\(L10n.s(ex.name))» dal giorno?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Togli dal giorno", role: .destructive) {
                    let day = draft.days[d].id
                    removed(LibUndo(day: day, index: e, exercise: draft.days[d].exercises.remove(at: e)))
                    dismiss()
                }
                Button("Annulla", role: .cancel) {}
            } message: { Text("L’esercizio esce da questo giorno della scheda, con serie, ripetizioni e carico di partenza.") }
            .onAppear { load = LibNum.text(ex.loadKg); before = before ?? ex }
            // Anche chi chiude senza «Fatto»: le modifiche ai numeri sono già nella bozza.
            .onDisappear { reconcile() }
        } else { Color.clear.onAppear { dismiss() } }
    }

    private var noteText: Binding<String> {
        Binding(get: { if let d = di, let e = ei { return draft.days[d].exercises[e].note } else { return "" } },
                set: { if let d = di, let e = ei { draft.days[d].exercises[e].note = String($0.prefix(200)) } })
    }

    private func commit(_ d: Int, _ e: Int) {
        draft.days[d].exercises[e].loadKg = LibNum.parse(load, was: draft.days[d].exercises[e].loadKg)
        if draft.days[d].exercises[e].repsMax < draft.days[d].exercises[e].repsMin { draft.days[d].exercises[e].repsMax = draft.days[d].exercises[e].repsMin }
        dismiss()
    }

    private func reconcile() {
        guard let d = di, let e = ei else { return }
        let ex = draft.days[d].exercises[e]
        if let b = before, (b.sets, b.repsMin, b.repsMax, b.rir) != (ex.sets, ex.repsMin, ex.repsMax, ex.rir) { draft.days[d].exercises[e].clear("set_list") }
        // Anche il carico scritto: se non si legge come numero resta quello di prima.
        let kg = LibNum.parse(load, was: ex.loadKg)
        if kg != nil || load.trimmingCharacters(in: .whitespaces).isEmpty { draft.days[d].exercises[e].loadKg = kg }
        if let b = before, !b.note.isEmpty, ex.note.isEmpty { draft.days[d].exercises[e].cleared.insert("note") }
    }

    /// Lega o scioglie; il nucleo scrive le etichette A, B… e scioglie i gruppi rimasti di uno.
    private func toggleSuperset(_ d: Int, _ e: Int) {
        if draft.days[d].exercises[e].superset != nil {
            draft.days[d].exercises[e].superset = nil
        } else {
            guard e + 1 < draft.days[d].exercises.count else { return }
            let label = draft.days[d].exercises[e + 1].superset ?? "\(Character(UnicodeScalar(65 + e % 26)!))\(e)"
            draft.days[d].exercises[e].superset = label
            draft.days[d].exercises[e + 1].superset = label
        }
        commit(d, e)
    }

    private func replace(_ d: Int, _ e: Int) {
        let day = target.day, ex = target.ex, like = draft.days[d].exercises[e].exerciseId
        dismiss()
        LibBridge.shared.pick = LibPickRequest(single: true, title: "Sostituisci esercizio", like: like) { ids in
            guard let id = ids.first, let di = draft.days.firstIndex(where: { $0.id == day }), let ei = draft.days[di].exercises.firstIndex(where: { $0.id == ex }) else { return }
            let n = core.get("training.exercises.get", ["id": id])
            draft.days[di].exercises[ei].exerciseId = id
            draft.days[di].exercises[ei].name = n["name"].str
            draft.days[di].exercises[ei].muscle = n["muscle"].str
            draft.days[di].exercises[ei].loadKg = nil
            draft.days[di].exercises[ei].note = "" // parlava dell'esercizio di prima
        }
        // La ricerca si apre dopo la chiusura di questo foglio.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NotificationCenter.default.post(name: .libOpenSearch, object: nil) }
    }
}

extension Notification.Name { static let libOpenSearch = Notification.Name("wellcraft.lib.openSearch") }
