#if DEBUG
import SwiftUI

/// Prove della guida di cardio e mobilità e della settimana unica, uguali su Mac e iPhone, con una scheda e sedute inventate.
/// Sul Mac le chiama `--desk-settimana`; sull'iPhone `--demo --prova-settimana <file>`.
@MainActor enum WeekCheck {
    private static var core: CoreStore { .shared }
    private static var switches: [String] { TrainArea.allCases.map(TrainAreas.key) + CardioSport.all.map(TrainAreas.key) }
    static func week() -> J { core.get("week.get", ["date": core.today]) }
    static func clean() { for p in core.get("plans.list").array where !p["legacy"].bool { if let id = p["id"].int { core.perform("plans.delete", ["id": id]) } } }

    /// Una scheda inventata con quattro sedute, una di gambe, attiva e senza giorni. Accende tutte le parti; `restore` rimette com'era.
    static func prepare() -> (days: [Int], restore: () -> Void) {
        let was = switches.map { ($0, core.prefs.raw[$0].string) }, old = core.get("training.programs.list").array.first { $0["active"].bool }?["id"].int
        for k in switches { core.setPref(k, "true") }
        clean()
        let days = old.map { core.get("training.programs.get", ["id": $0])["days"].array } ?? []
        let legs = days.first { $0["name"].str.contains("Gambe") }?["exercises"][0]["exercise_id"].int ?? 1, chest = days.first?["exercises"][0]["exercise_id"].int ?? 1
        let list = ["Petto", "Schiena", "Gambe", "Spalle"].map { n -> [String: Any] in ["name": "\(n) inventata", "exercises": [["exercise_id": n == "Gambe" ? legs : chest, "sets": 8, "reps_min": 8, "reps_max": 10]]] }
        let id = core.perform("training.programs.save", ["name": "Scheda inventata", "days": list, "activate": true])?["id"].int ?? 0
        let made = core.get("training.programs.get", ["id": id])["days"].array.compactMap { $0["id"].int }
        return (made, {
            clean()
            if let old { core.perform("training.programs.activate", ["id": old]) }
            core.perform("training.programs.delete", ["id": id])
            for (k, v) in was { if let v { core.setPref(k, v) } else { core.perform("settings.delete", ["key": k]) } }
        })
    }
    static func lift(_ ids: [Int], _ on: [[Int]]) { core.perform("week.set_days", ["days": zip(ids, on).map { ["id": $0, "weekdays": $1] as [String: Any] }]) }
    /// Un programma attivo con le ripetute nel giorno dopo le gambe: un conflitto certo.
    static func clash(_ ids: [Int]) {
        clean(); lift(ids, [[2], [4], [1], [5]])
        core.perform("plans.save", ["area": "cardio", "name": "Cardio inventato", "activate": true, "date": core.today,
            "sessions": [["name": "Ripetute", "sport": "run", "intent": "hard", "target_s": 1800, "weekdays": [2]], ["name": "Nuoto facile", "sport": "swim", "intent": "easy", "target_s": 1200, "weekdays": [6]]]])
    }
    /// Le frasi composte qui devono essere quelle del nucleo: solo in italiano si possono confrontare.
    private static func words(_ w: J) -> Bool {
        guard L10n.isItalian else { return true }
        return w["conflicts"].array.allSatisfy { c in
            (c["rule"].str == "R4" || WeekText.composed(c, w) == c["text"].str) && c["proposals"].array.filter { $0["kind"].str == "move" }.allSatisfy { WeekText.composed($0, in: w) == $0["label"].str }
        } && w["tips"].array.allSatisfy { WeekText.composed(tip: $0, w) == $0["text"].str }
    }

