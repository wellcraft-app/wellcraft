import SwiftUI
import PhotosUI
import ImageIO
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

// Allenamento B: peso, misure corporee e foto dei progressi (solo sul dispositivo).

private let kindLabels = ["weight": L10n.s("Peso"), "waist": L10n.s("Vita"), "arm": L10n.s("Braccio"), "thigh": L10n.s("Coscia"), "chest": L10n.s("Petto"), "hips": L10n.s("Fianchi"),
                          "shoulders": L10n.s("Spalle"), "neck": L10n.s("Collo"), "calf": L10n.s("Polpaccio"), "body_fat": L10n.s("Grasso corporeo")]
func kindLabel(_ k: String) -> String { kindLabels[k] ?? k.replacingOccurrences(of: "_", with: " ").capitalizedFirst }
private func unitFor(_ k: String) -> String { k == "weight" ? "kg" : k == "body_fat" ? "%" : "cm" }

/// Le misure salvate in un'altra unità: un peso in libbre si legge e si corregge in chili; le altre tengono la loro unità.
enum LibBody {
    static func value(_ m: J) -> Double? { m["value"].double.map { m["unit"].str == "lb" ? $0 * 0.45359237 : $0 } }
    static func unit(_ m: J?, _ kind: String) -> String { m.map { $0["unit"].str }.flatMap { $0.isEmpty || $0 == "lb" ? nil : $0 } ?? unitFor(kind) }
    /// Ciò che si salva: se il valore non è stato toccato, numero e unità restano quelli scritti.
    static func saved(_ v: Double, _ m: J?, _ kind: String) -> [String: Any] {
        if let m, let was = m["value"].double, !m["unit"].str.isEmpty, v == value(m) { return ["value": was, "unit": m["unit"].str] }
        return ["value": v, "unit": unit(m, kind)]
    }
}

// MARK: - Foto: file in Application Support, percorso relativo nel nucleo

enum LibPhotoStore {
    static var folder: URL {
        let base = CraftLaunch.dataFolder.appendingPathComponent("Foto", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }
    static func url(_ relative: String) -> URL { folder.appendingPathComponent(DataFiles.safePhoto(relative) ?? "assente") }

    /// JPEG ridotto (lato lungo massimo `maxSide`) con l'orientamento già applicato.
    static func jpeg(from data: Data, maxSide: Int = 1600) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                      kCGImageSourceThumbnailMaxPixelSize: maxSide] as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, img, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? out as Data : nil
    }
    static func image(at relative: String, maxSide: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url(relative) as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                            kCGImageSourceThumbnailMaxPixelSize: maxSide] as CFDictionary)
    }
    /// Salva e restituisce il percorso relativo («Foto/xxxx.jpg»).
    static func save(_ data: Data) -> String? {
        guard let jpg = jpeg(from: data) else { return nil }
        let name = UUID().uuidString + ".jpg"
        do { try jpg.write(to: folder.appendingPathComponent(name), options: .atomic) } catch { return nil }
        DataFiles.protect(folder.appendingPathComponent(name))
        return L10n.s("Foto/") + name
    }
    static func remove(_ relative: String) { FileKeeper.remove(url(relative)) }
}

#if os(iOS)
/// Fotocamera di sistema (UIImagePickerController).
struct LibCamera: UIViewControllerRepresentable {
    var onData: (Data?) -> Void
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController(); p.sourceType = .camera; p.delegate = context.coordinator; return p
    }
    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coord { Coord(onData) }
    final class Coord: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onData: (Data?) -> Void
        init(_ f: @escaping (Data?) -> Void) { onData = f }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onData((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.9))
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onData(nil) }
    }
}
#endif

private struct LibThumb: View {
    let path: String
    var size: CGFloat = 96
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        ZStack {
            LibMix(shape: RoundedRectangle(cornerRadius: 13), color: t.libTrain, pct: 0.07, t: t)
            if let cg = LibPhotoStore.image(at: path, maxSide: 320) {
                Image(decorative: cg, scale: 1).resizable().scaledToFill().frame(height: size).clipShape(RoundedRectangle(cornerRadius: 13))
            } else {
                CraftIcon(name: "photo", size: 24).foregroundStyle(t.sub)
            }
        }.frame(height: size).clipShape(RoundedRectangle(cornerRadius: 13))
    }
}

