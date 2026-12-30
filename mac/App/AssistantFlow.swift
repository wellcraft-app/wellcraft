#if os(macOS)
import SwiftUI

// Il testo che scorre e il lavoro che si vede. I programmi mandano pezzi irregolari: qui entrano in coda ed escono a passo costante,
// a parole intere, senza righe che saltano né segni di formattazione a metà. La conversazione salvata ha sempre il testo intero.

/// Un testo che arriva a pezzi e si mostra a passo costante.
@MainActor final class AssistantFlow: ObservableObject {
    /// Il messaggio (o il passo) che si sta scrivendo.
    private(set) var id: UUID?
    private(set) var full = ""
    /// Ciò che si vede adesso, già sistemato, e quanti caratteri in fondo stanno ancora comparendo.
    @Published private(set) var shown = ""
    @Published private(set) var fresh = 0
    /// La coda è vuota e il testo è finito: chi guarda può passare a quello salvato.
    @Published private(set) var settled = true
    private var ended = false
    private var at = 0.0, speed = 60.0
    private var size = 0
    private var clock: Timer?
    private var last = Date()
    static var calm: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || CraftMotion.reduced }

    func begin(_ id: UUID) { stop(); self.id = id; full = ""; size = 0; shown = ""; fresh = 0; at = 0; speed = 60; ended = false; settled = false; said = 0 }
    func add(_ s: String) { full += s; size = full.count; run() }
    /// Il testo intero, quando il programma lo rimanda da capo: vale questo.
    func set(_ s: String) { full = s; size = s.count; at = min(at, Double(size)); run() }
    func end() { guard !settled else { return }; ended = true; run() }
    func stop() { clock?.invalidate(); clock = nil; if !settled { settled = true } }
    deinit { clock?.invalidate() }

    private func run() {
        guard id != nil else { return }
        if Self.calm { at = Double(size); show(); if ended { stop() }; return }
        guard clock == nil else { return }
        last = Date()
        let c = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(c, forMode: .common); clock = c
    }
    private func tick() {
        let now = Date(), dt = min(0.1, now.timeIntervalSince(last)); last = now
        let left = Double(size) - at
        // Con più testo in coda si accelera, piano; a risposta finita la coda si svuota in meno di un secondo.
        let want = ended ? max(260, left * 5) : max(70, left * 2.2)
        speed += (want - speed) * min(1, dt * 8)
        at = min(Double(size), at + speed * dt)
        if left <= 0 {
            if fresh > 0 { fresh = max(0, fresh - 3) } else { show(); if ended { stop() } else { clock?.invalidate(); clock = nil } }
            return
        }
        show()
    }
    private func show() {
        let cut = Self.stable(full, Int(at), ended: ended && Int(at) >= size)
        guard cut != shown else { return }
        let grown = cut.count - shown.count
        shown = cut
        fresh = Self.calm ? 0 : min(24, max(0, fresh / 2 + grown))
    }

    /// Dove si può fermare chi legge: a fine parola; elenchi, tabelle e codice entrano a righe o blocchi interi.
    nonisolated static func stable(_ s: String, _ n: Int, ended: Bool) -> String {
        if ended { return s }
        guard n > 0, !s.isEmpty else { return "" }
        let end = s.index(s.startIndex, offsetBy: n, limitedBy: s.endIndex) ?? s.endIndex
        let start = s[..<end].lastIndex(of: "\n").map { s.index(after: $0) } ?? s.startIndex
        func close(_ from: String.Index) -> String.Index? { s[from...].firstIndex(of: "\n") }
        // Dentro un blocco di codice: tutto o niente.
        let fences = s[..<end].components(separatedBy: "```").count - 1
        if fences % 2 == 1, let open = s[..<end].range(of: "```", options: .backwards) {
            guard let shut = s[open.upperBound...].range(of: "```") else { return String(s[..<open.lowerBound]) }
            return String(s[..<shut.upperBound])
        }
        let line = s[start...].prefix { $0 != "\n" }, bare = line.drop { $0 == " " }
        if bare.hasPrefix("|") {
            var from = start
            while from > s.startIndex {   // la prima riga della tabella
                let before = s[..<s.index(before: from)].lastIndex(of: "\n").map { s.index(after: $0) } ?? s.startIndex
                guard s[before...].drop(while: { $0 == " " }).hasPrefix("|"), before < from else { break }
                from = before
            }
            var to = start
            while let e = close(to) {
                let next = s.index(after: e)
                if next == s.endIndex { return String(s[..<from]) }
                if !s[next...].drop(while: { $0 == " " }).hasPrefix("|") { return String(s[..<e]) }
                to = next
            }
            return String(s[..<from])
        }
        let list = bare.range(of: "^([-*•]|[0-9]{1,3}[.)]) ", options: .regularExpression) != nil
        // Un segno d'elenco appena cominciato, un titolo o una riga di trattini: si aspetta di sapere che cos'è.
        if list || bare.hasPrefix("#") || (!bare.isEmpty && bare.count < 4 && bare.allSatisfy { "-*•#`0123456789.)".contains($0) }) {
            return close(start).map { String(s[..<$0]) } ?? String(s[..<start])
        }
        if end == s.endIndex || !(s[end].isWhitespace) {
            guard let word = s[start..<end].lastIndex(where: \.isWhitespace) else { return String(s[..<start]) }
            return closed(String(s[..<word]))
        }
        return closed(String(s[..<end]))
    }
    /// Un grassetto o un corsivo non ancora chiuso si chiude qui: così non si vedono gli asterischi e il testo non cambia peso.
    nonisolated static func closed(_ s: String) -> String {
        guard let i = s.range(of: "\n\n", options: .backwards)?.upperBound ?? Optional(s.startIndex) else { return s }
        var tail = String(s[i...]), head = String(s[..<i])
        for mark in ["**", "`"] where (tail.components(separatedBy: mark).count - 1) % 2 == 1 {
            if tail.hasSuffix(mark) { tail.removeLast(mark.count) } else { tail = tail.trimmed() + mark }
        }
        head += tail
        return head
    }

    /// Le frasi finite e non ancora lette, per VoiceOver.
    private var said = 0
    func sentences() -> String? {
        if said > full.count { said = 0 }
        let rest = full.dropFirst(said)
        guard let stop = ended ? rest.indices.last : rest.lastIndex(where: { ".!?\n".contains($0) }) else { return nil }
        let next = rest.index(after: stop)
        // «1.500» o «es.» in mezzo alla frase: serve uno spazio dopo.
        guard ended || next == rest.endIndex || rest[next].isWhitespace || rest[stop] == "\n" else { return nil }
        let out = String(rest[..<next]); said += out.count
        let clean = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }
}
private extension String { func trimmed() -> String { var s = self; while s.last?.isWhitespace == true { s.removeLast() }; return s } }

