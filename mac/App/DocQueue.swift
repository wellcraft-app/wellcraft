#if os(macOS)
import SwiftUI
import PDFKit
import CryptoKit
import UniformTypeIdentifiers
import Combine

// Documenti in arrivo, tanti insieme: la stessa coda per Allenamento, Nutrizione e Salute. Comandi `labs.queue.*`.
// L'originale non si tocca: WellCraft ne tiene una copia. Ciò che copia un'IA resta qui finché la persona non tocca «Ho controllato».

/// Un valore copiato da un referto. `read`: com'era scritto dall'IA; manca se la riga l'ha aggiunta la persona.
struct DocValue: Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var value = "" { didSet { if value != oldValue { choice = "" } } }
    var unit = "", date = ""
    /// Come si legge un numero che può voler dire due cose (`LabAsk`). Vuoto: nessuno l'ha ancora detto.
    var choice = ""
    var read: [String]?
    var asRead: DocValue { var x = self; x.read = [name, value, unit]; return x }
    var empty: Bool { name.trimmingCharacters(in: .whitespaces).isEmpty || value.trimmingCharacters(in: .whitespaces).isEmpty }
    var json: [String: Any] {
        var a: [String: Any] = ["name": name, "value_text": value, "unit": unit, "date": date]
        if !choice.isEmpty { a["as"] = choice }
        if let read { a["read"] = ["name": read[0], "value_text": read[1], "unit": read[2]] }
        return a
    }
    init(name: String = "", value: String = "", unit: String = "", date: String = "") { self.name = name; self.value = value; self.unit = unit; self.date = date }
    init(_ j: J) {
        name = j["name"].str; value = j["value_text"].str; unit = j["unit"].str; date = j["date"].str; choice = j["as"].str
        if !j["read"].isNull { read = [j["read"]["name"].str, j["read"]["value_text"].str, j["read"]["unit"].str] }
    }
}

/// Le date dei documenti. Una data incerta resta vuota: non si indovina.
enum DocDate {
    /// Da un campo da scrivere all'archivio: una data intera, NSNull se è vuoto, niente se è scritta a metà.
    static func written(_ s: String) -> Any? { iso(s) ?? (s.trimmingCharacters(in: .whitespaces).isEmpty ? NSNull() : nil) as Any? }
    static func iso(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines), n = t.split(whereSeparator: { "/-. ".contains($0) }).map(String.init)
        guard n.count == 3, let a = Int(n[0]), let b = Int(n[1]), let c = Int(n[2]) else { return nil }
        let (y, m, d) = n[0].count == 4 ? (a, b, c) : (n[2].count == 2 ? 2000 + c : c, b, a)
        let k = String(format: "%04d-%02d-%02d", y, m, d)
        guard y >= 1920, let x = healthDay.date(from: k), healthDay.string(from: x) == k, x <= Date() else { return nil }
        return k
    }
    static func shown(_ iso: String) -> String { let p = iso.split(separator: "-"); return p.count == 3 ? "\(p[2])/\(p[1])/\(p[0])" : iso }
    /// La data scritta nel testo di un PDF, solo se è una: prima quella del prelievo, poi quella del documento.
    static func find(_ text: String) -> String? {
        for label in ["data\\s+(?:del\\s+)?prelievo", "prelievo\\s+del", "data\\s+(?:del\\s+)?(?:referto|documento|visita|emissione|esame)", "\\bdata\\b", "\\bdate\\b"] {
            // «Data» da sola vale se la data la segue subito: con una parola in mezzo («Data nascita») è la data di un'altra cosa.
            let gap = label.hasPrefix("\\b") ? "[ \\t]*[:.–-]?[ \\t]*" : "[^0-9\\n]{0,12}"
            guard let r = try? NSRegularExpression(pattern: label + gap + "(\\d{1,2}[/.-]\\d{1,2}[/.-]\\d{2,4})", options: .caseInsensitive) else { continue }
            let all = Set(r.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text) }.filter { !birth(text, $0.lowerBound, above: label.hasPrefix("\\b")) }.compactMap { iso(String(text[$0])) })
            if all.count == 1 { return all.first }
            if all.count > 1 { return nil }
        }
        return nil
    }
    /// Una data di nascita: lo dicono le parole che la precedono sulla stessa riga, dopo un'eventuale altra data. Con `above`, quando
    /// l'etichetta è solo «Data», anche quelle della riga prima: «Birth» e sotto «Date: …». Nel dubbio la data resta vuota.
    private static func birth(_ text: String, _ at: String.Index, above: Bool) -> Bool {
        let lines = text[..<at].split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }, line = lines.last ?? "", number = line.lastIndex(where: \.isNumber)
        var words = String(line[(number.map(line.index(after:)) ?? line.startIndex)...])
        if above, number == nil, let up = lines.dropLast().last {
            let date = up.range(of: "\\d{1,2}[/.-]\\d{1,2}[/.-]\\d{2,4}", options: [.regularExpression, .backwards])
            // Con una data già scritta la riga prima è a posto: quella di nascita è la sua.
            if date == nil { words = String(up) + " " + words }
        }
        return words.range(of: "nasc|\\bnat[oa]\\b|birth|\\bborn\\b|\\bdob\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }
}

