#if DEBUG && os(macOS)
import SwiftUI
import AppKit

/// Prove della pagina unica di Salute, con i dati inventati di `--demo`. Dopo ogni comando si guarda che cosa c'è nell'archivio.
extension MacDeskCheck {
    static func healthPage() async {
        main?.setContentSize(NSSize(width: 1440, height: 1000))
        nav.show(.todayDay); await wait(); nav.show(.healthOverview); await wait(1)
        snap("salute-piena")
        // Nella pagina ci sono i widget; gli elenchi completi si aprono nei fogli.
        check("Salute: misure, agenda, note e documenti in una pagina", ["Ultime misure", "In agenda", "Note", "Documenti"].allSatisfy { a in elements().contains { $0.label == a } })
        check("Salute: niente peso, media o consenso non firmato", !elements().contains { $0.label.hasPrefix("Peso, ") } && !elements().contains { $0.label.lowercased().hasPrefix("media") } && !has("Accessi ancora attivi"))
        await healthFormats()
        await tall()
        await healthMeasures(); await healthSleep(); await healthMonth(); await healthAgenda(); await healthNotes(); await healthDocuments(); await healthAccess(); await healthRequests(); await healthExtremes()
    }

    private static func rows(_ c: String, _ a: [String: Any] = [:]) -> [J] { core.get(c, a).array }
    private static func find(_ c: String, _ key: String, _ v: String) -> J? { rows(c).first { $0[key].str == v } }
    /// Chiude l'elenco completo e torna alla pagina.
    private static func shut(_ what: String) async { await press("Chiudi"); check("\(what): si chiude (nel riquadro)", !opened) }
    private static func undo() async { await press("Annulla", rightmost: false); await wait() }

    /// Scrive nel campo n-esimo del foglio aperto (o della finestra), dall'alto e da sinistra; con `holding`, in quello che contiene o suggerisce quel testo.
    /// Dove sta il riquadro aperto nella pagina, in coordinate della finestra.
    static func openBox(_ root: NSView) -> CGRect? {
        guard let last = DeskUnfold.shared.layers.last?.token else { return nil }
        var mark: NSView?
        func look(_ v: NSView) { if (v as? DeskPanelMark)?.token == last { mark = v }; v.subviews.forEach(look) }
        look(root)
        return mark.map { $0.convert($0.bounds, to: nil) }
    }
    static func write(_ nth: Int, _ text: String, holding: String? = nil) async {
        var fields: [NSView] = []
        func walk(_ v: NSView) { if let f = v as? NSTextField, f.isEditable { fields.append(f) } else if let t = v as? NSTextView, t.isEditable, !t.isFieldEditor { fields.append(t) }; v.subviews.forEach(walk) }
        guard let w = top, let root = w.contentView else { return }
        walk(root)
        func at(_ v: NSView) -> CGRect { v.convert(v.bounds, to: nil) }
        // Con un riquadro aperto nella pagina si scrive lì dentro, non nella testata.
        let box = openBox(root)
        if let box { fields = fields.filter { box.contains(CGPoint(x: at($0).midX, y: at($0).midY)) } }
        // Un modulo aperto nella pagina ha due colonne: si legge prima tutta la prima.
        func column(_ v: NSView) -> Int { box.map { at(v).midX > $0.midX ? 1 : 0 } ?? 0 }
        fields.sort { column($0) != column($1) ? column($0) < column($1) : abs(at($0).midY - at($1).midY) > 4 ? at($0).midY > at($1).midY : at($0).minX < at($1).minX }
        if let holding { fields = fields.filter { v in guard let f = v as? NSTextField else { return false }; return [f.stringValue, f.placeholderString ?? "", f.placeholderAttributedString?.string ?? ""].contains(holding) } }
        guard fields.indices.contains(nth) else { check("trovo il campo \(nth)", false); return }
        w.makeFirstResponder(fields[nth]); await wait(0.2)
        let editor = fields[nth] as? NSTextView ?? (fields[nth] as? NSTextField)?.currentEditor() as? NSTextView
        editor?.insertText(text, replacementRange: NSRange(location: 0, length: editor?.string.utf16.count ?? 0)); await wait(0.3)
    }

