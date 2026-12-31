//! Chiave e token della sincronizzazione. Su Windows stanno in file cifrati da Windows per questa persona e questo computer
//! (DPAPI): copiati altrove non si aprono. Fuori da Windows, e con i dati di prova, restano in memoria.
//! La pagina non li vede mai.

use std::collections::BTreeMap;
use std::sync::Mutex;

static MEMORY: Mutex<BTreeMap<String, String>> = Mutex::new(BTreeMap::new());

fn mem() -> std::sync::MutexGuard<'static, BTreeMap<String, String>> {
    MEMORY.lock().unwrap_or_else(|e| e.into_inner())
}

#[cfg(windows)]
fn file(name: &str) -> Option<std::path::PathBuf> {
    // Con i dati di prova non si tocca nessun file della persona.
    let o = crate::OPENED.get()?.as_ref().ok()?;
    (!o.demo).then(|| o.path.with_file_name("Chiavi").join(format!("{name}.bin")))
}
#[cfg(not(windows))]
fn file(_: &str) -> Option<std::path::PathBuf> {
    None
}

pub fn get(name: &str) -> Option<String> {
    match file(name) {
        Some(p) => std::fs::read(p).ok().and_then(|b| dpapi(&b, false)).and_then(|b| String::from_utf8(b).ok()),
        None => mem().get(name).cloned(),
    }
}

/// Vero solo se, riletto, è proprio quello.
pub fn set(name: &str, value: &str) -> bool {
    match file(name) {
        Some(p) => {
            let Some(b) = dpapi(value.as_bytes(), true) else { return false };
            let new = p.with_extension("nuovo");
            let done = p.parent().map(std::fs::create_dir_all).is_some_and(|r| r.is_ok()) && std::fs::write(&new, b).is_ok() && std::fs::rename(&new, &p).is_ok();
            done && get(name).as_deref() == Some(value)
        }
        None => {
            mem().insert(name.into(), value.into());
            true
        }
    }
}

pub fn delete(name: &str) {
    match file(name) {
        Some(p) => drop(std::fs::remove_file(p)),
        None => drop(mem().remove(name)),
    }
}

#[cfg(not(windows))]
fn dpapi(_: &[u8], _: bool) -> Option<Vec<u8>> {
    None
}

#[cfg(windows)]
fn dpapi(data: &[u8], lock: bool) -> Option<Vec<u8>> {
    use std::ffi::c_void;
    use std::ptr::{null, null_mut};
    #[repr(C)]
    struct Blob {
        len: u32,
        data: *mut u8,
    }
    #[link(name = "crypt32")]
    extern "system" {
        fn CryptProtectData(i: *const Blob, d: *const u16, e: *const Blob, r: *const c_void, p: *const c_void, f: u32, o: *mut Blob) -> i32;
        fn CryptUnprotectData(i: *const Blob, d: *mut *mut u16, e: *const Blob, r: *const c_void, p: *const c_void, f: u32, o: *mut Blob) -> i32;
    }
    #[link(name = "kernel32")]
    extern "system" {
        fn LocalFree(p: *mut c_void) -> *mut c_void;
    }
    const NO_WINDOW: u32 = 1;
    let input = Blob { len: u32::try_from(data.len()).ok()?, data: data.as_ptr() as *mut u8 };
    let mut out = Blob { len: 0, data: null_mut() };
    // Windows legge `input` e scrive in `out` un'area sua, che si copia e si libera qui sotto.
    unsafe {
        let ok = if lock { CryptProtectData(&input, null(), null(), null(), null(), NO_WINDOW, &mut out) } else { CryptUnprotectData(&input, null_mut(), null(), null(), null(), NO_WINDOW, &mut out) };
        if ok == 0 || out.data.is_null() {
            return None;
        }
        let v = std::slice::from_raw_parts(out.data, out.len as usize).to_vec();
        LocalFree(out.data as *mut c_void);
        Some(v)
    }
}

#[cfg(all(test, windows))]
mod tests {
    #[test]
    fn windows_locks_and_unlocks() {
        let b = super::dpapi("chiave è".as_bytes(), true).unwrap();
        assert!(!b.windows(6).any(|w| w == b"chiave"));
        assert_eq!(super::dpapi(&b, false).unwrap(), "chiave è".as_bytes());
        assert!(super::dpapi(b"altro", false).is_none());
    }
}
