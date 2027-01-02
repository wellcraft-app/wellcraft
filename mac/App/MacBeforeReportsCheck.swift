#if DEBUG && os(macOS)
import SwiftUI
import PDFKit

/// Ciò che va chiuso prima dei referti veri: conferma dell'IA completa, riepilogo senza la nota esclusa, bozze e conversazioni. Tutto inventato.
extension MacDeskCheck {
    static func beforeReports() async {
        cards()
        summary()
        #if WC_REFERTI
        birthDates()
        #endif
        conversations()
        goals()
        await robust()
        await drafts()
    }

    // MARK: La scheda da confermare dice ogni campo

    /// Le colonne che non si dicono, e perché.
    private static let unsaid: Set<String> = ["id", "gid", "hlc", "origin", // chi è la riga
        "created_at", "created", "updated_at", "updated", "sorted_at", "done_at", "tidied_at", "applied_at", "received_at", // i momenti che segna il nucleo
        "device", "written_by", "review", "tidied_by", // chi ha scritto
        "position", "sort"] // l'ordine: si vede da quello delle righe, e quando cambia da solo ha la sua riga
    /// Tabelle che nessuno strumento di scrittura dell'IA tocca, o che accompagnano una voce già mostrata.
    private static func skipped(_ t: String) -> Bool {
        t.hasPrefix("_") || t.hasPrefix("sqlite_") || t.hasPrefix("pro_") || t.hasPrefix("consent") || t.hasSuffix("_erasures") || t.hasSuffix("_events") || t.hasSuffix("_heads")
            || ["mcp_log", "ai_changes", "access_log", "migrations", "catalog_adopted", "trash", "health_trash", "doc_queue", "privacy_choices", "plan_validations", "shares", "diary_rewrites", "today_state", "training_state"].contains(t)
    }
    private struct Column { let name: String, type: String }
    private static func tables() -> [(String, [Column])] {
        // Con il programma di sistema: l'app non apre l'archivio da sé, nemmeno nelle prove.
        func ask(_ q: String) -> [[String]] {
            let p = Process(), o = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
            p.arguments = ["-readonly", "-separator", "\t", core.openedPath, q]
            p.standardOutput = o
            guard (try? p.run()) != nil else { return [] }
            let d = o.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return String(decoding: d, as: UTF8.self).split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        }
        return ask("SELECT name FROM sqlite_master WHERE type='table' ORDER BY name").map(\.[0]).filter { !skipped($0) }.map { t in
            (t, ask("PRAGMA table_info(\"\(t)\")").map { Column(name: $0[1], type: $0[2]) })
        }
    }
    /// Un valore plausibile per la colonna; `other` ne dà uno diverso.
    private static func value(_ t: String, _ c: Column, other: Bool) -> Any {
        switch (t, c.name) {
        case ("nutri_prefs", "key"): return other ? "fasting" : "water_goal_ml"
        case ("nutri_prefs", "value"): return other ? "2100" : "1900"
        case (_, "area"): return other ? "nutrition" : "training"
        case (_, "items") where t == "saved_meals": return other ? "[{\"food_id\":1,\"grams\":70}]" : "[{\"food_id\":1,\"grams\":50}]"
        case (_, "items"), (_, "equipment") where t == "gyms": return other ? "[\"uno\",\"due\"]" : "[\"uno\"]"
        case (_, "kind") where t == "workouts": return other ? "run" : "strength"
        case (_, "status"): return other ? "planned" : "eaten"
        case (_, "place") where t.hasPrefix("pantry"): return other ? "freezer" : "fridge"
        default: break
        }
        if c.type == "INTEGER" { return ["weekday", "stress", "energy", "mood", "sleep", "mental_load"].contains(c.name) ? (other ? 4 : 3) : flags.contains(c.name) ? (other ? 0 : 1) : (other ? 47 : 46) }
        if c.type == "REAL" { return other ? 47.0 : 46.0 }
        if c.name == "time" { return other ? "08:20" : "07:15" }
        if c.name.hasSuffix("_at") || c.name == "at" { return other ? "2026-11-04T08:20:00" : "2026-11-03T07:15:00" }
        if ["date", "due", "expires", "date_from", "start_date", "ended_on", "valid_from", "valid_to", "review_by", "for_date", "prepared_on", "storage_since"].contains(c.name) { return other ? "2026-11-04" : "2026-11-03" }
        return "inventato " + c.name + (other ? " due" : " uno")
    }
    private static let flags: Set<String> = ["active", "planned", "done", "custom", "favorite", "estimated", "enabled", "visible", "completed", "unilateral", "per_side", "in_library", "deload", "available", "accepted", "corrected", "share_diary", "confirmed", "remind", "remind_name", "weight_own", "fat_own"]