    /// Ogni widget nel suo Grande, poi nascosti e ripristinati. Le note hanno una misura sola.
    private static func healthFormats() async {
        let b = DeskBoards.shared, all = MacHealthPage.widgets
        check("note: una misura sola", all.first { $0.id == "note" }?.spans == [.small])
        for id in ["misure", "agenda", "documenti"] {
            guard let w = all.first(where: { $0.id == id }), w.spans.count > 1 else { check("formati: \(id)", false); continue }
            b.change("health", all) { $0.resize(w, w.spans[1]) }; await wait(1); snap("salute-formato-\(id)")
            switch id {
            case "misure": check("Grande: le misure senza un posto sulla figura restano, con la data", elements().contains { $0.label.hasPrefix("Vita, ") } && elements().contains { $0.label.hasPrefix("Pressione, ") })
            case "agenda": check("Grande: accanto all'elenco c'è il mese", has("Mese dopo") && has("Apri, Certificato sportivo"))
            default: check("Grande: accanto al numero gli ultimi documenti", has("Analisi del sangue"))
            }
            b.change("health", all) { $0.resize(w, w.spans[0]) }
        }
        // Un collegamento porta al widget; se è nascosto, all'elenco completo: la funzione non si perde.
        b.change("health", all) { l in all.forEach { l.hide($0.id) } }; await wait(1)
        let lists: [(HealthSpot.Place, String)] = [(.measures, "Registra una misura"), (.agenda, "Mostra passate"), (.notes, "Scrivi"), (.documents, "Cerca un documento")]
        for (place, sign) in lists {
            HealthSpot.shared.ask(place); await wait(1); check("widget nascosto: \(place.rawValue) si apre lo stesso, nel suo riquadro", opened && has(sign)); await shut(place.rawValue)
        }
        b.reset("health", all); b.done(); await wait(1)
        check("ripristinati", b.layout("health", all) == .initial(all) && has("Tutte le misure"))
    }

    private static func healthMeasures() async {
        await press("Tutte le misure"); check("misure: l'elenco completo si apre", opened && has("Registra una misura")); snap("salute-misure-tutte"); await shut("misure")
        // Dalla figura si apre l'elenco completo su quella misura.
        let list = { rows("health.measurements.list", ["kind": "pressure"]) }, n = list().count
        await press("Pressione, ", exact: false); check("misura: si apre con i suoi valori", has("Chiudi, Pressione") && has("Modifica, Pressione")); snap("salute-misura")
        await press("Registra, Pressione"); await write(0, "121,5"); snap("salute-misura-nuova")
        await write(1, "79"); await press("Salva"); await wait()
        let new = list().first { $0["value"].double == 121.5 }
        check("misura: si aggiunge, con la virgola", list().count == n + 1 && new?["value2"].double == 79)
        await press("Modifica, Pressione", exact: false); await write(0, "122"); await press("Salva"); await wait()
        check("misura: si corregge senza crearne un'altra", list().count == n + 1 && list().contains { $0["value"].double == 122 })
        await press("Elimina, Pressione", exact: false); check("misura: si elimina", list().count == n)
        await undo(); check("misura: «Annulla» la rimette", list().count == n + 1)
        await press("Chiudi, Pressione"); check("misura: si chiude", !has("Modifica, Pressione"))
        // Le misure del corpo stanno qui; il peso no.
        await press("Vita, ", exact: false); check("misure del corpo: si aprono", has("Modifica, Vita")); await press("Chiudi, Vita"); await shut("misure")
        await press("Vita, ", exact: false); check("misure del corpo: si aprono anche dal widget", has("Modifica, Vita")); await shut("misure")
    }

