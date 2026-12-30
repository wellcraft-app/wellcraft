#if os(macOS)
#if DEBUG
import SwiftUI
import AppKit

/// Prove di Allenamento, con i dati inventati di `--demo`: schede, aree accese e spente, ogni comando premuto e controllato nel nucleo.
extension MacDeskCheck {
    static func trainingPage() async {
        let active = { core.get("training.workout.active") }, boards = DeskBoards.shared, u = DeskUnfold.shared
        let dropWorkout = { if let id = active()["id"].int { core.perform("training.workout.discard", ["id": id]) } }
        func named(_ s: String) -> Bool { elements().contains { $0.label == L10n.s(s) } }
        func open(_ v: MacView = .trainHome) async { nav.show(.todayDay); await wait(0.3); nav.show(v); await wait(1) }
        func esc() async { for _ in 0..<3 where !u.layers.isEmpty { await type("\u{1b}", 53); await wait(0.5) } }
        func tab(_ s: String) async { await press(L10n.s(s)); await wait(0.8) }
        dropWorkout(); nav.pending = nil; await open()

        // 1. Schede: la riga è sempre lì, cambia solo il contenuto.
        let next = core.get("training.next"), name = L10n.s(next["day"]["name"].str)
        check("allenamento: nei dati di prova c'è una scheda attiva", !next.isNull)
        check("panoramica: un riquadro per ogni parte", TrainArea.allCases.allSatisfy { named($0.title) }); await tall(1500); await wait(1); snap("allenamento-panoramica")
        // Il grafico sta in ogni parte, quindi il riquadro «Andamento» non c'è più; i riquadri vanno due per riga.
        let parts = TrainAreas.active(core), charts = [L10n.s("Volume, ultime 12 settimane"), L10n.s("Tempo, ultime 12 settimane")]
        check("panoramica: un grafico in ogni parte", elements().filter { charts.contains($0.label) }.count == parts.count)
        check("panoramica: le parti e la settimana, niente altro", MacTrainingPage.widgets(core).map(\.id) == parts.map { "parte-\($0.rawValue)" } + ["settimana"])
        if parts.count > 1, let a = box(parts[0].title), let b = box(parts[1].title) { check("panoramica: due per riga", abs(a.maxY - b.maxY) < 2 && abs(a.width - b.width) < 2 && a.maxX < b.minX) }
        main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait()
        // L'area si chiama «Pesistica», e la Mobilità viene prima del Timer.
        check("schede: nell'ordine deciso", DeskTabs.training.map(\.title) == ["Panoramica", "Pesistica", "Cardio", "Altri sport", "Mobilità", "Timer", "Storico"])
        for (short, view) in [("Pesistica", MacView.trainStrength), ("Cardio", .trainCardio), ("Altri sport", .trainSports), ("Mobilità", .trainMobility), ("Timer", .trainIntervals), ("Storico", .trainHistory), ("Panoramica", .trainHome)] {
            await tab(short); check("scheda «\(short)»", nav.view == view && ["Panoramica", "Pesistica", "Cardio", "Storico"].allSatisfy(named)); snap("allenamento-scheda-\(view.rawValue)")
        }
        for (old, new) in [(MacView.trainProgress, MacView.trainStrength), (.trainRun, .trainCardio), (.trainTimers, .trainIntervals), (.trainWorkout, .trainHome)] { await open(old); check("il vecchio collegamento \(old.rawValue) porta a \(new.rawValue)", nav.view == new) }

        // 2. La seduta: si inizia dalla Panoramica, «Riprendi» in ogni scheda, scartata si torna in Panoramica.
        await open(); await press("\(L10n.s("Inizia seduta")), \(name)"); await wait()
        check("«Inizia seduta» avvia il giorno giusto", nav.view == .trainWorkout && active()["program_day_id"].int == next["day"]["id"].int)
        for v in [MacView.trainCardio, .trainHistory, .trainHome] { nav.show(v); await wait(1); check("«Riprendi» in \(v.rawValue)", named("Riprendi")) }
        await press(L10n.s("Riprendi")); await wait(); check("«Riprendi» torna alla seduta", nav.view == .trainWorkout)
        dropWorkout(); await wait(1); check("scartata la seduta si torna in Panoramica", nav.view == .trainHome && !named("Riprendi"))

        // 3. Pesistica: prossima seduta, programmazione attiva e «Genera» in tre riquadri.
        await open(.trainStrength); await tall(1500); await wait(1); snap("allenamento-forza")
        check("forza: tutti i riquadri", MacStrengthPage.names.values.filter { $0 != "Prossima seduta" }.allSatisfy(named)); check("forza: le saltate restano", has(L10n.s("Le spunte seguono il giro della scheda, non la settimana: le sedute saltate restano le prossime.")))
        let days = core.get("training.programs.get", ["id": next["program_id"].int ?? 0])["days"].array.filter { $0["kind"].str != "rest" }
        if let other = days.first(where: { $0["id"].int != next["day"]["id"].int }) {
            await press(String(localized: "Mostra \(L10n.s(other["name"].str))"))
            check("un'altra seduta si porta avanti senza cambiare il giro", has("\(L10n.s("Inizia seduta")), \(L10n.s(other["name"].str))") && core.get("training.next")["day"]["id"].int == next["day"]["id"].int)
            snap("allenamento-forza-altra")
            // In Grande i giorni stanno nel riquadro: da lì si torna alla prossima, oppure quella scelta lo diventa (revisione del 28-12).
            await press(L10n.s("Rendila la prossima")); await wait(); check("dal riquadro Grande un'altra seduta diventa la prossima", core.get("training.next")["day"]["id"].int == other["id"].int)
            await press(String(localized: "Mostra \(name)")); await press(L10n.s("Rendila la prossima")); await wait(); check("rimessa quella del giro", core.get("training.next")["day"]["id"].int == next["day"]["id"].int && has("\(L10n.s("Inizia seduta")), \(name)"))
            let strong = MacStrengthPage.widgets; boards.change(MacStrengthPage.board, strong) { $0.resize(strong[0], .tall) }; await wait(1)
            await press(String(localized: "Mostra \(L10n.s(other["name"].str))")); await press(L10n.s("Torna alla prossima")); check("in Piccolo si torna alla prossima dal comando", has("\(L10n.s("Inizia seduta")), \(name)"))
            boards.reset(MacStrengthPage.board, strong); boards.done(); await wait(1)
        }
        // Dal riquadro Grande di Oggi si sceglie la prossima; vale una volta, e toccando quella del giro si annulla.
        if let other = days.first(where: { $0["id"].int != next["day"]["id"].int }) {
            let w = MacTodayPage.widgets(core, core.get("today.page", ["date": core.today, "now": core.nowTime]))
            if let a = w.first(where: { $0.id == "adesso" }) { boards.change("today", w) { $0.resize(a, .large) } }
            nav.show(.todayDay); await wait(1.2); snap("oggi-scegli-seduta")
            await press("\(L10n.s(other["name"].str)), ", exact: false); await wait()
            let now = core.get("training.next")
            check("scelta un'altra seduta: è la prossima, e il giro si ricorda", now["day"]["id"].int == other["id"].int && now["turn"]["id"].int == next["day"]["id"].int)
            await press("\(name), \(L10n.s("Tocca a questa"))"); await wait()
            check("toccando quella del giro la scelta si annulla", core.get("training.next")["day"]["id"].int == next["day"]["id"].int)
            boards.reset("today", w); boards.done(); await open(.trainStrength); await tall(1500); await wait(1)
        }
        await press(L10n.s("Modifica la mia palestra")); check("la palestra si apre nel riquadro", main?.attachedSheet == nil && u.layers.count == 1 && has(L10n.s("Recupero di base (s)"))); snap("allenamento-palestra"); await esc()
        await press(L10n.s("Serie per muscolo")); check("i muscoli si aprono nel riquadro", main?.attachedSheet == nil && u.layers.count == 1); snap("allenamento-muscoli"); await esc()
        check("chiuso, niente resta aperto", u.layers.isEmpty)
        if elements().contains(where: { $0.label.hasPrefix(L10n.s("Aggiorna il peso in scheda")) }) { await press(L10n.s("Aggiorna il peso in scheda"), exact: false); check("il peso in scheda si cambia nel riquadro", u.layers.count == 1 && main?.attachedSheet == nil); snap("allenamento-peso-scheda"); await esc() }

        // 4. Tutti gli esercizi.
        await press(L10n.s("Tutti gli esercizi")); await wait(1); let mine = core.get("training.exercises.mine").array
        check("tutti gli esercizi: la pagina, con «indietro» a Forza", nav.view == .trainExercises && nav.view.parent == .trainStrength && mine.first.map { has(ExerciseText.name($0)) } ?? false); snap("allenamento-esercizi")
        if let last = mine.last { await press("\(ExerciseText.name(last)), ", exact: false); check("si sceglie un esercizio", nav.exercise == last["id"].int) }

        // 5. Cardio: registrare, rivedere, correggere, tutto nella pagina.
        main?.setContentSize(NSSize(width: 1440, height: 1500)); await open(.trainCardio)
        let swims = { core.get("cardio.list", ["sport": "swim"]).array.compactMap { $0["id"].int } }, before = Set(swims())
        await press(L10n.s("Registra cardio")); check("«Registra» si apre nel riquadro", main?.attachedSheet == nil && u.layers.count == 1 && has(L10n.s("Che cosa hai fatto?"))); snap("allenamento-registra")
        await press(L10n.s("Nuoto")); await type("4", 21); await type("0", 29); await press(L10n.s("Salva")); await wait()
        let new = swims().first { !before.contains($0) }
        check("il nuoto registrato è nel nucleo, con 40 minuti", new.map { core.get("cardio.get", ["id": $0])["duration_s"].int == 2400 } ?? false); await esc()
        core.perform("training.activity.save", ["kind": "run", "name": "Corsa lunghissima sul lungofiume con salite e ritorno dal parco", "started_at": "\(core.today)T07:00:00", "duration_s": 5700, "distance_m": 12345, "route": [[41.90, 12.49], [41.91, 12.50], [41.90, 12.51]]]); await wait(1)
        await press("Corsa lunghissima", exact: false); await wait(); check("la corsa si apre nella pagina, con la mappa spenta", main?.attachedSheet == nil && has(L10n.s("Correggi")) && has(L10n.s("Spenta: del percorso si vede solo la forma."))); snap("allenamento-corsa")
        await press(L10n.s("Correggi")); await wait(); check("«Correggi» apre il modulo", has(L10n.s("Correggi l’attività"))); await esc()
        await open(); nav.ask(.activity); await wait(1.2); check("«Registra un'attività» arriva al modulo, una volta sola", nav.view == .trainCardio && has(L10n.s("Che cosa hai fatto?")) && nav.pending == nil); await esc()

        // 6. Intervalli: il timer è esatto e continua cambiando pagina.
        main?.setContentSize(NSSize(width: 1440, height: 1000)); await open(.trainIntervals); let timer = DeskTimer.shared
        await press("\(L10n.s("Avvia")), Tabata", exact: false); await wait(2.2); snap("allenamento-timer")
        check("timer: parte", timer.kind == .timer && timer.elapsed >= 2 && timer.steps.count >= 16)
        let t0 = Date(), e0 = timer.elapsed; nav.show(.nutHome); await wait(3); check("timer: continua cambiando pagina", abs(Double(timer.elapsed - e0) - Date().timeIntervalSince(t0)) <= 1.1); check("timer: si vede in piccolo", has(L10n.s("Timer") + ", ")); snap("allenamento-timer-piccolo")
        check("timer: le fasi", timer.at(0).label != "" && timer.at(100_000).finished && timer.at(21).index == 1)
        nav.show(.trainMobility); await wait(1); check("timer: uno alla volta", !elements().contains { $0.label.hasPrefix(L10n.s("Inizia") + ", ") && $0.enabled })
        nav.show(.trainIntervals); await wait(1); await press(L10n.s("Pausa")); let still = timer.elapsed; await wait(1.4); check("timer: in pausa non avanza", timer.elapsed == still && timer.paused)
        let done = { core.get("training.history.brief").array.filter { $0["area"].str == "intervals" }.count }, had = done()
        await press(L10n.s("Ferma")); await press(L10n.s("Ferma senza salvare")); await wait(); check("timer: fermato senza salvare", timer.kind == nil && done() == had)
        timer.start(name: "Prova", mode: "amrap", config: ["duration_s": 600]); timer.lap(); timer.save(); await wait(); check("timer: salvato, sta nello Storico", timer.kind == nil && done() == had + 1)

        // 7. Mobilità.
        await open(.trainMobility); snap("allenamento-mobilita"); await press(L10n.s("Inizia") + ", ", exact: false); await wait(1.2); check("mobilità: la guida parte", timer.kind == .stretch && !timer.items.isEmpty); snap("allenamento-mobilita-guida"); timer.discard(); await wait()

        // 8. Spegnere e riaccendere: i dati restano.
        let all = core.get("training.history.brief").array.count
        core.put(TrainAreas.key(.cardio), "false"); await open(); check("cardio spento: niente scheda né riquadro", !named("Cardio") && !named("Aggiungi")); snap("allenamento-senza-cardio")
        check("cardio spento: lo Storico ha tutto", core.get("training.history.brief").array.count == all)
        for v in [MacView.trainHome, .trainStrength, .trainCardio, .trainIntervals, .trainMobility] {
            await open(v); await press(L10n.s("Personalizza")); await wait()
            check("«Personalizza» mostra «Che cosa alleni?»: \(v.rawValue)", has(L10n.s("Che cosa alleni?")) && boards.editing == MacTrainingPage.board(v))
            if v == .trainHome { snap("allenamento-personalizza") }; boards.done(); await wait()
        }
        await open()
        core.put(TrainAreas.key(.cardio), "true"); await wait(1); check("riacceso: la scheda torna", named("Cardio"))
        for a in TrainArea.allCases where a != .strength { core.put(TrainAreas.key(a), "false") }; await wait(1); check("solo pesistica: Panoramica, Pesistica e Storico", named("Pesistica") && !named("Cardio") && !named("Mobilità")); snap("allenamento-solo-forza")
        for a in TrainArea.allCases { core.put(TrainAreas.key(a), "true") }

        // 9. Senza scheda, nomi lunghi, finestra stretta.
        core.perform("training.programs.activate", ["id": 0]); await open(.trainStrength); check("senza scheda: due strade, e «Genera» è in cima", has(L10n.s("Nessuna scheda attiva")) && has(L10n.s("Seduta libera")) && (box(L10n.s("Nuova programmazione")).flatMap { a in box(L10n.s("Prossima seduta")).map { a.minY > $0.minY } } ?? false)); snap("allenamento-senza-scheda")
        // Aprire la palestra dalla ricerca, o cambiare una misura, non deve fissare il posto di «Genera».
        let page = MacStrengthPage.board, strong = MacStrengthPage.widgets, order = { boards.layout(page, strong.generateFirst(core.get("training.next").isNull)).shown(strong).map(\.id) }
        print("   disposizione di Pesistica già salvata:", boards.saved(page) ?? "nessuna")
        boards.reset(page, strong); boards.done(); let start = order(), fresh = boards.saved(page)
        nav.gym = true; await wait(1); check("la palestra dalla ricerca non cambia la disposizione", boards.saved(page) == fresh && order() == start); await esc()
        if let w = strong.first(where: { $0.id == "esercizi" }), let s = w.spans.first(where: { $0 != w.start }) { boards.change(page, strong) { $0.resize(w, s) } }
        check("senza scheda «Genera» resta in cima anche dopo una misura cambiata", order().first == "genera")
        core.perform("training.programs.activate", ["id": next["program_id"].int ?? 0])
        check("con una scheda «Genera» torna terza", order().prefix(3) == ["seduta", "programma", "genera"])
        boards.change(page, strong) { $0.move("genera", to: 1, strong) }; core.perform("training.programs.activate", ["id": 0])
        check("spostata dalla persona, «Genera» resta dov'è", order().prefix(3) == ["seduta", "genera", "programma"])
        core.perform("training.programs.activate", ["id": next["program_id"].int ?? 0]); boards.reset(page, strong); boards.done()
        for v in [MacView.trainHome, .trainStrength, .trainCardio, .trainIntervals, .trainMobility, .trainExercises] { main?.setContentSize(NSSize(width: 1040, height: 1500)); await open(v); snap("allenamento-stretta-\(v.rawValue)") }
        main?.setContentSize(NSSize(width: 1440, height: 1000)); boards.done(); await open()
    }
}
#endif
#endif