// MARK: - 13. Peso, misure, foto

struct LibMeasures: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var adding = false
    @State private var history: String?
    @State private var showAll = false
    @State private var viewing: J?
    @State private var pickerOn = false
    @State private var item: PhotosPickerItem?
    @State private var importing = false
    @State private var camera = false
    @State private var error: String?

    private var storeName: String {
        #if os(iOS)
        "Solo sul telefono"
        #else
        "Solo su questo Mac"
        #endif
    }
    private var cameraAvailable: Bool {
        #if os(iOS)
        UIImagePickerController.isSourceTypeAvailable(.camera)
        #else
        false
        #endif
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let b = core.get("training.body.summary")
        let latest = b["weight"]["latest"]
        let series = b["weight"]["series"].array
        let measures = b["measures"].array
        let photos = core.get("training.photos.list").array
        let model = LibChartModel.make(values: series.map { LibBody.value($0) ?? 0 }, dates: series.map { $0["date"].str }, steps: [0.5, 1, 2, 5, 10, 25],
                                       format: { LibNum.fixed($0, 1) + " kg" }, name: "Peso")
        LibPage(title: "Peso e misure", trailingIcon: "plus", trailingLabel: "Registra una misura", trailingAction: { adding = true }) {
            QuickWeightCard(latest: latest, today: core.today).padding(.top, 4)
            if latest.isNull && measures.isEmpty {
                LibMessage(icon: "scale", title: "Nessuna misura ancora", text: "Registra il peso e le misure del corpo: qui vedi il grafico nel tempo.",
                           action: "Registra un'altra misura", run: { adding = true }).padding(.top, 12)
            }
            if !latest.isNull {
                LibCard {
                    Text(L10n.s(LibNum.fixed(LibBody.value(latest) ?? 0, 1) + " kg")).taFont(32, .semibold).tracking(-1.28).padding(.top, 4)
                    Text(L10n.s(Fmt.date(latest["date"].str, .medium) + (CraftStore.noHealth || latest["source"].str == "manual" || latest["source"].isNull ? "" : L10n.s(" · da Apple Salute"))))
                        .taFont(15).foregroundStyle(t.sub).padding(.top, 2)
                    if series.count > 1 { LibChart(model: model).padding(.top, 8) }
                    else { Text("Un secondo peso e compare il grafico.").taFont(13).foregroundStyle(t.sub).padding(.top, 8) }
                }.padding(.top, 4)
            }
            if !latest.isNull || !measures.isEmpty {
                LibCard(pad: libTight) {
                    LibRows(items: ([latest.isNull ? nil : LibRowItem(id: "weight", lead: AnyView(LibGlyph(icon: "scale")), title: "Peso", sub: "Tutte le misure",
                                                                      value: LibNum.fixed(LibBody.value(latest) ?? 0, 1) + " kg", chev: true, action: { history = "weight" })]
                                    + measures.map { m in
                        LibRowItem(id: m["kind"].str, lead: AnyView(LibGlyph(icon: "tape")), title: kindLabel(m["kind"].str), sub: Fmt.date(m["date"].str, .medium),
                                   value: "\(Fmt.n(m["value"].double, digits: 1)) \(m["unit"].str)", chev: true, action: { history = m["kind"].str })
                    }).compactMap { $0 })
                }.padding(.top, 12)
            }
            #if os(macOS) || !WC_STORE
            BodyFromHealth().padding(.top, 12)
            #endif
            LibCard {
                HStack(alignment: .firstTextBaseline) {
                    Text("Foto").taFont(20, .semibold).tracking(-0.64)
                    Spacer(minLength: 8)
                    Text(L10n.s(storeName)).taFont(13).foregroundStyle(t.sub)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 3), spacing: 8) {
                    ForEach(showAll ? photos : Array(photos.prefix(5))) { p in
                        Button { viewing = p } label: {
                            VStack(spacing: 4) {
                                LibThumb(path: p["path"].str)
                                Text(L10n.s(Fmt.date(p["date"].str, .short))).taFont(13).foregroundStyle(t.sub)
                            }
                        }.buttonStyle(TAPressStyle()).accessibilityLabel("Foto del \(Fmt.date(p["date"].str, .medium))")
                    }
                    Menu {
                        if cameraAvailable { Button("Scatta una foto") { camera = true } }
                        Button("Scegli dalla libreria") { pickerOn = true }
                        #if os(macOS)
                        Button("Scegli un file…") { importing = true }
                        #endif
                    } label: {
                        VStack(spacing: 4) {
                            ZStack {
                                LibMix(shape: RoundedRectangle(cornerRadius: 13), color: t.libTrain, pct: 0.07, t: t)
                                RoundedRectangle(cornerRadius: 13).strokeBorder(t.edge, style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                                CraftIcon(name: cameraAvailable ? "camera" : "plus", size: 24).foregroundStyle(t.libTrain)
                            }.frame(height: 96)
                            Text("Aggiungi").taFont(13).foregroundStyle(t.sub)
                        }.contentShape(Rectangle())
                    }.menuStyle(.button).buttonStyle(TAPressStyle()).accessibilityLabel("Aggiungi una foto")
                }.padding(.top, 10)
                if photos.count > 5 {
                    Button(L10n.s(showAll ? L10n.s("Mostra meno") : String(localized: "Mostra tutte le \(photos.count) foto"))) { showAll.toggle() }
                        .taFont(15, .semibold).foregroundStyle(t.libTrain).frame(minHeight: 44).buttonStyle(TAPressStyle())
                }
                if photos.isEmpty {
                    Text("Le foto restano in questo archivio, solo su questo dispositivo: non vengono caricate da nessuna parte.").taFont(13).foregroundStyle(t.sub).padding(.top, 6)
                }
            }.padding(.top, 12)
        }
        .sheet(isPresented: $adding) { LibMeasureEditor(entry: nil, kind: nil).environmentObject(core) }
        .sheet(item: Binding(get: { history.map { LibKind(id: $0) } }, set: { history = $0?.id })) { k in LibMeasureHistory(kind: k.id).environmentObject(core) }
        .sheet(item: $viewing) { p in LibPhotoViewer(photo: p).environmentObject(core) }
        .photosPicker(isPresented: $pickerOn, selection: $item, matching: .images)
        .onChange(of: item) { _, new in
            guard let new else { return }
            Task {
                if let data = try? await new.loadTransferable(type: Data.self) { add(data) } else { error = "Non riesco a leggere la foto scelta." }
                item = nil
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image], allowsMultipleSelection: false) { r in
            guard case .success(let urls) = r, let u = urls.first else { return }
            let scoped = u.startAccessingSecurityScopedResource(); defer { if scoped { u.stopAccessingSecurityScopedResource() } }
            if let d = try? Data(contentsOf: u) { add(d) } else { error = "Non riesco ad aprire il file." }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $camera) { LibCamera { data in camera = false; if let data { add(data) } }.ignoresSafeArea() }
        #endif
        .alert("Non è riuscito", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("OK") {} } message: { Text(L10n.s(error ?? "")) }
    }

    private func add(_ data: Data) {
        guard let path = LibPhotoStore.save(data) else { error = "L’immagine non è in un formato che riesco a salvare."; return }
        if core.perform("training.photos.add", ["date": core.today, "path": path]) == nil { LibPhotoStore.remove(path) }
    }
}

