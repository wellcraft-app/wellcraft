import SwiftUI

// Menu della seduta (4), chiusura, progressione del carico (5), fine seduta (6). Fonte: schermate/allenamento.html (design v6).

// MARK: - 4 Menu della seduta

struct SessionMenuScreen: View {
    @EnvironmentObject private var router: CraftRouter
    var body: some View {
        if router.sheet != nil {
            TAMenuSheet().presentationDetents([.height(560), .large]).presentationDragIndicator(.hidden)
        } else {
            // Anteprima come pagina: seduta sullo sfondo, velo e foglio.
            ZStack(alignment: .bottom) {
                TASessionScreen(id: "seduta", backdrop: true).allowsHitTesting(false).accessibilityHidden(true)
                Color.black.opacity(0.48).ignoresSafeArea().onTapGesture { router.back() }.accessibilityHidden(true)
                TAMenuSheet().clipShape(UnevenRoundedRectangle(topLeadingRadius: 28, bottomLeadingRadius: 34, bottomTrailingRadius: 34, topTrailingRadius: 28))
            }
        }
    }
}

struct TAMenuSheet: View {
    /// Aperto dalla seduta è un foglio suo: lo chiude lei.
    var onClose: (() -> Void)?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    /// Larghezza della finestra: dove la barra non ha posto per «Timer», il comando sta qui.
    @State private var width: CGFloat = 0
    @State private var showSettings = false
    @State private var showGym = false
    @State private var showLegend = false
    @State private var confirmReset = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var exporting = false
    @State private var exportDoc = LibTextDocument(text: "")
    @State private var exportFile = "seduta.csv"
    @State private var showExport = false
    @State private var opened = Date()
    private func close() { if let onClose { onClose() } else if router.sheet != nil { router.sheet = nil } else { router.back() } }
    /// Si cambia schermata quando il foglio è sparito, altrimenti iOS ignora il passaggio.
    private func leave(_ go: @escaping () -> Void) { close(); if onClose == nil { go() } else { afterDialog(go) } }
    /// Chiude il foglio dopo che la conferma è sparita: chiuderlo mentre la conferma si ritira veniva ignorato da iOS.
    private func afterDialog(_ go: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { go() } }

