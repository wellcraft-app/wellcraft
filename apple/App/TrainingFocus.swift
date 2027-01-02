import SwiftUI
#if os(iOS)
import UIKit
#endif

// Vista concentrata della seduta: una serie alla volta, comandi grandi, schermo che resta acceso.

/// Impedisce allo schermo di spegnersi finché la vista è visibile.
struct TAKeepAwake: ViewModifier {
    #if os(macOS)
    @State private var token: NSObjectProtocol?
    #endif
    func body(content: Content) -> some View {
        content
            .onAppear {
                #if os(iOS)
                UIApplication.shared.isIdleTimerDisabled = true
                #else
                token = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled], reason: "Seduta in vista concentrata")
                #endif
            }
            .onDisappear {
                #if os(iOS)
                UIApplication.shared.isIdleTimerDisabled = false
                #else
                if let token { ProcessInfo.processInfo.endActivity(token) }
                token = nil
                #endif
            }
    }
}

/// Quale serie mostra la vista concentrata e che cosa scrivono i suoi comandi.
enum TAFocusStep {
    static func shown(_ e: TAExercise?) -> TASetRow? { e?.sets.first { !$0.done } }
    static func weight(_ s: TASetRow, _ e: TAExercise, by steps: Double) -> [String: Any] {
        ["id": s.id, "load_kg": max(0, (s.kg ?? e.suggestedKg ?? 0) + steps * 2.5), "propagate": true]
    }
    static func reps(_ s: TASetRow, by steps: Double) -> [String: Any] { ["id": s.id, "reps": max(0, (s.reps ?? 0) + Int(steps))] }
    /// La serie appena fatta: quella ricordata dal recupero, altrimenti l'ultima fatta dell'esercizio in vista.
    static func last(_ list: [TAExercise], id: Int?, in e: TAExercise?) -> (set: TASetRow, exercise: TAExercise)? {
        for x in list { if let s = x.sets.first(where: { $0.id == id && $0.done }) { return (s, x) } }
        return e.flatMap { e in e.work.last(where: \.done).map { ($0, e) } }
    }
    /// «40 kg × 12 rip. · 2 in riserva»; senza carico, solo le ripetizioni.
    static func amounts(kg: Double?, reps: Int?, rir: Int?) -> String {
        let load = kg.flatMap { $0 > 0 ? "\(taNum($0)) kg × " : nil } ?? ""
        return load + String(localized: "\(reps ?? 0) rip.") + (rir.map { " · " + String(localized: "\(TARir.label($0)) in riserva") } ?? "")
    }
    /// La stessa serie della volta scorsa, solo se c'è.
    static func before(_ s: TASetRow) -> String? { s.prevReps.map { amounts(kg: s.prevKg, reps: $0, rir: s.prevRir) } }
}

/// Quale esercizio si guarda a schermo intero. Guardare non scrive niente: la seduta resta dov'era finché non si fa una serie.
struct TAFocusLook: Equatable {
    /// La posizione di quello che si vede; nessuna quando la seduta è completa e non se ne sta guardando uno.
    let index: Int?
    let count: Int
    let previous: Int?, next: Int?
    /// Se ne guarda uno che non è quello in corso.
    let away: Bool

    /// L'esercizio in corso: se le sue serie sono finite, il primo che ne ha ancora.
    static func base(_ list: [TAExercise], _ current: TAExercise?) -> TAExercise? { current?.hasOpen == true ? current : list.first(where: \.hasOpen) ?? current }

    /// `watching` può non esserci più, tolto da qui o da un altro dispositivo: si torna a quello in corso.
    init(_ list: [TAExercise], current: TAExercise?, watching: Int?) {
        let now = Self.base(list, current), seen = list.firstIndex { $0.place == watching }
        let at = seen ?? (list.contains(where: \.hasOpen) ? list.firstIndex { $0.place == now?.place } : nil)
        index = at; count = list.count; away = seen != nil && list[seen!].place != now?.place || seen != nil && !list.contains(where: \.hasOpen)
        previous = at.map { $0 > 0 ? list[$0 - 1].place : nil } ?? list.last?.place
        next = at.flatMap { $0 + 1 < list.count ? list[$0 + 1].place : nil }
    }
    /// Che cosa ricordare andando a `id`: tornati a quello in corso, niente, così si ritrova il suo recupero.
    static func go(_ id: Int, _ list: [TAExercise], current: TAExercise?) -> Int? { list.contains(where: \.hasOpen) && base(list, current)?.place == id ? nil : id }
}