    private static func change(_ t: String, _ op: String, _ row: [String: Any]?, _ before: [String: Any]?) -> [String: Any] {
        ["table": t, "op": op, "row_id": 9001, "row": row ?? NSNull(), "before": before ?? NSNull(), "name": NSNull(), "was": NSNull(), "kcal": NSNull(), "about": NSNull(), "program_id": NSNull()]
    }
    private static func said(_ l: [[String: Any]]) -> String {
        AssistantChanges.rows(l.map { J($0) }).map { [$0.title, $0.sub, $0.old ?? "", $0.about ?? "", $0.kind?.rawValue ?? ""].joined(separator: "¦") }.joined(separator: "\n")
    }
    /// Le voci che nella scheda stanno dentro un'altra.
    private static let inside = [("programs", "program_days", "program_id"), ("program_days", "program_exercises", "day_id"), ("program_days", "program_targets", "day_id"), ("workouts", "workout_sets", "workout_id"),
                                 ("recipes", "recipe_items", "recipe_id"), ("pantry_items", "pantry_moves", "item_id"), ("appointments", "visit_prep", "appointment_id"), ("foods", "food_units", "food_id")]

    private static func cards() {
        let all = tables(); check("conferma: le tabelle si leggono", all.count > 40)
        func sample(_ t: String, _ cols: [Column]) -> [String: Any] { Dictionary(uniqueKeysWithValues: cols.map { ($0.name, value(t, $0, other: false)) }) }
        var silent: [String] = [], mute: [String] = []
        for (t, cols) in all {
            let row = sample(t, cols)
            for c in cols where !unsaid.contains(c.name) {
                var other = row; other[c.name] = value(t, c, other: true)
                for op in ["insert", "delete"] {
                    let a = said([change(t, op, op == "insert" ? row : nil, op == "delete" ? row : nil)]), b = said([change(t, op, op == "insert" ? other : nil, op == "delete" ? other : nil)])
                    if a == b { silent.append("\(op) \(t).\(c.name)") }
                }
                // Cambia solo questo: si dice com'era e com'è.
                let up = said([change(t, "update", other, row)]), back = said([change(t, "update", row, other)])
                if up.isEmpty || up == back { mute.append("\(t).\(c.name)") }
            }
        }
        if !silent.isEmpty { print("   non detti: \(silent.joined(separator: ", "))") }
        if !mute.isEmpty { print("   cambiano senza dirlo: \(mute.joined(separator: ", "))") }
        check("conferma: ogni campo inserito o eliminato si legge", silent.isEmpty)
        check("conferma: ogni campo cambiato si legge, prima e dopo", mute.isEmpty)

        var hidden: [String] = []
        for (up, down, key) in inside {
            guard let p = all.first(where: { $0.0 == up }), let d = all.first(where: { $0.0 == down }) else { hidden.append("manca \(down)"); continue }
            let parent = sample(up, p.1); var row = sample(down, d.1); row[key] = 9001
            // Eliminata la voce, si dicono lei e quante ne porta via, non i campi di ognuna.
            for op in ["insert"] {
                func pair(_ r: [String: Any]) -> String { said([change(up, op, op == "insert" ? parent : nil, op == "delete" ? parent : nil), change(down, op, op == "insert" ? r : nil, op == "delete" ? r : nil)]) }
                for c in d.1 where !unsaid.contains(c.name) && c.name != key { var o = row; o[c.name] = value(down, c, other: true); if pair(row) == pair(o) { hidden.append("\(op) \(down).\(c.name)") } }
            }
        }
        if !hidden.isEmpty { print("   dentro un'altra voce, non detti: \(hidden.joined(separator: ", "))") }
        check("conferma: anche ciò che sta dentro una voce nuova o eliminata", hidden.isEmpty)
        // Il caso trovato: battito e livello di un'attività.
        let run = said([change("workouts", "insert", ["id": 9001, "name": "Bici inventata", "kind": "cardio", "started_at": "2026-11-03T07:15:00", "duration_s": 1800, "avg_bpm": 141, "level": 7, "status": "done"], nil)])
        check("conferma: battito e livello dell'attività", run.contains("141") && run.contains("7"))
    }