    /// Un gruppo di voci: il suo titolo e, sopra, una linea che lo separa dal precedente.
    @ViewBuilder private func group(_ title: String, first: Bool, _ rows: [TARow], _ t: CraftTheme) -> some View {
        if !first { Rectangle().fill(t.edge).frame(height: 1).padding(.top, 6).accessibilityHidden(true) }
        Text(L10n.s(title)).taFont(13, .medium).foregroundStyle(t.sub).padding(.top, first ? 4 : 14).fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
        TARowList(rows: rows)
    }
    private func sessionRows(_ w: J) -> [TARow] {
        var rows = [
            TARow(lead: .glyph("pencil"), title: "Rinomina la seduta") { newName = w["name"].str; renaming = true },
            TARow(lead: .glyph("upload"), title: "Esporta la seduta") { exporting = true },
            TARow(lead: .glyph("sync"), title: "Azzera la seduta", small: "Serie da rifare e tempo da zero") { confirmReset = true },
            TARow(lead: .glyph("shrink"), title: "Riduci", small: "Torni all’app, la seduta resta aperta") { leave { router.root() } },
        ]
        if width < TASessionScreen.timerWidth {
            rows.insert(TARow(lead: .glyph("timer"), title: "Timer", small: "La seduta resta aperta", chev: true) { leave { router.open("timer") } }, at: 0)
        }
        return rows
    }
    private var helpRows: [TARow] {
        [
            TARow(lead: .glyph("gear"), title: "Impostazioni allenamento", small: "Recupero, RIR, suoni", chev: true) { showSettings = true },
            TARow(lead: .glyph("train"), title: "Palestra", small: "Cambia palestra o attrezzi", chev: true) { showGym = true },
            TARow(lead: .glyph("info"), title: "Come si legge la tabella", small: "Numeri colorati e serie «R»", chev: true) { showLegend = true },
        ]
    }
    private func export(_ id: Int?, _ format: String) {
        guard let id, let r = core.perform("training.export.history", ["id": id, "format": format]) else { return }
        exportDoc = LibTextDocument(text: r["text"].str, type: format == "json" ? .json : .commaSeparatedText)
        exportFile = r["filename"].str
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showExport = true }
    }

    var body: some View {
        let w = core.get("training.workout.active")
        let paused = w["paused"].bool
        TAThemed { t in
            VStack(spacing: 0) {
                Capsule().fill(t.edge).frame(width: 40, height: 5).padding(.bottom, 10)
                HStack {
                    Text(L10n.s(w["name"].str.isEmpty ? L10n.s("Seduta") : w["name"].str)).taFont(20, .semibold).tracking(taTr(20, -0.032))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let secs = (w["elapsed_s"].int ?? 0) + (paused ? 0 : Int(max(0, ctx.date.timeIntervalSince(opened))))
                        Text("\(taClock(secs)) min").taFont(13).foregroundStyle(t.sub).contentTransition(.numericText())
                    }
                    TASecondary(title: "Chiudi", top: 0, minHeight: 44, size: 15) { close() }.fixedSize().padding(.leading, 10)
                }.padding(.horizontal, 3).frame(minHeight: 44)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        group("Seduta", first: true, sessionRows(w), t)
                        group("Impostazioni e aiuto", first: false, helpRows, t)
                    }.padding(.bottom, 26)
                }.scrollBounceBehavior(.basedOnSize)
            }
            .padding(.horizontal, 18).padding(.top, 8)
            .frame(maxWidth: .infinity, maxHeight: onClose != nil || router.sheet != nil ? .infinity : 620, alignment: .top).background(t.surface.ignoresSafeArea())
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .foregroundStyle(t.ink).monospacedDigit()
            .confirmationDialog("Azzerare la seduta?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Azzera", role: .destructive) {
                    if let id = w["id"].int, core.perform("training.workout.reset", ["id": id]) != nil { TrainingRuntime.shared.skipRest(); TrainingLiveActivity.refresh(core); afterDialog { close() } }
                }
                Button("Annulla", role: .cancel) {}
            } message: { Text("Le serie spuntate tornano da fare e il tempo riparte da zero. Esercizi e carichi restano.") }
            .confirmationDialog("Esporta la seduta", isPresented: $exporting, titleVisibility: .visible) {
                Button("CSV (Excel)") { export(w["id"].int, "csv") }
                Button("JSON") { export(w["id"].int, "json") }
                Button("Annulla", role: .cancel) {}
            }
            .alert("Nome della seduta", isPresented: $renaming) {
                TextField("Nome", text: $newName)
                Button("Salva") { if let id = w["id"].int { core.perform("training.workout.rename", ["id": id, "name": newName]) } }
                Button("Annulla", role: .cancel) {}
            }
            .fileExporter(isPresented: $showExport, document: exportDoc, contentType: exportDoc.type, defaultFilename: exportFile) { _ in }
            .sheet(isPresented: $showSettings) { TASettingsSheet { showSettings = false } }
            .sheet(isPresented: $showGym) { TAGymSheet { showGym = false } }
            .sheet(isPresented: $showLegend) {
                LibSheet(title: "Come si legge", confirm: nil, onCancel: { showLegend = false }, cancel: "Chiudi") { SessionLegend().taFont(15).padding(.horizontal, 5) }.presentationDetents([.medium, .large])
            }
        }
    }
}

// MARK: - Chiusura della seduta, uguale su Mac e telefono

/// Ciò che si scrive chiudendo la seduta. Ciò che non si tocca non si salva.
struct TAFinishDraft: Equatable {
    var feel = "", note = ""
    /// Risposta alla domanda sulla scheda. Senza risposta la scheda non cambia.
    var keep: Bool?
    /// Com'erano all'apertura. Si salva solo ciò che si è cambiato qui: una nota scritta intanto altrove non si copre.
    let firstFeel: String, firstNote: String
    init(_ w: J) { firstFeel = w["feel"].str; firstNote = w["note"].str; feel = firstFeel; note = firstNote }
}

