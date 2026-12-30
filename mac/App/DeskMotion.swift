import SwiftUI

// Il linguaggio di movimento di Desk, definito qui e usato ovunque (guscio, barra, ⌘K, schermate laterali, widget).
// Regole: molle senza rimbalzo (0,25–0,45 s), solo spostamenti, scala e dissolvenza (trasformazioni, mai il layout),
// nessuna sfocatura animata. «Riduci movimento» lascia la sola dissolvenza breve; le catture e `--no-motion` non animano.

enum DeskMotion {
    static var off: Bool { CraftMotion.off }
    /// «Riduci movimento» di sistema; in Debug lo si forza con `--mac-reduce-motion` per le prove.
    static var calm: Bool {
        #if DEBUG
        if CraftLaunch.args.contains("--mac-reduce-motion") { return true }
        #endif
        return CraftMotion.reduced
    }

    private static func spring(_ response: Double, _ damping: Double) -> Animation? {
        off ? nil : calm ? .easeOut(duration: 0.15 * slow) : .spring(response: response * slow, dampingFraction: damping)
    }
    /// Solo per le prove in Debug: `--mac-lento 8` rallenta tutto, così i fotogrammi si possono guardare.
    static let slow: Double = {
        #if DEBUG
        return Double(CraftLaunch.value("--mac-lento") ?? "") ?? 1
        #else
        return 1
        #endif
    }()
    /// Cambio di sezione e di vista.
    static var page: Animation? { spring(0.42, 0.86) }
    /// Una pagina al posto di un'altra: solo una dissolvenza breve.
    static var swap: Animation? { off ? nil : .easeInOut(duration: (calm ? 0.15 : 0.28) * slow) }
    /// Pannelli laterali e schermate che si aprono sopra la pagina.
    static var sheet: Animation? { spring(0.40, 0.88) }
    /// Barra laterale: riduzione e sottovoci.
    static var chrome: Animation? { spring(0.40, 0.88) }
    /// La pagina che si allarga o si stringe: pannello, menu, testata e riquadri con una curva sola. Con «Riduci movimento» il cambio è immediato.
    static var room: Animation? { calm ? nil : sheet }
    /// Riempimento della voce attiva che scorre da una voce all'altra (specifica Desk §3.1): 0,25 s.
    /// Con «Riduci movimento» il cambio è istantaneo, senza scorrimento né dissolvenza.
    static var slide: Animation? { off || calm ? nil : .easeInOut(duration: slideTime) }
    static let slideTime = 0.25
    /// ⌘K e piccoli elementi che compaiono.
    static var pop: Animation? { spring(0.26, 0.9) }
    /// Widget che si fanno posto mentre uno viene spostato.
    static var reflow: Animation? { room }
    /// Ingresso dei widget, in lieve sequenza.
    static func enter(_ index: Int) -> Animation? { page.map { $0.delay(Double(min(index, 8)) * 0.035) } }

    /// Elemento che compare: lieve scala e dissolvenza, dall'alto (⌘K).
    static var popIn: AnyTransition { calm ? .opacity : .scale(scale: 0.97, anchor: .top).combined(with: .opacity) }
    /// Un testo al posto di un altro nello stesso punto: il vecchio svanisce prima che compaia il nuovo, così le parole non si sovrappongono.
    static var turn: AnyTransition {
        .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18 * slow).delay(0.09 * slow)), removal: .opacity.animation(.easeOut(duration: 0.09 * slow)))
    }
    /// Pannello laterale.
    static var panel: AnyTransition { calm ? .opacity : .move(edge: .trailing).combined(with: .opacity) }
    /// Sottovoci della barra.
    static var row: AnyTransition { calm ? .opacity : .offset(y: -6).combined(with: .opacity) }
}

// MARK: - Palcoscenico delle pagine

