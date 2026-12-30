#if os(macOS)
import Foundation

/// Codex, il programma di ChatGPT, attraverso `codex app-server`: JSON-RPC a righe su stdio.
/// Un processo per turno; la conversazione si riprende con `thread/resume`.
@MainActor final class AssistantCodex: AssistantProgram {
    private let program: URL
    private var rpc: CodexRPC?
    private var stopped = false
    init(program: URL) { self.program = program }

    static var candidates: [String] { AssistantPrograms.common("codex") + ["/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"] }
    static func loggedIn(_ program: URL) async -> Bool { await AssistantPrograms.exitCode(program, ["login", "status"]) == 0 }

    /// Un nome diverso da quello del collegamento esterno («wellcraft»), che non ha la conferma dell'app e qui si spegne.
    static let server = "wellcraft_desk"
    private static let off = ["shell_tool", "unified_exec", "apps", "hooks", "multi_agent", "goals", "memories", "view_image", "plugins", "remote_plugin",
                              "browser_use", "computer_use", "in_app_browser", "code_mode.enabled", "skill_mcp_dependency_install", "sleep_tool"]
    /// Ciò che un turno non deve mai fare: se compare, ci si ferma.
    private static let forbidden: Set<String> = ["commandExecution", "fileChange", "webSearch", "imageView", "dynamicToolCall", "collabToolCall"]

