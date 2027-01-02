#if DEBUG
import SwiftUI

/// Prove della guida iniziale, uguali su Mac e iPhone: il percorso si fa davvero, su impostazioni inventate, e alla fine si rimette tutto com'era.
/// Sul Mac le chiama `--desk-guida-iniziale`; sull'iPhone `--demo --prova-guida <file>`, anche con la versione pubblica compilata in Debug.
@MainActor enum GuideCheck {
    private static let areas = ["areas.training", "areas.nutrition", "areas.mind", "areas.health"]
    private static func fresh(_ n: String) -> GuideState {
        let name = "eu.wellcraft.prova.guida.\(n)", d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name); return GuideState(d: d)
    }

    static func path(_ check: @MainActor (String, Bool) -> Void) {
        let core = CoreStore.shared, was = areas.map { ($0, core.prefs.raw[$0].string) }
        func clean() { for k in areas { core.perform("settings.delete", ["key": k]) } }
        func all() -> [String: String] { core.prefs.raw.dict.keys.reduce(into: [:]) { $0[$1] = core.prefs.raw[$1].string } }
        func given() -> Int { core.get("privacy.get")["choices"].array.filter { $0["kind"].str == "consent" && $0["granted"].bool }.count }
        let health = CraftArea.health.isAvailable
        let consents = given()

        // Il percorso intero.
        clean()
        var s = fresh("intero"), closed = 0
        var m = GuideModel(first: true, state: s, linked: false) { closed += 1 }
        var seen: [GuideStep] = []
        check("intero: l’area delicata si mostra spenta e non è ancora scritta", !m.on(.health) && core.prefs.raw["areas.health"].isNull)
        while closed == 0, seen.count < 20 { seen.append(m.step); m.next() }
        check("intero: otto passi, nell’ordine", seen == GuideStep.allCases && closed == 1)
        check("intero: finita, non resta niente in sospeso", !s.open && s.step == nil && s.skipped.isEmpty)
        check("intero: l’area delicata resta spenta", core.prefs.raw["areas.health"].string == (health ? "false" : nil))

        // Saltare tutto.
        clean(); let before = all()
        s = fresh("salto"); closed = 0; m = GuideModel(first: true, state: s, linked: false) { closed += 1 }
        var n = 0; while closed == 0, n < 20 { m.skip(); n += 1 }
        var after = all(); after["areas.health"] = before["areas.health"]
        check("salto: scrive solo che l’area delicata è spenta", closed == 1 && after == before && given() == consents)

        // Chiusa a metà e riaperta.
        clean(); s = fresh("ripresa"); m = GuideModel(first: true, state: s, linked: false) {}
        m.next(); m.skip()
        check("ripresa: l’app chiusa a metà la riapre", GuideState.due(new: true, done: false, open: s.open) && s.open)
        m = GuideModel(first: true, state: s, linked: true) {}
        check("ripresa: stesso passo, saltato segnato, e un collegamento fatto dopo non la accorcia", m.step == .nutrition && m.skipped == [.training] && !m.second)
        closed = 0; m = GuideModel(first: true, state: s, linked: false) { closed += 1 }; m.later()
        check("«Finisco dopo»: si entra e non torna da sola", closed == 1 && !GuideState.due(new: true, done: true, open: s.open) && s.step == .nutrition)
        m = GuideModel(first: false, state: s, linked: false) {}
        check("riaperta da Impostazioni: dal passo lasciato", m.step == .nutrition && s.about.contains(L10n.s(GuideStep.nutrition.shortTitle)))
        m.open(.training); m.next(); check("un passo saltato e poi fatto non è più saltato", m.skipped.isEmpty)

        // «Continua» chiede una scelta; chi non vuole scegliere ha «Salta questo passo».
        let goal = core.prefs.raw[TimeGoal.key].string
        core.perform("settings.delete", ["key": TimeGoal.key]); s = fresh("scelta"); m = GuideModel(first: true, state: s, linked: false) {}
        check("scelta: aree, attività e aspetto ne hanno già una, e non si saltano", [GuideStep.areas, .training, .look].allSatisfy { m.open($0); return m.ready && m.chosen })
        m.open(.areas); m.proceed(); check("scelta: con una valida «Continua» va avanti", m.step == .training && !m.missing)
        if !m.on(.mind) { core.setPref("areas.mind", "true") }
        m.open(.mind); let empty = !m.chosen; m.proceed()
        if empty { check("scelta: senza, «Continua» resta e lo dice", m.step == .mind && m.missing && !m.ready) } else { print("   il passo del Diario aveva già una scelta") }
        m.open(.mind); check("scelta: riaprendo il passo l’avviso non c’è più", !m.missing)
        core.setPref(TimeGoal.key, "2"); m.proceed(); check("scelta: con l’obiettivo messo va avanti", m.step == .ai && !m.missing)
        m.open(.devices); m.proceed(); check("scelta: dispositivi non collegati, resta", m.step == .devices && m.missing); m.skip(); check("scelta: «Salta» va avanti e lo segna", m.step == .reminders && m.skipped.contains(.devices))
        m.open(.devices); m.touch(); m.proceed(); check("scelta: ciò che si fa in una schermata aperta da qui vale", m.step == .reminders)
        if let goal { core.setPref(TimeGoal.key, goal) } else { core.perform("settings.delete", ["key": TimeGoal.key]) }

        // L'ora di ogni avviso si cambia nella sua riga, senza accenderlo.
        func bells() -> [J] { core.get("settings.reminders.list").array }
        let had = bells().count; m = GuideModel(first: true, state: fresh("ore"), linked: false) {}
        m.setHour("training", nil, "07:15"); check("ore: una proposta spenta cambia ora e non scrive niente", m.hour("training", "18:00") == "07:15" && m.hour("nutrition", "13:00") == "13:00" && bells().count == had)
        let known = Set(bells().compactMap { $0["id"].int }); m.accept("training", "Allenamento inventato", "18:00"); let new = bells().filter { !known.contains($0["id"].int ?? 0) }
        check("ore: accendendola si scrive con l’ora scelta", new.count == 1 && new[0]["time"].str == "07:15" && new[0]["enabled"].bool)
        for b in new { core.perform("settings.reminders.delete", ["id": b["id"].int ?? 0]) }
        let made = [["kind": "nutrition", "title": "Pranzo inventato", "time": "13:00", "weekdays": "1,3", "enabled": false, "body": "Testo inventato", "lead_days": 2],
                    ["kind": "nutrition", "title": "Cena inventata", "time": "20:00", "enabled": true]].compactMap { core.perform("settings.reminders.save", $0)?["id"].int }
        func bell(_ i: Int) -> J { bells().first { $0["id"].int == made[i] } ?? J(nil) }
        if made.count == 2 {
            m.setHour("nutrition", made[0], "12:40"); let a = bell(0), b = bell(1)
            check("ore: di un promemoria salvato cambia solo l’ora", a["time"].str == "12:40" && a["title"].str == "Pranzo inventato" && a["weekdays"].str == "1,3" && !a["enabled"].bool && a["body"].str == "Testo inventato" && a["lead_days"].int == 2)
            check("ore: l’altro dello stesso tipo resta com’era", b["time"].str == "20:00" && b["enabled"].bool)
            m.setHour("nutrition", made[1], "19:30"); check("ore: ognuno la sua", bell(0)["time"].str == "12:40" && bell(1)["time"].str == "19:30" && bell(1)["enabled"].bool)
        } else { check("ore: promemoria di prova creati", false) }
        for id in made { core.perform("settings.reminders.delete", ["id": id]) }
        check("ore: tolti i promemoria di prova", bells().count == had)

        // Riaperta da chi usa già l'app.
        clean(); core.setPref("areas.nutrition", "false"); let mine = all()
        s = fresh("riapertura"); closed = 0; m = GuideModel(first: false, state: s, linked: false) { closed += 1 }
        check("riapertura: chi non ha mai scelto ritrova l’area com’era, accesa", m.on(.health) == health)
        seen = []; while closed == 0, seen.count < 20 { seen.append(m.step); m.next() }
        check("riapertura: l’area spenta non ha il suo passo", !seen.contains(.nutrition) && seen.count == 7)
        check("riapertura: non cambia e non azzera niente", all() == mine)
        check("utente esistente: non la vede da sola", !GuideState.due(new: true, done: true, open: false) && !GuideState.due(new: false, done: false, open: false))

        // Tutte e due le aree del quarto passo spente.
        clean(); core.setPref("areas.mind", "false"); core.setPref("areas.health", "false")
        m = GuideModel(first: false, state: fresh("spente"), linked: false) {}
        check("aree spente: il passo del Diario sparisce", !m.steps.contains(.mind) && m.steps.count == 7)

        // Il secondo dispositivo.
        clean(); s = fresh("secondo"); closed = 0; m = GuideModel(first: true, state: s, linked: false) { closed += 1 }
        m.linkedNow(); check("secondo dispositivo: collegato dal primo passo", m.second && s.second && m.step == .areas)
        var asked: [String] = []; seen = []
        while closed == 0, seen.count < 20 { seen.append(m.step); asked += GuideMap.items.filter { $0.step == m.step && $0.travels && m.shows($0.key) }.map(\.key); m.next() }
        check("secondo dispositivo: chiede solo ciò che non viaggia", asked.isEmpty && [.nutrition, .ai, .devices, .reminders, .look].allSatisfy(seen.contains))
        check("secondo dispositivo: non scrive le aree", areas.allSatisfy { core.prefs.raw[$0].isNull })
        m = GuideModel(first: true, state: fresh("primo"), linked: false) {}; m.next(); m.open(.devices); m.linkedNow()
        check("primo dispositivo: collegarsi dal passo dei dispositivi non accorcia la guida", !m.second)
        m.later(); check("collegato a metà: non si spegne l’area delicata sull’altro dispositivo", core.prefs.raw["areas.health"].isNull && m.on(.health) == health)

        // Chi era a metà del primo avvio di prima.
        clean(); s = fresh("vecchio"); s.d?.set(4, forKey: "wc.onboarding.step2"); s.migrate(done: false)
        check("primo avvio di prima a metà: passa alla guida", s.open && s.step == .areas && s.d?.object(forKey: "wc.onboarding.step2") == nil)
        s = fresh("vecchio2"); s.d?.set(1, forKey: "wc.onboarding.step2"); s.migrate(done: false); check("primo avvio di prima alle condizioni: resta lì", !s.open && s.d?.integer(forKey: "wc.onboarding.step2") == 1)

        // Partenze e versione pubblica.
        check("partenze: nessun consenso dato dalla guida", given() == consents)
        check("ogni voce sta in un posto solo", Set(GuideMap.items.map(\.key)).count == GuideMap.items.count)
        if !health {
            m = GuideModel(first: true, state: fresh("pubblica"), linked: false) {}
            let words = GuideStep.allCases.flatMap { [$0.words(m).title, $0.words(m).text] }
            check("versione pubblica: nessuna riga e nessun testo dell’area che non c’è", !GuideMap.items.contains { $0.area == .health || $0.key == "areas.health" } && !words.contains { $0.contains(L10n.s(CraftArea.health.title)) })
        }
        clean(); for (k, v) in was { if let v { core.setPref(k, v) } }
    }
}

