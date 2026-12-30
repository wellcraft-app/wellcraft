#if DEBUG && os(macOS) && WC_REFERTI
import SwiftUI
import AppKit

/// Quanto copia bene l'IA vera, su referti inventati con le risposte giuste a parte: `--desk-referti-veri <cartella di referti-di-prova.py>`.
/// Per ogni file: quanti valori giusti, quanti sbagliati, quanti lasciati vuoti.
extension MacDeskCheck {
    static func realReports() async {
        guard let path = CraftLaunch.value("--desk-referti-veri"), let raw = try? Data(contentsOf: URL(fileURLWithPath: path).appendingPathComponent("giusti.json")), let right = try? JSONSerialization.jsonObject(with: raw) as? [String: [String: Any]] else { check("referti veri: manca la cartella", false); return }
        let files = ((try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path).appendingPathComponent("referti"), includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        let ai = Assistant.shared, q = DocQueue.shared
        // L'interruttore della copia di prova parte spento: qui si accende per i soli referti inventati, e alla fine torna spento.
        UserDefaults.standard.set(true, forKey: LabRead.key); defer { UserDefaults.standard.removeObject(forKey: LabRead.key) }
        func plain(_ s: String) -> String { s.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "µ", with: "u").replacingOccurrences(of: "μ", with: "u") }
        for kind in AssistantKind.allCases where CraftLaunch.value("--finta-\(kind.rawValue)") != nil {
            core.perform("settings.set_many", ["values": AIPermits.allOff]); allow(["health"])
            ai.use(kind); UserDefaults.standard.set(true, forKey: "assistant.checked.\(kind.rawValue)"); await ai.look()
            check("\(kind.name): può leggere i referti", DocQueue.reads(.health, ai, core))
            guard DocQueue.reads(.health, ai, core) else { continue } // Senza lettura il conto direbbe solo «vuoti».
            nav.show(.healthOverview); await wait(1); q.take(files, area: .health, core: core); await wait(1)
            let began = Date(); q.read(.health, ai: ai, core: core); await wait(1)
            for _ in 0..<900 where q.reading != nil || q.list(.health, core).contains(where: { $0["state"].str == "waiting" }) { await wait(1); if q.reading == nil && Date().timeIntervalSince(began) > 20 { break } }
            print("   \(kind.name): letti in \(Int(Date().timeIntervalSince(began))) s"); var bad = 0
            for d in q.list(.health, core) {
                let stem = (d["original"].str as NSString).deletingPathExtension
                guard let r = right[stem], let rows = r["rows"] as? [[String: Any]] else { check("\(kind.name): non riconosco \(stem)", false); continue }
                var good = 0, wrong: [String] = [], empty = 0
                for x in rows {
                    let name = x["name"] as? String ?? "", v = x["value"] as? String, unit = x["unit"] as? String ?? ""
                    let got = d["items"].array.first { $0["name"].str.lowercased() == name.lowercased() }, said = got?["value_text"].str ?? ""
                    if said.isEmpty { if v == nil { good += 1 } else { empty += 1 } }
                    else if let v, plain(said) == plain(v), plain(got?["unit"].str ?? "") == plain(unit) { good += 1 }
                    else { wrong.append("\(name): \(said) \(got?["unit"].str ?? "") invece di \(v ?? "vuoto") \(unit)") }
                }
                let day = d["date"].str == r["date"] as? String ? "data giusta" : "data «\(d["date"].str)»"
                print("   \(kind.name) · \(stem): \(good) giusti, \(wrong.count) sbagliati, \(empty) vuoti, \(day), stato \(d["state"].str)"); wrong.forEach { print("      \($0)") }; bad += wrong.count
            }
            check("\(kind.name): nessun valore sbagliato (\(bad))", bad == 0); check("\(kind.name): prima di «Ho controllato» nessun valore è entrato", core.get("labs.list").array.allSatisfy { $0["source"].str != "ai" })
            snap("referti-veri-\(kind.rawValue)"); q.undo(.health, core); await wait(1)
        }
        core.perform("settings.set_many", ["values": AIPermits.allOff])
    }
}
#endif