    /// Una stringa JSON è anche una stringa TOML.
    private static func toml(_ v: Any) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: [v], options: [.withoutEscapingSlashes])) ?? Data()
        return String(String(decoding: d, as: UTF8.self).dropFirst().dropLast())
    }
    /// `-c` prima di `app-server`: `--ignore-user-config` è documentata solo per `codex exec`. I server della persona si spengono per nome.
    static func arguments(_ setup: AssistantSetup?, others: [String]) -> [String] {
        var c = off.map { "features.\($0)=false" } + ["web_search=\"disabled\"", "project_doc_max_bytes=0", "notify=[]", "history.persistence=\"none\"",
                 // Il modello accende da sé gli altri agenti anche con `multi_agent` spento: li toglie solo questa. Prova: scripts/prova-codex-strumenti.py
                 "agents.enabled=false", "skills.include_instructions=false", "model_reasoning_summary=\"auto\"", "skills.bundled.enabled=false", "analytics.enabled=false"]
        c += others.map { "mcp_servers.\($0).enabled=false" }
        if let setup {
            let s = "mcp_servers.\(server)."
            c += ["command=" + toml(setup.server.path), "args=" + toml(setup.arguments), "enabled_tools=" + toml(setup.offered),
                  // Le scritture le trattiene il server, fino a 10 minuti: qui niente doppia domanda e un tempo più lungo.
                  "default_tools_approval_mode=\"approve\"", "tool_timeout_sec=900", "startup_timeout_sec=30", "required=true"].map { s + $0 }
            c.append("developer_instructions=" + toml(setup.system))
        }
        return c.flatMap { ["-c", $0] } + ["app-server"]
    }

    func send(_ text: String, session: String?, setup: AssistantSetup, on: @escaping (AssistantEvent) -> Void) {
        stopped = false
        Task {
            var why: AssistantTrouble?
            do { try await turn(text, session, setup, on) } catch { why = (error as? CodexRPC.Failure)?.trouble ?? .server }
            rpc?.close(); rpc = nil
            if let why { on(.failed(stopped ? .stopped : why)) } else { on(.done) }
        }
    }

    private func turn(_ text: String, _ session: String?, _ setup: AssistantSetup, _ on: @escaping (AssistantEvent) -> Void) async throws {
        // Primo avvio: solo per sapere come si chiamano gli altri server della persona. Il resto della configurazione non si guarda.
        let look = try await open(Self.arguments(nil, others: []), setup.folder)
        let account = try await look.request("account/read", ["refreshToken": false])
        guard !account["account"].isNull || account["requiresOpenaiAuth"].raw as? Bool == false else { throw CodexRPC.Failure(.loggedOut) }
        let names = try await look.request("config/read", ["includeLayers": false])["config"]["mcp_servers"].dict.keys.sorted()
        look.close()
        if let odd = names.first(where: { $0.isEmpty || !$0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") } }) { throw CodexRPC.Failure(.foreign(odd)) }
        if stopped { throw CodexRPC.Failure(.stopped) }

        let r = try await open(Self.arguments(setup, others: names.filter { $0 != Self.server }), setup.folder)
        var thread: J
        // I limiti si ridichiarano anche riprendendo: non ci si fida di ciò che il programma ha conservato.
        var limits: [String: Any] = ["cwd": setup.folder.path, "approvalPolicy": "never", "sandbox": "read-only"]
        if !setup.pick.model.isEmpty { limits["model"] = setup.pick.model }
        if let session { thread = try await r.request("thread/resume", limits.merging(["threadId": session, "excludeTurns": true]) { a, _ in a }, lost: true) }
        else { thread = try await r.request("thread/start", limits.merging(["serviceName": "wellcraft"]) { a, _ in a }) }
        thread = thread["thread"]
        let id = thread["id"].str
        let servers = try await r.request("mcpServerStatus/list", ["threadId": id, "detail": "toolsAndAuthOnly"])
        // Uno spento può restare nell'elenco, senza strumenti: conta chi ne offre.
        let list = servers["data"].array
        if let other = list.first(where: { $0["name"].str != Self.server && !($0["tools"].dict.isEmpty && $0["tools"].array.isEmpty) }) { throw CodexRPC.Failure(.foreign(other["name"].str)) }
        guard list.contains(where: { $0["name"].str == Self.server }) else { throw CodexRPC.Failure(.server) }
        on(.session(id))

        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            var open = true
            let end: (AssistantTrouble?) -> Void = { t in
                guard open else { return }
                open = false
                if let t { c.resume(throwing: CodexRPC.Failure(t)) } else { c.resume() }
            }
            r.closed = { end($0) }
            r.notice = { method, p in
                switch method {
                case "item/reasoning/summaryPartAdded": on(.thinking)
                case "item/reasoning/summaryTextDelta": on(.thought(p["delta"].str))
                case "item/agentMessage/delta": on(.delta(p["delta"].str))
                case "item/started", "item/completed":
                    let item = p["item"], type = item["type"].str
                    if type == "contextCompaction", method == "item/completed" { on(.compacted) }
                    if Self.forbidden.contains(type) { return end(.foreign(type)) }
                    if type == "mcpToolCall" {
                        if item["server"].str != Self.server { return end(.foreign(item["server"].str)) }
                        on(method == "item/started" ? .tool(item["tool"].str, id: item["id"].str) : .toolDone(item["id"].str))
                    }
                    if type == "agentMessage", method == "item/completed" { on(.text(item["text"].str)) }
                case "error": if p["willRetry"].bool { on(.waiting) }
                case "turn/completed":
                    let t = p["turn"]
                    end(t["status"].str == "completed" ? nil : t["status"].str == "interrupted" ? .stopped : CodexRPC.trouble(t["error"]))
                default: break
                }
            }
            Task {
                var p: [String: Any] = ["threadId": id, "input": setup.files.flatMap { $0.forCodex(setup.folder) } + [["type": "text", "text": text]]]
                if !setup.pick.model.isEmpty { p["model"] = setup.pick.model }
                if let e = setup.pick.effort { p["effort"] = e }
                p["summary"] = "auto"
                do { _ = try await r.request("turn/start", p) }
                catch { end((error as? CodexRPC.Failure)?.trouble ?? .server) }
            }
        }
    }

    private func open(_ args: [String], _ folder: URL) async throws -> CodexRPC {
        let r = try CodexRPC(program, args, folder)
        rpc = r
        _ = try await r.request("initialize", ["clientInfo": ["name": "wellcraft", "title": "WellCraft", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"]])
        r.notify("initialized")
        return r
    }

    func stop() { stopped = true; rpc?.close() }

    /// I modelli che il programma offre a questo account. Il primo è quello che la persona usa oggi: scelto da lei, o quello di serie.
    static func models(_ program: URL) async -> [AssistantModel] {
        guard let r = try? CodexRPC(program, arguments(nil, others: []), FileManager.default.temporaryDirectory) else { return [] }
        defer { r.close() }
        do {
            _ = try await r.request("initialize", ["clientInfo": ["name": "wellcraft", "title": "WellCraft", "version": "1.0"]])
            r.notify("initialized")
            let own = try await r.request("config/read", ["includeLayers": false])["config"]["model"].string
            let all = try await r.request("model/list", [:])["data"].array.filter { !$0["hidden"].bool }
            let first = all.first { $0["model"].string == own } ?? all.first { $0["isDefault"].bool } ?? all.first
            return ([first].compactMap { $0 } + all.filter { $0["model"].str != first?["model"].str }).map { m in
                AssistantModel(id: m["model"].str, name: m["displayName"].string ?? m["model"].str, efforts: m["supportedReasoningEfforts"].array.map { $0["reasoningEffort"].str }, effort: m["defaultReasoningEffort"].string)
            }
        } catch { return [] }
    }

    static func forget(_ program: URL, session: String, folder: URL) async -> Bool {
        guard let r = try? CodexRPC(program, arguments(nil, others: []), FileManager.default.temporaryDirectory) else { return false }
        defer { r.close() }
        do {
            _ = try await r.request("initialize", ["clientInfo": ["name": "wellcraft", "title": "WellCraft", "version": "1.0"]])
            r.notify("initialized")
            _ = try await r.request("thread/delete", ["threadId": session])
            return true
        } catch { return false }
    }
}

/// Richieste e risposte numerate. Ogni domanda del programma (un comando, un file, un permesso) riceve un no.
@MainActor final class CodexRPC {
    struct Failure: Error { let trouble: AssistantTrouble; init(_ t: AssistantTrouble) { trouble = t } }
    private let process: AssistantProcess
    private var next = 0
    private var waiting: [Int: (c: CheckedContinuation<J, Error>, lost: Bool)] = [:]
    private var over = false
    var notice: ((String, J) -> Void)?
    var closed: ((AssistantTrouble) -> Void)?

    init(_ program: URL, _ args: [String], _ folder: URL) throws {
        process = AssistantProcess(program, args, env: [:], folder: folder)
        process.line = { [weak self] in self?.read($0) }
        process.ended = { [weak self] _ in
            guard let self else { return }
            self.finish(self.process.stopped ? .stopped : AssistantClaude.reason(self.process.stderr))
        }
        do { try process.start() } catch { throw Failure(.missing) }
    }

    func request(_ method: String, _ params: [String: Any], lost: Bool = false) async throws -> J {
        guard !over else { throw Failure(.server) }
        next += 1
        let id = next
        return try await withCheckedThrowingContinuation { c in
            waiting[id] = (c, lost)
            process.send(["method": method, "id": id, "params": params])
        }
    }
    func notify(_ method: String) { process.send(["method": method, "params": [String: Any]()]) }

    private func read(_ m: J) {
        let method = m["method"].string
        if let method, !m["id"].isNull {   // una domanda del programma
            var answer: [String: Any] = ["id": m["id"].raw ?? NSNull()]
            switch method {
            case "mcpServer/elicitation/request": answer["result"] = ["action": "decline", "content": NSNull()] as [String: Any]
            case "item/commandExecution/requestApproval", "item/fileChange/requestApproval": answer["result"] = ["decision": "decline"]
            default: answer["error"] = ["code": -32601, "message": "Non consentito in WellCraft"] as [String: Any]
            }
            return process.send(answer)
        }
        if let method { notice?(method, m["params"]); return }
        guard let id = m["id"].int, let w = waiting.removeValue(forKey: id) else { return }
        if m["error"].isNull { w.c.resume(returning: m["result"]) }
        else { w.c.resume(throwing: Failure(w.lost ? .sessionLost : AssistantClaude.reason(m["error"]["message"].str))) }
    }

    private func finish(_ t: AssistantTrouble) {
        guard !over else { return }
        over = true
        waiting.values.forEach { $0.c.resume(throwing: Failure(t)) }
        waiting = [:]
        closed?(t); closed = nil; notice = nil
    }
    func close() { process.stop(); finish(.stopped) }

    static func trouble(_ e: J) -> AssistantTrouble {
        switch e["codexErrorInfo"].string ?? e["codexErrorInfo"].dict.keys.first ?? "" {
        case "usageLimitExceeded": return .limit
        case "unauthorized": return .loggedOut
        case "httpConnectionFailed", "responseStreamConnectionFailed", "responseStreamDisconnected": return .offline
        case "serverOverloaded", "internalServerError": return .busy
        default: return AssistantClaude.reason(e["message"].str)
        }
    }
}
#endif
