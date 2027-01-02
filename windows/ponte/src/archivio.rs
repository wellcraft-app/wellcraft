//! Tutto l'archivio insieme: esportarlo, sostituirlo, cancellarlo, con i file che gli stanno accanto. Regole di `MoreData` e `DataFiles` (apple/App).
//!
//! `archivio.stato`                         → { file: quanti tra foto e documenti si esportano }
//! `archivio.esporta` {percorso}            → { file, nome, mancano: [titoli] }: un `.json`, oppure una cartella nuova con dentro anche foto e documenti
//! `archivio.leggi` {percorso}              → { tipo: "archivio", nome, righe, esportato, impronta } | { tipo: "sedute", nome, testo }; il file dev'essere scelto dalla persona
//! `archivio.importa` {percorso, impronta}  → { mancano: [titoli] }: sostituisce tutto, dopo una copia dei dati attuali riletta e confrontata; gli allegati entrano prima
//! `archivio.copia`                         → {}: la copia prima di importare sedute; se non riesce non si importa
//! `archivio.prova`                         → {}: i dati di prova al posto dei propri, dopo la copia
//! `archivio.cancella` {ovunque}            → { restano: [cartelle], scollegato }: «Cancella tutto»
//! `archivio.togli_prova`                   → {}: «Togli i dati di prova»: i dati, non le copie né i file, che servono per tornare indietro. Se i dati
//!                                          di prova non ci sono più (`no_demo`) non cancella niente
//! `archivio.resti`                         → { restano: [cartelle] }: riprova a togliere i file che una cancellazione ha lasciato
//! `archivio.finita`                        → {}: dopo una cancellazione la pagina ha tolto riquadri, bozze e avvisi (interrotta.rs)
//! Con i dati di prova i file accanto all'archivio non si leggono e non si toccano.