@MainActor enum TAFinish {
    static let feels = [("facile", "Facile"), ("giusta", "Giusta"), ("dura", "Dura")]
    static let question = "Vuoi salvare le modifiche anche per i prossimi allenamenti?"

    static func counts(_ w: J) -> String {
        let done = w["sets_done"].int ?? 0, open = max(0, (w["sets_total"].int ?? 0) - done)
        if done == 0 { return L10n.s("Nessuna serie fatta: non c’è niente da salvare.") }
        return open == 0 ? String(localized: "Serie salvate: \(done), tutte.") : String(localized: "Serie salvate: \(done). Non fatte, che restano fuori: \(open).")
    }

    /// In che cosa la seduta è diversa dalla scheda, una riga per voce, e il testo da ridare al nucleo. Vuoto: non c'è niente da chiedere.
    static func changes(_ core: CoreStore, _ w: J) -> (lines: [String], plan: String?) {
        guard let id = w["id"].int, let r = try? core.read("training.workout.plan_changes", ["workout_id": id]), let plan = r["plan"].string else { return ([], nil) }
        return (r["changes"].array.map(line), plan)
    }

    private static func line(_ c: J) -> String {
        let name = L10n.s(c["name"].str)
        switch c["kind"].str {
        case "added": return String(localized: "Aggiunto: \(name), \(c["sets"].int ?? 0) serie")
        case "removed": return String(localized: "Tolto: \(name)")
        case "replaced": return String(localized: "\(L10n.s(c["to"].str)) al posto di \(L10n.s(c["from"].str))")
        case "sets": return String(localized: "\(name): da \(c["from"].int ?? 0) a \(c["to"].int ?? 0) serie")
        case "order": return String(localized: "Ordine: \(c["names"].array.map { L10n.s($0.str) }.joined(separator: ", "))")
        default:
            let groups = c["groups"].array.map { g in g.array.map { L10n.s($0.str) }.joined(separator: " + ") }
            return groups.isEmpty ? L10n.s("Nessuna superserie") : String(localized: "Superserie: \(groups.joined(separator: "; "))")
        }
    }

    #if DEBUG
    /// Solo nelle prove: il salvataggio che non riesce.
    static var broken: String?
    #endif
    /// Salva e chiude. `nil` se è riuscito; altrimenti il motivo, e la seduta resta aperta.
    static func close(_ core: CoreStore, _ w: J, _ draft: TAFinishDraft, plan: String?) -> String? {
        guard let id = w["id"].int else { return L10n.s("Nessuna seduta in corso") }
        let runtime = TrainingRuntime.shared
        #if DEBUG
        if let broken { return broken }
        #endif
        do {
            if draft.feel != draft.firstFeel {
                let feel: Any = draft.feel.isEmpty ? NSNull() as Any : draft.feel
                try core.run("training.workout.feel", ["id": id, "feel": feel])
            }
            if draft.note != draft.firstNote { try core.run("training.workout.note", ["id": id, "note": draft.note]) }
            runtime.finishedExtra = try core.run("training.workout.finish", ["id": id])
        } catch let e as CoreFailure { return L10n.s(e.message) } catch { return error.localizedDescription }
        runtime.finishedWorkoutId = id
        runtime.finishedNote = nil
        runtime.skipRest(); TrainingLiveActivity.end()
        guard draft.keep == true, let plan else { return nil }
        // Dopo la chiusura: se la scheda intanto è cambiata, la seduta è salva lo stesso e si dice che cosa non è riuscito.
        switch core.taTry("training.workout.plan_apply", ["workout_id": id, "plan": plan]) {
        case .success(let r):
            let items = r["items"].str
            UndoCenter.shared.offer(core, name: L10n.s("Scheda"), said: L10n.s("Scheda aggiornata")) { core.perform("trash.flip", ["items": items, "to": "before"]) }
        case .failure(let e): runtime.finishedNote = String(localized: "La seduta è salvata, la scheda no: \(L10n.s(e.message))")
        }
        return nil
    }
}

