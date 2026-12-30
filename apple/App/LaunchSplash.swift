import SwiftUI

// Animazione d'apertura, a ogni avvio da zero.
//
// Una linea da elettrocardiogramma entra dal buio e disegna la W; la W batte due volte (con vibrazione) e accende le
// luci delle tre aree; poi tutto si scioglie in dissolvenza sull'app. 2 s di solito; 3,6 s la prima volta, con il
// nome e le scintille. Un tocco salta alla dissolvenza. Con «Riduci movimento» il segno resta fermo e si dissolve.
// La schermata di lancio di iOS ha lo stesso colore del buio iniziale (`LaunchBackground`): nessuno stacco.
// Non parte nelle catture né con `--demo`.

enum SplashMode {
    case first, daily, still

    /// Tempi in secondi: corsa della linea da bordo a bordo, battiti, nome, dissolvenza.
    struct Timing { var run, dissolve: (Double, Double); var beats: [Double]; var name: Double? }
    var timing: Timing {
        switch self {
        case .first: return Timing(run: (0.15, 1.95), dissolve: (3.00, 3.60), beats: [1.36, 1.66], name: 1.75)
        case .daily: return Timing(run: (0.00, 1.10), dissolve: (1.52, 1.98), beats: [0.76, 1.00], name: nil)
        case .still: return Timing(run: (0, 0), dissolve: (0.80, 1.20), beats: [], name: nil)
        }
    }

    /// Sceglie la versione: la lunga solo la prima volta che l'app si apre su questo dispositivo.
    static func current() -> SplashMode? {
        guard !CraftLaunch.capture, !CraftLaunch.args.contains("--demo") else { return nil }
        if CraftMotion.reduced { return .still }
        let key = "wc.splash.seen.3"
        let seen = UserDefaults.standard.bool(forKey: key)
        UserDefaults.standard.set(true, forKey: key)
        return seen ? .daily : .first
    }
}

/// Il fotogramma al tempo `t` (in secondi). Pura funzione del tempo: la stessa per l'app e per le prove.
struct LaunchSplashStage: View {
    var t: Double
    var mode: SplashMode

    private static let cyan = Color(hex: 0x00C4F0), mint = Color(hex: 0x24E0C0), magenta = Color(hex: 0xF62AD8)
    static let dark = Color(hex: 0x070B16)   // uguale a LaunchBackground in Assets

    private func ramp(_ a: Double, _ b: Double) -> Double { b <= a ? (t >= a ? 1 : 0) : max(0, min(1, (t - a) / (b - a))) }
    private func easeOut(_ x: Double) -> Double { 1 - pow(1 - x, 3) }
    private func easeInOut(_ x: Double) -> Double { x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2 }
    /// Colpo: sale di scatto e si smorza.
    private func hit(_ at: Double) -> Double { t < at ? 0 : min(1, (t - at) / 0.06) * exp(-max(0, t - at - 0.06) * 5.5) }
    private static func noise(_ n: Int) -> Double { let x = sin(Double(n) * 12.9898) * 43758.5453; return x - x.rounded(.down) }

