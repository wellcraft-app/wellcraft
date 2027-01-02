import SwiftUI

// Foglio «Sostituisci»: l'esercizio di adesso in alto, filtri in una fila di pillole, tre gruppi di proposte
// (quasi uguali, simili, mirati) con la figura e solo ciò che cambia, conferma fissa in basso.
// Nessun punteggio mostrato: è un ordine, non un voto. L'ordine e i livelli li decide il nucleo.

struct TAReplaceSheet: View {
    let workoutId: Int
    let current: TAExercise
    let exclude: Set<Int>
    let cancel: () -> Void
    let applied: (Int) -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var gear = ""            // "" tutti, altrimenti equipment_allow
    @State private var targetMuscle = ""    // "" muscolo principale dell'esercizio
    @State private var chosen: J?
    /// L'impronta della seduta su cui la proposta scelta è stata calcolata: si conferma quella, non una riletta dopo.
    @State private var mark = ""
    @State private var opened: Set<String> = []   // gruppi mostrati per intero
    @State private var freeSearch = false
    @State private var error: String?   // mostrato qui: l'avviso della radice resta sotto il foglio

    /// La sostituzione scelta, se l'esercizio compare più volte: parte solo dopo il sì.
    @State private var asked: (() -> Void)?

    private static let shown = 3
    private static let gears = ["Macchina", "Cavi", "Manubri", "Bilanciere", "Corpo libero"]

    private var args: [String: Any] {
        var a: [String: Any] = ["from_exercise_id": current.id, "workout_id": workoutId, "limit": 12]
        if !gear.isEmpty { a["equipment_allow"] = [gear] }
        if !targetMuscle.isEmpty { a["target_muscle"] = targetMuscle }
        return a
    }

