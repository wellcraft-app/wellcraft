#if os(macOS)
import Foundation

/// Una domanda sola a uno dei programmi, su un file, senza conversazione: per «Riordina» e, nella copia di prova, per i referti.
/// Il programma vede solo quel file e uno strumento di lettura, non può scrivere, e alla fine la sua copia si toglie.
@MainActor final class AITurn {
    private var program: (any AssistantProgram)?
    private var gate: AssistantGate?
    private var folder: URL?
    private var session: String?
    let pick: AssistantPick
    private(set) var text = ""
    /// Gli strumenti usati, nell'ordine.
    private(set) var read: [String] = []
    private var open = false
    private let grown: (String) -> Void
    private let done: (AssistantTrouble?) -> Void

    init(_ pick: AssistantPick, grown: @escaping (String) -> Void = { _ in }, done: @escaping (AssistantTrouble?) -> Void) { self.pick = pick; self.grown = grown; self.done = done }

    func send(_ prompt: String, system: String, tool: String, file: URL, named: String, ai: Assistant, core: CoreStore) {
        guard let path = AssistantPrograms.find(pick.kind) else { return done(.missing) }
        guard MacLocalAI.ready, let f = try? ai.folder(UUID()), let g = try? AssistantGate() else { return done(.server) }
        folder = f; gate = g
        g.asked = { $0.answer(.no) }   // qui non si scrive niente
        let taken: AssistantFile
        do { taken = try AssistantFile.take(file, f, named: named) } catch { clean(); return done(.other(error.localizedDescription)) }
        run(path, prompt, system, [tool], [taken], f, g, core)
    }
    /// La stessa cosa con più strumenti e con gli allegati di una conversazione. La cartella è comunque sua: Claude toglie tutto ciò che
    /// riguarda una cartella, e in quella della conversazione cancellerebbe anche lei.
    func ask(_ prompt: String, system: String, tools: [String], files: [AssistantFile], from talk: URL, ai: Assistant, core: CoreStore) {
        guard let path = AssistantPrograms.find(pick.kind) else { return done(.missing) }
        guard MacLocalAI.ready, let f = try? ai.folder(UUID()), let g = try? AssistantGate() else { return done(.server) }
        folder = f; gate = g
        g.asked = { $0.answer(.no) }
        run(path, prompt, system, tools, files.compactMap { try? AssistantFile.take($0.url(talk), f, named: $0.name) }, f, g, core)
    }
    private func run(_ path: URL, _ prompt: String, _ system: String, _ tools: [String], _ files: [AssistantFile], _ f: URL, _ g: AssistantGate, _ core: CoreStore) {
        let p = pick.kind.adapter.init(program: path)
        program = p
        p.send(prompt, session: nil, setup: AssistantSetup(server: MacLocalAI.tool, database: core.openedPath, gate: g.folder, tools: tools, system: system, folder: f, pick: pick, files: files, proposes: false)) { [weak self, weak p] e in
            guard let self, let p, self.program === p else { return }
            switch e {
            case .session(let s): self.session = s
            case .delta(let t): if !self.open { self.open = true; if !self.text.isEmpty { self.text += "\n\n" } }; self.text += t; self.grown(self.text)
            case .text(let t): if !self.open, !t.isEmpty { self.text += (self.text.isEmpty ? "" : "\n\n") + t; self.grown(self.text) }; self.open = false
            case .tool(let t, _): if !self.read.contains(t) { self.read.append(t) }; self.text = ""; self.open = false   // ciò che ha detto prima di guardare non fa parte del risultato
            case .waiting, .compacted, .thinking, .thought, .toolDone: break
            case .done: self.finish(self.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .server : nil)
            case .failed(let w): self.finish(w)
            }
        }
    }
    func stop() { program?.stop() }
    private func finish(_ w: AssistantTrouble?) { text = text.trimmingCharacters(in: .whitespacesAndNewlines); clean(); done(w) }
    /// La copia che il programma tiene e la cartella del turno si tolgono subito: non è una conversazione.
    private func clean() {
        gate?.close(); gate = nil; program = nil
        guard let f = folder else { return }
        folder = nil
        let s = session, k = pick.kind
        Task { if let s, let p = AssistantPrograms.find(k) { _ = await k.adapter.forget(p, session: s, folder: f) }; try? FileManager.default.removeItem(at: f) }
    }
}
#endif
