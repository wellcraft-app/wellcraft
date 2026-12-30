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

    /// Cartella da esportare: `wellcraft.json` più foto e documenti con gli stessi nomi. Solo i file di `only`: quelli con una voce.
    static func package(dump: Data, root: URL, only: Set<String>) throws -> FileWrapper {
        let top = FileWrapper(directoryWithFileWrappers: [:])
        top.addRegularFile(withContents: dump, preferredFilename: dumpName)
        for f in attachments(in: root) where only.contains(path(f)) {
            var dir = top
            for part in f.folder.split(separator: "/").map(String.init) {
                if let d = dir.fileWrappers?[part] { dir = d } else {
                    let d = FileWrapper(directoryWithFileWrappers: [:]); d.preferredFilename = part
                    dir.addFileWrapper(d); dir = d
                }
            }
            let w = try FileWrapper(url: f.url); w.preferredFilename = f.name
            dir.addFileWrapper(w)
        }
        return top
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

    /// «Cancella tutto»: toglie foto, documenti e copie. Solo queste cartelle, mai la radice (lì c'è l'archivio).
    /// Restituisce le cartelle che non è riuscita a togliere.
    static func wipe(in root: URL) -> [String] {
        (personal + copies).filter { name in
            let u = root.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: u.path) else { return false }
            return (try? FileManager.default.removeItem(at: u)) == nil
        }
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