/// Una pagina in scena. `phase`: 1 deve ancora entrare, 0 a riposo, poi di nuovo 1 mentre se ne va.
/// Ciò che le due pagine hanno uguale e nello stesso punto (`deskStay`) non si muove e non sfuma; il resto si dà il cambio in dissolvenza.
@MainActor final class DeskLayer: ObservableObject, Identifiable {
    let view: MacView
    @Published fileprivate(set) var phase: CGFloat
    @Published fileprivate(set) var live = true
    /// Vero mentre fascia e campo della nota li disegna il palcoscenico, uno solo per tutte le pagine.
    @Published fileprivate(set) var covered: Bool
    /// Opacità della sua sfumatura sopra quella di prima: così il colore passa senza mai scoprire il fondo.
    @Published fileprivate(set) var tint: CGFloat
    /// Di quanto è spostato il suo campo della nota rispetto a quello dell'altra pagina: i testi viaggiano con il fondo comune.
    fileprivate(set) var shift: CGFloat = 0
    /// Dove finisce la fascia della pagina e dove sta il campo della nota, dall'alto del palcoscenico. Scorrendo cambiano.
    fileprivate(set) var band: CGFloat?
    fileprivate(set) var note: CGRect?
    fileprivate var changed: () -> Void = {}
    /// Dove stanno i pezzi della testata che possono restare fermi, per nome.
    fileprivate var marks: [String: CGRect] = [:]
    /// Quelli uguali nell'altra pagina: chi entra li mostra subito, chi esce li toglie nello stesso istante.
    @Published fileprivate(set) var kept: Set<String> = []
    /// La pagina da cui si arriva: la scheda scelta parte da lì.
    fileprivate(set) var before: MacView?
    init(_ view: MacView, resting: Bool) { self.view = view; phase = resting ? 0 : 1; covered = !resting; tint = resting ? 1 : 0 }

    #if DEBUG
    /// Dove finisce la fascia della pagina in scena, per le prove.
    private(set) static var seen: CGFloat = 0
    #endif
    func report(band y: CGFloat) {
        #if DEBUG
        if live { Self.seen = y }
        #endif
        if band != y { band = y; if live, covered { changed() } }
    }
    func report(note r: CGRect?) { if note != r { note = r; if live, covered { changed() } } }
}
private struct DeskLayerKey: EnvironmentKey { static let defaultValue: DeskLayer? = nil }
extension EnvironmentValues {
    /// La pagina di cui si fa parte sul palcoscenico; nulla in una finestra a sé.
    var deskLayer: DeskLayer? { get { self[DeskLayerKey.self] } set { self[DeskLayerKey.self] = newValue } }
}

/// Come si comporta un pezzo di pagina durante un passaggio.
enum DeskPart { case band, head, body }
extension View {
    @MainActor func deskPart(_ part: DeskPart) -> some View { modifier(DeskPartModifier(part: part)) }
    /// Un pezzo della testata: se l'altra pagina ne ha uno con lo stesso nome nello stesso punto resta fermo, altrimenti si dà il cambio in dissolvenza.
    @MainActor func deskStay(_ name: String) -> some View { modifier(DeskStayModifier(name: name)) }
    /// La fascia dice dove finisce.
    @MainActor func deskBand() -> some View { modifier(DeskBandReport()) }
}
private struct DeskPartModifier: ViewModifier {
    let part: DeskPart
    @Environment(\.deskLayer) private var layer
    func body(content: Content) -> some View {
        if let layer { Follow(layer: layer, part: part, content: content) } else { content }
    }
    private struct Follow: View {
        @ObservedObject var layer: DeskLayer
        let part: DeskPart
        let content: Content
        var body: some View {
            if part == .band { content.opacity(layer.covered ? 0 : 1).transaction { $0.animation = nil } }
            else { content.modifier(DeskPhase(phase: layer.phase, travel: DeskMotion.calm ? 0 : part == .head ? layer.shift : 0, live: layer.live)) }
        }
    }
}
private struct DeskStayModifier: ViewModifier {
    let name: String
    @Environment(\.deskLayer) private var layer
    func body(content: Content) -> some View {
        if let layer { Follow(layer: layer, name: name, content: content) } else { content }
    }
    private struct Follow: View {
        @ObservedObject var layer: DeskLayer
        let name: String
        let content: Content
        var body: some View {
            let still = layer.kept.contains(name)
            content.modifier(DeskPhase(phase: still ? (layer.live ? 0 : 1) : layer.phase, travel: 0, live: layer.live))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("palco")) } action: { layer.marks[name] = $0 }
                .onDisappear { layer.marks[name] = nil }
        }
    }
}
private struct DeskBandReport: ViewModifier {
    @Environment(\.deskLayer) private var layer
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("palco")).maxY } action: { layer?.report(band: $0) }
    }
}