    // MARK: Il riepilogo da condividere

    private static func summary() {
        let d = J(["title": "Documento inventato", "kind": "Referto", "date": "2026-11-03", "facility": "Centro inventato", "tags": "", "note": "NOTA-RISERVATA-318"])
        let u = HealthPDF.render(HealthDocumentSummaryPage(document: d), name: "prova-riepilogo.pdf"), text = u.flatMap { PDFDocument(url: $0)?.string } ?? ""
        check("riepilogo: si legge il titolo", text.contains("Documento inventato"))
        check("riepilogo: la nota esclusa non c'è", !text.contains("318"))
    }

    // MARK: La data di nascita non è quella del referto

    #if WC_REFERTI
    private static func birthDates() {
        for s in ["Date of birth: 23/04/1985", "Data nascita: 23/04/1985", "Data di nascita 23/04/1985", "Data di nascita: 23/04/1985", "Nato il 23/04/1985", "DATA NASC. 23/04/1985", "Birth date: 23/04/1985", "Data nascita\n23/04/1985"] {
            check("nascita: «\(s.replacingOccurrences(of: "\n", with: " / "))» non è la data del referto", DocDate.find("Paziente Inventato\n\(s)\nGlucosio 90 mg/dL") == nil)
        }
        // L'etichetta spezzata: la riga prima dice che la data è di nascita.
        for s in ["Birth\nDate: 23/04/1985", "Date of birth\nDate: 23/04/1985", "Birth\n\nDate: 23/04/1985", "Data di\nnascita\nData: 23/04/1985", "Nascita\nData 23/04/1985", "Nata a Roma il\nData: 23/04/1985", "Data di\nnascita: 23/04/1985", "Date of\nbirth 23/04/1985"] {
            check("nascita su due righe: «\(s.replacingOccurrences(of: "\n", with: " / "))»", DocDate.find("Paziente Inventato\n\(s)\nGlucosio 90 mg/dL") == nil)
        }
        for s in ["Data di nascita 23/04/1985\nData: 03/11/2026", "Data di nascita\n23/04/1985\nData: 03/11/2026", "Nato il 23/04/1985 a Roma\nData: 03/11/2026", "Data di nascita\nData del referto: 03/11/2026"] {
            check("nascita sopra, referto sotto: «\(s.replacingOccurrences(of: "\n", with: " / "))»", DocDate.find(s) == "2026-11-03")
        }
        check("nascita: accanto, vale quella del referto", DocDate.find("Date of birth: 23/04/1985  Date: 03/11/2026") == "2026-11-03" && DocDate.find("Data di nascita 23/04/1985\nData 03/11/2026") == "2026-11-03")
        for s in ["Data: 03/11/2026", "Data 03/11/2026", "Data del referto: 03/11/2026", "Prelievo del 03/11/2026", "Data prelievo 03/11/2026", "Date: 03/11/2026"] { check("data: «\(s)»", DocDate.find(s) == "2026-11-03") }
    }
    #endif

