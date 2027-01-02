import SwiftUI

// Seduta in corso (3) ed esercizio a un lato (9). Fonte: schermate/allenamento.html (design v6).
// Dati da training.workout.active; ogni modifica passa dal nucleo (training.set.*, training.workout.*).

// MARK: - Modelli di lettura (dal JSON del nucleo)

struct TASetRow: Identifiable, Equatable {
    let id: Int
    let type: String          // warmup | working | backoff | myo_reps | drop_set | rest_pause | failure | partials
    let label: String
    let prev: String
    var kg: Double?
    var reps: Int?
    let rir: Int?
    let done: Bool
    let perSide: Bool
    var targetReps: Int? = nil
    var targetRir: Int? = nil
    /// Ripetizioni di questa serie, quando il programma le dà una per una.
    var targetRange: String? = nil
    /// La stessa serie della volta scorsa, numero per numero (`prev` è già scritta per la tabella).
    var prevKg: Double? = nil
    var prevReps: Int? = nil
    var prevRir: Int? = nil
}

/// Togliere o sostituire un esercizio che nella seduta compare più volte: il nucleo agisce su tutte le copie, quindi prima si dice. Testi uguali su Windows e Android.
struct TADoubled: ViewModifier {
    enum Act { case remove, replace }
    var act = Act.remove
    let name: String?
    @Binding var asking: Bool
    let go: () -> Void
    static func twice(_ core: CoreStore, _ id: Int) -> Bool { core.get("training.workout.active")["exercises"].array.filter { $0["exercise_id"].int == id }.count > 1 }
    static func title(_ act: Act, _ name: String) -> String { act == .remove ? String(localized: "Togliere tutte le copie di «\(L10n.s(name))»?") : String(localized: "Sostituire tutte le copie di «\(L10n.s(name))»?") }
    static func text(_ act: Act) -> String {
        act == .remove ? L10n.s("Questo esercizio è più volte nella seduta: si tolgono tutte le copie, con le serie già segnate.")
            : L10n.s("Questo esercizio è più volte nella seduta: cambiano tutte le copie, nelle serie ancora da fare.")
    }
    func body(content: Content) -> some View {
        content.alert(Text(verbatim: Self.title(act, name ?? "")), isPresented: $asking) {
            if act == .remove { Button("Togli dalla seduta", role: .destructive, action: go) } else { Button("Continua", action: go) }
            Button("Annulla", role: .cancel) {}
        } message: { Text(verbatim: Self.text(act)) }
    }
}

struct TAExercise: Identifiable, Equatable {
    let id: Int
    let name: String
    let short: String
    let muscle: String
    let unilateral: Bool
    let rest: Int
    let goal: String
    let note: String
    var superset: String? = nil
    var range = ""
    var goalRir = 2
    /// Nota scritta nel programma (variante, presa, tempo).
    var programNote = ""
    /// Peso proposto dal nucleo (programma o ultima seduta) e, se non c'è, la domanda sulla prima serie.
    var suggestedKg: Double? = nil
    var askLoad = false
    /// Peso di partenza stimato dal nucleo: si mostra col motivo, si scrive solo con «Usa».
    var estimate: TAEstimate? = nil
    var sets: [TASetRow]
    var work: [TASetRow] { sets.filter { $0.type != "warmup" } }
    var doneCount: Int { work.filter(\.done).count }
    var hasOpen: Bool { sets.contains { !$0.done } }
    /// Quante volte lo stesso esercizio c'è già, prima di questa, nella seduta.
    var turn = 0
    /// Distingue le volte: la prima è il numero dell'esercizio, le altre hanno un numero negativo, che nessun esercizio ha.
    var place: Int { turn == 0 ? id : -(id * 100 + turn) }
}

struct TAEstimate: Equatable {
    let kg: Double
    let text: String

    init?(_ e: J) {
        guard let kg = e["kg"].double else { return nil }
        self.kg = kg
        let load = e["per_hand"].bool ? String(localized: "\(taNum(kg)) kg per manubrio") : "\(taNum(kg)) kg"
        let base = "\(taNum(e["from_kg"].double)) kg × \(e["from_reps"].int ?? 0)"
        let name = L10n.s(e["from"].str)
        switch e["kind"].str {
        case "own": text = String(localized: "Oggi le ripetizioni cambiano: circa \(load), dal tuo \(base).")
        case "personal": text = String(localized: "Per cominciare circa \(load): da «\(L10n.s(name))» (\(base)) e dal rapporto che hai già mostrato fra i due.")
        default: text = String(localized: "Per cominciare circa \(load): stima da «\(L10n.s(name))» (\(base)). La prima serie la corregge.")
        }
    }
}

enum TASessionData {
    static func exercises(_ w: J, widen: Bool) -> [TAExercise] {
        var seen: [Int: Int] = [:]
        return w["exercises"].array.map { e in
            let turn = seen[e["exercise_id"].int ?? 0, default: 0]; seen[e["exercise_id"].int ?? 0] = turn + 1
            let allSets = e["sets"].array
            let prevs = e["previous"].array.filter { $0["set_type"].str != "warmup" }.sorted { ($0["set_index"].int ?? 0) < ($1["set_index"].int ?? 0) }
            var n = 0
            let each = e["goal"]["list"].array
            let rows: [TASetRow] = allSets.map { s in
                let rawType = s["set_type"].str
                let type = ["normal": "working", "drop": "drop_set", "myo": "myo_reps"][rawType] ?? (rawType.isEmpty ? "working" : rawType)
                if type != "warmup" { n += 1 }
                let suffix = ["backoff": "B", "drop_set": "D", "myo_reps": "M", "rest_pause": "P", "failure": "C", "partials": "½"][type] ?? ""
                let prev: String = {
                    guard type != "warmup", n - 1 < prevs.count else { return "—" }
                    return "\(taNum(prevs[n - 1]["load_kg"].double)) × \(prevs[n - 1]["reps"].int ?? 0)"
                }()
                let was = type != "warmup" && prevs.indices.contains(n - 1) ? prevs[n - 1] : J(nil)
                return TASetRow(id: s["id"].int ?? 0, type: type, label: type == "warmup" ? L10n.s("R") : "\(n)\(suffix)", prev: prev,
                                kg: s["load_kg"].double, reps: s["reps"].int, rir: s["rir"].int, done: s["done"].bool, perSide: s["per_side"].bool,
                                targetReps: s["target_reps"].int, targetRir: s["target_rir"].int,
                                targetRange: type != "warmup" && !widen && each.indices.contains(n - 1) ? LibSetTarget(each[n - 1]).reps : nil,
                                prevKg: was["load_kg"].double, prevReps: was["reps"].int, prevRir: was["rir"].int)
            }
            let g = e["goal"]
            let first = allSets.first { $0["set_type"].str != "warmup" } ?? allSets.first
            var lo = g["reps_min"].int ?? first?["target_reps"].int ?? 0
            var hi = g["reps_max"].int ?? first?["target_reps"].int ?? 0
            if widen && g["reps_min"].int != nil { lo = max(1, lo - 2); hi += 2 }
            let rir = g["rir"].int ?? first?["target_rir"].int ?? 2
            let reps = lo == hi ? "\(hi)" : "\(lo)–\(hi)"
            let uni = e["unilateral"].bool
            let rirs = each.map { $0["rir"].int ?? 0 }
            let rirText = Set(rirs).count > 1 ? rirs.map(String.init).joined(separator: ", ") : "\(rir)"
            let side = uni ? L10n.s(" per lato") : ""
            let goal = lo == hi ? String(localized: "Obiettivo: \(hi) rip.\(side), RIR \(rirText)") : String(localized: "Obiettivo: \(reps) rip.\(side), RIR \(rirText)")
            return TAExercise(id: e["exercise_id"].int ?? 0, name: e["name"].str, short: e["short"].str, muscle: e["muscle"].str, unilateral: uni,
                              rest: e["rest_s"].int ?? 90,
                              goal: goal, note: e["note"].str, superset: e["superset"].string, range: reps, goalRir: rir, programNote: e["program_note"].str,
                              suggestedKg: e["suggested_kg"].double, askLoad: e["ask_load"].bool, estimate: TAEstimate(e["estimate"]), sets: rows, turn: turn)
        }
    }

    /// «serie 3 · 62,5 kg × 8 rip.» della prossima serie da fare.
    static func describe(_ s: TASetRow, in e: TAExercise) -> String {
        if s.type == "warmup" { return L10n.s("riscaldamento · ") + (s.kg.map { "\(taNum($0)) kg × " } ?? "") + String(localized: "\(s.reps ?? 0) rip.") }
        let load = s.kg.map { "\(taNum($0)) kg × " } ?? ""
        return String(localized: "serie \(s.label) · \(load)\(s.reps ?? 0) rip.\(e.unilateral ? L10n.s(" per lato") : "")")
    }

    /// Obiettivo di una serie: peso proposto, ripetizioni e riserva voluta. Fatta la serie, il peso resta quello proposto.
    static func objective(_ s: TASetRow, in e: TAExercise) -> (kg: String?, reps: String, line: String, rir: Int) {
        // Quando le serie hanno obiettivi diversi, ognuna mostra il suo.
        let work = e.sets.filter { $0.type != "warmup" }.map(\.targetReps)
        let reps = s.targetRange ?? (e.range.isEmpty || Set(work).count > 1 ? (s.targetReps.map(String.init) ?? "—") : e.range)
        let kg = (s.done ? e.suggestedKg ?? s.kg : s.kg ?? e.suggestedKg).map { taNum($0) }
        return (kg, reps, (kg.map { "\($0) kg × " } ?? "") + reps, s.targetRir ?? e.goalRir)
    }

    /// Le serie accanto, dello stesso gruppo (riscaldamento o lavoro): al loro posto ci si può spostare.
    static func neighbours(_ s: TASetRow, in e: TAExercise) -> (before: Int?, after: Int?) {
        let group = e.sets.filter { ($0.type == "warmup") == (s.type == "warmup") }
        guard let i = group.firstIndex(where: { $0.id == s.id }) else { return (nil, nil) }
        return (i > 0 ? group[i - 1].id : nil, i + 1 < group.count ? group[i + 1].id : nil)
    }

    /// Le serie di riscaldamento che si stanno per aggiungere, da confermare.
    static func warmupText(_ r: J) -> String {
        let known = r["work_load_kg"].double != nil
        return r["sets"].array.map { known ? "\(taNum($0["load_kg"].double)) kg × \($0["reps"].int ?? 0)" : String(localized: "\($0["reps"].int ?? 0) rip.") }.joined(separator: " · ")
            + (known ? "" : L10n.s("\nIl peso si compila quando scrivi quello della prima serie."))
    }

    /// Non resta nessuna serie da fare.
    static let complete = "Seduta completa: puoi terminare"
    /// La serie seguente senza «Poi: », nella lingua dell'app: è il testo dell'avviso di fine recupero.
    static func bare(_ next: String) -> String {
        let then = String(localized: "Poi: \("")")
        return next.hasPrefix(then) ? String(next.dropFirst(then.count)) : next
    }

