//! Le prove del turno intero: riga di comando, flusso, fermo, ripiego. Il programma è uno script di poche righe, mai quello vero.

use super::claude::{arguments, Reader, ENVIRONMENT};
use super::*;

fn setup(d: &Path) -> Setup {
    Setup {
        server: d.join("wellcraft-mcp.exe"), database: d.join("Città è").join("prova.sqlite"), gate: d.to_path_buf(), tools: vec!["notes_list".into(), "notes_sort".into()],
        system: "Istruzioni \"fra virgolette\"\ne a capo".into(), folder: d.to_path_buf(), model: String::new(), effort: None, files: vec![], proposes: true,
    }
}
fn after<'a>(a: &'a [String], k: &str) -> &'a str {
    &a[a.iter().position(|x| x == k).unwrap_or_else(|| panic!("manca {k}")) + 1]
}

#[test]
fn the_command_line_has_only_our_server_and_tools() {
    let t = tempfile::tempdir().unwrap();
    let mut s = setup(t.path());
    let a = arguments("abc", false, &s, &t.path().join("mcp.json"), true);
    assert_eq!((after(&a, "--session-id"), after(&a, "--model"), after(&a, "--tools"), after(&a, "--setting-sources")), ("abc", "sonnet", "", ""));
    assert_eq!(after(&a, "--allowedTools"), "mcp__wellcraft__notes_list,mcp__wellcraft__notes_sort,mcp__wellcraft__proponi_modifiche");
    assert_eq!((after(&a, "--permission-mode"), after(&a, "--thinking-display"), after(&a, "--system-prompt")), ("dontAsk", "summarized", s.system.as_str()));
    assert!(a.contains(&"--strict-mcp-config".into()) && !a.contains(&"--input-format".into()) && !a.contains(&"--effort".into()));
    s.proposes = false;
    s.effort = Some("high".into());
    s.model = "opus".into();
    let a = arguments("abc", true, &s, &t.path().join("mcp.json"), false);
    assert_eq!((after(&a, "--resume"), after(&a, "--model"), after(&a, "--effort")), ("abc", "opus", "high"));
    assert!(!after(&a, "--allowedTools").contains(PROPOSE) && !a.contains(&"--thinking-display".into()));
    assert_eq!(s.arguments()[4..], ["--tools", "notes_list,notes_sort"]);

    let s = setup(t.path());
    let c = codex::arguments(Some(&s), &["wellcraft".into()]);
    assert_eq!(c.last().unwrap(), "app-server");
    for want in ["features.shell_tool=false", "mcp_servers.wellcraft.enabled=false", "mcp_servers.wellcraft_desk.required=true", "agents.enabled=false", "web_search=\"disabled\""] {
        assert!(c.contains(&want.to_string()), "{want}");
    }
    assert!(c.contains(&"developer_instructions=\"Istruzioni \\\"fra virgolette\\\"\\ne a capo\"".to_string()));
    // Windows accetta 32.767 caratteri in tutto: con ogni strumento e le istruzioni più lunghe si resta sotto la metà.
    assert!(ENVIRONMENT.contains(&("ENABLE_CLAUDEAI_MCP_SERVERS", "false")));
}

#[test]
fn reads_the_stream_and_stops_at_what_is_not_ours() {
    let init = |tools: Value, servers: Value| json!({ "type": "system", "subtype": "init", "session_id": "s", "tools": tools, "mcp_servers": servers, "model": "claude-x-1" });
    let ours = json!([{ "name": "wellcraft", "status": "connected" }]);
    let first = |m: Value| Reader::default().read(&m).1.flatten();
    assert_eq!(first(init(json!(["mcp__wellcraft__notes_list", "Bash"]), ours.clone())), Some(Trouble::Foreign("Bash".into())));
    assert_eq!(first(init(json!([]), json!([{ "name": "altro", "status": "connected" }]))), Some(Trouble::Foreign("altro".into())));
    assert_eq!(first(init(json!([]), json!([{ "name": "wellcraft", "status": "failed" }]))), Some(Trouble::Server));
    assert_eq!(first(init(json!([]), json!([]))), Some(Trouble::Server));
    assert_eq!(first(json!({ "type": "system", "subtype": "model_fallback" })), Some(Trouble::Model));

    let delta = json!({ "type": "stream_event", "event": { "type": "content_block_delta", "delta": { "type": "text_delta", "text": "Ciao" } } });
    let mut r = Reader::default();
    // Prima del controllo non passa niente.
    assert_eq!(r.read(&delta).0, []);
    assert_eq!(r.read(&init(json!(["mcp__wellcraft__notes_list", "EndConversation"]), ours)).0, [Event::Session { id: "s".into(), model: "claude-x-1".into(), version: "".into() }]);
    assert_eq!(r.read(&delta).0, [Event::Delta("Ciao".into())]);
    let used = json!({ "type": "assistant", "message": { "content": [{ "type": "tool_use", "id": "t1", "name": "mcp__wellcraft__notes_list" }, { "type": "text", "text": "Ecco" }] } });
    assert_eq!(r.read(&used).0, [Event::Tool { name: "notes_list".into(), id: "t1".into() }, Event::Text("Ecco".into())]);
    assert_eq!(r.read(&json!({ "type": "assistant", "message": { "content": [{ "type": "tool_use", "name": "Bash" }] } })).1, Some(Some(Trouble::Foreign("Bash".into()))));
    // Un errore con «success», e il motivo detto prima.
    r.read(&json!({ "type": "assistant", "error": "rate_limit", "message": { "content": [] } }));
    assert_eq!(r.read(&json!({ "type": "result", "subtype": "success", "is_error": true, "result": "x" })).1, Some(Some(Trouble::Limit)));
    assert_eq!(r.read(&json!({ "type": "result", "is_error": false })).1, Some(None));
    for (said, t) in [("Not logged in · Please run /login", Trouble::LoggedOut), ("No conversation found with session ID: 1", Trouble::SessionLost), ("API Error: Unable to connect to API", Trouble::Offline), ("boh", Trouble::Other("boh".into()))] {
        assert_eq!(claude::reason(said), t);
    }
}

