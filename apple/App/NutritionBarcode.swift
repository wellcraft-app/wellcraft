import SwiftUI
#if os(iOS)
import AVFoundation
import UIKit
#endif

// Codice a barre: spiegazione prima del permesso, lettura con la fotocamera (iPhone, AVFoundation: EAN-13, EAN-8, UPC),
// inserimento a mano del codice (Mac, simulatore, permesso negato). Prima gli alimenti della persona (nutrition.foods.barcode), poi, se la persona
// l'ha acceso in Privacy, Open Food Facts (NutritionOnline.swift): il nucleo controlla e salva (nutrition.foods.save_off).
// Nessuna foto viene salvata o inviata: l'immagine della fotocamera resta nell'anteprima.

private enum NutScanPhase: Equatable {
    case ask, scanning, denied, manual
    case found(String)   // id dell'alimento
    case missing(String) // codice non trovato
    case asking(String)  // prima volta: avviso su cosa esce dal telefono
    case online(String)  // ricerca su Open Food Facts in corso
    case incomplete(String) // trovato online ma senza energia o macro: si completa dall'etichetta
}

struct NutBarcodeScreen: View {
    let route: NutRoute
    /// Stato forzato per i confronti con il design (`codice-permesso`, `codice-trovato`, `codice-nontrovato`).
    var preview: String?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var phase: NutScanPhase = .manual
    @State private var started = false
    @State private var typed = ""
    @State private var lastCode = ""
    @State private var showManual = false
    /// Perché il prodotto non è stato trovato online (senza rete, troppe richieste…).
    @State private var onlineNote: String?
    @State private var draft = J(nil)
    @State private var torch = false
    private let source: NutFoodSource = NutLocalFoodSource()

