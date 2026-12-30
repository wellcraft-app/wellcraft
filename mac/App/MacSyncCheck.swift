#if os(macOS)
#if DEBUG
import Foundation
import AppKit

/// Prova della sincronizzazione senza finestra, solo con dati inventati: `--db <file> --sync-check <casella> --sync-code <file>`,
/// token della casella in WC_CHECK_TOKEN. Le credenziali restano in memoria: il Portachiavi non si tocca.
enum MacSyncCheck {
    static func runIfRequested() {
        guard let url = CraftLaunch.value("--sync-check"), let out = CraftLaunch.value("--sync-code"),
              CraftLaunch.value("--db") != nil, let token = ProcessInfo.processInfo.environment["WC_CHECK_TOKEN"] else { return }
        SyncKeychain.memory = [:]
        Task { @MainActor in
            let m = SyncModel.shared
            do {
                _ = CoreStore.shared.perform("nutrition.foods.save", ["name": "Da Desk inventato", "kcal": 11])
                _ = try await m.createGroup(hostHere: false, address: "", port: 0, remote: url, ownerToken: token)
                await m.syncNow()
                print("SYNC", m.message ?? "-", "|", m.shortStatus)
                let server = try m.parse(code: try await m.pairingCode(peer: "server"))
                let phoneCode = try await m.pairingCode()
                let phone = try m.parse(code: phoneCode)
                print("CODICE server →", server.relay, "| iPhone →", phone.relay)
                try phoneCode.write(toFile: out, atomically: true, encoding: .utf8)
                for _ in 0..<40 where !FileManager.default.fileExists(atPath: out + ".fatto") { try await Task.sleep(nanoseconds: 500_000_000) }
                await m.syncNow()
                let got = CoreStore.shared.get("nutrition.foods.search", ["q": "Da iPhone inventato"]).array.contains { $0["name"].str == "Da iPhone inventato" }
                print("RITORNO", m.message ?? "-", "| alimento dell'iPhone visto in Desk:", got)
            } catch { print("ERRORE", error.localizedDescription) }
            exit(0)
        }
    }
}
#endif
#endif
