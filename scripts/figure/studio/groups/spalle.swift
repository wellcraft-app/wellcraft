import Foundation
import simd

// Gruppo spalle: spinte sopra la testa, alzate, thruster, swing, trasporti e altri gesti a corpo intero.
// Funzioni con parametri; ogni variante è una figura a sé.

let groupMoves: [Move] = spPresses() + spRaises() + spPower() + spCarries() + spOther() + spExtra() + spThird() + spFourth()

private let spReach: Float = Dim.ua + Dim.fa + Dim.grip - 0.12
private let spNoSource = "Tecnica comune, fonte non letta"

// MARK: - misure

/// Aria fra le teste dei manubri (bordo compreso, non solo l'asse) e busto, testa e cosce.
private func spDbGap(_ o: O, sides: [Float] = [1, -1], half: Float = 12, r: Float = 6) -> Float {
    var m: Float = 1e4
    for s in sides {
        let a = o.s.arm(s), u = a.hand.r.columns.0, x = perp(V3(0, 1, 0), u, V3(0, 0, 1)), z = cross(u, x)
        for e: Float in [-1, 1] { for d: Float in [half - 6, half - 3, half] {
            let c = a.grip + u * (e * d)
            for i in 0..<12 { let q = Float(i) * .pi / 6; m = min(m, bodyDist(o.b, c + (x * cos(q) + z * sin(q)) * r, groups: [G.torso, G.head, G.tL, G.tR])) }
        } }
    }
    return m
}
/// Aria fra l'asta (in tutta la semipresa) e le parti indicate.
private func spBarGap(_ o: O, _ c: V3, _ g: Set<Int32>, half: Float = 30) -> Float { (-20...20).map { bodyDist(o.b, c + V3(Float($0) / 20 * half, 0, 0), groups: g) }.min()! - 1.35 }
/// Aria fra una palla o un disco (centro, raggio) e busto, testa, cosce.
private func spBallGap(_ o: O, _ c: V3, _ r: Float) -> Float { bodyDist(o.b, c, groups: [G.torso, G.head, G.tL, G.tR]) - r }
/// Angolo del braccio (spalla-mano) nel piano sagittale: 0 = giù, 90 = avanti, 180 = su.
private func spArmSag(_ o: O, _ s: Float = 1) -> Float { let a = o.s.arm(s), d = a.grip - a.sh; return atan2(d.z, -d.y) * 180 / .pi }

// MARK: - corpo

/// In piedi: piedi alla larghezza dei fianchi, busto eretto, spalle sopra il mesopiede.
private func spStand(half: Float = 11, out: Float = 10, z: Float = 3, soft: Float = 0.7) -> Pose {
    var p = Pose(); p.stand(half: half, out: out, soft: soft); p.root.z = z
    p.lum = V3(-1, 0, 0); p.tho = V3(-1, 0, 0)
    return p
}
private let spSeatTop: Float = 45
/// Seduto: bacino sul sedile, piedi piatti davanti.
private func spSeated(recline: Float = -3) -> Pose {
    var p = Pose()
    p.root = V3(0, spSeatTop + 9.3, 0); p.pitch = recline; p.lum = V3(-3, 0, 0); p.tho = V3(0, 0, 0); p.neck = V3(-recline, 0, 0)
    p.legs { s in .ik(V3(s * 19, Dim.ankleY, 40), pole: V3(s * 0.25, 1, 0.6), toe: V3(s * 0.25, 0, 1)) }
    return p
}
/// Posizione del piano dello schienale: tocca il dorso alto (misurato sul corpo).
private func spBackZ(_ p: Pose) -> (z: Float, y: Float, tilt: Float) {
    let k = solve(p); var b = Build(); b.body(k)
    let tilt = p.pitch
    let up = V3(0, cos(rad(tilt)), sin(rad(tilt))), n = V3(0, -sin(rad(tilt)), cos(rad(tilt)))
    let mid = k.chest.pt(V3(0, 4, 0))
    var back: Float = 0
    for h: Float in stride(from: -20, through: 14, by: 2) { for x: Float in [-9, 0, 9] {
        var d: Float = -30
        while d < 0, bodyDist(b, mid + up * h + n * d + V3(x, 0, 0), groups: [G.torso]) > 0 { d += 0.1 }
        back = min(back, d)
    } }
    let face = mid + n * (back + 0.5)
    return (face.z, face.y, tilt)
}
private func spSeat(_ q: inout Props, back: (z: Float, y: Float, tilt: Float)?) {
    q.bench(z0: -16, z1: 24, top: spSeatTop)
    guard let b = back else { return }
    let up = V3(0, cos(rad(b.tilt)), sin(rad(b.tilt))), n = V3(0, -sin(rad(b.tilt)), cos(rad(b.tilt)))
    let c = V3(0, b.y, b.z)
    q.pad(c - up * 4, normal: n, up: up, halfLong: 25, halfWide: 12)
    q.cap(c - n * 6 - up * 25, V3(0, spSeatTop - 9, -16), 2.2)
}
/// Il bacino deve poggiare sul sedile (cm: negativo = affonda).
private let spSeatRule = Rule("bacino sul sedile (cm)", nil, -1.8...0.6) { underside($0.b, x: 7, z: $0.s.pelvis.pt(V3(0, -2, 0)).z) - spSeatTop }
private func spBackRule(_ back: (z: Float, y: Float, tilt: Float)) -> Rule {
    Rule("dorso contro lo schienale (cm d'aria)", nil, -1.5...1.0) { o in
        let up = V3(0, cos(rad(back.tilt)), sin(rad(back.tilt))), c = V3(0, back.y, back.z)
        var m: Float = 1e4
        for h: Float in stride(from: -20, through: 14, by: 2) { for x: Float in [-9, 0, 9] { m = min(m, bodyDist(o.b, c + up * h + V3(x, 0, 0), groups: [G.torso])) } }
        return m
    }
}

// MARK: - spinte sopra la testa

private enum SpTool { case dumbbells, neutral, arnold, kettlebells }
private enum SpMode { case both, right, alternate, seesaw }

/// Altezza della spinta per il lato s nell'istante t (0 = in basso, 1 = braccio disteso).
private func spPhase(_ mode: SpMode, _ s: Float, _ t: Float) -> Float {
    // le varianti a un lato per volta si leggono avanti e indietro: a t = 0 spinge la destra, a t = 1 la sinistra
    switch mode {
    case .both: return t
    case .right: return s < 0 ? t : 0
    case .alternate: let x = max(0, s < 0 ? 1 - 2 * t : 2 * t - 1); return lerp(x, smooth01(x), 0.5)
    case .seesaw: return s < 0 ? 1 - t : t
    }
}

/// Posizione di mano, gomito, asse della presa e direzione della kettlebell per una spinta. `a` 0...1.
private func spPressArm(_ k: Skel, _ s: Float, _ a: Float, _ tool: SpTool) -> (hand: V3, pole: V3, axis: V3, bell: V3) {
    let sh = k.arm(s).sh
    let start: V3, endX: Float, endZ: Float
    var mid = V3(0, 0, 0)
    switch tool {
    case .dumbbells: start = V3(s * 39, 33, 6); endX = 15; endZ = 1.5
    case .neutral: start = V3(s * 26, 29, 13); endX = 17; endZ = 1.5; mid = V3(0, 0, 2)
    case .arnold: start = V3(s * 13, 27, 20); endX = 15; endZ = 1.5; mid = V3(s * 11, -2, 2)
    case .kettlebells: start = V3(s * 13, 20, 15); endX = 19; endZ = 0; mid = V3(s * 9, -3, 4)
    }
    let from = k.chest.pt(start)
    let top = V3(s * endX, 0, k.chest.pt(V3(0, 20.5, -1)).z + endZ)
    let topSh = k.chest.pt(V3(s * (Dim.shX - 1.5), 25, -1))
    let dx = top.x - topSh.x, dz = top.z - topSh.z
    let end = V3(top.x, topSh.y + (spReach * spReach - dx * dx - dz * dz).squareRoot(), top.z)
    var hand = lerp(from, end, a)
    hand.x = lerp(from.x, end.x, a * a)
    hand += k.chest.dir(mid) * sin(.pi * min(1, a * 1.1))
    let p0: V3, p1 = V3(s * 0.75, -0.25, 0.55)
    switch tool {
    case .dumbbells: p0 = V3(s * 0.7, -1, 0.15)
    case .neutral: p0 = V3(s * 0.3, -1, 0.55)
    case .arnold: p0 = V3(s * 0.05, -1, 0.45)
    case .kettlebells: p0 = V3(s * 0.15, -1, 0.1)
    }
    let pole = k.chest.dir(slerpDir(p0, p1, smooth01(a)))
    var axis: V3
    switch tool {
    case .dumbbells: axis = V3(1, 0, 0)
    case .neutral: axis = V3(0, 0, 1)
    case .arnold: let q = .pi * smooth01(a * 1.25); axis = V3(cos(q), 0, sin(q) * s)
    case .kettlebells: axis = slerpDir(V3(0.35 * s, -0.2, 1), V3(1, 0, 0.3 * s), smooth01(a))
    }
    let bell = slerpDir(V3(s * 0.75, -0.55, -0.2), V3(s * 0.55, -0.6, -0.6), smooth01(a))
    _ = sh
    return (hand, pole, k.chest.dir(axis), k.chest.dir(bell))
}

private func spPress(_ id: String, _ title: String, _ tool: SpTool, _ mode: SpMode, seated: Bool = false, covers: [String]) -> Move {
    let base: () -> Pose = seated ? { spSeated() } : { spStand(half: 11, out: 10, z: 3) }
    let back = seated ? spBackZ(base()) : nil
    let sides: [Float] = mode == .right ? [-1] : [1, -1]
    let loaded: [Float] = sides
    let kb = tool == .kettlebells
    func pose(_ t: Float) -> Pose {
        var p = base()
        let k = solve(p)
        for s in [Float(1), -1] {
            if mode == .right && s > 0 {
                // mano libera sul fianco
                let h = k.pelvis.pt(V3(17.5, 10, 0))
                p.armL = .grip(h, pole: V3(1, 0, -0.35)); p.gripAxisL = V3(0, 0, 1)
                continue
            }
            let a = spPressArm(k, s, spPhase(mode, s, t), tool)
            if s > 0 { p.armL = .grip(a.hand, pole: a.pole); p.gripAxisL = a.axis } else { p.armR = .grip(a.hand, pole: a.pole); p.gripAxisR = a.axis }
        }
        return p
    }
    let one = mode == .alternate || mode == .seesaw
    let topT: Float = one ? 0 : 1
    let botT: Float = mode == .alternate ? 0.5 : mode == .seesaw ? 1 : 0
    let work: Float = -1            // lato destro
    var rules: [Rule] = [
        Rule("gomito piegato in partenza", botT, 28...100) { $0.elbow(work) },
        Rule("braccio disteso in alto", topT, 165...180) { $0.elbow(work) },
        Rule("mano sopra la spalla, scarto avanti-indietro (cm)", topT, -5...6) { $0.s.arm(work).grip.z - $0.s.arm(work).sh.z },
        Rule("mano sopra la testa (cm)", topT, 10...60) { $0.s.arm(work).grip.y - $0.s.head.pt(V3(0, 26, 0)).y },
        Rule("avambraccio dalla verticale in partenza", botT, 0...(kb ? 40 : tool == .arnold ? 30 : 22)) { $0.forearm(work) },
        Rule("schiena neutra, senza inarcare", nil, -12...6) { $0.spine },
        Rule("busto eretto", nil, 0...8) { $0.trunk }
    ]
    if kb {
        rules.append(Rule("kettlebell fuori da busto e testa (cm)", nil, -1.0...200) { o in
            sides.map { s in let a = o.s.arm(s); let d = a.hand.r.columns.0; _ = d
                let k = o.s.chest.dir(slerpDir(V3(s * 0.75, -0.55, -0.2), V3(s * 0.55, -0.6, -0.6), smooth01(spPhase(mode, s, o.t))))
                return spBallGap(o, a.grip + k * 17, 9.5) }.min()! })
    } else {
        rules.append(Rule("manubri fuori da busto e testa (cm)", nil, -0.6...200) { spDbGap($0, sides: loaded) })
    }
    if seated { rules.append(spSeatRule); rules.append(spBackRule(back!)) }
    var m = Move(id: id, title: title, primary: [.spalle], secondary: [.tricipiti], cam: Cam(az: tool == .arnold || kb ? 36 : 30, el: 9), rest: one ? 0 : 0.55, frames: one ? 36 : 28,
        pose: pose,
        props: { k, t in
            var q = Props()
            if seated { spSeat(&q, back: back) }
            for s in sides {
                if kb {
                    let a = spPhase(mode, s, t)
                    let bell = k.chest.dir(slerpDir(V3(s * 0.75, -0.55, -0.2), V3(s * 0.55, -0.6, -0.6), smooth01(a)))
                    q.kettlebell(k.arm(s).grip, down: bell, axis: k.arm(s).hand.r.columns.0)
                } else { q.dumbbell(k.arm(s).grip, axis: k.arm(s).hand.r.columns.0, half: 12, r: 6) }
            }
            return q
        },
        rules: rules, covers: covers, load: seated ? nil : (kb ? 16 : 14), note: spNoSource)
    if mode == .right { m.cam = Cam(az: -32, el: 9) }
    return m
}

/// Lento avanti con bilanciere: asta dalle clavicole, gira attorno al viso, torna sopra spalle e mesopiede.
private func spBarPose(_ u: Float, base: Pose, frontHalf: Float = 28.5) -> (Pose, V3) {
    var p = base
    p.protract = lerp(-3, 0, smooth01(u * 1.5)); p.shrug = lerp(-1, 1.5, smooth01(u))
    // la testa si scosta indietro mentre l'asta passa davanti al viso, poi torna sotto
    let away = sin(.pi * smooth01(u / 0.85))
    p.neck.x += -9 * away
    let k = solve(p)
    let start = k.chest.pt(V3(0, 23.6, 7.6))
    let sh = k.chest.pt(V3(Dim.shX - 1.8, 26.3, -1))
    let dx = frontHalf - sh.x
    let end = V3(0, sh.y + (spReach * spReach - dx * dx).squareRoot(), sh.z + 0.5)
    let y = lerp(start.y, end.y, u)
    let face = k.chest.pt(V3(0, 40, 13.6)).z
    var z = lerp(start.z, face, smooth01(u / 0.2))
    z = lerp(z, end.z, smooth01((u - 0.5) / 0.45))
    let bar = V3(0, y, z)
    let pole = slerpDir(V3(0.1, -1, 0.15), V3(0.75, -0.2, 0.55), smooth01(u))
    p.arms { s in .grip(bar + V3(s * frontHalf, 0, 0), pole: V3(s * pole.x, pole.y, pole.z)) }
    p.grips { _ in V3(1, 0, 0) }
    return (p, bar)
}

private func spBarRules(t0: Float, t1: Float) -> [Rule] {
    [
        Rule("asta appoggiata su clavicole e parte alta del petto (cm)", t0, -0.6...1.8) { spBarGap($0, $0.gripC, [G.torso]) },
        Rule("avambraccio dalla verticale in partenza", t0, 0...18) { $0.forearm() },
        Rule("presa / larghezza spalle", nil, 1.2...1.55) { $0.gripWidth },
        Rule("l'asta non attraversa testa e viso (cm)", nil, 0.3...200) { spBarGap($0, $0.gripC, [G.head], half: 20) },
        Rule("braccia distese in alto", t1, 168...180) { $0.elbow() },
        Rule("asta sopra il mesopiede (cm dalla caviglia)", t1, 0...7) { $0.gripC.z },
        Rule("asta sopra la spalla (cm)", t1, -3...4) { $0.gripC.z - $0.s.L.sh.z },
        Rule("schiena neutra, senza inarcare", nil, -12...6) { $0.spine }
    ]
}

private func spBarPress(_ id: String, _ title: String, stance: Float, seated: Bool = false, covers: [String]) -> Move {
    let base = seated ? spSeated(recline: -3) : spStand(half: stance, out: stance < 8 ? 6 : 10, z: 3)
    let back = seated ? spBackZ(base) : nil
    var rules = spBarRules(t0: 0, t1: 1)
    if seated {
        rules.removeAll { $0.name.contains("mesopiede") }
        rules.append(spSeatRule); rules.append(spBackRule(back!))
    } else { rules.append(Rule("ginocchia tese senza spinta", nil, 165...180) { $0.knee() }) }
    return Move(id: id, title: title, primary: [.spalle], secondary: seated ? [.tricipiti] : [.tricipiti, .addome, .glutei], cam: Cam(az: 38, el: 9), rest: 0.5,
        pose: { spBarPose($0, base: base).0 },
        props: { k, _ in var q = Props(); if seated { spSeat(&q, back: back) }; q.barbell((k.L.grip + k.R.grip) / 2, half: 80, plate: 16, collar: 65.5); return q },
        rules: rules, covers: covers, load: seated ? nil : 40, note: spNoSource)
}

private func spPushPress() -> Move {
    let base = spStand(half: 12, out: 12, z: 3, soft: 0.3)
    func dip(_ t: Float) -> Float { t < 0.22 ? smooth01(t / 0.22) : 1 - smooth01((t - 0.22) / 0.22) }
    func pose(_ t: Float) -> Pose {
        var b = base
        b.root.y -= 9.5 * dip(t); b.root.z -= 1.5 * dip(t)
        return spBarPose(smooth01((t - 0.34) / 0.66), base: b).0
    }
    var rules = spBarRules(t0: 0, t1: 1)
    rules += [
        Rule("affondo corto: ginocchio", 0.22, 120...150) { $0.knee() },
        Rule("affondo corto: busto verticale", 0.22, 0...8) { $0.trunk },
        Rule("in affondo l'asta resta sulle spalle (cm)", 0.22, -0.6...1.8) { spBarGap($0, $0.gripC, [G.torso]) },
        Rule("ginocchia distese alla fine", 1, 168...180) { $0.knee() },
        Rule("ginocchia in linea con le punte", nil, 0...10) { $0.kneeTrack() }
    ]
    return Move(id: "push_press_barbell", title: "Push press", primary: [.spalle], secondary: [.tricipiti, .quadricipiti, .glutei], cam: Cam(az: 42, el: 9), rest: 0.22, frames: 30,
        pose: pose, props: { k, _ in var q = Props(); q.barbell((k.L.grip + k.R.grip) / 2, half: 80, plate: 16, collar: 65.5); return q },
        rules: rules, covers: ["fx_push_press"], load: 50, note: spNoSource)
}

/// Push press con kettlebell: una (destra) o due.
private func spKbPush(_ id: String, _ title: String, one: Bool, covers: [String]) -> Move {
    let base = spStand(half: 13, out: 12, z: 3, soft: 0.3)
    let sides: [Float] = one ? [-1] : [1, -1]
    func dip(_ t: Float) -> Float { t < 0.22 ? smooth01(t / 0.22) : 1 - smooth01((t - 0.22) / 0.22) }
    func up(_ t: Float) -> Float { smooth01((t - 0.34) / 0.66) }
    func bell(_ k: Skel, _ s: Float, _ a: Float) -> V3 { k.chest.dir(slerpDir(V3(s * 0.75, -0.55, -0.2), V3(s * 0.55, -0.6, -0.6), smooth01(a))) }
    return Move(id: id, title: title, primary: [.spalle], secondary: [.tricipiti, .quadricipiti, .glutei], cam: Cam(az: one ? -38 : 36, el: 8), rest: 0.22, frames: 30,
        pose: { t in
            var p = base; p.root.y -= 9.5 * dip(t)
            let k = solve(p)
            if one { p.armL = .grip(k.pelvis.pt(V3(17.5, 10, 0)), pole: V3(1, 0, -0.35)); p.gripAxisL = V3(0, 0, 1) }
            for s in sides {
                let a = spPressArm(k, s, up(t), .kettlebells)
                if s > 0 { p.armL = .grip(a.hand, pole: a.pole); p.gripAxisL = a.axis } else { p.armR = .grip(a.hand, pole: a.pole); p.gripAxisR = a.axis }
            }
            return p
        },
        props: { k, t in var q = Props(); for s in sides { q.kettlebell(k.arm(s).grip, down: bell(k, s, up(t)), axis: k.arm(s).hand.r.columns.0) }; return q },
        rules: [
            Rule("in rack il gomito sta vicino al fianco", 0, 0...35) { $0.armLift(-1) },
            Rule("affondo corto: ginocchio", 0.22, 120...150) { $0.knee() },
            Rule("braccio disteso in alto", 1, 165...180) { $0.elbow(-1) },
            Rule("ginocchia distese alla fine", 1, 168...180) { $0.knee() },
            Rule("busto eretto", nil, 0...8) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("kettlebell fuori da busto e testa (cm)", nil, -1.0...200) { o in sides.map { s in spBallGap(o, o.s.arm(s).grip + bell(o.s, s, up(o.t)) * 17, 9.5) }.min()! }
        ], covers: covers, load: one ? 16 : 32, note: spNoSource)
}

// MARK: macchine, multipower, cavi, elastico

private func spMachinePress(_ id: String, _ title: String, neutral: Bool, covers: [String]) -> Move {
    let base = spSeated(recline: -6), back = spBackZ(base)
    let k0 = solve(base)
    let sh = k0.chest.pt(V3(0, 20.5, -1))
    let y0 = sh.y + 9, z0 = sh.z + (neutral ? 17 : 12), x0: Float = 33
    let y1 = sh.y + 4.2 + (spReach * spReach - ((neutral ? 24 : 30) - 16.4) * ((neutral ? 24 : 30) - 16.4) - 25).squareRoot() - 0.45, z1 = sh.z + 5, x1: Float = neutral ? 24 : 30
    // perno della leva dietro lo schienale: equidistante dall'inizio e dalla fine della corsa dell'impugnatura
    let pz = back.z - 30
    let py = ((y1 * y1 - y0 * y0) + (z1 - pz) * (z1 - pz) - (z0 - pz) * (z0 - pz)) / (2 * (y1 - y0))
    let R = ((y0 - py) * (y0 - py) + (z0 - pz) * (z0 - pz)).squareRoot()
    let a0 = atan2(y0 - py, z0 - pz), a1 = atan2(y1 - py, z1 - pz)
    func hand(_ s: Float, _ t: Float) -> V3 { let a = lerp(a0, a1, t); return V3(s * lerp(x0, x1, t * t), py + R * sin(a), pz + R * cos(a)) }
    return Move(id: id, title: title, primary: [.spalle], secondary: [.tricipiti], cam: Cam(az: 52, el: 10), rest: 0.4,
        pose: { t in
            var p = base
            p.arms { s in .grip(hand(s, t), pole: slerpDir(V3(s * 0.55, -1, neutral ? 0.55 : 0.2), V3(s * 0.75, -0.25, 0.55), smooth01(t))) }
            p.grips { _ in neutral ? V3(0, 0, 1) : V3(1, 0, 0) }
            return p
        },
        props: { k, t in
            var q = Props(); spSeat(&q, back: back)
            let pivot = V3(0, py, pz)
            for s: Float in [1, -1] {
                let g = k.arm(s).grip, ax: V3 = neutral ? V3(0, 0, 1) : V3(1, 0, 0)
                q.handle(g - ax * 6.5, g + ax * 6.5, r: 1.5)
                let out = V3(s * 45, g.y, g.z - (neutral ? 6.5 : 0))
                q.cap(neutral ? g - ax * 6.5 : g + V3(s * 6.5, 0, 0), out, 1.8)
                q.cap(out, pivot + V3(s * 45, 0, 0), 2.4)
                q.ball(pivot + V3(s * 45, 0, 0), 4)
            }
            q.cap(pivot + V3(-45, 0, 0), pivot + V3(45, 0, 0), 2)
            q.box(V3(0, py / 2, pz), V3(3.2, py / 2, 3.2))
            q.box(V3(0, 2, (pz - 16) / 2), V3(5, 2, (-16 - pz) / 2 + 6))
            return q
        },
        rules: [
            Rule("impugnature all'altezza delle spalle in partenza (cm sopra la spalla)", 0, 0...16) { $0.s.L.grip.y - $0.s.L.sh.y },
            Rule("gomito piegato in partenza", 0, 35...100) { $0.elbow() },
            Rule("braccia distese in alto", 1, 165...180) { $0.elbow() },
            Rule("mani sopra la testa (cm)", 1, 10...60) { $0.gripC.y - $0.s.head.pt(V3(0, 26, 0)).y },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            spSeatRule, spBackRule(back)
        ], covers: covers, note: spNoSource)
}

