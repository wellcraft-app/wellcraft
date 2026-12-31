//! Dove sta il programma della persona, e dove sta il server di WellCraft. Un programma non si cerca nella cartella corrente né si avvia
//! con cmd.exe: di un `.cmd` di npm si legge che cosa avvia, e si avvia quello.

use super::Kind;
use std::path::{Path, PathBuf};

/// Che cosa si avvia davvero: un eseguibile, e ciò che gli va detto prima degli argomenti (lo script, per chi l'ha installato con npm).
#[derive(Debug, Clone, PartialEq)]
pub struct Program {
    pub exe: PathBuf,
    pub before: Vec<PathBuf>,
}

/// Il server accanto all'app. Nel banco sta accanto al banco; nelle prove una cartella sopra.
pub fn server() -> Option<PathBuf> {
    let exe = std::env::current_exe().ok()?;
    let name = if cfg!(windows) { "wellcraft-mcp.exe" } else { "wellcraft-mcp" };
    let here = exe.parent()?.join(name);
    if here.is_file() {
        return Some(here);
    }
    if cfg!(debug_assertions) {
        return exe.parent()?.parent().map(|d| d.join(name)).filter(|p| p.is_file());
    }
    None
}

#[cfg(windows)]
pub fn find(kind: Kind) -> Option<Program> {
    let var = |v: &str| std::env::var_os(v).map(PathBuf::from).filter(|p| p.is_absolute());
    search(kind, &places(kind, var("USERPROFILE"), var("APPDATA"), var("LOCALAPPDATA")), &path_dirs())
}
#[cfg(windows)]
fn path_dirs() -> Vec<PathBuf> {
    std::env::var_os("PATH").map(|p| std::env::split_paths(&p).collect()).unwrap_or_default()
}
/// Fuori da Windows esiste solo la IA finta delle prove: mai il programma vero di chi sviluppa.
#[cfg(not(windows))]
pub fn find(kind: Kind) -> Option<Program> {
    let f = super::lock(&FAKE);
    let p = f.get(if kind == Kind::Claude { "claude" } else { "chatgpt" })?;
    let p = PathBuf::from(p);
    p.is_file().then_some(Program { exe: p, before: vec![] })
}
#[cfg(not(windows))]
static FAKE: std::sync::Mutex<std::collections::BTreeMap<String, String>> = std::sync::Mutex::new(std::collections::BTreeMap::new());
/// `{claude, chatgpt}`: i percorsi della IA finta. Le chiavi che cominciano per `IA_FINTA` le dicono che cosa fare. Un nullo toglie.
#[cfg(not(windows))]
pub fn fake(v: &serde_json::Value) {
    let mut f = super::lock(&FAKE);
    for (k, v) in v.as_object().into_iter().flatten().filter(|x| ["claude", "chatgpt"].contains(&x.0.as_str()) || x.0.starts_with("IA_FINTA")) {
        match v.as_str() {
            Some(s) => f.insert(k.clone(), s.into()),
            None => f.remove(k),
        };
    }
}
#[cfg(not(windows))]
pub fn fake_env() -> Vec<(String, String)> {
    super::lock(&FAKE).iter().filter(|x| x.0.starts_with("IA_FINTA")).map(|(k, v)| (k.clone(), v.clone())).collect()
}

/// I posti dove i programmi si installano: un'app aperta da prima può avere un PATH vecchio.
#[cfg(any(windows, test))]
fn places(kind: Kind, home: Option<PathBuf>, roaming: Option<PathBuf>, local: Option<PathBuf>) -> Vec<PathBuf> {
    let mut l = vec![];
    if let Some(h) = &home {
        l.extend([h.join(".local").join("bin"), h.join(".bun").join("bin"), h.join(".volta").join("bin"), h.join("scoop").join("shims")]);
        if kind == Kind::Claude {
            l.push(h.join(".claude").join("local"));
        }
    }
    l.extend(roaming.map(|r| r.join("npm")));
    if let Some(d) = &local {
        l.extend([d.join("Microsoft").join("WinGet").join("Links"), d.join("Volta").join("bin"), d.join("pnpm")]);
    }
    l
}

/// Prima i posti soliti, poi il PATH. In ognuno prima l'eseguibile, poi il `.cmd` di npm.
#[cfg(any(windows, test))]
fn search(kind: Kind, places: &[PathBuf], path: &[PathBuf]) -> Option<Program> {
    let name = if kind == Kind::Claude { "claude" } else { "codex" };
    // In WindowsApps e nella sua cartella «claude.exe» è l'app con la finestra, non Claude Code.
    let app = |d: &Path| d.components().any(|c| ["windowsapps", "anthropicclaude"].contains(&c.as_os_str().to_string_lossy().to_lowercase().as_str()));
    places.iter().chain(path).filter(|d| d.is_absolute() && !app(d)).find_map(|d| {
        let exe = d.join(format!("{name}.exe"));
        if exe.is_file() {
            return Some(Program { exe, before: vec![] });
        }
        let cmd = d.join(format!("{name}.cmd"));
        let target = shim(&std::fs::read_to_string(&cmd).ok()?, d)?;
        if target.extension().is_some_and(|e| e.eq_ignore_ascii_case("exe")) {
            return Some(Program { exe: target, before: vec![] });
        }
        // Uno script vuole Node: prima quello accanto, come fa npm, poi quello del PATH.
        let node = std::iter::once(d).chain(path).filter(|d| d.is_absolute()).map(|d| d.join("node.exe")).find(|p| p.is_file()).or_else(node_home)?;
        Some(Program { exe: node, before: vec![target] })
    })
}
#[cfg(any(windows, test))]
fn node_home() -> Option<PathBuf> {
    std::env::var_os("ProgramFiles").map(|p| PathBuf::from(p).join("nodejs").join("node.exe")).filter(|p| p.is_file())
}

