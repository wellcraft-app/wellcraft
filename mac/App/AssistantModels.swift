#if os(macOS)
import Foundation

/// Un modello, con il nome che gli dà il suo programma.
struct AssistantModel: Codable, Hashable, Identifiable {
    /// Ciò che si passa al programma. Vuoto: quello che il programma usa di suo.
    let id: String
    let name: String
    var efforts: [String] = []
    /// L'impegno che il programma dichiara come normale, se lo dice.
    var effort: String?
}
/// Chi risponde: programma, modello e impegno. Sta nella conversazione e in ogni risposta.
struct AssistantPick: Codable, Hashable {
    var kind: AssistantKind
    var model: String
    var name: String
    var effort: String?
    var label: String { name.isEmpty ? kind.name : "\(kind.name) · \(name)" }
}

/// I modelli fra cui scegliere. Il primo è quello che la persona usa oggi.
@MainActor enum AssistantModels {
    /// Claude, i nomi brevi: portano sempre all'ultima versione. Quale sia lo dice il programma a ogni risposta (`learn`); prima il nome è senza numero.
    private static let short = ["sonnet", "opus", "fable", "haiku"]
    /// Claude, le versioni precise, con quella di Claude Code da cui esistono. Fonti nella documentazione di Claude Code e nel programma
    /// 2.1.327, lette il 29-12-2026: dove la documentazione non dice da quando, vale la versione controllata.
    private static let exact: [(id: String, from: String)] = [
        ("claude-sonnet-5-6", "2.1.354"), ("claude-opus-5-6", "2.1.354"), ("claude-fable-5-2", "2.1.321"), ("claude-haiku-5-5", "2.1.327"),
        ("claude-sonnet-5-5", "2.1.327"), ("claude-opus-5-5", "2.1.327"), ("claude-fable-5-1", "2.1.257"), ("claude-fable-5", "2.1.327"), ("claude-sonnet-5", "2.1.327"), ("claude-opus-5", "2.1.327"),
        ("claude-opus-4-8", "2.1.327"), ("claude-opus-4-7", "2.1.327"), ("claude-opus-4-6", "2.1.327"), ("claude-sonnet-4-6", "2.1.327"), ("claude-opus-4-5", "2.1.327"), ("claude-haiku-4-5", "2.1.327"),
    ]
    /// La versione di Claude Code su questo Mac. Vuota: non si sa, e si offrono i soli nomi brevi.
    private(set) static var version = ""
    private static func has(_ v: String) -> Bool { !version.isEmpty && version.compare(v, options: .numeric) != .orderedAscending }
    /// Falso: Opus 5.6 e Sonnet 5.6 ci sono, ma questo programma non li conosce ancora.
    static var current: Bool { version.isEmpty || has("2.1.354") }