use crate::{files, interrotta::{self, Mark}, sync};
use serde_json::{json, Value};
use std::collections::{BTreeMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::{Mutex, MutexGuard};
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use wellcraft_core::CoreError;

const DUMP: &str = "wellcraft.json";
const COPIES: &str = "Copie";
const PREFIXES: [&str; 3] = ["prima-dell-importazione-", "prima-dei-dati-di-prova-", "prima-di-collegare-"];
type Res = Result<Value, CoreError>;

fn core(cmd: &str, args: Value) -> Res {
    wellcraft_core::call(cmd, &args)
}
fn bad(code: &str, m: impl Into<String>) -> CoreError {
    CoreError::new(match code { "no_copy" => "no_copy", "export" => "export", "files" => "files", _ => "invalid_file" }, m.into())
}
fn no_copy() -> CoreError {
    bad("no_copy", "La copia dei dati attuali non è riuscita: non è stato importato nulla.")
}
/// Dove stanno i file della persona; niente con i dati di prova.
fn root() -> Option<PathBuf> {
    let o = crate::OPENED.get()?.as_ref().ok()?;
    if o.demo { None } else { o.path.parent().map(Path::to_path_buf) }
}
/// I file che hanno una voce: solo questi si esportano e si importano. Gli altri sono rimasti sul disco.
pub(crate) fn owned() -> Result<HashSet<String>, CoreError> {
    Ok(core("files.owned", json!({}))?["files"].as_array().into_iter().flatten().filter_map(|f| f.as_str().map(String::from)).collect())
}
/// Dove i dati nominano un file: tabella, colonna, cartella. Le stesse di `PLACES` in core/src/files.rs (lo controlla una prova).
const PLACES: [(&str, &str, &str); 3] = [("documents", "file_path", "Salute/Documenti"), ("area_docs", "file_path", "Documenti"), ("progress_photos", "path", "Foto")];
/// Ogni voce di un'esportazione che ha un file: il suo percorso, e la riga con la colonna in cui sta scritto.
fn each(dump: &mut Value, mut f: impl FnMut(String, &mut Value, &str)) {
    let path = |folder: &str, v: &Value, col: &str| {
        let v = v[col].as_str()?;
        let name = if folder == "Foto" { v.strip_prefix("Foto/").unwrap_or(v) } else { v };
        (!name.is_empty() && !name.contains(['/', '\\']) && name != "." && name != "..").then(|| format!("{folder}/{name}"))
    };
    for (table, col, folder) in PLACES {
        for r in dump["tables"][table].as_array_mut().into_iter().flatten() {
            if let Some(p) = path(folder, r, col) { f(p, r, col) }
        }
    }
    for r in dump["tables"]["doc_queue"].as_array_mut().into_iter().flatten().filter(|r| r["state"] != "done") {
        let folder = if r["area"] == "health" { "Salute/Documenti" } else { "Documenti" };
        if let Some(p) = path(folder, r, "file_path") { f(p, r, "file_path") }
    }
}
/// I file che i dati nominano, ognuno con le parole per riconoscerlo: il titolo, o la data di una foto.
fn named(dump: &mut Value) -> BTreeMap<String, String> {
    let mut out = BTreeMap::new();
    each(dump, |p, r, _| {
        let title = ["title", "date"].iter().filter_map(|k| r[*k].as_str()).find(|t| !t.is_empty()).unwrap_or(&p).to_string();
        out.insert(p, title);
    });
    out
}
fn at(root: &Path, file: &str) -> Option<PathBuf> {
    let (d, n) = file.rsplit_once('/')?;
    files::own(root, d, n)
}
fn name(p: &Path) -> String {
    p.file_name().unwrap_or_default().to_string_lossy().into_owned()
}

fn dump() -> Res {
    let mut all = core("system.export_all", json!({}))?;
    all["exported_at"] = json!(chrono::Utc::now().format("%Y-%m-%dT%H:%M:%SZ").to_string());
    all["app"] = json!("WellCraft");
    Ok(all)
}
/// Scrive accanto e poi rinomina: un disco pieno non lascia un file a metà al posto di quello buono. Il nome provvisorio è sempre nuovo: accanto al file
/// scelto possono essercene altri della persona.
pub fn write(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    use std::io::Write;
    static TURN: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
    let turn = TURN.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    let part = path.with_file_name(format!("{}.{}-{}-{turn}.parte", name(path), std::process::id(), chrono::Utc::now().timestamp_millis()));
    let mut f = std::fs::OpenOptions::new().write(true).create_new(true).open(&part)?;
    let done = f.write_all(bytes).and_then(|_| f.sync_all());
    drop(f);
    done.and_then(|_| std::fs::rename(&part, path)).inspect_err(|_| drop(std::fs::remove_file(&part)))
}

fn export(to: &Path) -> Res {
    let mut data = dump()?;
    let names = if root().is_some() { named(&mut data) } else { BTreeMap::new() };
    pack(root().as_deref(), to, &data, &names)
}
/// Un file che manca o che non si legge non ferma gli altri, ma si dice quale; uno che non si riesce a scrivere ferma tutto.
fn pack(root: Option<&Path>, to: &Path, data: &Value, names: &BTreeMap<String, String>) -> Res {
    let text = serde_json::to_vec_pretty(data).map_err(|e| bad("export", e.to_string()))?;
    let io = |e: std::io::Error| bad("export", format!("L'esportazione non è riuscita: {e}"));
    let mut missing = vec![];
    if to.extension().is_some_and(|e| e.eq_ignore_ascii_case("json")) {
        write(to, &text).map_err(io)?;
        return Ok(json!({ "file": 0, "nome": name(to), "mancano": names.values().collect::<Vec<_>>() }));
    }
    // Una cartella nuova: mai dentro una che c'è già.
    std::fs::create_dir(to).map_err(io)?;
    let done = (|| {
        let mut n = 0;
        for (f, title) in names {
            let from = root.and_then(|r| at(r, f)).filter(|p| p.symlink_metadata().is_ok_and(|m| m.is_file()));
            let (Some(bytes), Some(dest)) = (from.and_then(|p| std::fs::read(p).ok()), at(to, f)) else { missing.push(title.clone()); continue };
            if let Some(d) = dest.parent() { std::fs::create_dir_all(d)? }
            std::fs::write(dest, bytes)?;
            n += 1;
        }
        std::fs::write(to.join(DUMP), &text).map(|_| n)
    })();
    // Una cartella a metà sembrerebbe un'esportazione buona: è nuova e l'abbiamo fatta noi, quindi si toglie.
    let n = done.map_err(|e| { let _ = std::fs::remove_dir_all(to); io(e) })?;
    Ok(json!({ "file": n, "nome": name(to), "mancano": missing }))
}

/// Il file scelto, e la cartella esportata se è il suo `wellcraft.json`: la finestra di Windows sceglie file, non cartelle.
fn source(path: &str) -> Result<(Vec<u8>, String, Option<PathBuf>), CoreError> {
    let unread = || bad("", "Non riesco a leggere il file.");
    let p = files::chosen(path).map_err(|_| unread())?;
    let b = std::fs::read(&p).map_err(|_| unread())?;
    let folder = match p.parent().filter(|_| name(&p) == DUMP) {
        Some(d) => (!files::present(d).map_err(|_| unread())?.is_empty()).then(|| d.to_path_buf()),
        None => None,
    };
    let called = folder.as_deref().map_or_else(|| name(&p), name);
    Ok((b, called, folder))
}
fn archive(b: &[u8]) -> Result<Option<(Value, usize)>, CoreError> {
    let t = files::text(b);
    let t = t.trim_start_matches(|c: char| c == '\u{feff}' || c.is_whitespace());
    if !t.starts_with('{') {
        return Ok(None);
    }
    let v: Value = serde_json::from_str(t).unwrap_or(Value::Null);
    let Some(tables) = v["tables"].as_object().filter(|_| v["format"] == "wellcraft") else {
        return Err(bad("", "Il file non è un'esportazione di WellCraft. Non è stato salvato nulla."));
    };
    if v["version"].as_i64().unwrap_or(1) > 1 {
        return Err(bad("", "Il file viene da una versione più recente di WellCraft. Non è stato salvato nulla."));
    }
    let rows = tables.values().map(|t| t.as_array().map_or(0, Vec::len)).sum();
    Ok(Some((v, rows)))
}

/// L'impronta di un file: dice se alla conferma è ancora quello dell'anteprima. Non è una firma: non protegge da chi volesse ingannarla.
fn print(b: &[u8]) -> String {
    use std::hash::{Hash, Hasher};
    let mut h = std::collections::hash_map::DefaultHasher::new();
    b.hash(&mut h);
    format!("{:016x}-{}", h.finish(), b.len())
}

/// Una copia dei dati attuali accanto all'archivio.
pub fn safety_copy(label: &str) -> Option<PathBuf> {
    let dir = crate::root()?.join(COPIES);
    std::fs::create_dir_all(&dir).ok()?;
    let now = chrono::Local::now();
    let p = dir.join(format!("{label}-{}-{}.json", now.format("%Y-%m-%d"), now.timestamp_millis()));
    write(&p, dump().ok()?.to_string().as_bytes()).ok()?;
    Some(p)
}
/// Fa la copia, la rilegge dal disco e la passa a chi sostituisce: il nucleo va avanti solo se è buona e se intanto nessuno ha scritto.
fn replace(label: &str, run: impl Fn(Value) -> Res) -> Result<(), CoreError> {
    for turn in 1..=3 {
        let p = safety_copy(label).ok_or_else(no_copy)?;
        let copy = std::fs::read(&p).ok().and_then(|b| serde_json::from_slice(&b).ok()).ok_or_else(no_copy)?;
        match run(copy) {
            Ok(_) => return Ok(()),
            Err(e) if e.code == "changed" && turn < 3 => drop(std::fs::remove_file(&p)),
            Err(e) => return Err(e),
        }
    }
    Err(no_copy())
}

/// Mette accanto all'archivio foto e documenti di una cartella esportata, PRIMA che i dati si sostituiscano: se qualcosa non riesce si toglie ciò che
/// si è messo e non è cambiato nulla. La cartella può averla preparata chiunque: solo file con una voce e di tipo ammesso. Uno che c'è già con lo
/// stesso nome e un altro contenuto resta dov'è: quello nuovo prende un nome nuovo, e la sua voce lo segue. Anche se nella cartella il file manca:
/// la voce prende un nome che non c'è, e risulta senza file. Così nessuna voce apre il documento di un'altra. Se però qui la stessa voce (`own`: percorso
/// e titolo) ha già quel file, è il suo e resta; anche con un altro titolo, se il nome l'ha dato l'app: è lo stesso documento, rinominato. Risponde con i file messi e i titoli di quelli che nella cartella non ci sono.
fn bring(from: &Path, to: &Path, own: &BTreeMap<String, String>, dump: &mut Value) -> Result<(Vec<PathBuf>, Vec<String>), CoreError> {
    let unread = || bad("files", "Non riesco a leggere le foto e i documenti della cartella: non è stato importato nulla.");
    let there: HashSet<String> = files::present(from).map_err(|_| unread())?.into_iter().collect();
    let (mut put, mut missing, mut renamed) = (vec![], vec![], BTreeMap::new());
    let fresh = |f: &str| format!("{}.{}", files::unique(), Path::new(f).extension().unwrap_or_default().to_string_lossy());
    let done = named(dump).into_iter().try_for_each(|(f, title)| {
        let kind = files::sort(&Path::new(&f).extension().unwrap_or_default().to_string_lossy().to_lowercase());
        let good = there.contains(&f) && kind.is_some() && (kind != Some("text") || f.starts_with("Documenti/"));
        let (true, Some(a), Some(mut b)) = (good, at(from, &f), at(to, &f)) else {
            if let Some(m) = at(to, &f).and_then(|b| b.symlink_metadata().ok()) {
                if m.is_file() && (own.get(&f) == Some(&title) || files::given(&f)) { return Ok(()) }
                renamed.insert(f.clone(), fresh(&f));
            }
            missing.push(title);
            return Ok(());
        };
        let bytes = std::fs::read(a).map_err(|_| unread())?;
        if b.symlink_metadata().is_ok() {
            if std::fs::read(&b).is_ok_and(|old| old == bytes) { return Ok(()) }
            let new = fresh(&f);
            b.set_file_name(&new);
            renamed.insert(f, new);
        }
        let done = b.parent().map_or(Ok(()), std::fs::create_dir_all).and_then(|_| write(&b, &bytes));
        put.push(b.clone());
        if done.is_ok() && std::fs::read(&b).is_ok_and(|x| x == bytes) { return Ok(()) }
        Err(bad("files", "Non riesco a copiare le foto e i documenti della cartella: non è stato importato nulla. Libera un po’ di spazio e riprova."))
    });
    if let Err(e) = done {
        take_back(&put);
        return Err(e);
    }
    each(dump, |p, r, col| {
        if let Some(n) = renamed.get(&p) {
            let old = r[col].as_str().unwrap_or("");
            r[col] = json!(if p.starts_with("Foto/") && old.starts_with("Foto/") { format!("Foto/{n}") } else { n.clone() });
        }
    });
    Ok((put, missing))
}
fn take_back(put: &[PathBuf]) {
    for p in put { let _ = std::fs::remove_file(p); }
}
/// Una sostituzione alla volta. Con due finestre, la seconda troverebbe già al loro posto gli allegati della prima e non li conterebbe come suoi: se la
/// prima poi non riesce e li toglie, le voci della seconda resterebbero senza file. Anche la pulizia dopo una cancellazione e il controllo dei file
/// rimasti (`files::keep`) aspettano il loro turno.
/// L'ordine è sempre lo stesso, o ci si blocca a vicenda: prima il turno degli scambi (`sync::hold`), poi questo. Chi ha già questo non aspetta uno scambio.
static SWAPPING: Mutex<()> = Mutex::new(());
pub(crate) fn swapping() -> MutexGuard<'static, ()> {
    SWAPPING.lock().unwrap_or_else(|e| e.into_inner())
}
/// Prima gli allegati, poi i dati: se i dati non si sostituiscono, gli allegati appena messi si tolgono. `to`: dove stanno i file della persona, niente
/// con i dati di prova. `own`: i file che hanno una voce adesso, letti quando tocca a noi. Senza allegati accanto (`from` vuoto) valgono quelli già qui con lo stesso nome: è la propria copia che torna. Gli altri mancano.
fn import(from: Option<&Path>, to: Option<&Path>, own: impl FnOnce() -> BTreeMap<String, String>, mut dump: Value, swap: impl FnOnce(&Value) -> Result<(), CoreError>) -> Result<Vec<String>, CoreError> {
    let _one = swapping();
    let (put, missing) = match (from, to) {
        (Some(from), Some(to)) => bring(from, to, &own(), &mut dump)?,
        (None, Some(to)) => (vec![], named(&mut dump).into_iter().filter(|(f, _)| !at(to, f).is_some_and(|p| p.symlink_metadata().is_ok_and(|m| m.is_file()))).map(|(_, title)| title).collect()),
        (_, None) => (vec![], vec![]),
    };
    swap(&dump).inspect_err(|_| take_back(&put))?;
    Ok(missing)
}

