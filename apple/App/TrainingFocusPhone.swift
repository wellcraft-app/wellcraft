#if os(iOS)
import SwiftUI

/// Vista concentrata sul telefono: la figura che si muove, peso, ripetizioni e riserva insieme; durante il recupero il tempo a tutto schermo.
struct TAFocusPhone: View {
    /// Quello che si guarda: di solito è quello in corso.
    let exercise: TAExercise?
    let look: TAFocusLook
    let go: (Int) -> Void
    let back: () -> Void
    @Binding var adapts: TAAdapts
    /// Scrive un numero di una serie e rifà la sua proposta.
    let change: (TASetRow, [String: Any]) -> Void
    let list: [TAExercise]
    let idle: Int
    let actions: [TAAction]
    let rir: (TASetRow, TAExercise) -> Int?
    let setRir: (Int, TASetRow) -> Void
    let done: (TASetRow, TAExercise) -> Void
    let close: () -> Void
    var errorMessage: String?
    var retry: () -> Void = {}
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var runtime = TrainingRuntime.shared
    @Environment(\.dynamicTypeSize) private var type
    @State private var open = false
    /// L'angolo scelto per ogni esercizio, finché si resta qui.
    @State private var angles: [Int: String] = [:]
    /// La spiegazione sui kg si legge una volta sola: chi l'ha già vista non la ritrova.
    @State private var explain = !UserDefaults.standard.bool(forKey: Self.seenKey)
    static let seenKey = "seduta.concentrata.kg.letto"