    /// Il sonno è un dato solo: si scrive con `sleep.save` e le righe vecchie di Salute restano dove sono.
    private static func healthSleep() async {
        let old = rows("health.measurements.list", ["kind": "sleep"]).count, nights = rows("sleep.list").count, day = rows("sleep.list").first?["date"].str ?? ""
        await press("Sonno, ", exact: false); await press("Modifica, Sonno", exact: false); snap("salute-sonno")
        await write(0, "6"); await write(1, "15"); await press("Salva"); await wait()
        let fixed = rows("sleep.list", ["from": day, "to": day])
        check("sonno: la correzione va nel Diario, una riga per notte", fixed.count == 1 && fixed[0]["minutes"].int == 375 && fixed[0]["source"].str == "manual" && rows("sleep.list").count == nights)
        check("sonno: le righe vecchie non cambiano", rows("health.measurements.list", ["kind": "sleep"]).count == old)
        await press("Elimina, Sonno", exact: false); check("sonno: tolta la correzione torna la notte di prima", rows("sleep.list", ["from": day, "to": day]).first?["source"].str == "health")
        await undo(); check("sonno: «Annulla» la rimette", rows("sleep.list", ["from": day, "to": day]).first?["minutes"].int == 375)
        await press("Chiudi, Sonno"); await shut("sonno")
    }

    /// Il mese dentro l'agenda e la frase in fondo.
    private static func healthMonth() async {
        let d = HealthMonthDays.self
        check("mese: settimane dal giorno scelto sul Mac", d.weeks("2026-12", first: 2).first?.first == .some(nil) && d.weeks("2026-12", first: 2)[0][1] == "2026-12-01" && d.weeks("2026-12", first: 1)[0][2] == "2026-12-01" && d.weeks("2026-02", first: 1).count == 4)
        check("mese: avanti e indietro anche a cavallo d'anno", d.step("2026-12", 1) == "2027-01" && d.step("2027-01", -1) == "2026-12" && d.step("2026-05", -17) == "2024-12")
        func item(_ v: Bool, _ a: [String: Any]) -> HealthAgendaItem { HealthAgendaItem(visit: v, j: J(a), today: "2026-12-04") }
        let mixed = [item(true, ["id": 1, "title": "A", "status": "scheduled", "starts_at": "2026-12-31T23:30:00"]), item(false, ["id": 2, "title": "B", "due": "2026-12-01", "precision": "month"]), item(false, ["id": 3, "title": "C", "due": ""])]
        check("mese: il solo mese e «da fissare» non finiscono su un giorno", d.on("2026-12-31", mixed).map(\.title) == ["A"] && d.on("2026-12-01", mixed).isEmpty)

        check("Salute: la frase in fondo c'è", has("Salute registra e mostra: non interpreta i valori"))
        core.perform("health.appointments.save", ["title": "Prima inventata", "starts_at": "2026-12-22T09:00:00"])
        core.perform("health.appointments.save", ["title": "Seconda inventata", "starts_at": "2026-12-22T17:00:00"])
        core.perform("health.deadlines.save", ["title": "Terza inventata", "kind": "Altro", "due": "2026-12-22"])
        core.perform("health.deadlines.save", ["title": "Senza giorno inventata", "kind": "Altro", "due": ""]); await wait()
        await press("Tutta l’agenda"); snap("salute-mese")
        check("agenda: mese ed elenco insieme", has("Dicembre 2026") && has("Da fissare") && has("Apri, Prima inventata"))
        check("agenda: ciò che è da fissare compare una volta sola, con i suoi comandi", elements().filter { $0.label == "Apri, Senza giorno inventata" }.count == 1 && has("Segna fatta, Senza giorno inventata") && !has("Senza data"))
        await press("martedì 22 dicembre", exact: false); snap("salute-mese-giorno")
        check("mese: un giorno mostra solo le sue voci", has("Apri, Prima inventata") && has("Apri, Seconda inventata") && has("Apri, Terza inventata") && has("Mostra tutto"))
        await press("Mostra tutto"); check("mese: si torna a tutto", !has("Mostra tutto"))
        await press("lunedì 14 dicembre", exact: false); snap("salute-mese-vuoto"); check("mese: un giorno vuoto offre una visita", has("Niente in agenda in questo giorno."))
        await press("Aggiungi una visita"); await write(0, "Quarta inventata"); await press("Salva"); await wait()
        check("mese: la visita nuova prende il giorno scelto", find("health.appointments.list", "title", "Quarta inventata")?["starts_at"].str.hasPrefix("2026-12-14T09:00") == true)
        await press("Mese dopo"); check("mese: cambiando mese il giorno scelto si toglie", has("Gennaio 2027") && !has("Mostra tutto")); snap("salute-mese-dopo")
        await press("Torna al mese di oggi"); check("mese: «Oggi» riporta al mese in corso", has("Dicembre 2026"))
        await press("Chiudi"); await wait()
        for t in ["Prima inventata", "Seconda inventata", "Quarta inventata"] { if let id = find("health.appointments.list", "title", t)?["id"].int { core.perform("health.appointments.delete", ["id": id]) } }
        for t in ["Terza inventata", "Senza giorno inventata"] { if let id = find("health.deadlines.list", "title", t)?["id"].int { core.perform("health.deadlines.delete", ["id": id]) } }
        await wait()
    }