/// Toglie foto, documenti, copie e conversazioni. Solo queste cartelle, mai la radice: lì c'è l'archivio.
/// Risponde con quelle che non è riuscita a togliere, e segna i file rimasti (resti.rs).
pub fn wipe() -> Vec<String> {
    wipe_but(&Ok(HashSet::new()))
}
/// Come `wipe`, ma restano i file che ora hanno una voce: sono arrivati dopo la cancellazione. Se non si può sapere quali sono, foto e documenti
/// restano tutti, e si riprova quando l'archivio risponde.
fn wipe_but(mine: &Result<HashSet<String>, CoreError>) -> Vec<String> {
    let Some(root) = root() else { return vec![] };
    // Una risposta in corso terrebbe aperta la sua cartella, e poi la riscriverebbe.
    let copies = crate::assistente::wiping();
    let left = FOLDERS.into_iter().filter(|f| {
        let p = f.split('/').fold(root.clone(), |p, d| p.join(d));
        // Un collegamento porta altrove: non è una cartella nostra.
        p.symlink_metadata().is_ok_and(|m| m.is_dir()) && !match mine {
            Ok(mine) => empty(&p, f, mine),
            Err(_) => !PLACES.iter().any(|x| x.2 == *f) && empty(&p, f, &HashSet::new()),
        }
    }).map(String::from).collect::<Vec<_>>();
    crate::resti::note(&root, &left);
    crate::blocchi::clear(&root);
    crate::cartelle::forget(&root);   // i nomi dei file già visti sono dati della persona
    copies();
    left
}
/// Svuota una cartella, tranne i file di `mine`. Falso se è rimasto qualcos'altro.
fn empty(p: &Path, folder: &str, mine: &HashSet<String>) -> bool {
    if !mine.iter().any(|m| m.rsplit_once('/').is_some_and(|x| x.0 == folder)) {
        return files::gone(std::fs::remove_dir_all(p));
    }
    let Ok(all) = std::fs::read_dir(p) else { return false };
    let mut done = true;
    for e in all {
        let Ok(e) = e else { done = false; continue };
        if mine.contains(&format!("{folder}/{}", e.file_name().to_string_lossy())) { continue }
        let dir = e.file_type().is_ok_and(|t| t.is_dir());
        done &= if dir { std::fs::remove_dir_all(e.path()) } else { std::fs::remove_file(e.path()) }.is_ok();
    }
    done
}
pub(crate) const FOLDERS: [&str; 5] = ["Foto", "Salute/Documenti", "Documenti", COPIES, "Conversazioni"];
/// I dati non ci sono più: da qui ogni passo si fa comunque, anche se quello prima non è riuscito. Il primo tiene la persona dentro l'app.
fn after_erasing(stay: impl FnOnce() -> Res, unlink: impl FnOnce() -> bool, clean: impl FnOnce() -> Vec<String>) -> Value {
    let _ = stay();
    let off = unlink();
    json!({ "restano": clean(), "scollegato": off })
}
/// Un altro dispositivo ha chiesto di cancellare tutto e il nucleo l'ha fatto: qui vanno via anche i file. Se intanto un'importazione sta
/// mettendo i suoi allegati si aspetta che finisca, e ciò che ha portato resta: è nato dopo la cancellazione.
pub fn erased_elsewhere() -> Vec<String> {
    let _one = swapping();
    clean_up(Mark::erased(root().as_deref()))
}
/// La persona ha detto sì alla richiesta di un altro dispositivo: cancella il nucleo, poi vanno via i file.
pub fn erase_asked() -> Res {
    let _one = swapping();
    // Il segno solo se la richiesta aspetta davvero: altrimenti all'avvio dopo sembrerebbe già eseguita.
    let waiting = core("sync.erase.asked", json!({})).is_ok_and(|v| v["asked"] == true);
    let mark = Mark::begin(root().filter(|_| waiting).as_deref(), interrotta::ASKED);
    match core("sync.erase.confirm", json!({})) {
        Ok(v) => {
            if v["erased"] == true { clean_up(mark); } else { mark.drop_it() }   // ciò che resta sul disco lo dice `archivio.resti`
            Ok(v)
        }
        Err(e) => { mark.failed(); Err(e) }
    }
}
fn clean_up(mut mark: Mark) -> Vec<String> {
    mark.step(interrotta::ERASED);
    let _ = core("settings.set", json!({ "key": "onboarding.done", "value": "true" }));
    crate::avvisi::forget();
    mark.step(interrotta::FILES);
    let left = wipe_but(&owned());
    mark.step(interrotta::PAGE);
    left
}
/// Una cancellazione interrotta è finita all'avvio: la pagina deve ancora fare la sua parte, e poi chiama `archivio.finita`.
pub fn resumed() -> bool {
    interrotta::page_due(root().as_deref())
}

