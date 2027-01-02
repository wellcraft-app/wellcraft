#if DEBUG && os(macOS)
import SwiftUI
import AppKit

/// La guida per la scheda: `--desk-guida`. Con `--solo-foto` percorre i passi e fotografa, in qualunque lingua.
extension MacDeskCheck {
    private static var count: Int { core.get("training.programs.list").array.count }
    private static var active: String { core.get("training.programs.list").array.first { $0["active"].bool }?["name"].str ?? "" }
    /// La scorciatoia passa dal menu, che chiede una finestra attiva davvero: se il Mac è in uso da altri la richiesta si fa come la fa il menu.
    private static func ask() async {
        if await !key("n", [.command, .shift]) { nav.show(.trainPrograms); nav.newProgramRequest += 1 }
        await wait(0.8)
    }
    private static func title(_ id: String) -> String { L10n.s(CGStep.all.first { $0.id == id }?.title ?? "?") }
    private static func on(_ id: String) -> Bool { has(title(id)) }
    private static func esc() async { await type("\u{1b}", 53); await wait(0.6) }

    static func guide() async {
        main?.makeKey(); await wait(1); pretendKey(); main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1)
        if CraftLaunch.args.contains("--solo-foto") { return await guideShots() }
        let had = count, was = active
        // Tre strade, nella pagina.
        nav.show(.todayDay); await wait(); await ask(); snap("guida-inizio")
        check("⇧⌘N apre la guida nella pagina", nav.view == .trainPrograms && on("mode") && main?.attachedSheet == nil)
        let ways = ["Con la guida", "Da zero", "Da un file"], tops = ways.map { w in elements().filter { $0.label.hasPrefix(w) && $0.node.accessibilityFrame().height > 30 }.map { $0.node.accessibilityFrame().maxY }.max() ?? 0 }
        check("tre strade, la guida per prima", tops[0] > tops[1] && tops[1] > tops[2] && tops[2] > 0)
        let next = elements().first { $0.label == "Avanti" }?.node.accessibilityFrame() ?? .zero, page = main?.frame ?? .zero
        check("«Avanti» si vede senza scorrere", next.height > 0 && page.contains(next))
        // Tutta con la tastiera: frecce per scegliere, Invio per andare avanti.
        await type("\r", 36); await wait(0.6); check("Invio va avanti", on("goal"))
        await type("\u{F701}", 125); await wait(0.4); check("la freccia sceglie «Forza»", elements().contains { $0.label == L10n.s("Obiettivo") && $0.value == "Forza" })
        await type("\r", 36); await wait(0.6); check("con «Forza» si chiede con quali attrezzi", on("style")); snap("guida-tipo-di-forza")
        await type("\r", 36); await wait(0.6); await type("\u{F702}", 123); await wait(0.4); check("le frecce cambiano le sedute", elements().contains { $0.label == L10n.s("Sedute a settimana") && $0.value == "3" })
        // Una risposta data si riapre.
        await press("Obiettivo"); check("una risposta si riapre dall'elenco", on("goal"))
        await type("\r", 36); await wait(0.6); await type("\r", 36); await wait(0.6)
        // Uscita a metà: chiede, e niente è stato scritto.
        await esc(); check("uscendo a metà chiede", has("Hai modifiche non salvate.")); snap("guida-uscita")
        await press("Continua a scrivere"); check("«Continua» resta al passo", on("sessions"))
        var seen: [String] = []
        for _ in 0..<30 {
            guard let s = CGStep.all.first(where: { on($0.id) }) else { break }
            if seen.last == s.id { break }
            seen.append(s.id); snap(String(format: "guida-%02d-%@", seen.count, s.id))
            if s.id == "advanced" { await type("\u{F701}", 125); await wait(0.4) }
            await type("\r", 36); await wait(0.6)
        }
        let all = CGStep.all.map(\.id).filter { !["mode", "goal", "style"].contains($0) }
        check("gli stessi passi dell'iPhone, in ordine (\(seen.count))", seen == all); if seen != all { print("   passi: \(seen)") }
        check("anteprima: tutti i giorni", has("Apri la scheda") && elements().filter { $0.label.hasPrefix("Seduta") || $0.label.contains(" esercizi · ") }.count >= 3); snap("guida-anteprima")
        check("anteprima: niente è stato salvato", count == had && active == was)
        await press("Modifica le risposte"); check("dall'anteprima si torna alle risposte", on("name")); await type("\r", 36); await wait(0.8)
        await press("Apri la scheda"); await wait(0.8); snap("guida-editor")
        check("«Apri la scheda»: una bozza nell'editor, non salvata", has("Bozza generata: controllala e salvala.") && count == had && active == was)
        // Modifiche non salvate nell'editor: prima si decide.
        await ask(); check("con modifiche non salvate si chiede", has("Ci sono modifiche non salvate.") && !on("mode")); snap("guida-non-salvate"); await press("Annulla", rightmost: true); await wait()
        check("«Annulla» lascia la bozza", has("Bozza generata: controllala e salvala.") && !on("mode"))
        await key("s", .command); await wait(); check("«Salva» crea la scheda, quella attiva non cambia", count == had + 1 && active == was)
        // Da zero.
        await ask(); await type("\u{F701}", 125); await type("\r", 36); await wait(0.5); await type("\r", 36); await wait(0.5); await type("\r", 36); await wait(0.5)
        check("da zero: obiettivo, sedute e nome", on("name")); await press("Crea la scheda"); await wait(0.6); snap("guida-da-zero")
        check("da zero: giorni vuoti nell'editor", has("Nessun esercizio. Aggiungine uno con «Esercizio».") && count == had + 1)
        // Da un file.
        await ask(); if has("Ci sono modifiche non salvate.") { await press("Scarta le modifiche") }; await wait(0.6)
        await type("\u{F701}", 125); await type("\u{F701}", 125); await wait(0.3); snap("guida-file"); await press("Scegli il file"); await wait(0.6); snap("guida-importa"); check("da un file: l'importazione nella pagina", has("Importa una scheda") && main?.attachedSheet == nil); await esc()
        // Con la guida aperta si sceglie un'altra scheda.
        for i in 0..<4 { _ = core.perform("training.programs.save", ["name": "Scheda inventata \(i)", "days": [["name": "Seduta 1", "exercises": [["exercise_id": 1, "sets": 3, "reps_min": 8, "reps_max": 10]]]]]) }
        await wait(); await ask(); snap("guida-tante-schede"); check("molte schede: la guida sta accanto all'elenco", on("mode")); await esc(); check("Esc senza risposte cambiate: si chiude senza chiedere", !on("mode") && !has("Hai modifiche non salvate."))
        // Dalla pagina Pesistica, dal riquadro «Nuova programmazione».
        nav.show(.trainStrength); await wait(1.2); snap("forza"); await press("Genera una nuova programmazione"); await wait(0.8); snap("forza-guida")
        check("Pesistica: «Genera una nuova programmazione» apre le domande", nav.view == .trainPrograms && on("goal")); await esc()
        await narrowGuide()
        // Nessuna scheda.
        for p in core.get("training.programs.list").array { _ = core.perform("training.programs.delete", ["id": p["id"].int ?? 0]) }
        nav.show(.trainHome); await wait(1); snap("allenamento-senza-scheda"); await press("Crea una scheda"); await wait(0.6); snap("guida-senza-schede"); check("senza schede: «Crea una scheda» apre la guida", on("mode")); await esc()
        plates()
        nav.show(.trainStrength); nav.gym = true; await wait(1.5); snap("palestra"); check("dischi: con la virgola italiana e interi nel campo", elements().contains { $0.value == "25; 20; 15; 10; 5; 2,5; 1,25" })
        for (typed, want) in [("2,5", "2.5"), ("25,20", "25,20"), ("20; 2,5", "20,2.5")] {
            guard let now = elements().first(where: { e in e.value.contains(";") || ["2,5", "25; 20"].contains(e.value) })?.value else { check("dischi: trovo il campo", false); break }
            await rewrite(now, typed); main?.makeFirstResponder(nil); await wait(0.5)
            check("dischi: scritto «\(typed)» si salva \(want)", core.setting("training.plates") == want)
        }
        core.perform("settings.delete", ["key": "training.plates"]); await esc()
    }
    private static func narrowGuide() async {
        main?.setContentSize(NSSize(width: 1000, height: 760)); await wait(1); await ask(); await type("\r", 36); await wait(0.6); snap("guida-stretta-obiettivo")
        await press("Salta e vedi l’anteprima"); await wait(0.8); snap("guida-stretta-anteprima"); check("stretta: l'anteprima c'è", has("Apri la scheda")); await esc(); await press("Scarta"); await wait()
        main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1)
    }
    private static func plates() {
        for (t, want) in [("25; 20; 2,5", "25,20,2.5"), ("20 10 2,5 1,25", "20,10,2.5,1.25"), ("25, 20, 2,5", "25,20,2.5"), ("25,20,2.5", "25,20,2.5"), ("5; 20; 5; ciao; -3", "20,5"), ("", "")] {
            check("dischi: «\(t)» si legge \(want)", PlateText.stored(PlateText.read(t)) == want)
        }
        check("dischi: quello che si mostra si rilegge uguale", PlateText.read(PlateText.shown([25, 20, 2.5, 1.25])) == [25, 20, 2.5, 1.25])
    }
    private static func guideShots() async {
        await ask(); var n = 0, before = ""
        while n < 30, let s = CGStep.all.first(where: { on($0.id) }), s.id != before {
            before = s.id; n += 1; snap(String(format: "guida-%02d-%@", n, s.id))
            if s.id == "goal" { check("obiettivo: la risposta di partenza si legge", elements().contains { $0.label == L10n.s("Obiettivo") && $0.value == L10n.s("Massa muscolare") }) }
            if s.id == "muscles" { check("muscoli: «Più» non diventa un alimento", elements().contains { $0.label == L10n.s("Più") }) }
            if s.id == "advanced" { await type("\u{F701}", 125) }
            await type("\r", 36); await wait(0.6)
        }
        if !L10n.isItalian { check("anteprima: nessuna frase resta in italiano", !["Obiettivo:", " sedute", "tolte ", "minuti", "Scheda "].contains { has($0) }) }
        snap("guida-anteprima"); await press(L10n.s("Apri la scheda")); await wait(0.6); snap("guida-editor")
        if !L10n.isItalian { check("editor: nome e giorni nella lingua dell'app", !["Scheda ", "Superiore", "Inferiore"].contains { has($0) }) }
        nav.show(.trainStrength); await wait(); if DeskUnfold.shared.asking != nil { DeskUnfold.shared.discard() }; await wait(1); snap("forza"); check("guida: \(n) passi fotografati", n > 20)
    }
}
#endif
