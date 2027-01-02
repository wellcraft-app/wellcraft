import SwiftUI
import MapKit

// Seduta in corso, timer di recupero, corsa, timer a intervalli e allungamento.
// Tutto passa dai comandi `training.*` del nucleo: qui non c'è calcolo di carichi, volumi o passi.

private func clock(_ s: Int) -> String { String(format: "%d:%02d", max(0, s) / 60, max(0, s) % 60) }
private func pace(_ s: Double?) -> String { guard let s, s > 0 else { return "—" }; return String(format: "%d:%02d /km", Int(s) / 60, Int(s) % 60) }
private func isoNow() -> String { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"; return f.string(from: Date()) }
private func parseISO(_ s: String) -> Date? { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"; return f.date(from: String(s.prefix(19))) }

// MARK: - Seduta

/// Un riquadro alla volta, sotto la testata o sotto un esercizio (per posizione: lo stesso esercizio può comparire due volte).
private enum WorkoutTop: String, Identifiable {
    case finish = "Termina la seduta", rename = "Nome della seduta", settings = "Impostazioni allenamento", gym = "Palestra"
    var id: String { rawValue }
}
private struct WorkoutPanel: Identifiable, Equatable {
    enum Kind: String { case replace = "Sostituisci l'esercizio", note = "Nota per l'esercizio", info = "Info", plates = "Dischi", progression = "Progressione", goals = "Obiettivi", superset = "Superserie", warmup = "Serie di riscaldamento", figure = "Esecuzione" }
    let at: Int, kind: Kind
    /// Le serie di riscaldamento proposte, da confermare.
    var text = ""
    var id: String { "\(at)-\(kind.rawValue)" }
}

struct MacWorkoutView: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var runtime = TrainingRuntime.shared
    @State private var adding = false
    /// La serie di cui si sceglie il tipo.
    @State private var typing: TASetRow?
    /// Un esercizio che compare più volte: prima di toglierlo si chiede.
    @State private var doubled: J?
    @State private var top: WorkoutTop?
    @State private var panel: WorkoutPanel?
    @State private var noteText = ""
    @State private var newName = ""
    @State private var confirmDiscard = false
    @State private var confirmReset = false
    @State private var legend = false
    @State private var draft = TAFinishDraft(J(nil))
    @State private var finishError: String?
    /// Vista concentrata, sull'esercizio di cui si è fatta l'ultima serie.
    @State private var focusing = CraftLaunch.args.contains("--focus")
    @State private var current: Int?
    @State private var width: CGFloat = 1200
    @State private var summary: J?
    /// Serie per cui si è scelto «Non indicata»: la spunta non registra la riserva prevista.
    @State private var rirUnknown: Set<Int> = []
    /// Proposte di adattamento dopo una serie, le stesse nella pagina e a schermo intero.
    @State private var adapts = TAAdapts()
    /// L'esercizio che si guarda nella vista concentrata, quando non è quello in corso.
    @State private var watching: Int?
    @State private var tickError: (message: String, retry: () -> Void)?
    /// Un numero scritto e non salvato: la sua serie non si segna «fatta» con quello di prima senza dirlo.
    @State private var unsaved: [Int: (args: [String: Any], message: String)] = [:]

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let w = core.get("training.workout.active")
        Group {
            // Il riepilogo prende il posto della seduta appena chiusa: niente finestra.
            if let summary { ScrollView { MacWorkoutSummary(w: summary, note: runtime.finishedNote) { self.summary = nil; nav.show(.trainHome) }.frame(maxWidth: .infinity) }.deskBar { EmptyView() } }
            else if w.isNull { Color.clear.deskBar { EmptyView() } } else { active(w, t) }
        }
        .background(MacStyle.window)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // Solo per le catture con l'archivio demo: `--mac-start 1` apre la prossima seduta.
        .onAppear { if CraftLaunch.value("--mac-start") != nil, w.isNull, !core.get("training.next").isNull { core.perform("training.workout.start", ["program_day_id": core.get("training.next")["day"]["id"].int ?? 0]) } }
        // Chiusa o scartata la seduta, «Seduta» non ha più niente da mostrare.
        .onChange(of: w.isNull) { _, gone in if gone, summary == nil { nav.show(.trainHome) } }
    }

    private func active(_ w: J, _ t: CraftTheme) -> some View {
        let wid = w["id"].int ?? 0
        let data = TASessionData.exercises(w, widen: false)
        let now = data.first { $0.id == current && $0.hasOpen } ?? data.first { $0.hasOpen } ?? data.last
        let idle = now?.rest ?? TASettings.load(core).restDefault
        let next = TASessionData.nextText(data, current: now?.id)
        return VStack(spacing: 0) {
            header(w, t, w["paused"].bool)
            // A schermo intero la mostra quella vista: qui sotto sarebbe letta due volte.
            if !focusing { adaptation }
            if let tickError { TAInlineError(title: "La serie non è stata salvata", message: tickError.message, retry: tickError.retry).padding(.horizontal, 20).padding(.bottom, 8) }
            if runtime.restEnd != nil { restBanner(t) }
            page(w, data, t)
        }
        .overlay {
            if focusing {
                TAFocusView(exercise: pending(data.first { $0.place == watching } ?? now), look: TAFocusLook(data, current: now, watching: watching),
                            go: { watching = TAFocusLook.go($0, data, current: now) }, back: { watching = nil }, adapts: $adapts,
                            change: { s, a in write(s, a.filter { $0.key != "id" }) },
                            rest: idle, next: next, rir: { shownRir($0, $1) }, setRir: { setRir($0, $1) }, done: { s, e in tick(s, e, on: true) }, close: { focusing = false; watching = nil }, list: data.contains(where: \.hasOpen),
                            errorMessage: tickError?.message, retry: tickError?.retry ?? {}).transition(.opacity)
            }
        }
        .deskBar(lead: { HStack(spacing: 0) { Spacer(minLength: 0); rest(idle, next) } }, trail: { commands(w) })
        .modifier(TADiscard(asking: $confirmDiscard, workoutId: wid, then: { top = nil; focusing = false }))
        .modifier(TADoubled(name: doubled?["name"].str, asking: Binding(get: { doubled != nil }, set: { if !$0 { doubled = nil } })) { [doubled] in if let ex = doubled { takeOff(wid, ex) } })
        .confirmationDialog("Azzerare la seduta?", isPresented: $confirmReset) {
            Button("Azzera", role: .destructive) { if core.perform("training.workout.reset", ["id": wid]) != nil { runtime.skipRest(); forgetReps() } }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Le serie spuntate tornano da fare e il tempo riparte da zero. Esercizi e carichi restano.") }
    }

    @ViewBuilder private var adaptation: some View {
        if let e = adapts.latest, let p = adapts[e] {
            HStack(spacing: 10) {
                Text(p.applied ? L10n.s("Serie successive adattate.") : p.text).deskType(.body).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if p.applied {
                    Button("undo.action") { adapts.undo(core, e) }
                    Button("Chiudi") { adapts.close(e) }
                } else {
                    Button("Applica") { adapts.apply(core, e) }
                    Button("No") { adapts.close(e) }
                }
            }.padding(.horizontal, 20).padding(.vertical, 8)
        }
    }

    private func page(_ w: J, _ data: [TAExercise], _ t: CraftTheme) -> some View {
        let wid = w["id"].int ?? 0, all = w["exercises"].array
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Il riquadro scorre con la pagina. Da chiuso non occupa niente, nemmeno lo spazio fra le righe.
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: 0).id("top")
                            .deskBelow(item: $top, title: top?.rawValue ?? "") { which in topPanel(which, w, t) }
                            .padding(.horizontal, top == .finish || top == .rename ? -DeskTileMetrics.side : 0).padding(.bottom, top == nil ? 0 : 14)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 540), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                            // Per posizione: lo stesso esercizio può comparire due volte.
                            ForEach(Array(zip(all, data).enumerated()), id: \.offset) { i, x in exerciseCard(i, x.0, wid, t, all, x.1, data) }
                        }
                    }
                    HStack {
                        Button { adding = true } label: { Label("Aggiungi esercizi", systemImage: "plus") }.deskOpener(adding)
                        Spacer(minLength: 0)
                        Button("Come si legge") { legend.toggle() }.buttonStyle(.deskLink).deskOpener(legend)
                    }
                    .deskBelow(isPresented: $legend, title: "Come si legge") {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack { Text("Come si legge").deskType(.head, .semibold); Spacer(); Button("Chiudi") { legend = false }.deskCancel() }
                            SessionLegend().deskType(.body)
                        }
                    }
                    .deskBelow(isPresented: $adding, title: "Aggiungi esercizi") {
                        VStack(alignment: .leading, spacing: 8) {
                            TAExercisePicker(title: "Aggiungi esercizi", multi: true, exclude: Set(data.map(\.id)), cancel: { adding = false }) { ids in
                                if ids.isEmpty || core.perform("training.workout.add_exercises", ["workout_id": wid, "exercise_ids": ids, "sets": 3]) != nil { adding = false }
                            }.frame(height: 560)
                            HStack { Spacer(); Button("Annulla") { adding = false }.deskCancel() }
                        }
                    }
                }.padding(20)
            }
            // Il riquadro è legato al posto: se l'esercizio cambia posto lo segue, se non c'è più si chiude. Se no la nota andrebbe a un altro.
            .onChange(of: all.map { $0["exercise_id"].int ?? 0 }) { old, now in
                guard let p = panel, old.indices.contains(p.at) else { return }
                let same = old[..<p.at].filter { $0 == old[p.at] }.count, places = now.indices.filter { now[$0] == old[p.at] }
                if !places.indices.contains(same) { panel = nil } else if places[same] != p.at { panel = WorkoutPanel(at: places[same], kind: p.kind, text: p.text) }
            }
            .onChange(of: top) { _, now in if now != nil { withAnimation(CraftMotion.animation(.fade)) { proxy.scrollTo("top", anchor: .top) } } }
        }
    }

    // MARK: Testata: lo stesso ordine del telefono

    private func rest(_ idle: Int, _ next: String) -> some View {
        HStack(spacing: 8) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let left = runtime.restEnd == nil ? idle : runtime.remaining(ctx.date)
                Text(L10n.s(clock(left))).deskType(.head, .semibold).monospacedDigit().opacity(runtime.restEnd == nil ? 0.75 : 1).fixedSize()
                    .accessibilityLabel(runtime.restEnd == nil ? String(localized: "Recupero di \(clock(left)), non avviato") : String(localized: "Recupero, restano \(clock(left))"))
            }
            Button { runtime.pressRest(idle: idle, next: next) } label: { Label(runtime.restButton.label, systemImage: runtime.restButton.icon) }
                .environment(\.deskBandBare, true).help(runtime.restButton.label)
        }
    }

    private func commands(_ w: J) -> some View {
        let wid = w["id"].int ?? 0, paused = w["paused"].bool, bare = width < 1120
        return HStack(spacing: 10) {
            DeskTimerButton(words: !bare)
            Button { core.perform(paused ? "training.workout.resume" : "training.workout.pause", ["id": wid]) } label: { Label(L10n.s(paused ? L10n.s("Riprendi") : L10n.s("Pausa")), systemImage: paused ? "play.fill" : "pause.fill") }
                .help(L10n.s(paused ? L10n.s("Riprendi la seduta") : L10n.s("Metti in pausa la seduta")))
            Menu {
                Button("Vista concentrata") { watching = nil; focusing = true }
                Divider()
                Button("Rinomina la seduta") { newName = w["name"].str; top = .rename }
                Button("Impostazioni allenamento") { top = .settings }
                Button("Palestra") { top = .gym }
                Divider()
                Button("Esporta in CSV") { export(wid, "csv") }
                Button("Esporta in JSON") { export(wid, "json") }
                Divider()
                Button("Azzera la seduta…") { confirmReset = true }
            } label: { if bare { CraftIcon(name: "dots", size: 18, said: L10n.s("Altro")) } else { Label("Altro", systemImage: "ellipsis") } }
                .menuStyle(.button).menuIndicator(.hidden).fixedSize().help("Altro")
            Button { confirmDiscard = true } label: { Label("Scarta", image: "icon-trash") }.help("Scarta la seduta")
            // Lontano da «Scarta»: un clic sbagliato non deve arrivare a togliere la seduta.
            Button { if top != .finish { draft = TAFinishDraft(w); finishError = nil; top = .finish } } label: { Label("Termina", systemImage: "checkmark.circle") }
                .buttonStyle(DeskBandButton(main: true)).padding(.leading, 18).help("Termina la seduta").deskOpener(top == .finish)
        }.environment(\.deskBandBare, bare).fixedSize()
    }

    private func export(_ id: Int, _ format: String) {
        guard let r = core.perform("training.export.history", ["id": id, "format": format]) else { return }
        MacExport.save(name: r["filename"].str, text: r["text"].str)
    }

    // MARK: Riquadri sotto la testata

    @ViewBuilder private func topPanel(_ which: WorkoutTop, _ w: J, _ t: CraftTheme) -> some View {
        switch which {
        case .finish: finish(w, t).padding(16).background(t.surface, in: RoundedRectangle(cornerRadius: 16))
        case .rename:
            VStack(alignment: .leading, spacing: 12) {
                Text("Nome della seduta").deskType(.head, .semibold)
                TextField("Nome", text: $newName).accessibilityLabel("Nome della seduta").textFieldStyle(DeskFieldStyle())
                HStack { Spacer(); Button("Annulla") { top = nil }.deskCancel()
                    Button("Salva") { if core.perform("training.workout.rename", ["id": w["id"].int ?? 0, "name": newName]) != nil { top = nil } }.buttonStyle(.deskPrimary) }
            }.deskDraft(newName).padding(16).background(t.surface, in: RoundedRectangle(cornerRadius: 16))
        case .settings: TASettingsSheet { top = nil }.frame(height: 480)
        case .gym: TAGymSheet { top = nil }.frame(height: 480)
        }
    }

    private func takeOff(_ wid: Int, _ ex: J) { UndoCenter.shared.remove(core, "training.workout.remove_exercise", ["workout_id": wid, "exercise_id": ex["exercise_id"].int ?? 0], name: L10n.s(ex["name"].str)) }

    private func finish(_ w: J, _ t: CraftTheme) -> some View {
        let change = TAFinish.changes(core, w)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Termina la seduta").deskType(.head, .semibold)
            Text(TAFinish.counts(w)).deskType(.body)
            if (w["sets_done"].int ?? 0) == 0 {
                HStack { Spacer(); Button("Annulla") { top = nil }.deskCancel(); Button("Scarta la seduta…", role: .destructive) { confirmDiscard = true } }
            } else {
                // Toccare la scelta la toglie: all'apertura non ce n'è nessuna.
                DeskSegment(selection: Binding(get: { draft.feel }, set: { draft.feel = $0 == draft.feel ? "" : $0 }), options: TAFinish.feels).fixedSize().accessibilityLabel("Com’è andata?")
                TextField("Nota sulla seduta", text: $draft.note, axis: .vertical).accessibilityLabel("Nota sulla seduta").lineLimit(2...5).textFieldStyle(DeskFieldStyle())
                if !change.lines.isEmpty { question(change.lines, t) }
                Text("I carichi della scheda si aggiornano con la progressione.").deskType(.note).foregroundStyle(t.sub)
                if let finishError { Text("La seduta non è stata salvata: \(finishError)").deskType(.body, .medium).foregroundStyle(t.taDanger).fixedSize(horizontal: false, vertical: true) }
                HStack { Spacer()
                    Button("Annulla") { top = nil }.deskCancel()
                    Button("Termina e salva") {
                        // Un numero scritto e non salvato si riprova prima: chiusa la seduta, resterebbe quello vecchio.
                        finishError = storeAll(w) ?? TAFinish.close(core, w, draft, plan: change.plan)
                        // Il riquadro si chiude solo a salvataggio riuscito.
                        if finishError == nil { summary = runtime.finishedExtra; top = nil; focusing = false }
                    }.buttonStyle(.deskPrimary)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).deskDraft(draft)
    }

    private func question(_ lines: [String], _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.s(TAFinish.question)).deskType(.body, .semibold).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in Text(line).deskType(.body).fixedSize(horizontal: false, vertical: true) }
            DeskSegment(selection: $draft.keep, options: [(Bool?.some(false), "No"), (Bool?.some(true), "Sì")]).fixedSize().accessibilityLabel(L10n.s(TAFinish.question))
            Text("Senza una risposta la scheda resta com’è.").deskType(.note).foregroundStyle(t.sub)
        }
    }

    private func header(_ w: J, _ t: CraftTheme, _ paused: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(L10n.s(w["name"].str)).deskType(.big, .semibold)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let el: Int = {
                    if paused { return w["elapsed_s"].int ?? 0 }
                    guard let s = parseISO(w["started_at"].str) else { return w["elapsed_s"].int ?? 0 }
                    return max(0, Int(Date().timeIntervalSince(s)) - (w["paused_s"].int ?? 0))
                }()
                Text(L10n.s(clock(el) + (paused ? L10n.s(" · in pausa") : ""))).deskType(.head, .medium).monospacedDigit()
            }
            Spacer()
            Text("\(w["sets_done"].int ?? 0) / \(w["sets_total"].int ?? 0) serie · \(MacFmt.number(w["volume_kg"].double, 0)) kg").deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                .animation(CraftMotion.animation(.content), value: w["sets_done"].int)
        }.padding(.horizontal, 20).padding(.vertical, 12)
    }

    /// Il tempo e la pausa stanno nella testata; qui a che punto è e come ritoccarlo.
    private func restBanner(_ t: CraftTheme) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let left = runtime.remaining(ctx.date), held = runtime.restPaused != nil
            HStack(spacing: 10) {
                Image(systemName: "timer")
                Text(L10n.s(held ? L10n.s("Recupero in pausa") : left > 0 ? L10n.s("Recupero") : L10n.s("Recupero finito"))).deskType(.head, .semibold)
                TARestLine().frame(maxWidth: 240).frame(height: 5)
                Spacer()
                if left > 0 {
                    Button("−15 s") { runtime.adjustRest(-15) }
                    Button("+15 s") { runtime.adjustRest(15) }
                }
                Button("Salta") { runtime.skipRest() }
            }.padding(.horizontal, 20).padding(.vertical, 10).background(t.accent(.training).opacity(left > 0 ? 0.14 : 0.28))
        }
    }

    // MARK: Serie

    private func shownRir(_ s: TASetRow, _ e: TAExercise?) -> Int? {
        s.rir ?? (s.type == "warmup" || s.done || rirUnknown.contains(s.id) ? nil : s.targetRir ?? e?.goalRir)
    }

    /// Falso se non si è salvata: il motivo resta sotto la testata, con «Riprova».
    @discardableResult private func mark(_ s: TASetRow, _ e: TAExercise?, on: Bool, retry: @escaping () -> Void) -> Bool {
        // Un numero scritto e non salvato si riprova prima: la serie non si segna con quello vecchio.
        if on, unsaved[s.id] != nil, let f = store(s, [:]) { tickError = (f.message, retry); return false }
        var a: [String: Any] = ["id": s.id, "done": on]
        // Si registra la riserva che si vede nel pallino.
        if on, s.rir == nil, s.type != "warmup", let rir = shownRir(s, e) { a["rir"] = rir }
        if case .failure(let f) = core.taTry("training.set.update", a) { tickError = (f.message, retry); return false }
        tickError = nil
        return true
    }

    /// L'esercizio con i numeri scritti e non salvati, gli stessi che la pagina tiene nelle caselle.
    private func pending(_ e: TAExercise?) -> TAExercise? {
        guard var x = e else { return nil }
        for i in x.sets.indices {
            guard let a = unsaved[x.sets[i].id]?.args else { continue }
            if let kg = a["load_kg"] as? Double { x.sets[i].kg = kg }
            if let reps = a["reps"] as? Int { x.sets[i].reps = reps }
        }
        return x
    }

    private func write(_ s: TASetRow, _ a: [String: Any]) { if let f = store(s, a) { core.failure = f } }

    /// Salva ciò che si è scritto, con ciò che prima non si era salvato. Se non riesce il numero resta nella casella.
    private func store(_ s: TASetRow, _ a: [String: Any]) -> CoreFailure? {
        let all = (unsaved[s.id]?.args ?? [:]).merging(a) { $1 }
        if case .failure(let f) = core.taTry("training.set.update", all.merging(["id": s.id]) { $1 }) { unsaved[s.id] = (all, f.message); return f }
        unsaved[s.id] = nil
        adapts.changed(core, s)
        return nil
    }

    /// Riprova tutti i numeri non salvati di questa seduta. `nil` se non ne resta nessuno, altrimenti il motivo.
    private func storeAll(_ w: J) -> String? {
        for s in TASessionData.exercises(w, widen: false).flatMap(\.sets) where unsaved[s.id] != nil { if let f = store(s, [:]) { return L10n.s(f.message) } }
        return nil
    }

    /// Azzerata la seduta, le ripetizioni tornano quelle previste: quelle scritte e non salvate non devono tornare. I carichi restano.
    private func forgetReps() {
        for (id, u) in unsaved {
            var v = u; v.args["reps"] = nil
            unsaved[id] = v.args.keys.allSatisfy { $0 == "propagate" } ? nil : v
        }
    }

    /// Si è riscritto il numero già salvato: non c'è più niente da riprovare.
    private func forget(_ s: TASetRow, _ key: String) {
        guard var u = unsaved[s.id], u.args.removeValue(forKey: key) != nil else { return }
        unsaved[s.id] = u.args.keys.allSatisfy { $0 == "propagate" } ? nil : u
    }

    private func tick(_ s: TASetRow, _ e: TAExercise?, on: Bool) {
        if mark(s, e, on: on, retry: { tick(s, e, on: on) }), on { after(s, e) }
    }

    /// Che cosa viene dopo e quanto recuperare lo decide il nucleo; il recupero è lo stesso del telefono.
    private func after(_ s: TASetRow, _ e: TAExercise?) {
        propose(s)
        guard let r = core.perform("training.workout.after_set", ["set_id": s.id]) else { return }
        let next = r["next"]["exercise_id"].int
        current = next ?? e?.id; watching = nil
        let list = TASessionData.exercises(core.get("training.workout.active"), widen: false)
        runtime.afterSet(rest: r["rest_s"].int ?? e?.rest ?? 0, auto: TASettings.load(core).autoRest,
                         body: TASessionData.bare(TASessionData.nextText(list, current: next, skipping: s.id, named: true)))
    }

    /// Tutte le serie da fare, con un recupero solo; se sono già fatte, tornano da fare.
    private func tickAll(_ e: TAExercise) {
        let open = e.sets.filter { !$0.done }
        markAll(Set((open.isEmpty ? e.sets : open).map(\.id)), e, on: !open.isEmpty)
    }

    /// Ogni volta si rilegge: con «Riprova» quelle già segnate tengono la loro ora.
    private func markAll(_ ids: Set<Int>, _ e: TAExercise, on: Bool) {
        let left = TASessionData.exercises(core.get("training.workout.active"), widen: false).flatMap(\.sets).filter { ids.contains($0.id) && $0.done != on }
        if left.isEmpty { tickError = nil }
        for s in left where !mark(s, e, on: on, retry: { markAll(ids, e, on: on) }) { return }
        if on, let last = left.last { after(last, e) }
    }

    /// «2», oppure «2, 1» quando ogni serie ha il suo RIR.
    private static func rirs(_ e: J) -> String {
        let l = e["list"].array.map { $0["rir"].int ?? 0 }
        return Set(l).count > 1 ? l.map(String.init).joined(separator: ", ") : e["rir"].int.map(String.init) ?? "—"
    }

    private func exerciseCard(_ at: Int, _ ex: J, _ wid: Int, _ t: CraftTheme, _ all: [J], _ e: TAExercise, _ data: [TAExercise]) -> some View {
        let eid = ex["exercise_id"].int ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                // Come sul telefono: la miniatura apre la figura grande, che mostra l'esecuzione.
                Button { panel = panel?.at == at && panel?.kind == .figure ? nil : WorkoutPanel(at: at, kind: .figure) } label: { TAThumb(figure: FigureView(exercise: ex)).contentShape(Rectangle()) }
                    .buttonStyle(CraftPressStyle()).help(L10n.s("Mostra l’esecuzione")).accessibilityLabel("\(L10n.s("Mostra l’esecuzione")), \(L10n.s(ex["name"].str))")
                Text(L10n.s(ex["name"].str)).deskType(.big, .semibold)
                    .draggable(String(eid))
                    .dropDestination(for: String.self) { items, _ in
                        guard let raw = items.first, let from = Int(raw) else { return false }
                        return dropExercise(wid, all, from: from, onto: eid)
                    }
                    .help("Trascina sull'esercizio di destinazione per cambiare l'ordine")
                if !ex["superset"].str.isEmpty { Text("superserie \(ex["superset"].str)").deskType(.note).foregroundStyle(t.sub) }
                Spacer()
                if !ex["goal"].isNull { Text("Obiettivo \(LibSetTarget(ex["goal"]).reps) · RIR \(Self.rirs(ex["goal"]))").deskType(.note).foregroundStyle(t.sub).monospacedDigit() }
                DeskMoreMenu(of: L10n.s(ex["name"].str)) {
                    Group {
                        Button("Info") { panel = WorkoutPanel(at: at, kind: .info) }
                        Button("Obiettivi") { panel = WorkoutPanel(at: at, kind: .goals) }
                        Button("Progressione") { runtime.progressionExercise = eid; panel = WorkoutPanel(at: at, kind: .progression) }
                        if !e.unilateral { Button("Dischi") { panel = WorkoutPanel(at: at, kind: .plates) } }
                        Divider()
                    }
                    Group {
                        Button("Riscaldamento") { warmup(at, wid, eid) }
                        Button("Aggiungi serie") { core.perform("training.set.add", ["workout_id": wid, "exercise_id": eid]) }
                        Button(L10n.s(e.sets.allSatisfy(\.done) ? L10n.s("Segna tutte da fare") : L10n.s("Segna tutte come fatte"))) { tickAll(e) }.disabled(e.sets.isEmpty)
                        Divider()
                    }
                    Group {
                        Button("Sposta prima") { moveExercise(wid, all, eid, by: -1) }
                        Button("Sposta dopo") { moveExercise(wid, all, eid, by: 1) }
                        if all.count > 1 { Button("Superserie con…") { panel = WorkoutPanel(at: at, kind: .superset) } }
                        if !ex["superset"].str.isEmpty { Button("Togli dalla superserie") { core.perform("training.workout.superset", ["workout_id": wid, "exercise_ids": [eid]]) } }
                        Divider()
                    }
                    Button("Nota per l'esercizio…") { noteText = ex["note"].str; panel = WorkoutPanel(at: at, kind: .note) }
                    Button("Sostituisci…") { panel = WorkoutPanel(at: at, kind: .replace) }
                    if all.count > 1 {
                        Button("Togli dalla seduta", role: .destructive) { panel = nil; if all.filter({ $0["exercise_id"].int == eid }).count > 1 { doubled = ex } else { takeOff(wid, ex) } }
                    }
                }
                    .deskOpener(panel?.at == at)
            }
            .deskBelow(item: Binding(get: { panel?.at == at ? panel : nil }, set: { if $0 == nil, panel?.at == at { panel = nil } }), title: panel?.kind.rawValue ?? "") { x in
                exercisePanel(x, ex, wid, eid, e, data)
            }
            if !ex["program_note"].str.isEmpty { Text(L10n.s(ex["program_note"].str)).deskType(.body).foregroundStyle(t.sub) }
            if !ex["note"].str.isEmpty { Label(L10n.s(ex["note"].str), systemImage: "note.text").deskType(.note).foregroundStyle(t.sub) }
            if e.askLoad {
                Text("Scrivi il peso della prima serie: le altre e il riscaldamento si compilano da sole.").deskType(.note).foregroundStyle(t.sub)
            }
            if let guess = e.estimate, let first = e.work.first(where: { !$0.done }) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(guess.text).deskType(.note).fixedSize(horizontal: false, vertical: true)
                    Button("Usa") { write(first, ["load_kg": guess.kg, "propagate": true]) }
                }
            }
            Grid(horizontalSpacing: TAMeasure.gap, verticalSpacing: TAMeasure.pitch - TAMeasure.tap) {
                GridRow {
                    Text("Serie")
                    Text("Obiettivo").frame(maxWidth: .infinity)
                    Text(L10n.s(e.unilateral ? "kg/lato" : "kg"))
                    Text(L10n.s(e.unilateral ? "rip./lato" : L10n.s("Rip.")))
                    Text("Fatta")
                    Text("")
                }.deskType(.note).foregroundStyle(t.sub)
                ForEach(e.sets) { s in
                    let warm = s.type == "warmup"
                    let rir = shownRir(s, e)
                    GridRow {
                        Button { typing = s } label: {
                            Text(L10n.s(s.label)).deskType(.body, .medium).foregroundStyle(warm ? t.accent(.training) : t.ink)
                                .frame(width: TAMeasure.circle, height: TAMeasure.circle).background(Circle().fill(warm ? t.accent(.training).opacity(0.14) : t.background)).contentShape(Circle())
                        }.buttonStyle(CraftPressStyle()).accessibilityLabel(String(localized: "Serie \(s.label)")).help(L10n.s("Tipo di serie")).deskOpener(typing?.id == s.id)
                        goal(s, e, t).frame(maxWidth: .infinity)
                        TextField("", value: Binding<Double?>(get: { unsaved[s.id]?.args["load_kg"] as? Double ?? s.kg }, set: { if let v = $0, positive(v) { if v == s.kg { forget(s, "load_kg") } else { write(s, ["load_kg": v, "propagate": true]) } } }), format: .number).accessibilityLabel(Text(verbatim: "\(String(localized: "Serie \(s.label)")), \(L10n.s("Carico (kg)"))"))
                            .textFieldStyle(DeskFieldStyle()).multilineTextAlignment(.center).frame(width: TAMeasure.field.width).frame(minHeight: TAMeasure.tap)
                        TextField("", value: Binding<Int?>(get: { unsaved[s.id]?.args["reps"] as? Int ?? s.reps }, set: { if let v = $0, positive(Double(v)) { if v == s.reps { forget(s, "reps") } else { write(s, ["reps": v]) } } }), format: .number).accessibilityLabel(Text(verbatim: "\(String(localized: "Serie \(s.label)")), \(L10n.s("Ripetizioni"))"))
                            .textFieldStyle(DeskFieldStyle()).multilineTextAlignment(.center).frame(width: TAMeasure.field.width).frame(minHeight: TAMeasure.tap)
                            .overlay(alignment: .bottomTrailing) { if !warm { rirMenu(s, rir) } }
                        Toggle("", isOn: Binding(get: { s.done }, set: { tick(s, e, on: $0) })).labelsHidden().toggleStyle(DeskCheck()).frame(width: 46)
                        HStack(spacing: 4) {
                            Button { core.perform("training.set.update", ["id": s.id, "set_type": warm ? "work" : "warmup"]) } label: { Image(systemName: "flame") }.help(L10n.s(warm ? L10n.s("Segna come serie di lavoro") : L10n.s("Segna come riscaldamento")))
                            Button(role: .destructive) { UndoCenter.shared.remove(core, "training.set.delete", ["id": s.id], name: String(localized: "una serie di \(L10n.s(e.name))")) } label: { Image(systemName: "minus.circle") }.help("Elimina la serie")
                        }.buttonStyle(.deskIcon)
                    }
                }
            }.animation(CraftMotion.animation(.content), value: e.sets.map(\.id))
                .deskBelow(item: Binding(get: { typing.flatMap { x in e.sets.first { $0.id == x.id } } }, set: { if $0 == nil { typing = nil } }), title: "Tipo di serie") { setType($0, e, t) }
            Button { core.perform("training.set.add", ["workout_id": wid, "exercise_id": eid]) } label: {
                CraftIcon(name: "plus", size: 18).frame(width: TAMeasure.circle, height: TAMeasure.circle).background(Circle().fill(t.background)).contentShape(Circle())
            }.buttonStyle(.plain).foregroundStyle(t.ink).accessibilityLabel("Aggiungi una serie").help("Aggiungi una serie")
        }.padding(16).background(t.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    /// Le schermate del telefono dentro il riquadro dell'esercizio, come «Sostituisci».
    @ViewBuilder private func exercisePanel(_ x: WorkoutPanel, _ ex: J, _ wid: Int, _ eid: Int, _ e: TAExercise, _ data: [TAExercise]) -> some View {
        switch x.kind {
        case .replace: TAReplaceSheet(workoutId: wid, current: e, exclude: Set(data.map(\.id)), cancel: { panel = nil }) { _ in }.frame(height: 600)
        case .note:
            VStack(alignment: .leading, spacing: 8) {
                Text("Nota per «\(L10n.s(ex["name"].str))»").deskType(.body, .semibold)
                TextField("Per esempio: presa più larga", text: $noteText, axis: .vertical).accessibilityLabel("Nota per l'esercizio").lineLimit(2...5).textFieldStyle(DeskFieldStyle())
                HStack { Spacer(); Button("Annulla") { panel = nil }.deskCancel()
                    Button("Salva") { if core.perform("training.exercise.note", ["workout_id": wid, "exercise_id": eid, "note": noteText]) != nil { panel = nil } }.buttonStyle(.deskPrimary) }
            }.deskDraft(noteText)
        case .figure:
            VStack(spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.s(ex["name"].str)).deskType(.head, .semibold)
                        if !ex["muscle"].str.isEmpty { Text(L10n.kind(ex["muscle"].str)).deskType(.note).foregroundStyle(DeskSub()) }
                    }.accessibilityElement(children: .combine)
                    Spacer()
                    Button("Chiudi") { panel = nil }.deskCancel()
                }
                FigureAngles(exercise: ex).frame(maxWidth: 420).frame(maxWidth: .infinity)
            }
        case .info: TAInfoSheet(exerciseId: eid) { panel = nil }.frame(height: 320)
        case .plates: TAPlatesSheet(exercise: e, settings: TASettings.load(core)) { panel = nil }.frame(height: 340)
        case .progression: ProgressionScreen(onClose: { panel = nil }).frame(height: 600)
        case .goals: TAGoalsSheet(exercise: e) { panel = nil }.frame(height: 400)
        case .superset: TASupersetSheet(workoutId: wid, exercise: e, list: data) { panel = nil }.frame(height: 360)
        case .warmup:
            VStack(alignment: .leading, spacing: 8) {
                Text("Serie di riscaldamento").deskType(.body, .semibold)
                Text(x.text).deskType(.body).fixedSize(horizontal: false, vertical: true)
                HStack { Spacer(); Button("Annulla") { panel = nil }.deskCancel()
                    Button("Aggiungi") { if core.perform("training.workout.warmup", ["workout_id": wid, "exercise_id": eid]) != nil { panel = nil } }.buttonStyle(.deskPrimary) }
            }
        }
    }

    private func warmup(_ at: Int, _ wid: Int, _ eid: Int) {
        guard let r = core.taWarmup(wid, eid) else { return }
        panel = WorkoutPanel(at: at, kind: .warmup, text: TASessionData.warmupText(r))
    }

    /// Un numero negativo non si salva: il campo torna a com'era e si dice perché.
    private func positive(_ v: Double) -> Bool {
        if v >= 0 { return true }
        core.failure = CoreFailure(code: "invalid_argument", message: L10n.s("Carico e ripetizioni non possono essere negativi."))
        core.refresh()
        return false
    }

    private func setType(_ s: TASetRow, _ e: TAExercise, _ t: CraftTheme) -> some View {
        let near = TASessionData.neighbours(s, in: e)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Serie \(s.label)").deskType(.head, .semibold)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12, alignment: .top)], alignment: .leading, spacing: 4) {
                ForEach(TASetTypeSheet.options, id: \.0) { o in
                    Button { core.perform("training.set.update", ["id": s.id, "set_type": o.0]); typing = nil } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            // La spunta sta accanto al nome: in fondo alla colonna sembrava della voce vicina.
                            HStack(spacing: 6) {
                                Text(L10n.s(o.1)).deskType(.body, s.type == o.0 ? .semibold : .medium)
                                if s.type == o.0 { CraftIcon(name: "check", size: 18).foregroundStyle(t.accent(.training)) }
                            }
                            Text(L10n.s(o.2)).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8).frame(maxHeight: .infinity, alignment: .top).contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle()).accessibilityAddTraits(s.type == o.0 ? .isSelected : [])
                }
            }
            HStack {
                Button("Elimina la serie", role: .destructive) { typing = nil; UndoCenter.shared.remove(core, "training.set.delete", ["id": s.id], name: String(localized: "Serie \(s.label)")) }
                if let to = near.before { Button("Sposta prima") { move(s, to) } }
                if let to = near.after { Button("Sposta dopo") { move(s, to) } }
                Spacer()
                Button("Annulla") { typing = nil }.deskCancel()
            }
        }
    }

    private func move(_ s: TASetRow, _ onto: Int) { if core.perform("training.set.move", ["id": s.id, "onto": onto]) != nil { typing = nil } }

    /// Due righe al centro: peso e ripetizioni, poi la riserva e l'ultima volta.
    private func goal(_ s: TASetRow, _ e: TAExercise?, _ t: CraftTheme) -> some View {
        let first: String, second: String
        if s.type == "warmup" || e == nil {
            first = (s.kg.map { "\(taNum($0)) kg × " } ?? "") + "\(s.reps ?? 0)" + (s.kg == nil ? L10n.s(" rip.") : ""); second = "riscaldamento"
        } else {
            let o = TASessionData.objective(s, in: e!)
            first = o.line + (o.kg == nil ? L10n.s(" rip.") : ""); second = "RIR \(o.rir)" + (s.prev == "—" ? "" : String(localized: " · prima \(s.prev)"))
        }
        return VStack(spacing: 0) {
            Text(L10n.s(first)).deskType(.body)
            Text(L10n.s(second)).deskType(.note).foregroundStyle(t.sub)
        }.lineLimit(1).fixedSize().monospacedDigit()
    }

    /// Riordino: a blocchi, così una superserie resta intera (TAOrder, lo stesso dell'iPhone).
    private func orderItems(_ all: [J]) -> [TAOrder.Item] {
        all.map { ($0["exercise_id"].int ?? 0, $0["superset"].str.isEmpty ? nil : $0["superset"].str) }
    }

    private func moveExercise(_ wid: Int, _ all: [J], _ eid: Int, by delta: Int) {
        guard let ids = TAOrder.step(orderItems(all), eid, by: delta) else { return }
        core.perform("training.workout.reorder_exercises", ["workout_id": wid, "exercise_ids": ids])
    }

    private func dropExercise(_ wid: Int, _ all: [J], from: Int, onto: Int) -> Bool {
        let list = orderItems(all)
        guard let f = list.firstIndex(where: { $0.id == from }), let to = list.firstIndex(where: { $0.id == onto }),
              let ids = TAOrder.drop(list, from, at: to > f ? to + 1 : to) else { return false }
        return core.perform("training.workout.reorder_exercises", ["workout_id": wid, "exercise_ids": ids]) != nil
    }

    /// Dopo una serie fatta, o appena se ne scrive la riserva: il carico delle prossime, da accettare.
    private func propose(_ s: TASetRow) { adapts.propose(core, s) }

    private func setRir(_ v: Int, _ s: TASetRow) { rirUnknown.remove(s.id); core.perform("training.set.update", ["id": s.id, "rir": v]); propose(s) }

    /// Pallino della riserva sull'angolo del campo delle ripetizioni: si tocca per cambiarlo.
    private func rirMenu(_ s: TASetRow, _ rir: Int?) -> some View {
        Menu {
            ForEach(0...TARir.top, id: \.self) { v in Button("RIR \(TARir.label(v))") { setRir(v, s) } }
            Button("Non indicata") { rirUnknown.insert(s.id); core.perform("training.set.update", ["id": s.id, "rir": NSNull()]) }
        } label: { TARirDot(rir: rir).contentShape(Circle()) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().offset(x: 6, y: 1)
            .help(L10n.s((s.done ? L10n.s("Riserva fatta: ") : L10n.s("Riserva prevista: ")) + TARir.spoken(rir)))
    }
}

