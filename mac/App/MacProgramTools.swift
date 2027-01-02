import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import UniformTypeIdentifiers

// Importazione da file, esportazione e settimane di un programma. La guida è in MacProgramGuide.swift.
// Comandi del nucleo: training.programs.weeks, training.import.parse / commit, training.export.program.

struct MacImportSheet: View {
    @EnvironmentObject private var core: CoreStore
    /// Una tabella già letta, da un documento riordinato: al posto del file.
    var rows: [[String]]?
    var title = ""
    let done: (Int?) -> Void
    @State private var text = ""
    @State private var format = "csv"
    @State private var fileName = ""
    @State private var name = String(localized: "Scheda importata (nome)")
    @State private var createMissing = false
    @State private var parsed: J?
    /// Le righe da non importare, per posizione: «giorno-riga».
    @State private var skipped: Set<String> = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Importa una scheda").deskType(.big, .semibold)
            if rows == nil { HStack {
                Button("Scegli un file…") { choose() }
                Text(L10n.s(fileName.isEmpty ? L10n.s("CSV (Giorno; Esercizio; Serie; Ripetizioni; RIR; Carico; Recupero) o JSON di WellCraft") : fileName)).deskType(.note).foregroundStyle(DeskSub())
            } } else { Text("Diventa una scheda nuova. Quella di adesso resta attiva finché non la cambi tu.").deskType(.note).foregroundStyle(DeskSub()) }
            TextField("Nome della scheda", text: $name).accessibilityLabel("Nome della scheda").textFieldStyle(DeskFieldStyle())
            if let error { Text(L10n.s(error)).deskType(.note).foregroundStyle(Color(hex: 0xB3261E)) }
            if let p = parsed {
                let ok = p["rows_ok"].int ?? 0, bad = p["rows_error"].int ?? 0
                Text(verbatim: ok == 1 ? String(localized: "1 riga riconosciuta, \(bad) con problemi") : String(localized: "\(ok) righe riconosciute, \(bad) con problemi")).deskType(.note, .medium).monospacedDigit()
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(p["days"].array.enumerated()), id: \.offset) { di, d in
                            Text(L10n.s(d["name"].str)).deskType(.note, .semibold)
                            ForEach(Array(d["exercises"].array.enumerated()), id: \.offset) { ri, r in
                                let key = "\(di)-\(ri)", off = skipped.contains(key)
                                HStack {
                                    Image(systemName: r["ok"].bool ? "checkmark.circle" : "exclamationmark.triangle").foregroundStyle(r["ok"].bool ? .green : .orange)
                                    Text("\(r["exercise_name"].str) · \(r["sets"].int ?? 0) × \(r["reps_min"].int ?? 0)–\(r["reps_max"].int ?? 0)").deskType(.note).monospacedDigit()
                                    if r["exercise_id"].isNull { Text("non in catalogo").deskType(.note).foregroundStyle(DeskSub()) }
                                    if !r["errors"].array.isEmpty { Text(verbatim: r["errors"].array.map { L10n.core($0.str) }.joined(separator: ", ")).deskType(.note).foregroundStyle(DeskSub()) }
                                    if off { Text("Riga saltata").deskType(.note).foregroundStyle(DeskSub()) }
                                    if off || !r["ok"].bool {
                                        Button(off ? "Ripristina la riga" : "Salta la riga") { skipped.formSymmetricDifference([key]) }
                                            .buttonStyle(.borderless).accessibilityLabel(Text(verbatim: "\(off ? L10n.s("Ripristina la riga") : L10n.s("Salta la riga")): \(r["exercise_name"].str)"))
                                    }
                                }
                            }
                        }
                    }
                }.frame(height: 220)
                Toggle("Crea in libreria gli esercizi che mancano", isOn: $createMissing)
            }
            HStack { Spacer()
                Button("Annulla") { done(nil) }
                Button("Importa") { commit() }.buttonStyle(.deskPrimary).disabled(parsed == nil || (parsed?["rows_ok"].int ?? 0) == 0)
            }
        }.deskUnsaved(parsed != nil && rows == nil).deskSheet(width: 600, pad: 24)
        .onAppear { if rows != nil, parsed == nil { format = "rows"; name = title.isEmpty ? name : title; parse() } }
    }

    private func choose() {
#if os(macOS)
        let p = NSOpenPanel(); p.allowedContentTypes = [.commaSeparatedText, .json, .plainText]; p.allowsMultipleSelection = false
        guard p.runModal() == .OK, let url = p.url else { return }
        read(url)
#else
        PhoneFiles.pick([.commaSeparatedText, .json, .plainText]) { if let u = $0.first { read(u) } }
#endif
    }
    func read(_ url: URL) {
        let t: String
        do { t = try String(contentsOf: url, encoding: .utf8) } catch {
            parsed = nil; text = ""; fileName = url.lastPathComponent
            self.error = String(localized: "Questo file non si legge: serve un CSV o un JSON con testo UTF-8.")
            return
        }
        text = t; fileName = url.lastPathComponent; format = url.pathExtension.lowercased() == "json" ? "json" : "csv"
        name = url.deletingPathExtension().lastPathComponent
        parse()
    }
    private func parse() {
        error = nil; skipped = []
        do {
            var a: [String: Any] = ["format": format, "name": name]
            if let rows { a["rows"] = rows } else { a["text"] = text }
            parsed = try core.run("training.import.parse", a)
            if let n = parsed?["name"].string, !n.isEmpty { name = n }
        } catch let e as CoreFailure { error = e.message; parsed = nil } catch { parsed = nil }
    }
    private func commit() {
        guard let p = parsed else { return }
        let days = p["days"].array.enumerated().map { di, d -> [String: Any] in
            var day = d.dict
            day["exercises"] = d["exercises"].array.enumerated().map { ri, r -> [String: Any] in
                var row = r.dict
                if skipped.contains("\(di)-\(ri)") { row["skip"] = true }
                return row
            }
            return day
        }
        do {
            var a: [String: Any] = ["name": name, "goal": p["goal"].raw ?? NSNull(), "days": days, "create_missing": createMissing]
            for k in ["rep_scheme", "deload", "deload_at", "cycles", "rir_weeks", "rir_sets"] { if let v = p[k].raw { a[k] = v } }
            LibDraft.keepLook(p, in: &a)
            let r = try core.run("training.import.commit", a)
            done(r["id"].int)
        } catch let e as CoreFailure { error = e.message } catch {}
    }
}