    private var k: SplashMode.Timing { mode.timing }
    private var pulse: Double { k.beats.enumerated().reduce(0) { $0 + hit($1.element) * ($1.offset == 0 ? 1 : 0.7) } }
    private var firstBeat: Double { k.beats.first ?? 0 }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let c = CGPoint(x: w / 2, y: h / 2 - (k.name == nil ? 12 : 34))
            ZStack {
                backdrop(w, h)
                // Un solo Canvas: ogni fotogramma è ridisegnato alla piena risoluzione dello schermo. Niente
                // `scaleEffect`, che ingrandirebbe un'immagine già disegnata e la sfocherebbe.
                Canvas { ctx, size in
                    if mode == .first { sparks(ctx, c) }
                    line(&ctx, size.width, c)
                }.frame(width: w, height: h)
                if let at = k.name { name(at).position(x: w / 2, y: c.y + 102) }
            }
            .compositingGroup()   // si scioglie tutto insieme, non uno strato alla volta
            .opacity(1 - easeInOut(ramp(k.dissolve.0, k.dissolve.1)))
        }
    }

    // Il buio si accende: le tre luci delle aree nascono al primo battito.
    private func backdrop(_ w: CGFloat, _ h: CGFloat) -> some View {
        let m = max(w, h), on = mode == .still ? 1 : easeOut(ramp(firstBeat, firstBeat + 0.7))
        let grow = CGFloat(0.6 + 0.4 * on + 0.05 * pulse)
        return ZStack {
            Self.dark
            ZStack {
                RadialGradient(colors: [Color(hex: 0x2B52C4).opacity(0.95), .clear], center: .init(x: 0.05, y: 0.84), startRadius: 0, endRadius: m * 0.8 * grow)
                RadialGradient(colors: [Color(hex: 0x4C6A14).opacity(0.80), .clear], center: .init(x: 0.70, y: 0.04), startRadius: 0, endRadius: m * 0.52 * grow)
                RadialGradient(colors: [Color(hex: 0x87367B).opacity(0.95), .clear], center: .init(x: 1.02, y: 0.92), startRadius: 0, endRadius: m * 0.64 * grow)
            }.opacity(on)
            // Grana appena percettibile: senza, le sfumature scure si vedono a gradini.
            if let grain = Self.grain { Image(decorative: grain, scale: 3).resizable(resizingMode: .tile).opacity(0.05).blendMode(.overlay) }
        }.ignoresSafeArea()
    }

    private static let grain: CGImage? = {
        let n = 192
        var seed: UInt32 = 7
        let bytes = (0..<n * n).map { _ -> UInt8 in seed = seed &* 1_664_525 &+ 1_013_904_223; return UInt8(seed >> 24) }
        guard let data = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()

    // Una linea sola, di un solo spessore: entra da sinistra, batte, diventa la W, esce a destra. Poi le due code
    // rientrano e resta la W.
    private func line(_ ctx: inout GraphicsContext, _ w: CGFloat, _ c: CGPoint) {
        let mw: CGFloat = 216, mh: CGFloat = 108, left = c.x - mw / 2, top = c.y - mh / 2
        func m(_ x: CGFloat, _ y: CGFloat) -> CGPoint { .init(x: left + mw * x / 994, y: top + mh * y / 495) }
        let logo = [m(36, 250), m(80, 250), m(143, 138), m(270, 459), m(465, 36), m(663, 459), m(810, 77), m(895, 250), m(958, 250)]
        let y = logo[0].y
        func blip(_ x: CGFloat) -> [CGPoint] {
            [.init(x: x - 24, y: y), .init(x: x - 13, y: y - 17), .init(x: x, y: y + 23), .init(x: x + 13, y: y - 34), .init(x: x + 24, y: y)]
        }
        let entry = [CGPoint(x: -20, y: y)] + blip((logo[0].x - 14) / 2) + [logo[0]]
        let exit = [logo[8]] + blip((w + logo[8].x + 14) / 2) + [CGPoint(x: w + 20, y: y)]
        func length(_ p: [CGPoint]) -> Double { zip(p, p.dropFirst()).reduce(0) { $0 + Double(hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y)) } }
        let la = length(entry), lb = length(logo), all = la + lb + length(exit), a = la / all, b = (la + lb) / all
        var whole = Path(); whole.addLines(entry + logo.dropFirst() + exit.dropFirst())

        var drawn = Path(), tip: CGPoint?
        if mode == .still { drawn = whole.trimmedPath(from: a, to: b) }
        else {
            let (t0, t1) = k.run, d = t1 - t0
            let head = easeInOut(ramp(t0, t1))
            guard head > 0.001 else { return }
            let tail = a * easeInOut(ramp(t0 + d * 0.45, t0 + d * 0.95))
            let rest = b + (1 - b) * easeInOut(ramp(t0 + d * 0.80, t0 + d * 1.25))
            if head > tail { drawn.addPath(whole.trimmedPath(from: tail, to: min(head, rest > b ? b : 1))) }
            if rest > b, head > rest { drawn.addPath(whole.trimmedPath(from: rest, to: head)) }
            if head < 1 { tip = whole.trimmedPath(from: 0, to: head).currentPoint }
        }

        // Il battito ingrandisce il disegno vero e proprio, quindi resta nitido.
        let scale = 1 + 0.10 * CGFloat(min(1, pulse)), lw = 10 * scale
        let zoom = CGAffineTransform(translationX: c.x, y: c.y).scaledBy(x: scale, y: scale).translatedBy(x: -c.x, y: -c.y)
        drawn = drawn.applying(zoom); tip = tip?.applying(zoom)

        let gradient = GraphicsContext.Shading.linearGradient(Gradient(stops: CraftLogoMark.stops), startPoint: .init(x: left, y: 0), endPoint: .init(x: left + mw, y: 0))
        func style(_ x: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: x, lineCap: .round, lineJoin: .round) }
        let p = min(1, pulse)
        ctx.drawLayer { l in l.addFilter(.blur(radius: 44)); l.opacity = 0.10 + 0.45 * p; l.stroke(drawn, with: gradient, style: style(44)) }
        ctx.drawLayer { l in l.addFilter(.blur(radius: 13)); l.opacity = 0.45 + 0.45 * p; l.stroke(drawn, with: gradient, style: style(lw * 1.7)) }
        ctx.stroke(drawn, with: gradient, style: style(lw))
        if p > 0.01 { ctx.stroke(drawn, with: .color(.white.opacity(0.45 * p)), style: style(lw)) }
        if let tip {
            func dot(_ d: CGFloat) -> Path { Path(ellipseIn: CGRect(x: tip.x - d / 2, y: tip.y - d / 2, width: d, height: d)) }
            ctx.drawLayer { l in l.addFilter(.blur(radius: 12)); l.fill(dot(34), with: .color(.white.opacity(0.75))) }
            ctx.fill(dot(lw), with: .color(.white))
        }
    }

    // Scintille che partono dal segno a ogni battito (solo la prima volta).
    private func sparks(_ base: GraphicsContext, _ c: CGPoint) {
        var ctx = base
        ctx.blendMode = .plusLighter
        for i in 0..<70 {
            let start = k.beats[i % 3 == 2 ? 1 : 0]
            let life = 0.8 + 0.9 * Self.noise(i + 7), x = (t - start) / life
            guard x > 0, x < 1 else { continue }
            let side = Self.noise(i + 31) * 2 - 1
            let angle = -Double.pi / 2 + side * 1.35 + (i % 2 == 0 ? 0 : .pi), far = 70 + 260 * Self.noise(i + 53), go = easeOut(x)
            let px = c.x + CGFloat(side) * 100 + CGFloat(cos(angle) * far * go)
            let py = c.y + CGFloat(sin(angle) * far * go) + CGFloat(46 * x * x)
            let r = CGFloat(1 + 2.2 * Self.noise(i + 71)) * CGFloat(1 - x * 0.6)
            let color = side < -0.25 ? Self.cyan : side > 0.25 ? Self.magenta : Self.mint
            ctx.fill(Path(ellipseIn: CGRect(x: px - r * 3, y: py - r * 3, width: r * 6, height: r * 6)), with: .radialGradient(Gradient(colors: [color.opacity(0.55 * (1 - x)), .clear]), center: .init(x: px, y: py), startRadius: 0, endRadius: r * 3))
            ctx.fill(Path(ellipseIn: CGRect(x: px - r * 0.6, y: py - r * 0.6, width: r * 1.2, height: r * 1.2)), with: .color(.white.opacity(0.95 * (1 - x))))
        }
    }

    // Il nome si mette a fuoco lettera per lettera.
    private func name(_ at: Double) -> some View {
        HStack(spacing: 0) {
            ForEach(Array("WellCraft".enumerated()), id: \.offset) { i, ch in
                let x = easeOut(ramp(at + Double(i) * 0.05, at + 0.5 + Double(i) * 0.05))
                Text(L10n.s(String(ch))).font(.system(size: 38, weight: .semibold)).tracking(-0.8)
                    .blur(radius: 10 * CGFloat(1 - x)).opacity(x).offset(y: 18 * CGFloat(1 - x))
            }
        }.foregroundStyle(.white).fixedSize()
    }
}

