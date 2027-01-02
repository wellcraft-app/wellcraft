import SwiftUI

// Componente delle figure: una sola chiamata per tutte le schermate, iPhone e Mac.
//
//   FigureView(exercise: row)            // riga del catalogo (J)
//   FigureView(name: "Panca piana", muscle: "Petto", secondary: "Tricipiti, Spalle")
//   FigureView(stretch: "Cobra")
//
// Rapporto 6:5. Con `animated` e senza «Riduci movimento» la figura si muove; altrimenti resta ferma sul momento più riconoscibile.
// Nelle miniature c'è solo la linea; i muscoli in tinta compaiono dalla larghezza `tintFrom` in su.

struct FigInk {
    let line: Color, cloth: Color, plate: Color, muscle: Color
    static func hex(_ v: UInt32, _ a: Double = 1) -> Color {
        Color(.sRGB, red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255, opacity: a)
    }
    static let light = FigInk(line: hex(0x12151A), cloth: hex(0x12151A, 0.07), plate: hex(0x12151A, 0.12), muscle: hex(0x2B52C4))
    static let dark = FigInk(line: hex(0xF2F4F7), cloth: hex(0xF2F4F7, 0.10), plate: hex(0xF2F4F7, 0.16), muscle: hex(0x8FAEFF))
}

struct FigureView: View {
    static let tile: CGFloat = 6.0 / 5.0
    static let tintFrom: CGFloat = 100
    /// Solchi dei muscoli e ombra: solo dove c'è spazio per leggerli.
    static let grooveFrom: CGFloat = 150

    private let index: Int?
    private let primary: [UInt8], secondary: [UInt8]
    private let animated: Bool
    private let flip: Bool
    private let label: String
    private let muscle: String
    /// Momento da cui parte l'esecuzione: comincia dalla posa ferma, così passando da ferma ad animata non c'è uno scatto.
    var since: Date? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Esercizio del catalogo. Se non ha una figura propria si vede il corpo con il muscolo in tinta.
    init(name: String, muscle: String, secondary: String = "", animated: Bool = false, left: Bool? = nil, view: String? = nil) {
        let main = FigureStore.shared.figure(named: name)
        index = view.flatMap { v in main.flatMap { FigureStore.shared.view($0, v) } } ?? main
        flip = left != nil && index.flatMap { FigureStore.shared.info($0).left }.map { $0 != left } ?? false
        self.muscle = muscle; self.animated = animated; label = name
        primary = [FigKind.muscle(muscle)].compactMap { $0 }
        self.secondary = secondary.split(separator: ",").compactMap { FigKind.muscle(String($0)) }
    }
    /// Posizione di stretching per nome (le routine salvano solo il nome).
    /// `left`: il lato da mostrare; se la figura è disegnata dall'altro, si specchia.
    init(stretch name: String, muscle: String = "", animated: Bool = false, left: Bool? = nil) { self.init(name: name, muscle: muscle, animated: animated, left: left) }

