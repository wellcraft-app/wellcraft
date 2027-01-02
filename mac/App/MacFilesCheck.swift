#if DEBUG && os(macOS)
import SwiftUI
import AppKit

/// File rimasti sul disco (`FileKeeper`): eliminati, bloccati, sciolti, nominati da una copia. Tutto inventato, nella cartella di prova.
extension MacDeskCheck {
    static func looseFiles() async {
        let fm = FileManager.default, keeper = FileKeeper.shared
        let root = AreaDocs.folder(core).deletingLastPathComponent(), docs = AreaDocs.folder(core)
        func on(_ n: String) -> Bool { fm.fileExists(atPath: docs.appendingPathComponent(n).path) }
        func put(_ n: String) { try? fm.createDirectory(at: docs, withIntermediateDirectories: true); try? Data("inventato".utf8).write(to: docs.appendingPathComponent(n)) }
        func add(_ title: String) -> (id: Int, file: String)? {
            let u = fm.temporaryDirectory.appendingPathComponent(title + ".csv"); try? Data("esercizio;serie\nPanca;3".utf8).write(to: u); defer { try? fm.removeItem(at: u) }
            guard let id = try? AreaDocs.add(u, area: .training, core) else { return nil }
            return (id, core.get("docs.get", ["id": id])["file_path"].str)
        }
        func lock(_ n: String, _ on: Bool) { try? fm.setAttributes([.immutable: on], ofItemAtPath: docs.appendingPathComponent(n).path) }

        check("con un archivio di prova non parte da solo", MoreData.filesRoot(core) == nil && !keeper.check(core))
        // I dati di prova fermano il controllo: i file sono quelli di prima.
        put("di-prima.csv"); check("dati di prova: non tocca niente", keeper.check(core, root: root) && on("di-prima.csv") && keeper.held == nil)
        try? fm.removeItem(at: docs.appendingPathComponent("di-prima.csv"))
        // Un'importazione vera (gli stessi dati) toglie quel blocco.
        guard let d = try? core.call("system.export_all"), (try? core.run("system.import_all", d.dict)) != nil else { return check("importazione dei dati di prova", false) }

        guard let a = add("piano inventato"), let b = add("scheda inventata"), let c = add("appunti inventati") else { return check("tre documenti", false) }
        check("i file con una voce restano", keeper.check(core, root: root) && [a, b, c].allSatisfy { on($0.file) })

        // Eliminato dalla persona: finché si può annullare resta, poi va via subito.
        UndoCenter.shared.remove(core, "docs.delete", ["id": a.id], name: "piano inventato"); keeper.check(core, root: root)
        check("eliminato: finché si può annullare il file resta", on(a.file))
        UndoCenter.shared.close(core); await wait(); check("eliminato: poi il file va via subito", !on(a.file))

        // Bloccato: si dice, e si riprova.
        lock(b.file, true); core.failure = nil
        UndoCenter.shared.remove(core, "docs.delete", ["id": b.id], name: "scheda inventata"); UndoCenter.shared.close(core); await wait()
        check("un file che non si toglie si dice", on(b.file) && core.failure?.code == "files"); snap("file-bloccato"); core.failure = nil; await wait()
        lock(b.file, false); check("e al controllo dopo va via", keeper.check(core, root: root) && !on(b.file) && core.failure == nil)

        // Senza una voce e senza un segno: non va via mai da solo, si mostra (le 24 ore e il riavvio li prova il nucleo).
        put("sciolto-1.csv"); keeper.check(core, root: root); keeper.check(core, root: root)
        check("un file che c'era già resta e si mostra", on("sciolto-1.csv") && keeper.held?.files.map(\.path) == ["Documenti/sciolto-1.csv"])

        // Tanti sciolti: niente da soli, si dicono, e la persona sceglie. Quello nominato da una copia resta.
        for i in 2...6 { put("sciolto-\(i).csv") }
        core.perform("docs.delete", ["id": c.id]) // senza passare da «Annulla»: è chiesto
        let copies = root.appendingPathComponent("Copie"); try? fm.createDirectory(at: copies, withIntermediateDirectories: true)
        check("tanti: non toglie nessuno di quelli, solo il documento eliminato", keeper.check(core, root: root) && (1...6).allSatisfy { on("sciolto-\($0).csv") } && !on(c.file) && keeper.held?.count == 6)
        LooseFiles.trialRoot = root; nav.show(.moreHome); await wait(1); nav.open(.transfer); await wait(1); snap("file-sciolti")
        let every = String(localized: "Elimina tutti e \(6) i file"), old = L10n.s("Elimina questi file")
        check("tanti: l'avviso è in «Importa ed esporta»", has(String(localized: "Accanto all'archivio ci sono file che nessuna voce usa: \(6). WellCraft non li toglie da solo, perché potrebbero servirti.")))
        check("tanti: cinque righe, poi «Mostra tutti»", has(String(localized: "Mostra tutti: \(6)")) && has(L10n.s("Esporta…")))
        check("tanti: con l'elenco chiuso non si eliminano tutti", !has(every) && !has(old))
        await press(String(localized: "Mostra tutti: \(6)")); await wait(1); snap("file-sciolti-tutti")
        check("tanti: aperto l'elenco, il pulsante dice quanti", has(every) && !has(String(localized: "Mostra tutti: \(6)")))
        await press(every); await wait(1)
        check("tanti: prima chiede", (1...6).allSatisfy { on("sciolto-\($0).csv") })
        await answer(L10n.s("Annulla")); check("tanti: «Annulla» non toglie niente", (1...6).allSatisfy { on("sciolto-\($0).csv") } && keeper.held != nil)
        await press(every); await wait(1); await answer(every); await wait(1)
        check("tanti: con il sì vanno via, e l'avviso anche", (1...6).allSatisfy { !on("sciolto-\($0).csv") } && !has(every)); snap("file-sciolti-dopo")

        // Importazione: i file di prima restano e si mostrano. Confermati, restano finché una copia li nomina, poi vanno via.
        guard let e = add("scheda di prima"), let f = add("scheda che resta") else { return check("altri due documenti", false) }
        let copy = copies.appendingPathComponent("prima-dell-importazione-prova.json")
        guard var next = try? core.call("system.export_all").dict, let raw = try? JSONSerialization.data(withJSONObject: next), (try? raw.write(to: copy)) != nil else { return check("la copia si scrive", false) }
        if var tables = next["tables"] as? [String: Any], let rows = tables["area_docs"] as? [[String: Any]] { tables["area_docs"] = rows.filter { $0["file_path"] as? String != e.file }; next["tables"] = tables }
        _ = try? core.run("system.import_all", next)
        check("importazione: il file di prima resta e si mostra", keeper.check(core, root: root) && on(e.file) && on(f.file) && keeper.held?.files.map(\.path) == ["Documenti/" + e.file])
        check("importazione: confermato, resta finché una copia lo nomina", keeper.check(core, root: root, asked: keeper.held?.files ?? []) && on(e.file) && keeper.held == nil)
        try? fm.removeItem(at: copy); check("importazione: tolta la copia va via, l'altro resta", keeper.check(core, root: root) && !on(e.file) && on(f.file))

        // Due voci con lo stesso file: eliminandone una, togliendolo o sostituendolo, resta; va via con l'ultima.
        LooseFiles.trialRoot = core.databaseURL.deletingLastPathComponent() // i documenti di Salute stanno accanto all'archivio
        let shared = "insieme-inventato.pdf", at = MacHealthFiles.directory.appendingPathComponent(shared), new = fm.temporaryDirectory.appendingPathComponent("altro-inventato.pdf")
        for u in [at, new] { try? Data("%PDF-1.4 inventato".utf8).write(to: u) }; defer { try? fm.removeItem(at: new) }
        func there() -> Bool { fm.fileExists(atPath: at.path) }
        func doc(_ i: Int) -> [String: Any] {
            var d: [String: Any] = ["title": "Insieme inventato \(i)", "kind": "Referto", "date": core.today, "file_path": shared, "file_type": "pdf"]
            d["id"] = core.perform("health.documents.save", d)?["id"].int; d["file_path"] = nil; d["file_type"] = nil
            return d
        }
        func id(_ d: [String: Any]) -> Int { d["id"] as? Int ?? 0 }
        let same = (1...4).map(doc)
        check("file in comune: eliminata una voce resta", HealthDelete.document(id(same[0])).run(core) && there())
        var off = HealthFilePick(); off.remove(); check("file in comune: «Togli il file» da una voce, resta", off.save(core, same[1], old: shared) && there())
        var other = HealthFilePick(); other.choose(new); check("file in comune: sostituito in una voce, resta", other.save(core, same[2], old: shared) && there())
        check("file in comune: eliminata l'ultima va via", HealthDelete.document(id(same[3])).run(core) && !there())
        for d in same[1...2] { _ = HealthDelete.document(id(d)).run(core) }
        LooseFiles.trialRoot = nil
    }
    private static func answer(_ s: String) async {
        func find(_ v: NSView) -> NSButton? { (v as? NSButton).flatMap { $0.title == s ? $0 : nil } ?? v.subviews.lazy.compactMap(find).first }
        if let b = main?.attachedSheet?.contentView.flatMap(find) { b.performClick(nil) } else { check("trovo «\(s)» nell'avviso", false) }
        await wait()
    }
}
#endif
