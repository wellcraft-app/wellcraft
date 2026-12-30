import Foundation
import simd

// Petto: spinte su panca, a terra e alle macchine, croci, piegamenti, dip, pullover.
// La panca piana con bilanciere sta in Bench.swift; qui se ne riusa il contatto calcolato.

let groupMoves: [Move] = chPresses() + chFlyes() + chStandingMoves() + chMachines() + chPushups() + chDips() + chPullovers() + chExtras() + chSecond() + chFourth()

private let chReach: Float = Dim.ua + Dim.fa + Dim.grip - 0.06
private let chForeGrip: Float = Dim.fa + Dim.grip

// MARK: - misure

/// Distanza con segno fra il corpo e il piano d'appoggio passante per `p` con normale `n` (verso il corpo): negativa = affonda.
private func chPadDist(_ b: Build, _ p: V3, _ n: V3) -> Float {
    var s: Float = -25
    while s < 60 { let d = bodyDist(b, p + n * s, groups: [G.torso, G.head]); if d <= 0 { break }; s += max(0.02, d * 0.8) }
    return s
}
/// Gomito dal fianco, visto sul piano frontale del torace (0 = lungo il fianco, 90 = in linea con le spalle).
private func chFlare(_ o: O, _ side: Float = 1) -> Float {
    let a = o.s.arm(side), z = o.s.chest.r.columns.2, u = a.el - a.sh
    return angle(u - z * dot(u, z), -o.s.chest.r.columns.1)
}
/// Verso del gomito che dà l'apertura voluta dal fianco, scegliendo il lato `toward`.
private func chPole(_ p: Pose, _ side: Float, _ hand: V3, _ flare: Float, toward: V3, palm: Bool = false, penalty: (V3) -> Float = { _ in 0 }) -> V3 {
    let k = solve(p), sh = k.arm(side).sh, z = k.chest.r.columns.2, y = k.chest.r.columns.1
    let u = normalize(hand - sh), a = perp(toward, u, V3(0, 0, 1)), c = cross(u, a)
    var best = a, cost = Float.infinity
    for i in -180...180 {
        let d = a * cos(rad(Float(i))) + c * sin(rad(Float(i)))
        let (el, _, _) = ik2(sh, hand, Dim.ua, palm ? Dim.fa : chForeGrip, d)
        let v = el - sh, f = angle(v - z * dot(v, z), -y)
        let out = (el.x - sh.x) * side
        let q = abs(f - flare) + Float(abs(i)) * 0.05 + (out < 0 ? -out * 2 : 0) + penalty(el)
        if q < cost { cost = q; best = d }
    }
    return best
}

/// Aria minima fra i cavi e il corpo, esclusi i 12 cm vicino alla mano che li impugna.
private func chCableAir(_ o: O) -> Float {
    var best: Float = 100
    for (a, c) in o.p.cables {
        let len = length(c - a); guard len > 14 else { continue }
        for i in 0...60 { let q = lerp(a, c, Float(i) / 60 * (len - 12) / len); best = min(best, bodyDist(o.b, q, groups: [G.torso, G.head, G.uL, G.uR, G.fL, G.fR, G.tL, G.tR])) }
    }
    return best
}

// MARK: - panche

/// Corpo sdraiato su una panca inclinata di `th` gradi (0 = piana, negativo = declinata).
private struct ChLie {
    var th: Float, top: Float, root: V3, neck: Float, lum: Float
    var u: V3 { V3(0, sin(rad(th)), -cos(rad(th))) }      // lungo lo schienale, verso la testa
    var n: V3 { V3(0, cos(rad(th)), sin(rad(th))) }       // fuori dallo schienale
    var hinge: V3 { V3(0, top, 0) }
    func base() -> Pose {
        var p = Pose()
        p.root = root; p.pitch = -(90 - th)
        p.lum = V3(lum, 0, 0); p.tho = V3(4, 0, 0); p.neck = V3(neck, 0, 0); p.protract = -1
        p.grips { _ in V3(1, 0, 0) }
        if th >= -5 {
            // piedi piatti a terra
            let z = root.z + (th > 5 ? 43 : 40)
            p.legs { s in .ik(V3(s * 21, Dim.ankleY, z), pole: V3(s * 0.35, 1, 0.5), toe: V3(s * 0.3, 0, 1)) }
        } else {
            // declinata: ginocchia oltre il bordo, caviglie sotto i rulli
            let r = root
            p.legs { s in .ik(V3(s * 12, r.y - 10, r.z + 58), pole: V3(s * 0.15, 1, 0.3), toe: V3(s * 0.15, -0.55, 0.83)) }
        }
        return p
    }
    func gap(_ b: Build, _ at: V3, x: Float) -> Float { chPadDist(b, hinge + u * dot(at - hinge, u) + V3(x, 0, 0), n) }
    func seatGap(_ s: Skel, _ b: Build) -> Float {
        th > 5 ? underside(b, x: 7, z: s.pelvis.pt(V3(0, -2, 0)).z) - top : gap(b, s.pelvis.pt(V3(0, -2, 0)), x: 7)
    }
}
private func chLie(_ th: Float) -> ChLie {
    var L = ChLie(th: th, top: th > 5 ? 45 : th < -5 ? 62 : Moves.benchTop, root: V3(), neck: 6, lum: -7)
    L.root = L.hinge + L.u * (th > 5 ? 9 : 2) + L.n * 11.5
    for _ in 0..<14 {
        var s = solve(L.base()); var b = Build(); b.body(s)
        L.root -= L.n * (L.gap(b, s.chest.pt(V3(0, 14, 0)), x: 9) + 0.5) * 0.9
        s = solve(L.base()); b = Build(); b.body(s)
        let g = L.seatGap(s, b)
        if th > 5 { L.root -= L.u * ((g + 0.5) / L.u.y * 0.5) } else { L.lum = max(-14, min(2, L.lum + (g + 0.5) * 0.7)) }
    }
    // la nuca si appoggia
    var lo: Float = -35, hi: Float = 35
    for _ in 0..<14 {
        L.neck = (lo + hi) / 2
        let s = solve(L.base()); var b = Build(); b.body(s)
        if L.gap(b, s.head.pt(V3(0, 17, 0)), x: 0) > -0.5 { hi = L.neck } else { lo = L.neck }
    }
    return L
}
private let chFlat = chLie(0), chInc = chLie(30), chDec = chLie(-15), chFloorLie = chFloor()

/// A terra: ginocchia piegate, piedi piatti.
private func chFloor() -> ChLie {
    var L = ChLie(th: 0, top: 0.6, root: V3(0, 12, 8), neck: 6, lum: -5)
    for _ in 0..<10 {
        var s = solve(L.base()); var b = Build(); b.body(s)
        L.root.y -= (L.gap(b, s.chest.pt(V3(0, 14, 0)), x: 9) + 0.5) * 0.9
        s = solve(L.base()); b = Build(); b.body(s)
        L.lum = max(-12, min(4, L.lum + (L.seatGap(s, b) + 0.5) * 0.7))
    }
    var lo: Float = -35, hi: Float = 45
    for _ in 0..<14 {
        L.neck = (lo + hi) / 2
        let s = solve(L.base()); var b = Build(); b.body(s)
        if L.gap(b, s.head.pt(V3(0, 17, 0)), x: 0) > -0.5 { hi = L.neck } else { lo = L.neck }
    }
    return L
}

private func chBenchProps(_ q: inout Props, _ L: ChLie) {
    if abs(L.th) < 1 { q.bench(z0: -78, z1: 26, top: L.top); return }
    let f = q.label()
    if L.th > 0 {
        let len: Float = 84
        q.pad(L.hinge + L.u * (len / 2), normal: L.n, up: L.u, halfLong: len / 2)
        q.box(V3(0, L.top - 3.5, 17), V3(14, 3.5, 14), round: 2.4)
        let under = L.hinge + L.u * 52 - L.n * 8
        q.cap(V3(0, 3, under.z), under, 2.6, label: f)
        q.box(V3(0, (L.top - 7) / 2, 17), V3(2.8, (L.top - 9) / 2, 2.8), round: 0.6, label: f)
        q.box(V3(0, 2.2, (under.z + 17) / 2), V3(3, 2.2, abs(17 - under.z) / 2 + 6), round: 0.8, label: f)
        for z in [under.z - 4, 30] { q.box(V3(0, 2.2, z), V3(22, 2.2, 2.8), round: 0.8, label: f) }
    } else {
        let mid = L.hinge + L.u * 27
        q.pad(mid, normal: L.n, up: L.u, halfLong: 55)
        for d: Float in [-18, 64] {
            let c = L.hinge + L.u * d - L.n * 9
            q.box(V3(0, c.y / 2, c.z), V3(2.8, c.y / 2, 2.8), round: 0.6, label: f)
            q.box(V3(0, 2.2, c.z), V3(22, 2.2, 2.8), round: 0.8, label: f)
        }
        // rulli sopra il collo del piede e sostegno
        let a = V3(0, L.root.y - 10, L.root.z + 58)
        q.roller(a + V3(0, 9.5, 5), half: 22, r: 4.4)
        q.box(V3(0, (a.y + 9) / 2, a.z + 10), V3(2.4, (a.y + 9) / 2, 2.4), round: 0.6, label: f)
        q.box(V3(0, 2.2, a.z + 10), V3(20, 2.2, 2.8), round: 0.8, label: f)
    }
}

private func chLieRules(_ L: ChLie, floor: Bool = false) -> [Rule] {
    let name = floor ? "a terra" : "sulla panca"
    return [
        Rule("scapole \(name) (cm)", nil, -1.6...0.1) { L.gap($0.b, $0.s.chest.pt(V3(0, 14, 0)), x: 9) },
        Rule("glutei \(name) (cm)", nil, -1.6...0.2) { L.seatGap($0.s, $0.b) },
        Rule("nuca \(name) (cm)", nil, -1.6...0.1) { L.gap($0.b, $0.s.head.pt(V3(0, 17, 0)), x: 0) }
    ]
}

// MARK: - spinte da sdraiati

private enum ChTool { case bar, smith, dumbbell, neutral, kettlebell, cable }

/// Spinta da sdraiato. t = 0 attrezzo in basso, t = 1 braccia distese. `sides` = lati che lavorano.
private func chPress(id: String, title: String, lie L: ChLie, tool: ChTool, width: Float = 1.85, floor: Bool = false,
                     sides: [Float] = [1, -1], alternate: Bool = false, covers: [String], note: String,
                     primary: [Mu] = [.petto], secondary: [Mu] = [.tricipiti, .spalle]) -> Move {
    let isBar = tool == .bar || tool == .smith
    var probe = L.base()
    var sh = solve(probe).L.sh
    var low = V3(0, 0, 0), half: Float = 30
    let contact: ClosedRange<Float> = L.th > 5 ? 13...17 : L.th < -5 ? 3...9 : 7...12
    for _ in 0..<3 {
        if isBar && !floor {
            var b = Build(); let s = solve(L.base()); b.body(s)
            var best: Float = 1e4
            for c in stride(from: contact.lowerBound, through: contact.upperBound, by: 0.25) {
                let at = s.chest.pt(V3(0, c, 11))
                var h = at.y + 22
                while barGap(b, V3(0, h, at.z)) > 0.02 && h > at.y - 20 { h -= 0.02 }
                let dy = h - chForeGrip - sh.y, dz = at.z - sh.z
                let g = sh.x + max(0, Dim.ua * Dim.ua - dy * dy - dz * dz).squareRoot()
                let score = abs(g - width * Dim.biacromial / 2)
                if score < best { best = score; half = width > 2 ? width * Dim.biacromial / 2 : min(g, width * Dim.biacromial / 2 + 1); low = V3(0, h, at.z) }
            }
        } else {
            let gx: Float = floor ? (tool == .neutral ? 27 : 37) : tool == .neutral ? 28.5 : L.th > 5 ? 35 : 33
            // a terra la discesa finisce quando il braccio tocca il pavimento
            let h: Float = floor ? 4.6 + chForeGrip : sh.y + 12
            let ey = h - chForeGrip - sh.y, dx = gx - sh.x
            let dz = max(0, Dim.ua * Dim.ua - dx * dx - ey * ey).squareRoot()
            half = gx; low = V3(0, h, sh.z + dz)
        }
        probe.arms { s in .grip(V3(s * half, low.y, low.z), pole: V3(s * 0.6, -0.6, 0.5)) }
        sh = solve(probe).L.sh
    }
    let topX: Float = isBar ? half : sh.x
    let dxT = topX - sh.x
    var high = V3(0, sh.y + max(0, chReach * chReach - dxT * dxT).squareRoot(), tool == .smith ? low.z : sh.z)
    if tool == .smith { let dz = low.z - sh.z; high.y = sh.y + max(0, chReach * chReach - dxT * dxT - dz * dz).squareRoot() }
    // la spalla sale un poco col braccio: la quota di arrivo si ricalcola a braccia alte
    for _ in 0..<4 {
        var p = L.base(); p.arms { s in .grip(V3(s * topX, high.y, high.z), pole: V3(s, -0.2, 0.2)) }
        let q = solve(p).L.sh, dx = topX - q.x, dz = high.z - q.z
        high = V3(0, q.y + max(0, chReach * chReach - dx * dx - dz * dz).squareRoot(), tool == .smith ? low.z : q.z)
    }
    let basePole = normalize(V3(half - sh.x, low.y - chForeGrip - sh.y, low.z - sh.z))
    let lowP = low, highP = high, halfW = half
    // manubri e kettlebell: avambraccio verticale per tutta la corsa, è il braccio che ruota attorno alla spalla
    let dxL = half - sh.x, eyL = low.y - chForeGrip - sh.y
    let elbowLow = V3(dxL, eyL, max(0, Dim.ua * Dim.ua - dxL * dxL - eyL * eyL).squareRoot()) / Dim.ua
    func hand(_ t: Float) -> V3 { V3(lerp(halfW, topX, smooth01(t)), lerp(lowP.y, highP.y, t), lerp(lowP.z, highP.z, smooth01(t))) }
    var rules: [Rule] = []
    let work = sides[0]
    if isBar && !floor {
        rules += [
            Rule("aria fra asta e petto (cm)", 0, -0.15...0.15) { barGap($0.b, $0.gripC) },
            Rule("punto di contatto sul torace (capezzoli ≈ 7,5; clavicole ≈ 21)", 0, L.th > 5 ? 12.5...18 : L.th < -5 ? 2...9.5 : 6...12.5) { $0.onChest($0.gripC).y }
        ]
    }
    if floor {
        rules.append(Rule("gomito appoggiato a terra (altezza del centro, cm)", 0, 3.5...6) { $0.s.arm(work).el.y })
    }
    if !isBar && !floor {
        rules.append(Rule("pugni all'altezza del petto (cm sopra la spalla)", 0, 8...15) { $0.s.arm(work).grip.y - $0.s.arm(work).sh.y })
    }
    rules += [
        Rule("avambraccio dalla verticale", 0, 0...(width > 2 ? 20 : tool == .smith ? 14 : 9)) { $0.forearm(work) },
        Rule("gomito dal fianco", 0, tool == .neutral ? 20...55 : floor ? 35...75 : 40...78) { chFlare($0, work) },
        Rule("gomito disteso", 1, 170...180) { $0.elbow(work) },
        isBar ? Rule("avambraccio visto di lato lungo la corsa (gradi dalla verticale)", nil, 0...(tool == .smith ? 20 : 16)) { o in let a = o.s.arm(work); return abs(atan2(a.wr.z - a.el.z, a.wr.y - a.el.y)) * 180 / .pi }
              : Rule("avambraccio dalla verticale lungo la corsa", nil, 0...10) { $0.forearm(work) },
        Rule("gomito mai oltre la spalla verso la testa (cm verso i piedi)", nil, -3...40) { $0.s.arm(work).el.z - $0.s.arm(work).sh.z },
        Rule("polso in linea", nil, 0...5) { $0.wrist(work) }
    ]
    if isBar { rules.append(Rule("presa / larghezza spalle", nil, floor ? 1.5...2.1 : width > 2 ? 2...2.35 : 1.4...2) { $0.gripWidth }) }
    if tool == .smith {
        rules.append(Rule("asta sulle guide: spostamento orizzontale (cm)", nil, -0.1...0.1) { $0.gripC.z - lowP.z })
    } else {
        rules.append(Rule("mano sopra la spalla a braccia tese, lungo il corpo (cm)", 1, -1.5...1.5) { $0.s.arm(work).grip.z - $0.s.arm(work).sh.z })
    }
    if !isBar && sides.count == 2 {
        rules.append(Rule("aria fra i due attrezzi (cm)", nil, 2...200) { o in o.s.L.grip.x - o.s.R.grip.x - (tool == .dumbbell ? 28 : 12.4) })
    }
    if !floor && L.th > -5 { rules.append(Rule("stinco dalla verticale", nil, 0...18) { $0.shin() }) }
    rules += chLieRules(L, floor: floor)
    if tool == .cable { rules.append(Rule("cavi liberi dal corpo (cm)", nil, 0.3...200) { chCableAir($0) }) }

    return Move(id: id, title: title, primary: primary, secondary: secondary, cam: Cam(az: tool == .smith ? 50 : 58, el: 17), rest: alternate ? 0.5 : 1, frames: alternate ? 30 : 28,
        pose: { t in
            var p = L.base()
            for s: Float in [1, -1] {
                if sides.contains(s) {
                    let tt = alternate ? (s > 0 ? t : 1 - t) : t
                    if isBar {
                        var h = hand(tt); h.x *= s
                        var hp = hand(min(tt, 0.86)); hp.x *= s
                        let e = elbowUnder(solve(p).arm(s).sh, hp, V3(s * basePole.x, basePole.y, basePole.z))
                        if s > 0 { p.armL = .grip(h, pole: e) } else { p.armR = .grip(h, pole: e) }
                    } else {
                        func dir(_ t: Float) -> V3 { var d = slerpDir(elbowLow, V3(0, 1, 0), t); d.x *= s; return d }
                        for _ in 0..<4 {
                            let h = solve(p).arm(s).sh + dir(tt) * Dim.ua + V3(0, chForeGrip, 0)
                            if s > 0 { p.armL = .grip(h, pole: dir(min(tt, 0.9))) } else { p.armR = .grip(h, pole: dir(min(tt, 0.9))) }
                        }
                    }
                    if tool == .neutral || tool == .kettlebell { if s > 0 { p.gripAxisL = L.u } else { p.gripAxisR = L.u } }
                } else {
                    // mano libera appoggiata sull'addome
                    let k = solve(p), h = k.lumbar.pt(V3(s * 7, 2, 13.5))
                    if s > 0 { p.armL = .palm(h, pole: V3(s, -0.3, 0), hand: V3(-s, 0, -0.1)) } else { p.armR = .palm(h, pole: V3(s, -0.3, 0), hand: V3(-s, 0, -0.1)) }
                }
            }
            return p
        },
        props: { k, _ in
            var q = Props()
            if floor { q.mat(z0: -82, z1: 75) } else { chBenchProps(&q, L) }
            switch tool {
            case .bar: q.barbell((k.L.grip + k.R.grip) / 2, half: 80, plate: floor ? 19 : 16, collar: 65.5)
            case .smith:
                let c = (k.L.grip + k.R.grip) / 2
                q.barbell(c, half: 80, plate: 16, collar: 65.5)
                let f = q.label(), top = highP.y + 28
                for s: Float in [-1, 1] {
                    q.box(V3(s * 60, top / 2, lowP.z - 6), V3(2.2, top / 2, 2.2), round: 0.6, label: f)
                    q.cap(V3(s * 60, c.y, lowP.z - 6), V3(s * 60, c.y, lowP.z), 2.4)
                    q.box(V3(s * 60, 2.2, lowP.z - 6), V3(3, 2.2, 34), round: 0.8, label: f)
                }
            case .dumbbell, .neutral:
                for s in sides { q.dumbbell(k.arm(s).grip, axis: k.arm(s).hand.r.columns.0, half: tool == .neutral ? 12 : 14) }
            case .cable:
                for s in sides {
                    let g = k.arm(s).grip, ax = k.arm(s).hand.r.columns.0, a = V3(s * 78, 24, -48)
                    q.handle(g - ax * 6, g + ax * 6)
                    q.pulley(a, column: V3(s * 84, 0, -48), height: 70)
                    q.cable(a, g)
                }
            case .kettlebell:
                for s in sides { q.kettlebell(k.arm(s).grip, down: V3(s, -0.45, -0.1), axis: L.u) }
            }
            return q
        },
        rules: rules, covers: covers, note: note)
}

private let chSrc = "Tecnica comune (Sandler, NASM per la panca piana: non rilette); fonte non letta"

private func chPresses() -> [Move] {
    [
        chPress(id: "bench_dumbbell", title: "Panca piana con manubri", lie: chFlat, tool: .dumbbell, covers: ["db_bench_press"], note: chSrc),
        chPress(id: "bench_dumbbell_neutral", title: "Panca con manubri a presa neutra", lie: chFlat, tool: .neutral, covers: ["fx_dumbbell_bench_press_with_neutral_grip"], note: chSrc),
        chPress(id: "incline_bench_barbell", title: "Panca inclinata con bilanciere", lie: chInc, tool: .bar, width: 1.75, covers: ["incline_bench_press"], note: chSrc),
        chPress(id: "incline_bench_dumbbell", title: "Panca inclinata con manubri", lie: chInc, tool: .dumbbell, covers: ["db_incline_press"], note: chSrc),
        chPress(id: "incline_bench_dumbbell_neutral", title: "Panca inclinata con manubri a presa neutra", lie: chInc, tool: .neutral, covers: ["fx_incline_dumbbell_bench_with_palms_facing_in", "fx_hammer_grip_incline_db_bench_press"], note: chSrc),
        chPress(id: "decline_bench_barbell", title: "Panca declinata con bilanciere", lie: chDec, tool: .bar, covers: ["fx_decline_barbell_bench_press"], note: chSrc),
        chPress(id: "decline_bench_dumbbell", title: "Panca declinata con manubri", lie: chDec, tool: .dumbbell, covers: ["fx_decline_dumbbell_bench_press"], note: chSrc),
        chPress(id: "bench_barbell_wide", title: "Panca piana a presa larga", lie: chFlat, tool: .bar, width: 2.15, covers: ["fx_wide_grip_barbell_bench_press"], note: chSrc + "; presa larga entro 81 cm fra gli indici"),
        chPress(id: "decline_bench_barbell_wide", title: "Panca declinata a presa larga", lie: chDec, tool: .bar, width: 2.05, covers: ["fx_wide_grip_decline_barbell_bench_press"], note: chSrc),
        chPress(id: "smith_bench", title: "Panca piana al multipower", lie: chFlat, tool: .smith, width: 1.8, covers: ["smith_bench_press"], note: chSrc),
        chPress(id: "smith_incline_bench", title: "Panca inclinata al multipower", lie: chInc, tool: .smith, width: 1.75, covers: ["fx_smith_machine_incline_bench_press"], note: chSrc),
        chPress(id: "smith_decline_bench", title: "Panca declinata al multipower", lie: chDec, tool: .smith, width: 1.8, covers: ["fx_decline_smith_press", "fx_smith_machine_decline_press"], note: chSrc),
        chPress(id: "bench_dumbbell_one_arm", title: "Panca con manubrio a un braccio", lie: chFlat, tool: .dumbbell, sides: [1], covers: ["fx_one_arm_dumbbell_bench_press"], note: chSrc),
        chPress(id: "floor_press_barbell", title: "Floor press con bilanciere", lie: chFloorLie, tool: .bar, floor: true, covers: ["fx_floor_press"], note: "Tecnica comune, fonte non letta: si scende finché il braccio tocca terra", primary: [.petto, .tricipiti], secondary: [.spalle]),
        chPress(id: "floor_press_dumbbell", title: "Spinta a terra con manubri", lie: chFloorLie, tool: .dumbbell, floor: true, covers: ["fx_dumbbell_floor_press"], note: "Tecnica comune, fonte non letta", primary: [.petto, .tricipiti], secondary: [.spalle]),
        chPress(id: "floor_press_kettlebell_one_arm", title: "Spinta a terra con kettlebell a un braccio", lie: chFloorLie, tool: .kettlebell, floor: true, sides: [1], covers: ["fx_one_arm_kettlebell_floor_press"], note: "Tecnica comune, fonte non letta"),
        chPress(id: "floor_press_kettlebell_alternating", title: "Spinta a terra con kettlebell alternata", lie: chFloorLie, tool: .kettlebell, floor: true, alternate: true, covers: ["fx_alternating_floor_press"], note: "Tecnica comune, fonte non letta: un braccio spinge mentre l'altro scende")
    ]
}

// MARK: - croci da sdraiati

private let chFlyElbow: Float = 152
private var chFlyReach: Float { (Dim.ua * Dim.ua + chForeGrip * chForeGrip - 2 * Dim.ua * chForeGrip * cos(rad(chFlyElbow))).squareRoot() }

/// Croce: il braccio gira attorno alla spalla nel piano frontale del busto, gomito fermo. t = 0 aperte, t = 1 chiuse.
private func chLyingFly(id: String, title: String, lie L: ChLie, sides: [Float] = [1, -1], cable: Bool = false, covers: [String]) -> Move {
    let work = sides[0]
    func hand(_ p: Pose, _ s: Float, _ t: Float) -> (V3, V3) {
        var q = p
        var h = V3(0, 0, 0), pole = V3(0, 0, 0)
        for _ in 0..<3 {
            let sh = solve(q).arm(s).sh
            let close = asin(max(-1, min(1, (7.5 - sh.x * s) / chFlyReach))) * 180 / .pi
            let f = rad(lerp(84, close, smooth01(t)))
            // il peso tira verso il basso: le braccia si chiudono sulla verticale, su qualunque inclinazione
            h = sh + (V3(0, 1, 0) * cos(f) + V3(s, 0, 0) * sin(f)) * chFlyReach
            pole = V3(s, 0, 0) * cos(f) - V3(0, 1, 0) * sin(f)
            if s > 0 { q.armL = .grip(h, pole: pole) } else { q.armR = .grip(h, pole: pole) }
        }
        return (h, pole)
    }
    var rules: [Rule] = [
        Rule("gomito con piega costante", nil, 145...162) { $0.elbow(work) },
        Rule("braccia aperte: pugni rispetto alla spalla, verso l'alto (cm)", 0, 2...12) { o in o.s.arm(work).grip.y - o.s.arm(work).sh.y },
        Rule("braccia aperte: ampiezza laterale dalla spalla (cm)", 0, 50...66) { o in (o.s.arm(work).grip.x - o.s.arm(work).sh.x) * work },
        Rule("in chiusura pugni vicini alla linea mediana (cm)", 1, 5...10) { o in o.s.arm(work).grip.x * work },
        Rule("in chiusura braccio sulla verticale della spalla, visto di lato", 1, 0...3) { o in angle(o.s.arm(work).grip - o.s.arm(work).sh - V3(o.s.arm(work).grip.x - o.s.arm(work).sh.x, 0, 0), V3(0, 1, 0)) },
        Rule("polso in linea", nil, 0...5) { $0.wrist(work) }
    ]
    rules += chLieRules(L)
    if cable { rules.append(Rule("cavi liberi dal corpo (cm)", nil, 0.3...200) { chCableAir($0) }) }
    let pulley = { (s: Float) -> V3 in L.hinge + L.u * 26 + V3(s * 105, -L.hinge.y + 14, 0) }
    return Move(id: id, title: title, primary: [.petto], secondary: [.spalle], cam: Cam(az: 28, el: 30), rest: 0, frames: 28,
        pose: { t in
            var p = L.base()
            for s: Float in [1, -1] {
                if sides.contains(s) {
                    let (h, pole) = hand(p, s, t)
                    if s > 0 { p.armL = .grip(h, pole: pole); p.gripAxisL = L.u } else { p.armR = .grip(h, pole: pole); p.gripAxisR = L.u }
                } else {
                    let k = solve(p), h = k.lumbar.pt(V3(s * 7, 2, 13.5))
                    if s > 0 { p.armL = .palm(h, pole: V3(s, -0.3, 0), hand: V3(-s, 0, -0.1)) } else { p.armR = .palm(h, pole: V3(s, -0.3, 0), hand: V3(-s, 0, -0.1)) }
                }
            }
            return p
        },
        props: { k, _ in
            var q = Props(); chBenchProps(&q, L)
            for s in sides {
                if cable {
                    let g = k.arm(s).grip, ax = k.arm(s).hand.r.columns.0
                    q.handle(g - ax * 6, g + ax * 6)
                    q.pulley(pulley(s), column: V3(s * 110, 0, pulley(s).z), height: 70)
                    q.cable(pulley(s), g)
                } else { q.dumbbell(k.arm(s).grip, axis: k.arm(s).hand.r.columns.0, half: 12) }
            }
            return q
        },
        rules: rules, covers: covers, note: "Tecnica comune, fonte non letta: gomito appena piegato e fermo, discesa fino all'altezza delle spalle")
}

private func chFlyes() -> [Move] {
    [
        chLyingFly(id: "fly_dumbbell", title: "Croci con manubri", lie: chFlat, covers: ["db_fly"]),
        chLyingFly(id: "fly_dumbbell_incline", title: "Croci su panca inclinata", lie: chInc, covers: ["fx_incline_dumbbell_flyes"]),
        chLyingFly(id: "fly_dumbbell_decline", title: "Croci declinate con manubri", lie: chDec, covers: ["fx_decline_dumbbell_flyes"]),
        chLyingFly(id: "fly_dumbbell_one_arm", title: "Croce a un braccio su panca piana", lie: chFlat, sides: [1], covers: ["fx_one_arm_flat_bench_dumbbell_flye"]),
        chLyingFly(id: "fly_cable_bench", title: "Croci ai cavi su panca piana", lie: chFlat, cable: true, covers: ["fx_flat_bench_cable_flyes"]),
        chLyingFly(id: "fly_cable_incline", title: "Croci ai cavi su panca inclinata", lie: chInc, cable: true, covers: ["fx_incline_cable_flye"])
    ]
}

// MARK: - in piedi e seduti: croci e spinte

