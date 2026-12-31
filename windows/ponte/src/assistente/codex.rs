//! Codex, il programma di ChatGPT, attraverso `codex app-server`: JSON-RPC a righe su stdio.
//! Un processo per turno; la conversazione si riprende con `thread/resume`. Ogni domanda del programma riceve un no.

use super::claude::reason;
use super::processo::{Msg, Process};
use super::programmi::Program;
use super::{text, Event, Run, Setup, Trouble};
use serde_json::{json, Map, Value};
use std::path::Path;
use std::time::{Duration, Instant};

/// Un nome diverso da quello del collegamento esterno («wellcraft»), che non ha la conferma dell'app e qui si spegne.
const SERVER: &str = "wellcraft_desk";
const OFF: [&str; 16] = [
    "shell_tool", "unified_exec", "apps", "hooks", "multi_agent", "goals", "memories", "view_image", "plugins", "remote_plugin", "browser_use", "computer_use", "in_app_browser", "code_mode.enabled",
    "skill_mcp_dependency_install", "sleep_tool",
];
/// Ciò che un turno non deve mai fare: se compare, ci si ferma.
const FORBIDDEN: [&str; 6] = ["commandExecution", "fileChange", "webSearch", "imageView", "dynamicToolCall", "collabToolCall"];

/// `-c` prima di `app-server`: `--ignore-user-config` è documentata solo per `codex exec`. I server della persona si spengono per nome.
/// Una stringa JSON è anche una stringa TOML.
pub fn arguments(setup: Option<&Setup>, others: &[String]) -> Vec<String> {
    let mut c: Vec<String> = OFF.iter().map(|f| format!("features.{f}=false")).collect();
    c.extend(
        [
            "web_search=\"disabled\"", "project_doc_max_bytes=0", "notify=[]", "history.persistence=\"none\"",
            // Il modello accende da sé gli altri agenti anche con `multi_agent` spento: li toglie solo questa.
            "agents.enabled=false", "skills.include_instructions=false", "model_reasoning_summary=\"auto\"", "skills.bundled.enabled=false", "analytics.enabled=false",
        ]
        .map(String::from),
    );
    c.extend(others.iter().map(|o| format!("mcp_servers.{o}.enabled=false")));
    if let Some(s) = setup {
        let own = [
            format!("command={}", json!(text(&s.server))),
            format!("args={}", json!(s.arguments())),
            format!("enabled_tools={}", json!(s.offered())),
            // Le scritture le trattiene il server, fino a 10 minuti: qui niente doppia domanda e un tempo più lungo.
            "default_tools_approval_mode=\"approve\"".into(),
            "tool_timeout_sec=900".into(),
            "startup_timeout_sec=30".into(),
            "required=true".into(),
        ];
        c.extend(own.map(|x| format!("mcp_servers.{SERVER}.{x}")));
        c.push(format!("developer_instructions={}", json!(s.system)));
    }
    c.into_iter().flat_map(|x| ["-c".to_string(), x]).chain(["app-server".to_string()]).collect()
}

struct Rpc {
    p: Process,
    next: u64,
}
impl Rpc {
    fn open(program: &Program, args: &[String], folder: &Path) -> Result<Rpc, Trouble> {
        let p = Process::start(program, args, &[], folder).map_err(|_| Trouble::Missing)?;
        Ok(Rpc { p, next: 0 })
    }
    fn hello(&mut self) -> Result<(), Trouble> {
        self.ask("initialize", json!({ "clientInfo": { "name": "wellcraft", "title": "WellCraft", "version": env!("CARGO_PKG_VERSION") } }), false)?;
        self.p.send(&json!({ "method": "initialized", "params": {} }));
        Ok(())
    }
    fn send(&mut self, method: &str, params: Value) -> u64 {
        self.next += 1;
        self.p.send(&json!({ "method": method, "id": self.next, "params": params }));
        self.next
    }
    /// La prossima riga che non è una domanda del programma. `until`: oltre quel momento si rinuncia.
    fn read(&mut self, until: Option<Instant>) -> Result<Value, Trouble> {
        loop {
            let m = match until {
                Some(t) => self.p.from.recv_timeout(t.saturating_duration_since(Instant::now())).map_err(|_| Trouble::Server)?,
                None => self.p.from.recv().map_err(|_| Trouble::Server)?,
            };
            let Msg::Line(m) = m else { return Err(if self.p.handle.stopped() { Trouble::Stopped } else { reason(&self.p.errors()) }) };
            if m["method"].is_string() && !m["id"].is_null() {
                self.p.send(&refuse(&m));
                continue;
            }
            return Ok(m);
        }
    }
    fn ask(&mut self, method: &str, params: Value, lost: bool) -> Result<Value, Trouble> {
        self.wait(method, params, lost, None)
    }
    fn wait(&mut self, method: &str, params: Value, lost: bool, until: Option<Instant>) -> Result<Value, Trouble> {
        let id = self.send(method, params);
        loop {
            let m = self.read(until)?;
            if m["method"].is_null() && m["id"] == id {
                return if m["error"].is_null() { Ok(m["result"].clone()) } else if lost { Err(Trouble::SessionLost) } else { Err(reason(m["error"]["message"].as_str().unwrap_or(""))) };
            }
        }
    }
}
impl Drop for Rpc {
    fn drop(&mut self) {
        self.p.handle.end();
    }
}