/// Tabella delle settimane del ciclo, dal nucleo (`training.programs.weeks`).
struct MacWeeksTable: View {
    @EnvironmentObject private var core: CoreStore
    let scheme: String, deload: Bool, sets: Int, repsMin: Int, repsMax: Int, rir: Int
    /// Altri argomenti del comando: cicli, valori propri dell'esercizio.
    var more: [String: Any] = [:]
    var body: some View {
        let weeks = core.get("training.programs.weeks", ["rep_scheme": scheme, "deload": deload, "sets": sets, "reps_min": repsMin, "reps_max": repsMax, "rir": rir].merging(more) { a, _ in a }).array
        Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 4) {
            GridRow { ForEach(["Settimana", "Serie", "Ripetizioni", "RIR", ""], id: \.self) { Text(L10n.s($0)).deskType(.note).foregroundStyle(DeskSub()) } }
            ForEach(weeks) { w in
                GridRow {
                    Text("\(w["week"].int ?? 0)")
                    Text("\(w["sets"].int ?? 0)")
                    Text("\(w["reps_min"].int ?? 0)–\(w["reps_max"].int ?? 0)")
                    let rirs = w["list"].array.map { $0["rir"].int ?? 0 }
                    Text(L10n.s(Set(rirs).count > 1 ? rirs.map(String.init).joined(separator: ", ") : "\(w["rir"].int ?? 0)"))
                    Text(L10n.s(w["deload"].bool ? "scarico" : "")).foregroundStyle(DeskSub())
                }.deskType(.note).monospacedDigit()
            }
        }
    }
}

enum MacExport {
    /// Chiede al nucleo il testo del programma e lo salva dove sceglie la persona.
    @MainActor static func program(_ core: CoreStore, id: Int, format: String) {
        guard let r = core.perform("training.export.program", ["id": id, "format": format]) else { return }
        save(name: r["filename"].str, text: r["text"].str)
    }
    @MainActor static func history(_ core: CoreStore, format: String) {
        guard let r = core.perform("training.export.history", ["format": format]) else { return }
        save(name: r["filename"].str, text: r["text"].str)
    }
    @MainActor static func save(name: String, text: String) {
#if os(macOS)
        let p = NSSavePanel(); p.nameFieldStringValue = name
        if p.runModal() == .OK, let url = p.url { try? text.write(to: url, atomically: true, encoding: .utf8) }
#else
        _ = PhoneFiles.share(Data(text.utf8), name: name)
#endif
    }
}