    // MARK: Gli obiettivi arrivati durante uno scambio

    /// Uno scambio scrive nell'archivio senza che la memoria dell'app lo sappia ancora: chi cambia solo «Cosa vedere» non riporta i numeri di prima.
    private static func goals() {
        let day = core.today
        // Come la sincronizzazione vera: legge e scrive fuori da `CoreStore`, che non se ne accorge e tiene in memoria i numeri di prima.
        func now() -> J { (try? SyncBridge.call("nutrition.goals.get", ["date": day]).get()) ?? J(nil) }
        let kept = now()
        core.perform("nutrition.goals.set", ["date_from": day, "kcal": 2000, "protein": 100, "carbs": 250, "fat": 65, "visible": "kcal,macros"])
        let g = core.get("nutrition.goals.get", ["date": day]) // da qui in poi è in memoria
        let base = NutGoalDraft(kcal: g["kcal"].double ?? 0, protein: g["protein"].double ?? 0, carbs: g["carbs"].double ?? 0, fat: g["fat"].double ?? 0, vis: NutVisibility(g))
        _ = SyncBridge.call("nutrition.goals.set", ["date_from": day, "kcal": 2345, "protein": 151, "carbs": 260, "fat": 77, "visible": "kcal,macros,bars", "written_by": "Claude"])
        check("obiettivi: durante lo scambio la pagina legge ancora quelli di prima", core.get("nutrition.goals.get", ["date": day])["kcal"].double == 2000 && now()["kcal"].double == 2345)
        var mine = base; mine.vis.weight = true
        check("obiettivi: la scelta si scrive", (try? mine.write(core, from: base)) == true)
        let after = now()
        check("obiettivi: cambiare che cosa si vede non riporta i numeri di prima", after["kcal"].double == 2345 && after["protein"].double == 151 && after["fat"].double == 77 && after["written_by"].str == "Claude")
        check("obiettivi: e nemmeno le altre scelte arrivate intanto", Set(after["visible"].str.split(separator: ",").map(String.init)) == ["kcal", "macros", "weight", "bars"])
        // Lo stesso per un numero: toccate solo le calorie, gli altri tre restano quelli arrivati.
        core.perform("nutrition.goals.set", ["date_from": day, "kcal": 2000, "protein": 100, "carbs": 250, "fat": 65, "visible": "kcal,macros"])
        _ = core.get("nutrition.goals.get", ["date": day])
        _ = SyncBridge.call("nutrition.goals.set", ["date_from": day, "kcal": 2345, "protein": 151, "carbs": 260, "fat": 77, "visible": "kcal,macros,bars"])
        check("obiettivi: anche qui la pagina legge ancora quelli di prima", core.get("nutrition.goals.get", ["date": day])["protein"].double == 100)
        var less = base; less.kcal = 1900
        check("obiettivi: le calorie cambiate si scrivono", (try? less.write(core, from: base)) == true)
        let end = now()
        check("obiettivi: cambiate solo le calorie, gli altri tre restano quelli arrivati", end["kcal"].double == 1900 && end["protein"].double == 151 && end["carbs"].double == 260 && end["fat"].double == 77 && end["visible"].str == "kcal,macros,bars")
        if !kept.isNull { core.perform("nutrition.goals.set", ["date_from": day, "kcal": kept["kcal"].double ?? 0, "protein": kept["protein"].double ?? 0, "carbs": kept["carbs"].double ?? 0, "fat": kept["fat"].double ?? 0, "visible": kept["visible"].str]) }
    }

    // MARK: Una conversazione che non si legge