/// Un comando, un file, un permesso: qualunque domanda del programma riceve un no.
fn refuse(m: &Value) -> Value {
    match m["method"].as_str().unwrap_or("") {
        "mcpServer/elicitation/request" => json!({ "id": m["id"], "result": { "action": "decline", "content": null } }),
        "item/commandExecution/requestApproval" | "item/fileChange/requestApproval" => json!({ "id": m["id"], "result": { "decision": "decline" } }),
        _ => json!({ "id": m["id"], "error": { "code": -32601, "message": "Non consentito in WellCraft" } }),
    }
}

pub fn turn(run: &Run, message: &str, session: Option<&str>, s: &Setup) {
    let r = talk(run, message, session, s);
    (run.end)(r.err());
}

fn talk(run: &Run, message: &str, session: Option<&str>, s: &Setup) -> Result<(), Trouble> {
    let open = |args: &[String]| {
        if run.stop.stopped() {
            return Err(Trouble::Stopped);
        }
        let mut r = Rpc::open(run.program, args, &s.folder)?;
        run.stop.watch(&r.p.handle);
        r.hello()?;
        Ok(r)
    };
    // Primo avvio: solo per sapere come si chiamano gli altri server della persona. Il resto della configurazione non si guarda.
    let mut look = open(&arguments(None, &[]))?;
    let account = look.ask("account/read", json!({ "refreshToken": false }), false)?;
    if account["account"].is_null() && account["requiresOpenaiAuth"] != false {
        return Err(Trouble::LoggedOut);
    }
    let config = look.ask("config/read", json!({ "includeLayers": false }), false)?;
    drop(look);
    let others = others(&config)?;

    let mut r = open(&arguments(Some(s), &others))?;
    // I limiti si ridichiarano anche riprendendo: non ci si fida di ciò che il programma ha conservato.
    let mut limits = Map::from_iter([("cwd".to_string(), json!(text(&s.folder))), ("approvalPolicy".into(), json!("never")), ("sandbox".into(), json!("read-only"))]);
    if !s.model.is_empty() {
        limits.insert("model".into(), json!(s.model));
    }
    let thread = match session {
        Some(id) => {
            limits.insert("threadId".into(), json!(id));
            limits.insert("excludeTurns".into(), json!(true));
            r.ask("thread/resume", limits.into(), true)?
        }
        None => {
            limits.insert("serviceName".into(), json!("wellcraft"));
            r.ask("thread/start", limits.into(), false)?
        }
    };
    let id = thread["thread"]["id"].as_str().unwrap_or("").to_string();
    let servers = r.ask("mcpServerStatus/list", json!({ "threadId": id, "detail": "toolsAndAuthOnly" }), false)?;
    only_ours(&servers)?;
    (run.say)(Event::Session { id: id.clone(), model: String::new(), version: String::new() });

    let mut input: Vec<Value> = s.files.iter().flat_map(|f| f.for_codex(&s.folder)).collect();
    input.push(json!({ "type": "text", "text": message }));
    let mut p = json!({ "threadId": id, "input": input, "summary": "auto" });
    if !s.model.is_empty() {
        p["model"] = json!(s.model);
    }
    if let Some(e) = &s.effort {
        p["effort"] = json!(e);
    }
    let asked = r.send("turn/start", p);
    loop {
        let m = r.read(None)?;
        if let Some(method) = m["method"].as_str() {
            let (event, end) = notice(method, &m["params"]);
            if let Some(e) = event {
                (run.say)(e);
            }
            if let Some(end) = end {
                return end.map_or(Ok(()), Err);
            }
        } else if m["id"] == asked && !m["error"].is_null() {
            return Err(reason(m["error"]["message"].as_str().unwrap_or("")));
        }
    }
}

