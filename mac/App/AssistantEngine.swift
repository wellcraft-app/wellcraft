#if os(macOS)
import Foundation

// «La tua IA» dentro l'app: il motore comune. L'app avvia il programma ufficiale già installato dalla persona, con
// l'accesso che la persona ci ha fatto: qui non si leggono né si salvano credenziali. Ogni programma ha il suo adattatore.

enum AssistantKind: String, CaseIterable, Codable, Identifiable {
    case claude, chatgpt
    var id: String { rawValue }
    var name: String { self == .claude ? "Claude" : "ChatGPT" }
    var program: String { self == .claude ? "Claude Code" : "Codex" }
    /// Il comando per l'accesso: lo scrive la persona nel Terminale, mai l'app.
    var login: String { self == .claude ? "claude auth login" : "codex login" }
    var site: URL { URL(string: self == .claude ? "https://claude.com/claude-code" : "https://developers.openai.com/codex")! }
    var adapter: any AssistantProgram.Type { self == .claude ? AssistantClaude.self : AssistantCodex.self }
}

/// Perché non si va avanti, in una forma che il pannello sa spiegare.
enum AssistantTrouble: Equatable {
    case missing, loggedOut, offline, limit, busy
    /// Il programma ha caricato qualcosa che non è di WellCraft: ci si ferma.
    case foreign(String)
    /// Il modello scelto non si può usare: non si passa a un altro di nascosto.
    case model
    /// WellCraft si è chiusa mentre rispondeva.
    case interrupted
    case server, sessionLost, stopped, other(String)
}

enum AssistantEvent {
    case session(String)
    /// Un pezzo di testo che si aggiunge, e il blocco intero quando è finito.
    case delta(String), text(String)
    /// Uno strumento che comincia, con il numero che gli dà il programma, e che finisce.
    case tool(String, id: String), toolDone(String)
    /// Il riassunto del ragionamento che il programma decide di dare: un paragrafo nuovo, e i suoi pezzi. Mai il ragionamento grezzo.
    case thinking, thought(String)
    case waiting
    /// Il programma ha riassunto la parte più vecchia per farci stare il resto.
    case compacted
    case done, failed(AssistantTrouble)
}

/// Tutto ciò che serve per un turno. Gli strumenti sono quelli della pagina; il cancello li fa valere nel server.
struct AssistantSetup {
    let server: URL
    let database: String
    let gate: URL
    let tools: [String]
    let system: String
    /// Una cartella vuota per conversazione: il programma non vede altro, e la sua copia della conversazione si toglie da lì.
    let folder: URL
    var pick = AssistantPick(kind: .claude, model: "", name: "")
    /// I file allegati al messaggio di adesso: il programma riceve questi e nessun altro.
    var files: [AssistantFile] = []
    /// Falso dove si legge e basta: lo strumento per proporre modifiche non si offre nemmeno.
    var proposes = true
    var offered: [String] { tools + (proposes ? [Self.propose] : []) }
    var arguments: [String] { ["--db", database, "--confirm", gate.path, "--tools", tools.joined(separator: ",")] }
    static let propose = "proponi_modifiche"
}

/// Un programma di IA. `send` riprende la conversazione indicata, o ne comincia una; gli eventi arrivano sull'attore principale.
@MainActor protocol AssistantProgram: AnyObject {
    init(program: URL)
    static var candidates: [String] { get }
    /// Collegato all'account della persona? Si guarda solo com'è finito il comando: ciò che stampa non si legge.
    static func loggedIn(_ program: URL) async -> Bool
    func send(_ text: String, session: String?, setup: AssistantSetup, on: @escaping (AssistantEvent) -> Void)
    func stop()
    /// Toglie la copia che il programma tiene di una conversazione.
    static func forget(_ program: URL, session: String, folder: URL) async -> Bool
}

enum AssistantPrograms {
    /// Un'app aperta dal Finder non ha il PATH del Terminale: si guarda nei posti dove i programmi si installano.
    @MainActor static func find(_ kind: AssistantKind) -> URL? {
        #if DEBUG
        // I collaudi usano il programma finto (scripts/ia-finta.py) e mai quello vero.
        if let fake = CraftLaunch.value("--finta-\(kind.rawValue)") { return usable(fake) }
        if fakes[kind] != nil { return fakes[kind].flatMap(usable) }
        if CraftLaunch.args.contains("--desk-check") { return nil }
        #endif
        return kind.adapter.candidates.lazy.compactMap(usable).first
    }
    #if DEBUG
    /// Solo per le prove: un percorso vuoto vuol dire «non installato».
    @MainActor static var fakes: [AssistantKind: String] = [:]
    #endif
    private static func usable(_ path: String) -> URL? {
        FileManager.default.isExecutableFile(atPath: path) ? URL(fileURLWithPath: path) : nil
    }
    static func common(_ name: String) -> [String] {
        let home = NSHomeDirectory()
        return ["\(home)/.local/bin/\(name)", "/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)", "\(home)/.npm-global/bin/\(name)", "\(home)/.bun/bin/\(name)", "\(home)/.volta/bin/\(name)"]
    }

