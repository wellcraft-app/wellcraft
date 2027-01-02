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

/// I chilometri scritti dalla persona, in metri: nessuno se il campo è vuoto. Lancia se ciò che c'è scritto non è una distanza.
func runMeters(_ km: String) throws -> Double? {
    if km.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
    guard let v = taParse(km, thousands: false), (0.1...100).contains(v) else { throw CoreFailure(code: "invalid_argument", message: L10n.s("La distanza va da 0,1 a 100 km.")) }
    return v * 1000
}

/// Ogni modifica parte dalle sedute di adesso e trova la sua dal numero: l'elenco a schermo può essere di prima.
@MainActor enum RunPlan {
    /// Se non si leggono non si scrive: salvare un elenco vuoto toglierebbe tutte le altre.
    static func current(_ core: CoreStore) -> (list: [[String: Any]], revision: String)? {
        do {
            let p = try core.read("training.run.plan.get")
            if p["sessions"].raw is [Any] { return (p["sessions"].array.map(\.dict), p["revision"].str) }
        } catch let e as CoreFailure { core.failure = e } catch {}
        return nil
    }
    @discardableResult static func change(_ core: CoreStore, _ id: Int?, _ edit: (inout [[String: Any]], Int) -> Void) -> Bool {
        guard var (l, revision) = current(core) else { return false }
        guard let id, let i = l.firstIndex(where: { J($0)["id"].int == id }) else {
            core.failure = CoreFailure(code: "not_found", message: L10n.s("Questa seduta non c'è più nel piano.")); return false
        }
        edit(&l, i)
        return save(core, l, revision)
    }
    /// Con la revisione letta insieme all'elenco: se intanto è cambiato, il nucleo non scrive.
    static func save(_ core: CoreStore, _ l: [[String: Any]], _ revision: String) -> Bool {
        core.perform("training.run.plan.save", ["sessions": l, "expected": revision]) != nil
    }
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
                                      value: done ? L10n.s("Fatta") : (id == next ? L10n.s("Prossima") : nil), trailing: AnyView(menu(i, s, runs)), action: { start(s) },
                                      delete: .init(label: "Togli dal piano") { remove(s, runs) })
                } + [LibRowItem(id: "add", title: sessions.isEmpty ? L10n.s("Crea un piano") : L10n.s("Aggiungi una seduta"), sub: sessions.isEmpty ? L10n.s("Sedute in ordine, senza giorni fissi") : nil) {
                    editing = RunPlanEdit(session: nil)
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
            RunPlanSheet(current: e.session ?? J(nil)) { item in
                if let s = e.session { if RunPlan.change(core, s["id"].int, { $0[$1] = item }) { editing = nil }; return }
                guard let (l, revision) = RunPlan.current(core) else { return }
                if RunPlan.save(core, l + [item], revision) { editing = nil }
            }
        }
    }

    private func menu(_ i: Int, _ s: J, _ runs: [J]) -> some View {
        Menu {
            Button("Modifica") { editing = RunPlanEdit(session: s) }
            if i > 0 { Button("Sposta su") { RunPlan.change(core, s["id"].int) { l, at in if at > 0 { l.swapAt(at, at - 1) } } } }
            Button("Togli dal piano", role: .destructive) { remove(s, runs) }
        } label: { CraftIcon(name: "dots", size: 21).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .menuStyle(.button).buttonStyle(TAPressStyle()).accessibilityLabel("Azioni per \(L10n.s(s["name"].str))")
    }
    /// «Annulla» rimette la seduta al suo posto fra quelle che ci sono in quel momento, con le corse che le erano legate.
    private func remove(_ s: J, _ runs: [J]) {
        var gone = s.dict, place = 0
        gone["id"] = nil   // una seduta aggiunta nel frattempo può aver preso lo stesso numero: ne riceve uno nuovo
        gone["runs"] = runs.filter { $0["run_plan_id"].int == s["id"].int }.compactMap { $0["id"].int }
        UndoCenter.shared.close(core)
        guard RunPlan.change(core, s["id"].int, { l, at in l.remove(at: at); place = at }) else { return }
        UndoCenter.shared.offer(core, name: L10n.s(s["name"].str)) { [gone, place] in
            guard var (now, revision) = RunPlan.current(core) else { return }
            now.insert(gone, at: min(place, now.count))
            _ = RunPlan.save(core, now, revision)
        }
    }
}

private struct RunPlanEdit: Identifiable { let session: J?; var id: Int { session?["id"].int ?? -1 } }

private struct RunPlanSheet: View {
    let current: J
    let save: ([String: Any]) -> Void
    @State private var name = ""
    @State private var km = ""
    @State private var minutes = ""
    @State private var note = ""
    @State private var wrong = false
    @State private var far: String?

    var body: some View {
        TASheetPage(title: "Seduta di corsa", doneTitle: "Salva", onDone: {
            var d: [String: Any] = ["name": name, "note": note]
            if let id = current["id"].int { d["id"] = id }
            if let m = current["target_m"].double, km == runKm(m) { d["target_m"] = m } else {
                do { if let v = try runMeters(km) { d["target_m"] = v } } catch { far = error.localizedDescription; return }
            }
            if let s = current["target_s"].int, minutes == "\(s / 60)" { d["target_s"] = s } else if !minutes.trimmingCharacters(in: .whitespaces).isEmpty {
                guard let v = runSeconds(minutes) else { wrong = true; return }
                d["target_s"] = v
            }
            save(d)
        }) {
            TAInput(title: "Nome", text: $name, prompt: "Per esempio Corsa facile").padding(.top, 12)
            TAInput(title: "Chilometri (facoltativo)", text: $km, prompt: "5,00", numeric: true).padding(.top, 12).onChange(of: km) { far = nil }
            if let far { TANote(text: far).padding(.top, 6) }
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
