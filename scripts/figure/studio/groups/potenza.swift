import Foundation
import simd

// Gruppo `potenza`: stacchi, cardio, salti, sollevamenti olimpici.

private let potSecondi: [String: Double] = [
    "box_jump": 3.0, "standing_long_jump": 2.8, "jump_squat": 2.0, "jump_squat_hands_behind_head": 2.0, "tuck_jump": 2.0, "lateral_bound": 2.2, "jump_lunge": 2.0,
    "walking": 1.1, "incline_walking": 1.2, "running": 0.75, "hill_sprint": 0.65, "sprint": 0.58,
    "stationary_bike": 0.9, "road_cycling": 0.8, "recumbent_bike": 1.0, "air_bike_machine": 0.9, "elliptical": 1.2,
    "jump_rope": 0.6, "double_under": 0.95, "jumping_jack": 1.1, "butt_kicks": 0.7, "high_knees_skip": 0.7,
    "clean": 2.6, "hang_clean": 2.4, "power_clean": 2.3, "power_snatch": 2.4, "snatch": 2.6, "hang_snatch": 2.4, "clean_and_jerk": 3.6, "clean_and_press": 3.2, "burpee": 3.2, "bench_jump": 3.0, "clean_pull": 2.0, "snatch_pull": 2.0, "push_jerk": 2.0, "split_jerk": 2.6]
let groupMoves: [Move] = (potenzaStacchi() + potenzaRumeni() + potenzaCorsa() + potenzaBici() + potenzaSalti() + potenzaRitmo() + potenzaOlimpici() + potenzaBurpee() + potenzaGiro4()).map { var m = $0; if let d = potSecondi[m.id] { m.seconds = d }; return m }

// MARK: - aiuti comuni del gruppo

private let potLegs: Set<Int32> = [G.torso, G.tL, G.tR, G.sL, G.sR]

/// Aria fra un'asta lungo X (semilunghezza `span`, raggio `r`) e tronco e gambe.
private func potAir(_ o: O, _ c: V3, _ span: Float, _ r: Float = 1.35) -> Float {
    (-16...16).map { o.gap(c + V3(Float($0) / 16 * span, 0, 0), r, potLegs) }.min()!
}
/// Attrezzo appeso a braccia tese che cade dalle spalle e si accosta al corpo (come `hangBar`, ma con raggio e ampiezza scelti).
private func potHang(_ p: Pose, gx: Float, r: Float = 1.35, xs: [Float], minZ: Float = 4.5, extra: [(V3, Float)] = []) -> V3 {
    let k = solve(p); var b = Build(); b.body(k)
    let reach = Dim.ua + Dim.fa + Dim.grip - 0.05, R = (reach * reach - pow(gx - k.L.sh.x, 2)).squareRoot()
    func at(_ i: Float) -> V3 { V3(0, k.L.sh.y - R * cos(rad(i)), k.L.sh.z + R * sin(rad(i))) }
    func hits(_ c: V3) -> Bool {
        for x in xs where bodyDist(b, c + V3(x, 0, 0), groups: potLegs) - r < 0.05 { return true }
        for (o, rr) in extra where bodyDist(b, c + o, groups: potLegs) - rr < 0.05 { return true }
        return false
    }
    // passi larghi, poi fini attorno al contatto
    var i: Float = 60
    while i > -50 {
        if at(i).z <= minZ {
            var j = min(60, i + 3)
            while j > i, at(j).z > minZ { if hits(at(j)) { return at(min(60, j + 0.1)) }; j -= 0.1 }
            return at(j)
        }
        if i < 60, hits(at(i)) {
            var j = min(60, i + 3)
            while j > i { if hits(at(j)) { return at(min(60, j + 0.1)) }; j -= 0.1 }
            return at(min(60, i + 0.1))
        }
        i -= 3
    }
    return at(i)
}
/// Piedi piatti su un piano alto `h`.
private func potFeet(_ p: inout Pose, half: Float, out: Float, h: Float = 0, z: Float = 0) {
    let k = sin(rad(out)), c = cos(rad(out))
    p.legs { s in .track(V3(s * half, Dim.ankleY + h, z), toe: V3(s * k, 0, c)) }
}
private func potSpan(_ a: Float, _ b: Float, _ n: Int = 16) -> [Float] { (-n...n).map { let x = Float($0) / Float(n) * b; return abs(x) < a ? (x < 0 ? -a : a) : x } }
/// Angolo dell'anca nel piano sagittale: l'apertura delle gambe non conta.
private func potHipSide(_ o: O) -> Float { let l = o.s.lL; var th = l.kn - l.hip, tr = o.trunkDir; th.x = 0; tr.x = 0; return angle(th, tr) }
/// Ginocchio nella direzione della punta, a gamba piegata (con i piedi larghi, a gamba quasi tesa la misura non vale).
private func potTrack(_ o: O, _ side: Float = 1) -> Float { o.knee(side) > 128 ? 0 : o.kneeTrack(side) }
private func potPlatform(_ q: inout Props, h: Float, half: Float, z: Float = 5) { if h > 0 { q.step(0, z, w: half * 2, d: 40, h: h) } }

// MARK: - stacchi da terra

private enum PotImp { case bar, trap, kb }

private struct PotPull {
    var half: Float = 10, out: Float = 10, gx: Float = 24
    var knee: Float = 108                 // ginocchio in partenza
    var barY: Float = 22.5                // altezza dell'impugnatura in partenza
    var lead: Float = 3                   // spalle davanti all'impugnatura (cm)
    var h: Float = 0                      // rialzo sotto i piedi
    var imp = PotImp.bar
    var endKnee: Float = 174
}

private func potPull(_ c: PotPull) -> (Float) -> Pose {
    func body(_ pitch: Float, _ knee: Float, _ z: Float, _ a: Float) -> Pose {
        var p = Pose(); potFeet(&p, half: c.half, out: c.out, h: c.h)
        p.pitch = pitch; p.lum = V3(-2, 0, 0); p.neck = V3(lerp(-24, 1, a), 0, 0)
        p.root = V3(0, 60 + c.h, z); p.kneeAngle(knee); return p
    }
    func hold(_ p: Pose) -> V3 {
        switch c.imp {
        case .bar:                        // l'asta passa davanti a tibie e cosce su tutta la sua lunghezza
            return potHang(p, gx: c.gx, xs: potSpan(0, c.half + 14))
        case .trap:                       // le maniglie stanno ai lati, sopra il mesopiede: la trappola non si appoggia alle gambe
            let k = solve(p), reach = Dim.ua + Dim.fa + Dim.grip - 0.05, dx = c.gx - k.L.sh.x, z: Float = 4.5
            let dz = z - k.L.sh.z
            return V3(0, k.L.sh.y - (reach * reach - dx * dx - dz * dz).squareRoot(), z)
        case .kb:                         // sopra il mesopiede finché ci sta, poi la palla si accosta davanti al corpo
            return potHang(p, gx: c.gx, r: 1.5, xs: [-c.gx, c.gx], extra: [(V3(0, -17, 0), 9.6), (V3(-9, 13, -1), 4.4), (V3(9, 13, -1), 4.4)])
        }
    }
    func grab(_ p: inout Pose) {
        let g = hold(p)
        switch c.imp {
        case .bar: p.arms { s in .grip(g + V3(s * c.gx, 0, 0), pole: V3(s * (c.half > 20 ? 0.9 : 0.5), 0, -1)) }; p.grips { _ in V3(1, 0, 0) }
        case .trap: p.arms { s in .grip(g + V3(s * c.gx, 0, 0), pole: V3(s, 0, -0.4)) }; p.grips { _ in V3(0, 0, 1) }
        case .kb: p.arms { s in .grip(g + V3(s * c.gx, 0, 0), pole: V3(s, 0, -0.3)) }; p.grips { _ in V3(1, 0, 0) }
        }
    }
    let kg: Float = c.imp == .kb ? 24 : 80
    func com(_ p: Pose) -> Float { let k = solve(p); return O(s: k, b: Build(), p: Props(), t: 0).com(kg, (k.L.grip + k.R.grip) / 2).z }
    var pitch0: Float = 55, z0: Float = -28
    for _ in 0..<40 {
        let p = body(pitch0, c.knee, z0, 0), g = hold(p), sh = solve(p).L.sh
        pitch0 = max(5, min(92, pitch0 + (g.y - c.barY) * 0.35)); z0 += (g.z + c.lead - sh.z) * 0.5
    }
    var start = body(pitch0, c.knee, z0, 0); grab(&start)
    var end = body(-1, c.endKnee, -0.5, 1); grab(&end)
    let over0 = max(2.5, com(start)), over1 = max(3, min(8, com(end)))
    return { t in
        // prima si distendono le ginocchia, poi l'anca: il busto si alza quando l'attrezzo supera il ginocchio
        let a = smooth01((t - 0.12) / 0.88)
        var p = body(lerp(pitch0, -1, a), lerp(c.knee, c.endKnee, 1 - pow(1 - t, 1.7)), lerp(z0, -0.5, a), a)
        grab(&p)
        if t > 0 || c.imp == .kb {
            let over = lerp(over0, over1, a)
            for _ in 0..<8 { p.root.z += (over - com(p)) * 0.8; p.kneeAngle(lerp(c.knee, c.endKnee, 1 - pow(1 - t, 1.7))); grab(&p) }
        }
        return p
    }
}

private func potPullProps(_ c: PotPull) -> (Skel, Float) -> Props {
    return { k, _ in
        var q = Props()
        let g = (k.L.grip + k.R.grip) / 2
        potPlatform(&q, h: c.h, half: c.half + 16)
        switch c.imp {
        case .bar: q.barbell(g, half: 80, plate: 22.5, collar: 65.5)
        case .trap:
            // telaio esagonale attorno al corpo, maniglie ai lati, manicotti in fuori
            let y = g.y - 9, x = c.gx
            let pts = [V3(x, y, g.z - 12), V3(x, y, g.z + 12), V3(16, y, g.z + 34), V3(-16, y, g.z + 34), V3(-x, y, g.z + 12), V3(-x, y, g.z - 12), V3(-16, y, g.z - 30), V3(16, y, g.z - 30)]
            let l = q.label()
            for i in 0..<pts.count { q.cap(pts[i], pts[(i + 1) % pts.count], 1.6, label: l) }
            for s: Float in [-1, 1] {
                for z: Float in [-7, 7] { q.cap(V3(s * x, y, g.z + z), V3(s * x, g.y, g.z + z), 1.2, label: l) }
                q.cap(V3(s * x, g.y, g.z - 7), V3(s * x, g.y, g.z + 7), 1.6, label: l)
                q.cap(V3(s * x, y, g.z), V3(s * 68, y, g.z), 2.0, label: l)
                let d = q.label(); q.plateLabels.insert(d)
                q.cyl(V3(s * 50, y, g.z), V3(s * 55, y, g.z), min(22.5, y), round: 0.8, label: d)
            }
        case .kb: q.kettlebell(g)
        }
        return q
    }
}

/// Criteri comuni agli stacchi che partono da terra.
private func potPullRules(_ c: PotPull, knee: ClosedRange<Float>, trunk: ClosedRange<Float>) -> [Rule] {
    var r = [
        Rule("braccia tese", nil, 168...180) { $0.elbow() },
        Rule("schiena neutra", nil, -12...6) { $0.spine },
        Rule("ginocchio in partenza", 0, knee) { $0.knee() },
        Rule("busto dalla verticale in partenza", 0, trunk) { $0.trunk },
        Rule("anche più basse delle spalle (cm)", 0, 8...70) { $0.s.L.sh.y - $0.s.lL.hip.y },
        Rule("anche più alte delle ginocchia (cm)", 0, 0...35) { $0.s.lL.hip.y - $0.s.lL.kn.y },
        Rule("anca distesa alla fine (vista di lato)", 1, 170...180) { potHipSide($0) },
        Rule("ginocchio disteso alla fine", 1, 168...180) { $0.knee() },
        Rule("ginocchia in linea con le punte", nil, 0...10) { potTrack($0) }
    ]
    if c.imp == .bar {
        r.append(Rule("asta che sfiora il corpo (cm)", nil, -0.3...4) { potAir($0, $0.gripC, c.half + 14) })
        r.append(Rule("asta vicina al mesopiede (cm dalla caviglia)", 0, 3...12) { $0.gripC.z })
        r.append(Rule("spalle appena davanti all'asta (cm)", 0, 1...6) { $0.s.L.sh.z - $0.gripC.z })
    } else {
        r.append(Rule("impugnatura sopra il mesopiede in partenza (cm)", 0, 3...7) { $0.gripC.z })
    }
    return r
}

private func potStacco(_ id: String, _ title: String, _ c: PotPull, az: Float = 62, prim: [Mu], sec: [Mu], rules: [Rule], covers: [String], note: String) -> Move {
    Move(id: id, title: title, primary: prim, secondary: sec, cam: Cam(az: az, el: 10), frames: 30,
         pose: potPull(c), props: potPullProps(c), rules: rules, covers: covers, load: c.imp == .kb ? 24 : 80, note: note)
}

private func potenzaStacchi() -> [Move] {
    var out: [Move] = []
    let conv = PotPull()
    out.append(potStacco("deadlift_conventional", "Stacco da terra", conv, az: 138, prim: [.femorali], sec: [.glutei, .schiena],
        rules: potPullRules(conv, knee: 95...130, trunk: 45...75),
        covers: ["deadlift", "fx_axle_deadlift", "fx_clean_deadlift"],
        note: "Ginocchio in partenza ≈ 110° ± 11,5 (PubMed 27893476, come nel modello base)"))
    let sumo = PotPull(half: 34, out: 38, gx: 14, knee: 95, lead: 2, endKnee: 175)
    out.append(potStacco("sumo_deadlift", "Stacco sumo", sumo, az: 152, prim: [.femorali], sec: [.glutei, .quadricipiti, .schiena],
        rules: potPullRules(sumo, knee: 90...125, trunk: 30...58) + [Rule("mani dentro le ginocchia (cm per lato)", 0, 8...40) { $0.s.lL.kn.x - $0.s.L.grip.x }],
        covers: ["fx_sumo_deadlift"],
        note: "tecnica comune, fonte non letta"))
    let trap = PotPull(half: 11, out: 8, gx: 31, knee: 96, barY: 32, imp: .trap)
    out.append(potStacco("trap_bar_deadlift", "Stacco con trap bar", trap, az: 40, prim: [.quadricipiti], sec: [.glutei, .femorali, .schiena],
        rules: potPullRules(trap, knee: 85...120, trunk: 30...55), covers: ["fx_trap_bar_deadlift"], note: "tecnica comune, fonte non letta"))
    let def = PotPull(knee: 82, lead: 2, h: 5)
    out.append(potStacco("deficit_deadlift", "Stacco da deficit", def, az: 118, prim: [.schiena], sec: [.femorali, .glutei, .quadricipiti],
        rules: potPullRules(def, knee: 75...110, trunk: 45...80) + [Rule("rialzo sotto i piedi (cm)", nil, 4.9...7.5) { $0.s.lL.an.y - Dim.ankleY }],
        covers: ["fx_deficit_deadlift"], note: "tecnica comune, fonte non letta"))
    let snatchDL = PotPull(gx: 41, knee: 92)
    out.append(potStacco("snatch_grip_deadlift", "Stacco con presa da strappo", snatchDL, az: 128, prim: [.femorali], sec: [.schiena, .glutei],
        rules: potPullRules(snatchDL, knee: 75...115, trunk: 45...80) + [Rule("presa da strappo / spalle", nil, 1.8...2.3) { $0.gripWidth }],
        covers: ["fx_snatch_deadlift"], note: "tecnica comune, fonte non letta"))
    let kb = PotPull(half: 17, out: 16, gx: 5, knee: 90, barY: 26.8, lead: 4, imp: .kb, endKnee: 175)
    out.append(potStacco("kettlebell_deadlift", "Stacco con kettlebell", kb, az: 52, prim: [.glutei], sec: [.femorali, .quadricipiti, .schiena],
        rules: potPullRules(kb, knee: 80...120, trunk: 30...65), covers: ["kb_deadlift"], note: "tecnica comune, fonte non letta"))
    let kbs = PotPull(half: 32, out: 38, gx: 5, knee: 92, barY: 26.8, lead: 2, imp: .kb, endKnee: 175)
    out.append(potStacco("kettlebell_sumo_deadlift", "Stacco sumo con kettlebell", kbs, az: 24, prim: [.glutei], sec: [.femorali, .quadricipiti],
        rules: potPullRules(kbs, knee: 90...125, trunk: 20...55), covers: ["sumo_deadlift_kb"], note: "tecnica comune, fonte non letta"))
    return out
}

// MARK: - piedi, fasi cicliche

/// Punto più basso della suola.
private func potSole(_ o: O, _ side: Float) -> Float { let f = o.s.leg(side).foot; return min(f.pt(V3(0, -6, -Dim.ankleY)).y, f.pt(V3(0, 17, -Dim.ankleY)).y) }
/// Come `potSole`, ma rispetto a una rampa di `slope` gradi.
private func potSoleOn(_ o: O, _ side: Float, _ slope: Float) -> Float {
    let f = o.s.leg(side).foot, k = tan(rad(slope))
    return [V3(0, -6, -Dim.ankleY), V3(0, 17, -Dim.ankleY)].map { let q = f.pt($0); return q.y - (slope > 0 ? (55 + q.z) * k : 0) }.min()!
}
private func potFrac(_ x: Float) -> Float { x - x.rounded(.down) }
private func potToe(_ pitch: Float) -> V3 { V3(0, sin(rad(pitch)), cos(rad(pitch))) }
/// Caviglia (z, y) di un piede che poggia con il centro a `zf` ed è inclinato di `pitch` gradi (+ punta su): ruota sul tallone o sulla punta.
private func potPlant(_ zf: Float, _ pitch: Float) -> (Float, Float) {
    let a: Float = pitch >= 0 ? -6 : 17, c = cos(rad(pitch)), s = sin(rad(pitch))
    return (zf + a - (a * c + Dim.ankleY * s), -(a * s - Dim.ankleY * c))
}
/// Curva periodica morbida per chiavi (fase, valore).
private func potCurve(_ k: [(Float, V3)], _ x: Float) -> V3 {
    let n = k.count
    func key(_ i: Int) -> (Float, V3) { let j = ((i % n) + n) % n; return (k[j].0 + Float((i - j) / n), k[j].1) }
    var i = n - 1; while i >= 0, k[i].0 > x { i -= 1 }
    let a = key(i), b = key(i + 1), z = key(i - 1), c = key(i + 2), d = b.0 - a.0, u = (x - a.0) / d
    let ma = (b.1 - z.1) / (b.0 - z.0) * d, mb = (c.1 - a.1) / (c.0 - a.0) * d, u2 = u * u, u3 = u2 * u
    let p0 = a.1 * (2 * u3 - 3 * u2 + 1), p1 = ma * (u3 - 2 * u2 + u), p2 = b.1 * (-2 * u3 + 3 * u2), p3 = mb * (u3 - u2)
    return p0 + p1 + p2 + p3
}

// MARK: - corsa e camminata (sul posto, come su un tappeto)

private struct PotGait {
    var stance: Float                       // quota del ciclo in appoggio
    var front: Float, back: Float           // centro del piede all'inizio e alla fine dell'appoggio
    var strike: Float, off: Float           // inclinazione del piede al contatto e allo stacco
    var swing: [(Float, V3)]                // fase di volo: (fase, (z, y, inclinazione))
    var hip: Float, bob: Float              // altezza del bacino a metà appoggio e oscillazione
    var pitch: Float, armBase: Float, armAmp: Float, elbow: Float   // elbow = flessione
    var slope: Float = 0
}

private func potFoot(_ g: PotGait, _ f: Float) -> V3 {      // (z, y, inclinazione) della caviglia
    func ground(_ x: Float) -> V3 {
        let u = x / g.stance, zf = lerp(g.front, g.back, u)
        let pitch = u < 0.18 ? lerp(g.strike, 0, smooth01(u / 0.18)) : u < 0.55 ? 0 : lerp(0, g.off, pow((u - 0.55) / 0.45, 1.5))
        let (z, y) = potPlant(zf, pitch); return V3(z, y, pitch)
    }
    if f <= g.stance { return ground(f) }
    var keys: [(Float, V3)] = [0, 0.3, 0.7, 1].map { (g.stance * $0, ground(g.stance * $0)) }
    keys += g.swing
    return potCurve(keys, f)
}

private func potGaitPose(_ g: PotGait) -> (Float) -> Pose {
    return { t in
        var p = Pose(); let h0 = 55 * tan(rad(g.slope))
        let y = g.hip + g.bob * (1 - cos(4 * .pi * (t - g.stance / 2))) / 2
        p.root = V3(0, y + h0, 0); p.pitch = g.pitch; p.neck = V3(-g.pitch * 0.7, 0, 0)
        p.tho = V3(0, -5 * cos(2 * .pi * t), 0)
        var reach = p.root.y
        p.legs { s in
            let f = potFrac(t + (s > 0 ? 0 : 0.5)), q = potFoot(g, f)
            let c = cos(rad(g.slope)), sn = sin(rad(g.slope))
            let an = V3(s * 10, q.x * sn + q.y * c + h0, q.x * c - q.y * sn)
            if f <= g.stance { let dz = an.z; reach = min(reach, an.y + (84.7 * 84.7 - dz * dz - 0.6).squareRoot()) }
            return .ik(an, pole: V3(s * 0.05, 0, 1), toe: potToe(q.z + g.slope))
        }
        p.root.y = reach
        p.arms { s in
            let a = g.armBase - s * g.armAmp * cos(2 * .pi * t)     // braccio opposto alla gamba
            return .fk(dirS(a, out: 9, side: s), dirS(a + g.elbow, out: 2, side: s))
        }
        return p
    }
}

private func potRampProps(_ slope: Float) -> Props {
    var q = Props()
    if slope > 0 {
        let h0 = 55 * tan(rad(slope)), c = cos(rad(slope)), s = sin(rad(slope))
        let mid = V3(0, h0, 0) - V3(0, c, -s) * 1.6
        q.box(mid, V3(26, 1.5, 54), M3(columns: (V3(1, 0, 0), V3(0, c, -s), V3(0, s, c))), round: 0.5)
    }
    return q
}

private func potenzaCorsa() -> [Move] {
    let run = PotGait(stance: 0.36, front: 14, back: -30, strike: 6, off: -42,
        swing: [(0.48, V3(-47, 34, -62)), (0.64, V3(-24, 47, -45)), (0.78, V3(10, 34, -10)), (0.9, V3(27, 20, 8))],
        hip: 89.5, bob: 6, pitch: 7, armBase: -8, armAmp: 34, elbow: 90)
    let walk = PotGait(stance: 0.6, front: 27, back: -34, strike: 18, off: -40,
        swing: [(0.70, V3(-30, 21, -45)), (0.81, V3(-4, 16, -10)), (0.91, V3(21, 14.5, 12))],
        hip: 92.4, bob: -3, pitch: 3, armBase: 0, armAmp: 20, elbow: 20)
    let sprint = PotGait(stance: 0.26, front: 8, back: -32, strike: -10, off: -48,
        swing: [(0.37, V3(-52, 40, -72)), (0.50, V3(-30, 60, -68)), (0.66, V3(12, 57, -28)), (0.80, V3(32, 37, -5)), (0.92, V3(22, 17, -6))],
        hip: 89, bob: 6, pitch: 12, armBase: -5, armAmp: 55, elbow: 92)
    var hill = sprint; hill.slope = 10; hill.swing[1].1.y = 57; hill.pitch = 17; hill.front = 14; hill.back = -30; hill.hip = 87
    var incline = walk; incline.slope = 10; incline.pitch = 8; incline.front = 25; incline.back = -30; incline.hip = 91.5

    func runRules(_ g: PotGait, lean: ClosedRange<Float>, high: ClosedRange<Float>) -> [Rule] {
        [
            Rule("in appoggio la suola è a terra (cm)", g.stance * 0.4, -0.5...0.6) { potSoleOn($0, 1, g.slope) },
            Rule("fase di volo: entrambi i piedi staccati (cm)", (g.stance + 0.5) / 2, 1.5...40) { min(potSoleOn($0, 1, g.slope), potSoleOn($0, -1, g.slope)) },
            Rule("braccio opposto alla gamba: mano destra avanti al contatto sinistro (cm)", 0, 20...80) { $0.s.R.grip.z - $0.s.L.grip.z },
            Rule("gomiti a circa 90 gradi", nil, 75...110) { $0.elbow() },
            Rule("busto appena inclinato avanti", nil, lean) { $0.trunk },
            Rule("tallone che risale in volo (ginocchio)", nil, 40...180) { $0.knee() },
            Rule("schiena neutra", nil, -10...8) { $0.spine },
            Rule("coscia che sale davanti (gradi sotto l'orizzontale)", 0.78 , high) { $0.thigh(1) }
        ]
    }
    func walkRules(_ g: PotGait, _ lean: ClosedRange<Float>) -> [Rule] {
        [
            Rule("un piede sempre a terra (cm)", nil, -0.5...1.2) { min(potSoleOn($0, 1, g.slope), potSoleOn($0, -1, g.slope)) },
            Rule("doppio appoggio al contatto del tallone (cm)", 0.02, -0.5...2.5) { max(potSoleOn($0, 1, g.slope), potSoleOn($0, -1, g.slope)) },
            Rule("braccio opposto alla gamba (cm)", 0, 8...50) { $0.s.R.grip.z - $0.s.L.grip.z },
            Rule("busto eretto", nil, lean) { $0.trunk },
            Rule("ginocchio d'appoggio quasi disteso a metà passo", 0.3, 160...180) { $0.knee(1) },
            Rule("ginocchio che si piega in volo", nil, 95...180) { $0.knee() },
            Rule("braccia morbide, quasi distese", nil, 150...170) { $0.elbow() }
        ]
    }
    func m(_ id: String, _ title: String, _ g: PotGait, _ rules: [Rule], _ covers: [String], _ note: String) -> Move {
        Move(id: id, title: title, primary: [.quadricipiti], secondary: [.glutei, .femorali, .polpacci], cam: Cam(az: 72, el: 8), frames: 30, loop: true,
             pose: potGaitPose(g), props: { _, _ in potRampProps(g.slope) }, rules: rules, covers: covers, feetMove: true, note: note)
    }
    return [
        m("running", "Corsa", run, runRules(run, lean: 3...14, high: -75 ... -30), ["run_outdoor", "interval_run"], "tecnica comune, fonte non letta"),
        m("walking", "Camminata", walk, walkRules(walk, 0...8), ["walking"], "tecnica comune, fonte non letta"),
        m("incline_walking", "Camminata in salita", incline, walkRules(incline, 3...14), [], "tecnica comune, fonte non letta; nessun codice del catalogo"),
        m("sprint", "Sprint", sprint, runRules(sprint, lean: 6...20, high: -40 ... 0), ["sprint", "fx_wind_sprints"], "tecnica comune, fonte non letta"),
        m("hill_sprint", "Sprint in salita", hill, runRules(hill, lean: 10...25, high: -40 ... 10), ["hill_sprint"], "tecnica comune, fonte non letta")
    ]
}

// MARK: - biciclette ed ellittica

private enum PotBikeKind { case spin, road, recumbent, fan }

