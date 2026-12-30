import Foundation
import simd

// Gruppo «schiena»: trazioni, lat machine, pulldown, rematori, face pull e alzate posteriori,
// scrollate, tirate al mento, lombari, good morning, vogatore.

let groupMoves: [Move] = schienaPulls() + schienaLats() + schienaBentRows() + schienaSupportedRows()
    + schienaSeatedRows() + schienaBodyRows() + schienaDelts() + schienaShrugs() + schienaUprights() + schienaLower() + schienaExtra() + schienaThird()

private let sReach: Float = Dim.ua + Dim.fa + Dim.grip
private let X1 = V3(1, 0, 0), Y1 = V3(0, 1, 0), Z1 = V3(0, 0, 1)
private let legsG: Set<Int32> = [G.tL, G.tR, G.sL, G.sR]

/// Punto a braccio quasi teso dalla spalla verso `toward`, con la mano a `x`.
private func sStraight(_ sh: V3, x: Float, toward: V3, slack: Float = 0.5) -> V3 {
    let dx = x - sh.x, r = sReach - slack
    let l = max(0, r * r - dx * dx).squareRoot()
    let u = normalize(V3(0, toward.y - sh.y, toward.z - sh.z))
    return V3(x, sh.y + u.y * l, sh.z + u.z * l)
}
private func sElbowBack(_ o: O) -> Float { o.onChest(o.s.L.el).z }
private func sBarLegs(_ o: O, _ c: V3, _ half: Float) -> Float { (-8...8).map { o.gap(c + V3(Float($0) / 8 * half, 0, 0), 1.35, legsG) }.min()! }

/// Appoggia i glutei sul piano a `top` (il cuscino cede di mezzo centimetro).
private func sSit(_ p: inout Pose, _ top: Float) {
    for _ in 0..<8 {
        let s = solve(p); var b = Build(); b.body(s)
        p.root.y += (top - 0.5) - underside(b, x: 7, z: s.pelvis.pt(V3(0, -2, 0)).z)
    }
}

// MARK: - trazioni

private enum SHang { case bar, rings, vbar }
private enum SAid { case none, band, machine, weight }

private func sPull(_ id: String, _ title: String, half: Float, pole: @escaping (Float, Float) -> V3,
                   axis: V3 = V3(1, 0, 0), hang: SHang = .bar, aid: SAid = .none, width: ClosedRange<Float>,
                   covers: [String], note: String) -> Move {
    let barY: Float = 225
    func halfAt(_ a: Float) -> Float { hang == .rings ? lerp(half, half - 3, a) : half }
    func axisAt(_ a: Float) -> V3 { hang == .rings ? normalize(lerp(X1, Z1, smooth01(a))) : axis }
    var rules = [
        Rule("braccia distese in basso", 0, 165...180) { $0.elbow() },
        Rule("mento sopra le mani alla fine (cm)", 1, 1...6) { $0.chin.y - barY },
        Rule("presa / larghezza spalle", 0, width) { $0.gripWidth },
        Rule("gomiti scesi verso i fianchi alla fine", 1, 0...80) { $0.armLift() },
        Rule("corpo quasi verticale, senza slancio", nil, 0...16) { $0.trunk },
        Rule("schiena neutra", nil, -12...6) { $0.spine }
    ]
    if hang != .rings { rules.append(Rule("sbarra fuori da testa e busto (cm)", nil, 0.2...70) { $0.gap(V3(0, barY, 0), 1.5, [G.torso, G.head]) }) }
    if aid == .machine { rules.append(Rule("ginocchia sul cuscino (cm)", nil, -1.5...0.5) { o in o.gap(o.s.lL.kn - V3(0, 5.6, 0), 0, [G.sL, G.tL]) }) }
    return Move(id: id, title: title, primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: aid == .machine || aid == .band ? 118 : aid == .weight ? 128 : 205, el: 7), rest: 1, frames: 30,
        pose: { a in
            var p = Pose()
            p.pitch = lerp(0, -10, a); p.lum = V3(-3, 0, 0); p.tho = V3(-2, 0, 0); p.neck = V3(lerp(0, -3, a), 0, 0)
            p.shrug = lerp(1.5, -1.5, a)
            switch aid {
            case .machine: p.legs { s in .fk(dirS(lerp(4, 12, a), out: 3, side: s), dirS(-96), V3(0, -0.45, -0.9)) }
            case .band: p.legs { s in .fk(dirS(lerp(-2, 6, a), out: 3, side: s), dirS(lerp(-70, -66, a)), V3(0, -0.8, -0.5)) }
            default: p.legs { s in .fk(dirS(lerp(-4, 4, a), out: 3, side: s), dirS(lerp(-26, -22, a), out: 1, side: s), V3(0, -0.8, -0.35)) }
            }
            let reach = sReach - 0.15, h = halfAt(a)
            p.arms { s in .grip(V3(s * h, barY, 0), pole: pole(s, a)) }
            p.grips { _ in axisAt(a) }
            p.root = V3(0, 90, 0)
            for _ in 0..<12 {
                let k = solve(p)
                let dx = k.L.sh.x - h, low = barY - max(0, reach * reach - dx * dx - k.L.sh.z * k.L.sh.z).squareRoot() - k.L.sh.y
                let hi = barY + 2.5 - k.head.pt(V3(0, 7, 8)).y
                p.root.y += lerp(low, hi, a) * 0.9
                p.root.z += (lerp(0, -9.5, smooth01(a)) - k.L.sh.z) * 0.9
            }
            return p
        },
        props: { k, a in
            var q = Props()
            switch hang {
            case .bar: q.highBar(V3(0, barY, 0), half: 58)
            case .vbar: q.highBar(V3(0, barY, 0), half: 58)
            case .rings:
                for s: Float in [-1, 1] {
                    let g = k.arm(s).grip, ax = axisAt(a), n = normalize(cross(ax, Y1)), top = g + V3(0, 17, 0)
                    q.torus(g + V3(0, 8.5, 0), axis: n, 8.5, 1.4)
                    q.cable(top, V3(s * half, 292, 0))
                }
                q.cap(V3(-40, 292, 0), V3(40, 292, 0), 2.2)
            }
            if hang == .bar && abs(axis.z) > 0.9 {      // impugnature parallele della presa neutra
                for s: Float in [-1, 1] { q.cap(V3(s * half, barY, -7), V3(s * half, barY, 7), 1.5); q.cap(V3(s * half, barY, -7), V3(s * half, barY + 6, 0), 1.0); q.cap(V3(s * half, barY, 7), V3(s * half, barY + 6, 0), 1.0) }
            }
            switch aid {
            case .band:
                let kn = (k.lL.kn + k.lR.kn) / 2 - V3(0, 7.8, 0)
                q.cable(V3(-3, barY, 0), kn + V3(-12, 0, -1)); q.cable(V3(3, barY, 0), kn + V3(12, 0, -1))
                q.cap(kn + V3(-12, 0, -1), kn + V3(12, 0, -1), 0.9)
            case .machine:
                let kn = (k.lL.kn + k.lR.kn) / 2
                let top = V3(0, kn.y - 5.6, kn.z - 7)
                q.pad(top, normal: Y1, up: Z1, halfLong: 10, halfWide: 19)
                q.cap(V3(0, top.y - 9, top.z), V3(0, top.y - 9, 56), 2.6)
                q.box(V3(0, 118, 58), V3(4, 118, 4), round: 1)
                q.box(V3(0, 2, 40), V3(24, 2, 40), round: 1)
                q.cap(V3(0, barY + 8, 58), V3(0, barY + 8, 6), 2.0); q.cap(V3(0, barY + 8, 6), V3(0, barY, 0), 1.6)
            case .weight:
                let c = k.pelvis.o + V3(0, -30, 17)
                q.disc(c, axis: Z1, r: 13, thick: 2.2)
                q.cable(k.pelvis.pt(V3(-9, 8, 9)), c + V3(0, 11, 0)); q.cable(k.pelvis.pt(V3(9, 8, 9)), c + V3(0, 11, 0))
            case .none: break
            }
            return q
        },
        rules: rules, covers: covers, note: note)
}

private func schienaPulls() -> [Move] {
    let ace = "ACE, Pull-ups (indicazioni date nell'incarico, pagina non riletta): braccia distese in basso, mento alla sbarra, gomiti verso il basso"
    let pron: (Float, Float) -> V3 = { s, a in V3(s, -0.25, lerp(0.35, 0.1, a)) }
    let sup: (Float, Float) -> V3 = { s, _ in V3(s * 0.3, -0.2, 1) }
    let neu: (Float, Float) -> V3 = { s, _ in V3(s * 0.5, -0.2, 1) }
    let wide: (Float, Float) -> V3 = { s, _ in V3(s, -0.2, 0.08) }
    var scap = sPull("pullup_scapular", "Trazioni scapolari", half: 27, pole: pron, width: 1.2...1.7, covers: ["fx_scapular_pull_up"], note: "Tecnica comune, fonte non letta: braccia tese, si muovono solo le scapole")
    var dead = sPull("dead_hang", "Sospensione alla sbarra", half: 24, pole: pron, width: 1.0...1.5, covers: ["dead_hang"], note: "Tecnica comune, fonte non letta")
    for (i, m) in [scap, dead].enumerated() {
        var n = m
        let h: Float = i == 0 ? 27 : 24
        n.pose = { a in
            let drop: Float = i == 0 ? lerp(3.5, -2.5, a) : lerp(1.6, 2.2, a)
            var p = Pose(); p.lum = V3(-2, 0, 0); p.shrug = drop
            p.legs { s in .fk(dirS(2, out: 3, side: s), dirS(i == 0 ? -125 : -22, out: 1, side: s), V3(0, -0.8, -0.35)) }
            p.arms { s in .grip(V3(s * h, 225, 0), pole: V3(s, -0.25, 0.35)) }
            p.grips { _ in V3(1, 0, 0) }
            p.root = V3(0, 90, 0)
            for _ in 0..<12 {
                let k = solve(p), dx = k.L.sh.x - h, r = sReach - 0.15
                p.root.y += (225 - max(0, r * r - dx * dx - k.L.sh.z * k.L.sh.z).squareRoot() - k.L.sh.y) * 0.9
                p.root.z += (0 - k.L.sh.z) * 0.9
            }
            return p
        }
        n.rest = i == 0 ? 1 : 0
        if i == 0 { n.props = { _, _ in var q = Props(); q.highBar(V3(0, 225, 0), half: 38, posts: false); return q } }
        n.rules = [
            Rule("braccia tese", nil, 168...180) { $0.elbow() },
            Rule("corpo verticale", nil, 0...6) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("presa / larghezza spalle", nil, 1.0...1.7) { $0.gripWidth },
            Rule("testa libera dalla sbarra (cm)", nil, 0.2...70) { $0.gap(V3(0, 225, 0), 1.5, [G.torso, G.head]) }
        ]
        if i == 0 {
            let start = n.pose
            n.rules.append(Rule("corpo salito con le sole scapole (cm)", 1, 3...10) { $0.s.pelvis.o.y - solve(start(0)).pelvis.o.y })
            scap = n
        } else { dead = n }
    }
    return [
        sPull("chinup", "Trazioni a presa inversa", half: 18, pole: sup, width: 0.8...1.15, covers: ["chin_up"], note: ace + "; presa supina a larghezza spalle"),
        sPull("pullup_neutral", "Trazioni a presa neutra", half: 21, pole: neu, axis: Z1, width: 0.9...1.2, covers: ["neutral_pull_up"], note: ace),
        sPull("pullup_wide", "Trazioni a presa larga", half: 37, pole: wide, width: 1.7...2.1, covers: ["wide_pull_up"], note: ace),
        sPull("pullup_rings", "Trazioni agli anelli", half: 22, pole: neu, hang: .rings, width: 0.9...1.3, covers: ["ring_pull_up"], note: ace + "; anelli liberi di ruotare"),
        sPull("pullup_band", "Trazioni assistite con elastico", half: 27, pole: pron, aid: .band, width: 1.2...1.7, covers: ["fx_band_assisted_pull_up"], note: ace),
        sPull("pullup_assisted_machine", "Trazioni assistite alla macchina", half: 27, pole: pron, aid: .machine, width: 1.2...1.7, covers: ["assisted_pull_up_machine"], note: ace),
        sPull("pullup_weighted", "Trazioni zavorrate", half: 27, pole: pron, aid: .weight, width: 1.2...1.7, covers: ["fx_weighted_pull_ups"], note: ace),
        scap, dead
    ]
}

// MARK: - lat machine

private enum SBar { case lat, vHandle, neutral, single }

private func sLat(_ id: String, _ title: String, half: Float, pole: V3, bar: SBar = .lat, behind: Bool = false,
                  width: ClosedRange<Float>, covers: [String], note: String) -> Move {
    let seat: Float = 46
    let pulley = V3(0, 232, behind ? -6 : 22)
    let one = bar == .single
    func base(_ a: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, seat + 11.3, 0)
        p.pitch = behind ? 2 : lerp(-6, -17, a); p.lum = V3(-3, 0, 0); p.tho = V3(-3, 0, 0)
        p.neck = V3(behind ? lerp(8, 20, a) : lerp(-4, 6, a), 0, 0)
        p.shrug = lerp(1.5, -1.5, a)
        p.legs { s in .ik(V3(s * 14, Dim.ankleY, 42), pole: V3(s * 0.1, 1, 0.6), toe: V3(s * 0.15, 0, 1)) }
        sSit(&p, seat)
        return p
    }
    let ax: V3 = bar == .neutral ? V3(0, 0, 1) : bar == .vHandle ? V3(0, 1, 0.45) : one ? V3(0, 0, 1) : X1
    func ends(_ a: Float) -> (V3, V3) {
        var p0 = base(0); p0.grips { _ in ax }
        var top = V3(half, 180, 10)
        for _ in 0..<6 {
            let k = solve(p0); top = sStraight(k.L.sh, x: one ? half - 6 : half, toward: pulley, slack: 0.5)
            p0.arms { s in .grip(V3(s * top.x, top.y, top.z), pole: V3(s * pole.x, pole.y, pole.z)) }
        }
        let k1 = solve(base(1)); var b = Build(); b.body(k1)
        var low: V3
        if behind {
            // dietro: la sbarra si ferma all'altezza della nuca, senza toccare il collo
            let c = k1.head.pt(V3(0, 5, -11))
            low = touchBar(b, from: c + V3(0, 0, -14), dir: Z1, r: 2.6, half: 14, groups: [G.head, G.torso])
        } else if one {
            low = k1.chest.pt(V3(half + 3, 4, 9))
        } else {
            let n = k1.chest.r.columns.2
            low = touchBar(b, from: k1.chest.pt(V3(0, half > 30 ? 16 : 11, 10)) + n * 16, dir: -n, r: bar == .vHandle ? 4.4 : 1.35, half: max(half - 4, 6))
        }
        return (V3(one ? top.x : 0, top.y, top.z), V3(one ? half : 0, low.y, low.z))
    }
    func at(_ a: Float) -> V3 {
        let (h, l) = ends(a)
        var c = lerp(h, l, a)
        if !behind && !one { c.z += sin(.pi * a) * (bar == .vHandle ? 8 : 5) }
        if behind { c.z -= sin(.pi * a) * 4 }
        return c
    }
    var rules = [
        Rule("braccio quasi teso in alto", 0, 158...180) { $0.elbow() },
        Rule("busto inclinato indietro al massimo 30°", nil, 0...30) { $0.trunk },
        Rule("schiena neutra", nil, -13...6) { $0.spine },
        Rule("gomiti scesi verso il basso alla fine", 1, 0...(behind ? 75 : 62)) { $0.armLift() },
        Rule("glutei sul sedile (cm)", nil, -1.8...0.4) { underside($0.b, x: 7, z: $0.s.pelvis.pt(V3(0, -2, 0)).z) - seat }
    ]
    if !one { rules.append(Rule("presa / larghezza spalle", nil, width) { $0.gripWidth }) }
    if behind {
        rules += [
            Rule("sbarra dietro la testa senza toccarla (cm)", nil, 0.5...40) { $0.gap($0.gripC, 1.35, [G.head, G.torso]) },
            Rule("sbarra all'altezza della nuca, non più giù (cm sopra le spalle)", 1, 4...18) { $0.gripC.y - $0.s.L.sh.y },
            Rule("testa appena in avanti", 1, 10...28) { $0.headTilt }
        ]
    } else if one {
        rules += [
            Rule("mano all'altezza del petto, di lato (cm sotto la spalla)", 1, 4...22) { $0.s.L.sh.y - $0.s.L.grip.y },
            Rule("gomito verso il fianco alla fine", 1, 40...110) { $0.elbow() }
        ]
    } else {
        rules += [
            Rule("attrezzo al petto alto (cm)", 1, -0.4...2.5) { o in o.gap(o.gripC, bar == .vHandle ? 3.2 : 1.35, [G.torso]) },
            Rule("punto d'arrivo sul torace (clavicole ≈ 21)", 1, 9...22) { $0.onChest($0.gripC).y },
            Rule("attrezzo fuori da testa e viso (cm)", nil, 0...80) { $0.gap($0.gripC, 1.35, [G.head]) }
        ]
    }
    return Move(id: id, title: title, primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: behind ? 152 : one ? 128 : 112, el: 10), rest: 1, frames: 28,
        pose: { a in
            var p = base(a)
            let c = at(a)
            if one {
                p.armL = .grip(c, pole: pole)
                let k = solve(p)
                p.armR = .palm(k.lR.hip + (k.lR.kn - k.lR.hip) * 0.55 + V3(-1, 9.5, -3), pole: V3(-1, 0.2, -0.6), hand: V3(0, -0.2, 1))
                p.gripAxisL = ax
            } else {
                p.arms { s in .grip(c + V3(s * half, 0, 0), pole: V3(s * pole.x, pole.y, pole.z)) }
                p.grips { _ in ax }
            }
            return p
        },
        props: { k, a in
            var q = Props()
            q.box(V3(0, seat - 3.5, -2), V3(18, 3.5, 17), round: 2.4)
            q.box(V3(0, (seat - 7) / 2, -2), V3(4, (seat - 7) / 2, 4), round: 0.8)
            q.box(V3(0, 2, 14), V3(20, 2, 34), round: 0.8)
            let m = k.lL.hip + (k.lL.kn - k.lL.hip) * 0.72
            q.roller(V3(0, m.y + 10.6, m.z), half: 24, r: 4.4)
            q.pulley(pulley, column: V3(0, 0, behind ? 60 : 72), height: 238)
            let c = one ? k.L.grip : (k.L.grip + k.R.grip) / 2
            switch bar {
            case .lat:
                let w = max(half + 5, 24)
                if half > 30 {
                    q.cap(c - V3(half - 7, 0, 0), c + V3(half - 7, 0, 0), 1.35)
                    for s: Float in [-1, 1] { q.cap(c + V3(s * (half - 7), 0, 0), c + V3(s * (half + 9), -5, 0), 1.35) }
                } else { q.cap(c - V3(w, 0, 0), c + V3(w, 0, 0), 1.35) }
                q.cable(pulley, c)
            case .neutral:
                q.cap(c - V3(half, -6, 0), c + V3(half, 6, 0), 1.3)
                for s: Float in [-1, 1] { let g = c + V3(s * half, 0, 0); q.cap(g - V3(0, 0, 6), g + V3(0, 0, 6), 1.4); q.cap(g + V3(0, 0, 6), g + V3(0, 6, 0), 0.9); q.cap(g - V3(0, 0, 6), g + V3(0, 6, 0), 0.9) }
                q.cable(pulley, c + V3(0, 6, 0))
            case .vHandle:
                let u = normalize(pulley - c), apex = c + u * 14
                for s: Float in [-1, 1] { let g = c + V3(s * half, 0, 0), d = normalize(V3(0, 1, 0.45)); q.cap(g - d * 5, g + d * 5, 1.4); q.cap(g + d * 5, apex, 0.9) }
                q.cable(pulley, apex)
            case .single:
                let u = normalize(pulley - c), apex = c + u * 13
                q.cap(c - V3(0, 0, 5.5), c + V3(0, 0, 5.5), 1.4)
                q.cap(c - V3(0, 0, 5.5), apex, 0.8); q.cap(c + V3(0, 0, 5.5), apex, 0.8)
                q.cable(pulley, apex)
            }
            return q
        },
        rules: rules, covers: covers, note: note)
}

