//! «La tua IA» dentro l'app: il motore. La stessa logica di `mac/App/Assistant*.swift`, senza schermate.
//! L'app avvia il programma ufficiale già installato dalla persona, con l'accesso che la persona ci ha fatto: qui non si leggono né si
//! salvano credenziali. La pagina tiene le conversazioni che si vedono; qui stanno i programmi, il cancello delle scritture e i file.
//!
//! La pagina chiama `assistente.*` e legge ciò che succede con `assistente.novita {da}`: un elenco numerato, in ordine. Nell'app un evento
//! dice quando c'è qualcosa di nuovo; nel banco la stessa chiamata aspetta qualche secondo.

mod cancello;
mod claude;
mod codex;
mod file;
pub(crate) mod processo;
mod programmi;
#[cfg(test)]
mod prove;

use cancello::Gate;
use processo::Handle;
use serde_json::{json, Value};
use std::collections::{HashMap, VecDeque};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex, MutexGuard, OnceLock};
use std::time::Duration;

type Res = Result<Value, (String, String)>;
fn no(code: &str, m: impl std::fmt::Display) -> (String, String) {
    (code.into(), m.to_string())
}
fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Kind {
    Claude,
    ChatGpt,
}
impl Kind {
    fn of(v: &Value) -> Result<Kind, (String, String)> {
        match v.as_str() {
            Some("claude") => Ok(Kind::Claude),
            Some("chatgpt") => Ok(Kind::ChatGpt),
            _ => Err(no("invalid_argument", "Programma sconosciuto.")),
        }
    }
}

/// Perché non si va avanti, in una forma che il pannello sa spiegare.
#[derive(Clone, PartialEq, Debug)]
enum Trouble {
    Missing,
    LoggedOut,
    Offline,
    Limit,
    Busy,
    /// Il programma ha caricato qualcosa che non è di WellCraft: ci si ferma.
    Foreign(String),
    /// Il modello scelto non si può usare: non si passa a un altro di nascosto.
    Model,
    Server,
    SessionLost,
    Stopped,
    Other(String),
}
impl Trouble {
    fn json(&self) -> Value {
        let (k, d) = match self {
            Trouble::Missing => ("missing", ""),
            Trouble::LoggedOut => ("loggedOut", ""),
            Trouble::Offline => ("offline", ""),
            Trouble::Limit => ("limit", ""),
            Trouble::Busy => ("busy", ""),
            Trouble::Foreign(s) => ("foreign", s.as_str()),
            Trouble::Model => ("model", ""),
            Trouble::Server => ("server", ""),
            Trouble::SessionLost => ("sessionLost", ""),
            Trouble::Stopped => ("stopped", ""),
            Trouble::Other(s) => ("other", s.as_str()),
        };
        json!({ "tipo": k, "testo": d })
    }
}

/// Ciò che un programma racconta mentre risponde.
#[derive(Clone, PartialEq, Debug)]
enum Event {
    /// La conversazione dentro il programma, con il modello e la versione che dichiara, se li dichiara.
    Session { id: String, model: String, version: String },
    Delta(String),
    Text(String),
    Tool { name: String, id: String },
    ToolDone(String),
    /// Il riassunto del ragionamento che il programma decide di dare. Mai il ragionamento grezzo.
    Thinking,
    Thought(String),
    Waiting,
    Compacted,
}
impl Event {
    fn json(self) -> Value {
        match self {
            Event::Session { id, model, version } => json!({ "tipo": "sessione", "id": id, "modello": model, "versione": version }),
            Event::Delta(t) => json!({ "tipo": "pezzo", "testo": t }),
            Event::Text(t) => json!({ "tipo": "testo", "testo": t }),
            Event::Tool { name, id } => json!({ "tipo": "strumento", "nome": name, "id": id }),
            Event::ToolDone(id) => json!({ "tipo": "strumento_finito", "id": id }),
            Event::Thinking => json!({ "tipo": "pensa" }),
            Event::Thought(t) => json!({ "tipo": "pensiero", "testo": t }),
            Event::Waiting => json!({ "tipo": "attesa" }),
            Event::Compacted => json!({ "tipo": "riassunta" }),
        }
    }
}