@MainActor final class DocQueue: ObservableObject {
    static let shared = DocQueue()
    /// Il blocco aperto in questa sessione, per area: finito il controllo si può ancora annullare.
    @Published private(set) var batch: [String: String] = [:]
    /// I file che non sono entrati, con il motivo. Non fermano gli altri.
    @Published var refused: [String] = []
    /// Il documento aperto con una data scritta a metà: nell'archivio c'è ancora quella di prima, quindi «così come sono» lo lascia da controllare.
    @Published var halfway: Int?
    /// Il documento che l'IA sta leggendo.
    @Published private(set) var reading: Int?
    @Published private(set) var area: CraftArea?
    @Published private(set) var taking = false
    /// Che cosa è successo alla fine di un blocco.
    @Published var said: String?
    private var turn: AITurn?
    private var halted = false
    /// Mentre legge: un permesso tolto, anche da un altro dispositivo, la ferma subito.
    private var watch: AnyCancellable?

    // MARK: Leggere la coda

    func list(_ area: CraftArea, _ core: CoreStore) -> [J] { core.get("labs.queue.list", ["area": area.rawValue, "batch": batch[area.rawValue] ?? ""]).array }
    func open(_ area: CraftArea, _ core: CoreStore) -> Bool { !list(area, core).isEmpty }
    /// Chi ha chiuso il programma a metà lettura riparte da lì: quei documenti tornano da leggere.
    func resume(_ area: CraftArea, _ core: CoreStore) {
        for d in list(area, core) where d["state"].str == "reading" && d["id"].int != reading { core.perform("labs.queue.set", ["id": d["id"].int ?? 0, "state": Self.before(d)]) }
    }
    /// Dove torna un documento se la lettura non finisce: quella di prima, se c'era, resta da controllare.
    private static func before(_ d: J) -> String { d["read_by"].str.isEmpty ? "new" : "ready" }
    static func folder(_ area: CraftArea, _ core: CoreStore) -> URL { area == .health ? MacHealthFiles.directory : AreaDocs.folder(core) }
    static func file(_ d: J, _ area: CraftArea, _ core: CoreStore) -> URL? { area == .health ? MacHealthFiles.url(d["file_path"].string) : AreaDocs.url(d, core) }

    /// La tua IA può leggere i documenti di quest'area? In Salute solo nella copia di prova, con l'interruttore acceso.
    static func reads(_ area: CraftArea, _ ai: Assistant, _ core: CoreStore) -> Bool {
        if area == .health {
            #if WC_REFERTI
            guard UserDefaults.standard.bool(forKey: LabRead.key) else { return false }
            #else
            return false
            #endif
        }
        return ai.kind != nil && (AssistantPage(rawValue: area.rawValue)?.allowed(AIPermits(core: core)) ?? false)
    }

    // MARK: Aggiungere