private func potenzaBici() -> [Move] {
    func bike(_ kind: PotBikeKind, _ id: String, _ title: String, _ covers: [String]) -> Move {
        let rec = kind == .recumbent
        let crank = rec ? V3(0, 52, 66) : V3(0, 32, 0), r: Float = 17
        let footPitch: Float = rec ? 55 : -10, footX: Float = 12
        func pedal(_ t: Float, _ s: Float) -> V3 {
            let a = 2 * .pi * t + (s > 0 ? 0 : .pi)
            return crank + V3(s * footX, r * cos(a), r * sin(a))
        }
        // caviglia: l'avampiede (11 cm avanti, sotto la suola) sta sul pedale
        let y = potToe(footPitch), z = V3(0, cos(rad(footPitch)), -sin(rad(footPitch)))
        let ball = y * 11 - z * (Dim.ankleY + 1.2)
        func ankle(_ t: Float, _ s: Float) -> V3 { pedal(t, s) - ball }
        // il sellino è all'altezza che lascia il ginocchio a circa 148° nel punto più lontano
        let reach = (Dim.th * Dim.th + Dim.sh * Dim.sh - 2 * Dim.th * Dim.sh * cos(rad(148))).squareRoot()
        var root = rec ? V3(0, 62, 0) : V3(0, 100, -20)
        for _ in 0..<12 {
            let far = (0..<48).map { length(ankle(Float($0) / 48, 1) - (root + V3(Dim.hipX, 0, 0))) }.max()!
            if rec { root.z += far - reach } else { root.y -= far - reach }
        }
        let pitch: Float = kind == .spin ? 36 : kind == .road ? 46 : kind == .fan ? 16 : -32
        func base() -> Pose {
            var p = Pose(); p.root = root; p.pitch = pitch
            p.lum = V3(kind == .road ? 2 : 0, 0, 0); p.neck = V3(rec ? 24 : -pitch * 0.55, 0, 0)
            return p
        }
        let sh = solve(base()).L.sh
        let bar: V3 = rec ? V3(24, root.y + 1, root.z + 16) : kind == .fan ? V3(23, sh.y - 30, sh.z + 40) : V3(21, sh.y - (kind == .road ? 36 : 29), sh.z + (kind == .road ? 42 : 47))
        func hand(_ t: Float, _ s: Float) -> V3 {
            var h = V3(s * bar.x, bar.y, bar.z)
            if kind == .fan { h.z -= 10 * sin(2 * .pi * t + (s > 0 ? 0 : .pi)) }   // la mano va indietro quando il piede dello stesso lato va avanti
            return h
        }
        func seatY() -> Float { let k = solve(base()); var b = Build(); b.body(k); return underside(b, x: 6, z: root.z - 4) }
        let seat = seatY()
        let pose: (Float) -> Pose = { t in
            var p = base()
            p.legs { s in .ik(ankle(t, s), pole: V3(s * 0.05, rec ? 1 : 0.2, rec ? -0.2 : 1), toe: y) }
            p.arms { s in .grip(hand(t, s), pole: V3(s * (rec ? 0.6 : 0.35), -0.6, -0.6)) }
            p.grips { _ in kind == .fan || rec ? V3(0, 1, 0) : V3(1, 0, 0) }
            return p
        }
        let props: (Skel, Float) -> Props = { k, t in
            var q = Props()
            let frame = q.label()
            for s: Float in [-1, 1] {
                let pd = pedal(t, s)
                q.cap(crank + V3(s * 6, 0, 0), V3(s * 6.5, pd.y, pd.z), 1.6)
                q.box(pd - z * 0, V3(5, 1.1, 5.5), M3(columns: (V3(1, 0, 0), z, y)), round: 0.6)
            }
            switch kind {
            case .spin, .fan:
                let saddle = V3(0, seat - 2.4, root.z - 3)
                q.box(saddle, V3(8, 2.2, 13), round: 2)
                q.cap(crank, saddle - V3(0, 3, -3), 2.6, label: frame)
                q.cap(crank, V3(0, 4, -38), 2.6, label: frame)
                q.cap(crank, V3(0, 4, 40), 2.6, label: frame)
                for zz: Float in [-40, 42] { q.cap(V3(-20, 3, zz), V3(20, 3, zz), 2.6, label: frame) }
                let wheel = V3(0, kind == .fan ? 40 : 34, kind == .fan ? 50 : 44), R: Float = kind == .fan ? 30 : 23
                q.torus(wheel, axis: V3(1, 0, 0), R, kind == .fan ? 2.4 : 1.8)
                q.cap(crank, wheel, 2.0, label: frame)
                if kind == .fan {
                    for i in 0..<6 { let a = Float(i) * .pi / 3 + 2 * .pi * t; q.cap(wheel, wheel + V3(0, cos(a), sin(a)) * R, 0.9) }
                    for s: Float in [-1, 1] {
                        let h = hand(t, s)
                        q.cap(V3(s * bar.x, wheel.y, wheel.z), h, 1.8)
                        q.cap(h - V3(0, 8, 0), h + V3(0, 8, 0), 1.7)
                    }
                } else {
                    let h = hand(t, 1)
                    q.cap(wheel, V3(0, h.y - 3, h.z + 2), 2.4, label: frame)
                    q.cap(V3(-bar.x - 4, h.y, h.z), V3(bar.x + 4, h.y, h.z), 1.5)
                    q.cap(V3(0, h.y - 3, h.z + 2), V3(0, h.y, h.z), 1.8)
                }
            case .road:
                let saddle = V3(0, seat - 2.0, root.z - 3)
                q.box(saddle, V3(5, 1.6, 12), round: 1.4)
                let rear = V3(0, 34, -44), front = V3(0, 34, 60), h = hand(t, 1), head = V3(0, h.y - 10, h.z - 6)
                for c in [rear, front] { q.torus(c, axis: V3(1, 0, 0), 32, 1.8); for i in 0..<8 { let a = Float(i) * .pi / 4; q.cap(c, c + V3(0, cos(a), sin(a)) * 31, 0.35) } }
                q.cap(crank, saddle - V3(0, 2, -2), 1.8, label: frame)
                q.cap(crank, rear, 1.2, label: frame)
                q.cap(saddle - V3(0, 14, -4), rear, 1.2, label: frame)
                q.cap(saddle - V3(0, 14, -4), head, 1.8, label: frame)
                q.cap(crank, head - V3(0, 8, -2), 2.0, label: frame)
                q.cap(head, front, 1.6, label: frame)
                q.cap(head, V3(0, h.y - 1.5, h.z), 1.4, label: frame)
                q.cap(V3(-bar.x - 3, h.y, h.z), V3(bar.x + 3, h.y, h.z), 1.3)
                for s: Float in [-1, 1] { q.cap(V3(s * (bar.x + 2), h.y, h.z), V3(s * (bar.x + 2), h.y - 11, h.z + 3), 1.2) }
            case .recumbent:
                q.pad(V3(0, seat, root.z - 2), normal: V3(0, 1, 0), up: V3(0, 0, 1), halfLong: 13, halfWide: 16, thick: 3.5)
                let back = k.chest.pt(V3(0, 2, -12)), up = k.chest.r.columns.1
                q.pad(back, normal: k.chest.r.columns.2, up: up, halfLong: 24, halfWide: 14, thick: 3.5)
                q.cap(V3(0, seat - 10, root.z), V3(0, 6, root.z), 3, label: frame)
                q.cap(V3(0, 8, root.z - 25), V3(0, 8, crank.z + 25), 3, label: frame)
                q.cap(back - k.chest.r.columns.2 * 7, V3(0, seat - 10, root.z), 2.4, label: frame)
                q.cap(crank, V3(0, 8, crank.z), 3, label: frame)
                q.torus(crank + V3(0, 0, 20), axis: V3(1, 0, 0), 22, 2)
                q.cap(crank, crank + V3(0, 0, 20), 2.4, label: frame)
                for s: Float in [-1, 1] { let h = hand(t, s); q.cap(h - V3(0, 7, 0), h + V3(0, 7, 0), 1.6); q.cap(h - V3(0, 7, 0), V3(s * 10, seat - 8, root.z), 1.4, label: frame) }
            }
            return q
        }
        var rules: [Rule] = [
            Rule("ginocchio mai disteso del tutto nel punto basso", nil, 62...155) { $0.knee() },
            Rule("piede solidale al pedale (cm)", nil, 0...0.5) { o in length(o.s.lL.an - ankle(o.t, 1)) },
            Rule("glutei sulla sella (cm)", nil, -1.5...0.5) { o in underside(o.b, x: 6, z: root.z - 4) - seat },
            Rule("ginocchia in linea coi piedi (scarto laterale cm)", nil, 0...4) { o in abs(o.s.lL.kn.x - (o.s.lL.hip.x + o.s.lL.an.x) / 2) },
            Rule("busto dalla verticale", nil, kind == .spin ? 28...48 : kind == .road ? 38...60 : kind == .fan ? 8...28 : 22...42) { $0.trunk },
            Rule("gomiti: morbidi (sui manici mobili spingono e tirano)", nil, rec ? 100...175 : kind == .fan ? 80...178 : 105...175) { $0.elbow() },
            Rule("schiena neutra", nil, -8...8) { $0.spine }
        ]
        let low = (0..<48).map { Float($0) / 48 }.max { length(ankle($0, 1) - (root + V3(Dim.hipX, 0, 0))) < length(ankle($1, 1) - (root + V3(Dim.hipX, 0, 0))) }!
        rules.append(Rule("ginocchio nel punto basso", low, 140...155) { $0.knee() })
        if !rec { rules.append(Rule("sella dietro al movimento centrale (cm)", 0, 8...30) { o in crank.z - o.s.pelvis.o.z }) }
        return Move(id: id, title: title, primary: [.quadricipiti], secondary: [.glutei, .femorali, .polpacci], cam: Cam(az: 80, el: 8), rest: 0.25, frames: 30, loop: true,
                    pose: pose, props: props, rules: rules, covers: covers, feetMove: true, note: "ginocchio a circa 148° nel punto basso; tecnica comune, fonte non letta")
    }
    return [
        bike(.spin, "stationary_bike", "Cyclette", ["stationary_bike", "spin_class"]),
        bike(.road, "road_cycling", "Ciclismo su strada", ["road_cycling", "fx_bicycling"]),
        bike(.recumbent, "recumbent_bike", "Cyclette reclinata", ["fx_recumbent_bike"]),
        bike(.fan, "air_bike_machine", "Air bike", ["fx_fan_bike"])
    ]
}

// MARK: - stacco rumeno e a gambe tese (dall'alto)

private struct PotRdl {
    var half: Float = 10, out: Float = 8, gx: Float = 24
    var knee0: Float = 166, knee1: Float = 155
    var low: Float = 37                    // altezza dell'impugnatura in basso, da terra
    var h: Float = 0
    var dumbbell = false
}

private func potRdlPose(_ c: PotRdl) -> (Float) -> Pose {
    func make(_ pitch: Float, _ t: Float) -> Pose {
        var p = Pose(); potFeet(&p, half: c.half, out: c.out, h: c.h)
        let knee = lerp(c.knee0, c.knee1, smooth01(t * 2.2))
        p.pitch = pitch; p.lum = V3(-2, 0, 0); p.neck = V3(-min(pitch, 80) * 0.25, 0, 0)
        p.root = V3(0, Dim.hipY - 3 + c.h, -pitch * 0.2); p.kneeAngle(knee)
        for _ in 0..<7 {
            let g = c.dumbbell ? potHang(p, gx: c.gx, r: 5.6, xs: [-24, -18, -12, -6, 6, 12, 18, 24])
                               : potHang(p, gx: c.gx, xs: potSpan(0, c.half + 14), minZ: 1)
            p.arms { s in .grip(g + V3(s * c.gx, 0, 0), pole: V3(s * 0.5, 0, -1)) }; p.grips { _ in V3(1, 0, 0) }
            p.balance(c.dumbbell ? 40 : 70, over: lerp(4.5, 3.5, t)); p.kneeAngle(knee)
        }
        let g = c.dumbbell ? potHang(p, gx: c.gx, r: 5.6, xs: [-24, -18, -12, -6, 6, 12, 18, 24]) : potHang(p, gx: c.gx, xs: potSpan(0, c.half + 14), minZ: 1)
        p.arms { s in .grip(g + V3(s * c.gx, 0, 0), pole: V3(s * 0.5, 0, -1)) }
        return p
    }
    // inclinazione del busto che porta l'attrezzo all'altezza voluta
    var a: Float = 40, b: Float = 112
    for _ in 0..<9 { let m = (a + b) / 2; if solve(make(m, 1)).L.grip.y > c.low { a = m } else { b = m } }
    let bottom = (a + b) / 2
    return { t in make(bottom * t, t) }
}

private func potRdl(_ id: String, _ title: String, _ c: PotRdl, az: Float, knee: ClosedRange<Float>, height: ClosedRange<Float>, covers: [String], note: String) -> Move {
    let air = 1.35 as Float
    var rules = [
        Rule("ginocchia poco piegate e quasi costanti", nil, knee) { $0.knee() },
        Rule("schiena neutra", nil, -10...6) { $0.spine },
        Rule("braccia tese", nil, 170...180) { $0.elbow() },
        Rule("in piedi in partenza: busto", 0, 0...6) { $0.trunk },
        Rule("busto in basso", 1, 65...105) { $0.trunk },
        Rule("bacino che va indietro (cm dalla caviglia)", 1, -35 ... -12) { $0.s.pelvis.o.z },
        Rule("attrezzo rispetto al ginocchio in basso (cm sotto)", 1, height) { $0.s.lL.kn.y - $0.gripC.y },
        Rule("stinco quasi verticale", nil, 0...14) { $0.shin() }
    ]
    if c.dumbbell {
        rules.append(Rule("manubri che sfiorano le gambe (cm)", nil, -0.3...4) { o in [-18, -12, 12, 18].map { o.gap(o.gripC + V3(Float($0), 0, 0), 5.6, potLegs) }.min()! })
    } else {
        rules.append(Rule("asta che sfiora le gambe (cm)", nil, -0.3...3.5) { potAir($0, $0.gripC, c.half + 14, air) })
    }
    return Move(id: id, title: title, primary: [.femorali], secondary: [.glutei, .schiena], cam: Cam(az: az, el: 9), rest: 1, frames: 26,
                pose: potRdlPose(c), props: { k, _ in
                    var q = Props()
                    potPlatform(&q, h: c.h, half: c.half + 14)
                    if c.dumbbell { q.dumbbells(k, half: 11, r: 5.6) } else { q.barbell((k.L.grip + k.R.grip) / 2, half: 80, plate: 17, collar: 65.5) }
                    return q
                }, rules: rules, covers: covers, load: c.dumbbell ? 40 : 70, note: note)
}

private func potOneLegRdl() -> Move {
    let gx: Float = 6
    func make(_ t: Float) -> Pose {
        var p = Pose()
        let pitch = lerp(0, 82, t), knee = lerp(170, 158, smooth01(t * 2))
        p.pitch = pitch; p.lum = V3(-2, 0, 0); p.neck = V3(-pitch * 0.25, 0, 0)
        p.root = V3(0, Dim.hipY - 2, -pitch * 0.15)
        let ank = V3(-6, Dim.ankleY, 0)
        p.legR = .track(ank, toe: V3(-0.06, 0, 1))
        // la gamba libera resta in linea col busto e fa da contrappeso
        let at = pitch + 7 * (1 - t), ash = pitch + 24 * (1 - t) + 8 * t
        let th = V3(0, -cos(rad(at)), -sin(rad(at))), sh = V3(0, -cos(rad(ash)), -sin(rad(ash)))
        p.legL = .fk(th, sh, V3(0, -sin(rad(pitch)), cos(rad(pitch))))
        p.gripAxisL = V3(1, 0, 0)
        let d = (Dim.th * Dim.th + Dim.sh * Dim.sh - 2 * Dim.th * Dim.sh * cos(rad(knee))).squareRoot()
        func arm() {
            let k = solve(p), sp = k.L.sh, reach = Dim.ua + Dim.fa + Dim.grip - 0.05
            var b = Build(); b.body(k)
            var z = sp.z, g = V3(0, 0, 0)
            for _ in 0..<160 {      // il braccio pende dalla spalla; se la palla toccherebbe la coscia passa davanti
                g = V3(gx, sp.y - (reach * reach - pow(sp.x - gx, 2) - pow(z - sp.z, 2)).squareRoot(), z)
                if bodyDist(b, g + V3(0, -17, 0), groups: potLegs) > 9.5 { break }
                z += 0.25
            }
            p.armL = .grip(g, pole: V3(0.4, 0, -1))
            p.armR = .fk(dirS(2, out: 9, side: -1), dirS(6, out: 4, side: -1))
        }
        for _ in 0..<10 {
            let l = solve(p).lR, v = l.hip - l.an
            p.root.y += (l.an.y + max(0, d * d - v.x * v.x - v.z * v.z).squareRoot()) - l.hip.y
            arm()
            let k = solve(p), o = O(s: k, b: Build(), p: Props(), t: 0)
            p.root.z += (1.1 - o.com(20, k.L.grip).z) * 0.9
        }
        arm(); return p
    }
    return Move(id: "single_leg_rdl_kettlebell", title: "Stacco rumeno a una gamba con kettlebell", primary: [.femorali], secondary: [.glutei, .schiena], cam: Cam(az: 118, el: 10), rest: 1, frames: 30,
        pose: make, props: { k, _ in var q = Props(); q.kettlebell(k.L.grip); return q },
        rules: [
            Rule("ginocchio d'appoggio morbido", nil, 152...175) { $0.knee(-1) },
            Rule("schiena neutra", nil, -10...6) { $0.spine },
            Rule("braccio col peso teso, dal lato opposto alla gamba d'appoggio", nil, 170...180) { $0.elbow(1) },
            Rule("busto quasi orizzontale in basso", 1, 70...92) { $0.trunk },
            Rule("gamba libera in linea col busto", 1, 165...180) { $0.hip(1) },
            Rule("gamba libera sollevata (cm)", 1, 45...110) { $0.s.lL.an.y },
            Rule("piede d'appoggio piatto a terra (cm)", nil, -0.3...0.3) { potSole($0, -1) },
            Rule("kettlebell sopra il piede d'appoggio (cm avanti alla caviglia)", 1, 0...25) { $0.s.L.grip.z - $0.s.lR.an.z },
            Rule("bacino indietro (cm dalla caviglia)", 1, -30 ... -6) { $0.s.pelvis.o.z },
            Rule("piede d'appoggio fermo (cm)", nil, 0...0.1) { length($0.s.lR.an - V3(-6, Dim.ankleY, 0)) },
            Rule("baricentro col peso sopra il piede d'appoggio (cm dalla caviglia)", nil, -3...10) { $0.com(20, $0.s.L.grip).z }
        ],
        covers: ["kb_single_leg_rdl", "fx_kettlebell_one_legged_deadlift"], feetMove: true, note: "kettlebell nella mano opposta alla gamba d'appoggio; tecnica comune, fonte non letta")
}

private func potenzaRumeni() -> [Move] {
    [
        potRdl("romanian_deadlift", "Stacco rumeno", PotRdl(), az: 122, knee: 150...168, height: 6...20, covers: ["romanian_deadlift"], note: "tecnica comune, fonte non letta"),
        potRdl("romanian_deadlift_dumbbell", "Stacco rumeno con manubri", PotRdl(gx: 15, dumbbell: true), az: 122, knee: 150...168, height: 6...20, covers: ["db_romanian_deadlift"], note: "tecnica comune, fonte non letta"),
        potRdl("stiff_leg_deadlift", "Stacco a gambe tese con bilanciere", PotRdl(knee0: 174, knee1: 170, low: 30), az: 122, knee: 165...176, height: 12...28,
               covers: ["fx_stiff_legged_barbell_deadlift"], note: "ginocchia quasi tese ma non bloccate; tecnica comune, fonte non letta"),
        potRdl("stiff_leg_deadlift_dumbbell", "Stacco a gambe tese con manubri", PotRdl(gx: 15, knee0: 174, knee1: 170, low: 30, dumbbell: true), az: 140, knee: 165...176, height: 12...28,
               covers: ["fx_stiff_legged_dumbbell_deadlift"], note: "tecnica comune, fonte non letta"),
        potRdl("stiff_leg_deadlift_wide", "Stacco a gambe tese a piedi larghi", PotRdl(half: 26, out: 16, gx: 24, knee0: 173, knee1: 169, low: 34), az: 140, knee: 164...176, height: 6...24,
               covers: ["fx_wide_stance_stiff_legs"], note: "tecnica comune, fonte non letta"),
        potRdl("romanian_deadlift_deficit", "Stacco rumeno da deficit", PotRdl(low: 32, h: 8), az: 140, knee: 150...168, height: 14...34,
               covers: ["fx_romanian_deadlift_from_deficit"], note: "tecnica comune, fonte non letta"),
        potOneLegRdl()
    ]
}

// MARK: - movimenti a fasi (salti)

private enum PotHand { case fk(Float, Float, Float) }   // braccio in avanti, gomito piegato, apertura
private struct PotFootK { var x: Float = 10, z: Float = 0, pitch: Float = 0, lift: Float = 0 }
private enum PotEase { case both, accel, decel, line }
private struct PotK {
    var t: Float, root = V3(0, Dim.hipY - 0.8, 0), pitch: Float = 0, neck: Float? = nil
    var l = PotFootK(), r = PotFootK()
    var hl = PotHand.fk(3, 8, 8), hr = PotHand.fk(3, 8, 8)
    var ease = PotEase.both        // come si arriva a questa chiave
    var knees: Float = 0.1         // apertura delle ginocchia
}
/// Chiave con i due piedi e le due braccia uguali.
private func potK(_ t: Float, y: Float = Dim.hipY - 0.8, z: Float = 0, pitch: Float = 0, x: Float = 10, fz: Float = 0, toe: Float = 0, lift: Float = 0, arm: Float = 3, bend: Float = 8, out: Float = 8, ease: PotEase = .both) -> PotK {
    let f = PotFootK(x: x, z: fz, pitch: toe, lift: lift), h = PotHand.fk(arm, bend, out)
    return PotK(t: t, root: V3(0, y, z), pitch: pitch, l: f, r: f, hl: h, hr: h, ease: ease)
}

private func potPhases(_ keys: [PotK], handsBehindHead: Bool = false) -> (Float) -> Pose {
    return { t in
        var i = 0
        while i < keys.count - 2, keys[i + 1].t <= t { i += 1 }
        let a = keys[i], b = keys[i + 1]
        var u = max(0, min(1, (t - a.t) / (b.t - a.t)))
        let ua = u      // le braccia oscillano a velocità regolare
        switch b.ease { case .both: u = smooth01(u); case .accel: u = u * u; case .decel: u = 1 - (1 - u) * (1 - u); case .line: break }
        var p = Pose()
        p.root = lerp(a.root, b.root, u); p.pitch = lerp(a.pitch, b.pitch, u); p.lum = V3(-2, 0, 0)
        p.neck = V3(lerp(a.neck ?? -a.pitch * 0.5, b.neck ?? -b.pitch * 0.5, u), 0, 0)
        p.legs { s in
            let fa = s > 0 ? a.l : a.r, fb = s > 0 ? b.l : b.r
            let pa = potPlant(fa.z, fa.pitch), pb = potPlant(fb.z, fb.pitch)
            let an = V3(s * lerp(fa.x, fb.x, u), lerp(pa.1 + fa.lift, pb.1 + fb.lift, u), lerp(pa.0, pb.0, u))
            let pt = lerp(fa.pitch, fb.pitch, u)
            // la suola non scende mai sotto il pavimento mentre il piede ruota
            let low = max(Dim.ankleY * cos(rad(pt)) + 6 * sin(rad(pt)), Dim.ankleY * cos(rad(pt)) - 17 * sin(rad(pt)))
            let open = lerp(a.knees, b.knees, u)
            return .ik(V3(an.x, max(an.y, low), an.z), pole: V3(s * open, 0, 1), toe: V3(s * open * 0.4, sin(rad(pt)), cos(rad(pt))))
        }
        let k = solve(p)
        for s: Float in [1, -1] {
            let ha = s > 0 ? a.hl : a.hr, hb = s > 0 ? b.hl : b.hr
            guard case .fk(let aa, let ab, let ao) = ha, case .fk(let ba, let bb, let bo) = hb else { continue }
            let up = lerp(aa, ba, ua), bend = lerp(ab, bb, ua), out = lerp(ao, bo, ua)
            let arm = Arm.fk(dirS(up, out: out, side: s), dirS(up + bend, out: out * 0.4 - max(0, up - 120) * 0.25, side: s))
            if s > 0 { p.armL = arm } else { p.armR = arm }
        }
        if handsBehindHead {
            for s: Float in [1, -1] {
                let g = k.head.pt(V3(s * 7, 15, -10))
                let arm = Arm.grip(g, pole: k.chest.dir(V3(s, 0.1, -0.15)))
                if s > 0 { p.armL = arm } else { p.armR = arm }
            }
        }
        return p
    }
}

private func potJump(_ id: String, _ title: String, _ keys: [PotK], az: Float = 62, prim: [Mu] = [.quadricipiti], sec: [Mu] = [.glutei, .polpacci], rest: Float, frames: Int = 32,
                     rules: [Rule], covers: [String], note: String = "tecnica comune, fonte non letta", handsBehindHead: Bool = false, loop: Bool = true,
                     props: @escaping (Skel, Float) -> Props = { _, _ in Props() }) -> Move {
    Move(id: id, title: title, primary: prim, secondary: sec, cam: Cam(az: az, el: 8), rest: rest, frames: frames, loop: loop,
         pose: potPhases(keys, handsBehindHead: handsBehindHead), props: props, rules: rules, covers: covers, feetMove: true, note: note)
}

private func potLow(_ o: O) -> Float { min(potSole(o, 1), potSole(o, -1)) }
private func potHigh(_ o: O) -> Float { max(potSole(o, 1), potSole(o, -1)) }

/// Criteri comuni a un salto a piedi pari: caricamento, spinta, volo, atterraggio.
private func potJumpRules(load: Float, depth: ClosedRange<Float>, off: Float, fly: Float, air: ClosedRange<Float>, land: Float) -> [Rule] {
    [
        Rule("caricamento: coscia sotto l'orizzontale (gradi)", load, depth) { $0.thigh() },
        Rule("spinta: ginocchio disteso", off, 160...180) { $0.knee() },
        Rule("spinta: anca distesa", off, 160...180) { $0.hip() },
        Rule("volo: piedi staccati da terra (cm)", fly, air) { potLow($0) },
        Rule("atterraggio ammortizzato: ginocchio", land, 70...135) { $0.knee() },
        Rule("atterraggio: piedi a terra (cm)", land, -0.5...0.6) { potHigh($0) },
        Rule("ginocchia in linea con le punte", nil, 0...14) { $0.kneeTrack() },
        Rule("schiena neutra", nil, -10...8) { $0.spine }
    ]
}

private func potSquatJump(hands: (Float, Float, Float) = (22, 105, 6), h: Float = 24) -> [PotK] {
    func k(_ t: Float, _ y: Float, _ z: Float, _ p: Float, toe: Float = 0, lift: Float = 0, ease: PotEase = .both) -> PotK {
        potK(t, y: y, z: z, pitch: p, x: 13, toe: toe, lift: lift, arm: hands.0 + p, bend: hands.1, out: hands.2, ease: ease)
    }
    return [k(0, 92, 0, 3), k(0.26, 47, -15, 38, ease: .both), k(0.40, 101, 3, 5, toe: -38, ease: .accel),
            k(0.54, 97 + h, 3, 6, toe: -30, lift: h - 2, ease: .decel), k(0.68, 95, 3, 10, toe: -28, ease: .accel),
            k(0.80, 62, -11, 34, ease: .decel), k(1, 92, 0, 3)]
}