    static func path(_ check: @MainActor (String, Bool) -> Void) {
        let (ids, restore) = prepare(); defer { restore() }
        func draft(_ area: String, _ a: PlanAnswers) -> PlanDraft? {
            do { return try PlanDraft(core, area, a, PlanKnown.read(core)) } catch { check("\(area): il nucleo risponde (\((error as? CoreFailure)?.message ?? "\(error)"))", false); return nil }
        }
        check("prove: la scheda inventata ha quattro sedute", ids.count == 4 && PlanKnown.read(core).strength == 4)

        // Solo cardio.
        core.setPref(TrainAreas.key(.strength), "false")
        var a = PlanAnswers(); a.set("run", 3)
        check("solo cardio: nessuna domanda sulla pesistica", !a.steps("cardio", PlanKnown.read(core)).contains { ["strength", "strength_days", "priority"].contains($0) })
        if let d = draft("cardio", a) { check("solo cardio: tre sedute, e nella settimana solo quelle", d.sessions.count == 3 && WeekItem.all(d.shown).allSatisfy { $0.area == "cardio" }) }
        core.setPref(TrainAreas.key(.strength), "true")

        // Una corsa e un nuoto, con quattro sedute di pesi.
        a = PlanAnswers(); a.set("run", 1); a.set("swim", 1)
        check("con la scheda: le sedute si mostrano, i giorni si chiedono", { let s = a.steps("cardio", PlanKnown.read(core)); return !s.contains("strength") && s.contains("strength_days") && s.contains("priority") }())
        a.strengthDays = [1, 2, 4, 5]
        // Senza giorni del cardio le sedute restano in sequenza, nell'ordine consigliato.
        if let d = draft("cardio", a) { check("corsa e nuoto: senza giorni scelti restano in sequenza", WeekItem.all(d.shown).filter { $0.area == "cardio" }.map(\.day) == [0, 0]) }
        a.days = [3, 6]
        if var d = draft("cardio", a) {
            check("corsa e nuoto: due sedute, e i giorni della pesistica da scrivere", d.sessions.count == 2 && !d.strengthDays.isEmpty && WeekItem.all(d.shown).contains { $0.area == "strength" && $0.day > 0 })
            check("corsa e nuoto: prima di salvare non è scritto niente", core.get("plans.get", ["area": "cardio"]).isNull && PlanKnown.read(core).strengthDays.isEmpty)
            if let x = WeekItem.all(d.shown).first(where: { $0.area == "cardio" && $0.day > 0 }), let to = (1...7).first(where: { !x.days.contains($0) }) {
                let before = d.shown
                check("proposta: si sposta", (try? d.move(core, x, to)) != nil && WeekItem.all(d.shown).contains { $0.area == "cardio" && $0.index == x.index && $0.day == to })
                check("proposta: la pesistica resta dov’era", WeekItem.all(d.shown).filter { $0.area == "strength" }.map(\.day).sorted() == WeekItem.all(before).filter { $0.area == "strength" }.map(\.day).sorted())
                d.undo(); check("proposta: annullare rimette la settimana di prima", String(describing: d.shown.raw).count == String(describing: before.raw).count && !d.canUndo)
                if let s = WeekItem.all(d.shown).first(where: { $0.area == "strength" }) { try? d.move(core, s, 7); check("proposta: la pesistica non si sposta da qui", !d.canUndo) }
            } else { check("corsa e nuoto: le sedute hanno un giorno", false) }
            check("corsa e nuoto: si salva e si attiva", (try? d.save(core)) != nil && core.get("plans.get", ["area": "cardio"])["sessions"].array.count == 2)
            check("corsa e nuoto: i giorni sono anche nella scheda", PlanKnown.read(core).strengthDays == [1, 2, 4, 5])
            check("settimana: le frasi composte sono quelle del nucleo", words(week()))
        }
        clean(); lift(ids, [[], [], [], []])

        // Sette attività.
        a = PlanAnswers(); for s in CardioSport.all { a.set(s.id, 1) }
        if let d = draft("cardio", a) { check("sette attività: una seduta per ognuna", Set(d.sessions.map { $0["sport"].str }).count == 7) }

        // Una settimana che non può andare bene: pesi tutti i giorni, gambe un giorno sì e uno no.
        lift(ids, [[2], [4], [1, 3, 5], [6, 7]])
        a = PlanAnswers(); a.goal = "endurance"; a.set("run", 3); a.set("cycle", 2); a.levels = ["run": "regular", "cycle": "regular"]
        if var d = draft("cardio", a) {
            let open = d.shown["conflicts"].array.filter(WeekText.waiting)
            check("settimana impossibile: i conflitti si dicono", !open.isEmpty); check("settimana impossibile: frasi uguali al nucleo", words(d.week))
            for c in open { d.keep(c["key"].str, true) }
            check("settimana impossibile: «Lascia così» vale anche prima di salvare", !d.shown["conflicts"].array.contains(where: WeekText.waiting))
            check("settimana impossibile: si salva, e ciò che è lasciato così resta così", (try? d.save(core)) != nil && !week()["conflicts"].array.contains(where: WeekText.waiting))
        }

        // La settimana attiva: gambe lunedì, ripetute martedì.
        clash(ids)
        let bad = WeekText.open(week(), "cardio")
        check("settimana: ripetute il giorno dopo le gambe", bad.contains { $0["rule"].str == "R3" } && words(week())); check("avviso: anche per la pesistica, non per la mobilità", !WeekText.open(week(), "strength").isEmpty && WeekText.open(week(), "mobility").isEmpty)
        if let x = WeekItem.all(week()).first(where: { $0.name == "Ripetute" }), let id = x.session {
            check("trascinamento: si riconosce la seduta, un altro testo no", WeekItem.dropped([x.payload], in: week()) == x && WeekItem.dropped(["Ripetute"], in: week()) == nil)
            let r = core.perform("week.move", ["area": "cardio", "id": id, "from": 2, "to": 6, "date": core.today])
            check("settimana: spostata, il conflitto non c’è più", !WeekText.open(week(), "cardio").contains { $0["rule"].str == "R3" })
            core.perform("week.move", r?["undo"].dict ?? [:]); check("settimana: annullata, è com’era", WeekItem.all(week()).first { $0.name == "Ripetute" }?.day == 2)
        } else { check("settimana: trovo le ripetute", false) }

        // Aree spente.
        core.setPref(TrainAreas.key(.cardio), "false"); core.setPref(TrainAreas.key(.sports), "false")
        check("cardio spento: fuori dalla settimana, e la guida di mobilità non lo chiede", !WeekItem.all(week()).contains { $0.area == "cardio" } && !PlanAnswers().steps("mobility", PlanKnown.read(core)).contains("cardio"))
        core.setPref(TrainAreas.key(.cardio), "true"); core.setPref(TrainAreas.key(.sports), "true"); core.setPref(TrainAreas.key(CardioSport.of("swim")), "false")
        check("nuoto spento: la guida non lo offre", !PlanKnown.read(core).sports.contains { $0.id == "swim" })
        core.setPref(TrainAreas.key(CardioSport.of("swim")), "true")

        // Mobilità.
        a = PlanAnswers(); a.times = 3; a.stretch = 10; a.zones = ["collo", "fianchi"]; a.own = [PlanMove(name: "Esercizio inventato", seconds: 40, both: true, zone: "collo")]
        check("mobilità: cardio e pesistica già noti non si chiedono", { let s = a.steps("mobility", PlanKnown.read(core)); return !s.contains("cardio") && !s.contains("strength") && s.contains("when") }())
        if let d = draft("mobility", a) {
            check("mobilità: l’esercizio proprio c’è", d.sessions.contains { $0["items"].array.contains { $0["name"].str == "Esercizio inventato" } })
            check("mobilità: nella settimana ci sono le tre aree", Set(WeekItem.all(d.shown).map(\.area)) == ["strength", "cardio", "mobility"])
            check("mobilità: si salva", (try? d.save(core)) != nil && !core.get("plans.get", ["area": "mobility"]).isNull)
        }
        a = PlanAnswers(); a.times = 1; a.stretch = 5; a.zones = PlanMove.zones
        if let d = draft("mobility", a) { check("tempo corto: si dice che cosa resta fuori", d.notes.contains { $0.contains(L10n.isItalian ? "restano fuori" : "left out") }) }
        check("note: nessuna fonte a nome", draft("mobility", a)?.notes.contains { $0.contains("Organizzazione") || $0.contains("Organization") } == false)
    }
}

