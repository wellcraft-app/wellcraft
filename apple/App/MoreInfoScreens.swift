import SwiftUI

// Informazioni (fonti, licenze, aiuto). Il primo avvio è in OnboardingFlow.swift.

// MARK: - Librerie di terzi (testi generati da scripts/licenze.py)

struct MoreLibrariesScreen: View {
    @Environment(\.moreInline) private var inline
    private static let parts: [String] = Bundle.main.url(forResource: "licenze", withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }?.components(separatedBy: "======== ") ?? []

    var body: some View {
        MorePage(title: "Librerie e licenze") {
            if Self.parts.isEmpty { MoreNote(text: "L’elenco delle librerie non è in questa versione.") }
            // In un riquadro la pagina non scorre da sé: un elenco così lungo scorre al suo interno.
            if inline == nil { list } else { ScrollView { list }.frame(height: 460) }
        }
    }
    private var list: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(Array(Self.parts.enumerated()), id: \.offset) { _, p in
                MoreCard(pad: true, spacing: 0) { Text(L10n.s(p)).todayFont(12).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
    }
}

// MARK: - Fonti e licenze

struct MoreAboutScreen: View {
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @State private var open: Set<Int> = []

    private let faq: [(String, String)] = [
        ("Dove sono i miei dati?", "In un archivio su questo dispositivo: WellCraft funziona senza rete e senza account. Escono solo se lo scegli tu: con la sincronizzazione vanno, cifrati, ai tuoi altri dispositivi; con la tua IA accesa, ciò che legge arriva al suo fornitore; con «Cerca alimenti online» esce il testo cercato."),
        ("Come faccio una copia?", "Impostazioni › Importa ed esporta › Esporta tutto: salva i dati in un file .json, o in una cartella se ci sono foto e documenti. Si rimettono con «Importa da un file»."),
        ("Come cancello tutto?", "Impostazioni › Dati sul telefono › Cancella tutto. Chiede due conferme e non si può annullare: esporta prima una copia."),
        ("Le notifiche non arrivano", "Controlla che i promemoria siano accesi e che il sistema consenta le notifiche a WellCraft. Le ore di silenzio spostano le notifiche alla fine della fascia."),
        ("Cosa fa la mia IA con MCP?", "Se lo accendi tu, legge solo le categorie che consenti, modifica solo se consenti anche quello, e ogni azione finisce nel registro. Di base è spento."),
    ]

    var body: some View {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.2.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        let core0 = (try? core.call("system.ping"))?["version"].str ?? "—"
        MorePage(title: "Fonti e licenze") {
            MoreColumns {
            MoreCard(spacing: 0) {
                MoreInfoRow(icon: "mark", title: "WellCraft", detail: String(localized: "Versione \(version) (\(build))"))
                MoreInfoRow(icon: "gear", title: "Nucleo di calcolo", detail: String(localized: "Rust, versione \(core0)"))
            }
            MoreLabel(text: "Licenza")
            MoreCard(pad: true, spacing: 8) {
                Text("Mozilla Public License 2.0 (MPL-2.0)").todayFont(17, .semibold)
                MoreBody(text: "Il codice di WellCraft è aperto: puoi leggerlo, usarlo e modificarlo. I file che modifichi e distribuisci restano sotto la stessa licenza.")
                MoreBody(text: "Vale anche per i dati scritti da WellCraft: nomi italiani di alimenti ed esercizi, istruzioni e programmi. I dati di altri restano sotto la loro licenza. Il nome WellCraft e il logo sono riservati.")
                if let url = URL(string: "https://www.mozilla.org/MPL/2.0/") {
                    Link(destination: url) {
                        Text("Leggi il testo della licenza").todayFont(15, .medium).frame(minHeight: 44, alignment: .leading)
                    }.padding(.top, 4)
                }
            }
            } second: {
            MoreLabel(text: "Fonti dei dati")
            MoreCard(pad: true, spacing: 8) {
                MoreBody(text: "Alimenti: U.S. Department of Agriculture, Agricultural Research Service. FoodData Central, fdc.nal.usda.gov (SR Legacy 2018 e Foundation Foods 2024). Dati di pubblico dominio (CC0). I nomi italiani sono nostri. La banca dati è dentro l'app: la ricerca non usa la rete.", sub: false)
                MoreBody(text: String(localized: "Prodotti con codice a barre: Open Food Facts (openfoodfacts.org), dati dei contributori sotto licenza ODbL. Si consulta solo se accendi «Cerca alimenti online» in \(MoreFmt.dataPage): esce soltanto il codice o il testo cercato. I prodotti che salvi riportano la fonte. Le schede possono contenere errori."), sub: false)
                MoreBody(text: "Valori indicativi, possono contenere errori; non per uso medico.", sub: false)
                MoreBody(text: "Esercizi: i fatti di base (nome inglese, muscoli, attrezzo) vengono da free-exercise-db, di pubblico dominio (Unlicense). Nomi italiani, istruzioni e programmi sono scritti da WellCraft.", sub: false)
                MoreBody(text: (CraftStore.noHealth ? L10n.s("Misure: solo quelle che inserisci tu. ") : L10n.s("Salute e misure: solo quelli che inserisci tu, che scegli di leggere da Apple Salute su iPhone o che la tua IA scrive con il tuo permesso. ")) + L10n.s("I calcoli (per esempio la stima del massimale) sono formule dichiarate nelle schermate."), sub: false)
                MoreBody(text: "WellCraft non è un dispositivo medico e non dà consigli clinici.")
            }
            }
            MoreColumns {
            MoreLabel(text: "Librerie di terzi")
            MoreCard { MoreRow(icon: "doc", title: "Librerie e licenze", detail: "Codice scritto da altri dentro WellCraft") { router.open("librerie") } }
            } second: {
            MoreLabel(text: "Aiuto")
            MoreCard(spacing: 8) {
                ForEach(Array(faq.enumerated()), id: \.offset) { i, f in
                    Button { if open.contains(i) { open.remove(i) } else { open.insert(i) } } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(L10n.s(f.0)).todayFont(15, .medium).multilineTextAlignment(.leading)
                                Spacer()
                                CraftIcon(name: open.contains(i) ? "down" : "right", size: 16)
                            }.frame(minHeight: 44)
                            if open.contains(i) { MoreBody(text: f.1).padding(.bottom, 10) }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityHint(L10n.s(open.contains(i) ? L10n.s("Chiudi") : L10n.s("Apri la risposta")))
                }
            }
            }
            MoreCard(spacing: 12) {
                MoreRow(icon: "flag", title: "Rivedi il primo avvio") { router.show("s2") }
            }
        }
    }
}

// MARK: - Primo avvio

/// Il primo avvio è in OnboardingFlow. Qui resta l'aggancio delle rotte s2…s2d (cattura e «Rivedi il primo avvio»).
struct MoreOnboardingScreen: View {
    let step: Int
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        OnboardingFlow(review: true, startStep: step) { if router.sheet != nil { dismiss() } else { router.root() } }
    }
}