/// Restano le 5 copie più recenti; delle altre si tolgono quelle con più di 90 giorni. Solo i file con il nome dato dall'app.
pub fn prune(root: &Path, now: SystemTime) -> Vec<String> {
    let dir = root.join(COPIES);
    if !dir.symlink_metadata().is_ok_and(|m| m.is_dir()) {
        return vec![];
    }
    let mut all: Vec<(SystemTime, PathBuf)> = std::fs::read_dir(&dir).into_iter().flatten().flatten().filter_map(|e| {
        let n = e.file_name().to_string_lossy().into_owned();
        let m = e.path().symlink_metadata().ok()?;
        (m.is_file() && n.ends_with(".json") && PREFIXES.iter().any(|p| n.starts_with(p))).then_some((m.modified().ok()?, e.path()))
    }).collect();
    all.sort_by(|a, b| b.0.cmp(&a.0));
    let limit = now.checked_sub(Duration::from_secs(90 * 86_400)).unwrap_or(UNIX_EPOCH);
    all.into_iter().skip(5).filter(|(t, p)| *t < limit && std::fs::remove_file(p).is_ok()).map(|(_, p)| name(&p)).collect()
}

pub fn call(cmd: &str, a: &Value) -> Res {
    let path = || a["percorso"].as_str().ok_or_else(|| CoreError::arg("percorso"));
    match cmd {
        "archivio.stato" => {
            // Una cartella che non si legge conta: si esporta una cartella, e lì si dice che cosa manca.
            let n = match root() {
                Some(r) => { let (here, closed) = files::look(&r); owned()?.iter().filter(|f| here.contains(f) || closed.iter().any(|(d, _)| f.rsplit_once('/').is_some_and(|x| x.0 == *d))).count() }
                None => 0,
            };
            Ok(json!({ "file": n }))
        }
        "archivio.esporta" => export(&files::allowed(path()?).ok_or_else(|| bad("export", "Questo percorso non è stato scelto da te."))?),
        "archivio.leggi" => {
            let (b, nome, _) = source(path()?)?;
            Ok(match archive(&b)? {
                Some((v, righe)) => json!({ "tipo": "archivio", "nome": nome, "righe": righe, "esportato": v["exported_at"], "impronta": print(&b) }),
                None => json!({ "tipo": "sedute", "nome": nome, "testo": files::text(&b) }),
            })
        }
        "archivio.importa" => {
            let (b, _, folder) = source(path()?)?;
            // La persona ha confermato ciò che ha visto nell'anteprima, non un file cambiato intanto.
            if a["impronta"].as_str() != Some(print(&b).as_str()) {
                return Err(bad("", "Il file è cambiato dopo l’anteprima: non è stato importato nulla. Sceglilo di nuovo."));
            }
            let (v, _) = archive(&b)?.ok_or_else(|| bad("", "Il file non è un'esportazione di WellCraft. Non è stato salvato nulla."))?;
            let to = root();
            let missing = import(folder.as_deref(), to.as_deref(), || dump().map(|mut d| named(&mut d)).unwrap_or_default(), v, |v| replace("prima-dell-importazione", |copy| core("system.replace_all", json!({ "dump": v, "copy": copy }))))?;
            crate::avvisi::forget();
            Ok(json!({ "mancano": missing }))
        }
        "archivio.copia" => safety_copy("prima-dell-importazione").map(|_| json!({})).ok_or_else(no_copy),
        "archivio.prova" => {
            let _one = swapping();
            replace("prima-dei-dati-di-prova", |copy| core("system.load_demo", json!({ "copy": copy })))?;
            crate::avvisi::forget();
            Ok(json!({}))
        }
        "archivio.resti" => {
            let _one = swapping();   // un'importazione può rimettere proprio un file dell'elenco
            Ok(json!({ "restano": match root() { Some(r) => crate::resti::retry(&r, &FOLDERS), None => vec![] } }))
        }
        "archivio.finita" => {
            let _one = swapping();
            interrotta::page_done(root().as_deref());
            Ok(json!({}))
        }
        // `resetAll` in apple/App/MoreServices.swift. Il collegamento lo mette in pausa il nucleo; gli scambi si fermano mentre si cancella.
        "archivio.togli_prova" => {
            let _ = sync::call("sincro.prove", &json!({}));
            let still = sync::hold();
            let _one = swapping();
            // La conferma può essere rimasta aperta mentre un'altra finestra rimetteva i dati veri: si guarda adesso, che nessuno può più cambiarli.
            let done = core("settings.get", json!({ "key": "demo.loaded" })).and_then(|v| match v["value"].as_str() {
                Some("1" | "true" | "yes") => core("system.reset_all", json!({})),
                _ => Err(CoreError::new("no_demo", "I dati di prova non ci sono più: non è stato cancellato nulla.")),
            });
            still.release();
            done?;
            let _ = core("settings.set", json!({ "key": "onboarding.done", "value": "true" }));
            crate::avvisi::forget();
            Ok(json!({}))
        }
        "archivio.cancella" => {
            let everywhere = a["ovunque"] == true;
            let _ = sync::call("sincro.prove", &json!({}));
            // Solo qui: gli scambi si fermano prima, così i dati non tornano dagli altri mentre si cancella.
            let still = (!everywhere).then(sync::hold);
            let _one = swapping();
            let mut mark = Mark::begin(root().as_deref(), if everywhere { interrotta::EVERYWHERE } else { interrotta::HERE });
            if let Err(e) = core(if everywhere { "system.erase_everywhere" } else { "system.reset_all" }, json!({})) {
                mark.failed();
                if let Some(s) = still { s.release() }
                return Err(e);
            }
            mark.step(interrotta::ERASED);   // prima di riscrivere qualunque cosa
            Ok(after_erasing(|| core("settings.set", json!({ "key": "onboarding.done", "value": "true" })), || still.is_none_or(|s| s.unlink()), || {
                mark.step(interrotta::FILES);
                crate::avvisi::forget();
                let left = wipe();
                mark.step(interrotta::PAGE);
                left
            }))
        }
        _ => Err(CoreError::new("unknown_command", format!("Comando sconosciuto: {cmd}"))),
    }
}