/// In piedi, un piede avanti, busto appena inclinato.
private func chStand(_ lean: Float) -> Pose {
    var p = Pose()
    p.legL = .track(V3(12, Dim.ankleY, 20), toe: V3(0.1, 0, 1))
    p.legR = .track(V3(-12, Dim.ankleY, -18), toe: V3(-0.2, 0, 1))
    p.root = V3(0, Dim.hipY - 5, 0); p.pitch = lean; p.neck = V3(-lean * 0.6, 0, 0)
    p.grips { _ in V3(0, 1, 0) }
    return p
}
/// Seduto con la schiena allo schienale reclinato di `recline` gradi dalla verticale.
private func chSeat(_ recline: Float) -> Pose {
    var p = Pose()
    p.root = V3(0, 57, 0); p.pitch = -recline; p.lum = V3(-3, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(recline * 0.7, 0, 0); p.protract = -1
    p.legs { s in .ik(V3(s * 19, Dim.ankleY, 40), pole: V3(s * 0.25, 1, 0.6), toe: V3(s * 0.2, 0, 1)) }
    p.grips { _ in V3(0, 1, 0) }
    return p
}
private func chSeatProps(_ q: inout Props, _ recline: Float) {
    let s = solve(chSeat(recline)); var b = Build(); b.body(s)
    let n = V3(0, sin(rad(recline)), cos(rad(recline))), up = V3(0, cos(rad(recline)), -sin(rad(recline)))
    let at = s.chest.pt(V3(0, 6, 0))
    var d: Float = -30
    while d < 20 { if bodyDist(b, at + n * d, groups: [G.torso]) <= 0 { break }; d += 0.05 }
    let face = at + n * (d + 0.5)
    q.pad(face - up * 2, normal: n, up: up, halfLong: 36)
    let top = underside(b, x: 7, z: -2) + 0.6
    q.box(V3(0, top - 3.5, 8), V3(16, 3.5, 17), round: 2.4)
    let f = q.label()
    q.box(V3(0, (top - 7) / 2, 6), V3(3, (top - 7) / 2, 3), round: 0.6, label: f)
    q.box(V3(0, 40, face.z - 9), V3(3, 40, 3), round: 0.6, label: f)
    q.box(V3(0, 2.2, (face.z - 9 + 6) / 2), V3(3, 2.2, abs(face.z - 15) / 2 + 5), round: 0.8, label: f)
}

private enum ChRig { case cable(V3), band(V3), deck, pullApart, crossed(V3) }

/// Apertura e chiusura attorno alla spalla: `from` e `to` = direzioni spalla-mano (lato sinistro, assi del mondo).
private func chArc(id: String, title: String, base: @escaping () -> Pose, from: V3, to: V3, rig: ChRig, sides: [Float] = [1, -1],
                   seated: Float? = nil, extra: [Rule], covers: [String], note: String, cam: Cam = Cam(az: 34, el: 22),
                   elbow: Float = chFlyElbow, primary: [Mu] = [.petto], secondary: [Mu] = [.spalle]) -> Move {
    let work = sides[0]
    let reach = (Dim.ua * Dim.ua + chForeGrip * chForeGrip - 2 * Dim.ua * chForeGrip * cos(rad(elbow))).squareRoot()
    func build(_ t: Float) -> Pose {
        var p = base()
        for s: Float in [1, -1] {
            guard sides.contains(s) else {
                // mano libera sul fianco
                let h = solve(p).pelvis.pt(V3(s * 16, 9, 2))
                if s > 0 { p.armL = .grip(h, pole: V3(s, 0, -0.4)) } else { p.armR = .grip(h, pole: V3(s, 0, -0.4)) }
                continue
            }
            var h = V3(), pole = V3()
            for _ in 0..<4 {
                let sh = solve(p).arm(s).sh
                var d = slerpDir(from, to, smooth01(t)); d.x *= s
                h = sh + d * reach
                // gomito in fuori e indietro, come nell'abbraccio di un albero
                pole = normalize(V3(s * 0.8, -0.25, -0.55))
                if s > 0 { p.armL = .grip(h, pole: pole) } else { p.armR = .grip(h, pole: pole) }
            }
        }
        return p
    }
    var rules: [Rule] = [
        Rule("gomito con piega costante", nil, (elbow - 7)...min(180, elbow + 10)) { $0.elbow(work) },
        Rule("schiena neutra", nil, -12...6) { $0.spine },
        Rule("polso in linea", nil, 0...5) { $0.wrist(work) }
    ]
    rules += extra
    if case .cable = rig { rules.append(Rule("cavi liberi dal corpo (cm)", nil, 0.3...200) { chCableAir($0) }) }
    if case .band = rig { rules.append(Rule("elastico libero dal corpo (cm)", nil, 0.3...200) { chCableAir($0) }) }
    var load: Float? = nil
    if seated == nil { load = 0 }
    return Move(id: id, title: title, primary: primary, secondary: secondary, cam: cam, rest: 1, frames: 28,
        pose: build,
        props: { k, _ in
            var q = Props()
            if let r = seated { chSeatProps(&q, r) }
            for s in sides {
                let g = k.arm(s).grip, ax = k.arm(s).hand.r.columns.0
                switch rig {
                case .cable(let at):
                    var a = at; a.x *= s
                    q.handle(g - ax * 6, g + ax * 6)
                    q.pulley(a, column: V3(a.x + s * 6, 0, a.z), height: max(a.y + 8, 190))
                    q.cable(a, g)
                case .band(let at):
                    var a = at; a.x *= s
                    q.handle(g - ax * 6, g + ax * 6, r: 1.6)
                    q.cable(a, g)
                    let f = q.label()
                    q.box(V3(a.x, a.y / 2 + 6, a.z), V3(3, a.y / 2 + 6, 3), round: 0.8, label: f)
                    q.box(V3(a.x, 2, a.z), V3(16, 2, 16), round: 0.8, label: f)
                case .crossed(let at):
                    var a = at; a.x *= -s
                    q.handle(g - ax * 6, g + ax * 6)
                    q.pulley(a, column: V3(a.x - s * 6, 0, a.z), height: max(a.y + 8, 190))
                    q.cable(a, g)
                case .pullApart:
                    if s > 0 || sides.count == 1 { q.cable(k.L.grip, k.R.grip) }
                case .deck:
                    let sh = k.arm(s).sh, piv = V3(sh.x, sh.y + 40, sh.z)
                    q.handle(g - V3(0, 7, 0), g + V3(0, 7, 0), r: 1.8)
                    let top = V3(g.x, piv.y, g.z)
                    q.cap(piv, top, 2.0)
                    q.cap(top, g + V3(0, 7, 0), 1.8)
                    let f = q.label()
                    q.cap(piv - V3(0, 4, 0), piv + V3(0, 6, 0), 3.2, label: f)
                    // il montante sta dietro lo schienale; nel pec deck inverso dalla parte del petto
                    let post = sh.z + (from.z > 0.9 ? 56 : -18)
                    q.cap(piv, V3(0, piv.y, post), 2.2, label: f)
                    q.cap(V3(0, 4, post), V3(0, piv.y, post), 2.6, label: f)
                }
            }
            return q
        },
        rules: rules, covers: covers, load: load, loadAt: { $0.pelvis.o }, note: note)
}

private func chHandRel(_ o: O, _ s: Float) -> V3 { o.s.arm(s).grip - o.s.arm(s).sh }

private func chCrossover(id: String, title: String, level: Int, sides: [Float] = [1, -1], rig: ChRig? = nil, covers: [String]) -> Move {
    // 0 = cavi alti, 1 = medi, 2 = bassi
    let from: V3 = [V3(0.9, 0.34, 0.08), V3(0.99, 0.0, 0.1), V3(0.62, -0.78, 0.06)][level]
    let to: V3 = [V3(-0.2, -0.66, 0.73), V3(-0.2, -0.2, 0.96), V3(-0.22, 0.02, 0.97)][level]
    let at: V3 = [V3(92, 188, -14), V3(92, 134, -20), V3(80, 22, -18)][level]
    let w = sides[0]
    var extra: [Rule] = [
        Rule("in apertura mano non oltre il piano della schiena (cm davanti alla spalla)", 0, 0...16) { chHandRel($0, w).z },
        Rule("in chiusura mani davanti alla linea mediana (cm)", 1, -4...10) { o in o.s.arm(w).grip.x * w }
    ]
    switch level {
    case 0:
        extra += [Rule("partenza sopra la spalla (cm)", 0, 8...30) { chHandRel($0, w).y },
                  Rule("arrivo davanti al basso petto e alle anche (cm sotto la spalla)", 1, -48 ... -28) { chHandRel($0, w).y }]
    case 1:
        extra += [Rule("partenza all'altezza delle spalle (cm)", 0, -8...8) { chHandRel($0, w).y },
                  Rule("arrivo davanti al petto (cm sotto la spalla)", 1, -20 ... -5) { chHandRel($0, w).y }]
    default:
        extra += [Rule("partenza in basso, verso le anche (cm sotto la spalla)", 0, -55 ... -35) { chHandRel($0, w).y },
                  Rule("arrivo all'altezza del petto alto (cm dalla spalla)", 1, -8...6) { chHandRel($0, w).y }]
    }
    return chArc(id: id, title: title, base: { chStand(level == 2 ? 6 : 14) }, from: from, to: to, rig: rig ?? .cable(at), sides: sides,
                 extra: extra, covers: covers, note: "Tecnica comune, fonte non letta: gomito fisso, passo avanti, busto appena inclinato")
}

/// Spinta orizzontale o inclinata in piedi con cavi o elastico, e spinta su panca ai cavi.
private func chStandPress(id: String, title: String, sides: [Float] = [1, -1], band: Bool, covers: [String]) -> Move {
    let w = sides[0]
    func build(_ t: Float) -> Pose {
        var p = chStand(10)
        p.grips { s in V3(s * 0.5, 0.87, 0) }
        for s: Float in [1, -1] {
            var h = V3(), pole = V3()
            for _ in 0..<4 {
                let sh = solve(p).arm(s).sh
                let lo = sh + V3(s * 18, -11, 23)
                let dx: Float = -s * 8, dy: Float = -10
                let hi = V3(sh.x + dx, sh.y + dy, sh.z + (chReach * chReach - dx * dx - dy * dy).squareRoot())
                h = lerp(lo, hi, t)
                pole = normalize(V3(s * 0.75, -0.45, -0.6))
                if s > 0 { p.armL = .grip(h, pole: pole) } else { p.armR = .grip(h, pole: pole) }
            }
        }
        return p
    }
    let at = V3(108, 142, -70)
    return Move(id: id, title: title, primary: [.petto], secondary: [.tricipiti, .spalle], cam: Cam(az: 62, el: 11), rest: 1, frames: 26,
        pose: build,
        props: { k, _ in
            var q = Props()
            for s in sides {
                let g = k.arm(s).grip, ax = k.arm(s).hand.r.columns.0
                var a = at; a.x *= s
                q.handle(g - ax * 6, g + ax * 6)
                q.cable(a, g)
                if band {
                    let f = q.label()
                    q.box(V3(a.x, 72, a.z), V3(3, 72, 3), round: 0.8, label: f)
                    q.box(V3(a.x, 2, a.z), V3(14, 2, 14), round: 0.8, label: f)
                } else { q.pulley(a, column: V3(a.x + s * 6, 0, a.z), height: 180) }
            }
            return q
        },
        rules: [
            Rule("partenza: mani accanto al petto (cm davanti alla spalla)", 0, 18...27) { chHandRel($0, w).z },
            Rule("gomito piegato in partenza", 0, 55...100) { $0.elbow(w) },
            Rule("gomito dal fianco", 0, 40...75) { chFlare($0, w) },
            Rule("braccia distese all'arrivo", 1, 168...180) { $0.elbow(w) },
            Rule("mani all'altezza del petto (cm sotto la spalla)", nil, -16 ... -6) { chHandRel($0, w).y },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("polso in linea", nil, 0...5) { $0.wrist(w) },
            Rule("cavi liberi dal corpo (cm)", nil, 0.3...200) { chCableAir($0) }
        ],
        covers: covers, load: 0, note: "Tecnica comune, fonte non letta: passo avanti, spinta davanti al petto senza muovere il busto")
}

private func chStandingMoves() -> [Move] {
    let deckRules: [Rule] = [
        Rule("braccia aperte di lato (cm davanti alla spalla)", 0, 0...14) { chHandRel($0, 1).z },
        Rule("mani quasi all'altezza delle spalle (cm sotto)", nil, -14...0) { chHandRel($0, 1).y },
        Rule("in chiusura mani davanti al centro (cm)", 1, 3...10) { $0.s.L.grip.x },
        Rule("schiena allo schienale: busto dalla verticale", nil, 0...10) { $0.trunk }
    ]
    return [
        chCrossover(id: "crossover_cable_high", title: "Croci ai cavi alti", level: 0, covers: ["fx_cable_crossover"]),
        chCrossover(id: "crossover_cable_low", title: "Croci ai cavi bassi", level: 2, covers: ["fx_low_cable_crossover"]),
        chCrossover(id: "crossover_cable_one_arm", title: "Croci al cavo a un braccio", level: 1, sides: [1], covers: ["cable_fly_single", "fx_single_arm_cable_crossover"]),
        chArc(id: "pec_deck", title: "Pec deck", base: { chSeat(4) }, from: V3(0.98, -0.14, 0.1), to: V3(-0.19, -0.17, 0.97), rig: .deck,
              seated: 4, extra: deckRules, covers: ["pec_deck", "fx_butterfly"], note: "Tecnica comune, fonte non letta: maniglie ad altezza petto, perno della leva sopra la spalla", cam: Cam(az: 48, el: 16)),
        chStandPress(id: "press_cable_standing", title: "Spinte al petto ai cavi in piedi", band: false, covers: ["fx_standing_cable_chest_press", "fx_cable_chest_press"]),
        chStandPress(id: "press_band_standing", title: "Spinte al petto con elastico", band: true, covers: ["band_chest_press"])
    ]
}

// MARK: - macchine da seduto

/// Spinta alla macchina: `dir` = direzione di spinta, `drop` = quota dei pugni in partenza rispetto alla spalla.
private func chMachine(id: String, title: String, angleDeg: Float, drop: Float, covers: [String]) -> Move {
    let recline: Float = angleDeg > 10 ? 14 : 6
    let dir = V3(0, sin(rad(angleDeg)), cos(rad(angleDeg)))
    var probe = chSeat(recline)
    var sh = solve(probe).L.sh
    var lo = V3()
    var gx: Float = 37
    for _ in 0..<4 {
        // gomito piegato a circa 65°: distanza spalla-pugno data dall'angolo, pugni appena fuori dal petto
        gx = sh.x + 18
        let far = (Dim.ua * Dim.ua + chForeGrip * chForeGrip - 2 * Dim.ua * chForeGrip * cos(rad(65))).squareRoot()
        lo = V3(gx, sh.y + drop, sh.z + max(0, far * far - 18 * 18 - drop * drop).squareRoot())
        probe.arms { s in .grip(V3(s * gx, lo.y, lo.z), pole: V3(s * 0.75, -0.45, -0.5)) }
        sh = solve(probe).L.sh
    }
    let endX = sh.x + 3
    var hi = V3()
    for _ in 0..<5 {
        let dx = endX - sh.x, start = V3(endX, lo.y, lo.z)
        var k: Float = 0
        while length(start + dir * k - V3(endX, sh.y, sh.z)) < (chReach * chReach - 0).squareRoot() - 0.02 && k < 70 { k += 0.05 }
        hi = start + dir * k
        _ = dx
        var p = chSeat(recline); p.arms { s in .grip(V3(s * endX, hi.y, hi.z), pole: V3(s, -0.3, -0.3)) }
        sh = solve(p).L.sh
    }
    let lowP = lo, highP = hi
    // perno della leva sopra e dietro: equidistante da partenza e arrivo, così la maniglia percorre un arco vero
    let mid = V3(0, (lowP.y + highP.y) / 2, (lowP.z + highP.z) / 2)
    let chord = normalize(V3(0, highP.y - lowP.y, highP.z - lowP.z))
    let pivot = mid + V3(0, chord.z, -chord.y) * 70
    let R = length(V3(0, lowP.y, lowP.z) - pivot)
    func hand(_ t: Float) -> V3 {
        let a = normalize(V3(0, lowP.y, lowP.z) - pivot), b = normalize(V3(0, highP.y, highP.z) - pivot)
        let q = pivot + slerpDir(a, b, t) * R
        return V3(lerp(gx, endX, smooth01(t)), q.y, q.z)
    }
    let basePole = V3(0.75, -0.45, -0.5)
    return Move(id: id, title: title, primary: [.petto], secondary: [.tricipiti, .spalle], cam: Cam(az: 68, el: 11), rest: 1, frames: 28,
        pose: { t in
            var p = chSeat(recline)
            p.grips { s in V3(s * 0.35, 0.94, 0) }
            let h = hand(t)
            p.arms { s in .grip(V3(s * h.x, h.y, h.z), pole: normalize(V3(s * basePole.x, basePole.y, basePole.z))) }
            return p
        },
        props: { k, _ in
            var q = Props(); chSeatProps(&q, recline)
            let f = q.label()
            for s: Float in [1, -1] {
                let g = k.arm(s).grip, ax = k.arm(s).hand.r.columns.0, out = V3(s * 44, pivot.y, pivot.z)
                q.handle(g - ax * 7, g + ax * 7, r: 1.8)
                let elbow = V3(s * 44, g.y, g.z)
                q.cap(g, elbow, 1.6)
                q.cap(elbow, out, 2.2)
                q.cap(out - V3(3, 0, 0), out + V3(3, 0, 0), 3.4, label: f)
            }
            q.cap(V3(-44, pivot.y, pivot.z), V3(44, pivot.y, pivot.z), 2.0, label: f)
            let back = min(pivot.z - 2, -46)
            q.cap(V3(0, pivot.y, pivot.z), V3(0, pivot.y, back), 2.4, label: f)
            q.box(V3(0, pivot.y / 2, back), V3(3, pivot.y / 2, 3), round: 0.8, label: f)
            q.box(V3(0, 2.2, back + 18), V3(3, 2.2, 22), round: 0.8, label: f)
            return q
        },
        rules: [
            Rule("pugni accanto al petto in partenza (cm davanti alla spalla)", 0, 15...30) { chHandRel($0, 1).z },
            Rule("quota dei pugni in partenza (cm rispetto alla spalla)", 0, (drop - 3)...(drop + 3)) { chHandRel($0, 1).y },
            Rule("direzione di spinta (gradi dall'orizzontale)", 1, (angleDeg - 12)...(angleDeg + 12)) { o in let v = o.s.L.grip - lowP; return atan2(v.y, v.z) * 180 / .pi },
            Rule("gomito piegato in partenza", 0, 55...95) { $0.elbow() },
            Rule("avambraccio nella direzione di spinta, in partenza (gradi, visto di lato)", 0, 0...35) { o in let v = o.s.L.wr - o.s.L.el; return angle(V3(0, v.y, v.z), dir) },
            Rule("gomito dal fianco", 0, 35...80) { chFlare($0) },
            Rule("braccia distese all'arrivo", 1, 165...180) { $0.elbow() },
            Rule("polso in linea", nil, 0...5) { $0.wrist() },
            Rule("schiena neutra", nil, -12...6) { $0.spine }
        ],
        covers: covers, note: "Tecnica comune, fonte non letta: maniglie ad altezza petto, schiena e nuca allo schienale")
}

private func chMachines() -> [Move] {
    [
        chMachine(id: "chest_press_machine", title: "Chest press", angleDeg: 0, drop: -11, covers: ["chest_press", "fx_leverage_chest_press"]),
        chMachine(id: "chest_press_incline_machine", title: "Chest press inclinata", angleDeg: 35, drop: -7, covers: ["incline_chest_press_machine", "fx_leverage_incline_chest_press"]),
        chMachine(id: "chest_press_decline_machine", title: "Chest press declinata", angleDeg: -20, drop: -13, covers: ["decline_chest_press_machine", "fx_leverage_decline_chest_press"])
    ]
}

// MARK: - piegamenti

private struct ChPush {
    var handH: Float = 0          // quota del piano delle mani
    var footH: Float = 0          // quota del piano delle punte
    var halfX: Float = 25         // semidistanza fra i polsi
    var turn: Float = 0           // mani girate verso l'interno (0 = dita avanti)
    var knees = false
    var flare: Float = 45
    var air: Float = 5            // cm fra il petto e il piano delle mani in basso
    var handsUp = false           // mani staccate in basso (rilascio)
    var ball = false              // piedi su una palla
}

/// Corpo teso dalle punte (o dalle ginocchia): `a` = angolo sopra l'orizzontale.
private func chPlank(_ c: ChPush, _ a: Float) -> Pose {
    var p = Pose()
    let d = V3(0, sin(rad(a)), cos(rad(a)))
    p.pitch = 90 - a; p.neck = V3(-4, 0, 0)
    if c.knees {
        let kn = V3(0, 6.2, 0)
        p.root = kn + d * Dim.th
        p.legs { s in .fk(-d, V3(0, 0.55, -0.84), V3(0, -0.4, -0.92)) }
    } else {
        let toe = normalize(V3(0, -0.97, 0.22))
        var an = V3(0, c.footH + 15, 0)
        for _ in 0..<5 {
            p.root = an + d * (Dim.sh + Dim.th - 0.05)
            p.legs { s in .ik(V3(s * 9, an.y, an.z), pole: V3(0, -d.z, d.y), toe: toe) }
            let f = solve(p).lL.foot
            let low = [V3(0, 17, -Dim.ankleY), V3(0, 13, -Dim.ankleY - 0.8)].map { f.pt($0).y }.min()!
            an.y += c.footH + 0.2 - low
        }
    }
    return p
}
private func chChestAir(_ c: ChPush, _ p: Pose) -> Float {
    let s = solve(p); var b = Build(); b.body(s)
    var best: Float = 1e4
    for q: Float in stride(from: 0, through: 18, by: 1) {
        let at = s.chest.pt(V3(8, q, 6))
        var y = c.handH - 40
        while y < c.handH + 80, bodyDist(b, V3(at.x, y, at.z), groups: [G.torso]) > 0 { y += 0.1 }
        best = min(best, y - c.handH)
    }
    return best
}
private func chPushup(id: String, title: String, _ c: ChPush, covers: [String], primary: [Mu] = [.petto], secondary: [Mu] = [.tricipiti, .spalle, .addome], extra: [Rule] = []) -> Move {
    let wristY = c.handH + 2.6
    // in alto: braccia tese, spalle sopra i polsi
    var aTop: Float = 20, zH: Float = 0
    for _ in 0..<40 {
        let p = chPlank(c, aTop), sh = solve(p).L.sh
        zH = sh.z - (c.footH > 0 ? 4 : 1)
        let dx = c.halfX - sh.x
        let want = wristY + max(0, 54.3 * 54.3 - dx * dx - 1).squareRoot()
        aTop += (want - sh.y) * 0.35
    }
    // in basso: petto a pochi cm dal piano
    var lo: Float = c.handH > 0 ? 0 : (c.ball ? -50 : -25), hi = aTop
    for _ in 0..<18 {
        let m = (lo + hi) / 2
        if chChestAir(c, chPlank(c, m)) > c.air { hi = m } else { lo = m }
    }
    let aLow = (lo + hi) / 2
    let zHand = zH, top = aTop
    let handDir = V3(0, -0.04, 1)
    func wrist(_ s: Float) -> V3 { V3(s * c.halfX, wristY, zHand) }
    var low = chPlank(c, aLow)
    var poles: [V3] = []
    for s: Float in [1, -1] {
        low.arms { q in .palm(wrist(q), pole: V3(q * 0.7, 0.4, -0.7), hand: handDir) }
        poles.append(chPole(low, s, wrist(s), c.flare, toward: V3(s * 0.5, 0.4, -1), palm: true, penalty: { max(0, c.handH + 6 - $0.y) * 8 }))
    }
    let pl = poles
    var rules: [Rule] = [
        Rule("corpo in linea dalle spalle ai talloni: anca", nil, 172...180) { $0.hip() },
        Rule("schiena neutra", nil, -8...6) { $0.spine },
        Rule("petto a pochi cm dal piano in basso (cm)", 0, (c.air - 1.5)...(c.air + 1.5)) { o in
            var best: Float = 1e4
            for q: Float in stride(from: 0, through: 18, by: 1) {
                let at = o.s.chest.pt(V3(8, q, 6)); var y = c.handH
                while y < c.handH + 80, bodyDist(o.b, V3(at.x, y, at.z), groups: [G.torso]) > 0 { y += 0.1 }
                best = min(best, y - c.handH)
            }
            return best
        },
        Rule("braccia distese in alto", 1, 168...180) { $0.elbow() },
        Rule("spalle sopra le mani in alto (cm)", 1, -4...5) { $0.s.L.sh.z - $0.s.L.wr.z },
        Rule("gomiti dal busto in basso", 0, (c.flare < 35 ? 0 : c.flare - 12)...(c.flare + 12)) { chFlare($0) },
        Rule("mani ferme: scarto del polso (cm)", nil, -0.3...(c.handsUp ? 7.3 : 0.3)) { length($0.s.L.wr - wrist(1)) },
        Rule("gomiti sopra il piano delle mani (cm)", nil, 4...80) { $0.s.L.el.y - c.handH }
    ]
    if !c.knees {
        rules.append(Rule("ginocchia tese", nil, 170...180) { $0.knee() })
        rules.append(Rule("punte ferme sul piano (cm)", nil, -0.6...1) { o in [V3(0, 17, -Dim.ankleY), V3(0, 13, -Dim.ankleY - 0.8)].map { o.s.lL.foot.pt($0).y }.min()! - c.footH })
    } else {
        rules.append(Rule("ginocchio appoggiato (quota del centro, cm)", nil, 5...7.5) { $0.s.lL.kn.y })
    }
    rules += extra
    return Move(id: id, title: title, primary: primary, secondary: secondary, cam: Cam(az: c.halfX < 10 ? 40 : 76, el: c.halfX < 10 ? 22 : 13), rest: 0, frames: 28,
        pose: { t in
            var p = chPlank(c, lerp(aLow, top, t))
            p.arms { s in
                var w = wrist(s)
                if c.handsUp { w.y += 7 * max(0, 1 - t * 4) }
                return .palm(w, pole: pl[s > 0 ? 0 : 1], hand: V3(-s * c.turn, handDir.y, handDir.z))
            }
            return p
        },
        props: { _, _ in
            var q = Props(); q.mat(z0: -30, z1: 150, half: 40)
            if c.handH > 0 {
                q.box(V3(0, c.handH - 3.5, zHand + 6), V3(48, 3.5, 13), round: 2.4)
                let f = q.label()
                for x: Float in [-38, 38] { q.box(V3(x, (c.handH - 7) / 2, zHand + 6), V3(2.8, (c.handH - 7) / 2, 2.8), round: 0.6, label: f); q.box(V3(x, 2.2, zHand + 6), V3(3, 2.2, 20), round: 0.8, label: f) }
            }
            if c.footH > 0 && c.ball {
                q.ball(V3(0, c.footH / 2, 3), c.footH / 2)
            } else if c.footH > 0 {
                q.box(V3(0, c.footH - 3.5, 1), V3(30, 3.5, 13), round: 2.4)
                let f = q.label()
                for x: Float in [-22, 22] { q.box(V3(x, (c.footH - 7) / 2, 1), V3(2.8, (c.footH - 7) / 2, 2.8), round: 0.6, label: f); q.box(V3(x, 2.2, 1), V3(3, 2.2, 20), round: 0.8, label: f) }
            }
            return q
        },
        rules: rules, covers: covers, note: "Tecnica comune, fonte non letta: corpo teso, gomiti 30-60° dal busto, petto quasi al piano")
}

/// Al muro: corpo teso dai piedi, mani sul muro all'altezza delle spalle.
private func chWall() -> Move {
    func body(_ lean: Float) -> Pose {
        var p = Pose()
        let d = V3(0, cos(rad(lean)), sin(rad(lean))), an = V3(0, Dim.ankleY, 0)
        p.pitch = lean; p.root = an + d * (Dim.sh + Dim.th - 0.05)
        p.legs { s in .ik(V3(s * 9, an.y, 0), pole: V3(0, -d.z, d.y), toe: V3(0, 0, 1)) }
        return p
    }
    let top: Float = 9, halfX: Float = 25
    var wallZ: Float = 0, wy: Float = 0
    let s0 = solve(body(top)).L.sh
    wy = s0.y - 12
    wallZ = s0.z + (54.3 * 54.3 - 144 - pow(halfX - s0.x, 2)).squareRoot() + 2.6
    let wz = wallZ, y = wy
    func air(_ s: Skel, _ b: Build) -> Float {
        var best: Float = 1e4
        for q: Float in stride(from: 0, through: 18, by: 1) {
            let at = s.chest.pt(V3(8, q, 6)); var z = wz
            while z > wz - 80, bodyDist(b, V3(at.x, at.y, z), groups: [G.torso]) > 0 { z -= 0.1 }
            best = min(best, wz - z)
        }
        return best
    }
    var lo = top, hi: Float = 40
    for _ in 0..<18 { let m = (lo + hi) / 2; let s = solve(body(m)); var b = Build(); b.body(s); if air(s, b) > 8 { lo = m } else { hi = m } }
    let near = (lo + hi) / 2
    func wrist(_ s: Float) -> V3 { V3(s * halfX, y, wz - 2.6) }
    var low = body(near)
    var poles: [V3] = []
    for s: Float in [1, -1] {
        low.arms { q in .palm(wrist(q), pole: V3(q * 0.7, -0.7, -0.3), hand: V3(0, 1, 0.02)) }
        poles.append(chPole(low, s, wrist(s), 45, toward: V3(s * 0.5, -1, -0.3), palm: true, penalty: { max(0, $0.z - (wz - 5)) * 8 }))
    }
    let pl = poles
    return Move(id: "push_up_wall", title: "Piegamenti al muro", primary: [.petto], secondary: [.tricipiti, .spalle], cam: Cam(az: 94, el: 8), rest: 0, frames: 26,
        pose: { t in
            var p = body(lerp(near, top, t))
            p.arms { s in .palm(wrist(s), pole: pl[s > 0 ? 0 : 1], hand: V3(0, 1, 0.02)) }
            return p
        },
        props: { _, _ in var q = Props(); q.box(V3(0, 100, wz + 4), V3(48, 100, 3), round: 0.6); return q },
        rules: [
            Rule("corpo in linea: anca", nil, 172...180) { $0.hip() },
            Rule("ginocchia tese", nil, 170...180) { $0.knee() },
            Rule("schiena neutra", nil, -8...6) { $0.spine },
            Rule("petto vicino al muro (cm)", 0, 6.5...9.5) { air($0.s, $0.b) },
            Rule("braccia distese alla fine", 1, 165...180) { $0.elbow() },
            Rule("gomiti dal busto", 0, 30...60) { chFlare($0) },
            Rule("mani fra le spalle e il petto (cm rispetto alla spalla)", nil, -15...2) { $0.s.L.wr.y - $0.s.L.sh.y },
            Rule("gomiti davanti al muro (cm)", nil, 4...200) { wz - $0.s.L.el.z }
        ],
        covers: ["wall_push_up"], note: "Tecnica comune, fonte non letta")
}

private func chPushups() -> [Move] {
    var close = ChPush(); close.halfX = 14; close.flare = 20
    var diamond = ChPush(); diamond.halfX = 6.5; diamond.turn = 0.75; diamond.flare = 28
    var wide = ChPush(); wide.halfX = 37; wide.flare = 62
    var knees = ChPush(); knees.knees = true
    var inc = ChPush(); inc.handH = 45
    var incClose = inc; incClose.halfX = 14; incClose.flare = 20
    var incWide = inc; incWide.halfX = 37; incWide.flare = 62
    var dec = ChPush(); dec.footH = 35
    return [
        chPushup(id: "push_up", title: "Piegamenti sulle braccia", ChPush(), covers: ["push_up"]),
        chPushup(id: "push_up_knees", title: "Piegamenti sulle ginocchia", knees, covers: ["knee_push_up"]),
        chPushup(id: "push_up_incline", title: "Piegamenti con mani rialzate", inc, covers: ["fx_incline_push_up", "fx_incline_push_up_medium"]),
        chPushup(id: "push_up_decline", title: "Piegamenti con piedi rialzati", dec, covers: ["fx_decline_push_up", "fx_push_ups_with_feet_elevated"]),
        chPushup(id: "push_up_wide", title: "Piegamenti a mani larghe", wide, covers: ["fx_push_up_wide"]),
        chPushup(id: "push_up_close", title: "Piegamenti a mani vicine", close, covers: ["fx_push_ups_close_triceps_position"], primary: [.tricipiti], secondary: [.petto, .spalle, .addome]),
        chPushup(id: "push_up_diamond", title: "Piegamenti a mani strette (diamante)", diamond, covers: ["diamond_push_up"], primary: [.tricipiti], secondary: [.petto, .spalle, .addome]),
        chPushup(id: "push_up_incline_close", title: "Piegamenti con mani rialzate, presa stretta", incClose, covers: ["fx_incline_push_up_close_grip"], primary: [.tricipiti], secondary: [.petto, .spalle]),
        chPushup(id: "push_up_incline_wide", title: "Piegamenti con mani rialzate, presa larga", incWide, covers: ["fx_incline_push_up_wide"]),
        chWall()
    ]
}

// MARK: - dip

private enum ChDipRig { case bars, rings, assisted }

/// Dip in sospensione. t = 0 in basso, t = 1 braccia tese. `lean` = busto in avanti in basso.
private func chDip(id: String, title: String, rig: ChDipRig, lean: Float, hold: Bool = false, covers: [String], primary: [Mu], secondary: [Mu]) -> Move {
    let barY: Float = 128, hx: Float = rig == .rings ? 27 : 26
    let topLean: Float = lean > 20 ? lean * 0.75 : 6
    func body(_ t: Float) -> Pose {
        var p = Pose()
        let l = lerp(lean, topLean, t)
        p.pitch = l; p.neck = V3(-l * 0.5, 0, 0); p.shrug = -1.5
        p.legs { s in .fk(dirS(12, out: 2, side: s), dirS(-62, out: 0, side: s), V3(0, -0.85, -0.5)) }
        p.grips { _ in V3(0, 0, 1) }
        p.root = V3(0, 130, 0)
        // in basso il braccio è parallelo al pavimento, non oltre; in alto le spalle stanno sopra le mani
        let elZ: Float = -7, fy = (chForeGrip * chForeGrip - elZ * elZ - 4).squareRoot()
        let low = V3(Dim.shX + 2, barY + fy + 1.5, elZ + (Dim.ua * Dim.ua - 36).squareRoot())
        let up = V3(Dim.shX, barY + (chReach * chReach - pow(hx - Dim.shX, 2) - 4).squareRoot(), 1.5)
        var want = lerp(low, up, t); want.z = lerp(low.z, up.z, t * t)
        for _ in 0..<12 {
            p.arms { s in .grip(V3(s * hx, barY, 0), pole: V3(s * (lean > 20 ? 0.55 : 0.2), 0.1, -1)) }
            let sh = solve(p).L.sh
            p.root.y += (want.y - sh.y) * 0.9; p.root.z += (want.z - sh.z) * 0.9
        }
        return p
    }
    var rules: [Rule] = [Rule("polso in linea", nil, 0...8) { $0.wrist() }, Rule("schiena neutra", nil, -12...6) { $0.spine }]
    if hold {
        rules += [Rule("braccia tese", nil, 170...180) { $0.elbow() },
                  Rule("spalle sopra le mani (cm)", nil, -4...5) { $0.s.L.sh.z - $0.gripC.z },
                  Rule("spalle basse, braccia lungo il corpo", nil, 0...15) { $0.armLift() }]
    } else {
        rules += [Rule("braccio circa parallelo al pavimento in basso (gradi, + = gomito sopra la spalla)", 0, -6...14) { o in let v = o.s.L.el - o.s.L.sh; return asin(v.y / length(v)) * 180 / .pi },
                  Rule("gomito in basso", 0, 70...105) { $0.elbow() },
                  Rule("braccia tese in alto", 1, 170...180) { $0.elbow() },
                  Rule("avambraccio quasi verticale", nil, 0...18) { $0.forearm() },
                  Rule("busto inclinato in basso", 0, (lean - 4)...(lean + 4)) { $0.trunk },
                  Rule("presa / larghezza spalle", nil, 1.05...1.45) { $0.gripWidth }]
    }
    if rig == .rings { rules.append(Rule("cinghie libere dal corpo (cm)", nil, 0.3...200) { chCableAir($0) }) }
    let cam = Cam(az: 76, el: 9)
    return Move(id: id, title: title, primary: primary, secondary: secondary, cam: cam, rest: hold ? 1 : 0, frames: hold ? 24 : 28,
        pose: { t in body(hold ? 1 : t) },
        props: { k, _ in
            var q = Props()
            switch rig {
            case .bars, .assisted:
                let f = q.label()
                for s: Float in [-1, 1] {
                    q.cap(V3(s * hx, barY, -22), V3(s * hx, barY, 22), 2.0)
                    q.box(V3(s * (hx + 3), barY / 2, 24), V3(2.4, barY / 2, 2.4), round: 0.6, label: f)
                    q.box(V3(s * (hx + 3), 2.2, 4), V3(3, 2.2, 30), round: 0.8, label: f)
                    q.cap(V3(s * hx, barY, 20), V3(s * (hx + 3), barY, 24), 2.0)
                }
                if rig == .assisted {
                    // appoggio sotto gli stinchi, sorretto dal braccio del contrappeso
                    let m = (k.lL.kn + k.lL.an) / 2, down = normalize(V3(0, -1, -0.15))
                    var b = Build(); b.body(k)
                    var d: Float = 25
                    while d > 0, bodyDist(b, V3(9, m.y, m.z) + down * d, groups: [G.sL, G.tL]) > 0 { d -= 0.05 }
                    let face = V3(0, m.y, m.z) + down * (d - 0.6)
                    let sdir = normalize(k.lL.an - k.lL.kn)
                    q.pad(face, normal: perp(-down, sdir, V3(0, 1, 0)), up: sdir, halfLong: 17, halfWide: 20)
                    let g = q.label()
                    q.cap(face + down * 6, V3(0, face.y - 8, -62), 2.4, label: g)
                    q.box(V3(0, 100, -66), V3(10, 100, 3), round: 0.8, label: g)
                    q.box(V3(0, 2.2, -50), V3(20, 2.2, 22), round: 0.8, label: g)
                }
            case .rings:
                for s: Float in [-1, 1] {
                    let g = V3(s * hx, barY, 0)
                    q.torus(g + V3(0, 9.5, 0), axis: V3(1, 0, 0), 9.5, 1.5)
                    q.cable(V3(s * (hx + 12), 262, 0), g + V3(0, 19, 0))
                }
            }
            return q
        },
        rules: rules, covers: covers, note: "Tecnica comune, fonte non letta: si scende fino al braccio parallelo, non oltre")
}

/// Dip su panca: mani sul bordo dietro, talloni a terra.
private func chBenchDip(id: String, title: String, plate: Bool, covers: [String]) -> Move {
    let top: Float = 45, hx: Float = 22
    let handZ: Float = 0
    let wristH = top + 2.6
    func body(_ t: Float) -> Pose {
        var p = Pose()
        p.pitch = -3; p.neck = V3(3, 0, 0); p.shrug = -1
        let elZ: Float = -7
        let low = V3(0, wristH + (Dim.fa * Dim.fa - elZ * elZ + 36).squareRoot() + 1.5, elZ + 28)
        let up = V3(0, wristH + (54.3 * 54.3 - 16 - 25).squareRoot(), 4)
        let want = lerp(low, up, t)
        p.root = V3(0, 45, 14)
        for _ in 0..<10 {
            p.legs { s in .ik(V3(s * 11, 9.5, 80), pole: V3(0, 1, 0.3), toe: V3(s * 0.1, 0.75, 0.66)) }
            p.arms { s in .palm(V3(s * hx, wristH, handZ), pole: V3(s * 0.12, 0.2, -1), hand: V3(0, -0.25, 1)) }
            let sh = solve(p).L.sh
            p.root.y += (want.y - sh.y) * 0.9; p.root.z += (want.z - sh.z) * 0.9
        }
        return p
    }
    let rules: [Rule] = [
        Rule("braccio circa parallelo al pavimento in basso (gradi, + = gomito sopra la spalla)", 0, -8...14) { o in let v = o.s.L.el - o.s.L.sh; return asin(v.y / length(v)) * 180 / .pi },
        Rule("gomito in basso", 0, 75...110) { $0.elbow() },
        Rule("braccia tese in alto", 1, 165...180) { $0.elbow() },
        Rule("gomiti indietro, non in fuori (cm oltre la mano)", 0, -3...7) { $0.s.L.el.x - $0.s.L.wr.x },
        Rule("schiena vicina alla panca: bacino davanti al bordo (cm)", nil, 6...42) { $0.s.pelvis.o.z },
        Rule("busto quasi eretto", nil, 0...14) { $0.trunk },
        Rule("schiena neutra", nil, -12...6) { $0.spine },
        Rule("mani ferme (cm)", nil, -0.3...0.3) { length($0.s.L.wr - V3(hx, wristH, handZ)) }
    ]
    return Move(id: id, title: title, primary: [.tricipiti], secondary: [.petto, .spalle], cam: Cam(az: 68, el: 11), rest: 0, frames: 26,
        pose: body,
        props: { k, _ in
            var q = Props()
            q.box(V3(0, top - 3.5, handZ - 14), V3(46, 3.5, 17), round: 2.4)
            let f = q.label()
            for x: Float in [-36, 36] { q.box(V3(x, (top - 7) / 2, handZ - 14), V3(2.8, (top - 7) / 2, 2.8), round: 0.6, label: f); q.box(V3(x, 2.2, handZ - 14), V3(3, 2.2, 20), round: 0.8, label: f) }
            if plate {
                let l = k.lL, d = normalize(l.kn - l.hip), up = perp(V3(0, 1, 0), d, V3(0, 0, 1))
                let c = (k.lL.hip + k.lR.hip) / 2 + d * 16 + up * 11.6
                q.disc(c, axis: up, r: 15, thick: 2.4)
            }
            return q
        },
        rules: rules, covers: covers, note: "Tecnica comune, fonte non letta: gomiti verso dietro, discesa fino a circa 90°")
}

private func chDips() -> [Move] {
    [
        chDip(id: "dips_bars", title: "Dip alle parallele", rig: .bars, lean: 14, covers: ["bar_dips"], primary: [.tricipiti], secondary: [.petto, .spalle]),
        chDip(id: "dips_chest", title: "Dip per il petto", rig: .bars, lean: 34, covers: ["fx_dips_chest_version"], primary: [.petto], secondary: [.tricipiti, .spalle]),
        chBenchDip(id: "dips_bench", title: "Dip su panca", plate: false, covers: ["bench_dips"]),
        chBenchDip(id: "dips_bench_weighted", title: "Dip su panca con peso", plate: true, covers: ["fx_weighted_bench_dip"]),
        chDip(id: "dips_assisted", title: "Dip assistiti alla macchina", rig: .assisted, lean: 14, covers: ["assisted_dip_machine"], primary: [.tricipiti], secondary: [.petto, .spalle]),
        chDip(id: "dips_rings", title: "Dip agli anelli", rig: .rings, lean: 14, covers: ["fx_ring_dips"], primary: [.tricipiti], secondary: [.petto, .spalle]),
        chDip(id: "ring_support", title: "Appoggio agli anelli", rig: .rings, lean: 6, hold: true, covers: ["ring_support_hold"], primary: [.tricipiti], secondary: [.spalle, .addome])
    ]
}

// MARK: - pullover

private enum ChPull { case dumbbell, barbell }

/// Pullover su panca piana: il braccio gira alla spalla, gomito fermo. t = 0 sopra il petto, t = 1 dietro la testa.
private func chPullover(id: String, title: String, tool: ChPull, elbow: Float, covers: [String], primary: [Mu], secondary: [Mu], lie: ChLie = chFlat, grip: Float? = nil, mirrored: Bool = false) -> Move {
    let L = lie
    let reach = (Dim.ua * Dim.ua + chForeGrip * chForeGrip - 2 * Dim.ua * chForeGrip * cos(rad(elbow))).squareRoot()
    let hx: Float = grip ?? (tool == .dumbbell ? 4.5 : 17)
    let end: Float = elbow > 140 ? 82 : 98
    func body(_ t: Float) -> Pose {
        var p = L.base()
        let a = rad(lerp(elbow > 140 ? 0 : -6, end, smooth01(t)))
        p.grips { _ in tool == .dumbbell ? V3(0, 0, 1) : V3(1, 0, 0) }
        for _ in 0..<4 {
            let k = solve(p)
            for s: Float in [1, -1] {
                let sh = k.arm(s).sh
                let dir = V3(0, cos(a), -sin(a))
                let dx = mirrored ? s * hx - sh.x : hx - sh.x
                let h = V3(s * hx, sh.y, sh.z) + dir * max(0, reach * reach - dx * dx).squareRoot()
                // gomiti stretti, rivolti verso i piedi a braccia alte e verso l'alto a braccia dietro
                let pole = normalize(V3(s * 0.45, sin(a), cos(a)))
                if s > 0 { p.armL = .grip(h, pole: pole) } else { p.armR = .grip(h, pole: pole) }
            }
        }
        return p
    }
    var rules: [Rule] = [
        Rule("gomito con piega costante", nil, (elbow - 9)...(elbow + 9)) { $0.elbow() },
        Rule("partenza sopra il petto: braccio dalla verticale", 0, 0...30) { o in angle(o.s.L.grip - o.s.L.sh - V3(o.s.L.grip.x - o.s.L.sh.x, 0, 0), V3(0, 1, 0)) },
        Rule("arrivo dietro la testa (cm oltre la sommità)", 1, -6...50) { o in o.s.head.pt(V3(0, 26, 0)).z - o.gripC.z + (elbow > 140 ? 0 : 6) },
        Rule("arrivo circa in linea col busto (cm sopra la spalla)", 1, -10...22) { $0.gripC.y - $0.s.L.sh.y },
        Rule("gomiti non aperti: scostamento dalla spalla (cm)", nil, -12...(max(9, (grip ?? 0) - 12))) { $0.s.L.el.x - $0.s.L.sh.x },
        Rule("polso in linea", nil, 0...5) { $0.wrist() }
    ]
    if mirrored { rules.append(Rule("gomito destro con la stessa piega", nil, (elbow - 9)...(elbow + 9)) { $0.elbow(-1) }) }
    rules += chLieRules(L)
    return Move(id: id, title: title, primary: primary, secondary: secondary, cam: Cam(az: 62, el: 24), rest: 1, frames: 30,
        pose: body,
        props: { k, _ in
            var q = Props(); chBenchProps(&q, L)
            let g = (k.L.grip + k.R.grip) / 2
            if tool == .barbell { q.barbell(g, half: 62, plate: 14, collar: 47) }
            else {
                // manubrio tenuto a coppa sotto il disco superiore: il resto pende all'opposto della direzione del braccio
                let d = normalize(g - (k.L.sh + k.R.sh) / 2)
                q.dumbbell(g - d * 7, axis: d, half: 12, r: 6)
            }
            return q
        },
        rules: rules, covers: covers, note: "Tecnica comune, fonte non letta: arco controllato, gomito fermo, si scende fin circa in linea col busto")
}

private func chPullovers() -> [Move] {
    [
    ]
}

// MARK: - deltoidi posteriori, spinte ai cavi su panca, svend press, dip alla macchina

/// Aperture: dalle braccia davanti a braccia aperte di lato, all'altezza delle spalle.
private func chReverse(id: String, title: String, base: @escaping () -> Pose, rig: ChRig, seated: Float? = nil, covers: [String], cam: Cam) -> Move {
    let extra: [Rule] = [
        Rule("partenza con le braccia davanti (cm davanti alla spalla)", 0, 52...64) { chHandRel($0, 1).z },
        Rule("arrivo di lato, in linea con le spalle (cm davanti alla spalla)", 1, -6...8) { chHandRel($0, 1).z },
        Rule("mani all'altezza delle spalle (cm)", nil, -9...4) { chHandRel($0, 1).y }
    ]
    return chArc(id: id, title: title, base: base, from: V3(-0.06, -0.06, 0.99), to: V3(0.995, -0.04, 0.02), rig: rig, seated: seated, extra: extra,
                 covers: covers, note: "Tecnica comune, fonte non letta: gomito fermo, si apre fino alla linea delle spalle", cam: cam,
                 elbow: 164, primary: [.spalle], secondary: [.schiena])
}

/// Seduto al contrario, petto contro il cuscino.
private func chReverseDeck() -> Move {
    func base() -> Pose { var p = chSeat(0); p.neck = V3(0, 0, 0); p.protract = 0; return p }
    var m = chReverse(id: "reverse_pec_deck", title: "Pec deck inverso", base: base, rig: .deck, covers: ["reverse_pec_deck"], cam: Cam(az: 140, el: 24))
    let inner = m.props
    m.props = { k, t in
        var q = inner(k, t)
        var b = Build(); b.body(k)
        let at = k.chest.pt(V3(0, 4, 0))
        var d: Float = 30
        while d > 0, bodyDist(b, at + V3(0, 0, d), groups: [G.torso]) > 0 { d -= 0.05 }
        q.pad(at + V3(0, -4, d + 0.6), normal: V3(0, 0, -1), up: V3(0, 1, 0), halfLong: 20, halfWide: 10)
        let top = underside(b, x: 7, z: -2) + 0.6
        q.box(V3(0, top - 3.5, 2), V3(14, 3.5, 17), round: 2.4)
        let f = q.label()
        q.box(V3(0, (top - 7) / 2, 6), V3(3, (top - 7) / 2, 3), round: 0.6, label: f)
        q.box(V3(0, at.y / 2, at.z + d + 8), V3(3, at.y / 2, 3), round: 0.6, label: f)
        q.box(V3(0, 2.2, (at.z + d + 14) / 2), V3(3, 2.2, (at.z + d) / 2 + 8), round: 0.8, label: f)
        return q
    }
    m.load = nil
    return m
}

/// Svend press: due dischi stretti fra i palmi, dal petto a braccia tese.
private func chSvend() -> Move {
    func body(_ t: Float) -> Pose {
        var p = Pose(); p.stand(half: 12, out: 10)
        p.grips { _ in V3(0, 1, 0) }
        for s: Float in [1, -1] {
            for _ in 0..<4 {
                let sh = solve(p).arm(s).sh
                // polsi ai lati dei dischi, mani che puntano in avanti
                let w = V3(s * 5.0, sh.y - 10, sh.z + lerp(16, 51, t))
                let arm = Arm.palm(w, pole: V3(s, -0.8, -0.2), hand: V3(-s * lerp(0.2, 0.02, t), 0.12, 1))
                if s > 0 { p.armL = arm } else { p.armR = arm }
            }
        }
        return p
    }
    return Move(id: "svend_press", title: "Svend press", primary: [.petto], secondary: [.spalle, .tricipiti], cam: Cam(az: 56, el: 12), rest: 1, frames: 26,
        pose: body,
        props: { k, _ in var q = Props(); q.disc((k.L.grip + k.R.grip) / 2, axis: V3(1, 0, 0), r: 11, thick: 2.6); return q },
        rules: [
            Rule("mani strette sui dischi: distanza fra i centri (cm)", nil, 6...10) { $0.s.L.grip.x - $0.s.R.grip.x },
            Rule("mani davanti al petto in partenza (cm davanti alla spalla)", 0, 20...32) { $0.s.L.grip.z - $0.s.L.sh.z },
            Rule("gomiti piegati in partenza", 0, 40...90) { $0.elbow() },
            Rule("braccia distese all'arrivo", 1, 150...176) { $0.elbow() },
            Rule("mani all'altezza del petto (cm sotto la spalla)", nil, -14 ... -6) { $0.s.L.wr.y - $0.s.L.sh.y },
            Rule("schiena neutra", nil, -12...6) { $0.spine }
        ],
        covers: ["fx_svend_press"], load: 10, note: "Tecnica comune, fonte non letta: dischi premuti fra i palmi per tutta la corsa")
}

/// Dip alla macchina da seduti: maniglie ai fianchi spinte verso il basso.
private func chDipMachine() -> Move {
    func body(_ t: Float) -> Pose {
        var p = chSeat(3)
        p.grips { _ in V3(0, 0, 1) }
        p.shrug = -1
        for s: Float in [1, -1] {
            for _ in 0..<4 {
                let sh = solve(p).arm(s).sh
                let low = V3(s * 24, sh.y - 39, sh.z + 9)
                let high = V3(s * 24, sh.y - (max(0, chReach * chReach - 36 - 16)).squareRoot(), sh.z + 4)
                let h = lerp(low, high, t)
                let arm = Arm.grip(h, pole: V3(s * 0.12, 0.1, -1))
                if s > 0 { p.armL = arm } else { p.armR = arm }
            }
        }
        return p
    }
    return Move(id: "dips_machine", title: "Dip alla macchina", primary: [.tricipiti], secondary: [.petto, .spalle], cam: Cam(az: 68, el: 11), rest: 1, frames: 26,
        pose: body,
        props: { k, _ in
            var q = Props(); chSeatProps(&q, 3)
            let f = q.label()
            for s: Float in [1, -1] {
                let g = k.arm(s).grip
                q.handle(g - V3(0, 0, 7), g + V3(0, 0, 7), r: 1.8)
                q.cap(g - V3(0, 0, 7), V3(s * 36, g.y, g.z - 10), 1.8)
                q.cap(V3(s * 36, g.y, g.z - 10), V3(s * 36, 84, -40), 2.2)
                q.cap(V3(s * 36, 84, -44), V3(s * 36, 84, -36), 3.4, label: f)
            }
            q.cap(V3(-36, 84, -40), V3(36, 84, -40), 2.2, label: f)
            q.box(V3(0, 42, -40), V3(3, 42, 3), round: 0.8, label: f)
            return q
        },
        rules: [
            Rule("gomiti circa ad angolo retto in partenza", 0, 70...105) { $0.elbow() },
            Rule("braccia distese in basso", 1, 165...180) { $0.elbow() },
            Rule("gomiti indietro, non aperti (cm oltre la spalla, di lato)", nil, -4...11) { $0.s.L.el.x - $0.s.L.sh.x },
            Rule("maniglie accanto al busto (cm davanti alla spalla)", nil, 0...13) { chHandRel($0, 1).z },
            Rule("polso in linea", nil, 0...5) { $0.wrist() },
            Rule("schiena neutra", nil, -12...6) { $0.spine }
        ],
        covers: ["fx_dip_machine"], note: "Tecnica comune, fonte non letta")
}

private func chExtras() -> [Move] {
    [
        chPress(id: "press_cable_incline_bench", title: "Spinte ai cavi su panca inclinata", lie: chInc, tool: .cable, covers: ["fx_incline_cable_chest_press"], note: chSrc),
        chReverseDeck(),
        chReverse(id: "band_pull_apart", title: "Aperture con elastico", base: { var p = Pose(); p.stand(half: 12, out: 10); p.grips { _ in V3(0, 1, 0) }; return p }, rig: .pullApart, covers: ["band_pull_apart"], cam: Cam(az: 34, el: 26)),
        chSvend(),
        chDipMachine()
    ]
}

// MARK: - secondo giro: cinghie e anelli

/// Aria fra il corpo e una cinghia (esclusi i 12 cm sopra la mano).
private func chSegAir(_ b: Build, _ a: V3, _ c: V3) -> Float {
    var best: Float = 100
    let len = length(c - a); guard len > 14 else { return best }
    for i in 0...60 { best = min(best, bodyDist(b, lerp(a, c, Float(i) / 60 * (len - 12) / len), groups: [G.torso, G.head, G.uL, G.uR, G.fL, G.fR, G.tL, G.tR])) }
    return best
}
/// Punto d'ancoraggio (lato sinistro, x specchiata): il meno largo che tiene le cinghie fuori dalle braccia.
private func chAnchor(_ poses: [Pose], rise: Float, y: Float, xs: [Float], zs: [Float]) -> V3 {
    var best = V3(xs[0], y, zs[0]), air: Float = -1e4
    let solved = poses.map { p -> (Skel, Build) in let k = solve(p); var b = Build(); b.body(k); return (k, b) }
    for x in xs {
        for z in zs {
            var m: Float = 1e4
            for (k, b) in solved {
                for s: Float in [1, -1] {
                    let g = k.arm(s).grip
                    m = min(m, chSegAir(b, V3(s * x, y, z), g + V3(0, rise, 0)))
                    if m < air { break }
                }
                if m < air { break }
            }
            if m > air { air = m; best = V3(x, y, z) }
            if m >= 0.9 { return V3(x, y, z) }
        }
    }
    return best
}
/// Anelli o maniglie alle cinghie, con le cinghie fino all'ancoraggio.
private func chStraps(_ q: inout Props, _ k: Skel, _ at: V3, rings: Bool, axis: V3, sides: [Float] = [1, -1]) {
    for s: Float in sides {
        let g = k.arm(s).grip, top = V3(s * at.x, at.y, at.z)
        if rings { q.torus(g + V3(0, 9.5, 0), axis: V3(1, 0, 0), 11, 1.8); q.cable(top, g + V3(0, 19, 0)) }
        else {
            let v = g + V3(0, 11, 0)
            q.handle(g - axis * 6, g + axis * 6); q.cable(top, v); q.cable(v, g + axis * 6); q.cable(v, g - axis * 6)
        }
    }
}

/// Spalla sinistra: angolo del corpo per avere il braccio teso sopra il punto di presa.
private func chTopAngle(_ c: ChPush, gripY: Float, d: Float) -> (Float, Float) {
    var a: Float = 20, z: Float = 0
    for _ in 0..<50 {
        let sh = solve(chPlank(c, a)).L.sh
        z = sh.z - 1
        let dx = c.halfX - sh.x
        a += (gripY + max(0, d * d - dx * dx - 1).squareRoot() - sh.y) * 0.3
    }
    return (a, z)
}
private func chLowAngle(_ c: ChPush, top: Float) -> Float {
    var lo: Float = c.handH > 0 ? 0 : -25, hi = top
    for _ in 0..<18 { let m = (lo + hi) / 2; if chChestAir(c, chPlank(c, m)) > c.air { hi = m } else { lo = m } }
    return (lo + hi) / 2
}

/// Piegamento con le mani agli anelli o alle maniglie.
private func chHungPush(id: String, title: String, _ c: ChPush, rings: Bool, axis: V3, anchorZ: [Float], covers: [String], extra: [Rule] = []) -> Move {
    let (top, zH) = chTopAngle(c, gripY: c.handH, d: chReach - 0.35)
    let low = chLowAngle(c, top: top)
    func grip(_ s: Float) -> V3 { V3(s * c.halfX, c.handH, zH) }
    var lp = chPlank(c, low); lp.grips { _ in axis }
    var poles: [V3] = []
    for s: Float in [1, -1] {
        lp.arms { q in .grip(grip(q), pole: V3(q * 0.7, 0.4, -0.7)) }
        poles.append(chPole(lp, s, grip(s), c.flare, toward: V3(s * 0.5, 0.4, -1), penalty: { max(0, c.handH + 6 - $0.y) * 8 }))
    }
    let pl = poles
    let build: (Float) -> Pose = { t in
        var p = chPlank(c, lerp(low, top, t)); p.grips { _ in axis }
        p.arms { s in .grip(grip(s), pole: pl[s > 0 ? 0 : 1]) }
        return p
    }
    let anchor = chAnchor([build(0), build(0.3), build(0.6), build(1)], rise: rings ? 19 : 11, y: 262,
                          xs: [c.halfX + 16, c.halfX + 26, c.halfX + 38, c.halfX + 52, c.halfX + 70], zs: anchorZ.map { $0 + zH })
    var rules: [Rule] = [
        Rule("corpo in linea dalle spalle ai talloni: anca", nil, 172...180) { $0.hip() },
        Rule("schiena neutra", nil, -8...6) { $0.spine },
        Rule("ginocchia tese", nil, 170...180) { $0.knee() },
        Rule("braccia distese in alto", 1, 162...180) { $0.elbow() },
        Rule("petto in basso: aria dal piano delle mani (cm)", 0, (c.air - 2)...(c.air + 2)) { o in chChestAir(c, lerpPose(o)) },
        Rule("gomiti dal busto in basso", 0, (c.flare - 12)...(c.flare + 12)) { chFlare($0) },
        Rule("mani ferme (cm)", nil, -0.3...0.3) { length($0.s.L.grip - grip(1)) },
        Rule("gomiti sopra il piano delle mani (cm)", nil, 3...90) { $0.s.L.el.y - c.handH },
        Rule("punte ferme sul piano (cm)", nil, -0.6...1) { o in [V3(0, 17, -Dim.ankleY), V3(0, 13, -Dim.ankleY - 0.8)].map { o.s.lL.foot.pt($0).y }.min()! },
        Rule("cinghie libere dal corpo (cm)", nil, 0.3...200) { chCableAir($0) },
        Rule("cinghie: mai in avanti oltre la testa (gradi)", nil, -45...8) { o in atan2(anchor.z - o.s.L.grip.z, anchor.y - o.s.L.grip.y) * 180 / .pi }
    ]
    func lerpPose(_ o: O) -> Pose { build(o.t) }
    rules += extra
    return Move(id: id, title: title, primary: [.petto], secondary: [.tricipiti, .spalle, .addome], cam: Cam(az: 66, el: 13), rest: 0, frames: 28,
        pose: build,
        props: { k, _ in
            var q = Props(); q.mat(z0: -30, z1: 150, half: 40)
            chStraps(&q, k, anchor, rings: rings, axis: axis)
            return q
        },
        rules: rules, covers: covers, note: "Tecnica comune, fonte non letta: corpo teso, mani stabili, cinghie all'esterno delle braccia")
}

/// Croci agli anelli in appoggio: gomito fisso, le mani si aprono mentre il petto scende.
private func chRingFly() -> Move {
    var c = ChPush(); c.handH = 34; c.halfX = 21; c.air = 9
    let elbow: Float = 156
    let reach = (Dim.ua * Dim.ua + chForeGrip * chForeGrip - 2 * Dim.ua * chForeGrip * cos(rad(elbow))).squareRoot()
    let (top, zH) = chTopAngle(c, gripY: c.handH, d: reach)
    let low = chLowAngle(c, top: top)
    let build: (Float) -> Pose = { t in
        var p = chPlank(c, lerp(low, top, t)); p.grips { _ in V3(0, 0, 1) }
        for s: Float in [1, -1] {
            let sh = solve(p).arm(s).sh
            let dy = sh.y - c.handH, dz = sh.z - zH
            let x = sh.x * s + max(0, reach * reach - dy * dy - dz * dz).squareRoot()
            let arm = Arm.grip(V3(s * x, c.handH, zH), pole: V3(s * 0.35, 0.75, -0.55))
            if s > 0 { p.armL = arm } else { p.armR = arm }
        }
        return p
    }
    let anchor = chAnchor([build(0), build(0.3), build(0.6), build(1)], rise: 19, y: 262, xs: [34, 46, 58, 70, 84], zs: [zH, zH + 30, zH + 60])
    return Move(id: "ring_fly", title: "Croci agli anelli", primary: [.petto], secondary: [.spalle, .addome], cam: Cam(az: 28, el: 20), rest: 1, frames: 30,
        pose: build,
        props: { k, _ in var q = Props(); q.mat(z0: -30, z1: 150, half: 60); chStraps(&q, k, anchor, rings: true, axis: V3(0, 0, 1)); return q },
        rules: [
            Rule("gomito con piega costante", nil, (elbow - 7)...(elbow + 9)) { $0.elbow() },
            Rule("corpo in linea: anca", nil, 172...180) { $0.hip() },
            Rule("schiena neutra", nil, -8...6) { $0.spine },
            Rule("partenza: mani sotto il petto (cm oltre la spalla, di lato)", 1, -4...16) { $0.s.L.grip.x - $0.s.L.sh.x },
            Rule("arrivo: braccia aperte (cm oltre la spalla, di lato)", 0, 42...62) { $0.s.L.grip.x - $0.s.L.sh.x },
            Rule("spalle sopra le mani in basso (cm)", 0, 5...30) { $0.s.L.sh.y - c.handH },
            Rule("cinghie libere dal corpo (cm)", nil, 0.3...200) { chCableAir($0) }
        ],
        covers: ["ring_fly"], note: "Tecnica comune, fonte non letta: si scende fino a sentire il petto allungato, poi si richiude")
}

/// TRX Y e T: corpo inclinato indietro sui talloni, braccia quasi tese; la cinghia resta lunga uguale.
private func chTrxRaise(id: String, title: String, end: V3, covers: [String], rules extra: [Rule]) -> Move {
    let reach = (Dim.ua * Dim.ua + chForeGrip * chForeGrip - 2 * Dim.ua * chForeGrip * cos(rad(167))).squareRoot()
    let anchor = V3(5, 238, 128)
    func body(_ th: Float, _ t: Float) -> Pose {
        var p = Pose()
        let d = V3(0, cos(rad(th)), -sin(rad(th)))
        let an = V3(0, Dim.ankleY, 0)
        p.root = an + d * (Dim.sh + Dim.th - 0.05); p.pitch = -th
        p.legs { s in .ik(V3(s * 10, an.y, an.z), pole: V3(0, 0, 1), toe: V3(s * 0.1, 0, 1)) }
        p.grips { _ in V3(0, 1, 0) }
        for s: Float in [1, -1] {
            var h = V3()
            for _ in 0..<4 {
                let k = solve(p), sh = k.arm(s).sh
                var from = V3(-0.02, 0, 1), to = k.chest.r * end
                from.x *= s; to.x *= s
                h = sh + slerpDir(normalize(from), normalize(to), t) * reach
                let arm = Arm.grip(h, pole: V3(s * 0.6, -0.8, -0.2))
                if s > 0 { p.armL = arm } else { p.armR = arm }
            }
        }
        return p
    }
    let start: Float = 30
    let len = length(anchor - solve(body(start, 0)).L.grip)
    let build: (Float) -> Pose = { t in
        let u = smooth01(t)
        var lo: Float = 0, hi: Float = 45
        for _ in 0..<14 {
            let m = (lo + hi) / 2
            if length(anchor - solve(body(m, u)).L.grip) < len { lo = m } else { hi = m }
        }
        return body((lo + hi) / 2, u)
    }
    var rules: [Rule] = [
        Rule("braccia quasi tese per tutta la corsa", nil, 158...176) { $0.elbow() },
        Rule("corpo in linea: anca", nil, 172...180) { $0.hip() },
        Rule("schiena neutra", nil, -8...6) { $0.spine },
        Rule("ginocchia tese", nil, 170...180) { $0.knee() },
        Rule("cinghia sempre lunga uguale (scarto cm)", nil, -1.5...1.5) { length(anchor - $0.s.L.grip) - len },
        Rule("si sale: busto più verticale all'arrivo (gradi dalla verticale)", 1, 3...22) { $0.trunk },
        Rule("partenza inclinata indietro (gradi)", 0, 22...34) { $0.trunk },
        Rule("cinghie libere dal corpo (cm)", nil, 0.3...200) { chCableAir($0) }
    ]
    rules += extra
    return Move(id: id, title: title, primary: [.spalle], secondary: [.schiena, .addome], cam: Cam(az: 58, el: 12), rest: 1, frames: 28,
        pose: build,
        props: { k, _ in var q = Props(); q.mat(z0: -40, z1: 130, half: 40); chStraps(&q, k, anchor, rings: false, axis: k.L.hand.r.columns.0); return q },
        rules: rules, covers: covers, note: "Tecnica comune, fonte non letta: corpo rigido sui talloni, braccia quasi tese")
}

// MARK: - secondo giro: piegamenti

/// Corpo teso con i piedi larghi `half`.
private func chWidePlank(_ a: Float, half: Float, shift: Float = 0) -> Pose {
    var p = Pose()
    let d = V3(0, sin(rad(a)), cos(rad(a)))
    p.pitch = 90 - a; p.neck = V3(-4, 0, 0)
    let toe = normalize(V3(0, -0.97, 0.22))
    var an = V3(0, 15, 0)
    let len = Dim.sh + Dim.th - 0.05, dx = half - Dim.hipX + abs(shift)
    for _ in 0..<6 {
        p.root = an + d * max(0, len * len - dx * dx).squareRoot() + V3(shift, 0, 0)
        p.legs { s in .ik(V3(s * half, an.y, an.z), pole: V3(0, -d.z, d.y), toe: toe) }
        let f = solve(p).lL.foot
        an.y += 0.2 - [V3(0, 17, -Dim.ankleY), V3(0, 13, -Dim.ankleY - 0.8)].map { f.pt($0).y }.min()!
    }
    return p
}
private func chToeRule() -> Rule {
    Rule("punte sul pavimento (cm)", nil, -0.6...1.2) { o in [V3(0, 17, -Dim.ankleY), V3(0, 13, -Dim.ankleY - 0.8)].map { o.s.lR.foot.pt($0).y }.min()! }
}
private func chFloor(_ id: String, _ title: String, cam: Cam, pose: @escaping (Float) -> Pose, rules: [Rule], covers: [String], frames: Int = 28, rest: Float = 0, note: String) -> Move {
    Move(id: id, title: title, primary: [.petto], secondary: [.tricipiti, .spalle, .addome], cam: cam, rest: rest, frames: frames, pose: pose,
         props: { _, _ in var q = Props(); q.mat(z0: -30, z1: 160, half: 60); return q }, rules: rules, covers: covers, note: note)
}

private func chOneArm() -> Move {
    let c = ChPush()
    var a: Float = 20, zH: Float = 0
    for _ in 0..<50 {
        let sh = solve(chWidePlank(a, half: 30)).L.sh
        zH = sh.z - 1
        a += (2.6 + max(0, 54.3 * 54.3 - (sh.x - 11) * (sh.x - 11) - 1).squareRoot() - sh.y) * 0.3
    }
    let top = a
    var lo: Float = -25, hi = top
    for _ in 0..<18 { let m = (lo + hi) / 2; if chChestAir(c, chWidePlank(m, half: 30)) > 6 { hi = m } else { lo = m } }
    let low = lo, w = V3(11, 2.6, zH)
    let pole = chPole(chWidePlank(low, half: 30), 1, w, 25, toward: V3(0.5, 0.4, -1), palm: true, penalty: { max(0, 6 - $0.y) * 8 })
    return chFloor("push_up_one_arm", "Piegamento a un braccio", cam: Cam(az: 62, el: 20),
        pose: { t in
            var p = chWidePlank(lerp(low, top, t), half: 30)
            p.armL = .palm(w, pole: pole, hand: V3(0, -0.04, 1))
            // l'altra mano dietro la schiena
            let back = solve(p).lumbar.pt(V3(-2, 8, -13))
            p.armR = .grip(back, pole: V3(-1, 0.3, -0.2))
            return p
        },
        rules: [
            Rule("corpo in linea: anca (include le gambe divaricate)", nil, 163...180) { $0.hip() },
            Rule("schiena neutra", nil, -8...6) { $0.spine },
            Rule("braccio disteso in alto", 1, 165...180) { $0.elbow(1) },
            Rule("gomito vicino al busto in basso", 0, 13...38) { chFlare($0, 1) },
            Rule("mano sotto la spalla (cm verso il centro)", 1, 0...12) { $0.s.L.sh.x - $0.s.L.wr.x },
            Rule("piedi divaricati (cm fra le caviglie)", nil, 50...70) { $0.s.lL.an.x - $0.s.lR.an.x },
            Rule("mano ferma (cm)", nil, -0.3...0.3) { length($0.s.L.wr - w) },
            chToeRule()
        ],
        covers: ["fx_single_arm_push_up"], note: "Tecnica comune, fonte non letta: piedi larghi, gomito vicino al busto, bacino fermo")
}

private func chArcher() -> Move {
    let c = ChPush()
    var a: Float = 20, zH: Float = 0
    for _ in 0..<50 {
        let sh = solve(chWidePlank(a, half: 20)).L.sh
        zH = sh.z - 1
        a += (2.6 + max(0, 54.3 * 54.3 - (53.2 - sh.x) * (53.2 - sh.x) - 1).squareRoot() - sh.y) * 0.3
    }
    let top = a
    func shifted(_ ang: Float, _ x: Float) -> Pose { chWidePlank(ang, half: 22, shift: x) }
    var lo: Float = -25, hi = top
    for _ in 0..<18 { let m = (lo + hi) / 2; if chChestAir(c, shifted(m, 17)) > 7 { hi = m } else { lo = m } }
    let low = lo
    func wrist(_ s: Float) -> V3 { V3(s * 53.2, 2.6, zH) }
    return chFloor("push_up_archer", "Piegamenti ad arciere", cam: Cam(az: 24, el: 24),
        pose: { t in
            var p = shifted(lerp(low, top, t), lerp(17, 0, t))
            p.armL = .palm(wrist(1), pole: V3(0.5, 0.6, -0.8), hand: V3(0.5, -0.04, 1))
            p.armR = .palm(wrist(-1), pole: V3(0, 1, -0.15), hand: V3(-0.9, -0.04, 0.5))
            return p
        },
        rules: [
            Rule("corpo in linea: anca (include le gambe divaricate)", nil, 160...180) { $0.hip() },
            Rule("schiena neutra", nil, -8...6) { $0.spine },
            Rule("in basso il braccio che lavora è piegato", 0, 40...100) { $0.elbow(1) },
            Rule("l'altro braccio resta disteso", nil, 146...180) { $0.elbow(-1) },
            Rule("in alto entrambe distese", 1, 150...180) { $0.elbow(1) },
            Rule("peso sul braccio che lavora: spalla verso la mano (cm)", 0, -12...23) { wrist(1).x - $0.s.L.sh.x },
            Rule("mani molto larghe (cm)", nil, 105...115) { $0.s.L.wr.x - $0.s.R.wr.x },
            chToeRule()
        ],
        covers: ["archer_push_up"], note: "Tecnica comune, fonte non letta: peso su un braccio, l'altro resta disteso")
}

private func chSpiderman() -> Move {
    let c = ChPush()
    var a: Float = 20, zH: Float = 0
    for _ in 0..<50 {
        let sh = solve(chPlank(c, a)).L.sh
        zH = sh.z - 1
        a += (2.6 + max(0, 54.3 * 54.3 - (25 - sh.x) * (25 - sh.x) - 1).squareRoot() - sh.y) * 0.3
    }
    let top = a, low = chLowAngle(c, top: top)
    func wrist(_ s: Float) -> V3 { V3(s * 25, 2.6, zH) }
    var lp = chPlank(c, low), poles: [V3] = []
    for s: Float in [1, -1] {
        lp.arms { q in .palm(wrist(q), pole: V3(q * 0.7, 0.4, -0.7), hand: V3(0, -0.04, 1)) }
        poles.append(chPole(lp, s, wrist(s), 48, toward: V3(s * 0.5, 0.4, -1), palm: true, penalty: { max(0, 6 - $0.y) * 8 }))
    }
    let pl = poles
    return chFloor("push_up_spiderman", "Piegamenti spiderman", cam: Cam(az: 46, el: 26),
        pose: { t in
            var p = chPlank(c, lerp(low, top, t))
            p.arms { s in .palm(wrist(s), pole: pl[s > 0 ? 0 : 1], hand: V3(0, -0.04, 1)) }
            let k = solve(p), u = smooth01(1 - t)
            let rest = k.lL.an, hip = k.lL.hip
            // il piede resta largo e arretrato: il ginocchio arriva al gomito senza attraversare il braccio
            let goal = V3(54, max(13, hip.y + 10), hip.z - 14)
            p.legL = .ik(lerp(rest, goal, u) + V3(0, 6 * sin(u * .pi), 0), pole: lerp(V3(0, -1, 0.3), V3(1, 0, 0.2), u), toe: lerp(V3(0, -0.97, 0.22), V3(0.6, -0.5, -0.6), u))
            return p
        },
        rules: [
            Rule("schiena neutra", nil, -10...8) { $0.spine },
            Rule("braccia distese in alto", 1, 168...180) { $0.elbow() },
            Rule("braccia piegate in basso", 0, 28...105) { $0.elbow() },
            Rule("ginocchio verso il gomito in basso (cm)", 0, 0...24) { length($0.s.lL.kn - $0.s.L.el) },
            Rule("ginocchio di lato e piegato", 0, 35...120) { $0.knee(1) },
            Rule("l'altra gamba resta tesa", nil, 170...180) { $0.knee(-1) },
            Rule("gamba che si muove staccata da terra (cm)", 0, 7...60) { $0.s.lL.kn.y },
            Rule("mani ferme (cm)", nil, -0.3...0.3) { length($0.s.L.wr - wrist(1)) },
            chToeRule()
        ],
        covers: ["spiderman_push_up"], note: "Tecnica comune, fonte non letta: si scende portando un ginocchio verso il gomito, poi si alternano i lati")
}

/// Pliometrico: le mani lasciano il pavimento; `clap` le porta a battere sotto il petto.
private func chPlyo(clap: Bool) -> Move {
    let c = ChPush()
    let (top, zH) = chTopAngle(c, gripY: 2.6, d: 54.3)
    let low = chLowAngle(c, top: top)
    let peak = top + (clap ? 13 : 7)
    func wrist(_ s: Float) -> V3 { V3(s * 25, 2.6, zH) }
    var lp = chPlank(c, low), poles: [V3] = []
    for s: Float in [1, -1] {
        lp.arms { q in .palm(wrist(q), pole: V3(q * 0.7, 0.4, -0.7), hand: V3(0, -0.04, 1)) }
        poles.append(chPole(lp, s, wrist(s), 45, toward: V3(s * 0.5, 0.4, -1), palm: true, penalty: { max(0, 6 - $0.y) * 8 }))
    }
    let pl = poles
    let off: Float = 0.62
    return chFloor(clap ? "push_up_clap" : "push_up_plyo", clap ? "Piegamenti con battito di mani" : "Piegamenti pliometrici", cam: Cam(az: clap ? 48 : 70, el: clap ? 18 : 13),
        pose: { t in
            var p = chPlank(c, t < off ? lerp(low, top, t / off) : lerp(top, peak, (t - off) / (1 - off)))
            let fly = max(0, (t - off) / (1 - off))
            let sk = solve(p)
            p.arms { s in
                if fly == 0 { return .palm(wrist(s), pole: pl[s > 0 ? 0 : 1], hand: V3(0, -0.04, 1)) }
                let sh = sk.arm(s).sh
                var w = wrist(s)
                if clap {
                    let u = smooth01(min(1, fly * 1.15))
                    w = lerp(w, V3(s * 2.6, sh.y - 45, zH + 4), u)
                    w.y = max(w.y, sh.y - 54.3 * (1 - 0.14 * u))
                    return .palm(w, pole: pl[s > 0 ? 0 : 1], hand: V3(-s * 0.2 * u, -0.04, 1))
                }
                w.y = max(2.6, sh.y - 54.2)
                return .palm(w, pole: pl[s > 0 ? 0 : 1], hand: V3(0, -0.04, 1))
            }
            return p
        },
        rules: [
            Rule("corpo in linea: anca", nil, 172...180) { $0.hip() },
            Rule("schiena neutra", nil, -8...6) { $0.spine },
            Rule("braccia piegate in basso", 0, 28...105) { $0.elbow() },
            Rule("gomiti dal busto in basso", 0, 33...57) { chFlare($0) },
            Rule("in alto le mani sono staccate da terra (cm)", 1, clap ? 8...40 : 4...16) { $0.s.L.wr.y - 2.6 },
            clap ? Rule("le mani battono (cm fra i polsi)", 1, 3...7) { $0.s.L.wr.x - $0.s.R.wr.x }
                 : Rule("braccia distese in volo", 1, 165...180) { $0.elbow() },
            chToeRule()
        ],
        covers: [clap ? "clap_push_up" : "fx_plyo_push_up"], rest: 0, note: "Tecnica comune, fonte non letta: spinta esplosiva, mani staccate, atterraggio a gomiti morbidi")
}

private func chSecond() -> [Move] {
    var rings = ChPush(); rings.handH = 32; rings.halfX = 27; rings.flare = 24
    var straps = rings; straps.halfX = 26
    var press = ChPush(); press.handH = 72; press.halfX = 27; press.flare = 45
    var release = ChPush(); release.air = 1.2; release.handsUp = true; release.halfX = 33
    var ball = ChPush(); ball.footH = 45; ball.ball = true; ball.air = 12
    return [
        chHungPush(id: "push_up_rings", title: "Piegamenti agli anelli", rings, rings: true, axis: V3(0, 0, 1), anchorZ: [0, 8, -8, 16, -16, 24, -30, -45], covers: ["ring_push_up"]),
        chHungPush(id: "push_up_straps", title: "Piegamenti alle cinghie", straps, rings: false, axis: V3(0, 0, 1), anchorZ: [0, 8, -8, 16, -16, 24], covers: ["fx_suspended_push_up"]),
        chHungPush(id: "press_straps_incline", title: "Spinta al petto alle cinghie", press, rings: false, axis: V3(1, 0, 0), anchorZ: [-90, -120, -60, -150], covers: ["trx_chest_press"]),
        chRingFly(),
        chTrxRaise(id: "trx_t_fly", title: "T fly alle cinghie", end: V3(0.98, 0.02, 0.14), covers: ["trx_t_fly"], rules: [
            Rule("arrivo a T: mani all'altezza delle spalle (cm)", 1, -8...8) { $0.s.L.grip.y - $0.s.L.sh.y },
            Rule("arrivo a T: mani di lato (cm oltre la spalla)", 1, 45...64) { $0.s.L.grip.x - $0.s.L.sh.x }]),
        chTrxRaise(id: "trx_y_fly", title: "Y fly alle cinghie", end: V3(0.5, 0.85, 0.16), covers: ["trx_y_fly"], rules: [
            Rule("arrivo a Y: mani sopra la testa (cm sopra la spalla)", 1, 40...62) { $0.s.L.grip.y - $0.s.L.sh.y },
            Rule("arrivo a Y: braccia aperte (cm oltre la spalla, di lato)", 1, 18...38) { $0.s.L.grip.x - $0.s.L.sh.x }]),
        chPushup(id: "push_up_hand_release", title: "Piegamenti con rilascio delle mani", release, covers: ["hand_release_push_up"]),
        chPushup(id: "push_up_ball", title: "Piegamenti con i piedi sulla palla", ball, covers: ["fx_push_ups_with_feet_on_an_exercise_ball"]),
        chOneArm(), chArcher(), chPike(), chPseudoPlanche(), chCablePullover(), chPulloverMachine(), chAcross(), chBallPass(multiple: false), chBallPass(multiple: true),
        chPullover(id: "pullover_barbell_straight", title: "Pullover con bilanciere a braccia tese", tool: .barbell, elbow: 160, covers: ["fx_front_raise_and_pullover"], primary: [.petto], secondary: [.schiena], mirrored: true),
        chPullover(id: "pullover_barbell_decline_wide", title: "Pullover declinato a presa larga", tool: .barbell, elbow: 160, covers: ["fx_wide_grip_decline_barbell_pullover"], primary: [.petto], secondary: [.schiena], lie: chDec, grip: 34, mirrored: true),
        chHighFly(band: false), chHighFly(band: true),
        chPullover(id: "pullover_dumbbell_straight_even", title: "Pullover a braccia tese con manubrio", tool: .dumbbell, elbow: 158, covers: ["fx_straight_arm_dumbbell_pullover"], primary: [.petto], secondary: [.schiena], mirrored: true),
        chPullover(id: "pullover_barbell_bent_even", title: "Pullover con bilanciere a braccia piegate", tool: .barbell, elbow: 100, covers: ["fx_bent_arm_barbell_pullover"], primary: [.schiena], secondary: [.petto], mirrored: true),
        chReverse(id: "rear_delt_cable_high", title: "Aperture posteriori ai cavi alti", base: { var p = Pose(); p.stand(half: 12, out: 10); p.grips { _ in V3(0, 1, 0) }; return p }, rig: .crossed(V3(62, 192, 92)), covers: ["fx_cable_rear_delt_fly"], cam: Cam(az: 152, el: 20)),
        chLoaded(id: "bench_barbell_chains", title: "Panca piana con catene", lie: chFlat, floor: false, how: 0, covers: ["fx_bench_press_with_chains", "fx_chain_press"]),
        chLoaded(id: "floor_press_chains", title: "Floor press con catene", lie: chFloorLie, floor: true, how: 0, covers: ["fx_floor_press_with_chains"]),
        chLoaded(id: "bench_barbell_bands", title: "Panca piana con elastici", lie: chFlat, floor: false, how: 1, covers: ["fx_bench_press_with_bands"]),
        chLoaded(id: "bench_barbell_reverse_bands", title: "Panca con elastici inversi", lie: chFlat, floor: false, how: 2, covers: ["fx_reverse_band_bench_press"]), chSpiderman(), chPlyo(clap: false), chPlyo(clap: true)
    ]
}

// MARK: - secondo giro: catene ed elastici sul bilanciere

/// `how`: 0 catene, 1 elastici dal basso, 2 elastici dall'alto.
private func chLoaded(id: String, title: String, lie L: ChLie, floor: Bool, how: Int, covers: [String]) -> Move {
    var m = chPress(id: id, title: title, lie: L, tool: .bar, floor: floor, covers: covers, note: "Tecnica comune, fonte non letta: stesso gesto della panca, resistenza che cresce in alto")
    let inner = m.props
    m.props = { k, t in
        var q = inner(k, t)
        let g = (k.L.grip + k.R.grip) / 2
        for s: Float in [1, -1] {
            let end = V3(g.x + s * 58, g.y, g.z)
            switch how {
            case 0:
                // anelli alternati: dal bilanciere a terra, il resto resta appoggiato
                var d: Float = 2.5, i = 0
                while d < 105 {
                    let drop = end.y - 1.2 - d
                    let at = drop >= 0 ? V3(end.x, end.y - d, end.z) : V3(end.x + s * min(-drop, 34), 1.4, end.z + (-drop > 34 ? -drop - 34 : 0))
                    q.torus(at, axis: i % 2 == 0 ? V3(1, 0, 0) : V3(0, 0, 1), 2.6, 0.8)
                    d += 4.2; i += 1
                }
            case 1:
                q.cable(V3(end.x, 4, end.z), end)
                q.box(V3(end.x, 2, end.z), V3(4, 2, 10), round: 0.8)
            default:
                // elastico a fascia, dall'alto: il montante sta dietro per lasciarlo in vista
                let top = V3(end.x, 180, end.z), post = end.z - 42
                q.cap(top, end, 1.5)
                let f = q.label()
                q.box(V3(s * 60, 92, post), V3(3, 92, 3), round: 0.8, label: f)
                q.cap(V3(s * 60, 183, post), top + V3(0, 3, 0), 2.4, label: f)
                q.box(V3(s * 60, 2.2, post), V3(10, 2.2, 22), round: 0.8, label: f)
            }
        }
        return q
    }
    return m
}

private func chHighFly(band: Bool) -> Move {
    let at = V3(92, 186, -16)
    return chArc(id: band ? "crossover_band_high" : "crossover_cable_high_chest", title: band ? "Croci con elastici ancorati in alto" : "Croci ai cavi",
                 base: { chStand(14) }, from: V3(0.99, 0.03, 0.09), to: V3(-0.2, -0.24, 0.95), rig: band ? .band(at) : .cable(at), extra: [
                    Rule("partenza con le braccia aperte all'altezza delle spalle (cm)", 0, -6...8) { chHandRel($0, 1).y },
                    Rule("in apertura mano non oltre il piano della schiena (cm davanti alla spalla)", 0, 0...16) { chHandRel($0, 1).z },
                    Rule("arrivo davanti al petto (cm sotto la spalla)", 1, -22 ... -7) { chHandRel($0, 1).y },
                    Rule("in chiusura le mani si incrociano sulla linea mediana (cm)", 1, -4...10) { $0.s.L.grip.x }
                 ], covers: [band ? "fx_cross_over_with_bands" : "cable_fly"], note: "Tecnica comune, fonte non letta: gomito fisso, passo avanti")
}

// MARK: - secondo giro: pike, pseudo planche

private func chPike() -> Move {
    func legsUp(_ al: Float, _ be: Float) -> Pose {
        var p = Pose()
        let d = V3(0, sin(rad(al)), cos(rad(al)))
        let toe = normalize(V3(0, -0.97, 0.22))
        var an = V3(0, 15, 0)
        p.pitch = 90 + be; p.neck = V3(-8, 0, 0)
        for _ in 0..<6 {
            p.root = an + d * (Dim.sh + Dim.th - 0.05)
            p.legs { s in .ik(V3(s * 9, an.y, an.z), pole: V3(0, -d.z, d.y), toe: toe) }
            let f = solve(p).lL.foot
            an.y += 0.2 - [V3(0, 17, -Dim.ankleY), V3(0, 13, -Dim.ankleY - 0.8)].map { f.pt($0).y }.min()!
        }
        return p
    }
    let a0: Float = 50, b0: Float = 38
    let sh0 = solve(legsUp(a0, b0)).L.sh
    let dx = 22 - sh0.x, dy = sh0.y - 2.6
    let zH = sh0.z + max(0, 54.45 * 54.45 - dx * dx - dy * dy).squareRoot()
    func wrist(_ s: Float) -> V3 { V3(s * 22, 2.6, zH) }
    var lo: Float = 0, hi: Float = 1
    for _ in 0..<16 {
        let m = (lo + hi) / 2
        let k = solve(legsUp(a0 - 12 * m, b0 + 20 * m))
        if k.head.pt(V3(0, 26, 0)).y > 6 { lo = m } else { hi = m }
    }
    let end = lo
    return chFloor("push_up_pike", "Piegamenti a V rovesciata", cam: Cam(az: 78, el: 11),
        pose: { t in
            let u = end * (1 - t)
            var p = legsUp(a0 - 12 * u, b0 + 20 * u)
            p.arms { s in .palm(wrist(s), pole: V3(s * 0.45, 0.2, -1), hand: V3(0, -0.04, 1)) }
            return p
        },
        rules: [
            Rule("anche alte: angolo fra busto e cosce", nil, 65...125) { $0.hip() },
            Rule("gambe distese", nil, 170...180) { $0.knee() },
            Rule("braccia distese in alto", 1, 165...180) { $0.elbow() },
            Rule("braccia piegate in basso", 0, 40...110) { $0.elbow() },
            Rule("testa vicina al pavimento in basso (cm)", 0, 2...10) { $0.s.head.pt(V3(0, 26, 0)).y },
            Rule("mani ferme (cm)", nil, -0.3...0.3) { length($0.s.L.wr - wrist(1)) },
            chToeRule()
        ],
        covers: ["pike_push_up"], note: "Tecnica comune, fonte non letta: anche alte, la testa scende verso il pavimento")
}

private func chPseudoPlanche() -> Move {
    let c = ChPush()
    func solveTop(_ back: Float) -> (Float, Float) {
        var a: Float = 15, z: Float = 0
        for _ in 0..<60 {
            let sh = solve(chPlank(c, a)).L.sh
            z = sh.z - back
            let dx = 21 - sh.x
            a += (2.6 + max(0, 54.2 * 54.2 - dx * dx - back * back).squareRoot() - sh.y) * 0.3
        }
        return (a, z)
    }
    let (top, zH) = solveTop(20)
    func wrist(_ s: Float) -> V3 { V3(s * 21, 2.6, zH) }
    var lo: Float = -20, hi = top
    for _ in 0..<18 { let m = (lo + hi) / 2; if chChestAir(c, chPlank(c, m)) > 7 { hi = m } else { lo = m } }
    let low = lo, hand: (Float) -> V3 = { s in V3(s, -0.04, 0.1) }
    return chFloor("push_up_pseudo_planche", "Piegamenti pseudo planche", cam: Cam(az: 80, el: 14),
        pose: { t in
            var p = chPlank(c, lerp(low, top, t))
            p.arms { s in .palm(wrist(s), pole: V3(s * 0.25, 0.4, -1), hand: hand(s)) }
            return p
        },
        rules: [
            Rule("corpo in linea: anca", nil, 172...180) { $0.hip() },
            Rule("schiena neutra", nil, -8...6) { $0.spine },
            Rule("spalle oltre le mani (cm)", nil, 12...45) { $0.s.L.sh.z - $0.s.L.wr.z },
            Rule("braccia distese in alto", 1, 162...180) { $0.elbow() },
            Rule("gomiti vicini al busto in basso", 0, 0...40) { chFlare($0) },
            Rule("petto vicino al pavimento in basso (cm)", 0, 5...9) { o in chChestAir(c, chPlank(c, low)) },
            Rule("mani ferme (cm)", nil, -0.3...0.3) { length($0.s.L.wr - wrist(1)) },
            chToeRule()
        ],
        covers: ["pseudo_planche_push_up"], note: "Tecnica comune, fonte non letta: dita in fuori all'altezza dei fianchi o poco più avanti, spalle oltre le mani")
}

// MARK: - secondo giro: pullover ai cavi, alla macchina, di traverso

private func chCablePullover() -> Move {
    let reach = (Dim.ua * Dim.ua + chForeGrip * chForeGrip - 2 * Dim.ua * chForeGrip * cos(rad(164))).squareRoot()
    func body(_ t: Float) -> Pose {
        var p = Pose(); p.stand(half: 13, out: 10, soft: 2.5); p.pitch = 20; p.neck = V3(-12, 0, 0)
        p.grips { _ in V3(1, 0, 0) }
        p.balance(8)
        let phi = rad(lerp(140, 14, smooth01(t)))
        for _ in 0..<4 {
            let k = solve(p)
            for s: Float in [1, -1] {
                let sh = k.arm(s).sh, dx = s * 19 - sh.x
                let h = V3(s * 19, sh.y, sh.z) + V3(0, -cos(phi), sin(phi)) * max(0, reach * reach - dx * dx).squareRoot()
                let arm = Arm.grip(h, pole: V3(s, 0.1, -0.4))
                if s > 0 { p.armL = arm } else { p.armR = arm }
            }
        }
        return p
    }
    let top = V3(0, 214, 92)
    return Move(id: "pullover_cable", title: "Pullover ai cavi", primary: [.schiena], secondary: [.petto, .tricipiti], cam: Cam(az: 74, el: 10), rest: 0, frames: 28,
        pose: body,
        props: { k, _ in
            var q = Props()
            let g = (k.L.grip + k.R.grip) / 2
            q.cap(g - V3(30, 0, 0), g + V3(30, 0, 0), 1.5)
            q.pulley(top, column: V3(0, 0, top.z + 8), height: 222)
            q.cable(top, g)
            return q
        },
        rules: [
            Rule("braccia quasi tese per tutta la corsa", nil, 155...175) { $0.elbow() },
            Rule("partenza con le mani sopra la testa (cm sopra la spalla)", 0, 20...50) { $0.gripC.y - $0.s.L.sh.y },
            Rule("arrivo alle cosce (cm sotto la spalla)", 1, -66 ... -48) { $0.gripC.y - $0.s.L.sh.y },
            Rule("busto leggermente inclinato (gradi)", nil, 12...28) { $0.trunk },
            Rule("schiena neutra", nil, -8...8) { $0.spine },
            Rule("polso in linea", nil, 0...6) { $0.wrist() },
            Rule("cavo libero dal corpo (cm)", nil, 0.3...200) { chCableAir($0) }
        ],
        covers: ["cable_pullover"], load: 8, note: "Tecnica comune, fonte non letta: gomiti quasi fermi, si tira fino alle cosce")
}

private func chPulloverMachine() -> Move {
    func elbowDir(_ t: Float) -> Float { rad(lerp(150, 22, smooth01(t))) }
    func body(_ t: Float) -> Pose {
        var p = chSeat(4)
        p.grips { _ in V3(1, 0, 0) }
        let phi = elbowDir(t), psi = phi + rad(78)
        for _ in 0..<4 {
            let k = solve(p)
            for s: Float in [1, -1] {
                let el = k.arm(s).sh + V3(s * 0.07, -cos(phi), sin(phi)) * Dim.ua
                let h = el + V3(-s * 0.1, -cos(psi), sin(psi)) * chForeGrip
                let mid = (k.arm(s).sh + h) / 2
                let arm = Arm.grip(h, pole: el - mid)
                if s > 0 { p.armL = arm } else { p.armR = arm }
            }
        }
        return p
    }
    return Move(id: "pullover_machine_seated", title: "Pullover alla macchina", primary: [.schiena], secondary: [.petto], cam: Cam(az: 66, el: 12), rest: 0, frames: 28,
        pose: body,
        props: { k, _ in
            var q = Props(); chSeatProps(&q, 4)
            let f = q.label()
            for s: Float in [1, -1] {
                let a = k.arm(s), piv = V3(s * 34, a.sh.y, a.sh.z)
                let along = normalize(a.el - a.sh)
                // il cuscino sta dalla parte verso cui spinge il gomito
                let push = normalize(cross(V3(1, 0, 0), along))
                let dirPush = push.z * along.y - push.y * along.z > 0 ? push : -push
                let pad = a.el + dirPush * 7 + V3(s * 3, 0, 0)
                q.cap(pad - V3(s * 2, 0, 0), pad + V3(s * 9, 0, 0), 3.4)
                q.cap(piv, V3(s * 34, pad.y, pad.z), 2.0, label: f)
                q.cap(V3(s * 34, pad.y, pad.z), pad + V3(s * 9, 0, 0), 2.0, label: f)
                q.cap(piv - V3(3, 0, 0), piv + V3(3, 0, 0), 3.4, label: f)
                q.cap(piv, V3(s * 34, piv.y, piv.z - 30), 2.2, label: f)
                q.box(V3(s * 34, piv.y / 2, piv.z - 30), V3(2.8, piv.y / 2, 2.8), round: 0.8, label: f)
            }
            q.cap(k.L.grip + V3(4, 0, 0), k.R.grip - V3(4, 0, 0), 1.6)
            return q
        },
        rules: [
            Rule("partenza: gomiti in alto (gradi dal fianco)", 0, 130...165) { $0.armLift() },
            Rule("arrivo: gomiti verso i fianchi (gradi dal fianco)", 1, 8...36) { $0.armLift() },
            Rule("gomito con piega costante", nil, 92...112) { $0.elbow() },
            Rule("gomiti non aperti (cm oltre la spalla, di lato)", nil, -6...8) { $0.s.L.el.x - $0.s.L.sh.x },
            Rule("polso in linea", nil, 0...6) { $0.wrist() },
            Rule("schiena allo schienale: busto dalla verticale", nil, 0...10) { $0.trunk }
        ],
        covers: ["pullover_machine"], note: "Tecnica comune, fonte non letta: si spinge con i gomiti dall'alto verso i fianchi")
}

/// Di traverso sulla panca: solo le spalle appoggiate, bacino basso.
private func chAcross() -> Move {
    let reach = (Dim.ua * Dim.ua + chForeGrip * chForeGrip - 2 * Dim.ua * chForeGrip * cos(rad(112))).squareRoot()
    func base() -> Pose {
        var p = Pose()
        p.root = V3(0, 40, 0); p.pitch = -74
        p.lum = V3(3, 0, 0); p.tho = V3(3, 0, 0); p.neck = V3(12, 0, 0); p.protract = -1
        p.grips { _ in V3(0, 0, 1) }
        p.legs { s in .ik(V3(s * 17, Dim.ankleY, 46), pole: V3(s * 0.25, 1, 0.3), toe: V3(s * 0.2, 0, 1)) }
        return p
    }
    let k0 = solve(base()); var b0 = Build(); b0.body(k0)
    let back = k0.chest.pt(V3(0, 14, 0))
    let top = underside(b0, x: 8, z: back.z) + 0.6
    func body(_ t: Float) -> Pose {
        var p = base()
        let a = rad(lerp(-6, 100, smooth01(t)))
        for _ in 0..<4 {
            let k = solve(p)
            for s: Float in [1, -1] {
                let sh = k.arm(s).sh, dx = s * 4.5 - sh.x
                let h = V3(s * 4.5, sh.y, sh.z) + V3(0, cos(a), -sin(a)) * max(0, reach * reach - dx * dx).squareRoot()
                let arm = Arm.grip(h, pole: normalize(V3(s * 0.45, sin(a), cos(a))))
                if s > 0 { p.armL = arm } else { p.armR = arm }
            }
        }
        return p
    }
    return Move(id: "pullover_dumbbell_across", title: "Pullover con manubrio di traverso sulla panca", primary: [.petto], secondary: [.schiena], cam: Cam(az: 66, el: 20), rest: 1, frames: 30,
        pose: body,
        props: { k, _ in
            var q = Props()
            q.box(V3(0, top - 4, back.z), V3(56, 4, 13), round: 2.4)
            let f = q.label()
            for x: Float in [-44, 44] { q.box(V3(x, (top - 8) / 2, back.z), V3(2.8, (top - 8) / 2, 2.8), round: 0.6, label: f); q.box(V3(x, 2.2, back.z), V3(3, 2.2, 18), round: 0.8, label: f) }
            let g = (k.L.grip + k.R.grip) / 2
            let d = normalize(g - (k.L.sh + k.R.sh) / 2)
            q.dumbbell(g - d * 7, axis: d, half: 12, r: 6)
            return q
        },
        rules: [
            Rule("gomito con piega costante", nil, 100...124) { $0.elbow() },
            Rule("partenza sopra il petto: braccio dalla verticale", 0, 0...30) { o in angle(o.s.L.grip - o.s.L.sh - V3(o.s.L.grip.x - o.s.L.sh.x, 0, 0), V3(0, 1, 0)) },
            Rule("arrivo dietro la testa (cm oltre la sommità)", 1, -2...40) { o in o.s.head.pt(V3(0, 26, 0)).z - o.gripC.z + 6 },
            Rule("bacino più basso delle spalle (cm)", nil, 6...30) { $0.s.L.sh.y - $0.s.pelvis.o.y },
            Rule("spalle sulla panca: schiena a filo (cm)", nil, -1.8...0.6) { o in underside(o.b, x: 8, z: back.z) - top },
            Rule("piedi a terra (quota caviglia)", nil, 6...12) { $0.s.lL.an.y },
            Rule("gomiti non aperti (cm oltre la spalla, di lato)", nil, -12...9) { $0.s.L.el.x - $0.s.L.sh.x }
        ],
        covers: ["fx_bent_arm_dumbbell_pullover"], note: "Tecnica comune, fonte non letta: di traverso, spalle in appoggio, bacino basso")
}

// MARK: - secondo giro: palla medica

private func chBallPass(multiple: Bool) -> Move {
    let r: Float = 13
    func body(_ t: Float) -> Pose {
        let u = smooth01(min(1, t / 0.6))
        var p = Pose()
        p.stand(half: 14, out: 10, soft: lerp(multiple ? 4 : 11, 1, u)); p.pitch = lerp(multiple ? 5 : 13, 4, u)
        p.neck = V3(-p.pitch * 0.6, 0, 0)
        p.grips { _ in V3(0, 1, 0) }
        p.balance(3)
        for _ in 0..<3 {
            let k = solve(p)
            for s: Float in [1, -1] {
                let sh = k.arm(s).sh, dx = s * r - sh.x, dy: Float = -14
                let near = V3(s * r, sh.y - 17, sh.z + 25)
                let far = V3(s * r, sh.y + dy, sh.z + max(0, chReach * chReach - dx * dx - dy * dy - 2).squareRoot())
                let arm = Arm.grip(lerp(near, far, u), pole: V3(s * 0.8, -0.6, -0.4))
                if s > 0 { p.armL = arm } else { p.armR = arm }
            }
        }
        return p
    }
    let release = solve(body(0.6))
    let wallZ = (release.L.grip.z + release.R.grip.z) / 2 + 62 + r
    return Move(id: multiple ? "med_ball_pass_repeated" : "med_ball_pass", title: multiple ? "Passaggi dal petto ripetuti con palla medica" : "Passaggio dal petto con palla medica",
        primary: [.petto], secondary: [.tricipiti, .spalle], cam: Cam(az: 80, el: 9), rest: 0, frames: 30,
        pose: body,
        props: { k, t in
            var q = Props()
            let g = (k.L.grip + k.R.grip) / 2
            let fly = max(0, (t - 0.6) / 0.4)
            q.ball(g + V3(0, -4 * fly * fly, 62 * fly), r)
            if multiple { q.box(V3(0, 95, wallZ + 3), V3(45, 95, 3), round: 0.8) }
            return q
        },
        rules: [
            Rule("palla al petto in partenza: gomiti piegati", 0, 35...95) { $0.elbow() },
            Rule("braccia distese al lancio", 1, 160...180) { $0.elbow() },
            Rule("mani all'altezza del petto (cm sotto la spalla)", nil, -20 ... -10) { chHandRel($0, 1).y },
            Rule("ginocchia in partenza", 0, multiple ? 145...168 : 118...150) { $0.knee() },
            Rule("ginocchia quasi distese al lancio", 1, 162...180) { $0.knee() },
            Rule("schiena neutra", nil, -8...8) { $0.spine },
            Rule("gomiti dal busto in partenza", 0, 25...70) { chFlare($0) }
        ],
        covers: [multiple ? "fx_chest_push_multiple_response" : "fx_chest_push_single_response"], load: 3,
        note: "Tecnica comune, fonte non letta: spinta a due mani dal petto" + (multiple ? ", presa al volo e rilancio immediato" : ", con la spinta delle gambe"))
}

// MARK: - quarto giro

private func ch4Src(_ s: String) -> String { "Tecnica comune, fonte non letta: " + s }
/// Angolo di elevazione del braccio visto di lato: 0 = verticale, positivo = verso i piedi (sdraiati).
private func ch4Tilt(_ a: ArmS) -> Float { atan2(a.el.z - a.sh.z, a.el.y - a.sh.y) * 180 / .pi }

/// Panca con bilanciere a corsa parziale: assi sul petto (`boards`) o fermi del rack (`pins`).
private func ch4PartialPress(id: String, title: String, boards: Bool, covers: [String]) -> Move {
    let L = chFlat
    var b = Build(); let s0 = solve(L.base()); b.body(s0)
    let cz = s0.chest.pt(V3(0, 8, 11)).z
    // quota del petto sotto il bilanciere e sotto le assi
    var surface: Float = 0
    for dz: Float in stride(from: -7, through: 7, by: 1) {
        for x: Float in stride(from: -13, through: 13, by: 1) {
            var y = s0.chest.o.y + 30
            while y > 30, bodyDist(b, V3(x, y, cz + dz), groups: [G.torso]) > 0 { y -= 0.05 }
            surface = max(surface, y)
        }
    }
    let thick: Float = 9
    let lowY: Float = boards ? surface + thick + 1.4 : surface + 19.5
    var probe = L.base(), half: Float = 34, sh = solve(probe).L.sh
    for _ in 0..<3 {
        let dy = lowY - chForeGrip - sh.y, dz = cz - sh.z
        half = min(sh.x + max(0, Dim.ua * Dim.ua - dy * dy - dz * dz).squareRoot(), 1.85 * Dim.biacromial / 2 + 1)
        probe.arms { s in .grip(V3(s * half, lowY, cz), pole: V3(s * 0.6, -0.6, 0.5)) }
        sh = solve(probe).L.sh
    }
    var high = V3(0, sh.y + chReach, sh.z)
    for _ in 0..<4 {
        var p = L.base(); p.arms { s in .grip(V3(s * half, high.y, high.z), pole: V3(s, -0.2, 0.2)) }
        let q = solve(p).L.sh, dx = half - q.x
        high = V3(0, q.y + max(0, chReach * chReach - dx * dx).squareRoot(), q.z)
    }
    let pole = normalize(V3(half - sh.x, lowY - chForeGrip - sh.y, cz - sh.z))
    let hi = high, h = half
    func bar(_ t: Float) -> V3 { V3(0, lerp(lowY, hi.y, t), lerp(cz, hi.z, smooth01(t))) }
    var rules: [Rule] = [
        Rule("gomito dal fianco", 0, 35...78) { chFlare($0) },
        Rule("gomito disteso", 1, 170...180) { $0.elbow() },
        Rule("avambraccio visto di lato (gradi dalla verticale)", nil, 0...16) { o in let a = o.s.L; return abs(atan2(a.wr.z - a.el.z, a.wr.y - a.el.y)) * 180 / .pi },
        Rule("presa / larghezza spalle", nil, 1.4...2) { $0.gripWidth },
        Rule("asta sopra la spalla a braccia tese (cm lungo il corpo)", 1, -1.5...1.5) { $0.gripC.z - $0.s.L.sh.z },
        Rule("polso in linea", nil, 0...5) { $0.wrist() },
        Rule("stinco dalla verticale", nil, 0...18) { $0.shin() }
    ]
    rules += chLieRules(L)
    if boards {
        rules += [Rule("asta appoggiata sulle assi (cm)", 0, -0.2...0.2) { $0.gripC.y - 1.35 - (surface + thick) },
                  Rule("assi appoggiate sul petto (cm fra asse e tronco)", nil, -0.5...0.5) { o in underGap(o.b) },
                  Rule("l'asta si ferma sopra il petto (cm)", 0, 7...11) { barGap($0.b, $0.gripC) }]
    } else {
        rules += [Rule("asta appoggiata sui fermi (cm)", 0, -0.2...0.2) { $0.gripC.y - 1.35 - (lowY - 1.35) },
                  Rule("fermi a metà corsa: gomito in partenza", 0, 80...120) { $0.elbow() },
                  Rule("asta staccata dal petto sui fermi (cm)", 0, 7...18) { barGap($0.b, $0.gripC) }]
    }
    func underGap(_ b: Build) -> Float {
        var g: Float = 100
        for dz: Float in stride(from: -7, through: 7, by: 1) { for x: Float in stride(from: -13, through: 13, by: 1) { g = min(g, bodyDist(b, V3(x, surface, cz + dz), groups: [G.torso])) } }
        return g
    }
    return Move(id: id, title: title, primary: [.tricipiti], secondary: [.petto, .spalle, .schiena], cam: Cam(az: boards ? 66 : 56, el: boards ? 14 : 18), rest: 0, frames: 28,
        pose: { t in
            var p = L.base()
            let c = bar(t), hp = bar(min(t, 0.86))
            let e = elbowUnder(solve(p).L.sh, hp + V3(h, 0, 0), pole, maxOpen: 73)
            p.arms { s in .grip(c + V3(s * h, 0, 0), pole: V3(s * e.x, e.y, e.z)) }
            return p
        },
        props: { k, _ in
            var q = Props(); chBenchProps(&q, L)
            q.barbell((k.L.grip + k.R.grip) / 2, half: 80, plate: 16, collar: 65.5)
            if boards {
                // tre assi sovrapposte
                for i in 0..<3 { q.box(V3(0, surface + thick / 6 + Float(i) * thick / 3, cz), V3(13, thick / 6 - 0.12, 7), round: 0.3, label: q.label()) }
            } else {
                let y = lowY - 1.35 - 2.2
                let f = q.label()
                for s: Float in [-1, 1] {
                    let x = s * 52
                    q.cap(V3(x, y, cz - 16), V3(x, y, cz + 16), 2.2)
                    // un montante per lato, dalla parte della testa, con il fermo a sbalzo
                    q.box(V3(x, (y + 20) / 2, cz - 18), V3(2.4, (y + 20) / 2, 2.4), round: 0.6, label: f)
                    q.box(V3(x, 2.2, cz - 6), V3(3, 2.2, 28), round: 0.8, label: f)
                }
            }
            return q
        },
        rules: rules, covers: covers, note: ch4Src(boards ? "l'asta scende fino alle assi sul petto, pausa e spinta" : "si parte da fermi sui fermi a metà corsa e si spinge fino a braccia tese"))
}

/// Manubri uniti, palmi affacciati, gomiti vicini al busto.
private func ch4CloseDumbbell() -> Move {
    let L = chFlat, x: Float = 6.4
    var b = Build(); let s0 = solve(L.base()); b.body(s0)
    let cz = s0.chest.pt(V3(0, 9, 11)).z
    var y = s0.chest.o.y + 40
    while y > 30, bodyDist(b, V3(x, y - 6.2, cz), groups: [G.torso]) > 0 { y -= 0.05 }
    let lowY = y + 0.3
    var probe = L.base(); probe.arms { s in .grip(V3(s * x, lowY, cz), pole: V3(s * 0.7, -0.6, 0.5)) }
    let sh = solve(probe).L.sh
    let dx = sh.x - x
    var high = V3(x, sh.y + (chReach * chReach - dx * dx).squareRoot(), sh.z)
    for _ in 0..<4 {
        var p = L.base(); p.arms { s in .grip(V3(s * x, high.y, high.z), pole: V3(s, -0.2, 0.2)) }
        let q = solve(p).L.sh, d = q.x - x
        high = V3(x, q.y + (chReach * chReach - d * d).squareRoot(), q.z)
    }
    let hi = high
    return Move(id: "bench_dumbbell_close", title: "Panca con manubri a presa stretta", primary: [.tricipiti], secondary: [.petto, .spalle], cam: Cam(az: 40, el: 24), rest: 0, frames: 28,
        pose: { t in
            var p = L.base()
            let h = V3(x, lerp(lowY, hi.y, t), lerp(cz, hi.z, smooth01(t)))
            p.arms { s in .grip(V3(s * h.x, h.y, h.z), pole: V3(s * 0.55, -0.65, 0.6)) }
            p.grips { _ in L.u }
            return p
        },
        props: { k, _ in
            var q = Props(); chBenchProps(&q, L)
            for s: Float in [1, -1] { q.dumbbell(k.arm(s).grip, axis: k.arm(s).hand.r.columns.0, half: 12) }
            return q
        },
        rules: [
            Rule("manubri uniti (cm fra le facce)", nil, -0.6...1) { $0.s.L.grip.x - $0.s.R.grip.x - 12.4 },
            Rule("manubri vicini al petto in basso (cm)", 0, -0.5...1.5) { $0.gap($0.s.L.grip, 6.2, [G.torso]) },
            Rule("gomiti vicini al busto in basso", 0, 0...45) { chFlare($0) },
            Rule("gomito piegato in basso", 0, 45...95) { $0.elbow() },
            Rule("gomito disteso", 1, 170...180) { $0.elbow() },
            Rule("polso in linea", nil, 0...5) { $0.wrist() }
        ] + chLieRules(L),
        covers: ["fx_close_grip_dumbbell_press"], note: ch4Src("manubri a contatto per tutta la corsa, gomiti vicini al busto"))
}

/// Tate press: gomiti aperti, solo gli avambracci si chiudono verso il petto.
private func ch4Tate() -> Move {
    let L = chFlat
    var b = Build(); let s0 = solve(L.base()); b.body(s0)
    let sh = s0.L.sh
    let cz = sh.z + 1
    let x: Float = 14
    var y = sh.y + 40, best: Float = 0
    var lowHand = V3(x, y, cz)
    // si abbassa il manubrio finché un'estremità tocca il petto; il gomito sta in fuori, a un avambraccio di distanza
    while y > sh.y - 10 {
        lowHand = V3(x, y, cz)
        var err: Float = 1e4
        for a in stride(from: Float(20), through: 110, by: 0.5) {
            let el = sh + V3(sin(rad(a)), cos(rad(a)), 0) * Dim.ua
            let e = abs(length(V3(lowHand.x - el.x, lowHand.y - el.y, 0)) - chForeGrip)
            if e < err { err = e; best = a }
        }
        let f = normalize(lowHand - (sh + V3(sin(rad(best)), cos(rad(best)), 0) * Dim.ua)), ax = V3(f.y, -f.x, 0)
        if (-6...6).contains(where: { bodyDist(b, lowHand + ax * Float($0), groups: [G.torso]) < 6.0 }) { break }
        y -= 0.1
    }
    let low = best
    func arms(_ p: inout Pose, _ t: Float) {
        let u = smooth01(t)
        for s: Float in [1, -1] {
            let sk = solve(p).arm(s).sh
            let top = V3(0.02, 1, 0)
            let upper = slerpDir(V3(sin(rad(low)), cos(rad(low)), 0), top, u)
            let el = V3(s * upper.x, upper.y, upper.z) * Dim.ua
            let inw = normalize(lowHand - (sh + V3(sin(rad(low)), cos(rad(low)), 0) * Dim.ua))
            var f = slerpDir(inw, top, u); f.x *= s
            let h = sk + el + f * chForeGrip
            let arm = Arm.grip(h, pole: V3(s, -0.25, 0))
            // l'impugnatura gira con l'avambraccio: resta perpendicolare a esso, nel piano frontale
            let axis = V3(f.y * s, -f.x * s, 0)
            if s > 0 { p.armL = arm; p.gripAxisL = axis } else { p.armR = arm; p.gripAxisR = axis }
        }
    }
    return Move(id: "tate_press", title: "Tate press", primary: [.tricipiti], secondary: [.petto, .spalle], cam: Cam(az: 22, el: 24), rest: 0, frames: 28,
        pose: { t in var p = L.base(); arms(&p, t); return p },
        props: { k, _ in
            var q = Props(); chBenchProps(&q, L)
            for s: Float in [1, -1] { q.dumbbell(k.arm(s).grip, axis: k.arm(s).hand.r.columns.0, half: 9) }
            return q
        },
        rules: [
            Rule("manubri vicini al petto in basso (cm)", 0, -0.6...2.5) { o in (-6...6).map { o.gap(o.s.L.grip + o.s.L.hand.r.columns.0 * Float($0), 6.2, [G.torso]) }.min()! },
            Rule("gomiti aperti in basso (gradi dal fianco)", 0, 60...95) { chFlare($0) },
            Rule("gomito piegato in basso", 0, 35...80) { $0.elbow() },
            Rule("gomito disteso", 1, 170...180) { $0.elbow() },
            Rule("manubri non si urtano (cm)", nil, -0.3...200) { $0.s.L.grip.x - $0.s.R.grip.x - 14 },
            Rule("braccia tese sopra le spalle (cm lungo il corpo)", 1, -2...2) { $0.s.L.grip.z - $0.s.L.sh.z },
            Rule("polso in linea", nil, 0...6) { $0.wrist() }
        ] + chLieRules(L),
        covers: ["fx_tate_press"], note: ch4Src("gomiti in fuori, i manubri scendono verso il petto piegando solo il gomito"))
}

/// Sdraiati sulla panca, braccio fermo poco inclinato e solo l'avambraccio che si piega verso il viso.
private func ch4FaceFlex(id: String, title: String, covers: [String]) -> Move {
    let L = chFlat, gx: Float = 13
    let tilt: Float = 1          // + verso i piedi, - verso la testa
    let d = V3(0, cos(rad(tilt)), sin(rad(tilt)))
    var b = Build(); let s0 = solve(L.base()); b.body(s0)
    let face = s0.head.pt(V3(0, 19, 8))
    func pose(_ flex: Float) -> Pose {
        var p = L.base()
        for _ in 0..<3 {
            let k = solve(p)
            for s: Float in [1, -1] {
                let sh = k.arm(s).sh, el = sh + d * Dim.ua
                // l'avambraccio ruota verso la testa (-Z) restando nel piano di lato
                let a = rad(tilt - flex)
                let fx = (s * gx - el.x) / chForeGrip
                let h = el + (V3(fx, 0, 0) + V3(0, cos(a), sin(a)) * max(0, 1 - fx * fx).squareRoot()) * chForeGrip
                let bias = V3(0, -sin(rad(tilt)), cos(rad(tilt))) * (0.5 + max(0, 30 - flex) * 0.3)
                let arm = Arm.grip(h, pole: el - (sh + h) / 2 + bias)
                if s > 0 { p.armL = arm } else { p.armR = arm }
            }
        }
        return p
    }
    // quanto si piega: finché l'asta arriva a 1,5 cm dal viso
    var best: Float = 100, err: Float = 1e4
    for a in stride(from: Float(60), through: 150, by: 1) {
        let k = solve(pose(a)); let c = (k.L.grip + k.R.grip) / 2
        var bb = Build(); bb.body(k)
        let gap = (-5...5).map { bodyDist(bb, c + V3(Float($0) * 2, 0, 0), groups: [G.head, G.torso]) }.min()! - 1.35
        let e = abs(gap - 2) * 0.4 + abs(c.z - face.z)
        if e < err, gap > 0.8 { err = e; best = a }
    }
    let bend = best
    let pulley = V3(0, 150, s0.head.o.z - 70)
    var rules: [Rule] = [
        Rule("braccio fermo: inclinazione dalla verticale (gradi, + = verso i piedi)", nil, (tilt - 4)...(tilt + 5)) { ch4Tilt($0.s.L) },
        Rule("braccia tese in alto", 0, 168...180) { $0.elbow() },
        Rule("gomito piegato in fondo", 1, 35...80) { $0.elbow() },
        Rule("asta vicina al viso senza toccarlo (cm)", 1, 0.8...5) { o in (-5...5).map { o.gap(o.gripC + V3(Float($0) * 2, 0, 0), 1.35, [G.head, G.torso]) }.min()! },
        Rule("asta verso la fronte (cm lungo il corpo)", 1, -6...6) { $0.gripC.z - face.z },
        Rule("gomiti non aperti (cm oltre la spalla, di lato)", nil, -8...4) { $0.s.L.el.x - $0.s.L.sh.x },
        Rule("presa stretta / larghezza spalle", nil, 0.5...0.85) { $0.gripWidth },
        Rule("polso in linea", nil, 0...6) { $0.wrist() }
    ]
    rules += chLieRules(L)
    rules.append(Rule("cavo libero dal corpo (cm)", nil, 0.3...200) { chCableAir($0) })
    return Move(id: id, title: title, primary: [.bicipiti], cam: Cam(az: 68, el: 16), rest: 1, frames: 28,
        pose: { t in var p = pose(bend * t); p.grips { _ in V3(1, 0, 0) }; return p },
        props: { k, _ in
            var q = Props(); chBenchProps(&q, L)
            let g = (k.L.grip + k.R.grip) / 2
            q.cap(g - V3(21, 0, 0), g + V3(21, 0, 0), 1.4)
            q.pulley(pulley, column: V3(0, 0, pulley.z - 8), height: 165)
            q.cable(pulley, g)
            return q
        },
        rules: rules, covers: covers, note: ch4Src("gomiti fermi rivolti in alto, la barra scende verso la fronte, presa stretta"))
}

/// Curl ai cavi da sdraiato a terra, piedi verso la carrucola bassa.
private func ch4LyingCableCurl() -> Move {
    let L = chFloorLie
    func base() -> Pose {
        var p = L.base()
        p.legs { s in .ik(V3(s * 17, L.root.y - 4.5, L.root.z + 83), pole: V3(0, 1, 0), toe: V3(s * 0.15, 1, 0.15)) }
        return p
    }
    func pose(_ t: Float) -> Pose {
        var p = base()
        for s: Float in [1, -1] {
            let sh = solve(p).arm(s).sh
            let u = normalize(V3(s * 0.05, (6 - sh.y) / Dim.ua, 1))
            let a = rad(lerp(34, 134, smooth01(t)))
            let f = V3(s * 0.04, sin(a), cos(a))
            let arm = Arm.fk(u, f)
            if s > 0 { p.armL = arm } else { p.armR = arm }
        }
        return p
    }
    let pulley = V3(0, 12, L.root.z + 112)
    return Move(id: "curl_cable_lying", title: "Curl ai cavi da sdraiato", primary: [.bicipiti], cam: Cam(az: 62, el: 22), rest: 1, frames: 28,
        pose: { t in var p = pose(t); p.grips { _ in V3(1, 0, 0) }; return p },
        props: { k, _ in
            var q = Props(); q.mat(z0: -82, z1: 105)
            let g = (k.L.grip + k.R.grip) / 2
            q.cap(g - V3(30, 0, 0), g + V3(30, 0, 0), 1.4)
            q.pulley(pulley, column: V3(0, 0, pulley.z + 8), height: 60)
            q.cable(pulley, g)
            return q
        },
        rules: [
            Rule("gomiti a terra accanto ai fianchi (quota del centro, cm)", nil, 4...9) { $0.s.L.el.y },
            Rule("braccia distese in partenza, barra sulle cosce", 0, 140...180) { $0.elbow() },
            Rule("barra verso le spalle in alto: gomito", 1, 40...65) { $0.elbow() },
            Rule("braccio fermo lungo il busto (gradi dal fianco)", nil, 0...18) { $0.armLift() },
            Rule("barra sopra le cosce, non dentro (cm)", nil, -0.3...60) { o in (-10...10).map { o.gap(o.gripC + V3(Float($0) * 2.8, 0, 0), 1.4, [G.torso, G.tL, G.tR]) }.min()! },
            Rule("schiena a terra: scapole (cm)", nil, -1.6...0.3) { L.gap($0.b, $0.s.chest.pt(V3(0, 14, 0)), x: 9) },
            Rule("polso in linea", nil, 0...6) { $0.wrist() }
        ],
        covers: ["fx_lying_cable_curl"], note: ch4Src("gomiti vicini ai fianchi e fermi, presa supina"))
}

/// Spider curl: petto sulla panca inclinata, braccia verticali, si muovono solo gli avambracci.
private func ch4Spider() -> Move {
    let lean: Float = 45
    func base() -> Pose {
        var p = Pose()
        p.root = V3(0, 78, -16); p.pitch = lean; p.neck = V3(-22, 0, 0)
        p.legs { s in .ik(V3(s * 13, Dim.ankleY + 5.5, -68), pole: V3(0, -0.2, 1), toe: V3(s * 0.15, -0.35, 1)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    func pose(_ t: Float) -> Pose {
        var p = base()
        let a = lerp(8, 128, smooth01(t))
        p.arms { s in .fk(dirS(0, out: 2, side: s), dirS(a, out: 2, side: s)) }
        return p
    }
    let k0 = solve(base()); var b0 = Build(); b0.body(k0)
    let n = k0.chest.r.columns.2, up = k0.chest.r.columns.1
    var face = k0.chest.pt(V3(0, 4, 0))
    var d: Float = 0
    while d < 30, bodyDist(b0, face + n * d, groups: [G.torso]) <= 0 { d += 0.05 }
    face += n * (d - 0.5)
    return Move(id: "curl_spider", title: "Spider curl", primary: [.bicipiti], cam: Cam(az: 80, el: 14), rest: 1, frames: 28,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.pad(face - up * 6, normal: -n, up: up, halfLong: 30, halfWide: 10)
            let f = q.label()
            let under = face - up * 14 + n * 7
            q.box(V3(0, under.y / 2, under.z), V3(2.8, under.y / 2, 2.8), round: 0.6, label: f)
            q.box(V3(0, 2.2, under.z), V3(20, 2.2, 3), round: 0.8, label: f)
            q.dumbbells(k, half: 12, r: 5.6)
            return q
        },
        rules: [
            Rule("braccio verticale e fermo (gradi dalla verticale)", nil, 0...6) { o in angle(o.s.L.el - o.s.L.sh, V3(0, -1, 0)) },
            Rule("braccia distese in basso", 0, 165...180) { $0.elbow() },
            Rule("gomito chiuso in alto", 1, 40...65) { $0.elbow() },
            Rule("petto sulla panca (cm)", nil, -1.6...0.3) { o in bodyDist(o.b, face, groups: [G.torso]) },
            Rule("busto inclinato (gradi dalla verticale)", nil, 40...55) { $0.trunk },
            Rule("manubri sollevati da terra (cm)", 0, 8...60) { $0.s.L.grip.y - 5.6 },
            Rule("schiena neutra", nil, -8...6) { $0.spine },
            Rule("polso in linea", nil, 0...5) { $0.wrist() }
        ],
        covers: ["fx_spider_curl"], note: ch4Src("petto appoggiato, braccia a piombo, si muovono solo gli avambracci"))
}

/// Curl a martello incrociato: il manubrio attraversa il petto verso la spalla opposta, un braccio per volta.
private func ch4CrossHammer() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.stand(half: 11, out: 10)
        for s: Float in [1, -1] {
            let local = s > 0 ? t * 2 : (t - 0.5) * 2
            let u = local > 0 && local < 1 ? smooth01(1 - abs(local * 2 - 1)) : 0
            let upper = slerpDir(dirS(1, out: 7, side: s), dirS(12, out: 2, side: s), u)
            let fore = normalize(slerpDir(dirS(8, out: 5, side: s), normalize(V3(-s * 0.74, 0.6, 0.46)), u) + V3(0, 0, 0.3 * sin(u * .pi)))
            let arm = Arm.fk(upper, fore)
            let axis = normalize(lerp(V3(0, 0, 1), V3(s * 0.45, 0.7, 0.5), u))
            if s > 0 { p.armL = arm; p.gripAxisL = axis } else { p.armR = arm; p.gripAxisR = axis }
        }
        p.balance(5)
        return p
    }
    var m = Move(id: "curl_hammer_cross", title: "Curl a martello incrociato", primary: [.bicipiti], cam: Cam(az: 24, el: 9), rest: 0.25, frames: 30,
        pose: pose,
        props: { k, _ in var q = Props(); q.dumbbells(k, half: 12, r: 5.6); return q },
        rules: [
            Rule("il manubrio arriva verso la spalla opposta (cm oltre la mediana)", 0.25, 2...18) { -$0.s.L.grip.x },
            Rule("manubrio all'altezza del petto alto (cm sotto la spalla)", 0.25, -18 ... -2) { $0.s.L.grip.y - $0.s.L.sh.y },
            Rule("gomito piegato in alto", 0.25, 40...75) { $0.elbow(1) },
            Rule("l'altro braccio resta disteso", 0.25, 165...180) { $0.elbow(-1) },
            Rule("gomito vicino al fianco (gradi)", nil, 0...20) { $0.armLift() },
            Rule("manubrio davanti al petto, non dentro (cm)", nil, 0...80) { $0.gap($0.s.L.grip, 6, [G.torso]) },
            Rule("busto fermo (gradi dalla verticale)", nil, 0...5) { $0.trunk },
            Rule("polso in linea", nil, 0...5) { $0.wrist() }
        ],
        covers: ["fx_cross_body_hammer_curl"], load: 5, note: ch4Src("presa neutra, il manubrio attraversa il petto, si alternano le braccia"))
    m.loop = true; m.seconds = 2.4
    return m
}

/// Aperture posteriori con elastico fissato davanti.
private func ch4BandReverse() -> Move {
    chArc(id: "rear_delt_band", title: "Aperture posteriori con elastico", base: { var p = Pose(); p.stand(half: 12, out: 10); p.grips { _ in V3(0, 1, 0) }; return p },
          from: V3(-0.06, -0.06, 0.99), to: V3(0.995, -0.04, 0.02), rig: .band(V3(0.01, 134, 118)), extra: [
            Rule("partenza con le braccia davanti (cm davanti alla spalla)", 0, 52...64) { chHandRel($0, 1).z },
            Rule("arrivo di lato, in linea con le spalle (cm davanti alla spalla)", 1, -6...8) { chHandRel($0, 1).z },
            Rule("mani all'altezza delle spalle (cm)", nil, -9...4) { chHandRel($0, 1).y }
          ], covers: ["fx_back_flyes_with_bands"], note: ch4Src("braccia quasi tese, si apre fino alla linea delle spalle"), cam: Cam(az: 132, el: 24),
          elbow: 164, primary: [.spalle], secondary: [.schiena])
}

private func chFourth() -> [Move] {
    [ch4PartialPress(id: "board_press", title: "Board press", boards: true, covers: ["fx_board_press"]),
     ch4PartialPress(id: "pin_press", title: "Pin press", boards: false, covers: ["fx_pin_presses"]),
     ch4CloseDumbbell(), ch4Tate(),
     ch4FaceFlex(id: "curl_cable_lying_high", title: "Curl ai cavi alti da sdraiato", covers: ["fx_lying_close_grip_bar_curl_on_high_pulley"]),
     ch4LyingCableCurl(), ch4Spider(), ch4CrossHammer(), ch4BandReverse(),
     ch4ScapPush(), ch4ReverseIncline(), ch4DumbbellPush(), ch4Handstand(),
     ch4Hindu(), ch4RussianCable(), ch4ElevatedRow(), ch4IronCross(),
     ch4Shotgun(), ch4LyingRear(), ch4OneArmFloor()] + chFourthB()
}

// MARK: piegamenti del quarto giro

/// Scapolari: braccia sempre tese, il torace scende fra le scapole e risale.
private func ch4ScapPush() -> Move {
    let c = ChPush()
    var zH: Float = 0
    func pose(_ t: Float) -> Pose {
        let pr = lerp(-5.5, 5.5, smooth01(t))
        var a: Float = 18
        var p = chPlank(c, a)
        for _ in 0..<60 {
            p = chPlank(c, a); p.protract = pr; p.tho = V3(lerp(-7, 5, smooth01(t)), 0, 0)
            let sh = solve(p).L.sh, dx = 22 - sh.x
            let dz = sh.z - zH
            a += (2.6 + max(0, 54.3 * 54.3 - dx * dx - (zH == 0 ? 1 : dz * dz)).squareRoot() - sh.y) * 0.3
        }
        return p
    }
    zH = solve(pose(0.5)).L.sh.z - 1
    func wrist(_ s: Float) -> V3 { V3(s * 22, 2.6, zH) }
    var m = chFloor("push_up_scapular", "Piegamenti scapolari", cam: Cam(az: 74, el: 12),
        pose: { t in var p = pose(t); p.arms { s in .palm(wrist(s), pole: V3(s * 0.3, 0, -1), hand: V3(0, -0.04, 1)) }; return p },
        rules: [
            Rule("braccia sempre tese", nil, 168...180) { $0.elbow() },
            Rule("mani sotto le spalle (cm)", nil, -4...6) { $0.s.L.sh.z - $0.s.L.wr.z },
            Rule("corpo in linea: anca", nil, 170...180) { $0.hip() },
            Rule("ginocchia tese", nil, 170...180) { $0.knee() },
            Rule("escursione delle scapole: spalle rispetto al torace (cm in avanti)", 1, 3...7) { o in (o.s.chest.r.transpose * (o.s.L.sh - o.s.chest.o)).z + 1 },
            Rule("in basso le scapole si avvicinano (cm)", 0, -7 ... -3) { o in (o.s.chest.r.transpose * (o.s.L.sh - o.s.chest.o)).z + 1 },
            chToeRule()
        ],
        covers: ["scapular_push_up"], note: ch4Src("gomiti tesi, si muovono solo le scapole"))
    m.primary = [.petto]; m.secondary = [.spalle]
    return m
}

/// Mani rialzate con le dita verso i piedi.
private func ch4ReverseIncline() -> Move {
    var c = ChPush(); c.handH = 45; c.halfX = 22; c.flare = 12
    let wristY = c.handH + 2.6
    var top: Float = 30, zH: Float = 0
    for _ in 0..<50 {
        let sh = solve(chPlank(c, top)).L.sh
        zH = sh.z - 1
        let dx = c.halfX - sh.x
        top += (wristY + max(0, 54.3 * 54.3 - dx * dx - 1).squareRoot() - sh.y) * 0.3
    }
    let zHand = zH, aTop = top, low = chLowAngle(c, top: aTop)
    func wrist(_ s: Float) -> V3 { V3(s * c.halfX, wristY, zHand) }
    var lp = chPlank(c, low), poles: [V3] = []
    for s: Float in [1, -1] {
        lp.arms { q in .palm(wrist(q), pole: V3(q * 0.3, 0.3, -1), hand: V3(0, -0.04, -1)) }
        poles.append(chPole(lp, s, wrist(s), c.flare, toward: V3(s * 0.2, 0.4, -1), palm: true, penalty: { max(0, c.handH + 6 - $0.y) * 8 }))
    }
    let pl = poles
    return Move(id: "push_up_incline_reverse_grip", title: "Piegamenti con mani rialzate, presa inversa", primary: [.petto], secondary: [.tricipiti, .spalle, .addome], cam: Cam(az: 58, el: 24), rest: 0, frames: 28,
        pose: { t in
            var p = chPlank(c, lerp(low, aTop, t))
            p.arms { s in .palm(wrist(s), pole: pl[s > 0 ? 0 : 1], hand: V3(0, -0.04, -1)) }
            return p
        },
        props: { _, _ in
            var q = Props(); q.mat(z0: -30, z1: 150, half: 40)
            q.box(V3(0, c.handH - 3.5, zHand - 2), V3(40, 3.5, 13), round: 2.4)
            let f = q.label()
            for x: Float in [-32, 32] { q.box(V3(x, (c.handH - 7) / 2, zHand - 2), V3(2.8, (c.handH - 7) / 2, 2.8), round: 0.6, label: f); q.box(V3(x, 2.2, zHand - 2), V3(3, 2.2, 20), round: 0.8, label: f) }
            return q
        },
        rules: [
            Rule("corpo in linea: anca", nil, 172...180) { $0.hip() },
            Rule("schiena neutra", nil, -8...6) { $0.spine },
            Rule("braccia distese in alto", 1, 168...180) { $0.elbow() },
            Rule("braccia piegate in basso", 0, 40...105) { $0.elbow() },
            Rule("gomiti vicini al busto in basso", 0, 0...30) { chFlare($0) },
            Rule("mani ferme (cm)", nil, -0.3...0.3) { length($0.s.L.wr - wrist(1)) },
            Rule("dita verso i piedi (cm, punta della mano dietro il polso)", nil, 6...9) { $0.s.L.wr.z - $0.s.L.grip.z },
            chToeRule()
        ],
        covers: ["fx_incline_push_up_reverse_grip"], note: ch4Src("dita verso i piedi, gomiti vicini al busto"))
}

/// Presa stretta sopra un manubrio appoggiato a terra.
private func ch4DumbbellPush() -> Move {
    var c = ChPush(); c.handH = 6.2; c.halfX = 6.5; c.flare = 18; c.air = 5
    let (top, zH) = chTopAngle(c, gripY: c.handH, d: chReach - 0.2)
    let low = chLowAngle(c, top: top)
    func grip(_ s: Float) -> V3 { V3(s * c.halfX, c.handH, zH) }
    var lp = chPlank(c, low), poles: [V3] = []
    lp.grips { _ in V3(1, 0, 0) }
    for s: Float in [1, -1] {
        lp.arms { q in .grip(grip(q), pole: V3(q * 0.5, 0.4, -0.8)) }
        poles.append(chPole(lp, s, grip(s), c.flare, toward: V3(s * 0.3, 0.4, -1), penalty: { max(0, 8 - $0.y) * 8 }))
    }
    let pl = poles
    return Move(id: "push_up_dumbbell_close", title: "Piegamenti a presa stretta su manubrio", primary: [.tricipiti], secondary: [.petto, .spalle, .addome], cam: Cam(az: 38, el: 20), rest: 0, frames: 28,
        pose: { t in
            var p = chPlank(c, lerp(low, top, t)); p.grips { _ in V3(1, 0, 0) }
            p.arms { s in .grip(grip(s), pole: pl[s > 0 ? 0 : 1]) }
            return p
        },
        props: { _, _ in var q = Props(); q.mat(z0: -30, z1: 150, half: 40); q.dumbbell(V3(0, c.handH, zH), half: 16, r: 6.2); return q },
        rules: [
            Rule("corpo in linea: anca", nil, 172...180) { $0.hip() },
            Rule("schiena neutra", nil, -8...6) { $0.spine },
            Rule("braccia distese in alto", 1, 165...180) { $0.elbow() },
            Rule("braccia piegate in basso", 0, 28...100) { $0.elbow() },
            Rule("gomiti vicini al busto in basso", 0, 0...35) { chFlare($0) },
            Rule("mani sul manubrio, ferme (cm)", nil, -0.3...0.3) { length($0.s.L.grip - grip(1)) },
            Rule("petto sopra il manubrio in basso (cm)", 0, 3.5...6.5) { o in chChestAir(c, chPlank(c, low)) + c.handH - 6.2 - 0 },
            chToeRule()
        ],
        covers: ["fx_close_grip_push_up_off_of_a_dumbbell"], note: ch4Src("mani sull'impugnatura, gomiti vicini, petto fin sopra il manubrio"))
}

/// In verticale contro il muro: dalle braccia tese fino a sfiorare terra con la testa.
private func ch4Handstand() -> Move {
    let hx: Float = 22
    func body(_ t: Float, _ wallZ: Float) -> Pose {
        let u = smooth01(t)                 // 0 = testa a terra, 1 = braccia tese
        var p = Pose()
        p.pitch = lerp(187, 186, u); p.neck = V3(lerp(-20, -6, u), 0, 0)
        p.root = V3(0, 100, 0)
        var theta: Float = 0
        for _ in 0..<14 {
            // gambe unite, quasi in verticale, talloni al muro
            let d = V3(0, cos(rad(theta)), sin(rad(theta)))
            p.legs { s in .fk(d + V3(s * 0.01, 0, 0), d, V3(0, 1, 0)) }
            p.arms { s in .palm(V3(s * hx, 2.6, 0), pole: V3(s * 0.55, 0, -0.8), hand: V3(0, -0.02, 1)) }
            let k = solve(p)
            let sh = k.L.sh, dx = sh.x - hx
            let topY = 2.6 + max(0, 54.3 * 54.3 - dx * dx - 1).squareRoot()
            let wantZ = lerp(9, 1, u)
            var y = topY
            if u < 1 {
                let low = sh.y + (1 - k.head.pt(V3(0, 26, 0)).y)
                y = lerp(low, topY, u)
            }
            p.root.y += (y - sh.y) * 0.9; p.root.z += (wantZ - sh.z) * 0.9
            let heel = solve(p).lL.an
            theta += max(-12, min(12, (wallZ - 6 - heel.z) * 0.45))
            theta = max(-30, min(40, theta))
        }
        return p
    }
    let wallZ: Float = 28
    func pose(_ t: Float) -> Pose {
        var p = body(t, wallZ)
        p.arms { s in .palm(V3(s * hx, 2.6, 0), pole: V3(s * 0.55, 0, -0.8), hand: V3(0, -0.02, 1)) }
        return p
    }
    var m = Move(id: "push_up_handstand", title: "Piegamenti in verticale", primary: [.spalle], secondary: [.tricipiti], cam: Cam(az: 112, el: 10), rest: 0, frames: 30,
        pose: pose,
        props: { _, _ in
            var q = Props(); q.mat(z0: -40, z1: wallZ, half: 36)
            q.box(V3(0, 115, wallZ + 3), V3(40, 115, 3), round: 0.8)
            return q
        },
        rules: [
            Rule("testa vicina a terra in basso (cm)", 0, 0...3) { $0.s.head.pt(V3(0, 26, 0)).y },
            Rule("braccia distese in alto", 1, 165...180) { $0.elbow() },
            Rule("braccia piegate in basso", 0, 50...100) { $0.elbow() },
            Rule("talloni al muro (cm fra caviglia e muro)", nil, 4...9) { wallZ - $0.s.lL.an.z },
            Rule("testa staccata dal muro (cm)", nil, 1...30) { wallZ - $0.s.head.pt(V3(0, 18, -9.8)).z },
            Rule("bacino staccato dal muro (cm)", nil, 1...20) { wallZ - $0.s.pelvis.pt(V3(0, -4, -13)).z },
            Rule("corpo teso: anca", nil, 168...180) { $0.hip() },
            Rule("schiena neutra", nil, -10...8) { $0.spine },
            Rule("ginocchia tese", nil, 170...180) { $0.knee() },
            Rule("mani ferme (cm)", nil, -0.3...0.3) { length($0.s.L.wr - V3(hx, 2.6, 0)) }
        ],
        covers: ["fx_handstand_push_ups"], note: ch4Src("corpo teso al muro, mani larghe quanto le spalle, si scende fino a toccare con la testa"))
    m.feetMove = true
    return m
}

// MARK: addome, rematori, aperture

/// Indiani: dalla V rovesciata si scivola avanti radenti, si sale in cobra e si torna indietro con le anche alte.
private func ch4Hindu() -> Move {
    let toeAn = V3(0, 18.6, -70)
    let zH: Float = 40
    struct K { var sh: SIMD2<Float>; var lum: Float; var tho: Float; var neck: Float; var hip: SIMD2<Float> }
    // spalla (z, y) e anca (z, y) nei quattro momenti: V rovesciata, petto radente, cobra, ritorno alto
    let keys: [K] = [
        K(sh: SIMD2(25, 54.0), lum: 0, tho: 0, neck: 0, hip: SIMD2(-15, 82)),
        K(sh: SIMD2(48, 21), lum: -2, tho: -2, neck: -20, hip: SIMD2(8, 27)),
        K(sh: SIMD2(40, 53.6), lum: -22, tho: -16, neck: -18, hip: SIMD2(11, 19)),
        K(sh: SIMD2(40, 51), lum: -4, tho: -2, neck: -6, hip: SIMD2(-5, 60))
    ]
    func pose(_ t: Float) -> Pose {
        let n = Float(keys.count), x = (t - floor(t)) * n, i = Int(x) % keys.count, u = smooth01(x - floor(x))
        let a = keys[i], b = keys[(i + 1) % keys.count]
        let hip = a.hip + (b.hip - a.hip) * u, sh = a.sh + (b.sh - a.sh) * u
        var p = Pose()
        p.lum = V3(lerp(a.lum, b.lum, u), 0, 0); p.tho = V3(lerp(a.tho, b.tho, u), 0, 0); p.neck = V3(lerp(a.neck, b.neck, u), 0, 0)
        p.root = V3(0, hip.y, hip.x)
        // il bacino si inclina finché la spalla punta verso la posizione voluta
        var pitch: Float = 90
        for _ in 0..<20 {
            p.pitch = pitch
            let s = solve(p).L.sh
            let have = atan2(s.y - p.root.y, s.z - p.root.z), want = atan2(sh.y - p.root.y, sh.x - p.root.z)
            pitch += (have - want) * 180 / .pi * 0.8
        }
        p.pitch = pitch
        p.legs { s in .ik(V3(s * 14, toeAn.y, toeAn.z), pole: V3(0, -1, 0.3), toe: V3(0, -0.97, 0.22)) }
        p.arms { s in .palm(V3(s * 23, 2.6, zH), pole: V3(s * 0.6, 0.6, -0.55), hand: V3(0, -0.04, 1)) }
        // nei passaggi fra una chiave e l'altra le mani restano ferme: se le braccia non arrivano, il bacino scende
        for _ in 0..<3 { let miss = solve(p).L.miss; if miss > 0.05 { p.root.y -= miss * 1.3 } }
        return p
    }
    var m = chFloor("push_up_hindu", "Piegamenti indiani", cam: Cam(az: 72, el: 12), pose: pose,
        rules: [
            Rule("anche alte nella V rovesciata (cm)", 0, 65...95) { $0.s.pelvis.o.y },
            Rule("gambe distese nella V", 0, 160...180) { $0.knee() },
            Rule("petto radente nel passaggio (cm)", 0.25, 3...14) { $0.s.chest.pt(V3(0, 9, 9)).y },
            Rule("gomiti piegati nel passaggio", 0.25, 40...100) { $0.elbow() },
            Rule("braccia distese in cobra", 0.5, 150...180) { $0.elbow() },
            Rule("anche basse in cobra (cm)", 0.5, 12...30) { $0.s.pelvis.o.y },
            Rule("schiena estesa in cobra (gradi, negativo = inarcata)", 0.5, -45 ... -20) { $0.spine },
            Rule("mani ferme (cm)", nil, -0.3...0.3) { length($0.s.L.wr - V3(23, 2.6, zH)) }
        ],
        covers: ["hindu_push_up"], frames: 40, note: ch4Src("V rovesciata, petto radente, cobra, ritorno con le anche alte"))
    m.loop = true; m.seconds = 3.2; m.rest = 0
    m.primary = [.petto]; m.secondary = [.spalle, .schiena]
    return m
}

/// Seduto a terra: busto ruota e porta le mani e la maniglia da un fianco all'altro, contro il cavo.
private func ch4RussianCable() -> Move {
    func pose(_ t: Float) -> Pose {
        // 0 = centro, poi lontano dal cavo (a destra), centro, verso il cavo
        let turn = -sin(t * 2 * .pi)
        var p = Pose()
        p.root = V3(0, 11, 0); p.pitch = -30; p.lum = V3(8, 16 * turn, 0); p.tho = V3(6, 24 * turn, 0); p.neck = V3(14, 6 * turn, 0)
        p.legs { s in .ik(V3(s * 13, Dim.ankleY, 56), pole: V3(0, 1, 0.1), toe: V3(s * 0.1, 0, 1)) }
        let k = solve(p)
        let c = k.chest.pt(V3(0, 9, 40.5))
        p.grips { _ in V3(0, 1, 0) }
        p.arms { s in .grip(c + k.chest.r.columns.0 * (s * 4.5), pole: k.chest.dir(V3(s, -0.7, -0.2))) }
        return p
    }
    let pulley = V3(100, 92, 32)
    var m = Move(id: "russian_twist_cable", title: "Rotazioni russe ai cavi", primary: [.addome], cam: Cam(az: 30, el: 24), rest: 0.25, frames: 36,
        pose: pose,
        props: { k, _ in
            var q = Props(); q.mat(z0: -40, z1: 80, half: 34)
            let g = (k.L.grip + k.R.grip) / 2
            q.cap(k.L.grip, k.R.grip, 1.5)
            q.pulley(pulley, column: V3(pulley.x + 8, 0, pulley.z), height: 112)
            q.cable(pulley, g)
            return q
        },
        rules: [
            Rule("busto inclinato indietro (gradi)", nil, 14...40) { $0.trunk },
            Rule("il busto ruota lontano dal cavo (cm delle mani oltre il centro)", 0.25, 16...45) { -$0.gripC.x },
            Rule("il busto ruota verso il cavo (cm)", 0.75, 16...45) { $0.gripC.x },
            Rule("braccia piegate davanti al petto", nil, 90...165) { $0.elbow() },
            Rule("ginocchia piegate", nil, 60...120) { $0.knee() },
            Rule("bacino a terra (cm, quota del centro)", nil, 9...13) { $0.s.pelvis.o.y },
            Rule("cavo libero dal corpo (cm)", nil, 0.3...200) { chCableAir($0) },
            Rule("polso in linea", nil, 0...10) { $0.wrist() }
        ],
        covers: ["fx_cable_russian_twists"], note: ch4Src("busto inclinato indietro, ruota il tronco e non solo le braccia"))
    m.loop = true; m.seconds = 3
    return m
}

/// Seduto su un rialzo davanti al cavo basso, piedi sui supporti: maniglia all'addome.
private func ch4ElevatedRow() -> Move {
    func base() -> Pose {
        var p = Pose()
        p.root = V3(0, 58, 0); p.pitch = 2; p.lum = V3(-2, 0, 0)
        p.legs { s in .ik(V3(s * 12, 32, 62), pole: V3(s * 0.1, 1, 0.2), toe: V3(s * 0.1, 0.55, 0.83)) }
        p.grips { _ in V3(0, 1, 0) }
        return p
    }
    func pose(_ t: Float) -> Pose {
        var p = base()
        let u = smooth01(t)
        p.protract = lerp(3, -3, u)
        for s: Float in [1, -1] {
            let sh = solve(p).arm(s).sh
            let far = sh + normalize(V3((s * 4.5 - sh.x) / 60, -0.4, 0.92)) * chReach
            let near = V3(s * 5.5, 78, 16)
            let arm = Arm.grip(lerp(far, near, u), pole: V3(s * 0.75, -0.2, -1))
            if s > 0 { p.armL = arm } else { p.armR = arm }
        }
        return p
    }
    let pulley = V3(0, 34, 100)
    return Move(id: "row_cable_elevated", title: "Rematore ai cavi rialzato", primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 68, el: 12), rest: 1, frames: 28,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.box(V3(0, 23, 0), V3(17, 23, 20), round: 2.4)
            for s: Float in [1, -1] {
                let f = k.leg(s).foot
                q.pad(f.pt(V3(0, 6, -Dim.ankleY - 0.4)), normal: f.r.columns.2, up: f.r.columns.1, halfLong: 12, halfWide: 6, thick: 1.6)
            }
            q.box(V3(0, 12.5, 70), V3(22, 12.5, 5), round: 0.8)
            let g = (k.L.grip + k.R.grip) / 2
            q.cap(k.L.grip, k.R.grip, 1.4)
            q.pulley(pulley, column: V3(0, 0, pulley.z + 8), height: 80)
            q.cable(pulley, g)
            return q
        },
        rules: [
            Rule("braccia distese in avanti", 0, 165...180) { $0.elbow() },
            Rule("maniglia all'addome (cm davanti al bacino)", 1, 12...20) { $0.gripC.z - $0.s.pelvis.o.z },
            Rule("maniglia all'altezza dell'addome (cm sotto la spalla)", 1, -38 ... -20) { $0.gripC.y - $0.s.L.sh.y },
            Rule("gomiti oltre il busto (cm dietro la spalla)", 1, 6...30) { $0.s.L.sh.z - $0.s.L.el.z },
            Rule("gomiti vicini al busto", 1, 0...40) { chFlare($0) },
            Rule("busto eretto e fermo (gradi)", nil, 0...8) { $0.trunk },
            Rule("schiena neutra", nil, -8...6) { $0.spine },
            Rule("polso in linea", nil, 0...14) { $0.wrist() },
            Rule("cavo libero dal corpo (cm)", nil, 0.3...200) { chCableAir($0) }
        ],
        covers: ["fx_elevated_cable_rows"], note: ch4Src("busto fermo, gomiti indietro, scapole unite in chiusura"))
}