/// I nomi degli altri server della persona. Uno che non si può scrivere in un argomento ferma tutto: resterebbe acceso.
fn others(config: &Value) -> Result<Vec<String>, Trouble> {
    let names: Vec<String> = config["config"]["mcp_servers"].as_object().map(|m| m.keys().cloned().collect()).unwrap_or_default();
    match names.iter().find(|n| n.is_empty() || !n.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')) {
        Some(odd) => Err(Trouble::Foreign(odd.clone())),
        None => Ok(names.into_iter().filter(|n| n != SERVER).collect()),
    }
}
/// Uno spento può restare nell'elenco, senza strumenti: conta chi ne offre.
fn only_ours(status: &Value) -> Result<(), Trouble> {
    let list = status["data"].as_array().cloned().unwrap_or_default();
    let some = |t: &Value| t.as_object().is_some_and(|o| !o.is_empty()) || t.as_array().is_some_and(|a| !a.is_empty());
    if let Some(o) = list.iter().find(|s| s["name"] != SERVER && some(&s["tools"])) {
        return Err(Trouble::Foreign(o["name"].as_str().unwrap_or("").into()));
    }
    if list.iter().any(|s| s["name"] == SERVER) { Ok(()) } else { Err(Trouble::Server) }
}

/// Che cosa racconta un avviso del programma, e l'esito del turno se è l'ultimo (`Some(None)` vuol dire riuscito).
fn notice(method: &str, p: &Value) -> (Option<Event>, Option<Option<Trouble>>) {
    let s = |v: &Value| v.as_str().unwrap_or("").to_string();
    let one = |e: Event| (Some(e), None);
    let stop = |t: Trouble| (None, Some(Some(t)));
    match method {
        "item/reasoning/summaryPartAdded" => one(Event::Thinking),
        "item/reasoning/summaryTextDelta" => one(Event::Thought(s(&p["delta"]))),
        "item/agentMessage/delta" => one(Event::Delta(s(&p["delta"]))),
        "item/started" | "item/completed" => {
            let (item, over) = (&p["item"], method == "item/completed");
            match item["type"].as_str().unwrap_or("") {
                k if FORBIDDEN.contains(&k) => stop(Trouble::Foreign(k.into())),
                "contextCompaction" if over => one(Event::Compacted),
                "mcpToolCall" if item["server"] != SERVER => stop(Trouble::Foreign(s(&item["server"]))),
                "mcpToolCall" if over => one(Event::ToolDone(s(&item["id"]))),
                "mcpToolCall" => one(Event::Tool { name: s(&item["tool"]), id: s(&item["id"]) }),
                "agentMessage" if over => one(Event::Text(s(&item["text"]))),
                _ => (None, None),
            }
        }
        "error" if p["willRetry"] == true => one(Event::Waiting),
        "turn/completed" => match p["turn"]["status"].as_str().unwrap_or("") {
            "completed" => (None, Some(None)),
            "interrupted" => stop(Trouble::Stopped),
            _ => stop(trouble(&p["turn"]["error"])),
        },
        _ => (None, None),
    }
}
fn trouble(e: &Value) -> Trouble {
    let info = &e["codexErrorInfo"];
    match info.as_str().or_else(|| info.as_object().and_then(|o| o.keys().next()).map(String::as_str)).unwrap_or("") {
        "usageLimitExceeded" => Trouble::Limit,
        "unauthorized" => Trouble::LoggedOut,
        "httpConnectionFailed" | "responseStreamConnectionFailed" | "responseStreamDisconnected" => Trouble::Offline,
        "serverOverloaded" | "internalServerError" => Trouble::Busy,
        _ => reason(e["message"].as_str().unwrap_or("")),
    }
}

/// Una domanda breve al programma, senza conversazione.
fn brief(p: &Program, f: impl FnOnce(&mut Rpc, Instant) -> Result<Value, Trouble>) -> Option<Value> {
    let mut r = Rpc::open(p, &arguments(None, &[]), &std::env::temp_dir()).ok()?;
    let until = Instant::now() + Duration::from_secs(30);
    r.wait("initialize", json!({ "clientInfo": { "name": "wellcraft", "title": "WellCraft", "version": env!("CARGO_PKG_VERSION") } }), false, Some(until)).ok()?;
    r.p.send(&json!({ "method": "initialized", "params": {} }));
    f(&mut r, until).ok()
}