#[cfg(test)]
pub mod tests {
    use super::*;
    /// Senza voci di prima.
    fn import(from: Option<&Path>, to: Option<&Path>, dump: Value, swap: impl FnOnce(&Value) -> Result<(), CoreError>) -> Result<Vec<String>, CoreError> {
        super::import(from, to, BTreeMap::new, dump, swap)
    }

    #[test]
    fn a_failed_write_leaves_the_old_file_and_no_leftovers() {
        let d = tempfile::tempdir().unwrap();
        let p = d.path().join("dati.csv");
        // Un file della persona con il nome provvisorio di prima non si tocca.
        std::fs::write(d.path().join("dati.csv.parte"), "mio").unwrap();
        std::fs::write(&p, "vecchio").unwrap();
        write(&p, b"nuovo").unwrap();
        assert_eq!(std::fs::read(&p).unwrap(), b"nuovo");
        assert_eq!(std::fs::read(d.path().join("dati.csv.parte")).unwrap(), b"mio");
        let folder = d.path().join("occupato.csv");
        std::fs::create_dir(&folder).unwrap();
        assert!(write(&folder, b"x").is_err());
        assert_eq!(std::fs::read_dir(d.path()).unwrap().count(), 3, "nessun file provvisorio resta");
    }

    #[test]
    fn old_copies_go_and_nothing_else() {
        let d = tempfile::tempdir().unwrap();
        let dir = d.path().join(COPIES);
        std::fs::create_dir(&dir).unwrap();
        for i in 0..7 { std::fs::write(dir.join(format!("prima-di-collegare-{i}.json")), "{}").unwrap(); }
        std::fs::write(dir.join("mio.json"), "{}").unwrap();
        assert!(prune(d.path(), SystemTime::now()).is_empty(), "recenti: restano");
        assert_eq!(prune(d.path(), SystemTime::now() + Duration::from_secs(91 * 86_400)).len(), 2);
        assert!(dir.join("mio.json").exists());
    }