/// Iron cross: braccia quasi tese all'altezza delle spalle, dai lati al davanti e ritorno.
private func ch4IronCross() -> Move {
    let reach = (Dim.ua * Dim.ua + chForeGrip * chForeGrip - 2 * Dim.ua * chForeGrip * cos(rad(164))).squareRoot()
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.stand(half: 12, out: 10)
        for _ in 0..<4 {
            let k = solve(p)
            for s: Float in [1, -1] {
                var d = slerpDir(V3(1, -0.02, 0.05), V3(-0.12, -0.02, 0.99), smooth01(t)); d.x *= s
                let arm = Arm.grip(k.arm(s).sh + d * reach, pole: V3(0, -1, -0.2))
                if s > 0 { p.armL = arm; p.gripAxisL = normalize(V3(-d.z * s, 0, d.x * s)) } else { p.armR = arm; p.gripAxisR = normalize(V3(d.z * -s, 0, d.x * s)) }
            }
            p.balance(3)
        }
        return p
    }
    return Move(id: "iron_cross_dumbbell", title: "Iron cross con manubri", primary: [.spalle], secondary: [.petto], cam: Cam(az: 30, el: 22), rest: 0, frames: 28,
        pose: pose,
        props: { k, _ in var q = Props(); q.dumbbells(k, half: 10, r: 4.6); return q },
        rules: [
            Rule("partenza: braccia aperte di lato (cm oltre la spalla)", 0, 56...64) { $0.s.L.grip.x - $0.s.L.sh.x },
            Rule("arrivo davanti al petto (cm davanti alla spalla)", 1, 54...64) { $0.s.L.grip.z - $0.s.L.sh.z },
            Rule("mani all'altezza delle spalle (cm)", nil, -6...3) { $0.s.L.grip.y - $0.s.L.sh.y },
            Rule("gomiti appena flessi e fermi", nil, 155...172) { $0.elbow() },
            Rule("i manubri non si urtano (cm)", nil, -0.3...200) { $0.s.L.grip.x - $0.s.R.grip.x - 10 },
            Rule("schiena neutra", nil, -8...6) { $0.spine }
        ],
        covers: ["fx_iron_cross"], load: 4, note: ch4Src("braccia in linea con le spalle per tutta la corsa"))
}

