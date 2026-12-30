import SwiftUI

// Rotte dell'area Altro e sistema: ogni schermata sotto la radice si apre con router.open("id")
// (pagina, barra nascosta) o router.show("id") (foglio).
//
// Id (gli sNN seguono le sezioni di «Altro v6»; le varianti sNx sono gli altri stati dello stesso HTML):
//   ingresso            Altro (radice)                     s2, s2b  primo avvio · s2g, s2g:<passo>  guida
//   aspetto, unita      impostazioni                       s3, s3b            privacy e dati, conferma «cancella tutto»
//   s3c                 registro delle uscite              s4, s4f            importa ed esporta, esporta un'area
//   importa             importazione dal file scelto       s4b–s4e            stati di confronto: anteprima, avanzamento, esito, errore
//   s5, s5q             promemoria, ore di silenzio        promemoria:<id|nuovo>  modifica di un promemoria
//   s6, s6b, s6c, s6d   Apple Salute: prima, collegata, nessun dato, negata
//   s7, s7b, s7c, s7d   sincronizzazione: offerta, attiva, chiave, conflitto       account
//   s8, s8b, s8c        MCP: spento, acceso, registro      consensi, eliminati, conferma       professionisti, pro:<codice>, s9d (codice)
//   s9, invito:<codice>, s9b:<codice>   invito e accesso ai dati      licenze  fonti, licenze, aiuto

struct MoreScreen: View {
    let id: String
    @EnvironmentObject private var core: CoreStore

    private var arg: String { id.split(separator: ":", maxSplits: 1).dropFirst().first.map(String.init) ?? "" }

    var body: some View {
        switch id.split(separator: ":").first.map(String.init) ?? id {
        case "ingresso", "s1": MoreView()
        case "aspetto": MoreAppearanceScreen()
        case "unita": MoreUnitsScreen()
        case "s2": MoreOnboardingScreen(step: 0)
        case "s2b": MoreOnboardingScreen(step: 1)
        case "s2c": MoreOnboardingScreen(step: 2)
        case "s2d": MoreOnboardingScreen(step: 3)
        case "s2g": GuideScreen(start: GuideStep(rawValue: arg))
        case "s3": MorePrivacyScreen()
        case "s3b": MorePrivacyScreen(confirming: true)
        case "s3c": MoreExitsScreen()
        case "s4": MoreTransferScreen()
        case "s4-prova": MoreTransferScreen(onlyDemo: true)
        case "s4f": MoreAreaExportScreen()
        case "importa": MoreLiveImportScreen()
        case "s4b": MoreImportFlow(session: .sample(.preview))
        case "s4c": MoreImportFlow(session: .sample(.running(410, 615)))
        case "s4d": MoreImportFlow(session: .sample(.done))
        case "s4e": MoreImportFlow(session: .sample(.failed("Nel file manca la colonna «data». Non è stato salvato nulla.")))
        case "s5": MoreRemindersScreen()
        case "s5q": MoreQuietHoursSheet()
        case "promemoria": MoreReminderEditor(target: arg)
        #if !WC_STORE
        case "s6": MoreHealthLinkScreen()
        case "s6b": MoreHealthLinkScreen(forced: .linked)
        case "s6c": MoreHealthLinkScreen(forced: .noData)
        case "s6d": MoreHealthLinkScreen(forced: .denied)
        #endif
        case "collega": MoreConnectScreen()
        case "profilo": AthleteBrainScreen()
        case "sync": MoreSyncDevicesScreen()
        case "sync-unisciti": MoreSyncJoinScreen()
        case "account-chiudi": MoreCloseAccountScreen()
        case "sync-versioni": MoreSyncReviewScreen()
        case "copia": MoreDataCopyScreen()
        case "copia-recupera": MoreRecoverScreen()
        case "s7": MoreSyncScreen()
        case "s7a": MoreSyncScreen(forced: .offer)
        case "s7b": MoreSyncScreen(forced: .active)
        case "s7d": MoreSyncConflictScreen(conflict: .sample) { _ in }
        case "s7c": MoreRecoveryKeyScreen()
        case "account": MoreAccountScreen()
        case "s8", "s8a", "s8b": MoreMCPScreen()
        case "s8c": MoreMCPLogScreen()
        case "consensi": MoreConsentsScreen()
        case "eliminati": MoreTrashScreen()
        case "note-ia": MoreContextScreen()
        case "professionisti": MoreProsScreen()
        case "pro": MoreProDetailScreen(code: arg)
        #if DEBUG
        case "s9": MoreInviteScreen(code: "WC-4821")
        case "s9e": MoreProDetailScreen(code: "WC-4821", sample: true)
        #endif
        case "invito": MoreInviteScreen(code: arg)
        case "s9b": MoreProAccessScreen(code: arg)
        case "s9d": MoreInviteCodeScreen()
        case "licenze": MoreAboutScreen()
        case "librerie": MoreLibrariesScreen()
        case "verifica": MoreSelfCheckScreen()
        default:
            MorePage(title: "Non trovata") { MoreCard(pad: true, spacing: 0) { Text("Questa schermata non esiste: \(id)").todayFont(15) } }
        }
    }
}
