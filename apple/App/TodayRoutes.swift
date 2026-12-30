import SwiftUI

// Rotte dell'area Oggi: ogni schermata sotto la radice si apre con router.open("id")
// (pagina, barra nascosta) o router.show("id") (foglio).
//
//   personalizza   mostra/nascondi e ordine dei moduli (foglio dal pulsante in fondo a Oggi)
//   primo-avvio    stato di primo avvio (archivio senza dati), anche per i confronti con il design
//   vuoto          giornata senza voci
//   errore         archivio o nucleo che non rispondono
//   giorno:AAAA-MM-GG  un giorno del calendario, in sola lettura (foglio)
//   peso, scadenze  versioni a pagina dei moduli facoltativi

struct TodayScreen: View {
    let id: String
    @EnvironmentObject private var core: CoreStore
    @State private var expanded: CraftArea?

    var body: some View {
        switch id {
        case _ where id.hasPrefix("giorno:"): TodayPastDay(date: String(id.dropFirst(7)))
        case "personalizza": TodayCustomize()
        case "primo-avvio": TodayStatePreview(title: "Primo avvio") { TodayFirstRunCard() }
        case "vuoto": TodayStatePreview(title: "Giornata vuota") { TodayDayEmptyPreview() }
        case "errore": TodayStatePreview(title: "Errore") { TodayErrorCard(message: "Non riesco ad aprire l'archivio dei dati.") { core.refresh() } }
        case "peso": TodayStatePreview(title: "Peso") { TodayWeightCard(weight: core.get("today.day", ["date": core.today])["weight"]) }
        case "scadenze": TodayStatePreview(title: "Scadenze") { TodayDeadlinesCard(items: core.get("today.day", ["date": core.today])["deadlines"]["items"].array) }
        // Mai la radice: qui la barra è nascosta e Oggi non ha «Indietro», quindi non se ne uscirebbe.
        default: TodayStatePreview(title: "Non trovata") { CraftCard { Text("Questa schermata non esiste: \(id)").todayFont(15) } }
        }
    }
}

/// Pagina con testata semplice per uno stato o un modulo isolato.
private struct TodayStatePreview<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View { CraftPage(title: title) { content } }
}

/// «La giornata» con la tacca ma senza voci (stato vuoto).
private struct TodayDayEmptyPreview: View {
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        let day = core.get("today.day", ["date": "2099-01-01", "now": core.nowTime])
        TodayDayCard(day: day)
    }
}
