import Foundation
import UniformTypeIdentifiers

// File accanto all'archivio: foto dei progressi, documenti di Salute, copie di sicurezza.
// Servono per esportare davvero tutto, per rimetterlo e per cancellarlo.
// Solo librerie di sistema: si prova da solo con `scripts/prova-file-dati.sh`, su cartelle temporanee.

enum DataFiles {
    /// Cartelle con i file della persona. Nell'archivio resta solo il nome relativo.
    static let personal = ["Foto", "Salute/Documenti", documents]
    /// Documenti di Allenamento e Nutrizione: anche testi e tabelle, che l'app mostra da sé senza aprirli in un altro programma.
    static let documents = "Documenti"
    static func isText(_ url: URL) -> Bool { ["txt", "csv"].contains(url.pathExtension.lowercased()) }
    /// Copie dei dati fatte dall'app accanto all'archivio.
    static let copies = ["Copie", "Copia locale"]
    static let dumpName = "wellcraft.json"

    /// Nome di file senza cartelle. Un nome che viene da un file importato o da un altro dispositivo non deve poter
    /// uscire dalla sua cartella («../wellcraft.sqlite»).
    static func safeName(_ name: String?) -> String? {
        guard let name, !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\\"), !name.contains("\0") else { return nil }
        return name
    }

    /// Un'immagine o un PDF: ciò che l'app mette in quelle cartelle. Un altro file, aperto col suo programma, potrebbe partire
    /// («foto.command») o contenere codice (un .svg si apre nel browser).
    static func viewable(_ url: URL) -> Bool {
        guard let t = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
        return t.conforms(to: .pdf) || t.conforms(to: .image) && !t.conforms(to: .svg)
    }

    /// Come `safeName`, per i percorsi «Foto/xxxx.jpg».
    static func safePhoto(_ relative: String) -> String? {
        relative.hasPrefix("Foto/") ? safeName(String(relative.dropFirst(5))) : nil
    }

    /// I file della persona: cartella, nome, indirizzo. Solo file veri: niente sottocartelle, niente collegamenti.
    static func attachments(in root: URL) -> [(folder: String, name: String, url: URL)] {
        personal.flatMap { folder -> [(folder: String, name: String, url: URL)] in
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
            let urls = (try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent(folder), includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
            return urls.compactMap { u in
                guard let v = try? u.resourceValues(forKeys: keys), v.isRegularFile == true, v.isSymbolicLink != true, safeName(u.lastPathComponent) != nil else { return nil }
                return (folder, u.lastPathComponent, u)
            }.sorted { $0.name < $1.name }
        }
    }

    /// Il percorso di un file come lo scrive il nucleo: «Foto/xxxx.jpg».
    static func path(_ f: (folder: String, name: String, url: URL)) -> String { f.folder + "/" + f.name }

    /// Toglie un file. Vero se non c'è più, anche perché non c'era.
    static func remove(_ url: URL) -> Bool {
        (try? FileManager.default.removeItem(at: url)) != nil || (try? FileManager.default.attributesOfItem(atPath: url.path)) == nil
    }

    /// Di questi file, quelli che nessuna copia dei dati nomina. Con una copia si torna indietro: senza i suoi file si tornerebbe
    /// a metà. Una copia che non si legge vale come se li nominasse tutti.
    static func uncopied(_ paths: [String], in root: URL) -> [String] {
        let dir = root.appendingPathComponent("Copie", isDirectory: true)
        guard !paths.isEmpty, FileManager.default.fileExists(atPath: dir.path) else { return paths }
        guard let all = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return [] }
        var left = paths
        for u in all where u.pathExtension.lowercased() == "json" && !left.isEmpty {
            guard let d = try? Data(contentsOf: u, options: .mappedIfSafe) else { return [] }
            left.removeAll { d.range(of: Data(($0 as NSString).lastPathComponent.utf8)) != nil }
        }
        return left
    }

