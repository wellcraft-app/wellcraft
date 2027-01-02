//! Le finestre a cui si è chiesto di chiudersi e che non hanno ancora risposto. Una pagina muta può essere bloccata o solo occupata a salvare:
//! non si chiude da sola, decide la persona (`app/src/main.rs`).
use std::collections::BTreeMap;

#[derive(PartialEq)]
enum State {
    Waiting(u32),
    Asking,
}
pub struct Closing {
    windows: BTreeMap<String, State>,
    last: u32,
}
impl Closing {
    pub const fn new() -> Self {
        Self { windows: BTreeMap::new(), last: 0 }
    }
    /// Si chiede alla pagina di chiudersi. Risponde col numero della richiesta, o niente se la domanda alla persona è già a schermo.
    pub fn ask(&mut self, window: &str) -> Option<u32> {
        if self.windows.get(window) == Some(&State::Asking) {
            return None;
        }
        self.last = self.last.wrapping_add(1);
        self.windows.insert(window.into(), State::Waiting(self.last));
        Some(self.last)
    }
    /// La pagina c'è: da qui in poi la finestra la chiude lei. Anche quando la persona sceglie di aspettare.
    pub fn answered(&mut self, window: &str) {
        self.windows.remove(window);
    }
    /// Il tempo è passato. Vero se la pagina tace ancora su questa richiesta, che è l'ultima: allora si chiede alla persona.
    pub fn silent(&mut self, window: &str, request: u32) -> bool {
        let yes = self.windows.get(window) == Some(&State::Waiting(request));
        if yes {
            self.windows.insert(window.into(), State::Asking);
        }
        yes
    }
}
impl Default for Closing {
    fn default() -> Self {
        Self::new()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_silent_page_is_asked_about_once() {
        let mut c = Closing::new();
        let first = c.ask("main").unwrap();
        let second = c.ask("main").unwrap();
        assert!(!c.silent("main", first), "vale l'ultima richiesta");
        assert!(c.silent("main", second));
        assert!(!c.silent("main", second) && c.ask("main").is_none(), "una domanda sola a schermo");
        c.answered("main");
        let third = c.ask("main").expect("dopo «Aspetta» si può chiedere ancora");
        assert!(c.silent("main", third), "e una pagina bloccata si può sempre chiudere");
    }
    #[test]
    fn a_page_that_answers_is_left_alone() {
        let mut c = Closing::new();
        let (main, other) = (c.ask("main").unwrap(), c.ask("vista-1").unwrap());
        c.answered("main");
        assert!(!c.silent("main", main));
        assert!(c.silent("vista-1", other), "le finestre non si confondono");
    }
}