    private var meal: String { route["meal"] ?? NutFormat.suggestedMeal(now: core.nowTime) }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        NutScreen(title: "Codice a barre", lead: .close) {
            switch phase {
            case .ask:
                NutCard(pad: true) {
                    VStack(spacing: 0) {
                        Text("Usare la fotocamera?").nutFont(20, .semibold).tracking(-0.6).frame(maxWidth: .infinity)
                        Text("Nessuna foto viene salvata o inviata.").nutFont(15).foregroundStyle(t.sub).padding(.top, 6)
                        NutButton(title: "Cerca per nome", style: .ghost) { searchByName() }.padding(.top, 8)
                    }
                }
            case .scanning:
                camera(live: true, code: nil)
                    #if os(iOS)
                    .overlay(alignment: .topTrailing) { NutTorchButton(on: $torch).padding(10) }
                    #endif
                if showManual { manualCard(t) } else { NutButton(title: "Scrivi il codice", style: .text) { showManual = true } }
            case .denied:
                NutCard(pad: true) {
                    VStack(spacing: 0) {
                        Text("La fotocamera è spenta").nutFont(20, .semibold).tracking(-0.6).frame(maxWidth: .infinity)
                        Text("Puoi accenderla da Impostazioni. Intanto puoi scrivere il codice.").nutFont(15).foregroundStyle(t.sub).multilineTextAlignment(.center).padding(.top, 6)
                        #if os(iOS)
                        NutButton(title: "Apri Impostazioni", style: .ghost) { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }.padding(.top, 8)
                        #endif
                    }
                }
                manualCard(t)
            case .manual:
                #if os(macOS)
                NutCard(pad: true) { NutEmpty(icon: "barcode", title: "Scrivi il codice", text: "Su Mac si scrivono le cifre stampate sotto le barre.") }
                #else
                camera(live: false, code: nil)
                #endif
                manualCard(t)
            case .found(let id):
                camera(live: false, code: lastCode)
                foundCard(id: id, t: t)
            case .missing(let code):
                camera(live: false, code: code)
                NutCard(pad: true) {
                    VStack(spacing: 0) {
                        Text("Prodotto non trovato").nutFont(20, .semibold).tracking(-0.6).frame(maxWidth: .infinity)
                        Text(L10n.s(onlineNote ?? (NutOnline.isOn(core) ? L10n.s("Non è tra i tuoi alimenti né su Open Food Facts.") : L10n.s("Non è tra i tuoi alimenti. La ricerca online è spenta.")))).nutFont(15).foregroundStyle(t.sub).multilineTextAlignment(.center).padding(.top, 6)
                        Text("Fotografa l’etichetta o scrivi i valori a mano: il prodotto resterà tuo, con il codice già compilato.").nutFont(13).foregroundStyle(t.sub).multilineTextAlignment(.center).padding(.top, 4)
                        if !NutOnline.isOn(core) { NutButton(title: "Cerca online", style: .ghost) { phase = .asking(code) }.padding(.top, 8) }
                        else if onlineNote != nil { NutButton(title: "Riprova", style: .ghost) { Task { await searchOnline(code) } }.padding(.top, 8) }
                        NutButton(title: "Cerca per nome", style: .text) { searchByName() }
                    }
                }
            case .asking(let code):
                camera(live: false, code: code)
                NutOnlineAsk(t: t, action: "Accendi e cerca il codice") { Task { await searchOnline(code) } }
                NutButton(title: "Non ora", style: .text) { phase = .missing(code) }
            case .online(let code):
                camera(live: false, code: code)
                NutCard(pad: true) {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text("Cerco su Open Food Facts…").nutFont(15).foregroundStyle(t.sub)
                    }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
                }
            case .incomplete(let code):
                camera(live: false, code: code)
                NutCard(pad: true) {
                    VStack(spacing: 0) {
                        Text(L10n.s(draft["name"].str)).nutFont(17, .semibold).tracking(-0.3).lineLimit(2).frame(maxWidth: .infinity)
                        Text("Trovato su Open Food Facts, ma mancano dei valori. Completali dall’etichetta prima di salvare.").nutFont(15).foregroundStyle(t.sub).multilineTextAlignment(.center).padding(.top, 6)
                        Text(L10n.s(NutOnline.attribution)).nutFont(13).foregroundStyle(t.sub).multilineTextAlignment(.center).padding(.top, 6)
                    }
                }
            }
        } dock: {
            dock
        }
        .onAppear(perform: start)
    }

    // MARK: Pannelli

    @ViewBuilder private var dock: some View {
        switch phase {
        case .ask: NutDock(solid: true) { NutButton(title: "Consenti la fotocamera") { requestCamera() } }
        case .found(let id): NutDock(solid: true) { NutButton(title: "Scegli la quantità") { router.nutOpen("scheda", ["food": id, "meal": meal, "date": route["date"], "pop": "2"]) } }
        case .missing(let code): NutDock(solid: true) { VStack(spacing: 4) {
            NutButton(title: "Fotografa l’etichetta") { router.nutOpen("etichetta", ["barcode": code, "meal": meal, "date": route["date"], "scelti": route["scelti"]]) }
            NutButton(title: "Scrivi i valori a mano", style: .text) { router.nutOpen("nuovo", ["barcode": code, "meal": meal, "date": route["date"], "then": "scheda", "scelti": route["scelti"]]) }
        } }
        case .incomplete(let code): NutDock(solid: true) { VStack(spacing: 4) {
            NutButton(title: "Completa i valori") { router.nutOpen("nuovo", draftRoute(code)) }
            NutButton(title: "Fotografa l’etichetta", style: .text) { router.nutOpen("etichetta", ["barcode": code, "meal": meal, "date": route["date"], "scelti": route["scelti"]]) }
        } }
        case .asking, .online: EmptyView()
        case .manual, .denied: NutDock(solid: true) { NutButton(title: "Cerca il codice", enabled: digits(typed).count >= 8) { lookup(typed) } }
        case .scanning: EmptyView()
        }
    }

    private func manualCard(_ t: CraftTheme) -> some View {
        NutCard(pad: true) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Codice a barre").nutFont(15, .medium)
                NutField(placeholder: "Le cifre sotto le barre", text: $typed, onSubmit: { lookup(typed) })
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                if !typed.isEmpty && digits(typed).count < 8 { Text("Un codice ha almeno 8 cifre (EAN-8, EAN-13, UPC).").nutFont(13).foregroundStyle(t.sub) }
                NutButton(title: "Cerca per nome", style: .text) { searchByName() }
            }
        }
    }

    private func foundCard(id: String, t: CraftTheme) -> some View {
        let food = core.nutGet("nutrition.foods.get", ["id": Int(id) ?? 0])
        let v = core.nutGet("nutrition.foods.values", ["id": Int(id) ?? 0, "grams": 100])
        return NutCard(pad: true) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.s(food["name"].str)).nutFont(17, .semibold).tracking(-0.3).lineLimit(2)
                Spacer(minLength: 8)
                Text("100 g").nutFont(15).foregroundStyle(t.sub)
            }
            Text(L10n.s(Fmt.kcal(v["kcal"].double))).nutFont(34, .semibold).tracking(-1.3)
            NutTrio(items: [("Proteine", NutFormat.g(v["protein"].double)), ("Carboidrati", NutFormat.g(v["carbs"].double)), ("Grassi", NutFormat.g(v["fat"].double))]).padding(.top, 12)
            if !food["brand"].str.isEmpty { Text(L10n.s(food["brand"].str)).nutFont(15).foregroundStyle(t.sub).padding(.top, 2) }
            Text(L10n.s("Valori indicativi · ") + (food["source"].str.hasPrefix("Open Food Facts") ? food["source"].str : L10n.s("banca dati sul telefono"))).nutFont(13).foregroundStyle(t.sub).padding(.top, 10)
            if food["source"].str.hasPrefix("Open Food Facts") { Text(L10n.s(NutOnline.attribution)).nutFont(13).foregroundStyle(t.sub).padding(.top, 2) }
            NutButton(title: "Leggi un altro codice", style: .ghost) { again() }.padding(.top, 4)
        }
    }

    /// Anteprima della fotocamera: dal vivo sull'iPhone, altrimenti il disegno del design con il codice letto.
    @ViewBuilder private func camera(live: Bool, code: String?) -> some View {
        ZStack {
            Color(hex: 0x101115)
            #if os(iOS)
            if live { NutCameraView { code in found(code) } }
            #endif
            if !live {
                VStack(spacing: 0) {
                    NutBarcodeStripes().frame(width: 190, height: 70).padding(.top, 10)
                    // Senza un codice letto non se ne mostra uno inventato.
                    if let code { Text(L10n.s(code)).nutFont(14).tracking(2.5).foregroundStyle(Color(hex: 0x12151A)).padding(.top, 2) }
                    Color.clear.frame(width: 1, height: 5)
                }.padding(.horizontal, 14).background(Color(hex: 0xF2F4F7), in: RoundedRectangle(cornerRadius: 8))
            }
            NutScanFrame().padding(.horizontal, 42).padding(.vertical, 34)
            if live { VStack { Spacer(); Text("Inquadra le barre del prodotto").nutFont(14).foregroundStyle(.white).padding(.bottom, 16) } }
        }.frame(height: 210).clipShape(RoundedRectangle(cornerRadius: 22)).accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.s(live ? L10n.s("Fotocamera: inquadra le barre del prodotto") : L10n.s("Area di lettura del codice a barre")))
    }

    // MARK: Azioni

    private func start() {
        guard !started else { return }
        started = true
        if let p = preview {
            switch p {
            case "permesso": phase = .ask
            case "trovato":
                lastCode = route["code"] ?? "8001234567890"
                let f = source.barcode(core, code: lastCode)
                phase = f.isNull ? .missing(lastCode) : .found(f.id)
            default: phase = .missing(route["code"] ?? "8001234567890")
            }
            return
        }
        if let c = route["code"] { lookup(c); return }
        #if os(iOS)
        let hasCamera = AVCaptureDevice.default(for: .video) != nil
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: phase = hasCamera ? .scanning : .manual
        case .notDetermined: phase = hasCamera ? .ask : .manual
        default: phase = .denied
        }
        #else
        phase = .manual
        #endif
    }

    private func requestCamera() {
        #if os(iOS)
        AVCaptureDevice.requestAccess(for: .video) { ok in DispatchQueue.main.async { phase = ok ? .scanning : .denied } }
        #else
        phase = .manual
        #endif
    }

    private func digits(_ s: String) -> String { s.filter(\.isNumber) }

    private func found(_ raw: String) { lookup(raw) }

    private func lookup(_ raw: String) {
        let code = digits(raw)
        guard code.count >= 8 else { return }
        lastCode = code
        let f = source.barcode(core, code: code)
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(f.isNull ? .warning : .success)
        #endif
        guard f.isNull else { phase = .found(f.id); return }
        onlineNote = nil
        // Non è tra gli alimenti della persona: Open Food Facts, se è acceso; la prima volta si chiede.
        if NutOnline.isOn(core) { Task { await searchOnline(code) } }
        else if core.prefs.bool(NutOnline.toldKey) { phase = .missing(code) }
        else { phase = .asking(code) }
    }

    /// Chiede il prodotto a Open Food Facts, lo fa controllare e salvare dal nucleo. Senza rete resta l'inserimento a mano.
    private func searchOnline(_ code: String) async {
        phase = .online(code)
        onlineNote = nil
        do {
            let answer = try await NutOnline.product(code: code)
            guard let r = NutOnline.store(answer, code: code, core: core) else { phase = .missing(code); onlineNote = "Il prodotto trovato non si può salvare."; return }
            switch r["status"].str {
            case "saved", "known":
                #if os(iOS)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                #endif
                phase = .found(r["food"].id)
            case "incomplete": draft = r["draft"]; phase = .incomplete(code)
            default: phase = .missing(code)
            }
        } catch let e as NutOnline.Failure {
            onlineNote = e.message
            phase = .missing(code)
        } catch {
            onlineNote = NutOnline.Failure.offline.message
            phase = .missing(code)
        }
    }

    /// I valori trovati online, passati al modulo «Nuovo alimento» per completarli.
    private func draftRoute(_ code: String) -> [String: String?] {
        var r: [String: String?] = ["barcode": code, "meal": meal, "date": route["date"], "then": "scheda", "scelti": route["scelti"], "name": draft["name"].string, "brand": draft["brand"].string]
        for k in ["kcal", "protein", "carbs", "fat", "fiber", "sugar", "saturated", "salt"] { r[k] = draft[k].double.map { String($0) } }
        return r
    }

    private func again() {
        typed = ""
        showManual = false
        #if os(iOS)
        if AVCaptureDevice.authorizationStatus(for: .video) == .authorized, AVCaptureDevice.default(for: .video) != nil { phase = .scanning; return }
        #endif
        phase = .manual
    }

    private func searchByName() { router.nutOpen("aggiungi", ["meal": meal, "date": route["date"]]) }
}

