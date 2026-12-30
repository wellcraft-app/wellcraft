#if os(macOS)
import Foundation

/// Claude Code in modalità non interattiva: un processo per turno, `--resume` per riprendere la conversazione.
/// Il messaggio entra da stdin, mai fra gli argomenti: quelli li vede chiunque elenchi i processi.
@MainActor final class AssistantClaude: AssistantProgram {
    private let program: URL
    private var process: AssistantProcess?
    /// Una versione che non conosce l'opzione la rifiuta: da lì in poi si fa senza, e si vedono solo i passi.
    static var summaries = true
    init(program: URL) { self.program = program }

    static var candidates: [String] { AssistantPrograms.common("claude") + [NSHomeDirectory() + "/.claude/local/claude"] }
    static func loggedIn(_ program: URL) async -> Bool { await AssistantPrograms.exitCode(program, ["auth", "status"]) == 0 }

    /// `claude purge` toglie trascrizioni e tracce della sola cartella indicata, che è una di quelle vuote create da WellCraft.
    static func forget(_ program: URL, session: String, folder: URL) async -> Bool {
        await AssistantPrograms.exitCode(program, ["purge", folder.path, "--yes"]) == 0
    }

    /// Configurazione della persona, istruzioni e connettori suoi restano fuori; gli strumenti si caricano tutti subito, perché sono pochi.
    static let environment = [
        "ENABLE_CLAUDEAI_MCP_SERVERS": "false", "CLAUDE_CODE_DISABLE_ARTIFACT": "1", "CLAUDE_CODE_DISABLE_CLAUDE_MDS": "1",
        "CLAUDE_CODE_DISABLE_AUTO_MEMORY": "1", "ENABLE_TOOL_SEARCH": "false", "CLAUDE_CODE_DISABLE_BACKGROUND_TASKS": "1",
        "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1", "CLAUDE_CODE_MAX_RETRIES": "3",
    ]

    static func arguments(session: String, resume: Bool, setup: AssistantSetup, config: URL) -> [String] {
        ["-p", resume ? "--resume" : "--session-id", session, "--model", setup.pick.model.isEmpty ? "sonnet" : setup.pick.model,
         "--tools", "", "--strict-mcp-config", "--mcp-config", config.path, "--setting-sources", "", "--disable-slash-commands", "--no-chrome",
         "--permission-mode", "dontAsk", "--system-prompt", setup.system, "--output-format", "stream-json", "--verbose", "--include-partial-messages"] + (summaries ? ["--thinking-display", "summarized"] : []) + [
         "--allowedTools", setup.offered.map { "mcp__wellcraft__" + $0 }.joined(separator: ",")]
            + (setup.pick.effort.map { ["--effort", $0] } ?? []) + (setup.files.isEmpty ? [] : ["--input-format", "stream-json"])
    }