/// L'overlay vero: gira da solo e si toglie alla fine. Il tempo parte quando la prima schermata è pronta:
/// partendo prima, il lavoro d'avvio si mangerebbe l'inizio dell'animazione.
struct CraftLaunchSplash: View {
    let mode: SplashMode
    var onFinish: () -> Void
    @State private var start: Date?
    @State private var leaving = false

    private func elapsed(_ now: Date) -> Double { start.map { max(0, now.timeIntervalSince($0)) } ?? 0 }

    var body: some View {
        let k = mode.timing
        TimelineView(.animation) { ctx in LaunchSplashStage(t: elapsed(ctx.date), mode: mode) }
            // Finché copre tutto i tocchi non devono arrivare ai pulsanti nascosti; in dissolvenza l'app si usa già.
            .contentShape(Rectangle())
            .allowsHitTesting(!leaving)
            .onTapGesture { if start != nil, elapsed(Date()) < k.dissolve.0 { start = Date().addingTimeInterval(-k.dissolve.0) } }
            .accessibilityHidden(true)
            .task {
                try? await Task.sleep(nanoseconds: 120_000_000)
                start = Date()
                var beats = k.beats
                while elapsed(Date()) < k.dissolve.1 + 0.05, !Task.isCancelled {
                    let t = elapsed(Date())
                    if let b = beats.first, t >= b {
                        if t < b + 0.15 { Self.tap(beats.count == 2 ? 0.9 : 0.6) }   // saltata col tocco: niente vibrazione in ritardo
                        beats.removeFirst()
                    }
                    if t >= k.dissolve.0, !leaving { leaving = true }
                    try? await Task.sleep(nanoseconds: 8_000_000)
                }
                onFinish()
            }
    }

    @MainActor private static func tap(_ strength: Double) {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: strength)
        #endif
    }
}