private func potenzaSalti() -> [Move] {
    var out: [Move] = []
    let sq = potSquatJump()
    out.append(potJump("jump_squat", "Squat con salto", sq, rest: 0.54, rules: potJumpRules(load: 0.26, depth: -14...14, off: 0.40, fly: 0.54, air: 8...45, land: 0.80), covers: ["jump_squat"]))
    out.append(potJump("jump_squat_hands_behind_head", "Squat con salto, mani dietro la testa", sq, az: 42, rest: 0.26,
        rules: potJumpRules(load: 0.26, depth: -14...14, off: 0.40, fly: 0.54, air: 8...45, land: 0.80) + [Rule("mani dietro la testa (cm dal cranio)", nil, 0...22) { length($0.s.L.grip - $0.s.head.pt(V3(0, 17, 0))) - 2 }],
        covers: ["fx_freehand_jump_squat"], handsBehindHead: true))

    // salto raccolto: ginocchia al petto in volo
    let tuck = [potK(0, arm: 3), potK(0.20, y: 70, z: -9, pitch: 28, x: 11, arm: -30, bend: 15),
                potK(0.36, y: 101, z: 3, pitch: 4, x: 11, toe: -38, arm: 35, bend: 30, ease: .accel),
                potK(0.54, y: 126, z: -6, pitch: 14, x: 11, fz: 20, toe: -12, lift: 80, arm: 70, bend: 45, ease: .decel),
                potK(0.70, y: 97, z: 3, pitch: 8, x: 11, toe: -30, arm: 40, bend: 30, ease: .accel),
                potK(0.82, y: 68, z: -9, pitch: 26, x: 11, arm: 30, bend: 20, ease: .decel), potK(1, arm: 3)]
    out.append(potJump("tuck_jump", "Salto con ginocchia al petto", tuck, rest: 0.54, rules: [
        Rule("caricamento leggero: ginocchio", 0.22, 95...140) { $0.knee() },
        Rule("spinta: ginocchio disteso", 0.36, 160...180) { $0.knee() },
        Rule("volo: piedi staccati da terra (cm)", 0.54, 35...100) { potLow($0) },
        Rule("ginocchia al petto: coscia almeno orizzontale (gradi)", 0.54, -6...60) { $0.thigh() },
        Rule("atterraggio ammortizzato", 0.82, 80...135) { $0.knee() },
        Rule("atterraggio: piedi a terra (cm)", 0.82, -0.5...0.6) { potHigh($0) },
        Rule("schiena neutra", nil, -10...8) { $0.spine }
    ], covers: ["tuck_jump", "fx_knee_tuck_jump"]))

    // affondo con salto: le gambe si scambiano in volo
    func lunge(_ t: Float, _ front: Float, ease: PotEase = .both) -> PotK {   // front = +1 sinistra avanti
        var k = PotK(t: t, root: V3(0, 54, 0), pitch: 6, ease: ease)
        let f = PotFootK(x: 11, z: 36), b = PotFootK(x: 11, z: -50, pitch: -58)
        k.l = front > 0 ? f : b; k.r = front > 0 ? b : f
        let hf = PotHand.fk(-30, 90, 8), hb = PotHand.fk(45, 80, 8)
        k.hl = front > 0 ? hf : hb; k.hr = front > 0 ? hb : hf
        return k
    }
    func flight(_ t: Float, ease: PotEase) -> PotK { potK(t, y: 115, pitch: 3, x: 10, toe: -35, lift: 18, arm: 10, bend: 85, ease: ease) }
    let lj = [lunge(0, 1), flight(0.25, ease: .decel), lunge(0.5, -1, ease: .accel), flight(0.75, ease: .decel), lunge(1, 1, ease: .accel)]
    out.append(potJump("jump_lunge", "Affondo con salto", lj, az: 68, rest: 0, frames: 30, rules: [
        Rule("affondo: ginocchio anteriore a circa 90", 0, 75...112) { $0.knee(1) },
        Rule("affondo: ginocchio posteriore vicino a terra (cm)", 0, 6...24) { $0.s.lR.kn.y },
        Rule("volo: entrambi i piedi staccati (cm)", 0.25, 10...45) { potLow($0) },
        Rule("gambe scambiate: destra avanti (cm)", 0.5, 50...110) { $0.s.lR.an.z - $0.s.lL.an.z },
        Rule("affondo opposto: ginocchio anteriore", 0.5, 75...112) { $0.knee(-1) },
        Rule("busto eretto", nil, 0...14) { $0.trunk },
        Rule("schiena neutra", nil, -10...8) { $0.spine }
    ], covers: ["jump_lunge", "fx_split_jump", "fx_scissors_jump"]))

    // salto sul box e discesa con un passo
    let bh: Float = 45, bz: Float = 58
    func onBox(_ t: Float, y: Float, pitch: Float, arm: Float, bend: Float = 20, z: Float = 58) -> PotK { potK(t, y: bh + y, z: z, pitch: pitch, x: 12, fz: bz, lift: bh, arm: arm, bend: bend) }
    var box: [PotK] = [potK(0, x: 12, arm: -10), potK(0.13, y: 69, z: -10, pitch: 36, x: 12, arm: -30, bend: 12),
                       potK(0.26, y: 101, z: 8, pitch: 12, x: 12, toe: -40, arm: 25, bend: 15, ease: .line),
                       potK(0.39, y: 132, z: 32, pitch: 20, x: 12, fz: 36, lift: 68, arm: 65, bend: 20, ease: .line),
                       onBox(0.50, y: 63, pitch: 34, arm: 55, bend: 25, z: 48), onBox(0.62, y: 92, pitch: 0, arm: 8, bend: 8)]
    box[4].ease = .line
    // discesa: prima un piede, poi l'altro
    var d1 = onBox(0.71, y: 72, pitch: 14, arm: 8, z: 50); d1.r = PotFootK(x: 12, z: 24, pitch: -10, lift: 34)
    var d2 = onBox(0.80, y: 50, pitch: 18, arm: 14, z: 34); d2.r = PotFootK(x: 12, z: 0, pitch: 0, lift: 0); d2.root.y = 84
    var d3 = potK(0.90, y: 88, z: 8, pitch: 8, x: 12, arm: 6); d3.l = PotFootK(x: 12, z: 24, pitch: 0, lift: 26)
    box += [d1, d2, d3, potK(1, x: 12, arm: -10)]
    out.append(potJump("box_jump", "Box jump", box, az: 72, rest: 0.50, frames: 40, rules: [
        Rule("caricamento: ginocchio", 0.13, 90...130) { $0.knee() },
        Rule("spinta: ginocchio disteso", 0.26, 155...180) { $0.knee() },
        Rule("volo: piedi più alti del box (cm sopra il piano)", 0.39, 8...45) { potLow($0) - bh },
        Rule("atterraggio sul box: piedi sul piano (cm)", 0.50, -0.5...0.6) { potHigh($0) - bh },
        Rule("atterraggio ammortizzato: ginocchio", 0.50, 75...135) { $0.knee() },
        Rule("in piedi sul box: ginocchio disteso", 0.62, 160...180) { $0.knee() },
        Rule("piedi al centro del box (cm dal centro)", 0.50, -8...8) { $0.s.lL.an.z + 5 - bz },
        Rule("discesa con un passo: un piede resta sul box (cm)", 0.71, -0.5...1) { potSole($0, 1) - bh },
        Rule("schiena neutra", nil, -10...8) { $0.spine }
    ], covers: ["box_jump", "fx_front_box_jump"], props: { _, _ in var q = Props(); q.step(0, bz + 6, w: 56, d: 46, h: bh); return q }))
    out.append(potJump("bench_jump", "Salto sulla panca", box, az: 68, rest: 0.50, frames: 40, rules: [
        Rule("caricamento: ginocchio", 0.13, 90...130) { $0.knee() },
        Rule("spinta: ginocchio disteso", 0.26, 155...180) { $0.knee() },
        Rule("atterraggio sulla panca: piedi sul piano (cm)", 0.50, -0.5...0.6) { potHigh($0) - bh },
        Rule("atterraggio ammortizzato: ginocchio", 0.50, 75...135) { $0.knee() },
        Rule("in piedi sulla panca: ginocchio disteso", 0.62, 160...180) { $0.knee() },
        Rule("schiena neutra", nil, -10...8) { $0.spine }
    ], covers: ["fx_bench_jump"], props: { _, _ in var q = Props(); q.bench(z0: bz - 8, z1: bz + 28, top: bh, half: 40); return q }))

    // salto in lungo da fermo, poi si torna camminando
    let lz: Float = 85
    var long = [potK(0, x: 12, arm: 15, bend: 10), potK(0.17, y: 63, z: -12, pitch: 46, x: 12, arm: -35, bend: 8),
                potK(0.31, y: 98, z: 37, pitch: 34, x: 12, toe: -45, arm: 15, bend: 12, ease: .line),
                potK(0.41, y: 112, z: 52, pitch: 14, x: 12, fz: 46, toe: -10, lift: 34, arm: 55, bend: 15, ease: .line),
                potK(0.50, y: 74, z: lz - 24, pitch: 20, x: 12, fz: lz + 10, toe: 14, lift: 3, arm: 60, bend: 15, ease: .line),
                potK(0.58, y: 54, z: lz - 14, pitch: 42, x: 12, fz: lz, arm: 45, bend: 15, ease: .decel),
                potK(0.70, y: 92, z: lz, x: 12, fz: lz, arm: 3)]
    var w1 = potK(0.75, y: 86, z: lz - 14, x: 12, fz: lz, arm: 3); w1.r = PotFootK(x: 12, z: lz - 28, pitch: -10, lift: 9)
    var w2 = potK(0.81, y: 84, z: lz - 36, x: 12, fz: lz, arm: 3); w2.r = PotFootK(x: 12, z: 26)
    var w3 = potK(0.86, y: 86, z: 26, x: 12, fz: 26, arm: 3); w3.l = PotFootK(x: 12, z: 36, pitch: -10, lift: 12)
    var w4 = potK(0.93, y: 87, z: 12, x: 12, fz: 0, arm: 3); w4.r = PotFootK(x: 12, z: 26)
    long += [w1, w2, w3, w4, potK(1, x: 12, arm: 15, bend: 10)]
    out.append(potJump("standing_long_jump", "Salto in lungo da fermo", long, az: 75, rest: 0.41, frames: 40, rules: [
        Rule("caricamento: ginocchio", 0.17, 80...120) { $0.knee() },
        Rule("caricamento: braccia indietro (cm dietro la spalla)", 0.17, 10...70) { $0.s.L.sh.z - $0.s.L.grip.z },
        Rule("spinta in avanti: busto inclinato", 0.31, 22...48) { $0.trunk },
        Rule("spinta: ginocchio disteso", 0.31, 155...180) { $0.knee() },
        Rule("volo: piedi staccati (cm)", 0.41, 12...60) { potLow($0) },
        Rule("lunghezza del salto (cm)", 0.58, 70...130) { $0.s.lL.an.z },
        Rule("atterraggio a piedi pari, ammortizzato: ginocchio", 0.58, 65...120) { $0.knee() },
        Rule("atterraggio: piedi a terra (cm)", 0.58, -0.5...0.6) { potHigh($0) },
        Rule("schiena neutra", nil, -10...8) { $0.spine }
    ], covers: ["fx_standing_long_jump"]))

    // balzi laterali: da una gamba all'altra
    func land(_ t: Float, _ side: Float, ease: PotEase = .both) -> PotK {   // side = +1 sulla gamba sinistra
        var k = PotK(t: t, root: V3(side * 40, 66, -10), pitch: 30, ease: ease)
        let stand = PotFootK(x: side * 46, z: 0)
        if side > 0 { k.l = stand; k.r = PotFootK(x: -26, z: -26, pitch: -45, lift: 14) }
        else { k.r = PotFootK(x: -side * 46, z: 0); k.r.x = 46; k.l = PotFootK(x: -26, z: -26, pitch: -45, lift: 14) }
        let f = PotHand.fk(40, 60, 6), b = PotHand.fk(-25, 40, 14)
        k.hl = side > 0 ? b : f; k.hr = side > 0 ? f : b
        return k
    }
    func over(_ t: Float, ease: PotEase) -> PotK {
        var k = potK(t, y: 98, z: -4, pitch: 14, arm: 15, bend: 50, ease: ease)
        k.l = PotFootK(x: 16, z: -6, pitch: -25, lift: 18); k.r = PotFootK(x: 16, z: -6, pitch: -25, lift: 18); return k
    }
    var lat = [land(0, 1), over(0.25, ease: .decel), land(0.5, -1, ease: .accel), over(0.75, ease: .decel), land(1, 1, ease: .accel)]
    lat[4] = land(1, 1, ease: .accel)
    out.append(potJump("lateral_bound", "Balzo laterale", lat, az: 20, sec: [.glutei, .femorali, .polpacci], rest: 0, frames: 30, rules: [
        Rule("appoggio su una gamba: piede a terra (cm)", 0, -0.5...0.6) { potSole($0, 1) },
        Rule("appoggio su una gamba: altro piede sollevato (cm)", 0, 4...40) { potSole($0, -1) },
        Rule("ginocchio d'appoggio piegato", 0, 80...135) { $0.knee(1) },
        Rule("volo (cm)", 0.25, 8...40) { potLow($0) },
        Rule("spostamento laterale ampio (cm)", 0.5, 60...110) { -2 * $0.s.pelvis.o.x },
        Rule("atterraggio sull'altra gamba (cm)", 0.5, -0.5...0.6) { potSole($0, -1) },
        Rule("atterraggio: ginocchio ammortizza", 0.5, 80...135) { $0.knee(-1) },
        Rule("dopo l'atterraggio il piede libero non tocca terra (cm)", 0.5, 4...40) { potSole($0, 1) },
        Rule("piede libero portato dietro (cm)", 0.5, 4...60) { $0.s.lR.an.z - $0.s.lL.an.z },
        Rule("schiena neutra", nil, -10...8) { $0.spine }
    ], covers: ["fx_lateral_bound", "skater_jump"]))
    return out
}

// MARK: - corda, jumping jack, andature sul posto, ellittica

private func potRope(_ id: String, _ title: String, double: Bool, covers: [String]) -> Move {
    let height: Float = double ? 15 : 8
    let t0: Float = double ? 0.15 : 0.25, t1: Float = 1 - t0
    func hop(_ t: Float) -> Float { t > t0 && t < t1 ? sin(.pi * (t - t0) / (t1 - t0)) : 0 }
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let h = height * hop(t)
        let dip: Float = hop(t) > 0 ? 0 : 3 * sin(.pi * potFrac(t + 1 - t1) / (2 * t0))
        let toe: Float = double ? -18 : -16
        let (z, y) = potPlant(0, toe)
        p.root = V3(0, Dim.hipY - 0.8 + (y - Dim.ankleY) + h - dip, z); p.pitch = 2; p.neck = V3(-1, 0, 0)
        p.legs { s in .ik(V3(s * 9, y + h, z), pole: V3(s * 0.08, 0, 1), toe: potToe(toe)) }
        // gomiti vicini ai fianchi, avambracci aperti: girano solo i polsi
        p.arms { s in .fk(dirS(-4, out: 10, side: s), dirS(62, out: 42, side: s)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    // fase della corda: passa sotto i piedi quando sono in aria (due volte nel double under), davanti → sotto → dietro
    func phase(_ t: Float) -> Float {
        if !double { return 2 * .pi * (t - 0.5) + .pi }
        let a: Float = 0.36, b: Float = 0.64
        if t >= a, t <= b { return .pi + 2 * .pi * (t - a) / (b - a) }
        let u = t > b ? (t - b) / (1 - b + a) : (t + 1 - b) / (1 - b + a)
        return 3 * .pi + 2 * .pi * u
    }
    func rope(_ k: Skel, _ t: Float) -> [V3] {
        let a = phase(t), hl = k.L.grip, hr = k.R.grip, mid = (hl + hr) / 2
        let head = k.head.pt(V3(0, 27, 0)).y
        // raggio: in alto sfiora sopra la testa, in basso sfiora il pavimento
        let up = head + 8 - mid.y, down = mid.y - 1.2
        let c = cos(a), R = c >= 0 ? lerp(62, up, c * c) : lerp(62, down, c * c)
        let dir = V3(0, c, sin(a))
        return (0...24).map { i in
            let u = Float(i) / 24, w = pow(sin(.pi * u), 0.45)
            var q = lerp(hl, hr, u) + dir * (R * w)
            q.x += (u < 0.5 ? 1 : -1) * 6 * sin(.pi * u)
            return q
        }
    }
    return Move(id: id, title: title, primary: [.polpacci], secondary: [.quadricipiti], cam: Cam(az: 52, el: 9), rest: 0.5, frames: 30, loop: true,
        pose: pose,
        props: { k, t in
            var q = Props()
            let r = rope(k, t)
            for i in 0..<24 { q.cable(r[i], r[i + 1]) }
            for (g, e) in [(k.L.grip, r[0]), (k.R.grip, r[24])] { q.cap(g - (e - g) * 0.01 - V3(0, 0, 5), g + V3(0, 0, 5), 1.5) }
            return q
        },
        rules: [
            Rule("salto basso: altezza dei piedi nel punto più alto (cm)", 0.5, double ? 9...24 : 4...14) { potLow($0) },
            Rule("si salta sugli avampiedi: tallone sollevato (cm)", 0, 2...9) { $0.s.lL.foot.pt(V3(0, -6, -Dim.ankleY)).y },
            Rule("corda sotto i piedi mentre sono in aria (cm liberi)", double ? 0.36 : 0.5, 1...30) { o in potLow(o) - rope(o.s, o.t)[12].y },
            Rule("gomiti vicini ai fianchi (cm dal fianco)", nil, 0...12) { abs($0.s.L.el.x) - 15 },
            Rule("ginocchia morbide", nil, 145...178) { $0.knee() },
            Rule("busto eretto", nil, 0...8) { $0.trunk },
            Rule("schiena neutra", nil, -10...8) { $0.spine }
        ],
        covers: covers, feetMove: true, note: "piccoli balzi sugli avampiedi, girano i polsi (istruzioni del catalogo); fonte non letta")
}

private func potJack() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let s01 = (1 - cos(2 * .pi * t)) / 2, h = 7 * pow(sin(2 * .pi * t), 2)
        let x = lerp(9, 37, s01), toe: Float = -12
        let (z, y) = potPlant(0, toe)
        let reach: Float = 83.9
        let top = y + (reach * reach - pow(x - Dim.hipX, 2)).squareRoot()
        p.root = V3(0, min(top, y + 83.6 - 2 * pow(cos(2 * .pi * t), 8)) + h, 0)
        p.legs { s in .ik(V3(s * x, y + h, z), pole: V3(s * 0.18, 0, 1), toe: V3(s * 0.18, sin(rad(toe)), cos(rad(toe)))) }
        let a = lerp(7, 183, s01)
        p.arms { s in .fk(dirS(0, out: a, side: s), dirS(3, out: a + 3 * s01, side: s)) }
        return p
    }
    return Move(id: "jumping_jack", title: "Jumping jack", primary: [.quadricipiti], secondary: [.spalle, .polpacci], cam: Cam(az: 20, el: 7), rest: 0.5, frames: 30, loop: true,
        pose: pose, rules: [
            Rule("piedi uniti in partenza (cm fra le caviglie)", 0, 14...22) { $0.s.lL.an.x - $0.s.lR.an.x },
            Rule("piedi più larghi delle spalle (cm)", 0.5, 62...90) { $0.s.lL.an.x - $0.s.lR.an.x },
            Rule("braccia lungo i fianchi in partenza", 0, 0...14) { $0.armLift() },
            Rule("braccia sopra la testa (cm delle mani sopra il capo)", 0.5, 5...35) { $0.s.L.grip.y - $0.s.head.pt(V3(0, 26, 0)).y },
            Rule("braccia distese", nil, 165...180) { $0.elbow() },
            Rule("passaggio in volo (cm)", 0.25, 2...16) { potLow($0) },
            Rule("atterraggio a terra (cm)", 0.5, -0.5...0.6) { potHigh($0) },
            Rule("ginocchia morbide", nil, 140...176) { $0.knee() },
            Rule("busto eretto", nil, 0...6) { $0.trunk }
        ],
        covers: ["fx_jumping_jacks"], feetMove: true, note: "tecnica comune, fonte non letta")
}

/// Andature sul posto: `high` = ginocchia alte (skip), altrimenti talloni ai glutei.
private func potInPlace(_ id: String, _ title: String, high: Bool, covers: [String]) -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let hop = 3 * pow(sin(2 * .pi * t), 2)
        p.pitch = high ? 2 : 7; p.neck = V3(-p.pitch * 0.6, 0, 0)
        let (z, y) = potPlant(0, -14)
        p.root = V3(0, y + 83.6 + hop, -1)
        let root = p.root
        p.legs { s in
            let w = s * sin(2 * .pi * t), l = pow(max(0, w), 0.8)
            let th: Float = (high ? 90 : 4) * l, sh: Float = th - (high ? 98 : 148) * l
            // gamba libera: coscia e stinco con angoli propri; a terra sull'avampiede
            let kn = V3(s * 10, 0, 0) + V3(0, -cos(rad(th)), sin(rad(th))) * Dim.th
            let an = root + kn + V3(0, -cos(rad(sh)), sin(rad(sh))) * Dim.sh
            let ground = V3(s * 10, y + max(0, hop - 0.6), z)
            let a = l < 0.02 ? ground : lerp(ground, V3(s * 10, an.y, an.z), smooth01(l * 1.4))
            let toe = lerp(-14, high ? -12 : -75, l)
            return .ik(a, pole: V3(s * 0.05, 0, 1), toe: potToe(toe))
        }
        p.arms { s in
            let a = -5 - s * 38 * sin(2 * .pi * t)
            return .fk(dirS(a, out: 9, side: s), dirS(a + 88, out: 2, side: s))
        }
        return p
    }
    return Move(id: id, title: title, primary: high ? [.quadricipiti] : [.femorali], secondary: [.glutei, .polpacci], cam: Cam(az: 68, el: 8), rest: 0.25, frames: 24, loop: true,
        pose: pose, rules: [
            high ? Rule("ginocchio all'altezza dell'anca (coscia, gradi)", 0.25, -10...8) { $0.thigh(1) } : Rule("tallone verso il gluteo (cm)", 0.25, 0...24) { length($0.s.lL.an - $0.s.pelvis.pt(V3(9, -3, -9))) },
            high ? Rule("stinco quasi verticale in alto", 0.25, 0...20) { $0.shin(1) } : Rule("la coscia resta quasi verticale", 0.25, -90 ... -65) { $0.thigh(1) },
            Rule("appoggio sull'avampiede (cm del tallone)", 0.25, 2...10) { $0.s.lR.foot.pt(V3(0, -6, -Dim.ankleY)).y },
            Rule("braccio opposto alla gamba (cm)", 0.25, 15...70) { $0.s.R.grip.z - $0.s.L.grip.z },
            Rule("gomiti a circa 90 gradi", nil, 80...105) { $0.elbow() },
            Rule("busto eretto", nil, 0...10) { $0.trunk },
            Rule("schiena neutra", nil, -10...8) { $0.spine }
        ],
        covers: covers, feetMove: true, note: "tecnica comune, fonte non letta")
}

private func potElliptical() -> Move {
    let A: Float = 24, B: Float = 8, base: Float = 26
    func foot(_ t: Float, _ s: Float) -> V3 {
        let a = 2 * .pi * t + (s > 0 ? 0 : .pi)
        return V3(s * 11, base + B * sin(a), -A * cos(a))       // in alto il piede va avanti
    }
    func pitch(_ t: Float, _ s: Float) -> Float { let a = 2 * .pi * t + (s > 0 ? 0 : .pi); return -5 - 7 * cos(a - 0.6) }
    func hand(_ t: Float, _ s: Float) -> V3 {
        let a = 2 * .pi * t + (s > 0 ? 0 : .pi)
        return V3(s * 24, 122, 32 + 13 * cos(a))               // avanti quando il piede dello stesso lato è indietro
    }
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.pitch = 5; p.neck = V3(-3, 0, 0)
        var y: Float = 200
        for s: Float in [1, -1] { let f = foot(t, s); y = min(y, f.y + Dim.ankleY + (83.8 * 83.8 - f.z * f.z - 4).squareRoot()) }
        p.root = V3(0, y, 0)
        p.legs { s in let f = foot(t, s); return .ik(f + V3(0, Dim.ankleY, 0), pole: V3(s * 0.05, 0, 1), toe: potToe(pitch(t, s))) }
        p.arms { s in .grip(hand(t, s), pole: V3(s * 0.45, -0.7, -0.5)) }
        p.grips { _ in V3(0, 1, 0) }
        return p
    }
    return Move(id: "elliptical", title: "Ellittica", primary: [.quadricipiti], secondary: [.glutei, .femorali, .polpacci], cam: Cam(az: 74, el: 9), rest: 0.25, frames: 30, loop: true,
        pose: pose,
        props: { _, t in
            var q = Props()
            let frame = q.label(), fly = V3(0, 30, 62)
            q.cap(V3(0, 5, -45), V3(0, 5, 70), 3, label: frame)
            q.torus(fly, axis: V3(1, 0, 0), 22, 2.4)
            q.cap(V3(0, 5, 62), fly, 3, label: frame)
            q.cap(fly, V3(0, 130, 54), 3, label: frame)
            for s: Float in [-1, 1] {
                let f = foot(t, s), c = potToe(pitch(t, s)), up = V3(0, c.z, -c.y)
                let mid = f + c * 6 - up * 1.6
                q.box(mid, V3(5.5, 1.3, 15), M3(columns: (V3(1, 0, 0), up, c)), round: 1)
                q.cap(V3(s * 13, mid.y - 2, mid.z + 12), V3(s * 13, fly.y + B * s * 0, fly.z), 1.4)
                let h = hand(t, s), pivot = V3(s * 24, 70, 52)
                q.cap(pivot, h, 1.8)
                q.cap(h, h + V3(0, 9, -1), 1.7)
                q.cap(pivot, V3(s * 13, mid.y - 2, mid.z + 12), 1.3)
            }
            return q
        },
        rules: [
            Rule("piede sempre sul pedale (cm)", nil, -0.2...0.2) { o in length(o.s.lL.an - foot(o.t, 1) - V3(0, Dim.ankleY, 0)) },
            Rule("ginocchio mai bloccato", nil, 80...172) { $0.knee() },
            Rule("mani sulle maniglie (cm)", nil, -0.2...0.5) { o in length(o.s.L.grip - hand(o.t, 1)) },
            Rule("braccio opposto alla gamba: piede sinistro dietro, mano sinistra avanti (cm)", 0, 15...40) { $0.s.L.grip.z - $0.s.R.grip.z },
            Rule("busto eretto", nil, 0...10) { $0.trunk },
            Rule("schiena neutra", nil, -8...8) { $0.spine }
        ],
        covers: ["elliptical"], feetMove: true, note: "tecnica comune, fonte non letta")
}

private func potenzaRitmo() -> [Move] {
    [
        potRope("jump_rope", "Salto con la corda", double: false, covers: ["jump_rope"]),
        potRope("double_under", "Double under", double: true, covers: ["double_under"]),
        potJack(),
        potInPlace("butt_kicks", "Talloni ai glutei", high: false, covers: ["butt_kicks"]),
        potInPlace("high_knees_skip", "Skip", high: true, covers: ["fx_fast_skipping"]),
        potElliptical()
    ]
}

// MARK: - sollevamenti olimpici (chiavi in sequenza, attrezzo ricalcolato sul corpo)

private enum PotBar {
    case pull(Float)      // braccia tese, sfiorando il corpo; + cm = tirata coi gomiti
    case rack             // appoggiata sulla parte alta del petto e sulle spalle
    case turn(Float)      // rotazione dei gomiti sotto il peso: 0 = tirata, 1 = incastro
    case over             // sopra la testa a braccia distese, sul mesopiede
}
private struct PotL {
    var t: Float, knee: Float = 176, pitch: Float = 0, bar: PotBar
    var toe: Float = 0, shrug: Float = 0, neck: Float? = nil
    var y: Float? = nil                                   // altezza del bacino imposta (affondo)
    var zL: Float = 0, zR: Float = 0, toeL: Float? = nil, toeR: Float? = nil, liftL: Float = 0, liftR: Float = 0
    var over: Float = 4.5                                 // dove cade il baricentro (cm dalla caviglia)
    var z: Float? = nil
}
private struct PotLift { var gx: Float = 23, half: Float = 11, out: Float = 12, plate: Float = 22.5, kg: Float = 60 }

private let potBody: Set<Int32> = [G.torso, G.head, G.tL, G.tR, G.sL, G.sR]

/// Il punto più avanti in cui l'asta, a quell'altezza, tocca il corpo.
private func potFront(_ b: Build, _ y: Float, span: Float, from: Float = 55, min lo: Float) -> Float {
    var z = from
    while z > lo {
        var d: Float = 1e4
        for i in -10...10 { d = min(d, bodyDist(b, V3(Float(i) / 10 * span, y, z), groups: potBody)) }
        d -= 1.35
        if d < 0.06 { return z }
        z -= max(0.05, d * 0.85)
    }
    return lo
}
private func potBarAt(_ spec: PotBar, _ k: Skel, _ b: Build, _ c: PotLift) -> V3 {
    let reach = Dim.ua + Dim.fa + Dim.grip - 0.08, sh = k.L.sh, dx = c.gx - sh.x
    switch spec {
    case .pull(let up):
        var z: Float = 6, y: Float = 0
        for _ in 0..<5 {
            y = sh.y - max(0, reach * reach - dx * dx - (z - sh.z) * (z - sh.z)).squareRoot() + up
            z = potFront(b, y, span: c.gx + 12, min: 3.5)
        }
        return V3(0, up == 0 ? sh.y - max(0, reach * reach - dx * dx - (z - sh.z) * (z - sh.z)).squareRoot() : y, z)
    case .rack:
        var p = k.chest.pt(V3(0, 22, 22))
        let n = k.chest.r.columns.2
        for _ in 0..<80 {
            var d: Float = 1e4
            for i in -10...10 { d = min(d, bodyDist(b, p + V3(Float(i) * 3.4, 0, 0), groups: [G.torso, G.head])) }
            d -= 1.35; if d < 0.06 { break }; p -= n * max(0.05, d * 0.85)
        }
        return V3(0, p.y, p.z)
    case .turn(let f):
        return lerp(potBarAt(.pull(10), k, b, c), potBarAt(.rack, k, b, c), f)
    case .over:
        let z: Float = 4.0, dz = z - sh.z
        return V3(0, sh.y + max(0, reach * reach - dx * dx - dz * dz).squareRoot(), z)
    }
}

/// Restituisce la posa sull'istante t e la funzione che porta l'istante di una chiave sull'istante t.
private func potLiftPose(_ keys: [PotL], _ c: PotLift) -> ((Float) -> Pose, (Float) -> Float) {
    func rackW(_ s: PotBar) -> Float { if case .rack = s { return 1 }; if case .turn(let f) = s { return f }; return 0 }
    // dove sta il gomito rispetto alla spalla (cm, coordinate del torace): si interpola questo punto
    func pole(_ s: PotBar, _ side: Float) -> V3 {
        switch s {
        case .pull(let up): return V3(side * 25, -18, up > 8 ? -3 : -10)
        case .rack: return V3(-side * 2, -12, 27)
        case .turn: return V3(side * 20, -20, -2)
        case .over: return c.gx > 34 ? V3(side * 20, 20, -9) : V3(side * 9, 27, 4)
        }
    }
    func body(_ a: PotL, _ b: PotL, _ u: Float) -> Pose {
        var p = Pose()
        let w = lerp(rackW(a.bar), rackW(b.bar), u)
        p.pitch = lerp(a.pitch, b.pitch, u); p.lum = V3(-2, 0, 0)
        func neck(_ k: PotL) -> Float { k.neck ?? -k.pitch * 0.35 }
        p.neck = V3(lerp(neck(a), neck(b), u), 0, 0)
        p.shrug = lerp(a.shrug, b.shrug, u) + w * 1.5; p.protract = 2.5 * w
        let k = sin(rad(c.out)), co = cos(rad(c.out))
        p.legs { s in
            let ta = (s > 0 ? a.toeL : a.toeR) ?? a.toe, tb = (s > 0 ? b.toeL : b.toeR) ?? b.toe
            let pa = potPlant(s > 0 ? a.zL : a.zR, ta), pb = potPlant(s > 0 ? b.zL : b.zR, tb)
            let t = lerp(ta, tb, u)
            var an = V3(s * c.half, lerp(pa.1 + (s > 0 ? a.liftL : a.liftR), pb.1 + (s > 0 ? b.liftL : b.liftR), u), lerp(pa.0, pb.0, u))
            an.y = max(an.y, max(Dim.ankleY * cos(rad(t)) + 6 * sin(rad(t)), Dim.ankleY * cos(rad(t)) - 17 * sin(rad(t))))
            return .ik(an, pole: V3(s * k, 0, co), toe: V3(s * k * cos(rad(t)), sin(rad(t)), co * cos(rad(t))))
        }
        p.root = V3(0, 70, lerp(a.z ?? 0, b.z ?? 0, u))
        if let ya = a.y, let yb = b.y { p.root.y = lerp(ya, yb, u) }
        else {
            // fra due chiavi si interpola l'angolo del ginocchio (o l'altezza, se una chiave la impone)
            if a.y == nil, b.y == nil { p.kneeAngle(lerp(a.knee, b.knee, u)) }
            else {
                var q = p
                q.kneeAngle(a.knee); let ya = a.y ?? q.root.y
                q.kneeAngle(b.knee); let yb = b.y ?? q.root.y
                p.root.y = lerp(ya, yb, u)
            }
        }
        return p
    }
    func arms(_ p: inout Pose, _ a: PotL, _ b: PotL, _ u: Float) {
        // due passate: l'altezza delle spalle dipende da dove stanno le braccia
        place(&p, a, b, u); place(&p, a, b, u); place(&p, a, b, u)
    }
    func place(_ p: inout Pose, _ a: PotL, _ b: PotL, _ u: Float) {
        let k = solve(p); var bb = Build(); bb.body(k)
        let pa = potBarAt(a.bar, k, bb, c), pb = potBarAt(b.bar, k, bb, c)
        var g = lerp(pa, pb, u)
        var turning = false; if case .turn = a.bar { turning = true }; if case .turn = b.bar { turning = true }
        if (u > 0 && u < 1) || turning { g.z = max(g.z, potFront(bb, g.y, span: c.gx + 12, min: min(pa.z, pb.z))) }
        let w = lerp(rackW(a.bar), rackW(b.bar), u)
        for s: Float in [1, -1] {
            let pl = k.chest.dir(normalize(lerp(pole(a.bar, s), pole(b.bar, s), u)))
            let grip = g + V3(s * c.gx, 0, 0)
            var arm = Arm.grip(grip, pole: pl)
            if w > 0.01 {
                var q = p; if s > 0 { q.armL = arm } else { q.armR = arm }
                let f = solve(q).arm(s)
                let hand = slerpDir(f.wr - f.el, k.chest.dir(V3(-s * 0.25, -0.1, -1)), w)
                arm = .palm(grip - hand * Dim.grip, pole: pl, hand: hand)
            }
            if s > 0 { p.armL = arm } else { p.armR = arm }
        }
        p.grips { _ in V3(1, 0, 0) }
    }
    // posizione del bacino avanti/indietro in ogni chiave: baricentro (corpo e peso) sopra il mesopiede
    var ready = keys
    for i in ready.indices where ready[i].z == nil {
        var key = ready[i]; key.z = 0
        for _ in 0..<12 {
            var p = body(key, key, 0); arms(&p, key, key, 0)
            let s = solve(p), o = O(s: s, b: Build(), p: Props(), t: 0)
            key.z! += (key.over - o.com(c.kg, o.gripC).z) * 0.85
        }
        ready[i] = key
    }
    let done = ready
    let raw: (Float) -> Pose = { t in
        var i = 0
        while i < done.count - 2, done[i + 1].t <= t { i += 1 }
        let a = done[i], b = done[i + 1], u = max(0, min(1, (t - a.t) / (b.t - a.t)))
        var p = body(a, b, u); arms(&p, a, b, u)
        return p
    }
    return potWarp(raw)
}