private func sStraightArm(_ id: String, _ title: String, rope: Bool, covers: [String]) -> Move {
    let pulley = V3(0, 222, 95)
    func base() -> Pose {
        var p = Pose(); p.plant(half: 13, out: 10)
        p.pitch = 24; p.lum = V3(-2, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(-10, 0, 0)
        p.root = V3(0, 88, -8); p.kneeAngle(158)
        p.balance(12, over: 1)
        return p
    }
    let stance = base()
    let half0: Float = rope ? 9 : 20, half1: Float = rope ? 23 : 20
    func hand(_ deg: Float, _ half: Float) -> V3 {
        // la spalla si sposta col braccio: la distanza si misura dalla spalla vera
        var p = stance, h = V3(half, 100, 30)
        for _ in 0..<5 {
            let sh = solve(p).L.sh, r = sReach - 1.3, dx = half - sh.x
            let l = max(0, r * r - dx * dx).squareRoot()
            h = V3(half, sh.y - l * cos(rad(deg)), sh.z + l * sin(rad(deg)))
            p.arms { s in .grip(V3(s * h.x, h.y, h.z), pole: V3(s * 0.8, -0.1, -0.6)) }
        }
        return h
    }
    var end: Float = rope ? 2 : 45
    if !rope {
        let k = solve(stance); var b = Build(); b.body(k)
        while end > -20 {
            let c = hand(end, half1)
            let d = (-8...8).map { bodyDist(b, V3(Float($0) * 3, c.y, c.z), groups: [G.torso, G.tL, G.tR]) }.min()! - 1.35
            if d < 1.0 { break }; end -= 0.5
        }
    }
    return Move(id: id, title: title, primary: [.schiena], secondary: [.tricipiti], cam: Cam(az: 68, el: 9), rest: 1, frames: 28,
        pose: { t in
            var p = stance
            let h = hand(lerp(132, end, t), lerp(half0, half1, smooth01((t - 0.4) / 0.6)))
            p.arms { s in .grip(V3(s * h.x, h.y, h.z), pole: V3(s * 0.8, -0.1, -0.6)) }
            p.grips { _ in rope ? V3(0, 0, 1) : V3(1, 0, 0) }
            return p
        },
        props: { k, _ in
            var q = Props()
            q.pulley(pulley, column: V3(0, 0, 130), height: 228)
            let c = (k.L.grip + k.R.grip) / 2
            if rope {
                let knot = c + normalize(pulley - c) * 16
                for s: Float in [1, -1] { let g = k.arm(s).grip; q.cap(g, knot, 1.1); q.ball(g - normalize(knot - g) * 6, 2.4) }
                q.cable(pulley, knot)
            } else {
                q.cap(c - V3(28, 0, 0), c + V3(28, 0, 0), 1.35); q.cable(pulley, c)
            }
            return q
        },
        rules: [
            Rule("braccia quasi tese per tutta la corsa", nil, 150...174) { $0.elbow() },
            Rule("partenza sopra l'altezza delle spalle (cm)", 0, 20...55) { $0.gripC.y - $0.s.L.sh.y },
            Rule("arrivo ai fianchi o alle cosce (cm sopra il bacino)", 1, -20...12) { $0.gripC.y - $0.s.pelvis.o.y },
            Rule("busto leggermente inclinato e fermo", nil, 15...32) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("ginocchia morbide", nil, 145...170) { $0.knee() }
        ],
        covers: covers, load: 12, note: "Tecnica comune, fonte non letta")
}

private func schienaLats() -> [Move] {
    let ace = "ACE, Seated Lat Pulldown (indicazioni date nell'incarico, pagina non riletta): busto indietro non oltre 30°, barra al petto alto, gomiti verso il basso"
    return [
        sLat("lat_pulldown", "Lat machine", half: 36, pole: V3(0.5, -1, -0.1), width: 1.6...2.0, covers: ["lat_machine", "fx_full_range_of_motion_lat_pulldown"], note: ace),
        sLat("lat_pulldown_close", "Lat machine a presa stretta", half: 14, pole: V3(0.45, -1, 0.3), width: 0.6...0.85, covers: ["lat_machine_close", "fx_close_grip_front_lat_pulldown"], note: ace),
        sLat("lat_pulldown_reverse", "Lat machine a presa inversa", half: 18, pole: V3(0.15, -1, 0.7), width: 0.8...1.1, covers: ["lat_machine_reverse", "fx_underhand_cable_pulldowns"], note: ace),
        sLat("lat_pulldown_neutral", "Lat machine a presa neutra", half: 24, pole: V3(0.45, -1, 0.2), bar: .neutral, width: 1.0...1.4, covers: ["lat_machine_neutral"], note: ace),
        sLat("lat_pulldown_v", "Lat machine con maniglia a V", half: 6, pole: V3(0.35, -1, 0.6), bar: .vHandle, width: 0.2...0.45, covers: ["fx_v_bar_pulldown"], note: ace),
        sLat("lat_pulldown_one_arm", "Lat machine a un braccio", half: 30, pole: V3(0.45, -1, -0.2), bar: .single, width: 0...3, covers: ["fx_one_arm_lat_pulldown"], note: "Tecnica comune, fonte non letta"),
        sLat("lat_pulldown_behind_neck", "Lat machine dietro la nuca", half: 36, pole: V3(0.5, -1, 0), behind: true, width: 1.6...2.0, covers: ["fx_wide_grip_pulldown_behind_the_neck"], note: "Tecnica comune, fonte non letta. Variante sconsigliata a chi ha poca mobilità di spalla"),
        sStraightArm("straight_arm_pulldown", "Pulldown a braccia tese", rope: false, covers: ["straight_arm_pulldown"]),
        sStraightArm("straight_arm_pulldown_rope", "Pulldown a braccia tese con corda", rope: true, covers: ["fx_rope_straight_arm_pulldown"])
    ]
}

// MARK: - rematori a busto inclinato

private func sBentStance(pitch: Float, knee: Float = 148, kg: Float, half: Float = 11) -> Pose {
    var p = Pose(); p.plant(half: half, out: 10)
    p.pitch = pitch; p.lum = V3(-3, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(-16, 0, 0)
    p.root = V3(0, 80, -15); p.kneeAngle(knee)
    for _ in 0..<3 { p.balance(kg, over: 4) { s in s.chest.o + V3(0, -45, 0) }; p.kneeAngle(knee) }
    return p
}

private enum SLoad { case bar, smith, dumbbells, kettlebells }

private func sBentRow(_ id: String, _ title: String, half: Float, cy: Float, pole: V3, load: SLoad, axis: V3 = V3(1, 0, 0),
                      pitch: Float = 66, alternate: Bool = false, extra: [Rule] = [], covers: [String], primary: [Mu] = [.schiena],
                      secondary: [Mu] = [.bicipiti], note: String) -> Move {
    let free = load == .dumbbells || load == .kettlebells
    let stance = sBentStance(pitch: pitch, kg: 40)
    let k0 = solve(stance); var b0 = Build(); b0.body(k0)
    let n = k0.chest.r.columns.2
    var low = V3(0, 0, 0), high = V3(0, 0, 0)
    if free {
        let x: Float = load == .kettlebells ? 26 : 24
        low = sStraight(k0.L.sh, x: x, toward: k0.L.sh - V3(0, 100, 0), slack: 0.3)
        high = k0.chest.pt(V3(x + 1, cy, 4))
    } else {
        high = touchBar(b0, from: k0.chest.pt(V3(0, cy, 10)) + n * 18, dir: -n, half: half - 4)
        low = hangBar(stance, gx: half)
        if load == .smith {
            // guide inclinate e dritte: la partenza avanza finché tutto il percorso resta fuori dalle gambe
            var b = Build(); b.body(k0)
            for _ in 0..<80 {
                let d = (0...10).flatMap { i in (-8...8).map { bodyDist(b, lerp(low, high, Float(i) / 10) + V3(Float($0) / 8 * half, 0, 0), groups: legsG) - 1.35 } }.min()!
                if d > 0.1 { break }
                low = sStraight(k0.L.sh, x: half, toward: V3(0, low.y, low.z + 1), slack: 0.3); low.x = 0
            }
        }
    }
    func at(_ t: Float) -> V3 {
        var c = lerp(low, high, t)
        if load == .bar { c.z += sin(.pi * t) * 4 }
        return c
    }
    var rules = [
        Rule("busto inclinato e fermo", nil, (pitch - 12)...(pitch + 6)) { $0.trunk },
        Rule("schiena neutra", nil, -12...6) { $0.spine },
        Rule("ginocchia morbide", nil, 135...165) { $0.knee() },
        Rule("braccio teso in partenza", 0, 164...180) { $0.elbow() },
        Rule("gomito dietro il busto alla fine (cm dal centro del torace)", alternate ? 0.25 : 1, -45...(-4)) { sElbowBack($0) },
        Rule("presa / larghezza spalle", 0, free ? 0.9...1.5 : (2 * half / Dim.biacromial - 0.05)...(2 * half / Dim.biacromial + 0.05)) { $0.gripWidth }
    ]
    if !free {
        rules += [
            Rule("sbarra a contatto col tronco alla fine (cm)", 1, -0.4...0.6) { barGap($0.b, $0.gripC) },
            Rule("punto d'arrivo sul torace (capezzoli ≈ 7,5; ombelico ≈ -12)", 1, (cy - 4)...(cy + 4)) { $0.onChest($0.gripC).y },
            Rule("sbarra davanti alle gambe (cm)", nil, -0.5...60) { sBarLegs($0, $0.gripC, half) }
        ]
    } else {
        rules.append(Rule("mano al fianco alla fine (torace)", alternate ? 0.25 : 1, (cy - 4)...(cy + 4)) { $0.onChest($0.s.L.grip).y })
    }
    rules += extra
    return Move(id: id, title: title, primary: primary, secondary: secondary, cam: Cam(az: free ? 52 : 56, el: 12), rest: alternate ? 0.25 : 1, frames: alternate ? 30 : 28, loop: alternate,
        pose: { t in
            var p = stance
            if free {
                let a: Float = alternate ? (t < 0.5 ? 1 - abs(4 * t - 1) : 0) : t
                let c: Float = alternate ? (t >= 0.5 ? 1 - abs(4 * t - 3) : 0) : t
                p.arms { s in let g = at(s > 0 ? a : c); return .grip(V3(s * g.x, g.y, g.z), pole: V3(s * pole.x, pole.y, pole.z)) }
            } else {
                let g = at(t)
                p.arms { s in .grip(g + V3(s * half, 0, 0), pole: V3(s * pole.x, pole.y, pole.z)) }
            }
            p.grips { _ in axis }
            return p
        },
        props: { k, _ in
            var q = Props()
            switch load {
            case .bar: q.barbell((k.L.grip + k.R.grip) / 2, half: 80, plate: 15, collar: 65.5)
            case .smith:
                let c = (k.L.grip + k.R.grip) / 2
                q.barbell(c, half: 76, plate: 16, collar: 62)
                let u = normalize(high - low)
                for s: Float in [-1, 1] {
                    let a = V3(s * 56, low.y, low.z - 5)
                    q.cap(a - u * ((low.y - 3) / u.y), a + u * ((165 - low.y) / u.y), 2.2); q.box(V3(s * 56, 2, c.z), V3(3, 2, 30), round: 0.8)
                }
            case .dumbbells: q.dumbbells(k, half: 12, r: 6)
            case .kettlebells: for s: Float in [1, -1] { q.kettlebell(k.arm(s).grip, down: V3(0, -1, 0), axis: axis, r: 8.5) }
            }
            return q
        },
        rules: rules, covers: covers, load: free ? 24 : 40, note: note)
}

private func sOneArm(_ id: String, _ title: String, kettlebell: Bool, covers: [String]) -> Move {
    let top: Float = 44
    var p0 = Pose()
    p0.root = V3(0, 91.5, -12); p0.pitch = 80; p0.lum = V3(-3, 0, 0); p0.tho = V3(-1, 0, 0); p0.neck = V3(-14, 0, 0)
    p0.legL = .fk(dirS(17, out: 3, side: 1), dirS(-93), V3(0, -0.4, -0.92))
    p0.legR = .ik(V3(-25, Dim.ankleY, -14), pole: V3(-0.2, 0, 1), toe: V3(-0.15, 0, 1))
    for _ in 0..<20 { let y = solve(p0).L.sh.y; p0.pitch += (y - (top + 2 + 54.3)) * 0.9 }
    let k0 = solve(p0)
    let support = V3(18, top + 2.2, k0.L.sh.z + 2)
    let x: Float = -23
    let low = sStraight(k0.R.sh, x: x, toward: k0.R.sh - V3(0, 100, 0), slack: 0.3)
    let high = k0.chest.pt(V3(x - 1, -6, 3))
    return Move(id: id, title: title, primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 292, el: 11), rest: 1, frames: 28,
        pose: { t in
            var p = p0
            p.armL = .palm(support, pole: V3(0.3, 0, -1), hand: V3(0, -0.05, 1))
            p.armR = .grip(lerp(low, high, t), pole: V3(-0.25, 0.5, -1))
            p.gripAxisR = V3(0, 0, 1)
            return p
        },
        props: { k, _ in
            var q = Props()
            q.bench(z0: k.lL.an.z - 4, z1: k.L.wr.z + 22, top: top, half: 12)
            var shifted = Props(); shifted.bench(z0: k.lL.an.z - 4, z1: k.L.wr.z + 22, top: top, half: 12)
            q = Props()
            for var pr in shifted.prims { pr.a.x += 15; q.prims.append(pr) }
            q.next = shifted.next
            if kettlebell { q.kettlebell(k.R.grip, axis: V3(0, 0, 1), r: 8.5) } else { q.dumbbell(k.R.grip, axis: V3(0, 0, 1), half: 13, r: 6.2) }
            return q
        },
        rules: [
            Rule("schiena quasi parallela al pavimento", nil, 68...90) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("braccio che tira disteso in partenza", 0, 164...180) { $0.elbow(-1) },
            Rule("mano al fianco alla fine (torace)", 1, -11...(-1)) { $0.onChest($0.s.R.grip).y },
            Rule("gomito oltre la schiena alla fine (cm)", 1, -45...(-6)) { $0.onChest($0.s.R.el).z },
            Rule("braccio d'appoggio quasi teso", nil, 160...180) { $0.elbow(1) },
            Rule("ginocchio appoggiato alla panca (cm)", nil, -1.8...0.8) { $0.s.lL.kn.y - 5.6 - top },
            Rule("spalle in linea (dislivello, cm)", nil, -4...4) { $0.s.L.sh.y - $0.s.R.sh.y }
        ],
        covers: covers, note: "Tecnica comune, fonte non letta")
}

private func sTBar(_ id: String, _ title: String, covers: [String]) -> Move {
    let stance = sBentStance(pitch: 62, knee: 142, kg: 40, half: 18)
    let k0 = solve(stance); var b0 = Build(); b0.body(k0)
    let n = k0.chest.r.columns.2
    let pivot = V3(0, 5, -118)
    let lowH = sStraight(k0.L.sh, x: 6, toward: k0.L.sh - V3(0, 100, 0), slack: 0.3)
    let topBar = touchBar(b0, from: k0.chest.pt(V3(0, -4, 10)) + n * 22, dir: -n, r: 2.0, half: 4)
    var highH = topBar - V3(0, 7, 0)
    for _ in 0..<60 {
        let at = highH + V3(0, 7, 0), end = at + normalize(at - pivot) * 26
        if (0...30).map({ bodyDist(b0, lerp(pivot, end, Float($0) / 30), groups: [G.torso, G.head]) - 1.6 }).min()! > 0 { break }
        highH.y -= 0.25
    }
    return Move(id: id, title: title, primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 64, el: 12), rest: 1, frames: 28,
        pose: { t in
            var p = stance
            let h = lerp(V3(0, lowH.y, lowH.z), V3(0, highH.y, highH.z), t)
            p.arms { s in .grip(h + V3(s * 6, 0, 0), pole: V3(s * 0.55, 0.5, -1)) }
            p.grips { _ in V3(0, 0, 1) }
            return p
        },
        props: { k, _ in
            var q = Props()
            let h = (k.L.grip + k.R.grip) / 2, at = h + V3(0, 7, 0), u = normalize(at - pivot)
            q.cap(pivot, at + u * 26, 1.6)
            q.box(V3(0, 3, pivot.z), V3(8, 3, 8), round: 1.5)
            let l = q.label(); q.plateLabels.insert(l)
            q.cyl(at + u * 15, at + u * 20, 14, round: 0.8, label: l)
            for s: Float in [-1, 1] { let g = h + V3(s * 6, 0, 0); q.cap(g - V3(0, 0, 5), g + V3(0, 0, 5), 1.4); q.cap(g, at, 0.9) }
            return q
        },
        rules: [
            Rule("busto inclinato e fermo", nil, 50...68) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("ginocchia morbide", nil, 130...165) { $0.knee() },
            Rule("braccia distese in partenza", 0, 164...180) { $0.elbow() },
            Rule("gomiti oltre la schiena alla fine (cm)", 1, -45...(-4)) { sElbowBack($0) },
            Rule("barra a contatto o quasi col tronco alla fine (cm, punto più vicino)", 1, -0.5...1.5) { o in (0...30).map { o.gap(lerp(pivot, o.gripC + V3(0, 7, 0) + normalize(o.gripC + V3(0, 7, 0) - pivot) * 26, Float($0) / 30), 1.6, [G.torso, G.head]) }.min()! },
            Rule("barra fuori dalle gambe (cm)", nil, -0.3...60) { o in (0...10).map { o.gap(lerp(pivot, o.gripC + V3(0, 7, 0), Float($0) / 10), 1.6, legsG) }.min()! }
        ],
        covers: covers, load: 40, note: "Tecnica comune, fonte non letta")
}

private func schienaBentRows() -> [Move] {
    let note = "Tecnica comune, fonte non letta: busto fermo, schiena neutra, attrezzo verso il basso torace o l'ombelico"
    let pr = V3(0.75, 0.45, -0.85), sup = V3(0.2, 0.35, -1), db = V3(0.4, 0.45, -1)
    return [
        sBentRow("row_barbell", "Rematore con bilanciere", half: 27, cy: -5, pole: pr, load: .bar, covers: ["barbell_row"], note: note),
        sBentRow("row_barbell_underhand", "Rematore con bilanciere a presa inversa", half: 20, cy: -9, pole: sup, load: .bar, covers: ["fx_reverse_grip_bent_over_rows"], note: note),
        sBentRow("row_barbell_rear_delt", "Rematore per deltoidi posteriori", half: 37, cy: 10, pole: V3(1, 0.3, -0.12), load: .bar, pitch: 72,
                 extra: [Rule("gomiti larghi, lontani dai fianchi alla fine", 1, 65...100) { $0.armLift() }], covers: ["fx_barbell_rear_delt_row"], primary: [.spalle], secondary: [.schiena], note: note),
        sOneArm("row_dumbbell_one_arm", "Rematore con manubrio", kettlebell: false, covers: ["db_row"]),
        sOneArm("row_kettlebell_one_arm", "Rematore con kettlebell", kettlebell: true, covers: ["kb_row"]),
        sBentRow("row_dumbbells", "Rematore con due manubri", half: 24, cy: -5, pole: db, load: .dumbbells, covers: ["fx_bent_over_two_dumbbell_row"], note: note),
        sBentRow("row_dumbbells_neutral", "Rematore con due manubri a presa neutra", half: 24, cy: -5, pole: V3(0.2, 0.45, -1), load: .dumbbells, axis: Z1, covers: ["fx_bent_over_two_dumbbell_row_with_palms_in"], note: note),
        sBentRow("row_kettlebells", "Rematore con due kettlebell", half: 26, cy: -5, pole: V3(0.25, 0.45, -1), load: .kettlebells, axis: Z1, covers: ["fx_two_arm_kettlebell_row"], note: note),
        sTBar("row_tbar", "T-bar row", covers: ["fx_t_bar_row_with_handle", "fx_bent_over_two_arm_long_bar_row"]),
        sBentRow("row_smith", "Rematore al multipower", half: 27, cy: -5, pole: pr, load: .smith, covers: ["fx_smith_machine_bent_over_row"], note: note),
        sBentRow("row_smith_underhand", "Rematore al multipower a presa inversa", half: 20, cy: -9, pole: sup, load: .smith, covers: ["smith_row"], note: note)
    ]
}

// MARK: - petto in appoggio

private enum SProne { case dbRow, barPull, tbar, rearDelt }

private func sProneBase(_ pitch: Float) -> Pose {
    var p = Pose()
    p.root = V3(0, 77, 0); p.pitch = pitch; p.lum = V3(-2, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(-16, 0, 0)
    let dz = (84.3 * 84.3 - 68.8 * 68.8 as Float).squareRoot()
    p.legs { s in .ik(V3(s * 16, Dim.ankleY, -dz), pole: V3(0, 0.2, 1), toe: V3(s * 0.15, 0, 1)) }
    return p
}

private func sProne(_ id: String, _ title: String, _ kind: SProne, covers: [String]) -> Move {
    let pitch: Float = kind == .barPull ? 62 : kind == .rearDelt ? 58 : 46
    let stance = sProneBase(pitch)
    let k0 = solve(stance)
    let n = k0.chest.r.columns.2, u = k0.chest.r.columns.1
    let face = k0.chest.pt(V3(0, 4, 10.7))
    let halfBar: Float = 27
    var low = sStraight(k0.L.sh, x: kind == .barPull ? halfBar : 23, toward: k0.L.sh - V3(0, 100, 0), slack: 0.4)
    var high = k0.chest.pt(V3(24, kind == .barPull ? 8 : -1, 4))
    if kind == .barPull { high = k0.chest.pt(V3(halfBar, 8, 10.7 + 7 + 1.6)); low.x = halfBar }
    let delt = kind == .rearDelt
    var rules = [
        Rule("petto sull'appoggio (cm)", nil, -1.6...0.4) { $0.gap(face, 0, [G.torso]) },
        Rule("busto inclinato e fermo", nil, (pitch - 8)...(pitch + 4)) { $0.trunk },
        Rule("schiena neutra", nil, -12...6) { $0.spine },
        Rule("braccia distese in partenza", 0, delt ? 150...175 : 164...180) { $0.elbow() },
        Rule("gambe quasi tese, piedi a terra", nil, 160...180) { $0.knee() }
    ]
    if delt {
        rules += [
            Rule("braccia in linea con le spalle alla fine", 1, 75...105) { $0.armLift() },
            Rule("braccia aperte di lato, non tirate ai fianchi", 1, -25...20) { $0.armFront() },
            Rule("gomiti appena flessi e invariati", nil, 150...175) { $0.elbow() }
        ]
    } else {
        rules.append(Rule("gomiti oltre la schiena alla fine (cm)", 1, -45...(kind == .barPull ? -2 : -4)) { sElbowBack($0) })
        if kind == .barPull { rules.append(Rule("bilanciere sotto la panca alla fine (cm)", 1, -0.3...1.5) { o in (o.gripC.x.isFinite ? dot(o.gripC - face, n) : 0) - 7 - 1.35 }) }
    }
    return Move(id: id, title: title, primary: delt ? [.spalle] : [.schiena], secondary: delt ? [.schiena] : [.bicipiti], cam: Cam(az: delt ? 25 : 70, el: delt ? 18 : 9), rest: 1, frames: 28,
        pose: { t in
            var p = stance
            if delt {
                let d0 = normalize(V3(0.12, -1, 0.05))
                let d1 = normalize(k0.chest.dir(V3(1, 0.05, 0.08)))
                let d = slerpDir(d0, d1, t)
                p.arms { s in
                    let up = V3(s * d.x, d.y, d.z)
                    let fo = normalize(up + n * 0.3)
                    return .fk(up, fo)
                }
                p.grips { _ in k0.chest.dir(V3(0, 1, 0)) }
            } else {
                let c = lerp(low, high, t)
                p.arms { s in .grip(V3(s * c.x, c.y, c.z), pole: kind == .barPull ? V3(s * 0.8, 0.3, -0.7) : V3(s * 0.35, 0.45, -1)) }
                p.grips { _ in kind == .barPull ? V3(1, 0, 0) : V3(0, 0, 1) }
            }
            return p
        },
        props: { k, _ in
            var q = Props()
            q.pad(face, normal: -n, up: u, halfLong: 22, halfWide: 11)
            let c = face + n * 9
            q.box(V3(0, max(4, (c.y - 2) / 2), c.z), V3(3.5, max(4, (c.y - 2) / 2), 3.5), round: 1)
            q.box(V3(0, 2, c.z - 8), V3(22, 2, 28), round: 1)
            switch kind {
            case .dbRow, .rearDelt: q.dumbbells(k, half: delt ? 10 : 12, r: delt ? 5 : 6)
            case .barPull: q.barbell((k.L.grip + k.R.grip) / 2, half: 80, plate: 16, collar: 65.5)
            case .tbar:
                let g = (k.L.grip + k.R.grip) / 2, cross = g + n * 9
                for s: Float in [-1, 1] { let h = k.arm(s).grip; q.cap(h - V3(0, 0, 6), h + V3(0, 0, 6), 1.5); q.cap(h, cross + V3(s * 22, 0, 0), 1.3) }
                q.cap(cross - V3(22, 0, 0), cross + V3(22, 0, 0), 1.6)
                let pivot = V3(0, 6, -55)
                q.cap(pivot, cross + normalize(cross - pivot) * 22, 1.8)
                q.box(V3(0, 4, -55), V3(9, 4, 9), round: 1.5)
                let l = q.label(); q.plateLabels.insert(l)
                q.cyl(cross + V3(0, 0, 11), cross + V3(0, 0, 16), 14, round: 0.8, label: l)
            }
            return q
        },
        rules: rules, covers: covers, note: "Tecnica comune, fonte non letta")
}

private func sMachineRow() -> Move {
    let seat: Float = 46
    var p0 = Pose()
    p0.root = V3(0, seat + 11.3, 0); p0.pitch = 4; p0.lum = V3(-3, 0, 0); p0.tho = V3(-2, 0, 0); p0.neck = V3(-4, 0, 0)
    p0.legs { s in .ik(V3(s * 17, Dim.ankleY, 40), pole: V3(s * 0.2, 1, 0.6), toe: V3(s * 0.2, 0, 1)) }
    sSit(&p0, seat)
    let k0 = solve(p0)
    let face = k0.chest.pt(V3(0, 4, 10.8))
    let low = sStraight(k0.L.sh, x: 21, toward: k0.L.sh + V3(0, -22, 100), slack: 0.6)
    let high = k0.chest.pt(V3(24, 0, 7))
    return Move(id: "row_machine", title: "Rematore alla macchina", primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 72, el: 10), rest: 1, frames: 28,
        pose: { t in
            var p = p0
            let c = lerp(low, high, t)
            p.arms { s in .grip(V3(s * c.x, c.y, c.z), pole: V3(s * 0.35, -0.2, -1)) }
            p.grips { _ in V3(0, 1, 0) }
            return p
        },
        props: { k, _ in
            var q = Props()
            q.box(V3(0, seat - 3.5, -2), V3(17, 3.5, 17), round: 2.4)
            q.box(V3(0, (seat - 7) / 2, -2), V3(4, (seat - 7) / 2, 4), round: 0.8)
            q.pad(face, normal: -k0.chest.r.columns.2, up: k0.chest.r.columns.1, halfLong: 12, halfWide: 12)
            q.box(V3(0, face.y / 2, face.z + 12), V3(3.5, face.y / 2, 3.5), round: 1)
            q.box(V3(0, 2, 30), V3(30, 2, 52), round: 1)
            for s: Float in [-1, 1] {
                let h = k.arm(s).grip
                q.cap(h - V3(0, 7, 0), h + V3(0, 7, 0), 1.5)
                q.cap(h + V3(0, 7, 0), V3(s * 33, face.y + 34, 70), 1.6)
                q.box(V3(s * 33, (face.y + 34) / 2, 72), V3(2.4, (face.y + 34) / 2, 2.4), round: 0.8)
            }
            return q
        },
        rules: [
            Rule("petto sull'appoggio (cm)", nil, -1.6...0.4) { $0.gap(face, 0, [G.torso]) },
            Rule("busto fermo", nil, 0...10) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("braccia quasi distese in partenza", 0, 160...180) { $0.elbow() },
            Rule("mani ai lati delle costole alla fine (torace)", 1, -5...6) { $0.onChest($0.s.L.grip).y },
            Rule("gomiti oltre la schiena alla fine (cm)", 1, -45...(-4)) { sElbowBack($0) },
            Rule("glutei sul sedile (cm)", nil, -1.8...0.4) { underside($0.b, x: 7, z: $0.s.pelvis.pt(V3(0, -2, 0)).z) - seat }
        ],
        covers: ["machine_row", "low_row_machine"], note: "Tecnica comune, fonte non letta")
}

private func schienaSupportedRows() -> [Move] {
    [
        sProne("row_incline_dumbbells", "Rematore su panca inclinata con manubri", .dbRow, covers: ["fx_dumbbell_incline_row"]),
        sProne("row_incline_barbell", "Rematore prono su panca inclinata", .barPull, covers: ["fx_incline_bench_pull", "fx_straight_bar_bench_mid_rows"]),
        sProne("row_tbar_supported", "T-bar row con petto in appoggio", .tbar, covers: ["t_bar_row_machine", "fx_lying_t_bar_row"]),
        sProne("rear_delt_raise_prone", "Alzate posteriori prone sulla panca", .rearDelt, covers: ["fx_lying_rear_delt_raise"]),
        sMachineRow()
    ]
}

// MARK: - pulley