#if os(iOS)
@MainActor enum WeekPhoneCheck {
    /// Oltre alle prove disegna guida, settimana e avviso a 375 punti: chiaro, scuro e testo massimo. Le immagini vanno accanto al file.
    static func start() {
        guard let file = CraftLaunch.value("--prova-settimana") else { return }
        Task { @MainActor in
            var out: [String] = [], bad = 0
            func check(_ what: String, _ ok: Bool) { if !ok { bad += 1 }; out.append("\(ok ? "OK" : "NO")  \(what)") }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard CraftLaunch.isTrial else { try? "NO  serve --demo\nFINE: 0 riusciti, 1 no".write(toFile: file, atomically: true, encoding: .utf8); return }
            WeekCheck.path(check)
            let (ids, restore) = WeekCheck.prepare(); WeekCheck.clash(ids)
            let core = CoreStore.shared, dir = URL(fileURLWithPath: file).deletingLastPathComponent()
            var cardio = PlanAnswers(); cardio.goal = "distance"; cardio.distance = "10"; cardio.set("run", 2); cardio.set("swim", 1); cardio.strength = 4; cardio.strengthDays = [1, 2, 4, 5]
            var mobility = PlanAnswers(); mobility.zones = ["collo", "fianchi"]; mobility.own = [PlanMove(name: "Esercizio inventato", seconds: 40, both: true, zone: "collo")]
            var views: [(String, AnyView)] = ["goal", "sports", "strength", "days", "priority", "level", "minutes", "pronto"].map { ("cardio-\($0)", AnyView(PlanGuide(area: "cardio", answers: cardio, step: $0) { _ in })) }
            views += ["times", "stretch", "zones", "own", "when", "pronto"].map { ("mobilita-\($0)", AnyView(PlanGuide(area: "mobility", answers: mobility, step: $0) { _ in })) }
            views += [("settimana", AnyView(WeekPlanView(focus: "cardio"))), ("avviso", AnyView(VStack { WeekWarning(area: "cardio"); WeekWarning(area: "mobility") }.padding(16)))]
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            for (name, size, dark) in [("chiaro", DynamicTypeSize.large, false), ("scuro", .large, true), ("massimo", .accessibility5, false)] {
                for (which, view) in views {
                    guard let scene else { check("c’è una finestra", false); break }
                    let w = UIWindow(windowScene: scene); w.frame = CGRect(x: 0, y: 0, width: 375, height: 812)
                    w.overrideUserInterfaceStyle = dark ? .dark : .light
                    w.rootViewController = UIHostingController(rootView: view.environmentObject(core).environmentObject(MacNavigator.shared).environmentObject(CraftRouter()).dynamicTypeSize(size)); w.isHidden = false
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    let img = UIGraphicsImageRenderer(bounds: w.bounds).image { _ in w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
                    check("\(which), \(name): disegnato", (try? img.pngData()?.write(to: dir.appendingPathComponent("settimana-\(name)-\(which).png"))) != nil)
                    w.isHidden = true
                }
            }
            restore()
            out.append("FINE: \(out.filter { $0.hasPrefix("OK") }.count) riusciti, \(bad) no")
            try? out.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
        }
    }
}
#endif
#endif
