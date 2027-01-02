import SwiftUI
import Compression
import UniformTypeIdentifiers

// Allenamento B: importazione di un programma da CSV, XLSX o JSON. Il parsing e le regole stanno nel nucleo
// (training.import.parse / training.import.commit); qui si legge il file e, per XLSX, si estraggono le righe dallo zip.

// MARK: - Lettura di un file XLSX (zip + XML) con la sola libreria di sistema

enum LibXLSX {
    struct Failure: Error { let message: String }

    /// Righe del primo foglio come testo; le celle vuote sono stringhe vuote.
    static func rows(from data: Data) throws -> [[String]] {
        let entries = try zipEntries(data)
        guard let sheetName = Workbook.first(entries) ?? entries.keys.filter({ $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") })
            .sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }).first, let sheet = entries[sheetName] else {
            throw Failure(message: "Il file non sembra una cartella di lavoro Excel (.xlsx): non trovo nessun foglio.")
        }
        let strings = entries["xl/sharedStrings.xml"].map { SharedStrings.parse($0) } ?? []
        let parser = SheetParser(strings: strings)
        let xml = XMLParser(data: sheet)
        xml.delegate = parser
        guard xml.parse() else { throw Failure(message: "Il foglio Excel è danneggiato e non si può leggere.") }
        return parser.rows
    }

