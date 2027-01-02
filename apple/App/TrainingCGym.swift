import SwiftUI

/// Palestre: quella in uso, i suoi attrezzi (usati dai filtri degli esercizi) e, durante una seduta, gli esercizi che lì non si possono fare.
struct TAGymSheet: View {
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var editing: CGymEdit?

    var body: some View {
        let gyms = core.get("training.gyms.list").array
        let gear = core.get("training.gym.list").array
        let workout = core.get("training.workout.active")["id"].int
        TASheetPage(title: "Palestra", onDone: close) {
            TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16), top: 12) {
                TAThemed { t in
                    CKLines(count: gyms.count) { i in
                        let g = gyms[i], on = g["active"].bool
                        HStack(spacing: 4) {
                            Button { if !on, let id = g["id"].int { core.perform("training.gyms.activate", ["id": id]) } } label: {
                                HStack(spacing: 11) {
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(L10n.s(g["name"].str)).taFont(15, .medium)
                                        Text(L10n.s(on ? L10n.s("In uso") : g["equipment"].array.count == 1 ? L10n.s("1 tipo di attrezzi") : String(localized: "\(g["equipment"].array.count) tipi di attrezzi"))).taFont(13).foregroundStyle(t.sub)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                    if on { CraftIcon(name: "check", size: 18).foregroundStyle(t.taTrain) }
                                }.frame(minHeight: 56).contentShape(Rectangle())
                            }.buttonStyle(TAPressStyle()).accessibilityAddTraits(on ? .isSelected : [])
                            if !g["id"].isNull {
                                Menu {
                                    Button("Modifica") { editing = CGymEdit(gym: g) }
                                    if !on { Button("Elimina", role: .destructive) { remove(g) } }
                                } label: { CraftIcon(name: "dots", size: 21).frame(width: 44, height: 44).contentShape(Rectangle()) }
                                    .menuStyle(.button).buttonStyle(TAPressStyle()).accessibilityLabel("Azioni per \(L10n.s(g["name"].str))")
                            }
                        }.rowSwipe(delete: on || g["id"].isNull ? nil : { remove(g) }).id(g.id)
                    }
                }
            }
            TAGhost(title: "Aggiungi una palestra", icon: "plus") { editing = CGymEdit(gym: J(nil)) }
            if let workout, let id = gyms.first(where: { $0["active"].bool })?["id"].int { missing(id, workout) }
            if gear.isEmpty {
                TANote(text: "Nessun attrezzo nel profilo.").padding(.top, 16)
            } else {
                TASection(text: "Attrezzi di questa palestra")
                TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16), top: 6) {
                    TARowList(rows: gear.map { e in
                        let on = e["available"].bool, name = e["name"].str
                        return TARow(title: gearName(name), toggle: Binding(get: { on }, set: { core.perform("training.gym.set", ["name": name, "available": $0]) }))
                    })
                }
            }
        }
        .presentationDetents([.medium, .large])
        .sheet(item: $editing) { e in CKGymSheet(gym: e.gym) { _ in }.environmentObject(core) }
        .undoBar(bottom: 24, sheet: true)
        .modifier(TADoubled(act: .replace, name: doubled?.name, asking: Binding(get: { doubled != nil }, set: { if !$0 { doubled = nil } })) { [doubled] in doubled?.go() })
    }
    @State private var doubled: CGymSwap?
    /// I giorni che la usano tornano alla palestra in uso; «Annulla» rimette anche quelli.
    private func remove(_ g: J) { UndoCenter.shared.remove(core, "training.gyms.delete", ["id": g["id"].int ?? 0], name: L10n.s(g["name"].str)) }

    /// Esercizi della seduta senza attrezzi qui, con un'alternativa dello stesso muscolo.
    @ViewBuilder private func missing(_ gym: Int, _ workout: Int) -> some View {
        let list = core.get("training.gyms.check", ["gym_id": gym, "workout_id": workout]).array
        if !list.isEmpty {
            TASection(text: list.count == 1 ? L10n.s("Un esercizio qui non si può fare") : String(localized: "\(list.count) esercizi qui non si possono fare"))
            TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16), top: 6) {
                TARowList(rows: list.map { e in
                    let alt = e["alternative"]
                    guard let from = e["exercise_id"].int, let to = alt["exercise_id"].int else { return TARow(title: e["name"].str, small: "Nessuna alternativa con questi attrezzi") }
                    return TARow(title: e["name"].str, small: String(localized: "Sostituisci con \(L10n.s(alt["name"].str))"), value: "Sostituisci") {
                        let go = { _ = core.perform("training.workout.replace_exercise", ["workout_id": workout, "from_exercise_id": from, "to_exercise_id": to]) }
                        if TADoubled.twice(core, from) { doubled = CGymSwap(name: e["name"].str, go: go) } else { go() }
                    }
                })
            }
        }
    }
}

struct CGymSwap { let name: String; let go: () -> Void }
struct CGymEdit: Identifiable { let gym: J; var id: String { gym.isNull ? "nuova" : gym.id } }
