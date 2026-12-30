import SwiftUI

// Allenamento, design v6 (schermate/allenamento.html). Radice = ingresso (o primo uso se vuoto).
// Le schermate si aprono con router.open("id") o router.show("id"); gli id sono quelli dell'HTML.
// Le rotte stanno in TrainingRoutesA.swift e TrainingRoutesB.swift.

struct TrainingView: View {
    var body: some View { TrainingScreen(id: "ingresso") }
}

struct TrainingScreen: View {
    let id: String
    var body: some View {
        if TrainingRoutesA.ids.contains(id) { TrainingRoutesA.view(id) }
        else if TrainingRoutesB.ids.contains(id) { TrainingRoutesB.view(id) }
        else if TrainingRoutesC.ids.contains(id) { TrainingRoutesC.view(id) }
        else { CraftPage(title: id) { Text("Schermata sconosciuta: \(id)") } }
    }
}
