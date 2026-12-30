import SwiftUI

// Stati di Oggi: primo avvio, giornata vuota, errore.

/// Primo avvio: archivio senza dati. Tre inviti verso le aree e «Più tardi».
struct TodayFirstRunCard: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }
    @State private var confirmDemo = false
    /// Un'area che la persona ha spento non si propone.
    private func on(_ a: CraftArea) -> Bool { core.get("settings.get", ["key": "areas.\(a.rawValue)"])["value"].string != "false" }

    var body: some View {
        CraftCard {
            VStack(alignment: .leading, spacing: 4) {
                Text("Comincia da qui").todayFont(20, .semibold).accessibilityAddTraits(.isHeader)
                Text("Non c'è ancora niente da mostrare. Aggiungi qualcosa e la giornata prende forma.")
                    .todayFont(15).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
                if on(.nutrition) { invite(.nutrition, "Aggiungi un pasto", "Registra cosa mangi e vedi le kcal sull'obiettivo") { router.go(.nutrition, "aggiungi") } }
                if on(.training) { invite(.training, "Crea una scheda", "La prossima seduta comparirà qui") { router.go(.training, "nuovo") } }
                if !CraftStore.noHealth, on(.health) { invite(.health, "Apri Salute", "Appuntamenti, documenti e scadenze") { router.go(.health, "s2") } }
                invite(.more, "Carica i dati di prova", "Una giornata inventata per provare l'app; si cancellano da Impostazioni") {
                    confirmDemo = true
                }
                Button { core.perform("today.first_run.done") } label: {
                    Text("Più tardi").todayFont(15, .medium).foregroundStyle(t.sub)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle(scale: 1)).padding(.top, 4)
            }
        }
        .confirmationDialog("Caricare i dati di prova?", isPresented: $confirmDemo, titleVisibility: .visible) {
            Button("Sostituisci con i dati di prova", role: .destructive) {
                do { try MoreData.loadDemo(core) } catch let e as CoreFailure { core.failure = e } catch {}
            }
            Button("Annulla", role: .cancel) {}
        } message: { Text("I dati di prova prendono il posto dell'archivio attuale. L'app prova prima a salvarne una copia di sicurezza.") }
    }

    private func invite(_ area: CraftArea, _ title: String, _ detail: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                CraftIcon(name: area.icon, size: 20).foregroundStyle(t.accent(area))
                    .frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s(title)).todayFont(15, .medium)
                    Text(L10n.s(detail)).todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").todayFont(12, .semibold).foregroundStyle(t.sub).accessibilityHidden(true)
            }.padding(.vertical, 4).frame(minHeight: 44).contentShape(Rectangle()).overlay(alignment: .top) { t.rule.frame(height: 1) }
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityElement(children: .combine)
    }
}

/// Giornata senza pasti, sedute o appuntamenti: invito a registrare un pasto.
struct TodayEmptyDay: View {
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Niente in programma oggi").todayFont(15, .medium)
            Text("\(CraftStore.noHealth ? L10n.s("Pasti e sedute") : L10n.s("Pasti, sedute e appuntamenti")) del giorno compariranno qui sulla linea del tempo.")
                .todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            Button { router.go(.nutrition, "aggiungi") } label: {
                Text("Aggiungi un pasto").todayFont(15, .medium).foregroundStyle(t.accent(.nutrition))
                    .frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle(scale: 1))
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8).overlay(alignment: .top) { t.rule.frame(height: 1) }
    }
}

/// Errore di lettura (archivio che non si apre o nucleo che non risponde).
struct TodayErrorCard: View {
    @Environment(\.colorScheme) private var scheme
    let message: String
    var retry: () -> Void
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    var body: some View {
        CraftCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Non riesco a mostrare la giornata").todayFont(20, .semibold).accessibilityAddTraits(.isHeader)
                Text(L10n.s(message)).todayFont(15).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                Text("I tuoi dati restano sul dispositivo. Riprova; se non passa, controlla l'archivio in Impostazioni.")
                    .todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                TodayButton(title: "Riprova", action: retry).padding(.top, 4)
            }
        }
    }
}
