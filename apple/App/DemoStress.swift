#if DEBUG
import Foundation

/// Casi difficili sui dati inventati di `--demo`: nomi al limite di lunghezza e tante voci. Si accende con `--lunghi`.
enum DemoStress {
    static let on = CraftLaunch.args.contains("--lunghi")
    /// Ottanta caratteri, il massimo che il nucleo accetta per esercizi, schede e giorni; una parola è lunghissima.
    static func long(_ name: String) -> String { String("\(name) con presa supina intercostalissimevolmente alternata su panca inclinata a trenta gradi".prefix(80)).trimmingCharacters(in: .whitespaces) }

    static func fill(_ run: (String, [String: Any]) throws -> J) {
        func go(_ cmd: String, _ a: [String: Any]) { do { _ = try run(cmd, a) } catch { print("LUNGHI \(cmd): \(error)") } }
        func list(_ cmd: String, _ a: [String: Any] = [:]) -> [J] {
            guard let r = try? run(cmd, a) else { print("LUNGHI \(cmd): non si legge"); return [] }
            return r.array
        }
        func rename(_ all: [J], _ key: String, _ save: String, extra: [String: Any] = [:]) {
            for e in all { go(save, e.dict.filter { !($0.value is NSNull) }.merging(extra) { _, b in b }.merging([key: long(e[key].str)]) { _, b in b }) }
        }
        for e in list("training.exercises.list").prefix(60) {
            var d = e.dict.filter { !($0.value is NSNull) }; d["name"] = long(e["name"].str); d["short"] = nil; d["unilateral"] = e["unilateral"].bool
            go("training.exercises.save", d)
        }
        for p in list("training.programs.list") {
            guard let full = try? run("training.programs.get", ["id": p["id"].int ?? 0]) else { continue }
            var d = full.dict; d["name"] = long(p["name"].str)
            d["days"] = full["days"].array.map { x -> [String: Any] in var y = x.dict; y["name"] = long(x["name"].str); return y }
            go("training.programs.save", d)
        }
        rename(list("nutrition.foods.list", ["scope": "all"]).filter { $0["id"].int != nil }, "name", "nutrition.foods.save")
        rename(list("health.appointments.list"), "title", "health.appointments.save", extra: ["place": long("Poliambulatorio inventato"), "professional": long("Specialista")])
        rename(list("health.documents.list"), "title", "health.documents.save", extra: ["facility": long("Laboratorio inventato")])
        rename(list("health.deadlines.list"), "title", "health.deadlines.save")
        let food = list("nutrition.foods.list", ["scope": "all"]).first { $0["id"].int != nil }?["id"].int ?? 1
        go("nutrition.diary.add", ["date": "2026-12-04", "meal": "Pranzo", "items": (0..<14).map { _ in ["food_id": food, "grams": 4321.5] as [String: Any] }])
        let kind = list("health.documents.list").first?["kind"].str ?? ""
        for n in 1...40 {
            let day = String(format: "2026-%02d-%02d", n > 20 ? 12 : 11, (n - 1) % 20 + 6)
            go("health.appointments.save", ["title": long("Visita \(n)"), "starts_at": "\(day)T09:30:00"])
            go("health.documents.save", ["title": long("Prova \(n)"), "kind": kind, "date": "2026-10-\(String(format: "%02d", n % 28 + 1))"])
        }
    }
}
#endif