    /// Il primo foglio che si vede in Excel: l'ordine è quello di `workbook.xml`, non il numero nel nome del file.
    private final class Workbook: NSObject, XMLParserDelegate {
        static let links = "xl/_rels/workbook.xml.rels"
        private var sheets: [String] = [], targets: [String: String] = [:]
        static func first(_ entries: [String: Data]) -> String? {
            guard let book = entries["xl/workbook.xml"], let rels = entries[links] else { return nil }
            let w = Workbook()
            for d in [book, rels] { let x = XMLParser(data: d); x.delegate = w; guard x.parse() else { return nil } }
            guard let t = w.sheets.first.flatMap({ w.targets[$0] }) else { return nil }
            let path = t.hasPrefix("/") ? String(t.dropFirst()) : "xl/" + t
            return entries[path] == nil ? nil : path
        }
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            switch name.split(separator: ":").last {
            case "sheet": if a["state"] ?? "visible" == "visible", let id = a.first(where: { $0.key.hasSuffix(":id") })?.value { sheets.append(id) }
            case "Relationship": if let id = a["Id"], let t = a["Target"] { targets[id] = t }
            default: break
            }
        }
    }

    // MARK: zip

    private static let maxUnpacked = 50 * 1024 * 1024
    /// Le colonne che Excel può avere (fino a XFD).
    fileprivate static let maxColumns = 16_384
    /// Anche contando le vuote: poche celle lontane, ripetute su molte righe, riempirebbero la memoria.
    fileprivate static let maxCells = 1_000_000

    private static func u16(_ d: Data, _ o: Int) -> Int { Int(d[d.startIndex + o]) | Int(d[d.startIndex + o + 1]) << 8 }
    private static func u32(_ d: Data, _ o: Int) -> Int { u16(d, o) | u16(d, o + 2) << 16 }

    /// Nome → contenuto non compresso, per le sole voci con metodo 0 (memorizzato) o 8 (deflate).
    private static func zipEntries(_ d: Data) throws -> [String: Data] {
        let bad = Failure(message: "Il file non è un .xlsx valido (archivio zip non leggibile).")
        guard d.count > 22, d[d.startIndex] == 0x50, d[d.startIndex + 1] == 0x4B else { throw bad }
        var eocd = -1
        var i = d.count - 22
        while i >= max(0, d.count - 65_600) {
            if u32(d, i) == 0x0605_4B50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw bad }
        let count = u16(d, eocd + 10)
        var p = u32(d, eocd + 16)
        var out: [String: Data] = [:]
        var total = 0
        for _ in 0..<count {
            guard p + 46 <= d.count, u32(d, p) == 0x0201_4B50 else { throw bad }
            let method = u16(d, p + 10), comp = u32(d, p + 20), raw = u32(d, p + 24)
            let nl = u16(d, p + 28), el = u16(d, p + 30), cl = u16(d, p + 32), local = u32(d, p + 42)
            guard p + 46 + nl + el + cl <= d.count else { throw bad }
            let name = String(decoding: d[(d.startIndex + p + 46)..<(d.startIndex + p + 46 + nl)], as: UTF8.self)
            p += 46 + nl + el + cl
            guard name.hasPrefix("xl/"), name.hasSuffix(".xml") || name == Workbook.links else { continue }
            guard local + 30 <= d.count, u32(d, local) == 0x0403_4B50 else { throw bad }
            let start = local + 30 + u16(d, local + 26) + u16(d, local + 28)
            guard start + comp <= d.count else { throw bad }
            let body = d[(d.startIndex + start)..<(d.startIndex + start + comp)]
            // La dimensione la dichiara il file: una scheda vera sta molto sotto. Vale anche per le voci non compresse, che
            // possono puntare tutte agli stessi dati.
            total += method == 0 ? comp : raw
            guard total <= maxUnpacked else { throw bad }
            if method == 0 { out[name] = Data(body) }
            else if method == 8 {
                guard let inflated = inflate(Data(body), size: raw) else { throw bad }
                out[name] = inflated
            }
        }
        return out
    }

    private static func inflate(_ src: Data, size: Int) -> Data? {
        if size == 0 { return Data() }
        var dst = Data(count: size)
        let n = dst.withUnsafeMutableBytes { (d: UnsafeMutableRawBufferPointer) -> Int in
            src.withUnsafeBytes { (s: UnsafeRawBufferPointer) -> Int in
                compression_decode_buffer(d.bindMemory(to: UInt8.self).baseAddress!, size, s.bindMemory(to: UInt8.self).baseAddress!, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        return n == size ? dst : nil
    }

    // MARK: xml

    private final class SharedStrings: NSObject, XMLParserDelegate {
        var list: [String] = []
        private var cur = ""
        private var inT = false
        private var skip = 0
        static func parse(_ d: Data) -> [String] {
            let p = SharedStrings(); let x = XMLParser(data: d); x.delegate = p; x.parse(); return p.list
        }
        func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            if e == "si" { cur = "" }
            if e == "rPh" { skip += 1 }
            if e == "t" { inT = true }
        }
        func parser(_ parser: XMLParser, foundCharacters s: String) { if inT, skip == 0 { cur += s } }
        func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            if e == "t" { inT = false }
            if e == "rPh" { skip -= 1 }
            if e == "si" { list.append(cur) }
        }
    }

    private final class SheetParser: NSObject, XMLParserDelegate {
        let strings: [String]
        var rows: [[String]] = []
        private var row: [String] = []
        private var col = 0
        private var type = ""
        private var text = ""
        private var inV = false
        private var inT = false
        private var cells = 0
        init(strings: [String]) { self.strings = strings }

        private func column(_ ref: String) -> Int {
            var n = 0
            for c in ref.uppercased().unicodeScalars where c.value >= 65 && c.value <= 90 {
                n = n * 26 + Int(c.value - 64)
                if n > LibXLSX.maxColumns { return LibXLSX.maxColumns }
            }
            return max(0, n - 1)
        }
        func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            switch e {
            case "row": row = []
            case "c": col = a["r"].map(column) ?? row.count; type = a["t"] ?? ""; text = ""
            case "v": inV = true
            case "t": inT = true
            default: break
            }
        }
        func parser(_ parser: XMLParser, foundCharacters s: String) { if inV || inT { text += s } }
        func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            switch e {
            case "v": inV = false
            case "t": inT = false
            case "c":
                cells += max(0, col - row.count) + 1
                guard col < LibXLSX.maxColumns, cells <= LibXLSX.maxCells else { parser.abortParsing(); return }
                while row.count < col { row.append("") }
                var value = text
                // Un rimando a un testo che non c'è non è un valore: tenerlo farebbe dell'indice 42 un carico di 42 kg.
                if type == "s", !text.isEmpty {
                    guard let i = Int(text.trimmingCharacters(in: .whitespaces)), strings.indices.contains(i) else { parser.abortParsing(); return }
                    value = strings[i]
                }
                row.append(value)
            case "row": rows.append(row)
            default: break
            }
        }
    }
}

// MARK: - Importazione

private struct LibRowInfo {
    var line = 0
    var errors: [String] = []
    var suggestions: [(id: Int, name: String)] = []
    var skip = false
    var create = false
    var fixed = false
}

