//! Claude Code in modalità non interattiva: un processo per turno, `--resume` per riprendere la conversazione.
//! Il messaggio entra dall'ingresso standard, mai fra gli argomenti: quelli li vede chiunque elenchi i processi.

use super::processo::{exit_code, Msg, Process};
use super::programmi::Program;
use super::{text, Event, Run, Setup, Trouble};
use serde_json::{json, Value};
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};

/// Una versione che non conosce l'opzione la rifiuta: da lì in poi si fa senza, e si vedono solo i passi.
static SUMMARIES: AtomicBool = AtomicBool::new(true);
const OURS: &str = "mcp__wellcraft__";

/// Configurazione della persona, istruzioni e connettori suoi restano fuori; gli strumenti si caricano tutti subito, perché sono pochi.
pub const ENVIRONMENT: [(&str, &str); 8] = [
    ("ENABLE_CLAUDEAI_MCP_SERVERS", "false"),
    ("CLAUDE_CODE_DISABLE_ARTIFACT", "1"),
    ("CLAUDE_CODE_DISABLE_CLAUDE_MDS", "1"),
    ("CLAUDE_CODE_DISABLE_AUTO_MEMORY", "1"),
    ("ENABLE_TOOL_SEARCH", "false"),
    ("CLAUDE_CODE_DISABLE_BACKGROUND_TASKS", "1"),
    ("CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC", "1"),
    ("CLAUDE_CODE_MAX_RETRIES", "3"),
];

/// `claude purge` toglie trascrizioni e tracce della sola cartella indicata, che è una di quelle vuote create da WellCraft.
pub fn forget(p: &Program, folder: &Path) -> bool {
    exit_code(p, &["purge", &text(folder), "--yes"], None, 20) == Some(0)
}

pub fn arguments(session: &str, resume: bool, s: &Setup, config: &Path, summaries: bool) -> Vec<String> {
    let config = text(config);
    let allowed = s.offered().iter().map(|t| format!("{OURS}{t}")).collect::<Vec<_>>().join(",");
    let mut a = vec![
        "-p", if resume { "--resume" } else { "--session-id" }, session, "--model", if s.model.is_empty() { "sonnet" } else { &s.model },
        "--tools", "", "--strict-mcp-config", "--mcp-config", &config, "--setting-sources", "", "--disable-slash-commands", "--no-chrome",
        "--permission-mode", "dontAsk", "--system-prompt", &s.system, "--output-format", "stream-json", "--verbose", "--include-partial-messages",
    ];
    if summaries {
        a.extend(["--thinking-display", "summarized"]);
    }
    a.extend(["--allowedTools", &allowed]);
    if let Some(e) = &s.effort {
        a.extend(["--effort", e]);
    }
    if !s.files.is_empty() {
        a.extend(["--input-format", "stream-json"]);
    }
    a.into_iter().map(String::from).collect()
}

pub fn turn(run: &Run, message: &str, session: Option<&str>, s: &Setup) {
    let id = session.map(String::from).unwrap_or_else(|| super::file::uuid().to_lowercase());
    let config = s.gate.join("mcp.json");
    let servers = json!({ "mcpServers": { "wellcraft": { "command": text(&s.server), "args": s.arguments() } } });
    if std::fs::write(&config, servers.to_string()).is_err() {
        return (run.end)(Some(Trouble::Server));
    }
    let summaries = SUMMARIES.load(Ordering::SeqCst);
    if once(run, message, &id, session.is_some(), s, &config, summaries) {
        SUMMARIES.store(false, Ordering::SeqCst);
        once(run, message, &id, session.is_some(), s, &config, false);
    }
}

/// Un avvio. Vero se il programma non conosce l'opzione dei riassunti: si riprova senza.
fn once(run: &Run, message: &str, id: &str, resume: bool, s: &Setup, config: &Path, summaries: bool) -> bool {
    let Ok(mut p) = Process::start(run.program, &arguments(id, resume, s, config, summaries), &ENVIRONMENT, &s.folder) else {
        (run.end)(Some(Trouble::Missing));
        return false;
    };
    run.stop.watch(&p.handle);
    // Con un allegato il messaggio è una riga JSON, con il file dentro: il programma non apre niente dal disco.
    if s.files.is_empty() {
        p.write(message.as_bytes().to_vec());
    } else {
        let mut content: Vec<Value> = s.files.iter().flat_map(|f| f.for_claude(&s.folder)).collect();
        content.push(json!({ "type": "text", "text": message }));
        p.send(&json!({ "type": "user", "message": { "role": "user", "content": content } }));
    }
    p.close_input();

    let mut reader = Reader { fallback: id.to_string(), ..Default::default() };
    // Un turno finisce una volta sola: ciò che arriva dopo non conta.
    while let Ok(Msg::Line(m)) = p.from.recv() {
        let (events, end) = reader.read(&m);
        events.into_iter().for_each(|e| (run.say)(e));
        if let Some(end) = end {
            let bad = end.is_some() && m["type"] != "result";
            (run.end)(end);
            // Se ha caricato qualcosa di estraneo si ferma subito; se ha risposto, esce da solo.
            if bad { p.handle.end() } else { p.handle.leave() }
            return false;
        }
    }
    let said = p.errors();
    if summaries && !reader.checked && !p.handle.stopped() && said.contains("thinking-display") {
        return true;
    }
    (run.end)(Some(if p.handle.stopped() { Trouble::Stopped } else { reader.cause.unwrap_or_else(|| reason(&said)) }));
    false
}