/// Le proposte dell'adattamento dinamico, una per esercizio. Una fonte sola per la seduta e per lo schermo intero: si applicano solo col sì e si annullano col loro inverso.
@MainActor struct TAAdapts {
    struct One { let set: Int, text: String, short: String, changes: [[String: Any]]; var applied = false }
    private var all: [Int: One] = [:]
    /// L'esercizio dell'ultima serie fatta o corretta: la seduta mostra quella.
    private(set) var latest: Int?
    subscript(_ exercise: Int?) -> One? { exercise.flatMap { all[$0] } }

    /// Parte da una serie fatta, o appena se ne scrive la riserva.
    mutating func propose(_ core: CoreStore, _ s: TASetRow) {
        guard let e = Self.exercise(core, s.id) else { return }
        latest = e; all[e] = s.type == "working" ? Self.make(core, s.id) : nil
    }
    /// Cambiato un numero, la proposta si rifà: dalla serie stessa se se ne conosce la riserva, da quella di partenza se è una di quelle che toccherebbe.
    mutating func changed(_ core: CoreStore, _ s: TASetRow) {
        if s.rir != nil { return propose(core, s) }
        guard let e = Self.exercise(core, s.id), let p = all[e] else { return }
        if p.set == s.id { all[e] = nil } else if !p.applied, p.changes.contains(where: { J($0)["set_id"].int == s.id }) { all[e] = Self.make(core, p.set) }
    }
    mutating func forget(set: Int) { all = all.filter { $0.value.set != set } }
    mutating func close(_ e: Int) { all[e] = nil }
    mutating func apply(_ core: CoreStore, _ e: Int) {
        guard let p = all[e], let r = core.perform("training.progression.adapt_apply", ["changes": p.changes]) else { return }
        // Se intanto quelle serie sono cambiate altrove non si è adattato niente, e non si dice il contrario.
        if r["applied"].int == 0 { all[e] = nil } else { all[e]?.applied = true }
    }
    mutating func undo(_ core: CoreStore, _ e: Int) {
        guard let p = all[e], core.perform("training.progression.adapt_undo", ["changes": p.changes]) != nil else { return }
        all[e] = nil
    }
    private static func exercise(_ core: CoreStore, _ set: Int) -> Int? {
        core.get("training.workout.active")["exercises"].array.first { $0["sets"].array.contains { $0["id"].int == set } }?["exercise_id"].int
    }
    /// Solo quando cambia il carico: una proposta a ogni serie sarebbe rumore.
    private static func make(_ core: CoreStore, _ set: Int) -> One? {
        // Lo stesso esercizio due volte nella seduta: il nucleo non lo adatta ancora. Niente proposta, e niente errore a ogni serie.
        let all = core.get("training.workout.active")["exercises"].array, mine = exercise(core, set)
        guard all.filter({ $0["exercise_id"].int == mine }).count < 2 else { return nil }
        guard let a = core.perform("training.progression.adapt", ["set_id": set, "preview": true]),
              ["increase", "decrease"].contains(a["action"].str), !a["changes"].array.isEmpty else { return nil }
        return One(set: set, text: TAAdaptBanner.message(a), short: TAAdaptBanner.next(a), changes: a["changes"].array.map(\.dict))
    }
}

/// La proposta di un esercizio con i suoi comandi.
struct TAAdaptSlot: View {
    let exercise: Int?
    /// In colonna, dove lo spazio è stretto e alto.
    var stacked = false
    /// Solo la proposta, senza il motivo.
    var short = false
    @Binding var adapts: TAAdapts
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        if let e = exercise, let p = adapts[e] {
            if p.applied { TAAdaptBanner(text: L10n.s("Serie successive adattate."), stacked: stacked, applyTitle: "undo.action", dismissTitle: "Chiudi", apply: { adapts.undo(core, e) }, dismiss: { adapts.close(e) }) }
            else { TAAdaptBanner(text: p.text, short: short ? p.short : nil, stacked: stacked, apply: { adapts.apply(core, e) }, dismiss: { adapts.close(e) }) }
        }
    }
}