/// Il tempo si distribuisce secondo quanto si muove il corpo: le fasi rapide hanno più fotogrammi,
/// così fra un fotogramma e l'altro nessun arto salta. `floor` dà peso anche alle soste.
private func potWarp(_ raw: @escaping (Float) -> Pose, floor: Float = 6, hold: @escaping (Float) -> Float = { _ in 0 }) -> ((Float) -> Pose, (Float) -> Float) {
    // il tempo si distribuisce secondo quanto si muove il corpo: le fasi rapide (incastro) hanno più fotogrammi,
    // così fra un fotogramma e l'altro nessun arto salta
    let n = 360
    var sum: [Float] = [0], last = solve(raw(0))
    for i in 1...n {
        let now = solve(raw(Float(i) / Float(n)))
        var need: Float = 0
        for (a, b) in [(last.L, now.L), (last.R, now.R)] {
            need = max(need, angle(a.up.r.columns.2, b.up.r.columns.2) / 21.5, length(a.el - b.el) / 17, length(a.grip - b.grip) / 17)
        }
        need = max(need, length(last.lL.kn - now.lL.kn) / 17, length(last.lR.kn - now.lR.kn) / 17, length(last.head.o - now.head.o) / 17)
        sum.append(sum[i - 1] + need + (floor + hold(Float(i) / Float(n))) / Float(n))
        last = now
    }
    let total = sum[n]
    let time: (Float) -> Float = { u in
        let x = max(0, min(1, u)) * Float(n), i = min(n - 1, Int(x))
        return lerp(sum[i], sum[i + 1], x - Float(i)) / total
    }
    let pose: (Float) -> Pose = { t in
        let want = max(0, min(1, t)) * total
        var lo = 0, hi = n
        while hi - lo > 1 { let m = (lo + hi) / 2; if sum[m] <= want { lo = m } else { hi = m } }
        return raw((Float(lo) + max(0, min(1, (want - sum[lo]) / max(1e-6, sum[hi] - sum[lo])))) / Float(n))
    }
    return (pose, time)
}

private func potStart(_ c: PotLift, knee: Float) -> PotL {
    var pitch: Float = 55, z: Float = -28
    for _ in 0..<30 {
        var p = Pose(); potFeet(&p, half: c.half, out: c.out)
        p.pitch = pitch; p.lum = V3(-2, 0, 0); p.neck = V3(-pitch * 0.35, 0, 0); p.root = V3(0, 60, z); p.kneeAngle(knee)
        let k = solve(p); var b = Build(); b.body(k)
        let g = potBarAt(.pull(0), k, b, c)
        pitch = max(10, min(92, pitch + (g.y - 22.5) * 0.35)); z += (g.z + 3 - k.L.sh.z) * 0.5
    }
    return PotL(t: 0, knee: knee, pitch: pitch, bar: .pull(0), z: z)
}

private func potLift(_ id: String, _ title: String, _ keys: [PotL], _ c: PotLift, az: Float = 70, prim: [Mu], sec: [Mu], rest: Float, frames: Int = 40,
                     rules: [Rule], covers: [String], note: String, feetMove: Bool = true, oneWay: Bool = true) -> Move {
    var all = rules + [
        Rule("schiena neutra", nil, -12...8) { $0.spine },
        Rule("asta mai dentro il corpo (cm liberi)", nil, -0.6...200) { o in
            var d: Float = 1e4
            for i in -10...10 { d = min(d, o.gap(o.gripC + V3(Float(i) / 10 * (c.gx + 12), 0, 0), 1.35, [G.torso, G.head, G.tL, G.tR, G.sL, G.sR])) }
            return d
        }
    ]
    all.append(Rule("ginocchia mai oltre il limite", nil, 40...180) { $0.knee() })
    let (pose, time) = potLiftPose(keys, c)
    all = all.map { r in var q = r; if let t = q.t, t > 0, t < 1 { q.t = time(t) }; return q }
    var move = Move(id: id, title: title, primary: prim, secondary: sec, cam: Cam(az: az, el: 8), // `rest` indica un fotogramma del filmato, che parte e arriva rallentando: si converte dall'istante t
        rest: rest < 1 ? min(1, acos(1 - 2 * time(rest)) / .pi + 0.02) : 1, frames: frames,
        pose: pose,
        props: { k, _ in var q = Props(); q.barbell((k.L.grip + k.R.grip) / 2, half: 80, plate: c.plate, collar: 65.5); return q },
        rules: all, covers: covers, load: c.kg, feetMove: feetMove, note: note)
    move.oneWay = oneWay
    return move
}

private func potOnFloor() -> Rule { Rule("in partenza: asta a terra (cm da terra al centro)", 0, 21...24) { $0.gripC.y } }
private func potExtension(_ t: Float) -> [Rule] {
    [
        Rule("estensione completa: ginocchio", t, 165...180) { $0.knee() },
        Rule("estensione completa: anca", t, 168...182) { $0.hip() },
        Rule("estensione completa: talloni sollevati (cm)", t, 4...16) { $0.s.lL.foot.pt(V3(0, -6, -Dim.ankleY)).y }
    ]
}
private func potNear(_ t: Float, _ name: String) -> Rule { Rule(name, t, 3...30) { $0.gripC.z } }
/// Incastro sulle spalle: gomiti avanti e alti, asta appoggiata in alto sul petto.
private func potRackRules(_ t: Float) -> [Rule] {
    [
        Rule("incastro: gomiti avanti alla spalla (cm)", t, 14...30) { $0.s.L.el.z - $0.s.L.sh.z },
        Rule("incastro: braccio dal fianco (gomiti alti)", t, 45...120) { $0.armLift() },
        Rule("incastro: asta sulla parte alta del petto (quota sul torace)", t, 17...27) { $0.onChest($0.gripC).y }
    ]
}
private func potOverRules(_ t: Float) -> [Rule] {
    [
        Rule("sopra la testa: braccia distese", t, 168...180) { $0.elbow() },
        Rule("sopra la testa: asta sul mesopiede (cm dalla caviglia)", t, 0...9) { $0.gripC.z },
        Rule("sopra la testa: asta oltre il capo (cm)", t, 6...60) { $0.gripC.y - $0.s.head.pt(V3(0, 26, 0)).y }
    ]
}

private func potenzaOlimpici() -> [Move] {
    var out: [Move] = []
    let note = "sequenza e posizioni della tecnica olimpica comune; fonte non letta"
    let clean = PotLift(gx: 26), snatch = PotLift(gx: 41)

    // tirate: da terra all'estensione completa con scrollata e gomiti alti
    func pull(_ c: PotLift, _ id: String, _ title: String, knee: Float, up: Float, covers: [String]) -> Move {
        let s = potStart(c, knee: knee)
        let keys = [s,
                    PotL(t: 0.34, knee: 143, pitch: s.pitch - 3, bar: .pull(0)),
                    PotL(t: 0.58, knee: 140, pitch: 22, bar: .pull(0)),
                    PotL(t: 0.80, knee: 176, pitch: -5, bar: .pull(0), toe: -30, shrug: 5, over: 7),
                    PotL(t: 1, knee: 176, pitch: -5, bar: .pull(up), toe: -30, shrug: 5.5, over: 7)]
        return potLift(id, title, keys, c, az: 66, prim: [.quadricipiti], sec: [.glutei, .schiena, .spalle], rest: 1,
            rules: [potOnFloor(), Rule("braccia tese fino all'estensione", 0.58, 168...180) { $0.elbow() },
                    Rule("gomiti alti e in fuori alla fine", 1, 40...110) { $0.armLift() },
                    Rule("asta che sale vicino al corpo (cm dalla caviglia)", nil, 3...22) { $0.gripC.z }] + potExtension(1),
            covers: covers, note: note)
    }
    out.append(pull(clean, "clean_pull", "Tirata da clean", knee: 80, up: 16, covers: ["fx_clean_pull"]))
    out.append(pull(snatch, "snatch_pull", "Tirata da strappo", knee: 75, up: 16, covers: ["fx_snatch_pull"]))

    // scrollate: braccia tese, spinta di anche e ginocchia e spalle verso le orecchie
    func shrug(_ c: PotLift, _ id: String, _ title: String, covers: [String]) -> Move {
        let keys = [PotL(t: 0, knee: 148, pitch: 27, bar: .pull(0)), PotL(t: 0.6, knee: 176, pitch: -3, bar: .pull(0), toe: -22, shrug: 1, over: 6), PotL(t: 1, knee: 176, pitch: -3, bar: .pull(0), toe: -22, shrug: 7, over: 6)]
        return potLift(id, title, keys, c, az: 62, prim: [.schiena], sec: [.spalle, .glutei], rest: 1, frames: 32,
            rules: [Rule("braccia tese", nil, 168...180) { $0.elbow() }, Rule("spalle verso le orecchie (cm)", 1, 5...9) { $0.s.L.sh.y - $0.s.chest.pt(V3(0, 20.5, 0)).y },
                    Rule("asta che sfiora il corpo (cm dalla caviglia)", nil, 3...18) { $0.gripC.z }, Rule("partenza a metà coscia (cm sopra il ginocchio)", 0, 4...30) { $0.gripC.y - $0.s.lL.kn.y }] + potExtension(1),
            covers: covers, note: note, oneWay: false)
    }
    out.append(shrug(clean, "clean_shrug", "Scrollata da clean", covers: ["fx_clean_shrug"]))
    out.append(shrug(snatch, "snatch_shrug", "Scrollata da strappo", covers: ["fx_snatch_shrug"]))

    // girate: power (quarto di squat), completa (accosciata) e dalla posizione appesa
    func cleanKeys(deep: Bool, hang: Bool) -> [PotL] {
        var k: [PotL] = []
        if hang {
            k = [PotL(t: 0, knee: 160, pitch: 20, bar: .pull(0)), PotL(t: 0.20, knee: 145, pitch: 55, bar: .pull(0)), PotL(t: 0.34, knee: 140, pitch: 20, bar: .pull(0))]
        } else {
            let s = potStart(clean, knee: 80)
            k = [s, PotL(t: 0.18, knee: 143, pitch: s.pitch - 3, bar: .pull(0)), PotL(t: 0.32, knee: 140, pitch: 20, bar: .pull(0))]
        }
        k += [PotL(t: 0.40, knee: 176, pitch: -5, bar: .pull(1), toe: -32, shrug: 4, over: 7),
              PotL(t: 0.51, knee: 142, pitch: 5, bar: .pull(10), shrug: 3),
              PotL(t: 0.66, knee: deep ? 96 : 126, pitch: 14, bar: .turn(deep ? 0.5 : 0.55), shrug: 1)]
        if deep {
            k += [PotL(t: 0.80, knee: 48, pitch: 28, bar: .rack), PotL(t: 0.90, knee: 92, pitch: 24, bar: .rack), PotL(t: 1, knee: 176, pitch: 0, bar: .rack)]
        } else {
            k += [PotL(t: 0.80, knee: 108, pitch: 14, bar: .rack), PotL(t: 1, knee: 176, pitch: 0, bar: .rack)]
        }
        return k
    }
    out.append(potLift("power_clean", "Power clean", cleanKeys(deep: false, hang: false), clean, prim: [.femorali], sec: [.glutei, .quadricipiti, .schiena, .spalle], rest: 0.80,
        rules: [potOnFloor(), Rule("ricezione senza accosciata completa (ginocchio)", 0.80, 95...125) { $0.knee() }, Rule("in piedi alla fine", 1, 170...180) { $0.knee() }] + potExtension(0.40) + potRackRules(0.80),
        covers: ["fx_power_clean"], note: note))
    out.append(potLift("clean", "Clean", cleanKeys(deep: true, hang: false), clean, prim: [.femorali], sec: [.glutei, .quadricipiti, .schiena, .spalle], rest: 0.80,
        rules: [potOnFloor(), Rule("ricezione in accosciata: coscia sotto il parallelo (gradi)", 0.80, 0...40) { $0.thigh() }, Rule("in piedi alla fine", 1, 170...180) { $0.knee() }] + potExtension(0.40) + potRackRules(0.80),
        covers: ["fx_clean"], note: note))
    out.append(potLift("hang_clean", "Hang clean", cleanKeys(deep: true, hang: true), clean, prim: [.quadricipiti], sec: [.glutei, .femorali, .schiena, .spalle], rest: 0.80,
        rules: [Rule("partenza con il bilanciere alle cosce (cm sopra il ginocchio)", 0, 6...35) { $0.gripC.y - $0.s.lL.kn.y }, Rule("discesa fino alle ginocchia (cm sopra il ginocchio)", 0.20, -6...12) { $0.gripC.y - $0.s.lL.kn.y },
                Rule("ricezione in accosciata (coscia, gradi)", 0.80, 0...40) { $0.thigh() }, Rule("in piedi alla fine", 1, 170...180) { $0.knee() }] + potExtension(0.40) + potRackRules(0.80),
        covers: ["fx_hang_clean"], note: note + "; ricezione in accosciata (la variante power è un'altra voce)"))

    // spinte: dalle spalle a sopra la testa
    let dip = [PotL(t: 0, bar: .rack), PotL(t: 0.17, knee: 136, pitch: 2, bar: .rack), PotL(t: 0.31, knee: 177, pitch: 0, bar: .rack, toe: -28, neck: -10, over: 5)]
    let jerk = PotLift(gx: 26)
    let push = dip + [PotL(t: 0.69, knee: 128, pitch: 6, bar: .over, neck: 0), PotL(t: 0.76, knee: 128, pitch: 6, bar: .over, neck: 0), PotL(t: 1, knee: 176, pitch: 0, bar: .over, neck: 0)]
    out.append(potLift("push_jerk", "Push jerk", push, jerk, az: 62, prim: [.quadricipiti], sec: [.spalle, .tricipiti, .glutei], rest: 0.66,
        rules: [Rule("dip verticale: busto", 0.17, 0...8) { $0.trunk }, Rule("dip breve: ginocchio", 0.17, 120...150) { $0.knee() }, Rule("spinta: ginocchio disteso", 0.31, 168...180) { $0.knee() },
                Rule("ricezione a ginocchia piegate", 0.70, 110...145) { $0.knee() }, Rule("in piedi alla fine", 1, 170...180) { $0.knee() }] + potOverRules(0.70) + potOverRules(1),
        covers: ["fx_power_jerk"], note: note))
    let split = dip + [
        PotL(t: 0.64, knee: 100, pitch: 2, bar: .over, neck: 0, y: 75.5, zL: 37, zR: -55, toeR: -52),
        PotL(t: 0.74, knee: 100, pitch: 2, bar: .over, neck: 0, y: 75.5, zL: 37, zR: -55, toeR: -52),
        PotL(t: 0.82, pitch: 1, bar: .over, neck: 0, y: 87, zL: 18, zR: -55, toeR: -40, liftL: 7, over: -6),
        PotL(t: 0.86, pitch: 1, bar: .over, neck: 0, y: 89, zL: 0, zR: -52, toeR: -35, over: -8),
        PotL(t: 0.93, pitch: 0, bar: .over, neck: 0, y: 90, zL: 0, zR: -22, liftR: 8),
        PotL(t: 1, bar: .over, neck: 0)]
    out.append(potLift("split_jerk", "Split jerk", split, jerk, az: 75, prim: [.quadricipiti], sec: [.glutei, .spalle, .tricipiti], rest: 0.68,
        rules: [Rule("dip verticale: busto", 0.17, 0...8) { $0.trunk }, Rule("spinta: ginocchio disteso", 0.31, 168...180) { $0.knee() },
                Rule("affondo: ginocchio anteriore", 0.68, 85...125) { $0.knee(1) }, Rule("affondo: stinco anteriore quasi verticale", 0.68, 0...15) { $0.shin(1) },
                Rule("affondo: ginocchio posteriore piegato", 0.68, 115...170) { $0.knee(-1) }, Rule("affondo: tallone posteriore alzato (cm)", 0.68, 8...25) { $0.s.lR.foot.pt(V3(0, -6, -Dim.ankleY)).y },
                Rule("affondo: piede anteriore piatto (cm)", 0.68, -0.4...0.4) { potSole($0, 1) }, Rule("piedi riallineati alla fine (cm)", 1, -2...2) { $0.s.lL.an.z - $0.s.lR.an.z }] + potOverRules(0.68) + potOverRules(1),
        covers: ["fx_split_jerk"], note: note))

    // strappi
    func snatchKeys(deep: Bool = false, hang: Bool = false) -> [PotL] {
        let s = potStart(snatch, knee: 82)
        let first = hang ? [PotL(t: 0, knee: 160, pitch: 20, bar: .pull(0)), PotL(t: 0.18, knee: 143, pitch: 60, bar: .pull(0)), PotL(t: 0.28, knee: 140, pitch: 22, bar: .pull(0))]
            : [s, PotL(t: 0.16, knee: 140, pitch: s.pitch - 3, bar: .pull(0)), PotL(t: 0.28, knee: 140, pitch: 22, bar: .pull(0))]
        var k = first + [
                 PotL(t: 0.39, knee: 176, pitch: -5, bar: .pull(1), toe: -32, shrug: 4, over: 7),
                 PotL(t: 0.50, knee: 147, pitch: 4, bar: .pull(13), shrug: 3),
                 PotL(t: 0.60, knee: 140, pitch: 11, bar: .pull(deep ? (hang ? 25 : 27) : 30), neck: -5)]
        if deep {
            k += [PotL(t: 0.80, knee: 48, pitch: 31, bar: .over, neck: -8, over: 1), PotL(t: 0.86, knee: 48, pitch: 31, bar: .over, neck: -8, over: 1), PotL(t: 0.93, knee: 90, pitch: 24, bar: .over, neck: -5), PotL(t: 1, knee: 176, pitch: 0, bar: .over, neck: 0)]
        } else {
            k += [PotL(t: 0.80, knee: 121, pitch: 15, bar: .over, neck: -6), PotL(t: 1, knee: 176, pitch: 0, bar: .over, neck: 0)]
        }
        return k
    }
    out.append(potLift("hang_snatch", "Hang snatch", snatchKeys(deep: true, hang: true), snatch, az: 62, prim: [.femorali], sec: [.glutei, .quadricipiti, .schiena, .spalle], rest: 0.80, frames: 44,
        rules: [Rule("partenza con il bilanciere alle cosce (cm sopra il ginocchio)", 0, 4...40) { $0.gripC.y - $0.s.lL.kn.y }, Rule("discesa fino alle ginocchia (cm sopra il ginocchio)", 0.18, -8...12) { $0.gripC.y - $0.s.lL.kn.y },
                Rule("ricezione in accosciata (coscia, gradi)", 0.80, 0...42) { $0.thigh() }, Rule("in piedi alla fine", 1, 170...180) { $0.knee() }] + potExtension(0.39) + potOverRules(0.80) + potOverRules(1),
        covers: ["fx_hang_snatch"], note: note + "; ricezione in accosciata (la variante power è un'altra voce)"))

    // clean and jerk: girata completa, poi slancio con affondo
    func half(_ k: [PotL], _ from: Float) -> [PotL] { k.map { var q = $0; q.t = from + q.t * 0.5; return q } }
    out.append(potLift("clean_and_jerk", "Clean and jerk", half(cleanKeys(deep: true, hang: false), 0) + half(Array(split.dropFirst()), 0.5), clean, az: 72,
        prim: [.spalle], sec: [.quadricipiti, .glutei, .femorali, .schiena, .tricipiti], rest: 0.84, frames: 48,
        rules: [potOnFloor(), Rule("girata: ricezione in accosciata (coscia, gradi)", 0.40, 0...40) { $0.thigh() }, Rule("in piedi fra le due fasi", 0.50, 170...180) { $0.knee() },
                Rule("affondo: ginocchio anteriore", 0.84, 85...125) { $0.knee(1) }, Rule("piedi riallineati alla fine (cm)", 1, -2...2) { $0.s.lL.an.z - $0.s.lR.an.z }] + potExtension(0.20) + potRackRules(0.40) + potOverRules(0.84) + potOverRules(1),
        covers: ["fx_clean_and_jerk"], note: note))

    // clean and press: girata, poi distensione a gambe ferme
    let press = half(cleanKeys(deep: false, hang: false), 0).map { var q = $0; q.t *= 1.2; return q }
        + [PotL(t: 0.66, pitch: 0, bar: .rack), PotL(t: 0.84, pitch: 0, bar: .over, neck: -8), PotL(t: 1, pitch: 0, bar: .over, neck: 0)]
    out.append(potLift("clean_and_press", "Clean and press", press, clean, az: 66, prim: [.spalle], sec: [.tricipiti, .glutei, .femorali, .schiena], rest: 0.90, frames: 48,
        rules: [potOnFloor(), Rule("girata: ricezione (ginocchio)", 0.48, 95...125) { $0.knee() }, Rule("distensione a gambe ferme (ginocchio)", 0.84, 170...180) { $0.knee() },
                Rule("distensione: busto eretto", 0.84, 0...6) { $0.trunk }] + potExtension(0.24) + potRackRules(0.66) + potOverRules(1),
        covers: ["fx_clean_and_press"], note: note))

    out.append(potLift("power_snatch", "Power snatch", snatchKeys(), snatch, az: 62, prim: [.femorali], sec: [.glutei, .quadricipiti, .schiena, .spalle], rest: 0.8,
        rules: [potOnFloor(), Rule("ricezione in quarto di squat (ginocchio)", 0.80, 95...125) { $0.knee() }, Rule("in piedi alla fine", 1, 170...180) { $0.knee() }] + potExtension(0.39) + potOverRules(0.80) + potOverRules(1),
        covers: ["fx_power_snatch"], note: note))
    out.append(potLift("snatch", "Strappo", snatchKeys(deep: true), snatch, az: 62, prim: [.quadricipiti], sec: [.glutei, .femorali, .schiena, .spalle], rest: 0.80,
        rules: [potOnFloor(), Rule("ricezione in accosciata (coscia, gradi)", 0.80, 0...42) { $0.thigh() }, Rule("in piedi alla fine", 1, 170...180) { $0.knee() }] + potExtension(0.39) + potOverRules(0.80) + potOverRules(1),
        covers: ["fx_snatch"], note: note))
    return out
}

// MARK: - burpee (pose chiave: in piedi, mani a terra, piegamento, salto)

private struct PotB { var u: Float; var p: Pose; var floor: Bool = false; var hop: Float = 0; var up: Float = 0, out: Float = 7; var straight: Bool = false }

private func potBurpeeKeys() -> [PotB] {
    let zh: Float = 34
    func hands(_ p: inout Pose, _ pole: V3) {
        // verso del gomito nel sistema del torace: lo stesso che usano le braccia libere, così il braccio non si torce
        let chest = solve(p).chest
        p.arms { s in .palm(V3(s * 21, 3.2, zh), pole: chest.dir(V3(s * pole.x, pole.y, pole.z)), hand: V3(-s * 0.08, 0, 1)) }
    }
    func stand(_ y: Float, pitch: Float, up: Float, lift: Float = 0, toe: Float = 0, out: Float = 7) -> Pose {
        var p = Pose()
        let (z, ay) = potPlant(0, toe)
        p.root = V3(0, y + lift, z - 0.2 * pitch); p.pitch = pitch; p.lum = V3(-2, 0, 0); p.neck = V3(-pitch * 0.3, 0, 0)
        p.legs { s in .ik(V3(s * 11, ay + lift, z), pole: V3(s * 0.15, 0, 1), toe: V3(s * 0.15, sin(rad(toe)), cos(rad(toe)))) }
        p.arms { s in .fk(dirS(up, out: up > 90 ? -out : out, side: s), dirS(up + 9, out: up > 90 ? -out : out * 0.4, side: s)) }
        return p
    }
    func crouch() -> Pose {
        var p = stand(42, pitch: 72, up: 0); p.root.z = -12.5; p.neck = V3(-24, 0, 0)
        hands(&p, V3(0.3, 0, -1))
        return p
    }
    /// Corpo teso dalle punte con le spalle sopra le mani all'altezza chiesta.
    func plank(_ shY: Float, _ pole: V3) -> Pose {
        let toe = normalize(V3(0, -0.97, 0.22))
        func make(_ a: Float, _ shift: Float) -> Pose {
            var p = Pose(); let d = V3(0, sin(rad(a)), cos(rad(a)))
            p.pitch = 90 - a; p.neck = V3(-8, 0, 0); p.lum = V3(0, 0, 0)
            var an = V3(0, 15, shift)
            for _ in 0..<5 {
                p.root = an + d * (Dim.sh + Dim.th - 0.05)
                p.legs { s in .ik(V3(s * 10, an.y, an.z), pole: V3(0, -d.z, d.y), toe: toe) }
                let f = solve(p).lL.foot
                an.y += 0.2 - [V3(0, 17, -Dim.ankleY), V3(0, 13, -Dim.ankleY - 0.8)].map { f.pt($0).y }.min()!
            }
            return p
        }
        var lo: Float = -5, hi: Float = 45
        for _ in 0..<18 { let a = (lo + hi) / 2; if solve(make(a, 0)).L.sh.y < shY { lo = a } else { hi = a } }
        var p = make(lo, zh - solve(make(lo, 0)).L.sh.z)
        hands(&p, pole)
        return p
    }
    let up = stand(Dim.hipY - 0.3, pitch: 0, up: 3)
    let jump = stand(Dim.hipY - 0.8 + potPlant(0, -35).1 - Dim.ankleY, pitch: 0, up: 176, lift: 16, toe: -35, out: 16)   // in volo le gambe si distendono
    let land = stand(Dim.hipY - 14, pitch: 22, up: 30, lift: 0)
    let top = plank(56.8, V3(0.3, 0, -1)), low = plank(25.5, V3(0.8, -0.55, -0.2))
    return [PotB(u: 0, p: up, up: 3), PotB(u: 0.12, p: crouch(), floor: true), PotB(u: 0.25, p: top, floor: true, hop: 7, straight: true), PotB(u: 0.37, p: low, floor: true, straight: true),
            PotB(u: 0.49, p: top, floor: true, straight: true), PotB(u: 0.62, p: crouch(), floor: true, hop: 7), PotB(u: 0.76, p: stand(Dim.hipY - 16, pitch: 26, up: 20), up: 20),
            PotB(u: 0.86, p: jump, up: 176, out: 16), PotB(u: 0.93, p: land, up: 30), PotB(u: 1, p: up, up: 3)]
}

private func potBurpeePose(_ keys: [PotB]) -> (Float) -> Pose {
    let solved = keys.map { solve($0.p) }
    func ankle(_ l: Leg) -> (V3, V3, V3) { if case .ik(let a, let pl, let t) = l { return (a, pl, t) }; return (V3(), V3(0, 0, 1), V3(0, 0, 1)) }
    return { t in
        var i = 0
        while i < keys.count - 2, keys[i + 1].u <= t { i += 1 }
        let a = keys[i], b = keys[i + 1], u = smooth01((t - a.u) / (b.u - a.u))
        var p = Pose()
        p.root = lerp(a.p.root, b.p.root, u); p.pitch = lerp(a.p.pitch, b.p.pitch, u); p.lum = lerp(a.p.lum, b.p.lum, u); p.neck = lerp(a.p.neck, b.p.neck, u)
        p.legs { s in
            let x = ankle(s > 0 ? a.p.legL : a.p.legR), y = ankle(s > 0 ? b.p.legL : b.p.legR)
            var an = lerp(x.0, y.0, u); an.y += b.hop * sin(.pi * u)
            return .ik(an, pole: normalize(lerp(x.1, y.1, u)), toe: slerpDir(normalize(x.2), normalize(y.2), u))
        }
        if a.floor, b.floor {
            func pole(_ x: Arm) -> V3 { if case .palm(_, let pl, _) = x { return pl }; return V3(0, 0, -1) }
            p.arms { s in
                let q = s > 0 ? (a.p.armL, b.p.armL) : (a.p.armR, b.p.armR)
                if case .palm(let w, _, let h) = q.0 { return .palm(w, pole: lerp(pole(q.0), pole(q.1), u), hand: h) }
                return q.0
            }
            // a mani piantate le spalle non possono allontanarsi più di quanto arriva il braccio
            // in appoggio teso le gambe restano distese: il bacino resta alla stessa distanza dalle caviglie
            func mid(_ q: PotB) -> V3 { var v = ankle(q.p.legL).0; v.x = 0; return v }
            let reach = lerp(length(a.p.root - mid(a)), length(b.p.root - mid(b)), u)
            func keepLegs() {
                guard a.straight, b.straight else { return }
                let an = lerp(mid(a), mid(b), u)
                p.root = an + normalize(p.root - an) * reach
            }
            keepLegs()
            // nel salto dei piedi indietro e avanti il bacino si alza: le ginocchia non toccano terra
            p.root.y += b.hop * 5.5 * sin(.pi * u)
            p.pitch += b.hop * 6 * sin(.pi * u)
            for _ in 0..<6 {
                defer { keepLegs() }
                let k = solve(p)
                if case .palm(let w, _, _) = p.armL { let v = k.L.sh - w, d = length(v); if d > 54.2 { p.root -= v / d * (d - 54.2) } }
            }
        } else if !a.floor, !b.floor {
            // l'apertura è con segno: in alto le braccia si stringono
            let up = lerp(a.up, b.up, u), out = lerp(a.up > 90 ? -a.out : a.out, b.up > 90 ? -b.out : b.out, u)
            let fo = lerp(a.up > 90 ? -a.out : a.out * 0.4, b.up > 90 ? -b.out : b.out * 0.4, u)
            p.arms { s in .fk(dirS(up, out: out, side: s), dirS(up + 9, out: fo, side: s)) }
        } else {
            let k = solve(p)
            p.arms { s in
                let x = solved[i].arm(s), y = solved[i + 1].arm(s)
                func dirs(_ z: ArmS) -> (V3, V3, V3) { (normalize(z.el - z.sh), normalize(z.wr - z.el), normalize(z.grip - z.wr)) }
                let m = dirs(x), n = dirs(y)
                var up = slerpDir(m.0, n.0, u), fo = slerpDir(m.1, n.1, u)
                // le braccia salgono e scendono davanti al corpo, mai attraverso il busto
                let front = k.chest.r.columns.2 * sin(.pi * u) * 0.35
                up = normalize(up + front); fo = normalize(fo + front)
                return a.floor || b.floor ? .fkOpen(up, fo, slerpDir(m.2, n.2, u)) : .fk(up, fo)
            }
        }
        return p
    }
}