    /// Una cartella esportata con quattro voci e i suoi file, tutto inventato; `b` è la cartella dell'archivio.
    fn parcel() -> (tempfile::TempDir, tempfile::TempDir, Value) {
        let (a, b) = (tempfile::tempdir().unwrap(), tempfile::tempdir().unwrap());
        for f in ["Foto", "Documenti", "Salute/Documenti"] { std::fs::create_dir_all(a.path().join(f)).unwrap(); }
        for f in ["Foto/x.jpg", "Foto/estranea.jpg", "Documenti/n.txt", "Documenti/p.exe", "Salute/Documenti/r.pdf"] { std::fs::write(a.path().join(f), f).unwrap(); }
        let v = json!({ "format": "wellcraft", "tables": {
            "progress_photos": [{ "date": "2026-12-01", "path": "Foto/x.jpg" }], "documents": [{ "title": "Referto inventato", "file_path": "r.pdf" }],
            "area_docs": [{ "title": "Nota", "file_path": "n.txt" }, { "title": "Programma", "file_path": "p.exe" }, { "title": "Assente", "file_path": "no.pdf" }],
            "doc_queue": [{ "title": "In arrivo", "area": "health", "state": "new", "file_path": "r.pdf" }] } });
        (a, b, v)
    }

    #[test]
    fn a_folder_brings_back_only_known_files() {
        let (a, b, v) = parcel();
        let mut seen = Value::Null;
        let missing = import(Some(a.path()), Some(b.path()), v.clone(), |x| { seen = x.clone(); Ok(()) }).unwrap();
        assert_eq!(files::present(b.path()).unwrap(), ["Documenti/n.txt", "Foto/x.jpg", "Salute/Documenti/r.pdf"]);
        assert_eq!(missing, ["Assente", "Programma"]);
        assert_eq!(seen, v, "senza doppioni i nomi restano");
        import(Some(a.path()), Some(b.path()), v, |_| Ok(())).unwrap();
        assert_eq!(files::present(b.path()).unwrap().len(), 3, "gli stessi file non si raddoppiano");
    }

    #[test]
    fn without_attachments_the_missing_ones_are_listed() {
        let (_, b, v) = parcel();
        std::fs::create_dir_all(b.path().join("Documenti")).unwrap();
        std::fs::write(b.path().join("Documenti/n.txt"), "già qui").unwrap();
        let mut seen = Value::Null;
        let missing = import(None, Some(b.path()), v.clone(), |x| { seen = x.clone(); Ok(()) }).unwrap();
        assert_eq!(missing, ["Assente", "Programma", "2026-12-01", "In arrivo"]);
        assert_eq!(seen, v, "la propria copia ritrova i file che sono ancora qui");
        assert!(import(None, None, v, |_| Ok(())).unwrap().is_empty(), "con i dati di prova i file non si guardano");
    }

    #[test]
    fn two_imports_together_do_not_take_each_other_s_files() {
        let (a, b, v) = parcel();
        let (inside, wait) = std::sync::mpsc::channel();
        std::thread::scope(|s| {
            let (from, to, w) = (a.path(), b.path(), v.clone());
            s.spawn(move || import(Some(from), Some(to), w, |_| { inside.send(()).unwrap(); std::thread::sleep(Duration::from_millis(300)); Err(no_copy()) }).unwrap_err());
            wait.recv().unwrap();
            import(Some(from), Some(to), v, |_| Ok(())).unwrap();
        });
        assert_eq!(files::present(b.path()).unwrap().len(), 3, "la prima non è riuscita, i file della seconda restano");
    }

    #[test]
    fn cleaning_after_an_erase_keeps_what_an_import_has_just_brought() {
        let d = tempfile::tempdir().unwrap();
        let p = d.path().join("Documenti");
        std::fs::create_dir_all(p.join("dentro")).unwrap();
        for f in ["nuovo.pdf", "vecchio.pdf", "dentro/x.pdf"] { std::fs::write(p.join(f), "x").unwrap(); }
        assert!(empty(&p, "Documenti", &["Documenti/nuovo.pdf".to_string()].into()));
        assert_eq!(files::present(d.path()).unwrap(), ["Documenti/nuovo.pdf"]);
        assert!(!p.join("dentro").exists());
        assert!(empty(&p, "Documenti", &["Foto/nuovo.pdf".to_string()].into()) && !p.exists(), "senza file suoi va via tutta");
    }