private func sCableRow(_ id: String, _ title: String, one: Bool, covers: [String]) -> Move {
    let seat: Float = 38, pulley = V3(one ? 10 : 0, 66, 138)
    func base(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, seat + 11.3, 0); p.pitch = lerp(10, -4, smooth01(t)); p.lum = V3(-3, 0, 0); p.tho = V3(-2, 0, 0); p.neck = V3(-3, 0, 0)
        p.protract = lerp(2, -1.5, t)
        p.legs { s in .ik(V3(s * 13, 31, 80), pole: V3(s * 0.08, 1, 0.1), toe: V3(s * 0.08, 1, 0.3)) }
        sSit(&p, seat)
        return p
    }
    let gx: Float = one ? 17 : 8
    let k0 = solve(base(0))
    var low = V3(gx, 80, 60)
    do {
        var p = base(0)
        for _ in 0..<5 { low = sStraight(solve(p).L.sh, x: gx, toward: pulley, slack: 0.6); p.armL = .grip(low, pole: V3(0.9, -0.3, -1)) }
    }
    if !one { low.x = 0 }
    let k1 = solve(base(1)); var b1 = Build(); b1.body(k1)
    let n = k1.chest.r.columns.2
    var high = touchBar(b1, from: k1.chest.pt(V3(0, -7, 10)) + n * 16, dir: -n, r: 2.2, half: gx)
    if one { high = k1.chest.pt(V3(20, -5, 8)) }
    var rules = [
        Rule("busto quasi fermo e vicino alla verticale", nil, 0...14) { $0.trunk },
        Rule("schiena neutra", nil, -12...6) { $0.spine },
        Rule("gambe leggermente piegate", nil, 135...168) { $0.knee() },
        Rule("braccio quasi disteso in partenza", 0, 160...180) { $0.elbow() },
        Rule("gomito oltre la schiena alla fine (cm)", 1, -45...(-6)) { sElbowBack($0) },
        Rule("glutei sul sedile (cm)", nil, -1.8...0.6) { underside($0.b, x: 7, z: $0.s.pelvis.pt(V3(0, -2, 0)).z) - seat }
    ]
    if one { rules.append(Rule("mano al fianco alla fine (torace)", 1, -10...0) { $0.onChest($0.s.L.grip).y }) }
    else {
        rules.append(Rule("maniglia all'addome alla fine (cm)", 1, -0.5...1.5) { $0.gap($0.gripC, 2.2, [G.torso]) })
        rules.append(Rule("punto d'arrivo sul tronco (ombelico ≈ -12)", 1, -11...(-2)) { $0.onChest($0.gripC).y })
    }
    return Move(id: id, title: title, primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: one ? 58 : 72, el: 10), rest: 1, frames: 28,
        pose: { t in
            var p = base(t)
            let c = lerp(low, high, t)
            if one {
                p.armL = .grip(c, pole: V3(0.6, -0.3, -1)); p.gripAxisL = V3(0, 1, 0)
                let k = solve(p)
                p.armR = .palm(k.lR.hip + (k.lR.kn - k.lR.hip) * 0.45 + V3(-2, 9.5, -2), pole: V3(-1, 0, -0.6), hand: V3(0, -0.1, 1))
            } else {
                p.arms { s in .grip(c + V3(s * gx, 0, 0), pole: V3(s * 0.9, -0.3, -1)) }
                p.grips { _ in V3(0, 1, 0) }
            }
            return p
        },
        props: { k, _ in
            var q = Props()
            q.box(V3(0, seat - 3.5, 12), V3(14, 3.5, 34), round: 2.4)
            q.box(V3(0, (seat - 7) / 2, 0), V3(4, (seat - 7) / 2, 4), round: 0.8)
            for s: Float in [-1, 1] { q.pad(V3(s * 13, 37, 91), normal: V3(0, 0.25, -1), up: V3(0, 1, 0.25), halfLong: 13, halfWide: 8, thick: 2.5) }
            q.box(V3(0, 2, 70), V3(20, 2, 70), round: 0.8)
            q.pulley(pulley, column: V3(pulley.x, 0, 146), height: 120)
            let c = one ? k.L.grip : (k.L.grip + k.R.grip) / 2
            let apex = c + normalize(pulley - c) * 14
            for h in one ? [k.L.grip] : [k.L.grip, k.R.grip] { q.cap(h - V3(0, 5.5, 0), h + V3(0, 5.5, 0), 1.4); q.cap(h - V3(0, 5.5, 0), apex, 0.8); q.cap(h + V3(0, 5.5, 0), apex, 0.8) }
            q.cable(pulley, apex)
            return q
        },
        rules: rules, covers: covers, note: "Tecnica comune, fonte non letta")
}

private func sRower() -> Move {
    let seat: Float = 36, wheel = V3(0, 60, 138)
    func state(_ t: Float) -> (legs: Float, back: Float, arms: Float) {
        if t <= 0.5 {
            let x = t * 2
            return (smooth01(x / 0.65), smooth01((x - 0.35) / 0.4), smooth01((x - 0.52) / 0.48))
        }
        let x = (t - 0.5) * 2
        return (1 - smooth01((x - 0.42) / 0.58), 1 - smooth01((x - 0.3) / 0.35), 1 - smooth01(x / 0.48))
    }
    func body(_ t: Float) -> (Pose, V3) {
        let s = state(t)
        var p = Pose()
        p.root = V3(0, seat + 11.3, lerp(17, -20.5, s.legs)); p.pitch = lerp(24, -17, s.back); p.lum = V3(-1, 0, 0); p.neck = V3(lerp(-8, 6, s.back), 0, 0)
        p.protract = lerp(1.5, -1.5, s.arms)
        p.legs { side in .ik(V3(side * 13, 28, 62), pole: V3(side * 0.15, 1, 0.3), toe: V3(side * 0.12, 0.75, 0.66)) }
        let k = solve(p)
        var far = V3(11, 80, 60), q = p
        for _ in 0..<5 { far = sStraight(solve(q).L.sh, x: 11, toward: wheel, slack: 0.7); q.armL = .grip(far, pole: V3(0.6, -0.25, -1)) }
        let near = k.chest.pt(V3(11, -3, 14.5))
        return (p, lerp(far, near, s.arms))
    }
    return Move(id: "rowing_erg", title: "Vogatore", primary: [.schiena, .quadricipiti], secondary: [.glutei, .femorali, .bicipiti], cam: Cam(az: 78, el: 10), rest: 0.5, frames: 30, loop: true,
        pose: { t in
            var (p, h) = body(t)
            p.arms { s in .grip(V3(s * h.x, h.y, h.z), pole: V3(s * 0.6, -0.25, -1)) }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { k, _ in
            var q = Props()
            q.box(V3(0, seat - 3, k.pelvis.o.z - 3), V3(14, 3, 11), round: 2.4)
            q.box(V3(0, seat - 14, 30), V3(3, 3, 85), round: 1)
            q.box(V3(0, 9, -50), V3(20, 9, 3), round: 1)
            q.cyl(V3(-6, 34, 134), V3(6, 34, 134), 24, round: 2)
            q.box(V3(0, 2, 130), V3(24, 2, 14), round: 1)
            for s: Float in [-1, 1] { q.pad(V3(s * 13, 24, 70), normal: V3(0, 0.66, -0.75), up: V3(0, 0.75, 0.66), halfLong: 15, halfWide: 6.5, thick: 2) }
            let c = (k.L.grip + k.R.grip) / 2
            q.cap(c - V3(20, 0, 0), c + V3(20, 0, 0), 1.4)
            q.cable(c, wheel)
            q.cap(V3(0, 34, 134), wheel, 2)
            return q
        },
        rules: [
            Rule("attacco: ginocchia piegate", 0, 55...95) { $0.knee() },
            Rule("attacco: stinco vicino alla verticale (gradi)", 0, 0...25) { $0.shin() },
            Rule("attacco: braccia tese", 0, 160...180) { $0.elbow() },
            Rule("attacco: busto in avanti", 0, 15...35) { $0.trunk },
            Rule("finale: gambe quasi distese", 0.5, 160...178) { $0.knee() },
            Rule("finale: busto appena indietro", 0.5, 8...25) { $0.trunk },
            Rule("finale: impugnatura alle costole basse (torace)", 0.5, -8...5) { $0.onChest($0.gripC).y },
            Rule("braccia ancora tese quando le gambe spingono", 0.15, 160...180) { $0.elbow() },
            Rule("schiena neutra", nil, -12...6) { $0.spine }
        ],
        covers: ["rowing_machine"], feetMove: false, note: "Sequenza gambe, busto, braccia e ritorno inverso: tecnica comune, fonte non letta")
}

private func schienaSeatedRows() -> [Move] {
    [
        sCableRow("cable_row_seated", "Pulley", one: false, covers: ["seated_cable_row"]),
        sCableRow("cable_row_one_arm", "Pulley a un braccio", one: true, covers: ["cable_row_single", "fx_seated_one_arm_cable_pulley_rows"]),
        sRower()
    ]
}

// MARK: - rematore inverso

private enum SGear { case bar, straps, rings }

private func sInverted(_ id: String, _ title: String, _ gear: SGear, covers: [String]) -> Move {
    let z0: Float = 70
    func body(_ deg: Float) -> Pose {
        var p = Pose()
        let c = cos(rad(deg)), s = sin(rad(deg))
        var ankle = V3(0, 8, z0)
        p.pitch = -(90 - deg); p.lum = V3(-2, 0, 0); p.neck = V3(8, 0, 0)
        for _ in 0..<5 {
            p.root = ankle + V3(0, s, -c) * 84.6
            p.legs { side in .ik(V3(side * 10, ankle.y, ankle.z), pole: V3(0, 1, 0.5), toe: V3(side * 0.08, 0.85, 0.53)) }
            let f = solve(p).lL.foot
            let low = [V3(0, 17, -Dim.ankleY), V3(0, -6, -Dim.ankleY)].map { f.pt($0).y }.min()!
            ankle.y -= low
        }
        return p
    }
    let top: Float = 40
    let k1 = solve(body(top)); var b1 = Build(); b1.body(k1)
    let n = k1.chest.r.columns.2
    let half: Float = gear == .bar ? 27 : 21
    var bar = touchBar(b1, from: k1.chest.pt(V3(0, 7, 10)) + n * 18, dir: -n, half: half - 4)
    if gear != .bar { bar += n * 1.0 }
    var lo: Float = 2, hi: Float = top
    for _ in 0..<30 {
        let m = (lo + hi) / 2, sh = solve(body(m)).L.sh
        let d = length(V3(half, bar.y, bar.z) - sh)
        if d > sReach - 0.4 { lo = m } else { hi = m }
    }
    let bottom = hi
    let anchor: Float = 232
    var rules = [
        Rule("corpo in linea, anche distese", nil, 168...180) { $0.hip() },
        Rule("gambe tese", nil, 165...180) { $0.knee() },
        Rule("schiena neutra", nil, -12...6) { $0.spine },
        Rule("braccia distese in partenza", 0, 164...180) { $0.elbow() },
        Rule("gomiti oltre la schiena alla fine (cm)", 1, -45...(-4)) { sElbowBack($0) },
        Rule("petto alle mani alla fine (cm)", 1, -0.4...2.5) { barGap($0.b, $0.gripC) },
        Rule("punto d'arrivo sul torace (capezzoli ≈ 7,5)", 1, 1...13) { $0.onChest($0.gripC).y }
    ]
    if gear != .bar { rules.append(Rule("presa / larghezza spalle", nil, 0.9...1.2) { $0.gripWidth }) }
    return Move(id: id, title: title, primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 78, el: 9), rest: 1, frames: 28,
        pose: { t in
            var p = body(lerp(bottom, top, t))
            p.arms { s in .grip(V3(s * half, bar.y, bar.z), pole: V3(s * (gear == .bar ? 0.8 : 0.45), -0.45, 0.5)) }
            p.grips { _ in gear == .bar ? V3(1, 0, 0) : normalize(k1.chest.dir(V3(0, 1, 0))) }
            return p
        },
        props: { k, _ in
            var q = Props()
            switch gear {
            case .bar: q.highBar(bar, half: 62)
            case .straps, .rings:
                q.cap(V3(-34, anchor, bar.z - 12), V3(34, anchor, bar.z - 12), 2.2)
                for s: Float in [-1, 1] {
                    let g = k.arm(s).grip, a = V3(s * 14, anchor, bar.z - 12), u = normalize(a - g)
                    if gear == .rings { q.torus(g + u * 8.5, axis: normalize(cross(k1.chest.dir(Y1), u)), 8.5, 1.4); q.cable(g + u * 17, a) }
                    else { let ax = k1.chest.dir(Y1); q.cap(g - ax * 6, g + ax * 6, 1.5); q.cap(g - ax * 6, g + u * 13, 0.7); q.cap(g + ax * 6, g + u * 13, 0.7); q.cable(g + u * 13, a) }
                }
            }
            return q
        },
        rules: rules, covers: covers, note: "Tecnica comune, fonte non letta: corpo rigido, petto verso le mani")
}

private func schienaBodyRows() -> [Move] {
    [
        sInverted("inverted_row", "Rematore inverso alla sbarra", .bar, covers: ["inverted_row", "fx_bodyweight_mid_row"]),
        sInverted("inverted_row_straps", "Rematore alle cinghie", .straps, covers: ["trx_row", "fx_inverted_row_with_straps"]),
        sInverted("inverted_row_rings", "Rematore agli anelli", .rings, covers: ["ring_row"])
    ]
}

// MARK: - face pull, extrarotazione, alzate posteriori

private func sFacePull(_ id: String, _ title: String, band: Bool, covers: [String]) -> Move {
    var p0 = Pose(); p0.stand(half: 14, out: 14, soft: 1.4); p0.lum = V3(-1, 0, 0)
    let k0 = solve(p0)
    let pulley = V3(0, k0.L.sh.y + 20, 112)
    return Move(id: id, title: title, primary: [.spalle], secondary: [.schiena], cam: Cam(az: 142, el: 14), rest: 1, frames: 28,
        pose: { t in
            var p = p0
            p.arms { s in
                let u = slerpDir(V3(s * 0.12, 0.04, 1), V3(s * 0.93, 0.04, -0.33), t)
                let f = slerpDir(V3(-s * 0.2, 0.06, 1), V3(-s * 0.5, 0.74, 0.45), t)
                return .fk(u, f)
            }
            p.grips { s in normalize(lerp(V3(0, 1, 0), V3(s * 0.6, 0.3, -0.7), t)) }
            return p
        },
        props: { k, _ in
            var q = Props()
            let c = (k.L.grip + k.R.grip) / 2
            let knot = V3(0, c.y, c.z + 15)
            for s: Float in [1, -1] {
                let g = k.arm(s).grip
                if band { q.cable(g, pulley) }
                else { q.cap(g, knot, 1.1); q.ball(g + normalize(g - knot) * 5.5, 2.4) }
            }
            if band { q.box(V3(0, 100, 116), V3(3, 100, 3), round: 0.8); q.box(V3(0, 2, 116), V3(16, 2, 16), round: 0.8) }
            else { q.pulley(pulley, column: V3(0, 0, 122), height: 210); q.cable(pulley, knot) }
            return q
        },
        rules: [
            Rule("braccia distese avanti in partenza", 0, 160...180) { $0.elbow() },
            Rule("gomiti all'altezza delle spalle alla fine (cm)", 1, -5...7) { $0.s.L.el.y - $0.s.L.sh.y },
            Rule("gomiti aperti dietro la linea delle spalle (cm)", 1, -14...(-3)) { $0.s.L.el.z - $0.s.L.sh.z },
            Rule("mani ai lati del viso, sopra i gomiti (cm)", 1, 12...35) { $0.s.L.grip.y - $0.s.L.el.y },
            Rule("mani più larghe della testa (cm dal centro)", 1, 12...30) { $0.s.L.grip.x },
            Rule("busto fermo", nil, 0...6) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine }
        ],
        covers: covers, load: 8, note: "Tecnica comune, fonte non letta: tirata verso il viso con extrarotazione")
}

private func sExtRot(_ id: String, _ title: String, band: Bool, covers: [String]) -> Move {
    var p0 = Pose(); p0.stand(half: 12, out: 12, soft: 1)
    func pose(_ t: Float) -> Pose {
        var p = p0
        let a = lerp(-44, 40, t)   // rotazione dell'avambraccio: negativo = davanti all'addome
        p.armR = .fk(dirS(2, out: 5, side: -1), V3(-sin(rad(a)), 0, cos(rad(a))))
        p.gripAxisR = V3(0, 1, 0)
        return p
    }
    let k0 = solve(pose(0))
    let pulley = V3(78, k0.R.el.y, k0.R.el.z + 24)
    return Move(id: id, title: title, primary: [.spalle], cam: Cam(az: 12, el: 24), rest: 1, frames: 26,
        pose: pose,
        props: { k, _ in
            var q = Props()
            if band { q.box(V3(82, 70, pulley.z), V3(3, 70, 3), round: 0.8); q.box(V3(82, 2, pulley.z), V3(14, 2, 14), round: 0.8); q.cable(k.R.grip, V3(79, pulley.y, pulley.z)) }
            else { q.pulley(pulley, column: V3(92, 0, pulley.z), height: 150); q.cable(pulley, k.R.grip) }
            q.cap(k.R.grip - V3(0, 5, 0), k.R.grip + V3(0, 5, 0), 1.4)
            return q
        },
        rules: [
            Rule("gomito al fianco", nil, 0...12) { $0.armLift(-1) },
            Rule("gomito a 90°", nil, 80...100) { $0.elbow(-1) },
            Rule("avambraccio orizzontale (scarto in altezza, cm)", nil, -4...4) { $0.s.R.wr.y - $0.s.R.el.y },
            Rule("partenza: mano davanti all'addome (cm verso il centro)", 0, 14...30) { $0.s.R.grip.x - $0.s.R.el.x },
            Rule("arrivo: avambraccio ruotato in fuori (cm)", 1, -30...(-15)) { $0.s.R.grip.x - $0.s.R.el.x },
            Rule("busto fermo", nil, 0...4) { $0.trunk }
        ],
        covers: covers, note: "Tecnica comune, fonte non letta")
}

private func sExtRotLying() -> Move {
    let u = normalize(V3(1, -0.2, 0.02))
    let f0 = normalize(V3(-0.12, -0.5, 0.86)), f1 = normalize(V3(0.18, 0.82, 0.54))
    return Move(id: "external_rotation_side_lying", title: "Extrarotazione con manubrio sul fianco", primary: [.spalle], cam: Cam(az: 14, el: 22), rest: 1, frames: 26,
        pose: { t in
            var p = Pose()
            p.root = V3(0, 19, 0); p.roll = 80; p.neck = V3(0, 0, -8)
            p.legL = .fk(V3(0.78, -0.2, 0.56), V3(0.82, -0.04, -0.52), V3(0.6, 0, 0.8))      // gambe una appoggiata sull'altra
            p.legR = .fk(V3(0.82, -0.03, 0.57), V3(0.86, 0.0, -0.5), V3(0.6, 0, 0.8))
            p.armL = .fk(u, slerpDir(f0, f1, t))
            p.armR = .fk(V3(-1, 0.0, 0.2), V3(-0.7, 0, 0.7))
            p.gripAxisL = V3(1, 0, 0)
            return p
        },
        props: { k, _ in
            var q = Props()
            q.mat(z0: -30, z1: 45, half: 95)
            q.dumbbell(k.L.grip, axis: V3(1, 0, 0), half: 10, r: 4.6)
            return q
        },
        rules: [
            Rule("gomito a 90°", nil, 76...104) { $0.elbow(1) },
            Rule("gomito appoggiato al fianco (cm dal corpo)", nil, -1...6) { $0.gap($0.s.L.el, 4, [G.torso, G.tL]) },
            Rule("partenza: avambraccio sotto il gomito (cm)", 0, -25...(-10)) { $0.s.L.wr.y - $0.s.L.el.y },
            Rule("arrivo: avambraccio sopra il gomito (cm)", 1, 14...28) { $0.s.L.wr.y - $0.s.L.el.y },
            Rule("braccio fermo", nil, 0...22) { $0.armLift(1) },
            Rule("schiena neutra", nil, -12...6) { $0.spine }
        ],
        covers: ["fx_external_rotation"], note: "Tecnica comune, fonte non letta")
}

private enum SFly { case standing, seated, cable }

private func sReverseFly(_ id: String, _ title: String, _ kind: SFly, covers: [String]) -> Move {
    let seat: Float = 50
    var p0: Pose
    if kind == .seated {
        p0 = Pose(); p0.root = V3(0, seat + 11.3, -6); p0.pitch = 55; p0.lum = V3(6, 0, 0); p0.neck = V3(-22, 0, 0)
        p0.legs { s in .ik(V3(s * 9, Dim.ankleY, 36), pole: V3(s * 0.05, 1, 1), toe: V3(s * 0.05, 0, 1)) }
        sSit(&p0, seat)
    } else {
        p0 = sBentStance(pitch: 72, knee: 148, kg: 14)
    }
    let k0 = solve(p0)
    let n = k0.chest.r.columns.2
    let d1 = normalize(k0.chest.dir(V3(1, 0.04, 0.1)))
    let d0 = normalize(V3(kind == .seated ? 0.3 : 0.1, -1, kind == .seated ? 0.12 : 0.02))
    let py: Float = 8
    var rules = [
        Rule("busto molto inclinato e fermo", nil, 55...82) { $0.trunk },
        Rule("schiena neutra", nil, -12...10) { $0.spine },
        Rule("gomiti appena flessi e invariati", nil, 145...175) { $0.elbow() },
        Rule("braccia in linea con le spalle alla fine", 1, 75...105) { $0.armLift() },
        Rule("braccia aperte di lato, non tirate ai fianchi", 1, -25...25) { $0.armFront() }
    ]
    if kind == .seated { rules.append(Rule("glutei sul sedile (cm)", nil, -1.8...0.8) { underside($0.b, x: 7, z: $0.s.pelvis.pt(V3(0, -2, 0)).z) - seat }) }
    else { rules.append(Rule("ginocchia morbide", nil, 135...165) { $0.knee() }) }
    return Move(id: id, title: title, primary: [.spalle], secondary: [.schiena], cam: Cam(az: 18, el: 18), rest: 1, frames: 28,
        pose: { t in
            var p = p0
            let d = slerpDir(d0, d1, t)
            p.arms { s in
                let up = V3(s * d.x, d.y, d.z)
                return .fk(up, normalize(up + n * 0.34))
            }
            p.grips { _ in V3(0, 0, 1) }
            return p
        },
        props: { k, _ in
            var q = Props()
            switch kind {
            case .seated:
                q.bench(z0: -52, z1: 4, top: seat)
                q.dumbbells(k, half: 10, r: 4.8)
            case .standing: q.dumbbells(k, half: 10, r: 4.8)
            case .cable:
                for s: Float in [-1, 1] {
                    let g = k.arm(s).grip, pl = V3(-s * 82, py, k.L.sh.z)
                    q.cap(g - V3(0, 0, 5), g + V3(0, 0, 5), 1.4)
                    q.box(V3(-s * 90, 40, k.L.sh.z), V3(3, 40, 3), round: 0.8); q.ball(pl, 3.4); q.cap(pl, V3(-s * 90, py, k.L.sh.z), 1.6)
                    q.cable(pl, g)
                }
            }
            return q
        },
        rules: rules, covers: covers, load: kind == .seated ? nil : 14, note: "Tecnica comune, fonte non letta")
}

private func schienaDelts() -> [Move] {
    [
        sFacePull("face_pull", "Face pull", band: false, covers: ["face_pull", "fx_cable_rope_rear_delt_rows"]),
        sFacePull("face_pull_band", "Face pull con elastico", band: true, covers: ["band_face_pull"]),
        sExtRot("external_rotation_cable", "Extrarotazione al cavo", band: false, covers: ["fx_external_rotation_with_cable"]),
        sExtRot("external_rotation_band", "Extrarotazione con elastico", band: true, covers: ["fx_external_rotation_with_band"]),
        sExtRotLying(),
        sReverseFly("rear_delt_raise_bent", "Alzate posteriori con manubri", .standing, covers: ["rear_delt_raise"]),
        sReverseFly("rear_delt_raise_seated", "Alzate posteriori da seduto", .seated, covers: ["fx_seated_bent_over_rear_delt_raise"]),
        sReverseFly("rear_delt_raise_cable", "Alzata laterale ai cavi a busto inclinato", .cable, covers: ["fx_bent_over_low_pulley_side_lateral"])
    ]
}

// MARK: - scrollate

private enum SShrug { case bar, barBehind, dumbbells, cable, machine, smithBehind }

