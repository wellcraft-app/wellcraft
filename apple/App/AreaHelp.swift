import SwiftUI

/// La frase fissa di Diario e Salute: che cosa fa la pagina e a chi rivolgersi. Non è un riquadro e non si chiude.
struct AreaHelp: View {
    enum Page { case mind, health }
    let page: Page
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Group { switch page {
        case .mind: Text("Il Diario registra e mostra: non fa diagnosi e non sostituisce una persona o un professionista. Se stai male, contatta qualcuno di fiducia o i servizi di emergenza.")
        case .health: Text("Salute registra e mostra: non interpreta i valori e non sostituisce il medico. Se hai un dubbio su una misura o un sintomo, contatta il tuo medico. In un’emergenza chiama i servizi di emergenza.")
        } }
        .todayFont(14).foregroundStyle(CraftTheme(dark: scheme == .dark).ink).lineSpacing(2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 620, alignment: .leading)
    }
}