private func potenzaBurpee() -> [Move] {
    let (pose, time) = potWarp(potBurpeePose(potBurpeeKeys()), floor: 1, hold: { $0 > 0.25 && $0 < 0.49 ? 50 : 0 })
    func at(_ u: Float) -> Float { u > 0 && u < 1 ? time(u) : u }
    var m = Move(id: "burpee", title: "Burpee", primary: [.quadricipiti], secondary: [.glutei, .spalle, .polpacci], cam: Cam(az: 82, el: 9), rest: min(1, acos(1 - 2 * at(0.37)) / .pi), frames: 84,
        pose: pose, rules: [
            Rule("in piedi all'inizio: ginocchio", at(0), 165...180) { $0.knee() },
            Rule("accosciata con le mani a terra: ginocchio", at(0.12), 30...95) { $0.knee() },
            Rule("mani a terra (cm del polso)", at(0.12), 2...6) { $0.s.L.wr.y },
            Rule("appoggio teso: anca in linea", at(0.25), 165...185) { $0.hip() },
            Rule("appoggio teso: braccia distese", at(0.25), 155...180) { $0.elbow() },
            Rule("piegamento: gomito", at(0.37), 45...100) { $0.elbow() },
            Rule("piegamento: spalle vicine a terra (cm)", at(0.37), 18...28) { $0.s.L.sh.y },
            Rule("piegamento: corpo in linea", at(0.37), 165...185) { $0.hip() },
            Rule("appoggio teso: ginocchio disteso", at(0.25), 165...180) { $0.knee() },
            Rule("discesa del piegamento: ginocchio disteso", at(0.31), 165...180) { $0.knee() },
            Rule("piegamento: ginocchio disteso, non a terra", at(0.37), 165...180) { $0.knee() },
            Rule("piegamento: ginocchio staccato da terra (cm)", at(0.37), 8...30) { $0.s.lL.kn.y },
            Rule("salto: piedi staccati (cm)", at(0.86), 8...25) { potLow($0) },
            Rule("salto: gambe distese", at(0.86), 160...180) { $0.knee() },
            Rule("salto: mani sopra la testa (cm)", at(0.86), 5...40) { $0.s.L.grip.y - $0.s.head.pt(V3(0, 26, 0)).y },
            Rule("ginocchia mai a terra (cm)", nil, 13...200) { min($0.s.lL.kn.y, $0.s.lR.kn.y) },
            Rule("schiena neutra", nil, -12...14) { $0.spine }
        ], covers: ["burpee"], feetMove: true, note: "tecnica comune, fonte non letta; spalle 18-28 cm a fondo piegamento: a braccia del manichino sotto i 18 cm il busto entra nel pavimento; ritmo ridistribuito, non è la velocità reale")
    m.oneWay = true
    return [m]
}

// MARK: - giro 4: stacchi con catene ed elastici

/// Come `potStacco`, con la resistenza visibile: 0 catene appese, 1 elastici dal pavimento, 2 elastici dal rack.
private func potStaccoLoaded(_ id: String, _ title: String, _ c: PotPull, how: Int, az: Float, sumo: Bool, covers: [String]) -> Move {
    let extra = sumo ? [Rule("mani dentro le ginocchia (cm per lato)", 0, 8...40) { $0.s.lL.kn.x - $0.s.L.grip.x }] : []
    var m = potStacco(id, title, c, az: az, prim: [.femorali], sec: sumo ? [.glutei, .quadricipiti, .schiena] : [.glutei, .schiena],
        rules: potPullRules(c, knee: sumo ? 90...125 : 95...130, trunk: sumo ? 30...58 : 45...75) + extra, covers: covers, note: "tecnica comune, fonte non letta")
    let inner = m.props
    let z0 = ((solve(m.pose(0)).L.grip + solve(m.pose(0)).R.grip) / 2).z
    m.props = { k, t in
        var q = inner(k, t)
        let g = (k.L.grip + k.R.grip) / 2
        for s: Float in [1, -1] {
            let end = V3(g.x + s * 74, g.y, g.z)
            switch how {
            case 0:                     // catena appesa al manicotto: il resto si ammucchia a terra
                var d: Float = 2.5, i = 0
                while d < 100 {
                    let drop = end.y - 1.4 - d
                    let over = max(0, -drop)
                    let at = drop >= 0 ? V3(end.x, end.y - d, end.z) : V3(end.x + s * min(over, 9), 1.4, end.z + max(0, min(over - 9, 46)))
                    q.torus(at, axis: i % 2 == 0 ? V3(1, 0, 0) : V3(0, 0, 1), 2.6, 0.8)
                    d += 4.2; i += 1
                }
            case 1:
                let base = V3(end.x, 3, z0)
                q.cable(base + V3(0, 0, -1.2), end + V3(0, 0, -1.2)); q.cable(base + V3(0, 0, 1.2), end + V3(0, 0, 1.2))
                q.box(V3(end.x, 2, z0), V3(4, 2, 10), round: 0.8)
            default:
                let post = z0 - 48, top = V3(end.x, 220, z0)
                q.cable(top + V3(0, 0, -1.2), end + V3(0, 0, -1.2)); q.cable(top + V3(0, 0, 1.2), end + V3(0, 0, 1.2))
                let f = q.label()
                q.box(V3(s * 80, 112, post), V3(3, 112, 3), round: 0.8, label: f)
                q.cap(V3(s * 80, 223, post), top + V3(0, 3, 0), 2.4, label: f)
                q.box(V3(s * 80, 2.2, post), V3(10, 2.2, 22), round: 0.8, label: f)
            }
        }
        return q
    }
    return m
}

private func potGiroStacchi() -> [Move] {
    let conv = PotPull(), sumo = PotPull(half: 34, out: 38, gx: 14, knee: 95, lead: 2, endKnee: 175)
    return [
        potStaccoLoaded("deadlift_chains", "Stacco con catene", conv, how: 0, az: 128, sumo: false, covers: ["fx_deadlift_with_chains"]),
        potStaccoLoaded("deadlift_bands", "Stacco con elastici", conv, how: 1, az: 128, sumo: false, covers: ["fx_deadlift_with_bands"]),
        potStaccoLoaded("deadlift_bands_reverse", "Stacco con elastici inversi", conv, how: 2, az: 148, sumo: false, covers: ["fx_reverse_band_deadlift"]),
        potStaccoLoaded("sumo_deadlift_chains", "Stacco sumo con catene", sumo, how: 0, az: 152, sumo: true, covers: ["fx_sumo_deadlift_with_chains"]),
        potStaccoLoaded("sumo_deadlift_bands", "Stacco sumo con elastici", sumo, how: 1, az: 152, sumo: true, covers: ["fx_sumo_deadlift_with_bands"]),
        potStaccoLoaded("sumo_deadlift_bands_reverse", "Stacco sumo con elastici inversi", sumo, how: 2, az: 150, sumo: true, covers: ["fx_reverse_band_sumo_deadlift"])
    ]
}

// MARK: - giro 4: alzate olimpiche dai blocchi, dalla sospensione, muscle e split

/// Partenza con l'asta all'altezza `barY` (sui blocchi o appesa): busto e bacino ricavati dall'asta.
private func potStartAt(_ c: PotLift, knee: Float, barY: Float, pitch0: Float = 50) -> PotL {
    var pitch = pitch0, z: Float = -20
    for _ in 0..<40 {
        var p = Pose(); potFeet(&p, half: c.half, out: c.out)
        p.pitch = pitch; p.lum = V3(-2, 0, 0); p.neck = V3(-pitch * 0.35, 0, 0); p.root = V3(0, 60, z); p.kneeAngle(knee)
        let k = solve(p); var b = Build(); b.body(k)
        let g = potBarAt(.pull(0), k, b, c)
        pitch = max(10, min(92, pitch + (g.y - barY) * 0.35)); z += (g.z + 3 - k.L.sh.z) * 0.5
    }
    return PotL(t: 0, knee: knee, pitch: pitch, bar: .pull(0), z: z)
}
/// Due blocchi sotto i dischi, alti quanto serve perché i dischi vi poggino.
private func potOnBlocks(_ m: Move, plate: Float) -> Move {
    var m = m
    let inner = m.props
    let g = (solve(m.pose(0)).L.grip + solve(m.pose(0)).R.grip) / 2, h = g.y - plate
    m.props = { k, t in
        var q = inner(k, t)
        for s: Float in [-1, 1] { q.step(s * 69, g.z, w: 17, d: 40, h: h) }
        return q
    }
    return m
}
private func potBlockRule(_ plate: Float) -> Rule { Rule("in partenza: asta all'altezza delle ginocchia sui blocchi (cm sopra il ginocchio)", 0, -5...8) { $0.gripC.y - $0.s.lL.kn.y } }
private func potSplitRules(_ t: Float) -> [Rule] {
    [
        Rule("affondo: ginocchio anteriore", t, 65...120) { $0.knee(1) },
        Rule("affondo: stinco anteriore quasi verticale", t, 0...18) { $0.shin(1) },
        Rule("affondo: ginocchio posteriore piegato", t, 95...170) { $0.knee(-1) },
        Rule("affondo: passo ampio (cm fra le caviglie)", t, 70...110) { $0.s.lL.an.z - $0.s.lR.an.z },
        Rule("affondo: tallone posteriore alzato (cm)", t, 8...25) { $0.s.lR.foot.pt(V3(0, -6, -Dim.ankleY)).y },
        Rule("affondo: piede anteriore piatto (cm)", t, -0.4...0.4) { potSole($0, 1) },
        Rule("piedi riallineati alla fine (cm)", 1, -2...2) { $0.s.lL.an.z - $0.s.lR.an.z }
    ]
}

private func potGiroOlimpici() -> [Move] {
    var out: [Move] = []
    let clean = PotLift(gx: 26), snatch = PotLift(gx: 41)
    let note = "sequenza e posizioni della tecnica olimpica comune; fonte non letta"

    // girate: coda comune dalla scrollata in poi
    func cleanTail(deep: Bool, soft: Float = 108) -> [PotL] {
        var k = [PotL(t: 0.40, knee: 176, pitch: -5, bar: .pull(1), toe: -32, shrug: 4, over: 7),
                 PotL(t: 0.51, knee: 142, pitch: 5, bar: .pull(10), shrug: 3),
                 PotL(t: 0.66, knee: deep ? 96 : max(126, soft + 8), pitch: 14, bar: .turn(deep ? 0.5 : 0.55), shrug: 1)]
        if deep {
            k += [PotL(t: 0.80, knee: 48, pitch: 28, bar: .rack), PotL(t: 0.90, knee: 92, pitch: 24, bar: .rack), PotL(t: 1, knee: 176, pitch: 0, bar: .rack)]
        } else {
            k += [PotL(t: 0.80, knee: soft, pitch: 14, bar: .rack), PotL(t: 1, knee: 176, pitch: 0, bar: .rack)]
        }
        return k
    }
    func snatchTail(deep: Bool) -> [PotL] {
        var k = [PotL(t: 0.39, knee: 176, pitch: -5, bar: .pull(1), toe: -32, shrug: 4, over: 7),
                 PotL(t: 0.50, knee: 147, pitch: 4, bar: .pull(13), shrug: 3),
                 PotL(t: 0.60, knee: 140, pitch: 11, bar: .pull(deep ? 27 : 30), neck: -5)]
        if deep {
            k += [PotL(t: 0.80, knee: 48, pitch: 31, bar: .over, neck: -8, over: 1), PotL(t: 0.86, knee: 48, pitch: 31, bar: .over, neck: -8, over: 1), PotL(t: 0.93, knee: 90, pitch: 24, bar: .over, neck: -5), PotL(t: 1, knee: 176, pitch: 0, bar: .over, neck: 0)]
        } else {
            k += [PotL(t: 0.80, knee: 121, pitch: 15, bar: .over, neck: -6), PotL(t: 1, knee: 176, pitch: 0, bar: .over, neck: 0)]
        }
        return k
    }
    func lift(_ id: String, _ title: String, _ keys: [PotL], _ c: PotLift, az: Float, rest: Float, rules: [Rule], covers: [String], extra: String = "") -> Move {
        potLift(id, title, keys, c, az: az, prim: [.femorali], sec: [.glutei, .quadricipiti, .schiena, .spalle], rest: rest, frames: 40, rules: rules, covers: covers, note: note + extra)
    }
    let end = Rule("in piedi alla fine", 1, 170...180) { $0.knee() }

    // dai blocchi
    let cb = potStartAt(clean, knee: 130, barY: 50)
    let cbKeys = [cb, PotL(t: 0.26, knee: 140, pitch: 24, bar: .pull(0))]
    out.append(potOnBlocks(lift("clean_blocks", "Clean dai blocchi", cbKeys + cleanTail(deep: true), clean, az: 66, rest: 0,
        rules: [potBlockRule(22.5), Rule("ricezione in accosciata (coscia, gradi)", 0.80, 0...40) { $0.thigh() }, end] + potExtension(0.40) + potRackRules(0.80),
        covers: ["fx_clean_from_blocks"]), plate: 22.5))
    out.append(potOnBlocks(lift("power_clean_blocks", "Power clean dai blocchi", cbKeys + cleanTail(deep: false), clean, az: 66, rest: 0,
        rules: [potBlockRule(22.5), Rule("ricezione in squat parziale (ginocchio)", 0.80, 95...125) { $0.knee() }, end] + potExtension(0.40) + potRackRules(0.80),
        covers: ["fx_power_clean_from_blocks"]), plate: 22.5))
    let sb = potStartAt(snatch, knee: 130, barY: 50, pitch0: 60)
    let sbKeys = [sb, PotL(t: 0.24, knee: 140, pitch: max(24, sb.pitch - 20), bar: .pull(0))]
    out.append(potOnBlocks(lift("snatch_blocks", "Strappo dai blocchi", sbKeys + snatchTail(deep: true), snatch, az: 62, rest: 0,
        rules: [potBlockRule(22.5), Rule("ricezione in accosciata (coscia, gradi)", 0.80, 0...42) { $0.thigh() }, end] + potExtension(0.39) + potOverRules(0.80) + potOverRules(1),
        covers: ["fx_snatch_from_blocks"]), plate: 22.5))
    out.append(potOnBlocks(lift("power_snatch_blocks", "Power snatch dai blocchi", sbKeys + snatchTail(deep: false), snatch, az: 62, rest: 0,
        rules: [potBlockRule(22.5), Rule("ricezione con ginocchia appena flesse", 0.80, 95...140) { $0.knee() }, end] + potExtension(0.39) + potOverRules(0.80) + potOverRules(1),
        covers: ["fx_power_snatch_from_blocks"]), plate: 22.5))

    // da sotto il ginocchio
    var hc = potStartAt(clean, knee: 130, barY: 36, pitch0: 65); hc.z = nil; hc.over = 6
    out.append(lift("hang_clean_below_knee", "Hang clean sotto il ginocchio", [hc, PotL(t: 0.20, knee: 140, pitch: 30, bar: .pull(0))] + cleanTail(deep: false, soft: 130), clean, az: 68, rest: 0,
        rules: [Rule("partenza appena sotto il ginocchio (cm sopra il ginocchio)", 0, -14 ... -2) { $0.gripC.y - $0.s.lL.kn.y }, Rule("spalle davanti all'asta in partenza (cm)", 0, 0...10) { $0.s.L.sh.z - $0.gripC.z },
                Rule("ricezione con le ginocchia piegate di poco", 0.80, 115...145) { $0.knee() }, end] + potExtension(0.40) + potRackRules(0.80),
        covers: ["fx_hang_clean_below_the_knees"]))
    var hs = potStartAt(snatch, knee: 126, barY: 35, pitch0: 70); hs.z = nil; hs.over = 6
    out.append(lift("hang_snatch_below_knee", "Hang snatch sotto il ginocchio", [hs, PotL(t: 0.20, knee: 140, pitch: 32, bar: .pull(0))] + snatchTail(deep: true), snatch, az: 62, rest: 0,
        rules: [Rule("partenza sotto il ginocchio (cm sopra il ginocchio)", 0, -14 ... -2) { $0.gripC.y - $0.s.lL.kn.y }, Rule("spalle davanti all'asta in partenza (cm)", 0, 0...10) { $0.s.L.sh.z - $0.gripC.z },
                Rule("ricezione in accosciata (coscia, gradi)", 0.80, 0...42) { $0.thigh() }, end] + potExtension(0.39) + potOverRules(0.80) + potOverRules(1),
        covers: ["fx_hang_snatch_below_knees"]))

    // muscle snatch: dopo l'estensione le gambe non si piegano più
    let ms = potStart(snatch, knee: 82)
    out.append(lift("muscle_snatch", "Muscle snatch", [ms, PotL(t: 0.18, knee: 140, pitch: ms.pitch - 3, bar: .pull(0)), PotL(t: 0.32, knee: 140, pitch: 22, bar: .pull(0)),
                    PotL(t: 0.46, knee: 176, pitch: -4, bar: .pull(1), toe: -30, shrug: 4, over: 7),
                    PotL(t: 0.60, knee: 176, pitch: -3, bar: .pull(16), toe: -12, shrug: 4),
                    PotL(t: 0.74, knee: 176, pitch: -1, bar: .pull(36), shrug: 2, neck: -8),
                    PotL(t: 1, knee: 176, pitch: 0, bar: .over, neck: 0)], snatch, az: 62, rest: 0.74,
        rules: [potOnFloor(), Rule("gambe tese mentre si porta il bilanciere sopra la testa", 0.74, 168...180) { $0.knee() }, Rule("gomiti alti nella tirata", 0.74, 60...130) { $0.armLift() }, end] + potExtension(0.46) + potOverRules(1),
        covers: ["fx_muscle_snatch"]))

    // split: tirata completa, poi un piede avanti e uno indietro
    func splitTail(_ bar: PotBar) -> [PotL] {
        [PotL(t: 0.68, pitch: 2, bar: bar, neck: 0, y: 67.5, zL: 37, zR: -55, toeR: -55),
         PotL(t: 0.76, pitch: 2, bar: bar, neck: 0, y: 67.5, zL: 37, zR: -55, toeR: -55),
         PotL(t: 0.84, pitch: 1, bar: bar, neck: 0, y: 85, zL: 18, zR: -55, toeR: -40, liftL: 7, over: -6),
         PotL(t: 0.88, pitch: 1, bar: bar, neck: 0, y: 88, zL: 0, zR: -52, toeR: -35, over: -8),
         PotL(t: 0.94, pitch: 0, bar: bar, neck: 0, y: 90, zL: 0, zR: -22, liftR: 8),
         PotL(t: 1, bar: bar, neck: 0)]
    }
    let sc = potStart(clean, knee: 80)
    out.append(lift("split_clean", "Split clean", [sc, PotL(t: 0.18, knee: 143, pitch: sc.pitch - 3, bar: .pull(0)), PotL(t: 0.30, knee: 140, pitch: 20, bar: .pull(0)),
                    PotL(t: 0.40, knee: 176, pitch: -5, bar: .pull(1), toe: -32, shrug: 4, over: 7), PotL(t: 0.49, knee: 150, pitch: 2, bar: .pull(10), shrug: 3), PotL(t: 0.57, knee: 132, pitch: 5, bar: .turn(0.55), shrug: 1, zL: 14, zR: -24, liftL: 5, liftR: 3)] + splitTail(.rack).map { var q = $0; if q.t < 0.8 { q.t += 0.02 }; return q }, clean, az: 78, rest: 0.72,
        rules: [potOnFloor()] + potExtension(0.40) + potRackRules(0.72) + potSplitRules(0.72), covers: ["fx_split_clean"]))
    out.append(lift("split_snatch", "Split snatch", [ms, PotL(t: 0.16, knee: 140, pitch: ms.pitch - 3, bar: .pull(0)), PotL(t: 0.28, knee: 140, pitch: 22, bar: .pull(0)),
                    PotL(t: 0.39, knee: 176, pitch: -5, bar: .pull(1), toe: -32, shrug: 4, over: 7), PotL(t: 0.50, knee: 150, pitch: 2, bar: .pull(13), shrug: 3),
                    PotL(t: 0.58, knee: 145, pitch: 5, bar: .pull(28), neck: -5)] + splitTail(.over), snatch, az: 80, rest: 0.72,
        rules: [potOnFloor()] + potExtension(0.39) + potOverRules(0.72) + potOverRules(1) + potSplitRules(0.72), covers: ["fx_split_snatch"]))
    return out
}

// MARK: - giro 4: femorali, polpacci, camminate e ponte

/// Anello elastico attorno alle cosce, `d` cm sotto l'anca (come `gBand` in gambe.swift).
private func potBand(_ q: inout Props, _ k: Skel, _ b: Build, _ d: Float) {
    func c(_ l: LegS) -> V3 { lerp(l.hip, l.kn, d / Dim.th) }
    let a = c(k.lL), e = c(k.lR), x = normalize(a - e)
    let z = normalize(cross(x, normalize(k.lL.kn - k.lL.hip)))
    var pts: [V3] = []
    for (cc, s) in [(a, Float(1)), (e, Float(-1))] {
        for i in 0...6 {
            let an = rad(Float(i) * 30)
            let dir = s > 0 ? (z * cos(an) + x * sin(an)) : (-z * cos(an) - x * sin(an))
            pts.append(touch(b, from: cc + dir * 16, dir: -dir, r: 1.0, groups: [G.tL, G.tR]) + dir * 0.1)
        }
    }
    let l = q.label()
    for i in 0..<pts.count { q.cap(pts[i], pts[(i + 1) % pts.count], 0.9, label: l) }
}

private func potMonsterWalk() -> Move {
    let Z: Float = 17, st: Float = 0.62
    func foot(_ f: Float) -> V3 {        // (dentro/fuori, alzata, avanti): a terra scorre indietro in diagonale, in volo avanza in diagonale
        if f <= st { let u = f / st; return V3(lerp(26, 16.5, u), 0, lerp(Z, -Z, u)) }
        let u = (f - st) / (1 - st)
        return V3(lerp(16.5, 26, smooth01(u)), 7 * sin(.pi * u), lerp(-Z, Z, smooth01(u)))
    }
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, 82, -6); p.pitch = 14; p.lum = V3(-1, 0, 0); p.neck = V3(-9, 0, 0)
        p.legs { s in
            let f = foot(potFrac(t + (s > 0 ? 0 : 0.5)))
            return .ik(V3(s * f.x, Dim.ankleY + f.y, f.z), pole: V3(s * 0.22, 0, 1), toe: V3(s * 0.12, 0, 1))
        }
        let k = solve(p)
        p.arms { s in .grip(k.chest.pt(V3(s * 3, 6, 27)), pole: V3(s * 0.8, -1, 0)) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    return Move(id: "monster_walk_band", title: "Monster walk con elastico", primary: [.glutei], secondary: [.quadricipiti], cam: Cam(az: 52, el: 14), rest: 0.2, frames: 36, loop: true,
        pose: pose,
        props: { k, _ in var q = Props(); var b = Build(); b.body(k); potBand(&q, k, b, 36); return q },
        rules: [
            Rule("ginocchia leggermente flesse", nil, 105...165) { $0.knee() },
            Rule("busto quasi eretto", nil, 5...22) { $0.trunk },
            Rule("schiena neutra", nil, -10...6) { $0.spine },
            Rule("piedi sempre più larghi delle anche (cm fra le caviglie)", nil, 32...50) { $0.s.lL.an.x - $0.s.lR.an.x },
            Rule("ginocchia mai chiuse dentro le anche (cm fra le ginocchia)", nil, 24...60) { $0.s.lL.kn.x - $0.s.lR.kn.x },
            Rule("un piede sempre a terra (cm)", nil, -0.5...0.6) { min(potSole($0, 1), potSole($0, -1)) },
            Rule("passo in avanti: un piede davanti all'altro (cm)", 0, 14...40) { abs($0.s.lL.an.z - $0.s.lR.an.z) }
        ],
        covers: ["fx_monster_walk"], feetMove: true, note: "passi in avanti in diagonale a piedi larghi (istruzioni del catalogo), sul posto come su un nastro; fonte non letta")
}

private func potBridgeMarch() -> Move {
    let pivot = V3(0, 0.2, 0), v = V3(0, 50.5, -11), beta: Float = 24.5, ankleZ: Float = 77.5
    let root = pivot - rotX(-90 - beta) * v
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = root; p.pitch = -90 - beta; p.lum = V3(0, 0, 0); p.tho = V3(0, 0, 0); p.neck = V3(40, 0, 0)
        p.legs { s in .ik(V3(s * 12, Dim.ankleY, ankleZ), pole: V3(s * 0.1, 1, 0.3), toe: V3(s * 0.12, 0, 1)) }
        let side: Float = t < 0.5 ? 1 : -1
        let u = pow(sin(.pi * potFrac(t * 2)), 2)
        if u > 0.001 {
            let k = solve(p), l = k.leg(side)
            let th = slerpDir(l.kn - l.hip, V3(0, 1, -0.22), u), sh = slerpDir(l.an - l.kn, V3(0, 0.2, 1), u)
            let toe = slerpDir(V3(side * 0.1, 0, 1), V3(0, 0.6, 0.8), u)
            if side > 0 { p.legL = .fk(th, sh, toe) } else { p.legR = .fk(th, sh, toe) }
        }
        let k = solve(p)
        p.arms { s in let h = k.arm(s).sh; return .palm(V3(s * 26, 3.2, h.z + 52), pole: V3(s * 0.4, 1, 0), hand: V3(0, 0, 1)) }
        return p
    }
    let k0 = solve(pose(0))
    return Move(id: "glute_bridge_march", title: "Ponte glutei con marcia", primary: [.glutei], secondary: [.addome], cam: Cam(az: 66, el: 14), rest: 0.25, frames: 40, loop: true,
        pose: pose,
        props: { _, _ in var q = Props(); q.mat(z0: -80, z1: 100, half: 36); return q },
        rules: [
            Rule("bacino alto: anca d'appoggio distesa", 0.25, 165...186) { $0.hip(-1) },
            Rule("bacino fermo e alto (cm)", nil, 0...0.5) { length($0.s.pelvis.o - k0.pelvis.o) },
            Rule("il ginocchio sale verso il petto: coscia quasi verticale", 0.25, 65...90) { $0.thigh(1) },
            Rule("ginocchio sollevato piegato circa a 90 gradi", 0.25, 75...110) { $0.knee(1) },
            Rule("piede d'appoggio a terra (cm)", 0.25, -0.5...0.5) { potSole($0, -1) },
            Rule("si alterna: l'altro ginocchio sale (coscia)", 0.75, 65...90) { $0.thigh(-1) },
            Rule("schiena neutra", nil, -8...8) { $0.spine }
        ],
        covers: ["hip_bridge_march"], feetMove: true, note: "tecnica comune, fonte non letta")
}

private func potLegCurlSeatedBand() -> Move {
    let seat: Float = 50, hipY: Float = 60
    let anchor = V3(9.2, 14, 150)
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.root = V3(0, hipY, 0); p.pitch = 0; p.lum = V3(-1, 0, 0); p.neck = V3(-1, 0, 0)
        let hip = V3(Dim.hipX, hipY, 0)
        let th = normalize(V3(0, -0.04, 1))
        let kn = hip + th * Dim.th
        // la coscia resta sulla seduta, piega solo il ginocchio: il tallone va sotto la sedia
        let a = rad(lerp(80, -18, smooth01(t)))      // angolo dello stinco dalla verticale, + = in avanti
        let an = kn + V3(0, -cos(a), sin(a)) * Dim.sh
        p.legL = .fk(th, an - kn, V3(0, sin(a), cos(a)))
        p.legR = .ik(V3(-11, Dim.ankleY, Dim.th + 1), pole: V3(-0.08, 0, 1), toe: V3(-0.1, 0, 1))
        p.arms { s in .grip(V3(s * 23, seat - 1, 3), pole: V3(s * 0.4, 0, -1)) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    let k0 = solve(pose(0))
    return Move(id: "leg_curl_seated_band", title: "Leg curl con elastico da seduto", primary: [.femorali], secondary: [.polpacci], cam: Cam(az: 74, el: 10), rest: 1, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.bench(z0: -16, z1: 30, top: seat)
            let an = k.lL.an, ax = normalize(k.lL.an - k.lL.kn)
            let cuff = an - ax * 4
            q.torus(cuff, axis: ax, 4.9, 1.0)
            q.cable(anchor + V3(0, 1.2, 0), cuff + V3(0, 0.8, 4.6)); q.cable(anchor - V3(0, 1.2, 0), cuff + V3(0, -0.8, 4.6))
            let f = q.label()
            q.cap(V3(anchor.x, 1.5, anchor.z), V3(anchor.x, 40, anchor.z), 2.6, label: f)
            q.box(V3(anchor.x, 1.5, anchor.z), V3(14, 1.5, 14), round: 0.8, label: f)
            return q
        },
        rules: [
            Rule("partenza con la gamba quasi distesa", 0, 160...178) { $0.knee(1) },
            Rule("il tallone torna sotto la seduta: flessione del ginocchio", 1, 60...80) { $0.knee(1) },
            Rule("tallone dietro al ginocchio in fondo (cm)", 1, 6...25) { $0.s.lL.kn.z - $0.s.lL.an.z },
            Rule("coscia ferma sulla seduta (cm)", nil, 0...0.5) { length($0.s.lL.kn - k0.lL.kn) },
            Rule("busto eretto, non va indietro", nil, 0...6) { $0.trunk },
            Rule("piede libero a terra (cm)", nil, -0.5...0.5) { potSole($0, -1) },
            Rule("schiena neutra", nil, -10...6) { $0.spine }
        ],
        covers: ["fx_seated_band_hamstring_curl"], feetMove: true, note: "una gamba, come nella partenza descritta dal catalogo; fonte non letta")
}