struct MacWorkoutSummary: View {
    let w: J
    /// Perché la scheda non è stata aggiornata, se lo si era chiesto.
    var note: String?
    let close: () -> Void
    private var line: String { String(localized: "\(L10n.s(w["name"].str)) · \(Fmt.duration(w["duration_s"].int)) · \(w["sets_done"].int ?? 0) serie · \(taThousands(Int((w["volume_kg"].double ?? 0).rounded()))) kg di volume") }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Seduta salvata").deskType(.big, .semibold)
            Text("\(L10n.s(w["name"].str)) · \(clock(w["duration_s"].int ?? 0)) · \(w["sets_done"].int ?? 0) serie · \(MacFmt.number(w["volume_kg"].double, 0)) kg").deskType(.note).monospacedDigit()
            if !w["records"].array.isEmpty {
                Text("Record").deskType(.note, .semibold)
                ForEach(w["records"].array) { r in Text("\(L10n.s(r["name"].str)): massimale stimato \(MacFmt.number(r["estimated_1rm"].double)) kg").deskType(.note).monospacedDigit() }
            }
            if !w["load_changes"].array.isEmpty {
                Text("Carichi della scheda").deskType(.note, .semibold)
                ForEach(w["load_changes"].array) { c in
                    Text("\(MacFmt.number(c["from_kg"].double)) → \(MacFmt.number(c["to_kg"].double)) kg · \(L10n.reason(c["reason"].str))").deskType(.note).monospacedDigit()
                }
            }
            if let note { Text(note).deskType(.body).fixedSize(horizontal: false, vertical: true) }
            HStack {
                ShareLink(item: line) { Label("Condividi il riepilogo", image: "icon-share") }.buttonStyle(.desk)
                Spacer(); Button("Chiudi") { close() }.buttonStyle(.deskPrimary)
            }
        }.padding(20).frame(maxWidth: 640)
    }
}

