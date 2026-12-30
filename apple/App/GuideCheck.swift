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
