#if os(macOS)
#if DEBUG
import SwiftUI
import AppKit

/// La pagina «Diario», con testi inventati. Si chiama da `pages()`: vale quando `.mindHome` apre `MacJournalPage`.
extension MacDeskCheck {
    /// «Tempo per te»: conta le voci che ci sono, l'obiettivo parte spento, nessuna parola di merito.
    private static func timeForYou(_ today: String) async {
        let week = TimeSpan.week.days(today), before = core.get("mind.time", ["from": week.first ?? today, "to": week.last ?? today])
        check("tempo per te: c'è, e l'obiettivo è spento", has("Tempo per te") && box("Spento") != nil && !has("questa settimana"))
        let id = core.perform("mind.entries.save", ["kind": "pause", "date": today, "title": "Pausa inventata", "body": "", "minutes": 7, "completed": true])?["entry"]["id"].int
        await wait(); snap("diario-tempo")
        let now = core.get("mind.time", ["from": week.first ?? today, "to": week.last ?? today])
        check("tempo per te: i minuti si sommano", (now["minutes"].int ?? 0) == (before["minutes"].int ?? 0) + 7 && (now["moments"].int ?? 0) == (before["moments"].int ?? 0) + 1 && has("di meditazione e pause"))
        core.perform("settings.set", ["key": TimeGoal.key, "value": "3"]); await wait(); snap("diario-tempo-obiettivo")
        check("tempo per te: con l'obiettivo dice quanti su tre", has("\(now["moments"].int ?? 0) momenti su 3 questa settimana"))
        check("tempo per te: nessun merito né rimprovero", !["brav", "serie di", "di fila", "record", "meglio", "peggio"].contains { w in elements().contains { $0.label.lowercased().contains(w) } })
        core.perform("settings.set", ["key": TimeGoal.key, "value": "0"]); await wait(); check("tempo per te: spento, la riga sparisce", !has("su 3 questa settimana"))
        for s in TimeSpan.allCases { UserDefaults.standard.set(s.rawValue, forKey: "mind.time.span"); await wait(); snap("diario-tempo-\(s.rawValue)")
            // Tutto dentro il riquadro: l'ultima riga e i quadretti non escono dal bordo.
            let edge = box("Medita").map { $0.maxY } ?? 0, low = ["Spento", "Giorni in cui hai scritto o meditato"]   // Di un menu con un valore qui si legge il valore.
                .compactMap { box($0)?.minY }
            check("tempo per te: \(s.rawValue), niente tagliato", low.count == 2 && low.allSatisfy { $0 > edge })
        }
        UserDefaults.standard.removeObject(forKey: "mind.time.span")
        check("tempo per te: ventisei settimane, il mese intero", TimeSpan.half.days("2026-12-27").count == 182 && TimeSpan.half.days("2026-12-27").last == "2026-12-27" && TimeSpan.month.days("2026-02-10").count == 28 && TimeSpan.week.days("2026-12-27").first == "2026-12-21")
        // I giorni dell'avviso restano quando si cambia l'ora.
        check("tempo per te: avviso nei giorni scelti", JournalReminders.save(core, .time, time: "20:00", on: true, weekdays: "2,5") && JournalReminders.row(core, .time)?["weekdays"].str == "2,5")
        JournalReminders.save(core, .time, time: "20:30", on: false); check("tempo per te: cambiando l'ora i giorni restano", JournalReminders.row(core, .time)?["weekdays"].str == "2,5" && JournalReminders.row(core, .time)?["time"].str == "20:30")
        func said(_ days: String, _ on: Bool) -> J { J(["weekdays": days, "enabled": on] as [String: Any]) }
        check("promemoria: «ogni giorno» si dice solo se è vero", JournalReminders.ask(.time, nil) == L10n.s("Ricordamelo") && JournalReminders.ask(.evening, nil) == L10n.s("Ricordamelo ogni giorno")
            && JournalReminders.hint(.time, said("2,5", true)) != L10n.s("Promemoria di ogni giorno") && JournalReminders.hint(.time, said("1,2,3,4,5,6,7", true)) == L10n.s("Promemoria di ogni giorno")
            && JournalReminders.hint(.time, said("", false)) == L10n.s("Ricordamelo") && JournalReminders.hint(.evening, said("", true)) == L10n.s("Promemoria di ogni giorno"))
        if let r = JournalReminders.row(core, .time)?["id"].int { core.perform("settings.reminders.delete", ["id": r]) }
        if let id { core.perform("mind.entries.delete", ["id": id]) }
        // Medita: dall'elenco dei percorsi alla seduta e ritorno, sempre nello stesso riquadro.
        await press("Tutti i percorsi"); await wait(0.6)
        let tile = DeskUnfold.shared.layers.first?.slot.tile
        if let p = MacJournalPause.all(core).first(where: { $0.session != nil }) {
            await press("Inizia, \(p.title)"); await wait(1); snap("diario-seduta")
            check("medita: la seduta si apre nello stesso riquadro", main?.attachedSheet == nil && has("Leggi tutto il testo") && tile == DeskUnfold.shared.layers.last?.slot.tile)
            let room = main?.contentView?.bounds.width ?? 0
            check("medita: «Chiudi» sta dentro il riquadro", (box("Chiudi")?.maxX ?? .infinity) < room - DeskTileMetrics.side)
        }
        while opened { await type("\u{1b}", 53); await wait(0.8) }
        check("medita: chiudendo si torna alla pagina", !opened && has("Tutti i percorsi"))
    }