/// Passo avanti davanti al cavo basso, un braccio: dalla mano tesa avanti al fianco, con una lieve rotazione.
private func ch4Shotgun() -> Move {
    let pulley = V3(14, 30, 118)
    func pose(_ t: Float) -> Pose {
        let u = smooth01(t)
        var p = chStand(14)
        p.tho = V3(0, lerp(-6, 8, u), 0)
        p.grips { _ in V3(0, 1, 0) }
        for _ in 0..<3 {
            let k = solve(p), sh = k.L.sh
            let far = sh + normalize(V3(-0.1, -0.52, 0.85)) * chReach
            let near = k.pelvis.pt(V3(23, 19, 3))
            p.armL = .grip(lerp(far, near, u), pole: V3(0.1, 0.1, -1))
            p.armR = .fk(dirS(-4, out: 9, side: -1), dirS(14, out: 5, side: -1))
        }
        return p
    }
    return Move(id: "row_shotgun", title: "Shotgun row", primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 70, el: 11), rest: 1, frames: 28,
        pose: pose,
        props: { k, _ in
            var q = Props()
            let g = k.L.grip, ax = k.L.hand.r.columns.0
            q.handle(g - ax * 6, g + ax * 6)
            q.pulley(pulley, column: V3(pulley.x, 0, pulley.z + 8), height: 60)
            q.cable(pulley, g)
            return q
        },
        rules: [
            Rule("braccio disteso verso il cavo", 0, 165...180) { $0.elbow(1) },
            Rule("la mano arriva al fianco (cm dal bacino, lungo il corpo)", 1, -6...10) { $0.s.L.grip.z - $0.s.pelvis.o.z },
            Rule("gomito oltre il busto (cm dietro la spalla)", 1, 12...34) { $0.s.L.sh.z - $0.s.L.el.z },
            Rule("gomito vicino al fianco", 1, 0...30) { chFlare($0, 1) },
            Rule("busto appena inclinato (gradi)", nil, 6...20) { $0.trunk },
            Rule("schiena neutra", nil, -8...6) { $0.spine },
            Rule("polso in linea", nil, 0...14) { $0.wrist(1) },
            Rule("cavo libero dal corpo (cm)", nil, 0.3...200) { chCableAir($0) }
        ],
        covers: ["fx_shotgun_row"], note: ch4Src("passo avanti, si tira con la scapola fino all'anca, poco movimento del busto"))
}

