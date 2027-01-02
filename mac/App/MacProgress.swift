import SwiftUI

// Progressi per esercizio e serie per muscolo. Comandi: `training.exercises.list/sessions`, `training.progression.get`,
// `training.load_changes.set`, `training.muscles`. Massimali e volumi li calcola il nucleo.

/// Le serie fatte per muscolo in un periodo: la figura a sinistra e le barre a destra; in poco spazio una sotto l'altra.
struct MacMuscleSheet: View {
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var days = 28

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let muscles = core.get("training.muscles", ["from": MacFmt.shift(core.today, days: -days), "to": core.today]).array
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                DeskGlyph(name: "body", area: .training, size: 32)
                Text("Serie per muscolo").deskType(.head, .semibold).tracking(-0.3).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button("Chiudi", action: close).buttonStyle(.deskLink).deskCancel()
            }
            DeskSegment(selection: $days, options: [(28, "4 settimane"), (84, "12 settimane"), (182, "6 mesi")]).fixedSize()
            if muscles.isEmpty { Text("Nessuna serie nel periodo.").deskType(.body).foregroundStyle(t.sub) }
            else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 40) { figure(muscles, 340); bars(muscles, t).frame(minWidth: 360, maxWidth: .infinity) }
                    VStack(alignment: .leading, spacing: 16) { figure(muscles, 280).frame(maxWidth: .infinity); bars(muscles, t) }
                }
            }
        }.padding(.horizontal, 20).padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .topLeading).deskSheet(width: 720)
    }
    private func figure(_ muscles: [J], _ width: CGFloat) -> some View {
        MacBodyMapView(sets: muscles.reduce(into: [String: Int]()) { $0[$1["muscle"].str, default: 0] += $1["sets"].int ?? 0 }, width: width)
    }
    private func bars(_ muscles: [J], _ t: CraftTheme) -> some View {
        let top = max(1, muscles.map { $0["sets"].double ?? 0 }.max() ?? 1)
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(muscles) { m in
                VStack(alignment: .leading, spacing: 4) {
                    HStack { Text(L10n.kind(m["muscle"].str)).deskType(.body); Spacer()
                        Text("\(m["sets"].int ?? 0) serie · \(MacFmt.number(m["per_week"].double, 1)) a settimana").deskType(.note).foregroundStyle(t.sub).monospacedDigit() }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(t.accent(.training).opacity(0.12))
                            Capsule().fill(t.accent(.training)).frame(width: max(4, g.size.width * CGFloat((m["sets"].double ?? 0) / top)))
                        }
                    }.frame(height: 8)
                }.accessibilityElement(children: .combine)
            }
        }
    }
}

/// Il carico che il programma proporrà per un esercizio.
struct MacLoadSheet: View {
    let exercise: Int
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var newLoad = 0.0
    /// Il peso che c'è adesso in scheda.
    @State private var now: Double?
    @State private var reason = "Calibrazione"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Aggiorna il peso in scheda").deskType(.big, .semibold)
            if let now { Text(newLoad > 0 && newLoad != now ? String(localized: "Da \(Fmt.kg(now)) a \(Fmt.kg(newLoad))") : String(localized: "Ora in scheda: \(Fmt.kg(now))")).deskType(.body).monospacedDigit() }
            DeskForm {
                TextField("Nuovo carico (kg)", value: $newLoad, format: .number, prompt: Text("")).deskRow("Nuovo carico (kg)")
                TextField("Motivo", text: $reason, prompt: Text("")).deskRow("Motivo")
            }
            HStack { Spacer(); Button("Annulla", action: close).deskCancel()
                Button("Salva") {
                    if core.perform("training.load_changes.set", ["exercise_id": exercise, "to_kg": newLoad, "reason": reason]) != nil { close() }
                }.buttonStyle(.deskPrimary).keyboardShortcut(.defaultAction).disabled(newLoad <= 0 || reason.trimmingCharacters(in: .whitespaces).isEmpty) }
        }.deskSheet(width: 400, pad: 24, inside: 560).deskDraft("\(newLoad)|\(reason)")
        .onAppear { now = core.get("training.progression.get", ["exercise_id": exercise])["load_kg"].double; newLoad = now ?? 0 }
    }
}
