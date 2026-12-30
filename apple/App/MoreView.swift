import SwiftUI

// Impostazioni, prima «Altro»: (schermata «ingresso» dell'area, Altro v6 · s1).

struct MoreView: View {
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var sync = SyncModel.shared

    var body: some View {
        let _ = CraftPerf.body("altro")
        let p = core.prefs
        let rem = core.get("settings.reminders.summary")
        MorePage(title: "Impostazioni", kind: .root) {
            MoreCard(spacing: 6) {
                MoreRow(icon: "link", title: "La tua IA", value: p.bool("mcp.enabled") ? L10n.s("Acceso") : L10n.s("Spento"), dense: true) { router.open("s8") }
                MoreRow(icon: "list", title: "Registro della tua IA", dense: true) { router.open("s8c") }
                MoreRow(icon: "doc", title: "Il tuo profilo", detail: "Obiettivi e punti fermi, per la tua IA", dense: true) { router.open("profilo") }
                MoreRow(icon: "sync", title: "Sincronizzazione", detail: sync.shortStatus, dense: true) { router.open("sync") }
            }.padding(.bottom, 12)
            MoreCard(spacing: 0) {
                MoreRow(icon: "aspect", title: "Aspetto", value: p.schemeTitle, dense: true) { router.open("aspetto") }
                MoreRow(icon: "ruler", title: "Unità", value: p.unitsSummary, dense: true) { router.open("unita") }
                MoreRow(icon: "bell", title: "Promemoria", value: Self.reminderValue(rem), dense: true) { router.open("s5") }
            }
            MoreLabel(text: "I tuoi dati")
            MoreCard(spacing: 6) {
                MoreRow(icon: "shield", title: "Dati sul telefono", dense: true) { router.open("s3") }
                MoreRow(icon: "lock", title: "Permessi e informativa", dense: true) { router.open("consensi") }
                MoreRow(icon: "swap", title: "Importa ed esporta", dense: true) { router.open("s4") }
            }
            if !CraftStore.hidesUnfinished {
                MoreLabel(text: "Collegamenti")
                MoreCard(spacing: 6) {
                    // La schermata promette anche la scrittura, che non è costruita. La lettura vera sta in Salute › Misure.
                    if !CraftStore.noHealth { MoreRow(icon: "health", title: "Apple Salute", value: !p.bool("health.linked") ? L10n.s("Non collegata") : p.bool("health.denied") ? L10n.s("Non consentita") : L10n.s("Collegata"), dense: true) { router.open("s6") } }
                    MoreRow(icon: "people", title: "Professionisti", value: Self.prosValue(MorePros.list(core)), dense: true) { router.open("professionisti") }
                }
            }
            MoreLabel(text: "Informazioni")
            MoreCard(spacing: 6) {
                MoreRow(icon: "doc", title: "Fonti e licenze", dense: true) { router.open("licenze") }
                MoreSuggestionRow()
            }
        }
        .onAppear { sync.reload() }
    }

    static func reminderValue(_ s: J) -> String {
        let n = s["active"].int ?? 0
        if !(s["enabled"].bool) { return "Spenti" }
        return n == 0 ? L10n.s("Nessuno") : n == 1 ? L10n.s("1 attivo") : String(localized: "\(n) attivi")
    }
    static func prosValue(_ l: [MoreProfessional]) -> String {
        l.isEmpty ? L10n.s("Nessuno") : l.count == 1 ? l[0].name : String(localized: "\(l.count) studi")
    }
}
