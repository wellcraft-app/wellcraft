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

/// La vista concentrata del Mac. Sul telefono c'è `TAFocusPhone`.
struct TAFocusView: View {
    let exercise: TAExercise?
    let rest: Int
    let next: String
    let done: (TASetRow, TAExercise) -> Void
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore

    var errorMessage: String?
    var retry: () -> Void = {}
    var body: some View {
        desk
    }

    private var desk: some View {
        TAThemed { t in
            VStack(spacing: 0) {
                HStack {
                    Text("Vista concentrata").taFont(13).foregroundStyle(t.sub)
                    Spacer()
                    TAPlainButton(item: TANavButton(icon: "x", label: "Esci dalla vista concentrata", action: close))
                }.padding(.horizontal, 14).frame(minHeight: 52)
                Spacer(minLength: 0)
                if let e = exercise, let s = e.sets.first(where: { !$0.done }) {
                    VStack(spacing: 6) {
                        Text(L10n.s(e.name)).taFont(28, .semibold).multilineTextAlignment(.center)
                        Text(L10n.s((s.type == "warmup" ? L10n.s("Riscaldamento") : String(localized: "Serie \(s.label) di \(e.work.count)")) + (e.superset.map { String(localized: " · superserie \($0)") } ?? "")))
                            .taFont(17).foregroundStyle(t.sub)
                        stepper(value: s.kg.map { "\(taNum($0)) kg" } ?? L10n.s("Peso"), less: "−2,5", more: "+2,5", t) { d in
                            core.perform("training.set.update", ["id": s.id, "load_kg": max(0, (s.kg ?? e.suggestedKg ?? 0) + d * 2.5), "propagate": true])
                        }.padding(.top, 20)
                        Text(L10n.s(taPropagateNote)).taFont(13).foregroundStyle(t.sub).multilineTextAlignment(.center)
                        stepper(value: String(localized: "\(s.reps ?? 0) rip."), less: "−1", more: "+1", t) { d in
                            core.perform("training.set.update", ["id": s.id, "reps": max(0, (s.reps ?? 0) + Int(d))])
                        }
                        TAPrimary(title: "Serie fatta", top: 20) { done(s, e) }
                    }.padding(.horizontal, 20).frame(maxWidth: 520)
                } else {
                    VStack(spacing: 8) {
                        Text("Seduta completa").taFont(28, .semibold)
                        TAPrimary(title: "Torna alla seduta", top: 12, action: close)
                    }.padding(.horizontal, 20).frame(maxWidth: 520)
                }
                Spacer(minLength: 0)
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

    private func stepper(value: String, less: String, more: String, said: String? = nil, _ t: CraftTheme, change: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 12) {
            TASecondary(title: less, top: 0, minHeight: 56, size: 17) { change(-1) }.frame(width: 80).accessibilityLabel(said.map { String(localized: "Meno, \(L10n.s($0))") } ?? L10n.s(less))
            Text(L10n.s(value)).taFont(40, .semibold).lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity)
            TASecondary(title: more, top: 0, minHeight: 56, size: 17) { change(1) }.frame(width: 80).accessibilityLabel(said.map { String(localized: "Più, \(L10n.s($0))") } ?? L10n.s(more))
        }
    }
}