private struct LibKind: Identifiable { let id: String }

/// Il peso di oggi in un tocco: parte dall'ultimo valore, si corregge con − e +, un solo «Salva». Nessuna interpretazione.
private struct QuickWeightCard: View {
    let latest: J
    let today: String
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var text = ""
    @State private var seeded = false
    @State private var error: String?

    /// Il peso già salvato e non toccato resta com'è, senza arrotondarlo a ciò che si vede.
    private var value: Double? { LibBody.value(latest).flatMap { text == shown($0) ? $0 : nil } ?? taParse(text) }
    private func shown(_ v: Double) -> String { LibNum.fixed(v, 1) }
    private func nudge(_ d: Double) { text = shown(max(0, ((value ?? LibBody.value(latest) ?? 70) + d) * 10).rounded() / 10) }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let doneToday = latest["date"].str == today
        LibCard(current: true) {
            Text(L10n.s(doneToday ? L10n.s("Peso di oggi") : L10n.s("Registra il peso"))).taFont(13, .medium).foregroundStyle(t.libTrain)
            HStack(spacing: 6) {
                Button { nudge(-0.1) } label: { Text("−").taFont(24, .medium).frame(width: 52, height: 52).contentShape(Rectangle()) }
                    .buttonStyle(TAPressStyle()).accessibilityLabel("Meno 0,1 chilogrammi")
                TextField("", text: $text, prompt: Text("78,3"))
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .multilineTextAlignment(.center).taFont(32, .semibold).frame(maxWidth: .infinity, minHeight: 52)
                    .accessibilityLabel("Peso in chilogrammi")
                Text("kg").taFont(17).foregroundStyle(t.sub)
                Button { nudge(0.1) } label: { Text("+").taFont(24, .medium).frame(width: 52, height: 52).contentShape(Rectangle()) }
                    .buttonStyle(TAPressStyle()).accessibilityLabel("Più 0,1 chilogrammi")
            }.padding(.top, 4)
            if let error { TAInlineError(title: "Non salvato", message: error) { self.error = nil }.padding(.top, 6) }
            TAPrimary(title: doneToday ? L10n.s("Aggiorna il peso di oggi") : L10n.s("Salva il peso")) { save(update: doneToday) }
        }
        .onAppear { if !seeded, let v = LibBody.value(latest) { text = shown(v); seeded = true } }
    }

    private func save(update: Bool) {
        guard let v = value, v > 20, v < 400 else { error = "Scrivi il peso in chilogrammi, per esempio 78,3."; return }
        var a: [String: Any] = ["date": today, "kind": "weight", "source": "manual"]
        a.merge(LibBody.saved(v, latest, "weight")) { $1 }
        if update, let id = latest["id"].int { a["id"] = id }
        switch core.taTry("training.body.save", a) {
        case .success: error = nil; taDismissKeyboard()
        case .failure(let e): error = e.message
        }
    }
}

