//! Il comando `token remove` e la casella accesa: due programmi sulla stessa cartella.

use std::io::{Read, Write};
use std::net::{SocketAddr, TcpStream};
use std::process::Command;
use wellcraft_relay::{start, Config};

/// Lo stato della risposta a `GET /v1/me`.
fn me(addr: SocketAddr, token: &str) -> u16 {
    let mut s = TcpStream::connect(addr).unwrap();
    write!(s, "GET /v1/me HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer {token}\r\n\r\n").unwrap();
    let mut out = String::new();
    s.read_to_string(&mut out).unwrap();
    out.split(' ').nth(1).unwrap().parse().unwrap()
}

/// Se il comando dice «tolto», il dispositivo è fuori davvero, e non torna. A casella accesa non lo dice: si ferma prima.
#[test]
fn a_removal_is_confirmed_only_when_it_holds() {
    let dir = tempfile::tempdir().unwrap();
    let cfg = Config::new(dir.path(), "127.0.0.1:0".parse().unwrap());
    let command = |words: &[&str]| Command::new(env!("CARGO_BIN_EXE_wellcraft-relay")).arg("--dir").arg(dir.path()).args(words).output().unwrap();

    let h = start(&cfg).unwrap();
    h.store.add_device("mac", true).unwrap();
    let phone = h.store.add_device("iphone", false).unwrap();
    let out = command(&["token", "remove", "iphone"]);
    assert!(!out.status.success() || me(h.addr, &phone) == 401, "«tolto», ma entra ancora");
    let said = String::from_utf8_lossy(&out.stderr).into_owned();
    assert!(said.contains("fermala"), "{said}");
    assert!(!command(&["token", "new", "ipad"]).status.success());
    // Rifiutato vuol dire che non è cambiato nulla. L'elenco si guarda anche a casella accesa.
    assert_eq!(me(h.addr, &phone), 200);
    assert!(String::from_utf8_lossy(&command(&["token", "list"]).stdout).contains("iphone"));
    // Nemmeno due caselle sulla stessa cartella.
    assert!(start(&cfg).is_err());

    h.stop();
    assert!(command(&["token", "remove", "iphone"]).status.success());
    let h = start(&cfg).unwrap();
    assert_eq!(me(h.addr, &phone), 401);
    h.store.add_device("ipad", false).unwrap(); // un salvataggio non lo fa tornare
    h.stop();
    assert_eq!(me(start(&cfg).unwrap().addr, &phone), 401);
}
