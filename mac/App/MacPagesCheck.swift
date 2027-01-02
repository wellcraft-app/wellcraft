#if os(macOS)
#if DEBUG
import SwiftUI
import AppKit

/// Prove delle pagine nuove e di ciò che le unisce: `--desk-pagine`, con i dati inventati di `--demo`.
extension MacDeskCheck {
    static func pages() async {
        // `--solo allenamento,salute`: solo quelle pagine, mentre ci si lavora. Il giro completo resta senza argomento.
        if let only = CraftLaunch.value("--solo")?.split(separator: ",").map(String.init) {
            if only.contains("allenamento") { await trainingPage() }
            if only.contains("nutrizione") { await nutritionPage() }
            if only.contains("salute") { await healthPage() }
            if only.contains("diario") { await journalPage() }
            return
        }
        await welcome()
        await permits()
        await todayPage()
        await board()
        await quickNote()
        await trainingPage()
        await nutritionPage()
        await healthPage()
        await journalPage()
        await assistant()
        await cardio()
        await meditation()
    }

    /// Un foglio da solo, attaccato alla finestra principale: si prova prima ancora che la sua pagina lo apra.
    private static func sheet<V: View>(_ v: V) -> NSWindow {
        let w = NSWindow(contentViewController: NSHostingController(rootView: v.environmentObject(core)))
        main?.beginSheet(w); return w
    }
    private static func close(_ w: NSWindow) async { main?.endSheet(w); await wait() }

    /// Cardio: basta la durata, ogni sport mostra i suoi campi, le miglia cambiano la lettura e non il dato.
    static func cardio() async {
        func pace(_ s: String, _ min: Double, _ m: Double, mi: Bool = false) -> String? { CardioText.pace(s, seconds: min * 60, meters: m, miles: mi) }
        check("cardio: andatura per sport", pace("run", 40, 8000)?.hasPrefix("5:00") == true && pace("swim", 30, 1500)?.hasPrefix("2:00") == true
              && pace("row", 20, 5000)?.hasPrefix("2:00") == true && pace("cycle", 60, 30_000) == "30 km/h" && pace("other", 60, 1000) == nil)
        check("cardio: in miglia", pace("run", 40, 8046.72, mi: true)?.hasPrefix("8:00") == true && CardioText.distance(8046.72, "run", miles: true).hasSuffix(" mi")
              && CardioText.distance(1500, "swim", miles: true).hasSuffix(" m"))
        let w = sheet(CardioForm()); await wait()
        snap("cardio-corsa")
        await press("Nuoto"); check("cardio: il nuoto chiede la vasca e non il dislivello", has("Vasca (m)") && !has("Dislivello (m)"))
        snap("cardio-nuoto")
        await press("Altro sport"); check("cardio: un altro sport chiede il nome", has("Quale sport?"))
        await close(w)
        let a = core.perform("cardio.save", ["sport": "swim", "started_at": "\(core.today)T07:00:00", "duration_s": 1800, "distance_m": 1500, "pool_m": 25])?["activity"] ?? J(nil)
        let e = sheet(CardioForm(entry: a)); await wait(); snap("cardio-correggi")
        check("cardio: la correzione riparte dai valori salvati", ["1500", "25"].allSatisfy { v in elements().contains { $0.node.accessibilityValue() as? String == v } })
        await close(e)
        core.perform("training.workout.delete", ["id": a["id"].int ?? 0])
    }

    /// Meditazione: la linea del tempo, la pausa, la ripresa. Il tempo è finto: non si aspetta davvero.
    static func meditation() async {
        guard let s = Meditation.sessions.first else { return check("meditazione: i testi ci sono", false) }
        check("meditazione: tre percorsi", Meditation.paths.count == 3 && Meditation.sessions.allSatisfy { !$0.phrases.isEmpty })
        UserDefaults.standard.removeObject(forKey: "meditation.at.\(s.id)")
        let p = MeditationPlayer(s); p.play(); check("meditazione: si sa quando è cominciata", p.since != nil)
        if let d = CoreStore.dayFormatter.date(from: "2026-03-09")?.addingTimeInterval(23 * 3600 + 58 * 60) { check("diario: ciò che comincia prima di mezzanotte è di quel giorno", CoreStore.stamp(d, day: nil, time: nil) == ("2026-03-09", "2026-03-09T23:58:00")) }
        let then = Date().addingTimeInterval(p.starts[2] + 0.5)   // Anche la pausa usa l'ora finta: con quella vera tornava all'inizio.
        p.tick(then); check("meditazione: la frase segue il tempo", p.index == 2 && p.playing)
        p.pause(then); let at = p.position
        check("meditazione: in pausa resta dov'è", !p.playing && at >= p.starts[2]); p.close()
        let q = MeditationPlayer(s); check("meditazione: si riprende dalla frase lasciata", q.index == 2)
        q.play(); q.tick(Date().addingTimeInterval(q.length + 1)); check("meditazione: alla fine si ferma", q.finished && !q.playing)
        q.seek(1); check("meditazione: dopo la fine si riparte dalla frase scelta", !q.finished && q.index == 1)
        q.play(); let was = q.position; q.beat(Date().addingTimeInterval(3600))
        check("meditazione: un'ora a Mac chiuso non conta come ascoltata", !q.playing && !q.finished && q.position < was + 2); q.close()
        UserDefaults.standard.removeObject(forKey: "meditation.at.\(s.id)")
        if let path = Meditation.paths.first(where: { p in Meditation.sessions.filter { $0.path == p.id }.count > 1 })?.id {
            let l = Meditation.sessions.filter { $0.path == path }
            var heard = Dictionary(uniqueKeysWithValues: l.map { ($0.mark, 1) })
            let again = Meditation.next(path, done: heard)?.id; heard[l[0].mark] = 2
            check("meditazione: finito il percorso si ricomincia, un giorno alla volta", again == l[0].id && Meditation.next(path, done: heard)?.id == l[1].id)
        } else { check("meditazione: c'è un percorso di più giorni", false) }
        let w = sheet(MeditationSheet(session: s)); await wait(); snap("meditazione")
        await press("Leggi tutto il testo"); snap("meditazione-testo"); await close(w)
    }

