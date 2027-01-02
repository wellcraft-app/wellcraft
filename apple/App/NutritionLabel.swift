import SwiftUI
import PhotosUI
import Vision
#if os(iOS)
import UIKit
#endif

// «Fotografa l'etichetta»: quando il codice a barre non è tra i tuoi alimenti né su Open Food Facts.
// La tabella nutrizionale si legge sul telefono con Vision (riconoscimento del testo, nessuna rete): la foto non viene salvata né inviata.
// I valori letti passano al modulo «Nuovo alimento», dove la persona li controlla uno per uno e salva: l'alimento resta suo con il codice a barre.

struct NutLabelScreen: View {
    let route: NutRoute
    /// Per i confronti con il design: righe inventate al posto della foto (`etichetta-letta`).
    var sample: [String]?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var picked: PhotosPickerItem?
    @State private var reading = false
    @State private var values: NutLabelValues?
    @State private var failure: String?
    @State private var showCamera = false
    @State private var started = false

    private var meal: String { route["meal"] ?? NutFormat.suggestedMeal(now: core.nowTime) }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        NutScreen(title: "Etichetta") {
            if reading {
                NutCard(pad: true) {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text("Leggo la tabella…").nutFont(15).foregroundStyle(t.sub)
                    }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
                }
            } else if let v = values {
                result(v, t)
            } else {
                NutCard(pad: true) {
                    VStack(spacing: 6) {
                        NutEmpty(icon: "camera", title: "Fotografa la tabella nutrizionale", text: "Inquadra i «valori nutrizionali» sul retro della confezione, ben illuminati. La foto si legge sul telefono: non viene salvata né inviata.")
                    }
                }
                if let failure { NutWarn(text: failure) }
                #if os(iOS)
                if UIImagePickerController.isSourceTypeAvailable(.camera) { NutButton(title: "Scatta una foto") { showCamera = true } }
                #endif
                PhotosPicker(selection: $picked, matching: .images) {
                    Text("Scegli dalla libreria").nutFont(15, .semibold).frame(maxWidth: .infinity, minHeight: nutControl)
                        .foregroundStyle(t.ink).background(Capsule().fill(t.surface).overlay(Capsule().strokeBorder(t.edge, lineWidth: 1))).nutTap()
                }.buttonStyle(CraftPressStyle())
                NutButton(title: "Scrivi i valori a mano", style: .text) { open(NutLabelValues(), read: false) }
            }
        } dock: {
            if let v = values, !reading {
                NutDock(solid: true) { NutButton(title: v.isEmpty ? L10n.s("Scrivi i valori a mano") : L10n.s("Controlla i valori")) { open(v, read: true) } }
            }
        }
        .onChange(of: picked) { _, item in if let item { load(item) } }
        #if os(iOS)
        .sheet(isPresented: $showCamera) { NutLabelCamera { image in showCamera = false; if let image { recognize(image) } }.ignoresSafeArea() }
        #endif
        .onAppear {
            guard !started else { return }
            started = true
            if let sample { values = NutLabelParser.parse(rows: sample) }
        }
    }

    @ViewBuilder private func result(_ v: NutLabelValues, _ t: CraftTheme) -> some View {
        if v.isEmpty {
            NutCard(pad: true) { NutEmpty(icon: "info", title: "Non ho letto la tabella", text: "Riprova con più luce e la tabella dritta nell’inquadratura, oppure scrivi i valori a mano.") }
            NutButton(title: "Riprova", style: .ghost) { values = nil; picked = nil }
        } else {
            NutLabel("Letto dalla foto, per 100 g")
            NutCard {
                VStack(spacing: 0) {
                    line("Energia", v.kcal, "kcal", first: true)
                    line("Proteine", v.protein, "g")
                    line("Carboidrati", v.carbs, "g")
                    line("Grassi", v.fat, "g")
                    if v.sugar != nil { line("di cui zuccheri", v.sugar, "g") }
                    if v.saturated != nil { line("di cui saturi", v.saturated, "g") }
                    if v.fiber != nil { line("Fibre", v.fiber, "g") }
                    if v.salt != nil { line("Sale", v.salt, "g", digits: 2) }
                }
            }
            ForEach(v.warnings, id: \.self) { NutWarn(text: $0) }
            NutNote(v.hasCore ? L10n.s("Il riconoscimento del testo può sbagliare: nel prossimo passo controlla ogni valore con l’etichetta.") : L10n.s("Alcuni valori non si leggono: nel prossimo passo li scrivi tu. Controlla anche quelli letti."))
            NutButton(title: "Riprova con un’altra foto", style: .text) { values = nil; picked = nil }
        }
    }

    private func line(_ title: String, _ v: Double?, _ unit: String, first: Bool = false, digits: Int = 1) -> some View {
        let row = NutRow(title: title, value: v.map { Fmt.n($0, digits: digits) + " " + unit } ?? L10n.s("da scrivere"), minHeight: 50)
        return Group { if first { row } else { row.nutTopRule() } }
            .accessibilityElement(children: .combine)
    }

    // MARK: Lettura

    private func load(_ item: PhotosPickerItem) {
        reading = true
        failure = nil
        Task {
            let data = try? await item.loadTransferable(type: Data.self)
            picked = nil
            #if os(iOS)
            guard let data, let image = UIImage(data: data) else { reading = false; failure = "La foto non si apre. Riprova."; return }
            recognize(image)
            #else
            guard let data, let image = NSImage(data: data), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { reading = false; failure = "La foto non si apre. Riprova."; return }
            await read(cg)
            #endif
        }
    }

    #if os(iOS)
    private func recognize(_ image: UIImage) {
        reading = true
        failure = nil
        guard let cg = NutLabelOCR.upright(image) else { reading = false; failure = "La foto non si apre. Riprova."; return }
        Task { await read(cg) }
    }
    #endif

    private func read(_ image: CGImage) async {
        let rows = await Task.detached(priority: .userInitiated) { NutLabelOCR.rows(in: image) }.value
        reading = false
        guard let rows else { failure = "Il riconoscimento del testo non è disponibile su questo dispositivo."; return }
        values = NutLabelParser.parse(rows: rows)
    }

    /// Passa i valori al modulo «Nuovo alimento»: il codice a barre e la bozza restano della persona.
    private func open(_ v: NutLabelValues, read: Bool) {
        func s(_ d: Double?) -> String? { d.map { String($0) } }
        router.nutPop(1)
        router.nutOpen("nuovo", ["barcode": route["barcode"], "meal": meal, "date": route["date"], "then": "scheda", "scelti": route["scelti"], "label": read ? "1" : nil,
            "kcal": s(v.kcal), "protein": s(v.protein), "carbs": s(v.carbs), "fat": s(v.fat), "sugar": s(v.sugar), "saturated": s(v.saturated),
            "fiber": s(v.fiber), "salt": s(v.salt), "portion": s(v.portion)])
    }
}