    var body: some View {
        content
            .alert("Non è riuscito", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") {}
            } message: { Text(L10n.s(error ?? "")) }
            .modifier(TADoubled(act: .replace, name: current.name, asking: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } })) { [asked] in asked?() })
    }

    /// Esegue la sostituzione. Se non riesce, il foglio resta aperto e dice perché: la seduta non è cambiata.
    private func replace(_ cmd: String, _ args: [String: Any], to: Int) {
        if TADoubled.twice(core, current.id) { asked = { write(cmd, args, to: to) } } else { write(cmd, args, to: to) }
    }
    private func write(_ cmd: String, _ args: [String: Any], to: Int) {
        switch core.taTry(cmd, args) {
        case .success: applied(to); cancel()
        case .failure(let e):
            // La seduta è cambiata nel frattempo: si sceglie di nuovo fra proposte rilette.
            if e.code == "stale" { chosen = nil; core.refresh() }
            error = e.message
        }
    }

    @ViewBuilder private var content: some View {
        if freeSearch {
            TAExercisePicker(title: String(localized: "Sostituisci \(L10n.s(current.name))"), multi: false, exclude: exclude,
                             like: current.id, cancelTitle: "Indietro", cancel: { freeSearch = false }) { ids in
                if let to = ids.first {
                    replace("training.workout.replace_exercise",
                            ["workout_id": workoutId, "from_exercise_id": current.id, "to_exercise_id": to], to: to)
                }
            }
        } else {
            page
        }
    }

    private var page: some View {
        let out = core.get("training.substitute.suggest", args)
        let list = out["suggestions"].array, from = out["from"]
        return TASheetPage(title: "Sostituisci", doneTitle: "Annulla", onDone: cancel) {
            TAThemed { t in
                VStack(alignment: .leading, spacing: 0) {
                    header(from, t)
                    filters
                    if list.isEmpty {
                        TANote(text: "Nessuna proposta con questi filtri. Cambia attrezzo o cerca nel catalogo.").padding(.top, 16)
                    }
                    ForEach(["equivalente", "limitrofo", "complementare"], id: \.self) { level in
                        group(level, list.filter { $0["level"].str == level }, from, out["fingerprint"].str, t)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let chosen { TAThemed { t in confirm(chosen, t) } }
        }
        // Con altri filtri la scelta di prima può non essere più in elenco.
        .onChange(of: gear) { chosen = nil }
        .onChange(of: targetMuscle) { chosen = nil }
    }

    // MARK: in alto

    private func header(_ from: J, _ t: CraftTheme) -> some View {
        HStack(spacing: 12) {
            figure(from)
            VStack(alignment: .leading, spacing: 1) {
                Text("Al posto di").taFont(13).foregroundStyle(t.sub)
                Text(L10n.s(current.name)).taFont(20, .semibold).tracking(taTr(20, -0.025)).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.top, 8).accessibilityElement(children: .combine)
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { freeSearch = true } label: { TAPill(title: "Cerca", icon: "search", on: false) }
                    .buttonStyle(TAPressStyle()).accessibilityHint("Ricerca libera in tutto il catalogo")
                Menu {
                    Picker("Muscolo", selection: $targetMuscle) {
                        Text(L10n.kind(current.muscle)).tag("")
                        ForEach(core.get("training.exercises.facets")["muscles"].array.map { $0["name"].str }.filter { $0 != current.muscle }, id: \.self) {
                            Text(L10n.s($0)).tag($0)
                        }
                    }
                } label: { TAPill(title: targetMuscle.isEmpty ? current.muscle : targetMuscle, icon: "target", on: !targetMuscle.isEmpty) }
                    .buttonStyle(TAPressStyle()).accessibilityLabel("Muscolo: \(L10n.kind(targetMuscle.isEmpty ? current.muscle : targetMuscle))")
                ForEach(Self.gears, id: \.self) { g in
                    Button { gear = gear == g ? "" : g } label: { TAPill(title: gearName(g), on: gear == g) }
                        .buttonStyle(TAPressStyle()).accessibilityAddTraits(gear == g ? .isSelected : [])
                }
            }
        }.padding(.top, 10).dynamicTypeSize(...DynamicTypeSize.xxxLarge).scrollClipDisabled()
    }

    // MARK: proposte

    private func title(_ level: String) -> (String, String) {
        switch level {
        case "equivalente": return (L10n.s("Quasi uguali"), L10n.s("Stesso movimento"))
        case "limitrofo": return (L10n.s("Simili"), L10n.s("Movimento diverso, lavoro vicino"))
        default: return (L10n.s("Mirati"), L10n.s("Isolano il muscolo: sono più leggeri"))
        }
    }

    @ViewBuilder private func group(_ level: String, _ items: [J], _ from: J, _ print: String, _ t: CraftTheme) -> some View {
        if !items.isEmpty {
            let open = opened.contains(level), rest = items.count - Self.shown
            VStack(alignment: .leading, spacing: 0) {
                Text(title(level).0).taFont(17, .semibold)
                Text(title(level).1).taFont(13).foregroundStyle(t.sub)
            }.padding(.top, 22).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            TACard(padding: EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 14), top: 8) {
                VStack(spacing: 0) {
                    ForEach(Array(items.prefix(open ? items.count : Self.shown).enumerated()), id: \.element["exercise_id"].string) { i, s in
                        row(s, from, print, t, first: i == 0)
                    }
                    if !open && rest > 0 {
                        Button { opened.insert(level) } label: {
                            Text("Mostra altri \(rest)").taFont(15, .medium).foregroundStyle(t.taTrain)
                                .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                        }.buttonStyle(TAPressStyle()).overlay(alignment: .top) { Rectangle().fill(t.rule).frame(height: 1) }
                    }
                }
            }
        }
    }

    private func row(_ s: J, _ from: J, _ print: String, _ t: CraftTheme, first: Bool) -> some View {
        let id = s["exercise_id"].int ?? 0, on = chosen?["exercise_id"].int == id, change = changes(s, from)
        return Button { chosen = on ? nil : s; mark = print } label: {
            HStack(spacing: 12) {
                figure(s)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.s(s["name"].str)).taFont(16, .medium).fixedSize(horizontal: false, vertical: true)
                    Text(facts(s)).taFont(13).foregroundStyle(t.sub)
                    if !change.isEmpty { Text(change).taFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                ZStack {
                    Circle().strokeBorder(on ? Color.clear : t.edge, lineWidth: 1.5)
                    if on { Circle().fill(t.action); CraftIcon(name: "check", size: 14).foregroundStyle(t.onAction) }
                }.frame(width: 24, height: 24)
            }.padding(.vertical, 8).contentShape(Rectangle())
        }.buttonStyle(TAPressStyle())
            .overlay(alignment: .top) { if !first { Rectangle().fill(t.rule).frame(height: 1) } }
            .contextMenu { Button("Proponi meno spesso") { less(id) } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([L10n.s(s["name"].str), facts(s), change].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityAction(named: "Proponi meno spesso") { less(id) }
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func figure(_ e: J) -> some View {
        TAThumb(figure: FigureView(name: e["name"].str, muscle: e["muscle"].str, secondary: e["secondary"].array.map(\.str).joined(separator: ", ")), small: true)
    }

    private func facts(_ s: J) -> String {
        L10n.s(gearName(s["equipment"].str)) + (s["unilateral"].bool ? L10n.s(" · un lato") : "")
    }

    /// Solo ciò che cambia nei muscoli: quello principale, se è un altro, e quelli che lavorano meno.
    private func changes(_ s: J, _ from: J) -> String {
        var out: [String] = []
        let names = { (e: J) in e["secondary"].array.map(\.str) }
        let main = s["muscle"].str
        if main != from["muscle"].str { out.append(String(localized: "Soprattutto \(L10n.kind(main).lowercased())")) }
        let lost = names(from).filter { $0 != main && !names(s).contains($0) }.map { L10n.s($0).lowercased() }
        if !lost.isEmpty { out.append(String(localized: "Meno lavoro per \(lost.joined(separator: ", "))")) }
        return out.joined(separator: " · ")
    }

    private func less(_ id: Int) {
        core.perform("training.substitute.feedback", ["from_exercise_id": current.id, "to_exercise_id": id, "accepted": false])
        if chosen?["exercise_id"].int == id { chosen = nil }
    }

    // MARK: conferma

    private func confirm(_ s: J, _ t: CraftTheme) -> some View {
        let a = s["adaptation"], left = current.work.filter { !$0.done }.count
        let low = a["reps_min"].int ?? 0, high = a["reps_max"].int ?? 0
        let reps = low == high ? "\(low)" : "\(low)–\(high)"
        let load = a["load_kg"].double.map { "\(taNum($0)) kg" } ?? L10n.s("carico da scegliere")
        return VStack(alignment: .leading, spacing: 0) {
            Text(L10n.s(s["name"].str)).taFont(16, .semibold).lineLimit(2)
            (low == high ? Text("\(left) serie da fare · \(low) rip. · \(load)") : Text("\(left) serie da fare · \(reps) rip. · \(load)")).taFont(13).foregroundStyle(t.sub)
            if current.doneCount > 0 { Text("Le serie già fatte restano a \(L10n.s(current.name)).").taFont(13).foregroundStyle(t.sub) }
            TAPrimary(title: "Sostituisci", top: 10) {
                let to = s["exercise_id"].int ?? 0
                // Se riesce si torna alla seduta, che mostra già il nuovo esercizio.
                replace("training.substitute.apply",
                        ["workout_id": workoutId, "from_exercise_id": current.id, "to_exercise_id": to,
                         "fingerprint": mark, "target_muscle": targetMuscle], to: to)
            }
        }
        .padding(.horizontal, TAMeasure.margin).padding(.top, 12).padding(.bottom, 8).frame(maxWidth: 620).frame(maxWidth: .infinity)
        .background(t.surface.shadow(.drop(color: .black.opacity(t.dark ? 0.3 : 0.08), radius: 10, y: -3)), ignoresSafeAreaEdges: .bottom)
        .foregroundStyle(t.ink)
    }
}