    /// Le nostre cartelle che ci sono ma non si leggono: non valgono come vuote.
    static func closed(in root: URL) -> [String] {
        personal.filter { folder in
            let u = root.appendingPathComponent(folder)
            return FileManager.default.fileExists(atPath: u.path) && (try? FileManager.default.contentsOfDirectory(atPath: u.path)) == nil
        }
    }

    /// Dove i dati nominano un file: tabella, colonna, cartella. Le stesse di `PLACES` in core/src/files.rs.
    private static let places = [("documents", "file_path", "Salute/Documenti"), ("area_docs", "file_path", documents), ("progress_photos", "path", "Foto")]
    /// Passa ogni voce di un'esportazione che ha un file: il suo percorso, la riga e la colonna in cui sta scritto.
    private static func each(_ dump: inout [String: Any], _ f: (String, inout [String: Any], String) -> Void) {
        guard var tables = dump["tables"] as? [String: Any] else { return }
        func visit(_ table: String, _ col: String, _ folder: ([String: Any]) -> String?) {
            guard var rows = tables[table] as? [[String: Any]] else { return }
            for i in rows.indices {
                guard let d = folder(rows[i]), let v = rows[i][col] as? String, let n = safeName(d == "Foto" && v.hasPrefix("Foto/") ? String(v.dropFirst(5)) : v) else { continue }
                f(d + "/" + n, &rows[i], col)
            }
            tables[table] = rows
        }
        for (table, col, folder) in places { visit(table, col) { _ in folder } }
        visit("doc_queue", "file_path") { $0["state"] as? String == "done" ? nil : $0["area"] as? String == "health" ? "Salute/Documenti" : documents }
        dump["tables"] = tables
    }
    /// I file che i dati nominano, ognuno con le parole per riconoscerlo: il titolo, o la data di una foto.
    static func named(_ dump: [String: Any]) -> [String: String] {
        var copy = dump, out: [String: String] = [:]
        each(&copy) { p, r, _ in out[p] = ["title", "date"].compactMap { r[$0] as? String }.first { !$0.isEmpty } ?? p }
        return out
    }

    /// Cartella da esportare: `wellcraft.json` più foto e documenti con gli stessi nomi. Solo i file di `only`: quelli con una voce.
    /// `missing`: quelli che qui non ci sono o non si leggono. Non fermano gli altri, ma si dice quali.
    static func package(dump: Data, root: URL, only: Set<String>) throws -> (wrapper: FileWrapper, missing: Set<String>) {
        let top = FileWrapper(directoryWithFileWrappers: [:])
        var missing = only
        top.addRegularFile(withContents: dump, preferredFilename: dumpName)
        for f in attachments(in: root) where only.contains(path(f)) {
            guard let w = try? FileWrapper(url: f.url, options: .immediate) else { continue }
            var dir = top
            for part in f.folder.split(separator: "/").map(String.init) {
                if let d = dir.fileWrappers?[part] { dir = d } else {
                    let d = FileWrapper(directoryWithFileWrappers: [:]); d.preferredFilename = part
                    dir.addFileWrapper(d); dir = d
                }
            }
            w.preferredFilename = f.name
            dir.addFileWrapper(w)
            missing.remove(path(f))
        }
        return (top, missing)
    }