// MARK: - Foto a tutto schermo

struct LibPhotoViewer: View {
    let photo: J
    @EnvironmentObject private var core: CoreStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false
    var body: some View {
        LibSheet(title: Fmt.date(photo["date"].str, .medium), confirm: nil, onCancel: { dismiss() }) {
            if let cg = LibPhotoStore.image(at: photo["path"].str, maxSide: 1400) {
                Image(decorative: cg, scale: 1).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 17))
                    .accessibilityLabel("Foto dei progressi del \(Fmt.date(photo["date"].str, .medium))").accessibilityAddTraits(.isImage)
            } else {
                LibMessage(icon: "alert", title: "File non trovato", text: "L’immagine non è più nella cartella dell’app. Puoi eliminare questa voce.", isError: true)
            }
            LibButton(title: "Elimina la foto", style: .secondary, icon: "trash") { confirm = true }
        }
        .confirmationDialog("Eliminare la foto?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Elimina", role: .destructive) {
                if core.perform("training.photos.delete", ["id": photo["id"].int ?? 0]) != nil { FileKeeper.shared.released(core); dismiss() }
            }
            Button("Annulla", role: .cancel) {}
        } message: { Text("La foto viene cancellata da questo dispositivo e non si può recuperare.") }
    }
}

// MARK: - Aggiunta e modifica di una misura

struct LibMeasureEditor: View {
    let entry: J?
    let kind: String?
    @EnvironmentObject private var core: CoreStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var type = "weight"
    @State private var custom = ""
    @State private var date = Date()
    @State private var value = ""
    @State private var error: String?
    @State private var confirm = false
    private static let types = ["weight", "waist", "hips", "chest", "arm", "thigh", "calf", "shoulders", "neck", "body_fat", "other"]

