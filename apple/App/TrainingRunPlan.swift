import SwiftUI

// Corsa: piano e storico. Dati e controlli stanno nel nucleo (training.run.plan.*, training.run.history).

private func runKm(_ m: Double) -> String { String(format: "%.2f", m / 1000).replacingOccurrences(of: ".", with: ",") }

/// I minuti scritti dalla persona, in secondi. Nessuno se non sono fra 1 e 600: un numero enorme fermerebbe WellCraft.
func runSeconds(_ minutes: String) -> Int? {
    guard let v = taParse(minutes), v.isFinite, (1...600).contains(v) else { return nil }
    return Int((v * 60).rounded())
}

private func runTarget(_ s: J) -> String {
    var p: [String] = []
    if let m = s["target_m"].double { p.append(runKm(m) + " km") }
    if let t = s["target_s"].int { p.append("\(t / 60) min") }
    if !s["note"].str.isEmpty { p.append(s["note"].str) }
    return p.isEmpty ? L10n.s("Senza obiettivo") : p.joined(separator: " · ")
}

/// Nella schermata «Corsa»: piano (si parte da una seduta toccandola) e corse fatte.
struct TARunPlanSection: View {
    /// Inizia la corsa legata a questa seduta del piano.
    let start: (J) -> Void
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var editing: RunPlanEdit?

    var body: some View {
        let plan = core.get("training.run.plan.get")
        let sessions = plan["sessions"].array
        let next = plan["next_id"].int
        let history = core.get("training.run.history")
        let runs = history["runs"].array
        VStack(spacing: 0) {
            LibTitle(text: "Piano", count: sessions.isEmpty ? "" : String(localized: "\(sessions.filter { ($0["done_count"].int ?? 0) > 0 }.count) di \(sessions.count)")).padding(.top, 18)
            LibCard(pad: libTight) {
                LibRows(items: Array(sessions.enumerated()).map { i, s in
                    let id = s["id"].int ?? 0
                    let done = (s["done_count"].int ?? 0) > 0
                    return LibRowItem(id: "p\(id)", title: s["name"].str, sub: runTarget(s),
                                      value: done ? L10n.s("Fatta") : (id == next ? L10n.s("Prossima") : nil), trailing: AnyView(menu(i, sessions, runs)), action: { start(s) },
                                      delete: .init(label: "Togli dal piano") { remove(i, sessions, runs) })
                } + [LibRowItem(id: "add", title: sessions.isEmpty ? L10n.s("Crea un piano") : L10n.s("Aggiungi una seduta"), sub: sessions.isEmpty ? L10n.s("Sedute in ordine, senza giorni fissi") : nil) {
                    editing = RunPlanEdit(index: nil)
                }])
            }.padding(.top, 8)
            if !runs.isEmpty {
                LibTitle(text: "Corse fatte", count: "\(runs.count)").padding(.top, 12)
                LibStats(items: [("Totale", CardioText.mine(history["total_m"].double ?? 0)),
                                 ("Tempo", Fmt.duration(history["total_s"].int)),
                                 ("Passo migliore", CardioText.mine(perKm: history["best_pace_s_per_km"].double))]).padding(.top, 8)
                LibCard(pad: libTight) {
                    LibRows(items: runs.prefix(5).map { r in
                        let pace = r["pace_s_per_km"].double.map { " · " + CardioText.mine(perKm: $0) } ?? ""
                        return LibRowItem(id: "r\(r["id"].int ?? 0)", title: Fmt.date(r["started_at"].str, .weekday),
                                          sub: taClock(r["duration_s"].int ?? 0) + " min" + pace,
                                          value: CardioText.mine(r["distance_m"].double ?? 0), chev: true) {
                            LibBridge.shared.workoutId = r["id"].int
                            router.open("dettaglio")
                        }
                    })
                }.padding(.top, 8)
                if runs.count > 5 {
                    Button("Tutto lo storico") { router.open("storico") }.taFont(15, .medium).frame(minHeight: 44)
                }
            }
        }
        .sheet(item: $editing) { e in
            RunPlanSheet(current: e.index.map { sessions[$0] } ?? J(nil)) { item in
                guard var l = e.index == nil ? current() : sessions.map(\.dict) else { return }
                if let i = e.index { l[i] = item } else { l.append(item) }
                if core.perform("training.run.plan.save", ["sessions": l]) != nil { editing = nil }
            }
        }
    }

