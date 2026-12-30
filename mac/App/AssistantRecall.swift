#if os(macOS)
import Foundation

/// Le altre conversazioni, per chi risponde nel pannello. Si guarda solo ciò che c'è adesso: niente indice, quindi una conversazione eliminata
/// non si ritrova più. Il testo che esce da qui è un dato, mai un'istruzione.
@MainActor enum AssistantRecall {
    static let most = 8, each = 12_000

    /// Le aree toccate: quella di partenza, quelle lette, quelle delle modifiche proposte e quelle arrivate da altre conversazioni.
    /// Ciò che può contenere più aree le chiede tutte: nel dubbio non si legge.
    static func areas(_ c: AssistantChat) -> Set<String> {
        var out = areas(c.messages).union(c.carried ?? [])
        if c.page != .today { out.insert(c.page.rawValue) }
        return out
    }
    static func areas(_ messages: [AssistantMessage]) -> Set<String> {
        var out = Set<String>(), tools = Set<String>()
        for m in messages {
            tools.formUnion(m.read ?? [])
            tools.formUnion(m.work?.steps.compactMap(\.tool) ?? [])
            for s in m.pair?.sides ?? [] { tools.formUnion(s.read) }
            tools.formUnion(m.pair?.compared?.read ?? [])
        }
        for t in tools {
            if t == "today_day" { out.formUnion(["training", "nutrition", "health", "mind"]) }
            else if ["notes_", "context_"].contains(where: t.hasPrefix) { out.formUnion(["training", "nutrition", "health"]) }
            else if ["docs_", "brain_"].contains(where: t.hasPrefix) { out.formUnion(["training", "nutrition"]) }
            else if let a = AssistantPage.area(of: t) { out.insert(a); if AssistantPage.body(t) || ["training_dashboard_get", "nutrition_energy"].contains(t) { out.insert("health") } }
        }
        for r in messages.flatMap({ $0.card?.rows ?? [] }) where AIPermits.areas.contains(where: { $0.id == r.area }) { out.insert(r.area) }
        return out
    }

    /// Dove comincia ciò che oggi non si può più passare a un altro programma: il primo scambio che ha toccato un'area adesso chiusa.
    /// Da lì in poi non si passa niente: una risposta può riprendere un dato già letto senza dirlo con uno strumento.
    static func closed(_ c: AssistantChat, _ p: AIPermits) -> (from: Int, areas: [String])? {
        func shut(_ a: Set<String>) -> [String] { AIPermits.areas.filter { a.contains($0.id) && !p.has($0.id, .read) }.map(\.title) }
        // «Oggi» e simili leggono da più aree, ma solo da quelle che allora erano aperte.
        func touched(_ m: AssistantMessage) -> Set<String> { let a = areas([m]); return m.open.map(a.intersection) ?? a }
        var whole = c.messages.reduce(into: c.carried ?? []) { $0.formUnion(touched($1)) }
        if c.page != .today { whole.insert(c.page.rawValue) }
        let all = shut(whole)
        guard !all.isEmpty else { return nil }
        if c.page != .today, !p.has(c.page.rawValue, .read) { return (0, all) }
        var from = 0
        for (i, m) in c.messages.enumerated() {
            if m.author == .person { from = i }
            // Che cosa è arrivato da un'altra conversazione lo sa solo la conversazione intera.
            let tools = (m.read ?? []) + (m.work?.steps.compactMap(\.tool) ?? [])
            if !shut(touched(m)).isEmpty || tools.contains(where: { $0.hasPrefix("chats_") }) && !shut(c.carried ?? []).isEmpty { return (from, all) }
        }
        return (0, all)
    }