/// I modelli che il programma offre a questo account. Il primo è quello che la persona usa oggi: scelto da lei, o quello di serie.
pub fn models(p: &Program) -> Value {
    brief(p, |r, until| {
        let own = r.wait("config/read", json!({ "includeLayers": false }), false, Some(until))?["config"]["model"].clone();
        let all = r.wait("model/list", json!({}), false, Some(until))?;
        Ok(ordered(&own, &all))
    })
    .unwrap_or(json!([]))
}
fn ordered(own: &Value, all: &Value) -> Value {
    let mut all: Vec<&Value> = all["data"].as_array().into_iter().flatten().filter(|m| m["hidden"] != true).collect();
    if let Some(i) = all.iter().position(|m| own.is_string() && m["model"] == *own).or_else(|| all.iter().position(|m| m["isDefault"] == true)) {
        let first = all.remove(i);
        all.insert(0, first);
    }
    json!(all.iter().map(|m| json!({
        "id": m["model"], "name": m["displayName"].as_str().or(m["model"].as_str()), "effort": m["defaultReasoningEffort"],
        "efforts": m["supportedReasoningEfforts"].as_array().into_iter().flatten().map(|e| e["reasoningEffort"].clone()).collect::<Vec<_>>(),
    })).collect::<Vec<_>>())
}

pub fn forget(p: &Program, session: &str) -> bool {
    brief(p, |r, until| r.wait("thread/delete", json!({ "threadId": session }), false, Some(until))).is_some()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn whatever_it_asks_the_answer_is_no() {
        assert_eq!(refuse(&json!({ "id": 9, "method": "item/commandExecution/requestApproval" }))["result"]["decision"], "decline");
        assert_eq!(refuse(&json!({ "id": 9, "method": "mcpServer/elicitation/request" }))["result"]["action"], "decline");
        assert_eq!(refuse(&json!({ "id": 9, "method": "altro/chiedi" }))["error"]["code"], -32601);
    }

    #[test]
    fn stops_at_anything_that_is_not_ours() {
        assert_eq!(notice("item/started", &json!({ "item": { "type": "webSearch" } })).1, Some(Some(Trouble::Foreign("webSearch".into()))));
        assert_eq!(notice("item/started", &json!({ "item": { "type": "mcpToolCall", "server": "wellcraft", "tool": "x" } })).1, Some(Some(Trouble::Foreign("wellcraft".into()))));
        assert_eq!(notice("item/started", &json!({ "item": { "type": "mcpToolCall", "server": SERVER, "tool": "notes_list", "id": "1" } })).0, Some(Event::Tool { name: "notes_list".into(), id: "1".into() }));
        // Il ragionamento grezzo non passa.
        assert_eq!(notice("item/reasoning/textDelta", &json!({ "delta": "GREZZO" })), (None, None));
        assert_eq!(others(&json!({ "config": { "mcp_servers": { "a.b": {} } } })), Err(Trouble::Foreign("a.b".into())));
        assert_eq!(others(&json!({ "config": { "mcp_servers": { "wellcraft": {}, "wellcraft_desk": {} } } })), Ok(vec!["wellcraft".into()]));
        assert_eq!(only_ours(&json!({ "data": [{ "name": SERVER, "tools": {} }, { "name": "altro", "tools": { "x": {} } }] })), Err(Trouble::Foreign("altro".into())));
        assert_eq!(only_ours(&json!({ "data": [{ "name": SERVER, "tools": {} }, { "name": "altro", "tools": {} }] })), Ok(()));
        assert_eq!(only_ours(&json!({ "data": [] })), Err(Trouble::Server));
    }

    #[test]
    fn reads_the_end_of_a_turn() {
        let end = |t: Value| notice("turn/completed", &json!({ "turn": t })).1.unwrap();
        assert_eq!(end(json!({ "status": "completed" })), None);
        assert_eq!(end(json!({ "status": "failed", "error": { "codexErrorInfo": "usageLimitExceeded" } })), Some(Trouble::Limit));
        assert_eq!(end(json!({ "status": "failed", "error": { "codexErrorInfo": { "httpConnectionFailed": {} } } })), Some(Trouble::Offline));
        assert_eq!(end(json!({ "status": "failed", "error": { "message": "The 'x' model is not supported" } })), Some(Trouble::Model));
    }

    #[test]
    fn todays_model_comes_first() {
        let all = json!({ "data": [{ "model": "a", "displayName": "A", "isDefault": true }, { "model": "b", "displayName": "B" }, { "model": "c", "hidden": true }] });
        assert_eq!(ordered(&json!("b"), &all)[0]["id"], "b");
        assert_eq!(ordered(&Value::Null, &all)[0]["id"], "a");
        assert_eq!(ordered(&json!("b"), &all).as_array().unwrap().len(), 2);
    }
}