    /// PDF, foto e ZIP. `temporary`: copie nostre, da togliere dopo. Restituisce quelli che non si sono potuti leggere o salvare: un altro tentativo può riuscire.
    @discardableResult func take(_ urls: [URL], area: CraftArea, core: CoreStore, temporary: Bool = false) -> Set<URL> {
        said = nil
        var bad: [String] = [], lost: Set<URL> = []
        for u in urls {
            let open = u.startAccessingSecurityScopedResource(); defer { if open { u.stopAccessingSecurityScopedResource() } }
            if (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                bad.append(String(localized: "«\(u.lastPathComponent)» è una cartella: scegli i file che contiene.")); continue
            }
            if u.pathExtension.lowercased() == "zip" { let (w, all) = unzip(u, area, core); bad += w; if !all { lost.insert(u) }; if temporary { try? FileManager.default.removeItem(at: u) }; continue }
            do { if let w = try add(try Data(contentsOf: u, options: .mappedIfSafe), u.lastPathComponent, area, core) { bad.append(w) } }
            catch is NotSaved { lost.insert(u); bad.append(String(localized: "Non riesco a salvare «\(u.lastPathComponent)».")) }
            catch { lost.insert(u); bad.append(String(localized: "«\(u.lastPathComponent)» non si apre.")) }
            if temporary { try? FileManager.default.removeItem(at: u) }
        }
        refused = bad
        return lost
    }
    private struct NotSaved: Error {}
    /// `all`: falso se qualche file buono non si è salvato.
    private func unzip(_ u: URL, _ area: CraftArea, _ core: CoreStore) -> (bad: [String], all: Bool) {
        var bad: [String] = [], n = 0, all = true
        do {
            try ZipReader.read(u, wants: { Self.sort($0, area) != nil }, take: { name, d in
                n += 1
                do { if let w = try add(d, name, area, core) { bad.append(w) } } catch { all = false; bad.append(String(localized: "Non riesco a salvare «\(name)».")) }
            }, broken: { bad.append(String(localized: "«\($0)», dentro lo ZIP, è rovinato.")) })
            if n == 0, bad.isEmpty { bad.append(String(localized: "In «\(u.lastPathComponent)» non ci sono PDF o foto.")) }
        } catch ZipReader.Trouble.tooMany { bad.append(String(localized: "«\(u.lastPathComponent)» contiene troppi file: al massimo \(ZipReader.most).")) }
        catch ZipReader.Trouble.tooBig { bad.append(String(localized: "«\(u.lastPathComponent)» è troppo grande.")) }
        catch ZipReader.Trouble.locked { bad.append(String(localized: "«\(u.lastPathComponent)» è protetto da una password: aprilo tu e trascina i file.")) }
        catch {
            // Rovinato è rovinato; se invece è il disco a non rispondere, la volta dopo si riprova.
            if !(error is ZipReader.Trouble) { all = false }
            bad.append(String(localized: "«\(u.lastPathComponent)» non si apre: forse è rovinato."))
        }
        return (bad, all)
    }
    /// Che cos'è un file, dal nome. In Salute niente testi: come per un documento solo.
    static func sort(_ name: String, _ area: CraftArea) -> String? {
        let u = URL(fileURLWithPath: "/" + name)
        return area == .health ? MacHealthFiles.type(u.pathExtension) : AreaDocs.sort(u)
    }
    /// Una copia accanto all'archivio e una riga in arrivo. `nil` se è entrato, altrimenti il motivo.
    private func add(_ data: Data, _ name: String, _ area: CraftArea, _ core: CoreStore) throws -> String? {
        guard let sort = Self.sort(name, area) else { return String(localized: "«\(name)» non è un PDF o una foto.") }
        guard data.count <= AreaDocs.limit else { return String(localized: "«\(name)» è troppo grande: il limite è 40 MB.") }
        guard !data.isEmpty else { return String(localized: "«\(name)» è vuoto.") }
        // Il contenuto deve essere quello che il nome promette.
        let real = sort == "pdf" ? data.prefix(1024).range(of: Data("%PDF".utf8)) != nil : sort == "image" ? NSImage(data: data) != nil : !data.contains(0)
        guard real else { return String(localized: "«\(name)» non si apre: il contenuto non è quello che dice il nome.") }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if let twin = core.get("labs.queue.twin", ["area": area.rawValue, "digest": digest])["title"].string { return String(localized: "«\(name)» c'è già: è «\(twin)».") }
        let dir = Self.folder(area, core), ext = (name as NSString).pathExtension.lowercased(), to = dir.appendingPathComponent(UUID().uuidString + "." + ext)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: to, options: [.atomic, .completeFileProtectionUnlessOpen])
        if sort == "image" { ImageClean.clean(fileAt: to) }
        let text = sort == "pdf" ? (PDFDocument(data: data)?.string ?? "") : sort == "text" ? AreaDocs.text(to) ?? "" : ""
        var a: [String: Any] = ["area": area.rawValue, "batch": current(area), "original": name, "title": Self.title(name), "file_path": to.lastPathComponent, "file_type": sort, "digest": digest, "device": Host.current().localizedName ?? "Mac"]
        if let d = DocDate.find(String(text.prefix(20_000))) { a["date"] = d }
        if area == .health, let k = Self.kind(name + " " + text.prefix(3000)) { a["kind"] = k }
        guard core.perform("labs.queue.add", a) != nil else { try? FileManager.default.removeItem(at: to); throw NotSaved() }
        return nil
    }
    private func current(_ area: CraftArea) -> String {
        if let b = batch[area.rawValue] { return b }
        let b = UUID().uuidString; batch[area.rawValue] = b; return b
    }
    /// «Referto_marzo-def.pdf» → «Referto marzo def».
    static func title(_ name: String) -> String {
        let t = (name as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return t.isEmpty ? name : t
    }
    /// Il tipo, solo se una parola lo dice da sola. Altrimenti resta da scegliere.
    static func kind(_ text: String) -> String? {
        let t = text.lowercased()
        let found = [("Prescrizione", ["prescrizione", "ricetta medica", "impegnativa"]), ("Certificato", ["certificato"]), ("Vaccino", ["vaccinazion", "vaccino"]), ("Fattura", ["fattura", "ricevuta fiscale"]), ("Referto", ["referto"])]
            .filter { $0.1.contains { t.contains($0) } }
        return found.count == 1 ? found[0].0 : nil
    }
    /// Un documento già salvato, da leggere o rileggere: serve un controllo nuovo.
    func again(_ id: Int, area: CraftArea, core: CoreStore) { core.perform("labs.queue.add", ["area": area.rawValue, "batch": current(area), "doc_id": id]) }

    // MARK: Far leggere

    func read(_ area: CraftArea, ai: Assistant, core: CoreStore, only: Int? = nil) {
        guard reading == nil, Self.reads(area, ai, core), let kind = ai.kind else { return }
        halted = false; self.area = area; said = nil
        let pick = AssistantModels.remembered(kind)
        for d in list(area, core) where only == nil && d["state"].str == "failed" { core.perform("labs.queue.set", ["id": d["id"].int ?? 0, "state": "new", "trouble": NSNull()]) }
        // I documenti sono quelli che la persona vede quando tocca il pulsante: ciò che arriva dopo aspetta.
        let ids = list(area, core).filter { d in only.map { d["id"].int == $0 } ?? (d["state"].str == "new") }.compactMap(Ticket.init)
        watch = CoreStore.shared.$revision.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self, self.reading != nil, !Self.may(area, pick, ai, core) else { return }
            self.stop()
        }
        next(area, pick, ids[...], ai, core)
    }
    /// Si chiede prima di ogni invio: lo stesso programma è ancora in uso, e può ancora leggere quest'area.
    private static func may(_ area: CraftArea, _ pick: AssistantPick, _ ai: Assistant, _ core: CoreStore) -> Bool { ai.kind == pick.kind && reads(area, ai, core) }
    /// Un documento in fila. Il numero da solo non basta: tolto quello, può passare al prossimo che entra.
    private struct Ticket {
        let id: Int, file: String, batch: String
        init?(_ d: J) { guard let id = d["id"].int else { return nil }; self.id = id; file = d["file_path"].str; batch = d["batch"].str }
        func same(_ d: J) -> Bool { d["id"].int == id && d["file_path"].str == file && d["batch"].str == batch }
    }
    private func next(_ area: CraftArea, _ pick: AssistantPick, _ ids: ArraySlice<Ticket>, _ ai: Assistant, _ core: CoreStore) {
        guard !halted, let one = ids.first, Self.may(area, pick, ai, core) else { return ended(area, core) }
        let left = ids.dropFirst()
        guard let d = list(area, core).first(where: one.same) else { return next(area, pick, left, ai, core) }
        let id = one.id, was = Self.before(d)
        guard let file = Self.file(d, area, core) else { fail(id, L10n.s("Il file non è su questo Mac."), was, core); return next(area, pick, left, ai, core) }
        reading = id; core.perform("labs.queue.set", ["id": id, "state": "reading"])
        let turn = AITurn(pick) { [weak self] w in
            guard let self else { return }
            let text = self.turn?.text ?? ""; self.turn = nil; self.reading = nil
            // Annullata l'importazione, quel documento non c'è più: la risposta non va a chi ne ha preso il numero.
            let here = self.list(area, core).contains(where: one.same)
            if w == .stopped { if here { core.perform("labs.queue.set", ["id": id, "state": was]) }; self.halted = true }
            else if let w { if here { self.fail(id, AssistantTroubleView.words(w, pick).title, was, core) }; if Self.stops(w) { self.halted = true } }
            else if here { self.keep(id, text, was, area, pick, core) }
            self.next(area, pick, left, ai, core)
        }
        self.turn = turn
        let ask = Self.question(area)
        turn.send(ask.0, system: ask.1, tool: ask.2, file: file, named: d["title"].str + "." + file.pathExtension, ai: ai, core: core)
    }
    /// Senza rete, senza accesso o a limite raggiunto fallirebbero tutti: ci si ferma, e il resto aspetta.
    private static func stops(_ w: AssistantTrouble) -> Bool {
        switch w { case .missing, .loggedOut, .offline, .limit, .foreign, .model: return true; default: return false }
    }
    /// `was`: una rilettura non riuscita lascia da controllare la lettura di prima, e dice il motivo.
    private func fail(_ id: Int, _ why: String, _ was: String, _ core: CoreStore) { core.perform("labs.queue.set", ["id": id, "state": was == "ready" ? was : "failed", "trouble": why]) }
    private func ended(_ area: CraftArea, _ core: CoreStore) {
        reading = nil; self.area = nil; watch = nil
        let n = list(area, core).filter { $0["state"].str == "ready" }.count
        AccessibilityNotification.Announcement(n == 1 ? L10n.s("1 documento da controllare") : String(localized: "\(n) documenti da controllare")).post()
    }
    func stop() { halted = true; turn?.stop() }

    private static func question(_ area: CraftArea) -> (String, String, String) {
        #if WC_REFERTI
        if area == .health { return ("Copia i dati del referto allegato.", LabRead.prompt, "system_ping") }
        #endif
        let first = "Prima del testo scrivi tre righe: «Titolo: …», «Data: …» in forma AAAA-MM-GG, «Autore: …». Dove il documento non lo dice, o non si legge, lascia vuoto dopo i due punti.\n"
        return ("Riordina il documento allegato.", first + DocTidy.prompt(area), area == .training ? "training_exercises_list" : "nutrition_foods_search")
    }
    /// Le righe «Titolo: …» in cima; il resto è il testo.
    static func heading(_ text: String) -> (found: [String: String], rest: String) {
        var out: [String: String] = [:], lines = text.components(separatedBy: "\n")
        while let l = lines.first {
            let t = l.trimmingCharacters(in: CharacterSet(charactersIn: " *_-\t\r"))
            if t.isEmpty { lines.removeFirst(); continue }
            guard let c = t.firstIndex(of: ":"), case let k = t[..<c].lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " *")), ["titolo", "tipo", "data", "struttura", "autore"].contains(k) else { break }
            out[k] = t[t.index(after: c)...].trimmingCharacters(in: CharacterSet(charactersIn: " *_«»\t\r")); lines.removeFirst()
        }
        return (out, lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }
    private func keep(_ id: Int, _ text: String, _ was: String, _ area: CraftArea, _ pick: AssistantPick, _ core: CoreStore) {
        let (h, rest) = Self.heading(text)
        var a: [String: Any] = ["id": id, "state": "ready", "read_by": pick.label, "trouble": NSNull()]
        func put(_ k: String, _ v: String?) { if let v, !v.isEmpty, !v.contains("…"), !v.contains(DocTidy.unread) { a[k] = v } }
        put("title", h["titolo"]); put("date", h["data"].flatMap(DocDate.iso)); put("author", h["struttura"] ?? h["autore"])
        if area == .health {
            #if WC_REFERTI
            put("kind", ["Referto", "Esame", "Prescrizione", "Certificato", "Vaccino", "Fattura", "Altro"].first { $0.lowercased() == h["tipo"]?.lowercased() })
            a["items"] = LabRead.rows(rest).prefix(300).map(\.json)
            #endif
        } else { a["text"] = rest }
        if core.perform("labs.queue.set", a) == nil { fail(id, L10n.s("La risposta non si legge."), was, core) }
    }

    // MARK: Controllare, togliere, annullare

    /// «Ho controllato»: vale per questo documento e basta.
    func check(_ id: Int, _ core: CoreStore) -> J? { core.perform("labs.queue.check", ["id": id]) }
    func drop(_ id: Int, _ area: CraftArea, _ core: CoreStore) {
        guard reading != id, core.perform("labs.queue.drop", ["id": id]) != nil else { return }
        FileKeeper.shared.released(core)
    }
    func undo(_ area: CraftArea, _ core: CoreStore) {
        stop()
        let all = Set(list(area, core).map { $0["batch"].str })
        for b in all { core.perform("labs.queue.undo", ["batch": b]) }
        FileKeeper.shared.released(core)
        batch[area.rawValue] = nil; refused = []; said = nil
    }
    func finish(_ area: CraftArea) { batch[area.rawValue] = nil; refused = []; said = nil }
}