private func spSmithPress() -> Move {
    let base = spSeated(recline: -10), back = spBackZ(base)
    let k0 = solve(base)
    let sh = k0.chest.pt(V3(0, 20.5, -1))
    let half: Float = 29
    let zb = max(k0.head.pt(V3(0, 12, 10.6)).z + 4.5, sh.z + 11)
    let y0 = k0.head.pt(V3(0, 7, 8)).y - 2
    let dx = half - 16.5, dz = zb - sh.z
    let y1 = sh.y + 3.6 + (spReach * spReach - dx * dx - dz * dz).squareRoot() - 0.2
    return Move(id: "shoulder_press_smith", title: "Lento avanti al multipower", primary: [.spalle], secondary: [.tricipiti], cam: Cam(az: 60, el: 9), rest: 0.4,
        pose: { t in
            var p = base
            p.arms { s in .grip(V3(s * half, lerp(y0, y1, t), zb), pole: slerpDir(V3(s * 0.55, -1, 0.3), V3(s * 0.75, -0.2, 0.55), smooth01(t))) }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { k, _ in
            var q = Props(); spSeat(&q, back: back)
            q.barbell((k.L.grip + k.R.grip) / 2, half: 80, plate: 16, collar: 65.5)
            for s: Float in [-1, 1] { q.box(V3(s * 60, 105, zb - 3), V3(1.8, 105, 1.8)); q.box(V3(s * 60, 2, zb - 3), V3(2.5, 2, 24)) }
            return q
        },
        rules: [
            Rule("sbarra all'altezza del mento in partenza (cm)", 0, -6...3) { $0.gripC.y - $0.chin.y },
            Rule("la sbarra passa davanti al viso (cm)", nil, 0.5...200) { spBarGap($0, $0.gripC, [G.head], half: 20) },
            Rule("presa / larghezza spalle", nil, 1.2...1.6) { $0.gripWidth },
            Rule("avambraccio dalla verticale in partenza", 0, 0...25) { $0.forearm() },
            Rule("braccia distese in alto", 1, 165...180) { $0.elbow() },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            spSeatRule, spBackRule(back)
        ], covers: ["fx_smith_machine_overhead_shoulder_press"], note: spNoSource)
}

/// Lento ai cavi bassi: seduto con schienale (insieme) o in piedi (alternato).
private func spCablePress(_ id: String, _ title: String, seated: Bool, alternate: Bool, covers: [String]) -> Move {
    let base: Pose = seated ? spSeated(recline: -4) : { var p = spStand(half: 12, out: 10, z: 3); p.legs { s in .track(V3(s * 12, Dim.ankleY, s > 0 ? 14 : -8), toe: V3(s * 0.17, 0, 1)) }; p.root.y -= 2.5; return p }()
    let back = seated ? spBackZ(base) : nil
    let pz: Float = -6, px: Float = 62
    func phase(_ s: Float, _ t: Float) -> Float { alternate ? spPhase(.alternate, s, t) : t }
    let topT: Float = alternate ? 0 : 1, botT: Float = alternate ? 0.5 : 0
    var rules: [Rule] = [
        Rule("mani alle spalle in partenza: gomito piegato", botT, 28...100) { $0.elbow(-1) },
        Rule("braccio disteso in alto", topT, 165...180) { $0.elbow(-1) },
        Rule("mano sopra la testa (cm)", topT, 8...60) { $0.s.R.grip.y - $0.s.head.pt(V3(0, 26, 0)).y },
        Rule("avambraccio dalla verticale in partenza", botT, 0...25) { $0.forearm(-1) },
        Rule("schiena neutra, senza inarcare", nil, -12...6) { $0.spine },
        Rule("busto fermo ed eretto", nil, 0...8) { $0.trunk }
    ]
    if seated { rules.append(spSeatRule); rules.append(spBackRule(back!)) }
    return Move(id: id, title: title, primary: [.spalle], secondary: [.tricipiti], cam: Cam(az: 24, el: 8), rest: alternate ? 0 : 0.45, frames: alternate ? 36 : 28,
        pose: { t in
            var p = base
            let k = solve(p)
            for s: Float in [1, -1] {
                let a = spPressArm(k, s, phase(s, t), .dumbbells)
                if s > 0 { p.armL = .grip(a.hand, pole: a.pole); p.gripAxisL = a.axis } else { p.armR = .grip(a.hand, pole: a.pole); p.gripAxisR = a.axis }
            }
            return p
        },
        props: { k, _ in
            var q = Props(); if seated { spSeat(&q, back: back) }
            for s: Float in [1, -1] {
                let pl = V3(s * px, 12, pz), g = k.arm(s).grip, u = k.arm(s).hand.r.columns.0
                q.pulley(pl, column: V3(s * (px + 8), 0, pz), height: 60)
                q.handle(g - u * 6, g + u * 6)
                let att = g + u * (s * 8)
                q.cap(g + u * (s * 6), att, 0.9)
                q.cable(pl, att)
            }
            return q
        },
        rules: rules, covers: covers, load: seated ? nil : 16, note: spNoSource)
}

private func spBandPress() -> Move {
    let base = spStand(half: 12, out: 10, z: 3)
    return Move(id: "shoulder_press_band", title: "Lento avanti con elastico", primary: [.spalle], secondary: [.tricipiti], cam: Cam(az: 30, el: 9), rest: 0.55,
        pose: { t in
            var p = base
            let k = solve(p)
            for s: Float in [1, -1] {
                let a = spPressArm(k, s, t, .dumbbells)
                if s > 0 { p.armL = .grip(a.hand, pole: a.pole); p.gripAxisL = a.axis } else { p.armR = .grip(a.hand, pole: a.pole); p.gripAxisR = a.axis }
            }
            return p
        },
        props: { k, _ in
            var q = Props()
            for s: Float in [1, -1] {
                let g = k.arm(s).grip, foot = V3(s * 17, 0.9, 7)
                let via = V3(s * 29, min(g.y - 5, k.arm(s).sh.y - 8), g.z - 2)
                q.cap(foot, via, 0.9); q.cap(via, g + V3(s * 1.5, -2, -1), 0.9)
                q.handle(g - V3(6, 0, 0), g + V3(6, 0, 0))
            }
            q.cap(V3(-17, 0.9, 7), V3(17, 0.9, 7), 0.9)
            return q
        },
        rules: [
            Rule("mani all'altezza delle spalle in partenza (cm sopra la spalla)", 0, 2...22) { $0.s.L.grip.y - $0.s.L.sh.y },
            Rule("gomito piegato in partenza", 0, 28...100) { $0.elbow() },
            Rule("avambraccio dalla verticale in partenza", 0, 0...22) { $0.forearm() },
            Rule("braccia distese in alto", 1, 165...180) { $0.elbow() },
            Rule("schiena neutra, senza inarcare", nil, -12...6) { $0.spine },
            Rule("busto eretto", nil, 0...8) { $0.trunk }
        ], covers: ["fx_shoulder_press_with_bands"], load: 4, note: spNoSource)
}

private func spPresses() -> [Move] {
    [
        spBarPress("overhead_press_barbell", "Lento avanti con bilanciere", stance: 11, covers: ["barbell_overhead_press"]),
        spBarPress("military_press_barbell", "Lento avanti a piedi uniti", stance: 6, covers: ["fx_standing_military_press"]),
        spBarPress("seated_press_barbell", "Lento avanti da seduto con bilanciere", stance: 11, seated: true, covers: ["fx_seated_barbell_military_press"]),
        spPress("shoulder_press_dumbbell", "Lento avanti in piedi con manubri", .dumbbells, .both, covers: ["fx_standing_dumbbell_press"]),
        spPress("seated_press_dumbbell", "Lento avanti seduto con manubri", .dumbbells, .both, seated: true, covers: ["db_shoulder_press", "fx_seated_dumbbell_press"]),
        spPress("one_arm_press_dumbbell", "Lento avanti a un braccio", .dumbbells, .right, covers: ["fx_dumbbell_one_arm_shoulder_press"]),
        spPress("alternating_press_dumbbell", "Lento avanti alternato", .dumbbells, .alternate, covers: ["fx_standing_alternating_dumbbell_press"]),
        spPress("seesaw_press_dumbbell", "See-saw press", .dumbbells, .seesaw, covers: ["fx_see_saw_press_alternating_side_press"]),
        spPress("neutral_press_dumbbell", "Lento avanti presa neutra", .neutral, .both, covers: ["fx_standing_palms_in_dumbbell_press"]),
        spPress("one_arm_neutral_press_dumbbell", "Lento a un braccio presa neutra", .neutral, .right, covers: ["fx_standing_palm_in_one_arm_dumbbell_press"]),
        spPress("arnold_press_seated", "Arnold press", .arnold, .both, seated: true, covers: ["fx_arnold_dumbbell_press"]),
        spPress("kettlebell_press_one", "Lento avanti con kettlebell", .kettlebells, .right, covers: ["kb_press"]),
        spPress("kettlebell_press_two", "Lento con due kettlebell", .kettlebells, .both, covers: ["fx_two_arm_kettlebell_military_press"]),
        spPress("kettlebell_press_alternating", "Kettlebell alternate sopra la testa", .kettlebells, .alternate, covers: ["fx_alternating_kettlebell_press"]),
        spPress("kettlebell_seesaw_press", "Seesaw press con kettlebell", .kettlebells, .seesaw, covers: ["fx_kettlebell_seesaw_press"]),
        spPress("kettlebell_seated_press", "Lento seduto con kettlebell", .kettlebells, .right, seated: true, covers: ["fx_kettlebell_seated_press"]),
        spPushPress(),
        spKbPush("kettlebell_push_press_one", "Push press con kettlebell", one: true, covers: ["fx_one_arm_kettlebell_push_press", "fx_one_arm_kettlebell_para_press"]),
        spKbPush("kettlebell_push_press_two", "Push press con due kettlebell", one: false, covers: ["fx_double_kettlebell_push_press"]),
        spMachinePress("shoulder_press_machine", "Lento avanti alla macchina", neutral: false, covers: ["machine_shoulder_press"]),
        spMachinePress("shoulder_press_hammer", "Shoulder press Hammer", neutral: true, covers: ["hammer_shoulder_press"]),
        spSmithPress(),
        spCablePress("shoulder_press_cable_seated", "Lento avanti seduto ai cavi", seated: true, alternate: false, covers: ["fx_seated_cable_shoulder_press", "fx_cable_shoulder_press"]),
        spCablePress("shoulder_press_cable_alternating", "Lento ai cavi alternato", seated: false, alternate: true, covers: ["fx_alternating_cable_shoulder_press"]),
        spBandPress()
    ]
}

// MARK: - alzate

/// Direzione del braccio in coordinate del torace: `a` = apertura dalla linea del corpo, `phi` = quanto il piano sta davanti
/// al piano del busto (0 = di lato, 90 = davanti), `lean` = quanto la mano sta davanti quando il braccio è in basso.
private func spRaiseDir(_ s: Float, _ a: Float, _ phi: Float, _ lean: Float) -> V3 {
    normalize(V3(s * sin(rad(a)) * cos(rad(phi)), -cos(rad(a)), sin(rad(a)) * sin(rad(phi)) + lean * cos(rad(a))))
}
/// Braccio quasi disteso con gomito appena piegato e costante. Restituisce anche l'asse della presa.
private func spRaiseArm(_ k: Skel, _ s: Float, _ a: Float, _ phi: Float, _ lean: Float, bend: Float, thumbUp: Bool = false) -> (arm: Arm, axis: V3) {
    let u = spRaiseDir(s, a, phi, lean)
    let du = normalize(spRaiseDir(s, a + 1, phi, lean) - spRaiseDir(s, a - 1, phi, lean))
    // si piega in avanti; davanti al corpo si piega verso l'alto
    let w = smooth01((phi - 45) / 45)
    let fw = perp(V3(0, 0, 1), u, V3(0, 1, 0))
    let bd = perp(slerpDir(fw, du, w), u, fw)
    let f = u * cos(rad(bend)) + bd * sin(rad(bend))
    let n = V3(-sin(rad(phi)) * s, 0, cos(rad(phi)))
    return (.fk(k.chest.dir(u), k.chest.dir(f)), k.chest.dir(thumbUp ? du : perp(n, f, V3(1, 0, 0))))
}

private struct SpRaise {
    var a0: Float = 11, a1: Float = 90, phi: Float = 20, lean: Float = 0.06, bend: Float = 15
    var thumbUp = false
}
private func spRaiseRules(_ r: SpRaise, side: Float, top: Float, bottom: Float) -> [Rule] {
    let front = r.phi > 60
    var x: [Rule] = [
        Rule(front ? "alzata fino all'altezza delle spalle (braccio dal fianco)" : "alzata fino a circa 90 gradi (braccio dal fianco)", top, 80...95) { $0.armLift(side) },
        Rule("in partenza braccio lungo il corpo", bottom, 0...24) { $0.armLift(side) },
        Rule("gomito appena piegato e costante", nil, 155...178) { $0.elbow(side) },
        Rule("busto fermo, senza slancio", nil, 0...8) { $0.trunk },
        Rule("schiena neutra", nil, -12...6) { $0.spine }
    ]
    x.append(front ? Rule("braccio davanti al busto (gradi dal piano laterale)", top, 75...105) { $0.armFront(side) }
                   : Rule("braccio poco davanti al piano del corpo (gradi)", top, 10...35) { $0.armFront(side) })
    return x
}

private func spDbRaise(_ id: String, _ title: String, _ r: SpRaise, mode: SpMode = .both, seated: Bool = false, partial: Bool = false, plane: ClosedRange<Float>? = nil, secondary: [Mu] = [], az: Float = 30, topLift: ClosedRange<Float>? = nil, covers: [String]) -> Move {
    let base: () -> Pose = seated ? { spSeated() } : { spStand(half: 11, out: 10, z: 2) }
    let back = seated ? spBackZ(base()) : nil
    let sides: [Float] = mode == .right ? [-1] : [1, -1]
    func ang(_ s: Float, _ t: Float) -> Float { lerp(r.a0, r.a1, spPhase(mode, s, t)) }
    let topT: Float = mode == .alternate ? 0 : 1, botT: Float = mode == .alternate ? 0.5 : 0
    var rules = spRaiseRules(r, side: -1, top: topT, bottom: botT)
    if partial {
        rules[0] = Rule("corsa parziale: circa metà dell'alzata", topT, 40...55) { $0.armLift(-1) }
        rules.removeAll { $0.name.contains("davanti al piano") }
    }
    if let q = plane {
        rules.removeAll { $0.name.contains("davanti al piano") }
        rules.append(Rule("braccio sul piano della scapola (gradi dal piano laterale)", topT, q) { $0.armFront(-1) })
    }
    if let q = topLift { rules[0] = Rule("braccio all'altezza richiesta in alto (gradi dal fianco)", topT, q) { $0.armLift(-1) } }
    rules.append(Rule("manubri fuori da busto, testa e cosce (cm)", nil, -0.6...200) { spDbGap($0, sides: sides) })
    if seated { rules.append(spSeatRule); rules.append(spBackRule(back!)) }
    var m = Move(id: id, title: title, primary: [.spalle], secondary: secondary, cam: Cam(az: az, el: 10), rest: mode == .alternate ? 0 : 1, frames: mode == .alternate ? 36 : 28,
        pose: { t in
            var p = base()
            let k = solve(p)
            for s: Float in [1, -1] {
                if mode == .right && s > 0 { p.armL = .grip(k.pelvis.pt(V3(17.5, 10, 0)), pole: V3(1, 0, -0.35)); p.gripAxisL = V3(0, 0, 1); continue }
                let a = spRaiseArm(k, s, ang(s, t), r.phi, r.lean, bend: r.bend, thumbUp: r.thumbUp)
                if s > 0 { p.armL = a.arm; p.gripAxisL = a.axis } else { p.armR = a.arm; p.gripAxisR = a.axis }
            }
            return p
        },
        props: { k, _ in
            var q = Props(); if seated { spSeat(&q, back: back) }
            for s in sides { q.dumbbell(k.arm(s).grip, axis: k.arm(s).hand.r.columns.0, half: 12, r: 6) }
            return q
        },
        rules: rules, covers: covers, load: seated ? nil : 8, note: plane == nil ? spNoSource : "Scaption = alzata sul piano della scapola (30-45 gradi davanti); tecnica comune, fonte non letta")
    if mode == .right { m.cam = Cam(az: -az, el: 10) }
    return m
}

/// Laterali e frontali in sequenza.
private func spLateralToFront() -> Move {
    let base = spStand(half: 11, out: 10, z: 2)
    func ang(_ t: Float) -> Float { let x = sin(2 * .pi * t); return lerp(11, 90, x * x) }
    func phi(_ t: Float) -> Float { lerp(20, 90, smooth01((t - 0.38) / 0.24) - smooth01((t - 0.84) / 0.16)) }
    return Move(id: "lateral_front_raise_dumbbell", title: "Alzate laterali e frontali", primary: [.spalle], cam: Cam(az: 38, el: 10), rest: 0.25, frames: 36, loop: true,
        pose: { t in
            var p = base
            let k = solve(p)
            for s: Float in [1, -1] {
                let f = smooth01((phi(t) - 20) / 70)
                let a = spRaiseArm(k, s, ang(t), phi(t), lerp(0.06, 0.29, f * (1 - smooth01((ang(t) - 11) / 60))), bend: 13)
                if s > 0 { p.armL = a.arm; p.gripAxisL = a.axis } else { p.armR = a.arm; p.gripAxisR = a.axis }
            }
            return p
        },
        props: { k, _ in var q = Props(); q.dumbbells(k, half: 12, r: 6); return q },
        rules: [
            Rule("alzata laterale a circa 90 gradi", 0.25, 80...95) { $0.armLift() },
            Rule("alzata laterale poco davanti al piano del corpo", 0.25, 10...35) { $0.armFront() },
            Rule("alzata frontale all'altezza delle spalle", 0.75, 80...95) { $0.armLift() },
            Rule("alzata frontale davanti al busto", 0.75, 75...105) { $0.armFront() },
            Rule("gomito appena piegato e costante", nil, 155...178) { $0.elbow() },
            Rule("busto fermo", nil, 0...8) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("manubri fuori dal corpo (cm)", nil, -0.6...200) { spDbGap($0) }
        ], covers: ["fx_side_laterals_to_front_raise"], load: 8, note: spNoSource)
}

/// Alzata frontale con le due mani sullo stesso attrezzo: bilanciere, disco, un manubrio.
private enum SpBoth { case barbell, plate, dumbbell }
private func spFrontBoth(_ id: String, _ title: String, _ tool: SpBoth, overhead: Bool = false, covers: [String]) -> Move {
    let base = spStand(half: 11, out: 10, z: 1)
    let gx: Float = tool == .barbell ? 21 : tool == .plate ? 16 : 3.8
    let a0: Float = tool == .barbell ? 14 : tool == .plate ? 16 : 19, a1: Float = overhead ? 174 : tool == .plate ? 111 : 90
    func hands(_ k: Skel, _ t: Float) -> (V3, V3) {
        let sh = k.chest.pt(V3(Dim.shX - 0.6, 20.5 + 3 * t, -1)), a = rad(lerp(a0, a1, t))
        let dx = sh.x - gx, R = (61.7 * 61.7 - dx * dx).squareRoot()
        let c = V3(0, sh.y - R * cos(a), sh.z + R * sin(a))
        return (c, V3(0, -cos(a), sin(a)))
    }
    var rules: [Rule] = [
        Rule("alzata fino all'altezza delle spalle (mani rispetto alle spalle, cm)", 1, -6...8) { $0.gripC.y - $0.s.L.sh.y },
        Rule("in partenza braccia lungo il corpo", 0, 0...28) { $0.armLift() },
        Rule("braccia quasi distese", nil, 155...178) { $0.elbow() },
        Rule("busto fermo, senza slancio", nil, 0...8) { $0.trunk },
        Rule("schiena neutra", nil, -12...6) { $0.spine }
    ]
    if tool == .plate { rules[0] = Rule("alzata fino all'altezza degli occhi (mani rispetto alle spalle, cm)", 1, 14...28) { $0.gripC.y - $0.s.L.sh.y } }
    if overhead { rules[0] = Rule("arco completo: braccia sopra la testa", 1, 160...180) { $0.armLift() } }
    switch tool {
    case .barbell: rules.append(Rule("asta davanti alle cosce, non dentro (cm)", nil, -0.3...200) { spBarGap($0, $0.gripC, [G.torso, G.tL, G.tR]) })
    case .plate: rules.append(Rule("disco fuori dal corpo (cm)", nil, -0.3...200) { o in
        var m: Float = 1e4
        for i in 0..<24 { let q = Float(i) * .pi / 12; for r: Float in [8, 16] { m = min(m, bodyDist(o.b, o.gripC + V3(cos(q) * r, sin(q) * r, -2), groups: [G.torso, G.head, G.tL, G.tR])) } }
        return m })
    case .dumbbell: rules.append(Rule("manubrio fuori dal corpo (cm)", nil, -0.6...200) { o in
        var m: Float = 1e4
        for x: Float in [-13, -10, -7, 7, 10, 13] { for i in 0..<12 { let q = Float(i) * .pi / 6; m = min(m, bodyDist(o.b, o.gripC + V3(x, sin(q) * 6.5, cos(q) * 6.5), groups: [G.torso, G.head, G.tL, G.tR])) } }
        return m })
    }
    return Move(id: id, title: title, primary: [.spalle], cam: Cam(az: 52, el: 10), rest: 1,
        pose: { t in
            var p = base
            p.root.z -= overhead ? 8.5 * sin(.pi * min(1, t * 0.9)) : 5 * t   // il peso davanti si compensa con le caviglie, non con la schiena
            let k = solve(p), h = hands(k, t)
            p.arms { s in .grip(h.0 + V3(s * gx, 0, 0), pole: V3(s * 0.7, -0.75, -0.25)) }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { k, _ in
            var q = Props(); let c = (k.L.grip + k.R.grip) / 2
            switch tool {
            case .barbell: q.barbell(c, half: 62, plate: 13, collar: 47)
            case .plate: q.disc(c, axis: V3(0, 0, 1), r: 16, thick: 2)
            case .dumbbell: q.dumbbell(c, half: 13, r: 6.5)
            }
            return q
        },
        rules: rules, covers: covers, load: tool == .barbell ? 12 : 8, note: spNoSource)
}

private enum SpCable { case standingLateral, seatedLateral, front }
private func spCableRaise(_ id: String, _ title: String, _ kind: SpCable, covers: [String]) -> Move {
    let seated = kind == .seatedLateral
    let base: Pose = seated ? spSeated() : spStand(half: 12, out: 10, z: 2)
    let back = seated ? spBackZ(base) : nil
    let s: Float = kind == .front ? -1 : 1
    let r = kind == .front ? SpRaise(a0: 12, a1: 90, phi: 90, lean: 0, bend: 12) : SpRaise(a0: seated ? 15 : -13, a1: 90, phi: 22, lean: seated ? 0.2 : 0.32, bend: 15)
    let pl: V3 = kind == .front ? V3(-24, 10, -55) : V3(-58, seated ? 12 : 10, seated ? 14 : 10)
    var rules = spRaiseRules(r, side: s, top: 1, bottom: 0)
    if seated { rules.append(spSeatRule); rules.append(spBackRule(back!)) }
    return Move(id: id, title: title, primary: [.spalle], cam: Cam(az: kind == .front ? -48 : 24, el: 10), rest: 1,
        pose: { t in
            var p = base
            let k = solve(p)
            let a = spRaiseArm(k, s, lerp(r.a0, r.a1, t), r.phi, lerp(r.lean, 0.05, t), bend: r.bend)
            let hip = Arm.grip(k.pelvis.pt(V3(-s * 17.5, 10, 0)), pole: V3(-s, 0, -0.35))
            if s > 0 { p.armL = a.arm; p.gripAxisL = a.axis; p.armR = hip; p.gripAxisR = V3(0, 0, 1) }
            else { p.armR = a.arm; p.gripAxisR = a.axis; p.armL = hip; p.gripAxisL = V3(0, 0, 1) }
            return p
        },
        props: { k, _ in
            var q = Props(); if seated { spSeat(&q, back: back) }
            let g = k.arm(s).grip, u = k.arm(s).hand.r.columns.0
            q.pulley(pl, column: V3(pl.x - (kind == .front ? 0 : 8), 0, pl.z - (kind == .front ? 8 : 0)), height: 60)
            q.handle(g - u * 6, g + u * 6)
            q.cable(pl, g)
            return q
        },
        rules: rules, covers: covers, load: seated ? nil : 5, note: spNoSource)
}

private func spBandRaise() -> Move {
    let base = spStand(half: 12, out: 10, z: 2)
    let r = SpRaise(a0: 14, a1: 90)
    return Move(id: "lateral_raise_band", title: "Alzate laterali con elastico", primary: [.spalle], cam: Cam(az: 30, el: 10), rest: 1,
        pose: { t in
            var p = base
            let k = solve(p)
            for s: Float in [1, -1] {
                let a = spRaiseArm(k, s, lerp(r.a0, r.a1, t), r.phi, r.lean, bend: r.bend)
                if s > 0 { p.armL = a.arm; p.gripAxisL = a.axis } else { p.armR = a.arm; p.gripAxisR = a.axis }
            }
            return p
        },
        props: { k, _ in
            var q = Props()
            for s: Float in [1, -1] { let g = k.arm(s).grip, u = k.arm(s).hand.r.columns.0; q.cap(V3(s * 17, 0.9, 7), g, 0.9); q.handle(g - u * 6, g + u * 6) }
            q.cap(V3(-17, 0.9, 7), V3(17, 0.9, 7), 0.9)
            return q
        },
        rules: spRaiseRules(r, side: 1, top: 1, bottom: 0), covers: ["fx_lateral_raise_with_bands"], load: 3, note: spNoSource)
}

private func spYRaise() -> Move {
    let base = spStand(half: 12, out: 10, z: 2)
    func a(_ t: Float) -> Float { lerp(18, 152, t) }
    func phi(_ t: Float) -> Float { lerp(72, 32, t) }
    return Move(id: "y_raise_band", title: "Y raise con elastico", primary: [.spalle], secondary: [.schiena], cam: Cam(az: 28, el: 9), rest: 1,
        pose: { t in
            var p = base
            p.shrug = lerp(0, -1.5, t)          // spalle basse
            let k = solve(p)
            for s: Float in [1, -1] {
                let x = spRaiseArm(k, s, a(t), phi(t), 0.08, bend: 8)
                if s > 0 { p.armL = x.arm; p.gripAxisL = x.axis } else { p.armR = x.arm; p.gripAxisR = x.axis }
            }
            return p
        },
        props: { k, _ in var q = Props(); q.cap(k.L.grip, k.R.grip, 0.9); return q },
        rules: [
            Rule("in partenza braccia davanti alle cosce", 0, 5...30) { $0.armLift() },
            Rule("braccia sopra la testa, a Y", 1, 140...165) { $0.armLift() },
            Rule("braccia aperte a Y (mani / larghezza spalle)", 1, 1.6...2.8) { $0.gripWidth },
            Rule("braccia distese", nil, 160...180) { $0.elbow() },
            Rule("busto fermo", nil, 0...8) { $0.trunk },
            Rule("schiena neutra, senza inarcare", nil, -12...6) { $0.spine }
        ], covers: ["band_y_raise"], load: 3, note: spNoSource)
}

private func spMachineLateral() -> Move {
    let base = spSeated(recline: -3), back = spBackZ(base)
    func upper(_ s: Float, _ t: Float) -> V3 { spRaiseDir(s, lerp(14, 88, t), 20, 0) }
    return Move(id: "lateral_raise_machine", title: "Alzate laterali alla macchina", primary: [.spalle], cam: Cam(az: 42, el: 12), rest: 1,
        pose: { t in
            var p = base
            let k = solve(p)
            for s: Float in [1, -1] {
                let u = upper(s, t), f = perp(V3(0, 0, 1), u, V3(0, 1, 0))
                let a = Arm.fk(k.chest.dir(u), k.chest.dir(f))
                if s > 0 { p.armL = a; p.gripAxisL = k.chest.dir(cross(u, f)) } else { p.armR = a; p.gripAxisR = k.chest.dir(cross(u, f)) }
            }
            return p
        },
        props: { k, t in
            var q = Props(); spSeat(&q, back: back)
            for s: Float in [1, -1] {
                let a = k.arm(s)
                // cuscinetto sul lato esterno del braccio, vicino al gomito
                let out = normalize(k.chest.dir(V3(s * cos(rad(lerp(14, 88, t))), sin(rad(lerp(14, 88, t))), 0)))
                let pad = lerp(a.sh, a.el, 0.86) + out * 8
                q.roller_(pad - k.chest.dir(V3(0, 0, 1)) * 6, pad + k.chest.dir(V3(0, 0, 1)) * 6, 3.6)
                // perno della leva dietro la spalla, sull'asse attorno a cui ruota il braccio
                let piv = V3(a.sh.x, a.sh.y, back.z - 12)
                let elbowBehind = V3(pad.x, pad.y, piv.z)
                q.cap(piv, elbowBehind, 2.2); q.cap(elbowBehind, pad - k.chest.dir(V3(0, 0, 1)) * 6, 2.2); q.ball(piv, 4)
                q.handle(a.grip - a.hand.r.columns.0 * 6, a.grip + a.hand.r.columns.0 * 6)
            }
            q.cap(V3(-18, 100, back.z - 12), V3(18, 100, back.z - 12), 2)
            q.box(V3(0, 75, back.z - 14), V3(3.2, 75, 3.2))
            q.box(V3(0, 2, (back.z - 14 - 16) / 2), V3(5, 2, (-16 - back.z + 14) / 2 + 6))
            return q
        },
        rules: [
            Rule("braccia all'altezza delle spalle in alto", 1, 80...95) { $0.armLift() },
            Rule("in partenza braccia vicine al corpo", 0, 0...24) { $0.armLift() },
            Rule("gomito piegato ad angolo retto, sul cuscinetto", nil, 80...105) { $0.elbow() },
            Rule("braccio poco davanti al piano del corpo", 1, 10...35) { $0.armFront() },
            Rule("busto fermo", nil, 0...8) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            spSeatRule, spBackRule(back)
        ], covers: ["lateral_raise_machine"], note: spNoSource)
}

private extension Props {
    mutating func roller_(_ a: V3, _ b: V3, _ r: Float) { cyl(a, b, r, round: 1.2) }
}

private func spRaises() -> [Move] {
    [
        spDbRaise("lateral_raise_dumbbell", "Alzate laterali", SpRaise(), covers: ["lateral_raise"]),
        spDbRaise("seated_lateral_raise_dumbbell", "Alzate laterali da seduto", SpRaise(a0: 17), seated: true, covers: ["fx_seated_side_lateral_raise"]),
        spDbRaise("one_arm_lateral_raise_dumbbell", "Alzata laterale a un braccio", SpRaise(), mode: .right, covers: ["fx_one_arm_side_laterals"]),
        spDbRaise("partial_lateral_raise_dumbbell", "Power partials", SpRaise(a1: 48), partial: true, covers: ["fx_power_partials"]),
        spCableRaise("lateral_raise_cable", "Alzata laterale al cavo", .standingLateral, covers: ["cable_lateral_raise", "cable_lateral_single"]),
        spCableRaise("seated_lateral_raise_cable", "Alzata laterale al cavo da seduto", .seatedLateral, covers: ["fx_cable_seated_lateral_raise"]),
        spBandRaise(),
        spMachineLateral(),
        spDbRaise("front_raise_dumbbell", "Alzate frontali", SpRaise(a0: 16, phi: 90, lean: 0, bend: 11), az: 52, covers: ["fx_dumbbell_raise"]),
        spDbRaise("alternating_front_raise_dumbbell", "Alzate frontali alternate", SpRaise(a0: 16, phi: 90, lean: 0, bend: 11), mode: .alternate, az: 52, covers: ["front_raise", "fx_alternating_deltoid_raise"]),
        spFrontBoth("front_raise_barbell", "Alzata frontale con bilanciere", .barbell, covers: []),
        spFrontBoth("front_raise_plate", "Alzata frontale con disco", .plate, covers: ["fx_front_plate_raise"]),
        spFrontBoth("front_raise_one_dumbbell", "Alzata con un manubrio", .dumbbell, covers: ["fx_single_dumbbell_raise"]),
        spCableRaise("front_raise_cable", "Alzata frontale al cavo", .front, covers: ["fx_front_cable_raise"]),
        spLateralToFront(),
        spDbRaise("scaption_dumbbell", "Scaption con manubri", SpRaise(a0: 12, a1: 91, phi: 38, lean: 0.06, bend: 6, thumbUp: true), plane: 30...45, az: 38, covers: ["fx_dumbbell_scaption"]),
        spYRaise()
    ]
}

// MARK: - gesti a corpo intero

private enum SpThruster { case barbell, dumbbells, kettlebell }
/// Thruster: squat con il carico alle spalle (coscia parallela), risalita e spinta sopra la testa.
private func spThrusterMove(_ id: String, _ title: String, _ tool: SpThruster, covers: [String]) -> Move {
    func press(_ t: Float) -> Float { let x = max(0, min(1, (t - 0.44) / 0.56)); return lerp(x, smooth01(x), 0.6) }
    func down(_ t: Float) -> Float { 1 - smooth01(t / 0.46) }
    let sides: [Float] = tool == .kettlebell ? [-1] : [1, -1]
    func bell(_ k: Skel, _ a: Float) -> V3 { k.chest.dir(slerpDir(V3(-0.75, -0.55, -0.2), V3(-0.55, -0.6, -0.6), smooth01(a))) }
    func body(_ t: Float) -> Pose {
        let d = down(t)
        var p = Pose(); p.plant(half: 18, out: 22)
        p.pitch = lerp(3, 28, d); p.lum = V3(-2, 0, 0); p.tho = V3(-2, 0, 0); p.neck = V3(lerp(0, -18, d), 0, 0)
        p.root = V3(0, lerp(Dim.hipY - 1, 46.5, d), 0)
        return p
    }
    func arms(_ b: Pose, _ t: Float) -> Pose {
        if tool == .barbell { return spBarPose(press(t), base: b).0 }
        var p = b
        let k = solve(p)
        for s in sides {
            let a = spPressArm(k, s, press(t), tool == .kettlebell ? .kettlebells : .neutral)
            if s > 0 { p.armL = .grip(a.hand, pole: a.pole); p.gripAxisL = a.axis } else { p.armR = .grip(a.hand, pole: a.pole); p.gripAxisR = a.axis }
        }
        if tool == .kettlebell { p.armL = .fk(k.chest.dir(dirS(35, out: 22, side: 1)), k.chest.dir(dirS(75, out: 10, side: 1))) }
        return p
    }
    func pose(_ t: Float) -> Pose {
        var b = body(t)
        for _ in 0..<8 {                                  // baricentro (corpo e carico) sempre sul mesopiede
            let p = arms(b, t), s = solve(p), o = O(s: s, b: Build(), p: Props(), t: t)
            b.root.z += (4.5 - o.com(30, tool == .kettlebell ? s.R.grip : o.gripC).z) * 0.9
        }
        return arms(b, t)
    }
    let at: ((Skel) -> V3)? = tool == .kettlebell ? { $0.R.grip } : nil
    var rules: [Rule] = [
        Rule("coscia parallela o appena sotto", 0, -12...3) { $0.thigh() },
        Rule("ginocchia in linea con le punte", nil, 0...10) { $0.kneeTrack() },
        Rule("schiena neutra", nil, -12...6) { $0.spine },
        Rule("busto alto in basso (dalla verticale)", 0, 10...38) { $0.trunk },
        Rule("in piedi prima della spinta: ginocchia distese", 0.5, 165...180) { $0.knee() },
        Rule("braccio disteso in alto", 1, 165...180) { $0.elbow(-1) },
        Rule("mano sopra il mesopiede (cm dalla caviglia)", 1, -1...9) { $0.s.R.grip.z }
    ]
    switch tool {
    case .barbell:
        rules.append(Rule("asta sulle clavicole in squat (cm)", 0, -0.6...1.8) { spBarGap($0, $0.gripC, [G.torso]) })
        rules.append(Rule("l'asta non attraversa testa e viso (cm)", nil, 0.3...200) { spBarGap($0, $0.gripC, [G.head], half: 20) })
    case .dumbbells: rules.append(Rule("manubri fuori da busto, testa e cosce (cm)", nil, -0.6...200) { spDbGap($0) })
    case .kettlebell: rules.append(Rule("kettlebell fuori da busto, testa e cosce (cm)", nil, -1.0...200) { o in spBallGap(o, o.s.R.grip + bell(o.s, press(o.t)) * 17, 9.5) })
    }
    return Move(id: id, title: title, primary: [.quadricipiti], secondary: [.spalle, .glutei, .tricipiti], cam: Cam(az: tool == .kettlebell ? -42 : 44, el: 9), rest: 0, frames: 30,
        pose: pose,
        props: { k, t in
            var q = Props()
            switch tool {
            case .barbell: q.barbell((k.L.grip + k.R.grip) / 2, half: 80, plate: 16, collar: 65.5)
            case .dumbbells: q.dumbbells(k, half: 12, r: 6)
            case .kettlebell: q.kettlebell(k.R.grip, down: bell(k, press(t)), axis: k.R.hand.r.columns.0)
            }
            return q
        },
        rules: rules, covers: covers, load: tool == .barbell ? 30 : 20, loadAt: at, note: spNoSource)
}

private enum SpSwing { case russian, american, dumbbell }
/// Swing: cerniera d'anca, braccia tese che seguono; il peso passa alto fra le cosce.
private func spSwingMove(_ id: String, _ title: String, _ kind: SpSwing, covers: [String]) -> Move {
    let a0: Float = -30, a1: Float = kind == .american ? 176 : 90
    let gx: Float = 4.4
    func hipT(_ t: Float) -> Float { smooth01(t / 0.7) }
    func armA(_ t: Float) -> Float { max(lerp(a0, a1, kind == .american ? smooth01(t) * 0.5 + t * 0.5 : smooth01((t - 0.1) / 0.9)), 20 - lerp(54, -1, hipT(t))) }
    func dir(_ t: Float) -> V3 { V3(0, -cos(rad(armA(t))), sin(rad(armA(t)))) }
    func pose(_ t: Float) -> Pose {
        let h = hipT(t)
        var p = Pose(); p.plant(half: 21.8, out: 18)
        p.pitch = lerp(54, -1, h); p.lum = V3(-2, 0, 0); p.tho = V3(-2, 0, 0); p.neck = V3(lerp(-17, 1, h), 0, 0)
        p.root = V3(0, 80, lerp(-16, 2, h)); p.kneeAngle(lerp(138, 174, h))
        p.grips { _ in V3(1, 0, 0) }
        for _ in 0..<4 {
            let k = solve(p), mid = (k.L.sh + k.R.sh) / 2
            let dx = abs(k.L.sh.x - gx), R = (61.6 * 61.6 - dx * dx).squareRoot()
            let c = V3(0, mid.y, mid.z) + dir(t) * R
            p.arms { s in .grip(c + V3(s * gx, 0, 0), pole: V3(s, 0.1, -0.35)) }
        }
        return p
    }
    var rules: [Rule] = [
        Rule("cerniera d'anca: busto inclinato in basso", 0, 40...65) { $0.trunk },
        Rule("ginocchia poco piegate (non è uno squat)", 0, 125...155) { $0.knee() },
        Rule("stinco quasi verticale", nil, 0...22) { $0.shin() },
        Rule("schiena neutra", nil, -12...6) { $0.spine },
        Rule("braccia tese", nil, 162...180) { $0.elbow() },
        Rule("anca distesa in alto", 1, 170...180) { $0.hip() },
        Rule("busto verticale in alto", 1, 0...6) { $0.trunk },
        Rule("in basso il peso passa dietro le ginocchia (cm)", 0, 3...60) { $0.s.lL.kn.z - $0.gripC.z }
    ]
    if kind == .american { rules.append(Rule("in alto il peso sopra la testa (cm delle mani sopra il capo)", 1, 0...40) { $0.gripC.y - $0.s.head.pt(V3(0, 26, 0)).y }) }
    else { rules.append(Rule("in alto mani fra petto e spalle (cm rispetto alle spalle)", 1, -14...5) { $0.gripC.y - $0.s.L.sh.y }) }
    return Move(id: id, title: title, primary: [.glutei], secondary: [.femorali, .schiena, .spalle], cam: Cam(az: 58, el: 9), rest: 1, frames: 30,
        pose: pose,
        props: { k, t in
            var q = Props(); let c = (k.L.grip + k.R.grip) / 2
            if kind == .dumbbell { q.dumbbell(c + dir(t) * 9, axis: dir(t), half: 13, r: 6.5) }
            else { q.kettlebell(c, down: dir(t), axis: V3(1, 0, 0)) }
            return q
        },
        rules: rules, covers: covers, note: "Cerniera d'anca con braccia passive; tecnica comune, fonte non letta. Senza prova di equilibrio: gesto balistico")
}

private let spBallR: Float = 16
/// Mano aperta di fianco e sotto la palla.
private func spBallHands(_ p: inout Pose, _ c: V3, r: Float, side: Float, dir: V3) {
    p.arms { s in .palm(c + V3(s * (r + 1.5), -8, -3), pole: V3(s * side, -0.9, -0.2), hand: V3(-s * 0.12, dir.y, dir.z)) }
}

private func spWallBall() -> Move {
    func throwT(_ t: Float) -> Float { smooth01((t - 0.46) / 0.34) }
    func fly(_ t: Float) -> Float { smooth01((t - 0.8) / 0.2) }
    func body(_ t: Float) -> Pose {
        let d = 1 - smooth01(t / 0.5)
        var p = Pose(); p.plant(half: 18, out: 22)
        p.pitch = lerp(1, 30, d); p.lum = V3(-2, 0, 0); p.tho = V3(-2, 0, 0); p.neck = V3(lerp(-8, -22, d), 0, 0)
        p.root = V3(0, lerp(Dim.hipY - 0.6, 46.5, d), lerp(2, -12, d))
        return p
    }
    func hold(_ k: Skel, _ t: Float) -> V3 {
        let u = throwT(t)
        let from = k.chest.pt(V3(0, 16, 30)), top = V3(0, k.chest.pt(V3(0, 20, 0)).y + 60.2, k.chest.pt(V3(0, 20, 0)).z + 27)
        var c = lerp(from, top, u)
        c.z = lerp(from.z, top.z, u * u) + 6 * sin(.pi * u)
        return c
    }
    func pose(_ t: Float) -> Pose {
        var p = body(t)
        let k = solve(p), u = throwT(t)
        spBallHands(&p, hold(k, t), r: spBallR, side: lerp(0.45, 0.9, u), dir: V3(0, 1, lerp(0.15, 0.3, u)))
        return p
    }
    func ball(_ k: Skel, _ t: Float) -> V3 { hold(k, t) + V3(0, 34, 6) * fly(t) }
    return Move(id: "wall_ball", title: "Wall ball", primary: [.quadricipiti], secondary: [.glutei, .spalle], cam: Cam(az: 68, el: 8), rest: 0, frames: 30,
        pose: pose,
        props: { k, t in
            var q = Props()
            let l = q.label(); q.plateLabels.insert(l)
            q.ball(ball(k, t), spBallR, label: l)
            q.box(V3(0, 130, 78), V3(26, 130, 2.5), round: 0.8)
            return q
        },
        rules: [
            Rule("squat: coscia parallela o appena sotto", 0, -12...3) { $0.thigh() },
            Rule("ginocchia in linea con le punte", nil, 0...10) { $0.kneeTrack() },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("in basso la palla resta al petto (cm d'aria)", 0, 0...6) { o in spBallGap(o, o.s.chest.pt(V3(0, 16, 30)), spBallR) },
            Rule("la palla non attraversa busto e testa (cm)", nil, -0.6...200) { o in spBallGap(o, ball(o.s, o.t), spBallR) },
            Rule("gambe distese al lancio", 0.8, 168...180) { $0.knee() },
            Rule("braccia distese verso l'alto al lancio", 0.8, 140...180) { $0.elbow() }
        ], covers: ["wall_ball"], note: spNoSource)
}

private func spSlam() -> Move {
    let r: Float = 13
    func d(_ t: Float) -> Float { smooth01((t - 0.12) / 0.78) }
    func toe(_ t: Float) -> Float { 20 * (1 - smooth01(t / 0.3)) }
    func dir(_ t: Float) -> V3 { let a = rad(lerp(172, 24, smooth01(t / 0.97) * 0.6 + t * 0.4)); return V3(0, -cos(a), sin(a)) }
    func pose(_ t: Float) -> Pose {
        let u = d(t), th = rad(toe(t))
        var p = Pose()
        p.legs { s in
            if toe(t) < 0.5 { return .track(V3(s * 14, Dim.ankleY, 0), toe: V3(s * 0.2, 0, 0.98)) }
            // sulle punte: il piede ruota attorno all'avampiede
            let an = V3(s * 14, 8.2 * cos(th) + 13 * sin(th) + 3.4 * sin(th), 13 - (13 * cos(th) - 8.2 * sin(th)))
            return .ik(an, pole: V3(s * 0.2, 0, 1), toe: V3(s * 0.2 * cos(th), -sin(th), 0.98 * cos(th)))
        }
        p.pitch = lerp(-2, 58, u); p.lum = V3(lerp(-2, 4, u), 0, 0); p.tho = V3(lerp(-2, 0, u), 0, 0); p.neck = V3(lerp(-4, -24, u), 0, 0)
        p.root = V3(0, lerp(Dim.hipY - 1 + 13 * sin(th), 62, u), lerp(3, -22, u))
        for _ in 0..<4 {
            let k = solve(p)
            p.arms { s in
                let sh = k.arm(s).sh, x = s * (r + 1.5), dx = sh.x - x
                return .palm(V3(x, sh.y, sh.z) + dir(t) * (54.3 * 54.3 - dx * dx).squareRoot(), pole: V3(s, 0, -0.3), hand: dir(t))
            }
        }
        return p
    }
    func ball(_ k: Skel, _ t: Float) -> V3 {
        let c = (k.L.wr + k.R.wr) / 2 + dir(t) * 8
        return lerp(c, V3(0, r, c.z + 6), smooth01((t - 0.82) / 0.18))
    }
    var m = Move(id: "medicine_ball_slam", title: "Slam con palla medica", primary: [.addome], secondary: [.schiena, .spalle], cam: Cam(az: 60, el: 9), rest: 0, frames: 28,
        pose: pose,
        props: { k, t in var q = Props(); let l = q.label(); q.plateLabels.insert(l); q.ball(ball(k, t), r, label: l); return q },
        rules: [
            Rule("in partenza braccia distese sopra la testa", 0, 160...180) { $0.elbow() },
            Rule("palla sopra la testa (cm)", 0, 10...50) { o in ball(o.s, 0).y - o.s.head.pt(V3(0, 26, 0)).y },
            Rule("in partenza sulle punte (tallone alzato, cm)", 0, 2...9) { $0.s.lL.an.y - Dim.ankleY },
            Rule("il busto si flette con forza in basso", 1, 45...75) { $0.trunk },
            Rule("le ginocchia accompagnano", 1, 80...140) { $0.knee() },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("la palla non attraversa il corpo (cm)", nil, -0.6...200) { o in spBallGap(o, ball(o.s, o.t), r) }
        ], covers: ["medicine_ball_slam", "fx_overhead_slam"], note: spNoSource)
    m.feetMove = true
    return m
}

private func spRopes() -> Move {
    let anchor = V3(0, 3, 175)
    return Move(id: "battling_ropes", title: "Funi da battaglia", primary: [.spalle], secondary: [.addome, .quadricipiti], cam: Cam(az: 66, el: 13), rest: 0.25, frames: 24, loop: true,
        pose: { t in
            var p = Pose(); p.plant(half: 22, out: 20)
            p.pitch = 24; p.lum = V3(-2, 0, 0); p.tho = V3(-2, 0, 0); p.neck = V3(-18, 0, 0)
            p.root = V3(0, 80, -10); p.kneeAngle(132)
            p.arms { s in
                let w = sin(2 * .pi * t + (s < 0 ? .pi : 0))
                return .grip(V3(s * 19, 98 + 16 * w, 31 + 3 * w), pole: V3(s * 0.8, -0.7, -0.4))
            }
            p.grips { _ in V3(0, 0.25, 1) }
            return p
        },
        props: { k, t in
            var q = Props()
            for s: Float in [1, -1] {
                let h = k.arm(s).grip, l = q.label()
                var last = h
                for i in 1...16 {
                    let u = Float(i) / 16
                    var c = lerp(h, anchor + V3(s * 7, 0, 0), u)
                    c.y = 3 + (h.y - 3) * pow(1 - u, 1.7) + 15 * sin(2 * .pi * (t - 1.6 * u) + (s < 0 ? .pi : 0)) * sin(.pi * u)
                    c.y = max(2.5, c.y)
                    q.cap(last, c, 2.0, label: l); last = c
                }
                q.cap(h - V3(0, 2, 7), h, 2.0, label: l)
            }
            q.box(anchor, V3(12, 3, 3), round: 1)
            return q
        },
        rules: [
            Rule("ginocchia flesse", nil, 115...150) { $0.knee() },
            Rule("busto leggermente inclinato e fermo", nil, 15...35) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("gomiti morbidi", nil, 60...170) { $0.elbow() },
            Rule("mani fra vita e spalle (cm sotto la spalla)", nil, -55...0) { $0.s.L.grip.y - $0.s.L.sh.y }
        ], covers: ["fx_battling_ropes"], note: spNoSource)
}

private func spPower() -> [Move] {
    [
        spThrusterMove("thruster_barbell", "Thruster con bilanciere", .barbell, covers: ["barbell_thruster"]),
        spThrusterMove("thruster_dumbbell", "Thruster con manubri", .dumbbells, covers: ["db_thruster"]),
        spThrusterMove("thruster_kettlebell", "Thruster con kettlebell", .kettlebell, covers: ["fx_kettlebell_thruster"]),
        spSwingMove("kettlebell_swing", "Swing con kettlebell", .russian, covers: ["kb_swing"]),
        spSwingMove("kettlebell_swing_american", "Swing americano", .american, covers: ["kb_swing_american"]),
        spSwingMove("dumbbell_swing", "Swing con manubrio", .dumbbell, covers: ["fx_vertical_swing"]),
        spWallBall(), spSlam(), spRopes()
    ]
}

// MARK: - trasporti (ciclo del passo sul posto)

/// Passo: appoggio per il 60% del ciclo (il piede scorre indietro), oscillazione per il resto. Gambe sfasate di mezzo ciclo.
private func spGait(_ p: inout Pose, _ t: Float) {
    p.root.y = Dim.hipY - 3.6 + 0.8 * cos(4 * .pi * t)
    p.legs { s in
        var f = t + (s > 0 ? 0 : 0.5); f -= floor(f)
        var z: Float, y = Dim.ankleY, drop: Float = 0
        if f < 0.6 { z = lerp(21, -21, f / 0.6) }
        else { let q = (f - 0.6) / 0.4; z = lerp(-21, 21, smooth01(q)); y += 7 * sin(.pi * q); drop = 0.22 * sin(.pi * q) }
        return .ik(V3(s * 9.5, y, z + 2), pole: V3(s * 0.06, 0, 1), toe: V3(s * 0.07, -drop, 1))
    }
}
private enum SpCarry { case farmer, suitcase, rack, overhead, sandbag }
private func spCarry(_ id: String, _ title: String, _ kind: SpCarry, primary: [Mu], secondary: [Mu], covers: [String]) -> Move {
    let bag = V3(0, 3, 24)
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.pitch = 2; p.lum = V3(-1, 0, 0); p.tho = V3(-2, 0, 0); p.root.z = 2
        spGait(&p, t)
        let k = solve(p)
        func hang(_ s: Float, _ out: Float) -> Arm {
            let sh = k.arm(s).sh
            return .grip(V3(s * out, sh.y - 61, sh.z + 1), pole: V3(s * 0.3, 0, -1))
        }
        func free(_ s: Float) -> Arm {
            let sw = -s * 14 * sin(2 * .pi * t)
            return .fk(dirS(2 + sw, out: 9, side: s), dirS(14 + sw, out: 5, side: s))
        }
        switch kind {
        case .farmer: p.arms { s in hang(s, 28) }; p.grips { _ in V3(0, 0, 1) }
        case .suitcase: p.armR = hang(-1, 29); p.gripAxisR = V3(0, 0, 1); p.armL = free(1)
        case .rack, .overhead:
            let a = spPressArm(k, -1, kind == .rack ? 0 : 1, .kettlebells)
            p.armR = .grip(a.hand, pole: a.pole); p.gripAxisR = a.axis; p.armL = free(1)
        case .sandbag:
            p.arms { s in .palm(k.chest.pt(V3(s * 18.5, bag.y - 11, bag.z + 1)), pole: k.chest.dir(V3(s, -0.5, -0.1)), hand: k.chest.dir(V3(-s, 0.15, 0.25))) }
        }
        return p
    }
    func bell(_ k: Skel) -> V3 {
        switch kind {
        case .rack: return k.chest.dir(V3(-0.75, -0.55, -0.2))
        case .overhead: return k.chest.dir(V3(-0.55, -0.6, -0.6))
        default: return V3(0, -1, 0)
        }
    }
    var rules: [Rule] = [
        Rule("un piede sempre a terra (cm del più basso)", nil, -0.2...0.6) { min($0.s.lL.an.y, $0.s.lR.an.y) - Dim.ankleY },
        Rule("busto eretto", nil, 0...7) { $0.trunk },
        Rule("schiena neutra", nil, -12...6) { $0.spine },
        Rule("passo corto e regolare (cm fra le caviglie)", nil, 0...46) { abs($0.s.lL.an.z - $0.s.lR.an.z) }
    ]
    switch kind {
    case .farmer:
        rules.append(Rule("braccia tese lungo i fianchi", nil, 170...180) { $0.elbow() })
        rules.append(Rule("manubri fuori da cosce e busto (cm)", nil, -0.6...200) { spDbGap($0, half: 14, r: 8) })
    case .suitcase:
        rules.append(Rule("braccio del peso teso", nil, 170...180) { $0.elbow(-1) })
        rules.append(Rule("kettlebell fuori dalla coscia (cm)", nil, -1...200) { o in spBallGap(o, o.s.R.grip + V3(0, -17, 0), 9.5) })
    case .rack:
        rules.append(Rule("gomito vicino al fianco", nil, 0...35) { $0.armLift(-1) })
        rules.append(Rule("kettlebell fuori da busto e testa (cm)", nil, -1...200) { o in spBallGap(o, o.s.R.grip + bell(o.s) * 17, 9.5) })
    case .overhead:
        rules.append(Rule("gomito disteso sopra la testa", nil, 165...180) { $0.elbow(-1) })
        rules.append(Rule("mano sopra la spalla, scarto avanti-indietro (cm)", nil, -5...6) { $0.s.R.grip.z - $0.s.R.sh.z })
    case .sandbag:
        rules.append(Rule("sacco contro il petto, non dentro (cm)", nil, -1.5...1.5) { o in (-10...10).map { bodyDist(o.b, o.s.chest.pt(bag + V3(Float($0), 0, 0)), groups: [G.torso]) - 12 }.min()! })
    }
    let kg: Float = kind == .farmer ? 40 : kind == .sandbag ? 25 : 20
    var m = Move(id: id, title: title, primary: primary, secondary: secondary, cam: Cam(az: kind == .farmer || kind == .sandbag ? 52 : -50, el: 9), rest: 0, frames: 30, loop: true,
        pose: pose,
        props: { k, _ in
            var q = Props()
            switch kind {
            case .farmer: q.dumbbells(k, half: 14, r: 8)
            case .suitcase, .rack, .overhead: q.kettlebell(k.R.grip, down: bell(k), axis: k.R.hand.r.columns.0)
            case .sandbag:
                let l = q.label(); q.plateLabels.insert(l)
                q.cap(k.chest.pt(bag + V3(-17, 0, 0)), k.chest.pt(bag + V3(17, 0, 0)), 12, label: l)
            }
            return q
        },
        rules: rules, covers: covers, load: kg, note: spNoSource)
    if kind == .rack || kind == .overhead || kind == .suitcase { m.loadAt = { $0.R.grip } }
    if kind == .sandbag { m.loadAt = { $0.chest.pt(bag) } }
    m.feetMove = true
    return m
}

private func spCarries() -> [Move] {
    [
        spCarry("farmer_walk_dumbbell", "Camminata del contadino", .farmer, primary: [.addome], secondary: [.schiena, .quadricipiti], covers: ["farmer_walk"]),
        spCarry("suitcase_carry_kettlebell", "Suitcase carry", .suitcase, primary: [.addome], secondary: [.schiena], covers: ["kb_suitcase_carry"]),
        spCarry("rack_carry_kettlebell", "Trasporto in rack", .rack, primary: [.addome], secondary: [.spalle], covers: ["kb_rack_carry"]),
        spCarry("overhead_carry_kettlebell", "Camminata col peso in alto", .overhead, primary: [.spalle], secondary: [.addome, .tricipiti], covers: ["kb_waiter_walk"]),
        spCarry("sandbag_carry", "Trasporto del sacco di sabbia", .sandbag, primary: [.schiena], secondary: [.addome, .bicipiti], covers: ["sandbag_carry"])
    ]
}

// MARK: - verticale e slanci

private func spHandstandBody(_ push: Float) -> Pose {
    var p = Pose()
    p.pitch = 185; p.lum = V3(0, 0, 0); p.tho = V3(0, 0, 0); p.neck = V3(-8, 0, 0)      // appena inclinato: i talloni al muro, la testa no
    p.shrug = 2.5 + push
    p.root = V3(0, 3.6 + 58.75 + 28 + 20.5 + 2.35 + push, 0)
    p.legs { s in .fk(V3(-s * 0.02, 1, 0.0875), V3(-s * 0.02, 1, 0.0875), V3(0, 1, 0.2)) }
    return p
}
private func spHandstand() -> Move {
    let hx: Float = 19
    return Move(id: "handstand", title: "Verticale al muro", primary: [.spalle], secondary: [.tricipiti, .addome], cam: Cam(az: 118, el: 8), rest: 1, frames: 24,
        pose: { t in
            var p = spHandstandBody(t * 1.2)
            let k = solve(p)
            p.arms { s in .palm(V3(s * hx, 3.6, k.arm(s).sh.z), pole: V3(s, 0, 0.1), hand: V3(0, 0, 1)) }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { k, _ in
            var q = Props()
            // il muro sta dietro i talloni (il petto guarda dalla parte opposta)
            let z = max(k.lL.an.z, k.lR.an.z) + 8
            q.box(V3(0, 115, z + 3), V3(34, 115, 2.5), round: 0.8)
            return q
        },
        rules: [
            Rule("braccia distese", nil, 172...180) { $0.elbow() },
            Rule("mani sotto le spalle (cm avanti-indietro)", nil, -3...3) { $0.s.L.wr.z - $0.s.L.sh.z },
            Rule("corpo in linea: anca", nil, 172...180) { $0.hip() },
            Rule("corpo in linea: ginocchia tese", nil, 172...180) { $0.knee() },
            Rule("schiena non inarcata", nil, -8...6) { $0.spine },
            Rule("la testa non tocca terra (cm)", nil, 8...60) { $0.s.head.pt(V3(0, 26, 0)).y },
            Rule("testa staccata dal muro (cm)", nil, 1...20) { max($0.s.lL.an.z, $0.s.lR.an.z) + 8.5 - $0.s.head.pt(V3(0, 18, -9.8)).z },
            Rule("bacino staccato dal muro (cm)", nil, 1...20) { max($0.s.lL.an.z, $0.s.lR.an.z) + 8.5 - $0.s.pelvis.pt(V3(0, -4, -13)).z },
            Rule("presa / larghezza spalle", nil, 0.8...1.3) { abs($0.s.L.wr.x - $0.s.R.wr.x) / Dim.biacromial }
        ], covers: ["handstand_hold"], note: spNoSource)
}
private func spCableKickback() -> Move {
    let pl = V3(-9, 10, 62)
    let base: Pose = { var p = Pose(); p.pitch = 22; p.lum = V3(-1, 0, 0); p.tho = V3(-2, 0, 0); p.neck = V3(-12, 0, 0); p.root = V3(0, Dim.hipY - 1.5, -4); return p }()
    func leg(_ t: Float) -> Float { lerp(-7, -36, t) }
    return Move(id: "cable_kickback", title: "Slanci al cavo", primary: [.glutei], secondary: [.femorali], cam: Cam(az: 74, el: 9), rest: 1, frames: 28,
        pose: { t in
            var p = base
            p.legL = .track(V3(Dim.hipX, Dim.ankleY, 0), toe: V3(0.1, 0, 1))
            p.legR = .fk(dirS(leg(t), out: 2, side: -1), dirS(leg(t) - lerp(23, 8, t), out: 2, side: -1), dirS(88 + leg(t) * 0.6, out: 0, side: -1))
            p.arms { s in .grip(V3(s * 17, 108, 40), pole: V3(s, -1, -0.3)) }
            p.grips { _ in V3(0, 1, 0) }
            return p
        },
        props: { k, _ in
            var q = Props()
            for s: Float in [-1, 1] { q.box(V3(s * 17, 70, 42), V3(2.4, 70, 2.4), round: 0.8); q.box(V3(s * 17, 2, 46), V3(3, 2, 14), round: 0.8) }
            q.box(V3(-9, 6, pl.z + 5), V3(3, 6, 3), round: 0.8)
            q.ball(pl, 3.4)
            let l = k.lR, c = lerp(l.an, l.kn, 0.1)
            q.torus(c, axis: l.an - l.kn, 4.8, 1.3)
            q.cable(pl, c + V3(0, 0, 4.5))
            return q
        },
        rules: [
            Rule("partenza con la gamba sotto il bacino", 0, 150...178) { $0.hip(-1) },
            Rule("anca estesa all'indietro in alto (cm del piede dietro l'appoggio)", 1, 35...70) { $0.s.lL.an.z - $0.s.lR.an.z },
            Rule("gamba quasi tesa", nil, 155...178) { $0.knee(-1) },
            Rule("schiena neutra, senza inarcare", nil, -12...6) { $0.spine },
            Rule("busto leggermente inclinato e fermo", nil, 10...35) { $0.trunk },
            Rule("il piede che lavora non tocca terra (cm)", nil, 0.5...60) { $0.s.lR.an.y - Dim.ankleY }
        ], covers: ["cable_kickback", "fx_one_legged_cable_kickback"], note: spNoSource)
}

private func spQuadrupedKick() -> Move {
    func th(_ t: Float) -> Float { lerp(-9, -88, t) }
    return Move(id: "glute_kickback_quadruped", title: "Slanci a quattro zampe", primary: [.glutei], secondary: [.femorali, .addome], cam: Cam(az: 68, el: 12), rest: 1, frames: 28,
        pose: { t in
            var p = Pose(); p.pitch = 86; p.lum = V3(-1, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(-14, 0, 0)
            p.root = V3(0, 51.7, -24)
            p.legL = .fk(dirS(0, out: 0, side: 1), dirS(-92, out: 0, side: 1), dirS(-92, out: 0, side: 1))
            p.legR = .fk(dirS(th(t), out: 0, side: -1), dirS(th(t) - 92 + 2 * t, out: 0, side: -1), dirS(th(t) - 92 + 2 * t, out: 0, side: -1))
            let k = solve(p)
            p.arms { s in .palm(V3(s * 18, 3.6, k.arm(s).sh.z), pole: V3(s * 0.3, 0, -1), hand: V3(0, 0, 1)) }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { _, _ in var q = Props(); q.mat(z0: -75, z1: 45, half: 30); return q },
        rules: [
            Rule("mani sotto le spalle (cm)", nil, -3...3) { $0.s.L.wr.z - $0.s.L.sh.z },
            Rule("braccia distese", nil, 165...180) { $0.elbow() },
            Rule("ginocchio d'appoggio sotto l'anca (cm)", nil, -5...5) { $0.s.lL.kn.z - $0.s.lL.hip.z },
            Rule("ginocchio che lavora piegato a circa 90 gradi", nil, 80...110) { $0.knee(-1) },
            Rule("coscia in linea col busto in alto (gradi dall'orizzontale)", 1, -8...10) { $0.thigh(-1) },
            Rule("schiena neutra, senza inarcare", nil, -10...6) { $0.spine }
        ], covers: ["fx_glute_kickback"], note: spNoSource)
}

private func spOther() -> [Move] { [spHandstand(), spCableKickback(), spQuadrupedKick()] }

// MARK: - secondo giro

/// Mette le mani rispetto alla spalla vera: la spalla si muove col braccio, quindi si itera.
private func spArmsFrom(_ p: inout Pose, _ sides: [Float] = [1, -1], _ f: (Float, Skel) -> Arm) {
    for _ in 0..<5 { let k = solve(p); for s in sides { if s > 0 { p.armL = f(s, k) } else { p.armR = f(s, k) } } }
}

private func spKbArnold() -> Move {
    let base = spStand(half: 11, out: 10, z: 2)
    func bell(_ k: Skel, _ s: Float, _ a: Float) -> V3 { k.chest.dir(slerpDir(V3(s * 0.1, -0.35, 0.93), V3(s * 0.5, -0.6, -0.62), smooth01(a))) }
    return Move(id: "arnold_press_kettlebell", title: "Arnold press con kettlebell", primary: [.spalle], secondary: [.tricipiti], cam: Cam(az: 40, el: 9), rest: 0.5,
        pose: { t in
            var p = base
            let k = solve(p)
            for s: Float in [1, -1] {
                let a = spPressArm(k, s, t, .arnold)
                if s > 0 { p.armL = .grip(a.hand, pole: a.pole); p.gripAxisL = a.axis } else { p.armR = .grip(a.hand, pole: a.pole); p.gripAxisR = a.axis }
            }
            return p
        },
        props: { k, t in var q = Props(); for s: Float in [1, -1] { q.kettlebell(k.arm(s).grip, down: bell(k, s, t), axis: k.arm(s).hand.r.columns.0) }; return q },
        rules: [
            Rule("in partenza mani all'altezza del petto, gomiti piegati", 0, 28...100) { $0.elbow() },
            Rule("in partenza gomiti davanti al busto (cm)", 0, 4...40) { $0.s.L.el.z - $0.s.L.sh.z },
            Rule("braccia distese in alto", 1, 165...180) { $0.elbow() },
            Rule("mani sopra la testa (cm)", 1, 10...60) { $0.s.L.grip.y - $0.s.head.pt(V3(0, 26, 0)).y },
            Rule("busto eretto", nil, 0...8) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("kettlebell fuori da busto e testa (cm)", nil, -1.0...200) { o in [Float(1), -1].map { s in spBallGap(o, o.s.arm(s).grip + bell(o.s, s, o.t) * 17, 9.5) }.min()! }
        ], covers: ["fx_kettlebell_arnold_press"], load: 16, note: spNoSource)
}

private func spOneArmSlam() -> Move {
    let r: Float = 11
    func d(_ t: Float) -> Float { smooth01((t - 0.12) / 0.78) }
    func dir(_ t: Float) -> V3 { let a = rad(lerp(170, 26, smooth01(t / 0.97) * 0.6 + t * 0.4)); return V3(0, -cos(a), sin(a)) }
    func pose(_ t: Float) -> Pose {
        let u = d(t)
        var p = Pose(); p.plant(half: 15, out: 14)
        p.pitch = lerp(-2, 56, u); p.lum = V3(lerp(-2, 4, u), 0, 0); p.tho = V3(lerp(-2, 0, u), 0, 0); p.neck = V3(lerp(-4, -24, u), 0, 0)
        p.root = V3(0, lerp(Dim.hipY - 1, 64, u), lerp(3, -21, u))
        for _ in 0..<4 {
            let k = solve(p), sh = k.R.sh
            p.armR = .palm(sh + V3(-1, 0, 0) + dir(t) * 54.2, pole: V3(-1, 0, -0.3), hand: dir(t))
            p.armL = .fk(k.chest.dir(dirS(lerp(4, 26, u), out: 16, side: 1)), k.chest.dir(dirS(lerp(20, 50, u), out: 8, side: 1)))
        }
        return p
    }
    func ball(_ k: Skel, _ t: Float) -> V3 {
        let c = k.R.wr + dir(t) * (r + 5)
        return lerp(c, V3(c.x, r, c.z + 6), smooth01((t - 0.82) / 0.18))
    }
    return Move(id: "medicine_ball_slam_one_arm", title: "Slam con palla medica a un braccio", primary: [.addome], secondary: [.spalle], cam: Cam(az: -58, el: 9), rest: 0, frames: 28,
        pose: pose,
        props: { k, t in var q = Props(); let l = q.label(); q.plateLabels.insert(l); q.ball(ball(k, t), r, label: l); return q },
        rules: [
            Rule("in partenza braccio quasi disteso sopra la testa", 0, 155...180) { $0.elbow(-1) },
            Rule("palla sopra la testa (cm)", 0, 10...50) { o in ball(o.s, 0).y - o.s.head.pt(V3(0, 26, 0)).y },
            Rule("il busto si flette in basso", 1, 45...75) { $0.trunk },
            Rule("le ginocchia accompagnano", 1, 80...140) { $0.knee() },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("la palla non attraversa il corpo (cm)", nil, -0.6...200) { o in spBallGap(o, ball(o.s, o.t), r) }
        ], covers: ["fx_one_arm_medicine_ball_slam"], note: spNoSource)
}

/// Jammer: barra con un capo a terra, spinta a un braccio dalla spalla in avanti e in alto.
private func spJammer(_ id: String, _ title: String, staggered: Bool, covers: [String]) -> Move {
    func body(_ t: Float) -> Pose {
        var p = Pose()
        if staggered {
            p.legs { s in .track(V3(s * 12, Dim.ankleY, s > 0 ? 26 : -26), toe: V3(s * 0.2, 0, 1)) }
            p.root = V3(0, lerp(84, 87, t), lerp(-2, 5, t)); p.pitch = lerp(6, 11, t)
            p.tho = V3(-1, lerp(-8, 12, t), 0)
        } else {
            p.plant(half: 15, out: 14)
            let dip = 1 - smooth01(t / 0.45)
            p.root = V3(0, Dim.hipY - 0.8 - 9 * dip, lerp(0, 3, t)); p.pitch = lerp(5, 10, t)
            p.tho = V3(-1, 0, 0)
        }
        p.lum = V3(-1, 0, 0); p.neck = V3(-6, 0, 0)
        return p
    }
    func hand(_ t: Float, _ k: Skel) -> V3 {
        let sh = k.R.sh
        let start = sh + V3(3, -4, 17)
        let endDir = normalize(V3(0.06, 0.62, 0.78))
        return lerp(start, sh + endDir * 61.3, t)
    }
    func target(_ t: Float) -> V3 {
        var p = body(t)
        spArmsFrom(&p, [-1]) { _, k in .grip(hand(t, k), pole: V3(-0.5, -1, -0.1)) }
        return hand(t, solve(p))
    }
    let h0 = target(0), h1 = target(1)
    // capo a terra: equidistante dalle due posizioni della mano (la barra ha lunghezza fissa)
    let ax = (h0.x + h1.x) / 2
    let az = (h1.z * h1.z + pow(h1.y - 4, 2) + pow(h1.x - ax, 2) - h0.z * h0.z - pow(h0.y - 4, 2) - pow(h0.x - ax, 2)) / (2 * (h1.z - h0.z))
    let anchor = V3(ax, 4, az)
    let len = length(h0 - anchor)
    func grip(_ t: Float, _ k: Skel) -> V3 { let h = lerp(h0, h1, t); return anchor + normalize(h - anchor) * len }
    return Move(id: id, title: title, primary: [.spalle], secondary: [.tricipiti, .addome], cam: Cam(az: -62, el: 9), rest: 0.4,
        pose: { t in
            var p = body(t)
            let k = solve(p)
            p.armR = .grip(grip(t, k), pole: V3(-0.5, -1, -0.1)); p.gripAxisR = normalize(grip(t, k) - anchor)
            p.armL = .grip(k.pelvis.pt(V3(17.5, 10, 0)), pole: V3(1, 0, -0.35)); p.gripAxisL = V3(0, 0, 1)
            return p
        },
        props: { k, _ in
            var q = Props()
            let g = k.R.grip, u = normalize(g - anchor)
            q.cap(anchor, g + u * 9, 1.6)
            let l = q.label(); q.plateLabels.insert(l); q.cyl(g - u * 22, g - u * 18, 12, round: 0.8, label: l)
            q.box(V3(anchor.x, 3, anchor.z + 3), V3(8, 3, 8), round: 1)
            return q
        },
        rules: [
            Rule("in partenza mano alla spalla, gomito piegato", 0, 25...100) { $0.elbow(-1) },
            Rule("braccio disteso alla fine", 1, 160...180) { $0.elbow(-1) },
            Rule("spinta in avanti (cm della mano oltre la spalla)", 1, 30...60) { $0.s.R.grip.z - $0.s.R.sh.z },
            Rule("spinta in alto (cm della mano sopra la spalla)", 1, 24...50) { $0.s.R.grip.y - $0.s.R.sh.y },
            Rule("schiena neutra", nil, -10...6) { $0.spine },
            Rule("busto leggermente in avanti, fermo", nil, 0...16) { $0.trunk },
            staggered ? Rule("posizione divaricata: un piede avanti (cm)", nil, 40...60) { $0.s.lL.an.z - $0.s.lR.an.z }
                      : Rule("le gambe si distendono nella spinta", 1, 165...180) { $0.knee() }
        ], covers: covers, note: spNoSource)
}

// MARK: panca inclinata

private enum SpIncline { case barbellEyes, barbellChest, dumbbellFace }
/// Supino o seduto su panca inclinata: alzata frontale a braccia quasi tese partendo dalle cosce.
private func spInclineRaise(_ id: String, _ title: String, _ kind: SpIncline, covers: [String]) -> Move {
    let recline: Float = kind == .barbellEyes ? -30 : -45
    var base = Pose()
    base.root = V3(0, spSeatTop + (kind == .barbellEyes ? 11.9 : 12.8), 0); base.pitch = recline; base.lum = V3(-3, 0, 0); base.tho = V3(0, 0, 0); base.neck = V3(6, 0, 0)
    base.legs { s in .ik(V3(s * 19, Dim.ankleY, 42), pole: V3(s * 0.25, 1, 0.6), toe: V3(s * 0.25, 0, 1)) }
    let back = spBackZ(base)
    let dumb = kind == .dumbbellFace
    let gx: Float = dumb ? 25 : 22
    // angolo del braccio rispetto all'asse del busto
    let a0: Float = dumb ? 22 : kind == .barbellEyes ? 36 : 24
    let a1: Float = kind == .barbellEyes ? 74 : kind == .barbellChest ? 116 : 137
    func pose(_ t: Float) -> Pose {
        var p = base
        let k = solve(p), a = rad(lerp(a0, a1, t))
        let d = k.chest.dir(V3(0, -cos(a), sin(a)))
        spArmsFrom(&p) { s, k in
            let sh = k.arm(s).sh, dx = sh.x - s * gx
            return .grip(V3(s * gx, sh.y, sh.z) + d * (61.6 * 61.6 - dx * dx).squareRoot(), pole: k.chest.dir(V3(s, -0.2, -0.5)))
        }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    var rules: [Rule] = [
        Rule("braccia quasi distese", nil, 155...178) { $0.elbow() },
        Rule("schiena neutra sulla panca", nil, -12...6) { $0.spine },
        Rule("busto inclinato all'indietro (dalla verticale)", nil, kind == .barbellEyes ? 25...40 : 38...55) { $0.trunk },
        Rule("in partenza braccia verso le cosce (gradi dalla verticale)", 0, 55...74) { o in angle(o.gripC - (o.s.L.sh + o.s.R.sh) / 2, V3(0, -1, 0)) },
        spSeatRule, spBackRule(back)
    ]
    switch kind {
    case .barbellEyes: rules.append(Rule("fino all'altezza degli occhi (cm)", 1, -8...8) { $0.gripC.y - $0.s.head.pt(V3(0, 15, 6)).y })
    case .barbellChest: rules.append(Rule("fino sopra il petto: braccia quasi verticali (gradi)", 1, 0...35) { o in angle(o.gripC - (o.s.L.sh + o.s.R.sh) / 2, V3(0, 1, 0)) })
    case .dumbbellFace: rules.append(Rule("mani sopra il viso (cm avanti-indietro dal mento)", 1, -14...16) { $0.gripC.z - $0.chin.z })
    }
    if dumb { rules.append(Rule("manubri fuori dal corpo (cm)", nil, -0.6...200) { spDbGap($0) }) }
    else { rules.append(Rule("asta fuori dal corpo (cm)", nil, -0.4...200) { spBarGap($0, $0.gripC, [G.torso, G.head, G.tL, G.tR]) }) }
    return Move(id: id, title: title, primary: [.spalle], cam: Cam(az: 62, el: 10), rest: 1,
        pose: pose,
        props: { k, _ in
            var q = Props(); spSeat(&q, back: back)
            let up = V3(0, cos(rad(back.tilt)), sin(rad(back.tilt))), n = V3(0, -sin(rad(back.tilt)), cos(rad(back.tilt)))
            q.pad(V3(0, back.y, back.z) + up * 30, normal: n, up: up, halfLong: 14, halfWide: 10)
            if dumb { q.dumbbells(k, half: 12, r: 6) }
            else { q.barbell((k.L.grip + k.R.grip) / 2, half: 62, plate: 12, collar: 47) }
            return q
        },
        rules: rules, covers: covers, note: spNoSource)
}

/// Petto sulla panca inclinata, piedi a terra: le braccia pendono e salgono in avanti.
private func spProneBase() -> (Pose, V3, V3, V3) {
    var p = Pose()
    p.root = V3(0, 82, -20); p.pitch = 46; p.lum = V3(-1, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(-22, 0, 0)
    p.legs { s in .ik(V3(s * 17, Dim.ankleY, -46), pole: V3(s * 0.15, 0, 1), toe: V3(s * 0.15, 0, 1)) }
    let k = solve(p); var b = Build(); b.body(k)
    let up = V3(0, cos(rad(46)), sin(rad(46))), n = V3(0, -sin(rad(46)), cos(rad(46)))
    let mid = k.chest.pt(V3(0, 0, 0))
    var front: Float = 0
    for h: Float in stride(from: -18, through: 8, by: 2) { for x: Float in [-7, 0, 7] {
        var d: Float = 30
        while d > 0, bodyDist(b, mid + up * h + n * d + V3(x, 0, 0), groups: [G.torso]) > 0 { d -= 0.1 }
        front = max(front, d)
    } }
    return (p, mid + n * (front - 0.6), up, n)
}
private func spPronePad(_ q: inout Props, _ face: V3, _ up: V3, _ n: V3) {
    q.pad(face - up * 14, normal: -n, up: up, halfLong: 24, halfWide: 11)
    let c = face - up * 14 + n * 9
    q.cap(c - up * 22, V3(0, 3, c.z + 6), 2.4); q.box(V3(0, 2.2, c.z + 6), V3(20, 2.2, 3), round: 0.8)
    q.cap(c + up * 4, V3(0, 3, c.z + 34), 2.4); q.box(V3(0, 2.2, c.z + 34), V3(20, 2.2, 3), round: 0.8)
}
private func spProneRaise() -> Move {
    let (base, face, up, n) = spProneBase()
    return Move(id: "front_raise_incline_prone", title: "Alzata frontale con il petto sulla panca", primary: [.spalle], cam: Cam(az: 66, el: 10), rest: 1,
        pose: { t in
            var p = base
            let k = solve(p), a = rad(lerp(46, 176, t))         // 46 = a piombo verso terra col busto a 46 gradi
            let d = k.chest.dir(V3(0, -cos(a), sin(a)))
            spArmsFrom(&p) { s, k in .grip(k.arm(s).sh + V3(s * lerp(3, 6, t), 0, 0) + d * 61.3, pole: k.chest.dir(V3(s, -0.3, -0.4))) }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { k, _ in var q = Props(); spPronePad(&q, face, up, n); q.dumbbells(k, half: 12, r: 6); return q },
        rules: [
            Rule("in partenza braccia a piombo verso terra (gradi)", 0, 0...14) { o in angle(o.gripC - (o.s.L.sh + o.s.R.sh) / 2, V3(0, -1, 0)) },
            Rule("in alto braccia in linea con la testa (gradi dal busto)", 1, 160...180) { $0.armLift() },
            Rule("gomiti appena flessi", nil, 155...176) { $0.elbow() },
            Rule("petto fermo sulla panca (inclinazione del busto)", nil, 40...52) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("manubri fuori dal corpo (cm)", nil, -0.6...200) { spDbGap($0) }
        ], covers: ["fx_front_incline_dumbbell_raise"], note: spNoSource)
}
private func spAntiGravity() -> Move {
    let (base, face, up, n) = spProneBase()
    return Move(id: "anti_gravity_press", title: "Anti-gravity press", primary: [.spalle], secondary: [.schiena], cam: Cam(az: 66, el: 10), rest: 0, frames: 36,
        pose: { t in
            var p = base
            let k = solve(p)
            let u = smooth01(t / 0.55), v = smooth01((t - 0.55) / 0.45)
            spArmsFrom(&p) { s, k in
                let sh = k.arm(s).sh
                let hang = sh + V3(s * 6, -61.3, 2)
                let mid = k.chest.pt(V3(s * 34, 38, 13))
                let top = sh + V3(s * 7, 0, 0) + k.chest.dir(V3(0, 1, 0.08)) * 61
                var h = lerp(hang, mid, u)
                h += k.chest.dir(V3(s * 8, 0, -6)) * sin(.pi * u)
                h = lerp(h, top, v)
                return .grip(h, pole: k.chest.dir(slerpDir(V3(s, -0.2, -0.45), V3(s, -0.35, -0.1), u)))
            }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { k, _ in var q = Props(); spPronePad(&q, face, up, n); q.barbell((k.L.grip + k.R.grip) / 2, half: 70, plate: 12, collar: 55); return q },
        rules: [
            Rule("in partenza braccia distese sotto la panca", 0, 165...180) { $0.elbow() },
            Rule("in alto braccia distese oltre la testa", 1, 160...180) { $0.elbow() },
            Rule("alla fine braccia in linea col busto (gradi)", 1, 155...180) { $0.armLift() },
            Rule("petto fermo sulla panca", nil, 40...52) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("l'asta non attraversa il corpo (cm)", nil, -0.4...200) { spBarGap($0, $0.gripC, [G.torso, G.head]) }
        ], covers: ["fx_anti_gravity_press"], note: spNoSource)
}

private func spCuban() -> Move {
    let base = spStand(half: 11, out: 10, z: 2)
    return Move(id: "cuban_press", title: "Cuban press", primary: [.spalle], secondary: [.tricipiti], cam: Cam(az: 34, el: 9), rest: 0.5, frames: 40,
        pose: { t in
            var p = base
            let k = solve(p)
            let a = smooth01(t / 0.3)                          // tirata a gomiti alti
            let b = max(0, min(1, (t - 0.28) / 0.46))          // rotazione esterna
            let c = smooth01((t - 0.72) / 0.28)                // spinta
            for s: Float in [1, -1] {
                let el = lerp(lerp(17, 88, a), 158, c), ph = rad(14)
                let u = V3(s * sin(rad(el)) * cos(ph), -cos(rad(el)), sin(rad(el)) * sin(ph))
                let q = rad(lerp(26, 180, b))
                var f = V3(0, -cos(q), sin(q))
                f = slerpDir(f, V3(-s * 0.1, 1, 0.02), c)
                let arm = Arm.fk(k.chest.dir(u), k.chest.dir(f))
                if s > 0 { p.armL = arm; p.gripAxisL = k.chest.dir(V3(1, 0, 0)) } else { p.armR = arm; p.gripAxisR = k.chest.dir(V3(1, 0, 0)) }
            }
            return p
        },
        props: { k, _ in var q = Props(); q.dumbbells(k, half: 11, r: 5); return q },
        rules: [
            Rule("fine della tirata: gomiti all'altezza delle spalle", 0.3, 75...98) { $0.armLift() },
            Rule("fine della tirata: avambracci verso il basso (gradi)", 0.25, 0...30) { o in angle(o.s.L.wr - o.s.L.el, V3(0, -1, 0)) },
            Rule("dopo la rotazione: avambracci in alto (gradi)", 0.75, 0...20) { o in angle(o.s.L.wr - o.s.L.el, V3(0, 1, 0)) },
            Rule("dopo la rotazione: gomiti ancora alle spalle", 0.75, 75...102) { $0.armLift() },
            Rule("braccia quasi distese in alto", 1, 145...180) { $0.elbow() },
            Rule("busto fermo", nil, 0...8) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("manubri fuori da busto e testa (cm)", nil, -0.6...200) { spDbGap($0, half: 11, r: 5) }
        ], covers: ["fx_cuban_press"], load: 8, note: spNoSource)
}

private func spHalo() -> Move {
    let base = spStand(half: 13, out: 12, z: 2)
    // coordinate del torace: davanti al petto (peso in alto), di lato, dietro la nuca (peso in basso)
    func hands(_ t: Float) -> V3 {
        let q = 2 * Float.pi * t
        return V3(21 * sin(q), 34 - 3 * cos(q) + 30 * sin(q) * sin(q), 2 + 19 * cos(q) - 1 * sin(q) * sin(q))
    }
    func bell(_ t: Float) -> V3 { let q = 2 * Float.pi * t; return normalize(V3(sin(q), cos(q), -0.25 * (1 - cos(q)))) }
    return Move(id: "kettlebell_halo", title: "Halo con kettlebell", primary: [.spalle], secondary: [.addome], cam: Cam(az: 152, el: 16), rest: 0, frames: 36, loop: true,
        pose: { t in
            var p = base
            let k = solve(p), c = hands(t), b = (1 - cos(2 * .pi * t)) / 2
            p.arms { s in .grip(k.chest.pt(c + V3(s * 5, 0, 0)), pole: k.chest.dir(V3(s, lerp(-0.6, 0.35, b), lerp(0.3, 0.75, b)))) }
            p.grips { _ in V3(0, 1, 0) }
            return p
        },
        props: { k, t in var q = Props(); q.kettlebell((k.L.grip + k.R.grip) / 2, down: k.chest.dir(bell(t)), axis: V3(1, 0, 0)); return q },
        rules: [
            Rule("davanti: peso capovolto sopra le mani (gradi)", 0, 0...25) { o in angle(o.s.chest.dir(bell(0)), V3(0, 1, 0)) },
            Rule("dietro: mani alla nuca (cm sopra la spalla)", 0.5, 4...18) { o in o.onChest(o.gripC).y - 26 },
            Rule("dietro: mani dietro la testa (cm)", 0.5, -26 ... -10) { o in o.onChest(o.gripC).z },
            Rule("il peso non tocca testa e busto (cm)", nil, -0.8...200) { o in spBallGap(o, o.gripC + o.s.chest.dir(bell(o.t)) * 17, 9.5) },
            Rule("busto fermo", nil, 0...8) { $0.trunk },
            Rule("schiena neutra, senza inarcare", nil, -12...6) { $0.spine }
        ], covers: ["fx_kettlebell_halo"], load: 12, note: spNoSource)
}

private func spExtra() -> [Move] {
    [
        spKbArnold(), spOneArmSlam(),
        spDbRaise("front_raise_two_dumbbells_eyes", "Alzate frontali con due manubri", SpRaise(a0: 16, a1: 111, phi: 90, lean: 0, bend: 11), az: 52, topLift: 104...118, covers: ["fx_front_two_dumbbell_raise"]),
        spJammer("landmine_jammer", "Landmine jammer", staggered: false, covers: ["fx_landmine_linear_jammer"]),
        spJammer("landmine_jammer_staggered", "Jammer a un braccio in posizione divaricata", staggered: true, covers: ["fx_single_arm_linear_jammer"]),
        spInclineRaise("incline_straight_raise_barbell", "Alzate a braccia tese su panca inclinata", .barbellEyes, covers: ["fx_straight_raises_on_incline_bench"]),
        spInclineRaise("incline_front_raise_barbell", "Alzata frontale supina inclinata con bilanciere", .barbellChest, covers: ["fx_barbell_incline_shoulder_raise"]),
        spInclineRaise("incline_front_raise_dumbbell", "Alzata frontale supina inclinata con manubri", .dumbbellFace, covers: ["fx_dumbbell_incline_shoulder_raise"]),
        spProneRaise(), spCuban(), spHalo(), spAntiGravity(),
        spLogPress(), spYoke(), spSledWalk(.push), spSledWalk(.harness), spSledWalk(.pull), spSledWalk(.overhead), spSledFlye(),
        spCarDrivers(), spChestPass(), spOverheadThrow(), spRickshaw(),
        spFrontBoth("front_raise_overhead_barbell", "Alzata frontale sopra la testa con bilanciere", .barbell, overhead: true, covers: ["fx_standing_front_barbell_raise_over_head"]),
        spDbRaise("front_raise_overhead_dumbbell", "Alzata frontale sopra la testa con manubri", SpRaise(a0: 16, a1: 174, phi: 90, lean: 0, bend: 11), az: 52, topLift: 160...180, covers: ["fx_standing_dumbbell_straight_arm_front_delt_raise_above_head"])
    ]
}

// MARK: tronco, giogo, slitta

private func spLogPress() -> Move {
    let base = spStand(half: 14, out: 12, z: 3)
    let r: Float = 11
    func pose(_ t: Float) -> Pose {
        var p = base
        p.neck = V3(-9 * sin(.pi * min(1, t * 1.15)), 0, 0)
        spArmsFrom(&p) { s, k in
            let sh = k.arm(s).sh
            let from = k.chest.pt(V3(s * 20, 25, 23))
            let top = V3(s * 20, sh.y, sh.z + 1)
            let end = V3(top.x, sh.y + (61.65 * 61.65 - (top.x - sh.x) * (top.x - sh.x) - 1).squareRoot(), top.z)
            var h = lerp(from, end, t)
            h.z += 9 * sin(.pi * min(1, t * 1.1))
            return .grip(h, pole: k.chest.dir(slerpDir(V3(s * 0.45, -1, 0.5), V3(s * 0.8, -0.2, 0.5), smooth01(t))))
        }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    func logGap(_ o: O) -> Float {
        let c = o.gripC
        return (-12...12).map { bodyDist(o.b, c + V3(Float($0), 0, 0), groups: [G.torso, G.head]) - r }.min()!
    }
    return Move(id: "log_press", title: "Spinta con tronco", primary: [.spalle], secondary: [.tricipiti, .addome], cam: Cam(az: 58, el: 9), rest: 0.45,
        pose: pose,
        props: { k, _ in
            var q = Props()
            let c = (k.L.grip + k.R.grip) / 2
            let l = q.label(); q.plateLabels.insert(l)
            // tronco con le due feritoie delle maniglie
            q.cyl(c - V3(13, 0, 0), c + V3(13, 0, 0), r, round: 2, label: l)
            for s: Float in [-1, 1] {
                q.cyl(c + V3(s * 27, 0, 0), c + V3(s * 58, 0, 0), r, round: 2, label: l)
                for dy: Float in [-8, 8] { q.cap(c + V3(s * 13, dy, 0), c + V3(s * 27, dy, 0), 2.6, label: l) }
                q.cap(c + V3(s * 20, -8, 0), c + V3(s * 20, 8, 0), 1.4)
            }
            return q
        },
        rules: [
            Rule("in partenza gomiti piegati, tronco alle spalle", 0, 28...100) { $0.elbow() },
            Rule("braccia distese in alto", 1, 165...180) { $0.elbow() },
            Rule("tronco sopra le spalle (cm avanti-indietro)", 1, -5...6) { $0.gripC.z - ($0.s.L.sh.z + $0.s.R.sh.z) / 2 },
            Rule("il tronco non attraversa testa e busto (cm)", nil, -0.8...200) { logGap($0) },
            Rule("schiena neutra, senza inarcare", nil, -12...6) { $0.spine },
            Rule("busto eretto", nil, 0...8) { $0.trunk },
            Rule("ginocchia tese senza spinta", nil, 165...180) { $0.knee() }
        ], covers: ["log_press"], load: 30, note: spNoSource)
}

private func spYoke() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.pitch = 8; p.lum = V3(-1, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(-8, 0, 0); p.root.z = 1
        spGait(&p, t); p.root.y -= 0.6
        let k = solve(p)
        p.arms { s in .grip(k.chest.pt(V3(s * 34, 26, -9)), pole: k.chest.dir(V3(s * 0.4, -1, -0.35))) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    var m = Move(id: "yoke_walk", title: "Yoke walk", primary: [.addome], secondary: [.quadricipiti, .schiena], cam: Cam(az: 58, el: 10), rest: 0, frames: 30, loop: true,
        pose: pose,
        props: { k, _ in
            var q = Props()
            let c = k.chest.pt(V3(0, 26, -10.5))
            q.cap(c - V3(56, 0, 0), c + V3(56, 0, 0), 2.6)
            let h = c.y - 12                       // il telaio è sollevato da terra
            for s: Float in [-1, 1] {
                let x = c.x + s * 56
                q.box(V3(x, 12 + h / 2 + 6, c.z), V3(2.6, h / 2 + 6, 2.6), round: 0.8)
                q.box(V3(x, 13, c.z), V3(3, 3, 26), round: 1)
                let l = q.label(); q.plateLabels.insert(l); q.cyl(V3(x + s * 4, 36, c.z), V3(x + s * 11, 36, c.z), 17, round: 1, label: l)
            }
            return q
        },
        rules: [
            Rule("un piede sempre a terra (cm del più basso)", nil, -0.2...0.6) { min($0.s.lL.an.y, $0.s.lR.an.y) - Dim.ankleY },
            Rule("passi corti (cm fra le caviglie)", nil, 0...46) { abs($0.s.lL.an.z - $0.s.lR.an.z) },
            Rule("busto eretto", nil, 0...10) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("giogo appoggiato sui trapezi, non dentro (cm)", nil, -1.8...1.5) { o in bodyDist(o.b, o.s.chest.pt(V3(8, 26, -10.5)), groups: [G.torso]) - 2.6 },
            Rule("mani sul giogo, gomiti piegati", nil, 30...120) { $0.elbow() }
        ], covers: ["fx_yoke_walk"], load: 60, note: spNoSource)
    m.loadAt = { $0.chest.pt(V3(0, 26, -10.5)) }
    m.feetMove = true
    return m
}

private enum SpSled { case push, harness, pull, overhead }
/// Passo con il piede che in appoggio scorre da `from` a `to` (z), poi torna in aria.
private func spStride(_ p: inout Pose, _ t: Float, from: Float, to: Float, lift: Float) {
    p.legs { s in
        var f = t + (s > 0 ? 0 : 0.5); f -= floor(f)
        var z: Float, y = Dim.ankleY, drop: Float = 0
        if f < 0.6 { z = lerp(from, to, f / 0.6) }
        else { let q = (f - 0.6) / 0.4; z = lerp(to, from, smooth01(q)); y += lift * sin(.pi * q); drop = 0.2 * sin(.pi * q) }
        return .ik(V3(s * 10, y, z), pole: V3(s * 0.08, 0, 1), toe: V3(s * 0.08, -drop, 1))
    }
}
private func spSledWalk(_ kind: SpSled) -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.lum = V3(-1, 0, 0); p.tho = V3(-1, 0, 0)
        let bob = 0.8 * cos(4 * .pi * t)
        switch kind {
        case .push:
            p.pitch = 42; p.neck = V3(-24, 0, 0); p.root = V3(0, 78 + bob, 0); spStride(&p, t, from: -6, to: -47, lift: 9)
            spArmsFrom(&p) { s, k in .grip(k.arm(s).sh + normalize(V3(s * 0.04, -0.42, 0.9)) * 61, pole: V3(s, -0.6, -0.3)) }
            p.grips { _ in V3(0, 1, 0) }
        case .harness:
            p.pitch = 24; p.neck = V3(-14, 0, 0); p.root = V3(0, 85 + bob, 4); spStride(&p, t, from: 10, to: -30, lift: 8)
            p.arms { s in let sw = -s * 17 * sin(2 * .pi * t); return .fk(dirS(sw, out: 9, side: s), dirS(30 + sw, out: 5, side: s)) }
        case .pull:                      // all'indietro, rivolto alla slitta: il piede in appoggio scorre in avanti
            p.pitch = 0; p.neck = V3(0, 0, 0); p.root = V3(0, 86 + bob, -2); spStride(&p, t, from: -16, to: 20, lift: 6)
            p.arms { s in .grip(V3(s * 9, 104, 32), pole: V3(s * 0.8, -0.6, -0.7)) }
            p.grips { _ in V3(0, 1, 0) }
        case .overhead:
            p.pitch = -1; p.root = V3(0, Dim.hipY - 4 + bob, -1); spStride(&p, t, from: -16, to: 18, lift: 5)
            spArmsFrom(&p) { s, k in let sh = k.arm(s).sh; return .grip(sh + V3(s * 8, 60.75, 6), pole: V3(s, 0, 0.2)) }
            p.grips { _ in V3(1, 0, 0) }
        }
        return p
    }
    func sled(_ q: inout Props, z: Float, posts: Float) {
        for s: Float in [-1, 1] { q.box(V3(s * 27, 3, z), V3(3, 3, 30), round: 2) }
        q.box(V3(0, 8, z), V3(24, 2, 20), round: 1)
        let l = q.label(); q.plateLabels.insert(l); q.cyl(V3(0, 11, z), V3(0, 19, z), 18, round: 1, label: l)
        if posts > 0 { for s: Float in [-1, 1] { q.box(V3(s * 22, posts / 2 + 4, z - 14), V3(2.4, posts / 2, 2.4), round: 1) } }
        else { q.box(V3(0, 26, z), V3(2.4, 18, 2.4), round: 1) }
    }
    let id: String, title: String, cover: [String]
    switch kind {
    case .push: id = "sled_push"; title = "Spinta della slitta"; cover = ["fx_sled_push"]
    case .harness: id = "sled_drag_harness"; title = "Trascinamento con imbracatura"; cover = ["fx_sled_drag_harness"]
    case .pull: id = "sled_pull_backward"; title = "Trascinamento della slitta all'indietro"; cover = ["sled_pull"]
    case .overhead: id = "sled_overhead_backward_walk"; title = "Camminata all'indietro con slitta sopra la testa"; cover = ["fx_sled_overhead_backward_walk"]
    }
    var rules: [Rule] = [
        Rule("un piede sempre a terra (cm del più basso)", nil, -0.2...0.6) { min($0.s.lL.an.y, $0.s.lR.an.y) - Dim.ankleY },
        Rule("schiena neutra", nil, -12...6) { $0.spine }
    ]
    switch kind {
    case .push: rules += [Rule("busto inclinato in avanti", nil, 35...55) { $0.trunk }, Rule("braccia tese sui montanti", nil, 150...180) { $0.elbow() },
                          Rule("gamba di spinta che si distende (cm del piede dietro il bacino)", 0.55, 25...60) { $0.s.pelvis.o.z - $0.s.lL.an.z }, Rule("testa in linea col busto (gradi)", nil, 0...30) { $0.headTilt }]
    case .harness: rules += [Rule("busto inclinato in avanti", nil, 18...35) { $0.trunk }, Rule("ginocchia mai bloccate", nil, 60...176) { $0.knee() },
                             Rule("braccia libere vicine al busto", nil, 0...40) { $0.armLift() }]
    case .pull: rules += [Rule("busto eretto", nil, 0...8) { $0.trunk }, Rule("ginocchia flesse", nil, 90...170) { $0.knee() },
                          Rule("mani davanti al busto (cm)", nil, 20...45) { $0.gripC.z - $0.s.pelvis.o.z }]
    case .overhead: rules += [Rule("busto eretto", nil, 0...8) { $0.trunk }, Rule("braccia distese sopra la testa", nil, 162...180) { $0.elbow() },
                              Rule("mani sopra la testa (cm)", nil, 10...60) { $0.gripC.y - $0.s.head.pt(V3(0, 26, 0)).y }, Rule("passi piccoli (cm fra le caviglie)", nil, 0...36) { abs($0.s.lL.an.z - $0.s.lR.an.z) }]
    }
    var m = Move(id: id, title: title, primary: [.quadricipiti], secondary: [.glutei, .addome], cam: Cam(az: 66, el: 11), rest: 0.1, frames: 30, loop: true,
        pose: pose,
        props: { k, _ in
            var q = Props()
            switch kind {
            case .push:
                sled(&q, z: k.L.grip.z + 14, posts: 0)
                for s: Float in [-1, 1] { let g = k.arm(s).grip; q.cap(V3(g.x, 8, g.z + 2), V3(g.x, g.y + 9, g.z), 2.2) }
            case .harness:
                sled(&q, z: -150, posts: 0)
                let c = k.pelvis.pt(V3(0, 8, 0))
                q.torus(c, axis: k.pelvis.dir(V3(0, 1, 0)), 17, 1.8)
                q.cable(V3(0, 40, -150), c + V3(0, 0, -17))
            case .pull:
                sled(&q, z: 165, posts: 0)
                for s: Float in [-1, 1] { let g = k.arm(s).grip; q.cap(g - V3(0, 5, 0), g + V3(0, 5, 0), 1.6); q.cable(V3(0, 42, 165), g) }
            case .overhead:
                sled(&q, z: 165, posts: 0)
                for s: Float in [-1, 1] { let g = k.arm(s).grip; q.cap(g - V3(5, 0, 0), g + V3(5, 0, 0), 1.6); q.cable(V3(0, 42, 165), g) }
            }
            return q
        },
        rules: rules, covers: cover, note: spNoSource)
    m.feetMove = true
    return m
}

private func spSledFlye() -> Move {
    let base: Pose = { var p = Pose(); p.plant(half: 16, out: 14); p.pitch = 9; p.lum = V3(-1, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(-6, 0, 0); p.root = V3(0, Dim.hipY - 5, -5); return p }()
    return Move(id: "sled_reverse_flye", title: "Aperture posteriori alla slitta", primary: [.spalle], secondary: [.schiena], cam: Cam(az: 40, el: 13), rest: 0.5,
        pose: { t in
            var p = base
            let k = solve(p), a = rad(lerp(86, 6, t))
            for s: Float in [1, -1] {
                let d = V3(s * cos(a), -0.02, sin(a)), f = perp(V3(0, 1, 0), d, V3(1, 0, 0))
                let arm = Arm.fk(k.chest.dir(slerpDir(d, f, 0.07)), k.chest.dir(slerpDir(d, f, -0.07)))
                if s > 0 { p.armL = arm; p.gripAxisL = k.chest.dir(V3(0, 1, 0)) } else { p.armR = arm; p.gripAxisR = k.chest.dir(V3(0, 1, 0)) }
            }
            return p
        },
        props: { k, _ in
            var q = Props()
            for s: Float in [-1, 1] { q.box(V3(s * 27, 3, 160), V3(3, 3, 30), round: 2) }
            q.box(V3(0, 8, 160), V3(24, 2, 20), round: 1); q.box(V3(0, 30, 160), V3(2.4, 22, 2.4), round: 1)
            for s: Float in [-1, 1] { let g = k.arm(s).grip, u = k.arm(s).hand.r.columns.0; q.cap(g - u * 5, g + u * 5, 1.6); q.cable(V3(0, 50, 160), g) }
            return q
        },
        rules: [
            Rule("in partenza braccia davanti (gradi dal piano laterale)", 0, 70...100) { $0.armFront() },
            Rule("in apertura braccia di lato (gradi dal piano laterale)", 1, -10...18) { $0.armFront() },
            Rule("mani all'altezza delle spalle (cm)", nil, -10...6) { $0.gripC.y - $0.s.L.sh.y },
            Rule("braccia quasi tese", nil, 155...178) { $0.elbow() },
            Rule("busto leggermente inclinato e fermo", nil, 5...18) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine }
        ], covers: ["fx_sled_reverse_flye"], note: spNoSource)
}

// MARK: disco, palla, rickshaw

private func spCarDrivers() -> Move {
    let base = spStand(half: 14, out: 11, z: 0)
    func rot(_ t: Float) -> Float { rad(lerp(-55, 55, t)) }
    return Move(id: "car_drivers", title: "Car drivers", primary: [.spalle], secondary: [.addome], cam: Cam(az: 34, el: 10), rest: 0.5,
        pose: { t in
            var p = base
            let a = rot(t)
            spArmsFrom(&p) { s, k in
                let sh = k.arm(s).sh
                let off = V3(s * 16 * cos(a), s * 16 * sin(a), 0)
                let dx = 16 - abs(sh.x)
                return .grip(V3(0, sh.y - 2, sh.z + (58 * 58 - dx * dx - 16).squareRoot()) + off, pole: V3(s, -0.8, -0.2))
            }
            p.grips { s in V3(-sin(a), cos(a), 0) }
            return p
        },
        props: { k, _ in var q = Props(); q.disc((k.L.grip + k.R.grip) / 2, axis: V3(0, 0, 1), r: 16, thick: 2); return q },
        rules: [
            Rule("braccia a livello delle spalle (cm delle mani rispetto alle spalle)", nil, -8...6) { $0.gripC.y - $0.s.L.sh.y },
            Rule("braccia quasi distese", nil, 135...178) { $0.elbow() },
            Rule("mani alle ore 9 e 3 (cm di distanza)", nil, 29...35) { length($0.s.L.grip - $0.s.R.grip) },
            Rule("il disco ruota da un lato all'altro (cm di dislivello fra le mani)", 1, 22...32) { $0.s.L.grip.y - $0.s.R.grip.y },
            Rule("busto fermo ed eretto", nil, 0...6) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine }
        ], covers: ["fx_car_drivers"], load: 10, note: spNoSource)
}

private func spChestPass() -> Move {
    let r: Float = 14
    func push(_ t: Float) -> Float { smooth01(t / 0.75) }
    func body(_ t: Float) -> Pose {
        var p = Pose(); p.plant(half: 15, out: 12); p.lum = V3(-1, 0, 0); p.tho = V3(-1, 0, 0)
        p.pitch = lerp(9, 7, push(t)); p.root = V3(0, lerp(Dim.hipY - 8, Dim.hipY - 1, push(t)), lerp(-5, 1, push(t))); p.neck = V3(-6, 0, 0)
        return p
    }
    func hold(_ t: Float, _ k: Skel) -> V3 {
        let u = push(t), sh = (k.L.sh + k.R.sh) / 2
        return lerp(k.chest.pt(V3(0, 13, 27)), V3(0, sh.y - 4, sh.z + 61), u)
    }
    func ball(_ t: Float, _ k: Skel) -> V3 { hold(t, k) + V3(0, 3, 45) * smooth01((t - 0.75) / 0.25) }
    return Move(id: "medicine_ball_chest_pass", title: "Passaggio al petto con palla medica", primary: [.petto], secondary: [.spalle, .tricipiti], cam: Cam(az: 66, el: 9), rest: 0, frames: 30,
        pose: { t in
            var p = body(t)
            let u = push(t)
            spArmsFrom(&p) { s, k in .palm(hold(t, k) + V3(s * (r + 1.5), -3, -7), pole: k.chest.dir(V3(s, lerp(-0.5, -0.8, u), -0.3)), hand: V3(-s * 0.1, 0.1, 1)) }
            return p
        },
        props: { k, t in var q = Props(); let l = q.label(); q.plateLabels.insert(l); q.ball(ball(t, k), r, label: l); return q },
        rules: [
            Rule("in partenza palla al petto (cm d'aria)", 0, 0...7) { o in spBallGap(o, hold(0, o.s), r) },
            Rule("in partenza gomiti piegati", 0, 25...95) { $0.elbow() },
            Rule("alla fine braccia distese in avanti", 0.75, 155...180) { $0.elbow() },
            Rule("braccia all'altezza del petto, non in alto (gradi dal fianco)", 0.75, 70...100) { $0.armLift() },
            Rule("ginocchia leggermente flesse in partenza", 0, 130...165) { $0.knee() },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("la palla non attraversa il corpo (cm)", nil, -0.6...200) { o in spBallGap(o, ball(o.t, o.s), r) }
        ], covers: ["fx_medicine_ball_chest_pass"], note: spNoSource)
}

private func spOverheadThrow() -> Move {
    let r: Float = 12
    func go(_ t: Float) -> Float { smooth01((t - 0.1) / 0.7) }
    func dir(_ t: Float) -> V3 { let a = rad(lerp(196, 112, go(t))); return V3(0, -cos(a), sin(a)) }
    func body(_ t: Float) -> Pose {
        var p = Pose(); p.plant(half: 12, out: 10); p.lum = V3(lerp(-3, 2, go(t)), 0, 0); p.tho = V3(lerp(-3, 2, go(t)), 0, 0)
        p.pitch = lerp(-3, 14, go(t)); p.root = V3(0, Dim.hipY - 4, lerp(3, -5, go(t))); p.neck = V3(-4, 0, 0)
        return p
    }
    func ball(_ t: Float, _ k: Skel) -> V3 {
        let c = (k.L.wr + k.R.wr) / 2 + dir(t) * 7
        return c + V3(0, 6, 48) * smooth01((t - 0.8) / 0.2)
    }
    return Move(id: "medicine_ball_overhead_throw", title: "Lancio sopra la testa a due braccia", primary: [.spalle], secondary: [.addome, .schiena], cam: Cam(az: 68, el: 9), rest: 0, frames: 30,
        pose: { t in
            var p = body(t)
            let bend = 1 - go(t)
            spArmsFrom(&p) { s, k in
                let sh = k.arm(s).sh
                let w = sh + dir(t) * (54 - 5 * bend) + V3(s * (r + 1.5) - sh.x, 0, 0) * 0.9
                return .palm(w, pole: V3(s, 0, 0.4), hand: dir(t))
            }
            return p
        },
        props: { k, t in var q = Props(); let l = q.label(); q.plateLabels.insert(l); q.ball(ball(t, k), r, label: l); return q },
        rules: [
            Rule("in partenza palla dietro la testa (cm dietro le spalle)", 0, 4...30) { $0.s.L.sh.z - $0.s.L.wr.z },
            Rule("in partenza palla sopra la testa (cm)", 0, 0...45) { o in ball(0, o.s).y - o.s.head.pt(V3(0, 26, 0)).y },
            Rule("gomiti lievemente flessi", 0, 120...170) { $0.elbow() },
            Rule("rilascio in avanti all'altezza degli occhi o poco sopra (cm)", 0.8, -5...30) { o in ball(0.8, o.s).y - o.s.head.pt(V3(0, 15, 6)).y },
            Rule("il busto accompagna in avanti", 1, 8...30) { $0.trunk },
            Rule("la palla non attraversa testa e busto (cm)", nil, -0.6...200) { o in spBallGap(o, ball(o.t, o.s), r) }
        ], covers: ["fx_standing_two_arm_overhead_throw"], note: spNoSource)
}

private func spRickshaw() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.pitch = 3; p.lum = V3(-1, 0, 0); p.tho = V3(-2, 0, 0); p.root.z = 1
        spGait(&p, t)
        let k = solve(p)
        p.arms { s in let sh = k.arm(s).sh; return .grip(V3(s * 30, sh.y - 60.8, sh.z), pole: V3(s * 0.3, 0, -1)) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    var m = Move(id: "rickshaw_carry", title: "Camminata con rickshaw", primary: [.addome], secondary: [.schiena, .quadricipiti], cam: Cam(az: 58, el: 12), rest: 0, frames: 30, loop: true,
        pose: pose,
        props: { k, _ in
            var q = Props()
            let c = (k.L.grip + k.R.grip) / 2
            for s: Float in [-1, 1] {
                let x = c.x + s * 30
                q.cap(V3(x, c.y, c.z - 34), V3(x, c.y, c.z + 34), 2)
                for z: Float in [-34, 34] { q.cap(V3(x, c.y, c.z + z), V3(x, 16, c.z + z), 2.2) }
                q.cap(V3(x, 16, c.z - 34), V3(x, 16, c.z + 34), 2.4)
                let l = q.label(); q.plateLabels.insert(l); q.cyl(V3(x + s * 3, 34, c.z), V3(x + s * 10, 34, c.z), 15, round: 1, label: l)
                q.cap(V3(x, 34, c.z), V3(x + s * 4, 34, c.z), 1.6); q.cap(V3(x, 34, c.z), V3(x, 16, c.z), 1.8)
            }
            return q
        },
        rules: [
            Rule("un piede sempre a terra (cm del più basso)", nil, -0.2...0.6) { min($0.s.lL.an.y, $0.s.lR.an.y) - Dim.ankleY },
            Rule("braccia tese lungo i fianchi", nil, 170...180) { $0.elbow() },
            Rule("busto eretto", nil, 0...7) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("passi controllati (cm fra le caviglie)", nil, 0...46) { abs($0.s.lL.an.z - $0.s.lR.an.z) }
        ], covers: ["fx_rickshaw_carry"], load: 60, note: spNoSource)
    m.loadAt = { ($0.L.grip + $0.R.grip) / 2 }
    m.feetMove = true
    return m
}

// MARK: terzo giro

private func spThird() -> [Move] {
    [spNeckPress(), spNeckPushPress(), spBradford(), spLyingLateral(), spInclineLateral(), spHaloExtension(),
     spForearmTurn("dumbbell_pronation_seated", "Pronazione con manubrio", supinate: false, covers: ["fx_dumbbell_lying_pronation"]),
     spForearmTurn("dumbbell_supination_seated", "Supinazione con manubrio", supinate: true, covers: ["fx_dumbbell_lying_supination"]),
     spPlanche(tuck: false), spPlanche(tuck: true), spTreadmill(),
     spWristRoller(), spPlateSqueeze(), spNeckProne(),
     spSupineChestThrow(), spSupineOverThrow(one: false), spSupineOverThrow(one: true),
     spHipThrow(.backward), spHipThrow(.scoop), spRotationalThrow(),
     spSledRow(), spSledTriceps(), spSledgehammer(), spTireFlip(), spDevilPress(), spBearSled(), spReturnPush()]
}

private let spWide: Float = 34
/// Lento dietro la nuca: u = 0 asta sui trapezi, u = 1 braccia distese sopra la testa.
private func spNeckPose(_ u: Float, base: Pose) -> (Pose, V3) {
    var p = base
    p.shrug = lerp(-1, 1.5, smooth01(u)); p.protract = lerp(-2, 0, smooth01(u))
    p.neck.x += lerp(13, 0, smooth01((u - 0.45) / 0.4))
    let k = solve(p)
    let start = k.chest.pt(V3(0, 24.5, -9.6))
    let sh = k.chest.pt(V3(Dim.shX - 1.8, 26.3, -1))
    let dx = spWide - sh.x
    let end = V3(0, sh.y + (spReach * spReach - dx * dx).squareRoot(), sh.z + 0.5)
    let bar = V3(0, lerp(start.y, end.y, u), lerp(start.z, end.z, smooth01((u - 0.5) / 0.45)))
    let pole = slerpDir(V3(0.35, -1, -0.15), V3(0.9, -0.2, 0.3), smooth01(u))
    p.arms { s in .grip(bar + V3(s * spWide, 0, 0), pole: V3(s * pole.x, pole.y, pole.z)) }
    p.grips { _ in V3(1, 0, 0) }
    return (p, bar)
}
private func spNeckRules(t0: Float, t1: Float) -> [Rule] {
    [
        Rule("asta appoggiata sulla parte alta della schiena (cm)", t0, -0.8...1.8) { spBarGap($0, $0.gripC, [G.torso]) },
        Rule("asta dietro la testa in partenza (cm)", t0, 5...20) { $0.s.head.pt(V3(0, 14, 0)).z - $0.gripC.z },
        Rule("avambraccio dalla verticale in partenza", t0, 0...28) { $0.forearm() },
        Rule("presa larga / larghezza spalle", nil, 1.45...2.1) { $0.gripWidth },
        Rule("l'asta non attraversa la testa (cm)", nil, 0.3...200) { spBarGap($0, $0.gripC, [G.head], half: 20) },
        Rule("braccia distese in alto", t1, 168...180) { $0.elbow() },
        Rule("asta sopra le spalle (cm)", t1, -3...4) { $0.gripC.z - $0.s.L.sh.z },
        Rule("schiena neutra, senza inarcare", nil, -12...6) { $0.spine }
    ]
}
private func spNeckBar(_ k: Skel) -> Props { var q = Props(); q.barbell((k.L.grip + k.R.grip) / 2, half: 80, plate: 16, collar: 65.5); return q }

private func spNeckPress() -> Move {
    let base = spStand(half: 12, out: 10, z: 2)
    var rules = spNeckRules(t0: 0, t1: 1)
    rules.append(Rule("ginocchia tese senza spinta", nil, 165...180) { $0.knee() })
    return Move(id: "behind_neck_press_barbell", title: "Lento dietro la nuca", primary: [.spalle], secondary: [.tricipiti, .addome, .glutei], cam: Cam(az: 125, el: 10), rest: 0.5,
        pose: { spNeckPose($0, base: base).0 }, props: { k, _ in spNeckBar(k) },
        rules: rules, covers: ["fx_standing_barbell_press_behind_neck"], load: 35, note: spNoSource)
}

private func spNeckPushPress() -> Move {
    let base = spStand(half: 11, out: 12, z: 3, soft: 0.3)
    func dip(_ t: Float) -> Float { t < 0.22 ? smooth01(t / 0.22) : 1 - smooth01((t - 0.22) / 0.22) }
    var rules = spNeckRules(t0: 0, t1: 1)
    rules += [
        Rule("affondo corto: ginocchio", 0.22, 120...150) { $0.knee() },
        Rule("affondo corto: busto dritto", 0.22, 0...8) { $0.trunk },
        Rule("ginocchia distese alla fine", 1, 168...180) { $0.knee() },
        Rule("ginocchia in linea con le punte", nil, 0...10) { $0.kneeTrack() }
    ]
    return Move(id: "push_press_behind_neck_barbell", title: "Push press dietro la nuca", primary: [.spalle], secondary: [.tricipiti, .quadricipiti, .glutei], cam: Cam(az: 122, el: 10), rest: 0.22, frames: 30,
        pose: { t in
            var b = base
            b.root.y -= 9.5 * dip(t); b.root.z += 0.6 * dip(t)
            return spNeckPose(smooth01((t - 0.34) / 0.66), base: b).0
        },
        props: { k, _ in spNeckBar(k) },
        rules: rules, covers: ["fx_push_press_behind_the_neck"], load: 40, note: spNoSource)
}

/// Bradford: dalle clavicole, appena sopra la testa, giù dietro la nuca (il ritorno rifà la strada).
private func spBradford() -> Move {
    let base = spStand(half: 12, out: 10, z: 2)
    func pose(_ q: Float) -> Pose {
        var p = base
        let w: Float = 30
        p.shrug = lerp(-1, 0.8, sin(q * .pi)); p.protract = -3
        p.neck.x += lerp(-9 * sin(.pi * smooth01(q / 0.5)), 13, smooth01((q - 0.45) / 0.35))
        let k = solve(p)
        let a = k.chest.pt(V3(0, 23.6, 7.6)), b = k.chest.pt(V3(0, 28.5, -10.8))
        let top = k.chest.pt(V3(0, 62, 0)).y, face = k.chest.pt(V3(0, 40, 13.6)).z
        let y = q < 0.5 ? a.y + (top - a.y) * sin(q * .pi) : b.y + (top - b.y) * sin(q * .pi)
        var z = lerp(a.z, face, smooth01(q / 0.12))
        z = lerp(z, b.z, smooth01((q - 0.34) / 0.34))
        let bar = V3(0, y, z)
        let mid = sin(q * .pi)
        var pole = slerpDir(V3(0.2, -1, 0.15), V3(0.35, -1, -0.1), q)
        pole = slerpDir(pole, V3(0.7, -0.6, 0.25), mid)
        p.arms { s in .grip(bar + V3(s * w, 0, 0), pole: V3(s * pole.x, pole.y, pole.z)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    return Move(id: "bradford_press_barbell", title: "Bradford press", primary: [.spalle], secondary: [.tricipiti], cam: Cam(az: 68, el: 10), rest: 0, frames: 30,
        pose: pose, props: { k, _ in spNeckBar(k) },
        rules: [
            Rule("in partenza asta su clavicole (cm)", 0, -0.6...1.8) { spBarGap($0, $0.gripC, [G.torso]) },
            Rule("dietro: asta all'altezza della nuca, sopra le spalle (cm)", 1, 3...14) { $0.gripC.y - $0.s.L.sh.y },
            Rule("dietro: asta dietro la testa (cm)", 1, 5...20) { $0.s.head.pt(V3(0, 14, 0)).z - $0.gripC.z },
            Rule("l'asta passa appena sopra la testa (cm)", 0.5, 2...14) { $0.gripC.y - $0.s.head.pt(V3(0, 24, 0)).y },
            Rule("in cima i gomiti non si bloccano", 0.5, 70...165) { $0.elbow() },
            Rule("presa poco oltre le spalle", nil, 1.25...1.65) { $0.gripWidth },
            Rule("l'asta non attraversa testa e viso (cm)", nil, 0.3...200) { spBarGap($0, $0.gripC, [G.head], half: 20) },
            Rule("schiena neutra, senza inarcare", nil, -12...6) { $0.spine }
        ], covers: ["fx_standing_bradford_press", "fx_bradford_rocky_presses"], load: 30, note: spNoSource)
}

/// Sdraiato sul fianco destro sulla panca: il braccio sinistro (sopra) sale dal fianco verso il soffitto.
private func spLyingLateral() -> Move {
    let top: Float = 45
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.roll = 90; p.root = V3(0, top + 16.6, 0)
        p.neck = V3(0, 0, -6)
        p.legL = .fk(V3(1, -0.08, -0.04), V3(1, -0.1, -0.06), V3(0.2, 0, 1))
        p.legR = .fk(V3(0.92, -0.08, 0.36), V3(0.93, -0.05, -0.36), V3(0.2, 0, 1))
        let a = rad(lerp(1, 76, smooth01(t)))
        p.armL = .fk(V3(cos(a), sin(a), 0.1), V3(cos(a + rad(9)), sin(a + rad(9)), 0.14))
        p.armR = .fk(V3(-0.82, -0.08, 0.56), V3(-0.12, 0.08, -0.99))
        p.gripAxisL = V3(0, 0, 1)
        return p
    }
    return Move(id: "lying_lateral_raise_dumbbell", title: "Alzata laterale sdraiato su un fianco", primary: [.spalle], cam: Cam(az: 22, el: 15), rest: 0.55,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.box(V3(16, top - 3.5, 1), V3(66, 3.5, 16), round: 2.4)
            for x: Float in [-36, 68] { q.box(V3(x, (top - 7) / 2, 0), V3(2.6, (top - 7) / 2, 2.6), round: 0.6); q.box(V3(x, 2.2, 0), V3(2.8, 2.2, 22), round: 0.8) }
            q.dumbbell(k.L.grip, axis: k.L.hand.r.columns.0, half: 11, r: 5.5)
            return q
        },
        rules: [
            Rule("fianco appoggiato sulla panca (cm)", nil, -1.8...0.8) { o in (-40...40).map { x in bodyDist(o.b, V3(Float(x), top, 0), groups: [G.torso, G.tR]) }.min()! },
            Rule("in partenza braccio lungo il fianco (gradi sul piano)", 0, -10...8) { o in let d = o.s.L.wr - o.s.L.sh; return asin(d.y / length(d)) * 180 / .pi },
            Rule("in alto sfiora la verticale (gradi sul piano)", 1, 72...88) { o in let d = o.s.L.wr - o.s.L.sh; return asin(d.y / length(d)) * 180 / .pi },
            Rule("gomito appena flesso", nil, 155...175) { $0.elbow() },
            Rule("arco laterale, poco davanti al corpo (cm)", nil, 0...14) { $0.s.L.wr.z - $0.s.L.sh.z },
            Rule("manubrio fuori dal corpo (cm)", nil, -0.8...200) { o in o.gap(o.s.L.grip, 5.5, [G.torso, G.head, G.tL]) },
            Rule("schiena neutra", nil, -12...6) { $0.spine }
        ], covers: ["fx_lying_one_arm_lateral_raise"], note: spNoSource)
}

/// In piedi col fianco destro contro la panca inclinata: il braccio sinistro sale fino alla spalla.
private func spInclineLateral() -> Move {
    let lean: Float = 24
    let u = V3(-sin(rad(lean)), cos(rad(lean)), 0), n = V3(cos(rad(lean)), sin(rad(lean)), 0)
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.roll = lean
        p.root = V3(0, Dim.ankleY, 0) + u * (Dim.hipY - Dim.ankleY - 6) + V3(0, 0.5, 0)
        p.legL = .ik(V3(10, Dim.ankleY, 7), pole: V3(0.1, 0, 1), toe: V3(0.14, 0, 1))
        p.legR = .ik(V3(-9, Dim.ankleY, -3), pole: V3(-0.1, 0, 1), toe: V3(-0.14, 0, 1))
        let a = rad(lerp(27, 90, smooth01(t)))
        func d(_ a: Float) -> V3 { normalize(V3(sin(a), -cos(a), 0.22)) }
        p.armL = .fk(d(a), d(a + rad(8)))
        p.armR = .fk(dirS(30, out: 6, side: -1), V3(-0.1, -0.2, 0.97))
        p.gripAxisL = V3(0, 0, 1)
        return p
    }
    return Move(id: "incline_lateral_raise_one_arm_dumbbell", title: "Alzata laterale a un braccio su panca inclinata", primary: [.spalle], cam: Cam(az: 22, el: 10), rest: 0.6,
        pose: pose,
        props: { k, _ in
            var q = Props()
            let c = k.chest.pt(V3(0, -4, 0)) - n * 16.2
            q.pad(c, normal: n, up: u, halfLong: 36, halfWide: 14, thick: 3.5)
            let b = c - n * 7
            q.box(V3(b.x, b.y / 2, 0), V3(2.6, b.y / 2, 2.6), round: 0.6); q.box(V3(b.x, 2.2, 0), V3(3, 2.2, 24), round: 0.8)
            q.dumbbell(k.L.grip, axis: k.L.hand.r.columns.0, half: 11, r: 5.5)
            return q
        },
        rules: [
            Rule("fianco appoggiato alla panca (cm)", nil, -1.8...0.8) { o in
                let c = o.s.chest.pt(V3(0, -4, 0)) - n * 16.2
                return (-30...30).map { bodyDist(o.b, c + u * Float($0), groups: [G.torso]) }.min()!
            },
            Rule("in alto braccio all'altezza della spalla (cm dal livello)", 1, -6...6) { $0.s.L.wr.y - $0.s.L.sh.y },
            Rule("in partenza manubrio vicino alla coscia (cm)", 0, -0.8...12) { o in o.gap(o.s.L.grip, 5.5, [G.tL, G.torso]) },
            Rule("gomito leggermente flesso", nil, 155...175) { $0.elbow() },
            Rule("braccio di lato, poco davanti al corpo (gradi)", 1, 5...30) { o in let d = o.s.L.wr - o.s.L.sh; return atan2(d.z, d.x) * 180 / .pi },
            Rule("manubrio fuori dal corpo (cm)", nil, -0.8...200) { o in o.gap(o.s.L.grip, 5.5, [G.torso, G.head, G.tL]) },
            Rule("corpo in linea, senza torsioni", nil, -12...6) { $0.spine }
        ], covers: ["fx_one_arm_incline_lateral_raise"], note: spNoSource)
}

private func spHaloExtension() -> Move {
    let base = spStand(half: 13, out: 12, z: 2)
    func go(_ t: Float) -> Float { min(1, t / 0.6) * 0.5 }
    func up(_ t: Float) -> Float { smooth01((t - 0.66) / 0.34) }
    func hands(_ t: Float) -> V3 {
        let q = 2 * Float.pi * go(t)
        let h = V3(21 * sin(q), 34 - 3 * cos(q) + 30 * sin(q) * sin(q), 2 + 19 * cos(q) - 1 * sin(q) * sin(q))
        let u = up(t)
        return V3(h.x, lerp(h.y, 85.6, sin(u * .pi / 2)), lerp(h.z, -3, smooth01(u)) - 5 * sin(u * .pi))
    }
    func bell(_ t: Float) -> V3 {
        let q = 2 * Float.pi * go(t)
        if t < 0.66 { return normalize(V3(sin(q), cos(q), -0.25 * (1 - cos(q)))) }
        let a = rad(lerp(207, 360, up(t)))
        return V3(0, cos(a), sin(a))
    }
    func pose(_ t: Float) -> Pose {
        var p = base
        let k = solve(p), c = hands(t), b = (1 - cos(2 * .pi * go(t))) / 2, u = up(t)
        p.arms { s in
            let pole = slerpDir(V3(s, lerp(-0.6, 0.35, b), lerp(0.3, 0.75, b)), V3(s * 0.8, 0.2, 0.55), u)
            return .grip(k.chest.pt(c + V3(s * 5, 0, 0)), pole: k.chest.dir(pole))
        }
        p.grips { _ in V3(0, 1, 0) }
        return p
    }
    return Move(id: "halo_overhead_extension_kettlebell", title: "Halo con estensione sopra la testa", primary: [.spalle], secondary: [.tricipiti, .addome], cam: Cam(az: 118, el: 14), rest: 0.6, frames: 36,
        pose: pose,
        props: { k, t in var q = Props(); q.kettlebell((k.L.grip + k.R.grip) / 2, down: k.chest.dir(bell(t)), axis: V3(1, 0, 0)); return q },
        rules: [
            Rule("davanti: peso capovolto sopra le mani (gradi)", 0, 0...25) { o in angle(o.s.chest.dir(bell(0)), V3(0, 1, 0)) },
            Rule("dietro: mani alla nuca (cm sopra la spalla)", 0.6, 4...18) { o in o.onChest(o.gripC).y - 26 },
            Rule("dietro: mani dietro la testa (cm)", 0.6, -26 ... -10) { o in o.onChest(o.gripC).z },
            Rule("in cima braccia distese", 1, 160...180) { $0.elbow() },
            Rule("il peso non tocca testa e busto (cm)", nil, -0.8...200) { o in spBallGap(o, o.gripC + o.s.chest.dir(bell(o.t)) * 17, 9.5) },
            Rule("busto fermo", nil, 0...8) { $0.trunk },
            Rule("schiena neutra, senza inarcare", nil, -12...6) { $0.spine }
        ], covers: ["fx_kettlebell_halo_with_overhead_extension"], load: 10, note: spNoSource)
}

/// Avambraccio destro appoggiato sulla panca, polso oltre il bordo: il manubrio, tenuto vicino a un capo (peso dal lato del pollice), gira di mezzo giro.
private func spForearmTurn(_ id: String, _ title: String, supinate: Bool, covers: [String]) -> Move {
    let elbowY: Float = 73, x: Float = -20
    func ang(_ t: Float) -> Float { let q = smooth01((t - 0.08) / 0.84) * 180; return supinate ? 180 - q : q }
    // 0 = palmo in su (pollice verso fuori, -X); 180 = palmo in giù (pollice verso dentro, +X)
    func axis(_ t: Float) -> V3 { let a = rad(ang(t)); return V3(-cos(a), sin(a), 0) }
    func pose(_ t: Float) -> Pose {
        var p = spSeated(recline: 5)
        let base = p
        p.arms { s in
            let k = solve(base), sh = k.arm(s).sh
            if s > 0 { return .palm(V3(s * 17, 63, 22), pole: V3(s, 0, -0.3), hand: V3(-0.2, -0.3, 1)) }
            let dy = elbowY - sh.y, dx = x - sh.x, dz = (max(0, Dim.ua * Dim.ua - dy * dy - dx * dx)).squareRoot()
            return .fk(V3(dx, dy, dz), V3(0, 0, 1))
        }
        p.gripAxisR = axis(t)
        return p
    }
    var m = Move(id: id, title: title, primary: [], secondary: [], cam: Cam(az: -28, el: 22), rest: 0.5, frames: 26,
        pose: pose,
        props: { k, t in
            var q = Props()
            q.box(V3(0, spSeatTop - 3.5, -2), V3(22, 3.5, 17), round: 2.4)
            for sx: Float in [-1, 1] { q.box(V3(sx * 17, (spSeatTop - 7) / 2, -2), V3(2.4, (spSeatTop - 7) / 2, 2.4), round: 0.6) }
            let top = k.R.el.y - 3.8, z0 = k.R.el.z - 5, z1 = k.R.wr.z - 4
            q.box(V3(x, top - 3, (z0 + z1) / 2), V3(10, 3, (z1 - z0) / 2), round: 2)
            q.box(V3(x, (top - 6) / 2, (z0 + z1) / 2), V3(2.6, (top - 6) / 2, 2.6), round: 0.6)
            q.box(V3(x, 2, (z0 + z1) / 2), V3(12, 2, 14), round: 0.8)
            let a = axis(t)
            q.dumbbell(k.R.grip + a * 8, axis: a, half: 12, r: 5.5)
            return q
        },
        rules: [
            Rule("avambraccio orizzontale sul supporto (gradi dalla verticale)", nil, 84...96) { $0.forearm(-1) },
            Rule("gomito fermo (cm dalla quota di appoggio)", nil, -2...2) { $0.s.R.el.y - elbowY },
            Rule("gomito piegato comodo", nil, 75...140) { $0.elbow(-1) },
            Rule("in partenza manubrio orizzontale, peso dal lato del pollice (cm laterali)", 0, supinate ? 6...10 : -10 ... -6) { _ in axis(0).x * 8 },
            Rule("alla fine mezzo giro completo (cm laterali)", 1, supinate ? -10 ... -6 : 6...10) { _ in axis(1).x * 8 },
            Rule("a metà il peso passa sopra la mano (cm)", 0.5, 6...10) { _ in axis(0.5).y * 8 },
            Rule("busto eretto", nil, 0...12) { $0.trunk }
        ], covers: covers, note: spNoSource)
    m.focus = (V3(x + 4, 78, 18), 44)
    return m
}

/// Posa con le spalle in un punto dato: sposta il bacino di conseguenza.
private func spShoulderAt(_ p: inout Pose, _ y: Float, _ z: Float) {
    let sh = solve(p).L.sh
    p.root += V3(0, y - sh.y, z - sh.z)
}

private func spPlanche(tuck: Bool) -> Move {
    func go(_ t: Float) -> Float { smooth01((t - 0.12) / 0.7) }
    func pose(_ t: Float) -> Pose {
        let u = go(t)
        var p = Pose(); p.protract = 3.5; p.shrug = -0.5; p.neck = V3(-32, 0, 0)
        let wz: Float = -16
        let y = lerp(tuck ? 50 : 47, tuck ? 46 : 37, u)
        if tuck {
            p.pitch = lerp(64, 76, u); p.lum = V3(lerp(8, 14, u), 0, 0); p.tho = V3(lerp(8, 14, u), 0, 0)
        } else {
            p.pitch = lerp(76, 90, u); p.lum = V3(2, 0, 0); p.tho = V3(3, 0, 0)
            let leg = rad(lerp(76, 90, u))
            p.legs { s in .fk(V3(s * 0.02, -cos(leg), -sin(leg)), V3(s * 0.02, -cos(leg), -sin(leg)), V3(0, -0.65, -0.75)) }
        }
        let dx = 20 - (Dim.shX - 1.2)
        p.arms { s in .palm(V3(s * 20, 3.6, wz), pole: V3(s * 0.3, 0, -1), hand: V3(s * 0.45, 0, 1)) }
        p.grips { _ in V3(1, 0, 0) }
        for _ in 0..<3 { spShoulderAt(&p, y, wz + (54.4 * 54.4 - (y - 3.6) * (y - 3.6) - dx * dx).squareRoot()) }
        if tuck {
            let hip = p.root
            let down = V3(0, Dim.ankleY + 1, hip.z - 4), up = V3(0, hip.y - 16, hip.z - 13)
            let an = lerp(down, up, u) + V3(0, 2.5 * sin(.pi * u), 0)
            p.legs { s in .ik(an + V3(s * 8, 0, 0), pole: V3(s * 0.15, -0.5, 1), toe: V3(0, lerp(0, -0.7, u), lerp(1, -0.6, u))) }
        }
        return p
    }
    var rules: [Rule] = [
        Rule("braccia distese", nil, 168...180) { $0.elbow() },
        Rule("spalle davanti alle mani (cm)", 1, 18...50) { $0.s.L.sh.z - $0.s.L.wr.z },
        Rule("baricentro sopra le mani (cm dal polso)", 1, -3...15) { o in o.com(0, V3()).z - o.s.L.wr.z },
        Rule("piedi staccati da terra (cm)", 1, 8...90) { min($0.s.lL.an.y, $0.s.lR.an.y) },
        Rule("scapole protratte, spalle sopra il bacino o al pari (cm)", 1, -12...10) { $0.s.L.sh.y - $0.s.pelvis.o.y }
    ]
    if tuck {
        rules.append(Rule("ginocchia raccolte al petto (gradi)", 1, 20...75) { $0.knee() })
        rules.append(Rule("schiena leggermente arrotondata", 1, 8...30) { $0.spine })
    } else {
        rules.append(Rule("corpo orizzontale (gradi dalla verticale)", 1, 84...96) { $0.trunk })
        rules.append(Rule("corpo in linea: anca", 1, 170...180) { $0.hip() })
        rules.append(Rule("ginocchia tese", nil, 170...180) { $0.knee() })
    }
    var m = Move(id: tuck ? "tuck_planche" : "planche", title: tuck ? "Planche raccolta" : "Planche", primary: [.spalle], secondary: [.addome, .petto], cam: Cam(az: 66, el: 9), rest: 1,
        pose: pose, props: { _, _ in var q = Props(); q.mat(z0: -130, z1: 60, half: 30); return q }, rules: rules, covers: [tuck ? "tuck_planche" : "planche"], note: spNoSource)
    m.feetMove = true
    return m
}

private func spTreadmill() -> Move {
    let deck: Float = 12
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.pitch = 3; p.lum = V3(-1, 0, 0); p.tho = V3(-2, 0, 0); p.root.z = 1
        spGait(&p, t)
        p.root.y += deck
        p.legs { s in
            var f = t + (s > 0 ? 0 : 0.5); f -= floor(f)
            var z: Float, y = Dim.ankleY + deck, drop: Float = 0
            if f < 0.6 { z = lerp(21, -21, f / 0.6) }
            else { let q = (f - 0.6) / 0.4; z = lerp(-21, 21, smooth01(q)); y += 7 * sin(.pi * q); drop = 0.22 * sin(.pi * q) }
            return .ik(V3(s * 9.5, y, z + 2), pole: V3(s * 0.06, 0, 1), toe: V3(s * 0.07, -drop, 1))
        }
        p.arms { s in
            let a = 16 * cos(2 * .pi * t) * (s > 0 ? -1 : 1)
            return .fk(dirS(a, out: 8, side: s), dirS(a + 22, out: 4, side: s))
        }
        return p
    }
    var m = Move(id: "treadmill_walk", title: "Camminata su tapis roulant", primary: [.quadricipiti], secondary: [.glutei, .polpacci, .femorali], cam: Cam(az: 66, el: 13), rest: 0, frames: 30, loop: true,
        pose: pose,
        props: { _, _ in
            var q = Props()
            q.box(V3(0, deck / 2, 4), V3(24, deck / 2, 62), round: 2)
            q.box(V3(0, deck + 3, 70), V3(24, 6, 7), round: 3)
            for s: Float in [-1, 1] {
                q.cap(V3(s * 27, 4, 68), V3(s * 27, 108, 74), 2.6)
                q.cap(V3(s * 27, 100, 73), V3(s * 27, 98, 34), 2)
            }
            q.box(V3(0, 114, 75), V3(30, 8, 3.5), round: 2)
            return q
        },
        rules: [
            Rule("un piede sempre sul nastro (cm del più basso)", nil, -0.2...0.6) { min($0.s.lL.an.y, $0.s.lR.an.y) - Dim.ankleY - deck },
            Rule("busto eretto", nil, 0...7) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("gomiti morbidi durante l'oscillazione", nil, 135...175) { $0.elbow() },
            Rule("passo naturale (cm fra le caviglie)", nil, 0...46) { abs($0.s.lL.an.z - $0.s.lR.an.z) },
            Rule("la persona resta sul nastro (cm dal centro)", nil, -55...60) { $0.s.lL.an.z - 4 }
        ], covers: ["treadmill"], note: spNoSource)
    m.feetMove = true
    return m
}

private func spWristRoller() -> Move {
    let base = spStand(half: 11, out: 8, z: 4)
    func phi(_ t: Float, _ s: Float) -> Float { s * 32 * sin(2 * .pi * 2.5 * t) }
    func stick(_ k: Skel, _ t: Float) -> V3 { let sh = k.L.sh; return V3(0, sh.y - 1, sh.z + 54.0 + Dim.grip * cos(rad(phi(t, 1)))) }
    func pose(_ t: Float) -> Pose {
        var p = base
        spArmsFrom(&p) { s, k in
            let c = stick(k, t), a = rad(phi(t, s))
            let h = V3(0, sin(a), cos(a))
            return .fist(V3(s * 13, c.y, c.z) - h * Dim.grip, pole: V3(s * 0.4, -1, 0), hand: h)
        }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    func weight(_ k: Skel, _ t: Float) -> V3 { let c = stick(k, t); return V3(0, lerp(30, c.y - 14, t), c.z) }
    var m = Move(id: "wrist_roller", title: "Wrist roller", primary: [], secondary: [.spalle], cam: Cam(az: 62, el: 10), rest: 0.5, frames: 36,
        pose: pose,
        props: { k, t in
            var q = Props()
            let c = stick(k, t), w = weight(k, t)
            q.cap(V3(-22, c.y, c.z), V3(22, c.y, c.z), 2)
            q.cable(c, w)
            q.disc(w, axis: V3(1, 0, 0), r: 10, thick: 3)
            return q
        },
        rules: [
            Rule("braccia tese in avanti", nil, 160...180) { $0.elbow() },
            Rule("bastone all'altezza delle spalle (cm)", nil, -5...4) { o in stick(o.s, o.t).y - o.s.L.sh.y },
            Rule("bastone orizzontale: mani alla stessa quota (cm)", nil, -1...1) { $0.s.L.grip.y - $0.s.R.grip.y },
            Rule("in partenza il peso è in basso (cm da terra)", 0, 15...50) { o in weight(o.s, 0).y },
            Rule("alla fine il peso arriva al bastone (cm sotto)", 1, 8...18) { o in stick(o.s, 1).y - weight(o.s, 1).y },
            Rule("busto eretto", nil, 0...6) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine }
        ], covers: ["fx_wrist_roller"], load: 4, note: spNoSource)
    m.seconds = 3
    return m
}

private func spPlateSqueeze() -> Move {
    let base = spStand(half: 11, out: 8, z: 1)
    let half: Float = 2.6
    func c(_ k: Skel) -> V3 { k.chest.pt(V3(0, 11, 36)) }
    func pose(_ t: Float) -> Pose {
        var p = base
        let q = smooth01((t - 0.15) / 0.5)
        p.protract = lerp(-1, 1.5, q); p.shrug = -1
        spArmsFrom(&p) { s, k in
            let m = c(k)
            return .palm(V3(s * (half + 3.3), m.y - 4, m.z - 7), pole: V3(s, lerp(-0.7, -0.45, q), 0), hand: V3(-s * 0.08, 0.4, 1))
        }
        p.grips { _ in V3(0, 1, 0) }
        return p
    }
    return Move(id: "plate_squeeze_standing", title: "Presa con disco tra i palmi", primary: [.petto], secondary: [.spalle], cam: Cam(az: 14, el: 12), rest: 0.7,
        pose: pose,
        props: { k, _ in var q = Props(); q.disc(c(k), axis: V3(1, 0, 0), r: 20, thick: half); return q },
        rules: [
            Rule("disco davanti al petto (cm sotto le spalle)", nil, 4...20) { o in o.s.L.sh.y - c(o.s).y },
            Rule("palmi contro le facce del disco (cm laterali)", nil, 4.5...7.5) { abs($0.s.L.wr.x) },
            Rule("mani simmetriche (cm)", nil, -0.6...0.6) { $0.s.L.wr.x + $0.s.R.wr.x },
            Rule("gomiti flessi", nil, 60...130) { $0.elbow() },
            Rule("busto eretto", nil, 0...6) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine }
        ], covers: ["fx_standing_olympic_plate_hand_squeeze"], note: spNoSource)
}

private func spNeckProne() -> Move {
    let top: Float = 45
    func go(_ t: Float) -> Float { smooth01((t - 0.1) / 0.7) }
    func disc(_ k: Skel) -> (V3, V3) { let n = k.head.dir(V3(0, 0, -1)); return (k.head.pt(V3(0, 15, -11.5)), n) }
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.pitch = 90; p.root = V3(0, top + 10.8, 0)
        p.neck = V3(lerp(32, -34, go(t)), 0, 0)
        p.legs { s in .fk(V3(s * 0.05, -0.04, -1), V3(s * 0.04, -0.03, -1), V3(0, -0.8, -0.6)) }
        spArmsFrom(&p, [-1]) { s, k in
            let (c, n) = disc(k)
            let w = c + n * 5 + V3(s * 7, 0, -1)
            return .palm(w, pole: V3(s, -0.1, 0.1), hand: V3(-s, 0, 0.25))
        }
        p.armL = .fk(V3(0.35, -1, 0.1), V3(0, -1, 0.15))
        p.gripAxisR = V3(0, 0, 1)
        return p
    }
    var m = Move(id: "neck_extension_prone_plate", title: "Collo da prono con disco", primary: [], secondary: [.schiena], cam: Cam(az: 74, el: 12), rest: 0.6,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.bench(z0: -88, z1: 40, top: top, half: 14)
            let (c, n) = disc(k); q.disc(c, axis: n, r: 10.5, thick: 1.8)
            return q
        },
        rules: [
            Rule("petto appoggiato alla panca (cm)", nil, -1.8...1) { o in (15...40).map { bodyDist(o.b, V3(0, top, Float($0)), groups: [G.torso]) }.min()! },
            Rule("testa libera oltre il bordo (cm)", nil, 3...40) { o in o.s.head.pt(V3(0, 14, 0)).z - 40 },
            Rule("in partenza mento verso il basso (inclinazione del collo)", 0, 22...45) { $0.headTilt },
            Rule("in alto lo sguardo è in avanti (verticale dello sguardo)", 1, -0.25...0.35) { $0.s.head.dir(V3(0, 0, 1)).y * -1 - 0.5 },
            Rule("disco appoggiato sulla nuca (cm)", nil, -0.8...2) { o in let (c, n) = disc(o.s); return bodyDist(o.b, c - n * 1.8, groups: [G.head]) },
            Rule("busto fermo, orizzontale", nil, 86...94) { $0.trunk }
        ], covers: ["fx_lying_face_down_plate_neck_resistance"], note: spNoSource)
    m.focus = (V3(0, 58, 40), 40)
    return m
}

/// Supino a terra, ginocchia piegate, testa verso -Z.
private func spSupineFloor() -> Pose {
    var p = Pose(); p.pitch = -90; p.root = V3(0, 11.5, 0); p.neck = V3(6, 0, 0)
    p.legs { s in .ik(V3(s * 14, Dim.ankleY, 48), pole: V3(s * 0.12, 1, 0.2), toe: V3(s * 0.15, 0, 1)) }
    return p
}
private func spSupineBase(_ rules: inout [Rule]) {
    rules += [
        Rule("schiena a terra (cm del dorso)", nil, -1.8...1.5) { o in (-40 ... -5).map { bodyDist(o.b, V3(0, 0, Float($0)), groups: [G.torso]) }.min()! },
        Rule("ginocchia piegate, piedi a terra", nil, 55...125) { $0.knee() }
    ]
}

private func spSupineChestThrow() -> Move {
    let r: Float = 12
    func go(_ t: Float) -> Float { smooth01((t - 0.12) / 0.5) }
    func fly(_ t: Float) -> Float { smooth01((t - 0.62) / 0.38) }
    func pose(_ t: Float) -> Pose {
        var p = spSupineFloor()
        let u = go(t)
        spArmsFrom(&p) { s, k in
            let sh = k.arm(s).sh
            let w = V3(s * (r + 1.5), lerp(sh.y + 20, sh.y + 53.8, u), lerp(sh.z + 16, sh.z + 4, u))
            return .palm(w, pole: V3(s, -0.5, 0.35), hand: V3(-s * 0.12, 1, lerp(-0.35, -0.05, u)))
        }
        return p
    }
    func ball(_ k: Skel, _ t: Float) -> V3 { (k.L.wr + k.R.wr) / 2 + V3(0, 6 + 34 * fly(t), -3 * (1 - fly(t))) }
    var rules: [Rule] = [
        Rule("in partenza palla sul petto (cm sopra il dorso)", 0, 28...50) { o in ball(o.s, 0).y },
        Rule("palla davanti al petto, non sul viso (cm verso i piedi)", 0, 2...25) { o in ball(o.s, 0).z - o.s.L.sh.z },
        Rule("braccia distese al rilascio", 0.62, 160...180) { $0.elbow() },
        Rule("palla lanciata in alto (cm sopra le mani)", 1, 25...60) { o in ball(o.s, 1).y - o.s.L.wr.y },
        Rule("mani ai lati della palla (cm)", nil, 25...30) { $0.s.L.wr.x - $0.s.R.wr.x }
    ]
    spSupineBase(&rules)
    return Move(id: "supine_chest_throw_medicine_ball", title: "Lancio al petto da supino", primary: [.petto], secondary: [.tricipiti, .spalle], cam: Cam(az: 58, el: 12), rest: 0.6,
        pose: pose,
        props: { k, t in var q = Props(); q.mat(z0: -92, z1: 62, half: 32); let l = q.label(); q.plateLabels.insert(l); q.ball(ball(k, t), r, label: l); return q },
        rules: rules, covers: ["fx_supine_chest_throw"], note: spNoSource)
}

private func spSupineOverThrow(one: Bool) -> Move {
    let r: Float = one ? 6 : 11
    // gradi dalla direzione dei piedi: 90 = verso il soffitto, 180 = dietro la testa
    func ang(_ t: Float) -> Float { t < 0.4 ? lerp(88, 168, smooth01(t / 0.4)) : lerp(168, 72, smooth01((t - 0.45) / 0.3)) }
    func fly(_ t: Float) -> Float { smooth01((t - 0.75) / 0.25) }
    func dir(_ t: Float) -> V3 { let a = rad(ang(t)); return V3(0, sin(a), cos(a)) }
    let sides: [Float] = one ? [-1] : [1, -1]
    func pose(_ t: Float) -> Pose {
        var p = spSupineFloor()
        p.armL = .fk(V3(0.3, -0.05, 1), V3(0.12, 0, 1))
        spArmsFrom(&p, sides) { s, k in
            let sh = k.arm(s).sh
            let w = V3(one ? sh.x - 3 : s * (r + 1.5), sh.y, sh.z) + dir(t) * 53
            let d = dir(t)
            return .palm(w, pole: V3(s, 0.3, 0.3), hand: one ? d : V3(-s * 0.1, d.y, d.z))
        }
        return p
    }
    func ball(_ k: Skel, _ t: Float) -> V3 {
        let base = one ? k.R.wr : (k.L.wr + k.R.wr) / 2
        return base + dir(t) * (one ? r + 4 : 7) + V3(0, 14, 44) * fly(t)
    }
    var rules: [Rule] = [
        Rule("in partenza palla sopra il petto (gradi dalla direzione dei piedi)", 0, 80...100) { _ in ang(0) },
        Rule("palla portata dietro la testa (cm oltre le spalle)", 0.4, 30...70) { o in o.s.R.sh.z - ball(o.s, 0.4).z },
        Rule("la palla non tocca terra (cm)", nil, 0...120) { o in ball(o.s, o.t).y - r },
        Rule("braccio semidisteso", nil, 140...180) { $0.elbow(-1) },
        Rule("lancio in avanti e in alto (cm verso i piedi oltre le spalle)", 1, 25...110) { o in ball(o.s, 1).z - o.s.R.sh.z },
        Rule("tronco fermo", nil, -12...6) { $0.spine }
    ]
    spSupineBase(&rules)
    var m = Move(id: one ? "supine_overhead_throw_one_arm" : "supine_overhead_throw_two_arm", title: one ? "Lancio sopra la testa da supino a un braccio" : "Lancio sopra la testa da supino a due braccia", primary: [.schiena], secondary: [.addome, .spalle], cam: Cam(az: 66, el: 12), rest: 0.4, frames: 30,
        pose: pose,
        props: { k, t in var q = Props(); q.mat(z0: -118, z1: 62, half: 32); let l = q.label(); q.plateLabels.insert(l); q.ball(ball(k, t), r, label: l); return q },
        rules: rules, covers: [one ? "fx_supine_one_arm_overhead_throw" : "fx_supine_two_arm_overhead_throw"], note: spNoSource)
    m.oneWay = true
    return m
}

private enum SpHip { case backward, scoop }
/// Accosciata a metà con la palla fra le gambe, poi estensione e lancio (indietro sopra la testa, o avanti e in alto).
private func spHipThrow(_ kind: SpHip) -> Move {
    let r: Float = 11
    let back = kind == .backward
    // braccio: angolo dalla verticale in basso, verso +Z
    func down(_ t: Float) -> Float { smooth01(t / 0.35) }
    func up(_ t: Float) -> Float { smooth01((t - 0.36) / 0.53) }
    func fly(_ t: Float) -> Float { smooth01((t - 0.86) / 0.14) }
    func ang(_ t: Float) -> Float { t < 0.36 ? lerp(24, -6, down(t)) : lerp(-6, back ? 172 : 115, up(t)) }
    func dir(_ t: Float) -> V3 { let a = rad(ang(t)); return V3(0, -cos(a), sin(a)) }
    func body(_ t: Float) -> Pose {
        var p = Pose()
        let d = down(t) * (1 - up(t)), e = up(t)
        p.plant(half: 24, out: 16)
        p.pitch = lerp(10, 42, d) - (back ? 6 : 1) * e; p.lum = V3(lerp(0, 2, d) - (back ? 3 : 0) * e, 0, 0); p.tho = V3(lerp(0, 2, d) - (back ? 2 : 0) * e, 0, 0)
        p.neck = V3(lerp(-6, -22, d), 0, 0)
        let base = lerp(Dim.hipY - 8, 61, d)
        p.root = V3(0, lerp(base, Dim.hipY - 1, e), lerp(-5, -17, d) + 6 * e)
        return p
    }
    func pose(_ t: Float) -> Pose {
        var p = body(t)
        spArmsFrom(&p) { s, k in
            let sh = k.arm(s).sh, d = dir(t)
            let w = V3(s * (r + 1.5), sh.y, sh.z) + d * 53.4
            return .palm(w, pole: V3(s, 0, -0.3), hand: V3(-s * 0.12, d.y, d.z))
        }
        return p
    }
    func ball(_ k: Skel, _ t: Float) -> V3 { (k.L.wr + k.R.wr) / 2 + dir(t) * 7 + (back ? V3(0, 4, -42) : V3(0, 30, 42)) * fly(t) }
    var rules: [Rule] = [
        Rule("accosciata: ginocchio", 0.36, 80...125) { $0.knee() },
        Rule("accosciata: palla fra le gambe (cm da terra)", 0.36, 15...55) { o in ball(o.s, 0.36).y },
        Rule("schiena neutra", nil, -12...10) { $0.spine },
        Rule("al lancio gambe e anche estese", 0.84, 160...180) { $0.knee() },
        Rule("braccia quasi tese", nil, 150...180) { $0.elbow() },
        Rule("ginocchia in linea con le punte", nil, 0...14) { $0.kneeTrack() },
        Rule("la palla non attraversa il corpo (cm)", nil, -0.6...200) { o in spBallGap(o, ball(o.s, o.t), r) }
    ]
    if back {
        rules.append(Rule("rilascio sopra la testa (cm sopra il capo)", 0.84, -2...50) { o in ball(o.s, 0.84).y - o.s.head.pt(V3(0, 26, 0)).y })
        rules.append(Rule("la palla finisce dietro (cm oltre le spalle)", 1, 20...110) { o in o.s.L.sh.z - ball(o.s, 1).z })
    } else {
        rules.append(Rule("la palla finisce avanti (cm oltre le spalle)", 1, 50...130) { o in ball(o.s, 1).z - o.s.L.sh.z })
        rules.append(Rule("la palla finisce in alto (cm sopra le spalle)", 1, 5...80) { o in ball(o.s, 1).y - o.s.L.sh.y })
    }
    var m = Move(id: back ? "backward_overhead_throw_medicine_ball" : "scoop_throw_medicine_ball", title: back ? "Lancio della palla medica all'indietro" : "Lancio a cucchiaio con palla medica", primary: back ? [.glutei, .spalle] : [.glutei, .quadricipiti], secondary: back ? [.femorali, .schiena] : [.spalle, .femorali], cam: Cam(az: 68, el: 10), rest: 0.36, frames: 38,
        pose: pose,
        props: { k, t in var q = Props(); let l = q.label(); q.plateLabels.insert(l); q.ball(ball(k, t), r, label: l); return q },
        rules: rules, covers: [back ? "fx_backward_medicine_ball_throw" : "fx_medicine_ball_scoop_throw"], note: spNoSource)
    m.oneWay = true
    return m
}

private func spRotationalThrow() -> Move {
    let r: Float = 11
    // -1 = caricato verso l'anca lontana (destra), +1 = ruotato verso il muro (sinistra)
    func turn(_ t: Float) -> Float { t < 0.35 ? -smooth01(t / 0.35) : -1 + 2 * smooth01((t - 0.4) / 0.36) }
    func fly(_ t: Float) -> Float { smooth01((t - 0.76) / 0.24) }
    func body(_ t: Float) -> Pose {
        let q = turn(t), load = max(0, -q)
        var p = Pose(); p.plant(half: 19, out: 18)
        p.root = V3(-4 * load + 3 * max(0, q), Dim.hipY - 5.6 - 2.4 * load, -2)
        p.yaw = 20 * q; p.pitch = 8; p.tho = V3(1, 14 * q, 0); p.lum = V3(1, 8 * q, 0); p.neck = V3(-6, 4 * q, 0)
        return p
    }
    // la palla gira attorno al busto all'altezza delle anche
    func path(_ k: Skel, _ t: Float) -> V3 {
        let a = rad(62 * turn(t)), c = k.pelvis.o
        return V3(c.x + 38 * sin(a), c.y + 6, c.z + 38 * cos(a) * 0.95 + 4)
    }
    func pose(_ t: Float) -> Pose {
        var p = body(t)
        spArmsFrom(&p) { s, k in
            let c = path(k, t), side = k.pelvis.r * V3(1, 0, 0)
            let a = rad(62 * turn(t)), across = V3(cos(a), 0, -sin(a))
            _ = side
            let w = c + across * (s * (r + 1.5)) + V3(0, 5, -3)
            return .palm(w, pole: V3(s * 0.8, -0.3, -0.5), hand: normalize(c - k.arm(s).sh))
        }
        return p
    }
    func ball(_ k: Skel, _ t: Float) -> V3 { (k.L.wr + k.R.wr) / 2 + normalize(path(k, t) - k.chest.pt(V3(0, 18, 0))) * 7 + V3(40, 10, 6) * fly(t) }
    var m = Move(id: "rotational_throw_medicine_ball", title: "Lancio rotatorio con palla medica", primary: [.addome], secondary: [.spalle, .glutei], cam: Cam(az: 22, el: 12), rest: 0.35, frames: 32,
        pose: pose,
        props: { k, t in
            var q = Props()
            q.box(V3(102, 75, 0), V3(3, 75, 45), round: 1)
            let l = q.label(); q.plateLabels.insert(l); q.ball(ball(k, t), r, label: l); return q
        },
        rules: [
            Rule("caricato: palla verso l'anca lontana dal muro (cm)", 0.35, -50 ... -18) { o in ball(o.s, 0.35).x },
            Rule("palla all'altezza dell'anca (cm sopra il bacino)", 0.35, -8...20) { o in ball(o.s, 0.35).y - o.s.pelvis.o.y },
            Rule("rilascio verso il muro (cm verso il muro)", 0.76, 18...60) { o in ball(o.s, 0.76).x },
            Rule("la palla arriva al muro (cm dalla parete)", 1, 0...16) { o in 99 - r - ball(o.s, 1).x },
            Rule("anche e busto ruotano verso il muro (gradi)", 0.76, 25...70) { o in let f = o.s.chest.dir(V3(0, 0, 1)); return atan2(f.x, f.z) * 180 / .pi },
            Rule("ginocchia morbide", nil, 130...175) { $0.knee() },
            Rule("schiena neutra", nil, -12...8) { $0.spine },
            Rule("la palla non attraversa il corpo (cm)", nil, -0.8...200) { o in spBallGap(o, ball(o.s, o.t), r) }
        ], covers: ["medicine_ball_rotational_throw"], note: spNoSource)
    m.oneWay = true
    return m
}

private func spSledProps(_ q: inout Props, z: Float) {
    for s: Float in [-1, 1] { q.box(V3(s * 27, 3, z), V3(3, 3, 30), round: 2) }
    q.box(V3(0, 8, z), V3(24, 2, 20), round: 1)
    let l = q.label(); q.plateLabels.insert(l); q.cyl(V3(0, 11, z), V3(0, 19, z), 18, round: 1, label: l)
    q.box(V3(0, 26, z), V3(2.4, 18, 2.4), round: 1)
}

/// Di fronte alla slitta: le due mani tirano le corde al petto e la slitta si avvicina.
private func spSledRow() -> Move {
    func go(_ t: Float) -> Float { smooth01((t - 0.08) / 0.72) }
    func pose(_ t: Float) -> Pose {
        let u = go(t)
        var p = Pose(); p.plant(half: 15, out: 12)
        p.root = V3(0, Dim.hipY - 6, -6); p.pitch = lerp(17, 8, u); p.lum = V3(-1, 0, 0); p.tho = V3(lerp(0, -3, u), 0, 0); p.neck = V3(-8, 0, 0)
        p.protract = lerp(3, -3, u)
        spArmsFrom(&p) { s, k in
            let sh = k.arm(s).sh
            let a = sh + V3(-s * 6, -19, 58), b = k.chest.pt(V3(s * 17, 5, 16))
            return .grip(lerp(a, b, u), pole: V3(s * lerp(0.8, 0.45, u), -0.5, lerp(-0.3, -1, u)))
        }
        p.grips { _ in V3(0, 1, 0) }
        return p
    }
    func sledZ(_ t: Float) -> Float { 170 - 34 * go(t) }
    var m = Move(id: "sled_row_rope", title: "Rematore con slitta", primary: [.schiena], secondary: [.bicipiti, .spalle], cam: Cam(az: 68, el: 11), rest: 0.75, frames: 30,
        pose: pose,
        props: { k, t in
            var q = Props(); let z = sledZ(t); spSledProps(&q, z: z)
            for s: Float in [-1, 1] { let g = k.arm(s).grip; q.cap(g - V3(0, 5, 0), g + V3(0, 5, 0), 1.6); q.cable(V3(0, 42, z), g) }
            return q
        },
        rules: [
            Rule("in partenza braccia tese in avanti", 0, 155...180) { $0.elbow() },
            Rule("alla fine gomiti dietro il busto (cm)", 1, 3...30) { o in o.s.L.sh.z - o.s.L.el.z },
            Rule("mani al petto (cm sotto le spalle)", 1, 10...32) { $0.s.L.sh.y - $0.s.L.grip.y },
            Rule("busto leggermente inclinato", nil, 3...22) { $0.trunk },
            Rule("ginocchia flesse, piedi stabili", nil, 130...170) { $0.knee() },
            Rule("schiena neutra", nil, -12...6) { $0.spine }
        ], covers: ["fx_sled_row"], note: spNoSource)
    m.oneWay = true
    return m
}

/// Di spalle alla slitta, un piede avanti: estensione dei gomiti da dietro la testa.
private func spSledTriceps() -> Move {
    func go(_ t: Float) -> Float { smooth01((t - 0.1) / 0.7) }
    func pose(_ t: Float) -> Pose {
        let u = go(t)
        var p = Pose(); p.pitch = 12; p.lum = V3(-1, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(-6, 0, 0)
        p.root = V3(0, Dim.hipY - 8, 0)
        p.legL = .ik(V3(11, Dim.ankleY, 24), pole: V3(0.1, 0, 1), toe: V3(0.1, 0, 1))
        p.legR = .ik(V3(-11, Dim.ankleY, -22), pole: V3(-0.1, 0, 1), toe: V3(-0.14, 0, 1))
        spArmsFrom(&p) { s, k in
            let sh = k.arm(s).sh
            // gomito fermo vicino alla testa, avambraccio che si distende avanti e in alto
            let upper = normalize(V3(-s * 0.08, 0.86, 0.5))
            let a = rad(lerp(-106, 22, u))
            let fore = normalize(V3(-s * 0.22 * (1 - u), cos(a), sin(a)))
            _ = sh
            return .fk(upper, fore)
        }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    func sledZ(_ t: Float) -> Float { -175 + 30 * go(t) }
    var m = Move(id: "sled_overhead_triceps_extension_rope", title: "Estensioni tricipiti con slitta", primary: [.tricipiti], secondary: [.addome], cam: Cam(az: 68, el: 11), rest: 0.5, frames: 30,
        pose: pose,
        props: { k, t in
            var q = Props(); let z = sledZ(t); spSledProps(&q, z: z)
            let c = (k.L.grip + k.R.grip) / 2
            for s: Float in [-1, 1] { let g = k.arm(s).grip; q.cable(V3(0, 42, z), g) }
            q.cap(c - V3(7, 0, 0), c + V3(7, 0, 0), 1.4)
            return q
        },
        rules: [
            Rule("in partenza mani dietro la testa (cm)", 0, 4...35) { o in o.s.head.pt(V3(0, 14, 0)).z - o.gripC.z },
            Rule("in partenza gomito ben piegato", 0, 35...80) { $0.elbow() },
            Rule("alla fine braccia distese", 1, 162...180) { $0.elbow() },
            Rule("gomiti vicini alla testa (cm fra i gomiti)", nil, 18...46) { abs($0.s.L.el.x - $0.s.R.el.x) },
            Rule("gomiti fermi e alti (cm sopra le spalle)", nil, 16...32) { $0.s.L.el.y - $0.s.L.sh.y },
            Rule("busto appena inclinato", nil, 5...20) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine }
        ], covers: ["fx_sled_overhead_triceps_extension"], note: spNoSource)
    m.oneWay = true
    return m
}

private func spSledgehammer() -> Move {
    let tireZ: Float = 149
    func go(_ t: Float) -> Float { smooth01((t - 0.08) / 0.78) }
    // impugnatura bassa e direzione del manico (dalla mano bassa verso la testa della mazza)
    func base(_ u: Float) -> V3 {
        let a = V3(-9, 141, 17), b = V3(0, 157, 29), c = V3(0, 75.5, 49.4)
        return u < 0.45 ? lerp(a, b, smooth01(u / 0.45)) : lerp(b, c, smooth01((u - 0.45) / 0.55))
    }
    func dir(_ u: Float) -> V3 { let a = rad(lerp(-62, 121, u)); return normalize(V3(-0.28 * max(0, 1 - 2.2 * u), cos(a), sin(a))) }
    func pose(_ t: Float) -> Pose {
        let u = go(t), hit = smooth01((u - 0.45) / 0.55)
        var p = Pose(); p.plant(half: 15, out: 14)
        p.root = V3(0, Dim.hipY - 4 - 14 * hit, -2 - 10 * hit)
        p.pitch = lerp(-2, 34, hit); p.yaw = -10 * (1 - min(1, u * 2)); p.tho = V3(-1, -16 * (1 - min(1, u * 2)), 0); p.lum = V3(-1, 0, 0)
        p.neck = V3(lerp(0, -14, hit), 14 * (1 - min(1, u * 2)), 0)
        let slide = lerp(24, 4, smooth01((u - 0.3) / 0.45))
        spArmsFrom(&p) { s, k in
            let g = base(u) + (s > 0 ? V3(0, 0, 0) : dir(u) * slide)
            let pole = slerpDir(V3(s * 0.9, -0.7, 0.2), V3(s * 0.7, -0.8, -0.2), u)
            return .grip(g, pole: pole)
        }
        p.grips { _ in dir(u) }
        return p
    }
    func head(_ u: Float) -> V3 { base(u) + dir(u) * 82 }
    var m = Move(id: "sledgehammer_tire_strike", title: "Colpi con la mazza sul pneumatico", primary: [.addome], secondary: [.spalle, .schiena], cam: Cam(az: 66, el: 11), rest: 0.55, frames: 36,
        pose: pose,
        props: { _, t in
            var q = Props()
            let tl = q.label(); q.plateLabels.insert(tl); q.cyl(V3(0, 0, tireZ), V3(0, 26, tireZ), 46, round: 8, label: tl)
            let hl = q.label(); q.cyl(V3(0, 25.6, tireZ), V3(0, 26.6, tireZ), 22, round: 0.4, label: hl)
            let u = go(t), d = dir(u), h = head(u), side = V3(1, 0, 0)
            q.cap(base(u) - d * 6, h, 1.8)
            let n = normalize(cross(side, d)), l = q.label(); q.plateLabels.insert(l)
            q.cyl(h - n * 11, h + n * 11, 6, round: 1, label: l)
            return q
        },
        rules: [
            Rule("in alto la mazza è sopra la spalla destra (cm sopra)", 0, 10...80) { o in head(0).y - o.s.R.sh.y },
            Rule("in alto la testa della mazza è dietro (cm oltre le spalle)", 0, 30...90) { o in o.s.R.sh.z - head(0).z },
            Rule("all'impatto la mazza tocca il pneumatico (cm sopra il bordo)", 1, -1...9) { _ in head(1).y - 6 - 27 },
            Rule("colpo sulla faccia del pneumatico (cm oltre il bordo vicino)", 1, 6...30) { _ in head(1).z - (tireZ - 46) },
            Rule("braccia quasi tese nel colpo", 1, 140...180) { $0.elbow() },
            Rule("all'impatto ginocchia flesse", 1, 105...160) { $0.knee() },
            Rule("schiena neutra", nil, -12...8) { $0.spine },
            Rule("la mazza non attraversa la testa (cm)", nil, 1...300) { o in
                let u = go(o.t)
                return (0...16).map { bodyDist(o.b, base(u) + dir(u) * (Float($0) * 5.1), groups: [G.head]) }.min()! - 1.8
            }
        ], covers: ["fx_sledgehammer_swings"], note: spNoSource)
    m.oneWay = true
    return m
}

private func spTireFlip() -> Move {
    let pivot: Float = 128, rad0: Float = 50, th: Float = 28
    // gradi di ribaltamento attorno allo spigolo lontano
    func theta(_ t: Float) -> Float {
        if t < 0.4 { return 48 * smooth01((t - 0.06) / 0.34) }
        if t < 0.72 { return 48 + 37 * smooth01((t - 0.4) / 0.32) }
        return 85 + 95 * smooth01((t - 0.76) / 0.22)
    }
    // punto del pneumatico: d = distanza dallo spigolo lontano verso chi solleva, h = spessore
    func pt(_ a: Float, _ d: Float, _ h: Float, _ x: Float = 0) -> V3 {
        let c = cos(rad(a)), sn = sin(rad(a))
        // oltre la verticale il pneumatico poggia e gira sull'altro spigolo, fino a cadere piatto
        let o = a > 90 ? V3(0, -th * c, th * (1 - sn)) : V3()
        return V3(x, d * sn + h * c, pivot - d * c + h * sn) + o
    }
    func body(_ t: Float) -> Pose {
        let up = smooth01((t - 0.08) / 0.32), walk = smooth01((t - 0.42) / 0.3), push = smooth01((t - 0.72) / 0.24)
        var p = Pose(); p.lum = V3(1, 0, 0); p.tho = V3(1, 0, 0)
        p.pitch = lerp(lerp(77, 30, up), lerp(25, 36, push), walk)
        p.neck = V3(lerp(-30, -10, up), 0, 0)
        p.root = V3(0, lerp(lerp(47.8, 83, up), lerp(85, 79, push), walk), lerp(-3, 7, up) + 46 * walk + 12 * push)
        func foot(_ s: Float, _ a: Float, _ b: Float) -> Leg {
            let w = smooth01((t - a) / (b - a)), lift = 7 * sin(.pi * w)
            return .ik(V3(s * lerp(25, 17, w), Dim.ankleY + lift, lerp(-4, s > 0 ? 64 : 30, w)), pole: V3(s * 0.45, 0, 1), toe: V3(s * 0.35, 0, 1))
        }
        p.legL = foot(1, 0.44, 0.58); p.legR = foot(-1, 0.56, 0.7)
        return p
    }
    func hands(_ t: Float, _ s: Float) -> V3 {
        let a = theta(t), sw = smooth01((t - 0.42) / 0.26)
        // prima sotto lo spigolo vicino, poi sulla faccia inferiore per spingere
        let grip = pt(a, 98, 2, s * 27), press = pt(a, 88, -5, s * 24)
        var g = lerp(grip, press, sw)
        // in fondo le mani lasciano il pneumatico che cade
        let free = smooth01((t - 0.76) / 0.24)
        if free > 0 { g = lerp(pt(theta(0.76), 88, -5, s * 24), V3(s * 22, 102, 110), free) }
        return g
    }
    func pose(_ t: Float) -> Pose {
        var p = body(t)
        spArmsFrom(&p) { s, k in .grip(hands(t, s), pole: V3(s, -0.4, lerp(0.2, -0.8, smooth01((t - 0.4) / 0.2)))) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    var m = Move(id: "tire_flip", title: "Ribaltamento del pneumatico", primary: [.glutei, .quadricipiti], secondary: [.schiena, .spalle, .femorali], cam: Cam(az: 74, el: 10), rest: 0.4, frames: 56,
        pose: pose,
        props: { _, t in
            var q = Props()
            let a = theta(t), c = pt(a, rad0, th / 2) + V3(0, 0.8 * (1 - smooth01(a / 20) + smooth01((a - 160) / 20)), 0), n = normalize(pt(a, rad0, th) - pt(a, rad0, 0))
            let l = q.label(); q.plateLabels.insert(l); q.cyl(c - n * (th / 2), c + n * (th / 2), rad0, round: 8, label: l)
            for sg: Float in [-1, 1] { let h = q.label(); q.cyl(c + n * (sg * (th / 2 - 0.4)), c + n * (sg * (th / 2 + 0.6)), 24, round: 0.4, label: h) }
            return q
        },
        rules: [
            Rule("in partenza fianchi bassi: ginocchio", 0, 60...110) { $0.knee() },
            Rule("in partenza mani sotto il bordo (cm da terra)", 0, 0...10) { $0.gripC.y },
            Rule("schiena neutra", nil, -12...8) { $0.spine },
            Rule("la spinta parte dalle gambe: ginocchia distese in salita", 0.4, 125...175) { $0.knee() },
            Rule("pneumatico quasi verticale prima di spingere (gradi)", 0.72, 75...95) { _ in theta(0.72) },
            Rule("pneumatico ribaltato, piatto a terra (gradi)", 1, 178...181) { _ in theta(1) },
            Rule("pneumatico mai sotto il pavimento (cm)", nil, -0.5...200) { o in [pt(theta(o.t), 0, 0), pt(theta(o.t), 0, th), pt(theta(o.t), 100, 0), pt(theta(o.t), 100, th)].map(\.y).min()! },
            Rule("petto vicino al pneumatico in partenza (cm)", 0, -1...22) { o in pt(0, 100, th).z - o.s.chest.pt(V3(0, 10, 12)).z < 0 ? max(0, o.s.chest.pt(V3(0, 10, 12)).y - th) : pt(0, 100, th).z - o.s.chest.pt(V3(0, 10, 12)).z }
        ], covers: ["fx_tire_flip"], note: spNoSource)
    m.oneWay = true
    m.feetMove = true
    m.seconds = 3
    return m
}

private struct SpKey { var t: Float; var sh: V2; var pitch: Float; var neck: Float; var feet: V3; var hand: V3; var pole: V3 }
private typealias V2 = (y: Float, z: Float)

/// Devil press: burpee con le mani sui manubri, poi un unico slancio fra le gambe fino sopra la testa.
private func spDevilPress() -> Move {
    let floor = V3(20, 7, 26)
    // sh = altezza e avanzamento delle spalle; feet = (mezza distanza, altezza caviglia, avanzamento)
    let keys: [SpKey] = [
        SpKey(t: 0.00, sh: (66, 17), pitch: 58, neck: -28, feet: V3(17, Dim.ankleY, 0), hand: floor, pole: V3(0.5, -0.2, -1)),
        SpKey(t: 0.165, sh: (64, 26), pitch: 75, neck: -20, feet: V3(12, 18.5, -97), hand: floor, pole: V3(0.6, -0.1, -1)),
        SpKey(t: 0.30, sh: (22.8, 30), pitch: 89, neck: -28, feet: V3(12, 16, -102), hand: floor, pole: V3(0.8, 0.5, -0.8)),
        SpKey(t: 0.43, sh: (64, 26), pitch: 75, neck: -20, feet: V3(12, 18.5, -97), hand: floor, pole: V3(0.6, -0.1, -1)),
        SpKey(t: 0.59, sh: (68, 14), pitch: 56, neck: -28, feet: V3(19, Dim.ankleY, -2), hand: floor, pole: V3(0.5, -0.2, -1)),
        SpKey(t: 0.70, sh: (92, 12), pitch: 58, neck: -20, feet: V3(19, Dim.ankleY, -2), hand: V3(8, 44, -11), pole: V3(0.9, 0.1, -0.7))
    ]
    func pose(_ t: Float) -> Pose {
        var i = 0; while i < keys.count - 2, t > keys[i + 1].t { i += 1 }
        let a = keys[i], b = keys[i + 1], u = smooth01((min(t, b.t) - a.t) / (b.t - a.t))
        let swing = smooth01((t - 0.70) / 0.26)
        var p = Pose(); p.lum = V3(0, 0, 0); p.tho = V3(0, 0, 0)
        p.pitch = lerp(lerp(a.pitch, b.pitch, u), -1, swing)
        p.neck = V3(lerp(lerp(a.neck, b.neck, u), 0, swing), 0, 0)
        let jump = abs(b.feet.z - a.feet.z) > 50 ? sin(.pi * u) : 0
        let y = lerp(a.sh.y, b.sh.y, u), z = lerp(a.sh.z, b.sh.z, u)
        for _ in 0..<2 { spShoulderAt(&p, y, z) }
        // in appoggio le gambe sono tese: la caviglia si mette in linea col corpo
        let plank = lerp(a.feet.z < -50 ? 1 : 0, b.feet.z < -50 ? 1 : 0, u)
        var foot = lerp(a.feet, b.feet, u)
        let leg = Dim.th + Dim.sh - 0.4, hip = p.root, ay: Float = 18
        let straight = V3(12, ay, hip.z - max(0, leg * leg - (hip.y - ay) * (hip.y - ay)).squareRoot())
        foot = lerp(foot, straight, plank); foot.y += 17 * jump
        // ginocchia un po' in fuori solo quando le mani sono a terra fra i piedi; in piedi la stazione resta quella di prima
        let open = max(1 - smooth01(t / 0.165), smooth01((t - 0.43) / 0.12) * (1 - smooth01((t - 0.70) / 0.2)))
        p.legs { s in .ik(V3(s * foot.x, foot.y, foot.z), pole: V3(s * lerp(0.3, 1, open), -0.6 * plank, 1), toe: V3(s * 0.25, -0.85 * plank, lerp(1, 0.25, plank))) }
        if swing > 0 {
            // dalla cerniera d'anca alla stazione eretta
            var q = p; q.root = V3(0, Dim.hipY - 1, 0)
            p.root = lerp(p.root, q.root, swing)
        }
        spArmsFrom(&p) { s, k in
            var h = lerp(a.hand, b.hand, u)
            if swing > 0 {
                let sh = k.arm(s).sh
                let top = V3(sh.x * s + 1, sh.y + 61.6, sh.z + 0.5)
                let way = [keys[keys.count - 1].hand, V3(9, 66, 30), V3(15, 118, 46), V3(18, 160, 36), top]
                let x = min(3.999, swing * 4), n = Int(x), w = x - Float(n)
                h = lerp(way[n], way[n + 1], w)
            }
            var pole = lerp(a.pole, b.pole, u)
            if swing > 0 { pole = slerpDir(normalize(pole), V3(1, 0, -0.35), swing) }
            return .grip(V3(s * h.x, h.y, h.z), pole: V3(s * pole.x, pole.y, pole.z))
        }
        p.grips { _ in normalize(V3(0, swing * 0, 1)) }
        return p
    }
    var m = Move(id: "devil_press", title: "Devil press", primary: [.spalle, .quadricipiti, .glutei], secondary: [.petto, .tricipiti, .femorali], cam: Cam(az: 72, el: 10), rest: 0.94, frames: 128,
        pose: pose,
        props: { k, _ in var q = Props(); q.dumbbells(k, half: 13, r: 7); return q },
        rules: [
            Rule("in partenza mani sui manubri a terra (cm)", 0, 4...10) { $0.gripC.y },
            Rule("burpee: corpo in linea nella plank (anca)", 0.165, 160...180) { $0.hip() },
            Rule("burpee: petto a terra (cm)", 0.30, -1...9) { o in o.gap(o.s.chest.pt(V3(0, 10, 0)), 0, [G.torso]) == 0 ? 0 : o.s.chest.pt(V3(0, 10, 0)).y - 13 },
            Rule("slancio: manubri fra le gambe (cm dietro le spalle)", 0.70, 8...50) { o in o.s.L.sh.z - o.gripC.z },
            Rule("in cima braccia distese", 1, 165...180) { $0.elbow() },
            Rule("in cima manubri sopra le spalle (cm avanti-indietro)", 1, -5...8) { $0.gripC.z - $0.s.L.sh.z },
            Rule("in cima anche e ginocchia distese", 1, 165...180) { min($0.hip(), $0.knee()) },
            Rule("schiena neutra", nil, -12...8) { $0.spine }
        ], covers: ["devil_press"], note: spNoSource)
    m.oneWay = true
    m.feetMove = true
    m.seconds = 4
    return m
}

/// A quattro zampe, ginocchia staccate di pochi centimetri, con la slitta agganciata alla vita: mano e piede opposti insieme.
private func spBearSled() -> Move {
    func step(_ t: Float, _ off: Float) -> (z: Float, lift: Float) {
        var f = t + off; f -= floor(f)
        if f < 0.4 { let q = f / 0.4; return (lerp(-4, 4, smooth01(q)), sin(.pi * q)) }
        return (lerp(4, -4, (f - 0.4) / 0.6), 0)
    }
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.pitch = 89; p.root = V3(0, 56.4, -20); p.neck = V3(-30, 0, 0); p.protract = 1.5
        let hip = p.root
        p.legs { s in
            let g = step(t, s > 0 ? 0.5 : 0)
            return .ik(V3(s * 13, 18.5 + 5 * g.lift, hip.z - 33 + g.z), pole: V3(s * 0.1, -0.6, 1), toe: V3(s * 0.1, -0.85, 0.2))
        }
        let base = p
        p.arms { s in
            let g = step(t, s > 0 ? 0 : 0.5), sh = solve(base).arm(s).sh
            return .palm(V3(s * 19, 3.6 + 6 * g.lift, sh.z + g.z), pole: V3(s * 0.3, 0, -1), hand: V3(0, 0, 1))
        }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    var m = Move(id: "bear_crawl_sled_drag", title: "Trascinamento slitta a quattro zampe", primary: [.addome, .spalle], secondary: [.quadricipiti, .tricipiti], cam: Cam(az: 66, el: 13), rest: 0.2, frames: 30, loop: true,
        pose: pose,
        props: { k, _ in
            var q = Props(); spSledProps(&q, z: -185)
            let c = k.pelvis.pt(V3(0, 8, 0))
            q.torus(c, axis: k.pelvis.dir(V3(0, 1, 0)), 17, 1.8)
            q.cable(V3(0, 42, -185), c + V3(0, 0, -6))
            return q
        },
        rules: [
            Rule("ginocchia vicine a terra senza toccarla (cm)", nil, 4...20) { min($0.s.lL.kn.y, $0.s.lR.kn.y) },
            Rule("schiena piatta: busto orizzontale", nil, 82...96) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("tre appoggi o due diagonali: un piede sempre a terra (cm)", nil, 17.5...19.5) { min($0.s.lL.an.y, $0.s.lR.an.y) },
            Rule("braccia d'appoggio quasi tese", nil, 140...180) { max($0.elbow(1), $0.elbow(-1)) },
            Rule("mani sotto le spalle (cm avanti-indietro)", nil, -10...12) { $0.s.L.wr.z - $0.s.L.sh.z }
        ], covers: ["fx_bear_crawl_sled_drags"], note: spNoSource)
    m.feetMove = true
    return m
}

private func spReturnPush() -> Move {
    func go(_ t: Float) -> Float { smooth01((t - 0.25) / 0.6) }
    func load(_ t: Float) -> Float { sin(.pi * min(1, t / 0.6)) }
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.plant(half: 14, out: 14)
        p.root = V3(0, Dim.hipY - 4 - 4 * load(t), 0); p.pitch = 7 + 3 * load(t); p.neck = V3(-7, 0, 0)
        let u = go(t)
        p.protract = lerp(-1, 2.5, u)
        spArmsFrom(&p) { s, k in
            let sh = k.arm(s).sh
            let a = V3(s * 13, sh.y - 12, sh.z + 17), b = V3(s * 14, sh.y - 4, sh.z + 53.8)
            return .palm(lerp(a, b, u), pole: V3(s * 0.7, -1, lerp(-0.5, -0.1, u)), hand: V3(-s * 0.15, 0.9, lerp(0.45, 0.3, u)))
        }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    return Move(id: "return_push_from_stance", title: "Spinta in avanti dalla guardia", primary: [.petto], secondary: [.spalle, .tricipiti], cam: Cam(az: 62, el: 10), rest: 1,
        pose: pose,
        rules: [
            Rule("in partenza mani al petto (cm davanti alle spalle)", 0, 10...24) { $0.s.L.wr.z - $0.s.L.sh.z },
            Rule("in partenza gomiti piegati", 0, 30...90) { $0.elbow() },
            Rule("alla fine braccia distese", 1, 150...178) { $0.elbow() },
            Rule("mani all'altezza del petto (cm sotto le spalle)", nil, 2...16) { $0.s.L.sh.y - $0.s.L.wr.y },
            Rule("ginocchia leggermente piegate", nil, 130...170) { $0.knee() },
            Rule("busto stabile", nil, 3...14) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine }
        ], covers: ["fx_return_push_from_stance"], note: spNoSource)
}

// MARK: quarto giro

private func spFourth() -> [Move] {
    [spBandDislocate(), spGetUp()] + spKbMoves() + [spPlyoPushup(), spAroundWorld(), spLungePass(), spKbAlternatingClean(), spLegOverPress()]
}

/// Circonduzioni con elastico: braccia tese e presa molto larga, da davanti alle cosce a dietro i glutei.
private func spBandDislocate() -> Move {
    let base = spStand(half: 12, out: 10, z: 3)
    let wide: Float = 55, bend: Float = 8          // sotto 7 gradi il piano del gomito non è definito
    func ang(_ t: Float) -> Float { lerp(17, 334, t) }          // 0 = giù, 90 = avanti, 180 = su, 270 = dietro
    func pose(_ t: Float) -> Pose {
        var p = base
        let k = solve(p), a = rad(ang(t))
        for s: Float in [1, -1] {
            let sh = k.arm(s).sh
            let side = max(-1, min(1, (wide - abs(sh.x)) / 61.9))
            let c = (1 - side * side).squareRoot()
            let u = V3(s * side, -cos(a) * c, sin(a) * c)
            let du = V3(0, sin(a), cos(a))
            let h = rad(bend / 2)
            let arm = Arm.fk(u * cos(h) - du * sin(h), u * cos(h) + du * sin(h))
            if s > 0 { p.armL = arm; p.gripAxisL = V3(1, 0, 0) } else { p.armR = arm; p.gripAxisR = V3(1, 0, 0) }
        }
        return p
    }
    return Move(id: "shoulder_dislocate_band", title: "Circonduzioni delle spalle con elastico", primary: [.spalle], cam: Cam(az: 58, el: 11), rest: 0.5, frames: 36,
        pose: pose,
        props: { k, _ in
            var q = Props()
            let a = k.L.grip, b = k.R.grip, u = normalize(a - b)
            q.cap(b - u * 5, a + u * 5, 0.9)
            return q
        },
        rules: [
            Rule("in partenza braccia davanti alle cosce (gradi dal basso, + = davanti)", 0, 5...30) { o in spArmSag(o) },
            Rule("a metà braccia sopra la testa (gradi)", 0.5, 160...180) { o in abs(spArmSag(o)) },
            Rule("alla fine braccia dietro il corpo (gradi dal basso, - = dietro)", 1, -40 ... -12) { o in spArmSag(o) },
            Rule("braccia tese per tutto l'arco", nil, 170...180) { $0.elbow() },
            Rule("presa molto larga / larghezza spalle", nil, 2.3...3.0) { $0.gripWidth },
            Rule("l'elastico non attraversa testa e corpo (cm)", nil, 0.5...300) { o in spBarGap(o, o.gripC, [G.torso, G.head, G.tL, G.tR], half: abs(o.s.L.grip.x)) },
            Rule("busto eretto", nil, 0...6) { $0.trunk },
            Rule("schiena neutra, senza inarcare", nil, -12...6) { $0.spine }
        ], covers: ["band_dislocate"], note: spNoSource)
}

/// Una tappa dell'alzata turca (destra col peso, sinistra in appoggio).
private struct SpUp {
    var t: Float, root: V3, pitch: Float, roll: Float = 0, side: Float = 0, neck: V3
    var an: V3, kp: V3, toe: V3                     // gamba sinistra
    var rp: V3                                      // verso del ginocchio destro (il piede destro non si muove)
    var wr: (Skel) -> V3, ep: (Skel) -> V3, hd: V3  // braccio sinistro: polso, verso del gomito, direzione della mano
}

private func spGetUp() -> Move {
    let footR = V3(-17, Dim.ankleY, 30), hand = V3(49.5, 3.6, -46.5)
    func elbowFloor(_ k: Skel) -> V3 {
        let sh = k.L.sh, dy = max(-28.9, 4.2 - sh.y), h = (29 * 29 - dy * dy).squareRoot()
        return sh + V3(0.75 * h, dy, -0.66 * h)
    }
    func free(_ k: Skel) -> V3 { k.L.sh + V3(9, -53.5, 4) }
    let keys: [SpUp] = [
        SpUp(t: 0, root: V3(0, 11.3, 0), pitch: -90, neck: V3(8, -18, 0), an: V3(31, 8.6, 80), kp: V3(0, 1, 0), toe: V3(0.3, 1, 0.3), rp: V3(-0.15, 1, 0.15),
             wr: { k in V3(k.L.sh.x + 36, 3.6, k.L.sh.z + 38) }, ep: { _ in V3(0.5, 0, -1) }, hd: V3(0.65, 0, 0.75)),
        SpUp(t: 0.14, root: V3(0, 11.6, 0), pitch: -66, roll: -22, neck: V3(6, -22, 0), an: V3(31, 8.6, 80), kp: V3(0, 1, 0), toe: V3(0.3, 1, 0.3), rp: V3(-0.15, 1, 0.15),
             wr: { k in let e = elbowFloor(k); return e + normalize(V3(0.25, 0, 1)) * 25.4 + V3(0, -0.6, 0) }, ep: { k in elbowFloor(k) - k.L.sh }, hd: V3(0.25, 0, 1)),
        SpUp(t: 0.27, root: V3(0, 11.6, 0), pitch: -29, roll: -13, neck: V3(6, -16, 0), an: V3(31, 8.6, 80), kp: V3(0, 1, 0), toe: V3(0.3, 1, 0.3), rp: V3(-0.15, 1, 0.15),
             wr: { _ in hand }, ep: { _ in V3(0.2, 0, -1) }, hd: V3(0.7, 0, -0.7)),
        SpUp(t: 0.40, root: V3(1, 40, 7), pitch: -56, roll: -32, neck: V3(8, -16, 0), an: V3(31, 8.6, 80), kp: V3(0, 1, 0), toe: V3(0.3, 1, 0.3), rp: V3(-0.3, 1, 0.3),
             wr: { _ in hand }, ep: { _ in V3(0.2, 0, -1) }, hd: V3(0.7, 0, -0.7)),
        SpUp(t: 0.51, root: V3(3, 49, -8), pitch: -28, roll: -48, side: -6, neck: V3(2, -20, 0), an: V3(34, 19, 6), kp: V3(0.55, -0.1, 1), toe: V3(0.1, -0.6, 0.8), rp: V3(-0.3, 0.7, 0.7),
             wr: { _ in hand }, ep: { _ in V3(0.2, 0, -1) }, hd: V3(0.7, 0, -0.7)),
        SpUp(t: 0.62, root: V3(4, 50, -20), pitch: 0, roll: -55, side: -10, neck: V3(-4, -20, 0), an: V3(17, 19, -60), kp: V3(0.1, -0.7, 1), toe: V3(0.05, -0.9, 0.42), rp: V3(-0.25, 0.3, 1),
             wr: { _ in hand }, ep: { _ in V3(0.2, 0, -1) }, hd: V3(0.7, 0, -0.7)),
        SpUp(t: 0.77, root: V3(1, 50.5, -19), pitch: 0, neck: V3(-4, 0, 0), an: V3(13, 19, -60), kp: V3(0.1, -0.7, 1), toe: V3(0.05, -0.9, 0.42), rp: V3(-0.2, 0, 1),
             wr: free, ep: { _ in V3(0.3, 0, -1) }, hd: V3(0, -1, 0.05)),
        SpUp(t: 1, root: V3(0, Dim.hipY - 0.3, 31), pitch: 0, neck: V3(-4, 0, 0), an: V3(12, Dim.ankleY, 30), kp: V3(0.12, 0, 1), toe: V3(0.14, 0, 1), rp: V3(-0.14, 0, 1),
             wr: free, ep: { _ in V3(0.3, 0, -1) }, hd: V3(0, -1, 0.05))
    ]
    func seg(_ t: Float) -> (SpUp, SpUp, Float) {
        var i = 0; while i < keys.count - 2, t > keys[i + 1].t { i += 1 }
        let a = keys[i], b = keys[i + 1]
        // la gamba che passa sotto il corpo non si ferma a metà strada: un solo avvio e un solo arrivo per le due mezze
        if a.t == 0.40 || a.t == 0.51 {
            let w = smooth01((t - 0.40) / 0.22), m: Float = (0.51 - 0.40) / 0.22
            return (a, b, max(0, min(1, a.t == 0.40 ? w / m : (w - m) / (1 - m))))
        }
        return (a, b, smooth01((min(t, b.t) - a.t) / (b.t - a.t)))
    }
    func pose(_ t: Float) -> Pose {
        let (a, b, u) = seg(t)
        var p = Pose()
        p.root = lerp(a.root, b.root, u); p.pitch = lerp(a.pitch, b.pitch, u); p.roll = lerp(a.roll, b.roll, u)
        p.lum = V3(0, 0, lerp(a.side, b.side, u)); p.tho = V3(-1, 0, lerp(a.side, b.side, u)); p.neck = lerp(a.neck, b.neck, u)
        var an = lerp(a.an, b.an, u)
        // la gamba passa sotto il corpo (tappa 4) e poi torna avanti a fianco dell'altra (ultima)
                if a.t == 0.77 { an.y += 9 * sin(.pi * u) }
        p.legL = .ik(an, pole: slerpDir(a.kp, b.kp, u), toe: slerpDir(a.toe, b.toe, u))
        p.legR = .ik(footR, pole: slerpDir(a.rp, b.rp, u), toe: V3(-0.14, 0, 1))
        spArmsFrom(&p) { s, k in
            if s < 0 { return .grip(k.R.sh + V3(0, 61.95, 0), pole: k.chest.dir(V3(-1, 0, 0.15))) }
            var w = lerp(a.wr(k), b.wr(k), u)
            let d = w - k.L.sh
            if length(d) > 54.4 { w = k.L.sh + normalize(d) * 54.4 }        // la mano si stacca da terra quando il busto si allontana
            return .palm(w, pole: slerpDir(a.ep(k), b.ep(k), u), hand: slerpDir(a.hd, b.hd, u))
        }
        p.gripAxisR = normalize(V3(-0.5, 0, 0.85))
        return p
    }
    let bellDir = normalize(V3(-0.62, -0.68, -0.4))
    var m = Move(id: "turkish_get_up_kettlebell", title: "Alzata turca con kettlebell", primary: [.spalle], secondary: [.addome, .glutei, .quadricipiti], cam: Cam(az: 54, el: 13), rest: 0.62, frames: 72,
        pose: pose,
        props: { k, _ in var q = Props(); q.mat(z0: -92, z1: 92, half: 46); q.kettlebell(k.R.grip, down: bellDir, axis: k.R.hand.r.columns.0); return q },
        rules: [
            Rule("mano d'appoggio a terra nel passaggio della gamba (cm)", 0.51, 2...6) { $0.s.L.wr.y },
            Rule("braccio del peso sempre verticale (gradi)", nil, 0...6) { o in angle(o.s.R.grip - o.s.R.sh, V3(0, 1, 0)) },
            Rule("braccio del peso sempre disteso", nil, 170...180) { $0.elbow(-1) },
            Rule("partenza supina: busto orizzontale", 0, 85...95) { $0.trunk },
            Rule("partenza: ginocchio del lato del peso piegato", 0, 30...95) { $0.knee(-1) },
            Rule("sul gomito: gomito a terra (cm)", 0.14, 2...7) { $0.s.L.el.y },
            Rule("sulla mano: braccio d'appoggio disteso", 0.27, 155...180) { $0.elbow(1) },
            Rule("ponte: bacino sollevato (cm da terra)", 0.40, 30...60) { $0.s.pelvis.o.y },
            Rule("affondo: ginocchio dietro a terra (cm)", 0.77, 3.5...9) { $0.s.lL.kn.y },
            Rule("affondo: stinco avanti quasi verticale", 0.77, 0...22) { $0.shin(-1) },
            Rule("in piedi: anca e ginocchia distese", 1, 168...180) { min($0.hip(), $0.knee()) },
            Rule("il peso non tocca testa e busto (cm)", nil, 0...300) { o in spBallGap(o, o.s.R.grip + bellDir * 17, 9.5) },
            Rule("schiena neutra", nil, -12...8) { $0.spine }
        ], covers: ["turkish_get_up", "fx_kettlebell_turkish_get_up_lunge_style"], note: spNoSource)
    m.oneWay = true
    m.feetMove = true
    m.seconds = 6
    return m
}
// MARK: kettlebell balistiche (a tappe)

/// Mano con kettlebell in una tappa: punto, gomito, verso della palla, asse del manico (tutto in coordinate del mondo).
private typealias SpKbH = (Skel, Float) -> (p: V3, pole: V3, bell: V3, axis: V3)

private func spKbSwingAt(_ deg: Float, gx: Float) -> SpKbH {
    { k, s in
        let sh = k.arm(s).sh, a = rad(deg), dx = abs(sh.x - s * gx)
        let d = V3(0, -cos(a), sin(a))
        return (V3(s * gx, sh.y, sh.z) + d * (61.6 * 61.6 - dx * dx).squareRoot(), V3(s * 0.85, 0, -0.6), d, V3(0.45, 0, -0.9))
    }
}
private func spKbFloor(gx: Float, z: Float) -> SpKbH { { _, s in (V3(s * gx, 27, z), V3(s * 0.85, 0, -0.6), V3(0, -1, 0), V3(1, 0, 0)) } }
/// Punto e versi in coordinate del torace, scritti per il lato sinistro (s = +1) e specchiati.
private func spKbChest(_ pos: V3, pole: V3, bell: V3, axis: V3) -> SpKbH {
    { k, s in
        func m(_ v: V3) -> V3 { V3(s * v.x, v.y, v.z) }
        return (k.chest.pt(m(pos)), k.chest.dir(m(pole)), k.chest.dir(normalize(m(bell))), k.chest.dir(normalize(V3(axis.x, axis.y * s, axis.z * s))))
    }
}
private let spKbExt = spKbChest(V3(15.5, -32.5, 22), pole: V3(0.55, 0, -0.88), bell: V3(0.1, -1, 0.25), axis: V3(1, 0, 0))
private let spKbTurn = spKbChest(V3(10, -2, 23), pole: V3(0.35, -0.85, -0.75), bell: V3(1, -0.35, 0.15), axis: V3(0.8, -0.1, 0.6))
private let spKbRack: SpKbH = { k, s in
    let a = spPressArm(k, s, 0, .kettlebells)
    return (a.hand, a.pole, a.bell, a.axis)
}
private let spKbTop: SpKbH = { k, s in
    let a = spPressArm(k, s, 1, .kettlebells)
    return (a.hand, a.pole, a.bell, a.axis)
}
private func spKbPress(_ u: Float) -> SpKbH { { k, s in let a = spPressArm(k, s, u, .kettlebells); return (a.hand, a.pole, a.bell, a.axis) } }
private let spKbPull = spKbChest(V3(12, 15, 23), pole: V3(0.8, 0.25, -1), bell: V3(0.25, -1, 0.05), axis: V3(1, 0, 0.1))
/// Spinta delle gambe nel jerk: il peso parte dritto in alto davanti alla spalla, col gomito in avanti e non in fuori.
private let spKbDriveUp = spKbChest(V3(17, 34, 14), pole: V3(0.35, -1, 0.5), bell: V3(0.7, -0.6, -0.35), axis: V3(0.9, -0.1, 0.5))
private let spKbPunch = spKbChest(V3(20, 45, 14), pole: V3(1, -0.4, 0.2), bell: V3(0.95, 0, -0.35), axis: V3(1, 0, 0.2))

private struct SpKbKey {
    var t: Float, pitch: Float, knee: Float, z: Float, neck: Float
    var h: SpKbH
    var other: SpKbH? = nil                     // mano sinistra, se diversa dalla destra
    var split: Float = 0                        // piedi: 0 pari, 1 in affondo corto (destro dietro, sinistro avanti)
    var drop: Float = 0                         // affondo: quanto scende il bacino (cm)
}

/// Interpolazione a tratti senza sbavature oltre le tappe (Hermite monotona), per scalari e vettori.
private func spCurve(_ t: Float, _ ts: [Float], _ v: [Float]) -> Float {
    var i = 0; while i < ts.count - 2, t > ts[i + 1] { i += 1 }
    func slope(_ j: Int) -> Float {
        if j == 0 || j == ts.count - 1 { return 0 }
        let a = (v[j] - v[j - 1]) / (ts[j] - ts[j - 1]), b = (v[j + 1] - v[j]) / (ts[j + 1] - ts[j])
        return a * b <= 0 ? 0 : 2 * a * b / (a + b)
    }
    let d = ts[i + 1] - ts[i], u = max(0, min(1, (t - ts[i]) / d)), u2 = u * u, u3 = u2 * u
    return (2 * u3 - 3 * u2 + 1) * v[i] + (u3 - 2 * u2 + u) * d * slope(i) + (-2 * u3 + 3 * u2) * v[i + 1] + (u3 - u2) * d * slope(i + 1)
}
private func spCurve(_ t: Float, _ ts: [Float], _ v: [V3]) -> V3 { V3(spCurve(t, ts, v.map { $0.x }), spCurve(t, ts, v.map { $0.y }), spCurve(t, ts, v.map { $0.z })) }

/// Corpo e braccia a un istante. `sides`: [-1] = solo la destra (la sinistra bilancia).
private func spKbAt(_ keys: [SpKbKey], _ t: Float, sides: [Float], half: Float, out: Float) -> (Pose, [Float: (p: V3, pole: V3, bell: V3, axis: V3)]) {
    let ts = keys.map { $0.t }
    func c(_ f: (SpKbKey) -> Float) -> Float { spCurve(t, ts, keys.map(f)) }
    var p = Pose(); p.lum = V3(-2, 0, 0); p.tho = V3(-2, 0, 0)
    p.pitch = c { $0.pitch }; p.neck = V3(c { $0.neck }, 0, 0)
    let split = c { $0.split }
    p.plant(half: half, out: out)
    p.root = V3(0, 80, c { $0.z })
    if keys.contains(where: { $0.split > 0 }) {
        // affondo corto: i piedi si staccano appena e si aprono avanti e indietro
        let lift = 6 * sin(.pi * max(0, min(1, split)))
        let k = sin(rad(out)), cc = cos(rad(out))
        let w = lerp(half, min(half, 12), split)                     // nell'affondo i piedi tornano alla larghezza delle anche
        p.legL = .track(V3(w, Dim.ankleY + lift, 24 * split), toe: V3(k, 0, cc))
        p.legR = .ik(V3(-w, Dim.ankleY + lift + 9 * split, -30 * split), pole: V3(-k * lerp(1.8, 1, min(1, split)), 0, cc), toe: V3(-k, -0.75 * split, cc))
        let knee = c { $0.knee }
        var q = p; q.plant(half: half, out: out); q.kneeAngle(knee)
        p.root.y = q.root.y - c { $0.drop }
    } else { p.kneeAngle(c { $0.knee }) }
    var hands: [Float: (p: V3, pole: V3, bell: V3, axis: V3)] = [:]
    for _ in 0..<5 {
        let k = solve(p)
        for s in sides {
            let v = keys.map { key in (s > 0 ? key.other ?? key.h : key.h)(k, s) }
            let h = (p: spCurve(t, ts, v.map { $0.p }), pole: spCurve(t, ts, v.map { $0.pole }), bell: normalize(spCurve(t, ts, v.map { $0.bell })), axis: normalize(spCurve(t, ts, v.map { $0.axis })))
            hands[s] = h
            if s > 0 { p.armL = .grip(h.p, pole: h.pole); p.gripAxisL = h.axis } else { p.armR = .grip(h.p, pole: h.pole); p.gripAxisR = h.axis }
        }
        if sides.count == 1 {
            // braccio libero: indietro e in fuori nella spinta d'anca, poi poco discosto dal fianco
            let h = max(0, min(1, p.pitch / 55))
            let f = -sides[0]
            let free = Arm.fk(k.chest.dir(dirS(lerp(8, -22, h), out: 16, side: f)), k.chest.dir(dirS(lerp(22, -8, h), out: 9, side: f)))
            if f > 0 { p.armL = free } else { p.armR = free }
        }
    }
    return (p, hands)
}

private func spKbBallGap(_ o: O, _ grip: V3, _ bell: V3) -> Float { spBallGap(o, grip + bell * 17, 9.5) }

private func spKbMove(_ id: String, _ title: String, _ keys: [SpKbKey], sides: [Float] = [-1], half: Float = 19, out: Float = 16,
                      az: Float = -52, rest: Float = 1, frames: Int = 40, oneWay: Bool = false, secondary: [Mu] = [.glutei, .femorali, .schiena],
                      primary: [Mu] = [.spalle], feetMove: Bool = false, rules extra: [Rule], covers: [String]) -> Move {
    func at(_ t: Float) -> (Pose, [Float: (p: V3, pole: V3, bell: V3, axis: V3)]) { spKbAt(keys, t, sides: sides, half: half, out: out) }
    var rules = extra
    rules.append(Rule("schiena neutra", nil, -12...6) { $0.spine })
    rules.append(Rule("le kettlebell non entrano in busto, testa e cosce (cm)", nil, -1.2...300) { o in
        let h = at(o.t).1
        return sides.map { spKbBallGap(o, o.s.arm($0).grip, h[$0]!.bell) }.min()!
    })
    if sides.count == 2 { rules.append(Rule("le due kettlebell non si attraversano (cm d'aria)", nil, -1...300) { o in
        let h = at(o.t).1
        return length(o.s.L.grip + h[1]!.bell * 17 - o.s.R.grip - h[-1]!.bell * 17) - 19
    }) }
    var m = Move(id: id, title: title, primary: primary, secondary: secondary, cam: Cam(az: az, el: 9), rest: rest, frames: frames,
        pose: { at($0).0 },
        props: { k, t in
            var q = Props(); let h = at(t).1
            for s in sides { q.kettlebell(k.arm(s).grip, down: h[s]!.bell, axis: k.arm(s).hand.r.columns.0) }
            return q
        },
        rules: rules, covers: covers, note: spNoSource)
    m.oneWay = oneWay
    m.feetMove = feetMove
    return m
}

// tappe ricorrenti: carico dietro le gambe, estensione delle anche, rotazione, rack
private func spKbBack(_ t: Float, gx: Float) -> SpKbKey { SpKbKey(t: t, pitch: 54, knee: 138, z: -16, neck: -17, h: spKbSwingAt(-36, gx: gx)) }
private func spKbDead(_ t: Float, gx: Float, z: Float = 9) -> SpKbKey { SpKbKey(t: t, pitch: 61.58, knee: 84.5, z: -22, neck: -25, h: spKbFloor(gx: gx, z: z)) }
/// Dalla spinta d'anca all'indietro all'estensione: il braccio resta disteso e passa fra le cosce, seguendo il busto.
private func spKbDrive(_ t0: Float, _ t1: Float, gx: Float) -> [SpKbKey] {
    [spKbBack(t0, gx: gx),
     SpKbKey(t: lerp(t0, t1, 0.36), pitch: 42, knee: 143, z: -12, neck: -13, h: spKbSwingAt(-18, gx: gx)),
     SpKbKey(t: lerp(t0, t1, 0.68), pitch: 21, knee: 156, z: -8, neck: -6, h: spKbSwingAt(6, gx: gx)),
     SpKbKey(t: lerp(t0, t1, 0.84), pitch: 8, knee: 168, z: -1, neck: -3, h: spKbSwingAt(20, gx: gx))]
}
private func spKbStandKey(_ t: Float, _ h: @escaping SpKbH, knee: Float = 174, z: Float = 2) -> SpKbKey { SpKbKey(t: t, pitch: -1, knee: knee, z: z, neck: 0, h: h) }

private func spRackRules(_ sides: [Float], t: Float) -> [Rule] {
    var r = [Rule("in rack il gomito sta vicino al fianco (gradi)", t, 0...35) { o in sides.map { o.armLift($0) }.max()! },
             Rule("in rack la mano è all'altezza del petto (cm sotto la spalla)", t, -4...14) { o in sides.map { o.s.arm($0).sh.y - o.s.arm($0).grip.y }.max()! },
             Rule("in rack ginocchia distese", t, 165...180) { $0.knee() }]
    r.append(Rule("in rack busto eretto", t, 0...6) { $0.trunk })
    return r
}
private func spTopRules(_ sides: [Float], t: Float) -> [Rule] {
    [Rule("in alto braccio disteso", t, 168...180) { o in sides.map { o.elbow($0) }.min()! },
     Rule("in alto mano sopra la spalla, scarto avanti-indietro (cm)", t, -6...7) { o in o.s.arm(sides[0]).grip.z - o.s.arm(sides[0]).sh.z },
     Rule("in alto mano sopra la testa (cm)", t, 10...60) { o in o.s.arm(sides[0]).grip.y - o.s.head.pt(V3(0, 26, 0)).y }]
}
private func spHingeRules(t: Float) -> [Rule] {
    [Rule("cerniera d'anca: busto inclinato nel carico", t, 40...65) { $0.trunk },
     Rule("ginocchia poco piegate: non è uno squat", t, 125...155) { $0.knee() }]
}
private func spFloorRules(_ sides: [Float]) -> [Rule] {
    [Rule("partenza: la kettlebell è a terra (cm del fondo)", 0, -0.5...1.5) { o in o.s.arm(sides[0]).grip.y - 26.5 },
     Rule("partenza: fianchi indietro e busto inclinato", 0, 40...65) { $0.trunk },
     Rule("partenza: ginocchio piegato", 0, 80...120) { $0.knee() },
     Rule("partenza: braccio disteso", 0, 160...180) { o in o.elbow(sides[0]) }]
}

private func spKbMoves() -> [Move] {
    var out: [Move] = []
    func swingClean(_ sides: [Float], gx: Float) -> [SpKbKey] {
        spKbDrive(0, 0.45, gx: gx) + [spKbStandKey(0.45, spKbExt, knee: 176), spKbStandKey(0.76, spKbTurn), spKbStandKey(1, spKbRack)]
    }
    out.append(spKbMove("kettlebell_clean_one_arm", "Clean con kettlebell a un braccio", swingClean([-1], gx: 2), half: 27, out: 22,
        rules: spHingeRules(t: 0) + spRackRules([-1], t: 1) + [Rule("estensione delle anche prima di ricevere il peso", 0.45, 170...180) { $0.knee() }],
        covers: ["fx_one_arm_kettlebell_clean", "fx_kettlebell_hang_clean"]))
    out.append(spKbMove("kettlebell_dead_clean", "Dead clean con kettlebell", [spKbDead(0, gx: 1), SpKbKey(t: 0.12, pitch: 58, knee: 96, z: -20, neck: -22, h: spKbSwingAt(8, gx: 1)), SpKbKey(t: 0.25, pitch: 40, knee: 132, z: -12, neck: -14, h: spKbSwingAt(10, gx: 1)), spKbStandKey(0.45, spKbExt, knee: 176), spKbStandKey(0.72, spKbTurn), spKbStandKey(1, spKbRack)], half: 26, out: 22,
        rules: spFloorRules([-1]) + spRackRules([-1], t: 1) + [Rule("estensione di anche e ginocchia", 0.45, 170...180) { $0.knee() }],
        covers: ["fx_kettlebell_dead_clean"]))

    let snatch = spKbDrive(0, 0.4, gx: 2) + [spKbStandKey(0.4, spKbExt, knee: 176), spKbStandKey(0.62, spKbPull), spKbStandKey(0.8, spKbPunch), spKbStandKey(1, spKbTop)]
    out.append(spKbMove("kettlebell_snatch_one_arm", "Snatch con kettlebell a un braccio", snatch, half: 27, out: 22, oneWay: true,
        rules: spHingeRules(t: 0) + spTopRules([-1], t: 1) + [Rule("estensione di anche e ginocchia", 0.4, 170...180) { $0.knee() },
            Rule("il peso sale vicino al corpo (cm davanti alle spalle)", 0.62, 8...30) { $0.s.R.grip.z - $0.s.R.sh.z },
            Rule("in alto anche e ginocchia distese", 1, 170...180) { $0.knee() }],
        covers: ["fx_one_arm_kettlebell_snatch"]))

    // MARK: spinte e slanci
    func at(_ keys: [SpKbKey], _ t0: Float, _ t1: Float) -> [SpKbKey] { keys.map { var k = $0; k.t = lerp(t0, t1, $0.t); return k } }
    func up(_ t: Float, _ h: @escaping SpKbH, knee: Float = 175, split: Float = 0, drop: Float = 0, z: Float = 2) -> SpKbKey {
        SpKbKey(t: t, pitch: -1, knee: knee, z: z, neck: 0, h: h, split: split, drop: drop)
    }
    // rack, molleggio, spinta delle gambe, incastro sotto il peso, risalita
    let jerk = [up(0, spKbRack), up(0.2, spKbRack, knee: 135), up(0.4, spKbDriveUp, knee: 178), up(0.68, spKbTop, knee: 137), up(0.78, spKbTop, knee: 137), up(1, spKbTop)]
    let jerkSplit = [up(0, spKbRack), up(0.2, spKbRack, knee: 135), up(0.4, spKbDriveUp, knee: 178), up(0.66, spKbTop, knee: 172, split: 1, drop: 14, z: -3), up(0.78, spKbTop, knee: 172, split: 1, drop: 14, z: -3), up(1, spKbTop)]
    func jerkRules(_ sides: [Float], t0: Float, dip: Float, drive: Float) -> [Rule] {
        spRackRules(sides, t: t0) + [Rule("molleggio corto: ginocchio", dip, 120...150) { $0.knee() },
            Rule("molleggio col busto dritto", dip, 0...6) { $0.trunk },
            Rule("spinta: gambe distese", drive, 172...180) { $0.knee() }]
    }
    func catchRules(_ sides: [Float], t: Float) -> [Rule] {
        [Rule("incastro: braccia già distese", t, 168...180) { o in sides.map { o.elbow($0) }.min()! },
         Rule("incastro: ginocchia di nuovo piegate sotto il peso", t, 120...150) { $0.knee() }]
    }
    func splitRules(t: Float) -> [Rule] {
        [Rule("affondo corto: piedi avanti e indietro (cm)", t, 45...65) { $0.s.lL.an.z - $0.s.lR.an.z },
         Rule("affondo corto: braccio già disteso", t, 168...180) { $0.elbow(-1) },
         Rule("affondo corto: ginocchio avanti piegato", t, 100...145) { $0.knee(1) },
         Rule("affondo corto: busto verticale", t, 0...7) { $0.trunk },
         Rule("alla fine piedi di nuovo pari (cm)", 1, -1...1) { $0.s.lL.an.z - $0.s.lR.an.z }]
    }
    out.append(spKbMove("kettlebell_jerk_one_arm", "Jerk con kettlebell a un braccio", jerk, half: 13, out: 12, az: -48, rest: 0.68, oneWay: true, secondary: [.tricipiti, .quadricipiti, .polpacci],
        rules: jerkRules([-1], t0: 0, dip: 0.2, drive: 0.4) + catchRules([-1], t: 0.68) + spTopRules([-1], t: 1),
        covers: ["fx_one_arm_kettlebell_jerk"]))
    out.append(spKbMove("kettlebell_jerk_two", "Jerk con due kettlebell", jerk, sides: [1, -1], half: 13, out: 12, az: 38, rest: 0.68, oneWay: true, secondary: [.tricipiti, .quadricipiti, .polpacci],
        rules: jerkRules([1, -1], t0: 0, dip: 0.2, drive: 0.4) + catchRules([1, -1], t: 0.68) + spTopRules([-1], t: 1),
        covers: ["fx_double_kettlebell_jerk", "fx_two_arm_kettlebell_jerk"]))
    out.append(spKbMove("kettlebell_split_jerk_one_arm", "Split jerk con kettlebell a un braccio", jerkSplit, half: 12, out: 10, az: -62, rest: 0.72, oneWay: true, secondary: [.tricipiti, .quadricipiti, .glutei], feetMove: true,
        rules: jerkRules([-1], t0: 0, dip: 0.2, drive: 0.4) + splitRules(t: 0.66) + spTopRules([-1], t: 1),
        covers: ["fx_one_arm_kettlebell_split_jerk"]))
    let splitSnatch = spKbDrive(0, 0.36, gx: 2) + [spKbStandKey(0.36, spKbExt, knee: 176), spKbStandKey(0.52, spKbPull, knee: 176),
        up(0.72, spKbTop, knee: 170, split: 1, drop: 16, z: -3), up(0.82, spKbTop, knee: 170, split: 1, drop: 16, z: -3), up(1, spKbTop)]
    out.append(spKbMove("kettlebell_split_snatch_one_arm", "Split snatch con kettlebell a un braccio", splitSnatch, half: 28.5, out: 22, rest: 0.76, frames: 48, oneWay: true, secondary: [.quadricipiti, .glutei, .femorali], feetMove: true,
        rules: spHingeRules(t: 0) + splitRules(t: 0.72) + spTopRules([-1], t: 1) + [Rule("estensione di anche e ginocchia", 0.36, 170...180) { $0.knee() }],
        covers: ["fx_one_arm_kettlebell_split_snatch"]))

    // da terra: girata al rack, poi spinta
    let fromFloor: [SpKbKey] = [spKbDead(0, gx: 1), SpKbKey(t: 0.12, pitch: 58, knee: 96, z: -20, neck: -22, h: spKbSwingAt(8, gx: 1)), SpKbKey(t: 0.25, pitch: 40, knee: 132, z: -12, neck: -14, h: spKbSwingAt(12, gx: 2.5)),
        spKbStandKey(0.45, spKbExt, knee: 176), spKbStandKey(0.72, spKbTurn), spKbStandKey(1, spKbRack)]
    let cleanPress = at(fromFloor, 0, 0.5) + [up(0.62, spKbRack), up(0.8, spKbPress(0.5)), up(1, spKbTop)]
    out.append(spKbMove("kettlebell_clean_press_one_arm", "Clean and press con kettlebell", cleanPress, half: 26, out: 22, az: -46, rest: 1, frames: 52, oneWay: true, secondary: [.tricipiti, .glutei, .femorali],
        rules: spFloorRules([-1]) + spRackRules([-1], t: 0.62) + spTopRules([-1], t: 1) + [Rule("nella spinta le gambe restano tese", 0.8, 170...180) { $0.knee() }],
        covers: ["kb_clean_press"]))
    let cleanJerk = at(fromFloor, 0, 0.4) + at(jerk, 0.48, 1)
    out.append(spKbMove("kettlebell_clean_jerk_one_arm", "Clean and jerk con kettlebell a un braccio", cleanJerk, half: 26, out: 22, az: -46, rest: lerp(0.48, 1, 0.68), frames: 60, oneWay: true, secondary: [.tricipiti, .quadricipiti, .glutei],
        rules: spFloorRules([-1]) + jerkRules([-1], t0: 0.48, dip: lerp(0.48, 1, 0.2), drive: lerp(0.48, 1, 0.4)) + catchRules([-1], t: lerp(0.48, 1, 0.68)) + spTopRules([-1], t: 1),
        covers: ["fx_one_arm_kettlebell_clean_and_jerk"]))

    // lento con arco di lato
    let side = spKbChest(V3(32, 38, 5), pole: V3(1, -0.55, 0.1), bell: V3(0.7, -0.65, -0.3), axis: V3(0.8, -0.1, 0.6))
    out.append(spKbMove("kettlebell_side_press_one_arm", "Lento con kettlebell a un braccio laterale", [up(0, spKbRack), up(0.22, spKbPress(0.2)), up(0.55, side), up(1, spKbTop)], half: 13, out: 12, az: -24, rest: 0.55, secondary: [.tricipiti],
        rules: spRackRules([-1], t: 0) + spTopRules([-1], t: 1) + [Rule("arco di lato: mano oltre la spalla (cm in fuori)", 0.55, 9...24) { $0.s.R.sh.x - $0.s.R.grip.x },
            Rule("il busto resta dritto, senza inclinarsi (cm testa rispetto al bacino)", nil, -1.5...1.5) { $0.s.head.o.x - $0.s.pelvis.o.x },
            Rule("gambe tese: è una spinta senza slancio", nil, 170...180) { $0.knee() }],
        covers: ["fx_one_arm_kettlebell_military_press_to_the_side"]))

    // girata col peso capovolto, da appeso davanti alle cosce
    func inverted(_ t: Float, _ h: @escaping SpKbH) -> SpKbKey { SpKbKey(t: t, pitch: -1, knee: 175, z: 2, neck: 0, h: h) }
    let hang = SpKbKey(t: 0, pitch: 42, knee: 142, z: -10, neck: -14, h: spKbSwingAt(10, gx: 6))
    let mid = spKbChest(V3(19, -10, 27), pole: V3(0.6, -0.4, -1), bell: V3(0, -0.1, 1), axis: V3(1, 0, 0))
    let catchUp = spKbChest(V3(17.3, 29, 15), pole: V3(0.2, -1, -0.25), bell: V3(0, 1, 0.04), axis: V3(1, 0, 0))
    out.append(spKbMove("kettlebell_bottoms_up_clean", "Clean con kettlebell capovolta", [hang, inverted(0.45, spKbChest(V3(17, -27, 21), pole: V3(0.8, 0, -0.65), bell: V3(0.1, -1, 0.3), axis: V3(1, 0, 0))), inverted(0.72, mid), inverted(1, catchUp)], half: 17, out: 14, az: -74, rest: 1, secondary: [.bicipiti], primary: [.spalle],
        rules: [Rule("partenza: busto inclinato, peso davanti alle cosce", 0, 30...55) { $0.trunk },
            Rule("estensione di anche e ginocchia", 0.45, 170...180) { $0.knee() },
            Rule("alla fine il fondo guarda in alto: avambraccio verticale (gradi)", 1, 0...14) { $0.forearm(-1) },
            Rule("gomito vicino al busto", 1, 0...35) { $0.armLift(-1) },
            Rule("mano fra petto alto e mento: con l'avambraccio verticale (cm sotto la spalla)", 1, -12...8) { $0.s.R.sh.y - $0.s.R.grip.y },
            Rule("alla fine busto eretto", 1, 0...6) { $0.trunk }],
        covers: ["fx_bottoms_up_clean_from_the_hang_position"]))
    out[out.count - 1].note = spNoSource + ". Limite della mano in alto cambiato dopo la misura (da -4...16 a -12...8 cm sotto la spalla): con l'avambraccio verticale e il gomito vicino al busto la mano arriva più in alto del petto"
    return out
}

// MARK: piegamenti pliometrici sulle kettlebell

private func spPlyoPushup() -> Move {
    let ankle = V3(0, 18.6, -80), top: Float = 26.5, x: Float = 25
    let ts: [Float] = [0, 0.42, 0.67, 0.78, 0.89, 1]
    func body(_ t: Float) -> Pose {
        let a = rad(spCurve(t, ts, [31.6, 14.6, 31.6, 36.1, 27.6, 31.6]))           // inclinazione della linea del corpo
        var p = Pose()
        let line = V3(0, sin(a), cos(a))
        p.root = ankle + line * 84.9
        p.pitch = 90 - a * 180 / .pi
        p.lum = V3(0, 0, 0); p.tho = V3(0, 0, 0); p.neck = V3(-24, 0, 0)
        p.legs { s in .ik(V3(s * 10, ankle.y, ankle.z), pole: V3(0, -1, 0.3), toe: V3(0, -0.78, 0.62)) }
        return p
    }
    let handZ = solve(body(0)).L.sh.z + 3
    func hand(_ t: Float, _ s: Float) -> V3 { V3(s * x, spCurve(t, ts, [top, top, top, top + 8, top, top]), handZ) }
    func pose(_ t: Float) -> Pose {
        var p = body(t)
        let k = solve(p)
        p.arms { s in
            var h = hand(t, s)
            let d = h - k.arm(s).sh; if length(d) > 61.6 { h = k.arm(s).sh + normalize(d) * 61.6 }
            return .grip(h, pole: V3(s * 0.55, 0, -1))
        }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    var m = Move(id: "plyo_pushup_kettlebells", title: "Piegamenti pliometrici sulle kettlebell", primary: [.petto], secondary: [.spalle, .tricipiti], cam: Cam(az: 56, el: 12), rest: 0.42, frames: 30, loop: true,
        pose: pose,
        props: { _, _ in var q = Props(); for s: Float in [-1, 1] { q.kettlebell(V3(s * x, top, handZ), down: V3(0, -1, 0), axis: V3(0, 0, 1)) }; return q },
        rules: [
            Rule("corpo in linea: anche distese", nil, 170...180) { $0.hip() },
            Rule("corpo in linea: ginocchia distese", nil, 170...180) { $0.knee() },
            Rule("in alto braccia distese", 0, 160...180) { $0.elbow() },
            Rule("in basso gomiti ben piegati", 0.42, 30...80) { $0.elbow() },
            Rule("in basso il petto scende fra le kettlebell (cm spalle sopra le mani)", 0.42, 10...28) { $0.s.L.sh.y - $0.s.L.grip.y },
            Rule("in volo le mani si staccano dalle kettlebell (cm)", 0.78, 4...12) { min($0.s.L.grip.y, $0.s.R.grip.y) - top },
            Rule("in volo braccia distese", 0.78, 165...180) { $0.elbow() },
            Rule("appoggio: mani sulle impugnature (cm)", 0.42, -0.6...0.6) { $0.s.L.grip.y - top },
            Rule("ricezione: mani di nuovo sulle impugnature (cm)", 0.89, -0.6...0.6) { $0.s.L.grip.y - top },
            Rule("ricezione morbida: gomiti flessi", 0.89, 100...162) { $0.elbow() },
            Rule("schiena neutra", nil, -8...6) { $0.spine }
        ], covers: ["fx_plyo_kettlebell_pushups"], note: spNoSource)
    m.feetMove = false
    return m
}

// MARK: giro intorno alla vita

private func spAroundWorld() -> Move {
    let base = spStand(half: 11.5, out: 10, z: 2.8, soft: 1.4)
    let waist = solve(base).pelvis.o.y + 6
    // cerchio attorno ai fianchi: davanti (t = 0), lato sinistro, dietro (t = 0,5), lato destro
    func bellGrip(_ t: Float) -> V3 {
        let q = 2 * Float.pi * t
        return V3(32 * sin(q), waist + 1.5 * cos(q), 2 + (cos(q) > 0 ? 27 : 25) * cos(q))
    }
    func down(_ t: Float) -> V3 { let q = 2 * Float.pi * t; return normalize(V3(0.22 * sin(q), -1, 0.22 * cos(q))) }
    func along(_ t: Float) -> V3 { let q = 2 * Float.pi * t; return normalize(V3(cos(q), 0, -sin(q))) }
    func pose(_ t: Float) -> Pose {
        var p = base
        let c = bellGrip(t)
        p.arms { s in .grip(V3(s * max(abs(c.x), 4.6), c.y, c.z), pole: V3(s, 0.1, -0.45)) }     // la mano libera fa la strada specchiata
        p.grips { _ in along(t) }
        return p
    }
    return Move(id: "kettlebell_around_world", title: "Giro del mondo con kettlebell", primary: [.addome], secondary: [.spalle], cam: Cam(az: 34, el: 24), rest: 0.2, frames: 36, loop: true,
        pose: pose,
        props: { _, t in var q = Props(); q.kettlebell(bellGrip(t), down: down(t), axis: along(t)); return q },
        rules: [
            Rule("davanti: le due mani si incontrano sul manico (cm fra le mani)", 0, 0...11) { o in simd_length(o.s.L.grip - o.s.R.grip) },
            Rule("dietro: le due mani si incontrano sul manico (cm fra le mani)", 0.5, 0...11) { o in simd_length(o.s.L.grip - o.s.R.grip) },
            Rule("dietro: il peso è dietro la schiena (cm dietro il bacino)", 0.5, 18...34) { o in o.s.pelvis.o.z - o.s.L.grip.z },
            Rule("il peso gira all'altezza della vita (cm mano sopra il bacino)", nil, 2...12) { o in o.s.pelvis.o.y < 0 ? 0 : bellGrip(o.t).y - o.s.pelvis.o.y },
            Rule("il peso non tocca bacino, gambe e busto (cm)", nil, -0.8...200) { o in spBallGap(o, bellGrip(o.t) + down(o.t) * 17, 9.5) },
            Rule("busto fermo ed eretto", nil, 0...6) { $0.trunk },
            Rule("il bacino non si sposta (cm)", nil, -1...1) { $0.s.pelvis.o.x },
            Rule("schiena neutra", nil, -10...6) { $0.spine }
        ], covers: ["kb_around_world"], load: 12, note: spNoSource + ". Elevazione 24 (oltre la fascia) per vedere il giro intorno al busto")
}

// MARK: affondo con passaggio sotto la coscia

private func spLungePass() -> Move {
    // passaggio: avanzamento laterale, altezza e profondità della kettlebell sotto la coscia
    let passX: Float = 8.7, passY: Float = 35.3, passZ: Float = 23.6
    let lowPitch: Float = 50.5, lowRoot: Float = 53.3
    let elbow = V3(0.93, -0.18, 0.21)
    let frontX: Float = 9, frontZ: Float = 33.4
    func depth(_ t: Float) -> Float { let s = sin(2 * .pi * t); return s * s }
    // la kettlebell va dal fianco destro, sotto la coscia davanti, al fianco sinistro, e al giro dopo torna
    func bellGrip(_ t: Float) -> V3 {
        let c = cos(2 * .pi * t), d = depth(t)
        return V3(1 - 29 * c + (passX - 1) * d, lerp(73, passY, d), lerp(8, passZ, d) + 10 * sin(.pi * d))
    }
    func body(_ t: Float) -> Pose {
        let d = depth(t)
        var p = Pose(); p.lum = V3(-2, 0, 0); p.tho = V3(-2, 0, 0)
        p.pitch = lerp(8, lowPitch, d); p.neck = V3(lerp(-4, -22, d), 0, 0)
        p.root = V3(0, lerp(81, lowRoot, d), 0)
        p.legL = .track(V3(frontX, Dim.ankleY, frontZ), toe: V3(0.1, 0, 1))
        p.legR = .ik(V3(-12, Dim.ankleY + 9, -44), pole: V3(-0.1, -0.4, 1), toe: V3(-0.1, -0.62, 0.78))
        return p
    }
    func pose(_ t: Float) -> Pose {
        var p = body(t)
        let c = bellGrip(t), meet = pow(depth(t), 3)
        let holder: Float = (t > 0.25 && t < 0.75) ? 1 : -1
        for _ in 0..<3 {
            let k = solve(p)
            p.arms { s in
                let sh = k.arm(s).sh, rest = V3(s * 29, sh.y - 58, sh.z + 5)
                var h = s == holder ? c + V3(s * 4.4 * meet, 0, 0) : lerp(rest, c + V3(s * 4.4, 0, 0), meet)
                let d = h - sh; if length(d) > 61.6 { h = sh + normalize(d) * 61.6 }
                return .grip(h, pole: V3(s * elbow.x, elbow.y, elbow.z))
            }
            p.grips { _ in V3(1, 0, 0) }
        }
        return p
    }
    return Move(id: "lunge_pass_through_kettlebell", title: "Affondo con passaggio di kettlebell", primary: [.femorali], secondary: [.glutei, .quadricipiti, .polpacci], cam: Cam(az: 74, el: 16), rest: 0.25, frames: 48, loop: true,
        pose: pose,
        props: { k, t in
            var q = Props()
            q.kettlebell(k.arm((t > 0.25 && t < 0.75) ? 1 : -1).grip, down: V3(0, -1, 0), axis: V3(1, 0, 0))
            return q
        },
        rules: [
            Rule("in basso coscia davanti quasi orizzontale: ginocchio", 0.25, 75...110) { $0.knee(1) },
            Rule("ginocchio davanti sopra la caviglia (inclinazione dello stinco)", 0.25, 0...16) { $0.shin(1) },
            Rule("ginocchio dietro non tocca terra (cm)", 0.25, 6...30) { $0.s.lR.kn.y },
            Rule("il peso passa sotto la coscia davanti (cm sotto il ginocchio)", 0.25, 6...30) { $0.s.lL.kn.y - $0.s.L.grip.y },
            Rule("allo scambio le due mani sono sul manico (cm fra le mani)", 0.25, 0...11) { o in simd_length(o.s.L.grip - o.s.R.grip) },
            Rule("allo scambio successivo lo stesso (cm fra le mani)", 0.75, 0...11) { o in simd_length(o.s.L.grip - o.s.R.grip) },
            Rule("la kettlebell non attraversa le gambe (cm)", nil, -0.8...200) { o in
                let g = (o.t > 0.25 && o.t < 0.75) ? o.s.L.grip : o.s.R.grip
                return bodyDist(o.b, g + V3(0, -17, 0), groups: [G.torso, G.tL, G.tR, G.sL, G.sR]) - 9.5 },
            Rule("il busto non si gira: schiena neutra", nil, -12...6) { $0.spine }
        ], covers: ["fx_lunge_pass_through"], load: 12, note: spNoSource)
}

// MARK: girata alternata da appeso

private func spKbAlternatingClean() -> Move {
    // una girata e il ritorno giù; allo scambio, in basso fra le gambe, la kettlebell passa all'altra mano
    let up: [SpKbKey] = spKbDrive(0, 0.3, gx: 2) + [spKbStandKey(0.3, spKbExt, knee: 176), spKbStandKey(0.4, spKbTurn), spKbStandKey(0.47, spKbRack)]
    let keys = up + up.reversed().map { var k = $0; k.t = 1 - $0.t; return k }
    func side(_ t: Float) -> (s: Float, u: Float) { t < 0.5 ? (-1, t * 2) : (1, min(1, (t - 0.5) * 2)) }
    func at(_ t: Float) -> (Pose, (p: V3, pole: V3, bell: V3, axis: V3)) {
        let (s, u) = side(t)
        var (p, hands) = spKbAt(keys, u, sides: [s], half: 27, out: 22)
        let h = hands[s]!
        let meet = smooth01(1 - min(u, 1 - u) / 0.24)
        if meet > 0 {
            let k = solve(p), o = -s, loose = k.arm(o)
            var to = h.p + V3(o * 8, -5, 6)
            let d = to - loose.sh; if length(d) > 61.6 { to = loose.sh + normalize(d) * 61.6 }
            var q = p
            if o > 0 { q.armL = .grip(to, pole: V3(o * 0.85, 0, -0.6)) } else { q.armR = .grip(to, pole: V3(o * 0.85, 0, -0.6)) }
            let held = solve(q).arm(o)
            // dal braccio libero alla presa per direzioni, senza scatti del gomito
            let arm = Arm.fk(slerpDir(normalize(loose.el - loose.sh), normalize(held.el - held.sh), meet), slerpDir(normalize(loose.wr - loose.el), normalize(held.wr - held.el), meet))
            if o > 0 { p.armL = arm; p.gripAxisL = h.axis } else { p.armR = arm; p.gripAxisR = h.axis }
        }
        return (p, h)
    }
    var m = Move(id: "kettlebell_alternating_hang_clean", title: "Hang clean con kettlebell alternato", primary: [.femorali], secondary: [.glutei, .spalle, .bicipiti], cam: Cam(az: -30, el: 10), rest: 0.235, frames: 96,
        pose: { at($0).0 },
        props: { k, t in var q = Props(); let s = side(t).s; q.kettlebell(k.arm(s).grip, down: at(t).1.bell, axis: k.arm(s).hand.r.columns.0); return q },
        rules: [
            Rule("in basso cerniera d'anca: busto inclinato", 0, 40...65) { $0.trunk },
            Rule("in basso ginocchia flesse", 0, 125...155) { $0.knee() },
            Rule("allo scambio le due mani sono sul manico (cm fra le mani)", 0, 0...12) { o in simd_length(o.s.L.grip - o.s.R.grip) },
            Rule("secondo scambio: lo stesso (cm fra le mani)", 0.5, 0...12) { o in simd_length(o.s.L.grip - o.s.R.grip) },
            Rule("estensione di anche e ginocchia", 0.15, 170...180) { $0.knee() },
            Rule("rack destro: gomito vicino al fianco", 0.235, 0...35) { $0.armLift(-1) },
            Rule("rack destro: mano all'altezza del petto (cm sotto la spalla)", 0.235, -4...14) { $0.s.R.sh.y - $0.s.R.grip.y },
            Rule("rack sinistro: gomito vicino al fianco", 0.735, 0...35) { $0.armLift(1) },
            Rule("rack sinistro: mano all'altezza del petto (cm sotto la spalla)", 0.735, -4...14) { $0.s.L.sh.y - $0.s.L.grip.y },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("la kettlebell non entra in busto, testa e cosce (cm)", nil, -1.2...300) { o in spKbBallGap(o, o.s.arm(side(o.t).s).grip, at(o.t).1.bell) }
        ], covers: ["fx_alternating_hang_clean"], load: 16, note: spNoSource)
    m.oneWay = true                     // il giro finisce dove comincia: si ripete senza tornare indietro
    return m
}

// MARK: spinta a terra con la gamba tesa incrociata sopra

private func spLegOverPress() -> Move {
    let bellDir = normalize(V3(-0.62, -0.68, -0.4))
    func body() -> Pose {
        var p = Pose(); p.root = V3(0, 11.3, 0); p.pitch = -90
        p.lum = V3(0, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(8, 0, 0)
        p.legR = .ik(V3(-13, Dim.ankleY + 0.2, 70), pole: V3(0, 1, 0), toe: V3(-0.1, 0, 1))
        let over = normalize(V3(-22, 39, 36))
        p.legL = .fk(over, over, V3(-0.3, 0.55, -0.35))
        return p
    }
    func pose(_ t: Float) -> Pose {
        var p = body()
        let u = smooth01(t)
        for _ in 0..<3 {
            let k = solve(p), sh = k.R.sh
            let elbow = V3(sh.x - 21, 5, sh.z + (29 * 29 - 21 * 21 - (sh.y - 5) * (sh.y - 5)).squareRoot())
            let low = elbow + V3(0, 32.9, 0), high = sh + V3(0, 61.82, 0)
            let hand = lerp(low, high, u)
            p.armR = .grip(hand, pole: slerpDir(elbow - sh, V3(-1, 0, 0.2), u))
            p.armL = .palm(V3(k.L.sh.x + 30, 3.6, k.L.sh.z + 40), pole: V3(0.6, 0, -0.5), hand: V3(0.5, 0, 0.87))
        }
        p.gripAxisR = normalize(V3(-0.5, 0, 0.85))
        return p
    }
    return Move(id: "leg_over_floor_press_kettlebell", title: "Spinta a terra con gamba sopra", primary: [.petto], secondary: [.spalle, .tricipiti, .addome], cam: Cam(az: 62, el: 17), rest: 1, frames: 30,
        pose: pose,
        props: { k, _ in var q = Props(); q.mat(z0: -92, z1: 92, half: 46); q.kettlebell(k.R.grip, down: bellDir, axis: k.R.hand.r.columns.0); return q },
        rules: [
            Rule("in basso il gomito sfiora terra (cm)", 0, 3...7) { $0.s.R.el.y },
            Rule("in basso avambraccio verticale (gradi)", 0, 0...10) { o in angle(o.s.R.wr - o.s.R.el, V3(0, 1, 0)) },
            Rule("in alto braccio disteso", 1, 170...180) { $0.elbow(-1) },
            Rule("in alto peso sopra la spalla (gradi dalla verticale)", 1, 0...5) { o in angle(o.s.R.grip - o.s.R.sh, V3(0, 1, 0)) },
            Rule("gamba piegata: ginocchio", nil, 90...140) { $0.knee(-1) },
            Rule("gamba sopra tesa", nil, 172...180) { $0.knee(1) },
            Rule("la caviglia della gamba tesa passa di là dall'altra gamba (cm)", nil, 6...50) { $0.s.lR.kn.x - $0.s.lL.an.x },
            Rule("la gamba tesa poggia sopra quella piegata, senza entrarci (cm d'aria)", nil, -2...3) { o in
                (0...40).map { bodyDist(o.b, lerp(o.s.lL.hip + (o.s.lL.kn - o.s.lL.hip) * 0.4, o.s.lL.an, Float($0) / 40), groups: [G.tR, G.sR]) }.min()! - 5 },
            Rule("il busto non ruota", nil, -1...1) { $0.s.chest.r.columns.0.y },
            Rule("il peso non tocca testa e busto (cm)", nil, 0...300) { o in spBallGap(o, o.s.R.grip + bellDir * 17, 9.5) },
            Rule("schiena neutra", nil, -12...8) { $0.spine }
        ], covers: ["fx_leg_over_floor_press"], note: spNoSource)
}