/// Legge il flusso di righe. Non sa niente di processi: così si prova con le righe vere.
#[derive(Default)]
pub struct Reader {
    pub checked: bool,
    pub cause: Option<Trouble>,
    pub fallback: String,
}
impl Reader {
    /// Che cosa racconta una riga, e l'esito del turno se è l'ultima (`Some(None)` vuol dire riuscito).
    pub fn read(&mut self, m: &Value) -> (Vec<Event>, Option<Option<Trouble>>) {
        let s = |v: &Value| v.as_str().unwrap_or("").to_string();
        let one = |e: Event| (vec![e], None);
        let stop = |t: Trouble| (vec![], Some(Some(t)));
        let nothing = (vec![], None);
        match (m["type"].as_str().unwrap_or(""), m["subtype"].as_str().unwrap_or("")) {
            ("system", "init") => {
                if let Some(bad) = unexpected(m) {
                    return stop(bad);
                }
                self.checked = true;
                one(Event::Session { id: m["session_id"].as_str().unwrap_or(&self.fallback).into(), model: s(&m["model"]), version: s(&m["claude_code_version"]) })
            }
            // Un altro modello al posto di quello scelto: WellCraft non ne ha chiesti. Meglio dirlo che rispondere con un altro nome.
            ("system", "model_fallback") => stop(Trouble::Model),
            ("system", "compact_boundary") => one(Event::Compacted),
            ("system", "api_retry") => {
                self.cause = trouble(m["error"].as_str().unwrap_or(""), m["error_status"].is_null());
                one(Event::Waiting)
            }
            ("stream_event", _) if self.checked => {
                let e = &m["event"];
                match e["type"].as_str().unwrap_or("") {
                    "content_block_start" if e["content_block"]["type"] == "thinking" => one(Event::Thinking),
                    "content_block_delta" => match (e["delta"]["thinking"].as_str(), e["delta"]["text"].as_str()) {
                        (Some(t), _) if !t.is_empty() => one(Event::Thought(t.into())),
                        (_, Some(t)) => one(Event::Delta(t.into())),
                        _ => nothing,
                    },
                    _ => nothing,
                }
            }
            ("assistant", _) => {
                // Dopo un tentativo riuscito il motivo di prima non vale più.
                self.cause = m["error"].as_str().and_then(|e| trouble(e, false));
                if m["error"].is_string() {
                    return nothing;
                }
                let mut out = vec![];
                for c in m["message"]["content"].as_array().into_iter().flatten() {
                    if c["type"] == "tool_use" {
                        let Some(name) = c["name"].as_str().unwrap_or("").strip_prefix(OURS) else { return (out, Some(Some(Trouble::Foreign(s(&c["name"]))))) };
                        out.push(Event::Tool { name: name.into(), id: s(&c["id"]) });
                    } else if c["type"] == "text" {
                        out.push(Event::Text(s(&c["text"])));
                    }
                }
                (out, None)
            }
            ("user", _) => (m["message"]["content"].as_array().into_iter().flatten().filter(|c| c["type"] == "tool_result").map(|c| Event::ToolDone(s(&c["tool_use_id"]))).collect(), None),
            ("result", _) => {
                // Un errore può arrivare anche con «subtype: success»: vale `is_error`.
                if m["is_error"] != true {
                    return (vec![], Some(None));
                }
                let said = m["result"].as_str().map(String::from).unwrap_or_else(|| m["errors"].as_array().into_iter().flatten().map(s).collect::<Vec<_>>().join(" "));
                stop(self.cause.take().unwrap_or_else(|| reason(&said)))
            }
            _ => nothing,
        }
    }
}

/// Prima di ogni altra cosa: solo il server di WellCraft, solo i suoi strumenti. `EndConversation` chiude la conversazione e basta.
fn unexpected(start: &Value) -> Option<Trouble> {
    let list = |k: &str| start[k].as_array().cloned().unwrap_or_default();
    let name = |v: &Value| v.as_str().unwrap_or("").to_string();
    if let Some(t) = list("tools").iter().map(name).find(|t| !t.starts_with(OURS) && t != "EndConversation") {
        return Some(Trouble::Foreign(t));
    }
    let servers = list("mcp_servers");
    if let Some(s) = servers.iter().find(|s| s["name"] != "wellcraft") {
        return Some(Trouble::Foreign(name(&s["name"])));
    }
    (servers.first().is_none_or(|s| s["status"] != "connected")).then_some(Trouble::Server)
}

fn trouble(code: &str, no_status: bool) -> Option<Trouble> {
    match code {
        "authentication_failed" | "oauth_org_not_allowed" | "account_on_hold" => Some(Trouble::LoggedOut),
        "rate_limit" | "billing_error" => Some(Trouble::Limit),
        "overloaded" | "server_error" => Some(Trouble::Busy),
        "model_not_found" | "model_not_available" => Some(Trouble::Model),
        "unknown" if no_status => Some(Trouble::Offline),
        _ => None,
    }
}
/// Il motivo, dalle parole del programma.
pub fn reason(said: &str) -> Trouble {
    let t = said.to_lowercase();
    let any = |l: &[&str]| l.iter().any(|x| t.contains(x));
    if any(&["not logged in", "/login", "authentication", "invalid api key"]) {
        Trouble::LoggedOut
    } else if any(&["no conversation found", "session not found"]) {
        Trouble::SessionLost
    } else if any(&["issue with the selected model", "model is not supported", "model not found", "does not exist or you do not have access", "invalid model"]) {
        Trouble::Model
    } else if any(&["usage limit", "session limit", "rate limit", "hit your"]) {
        Trouble::Limit
    } else if any(&["overloaded", "529"]) {
        Trouble::Busy
    } else if any(&["unable to connect", "connection error", "enotfound", "econnrefused", "network", "fetch failed"]) {
        Trouble::Offline
    } else {
        Trouble::Other(said.trim().chars().take(200).collect())
    }
}