/// Tutto ciò che serve per un turno. Gli strumenti sono quelli della pagina; il cancello li fa valere nel server.
struct Setup {
    server: PathBuf,
    database: PathBuf,
    gate: PathBuf,
    tools: Vec<String>,
    system: String,
    /// Una cartella per conversazione: il programma non vede altro, e la sua copia della conversazione si toglie da lì.
    folder: PathBuf,
    model: String,
    effort: Option<String>,
    files: Vec<file::Attached>,
    /// Falso dove si legge e basta: lo strumento per proporre modifiche non si offre nemmeno.
    proposes: bool,
}
const PROPOSE: &str = "proponi_modifiche";
impl Setup {
    fn offered(&self) -> Vec<String> {
        self.tools.iter().cloned().chain(self.proposes.then(|| PROPOSE.to_string())).collect()
    }
    /// Gli argomenti del server: l'archivio, il cancello e gli strumenti offerti.
    fn arguments(&self) -> Vec<String> {
        vec!["--db".into(), text(&self.database), "--confirm".into(), text(&self.gate), "--tools".into(), self.tools.join(",")]
    }
}
fn text(p: &Path) -> String {
    p.to_string_lossy().into_owned()
}

/// Un turno in corso, visto da un adattatore: dove raccontare e come sapere se la persona l'ha fermato.
struct Run<'a> {
    program: &'a programmi::Program,
    say: &'a dyn Fn(Event),
    /// L'esito, una volta sola: si dà appena c'è, perché il programma può metterci ancora qualche istante a uscire.
    end: &'a dyn Fn(Option<Trouble>),
    stop: &'a Stop,
}
/// Il fermo di un turno: vale anche se arriva fra un processo e il successivo.
#[derive(Default)]
struct Stop {
    asked: AtomicBool,
    now: Mutex<Option<Handle>>,
}
impl Stop {
    fn stopped(&self) -> bool {
        self.asked.load(Ordering::SeqCst)
    }
    /// Segna il processo di adesso. Se il fermo era già arrivato, lo ferma subito.
    fn watch(&self, h: &Handle) {
        *lock(&self.now) = Some(h.clone());
        if self.stopped() {
            h.stop();
        }
    }
    fn stop(&self) {
        self.asked.store(true, Ordering::SeqCst);
        if let Some(h) = lock(&self.now).as_ref() {
            h.stop();
        }
    }
}

struct Turn {
    /// La finestra che l'ha cominciato: solo lei ne riceve le novità.
    page: String,
    chat: String,
    stop: Arc<Stop>,
    gate: Arc<Gate>,
}

#[derive(Default)]
struct News {
    last: u64,
    list: VecDeque<(u64, Value)>,
}
static NEWS: OnceLock<(Mutex<HashMap<String, News>>, Condvar)> = OnceLock::new();
static TURNS: Mutex<Option<HashMap<String, Turn>>> = Mutex::new(None);
static TELL: OnceLock<Box<dyn Fn() + Send + Sync>> = OnceLock::new();
/// Oltre, i più vecchi si perdono: la pagina legge di continuo, e un arretrato così vuol dire che non c'è più.
const KEPT: usize = 20_000;

/// Chi vuole sapere quando c'è una novità (l'app avvisa la pagina).
pub fn on_change(f: impl Fn() + Send + Sync + 'static) {
    let _ = TELL.set(Box::new(f));
}
fn tell(page: &str, turn: &str, mut v: Value) {
    v["turno"] = json!(turn);
    let (m, c) = NEWS.get_or_init(Default::default);
    {
        let mut all = lock(m);
        let n = all.entry(page.into()).or_default();
        n.last += 1;
        let i = n.last;
        n.list.push_back((i, v));
        if n.list.len() > KEPT {
            n.list.pop_front();
        }
    }
    c.notify_all();
    if let Some(f) = TELL.get() {
        f();
    }
}
fn news(page: &str, from: u64, wait: Duration) -> Value {
    let (m, c) = NEWS.get_or_init(Default::default);
    let mut all = lock(m);
    if !wait.is_zero() {
        all = c.wait_timeout_while(all, wait, |a| a.get(page).is_none_or(|n| n.last <= from)).map(|r| r.0).unwrap_or_else(|e| e.into_inner().0);
    }
    let n = all.entry(page.into()).or_default();
    // Ciò che la pagina ha già letto non serve più.
    while n.list.front().is_some_and(|x| x.0 <= from) {
        n.list.pop_front();
    }
    json!({ "ultimo": n.last, "novita": n.list.iter().map(|x| x.1.clone()).collect::<Vec<_>>() })
}

