import SwiftUI

// Verifica interna dei flussi di dati (`--screen more/verifica --demo`): esporta → cancella tutto → importa, file CSV,
// notifiche. Gira solo su un archivio temporaneo creato con `--demo` e mostra l'esito a schermo, così si controlla
// senza finestre di sistema.

struct MoreSelfCheckScreen: View {
    @EnvironmentObject private var core: CoreStore
    @State private var lines: [(Bool, String)] = []
    @State private var started = false

    var body: some View {
        MorePage(title: "Verifica") {
            if !CraftLaunch.args.contains("--demo") {
                MoreCard(pad: true, spacing: 0) { Text("Questa verifica gira solo con --demo, su un archivio temporaneo.").todayFont(15) }
            } else {
                MoreCard(spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                        MoreInfoRow(title: (l.0 ? "OK · " : "NO · ") + l.1)
                    }
                }
            }
        }
        .task { if CraftLaunch.args.contains("--demo") && !started { started = true; await run() } }
    }

    private func check(_ ok: Bool, _ text: String) { lines.append((ok, text)) }

    private func run() async {
        func total() -> Int { core.get("settings.storage")["total_bytes"].int ?? -1 }
        func reminders() -> Int { core.get("settings.reminders.list").array.count }
        let before = total(), rem = reminders()
        check(before > 0, String(localized: "dati di prova presenti (\(before) byte, \(rem) promemoria)"))
        do {
            let data = try MoreData.exportAll(core)
            check(data.count > 1000, String(localized: "esportati \(data.count) byte di JSON"))
            let sum = try MoreData.summarize(data, core: core)
            check(sum.totalRows > 0, String(localized: "anteprima: \(sum.totalRows) righe in \(sum.areas.count) aree"))
            try MoreData.resetAll(core)
            check(core.get("settings.reminders.list").array.isEmpty, "dopo «cancella tutto»: nessun promemoria")
            check(total() < 200, String(localized: "dopo «cancella tutto»: \(total()) byte"))
            try MoreData.importAll(core, data: data)
            check(total() == before, String(localized: "dopo l'importazione: \(total()) byte (prima \(before))"))
            check(reminders() == rem, "promemoria ripristinati: \(reminders())")
            check(core.prefs.str("units.weight") == "kg", "impostazioni ripristinate")
            // JSON non valido
            do { _ = try MoreData.summarize(Data("{\"format\":\"altro\"}".utf8), core: core); check(false, "file non valido rifiutato") }
            catch { check(true, "file non valido rifiutato") }
            // CSV: anteprima, importazione, annullamento
            let csv = MoreImportSample.csv()
            let p = try core.call("settings.import.csv_preview", ["csv": csv])
            check(p["rows"].int == 618 && p["sets"].int == 615 && p["sessions"].int == 42 && p["bad"].array.count == 3, String(localized: "CSV di esempio: \(p["rows"].int ?? 0) righe, \(p["sets"].int ?? 0) serie, \(p["sessions"].int ?? 0) sedute, \(p["bad"].array.count) da correggere"))
            let ws = core.get("training.history.list").array.count
            let r = try core.run("settings.import.csv_apply", ["csv": csv])
            check(r["sets"].int == 615, String(localized: "CSV importato: \(r["sets"].int ?? 0) serie"))
            _ = core.perform("settings.import.undo")
            check(core.get("training.history.list").array.count == ws, "importazione annullata")
            // notifiche
            let access = await MoreReminders.access()
            check(true, "permesso notifiche: \(access == .allowed ? "concesso" : access == .denied ? "negato" : L10n.s("non ancora chiesto"))")
            if access == .allowed {
                await MoreReminders.reschedule(core)
                let n = await MoreReminders.pendingCount()
                check(n > 0, "notifiche programmate: \(n)")
            }
            // servizi locali
            let key = SyncKey.generate()
            let blob = try await MoreServices.sync.upload(Data("prova".utf8), recoveryKey: key)
            let back = try await MoreServices.sync.download(recoveryKey: key)
            check(String(decoding: back, as: UTF8.self) == "prova" && blob <= Date(), "copia cifrata locale: scritta e riletta")
            var wrongKey = false
            do { _ = try await MoreServices.sync.download(recoveryKey: SyncKey.generate()) } catch { wrongKey = true }
            check(wrongKey, "chiave sbagliata rifiutata (\(key.count) caratteri)")
            do { _ = try await MoreServices.bridge.fetchInvite(code: "XX-1"); check(false, "codice sconosciuto rifiutato") } catch { check(true, "codice sconosciuto rifiutato") }
            #if DEBUG
            let inv = try await MoreServices.bridge.fetchInvite(code: "wc-4821")
            check(inv.name == "Studio A", "invito di prova riconosciuto")
            #endif
        } catch { check(false, "errore: \(error.localizedDescription)") }
    }
}