    /// `named`: con il nome anche quando l'esercizio è lo stesso, per chi legge a telefono bloccato.
    static func nextText(_ list: [TAExercise], current: Int?, skipping: Int? = nil, named: Bool = false) -> String {
        let open: (TAExercise) -> TASetRow? = { $0.sets.first { !$0.done && $0.id != skipping } }
        if let cur = list.first(where: { $0.id == current }), !named, let s = open(cur) { return String(localized: "Poi: \(describe(s, in: cur))") }
        if let e = list.first(where: { named && $0.id == current && open($0) != nil }) ?? list.first(where: { open($0) != nil }), let s = open(e) { return String(localized: "Poi: \(L10n.s(e.name)) · \(describe(s, in: e))") }
        return complete
    }
}


// MARK: - Schermata

/// La serie di `setType` e `rir` viaggia dentro il foglio: con uno stato a parte il foglio poteva aprirsi vuoto
/// (senza «Fine») e bloccare la seduta, sull'iPhone e sulla Desk.
enum TASessionSheet: Identifiable {
    case note, plates, info, replace, add, rest, goals, order, superset, menu
    case setType(TASetRow)
    case rir(Int)
    var id: String {
        switch self {
        case .note: return "note"
        case .plates: return "plates"
        case .info: return "info"
        case .replace: return "replace"
        case .add: return "add"
        case .rest: return "rest"
        case .goals: return "goals"
        case .order: return "order"
        case .superset: return "superset"
        case .menu: return "menu"
        case .setType(let s): return "setType-\(s.id)"
        case .rir(let id): return "rir-\(id)"
        }
    }
}

struct TASessionScreen: View {
    let id: String
    /// Larghezza da cui «Timer» sta nella barra: sotto (375 punti), va nel menu.
    static let timerWidth: CGFloat = 390
    /// Dietro al menu si vede e basta: niente gesti.
    var backdrop = false
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @ObservedObject private var runtime = TrainingRuntime.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selected: Int?
    @State private var sheet: TASessionSheet?
    /// Figura ingrandita: l'esercizio e il riquadro della miniatura da cui parte.
    @State private var zoom: (id: Int, from: CGRect)?
    @State private var focus = CraftLaunch.args.contains("--focus")
    /// I comandi dell’esercizio coi nomi completi invece delle sole icone.
    @State private var named = false
    @State private var warmupPlan: (exercise: Int, workout: Int, text: String)?
    @State private var discarding = false
    /// La seduta com'era aprendo «Termina»: chiusa, l'archivio non la dà più, e il foglio deve sparire senza cambiare.
    /// È lei ad aprire il foglio: con un interruttore a parte, la prima volta il foglio nascerebbe senza seduta.
    private struct Closing: Identifiable { let id = UUID(), workout: J }
    @State private var closing: Closing?
    @State private var width: CGFloat = 0
    /// Righe delle serie per lo swipe e il trascinamento: un oggetto fermo, muoverle non ricalcola la seduta.
    @State private var rowHub = TARowHub()
    @State private var thumbHub = TAThumbHub()
    @State private var tickError: (message: String, retry: () -> Void)? = TrainingDemoPrep.failure.map { ($0, {}) }
    @State private var edit: TAEdit?
    @State private var rirUnknown: Set<Int> = []
    /// Proposte di adattamento dopo una serie, le stesse nella seduta e a schermo intero.
    @State private var adapts = TAAdapts()
    /// L'esercizio che si guarda a schermo intero, quando non è quello in corso.
    @State private var watching: Int?
    @State private var demoKeypadDone = false
    @State private var drag = TADrag()
    @State private var pager = TAPagerState()
    @State private var load = TAWorkoutLoad()
    /// Numero appena scritto, finché il tastierino finisce di scendere: si salva a movimento finito.
    @State private var pending: TAEdit?
    /// Un esercizio che compare più volte: prima di toglierlo si chiede.
    @State private var doubled: TAExercise?
    @Environment(\.colorScheme) private var scheme
    @AppStorage("wc.seduta.showPrev") private var showPrev = false

    /// Qualcosa copre la seduta: i gesti di UIKit, che stanno sotto, si fermano.
    private var covered: Bool { focus || discarding || zoom != nil }

    #if os(iOS)
    @ViewBuilder private var rowTouches: some View {
        if !backdrop { TARowTouches(hub: rowHub, enabled: !covered, keypadTop: edit != nil ? drag : nil).accessibilityHidden(true) }
    }
    /// La pressione lunga sulle miniature, per spostare un esercizio.
    @ViewBuilder private func thumbTouches(_ list: [TAExercise], _ wid: Int, _ current: Int?) -> some View {
        if !backdrop, list.count > 1 {
            TAThumbTouches(hub: thumbHub, enabled: !covered, list: list.map { ($0.id, $0.superset) },
                           commit: { ids in reorder(ids, workoutId: wid, current: current) }).accessibilityHidden(true)
        }
    }
    #endif
    /// Swipe e trascinamento di una riga.
    private func rowMoves(_ s: TASetRow, _ e: TAExercise) -> TARowMoves {
        let group: String = "\(e.id)-\(s.type == "warmup")"
        let near = TASessionData.neighbours(s, in: e)
        return TARowMoves(hub: rowHub, id: s.id, group: group,
                          delete: { deleteSet(s, e) },
                          move: { (onto: Int) in closeEdit(); core.perform("training.set.move", ["id": s.id, "onto": onto]) },
                          before: near.before, after: near.after)
    }
    /// Niente domanda: la serie va via subito e per qualche secondo c'è «Annulla».
    private func deleteSet(_ s: TASetRow, _ e: TAExercise?) {
        closeEdit()
        UndoCenter.shared.remove(core, "training.set.delete", ["id": s.id], name: String(localized: "una serie di \(L10n.s(e?.name ?? ""))"))
    }
    /// L'ordine scelto trascinando una miniatura, in una scrittura sola. L'esercizio aperto resta aperto.
    @discardableResult private func reorder(_ ids: [Int], workoutId: Int, current: Int?) -> Bool {
        closeEdit()
        if selected == nil { selected = current }
        return core.perform("training.workout.reorder_exercises", ["workout_id": workoutId, "exercise_ids": ids]) != nil
    }
    private func removeExercise(_ e: TAExercise, workoutId: Int, list: [TAExercise]) {
        // Il nucleo toglie tutte le copie: resta aperto un altro esercizio.
        guard let i = list.firstIndex(where: { $0.id == e.id }) else { return }
        let list = list.enumerated().filter { $0.offset == i || $0.element.id != e.id }.map(\.element)
        let neighbour = list.indices.contains(i + 1) ? list[i + 1].id : list.indices.contains(i - 1) ? list[i - 1].id : nil
        closeEdit()
        if UndoCenter.shared.remove(core, "training.workout.remove_exercise", ["workout_id": workoutId, "exercise_id": e.id], name: L10n.s(e.name)) { selected = neighbour }
    }