    #[test]
    fn same_name_other_document_gets_a_new_name_and_its_entry_follows() {
        let (a, b, v) = parcel();
        for (d, f) in [("Salute/Documenti", "r.pdf"), ("Foto", "x.jpg")] { std::fs::create_dir_all(b.path().join(d)).unwrap(); std::fs::write(b.path().join(d).join(f), "di prima").unwrap(); }
        let mut seen = Value::Null;
        import(Some(a.path()), Some(b.path()), v, |x| { seen = x.clone(); Ok(()) }).unwrap();
        assert_eq!(std::fs::read(b.path().join("Salute/Documenti/r.pdf")).unwrap(), b"di prima");
        let new = seen["tables"]["documents"][0]["file_path"].as_str().unwrap();
        assert!(new != "r.pdf" && new.ends_with(".pdf"));
        assert_eq!(std::fs::read(b.path().join("Salute/Documenti").join(new)).unwrap(), b"Salute/Documenti/r.pdf");
        assert_eq!(seen["tables"]["doc_queue"][0]["file_path"], new, "anche il documento in arrivo");
        let photo = seen["tables"]["progress_photos"][0]["path"].as_str().unwrap();
        assert_eq!(std::fs::read(b.path().join(photo)).unwrap(), b"Foto/x.jpg");
    }

    #[test]
    fn a_missing_file_never_opens_the_document_of_another() {
        let (a, b, v) = parcel();
        for f in ["Documenti", "Foto"] { std::fs::create_dir_all(b.path().join(f)).unwrap(); }
        std::fs::remove_file(a.path().join("Foto/x.jpg")).unwrap();
        for f in ["Documenti/no.pdf", "Documenti/p.exe", "Foto/x.jpg"] { std::fs::write(b.path().join(f), "di un'altra voce").unwrap(); }
        let mut seen = Value::Null;
        let missing = import(Some(a.path()), Some(b.path()), v, |x| { seen = x.clone(); Ok(()) }).unwrap();
        assert_eq!(missing, ["Assente", "Programma", "2026-12-01"]);
        let t = &seen["tables"];
        for (r, was) in [(t["area_docs"][2]["file_path"].as_str().unwrap(), "no.pdf"), (t["area_docs"][1]["file_path"].as_str().unwrap(), "p.exe")] {
            assert!(r != was && !b.path().join("Documenti").join(r).exists(), "{r}");
        }
        let photo = t["progress_photos"][0]["path"].as_str().unwrap();
        assert!(photo.starts_with("Foto/") && photo != "Foto/x.jpg" && !b.path().join(photo).exists());
        assert_eq!(std::fs::read(b.path().join("Documenti/no.pdf")).unwrap(), b"di un'altra voce");
    }

    #[test]
    fn the_same_entry_keeps_the_file_it_has_here() {
        let (a, b, mut v) = parcel();
        // Nomi dati dall'app: di adesso, della 1.0.0, del Mac. Qui il documento ha un altro titolo.
        let given = [files::unique(), "0123456789abcdef0123456789abcdef".into(), "3F2504E0-4F89-41D3-9A0C-0305E82C3301".into()].map(|n| format!("{n}.pdf"));
        for n in &given { v["tables"]["area_docs"].as_array_mut().unwrap().push(json!({ "title": "Titolo di prima", "file_path": n })); }
        std::fs::create_dir_all(b.path().join("Documenti")).unwrap();
        for f in given.iter().map(String::as_str).chain(["no.pdf", "p.exe"]) { std::fs::write(b.path().join("Documenti").join(f), "già qui").unwrap(); }
        let own = || BTreeMap::from([("Documenti/no.pdf", "Assente"), ("Documenti/p.exe", "Un'altra voce")].map(|(p, t)| (p.to_string(), t.to_string())));
        let mut seen = Value::Null;
        let missing = super::import(Some(a.path()), Some(b.path()), own, v, |x| { seen = x.clone(); Ok(()) }).unwrap();
        assert_eq!(missing, ["Programma"], "un file ritrovato non manca");
        let t = &seen["tables"]["area_docs"];
        assert_eq!(t[2]["file_path"], "no.pdf");
        assert_ne!(t[1]["file_path"], "p.exe", "stesso nome, altro titolo: è di un'altra voce");
        for (i, n) in given.iter().enumerate() { assert_eq!(t[3 + i]["file_path"], n.as_str()); }
        assert_eq!(std::fs::read(b.path().join("Documenti/no.pdf")).unwrap(), "già qui".as_bytes());
        for n in ["referto.pdf", "0123456789abcdef0123456789abcdeg.pdf", "3F2504E0-4F89-41D3-9A0C0-305E82C3301.pdf"] { assert!(!files::given(n), "{n}"); }
    }

    #[test]
    fn a_failed_import_leaves_everything_as_it_was() {
        let (a, b, v) = parcel();
        std::fs::create_dir(b.path().join("Foto")).unwrap();
        std::fs::write(b.path().join("Foto/x.jpg"), "di prima").unwrap();
        // I dati non si sostituiscono: gli allegati appena messi vanno via, quello di prima resta.
        assert_eq!(import(Some(a.path()), Some(b.path()), v.clone(), |_| Err(no_copy())).unwrap_err().code, "no_copy");
        assert_eq!(files::present(b.path()).unwrap(), ["Foto/x.jpg"]);
        // Un allegato non si copia (al posto della cartella c'è un file): i dati non si toccano.
        std::fs::remove_dir_all(b.path().join("Salute")).unwrap();
        std::fs::write(b.path().join("Salute"), "x").unwrap();
        let mut swapped = false;
        assert_eq!(import(Some(a.path()), Some(b.path()), v, |_| { swapped = true; Ok(()) }).unwrap_err().code, "files");
        assert!(!swapped && !b.path().join("Documenti/n.txt").exists());
    }