    var body: some View {
        let s = look.index == nil ? nil : TAFocusStep.shown(exercise), last = TAFocusStep.last(list, id: runtime.restSet, in: exercise)
        let counting = runtime.restEnd != nil && runtime.remaining() > 0, resting = s != nil && counting && !look.away
        let page = look.index == nil ? -1 : exercise?.place ?? -1
        TAThemed { t in
            VStack(spacing: 0) {
                segments(t).padding(.top, 6)
                // Cambiando esercizio si dissolve solo questo: la barra, le frecce, la X e i comandi sotto restano fermi.
                ZStack(alignment: .topTrailing) {
                  VStack(spacing: 0) {
                    header(s, last, resting, t)
                    if counting, look.away { small(t).padding(.top, 8) }
                    Group {
                    if open { ScrollView { TAActionPills(actions: actions, open: true, upward: true, toggle: flip) }.scrollBounceBehavior(.basedOnSize) }
                    else {
                        // Prima si restringe la figura; poi va via la nota sui kg, che si legge intera o non c'è; poi il motivo della proposta; poi figura e recupero si stringono ancora. Se non basta il centro scorre, e i comandi sotto restano fermi.
                        ViewThatFits(in: .vertical) {
                            if explain { middle(s, last, resting, .all, t) }
                            middle(s, last, resting, .noNote, t)
                            middle(s, last, resting, .brief, t)
                            middle(s, last, resting, .tight, t)
                            ScrollView { middle(s, last, resting, .tight, t) }
                        }
                    }
                    }.padding(.vertical, 10).frame(maxHeight: .infinity)
                  }.id(page).transition(.opacity)
                  HStack(spacing: 16) {
                      TAFocusArrows(look: look, go: go)
                      TAPlainButton(item: TANavButton(icon: "x", label: "Esci dalla vista concentrata", action: close))
                  }
                }.padding(.top, 10).animation(DeskMotion.swap, value: page)
                if let errorMessage { TAInlineError(title: "La serie non è stata salvata", message: errorMessage, retry: retry).padding(.bottom, 10) }
                if let s, let e = exercise {
                    if resting { TAPrimary(title: "Inizia ora", top: 0) { runtime.skipRest() } } else { TAPrimary(title: "Serie fatta", top: 0) { done(s, e) } }
                } else if look.index != nil, list.contains(where: \.hasOpen) { TAPrimary(title: "Torna all’esercizio in corso", top: 0, action: back) }
                else { TAPrimary(title: "Torna alla seduta", top: 0, action: close) }
                if !open, exercise != nil { TAActionPills(actions: actions, open: false, upward: true, toggle: flip).padding(.top, 10) }
            }
            .animation(DeskMotion.swap, value: resting)
            .padding(.horizontal, TAMeasure.margin).padding(.bottom, 8).frame(maxWidth: 620).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(t.background.ignoresSafeArea())
            .foregroundStyle(t.ink).monospacedDigit()
        }
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal).accessibilityAction(.escape, close)
        .modifier(TAKeepAwake())
    }

    /// Quanto spazio c'è al centro, dal più largo al più stretto.
    private enum Room: Int, Comparable { case all, noNote, brief, tight; static func < (a: Room, b: Room) -> Bool { a.rawValue < b.rawValue } }

    private func flip() { withAnimation(DeskMotion.swap) { open.toggle() } }

    // MARK: In alto

    private func segments(_ t: CraftTheme) -> some View {
        HStack(spacing: 4) {
            // Il colore dice se è finito, lo spessore quale si guarda: così si vedono tutti e due.
            ForEach(list, id: \.place) { e in
                let seen = look.index != nil && e.place == exercise?.place
                Capsule().fill(e.hasOpen ? (seen ? t.ink : t.edge.opacity(0.5)) : t.taTrain.opacity(seen ? 1 : 0.6)).frame(height: seen ? 8 : 4)
            }
        }.frame(height: 8).accessibilityHidden(true)
    }

    private func header(_ s: TASetRow?, _ last: (set: TASetRow, exercise: TAExercise)?, _ resting: Bool, _ t: CraftTheme) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s(look.index == nil ? "Seduta completa" : exercise?.name ?? "")).taFont(28, .semibold).tracking(taTr(28, -0.032)).lineLimit(type > .large ? 4 : 3).minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                if look.index != nil, s == nil { Text(L10n.s("Tutte le serie fatte")).taFont(16).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
                if let s, let e = exercise { Text(resting ? after(last) : position(s, e)).taFont(16).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            // Il posto delle frecce e della X, che stanno sopra e non si dissolvono.
            .padding(.trailing, look.count > 1 ? 164 : 56)
    }

    /// Il recupero mentre si guarda un altro esercizio: continua, e un tocco ci riporta.
    private func small(_ t: CraftTheme) -> some View {
        Button(action: back) {
            HStack(spacing: 8) {
                CraftIcon(name: "timer", size: 18)
                Text(L10n.s(runtime.restPaused == nil ? "Recupero" : "In pausa")).foregroundStyle(t.sub)
                TimelineView(.periodic(from: .now, by: 1)) { c in Text(verbatim: taClock(runtime.remaining(c.date))).taFont(17, .semibold) }
            }.taFont(15).padding(.horizontal, 14).frame(minHeight: 44).background(Capsule().fill(t.surface)).contentShape(Capsule())
        }.buttonStyle(TAPressStyle()).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(String(localized: "Recupero, restano \(taClock(runtime.remaining()))")).accessibilityHint(L10n.s("Torna al recupero"))
    }

    private func position(_ s: TASetRow, _ e: TAExercise) -> String {
        (s.type == "warmup" ? L10n.s("Riscaldamento") : String(localized: "Serie \(s.label) di \(e.work.count)")) + (e.superset.map { String(localized: " · superserie \($0)") } ?? "")
            + (runtime.restEnd != nil && runtime.remaining() == 0 ? " · " + L10n.s("Recupero finito") : "")
    }

    private func after(_ last: (set: TASetRow, exercise: TAExercise)?) -> String {
        let what: String
        if let last, last.exercise.place == exercise?.place { what = last.set.type == "warmup" ? L10n.s("Recupero dopo il riscaldamento") : String(localized: "Recupero dopo la serie \(last.set.label)") }
        else { what = L10n.s("Recupero") }
        return what + (runtime.restPaused == nil ? "" : L10n.s(" · in pausa"))
    }

    // MARK: Al centro

    @ViewBuilder private func middle(_ s: TASetRow?, _ last: (set: TASetRow, exercise: TAExercise)?, _ resting: Bool, _ room: Room, _ t: CraftTheme) -> some View {
        if let s, let e = exercise {
            if resting { pause(s, e, last, room, t).transition(.opacity) } else { step(s, e, room, t).transition(.opacity) }
        } else if look.index != nil, let e = exercise {
            VStack(spacing: 10) { figure(e, t); TAAdaptSlot(exercise: e.id, short: room >= .brief, adapts: $adapts); TAFocusDone(exercise: e) }
        } else { VStack(spacing: 10) { reserve(last, t); TAAdaptSlot(exercise: last?.exercise.id, short: room >= .brief, adapts: $adapts); Spacer(minLength: 0) } }
    }

    private func step(_ s: TASetRow, _ e: TAExercise, _ room: Room, _ t: CraftTheme) -> some View {
        let row = core.get("training.exercises.get", ["id": e.id]), free = row["equipment"].str == "Corpo libero", kg = s.kg ?? 0
        return VStack(alignment: .leading, spacing: 0) {
            figure(e, t, room == .tight ? 80 : 116).padding(.bottom, 10)
            TACard(padding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16), top: 0) {
                VStack(spacing: 12) {
                    HStack(alignment: .top, spacing: 16) {
                        amount(e.unilateral ? "Peso per lato" : "Peso", kg > 0 || (s.kg != nil && !free) ? "\(taNum(kg)) kg" : free ? L10n.s("Corpo libero") : "–", "−2,5", "+2,5",
                               said: "Peso", floor: (s.kg ?? e.suggestedKg ?? 0) <= 0, t) { change(s, TAFocusStep.weight(s, e, by: $0)) }
                        amount(e.unilateral ? "Ripetizioni per lato" : "Ripetizioni", "\(s.reps ?? 0)", "−1", "+1",
                               said: "Ripetizioni", floor: (s.reps ?? 0) <= 0, t) { change(s, TAFocusStep.reps(s, by: $0)) }
                    }
                    if s.type != "warmup" {
                        Rectangle().fill(t.rule).frame(height: 1).accessibilityHidden(true)
                        let lay = type >= .xLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))
                        lay {
                            Text(L10n.s("In riserva")).taFont(13).foregroundStyle(t.sub).fixedSize()
                            TARirChips(rir: rir(s, e)) { setRir($0, s) }
                        }
                    }
                }
            }
            if adapts[e.id] != nil { TAAdaptSlot(exercise: e.id, short: room >= .brief, adapts: $adapts).padding(.top, 10) }
            else if let was = TAFocusStep.before(s) {
                (Text(L10n.s("Volta scorsa")).foregroundStyle(t.sub) + Text(verbatim: " " + was)).taFont(15).fixedSize(horizontal: false, vertical: true).padding(.top, 10).padding(.horizontal, 2)
            }
            if room == .all {
                Text(L10n.s(taPropagateNote)).taFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 6).padding(.horizontal, 2)
                    .onAppear { if CraftLaunch.remembers { UserDefaults.standard.set(true, forKey: Self.seenKey) } }
            }
            // Con l'avvio automatico spento il recupero si comincia da qui.
            if !TASettings.load(core).autoRest {
                TASecondary(title: "Avvia recupero", top: 8, minHeight: 44, size: 15) { runtime.startRest(total: max(idle, 1), body: TASessionData.describe(s, in: e)) }
            }
        }
    }

    private func amount(_ title: String, _ value: String, _ less: String, _ more: String, said: String, floor: Bool, _ t: CraftTheme, change: @escaping (Double) -> Void) -> some View {
        VStack(spacing: 4) {
            Text(L10n.s(title)).taFont(13).foregroundStyle(t.sub).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
            Text(verbatim: value).taFont(34, .semibold).tracking(taTr(34, -0.03)).lineLimit(1).minimumScaleFactor(0.45).frame(height: 44)
            HStack(spacing: 8) {
                TASecondary(title: less, top: 0, minHeight: 48) { change(-1) }.disabled(floor).accessibilityLabel(String(localized: "Meno, \(L10n.s(said))"))
                TASecondary(title: more, top: 0, minHeight: 48) { change(1) }.accessibilityLabel(String(localized: "Più, \(L10n.s(said))"))
            }
        }.frame(maxWidth: .infinity)
    }

    /// La figura, e sotto la fila delle sue viste larga quanto la scheda: niente scritte sopra la figura.
    private func figure(_ e: TAExercise, _ t: CraftTheme, _ low: CGFloat = 116) -> some View {
        let row = core.get("training.exercises.get", ["id": e.id])
        let views = FigureStore.shared.figure(named: row["name"].str).map { FigureStore.shared.views($0) } ?? []
        return VStack(spacing: 4) {
            FigureView(exercise: row, animated: true, view: angles[e.id]).frame(maxWidth: .infinity, minHeight: low, idealHeight: low, maxHeight: .infinity)
            FigureAnglePick(views: views, view: Binding { angles[e.id] } set: { angles[e.id] = $0 })
        }
    }

    // MARK: Il recupero

    private func pause(_ s: TASetRow, _ e: TAExercise, _ last: (set: TASetRow, exercise: TAExercise)?, _ room: Room, _ t: CraftTheme) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 16) {
                FigureView(exercise: core.get("training.exercises.get", ["id": e.id])).frame(maxWidth: 205)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s("Poi")).taFont(13).foregroundStyle(t.sub)
                    Text(s.type == "warmup" ? L10n.s("Riscaldamento") : String(localized: "Serie \(s.label) di \(e.work.count)")).taFont(20, .semibold).tracking(taTr(20, -0.032))
                    Text(TAFocusStep.amounts(kg: s.kg, reps: s.reps, rir: rir(s, e))).taFont(15).foregroundStyle(t.sub)
                }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
            }.frame(minHeight: 96, idealHeight: 96, maxHeight: .infinity)
            let held = runtime.restPaused != nil
            Button { if held { runtime.resumeRest() } else { runtime.pauseRest() } } label: {
                TARestFill(idle: idle, digits: room == .tight ? 76 : 104, radius: room == .tight ? 28 : 36, fps: 30, corner: true).frame(minHeight: room == .tight ? 82 : 112, idealHeight: room == .tight ? 82 : 112, maxHeight: 148)
            }.buttonStyle(TAPressStyle())
                .accessibilityLabel(held ? String(localized: "Recupero in pausa, restano \(taClock(runtime.remaining()))") : String(localized: "Recupero, restano \(taClock(runtime.remaining()))"))
                .accessibilityHint(L10n.s(held ? "Riprendi il recupero" : "Metti in pausa il recupero"))
            reserve(last, t)
            TAAdaptSlot(exercise: last?.exercise.id, short: room >= .brief, adapts: $adapts)
            HStack(spacing: 10) {
                TASecondary(title: "−15 s", top: 0, minHeight: 48) { runtime.adjustRest(-15) }
                TASecondary(title: "+15 s", top: 0, minHeight: 48) { runtime.adjustRest(15) }
            }
        }
    }

    /// La riserva della serie appena fatta. Il riscaldamento non ce l'ha.
    @ViewBuilder private func reserve(_ last: (set: TASetRow, exercise: TAExercise)?, _ t: CraftTheme) -> some View {
        if let last, last.set.type != "warmup" {
            TACard(padding: EdgeInsets(top: 12, leading: 16, bottom: 14, trailing: 16), top: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    Text((last.exercise.place == exercise?.place ? "" : L10n.s(last.exercise.name) + " · ") + String(localized: "Serie \(last.set.label): quante in riserva?"))
                        .taFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                    TARirChips(rir: rir(last.set, last.exercise)) { setRir($0, last.set) }
                }
            }
        }
    }
}
#endif