private func potGhr() -> Move {
    let knee = V3(0, 96, 0), R: Float = 13
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let a = lerp(88, 12, smooth01(t))
        let d = V3(0, cos(rad(a)), sin(rad(a)))
        p.root = knee + d * Dim.th; p.pitch = a; p.lum = V3(-1, 0, 0); p.neck = V3(lerp(-22, -2, t), 0, 0)
        p.legs { s in .fk(-d, V3(0, 0, -1), V3(0, -1, 0)) }
        p.root.x = 0
        let k = solve(p)
        p.arms { s in .grip(k.chest.pt(V3(s * 5, 13, 17)), pole: k.chest.dir(V3(s, -0.6, 0.3))) }
        return p
    }
    let k0 = solve(pose(0)), an = k0.lL.an
    let plateZ = an.z - Dim.ankleY - 1.6
    return Move(id: "glute_ham_raise_machine", title: "Glute-ham raise alla macchina", primary: [.femorali], secondary: [.glutei, .polpacci], cam: Cam(az: 76, el: 9), rest: 0, frames: 32,
        pose: pose,
        props: { _, _ in
            var q = Props()
            // cuscino tondo sotto le cosce, pedana dietro le suole, rulli sopra le caviglie
            let c = V3(0, knee.y - 6.6 - R, knee.z + 5)
            q.cyl(V3(-22, c.y, c.z), V3(22, c.y, c.z), R, round: 3)
            let f = q.label()
            q.box(V3(0, an.y - 2, plateZ), V3(22, 17, 1.6), round: 0.8)
            q.cyl(V3(-22, an.y + 9.5, an.z + 4), V3(22, an.y + 9.5, an.z + 4), 4.6, round: 1.5)
            q.cap(V3(0, c.y, c.z), V3(0, 4, c.z), 3.4, label: f)
            q.cap(V3(0, an.y - 20, plateZ), V3(0, c.y - 8, c.z), 3.0, label: f)
            q.cap(V3(0, an.y - 12, plateZ), V3(0, 4, plateZ + 4), 3.0, label: f)
            q.cap(V3(0, 3, plateZ - 8), V3(0, 3, c.z + 22), 3.0, label: f)
            for z in [plateZ - 8, c.z + 22] { q.cap(V3(-28, 3, z), V3(28, 3, z), 3.0, label: f) }
            for s: Float in [-1, 1] { q.cap(V3(s * 22, an.y + 9.5, an.z + 4), V3(s * 22, an.y - 6, plateZ), 1.6, label: f) }
            return q
        },
        rules: [
            Rule("si parte in orizzontale (busto dalla verticale)", 0, 82...94) { $0.trunk },
            Rule("si risale fin quasi alla verticale", 1, 6...20) { $0.trunk },
            Rule("corpo in linea dalle ginocchia alle spalle (anca)", nil, 168...182) { $0.hip() },
            Rule("disteso in partenza (ginocchio)", 0, 165...180) { $0.knee() },
            Rule("flessione del ginocchio in cima", 1, 90...115) { $0.knee() },
            Rule("piedi fermi contro la pedana (cm)", nil, 0...0.5) { length($0.s.lL.an - an) },
            Rule("braccia incrociate al petto (cm davanti al torace)", nil, 10...19) { $0.onChest($0.s.L.grip).z },
            Rule("schiena neutra", nil, -10...6) { $0.spine }
        ],
        covers: ["fx_glute_ham_raise"], note: "tecnica comune, fonte non letta")
}

private func potCalfPress() -> Move {
    let ball = V3(10, 62, 92), seatTop: Float = 46
    func toe(_ t: Float) -> V3 { let a = rad(lerp(-14, 32, smooth01(t))); return V3(0, cos(a), sin(a)) }
    func sole(_ t: Float) -> V3 { let a = rad(lerp(-14, 32, smooth01(t))); return V3(0, sin(a), -cos(a)) }   // dalla suola verso la caviglia
    func ankle(_ t: Float) -> V3 { ball - toe(t) * 11 + sole(t) * (Dim.ankleY + 0.8) }
    let reach = (Dim.th * Dim.th + Dim.sh * Dim.sh - 2 * Dim.th * Dim.sh * cos(rad(170))).squareRoot()
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let an = ankle(t), dy = seatTop + 10 - an.y
        // il sedile scorre: l'avampiede resta sulla pedana e il ginocchio non si piega
        p.root = V3(0, seatTop + 10, an.z - (reach * reach - dy * dy).squareRoot()); p.pitch = -14; p.lum = V3(-1, 0, 0); p.neck = V3(8, 0, 0)
        p.legs { s in .ik(V3(s * ball.x, an.y, an.z), pole: V3(0, 1, 0), toe: toe(t)) }
        let r = p.root
        p.arms { s in .grip(r + V3(s * 24, -4, 6), pole: V3(s * 0.5, 0, -1)) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    return Move(id: "calf_press_seated_straight", title: "Calf press da seduto", primary: [.polpacci], secondary: [], cam: Cam(az: 78, el: 9), rest: 1, frames: 30,
        pose: pose,
        props: { k, t in
            var q = Props()
            let h = k.pelvis.o
            var b = Build(); b.body(k)
            q.pad(V3(0, underside(b, x: 6, z: h.z + 2), h.z + 4), normal: V3(0, 1, 0), up: V3(0, 0, 1), halfLong: 15, halfWide: 17, thick: 4)
            let up = k.chest.r.columns.1, back = k.chest.pt(V3(0, 0, -12))
            q.pad(back, normal: k.chest.r.columns.2, up: up, halfLong: 26, halfWide: 14, thick: 3.5)
            let f = q.label()
            q.cap(V3(0, seatTop - 8, h.z), V3(0, 8, h.z), 3.2, label: f)
            q.cap(V3(0, 5, -50), V3(0, 5, ball.z + 18), 3.4, label: f)
            for z: Float in [-48, ball.z + 16] { q.cap(V3(-24, 4, z), V3(24, 4, z), 3, label: f) }
            for s: Float in [-1, 1] { q.cap(h + V3(s * 18, -12, 6), h + V3(s * 24, -4, 6), 1.4, label: f) }
            let n = sole(t), y = toe(t)
            let c = ball - n * 0.7 + y * 2
            q.box(c, V3(21, 1.3, 8), M3(columns: (V3(1, 0, 0), n, y)), round: 0.6)
            let pivot = V3(0, ball.y - 34, ball.z + 12)
            q.cap(c - n * 1.5, pivot, 2.6); q.cap(pivot, V3(0, 5, ball.z + 14), 3, label: f)
            return q
        },
        rules: [
            Rule("ginocchia quasi tese, sempre uguali", nil, 165...175) { $0.knee() },
            Rule("avampiede fermo sulla pedana (cm)", nil, 0...0.4) { o in length(o.s.lL.foot.pt(V3(0, 11, -Dim.ankleY)) - (ball + sole(o.t) * 0.8)) },
            Rule("in partenza caviglia flessa: punte verso di sé (gradi)", 0, -20 ... -8) { o in atan2(o.s.lL.foot.r.columns.1.z, o.s.lL.foot.r.columns.1.y) * 180 / .pi },
            Rule("in fondo caviglia estesa: punte lontane (gradi)", 1, 25...40) { o in atan2(o.s.lL.foot.r.columns.1.z, o.s.lL.foot.r.columns.1.y) * 180 / .pi },
            Rule("busto appoggiato allo schienale, fermo", nil, 10...18) { $0.trunk },
            Rule("schiena neutra", nil, -10...6) { $0.spine }
        ],
        covers: ["fx_calf_press"], feetMove: true, note: "ginocchia quasi tese (istruzioni del catalogo); il sedile scorre; fonte non letta")
}

private func potTreadmill() -> Move {
    let g = PotGait(stance: 0.6, front: 27, back: -34, strike: 18, off: -40,
        swing: [(0.70, V3(-30, 21, -45)), (0.81, V3(-4, 16, -10)), (0.91, V3(21, 14.5, 12))],
        hip: 92.4, bob: -3, pitch: 3, armBase: 0, armAmp: 20, elbow: 20)
    return Move(id: "walking_treadmill", title: "Camminata sul tapis roulant", primary: [.quadricipiti], secondary: [.polpacci, .glutei, .femorali], cam: Cam(az: 66, el: 12), frames: 30, loop: true,
        pose: potGaitPose(g),
        props: { _, _ in
            var q = Props()
            let f = q.label()
            q.box(V3(0, -2.6, 0), V3(26, 2, 74), round: 0.8)
            for s: Float in [-1, 1] {
                q.box(V3(s * 32, -4, 4), V3(5, 4.5, 80), round: 1.5, label: f)
                q.cap(V3(s * 34, 0, 72), V3(s * 34, 108, 80), 2.6, label: f)
                q.cap(V3(s * 34, 100, 79), V3(s * 34, 100, 56), 2.0, label: f)
            }
            q.box(V3(0, 114, 82), V3(34, 9, 3), round: 1.5, label: f)
            return q
        },
        rules: [
            Rule("un piede sempre a terra (cm)", nil, -0.5...1.2) { min(potSole($0, 1), potSole($0, -1)) },
            Rule("doppio appoggio al contatto del tallone (cm)", 0.02, -0.5...2.5) { max(potSole($0, 1), potSole($0, -1)) },
            Rule("braccio opposto alla gamba (cm)", 0, 8...50) { $0.s.R.grip.z - $0.s.L.grip.z },
            Rule("busto eretto", nil, 0...8) { $0.trunk },
            Rule("ginocchio d'appoggio quasi disteso a metà passo", 0.3, 160...180) { $0.knee(1) },
            Rule("ginocchio che si piega in volo", nil, 95...180) { $0.knee() },
            Rule("non si regge ai corrimano (cm fra mano e corrimano)", nil, 8...60) { o in 34 - abs(o.s.L.grip.x) + max(0, o.s.L.grip.y - 100) }
        ],
        covers: ["fx_walking_treadmill"], feetMove: true, note: "tecnica comune, fonte non letta")
}

/// Scala mobile: due gradini a ciclo; il piede d'appoggio scende col gradino, l'altro sale al gradino successivo.
private func potStairs(_ id: String, _ title: String, hold: Bool, covers: [String]) -> Move {
    let run: Float = 25, rise: Float = 20, base: Float = 24, st: Float = 0.6
    let z0: Float = 17
    func foot(_ f: Float) -> (Float, Float) {        // (avanti, altezza del gradino sotto la suola)
        if f <= st { return (z0 - run * 2 * f, base + 24 - rise * 2 * f) }
        let u = (f - st) / (1 - st)
        let a = (z0 - run * 2 * st, base + 24 - rise * 2 * st)
        return (lerp(a.0, z0, smooth01(u)), lerp(a.1, base + 24, smooth01(u * 1.6)) + 7 * sin(.pi * u))
    }
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, base + 8.2 + 82.6 + 1.2 * cos(4 * .pi * (t - 0.3)), -2); p.pitch = 6; p.lum = V3(-1, 0, 0); p.neck = V3(-4, 0, 0)
        p.legs { s in
            let f = foot(potFrac(t + (s > 0 ? 0 : 0.5)))
            return .ik(V3(s * 11, f.1 + Dim.ankleY, f.0 - 4), pole: V3(s * 0.06, 0, 1), toe: V3(s * 0.06, 0, 1))
        }
        let hy = p.root.y + 6
        p.arms { s in
            if hold { return .grip(V3(s * 34, hy, 17), pole: V3(s * 0.4, 0, -1)) }
            return .fk(dirS(-4 - s * 10 * cos(2 * .pi * t), out: 14, side: s), dirS(34 - s * 10 * cos(2 * .pi * t), out: 8, side: s))
        }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    let railY = base + 8.2 + 81.5 + 6
    return Move(id: id, title: title, primary: [.quadricipiti], secondary: [.polpacci, .glutei, .femorali], cam: Cam(az: 72, el: 10), rest: 0.1, frames: 30, loop: true,
        pose: pose,
        props: { _, t in
            var q = Props()
            let f = q.label()
            for i in -1...3 {
                let k = Float(i) - potFrac(t) * 2
                let z = z0 + run * k, top = base + 24 + rise * k
                if top < 4 || top > base + 56 { continue }
                q.box(V3(0, top - 2.2, z), V3(23, 2.0, run / 2 - 0.4), round: 0.6)
            }
            for s: Float in [-1, 1] {
                q.cap(V3(s * 36, railY, 2), V3(s * 36, railY, 36), 2.0, label: f)
                q.cap(V3(s * 36, railY, 36), V3(s * 36, 4, 56), 2.4, label: f)
                q.cap(V3(s * 36, 4, -36), V3(s * 36, 4, 58), 3.0, label: f)
            }
            return q
        },
        rules: [
            Rule("in appoggio la suola è sul gradino (cm)", 0.3, -0.5...0.5) { o in o.s.lL.an.y - Dim.ankleY - foot(0.3).1 },
            Rule("piede intero sul gradino, piatto", 0.3, -0.05...0.05) { $0.s.lL.foot.r.columns.1.y },
            Rule("gamba che spinge quasi distesa in basso", 0.58, 145...178) { $0.knee(1) },
            Rule("ginocchio piegato quando il piede arriva sul gradino alto", 0, 80...125) { $0.knee(1) },
            Rule("busto eretto, senza piegarsi sui corrimano", nil, 0...10) { $0.trunk },
            Rule("schiena neutra", nil, -10...6) { $0.spine },
            Rule("mani vicino ai corrimano (cm)", nil, 0...30) { o in length(o.s.L.grip - V3(36, railY, min(36, max(2, o.s.L.grip.z)))) }
        ],
        covers: covers, feetMove: true, note: "tecnica comune, fonte non letta")
}

private func potLegCurlProneBand() -> Move {
    func make(_ t: Float, _ y: Float) -> Pose {
        var p = Pose(); p.root = V3(0, y, 0); p.pitch = 90; p.lum = V3(-3, 0, 0); p.tho = V3(-2, 0, 0); p.neck = V3(-20, 0, 0)
        let a = rad(lerp(3, 112, smooth01(t)))
        let th = V3(0, 0, -1), sh = V3(0, sin(a), -cos(a)), foot = rad(lerp(4, 80, smooth01(t)))
        p.legs { s in .fk(th, sh, V3(0, sin(foot), -cos(foot))) }
        let k = solve(p)
        p.arms { s in let h = k.arm(s).sh; return .palm(V3(s * 8, 4.2, h.z + 24), pole: V3(s, 0.2, -0.2), hand: V3(-s * 0.9, 0, 0.45)) }
        return p
    }
    let y: Float = 11.5        // il bacino poggia sul tappetino
    let anchor = V3(0, 9, -150)
    let k0 = solve(make(0, y))
    return Move(id: "leg_curl_lying_band", title: "Leg curl con elastico", primary: [.femorali], secondary: [.polpacci], cam: Cam(az: 76, el: 14), rest: 1, frames: 30,
        pose: { make($0, y) },
        props: { k, _ in
            var q = Props()
            q.mat(z0: -100, z1: 100, half: 34)
            let f = q.label()
            q.cap(V3(anchor.x, 1.5, anchor.z), V3(anchor.x, 26, anchor.z), 2.6, label: f)
            q.box(V3(anchor.x, 1.5, anchor.z), V3(16, 1.5, 12), round: 0.8, label: f)
            for s: Float in [1, -1] {
                let l = k.leg(s), ax = normalize(l.an - l.kn), cuff = l.an - ax * 4
                q.torus(cuff, axis: ax, 4.9, 1.0)
                q.cable(anchor, cuff + normalize(anchor - cuff) * 4.9)
            }
            return q
        },
        rules: [
            Rule("partenza a gambe distese", 0, 170...180) { $0.knee() },
            Rule("talloni verso i glutei: flessione del ginocchio", 1, 60...80) { $0.knee() },
            Rule("bacino fermo a terra (cm)", nil, 0...0.3) { length($0.s.pelvis.o - k0.pelvis.o) },
            Rule("cosce ferme a terra (cm del ginocchio)", nil, 0...0.3) { length($0.s.lL.kn - k0.lL.kn) },
            Rule("anche distese", nil, 165...182) { $0.hip() },
            Rule("schiena neutra", nil, -10...8) { $0.spine },
            Rule("elastico in tensione: la caviglia si allontana dall'ancoraggio (cm)", 1, 25...80) { o in length(o.s.lL.an - anchor) - length(k0.lL.an - anchor) }
        ],
        covers: ["band_leg_curl"], feetMove: true, note: "ancoraggio dal lato dei piedi: solo così l'elastico resiste alla flessione (il testo del catalogo dice \"davanti\"); fonte non letta")
}

private func potGiroMacchine() -> [Move] {
    [potLegCurlProneBand(), potLegCurlSeatedBand(), potGhr(), potCalfPress(), potMonsterWalk(), potBridgeMarch(), potTreadmill(),
     potStairs("step_mill", "Step mill", hold: false, covers: ["fx_step_mill"]),
     potStairs("stair_climber", "Stair climber", hold: true, covers: ["fx_stairmaster"])]
}

// MARK: - giro 4: stacchi con elastico e al cavo, jerk, salti, addome a terra

private func potGiroVari() -> [Move] {
    var out: [Move] = []
    // stacco con l'elastico sotto i piedi
    let bd = PotPull(half: 12, out: 10, gx: 24, knee: 112, barY: 42, lead: 3, imp: .trap)
    var band = potStacco("deadlift_band", "Stacco con elastico", bd, az: 52, prim: [.femorali], sec: [.glutei, .schiena],
        rules: potPullRules(bd, knee: 90...125, trunk: 35...75), covers: ["band_deadlift"], note: "tecnica comune, fonte non letta")
    band.load = nil
    let bandZ: Float = 5
    band.props = { k, _ in
        var q = Props()
        q.cable(V3(-13, 0.6, bandZ), V3(13, 0.6, bandZ))
        for s: Float in [1, -1] {
            let g = k.arm(s).grip
            q.cable(V3(s * 13, 0.6, bandZ), V3(s * 16.5, 6, bandZ + 1)); q.cable(V3(s * 16.5, 6, bandZ + 1), g)
            q.cap(g - V3(0, 0, 5), g + V3(0, 0, 5), 1.6)
        }
        return q
    }
    out.append(band)
    // stacco al cavo basso
    let cd = PotPull(half: 12, out: 10, gx: 22, knee: 108, barY: 30, lead: 3)
    var cab = potStacco("deadlift_cable", "Stacco al cavo", cd, az: 66, prim: [.femorali], sec: [.glutei, .schiena],
        rules: potPullRules(cd, knee: 90...125, trunk: 40...75), covers: ["fx_cable_deadlifts"], note: "tecnica comune, fonte non letta")
    cab.load = nil
    cab.props = { k, _ in
        var q = Props()
        let g = (k.L.grip + k.R.grip) / 2, pl = V3(0, 9, 66)
        q.pulley(pl, column: V3(0, 0, 74), height: 60)
        q.cable(pl + V3(0, 0, -4), g)
        q.cap(g - V3(33, 0, 0), g + V3(33, 0, 0), 1.35)
        return q
    }
    out.append(cab)

    // jerk
    let jerk = PotLift(gx: 26)
    var dip = potLift("jerk_dip_squat", "Jerk dip squat", [PotL(t: 0, bar: .rack), PotL(t: 1, knee: 136, pitch: 2, bar: .rack)], jerk, az: 62,
        prim: [.quadricipiti], sec: [.glutei], rest: 1, frames: 24,
        rules: [Rule("flessione verticale: busto", 1, 0...8) { $0.trunk }, Rule("flessione breve: ginocchio", 1, 120...150) { $0.knee() }, Rule("in partenza in piedi", 0, 170...180) { $0.knee() },
                Rule("talloni a terra (cm)", nil, -0.3...0.4) { potSole($0, 1) }] + potRackRules(0) + potRackRules(1),
        covers: ["fx_jerk_dip_squat"], note: "tecnica comune, fonte non letta", feetMove: false, oneWay: false)
    dip.seconds = 1.2
    out.append(dip)
    out.append(potLift("squat_jerk", "Squat jerk", [PotL(t: 0, bar: .rack), PotL(t: 0.16, knee: 136, pitch: 2, bar: .rack), PotL(t: 0.30, knee: 176, pitch: 0, bar: .rack, toe: -28, neck: -10, over: 5),
                       PotL(t: 0.62, knee: 52, pitch: 30, bar: .over, neck: -8, over: 1), PotL(t: 0.70, knee: 52, pitch: 30, bar: .over, neck: -8, over: 1),
                       PotL(t: 0.85, knee: 95, pitch: 22, bar: .over, neck: -5), PotL(t: 1, knee: 176, pitch: 0, bar: .over, neck: 0)], jerk, az: 62,
        prim: [.quadricipiti], sec: [.spalle, .tricipiti, .glutei], rest: 0.66, frames: 40,
        rules: [Rule("dip verticale: busto", 0.16, 0...8) { $0.trunk }, Rule("spinta: ginocchio disteso", 0.30, 168...180) { $0.knee() },
                Rule("ricezione in squat basso (coscia, gradi)", 0.66, -5...40) { $0.thigh() }, Rule("in piedi alla fine", 1, 170...180) { $0.knee() }] + potOverRules(0.66) + potOverRules(1),
        covers: ["fx_squat_jerk"], note: "tecnica comune, fonte non letta"))

    // squat con salto e bilanciere sui trapezi
    let backBar = V3(0, 22.5, -9.9)
    let hop = potPhases(potSquatJump(h: 16))
    func loaded(_ t: Float) -> Pose {
        var p = hop(t)
        let k = solve(p), b = k.chest.pt(backBar)
        p.arms { s in .grip(b + V3(s * 33, 0, 0), pole: k.chest.dir(V3(s * 0.55, -1, -0.45))) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    out.append(Move(id: "jump_squat_barbell", title: "Squat con salto e bilanciere", primary: [.quadricipiti], secondary: [.glutei, .polpacci], cam: Cam(az: 58, el: 8), rest: 0.54, frames: 32, loop: true,
        pose: loaded, props: { k, _ in var q = Props(); q.barbell(k.chest.pt(backBar), half: 80, plate: 14, collar: 65.5); return q },
        rules: potJumpRules(load: 0.26, depth: -14...14, off: 0.40, fly: 0.54, air: 8...30, land: 0.80)
            + [Rule("asta appoggiata ai trapezi (cm)", nil, -0.3...0.3) { o in length(o.gripC - o.s.chest.pt(backBar)) }],
        covers: ["fx_weighted_jump_squat"], feetMove: true, note: "tecnica comune, fonte non letta"))

    out.append(potStar())
    out.append(potHurdle())
    out.append(potSupine("leg_raise_straight", "Sollevamento gambe", flutter: false, covers: ["fx_leg_lift"]))
    out.append(potSupine("flutter_kicks_low", "Battiti di gambe", flutter: true, covers: ["fx_flutter_kicks"]))
    return out
}

private func potStar() -> Move {
    // chiavi: (fase, (altezza del bacino, apertura 0-1, apertura delle braccia in gradi), punta)
    let keys: [(Float, V3, Float)] = [(0, V3(Dim.hipY - 0.8, 0, 7), 0), (0.24, V3(74, 0, 4), 0), (0.38, V3(Dim.hipY + 5, 0.25, 55), -35),
                                      (0.54, V3(Dim.hipY + 20, 1, 135), -30), (0.70, V3(Dim.hipY + 4, 0.25, 55), -30), (0.82, V3(75, 0, 14), 0), (1, V3(Dim.hipY - 0.8, 0, 7), 0)]
    func pose(_ t: Float) -> Pose {
        var i = 0
        while i < keys.count - 2, keys[i + 1].0 <= t { i += 1 }
        let a = keys[i], b = keys[i + 1], u = smooth01((t - a.0) / (b.0 - a.0))
        let v = lerp(a.1, b.1, u), toe = lerp(a.2, b.2, u)
        var p = Pose()
        let (z, y) = potPlant(0, toe)
        let pitch = max(0, Dim.hipY - 1 - v.x) * 1.3
        p.root = V3(0, v.x, -pitch * 0.35); p.pitch = pitch; p.lum = V3(-2, 0, 0); p.neck = V3(-pitch * 0.4, 0, 0)
        let x = lerp(9, 37, v.y)
        let air = max(0, v.x - (Dim.hipY - 0.8))
        let ay: Float = air > 0 ? max(y, v.x - (84.7 * 84.7 - pow(x - Dim.hipX, 2)).squareRoot()) : y
        p.legs { s in .ik(V3(s * x, ay, z), pole: V3(s * 0.15, 0, 1), toe: V3(s * 0.15, sin(rad(toe)), cos(rad(toe)))) }
        let arm = lerp(7, 135, smooth01((t - 0.08) / 0.46) * (1 - smooth01((t - 0.54) / 0.44)))
        p.arms { s in .fk(dirS(2, out: arm, side: s), dirS(5, out: arm + 2, side: s)) }
        return p
    }
    return Move(id: "star_jump", title: "Salto a stella", primary: [.quadricipiti], secondary: [.glutei, .polpacci, .spalle], cam: Cam(az: 20, el: 7), rest: 0.54, frames: 32, loop: true,
        pose: pose, rules: [
            Rule("piedi uniti in partenza (cm fra le caviglie)", 0, 14...22) { $0.s.lL.an.x - $0.s.lR.an.x },
            Rule("caricamento leggero: ginocchio", 0.24, 100...140) { $0.knee() },
            Rule("volo: piedi staccati da terra (cm)", 0.54, 15...40) { potLow($0) },
            Rule("gambe aperte a stella (cm fra le caviglie)", 0.54, 60...85) { $0.s.lL.an.x - $0.s.lR.an.x },
            Rule("gambe distese in volo", 0.54, 165...180) { $0.knee() },
            Rule("braccia a stella, sopra le spalle (gradi)", 0.54, 120...150) { $0.armLift() },
            Rule("braccia distese", nil, 165...180) { $0.elbow() },
            Rule("atterraggio ammortizzato", 0.82, 100...140) { $0.knee() },
            Rule("atterraggio: piedi a terra (cm)", 0.82, -0.5...0.6) { potHigh($0) },
            Rule("schiena neutra", nil, -10...8) { $0.spine }
        ], covers: ["fx_star_jump"], feetMove: true, note: "tecnica comune, fonte non letta")
}

private func potHurdle() -> Move {
    func k(_ t: Float, _ y: Float, _ z: Float, _ fz: Float, pitch: Float = 0, toe: Float = 0, lift: Float = 0, arm: Float = 3, bend: Float = 10, ease: PotEase = .both) -> PotK {
        potK(t, y: y, z: z, pitch: pitch, x: 10, fz: fz, toe: toe, lift: lift, arm: arm, bend: bend, ease: ease)
    }
    let keys = [k(0, 92, -52, -52), k(0.18, 70, -60, -52, pitch: 28, arm: -18, bend: 15),
                k(0.36, 101, -40, -52, pitch: 8, toe: -38, arm: 34, bend: 30, ease: .accel),
                k(0.56, 124, 0, 6, pitch: 16, toe: -8, lift: 72, arm: 58, bend: 40, ease: .line),
                k(0.74, 93, 42, 52, pitch: 8, toe: -28, arm: 30, bend: 30, ease: .line),
                k(0.86, 72, 40, 52, pitch: 26, arm: 25, bend: 20, ease: .decel), k(1, 92, 52, 52)]
    var m = potJump("hurdle_hop", "Salto sugli ostacoli", keys, az: 70, rest: 0.56, frames: 36, rules: [
        Rule("caricamento: ginocchio", 0.18, 90...140) { $0.knee() },
        Rule("spinta: ginocchio disteso", 0.36, 160...180) { $0.knee() },
        Rule("piedi sopra l'ostacolo (cm da terra)", 0.56, 38...90) { potLow($0) },
        Rule("ginocchia che salgono al petto: coscia (gradi)", 0.56, -25...50) { $0.thigh() },
        Rule("piedi uniti", nil, 14...24) { $0.s.lL.an.x - $0.s.lR.an.x },
        Rule("atterraggio ammortizzato", 0.86, 80...135) { $0.knee() },
        Rule("atterraggio: piedi a terra (cm)", 0.86, -0.5...0.6) { potHigh($0) },
        Rule("atterraggio oltre l'ostacolo (cm)", 1, 30...80) { $0.s.lL.an.z },
        Rule("schiena neutra", nil, -10...8) { $0.spine }
    ], covers: ["fx_hurdle_hops", "fx_front_cone_hops_or_hurdle_hops"], loop: false,
    props: { _, _ in
        var q = Props()
        for z: Float in [0, 104] {
            let l = q.label()
            q.box(V3(0, 29, z), V3(32, 2.6, 1.2), round: 0.8, label: l)
            for s: Float in [-1, 1] {
                q.cap(V3(s * 31, 1.4, z), V3(s * 31, 28, z), 1.4, label: l)
                q.cap(V3(s * 31, 1.4, z - 2), V3(s * 31, 1.4, z + 14), 1.4, label: l)
            }
        }
        return q
    })
    m.oneWay = true
    return m
}

/// Supino a terra, braccia lungo i fianchi: gambe tese che salgono insieme o battono alternate.
private func potSupine(_ id: String, _ title: String, flutter: Bool, covers: [String]) -> Move {
    func angleOf(_ t: Float, _ s: Float) -> Float { flutter ? 7 + 5.4 * s * sin(2 * .pi * t) : lerp(5, 89, smooth01(t)) }
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, 11, 0); p.pitch = -90; p.lum = V3(0, 0, 0); p.tho = V3(0, 0, 0); p.neck = V3(6, 0, 0)
        p.legs { s in
            let a = rad(angleOf(t, s)), d = V3(0, sin(a), cos(a))
            return .fk(d, d, V3(0, cos(a) * 0.6 + sin(a) * 0.8, cos(a) * 0.8 - sin(a) * 0.6))
        }
        let k = solve(p)
        p.arms { s in let h = k.arm(s).sh; return .palm(V3(s * 25, 3.4, h.z + 54), pole: V3(s, 0.6, 0), hand: V3(0, 0, 1)) }
        return p
    }
    var rules = [
        Rule("gambe tese", nil, 172...180) { $0.knee() },
        Rule("zona lombare a terra, schiena piatta", nil, -6...6) { $0.spine },
        Rule("bacino fermo (cm da terra al centro)", nil, 9...13) { $0.s.pelvis.o.y },
        Rule("braccia distese a terra", nil, 160...180) { $0.elbow() }
    ]
    if flutter {
        rules += [Rule("talloni sollevati di poco: il più basso (cm)", 0.25, 6...18) { $0.s.lR.an.y }, Rule("battito breve: dislivello fra i talloni (cm)", 0.25, 12...24) { $0.s.lL.an.y - $0.s.lR.an.y },
                  Rule("si alterna: dopo mezzo ciclo è più alto l'altro (cm)", 0.75, 12...24) { $0.s.lR.an.y - $0.s.lL.an.y }, Rule("talloni mai a terra (cm)", nil, 6...45) { min($0.s.lL.an.y, $0.s.lR.an.y) }]
    } else {
        rules += [Rule("in basso senza toccare terra (cm del tallone)", 0, 8...24) { $0.s.lL.an.y }, Rule("in alto gambe verticali (gradi dall'orizzontale)", 1, 82...92) { $0.thigh() }]
    }
    return Move(id: id, title: title, primary: [.addome], secondary: [.quadricipiti], cam: Cam(az: 72, el: 14), rest: flutter ? 0.25 : 0.6, frames: flutter ? 24 : 30, loop: flutter,
        pose: pose, props: { _, _ in var q = Props(); q.mat(z0: -80, z1: 96, half: 34); return q },
        rules: rules, covers: covers, feetMove: true, note: "tecnica comune, fonte non letta")
}