// MARK: - Disegni (.camera .frame e .label-code)

/// Gli angoli bianchi del riquadro di lettura.
private struct NutScanFrame: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, l: CGFloat = 34, r: CGFloat = 12
            Path { p in
                p.move(to: .init(x: 0, y: l)); p.addLine(to: .init(x: 0, y: r)); p.addArc(center: .init(x: r, y: r), radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false); p.addLine(to: .init(x: l, y: 0))
                p.move(to: .init(x: w - l, y: 0)); p.addLine(to: .init(x: w - r, y: 0)); p.addArc(center: .init(x: w - r, y: r), radius: r, startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false); p.addLine(to: .init(x: w, y: l))
                p.move(to: .init(x: 0, y: h - l)); p.addLine(to: .init(x: 0, y: h - r)); p.addArc(center: .init(x: r, y: h - r), radius: r, startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true); p.addLine(to: .init(x: l, y: h))
                p.move(to: .init(x: w - l, y: h)); p.addLine(to: .init(x: w - r, y: h)); p.addArc(center: .init(x: w - r, y: h - r), radius: r, startAngle: .degrees(90), endAngle: .degrees(0), clockwise: true); p.addLine(to: .init(x: w, y: h - l))
            }.stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .butt))
        }.accessibilityHidden(true)
    }
}