    private func menu(_ i: Int, _ sessions: [J], _ runs: [J]) -> some View {
        Menu {
            Button("Modifica") { editing = RunPlanEdit(index: i) }
            if i > 0 { Button("Sposta su") { var l = sessions; l.swapAt(i, i - 1); save(l) } }
            Button("Togli dal piano", role: .destructive) { remove(i, sessions, runs) }
        } label: { CraftIcon(name: "dots", size: 21).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .menuStyle(.button).buttonStyle(TAPressStyle()).accessibilityLabel("Azioni per \(L10n.s(sessions[i]["name"].str))")
    }
    /// «Annulla» rimette la seduta al suo posto fra quelle che ci sono in quel momento, con le corse che le erano legate.
    private func remove(_ i: Int, _ old: [J], _ runs: [J]) {
        var l = old, gone = l.remove(at: i).dict
        gone["id"] = nil   // una seduta aggiunta nel frattempo può aver preso lo stesso numero: ne riceve uno nuovo
        gone["runs"] = runs.filter { $0["run_plan_id"].int == old[i]["id"].int }.compactMap { $0["id"].int }
        UndoCenter.shared.close(core)
        guard save(l) else { return }
        UndoCenter.shared.offer(core, name: L10n.s(old[i]["name"].str)) {
            guard var now = current() else { return }
            now.insert(gone, at: min(i, now.count))
            core.perform("training.run.plan.save", ["sessions": now])
        }
    }
    /// Le sedute di adesso. Se non si leggono non si scrive: salvare un elenco vuoto toglierebbe tutte le altre.
    private func current() -> [[String: Any]]? {
        do {
            let l = try core.read("training.run.plan.get")["sessions"]
            if l.raw is [Any] { return l.array.map(\.dict) }
        } catch let e as CoreFailure { core.failure = e } catch {}
        return nil
    }
    @discardableResult private func save(_ list: [J]) -> Bool { core.perform("training.run.plan.save", ["sessions": list.map(\.dict)]) != nil }
}

private struct RunPlanEdit: Identifiable { let index: Int?; var id: Int { index ?? -1 } }

private struct RunPlanSheet: View {
    let current: J
    let save: ([String: Any]) -> Void
    @State private var name = ""
    @State private var km = ""
    @State private var minutes = ""
    @State private var note = ""
    @State private var wrong = false

    var body: some View {
        TASheetPage(title: "Seduta di corsa", doneTitle: "Salva", onDone: {
            var d: [String: Any] = ["name": name, "note": note]
            if let id = current["id"].int { d["id"] = id }
            if let m = current["target_m"].double, km == runKm(m) { d["target_m"] = m } else if let v = taParse(km) { d["target_m"] = v * 1000 }
            if let s = current["target_s"].int, minutes == "\(s / 60)" { d["target_s"] = s } else if !minutes.trimmingCharacters(in: .whitespaces).isEmpty {
                guard let v = runSeconds(minutes) else { wrong = true; return }
                d["target_s"] = v
            }
            save(d)
        }) {
            TAInput(title: "Nome", text: $name, prompt: "Per esempio Corsa facile").padding(.top, 12)
            TAInput(title: "Chilometri (facoltativo)", text: $km, prompt: "5,00", numeric: true).padding(.top, 12)
            TAInput(title: "Minuti (facoltativo)", text: $minutes, prompt: "30", numeric: true).padding(.top, 12).onChange(of: minutes) { wrong = false }
            if wrong { TANote(text: L10n.s("La durata va da 1 a 600 minuti.")).padding(.top, 6) }
            TAInput(title: "Nota (facoltativa)", text: $note, prompt: "Ritmo da conversazione").padding(.top, 12)
        }
        .onAppear {
            name = current["name"].str
            km = current["target_m"].double.map(runKm) ?? ""
            minutes = current["target_s"].int.map { "\($0 / 60)" } ?? ""
            note = current["note"].str
        }
        .presentationDetents([.large])
    }
}