private func sShrug(_ id: String, _ title: String, _ kind: SShrug, covers: [String]) -> Move {
    let behind = kind == .barBehind || kind == .smithBehind
    var p0 = Pose(); p0.stand(half: 12, out: 10, soft: 0.6); p0.neck = V3(0, 0, 0); p0.lum = V3(-2, 0, 0)
    p0.shrug = -0.5
    if behind { p0.pitch = 6; p0.plant(half: 12, out: 10); p0.root = V3(0, Dim.hipY - 1, -3); p0.balance(40, over: 6) { s in s.pelvis.pt(V3(0, -2, -16)) } }
    let k0 = solve(p0); var b0 = Build(); b0.body(k0)
    let half: Float = kind == .dumbbells || kind == .machine ? 25 : kind == .cable ? 16 : 23
    var rest: V3
    if kind == .dumbbells || kind == .machine {
        rest = sStraight(k0.L.sh, x: half, toward: k0.L.sh - V3(0, 100, 0), slack: 0.2)
    } else if behind {
        var best = V3(0, 0, 0)
        let r = (pow(sReach - 0.2, 2) - pow(half - k0.L.sh.x, 2)).squareRoot()
        for i in stride(from: Float(0), through: -45, by: -0.25) {
            let c = V3(0, k0.L.sh.y - r * cos(rad(i)), k0.L.sh.z + r * sin(rad(i)))
            best = c
            let d = (-8...8).flatMap { i in [c, c + V3(0, 6, 0)].map { bodyDist(b0, $0 + V3(Float(i) * 2.6, 0, 0), groups: [G.torso, G.tL, G.tR]) } }.min()! - 1.35
            if d > 0.2 { break }
        }
        rest = V3(half, best.y, best.z)
    } else {
        let c = hangBar(p0, gx: half, reach: sReach - 0.2)
        rest = V3(half, c.y, c.z + (kind == .cable ? 2 : 0.6))
    }
    return Move(id: id, title: title, primary: [.schiena], cam: Cam(az: behind ? 140 : kind == .cable ? 48 : 150, el: 8), rest: 1, frames: 24,
        pose: { t in
            var p = p0
            p.shrug = lerp(-0.5, 6, t)
            let d = solve(p).L.sh - k0.L.sh
            p.arms { s in .grip(V3(s * (rest.x + d.x), rest.y + d.y, rest.z + d.z), pole: V3(s * 0.4, 0, -1)) }
            p.grips { _ in kind == .dumbbells || kind == .machine ? V3(0, 0, 1) : V3(1, 0, 0) }
            return p
        },
        props: { k, _ in
            var q = Props()
            let c = (k.L.grip + k.R.grip) / 2
            switch kind {
            case .bar, .barBehind: q.barbell(c, half: 80, plate: 19, collar: 65.5)
            case .smithBehind:
                q.barbell(c, half: 76, plate: 16, collar: 62)
                for s: Float in [-1, 1] { q.box(V3(s * 56, 105, c.z - 5), V3(2.2, 105, 2.2), round: 0.6); q.box(V3(s * 56, 2, c.z), V3(3, 2, 30), round: 0.8) }
            case .dumbbells: q.dumbbells(k, half: 13, r: 6.5)
            case .cable:
                q.cap(c - V3(26, 0, 0), c + V3(26, 0, 0), 1.35)
                q.pulley(V3(0, 9, 40), column: V3(0, 0, 52), height: 60); q.cable(V3(0, 9, 40), c)
            case .machine:
                for s: Float in [-1, 1] {
                    let g = k.arm(s).grip, pv = V3(s * 34, g.y - 30, -52)
                    q.cap(g - V3(0, 0, 8), g + V3(0, 0, 8), 1.5)
                    q.cap(g + V3(s * 3, 0, -8), V3(s * 34, g.y, g.z - 8), 1.6); q.cap(V3(s * 34, g.y, g.z - 8), pv, 2.0)
                    q.box(V3(s * 34, (g.y - 30) / 2, -54), V3(3, (g.y - 30) / 2, 3), round: 0.8)
                    let l = q.label(); q.plateLabels.insert(l)
                    q.cyl(V3(s * 38, g.y, g.z - 20), V3(s * 43, g.y, g.z - 20), 14, round: 0.8, label: l)
                }
            }
            return q
        },
        rules: [
            Rule("braccia tese", nil, 165...180) { $0.elbow() },
            Rule("spalle salite alla fine (cm)", 1, 4...12) { $0.s.L.sh.y - k0.L.sh.y },
            Rule("spalle in basso in partenza (cm dalla posizione iniziale)", 0, -0.5...0.5) { $0.s.L.sh.y - k0.L.sh.y },
            Rule("spalle su dritte, senza ruotarle avanti o indietro (cm)", nil, -1.5...1.5) { $0.s.L.sh.z - k0.L.sh.z },
            Rule("busto verticale", nil, 0...6) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("attrezzo fuori dal corpo (cm)", nil, -0.6...40) { o in
                if kind == .dumbbells || kind == .machine { return [o.s.L.grip, o.s.R.grip].map { o.gap($0, 3, [G.torso, G.tL, G.tR]) }.min()! }
                return (-4...4).map { o.gap(o.gripC + V3(Float($0) * 4, 0, 0), 1.35, [G.torso, G.tL, G.tR]) }.min()!
            }
        ],
        covers: covers, load: 40, note: "Tecnica comune, fonte non letta: braccia tese, sola elevazione delle spalle")
}

private func schienaShrugs() -> [Move] {
    [
        sShrug("shrug_barbell", "Scrollate con bilanciere", .bar, covers: ["fx_barbell_shrug"]),
        sShrug("shrug_dumbbell", "Scrollate con manubri", .dumbbells, covers: ["fx_dumbbell_shrug"]),
        sShrug("shrug_cable", "Scrollate ai cavi", .cable, covers: ["fx_cable_shrugs"]),
        sShrug("shrug_machine", "Scrollate alla macchina a leva", .machine, covers: ["fx_leverage_shrug"]),
        sShrug("shrug_barbell_behind", "Scrollate con bilanciere dietro la schiena", .barBehind, covers: ["fx_barbell_shrug_behind_the_back"]),
        sShrug("shrug_smith_behind", "Scrollate al multipower dietro la schiena", .smithBehind, covers: ["fx_smith_machine_behind_the_back_shrug"])
    ]
}

// MARK: - tirate al mento

private enum SUp { case bar, dumbbells, oneDumbbell, cable, smith, band }

private func sUpright(_ id: String, _ title: String, _ kind: SUp, covers: [String]) -> Move {
    var p0 = Pose(); p0.stand(half: 12, out: 10, soft: 1); p0.lum = V3(-2, 0, 0)
    let k0 = solve(p0); var b0 = Build(); b0.body(k0)
    let db = kind == .dumbbells || kind == .oneDumbbell
    let half: Float = db || kind == .band ? 14 : kind == .cable ? 13 : 18
    var low = hangBar(p0, gx: half, reach: sReach - 0.3)
    var high = touchBar(b0, from: V3(0, k0.L.sh.y - 11, 45), dir: V3(0, 0, -1), half: half)
    high.z += kind == .smith ? 1.3 : 2.5
    if kind == .smith { let z = max(high.z, low.z - 1.5); high.z = z; low.z = z; low.y = k0.L.sh.y - (pow(sReach - 0.3, 2) - pow(half - k0.L.sh.x, 2) - pow(z - k0.L.sh.z, 2)).squareRoot() }
    low.z += 0.5
    func at(_ t: Float) -> V3 {
        var c = lerp(low, high, t)
        if kind != .smith { c.z += sin(.pi * t) * 3 }
        return c
    }
    let one = kind == .oneDumbbell
    var rules = [
        Rule("braccio teso in partenza", 0, 160...180) { $0.elbow() },
        Rule("gomiti non oltre l'altezza delle spalle", nil, -40...1) { $0.s.L.el.y - $0.s.L.sh.y },
        Rule("braccio al massimo orizzontale", nil, 0...92) { $0.armLift() },
        Rule("gomiti più in alto delle mani alla fine (cm)", 1, 4...30) { $0.s.L.el.y - $0.s.L.grip.y },
        Rule("mani fino al petto alto (cm sotto le spalle)", 1, 4...16) { $0.s.L.sh.y - $0.s.L.grip.y },
        Rule("busto fermo e verticale", nil, 0...6) { $0.trunk },
        Rule("schiena neutra", nil, -12...6) { $0.spine }
    ]
    if !db { rules.append(Rule("barra vicina al corpo senza toccarlo dentro (cm)", nil, -0.4...8) { barGap($0.b, $0.gripC) }) }
    return Move(id: id, title: title, primary: [.spalle], secondary: [.schiena], cam: Cam(az: 32, el: 9), rest: 1, frames: 28,
        pose: { t in
            var p = p0
            let c = at(t)
            if one {
                p.armL = .grip(c + V3(half, 0, 0), pole: V3(1, 0.25, -0.15)); p.gripAxisL = V3(1, 0, 0)
            } else {
                p.arms { s in .grip(c + V3(s * half, 0, 0), pole: V3(s, 0.25, -0.15)) }
                p.grips { _ in V3(1, 0, 0) }
            }
            return p
        },
        props: { k, _ in
            var q = Props()
            let c = (k.L.grip + k.R.grip) / 2
            switch kind {
            case .bar: q.barbell(c, half: 72, plate: 16, collar: 58)
            case .smith:
                q.barbell(c, half: 76, plate: 16, collar: 62)
                for s: Float in [-1, 1] { q.box(V3(s * 56, 105, c.z - 5), V3(2.2, 105, 2.2), round: 0.6); q.box(V3(s * 56, 2, c.z), V3(3, 2, 30), round: 0.8) }
            case .dumbbells: q.dumbbells(k, half: 10, r: 5)
            case .oneDumbbell: q.dumbbell(k.L.grip, half: 10, r: 5)
            case .cable:
                q.cap(c - V3(22, 0, 0), c + V3(22, 0, 0), 1.35)
                q.pulley(V3(0, 9, 34), column: V3(0, 0, 48), height: 60); q.cable(V3(0, 9, 34), c)
            case .band:
                for s: Float in [-1, 1] { let g = k.arm(s).grip; q.cap(g - V3(5, 0, 0), g + V3(5, 0, 0), 1.3); q.cable(g, V3(s * 12, 1.5, 4)) }
            }
            return q
        },
        rules: rules, covers: covers, load: 20, note: "Tecnica comune, fonte non letta: gomiti non oltre le spalle")
}

private func schienaUprights() -> [Move] {
    [
        sUpright("upright_row_barbell", "Tirata al mento con bilanciere", .bar, covers: ["fx_upright_barbell_row"]),
        sUpright("upright_row_dumbbells", "Tirata al mento con manubri", .dumbbells, covers: ["fx_standing_dumbbell_upright_row"]),
        sUpright("upright_row_one_arm", "Tirata al mento con manubrio a un braccio", .oneDumbbell, covers: ["fx_dumbbell_one_arm_upright_row"]),
        sUpright("upright_row_cable", "Tirata al mento ai cavi", .cable, covers: ["fx_upright_cable_row"]),
        sUpright("upright_row_smith", "Tirata al mento al multipower", .smith, covers: ["fx_smith_machine_upright_row"]),
        sUpright("upright_row_band", "Tirata al mento con elastico", .band, covers: ["fx_upright_row_with_bands"])
    ]
}

// MARK: - lombari, bird dog, good morning

private func sRoman() -> Move {
    let hip = V3(0, 88, 0), line: Float = 45
    let leg = V3(0, -cos(rad(line)), -sin(rad(line))), front = V3(0, -sin(rad(line)), cos(rad(line)))
    var probe = Pose(); probe.root = hip; probe.pitch = line
    probe.legs { s in .ik(hip + leg * 84.5 + V3(s * 11, 0, 0), pole: front, toe: front) }
    var b0 = Build(); b0.body(solve(probe))
    var face = hip + leg * 15
    for _ in 0..<60 { if (-3...3).map({ bodyDist(b0, face + V3(Float($0) * 5, 0, 0), groups: [G.tL, G.tR, G.torso]) }).min()! > -0.6 { break }; face += front * 0.25 }
    let ankle = hip + leg * 84.5
    return Move(id: "back_extension_roman", title: "Estensioni lombari alla panca romana", primary: [.schiena], secondary: [.glutei, .femorali], cam: Cam(az: 80, el: 8), rest: 1, frames: 30,
        pose: { t in
            var p = Pose()
            p.root = hip; p.pitch = lerp(115, line, t); p.lum = V3(0, 0, 0); p.neck = V3(-4, 0, 0)
            p.legs { s in .ik(ankle + V3(s * 11, 0, 0), pole: front, toe: front + V3(s * 0.1, 0, 0)) }
            let k = solve(p)
            p.arms { s in .grip(k.chest.pt(V3(-s * 9, s > 0 ? 13 : 10, s > 0 ? 17 : 14)), pole: k.chest.dir(V3(s, -0.8, 0.1))) }
            p.grips { s in k.chest.dir(V3(s * 0.4, 1, 0)) }
            return p
        },
        props: { _, _ in
            var q = Props()
            q.pad(face, normal: -front, up: -leg, halfLong: 9, halfWide: 17)
            let under = face + front * 8
            q.box(V3(0, under.y / 2, under.z), V3(3.5, under.y / 2, 3.5), round: 1)
            q.roller(ankle - front * 8 + leg * 1, half: 20, r: 3.8)
            let plate = ankle + leg * 9.5
            q.pad(plate, normal: -leg, up: front, halfLong: 13, halfWide: 19, thick: 2)
            q.cap(plate + leg * 4, under - V3(0, 25, 0), 2.6)
            q.box(V3(0, 2, -20), V3(24, 2, 52), round: 1)
            return q
        },
        rules: [
            Rule("in basso: busto flesso sull'anca", 0, 95...130) { $0.hip() },
            Rule("in alto: corpo in linea, senza inarcare", 1, 172...180) { $0.hip() },
            Rule("busto non oltre la linea delle gambe (gradi dalla verticale)", 1, 43...48) { $0.trunk },
            Rule("schiena neutra", nil, -8...6) { $0.spine },
            Rule("gambe tese", nil, 165...180) { $0.knee() },
            Rule("cuscino sotto le cosce, sotto le creste iliache (cm)", nil, -1.8...0.8) { o in (-3...3).map { o.gap(face + V3(Float($0) * 5, 0, 0), 0, [G.tL, G.tR, G.torso]) }.min()! },
            Rule("braccia incrociate sul petto (cm dal torace)", nil, 6...24) { $0.onChest($0.s.L.grip).z }
        ],
        covers: ["back_extension"], note: "Tecnica comune, fonte non letta: si risale fino alla linea del corpo")
}

private func sBackMachine() -> Move {
    let seat: Float = 50
    func base(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, seat + 11.3, 0); p.pitch = lerp(43, -4, t); p.neck = V3(-4, 0, 0)
        p.legs { s in .ik(V3(s * 13, 20, 40), pole: V3(s * 0.1, 1, 0.6), toe: V3(s * 0.1, 0.25, 1)) }
        sSit(&p, seat)
        return p
    }
    let spot = V3(0, 13, -13.5)
    return Move(id: "back_extension_machine", title: "Estensioni lombari alla macchina", primary: [.schiena], secondary: [.glutei], cam: Cam(az: 82, el: 8), rest: 1, frames: 28,
        pose: { t in
            var p = base(t)
            let k = solve(p)
            p.arms { s in .grip(k.chest.pt(V3(-s * 9, s > 0 ? 13 : 10, s > 0 ? 17 : 14)), pole: k.chest.dir(V3(s, -0.8, 0.1))) }
            p.grips { s in k.chest.dir(V3(s * 0.4, 1, 0)) }
            return p
        },
        props: { k, _ in
            var q = Props()
            q.box(V3(0, seat - 3.5, 0), V3(16, 3.5, 17), round: 2.4)
            q.box(V3(0, (seat - 7) / 2, 0), V3(4, (seat - 7) / 2, 4), round: 0.8)
            q.box(V3(0, 12, 46), V3(20, 2, 7), round: 1)
            q.box(V3(0, 2, 12), V3(24, 2, 44), round: 1)
            let r = k.chest.pt(spot)
            q.roller(r, half: 17, r: 4.6)
            let pv = V3(21, seat + 11.3, -2)
            q.cap(r + V3(17, 0, 0), pv, 2.0); q.box(V3(pv.x + 2, pv.y / 2, pv.z), V3(2.4, pv.y / 2, 3), round: 0.8)
            return q
        },
        rules: [
            Rule("in partenza: busto flesso in avanti", 0, 38...58) { $0.trunk },
            Rule("alla fine: busto eretto, senza andare indietro a inarcare", 1, 0...8) { $0.trunk },
            Rule("schiena neutra", nil, -8...6) { $0.spine },
            Rule("rullo a contatto con la parte alta della schiena (cm)", nil, -1.8...1) { o in o.gap(o.s.chest.pt(spot), 4.6, [G.torso]) },
            Rule("glutei sul sedile (cm)", nil, -1.8...0.8) { underside($0.b, x: 7, z: $0.s.pelvis.pt(V3(0, -2, 0)).z) - seat }
        ],
        covers: ["back_extension_machine"], note: "Tecnica comune, fonte non letta")
}

