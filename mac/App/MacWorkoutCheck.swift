#if os(macOS)
#if DEBUG
import SwiftUI
import AppKit

/// Prove della seduta: `--desk-seduta`. Testata, recupero unico con pausa, «Termina», domanda sulla scheda, «Annulla». Tutto inventato.
extension MacDeskCheck {
    static func workoutPage() async {
        let rest = TrainingRuntime.shared, u = DeskUnfold.shared
        func active() -> J { core.get("training.workout.active") }
        func id() -> Int { active()["id"].int ?? 0 }
        func drop() { if let i = active()["id"].int { core.perform("training.workout.discard", ["id": i]) }; rest.skipRest() }
        let dayId = core.get("training.next")["day"]["id"].int ?? 0, program = core.get("training.next")["program_id"].int ?? 0
        /// Gli esercizi del giorno nella scheda, con le loro serie.
        func plan() -> [String] {
            let day = core.get("training.programs.get", ["id": program])["days"].array.first { $0["id"].int == dayId }
            return day?["exercises"].array.map { "\($0["exercise_id"].int ?? 0)×\($0["sets"].int ?? 0)" } ?? []
        }
        func start() async {
            drop(); core.perform("training.workout.start", ["program_day_id": dayId])
            nav.show(.todayDay); await wait(0.4); nav.show(.trainWorkout); await wait(1.2)
        }
        func firstDone(_ on: Bool = true) { if let s = active()["exercises"][0]["sets"][0]["id"].int { core.perform("training.set.update", ["id": s, "done": on]) } }
        func addOne() {
            let used = Set(active()["exercises"].array.compactMap { $0["exercise_id"].int })
            if let x = core.get("training.exercises.list").array.compactMap({ $0["id"].int }).first(where: { !used.contains($0) }) {
                core.perform("training.workout.add_exercises", ["workout_id": id(), "exercise_ids": [x], "sets": 2])
            }
        }
        func frame(_ s: String) -> CGRect? { elements().filter { $0.label == L10n.s(s) }.map { $0.node.accessibilityFrame() }.max { $0.maxY < $1.maxY } }
        core.taSet("settings", ["auto_rest": true]); core.refresh()

        // 1. La testata, larga e stretta: stesso ordine, «Termina» staccato.
        check("dati di prova: c'è una scheda attiva", dayId > 0 && !plan().isEmpty)
        for width in [1440.0, 1100] {
            main?.setContentSize(NSSize(width: width, height: 1000)); await start()
            let f = ["Timer", "Pausa", "Altro", "Scarta", "Termina"].compactMap(frame)
            let ordered = f.count == 5 && zip(f, f.dropFirst()).allSatisfy { $0.maxX <= $1.minX }
            check("testata a \(Int(width)): Timer, Pausa, Altro, Scarta, Termina", ordered)
            check("testata a \(Int(width)): «Termina» è staccato", ordered && f[4].minX - f[3].maxX > (f[3].minX - f[2].maxX) + 10)
            snap("seduta-testata-\(Int(width))")
        }
        main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(0.6)

        // 2. Il recupero: parte con la spunta, in pausa sta fermo, resta cambiando pagina.
        await start()
        if let s = elements().first(where: { $0.node.accessibilityRole() == .checkBox }) { _ = s.node.accessibilityPerformPress(); await wait(1) }
        check("recupero: parte quando si spunta una serie", rest.restEnd != nil && rest.remaining() > 0 && has("Salta"))
        await press("Metti in pausa il recupero"); let held = rest.remaining(); await wait(2.2)
        check("recupero in pausa: il tempo sta fermo", rest.restPaused == held && rest.remaining() == held && has("Recupero in pausa")); snap("seduta-recupero-pausa")
        nav.show(.trainHome); await wait(0.6); nav.show(.trainWorkout); await wait(1)
        check("recupero: cambiando pagina resta", rest.restPaused == held && has("Recupero in pausa"))
        await press("+15 s"); check("recupero: +15 s anche in pausa", rest.remaining() == held + 15)
        await press("Riprendi il recupero"); check("recupero: riprende da lì", rest.restPaused == nil && abs(rest.remaining() - held - 15) <= 2)
        await press("Salta"); check("recupero: «Salta» lo toglie", rest.restEnd == nil)
        await press("Avvia il recupero"); check("recupero: si avvia a mano", rest.remaining() > 0); rest.skipRest()

        // La miniatura apre la figura grande dell'esecuzione, e la richiude.
        let figure = elements().first { $0.label.hasPrefix(L10n.s("Mostra l’esecuzione")) }?.label ?? ""
        check("esecuzione: la miniatura è un pulsante con il nome dell'esercizio", figure.contains(", ")); await press(figure); await wait(0.8)
        check("esecuzione: si apre la figura grande", has("Chiudi")); snap("seduta-esecuzione")
        await press("Chiudi"); check("esecuzione: «Chiudi» la toglie", !has("Chiudi"))

        // 3. Zero serie fatte: si propone di scartare.
        await start(); await press("Termina")
        check("«Termina» senza serie fatte: propone di scartare", has("Nessuna serie fatta: non c’è niente da salvare.") && has("Scarta la seduta…") && !has("Termina e salva") && main?.attachedSheet == nil); snap("seduta-termina-vuota")
        await press("Annulla"); check("«Annulla» chiude il riquadro", u.layers.isEmpty)

        // 4. Seduta uguale alla scheda: nessuna domanda, e la sensazione non toccata non si salva.
        firstDone(); await wait(0.5); await press("Termina")
        check("uguale alla scheda: nessuna domanda", has("Termina e salva") && !has(TAFinish.question)); snap("seduta-termina")
        let same = id(); await press("Termina e salva"); await wait(0.8)
        check("salvata: arriva il riepilogo", active().isNull && has("Seduta salvata") && has("Condividi il riepilogo") && u.layers.isEmpty)
        check("Facile, Giusta, Dura: non toccata, non salvata", core.get("training.workout.get", ["id": same])["feel"].str.isEmpty)

        // 5. Un esercizio in più: senza risposta e con «No» la scheda non cambia, con «Sì» cambia e si annulla.
        let before = plan()
        for answer in ["", "No", "Sì"] {
            await start(); firstDone(); addOne(); await wait(0.6); await press("Termina")
            check("diversa dalla scheda (\(answer)): si chiede, con l'elenco", has(TAFinish.question) && has(L10n.isItalian ? "Aggiunto: " : "Added: ")); if answer.isEmpty { snap("seduta-termina-domanda") }
            if !answer.isEmpty { await press(answer) }
            await press("Termina e salva"); await wait(0.8)
            check("risposta «\(answer)»: la scheda è giusta", answer == "Sì" ? plan().count == before.count + 1 : plan() == before)
        }
        check("«Sì»: c'è «Annulla»", UndoCenter.shared.item != nil && has("Scheda aggiornata")); UndoCenter.shared.undo(core); await wait(0.6)
        check("«Annulla» rimette la scheda com'era", plan() == before)

        // 6. Il salvataggio non riesce: il riquadro resta aperto e dice perché.
        await start(); firstDone(); await wait(0.5); await press("Termina")
        TAFinish.broken = "Archivio occupato."
        await press("Termina e salva"); check("errore: il riquadro resta aperto e lo dice", u.layers.count == 1 && has("La seduta non è stata salvata")); snap("seduta-termina-errore")
        TAFinish.broken = nil; await press("Termina e salva"); await wait(0.8); check("errore: riprovando si salva", !has("La seduta non è stata salvata") && core.get("training.workout.active")["id"].int == nil)
        core.refresh(); await wait(0.8)

        // 7. Togliere un esercizio si annulla, con le sue serie.
        await start(); let all = active()["exercises"].array, sets = active()["sets_total"].int
        if all.count > 1 {
            UndoCenter.shared.remove(core, "training.workout.remove_exercise", ["workout_id": id(), "exercise_id": all[1]["exercise_id"].int ?? 0], name: L10n.s(all[1]["name"].str)); await wait(0.5)
            check("esercizio tolto dalla seduta", active()["exercises"].array.count == all.count - 1)
            UndoCenter.shared.undo(core); await wait(0.5)
            check("«Annulla» lo rimette con le sue serie", active()["exercises"].array.map { $0["exercise_id"].int } == all.map { $0["exercise_id"].int } && active()["sets_total"].int == sets)
        }

        // Il riquadro aperto segue il suo esercizio, anche se cambia posto da un'altra parte.
        await start(); let l = active()["exercises"].array
        if l.count > 1 {
            func shown(_ x: J) -> Bool { elements().contains { $0.label.hasPrefix(L10n.s(x["name"].str)) && $0.label.hasSuffix(L10n.kind(x["muscle"].str)) && $0.label != L10n.s(x["name"].str) } }
            await press("\(L10n.s("Mostra l’esecuzione")), \(L10n.s(l[0]["name"].str))"); await wait(0.6); let first = shown(l[0])
            core.perform("training.workout.reorder_exercises", ["workout_id": id(), "exercise_ids": (Array(l[1...]) + [l[0]]).compactMap { $0["exercise_id"].int }]); await wait(0.8)
            check("il riquadro segue il suo esercizio quando cambia posto", first && active()["exercises"][0]["exercise_id"].int == l[1]["exercise_id"].int && shown(l[0]) && !shown(l[1]))
        }

        // 8. Un valore solo per recupero e bilanciere, da qualunque schermata si scriva.
        core.put("training.rest_s", "150"); core.refresh(); check("recupero di base: dalle Impostazioni alla seduta", TASettings.load(core).restDefault == 150)
        var s = TASettings.load(core); s.restDefault = 75; s.barKg = 15; s.save(core)
        check("recupero e bilanciere: dalla seduta alle Impostazioni", core.setting("training.rest_s") == "75" && Double(core.setting("training.bar_kg")) == 15)
        drop(); await wait(0.5)
    }
}
#endif
#endif
