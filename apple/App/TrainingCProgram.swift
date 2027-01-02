import SwiftUI

// Programma attivo: sedute apribili con i loro esercizi, riposi da spuntare, raccolta degli altre schede.
// Si sceglie la seduta da fare (solo questa volta) e da qui si cambia l'ordine.

struct TrainingCProgram: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var open: Set<Int> = []
    @State private var others: Set<Int> = []
    @State private var library = true

    var body: some View {
        let next = core.get("training.next")
        let program = next.isNull ? J(nil) : core.get("training.programs.get", ["id": next["program_id"].int ?? 0])
        let days = program["days"].array
        let rest = core.get("training.programs.list").array.filter { $0["id"].int != program["id"].int }
        let undo = TrainingRuntime.shared.previousOrder
        TAPage(nav: TANav(title: "Scheda", leading: TANavButton(icon: "left", label: "Indietro") { router.back() },
                          trailing: program.isNull ? nil : TANavButton(icon: "pencil", label: "Modifica la scheda") { edit(program["id"].int) })) {
            TAThemed { t in
                if program.isNull {
                    TACard(top: 12) { TANote(text: "Nessuna scheda attiva: creane o attivane una per vedere le sue sedute.") }
                } else {
                    HStack(spacing: 12) {
                        CKBadge(color: program["color"].string, icon: program["icon"].string, size: 48)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(L10n.s(program["name"].str)).taFont(20, .semibold).tracking(-0.6).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                            Text(L10n.s(weekText(days))).taFont(15).foregroundStyle(t.sub)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.padding(.horizontal, 5).padding(.top, 12)
                    let all = Set(days.compactMap { $0["id"].int })
                    Button { CraftMotion.run { open = open.isEmpty ? all : [] } } label: {
                        Text(L10n.s(open.isEmpty ? L10n.s("Apri tutte") : L10n.s("Comprimi"))).taFont(15, .semibold).foregroundStyle(t.taTrain).frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing).contentShape(Rectangle())
                    }.buttonStyle(TAPressStyle()).padding(.horizontal, 5)
                    TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16), top: 0) {
                        CKLines(count: days.count) { k in day(days[k], k, next, t) }
                    }
                    if days.count > 1 { TASecondary(title: "Cambia l’ordine della scheda", top: 12) { router.open("ordine") } }
                    if let undo, undo.program == program["id"].int, undo.days != days.compactMap({ $0["id"].int }) {
                        TAGhost(title: "Rimetti l’ordine di prima", icon: "back") {
                            TrainingRuntime.shared.previousOrder = nil
                            if core.perform("training.programs.reorder", ["id": undo.program, "day_ids": undo.days]) != nil { core.taReorderDraft(undo.program, undo.days) }
                        }
                    }
                }
                if !rest.isEmpty {
                    Button { CraftMotion.run { library.toggle() } } label: {
                        HStack(spacing: 8) {
                            TASection(text: "Raccolta")
                            CraftIcon(name: "right", size: 16).rotationEffect(.degrees(library ? 90 : 0)).padding(.top, 18)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(TAPressStyle()).accessibilityValue(L10n.s(library ? L10n.s("Espansa") : L10n.s("Compressa")))
                    if library {
                        TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16), top: 6) {
                            CKLines(count: rest.count) { k in other(rest[k], t) }
                        }
                    }
                }
            }
        } bottom: { EmptyView() }
        .onAppear { if TrainingDemoPrep.has("--open"), let id = days.first?["id"].int { open = [id] } }
    }

    private func weekText(_ days: [J]) -> String {
        let p = core.get("training.workout.preview")
        let n = days.filter { $0["kind"].str != "rest" }.count
        let s = n == 1 ? L10n.s("1 seduta") : String(localized: "\(n) sedute")
        guard let w = p["week"].int, let c = p["cycles"].int, c > 1 else { return s }
        return String(localized: "Settimana \(w) di \(c) · \(s)")
    }

    private func edit(_ id: Int?) {
        LibBridge.shared.programId = id
        router.open("anteprima")
    }

    @ViewBuilder private func day(_ d: J, _ k: Int, _ next: J, _ t: CraftTheme) -> some View {
        let id = d["id"].int ?? 0
        if d["kind"].str == "rest" {
            let due = next["rest_first"]["id"].int == id
            Button { core.perform("training.rest.done", ["program_day_id": id]) } label: {
                HStack(spacing: 11) {
                    check(false, due, t)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(L10n.s(d["name"].str)).taFont(15, .medium)
                        if due { Text("Tocca quando l’hai fatto").taFont(13).foregroundStyle(t.sub) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if due { Text("Adesso").taFont(13).foregroundStyle(t.sub) }
                }.frame(minHeight: 56).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle()).allowsHitTesting(due).accessibilityAddTraits(due ? [] : .isStaticText)
        } else {
            let p = core.get("training.workout.preview", ["program_day_id": id])
            let shown = open.contains(id)
            let (state, done) = state(id, next)
            VStack(alignment: .leading, spacing: 0) {
                Button { CraftMotion.run { if shown { open.remove(id) } else { open.insert(id) } } } label: {
                    HStack(spacing: 11) {
                        check(done, true, t)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(L10n.s(d["name"].str)).taFont(15, .medium)
                            Text("\(p["total_sets"].int ?? 0) serie · circa \(p["estimated_min"].int ?? 0) min").taFont(13).foregroundStyle(t.sub)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Text(L10n.s(state)).taFont(13).foregroundStyle(state == "Prossima" || state == "In corso" ? t.taTrain : t.sub)
                        CraftIcon(name: "right", size: 16).foregroundStyle(t.sub).rotationEffect(.degrees(shown ? 90 : 0))
                    }.frame(minHeight: 60).contentShape(Rectangle())
                }.buttonStyle(TAPressStyle()).accessibilityValue(L10n.s(shown ? L10n.s("Espansa") : L10n.s("Compressa")))
                if shown {
                    Text(L10n.s(p["muscles"].array.map { "\(L10n.kind($0["muscle"].str)) \($0["sets"].int ?? 0)" }.joined(separator: " · "))).taFont(13).foregroundStyle(t.taTrain).padding(.leading, 39)
                    ForEach(p["exercises"].array) { e in
                        HStack(spacing: 11) {
                            TAThumb(figure: FigureView(exercise: e), small: true)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(L10n.s(e["name"].str)).taFont(15)
                                Text(L10n.kind(e["muscle"].str)).taFont(13).foregroundStyle(t.sub)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Text(L10n.s(amount(e))).taFont(13).foregroundStyle(t.sub)
                        }.padding(.leading, 39).padding(.vertical, 4).accessibilityElement(children: .combine)
                    }
                    Button { TrainingRuntime.shared.chosenDay = id; router.open("prima") } label: {
                        Text("Apri la seduta").taFont(15, .semibold).foregroundStyle(t.taTrain).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).padding(.leading, 39).contentShape(Rectangle())
                    }.buttonStyle(TAPressStyle())
                }
            }
        }
    }

    private func amount(_ e: J) -> String {
        let lo = e["reps_min"].int ?? 0, hi = e["reps_max"].int ?? 0
        return "\(e["sets"].int ?? 0) × \(lo == hi ? "\(hi)" : "\(lo)–\(hi)")"
    }

    /// Casella: spuntata se fatta, vuota se da fare.
    private func check(_ on: Bool, _ live: Bool, _ t: CraftTheme) -> some View {
        ZStack {
            if on {
                RoundedRectangle(cornerRadius: 9).fill(t.taTrain)
                CraftIcon(name: "check", size: 16).foregroundStyle(t.surface)
            } else { RoundedRectangle(cornerRadius: 9).strokeBorder(t.edge.opacity(live ? 1 : 0.4), lineWidth: 1.5) }
        }.frame(width: 28, height: 28).accessibilityHidden(true)
    }

    private func state(_ id: Int, _ next: J) -> (text: String, done: Bool) {
        if core.get("training.workout.active")["program_day_id"].int == id { return ("In corso", false) }
        let week = core.get("training.history.week", ["date": core.today])
        // Lo storico va dal più recente: la prima che si trova è l'ultima volta in questa settimana.
        let last = core.get("training.history.list").array.first { w in
            let d = String(w["started_at"].str.prefix(10))
            return w["program_day_id"].int == id && d >= week["from"].str && d <= week["to"].str
        }
        if next["day"]["id"].int == id { return ("Prossima", false) }
        return last.map { (String(localized: "Fatta \(Fmt.date($0["started_at"].str, .short))"), true) } ?? (L10n.s("Da fare"), false)
    }

    @ViewBuilder private func other(_ p: J, _ t: CraftTheme) -> some View {
        let id = p["id"].int ?? 0, shown = others.contains(id)
        VStack(alignment: .leading, spacing: 0) {
            Button { CraftMotion.run { if shown { others.remove(id) } else { others.insert(id) } } } label: {
                HStack(spacing: 11) {
                    CKBadge(color: p["color"].string, icon: p["icon"].string, size: 36)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(L10n.s(p["name"].str)).taFont(15, .medium)
                        Text(L10n.s(p["days"].int == 1 ? L10n.s("1 giorno") : String(localized: "\(p["days"].int ?? 0) giorni"))).taFont(13).foregroundStyle(t.sub)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    CraftIcon(name: "right", size: 16).foregroundStyle(t.sub).rotationEffect(.degrees(shown ? 90 : 0))
                }.frame(minHeight: 60).contentShape(Rectangle())
            }.buttonStyle(TAPressStyle()).accessibilityValue(L10n.s(shown ? L10n.s("Espanso") : L10n.s("Compresso")))
            if shown {
                ForEach(core.get("training.programs.get", ["id": id])["days"].array) { d in
                    let n = d["exercises"].array.count
                    HStack {
                        Text(L10n.s(d["name"].str)).taFont(15).frame(maxWidth: .infinity, alignment: .leading)
                        Text(L10n.s(d["kind"].str == "rest" ? L10n.s("Riposo") : n == 1 ? L10n.s("1 esercizio") : String(localized: "\(n) esercizi"))).taFont(13).foregroundStyle(t.sub)
                    }.padding(.leading, 47).frame(minHeight: 36)
                }
                HStack(spacing: 24) {
                    Button("Modifica") { edit(id) }.frame(minHeight: 44)
                    Button("Attiva") { PlanFlow.follow(core, "strength", id: id, name: L10n.s(p["name"].str)) }.frame(minHeight: 44)
                }.buttonStyle(TAPressStyle()).taFont(15, .semibold).foregroundStyle(t.taTrain).padding(.leading, 47)
            }
        }
    }
}