fn turns<R>(f: impl FnOnce(&mut HashMap<String, Turn>) -> R) -> R {
    f(lock(&TURNS).get_or_insert_with(HashMap::new))
}
fn gate_of(turn: &Value) -> Option<Arc<Gate>> {
    turns(|t| t.get(turn.as_str()?).map(|x| x.gate.clone()))
}
fn string(v: &Value) -> String {
    v.as_str().unwrap_or("").to_string()
}
/// Un nome che finisce fra gli argomenti: solo lettere, cifre, trattini. Uno che comincia per trattino sarebbe letto come un'opzione.
fn plain(t: &str) -> bool {
    !t.is_empty() && !t.starts_with('-') && t.bytes().all(|b| b.is_ascii_alphanumeric() || b"_-.[]:/".contains(&b))
}

/// Comincia un turno. Torna subito; il resto arriva come novità, e l'ultima è `fine`.
fn start(a: &Value) -> Res {
    let (id, kind) = (string(&a["turno"]), Kind::of(&a["programma"])?);
    let tools: Vec<String> = a["strumenti"].as_array().map(|l| l.iter().map(string).collect()).unwrap_or_default();
    let (model, effort) = (string(&a["modello"]), a["impegno"].as_str().map(String::from));
    let fine = tools.iter().all(|t| plain(t)) && (model.is_empty() || plain(&model)) && effort.as_deref().is_none_or(plain) && a["sessione"].as_str().is_none_or(plain);
    if id.is_empty() || tools.is_empty() || !fine || turns(|t| t.contains_key(&id)) {
        return Err(no("invalid_argument", "Turno non valido."));
    }
    let page = string(&a["pagina"]);
    let end = |t: Trouble| {
        tell(&page, &id, json!({ "tipo": "fine", "guasto": t.json() }));
        Ok(Value::Null)
    };
    let Some(program) = programmi::find(kind) else { return end(Trouble::Missing) };
    let (Some(server), Some(database), Some(root)) = (programmi::server(), crate::archive(), file::root()) else { return end(Trouble::Server) };
    let (chat, alone) = (string(&a["conversazione"]), a["sola"] == true);
    // Una domanda sola ha una cartella sua: Claude toglie tutto ciò che riguarda una cartella, e in quella della conversazione cancellerebbe anche lei.
    let Ok(folder) = file::folder(&root, &if alone { file::uuid() } else { chat.clone() }) else { return end(Trouble::Server) };
    let listed: Vec<file::Attached> = a["file"].as_array().map(|l| l.iter().filter_map(file::Attached::of).collect()).unwrap_or_default();
    let files = if alone { file::copy(&listed, &root.join(&chat), &folder) } else { listed };
    let (name, to) = (id.clone(), page.clone());
    // Una domanda sola non scrive e non legge altre conversazioni: il cancello risponde no da sé.
    let Ok(gate) = Gate::open(move |v| {
        if !alone {
            tell(&to, &name, v);
        }
        !alone
    }) else {
        if alone {
            file::drop_folder(&folder);
        }
        return end(Trouble::Server);
    };
    let setup = Setup { server, database, gate: gate.folder().to_path_buf(), tools, system: string(&a["sistema"]), folder, model, effort, files, proposes: !alone };
    let (stop, gate) = (Arc::new(Stop::default()), Arc::new(gate));
    turns(|t| t.insert(id.clone(), Turn { page: page.clone(), chat, stop: stop.clone(), gate: gate.clone() }));
    let (message, session) = (string(&a["testo"]), a["sessione"].as_str().map(String::from));
    std::thread::spawn(move || {
        let seen = Mutex::new(session.clone());
        let say = |e: Event| {
            if let Event::Session { id: s, .. } = &e {
                *lock(&seen) = Some(s.clone());
            }
            tell(&page, &id, e.json());
        };
        let end = |t: Option<Trouble>| {
            let t = t.map(|t| if stop.stopped() { Trouble::Stopped } else { t });
            // Prima si chiude il cancello: chi aspettava riceve un no, e nessuna richiesta arriva dopo la fine.
            gate.close();
            tell(&page, &id, json!({ "tipo": "fine", "guasto": t.map(|t| t.json()) }));
        };
        let run = Run { program: &program, say: &say, end: &end, stop: &stop };
        match kind {
            Kind::Claude => claude::turn(&run, &message, session.as_deref(), &setup),
            Kind::ChatGpt => codex::turn(&run, &message, session.as_deref(), &setup),
        }
        if alone {
            // La copia che il programma tiene e la cartella del turno si tolgono subito: non è una conversazione.
            if let Some(s) = lock(&seen).clone() {
                forget(kind, &s, &setup.folder);
            }
            file::drop_folder(&setup.folder);
        }
        turns(|t| t.remove(&id));
    });
    Ok(Value::Null)
}