/// Solo spostamento e opacità, interpolati fuori dal corpo della pagina: durante il movimento la pagina non si ricalcola.
/// Niente scala: su Mac una pagina scalata ridimensiona a ogni fotogramma le viste AppKit che contiene (liste, campi),
/// che si ridispongono: il cambio di sezione costava circa 300 ms di CPU in più.
private struct DeskPhase: ViewModifier, Animatable {
    var phase: CGFloat
    var travel: CGFloat
    /// La pagina che esce svanisce nel primo terzo e la nuova appare dopo: i testi delle due non si mescolano.
    var live: Bool
    var animatableData: CGFloat { get { phase } set { phase = newValue } }
    func body(content: Content) -> some View {
        let a = min(1, max(0, phase))
        content.opacity(live ? min(1, max(0, (0.7 - Double(a)) / 0.6)) : max(0, 1 - Double(a) * 3)).offset(y: phase * travel)
    }
}

#if os(macOS)
/// Mostra la pagina della vista corrente e la fa passare con le altre: la nuova viene costruita prima, poi parte il movimento.
/// Fascia a colori e fondo del campo della nota durante il passaggio sono uno solo, qui sotto alle pagine: cambiano colore e altezza
/// senza mai sparire. Un secondo cambio a metà parte subito, dal punto in cui tutto si trova.
struct DeskStage: View {
    let current: MacView
    @State private var layers: [DeskLayer]
    @State private var moving = false
    @State private var height: CGFloat = 0
    @State private var note: CGRect = .zero
    @State private var noted: CGFloat = 0
    @Environment(\.colorScheme) private var scheme

    init(current: MacView) {
        self.current = current
        _layers = State(initialValue: [DeskLayer(current, resting: true)])
    }