struct LibImportPanel: View {
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var picking = false
    @State private var error: String?
    @State private var draft: LibDraft?
    /// La risposta di `training.import.parse` per il file aperto.
    @State private var file = J(nil)
    @State private var info: [UUID: LibRowInfo] = [:]
    @State private var fileName = ""
    @State private var editing: LibPreview.LibEditTarget?
    /// La riga com'era all'apertura della modifica.
    @State private var opened: LibDraftEx?
    @State private var undo: LibUndo?
    @State private var templating = false

    private static let template = "Giorno;Esercizio;Serie;Ripetizioni;RIR;Carico;Recupero\nSpinta A;Panca piana;4;8;2;60;120\nSpinta A;Croci ai cavi;3;12-15;2;15;60\nTirata A;Lat machine;4;8-10;2;55;90\n"
    private static var xlsx: UTType { UTType("org.openxmlformats.spreadsheetml.sheet") ?? UTType(filenameExtension: "xlsx") ?? .data }

    private func status(_ e: LibDraftEx) -> (ok: Bool, note: String) {
        let i = info[e.id] ?? LibRowInfo()
        if i.skip { return (true, "Riga saltata") }
        if e.exerciseId == nil && !i.create { return (false, "Esercizio non in catalogo") }
        let other = i.errors.filter { $0 != "Esercizio non in catalogo" && $0 != "Esercizio mancante" }
        if !other.isEmpty && !i.fixed { return (false, other.map { L10n.core($0) }.joined(separator: ", ")) }
        if i.create && e.exerciseId == nil { return (true, L10n.s("Sarà creato come esercizio nuovo · ") + e.summary) }
        return (true, e.summary)
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 12) {
            if let error {
                LibMessage(icon: "alert", title: "Non riesco a leggere il file", text: error, action: "Scegli un altro file", run: { self.error = nil; picking = true }, isError: true)
            } else if draft == nil {
                LibCard {
                    Text("Importa da un file").taFont(16, .semibold).tracking(-0.512)
                    Text("CSV, XLSX o JSON. Prima di salvare vedi l’anteprima e correggi le righe che non tornano.").taFont(15).foregroundStyle(t.sub).padding(.top, 4)
                    LibButton(title: "Scegli un file", icon: "upload") { picking = true }.padding(.top, 12)
                    LibButton(title: "Scarica un modello CSV", style: .secondary, icon: "doc") { templating = true }.padding(.top, 8)
                        .fileExporter(isPresented: $templating, document: LibTextDocument(text: Self.template), contentType: .commaSeparatedText, defaultFilename: "modello-programma") { _ in }
                }
                LibCard {
                    Text("Come preparare il file").taFont(16, .semibold).tracking(-0.512)
                    Text("La prima riga contiene le intestazioni: Giorno, Esercizio, Serie, Ripetizioni (anche 8-10), RIR, Carico, Recupero. Giorno, RIR, Carico e Recupero sono facoltativi. I nomi degli esercizi si confrontano con il catalogo.")
                        .taFont(15).foregroundStyle(t.sub).padding(.top, 4)
                }
            }
            if let d = draft { preview(d, t) }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .json, .plainText, .tabSeparatedText, Self.xlsx], allowsMultipleSelection: false) { r in
            switch r {
            case .success(let urls): if let u = urls.first { read(u) }
            case .failure(let e): error = String(localized: "Non riesco ad aprire il file: \(e.localizedDescription)")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .libOpenSearch)) { _ in router.show("cerca") }
    }

    private func read(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { error = "Il file non si può leggere: controlla che sia ancora lì e non sia protetto."; return }
        let ext = url.pathExtension.lowercased()
        fileName = url.deletingPathExtension().lastPathComponent
        var args: [String: Any] = ["name": fileName]
        switch ext {
        case "xlsx":
            do { args["format"] = "rows"; args["rows"] = try LibXLSX.rows(from: data) }
            catch let e as LibXLSX.Failure { error = e.message; return } catch { self.error = "Il file Excel non si può leggere."; return }
        case "json":
            guard let text = String(data: data, encoding: .utf8) else { error = "Il file JSON non è in codifica UTF-8."; return }
            args["format"] = "json"; args["text"] = text
        case "csv", "txt", "tsv":
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1) else {
                error = "Non riconosco la codifica del testo del file."; return
            }
            args["format"] = "csv"; args["text"] = text
        case "xls":
            error = "Il formato .xls (Excel 97–2003) non è supportato: salvalo come .xlsx o CSV da Excel."; return
        default:
            error = String(localized: "Il formato «.\(ext)» non è supportato. Usa CSV, XLSX o JSON."); return
        }
        do {
            let r = try core.call("training.import.parse", args)
            var d = LibDraft(name: r["name"].str)
            d.goal = r["goal"].string ?? L10n.s("Massa")
            d.readPlan(r)
            var infos: [UUID: LibRowInfo] = [:]
            d.days = r["days"].array.map { day -> LibDraftDay in
                // Palestra e giorni della settimana arrivano dal JSON di WellCraft: qui si tengono fino al salvataggio.
                let on = day["weekdays"].raw is [Any] ? day["weekdays"].array.compactMap(\.int) : day["weekdays"].str.split(separator: ",").compactMap { Int($0) }
                return LibDraftDay(name: day["name"].str, isRest: day["kind"].str == "rest", gym: day["gym"].string, weekdays: on, weekdaysMine: !on.isEmpty, exercises: day["exercises"].array.map { row in
                    let e = LibDraftEx(row)
                    infos[e.id] = LibRowInfo(line: row["line"].int ?? 0, errors: row["errors"].array.map(\.str),
                                             suggestions: row["suggestions"].array.map { ($0["id"].int ?? 0, $0["name"].str) })
                    return e
                })
            }
            d.perWeek = d.days.filter { !$0.isRest }.count
            d.open = nil
            draft = d; file = r; info = infos; error = nil
        } catch let e as CoreFailure { error = e.message } catch { self.error = "Importazione non riuscita." }
    }

    @ViewBuilder private func preview(_ d: LibDraft, _ t: CraftTheme) -> some View {
        let all = d.days.flatMap(\.exercises)
        let skipped = all.filter { info[$0.id]?.skip == true }.count
        let bad = all.filter { !status($0).ok }.count
        let ready = all.count - skipped - bad
        LibCard {
            Text("Anteprima di «\(fileName)»").taFont(16, .semibold).tracking(-0.512)
            Text("\(ready) \(ready == 1 ? L10n.s("riga pronta") : L10n.s("righe pronte"))" + (bad > 0 ? String(localized: " · \(bad) da correggere") : "") + (skipped > 0 ? " · \(skipped) \(skipped == 1 ? L10n.s("saltata") : L10n.s("saltate"))" : ""))
                .taFont(15).foregroundStyle(bad > 0 ? Color(hex: scheme == .dark ? 0xFFB4AB : 0xB3261E) : t.sub).padding(.top, 2)
            LibField(label: "Nome", text: Binding(get: { draft?.name ?? "" }, set: { draft?.name = $0 }), prompt: "Scheda importata").padding(.top, 4)
        }
        ForEach(d.days.indices, id: \.self) { di in
            let day = d.days[di]
            LibTitle(text: day.name, count: day.exercises.count == 1 ? L10n.s("1 riga") : "\(day.exercises.count) righe").padding(.top, 6)
            LibCard(pad: libTight) {
                LibRows(items: day.exercises.map { e in
                    let s = status(e)
                    let i = info[e.id] ?? LibRowInfo()
                    return LibRowItem(
                        id: e.id.uuidString,
                        lead: AnyView(CraftIcon(name: i.skip ? "x" : (s.ok ? "check" : "alert"), size: 18)
                            .foregroundStyle(s.ok ? t.libTrain : Color(hex: scheme == .dark ? 0xFFB4AB : 0xB3261E)).frame(width: 32, height: 32)),
                        title: e.name.isEmpty ? String(localized: "Riga \(i.line) senza nome") : e.name, sub: s.note,
                        trailing: AnyView(rowMenu(e, di, i)),
                        action: i.skip ? nil : { opened = e; editing = LibPreview.LibEditTarget(day: day.id, ex: e.id) })
                })
            }
        }
        LibButton(title: ready == 1 ? L10n.s("Importa 1 riga") : String(localized: "Importa \(ready) righe"), action: { commit(d) }).padding(.top, 8)
            .disabled(bad > 0 || ready == 0).opacity(bad > 0 || ready == 0 ? 0.4 : 1)
        if bad > 0 { Text("Correggi, sostituisci o salta le righe segnate prima di importare.").taFont(13).foregroundStyle(t.sub).padding(.horizontal, 5) }
        LibUndoBar(undo: $undo, days: d.days.map(\.id)) { u in if var d = draft { u.restore(&d); draft = d } }.padding(.horizontal, -TAMeasure.margin).padding(.top, 8)
        LibButton(title: "Scegli un altro file", style: .secondary) { draft = nil; info = [:]; picking = true }
            .sheet(item: $editing) { target in
                LibExerciseEditSheet(draft: Binding(get: { draft ?? d }, set: { draft = $0 }), target: target, removed: { undo = $0 }, confirmed: { info[target.ex]?.fixed = true })
                    .environmentObject(core)
                    .onDisappear {
                        // Aperta e chiusa senza cambiare un valore: resta da correggere.
                        if let was = opened, let (di, ei) = locate(target.ex), let now = draft?.days[di].exercises[ei], !now.sameNumbers(was) { info[target.ex]?.fixed = true }
                    }
            }
    }

    private func rowMenu(_ e: LibDraftEx, _ di: Int, _ i: LibRowInfo) -> some View {
        Menu {
            if i.skip {
                Button("Ripristina la riga") { info[e.id]?.skip = false }
            } else {
                if e.exerciseId == nil {
                    ForEach(i.suggestions, id: \.id) { s in
                        Button("Usa «\(L10n.s(s.name))»") { use(e, s.id, s.name) }
                    }
                    Button("Crea «\(e.name)» come esercizio nuovo") { info[e.id]?.create = true }
                    Button("Scegli dal catalogo…") { choose(e) }
                }
                Button("Salta la riga", role: .destructive) { info[e.id]?.skip = true }
            }
        } label: { CraftIcon(name: "dots", size: 21).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .menuStyle(.button).buttonStyle(TAPressStyle()).accessibilityLabel("Azioni per la riga \(e.name)")
    }

    private func use(_ e: LibDraftEx, _ id: Int, _ name: String) {
        guard let (di, ei) = locate(e.id) else { return }
        draft?.days[di].exercises[ei].exerciseId = id
        draft?.days[di].exercises[ei].name = name
    }
    private func locate(_ id: UUID) -> (Int, Int)? {
        guard let d = draft else { return nil }
        for (di, day) in d.days.enumerated() { if let ei = day.exercises.firstIndex(where: { $0.id == id }) { return (di, ei) } }
        return nil
    }
    private func choose(_ e: LibDraftEx) {
        let rowId = e.id
        LibBridge.shared.pick = LibPickRequest(single: true, title: "Scegli l’esercizio") { ids in
            guard let id = ids.first else { return }
            let n = core.get("training.exercises.get", ["id": id])
            if let (di, ei) = locate(rowId) {
                draft?.days[di].exercises[ei].exerciseId = id
                draft?.days[di].exercises[ei].name = n["name"].str
            }
        }
        router.show("cerca")
    }

    private func commit(_ d: LibDraft) {
        var create = false
        let days: [[String: Any]] = d.days.compactMap { day -> [String: Any]? in
            let exs = day.exercises.filter { info[$0.id]?.skip != true }.map { e -> [String: Any] in
                if e.exerciseId == nil { create = true }
                return e.args
            }
            if exs.isEmpty && !day.isRest { return nil }
            var d: [String: Any] = ["name": day.name, "kind": day.isRest ? "rest" : "training", "exercises": exs]
            if let gym = day.gym { d["gym"] = gym }
            if !day.weekdays.isEmpty { d["weekdays"] = day.weekdays }
            return d
        }
        var a: [String: Any] = ["name": d.name.isEmpty ? L10n.s("Scheda importata") : d.name, "goal": d.goal, "days": days, "create_missing": create, "activate": false]
        a.merge(d.planArgs) { x, _ in x }; LibDraft.keepLook(file, in: &a)
        guard let r = core.perform("training.import.commit", a), let id = r["id"].int else { return }
        LibBridge.shared.draft = nil
        LibBridge.shared.programId = id
        draft = nil; info = [:]
        router.open("anteprima")
    }
}

/// Schermata «importa» (anche raggiungibile da sola).
struct LibImportScreen: View {
    var body: some View {
        LibPage(title: "Importa una scheda") { LibImportPanel().padding(.top, 4) }
    }
}
