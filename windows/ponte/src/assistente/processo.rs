//! Un programma avviato da WellCraft: righe JSON in entrata e in uscita, nessuna finestra, e con lui si ferma tutto ciò che ha avviato.

use super::lock;
use super::programmi::{self, Program};
use serde_json::Value;
use std::io::{BufRead, BufReader, Read, Write};
use std::path::Path;
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

/// Ciò che arriva da un processo, in ordine. `Ended` una volta sola, dopo l'ultima riga.
pub enum Msg {
    Line(Value),
    Ended,
}

/// Il fermo di un processo: si può copiare e usare da un altro filo.
#[derive(Clone)]
pub struct Handle(Arc<Inner>);
struct Inner {
    id: u64,
    child: Mutex<Child>,
    group: tree::Group,
    stopped: AtomicBool,
    exited: AtomicBool,
}
const STEP: Duration = Duration::from_millis(15);
impl Handle {
    /// Ferma il processo avviato da qui e tutti i suoi figli.
    pub fn stop(&self) {
        self.0.stopped.store(true, Ordering::SeqCst);
        if !self.exited() {
            self.0.group.kill();
            let _ = lock(&self.0.child).kill();
        }
    }
    pub fn stopped(&self) -> bool {
        self.0.stopped.load(Ordering::SeqCst)
    }
    fn exited(&self) -> bool {
        self.0.exited.load(Ordering::SeqCst)
    }
    fn wait(&self, how: Duration) {
        let end = Instant::now() + how;
        while !self.exited() && Instant::now() < end {
            std::thread::sleep(STEP);
        }
    }
    /// Ha dato la risposta: esce da solo in pochi istanti. Se no, si ferma.
    pub fn leave(&self) {
        self.wait(Duration::from_secs(5));
        self.end();
    }
    /// Lo ferma e aspetta che sia uscito davvero.
    pub fn end(&self) {
        self.stop();
        self.wait(Duration::from_secs(3));
    }
}

/// I programmi avviati e non ancora usciti: nessuno si perde di vista, nemmeno dopo aver dato la risposta.
static ALIVE: Mutex<Vec<Handle>> = Mutex::new(Vec::new());
pub fn stop_everything() {
    let all = lock(&ALIVE).clone();
    all.iter().for_each(Handle::stop);
}

pub struct Process {
    pub handle: Handle,
    pub from: Receiver<Msg>,
    input: Option<Sender<Vec<u8>>>,
    errors: Arc<Mutex<String>>,
}

/// Il comando pronto, con l'ambiente dell'app e i percorsi che servono al programma. Mai attraverso cmd.exe.
fn command(p: &Program, args: &[String], env: &[(&str, &str)], folder: &Path) -> Command {
    let mut c = Command::new(&p.exe);
    c.args(&p.before).args(args).current_dir(folder).env("PATH", programmi::path(p)).envs(env.iter().copied());
    #[cfg(not(windows))]
    c.envs(programmi::fake_env());
    tree::prepare(&mut c);
    c
}

impl Process {
    pub fn start(p: &Program, args: &[String], env: &[(&str, &str)], folder: &Path) -> std::io::Result<Process> {
        static NEXT: AtomicU64 = AtomicU64::new(1);
        let mut c = command(p, args, env, folder);
        c.stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped());
        let (mut child, group) = tree::spawn(&mut c)?;
        let (stdin, stdout, stderr) = (child.stdin.take(), child.stdout.take(), child.stderr.take());
        let handle = Handle(Arc::new(Inner { id: NEXT.fetch_add(1, Ordering::SeqCst), child: Mutex::new(child), group, stopped: AtomicBool::new(false), exited: AtomicBool::new(false) }));
        lock(&ALIVE).push(handle.clone());