    private static func efforts(_ id: String) -> [String] {
        switch id {
        case "claude-opus-4-5", "claude-haiku-4-5": return []
        case "claude-opus-4-6", "claude-sonnet-4-6": return ["low", "medium", "high", "max"]
        default: return ["low", "medium", "high", "xhigh", "max"]
        }
    }
    /// «claude-opus-5-6» → «Opus 5.6». Un nome che non è fatto così resta com'è.
    static func named(_ id: String) -> String {
        guard !short.contains(id) else { return id.capitalized }
        let p = bare(id).split(separator: "-").map(String.init)
        guard p.count > 2, p[0] == "claude", p[2...].allSatisfy({ Int($0) != nil }) else { return id }
        return p[1].capitalized + " " + p[2...].joined(separator: ".")
    }
    /// Senza la data in fondo né «[1m]».
    private static func bare(_ id: String) -> String { id.replacingOccurrences(of: #"(\[1m\])$"#, with: "", options: .regularExpression).replacingOccurrences(of: #"-\d{8}$"#, with: "", options: .regularExpression) }

    private static let learnedKey = "assistant.claude.alias"
    /// Nome breve → versione che ha risposto. Vale per la versione del programma che l'ha detto: dopo un aggiornamento si reimpara.
    private static var learned: [String: String] {
        let d = UserDefaults.standard.dictionary(forKey: learnedKey) as? [String: String] ?? [:]
        return !version.isEmpty && d["programma"] == version ? d : [:]
    }
    /// L'inizio di ogni risposta dice quale modello è partito.
    static func learn(_ asked: String, _ model: String, _ program: String) {
        if !program.isEmpty { version = program }
        guard short.contains(asked), model.hasPrefix("claude-"), !version.isEmpty else { return }
        var d = learned; d["programma"] = version; d[asked] = bare(model)
        UserDefaults.standard.set(d, forKey: learnedKey)
    }

    private static func claude(_ saved: String?) -> [AssistantModel] {
        let known = learned
        var all = short.map { a in AssistantModel(id: a, name: named(known[a] ?? a), efforts: efforts(known[a] ?? a)) }
        // La stessa versione due volte no, a meno che la persona abbia scelto proprio quella.
        all += exact.filter { m in m.id == saved || has(m.from) && !short.contains { known[$0] == m.id } }.map { AssistantModel(id: $0.id, name: named($0.id), efforts: efforts($0.id)) }
        if let saved, !saved.isEmpty, !all.contains(where: { $0.id == saved }) { all.append(AssistantModel(id: saved, name: named(saved), efforts: efforts(saved))) }
        return all
    }
    static func isShort(_ m: AssistantModel) -> Bool { short.contains(m.id) }
    /// ChatGPT: li elenca il programma (`model/list`), una volta per avvio.
    private static var codex: [AssistantModel] = []

    static func list(_ k: AssistantKind) -> [AssistantModel] {
        k == .claude ? claude(saved(k)) : codex.isEmpty ? [AssistantModel(id: "", name: "")] : codex
    }
    private static func saved(_ k: AssistantKind) -> String? { UserDefaults.standard.string(forKey: "assistant.model.\(k.rawValue)") }
    static func load(_ k: AssistantKind) async {
        fromStart()
        if k == .claude, version.isEmpty, let p = AssistantPrograms.find(k), let v = await AssistantPrograms.firstLine(p, ["--version"])?.split(separator: " ").first, v.first?.isNumber == true { version = String(v) }
        guard k == .chatgpt, codex.isEmpty, let p = AssistantPrograms.find(k) else { return }
        codex = await AssistantCodex.models(p)
    }
    private static var readAt = Date.distantPast
    /// Claude Code si aggiorna anche mentre WellCraft è aperta: la versione si rilegge tornando nell'app e aprendo il menu dei modelli. Vero se è cambiata.
    static func reread(every seconds: Double = 20) async -> Bool {
        guard Date().timeIntervalSince(readAt) >= seconds, let p = AssistantPrograms.find(.claude) else { return false }
        readAt = Date()
        guard let v = await AssistantPrograms.firstLine(p, ["--version"])?.split(separator: " ").first.map(String.init), v.first?.isNumber == true, v != version else { return false }
        version = v; return true
    }

    // MARK: Le nuove chat

    /// Prima qui stava l'ultimo modello usato, non una scelta: la prima volta si torna al nome breve.
    static func fromStart(_ d: UserDefaults = .standard) {
        guard !d.bool(forKey: "assistant.defaults") else { return }
        d.set(true, forKey: "assistant.defaults")
        for k in AssistantKind.allCases { d.removeObject(forKey: "assistant.model.\(k.rawValue)") }
        for k in d.dictionaryRepresentation().keys where k.hasPrefix("assistant.effort.") { d.removeObject(forKey: k) }
    }
    /// Il modello voluto per una sola sezione. Senza, vale quello di tutte.
    static func own(_ p: AssistantPage) -> AssistantPick? {
        guard let d = UserDefaults.standard.data(forKey: "assistant.section.\(p.rawValue)"), var x = try? JSONDecoder().decode(AssistantPick.self, from: d) else { return nil }
        if let m = list(x.kind).first(where: { $0.id == x.model }) { x.name = m.name }
        return x
    }
    static func setOwn(_ p: AssistantPage, _ x: AssistantPick?) { UserDefaults.standard.set(x.flatMap { try? JSONEncoder().encode($0) }, forKey: "assistant.section.\(p.rawValue)") }
    /// Il modello scelto che il programma non elenca più. Finché l'elenco non è arrivato non si sa.
    static func gone(_ k: AssistantKind) -> String? {
        guard k == .chatgpt, !codex.isEmpty, let s = saved(k), !s.isEmpty, !codex.contains(where: { $0.id == s }) else { return nil }
        return s
    }

    #if DEBUG
    static func forgetList() { codex = []; version = ""; UserDefaults.standard.removeObject(forKey: learnedKey) }
    #endif

    /// Il predefinito di ogni programma, con il suo impegno.
    static func remembered(_ k: AssistantKind) -> AssistantPick {
        let all = list(k), saved = Self.saved(k)
        return pick(k, all.first { $0.id == saved } ?? all[0])
    }
    static func pick(_ k: AssistantKind, _ m: AssistantModel) -> AssistantPick {
        let e = UserDefaults.standard.string(forKey: "assistant.effort.\(k.rawValue).\(m.id)")
        return AssistantPick(kind: k, model: m.id, name: m.name, effort: e.flatMap { m.efforts.contains($0) ? $0 : nil })
    }
    static func remember(_ p: AssistantPick) {
        let d = UserDefaults.standard
        fromStart()
        d.set(p.model, forKey: "assistant.model.\(p.kind.rawValue)")
        d.set(p.effort, forKey: "assistant.effort.\(p.kind.rawValue).\(p.model)")
    }
    static func effortName(_ e: String) -> String {
        switch e {
        case "none", "minimal": return L10n.s("Minimo"); case "low": return L10n.s("Basso"); case "medium": return L10n.s("Medio"); case "high": return L10n.s("Elevato")
        case "xhigh": return L10n.s("Molto alto"); case "max": return L10n.s("Massimo"); default: return e.capitalized
        }
    }
}
#endif