/// Le due frecce in alto, accanto alla X: ferme, così si preme più volte nello stesso punto.
struct TAFocusArrows: View {
    let look: TAFocusLook
    let go: (Int) -> Void
    var body: some View {
        if look.count > 1 {
            TAThemed { t in
                HStack(spacing: 0) {
                    arrow("left", "Esercizio precedente", look.previous, t)
                    arrow("right", "Esercizio successivo", look.next, t)
                }
                .background(Capsule().fill(t.surface).shadow(color: t.taShadowColor, radius: t.taShadowRadius, y: 3))
            }
        }
    }
    private func arrow(_ icon: String, _ label: String, _ to: Int?, _ t: CraftTheme) -> some View {
        Button { if let to { go(to) } } label: {
            CraftIcon(name: icon, size: 19).foregroundStyle(t.ink).frame(width: 46, height: 44).contentShape(Rectangle())
        }.buttonStyle(TAPressStyle()).disabled(to == nil).accessibilityLabel(L10n.s(label))
            .accessibilityValue(look.index.map { String(localized: "Esercizio \($0 + 1) di \(look.count)") } ?? L10n.s("Seduta completa"))
    }
}

/// Le serie di un esercizio finito, com'è andata.
struct TAFocusDone: View {
    let exercise: TAExercise
    var body: some View {
        TAThemed { t in
            TACard(padding: EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16), top: 0) {
                VStack(spacing: 0) {
                    ForEach(exercise.sets) { s in
                        if s.id != exercise.sets.first?.id { Rectangle().fill(t.rule).frame(height: 1).accessibilityHidden(true) }
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(s.type == "warmup" ? L10n.s("Riscaldamento") : String(localized: "Serie \(s.label)")).foregroundStyle(t.sub)
                            Spacer(minLength: 0)
                            Text(TAFocusStep.amounts(kg: s.kg, reps: s.reps, rir: s.type == "warmup" ? nil : s.rir)).multilineTextAlignment(.trailing)
                        }.taFont(15).fixedSize(horizontal: false, vertical: true).frame(minHeight: 40).accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

/// La vista concentrata del Mac. Sul telefono c'è `TAFocusPhone`.
struct TAFocusView: View {
    /// Quello che si guarda.
    let exercise: TAExercise?
    let look: TAFocusLook
    let go: (Int) -> Void
    let back: () -> Void
    @Binding var adapts: TAAdapts
    let change: (TASetRow, [String: Any]) -> Void
    let rest: Int
    let next: String
    /// La riserva che si vede nella seduta, prevista o scritta: con «Serie fatta» si registra questa.
    let rir: (TASetRow, TAExercise) -> Int?
    let setRir: (Int, TASetRow) -> Void
    let done: (TASetRow, TAExercise) -> Void
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore

    /// Ci sono ancora serie da fare, in questo esercizio o in un altro.
    var list = true
    var errorMessage: String?
    var retry: () -> Void = {}
    /// C'è posto per la proposta a destra dei comandi.
    @State private var wide = true
    var body: some View {
        desk
    }

    private var desk: some View {
        TAThemed { t in
            VStack(spacing: 0) {
                HStack {
                    Text("Vista concentrata").taFont(13).foregroundStyle(t.sub)
                    Spacer()
                    TAFocusArrows(look: look, go: go).padding(.trailing, 8)
                    TAPlainButton(item: TANavButton(icon: "x", label: "Esci dalla vista concentrata", action: close))
                }.padding(.horizontal, 14).frame(minHeight: 52)
                .background {
                    // I tasti freccia fanno come le frecce: qui non c'è nessun campo in cui scrivere.
                    ForEach([(KeyEquivalent.leftArrow, look.previous), (.rightArrow, look.next)], id: \.0.character) { k, to in
                        Button("") { if let to { go(to) } }.keyboardShortcut(k, modifiers: []).disabled(to == nil).opacity(0).accessibilityHidden(true)
                    }
                }
                ZStack {
                    center(t).id(look.index == nil ? -1 : exercise?.place ?? -1).transition(.opacity)
                }.frame(maxHeight: .infinity).animation(DeskMotion.swap, value: look.index == nil ? -1 : exercise?.place ?? -1)
                if let errorMessage {
                    TAInlineError(title: "La serie non è stata salvata", message: errorMessage, retry: retry)
                        .padding(.horizontal, 8).padding(.bottom, 8).frame(maxWidth: 620)
                }
                RestDock(idle: rest, next: next).padding(.horizontal, 8).padding(.bottom, 17).frame(maxWidth: 620)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(t.background.ignoresSafeArea())
            .foregroundStyle(t.ink).monospacedDigit()
        }
        .modifier(TAKeepAwake())
    }

    private func center(_ t: CraftTheme) -> some View {
            VStack(spacing: 0) {
                Color.clear
                if look.index != nil, let e = exercise, let s = TAFocusStep.shown(e) {
                    // Dove a lato non c'è posto la proposta va sotto «Serie fatta»; se non ci sta in altezza si scorre.
                    Group {
                        if wide || adapts[e.id] == nil { controls(s, e, t) }
                        else { ViewThatFits(in: .vertical) { controls(s, e, t); ScrollView { controls(s, e, t) } } }
                    }.layoutPriority(1)
                } else if look.index != nil, let e = exercise {
                    VStack(spacing: 6) {
                        Text(L10n.s(e.name)).taFont(28, .semibold).multilineTextAlignment(.center)
                        Text("Tutte le serie fatte").taFont(17).foregroundStyle(t.sub)
                        ViewThatFits(in: .vertical) { TAFocusDone(exercise: e); ScrollView { TAFocusDone(exercise: e) } }.padding(.top, 14)
                        if list { TAPrimary(title: "Torna all’esercizio in corso", top: 14, action: back) } else { TAPrimary(title: "Torna alla seduta", top: 14, action: close) }
                        if !wide { TAAdaptSlot(exercise: e.id, adapts: $adapts).padding(.top, 4) }
                    }.padding(.horizontal, 20).frame(maxWidth: 520).layoutPriority(1)
                } else {
                    VStack(spacing: 8) {
                        Text("Seduta completa").taFont(28, .semibold)
                        TAPrimary(title: "Torna alla seduta", top: 12, action: close)
                    }.padding(.horizontal, 20).frame(maxWidth: 520)
                }
                Color.clear
            }
            // La proposta sta a destra dei comandi: il recupero non la copre, neanche nella finestra più piccola, e «Serie fatta» non si sposta.
            .overlay {
                GeometryReader { g in
                    let free = Self.side(g.size.width)
                    if look.index != nil, free > 100 {
                        TAAdaptSlot(exercise: exercise?.id, stacked: true, adapts: $adapts).frame(width: min(free, 280)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            .padding(.leading, g.size.width / 2 + 256)
                    }
                }
            }
            .onGeometryChange(for: Bool.self) { Self.side($0.size.width) > 100 } action: { wide = $0 }
    }
    nonisolated private static func side(_ width: CGFloat) -> CGFloat { (width - 480) / 2 - 28 }

    private func controls(_ s: TASetRow, _ e: TAExercise, _ t: CraftTheme) -> some View {
        VStack(spacing: 6) {
            Text(L10n.s(e.name)).taFont(28, .semibold).multilineTextAlignment(.center)
            Text(L10n.s((s.type == "warmup" ? L10n.s("Riscaldamento") : String(localized: "Serie \(s.label) di \(e.work.count)")) + (e.superset.map { String(localized: " · superserie \($0)") } ?? "")))
                .taFont(17).foregroundStyle(t.sub)
            stepper(value: s.kg.map { "\(taNum($0)) kg" } ?? L10n.s("Peso"), less: "−2,5", more: "+2,5", t) { d in
                change(s, TAFocusStep.weight(s, e, by: d))
            }.padding(.top, 14)
            Text(L10n.s(taPropagateNote)).taFont(13).foregroundStyle(t.sub).multilineTextAlignment(.center).minimumScaleFactor(0.85)
            stepper(value: String(localized: "\(s.reps ?? 0) rip."), less: "−1", more: "+1", t) { d in
                change(s, TAFocusStep.reps(s, by: d))
            }
            if s.type != "warmup" {
                HStack(spacing: 10) {
                    Text(L10n.s("In riserva")).taFont(13).foregroundStyle(t.sub).fixedSize()
                    TARirChips(rir: rir(s, e)) { setRir($0, s) }
                }.padding(.top, 10)
            }
            TAPrimary(title: "Serie fatta", top: 14) { done(s, e) }
            if !wide { TAAdaptSlot(exercise: e.id, adapts: $adapts).padding(.top, 4) }
        }.padding(.horizontal, 20).frame(maxWidth: 520)
    }

    private func stepper(value: String, less: String, more: String, said: String? = nil, _ t: CraftTheme, change: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 12) {
            TASecondary(title: less, top: 0, minHeight: 56, size: 17) { change(-1) }.frame(width: 80).accessibilityLabel(said.map { String(localized: "Meno, \(L10n.s($0))") } ?? L10n.s(less))
            Text(L10n.s(value)).taFont(40, .semibold).lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity)
            TASecondary(title: more, top: 0, minHeight: 56, size: 17) { change(1) }.frame(width: 80).accessibilityLabel(said.map { String(localized: "Più, \(L10n.s($0))") } ?? L10n.s(more))
        }
    }
}