    func send(_ text: String, session: String?, setup: AssistantSetup, on: @escaping (AssistantEvent) -> Void) {
        let id = session ?? UUID().uuidString.lowercased()
        let config = setup.gate.appendingPathComponent("mcp.json")
        let servers: [String: Any] = ["mcpServers": ["wellcraft": ["command": setup.server.path, "args": setup.arguments]]]
        guard let data = try? JSONSerialization.data(withJSONObject: servers), (try? data.write(to: config)) != nil else { return on(.failed(.server)) }
        let p = AssistantProcess(program, Self.arguments(session: id, resume: session != nil, setup: setup, config: config), env: Self.environment, folder: setup.folder)
        process = p
        // Un turno finisce una volta sola: ciò che arriva dopo non conta.
        var finished = false, checked = false, cause: AssistantTrouble?
        let end: (AssistantEvent) -> Void = { e in if !finished { finished = true; on(e) } }
        p.line = { [weak p] m in
            guard !finished else { return }
            switch m["type"].str {
            case "system" where m["subtype"].str == "init":
                if let bad = Self.unexpected(m) { end(.failed(bad)); p?.stop(); return }
                AssistantModels.learn(setup.pick.model, m["model"].str, m["claude_code_version"].str)
                checked = true; on(.session(m["session_id"].string ?? id))
            // Un altro modello al posto di quello scelto: WellCraft non ne ha chiesti. Meglio dirlo che rispondere con un altro nome.
            case "system" where m["subtype"].str == "model_fallback": end(.failed(.model)); p?.stop()
            case "system" where m["subtype"].str == "compact_boundary": on(.compacted)
            case "system" where m["subtype"].str == "api_retry": cause = Self.trouble(m["error"].str, m["error_status"]); on(.waiting)
            case "stream_event":
                let e = m["event"]
                if checked, e["type"].str == "content_block_start", e["content_block"]["type"].str == "thinking" { on(.thinking) }
                if checked, e["type"].str == "content_block_delta", let t = e["delta"]["thinking"].string, !t.isEmpty { on(.thought(t)) }
                if checked, e["type"].str == "content_block_delta", let t = e["delta"]["text"].string { on(.delta(t)) }
            case "assistant":
                // Dopo un tentativo riuscito il motivo di prima non vale più.
                cause = m["error"].string.flatMap { Self.trouble($0, J(0)) }
                if m["error"].string != nil { return }
                for c in m["message"]["content"].array {
                    if c["type"].str == "tool_use" {
                        guard c["name"].str.hasPrefix("mcp__wellcraft__") else { end(.failed(.foreign(c["name"].str))); p?.stop(); return }
                        on(.tool(String(c["name"].str.dropFirst("mcp__wellcraft__".count)), id: c["id"].str))
                    } else if c["type"].str == "text" { on(.text(c["text"].str)) }
                }
            case "user": for c in m["message"]["content"].array where c["type"].str == "tool_result" { on(.toolDone(c["tool_use_id"].str)) }
            case "result":
                // Un errore può arrivare anche con «subtype: success»: vale `is_error`.
                end(m["is_error"].bool ? .failed(cause ?? Self.reason(m["result"].string ?? m["errors"].array.map(\.str).joined(separator: " "))) : .done)
                p?.leave()
            default: break
            }
        }
        p.ended = { [weak self, weak p] _ in
            self?.process = nil
            if Self.summaries, !checked, !finished, let e = p?.stderr, e.contains("thinking-display") {
                Self.summaries = false; finished = true
                self?.send(text, session: session, setup: setup, on: on); return
            }
            end(.failed(p?.stopped == true ? .stopped : cause ?? Self.reason(p?.stderr ?? "")))
        }
        do { try p.start() } catch { process = nil; return end(.failed(.missing)) }
        // Con un allegato il messaggio è una riga JSON, con il file dentro: il programma non apre niente dal disco.
        if setup.files.isEmpty { p.write(text) } else { p.send(["type": "user", "message": ["role": "user", "content": setup.files.flatMap { $0.forClaude(setup.folder) } + [["type": "text", "text": text]]] as [String: Any]]) }
        p.closeInput()
    }

    func stop() { process?.stop() }

    /// Prima di ogni altra cosa: solo il server di WellCraft, solo i suoi strumenti. `EndConversation` chiude la conversazione e basta.
    static func unexpected(_ start: J) -> AssistantTrouble? {
        if let t = start["tools"].array.map(\.str).first(where: { !$0.hasPrefix("mcp__wellcraft__") && $0 != "EndConversation" }) { return .foreign(t) }
        let servers = start["mcp_servers"].array
        if let s = servers.first(where: { $0["name"].str != "wellcraft" }) { return .foreign(s["name"].str) }
        return servers.first?["status"].str == "connected" ? nil : .server
    }

    private static func trouble(_ code: String, _ status: J) -> AssistantTrouble? {
        switch code {
        case "authentication_failed", "oauth_org_not_allowed", "account_on_hold": return .loggedOut
        case "rate_limit", "billing_error": return .limit
        case "overloaded", "server_error": return .busy
        case "model_not_found", "model_not_available": return .model
        case "unknown" where status.isNull: return .offline
        default: return nil
        }
    }
    static func reason(_ text: String) -> AssistantTrouble {
        let t = text.lowercased()
        func any(_ l: String...) -> Bool { l.contains { t.contains($0) } }
        if any("not logged in", "/login", "authentication", "invalid api key") { return .loggedOut }
        if any("no conversation found", "session not found") { return .sessionLost }
        if any("issue with the selected model", "model is not supported", "model not found", "does not exist or you do not have access", "invalid model") { return .model }
        if any("usage limit", "session limit", "rate limit", "hit your") { return .limit }
        if any("overloaded", "529") { return .busy }
        if any("unable to connect", "connection error", "enotfound", "econnrefused", "network", "fetch failed") { return .offline }
        return .other(String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)))
    }
}
#endif