        // Le scritture escono in ordine da qui: un programma che non legge ferma questo filo, non la risposta.
        let (input, writes) = channel::<Vec<u8>>();
        std::thread::spawn(move || {
            let Some(mut w) = stdin else { return };
            for b in writes {
                if w.write_all(&b).and_then(|_| w.flush()).is_err() {
                    return;
                }
            }
        });
        let (out, from) = channel();
        // Uscita ed errori: si aspetta la fine di tutti e due, perché il motivo sta nel secondo.
        let (over, closed) = channel::<()>();
        let (tx, done) = (out.clone(), over.clone());
        std::thread::spawn(move || {
            let Some(o) = stdout else { return };
            let (mut r, mut line) = (BufReader::new(o), Vec::new());
            while r.read_until(b'\n', &mut line).is_ok_and(|n| n > 0) {
                if let Ok(v) = serde_json::from_slice(&line) {
                    let _ = tx.send(Msg::Line(v));
                }
                line.clear();
            }
            let _ = done.send(());
        });
        let errors: Arc<Mutex<String>> = Arc::default();
        let kept = errors.clone();
        std::thread::spawn(move || {
            let Some(mut e) = stderr else { return };
            let mut b = [0u8; 4096];
            while let Ok(n @ 1..) = e.read(&mut b) {
                let mut s = lock(&kept);
                s.push_str(&String::from_utf8_lossy(&b[..n]));
                // Le ultime righe servono solo a riconoscere il motivo: non si salvano.
                let cut = (s.len().saturating_sub(4000)..=s.len()).find(|i| s.is_char_boundary(*i)).unwrap_or(0);
                s.drain(..cut);
            }
            let _ = over.send(());
        });
        let h = handle.clone();
        std::thread::spawn(move || {
            while matches!(lock(&h.0.child).try_wait(), Ok(None)) {
                std::thread::sleep(STEP);
            }
            // Un figlio rimasto vivo può tenere aperta l'uscita: non si aspetta all'infinito, e si ferma anche lui.
            let end = Instant::now() + Duration::from_secs(2);
            for _ in 0..2 {
                let _ = closed.recv_timeout(end.saturating_duration_since(Instant::now()));
            }
            h.0.group.kill();
            h.0.exited.store(true, Ordering::SeqCst);
            lock(&ALIVE).retain(|x| x.0.id != h.0.id);
            let _ = out.send(Msg::Ended);
        });
        Ok(Process { handle, from, input: Some(input), errors })
    }

    pub fn write(&self, b: Vec<u8>) {
        if let Some(i) = &self.input {
            let _ = i.send(b);
        }
    }
    pub fn send(&self, v: &Value) {
        self.write(format!("{v}\n").into_bytes());
    }
    /// Chiude l'ingresso dopo ciò che è già in coda.
    pub fn close_input(&mut self) {
        self.input = None;
    }
    pub fn errors(&self) -> String {
        lock(&self.errors).clone()
    }
}

/// Un comando breve: com'è finito e, se serve, la prima riga che ha stampato.
fn short(p: &Program, args: &[&str], folder: Option<&Path>, seconds: u64, keep: bool) -> Option<(i32, String)> {
    let args: Vec<String> = args.iter().map(|a| a.to_string()).collect();
    let temp = std::env::temp_dir();
    let mut c = command(p, &args, &[], folder.unwrap_or(&temp));
    c.stdin(Stdio::null()).stdout(if keep { Stdio::piped() } else { Stdio::null() }).stderr(Stdio::null());
    let (mut child, group) = tree::spawn(&mut c).ok()?;
    let (tx, rx) = channel();
    if let Some(o) = child.stdout.take() {
        std::thread::spawn(move || {
            let mut l = String::new();
            let _ = BufReader::new(o.take(4096)).read_line(&mut l);
            let _ = tx.send(l);
        });
    }
    let end = Instant::now() + Duration::from_secs(seconds);
    let mut code = None;
    while Instant::now() < end {
        match child.try_wait() {
            Ok(Some(s)) => {
                code = s.code();
                break;
            }
            Ok(None) => std::thread::sleep(STEP),
            Err(_) => break,
        }
    }
    let line = if keep && code.is_some() { rx.recv_timeout(Duration::from_secs(1)).unwrap_or_default() } else { String::new() };
    group.kill();
    let _ = child.kill();
    let _ = child.wait();
    code.map(|c| (c, line))
}
/// Com'è finito un comando breve. Non legge niente di ciò che stampa.
pub fn exit_code(p: &Program, args: &[&str], folder: Option<&Path>, seconds: u64) -> Option<i32> {
    short(p, args, folder, seconds, false).map(|r| r.0)
}
/// La prima riga che stampa un comando breve, come `--version`. Nullo se non riesce.
pub fn first_line(p: &Program, args: &[&str], seconds: u64) -> Option<String> {
    short(p, args, None, seconds, true).filter(|r| r.0 == 0).map(|r| r.1.trim().to_string()).filter(|s| !s.is_empty())
}

/// L'albero dei processi. Su Windows un «job»: chi nasce da un processo del job ci sta dentro, e si chiude con lui anche se WellCraft cade.
#[cfg(windows)]
pub(crate) mod tree {
    use std::ffi::c_void;
    use std::os::windows::io::AsRawHandle;
    use std::os::windows::process::CommandExt;
    use std::process::{Child, Command};

    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    const CREATE_SUSPENDED: u32 = 0x4;
    const KILL_ON_JOB_CLOSE: u32 = 0x2000;
    const PROCESS_MEMORY: u32 = 0x100;
    const EXTENDED_LIMITS: i32 = 9;
    const SNAP_THREADS: u32 = 0x4;
    const THREAD_SUSPEND_RESUME: u32 = 0x2;