/// Alzate posteriori prono sulla panca alta.
private func ch4LyingRear() -> Move {
    func base() -> Pose {
        var p = Pose()
        p.root = V3(0, 74, 0); p.pitch = 90; p.neck = V3(-8, 0, 0)
        p.legs { s in .ik(V3(s * 12, 17.7, -59), pole: V3(0, -1, 0.2), toe: V3(s * 0.1, -1, 0.1)) }
        return p
    }
    var b0 = Build(); let k0 = solve(base()); b0.body(k0)
    // quota del petto: la panca lo tocca
    var y: Float = 40
    let cz = k0.chest.pt(V3(0, 8, 0)).z
    while y < 90, bodyDist(b0, V3(8, y, cz), groups: [G.torso]) > 0 { y += 0.05 }
    let benchTop = y + 0.5
    func pose(_ t: Float) -> Pose {
        var p = base()
        let a = rad(lerp(6, 86, smooth01(t)))
        for s: Float in [1, -1] {
            let d = V3(s * sin(a), -cos(a), 0)
            let arm = Arm.fk(d, normalize(d + V3(-s * 0.1, -0.18 * cos(a), 0.12)))
            if s > 0 { p.armL = arm; p.gripAxisL = V3(0, 0, 1) } else { p.armR = arm; p.gripAxisR = V3(0, 0, 1) }
        }
        return p
    }
    return Move(id: "rear_delt_raise_prone_bench", title: "Alzate posteriori da sdraiato", primary: [.spalle], secondary: [.schiena], cam: Cam(az: 28, el: 16), rest: 1, frames: 28,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.bench(z0: k.pelvis.o.z - 12, z1: cz + 12, top: benchTop, half: 13)
            q.dumbbells(k, half: 11, r: 5.2)
            return q
        },
        rules: [
            Rule("petto sulla panca (cm)", nil, -1.6...0.3) { o in bodyDist(o.b, V3(8, benchTop - 0.5, cz), groups: [G.torso]) },
            Rule("partenza con le braccia a penzoloni (gradi dalla verticale)", 0, 0...12) { o in angle(o.s.L.el - o.s.L.sh, V3(0, -1, 0)) },
            Rule("arrivo in linea col busto (cm mano sotto la spalla)", 1, -10...4) { $0.s.L.grip.y - $0.s.L.sh.y },
            Rule("braccia di lato (cm oltre la spalla)", 1, 50...64) { $0.s.L.grip.x - $0.s.L.sh.x },
            Rule("gomiti appena flessi", nil, 150...174) { $0.elbow() },
            Rule("manubri sollevati da terra (cm)", 0, 4...60) { $0.s.L.grip.y - 5.2 },
            Rule("schiena neutra", nil, -8...6) { $0.spine }
        ],
        covers: ["fx_dumbbell_lying_rear_lateral_raise"], note: ch4Src("prono, petto appoggiato, braccia di lato fino alla linea del busto"))
}