private func sSuperman() -> Move {
    return Move(id: "superman", title: "Superman", primary: [.schiena], secondary: [.glutei, .spalle], cam: Cam(az: 88, el: 8), rest: 1, frames: 24,
        pose: { t in
            var p = Pose()
            p.root = V3(0, 11, 0); p.pitch = 90
            p.lum = V3(lerp(0, -13, t), 0, 0); p.tho = V3(lerp(0, -9, t), 0, 0); p.neck = V3(lerp(-22, -18, t), 0, 0)
            p.arms { s in
                let d = slerpDir(V3(s * 0.22, -0.06, 1), V3(s * 0.2, 0.31, 1), t)
                return .fk(d, d)
            }
            p.legs { s in
                let d = slerpDir(V3(s * 0.05, -0.02, -1), V3(s * 0.05, 0.22, -1), t)
                return .fk(d, d, V3(0, -0.25, -1))
            }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { _, _ in var q = Props(); q.mat(z0: -105, z1: 125, half: 30); return q },
        rules: [
            Rule("braccia tese", nil, 165...180) { $0.elbow() },
            Rule("gambe tese", nil, 165...180) { $0.knee() },
            Rule("mani sollevate alla fine (cm)", 1, 22...45) { $0.gripC.y },
            Rule("piedi sollevati alla fine (cm)", 1, 22...45) { $0.s.lL.an.y },
            Rule("petto sollevato alla fine (cm del torace dal pavimento)", 1, 14...28) { $0.s.chest.pt(V3(0, 12, 0)).y },
            Rule("bacino a terra", nil, 10...12) { $0.s.pelvis.o.y },
            Rule("inarcamento moderato", 1, -24...(-8)) { $0.spine }
        ],
        covers: ["arch_hold"], feetMove: true, note: "Tecnica comune, fonte non letta: braccia e gambe sollevate, bacino a terra")
}

private func sBirdDog() -> Move {
    return Move(id: "bird_dog", title: "Bird dog", primary: [.addome], secondary: [.schiena, .glutei], cam: Cam(az: 74, el: 14), rest: 1, frames: 26,
        pose: { t in
            var p = Pose()
            p.root = V3(0, 49.6, -20); p.pitch = 84; p.neck = V3(-8, 0, 0)
            let k = solve(p)
            p.armR = .palm(V3(-19, 2.2, k.R.sh.z + 1), pole: V3(-0.3, 0, -1), hand: V3(0, -0.04, 1))
            // la spalla si sposta quando il braccio sale: la mano si misura dalla spalla vera
            var sh = k.L.sh
            for _ in 0..<6 {
                let from = V3(19, 2.2, k.L.sh.z + 1) - sh
                let d = slerpDir(from, V3(0, 0.04, 1), t), r = lerp(length(from), Dim.ua + Dim.fa - 0.05, t)
                p.armL = .palm(sh + d * r, pole: slerpDir(V3(0.3, 0, -1), V3(0.3, -1, 0), t), hand: slerpDir(V3(0, -0.04, 1), V3(0, 0.06, 1), t))
                sh = solve(p).L.sh
            }
            p.legL = .fk(dirS(0, out: 2, side: 1), dirS(-96), V3(0, -0.4, -0.92))
            p.legR = .fk(slerpDir(dirS(0, out: 2, side: -1), V3(0, 0.02, -1), t), slerpDir(dirS(-96), V3(0, 0.02, -1), t), V3(0, -0.6 - 0.25 * t, -0.8 + 0.2 * t))
            return p
        },
        props: { _, _ in var q = Props(); q.mat(z0: -85, z1: 55, half: 30); return q },
        rules: [
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("braccio sollevato in linea col busto (cm sopra la spalla)", 1, -3...8) { $0.s.L.wr.y - $0.s.L.sh.y },
            Rule("gamba sollevata in linea col busto (cm rispetto all'anca)", 1, -5...6) { $0.s.lR.an.y - $0.s.lR.hip.y },
            Rule("gamba sollevata tesa", 1, 170...180) { $0.knee(-1) },
            Rule("ginocchio d'appoggio sotto l'anca (angolo)", nil, 80...100) { $0.knee(1) },
            Rule("braccio d'appoggio disteso", nil, 160...180) { $0.elbow(-1) },
            Rule("braccio sollevato teso", 1, 168...180) { $0.elbow(1) },
            Rule("busto quasi orizzontale e fermo", nil, 75...90) { $0.trunk }
        ],
        covers: ["bird_dog"], feetMove: true, note: "Tecnica comune, fonte non letta")
}

private enum SGM { case bar, stiff, band, seated }

private func sGoodMorning(_ id: String, _ title: String, _ kind: SGM, covers: [String]) -> Move {
    let bar = V3(0, 22.5, -9.9), seat: Float = 46
    let seated = kind == .seated
    let knee1: Float = kind == .stiff ? 174 : 154
    func base(_ t: Float) -> Pose {
        var p = Pose()
        p.lum = V3(-3, 0, 0); p.tho = V3(-2, 0, 0); p.neck = V3(lerp(-2, -14, t), 0, 0)
        if seated {
            p.root = V3(0, seat + 11.3, -4); p.pitch = lerp(2, 52, t)
            p.legs { s in .ik(V3(s * 24, Dim.ankleY, 34), pole: V3(s * 0.45, 1, 0.6), toe: V3(s * 0.45, 0, 1)) }
            sSit(&p, seat)
        } else {
            p.plant(half: kind == .band ? 14 : 13, out: 10)
            p.pitch = lerp(2, kind == .stiff ? 74 : 72, t)
            p.root = V3(0, 88, lerp(0, -20, t))
            p.kneeAngle(lerp(174, knee1, t))
            for _ in 0..<3 { p.balance(kind == .band ? 5 : 40, over: kind == .stiff ? 6.5 : 4) { s in s.chest.pt(bar) }; p.kneeAngle(lerp(174, knee1, t)) }
        }
        return p
    }
    var rules = [
        Rule("schiena neutra", nil, -12...6) { $0.spine },
        Rule("alla fine: busto inclinato", 1, seated ? 40...65 : 62...80) { $0.trunk },
        Rule("in partenza: busto eretto", 0, 0...8) { $0.trunk }
    ]
    if seated {
        rules += [Rule("glutei sulla panca (cm)", nil, -1.8...0.8) { underside($0.b, x: 7, z: $0.s.pelvis.pt(V3(0, -2, 0)).z) - seat }, Rule("ginocchia piegate, piedi a terra", nil, 75...120) { $0.knee() }]
    } else {
        rules += [
            Rule(kind == .stiff ? "gambe quasi tese" : "ginocchia morbide e quasi ferme", nil, kind == .stiff ? 168...177 : 148...177) { $0.knee() },
            Rule("il bacino va indietro (cm)", 1, -45...(-10)) { $0.s.pelvis.o.z - 0 },
            Rule("stinco quasi verticale", nil, 0...14) { $0.shin() }
        ]
    }
    if kind != .band {
        rules += [
            Rule("asta appoggiata ai trapezi (cm)", nil, -0.6...0.4) { o in barGap(o.b, o.s.chest.pt(bar)) },
            Rule("presa / larghezza spalle", nil, 1.5...1.8) { $0.gripWidth }
        ]
    }
    return Move(id: id, title: title, primary: kind == .seated || kind == .stiff ? [.schiena, .femorali] : [.femorali], secondary: [.glutei, .schiena], cam: Cam(az: 66, el: 9), rest: 1, frames: 30,
        pose: { t in
            var p = base(t)
            let k = solve(p)
            if kind == .band {
                p.arms { s in .grip(k.chest.pt(V3(s * 17, 17, 17)), pole: k.chest.dir(V3(s * 0.5, -1, 0.2))) }
            } else {
                let b = k.chest.pt(bar)
                p.arms { s in .grip(b + V3(s * 33, 0, 0), pole: k.chest.dir(V3(s * 0.55, -1, -0.45))) }
            }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { k, _ in
            var q = Props()
            if kind == .band {
                for s: Float in [-1, 1] { let g = k.arm(s).grip; q.cable(g, V3(s * 13, 1.5, 5)) }
                q.cable(k.L.grip, k.chest.pt(V3(0, 27, -8))); q.cable(k.chest.pt(V3(0, 27, -8)), k.R.grip)
            } else {
                q.barbell(k.chest.pt(bar), half: 80, plate: seated ? 14 : 16, collar: 65.5)
                if seated { q.bench(z0: -52, z1: 8, top: seat) }
            }
            return q
        },
        rules: rules, covers: covers, load: seated ? nil : (kind == .band ? 5 : 40), loadAt: kind == .band || seated ? nil : { $0.chest.pt(bar) },
        note: "Tecnica comune, fonte non letta: cerniera d'anca con schiena neutra")
}

private func schienaLower() -> [Move] {
    [
        sRoman(), sBackMachine(), sSuperman(), sBirdDog(),
        sGoodMorning("good_morning_barbell", "Good morning", .bar, covers: ["good_morning"]),
        sGoodMorning("good_morning_stiff", "Good morning a gambe tese", .stiff, covers: ["fx_stiff_leg_barbell_good_morning"]),
        sGoodMorning("good_morning_band", "Good morning con elastico", .band, covers: ["fx_band_good_morning"]),
        sGoodMorning("good_morning_seated", "Good morning da seduto", .seated, covers: ["fx_seated_good_mornings"])
    ]
}

// MARK: - secondo giro: trazioni particolari

private func sBarPull(_ id: String, _ title: String, chestY: Float, lean: Float, arch: Float, covers: [String], extra: [Rule], note: String) -> Move {
    let barY: Float = 225, half: Float = 27
    func body(_ a: Float) -> Pose {
        var p = Pose()
        p.pitch = lerp(0, -lean, a); p.lum = V3(lerp(-3, -arch, a), 0, 0); p.tho = V3(lerp(-2, -arch * 0.7, a), 0, 0); p.neck = V3(lerp(0, 4, a), 0, 0)
        p.shrug = lerp(1.5, -1.5, a)
        p.legs { s in .fk(dirS(lerp(-4, lean * 0.6, a), out: 3, side: s), dirS(lerp(-26, -20, a), out: 1, side: s), V3(0, -0.8, -0.35)) }
        p.root = V3(0, 90, 0)
        return p
    }
    var lo = body(0), hi = body(1)
    for _ in 0..<12 {
        lo.arms { s in .grip(V3(s * half, barY, 0), pole: V3(s, -0.3, 0.2)) }
        let k = solve(lo), dx = k.L.sh.x - half, r = sReach - 0.15
        lo.root.y += (barY - max(0, r * r - dx * dx - k.L.sh.z * k.L.sh.z).squareRoot() - k.L.sh.y) * 0.9
        lo.root.z -= k.L.sh.z * 0.9
    }
    let t1 = solve(hi).chest.pt(V3(0, chestY, 12.6))
    hi.root += V3(0, barY, 0) - t1
    return Move(id: id, title: title, primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 112, el: 6), rest: 1, frames: 30,
        pose: { a in
            var p = body(a)
            p.root = lerp(lo.root, hi.root, a)
            p.root.z -= sin(.pi * a) * 6
            p.arms { s in .grip(V3(s * half, barY, 0), pole: V3(s, -0.3, 0.2)) }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { _, _ in var q = Props(); q.highBar(V3(0, barY, 0), half: 40, posts: false); return q },
        rules: [
            Rule("braccia distese in basso", 0, 165...180) { $0.elbow() },
            Rule("presa / larghezza spalle", nil, 1.2...1.7) { $0.gripWidth },
            Rule("petto alla sbarra alla fine (cm)", 1, -0.6...0.8) { $0.gap(V3(0, barY, 0), 1.5, [G.torso]) },
            Rule("punto di contatto sul torace (clavicole ≈ 21, capezzoli ≈ 7,5)", 1, (chestY - 3)...(chestY + 3)) { $0.onChest(V3(0, barY, 0)).y },
            Rule("sbarra fuori da testa e viso (cm)", nil, 0.2...80) { $0.gap(V3(0, barY, 0), 1.5, [G.head]) }
        ] + extra,
        covers: covers, note: note)
}

private func sArcher() -> Move {
    let barY: Float = 225, half: Float = 58
    func body(_ a: Float) -> Pose {
        var p = Pose()
        p.lum = V3(-3, 0, 0); p.tho = V3(-2, 0, 0); p.shrug = lerp(1.5, -0.5, a)
        p.legs { s in .fk(dirS(lerp(-4, 2, a), out: 3, side: s), dirS(-22, out: 1, side: s), V3(0, -0.8, -0.35)) }
        p.root = V3(0, 90, 0)
        return p
    }
    var lo = body(0), hi = body(1)
    for _ in 0..<12 {
        lo.arms { s in .grip(V3(s * half, barY, 0), pole: V3(s * (s > 0 ? 0.6 : 0.2), -1, s > 0 ? 0.15 : 0.5)) }
        let k = solve(lo), dx = k.L.sh.x - half, r = sReach - 0.2
        lo.root.y += (barY - max(0, r * r - dx * dx - k.L.sh.z * k.L.sh.z).squareRoot() - k.L.sh.y) * 0.9
        lo.root.z -= k.L.sh.z * 0.9
    }
    hi.root.x = 20
    for _ in 0..<20 {
        let k = solve(hi)
        hi.root.y += (barY + 2.5 - k.head.pt(V3(0, 7, 8)).y) * 0.9
        hi.root.z += (-13 - k.L.sh.z) * 0.9
        let dy = barY - k.R.sh.y, dz = k.R.sh.z, r = sReach - 0.7
        let want = -half + max(0, r * r - dy * dy - dz * dz).squareRoot()
        hi.root.x += (want - k.R.sh.x) * 0.9
    }
    return Move(id: "pullup_archer", title: "Trazioni ad arciere", primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 188, el: 6), rest: 1, frames: 30,
        pose: { a in
            var p = body(a)
            p.root = lerp(lo.root, hi.root, a)
            p.root.z = lerp(lo.root.z, hi.root.z, smooth01(a * 2))
            p.arms { s in .grip(V3(s * half, barY, 0), pole: V3(s * (s > 0 ? 0.6 : 0.2), -1, s > 0 ? 0.15 : 0.5)) }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { _, _ in var q = Props(); q.highBar(V3(0, barY, 0), half: 82); return q },
        rules: [
            Rule("braccia distese in basso", 0, 165...180) { $0.elbow(1) },
            Rule("braccio di appoggio quasi teso alla fine", 1, 158...180) { $0.elbow(-1) },
            Rule("braccio che tira ben flesso alla fine", 1, 30...85) { $0.elbow(1) },
            Rule("presa molto larga", nil, 2.6...3.1) { $0.gripWidth },
            Rule("mento sopra la sbarra alla fine (cm)", 1, 1...6) { $0.chin.y - barY },
            Rule("corpo spostato verso la mano che tira (cm)", 1, 14...40) { $0.s.chest.o.x },
            Rule("sbarra fuori da testa e busto (cm)", nil, 0.2...80) { $0.gap(V3($0.s.head.o.x, barY, 0), 1.5, [G.torso, G.head]) }
        ],
        covers: ["archer_pull_up"], note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta: un braccio tira, l'altro resta quasi teso")
}

private func sVBarPull() -> Move {
    let barY: Float = 232, handY: Float = 218, hx: Float = 6
    func body(_ a: Float) -> Pose {
        var p = Pose()
        p.pitch = lerp(0, -34, a); p.roll = lerp(0, -9, smooth01(a)); p.lum = V3(lerp(-3, -10, a), 0, 0); p.tho = V3(lerp(-2, -7, a), 0, 0)
        p.neck = V3(lerp(0, 6, a), 0, lerp(0, -30, smooth01(a * 1.4)))
        p.shrug = lerp(1.5, -1.5, a)
        p.legs { s in .fk(dirS(lerp(-4, 20, a), out: 3, side: s), dirS(lerp(-26, -20, a), out: 1, side: s), V3(0, -0.8, -0.35)) }
        p.root = V3(0, 90, 0)
        return p
    }
    var lo = body(0), hi = body(1)
    for _ in 0..<12 {
        lo.arms { s in .grip(V3(s * hx, handY, 0), pole: V3(s * 0.7, -0.4, 0.6)) }
        let k = solve(lo), dx = k.L.sh.x - hx, r = sReach - 0.2
        lo.root.y += (handY - max(0, r * r - dx * dx - k.L.sh.z * k.L.sh.z).squareRoot() - k.L.sh.y) * 0.9
        lo.root.z -= k.L.sh.z * 0.9
    }
    hi.root += V3(0, handY, 0) - solve(hi).chest.pt(V3(0, 13, 16))
    return Move(id: "pullup_v_bar", title: "Trazioni con maniglia a V", primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 112, el: 6), rest: 1, frames: 30,
        pose: { a in
            var p = body(a)
            p.root = lerp(lo.root, hi.root, a)
            p.arms { s in .grip(V3(s * hx, handY, 0), pole: V3(s * 0.7, -0.4, 0.6)) }
            p.grips { _ in V3(0, 0, 1) }
            return p
        },
        props: { _, _ in
            var q = Props()
            q.cap(V3(0, barY, -42), V3(0, barY, 42), 1.5)
            for s: Float in [-1, 1] { q.cap(V3(s * hx, handY, -5.5), V3(s * hx, handY, 5.5), 1.4); q.cap(V3(s * hx, handY, -4), V3(0, barY, 0), 0.9) }
            return q
        },
        rules: [
            Rule("braccia distese in basso", 0, 165...180) { $0.elbow() },
            Rule("mani unite sulla maniglia (presa / spalle)", nil, 0.2...0.4) { $0.gripWidth },
            Rule("petto alla maniglia alla fine (cm)", 1, -0.6...4) { $0.gap($0.gripC, 1.4, [G.torso]) },
            Rule("busto inclinato indietro alla fine", 1, 25...50) { $0.trunk },
            Rule("testa di lato rispetto alla sbarra alla fine (cm)", 1, 8...30) { abs($0.s.head.pt(V3(0, 16, 0)).x) },
            Rule("sbarra fuori dalla testa (cm)", nil, 0.2...80) { o in (-10...10).map { o.gap(V3(0, barY, Float($0) * 4), 1.5, [G.head, G.torso]) }.min()! }
        ],
        covers: ["fx_v_bar_pullup"], note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta: petto verso la maniglia, testa di lato alla sbarra")
}

// MARK: - secondo giro: rematori con kettlebell alternati, renegade

private enum SAlt { case bent, gorilla, renegade }

private func sAlternate(_ id: String, _ title: String, _ kind: SAlt, covers: [String]) -> Move {
    var stance: Pose
    var ankleZ: Float = 0
    switch kind {
    case .bent: stance = sBentStance(pitch: 66, kg: 30)
    case .gorilla:
        stance = Pose(); stance.plant(half: 38, out: 28)
        stance.pitch = 79; stance.lum = V3(-3, 0, 0); stance.tho = V3(-1, 0, 0); stance.neck = V3(-18, 0, 0)
        stance.root = V3(0, 70, -24)
        for _ in 0..<14 { let y = solve(stance).L.sh.y; stance.root.y += (24.5 + 61.3 - y) * 0.8 }
        for _ in 0..<3 { stance.balance(20, over: 4) { _ in V3(0, 30, 8) } }
    case .renegade:
        stance = Pose(); stance.lum = V3(-2, 0, 0); stance.neck = V3(-12, 0, 0)
        var th: Float = 34, ay: Float = 14
        ankleZ = -100
        for _ in 0..<30 {
            stance.pitch = 90 - th
            stance.root = V3(0, ay, ankleZ) + V3(0, sin(rad(th)), cos(rad(th))) * 84.4
            stance.legs { s in .ik(V3(s * 22, ay, ankleZ), pole: V3(0, -1, 0.6), toe: V3(0, -0.93, 0.37)) }
            let k = solve(stance), f = k.lL.foot
            ay -= [V3(0, 17, -Dim.ankleY), V3(0, -6, -Dim.ankleY)].map { f.pt($0).y }.min()!
            th += (7 + 61.3 - k.L.sh.y) * 0.35
        }
    }
    let k0 = solve(stance)
    let x: Float = kind == .bent ? 26 : kind == .gorilla ? 16 : 19
    let floorY: Float = kind == .renegade ? 7 : 24.5
    // posizione di riposo di ogni braccio
    func restTarget(_ s: Float) -> V3 {
        let sh = k0.arm(s).sh
        if kind == .bent { return sStraight(sh, x: s * x, toward: sh - V3(0, 100, 0), slack: 0.4) }
        let dx = s * x - sh.x, dy = floorY - sh.y
        return V3(s * x, floorY, sh.z + max(0, pow(sReach - 0.3, 2) - dx * dx - dy * dy).squareRoot())
    }
    var rp = stance
    rp.arms { s in .grip(restTarget(s), pole: V3(s * 0.3, 0.2, -1)) }
    let kr = solve(rp)
    func arm(_ s: Float, _ a: Float) -> Arm {
        let r = kr.arm(s)
        let u1 = kind == .renegade ? k0.chest.dir(V3(s * 0.25, -1, -0.5)) : V3(s * (kind == .gorilla ? 0.16 : 0.25), kind == .gorilla ? 0.55 : 0.4, kind == .gorilla ? -0.82 : -1)
        let f1 = V3(kind == .gorilla ? -s * 0.12 : 0, -1, kind == .gorilla ? 0.25 : 0.12)
        return .fk(slerpDir(r.el - r.sh, u1, a), slerpDir(r.wr - r.el, f1, a))
    }
    var rules = [
        Rule("schiena neutra", nil, -12...6) { $0.spine },
        Rule("braccio teso in partenza", 0, 160...180) { $0.elbow(1) },
        Rule("gomito oltre la schiena a metà del primo lato (cm)", 0.25, -45...(-4)) { $0.onChest($0.s.L.el).z },
        Rule("gomito oltre la schiena a metà del secondo lato (cm)", 0.75, -45...(-4)) { $0.onChest($0.s.R.el).z },
        Rule("un braccio alla volta: l'altro resta teso", 0.25, 160...180) { $0.elbow(-1) }
    ]
    if kind == .bent { rules.append(Rule("busto inclinato e fermo", nil, 54...72) { $0.trunk }); rules.append(Rule("ginocchia morbide", nil, 135...165) { $0.knee() }) }
    if kind == .gorilla {
        rules.append(Rule("busto molto inclinato e fermo", nil, 62...80) { $0.trunk })
        rules.append(Rule("ginocchia piegate", nil, 120...160) { $0.knee() })
        rules.append(Rule("kettlebell ferma a terra sotto il braccio che aspetta (cm)", 0.25, -1.5...2) { $0.s.R.grip.y - floorY })
    }
    if kind == .renegade {
        rules.append(Rule("corpo in linea come in plank", nil, 168...180) { $0.hip() })
        rules.append(Rule("gambe tese", nil, 165...180) { $0.knee() })
        rules.append(Rule("spalle parallele al pavimento (dislivello, cm)", nil, -1...1) { $0.s.L.sh.y - $0.s.R.sh.y })
        rules.append(Rule("mano d'appoggio sul manubrio a terra (cm)", 0.25, -1.5...2) { $0.s.R.grip.y - floorY })
    }
    return Move(id: id, title: title, primary: [.schiena], secondary: kind == .renegade ? [.addome, .bicipiti] : [.bicipiti], cam: Cam(az: kind == .renegade ? 62 : 48, el: kind == .renegade ? 16 : 12), rest: 0.25, frames: 30, loop: true,
        pose: { t in
            var p = stance
            let a: Float = t < 0.5 ? 1 - abs(4 * t - 1) : 0
            let c: Float = t >= 0.5 ? 1 - abs(4 * t - 3) : 0
            p.armL = arm(1, a); p.armR = arm(-1, c)
            p.grips { _ in V3(0, 0, 1) }
            return p
        },
        props: { k, _ in
            var q = Props()
            if kind == .renegade { q.dumbbells(k, half: 8, r: 7) }
            else { for s: Float in [1, -1] { q.kettlebell(k.arm(s).grip, axis: V3(0, 0, 1), r: 8.5) } }
            return q
        },
        rules: rules, covers: covers, note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta: un lato alla volta, busto fermo")
}

// MARK: - secondo giro: leve, barra lunga, cavi

private func sLever(_ id: String, _ title: String, covers: [String]) -> Move {
    let seat: Float = 46
    let high = false
    var p0 = Pose()
    p0.root = V3(0, seat + 11.3, 0); p0.pitch = high ? -6 : 4; p0.lum = V3(-3, 0, 0); p0.tho = V3(-2, 0, 0); p0.neck = V3(-4, 0, 0)
    p0.legs { s in .ik(V3(s * 17, Dim.ankleY, 40), pole: V3(s * 0.2, 1, 0.6), toe: V3(s * 0.2, 0, 1)) }
    sSit(&p0, seat)
    let k0 = solve(p0)
    let face = k0.chest.pt(V3(0, 4, 10.8))
    var low = V3(23, 100, 50)
    do {
        var p = p0
        for _ in 0..<6 { low = sStraight(solve(p).L.sh, x: high ? 30 : 21, toward: solve(p).L.sh + (high ? V3(0, 80, 55) : V3(0, -22, 100)), slack: 0.6); p.armL = .grip(low, pole: V3(0.4, -0.6, -1)) }
    }
    let end = high ? k0.chest.pt(V3(27, 13, 12)) : k0.chest.pt(V3(24, 0, 7))
    // perno equidistante da partenza e arrivo: la leva non cambia lunghezza
    let py: Float = high ? 195 : 6
    let mid = (low + end) / 2
    let pz = mid.z - (end.y - low.y) * (py - mid.y) / (end.z - low.z)
    let pivot = V3(0, py, pz)
    var rules = [
        Rule("schiena neutra", nil, -12...6) { $0.spine },
        Rule("busto fermo", nil, 0...12) { $0.trunk },
        Rule("braccia quasi distese in partenza", 0, 158...180) { $0.elbow() },
        Rule("glutei sul sedile (cm)", nil, -1.8...0.4) { underside($0.b, x: 7, z: $0.s.pelvis.pt(V3(0, -2, 0)).z) - seat }
    ]
    if high {
        rules.append(Rule("partenza con le mani sopra le spalle (cm)", 0, 25...55) { $0.s.L.grip.y - $0.s.L.sh.y })
        rules.append(Rule("arrivo con le mani all'altezza del petto alto (torace)", 1, 9...18) { $0.onChest($0.s.L.grip).y })
        rules.append(Rule("gomiti in basso e indietro alla fine (cm sotto la spalla)", 1, 8...35) { $0.s.L.sh.y - $0.s.L.el.y })
    } else {
        rules.append(Rule("petto sull'appoggio (cm)", nil, -1.6...0.4) { $0.gap(face, 0, [G.torso]) })
        rules.append(Rule("gomiti oltre la schiena alla fine (cm)", 1, -45...(-4)) { sElbowBack($0) })
    }
    return Move(id: id, title: title, primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: high ? 112 : 72, el: 10), rest: 1, frames: 28,
        pose: { t in
            var p = p0
            // le mani seguono l'arco della leva
            let a = low - V3(low.x, pivot.y, pivot.z), b = end - V3(end.x, pivot.y, pivot.z)
            let u = slerpDir(a, b, t), r = lerp(length(a), length(b), t)
            let c = V3(lerp(low.x, end.x, t), pivot.y + u.y * r, pivot.z + u.z * r)
            p.arms { s in .grip(V3(s * c.x, c.y, c.z), pole: V3(s * 0.4, high ? -1 : -0.2, -1)) }
            p.grips { _ in high ? V3(0, 0, 1) : V3(0, 1, 0) }
            return p
        },
        props: { k, _ in
            var q = Props()
            q.box(V3(0, seat - 3.5, -2), V3(17, 3.5, 17), round: 2.4)
            q.box(V3(0, (seat - 7) / 2, -2), V3(4, (seat - 7) / 2, 4), round: 0.8)
            q.box(V3(0, 2, 20), V3(30, 2, 56), round: 1)
            if high {
                let m = k.lL.hip + (k.lL.kn - k.lL.hip) * 0.72
                q.roller(V3(0, m.y + 10.6, m.z), half: 24, r: 4.4)
            } else {
                q.pad(face, normal: -k0.chest.r.columns.2, up: k0.chest.r.columns.1, halfLong: 12, halfWide: 12)
                q.box(V3(0, face.y / 2, face.z + 12), V3(3.5, face.y / 2, 3.5), round: 1)
            }
            for s: Float in [-1, 1] {
                let h = k.arm(s).grip, ax: V3 = high ? Z1 : Y1, pv = V3(s * 38, pivot.y, pivot.z), out = h + V3(s * 7, 0, 0)
                q.cap(h - ax * 6, h + ax * 6, 1.5)
                q.cap(h + ax * 6, out + ax * 6, 1.0); q.cap(out + ax * 6, pv, 1.7)
                q.box(V3(s * 41, pivot.y / 2 + 2, pivot.z), V3(2.4, pivot.y / 2 + 2, 2.4), round: 0.8)
                let c = lerp(out, pv, high ? 0.68 : 0.24), l = q.label(); q.plateLabels.insert(l)
                q.cyl(c + V3(s * 2, 0, 0), c + V3(s * 7, 0, 0), 14, round: 0.8, label: l)
            }
            return q
        },
        rules: rules, covers: covers, note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta; macchina a leve indipendenti, mosse insieme")
}

private func sLandmineRow() -> Move {
    var stance = sBentStance(pitch: 66, knee: 142, kg: 30, half: 14)
    stance.neck = V3(-16, 0, 0)
    let k0 = solve(stance)
    let low = sStraight(k0.R.sh, x: -25, toward: k0.R.sh - V3(0, 100, 0), slack: 0.3)
    let high = k0.chest.pt(V3(-24, -3, 5))
    let pivot = V3(-25, 5, -120)
    return Move(id: "row_landmine_one_arm", title: "Rematore a un braccio con barra lunga", primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 292, el: 12), rest: 1, frames: 28,
        pose: { t in
            var p = stance
            p.armR = .grip(lerp(low, high, t), pole: V3(-0.3, 0.5, -1)); p.gripAxisR = V3(0, 0, 1)
            let k = solve(p)
            p.armL = .palm(k.lL.hip + (k.lL.kn - k.lL.hip) * 0.72 + V3(1, 3, 8.5), pole: V3(1, 0, -0.5), hand: V3(-0.2, -1, 0.1))
            return p
        },
        props: { k, _ in
            var q = Props()
            let h = k.R.grip, u = normalize(h - pivot)
            q.cap(pivot, h + u * 24, 1.6)
            q.box(V3(pivot.x, 3, pivot.z), V3(8, 3, 8), round: 1.5)
            let l = q.label(); q.plateLabels.insert(l)
            q.cyl(h + u * 12, h + u * 17, 14, round: 0.8, label: l)
            return q
        },
        rules: [
            Rule("busto inclinato e fermo", nil, 54...72) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("ginocchia morbide", nil, 130...165) { $0.knee() },
            Rule("braccio teso in partenza", 0, 164...180) { $0.elbow(-1) },
            Rule("gomito oltre la schiena alla fine (cm)", 1, -45...(-4)) { $0.onChest($0.s.R.el).z },
            Rule("mano al fianco alla fine (torace)", 1, -8...2) { $0.onChest($0.s.R.grip).y },
            Rule("barra di fianco alla gamba, fuori (cm)", nil, -0.3...40) { o in (0...20).map { o.gap(lerp(pivot, o.s.R.grip, Float($0) / 20), 1.6, [G.tR, G.sR]) }.min()! }
        ],
        covers: ["fx_one_arm_long_bar_row"], load: 30, note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta")
}

private enum SKneel { case both, one }

private func sKneelRow(_ id: String, _ title: String, _ kind: SKneel, covers: [String]) -> Move {
    let pulley = V3(kind == .one ? 14 : 0, 180, 82)
    var p0 = Pose()
    p0.root = V3(0, 49.6, 0); p0.lum = V3(-3, 0, 0); p0.tho = V3(-2, 0, 0); p0.neck = V3(-3, 0, 0); p0.pitch = 4
    p0.legs { s in kind == .one && s < 0 ? .fk(dirS(91, out: 5, side: s), dirS(0), V3(0, 0, 1)) : .fk(dirS(0, out: 3, side: s), dirS(-96), V3(0, -0.35, -0.94)) }
    let x: Float = kind == .one ? 19 : 14
    var low = V3(x, 140, 50)
    do { var p = p0; for _ in 0..<6 { low = sStraight(solve(p).L.sh, x: x, toward: pulley, slack: 0.6); p.armL = .grip(low, pole: V3(0.5, -0.6, -1)) } }
    let k0 = solve(p0)
    let high = k0.chest.pt(V3(kind == .one ? 21 : 17, 5, 11))
    var rules = [
        Rule("in ginocchio: ginocchio ad angolo retto circa", nil, 80...100) { $0.knee() },
        Rule("anche distese sopra le ginocchia (cm di scarto)", nil, -4...4) { $0.s.lL.hip.z - $0.s.lL.kn.z },
        Rule("busto fermo, quasi verticale", nil, 0...10) { $0.trunk },
        Rule("schiena neutra", nil, -12...6) { $0.spine },
        Rule("braccio quasi teso in partenza", 0, 158...180) { $0.elbow() },
        Rule("partenza con la mano sopra la spalla (cm)", 0, 15...50) { $0.s.L.grip.y - $0.s.L.sh.y },
        Rule("gomito verso il basso e indietro alla fine (cm sotto la spalla)", 1, 10...35) { $0.s.L.sh.y - $0.s.L.el.y }
    ]
    if kind == .both { rules.append(Rule("presa / larghezza spalle", nil, 0.6...1.1) { $0.gripWidth }) }
    return Move(id: id, title: title, primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 112, el: 10), rest: 1, frames: 28,
        pose: { t in
            var p = p0
            let c = lerp(low, high, t)
            if kind == .one {
                p.armL = .grip(c, pole: V3(0.5, -0.6, -1)); p.gripAxisL = V3(0, 0, 1)
                p.armR = .fk(dirS(4, out: 8, side: -1), dirS(16, out: 4, side: -1))
            } else {
                p.arms { s in .grip(V3(s * c.x, c.y, c.z), pole: V3(s * 0.5, -0.6, -1)) }
                p.grips { _ in V3(0, 0, 1) }
            }
            return p
        },
        props: { k, _ in
            var q = Props()
            q.mat(z0: -55, z1: kind == .one ? 62 : 30, half: 26)
            q.pulley(pulley, column: V3(0, 0, 100), height: 188)
            for h in kind == .one ? [k.L.grip] : [k.L.grip, k.R.grip] {
                let apex = h + normalize(pulley - h) * 13
                q.cap(h - V3(0, 0, 5.5), h + V3(0, 0, 5.5), 1.4); q.cap(h - V3(0, 0, 5.5), apex, 0.8); q.cap(h + V3(0, 0, 5.5), apex, 0.8)
                q.cable(pulley, apex)
            }
            return q
        },
        rules: rules, covers: covers, note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta")
}

private func sNeckRow() -> Move {
    let seat: Float = 38, pulley = V3(0, 82, 138)
    var p0 = Pose()
    p0.root = V3(0, seat + 11.3, 0); p0.pitch = 2; p0.lum = V3(-3, 0, 0); p0.tho = V3(-2, 0, 0); p0.neck = V3(-3, 0, 0)
    p0.legs { s in .ik(V3(s * 13, 31, 80), pole: V3(s * 0.08, 1, 0.1), toe: V3(s * 0.08, 1, 0.3)) }
    sSit(&p0, seat)
    var low = V3(10, 90, 60)
    do { var p = p0; for _ in 0..<6 { low = sStraight(solve(p).L.sh, x: 10, toward: pulley, slack: 0.6); p.armL = .grip(low, pole: V3(1, 0.3, -0.4)) } }
    let k0 = solve(p0)
    let high = k0.chest.pt(V3(15, 23, 18))
    return Move(id: "cable_row_to_neck", title: "Rematore al collo ai cavi", primary: [.spalle], secondary: [.schiena], cam: Cam(az: 58, el: 12), rest: 1, frames: 28,
        pose: { t in
            var p = p0
            let c = lerp(low, high, t)
            p.arms { s in .grip(V3(s * c.x, c.y, c.z), pole: V3(s, 0.05, -0.45)) }
            p.grips { s in normalize(V3(s * 0.3, 1, 0)) }
            return p
        },
        props: { k, _ in
            var q = Props()
            q.box(V3(0, seat - 3.5, 12), V3(14, 3.5, 34), round: 2.4)
            q.box(V3(0, (seat - 7) / 2, 0), V3(4, (seat - 7) / 2, 4), round: 0.8)
            for s: Float in [-1, 1] { q.pad(V3(s * 13, 37, 91), normal: V3(0, 0.25, -1), up: V3(0, 1, 0.25), halfLong: 13, halfWide: 8, thick: 2.5) }
            q.box(V3(0, 2, 70), V3(20, 2, 70), round: 0.8)
            q.pulley(pulley, column: V3(0, 0, 146), height: 120)
            let c = (k.L.grip + k.R.grip) / 2, knot = c + normalize(pulley - c) * 18
            for s: Float in [1, -1] { let g = k.arm(s).grip; q.cap(g, knot, 1.1); q.ball(g - normalize(knot - g) * 5.5, 2.4) }
            q.cable(pulley, knot)
            return q
        },
        rules: [
            Rule("busto fermo e verticale", nil, 0...10) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("braccia quasi distese in partenza", 0, 158...180) { $0.elbow() },
            Rule("mani al collo alla fine (cm sopra le spalle)", 1, 0...10) { $0.s.L.grip.y - $0.s.L.sh.y },
            Rule("gomiti alti, all'altezza delle spalle alla fine (cm)", 1, -6...6) { $0.s.L.el.y - $0.s.L.sh.y },
            Rule("gambe leggermente piegate", nil, 135...168) { $0.knee() },
            Rule("glutei sul sedile (cm)", nil, -1.8...0.6) { underside($0.b, x: 7, z: $0.s.pelvis.pt(V3(0, -2, 0)).z) - seat }
        ],
        covers: ["fx_low_pulley_row_to_neck"], note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta")
}

private func sTrxFacePull() -> Move {
    func body(_ deg: Float) -> Pose {
        var p = Pose()
        var ay: Float = 8
        let c = cos(rad(deg)), s = sin(rad(deg))
        p.pitch = -(90 - deg); p.lum = V3(-2, 0, 0); p.neck = V3(4, 0, 0)
        for _ in 0..<5 {
            p.root = V3(0, ay, 60) + V3(0, s, -c) * 84.6
            p.legs { side in .ik(V3(side * 10, ay, 60), pole: V3(0, 1, 1), toe: V3(side * 0.08, 0.6, 0.8)) }
            let f = solve(p).lL.foot
            ay -= [V3(0, 17, -Dim.ankleY), V3(0, -6, -Dim.ankleY)].map { f.pt($0).y }.min()!
        }
        return p
    }
    func arms(_ deg: Float, _ t: Float) -> Pose {
        var p = body(deg)
        let c = solve(p).chest
        p.arms { s in
            let u = slerpDir(V3(s * 0.12, 0.2, 1), V3(s * 0.93, 0.05, -0.33), t)
            let f = slerpDir(V3(-s * 0.15, 0.22, 1), V3(-s * 0.5, 0.74, 0.45), t)
            return .fk(c.dir(u), c.dir(f))
        }
        return p
    }
    let th0: Float = 62
    let g0 = solve(arms(th0, 0)).L.grip
    let anchor = V3(0, 262, g0.z + (262 - g0.y) * 0.75)
    let len = length(V3(g0.x - 6, g0.y, g0.z) - anchor)
    // la cinghia non si allunga: l'inclinazione del corpo cambia quanto serve
    func angleFor(_ t: Float) -> Float {
        var lo: Float = 45, hi: Float = 89
        for _ in 0..<22 {
            let m = (lo + hi) / 2, g = solve(arms(m, t)).L.grip
            if length(V3(g.x - 6, g.y, g.z) - anchor) > len { lo = m } else { hi = m }
        }
        return lo
    }
    return Move(id: "face_pull_straps", title: "Face pull alle cinghie", primary: [.spalle], secondary: [.schiena], cam: Cam(az: 132, el: 14), rest: 1, frames: 28,
        pose: { t in
            var p = arms(angleFor(t), t)
            let c = solve(p).chest
            p.grips { s in normalize(c.dir(lerp(V3(0, 1, 0), V3(s * 0.6, 0.3, -0.7), t))) }
            return p
        },
        props: { k, _ in
            var q = Props()
            q.cap(V3(-30, anchor.y, anchor.z), V3(30, anchor.y, anchor.z), 2.2)
            for s: Float in [-1, 1] {
                let g = k.arm(s).grip, a = V3(s * 6, anchor.y, anchor.z), u = normalize(a - g), ax = k.arm(s).hand.r.columns.0
                q.cap(g - ax * 6, g + ax * 6, 1.5); q.cap(g - ax * 6, g + u * 13, 0.7); q.cap(g + ax * 6, g + u * 13, 0.7); q.cable(g + u * 13, a)
            }
            return q
        },
        rules: [
            Rule("corpo in linea, anche distese", nil, 168...180) { $0.hip() },
            Rule("gambe tese", nil, 165...180) { $0.knee() },
            Rule("braccia distese avanti in partenza", 0, 160...180) { $0.elbow() },
            Rule("gomiti all'altezza delle spalle alla fine (cm nel busto)", 1, -8...8) { $0.onChest($0.s.L.el).y - $0.onChest($0.s.L.sh).y },
            Rule("mani ai lati del viso, sopra i gomiti (cm nel busto)", 1, 12...35) { $0.onChest($0.s.L.grip).y - $0.onChest($0.s.L.el).y },
            Rule("lunghezza della cinghia costante (scarto, cm)", nil, -3...3) { o in length(V3(o.s.L.grip.x - 6, o.s.L.grip.y, o.s.L.grip.z) - anchor) - len },
            Rule("schiena neutra", nil, -12...6) { $0.spine }
        ],
        covers: ["trx_face_pull"], note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta")
}

private func sBandRow() -> Move {
    var p0 = Pose()
    p0.root = V3(0, 11, 0); p0.lum = V3(-3, 0, 0); p0.tho = V3(-2, 0, 0); p0.neck = V3(-3, 0, 0)
    p0.legs { s in .ik(V3(s * 10, 9, 84.5), pole: V3(s * 0.1, 1, 0), toe: V3(s * 0.1, 1, 0.25)) }
    var low = V3(15, 40, 55)
    do { var p = p0; for _ in 0..<6 { low = sStraight(solve(p).L.sh, x: 15, toward: V3(15, 42, 90), slack: 0.6); p.armL = .grip(low, pole: V3(0.3, -0.3, -1)) } }
    let k0 = solve(p0)
    let high = k0.chest.pt(V3(15, -12, 13))
    return Move(id: "row_band_seated", title: "Rematore con elastico", primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 66, el: 12), rest: 1, frames: 28,
        pose: { t in
            var p = p0
            let c = lerp(low, high, t)
            p.arms { s in .grip(V3(s * c.x, c.y, c.z), pole: V3(s * 0.3, -0.3, -1)) }
            p.grips { _ in V3(0, 1, 0) }
            return p
        },
        props: { k, _ in
            var q = Props()
            q.mat(z0: -30, z1: 100, half: 30)
            let l = k.L.grip, r = k.R.grip, fl = V3(14, 15, 93), fr = V3(-14, 15, 93)
            q.cable(l, fl); q.cable(fl, fr); q.cable(fr, r)
            for g in [l, r] { q.cap(g - V3(0, 5, 0), g + V3(0, 5, 0), 1.4) }
            return q
        },
        rules: [
            Rule("busto eretto e fermo", nil, 0...10) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("gambe distese", nil, 160...180) { $0.knee() },
            Rule("braccia distese in partenza", 0, 158...180) { $0.elbow() },
            Rule("mani all'addome alla fine (torace)", 1, -20...(-6)) { $0.onChest($0.s.L.grip).y },
            Rule("gomiti oltre la schiena alla fine (cm)", 1, -45...(-4)) { sElbowBack($0) }
        ],
        covers: ["band_row"], note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta")
}

private func sHighPulley() -> Move {
    let seat: Float = 46, pulley = V3(0, 178, 100)
    var p0 = Pose()
    p0.root = V3(0, seat + 11.3, 0); p0.pitch = -3; p0.lum = V3(-3, 0, 0); p0.tho = V3(-2, 0, 0); p0.neck = V3(-3, 0, 0)
    p0.legs { s in .ik(V3(s * 17, Dim.ankleY, 40), pole: V3(s * 0.2, 1, 0.6), toe: V3(s * 0.2, 0, 1)) }
    sSit(&p0, seat)
    var low = V3(12, 140, 55)
    do { var p = p0; for _ in 0..<6 { low = sStraight(solve(p).L.sh, x: 12, toward: pulley, slack: 0.6); p.armL = .grip(low, pole: V3(1, 0, -0.4)) } }
    let k0 = solve(p0)
    let high = k0.chest.pt(V3(18, 29, 15.5))
    return Move(id: "cable_row_high_seated", title: "Pulley alto", primary: [.schiena], secondary: [.spalle, .bicipiti], cam: Cam(az: 58, el: 10), rest: 1, frames: 28,
        pose: { t in
            var p = p0
            let c = lerp(low, high, t)
            p.arms { s in .grip(V3(s * c.x, c.y, c.z), pole: V3(s, 0.1, -0.4)) }
            p.grips { s in normalize(V3(s * 0.3, 1, 0)) }
            return p
        },
        props: { k, _ in
            var q = Props()
            q.box(V3(0, seat - 3.5, -2), V3(17, 3.5, 17), round: 2.4)
            q.box(V3(0, (seat - 7) / 2, -2), V3(4, (seat - 7) / 2, 4), round: 0.8)
            q.box(V3(0, 2, 45), V3(24, 2, 70), round: 0.8)
            q.pulley(pulley, column: V3(0, 0, 110), height: 188)
            let c = (k.L.grip + k.R.grip) / 2, knot = c + normalize(pulley - c) * 18
            for s: Float in [1, -1] { let g = k.arm(s).grip; q.cap(g, knot, 1.1); q.ball(g - normalize(knot - g) * 5.5, 2.4) }
            q.cable(pulley, knot)
            return q
        },
        rules: [
            Rule("busto fermo e verticale", nil, 0...10) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("braccia quasi distese in partenza", 0, 158...180) { $0.elbow() },
            Rule("mani al viso alla fine (cm sopra le spalle)", 1, 4...18) { $0.s.L.grip.y - $0.s.L.sh.y },
            Rule("gomiti larghi e indietro alla fine (cm oltre la schiena)", 1, -45...(-2)) { sElbowBack($0) },
            Rule("gomiti non sotto le spalle di oltre 8 cm", 1, -8...12) { $0.s.L.el.y - $0.s.L.sh.y },
            Rule("glutei sul sedile (cm)", nil, -1.8...0.4) { underside($0.b, x: 7, z: $0.s.pelvis.pt(V3(0, -2, 0)).z) - seat }
        ],
        covers: ["cable_row_high"], note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta")
}

private func sSkiErg() -> Move {
    let top = V3(0, 222, 62)
    func body(_ t: Float) -> Pose {
        var p = Pose(); p.plant(half: 13, out: 8)
        p.pitch = lerp(4, 48, t); p.lum = V3(-2, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(lerp(-6, -16, t), 0, 0)
        p.root = V3(0, 90, lerp(0, -12, t))
        p.kneeAngle(lerp(170, 128, t))
        for _ in 0..<3 { p.balance(0, over: 4); p.kneeAngle(lerp(170, 128, t)) }
        return p
    }
    func hands(_ p: Pose, _ t: Float) -> Pose {
        var p = p
        var h = V3(23, 180, 40)
        let deg = lerp(148, -12, t), r = sReach - 1.5 - 8 * sin(.pi * t)
        for _ in 0..<5 {
            let sh = solve(p).L.sh, dx = 23 - sh.x, l = max(0, r * r - dx * dx).squareRoot()
            h = V3(23, sh.y - l * cos(rad(deg)), sh.z + l * sin(rad(deg)))
            p.arms { s in .grip(V3(s * h.x, h.y, h.z), pole: V3(s * 0.8, -0.3, -0.5)) }
        }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    return Move(id: "ski_erg", title: "Ski erg", primary: [.schiena], secondary: [.tricipiti, .addome], cam: Cam(az: 74, el: 9), rest: 0.5, frames: 30,
        pose: { t in hands(body(smooth01(t * 1.05)), t) },
        props: { k, _ in
            var q = Props()
            q.box(V3(0, 115, 72), V3(4, 115, 4), round: 1)
            q.box(V3(0, 2, 45), V3(24, 2, 36), round: 1)
            q.cyl(V3(-5, 196, 72), V3(5, 196, 72), 17, round: 2)
            q.cap(V3(-22, top.y, top.z), V3(22, top.y, top.z), 2.0); q.cap(V3(0, top.y, top.z), V3(0, top.y, 72), 2.0)
            for s: Float in [-1, 1] {
                let g = k.arm(s).grip
                q.cap(g - V3(0, 0, 5), g + V3(0, 0, 5), 1.5)
                q.ball(V3(s * 21, top.y, top.z), 3.0)
                q.cable(V3(s * 21, top.y, top.z), g)
            }
            return q
        },
        rules: [
            Rule("partenza con le mani sopra la testa o all'altezza della fronte (cm sopra le spalle)", 0, 25...60) { $0.gripC.y - $0.s.L.sh.y },
            Rule("in partenza quasi in piedi", 0, 0...10) { $0.trunk },
            Rule("arrivo con le mani alle cosce (cm sopra il bacino)", 1, -25...8) { $0.gripC.y - $0.s.pelvis.o.y },
            Rule("cerniera d'anca alla fine", 1, 35...60) { $0.trunk },
            Rule("ginocchia piegate alla fine", 1, 115...150) { $0.knee() },
            Rule("braccia mai del tutto tese né molto piegate", nil, 115...175) { $0.elbow() },
            Rule("schiena neutra", nil, -12...6) { $0.spine }
        ],
        covers: ["ski_erg"], load: 0, note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta")
}

// MARK: - secondo giro: rack pull, sumo high pull, good morning dai pin

private func sRackPull(_ id: String, _ title: String, bands: Bool, covers: [String]) -> Move {
    let gx: Float = 24, barY: Float = 47
    func body(_ pitch: Float, _ knee: Float, _ z: Float, _ a: Float) -> Pose {
        var p = Pose(); p.plant(half: 11, out: 10)
        p.pitch = pitch; p.lum = V3(-2, 0, 0); p.neck = V3(lerp(-22, 1, a), 0, 0)
        p.root = V3(0, 70, z); p.kneeAngle(knee); return p
    }
    var pitch0: Float = 65, z0: Float = -26
    for _ in 0..<50 {
        let p = body(pitch0, 143, z0, 0), c = hangBar(p, gx: gx), sh = solve(p).L.sh
        pitch0 += (c.y - barY) * 0.35; z0 += (c.z + 3 - sh.z) * 0.4
    }
    return Move(id: id, title: title, primary: [.schiena], secondary: [.glutei, .femorali], cam: Cam(az: 66, el: 10), rest: 1, frames: 28,
        pose: { t in
            let a = t
            var p = body(lerp(pitch0, -1, a), lerp(143, 174, a), lerp(z0, -0.5, pow(a, 0.6)), a)
            var bar = hangBar(p, gx: gx)
            // l'asta resta sulle cosce: le braccia si inclinano indietro quanto serve
            do {
                let k = solve(p); var b = Build(); b.body(k)
                let sh = k.L.sh, R = max(0, pow(sReach - 0.05, 2) - pow(gx - sh.x, 2)).squareRoot()
                var i = atan2(bar.z - sh.z, sh.y - bar.y)
                for _ in 0..<60 {
                    let d = (-8...8).map { bodyDist(b, bar + V3(Float($0) / 8 * (gx - 5), 0, 0), groups: [G.torso, G.tL, G.tR, G.sL, G.sR]) }.min()! - 1.35
                    if d < 1.2 { break }
                    i -= 0.006; bar = V3(0, sh.y - R * cos(i), sh.z + R * sin(i))
                }
            }
            p.arms { s in .grip(bar + V3(s * gx, 0, 0), pole: V3(s * 0.5, 0, -1)) }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { k, _ in
            var q = Props()
            let c = (k.L.grip + k.R.grip) / 2
            q.barbell(c, half: 80, plate: 19, collar: 65.5)
            let pinZ = c.z
            for s: Float in [-1, 1] {
                let z: Float = z0 * 0 + 9
                q.box(V3(s * 52, barY / 2 - 2, z + 20), V3(3, barY / 2 - 2, 3), round: 0.6); q.box(V3(s * 52, 2, z), V3(3.5, 2, 32), round: 0.8)
                q.cap(V3(s * 52, barY - 3.4, z + 20), V3(s * 52, barY - 3.4, z - 8), 1.8)
                if bands { q.cable(V3(s * 44, c.y, pinZ), V3(s * 44, 3, z)) }
            }
            return q
        },
        rules: [
            Rule("asta all'altezza del ginocchio o appena sotto in partenza (cm dal ginocchio)", 0, -10...2) { $0.gripC.y - $0.s.lL.kn.y },
            Rule("braccia tese", nil, 170...180) { $0.elbow() },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("spalle appena davanti all'asta in partenza (cm)", 0, 0...8) { $0.s.L.sh.z - $0.gripC.z },
            Rule("asta che sfiora le gambe (cm)", nil, -0.3...4) { o in (-8...8).map { o.gap(o.gripC + V3(Float($0) * 2.2, 0, 0), 1.35, [G.torso, G.tL, G.tR, G.sL, G.sR]) }.min()! },
            Rule("anca distesa alla fine", 1, 170...180) { $0.hip() },
            Rule("ginocchio disteso alla fine", 1, 168...180) { $0.knee() }
        ],
        covers: covers, load: 100, note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta: stacco parziale con l'asta sui pin")
}

private func sSumoHighPull() -> Move {
    var pitch0: Float = 45, z0: Float = -16
    func body(_ a: Float) -> Pose {
        var p = Pose(); p.plant(half: 28, out: 32)
        p.pitch = lerp(pitch0, 0, a); p.lum = V3(-2, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(lerp(-20, 0, a), 0, 0)
        p.root = V3(0, 60, lerp(z0, 0, a)); p.kneeAngle(lerp(96, 177, a))
        for _ in 0..<2 { p.balance(20, over: 4) { s in V3(0, s.L.sh.y - 45, 10) }; p.kneeAngle(lerp(96, 177, a)) }
        return p
    }
    for _ in 0..<50 {
        var p = body(0); p.arms { s in .grip(V3(s * 4.5, 26, 8), pole: V3(s, 0.35, 0)) }
        let sh = solve(p).L.sh
        pitch0 += (sh.y - (26 + 60.5)) * 0.5
    }
    let up = body(1), ku = solve(up)
    let highH = V3(4.5, ku.L.sh.y - 6, ku.chest.pt(V3(0, 16, 21)).z)
    return Move(id: "kettlebell_sumo_high_pull", title: "Sumo high pull con kettlebell", primary: [.schiena], secondary: [.glutei, .spalle], cam: Cam(az: 34, el: 10), rest: 1, frames: 30,
        pose: { t in
            // prima gambe e anche, poi le braccia
            let legs = smooth01(t / 0.65), pull = smooth01((t - 0.45) / 0.55)
            var p = body(legs)
            var h = V3(4.5, 30, 8)
            for _ in 0..<5 {
                let sh = solve(p).L.sh
                let hang = sStraight(sh, x: 4.5, toward: V3(0, sh.y - 100, sh.z + 4), slack: 0.5)
                h = lerp(hang, highH, pull); h.z += sin(.pi * pull) * 18
                p.arms { s in .grip(V3(s * h.x, h.y, h.z), pole: V3(s, 0.35, 0.2)) }
            }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { k, _ in var q = Props(); q.kettlebell((k.L.grip + k.R.grip) / 2, axis: V3(1, 0, 0), r: 9); return q },
        rules: [
            Rule("braccia tese in partenza", 0, 160...180) { $0.elbow() },
            Rule("braccia ancora tese quando spingono le gambe", 0.4, 155...180) { $0.elbow() },
            Rule("in piedi alla fine: busto verticale", 1, 0...6) { $0.trunk },
            Rule("ginocchia distese alla fine", 1, 170...180) { $0.knee() },
            Rule("gomiti più in alto delle mani alla fine (cm)", 1, 6...30) { $0.s.L.el.y - $0.s.L.grip.y },
            Rule("gomiti circa all'altezza delle spalle (cm)", 1, -8...8) { $0.s.L.el.y - $0.s.L.sh.y },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("ginocchia in linea con le punte", nil, 0...10) { $0.kneeTrack() },
            Rule("gambe larghe (cm fra le caviglie)", nil, 45...70) { abs($0.s.lL.an.x - $0.s.lR.an.x) }
        ],
        covers: ["fx_kettlebell_sumo_high_pull"], load: 20, note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta")
}

private func sGoodMorningPins() -> Move {
    let base = sGoodMorning("x", "x", .bar, covers: [])
    let barLow = solve(base.pose(1)).chest.pt(V3(0, 22.5, -9.9))
    return Move(id: "good_morning_pins", title: "Good morning dai pin", primary: [.femorali], secondary: [.glutei, .schiena], cam: Cam(az: 66, el: 9), rest: 0, frames: 30,
        pose: { t in base.pose(1 - t) },
        props: { k, t in
            var q = base.props(k, 1 - t)
            for s: Float in [-1, 1] {
                let z = barLow.z - 18
                q.box(V3(s * 52, (barLow.y + 10) / 2, z), V3(3, (barLow.y + 10) / 2, 3), round: 0.6); q.box(V3(s * 52, 2, z + 14), V3(3.5, 2, 30), round: 0.8)
                q.cap(V3(s * 52, barLow.y - 3.4, z), V3(s * 52, barLow.y - 3.4, barLow.z + 8), 1.8)
            }
            return q
        },
        rules: [
            Rule("partenza dal basso con busto inclinato", 0, 62...80) { $0.trunk },
            Rule("fine in piedi", 1, 0...8) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("ginocchia morbide", nil, 148...177) { $0.knee() },
            Rule("asta appoggiata ai trapezi (cm)", nil, -0.6...0.4) { barGap($0.b, $0.s.chest.pt(V3(0, 22.5, -9.9))) },
            Rule("in partenza asta appoggiata sui pin (scarto, cm)", 0, -0.5...0.5) { $0.s.chest.pt(V3(0, 22.5, -9.9)).y - barLow.y },
            Rule("presa / larghezza spalle", nil, 1.5...1.8) { $0.gripWidth }
        ],
        covers: ["fx_good_morning_off_pins"], load: 40, loadAt: { $0.chest.pt(V3(0, 22.5, -9.9)) }, note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta")
}

private func sBandPulldown() -> Move {
    let anchor = V3(0, 236, 34)
    var p0 = Pose()
    p0.root = V3(0, 49.6, 0); p0.lum = V3(-4, 0, 0); p0.tho = V3(-3, 0, 0); p0.neck = V3(-3, 0, 0); p0.pitch = -6
    p0.legs { s in .fk(dirS(0, out: 3, side: s), dirS(-96), V3(0, -0.35, -0.94)) }
    var low = V3(30, 160, 20)
    do { var p = p0; for _ in 0..<6 { low = sStraight(solve(p).L.sh, x: 30, toward: V3(46, anchor.y, anchor.z), slack: 0.5); p.armL = .grip(low, pole: V3(1, -0.4, -0.2)) } }
    let k0 = solve(p0)
    let high = k0.chest.pt(V3(31, 17, 13))
    return Move(id: "lat_pulldown_band", title: "Lat machine con elastico", primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 152, el: 9), rest: 1, frames: 28,
        pose: { t in
            var p = p0
            let c = lerp(low, high, t)
            p.arms { s in .grip(V3(s * c.x, c.y, c.z), pole: V3(s, -0.5, -0.1)) }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { k, _ in
            var q = Props()
            q.mat(z0: -55, z1: 30, half: 30)
            q.cap(V3(-34, anchor.y, anchor.z), V3(34, anchor.y, anchor.z), 2.0)
            for s: Float in [-1, 1] { q.cable(V3(s * 14, anchor.y, anchor.z), k.arm(s).grip) }
            return q
        },
        rules: [
            Rule("braccia quasi distese in partenza", 0, 158...180) { $0.elbow() },
            Rule("busto inclinato indietro non oltre 30°", nil, 0...30) { $0.trunk },
            Rule("mani all'altezza del petto alto alla fine (torace)", 1, 12...22) { $0.onChest($0.s.L.grip).y },
            Rule("gomiti verso il basso alla fine (cm sotto la spalla)", 1, 10...35) { $0.s.L.sh.y - $0.s.L.el.y },
            Rule("presa più larga delle spalle", nil, 1.4...2.0) { $0.gripWidth },
            Rule("in ginocchio", nil, 80...100) { $0.knee() },
            Rule("schiena neutra", nil, -16...6) { $0.spine }
        ],
        covers: ["band_pulldown"], note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta: elastico ancorato in alto, in ginocchio")
}

// MARK: - secondo giro: su panca, al multipower

private func sHeadBenchRaise() -> Move {
    var p0 = sBentStance(pitch: 80, knee: 150, kg: 10)
    p0.neck = V3(-6, 0, 0)
    let k0 = solve(p0)
    let n = k0.chest.r.columns.2
    let d1 = normalize(k0.chest.dir(V3(1, 0.04, 0.1))), d0 = normalize(V3(0.22, -1, -0.12))
    var b0 = Build(); b0.body(k0)
    let brow = touch(b0, from: k0.head.pt(V3(0, 19, 30)), dir: -k0.head.r.columns.2, r: 0, groups: [G.head])
    let hn = k0.head.r.columns.2
    return Move(id: "rear_delt_raise_head_supported", title: "Alzate posteriori con testa appoggiata alla panca", primary: [.spalle], secondary: [.schiena], cam: Cam(az: 196, el: 24), rest: 1, frames: 28,
        pose: { t in
            var p = p0
            let d = slerpDir(d0, d1, t)
            p.arms { s in let up = V3(s * d.x, d.y, d.z); return .fk(up, normalize(up + n * 0.34)) }
            p.grips { _ in V3(0, 0, 1) }
            return p
        },
        props: { k, _ in
            var q = Props()
            q.dumbbells(k, half: 10, r: 4.8)
            q.pad(brow, normal: -hn, up: k0.head.r.columns.1, halfLong: 14, halfWide: 12)
            let c = brow + hn * 8
            q.box(V3(0, c.y / 2, c.z), V3(3.5, c.y / 2, 3.5), round: 1); q.box(V3(0, 2, c.z), V3(22, 2, 20), round: 1)
            return q
        },
        rules: [
            Rule("busto quasi parallelo al pavimento", nil, 70...88) { $0.trunk },
            Rule("fronte appoggiata (cm)", nil, -1.5...0.5) { $0.gap(brow, 0, [G.head]) },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("gomiti appena flessi e invariati", nil, 145...175) { $0.elbow() },
            Rule("braccia in linea con le spalle alla fine", 1, 75...105) { $0.armLift() },
            Rule("braccia aperte di lato", 1, -25...25) { $0.armFront() },
            Rule("ginocchia morbide", nil, 135...165) { $0.knee() }
        ],
        covers: ["fx_bent_over_dumbbell_rear_delt_raise_with_head_on_bench"], load: 10, note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta")
}

private func sCamberedRow() -> Move {
    let top: Float = 80, half: Float = 27, camber: Float = 7
    var p0 = Pose()
    p0.root = V3(0, top + 10, 0); p0.pitch = 90; p0.lum = V3(-2, 0, 0); p0.neck = V3(-10, 0, 0)
    p0.legs { s in .fk(V3(s * 0.04, 0, -1), V3(s * 0.04, 0.02, -1), V3(0, -0.3, -1)) }
    for _ in 0..<8 { let s = solve(p0); var b = Build(); b.body(s); p0.root.y += (top - 0.5) - underside(b, x: 7, z: s.chest.pt(V3(0, 12, 0)).z) }
    let k0 = solve(p0)
    let low = sStraight(k0.L.sh, x: half, toward: k0.L.sh - V3(0, 100, 0), slack: 0.3)
    let chestZ = k0.chest.pt(V3(0, 4, 10)).z
    let high = V3(half, top - 7 - 1.5 - camber, chestZ)
    return Move(id: "row_cambered_lying", title: "Rematore da prono con barra sagomata", primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 66, el: 8), rest: 1, frames: 28,
        pose: { t in
            var p = p0
            let c = lerp(low, high, t)
            p.arms { s in .grip(V3(s * c.x, c.y, c.z), pole: V3(s * 0.7, 0.4, -0.7)) }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { k, _ in
            var q = Props()
            q.bench(z0: k0.pelvis.o.z - 84, z1: k0.chest.pt(V3(0, 14, 0)).z, top: top, half: 13)
            let c = (k.L.grip + k.R.grip) / 2
            q.cap(c + V3(-9, camber, 0), c + V3(9, camber, 0), 1.35)
            for s: Float in [-1, 1] {
                q.cap(c + V3(s * 9, camber, 0), c + V3(s * 18, 0, 0), 1.35)
                q.cap(c + V3(s * 18, 0, 0), c + V3(s * 62, 0, 0), 1.35)
                let l = q.label(); q.plateLabels.insert(l)
                q.cyl(c + V3(s * 62, 0, 0), c + V3(s * 67, 0, 0), 14, round: 0.8, label: l)
            }
            return q
        },
        rules: [
            Rule("disteso prono, busto orizzontale", nil, 84...96) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("petto sulla panca (cm)", nil, -1.8...0.4) { underside($0.b, x: 7, z: $0.s.chest.pt(V3(0, 12, 0)).z) - top },
            Rule("braccia distese in partenza", 0, 164...180) { $0.elbow() },
            Rule("gomiti oltre la schiena alla fine (cm)", 1, -45...(-2)) { sElbowBack($0) },
            Rule("barra sotto la panca alla fine (cm)", 1, -0.3...1.5) { (top - 7) - ($0.gripC.y + camber + 1.35) },
            Rule("gambe distese sulla panca", nil, 168...180) { $0.knee() }
        ],
        covers: ["fx_lying_cambered_barbell_row"], note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta")
}

private func schienaExtra() -> [Move] {
    [
        sLever("row_leverage_iso", "Rematore iso-laterale a leva", covers: ["fx_leverage_iso_row"]),
        sTrxFacePull(),
        sRackPull("rack_pull", "Rack pull", bands: false, covers: ["fx_rack_pulls"]),
        sRackPull("rack_pull_bands", "Rack pull con elastici", bands: true, covers: ["fx_rack_pull_with_bands"]),
        sAlternate("row_gorilla_kettlebell", "Gorilla row con kettlebell", .gorilla, covers: ["kb_gorilla_row"]),
        sAlternate("row_kettlebells_alternate", "Rematore con kettlebell alternato", .bent, covers: ["fx_alternating_kettlebell_row"]),
        sAlternate("row_renegade", "Renegade row alternato", .renegade, covers: ["fx_alternating_renegade_row"]),
        sBarPull("pullup_chest_to_bar", "Trazioni petto alla sbarra", chestY: 17, lean: 26, arch: 6, covers: ["chest_to_bar_pull_up"],
                 extra: [Rule("busto inclinato indietro alla fine", 1, 20...40) { $0.trunk }], note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta"),
        sBarPull("chin_gironda_sternum", "Trazioni allo sterno", chestY: 6, lean: 46, arch: 12, covers: ["fx_gironda_sternum_chins"],
                 extra: [Rule("busto molto indietro alla fine", 1, 40...70) { $0.trunk }, Rule("schiena inarcata alla fine", 1, -34...(-12)) { $0.spine }], note: "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta: schiena inarcata, sterno alla sbarra"),
        sArcher(), sVBarPull(), sLandmineRow(),
        sKneelRow("row_kneeling_high_pulley", "Rematore ai cavi alti in ginocchio", .both, covers: ["fx_kneeling_high_pulley_row"]),
        sKneelRow("row_kneeling_high_pulley_one_arm", "Rematore a un braccio ai cavi alti in ginocchio", .one, covers: ["fx_kneeling_single_arm_high_pulley_row"]),
        sNeckRow(), sBandPulldown(), sBandRow(), sHighPulley(), sSkiErg(), sSumoHighPull(), sGoodMorningPins(), sHeadBenchRaise(), sCamberedRow()
    ]
}

// MARK: - terzo giro: sospensioni

private let sGuide = "Coerente con la guida del catalogo (data/exercise_guides_it.txt); nessuna fonte esterna letta"
private let sBarY: Float = 225

/// Corpo appeso: posa di base per le sospensioni.
private func sHung(_ pitch: Float, lum: Float = -3, neck: Float = 0, thigh: Float = -4, shin: Float = -26, shrug: Float = 0) -> Pose {
    var p = Pose()
    p.pitch = pitch; p.lum = V3(lum, 0, 0); p.tho = V3(lum * 0.6, 0, 0); p.neck = V3(neck, 0, 0); p.shrug = shrug
    p.legs { s in .fk(dirS(thigh, out: 3, side: s), dirS(shin, out: 1, side: s), V3(0, -0.8, -0.35)) }
    p.root = V3(0, 90, 0)
    return p
}
/// Braccia tese sotto le mani: trova la radice.
private func sDeadHang(_ base: Pose, half: Float, x: Float = 0) -> Pose {
    var p = base
    p.root.x = x
    for _ in 0..<14 {
        p.arms { s in .grip(V3(s * half, sBarY, 0), pole: V3(s, -0.3, 0.2)) }
        let k = solve(p)
        let dl = k.L.sh.x - half, dr = k.R.sh.x + half, r = sReach - 0.2
        let dx = max(abs(dl), abs(dr))
        p.root.y += (sBarY - max(0, r * r - dx * dx - k.L.sh.z * k.L.sh.z).squareRoot() - k.L.sh.y) * 0.9
        p.root.z -= k.L.sh.z * 0.9
    }
    return p
}
/// Porta un punto del corpo nel punto dato.
private func sPlace(_ base: Pose, _ point: (Skel) -> V3, at target: V3) -> Pose {
    var p = base
    p.root += target - point(solve(p))
    return p
}
private func sChin(_ k: Skel) -> V3 { k.head.pt(V3(0, 7, 8)) }
private func sHighBar(_ half: Float = 46, posts: Bool = false) -> Props { var q = Props(); q.highBar(V3(0, sBarY, 0), half: half, posts: posts); return q }

private func sNegative() -> Move {
    let half: Float = 27
    let lo = sDeadHang(sHung(0, shrug: 1.5), half: half)
    var hi = sHung(-10, lum: -7, neck: 2, thigh: 4, shin: -40, shrug: -1)
    hi = sPlace(hi, { V3(0, sChin($0).y, $0.chest.pt(V3(0, 17, 12.6)).z) }, at: V3(0, sBarY + 3.5, -2.5))
    let pose: (Float) -> Pose = { a in
        var p = sHung(lerp(-10, 0, a), lum: lerp(-7, -3, a), neck: lerp(2, 0, a), thigh: lerp(4, -4, a), shin: lerp(-40, -26, a), shrug: lerp(-1, 1.5, a))
        p.root = lerp(hi.root, lo.root, a)
        p.root.z -= sin(.pi * a) * 4
        p.arms { s in .grip(V3(s * half, sBarY, 0), pole: V3(s, -0.3, 0.15)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    let top = solve(pose(0)).lL.an.y - 9
    var m = Move(id: "pullup_negative", title: "Trazioni negative", primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 118, el: 7), rest: 0, frames: 30,
        pose: pose,
        props: { _, _ in var q = sHighBar(); q.step(0, -52, w: 50, d: 32, h: top); return q },
        rules: [
            Rule("parte con il mento sopra la sbarra (cm)", 0, 1...7) { $0.chin.y - sBarY },
            Rule("finisce a braccia distese", 1, 165...180) { $0.elbow() },
            Rule("presa poco più larga delle spalle", nil, 1.2...1.7) { $0.gripWidth },
            Rule("il corpo scende: mento molto sotto la sbarra alla fine (cm)", 1, 30...60) { sBarY - $0.chin.y },
            Rule("appena staccato dal rialzo: piedi sopra il piano (cm)", 0, 4...14) { $0.s.lL.an.y - top },
            Rule("sbarra fuori da testa e busto (cm)", nil, 0.2...70) { $0.gap(V3(0, sBarY, 0), 1.5, [G.torso, G.head]) }
        ],
        covers: ["negative_pull_up"], note: sGuide + "; solo discesa, lenta")
    m.oneWay = true; m.seconds = 4
    return m
}

private func sRearTop(_ half: Float) -> Pose {
    let base = sHung(10, lum: 0, neck: 20, thigh: -10, shin: -40, shrug: -1)
    return sPlace(base, { $0.head.pt(V3(0, 1.5, -6.6)) }, at: V3(0, sBarY - 0.5, 1.7))
}
private func sRearPull() -> Move {
    let half: Float = 39
    let lo = sDeadHang(sHung(0, shrug: 1.5), half: half)
    let hi = sRearTop(half)
    return Move(id: "pullup_behind_neck", title: "Trazioni dietro la nuca", primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 150, el: 8), rest: 1, frames: 30,
        pose: { a in
            var p = sHung(lerp(0, 10, smooth01(a * 1.5)), lum: lerp(-3, 0, a), neck: lerp(0, 20, smooth01(a * 1.6)), thigh: lerp(-4, -10, a), shin: lerp(-26, -40, a), shrug: lerp(1.5, -1, a))
            p.root = lerp(lo.root, hi.root, a)
            p.root.z = lerp(lo.root.z, hi.root.z, smooth01(a * 1.8))
            p.arms { s in .grip(V3(s * half, sBarY, 0), pole: V3(s, -0.3, 0)) }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { _, _ in sHighBar() },
        rules: [
            Rule("braccia distese in basso", 0, 165...180) { $0.elbow() },
            Rule("presa larga", nil, 1.8...2.1) { $0.gripWidth },
            Rule("sbarra alla nuca alla fine (cm)", 1, -0.6...1.5) { $0.gap(V3(0, sBarY, 0), 1.5, [G.head, G.torso]) },
            Rule("la testa passa davanti alla sbarra (cm)", 1, 4...18) { $0.s.head.pt(V3(0, 10, 0)).z },
            Rule("busto quasi eretto", nil, 0...16) { $0.trunk },
            Rule("sbarra mai dentro testa e busto (cm)", nil, -0.6...70) { $0.gap(V3(0, sBarY, 0), 1.5, [G.head, G.torso]) }
        ],
        covers: ["fx_wide_grip_rear_pull_up"], note: sGuide + "; richiede buona mobilità delle spalle")
}

/// Alto sopra la sbarra con il corpo spostato di lato di `x`.
private func sSideTop(_ half: Float, x: Float) -> Pose {
    var p = sHung(-6, lum: -6, neck: 0, thigh: -2, shin: -30, shrug: -0.5)
    p.root.x = x
    for _ in 0..<14 {
        let k = solve(p)
        p.root.y += (sBarY + 3 - sChin(k).y) * 0.9
        p.root.z += (-11 - k.L.sh.z) * 0.9
    }
    return p
}
private func sSideMove(_ id: String, _ title: String, typewriter: Bool, covers: [String]) -> Move {
    let half: Float = 40, shift: Float = 22
    let lo = sDeadHang(sHung(0, shrug: 1.5), half: half)
    let mid = sSideTop(half, x: 0), left = sSideTop(half, x: shift), right = sSideTop(half, x: -shift)
    // tappe: (tempo, radice, quanto si è saliti)
    let keys: [(Float, V3, Float)] = typewriter
        ? [(0, lo.root, 0), (0.15, mid.root, 1), (0.27, left.root, 1), (0.73, right.root, 1), (0.85, mid.root, 1), (1, lo.root, 0)]
        : [(0, lo.root, 0), (0.25, left.root, 1), (0.5, lo.root, 0), (0.75, right.root, 1), (1, lo.root, 0)]
    var rules = [
        Rule("braccia distese in basso", 0, 165...180) { $0.elbow() },
        Rule("presa larga", nil, 1.8...2.1) { $0.gripWidth },
        Rule("sbarra fuori da testa e busto (cm)", nil, 0.2...70) { $0.gap(V3($0.s.head.o.x, sBarY, 0), 1.5, [G.torso, G.head]) }
    ]
    let tl: Float = typewriter ? 0.27 : 0.25, tr: Float = typewriter ? 0.73 : 0.75
    for (t, s) in [(tl, Float(1)), (tr, Float(-1))] {
        rules.append(Rule("mento sopra la sbarra di lato (cm)", t, 0.5...6) { $0.chin.y - sBarY })
        rules.append(Rule("corpo spostato verso una mano (cm)", t, 14...28) { $0.s.chest.o.x * s })
    }
    if typewriter { rules.append(Rule("passando al centro il mento resta sopra (cm)", 0.5, 0.5...6) { $0.chin.y - sBarY }) }
    var m = Move(id: id, title: title, primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 184, el: 6), rest: tl, frames: 48,
        pose: { t in
            var i = 0
            while i < keys.count - 2 && t > keys[i + 1].0 { i += 1 }
            let u = (t - keys[i].0) / (keys[i + 1].0 - keys[i].0), a = lerp(u, smooth01(u), 0.3)
            let up = lerp(keys[i].2, keys[i + 1].2, a)
            var p = sHung(lerp(0, -6, up), lum: lerp(-3, -6, up), thigh: lerp(-4, -2, up), shin: lerp(-26, -30, up), shrug: lerp(1.5, -0.5, up))
            p.root = lerp(keys[i].1, keys[i + 1].1, a)
            p.arms { s in .grip(V3(s * half, sBarY, 0), pole: V3(s, -0.5, 0.55)) }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { _, _ in sHighBar() },
        rules: rules, covers: covers, note: sGuide)
    m.oneWay = true; m.seconds = typewriter ? 5 : 4
    return m
}

private func sOneArmChin() -> Move {
    let hx: Float = 0
    func body(_ a: Float) -> Pose {
        var p = sHung(lerp(0, -8, a), lum: lerp(-3, -5, a), thigh: lerp(-2, 6, a), shin: -30, shrug: lerp(1.5, -1.5, a))
        p.armR = .fk(dirS(4, out: 12, side: -1), dirS(14, out: 6, side: -1))
        return p
    }
    var lo = body(0), hi = body(1)
    hi.armL = .grip(V3(hx, sBarY, 0), pole: V3(0.4, -0.6, 1))
    for _ in 0..<16 {
        lo.armL = .grip(V3(hx, sBarY, 0), pole: V3(0.3, -0.3, 1))
        let k = solve(lo), dx = k.L.sh.x - 8, r = sReach - 0.2
        lo.root.x -= dx * 0.9
        lo.root.y += (sBarY - max(0, r * r - 64 - k.L.sh.z * k.L.sh.z).squareRoot() - k.L.sh.y) * 0.9
        lo.root.z -= k.L.sh.z * 0.9
        let h = solve(hi)
        hi.root.y += (sBarY + 3 - sChin(h).y) * 0.9
        hi.root.z += (-11 - h.L.sh.z) * 0.9
        hi.root.x += (12 - h.L.sh.x) * 0.9
    }
    return Move(id: "chinup_one_arm", title: "Trazioni a un braccio a presa inversa", primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 162, el: 7), rest: 1, frames: 30,
        pose: { a in
            var p = body(a)
            p.root = lerp(lo.root, hi.root, a)
            p.armL = .grip(V3(hx, sBarY, 0), pole: V3(0.4, -0.6, 1)); p.gripAxisL = V3(1, 0, 0)
            return p
        },
        props: { _, _ in sHighBar() },
        rules: [
            Rule("braccio disteso in basso", 0, 165...180) { $0.elbow(1) },
            Rule("una sola mano sulla sbarra: l'altra lungo il corpo (cm sotto la spalla)", nil, 40...70) { $0.s.R.sh.y - $0.s.R.grip.y },
            Rule("mento sopra la sbarra alla fine (cm)", 1, 0.5...6) { $0.chin.y - sBarY },
            Rule("gomito che scende verso il fianco (cm sotto la spalla)", 1, 8...35) { $0.s.L.sh.y - $0.s.L.el.y },
            Rule("braccio ben flesso in alto", 1, 30...80) { $0.elbow(1) },
            Rule("sbarra fuori da testa e busto (cm)", nil, 0.2...70) { $0.gap(V3($0.s.head.o.x, sBarY, 0), 1.5, [G.torso, G.head]) }
        ],
        covers: ["fx_one_arm_chin_up"], note: sGuide)
}

private func sHangingPike() -> Move {
    func pose(_ a: Float) -> Pose {
        let th = rad(lerp(0, 34, a))
        var p = sHung(lerp(0, -62, a), lum: lerp(-3, 14, a), neck: lerp(0, 16, a), thigh: 0, shin: 0, shrug: lerp(1.5, -1, a))
        p.root = .zero
        let want = V3(Dim.shX, sBarY - cos(th) * (sReach - 0.4), -sin(th) * (sReach - 0.4))
        p.arms { s in .grip(V3(s * 21, sBarY, 0), pole: V3(s, -0.3, 0.2)) }
        for _ in 0..<8 { let sh = solve(p).L.sh; p.root += V3(0, want.y - sh.y, want.z - sh.z) }
        // gambe tese: dalla verticale in basso fino a portare le caviglie davanti alla sbarra
        let hip = solve(p).lL.hip
        let end = normalize(V3(0, sBarY - 6, 9) - hip)
        let d = slerpDir(slerpDir(V3(0, -1, 0), V3(0, 0, 1), min(1, a * 2)), end, max(0, a * 2 - 1))
        p.legs { s in .fk(d, d, perp(V3(0, 0, 1), d, V3(0, 1, 0))) }
        p.arms { s in .grip(V3(s * 21, sBarY, 0), pole: V3(s, -0.3, 0.2)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    return Move(id: "hanging_pike", title: "Pike alla sbarra", primary: [.addome], secondary: [.schiena], cam: Cam(az: 92, el: 6), rest: 1, frames: 30, pose: pose,
        props: { _, _ in sHighBar() },
        rules: [
            Rule("braccia tese", nil, 162...180) { $0.elbow() },
            Rule("gambe tese", nil, 170...180) { $0.knee() },
            Rule("in partenza appeso in linea", 0, 170...180) { $0.hip() },
            Rule("caviglie alla sbarra alla fine (cm sotto)", 1, -4...16) { sBarY - $0.s.lL.an.y },
            Rule("anche molto chiuse alla fine", 1, 24...75) { $0.hip() },
            Rule("sbarra fuori dalle gambe (cm)", nil, -0.6...200) { $0.gap(V3($0.s.lL.an.x, sBarY, 0), 1.5, [G.tL, G.sL]) }
        ],
        covers: ["fx_hanging_pike"], note: "Tecnica comune, fonte non letta: gambe tese fino alla sbarra")
}

private func sChinCrunch() -> Move {
    let half: Float = 19
    let lo = sDeadHang(sHung(0, shrug: 1.5), half: half)
    let hi = sPlace(sHung(-16, lum: 6, neck: 4, thigh: 100, shin: -10, shrug: -1), { V3(0, sChin($0).y, $0.chest.pt(V3(0, 17, 12.6)).z) }, at: V3(0, sBarY + 3, -3))
    return Move(id: "chinup_crunch", title: "Trazioni inverse con ginocchia al petto", primary: [.schiena], secondary: [.addome, .bicipiti], cam: Cam(az: 100, el: 7), rest: 1, frames: 30,
        pose: { a in
            var p = sHung(lerp(0, -16, a), lum: lerp(-3, 6, a), neck: lerp(0, 4, a), thigh: lerp(-4, 100, a), shin: lerp(-26, -10, a), shrug: lerp(1.5, -1, a))
            p.root = lerp(lo.root, hi.root, a)
            p.root.z -= sin(.pi * a) * 6
            p.arms { s in .grip(V3(s * half, sBarY, 0), pole: V3(s * 0.3, -0.2, 1)) }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { _, _ in sHighBar() },
        rules: [
            Rule("braccia distese in basso", 0, 165...180) { $0.elbow() },
            Rule("presa larga quanto le spalle", nil, 0.85...1.15) { $0.gripWidth },
            Rule("mento sopra la sbarra alla fine (cm)", 1, 0.5...6) { $0.chin.y - sBarY },
            Rule("ginocchia verso il petto: anche chiuse", 1, 45...100) { $0.hip() },
            Rule("ginocchia piegate in alto", 1, 45...110) { $0.knee() },
            Rule("sbarra fuori da testa, busto e gambe (cm)", nil, 0.2...70) { $0.gap(V3(0, sBarY, 0), 1.5, [G.torso, G.head, G.tL]) }
        ],
        covers: ["fx_gorilla_chin_crunch"], note: sGuide)
}

private func sRocky() -> Move {
    let half: Float = 33
    let lo = sDeadHang(sHung(0, shrug: 1.5), half: half)
    let front = sPlace(sHung(-12, lum: -8, neck: 2, thigh: 0, shin: -30, shrug: -1), { V3(0, $0.chest.pt(V3(0, 17, 12.6)).y, $0.chest.pt(V3(0, 17, 12.6)).z) }, at: V3(0, sBarY - 5, -2.2))
    let back = sRearTop(half)
    var m = Move(id: "pullup_alternate_front_back", title: "Trazioni alternate davanti e dietro", primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 112, el: 7), rest: 0.25, frames: 48,
        pose: { t in
            let first = t < 0.5
            let u = 1 - abs((first ? t : t - 0.5) * 4 - 1), a = lerp(u, smooth01(u), 0.4)
            let top = first ? front : back
            var p = first ? sHung(lerp(0, -12, a), lum: lerp(-3, -8, a), neck: lerp(0, 2, a), thigh: lerp(-4, 0, a), shin: -28, shrug: lerp(1.5, -1, a))
                : sHung(lerp(0, 10, smooth01(a * 1.5)), lum: lerp(-3, 0, a), neck: lerp(0, 20, smooth01(a * 1.6)), thigh: lerp(-4, -10, a), shin: lerp(-26, -40, a), shrug: lerp(1.5, -1, a))
            p.root = lerp(lo.root, top.root, a)
            p.root.z = lerp(lo.root.z, top.root.z, smooth01(a * 1.8))
            p.arms { s in .grip(V3(s * half, sBarY, 0), pole: V3(s, -0.3, first ? 0.5 : 0.2)) }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { _, _ in sHighBar() },
        rules: [
            Rule("braccia distese in basso", 0, 165...180) { $0.elbow() },
            Rule("presa poco più larga delle spalle", nil, 1.5...1.8) { $0.gripWidth },
            Rule("prima salita: sbarra davanti al petto (cm sotto il mento)", 0.25, 4...18) { $0.chin.y - sBarY },
            Rule("prima salita: testa dietro la sbarra (cm)", 0.25, -25...(-4)) { $0.s.head.pt(V3(0, 10, 0)).z },
            Rule("seconda salita: testa davanti alla sbarra (cm)", 0.75, 4...18) { $0.s.head.pt(V3(0, 10, 0)).z },
            Rule("seconda salita: sbarra alla nuca (cm)", 0.75, -0.6...1.5) { $0.gap(V3(0, sBarY, 0), 1.5, [G.head, G.torso]) },
            Rule("sbarra mai dentro testa e busto (cm)", nil, -0.6...70) { $0.gap(V3(0, sBarY, 0), 1.5, [G.head, G.torso]) }
        ],
        covers: ["fx_rocky_pull_ups_pulldowns"], note: sGuide)
    m.oneWay = true; m.seconds = 5
    return m
}

// MARK: - terzo giro: leve e anelli

private func sLeverHold(_ id: String, _ title: String, front: Bool, covers: [String]) -> Move {
    let dirZ: Float = front ? -1 : 1        // verso in cui guarda la testa
    let half: Float = front ? 21 : 23
    let barY: Float = 215
    func pose(_ u: Float) -> Pose {
        let a = front ? lerp(0.55, 1, u) : u
        var p = Pose()
        p.pitch = 90 * dirZ; p.lum = V3(front ? 1 : -1, 0, 0); p.neck = V3(front ? 8 : -12, 0, 0); p.shrug = -1
        let tuckT = front ? normalize(V3(0, 0.55, -0.83)) : normalize(V3(0, -0.8, 0.6))
        let tuckS = front ? normalize(V3(0, -0.8, -0.6)) : normalize(V3(0, -0.1, -1))
        let flat = V3(0, 0, -dirZ)
        let t = slerpDir(tuckT, flat, a)
        let ang = atan2(t.y, t.z) + rad(128 * (1 - a)) * (front ? 1 : -1)
        let s = V3(0, sin(ang), cos(ang))
        _ = tuckS
        p.legs { side in .fk(t, s, V3(0, front ? 0.6 : -0.6, -dirZ)) }
        // le mani restano sotto la sbarra; le spalle si spostano perché il baricentro resti lì sotto
        let off = lerp(front ? 44 : 24, 44, a)
        let want = V3(Dim.shX, barY - max(0, pow(sReach - 0.15, 2) - off * off - pow(Dim.shX - half - 0.5, 2)).squareRoot(), off * dirZ)
        p.root = V3(0, 130, 0)
        p.arms { side in .grip(V3(side * half, barY, 0), pole: V3(side, 0, dirZ)) }
        for _ in 0..<8 { let sh = solve(p).L.sh; p.root += V3(0, want.y - sh.y, want.z - sh.z) }
        p.arms { side in .grip(V3(side * half, barY, 0), pole: V3(side, 0, dirZ)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    var m = Move(id: id, title: title, primary: [.schiena], secondary: [.addome], cam: Cam(az: 112, el: 8), rest: 1, frames: 26, pose: pose,
        props: { _, _ in var q = Props(); q.highBar(V3(0, barY, 0), half: 40, posts: false); return q },
        rules: [
            Rule("braccia tese", nil, 168...180) { $0.elbow() },
            Rule("busto orizzontale", nil, 82...98) { $0.trunk },
            Rule("schiena neutra", nil, -8...8) { $0.spine },
            Rule("corpo in linea alla fine", 1, 170...180) { $0.hip() },
            Rule("gambe tese alla fine", 1, 172...180) { $0.knee() },
            Rule("in partenza gambe ancora raccolte: ginocchia piegate", 0, front ? 80...135 : 30...100) { $0.knee() },
            Rule("bacino circa sotto la sbarra alla fine (cm)", 1, -10...14) { $0.s.pelvis.o.z * -dirZ },
            Rule("sbarra fuori dal corpo (cm)", nil, 0.2...200) { $0.gap(V3(0, barY, 0), 1.5, [G.torso, G.head, G.tL, G.sL]) }
        ],
        covers: covers, note: sGuide + "; dalla posizione raccolta alla tenuta")
    m.seconds = 2.2
    return m
}

private func sRings(_ q: inout Props, _ k: Skel, _ top: Float, x: Float) {
    for s: Float in [-1, 1] {
        let g = k.arm(s).grip, a = V3(s * x, top, 0), u = normalize(a - g)
        let ax = k.arm(s).hand.r.columns.0
        q.torus(g + u * 8.8, axis: normalize(cross(ax, u)), 8.8, 1.2)
        q.cable(g + u * 17.3, a)
    }
    q.cap(V3(-40, top, 0), V3(40, top, 0), 2.0)
}

private func sSkinTheCat() -> Move {
    let ringY: Float = 222, half: Float = 21
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let a = 1 - abs(2 * t - 1)
        let turn = -318 * a
        p.pitch = turn; p.shrug = 0
        let tuck = smooth01(a * 2.2) * (1 - smooth01((a - 0.72) / 0.28) * 0.8)
        let r = rotX(turn)
        let th = slerpDir(V3(0, -1, 0.02), V3(0, 0.55, 0.84), tuck)
        let sh = slerpDir(V3(0, -1, -0.02), V3(0, -0.98, -0.2), tuck)
        p.legs { s in .fk(r * th, r * sh, r * slerpDir(V3(0, -0.8, 0.6), V3(0, -1, 0.3), tuck)) }
        p.neck = V3(lerp(0, 18, tuck), 0, 0)
        p.root = .zero
        let want = V3(Dim.shX, ringY - sReach + 0.15, 0)
        for _ in 0..<8 {
            let c = solve(p).chest
            p.arms { s in .grip(V3(s * half, ringY, 0), pole: c.dir(V3(s, 0, -0.3))) }
            let s = solve(p).L.sh; p.root += V3(0, want.y - s.y, want.z - s.z)
        }
        let c = solve(p).chest
        p.arms { s in .grip(V3(s * half, ringY, 0), pole: c.dir(V3(s, 0, -0.3))) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    var m = Move(id: "skin_the_cat_rings", title: "Skin the cat agli anelli", primary: [.schiena], secondary: [.spalle, .addome], cam: Cam(az: 72, el: 7), rest: 0.27, frames: 88, pose: pose,
        props: { k, _ in var q = Props(); sRings(&q, k, 290, x: half); return q },
        rules: [
            Rule("braccia tese", nil, 165...180) { $0.elbow() },
            Rule("appeso in linea in partenza", 0, 170...180) { $0.hip() },
            Rule("a metà rovesciato: testa sotto il bacino (cm)", 0.27, 10...80) { $0.s.pelvis.o.y - $0.s.head.o.y },
            Rule("raccolto nel passaggio", 0.27, 20...80) { $0.hip() },
            Rule("in fondo: testa di nuovo sopra il bacino (cm)", 0.5, 15...70) { $0.s.head.o.y - $0.s.pelvis.o.y },
            Rule("in fondo: piedi sotto il bacino (cm)", 0.5, 30...90) { $0.s.pelvis.o.y - $0.s.lL.an.y },
            Rule("piedi sempre sopra il pavimento (cm)", nil, 2...300) { $0.s.lL.an.y }
        ],
        covers: ["ring_skin_the_cat"], note: sGuide + "; rotazione lenta")
    m.seconds = 8; m.oneWay = true
    return m
}

// MARK: - terzo giro: muscle up

private func sMuscleUp(rings: Bool) -> Move {
    let barY: Float = 232, half: Float = rings ? 26 : 25
    func body(_ pitch: Float, _ thigh: Float, _ shin: Float, _ neck: Float, _ lum: Float) -> Pose { sHung(pitch, lum: lum, neck: neck, thigh: thigh, shin: shin) }
    // tappe: appeso, petto alla sbarra, transizione con le spalle sopra, appoggio a braccia tese
    var k0 = body(0, -4, -26, 0, -3)
    for _ in 0..<14 {
        k0.arms { s in .grip(V3(s * half, barY, 0), pole: V3(s, -0.3, 0.2)) }
        let k = solve(k0), dx = k.L.sh.x - half
        k0.root.y += (barY - max(0, pow(sReach - 0.2, 2) - dx * dx - k.L.sh.z * k.L.sh.z).squareRoot() - k.L.sh.y) * 0.9
        k0.root.z -= k.L.sh.z * 0.9
    }
    let front: (Skel) -> V3 = { $0.chest.pt(V3(0, 4, 12.6)) }
    let k1 = sPlace(body(-20, 22, -10, 8, -4), front, at: V3(0, barY + 0.5, rings ? 2.3 : -2.0))
    let k2 = sPlace(body(34, 40, -10, -20, 2), front, at: V3(0, barY + 4, rings ? 3 : -1.6))
    var k3 = body(8, 8, -20, -4, -2)
    k3.arms { s in .grip(V3(s * half, barY, 0), pole: V3(s * 0.3, 0, -1)) }
    for _ in 0..<20 {
        let k = solve(k3), dx = k.L.sh.x - half
        k3.root.y += (barY + max(0, pow(sReach - 0.3, 2) - dx * dx - pow(k.L.sh.z - 0, 2)).squareRoot() - k.L.sh.y) * 0.9
        k3.root.z += (rings ? 2 : -(k.chest.pt(V3(0, -28, 9)).z + 3)) * 0.6
        if rings { k3.root.z -= k.L.sh.z * 0.6 + 1.2 }
    }
    let keys: [(Float, Pose, V3)] = [(0, k0, V3(1, -0.3, 0.2)), (0.4, k1, V3(1, -1, -0.1)), (0.66, k2, V3(0.35, 0.5, -1)), (1, k3, V3(0.3, 0, -1))]
    func pose(_ time: Float) -> Pose {
        let t = min(1, (1 - abs(2 * time - 1)) * 1.0)
        var i = 0
        while i < keys.count - 2 && t > keys[i + 1].0 { i += 1 }
        let (t0, a0, p0) = keys[i], (t1, a1, p1) = keys[i + 1]
        let u = (t - t0) / (t1 - t0), a = i == 0 ? smooth01(u) * u.squareRoot() : lerp(u, smooth01(u), 0.2)
        var p = a0
        p.pitch = lerp(a0.pitch, a1.pitch, a); p.lum = lerp(a0.lum, a1.lum, a); p.tho = lerp(a0.tho, a1.tho, a); p.neck = lerp(a0.neck, a1.neck, a)
        p.root = lerp(a0.root, a1.root, a)
        if i == 2 && !rings { p.root.z -= sin(.pi * a) * 9 }
        let th0: Float = [-4, 22, 40, 8][i], th1: Float = [-4, 22, 40, 8][i + 1], sh0: Float = [-26, -10, -10, -20][i], sh1: Float = [-26, -10, -10, -20][i + 1]
        p.legs { s in .fk(dirS(lerp(th0, th1, a), out: 3, side: s), dirS(lerp(sh0, sh1, a), out: 1, side: s), V3(0, -0.8, -0.35)) }
        let pole = lerp(p0, p1, a)
        p.arms { s in .grip(V3(s * half, barY, 0), pole: V3(s * pole.x, pole.y, pole.z)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    var m = Move(id: rings ? "muscle_up_rings" : "muscle_up_bar", title: rings ? "Muscle-up agli anelli" : "Muscle-up alla sbarra", primary: [.schiena], secondary: [.tricipiti, .petto], cam: Cam(az: 122, el: 8), rest: 0.33, frames: 96, pose: pose,
        props: { k, _ in
            var q = Props()
            if rings { sRings(&q, k, 345, x: half) } else { q.highBar(V3(0, barY, 0), half: 40, posts: false) }
            return q
        },
        rules: [
            Rule("appeso a braccia tese in partenza", 0, 165...180) { $0.elbow() },
            Rule("petto alla sbarra prima della spinta (cm sopra il punto basso del petto)", 0.2, -2...3) { $0.s.chest.pt(V3(0, 4, 12.6)).y - barY },
            Rule("transizione: spalle sopra le mani (cm)", 0.33, 8...40) { $0.s.L.sh.y - barY },
            Rule("transizione: busto inclinato avanti sopra la presa", 0.33, 24...50) { $0.trunk },
            Rule("appoggio finale a braccia tese", 0.5, 165...180) { $0.elbow() },
            Rule("appoggio finale: spalle ben sopra le mani (cm)", 0.5, 55...63) { $0.s.L.sh.y - barY },
            Rule("appoggio finale: busto quasi verticale", 0.5, 0...15) { $0.trunk }
        ],
        covers: [rings ? "ring_muscle_up" : "fx_muscle_up"], note: sGuide + "; senza slancio kipping")
    m.seconds = 5; m.oneWay = true
    return m
}

private func schienaThird() -> [Move] {
    [
        sNegative(), sRearPull(),
        sSideMove("pullup_side_to_side", "Trazioni da lato a lato", typewriter: false, covers: ["fx_side_to_side_chins"]),
        sSideMove("pullup_typewriter", "Trazioni typewriter", typewriter: true, covers: ["typewriter_pull_up"]),
        sOneArmChin(), sHangingPike(), sChinCrunch(), sRocky(),
        sLeverHold("front_lever_hold", "Front lever", front: true, covers: ["front_lever"]),
        sLeverHold("back_lever_hold", "Back lever", front: false, covers: ["back_lever"]),
        sSkinTheCat(), sMuscleUp(rings: false), sMuscleUp(rings: true)
    ] + schienaThirdB()
}

// MARK: - terzo giro: rematori, scapole, lombari

private func sStraddleRow() -> Move {
    var stance = sBentStance(pitch: 66, knee: 142, kg: 30, half: 19)
    stance.neck = V3(-16, 0, 0)
    let k0 = solve(stance)
    let low = sStraight(k0.R.sh, x: -3, toward: V3(-3, 0, k0.R.sh.z + 4), slack: 0.3)
    let high = k0.chest.pt(V3(-3, -12, 24.6))
    let pivot = V3(0, 5, -130)
    return Move(id: "row_landmine_straddle_one_arm", title: "Rematore a un braccio a cavallo della barra", primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 318, el: 14), rest: 1, frames: 28,
        pose: { t in
            var p = stance
            p.armR = .grip(lerp(low, high, t), pole: V3(-0.45, 0.8, -1)); p.gripAxisR = V3(1, 0, 0)
            let k = solve(p)
            p.armL = .palm(k.lL.hip + (k.lL.kn - k.lL.hip) * 0.72 + V3(1, 3, 8.5), pole: V3(1, 0, -0.5), hand: V3(-0.2, -1, 0.1))
            return p
        },
        props: { k, _ in
            var q = Props()
            let h = k.R.grip, u = normalize(h - pivot)
            q.cap(pivot, h + u * 21, 1.6)
            q.box(V3(pivot.x, 3, pivot.z), V3(8, 3, 8), round: 1.5)
            let l = q.label(); q.plateLabels.insert(l)
            q.cyl(h + u * 12, h + u * 17, 14, round: 0.8, label: l)
            return q
        },
        rules: [
            Rule("busto inclinato e fermo", nil, 54...72) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("ginocchia morbide", nil, 130...165) { $0.knee() },
            Rule("braccio quasi teso in partenza", 0, 158...180) { $0.elbow(-1) },
            Rule("gomito oltre la schiena alla fine (cm)", 1, -45...(-4)) { $0.onChest($0.s.R.el).z },
            Rule("barra all'addome alla fine (torace)", 1, -22...(-4)) { $0.onChest($0.s.R.grip).y },
            Rule("barra fra le due gambe (cm dal centro)", nil, -10...2) { $0.s.R.grip.x }
        ],
        covers: ["fx_bent_over_one_arm_long_bar_row"], load: 30, note: sGuide)
}

private func sStandingRetraction() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.stand(half: 11, out: 8, soft: 1); p.lum = V3(-2, 0, 0); p.neck = V3(-2, 0, 0)
        p.protract = lerp(3.5, -4.5, t); p.shrug = lerp(0.5, -2.5, t)
        p.arms { s in .fk(dirS(lerp(4, 0, t), out: 7, side: s), dirS(lerp(6, 2, t), out: 3, side: s)) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    let z0 = solve(pose(0)).L.sh.z, y0 = solve(pose(0)).L.sh.y
    var m = Move(id: "shrug_middle_back_standing", title: "Scrollate per la schiena media", primary: [.schiena], cam: Cam(az: 108, el: 6), rest: 1, frames: 24, pose: pose,
        props: { k, _ in var q = Props(); q.dumbbells(k, half: 10, r: 5); return q },
        rules: [
            Rule("braccia tese", nil, 165...180) { $0.elbow() },
            Rule("busto eretto e fermo", nil, 0...6) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("spalle che vanno indietro (cm)", 1, 6...10) { z0 - $0.s.L.sh.z },
            Rule("spalle che scendono, non salgono (cm)", 1, 1...6) { y0 - $0.s.L.sh.y }
        ],
        covers: ["fx_middle_back_shrug"], load: 20, note: sGuide)
    m.focus = (V3(0, 118, 0), 60); m.seconds = 1.8
    return m
}

private func sSideLyingRaise() -> Move {
    let top: Float = 48
    var p0 = Pose()
    p0.roll = 90; p0.root = V3(10, top + 17, 0); p0.neck = V3(0, 0, 0)
    p0.legs { s in .fk(V3(0.93, 0, 0.36), V3(0.93, 0, -0.36), V3(0, 0, 1)) }
    for _ in 0..<8 { var b = Build(); b.body(solve(p0)); let low = [-20, -10, 0, 10].map { underside(b, x: Float($0) - 20, z: 0) }.min()!; p0.root.y += (top - 0.5) - low }
    let k0 = solve(p0)
    let d0 = normalize(V3(0.05, -0.08, 1)), d1 = V3(0.02, 1, 0.08)
    return Move(id: "rear_delt_raise_side_lying", title: "Alzate posteriori a un braccio sdraiati sul fianco", primary: [.spalle], secondary: [.schiena], cam: Cam(az: 28, el: 20), rest: 1, frames: 28,
        pose: { t in
            var p = p0
            let d = slerpDir(d0, d1, t)
            p.armL = .fk(d, normalize(d + V3(0.2, 0, 0)))
            p.armR = .fk(normalize(V3(0.1, -0.15, 1)), normalize(V3(-1, -0.1, 0.45)))
            p.gripAxisL = V3(1, 0, 0)
            return p
        },
        props: { k, _ in
            var q = Props()
            q.box(V3(-8, top - 3.5, 0), V3(62, 3.5, 15), round: 2.4)
            for x: Float in [-58, 40] { q.box(V3(x, (top - 7) / 2, 0), V3(3, (top - 7) / 2, 10), round: 0.8) }
            q.dumbbell(k.L.grip, axis: k.L.hand.r.columns.0, half: 8, r: 4.6)
            return q
        },
        rules: [
            Rule("braccio davanti al petto in partenza (cm davanti alla spalla)", 0, 45...65) { $0.s.L.grip.z - $0.s.L.sh.z },
            Rule("braccio verso il soffitto alla fine (cm sopra la spalla)", 1, 50...65) { $0.s.L.grip.y - $0.s.L.sh.y },
            Rule("gomito appena flesso e fermo", nil, 150...175) { $0.elbow(1) },
            Rule("busto sdraiato sul fianco, fermo", nil, 80...100) { $0.trunk },
            Rule("fianchi uno sopra l'altro (scarto in avanti, cm)", nil, -2...2) { $0.s.lL.hip.z - $0.s.lR.hip.z },
            Rule("schiena neutra", nil, -12...8) { $0.spine }
        ],
        covers: ["fx_dumbbell_lying_one_arm_rear_lateral_raise"], note: sGuide)
}

private func sFloorHyper() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, 11, 0); p.pitch = 90; p.lum = V3(lerp(0, -13, t), 0, 0); p.tho = V3(lerp(0, -10, t), 0, 0); p.neck = V3(lerp(-4, -2, t), 0, 0)
        p.legs { s in .fk(V3(s * 0.05, -0.02, -1), V3(s * 0.05, -0.01, -1), V3(0, -0.25, -1)) }
        let k = solve(p)
        p.arms { s in .palm(k.head.pt(V3(s * 9, 9, -10)), pole: k.chest.dir(V3(s, 0.1, -0.5)), hand: k.head.dir(V3(-s, 0.25, -0.1))) }
        return p
    }
    let y0 = solve(pose(0)).chest.pt(V3(0, 14, 0)).y
    return Move(id: "hyperextension_floor", title: "Iperestensioni senza panca", primary: [.schiena], secondary: [.glutei], cam: Cam(az: 84, el: 12), rest: 1, frames: 26, pose: pose,
        props: { _, _ in var q = Props(); q.mat(z0: -105, z1: 100, half: 30); return q },
        rules: [
            Rule("petto sollevato alla fine (cm)", 1, 9...24) { $0.s.chest.pt(V3(0, 14, 0)).y - y0 },
            Rule("piedi a terra, gambe ferme (caviglie, cm)", nil, 4...14) { $0.s.lL.an.y },
            Rule("gambe tese", nil, 165...180) { $0.knee() },
            Rule("bacino a terra (cm)", nil, 10...12) { $0.s.pelvis.o.y },
            Rule("inarcamento contenuto alla fine", 1, -26...(-8)) { $0.spine },
            Rule("mani dietro la nuca (distanza dalla testa, cm)", nil, -2...6) { $0.gap($0.s.L.grip, 3, [G.head]) }
        ],
        covers: ["fx_hyperextensions_with_no_hyperextension_bench"], note: sGuide)
}

private func sPullThrough() -> Move {
    let anchor = V3(0, 16, -110)
    func body(_ t: Float) -> Pose {
        var p = Pose(); p.plant(half: 17, out: 14)
        p.pitch = lerp(66, 0, t); p.lum = V3(-2, 0, 0); p.neck = V3(lerp(-20, 0, t), 0, 0)
        p.root = V3(0, 82, lerp(-20, 4, t)); p.kneeAngle(lerp(146, 176, t))
        for _ in 0..<2 { p.balance(0, over: 4); p.kneeAngle(lerp(146, 176, t)) }
        return p
    }
    func pose(_ t: Float) -> Pose {
        var p = body(t)
        var h = V3(3.5, 60, -10)
        for _ in 0..<6 {
            let k = solve(p)
            h = sStraight(k.L.sh, x: 3.5, toward: lerp(V3(3.5, k.lL.kn.y - 6, k.lL.kn.z - 16), V3(3.5, k.pelvis.o.y - 18, k.pelvis.o.z + 17), t), slack: 0.4)
            p.arms { s in .grip(V3(s * h.x, h.y, h.z), pole: V3(s, 0, -0.4)) }
        }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    return Move(id: "good_morning_band_pull_through", title: "Good morning con elastico fra le gambe", primary: [.femorali], secondary: [.glutei, .schiena], cam: Cam(az: 62, el: 10), rest: 0, frames: 28, pose: pose,
        props: { k, _ in
            var q = Props()
            q.cap(V3(0, 0, anchor.z), V3(0, anchor.y + 8, anchor.z), 3)
            q.box(V3(0, 1.5, anchor.z), V3(10, 1.5, 10), round: 1)
            for s: Float in [-1, 1] { q.cable(anchor, k.arm(s).grip) }
            return q
        },
        rules: [
            Rule("busto inclinato in avanti in basso", 0, 55...75) { $0.trunk },
            Rule("in piedi alla fine", 1, 0...6) { $0.trunk },
            Rule("braccia tese", nil, 160...180) { $0.elbow() },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("ginocchia morbide", nil, 140...178) { $0.knee() },
            Rule("mani fra le gambe (cm dal centro)", nil, 0...6) { abs($0.s.L.grip.x) }
        ],
        covers: ["fx_band_good_morning_pull_through"], load: 0, note: sGuide)
}

private func sSmithSideUpright() -> Move {
    var p0 = Pose(); p0.stand(half: 12, out: 10, soft: 1); p0.lum = V3(-2, 0, 0)
    let k0 = solve(p0)
    let x: Float = 25
    var low = V3(x, 80, 0)
    do { var p = p0; for _ in 0..<6 { let sh = solve(p).L.sh; low = sStraight(sh, x: x, toward: V3(x, sh.y - 100, sh.z), slack: 0.3); p.armL = .grip(low, pole: V3(1, 0, -0.3)) } }
    let z = low.z
    let high = V3(x + 2, k0.L.sh.y - 21, z)
    return Move(id: "upright_row_smith_side_one_arm", title: "Tirata al mento al multipower a un braccio", primary: [.spalle], secondary: [.schiena], cam: Cam(az: 334, el: 9), rest: 1, frames: 28,
        pose: { t in
            var p = p0
            p.armL = .grip(lerp(low, high, t), pole: V3(1, 0.5, -0.15)); p.gripAxisL = V3(0, 0, 1)
            return p
        },
        props: { k, _ in
            var q = Props()
            let g = k.L.grip, c = V3(g.x, g.y, z)
            q.barbell(c, axis: V3(0, 0, 1), half: 66, plate: 13, collar: 52)
            for s: Float in [-1, 1] { q.box(V3(c.x + 4, 105, c.z + s * 46), V3(2.2, 105, 2.2), round: 0.6); q.box(V3(c.x, 2, c.z + s * 46), V3(30, 2, 3), round: 0.8) }
            return q
        },
        rules: [
            Rule("braccio quasi disteso in partenza", 0, 160...180) { $0.elbow() },
            Rule("gomito più in alto della mano alla fine (cm)", 1, 4...30) { $0.s.L.el.y - $0.s.L.grip.y },
            Rule("gomito non oltre l'altezza della spalla (cm sopra)", 1, -8...6) { $0.s.L.el.y - $0.s.L.sh.y },
            Rule("mano al petto alla fine (cm sotto la spalla)", 1, 15...26) { $0.s.L.sh.y - $0.s.L.grip.y },
            Rule("busto fermo e verticale", nil, 0...6) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("sbarra di fianco al corpo (cm dalla linea mediana)", nil, 20...30) { $0.s.L.grip.x }
        ],
        covers: ["fx_smith_machine_one_arm_upright_row"], load: 15, note: sGuide + "; di lato al multipower")
}

private func schienaThirdB() -> [Move] {
    [sStraddleRow(), sStandingRetraction(), sSideLyingRaise(), sFloorHyper(), sPullThrough(), sSmithSideUpright()]
}