    private static func healthAgenda() async {
        core.perform("health.appointments.save", ["title": "Visita passata", "starts_at": "2026-12-01T10:00:00"])
        core.perform("health.deadlines.save", ["title": "Rinnovo inventato", "kind": "Rinnovo", "due": "2027-01-31", "repeat_months": 12, "remind_days": 7])
        await wait()
        check("agenda: ciò che è passato sta in cima e si dice", HealthAgendaItem.open(core).first?.late == true && has("risulta ancora in programma")); snap("salute-agenda")
        let many = (1...9).map { HealthAgendaItem(visit: true, j: J(["id": $0, "title": "V\($0)", "status": "scheduled", "starts_at": "2026-12-0\($0)T09:00:00"]), today: "2026-12-08") }
        check("agenda: con molte visite passate la prossima si vede", HealthAgendaItem.brief(many, 4).map(\.title) == ["V6", "V7", "V8", "V9"] && HealthAgendaItem.brief(many, 1).map(\.title) == ["V8"] && HealthAgendaItem.brief(Array(many.prefix(7)), 4).map(\.title) == ["V4", "V5", "V6", "V7"])
        await press("Segna fatta, Visita passata"); check("agenda: la visita passata si chiude dalla riga", find("health.appointments.list", "title", "Visita passata")?["status"].str == "done" && !has("Apri, Visita passata"))
        await press("Tutta l’agenda"); snap("salute-agenda-tutta")
        await press("Mostra passate"); check("agenda: le passate si vedono", has("Apri, Visita passata")); snap("salute-passate")
        await press("Apri, Visita passata"); await press("Rimetti in programma"); check("agenda: si rimette in programma", find("health.appointments.list", "title", "Visita passata")?["status"].str == "scheduled")
        await press("Elimina, Visita passata"); check("agenda: una visita si elimina", find("health.appointments.list", "title", "Visita passata") == nil)
        await undo(); check("agenda: «Annulla» la rimette", find("health.appointments.list", "title", "Visita passata") != nil)

        await press("Segna fatta, Rinnovo inventato")
        let twins = rows("health.deadlines.list").filter { $0["title"].str == "Rinnovo inventato" }
        check("scadenza: fatta, e nasce la successiva", twins.count == 2 && twins.contains { $0["due"].str == "2028-01-31" && $0["done_at"].isNull })
        await press("Riapri, Rinnovo inventato"); check("scadenza: si riapre", rows("health.deadlines.list").filter { $0["title"].str == "Rinnovo inventato" }.allSatisfy { $0["done_at"].isNull })
        await press("Apri, Rinnovo inventato"); await press("Modifica, Rinnovo inventato"); await write(0, "Rinnovo corretto"); await press("Salva"); await wait()
        check("scadenza: si modifica e tiene il resto", find("health.deadlines.list", "title", "Rinnovo corretto")?["remind_days"].int == 7)

        // Preparazione e promemoria della visita 1 (dati di prova: avviso il giorno prima alle 18:00).
        guard let v = rows("health.appointments.list").first(where: { $0["id"].int == 1 }) else { check("nei dati di prova c'è la visita 1", false); return }
        let title = v["title"].str
        func visit() -> J { core.get("health.appointments.get", ["id": 1]) }
        await press("Apri, \(title)"); snap("salute-visita")
        check("visita: l'avviso scelto si legge", has("Il giorno prima alle 18:00") && has("L’avviso arriva su questo Mac"))
        await press("Modifica, \(title)", 0); await press("Salva"); await wait()
        check("visita: salvare non perde l'avviso del giorno prima", visit()["reminder_min"].int == v["reminder_min"].int && v["reminder_min"].int == -1)
        let id = core.perform("health.prep.add", ["appointment_id": 1, "kind": "question", "text": "Domanda inventta"])?["id"].int ?? 0; await wait()
        func question() -> J? { visit()["prep"].array.first { $0["id"].int == id } }
        await press("Domanda inventta"); check("preparazione: si spunta", question()?["done"].bool == true)
        await press("Modifica, Domanda inventta"); await write(0, "Domanda inventata", holding: "Domanda inventta"); await press("Salva")
        check("preparazione: il testo si corregge e la spunta resta", question()?["text"].str == "Domanda inventata" && question()?["done"].bool == true)
        await press("Togli, Domanda inventata"); check("preparazione: si toglie", question() == nil)
        await undo(); check("preparazione: «Annulla» la rimette", visit()["prep"].array.contains { $0["text"].str == "Domanda inventata" })
        await press("Chiudi, \(title)"); await shut("agenda")
    }

