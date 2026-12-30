import Foundation
import SwiftUI
import os
import QuartzCore
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// Strumento di misura della fluidità. Tutto locale: nessun dato esce dal dispositivo.
//
// - `os_signpost` (sottosistema «it.wellcraft», categoria «fluidita»): intervalli «core» (una chiamata al nucleo),
//   «sezione» (dal tocco sulla barra alla prima vista pronta) e «fotogramma lento». Si leggono in Instruments
//   (modello «os_signpost» o «Animation Hitches») collegando l'iPhone, oppure con
//   `log stream --predicate 'subsystem == "it.wellcraft"'` sul Mac.
// - `--perf-hud`: piccola targhetta in alto con il fotogramma più lento e il numero di scatti dell'ultimo secondo.
// - `--perf-log`: a ogni cambio di sezione scrive nel log il tempo speso nel nucleo e il numero di chiamate.
// - `--bench`: solo Mac e simulatore. Percorre le sezioni più volte, misura e scrive una tabella in stdout poi esce.

enum CraftPerf {
    static let log = OSLog(subsystem: "it.wellcraft", category: "fluidita")
    static let signposter = OSSignposter(subsystem: "it.wellcraft", category: "fluidita")
    static var hud: Bool { CraftLaunch.args.contains("--perf-hud") }
    static let logging = ["--perf-log", "--bench", "--bench-swipe", "--bench-seduta"].contains { CraftLaunch.args.contains($0) }

    /// Quante volte si ricalcola la pagina di ogni sezione (solo con la misura accesa). Durante uno swipe deve restare a zero.
    private(set) static var bodies: [String: Int] = [:]
    static func body(_ name: String) { if logging { bodies[name, default: 0] += 1 } }
    static var bodyTotal: Int { bodies.values.reduce(0, +) }

    // Somma dei tempi del nucleo, azzerabile (la usa il banco di prova e `--perf-log`).
    struct Stat { var count = 0; var total = 0.0; var worst = 0.0 }
    private(set) static var coreStats: [String: Stat] = [:]
    static func resetCore() { coreStats = [:] }
    static func recordCore(_ cmd: String, seconds: Double) {
        guard logging else { return }
        var s = coreStats[cmd] ?? Stat(); s.count += 1; s.total += seconds; s.worst = max(s.worst, seconds); coreStats[cmd] = s
    }
    static var coreTotalMs: Double { coreStats.values.reduce(0) { $0 + $1.total } * 1000 }
    static var coreCalls: Int { coreStats.values.reduce(0) { $0 + $1.count } }
    static func topCore(_ n: Int = 5) -> [(String, Stat)] {
        coreStats.sorted { $0.value.total > $1.value.total }.prefix(n).map { ($0.key, $0.value) }
    }

    /// Misura un blocco come intervallo signpost.
    @discardableResult
    static func interval<T>(_ name: StaticString, _ detail: String = "", _ body: () throws -> T) rethrows -> T {
        let id = signposter.makeSignpostID()
        let st = signposter.beginInterval(name, id: id, "\(detail, privacy: .public)")
        defer { signposter.endInterval(name, st) }
        return try body()
    }
}

/// Misura la durata dei fotogrammi con il display link: segnala quelli più lunghi di 1,5 volte il passo dello schermo.
@MainActor
final class FrameMeter: ObservableObject {
    static let shared = FrameMeter()
    @Published private(set) var worstMs = 0.0
    @Published private(set) var hitches = 0
    @Published private(set) var rate = 0
    private var last: CFTimeInterval = 0
    private var windowStart: CFTimeInterval = 0
    private var frames = 0
    private var windowWorst = 0.0
    private var windowHitches = 0
    /// Statistiche dall'ultimo `mark()`: servono al banco di prova.
    private(set) var spanFrames = 0, spanHitches = 0
    private(set) var spanWorst = 0.0, spanSum = 0.0
    private var target: CADisplayLinkProxy?

    func start() {
        guard target == nil else { return }
        target = CADisplayLinkProxy { [weak self] t, expected in self?.tick(t, expected) }
    }
    func mark() { spanFrames = 0; spanHitches = 0; spanWorst = 0; spanSum = 0 }
    private func tick(_ now: CFTimeInterval, _ expected: CFTimeInterval) {
        defer { last = now }
        guard last > 0 else { windowStart = now; return }
        let dt = now - last
        frames += 1; spanFrames += 1; spanSum += dt
        windowWorst = max(windowWorst, dt); spanWorst = max(spanWorst, dt)
        if dt > expected * 1.5 {
            windowHitches += 1; spanHitches += 1
            CraftPerf.signposter.emitEvent("fotogramma lento", "\(Int(dt * 1000), privacy: .public) ms")
        }
        if now - windowStart >= 1 {
            rate = frames; worstMs = windowWorst * 1000; hitches = windowHitches
            frames = 0; windowWorst = 0; windowHitches = 0; windowStart = now
        }
    }
}