#if os(iOS)
@MainActor enum GuidePhoneCheck {
    /// Oltre al percorso disegna ogni passo a 375 punti, normale e col testo massimo, chiaro e scuro: le immagini vanno accanto al file.
    static func start() {
        guard let file = CraftLaunch.value("--prova-guida") else { return }
        Task { @MainActor in
            var out: [String] = [], bad = 0
            func check(_ what: String, _ ok: Bool) { if !ok { bad += 1 }; out.append("\(ok ? "OK" : "NO")  \(what)") }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard CraftLaunch.isTrial else { try? "NO  serve --demo\nFINE: 0 riusciti, 1 no".write(toFile: file, atomically: true, encoding: .utf8); return }
            GuideCheck.path(check)
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, dir = URL(fileURLWithPath: file).deletingLastPathComponent()
            for (name, size, dark) in [("chiaro", DynamicTypeSize.large, false), ("scuro", .large, true), ("massimo", .accessibility5, false)] {
                for step in GuideStep.allCases {
                    guard let scene else { check("c’è una finestra", false); break }
                    let v = GuideFlow(first: false, start: step, state: GuideState(d: nil), linked: false) {}.environmentObject(CoreStore.shared).environmentObject(CraftRouter()).dynamicTypeSize(size)
                    let w = UIWindow(windowScene: scene); w.frame = CGRect(x: 0, y: 0, width: 375, height: 812)
                    w.overrideUserInterfaceStyle = dark ? .dark : .light; w.rootViewController = UIHostingController(rootView: v); w.isHidden = false
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    let img = UIGraphicsImageRenderer(bounds: w.bounds).image { _ in w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
                    check("\(step.rawValue), \(name): disegnato", (try? img.pngData()?.write(to: dir.appendingPathComponent("guida-\(name)-\(step.rawValue).png"))) != nil)
                    w.isHidden = true
                }
            }
            out.append("FINE: \(out.filter { $0.hasPrefix("OK") }.count) riusciti, \(bad) no")
            try? out.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
        }
    }
}
#endif
#endif