/// Che cosa avvia un `.cmd` di npm: il percorso fra virgolette dopo `%dp0%` (o `%~dp0`) che finisce in .js o .exe ed esiste.
#[cfg(any(windows, test))]
fn shim(text: &str, dir: &Path) -> Option<PathBuf> {
    text.split('"').filter_map(|s| s.strip_prefix("%dp0%").or_else(|| s.strip_prefix("%~dp0"))).map(|s| s.trim_start_matches(['\\', '/'])).filter(|s| {
        let l = s.to_lowercase();
        // `node.exe` accanto è l'interprete, non il programma.
        l != "node.exe" && [".js", ".cjs", ".mjs", ".exe"].iter().any(|e| l.ends_with(e))
    }).map(|s| s.split(['\\', '/']).fold(dir.to_path_buf(), |p, c| p.join(c))).find(|p| p.is_file())
}

/// Il PATH dell'app, con davanti la cartella del programma (e quella dello script, per chi l'ha installato con npm).
pub fn path(p: &Program) -> std::ffi::OsString {
    let old = std::env::var_os("PATH").unwrap_or_default();
    let own = p.exe.parent().map(Path::to_path_buf);
    std::env::join_paths(own.into_iter().chain(std::env::split_paths(&old))).unwrap_or(old)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn put(d: &Path, name: &str, text: &str) -> PathBuf {
        let p = name.split('/').fold(d.to_path_buf(), |p, c| p.join(c));
        std::fs::create_dir_all(p.parent().unwrap()).unwrap();
        std::fs::write(&p, text).unwrap();
        p
    }
    const NPM: &str = "@ECHO off\r\nGOTO start\r\n:find_dp0\r\nSET dp0=%~dp0\r\nEXIT /b\r\n:start\r\nSETLOCAL\r\nCALL :find_dp0\r\n\r\nIF EXIST \"%dp0%\\node.exe\" (\r\n  SET \"_prog=%dp0%\\node.exe\"\r\n) ELSE (\r\n  SET \"_prog=node\"\r\n)\r\n\r\nendLocal & goto #_undefined_# 2>NUL || title %COMSPEC% & \"%_prog%\"  \"%dp0%\\node_modules\\@openai\\codex\\bin\\codex.js\" %*\r\n";

    #[test]
    fn finds_the_program_without_cmd_exe() {
        let t = tempfile::tempdir().unwrap();
        let home = t.path().join("Città di Prova");
        let npm = home.join("AppData").join("npm");
        put(&npm, "codex.cmd", NPM);
        let places = places(Kind::ChatGpt, Some(home.clone()), Some(home.join("AppData")), None);
        // Lo script manca: niente da avviare, e il `.cmd` non si usa mai così com'è.
        assert_eq!(search(Kind::ChatGpt, &places, &[]), None);
        let js = put(&npm, "node_modules/@openai/codex/bin/codex.js", "x");
        let node = put(t.path(), "node/node.exe", "x");
        let path = [PathBuf::from("."), t.path().join("node")];
        assert_eq!(search(Kind::ChatGpt, &places, &path), Some(Program { exe: node, before: vec![js] }));
        assert_eq!(search(Kind::Claude, &places, &path), None);

        // Un `.cmd` che porta a un eseguibile: si avvia quello, senza Node.
        put(&npm, "claude.cmd", "@\"%~dp0\\node_modules\\@anthropic-ai\\claude-code\\bin\\claude.exe\" %*");
        let exe = put(&npm, "node_modules/@anthropic-ai/claude-code/bin/claude.exe", "x");
        assert_eq!(search(Kind::Claude, &places, &[]).unwrap().exe, exe);

        // L'installazione di Claude Code viene prima di quella di npm e del PATH.
        let own = put(&home, ".local/bin/claude.exe", "x");
        assert_eq!(search(Kind::Claude, &places, &[npm.clone()]).unwrap(), Program { exe: own, before: vec![] });
    }

    #[test]
    fn the_desktop_app_is_not_claude_code() {
        let t = tempfile::tempdir().unwrap();
        for d in ["Microsoft/WindowsApps", "AnthropicClaude"] {
            put(t.path(), &format!("{d}/claude.exe"), "x");
        }
        let path = [t.path().join("Microsoft").join("WindowsApps"), t.path().join("AnthropicClaude"), PathBuf::from("bin")];
        assert_eq!(search(Kind::Claude, &[], &path), None);
    }
}