    var body: some View {
        let _ = CraftPerf.body("seduta")
        let w = load.read(core)
        TAThemed { t in
            Group {
                if w.isNull { empty(t) } else { live(w, t) }
            }
            .modifier(TACapture())
            .background(t.background.ignoresSafeArea())
            .foregroundStyle(t.ink).monospacedDigit()
        }
        // Qui e non dentro `live`, che sparisce appena la seduta si chiude.
        .modifier(TADiscard(asking: $discarding, workoutId: w["id"].int ?? 0, then: { router.root() }))
        .sheet(item: $closing) { c in
            TAFinishSheet(workout: c.workout, close: { closing = nil }, discarded: { leave() }, finished: { leave(to: "fine") })
        }
        .task { TrainingDemoPrep.session(core, unilateral: id == "unlato"); await bench() }
        #if DEBUG && os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: TASessionCheck.ask)) { n in
            switch n.object as? String {
            case "concentrata": focus.toggle(); watching = nil
            case "scarta": discarding.toggle()
            case "menu": sheet = sheet == nil ? .menu : nil
            default: break
            }
        }
        #endif
    }

    private func empty(_ t: CraftTheme) -> some View {
        TAPage(nav: TANav(title: "Seduta", leading: TANavButton(icon: "left", label: "Indietro") { router.back() })) {
            TACard(top: 4) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Nessuna seduta in corso").taFont(20, .semibold).tracking(taTr(20, -0.032))
                    Text("Avvia la prossima seduta dall’ingresso di Allenamento.").taFont(15).foregroundStyle(t.sub).padding(.top, 4)
                    TAPrimary(title: "Torna ad Allenamento") { router.root() }
                }
            }
        } bottom: { EmptyView() }
    }

    /// `--bench-seduta` (solo con --demo, su Mac): quanto blocca il thread principale ogni gesto della seduta.
    private func bench() async {
        guard !backdrop, CraftLaunch.args.contains("--bench-seduta"), CraftLaunch.args.contains("--demo") else { return }
        if core.get("training.workout.active").isNull { core.perform("training.workout.start", ["program_day_id": 1]) }
        await CraftBench.settle(3)
        let list = TASessionData.exercises(core.get("training.workout.active"), widen: false)
        func row(_ name: String, _ go: @escaping () -> Void) async {
            let b0 = CraftPerf.bodies["seduta"] ?? 0, p0 = CraftPerf.bodies["esercizio"] ?? 0
            let r = await CraftBench.measure(name, window: 0.8, go)
            print(String(format: "SEDUTA %@ | blocco %.1f ms | peggiore %.1f ms | nucleo %.1f ms ×%d | seduta %d, pagine %d | %@", name, r.blockMs, r.maxStallMs, r.coreMs, r.calls,
                         (CraftPerf.bodies["seduta"] ?? 0) - b0, (CraftPerf.bodies["esercizio"] ?? 0) - p0, r.top))
        }
        print(String(localized: "SEDUTA esercizi \(list.count)"))
        for _ in 0..<2 { for e in list { await row("esercizio \(e.id)") { pick(e.id) } } }
        if let e = list.last, let s = e.sets.first {
            for _ in 0..<3 {
                await row("apri tastierino") { openEdit(s, .kg) }
                await row("cifra") { typeDigit("5", s) }
                await row("chiudi scrivendo") { hideKeypad() }
                await row("apri tastierino") { openEdit(s, .reps) }
                await row("chiudi senza scrivere") { hideKeypad() }
            }
        }
        fflush(stdout); exit(0)
    }

    // MARK: Seduta viva

    @ViewBuilder private func live(_ w: J, _ t: CraftTheme) -> some View {
        let settings = TASettings.load(core)
        let widen = core.taGet("progression.widen").bool
        let list = TASessionData.exercises(w, widen: widen)
        let current = list.first { $0.id == selected } ?? list.first { $0.hasOpen } ?? list.last
        // A schermo intero i comandi valgono per l'esercizio che si vede.
        let shown = focus ? list.first { $0.place == watching } ?? TAFocusLook.base(list, current) : current
        let wid = w["id"].int ?? 0
        VStack(spacing: 0) {
            topBar(w, idle: current?.rest ?? settings.restDefault, next: TASessionData.nextText(list, current: current?.id), t)
            if list.isEmpty {
                ScrollView {
                    TACard(top: 12) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Seduta libera").taFont(20, .semibold).tracking(taTr(20, -0.032))
                            Text("Aggiungi gli esercizi da fare: ogni serie si spunta e si modifica.").taFont(15).foregroundStyle(t.sub).padding(.top, 4)
                            TAPrimary(title: "Aggiungi esercizi") { sheet = .add }
                        }
                    }.padding(.horizontal, TAMeasure.margin).frame(maxWidth: 620).frame(maxWidth: .infinity)
                }
            } else {
                TAThumbStripLive(pager: pager, list: list, currentId: current?.id, select: { pick($0) }, add: { sheet = .add },
                                 zoomed: zoom?.id, zoom: { id, r in if !backdrop { closeEdit(); zoom = (id, r) } },
                                 hub: thumbHub, reorder: { reorder($0, workoutId: wid, current: current?.id) })
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                let _ = pager.seed(current?.id)
                TAPager(state: pager, ids: list.map(\.id)) { id in
                    TAPageView(key: pageKey(id, wid, list, settings)) { key in page(key, t) }.equatable()
                }
            }
        }
        // Finito lo scorrimento l'esercizio in vista diventa quello corrente; se lo cambia la seduta, la pagina lo segue.
        .onReceive(pager.$shown.debounce(for: .seconds(0.25), scheduler: RunLoop.main)) { id in
            guard let id, id != current?.id, list.contains(where: { $0.id == id }) else { return }
            closeEdit(); selected = id
        }
        .onChange(of: current?.id) { _, id in scroll(to: id) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                TAAdaptSlot(exercise: adapts.latest, adapts: $adapts).padding(.horizontal, 8).padding(.bottom, adapts[adapts.latest] == nil ? 0 : 8).frame(maxWidth: 620)
                if let tickError {
                    TAInlineError(title: "La serie non è stata salvata", message: tickError.message, retry: tickError.retry)
                        .padding(.horizontal, 8).padding(.bottom, 8).frame(maxWidth: 620)
                }
            }
        }
        // Il tastierino sta sopra la pagina e non la restringe: aprendolo e chiudendolo non si rimisura nulla.
        .overlay(alignment: .bottom) {
            if let current, let edit, let s = current.sets.first(where: { $0.id == edit.setId }) {
                TAKeypad(title: String(localized: "Serie \(s.label) · ") + (edit.field == .kg ? (current.unilateral ? L10n.s("kg per lato") : "kg") : (current.unilateral ? L10n.s("ripetizioni per lato") : "ripetizioni")),
                         edit: edit, rir: shownRir(s, current), rirChosen: true, done: s.done,
                         digit: { typeDigit($0, s) }, backspace: { backspaceKey() },
                         pickRir: { setRir($0, s) }, stepRir: { stepRir(s, current) },
                         complete: { completeFromKeypad(s, current, workoutId: wid, list: list, settings: settings) },
                         confirm: { confirmKey(s, current) }, hide: { hideKeypad() })
                    .modifier(TADragKeypad(drag: drag))
                    .modifier(TAHardwareKeys(field: "\(edit.setId)-\(edit.field)", digit: { typeDigit($0, s) }, backspace: { backspaceKey() },
                                             confirm: { confirmKey(s, current) }, hide: { hideKeypad() }))
                    .transition(CraftMotion.reduced ? .opacity : .move(edge: .bottom))
            }
        }
        .onChange(of: edit?.setId) { _, id in if id != nil { drag.y = 0 } }
        #if os(iOS)
        .background {
            if !backdrop, let i = list.firstIndex(where: { $0.id == current?.id }) {
                TASwipe(drag: drag, enabled: !covered, keypad: edit != nil,
                        previous: i > 0 ? list[i - 1].id : nil, next: i + 1 < list.count ? list[i + 1].id : nil,
                        reduceMotion: reduceMotion, go: { pick($0) }, hide: { hideKeypad() })
                    .accessibilityHidden(true)
            }
            rowTouches
            thumbTouches(list, wid, current?.id)
        }
        #endif
        // Testo grande: la riga si impila (vedi TASetRowView); oltre «accessibility3» la pagina scorre soltanto.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .overlay {
            ZStack {
                if focus {
                    concentrated(current, shown, wid, list, settings)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .transition(.opacity)
                }
            }.animation(DeskMotion.swap, value: focus)
        }
        .overlay {
            if let zoom { TAFigureZoom(exercise: core.get("training.exercises.get", ["id": zoom.id]), from: zoom.from) { self.zoom = nil } }
        }
        .confirmationDialog("Serie di riscaldamento", isPresented: Binding(get: { warmupPlan != nil }, set: { if !$0 { warmupPlan = nil } }), titleVisibility: .visible) {
            Button("Aggiungi") {
                if let p = warmupPlan { core.perform("training.workout.warmup", ["workout_id": p.workout, "exercise_id": p.exercise]) }
            }
            Button("Annulla", role: .cancel) {}
        } message: { Text(L10n.s(warmupPlan?.text ?? "")) }
        .modifier(TADoubled(name: doubled?.name, asking: Binding(get: { doubled != nil }, set: { if !$0 { doubled = nil } })) { [doubled] in if let e = doubled { removeExercise(e, workoutId: wid, list: list) } })
        .sheet(item: $sheet) { which in sheetView(which, current: shown, workoutId: wid, settings: settings, list: list) }
        .sensoryFeedback(.impact(weight: .light), trigger: w["sets_done"].int ?? 0)
        // Uscendo con il tastierino aperto si salva anche il numero che si stava scrivendo. Chiuso il campo, tornando non si riscrive.
        .onDisappear { closeEdit() }
        .onAppear { demoKeypad(current); TrainingLiveActivity.refresh(core) }
        .onChange(of: TALiveKey(done: w["sets_done"].int ?? 0, exercise: current?.id, paused: w["paused"].bool, rest: runtime.restEnd, restPaused: runtime.restPaused)) { _, _ in
            TrainingLiveActivity.refresh(core)
        }
    }

    @ViewBuilder private func concentrated(_ current: TAExercise?, _ shown: TAExercise?, _ wid: Int, _ list: [TAExercise], _ settings: TASettings) -> some View {
        #if os(iOS)
        TAFocusPhone(exercise: shown, look: TAFocusLook(list, current: current, watching: watching), go: { watching = TAFocusLook.go($0, list, current: current) }, back: { watching = nil },
                     adapts: $adapts, change: { change($0, $1) },
                     list: list, idle: shown?.rest ?? settings.restDefault,
                     actions: shown.map { actions($0, workoutId: wid, list: list) } ?? [],
                     rir: { shownRir($0, $1) }, setRir: { setRir($0, $1) },
                     done: { s, e in toggle(s, e, workoutId: wid, list: list, settings: settings) }, close: { focus = false; watching = nil },
                     errorMessage: tickError?.message, retry: tickError?.retry ?? {})
        #else
        TAFocusView(exercise: shown, look: TAFocusLook(list, current: current, watching: watching), go: { watching = TAFocusLook.go($0, list, current: current) }, back: { watching = nil },
                    adapts: $adapts, change: { change($0, $1) }, rest: shown?.rest ?? settings.restDefault, next: TASessionData.nextText(list, current: current?.id),
                    rir: { shownRir($0, $1) }, setRir: { setRir($0, $1) },
                    done: { s, e in toggle(s, e, workoutId: wid, list: list, settings: settings) }, close: { focus = false; watching = nil },
                    list: list.contains(where: \.hasOpen), errorMessage: tickError?.message, retry: tickError?.retry ?? {})
        #endif
    }

    /// Per le catture: `--keypad kg|reps` apre il tastierino sulla prima serie da fare, `--rir` il foglio della riserva. Solo con --demo e --snapshot.
    private func demoKeypad(_ current: TAExercise?) {
        guard !demoKeypadDone, TrainingDemoPrep.has("--keypad") || TrainingDemoPrep.has("--rir") else { return }
        demoKeypadDone = true
        let field: TAField = CraftLaunch.value("--keypad") == "kg" ? .kg : .reps
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            let w = core.get("training.workout.active")
            let list = TASessionData.exercises(w, widen: false)
            guard let e = list.first(where: { $0.id == selected }) ?? list.first(where: { $0.hasOpen }), let s = e.sets.first(where: { !$0.done }) else { return }
            if TrainingDemoPrep.has("--rir") { sheet = .rir(s.id) } else { openEdit(s, field) }
        }
    }

    // MARK: Barra sottile

    /// Recupero al centro con la sua pausa; poi Timer, Pausa, le altre voci, Scarta e, staccato, Termina: lo stesso ordine del Mac.
    private func topBar(_ w: J, idle: Int, next: String, _ t: CraftTheme) -> some View {
        let wid = w["id"].int ?? 0, paused = w["paused"].bool
        return HStack(spacing: 0) {
            barButton("down", "Riduci la seduta", t) { if closeEdit() { router.root() } }
            Spacer(minLength: 0)
            TARestPill(idle: idle, elapsed: Double(w["elapsed_s"].int ?? 0), since: load.at, paused: paused, done: w["sets_done"].int ?? 0, total: w["sets_total"].int ?? 0) { sheet = .rest }
            Button { runtime.pressRest(idle: idle, next: next) } label: {
                Image(systemName: runtime.restButton.icon).font(.system(size: 13)).foregroundStyle(t.taTrain)
                    .frame(width: 30, height: 30).background(Circle().fill(t.taTrain.opacity(0.14)))
                    .frame(width: TAMeasure.tap, height: TAMeasure.tap).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle()).accessibilityLabel(runtime.restButton.label)
            Spacer(minLength: 0)
            if width >= Self.timerWidth { barButton("timer", "Timer", t) { closeEdit(); router.open("timer") } }
            barButton(paused ? "play" : "pause", paused ? "Riprendi la seduta" : "Metti in pausa la seduta", t) {
                core.perform(paused ? "training.workout.resume" : "training.workout.pause", ["id": wid]); TrainingLiveActivity.refresh(core)
            }
            barButton("dots", "Menu della seduta", t) { closeEdit(); sheet = .menu }
            barButton("trash", "Scarta la seduta", t) { closeEdit(); discarding = true }
            barButton("flag", "Termina la seduta", t, tint: t.taTrain) {
                // Un numero scritto e non salvato resta nella casella, con il motivo a schermo: chiusa la seduta, resterebbe quello vecchio.
                guard closeEdit() else { return }
                closing = Closing(workout: core.get("training.workout.active"))
            }.padding(.leading, 12)
        }
        .padding(.horizontal, TAMeasure.margin - 12).frame(maxWidth: .infinity, minHeight: 48)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// La seduta è finita o scartata: si va via quando il foglio è sparito, altrimenti iOS ignora il passaggio.
    private func leave(to screen: String? = nil) {
        sheet = nil; closing = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { router.root(); if let screen { router.open(screen) } }
    }

    private func barButton(_ icon: String, _ label: String, _ t: CraftTheme, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // «Riprendi» usa il triangolo di sistema: fra le icone dell'app non c'è.
            Group { if icon == "play" { Image(systemName: "play.fill").font(.system(size: 17)) } else { CraftIcon(name: icon, size: 20) } }.foregroundStyle(tint ?? t.ink)
                .frame(width: TAMeasure.tap, height: TAMeasure.tap).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle()).accessibilityLabel(L10n.s(label))
    }

    private func pick(_ id: Int) {
        if edit != nil { closeEdit() }
        scroll(to: id)
    }

    private func scroll(to id: Int?) {
        guard let id, id != pager.shown else { return }
        if reduceMotion { pager.shown = id } else { withAnimation(.snappy(duration: 0.3)) { pager.shown = id } }
    }

    // MARK: Pagine

    private func pageKey(_ id: Int, _ wid: Int, _ list: [TAExercise], _ settings: TASettings) -> TAPageKey {
        let mine = { (e: TAEdit?) -> TAEdit? in e.flatMap { e in list.first { $0.id == id }?.sets.contains { $0.id == e.setId } == true ? e : nil } }
        return TAPageKey(id: id, workout: wid, list: list, edit: mine(edit), pending: mine(pending), showPrev: showPrev, named: named, rirUnknown: rirUnknown,
                         settings: settings, typeSize: typeSize, dark: scheme == .dark)
    }

    /// La pagina di un esercizio, con il suo scorrimento verticale.
    private func page(_ key: TAPageKey, _ t: CraftTheme) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let e = key.list.first(where: { $0.id == key.id }) {
                        exercisePage(e, edit: key.edit ?? key.pending, workoutId: key.workout, list: key.list, settings: key.settings, t)
                    }
                }
                .padding(.horizontal, TAMeasure.margin).padding(.bottom, 24).frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
            .contentMargins(.bottom, key.edit == nil ? 0 : 440, for: .scrollContent)   // spazio per portare sopra il tastierino anche l'ultima serie
            .onChange(of: key.edit?.setId) { _, id in
                guard let id else { return }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 30_000_000)
                    let high = UnitPoint(x: 0.5, y: 0.2)
                    if reduceMotion { proxy.scrollTo("set-\(id)", anchor: high) }
                    else { withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("set-\(id)", anchor: high) } }
                }
            }
        }
    }

    // MARK: Pagina dell'esercizio

    @ViewBuilder private func exercisePage(_ e: TAExercise, edit: TAEdit?, workoutId: Int, list: [TAExercise], settings: TASettings, _ t: CraftTheme) -> some View {
        let _ = CraftPerf.body("esercizio")
        let nextIndex = e.work.firstIndex { !$0.done }
        let position = nextIndex.map { $0 + 1 } ?? e.work.count
        VStack(alignment: .leading, spacing: 2) {
            Text(L10n.s(e.name)).taFont(TAMeasure.title, .semibold).tracking(taTr(TAMeasure.title, -0.02)).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !e.programNote.isEmpty { Text(L10n.s(e.programNote)).taFont(15).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
            Text(String(localized: "Serie \(position) di \(e.work.count)") + (e.superset.map { String(localized: " · superserie \($0)") } ?? "") + (e.unilateral ? L10n.s(" · un lato alla volta") : ""))
                .taFont(TAMeasure.subtitle).foregroundStyle(t.sub)
        }.padding(.top, 10)
        TAActionPills(actions: actions(e, workoutId: workoutId, list: list), open: named) { withAnimation(DeskMotion.swap) { named.toggle() } }
            .padding(.top, 8).padding(.bottom, named ? 4 : 0)
        if e.askLoad, let first = e.work.first(where: { !$0.done }) {
            // Senza storico il peso non si inventa: si chiede una volta, per la prima serie.
            Button { openEdit(first, .kg) } label: {
                Text("Scrivi il peso della prima serie: le altre e il riscaldamento si compilano da sole.")
                    .taFont(15).foregroundStyle(t.sub).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: TAMeasure.tap, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(TAPressStyle()).padding(.top, 6).accessibilityHint("Apre il tastierino")
        }
        if let guess = e.estimate, let first = e.work.first(where: { !$0.done }) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(guess.text).taFont(15).foregroundStyle(t.ink).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                Button("Usa") { closeEdit(); core.perform("training.set.update", ["id": first.id, "load_kg": guess.kg, "propagate": true]) }
                    .taFont(15, .semibold).foregroundStyle(t.taTrain).buttonStyle(TAPressStyle())
            }.padding(12).background(RoundedRectangle(cornerRadius: 16).fill(t.surface)).padding(.top, 6)
        }
        table(e, edit: edit, workoutId: workoutId, list: list, settings: settings, t)
    }

    /// Le voci dell'esercizio: prima quelle sempre in vista, nell'ordine deciso. Nel menu della seduta restano solo quelle della seduta.
    private func actions(_ e: TAExercise, workoutId: Int, list: [TAExercise]) -> [TAAction] {
        func show(_ which: TASessionSheet) -> () -> Void { { closeEdit(); sheet = which } }
        var a = [
            TAAction(kind: .replace, title: "Sostituisci", icon: "swap", go: show(.replace)),
            TAAction(kind: .order, title: "Ordine esercizi", icon: "order", go: show(.order)),
            TAAction(kind: .note, title: "Nota", icon: "pencil", marked: !e.note.isEmpty, go: show(.note)),
        ]
        if !focus { a.append(TAAction(kind: .focus, title: "Vista concentrata", icon: "focus") { closeEdit(); watching = e.hasOpen || !list.contains(where: \.hasOpen) ? nil : e.place; focus = true }) }
        a.append(TAAction(kind: .progress, title: "Progressione", icon: "trend") { closeEdit(); runtime.progressionExercise = e.id; router.open("progressione") })
        if !e.unilateral { a.append(TAAction(kind: .plates, title: "Dischi", icon: "plates", go: show(.plates))) }
        // Dentro c'è anche «Sciogli la superserie».
        if list.count > 1 || e.superset != nil { a.append(TAAction(kind: .superset, title: "Superserie", icon: "link", go: show(.superset))) }
        a += [
            TAAction(kind: .warmup, title: "Riscaldamento", icon: "flame") { closeEdit(); proposeWarmup(e, workoutId: workoutId) },
            TAAction(kind: .goals, title: "Obiettivi", icon: "target", go: show(.goals)),
            TAAction(kind: .info, title: "Info", icon: "info", go: show(.info)),
        ]
        if list.count > 1 { a.append(TAAction(kind: .remove, title: "Togli dalla seduta", icon: "trash") { closeEdit(); if list.filter({ $0.id == e.id }).count > 1 { doubled = e } else { removeExercise(e, workoutId: workoutId, list: list) } }) }
        return a
    }

    // MARK: Tabella

    private func table(_ e: TAExercise, edit: TAEdit?, workoutId: Int, list: [TAExercise], settings: TASettings, _ t: CraftTheme) -> some View {
        let allDone = !e.sets.isEmpty && e.sets.allSatisfy(\.done)
        return VStack(spacing: TAMeasure.pitch - TAMeasure.tap) {
            HStack(spacing: TAMeasure.gap) {
                if typeSize < .xLarge { Text("Serie").lineLimit(1).fixedSize().frame(width: TAMeasure.circle) }
                Button { showPrev.toggle() } label: {
                    HStack(spacing: 3) {
                        Text(L10n.s(showPrev ? L10n.s("Volta scorsa") : L10n.s("Obiettivo"))).lineLimit(1).minimumScaleFactor(0.8)
                        CraftIcon(name: "down2", size: 10)
                    }.frame(maxWidth: .infinity, minHeight: TAMeasure.tap).contentShape(Rectangle())
                }.buttonStyle(TAPressStyle()).accessibilityLabel(L10n.s(showPrev ? L10n.s("Colonna: volta scorsa") : L10n.s("Colonna: obiettivo"))).accessibilityHint("Tocca per cambiare colonna")
                if typeSize < .xLarge {
                    Text(L10n.s(e.unilateral ? "kg/lato" : "kg")).frame(width: TAMeasure.field.width)
                    Text(L10n.s(e.unilateral ? "rip./lato" : L10n.s("Rip."))).frame(width: TAMeasure.field.width).padding(.trailing, TAMeasure.gap)
                } else { Text("Tutte").lineLimit(1) }
                Button { completeAll(e, workoutId: workoutId, list: list, settings: settings) } label: {
                    TACheckBox(on: allDone).taCheckTarget()
                }.buttonStyle(TAPressStyle()).padding(.trailing, -TAMeasure.margin).accessibilityLabel(L10n.s(allDone ? L10n.s("Tutte le serie fatte") : L10n.s("Segna tutte le serie come fatte")))
            }
            .taFont(13, .medium).foregroundStyle(t.sub)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            ForEach(settings.hideWarmDone ? e.sets.filter { !($0.type == "warmup" && $0.done) } : e.sets) { s in
                TASetRowView(s: s, e: e, edit: edit?.setId == s.id ? edit : nil, showPrev: showPrev,
                             onField: { openEdit(s, $0) }, onType: { closeEdit(); sheet = .setType(s) },
                             onTick: { toggle(s, e, workoutId: workoutId, list: list, settings: settings) },
                             rir: shownRir(s, e), onRir: { closeEdit(); sheet = .rir(s.id) },
                             onAdjust: { f, up in adjust(s, f, up) })
                    .equatable()
                    .modifier(rowMoves(s, e))
                    .id("set-\(s.id)")
            }
            HStack {
                Button { addSet(e, workoutId: workoutId) } label: {
                    CraftIcon(name: "plus", size: 18).foregroundStyle(t.ink)
                        .frame(width: TAMeasure.circle, height: TAMeasure.circle).background(Circle().fill(t.surface))
                        .frame(width: TAMeasure.tap, height: TAMeasure.tap).contentShape(Rectangle())
                }.buttonStyle(TAPressStyle()).padding(.horizontal, (TAMeasure.circle - TAMeasure.tap) / 2).accessibilityLabel("Aggiungi una serie")
                Spacer()
            }
        }.padding(.top, 8)
    }

    // MARK: Tastierino

    private func openEdit(_ s: TASetRow, _ field: TAField) {
        if let id = pager.shown, id != selected { selected = id }   // si è toccata la pagina appena arrivata
        let text = field == .kg ? (s.kg.map { Fmt.typed($0, digits: 2) } ?? "") : (s.reps.map(String.init) ?? "")
        guard saveEdit() else { return }   // il numero scritto prima non si è salvato: resta aperto, e il motivo è già a schermo
        let new = TAEdit(setId: s.id, field: field, buffer: text, fresh: true)
        if edit == nil && !reduceMotion { withAnimation(.easeOut(duration: 0.2)) { edit = new } } else { edit = new }
    }

    /// Chiudere o cambiare campo non perde il numero che si stava scrivendo.
    /// Falso se un numero scritto non si è salvato: il motivo è già a schermo, e il numero resta da salvare.
    @discardableResult private func saveEdit() -> Bool {
        // Riscritto lo stesso numero, quello di prima non si riprova più: se il nucleo non lo accetta, fermerebbe anche questo.
        if let e = edit, !e.fresh, let p = pending, p.setId == e.setId, p.field == e.field { pending = nil }
        guard savePending() else { return false }
        guard let e = edit, !e.fresh else { return true }
        guard case .some(let s) = live(e.setId) else { return false }
        return s.map(commitEdit) ?? true
    }
    /// La serie com'è adesso; dentro è nulla se non c'è più. Nullo se la seduta non si legge: il motivo è a schermo, e il numero scritto si tiene.
    private func live(_ id: Int) -> TASetRow?? {
        do { return .some(TASessionData.exercises(try core.read("training.workout.active"), widen: false).flatMap(\.sets).first { $0.id == id }) }
        catch { core.failure = error as? CoreFailure; return nil }
    }

    /// Il dito o «Nascondi»: prima scende, poi si salva, così il salvataggio non ferma il movimento.
    private func hideKeypad() {
        savePending()
        guard let e = edit else { return }
        if !e.fresh {
            pending = e
            Task { @MainActor in try? await Task.sleep(nanoseconds: 320_000_000); savePending() }
        }
        if reduceMotion { edit = nil } else { withAnimation(.snappy(duration: 0.25)) { edit = nil } }
    }

    @discardableResult private func savePending() -> Bool {
        guard let e = pending else { return true }
        guard case .some(let found) = live(e.setId) else { return false }
        pending = nil
        guard let s = found else { return true }
        if commit(s, e.field == .kg ? .kg : .reps, e.buffer) { return true }
        pending = e; return false
    }

    @discardableResult private func closeEdit() -> Bool {
        guard saveEdit() else { return false }
        if edit != nil { if reduceMotion { edit = nil } else { withAnimation(.easeOut(duration: 0.18)) { edit = nil } } }
        return true
    }

    private func typeDigit(_ d: String, _ s: TASetRow) {
        guard var e = edit else { return }
        if d == "," {
            guard e.field == .kg else { return }
            if e.fresh { e.buffer = "0," } else if !e.buffer.contains(",") { e.buffer += e.buffer.isEmpty ? "0," : "," }
        } else if e.fresh {
            e.buffer = d
        } else {
            let limit = e.field == .kg ? 7 : 3
            if e.buffer.count < limit {
                if let comma = e.buffer.firstIndex(of: ","), e.buffer.distance(from: comma, to: e.buffer.endIndex) > 2 { return }
                e.buffer += d
            }
        }
        e.fresh = false
        edit = e
    }

    private func backspaceKey() {
        guard var e = edit else { return }
        if e.fresh { e.buffer = ""; e.fresh = false } else if !e.buffer.isEmpty { e.buffer.removeLast() }
        edit = e
    }

    /// Scrive nel nucleo ciò che c'è nel campo; poi si può passare al campo dopo.
    @discardableResult private func commitEdit(_ s: TASetRow) -> Bool {
        guard let e = edit else { return true }
        return commit(s, e.field == .kg ? .kg : .reps, e.buffer)
    }

    /// «Avanti»: kg → ripetizioni della stessa serie → kg della serie da fare dopo → chiude.
    private func confirmKey(_ s: TASetRow, _ ex: TAExercise) {
        guard let e = edit, commitEdit(s) else { return }
        if e.field == .kg {
            openEdit(s, .reps)
        } else if let next = ex.sets.drop(while: { $0.id != s.id }).dropFirst().first(where: { !$0.done }) {
            openEdit(next, .kg)
        } else { closeEdit() }
    }

    private func completeFromKeypad(_ s: TASetRow, _ ex: TAExercise, workoutId: Int, list: [TAExercise], settings: TASettings) {
        guard commitEdit(s) else { return }
        let wasDone = s.done
        toggle(s, ex, workoutId: workoutId, list: list, settings: settings)
        if wasDone { return }
        if let next = ex.sets.drop(while: { $0.id != s.id }).dropFirst().first(where: { !$0.done }) { openEdit(next, .kg) } else { closeEdit() }
    }

    /// La riserva che si vede nel pallino: quella fatta, altrimenti quella prevista; niente se si è scelto «?».
    private func shownRir(_ s: TASetRow, _ e: TAExercise) -> Int? {
        s.rir ?? (s.done || s.type == "warmup" || rirUnknown.contains(s.id) ? nil : s.targetRir ?? e.goalRir)
    }

    private func setRir(_ v: Int?, _ s: TASetRow) {
        if edit?.setId == s.id { saveEdit() } else { savePending() }
        if let v { rirUnknown.remove(s.id); if v != s.rir { core.perform("training.set.update", ["id": s.id, "rir": v]) }; propose(s) }
        else { adapts.forget(set: s.id); rirUnknown.insert(s.id); if s.rir != nil { core.perform("training.set.update", ["id": s.id, "rir": NSNull()]) } }
    }

    /// Tasto «Riserva»: 0 → 1 → … → 6+ → «?» → 0.
    private func stepRir(_ s: TASetRow, _ e: TAExercise) {
        guard let r = shownRir(s, e) else { setRir(0, s); return }
        setRir(r >= TARir.top ? nil : r + 1, s)
    }

    /// VoiceOver: azione «incrementa»/«decrementa» sul campo.
    private func adjust(_ s: TASetRow, _ f: TAField, _ up: Bool) {
        switch f {
        case .kg: core.perform("training.set.update", ["id": s.id, "load_kg": max(0, (s.kg ?? 0) + (up ? 2.5 : -2.5)), "propagate": true])
        case .reps: core.perform("training.set.update", ["id": s.id, "reps": max(0, (s.reps ?? 0) + (up ? 1 : -1))])
        }
    }

    // MARK: Azioni

    private enum Field { case kg, reps }

    private func commit(_ s: TASetRow, _ field: Field, _ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        switch field {
        case .kg:
            if let v = Fmt.read(trimmed, was: s.kg), v >= 0, v != s.kg { guard core.perform("training.set.update", ["id": s.id, "load_kg": v, "propagate": true]) != nil else { return false }; repropose(s) }
        case .reps:
            if let v = Int(trimmed), v >= 0, v != s.reps { guard core.perform("training.set.update", ["id": s.id, "reps": v]) != nil else { return false }; repropose(s) }
        }
        return true
    }

    /// Adattamento dinamico: proposta visibile, mai applicata da sola. Parte da una serie fatta, o appena se ne scrive la riserva.
    private func propose(_ s: TASetRow) { adapts.propose(core, s) }

    /// Un numero cambiato coi pulsanti dello schermo intero.
    private func change(_ s: TASetRow, _ a: [String: Any]) { if core.perform("training.set.update", a) != nil { repropose(s) } }

    /// Cambiato un numero di una serie di cui si conosce la riserva, la proposta si rifà.
    private func repropose(_ s: TASetRow) {
        adapts.changed(core, s)
    }

    private func toggle(_ s: TASetRow, _ e: TAExercise, workoutId: Int, list: [TAExercise], settings: TASettings) {
        guard savePending() else { return }
        let nowDone = !s.done
        var args: [String: Any] = ["id": s.id, "done": nowDone]
        // «?» scelto di proposito: la riserva resta vuota invece di prendere il valore di riserva delle impostazioni.
        // Altrimenti si registra la riserva che si vede nel pallino.
        if nowDone && s.rir == nil && s.type != "warmup" && !rirUnknown.contains(s.id) { args["rir"] = shownRir(s, e) ?? TASettings.load(core).rirDefault }
        if case .failure(let error) = core.taTry("training.set.update", args) {
            tickError = (error.message, { toggle(s, e, workoutId: workoutId, list: list, settings: settings) })
            return
        }
        tickError = nil
        guard nowDone else { return }
        afterSet(s, e, list: list, settings: settings)
    }

    /// Cosa viene dopo (anche in superserie) e quanto recuperare lo decide il nucleo.
    private func afterSet(_ s: TASetRow, _ e: TAExercise, list: [TAExercise], settings: TASettings) {
        propose(s)
        guard let r = core.perform("training.workout.after_set", ["set_id": s.id]) else { return }
        // Riletti qui: la riga può avere in mano una copia di prima.
        let settings = TASettings.load(core), list = TASessionData.exercises(load.read(core), widen: false)
        if let nextEx = r["next"]["exercise_id"].int { selected = nextEx }
        let rest = r["rest_s"].int ?? e.rest
        // Fatta una serie, la seduta prosegue da qui.
        watching = nil
        runtime.restSet = s.id
        runtime.afterSet(rest: rest, auto: settings.autoRest,
                         body: TASessionData.bare(TASessionData.nextText(list, current: r["next"]["exercise_id"].int, skipping: s.id, named: true)))
    }

    /// Casella in testata: segna tutte le serie da fare; il recupero parte una volta sola.
    private func completeAll(_ e: TAExercise, workoutId: Int, list: [TAExercise], settings: TASettings) {
        guard closeEdit() else { return }
        let open = e.sets.filter { !$0.done }
        if open.isEmpty {
            for s in e.sets { core.perform("training.set.update", ["id": s.id, "done": false]) }
            return
        }
        var last: TASetRow?
        for s in open {
            var args: [String: Any] = ["id": s.id, "done": true]
            if s.rir == nil && s.type != "warmup" && !rirUnknown.contains(s.id) { args["rir"] = shownRir(s, e) ?? settings.rirDefault }
            if case .failure(let error) = core.taTry("training.set.update", args) {
                tickError = (error.message, { completeAll(e, workoutId: workoutId, list: list, settings: settings) })
                return
            }
            last = s
        }
        tickError = nil
        if let last { afterSet(last, e, list: list, settings: settings) }
    }

    private func addSet(_ e: TAExercise, workoutId: Int) {
        core.perform("training.set.add", ["workout_id": workoutId, "exercise_id": e.id])
    }

    /// Anteprima delle serie di riscaldamento: si scrivono solo dopo la conferma.
    private func proposeWarmup(_ e: TAExercise, workoutId: Int) {
        guard let r = core.taWarmup(workoutId, e.id) else { return }
        warmupPlan = (e.id, workoutId, TASessionData.warmupText(r))
    }

    // MARK: Fogli

    @ViewBuilder private func sheetView(_ which: TASessionSheet, current: TAExercise?, workoutId: Int, settings: TASettings, list: [TAExercise]) -> some View {
        switch which {
        case .note:
            if let current { TANoteSheet(exercise: current, workoutId: workoutId) { sheet = nil } }
        case .plates:
            if let current { TAPlatesSheet(exercise: current, settings: settings) { sheet = nil } }
        case .info:
            if let current { TAInfoSheet(exerciseId: current.id) { sheet = nil } }
        case .goals:
            if let current { TAGoalsSheet(exercise: current) { sheet = nil } }
        case .rest:
            TASheetPage(title: "Recupero", onDone: { sheet = nil }) {
                RestDock(idle: current?.rest ?? settings.restDefault, next: TASessionData.nextText(list, current: current?.id)).padding(.top, 12)
            }.presentationDetents([.medium])
        case .rir(let rirSet):
            // La serie si cerca in tutta la seduta, non solo nell'esercizio in vista: il foglio non resta mai vuoto.
            if let e = list.first(where: { $0.sets.contains { $0.id == rirSet } }), let s = e.sets.first(where: { $0.id == rirSet }) {
                TASheetPage(title: String(localized: "Serie \(s.label) · RIR"), onDone: { sheet = nil }) {
                    TARirScale(rir: shownRir(s, e), chosen: true) { setRir($0, s) }.padding(.top, 12)
                    TANote(text: TARir.explain(shownRir(s, e))).padding(.top, 8)
                }.presentationDetents([.height(220), .medium])
            } else {
                TASheetPage(title: "Serie tolta", onDone: { sheet = nil }) { TANote(text: "Questa serie non c’è più nella seduta.").padding(.top, 12) }
                    .presentationDetents([.height(220)])
            }
        case .setType(let s):
            TASetTypeSheet(set: s, close: { sheet = nil }, delete: { sheet = nil; deleteSet(s, list.first { $0.sets.contains { $0.id == s.id } }) })
        case .replace:
            if let current {
                TAReplaceSheet(workoutId: workoutId, current: current, exclude: Set(list.map(\.id)),
                               cancel: { sheet = nil }) { to in selected = to }
            }
        case .order:
            TAOrderSheet(workoutId: workoutId, list: list) { sheet = nil }
        case .superset:
            if let current { TASupersetSheet(workoutId: workoutId, exercise: current, list: list) { sheet = nil } }
        case .menu:
            TAMenuSheet(onClose: { sheet = nil })
                .presentationDetents([.height(560), .large]).presentationDragIndicator(.hidden)
        case .add:
            TAExercisePicker(title: "Aggiungi esercizi", multi: true, exclude: Set(list.map(\.id)), cancel: { sheet = nil }) { ids in
                if !ids.isEmpty, core.perform("training.workout.add_exercises", ["workout_id": workoutId, "exercise_ids": ids, "sets": 3]) != nil { selected = ids.first }
                sheet = nil
            }
        }
    }
}