    /// Un nome dato dall'app: un UUID, o le sue 32 cifre senza trattini, come li scrive Windows 1.0.0.
    private static func given(_ path: String) -> Bool {
        let n = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return UUID(uuidString: n) != nil || n.count == 32 && n.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    /// Mette accanto all'archivio foto e documenti di una cartella esportata, PRIMA che i dati si sostituiscano: se qualcosa non riesce si toglie
    /// ciò che si è messo, e non è cambiato nulla. La cartella può averla preparata chiunque: solo file con una voce e di tipo ammesso. Uno che c'è
    /// già con lo stesso nome e un altro contenuto resta: quello nuovo prende un nome nuovo, e la sua voce in `dump` lo segue.
    /// Uno che nella cartella manca, mentre qui c'è un file con lo stesso nome: è di un'altra voce, e quella importata non deve aprirlo. Prende un nome
    /// libero e risulta senza file. Se qui la stessa voce (`own`: percorso e titolo) ha già quel file, è il suo e resta. Resta anche con un altro
    /// titolo se il nome è dell'app (`given`): lo dà a un file solo, quindi è lo stesso documento, rinominato qui.
    /// Restituisce i file messi e i titoli di quelli che nella cartella non ci sono.
    static func bring(from package: URL, to root: URL, dump: inout [String: Any], own: [String: String] = [:]) throws -> (put: [URL], missing: [String]) {
        let fm = FileManager.default
        guard closed(in: package).isEmpty else {
            throw CoreFailure(code: "files", message: String(localized: "Non riesco a leggere le foto e i documenti della cartella: non è stato importato nulla."))
        }
        let here = Dictionary(attachments(in: package).map { (path($0), $0) }, uniquingKeysWith: { a, _ in a })
        var put: [URL] = [], missing: [String] = [], renamed: [String: String] = [:]
        do {
            for (p, title) in named(dump).sorted(by: { $0.key < $1.key }) {
                guard let f = here[p], viewable(f.url) || f.folder == documents && isText(f.url) else {
                    if fm.fileExists(atPath: root.appendingPathComponent(p).path) {
                        if own[p] == title || given(p) { continue }
                        let ext = (p as NSString).pathExtension
                        renamed[p] = UUID().uuidString + (ext.isEmpty ? "" : "." + ext)
                    }
                    missing.append(title); continue
                }
                let dir = root.appendingPathComponent(f.folder, isDirectory: true)
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                var dest = dir.appendingPathComponent(f.name)
                if fm.fileExists(atPath: dest.path) {
                    if fm.contentsEqual(atPath: dest.path, andPath: f.url.path) { continue }
                    let new = UUID().uuidString + "." + f.url.pathExtension
                    dest = dir.appendingPathComponent(new); renamed[p] = new
                }
                put.append(dest)
                try fm.copyItem(at: f.url, to: dest)
                protect(dest)
            }
        } catch {
            takeBack(put)
            throw CoreFailure(code: "files", message: String(localized: "Non riesco a copiare le foto e i documenti della cartella: non è stato importato nulla. Libera un po’ di spazio e riprova."))
        }
        if !renamed.isEmpty {
            each(&dump) { p, r, col in
                guard let n = renamed[p] else { return }
                r[col] = (r[col] as? String)?.hasPrefix("Foto/") == true ? "Foto/" + n : n
            }
        }
        return (put, missing)
    }
    /// I dati non si sono sostituiti: gli allegati appena messi si tolgono.
    static func takeBack(_ put: [URL]) { for u in put { try? FileManager.default.removeItem(at: u) } }

    /// Titoli in fila, i primi cinque e quanti altri.
    static func list(_ titles: [String]) -> String {
        let some = titles.sorted().prefix(5).joined(separator: ", ")
        return titles.count > 5 ? some + " " + String(localized: "e altri \(titles.count - 5)") : some
    }

    /// Copia foto e documenti da una cartella esportata: solo immagini e PDF (e testi fra i documenti di area), la cartella può averla preparata chiunque. Non sostituisce mai un file che c'è già. Entrano solo i file di `only`: le voci appena importate. Restituisce quanti ne ha copiati. Se di uno c'era già
    /// una copia diversa, gli altri entrano lo stesso e alla fine lo dice: l'importazione non è completa.
    @discardableResult
    static func restore(from package: URL, to root: URL, only: Set<String>) throws -> Int {
        let fm = FileManager.default
        var n = 0, other = 0
        for f in attachments(in: package) where only.contains(path(f)) && (viewable(f.url) || f.folder == documents && isText(f.url)) {
            let dir = root.appendingPathComponent(f.folder, isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = dir.appendingPathComponent(f.name)
            if fm.fileExists(atPath: dest.path) { if !fm.contentsEqual(atPath: dest.path, andPath: f.url.path) { other += 1 }; continue }
            try fm.copyItem(at: f.url, to: dest)
            protect(dest)
            n += 1
        }
        if other > 0 { throw CoreFailure(code: "other_file", message: String(localized: "\(other) file con lo stesso nome hanno un contenuto diverso. Sono rimasti quelli che c’erano già.")) }
        return n
    }

    /// Solo sul Mac: le conversazioni con la tua IA.
    static let talks = "Conversazioni IA"
    private static let wiped = personal + copies + [talks]

    /// «Cancella tutto»: toglie foto, documenti, copie e conversazioni. Solo queste cartelle, mai la radice (lì c'è l'archivio).
    /// Restituisce le cartelle che non è riuscita a togliere. `keep`: i file di righe scritte dopo la richiesta di un altro dispositivo.
    static func wipe(in root: URL, keep: Set<String> = []) -> [String] {
        wiped.filter { name in
            let u = root.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: u.path) else { return false }
            if keep.contains(where: { $0.hasPrefix(name + "/") }), (try? FileManager.default.attributesOfItem(atPath: u.path)[.type] as? FileAttributeType) == .typeDirectory {
                let inside = FileManager.default.enumerator(atPath: u.path)?.allObjects as? [String] ?? []
                let stuck = inside.filter { number(u.appendingPathComponent($0)) != nil && !keep.contains(name + "/" + $0) && !remove(u.appendingPathComponent($0)) }
                for p in inside.sorted(by: { $0.count > $1.count }) { rmdir(u.appendingPathComponent(p).path) }
                return !stuck.isEmpty
            }
            return (try? FileManager.default.removeItem(at: u)) == nil
        }
    }

    // MARK: Cancellazione interrotta

    /// Il segno di una cancellazione, in un file accanto all'archivio: si scrive prima di cominciare e si toglie alla fine. Se l'app
    /// si chiude in mezzo, all'avvio si riprende da qui; senza segno l'avvio non toglie niente.
    struct Wipe: Codable {
        /// Solo qui, ovunque, o chiesta da un altro dispositivo.
        enum How: String, Codable { case here, everywhere, asked }
        /// `begun`: i dati potrebbero esserci ancora. `erased`: cancellati. `files`: restano solo i file.
        enum Step: String, Codable { case begun, erased, files }
        var how: How
        var step: Step
        var relay: String
        /// I file che c'erano, ognuno col suo numero sul disco: un file messo dopo ne ha un altro, anche con lo stesso nome.
        var files: [String: UInt64]
    }

    private static func mark(_ root: URL) -> URL { root.appendingPathComponent("cancellazione-in-corso.json") }

    /// `nil` se il segno non si scrive (disco pieno): si cancella lo stesso, ma dopo un'interruzione non si riprende.
    static func startWipe(_ how: Wipe.How, step: Wipe.Step = .begun, relay: String, in root: URL) -> Wipe? {
        var files: [String: UInt64] = [:]
        for folder in wiped {
            let dir = root.appendingPathComponent(folder, isDirectory: true)
            // Una cartella che è un collegamento porta altrove: lì non si guarda.
            guard (try? FileManager.default.attributesOfItem(atPath: dir.path)[.type] as? FileAttributeType) == .typeDirectory,
                  let all = FileManager.default.enumerator(atPath: dir.path) else { continue }
            for case let p as String in all { if let n = number(dir.appendingPathComponent(p)) { files[folder + "/" + p] = n } }
        }
        let w = Wipe(how: how, step: step, relay: relay, files: files)
        return saveWipe(w, in: root) ? w : nil
    }

    @discardableResult
    static func saveWipe(_ w: Wipe, in root: URL) -> Bool {
        guard let d = try? JSONEncoder().encode(w) else { return false }
        return (try? d.write(to: mark(root), options: .atomic)) != nil
    }

    static func pendingWipe(in root: URL) -> Wipe? {
        (try? Data(contentsOf: mark(root))).flatMap { try? JSONDecoder().decode(Wipe.self, from: $0) }
    }

    static func endWipe(in root: URL) { _ = remove(mark(root)) }

    /// Il numero del file sul disco; `nil` se non c'è o se è una cartella.
    private static func number(_ u: URL) -> UInt64? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: u.path), a[.type] as? FileAttributeType != .typeDirectory else { return nil }
        return (a[.systemFileNumber] as? NSNumber)?.uint64Value
    }

    /// Dei file che c'erano, quelli che ci sono ancora e sono gli stessi.
    static func remaining(_ w: Wipe, in root: URL) -> [String] {
        w.files.filter { path, n in
            wiped.contains { path.hasPrefix($0 + "/") } && !path.components(separatedBy: "/").contains("..") && number(root.appendingPathComponent(path)) == n
        }.map(\.key)
    }

    /// Toglie i file rimasti di una cancellazione, e solo quelli. Restituisce le cartelle in cui non c'è riuscita.
    static func finishWipe(_ w: Wipe, in root: URL, keep: Set<String> = []) -> [String] {
        let stuck = remaining(w, in: root).filter { !keep.contains($0) && !remove(root.appendingPathComponent($0)) }
        for folder in wiped {
            let dir = root.appendingPathComponent(folder, isDirectory: true)
            let inside = (FileManager.default.enumerator(atPath: dir.path)?.allObjects as? [String] ?? []).sorted { $0.count > $1.count }
            // `rmdir` toglie solo una cartella vuota.
            for p in inside { rmdir(dir.appendingPathComponent(p).path) }
            rmdir(dir.path)
        }
        return wiped.filter { folder in stuck.contains { $0.hasPrefix(folder + "/") } }
    }

    /// Le copie in chiaro fatte dall'app prima di sostituire i dati. Qualunque altro file nella cartella non è suo.
    private static let copyPrefixes = ["prima-dell-importazione-", "prima-dei-dati-di-prova-", "prima-di-collegare-"]

    /// Restano le 5 copie più recenti; delle altre si tolgono quelle con più di 90 giorni. Elimina file veri:
    /// solo quelli con il nome dato dall'app, mai cartelle o collegamenti, e mai se non si legge la data.
    /// Restituisce i nomi tolti.
    @discardableResult
    static func pruneCopies(in root: URL, now: Date = Date(), keep: Int = 5, days: Double = 90) -> [String] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
        let dir = root.appendingPathComponent("Copie", isDirectory: true)
        // La cartella stessa potrebbe essere un collegamento: in quel caso i file sono altrove e non si toccano.
        guard (try? FileManager.default.attributesOfItem(atPath: dir.path)[.type] as? FileAttributeType) == .typeDirectory else { return [] }
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
        let copies = urls.compactMap { u -> (url: URL, date: Date)? in
            let n = u.lastPathComponent
            guard n.hasSuffix(".json"), copyPrefixes.contains(where: n.hasPrefix), let v = try? u.resourceValues(forKeys: keys),
                  v.isRegularFile == true, v.isSymbolicLink != true, let d = v.contentModificationDate else { return nil }
            return (u, d)
        }.sorted { $0.date > $1.date }
        let limit = now.addingTimeInterval(-days * 86_400)
        return copies.dropFirst(max(keep, 1)).filter { $0.date < limit }.compactMap {
            (try? FileManager.default.removeItem(at: $0.url)) == nil ? nil : $0.url.lastPathComponent
        }
    }

    /// Su iPhone il file non si legge finché il telefono è bloccato.
    static func protect(_ url: URL) {
        #if os(iOS)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        #endif
    }

    /// Riepiloghi, PDF e calendari preparati per condividerli: dopo un giorno non servono più. Solo iPhone, dove la
    /// cartella temporanea è dell'app; sul Mac è in comune con altri programmi e non si tocca.
    static func cleanTemporary() {
        #if os(iOS)
        let fm = FileManager.default
        let old = Date().addingTimeInterval(-86_400)
        for u in (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            guard ["pdf", "ics"].contains(u.pathExtension.lowercased()) || u.lastPathComponent.hasPrefix("wellcraft-import-") || u.lastPathComponent.hasPrefix("wellcraft-condividi-"),
                  let d = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d < old else { continue }
            try? fm.removeItem(at: u)
        }
        #endif
    }
}
