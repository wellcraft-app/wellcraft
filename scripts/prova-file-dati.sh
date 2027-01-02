#!/bin/sh
# Prova di DataFiles.swift (esporta, rimetti, cancella) su cartelle temporanee e con file inventati. Non apre archivi.
set -eu
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cat > "$T/main.swift" <<'S'
import Foundation
// Nell'app sta in Core.swift.
struct CoreFailure: Error { let code: String, message: String }
var bad = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "OK  " : "NO  ") + what); if !ok { bad += 1 } }
let fm = FileManager.default
let base = URL(fileURLWithPath: CommandLine.arguments[1])
let a = base.appendingPathComponent("a"), b = base.appendingPathComponent("b"), out = base.appendingPathComponent("esportato")
func put(_ root: URL, _ path: String, _ text: String) {
    let u = root.appendingPathComponent(path)
    try! fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! Data(text.utf8).write(to: u)
}
func text(_ root: URL, _ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
put(a, "wellcraft.sqlite", "archivio"); put(a, "Foto/1.jpg", "foto"); put(a, "Salute/Documenti/2.pdf", "referto inventato")
put(a, "Copie/x.json", "copia"); put(a, "Copia locale/copia-cifrata.wcenc", "copia"); put(a, "Foto/sotto/3.jpg", "no"); put(a, "Altro/4.txt", "non mio")
try! fm.createSymbolicLink(at: a.appendingPathComponent("Foto/link.jpg"), withDestinationURL: a.appendingPathComponent("wellcraft.sqlite"))

put(a, "Foto/sciolta.jpg", "senza una voce")
let own: Set = ["Foto/1.jpg", "Salute/Documenti/2.pdf"]
check(DataFiles.attachments(in: a).map(\.name) == ["1.jpg", "sciolta.jpg", "2.pdf"], "solo i file veri, niente sottocartelle né collegamenti")
try! DataFiles.package(dump: Data("{}".utf8), root: a, only: own).wrapper.write(to: out, options: .atomic, originalContentsURL: nil)
check(text(out, "wellcraft.json") == "{}" && text(out, "Foto/1.jpg") == "foto" && text(out, "Salute/Documenti/2.pdf") == "referto inventato", "l'esportazione contiene dati, foto e documenti")
check(text(out, "Foto/sciolta.jpg") == nil && text(a, "Foto/sciolta.jpg") != nil, "un file senza una voce non esce, e resta dov'è")
put(out, "Foto/altrui.jpg", "senza una voce")
put(b, "Foto/1.jpg", "già qui")
var other = ""; do { try DataFiles.restore(from: out, to: b, only: own) } catch { other = (error as? CoreFailure)?.code ?? "" }
check(other == "other_file" && text(b, "Foto/altrui.jpg") == nil && text(b, "Foto/1.jpg") == "già qui" && text(b, "Salute/Documenti/2.pdf") == "referto inventato", "si rimette ciò che manca, senza sostituire e senza file che nessuna voce usa")
// Una cartella preparata da altri: solo immagini e PDF, o «Apri» farebbe partire un programma.
let m = base.appendingPathComponent("manomessa"), m2 = base.appendingPathComponent("m2")
for f in ["Documenti/d.csv", "Documenti/x.command", "Foto/t.txt", "Foto/a.jpg", "Foto/b.HEIC", "Salute/Documenti/c.PDF", "Foto/x.command", "Foto/x.app", "Foto/senza", "Salute/Documenti/x.terminal", "Salute/Documenti/x.html", "Salute/Documenti/x.svg"] { put(m, f, "inventato") }
check(try! DataFiles.restore(from: m, to: m2, only: Set(DataFiles.attachments(in: m).map(DataFiles.path))) == 4 && DataFiles.attachments(in: m2).map(\.name) == ["a.jpg", "b.HEIC", "c.PDF", "d.csv"], "da una cartella importata entrano solo immagini e PDF")
// Un'esportazione con voci e file, tutto inventato.
let dump: [String: Any] = ["format": "wellcraft", "tables": [
    "progress_photos": [["date": "2026-12-01", "path": "Foto/x.jpg"]], "documents": [["title": "Referto inventato", "file_path": "r.pdf"]],
    "area_docs": [["title": "Nota", "file_path": "n.txt"], ["title": "Programma", "file_path": "p.command"], ["title": "Assente", "file_path": "no.pdf"], ["title": "Fuori", "file_path": "../x.pdf"]],
    "doc_queue": [["title": "In arrivo", "area": "health", "state": "new", "file_path": "r.pdf"], ["title": "Già visto", "area": "health", "state": "done", "file_path": "v.pdf"]]] as [String: Any]]
func row(_ d: [String: Any], _ t: String, _ c: String) -> String { ((d["tables"] as? [String: Any])?[t] as? [[String: Any]])?.first?[c] as? String ?? "" }
func names(in r: URL) -> [String] { DataFiles.attachments(in: r).map(DataFiles.path).sorted() }
let parcel = base.appendingPathComponent("pacco")
for f in ["Foto/x.jpg", "Foto/estranea.jpg", "Documenti/n.txt", "Documenti/p.command", "Salute/Documenti/r.pdf"] { put(parcel, f, f) }
check(Set(DataFiles.named(dump).keys) == ["Foto/x.jpg", "Salute/Documenti/r.pdf", "Documenti/n.txt", "Documenti/p.command", "Documenti/no.pdf"], "i file che i dati nominano")
let q = base.appendingPathComponent("q"); var d1 = dump
let first = try! DataFiles.bring(from: parcel, to: q, dump: &d1)
check(names(in: q) == ["Documenti/n.txt", "Foto/x.jpg", "Salute/Documenti/r.pdf"] && first.missing.sorted() == ["Assente", "Programma"], "entrano solo i file con una voce e di tipo ammesso; si dice chi manca")
check(NSDictionary(dictionary: d1).isEqual(to: dump) && (try! DataFiles.bring(from: parcel, to: q, dump: &d1)).put.isEmpty, "gli stessi file non si raddoppiano e i nomi restano")
let q2 = base.appendingPathComponent("q2"); put(q2, "Salute/Documenti/r.pdf", "di prima"); put(q2, "Foto/x.jpg", "di prima"); var d2 = dump
let second = try! DataFiles.bring(from: parcel, to: q2, dump: &d2)
let newDoc = row(d2, "documents", "file_path"), newPhoto = row(d2, "progress_photos", "path")
check(text(q2, "Salute/Documenti/r.pdf") == "di prima" && newDoc != "r.pdf" && text(q2, "Salute/Documenti/" + newDoc) == "Salute/Documenti/r.pdf" && row(d2, "doc_queue", "file_path") == newDoc, "stesso nome, altro contenuto: nome nuovo, e le voci lo seguono")
check(text(q2, "Foto/x.jpg") == "di prima" && newPhoto.hasPrefix("Foto/") && text(q2, newPhoto) == "Foto/x.jpg", "lo stesso per le foto")
DataFiles.takeBack(second.put)
check(names(in: q2) == ["Foto/x.jpg", "Salute/Documenti/r.pdf"], "se i dati non si sostituiscono, gli allegati appena messi vanno via")
let q3 = base.appendingPathComponent("q3"); put(q3, "Salute", "un file al posto della cartella"); var d3 = dump, stopped = false
do { _ = try DataFiles.bring(from: parcel, to: q3, dump: &d3) } catch { stopped = true }
check(stopped && names(in: q3).isEmpty, "un allegato che non si copia ferma tutto, e non resta niente a metà")
let shut = parcel.appendingPathComponent("Salute/Documenti").path
try! fm.setAttributes([.posixPermissions: 0], ofItemAtPath: shut); stopped = false; var d4 = dump
do { _ = try DataFiles.bring(from: parcel, to: base.appendingPathComponent("q4"), dump: &d4) } catch { stopped = true }
let part = try! DataFiles.package(dump: Data("{}".utf8), root: parcel, only: Set(DataFiles.named(dump).keys))
try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shut)
check(stopped && DataFiles.closed(in: parcel).isEmpty, "una cartella che non si legge non è vuota: non si importa")
check(part.missing == ["Salute/Documenti/r.pdf", "Documenti/no.pdf"], "l'esportazione dice che cosa manca")
check(DataFiles.list(["f", "a", "b", "c", "d", "e"]).hasPrefix("a, b, c, d, e"), "elenco corto")
check(DataFiles.wipe(in: a).isEmpty && DataFiles.attachments(in: a).isEmpty && text(a, "Copie/x.json") == nil && text(a, "Copia locale/copia-cifrata.wcenc") == nil, "cancella foto, documenti e copie")
check(text(a, "wellcraft.sqlite") == "archivio" && text(a, "Altro/4.txt") == "non mio", "non tocca altro nella stessa cartella")
check(DataFiles.wipe(in: a).isEmpty, "cancellare due volte non è un errore")
// Una cancellazione interrotta: all'avvio dopo vanno via i file che c'erano, e solo quelli.
let w = base.appendingPathComponent("w")
check(DataFiles.pendingWipe(in: w) == nil, "senza segno non c'è niente da riprendere")
for f in ["Foto/1.jpg", "Foto/2.jpg", "Salute/Documenti/3.pdf", "Copie/x.json", "Copia locale/y.wcenc", "Conversazioni IA/z.json", "Conversazioni IA/z/allegati/4.pdf"] { put(w, f, "inventato") }
put(w, "wellcraft.sqlite", "archivio")
try! fm.createSymbolicLink(at: w.appendingPathComponent("Documenti"), withDestinationURL: m)
check(DataFiles.startWipe(.here, relay: "", in: w)?.files.count == 7, "il segno conta i file, e non segue una cartella che porta altrove")
// Intanto uno era già andato via, uno è stato sostituito con lo stesso nome e uno è nuovo.
try! fm.removeItem(at: w.appendingPathComponent("Foto/1.jpg")); try! Data("di dopo".utf8).write(to: w.appendingPathComponent("Foto/2.jpg"), options: .atomic); put(w, "Foto/nuova.jpg", "di dopo")
try! fm.setAttributes([.immutable: true], ofItemAtPath: w.appendingPathComponent("Copie/x.json").path)
let found = DataFiles.pendingWipe(in: w)!
check(found.step == .begun && found.how == .here && DataFiles.finishWipe(found, in: w) == ["Copie"], "un file bloccato si dice")
check(text(w, "Foto/2.jpg") == "di dopo" && text(w, "Foto/nuova.jpg") == "di dopo" && text(w, "wellcraft.sqlite") == "archivio" && text(m, "Documenti/d.csv") != nil, "ciò che è arrivato dopo resta, e non si tocca altro")
check(text(w, "Salute/Documenti/3.pdf") == nil && ["Copia locale", "Conversazioni IA", "Salute/Documenti"].allSatisfy { !fm.fileExists(atPath: w.appendingPathComponent($0).path) }, "documenti, copie e conversazioni di prima vanno via")
try! fm.setAttributes([.immutable: false], ofItemAtPath: w.appendingPathComponent("Copie/x.json").path)
check(DataFiles.finishWipe(DataFiles.pendingWipe(in: w)!, in: w).isEmpty && text(w, "Copie/x.json") == nil, "la volta dopo si riesce")
DataFiles.endWipe(in: w); check(DataFiles.pendingWipe(in: w) == nil, "alla fine il segno si toglie")
var outside = found; outside.files = ["../fuori.txt": 1, "Foto/../wellcraft.sqlite": (try! fm.attributesOfItem(atPath: w.appendingPathComponent("wellcraft.sqlite").path)[.systemFileNumber] as! NSNumber).uint64Value]
check(DataFiles.finishWipe(outside, in: w).isEmpty && text(w, "wellcraft.sqlite") == "archivio", "un segno manomesso non esce dalle cartelle")
for n in ["..", ".", "../wellcraft.sqlite", "a/b", "a\\b", ""] { check(DataFiles.safeName(n) == nil, "nome rifiutato: «\(n)»") }
check(DataFiles.safeName("ABC-1.pdf") == "ABC-1.pdf" && DataFiles.safePhoto("Foto/1.jpg") == "1.jpg" && DataFiles.safePhoto("Foto/../x") == nil && DataFiles.safePhoto("x.jpg") == nil, "nomi normali accettati")
// Copie. Nomi e date inventati.
let now = Date()
func copy(_ root: URL, _ name: String, _ days: Double) {
    put(root, "Copie/\(name)", "copia")
    try! fm.setAttributes([.modificationDate: now.addingTimeInterval(-days * 86_400)], ofItemAtPath: root.appendingPathComponent("Copie/\(name)").path)
}
func names(_ root: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: root.appendingPathComponent("Copie").path)) ?? []).sorted() }
let c = base.appendingPathComponent("c")
check(DataFiles.pruneCopies(in: c, now: now).isEmpty, "nessuna cartella: niente da fare")
for i in 1...5 { copy(c, "prima-dell-importazione-v\(i).json", 400 + Double(i)) }
check(DataFiles.pruneCopies(in: c, now: now).isEmpty && names(c).count == 5, "cinque copie vecchissime restano tutte")
copy(c, "prima-dei-dati-di-prova-n.json", 1); copy(c, "prima-dell-importazione-89.json", 89); copy(c, "prima-dell-importazione-91.json", 91)
copy(c, "mio-file.json", 900); copy(c, "prima-dell-importazione-x.txt", 900); put(c, "Copie/prima-dell-importazione-dir.json/x", "cartella")
try! fm.createSymbolicLink(at: c.appendingPathComponent("Copie/prima-dell-importazione-link.json"), withDestinationURL: a.appendingPathComponent("wellcraft.sqlite"))
check(DataFiles.pruneCopies(in: c, now: now).sorted() == ["prima-dell-importazione-v3.json", "prima-dell-importazione-v4.json", "prima-dell-importazione-v5.json"], "si tolgono solo quelle oltre le 5 e oltre i 90 giorni")
check(names(c) == ["mio-file.json", "prima-dei-dati-di-prova-n.json", "prima-dell-importazione-89.json", "prima-dell-importazione-91.json", "prima-dell-importazione-dir.json", "prima-dell-importazione-link.json", "prima-dell-importazione-v1.json", "prima-dell-importazione-v2.json", "prima-dell-importazione-x.txt"], "non tocca altri file, cartelle o collegamenti")
check(text(a, "wellcraft.sqlite") == "archivio", "l'archivio resta")
check(DataFiles.pruneCopies(in: c, now: now).isEmpty, "una seconda volta non toglie altro")
let d = base.appendingPathComponent("d")
for i in 1...7 { copy(d, "prima-dell-importazione-\(i).json", 10) }
check(DataFiles.pruneCopies(in: d, now: now).isEmpty && names(d).count == 7, "sette copie recenti restano tutte")
let e = base.appendingPathComponent("e")
copy(e, "prima-dell-importazione-sola.json", 2000)
check(DataFiles.pruneCopies(in: e, now: now, keep: 0).isEmpty && names(e).count == 1, "l'ultima resta sempre")
let g = base.appendingPathComponent("g"), h = base.appendingPathComponent("h")
for i in 1...7 { copy(h, "prima-dell-importazione-\(i).json", 200) }
try! fm.createDirectory(at: g, withIntermediateDirectories: true)
try! fm.createSymbolicLink(at: g.appendingPathComponent("Copie"), withDestinationURL: h.appendingPathComponent("Copie"))
check(DataFiles.pruneCopies(in: g, now: now).isEmpty && names(h).count == 7, "una cartella che è un collegamento non si tocca")
// Prima di togliere un file si guarda se una copia dei dati lo nomina.
let k = base.appendingPathComponent("k")
check(DataFiles.uncopied(["Foto/x.jpg"], in: k) == ["Foto/x.jpg"], "senza copie non lo nomina nessuno")
put(k, "Copie/prima-dell-importazione-1.json", "{\"path\":\"Foto\\/x.jpg\"}")
check(DataFiles.uncopied(["Foto/x.jpg", "Foto/y.jpg"], in: k) == ["Foto/y.jpg"], "una copia nomina il primo, non il secondo")
try! fm.setAttributes([.posixPermissions: 0], ofItemAtPath: k.appendingPathComponent("Copie/prima-dell-importazione-1.json").path)
check(DataFiles.uncopied(["Foto/y.jpg"], in: k).isEmpty, "una copia che non si legge vale come se li nominasse tutti")
put(k, "Foto/y.jpg", "foto")
check(DataFiles.remove(k.appendingPathComponent("Foto/y.jpg")) && text(k, "Foto/y.jpg") == nil && DataFiles.remove(k.appendingPathComponent("Foto/y.jpg")), "togliere un file che non c'è più non è un errore")
put(k, "Foto/z.jpg", "foto"); try! fm.setAttributes([.immutable: true], ofItemAtPath: k.appendingPathComponent("Foto/z.jpg").path)
check(!DataFiles.remove(k.appendingPathComponent("Foto/z.jpg")), "un file bloccato si dice")
try! fm.setAttributes([.immutable: false], ofItemAtPath: k.appendingPathComponent("Foto/z.jpg").path)
exit(bad == 0 ? 0 : 1)
S
swiftc -o "$T/prova" apple/App/DataFiles.swift "$T/main.swift"
"$T/prova" "$T/dati"