    var body: some View {
        Group {
            if let index {
                let info = FigureStore.shared.info(index)
                if animated, !reduceMotion, info.frames > 1 {
                    let frames = FigureStore.shared.all(index)
                    let from = since.map { $0.timeIntervalSinceReferenceDate - Self.restTime(info) } ?? 0
                    TimelineView(.animation(minimumInterval: 1 / 30)) { tl in
                        let f = Self.frame(at: max(0, tl.date.timeIntervalSinceReferenceDate - from), info)
                        Canvas { c, s in if frames.indices.contains(f) { draw(frames[f], info, &c, s) } }
                    }
                } else {
                    let f = FigureStore.shared.rest(index)
                    Canvas { c, s in draw(f, info, &c, s) }
                }
            } else {
                FigBody(levels: levels, sides: FigBody.back.contains(primary.first ?? 0) ? [.back] : [.front])
            }
        }
        .scaleEffect(x: flip ? -1 : 1)
        .aspectRatio(Self.tile, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(index == nil ? Text("Muscolo: \(L10n.kind(muscle))") : Text("Figura: \(L10n.s(label))"))
    }

    private var levels: [UInt8: Double] {
        var l: [UInt8: Double] = [:]
        for m in secondary { l[m] = 0.28 }; for m in primary { l[m] = 0.85 }
        return l
    }

    private func draw(_ f: FigFrame, _ info: FigInfo, _ ctx: inout GraphicsContext, _ size: CGSize) {
        let ink: FigInk = scheme == .dark ? .dark : .light
        let line = max(0.75, min(2, 0.6 + size.width * 0.005)), pad = line
        let k = min((size.width - 2 * pad) / CGFloat(info.width), (size.height - 2 * pad) / CGFloat(info.height))
        let t = CGAffineTransform(translationX: (size.width - CGFloat(info.width) * k) / 2, y: (size.height - CGFloat(info.height) * k) / 2).scaledBy(x: k, y: k)
        func fill(_ kind: UInt8, _ c: Color) { if let p = f.paths[kind] { ctx.fill(p.applying(t), with: .color(c), style: FillStyle(eoFill: true)) } }
        if size.width >= Self.grooveFrom { fill(FigKind.shade, ink.cloth) }
        fill(FigKind.cloth, ink.cloth)
        fill(FigKind.hair, ink.line.opacity(0.82))
        if size.width >= Self.tintFrom { for (m, v) in levels { fill(m, ink.muscle.opacity(v)) } }
        fill(FigKind.plate, ink.plate)
        for (kind, w) in [(FigKind.groove, 0.5), (FigKind.detail, 0.7), (FigKind.line, 1), (FigKind.cable, 1)] where kind != FigKind.groove || size.width >= Self.grooveFrom {
            if let p = f.paths[kind] { ctx.stroke(p.applying(t), with: .color(ink.line), style: StrokeStyle(lineWidth: line * w, lineCap: .round, lineJoin: .round)) }
        }
    }

    /// Primo istante del ciclo in cui si vede la posa ferma.
    static func restTime(_ i: FigInfo) -> TimeInterval {
        stride(from: 0, to: 2 * i.seconds + 1, by: 1 / 30).first { frame(at: $0, i) == i.rest } ?? 0
    }

    /// Fermo all'inizio, va, fermo alla fine, torna. I fotogrammi hanno già l'andamento morbido. I cicli ripartono.
    static func frame(at time: TimeInterval, _ i: FigInfo) -> Int {
        let n = i.frames
        if i.loop { return min(n - 1, Int(time.truncatingRemainder(dividingBy: i.seconds) / i.seconds * Double(n))) }
        if i.oneWay == true {      // il ritorno non è l'andata al contrario: si ferma alla fine e riparte da capo
            let x = time.truncatingRemainder(dividingBy: i.seconds + 1.4) - 0.5
            return max(0, min(n - 1, Int(x / i.seconds * Double(n))))
        }
        let hold = 0.45, end = i.hold ?? hold, x = time.truncatingRemainder(dividingBy: 2 * i.seconds + hold + end)
        if x < hold { return 0 }
        if x < hold + i.seconds { return min(n - 1, Int((x - hold) / i.seconds * Double(n))) }
        if x < hold + end + i.seconds { return n - 1 }
        return max(0, n - 1 - Int((x - hold - end - i.seconds) / i.seconds * Double(n)))
    }
}

/// Corpo in piedi, fronte e retro, con i muscoli in tinta (0…1). Un solo disegno per tutte le mappe dell'app.
struct FigBody: View {
    enum Side { case front, back }
    static let back: Set<UInt8> = [13, 16, 18, 19, 20]
    var levels: [UInt8: Double]
    var sides: [Side] = [.front, .back]
    @Environment(\.colorScheme) private var scheme

    /// Da nomi del catalogo.
    static func levels(_ byName: [String: Double]) -> [UInt8: Double] {
        byName.reduce(into: [:]) { r, e in if let k = FigKind.muscle(e.key) { r[k] = max(r[k] ?? 0, e.value) } }
    }