/// A terra, bilanciere tenuto al centro con una mano.
private func ch4OneArmFloor() -> Move {
    let L = chFloorLie
    var probe = L.base(); var sh = solve(probe).L.sh
    let gx: Float = 36, h = 4.6 + chForeGrip
    var low = V3(gx, h, sh.z)
    for _ in 0..<3 {
        let ey = h - chForeGrip - sh.y, dx = gx - sh.x
        low = V3(gx, h, sh.z + max(0, Dim.ua * Dim.ua - dx * dx - ey * ey).squareRoot())
        probe.arms { s in .grip(V3(s * gx, low.y, low.z), pole: V3(s * 0.6, -0.6, 0.5)) }
        sh = solve(probe).L.sh
    }
    let elbowLow = V3(gx - sh.x, h - chForeGrip - sh.y, low.z - sh.z) / Dim.ua
    func pose(_ t: Float) -> Pose {
        var p = L.base()
        let d = slerpDir(elbowLow, V3(0, 1, 0), t)
        for _ in 0..<4 {
            let hand = solve(p).L.sh + d * Dim.ua + V3(0, chForeGrip, 0)
            p.armL = .grip(hand, pole: slerpDir(elbowLow, V3(0, 1, 0), min(t, 0.9)))
        }
        // l'altro braccio disteso a terra, di lato
        let k = solve(p)
        p.armR = .palm(V3(k.R.sh.x - 46, 3, k.R.sh.z + 22), pole: V3(0, -1, 0), hand: V3(-1, -0.02, 0.45))
        return p
    }
    return Move(id: "floor_press_barbell_one_arm", title: "Spinta a terra con bilanciere a un braccio", primary: [.tricipiti], secondary: [.petto, .spalle], cam: Cam(az: 40, el: 24), rest: 1, frames: 28,
        pose: pose,
        props: { k, _ in var q = Props(); q.mat(z0: -82, z1: 75, half: 44); q.barbell(k.L.grip, half: 72, plate: 12, collar: 56); return q },
        rules: [
            Rule("gomito appoggiato a terra (altezza del centro, cm)", 0, 3.5...6) { $0.s.L.el.y },
            Rule("avambraccio dalla verticale", nil, 0...10) { $0.forearm(1) },
            Rule("gomito dal fianco", 0, 35...75) { chFlare($0, 1) },
            Rule("gomito disteso", 1, 170...180) { $0.elbow(1) },
            Rule("mano sopra la spalla a braccio teso (cm lungo il corpo)", 1, -1.5...1.5) { $0.s.L.grip.z - $0.s.L.sh.z },
            Rule("polso in linea", nil, 0...5) { $0.wrist(1) },
            Rule("disco interno fuori dal corpo (cm)", nil, 0...200) { o in o.gap(o.s.L.grip - V3(58, 0, 0), 12, [G.torso, G.head]) }
        ] + chLieRules(L, floor: true),
        covers: ["fx_one_arm_floor_press"], note: ch4Src("bilanciere al centro, gomito fino a terra, l'altro braccio disteso di lato"))
}

// MARK: quarto giro, seconda parte

/// Pollice chiuso sull'impugnatura (stessa convenzione del gruppo braccia): senza, presa prona e supina sono identiche.
/// `u` = verso del pollice.
private func ch4Thumb(_ q: inout Props, _ k: Skel, _ s: Float, _ u: V3) {
    let a = k.arm(s), n = normalize(u), h = normalize(a.grip - a.wr)
    q.cap(a.grip + n * 4.0 - h * 3.2, a.grip + n * 7.6 + h * 1.6, 1.5)
}

/// Panca piana a presa inversa: presa stretta supina, asta verso la parte bassa del petto, gomiti vicini.
private func ch4ReverseBench() -> Move {
    let L = chFlat, half: Float = 23
    var b = Build(); let s0 = solve(L.base()); b.body(s0)
    let cz = s0.chest.pt(V3(0, 6, 11)).z
    var lowY = s0.chest.o.y + 34
    while barGap(b, V3(0, lowY, cz)) > 0.02 && lowY > 20 { lowY -= 0.02 }
    let sh0 = s0.L.sh
    var high = V3(0, sh0.y + chReach, sh0.z)
    for _ in 0..<4 {
        var p = L.base(); p.arms { s in .grip(V3(s * half, high.y, high.z), pole: V3(s, -0.2, 0.2)) }
        let q = solve(p).L.sh, dx = half - q.x
        high = V3(0, q.y + max(0, chReach * chReach - dx * dx).squareRoot(), q.z)
    }
    let pole = V3(0.25, -0.6, 0.75), hi = high
    func bar(_ t: Float) -> V3 { V3(0, lerp(lowY, hi.y, t), lerp(cz, hi.z, smooth01(t))) }
    // polo del gomito: quello che tiene l'avambraccio più verticale senza allargare i gomiti oltre il limite
    func best(_ c: V3) -> V3 {
        var out = pole, cost: Float = 1e9
        for px in stride(from: Float(-0.4), through: 1.4, by: 0.05) {
            for pz in stride(from: Float(0.1), through: 1.4, by: 0.05) {
                var pr = L.base(); pr.arms { s in .grip(V3(s * half, c.y, c.z), pole: V3(s * px, -0.6, pz)) }
                let k = solve(pr), f = k.L.wr - k.L.el
                let o = O(s: k, b: Build(), p: Props(), t: 0)
                let v = angle(f, V3(0, 1, 0)) + max(0, chFlare(o) - 40) * 2
                if v < cost { cost = v; out = V3(px, -0.6, pz) }
            }
        }
        return out
    }
    let e0 = best(bar(0)), e1 = best(bar(0.86))
    var rules: [Rule] = [
        Rule("aria fra asta e petto (cm)", 0, -0.15...0.15) { barGap($0.b, $0.gripC) },
        Rule("contatto sulla parte bassa del petto (capezzoli ≈ 7,5)", 0, 3...8) { $0.onChest($0.gripC).y },
        Rule("gomiti vicini al busto in basso", 0, 0...42) { chFlare($0) },
        Rule("gomito disteso", 1, 170...180) { $0.elbow() },
        Rule("avambraccio dalla verticale in basso", 0, 0...16) { $0.forearm() },
        Rule("presa stretta / larghezza spalle", nil, 1.05...1.25) { $0.gripWidth },
        Rule("asta sopra la spalla a braccia tese (cm lungo il corpo)", 1, -1.5...1.5) { $0.gripC.z - $0.s.L.sh.z },
        Rule("polso in linea", nil, 0...5) { $0.wrist() }
    ]
    rules += chLieRules(L)
    return Move(id: "bench_barbell_reverse_grip", title: "Panca a presa inversa per tricipiti", primary: [.tricipiti], secondary: [.petto, .spalle], cam: Cam(az: 58, el: 28), rest: 1, frames: 28,
        pose: { t in
            var p = L.base()
            let c = bar(t)
            let e = lerp(e0, e1, smooth01(t))
            p.arms { s in .grip(c + V3(s * half, 0, 0), pole: V3(s * e.x, e.y, e.z)) }
            return p
        },
        props: { k, _ in
            var q = Props(); chBenchProps(&q, L)
            q.barbell((k.L.grip + k.R.grip) / 2, half: 80, plate: 16, collar: 65.5)
            for s: Float in [1, -1] { ch4Thumb(&q, k, s, V3(s, 0, 0)) }
            return q
        },
        rules: rules, covers: ["fx_reverse_triceps_bench_press"], note: ch4Src("presa supina stretta, gomiti vicini al busto, asta sulla parte bassa del petto"))
}

/// Trazioni a presa mista: la sinistra prona, la destra supina.
private func ch4MixedChin() -> Move {
    let barY: Float = 225, half: Float = 23
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.pitch = lerp(0, -10, t); p.lum = V3(-3, 0, 0); p.tho = V3(-2, 0, 0); p.neck = V3(lerp(0, -3, t), 0, 0)
        p.shrug = lerp(1.5, -1.5, t)
        p.legs { s in .fk(dirS(lerp(-4, 4, t), out: 3, side: s), dirS(lerp(-26, -22, t), out: 1, side: s), V3(0, -0.8, -0.35)) }
        let reach = Dim.ua + Dim.fa + Dim.grip - 0.15
        p.arms { s in .grip(V3(s * half, barY, 0), pole: V3(s * 0.8, -0.25, lerp(0.5, 0.35, t))) }
        p.grips { _ in V3(1, 0, 0) }
        p.root = V3(0, 90, 0)
        for _ in 0..<12 {
            let k = solve(p)
            let dx = k.L.sh.x - half, low = barY - (reach * reach - dx * dx - k.L.sh.z * k.L.sh.z).squareRoot() - k.L.sh.y
            let hi = barY + 2.5 - k.head.pt(V3(0, 7, 8)).y
            p.root.y += lerp(low, hi, t) * 0.9
            p.root.z += (lerp(0, -9.5, smooth01(t)) - k.L.sh.z) * 0.9
        }
        return p
    }
    return Move(id: "chin_up_mixed_grip", title: "Trazioni a presa mista", primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 196, el: 6), rest: 1, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props(); q.highBar(V3(0, barY, 0), half: 58)
            ch4Thumb(&q, k, 1, V3(-1, 0, 0)); ch4Thumb(&q, k, -1, V3(-1, 0, 0))
            return q
        },
        rules: [
            Rule("braccia distese in basso", 0, 168...180) { $0.elbow() },
            Rule("mento sopra la sbarra (cm)", 1, 1...6) { $0.chin.y - barY },
            Rule("presa / larghezza spalle", nil, 1.05...1.25) { $0.gripWidth },
            Rule("gomiti scesi verso i fianchi alla fine", 1, 0...75) { $0.armLift() },
            Rule("corpo verticale, senza slancio", nil, 0...16) { $0.trunk },
            Rule("sbarra davanti al collo, non dentro (cm)", nil, 0.2...60) { $0.gap(V3(0, barY, 0), 1.5, [G.torso, G.head]) }
        ],
        covers: ["fx_mixed_grip_chin"], note: ch4Src("una mano prona e una supina, petto verso la sbarra, mento sopra"))
}

/// Body-up: plank inclinato con le mani su una sbarra bassa, la fronte va alla sbarra piegando i gomiti.
private func ch4BodyUp() -> Move {
    let c = ChPush()
    let aLow: Float = 24
    let k0 = solve(chPlank(c, aLow))
    let bar = k0.head.pt(V3(0, 15, 8)) + V3(0, -4.5, 4)
    var top = aLow
    for _ in 0..<60 {
        let sh = solve(chPlank(c, top)).L.sh
        let dx = sh.x - 17
        let dist = (pow(sh.y - bar.y, 2) + pow(sh.z - bar.z, 2) + dx * dx).squareRoot()
        let want = (Dim.ua * Dim.ua + (Dim.fa + Dim.grip) * (Dim.fa + Dim.grip) - 2 * Dim.ua * (Dim.fa + Dim.grip) * cos(rad(170))).squareRoot()
        top += (want - dist) * 0.45
    }
    func pose(_ t: Float) -> Pose {
        var p = chPlank(c, lerp(aLow, top, t)); p.grips { _ in V3(1, 0, 0) }
        p.arms { s in .grip(V3(s * 17, bar.y, bar.z), pole: V3(s * 0.2, -1, 0.15)) }
        return p
    }
    return Move(id: "body_up", title: "Body-up", primary: [.tricipiti], secondary: [.addome], cam: Cam(az: 68, el: 12), rest: 0, frames: 28,
        pose: pose,
        props: { _, _ in
            var q = Props(); q.mat(z0: -30, z1: 180, half: 36)
            q.cap(V3(-44, bar.y, bar.z), V3(44, bar.y, bar.z), 1.6)
            for x: Float in [-44, 44] { q.box(V3(x, (bar.y + 2) / 2, bar.z), V3(2.6, (bar.y + 2) / 2, 2.6), round: 0.6); q.box(V3(x, 2, bar.z), V3(3, 2, 18), round: 0.8) }
            return q
        },
        rules: [
            Rule("corpo in linea: anca", nil, 172...180) { $0.hip() },
            Rule("schiena neutra", nil, -8...6) { $0.spine },
            Rule("braccia distese in alto", 1, 165...180) { $0.elbow() },
            Rule("gomiti piegati in basso", 0, 35...95) { $0.elbow() },
            Rule("gomiti stretti, non in fuori (cm oltre la spalla)", nil, -5...8) { $0.s.L.el.x - $0.s.L.sh.x },
            Rule("fronte vicina alla sbarra in basso (cm)", 0, 0...6) { o in o.gap(V3(0, bar.y, bar.z), 1.6, [G.head]) },
            Rule("mani ferme (cm)", nil, -0.3...0.3) { length($0.s.L.grip - V3(17, bar.y, bar.z)) },
            chToeRule()
        ],
        covers: ["fx_body_up"], note: ch4Src("corpo rigido, gomiti stretti, la fronte va verso la sbarra"))
}