// MARK: - Recupero nella barra sottile

/// Il recupero e, sotto, la durata della seduta: due righe strette, così a 375 punti ci stanno anche i comandi. Si tocca per aprire «Recupero».
/// Riceve solo numeri: con tutta la seduta dentro, SwiftUI la confronterebbe per intero ogni secondo.
struct TARestPill: View {
    let idle: Int
    let elapsed: Double
    let since: Date
    let paused: Bool
    let done: Int, total: Int
    let action: () -> Void
    @ObservedObject private var runtime = TrainingRuntime.shared
    var body: some View {
        TAThemed { t in
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let running = runtime.restEnd != nil
                let left = running ? runtime.remaining(ctx.date) : idle
                let finished = running && left == 0
                let secs = Int(elapsed + (paused ? 0 : max(0, ctx.date.timeIntervalSince(since))))
                Button(action: action) {
                    VStack(spacing: 0) {
                        TARestFill(idle: idle).frame(width: 72, height: 28)
                        Text(taClock(secs)).taFont(13).foregroundStyle(paused ? t.taTrain : t.sub)
                    }.lineLimit(1).minimumScaleFactor(0.7)
                        .frame(minWidth: 48, minHeight: TAMeasure.tap).contentShape(Rectangle())
                }.buttonStyle(TAPressStyle())
                    .accessibilityLabel(said(running: running, finished: finished, left: left))
                    .accessibilityValue(String(localized: "Durata \(taClock(secs)), \(done) serie fatte di \(total)") + (paused ? L10n.s(" · in pausa") : ""))
                    .accessibilityHint("Apre i comandi del recupero")
            }
        }
    }
    private func said(running: Bool, finished: Bool, left: Int) -> String {
        if finished { return L10n.s("Recupero finito") }
        if runtime.restPaused != nil { return String(localized: "Recupero in pausa, restano \(taClock(left))") }
        return running ? String(localized: "Recupero, restano \(taClock(left))") : String(localized: "Recupero di \(taClock(left)), non avviato")
    }
}