    var body: some View {
        let store = FigureStore.shared, ink: FigInk = scheme == .dark ? .dark : .light
        Canvas { ctx, size in
            let w = size.width / CGFloat(sides.count)
            for (n, side) in sides.enumerated() {
                guard let i = store.figure(id: side == .front ? "body_front" : "body_back") else { continue }
                let info = store.info(i), f = store.rest(i), line = max(0.75, min(1.6, 0.55 + size.height * 0.004))
                let k = min((w - 2 * line) / CGFloat(info.width), (size.height - 2 * line) / CGFloat(info.height))
                let t = CGAffineTransform(translationX: w * CGFloat(n) + (w - CGFloat(info.width) * k) / 2, y: (size.height - CGFloat(info.height) * k) / 2).scaledBy(x: k, y: k)
                func fill(_ kind: UInt8, _ c: Color) { if let p = f.paths[kind] { ctx.fill(p.applying(t), with: .color(c), style: FillStyle(eoFill: true)) } }
                let rich = size.height >= 110
                if rich { fill(FigKind.shade, ink.cloth) }
                fill(FigKind.cloth, ink.cloth); fill(FigKind.hair, ink.line.opacity(0.82))
                for (m, v) in levels where v > 0 { fill(m, ink.muscle.opacity(v)) }
                for (kind, q) in [(FigKind.groove, 0.5), (FigKind.detail, 0.7), (FigKind.line, 1)] where kind != FigKind.groove || rich {
                    if let p = f.paths[kind] { ctx.stroke(p.applying(t), with: .color(ink.line), style: StrokeStyle(lineWidth: line * q, lineCap: .round, lineJoin: .round)) }
                }
            }
        }
    }
}

extension FigureView {
    /// Riga del catalogo (campi name, muscle, secondary).
    init(exercise row: J, animated: Bool = false, view: String? = nil) {
        let list = row["secondary"].array.map(\.str).filter { !$0.isEmpty }
        self.init(name: row["name"].str, muscle: row["muscle"].str, secondary: list.isEmpty ? row["secondary"].str : list.joined(separator: ","), animated: animated, view: view)
    }
}

/// Figura grande di un esercizio, con la scelta dell'angolo dove ce n'è più di uno. La posa è la stessa: cambia solo da dove si guarda.
struct FigureAngles: View {
    let exercise: J
    @State private var view: String? = CraftLaunch.value("--figure-view")   // argomento solo per le catture

    var body: some View {
        let views = FigureStore.shared.figure(named: exercise["name"].str).map { FigureStore.shared.views($0) } ?? []
        VStack(spacing: 10) {
            FigureView(exercise: exercise, animated: true, view: view)
            FigureAnglePick(views: views, view: $view)
        }
    }
    static func title(_ v: String?) -> String {
        switch v { case "lato": L10n.s("Di lato"); case "fronte": L10n.s("Di fronte"); case "retro": L10n.s("Da dietro"); default: L10n.s("Tre quarti") }
    }
}

/// La fila delle viste di una figura. Se ce n'è una sola non c'è niente da scegliere, e non lascia un vuoto.
struct FigureAnglePick: View {
    let views: [String]
    @Binding var view: String?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let ink: FigInk = scheme == .dark ? .dark : .light
            if !views.isEmpty {
                HStack(spacing: 6) {
                    ForEach([nil] + views.map(Optional.some), id: \.self) { v in
                        Button { view = v } label: {
                            Text(FigureAngles.title(v)).font(.system(.subheadline, weight: v == view ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
                                .foregroundStyle(v == view ? ink.line : ink.line.opacity(0.72))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(Capsule().fill(v == view ? ink.plate : .clear).padding(.vertical, 4))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(v == view ? .isSelected : [])
                    }
                }
                .accessibilityElement(children: .contain).accessibilityLabel("Angolo della figura")
            }
    }
}