/// «Scarta» chiede sempre conferma, con le stesse parole ovunque.
struct TADiscard: ViewModifier {
    @Binding var asking: Bool
    let workoutId: Int
    let then: () -> Void
    @EnvironmentObject private var core: CoreStore
    func body(content: Content) -> some View {
        #if os(iOS)
        // Sul telefono compare e sparisce in dissolvenza.
        content.accessibilityHidden(asking).overlay {
            ZStack {
                if asking { TADiscardCard(cancel: { asking = false }, discard: { asking = false; DispatchQueue.main.asyncAfter(deadline: .now() + Self.fade) { discard() } }).transition(.opacity) }
            }.animation(DeskMotion.swap, value: asking)
        }
        #else
        content.confirmationDialog("Scartare la seduta?", isPresented: $asking, titleVisibility: .visible) {
            Button("Scarta la seduta", role: .destructive) { discard() }
            Button("Annulla", role: .cancel) {}
        } message: { Text("La seduta e le serie scritte finora si cancellano e non si possono recuperare.") }
        #endif
    }
    /// Quanto dura la dissolvenza: si scarta quando la domanda è sparita, così sotto non si vede la seduta vuota.
    private static var fade: Double { DeskMotion.off ? 0 : (DeskMotion.calm ? 0.15 : 0.28) * DeskMotion.slow }
    private func discard() {
        guard core.perform("training.workout.discard", ["id": workoutId]) != nil else { return }
        TrainingRuntime.shared.skipRest(); TrainingLiveActivity.end(); then()
    }
}

#if os(iOS)
/// La domanda di «Scarta». Toccando fuori, o con il gesto di uscita di VoiceOver, si annulla.
private struct TADiscardCard: View {
    let cancel: () -> Void
    let discard: () -> Void
    @AccessibilityFocusState private var spoken: Bool
    var body: some View {
        TAThemed { t in
            ZStack {
                Color.black.opacity(0.45).ignoresSafeArea().contentShape(Rectangle()).onTapGesture(perform: cancel).accessibilityHidden(true)
                ViewThatFits(in: .vertical) { card(t); ScrollView { card(t) } }.padding(24)
            }.foregroundStyle(t.ink)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal).accessibilityAction(.escape, cancel)
        .task { try? await Task.sleep(nanoseconds: 350_000_000); spoken = true }
    }
    private func card(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Scartare la seduta?").taFont(20, .semibold).tracking(taTr(20, -0.032)).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader).accessibilityFocused($spoken)
            Text("La seduta e le serie scritte finora si cancellano e non si possono recuperare.").taFont(15).foregroundStyle(t.sub)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            Button(action: discard) {
                Text("Scarta la seduta").taFont(17, .semibold).foregroundStyle(.white).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 52).padding(.horizontal, 12).background(RoundedRectangle(cornerRadius: 17).fill(Color(hex: 0xB3261E)))
            }.buttonStyle(CraftPressStyle()).padding(.top, 18)
            TASecondary(title: "Annulla", action: cancel)
        }.padding(20).frame(maxWidth: 420).background(RoundedRectangle(cornerRadius: 22).fill(t.surface))
    }
}
#endif

/// «Termina» sul telefono: che cosa si salva, com'è andata, la nota e la domanda sulla scheda.
struct TAFinishSheet: View {
    let workout: J
    let close: () -> Void
    let discarded: () -> Void
    let finished: () -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var draft: TAFinishDraft
    @State private var error: String?
    @State private var discarding = false

    init(workout: J, close: @escaping () -> Void, discarded: @escaping () -> Void, finished: @escaping () -> Void) {
        self.workout = workout; self.close = close; self.discarded = discarded; self.finished = finished
        _draft = State(initialValue: TAFinishDraft(workout))
    }