// MARK: - giro 4: balzi, salite sul box, affondi

/// Traslazione laterale dell'intera posa (bacino e piedi).
private func potShift(_ p: inout Pose, _ dx: Float) {
    p.root.x += dx
    func move(_ l: Leg) -> Leg { if case .ik(var a, let pl, let t) = l { a.x += dx; return .ik(a, pole: pl, toe: t) }; return l }
    p.legL = move(p.legL); p.legR = move(p.legR)
}
/// Come `potJump`, con lo spostamento laterale per chiave.
private func potHop(_ id: String, _ title: String, _ keys: [PotK], _ dx: [Float], az: Float = 30, frames: Int = 36, rest: Float, prim: [Mu] = [.quadricipiti], sec: [Mu] = [.glutei, .polpacci],
                    loop: Bool = false, oneWay: Bool = true, rules: [Rule], covers: [String], props: @escaping (Skel, Float) -> Props = { _, _ in Props() }) -> Move {
    let base = potPhases(keys)
    let pose: (Float) -> Pose = { t in
        var i = 0
        while i < keys.count - 2, keys[i + 1].t <= t { i += 1 }
        let u = max(0, min(1, (t - keys[i].t) / (keys[i + 1].t - keys[i].t)))
        var p = base(t); potShift(&p, lerp(dx[i], dx[i + 1], u)); return p
    }
    var m = Move(id: id, title: title, primary: prim, secondary: sec, cam: Cam(az: az, el: 9), rest: rest, frames: frames, loop: loop,
                 pose: pose, props: props, rules: rules + [Rule("schiena neutra", nil, -10...8) { $0.spine }], covers: covers, feetMove: true, note: "tecnica comune, fonte non letta")
    m.oneWay = oneWay
    return m
}
private func potCone(_ q: inout Props, _ x: Float, _ z: Float, h: Float = 22) {
    let l = q.label()
    q.box(V3(x, 0.8, z), V3(9, 0.8, 9), round: 0.5, label: l)
    for i in 0..<6 { let y = Float(i) * h / 6; q.cyl(V3(x, y, z), V3(x, y + h / 6, z), 7 - Float(i) * 1.05, round: 0.4, label: l) }
}
private func potLineX(_ x: Float) -> (Skel, Float) -> Props { { _, _ in var q = Props(); q.box(V3(x, 0.3, 0), V3(1.4, 0.3, 34), round: 0.2); return q } }
private func potLineZ(_ z: Float) -> (Skel, Float) -> Props { { _, _ in var q = Props(); q.box(V3(0, 0.3, z), V3(34, 0.3, 1.4), round: 0.2); return q } }
private func potBoxAt(_ q: inout Props, x: Float, z: Float, w: Float, d: Float, h: Float) { q.box(V3(x, h / 2, z), V3(w / 2, h / 2, d / 2), round: 1.2) }
/// Chiave con i due piedi indipendenti.
private func potK2(_ t: Float, y: Float, z: Float = 0, pitch: Float = 0, l: PotFootK, r: PotFootK, al: (Float, Float) = (3, 8), ar: (Float, Float) = (3, 8), out: Float = 8, ease: PotEase = .both) -> PotK {
    PotK(t: t, root: V3(0, y, z), pitch: pitch, l: l, r: r, hl: .fk(al.0, al.1, out), hr: .fk(ar.0, ar.1, out), ease: ease)
}