/// Una cartella da guardare, solo se la persona la sceglie. Si guarda all'apertura di «Importa documenti»; i file restano dov'erano.
@MainActor enum DocFolder {
    private static func key(_ a: CraftArea) -> String { "docs.folder.\(a.rawValue)" }
    static func url(_ a: CraftArea) -> URL? {
        guard let d = UserDefaults.standard.data(forKey: key(a)) else { return nil }
        var old = false
        return try? URL(resolvingBookmarkData: d, options: [], relativeTo: nil, bookmarkDataIsStale: &old)
    }
    static func set(_ u: URL?, _ a: CraftArea) {
        UserDefaults.standard.set(u.flatMap { try? $0.bookmarkData() }, forKey: key(a)); UserDefaults.standard.removeObject(forKey: key(a) + ".seen")
    }
    /// Porta nella coda i file nuovi dall'ultima volta. Quelli già visti non tornano, nemmeno se la persona li ha tolti dall'elenco; quelli che non si
    /// sono potuti leggere o salvare sì.
    static func bring(_ a: CraftArea, _ core: CoreStore) {
        guard let dir = url(a), let all = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey], options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]) else { return }
        var seen = Set(UserDefaults.standard.stringArray(forKey: key(a) + ".seen") ?? [])
        var new: [(url: URL, mark: String)] = []
        for u in all.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]), v.isRegularFile == true, v.isSymbolicLink != true,
                  u.pathExtension.lowercased() == "zip" || DocQueue.sort(u.lastPathComponent, a) != nil else { continue }
            let mark = "\(u.lastPathComponent)|\(v.contentModificationDate?.timeIntervalSince1970 ?? 0)"
            if !seen.contains(mark) { new.append((u, mark)) }
        }
        guard !new.isEmpty else { return }
        let lost = DocQueue.shared.take(new.map(\.url), area: a, core: core)
        seen.formUnion(new.filter { !lost.contains($0.url) }.map(\.mark))
        UserDefaults.standard.set(Array(seen), forKey: key(a) + ".seen")
    }
}
#endif
