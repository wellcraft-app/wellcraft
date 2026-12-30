#if os(macOS) || !WC_STORE
import SwiftUI

// Salute dentro Oggi: la voce del sonno nella checklist.
// Sta in un file `Health…` perché la build Store toglie dal pacchetto i testi usati solo qui (scripts/chiavi-solo-salute.py).

enum HealthToday {
    static let sleepItem = "Sonno registrato"
}
#endif