    var body: some View {
        ZStack(alignment: .top) {
            if moving { common }
            ForEach(layers) { l in
                MacDetail(view: l.view)
                    // Una pagina più larga del suo posto non deve spingere le altre, la barra laterale e la chat: si taglia lei.
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .environment(\.deskLayer, l)
                    .modifier(Reach(layer: l))
                    .onAppear { settle(l) }
            }
        }
        .coordinateSpace(name: "palco")
        .clipped()
        .onChange(of: current) { _, new in go(to: new) }
    }
    private struct Reach: ViewModifier {
        @ObservedObject var layer: DeskLayer
        func body(content: Content) -> some View { content.allowsHitTesting(layer.live).accessibilityHidden(!layer.live) }
    }
    private struct Tint: View {
        @ObservedObject var layer: DeskLayer
        // Alta sempre uguale: a tagliarla è il contenitore. Se seguisse l'altezza, una fascia nata a metà di un altro movimento resterebbe indietro.
        var body: some View { DeskBandFill(area: layer.view.area.craft).frame(height: 800).opacity(layer.tint) }
    }
    private var common: some View {
        ZStack(alignment: .topLeading) {
            ZStack { ForEach(layers) { Tint(layer: $0) } }.offset(y: -400)
                .frame(height: max(0, height), alignment: .top).clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28)).padding(.horizontal, 14)
            RoundedRectangle(cornerRadius: 18).fill(CraftTheme(dark: scheme == .dark).surface)
                .frame(width: note.width, height: note.height).offset(x: note.minX, y: note.minY).opacity(noted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func go(to new: MacView) {
        guard DeskMotion.animates else { layers = [DeskLayer(new, resting: true)]; moving = false; return }
        if !moving, let l = layers.last {
            height = l.band ?? 0
            if let r = l.note, r.maxY > 0 { note = r; noted = 1 } else { noted = 0 }
        }
        moving = true
        for l in layers { l.covered = true; l.changed = {} }
        let next = DeskLayer(new, resting: false); next.before = layers.last?.view; layers.append(next)
        if layers.count > 4 { layers.removeFirst(layers.count - 4); layers.first?.tint = 1 }
    }

    /// Alla comparsa della pagina nuova, quando le sue misure sono note, parte il movimento: lei verso il riposo, le altre verso l'uscita.
    private func settle(_ l: DeskLayer) {
        guard l.phase != 0, l === layers.last else { return }
        DispatchQueue.main.async {
            guard l === layers.last else { return }
            if let r = l.note, noted > 0, abs(note.minY - r.minY) < 40 { l.shift = note.minY - r.minY }
            for x in layers where x !== l && x.live {
                let same = Set(l.marks.filter { n, r in x.marks[n].map { abs($0.minX - r.minX) < 0.6 && abs($0.minY - r.minY) < 0.6 && abs($0.width - r.width) < 0.6 } ?? false }.keys)
                x.live = false; x.kept = same; l.kept = same
                x.shift = 0
                if let r = l.note, let old = x.note, abs(r.minY - old.minY) < 40 { x.shift = r.minY - old.minY }
            }
            l.changed = { [weak l] in if let l { withAnimation(DeskMotion.swap) { follow(l) } } }
            // Campi lontani (la pagina di prima era scorsa): il fondo non attraversa la testata, compare in dissolvenza già al suo posto.
            let apart = l.note.map { noted == 0 || abs(note.minY - $0.minY) >= 40 } ?? false
            if apart, let r = l.note { note = r; noted = 0 }
            // Al giro dopo: ciò che resta fermo si dà il cambio adesso, senza animazione.
            DispatchQueue.main.async { run(l) }
        }
    }
    private func run(_ l: DeskLayer) {
        guard l === layers.last else { return }
        withAnimation(DeskMotion.swap) {
            follow(l)
            l.phase = 0; l.tint = 1
            for x in layers where x !== l { x.phase = 1 }
        } completion: {
            // Finito il movimento, non un tempo fisso: su un Mac in affanno la pagina nuova potrebbe non essere ancora comparsa.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15 * DeskMotion.slow) {
                guard l === layers.last else { return }
                l.changed = {}; l.covered = false; moving = false
                layers = [l]
            }
        }
    }
    private func follow(_ l: DeskLayer) {
        height = l.band ?? height
        if let r = l.note { note = r; noted = 1 } else { noted = 0 }
    }
}

#endif
extension DeskMotion {
    /// Vero se il movimento va eseguito (non nelle catture, non con --no-motion).
    static var animates: Bool { !off }
}

// MARK: - Ingresso in sequenza

/// I widget entrano uno dopo l'altro, solo la prima volta che la pagina compare; quelli che nascono dopo sono già al loro posto.
struct DeskEnter: ViewModifier {
    let index: Int
    @State private var shown: Bool
    @Environment(\.deskLayer) private var layer

    init(index: Int, animate: Bool) {
        self.index = index
        _shown = State(initialValue: !(animate && DeskMotion.animates))
    }
    func body(content: Content) -> some View {
        content
            // Sul palcoscenico la pagina entra già in dissolvenza, tutta insieme: una seconda, un riquadro alla volta, sarebbe di troppo.
            .opacity(shown || layer != nil ? 1 : 0)
            .onAppear { if !shown { withAnimation(DeskMotion.enter(index)) { shown = true } } }
    }
}