/// Display link a passo massimo: su iPhone con ProMotion chiede fino a 120 Hz.
final class CADisplayLinkProxy: NSObject {
    private let handler: (CFTimeInterval, CFTimeInterval) -> Void
    #if canImport(UIKit)
    private var link: CADisplayLink?
    init(_ handler: @escaping (CFTimeInterval, CFTimeInterval) -> Void) {
        self.handler = handler; super.init()
        let l = CADisplayLink(target: self, selector: #selector(step(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common); link = l
    }
    @objc private func step(_ l: CADisplayLink) { handler(l.timestamp, l.targetTimestamp - l.timestamp) }
    #else
    private var link: CADisplayLink?
    init(_ handler: @escaping (CFTimeInterval, CFTimeInterval) -> Void) {
        self.handler = handler; super.init()
        if let screen = NSScreen.main {
            let l = screen.displayLink(target: self, selector: #selector(step(_:)))
            l.add(to: .main, forMode: .common); link = l
        }
    }
    @objc private func step(_ l: CADisplayLink) { handler(l.timestamp, l.targetTimestamp - l.timestamp) }
    #endif
}

/// Targhetta di misura: solo con `--perf-hud`.
struct CraftPerfHUD: View {
    @ObservedObject private var m = FrameMeter.shared
    var body: some View {
        Text("\(m.rate) fps · max \(Int(m.worstMs)) ms · scatti \(m.hitches)")
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(.black.opacity(0.7), in: Capsule()).foregroundStyle(.white)
            .padding(.top, 4).allowsHitTesting(false).accessibilityHidden(true)
            .onAppear { m.start() }
    }
}

/// Banco di prova ripetibile (Mac e simulatore, mai sul telefono dell'utente): `--bench --demo`.
/// Per ogni passaggio misura il blocco del thread principale (non dipende dallo schermo: funziona anche a coperchio chiuso),
/// il tempo e il numero delle chiamate al nucleo. Scrive una tabella in stdout e termina.
/// `--bench-swipe` prova invece il trascinamento fra le sezioni: passi da 8,3 ms (120 Hz), fotogrammi persi, pagine ricalcolate.
/// `--bench-rounds N` (3 di base), `--bench-screens training/esercizi,health/documenti` aggiunge aperture di schermate.
@MainActor
enum CraftBench {
    struct Row { let name: String; let blockMs: Double; let maxStallMs: Double; let coreMs: Double; let calls: Int; let top: String }

    static func startIfRequested(_ router: CraftRouter) {
        if CraftLaunch.args.contains("--bench-seduta") { router.open("seduta", area: .training) }
        if CraftLaunch.args.contains("--bench-swipe") { Task { @MainActor in await runSwipe(router) } }
        guard CraftLaunch.args.contains("--bench") else { return }
        Task { @MainActor in await run(router) }
    }

    /// Il dito finto del banco: lo fornisce la radice.
    struct Finger { let begin: (_ dir: Int) -> Void; let move: (_ x: CGFloat) -> Void; let end: (_ velocity: CGFloat) -> Void }
    static var finger: Finger?

    private static func runSwipe(_ router: CraftRouter) async {
        await settle(8)   // tutte le sezioni pronte
        guard let f = finger else { print("SWIPE nessun dito"); exit(1) }
        let rounds = Int(CraftLaunch.value("--bench-rounds") ?? "") ?? 3
        struct Phase { var worst = 0.0, lost = 0, frames = 0, bodies = 0 }
        var all: [String: Phase] = [:]
        // Un passo ogni 8,3 ms: quelli che saltano sono fotogrammi che a 120 Hz non arriverebbero allo schermo.
        func play(_ name: String, _ steps: Int, _ step: @escaping (Int) -> Void) async {
            let hz = 1.0 / 120, b0 = CraftPerf.bodyTotal, t0 = CACurrentMediaTime()
            var last = t0, worst = 0.0, lost = 0, k = 0
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                let t = Timer(timeInterval: hz, repeats: true) { t in
                    let n = CACurrentMediaTime(), gap = n - last; last = n
                    worst = max(worst, gap); lost += max(0, Int((gap / hz).rounded()) - 1)
                    MainActor.assumeIsolated { step(k) }; k += 1
                    if n - t0 > Double(steps) * hz { t.invalidate(); c.resume() }
                }
                RunLoop.main.add(t, forMode: .common)
            }
            var p = all[name] ?? Phase()
            p.worst = max(p.worst, worst); p.lost += lost; p.frames += steps; p.bodies += CraftPerf.bodyTotal - b0
            all[name] = p
        }
        let n = CraftArea.allCases.count
        for _ in 0..<rounds {
            for dir in [1, -1] {
                for _ in 1..<n {
                    var x: CGFloat = 0
                    await play("1 partenza" + (CraftLaunch.args.contains("--bench-detail") ? " \(dir) \(router.area.rawValue)" : ""), 6) { k in if k == 0 { f.begin(dir) } else { x -= CGFloat(dir) * 3; f.move(x) } }
                    await play("2 dito" + (CraftLaunch.args.contains("--bench-detail") ? " \(dir) \(router.area.rawValue)" : ""), 45) { _ in x -= CGFloat(dir) * 5; f.move(x) }
                    await play("3 rilascio" + (CraftLaunch.args.contains("--bench-detail") ? " \(dir) \(router.area.rawValue)" : ""), 40) { k in if k == 0 { f.end(-CGFloat(dir) * 700) } }
                    await play("4 arrivo" + (CraftLaunch.args.contains("--bench-detail") ? " \(dir) \(router.area.rawValue)" : ""), 40) { _ in }
                    await settle(0.3)
                }
            }
        }
        for (name, p) in all.sorted(by: { $0.key < $1.key }) {
            print(String(format: "SWIPE %@ | peggiore %.1f ms | persi %d su %d | pagine ricalcolate %d", name, p.worst * 1000, p.lost, p.frames, p.bodies))
        }
        print(String(localized: "SWIPE area finale \(router.area.rawValue) | \(CraftPerf.bodies)"))
        fflush(stdout); exit(0)
    }

    static func settle(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    /// Esegue `action`, poi lascia girare il thread principale per `window` secondi contando i blocchi.
    static func measure(_ name: String, window: Double = 0.7, _ action: () -> Void) async -> Row {
        CraftPerf.resetCore()
        var last = CACurrentMediaTime(); var maxGap = 0.0; var blocked = 0.0
        let tick = Timer.scheduledTimer(withTimeInterval: 0.002, repeats: true) { _ in
            let n = CACurrentMediaTime(); let gap = n - last; last = n
            maxGap = max(maxGap, gap); if gap > 0.008 { blocked += gap - 0.002 }
        }
        RunLoop.main.add(tick, forMode: .common)
        let t0 = CACurrentMediaTime(); last = t0
        action()
        let sync = CACurrentMediaTime() - t0   // costruzione sincrona fino al ritorno dell'azione
        await settle(window)
        tick.invalidate()
        let top = CraftPerf.topCore(2).map { "\($0.0) \(Int($0.1.total * 1000))ms×\($0.1.count)" }.joined(separator: "; ")
        return Row(name: name, blockMs: (blocked + sync) * 1000, maxStallMs: max(maxGap, sync) * 1000,
                   coreMs: CraftPerf.coreTotalMs, calls: CraftPerf.coreCalls, top: top)
    }

    static func run(_ router: CraftRouter) async {
        await settle(Double(CraftLaunch.value("--bench-attesa") ?? "") ?? 2.5)   // con 8 tutte le sezioni sono già pronte
        let rounds = Int(CraftLaunch.value("--bench-rounds") ?? "") ?? 3
        let order: [CraftArea] = [.training, .nutrition, .health, .mind, .more, .today]
        var rows: [Row] = []
        for round in 1...rounds {
            for a in order {
                let r = await measure("r\(round) → \(a.rawValue)") { router.select(a) }
                rows.append(r)
            }
        }
        for spec in (CraftLaunch.value("--bench-screens") ?? "").split(separator: ",") {
            let p = spec.split(separator: "/").map(String.init); guard p.count == 2, let a = CraftArea(rawValue: p[0]) else { continue }
            router.select(a); await settle(0.6)
            rows.append(await measure("apri \(spec)") { router.open(p[1], area: a) })
            router.root(); await settle(0.4)
        }
        print("BENCH name | blocco ms | stallo max ms | nucleo ms | chiamate | più pesanti")
        for r in rows {
            print(String(format: "BENCH %@ | %.1f | %.1f | %.1f | %d | %@", r.name, r.blockMs, r.maxStallMs, r.coreMs, r.calls, r.top))
        }
        let sw = rows.filter { $0.name.contains("→") }
        let mean = sw.map(\.blockMs).reduce(0, +) / Double(max(sw.count, 1))
        print(String(format: "BENCH-SUMMARY sezioni n=%d blocco medio %.1f ms, peggiore %.1f ms, stallo max %.1f ms, nucleo medio %.1f ms",
                     sw.count, mean, sw.map(\.blockMs).max() ?? 0, sw.map(\.maxStallMs).max() ?? 0,
                     sw.map(\.coreMs).reduce(0, +) / Double(max(sw.count, 1))))
        fflush(stdout); exit(0)
    }
}