    private static func healthNotes() async {
        let r = core.perform("notes.save", ["text": "chiamare per il controllo dell’udito", "area": "health", "at": "2026-12-04T17:01:00", "device": "Mac"]); await wait()
        check("note: la nota veloce compare una volta sola", r != nil && elements().filter { $0.label.hasPrefix("chiamare per il controllo dell’udito") }.count == 1 && has("Da riordinare")); snap("salute-note")
        func note() -> J? { rows("health.journal.list").first { $0["text"].str.hasPrefix("chiamare per il controllo") } }
        await press("Scrivi"); await write(0, "Nota inventata"); await press("Salva"); await wait()
        check("note: «Scrivi» ne crea una che non è da riordinare", find("health.journal.list", "text", "Nota inventata").map { $0["sorted"].isNull } == true)
        await press("Tutte le note"); check("note: nell'elenco completo ogni nota ha i suoi comandi", elements().filter { $0.label == "Altro, chiamare per il controllo dell’udito" }.count == 1); snap("salute-note-tutte")
        // Le voci dei menu a comparsa non si premono da qui: si prova il comando che lanciano.
        let id = note()?["id"].int ?? 0
        core.perform("health.journal.save", ["id": id, "text": "chiamare per il controllo dei denti"])
        check("note: correggere il testo la lascia da riordinare", note()?["text"].str == "chiamare per il controllo dei denti" && note()?["sorted"].str == "open")
        UndoCenter.shared.remove(core, "health.journal.delete", ["id": id], name: "Nota"); await wait(); check("note: si elimina", note() == nil)
        await undo(); check("note: «Annulla» la rimette com'era", note()?["sorted"].str == "open"); await shut("note")
    }

