#if os(iOS) && canImport(ActivityKit)
import ActivityKit
import Foundation

// Attività in tempo reale della seduta (Dynamic Island e schermata di blocco).
// File condiviso fra l'app e l'estensione `WellCraftSeduta`: i due devono vedere la stessa struttura.
// Nessun gruppo app (l'account Apple gratuito non lo permette): lo stato passa tutto da qui, e i conti alla rovescia
// li fa il sistema con le date (`Text(timerInterval:)`), così l'attività va avanti anche con l'app chiusa.

struct SedutaAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var exercise: String
        var setText: String
        var done: Int
        var total: Int
        /// Inizio «fittizio» (adesso meno il tempo trascorso): il sistema conta in avanti da qui.
        var elapsedStart: Date
        var paused: Bool
        /// Secondi trascorsi, per mostrarli fermi quando la seduta è in pausa.
        var pausedElapsed: Int
        /// Fine del recupero in corso, o nil.
        var restEnd: Date?
        var restTotal: Int
        /// Secondi mancanti del recupero in pausa, o nil. Facoltativo: un'attività nata con la versione di prima non ce l'ha.
        var restPaused: Int?
    }
    var title: String
}
#endif