/// Pushdown a braccia tese sdraiato sulla panca inclinata, cavo alto dietro la testa.
private func ch4InclinePushdown() -> Move {
    let L = chInc, gx: Float = 21
    let pulley = V3(0, 196, -112)
    let reach = (Dim.ua * Dim.ua + chForeGrip * chForeGrip - 2 * Dim.ua * chForeGrip * cos(rad(168))).squareRoot()
    func pose(_ t: Float) -> Pose {
        var p = L.base()
        let from = normalize(V3(0, 0.96, -0.28)), to = normalize(-L.u * 0.90 + L.n * 0.44)
        for _ in 0..<4 {
            let k = solve(p)
            let d = slerpDir(from, to, smooth01(t))
            for s: Float in [1, -1] {
                let sh = k.arm(s).sh, dx = s * gx - sh.x
                let h = V3(s * gx, sh.y, sh.z) + d * max(0, reach * reach - dx * dx).squareRoot()
                let arm = Arm.grip(h, pole: V3(s, -0.3, 0))
                if s > 0 { p.armL = arm } else { p.armR = arm }
            }
        }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    var rules: [Rule] = [
        Rule("braccia quasi tese per tutta la corsa", nil, 160...176) { $0.elbow() },
        Rule("partenza con le braccia sopra la testa (cm sopra la spalla)", 0, 45...62) { $0.gripC.y - $0.s.L.sh.y },
        Rule("arrivo ai fianchi (cm di distanza dal bacino lungo il corpo)", 1, -8...14) { o in dot(o.gripC - o.s.pelvis.o, L.u) },
        Rule("mani sopra le cosce, non dentro (cm)", 1, 0...30) { o in (-8...8).map { o.gap(o.gripC + V3(Float($0) * 3, 0, 0), 1.4, [G.torso, G.tL, G.tR]) }.min()! },
        Rule("polso in linea", nil, 0...6) { $0.wrist() },
        Rule("cavo libero dal corpo (cm)", nil, 0.3...200) { chCableAir($0) }
    ]
    rules += chLieRules(L)
    return Move(id: "pushdown_cable_incline", title: "Pushdown inclinato ai cavi", primary: [.schiena], cam: Cam(az: 74, el: 10), rest: 0, frames: 28,
        pose: pose,
        props: { k, _ in
            var q = Props(); chBenchProps(&q, L)
            let g = (k.L.grip + k.R.grip) / 2
            q.cap(g - V3(30, 0, 0), g + V3(30, 0, 0), 1.4)
            q.pulley(pulley, column: V3(0, 0, pulley.z - 8), height: 205)
            q.cable(pulley, g)
            return q
        },
        rules: rules, covers: ["fx_cable_incline_pushdown"], note: ch4Src("braccia quasi tese, dalla testa alle cosce, schiena appoggiata"))
}

/// Iron cross ai cavi alti: braccia quasi tese, dai lati fino a incrociare le mani davanti, in basso.
private func ch4CableIronCross() -> Move {
    let reach = (Dim.ua * Dim.ua + chForeGrip * chForeGrip - 2 * Dim.ua * chForeGrip * cos(rad(166))).squareRoot()
    func pose(_ t: Float) -> Pose {
        var p = chStand(8)
        for _ in 0..<4 {
            let k = solve(p)
            for s: Float in [1, -1] {
                var d = slerpDir(normalize(V3(1, 0.06, 0.02)), normalize(V3(-0.4, -0.74, 0.54 + s * 0.09)), smooth01(t)); d.x *= s
                let arm = Arm.grip(k.arm(s).sh + d * reach, pole: V3(s * 0.7, -0.1, -0.7))
                if s > 0 { p.armL = arm } else { p.armR = arm }
            }
        }
        p.grips { _ in V3(0, 0.3, 1) }
        return p
    }
    let at = V3(96, 188, -10)
    return Move(id: "iron_cross_cable", title: "Iron cross ai cavi", primary: [.petto], cam: Cam(az: 22, el: 12), rest: 0, frames: 28,
        pose: pose,
        props: { k, _ in
            var q = Props()
            for s: Float in [1, -1] {
                let g = k.arm(s).grip, ax = k.arm(s).hand.r.columns.0, a = V3(s * at.x, at.y, at.z)
                q.handle(g - ax * 6, g + ax * 6)
                q.pulley(a, column: V3(a.x + s * 6, 0, a.z), height: 198)
                q.cable(a, g)
            }
            return q
        },
        rules: [
            Rule("braccia quasi tese per tutta la corsa", nil, 158...176) { $0.elbow() },
            Rule("partenza con le braccia aperte all'altezza delle spalle (cm)", 0, -2...9) { $0.s.L.grip.y - $0.s.L.sh.y },
            Rule("arrivo in basso (cm sotto la spalla)", 1, -52 ... -34) { $0.s.L.grip.y - $0.s.L.sh.y },
            Rule("le mani si incrociano oltre la linea mediana (cm)", 1, -10 ... -1) { $0.s.L.grip.x },
            Rule("le mani non si urtano: distanza fra i pugni (cm)", nil, 8.5...200) { length($0.s.L.grip - $0.s.R.grip) },
            Rule("busto appena inclinato, non in avanti (gradi)", nil, 0...14) { $0.trunk },
            Rule("cavi liberi dal corpo (cm)", nil, 0.3...200) { chCableAir($0) }
        ],
        covers: ["fx_cable_iron_cross"], load: 0, note: ch4Src("braccia quasi tese, discesa ad arco, mani incrociate in basso"))
}

/// Appoggia a terra tronco e testa (stesso criterio dei sit-up del gruppo addome).
private func ch4Settle(_ p: inout Pose) {
    for _ in 0..<4 {
        var b = Build(); let k = solve(p); b.body(k)
        var low: Float = 1e4
        for z in stride(from: Float(-80), through: 20, by: 2) {
            for x: Float in [-8, 0, 8] {
                var y: Float = -20
                while y < 120, bodyDist(b, V3(x, y, z), groups: [G.torso, G.head]) > 0 { y += 0.5 }
                if y < 120 { low = min(low, y) }
            }
        }
        if low < 1e3 { p.root.y -= low - 0.2 }
    }
}

/// Sit-up Janda: piedi tenuti sotto un appoggio, glutei contratti, mani al petto, si srotola fino a seduti.
private func ch4Janda() -> Move {
    let footZ: Float = 56
    func pose(_ t: Float) -> Pose {
        let u = smooth01((t - 0.1) / 0.9), c = smooth01(t * 1.7)
        var p = Pose()
        p.root = V3(0, 12, 0); p.pitch = lerp(-93, -24, u)
        p.lum = V3(lerp(4, 18, c), 0, 0); p.tho = V3(lerp(0, 18, c), 0, 0); p.neck = V3(lerp(8, 6, t), 0, 0)
        ch4Settle(&p)
        p.legs { s in .ik(V3(s * 11, Dim.ankleY, footZ), pole: V3(s * 0.1, 1, 0), toe: V3(s * 0.12, 0, 1)) }
        let k = solve(p)
        p.armL = .palm(k.chest.pt(V3(-6, 11, 15)), pole: k.chest.dir(V3(0.7, -0.7, 0.1)), hand: k.chest.dir(V3(-1, 0.5, -0.15)))
        p.armR = .palm(k.chest.pt(V3(6, 9, 18)), pole: k.chest.dir(V3(-0.7, -0.7, 0.1)), hand: k.chest.dir(V3(1, 0.6, -0.15)))
        return p
    }
    return Move(id: "sit_up_janda", title: "Sit-up Janda", primary: [.addome], cam: Cam(az: 70, el: 11), rest: 0.5, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props(); q.mat(z0: -85, z1: 80)
            // rullo sopra il collo del piede, su due montanti
            let at = k.lL.an + V3(-k.lL.an.x, 8.5, 5)
            q.roller(at, half: 24, r: 4.4)
            for s: Float in [-1, 1] { q.box(V3(s * 26, (at.y) / 2, at.z), V3(2.2, at.y / 2, 2.2), round: 0.6); q.box(V3(s * 26, 1.5, at.z), V3(4, 1.5, 12), round: 0.6) }
            return q
        },
        rules: [
            Rule("busto dall'orizzontale in cima (gradi)", 1, 66...92) { o in let v = o.s.chest.pt(V3(0, 20, 0)) - o.s.pelvis.o; return asin(v.y / length(v)) * 180 / .pi },
            Rule("flessione della colonna (voluta)", 1, 22...45) { $0.spine },
            Rule("ginocchia piegate", nil, 55...110) { $0.knee() },
            Rule("piedi fermi a terra (quota caviglia)", nil, 7.5...9) { $0.s.lL.an.y },
            Rule("glutei a terra (quota del bacino, cm)", nil, 7...14) { $0.s.pelvis.o.y },
            Rule("braccia al petto (cm dal torace)", nil, 8...24) { $0.onChest($0.gripC).z }
        ],
        covers: ["fx_janda_sit_up"], note: ch4Src("piedi bloccati, mani sul petto, si sale srotolando fino a seduti"))
}

/// Curl a un braccio in piedi, con il braccio appoggiato sullo schienale della panca inclinata.
private func ch4InclineStandingCurl() -> Move {
    let elev: Float = 32
    func base() -> Pose {
        var p = Pose()
        p.legs { s in .ik(V3(s * 14, Dim.ankleY, -14), pole: V3(s * 0.15, 0, 1), toe: V3(s * 0.14, 0, 1)) }
        p.root = V3(0, 86, -16); p.pitch = 26; p.lum = V3(3, 0, 0); p.tho = V3(4, 0, 0); p.neck = V3(-16, 0, 0); p.protract = 1.5
        return p
    }
    let u = dirS(elev, out: 4, side: 1)
    let top: V3 = {
        var q = base(); q.armL = .fk(u, dirS(elev + 11, out: 2, side: 1))
        let k = solve(q), m = lerp(k.L.sh, k.L.el, 0.75), n = normalize(V3(0, sin(rad(elev)), cos(rad(elev))))
        let c = m - n * 6
        return V3(-23, c.y - 4, c.z - 4)
    }()
    func pose(_ t: Float) -> Pose {
        var p = base()
        let th = lerp(elev + 11, 148, smooth01(t))
        p.armL = .fk(u, dirS(th, out: 2, side: 1))
        p.gripAxisL = V3(1, 0, 0)
        let k = solve(p)
        // la mano libera tiene il fianco dello schienale
        p.armR = .grip(top, pole: V3(-1, -0.2, -0.5))
        return p
    }
    let k0 = solve(pose(0))
    let along = normalize(k0.L.el - k0.L.sh)
    let nUp = normalize(V3(0, sin(rad(elev)), cos(rad(elev))))
    let mid = lerp(k0.L.sh, k0.L.el, 0.75)
    var dist: Float = 3
    var b0 = Build(); b0.body(k0)
    while dist < 10, (0...8).map({ bodyDist(b0, mid - nUp * dist + along * (Float($0) - 4) * 1.4, groups: [G.uL]) }).min()! < -0.8 { dist += 0.1 }
    let face = mid - nUp * dist
    return Move(id: "curl_dumbbell_incline_standing", title: "Curl a un braccio sopra la panca inclinata", primary: [.bicipiti], cam: Cam(az: 66, el: 12), rest: 0.6, frames: 28,
        pose: pose,
        props: { k, _ in
            var q = Props()
            // lo schienale inclinato, visto dal lato della testa, con il montante e il sedile dietro
            let up = -along
            let centre = V3(0, face.y, face.z) - along * 4
            q.pad(centre, normal: nUp, up: up, halfLong: 22, halfWide: 24)
            let f = q.label()
            let post = centre - nUp * 9
            q.box(V3(0, post.y / 2, post.z), V3(3, post.y / 2, 3), round: 0.6, label: f)
            q.box(V3(0, 2.2, post.z + 14), V3(22, 2.2, 3), round: 0.8, label: f)
            q.box(V3(0, 40, post.z + 34), V3(13, 3.5, 16), round: 2.4)
            q.box(V3(0, 18, post.z + 34), V3(2.8, 18, 2.8), round: 0.6, label: f)
            q.box(V3(0, 2.2, post.z + 24), V3(3, 2.2, 16), round: 0.8, label: f)
            q.dumbbell(k.L.grip, axis: k.L.hand.r.columns.0, half: 11, r: 5.4)
            ch4Thumb(&q, k, 1, V3(1, 0, 0))
            return q
        },
        rules: [
            Rule("braccio appoggiato allo schienale (cm)", nil, -1.5...0.5) { o in (0...8).map { bodyDist(o.b, face + along * (Float($0) - 4) * 1.4, groups: [G.uL]) }.min()! },
            Rule("braccio fermo, inclinato in avanti (gradi dalla verticale)", nil, 24...40) { angle($0.s.L.el - $0.s.L.sh, V3(0, -1, 0)) },
            Rule("braccio disteso in basso", 0, 160...178) { $0.elbow(1) },
            Rule("gomito chiuso in alto", 1, 50...75) { $0.elbow(1) },
            Rule("schiena neutra", nil, -8...10) { $0.spine },
            Rule("manubrio sollevato da terra in basso (cm)", 0, 20...90) { $0.s.L.grip.y - 5.4 },
            Rule("polso in linea", nil, 0...6) { $0.wrist(1) }
        ],
        covers: ["fx_standing_one_arm_dumbbell_curl_over_incline_bench"], note: ch4Src("braccio sullo schienale, si piega solo il gomito, presa supina"))
}

/// Flessione del collo da supino, testa oltre il bordo della panca, disco sulla fronte.
private func ch4NeckPlate() -> Move {
    let L = chFlat
    let k0 = solve(L.base())
    let edge = k0.chest.pt(V3(0, 22, 0)).z
    func pose(_ t: Float) -> Pose {
        var p = L.base()
        p.neck = V3(lerp(-14, 34, smooth01(t)), 0, 0)
        for _ in 0..<2 {
            let k = solve(p)
            let c = k.head.pt(V3(0, 18, 12))
            p.arms { s in .grip(c + k.head.dir(V3(s * 14.5, 0, 1.5)), pole: V3(s, -0.5, 0.4)) }
        }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    return Move(id: "neck_flexion_plate_lying", title: "Rinforzo del collo supino con disco", primary: [], cam: Cam(az: 76, el: 12), rest: 1, frames: 28,
        pose: pose,
        props: { k, _ in
            var q = Props(); q.bench(z0: edge, z1: edge + 104, top: L.top)
            q.disc(k.head.pt(V3(0, 18, 12.6)), axis: k.head.dir(V3(0, 0, 1)), r: 11, thick: 1.8)
            return q
        },
        rules: [
            Rule("scapole sulla panca (cm)", nil, -1.6...0.1) { L.gap($0.b, $0.s.chest.pt(V3(0, 14, 0)), x: 9) },
            Rule("testa oltre il bordo (cm)", nil, 4...30) { edge - $0.s.head.pt(V3(0, 14, 0)).z },
            Rule("mento verso il petto in alto (gradi del collo)", 1, 24...45) { $0.headTilt },
            Rule("disco sulla fronte (cm)", nil, -1.0...1.5) { o in o.gap(o.s.head.pt(V3(0, 18, 12.6)), 1.8, [G.head]) },
            Rule("braccia che accompagnano senza spingere: gomiti piegati", nil, 40...150) { $0.elbow() }
        ],
        covers: ["fx_lying_face_up_plate_neck_resistance"], note: ch4Src("testa oltre il bordo, movimento controllato del solo collo, le mani tengono il disco"))
}

private func chFourthB() -> [Move] {
    [ch4ReverseBench(), ch4MixedChin(), ch4BodyUp(), ch4InclinePushdown(), ch4CableIronCross(),
     ch4Janda(), ch4InclineStandingCurl(), ch4NeckPlate()] + chFourthC()
}

// MARK: quarto giro, terza parte

/// Tirata alta sumo: dal bilanciere a terra fino al mento, gomiti alti.
private func ch4SumoHighPull() -> Move {
    let gx: Float = 12, half: Float = 34, plate: Float = 22.5
    let z: Float = 14.5
    func pose(_ t: Float) -> Pose {
        let u = smooth01(t / 0.6), a = smooth01((t - 0.5) / 0.5)
        var p = Pose()
        p.legs { s in .ik(V3(s * half, Dim.ankleY, 0), pole: V3(s * 0.75, 0, 0.66), toe: V3(s * 0.62, 0, 0.79)) }
        p.root = V3(0, lerp(54, 89, u), lerp(-15.1, -1, u)); p.pitch = lerp(52, 0, u)
        p.lum = V3(lerp(-3, 0, u), 0, 0); p.neck = V3(lerp(-32, -2, u), 0, 0)
        // in basso il bacino si regola perché le braccia siano tese col disco a terra
        var bp = Pose(); bp.root = V3(0, 54, -15.1); bp.pitch = 52; bp.lum = V3(-3, 0, 0); bp.neck = V3(-32, 0, 0)
        let reach = (Dim.ua * Dim.ua + chForeGrip * chForeGrip - 2 * Dim.ua * chForeGrip * cos(rad(172))).squareRoot()
        let s0 = solve(bp).L.sh
        func drop(_ sh: V3, _ bz: Float) -> Float { max(0, reach * reach - (sh.x - gx) * (sh.x - gx) - (sh.z - bz) * (sh.z - bz)).squareRoot() - 0.25 }
        p.root.y += (plate + drop(s0, z) - s0.y) * (1 - u)
        let k = solve(p)
        let y0 = plate
        let bump = z + 6 * sin(.pi * min(1, t / 0.5))
        let hang = k.L.sh.y - drop(k.L.sh, bump)
        let by = t < 0.55 ? max(y0, hang) : lerp(max(y0, hang), k.L.sh.y - 3, a)
        let bz = bump + lerp(0, 5, a)
        p.arms { s in .grip(V3(s * gx, by, bz), pole: V3(s * 1, lerp(0.0, 0.75, a), lerp(-0.1, -0.1, a))) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    return Move(id: "sumo_deadlift_high_pull", title: "Tirata alta sumo", primary: [.spalle], secondary: [.schiena, .glutei], cam: Cam(az: 24, el: 8), rest: 1, frames: 34,
        pose: pose,
        props: { k, _ in var q = Props(); q.barbell((k.L.grip + k.R.grip) / 2, half: 78, plate: plate, collar: 62); return q },
        rules: [
            Rule("in partenza il bilanciere è a terra (cm)", 0, -0.5...0.8) { $0.gripC.y - plate },
            Rule("braccia tese in partenza", 0, 165...180) { $0.elbow() },
            Rule("mani dentro le ginocchia in partenza (cm per lato)", 0, 6...45) { $0.s.lL.kn.x - $0.s.L.grip.x },
            Rule("schiena neutra", nil, -10...8) { $0.spine },
            Rule("busto eretto in cima (gradi)", 1, 0...6) { $0.trunk },
            Rule("ginocchia distese in cima", 1, 165...180) { $0.knee() },
            Rule("bilanciere all'altezza delle clavicole (cm sotto la spalla)", 1, -8...4) { $0.gripC.y - $0.s.L.sh.y },
            Rule("gomiti sopra le mani in cima (cm)", 1, 3...30) { $0.s.L.el.y - $0.s.L.grip.y },
            Rule("asta vicina al corpo ma fuori (cm)", nil, 0.0...40) { o in o.gap(o.gripC, 1.4, [G.torso, G.head]) }
        ],
        covers: ["sumo_deadlift_high_pull"], load: 30, note: ch4Src("stacco sumo che prosegue nella tirata al mento con i gomiti alti"))
}

/// Press around: spinta a un braccio al cavo, la mano supera la linea mediana.
private func ch4PressAround() -> Move {
    let pl = V3(92, 132, -58)
    func pose(_ t: Float) -> Pose {
        let u = smooth01(t)
        var p = Pose(); p.stand(half: 14, out: 10, soft: 5)
        p.tho = V3(2, -8 * u, 0)
        for _ in 0..<2 {
            let k = solve(p)
            let from = k.L.sh + V3(15, -13, 16), to = V3(-9, k.L.sh.y - 9, k.L.sh.z + 54.5)
            let mid = k.L.sh + V3(17, -10, 30)
            let h = lerp(lerp(from, mid, u), lerp(mid, to, u), u)
            p.armL = .grip(h, pole: V3(0.35, -0.5, -0.8))
            p.armR = .palm(k.pelvis.pt(V3(-19, 14, 2)), pole: V3(-1, 0, -0.3), hand: V3(0.6, -0.5, 0.3))
        }
        p.gripAxisL = V3(0, 1, 0.1)
        return p
    }
    return Move(id: "press_around_cable", title: "Press around al cavo", primary: [.petto], secondary: [.spalle, .tricipiti], cam: Cam(az: 34, el: 18), rest: 1, frames: 28,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.pulley(pl, column: V3(pl.x + 9, 0, pl.z - 2), height: 150)
            q.handle(k.L.grip - V3(0, 6, 0), k.L.grip + V3(0, 6, 0))
            q.cable(pl, k.L.grip)
            return q
        },
        rules: [
            Rule("partenza: gomito piegato accanto al busto", 0, 45...95) { $0.elbow(1) },
            Rule("braccio quasi disteso in fondo", 1, 150...176) { $0.elbow(1) },
            Rule("la mano supera la linea mediana (cm)", 1, -18 ... -4) { $0.s.L.grip.x },
            Rule("mano all'altezza del petto (cm sotto la spalla)", 1, -18 ... -4) { $0.s.L.grip.y - $0.s.L.sh.y },
            Rule("busto eretto", nil, 0...8) { $0.trunk },
            Rule("cavo libero dal corpo (cm)", nil, 0.3...200) { chCableAir($0) }
        ],
        covers: ["cable_press_around"], load: 0, note: ch4Src("spinta a un braccio che finisce oltre la linea mediana, busto quasi fermo"))
}

/// Declinata: distensione a presa stretta, poi estensione alla fronte, stesso bilanciere.
private func ch4DeclineCombo() -> Move {
    let L = chDec, half: Float = 15
    var b = Build(); let s0 = solve(L.base()); b.body(s0)
    let sh = s0.L.sh
    let cz = s0.chest.pt(V3(0, 7, 11)).z
    var lowY = s0.chest.o.y + 34
    while barGap(b, V3(0, lowY, cz)) > 0.02 && lowY > 10 { lowY -= 0.02 }
    let reach = (Dim.ua * Dim.ua + chForeGrip * chForeGrip - 2 * Dim.ua * chForeGrip * cos(rad(169))).squareRoot()
    var top = V3(0, sh.y + reach, sh.z)
    for _ in 0..<4 {
        var pr = L.base(); pr.arms { s in .grip(V3(s * half, top.y, top.z), pole: V3(s * 0.15, 0.3, 1)) }
        let q = solve(pr).L.sh, dx = half - q.x
        top = V3(0, q.y + max(0, reach * reach - dx * dx).squareRoot(), q.z)
    }
    let chest = V3(0, lowY, cz)
    let head = s0.head.pt(V3(0, 17, 0))
    let skull = V3(0, head.y + 14, head.z - 4)
    func pose(_ t: Float) -> Pose {
        var p = L.base()
        let q = (t - floor(t)) * 4
        let i = Int(q) % 4, u = smooth01(q - floor(q))
        let keys = [top, chest, top, skull]
        var c = lerp(keys[i], keys[(i + 1) % 4], u)
        // nell'estensione il bilanciere percorre un arco attorno al gomito, senza tagliare verso la spalla
        if i >= 2 { let w = i == 2 ? u : 1 - u; c.y += 7 * sin(.pi * w) * 0.6; c.z -= 5 * sin(.pi * w) }
        // il polo del gomito passa da spinta a estensione attorno al punto alto, senza scatti
        let press: Float = q < 2 ? 1 - smooth01((q - 1.6) / 0.8) + smooth01((0.4 - q) / 0.8) * 0 : smooth01((q - 3.6) / 0.8)
        p.arms { s in .grip(V3(s * half, c.y, c.z), pole: lerp(V3(s * 0.15, 0.3, 1), V3(s * 0.45, -0.6, 0.75), press)) }
        return p
    }
    var m = Move(id: "skull_crusher_decline_close_grip_press", title: "Panca stretta declinata con estensione alla fronte", primary: [.tricipiti], secondary: [.petto, .spalle], cam: Cam(az: 70, el: 14), rest: 0.75, frames: 56,
        pose: pose,
        props: { k, _ in
            var q = Props(); chBenchProps(&q, L)
            q.barbell((k.L.grip + k.R.grip) / 2, half: 66, plate: 13, collar: 51.5)
            return q
        },
        rules: [
            Rule("in cima braccia distese", 0, 162...180) { $0.elbow() },
            Rule("asta al petto nella distensione (cm)", 0.25, -0.2...0.3) { barGap($0.b, $0.gripC) },
            Rule("gomiti piegati alla fronte", 0.75, 45...85) { $0.elbow() },
            Rule("asta vicina alla fronte senza toccarla (cm)", 0.75, 1...12) { o in o.gap(o.gripC, 1.4, [G.head]) },
            Rule("asta mai dentro la testa (cm)", nil, 0.5...200) { o in o.gap(o.gripC, 1.4, [G.head]) },
            Rule("presa stretta / larghezza spalle", nil, 0.65...0.95) { $0.gripWidth },
            Rule("polso in linea", nil, 0...8) { $0.wrist() }
        ],
        covers: ["fx_decline_close_grip_bench_to_skull_crusher"], note: ch4Src("presa stretta: una spinta dal petto, poi un'estensione verso la fronte"))
    m.loop = true; m.seconds = 4.5
    return m
}

private func chFourthC() -> [Move] { [ch4SumoHighPull(), ch4PressAround(), ch4DeclineCombo()] + chFourthD() }

// MARK: quarto giro, quarta parte

/// Abbassa o alza la posa finché il punto più basso di busto, bacino e cosce tocca il pavimento.
private func ch4Lowest(_ p: inout Pose, _ groups: Set<Int32>, to y0: Float = 0) {
    for _ in 0..<3 {
        var b = Build(); let k = solve(p); b.body(k)
        var low: Float = 1e4
        for z in stride(from: Float(-80), through: 90, by: 3) {
            for x: Float in [-24, -14, -6, 0, 6, 14, 24] {
                var y: Float = -30
                while y < 60, bodyDist(b, V3(x, y, z), groups: groups) > 0 { y += 0.6 }
                if y < 60 { low = min(low, y) }
            }
        }
        if low < 1e3 { p.root.y -= low - y0 }
    }
}

/// Dal piegamento al plank laterale: in cima si ruota sul fianco e il braccio libero va al soffitto.
private func ch4PushUpSidePlank() -> Move {
    var c = ChPush(); c.halfX = 25
    let base = chPushup(id: "push_up_base", title: "", c, covers: [])
    let top = base.pose(1)
    let kt = solve(top)
    let hand = kt.L.wr, sh0 = kt.L.sh
    func pose(_ t: Float) -> Pose {
        // prima la spinta, poi la rotazione: l'animazione torna indietro da sola
        let tt = max(0, min(1, (t - 0.26) / 0.74))
        let turn = (tt + smooth01(tt)) / 2
        if t <= 0.26 { return base.pose(smooth01(t / 0.26)) }
        var p = top
        let target = sh0 + V3(-3 * turn, -0.5 * turn, 0)
        // rotazione sul fianco (rollio) e poi inclinazione attorno all'asse orizzontale, perché i piedi restino a terra
        func orient(_ tilt: Float) {
            let m = rotX(tilt) * rotZ(-82 * turn) * rotX(top.pitch)
            let c0 = m.columns.0
            p.yaw = atan2(-c0.z, c0.x) * 180 / .pi
            p.roll = asin(max(-1, min(1, c0.y))) * 180 / .pi
            p.pitch = atan2(-m.columns.2.y, m.columns.1.y) * 180 / .pi
            p.root = top.root; p.root += target - solve(p).L.sh
        }
        func legs() {
            let spin = solve(p).pelvis.r * solve(top).pelvis.r.transpose
            p.legs { s in
                let l = solve(top).leg(s)
                return .fk(spin * normalize(l.kn - l.hip), spin * normalize(l.an - l.kn), spin * V3(0, -0.97, 0.22))
            }
        }
        var tilt: Float = 0
        for _ in 0..<30 {
            orient(tilt); legs()
            let f = solve(p)
            let toes = [V3(0, 17, -Dim.ankleY), V3(0, 13, -Dim.ankleY - 0.8)]
            let low = toes.map { min(f.lL.foot.pt($0).y, f.lR.foot.pt($0).y) }.min()!
            tilt -= (low - lerp(0.2, 1.5, turn)) * 0.3
        }
        p.armL = .palm(hand - V3(0, 0, 0), pole: V3(0.7 * (1 - turn), 0.4, -0.7), hand: V3(turn * 0.8, -0.04, 1))
        // il braccio libero parte esattamente dalla posa a terra e sale con un arco continuo
        if case .palm(let w0, let pole0, let hand0) = top.armR {
            let v0 = w0 - kt.R.sh, u = smooth01(turn)
            let mid = V3(-1, -0.15, 0.05), high = V3(0, 1, 0.02)
            let dir = slerpDir(slerpDir(normalize(v0), normalize(mid), min(1, u * 2)), normalize(high), max(0, u * 2 - 1))
            // il piano del gomito parte da quello della posa a terra e finisce all'indietro
            let bend0 = perp(kt.R.el - (kt.R.sh + kt.R.wr) / 2, normalize(v0), V3(0, 0, -1))
            let back = slerpDir(bend0, V3(0, 0, -1), u) * 0.07
            let uu = dir + back, ff = dir - back
            p.armR = .fkOpen(normalize(uu), normalize(ff), slerpDir(normalize(hand0), dir, u))
            _ = pole0
        }
        return p
    }
    var m = Move(id: "push_up_to_side_plank", title: "Piegamento con rotazione in plank laterale", primary: [.petto], secondary: [.addome, .spalle, .tricipiti], cam: Cam(az: 74, el: 12), rest: 1, frames: 36,
        pose: pose,
        props: { _, _ in var q = Props(); q.mat(z0: -30, z1: 150, half: 44); return q },
        rules: [
            Rule("in basso il petto vicino a terra (cm delle spalle)", 0, 8...24) { $0.s.L.sh.y },
            Rule("sul fianco il petto guarda di lato (gradi dall'orizzontale)", 1, 0...30) { o in abs(asin(o.s.chest.r.columns.2.y) * 180 / .pi) },
            Rule("braccio libero verso il soffitto (gradi dalla verticale)", 1, 0...15) { o in angle(o.s.R.wr - o.s.R.sh, V3(0, 1, 0)) },
            Rule("braccio d'appoggio teso", 1, 165...180) { $0.elbow(1) },
            Rule("corpo in linea: anca", nil, 170...180) { $0.hip() },
            Rule("mano d'appoggio ferma (cm)", nil, -0.3...1.5) { length($0.s.L.wr - hand) }
        ],
        covers: ["fx_push_up_to_side_plank"], note: ch4Src("piegamento, poi rotazione sul fianco con un braccio al soffitto e ritorno"))
    m.feetMove = true; m.seconds = 2.8
    return m
}

/// Camminata del granchio: seduti col bacino sollevato, mani dietro, si alternano mano e piede opposti.
private func ch4CrabWalk() -> Move {
    func pose(_ t: Float) -> Pose {
        let w = sin(2 * .pi * t)
        let a = max(0, w), b = max(0, -w)     // a: mano sinistra e piede destro
        var p = Pose()
        p.root = V3(0, 29, 0); p.pitch = -48; p.lum = V3(-4, 0, 0); p.tho = V3(-4, 0, 0); p.neck = V3(34, 0, 0)
        p.legs { s in
            let lift = s > 0 ? b : a
            return .ik(V3(s * 13, Dim.ankleY + 11 * lift, 56 + 6 * lift), pole: V3(s * 0.1, 1, 0.1), toe: V3(s * 0.1, -0.12 * lift, 1))
        }
        for s: Float in [1, -1] {
            let lift = s > 0 ? a : b
            let sh = solve(p).arm(s).sh
            let h = V3(s * 24, 3 + 7.5 * lift, sh.z - 8.5)
            let arm = Arm.palm(h, pole: V3(s * 0.25, 0.15, -1), hand: V3(s * 0.25, 0, -1))
            if s > 0 { p.armL = arm } else { p.armR = arm }
        }
        return p
    }
    var m = Move(id: "crab_walk", title: "Camminata del granchio", primary: [.tricipiti], secondary: [.spalle, .glutei], cam: Cam(az: 66, el: 14), rest: 0.25, frames: 28,
        pose: pose,
        props: { _, _ in var q = Props(); q.mat(z0: -90, z1: 90); return q },
        rules: [
            Rule("bacino sollevato da terra (cm)", nil, 18...45) { $0.s.pelvis.o.y - 9 },
            Rule("mani dietro le spalle (cm)", nil, 4...30) { min($0.s.L.sh.z - $0.s.L.wr.z, $0.s.R.sh.z - $0.s.R.wr.z) },
            Rule("ginocchia piegate", nil, 60...125) { min($0.knee(1), $0.knee(-1)) },
            Rule("si solleva la mano sinistra (cm)", 0.25, 6...25) { $0.s.L.wr.y - $0.s.R.wr.y },
            Rule("insieme al piede destro (cm)", 0.25, 8...20) { $0.s.lR.an.y - $0.s.lL.an.y },
            Rule("gomiti piegati solo quanto serve al passo", nil, 120...180) { min($0.elbow(1), $0.elbow(-1)) }
        ],
        covers: ["crab_walk"], note: ch4Src("bacino sollevato, avanzano insieme mano e piede opposti"))
    m.loop = true; m.feetMove = true
    return m
}

/// Da plank sugli avambracci a plank a braccia tese, un braccio alla volta.
private func ch4PlankToPushUp() -> Move {
    var c = ChPush(); c.halfX = 18
    // angoli del corpo: sui gomiti e a braccia tese
    var lo: Float = -5, hi: Float = 25
    for _ in 0..<20 { let m = (lo + hi) / 2; if solve(chPlank(c, m)).L.sh.y > Dim.ua + 3.6 { hi = m } else { lo = m } }
    let aElbow = lo
    lo = aElbow; hi = 40
    for _ in 0..<20 { let m = (lo + hi) / 2; if solve(chPlank(c, m)).L.sh.y > 57 { hi = m } else { lo = m } }
    let aHand = lo
    let zE = solve(chPlank(c, aElbow)).L.sh.z, zH = solve(chPlank(c, aHand)).L.sh.z
    func pose(_ t: Float) -> Pose {
        // tre fasi: mano sinistra, mano destra, spinta; il ritorno è l'animazione all'indietro
        let keys: [V3] = [V3(0, 0, 0), V3(1, 0, 0), V3(1, 1, 0), V3(1, 1, 1)]
        let q = max(0, min(2.9999, t * 3))
        let i = Int(q), u = smooth01(q - floor(q))
        let now = lerp(keys[i], keys[i + 1], u)
        let l = now.x, r = now.y
        var p = chPlank(c, lerp(aElbow, aHand, now.z))
        for s: Float in [1, -1] {
            let v = s > 0 ? l : r
            let sh = solve(p).arm(s).sh
            let elbowPose = V3(s * c.halfX, 3.4, zE)
            let fore = V3(s * c.halfX * 0.85, 3.2, zE + 29)
            let flat = V3(s * c.halfX, 2.8, zH)
            var h = lerp(fore, flat, v); h.y += 9 * sin(.pi * v)
            let onElbow = normalize(elbowPose - sh)
            let pole = lerp(onElbow + V3(0, -0.3, -0.3), V3(s * 0.2, -0.35, -1), v)
            let arm = Arm.palm(h, pole: pole, hand: V3(-s * 0.05, -0.04, 1))
            if s > 0 { p.armL = arm } else { p.armR = arm }
        }
        return p
    }
    var m = Move(id: "plank_to_push_up", title: "Dal plank al piegamento", primary: [.addome], secondary: [.spalle, .tricipiti], cam: Cam(az: 66, el: 14), rest: 1, frames: 44,
        pose: pose,
        props: { _, _ in var q = Props(); q.mat(z0: -30, z1: 165, half: 40); return q },
        rules: [
            Rule("corpo in linea: anca", nil, 172...180) { $0.hip() },
            Rule("in partenza sui gomiti (quota del gomito, cm)", 0, 0...8) { $0.s.L.el.y },
            Rule("in cima su tutte e due le mani: gomiti tesi", 1, 160...180) { min($0.elbow(1), $0.elbow(-1)) },
            Rule("un braccio alla volta: prima il sinistro (cm di gomito più alto)", 0.3333, 8...45) { $0.s.L.el.y - $0.s.R.el.y },
            Rule("punte ferme sul piano (cm)", nil, -0.6...1) { o in [V3(0, 17, -Dim.ankleY), V3(0, 13, -Dim.ankleY - 0.8)].map { o.s.lL.foot.pt($0).y }.min()! }
        ],
        covers: ["plank_to_push_up"], note: ch4Src("si passa dagli avambracci alle mani un braccio alla volta e si ritorna"))
    m.seconds = 2.8
    return m
}

private func chFourthD() -> [Move] { [ch4PushUpSidePlank(), ch4CrabWalk(), ch4PlankToPushUp()] + chFourthE() }

// MARK: quarto giro, quinta parte

/// Braccio di una macchina a leva: perno fisso ai lati, asta fino alla maniglia, montante a terra.
private func ch4Lever(_ q: inout Props, _ k: Skel, pivot: V3) {
    for s: Float in [1, -1] {
        let g = k.arm(s).grip, pv = V3(s * pivot.x, pivot.y, pivot.z), end = V3(s * pivot.x, g.y, g.z)
        let l = q.label()
        q.cap(g - V3(s * 5, 0, 0), end, 1.5, label: l); q.cap(pv, end, 2.0, label: l)
        q.ball(pv, 3.6); q.leg(pv, V3(s * pivot.x, 2, pivot.z), 2.4)
        q.box(V3(s * pivot.x, 2, pivot.z), V3(5, 2, 18), round: 0.8)
    }
}

/// Distensioni sopra la testa alla macchina a leva.
private func ch4LeverShoulder() -> Move {
    let pivot = V3(34, 100, -74)
    func pose(_ t: Float) -> Pose {
        var p = chSeat(8); p.grips { _ in V3(1, 0, 0) }
        for _ in 0..<2 {
            let k = solve(p)
            for s: Float in [1, -1] {
                let sh = k.arm(s).sh
                // la maniglia percorre un arco attorno al perno della leva
                let start = V3(s * 34, sh.y + 5, sh.z + 18)
                let r0 = ((start.y - pivot.y) * (start.y - pivot.y) + (start.z - pivot.z) * (start.z - pivot.z)).squareRoot(), a0 = atan2(start.y - pivot.y, start.z - pivot.z)
                let a1 = asin(min(1, (sh.y + 59 - pivot.y) / r0))
                let a = lerp(a0, a1, smooth01(t))
                let h = V3(s * lerp(34, 24, smooth01(t)), pivot.y + sin(a) * r0, pivot.z + cos(a) * r0)
                let arm = Arm.grip(h, pole: V3(s * 1, -0.6, 0.25))
                if s > 0 { p.armL = arm } else { p.armR = arm }
            }
        }
        return p
    }
    return Move(id: "shoulder_press_lever", title: "Distensioni alla macchina a leva", primary: [.spalle], secondary: [.tricipiti], cam: Cam(az: 58, el: 10), rest: 0.6, frames: 28,
        pose: pose,
        props: { k, _ in var q = Props(); chSeatProps(&q, 8); ch4Lever(&q, k, pivot: pivot); return q },
        rules: [
            Rule("partenza con le mani all'altezza delle spalle (cm sopra)", 0, -3...10) { $0.s.L.grip.y - $0.s.L.sh.y },
            Rule("partenza con il gomito piegato", 0, 45...95) { $0.elbow() },
            Rule("braccia quasi distese in cima", 1, 150...176) { $0.elbow() },
            Rule("mani sopra la testa in cima (cm sopra la spalla)", 1, 42...62) { $0.s.L.grip.y - $0.s.L.sh.y },
            Rule("schiena allo schienale: busto fermo (gradi)", nil, 0...14) { $0.trunk },
            Rule("maniglie lontane dalla testa (cm)", nil, 3...200) { o in o.gap(o.s.L.grip, 1.5, [G.head]) }
        ],
        covers: ["fx_leverage_shoulder_press"], note: ch4Src("schiena appoggiata, dalle spalle fin sopra la testa lungo l'arco della leva"))
}

/// Tirata alta alla macchina a leva: seduti, petto al cuscino, maniglie da sopra verso le spalle.
private func ch4LeverHighRow() -> Move {
    let pivot = V3(34, 150, 52)
    func base() -> Pose {
        var p = chSeat(-4); p.neck = V3(-4, 0, 0); p.grips { _ in V3(0, 0.6, 0.8) }
        return p
    }
    let k0 = solve(base())
    var b0 = Build(); b0.body(k0)
    let at = k0.chest.pt(V3(0, 8, 0))
    var zf = at.z + 30
    while zf > at.z, bodyDist(b0, V3(6, at.y, zf), groups: [G.torso]) > 0 { zf -= 0.1 }
    let padZ = zf + 0.5
    func pose(_ t: Float) -> Pose {
        var p = base()
        let u = smooth01(t)
        p.shrug = lerp(2, -1.5, u); p.protract = lerp(2.5, -2.5, u)
        for _ in 0..<2 {
            let k = solve(p)
            for s: Float in [1, -1] {
                let sh = k.arm(s).sh
                let h = lerp(V3(s * 24, sh.y + 42, sh.z + 44), V3(s * 30, sh.y - 2, sh.z + 10), u)
                let arm = Arm.grip(h, pole: V3(s * 0.8, -1, -0.25))
                if s > 0 { p.armL = arm } else { p.armR = arm }
            }
        }
        return p
    }
    return Move(id: "row_leverage_high", title: "Rematore alto alla macchina a leva", primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 66, el: 10), rest: 0.7, frames: 28,
        pose: pose,
        props: { k, _ in
            var q = Props()
            let s = solve(base()); var b = Build(); b.body(s)
            let top = underside(b, x: 7, z: -2) + 0.6
            q.box(V3(0, top - 3.5, -2), V3(14, 3.5, 14), round: 2.4)
            let f = q.label()
            q.box(V3(0, (top - 7) / 2, -2), V3(3, (top - 7) / 2, 3), round: 0.6, label: f)
            q.box(V3(0, at.y, padZ + 3.5), V3(12, 14, 3.5), round: 2.4)
            q.box(V3(0, (at.y - 14) / 2, padZ + 8), V3(3, (at.y - 14) / 2, 3), round: 0.6, label: f)
            q.box(V3(0, 2.2, padZ / 2 + 3), V3(3, 2.2, padZ / 2 + 8), round: 0.8, label: f)
            ch4Lever(&q, k, pivot: pivot)
            return q
        },
        rules: [
            Rule("partenza con le braccia distese in alto e avanti", 0, 150...176) { $0.elbow() },
            Rule("partenza con le mani sopra la testa (cm sopra la spalla)", 0, 32...50) { $0.s.L.grip.y - $0.s.L.sh.y },
            Rule("arrivo con le mani all'altezza delle spalle (cm)", 1, -8...5) { $0.s.L.grip.y - $0.s.L.sh.y },
            Rule("gomiti giù e indietro in chiusura (cm sotto la spalla)", 1, 6...40) { $0.s.L.sh.y - $0.s.L.el.y },
            Rule("busto fermo (gradi)", nil, 0...10) { $0.trunk },
            Rule("petto al cuscino (cm)", nil, -1.5...1) { o in padZ - o.s.chest.pt(V3(0, 8, 0)).z - (padZ - at.z) }
        ],
        covers: ["fx_leverage_high_row"], note: ch4Src("petto appoggiato, si tirano le maniglie dall'alto fino alle spalle"))
}

private func chFourthE() -> [Move] { [ch4LeverShoulder(), ch4LeverHighRow()] + chFourthF() }

// MARK: quarto giro, sesta parte

/// Atomic push-up: piegamento con i piedi nelle cinghie, poi ginocchia al petto.
private func ch4Atomic() -> Move {
    var c = ChPush(); c.footH = 26; c.halfX = 23; c.air = 6
    let base = chPushup(id: "push_up_base", title: "", c, covers: [])
    let top = base.pose(1)
    let kt = solve(top)
    let an0 = (kt.lL.an + kt.lR.an) / 2
    let anchor = V3(0, 215, an0.z)
    let length0 = length(V3(0, anchor.y - an0.y, anchor.z - an0.z))
    func arc(_ z: Float) -> Float { anchor.y - (length0 * length0 - (anchor.z - z) * (anchor.z - z)).squareRoot() }
    func pose(_ t: Float) -> Pose {
        if t <= 0.45 { return base.pose(smooth01(t / 0.45)) }
        let u = smooth01((t - 0.45) / 0.55)
        var p = top
        p.lum = V3(top.lum.x + 16 * u, 0, 0); p.tho = V3(top.tho.x + 8 * u, 0, 0); p.pitch = top.pitch + 4 * u
        p.root += kt.L.sh - solve(p).L.sh + V3(0, 0.3 * u, 0)
        let z = lerp(an0.z, solve(p).lL.hip.z - 28, u)
        p.legs { s in .ik(V3(s * 9, arc(z), z), pole: V3(0, -1, 0.35), toe: V3(0, -0.97, 0.22)) }
        return p
    }
    var m = Move(id: "trx_atomic_push_up", title: "Atomic push-up", primary: [.petto], secondary: [.addome, .tricipiti], cam: Cam(az: 76, el: 11), rest: 1, frames: 36,
        pose: pose,
        props: { k, _ in
            var q = Props(); q.mat(z0: -30, z1: 150, half: 40)
            for s: Float in [1, -1] {
                let an = k.leg(s).an
                q.cable(V3(s * 9, anchor.y, anchor.z), an + V3(0, 5, 0))
                q.torus(an + V3(0, 0, 0), axis: normalize(k.leg(s).an - k.leg(s).kn), 5.6, 1.3)
            }
            return q
        },
        rules: [
            Rule("in basso il petto vicino al piano (cm delle spalle)", 0, 8...24) { $0.s.L.sh.y },
            Rule("corpo in linea nel piegamento: anca", 0.45, 172...180) { $0.hip() },
            Rule("braccia tese nella raccolta", 1, 165...180) { $0.elbow() },
            Rule("ginocchia al petto: angolo dell'anca", 1, 45...95) { $0.hip() },
            Rule("ginocchia piegate in chiusura", 1, 40...95) { $0.knee() },
            Rule("mani ferme (cm)", nil, -0.3...1) { length($0.s.L.wr - kt.L.wr) },
            Rule("piedi sempre sollevati (cm)", nil, 18...90) { min($0.s.lL.an.y, $0.s.lR.an.y) },
            Rule("cinghie di lunghezza costante (cm, a piedi fermi o in raccolta)", 1, -1...1) { o in length(V3(0, anchor.y - o.s.lL.an.y, anchor.z - o.s.lL.an.z)) - length0 }
        ],
        covers: ["trx_atomic_push_up"], note: ch4Src("piedi nelle cinghie: un piegamento, poi le ginocchia al petto"))
    m.feetMove = true
    return m
}

/// Sit-up con elastico: l'elastico è ancorato basso dietro la testa e tenuto al petto.
private func ch4BandSitUp() -> Move {
    let base = ch4Janda()
    let anchor = V3(0, 6, -84)
    func pose(_ t: Float) -> Pose {
        var p = base.pose(t)
        let k = solve(p)
        p.armL = .grip(k.chest.pt(V3(9, 17, 12)), pole: k.chest.dir(V3(0.6, -1, 0.1)))
        p.armR = .grip(k.chest.pt(V3(-9, 17, 12)), pole: k.chest.dir(V3(-0.6, -1, 0.1)))
        return p
    }
    return Move(id: "sit_up_band", title: "Sit-up con elastico", primary: [.addome], cam: Cam(az: 66, el: 13), rest: 0.5, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props(); q.mat(z0: -92, z1: 80)
            let at = k.lL.an + V3(-k.lL.an.x, 8.5, 5)
            q.roller(at, half: 24, r: 4.4)
            for s: Float in [-1, 1] { q.box(V3(s * 26, at.y / 2, at.z), V3(2.2, at.y / 2, 2.2), round: 0.6); q.box(V3(s * 26, 1.5, at.z), V3(4, 1.5, 12), round: 0.6) }
            q.cyl(anchor - V3(12, 0, 0), anchor + V3(12, 0, 0), 2.6, round: 1)
            for x: Float in [-12, 12] { q.box(V3(x, anchor.y / 2, anchor.z), V3(1.6, anchor.y / 2, 1.6), round: 0.5) }
            for s: Float in [1, -1] { q.cable(anchor + V3(s * 10, 0, 0), k.arm(s).grip) }
            return q
        },
        rules: [
            Rule("busto dall'orizzontale in cima (gradi)", 1, 66...92) { o in let v = o.s.chest.pt(V3(0, 20, 0)) - o.s.pelvis.o; return asin(v.y / length(v)) * 180 / .pi },
            Rule("flessione della colonna (voluta)", 1, 22...45) { $0.spine },
            Rule("ginocchia piegate", nil, 55...125) { $0.knee() },
            Rule("piedi fermi a terra (quota caviglia)", nil, 7.5...9) { $0.s.lL.an.y },
            Rule("l'elastico si allunga salendo (cm)", 1, 20...120) { o in length(o.s.L.grip - anchor) - length(solve(pose(0)).L.grip - anchor) },
            Rule("mani al petto (cm dal torace)", nil, 4...22) { $0.onChest($0.gripC).z }
        ],
        covers: ["fx_weighted_sit_ups_with_bands"], note: ch4Src("elastico ancorato dietro, tenuto al petto, sit-up completo"))
}

