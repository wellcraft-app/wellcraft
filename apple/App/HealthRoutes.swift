#if os(macOS) || !WC_STORE
import SwiftUI

// Rotte dell'area Salute: ogni schermata sotto la radice si apre con router.open("id")
// (pagina, barra nascosta) o router.show("id") (foglio).
//
// Gli id sono quelli delle sezioni di «Salute v6» (s2, s2b…); l'ingresso è la radice dell'area.
// Un record si indica dopo i due punti: "s3:12" è il documento 12. Senza record vale un esempio
// coerente con i dati di prova, così `--screen health/s3` mostra la schermata del design.
//
//   s1/ingresso  Ingresso            s5   Prepara la visita (s5:<appuntamento>)
//   s2  Fascicolo                    s5b  Esporta in PDF (foglio)
//   s2b Cerca (s2b:<testo>)          s5c  Aggiungi domanda o sintomo (foglio)
//   s2c Importa un documento (foglio) s5d Documenti da portare (foglio)
//   s2d Modifica documento (foglio)  s6   Misure (s6:<tipo>)
//   s3  Documento (s3:<id>)          s6a  Nuova misura (foglio, s6a:<tipo>) · s6e Modifica misura (s6e:<id>)
//                                    s6s  Modifica una notte (foglio, s6s:<giorno del risveglio>)
//   s3b Condividi (foglio)           s6n  Nuova nota (foglio) · s6m Modifica nota (s6m:<id>)
//   s3c Documento condiviso          s7   Scadenze · s7a Scadenza (foglio, s7a o s7a:<id>)
//   s4  Appuntamenti                 s8   Consensi (s8:<id>) · s8b Firma (foglio) · s8c Registro e revoca
//   s4b Appuntamento (foglio, s4b o s4b:<id>)  s8d Conferma della revoca (foglio) · s8n Nuovo consenso (foglio)
//   s8r Registro degli accessi (pagina: tutto ciò che è uscito dal telefono e le revoche)
//   s9  Primo uso, fascicolo vuoto

struct HealthRoute {
    let base: String
    let arg: String?
    var id: Int? { arg.flatMap { Int($0) } }
    init(_ raw: String) {
        let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
        base = parts.first ?? raw
        arg = parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil
    }
}

struct HealthScreen: View {
    let id: String
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        screen.onAppear {
            // Solo per le catture con --demo e --snapshot (stati «dopo la firma» del design).
            switch HealthRoute(id).base {
            case "s3c", "s8c", "s8d": HealthDemoPrep.signed(core)
            case "s8b": HealthDemoPrep.signDraft()
            default: break
            }
        }
    }

    @ViewBuilder private var screen: some View {
        let r = HealthRoute(id)
        switch r.base {
        case "ingresso", "s1": HealthView()
        case "s9": HealthView()
        case "s2": HealthDocumentsScreen()
        case "s2b": HealthSearchScreen(initial: r.arg ?? "")
        case "s2c": HealthImportScreen(routeID: id)
        case "s2d": HealthDocumentEditScreen(routeID: id, documentID: r.id)
        case "s3", "s3c": HealthDocumentScreen(documentID: r.id, preferShared: r.base == "s3c")
        case "s3b": HealthShareScreen(routeID: id, documentID: r.id)
        case "s4": HealthAppointmentsScreen()
        case "s4b": HealthAppointmentFormScreen(routeID: id, appointmentID: r.id)
        case "s5": HealthPrepScreen(appointmentID: r.id)
        case "s5b": HealthExportScreen(routeID: id, appointmentID: r.id)
        case "s5c": HealthPrepAddScreen(routeID: id, appointmentID: r.id)
        case "s5d": HealthPrepDocumentsScreen(routeID: id, appointmentID: r.id)
        case "s6": HealthMeasuresScreen(kind: r.arg)
        case "s6a": HealthMeasureFormScreen(routeID: id, kind: r.arg ?? "", measurementID: nil)
        case "s6e": HealthMeasureFormScreen(routeID: id, kind: "", measurementID: r.id)
        case "s6s": HealthMeasureFormScreen(routeID: id, kind: "sleep", measurementID: nil, night: r.arg)
        case "s6n": HealthNoteFormScreen(routeID: id, noteID: nil)
        case "s6m": HealthNoteFormScreen(routeID: id, noteID: r.id)
        case "s7": HealthDeadlinesScreen()
        case "s7a": HealthDeadlineFormScreen(routeID: id, deadlineID: r.id)
        case "s8", "s8c": HealthConsentsScreen(arg: r.arg)
        case "s8e": HealthConsentDocsScreen(routeID: id, consentID: r.id)
        case "s8b": HealthSignScreen(routeID: id, consentID: r.id)
        case "s8d": HealthRevokeScreen(routeID: id, consentID: r.id)
        case "s8n": HealthConsentFormScreen(routeID: id)
        case "s8r": HealthAccessLogScreen()
        // Mai la radice: senza barra e senza «Indietro» non se ne uscirebbe.
        default: HealthPage(title: "Non trovata") { HealthCard(padding: EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)) { Text("Questa schermata non esiste: \(id)").todayFont(15) } }
        }
    }
}
#endif