/// Barretta di avanzamento del recupero, nella testata accanto al tempo.
struct TARestLine: View {
    @ObservedObject private var runtime = TrainingRuntime.shared
    var body: some View {
        TAThemed { t in
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let running = runtime.restEnd != nil
                let total = max(runtime.restTotal, 1)
                let left = running ? runtime.remaining(ctx.date) : 0
                let frac = running ? CGFloat(total - left) / CGFloat(total) : 0
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(t.edge.opacity(0.35))
                        Rectangle().fill(t.taTrain).frame(width: g.size.width * frac)
                    }.clipShape(RoundedRectangle(cornerRadius: 3))
                }.animation(.linear(duration: 1), value: frac)
            }
        }.accessibilityHidden(true)
    }
}

// MARK: - Fogli nuovi

/// Superserie con un esercizio qualsiasi della seduta. Chi è già in una superserie porta con sé i suoi compagni.
struct TASupersetSheet: View {
    let workoutId: Int
    let exercise: TAExercise
    let list: [TAExercise]
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    private func mates(_ e: TAExercise) -> [TAExercise] { e.superset == nil ? [e] : list.filter { $0.superset == e.superset } }
    var body: some View {
        let mine = mates(exercise).map(\.id), others = list.filter { !mine.contains($0.id) }
        TASheetPage(title: "Superserie", doneTitle: "Annulla", onDone: close) {
            TANote(text: String(localized: "Scegli con quale esercizio alternare «\(L10n.s(exercise.name))». I due finiscono uno accanto all’altro.")).padding(.top, 12)
            #if os(iOS)
            // Sul Mac «Togli dalla superserie» sta nel menu dell'esercizio.
            if exercise.superset != nil {
                TASecondary(title: "Sciogli la superserie", top: 12) {
                    if core.perform("training.workout.superset", ["workout_id": workoutId, "exercise_ids": [exercise.id]]) != nil { close() }
                }
            }
            #endif
            if others.isEmpty { TANote(text: "Sono già tutti nella stessa superserie.").padding(.top, 8) }
            else {
                TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16)) {
                    TARowList(rows: others.map { o in
                        TARow(title: o.name, small: o.superset.map { String(localized: "Superserie \($0)") } ?? "") {
                            if core.perform("training.workout.superset", ["workout_id": workoutId, "exercise_ids": mine + mates(o).map(\.id)]) != nil { close() }
                        }
                    })
                }
            }
        }.presentationDetents([.medium, .large])
    }
}