    private static func healthDocuments() async {
        let fm = FileManager.default, src = fm.temporaryDirectory.appendingPathComponent("Panoramica inventata.pdf")
        try? Data("%PDF-1.4 inventato".utf8).write(to: src); defer { try? fm.removeItem(at: src) }
        var pick = HealthFilePick(); pick.choose(src)
        check("documenti: il file si salva con il documento", pick.save(core, ["title": "Panoramica inventata", "kind": "Esame", "date": core.today], old: nil) && pick.savedID != nil)
        await wait()
        guard let d = find("health.documents.list", "title", "Panoramica inventata"), let id = d["id"].int else { return }
        let name = d["file_path"].string
        check("documenti: con il file c'è «Apri»", has("Apri, Panoramica inventata"))
        HealthLinks.add(core, d, to: 1); await wait(); snap("salute-documenti")
        await press("Cerca un documento"); check("documenti: si dice per quale visita è", has("Per: ")); snap("salute-documenti-tutti")
        await write(0, "panoramica", holding: "Cerca un documento"); await wait()
        check("documenti: si cerca", has("Apri, Panoramica inventata") && !has("Altro, Analisi del sangue"))
        await press("Chiudi la ricerca")
        UndoCenter.shared.remove(core, "health.documents.delete", ["id": id], name: "Panoramica inventata"); await wait()
        check("documenti: eliminato, il file resta finché si può annullare", find("health.documents.list", "title", "Panoramica inventata") == nil && MacHealthFiles.url(name) != nil)
        await undo(); check("documenti: «Annulla» rimette documento, file e visita", MacHealthFiles.url(name) != nil && core.get("health.appointments.get", ["id": 1])["prep"].array.contains { $0["document_title"].str == "Panoramica inventata" })
        UndoCenter.shared.remove(core, "health.documents.delete", ["id": find("health.documents.list", "title", "Panoramica inventata")?["id"].int ?? 0], name: "Panoramica inventata")
        UndoCenter.shared.close(core); check("documenti: passati i secondi se ne va anche il file", MacHealthFiles.url(name) == nil)
        await shut("documenti")
        await press("Aggiungi un documento"); snap("salute-documento-nuovo"); check("documenti: il modulo si apre", opened); await press("Annulla")
    }

    private static func healthAccess() async {
        core.perform("health.consents.save", ["counterpart": "Studio Inventato"])
        let id = find("health.consents.list", "counterpart", "Studio Inventato")?["id"].int ?? 0
        core.perform("health.consents.sign", ["id": id, "scopes": "measures"]); await wait()
        check("accessi: uno attivo si vede", has("Accessi ancora attivi") && has("Studio Inventato")); snap("salute-accesso")
        await press("Revoca, Studio Inventato"); await press("Salva"); await wait()
        check("accessi: revocato, la scheda sparisce", find("health.consents.list", "counterpart", "Studio Inventato")?["status"].str == "revoked" && !has("Accessi ancora attivi"))
    }

    /// Ciò che chiedono Oggi, «Registra» e i collegamenti alle viste di prima.
    private static func healthRequests() async {
        nav.show(.todayDay); await wait(); nav.ask(.measure); await wait(1); check("richiesta: una misura apre il modulo", opened && has("Nuova misura")); await press("Annulla")
        nav.ask(.visit); await wait(1); check("richiesta: visita o scadenza, sceglie la persona", has("Una scadenza")); await press("Una scadenza"); await wait(); check("richiesta: si apre la scadenza", has("Nuova scadenza")); await press("Annulla")
        nav.show(.todayDay); await wait(); nav.ask(.appointment(1)); await wait(1); check("richiesta: la visita si apre", has("Prepara la visita")); snap("salute-da-oggi")
        let d = rows("health.deadlines.list").first; nav.ask(.deadline(d?["id"].int ?? 0)); await wait(1); check("richiesta: la scadenza si apre", has("Chiudi, \(d?["title"].str ?? "-")")); await shut("richiesta")
        HealthSpot.shared.ask(.documents); await wait(1); check("collegamento: la richiesta si consuma", HealthSpot.shared.place == nil && nav.pending == nil); snap("salute-documenti-diretto")
    }