#[cfg(unix)]
mod whole {
    use super::*;
    use std::os::unix::fs::PermissionsExt;
    use std::time::Instant;

    const HELLO: &str = r#"echo '{"type":"system","subtype":"init","session_id":"s1","tools":["mcp__wellcraft__notes_list"],"mcp_servers":[{"name":"wellcraft","status":"connected"}]}'"#;
    /// Fa un turno con uno script al posto del programma: ciò che racconta, com'è finito e quanto ci mette.
    fn play(body: &str, stop_after: Option<u64>) -> (Vec<Event>, Vec<Option<Trouble>>, Duration, tempfile::TempDir) {
        let t = tempfile::tempdir().unwrap();
        let exe = t.path().join("finto claude");
        std::fs::write(&exe, format!("#!/bin/sh\n{body}\n")).unwrap();
        std::fs::set_permissions(&exe, std::fs::Permissions::from_mode(0o755)).unwrap();
        let (events, ends, stop) = (Mutex::new(vec![]), Mutex::new(vec![]), Arc::new(Stop::default()));
        if let Some(ms) = stop_after {
            let s = stop.clone();
            std::thread::spawn(move || {
                std::thread::sleep(Duration::from_millis(ms));
                s.stop();
            });
        }
        let began = Instant::now();
        let p = programmi::Program { exe, before: vec![] };
        claude::turn(&Run { program: &p, say: &|e| lock(&events).push(e), end: &|e| lock(&ends).push(e), stop: &stop }, "Testo della persona: è \"mio\" & %PATH%", None, &setup(t.path()));
        let r = (events.into_inner().unwrap(), ends.into_inner().unwrap(), began.elapsed(), t);
        r
    }

    #[test]
    fn the_message_goes_in_from_standard_input() {
        let (e, end, _, t) = play(&format!("{HELLO}\ncat > dentro\necho \"$@\" > argomenti\necho '{{\"type\":\"result\",\"is_error\":false}}'"), None);
        assert_eq!((e.len(), end), (1, vec![None]));
        assert_eq!(std::fs::read_to_string(t.path().join("dentro")).unwrap(), "Testo della persona: è \"mio\" & %PATH%");
        assert!(!std::fs::read_to_string(t.path().join("argomenti")).unwrap().contains("persona"));
    }

    #[test]
    fn stopping_ends_the_whole_tree() {
        let (_, end, took, t) = play(&format!("{HELLO}\n(sleep 1; touch vivo) &\nsleep 30"), Some(300));
        assert_eq!(end, [Some(Trouble::Stopped)]);
        assert!(took < Duration::from_secs(3), "{took:?}");
        std::thread::sleep(Duration::from_millis(1200));
        assert!(!t.path().join("vivo").exists());
    }

    #[test]
    fn an_old_version_is_tried_again_and_a_fall_says_why() {
        let (e, end, _, _t) = play(&format!("case \"$*\" in *thinking-display*) echo \"error: unknown option '--thinking-display'\" >&2; exit 1;; esac\n{HELLO}\necho '{{\"type\":\"result\",\"is_error\":false}}'"), None);
        assert_eq!((e.len(), end), (1, vec![None]));
        assert_eq!(play("echo 'fetch failed' >&2; exit 1", None).1, [Some(Trouble::Offline)]);
        assert_eq!(play(&format!("{}\nsleep 30", HELLO.replace("mcp__wellcraft__notes_list", "Bash")), None).1, [Some(Trouble::Foreign("Bash".into()))]);
    }

    #[test]
    fn one_that_answers_and_does_not_leave_is_stopped() {
        let (_, end, took, _t) = play(&format!("{HELLO}\necho '{{\"type\":\"result\",\"is_error\":false}}'\nsleep 60"), None);
        assert_eq!(end, [None]);
        assert!(took > Duration::from_secs(4) && took < Duration::from_secs(9), "{took:?}");
    }
}