    /// Primo avvio: è la guida iniziale, provata per intero da `--desk-guida-iniziale`. Qui: saltare tutto non accende niente.
    static func welcome() async {
        core.perform("settings.set_many", ["values": AIPermits.allOff])
        var closed = false
        let w = sheet(GuideFlow(first: false, state: GuideState(d: nil), linked: false) { closed = true }); await wait(1.5); snap("primo-avvio")
        check("primo avvio: si parte dalle aree e si può finire dopo", has("Le tue aree") && !has("Salta questo passo") && has("Finisco dopo"))
        await press("Continua"); snap("primo-avvio-allenamento")
        check("primo avvio: che cosa alleni, parte tutto acceso", has("Segui una scheda") && TrainAreas.active(core).count == TrainArea.allCases.count)
        // Aree e allenamento non hanno «Salta questo passo».
        await press("Continua"); for _ in 0..<2 { await press("Salta questo passo") }; snap("primo-avvio-ia")
        check("primo avvio: la IA e la stessa tabella dei permessi, tutta spenta", has("Claude o ChatGPT possono lavorare") && has("Può sbagliare e non sostituisce un professionista") && AIPermits(core: core).open.isEmpty)
        await press("Finisco dopo"); check("primo avvio: si chiude senza accendere niente", closed && AIPermits(core: core).open.isEmpty)
        await close(w)
    }

    /// Un interruttore della tabella: l'etichetta dice permesso e area.
    private static func toggle(_ op: AIPermits.Op, _ area: String) async { await press("\(L10n.s(area)): \(L10n.s(op.title))") }

    /// Permessi per area e avviso.
    static func permits() async {
        let p = AIPermits(core: core)
        nav.show(.moreHome); await wait()
        core.perform("settings.set_many", ["values": AIPermits.allOff]); await wait()
        check("permessi: si parte da tutto spento", p.open.isEmpty)
        snap("permessi-spenti")
        await toggle(.read, "Allenamento")
        check("avviso prima di attivare", has("Prima di attivarla") && has("non sostituisce un personal trainer"))
        check("prima di «Attiva» non cambia niente", p.open.isEmpty && !core.macBool("mcp.enabled"))
        snap("permessi-avviso")
        await press("Annulla")
        check("«Annulla» lascia tutto spento", p.open.isEmpty && !core.macBool("mcp.enabled"))
        await toggle(.read, "Allenamento"); await press("Attiva per Allenamento")
        check("dopo «Attiva» legge solo Allenamento", p.open.map(\.id) == ["training"] && !p.has("training", .write))
        await toggle(.write, "Allenamento")
        check("scrivere si accende senza ripetere l'avviso", p.has("training", .write) && !has("Prima di attivarla"))
        await toggle(.read, "Diario")
        check("il Diario mostra il suo consenso", has("Prima di attivarla") && core.get("privacy.get")["choices"].array.contains { $0["purpose"].str == "mind_read" && !$0["granted"].bool })
        snap("permessi-diario")
        await press("Attiva per Diario")
        check("consenso del Diario registrato", p.has("mind", .read) && !p.has("mind", .write) && !p.has("health", .read))
        await toggle(.read, "Allenamento")
        check("spegnere «Leggere» spegne anche il resto", !p.has("training", .read) && !core.macBool(AIPermits.key("training", .write)))
        await toggle(.read, "Diario")
        check("spegnere il Diario ritira il consenso", core.get("privacy.get")["choices"].array.contains { $0["purpose"].str == "mind_read" && !$0["granted"].bool })
        core.perform("settings.set_many", ["values": AIPermits.allOff])
    }