/// Che cosa ha fatto per rispondere, nell'ordine: ciò che ha pensato (solo il riassunto che dà il programma) e ciò che ha letto.
struct AssistantWork: Codable, Equatable {
    struct Step: Codable, Equatable, Identifiable {
        var id = UUID()
        /// Il riassunto del ragionamento, oppure lo strumento usato.
        var text: String?
        var tool: String?
        var done = false
        /// Il numero che il programma dà a una lettura: serve a sapere quale è finita, non si salva.
        var call: String?
        private enum CodingKeys: String, CodingKey { case id, text, tool, done }
    }
    var steps: [Step] = []
    var seconds = 0
    var over = false
    @MainActor static func sensitive(_ tool: String, _ p: AIPermits) -> Bool {
        if ["health_", "mind_", "sleep_"].contains(where: tool.hasPrefix) { return true }
        // Il riepilogo del giorno e le note possono contenere Salute e Diario, se sono aperti.
        return ["today_day", "notes_list", "context_list", "context_resolve", "chats_search", "chats_read"].contains(tool) && (p.has("health", .read) || p.has("mind", .read))
    }
    var reads: Int { steps.filter { $0.tool != nil && $0.tool != AssistantSetup.propose }.count }
    var thought: Bool { steps.contains { $0.text?.isEmpty == false } }
    /// Dopo Salute o Diario il ragionamento non si mostra: potrebbe commentare ciò che ha letto.
    var quiet = false

    @MainActor var line: String {
        let time = thought ? String(localized: "Ha ragionato per \(max(1, seconds)) s") : String(localized: "Ci ha messo \(max(1, seconds)) s")
        return reads == 0 ? time : time + " · " + (reads == 1 ? L10n.s("1 lettura") : String(localized: "\(reads) letture"))
    }
}