/// Obiettivi dell'esercizio: quello del programma e quello di ogni serie.
struct TAGoalsSheet: View {
    let exercise: TAExercise
    let close: () -> Void
    var body: some View {
        TASheetPage(title: String(localized: "Obiettivi · \(L10n.s(exercise.name))"), onDone: close) {
            TAThemed { t in
                TACard(top: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L10n.s(exercise.goal)).taFont(15, .medium)
                        ForEach(exercise.sets) { s in
                            HStack {
                                Text(L10n.s(s.type == "warmup" ? L10n.s("Riscaldamento") : String(localized: "Serie \(s.label)"))).taFont(15)
                                Spacer(minLength: 8)
                                if s.type == "warmup" { Text(L10n.s((s.kg.map { "\(taNum($0)) kg × " } ?? "") + "\(s.reps ?? 0)" + (s.kg == nil ? L10n.s(" rip.") : ""))).taFont(15).foregroundStyle(t.sub) }
                                else {
                                    let o = TASessionData.objective(s, in: exercise)
                                    Text("\(o.line) · RIR \(o.rir)").taFont(15).foregroundStyle(t.sub)
                                }
                            }
                        }
                    }
                }
                TANote(text: "RIR: ripetizioni che ti restano in riserva alla fine della serie. Il peso proposto viene dalla scheda o dall’ultima seduta.").padding(.top, 8)
            }
        }.presentationDetents([.medium, .large])
    }
}

/// Tipo di serie, ognuno spiegato in una riga. Elimina la serie sta in fondo.
struct TASetTypeSheet: View {
    let set: TASetRow
    let close: () -> Void
    let delete: () -> Void
    @EnvironmentObject private var core: CoreStore
    static let options: [(String, String, String)] = [
        ("working", "Serie di lavoro", "Conta nel volume e nella progressione."),
        ("warmup", "Riscaldamento", "Serie leggera per prepararti: non conta nel volume."),
        ("backoff", "Back-off", "Serie di lavoro più leggera dopo la serie principale."),
        ("myo_reps", "Myo-reps", "Stesso peso, mini-serie con pause brevi."),
        ("drop_set", "Drop set", "Subito dopo un’altra serie, con meno peso, per continuare oltre."),
        ("rest_pause", "Rest-pause", "Pause brevi dentro la stessa serie per aggiungere ripetizioni."),
        ("failure", "A cedimento", "Serie portata fino a non riuscire a fare un’altra ripetizione."),
        ("partials", "Parziali", "Ripetizioni a escursione ridotta, di solito a fine serie.")
    ]
    var body: some View {
        TASheetPage(title: String(localized: "Serie \(set.label)"), onDone: close) {
            TAThemed { t in
                TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16)) {
                    VStack(spacing: 0) {
                        ForEach(Array(Self.options.enumerated()), id: \.offset) { i, o in
                            Button {
                                core.perform("training.set.update", ["id": set.id, "set_type": o.0]); close()
                            } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(L10n.s(o.1)).taFont(15, .medium)
                                        Text(L10n.s(o.2)).taFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                    if set.type == o.0 { CraftIcon(name: "check", size: 20).foregroundStyle(t.taTrain) }
                                }.padding(.vertical, 8).frame(minHeight: 56).contentShape(Rectangle())
                            }.buttonStyle(TAPressStyle())
                                .overlay(alignment: .top) { if i > 0 { Rectangle().fill(t.rule).frame(height: 1) } }
                                .accessibilityAddTraits(set.type == o.0 ? .isSelected : [])
                        }
                    }
                }.padding(.top, 12)
                TASecondary(title: "Elimina la serie", top: 12, action: delete)
            }
        }.presentationDetents([.medium, .large])
    }
}

// MARK: - Dock del recupero

