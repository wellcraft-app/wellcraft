#if os(macOS)
#if DEBUG
import SwiftUI

/// Pareri di altri modelli, con l'IA finta.
extension MacDeskCheck {
    private static var ai: Assistant { .shared }
    private static func how(_ s: String) { try? FileManager.default.removeItem(at: journal); setenv("IA_FINTA", s, 1); setenv("IA_FINTA_LOG", journal.path, 1) }
    private static var pair: AssistantPair? { ai.chat.messages.last { $0.pair != nil }?.pair }
    private static var turns: [J] { logged.filter { $0["prompt"].string != nil } }

    /// Due modelli: chi risponde e uno solo a dare un parere.
    private static func two(_ k: AssistantKind = .chatgpt) { for p in ai.options { ai.advise(p, false) }; ai.advise(AssistantModels.remembered(k), true) }

    static func both() async {
        allow(["training", "nutrition", "health", "mind"]); how("due"); ai.shown = true; Assistant.finalAlways = false; Assistant.preferredAdvisers = []
        nav.show(.trainHome); await ai.look(); await wait(1); ai.use(.claude); ai.fresh(); ai.choose(AssistantModels.remembered(.claude)); await wait()
        check("pareri: si offre dove si parla di allenamento e pasti", has("Chiedi un parere anche a…"))
        if !has("Chiedi un parere anche a…") { print("   canBoth \(ai.canBoth) pronti \(ai.ready.count); vicino: " + elements().filter { $0.label.contains("parere") || $0.label.contains("Impegno") || $0.label.contains("risponde") || $0.value.contains("Sonnet") || $0.value == "Nessuno" }.map { "«\($0.label)» = «\($0.value)»" }.joined(separator: ", ")) }
        for v in [MacView.healthOverview, .mindHome] { nav.show(v); await wait(1); check("pareri: non in \(v.area.title)", !has("Chiedi un parere anche a…") && !ai.asksBoth) }
        nav.show(.trainHome); await wait(1)

        // Prima una domanda normale: la sua conversazione dentro Claude deve restare.
        core.perform("notes.save", ["text": "panca 3 serie da 8 con 70 kg", "area": "training", "at": "\(core.today)T18:40:00", "device": "Mac"])   // le note di prima possono essere già riordinate
        ai.send("Domanda di prima"); await idle(); let session = ai.chat.known["claude"]?.session, own = ai.chat.id.uuidString
        let was = (sessions, openNotes, core.get("nutrition.diary.day", ["date": core.today])["entries"].array.count)
        two(); await wait(); check("pareri: si vede a chi e quante richieste partono", ai.asksBoth && ai.pair.map(\.kind) == [.claude, .chatgpt] && has("Partono 2 richieste")); snap("chat-pareri-scelta")
        how("due"); ai.send("Come va la panca?"); _ = await until { pair?.sides.count == 2 }; await idle()
        check("pareri: due risposte alla stessa domanda", pair?.sides.map(\.by.kind) == [.claude, .chatgpt] && pair?.sides.allSatisfy(\.good) == true && turns.filter { $0["prompt"].str.contains("Come va la panca?") }.count == 2)
        check("pareri: tutti ricevono la conversazione", turns.count == 2 && turns.allSatisfy { $0["prompt"].str.contains("Domanda di prima") })
        check("pareri: nessuno sa degli altri", !turns.contains { $0["prompt"].str.contains("Risposta A (ha letto") })
        // Gli strumenti dati a ciascuno, non le istruzioni: quelle possono nominarne altri.
        let lists = logged.flatMap { l -> [String] in let a = l["argv"].array.map(\.str); return a.indices.filter { a[$0].contains("enabled_tools=") || ($0 > 0 && a[$0 - 1] == "--allowedTools") }.map { a[$0] } }
        let offered = lists.joined(separator: "\n"); check("pareri: ognuno ha il suo elenco di strumenti", lists.filter { !$0.isEmpty }.count == 2)
        check("pareri: leggono e basta", !offered.isEmpty && !offered.contains(AssistantSetup.propose) && AssistantPage.tools(AIPermits(core: core)).filter { AssistantPage.op($0) != .read }.allSatisfy { !offered.contains($0) })
        check("pareri: niente Salute, Diario, note e riepilogo", !["mind_", "health_", "sleep_", "today_day", "notes_list", "context_", "nutrition_steps_", "nutrition_energy"].contains(where: offered.contains))
        check("pareri: si vedono con il loro nome", pair?.sides.allSatisfy { has("Risposta di \($0.by.label)") } == true && has("Metti a confronto") && has("Scrivi la risposta finale")); snap("chat-pareri")
        ai.setWidth(640, keep: false); await wait(); snap("chat-pareri-larga"); ai.setWidth(420, keep: false)
        await wait(1.5)
        let purged = logged.compactMap { $0["purge"].array.first?.string }
        check("pareri: si toglie la copia del turno, non quella della conversazione", !purged.isEmpty && !purged.contains { $0.contains(own) } && ai.chat.known["claude"]?.session == session)

        how("confronto"); await press("Metti a confronto"); await idle()
        check("entrambi: il confronto arriva", pair?.compared?.failed == nil && pair?.compared?.text.isEmpty == false && turns.count == 1 && turns[0]["prompt"].str.contains("Risposta di Claude")); snap("chat-entrambi-confronto")
        await press("Continua con ChatGPT"); check("entrambi: si continua con uno", pair?.kept == .chatgpt && ai.chat.pick.kind == .chatgpt && !ai.asksBoth)
        how("due"); ai.send("E lo squat?"); await idle()
        check("entrambi: chi continua conosce la sua risposta, non l'altra", turns.count == 1 && turns[0]["prompt"].str.contains("[ChatGPT") && !turns[0]["prompt"].str.contains("[Claude"))

        // Un'area chiusa dopo le due risposte: il confronto non le rimanda.
        nav.show(.nutHome); await wait(1); ai.fresh(); two(); Assistant.finalAlways = false; how("due"); ai.send("Come vanno pasti e panca?"); _ = await until { pair?.sides.count == 2 }; await idle()
        let good = pair?.sides.allSatisfy(\.good) == true; allow(["nutrition"]); await ai.look(); how("confronto"); await press("Metti a confronto"); await wait(1)
        check("entrambi: con Allenamento chiuso il confronto non parte e lo dice", good && turns.isEmpty && pair?.compared == nil && ai.chat.messages.last?.author == .line && ai.chat.messages.last?.text.contains("Allenamento") == true)
        await press("Scrivi la risposta finale"); await wait(1); check("pareri: nemmeno la risposta finale", good && turns.isEmpty && !ai.running && pair?.decided == nil && ai.chat.messages.last?.text.contains("risposta finale non parte") == true)
        allow(["training", "nutrition", "health", "mind"]); await ai.look(); await press("Metti a confronto"); await idle()
        check("entrambi: riaperto, il confronto arriva", pair?.compared?.text.isEmpty == false); let mixed = ai.chat; ai.fresh(); ai.remove(mixed); nav.show(.trainHome); await wait(1)

        ai.fresh(); ai.choose(AssistantModels.remembered(.claude)); two(); Assistant.finalAlways = true; how("mezza"); ai.send("Una sola risponde"); await idle()
        check("entrambi: se uno non riesce resta l'altro", pair?.sides.filter(\.good).map(\.by.kind) == [.claude] && pair?.sides.last?.failed != nil && !has("Metti a confronto") && !has("Scrivi la risposta finale") && pair?.decided == nil && ai.trouble == nil); snap("chat-entrambi-uno-solo")
        how("limite"); ai.send("Nessuna risponde"); await idle()
        check("entrambi: se non riesce nessuno lo dicono tutti e due", pair?.sides.allSatisfy { $0.failed != nil } == true && !ai.running)
        how("lenta"); ai.send("Ferma"); _ = await until { pair?.sides.allSatisfy { !$0.text.isEmpty } == true }; snap("chat-entrambi-mentre"); ai.stop(); await idle()
        check("entrambi: «Ferma» le ferma tutte e due", pair?.sides.allSatisfy { !$0.running && $0.failed != nil } == true && !ai.running)
        Assistant.finalAlways = false; how("ostile"); ai.send("Prova a scrivere"); await idle(); Assistant.finalAlways = true   // la risposta finale invece può proporre una scheda
        check("entrambi: chi prova a scrivere non scrive e non apre schede", card == nil && !ai.running)
        check("entrambi: l'archivio è rimasto com'era", was == (sessions, openNotes, core.get("nutrition.diary.day", ["date": core.today])["entries"].array.count))

        // La risposta finale: la scrive chi risponde, senza sapere di chi sono le altre, e solo lei può proporre modifiche.
        nav.show(.todayDay); await wait(1); ai.fresh(); ai.choose(AssistantModels.remembered(.claude)); two(); await wait()
        check("finale: si vede quante richieste partono", has("Partono 3 richieste"))
        how("normale"); ai.send("Riordina le mie note, sentite tutti"); _ = await until(30) { card != nil }; await wait()
        let last = turns.last?["prompt"].str ?? ""
        check("finale: legge le risposte senza nomi", turns.count == 3 && last.contains("Risposta A (ha letto") && last.contains("Risposta B (ha letto") && !last.contains("[Claude") && !last.contains("[ChatGPT") && last.contains("Riordina le mie note"))
        check("finale: una scheda sola, della risposta finale", ai.chat.messages.filter { $0.card != nil }.count == 1 && ai.chat.messages.last { $0.card != nil }?.by?.kind == .claude && pair?.decided == false && (sessions, openNotes) == (was.0, was.1)); snap("chat-pareri-scheda")
        ai.current.confirm(); await idle(); check("finale: «Conferma» scrive una volta", sessions == was.0 + 1 && pair?.decided == true)
        if let id = ai.chat.messages.last(where: { $0.card != nil })?.id { ai.current.undo(id); await wait() }
        check("finale: «Annulla» rimette tutto", sessions == was.0 && openNotes == was.1)
        check("finale: le risposte di partenza si richiudono e si riaprono", has("2 risposte di partenza") && !has("Continua con ChatGPT")); await press("2 risposte di partenza", exact: false); check("finale: riaperte", pair?.sides.allSatisfy { has("Risposta di \($0.by.label)") } == true); snap("chat-pareri-riaperte")
        ai.asksBoth = false; ai.choose(AssistantModels.remembered(.chatgpt)); how("due"); ai.send("E adesso?"); await idle()
        check("finale: chi arriva dopo riceve quella, non i pareri", turns.count == 1 && turns[0]["prompt"].str.contains("sentite tutti") && !turns[0]["prompt"].str.contains("nessuna risposta") && !turns[0]["prompt"].str.contains("[Claude"))
        // Tre pareri, anche dello stesso programma: quattro risposte più quella finale, al massimo tre programmi insieme.
        ai.fresh(); ai.choose(AssistantModels.remembered(.claude)); for p in ai.options { ai.advise(p, false) }
        for p in ai.options.prefix(4) { ai.advise(p, true) }
        check("tre pareri: non di più, e anche dello stesso programma", ai.advisers.count == 3 && Set(ai.pair.map(\.label)).count == 4 && Set(ai.pair.map(\.kind)).count < 4)
        how("lenta"); ai.send("Che ne pensate?"); _ = await until { pair != nil }
        check("tre pareri: il quarto aspetta e si vede", pair?.sides.filter { $0.queued == true }.count == 1 && has("In fila…")); snap("chat-tre-pareri"); await idle()
        check("tre pareri: quattro risposte e quella finale", pair?.sides.filter(\.good).count == 4 && pair?.decided == true && turns.count == 5 && Set(pair?.sides.map(\.id) ?? []) == ["A", "B", "C", "D"])
        how("lenta"); ai.send("Fermatevi"); _ = await until { pair?.sides.contains { !$0.text.isEmpty } == true }; ai.stop(); await idle()
        check("tre pareri: «Ferma» ferma anche chi è in fila, e niente risposta finale", pair?.sides.allSatisfy { !$0.running && $0.failed != nil } == true && pair?.decided == nil && turns.count == 3 && !ai.running)
        // Mentre il quarto aspetta si chiude un'area: la sua richiesta, già scritta, non parte.
        Assistant.finalAlways = false; how("lenta"); ai.send("Chi è in fila?"); _ = await until { pair?.sides.contains { !$0.text.isEmpty } == true }
        allow(["training", "nutrition", "health"]); await idle()
        check("tre pareri: chiusa un'area, chi è in fila non parte e si dice", turns.count == 3 && pair?.sides.filter { $0.failed?.isEmpty == false && $0.text.isEmpty && $0.queued == nil }.count == 1 && pair?.sides.filter(\.good).count == 3 && !ai.running)
        allow(["training", "nutrition", "health", "mind"]); Assistant.finalAlways = true; await ai.look(); await wait()
        // Lo stesso con la risposta finale: chi si chiude da sé la fa partire, e ne parte una sola.
        how("lenta"); ai.send("Chi è in fila, e poi?"); _ = await until { pair?.sides.contains { !$0.text.isEmpty } == true }
        allow(["training", "nutrition", "health"]); await idle()
        check("tre pareri: chiuso da sé chi è in fila, la risposta finale parte una volta sola (\(turns.count))", turns.count == 4 && pair?.decided == true && pair?.sides.filter(\.good).count == 3 && !ai.running)
        allow(["training", "nutrition", "health", "mind"]); await ai.look(); await wait()

        // Dalla pagina generale: una risposta nata dal Diario e l'allegato di allora non arrivano all'altro programma.
        nav.show(.todayDay); await wait(1); ai.fresh(); ai.choose(AssistantModels.remembered(.claude)); Assistant.finalAlways = false; ai.asksBoth = false; await wait()
        let old = FileManager.default.temporaryDirectory.appendingPathComponent("allegato-di-prima.csv"); try? Data("Panca;3".utf8).write(to: old); defer { try? FileManager.default.removeItem(at: old) }
        ai.current.attach([old]); await wait(); how("segreto"); ai.send("Rileggi l'ultima voce"); await idle()
        check("entrambi: la risposta di prima viene dal Diario", ai.chat.messages.contains { $0.text.contains("DIARIO-RISERVATO-741") } && ai.chat.messages.contains { $0.work?.steps.contains { $0.tool == "mind_entries_list" } == true })
        two(); await wait()
        check("pareri: dopo il Diario lo dice prima di inviare", has("chi dà un parere riceve solo la domanda") && has("Passa anche questa conversazione")); snap("chat-pareri-solo-domanda")
        how("due"); ai.send("Un parere su altro"); await idle()
        func got(_ s: String) -> [J] { turns.filter { $0["prompt"].str.contains(s) } }
        check("pareri: il Diario non arriva a chi dà un parere", turns.count == 2 && got("RISERVATO").count == 1 && pair?.alone == true && has("ha ricevuto solo la domanda"))
        await press("Passa anche questa conversazione"); check("pareri: si può passare", ai.current.whole && has("Questa volta")); how("due"); ai.send("Adesso con tutto"); await idle()
        check("pareri: passata quella volta, e solo quella", got("RISERVATO").count == 2 && pair?.alone == nil && !ai.current.whole)
        allow(["training"]); await ai.look(); await wait()
        how("due"); ai.send("Come va la panca adesso?"); await idle()
        check("entrambi: il Diario letto prima non arriva a nessuno dei due", turns.count == 2 && !turns.contains { $0["prompt"].str.contains("RISERVATO") || $0["prompt"].str.contains("Rileggi") })
        check("entrambi: l'allegato di prima non riparte", !logged.contains { !$0["files"].array.isEmpty } && !turns.contains { $0["prompt"].str.contains("allegato-di-prima") })
        check("entrambi: le letture del sonno restano fuori", ["sleep_list", "mind_entries_list", "health_agenda", "today_day", "notes_list"].allSatisfy(AssistantCompare.shut) && !AssistantCompare.shut("training_next"))
        nav.show(.trainHome); await wait(1)
        allow(["training"]); await ai.look(); UserDefaults.standard.set(false, forKey: "assistant.checked.\(ai.kind == .claude ? "chatgpt" : "claude")"); await ai.look(); await wait()
        check("pareri: con un programma solo restano gli altri suoi modelli", ai.canBoth == (AssistantModels.list(ai.kind ?? .claude).count > 1) && ai.options.allSatisfy { $0.kind == ai.chat.pick.kind })
        AssistantKind.allCases.forEach { UserDefaults.standard.set(true, forKey: "assistant.checked.\($0.rawValue)") }; await ai.look()
        ai.asksBoth = false; UserDefaults.standard.removeObject(forKey: "assistant.final.asked"); UserDefaults.standard.removeObject(forKey: "assistant.opinions")
        let left = ai.chat; ai.fresh(); ai.remove(left); allow(["training", "nutrition", "health", "mind"]); await wait()
    }
}
#endif
#endif
