#if os(macOS)
import AppKit

/// Il nome interno dell'app è cambiato prima della prima uscita e macOS lega a quel nome le preferenze: lingua, ordine dei
/// riquadri, segnali già visti. Alla prima apertura si riprendono da lì, una volta sola; quelle vecchie restano dove sono.
enum MacOldPreferences {
    static let old = "it.wellcraft.desk.dev", mark = "desk.preferences.from"

    static func bringOver() {
        guard !CraftLaunch.isTrial, !CraftLaunch.capture, !CraftLaunch.args.contains("--demo"), let new = Bundle.main.bundleIdentifier, new == "eu.wellcraft.desk" else { return }
        copy(UserDefaults.standard.persistentDomain(forName: old) ?? [:], into: .standard, having: UserDefaults.standard.persistentDomain(forName: new) ?? [:])
    }

    /// Ciò che la persona ha già scelto col nome nuovo non si tocca.
    static func copy(_ from: [String: Any], into d: UserDefaults, having now: [String: Any]) {
        guard now[mark] == nil else { return }
        for (k, v) in from where now[k] == nil { d.set(v, forKey: k) }
        d.set(old, forKey: mark)
    }
}

/// Copia dell'archivio prima che una versione diversa dell'app lo apra: aprendolo, il nucleo può cambiarne le tabelle
/// (core/src/store.rs, `migrate`) e la versione di prima non lo leggerebbe più.
/// Sta in «Copie»: «Cancella tutto» toglie anche questa cartella (DataFiles.wipe).
enum MacArchiveCopy {
    private static let prefix = "prima-dell-aggiornamento-"
    private struct Failure: Error {}

    /// Da chiamare prima di toccare `CoreStore.shared`.
    @MainActor static func beforeOpening() {
        guard !CraftLaunch.args.contains("--demo"), !CraftLaunch.capture, !CraftLaunch.isTrial || DeskUpdates.isTest else { return }
        let db = URL(fileURLWithPath: CraftLaunch.value("--db") ?? CraftLaunch.defaultDatabase)
        let dir = db.deletingLastPathComponent().appendingPathComponent("Copie", isDirectory: true)
        let mark = dir.appendingPathComponent(".ultima-versione")
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        let last = try? String(contentsOf: mark, encoding: .utf8)
        guard last != build else { return }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: db.path) { try copy(db, in: dir, from: last ?? "0") }
            try build.write(to: mark, atomically: true, encoding: .utf8)
            prune(dir)
        } catch {
            if DeskUpdates.isTest { print("COPIA non riuscita"); fflush(stdout); exit(75) }
            let a = NSAlert()
            a.messageText = L10n.s("Non riesco a fare una copia dei tuoi dati")
            a.informativeText = L10n.s("Questa versione può cambiare l'archivio, e prima ne serve una copia. Libera spazio sul disco e riapri WellCraft.")
            a.addButton(withTitle: L10n.s("Esci"))
            a.addButton(withTitle: L10n.s("Apri senza copia"))
            if a.runModal() == .alertFirstButtonReturn { exit(0) }
        }
    }

    /// Copia coerente anche con il WAL pieno o con il server MCP collegato: la fa SQLite, non una copia di file.
    private static func copy(_ db: URL, in dir: URL, from build: String) throws {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd-HHmmss"
        let name = "\(prefix)\(build.filter(\.isNumber))-\(f.string(from: Date())).sqlite"
        let part = dir.appendingPathComponent(name + ".parziale")
        defer { for end in ["", "-shm", "-wal"] { try? FileManager.default.removeItem(at: URL(fileURLWithPath: part.path + end)) } }
        try sqlite([db.path, ".timeout 5000", ".backup '\(part.lastPathComponent)'"], in: dir)
        guard try sqlite([part.path, "PRAGMA journal_mode = DELETE; PRAGMA quick_check;"], in: dir).hasSuffix("ok") else { throw Failure() }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: part.path)
        try FileManager.default.moveItem(at: part, to: dir.appendingPathComponent(name))
    }

    @discardableResult
    private static func sqlite(_ args: [String], in dir: URL) throws -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        p.arguments = ["-batch", "-bail", "-init", "/dev/null"] + args
        p.currentDirectoryURL = dir; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        try p.run()
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Failure() }
        return String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Come per le altre copie: restano le 5 più recenti; delle altre si tolgono quelle con più di 90 giorni.
    private static func prune(_ dir: URL) {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey]
        let all = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(keys))) ?? []).compactMap { u -> (URL, Date)? in
            guard u.lastPathComponent.hasPrefix(prefix), u.pathExtension == "sqlite", let v = try? u.resourceValues(forKeys: keys),
                  v.isRegularFile == true, let d = v.contentModificationDate else { return nil }
            return (u, d)
        }.sorted { $0.1 > $1.1 }
        for (u, d) in all.dropFirst(5) where d < Date().addingTimeInterval(-90 * 86_400) { try? FileManager.default.removeItem(at: u) }
    }
}
#endif