    var body: some View {
        let change = TAFinish.changes(core, workout)
        TASheetPage(title: "Termina la seduta", doneTitle: "Annulla", onDone: close) {
            TAThemed { t in Text(TAFinish.counts(workout)).taFont(15).foregroundStyle(t.ink).fixedSize(horizontal: false, vertical: true) }.padding(.top, 12)
            if (workout["sets_done"].int ?? 0) == 0 {
                TASecondary(title: "Scarta la seduta", top: 14) { discarding = true }
            } else {
                FeelCard(current: draft.feel) { draft.feel = $0 }
                note
                if !change.lines.isEmpty { question(change.lines) }
                TANote(text: "I carichi della scheda si aggiornano con la progressione.").padding(.top, 12)
                if let error { TAInlineError(title: "La seduta non è stata salvata", message: error, retry: { save(change.plan) }).padding(.top, 12) }
                TAPrimary(title: "Termina e salva", top: 16) { save(change.plan) }
            }
        }
        .modifier(TADiscard(asking: $discarding, workoutId: workout["id"].int ?? 0, then: discarded))
        .interactiveDismissDisabled(discarding)
        .presentationDetents([.large])
    }

    private var note: some View {
        TAThemed { t in
            TextField("Nota sulla seduta", text: $draft.note, axis: .vertical).lineLimit(2...5).taFont(17).padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(t.surface))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(t.edge, lineWidth: 1))
                .padding(.top, 12).accessibilityLabel("Nota sulla seduta")
        }
    }

    private func question(_ lines: [String]) -> some View {
        TAThemed { t in
            TACard(padding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.s(TAFinish.question)).taFont(16, .semibold).fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in Text(line).taFont(15).fixedSize(horizontal: false, vertical: true) }
                    TAChoice(options: [("no", "No"), ("yes", "Sì")], current: draft.keep.map { $0 ? "yes" : "no" } ?? "") { draft.keep = $0.isEmpty ? nil : $0 == "yes" }
                    Text("Senza una risposta la scheda resta com’è.").taFont(13).foregroundStyle(t.sub)
                }
            }
        }
    }

    private func save(_ plan: String?) {
        error = TAFinish.close(core, workout, draft, plan: plan)
        if error == nil { finished() }
    }
}

/// Recupero predefinito, avvio automatico, RIR e suoni.
struct TASettingsSheet: View {
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var s = TASettings()
    @State private var loaded = false
    var body: some View {
        TASheetPage(title: "Impostazioni allenamento", onDone: close) {
            TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16), top: 12) {
                TARowList(rows: [
                    TARow(title: "Recupero automatico", small: "Parte quando spunti una serie. Spento, lo avvii tu", toggle: bind(\.autoRest)),
                    TARow(title: "Suono e vibrazione", small: "A fine recupero e a ogni fase del timer", toggle: bind(\.sound)),
                    TARow(title: "Nascondi il riscaldamento fatto", small: "Le serie di riscaldamento spuntate escono dalla tabella", toggle: bind(\.hideWarmDone)),
                ])
            }
            TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16), top: 12) {
                VStack(spacing: 0) {
                    stepper("Recupero predefinito", "\(s.restDefault) s", "Per gli esercizi senza recupero nella scheda",
                            dec: { s.restDefault = max(15, s.restDefault - 15); save() }, inc: { s.restDefault = min(600, s.restDefault + 15); save() })
                    stepper("RIR predefinito", "\(s.rirDefault)", "Scritto se spunti una serie senza RIR",
                            dec: { s.rirDefault = max(0, s.rirDefault - 1); save() }, inc: { s.rirDefault = min(5, s.rirDefault + 1); save() })
                    stepper("Bilanciere", "\(taNum(s.barKg)) kg", "Per il calcolo dei dischi",
                            dec: { s.barKg = max(5, s.barKg - 2.5); save() }, inc: { s.barKg = min(30, s.barKg + 2.5); save() })
                }
            }
        }
        .onAppear { if !loaded { s = TASettings.load(core); loaded = true } }
        .presentationDetents([.large])
    }
    private func save() { s.save(core) }
    private func bind(_ kp: WritableKeyPath<TASettings, Bool>) -> Binding<Bool> {
        Binding(get: { s[keyPath: kp] }, set: { s[keyPath: kp] = $0; save() })
    }
    private func stepper(_ title: String, _ value: String, _ small: String, dec: @escaping () -> Void, inc: @escaping () -> Void) -> some View {
        TAThemed { t in
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(L10n.s(title)).taFont(15, .medium)
                    Text(L10n.s(small)).taFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button(action: dec) { Text("−").taFont(22, .medium).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(TAPressStyle()).accessibilityLabel("Meno, \(L10n.s(title))")
                Text(L10n.s(value)).taFont(15, .semibold).frame(minWidth: 52)
                Button(action: inc) { Text("+").taFont(22, .medium).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(TAPressStyle()).accessibilityLabel("Più, \(L10n.s(title))")
            }.padding(.vertical, 6).frame(minHeight: 56)
        }
    }
}