/// Chiede al programma di togliere la sua copia di una conversazione.
fn forget(kind: Kind, session: &str, folder: &Path) -> bool {
    programmi::find(kind).is_some_and(|p| match kind {
        Kind::Claude => claude::forget(&p, folder),
        Kind::ChatGpt => codex::forget(&p, session),
    })
}

/// Ferma i turni scelti e aspetta che i loro processi siano usciti: su Windows una cartella in uso non si toglie.
fn quiet(which: impl Fn(&Turn) -> bool) {
    turns(|t| t.values().filter(|x| which(x)).for_each(|x| x.stop.stop()));
    for _ in 0..160 {
        if !turns(|t| t.values().any(&which)) {
            return;
        }
        std::thread::sleep(Duration::from_millis(50));
    }
}
/// Per «Cancella tutto»: ferma ogni turno e torna ciò che resta da fare dopo aver tolto la cartella, cioè chiedere a Claude e ChatGPT di
/// togliere le loro copie. Le conversazioni si leggono prima: dopo non si saprebbe più quali sono.
pub fn wiping() -> impl FnOnce() {
    wiping_only(|_| true)
}
/// Solo le conversazioni il cui file (`Conversazioni/<id>.json`) è fra questi: una cancellazione interrotta, all'avvio dopo.
pub fn wiping_only(mine: impl Fn(&str) -> bool) -> impl FnOnce() {
    quiet(|_| true);
    let mut copies = vec![];
    if let Some(root) = file::root().filter(|r| r.is_dir()) {
        for c in file::load(&root) {
            if !mine(&format!("Conversazioni/{}.json", c["id"].as_str().unwrap_or(""))) { continue }
            let folder = file::real(&root).join(c["id"].as_str().unwrap_or(""));
            for (k, v) in c["known"].as_object().into_iter().flatten() {
                if let (Ok(kind), Some(s)) = (Kind::of(&json!(k)), v["session"].as_str()) {
                    copies.push((kind, s.to_string(), folder.clone()));
                }
            }
        }
    }
    move || {
        if !copies.is_empty() {
            std::thread::spawn(move || copies.iter().for_each(|(k, s, f)| {
                let _ = forget(*k, s, f);
            }));
        }
    }
}
/// Una finestra chiusa o ripartita: ciò che era in corso non ha più chi lo ascolta. Torna il numero dell'ultima novità.
pub fn gone(page: &str) -> u64 {
    quiet(|t| t.page == page);
    lock(&NEWS.get_or_init(Default::default).0).entry(page.into()).or_default().last
}
/// Alla chiusura dell'app: ferma i programmi avviati da qui e toglie le cartelle dei cancelli.
pub fn shutdown() {
    turns(|t| {
        t.values().for_each(|x| {
            x.stop.stop();
            x.gate.close();
        })
    });
    processo::stop_everything();
}