    /// Finestra stretta, testi lunghi, mille voci, niente voci.
    private static func healthExtremes() async {
        let long = String(repeating: "Controllo inventato con un nome molto lungo ", count: 8)
        core.perform("health.appointments.save", ["title": long, "starts_at": "2026-12-05T09:00:00", "place": long])
        core.perform("health.journal.save", ["text": String(repeating: long + "\n", count: 6)])
        main?.setContentSize(NSSize(width: 1040, height: 900)); nav.show(.todayDay); await wait(); nav.show(.healthOverview); await wait(1); snap("salute-stretta")
        await tall(width: 1040)
        await press("Tutte le note"); check("testo lungo: si apre intero su richiesta", has("Mostra tutto")); snap("salute-note-lunghe"); await shut("note")
        for i in 0..<1000 { _ = try? core.call("health.measurements.save", ["kind": "glucose", "value": 80 + i % 30, "at": String(format: "2025-%02d-%02dT%02d:%02d:00", i % 12 + 1, i % 28 + 1, i % 24, i % 60)]) }
        core.refresh(); let start = Date(); nav.show(.todayDay); await wait(0.1); nav.show(.healthOverview); await wait(1)
        await press("Glicemia, ", exact: false); check("mille valori: se ne mostrano otto, gli altri su richiesta", elements().filter { $0.label.hasPrefix("Modifica, Glicemia") }.count == 8 && has("Mostra ancora"))
        print(String(format: "Salute con mille valori: %.1f s, attese comprese", Date().timeIntervalSince(start))); snap("salute-mille"); await shut("mille valori")
        await tall()

        for (c, x) in [("health.measurements", "id"), ("health.appointments", "id"), ("health.deadlines", "id"), ("health.journal", "id"), ("health.documents", "id"), ("training.body", "id"), ("sleep", "date")] {
            for r in rows("\(c).list") { _ = try? core.call("\(c).delete", [x: x == "id" ? r["id"].int ?? 0 : r["date"].str]) }
        }
        core.refresh(); nav.show(.todayDay); await wait(); nav.show(.healthOverview); await wait(1); snap("salute-vuota")
        // Anche il widget delle misure resta al suo posto e dice che cosa ci andrà.
        check("vuota: ogni parte dice che cosa ci andrà", has("Niente in programma") && has("Qui trovi ciò che annoti") && has("Qui trovi le misure che registri") && has("Ancora nessun documento"))
        main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait()
        // L'agenda con sole voci senza giorno: prima «da fissare», poi anche «entro il mese». Nessuna finisce su una casella del mese.
        core.perform("health.deadlines.save", ["title": "Solo da fissare inventata", "kind": "Altro", "due": ""]); await wait()
        await press("Tutta l’agenda"); await wait(0.5); snap("agenda-solo-da-fissare")
        check("agenda: con sole voci da fissare il mese resta e l'elenco le mostra", has("Dicembre 2026") && has("Da fissare") && has("Apri, Solo da fissare inventata"))
        await press("Chiudi"); await wait()
        core.perform("health.deadlines.save", ["title": "Entro gennaio inventata", "kind": "Altro", "due": "2027-01-01", "precision": "month"]); await wait()
        await press("Tutta l’agenda"); await wait(0.5); await press("Mese dopo"); snap("agenda-solo-mese")
        check("agenda: una voce del mese sta nell'elenco e non sul primo giorno", elements().filter { $0.label == "Apri, Entro gennaio inventata" }.count == 1 && has("Entro il mese") && !elements().contains { $0.label.hasPrefix("venerdì 1 gennaio") && $0.label.contains("Entro gennaio") })
        await type("\u{1b}", 53); await wait(); check("agenda: Esc chiude il riquadro", !opened)
    }
}
#endif