// MARK: - Percorso

/// Tratti disegnabili dal percorso JSON (`null` separa i tratti).
func macRunSegments(_ route: [J]) -> [[CLLocationCoordinate2D]] {
    route.split(whereSeparator: \.isNull).map { part in
        part.compactMap { p in
            let v = p.array.compactMap(\.double)
            return v.count == 2 ? CLLocationCoordinate2D(latitude: v[0], longitude: v[1]) : nil
        }
    }.filter { !$0.isEmpty }
}

/// Percorso: la sola forma finché la mappa è spenta; con il consenso, la mappa Apple.
struct MacRunRoute: View {
    @Environment(\.colorScheme) private var scheme
    let segments: [[CLLocationCoordinate2D]]
    let mapOn: Bool
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        if mapOn {
            Map { ForEach(Array(segments.enumerated()), id: \.offset) { _, s in MapPolyline(coordinates: s).stroke(t.accent(.training), lineWidth: 4) } }
                .accessibilityLabel("Percorso sulla mappa")
        } else {
            Canvas { ctx, size in
                let all = segments.flatMap { $0 }
                guard let first = all.first else { return }
                let k = cos(first.latitude * .pi / 180)
                let xs = all.map { $0.longitude * k }, ys = all.map(\.latitude)
                let (minX, maxX, minY, maxY) = (xs.min()!, xs.max()!, ys.min()!, ys.max()!)
                let scale = min((size.width - 24) / max(maxX - minX, 0.0005), (size.height - 24) / max(maxY - minY, 0.0005))
                for s in segments {
                    var path = Path()
                    path.addLines(s.map { CGPoint(x: size.width / 2 + ($0.longitude * k - (minX + maxX) / 2) * scale, y: size.height / 2 - ($0.latitude - (minY + maxY) / 2) * scale) })
                    ctx.stroke(path, with: .color(t.accent(.training)), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                }
            }.background(t.surface).accessibilityLabel("Forma del percorso")
        }
    }
}