    static func todayPage() async {
        nav.show(.todayDay); await wait(1)
        snap("oggi-pieno")
        check("Oggi: il prossimo allenamento", has("Prossimo allenamento") && !has("Adesso") && has("La giornata"))
        check("Oggi: settimana per area", ["Allenamento", "Nutrizione", "Salute", "Diario"].allSatisfy { a in elements().contains { $0.label == a } } && has("La tua settimana"))
        check("Oggi: niente voti né percentuali", !elements().contains { $0.label.contains("%") })
        // «Aggiungi» o «Rispondi» portano nella pagina giusta, e la richiesta resta finché la pagina non la prende.
        nav.pending = nil
        nav.ask(.meal("Cena")); await wait()
        check("un pasto porta in Nutrizione", nav.view == .nutHome)
        nav.ask(.checkin); await wait(); check("il check-in porta nel Diario", nav.view == .mindHome)
        nav.pending = nil
        nav.show(.todayWeek); await wait(); check("il vecchio collegamento alla settimana porta su Oggi", nav.view == .todayDay)
        // Una finestra stretta mette la settimana sotto, senza tagliare nulla.
        main?.setContentSize(NSSize(width: 1040, height: 900)); await wait(1); snap("oggi-stretta")
        main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1)
        let day = core.get("today.page", ["date": core.today, "now": core.nowTime])
        if day["now"]["kind"].str == "session" {
            await press("Inizia seduta, \(L10n.s(day["now"]["title"].str))")
            check("«Inizia seduta» apre la seduta", nav.view == .trainWorkout && !core.get("training.workout.active").isNull)
            nav.show(.todayDay); await wait(1); check("la seduta aperta si riprende da Oggi", has("In corso")); snap("oggi-in-corso")
        } else { check("nei dati di prova c'è una seduta da iniziare", false) }
    }

    /// Le note già riordinate restano raggiungibili dallo stesso posto, anche quando non ce ne sono da riordinare. Il Diario non ha il collegamento.
    static func sortedNotes() async {
        let link = "Note già riordinate"
        // Il collegamento sta sotto il campo, che ora si apre dal pulsante.
        for p in [QuickNoteField.Place.today, .training, .health, .nutrition, .mind] { DeskNotes.shared.set(p, true) }
        for n in core.get("notes.list")["notes"].array where n["sorted"].str == "open" { core.perform("notes.sort", ["id": n["id"].str]) }
        func only(_ area: String) { for n in core.get("notes.list")["notes"].array where n["area"].str == area && n["sorted"].str == "done" { core.perform("notes.delete", ["id": n["id"].str]) } }
        only("nutrition")
        for (v, name, yes) in [(MacView.todayDay, "Oggi", true), (.trainHome, "Allenamento", true), (.healthOverview, "Salute", true), (.nutHome, "Nutrizione", false), (.mindHome, "Diario", false)] {
            nav.show(v); await wait(1)
            check("note riordinate, \(name): il collegamento \(yes ? "c'è" : "non c'è")", has(link) == yes); snap("riordinate-\(name)")
        }
        nav.show(.trainHome); await wait(1); await press(link); await wait(1)
        check("il collegamento apre quelle già riordinate", has("Note riordinate") && has("corsa di cinque chilometri") && has("Rimetti fra quelle da riordinare")); snap("riordinate-foglio")
        await press("Rimetti fra quelle da riordinare", 0); await type("\u{1b}", 53); await wait(1)
        check("rimessa fra quelle da riordinare", core.get("notes.list")["open"].int == 1)
        nav.show(.todayDay); await wait(1)
        check("con una da riordinare torna il conto", has("1 nota da riordinare") && has("Apri le note da riordinare") && !has(link))
    }

    /// La nota veloce si salva davvero, si vede fra quelle da riordinare, si elimina e si recupera.
    static func quickNote() async {
        nav.show(.todayDay); await wait()
        let before = core.get("notes.list")["open"].int ?? 0
        core.perform("notes.save", ["text": "corsa di cinque chilometri al parco", "area": "training", "at": "2026-12-04T17:00:00", "device": "Mac"])
        core.perform("notes.save", ["text": "prenotare il controllo della vista", "area": "health", "at": "2026-12-04T17:01:00", "device": "Mac"])
        await wait(1)
        check("Oggi conta le note da riordinare", has(before == 0 ? "2 note da riordinare" : "\(before + 2) note da riordinare"))
        DeskNotes.shared.set(.today, true); await wait(); await press("Apri le note da riordinare"); await wait(1)
        check("l'elenco mostra le note", has("corsa di cinque chilometri") && has("controllo della vista") && has("Copia la frase"))
        snap("note")
        await press("Segna riordinata", 0)
        check("segnata riordinata", core.get("notes.list")["open"].int == before + 1)
        await type("\u{1b}", 53); await wait()
        await sortedNotes()
        nav.show(.healthOverview); await wait(); nav.show(.todayDay); await wait()
    }
}
#endif
#endif