    #[test]
    fn an_export_says_what_is_missing() {
        let (a, _, mut v) = parcel();
        let d = tempfile::tempdir().unwrap();
        let names = named(&mut v);
        std::fs::remove_dir_all(a.path().join("Salute/Documenti")).unwrap();
        std::fs::write(a.path().join("Salute/Documenti"), "non si legge").unwrap();
        let r = pack(Some(a.path()), &d.path().join("copia"), &v, &names).unwrap();
        assert_eq!(r, json!({ "file": 3, "nome": "copia", "mancano": ["Assente", "In arrivo"] }));
        assert!(d.path().join("copia").join(DUMP).exists());
    }

    #[test]
    fn after_erasing_every_step_is_done() {
        let r = after_erasing(|| Err(no_copy()), || false, || vec!["Foto".into()]);
        assert_eq!(r, json!({ "restano": ["Foto"], "scollegato": false }), "la pulizia si fa anche se il resto non riesce");
    }

    #[test]
    fn the_places_are_those_of_the_core() {
        let line = format!("const PLACES: [(&str, &str, &str); 3] = {PLACES:?};");
        assert!(include_str!("../../../core/src/files.rs").contains(&line), "{line}");
    }

    /// Con l'archivio di prova aperto: esporta, rilegge, sostituisce, cancella. Chiamato per ultimo dall'unico test che apre l'archivio.
    pub fn exports_reads_back_and_wipes() {
        let d = tempfile::tempdir().unwrap();
        let p = d.path().join("prova è qui.json");
        let path = p.to_string_lossy().into_owned();
        assert_eq!(call("archivio.esporta", &json!({ "percorso": path })).unwrap_err().code, "export");
        files::allow(&p);
        assert_eq!(call("archivio.esporta", &json!({ "percorso": path })).unwrap()["nome"], "prova è qui.json");
        files::choose(std::slice::from_ref(&p));
        let r = call("archivio.leggi", &json!({ "percorso": path })).unwrap();
        assert!(r["tipo"] == "archivio" && r["righe"].as_i64().unwrap() > 100, "{r}");
        let ml = || core("nutrition.water.day", json!({ "date": "2026-12-04" })).unwrap()["ml"].clone();
        let before = ml();
        core("nutrition.water.add", json!({ "date": "2026-12-04", "ml": 500 })).unwrap();
        assert_ne!(ml(), before);
        // Il file cambia dopo l'anteprima: non si importa.
        let good = std::fs::read(&p).unwrap();
        std::fs::write(&p, [good.as_slice(), b" "].concat()).unwrap();
        assert_eq!(call("archivio.importa", &json!({ "percorso": path, "impronta": r["impronta"] })).unwrap_err().code, "invalid_file");
        assert_ne!(ml(), before);
        std::fs::write(&p, good).unwrap();
        call("archivio.importa", &json!({ "percorso": path, "impronta": r["impronta"] })).unwrap();
        assert_eq!(ml(), before);
        // I file che i dati nominano, letti dall'esportazione, sono quelli che dice il nucleo.
        assert_eq!(named(&mut dump().unwrap()).into_keys().collect::<HashSet<_>>(), owned().unwrap());
        // Collegato: dopo la cancellazione il collegamento e la chiave non ci sono più.
        sync::call("sincro.crea", &json!({ "qui": true, "indirizzo": "127.0.0.1", "porta": 0 })).unwrap();
        assert_eq!(call("archivio.cancella", &json!({ "ovunque": false })).unwrap()["scollegato"], true);
        assert_eq!(ml(), json!(0.0));
        let s = sync::call("sincro.stato", &json!({})).unwrap();
        assert!(s["link"]["state"] != "linked" && s["link"]["state"] != "paused", "{s}");
        sync::tests::held_exchanges_do_not_start();
        sync::call("sincro.spegni_casella", &json!({})).unwrap();
        let csv = d.path().join("x.csv");
        std::fs::write(&csv, "data;esercizio").unwrap();
        files::choose(std::slice::from_ref(&csv));
        assert_eq!(call("archivio.leggi", &json!({ "percorso": csv.to_string_lossy() })).unwrap()["tipo"], "sedute");
        // Solo adesso: con i dati di prova `files.check` non tocca niente.
        files::tests::a_replaced_document_survives_every_check_while_a_copy_names_it();
        // I dati di prova non ci sono più: una conferma rimasta aperta non cancella quelli veri.
        core("nutrition.water.add", json!({ "date": "2026-12-04", "ml": 300 })).unwrap();
        assert_eq!(call("archivio.togli_prova", &json!({})).unwrap_err().code, "no_demo");
        assert_eq!(ml(), json!(300.0));
        // Il controllo dei file aspetta la fine di un'importazione: intanto potrebbe togliere un file che lei sta riusando.
        let import = swapping();
        let (done, wait) = std::sync::mpsc::channel();
        std::thread::spawn(move || { let _ = files::keep(&crate::root().unwrap(), &[]); let _ = done.send(()); });
        assert!(wait.recv_timeout(Duration::from_millis(300)).is_err(), "il controllo non aspetta l'importazione");
        drop(import);
        assert!(wait.recv_timeout(Duration::from_secs(20)).is_ok(), "il controllo riparte quando l'importazione è finita");
        // Uno scambio porta la cancellazione da un altro dispositivo mentre qui si cancella tutto: nessuno dei due aspetta l'altro per sempre.
        let turn = sync::exchanging();
        let (done, wait) = std::sync::mpsc::channel();
        let other = done.clone();
        std::thread::spawn(move || { let _ = call("archivio.cancella", &json!({ "ovunque": false })); let _ = done.send(()); });
        std::thread::sleep(Duration::from_millis(200));
        std::thread::spawn(move || { erased_elsewhere(); let _ = other.send(()); });
        assert!(wait.recv_timeout(Duration::from_secs(20)).is_ok(), "la pulizia dello scambio aspetta una cancellazione che aspetta lo scambio");
        drop(turn);
        assert!(wait.recv_timeout(Duration::from_secs(20)).is_ok(), "la cancellazione riparte quando lo scambio è finito");
    }
}