    /// L'ambiente dell'app più i percorsi che servono al programma (Node, per chi l'ha installato così).
    static func environment(_ program: URL, _ more: [String: String] = [:]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let own = [program.deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        env["PATH"] = (own + [env["PATH"] ?? ""]).filter { !$0.isEmpty }.joined(separator: ":")
        return env.merging(more) { _, new in new }
    }

    /// La prima riga che stampa un comando breve, come `--version`. Nullo se non riesce.
    static func firstLine(_ program: URL, _ args: [String], seconds: Double = 10) async -> String? {
        await withCheckedContinuation { c in
            let p = Process(), out = Pipe()
            p.executableURL = program; p.arguments = args; p.environment = environment(program)
            p.currentDirectoryURL = FileManager.default.temporaryDirectory
            p.standardInput = FileHandle.nullDevice; p.standardOutput = out; p.standardError = FileHandle.nullDevice
            p.terminationHandler = { p in
                let s = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self)
                c.resume(returning: p.terminationStatus == 0 ? s.split(separator: "\n").first.map(String.init) : nil)
            }
            do { try p.run() } catch { p.terminationHandler = nil; c.resume(returning: nil); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { if p.isRunning { p.terminate() } }
        }
    }

    /// Esegue un comando breve e dice com'è finito. Non legge niente di ciò che stampa.
    static func exitCode(_ program: URL, _ args: [String], env: [String: String] = [:], folder: URL? = nil, seconds: Double = 20) async -> Int32? {
        await withCheckedContinuation { c in
            let p = Process()
            p.executableURL = program; p.arguments = args; p.environment = environment(program, env)
            p.currentDirectoryURL = folder ?? FileManager.default.temporaryDirectory
            p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            p.terminationHandler = { c.resume(returning: $0.terminationReason == .exit ? $0.terminationStatus : nil) }
            do { try p.run() } catch { p.terminationHandler = nil; c.resume(returning: nil); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { if p.isRunning { p.terminate() } }
        }
    }
}

/// Un processo che parla a righe JSON. Le righe arrivano in ordine sull'attore principale; `ended` una volta sola, dopo l'ultima.
@MainActor final class AssistantProcess {
    private let process = Process()
    private let input = Pipe(), output = Pipe(), errors = Pipe()
    private(set) var stopped = false
    /// Le ultime righe d'errore: servono solo a riconoscere il motivo, non si salvano.
    private(set) var stderr = ""
    var line: ((J) -> Void)?
    var ended: ((Int32) -> Void)?
    private var status: Int32?
    /// Uscita ed errori: si aspetta la fine di tutti e due, perché il motivo sta nel secondo.
    private var open = 2
    /// Le scritture escono in ordine da qui: un programma che non legge ferma questa coda, non la finestra.
    private let writing = DispatchQueue(label: "WellCraft.ia.scrittura")
    /// I programmi avviati e non ancora usciti: nessuno si perde di vista, nemmeno dopo aver dato la risposta.
    private static var alive: [ObjectIdentifier: AssistantProcess] = [:]
    static func stopAll() { alive.values.forEach { $0.stop() } }

    init(_ program: URL, _ args: [String], env: [String: String], folder: URL) {
        process.executableURL = program; process.arguments = args; process.currentDirectoryURL = folder
        process.environment = AssistantPrograms.environment(program, env)
        process.standardInput = input; process.standardOutput = output; process.standardError = errors
        // Scrivere a un programma già chiuso deve dare un errore, non fermare WellCraft.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    }

    func start() throws {
        let lines = LineBuffer()
        output.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil }
            let whole = lines.add(d)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                for l in whole { if let v = try? JSONSerialization.jsonObject(with: l) { self.line?(J(v)) } }
                if d.isEmpty { self.open -= 1; self.finish() }
            } }
        }
        errors.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                if d.isEmpty { self.open -= 1; self.finish() } else { self.stderr = String((self.stderr + String(decoding: d, as: UTF8.self)).suffix(4000)) }
            } }
        }
        process.terminationHandler = { [weak self] p in
            let code = p.terminationStatus
            DispatchQueue.main.async { MainActor.assumeIsolated {
                if let self { Self.alive[ObjectIdentifier(self)] = nil }
                self?.status = code; self?.finish()
                // Un figlio rimasto vivo può tenere aperta l'uscita: non si aspetta all'infinito.
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated { self?.open = 0; self?.finish() } }
            } }
        }
        do { try process.run() } catch {
            output.fileHandleForReading.readabilityHandler = nil; errors.fileHandleForReading.readabilityHandler = nil
            process.terminationHandler = nil; line = nil; ended = nil
            throw error
        }
        Self.alive[ObjectIdentifier(self)] = self
    }

    private func finish() {
        guard open <= 0, let status, let done = ended else { return }
        ended = nil; line = nil
        done(status)
    }

    func write(_ text: String) { put(Data(text.utf8)) }
    private func put(_ d: Data) { let h = input.fileHandleForWriting; writing.async { try? h.write(contentsOf: d) } }
    func send(_ message: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else { return }
        put(d + Data([10]))
    }
    func closeInput() { let h = input.fileHandleForWriting; writing.async { try? h.close() } }

    /// Ha dato la risposta: esce da solo in pochi istanti. Se no, si ferma.
    func leave() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { MainActor.assumeIsolated { if self.process.isRunning { self.stop() } } }
    }

    /// Ferma solo il processo avviato da qui.
    func stop() {
        stopped = true
        guard process.isRunning else { return }
        process.terminate()
        let p = process
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
    }
}

/// Le righe intere di un flusso che arriva a pezzi.
final class LineBuffer: @unchecked Sendable {
    private var rest = Data()
    func add(_ d: Data) -> [Data] {
        rest.append(d)
        var out: [Data] = []
        while let i = rest.firstIndex(of: 10) { out.append(Data(rest[rest.startIndex..<i])); rest = Data(rest[(i + 1)...]) }
        if d.isEmpty, !rest.isEmpty { out.append(rest); rest = Data() }
        return out.filter { !$0.isEmpty }
    }
}
#endif