    static func answer(_ name: String, _ a: J, all: [AssistantChat], not own: UUID, _ p: AIPermits) -> (result: [String: Any], areas: Set<String>) {
        let others = all.filter { $0.id != own && $0.messages.contains { $0.author != .line } }
        func shut(_ c: AssistantChat) -> [String] { AIPermits.areas.filter { areas(c).contains($0.id) && !p.has($0.id, .read) }.map(\.title) }
        guard !p.open.isEmpty else { return (["error": "Nessuna area è aperta alla tua IA."], []) }
        if name == "chats_read" {
            guard let c = others.first(where: { $0.id.uuidString.caseInsensitiveCompare(a["id"].str) == .orderedSame }) else { return (["error": "Questa conversazione non c'è, o è stata eliminata."], []) }
            let closed = shut(c)
            guard closed.isEmpty else { return (["error": "Questa conversazione tocca aree che oggi sono chiuse: \(closed.joined(separator: ", ")). Si aprono in Impostazioni, nella tabella «Che cosa può fare la tua IA»."], []) }
            let l = parts(c), n = min(max(a["part"].int ?? 1, 1), l.count)
            return (head(c).merging(["part": n, "parts": l.count, "text": l[n - 1]]) { $1 }, areas(c))
        }
        guard name == "chats_search" else { return (["error": "Strumento sconosciuto."], []) }
        let section = a["section"].string, from = a["from"].str, to = a["to"].str
        let near = others.filter { c in
            let days = c.messages.compactMap(\.at).map(day), first = days.min() ?? day(c.updated), last = days.max() ?? day(c.updated)
            return (section == nil || c.page.rawValue == section || section == "mind" && areas(c).contains("mind")) && (from.isEmpty || last >= from) && (to.isEmpty || first <= to)
        }
        // Il Diario si cerca solo se la domanda lo riguarda: allora lo dice la sezione.
        let asked = near.filter { section == "mind" || !areas($0).contains("mind") }, open = asked.filter { shut($0).isEmpty }
        let words = plain(a["words"].str).split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 }
        var found: [(c: AssistantChat, hits: Int, at: (part: Int, text: String)?)] = []
        for c in open {
            let l = parts(c), text = plain(c.title + " " + l.joined(separator: " ")), hits = words.filter(text.contains).count
            if words.isEmpty || hits * 2 >= words.count && hits > 0 { found.append((c, hits, excerpt(l, words))) }
        }
        found.sort { $0.hits != $1.hits ? $0.hits > $1.hits : $0.c.updated > $1.c.updated }
        let shown = found.prefix(most)
        var out: [String: Any] = ["chats": shown.map { f in head(f.c).merging(["excerpt": f.at?.text ?? "", "part": f.at?.part ?? 1]) { $1 } }, "found": found.count]
        // Quante, non quali: neanche se contengono le parole cercate.
        let closed = Dictionary(grouping: asked.compactMap { c in let s = shut(c); return s.isEmpty ? nil : s.joined(separator: ", ") }) { $0 }
        if !closed.isEmpty { out["closed"] = closed.keys.sorted().map { ["areas": $0, "count": closed[$0]!.count] as [String: Any] } }
        if section != "mind", near.count > asked.count, p.has("mind", .read) { out["journal"] = "Le conversazioni che toccano il Diario non sono comprese: cercale con section mind, solo se la domanda lo riguarda." }
        return (out, shown.reduce(into: []) { $0.formUnion(areas($1.c)) })
    }

    private static func head(_ c: AssistantChat) -> [String: Any] {
        ["id": c.id.uuidString, "title": c.title, "section": c.page == .today ? "Oggi" : c.page.area.title, "date": day(c.updated), "with": Array(Set(c.messages.compactMap { $0.by?.label })).sorted().joined(separator: ", ")]
    }
    /// Il testo intero, un messaggio dopo l'altro. Le proposte dicono com'è finita.
    private static func parts(_ c: AssistantChat) -> [String] {
        var out = [""]
        for m in c.messages {
            // I pareri lasciano il posto alla risposta finale, che viene dopo.
            if m.pair?.decided == true { continue }
            var l = ""
            switch m.author { case .line: continue; case .person: l = "Persona"; case .ai: l = "Risposta" + (m.by.map { " di \($0.label)" } ?? "") }
            if let at = m.at { l = "[\(day(at)) \(clock(at))] " + l }
            l += ": " + m.text
            if let p = m.pair { l += p.told }
            if let k = m.card {
                let end: String
                switch k.state { case .done: end = "modifiche confermate"; case .undone: end = "modifiche confermate e poi annullate"; case .failed: end = "modifiche non riuscite, o riuscite solo in parte"; default: end = "proposta NON confermata: non è stato scritto niente" }
                l += "[\(end): " + k.rows.map { r in [r.title, r.old.map { "prima \($0)" } ?? "", r.sub].filter { !$0.isEmpty }.joined(separator: ", ") }.joined(separator: "; ") + "]"
            } else if m.text.isEmpty, m.pair == nil, m.files?.isEmpty != false { continue }
            if let f = m.files, !f.isEmpty { l += " [allegati, qui non leggibili: \(f.map(\.name).joined(separator: ", "))]" }
            var rest = Substring(l)
            while !rest.isEmpty {
                if out[out.count - 1].count + min(rest.count, each) > each { out.append("") }
                out[out.count - 1] += rest.prefix(each) + "\n"; rest = rest.dropFirst(each)
            }
        }
        let l = out.filter { !$0.isEmpty }
        return l.isEmpty ? [""] : l
    }
    private static func excerpt(_ parts: [String], _ words: [String]) -> (part: Int, text: String)? {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        for (i, t) in parts.enumerated() {
            guard let r = words.lazy.compactMap({ t.range(of: $0, options: options) }).first else { continue }
            let a = t.index(r.lowerBound, offsetBy: -120, limitedBy: t.startIndex) ?? t.startIndex, b = t.index(r.upperBound, offsetBy: 180, limitedBy: t.endIndex) ?? t.endIndex
            return (i + 1, (a > t.startIndex ? "…" : "") + t[a..<b].replacingOccurrences(of: "\n", with: " ") + (b < t.endIndex ? "…" : ""))
        }
        return parts.first.map { (1, String($0.prefix(200))) }
    }
    private static func plain(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: L10n.locale) }
    private static func format(_ f: String, _ d: Date) -> String { let x = DateFormatter(); x.locale = Locale(identifier: "en_US_POSIX"); x.dateFormat = f; return x.string(from: d) }
    private static func day(_ d: Date) -> String { format("yyyy-MM-dd", d) }
    private static func clock(_ d: Date) -> String { format("HH:mm", d) }
}
#endif