    private var effectiveKind: String {
        type == "other" ? custom.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: " ", with: "_") : type
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        LibSheet(title: entry == nil ? L10n.s("Nuova misura") : L10n.s("Modifica misura"), canConfirm: LibNum.parse(value).map { effectiveKind != "body_fat" || (0...100).contains($0) } == true && !effectiveKind.isEmpty, onConfirm: save, onCancel: { dismiss() }) {
            LibCard {
                if entry == nil && kind == nil {
                    Picker("Misura", selection: $type) { ForEach(Self.types, id: \.self) { Text($0 == "other" ? L10n.s("Altra misura") : kindLabel($0)).tag($0) } }.frame(minHeight: 52)
                    if type == "other" {
                        Rectangle().fill(t.rule).frame(height: 1)
                        LibField(label: "Nome", text: $custom, prompt: "Per esempio Collo")
                    }
                    Rectangle().fill(t.rule).frame(height: 1)
                }
                DatePicker("Data", selection: $date, in: ...Date(), displayedComponents: .date).taFont(15, .semibold).frame(minHeight: 52)
                Rectangle().fill(t.rule).frame(height: 1)
                LibField(label: String(localized: "Valore (\(LibBody.unit(entry, effectiveKind)))"), text: $value, prompt: "0", numeric: true)
            }
            if let error { Text(L10n.s(error)).taFont(15).foregroundStyle(Color(hex: scheme == .dark ? 0xFFB4AB : 0xB3261E)).padding(.horizontal, 5) }
            if entry != nil { LibButton(title: "Elimina la misura", style: .secondary, icon: "trash") { confirm = true } }
        }
        .confirmationDialog("Eliminare questa misura?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Elimina", role: .destructive) { if UndoCenter.shared.remove(core, "training.body.delete", ["id": entry?["id"].int ?? 0], name: L10n.s(kindLabel(effectiveKind))) { dismiss() } }
            Button("Annulla", role: .cancel) {}
        }
        .onAppear {
            if let e = entry {
                type = e["kind"].str; value = LibNum.text(LibBody.value(e))
                date = CoreStore.dayFormatter.date(from: e["date"].str) ?? Date()
            } else {
                if let kind { type = kind }
                date = CoreStore.dayFormatter.date(from: core.today) ?? Date()
            }
        }
    }

    private func save() {
        guard let v = LibNum.parse(value, was: entry.flatMap(LibBody.value)), v > 0 else { error = "Inserisci un valore maggiore di zero."; return }
        let k = entry?["kind"].str ?? effectiveKind
        var a: [String: Any] = ["date": CoreStore.dayFormatter.string(from: date), "kind": k]
        a.merge(LibBody.saved(v, entry, k)) { $1 }
        if let id = entry?["id"].int { a["id"] = id }
        do { try core.run("training.body.save", a); dismiss() } catch let e as CoreFailure { error = e.message } catch {}
    }
}

/// Tutte le misure di un tipo: grafico, elenco, modifica e cancellazione.
struct LibMeasureHistory: View {
    let kind: String
    @EnvironmentObject private var core: CoreStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var editing: J?
    @State private var adding = false

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let list = core.get("training.body.list", ["kind": kind]).array
        let asc = Array(list.reversed().suffix(12))
        let isWeight = kind == "weight" || kind == "body_fat"   // si leggono con un decimale
        let model = LibChartModel.make(values: asc.map { LibBody.value($0) ?? 0 }, dates: asc.map { $0["date"].str }, steps: isWeight ? [0.5, 1, 2, 5, 10] : [1, 2, 5, 10, 25],
                                       format: { LibNum.fixed($0, isWeight ? 1 : 0) + " " + unitFor(kind) }, name: kindLabel(kind))
        LibSheet(title: kindLabel(kind), confirm: "Registra", onConfirm: { adding = true }, onCancel: { dismiss() }) {
            if list.isEmpty {
                LibMessage(icon: "tape", title: "Nessuna misura", text: "Registra la prima misura con il pulsante in alto.")
            } else {
                if asc.count > 1 { LibCard { LibChart(model: model) } }
                LibCard(pad: libTight) {
                    LibRows(items: list.map { m in
                        LibRowItem(id: m["id"].str, title: Fmt.date(m["date"].str, .full), sub: CraftStore.noHealth || m["source"].str == "manual" ? nil : "Da Apple Salute",
                                   value: "\(Fmt.n(m["value"].double, digits: 2)) \(m["unit"].str)", chev: true, action: { editing = m },
                                   delete: .init { UndoCenter.shared.remove(core, "training.body.delete", ["id": m["id"].int ?? 0], name: L10n.s(kindLabel(kind))) })
                    })
                }
                Text("Tocca una misura per modificarla o eliminarla.").taFont(13).foregroundStyle(t.sub).padding(.horizontal, 5)
            }
        }
        .undoBar(bottom: 24, sheet: true)
        .sheet(item: $editing) { m in LibMeasureEditor(entry: m, kind: kind).environmentObject(core) }
        .sheet(isPresented: $adding) { LibMeasureEditor(entry: nil, kind: kind).environmentObject(core) }
    }
}