/// Il blocco del lavoro: aperto finché cerca, si ripiega in una riga quando comincia la risposta. Se l'ha aperto la persona, resta aperto.
struct AssistantWorkView: View {
    let work: AssistantWork
    @ObservedObject var flow: AssistantFlow
    /// Mentre la risposta non è ancora cominciata.
    let busy: Bool
    let grew: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var chosen: Bool?
    private var open: Bool { chosen ?? busy }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(AssistantFlow.calm ? nil : DeskMotion.pop) { chosen = !open } } label: {
                HStack(spacing: 6) {
                    Text(busy ? L10n.s("Sto lavorando") : work.line).monospacedDigit()
                    CraftIcon(name: "chev", size: 11).rotationEffect(.degrees(open ? 90 : 0))
                }.todayFont(13).foregroundStyle(t.sub).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(L10n.s(open ? "aperto" : "chiuso"))
            if open {
                VStack(alignment: .leading, spacing: 8) { ForEach(work.steps) { s in step(s, t) } }
                    .padding(.horizontal, 14).padding(.vertical, 11).frame(maxWidth: .infinity, alignment: .leading)
                    .background(t.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 14)).transition(.opacity)
            }
        }
        .animation(AssistantFlow.calm ? nil : DeskMotion.pop, value: busy)
        .onChange(of: flow.shown) { _, _ in grew() }
    }
    @ViewBuilder private func step(_ s: AssistantWork.Step, _ t: CraftTheme) -> some View {
        if let tool = s.tool {
            HStack(spacing: 8) {
                Group { if busy && !s.done { ProgressView().controlSize(.mini) } else { CraftIcon(name: s.done ? "tick" : "x", size: 13) } }.frame(width: 14).accessibilityHidden(true)
                Text(AssistantRead.step(tool, done: s.done)).todayFont(13).fixedSize(horizontal: false, vertical: true)
            }.foregroundStyle(t.sub).accessibilityElement(children: .combine)
        } else if let text = s.text {
            let live = flow.id == s.id && !flow.settled
            AssistantFading(text: live ? flow.shown : text, fresh: live ? flow.fresh : 0, size: 13, color: t.sub)
        }
    }
}

/// Un paragrafo le cui ultime parole stanno ancora comparendo.
struct AssistantFading: View {
    let text: String, fresh: Int, size: CGFloat, color: Color
    var body: some View {
        Text(Self.faded(AssistantText.styled(text), fresh, color)).todayFont(size).lineSpacing(size > 14 ? 3 : 2).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
    static func faded(_ a: AttributedString, _ n: Int, _ c: Color) -> AttributedString {
        guard n > 0 else { return a }
        var a = a, end = a.endIndex
        // Quattro gradini bastano: l'occhio vede una dissolvenza, il Mac disegna quattro pezzi.
        let part = max(1, n / 4)
        for k in 0..<4 where end > a.startIndex {
            let from = a.index(end, offsetByCharacters: -min(part, a.characters.distance(from: a.startIndex, to: end)))
            a[from..<end].foregroundColor = c.opacity(0.25 + 0.2 * Double(k)); end = from
        }
        return a
    }
}

/// Una risposta mentre arriva. La parte già ferma si divide in blocchi una volta sola; si ricalcola solo l'ultimo pezzo.
struct AssistantStreaming: View {
    @ObservedObject var flow: AssistantFlow
    let grew: () -> Void
    var body: some View {
        let (still, tail) = Self.split(flow.shown)
        VStack(alignment: .leading, spacing: 9) {
            if !still.isEmpty { AssistantRich(text: still, still: true).equatable() }
            if !tail.isEmpty { AssistantRich(text: tail, still: true, fresh: flow.fresh).equatable() }
        }
        .onChange(of: flow.shown) { _, _ in grew() }
        // VoiceOver riceve le frasi finite, non ogni parola.
        .accessibilityHidden(true)
    }
    nonisolated static func split(_ s: String) -> (String, String) {
        guard let r = s.range(of: "\n\n", options: .backwards), (s[..<r.lowerBound].components(separatedBy: "```").count - 1) % 2 == 0 else { return ("", s) }
        return (String(s[..<r.lowerBound]), String(s[r.upperBound...]))
    }
}
#endif