    private static func conversations() {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("conversazioni-\(UUID().uuidString)", isDirectory: true); defer { try? fm.removeItem(at: root) }
        // Le aree entrate rileggendo un'altra conversazione restano segnate anche dopo il riavvio: chi rilegge questa deve poterle leggere.
        var far = AssistantChat(page: .training, pick: AssistantModels.remembered(.claude)); far.messages = [AssistantMessage(author: .person, text: "inventato")]; far.carried = ["health", "mind"]
        AssistantStore.save(far, root); let back = AssistantStore.load(root).first { $0.id == far.id }
        check("conversazione riaperta: le aree già entrate restano segnate", back?.carried == ["health", "mind"])
        if let back { AssistantStore.save(back, root) }
        check("conversazione riaperta e salvata di nuovo: restano ancora", AssistantStore.load(root).first { $0.id == far.id }?.carried == ["health", "mind"])
        try? AssistantStore.remove(far.id, root)
        let id = UUID(), lost = UUID()
        for i in [id, lost] { let f = AssistantFile.folder(root.appendingPathComponent(i.uuidString)); try? fm.createDirectory(at: f, withIntermediateDirectories: true); try? Data("inventato".utf8).write(to: f.appendingPathComponent("allegato.csv")) }
        try? Data("{ rovinata".utf8).write(to: root.appendingPathComponent(id.uuidString + ".json"))
        AssistantStore.tidy(root, AssistantStore.load(root))
        check("conversazione rovinata: i suoi allegati restano", fm.fileExists(atPath: AssistantFile.folder(root.appendingPathComponent(id.uuidString)).appendingPathComponent("allegato.csv").path))
        check("conversazione che non c'è più: la cartella va via", !fm.fileExists(atPath: root.appendingPathComponent(lost.uuidString).path))
        // Il messaggio con l'allegato non si riesce a scrivere: al riavvio l'allegato è tutto ciò che resta, e non si toglie.
        var c = AssistantChat(page: .training, pick: AssistantModels.remembered(.claude)); c.messages = [AssistantMessage(author: .person, text: "prima")]
        AssistantStore.save(c, root)
        let talk = root.appendingPathComponent(c.id.uuidString), u = fm.temporaryDirectory.appendingPathComponent("non-salvato.csv"); try? Data("inventato".utf8).write(to: u); defer { try? fm.removeItem(at: u) }
        guard let f = try? AssistantFile.take(u, talk, named: nil) else { return check("conversazione non salvata: premessa", false) }
        let kept = AssistantFile.folder(talk).appendingPathComponent(f.stored)
        c.messages.append(AssistantMessage(author: .person, text: "dopo", files: [f]))
        // La cartella del documento si crea prima di scrivere: qui si rende fissa la sola radice.
        try? fm.setAttributes([.immutable: true], ofItemAtPath: root.path); AssistantStore.save(c, root); try? fm.setAttributes([.immutable: false], ofItemAtPath: root.path)
        let stale = AssistantStore.load(root).first { $0.id == c.id }?.messages.count == 1
        AssistantStore.tidy(root, AssistantStore.load(root))
        check("conversazione non salvata: l'allegato resta", stale && fm.fileExists(atPath: kept.path))
        AssistantStore.save(c, root); AssistantStore.tidy(root, AssistantStore.load(root)); check("conversazione salvata: l'allegato resta", fm.fileExists(atPath: kept.path))
        c.messages.removeLast(); AssistantStore.save(c, root); AssistantStore.tidy(root, AssistantStore.load(root)); check("conversazione salvata: un allegato mai mandato va via", !fm.fileExists(atPath: kept.path))
        // Due copie dello stesso file, come dopo un ripristino: non si chiude, e vale la più recente.
        let json = root.appendingPathComponent(c.id.uuidString + ".json"), copy = root.appendingPathComponent(c.id.uuidString + " copia.json")
        try? fm.copyItem(at: json, to: copy); c.messages.append(AssistantMessage(author: .person, text: "più recente")); c.updated = Date().addingTimeInterval(60); AssistantStore.save(c, root)
        // Un allegato che nomina solo la copia più vecchia.
        let only = fm.temporaryDirectory.appendingPathComponent("solo-nella-vecchia.csv"); try? Data("inventato".utf8).write(to: only); defer { try? fm.removeItem(at: only) }
        guard let g = try? AssistantFile.take(only, talk, named: nil) else { return check("conversazione in due copie: premessa", false) }
        var old = c; old.messages[old.messages.count - 1].files = [g]; old.updated = c.updated.addingTimeInterval(-120); try? JSONEncoder().encode(old).write(to: copy)
        let all = AssistantStore.load(root); AssistantStore.tidy(root, all)
        check("conversazione in due copie: l'allegato della più vecchia resta", all.first { $0.id == c.id }?.messages.last?.files == nil && fm.fileExists(atPath: AssistantFile.folder(talk).appendingPathComponent(g.stored).path))
        check("conversazione in due copie: se ne vede una, la più recente", all.filter { $0.id == c.id }.map(\.messages.count) == [2])
        try? AssistantStore.remove(c.id, root); check("conversazione in due copie: eliminata, non torna", !AssistantStore.load(root).contains { $0.id == c.id })
    }