// MARK: - 5 Progressione del carico

struct ProgressionScreen: View {
    /// Sul Mac sta in un riquadro della seduta: «Indietro» chiude quello.
    var onClose: (() -> Void)?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var edit = false

    private var exerciseId: Int {
        if let e = TrainingRuntime.shared.progressionExercise { return e }
        let next = core.get("training.next")
        return next["day"]["exercises"][0]["exercise_id"].int ?? 1
    }

    var body: some View {
        let p = core.get("training.progression.get", ["exercise_id": exerciseId])
        let fill = Binding(get: { core.taGet("progression.fill").isNull ? true : core.taGet("progression.fill").bool },
                           set: { core.taSave("progression.fill", $0); core.refresh() })
        let widen = Binding(get: { core.taGet("progression.widen").bool }, set: { core.taSave("progression.widen", $0); core.refresh() })
        let last = p["last_change"]
        let lo = p["reps_min"].int, hi = p["reps_max"].int
        let reps = (lo == nil || hi == nil) ? "" : (lo == hi ? "\(hi!)" : "\(lo!)–\(hi!)")
        let trend: String = {
            guard let to = last["to_kg"].double else { return L10n.s("invariato") }
            guard let from = last["from_kg"].double else { return L10n.s("valore iniziale") }
            return to > from ? L10n.s("in aumento") : to < from ? L10n.s("in calo") : L10n.s("invariato")
        }()
        return TAPage(nav: TANav(title: "Progressione", leading: TANavButton(icon: "left", label: "Indietro") { if let onClose { onClose() } else { router.back() } })) {
            TAThemed { t in
                TACard(current: true, top: 4) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(L10n.s(p["name"].str)) · prossima seduta").taFont(13, .medium).foregroundStyle(t.taTrain)
                        Text(L10n.s(p["in_program"].bool ? (lo == hi ? hi : nil).map { String(localized: "\(taNum(p["load_kg"].double)) kg × \($0) rip.") } ?? String(localized: "\(taNum(p["load_kg"].double)) kg × \(reps) rip.") : L10n.s("Non è nella scheda")))
                            .taFont(32, .semibold).tracking(taTr(32, -0.04)).padding(.top, 4).padding(.bottom, 2)
                        if p["in_program"].bool {
                            Text("RIR \(p["rir"].int ?? 2) · \(trend)").taFont(15).foregroundStyle(t.sub)
                        }
                        if let c = p["calibrated_at"].string {
                            Text("Calibrazione conclusa il \(Fmt.date(c, .medium))").taFont(13).foregroundStyle(t.sub).padding(.top, 8)
                        }
                        if p["in_program"].bool { TASecondary(title: "Modifica i valori iniziali") { edit = true } }
                    }
                }
            }
            TASection(text: "Registro dei cambi")
            if p["changes"].array.isEmpty {
                TACard(top: 8) { TANote(text: "Nessun cambio ancora: il registro si riempie a ogni seduta terminata.") }
            } else {
                TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16), top: 8) {
                    TARowList(rows: p["changes"].array.prefix(12).map { c in
                        let to = c["to_kg"].double ?? 0, from = c["from_kg"].double
                        let sig = from == nil ? "•" : to > from! ? "↑" : to < from! ? "↓" : "="
                        let title = from == nil ? String(localized: "\(taNum(to)) kg, valore iniziale") : to == from! ? String(localized: "\(taNum(to)) kg, invariato") : "\(taNum(from)) → \(taNum(to)) kg"
                        return TARow(lead: .sig(sig), title: title, small: L10n.reason(c["reason"].str), value: Fmt.date(c["at"].str, .short))
                    })
                }
            }
            TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16)) {
                TARowList(rows: [
                    TARow(title: "Compila durante la seduta", small: "Propone i valori nelle serie da fare", toggle: fill),
                    TARow(title: "Allarga l’intervallo di rip.", small: "Per esempio da 8–10 a 6–12", toggle: widen),
                ])
            }
        } bottom: { EmptyView() }
        .sheet(isPresented: $edit) { InitialLoadSheet(exerciseId: exerciseId, name: p["name"].str, current: p["load_kg"].double) { edit = false } }
    }
}

