#if os(iOS)
import SwiftUI

/// Vista concentrata sul telefono: la figura che si muove, peso, ripetizioni e riserva insieme; durante il recupero il tempo a tutto schermo.
struct TAFocusPhone: View {
    let exercise: TAExercise?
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
    @State private var angle: String?
    /// La spiegazione sui kg si legge una volta sola: chi l'ha già vista non la ritrova.
    @State private var explain = !UserDefaults.standard.bool(forKey: Self.seenKey)
    static let seenKey = "seduta.concentrata.kg.letto"

    var body: some View {
        let s = TAFocusStep.shown(exercise), last = TAFocusStep.last(list, id: runtime.restSet, in: exercise)
        let resting = s != nil && runtime.restEnd != nil && runtime.remaining() > 0
        TAThemed { t in
            VStack(spacing: 0) {
                segments(t).padding(.top, 6)
                header(s, last, resting, t).padding(.top, 10)
                Group {
                    if open { ScrollView { TAActionPills(actions: actions, open: true, upward: true, toggle: flip) }.scrollBounceBehavior(.basedOnSize) }
                    else {
                        // Prima si restringe la figura; se non basta (testo grande, schermo piccolo) il centro scorre e i comandi sotto restano fermi.
                        ViewThatFits(in: .vertical) { middle(s, last, resting, t); ScrollView { middle(s, last, resting, t) } }
                    }
                }.padding(.vertical, 10).frame(maxHeight: .infinity)
                if let errorMessage { TAInlineError(title: "La serie non è stata salvata", message: errorMessage, retry: retry).padding(.bottom, 10) }
                if let s, let e = exercise {
                    if resting { TAPrimary(title: "Inizia ora", top: 0) { runtime.skipRest() } } else { TAPrimary(title: "Serie fatta", top: 0) { done(s, e) } }
                } else { TAPrimary(title: "Torna alla seduta", top: 0, action: close) }
                if !open, exercise != nil { TAActionPills(actions: actions, open: false, upward: true, toggle: flip).padding(.top, 10) }
            }
            .animation(DeskMotion.swap, value: resting)
            .padding(.horizontal, TAMeasure.margin).padding(.bottom, 8).frame(maxWidth: 620).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(t.background.ignoresSafeArea())
            .foregroundStyle(t.ink).monospacedDigit()
        }
        .onChange(of: exercise?.id) { _, _ in angle = nil }
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal).accessibilityAction(.escape, close)
        .modifier(TAKeepAwake())
    }

    private func flip() { withAnimation(DeskMotion.swap) { open.toggle() } }

    // MARK: In alto

    private func segments(_ t: CraftTheme) -> some View {
        HStack(spacing: 4) {
            ForEach(list) { e in Capsule().fill(e.id == exercise?.id ? t.ink : e.hasOpen ? t.edge.opacity(0.5) : t.taTrain.opacity(0.6)).frame(height: 4) }
        }.accessibilityHidden(true)
    }

    private func header(_ s: TASetRow?, _ last: (set: TASetRow, exercise: TAExercise)?, _ resting: Bool, _ t: CraftTheme) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s(s == nil ? "Seduta completa" : exercise?.name ?? "")).taFont(28, .semibold).tracking(taTr(28, -0.032)).lineLimit(3).minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                if let s, let e = exercise { Text(resting ? after(last) : position(s, e)).taFont(16).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            TAPlainButton(item: TANavButton(icon: "x", label: "Esci dalla vista concentrata", action: close))
        }
    }

    private func position(_ s: TASetRow, _ e: TAExercise) -> String {
        (s.type == "warmup" ? L10n.s("Riscaldamento") : String(localized: "Serie \(s.label) di \(e.work.count)")) + (e.superset.map { String(localized: " · superserie \($0)") } ?? "")
            + (runtime.restEnd != nil && runtime.remaining() == 0 ? " · " + L10n.s("Recupero finito") : "")
    }

    private func after(_ last: (set: TASetRow, exercise: TAExercise)?) -> String {
        let what: String
        if let last, last.exercise.id == exercise?.id { what = last.set.type == "warmup" ? L10n.s("Recupero dopo il riscaldamento") : String(localized: "Recupero dopo la serie \(last.set.label)") }
        else { what = L10n.s("Recupero") }
        return what + (runtime.restPaused == nil ? "" : L10n.s(" · in pausa"))
    }

    // MARK: Al centro

    @ViewBuilder private func middle(_ s: TASetRow?, _ last: (set: TASetRow, exercise: TAExercise)?, _ resting: Bool, _ t: CraftTheme) -> some View {
        if let s, let e = exercise {
            if resting { pause(s, e, last, t).transition(.opacity) } else { step(s, e, t).transition(.opacity) }
        } else { VStack(spacing: 0) { reserve(last, t); Spacer(minLength: 0) } }
    }

    private func step(_ s: TASetRow, _ e: TAExercise, _ t: CraftTheme) -> some View {
        let row = core.get("training.exercises.get", ["id": e.id]), free = row["equipment"].str == "Corpo libero", kg = s.kg ?? 0
        return VStack(alignment: .leading, spacing: 0) {
            figure(row, t).frame(minHeight: 116, idealHeight: 116, maxHeight: .infinity).padding(.bottom, 10)
            TACard(padding: EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16), top: 0) {
                VStack(spacing: 12) {
                    HStack(alignment: .top, spacing: 16) {
                        amount(e.unilateral ? "Peso per lato" : "Peso", kg > 0 || (s.kg != nil && !free) ? "\(taNum(kg)) kg" : free ? L10n.s("Corpo libero") : "–", "−2,5", "+2,5",
                               said: "Peso", floor: (s.kg ?? e.suggestedKg ?? 0) <= 0, t) { core.perform("training.set.update", TAFocusStep.weight(s, e, by: $0)) }
                        amount(e.unilateral ? "Ripetizioni per lato" : "Ripetizioni", "\(s.reps ?? 0)", "−1", "+1",
                               said: "Ripetizioni", floor: (s.reps ?? 0) <= 0, t) { core.perform("training.set.update", TAFocusStep.reps(s, by: $0)) }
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
            if let was = TAFocusStep.before(s) {
                (Text(L10n.s("Volta scorsa")).foregroundStyle(t.sub) + Text(verbatim: " " + was)).taFont(15).fixedSize(horizontal: false, vertical: true).padding(.top, 10).padding(.horizontal, 2)
            }
            if explain {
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

    /// La figura con le sue viste. Se ce n'è una sola non c'è niente da scegliere.
    private func figure(_ row: J, _ t: CraftTheme) -> some View {
        let views = FigureStore.shared.figure(named: row["name"].str).map { FigureStore.shared.views($0) } ?? []
        let all: [String?] = [nil] + views.map(Optional.some)
        return FigureView(exercise: row, animated: true, view: angle).frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottomLeading) {
                if !views.isEmpty {
                    ViewThatFits(in: .vertical) {
                        VStack(alignment: .leading, spacing: 0) { ForEach(all, id: \.self) { v in corner(v, on: v == angle, t) { angle = v } } }
                        // In poco spazio un pulsante solo, che passa alla vista dopo.
                        corner(angle, on: true, t) { angle = all[((all.firstIndex(of: angle) ?? 0) + 1) % all.count] }
                    }.accessibilityElement(children: .contain).accessibilityLabel(L10n.s("Angolo della figura"))
                }
            }
    }
    private func corner(_ v: String?, on: Bool, _ t: CraftTheme, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Text(FigureAngles.title(v)).taFont(15, on ? .semibold : .regular).foregroundStyle(on ? t.ink : t.sub).lineLimit(1)
                .padding(.horizontal, 2).frame(minWidth: 44, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(TAPressStyle()).accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Il recupero

    private func pause(_ s: TASetRow, _ e: TAExercise, _ last: (set: TASetRow, exercise: TAExercise)?, _ t: CraftTheme) -> some View {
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
                TARestFill(idle: idle, digits: 104, radius: 36, fps: 30, corner: true).frame(minHeight: 112, idealHeight: 112, maxHeight: 148)
            }.buttonStyle(TAPressStyle())
                .accessibilityLabel(held ? String(localized: "Recupero in pausa, restano \(taClock(runtime.remaining()))") : String(localized: "Recupero, restano \(taClock(runtime.remaining()))"))
                .accessibilityHint(L10n.s(held ? "Riprendi il recupero" : "Metti in pausa il recupero"))
            reserve(last, t)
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
                    Text((last.exercise.id == exercise?.id ? "" : L10n.s(last.exercise.name) + " · ") + String(localized: "Serie \(last.set.label): quante in riserva?"))
                        .taFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                    TARirChips(rir: rir(last.set, last.exercise)) { setRir($0, last.set) }
                }
            }
        }
    }
}
#endif