    private static func panel<V: View>(_ v: V) -> NSWindow {
        let w = NSWindow(contentViewController: NSHostingController(rootView: v.environmentObject(core).environmentObject(nav)))
        main?.beginSheet(w); return w
    }

    static func journalPage() async {
        let today = core.today, before = MacFmt.shift(today, days: -1), old = MacFmt.shift(today, days: -400)
        func saved(_ d: String) -> J { core.get("mind.checkin.get", ["date": d])["checkin"] }
        func entries(_ d: String) -> [J] { core.get("mind.overview", ["date": d])["today_entries"].array }
        // Si parte da un Diario vuoto.
        for c in core.get("mind.checkin.list", ["limit": 92])["checkins"].array { core.perform("mind.checkin.delete", ["date": c["date"].str]) }
        for e in core.get("mind.entries.list", ["limit": 200])["entries"].array { core.perform("mind.entries.delete", ["id": e["id"].int ?? 0]) }
        for c in core.get("mind.plan.get")["contacts"].array { core.perform("mind.contacts.delete", ["id": c["id"].int ?? 0]) }
        core.perform("mind.plan.save", ["what_helps": ""])
        for n in core.get("sleep.list")[0].isNull ? [] : core.get("sleep.list").array where n["source"].str != "health" { core.perform("sleep.delete", ["date": n["date"].str]) }
        for r in core.get("reflections.list", ["limit": 200]).array { core.perform("reflections.delete", ["id": r["id"].int ?? 0]) }
        // Il sonno arrivato da Salute: via quello di oggi, che è «vuoto»; quello di ieri resta e non deve sembrare un check-in.
        for m in core.get("health.measurements.list", ["kind": "sleep"]).array where m["at"].str.hasPrefix(today) { core.perform("health.measurements.delete", ["id": m["id"].int ?? 0]) }
        nav.mindDrafts = [:]; nav.mindOffset = 0
        let board = CraftArea.mind.rawValue, widgets = MacJournalPage.widgets
        func arrange(_ edit: @escaping (inout DeskLayout) -> Void) async { DeskBoards.shared.change(board, widgets, edit); await wait(0.8) }
        func resize(_ id: String, _ s: DeskSpan) async { if let w = widgets.first(where: { $0.id == id }) { await arrange { $0.resize(w, s) } } }
        // Il foglio di un giorno: l'elenco intero, con «Elimina», sta lì e non più nella pagina.
        func day() async { await press("Apri il giorno"); check("diario: il giorno si apre nel riquadro", opened) }
        // Il riquadro del giorno si apre nella pagina: accanto resta il check-in di oggi, con le sue faccine e il suo «Salva».
        func times(_ s: String) -> Int { elements().filter { $0.label == s }.count }
        func shut() async { await press("Chiudi"); check("diario: e si chiude", !opened) }
        await arrange { $0 = .initial(widgets) }
        nav.show(.trainHome); await wait(); nav.show(.mindHome); await wait()

        // Vuoto
        check("diario: la pagina è quella nuova", ["Tempo per te", "Come va oggi?", "Scrivi", "Medita", "Rileggi", "I tuoi check-in"].allSatisfy { n in elements().contains { $0.label == n } } && has("Altro"))
        check("diario: vuoto, la frase di aiuto c'è e il piano no", has("Se stai male, contatta qualcuno di fiducia") && !JournalKept.hasAny(core))
        check("diario: giorno vuoto detto senza rimprovero", has("Oggi non c’è ancora niente.") && has("In questo periodo non ci sono check-in"))
        snap("diario-vuoto")
        await tall()

        // Check-in: bozza per giorno, salvataggio, riga, correzione
        await press("Stress, 4 su 5"); await press("Giorno precedente")
        check("diario: la bozza di oggi non compare ieri", nav.mindOffset == -1 && nav.mindDrafts[today]?.answers["stress"] == 4 && nav.mindDrafts[before] == nil)
        // «Come va oggi?» resta di oggi anche rileggendo ieri: quello di ieri è nel foglio del giorno.
        check("diario: rileggendo ieri il check-in di oggi resta", has("Come va oggi?") && has("Stress, 2 su 5"))
        await day(); check("diario: ieri vuoto resta una riga", has("In questo giorno non c’è un check-in.") && times("Stress, 2 su 5") == 1); snap("diario-giorno-vuoto")
        await press("Aggiungi, Check-in"); await press("Stress, 2 su 5"); await press("Salva check-in")
        check("diario: ieri si salva ieri", saved(before)["stress"].int == 2 && saved(today).isNull)
        check("diario: salvato, ieri si legge nell'elenco del giorno", has("Modifica, Check-in") && has("Stress 2") && times("Salva check-in") == 1)
        await shut()
        await press("Giorno successivo"); await press("Umore, 5 su 5"); await press("Salva check-in")
        check("diario: la bozza di oggi è rimasta e si salva oggi", saved(today)["stress"].int == 4 && saved(today)["mood"].int == 5 && nav.mindDrafts.isEmpty)
        check("diario: salvato, si legge soltanto", !has("Salva check-in") && has("Umore 5 · Stress 4") && has("Aggiorna, Check-in"))
        await press("Aggiorna, Check-in"); await press("Stress, 1 su 5"); await press("Annulla")
        check("diario: «Annulla» non salva", saved(today)["stress"].int == 4 && nav.mindDrafts.isEmpty && !has("Salva check-in"))
        await press("Aggiorna, Check-in"); core.perform("mind.checkin.save", ["date": today, "energy": 2]); await wait()
        await press("Pensieri per la testa, 3 su 5"); await press("Salva check-in")
        check("diario: un cambio arrivato da fuori resta", saved(today)["energy"].int == 2 && saved(today)["mental_load"].int == 3)
        // Il sonno arriva mentre si risponde (proposta del mattino, altro dispositivo): salvare le risposte non lo toglie.
        await press("Aggiorna, Check-in"); await press("Energia, 3 su 5"); core.perform("sleep.save", ["date": today, "minutes": 415]); await wait(); await press("Salva check-in")
        check("diario: il sonno arrivato durante la bozza resta", saved(today)["energy"].int == 3 && JournalCheckin.sleep(core, today)["minutes"].int == 415)
        core.perform("sleep.delete", ["date": today])
        var mine = PsycheDraft(), stored = PsycheDraft(); mine.note = "Nota inventata"; mine.answers["mood"] = 2; stored.answers = ["mood": 4, "stress": 1]
        let both = mine.merged(from: PsycheDraft(), to: stored)
        check("diario: vince ciò che ha toccato la persona, il resto si aggiorna", both.answers == ["mood": 2, "stress": 1] && both.note == "Nota inventata")
        nav.step(1); check("diario: niente giorni futuri", nav.mindOffset == 0)

        // Ore di sonno
        var d = PsycheDraft(); d.hours = "7"; d.minutes = "30"
        check("diario: le ore di sonno si salvano senza check-in", JournalCheckin.save(core, MacFmt.shift(today, days: -2), d, was: PsycheDraft()) && JournalCheckin.sleep(core, MacFmt.shift(today, days: -2))["minutes"].int == 450 && saved(MacFmt.shift(today, days: -2)).isNull)
        d.minutes = "75"; check("diario: 75 minuti non è una durata", d.sleepWrong && d.sleepMinutes == nil)
        core.perform("sleep.save", ["date": today, "minutes": 430]); await wait()
        check("diario: il sonno si legge accanto alle risposte", has("7 h 10 min"))
        await day(); await press("Elimina, Ore di sonno"); check("diario: il sonno si elimina", JournalCheckin.sleep(core, today)["source"].str != "manual")
        await press("Annulla"); check("diario: e torna uguale", JournalCheckin.sleep(core, today)["minutes"].int == 430); await shut()

        // Scrivi e rileggi
        for t in ["Scrittura", "Gratitudine", "Cosa voglio", "Prima di dormire", "Riepilogo di oggi"] {
            nav.mindOffset = -1; await wait(); await press(t)
            check("diario: «\(t)» si apre e torna a oggi", nav.mindOffset == 0 && opened); await press("Annulla"); await wait()
        }
        core.perform("mind.entries.save", ["kind": "gratitude", "prompt": "gratitude.three", "title": "Tre cose", "body": "La colazione lunga, perché pioveva.", "date": today, "at": today + "T08:15:00"])
        core.perform("mind.entries.save", ["kind": "thought_dump", "title": "Scarico pensieri", "body": String(repeating: "Una riga inventata e piuttosto lunga. ", count: 80), "date": before, "at": before + "T21:35:00"])
        core.perform("mind.entries.save", ["kind": "journal", "body": "Una voce di più di un anno fa.", "date": old, "at": old + "T10:00:00"]); await wait()
        check("diario: la voce ha il nome di «Scrivi»", has("Apri, Gratitudine, 08:15")); snap("diario-pieno")
        await press("Apri, Gratitudine, 08:15"); check("diario: da «Rileggi» si apre la voce", opened); snap("diario-voce"); await press("Annulla"); await wait()
        await day(); await press("Elimina, Gratitudine, 08:15"); check("diario: si elimina", entries(today).isEmpty)
        await press("Annulla"); check("diario: «Annulla» la rimette", entries(today).count == 1); await shut()
        let at = saved(today)["created_at"].str
        await press("Elimina, Check-in", exact: false); check("diario: il check-in si elimina", saved(today).isNull)
        await press("Annulla"); check("diario: il check-in torna con la sua ora", saved(today)["created_at"].str == at && saved(today)["mood"].int == 5)
        await press("Giorno precedente"); snap("diario-testo-lungo"); await day(); snap("diario-giorno"); await shut(); nav.mindOffset = 0; await wait()

        // Cerca: accenti, giorni lontani, nessun risultato
        func find(_ q: String) -> [J] { core.get("mind.entries.list", ["q": q])["entries"].array }
        check("diario: si trova senza accenti e oltre un anno fa", find("PERCHE pioveva").count == 1 && find("anno fa").first?["date"].str == old)
        await press("Cerca"); check("diario: la ricerca si apre", has("Cerca nel Diario")); snap("diario-cerca")
        await press("Chiudi la ricerca"); check("diario: e si torna al giorno", !has("Cerca nel Diario") && has("Giorno precedente")); await shut()
        nav.mindOffset = MacFmt.daysBetween(today, old); await wait()
        check("diario: un giorno di un anno fa si rilegge", has("Una voce di più di un anno fa.")); nav.mindOffset = 0; await wait()

        // Riflessioni nate rileggendo con la propria IA
        func made() -> [J] { core.get("reflections.list", ["from": today, "to": today]).array }
        func note(_ s: String, _ d: String) -> Int { core.perform("mind.entries.save", ["kind": "journal", "body": s, "date": d, "at": d + "T10:00:00"])?["entry"]["id"].int ?? 0 }
        let one = note("Primo scritto inventato.", old), two = note("Secondo scritto inventato.", before)
        core.perform("reflections.save", ["text": "Una riflessione inventata.", "entry_ids": [one, two], "client": "Prova", "at": "\(today)T09:00:00"]); await wait(); await day()
        check("diario: la riflessione dice con chi è scritta", has("Una riflessione inventata.") && has("Riflessione, scritta con la tua IA") && has("Primo scritto inventato.")); snap("diario-riflessione")
        await press(CoreStore.dayFormatter.date(from: old).map { Fmt.italian("d MMMM yyyy").string(from: $0) } ?? "", exact: false); check("diario: dal collegamento si apre lo scritto", opened); await press("Annulla"); await wait()
        core.perform("mind.entries.delete", ["id": one]); await wait()
        check("diario: eliminato lo scritto, il collegamento non c'è più", made().first?["entries"].array.count == 1 && !has("Primo scritto inventato.") && has("Secondo scritto inventato."))
        await press("Elimina, Riflessione", exact: false); check("diario: la riflessione si elimina e gli scritti restano", made().isEmpty && entries(before).contains { $0["id"].int == two })
        // Richiede `reflections.delete` fra le voci recuperabili (core/src/sync/undo.rs).
        await press("Annulla"); check("diario: la riflessione torna con il suo collegamento", made().first?["entries"].array.count == 1); await shut()
        check("diario: senza la chiusura il comando per la propria IA non c'è", !has("Rileggi con la tua IA"))
        let asked = panel(MacJournalPage(ask: {}).frame(width: 1200, height: 800)); await wait()
        check("diario: con la chiusura c'è solo se la propria IA può leggere il Diario", has("Rileggi con la tua IA") == AIPermits(core: core).has("mind", .read)); main?.endSheet(asked); asked.contentViewController = nil; await wait()   // Una pagina chiusa ma viva prende le richieste di Oggi.

        // Pause: la seduta che tocca nel widget, tutto il resto nel suo foglio.
        await timeForYou(today)
        nav.show(.mindHome); await wait()
        await press("Tutti i percorsi"); snap("diario-percorsi")
        check("diario: la meditazione guidata c'è solo se c'è la voce", has("Meditazione guidata") == !Meditation.paths.isEmpty)
        await press("Inizia, Respira contando fino a 4"); check("diario: il respiro si apre", has("Durata: ")); await press("Annulla"); await wait()
        await shut()
        if let p = MacJournalPause.all(core).first(where: { $0.session != nil }) { await press("Inizia, \(p.title)"); check("diario: la meditazione si apre dal widget", opened && has("Leggi tutto il testo")); await shut() }

        // Grafico
        for i in 3..<60 where i % 6 != 0 { core.perform("mind.checkin.save", ["date": MacFmt.shift(today, days: -i), "mood": 1 + i % 5, "stress": 1 + (i / 2) % 5, "energy": 1 + (i / 3) % 5, "sleep": 3]) }
        await wait()
        for s in ["Linea Energia", "Linea Come hai dormito", "Linea Pensieri per la testa"] { await press(s) }
        for n in ["7 giorni", "90 giorni", "28 giorni"] { await press(n); snap("diario-grafico-\(n.prefix(2).trimmingCharacters(in: .whitespaces))") }
        let span = JournalChart.span(28, today), rows = Dictionary(core.get("mind.checkin.list", ["limit": 92])["checkins"].array.map { ($0["date"].str, $0) }, uniquingKeysWith: { a, _ in a })
        let points = JournalChart.points(.mood, rows, span)
        check("diario: la linea si interrompe dove manca il check-in", span.count == 28 && span.last == today && points.count < 28 && Set(points.map(\.run)).count > 1)

        // Promemoria: testo neutro, uno per voce, spento di partenza
        check("diario: nessun promemoria acceso da solo", JournalPractice.allCases.allSatisfy { JournalReminders.row(core, $0) == nil })
        JournalReminders.save(core, .evening, time: "21:30", on: true); await wait()
        let r = JournalReminders.row(core, .evening) ?? .init(nil)
        check("diario: il promemoria non dice di che cosa parla", r["title"].str == "WellCraft" && !["diario", "chiusura", "scriv"].contains { (r["title"].str + r["body"].str).lowercased().contains($0) })
        check("diario: avvisa questo Mac e non l'altro dispositivo", JournalReminders.fires(MoreReminder(raw: r), core, rings: false) && r["lead_days"].int == 1)
        check("diario: la campanella dice l'ora", elements().contains { $0.label == "Promemoria, Prima di dormire" && $0.node.accessibilityValue() as? String == "Ogni giorno alle 21:30" })
        check("diario: di notte si dice l'ora vera", JournalReminders.moved(core, "23:10") != nil && JournalReminders.moved(core, "21:30") == nil)
        let w = panel(JournalReminderForm(practice: .evening)); await wait(); snap("diario-promemoria")
        await press("Ricordamelo ogni giorno"); check("diario: si spegne", JournalReminders.row(core, .evening)?["enabled"].bool == false)
        // Da spento si cambia l'ora, e «acceso» la salva; cambiata poi altrove, spegnere non riporta quella di qui.
        func picker(_ v: NSView) -> NSDatePicker? { v as? NSDatePicker ?? v.subviews.lazy.compactMap(picker).first }
        if let p = w.contentView.flatMap(picker), let at = CoreStore.timeFormatter.date(from: "20:10") {
            p.dateValue = at; p.sendAction(p.action, to: p.target); await wait(1); await press("Ricordamelo ogni giorno"); await wait(); let mine = JournalReminders.row(core, .evening)
            JournalReminders.save(core, .evening, time: "19:45", on: true); await wait(); await press("Ricordamelo ogni giorno"); await wait(); let after = JournalReminders.row(core, .evening)
            check("diario: salvata con l'interruttore, l'ora di qui non copre quella cambiata altrove (\(mine?["time"].str ?? ""), \(after?["time"].str ?? ""))", mine?["time"].str == "20:10" && mine?["enabled"].bool == true && after?["time"].str == "19:45" && after?["enabled"].bool == false)
        } else { check("diario: trovo l'ora del promemoria", false) }
        // Cambiata altrove a modulo aperto: chiudendolo non torna quella di prima.
        JournalReminders.save(core, .evening, time: "22:15", on: true)
        main?.endSheet(w); await wait(); check("diario: un'ora non toccata non si riscrive chiudendo il modulo", JournalReminders.row(core, .evening)?["time"].str == "22:15")
        core.perform("settings.reminders.delete", ["id": r["id"].int ?? 0])

        // Ciò che c'era nel piano e fra le persone: in fondo al foglio del giorno, e da «Altro».
        core.perform("mind.plan.save", ["what_helps": "Camminare fino al fiume", "early_signals": "Dormo meno"]); core.perform("mind.contacts.save", ["name": "Persona Inventata", "role": "Amica", "phone": "000"]); await wait(); await day()
        check("diario: il vecchio piano compare solo se c'è", has("Ciò che avevi già scritto") && !has("Camminare fino al fiume"))
        await press("Apri, Ciò che avevi già scritto"); check("diario: si apre", has("Camminare fino al fiume") && has("Persona Inventata")); snap("diario-piano")
        await press("Elimina, Che cosa ti aiuta"); check("diario: si elimina solo quel campo", core.get("mind.plan.get")["plan"]["what_helps"].str.isEmpty && core.get("mind.plan.get")["plan"]["early_signals"].str == "Dormo meno")
        await press("Annulla"); check("diario: e torna", core.get("mind.plan.get")["plan"]["what_helps"].str == "Camminare fino al fiume")
        await press("Elimina, Persona Inventata"); check("diario: la persona si elimina", core.get("mind.plan.get")["contacts"].array.isEmpty)
        await press("Annulla"); check("diario: la persona torna", core.get("mind.plan.get")["contacts"][0]["phone"].str == "000"); await shut()
        nav.show(.todayDay); await wait(); nav.view = .mindPlan; await wait(1); check("diario: il vecchio collegamento al piano lo apre", opened && has("Camminare fino al fiume")); if opened { await shut() }
        nav.show(.mindHome); await wait()

        // Collegamenti da Oggi
        nav.show(.todayDay); await wait(); nav.ask(.write); await wait(1); snap("diario-da-oggi"); check("diario: «Scrivi» da Oggi apre la scrittura", opened); await press("Annulla"); await wait()
        nav.show(.todayDay); await wait(); nav.ask(.checkin); await wait(1); check("diario: il check-in da Oggi si apre", has("Salva check-in"))
        // Con i widget nascosti resta una strada: il check-in compare in cima finché serve.
        nav.show(.todayDay); await wait(); await arrange { for w in widgets { $0.hide(w.id) } }
        nav.ask(.checkin); await wait(1)
        check("diario: senza il suo widget il check-in compare lo stesso", has("Salva check-in") && !has("Rileggi")); snap("diario-checkin-foglio")
        await press("Nascondi Come va oggi?"); check("diario: e torna nascosto", !has("Salva check-in"))
        check("diario: tutti nascosti, la frase di aiuto e «Altro» restano", has("Se stai male, contatta qualcuno di fiducia") && has("Altro"))
        await arrange { $0 = .initial(widgets) }

        // Misure: Piccolo e Grande per chi ne ha due. «Come va oggi?» e «I tuoi check-in» ne hanno una.
        check("diario: check-in e risposte hanno una misura sola", ["tempo", "checkin", "risposte"].allSatisfy { id in widgets.first { $0.id == id }?.spans.count == 1 })
        main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); snap("diario-iniziale")
        await press("Aggiorna, Check-in"); snap("diario-checkin-modifica"); check("diario: il check-in c'è tutto", has("Salva check-in") && has("Nota del check-in"))
        await press("Annulla"); snap("diario-checkin-letto")
        await resize("scrivi", .large); snap("diario-scrivi-ampio"); check("diario: in Grande «Scrivi» mostra anche le domande", has("Scrittura") && has("Promemoria, Cosa voglio")); await resize("scrivi", .tall)
        await resize("medita", .wide); snap("diario-medita-largo"); check("diario: in Grande «Medita» mostra anche i respiri", has("Respira contando fino a 4")); await resize("medita", .small)
        await resize("rileggi", .wide); snap("diario-rileggi-largo"); check("diario: in Grande «Rileggi» tiene giorno e ricerca", has("Giorno precedente") && has("Cerca")); await resize("rileggi", .small)
        snap("diario-risposte"); check("diario: il grafico tiene periodo e linee", has("90 giorni") && has("Linea Pensieri per la testa"))
        await arrange { $0 = .initial(widgets) }

        let size = main?.contentView?.frame.size ?? NSSize(width: 1440, height: 1000)
        main?.setContentSize(NSSize(width: 1040, height: 900)); await wait(1); snap("diario-stretto"); main?.setContentSize(size); await wait()
        check("diario: niente parole da evitare", !["Psiche", "nutrizionista", "allenatore", "personal trainer"].contains { p in elements().contains { $0.label.localizedCaseInsensitiveContains(p) } })
    }
}
#endif
#endif