pub fn call(cmd: &str, a: &Value) -> Res {
    let root = || file::root().ok_or_else(|| no("store", "L'archivio non è ancora aperto."));
    let bad = |e: std::io::Error| no("file", e);
    match cmd.trim_start_matches("assistente.") {
        // Quali programmi ci sono, e se c'è il server di WellCraft.
        "trova" => Ok(json!({ "claude": programmi::find(Kind::Claude).is_some(), "chatgpt": programmi::find(Kind::ChatGpt).is_some(), "server": programmi::server().is_some() })),
        // Collegato all'account della persona? Si guarda solo com'è finito il comando: ciò che stampa non si legge.
        "accesso" => {
            let kind = Kind::of(&a["programma"])?;
            let args: &[&str] = if kind == Kind::Claude { &["auth", "status"] } else { &["login", "status"] };
            Ok(json!(programmi::find(kind).is_some_and(|p| processo::exit_code(&p, args, None, 20) == Some(0))))
        }
        "versione" => Ok(json!(programmi::find(Kind::of(&a["programma"])?).and_then(|p| processo::first_line(&p, &["--version"], 10)))),
        "modelli" => Ok(programmi::find(Kind::ChatGpt).map(|p| codex::models(&p)).unwrap_or(json!([]))),
        "avvia" => start(a),
        "ferma" => {
            if let Some(s) = turns(|t| t.get(a["turno"].as_str().unwrap_or("")).map(|x| x.stop.clone())) {
                s.stop();
            }
            Ok(Value::Null)
        }
        "riparti" => Ok(json!({ "ultimo": gone(a["pagina"].as_str().unwrap_or("")) })),
        "novita" => Ok(news(a["pagina"].as_str().unwrap_or(""), a["da"].as_u64().unwrap_or(0), Duration::from_millis(a["attesa"].as_u64().unwrap_or(0).min(10_000)))),
        // La risposta della persona a una scheda di modifiche.
        "rispondi" => Ok(json!(gate_of(&a["turno"]).is_some_and(|g| g.answer(a["richiesta"].as_str().unwrap_or(""), a["decisione"].as_str().unwrap_or("no"))))),
        // La risposta della pagina a chi cerca fra le altre conversazioni.
        "letto" => Ok(json!(gate_of(&a["turno"]).is_some_and(|g| g.looked(a["richiesta"].as_str().unwrap_or(""), &a["risultato"])))),
        "conversazioni" => {
            let root = root()?;
            let chats = file::load(&root);
            file::tidy(&root, &chats);
            Ok(json!(chats))
        }
        "salva" => file::save(&root()?, &a["conversazione"]).map(|_| Value::Null).map_err(bad),
        // Si toglie qui; poi, se il programma c'è, anche la copia sua. `resta`: i programmi che non sono riusciti a toglierla.
        "elimina" => {
            let (root, id) = (root()?, string(&a["id"]));
            quiet(|t| t.chat == id);
            // Claude ritrova la sua copia solo dal percorso vero, e dopo l'eliminazione non lo si può più ricavare.
            let folder = file::real(&root).join(&id);
            file::remove(&root, &id).map_err(bad)?;
            let left: Vec<&str> = ["claude", "chatgpt"].into_iter().filter(|k| a["sessioni"][*k].as_str().is_some_and(|s| !Kind::of(&json!(k)).is_ok_and(|kind| forget(kind, s, &folder)))).collect();
            Ok(json!({ "resta": left }))
        }
        "dimentica" => {
            let folder = file::folder(&root()?, a["id"].as_str().unwrap_or("")).map_err(bad)?;
            Ok(json!(forget(Kind::of(&a["programma"])?, a["sessione"].as_str().unwrap_or(""), &folder)))
        }
        "allega" => file::take(&root()?, a).map_err(|e| no(e, e)),
        "togli_allegato" => {
            file::detach(&root()?, a["id"].as_str().unwrap_or(""), a["stored"].as_str().unwrap_or(""));
            Ok(Value::Null)
        }
        // Solo nel banco e nelle prove: che cosa deve fare la IA finta. Su Windows non esiste.
        #[cfg(not(windows))]
        "prova" => {
            programmi::fake(a);
            Ok(Value::Null)
        }
        _ => Err(no("unknown_command", format!("Comando sconosciuto: {cmd}"))),
    }
}
