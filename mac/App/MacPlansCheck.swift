#if os(macOS)
#if DEBUG
import SwiftUI
import AppKit

/// Prove di Pesistica, Cardio e Mobilità con la programmazione in cima, con i dati inventati di `--demo`: `--desk-programmi`.
extension MacDeskCheck {
    static func plansPage() async {
        let boards = DeskBoards.shared, u = DeskUnfold.shared, undo = UndoCenter.shared
        func named(_ s: String) -> Bool { elements().contains { $0.label == L10n.s(s) } }
        func open(_ v: MacView) async { nav.show(.todayDay); await wait(0.3); nav.show(v); await tall(1500); await wait(1) }
        func esc() async { for _ in 0..<3 where !u.layers.isEmpty { await type("\u{1b}", 53); await wait(0.5) } }
        func next(_ area: String, _ day: String? = nil) -> J { core.get("plans.next", ["area": area, "date": day ?? core.today]) }
        func active(_ list: [J]) -> Int? { list.first { $0["active"].bool }?["id"].int }
        let schede = { core.get("training.programs.list").array }
        if let id = core.get("training.workout.active")["id"].int { core.perform("training.workout.discard", ["id": id]) }

        // 1. Le schede: ordine e nomi. I nomi interni non cambiano: sono le chiavi delle disposizioni salvate.
        check("schede: ordine e nomi", DeskTabs.training.map(\.title) == ["Panoramica", "Pesistica", "Cardio", "Altri sport", "Mobilità", "Timer", "Storico"])
        check("schede: i nomi interni restano", Set(TrainArea.allCases.map(\.rawValue)) == ["strength", "cardio", "sports", "intervals", "mobility"] && MacView.trainStrength.title == "Pesistica")

        // 2. Le disposizioni salvate prima: tengono ordine, misure e nascosti; i riquadri nuovi vanno in cima.
        let old = Data(#"{"order":["muscoli","seduta","esercizi","palestra","settimana"],"hidden":["palestra"],"spans":{"esercizi":"tall"}}"#.utf8)
        let kept = DeskLayout.read(old, MacStrengthPage.widgets)
        check("disposizione vecchia: i nuovi in cima, gli altri come prima", kept.order == ["programma", "genera", "muscoli", "seduta", "esercizi", "palestra", "settimana"])
        check("disposizione vecchia: nascosti e misure restano", kept.hidden == ["palestra"] && kept.spans["esercizi"] == .tall)
        let first = DeskLayout.read(Data(#"{"order":["seduta","muscoli","esercizi","settimana","palestra"],"hidden":["seduta"]}"#.utf8), MacStrengthPage.widgets)
        check("disposizione vecchia: i nuovi vanno dopo la seduta che era già in testa, e chi l'aveva nascosta la trova nascosta", first.order.prefix(4) == ["seduta", "programma", "genera", "muscoli"] && first.hidden == ["seduta"])
        let again = DeskLayout.read(first.data, MacStrengthPage.widgets); check("riletta, la disposizione non cambia più", again == first)
        let move = DeskLayout.read(Data(#"{"order":["settimana","piano","andamento","attivita"]}"#.utf8), MacMovePage.widgets(.cardio, plan: true))
        check("cardio: i tre in cima, il piano di corsa resta a chi lo aveva", move.order == ["prossima", "programma", "genera", "settimana", "piano", "andamento", "attivita"])
        check("altri sport: nessun riquadro nuovo", !MacMovePage.widgets(.sports, plan: false).contains(where: \.top))

        // 3. Pesistica: i tre riquadri, il cambio e «Annulla».
        if schede().count < 2, let id = schede().first?["id"].int { core.perform("training.programs.duplicate", ["id": id]) }
        await open(.trainStrength); snap("programmi-pesistica")
        check("pesistica: i tre riquadri", ["Prossima seduta", "Programmazione attiva", "Nuova programmazione"].allSatisfy(named) && named("Genera una nuova programmazione"))
        check("pesistica: con più schede c'è il menu", named("Cambia programmazione"))
        let turn = core.get("training.next")["day"]["id"].int
        await press("Scegli un’altra seduta"); check("«Scegli un'altra» si apre nel riquadro", u.layers.count == 1 && main?.attachedSheet == nil && has("Quale fai la prossima volta?")); snap("programmi-scegli")
        let days = core.get("training.programs.get", ["id": core.get("training.next")["program_id"].int ?? 0])["days"].array.filter { $0["kind"].str != "rest" }
        if let other = days.first(where: { $0["id"].int != turn }) {
            await press("\(L10n.s(other["name"].str)), ", exact: false); await wait()
            check("scelta: è la prossima, e il riquadro si chiude", core.get("training.next")["day"]["id"].int == other["id"].int && u.layers.isEmpty)
            core.perform("training.next.choose"); await wait()
        }
        await esc()
        let was = active(schede()) ?? 0, other = schede().first { !$0["active"].bool }?["id"].int ?? 0, name = schede().first { $0["id"].int == other }?["name"].str ?? ""
        if let day = turn, core.perform("training.workout.start", ["program_day_id": day]) != nil {
            await wait(); PlanFlow.follow(core, "strength", id: other, name: name); await wait()
            let now = core.get("training.workout.active")
            check("cambio con una seduta in corso: continua con la scheda con cui è iniziata", now["program_day_id"].int == day && active(schede()) == other)
            undo.undo(core); await wait()
            check("annullato: la seduta in corso c'è ancora", active(schede()) == was && core.get("training.workout.active")["program_day_id"].int == day)
            if let id = now["id"].int { core.perform("training.workout.discard", ["id": id]) }
        } else { check("la seduta di prova parte", false) }
        nav.show(.trainStrength); await wait(1)
        PlanFlow.follow(core, "strength", id: other, name: name); await wait()
        check("cambia subito, e lo dice con «Annulla»", active(schede()) == other && undo.item?.said == String(localized: "Ora segui «\(name)».") && has(name)); snap("programmi-cambiata")
        undo.undo(core); await wait(); check("«Annulla» torna alla scheda di prima", active(schede()) == was && undo.item == nil)

        // 4. I giorni della settimana: chi non li tocca non li cancella.
        let day0 = core.get("training.programs.get", ["id": was])["days"].array.first { $0["kind"].str != "rest" }?["id"].int ?? 0
        func weekdays() -> String { core.get("training.programs.get", ["id": was])["days"].array.first { $0["id"].int == day0 }?["weekdays"].str ?? "" }
        func setDays(_ l: [Int]) { let one: [String: Any] = ["id": day0, "weekdays": l, "area": "strength"]; core.perform("week.set_days", ["days": [one], "date": core.today]) }
        // Come le app: dopo ogni salvataggio la bozza prende la revisione nuova.
        func save(_ d: inout LibDraft) { d.revision = core.perform("training.programs.save", d.args)?["revision"].string ?? d.revision }
        setDays([1, 4]); check("giorni: scritti", weekdays() == "1,4")
        var draft = LibDraft(core.get("training.programs.get", ["id": was])); draft.minutes += 5; save(&draft)
        check("giorni: salvando la scheda senza toccarli restano", weekdays() == "1,4")
        if let i = draft.days.firstIndex(where: { $0.dayId == day0 }) {
            check("giorni: la bozza li mostra", draft.days[i].weekdays == [1, 4])
            draft.days[i].weekdays = [2]; draft.days[i].weekdaysMine = true; save(&draft); check("giorni: cambiati", weekdays() == "2")
            check("giorni: una bozza ripresa ricorda che sono stati cambiati", LibDraft(J(draft.args)).days[i].weekdaysMine)
            draft.days[i].weekdays = []; save(&draft); check("giorni: tolti da chi li toglie", weekdays() == "")
        }
        setDays([1, 4])
        nav.openProgram = "\(was)"; nav.show(.trainPrograms); await tall(1500); await wait(1)
        check("giorni: si scelgono nell'editor", named("lunedì") && named("domenica")); snap("programmi-giorni")
        await press("mercoledì"); await press("Salva"); await wait(); check("giorni: dall'editor si aggiungono a quelli che c'erano", weekdays() == "1,3,4")

        // 5. Cardio: vuoto, scritto a mano, cambiato, allungato solo con un sì, legato dopo una registrazione.
        core.perform("plans.activate", ["id": 0, "area": "cardio", "date": core.today])
        core.perform("training.run.plan.save", ["sessions": [[String: Any]]()]); await open(.trainCardio); snap("programmi-cardio-vuoto")
        check("cardio vuoto: si registra o si genera", next("cardio").isNull && named("Registra un’attività di cardio") && named("Genera una nuova programmazione"))
        if let g = box(L10n.s("Nuova programmazione")), let p = box(L10n.s("Prossima seduta")) { check("cardio vuoto: «Genera» è in cima", g.minY > p.minY) } else { check("cardio vuoto: i riquadri ci sono", false) }
        await press("Scrivi tu una programmazione"); check("«Scrivila tu» apre l'editor nel riquadro", u.layers.count == 1 && named("Nome della seduta")); snap("programmi-editor"); await esc()
        let runs: [[String: Any]] = [["name": "Corsa inventata", "sport": "run", "intent": "easy", "target_s": 1800], ["name": "Lungo inventato", "sport": "run", "intent": "long", "target_m": 8000, "weekdays": [6]]]
        let a = core.perform("plans.save", ["area": "cardio", "name": "Primavera inventata", "sessions": runs, "activate": true, "date": core.today])?["id"].int ?? 0
        let swim: [String: Any] = ["name": "Vasche inventate", "sport": "swim", "target_m": 1000]
        let b = core.perform("plans.save", ["area": "cardio", "name": "Nuoto inventato", "sessions": [swim], "date": core.today])?["id"].int ?? 0
        await wait(1); snap("programmi-cardio")
        check("cardio: la prossima e il nome", next("cardio")["plan"]["id"].int == a && has("Primavera inventata") && named("Cambia programmazione"))
        PlanFlow.follow(core, "cardio", id: b, name: "Nuoto inventato"); await wait()
        check("cardio: cambia subito", next("cardio")["plan"]["id"].int == b && has("Vasche inventate")); undo.undo(core); await wait(); check("cardio: «Annulla»", next("cardio")["plan"]["id"].int == a)
        // L'editor: ciò che non si tocca torna uguale, id compresi.
        let before = core.get("plans.get", ["id": a]); core.perform("plans.save", PlanEdit.of(before, plan: a, core).args(core))
        check("editor: salvato senza cambiare niente, resta uguale", (core.get("plans.get", ["id": a])["sessions"].raw as? NSArray) == (before["sessions"].raw as? NSArray))
        // Due finestre sullo stesso piano: la seconda si accorge di ciò che ha scritto la prima.
        let opened = PlanEdit.of(core.get("plans.get", ["id": a]), plan: a, core)
        check("editor: riletto senza cambiamenti, è lo stesso", PlanEdit.mark(core.get("plans.get", ["id": a])) == opened.read)
        var elsewhere = opened; elsewhere.rows.append({ var r = PlanEdit.Row(); r.name = "Aggiunta altrove"; r.time = "20"; return r }()); core.perform("plans.save", elsewhere.args(core))
        check("editor: una seduta aggiunta altrove si vede prima di salvare", PlanEdit.mark(core.get("plans.get", ["id": a])) != opened.read)
        var back = PlanEdit.of(core.get("plans.get", ["id": a]), plan: a, core); back.rows.removeLast(); core.perform("plans.save", back.args(core))
        check("editor: tolta quella, è di nuovo come prima", PlanEdit.mark(core.get("plans.get", ["id": a])) == opened.read)
        let base = PlanEdit.of(core.get("plans.base", ["source": "plan", "id": a]), plan: nil, core).args(core)
        check("«Usa come base»: una copia, senza gli id di prima", base["id"] == nil && (base["sessions"] as? [[String: Any]])?.allSatisfy { $0["id"] == nil } == true)
        // Calorie nascoste: in Oggi non restano neanche nell'elenco dei pasti, né fra le cose fatte.
        let goal = core.get("nutrition.diary.day", ["date": core.today])["goal"]
        func show(_ v: String) { core.perform("nutrition.goals.set", ["date_from": core.today, "kcal": goal["kcal"].double ?? 2200, "protein": goal["protein"].double ?? 130, "carbs": goal["carbs"].double ?? 250, "fat": goal["fat"].double ?? 70, "visible": v]) }
        show("kcal,macros,bars"); await open(.todayDay); check("Oggi: le calorie si vedono", has("kcal"))
        show("macros,bars"); await open(.todayDay); check("Oggi: nascoste, non restano in nessun riquadro", !has("kcal") && has("Registrato")); snap("oggi-senza-calorie")
        show("kcal,macros,bars"); await open(.trainCardio)
        // Aprendo una copia l'editor dice che quella di oggi non cambia; cambiando quella di oggi, no. Il pulsante dice «attiva» ovunque.
        let told = "Parti da questa per crearne una nuova. Quella di oggi non cambia."
        await press("Usa come base"); await wait(1); snap("programmi-usa-come-base")
        check("«Usa come base»: l'editor lo spiega", u.layers.count == 1 && has(told)); check("«Salva e attiva», non «Salva e segui»", named("Salva e attiva") && !named("Salva e segui"))
        await press("Annulla"); await wait(1); await press("Modifica la programmazione"); await wait(1)
        check("«Modifica»: la riga non c'è", u.layers.count == 1 && has("Aggiungi una seduta") && !has(told)); await press("Annulla"); await wait(1); await esc()
        // Lo stesso, con due finestre vere: la prima ha l'editor aperto, la seconda cambia i giorni e salva.
        let one = main, second = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 1500), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        second.isReleasedWhenClosed = false; second.alphaValue = 0; second.ignoresMouseEvents = true; second.contentView = NSHostingView(rootView: MacStandaloneView(initial: .trainCardio)); second.orderBack(nil); await wait(2)
        func stored() -> String { PlanEdit.mark(core.get("plans.get", ["id": a])) }
        let start = stored(); await press("Modifica la programmazione"); await wait(1)
        chosen = second; await press("Modifica la programmazione"); await wait(1); await press("mercoledì"); await press("Salva"); await wait(1); snap("programmi-due-finestre-seconda")
        let after = stored(); check("due finestre: la seconda salva", after != start && core.failure == nil)
        chosen = one; check("due finestre: un solo editor aperto in tutta l'app, quello di prima si è chiuso", !named("Nome della seduta"))
        // Con l'editor aperto il piano cambia da un'altra parte (il telefono, la tua IA): «Salva» avvisa e non scrive.
        await press("Modifica la programmazione"); await wait(1)
        var phone = PlanEdit.of(core.get("plans.get", ["id": a]), plan: a, core); phone.rows[0].name = "Cambiata dal telefono"; core.perform("plans.save", phone.args(core)); let moved = stored(); await wait()
        check("editor: resta aperto mentre il piano cambia altrove", moved != after && named("Nome della seduta")); await press("Salva"); await wait(1)
        check("editor: avvisa e non salva", core.failure?.code == "changed" && stored() == moved && has(PlanEdit.changed)); snap("programmi-piano-cambiato")
        core.failure = nil; await wait(1); await press("Annulla"); await wait(1); chosen = nil; second.close(); await wait(); await esc()
        core.perform("plans.save", PlanEdit.of(before, plan: a, core).args(core)); check("due finestre: il piano di prova è di nuovo com'era", stored() == start)
        let ids = before["sessions"].array.compactMap { $0["id"].int }
        if ids.count == 2 {
            PlanFlow.grow(core, before, J(["session_id": ids[1], "field": "target_m", "from": 8000, "to": 8800] as [String: Any])); let p = core.get("plans.get", ["id": a])["sessions"].array
            check("allungare: cambia solo quella, e le altre restano", p.count == 2 && p.first { $0["id"].int == ids[1] }?["target_m"].double == 8800 && p.first { $0["id"].int == ids[0] }?["target_s"].int == 1800)
            // Un giro conta dal giorno in cui si attiva, che è oggi davvero: qui la data finta di `--demo` verrebbe prima.
            let day = CoreStore.dayFormatter.string(from: Date()), ask = PlanAsk.shared, w = core.perform("cardio.save", ["sport": "run", "started_at": "\(day)T00:01:00", "duration_s": 1800])?["id"].int ?? 0
            ask.saved(core, w, area: "cardio"); await wait()
            check("dopo una corsa si chiede quale era", ask.item?.workout == w && has("Era «")); snap("programmi-era"); let asked = ask.item?.session
            check("senza un sì non si lega niente", next("cardio", day)["done_ids"].array.isEmpty)
            await press("Sì, era «", exact: false); await wait(); check("con un sì la seduta risulta fatta", ask.item == nil && next("cardio", day)["done_ids"].array.compactMap(\.int) == [asked].compactMap { $0 })
        } else { check("cardio: due sedute salvate", false) }

        // 6. Mobilità: i tre in cima, poi le sequenze; una seduta cominciata da qui risulta fatta, senza domande.
        check("mobilità: le sequenze subito dopo i tre", MacMobilityPage.widgets.map(\.id).prefix(4) == ["prossima", "programma", "genera", "sequenze"])
        let ready = core.get("training.stretch.library").array.first?["key"].str ?? ""
        var m = PlanEdit.of(core.get("plans.base", ["source": "ready", "key": ready]), plan: nil, core).args(core); m["name"] = "Mobilità inventata"; m["activate"] = true
        check("mobilità: da una sequenza si fa una programmazione", core.perform("plans.save", m) != nil)
        await open(.trainMobility); snap("programmi-mobilita")
        let s = next("mobility")["session"], timer = DeskTimer.shared
        await press("\(L10n.s("Inizia")), \(PlanText.name(s))"); await wait(1); check("mobilità: la seduta parte nel suo riquadro", timer.planned && !timer.items.isEmpty); snap("programmi-mobilita-guida")
        timer.end(); check("mobilità: si salva", timer.save()); await wait(); check("mobilità: legata, senza domande", PlanAsk.shared.item == nil && core.get("training.history.brief").array.contains { $0["area"].str == "mobility" } && next("mobility", CoreStore.dayFormatter.string(from: Date()))["rounds"].int == 1)

        // 7. Finestra stretta.
        for v in [MacView.trainStrength, .trainCardio, .trainMobility] { main?.setContentSize(NSSize(width: 1040, height: 1500)); nav.show(v); await wait(1.2); snap("programmi-stretta-\(v.rawValue)") }
        boards.done(); await esc()
        check("alla fine niente resta aperto", u.layers.isEmpty && main?.attachedSheet == nil)
    }
}
#endif
#endif