struct RestDock: View {
    let idle: Int
    let next: String
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var runtime = TrainingRuntime.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        TAThemed { t in
            let shape = RoundedRectangle(cornerRadius: 26)
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let running = runtime.restEnd != nil
                let left = running ? runtime.remaining(ctx.date) : idle
                let total = running ? max(runtime.restTotal, 1) : max(idle, 1)
                let frac = running ? CGFloat(total - left) / CGFloat(total) : 0
                let finished = running && left == 0
                VStack(spacing: 0) {
                    #if os(iOS)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.s(finished ? L10n.s("Recupero finito") : runtime.restPaused != nil ? L10n.s("In pausa") : L10n.s("Recupero"))).taFont(13).foregroundStyle(finished ? t.taTrain : t.sub)
                        TARestFill(idle: idle, digits: 60, radius: 24, fps: 30).frame(height: 96)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(L10n.s(running ? String(localized: "Restano \(taClock(left)) di \(taClock(total))") : String(localized: "Recupero di \(taClock(total)), non avviato")))
                        Text(L10n.s(running ? next : (TASettings.load(core).autoRest ? L10n.s("Parte da solo quando spunti una serie") : L10n.s("Avvio automatico spento")))).taFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    #else
                    HStack(alignment: .bottom, spacing: 14) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(L10n.s(finished ? L10n.s("Recupero finito") : runtime.restPaused != nil ? L10n.s("In pausa") : L10n.s("Recupero"))).taFont(13).foregroundStyle(finished ? t.taTrain : t.sub)
                            Text(L10n.s(taClock(left))).taFont(36, .semibold).tracking(taTr(36, -0.04))
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            TARestNotch(frac: frac, t: t).frame(height: 22)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(L10n.s(running ? String(localized: "Restano \(taClock(left)) di \(taClock(total))") : String(localized: "Recupero di \(taClock(total)), non avviato")))
                            HStack { Text("0:00"); Spacer(); Text("\(taClock(total)) min") }
                                .taFont(13).foregroundStyle(t.sub).padding(.top, 3)
                            Text(L10n.s(running ? next : (TASettings.load(core).autoRest ? L10n.s("Parte da solo quando spunti una serie") : L10n.s("Avvio automatico spento")))).taFont(13).foregroundStyle(t.sub).lineLimit(1)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    #endif
                    HStack(spacing: 8) {
                        if running && !finished {
                            let held = runtime.restPaused != nil
                            TASecondary(title: held ? "Riprendi" : "Pausa", top: 0, minHeight: 44, size: 15) { if held { runtime.resumeRest() } else { runtime.pauseRest() } }
                            TASecondary(title: "−15 s", top: 0, minHeight: 44, size: 15) { runtime.adjustRest(-15) }
                            TASecondary(title: "+15 s", top: 0, minHeight: 44, size: 15) { runtime.adjustRest(15) }
                            TASecondary(title: "Salta", top: 0, minHeight: 44, size: 15) { runtime.skipRest() }
                        } else {
                            TASecondary(title: "Avvia recupero", top: 0, minHeight: 44, size: 15) {
                                runtime.startRest(total: max(idle, 1), body: TASessionData.bare(next))
                            }
                        }
                    }.padding(.top, 10)
                    if runtime.notificationsDenied {
                        TANote(text: "Notifiche spente nelle impostazioni: il segnale di fine recupero arriva solo con l’app aperta.").padding(.top, 6)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background { if reduceTransparency { shape.fill(t.surface) } else { shape.fill(.regularMaterial) } }
                .overlay(shape.strokeBorder(t.taShine, lineWidth: 1))
                .shadow(color: .black.opacity(t.dark ? 0.28 : 0.15), radius: 8, y: 5)
            }
        }
    }
}

struct TARestNotch: View {
    let frac: CGFloat
    let t: CraftTheme
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .topLeading) {
                Path { p in
                    for i in 0..<12 {
                        let x = w * CGFloat(i) / 12
                        p.move(to: CGPoint(x: x, y: h - 1)); p.addLine(to: CGPoint(x: x, y: h - 7))
                    }
                }.stroke(t.edge, lineWidth: 1)
                Rectangle().fill(t.edge).frame(height: 1).offset(y: h - 1)
                RoundedRectangle(cornerRadius: 3).fill(t.taTrain).frame(width: w * frac, height: 5).offset(y: h - 12)
                Rectangle().fill(t.ink).frame(width: 2, height: h).offset(x: min(w * frac, w - 2))
            }
        }
    }
}

// MARK: - Fogli della seduta

/// Nota dell'esercizio, salvata nella seduta.
struct TANoteSheet: View {
    let exercise: TAExercise
    let workoutId: Int
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var text = ""
    var body: some View {
        TASheetPage(title: String(localized: "Nota · \(L10n.s(exercise.name))"), doneTitle: "Salva", onDone: {
            core.perform("training.exercise.note", ["workout_id": workoutId, "exercise_id": exercise.id, "note": text])
            close()
        }) {
            TAThemed { t in
                TextEditor(text: $text).taFont(17).scrollContentBackground(.hidden).padding(10)
                    .frame(minHeight: 160)
                    .background(RoundedRectangle(cornerRadius: 12).fill(t.surface))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(t.edge, lineWidth: 1))
                    .padding(.top, 12).accessibilityLabel("Nota dell’esercizio")
            }
            TANote(text: "La nota resta nella seduta e compare nello storico.").padding(.top, 8)
        }
        .onAppear { text = exercise.note }
        .presentationDetents([.medium, .large])
    }
}

/// Dischi per lato dal carico della serie e dal bilanciere (calcolo nel nucleo: training.plates).
struct TAPlatesSheet: View {
    let exercise: TAExercise
    let settings: TASettings
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var total = ""
    @State private var bar = ""
    var body: some View {
        let totalKg = taParse(total) ?? 0, barKg = taParse(bar) ?? settings.barKg
        // I dischi che la persona ha scelto nelle impostazioni, come fa la Desk; senza scelta valgono quelli di base.
        let plates = core.get("settings.get", ["key": "training.plates"])["value"].str.split(separator: ",").compactMap { Double($0) }
        let args: [String: Any] = ["total": totalKg, "bar": barKg]
        let r = totalKg > 0 ? core.get("training.plates", plates.isEmpty ? args : args.merging(["available": plates]) { $1 }) : J(nil)
        let per = r["per_side"].array.compactMap(\.double)
        let rest = r["remainder"].double ?? 0
        TASheetPage(title: "Dischi", onDone: close) {
            TANote(text: "Quali dischi mettere da ogni lato del bilanciere per arrivare al carico totale.").padding(.top, 12)
            HStack(spacing: 10) {
                TAInput(title: "Carico totale (kg)", text: $total, prompt: "62,5", numeric: true)
                TAInput(title: "Bilanciere (kg)", text: $bar, prompt: "20", numeric: true)
            }.padding(.top, 8)
            TAThemed { t in
                TACard(top: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Per lato").taFont(13).foregroundStyle(t.sub)
                        if totalKg <= 0 { Text("Scrivi il carico").taFont(17, .semibold) }
                        else if totalKg <= barKg { Text("Solo il bilanciere").taFont(17, .semibold) }
                        else { Text(L10n.s(per.map { taNum($0) }.joined(separator: " + ") + " kg")).taFont(24, .semibold) }
                        if rest > 0 { Text("Restano \(taNum(rest)) kg che i dischi non coprono.").taFont(13).foregroundStyle(t.sub) }
                    }
                }
            }
        }
        .onAppear {
            let kg = exercise.sets.first { !$0.done && $0.type != "warmup" }?.kg ?? exercise.work.first?.kg
            if total.isEmpty, let kg { total = Fmt.typed(kg, digits: 2) }
            if bar.isEmpty { bar = Fmt.typed(settings.barKg, digits: 2) }
        }
        .presentationDetents([.medium])
    }
}

/// Istruzioni dell'esercizio (a un lato: «Info»).
struct TAInfoSheet: View {
    let exerciseId: Int
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        let e = core.get("training.exercises.get", ["id": exerciseId])
        TASheetPage(title: e["name"].str.isEmpty ? L10n.s("Esercizio") : e["name"].str, onDone: close) {
            TAThemed { t in
                TACard(top: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(L10n.kind(e["muscle"].str)) · \(gearName(e["equipment"].str))" + (e["unilateral"].bool ? L10n.s(" · un lato") : "")).taFont(15, .medium)
                        if !e["secondary"].str.isEmpty { Text("Anche: \(L10n.list(e["secondary"].str))").taFont(13).foregroundStyle(t.sub) }
                        Text(L10n.s(e["instructions"].str.isEmpty ? L10n.s("Nessuna istruzione scritta per questo esercizio.") : e["instructions"].str))
                            .taFont(15).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                    }
                }
            }
        }.presentationDetents([.medium])
    }
}

/// Una pillola dei filtri: accesa ha il colore dell'azione, `menu` aggiunge la freccia in giù.
struct TAPill: View {
    let title: String
    var icon: String?
    let on: Bool
    var menu = false
    var body: some View {
        TAThemed { t in
            HStack(spacing: 6) {
                if let icon { CraftIcon(name: icon, size: 16) }
                Text(L10n.s(title)).taFont(15, .medium).lineLimit(1)
                if menu { CraftIcon(name: "down", size: 12) }
            }.foregroundStyle(on ? t.onAction : t.ink).padding(.horizontal, 14).frame(minHeight: TAMeasure.pill)
                .background(Capsule().fill(on ? t.action : t.surface))
                .frame(minHeight: TAMeasure.tap).contentShape(Rectangle())
        }
    }
}

/// I filtri della ricerca nel catalogo, su una riga: attrezzo, lato, la mia palestra. Gli stessi su iPhone e Mac.
struct TAExerciseFilters: View {
    @Binding var gear: String     // "" tutti
    @Binding var side: String     // "" entrambi i tipi, "one" un lato, "two" due lati
    @Binding var onlyGym: Bool
    @EnvironmentObject private var core: CoreStore

    /// Gli argomenti per `training.exercises.list`.
    static func args(gear: String, side: String, onlyGym: Bool) -> [String: Any] {
        var a: [String: Any] = ["only_gym": onlyGym]
        if !gear.isEmpty { a["equipment"] = gear }
        if !side.isEmpty { a["unilateral"] = side == "one" }
        return a
    }
    private var sideName: String { side == "one" ? "Un lato alla volta" : side == "two" ? "Due lati insieme" : "Uno o due lati" }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Attrezzo", selection: $gear) {
                        Text("Tutti gli attrezzi").tag("")
                        ForEach(core.get("training.exercises.facets")["equipment"].array.map(\.str), id: \.self) { Text(L10n.s(gearName($0))).tag($0) }
                    }.pickerStyle(.inline).labelsHidden()
                } label: { TAPill(title: gear.isEmpty ? "Attrezzo" : gearName(gear), on: !gear.isEmpty, menu: true) }
                    .menuStyle(.button).buttonStyle(TAPressStyle()).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Attrezzo").accessibilityValue(gear.isEmpty ? L10n.s("Tutti gli attrezzi") : L10n.s(gearName(gear)))
                Menu {
                    Picker("Lato", selection: $side) {
                        Text("Uno o due lati").tag("")
                        Text("Un lato alla volta").tag("one")
                        Text("Due lati insieme").tag("two")
                    }.pickerStyle(.inline).labelsHidden()
                } label: { TAPill(title: side.isEmpty ? "Lato" : sideName, on: !side.isEmpty, menu: true) }
                    .menuStyle(.button).buttonStyle(TAPressStyle()).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Lato").accessibilityValue(L10n.s(sideName))
                Button { onlyGym.toggle() } label: { TAPill(title: "La mia palestra", on: onlyGym) }
                    .buttonStyle(TAPressStyle()).accessibilityAddTraits(onlyGym ? .isSelected : [])
            }
        }.dynamicTypeSize(...DynamicTypeSize.xxxLarge).scrollClipDisabled()
    }
}