struct InitialLoadSheet: View {
    let exerciseId: Int
    let name: String
    let current: Double?
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var text = ""
    var body: some View {
        let v = Fmt.read(text, was: current)
        TASheetPage(title: "Valore iniziale", doneTitle: "Salva", onDone: {
            guard let v, v > 0 else { return }
            if core.perform("training.load_changes.set", ["exercise_id": exerciseId, "to_kg": v, "reason": L10n.s("Valore iniziale modificato a mano")]) != nil { close() }
        }) {
            TAInput(title: String(localized: "\(L10n.s(name)): carico di partenza (kg)"), text: $text, prompt: "62,5", numeric: true).padding(.top, 12)
            TANote(text: "Il nuovo carico vale dalla prossima seduta e resta nel registro dei cambi.").padding(.top, 8)
        }
        .onAppear { text = current.map { Fmt.typed($0, digits: 2) } ?? "" }
        .presentationDetents([.medium])
    }
}

// MARK: - 6 Fine seduta

struct SessionDoneScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter

    private var workoutId: Int? {
        TrainingRuntime.shared.finishedWorkoutId
            ?? core.get("training.history.list", ["kind": "strength"]).array.first?["id"].int
    }

    var body: some View {
        let w = workoutId.map { core.get("training.workout.get", ["id": $0]) } ?? J(nil)
        let week = core.get("training.history.week", ["date": String(w["started_at"].str.prefix(10).isEmpty ? core.today : String(w["started_at"].str.prefix(10)))])
        let planned = week["planned"].int ?? 4, done = week["strength_sessions"].int ?? 0
        let exercises = w["exercises"].array
        let volume = Int((w["volume_kg"].double ?? 0).rounded())
        let sets = w["sets_done"].int ?? 0
        let summary = String(localized: "\(L10n.s(w["name"].str)) · \(Fmt.duration(w["duration_s"].int)) · \(sets) serie · \(taThousands(volume)) kg di volume")
        let extra = TrainingRuntime.shared.finishedExtra
        let changes = extra["id"].int == w["id"].int ? extra["load_changes"].array : []
        return TAPage(nav: TANav(title: "Seduta salvata", trailing: TANavButton(icon: "x", label: "Chiudi") { router.root() })) {
            if w.isNull {
                TACard(top: 4) { TANote(text: "Nessuna seduta da mostrare.") }
            } else {
                TAThemed { t in
                    TACard(current: true, top: 4) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(L10n.s(w["name"].str)).taFont(13, .medium).foregroundStyle(t.taTrain)
                            Text(L10n.s(Fmt.duration(w["duration_s"].int))).taFont(32, .semibold).tracking(taTr(32, -0.04)).padding(.top, 4).padding(.bottom, 2)
                            Text("\(sets) serie · \(taThousands(volume)) kg di volume").taFont(15).foregroundStyle(t.sub)
                            TAPips(on: done, total: max(planned, 1))
                            Text("\(done) di \(planned) sedute questa settimana").taFont(13).foregroundStyle(t.sub)
                        }
                    }
                }
                TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16)) {
                    TARowList(rows: exercises.map { e in
                        let ws = e["sets"].array.filter { $0["done"].bool && $0["set_type"].str != "warmup" }
                        let vol = ws.reduce(0.0) { $0 + ($1["load_kg"].double ?? 0) * Double($1["reps"].int ?? 0) * ($1["per_side"].bool ? 2 : 1) }
                        let reps = ws.compactMap { $0["reps"].int }
                        let kg = ws.first?["load_kg"].double
                        let repsText = Set(reps).count <= 1 ? String(localized: "\(reps.first ?? 0) rip.") : reps.map(String.init).joined(separator: ", ") + L10n.s(" rip.")
                        return TARow(lead: .figure(FigureView(exercise: e)), title: e["name"].str,
                                     small: String(localized: "\(ws.count) serie · \(kg.map { "\(taNum($0)) kg × " } ?? "")\(repsText)"), value: "\(taThousands(Int(vol.rounded()))) kg")
                    })
                }
                let records = extra["id"].int == w["id"].int ? extra["records"].array : []
                if !records.isEmpty {
                    TASection(text: "Record personali")
                    TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16), top: 8) {
                        TARowList(rows: records.map { TARow(lead: .glyph("target"), title: $0["name"].str, small: "Massimale stimato", value: "\(taNum($0["estimated_1rm"].double, digits: 1)) kg") })
                    }
                }
                let moved = changes.filter { ($0["to_kg"].double ?? 0) != ($0["from_kg"].double ?? 0) }
                if !moved.isEmpty {
                    TASection(text: "Prossima seduta")
                    TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16), top: 8) {
                        TARowList(rows: moved.map { c in
                            let name = exercises.first { $0["exercise_id"].int == c["exercise_id"].int }?["name"].str ?? ""
                            let up = (c["to_kg"].double ?? 0) > (c["from_kg"].double ?? 0)
                            return TARow(lead: .sig(up ? "↑" : "↓"), title: name, small: L10n.reason(c["reason"].str),
                                         value: "\(taNum(c["from_kg"].double)) → \(taNum(c["to_kg"].double)) kg")
                        })
                    }
                }
                if let note = TrainingRuntime.shared.finishedNote, extra["id"].int == w["id"].int { TACard { TANote(text: note) } }
                FeelCard(current: w["feel"].str) { key in
                    let feel: Any = key.isEmpty ? NSNull() as Any : key
                    core.perform("training.workout.feel", ["id": w["id"].int ?? 0, "feel": feel])
                }
                ShareLink(item: summary) {
                    HStack(spacing: 8) {
                        CraftIcon(name: "share", size: 21)
                        Text("Condividi il riepilogo").taFont(15, .medium)
                    }.frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(TAPressStyle()).padding(.top, 4)
            }
        } bottom: {
            TAPrimary(title: "Fatto", top: 0, shadow: true) { TrainingRuntime.shared.finishedWorkoutId = nil; router.root() }
                .padding(.horizontal, TAMeasure.margin).padding(.bottom, 24).frame(maxWidth: 620)
        }
    }
}

