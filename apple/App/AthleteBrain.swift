import SwiftUI

// Profilo descrittivo («athlete brain»): obiettivi, non negoziabili e contesto,
// scritti dalla persona o dalla sua IA; ciò che scrive l'IA si conferma solo qui. Nessun punteggio.
// Salute e Psiche non stanno in questa pagina: restano nelle loro sezioni, con i
// loro consensi. I dati arrivano da `brain.profile.get` / `brain.context.get`.

/// Pagina «Il tuo profilo» in Altro: si legge, si corregge e si cancella da qui
/// o chiedendolo alla propria IA collegata.
/// L'intervista la fa la IA collegata («intervistami» → imposta_tutto), che propone
/// il testo con anteprima; ciò che scrive resta «da confermare» finché non lo
/// confermi qui.
struct AthleteBrainScreen: View {
    @EnvironmentObject private var core: CoreStore
    @State private var goals = ""
    @State private var nonNegotiables = ""
    @State private var context = ""
    @State private var exists = false
    @State private var confirmed = true
    @State private var writtenBy: String?
    @State private var loaded = false
    @State private var askingDelete = false
    /// Com'era all'ultima lettura: dice se c'è qualcosa di scritto e non salvato.
    @State private var saved: [String] = []
    @Environment(\.moreInline) private var inline
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        MorePage(title: "Il tuo profilo") {
            MoreCard(pad: true, spacing: 0) {
                Text("Obiettivi, punti fermi, contesto")
                    .todayFont(20, .semibold).tracking(-0.5)
                    .accessibilityAddTraits(.isHeader)
                MoreBody(text: CraftStore.noHealth ? L10n.s("È ciò che la tua IA legge prima di farti domande, insieme ai fatti degli ultimi 90 giorni. Nessun voto: solo le tue parole. Il Diario resta nella sua sezione, con i suoi permessi.") : L10n.s("È ciò che la tua IA legge prima di farti domande, insieme ai fatti degli ultimi 90 giorni. Nessun voto: solo le tue parole. Salute e Diario restano nelle loro sezioni, con i loro permessi."))
                if exists && !confirmed {
                    MoreNote(text: String(localized: "Scritto da \(writtenBy ?? L10n.s("la tua IA")), da confermare: leggilo, correggilo se serve, poi conferma."))
                    MoreButton(title: "Conferma così com'è", style: .primary) {
                        // I campi non si ricaricano: una correzione non ancora salvata resta dov'è.
                        if core.perform("brain.profile.confirm") != nil { confirmed = true }
                    }.padding(.top, 8)
                }
            }
            fields {
            field("I tuoi obiettivi", text: $goals,
                  prompt: "Dove vuoi arrivare, con le tue parole. Per esempio una gara, una forza, una costanza.")
            field("Punti fermi", text: $nonNegotiables,
                  prompt: "Ciò che non si tocca: sonno, giorni liberi, orari, cibi che non vuoi.")
            field("Contesto", text: $context,
                  prompt: "Vita e allenamento: lavoro, palestra, attrezzatura, tempi reali della settimana.")
            }
            MoreButton(title: exists ? "Salva le modifiche" : "Salva il profilo", style: .primary) {
                var args: [String: Any] = [
                    "preview": false,
                    "goals": goals,
                    "non_negotiables": nonNegotiables,
                    "context": context,
                ]
                if !exists { args["interview_at"] = core.today }
                // Se il salvataggio non riesce (per esempio testo troppo lungo) ciò che è scritto resta nei campi.
                if core.perform("brain.profile.save", args) != nil { load() }
            }.padding(.top, 12)
            MoreNote(text: "Puoi anche dettarlo: chiedi alla tua IA «intervistami e salva il mio profilo». WellCraft le chiede di mostrarti prima l'anteprima e di aspettare la tua conferma; poi lo confermi qui. Puoi chiederle anche di correggerlo o cancellarlo.")
            if exists {
                MoreButton(title: "Cancella il profilo", style: .text) { askingDelete = true }
                    .padding(.top, 4)
                    .confirmationDialog("Cancellare il profilo?", isPresented: $askingDelete, titleVisibility: .visible) {
                        Button("Cancella", role: .destructive) {
                            core.perform("brain.profile.delete", ["preview": false])
                            load()
                        }
                        Button("Annulla", role: .cancel) {}
                    } message: {
                        Text("Obiettivi, punti fermi e contesto si cancellano da tutti i dispositivi. Allenamenti e pasti restano.")
                    }
            }
        }
        .onAppear { if !loaded { load(); loaded = true } }
        #if os(macOS)
        .deskUnsaved(loaded && saved != [goals, nonNegotiables, context])
        #endif
    }

    /// I tre campi uno sotto l'altro; affiancati in un riquadro largo.
    private func fields<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        ((inline ?? 0) >= 760 ? AnyLayout(HStackLayout(alignment: .top, spacing: 28)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))) { c() }
    }

    private func field(_ title: String, text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            MoreLabel(text: title)
            MoreCard(pad: true, spacing: 0) {
                TextEditor(text: text)
                    .todayFont(15)
                    .frame(minHeight: 88)
                    // Dentro un riquadro del Mac non c'è la scheda attorno: il campo si vede dal suo fondo.
                    .scrollContentBackground(inline == nil ? .automatic : .hidden)
                    .padding(inline == nil ? 0 : 8)
                    .background(inline == nil ? .clear : CraftTheme(dark: scheme == .dark).ink.opacity(scheme == .dark ? 0.09 : 0.05), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel(L10n.s(title))
                    .accessibilityHint(L10n.s(prompt))
                if text.wrappedValue.isEmpty {
                    MoreNote(text: prompt)
                }
            }
        }
    }

    private func load() {
        let p = core.get("brain.profile.get")
        exists = p["exists"].bool
        confirmed = p["confirmed"].bool
        writtenBy = p["written_by"].string
        goals = p["goals"].str
        nonNegotiables = p["non_negotiables"].str
        context = p["context"].str
        saved = [goals, nonNegotiables, context]
    }
}