/// Selezione di esercizi dal catalogo (singola o multipla), con ricerca.
struct TAExercisePicker: View {
    let title: String
    let multi: Bool
    let exclude: Set<Int>
    /// L'esercizio da sostituire: prima i più simili, poi il suo muscolo. Senza, l'ordine è alfabetico.
    var like: Int?
    /// Il nome del pulsante che chiude senza scegliere: «Indietro» quando si torna a un'altra pagina dello stesso foglio.
    var cancelTitle = "Annulla"
    let cancel: () -> Void
    let pick: ([Int]) -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var q = ""
    @State private var chosen: [Int] = []
    @State private var gear = ""
    @State private var side = ""      // "" entrambi i tipi, "one" un lato, "two" due lati
    @State private var onlyGym = false
    private var filters: [String: Any] {
        var filters = TAExerciseFilters.args(gear: gear, side: side, onlyGym: onlyGym)
        filters["q"] = q
        if let like { filters["like"] = like }
        return filters
    }

    var body: some View { page(filters) }

    private func page(_ args: [String: Any]) -> some View {
        let all = core.get("training.exercises.list", args).array.filter { !exclude.contains($0["id"].int ?? 0) }
        let list = like != nil ? all : all.sorted { L10n.s($0["name"].str) < L10n.s($1["name"].str) }
        return TASheetPage(title: title, doneTitle: multi ? L10n.s("Aggiungi") : L10n.s(cancelTitle), onDone: { if multi { pick(chosen) } else { cancel() } }) {
            TAInput(title: "", text: $q, prompt: "Cerca un esercizio").padding(.top, 4)
            TAExerciseFilters(gear: $gear, side: $side, onlyGym: $onlyGym).padding(.top, 4)
            TAThemed { t in
                if list.isEmpty {
                    TANote(text: q.isEmpty ? L10n.s("Nessun altro esercizio con questi filtri.") : String(localized: "Nessun esercizio trovato per «\(q)».")).padding(.top, 16)
                } else {
                    TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16)) {
                        LazyVStack(spacing: 0) {     // il catalogo ha oltre mille righe, ognuna con la sua figura
                            ForEach(Array(list.enumerated()), id: \.offset) { i, e in
                                let eid = e["id"].int ?? 0
                                Button {
                                    if multi { if let k = chosen.firstIndex(of: eid) { chosen.remove(at: k) } else { chosen.append(eid) } } else { pick([eid]) }
                                } label: {
                                    HStack(spacing: 11) {
                                        FigureView(exercise: e).frame(width: 40).accessibilityHidden(true)
                                        VStack(alignment: .leading, spacing: 0) {
                                            Text(L10n.s(e["name"].str)).taFont(15, .medium)
                                            Text("\(L10n.kind(e["muscle"].str)) · \(gearName(e["equipment"].str))" + (e["unilateral"].bool ? L10n.s(" · un lato") : "")).taFont(13).foregroundStyle(t.sub)
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                        if multi && chosen.contains(eid) { CraftIcon(name: "check", size: 20).foregroundStyle(t.taTrain) }
                                    }.padding(.vertical, 4).frame(minHeight: TAMeasure.tap).contentShape(Rectangle())
                                }.buttonStyle(TAPressStyle())
                                    .overlay(alignment: .top) { if i > 0 { Rectangle().fill(t.rule).frame(height: 1) } }
                                    .accessibilityAddTraits(chosen.contains(eid) ? .isSelected : [])
                            }
                        }
                    }.padding(.top, 6)
                }
            }
        }
    }
}

/// Cosa fa `propagate` di `set.update`: il nuovo carico passa alle serie di lavoro successive, non fatte, che avevano quello di prima.
let taPropagateNote = "Cambiando i kg cambiano anche le serie dopo, non fatte, che avevano lo stesso carico."


// MARK: - Ordine esercizi (trascinare) e adattamento

/// Banner dell'adattamento proposto/applicato: testo del nucleo, sì esplicito, annulla.
struct TAAdaptBanner: View {
    /// Il motivo lo scrive il nucleo, solo in italiano: nelle altre lingue resta la proposta, senza mescolarle.
    static func message(_ a: J) -> String { L10n.isItalian ? "\(a["reason"].str) \(next(a))" : next(a) }
    /// La sola proposta, senza il motivo: dove non ci sta tutto.
    static func next(_ a: J) -> String {
        // Una voce sola se le serie sono uguali, altrimenti una per serie.
        let each = a["changes"].array.map { c in (load: c["to"]["load_kg"].double.map { "\(taNum($0)) kg × " } ?? "", reps: c["to"]["reps"].int ?? 0) }, all = each.map { "\($0.load)\($0.reps)" }
        return Set(all).count == 1 ? String(localized: "Prossime serie: \(each[0].load)\(each[0].reps) rip.") : String(localized: "Prossime serie: \(all.joined(separator: " · ")) rip.")
    }
    let text: String
    /// Ciò che si legge quando lo spazio non basta per tutto.
    var short: String?
    var stacked = false
    var applyTitle: LocalizedStringKey = "Applica"
    var dismissTitle: LocalizedStringKey = "No"
    let apply: () -> Void
    let dismiss: () -> Void
    var body: some View {
        TAThemed { t in
            (stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))) {
                Text(short ?? text).taFont(14).foregroundStyle(t.ink).accessibilityLabel(text)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                // Dove non ci stanno affiancati, i due pulsanti vanno uno sotto l'altro: la scritta resta intera.
                ViewThatFits(in: .horizontal) { HStack(alignment: .top, spacing: Self.beside) { buttons(t) }; VStack(alignment: .leading, spacing: Self.apart) { buttons(t) } }
            }
            .padding(12).background(RoundedRectangle(cornerRadius: 16).fill(t.surface))
            .accessibilityElement(children: .contain)
        }
    }
    @ViewBuilder private func buttons(_ t: CraftTheme) -> some View {
        Button(action: apply) { label(applyTitle) }.taFont(15, .semibold).foregroundStyle(t.taTrain)
        Button(action: dismiss) { label(dismissTitle, wider: 12) }.taFont(15).foregroundStyle(t.sub)
    }
    #if os(iOS)
    private static let apart: CGFloat = 26, beside: CGFloat = 12
    /// Sul telefono l'area da toccare è di 44 punti, senza allungare il riquadro.
    private func label(_ k: LocalizedStringKey, wider: CGFloat = 0) -> some View {
        Text(k).fixedSize().frame(minHeight: 44).padding(.horizontal, wider).contentShape(Rectangle()).padding(.vertical, -13).padding(.horizontal, -wider)
    }
    #else
    private static let apart: CGFloat = 8, beside: CGFloat = 10
    private func label(_ k: LocalizedStringKey, wider: CGFloat = 0) -> some View { Text(k).fixedSize() }
    #endif
}

/// Riordino a blocchi: una superserie si muove intera e nessuno le finisce in mezzo. Vale per iPhone e Desk.
enum TAOrder {
    typealias Item = (id: Int, superset: String?)

    static func blocks(_ list: [Item]) -> [[Int]] {
        var out: [[Int]] = [], last: String?
        for e in list {
            if let label = e.superset, !label.isEmpty, label == last { out[out.count - 1].append(e.id) } else { out.append([e.id]) }
            last = e.superset
        }
        return out
    }

    /// Un posto prima o dopo: si scavalca il blocco vicino intero. `nil` se è già in fondo.
    static func step(_ list: [Item], _ id: Int, by delta: Int) -> [Int]? {
        var b = blocks(list)
        guard let i = b.firstIndex(where: { $0.contains(id) }), b.indices.contains(i + delta) else { return nil }
        b.swapAt(i, i + delta)
        return b.flatMap { $0 }
    }

    /// Rilascio nello spazio `offset` (0…n, come `onMove`): se cade dentro un'altra superserie si va al suo bordo.
    static func drop(_ list: [Item], _ id: Int, at offset: Int) -> [Int]? {
        let b = blocks(list)
        guard let i = b.firstIndex(where: { $0.contains(id) }) else { return nil }
        var rows = 0, slot = b.count
        for (k, x) in b.enumerated() {
            if offset <= rows { slot = k; break }
            if offset < rows + x.count { slot = k > i ? k + 1 : k; break }
            rows += x.count
        }
        guard slot != i, slot != i + 1 else { return nil }
        var next = b
        let moved = next.remove(at: i)
        next.insert(moved, at: slot > i ? slot - 1 : slot)
        return next.flatMap { $0 }
    }
}

/// Trascinare gli esercizi della seduta: maniglia di sistema (List.onMove), ordine completo
/// scritto nel nucleo solo al rilascio. VoiceOver: azioni «Sposta prima/dopo» su ogni riga.
/// «Annulla» rimette l'ordine di apertura.
struct TAOrderSheet: View {
    let workoutId: Int
    let list: [TAExercise]
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var order: [TAExercise] = []
    @State private var opened: [Int] = []
    @State private var error: String?

    private var items: [TAOrder.Item] { order.map { ($0.id, $0.superset) } }

    var body: some View {
        TASheetPage(title: "Ordine esercizi", doneTitle: "Fatto", scrolls: false, onDone: close) {
            TAThemed { t in
                VStack(alignment: .leading, spacing: 8) {
                    Text("Trascina dalla maniglia per cambiare l'ordine. Una superserie si sposta come blocco.")
                        .taFont(14).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                    if let error { TANote(text: error) }
                    if order.map(\.id) != opened {
                        Button("Annulla: torna all'ordine di prima") { commit(opened) }
                            .taFont(15, .medium).foregroundStyle(t.taTrain).frame(minHeight: TAMeasure.tap)
                    }
                    List {
                        ForEach(order) { e in
                            HStack(spacing: 10) {
                                Text(L10n.s(e.name)).taFont(16)
                                if let ss = e.superset { Text("Superserie \(ss)").taFont(13).foregroundStyle(t.sub) }
                                Spacer()
                                if e.doneCount > 0 { Text("\(e.doneCount) fatte").taFont(13).foregroundStyle(t.sub) }
                            }
                            .frame(minHeight: TAMeasure.tap)
                            .accessibilityElement(children: .combine)
                            .accessibilityActions {
                                Button("Sposta prima") { commit(TAOrder.step(items, e.id, by: -1)) }
                                Button("Sposta dopo") { commit(TAOrder.step(items, e.id, by: 1)) }
                            }
                            .listRowBackground(Color.clear)
                        }
                        .onMove { from, to in
                            guard let f = from.first else { return }
                            commit(TAOrder.drop(items, order[f].id, at: to))
                        }
                    }
                    .listStyle(.plain).scrollContentBackground(.hidden)
                    #if os(iOS)
                    .environment(\.editMode, .constant(.active))
                    #endif
                }
                .padding(.top, 8)
            }
            .onAppear { if order.isEmpty { order = list; opened = list.map(\.id) } }
            .sensoryFeedback(.impact(weight: .light), trigger: order.map(\.id))
        }
    }

    private func commit(_ ids: [Int]?) {
        guard let ids else { return }
        switch core.taTry("training.workout.reorder_exercises", ["workout_id": workoutId, "exercise_ids": ids]) {
        case .success:
            order = ids.compactMap { id in order.first { $0.id == id } }; error = nil
        case .failure(let failure):
            error = failure.message
        }
    }
}