/// Collo con imbracatura: seduti, busto inclinato, il disco pende dalla testa; si flette ed estende il collo.
private func ch4NeckHarness() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.root = V3(0, 57, -8); p.pitch = 2; p.lum = V3(1, 0, 0); p.tho = V3(2, 0, 0)
        p.neck = V3(lerp(-4, 32, smooth01(t)), 0, 0)
        p.legs { s in .ik(V3(s * 18, Dim.ankleY, 34), pole: V3(s * 0.5, 0.3, 1), toe: V3(s * 0.25, 0, 1)) }
        let k = solve(p)
        for s: Float in [1, -1] {
            let knee = k.leg(s).kn
            let arm = Arm.palm(knee + V3(-s * 3, 10, -14.2), pole: V3(s, 0.1, -0.6), hand: V3(-s * 0.15, -0.3, 1))
            if s > 0 { p.armL = arm } else { p.armR = arm }
        }
        return p
    }
    let back = V3(0, 0, -8.8)
    let h0 = solve(pose(0.5)).head.pt(V3(0, 15, 0) + back)
    let at = V3(0, h0.y, h0.z - 62)
    return Move(id: "neck_extension_harness_seated", title: "Collo con imbracatura da seduto", primary: [], cam: Cam(az: 78, el: 8), rest: 1, frames: 28,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.box(V3(0, 46.5, -12), V3(15, 3.5, 17), round: 2.4)
            let f = q.label()
            q.box(V3(0, 21.5, -14), V3(3, 21.5, 3), round: 0.6, label: f); q.box(V3(0, 2.2, -14), V3(20, 2.2, 3), round: 0.8, label: f)
            q.torus(k.head.pt(V3(0, 15, 1)), axis: k.head.dir(V3(0, 1, 0)), 8.6, 1.3)
            q.cable(at, k.head.pt(V3(0, 15, 0) + back))
            q.pulley(at, column: V3(0, 0, at.z - 6), height: at.y + 10)
            return q
        },
        rules: [
            Rule("busto eretto e fermo (gradi)", nil, 0...10) { $0.trunk },
            Rule("partenza in posizione neutra (testa dall'asse verticale, gradi)", 0, 0...10) { o in abs(asin(max(-1, min(1, o.s.head.r.columns.2.y))) * 180 / .pi) },
            Rule("testa spinta in avanti in chiusura (gradi)", 1, 20...45) { o in -asin(max(-1, min(1, o.s.head.r.columns.2.y))) * 180 / .pi },
            Rule("cavo teso quasi orizzontale (gradi)", nil, 0...10) { o in let v = o.s.head.pt(V3(0, 15, -8.8)) - at; return abs(asin(v.y / length(v))) * 180 / .pi },
            Rule("mani appoggiate alle cosce (cm dal ginocchio)", nil, 6...18) { length($0.s.L.wr - $0.s.lL.kn) }
        ],
        covers: ["fx_seated_head_harness_neck_resistance"], note: ch4Src("seduti a busto eretto, imbracatura collegata a un cavo dietro, la testa si spinge in avanti"))
}

private func chFourthF() -> [Move] { [ch4Atomic(), ch4BandSitUp(), ch4NeckHarness()] + chFourthG() }

// MARK: quarto giro, settima parte

/// Isometric wipers: in posizione di piegamento basso, il peso si sposta da una mano all'altra.
private func ch4Wipers() -> Move {
    var c = ChPush(); c.halfX = 20
    let (a, zH) = chTopAngle(c, gripY: 2.8, d: 53.9)
    func wrist(_ s: Float) -> V3 { V3(s * c.halfX, 2.8, zH) }
    func pose(_ t: Float) -> Pose {
        let w = sin(2 * .pi * t)
        var p = chPlank(c, a)
        // il corpo ruota attorno alle punte: il busto scorre di lato, mani e piedi restano fermi
        let k0 = solve(p), pivot = (k0.lL.an + k0.lR.an) / 2
        p.yaw = asin(6.5 * w / (k0.chest.o.z - pivot.z)) * 180 / .pi
        p.root = pivot + rotY(p.yaw) * (p.root - pivot)
        let turn = rotY(p.yaw)
        p.legs { s in .ik(pivot + turn * (k0.leg(s).an - pivot), pole: turn * V3(0, -1, 0.4), toe: turn * V3(0, -0.97, 0.22)) }
        p.arms { s in .palm(wrist(s), pole: V3(s * 0.5, 0.2, -1), hand: V3(0, -0.04, 1)) }
        return p
    }
    var m = Move(id: "push_up_wipers", title: "Tergicristalli isometrici", primary: [.petto], secondary: [.addome, .spalle, .tricipiti], cam: Cam(az: 12, el: 20), rest: 0.25, frames: 40,
        pose: pose,
        props: { _, _ in var q = Props(); q.mat(z0: -30, z1: 150, half: 50); return q },
        rules: [
            Rule("corpo in linea: anca", nil, 172...180) { $0.hip() },
            Rule("braccia tese per tutta la corsa", nil, 140...180) { min($0.elbow(1), $0.elbow(-1)) },
            Rule("il peso va sulla mano sinistra (cm del petto dal centro)", 0.25, 5...10) { $0.s.chest.o.x },
            Rule("poi sulla destra (cm)", 0.75, -10 ... -5) { $0.s.chest.o.x },
            Rule("spalle alte come in un plank alto (cm)", nil, 46...58) { $0.s.L.sh.y },
            Rule("mani ferme (cm)", nil, -0.3...0.3) { length($0.s.L.wr - wrist(1)) }
        ],
        covers: ["fx_isometric_wipers"], note: ch4Src("plank alto a braccia tese, il peso passa da una mano all'altra senza muoverle"))
    m.loop = true; m.seconds = 3.5; m.feetMove = true
    return m
}

private func chFourthG() -> [Move] { [ch4Wipers()] + chFourthH() }

// MARK: quarto giro, ottava parte

/// Rotazione in diagonale a due mani, dall'anca fin sopra la spalla opposta. `cable`: judo flip al cavo basso.
private func ch4Diagonal(cable: Bool) -> Move {
    func pose(_ t: Float) -> Pose {
        let u = smooth01(t), turn = lerp(32, -32, u)
        var p = Pose()
        p.legL = .track(V3(24, Dim.ankleY, 4), toe: V3(0.3, 0, 1))
        p.legR = .track(V3(-24, Dim.ankleY, 4), toe: V3(-0.3, 0, 1))
        p.root = V3(0, Dim.hipY - 10, 0); p.pitch = 8
        p.yaw = turn * 0.3; p.lum = V3(3, turn * 0.35, 0); p.tho = V3(3, turn * 0.45, 0); p.neck = V3(-4, turn * 0.15, 0)
        let k = solve(p)
        let side = lerp(9, -9, u)
        let c = k.chest.pt(V3(side, lerp(-12, 56, u), lerp(46.3, 43, u) + 4 * sin(u * .pi)))
        p.grips { _ in V3(0, 1, 0) }
        p.arms { s in .grip(c + k.chest.r.columns.0 * (s * 4), pole: k.chest.dir(V3(s, -0.8, -0.1))) }
        return p
    }
    let pulley = V3(112, 14, 14)
    let id = cable ? "judo_flip_cable" : "rotation_lift_dumbbell"
    let title = cable ? "Judo flip ai cavi" : "Spell caster"
    let cov = cable ? "fx_cable_judo_flip" : "fx_spell_caster"
    return Move(id: id, title: title, primary: [.addome], secondary: cable ? [] : [.glutei, .spalle], cam: Cam(az: cable ? 16 : 24, el: 10), rest: cable ? 0.75 : 0.25, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props()
            let g = (k.L.grip + k.R.grip) / 2
            if cable {
                q.cap(k.L.grip, k.R.grip, 1.5)
                q.pulley(pulley, column: V3(pulley.x + 8, 0, pulley.z), height: 60)
                q.cable(pulley, g)
            } else {
                q.dumbbell(g, axis: normalize(k.L.grip - k.R.grip), half: 13, r: 6)
            }
            return q
        },
        rules: [
            Rule("parte accanto all'anca: mani sotto le spalle (cm)", 0, -60 ... -30) { $0.gripC.y - $0.s.L.sh.y },
            Rule("dal lato di partenza (cm)", 0, 12...50) { $0.gripC.x },
            Rule("arriva sopra la spalla opposta (cm sopra)", 1, 10...30) { $0.gripC.y - $0.s.R.sh.y },
            Rule("dal lato opposto (cm)", 1, -50 ... -12) { $0.gripC.x },
            Rule("il torace ruota (cm fra le spalle lungo la profondità)", 1, 12...40) { $0.s.L.sh.z - $0.s.R.sh.z },
            Rule("braccia quasi tese", nil, 110...175) { $0.elbow() },
            Rule("piedi larghi (cm)", nil, 44...60) { $0.s.lL.an.x - $0.s.lR.an.x },
            Rule("schiena senza piegarsi (gradi)", nil, -6...14) { $0.spine }
        ],
        covers: [cov], load: cable ? nil : 0, note: ch4Src("la rotazione parte dal tronco, mani dall'anca a sopra la spalla opposta"))
}

/// Camminata del ragno: plank basso, un ginocchio per volta verso il gomito dello stesso lato.
private func ch4SpiderCrawl() -> Move {
    let c = ChPush()
    let (top, zH) = chTopAngle(c, gripY: 2.6, d: 46)
    func wrist(_ s: Float) -> V3 { V3(s * 25, 2.6, zH) }
    var lp = chPlank(c, top), poles: [V3] = []
    for s: Float in [1, -1] {
        lp.arms { q in .palm(wrist(q), pole: V3(q * 0.7, 0.4, -0.7), hand: V3(0, -0.04, 1)) }
        poles.append(chPole(lp, s, wrist(s), 40, toward: V3(s * 0.5, 0.4, -1), palm: true, penalty: { max(0, 6 - $0.y) * 8 }))
    }
    let pl = poles
    func pose(_ t: Float) -> Pose {
        let w = sin(2 * .pi * t)
        var p = chPlank(c, top)
        p.arms { s in
            let other = max(0, -s * w)     // la mano opposta al ginocchio avanza
            return .palm(wrist(s) + V3(0, 6 * sin(other * .pi / 2), 5 * other), pole: pl[s > 0 ? 0 : 1], hand: V3(0, -0.04, 1))
        }
        let k = solve(p)
        p.legs { s in
            let u = smooth01(max(0, s * w))
            let l = k.leg(s)
            let goal = V3(s * 54, max(13, l.hip.y + 8), l.hip.z - 14)
            return .ik(lerp(l.an, goal, u) + V3(0, 6 * sin(u * .pi), 0), pole: lerp(V3(0, -1, 0.3), V3(s, 0, 0.2), u), toe: lerp(V3(0, -0.97, 0.22), V3(s * 0.6, -0.5, -0.6), u))
        }
        return p
    }
    var m = Move(id: "spider_crawl", title: "Camminata del ragno", primary: [.addome], secondary: [.petto, .spalle, .tricipiti], cam: Cam(az: 28, el: 30), rest: 0.25, frames: 36,
        pose: pose,
        props: { _, _ in var q = Props(); q.mat(z0: -30, z1: 150, half: 62); return q },
        rules: [
            Rule("bacino basso (cm)", nil, 14...38) { $0.s.pelvis.o.y },
            Rule("braccia piegate solo in parte", nil, 80...140) { min($0.elbow(1), $0.elbow(-1)) },
            Rule("ginocchio sinistro verso il suo gomito (cm)", 0.25, 0...26) { length($0.s.lL.kn - $0.s.L.el) },
            Rule("poi il destro (cm)", 0.75, 0...26) { length($0.s.lR.kn - $0.s.R.el) },
            Rule("l'altra gamba resta tesa", 0.25, 168...180) { $0.knee(-1) },
            Rule("avanza la mano opposta (cm)", 0.25, 3...9) { $0.s.R.wr.y - $0.s.L.wr.y },
            Rule("schiena neutra", nil, -10...8) { $0.spine }
        ],
        covers: ["fx_spider_crawl"], note: ch4Src("plank basso, ginocchio verso il gomito, lati alternati con la mano opposta"))
    m.loop = true; m.seconds = 3.2; m.feetMove = true
    return m
}

/// Camminata in verticale: braccia tese, il peso passa su una mano e l'altra fa un piccolo passo.
private func ch4HandWalk() -> Move {
    let hx: Float = 22
    func pose(_ t: Float) -> Pose {
        let w = sin(2 * .pi * t)
        var p = Pose()
        p.pitch = 180; p.neck = V3(-14, 0, 0)
        p.root = V3(-4 * w, 112, 0)
        let d = V3(0, 1, 0)
        p.legs { s in .fk(d + V3(s * 0.01, 0, 0), d, V3(0, 0, -1)) }
        for _ in 0..<12 {
            let sh = solve(p).L.sh
            p.root.y += (2.6 + 53.85 - sh.y) * 0.9; p.root.z += (0 - sh.z) * 0.9
        }
        p.arms { s in
            let lift = max(0, s * w)     // la mano s è quella scarica
            return .palm(V3(s * hx, 2.6 + 6 * lift, 8 * lift), pole: V3(s * 0.55, 0, -0.8), hand: V3(0, -0.02, 1))
        }
        return p
    }
    var m = Move(id: "handstand_walk", title: "Camminata in verticale", primary: [.spalle], secondary: [.addome], cam: Cam(az: 22, el: 12), rest: 0.25, frames: 30,
        pose: pose,
        props: { _, _ in var q = Props(); q.mat(z0: -50, z1: 60, half: 40); return q },
        rules: [
            Rule("braccio d'appoggio disteso", 0.25, 160...180) { $0.elbow(-1) },
            Rule("il braccio che avanza si piega appena", 0.25, 130...180) { $0.elbow(1) },
            Rule("corpo teso: anca", nil, 170...180) { $0.hip() },
            Rule("ginocchia tese", nil, 170...180) { $0.knee() },
            Rule("si stacca la mano sinistra (cm)", 0.25, 5...14) { $0.s.L.wr.y - $0.s.R.wr.y },
            Rule("poi la destra (cm)", 0.75, 5...14) { $0.s.R.wr.y - $0.s.L.wr.y },
            Rule("il peso va sull'altra mano (cm)", 0.25, 2...8) { -$0.s.pelvis.o.x },
            Rule("piedi in alto (cm)", nil, 170...250) { $0.s.lL.an.y }
        ],
        covers: ["handstand_walk"], note: ch4Src("in verticale libera, peso su una mano, piccolo passo con l'altra"))
    m.loop = true; m.seconds = 2.6; m.feetMove = true
    return m
}

/// Spinta in caduta: dalle mani sul rialzo si cade a terra, si ammortizza e si torna su.
private func ch4DropPush() -> Move {
    let c = ChPush()
    let rise: Float = 12
    let (aBox, zH) = chTopAngle(c, gripY: 2.6 + rise, d: 53.5)
    let (aFloor, _) = chTopAngle(c, gripY: 2.6, d: 53.5)
    let aLow = chLowAngle(c, top: aFloor)
    // momenti: su sul rialzo, in volo, atterrati larghi e piegati, spinta a braccia tese
    let keys: [(a: Float, x: Float, y: Float)] = [(aBox, 13, 2.6 + rise), (aFloor + 4, 29, 2.6 + rise), (aLow, 30, 2.6), (aBox, 29, 2.6 + rise + 4)]
    func pose(_ t: Float) -> Pose {
        let n = Float(keys.count), x = (t - floor(t)) * n, i = Int(x) % keys.count, u = smooth01(x - floor(x))
        let a = keys[i], b = keys[(i + 1) % keys.count]
        var p = chPlank(c, lerp(a.a, b.a, u))
        let hx = lerp(a.x, b.x, u), hy = lerp(a.y, b.y, u)
        p.arms { s in .palm(V3(s * hx, hy, zH), pole: V3(s * 0.6, 0.4, -0.7), hand: V3(0, -0.04, 1)) }
        for _ in 0..<3 { let miss = solve(p).L.miss; if miss > 0.05 { p.root.y -= miss * 1.3 } }
        return p
    }
    var m = Move(id: "push_up_drop", title: "Spinta in caduta", primary: [.petto], secondary: [.spalle, .tricipiti], cam: Cam(az: 34, el: 22), rest: 0.5, frames: 36,
        pose: pose,
        props: { _, _ in
            var q = Props(); q.mat(z0: -30, z1: 150, half: 50)
            q.box(V3(0, rise / 2, zH + 6), V3(19, rise / 2, 13), round: 1.5)
            return q
        },
        rules: [
            Rule("corpo in linea: anca", nil, 170...180) { $0.hip() },
            Rule("in partenza le mani sono sul rialzo (cm)", 0, 14...16) { $0.s.L.wr.y },
            Rule("braccia distese in partenza", 0, 150...180) { $0.elbow() },
            Rule("atterraggio con le mani a terra (cm)", 0.5, 2...3.5) { $0.s.L.wr.y },
            Rule("gomiti piegati ad ammortizzare", 0.5, 45...105) { $0.elbow() },
            Rule("mani fuori dal rialzo a terra (cm dal centro)", 0.5, 26...34) { $0.s.L.wr.x },
            Rule("schiena neutra", nil, -8...6) { $0.spine }
        ],
        covers: ["fx_drop_push"], note: ch4Src("mani sul rialzo, si lasciano cadere a terra, si ammortizza e si spinge subito"))
    m.loop = true; m.seconds = 2.4; m.feetMove = true
    return m
}

/// Spinta contro il sacco appeso: dal petto a braccia tese, con il peso sul piede avanti.
private func ch4BagPush() -> Move {
    let r: Float = 17
    func base(_ u: Float) -> Pose {
        var p = chStand(lerp(5, 16, u))
        p.root.z = lerp(-6, 6, u)
        return p
    }
    let h: Float = solve(base(0.5)).L.sh.y - 8
    let z0: Float = solve(base(0)).chest.pt(V3(0, 10, 0)).z + 30
    let z1: Float = solve(base(1)).L.sh.z + 53.5
    func pose(_ t: Float) -> Pose {
        let u = smooth01(t)
        var p = base(u)
        p.arms { s in .palm(V3(s * 13, h, lerp(z0, z1, u)), pole: V3(s * 0.7, -0.7, -0.3), hand: V3(0, 1, 0.12)) }
        return p
    }
    let pivot = V3(0, 262, (z0 + z1) / 2 + r)
    return Move(id: "push_heavy_bag", title: "Spinta contro il sacco", primary: [.petto], secondary: [.addome, .spalle, .tricipiti], cam: Cam(az: 74, el: 9), rest: 1, frames: 28,
        pose: pose,
        props: { k, _ in
            var q = Props()
            let z = max(k.L.wr.z, k.R.wr.z) + 3.8 + r
            q.cyl(V3(0, h - 42, z), V3(0, h + 38, z), r, round: 6)
            q.cable(pivot, V3(0, h + 38, z))
            return q
        },
        rules: [
            Rule("mani all'altezza del petto (cm sotto la spalla)", 0, 2...18) { $0.s.L.sh.y - $0.s.L.wr.y },
            Rule("gomiti piegati in partenza", 0, 45...100) { $0.elbow() },
            Rule("braccia distese in fondo", 1, 155...180) { $0.elbow() },
            Rule("il sacco si sposta (cm)", 1, 22...55) { o in o.s.L.wr.z - solve(pose(0)).L.wr.z },
            Rule("busto in avanti nella spinta (gradi)", 1, 10...24) { $0.trunk },
            Rule("piedi sfalsati (cm)", nil, 30...45) { $0.s.lL.an.z - $0.s.lR.an.z },
            Rule("polso in linea con il sacco: mano verso l'alto (gradi)", nil, 0...30) { o in angle(o.s.L.hand.r.columns.1, V3(0, 1, 0)) }
        ],
        covers: ["fx_heavy_bag_thrust"], load: 0, note: ch4Src("piedi sfalsati, mani al petto, si spinge il sacco fino a braccia tese"))
}

private func chFourthH() -> [Move] { [ch4Diagonal(cable: true), ch4Diagonal(cable: false), ch4SpiderCrawl(), ch4HandWalk(), ch4DropPush(), ch4BagPush()] }