/// Le barre dell'etichetta disegnata nel design (strisce 2/2, 4/8…).
private struct NutBarcodeStripes: View {
    var body: some View {
        Canvas { ctx, size in
            // Motivo del design: 2 pieno, 2 vuoto, 4 pieno, 1 vuoto, 1 pieno, 5 vuoto = 15 px, ripetuto.
            let pattern: [(CGFloat, Bool)] = [(2, true), (2, false), (4, true), (1, false), (1, true), (5, false)]
            var x: CGFloat = 0
            while x < size.width {
                for (w, filled) in pattern {
                    if filled { ctx.fill(Path(CGRect(x: x, y: 0, width: min(w, size.width - x), height: size.height)), with: .color(Color(hex: 0x12151A))) }
                    x += w
                    if x >= size.width { break }
                }
            }
        }.accessibilityHidden(true)
    }
}

#if os(iOS)
/// Anteprima della fotocamera con lettura di EAN-13, EAN-8 e UPC (AVCaptureMetadataOutput).
struct NutCameraView: UIViewRepresentable {
    let onCode: (String) -> Void

    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let session = AVCaptureSession()
        var onCode: (String) -> Void
        var done = false
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func configure(_ view: Preview) {
            guard let dev = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) else { return }
            session.addInput(input)
            let out = AVCaptureMetadataOutput()
            guard session.canAddOutput(out) else { return }
            session.addOutput(out)
            out.setMetadataObjectsDelegate(self, queue: .main)
            let wanted: [AVMetadataObject.ObjectType] = [.ean13, .ean8, .upce]
            out.metadataObjectTypes = wanted.filter { out.availableMetadataObjectTypes.contains($0) }
            view.previewLayer.session = session
            view.previewLayer.videoGravity = .resizeAspectFill
            let s = session
            DispatchQueue.global(qos: .userInitiated).async { s.startRunning() }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard !done, let m = objects.compactMap({ $0 as? AVMetadataMachineReadableCodeObject }).first, let s = m.stringValue, !s.isEmpty else { return }
            done = true
            onCode(s)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }
    func makeUIView(context: Context) -> Preview { let v = Preview(); context.coordinator.configure(v); return v }
    func updateUIView(_ uiView: Preview, context: Context) { context.coordinator.onCode = onCode }
    static func dismantleUIView(_ uiView: Preview, coordinator: Coordinator) {
        let s = coordinator.session
        DispatchQueue.global(qos: .userInitiated).async { s.stopRunning() }
    }
}
#endif