private struct FeelCard: View {
    let current: String
    let pick: (String) -> Void
    var body: some View {
        TAThemed { t in
            TACard(padding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)) {
                VStack(alignment: .leading, spacing: 0) {
                    (Text("Com’è andata? ").font(libF(16, .semibold)).tracking(taTr(16, -0.032))
                     + Text("Facoltativo").font(libF(13)).foregroundColor(t.sub))
                    TAChoice(options: TAFinish.feels, current: current, pick: pick)
                }
            }
        }
    }
}

/// Una scelta fra poche voci. Toccare quella scelta la toglie (`""`).
struct TAChoice: View {
    let options: [(String, String)]
    let current: String
    let pick: (String) -> Void
    var body: some View {
        TAThemed { t in
            HStack(spacing: 3) {
                ForEach(options, id: \.0) { key, title in
                    let on = current == key
                    Button { pick(on ? "" : key) } label: {
                        Text(L10n.s(title)).taFont(14, on ? .semibold : .regular)
                            .frame(maxWidth: .infinity, minHeight: 44).padding(.horizontal, 4)
                            .background { if on { RoundedRectangle(cornerRadius: 14).fill(t.surface) } }
                            .overlay { if on { RoundedRectangle(cornerRadius: 14).strokeBorder(t.taTrain, lineWidth: 1.5) } }
                            .contentShape(Rectangle())
                    }.buttonStyle(TAPressStyle()).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(3).taMixed(RoundedRectangle(cornerRadius: 17), base: t.surface, tint: t.ink, 0.07).padding(.top, 10)
        }
    }
}