// MARK: - Vision

enum NutLabelOCR {
    /// Il testo riconosciuto, una stringa per riga di tabella (le parole alla stessa altezza, da sinistra a destra). nil se Vision fallisce.
    static func rows(in image: CGImage) -> [String]? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["it-IT", "en-US"]
        request.usesLanguageCorrection = false // i numeri e le sigle («kcal», «kJ») non si correggono
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return nil }
        let items = (request.results ?? []).compactMap { o -> (text: String, box: CGRect)? in
            guard let c = o.topCandidates(1).first, !c.string.isEmpty else { return nil }
            return (c.string, o.boundingBox)
        }
        return group(items)
    }

    /// Vision dà le coordinate dal basso: si ordinano dall'alto e si uniscono i blocchi che si sovrappongono in altezza.
    static func group(_ items: [(text: String, box: CGRect)]) -> [String] {
        var rows: [[(text: String, box: CGRect)]] = []
        for it in items.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let i = rows.firstIndex(where: { r in let ref = r[0].box; return abs(ref.midY - it.box.midY) < max(ref.height, it.box.height) * 0.55 }) {
                rows[i].append(it)
            } else { rows.append([it]) }
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ") }
    }

    #if os(iOS)
    /// La foto con l'orientamento applicato (le foto dell'iPhone sono salvate ruotate).
    static func upright(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up { return image.cgImage }
        let r = UIGraphicsImageRenderer(size: image.size)
        return r.image { _ in image.draw(at: .zero) }.cgImage
    }
    #endif
}

#if os(iOS)
/// Fotocamera di sistema per una foto: l'immagine resta in memoria, non viene salvata.
struct NutLabelCamera: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(done: @escaping (UIImage?) -> Void) { self.done = done }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) { done(info[.originalImage] as? UIImage) }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}
#endif