    // MARK: Le bozze del Diario dopo «Cancella tutto»

    private static func drafts() async {
        let day = core.today
        func write() async {
            nav.show(.todayDay); await wait(0.6); nav.mindOffset = 0; nav.show(.mindHome); await wait(1)
            var d = PsycheDraft(core.get("mind.checkin.get", ["date": day])["checkin"], sleep: JournalCheckin.sleep(core, day)); d.note = "BOZZA-RISERVATA-552"; nav.mindDrafts[day] = d
            nav.show(.todayDay); await wait(0.6); nav.show(.mindHome); await wait(1)
        }
        func gone() async -> Bool { await wait(1); let a = nav.mindDrafts.isEmpty; nav.show(.todayDay); await wait(0.6); nav.show(.mindHome); await wait(1); return a && nav.mindDrafts.isEmpty }
        guard let copy = try? core.call("system.export_all"), let data = try? JSONSerialization.data(withJSONObject: copy.dict) else { return check("bozze: copia di prova", false) }
        await write(); check("bozze: resta cambiando pagina", nav.mindDrafts[day]?.note == "BOZZA-RISERVATA-552")
        do { try MoreData.importAll(core, data: data); check("bozze: sostituiti i dati, la bozza non c'è più", await gone()) } catch { check("bozze: importazione \(error)", false) }
        await write(); MoreData.erasedElsewhere(core); check("bozze: cancellato da un altro dispositivo, la bozza non c'è più", await gone())
        do { try MoreData.importAll(core, data: data) } catch { check("bozze: si torna ai dati di prova", false) }
        await write(); do { try MoreData.wipeEverything(core) } catch { check("bozze: cancella tutto \(error)", false) }
        check("bozze: cancellato tutto, la bozza non c'è più", await gone())
    }

    // MARK: Le risposte doppie restano (con l'IA finta)

    static func pairStays() async {
        let ai = Assistant.shared
        func how(_ s: String) { try? FileManager.default.removeItem(at: journal); setenv("IA_FINTA", s, 1); setenv("IA_FINTA_LOG", journal.path, 1) }
        nav.show(.trainHome); await wait(1); ai.fresh(); Assistant.finalAlways = false; defer { UserDefaults.standard.removeObject(forKey: "assistant.final.asked") }; ai.asksBoth = true; how("due"); ai.send("Prima domanda ai due"); await idle()
        let first = ai.chat.messages.first { $0.pair != nil }?.id
        ai.send("Seconda domanda ai due"); await idle()
        check("entrambi: la prima coppia resta dopo un'altra domanda ai due", first != nil && ai.chat.messages.filter { $0.pair != nil }.count == 2 && ai.chat.messages.contains { $0.id == first })
        ai.asksBoth = false; how("lettura"); ai.send("Adesso a uno solo"); await idle()
        check("entrambi: le coppie restano dopo una domanda a uno solo", ai.chat.messages.filter { $0.pair != nil }.count == 2)
        let left = ai.chat; ai.fresh(); ai.remove(left); await wait()
    }
}
#endif