private func potGiroBalzi() -> [Move] {
    var out: [Move] = []
    // salti laterali sopra il cono, avanti e indietro
    func crouch(_ t: Float, ease: PotEase = .both) -> PotK { potK(t, y: 72, z: -9, pitch: 26, x: 9, arm: -12, bend: 15, ease: ease) }
    func off(_ t: Float) -> PotK { potK(t, y: 101, pitch: 6, x: 9, toe: -36, arm: 24, bend: 40, ease: .accel) }
    func fly(_ t: Float) -> PotK { potK(t, y: 122, pitch: 10, x: 9, fz: 6, toe: -14, lift: 46, arm: 30, bend: 55, ease: .line) }
    func down(_ t: Float) -> PotK { potK(t, y: 93, pitch: 8, x: 9, toe: -28, arm: 30, bend: 35, ease: .line) }
    let cone = [crouch(0), off(0.10), fly(0.21), down(0.32), crouch(0.42, ease: .decel), crouch(0.50), off(0.60), fly(0.71), down(0.82), crouch(0.92, ease: .decel), crouch(1)]
    out.append(potHop("lateral_cone_hop", "Salti laterali sui coni", cone, [43, 34, 0, -34, -43, -43, -34, 0, 34, 43, 43], az: 24, frames: 40, rest: 0.21, loop: true, oneWay: false, rules: [
        Rule("caricamento: ginocchio", 0, 95...145) { $0.knee() },
        Rule("spinta: ginocchio disteso", 0.10, 160...180) { $0.knee() },
        Rule("piedi sopra il cono (cm da terra)", 0.21, 28...60) { potLow($0) },
        Rule("atterraggio oltre il cono (cm)", 0.42, 25...45) { -$0.s.pelvis.o.x },
        Rule("atterraggio ammortizzato", 0.42, 95...145) { $0.knee() },
        Rule("atterraggio: piedi a terra (cm)", 0.42, -0.5...0.6) { potHigh($0) },
        Rule("piedi vicini (cm fra le caviglie)", nil, 14...22) { $0.s.lL.an.x - $0.s.lR.an.x }
    ], covers: ["fx_lateral_cone_hops"], props: { _, _ in var q = Props(); for z: Float in [-38, 0, 38] { potCone(&q, 0, z) }; return q }))

    // salto laterale sul box
    let box = [potK(0, y: 92, x: 10, arm: 3), potK(0.20, y: 68, z: -10, pitch: 30, x: 10, arm: -12, bend: 15),
               potK(0.34, y: 101, pitch: 6, x: 10, toe: -36, arm: 20, bend: 35, ease: .accel),
               potK(0.52, y: 134, z: -4, pitch: 14, x: 10, fz: 8, toe: -8, lift: 58, arm: 36, bend: 40, ease: .decel),
               potK(0.68, y: 106, z: -10, pitch: 28, x: 10, lift: 35, arm: 24, bend: 30, ease: .accel),
               potK(0.86, y: 128.4, x: 10, lift: 35, arm: 3), potK(1, y: 128.4, x: 10, lift: 35, arm: 3)]
    out.append(potHop("lateral_box_jump", "Salto laterale sul box", box, [34, 34, 24, -8, -26, -26, -26], az: 26, frames: 36, rest: 0.68, rules: [
        Rule("caricamento: ginocchio", 0.20, 85...135) { $0.knee() },
        Rule("spinta: ginocchio disteso", 0.34, 160...180) { $0.knee() },
        Rule("atterraggio: piedi interi sul box (cm dal piano)", 0.68, -0.5...0.6) { potHigh($0) - 35 },
        Rule("atterraggio a ginocchia piegate", 0.68, 90...140) { $0.knee() },
        Rule("in piedi sul box", 1, 165...180) { $0.knee() },
        Rule("piedi dentro il box (cm dal centro)", 1, 0...14) { abs(($0.s.lL.an.x + $0.s.lR.an.x) / 2 + 26) }
    ], covers: ["fx_lateral_box_jump"], props: { _, _ in var q = Props(); potBoxAt(&q, x: -28, z: 2, w: 44, d: 46, h: 35); return q }))

    // salto in lungo laterale
    let side = [potK(0, y: 92, x: 13), potK(0.22, y: 66, z: -12, pitch: 32, x: 13, arm: -16, bend: 15),
                potK(0.40, y: 100.8, pitch: 8, x: 13, toe: -34, arm: 24, bend: 30, ease: .accel),
                potK(0.57, y: 104, pitch: 12, x: 12, toe: -10, lift: 24, arm: 48, bend: 30, ease: .line),
                potK(0.74, y: 92, pitch: 10, x: 11, toe: -20, arm: 36, bend: 20, ease: .line),
                potK(0.85, y: 67, z: -12, pitch: 30, x: 11, arm: 24, bend: 15, ease: .decel), potK(1, y: 92, x: 11)]
    out.append(potHop("side_long_jump", "Salto in lungo laterale", side, [50, 56, 34, 0, -40, -48, -48], az: 16, frames: 36, rest: 0.57, rules: [
        Rule("caricamento: ginocchio", 0.22, 80...130) { $0.knee() },
        Rule("spinta: ginocchio disteso", 0.40, 160...180) { $0.knee() },
        Rule("volo: piedi staccati (cm)", 0.57, 12...40) { potLow($0) },
        Rule("spostamento di lato (cm)", 1, 80...130) { 50 - $0.s.pelvis.o.x },
        Rule("atterraggio ammortizzato", 0.85, 80...135) { $0.knee() },
        Rule("atterraggio: piedi a terra (cm)", 0.85, -0.5...0.6) { potHigh($0) }
    ], covers: ["fx_side_standing_long_jump"], props: potLineX(2)))

    // su una gamba: in avanti (sinistra d'appoggio, destra piegata dietro)
    func one(_ t: Float, _ y: Float, _ z: Float, pitch: Float = 8, toe: Float = 0, lift: Float = 0, arm: Float = 0, fz: Float = 0, ease: PotEase = .both) -> PotK {
        potK2(t, y: y, z: z, pitch: pitch, l: PotFootK(x: 7, z: z + fz, pitch: toe, lift: lift), r: PotFootK(x: 11, z: z - 30, pitch: -55, lift: lift + 24),
              al: (arm, 40), ar: (arm, 40), ease: ease)
    }
    let fwd = [one(0, 89, -50), one(0.22, 74, -55, pitch: 22, arm: -16, fz: 4), one(0.38, 100, -34, pitch: 10, toe: -36, arm: 24, fz: -16, ease: .accel),
               one(0.56, 110, 6, toe: -10, lift: 22, arm: 42, ease: .line), one(0.72, 92, 42, pitch: 12, toe: -16, arm: 24, fz: 6, ease: .line),
               one(0.84, 73, 46, pitch: 24, arm: 25, ease: .decel), one(1, 88, 50)]
    out.append(potHop("single_leg_hop", "Salto in avanti su una gamba", fwd, Array(repeating: 0, count: fwd.count), az: 70, frames: 36, rest: 0.56, rules: [
        Rule("caricamento: ginocchio d'appoggio", 0.22, 90...140) { $0.knee(1) },
        Rule("spinta: ginocchio disteso", 0.38, 160...180) { $0.knee(1) },
        Rule("volo (cm)", 0.56, 14...45) { potSole($0, 1) },
        Rule("atterraggio sullo stesso piede (cm)", 0.84, -0.5...0.6) { potSole($0, 1) },
        Rule("atterraggio a ginocchio piegato", 0.84, 90...140) { $0.knee(1) },
        Rule("l'altro piede non tocca mai terra (cm)", nil, 8...80) { potSole($0, -1) },
        Rule("ginocchio in linea con la punta (cm)", nil, 0...5) { abs($0.s.lL.kn.x - ($0.s.lL.hip.x + $0.s.lL.an.x) / 2) }
    ], covers: ["fx_single_leg_stride_jump", "fx_single_leg_hop_progression"], props: potLineZ(0)))
    // su una gamba: di lato e ritorno
    let lat = [one(0, 89, 0), one(0.16, 74, -5, pitch: 22, arm: -8, fz: 4), one(0.28, 100, 0, toe: -34, arm: 16, ease: .accel),
               one(0.40, 106, 0, toe: -10, lift: 17, arm: 30, ease: .decel), one(0.52, 92, 0, toe: -18, arm: 30, ease: .accel),
               one(0.66, 74, -5, pitch: 22, arm: 15, fz: 4, ease: .decel), one(1, 89, 0)]
    out.append(potHop("single_leg_lateral_hop", "Salto laterale su una gamba", lat, [26, 28, 16, -4, -22, -26, -26], az: 22, frames: 30, rest: 0.40, rules: [
        Rule("caricamento: ginocchio d'appoggio", 0.16, 90...140) { $0.knee(1) },
        Rule("spinta: ginocchio disteso", 0.28, 160...180) { $0.knee(1) },
        Rule("volo (cm)", 0.40, 9...35) { potSole($0, 1) },
        Rule("spostamento di lato (cm)", 1, 40...70) { 26 - $0.s.pelvis.o.x },
        Rule("atterraggio sullo stesso piede (cm)", 0.66, -0.5...0.6) { potSole($0, 1) },
        Rule("atterraggio a ginocchio piegato", 0.66, 90...140) { $0.knee(1) },
        Rule("l'altro piede non tocca mai terra (cm)", nil, 8...80) { potSole($0, -1) }
    ], covers: ["fx_single_leg_lateral_hop"], props: potLineX(0)))

    // balzo in avanti a piedi pari, senza rimbalzo
    let leap = [potK(0, y: 89, z: -46, fz: -46, arm: 3), potK(0.22, y: 74, z: -53, pitch: 28, fz: -46, arm: -16, bend: 15),
                potK(0.38, y: 101.8, z: -32, pitch: 14, fz: -46, toe: -38, arm: 24, bend: 25, ease: .accel),
                potK(0.56, y: 114, z: 2, pitch: 14, fz: 2, toe: -10, lift: 30, arm: 44, bend: 30, ease: .line),
                potK(0.72, y: 90, z: 36, pitch: 8, fz: 50, toe: -6, arm: 32, bend: 20, ease: .line),
                potK(0.84, y: 68, z: 36, pitch: 32, fz: 48, arm: 24, bend: 15, ease: .decel), potK(1, y: 91, z: 48, fz: 48)]
    out.append(potHop("quick_leap", "Balzo rapido", leap, Array(repeating: 0, count: leap.count), az: 72, frames: 34, rest: 0.56, rules: [
        Rule("caricamento: ginocchio", 0.22, 90...140) { $0.knee() },
        Rule("spinta: ginocchio disteso", 0.38, 160...180) { $0.knee() },
        Rule("spinta: anca distesa", 0.38, 160...180) { $0.hip() },
        Rule("volo (cm)", 0.56, 18...45) { potLow($0) },
        Rule("atterraggio ammortizzato", 0.84, 80...135) { $0.knee() },
        Rule("atterraggio: piedi a terra (cm)", 0.84, -0.5...0.6) { potHigh($0) },
        Rule("balzo in avanti (cm)", 1, 80...120) { $0.s.lL.an.z + 46 }
    ], covers: ["fx_quick_leap"], props: potLineZ(-20)))

    // scendi dal box e salta in avanti
    let H: Float = 32
    let drop = [potK2(0, y: 91 + H, z: -62, l: PotFootK(x: 11, z: -60, lift: H), r: PotFootK(x: 11, z: -60, lift: H)),
                potK2(0.16, y: 86 + H, z: -48, pitch: 6, l: PotFootK(x: 11, z: -24, pitch: -10, lift: H), r: PotFootK(x: 11, z: -60, lift: H)),
                potK2(0.29, y: 92, z: -24, pitch: 12, l: PotFootK(x: 11, z: -14, pitch: -20, lift: 4), r: PotFootK(x: 11, z: -30, pitch: -20, lift: H * 0.7), al: (-20, 20), ar: (-20, 20), ease: .accel),
                potK(0.40, y: 68, z: -18, pitch: 28, x: 11, fz: -12, arm: -8, bend: 15, ease: .decel),
                potK(0.51, y: 101, z: 4, pitch: 14, x: 11, fz: -12, toe: -38, arm: 16, bend: 25, ease: .accel),
                potK(0.66, y: 116, z: 40, pitch: 14, x: 11, fz: 42, toe: -10, lift: 30, arm: 44, bend: 30, ease: .line),
                potK(0.80, y: 90, z: 74, pitch: 8, x: 11, fz: 88, toe: -6, arm: 32, bend: 20, ease: .line),
                potK(0.90, y: 68, z: 74, pitch: 30, x: 11, fz: 86, arm: 24, bend: 15, ease: .decel), potK(1, y: 91, z: 86, x: 11, fz: 86)]
    out.append(potHop("depth_jump_long", "Salto in profondità e in lungo", drop, Array(repeating: 0, count: drop.count), az: 74, frames: 44, rest: 0.66, rules: [
        Rule("in partenza sul box (cm da terra)", 0, 31.5...33) { potLow($0) },
        Rule("si scende con un passo: un piede va avanti mentre l'altro resta sul box (cm)", 0.16, 25...60) { $0.s.lL.an.z - $0.s.lR.an.z },
        Rule("atterraggio a due piedi ammortizzato: ginocchio", 0.40, 80...135) { $0.knee() },
        Rule("atterraggio: piedi a terra (cm)", 0.40, -0.5...0.6) { potHigh($0) },
        Rule("salto in avanti: gambe distese alla spinta", 0.51, 160...180) { $0.knee() },
        Rule("volo (cm)", 0.66, 18...45) { potLow($0) },
        Rule("atterraggio finale ammortizzato", 0.90, 80...135) { $0.knee() },
        Rule("salto lungo dopo la caduta (cm)", 1, 80...130) { $0.s.lL.an.z + 12 }
    ], covers: ["fx_linear_depth_jump", "fx_depth_jump_leap"], props: { _, _ in var q = Props(); potBoxAt(&q, x: 0, z: -66, w: 56, d: 36, h: H); return q }))

    // step: su con un piede poi l'altro, giù uno alla volta
    let S: Float = 18
    func ft(_ z: Float, _ lift: Float, _ toe: Float = 0) -> PotFootK { PotFootK(x: 11, z: z, pitch: toe, lift: lift) }
    let floor = ft(-16, 0), up = ft(24, S)
    let step = [potK2(0, y: 91, z: -16, pitch: 3, l: floor, r: floor, al: (3, 70), ar: (3, 70)),
                potK2(0.12, y: 89, z: -8, pitch: 6, l: ft(8, 30, -8), r: floor, al: (-20, 70), ar: (25, 70)),
                potK2(0.25, y: 91, z: 4, pitch: 9, l: up, r: ft(-16, 0, -12), al: (-25, 70), ar: (30, 70)),
                potK2(0.37, y: 103, z: 16, pitch: 7, l: up, r: ft(4, 27, -10), al: (20, 70), ar: (-15, 70)),
                potK2(0.50, y: 111.4, z: 24, pitch: 3, l: up, r: up, al: (3, 70), ar: (3, 70)),
                potK2(0.62, y: 104, z: 17, pitch: 4, l: ft(6, 28, -15), r: up, al: (-20, 70), ar: (25, 70)),
                potK2(0.75, y: 92, z: 6, pitch: 6, l: ft(-16, 0, -10), r: up, al: (-25, 70), ar: (30, 70)),
                potK2(0.87, y: 89, z: -6, pitch: 5, l: floor, r: ft(2, 26, -10), al: (20, 70), ar: (-15, 70)),
                potK2(1, y: 91, z: -16, pitch: 3, l: floor, r: floor, al: (3, 70), ar: (3, 70))]
    out.append(potHop("step_aerobics", "Step aerobico", step, Array(repeating: 0, count: step.count), az: 68, frames: 36, rest: 0.25, sec: [.glutei, .polpacci], loop: true, oneWay: false, rules: [
        Rule("un piede sale: appoggio intero sullo step (cm dal piano)", 0.25, -0.5...0.6) { potSole($0, 1) - S },
        Rule("l'altro ancora a terra (cm)", 0.25, -0.5...3) { potSole($0, -1) },
        Rule("in cima: tutti e due sullo step (cm dal piano)", 0.50, -0.5...0.6) { potHigh($0) - S },
        Rule("in cima: gambe distese", 0.50, 165...180) { $0.knee() },
        Rule("giù con un piede alla volta: il primo a terra (cm)", 0.75, -0.5...3) { potSole($0, 1) },
        Rule("mentre l'altro è ancora sullo step (cm dal piano)", 0.75, -0.5...0.6) { potSole($0, -1) - S },
        Rule("busto eretto", nil, 0...12) { $0.trunk }
    ], covers: ["step_aerobics"], props: { _, _ in var q = Props(); potBoxAt(&q, x: 0, z: 30, w: 76, d: 36, h: S); return q }))

    // skip sul box: in aria si scambiano i piedi
    func on(_ t: Float, _ side: Float, ease: PotEase = .both) -> PotK {
        let a = PotFootK(x: 11, z: 26, lift: 26), b = PotFootK(x: 11, z: -18, pitch: -4)
        return potK2(t, y: 90, z: -2, pitch: 14, l: side > 0 ? a : b, r: side > 0 ? b : a, al: side > 0 ? (-30, 70) : (40, 70), ar: side > 0 ? (40, 70) : (-30, 70), ease: ease)
    }
    func swapAir(_ t: Float) -> PotK {
        potK2(t, y: 106, z: 0, pitch: 10, l: PotFootK(x: 11, z: 6, pitch: -20, lift: 36), r: PotFootK(x: 11, z: 6, pitch: -20, lift: 36), al: (5, 80), ar: (5, 80), ease: .decel)
    }
    let skip = [on(0, 1), on(0.14, 1), swapAir(0.32), on(0.5, -1, ease: .accel), on(0.64, -1), swapAir(0.82), on(1, 1, ease: .accel)]
    out.append(potHop("box_skip", "Skip sul box", skip, Array(repeating: 0, count: 7), az: 72, frames: 30, rest: 0, prim: [.femorali], sec: [.glutei, .quadricipiti, .polpacci], loop: true, oneWay: false, rules: [
        Rule("un piede sul box (cm dal piano)", 0, -0.5...0.6) { potSole($0, 1) - 26 },
        Rule("l'altro a terra (cm)", 0, -0.5...0.6) { potSole($0, -1) },
        Rule("in volo: tutti e due staccati, sopra il piano (cm)", 0.32, 28...45) { potLow($0) },
        Rule("piedi scambiati: ora sul box c'è l'altro (cm dal piano)", 0.5, -0.5...0.6) { potSole($0, -1) - 26 },
        Rule("e il primo a terra (cm)", 0.5, -0.5...0.6) { potSole($0, 1) },
        Rule("ginocchia mai rigide in appoggio", 0, 60...170) { $0.knee(-1) }
    ], covers: ["fx_box_skip"], props: { _, _ in var q = Props(); potBoxAt(&q, x: 0, z: 36, w: 50, d: 34, h: 26); return q }))

    // spostamenti laterali sul box
    func half(_ t: Float, _ side: Float, ease: PotEase = .both) -> PotK {     // side = +1: il piede destro è sul box
        let hi = PotFootK(x: 14, z: 0, lift: 24), lo = PotFootK(x: 14, z: 0)
        return potK2(t, y: 80, z: -12, pitch: 26, l: side > 0 ? lo : hi, r: side > 0 ? hi : lo, al: (30, 80), ar: (30, 80), ease: ease)
    }
    func overBox(_ t: Float) -> PotK {
        potK2(t, y: 102, z: -6, pitch: 16, l: PotFootK(x: 14, z: 0, pitch: -16, lift: 32), r: PotFootK(x: 14, z: 0, pitch: -16, lift: 32), al: (40, 80), ar: (40, 80), ease: .decel)
    }
    let shuf = [half(0, 1), half(0.14, 1), overBox(0.32), half(0.5, -1, ease: .accel), half(0.64, -1), overBox(0.82), half(1, 1, ease: .accel)]
    out.append(potHop("box_shuffle", "Spostamenti laterali sul box", shuf, [28, 28, 0, -28, -28, 0, 28], az: 18, frames: 30, rest: 0, loop: true, oneWay: false, rules: [
        Rule("un piede sul box (cm dal piano)", 0, -0.5...0.6) { potSole($0, -1) - 24 },
        Rule("l'altro a terra di fianco (cm)", 0, -0.5...0.6) { potSole($0, 1) },
        Rule("piede sopra il box, dentro il piano (cm dal centro)", 0, 0...18) { abs($0.s.lR.an.x) },
        Rule("in volo sopra il box (cm)", 0.32, 26...45) { potLow($0) },
        Rule("dall'altra parte: l'altro piede sul box (cm dal piano)", 0.5, -0.5...0.6) { potSole($0, 1) - 24 },
        Rule("postura bassa: busto inclinato", 0, 18...35) { $0.trunk }
    ], covers: ["fx_side_to_side_box_shuffle"], props: { _, _ in var q = Props(); potBoxAt(&q, x: 0, z: 3, w: 46, d: 36, h: 24); return q }))

    // spinta su una gamba: dal passo al ginocchio alto
    let lead = PotFootK(x: 9, z: 20)
    let push = [potK2(0, y: 86, z: 0, pitch: 8, l: lead, r: PotFootK(x: 10, z: -36, pitch: -46), al: (25, 80), ar: (-20, 80)),
                potK2(0.32, y: 66, z: -2, pitch: 14, l: lead, r: PotFootK(x: 10, z: -40, pitch: -60), al: (35, 80), ar: (-30, 80)),
                potK2(0.72, y: 92, z: 18, pitch: 3, l: lead, r: PotFootK(x: 10, z: 26, pitch: -20, lift: 42), al: (-30, 80), ar: (40, 80)),
                potK2(1, y: 92, z: 18, pitch: 3, l: lead, r: PotFootK(x: 10, z: 26, pitch: -20, lift: 42), al: (-30, 80), ar: (40, 80))]
    out.append(potHop("single_leg_push_off", "Spinta su una gamba", push, Array(repeating: 0, count: 4), az: 74, frames: 30, rest: 0.8, oneWay: false, rules: [
        Rule("si scende: ginocchio anteriore piegato", 0.32, 75...115) { $0.knee(1) },
        Rule("piede anteriore sempre a terra (cm)", nil, -0.3...0.5) { potSole($0, 1) },
        Rule("in alto gamba d'appoggio distesa", 0.72, 160...180) { $0.knee(1) },
        Rule("ginocchio posteriore portato in alto (coscia, gradi)", 0.72, -20...15) { $0.thigh(-1) },
        Rule("busto alto", nil, 0...18) { $0.trunk },
        Rule("braccio opposto al ginocchio che sale (cm)", 0.72, 15...80) { $0.s.R.grip.z - $0.s.L.grip.z }
    ], covers: ["fx_single_leg_push_off"]))

    // affondo indietro dal gradino, bilanciere sui trapezi
    let G: Float = 14
    let top = PotFootK(x: 10, z: 8, lift: G)
    let lk = [potK2(0, y: 91 + G, z: 9, pitch: 7, l: top, r: top), potK2(0.35, y: 86 + G, z: -12, pitch: 6, l: top, r: PotFootK(x: 10, z: -40, pitch: -40, lift: 14)),
              potK2(0.58, y: 85, z: -20, pitch: 7, l: top, r: PotFootK(x: 10, z: -66, pitch: -55)),
              potK2(1, y: 62, z: -26, pitch: 8, l: top, r: PotFootK(x: 10, z: -66, pitch: -62))]
    let backBar = V3(0, 22.5, -9.9)
    var lunge = potHop("step_back_lunge", "Affondo indietro dal gradino", lk, [0, 0, 0, 0], az: 66, frames: 30, rest: 1, sec: [.glutei, .femorali], oneWay: false, rules: [
        Rule("in piedi sul gradino (cm dal piano)", 0, -0.5...0.6) { potHigh($0) - G },
        Rule("piede anteriore fermo sul gradino (cm dal piano)", nil, -0.5...0.6) { potSole($0, 1) - G },
        Rule("in basso: ginocchio anteriore circa a 90 gradi", 1, 75...105) { $0.knee(1) },
        Rule("ginocchio posteriore vicino a terra (cm)", 1, 7...24) { $0.s.lR.kn.y },
        Rule("stinco anteriore quasi verticale", 1, 0...18) { $0.shin(1) },
        Rule("busto eretto", nil, 0...14) { $0.trunk },
        Rule("asta appoggiata ai trapezi (cm)", nil, -0.3...0.3) { o in length(o.gripC - o.s.chest.pt(backBar)) }
    ], covers: ["fx_elevated_back_lunge"], props: { k, _ in var q = Props(); potBoxAt(&q, x: 0, z: 10, w: 46, d: 32, h: G); q.barbell(k.chest.pt(backBar), half: 80, collar: 65.5); return q })
    lunge.load = 40; lunge.loadAt = { $0.chest.pt(backBar) }
    let lp = lunge.pose
    lunge.pose = { t in
        var p = lp(t)
        let k = solve(p), b = k.chest.pt(backBar)
        p.arms { s in .grip(b + V3(s * 33, 0, 0), pole: k.chest.dir(V3(s * 0.55, -1, -0.45))) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    out.append(lunge)
    return out
}

// MARK: - giro 4: macchine, slitta, manubrio, palla, equilibrio

/// Alzata con un attrezzo tenuto in mano, per chiavi: ginocchio, busto, posizione della mano.
private struct PotH { var t: Float, knee: Float, pitch: Float, hand: V3, pole: V3, toe: Float = 0, z: Float = 0 }
private func potHandLift(_ keys: [PotH], half: Float, out: Float, both: Bool, palm: Bool = false) -> (Float) -> Pose {
    return { t in
        var i = 0
        while i < keys.count - 2, keys[i + 1].t <= t { i += 1 }
        let a = keys[i], b = keys[i + 1], u = smooth01((t - a.t) / (b.t - a.t))
        var p = Pose()
        let pitch = lerp(a.pitch, b.pitch, u), toe = lerp(a.toe, b.toe, u)
        p.pitch = pitch; p.lum = V3(-2, 0, 0); p.neck = V3(-pitch * 0.35, 0, 0)
        let (z, y) = potPlant(0, toe), k = sin(rad(out)), c = cos(rad(out))
        p.legs { s in .ik(V3(s * half, y, z), pole: V3(s * k, 0, c), toe: V3(s * k * cos(rad(toe)), sin(rad(toe)), c * cos(rad(toe)))) }
        p.root = V3(0, 70, lerp(a.z, b.z, u)); p.kneeAngle(lerp(a.knee, b.knee, u))
        let h = lerp(a.hand, b.hand, u), pl = normalize(lerp(a.pole, b.pole, u))
        if both { p.arms { s in .grip(V3(s * h.x, h.y, h.z), pole: V3(s * pl.x, pl.y, pl.z)) } }
        else {
            p.armL = .grip(h, pole: pl)
            p.armR = .fk(dirS(pitch * 0.35, out: 24, side: -1), dirS(pitch * 0.35 + 14, out: 14, side: -1))
        }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func potDbSnatch() -> Move {
    let keys = [PotH(t: 0, knee: 70, pitch: 65, hand: V3(3, 10.8, 8), pole: V3(0.1, 0, -1), z: -24),
                PotH(t: 0.14, knee: 90, pitch: 62, hand: V3(4, 36, 11), pole: V3(0.3, 0, -1), z: -20),
                PotH(t: 0.28, knee: 134, pitch: 46, hand: V3(5, 63, 15), pole: V3(1, 0, -0.4), z: -16),
                PotH(t: 0.44, knee: 174, pitch: 2, hand: V3(9, 95, 17), pole: V3(1, 0.3, -0.3), toe: -30, z: 0),
                PotH(t: 0.58, knee: 150, pitch: 4, hand: V3(15, 128, 24), pole: V3(1, 0.1, -0.2), z: -3),
                PotH(t: 0.66, knee: 134, pitch: 8, hand: V3(17, 144.5, 29), pole: V3(1, -0.1, -0.2), z: -6),
                PotH(t: 0.74, knee: 118, pitch: 12, hand: V3(19, 163, 20), pole: V3(1, -0.2, -0.2), z: -8),
                PotH(t: 0.82, knee: 118, pitch: 10, hand: V3(19, 163, 2), pole: V3(1, 0, -0.3), z: -6),
                PotH(t: 1, knee: 176, pitch: 0, hand: V3(20, 204, 0), pole: V3(1, 0, -0.3), z: 0)]
    let base = potHandLift(keys, half: 27, out: 28, both: false)
    // nelle due ultime chiavi il braccio è teso sopra la spalla: la quota si ricava dalla spalla
    func pose(_ t: Float) -> Pose {
        var p = base(t)
        let w = smooth01((t - 0.58) / 0.30)
        if w > 0, case .grip(let g, let pl) = p.armL {
            let sh = solve(p).L.sh
            let reach = Dim.ua + Dim.fa + Dim.grip - 0.1, dx = 20 - sh.x
                let over = V3(20, sh.y + max(0, reach * reach - dx * dx - 1).squareRoot(), sh.z + 1)
            p.armL = .grip(lerp(g, over, w), pole: pl)
        }
        return p
    }
    var m = Move(id: "db_snatch_one_arm", title: "Snatch con manubrio", primary: [.spalle], secondary: [.glutei, .femorali, .quadricipiti, .schiena], cam: Cam(az: 40, el: 8), rest: 1, frames: 40,
        pose: pose,
        props: { k, _ in var q = Props(); q.dumbbell(k.L.grip, axis: V3(1, 0, 0), half: 11, r: 6.2); return q },
        rules: [
            Rule("in partenza manubrio a terra (cm da terra al centro)", 0, 6...12) { $0.s.L.grip.y },
            Rule("manubrio tra i piedi (cm dal centro)", 0, 0...8) { abs($0.s.L.grip.x) },
            Rule("braccio teso in partenza", 0, 165...180) { $0.elbow(1) },
            Rule("estensione completa: ginocchio", 0.44, 168...180) { $0.knee() },
            Rule("il manubrio sale vicino al corpo (cm davanti al torace)", 0.58, 8...30) { $0.onChest($0.s.L.grip).z },
            Rule("braccio bloccato sopra la testa", 1, 168...180) { $0.elbow(1) },
            Rule("in piedi alla fine", 1, 170...180) { $0.knee() },
            Rule("schiena neutra", nil, -12...8) { $0.spine }
        ], covers: ["db_snatch"], load: 16, loadAt: { $0.L.grip }, feetMove: true, note: "tecnica comune, fonte non letta")
    m.oneWay = true
    return m
}

/// Slitta: pattini, pianale con i dischi, montanti fino alle maniglie o al gancio.
private func potSled(_ q: inout Props, z: Float, post: Float) {
    let f = q.label()
    for s: Float in [-1, 1] { q.cap(V3(s * 24, 2.6, z - 26), V3(s * 24, 2.6, z + 30), 2.6, label: f) }
    q.box(V3(0, 6.5, z), V3(24, 1.8, 16), round: 0.6)
    let pl = q.label(); q.plateLabels.insert(pl)
    q.cyl(V3(0, 8.5, z), V3(0, 14, z), 15, round: 0.8, label: pl)
    q.cap(V3(0, 8, z), V3(0, 34, z), 2, label: f)
    if post > 34 { for s: Float in [-1, 1] { q.cap(V3(s * 18, 3, z - 18), V3(s * 18, post, z - 22), 2.4, label: f) } }
}

private func potBackwardDrag() -> Move {
    let g = PotGait(stance: 0.62, front: 14, back: -20, strike: 8, off: -30,
        swing: [(0.72, V3(-20, 18, -32)), (0.82, V3(-4, 17, -10)), (0.92, V3(10, 14, 4))],
        hip: 87, bob: -2, pitch: -4, armBase: 0, armAmp: 0, elbow: 20)
    let walk = potGaitPose(g)
    let hands: (Float) -> V3 = { s in V3(s * 14, 96, 30) }
    let pose: (Float) -> Pose = { t in
        var p = walk(1 - t)       // il passo al contrario: si cammina all'indietro, guardando la slitta
        p.tho = V3(0, 0, 0)
        p.arms { s in .grip(hands(s), pole: V3(s * 0.4, -0.3, -1)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    return Move(id: "sled_backward_drag", title: "Trascinamento all'indietro", primary: [.quadricipiti], secondary: [.polpacci, .glutei], cam: Cam(az: 68, el: 11), frames: 30, loop: true,
        pose: pose,
        props: { k, _ in
            var q = Props()
            potSled(&q, z: 120, post: 34)
            for s: Float in [1, -1] { let h = k.arm(s).grip; q.cable(h, V3(0, 34, 120)); q.cap(h - V3(4, 0, 0), h + V3(4, 0, 0), 1.6) }
            return q
        },
        rules: [
            Rule("un piede sempre a terra (cm)", nil, -0.5...1.2) { min(potSole($0, 1), potSole($0, -1)) },
            Rule("passi piccoli (cm fra le caviglie)", nil, 0...42) { abs($0.s.lL.an.z - $0.s.lR.an.z) },
            Rule("ginocchia leggermente flesse in appoggio", 0.7, 130...172) { $0.knee(1) },
            Rule("busto eretto", nil, 0...8) { $0.trunk },
            Rule("cinghia in tensione: mani lontane dall'attacco (cm)", nil, 90...130) { length($0.gripC - V3(0, 34, 120)) },
            Rule("schiena neutra", nil, -10...8) { $0.spine }
        ], covers: ["fx_backward_drag"], feetMove: true, note: "tecnica comune, fonte non letta")
}

private func potProwler() -> Move {
    let g = PotGait(stance: 0.55, front: 2, back: -52, strike: -14, off: -46,
        swing: [(0.66, V3(-50, 34, -58)), (0.80, V3(-22, 34, -30)), (0.91, V3(0, 22, -16))],
        hip: 83, bob: 2.5, pitch: 42, armBase: 0, armAmp: 0, elbow: 20)
    let run = potGaitPose(g)
    let hy: Float = 112
    let sh0 = solve(run(0)).L.sh
    let hz = sh0.z + max(0, 60 * 60 - (hy - sh0.y) * (hy - sh0.y) - (18 - sh0.x) * (18 - sh0.x)).squareRoot()
    let pose: (Float) -> Pose = { t in
        var p = run(t); p.tho = V3(0, 0, 0); p.neck = V3(-26, 0, 0)
        p.arms { s in .grip(V3(s * 18, hy, hz), pole: V3(s * 0.5, -1, -0.2)) }
        p.grips { _ in V3(0, 1, 0) }
        return p
    }
    return Move(id: "sled_prowler_sprint", title: "Sprint con prowler", primary: [.femorali], secondary: [.glutei, .polpacci, .quadricipiti], cam: Cam(az: 78, el: 9), frames: 24, loop: true,
        pose: pose,
        props: { k, _ in
            var q = Props()
            potSled(&q, z: hz + 22, post: hy + 14)
            return q
        },
        rules: [
            Rule("busto inclinato in avanti", nil, 35...52) { $0.trunk },
            Rule("braccia tese sulle maniglie", nil, 148...180) { $0.elbow() },
            Rule("piede avanzato: passi corti (cm fra le caviglie)", nil, 0...66) { abs($0.s.lL.an.z - $0.s.lR.an.z) },
            Rule("spinta: gamba dietro quasi distesa", 0.5, 140...178) { $0.knee(1) },
            Rule("piede d'appoggio a terra (cm)", 0.2, -0.5...0.8) { potSole($0, 1) },
            Rule("schiena neutra", nil, -10...8) { $0.spine }
        ], covers: ["fx_prowler_sprint"], feetMove: true, note: "tecnica comune, fonte non letta")
}

private func potBenchSprint() -> Move {
    let top: Float = 45
    let toe = normalize(V3(0, -0.9, 0.44))
    let hand = V3(19, top + 3.4, 78)
    func base(_ a: Float, _ z: Float) -> Pose {
        var p = Pose(); let d = V3(0, sin(rad(a)), cos(rad(a)))
        p.pitch = 90 - a; p.neck = V3(-10, 0, 0); p.lum = V3(0, 0, 0)
        let an = V3(0, 19, z)
        p.root = an + d * (Dim.sh + Dim.th - 0.6)
        p.legs { s in .ik(V3(s * 10, an.y, an.z), pole: V3(0, -d.z, d.y), toe: toe) }
        return p
    }
    var a: Float = 40, z: Float = -40
    for _ in 0..<30 { let k = solve(base(a, z)); z += (hand.z - k.L.sh.z) * 0.8; a += (hand.y + 54 - k.L.sh.y) * 0.25 }
    let rest = base(a, z)
    func pose(_ t: Float) -> Pose {
        var p = rest
        let an0 = V3(0, 19, z)
        p.legs { s in
            let w = max(0, s * sin(2 * .pi * t)), u = pow(w, 0.8)
            let an = lerp(V3(s * 10, an0.y, an0.z), V3(s * 10, 27, z + 52), u)
            let d = normalize(rest.root - an0)
            return .ik(an, pole: normalize(lerp(V3(0, -d.z, d.y), V3(0, -0.3, 1), u)), toe: slerpDir(toe, V3(0, -0.8, 0.6), u))
        }
        p.arms { s in .palm(V3(s * hand.x, hand.y, hand.z), pole: V3(s * 0.4, 0, -1), hand: V3(-s * 0.08, 0, 1)) }
        return p
    }
    return Move(id: "bench_mountain_sprint", title: "Sprint sulla panca", primary: [.quadricipiti], secondary: [.addome, .spalle], cam: Cam(az: 74, el: 11), rest: 0.25, frames: 20, loop: true,
        pose: pose,
        props: { _, _ in var q = Props(); q.bench(z0: hand.z - 22, z1: hand.z + 46, top: top); return q },
        rules: [
            Rule("braccia tese", nil, 160...180) { $0.elbow() },
            Rule("spalle sopra le mani (cm)", nil, -6...6) { $0.s.L.sh.z - $0.s.L.wr.z },
            Rule("corpo in linea con la gamba tesa (anca)", 0.25, 165...185) { $0.hip(-1) },
            Rule("ginocchio verso il petto (avanti al bacino, cm)", 0.25, 4...40) { $0.s.lL.kn.z - $0.s.pelvis.o.z },
            Rule("si alterna: poi l'altro (cm)", 0.75, 4...40) { $0.s.lR.kn.z - $0.s.pelvis.o.z },
            Rule("bacino fermo (cm)", nil, 0...0.3) { length($0.s.pelvis.o - rest.root) },
            Rule("schiena neutra", nil, -10...8) { $0.spine }
        ], covers: ["fx_bench_sprint"], feetMove: true, note: "tecnica comune, fonte non letta")
}

private func potHangingGoodMorning() -> Move {
    let backBar = V3(0, 22.5, -9.9)
    func pose(_ t: Float) -> Pose {
        var p = Pose(); potFeet(&p, half: 18, out: 12)
        let pitch = lerp(0, 74, t), knee: Float = 164
        p.pitch = pitch; p.lum = V3(-2, 0, 0); p.neck = V3(-pitch * 0.45, 0, 0)
        p.root = V3(0, 84, -pitch * 0.2)
        for _ in 0..<6 { p.kneeAngle(knee); p.balance(60, over: 4.5, at: { $0.chest.pt(backBar) }) }
        p.kneeAngle(knee)
        let k = solve(p), b = k.chest.pt(backBar)
        p.arms { s in .grip(b + V3(s * 33, 0, 0), pole: k.chest.dir(V3(s * 0.55, -1, -0.45))) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    let z0 = solve(pose(0.5)).chest.pt(backBar).z
    return Move(id: "good_morning_suspended", title: "Good morning con bilanciere sospeso", primary: [.femorali], secondary: [.glutei, .schiena], cam: Cam(az: 74, el: 9), rest: 1, frames: 28,
        pose: pose,
        props: { k, _ in
            var q = Props()
            let c = k.chest.pt(backBar)
            q.barbell(c, half: 80, collar: 65.5)
            let f = q.label()
            for s: Float in [-1, 1] {
                let end = V3(s * 74, c.y, c.z), top = V3(s * 74, 222, z0)
                q.cable(top + V3(0, 0, -1.2), end + V3(0, 0, -1.2)); q.cable(top + V3(0, 0, 1.2), end + V3(0, 0, 1.2))
                q.box(V3(s * 82, 113, z0 - 34), V3(3, 113, 3), round: 0.8, label: f)
                q.cap(V3(s * 82, 225, z0 - 34), top + V3(0, 3, 0), 2.4, label: f)
                q.box(V3(s * 82, 2.2, z0 - 30), V3(10, 2.2, 26), round: 0.8, label: f)
            }
            return q
        },
        rules: [
            Rule("in piedi in partenza: busto", 0, 0...6) { $0.trunk },
            Rule("busto inclinato in basso", 1, 62...85) { $0.trunk },
            Rule("ginocchia leggermente flesse e costanti", nil, 158...170) { $0.knee() },
            Rule("bacino indietro (cm dalla caviglia)", 1, -30 ... -10) { $0.s.pelvis.o.z },
            Rule("asta appoggiata ai trapezi (cm)", nil, -0.3...0.3) { o in length(o.gripC - o.s.chest.pt(backBar)) },
            Rule("schiena neutra", nil, -10...6) { $0.spine }
        ], covers: ["fx_hanging_bar_good_morning"], load: 60, loadAt: { $0.chest.pt(backBar) }, note: "tecnica comune, fonte non letta")
}

private func potSnatchBalance(_ id: String, _ title: String, half: Float, covers: [String]) -> Move {
    let backBar = V3(0, 22.5, -9.9)
    // (istante, ginocchio, busto, quota del braccio 0 = sui trapezi 1 = teso sopra la testa)
    let keys: [(Float, V3)] = [(0, V3(169, 0, 0)), (0.18, V3(142, 2, 0)), (0.30, V3(167, 1, 0.22)), (0.56, V3(42, 31, 1)), (0.70, V3(42, 31, 1)), (0.85, V3(100, 20, 1)), (1, V3(176, 0, 1))]
    func raw(_ t: Float) -> Pose {
        var i = 0
        while i < keys.count - 2, keys[i + 1].0 <= t { i += 1 }
        let a = keys[i], b = keys[i + 1], u = smooth01((t - a.0) / (b.0 - a.0)), v = lerp(a.1, b.1, u)
        var p = Pose(); potFeet(&p, half: half, out: 18)
        p.pitch = v.y; p.lum = V3(-2, 0, 0); p.neck = V3(-v.y * 0.3 + 6 * v.z, 0, 0); p.shrug = 3 * v.z
        p.root = V3(0, 70, 0); p.kneeAngle(v.x)
        func arms(_ p: inout Pose) {
            let k = solve(p), back = k.chest.pt(backBar), sh = k.L.sh
            let dx: Float = 41 - sh.x, reach = Dim.ua + Dim.fa + Dim.grip - 0.1
            let over = V3(0, sh.y + max(0, reach * reach - dx * dx - 9).squareRoot(), sh.z - 3)
            let c = lerp(back, over, v.z) + V3(0, 0, -7 * sin(.pi * v.z))
            p.arms { s in .grip(c + V3(s * 41, 0, 0), pole: k.chest.dir(V3(s * 0.8, -1 + 1.6 * v.z, -0.3))) }
            p.grips { _ in V3(1, 0, 0) }
        }
        for _ in 0..<12 {
            arms(&p)
            let k = solve(p), o = O(s: k, b: Build(), p: Props(), t: 0)
            p.root.z += (4.5 - o.com(50, o.gripC).z) * 0.85
        }
        arms(&p)
        return p
    }
    var m = Move(id: id, title: title, primary: [.quadricipiti], secondary: [.spalle, .glutei], cam: Cam(az: 66, el: 8), rest: 0.6, frames: 40,
        pose: raw,
        props: { k, _ in var q = Props(); q.barbell((k.L.grip + k.R.grip) / 2, half: 80, plate: 22.5, collar: 65.5); return q },
        rules: [
            Rule("in partenza asta dietro, sui trapezi (cm)", 0, -0.3...0.6) { o in length(o.gripC - o.s.chest.pt(backBar)) },
            Rule("presa molto larga / spalle", nil, 1.8...2.3) { $0.gripWidth },
            Rule("flessione breve e verticale: ginocchio", 0.18, 128...155) { $0.knee() },
            Rule("flessione verticale: busto", 0.18, 0...8) { $0.trunk },
            Rule("in squat profondo sotto l'asta (coscia, gradi)", 0.60, -5...42) { $0.thigh() },
            Rule("braccia bloccate in basso", 0.60, 168...180) { $0.elbow() },
            Rule("asta sopra il mesopiede in basso (cm dalla caviglia)", 0.60, -2...11) { $0.gripC.z },
            Rule("in piedi alla fine", 1, 170...180) { $0.knee() },
            Rule("braccia tese in alto alla fine", 1, 168...180) { $0.elbow() },
            Rule("talloni a terra (cm)", nil, -0.3...0.5) { potSole($0, 1) },
            Rule("schiena neutra", nil, -12...8) { $0.spine }
        ], covers: covers, load: 50, note: "tecnica comune, fonte non letta")
    m.oneWay = true
    return m
}

private func potShadow() -> Move {
    // colpi: diretto sinistro (avanti), diretto destro, gancio sinistro
    let keys: [(Float, V3)] = [(0, V3(0, 0, 0)), (0.14, V3(1, 0, 0)), (0.28, V3(0, 0, 0)), (0.46, V3(0, 1, 0)), (0.62, V3(0, 0, 0)), (0.80, V3(0, 0, 1)), (1, V3(0, 0, 0))]
    func pose(_ t: Float) -> Pose {
        var i = 0
        while i < keys.count - 2, keys[i + 1].0 <= t { i += 1 }
        let a = keys[i], b = keys[i + 1], w = lerp(a.1, b.1, smooth01((t - a.0) / (b.0 - a.0)))
        var p = Pose()
        let bounce = 1.5 * pow(sin(3 * .pi * t), 2)
        p.root = V3(0, 82 + bounce, -2 + 4 * (w.x + w.y)); p.pitch = 10; p.lum = V3(-1, 0, 0); p.neck = V3(-4, 0, 0)
        p.tho = V3(0, -14 * w.x + 30 * w.y - 26 * w.z, 0)
        p.legL = .ik(V3(14, Dim.ankleY + 1, 18), pole: V3(0.1, 0, 1), toe: V3(-0.1, -0.05, 1))
        p.legR = .ik(V3(-16, Dim.ankleY + 3.5 + 3 * w.y, -20), pole: V3(-0.4, 0, 1), toe: V3(-0.5, -0.22 - 0.1 * w.y, 0.85))
        let k = solve(p)
        func guardHand(_ s: Float) -> V3 { k.chest.pt(V3(s * 9, 27, 24)) }
        let jab = V3(5, k.L.sh.y - 2, k.L.sh.z + 58), cross = V3(1, k.R.sh.y - 2, k.R.sh.z + 58), hook = V3(-8, k.L.sh.y + 4, k.L.sh.z + 28)
        let hl = lerp(lerp(guardHand(1), jab, w.x), hook, w.z), hr = lerp(guardHand(-1), cross, w.y)
        p.armL = .grip(hl, pole: normalize(lerp(V3(0.3, -1, -0.1), V3(1, 0, -0.2), w.z)))
        p.armR = .grip(hr, pole: V3(-0.3, -1, -0.1))
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    return Move(id: "shadow_boxing", title: "Shadow boxing", primary: [.spalle], secondary: [.addome, .quadricipiti, .polpacci], cam: Cam(az: 58, el: 9), rest: 0.14, frames: 36, loop: true,
        pose: pose, rules: [
            Rule("guardia: pugni all'altezza del mento (cm rispetto al mento)", 0, -12...6) { $0.s.L.grip.y - $0.chin.y },
            Rule("gomiti vicini in guardia (cm dal fianco)", 0, -4...12) { abs($0.s.R.el.x) - 18 },
            Rule("diretto: braccio disteso ma non bloccato", 0.14, 140...176) { $0.elbow(1) },
            Rule("l'altra mano resta a protezione (cm sotto il mento)", 0.14, -12...8) { $0.s.R.grip.y - $0.chin.y },
            Rule("diretto destro: braccio disteso ma non bloccato", 0.46, 140...176) { $0.elbow(-1) },
            Rule("gancio: gomito a circa 90 gradi", 0.80, 70...120) { $0.elbow(1) },
            Rule("ginocchia flesse", nil, 110...172) { min($0.knee(1), $0.knee(-1)) },
            Rule("un piede avanti, i piedi non si incrociano (cm)", nil, 28...48) { $0.s.lL.an.z - $0.s.lR.an.z },
            Rule("schiena neutra", nil, -10...8) { $0.spine }
        ], covers: ["fx_shadow_boxing"], feetMove: true, note: "tecnica comune, fonte non letta")
}

private func potBalanceBoard() -> Move {
    let H: Float = 9
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let roll = 5 * sin(2 * .pi * t), c = V3(0, H, 0), m = rotZ(roll)
        func on(_ x: Float) -> V3 { c + m * V3(x, 1.4 + Dim.ankleY, 0) }
        let l = on(20), r = on(-20)
        p.legL = .ik(l, pole: V3(0.15, 0, 1), toe: m * V3(0.14, 0, 1))
        p.legR = .ik(r, pole: V3(-0.15, 0, 1), toe: m * V3(-0.14, 0, 1))
        p.root = V3(-sin(rad(roll)) * 8, H + 90, -3); p.pitch = 6; p.lum = V3(-1, 0, 0); p.neck = V3(-3, 0, 0)
        p.arms { s in .fk(dirS(18, out: 48 - s * roll * 2, side: s), dirS(38, out: 40 - s * roll * 2, side: s)) }
        return p
    }
    return Move(id: "balance_board", title: "Tavoletta propriocettiva", primary: [.polpacci], secondary: [.quadricipiti, .glutei], cam: Cam(az: 24, el: 12), rest: 0.25, frames: 30, loop: true,
        pose: pose,
        props: { _, t in
            var q = Props()
            let roll = 5 * sin(2 * .pi * t)
            q.box(V3(0, H, 0), V3(36, 1.4, 18), rotZ(roll), round: 1)
            q.cap(V3(0, 4.4, -12), V3(0, 4.4, 12), 4.4)
            return q
        },
        rules: [
            Rule("i bordi non toccano terra (cm)", nil, 3...9) { o in H - 36 * abs(sin(rad(5 * sin(2 * .pi * o.t)))) },
            Rule("ginocchia leggermente flesse", nil, 135...172) { $0.knee() },
            Rule("piedi alla larghezza delle spalle (cm fra le caviglie)", 0, 36...44) { $0.s.lL.an.x - $0.s.lR.an.x },
            Rule("busto centrato ed eretto", nil, 0...10) { $0.trunk },
            Rule("sguardo avanti", nil, 0...8) { $0.headTilt },
            Rule("schiena neutra", nil, -10...8) { $0.spine }
        ], covers: ["fx_balance_board"], feetMove: true, note: "tecnica comune, fonte non letta")
}

/// Macchina a leva o telaio con le maniglie ai lati: la traiettoria è quella dello stacco con maniglie.
private func potFrameDead(_ id: String, _ title: String, lever: Bool, covers: [String]) -> Move {
    let c = PotPull(half: 11, out: 8, gx: 29, knee: 100, barY: 38, imp: .trap)
    var m = potStacco(id, title, c, az: lever ? 58 : 44, prim: [.quadricipiti], sec: [.glutei, .femorali, .schiena],
        rules: potPullRules(c, knee: 85...120, trunk: 25...55), covers: covers, note: "tecnica comune, fonte non letta")
    if lever { m.load = nil }
    m.props = { k, _ in
        var q = Props()
        let g = (k.L.grip + k.R.grip) / 2, f = q.label()
        for s: Float in [-1, 1] {
            let h = V3(s * 29, g.y, g.z)
            q.cap(h - V3(0, 0, 8), h + V3(0, 0, 8), 1.6)
            if lever {
                let pivot = V3(s * 36, 36, -74), end = V3(s * 36, g.y - 4, g.z + 20)
                q.cap(pivot, end, 2.6)
                q.cap(h, V3(s * 36, g.y - 2, g.z + 6), 1.4)
                q.cap(V3(s * 36, 0, -74), pivot, 3.4, label: f)
                q.cap(V3(s * 36, 2.6, -90), V3(s * 36, 2.6, 30), 2.6, label: f)
                let pl = q.label(); q.plateLabels.insert(pl)
                q.cyl(V3(s * 41, end.y, end.z - 6), V3(s * 46, end.y, end.z - 6), 17, round: 0.8, label: pl)
            } else {
                let y = g.y - 26
                q.cap(h - V3(0, 0, 8), V3(s * 29, y, g.z - 8), 1.6, label: f); q.cap(h + V3(0, 0, 8), V3(s * 29, y, g.z + 8), 1.6, label: f)
                q.cap(V3(s * 29, y, g.z - 34), V3(s * 29, y, g.z + 34), 2.6, label: f)
                let pl = q.label(); q.plateLabels.insert(pl)
                q.cyl(V3(s * 36, y, g.z), V3(s * 41, y, g.z), 12, round: 0.8, label: pl)
                q.cap(V3(s * 29, y, g.z), V3(s * 48, y, g.z), 2.0, label: f)
            }
        }
        return q
    }
    return m
}

private func potSmithStiff() -> Move {
    func make(_ pitch: Float, _ t: Float, _ zBar: Float) -> Pose {
        var p = Pose(); potFeet(&p, half: 10, out: 8)
        let knee = lerp(174, 168, smooth01(t * 2.2))
        p.pitch = pitch; p.lum = V3(-2, 0, 0); p.neck = V3(-min(pitch, 80) * 0.25, 0, 0)
        p.root = V3(0, Dim.hipY - 3, -pitch * 0.2); p.kneeAngle(knee)
        func grip() {
            let g = potHang(p, gx: 20, xs: potSpan(0, 24), minZ: 1)
            p.arms { s in .grip(g + V3(s * 20, 0, 0), pole: V3(s * 0.5, 0, -1)) }; p.grips { _ in V3(1, 0, 0) }
        }
        for _ in 0..<10 { grip(); let g = (solve(p).L.grip + solve(p).R.grip) / 2; p.root.z += (zBar - g.z) * 0.8; p.kneeAngle(knee) }
        grip()
        return p
    }
    func build(_ zBar: Float) -> (Float) -> Pose {
        var a: Float = 40, b: Float = 112
        for _ in 0..<9 { let m = (a + b) / 2; if solve(make(m, 1, zBar)).L.grip.y > 36 { a = m } else { b = m } }
        let bottom = (a + b) / 2
        return { t in make(bottom * t, t, zBar) }
    }
    let zBar: Float = 11
    let pose = build(zBar)
    return Move(id: "stiff_leg_deadlift_smith", title: "Stacco a gambe tese al multipower", primary: [.femorali], secondary: [.glutei, .schiena], cam: Cam(az: 74, el: 9), rest: 1, frames: 26,
        pose: pose,
        props: { k, _ in
            var q = Props()
            let g = (k.L.grip + k.R.grip) / 2
            q.barbell(g, half: 80, plate: 17, collar: 65.5)
            let f = q.label()
            for s: Float in [-1, 1] {
                q.box(V3(s * 58, 102, zBar - 3.5), V3(1.8, 102, 1.8), round: 0.6, label: f)
                q.box(V3(s * 58, 2, zBar), V3(3, 2, 30), round: 0.8, label: f)
            }
            return q
        },
        rules: [
            Rule("ginocchia appena flesse e quasi costanti", nil, 165...176) { $0.knee() },
            Rule("l'asta scorre in verticale sulle guide (cm)", nil, -0.5...0.5) { $0.gripC.z - zBar },
            Rule("asta vicina alle gambe (cm)", nil, -0.3...6) { potAir($0, $0.gripC, 24) },
            Rule("braccia tese", nil, 170...180) { $0.elbow() },
            Rule("in piedi in partenza: busto", 0, 0...8) { $0.trunk },
            Rule("busto in basso", 1, 65...105) { $0.trunk },
            Rule("schiena neutra", nil, -10...6) { $0.spine }
        ], covers: ["fx_smith_machine_stiff_legged_deadlift"], note: "tecnica comune, fonte non letta")
}

private func potGiroAltri() -> [Move] {
    [potDbSnatch(), potBackwardDrag(), potProwler(), potBenchSprint(), potHangingGoodMorning(),
     potSnatchBalance("snatch_balance", "Snatch balance", half: 18, covers: ["fx_snatch_balance"]),
     potSnatchBalance("heaving_snatch_balance", "Heaving snatch balance", half: 13, covers: ["fx_heaving_snatch_balance"]),
     potShadow(), potBalanceBoard(),
     potFrameDead("leverage_deadlift", "Stacco alla macchina a leva", lever: true, covers: ["fx_leverage_deadlift"]),
     potFrameDead("rickshaw_deadlift", "Stacco con rickshaw", lever: false, covers: ["fx_rickshaw_deadlift"]),
     potSmithStiff()]
}

private func potenzaGiro4() -> [Move] { potGiroStacchi() + potGiroOlimpici() + potGiroMacchine() + potGiroVari() + potGiroBalzi() + potGiroAltri() }