    #[repr(C)]
    #[derive(Default)]
    struct Limits {
        process_time: i64,
        job_time: i64,
        flags: u32,
        min_set: usize,
        max_set: usize,
        active: u32,
        affinity: usize,
        priority: u32,
        scheduling: u32,
        io: [u64; 6],
        memory: [usize; 4],
    }
    #[repr(C)]
    #[derive(Default)]
    struct ThreadEntry {
        size: u32,
        usage: u32,
        thread: u32,
        owner: u32,
        base: i32,
        delta: i32,
        flags: u32,
    }
    type Raw = *mut c_void;
    #[link(name = "kernel32")]
    extern "system" {
        fn CreateJobObjectW(a: *const c_void, name: *const u16) -> Raw;
        fn SetInformationJobObject(j: Raw, class: i32, info: *const c_void, len: u32) -> i32;
        fn AssignProcessToJobObject(j: Raw, p: Raw) -> i32;
        fn TerminateJobObject(j: Raw, code: u32) -> i32;
        fn CloseHandle(h: Raw) -> i32;
        fn CreateToolhelp32Snapshot(flags: u32, pid: u32) -> Raw;
        fn Thread32First(s: Raw, e: *mut ThreadEntry) -> i32;
        fn Thread32Next(s: Raw, e: *mut ThreadEntry) -> i32;
        fn OpenThread(access: u32, inherit: i32, id: u32) -> Raw;
        fn ResumeThread(t: Raw) -> u32;
    }

    pub struct Group(Raw);
    // Un «job» si può usare da qualunque filo.
    unsafe impl Send for Group {}
    unsafe impl Sync for Group {}
    impl Group {
        pub fn kill(&self) {
            unsafe { TerminateJobObject(self.0, 1) };
        }
    }
    impl Drop for Group {
        fn drop(&mut self) {
            unsafe { CloseHandle(self.0) };
        }
    }

    /// Nasce fermo: prima entra nel job, poi parte. Così nessun figlio può scappare.
    pub fn prepare(c: &mut Command) {
        c.creation_flags(CREATE_NO_WINDOW | CREATE_SUSPENDED);
    }
    pub fn spawn(c: &mut Command) -> std::io::Result<(Child, Group)> {
        spawn_within(c, 0)
    }
    /// Con `memory` (byte) il processo non può prenderne di più: chi la esaurisce cade da solo. Zero: nessun limite.
    pub fn spawn_within(c: &mut Command, memory: usize) -> std::io::Result<(Child, Group)> {
        let last = std::io::Error::last_os_error;
        let group = unsafe {
            let j = CreateJobObjectW(std::ptr::null(), std::ptr::null());
            if j.is_null() {
                return Err(last());
            }
            let g = Group(j);
            let l = Limits { flags: KILL_ON_JOB_CLOSE | if memory > 0 { PROCESS_MEMORY } else { 0 }, memory: [memory, 0, 0, 0], ..Default::default() };
            if SetInformationJobObject(j, EXTENDED_LIMITS, &l as *const Limits as *const c_void, std::mem::size_of::<Limits>() as u32) == 0 {
                return Err(last());
            }
            g
        };
        let mut child = c.spawn()?;
        if unsafe { AssignProcessToJobObject(group.0, child.as_raw_handle() as Raw) } == 0 || !resume(child.id()) {
            let e = last();
            let _ = child.kill();
            let _ = child.wait();
            return Err(e);
        }
        Ok((child, group))
    }
    fn resume(pid: u32) -> bool {
        unsafe {
            let s = CreateToolhelp32Snapshot(SNAP_THREADS, 0);
            if s as isize == -1 {
                return false;
            }
            let mut e = ThreadEntry { size: std::mem::size_of::<ThreadEntry>() as u32, ..Default::default() };
            let (mut more, mut done) = (Thread32First(s, &mut e), false);
            while more != 0 {
                if e.owner == pid {
                    let t = OpenThread(THREAD_SUSPEND_RESUME, 0, e.thread);
                    if !t.is_null() {
                        done |= ResumeThread(t) != u32::MAX;
                        CloseHandle(t);
                    }
                }
                more = Thread32Next(s, &mut e);
            }
            CloseHandle(s);
            done
        }
    }
}

/// Altrove (banco e prove) un gruppo di processi fa lo stesso.
#[cfg(unix)]
pub(crate) mod tree {
    use std::os::unix::process::CommandExt;
    use std::process::{Child, Command};
    extern "C" {
        fn kill(pid: i32, sig: i32) -> i32;
    }
    pub struct Group(i32);
    impl Group {
        pub fn kill(&self) {
            unsafe { kill(-self.0, 9) };
        }
    }
    pub fn prepare(c: &mut Command) {
        c.process_group(0);
    }
    pub fn spawn_within(c: &mut Command, _: usize) -> std::io::Result<(Child, Group)> {
        spawn(c)
    }
    pub fn spawn(c: &mut Command) -> std::io::Result<(Child, Group)> {
        let child = c.spawn()?;
        let g = Group(child.id() as i32);
        Ok((child, g))
    }
}
