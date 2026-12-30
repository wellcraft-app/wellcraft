import Foundation
import simd

// Gruppo braccia. Una funzione per famiglia, le varianti per parametri.
// Nei movimenti a una articolazione il braccio ha una direzione fissa (gomito fermo per costruzione)
// e l'avambraccio ruota di `th` gradi attorno all'asse laterale: angolo interno del gomito ≈ 180 - th.

let groupMoves: [Move] = Br.all

enum Br {
    enum G0 { case sup, prona, martello }
    enum Tool { case bar(half: Float, plate: Float), ez, db, cable, rope, handle, band, ezBand, kb, disc, none
        var isLinked: Bool { switch self { case .db: return false; default: return true } }
    }

    static let X = V3(1, 0, 0)
    static var all: [Move] { curls() + pushdowns() + bandsAndCables() + seatedCurls() + concentrations() + wrists() + extras() + preachers() + overheads() + lyings() + presses() + kickbacks() }

    // MARK: braccia
    /// Avambraccio nel piano sagittale a `th` gradi di flessione rispetto al braccio `u`.
    static func flexed(_ u: V3, _ th: Float) -> V3 { rotX(-th) * u }
    /// Braccio fermo in direzione `u`, avambraccio flesso di `th`; `gx` = distanza della mano dal piano mediano.
    static func arms(_ p: inout Pose, u: (Float) -> V3, th: (Float) -> Float, gx: ((Float) -> Float)? = nil) {
        p.arms { s in let a = u(s); return .fk(a, flexed(a, th(s))) }
        guard let gx else { return }
        for _ in 0..<3 {
            let k = solve(p)
            p.arms { s in
                let a = u(s), el = k.arm(s).sh + normalize(a) * Dim.ua
                let c = max(-0.6, min(0.6, (s * gx(s) - el.x) / (Dim.fa + Dim.grip)))
                var f = flexed(a, th(s)); f.x = 0
                return .fk(a, normalize(f) * (1 - c * c).squareRoot() + X * c)
            }
        }
    }
    /// Asse dell'impugnatura (dal mignolo al pollice). `rho`: 0 supina, 90 neutra con pollice in alto, 180 prona.
    static func axis(_ forearm: V3, _ s: Float, _ rho: Float) -> V3 {
        var f = forearm; f.x = 0
        let up = rotX(-90) * normalize(f)
        return normalize(X * (s * cos(rad(rho))) + up * sin(rad(rho)))
    }
    static func rho(_ g: G0) -> Float { switch g { case .sup: return 0; case .martello: return 90; case .prona: return 180 } }
    static func setGrips(_ p: inout Pose, _ rhoOf: (Float) -> Float) {
        let k = solve(p)
        p.grips { s in let a = k.arm(s); return axis(a.wr - a.el, s, rhoOf(s)) }
    }
    /// Pollice chiuso sull'impugnatura: senza, presa supina e prona sono identiche.
    static func thumbs(_ q: inout Props, _ k: Skel, _ axes: (Float) -> V3, sides: [Float] = [1, -1]) {
        for s in sides {
            let a = k.arm(s), u = normalize(axes(s)), h = normalize(a.grip - a.wr)
            q.cap(a.grip + u * 4.0 - h * 3.2, a.grip + u * 7.6 + h * 1.6, 1.5)
        }
    }
    static func axisOf(_ k: Skel, _ s: Float) -> V3 { k.arm(s).hand.r.columns.0 }
    /// Barra EZ: tratti inclinati dove stanno le mani.
    static func ez(_ q: inout Props, _ c: V3, gx: Float) {
        let l = q.label()
        var pts: [V3] = []
        for (x, y) in [(Float(-62), Float(0)), (-gx - 9, 0), (-gx - 4, 2.2), (-gx + 4, -2.2), (-4, 1.6), (4, 1.6), (gx - 4, -2.2), (gx + 4, 2.2), (gx + 9, 0), (62, 0)] {
            pts.append(c + V3(x, y, 0))
        }
        for i in 1..<pts.count { q.cap(pts[i - 1], pts[i], 1.35, label: l) }
        for s: Float in [-1, 1] {
            let d = q.label(); q.plateLabels.insert(d)
            q.cyl(c + V3(s * 47, 0, 0), c + V3(s * 51.5, 0, 0), 14, round: 0.8, label: d)
        }
    }
    /// Distanza minima fra un segmento (raggio r) e le parti del corpo.
    static func segGap(_ o: O, _ a: V3, _ b: V3, _ r: Float, _ g: Set<Int32>) -> Float {
        (0...24).map { bodyDist(o.b, lerp(a, b, Float($0) / 24), groups: g) }.min()! - r
    }
    static let trunkLegs: Set<Int32> = [G.torso, G.head, G.tL, G.tR, G.sL, G.sR]
    /// Scarto massimo del gomito lungo tutta la corsa.
    static func elbowDrift(_ pose: (Float) -> Pose, loop: Bool) -> Float {
        let a = solve(pose(0))
        return (1...20).map { i -> Float in let k = solve(pose(Float(i) / 20)); return max(length(k.L.el - a.L.el), length(k.R.el - a.R.el)) }.max()!
    }

    // MARK: in piedi
    static func standing() -> Pose {
        var p = Pose(); p.stand(half: 11, out: 10); p.lum = V3(-2, 0, 0); p.neck = V3(-1, 0, 0); return p
    }
    static func balanced(_ kg: Float, _ pose: (Float) -> Pose) -> Float {
        var p = pose(0.5); p.balance(kg, over: 4.8); return p.root.z
    }

    // MARK: curl in piedi
    enum Alt { case insieme, alternato }
    struct CurlSpec {
        var id: String, title: String, covers: [String]
        var tool: Tool
        var grip: G0 = .sup
        var gx: Float = 21
        var th0: Float = 18, th1: Float = 134
        var out: Float = 6, back: Float = 5       // braccio: apertura e inclinazione sagittale (gradi)
        var alt = Alt.insieme
        var zottman = false
        var cam = Cam(az: 55, el: 10)
        var oneArm = false
        var turn: Float? = nil             // rotazione finale dell'impugnatura, se diversa dalla partenza
        var minElbow0: Float = 160
        var note = "tecnica comune, fonte non letta"
    }
    static func curl(_ c: CurlSpec) -> Move {
        let u = { (s: Float) -> V3 in dirS(c.back, out: c.out, side: s) }
        let loop = c.alt == .alternato
        func prog(_ t: Float, _ s: Float) -> Float { loop ? smooth01(max(0, sin(2 * .pi * t) * s)) : t }
        func rhoAt(_ t: Float, _ s: Float) -> Float {
            // Zottman: sale supino, in alto ruota, scende prono, in basso torna supino (ciclo)
            if c.zottman { return 180 * (smooth01((t - 0.36) / 0.14) - smooth01((t - 0.86) / 0.14)) }
            if let e = c.turn { return lerp(rho(c.grip), e, smooth01(prog(t, s))) }
            return rho(c.grip)
        }
        func prg(_ t: Float, _ s: Float) -> Float {
            if c.zottman { return smooth01(t / 0.36) - smooth01((t - 0.5) / 0.36) }
            return prog(t, s)
        }
        func body(_ t: Float) -> Pose {
            var p = standing()
            arms(&p, u: u, th: { s in lerp(c.th0, c.th1, prg(t, s)) }, gx: { _ in c.gx })
            if c.oneArm { p.armR = .fk(dirS(2, out: 8, side: -1), dirS(10, out: 4, side: -1)) }
            setGrips(&p) { s in rhoAt(t, s) }
            return p
        }
        var kg: Float = 0
        switch c.tool { case .bar, .ez: kg = 24; case .db: kg = 20; case .kb: kg = 16; case .disc: kg = 10; default: break }
        let z = balanced(kg) { body($0) }
        let pose = { (t: Float) -> Pose in var p = body(t); p.root.z = z; return p }
        let isLoop = loop || c.zottman
        let top: Float = loop ? 0.25 : c.zottman ? 0.36 : 1
        let drift = elbowDrift(pose, loop: isLoop)
        var rules = [
            Rule("gomito fermo al fianco: spostamento massimo (cm)", nil, 0...1.5) { _ in drift },
            Rule("braccio dalla verticale", nil, 0...12) { angle($0.s.L.el - $0.s.L.sh, V3(0, -1, 0)) },
            Rule("braccio quasi disteso in basso", 0, c.minElbow0...175) { $0.elbow() },
            Rule("avambraccio su: angolo interno del gomito in alto", top, 40...58) { $0.elbow() },
            Rule("busto fermo, dalla verticale", nil, 0...5) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("polso in linea", nil, 0...3) { $0.wrist() },
            Rule("busto in equilibrio sopra i piedi: anca (gradi)", nil, 165...180) { $0.hip() }
        ]
        if !c.oneArm { rules.append(Rule("presa / larghezza spalle", 0, (2 * c.gx / Dim.biacromial - 0.1)...(2 * c.gx / Dim.biacromial + 0.1)) { $0.gripWidth }) }
        switch c.tool {
        case .bar, .ez:
            rules.append(Rule("barra davanti al corpo, non dentro (cm)", nil, 0...60) { o in segGap(o, o.gripC - X * 40, o.gripC + X * 40, 1.35, trunkLegs) })
            rules.append(Rule("in basso la barra è vicina alle cosce (cm)", 0, 0...6) { o in segGap(o, o.gripC - X * 20, o.gripC + X * 20, 1.35, [G.tL, G.tR]) })
        case .db:
            rules.append(Rule("manubri fuori da busto e gambe (cm)", nil, -0.2...60) { o in
                [Float(1), -1].map { s in let a = axisOf(o.s, s), g = o.s.arm(s).grip
                    return min(segGap(o, g + a * 9, g + a * 9.01, 5.5, trunkLegs), segGap(o, g - a * 9, g - a * 9.01, 5.5, trunkLegs)) }.min()! })
        default: rules.append(Rule("mani fuori da busto e gambe (cm)", nil, 0...80) { o in o.gap(o.s.L.grip, 4.3, [G.torso, G.tL, G.tR]) })
        }
        if c.grip == .martello {
            if case .db = c.tool { rules.append(Rule("martello: impugnatura avanti-dietro a braccio giù (gradi da Z)", 0, 0...15) { angle(axisOf($0.s, 1), V3(0, 0, 1)) }) }
            else { rules.append(Rule("martello: impugnatura avanti-dietro, scarto dal piano sagittale (gradi)", 0, 0...15) { abs(asin(max(-1, min(1, axisOf($0.s, 1).x)))) * 180 / .pi }) }
        }
        var m = Move(id: c.id, title: c.title, primary: [.bicipiti], cam: c.cam, rest: top, frames: isLoop ? 36 : 26, loop: isLoop, pose: pose,
            props: { k, t in
                var q = Props()
                let ax = { (s: Float) in axisOf(k, s) }
                let mid = (k.L.grip + k.R.grip) / 2
                switch c.tool {
                case .bar(let half, let plate): q.barbell(mid, half: half, plate: plate, collar: half - 14.5)
                case .ez: ez(&q, mid, gx: c.gx)
                case .db: for s: Float in [1, -1] { q.dumbbell(k.arm(s).grip, axis: ax(s), half: 11, r: 5.5) }
                case .cable:
                    q.pulley(V3(0, 10, 52), column: V3(0, 0, 62), height: 40)
                    q.handle(mid - X * (c.gx + 8), mid + X * (c.gx + 8)); q.cable(V3(0, 10, 52), mid)
                case .rope:
                    q.pulley(V3(0, 10, 52), column: V3(0, 0, 62), height: 40)
                    let d = normalize(V3(0, 10, 52) - mid), knot = mid + d * 22, lb = q.label()
                    for h in [k.L.grip, k.R.grip] { let a = normalize(h - knot); q.cap(knot, h, 1.2, label: lb); q.cap(h, h + a * 7, 1.2, label: lb); q.ball(h + a * 8, 2.3, label: lb) }
                    q.cable(V3(0, 10, 52), knot)
                case .handle:
                    let g = k.L.grip, a = ax(1), pl = V3(14, 10, 52)
                    q.pulley(pl, column: V3(14, 0, 62), height: 40); q.handle(g - a * 6, g + a * 6)
                    let y = g + normalize(pl - g) * 11; q.cap(g + a * 6, y, 0.8); q.cap(g - a * 6, y, 0.8); q.cable(pl, y)
                case .band:
                    for s: Float in [1, -1] { q.cable(V3(s * 11, 1, 6), k.arm(s).grip) }
                case .ezBand:
                    ez(&q, mid, gx: c.gx)
                    for s: Float in [1, -1] { q.cable(V3(s * 11, 1, 6), mid + V3(s * (c.gx + 7), 0, 0)) }
                case .kb:
                    q.kettlebell(mid, down: V3(0, -1, 0), r: 8.5)
                case .disc:
                    q.disc(mid, axis: V3(0, 0, 1), r: 14.5, thick: 1.8)
                case .none: break
                }
                thumbs(&q, k, ax, sides: c.oneArm ? [1] : [1, -1])
                return q
            },
            rules: rules, covers: c.covers, note: c.note
            + (c.minElbow0 < 160 ? "; in basso il gomito resta leggermente più flesso (minimo \(Int(c.minElbow0)) gradi) perché con questa impugnatura l'attrezzo toccherebbe le cosce" : "")
            + (c.grip == .martello && c.tool.isLinked ? "; presa a martello misurata come scarto dal piano sagittale: con l'avambraccio inclinato l'asse è perpendicolare all'avambraccio, non a Z" : ""))
        m.load = kg > 0 ? kg : nil
        return m
    }

    static func curls() -> [Move] {
        let bar = Tool.bar(half: 66, plate: 14)
        return [
            curl(CurlSpec(id: "curl_barbell", title: "Curl con bilanciere", covers: ["barbell_curl"], tool: bar)),
            curl(CurlSpec(id: "curl_barbell_close", title: "Curl con bilanciere a presa stretta", covers: ["fx_close_grip_standing_barbell_curl"], tool: bar, gx: 13, th0: 13, out: 3, back: 10, cam: Cam(az: 38, el: 10))),
            curl(CurlSpec(id: "curl_barbell_wide", title: "Curl con bilanciere a presa larga", covers: ["fx_wide_grip_standing_barbell_curl"], tool: bar, gx: 31, th0: 16, back: 7, cam: Cam(az: 38, el: 10))),
            curl(CurlSpec(id: "curl_barbell_reverse", title: "Curl inverso con bilanciere", covers: ["fx_reverse_barbell_curl"], tool: bar, grip: .prona)),
            curl(CurlSpec(id: "curl_ez", title: "Curl con barra EZ", covers: ["fx_ez_bar_curl"], tool: .ez, gx: 19, th0: 17, back: 6)),
            curl(CurlSpec(id: "curl_ez_close", title: "Curl con barra EZ a presa stretta", covers: ["fx_close_grip_ez_bar_curl"], tool: .ez, gx: 12.5, th0: 12, out: 3, back: 11, cam: Cam(az: 38, el: 10))),
            curl(CurlSpec(id: "curl_db", title: "Curl con manubri", covers: ["db_curl"], tool: .db, gx: 31.5, th0: 13, out: 11, back: 4)),
            curl(CurlSpec(id: "curl_db_alternate", title: "Curl alternato con manubri", covers: ["fx_dumbbell_alternate_bicep_curl"], tool: .db, gx: 31.5, th0: 13, out: 11, back: 4, alt: .alternato)),
            curl(CurlSpec(id: "curl_hammer", title: "Curl a martello", covers: ["hammer_curl"], tool: .db, grip: .martello, gx: 26, th0: 9, out: 8, back: 2)),
            curl(CurlSpec(id: "curl_hammer_alternate", title: "Curl a martello alternato", covers: ["fx_alternate_hammer_curl"], tool: .db, grip: .martello, gx: 26, th0: 9, out: 8, back: 2, alt: .alternato)),
            curl(CurlSpec(id: "curl_db_reverse", title: "Curl inverso con manubri", covers: ["fx_standing_dumbbell_reverse_curl"], tool: .db, grip: .prona, gx: 31.5, th0: 13, out: 11, back: 4)),
            curl(CurlSpec(id: "curl_zottman", title: "Zottman curl", covers: ["fx_zottman_curl"], tool: .db, gx: 31.5, th0: 13, out: 11, back: 4, zottman: true))
        ]
    }

    // MARK: pushdown
    enum Attach { case barra, corda, v, inversa, maniglia, elastico, catene }
    static func pushdown(_ id: String, _ title: String, _ covers: [String], _ a: Attach, kneel: Bool = false) -> Move {
        let pul = V3(0, kneel ? 196 : 204, 42)
        let lean: Float = 10
        let one = a == .maniglia
        let u = { (s: Float) -> V3 in dirS(9, out: a == .v ? 2 : a == .corda ? 4 : 6, side: s) }
        let grip: G0 = a == .inversa ? .sup : (a == .corda || a == .elastico || a == .maniglia || a == .catene) ? .martello : .prona
        let gx0: Float = a == .corda ? 6 : a == .v ? 13 : a == .maniglia ? 19 : a == .elastico || a == .catene ? 17.5 : 17
        let th0: Float = 95, th1: Float = a == .corda ? 8 : a == .v ? 1 : a == .elastico ? 2 : 3
        func body(_ t: Float) -> Pose {
            var p = Pose(); p.neck = V3(-4, 0, 0); p.lum = V3(-1, 0, 0)
            p.pitch = lean
            if kneel {
                p.root = V3(0, 8 + Dim.th - 1, -4)
                p.legs { s in .fk(dirS(6, out: 3, side: s), V3(0, -0.04, -1), V3(0, -0.12, -1)) }
            } else {
                p.plant(half: 11, out: 10); p.root = V3(0, Dim.hipY - 1.5, -3)
            }
            let spread = a == .corda ? lerp(gx0, 21, smooth01((t - 0.3) / 0.7)) : gx0
            if one {
                p.armR = .fk(dirS(4, out: 8, side: -1), dirS(12, out: 4, side: -1))
                arms(&p, u: u, th: { s in lerp(th0, th1, t) }, gx: { _ in spread })
                p.armR = .fk(dirS(4, out: 8, side: -1), dirS(12, out: 4, side: -1)); 
            } else {
                arms(&p, u: u, th: { _ in lerp(th0, th1, t) }, gx: { _ in spread })
            }
            setGrips(&p) { _ in rho(grip) }
            return p
        }
        let z = kneel ? body(0).root.z : balanced(0) { body($0) }
        let pose = { (t: Float) -> Pose in var p = body(t); p.root.z = z; return p }
        let drift = elbowDrift(pose, loop: false)
        let sides: [Float] = one ? [1] : [1, -1]
        var rules = [
            Rule("gomito fermo al fianco: spostamento massimo (cm)", nil, 0...1.5) { _ in drift },
            Rule("braccio dalla verticale", nil, 0...14) { angle($0.s.L.el - $0.s.L.sh, V3(0, -1, 0)) },
            Rule("partenza con gomito circa a 90 gradi", 0, 75...100) { $0.elbow() },
            Rule("braccia distese in basso", 1, 165...180) { $0.elbow() },
            Rule("busto leggermente inclinato", nil, 3...18) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("polso in linea", nil, 0...3) { $0.wrist() },
            Rule("mani fuori da busto e cosce (cm)", nil, 0...80) { o in sides.map { o.gap(o.s.arm($0).grip, 4.3, [G.torso, G.tL, G.tR]) }.min()! }
        ]
        if kneel { rules.append(Rule("ginocchia a terra (cm del centro dal pavimento)", nil, 6...10) { $0.s.lL.kn.y }) }
        let m = Move(id: id, title: title, primary: [.tricipiti], cam: Cam(az: 68, el: 10), rest: 1, pose: pose,
            props: { k, t in
                var q = Props()
                let l = k.L.grip, r = k.R.grip, mid = (l + r) / 2
                if a != .elastico { q.pulley(pul, column: V3(0, 0, 80), height: 212) } else { q.box(V3(0, 106, 80), V3(3.2, 106, 3.2), round: 0.8); q.box(V3(0, 2, 80), V3(16, 2, 16), round: 0.8) }
                switch a {
                case .barra, .inversa:
                    q.handle(mid - X * 25, mid + X * 25); q.cable(pul, mid + V3(0, 1.4, 0))
                case .v:
                    let top = mid + V3(0, 6, 0), lb = q.label()
                    for s: Float in [-1, 1] { q.cap(mid + V3(s * 17, -3.4, 0), mid + V3(s * 9, 0, 0), 1.35, label: lb); q.cap(mid + V3(s * 9, 0, 0), top, 1.35, label: lb) }
                    q.cable(pul, top)
                case .corda:
                    var d = normalize(pul - mid); d.x = 0
                    let knot = mid + normalize(d) * 22, lb = q.label()
                    for h in [l, r] { let dn = normalize(h - knot); q.cap(knot, h, 1.2, label: lb); q.cap(h, h + dn * 7, 1.2, label: lb); q.ball(h + dn * 8, 2.3, label: lb) }
                    q.cable(pul, knot)
                case .maniglia:
                    let ax = axisOf(k, 1); q.handle(l - ax * 6, l + ax * 6)
                    let d = normalize(pul - l), y = l + d * 11
                    q.cap(l + ax * 6, y, 0.8); q.cap(l - ax * 6, y, 0.8); q.cable(pul, y)
                case .elastico:
                    for s: Float in [1, -1] { let g = k.arm(s).grip; q.cable(V3(s * 3, 204, 77), g) }
                case .catene:
                    for s: Float in [1, -1] { let g = k.arm(s).grip, ax = axisOf(k, s); q.handle(g - ax * 6, g + ax * 6); q.cable(pul, g) }
                }
                thumbs(&q, k, { axisOf(k, $0) }, sides: sides)
                return q
            },
            rules: rules, covers: covers, note: "tecnica comune, fonte non letta")
        return m
    }
    static func pushdowns() -> [Move] {
        [
            pushdown("pushdown_bar", "Pushdown ai cavi", ["cable_pushdown"], .barra),
            pushdown("pushdown_rope", "Pushdown con corda", ["fx_triceps_pushdown_rope_attachment"], .corda),
            pushdown("pushdown_vbar", "Pushdown con barra a V", ["fx_triceps_pushdown_v_bar_attachment"], .v),
            pushdown("pushdown_reverse", "Pushdown a presa inversa", ["fx_reverse_grip_triceps_pushdown"], .inversa),
            pushdown("pushdown_one_arm", "Pushdown a un braccio", ["cable_triceps_single", "fx_cable_one_arm_tricep_extension"], .maniglia),
            pushdown("pushdown_band", "Pushdown con elastico", ["band_pushdown"], .elastico),
            pushdown("pushdown_kneeling", "Pushdown in ginocchio", ["fx_kneeling_cable_triceps_extension"], .corda, kneel: true)
        ]
    }
}


// MARK: - elastici, cavi e varianti in piedi
extension Br {
    static func bandsAndCables() -> [Move] {
        let cam = Cam(az: 55, el: 10)
        return [
            curl(CurlSpec(id: "curl_cable", title: "Curl al cavo basso", covers: ["cable_curl", "fx_standing_biceps_cable_curl"], tool: .cable, gx: 20)),
            curl(CurlSpec(id: "curl_cable_reverse", title: "Curl inverso al cavo", covers: ["fx_reverse_cable_curl"], tool: .cable, grip: .prona, gx: 20)),
            curl(CurlSpec(id: "curl_cable_rope", title: "Curl a martello con corda", covers: ["fx_cable_hammer_curls_rope_attachment"], tool: .rope, grip: .martello, gx: 13, th0: 18, out: 4, back: 9, minElbow0: 155)),
            curl(CurlSpec(id: "curl_cable_one_arm", title: "Curl al cavo a un braccio", covers: ["fx_standing_one_arm_cable_curl"], tool: .handle, gx: 22, oneArm: true)),
            curl(CurlSpec(id: "curl_band", title: "Curl con elastico", covers: ["band_curl"], tool: .band, gx: 22)),
            curl(CurlSpec(id: "curl_band_hammer", title: "Curl a martello con elastico", covers: ["band_hammer_curl"], tool: .band, grip: .martello, gx: 25, th0: 10, out: 8, back: 2)),
            curl(CurlSpec(id: "curl_ez_band", title: "Curl EZ stretto con elastico", covers: ["fx_close_grip_ez_bar_curl_with_band"], tool: .ezBand, gx: 12.5, th0: 12, out: 3, back: 11)),
            curl(CurlSpec(id: "curl_kettlebell", title: "Curl con kettlebell", covers: ["kb_curl"], tool: .kb, grip: .martello, gx: 6, th0: 18, out: 2, back: 11.5, minElbow0: 148,
                          note: "tecnica comune, fonte non letta; con due mani sulla stessa kettlebell gli avambracci convergono")),
            curl(CurlSpec(id: "curl_plate_reverse", title: "Curl inverso con disco", covers: ["fx_reverse_plate_curls"], tool: .disc, grip: .prona, gx: 15.5, th0: 16, out: 4, back: 9, minElbow0: 155)),
            curl(CurlSpec(id: "curl_inner", title: "Curl interno in piedi", covers: ["fx_standing_inner_biceps_curl"], tool: .db, gx: 31.5, th0: 13, out: 11, back: 4, cam: cam, turn: -30,
                          note: "istruzione del catalogo: i mignoli salgono più in alto dei pollici")),
            drag(), highCable()
        ]
    }

    static func drag() -> Move {
        func body(_ t: Float) -> Pose {
            var p = standing(); p.lum = V3(-2, 0, 0)
            var b = Build(); b.body(solve(p))
            let y = lerp(82.5, 119, t)
            let c = touchBar(b, from: V3(0, y, 60), dir: V3(0, 0, -1), half: 20, groups: [G.torso, G.tL, G.tR])
            p.arms { s in .grip(c + V3(s * 21, 0, 0), pole: V3(s * 0.25, 0, -1)) }
            p.grips { _ in X }
            return p
        }
        let z = balanced(24) { body($0) }
        let pose = { (t: Float) -> Pose in
            // la barra è calcolata sul corpo: il bacino si sposta insieme ai bersagli
            var p = body(t)
            let dz = z - p.root.z; p.root.z = z
            func moved(_ a: Arm) -> Arm { if case .grip(let g, let pl) = a { return .grip(g + V3(0, 0, dz), pole: pl) }; return a }
            p.armL = moved(p.armL); p.armR = moved(p.armR)
            return p
        }
        var m = Move(id: "curl_drag", title: "Drag curl", primary: [.bicipiti], cam: Cam(az: 68, el: 10), rest: 1, pose: pose,
            props: { k, _ in var q = Props(); q.barbell((k.L.grip + k.R.grip) / 2, half: 66, plate: 14, collar: 51.5); thumbs(&q, k, { axisOf(k, $0) }); return q },
            rules: [
                Rule("barra a contatto del corpo (cm)", nil, -0.4...1.2) { o in segGap(o, o.gripC - X * 20, o.gripC + X * 20, 1.35, [G.torso, G.tL, G.tR]) },
                Rule("gomiti indietro in alto (cm dietro la spalla)", 1, 6...30) { $0.s.L.sh.z - $0.s.L.el.z },
                Rule("braccio quasi disteso in basso", 0, 150...178) { $0.elbow() },
                Rule("gomito flesso in alto", 1, 45...90) { $0.elbow() },
                Rule("busto fermo", nil, 0...5) { $0.trunk },
                Rule("schiena neutra", nil, -12...6) { $0.spine }
            ], covers: ["fx_drag_curl"], note: "tecnica comune, fonte non letta")
        m.load = 24
        return m
    }

    /// Curl ai cavi alti: braccia aperte all'altezza delle spalle, le mani vanno verso le orecchie.
    static func highCable() -> Move {
        func pose(_ t: Float) -> Pose {
            var p = standing(); let th = lerp(12, 122, t)
            p.arms { s in .fk(V3(s, -0.04, 0.12), V3(s * cos(rad(th)), sin(rad(th)), 0.12)) }
            p.grips { s in V3(0, 0, 1) * s * s }
            return p
        }
        let drift = elbowDrift(pose, loop: false)
        return Move(id: "curl_cable_high", title: "Curl ai cavi alti", primary: [.bicipiti], cam: Cam(az: 24, el: 8), rest: 1, pose: pose,
            props: { k, _ in
                var q = Props()
                for s: Float in [1, -1] {
                    let g = k.arm(s).grip, pl = V3(s * 100, 172, 3)
                    q.pulley(pl, column: V3(s * 110, 0, 3), height: 195)
                    q.handle(g - V3(0, 0, 6), g + V3(0, 0, 6)); let y = g + normalize(pl - g) * 10
                    q.cap(g - V3(0, 0, 6), y, 0.8); q.cap(g + V3(0, 0, 6), y, 0.8); q.cable(pl, y)
                }
                return q
            },
            rules: [
                Rule("gomito fermo: spostamento massimo (cm)", nil, 0...1.5) { _ in drift },
                Rule("braccio all'altezza della spalla (gradi dal busto)", nil, 80...100) { $0.armLift() },
                Rule("braccia quasi distese in partenza", 0, 155...178) { $0.elbow() },
                Rule("mani verso la testa", 1, 40...65) { $0.elbow() },
                Rule("busto fermo", nil, 0...4) { $0.trunk },
                Rule("mani fuori dalla testa (cm)", nil, 0...90) { o in o.gap(o.s.L.grip, 4.3, [G.head]) }
            ], covers: ["fx_high_cable_curls", "fx_overhead_cable_curl"], note: "tecnica comune, fonte non letta")
    }
}

// MARK: - appoggi
extension Br {
    static let seatTop: Float = 45
    /// Seduto: cosce orizzontali, piedi piatti.
    static func seated(pitch: Float, half: Float = 15) -> Pose {
        var p = Pose(); p.root = V3(0, seatTop + 10.8, 0); p.pitch = pitch; p.lum = V3(-2, 0, 0)
        p.legs { s in .ik(V3(s * half, Dim.ankleY, 44), pole: V3(s * 0.2, 1, 0.3), toe: V3(s * 0.2, 0, 1)) }
        return p
    }
    /// Cuscino appoggiato al busto dalla parte `back` (-1 schiena, +1 petto): la faccia tocca il punto più sporgente.
    static func trunkPad(_ p: Pose, back: Float, from y0: Float, to y1: Float) -> (face: V3, n: V3, up: V3, half: Float) {
        let k = solve(p); var b = Build(); b.body(k)
        let up = k.chest.r.columns.1, n = k.chest.r.columns.2 * (-back)     // n punta verso il corpo
        var d: Float = 1e9
        for yy in stride(from: y0, through: y1, by: 3) {
            for x: Float in [-9, -4, 0, 4, 9] {
                let from = k.chest.o + up * yy + X * x - n * 45
                let hit = touch(b, from: from, dir: n, r: 0, groups: [G.torso, G.head])
                if bodyDist(b, hit, groups: [G.torso, G.head]) < 0.3 { d = min(d, dot(hit, n)) }
            }
        }
        let c = k.chest.o + up * ((y0 + y1) / 2)
        return (c + n * (d + 0.5 - dot(c, n)), n, up, (y1 - y0) / 2 + 3)
    }
    static func supportPosts(_ q: inout Props, _ z: Float, top: Float) {
        let f = q.label()
        q.box(V3(0, top / 2, z), V3(2.6, top / 2, 2.6), round: 0.6, label: f); q.box(V3(0, 2.2, z), V3(22, 2.2, 2.8), round: 0.8, label: f)
    }
}

// MARK: - curl seduti, su panca inclinata, proni
extension Br {
    enum Seat { case upright, incline, prone }
    static func benchCurl(_ id: String, _ title: String, _ covers: [String], seat: Seat, tool: Tool = .db, grip: G0 = .sup, turn: Float? = nil,
                          alt: Bool = false, gx gxv: Float = 34, note: String = "tecnica comune, fonte non letta") -> Move {
        let pitch: Float = seat == .upright ? -4 : seat == .incline ? -38 : 42
        func base() -> Pose {
            var p: Pose
            if seat == .prone {
                p = Pose(); p.root = V3(0, 76, 0); p.pitch = pitch; p.lum = V3(-3, 0, 0); p.neck = V3(-18, 0, 0)
                p.legs { s in .ik(V3(s * 20, Dim.ankleY, -46), pole: V3(s * 0.2, 0, 1), toe: V3(s * 0.2, 0, 1)) }
            } else {
                p = seated(pitch: pitch, half: 9.5); p.neck = V3(seat == .incline ? 18 : -1, 0, 0)
            }
            return p
        }
        let b0 = base()
        let pad = seat == .prone ? trunkPad(b0, back: 1, from: -26, to: 14) : trunkPad(b0, back: -1, from: -18, to: seat == .incline ? 42 : 24)
        let u = { (s: Float) -> V3 in dirS(seat == .prone ? 2 : 0, out: seat == .prone ? 12 : 13.5, side: s) }
        let th1: Float = seat == .prone ? 125 : 132
        func prog(_ t: Float, _ s: Float) -> Float { alt ? smooth01(max(0, sin(2 * .pi * t) * s)) : t }
        func pose(_ t: Float) -> Pose {
            var p = base()
            arms(&p, u: u, th: { s in lerp(8, th1, prog(t, s)) }, gx: { _ in gxv })
            setGrips(&p) { s in turn.map { lerp(rho(grip), $0, smooth01(prog(t, s))) } ?? rho(grip) }
            return p
        }
        let top: Float = alt ? 0.25 : 1
        let drift = elbowDrift(pose, loop: alt)
        var rules = [
            Rule("gomito fermo: spostamento massimo (cm)", nil, 0...1.5) { _ in drift },
            Rule("braccio verticale (gradi dalla verticale)", nil, 0...14) { angle($0.s.L.el - $0.s.L.sh, V3(0, -1, 0)) },
            Rule("braccio quasi disteso in basso", 0, 158...176) { $0.elbow() },
            Rule("angolo interno del gomito in alto", top, 40...65) { $0.elbow() },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("appoggio del busto sul cuscino (cm)", nil, -1.6...0.4) { o in
                var d: Float = 1e9
                for yy in stride(from: Float(-9), through: 12, by: 1.5) { for x: Float in [-8, -4, 0, 4, 8] {
                    d = min(d, bodyDist(o.b, pad.face + pad.up * yy + X * x, groups: [G.torso, G.head])) } }
                return d }
        ]
        if case .db = tool { rules.append(Rule("manubri fuori da busto e gambe (cm)", nil, -0.2...90) { o in
            [Float(1), -1].map { s in let a = axisOf(o.s, s), g = o.s.arm(s).grip
                return min(segGap(o, g + a * 9, g + a * 9.01, 5.5, trunkLegs), segGap(o, g - a * 9, g - a * 9.01, 5.5, trunkLegs)) }.min()! }) }
        return Move(id: id, title: title, primary: [.bicipiti], cam: Cam(az: seat == .prone ? 68 : 55, el: 10), rest: top, frames: alt ? 36 : 26, loop: alt, pose: pose,
            props: { k, _ in
                var q = Props()
                q.pad(pad.face, normal: pad.n, up: pad.up, halfLong: pad.half, halfWide: 12)
                let back = pad.face - pad.n * 7
                if seat == .prone { supportPosts(&q, back.z - 2, top: back.y - 3); supportPosts(&q, back.z - 16, top: back.y + pad.up.y / pad.up.z * -14 - 3) }
                else {
                    q.box(V3(0, seatTop - 3.5, 0), V3(13, 3.5, 17), round: 2.4)
                    supportPosts(&q, -12, top: seatTop - 7); supportPosts(&q, 12, top: seatTop - 7)
                }
                let mid = (k.L.grip + k.R.grip) / 2
                switch tool {
                case .bar(let half, let plate): q.barbell(mid, half: half, plate: plate, collar: half - 14.5)
                default: for s: Float in [1, -1] { q.dumbbell(k.arm(s).grip, axis: axisOf(k, s), half: 11, r: 5.5) }
                }
                thumbs(&q, k, { axisOf(k, $0) })
                return q
            },
            rules: rules, covers: covers, note: note)
    }
    static func seatedCurls() -> [Move] {
        [
            benchCurl("curl_incline", "Curl su panca inclinata", ["incline_db_curl", "fx_flexor_incline_dumbbell_curls"], seat: .incline),
            benchCurl("curl_incline_alternate", "Curl alternato su panca inclinata", ["fx_alternate_incline_dumbbell_curl"], seat: .incline, alt: true),
            benchCurl("curl_incline_hammer", "Curl a martello su panca inclinata", ["fx_incline_hammer_curls"], seat: .incline, grip: .martello),
            benchCurl("curl_incline_inner", "Curl interno su panca inclinata", ["fx_incline_inner_biceps_curl"], seat: .incline, turn: -30, gx: 35, note: "istruzione del catalogo: mignoli verso l'alto"),
            benchCurl("curl_seated", "Curl con manubri da seduto", ["fx_seated_dumbbell_curl"], seat: .upright, grip: .martello, turn: 0),
            benchCurl("curl_seated_inner", "Curl interno da seduto", ["fx_seated_dumbbell_inner_biceps_curl"], seat: .upright, turn: -30, gx: 35, note: "istruzione del catalogo: mignoli più in alto dei pollici"),
            benchCurl("curl_prone_incline_bar", "Curl prono su panca inclinata con bilanciere", ["fx_barbell_curls_lying_against_an_incline"], seat: .prone, tool: .bar(half: 66, plate: 12), gx: 24),
            benchCurl("curl_prone_incline_db", "Curl prono su panca inclinata", ["fx_dumbbell_prone_incline_curl"], seat: .prone)
        ]
    }
}

// MARK: - panca Scott e macchine con appoggio delle braccia
extension Br {
    enum PTool { case bar, ez, db, cable, machine }
    static func preacher(_ id: String, _ title: String, _ covers: [String], tool: PTool, grip: G0 = .sup, one: Bool = false,
                         zottman: Bool = false, extend: Bool = false, gx gxv: Float = 20, note: String = "tecnica comune, fonte non letta") -> Move {
        let elev: Float = extend ? 62 : 48       // braccio: gradi dalla verticale, in avanti
        func base() -> Pose {
            var p = seated(pitch: 10); p.lum = V3(2, 0, 0); p.tho = V3(4, 0, 0); p.neck = V3(-6, 0, 0); p.protract = 1.5
            p.root.y = seatTop + 10.8
            return p
        }
        let u = { (s: Float) -> V3 in dirS(elev, out: 6, side: s) }
        let th0: Float = extend ? 95 : 10, th1: Float = extend ? 6 : 108
        func prg(_ t: Float) -> Float { zottman ? smooth01(t / 0.36) - smooth01((t - 0.5) / 0.36) : t }
        func pose(_ t: Float) -> Pose {
            var p = base()
            arms(&p, u: u, th: { _ in lerp(th0, th1, prg(t)) }, gx: { _ in gxv })
            if one { p.armR = .grip(V3(-12, seatTop + 33, 27), pole: V3(-1, -0.3, -0.3)) }
            setGrips(&p) { s in zottman ? 180 * (smooth01((t - 0.36) / 0.14) - smooth01((t - 0.86) / 0.14)) : rho(grip) }
            return p
        }
        // cuscino sotto il braccio: faccia superiore a una distanza dall'asse pari al raggio del braccio
        let k0 = solve(pose(0)), ua = normalize(u(0))
        let nUp = normalize(V3(0, sin(rad(elev)), cos(rad(elev))) )        // perpendicolare al braccio, verso l'alto
        func face(_ d: Float) -> V3 { let c = lerp(k0.L.sh, k0.L.el, 0.8); return V3(0, c.y, c.z) - nUp * d }
        var d: Float = 3
        do {
            var b = Build(); b.body(k0)
            while d < 10, (0...10).map({ bodyDist(b, face(d) + normalize(V3(0, ua.y, ua.z)) * (Float($0) - 5) * 1.2 + X * k0.L.el.x * 0.95, groups: [G.uL]) }).min()! < -0.8 { d += 0.1 }
        }
        let pf = face(d), padAlong = normalize(V3(0, ua.y, ua.z))
        let top: Float = zottman ? 0.36 : 1
        let drift = elbowDrift(pose, loop: zottman)
        let sides: [Float] = one ? [1] : [1, -1]
        var rules = [
            Rule("gomito fermo sull'appoggio: spostamento massimo (cm)", nil, 0...1.5) { _ in drift },
            Rule("braccio appoggiato al cuscino (cm)", nil, -1.5...0.5) { o in
                (0...10).map { bodyDist(o.b, pf + padAlong * (Float($0) - 5) * 1.2 + X * o.s.L.el.x * 0.95, groups: [G.uL]) }.min()! },
            Rule("braccio inclinato in avanti (gradi dalla verticale)", nil, 40...70) { angle($0.s.L.el - $0.s.L.sh, V3(0, -1, 0)) },
            Rule("busto fermo, appena in avanti", nil, 5...20) { $0.trunk },
            Rule("schiena non ingobbita", nil, -12...14) { $0.spine },
            Rule("cuscino fuori dal busto (cm)", nil, -1.0...40) { o in
                var v: Float = 1e9
                for a in stride(from: Float(-8), through: 8, by: 1.6) { for x: Float in [-12, 0, 12] { v = min(v, bodyDist(o.b, pf + padAlong * a - nUp * 2 + X * x, groups: [G.torso, G.tL, G.tR])) } }
                return v }
        ]
        if extend {
            rules.append(Rule("partenza flessa", 0, 70...100) { $0.elbow() })
            rules.append(Rule("braccia distese in fondo", 1, 160...180) { $0.elbow() })
        } else {
            rules.append(Rule("braccia quasi distese, non bloccate", 0, 155...175) { $0.elbow() })
            rules.append(Rule("flessione completa", top, 55...80) { $0.elbow() })
        }
        return Move(id: id, title: title, primary: [extend ? .tricipiti : .bicipiti], cam: Cam(az: 68, el: 12), rest: extend ? 1 : top, frames: zottman ? 36 : 26, loop: zottman, pose: pose,
            props: { k, _ in
                var q = Props()
                q.pad(pf, normal: nUp, up: -padAlong, halfLong: 8, halfWide: one ? 16 : 26)
                let post = pf - nUp * 7
                supportPosts(&q, post.z + 3, top: post.y - 3)
                q.box(V3(0, seatTop - 3.5, -2), V3(13, 3.5, 14), round: 2.4); supportPosts(&q, -8, top: seatTop - 7)
                let mid = (k.L.grip + k.R.grip) / 2
                switch tool {
                case .bar: q.barbell(mid, half: 66, plate: 12, collar: 51.5)
                case .ez: ez(&q, mid, gx: gxv)
                case .db: for s in sides { q.dumbbell(k.arm(s).grip, axis: axisOf(k, s), half: 11, r: 5.5) }
                case .cable:
                    let pl = V3(0, 12, 92)
                    q.pulley(pl, column: V3(0, 0, 102), height: 45); q.handle(mid - X * 28, mid + X * 28); q.cable(pl, mid)
                case .machine:
                    for s: Float in [1, -1] {
                        let a = k.arm(s), pivot = V3(s * 34, a.el.y, a.el.z), g = a.grip
                        let l = q.label()
                        q.cap(g - X * (s * 4), V3(s * 34, g.y, g.z), 1.5, label: l); q.cap(pivot, V3(s * 34, g.y, g.z), 2.0, label: l)
                        q.ball(pivot, 3.6); q.leg(pivot, V3(s * 34, 2, pivot.z), 2.4)
                        q.box(V3(s * 34, 2, pivot.z), V3(5, 2, 20), round: 0.8)
                    }
                }
                thumbs(&q, k, { axisOf(k, $0) }, sides: sides)
                return q
            },
            rules: rules, covers: covers, note: note)
    }
    static func preachers() -> [Move] {
        [
            preacher("preacher_bar", "Curl alla panca Scott", ["fx_preacher_curl"], tool: .bar, gx: 20),
            preacher("preacher_reverse", "Curl inverso alla panca Scott", ["fx_reverse_barbell_preacher_curls"], tool: .bar, grip: .prona, gx: 20),
            preacher("preacher_db", "Curl alla panca Scott con due manubri", ["fx_two_arm_dumbbell_preacher_curl"], tool: .db, gx: 19),
            preacher("preacher_db_one", "Curl alla panca Scott a un braccio", ["fx_one_arm_dumbbell_preacher_curl"], tool: .db, one: true, gx: 19),
            preacher("preacher_hammer", "Curl a martello alla panca Scott", ["fx_preacher_hammer_dumbbell_curl"], tool: .db, grip: .martello, gx: 19),
            preacher("preacher_zottman", "Zottman alla panca Scott", ["fx_zottman_preacher_curl"], tool: .db, zottman: true, gx: 19),
            preacher("preacher_cable", "Curl alla panca Scott ai cavi", ["fx_cable_preacher_curl"], tool: .cable, gx: 19),
            preacher("preacher_machine", "Curl alla macchina", ["preacher_curl_machine", "fx_machine_bicep_curl"], tool: .machine, gx: 20),
            preacher("triceps_machine", "Estensioni tricipiti alla macchina", ["fx_machine_triceps_extension"], tool: .machine, grip: .martello, extend: true, gx: 20)
        ]
    }
}

// MARK: - estensioni sopra la testa
extension Br {
    enum OTool { case dbTwo, dbOne, bar, rope, handle, two, kb, band }
    static func overhead(_ id: String, _ title: String, _ covers: [String], tool: OTool, sit: Bool = false) -> Move {
        let one = tool == .dbOne || tool == .handle
        let cable = tool == .rope || tool == .handle || tool == .two || tool == .band
        let gxv: Float = tool == .dbTwo ? 5 : tool == .kb ? 8 : tool == .bar ? 12 : tool == .two ? 7 : 9
        let elev: Float = cable && tool != .band ? 160 : 172
        func base() -> Pose {
            var p: Pose
            if sit { p = seated(pitch: -2) }
            else if tool == .rope || tool == .handle || tool == .two {
                p = Pose(); p.root = V3(0, Dim.hipY - 5, 0); p.pitch = 10
                p.legs { s in .ik(V3(s * 11, Dim.ankleY, s > 0 ? 20 : -18), pole: V3(s * 0.12, 0, 1), toe: V3(s * 0.14, 0, 1)) }
            } else { p = standing() }
            p.lum = V3(-1, 0, 0); p.neck = V3(6, 0, 0); p.shrug = 2
            return p
        }
        let u = { (s: Float) -> V3 in dirS(elev, out: -9, side: s) }
        let th0: Float = 13, th1: Float = 122
        func pose(_ t: Float) -> Pose {
            var p = base()
            arms(&p, u: u, th: { _ in lerp(th0, th1, t) }, gx: { _ in gxv })
            if one { p.armR = .fk(dirS(2, out: 9, side: -1), dirS(10, out: 4, side: -1)) }
            p.grips { _ in X }
            return p
        }
        var z: Float? = nil
        if !sit && !cable { z = balanced(tool == .bar ? 24 : 16) { pose($0) } }
        let fixed = { (t: Float) -> Pose in var p = pose(t); if let z { p.root.z = z }; return p }
        let sb = sit ? trunkPad(base(), back: -1, from: -18, to: 20) : nil
        let drift = elbowDrift(fixed, loop: false)
        let sides: [Float] = one ? [1] : [1, -1]
        var rules = [
            Rule("gomito fermo: spostamento massimo (cm)", nil, 0...1.5) { _ in drift },
            Rule("braccio verso l'alto (gradi dalla verticale)", nil, 0...30) { angle($0.s.L.el - $0.s.L.sh, V3(0, 1, 0)) },
            Rule("gomito vicino alla testa (cm dal piano mediano)", nil, 9...19) { abs($0.s.L.el.x) },
            Rule("braccia distese in alto", 0, 158...180) { $0.elbow() },
            Rule("flessione completa dietro la testa", 1, 45...70) { $0.elbow() },
            Rule("mani dietro la testa in fondo (cm)", 1, 6...45) { o in o.s.head.o.z - o.s.L.grip.z },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("busto fermo", nil, 0...15) { $0.trunk }
        ]
        if !one { rules.append(Rule("mani fuori da testa e schiena (cm)", nil, 0...90) { o in o.gap(o.s.L.grip, 4.3, [G.torso, G.head]) }) }
        var m = Move(id: id, title: title, primary: [.tricipiti], cam: Cam(az: 62, el: 9), rest: 1, pose: fixed,
            props: { k, t in
                var q = Props()
                if let sb {
                    q.pad(sb.face, normal: sb.n, up: sb.up, halfLong: sb.half, halfWide: 12)
                    q.box(V3(0, seatTop - 3.5, 0), V3(13, 3.5, 17), round: 2.4); supportPosts(&q, -12, top: seatTop - 7); supportPosts(&q, 12, top: seatTop - 7)
                }
                let l = k.L.grip, r = k.R.grip, mid = (l + r) / 2
                switch tool {
                case .dbTwo:
                    // manubrio verticale: i palmi stanno sotto il disco alto
                    let dn = normalize(V3(0, -1, 0))
                    q.dumbbell(mid + dn * 7, axis: V3(0, 1, 0), half: 13, r: 6.5)
                case .dbOne: q.dumbbell(l, axis: X, half: 11, r: 5.5)
                case .bar: q.barbell(mid, half: 66, plate: 12, collar: 51.5)
                case .kb: q.kettlebell(mid, down: V3(0, -1, 0), r: 8.5)
                case .rope:
                    let pl = V3(0, 14, -68); q.pulley(pl, column: V3(0, 0, -78), height: 45)
                    var d = normalize(pl - mid); d.x = 0; let knot = mid + normalize(d) * 20, lb = q.label()
                    for h in [l, r] { let a = normalize(h - knot); q.cap(knot, h, 1.2, label: lb); q.cap(h, h + a * 6, 1.2, label: lb); q.ball(h + a * 7, 2.2, label: lb) }
                    q.cable(pl, knot)
                case .handle:
                    let pl = V3(9, 14, -68); q.pulley(pl, column: V3(9, 0, -78), height: 45)
                    q.handle(l - X * 6, l + X * 6); let y = l + normalize(pl - l) * 11; q.cap(l + X * 6, y, 0.8); q.cap(l - X * 6, y, 0.8); q.cable(pl, y)
                case .two:
                    let pl = V3(0, 14, -68); q.pulley(pl, column: V3(0, 0, -78), height: 45)
                    q.handle(l + X * 5, r - X * 5); let y = mid + normalize(pl - mid) * 11; q.cap(mid + X * 7, y, 0.8); q.cap(mid - X * 7, y, 0.8); q.cable(pl, y)
                case .band:
                    for s: Float in [1, -1] {   // l'elastico passa dietro gambe e schiena, non attraverso il corpo
                        let hip = V3(s * 10, k.pelvis.o.y, k.pelvis.o.z - 19), back = k.chest.pt(V3(s * 10, 18, -17))
                        q.cable(V3(s * 10, 1, -6), hip); q.cable(hip, back); q.cable(back, k.arm(s).grip)
                    }
                }
                thumbs(&q, k, { _ in X }, sides: tool == .dbTwo ? [] : sides)
                return q
            },
            rules: rules, covers: covers, note: "tecnica comune, fonte non letta")
        if !sit && !cable { m.load = tool == .bar ? 24 : 16 }
        return m
    }
    static func overheads() -> [Move] {
        [
            overhead("overhead_db", "Estensioni sopra la testa con manubrio", ["overhead_db_extension", "fx_standing_dumbbell_triceps_extension"], tool: .dbTwo),
            overhead("overhead_db_seated", "Estensioni sopra la testa da seduto", ["fx_seated_triceps_press"], tool: .dbTwo, sit: true),
            overhead("overhead_db_one", "Estensione sopra la testa a un braccio", ["fx_dumbbell_one_arm_triceps_extension", "fx_standing_one_arm_dumbbell_triceps_extension"], tool: .dbOne),
            overhead("overhead_bar", "Estensioni sopra la testa con bilanciere", ["fx_standing_overhead_barbell_triceps_extension"], tool: .bar),
            overhead("overhead_rope", "Estensioni sopra la testa con corda ai cavi", ["cable_triceps_overhead", "fx_cable_rope_overhead_triceps_extension", "fx_triceps_overhead_extension_with_rope"], tool: .rope),
            overhead("overhead_cable_one", "Estensione al cavo basso a un braccio", ["fx_standing_low_pulley_one_arm_triceps_extension"], tool: .handle),
            overhead("overhead_kettlebell", "Estensioni sopra la testa con kettlebell", ["fx_kettlebell_overhead_triceps_extension"], tool: .kb),
            overhead("overhead_low_cable", "Estensioni al cavo basso con maniglia", ["fx_low_cable_triceps_extension"], tool: .two),
            overhead("overhead_band", "Estensioni sopra la testa con elastico", ["fx_speed_band_overhead_triceps"], tool: .band)
        ]
    }
}

// MARK: - french press e skull crusher
extension Br {
    enum LTool { case bar, ez, db, cable, kb, band }
    enum LBench { case flat, incline, decline, floor }
    enum Target { case forehead, behind, sides }
    static func lying(_ id: String, _ title: String, _ covers: [String], tool: LTool, bench: LBench = .flat, grip: G0 = .prona,
                      target: Target = .forehead, curlGrip: Bool = false) -> Move {
        let gxv: Float = tool == .db ? 15 : tool == .kb ? 6 : tool == .band ? 8 : 12
        let tilt: Float = target == .behind ? 24 : 10      // braccio inclinato verso la testa
        func base() -> Pose {
            switch bench {
            case .flat: return Moves.benchBase(Moves.benchFit.rootY)
            case .floor:
                var p = Moves.benchBase(Moves.benchFit.rootY - Moves.benchTop + 0.6)
                p.legs { s in .ik(V3(s * 14, Dim.ankleY, 46), pole: V3(s * 0.2, 1, 0), toe: V3(s * 0.2, 0, 1)) }
                return p
            case .incline:
                var p = seated(pitch: -45); p.neck = V3(16, 0, 0); return p
            case .decline:
                var p = Pose(); p.root = V3(0, 62, 8); p.pitch = -104; p.lum = V3(-3, 0, 0); p.neck = V3(10, 0, 0)
                p.legs { s in .fk(V3(s * 0.12, 0.45, 0.9), V3(0, -0.95, 0.3), V3(0, -0.6, 0.8)) }
                return p
            }
        }
        let k0 = solve(base()), up = k0.chest.r.columns.1, front = k0.chest.r.columns.2
        let ua = normalize(front * cos(rad(tilt)) + up * sin(rad(tilt)))
        let u = { (s: Float) -> V3 in normalize(ua + X * (s * -0.03)) }
        func at(_ th: Float, _ t0: Float = 0) -> Pose {
            var p = base()
            arms(&p, u: u, th: { _ in th }, gx: { _ in gxv })
            setGrips(&p) { _ in rho(grip) }
            return p
        }
        // flessione finale: l'attrezzo arriva vicino alla testa senza toccarla, al massimo 118 gradi
        var th1: Float = 60
        while th1 < 122 {
            let k = solve(at(th1 + 1)); var b = Build(); b.body(k)
            let c = (k.L.grip + k.R.grip) / 2
            let d: Float
            if target == .sides || tool == .kb { d = bodyDist(b, k.L.grip, groups: [G.head]) - 5 }
            else { d = (-6...6).map { bodyDist(b, c + X * Float($0) * 1.5, groups: [G.head, G.torso]) }.min()! - 1.35 }
            if d < 1.2 { break }
            th1 += 1
        }
        let pose = { (t: Float) -> Pose in at(lerp(10, th1, t)) }
        let bp: (face: V3, n: V3, up: V3, half: Float)? = bench == .incline ? trunkPad(base(), back: -1, from: -18, to: 42) : bench == .decline ? trunkPad(base(), back: -1, from: -20, to: 42) : nil
        let drift = elbowDrift(pose, loop: false)
        var rules = [
            Rule("braccio fermo: spostamento del gomito (cm)", nil, 0...1.5) { _ in drift },
            Rule("braccio rispetto alla perpendicolare al busto (gradi)", nil, 0...30) { o in angle(o.s.L.el - o.s.L.sh, o.s.chest.r.columns.2) },
            Rule("braccia distese in alto", 0, 160...180) { $0.elbow() },
            Rule("flessione in fondo", 1, 55...100) { $0.elbow() },
            Rule("gomiti non allargati (cm dal piano mediano)", nil, 9...21) { abs($0.s.L.el.x) },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("attrezzo fuori dalla testa (cm)", nil, 0...90) { o in
                if target == .sides || tool == .kb { return o.gap(o.s.L.grip, 5, [G.head]) }
                return (-6...6).map { o.gap(o.gripC + X * Float($0) * 1.5, 1.35, [G.head]) }.min()! },
            Rule("in fondo l'attrezzo è vicino alla testa (cm)", 1, 0...16) { o in
                if target == .sides || tool == .kb { return o.gap(o.s.L.grip, 5, [G.head]) }
                return (-6...6).map { o.gap(o.gripC + X * Float($0) * 1.5, 1.35, [G.head, G.torso]) }.min()! }
        ]
        if target == .behind { rules.append(Rule("barra oltre la sommità della testa (cm)", 1, 0...40) { o in dot(o.gripC - o.s.head.pt(V3(0, 22, 0)), o.s.chest.r.columns.1) }) }
        let cam = Cam(az: tool == .db ? 62 : 70, el: 14)
        return Move(id: id, title: title, primary: [.tricipiti], cam: cam, rest: 1, frames: 28, pose: pose,
            props: { k, _ in
                var q = Props()
                switch bench {
                case .flat: q.bench(z0: -78, z1: 26, top: Moves.benchTop)
                case .floor: q.mat(z0: -85, z1: 55)
                case .incline:
                    q.pad(bp!.face, normal: bp!.n, up: bp!.up, halfLong: bp!.half, halfWide: 12)
                    q.box(V3(0, seatTop - 3.5, 0), V3(13, 3.5, 17), round: 2.4); supportPosts(&q, -12, top: seatTop - 7); supportPosts(&q, 12, top: seatTop - 7)
                case .decline:
                    q.pad(bp!.face, normal: bp!.n, up: bp!.up, halfLong: bp!.half + 6, halfWide: 13)
                    let under = bp!.face - bp!.n * 6
                    for dz: Float in [-14, 20] { let z = under.z + dz; supportPosts(&q, z, top: under.y + bp!.up.y / bp!.up.z * dz - 1) }
                    let sh = normalize(k.lL.an - k.lL.kn), n = normalize(V3(0, -sh.z, sh.y)), c = k.lL.kn + sh * 30 + (n.z > 0 ? n : -n) * 9.5
                    q.roller(V3(0, c.y, c.z), half: 20, r: 4)
                }
                let l = k.L.grip, r = k.R.grip, mid = (l + r) / 2
                switch tool {
                case .bar: q.barbell(mid, half: 62, plate: 11, collar: 47.5)
                case .ez: ez(&q, mid, gx: gxv)
                case .db: for s: Float in [1, -1] { q.dumbbell(k.arm(s).grip, axis: axisOf(k, s), half: 10, r: 5) }
                case .kb: q.kettlebell(mid, down: V3(0, -1, 0), r: 8)
                case .cable:
                    let pl = V3(0, 14, min(-110, k.head.o.z - 55)); q.pulley(pl, column: V3(0, 0, pl.z - 10), height: 45)
                    q.handle(mid - X * 22, mid + X * 22); q.cable(pl, mid)
                case .band:
                    for s: Float in [1, -1] { q.cable(V3(s * 6, 2, k.head.o.z - 45), k.arm(s).grip) }
                }
                thumbs(&q, k, { axisOf(k, $0) })
                return q
            },
            rules: rules, covers: covers, note: "tecnica comune, fonte non letta")
    }
    static func lyings() -> [Move] {
        [
            lying("french_press_bar", "French press con bilanciere", ["french_press"], tool: .bar),
            lying("french_press_ez", "French press con barra EZ", ["fx_lying_triceps_press"], tool: .ez),
            lying("french_press_behind", "French press dietro la testa", ["fx_lying_close_grip_barbell_triceps_extension_behind_the_head"], tool: .bar, target: .behind),
            lying("french_press_db", "Estensioni con manubri da sdraiato", ["fx_lying_dumbbell_tricep_extension"], tool: .db, grip: .martello, target: .sides),
            lying("french_press_db_pronated", "Estensioni con manubri a presa prona", ["fx_dumbbell_tricep_extension_pronated_grip"], tool: .db),
            lying("french_press_cable", "Estensioni al cavo da sdraiato", ["fx_cable_lying_triceps_extension"], tool: .cable),
            lying("french_press_incline", "French press su panca inclinata", ["fx_incline_barbell_triceps_extension"], tool: .bar, bench: .incline, target: .behind),
            lying("french_press_incline_cable", "Estensioni al cavo su panca inclinata", ["fx_cable_incline_triceps_extension"], tool: .cable, bench: .incline, grip: .martello, target: .behind),
            lying("french_press_decline_ez", "French press declinato con barra EZ", ["fx_decline_ez_bar_triceps_extension"], tool: .ez, bench: .decline),
            lying("french_press_decline_db", "Estensioni con manubri su panca declinata", ["fx_decline_dumbbell_triceps_extension"], tool: .db, bench: .decline, grip: .martello, target: .sides),
            lying("french_press_kettlebell", "French press con kettlebell", ["kb_skull_crusher"], tool: .kb, grip: .martello, target: .behind),
            lying("french_press_band", "French press con elastico", ["fx_band_skull_crusher"], tool: .band, bench: .floor, grip: .martello)
        ]
    }
}

// MARK: - panca a presa stretta, JM press
extension Br {
    /// Contatto sul torace con la stessa regola della panca di riferimento, presa circa larghezza spalle.
    static let closeFit: (low: V3, high: V3, half: Float, pole: V3) = {
        let s = solve(Moves.benchBase(Moves.benchFit.rootY)); var b = Build(); b.body(s)
        let half = Dim.biacromial / 2, sh = s.L.sh
        let z = s.chest.pt(V3(0, 4.3, 12)).z
        var h = Moves.benchTop + 34
        while barGap(b, V3(0, h, z)) > 0.02 { h -= 0.02 }
        let reach = Dim.ua + Dim.fa + Dim.grip - 0.06, dx = half - sh.x
        let high = V3(0, sh.y + (reach * reach - dx * dx).squareRoot(), sh.z)
        return (V3(0, h, z), high, half, V3(0.12, -0.5, 1))
    }()
    enum PressTool { case bar, ez, smith, db }
    static func closePress(_ id: String, _ title: String, _ covers: [String], tool: PressTool) -> Move {
        let f = closeFit
        let half: Float = tool == .ez ? 14 : tool == .db ? 6.5 : f.half
        let base0 = solve(Moves.benchBase(Moves.benchFit.rootY)); var b0 = Build(); b0.body(base0)
        var low = f.low
        if tool == .db { low.y += 10; low.z += 8 }
        if tool == .ez { low.y += 0.1; low.z += 1.2 }
        let reach = Dim.ua + Dim.fa + Dim.grip - 0.06, dx = half - base0.L.sh.x
        var high = V3(0, base0.L.sh.y + (reach * reach - dx * dx).squareRoot(), base0.L.sh.z)
        if tool == .smith { let dz = low.z - base0.L.sh.z; high = V3(0, base0.L.sh.y + (reach * reach - dx * dx - dz * dz).squareRoot(), low.z) }        // guide verticali
        func pose(_ t: Float) -> Pose {
            var p = Moves.benchBase(Moves.benchFit.rootY)
            let a = 1 - t      // t = 0 braccia tese, t = 1 petto
            let bar = V3(0, lerp(low.y, high.y, a), lerp(low.z, high.z, smooth01(a)))
            p.arms { sd in .grip(bar + V3(sd * half, 0, 0), pole: V3(sd * (tool == .db ? 0.5 : 0.3), -1, tool == .ez ? 0.45 : 0.6)) }
            p.grips { _ in tool == .db ? V3(0, 0, -1) : X }
            return p
        }
        var rules = [
            Rule("gomiti vicini al busto in basso (gradi dal fianco)", 1, 0...45) { let a = $0.s.L, z = $0.s.chest.r.columns.2, u = a.el - a.sh; return angle(u - z * dot(u, z), -$0.s.chest.r.columns.1) },
            Rule("braccia distese in alto", 0, 168...180) { $0.elbow() },
            Rule("gomiti raccolti per tutta la corsa (cm oltre la spalla)", nil, -8...15) { $0.s.L.el.x - $0.s.L.sh.x },
            Rule("flessione in basso", 1, 30...80) { $0.elbow() },
            Rule("avambraccio visto di lato in basso (gradi)", 1, 0...15) { let a = $0.s.L; return abs(atan2(a.wr.z - a.el.z, a.wr.y - a.el.y)) * 180 / .pi },
            Rule("polso in linea", nil, 0...5) { $0.wrist() },
            Rule("glutei sulla panca (cm)", nil, -1.6...0.1) { underside($0.b, x: 7, z: $0.s.pelvis.pt(V3(0, -2, 0)).z) - Moves.benchTop },
            Rule("scapole sulla panca (cm)", nil, -1.6...0.1) { underside($0.b, x: 9, z: $0.s.chest.pt(V3(0, 14, 0)).z) - Moves.benchTop }
        ]
        if tool == .db {
            rules.append(Rule("manubri uniti: distanza fra le mani (cm)", nil, 11...15) { abs($0.s.L.grip.x - $0.s.R.grip.x) })
            rules.append(Rule("manubri sopra il petto senza entrarci (cm)", 1, -0.3...6) { o in o.gap(o.s.L.grip, 5.5, [G.torso]) })
            rules.append(Rule("manubri sulla parte bassa dello sterno (cm)", 1, 3...9) { $0.onChest($0.gripC).y })
        } else {
            rules.append(Rule("barra che sfiora il petto (cm)", 1, -0.3...0.4) { barGap($0.b, $0.gripC) })
            rules.append(Rule("presa circa larghezza spalle", 0, tool == .ez ? 0.6...0.8 : 0.9...1.1) { $0.gripWidth })
            rules.append(Rule("punto di contatto basso sullo sterno", 1, 3...9) { $0.onChest($0.gripC).y })
        }
        return Move(id: id, title: title, primary: [.tricipiti], secondary: [.petto, .spalle], cam: Cam(az: 62, el: 16), rest: 1, frames: 32, pose: pose,
            props: { k, _ in
                var q = Props(); q.bench(z0: -78, z1: 26, top: Moves.benchTop)
                let mid = (k.L.grip + k.R.grip) / 2
                switch tool {
                case .bar: q.barbell(mid, half: 80, plate: 16, collar: 65.5)
                case .ez: ez(&q, mid, gx: half)
                case .smith:
                    q.barbell(mid, half: 80, plate: 16, collar: 65.5)
                    for s: Float in [-1, 1] { q.leg(V3(s * 60, 0, low.z - 3), V3(s * 60, 130, low.z - 3), 2.0); q.box(V3(s * 60, 2, low.z), V3(3, 2, 22), round: 0.8) }
                case .db: for s: Float in [1, -1] { q.dumbbell(k.arm(s).grip, axis: V3(0, 0, 1), half: 11, r: 5.5) }
                }
                thumbs(&q, k, { tool == .db ? V3(0, 0, -1) : X * $0 * -1 * -1 })
                return q
            },
            rules: rules, covers: covers, note: "tecnica comune, fonte non letta; contatto sullo sterno ammesso 3-9 cm in coordinate del torace; avambraccio misurato come angolo visto di lato, perché con la presa stretta converge di fronte")
    }
    static func jmPress() -> Move {
        let s0 = solve(Moves.benchBase(Moves.benchFit.rootY)), sh = s0.L.sh, half = Float(17)
        let reach = Dim.ua + Dim.fa + Dim.grip - 0.06, dx = half - sh.x
        let high = V3(0, sh.y + (reach * reach - dx * dx).squareRoot(), sh.z)
        let neck = s0.chest.pt(V3(0, 24, 6))
        var b0 = Build(); b0.body(s0)
        var h = Moves.benchTop + 40
        while (-6...6).map({ bodyDist(b0, V3(Float($0) * 3, h, neck.z), groups: [G.torso, G.head]) }).min()! - 1.35 > 15 { h -= 0.05 }
        let low = V3(0, h, neck.z)
        func pose(_ t: Float) -> Pose {
            var p = Moves.benchBase(Moves.benchFit.rootY)
            let bar = lerp(high, low, t)
            p.arms { s in .grip(bar + V3(s * half, 0, 0), pole: V3(s * 0.15, -0.35, 1)) }
            p.grips { _ in X }
            return p
        }
        return Move(id: "jm_press", title: "JM press", primary: [.tricipiti], secondary: [.petto], cam: Cam(az: 80, el: 12), rest: 1, frames: 30, pose: pose,
            props: { k, _ in var q = Props(); q.bench(z0: -78, z1: 26, top: Moves.benchTop); q.barbell((k.L.grip + k.R.grip) / 2, half: 80, plate: 14, collar: 65.5); thumbs(&q, k, { axisOf(k, $0) }); return q },
            rules: [
                Rule("braccia distese in alto", 0, 168...180) { $0.elbow() },
                Rule("gomiti flessi in fondo", 1, 50...90) { $0.elbow() },
                Rule("gomiti portati avanti, oltre la barra verso i piedi (cm)", 1, 6...30) { $0.s.L.el.z - $0.s.L.grip.z },
                Rule("barra sopra la gola (cm dal collo)", 1, -3...3) { $0.gripC.z - neck.z },
                Rule("aria fra barra e gola (cm)", nil, 4...60) { o in (-6...6).map { o.gap(o.gripC + X * Float($0) * 3, 1.35, [G.torso, G.head]) }.min()! },
                Rule("presa stretta", 0, 0.75...1.0) { $0.gripWidth }
            ], covers: ["fx_jm_press"], note: "tecnica comune, fonte non letta")
    }
    static func presses() -> [Move] {
        [
            closePress("close_grip_bench", "Panca a presa stretta", ["close_grip_bench"], tool: .bar),
            closePress("close_grip_bench_ez", "Panca stretta con barra EZ", ["fx_close_grip_ez_bar_press"], tool: .ez),
            closePress("close_grip_bench_smith", "Panca stretta al multipower", ["fx_smith_machine_close_grip_bench_press"], tool: .smith),
            jmPress()
        ]
    }
}

// MARK: - kickback
extension Br {
    enum KSup { case free, bench, seat }
    static func kickback(_ id: String, _ title: String, _ covers: [String], one: Bool, sup: KSup) -> Move {
        func base() -> Pose {
            var p: Pose
            switch sup {
            case .free:
                p = Pose(); p.plant(half: 13, out: 10); p.pitch = 72; p.root = V3(0, Dim.hipY - 9, -16)
            case .bench:
                p = Pose(); p.pitch = 72; p.root = V3(0, Dim.hipY - 10, -14)
                p.legs { s in .ik(V3(s * 13, Dim.ankleY, s > 0 ? -28 : 6), pole: V3(s * 0.12, 0, 1), toe: V3(s * 0.14, 0, 1)) }
            case .seat:
                p = seated(pitch: 66)
            }
            p.lum = V3(-3, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(-30, 0, 0)
            return p
        }
        let k0 = solve(base())
        let back = normalize(-k0.chest.r.columns.1)
        let u = { (s: Float) -> V3 in normalize(V3(s * 0.1, max(back.y, sup == .seat ? -0.2 : -0.12), back.z)) }
        let hand = V3(-18, 50, 0)
        func pose(_ t: Float) -> Pose {
            var p = base()
            arms(&p, u: u, th: { _ in lerp(88, 5, t) }, gx: { _ in sup == .seat ? 30 : 22 })
            if one {
                if sup == .bench { p.armR = .grip(V3(hand.x, hand.y, solve(base()).R.sh.z + 8), pole: V3(-0.6, 0, -1)) }
                else { let k = solve(base()); p.armR = .grip(k.lR.kn + V3(0, 9, -4), pole: V3(-0.7, -0.4, -1)) }
            }
            setGrips(&p) { _ in 90 }
            return p
        }
        var z: Float? = nil
        if sup == .free { z = balanced(16) { pose($0) } }
        let fixed = { (t: Float) -> Pose in var p = pose(t); if let z { p.root.z = z }; return p }
        let drift = elbowDrift(fixed, loop: false)
        let sides: [Float] = one ? [1] : [1, -1]
        let kf = solve(fixed(0))
        var rules = [
            Rule("braccio fermo: spostamento del gomito (cm)", nil, 0...1.5) { _ in drift },
            Rule("braccio parallelo al pavimento (gradi)", nil, 0...20) { o in abs(asin(normalize(o.s.L.el - o.s.L.sh).y) * 180 / .pi) },
            Rule("braccio lungo il busto (gradi dal fianco)", nil, 0...20) { $0.armLift() },
            Rule("partenza a gomito circa 90 gradi", 0, 85...105) { $0.elbow() },
            Rule("braccio disteso alla fine", 1, 162...180) { $0.elbow() },
            Rule("busto inclinato", nil, 50...80) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine }
        ]
        var m = Move(id: id, title: title, primary: [.tricipiti], cam: Cam(az: 115, el: 12), rest: 1, pose: fixed,
            props: { k, _ in
                var q = Props()
                for s in sides { q.dumbbell(k.arm(s).grip, axis: axisOf(k, s), half: 10, r: 5) }
                if one && sup == .bench {
                    let h = kf.R.grip
                    q.bench(z0: h.z - 14, z1: h.z + 34, top: h.y - 3.5, half: 12)
                }
                if sup == .seat { q.box(V3(0, seatTop - 3.5, 0), V3(13, 3.5, 17), round: 2.4); supportPosts(&q, -12, top: seatTop - 7); supportPosts(&q, 12, top: seatTop - 7) }
                thumbs(&q, k, { axisOf(k, $0) }, sides: sides)
                return q
            },
            rules: rules, covers: covers, note: "tecnica comune, fonte non letta")
        if sup == .free { m.load = 16 }
        return m
    }
    static func kickbacks() -> [Move] {
        [
            kickback("kickback_one_arm", "Kickback con manubrio", ["db_kickback", "fx_standing_bent_over_one_arm_dumbbell_triceps_extension"], one: true, sup: .bench),
            kickback("kickback_two_arms", "Kickback a due braccia", ["fx_standing_bent_over_two_arm_dumbbell_triceps_extension"], one: false, sup: .free),
            kickback("kickback_seated_one", "Kickback a un braccio da seduto", ["fx_seated_bent_over_one_arm_dumbbell_triceps_extension"], one: true, sup: .seat),
            kickback("kickback_seated_two", "Kickback a due braccia da seduto", ["fx_seated_bent_over_two_arm_dumbbell_triceps_extension"], one: false, sup: .seat)
        ]
    }
}

// MARK: - curl concentrato
extension Br {
    /// Seduto a gambe divaricate, busto in avanti: il gomito si appoggia all'interno della coscia.
    static func concentration(_ id: String, _ title: String, _ covers: [String], bar: Bool) -> Move {
        func base(_ half: Float) -> Pose {
            var p = seated(pitch: 59, half: half); p.lum = V3(1, 0, 0); p.neck = V3(-30, 0, 0)
            // manubrio: piedi più larghi delle ginocchia; bilanciere: piedi arretrati, così la barra passa davanti alle tibie
            p.legs { s in .ik(V3(s * (half + (bar ? 0 : 2)), Dim.ankleY, bar ? 30 : 44), pole: V3(s * 0.2, 1, 0.3), toe: V3(s * 0.2, 0, 1)) }
            return p
        }
        let u = { (s: Float) -> V3 in dirS(2, out: -7, side: s) }
        func build(_ half: Float, _ th: Float) -> Pose {
            var p = base(half)
            arms(&p, u: u, th: { _ in th }, gx: { _ in bar ? 8 : 9 })
            if !bar {
                let k = solve(p)
                p.armR = .grip(lerp(k.lR.hip, k.lR.kn, 0.85) + V3(0, 9.5, 0), pole: V3(-0.7, -0.4, -1))
            }
            setGrips(&p) { _ in 0 }
            return p
        }
        // l'apertura dei piedi è quella che porta la coscia a toccare il braccio appena sopra il gomito
        func contact(_ o: O, _ s: Float) -> Float {
            let a = o.s.arm(s)
            return (0...6).map { bodyDist(o.b, lerp(a.el, a.sh, Float($0) * 0.04), groups: [s > 0 ? G.tL : G.tR]) }.min()! - 4.0
        }
        var half: Float = 36
        while half > 10 {
            let k = solve(build(half, 8)); var b = Build(); b.body(k)
            if contact(O(s: k, b: b, p: Props(), t: 0), 1) < -0.3 { break }
            half -= 0.25
        }
        let pose = { (t: Float) -> Pose in build(half, lerp(21.5, 122, t)) }
        let drift = elbowDrift(pose, loop: false)
        let sides: [Float] = bar ? [1, -1] : [1]
        var rules = [
            Rule("gomito fermo: spostamento massimo (cm)", nil, 0...1.5) { _ in drift },
            Rule("braccio appoggiato all'interno della coscia (cm)", nil, -1.5...0.5) { contact($0, 1) },
            Rule("braccio quasi verticale (gradi)", nil, 0...16) { angle($0.s.L.el - $0.s.L.sh, V3(0, -1, 0)) },
            Rule("braccio quasi disteso in basso", 0, 158...176) { $0.elbow() },
            Rule("angolo interno del gomito in alto", 1, 40...65) { $0.elbow() },
            Rule("busto inclinato in avanti", nil, 45...65) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("attrezzo fuori da busto e gambe (cm)", nil, -0.3...90) { o in
                if bar { return segGap(o, o.gripC - X * 30, o.gripC + X * 30, 1.35, trunkLegs) }
                let a = axisOf(o.s, 1), g = o.s.L.grip
                return min(segGap(o, g + a * 6.5, g + a * 6.51, 4.5, trunkLegs), segGap(o, g - a * 6.5, g - a * 6.51, 4.5, trunkLegs)) }
        ]
        if bar { rules.append(Rule("presa stretta", 0, 0.3...0.6) { $0.gripWidth }) }
        return Move(id: id, title: title, primary: [.bicipiti], cam: Cam(az: bar ? 24 : 20, el: 14), rest: 1, pose: pose,
            props: { k, _ in
                var q = Props()
                q.box(V3(0, seatTop - 3.5, -4), V3(13, 3.5, 15), round: 2.4); supportPosts(&q, -12, top: seatTop - 7); supportPosts(&q, 6, top: seatTop - 7)
                if bar { q.barbell((k.L.grip + k.R.grip) / 2, half: 50, plate: 9, collar: 36) }
                else { q.dumbbell(k.L.grip, axis: axisOf(k, 1), half: 8, r: 4.5) }
                thumbs(&q, k, { axisOf(k, $0) }, sides: sides)
                return q
            },
            rules: rules, covers: covers, note: "tecnica comune, fonte non letta; busto inclinato ammesso 45-65 gradi (non 30-60) perché il gomito deve arrivare all'altezza della coscia")
    }
    static func concentrations() -> [Move] {
        [
            concentration("curl_concentration", "Curl concentrato", ["fx_concentration_curls"], bar: false),
            concentration("curl_concentration_bar", "Curl concentrato con bilanciere", ["fx_seated_close_grip_concentration_barbell_curl"], bar: true)
        ]
    }
}

// MARK: - curl dei polsi
extension Br {
    enum WSup { case thigh, bench, back }
    static func wrist(_ id: String, _ title: String, _ covers: [String], sup: WSup, tool: Tool, palmUp: Bool, one: Bool = false) -> Move {
        let half: Float = 15, x: Float = sup == .back ? 19 : 17, rhoW: Float = sup == .back || !palmUp ? 180 : 0
        let benchZ: Float = 30, benchHalf: Float = 13
        let a0: Float = sup == .back ? -5 : -45, a1: Float = sup == .back ? 62 : 45
        func base(_ pitch: Float) -> Pose {
            var p: Pose
            switch sup {
            case .thigh: p = seated(pitch: pitch, half: half); p.neck = V3(-22, 0, 0)
            case .bench:
                p = Pose(); let th: Float = 52, hy = 8 + Dim.th * cos(rad(th))
                p.root = V3(0, hy, -16); p.pitch = pitch; p.neck = V3(-22, 0, 0)
                p.legs { s in .fk(dirS(th, out: 5, side: s), V3(0, -0.02, -1), V3(0, -0.12, -1)) }
            case .back: p = standing()
            }
            return p
        }
        // gomito e polso fermi: il polso è scelto oltre il bordo, il gomito appoggiato, il busto quanto serve
        var elbow = V3(x, 90, 0), wr = V3(x, 92, -14), pitch: Float = 0, pole = V3(0, 0, -1)
        if sup == .back {
            let sh = solve(base(0)).L.sh, dx = x - sh.x, dz = wr.z - sh.z, reach = Dim.ua + Dim.fa - 0.3
            wr.y = sh.y - (reach * reach - dx * dx - dz * dz).squareRoot()
        } else {
            var wy: Float = sup == .thigh ? 62 : 49, ey: Float = sup == .thigh ? 66 : 50
            var wz: Float = benchZ + benchHalf + 5, ex: Float = x
            if sup == .thigh { let k = solve(base(50)); wz = k.lL.kn.z + 8.6; ex = 13 }
            for _ in 0..<24 {
                let d = V3(x - ex, wy - ey, 0), dz = max(1, Dim.fa * Dim.fa - dot(d, d)).squareRoot()
                elbow = V3(ex, ey, wz - dz); wr = V3(x, wy, wz)
                var lo: Float = 25, hi: Float = 85
                for _ in 0..<20 { pitch = (lo + hi) / 2; if length(solve(base(pitch)).L.sh - elbow) > Dim.ua { lo = pitch } else { hi = pitch } }
                pole = elbow - (solve(base(pitch)).L.sh + wr) / 2
                if sup == .bench { break }
                var p = base(pitch); p.arms { s in .fist(V3(s * wr.x, wr.y, wr.z), pole: V3(s * pole.x, pole.y, pole.z), hand: V3(0, 0, 1)) }
                let k = solve(p); var b = Build(); b.body(k)
                func gap(_ r: ClosedRange<Int>) -> Float {
                    r.map { let q = lerp(k.L.el, k.L.wr, Float($0) / 20); return bodyDist(b, q, groups: [G.tL, G.sL]) + bodyDist(b, q, groups: [G.fL]) }.min()!
                }
                ey -= 0.6 * gap(0...8); wy -= 0.6 * gap(10...18)
            }
        }
        let f = normalize(wr - elbow), up = normalize(V3(0, 1, 0) - f * f.y)
        func hand(_ deg: Float) -> V3 {
            sup == .back ? V3(0, -cos(rad(deg)), -sin(rad(deg))) : normalize(f * cos(rad(deg)) + up * sin(rad(deg)))
        }
        func pose(_ t: Float) -> Pose {
            var p = base(pitch)
            let h = hand(lerp(a0, a1, t))
            if sup == .back {
                p.arms { s in .fist(V3(s * x, wr.y, wr.z), pole: V3(s * 0.2, 0, -1), hand: h) }
            } else {
                p.arms { s in .fist(V3(s * wr.x, wr.y, wr.z), pole: V3(s * pole.x, pole.y, pole.z), hand: h) }
                if one {
                    let k = solve(base(pitch))
                    p.armR = .grip(lerp(k.lR.hip, k.lR.kn, 0.82) + V3(0, 10, 0), pole: V3(-0.7, -0.4, -1))
                }
            }
            p.grips { s in X * (s * cos(rad(rhoW))) }
            return p
        }
        let start = solve(pose(0))
        let still = (1...20).map { i -> Float in let k = solve(pose(Float(i) / 20)); return max(length(k.L.el - start.L.el), length(k.L.wr - start.L.wr)) }.max()!
        let sides: [Float] = one ? [1] : [1, -1]
        func wristAngle(_ o: O) -> Float {
            let a = o.s.L, fa = normalize(a.wr - a.el), h = normalize(a.grip - a.wr)
            let pos = sup == .back ? -h.z - (-fa.z) : dot(h, up)
            return (pos >= 0 ? 1 : -1) * angle(fa, h)
        }
        let swing = angle(hand(a0), hand(a1))
        func toolGap(_ o: O) -> Float {
            let g = o.s.L.grip, r: Float = { if case .db = tool { return 4.5 } else { return 1.35 } }()
            let pts: [V3] = { if case .db = tool { return [g + X * 6.5, g - X * 6.5] } else { return (-6...6).map { V3(Float($0) * 5, g.y, g.z) } } }()
            var d = pts.map { bodyDist(o.b, $0, groups: trunkLegs) - r }.min()!
            if sup == .bench {
                for q in pts {
                    let dz = max(0, abs(q.z - benchZ) - benchHalf), dy = max(0, abs(q.y - (Moves.benchTop - 3.5)) - 3.5)
                    d = min(d, (dz * dz + dy * dy).squareRoot() - r)
                }
            }
            return d
        }
        var rules = [
            Rule("avambraccio fermo: spostamento di gomito e polso (cm)", nil, 0...0.5) { _ in still },
            Rule("polso: escursione totale (gradi)", nil, 60...110) { _ in swing },
            Rule("polso in basso, estensione (negativa) entro 70 gradi", 0, -70...5) { wristAngle($0) },
            Rule("polso in alto, flessione o estensione entro 70 gradi", 1, 25...70) { wristAngle($0) },
            Rule("attrezzo nel centro del pugno (scarto, cm)", nil, 0...0.1) { abs(length($0.s.L.grip - $0.s.L.wr) - Dim.grip) },
            Rule("attrezzo fuori da gambe, busto e panca (cm)", nil, -0.3...90) { toolGap($0) }
        ]
        if sup == .thigh {
            rules.append(Rule("avambraccio appoggiato alla coscia (cm)", nil, -1.0...0.6) { o in
                (0...18).map { let q = lerp(o.s.L.el, o.s.L.wr, Float($0) / 20); return bodyDist(o.b, q, groups: [G.tL, G.sL]) + bodyDist(o.b, q, groups: [G.fL]) }.min()! })
            rules.append(Rule("polso oltre il ginocchio (cm)", nil, 4...14) { $0.s.L.wr.z - $0.s.lL.kn.z })
        }
        if sup == .bench {
            rules.append(Rule("avambraccio appoggiato alla panca (cm)", nil, -1.2...0.6) { o in
                (0...14).map { let q = lerp(o.s.L.el, o.s.L.wr, Float($0) / 20); return q.y + bodyDist(o.b, q, groups: [G.fL]) - Moves.benchTop }.min()! })
            rules.append(Rule("polso oltre il bordo della panca (cm)", nil, 3...10) { $0.s.L.wr.z - (benchZ + benchHalf) })
            rules.append(Rule("ginocchia a terra (cm del centro dal pavimento)", nil, 6...10) { $0.s.lL.kn.y })
        }
        if sup == .back {
            rules.append(Rule("braccia tese (angolo interno del gomito)", nil, 155...180) { $0.elbow() })
            rules.append(Rule("busto eretto (gradi dalla verticale)", nil, 0...5) { $0.trunk })
        }
        var m = Move(id: id, title: title, cam: Cam(az: sup == .back ? 115 : { if case .bar = tool { return 55 } else { return 68 } }(), el: sup == .back ? 10 : 15), rest: 1, pose: pose,
            props: { k, _ in
                var q = Props()
                switch sup {
                case .thigh: q.box(V3(0, seatTop - 3.5, -4), V3(13, 3.5, 15), round: 2.4); supportPosts(&q, -12, top: seatTop - 7); supportPosts(&q, 6, top: seatTop - 7)
                case .bench:
                    q.box(V3(0, Moves.benchTop - 3.5, benchZ), V3(40, 3.5, benchHalf), round: 2.4)
                    for sx: Float in [-33, 33] { q.box(V3(sx, (Moves.benchTop - 7) / 2, benchZ), V3(2.6, (Moves.benchTop - 7) / 2, 2.6), round: 0.6); q.box(V3(sx, 2.2, benchZ), V3(3, 2.2, 16), round: 0.8) }
                case .back: break
                }
                let mid = (k.L.grip + k.R.grip) / 2
                switch tool {
                case .db: for sd in sides { q.dumbbell(k.arm(sd).grip, axis: X, half: 8, r: 4.5) }
                case .cable:
                    let pl = V3(0, 14, 112); q.pulley(pl, column: V3(0, 0, 124), height: 45)
                    q.handle(mid - X * 26, mid + X * 26); q.cable(pl, mid)
                default: q.barbell(mid, half: 52, plate: sup == .back ? 9 : 6.5, collar: sup == .back ? 36 : 42)
                }
                thumbs(&q, k, { X * ($0 * cos(rad(rhoW))) }, sides: sides)
                return q
            },
            rules: rules, covers: covers, note: "tecnica comune, fonte non letta; il pugno resta chiuso, l'apertura delle dita non è disegnata")
        // da vicino: si muove solo la mano
        let c = solve(pose(0.5)), w = (c.L.wr + c.arm(one ? 1 : -1).wr) / 2
        m.focus = (w + V3(0, sup == .back ? 6 : 8, sup == .back ? 0 : -10), sup == .back ? 34 : 40)
        return m
    }
    static func wrists() -> [Move] {
        [
            wrist("wrist_up_bar", "Curl dei polsi con bilanciere da seduto", ["fx_seated_palm_up_barbell_wrist_curl"], sup: .thigh, tool: .bar(half: 50, plate: 9), palmUp: true),
            wrist("wrist_down_bar", "Curl dei polsi inverso con bilanciere da seduto", ["fx_seated_palms_down_barbell_wrist_curl"], sup: .thigh, tool: .bar(half: 50, plate: 9), palmUp: false),
            wrist("wrist_up_db", "Curl dei polsi con manubri da seduto", ["fx_seated_dumbbell_palms_up_wrist_curl"], sup: .thigh, tool: .db, palmUp: true),
            wrist("wrist_down_db", "Curl dei polsi inverso con manubri da seduto", ["fx_seated_dumbbell_palms_down_wrist_curl"], sup: .thigh, tool: .db, palmUp: false),
            wrist("wrist_up_one", "Curl del polso a un braccio", ["fx_seated_one_arm_dumbbell_palms_up_wrist_curl"], sup: .thigh, tool: .db, palmUp: true, one: true),
            wrist("wrist_down_one", "Curl del polso inverso a un braccio", ["fx_seated_one_arm_dumbbell_palms_down_wrist_curl"], sup: .thigh, tool: .db, palmUp: false, one: true),
            wrist("wrist_cable", "Curl dei polsi al cavo basso", ["fx_cable_wrist_curl", "fx_seated_two_arm_palms_up_low_pulley_wrist_curl"], sup: .thigh, tool: .cable, palmUp: true),
            wrist("wrist_bench_up_bar", "Curl dei polsi con bilanciere sulla panca", ["fx_palms_up_barbell_wrist_curl_over_a_bench"], sup: .bench, tool: .bar(half: 50, plate: 9), palmUp: true),
            wrist("wrist_bench_down_bar", "Curl dei polsi inverso con bilanciere sulla panca", ["fx_palms_down_wrist_curl_over_a_bench"], sup: .bench, tool: .bar(half: 50, plate: 9), palmUp: false),
            wrist("wrist_bench_up_db", "Curl dei polsi con manubri sulla panca", ["fx_palms_up_dumbbell_wrist_curl_over_a_bench"], sup: .bench, tool: .db, palmUp: true),
            wrist("wrist_bench_down_db", "Curl dei polsi inverso con manubri sulla panca", ["fx_palms_down_dumbbell_wrist_curl_over_a_bench"], sup: .bench, tool: .db, palmUp: false),
            wrist("wrist_behind_back", "Curl dei polsi dietro la schiena", ["fx_standing_palms_up_barbell_behind_the_back_wrist_curl"], sup: .back, tool: .bar(half: 60, plate: 9), palmUp: true)
        ]
    }
}

// MARK: - curl concentrato in piedi, curl da sdraiato, cinghie, corpo libero
extension Br {
    static func standingConcentration() -> Move {
        func base(_ kneeOut: Float) -> Pose {
            var p = Pose(); p.root = V3(0, 60, -24); p.pitch = 76; p.lum = V3(2, 0, 0); p.neck = V3(-36, 0, 0)
            p.legs { s in .ik(V3(s * 24, Dim.ankleY, -8), pole: V3(s * kneeOut, 0, 1), toe: V3(s * 0.35, 0, 1)) }
            return p
        }
        let u = { (s: Float) -> V3 in dirS(-11, out: -7, side: s) }
        func build(_ half: Float, _ th: Float) -> Pose {
            var p = base(half)
            arms(&p, u: u, th: { _ in th }, gx: { _ in 9 })
            let k = solve(p)
            p.armR = .grip(lerp(k.lR.hip, k.lR.kn, 0.82) + V3(0, 9.5, 2), pole: V3(-0.7, -0.4, -1))
            setGrips(&p) { _ in 0 }
            return p
        }
        func contact(_ o: O) -> Float {
            let a = o.s.L
            return (0...6).map { bodyDist(o.b, lerp(a.el, a.sh, Float($0) * 0.05), groups: [G.tL, G.sL]) }.min()! - 4.0
        }
        // le ginocchia si aprono quanto basta perché la coscia tocchi il braccio
        var half: Float = 1.6
        while half > -0.8 {
            let k = solve(build(half, 10)); var b = Build(); b.body(k)
            if contact(O(s: k, b: b, p: Props(), t: 0)) < -0.3 { break }
            half -= 0.02
        }
        let pose = { (t: Float) -> Pose in build(half, lerp(14, 122, t)) }
        let drift = elbowDrift(pose, loop: false)
        return Move(id: "curl_concentration_standing", title: "Curl concentrato in piedi", primary: [.bicipiti], cam: Cam(az: 20, el: 14), rest: 1, pose: pose,
            props: { k, _ in var q = Props(); q.dumbbell(k.L.grip, axis: axisOf(k, 1), half: 8, r: 4.5); thumbs(&q, k, { axisOf(k, $0) }, sides: [1]); return q },
            rules: [
                Rule("gomito fermo: spostamento massimo (cm)", nil, 0...1.5) { _ in drift },
                Rule("braccio appoggiato all'interno della coscia (cm)", nil, -1.5...0.5) { contact($0) },
                Rule("braccio quasi verticale (gradi)", nil, 0...16) { angle($0.s.L.el - $0.s.L.sh, V3(0, -1, 0)) },
                Rule("braccio quasi disteso in basso", 0, 158...176) { $0.elbow() },
                Rule("angolo interno del gomito in alto", 1, 40...65) { $0.elbow() },
                Rule("busto inclinato in avanti", nil, 65...85) { $0.trunk },
                Rule("schiena neutra", nil, -12...6) { $0.spine },
                Rule("manubrio fuori da busto e gambe (cm)", nil, -0.3...90) { o in
                    let a = axisOf(o.s, 1), g = o.s.L.grip
                    return min(bodyDist(o.b, g + a * 6.5, groups: trunkLegs), bodyDist(o.b, g - a * 6.5, groups: trunkLegs)) - 4.5 },
                Rule("piedi più larghi delle spalle (cm)", nil, 1...30) { $0.s.lL.an.x - $0.s.L.sh.x }
            ], covers: ["fx_standing_concentration_curl"], note: "tecnica comune, fonte non letta; la figura segue la descrizione del catalogo")
    }

    /// Curl supino: braccia lungo il busto, palmi in su; panca (manubri) o pavimento con cavo ai piedi.
    static func supineCurl(_ id: String, _ title: String, _ covers: [String], floor: Bool) -> Move {
        func base() -> Pose {
            if !floor { return Moves.benchBase(Moves.benchFit.rootY) }
            var p = Moves.benchBase(Moves.benchFit.rootY - Moves.benchTop + 0.6)
            p.legs { s in .fk(dirS(90, out: 7, side: s), V3(s * 0.12, 0, 1), V3(s * 0.2, 1, 0.25)) }
            return p
        }
        let sh = solve(base()).L.sh
        // il gomito resta accanto al fianco: a terra è appoggiato, sulla panca sta fuori dal bordo
        let elY: Float = floor ? 4.6 : sh.y - 3
        let dy = (elY - sh.y) / Dim.ua, out: Float = 0.29
        let u = { (s: Float) -> V3 in V3(s * out, dy, (1 - out * out - dy * dy).squareRoot()) }
        func pose(_ t: Float) -> Pose {
            var p = base()
            let th = lerp(floor ? 27 : 19, 128, t)
            p.arms { s in .fk(u(s), rotX(-th) * u(s)) }
            setGrips(&p) { _ in 0 }
            return p
        }
        let drift = elbowDrift(pose, loop: false)
        var rules = [
            Rule("gomito fermo: spostamento massimo (cm)", nil, 0...1.5) { _ in drift },
            Rule("braccio lungo il busto (gradi)", nil, 0...21) { o in angle(o.s.L.el - o.s.L.sh, -o.s.chest.r.columns.1) },
            Rule("braccio quasi disteso in basso", 0, (floor ? 150 : 158)...176) { $0.elbow() },
            Rule("angolo interno del gomito in alto", 1, 40...65) { $0.elbow() },
            Rule("attrezzo fuori da busto e gambe (cm)", nil, -0.3...90) { o in
                if floor { return segGap(o, o.gripC - X * 24, o.gripC + X * 24, 1.35, trunkLegs) }
                let g = o.s.L.grip
                return min(bodyDist(o.b, g + X * 6.5, groups: trunkLegs), bodyDist(o.b, g - X * 6.5, groups: trunkLegs)) - 4.5 },
            Rule("schiena neutra", nil, -12...6) { $0.spine }
        ]
        if floor { rules.append(Rule("gomito appoggiato a terra (cm del centro dal pavimento)", nil, 3...7) { $0.s.L.el.y }) }
        else { rules.append(Rule("manubrio fuori dal bordo della panca (cm)", nil, 0...30) { $0.s.L.grip.x - 6.5 - 4.5 - 14 + 5 }) }
        return Move(id: id, title: title, primary: [.bicipiti], cam: Cam(az: floor ? 68 : 55, el: floor ? 18 : 16), rest: 1, frames: 30, pose: pose,
            props: { k, _ in
                var q = Props()
                let mid = (k.L.grip + k.R.grip) / 2
                if floor {
                    let pl = V3(0, 10, k.lL.an.z + 30); q.pulley(pl, column: V3(0, 0, pl.z + 10), height: 40)
                    q.handle(mid - X * 26, mid + X * 26); q.cable(pl, mid)
                } else {
                    q.bench(z0: -78, z1: 26, top: Moves.benchTop)
                    for s: Float in [1, -1] { q.dumbbell(k.arm(s).grip, axis: X, half: 8, r: 4.5) }
                }
                thumbs(&q, k, { X * $0 })
                return q
            },
            rules: rules, covers: covers, note: "tecnica comune, fonte non letta" + (floor ? "; in basso il gomito resta a circa 153 gradi perché la barra non entri nelle cosce" : ""))
    }

    /// Cinghie: corpo teso che ruota sui talloni, lunghezza della cinghia costante.
    static func trx(_ id: String, _ title: String, _ covers: [String], curl: Bool) -> Move {
        let dir: Float = curl ? -1 : 1                 // -1: corpo inclinato indietro; +1: in avanti
        let anchor = V3(0, 250, curl ? 105 : -85)
        let e: Float = curl ? 4 : -8
        func body(_ lean: Float, _ th: Float) -> Pose {
            var p = Pose(); let l = Dim.th + Dim.sh - 0.3
            p.root = V3(0, Dim.ankleY + l * cos(rad(lean)), dir * l * sin(rad(lean))); p.pitch = dir * lean; p.neck = V3(-2, 0, 0)
            p.legs { s in .ik(V3(s * 10, Dim.ankleY + (curl ? 1.5 : 0), 0), pole: V3(0, 0, 1), toe: V3(s * 0.12, curl ? 0.3 : 0.02, 1)) }
            p.arms { s in
                let u = dirS(90 + e, out: curl ? 0 : 3, side: s)
                let f = dirS(90 + e + th, out: curl ? -2 : -5, side: s)
                return .fk(u, f)
            }
            p.grips { _ in X }
            return p
        }
        func len(_ lean: Float, _ th: Float) -> Float { length(solve(body(lean, th)).L.grip - (anchor + X * 16)) }
        let th0: Float = 8, th1: Float = curl ? 122 : 121.5
        let lean0: Float = curl ? 30 : 26
        let target = len(lean0, th0)
        func lean(_ t: Float) -> Float {
            let th = lerp(th0, th1, t)
            var best: Float = lean0, err: Float = 1e9
            for i in 0...1200 { let a = Float(i) * 0.05; let d = abs(len(a, th) - target); if d < err { err = d; best = a } }
            return best
        }
        let pose = { (t: Float) -> Pose in body(lean(t), lerp(th0, th1, t)) }
        return Move(id: id, title: title, primary: [curl ? .bicipiti : .tricipiti], cam: Cam(az: 74, el: 8), rest: 1, frames: 30, pose: pose,
            props: { k, _ in
                var q = Props()
                for s: Float in [1, -1] { let g = k.arm(s).grip; q.cable(anchor, g); q.handle(g - X * 6, g + X * 6) }
                let za = anchor.z + (curl ? 8 : -8)
                q.box(V3(0, 126, za), V3(3.2, 126, 3.2), round: 0.8); q.box(V3(0, 2, za), V3(18, 2, 14), round: 0.8); q.cap(V3(0, 250, za), anchor, 2.0)
                thumbs(&q, k, { X * ($0 * (curl ? 1 : -1)) })
                return q
            },
            rules: [
                Rule("corpo teso: anca (gradi)", nil, 170...180) { o in
                    var a = o.s.chest.o - o.s.pelvis.o, b = o.s.pelvis.o - (o.s.lL.kn + o.s.lR.kn) / 2; a.x = 0; b.x = 0
                    return 180 - angle(a, b) },
                Rule("cinghia di lunghezza costante (scarto, cm)", nil, 0...1) { o in abs(length(o.s.L.grip - (anchor + X * 16)) - target) },
                Rule("braccio all'altezza delle spalle (gradi dall'orizzontale)", nil, 0...12) { o in abs(asin(normalize(o.s.L.el - o.s.L.sh).y) * 180 / .pi) },
                Rule("braccia distese in partenza", 0, 160...180) { $0.elbow() },
                Rule("gomiti flessi in fondo", 1, 50...75) { $0.elbow() },
                Rule("mani alla fronte (distanza, cm)", 1, 0...24) { o in length(o.s.L.grip - o.s.head.pt(V3(8, 12, 9))) },
                Rule("mani fuori dalla testa (cm)", nil, 0...120) { o in o.gap(o.s.L.grip, 4.3, [G.head, G.torso]) }
            ], covers: covers, note: "tecnica comune, fonte non letta")
    }

    static func bodyPress() -> Move {
        let barY: Float = 84, l = Dim.th + Dim.sh - 0.3
        func body(_ lean: Float, _ hand: V3) -> Pose {
            var p = Pose(); p.root = V3(0, 18.5 + l * cos(rad(lean)), l * sin(rad(lean))); p.pitch = lean; p.neck = V3(-8, 0, 0)
            p.legs { s in .ik(V3(s * 9, 18.5, 0), pole: V3(0, 0, 1), toe: V3(s * 0.08, -0.75, 0.65)) }
            p.arms { s in .grip(hand + V3(s * 15, 0, 0), pole: V3(s * 0.15, -1, 0.15)) }
            p.grips { _ in X }
            return p
        }
        // la sbarra è dove la fronte arriva in fondo, appena sopra e dietro le mani; in alto le braccia sono distese sulla stessa sbarra
        var lo1: Float = 30, hi1: Float = 80
        for _ in 0..<24 {
            let m = (lo1 + hi1) / 2
            if solve(body(m, V3(0, barY, 150))).head.pt(V3(0, 12, 9)).y > barY + 9 { lo1 = m } else { hi1 = m }
        }
        let lean1 = lo1
        var hz: Float = 150
        for _ in 0..<12 { let k = solve(body(lean1, V3(0, barY, hz))); hz += (k.head.pt(V3(0, 12, 9)).z + 6 - hz) }
        let bar = V3(0, barY, hz), reach: Float = Dim.ua + Dim.fa + Dim.grip - 0.4
        var lo: Float = 20, hi: Float = lean1
        for _ in 0..<24 { let m = (lo + hi) / 2; if length(solve(body(m, bar)).L.sh - (bar + X * 15)) > reach { lo = m } else { hi = m } }
        let lean0 = hi
        let pose = { (t: Float) -> Pose in body(lerp(lean0, lean1, t), bar) }
        return Move(id: "triceps_body_press", title: "Estensioni dei tricipiti a corpo libero", primary: [.tricipiti], cam: Cam(az: 72, el: 9), rest: 1, frames: 30, pose: pose,
            props: { k, _ in
                var q = Props()
                q.cap(bar - X * 45, bar + X * 45, 1.6)
                for s: Float in [-42, 42] { q.box(V3(s, barY / 2, bar.z), V3(2.4, barY / 2, 2.4), round: 0.6); q.box(V3(s, 2, bar.z), V3(3, 2, 18), round: 0.8) }
                thumbs(&q, k, { X * (-$0) })
                return q
            },
            rules: [
                Rule("braccia distese in alto", 0, 160...180) { $0.elbow() },
                Rule("gomiti flessi in fondo", 1, 20...80) { $0.elbow() },
                Rule("fronte vicino alle mani (cm)", 1, 0...14) { o in let f = o.s.head.pt(V3(0, 12, 9)); return length(V3(0, f.y - bar.y, f.z - bar.z)) },
                Rule("gomiti raccolti (cm oltre la spalla)", nil, -8...12) { $0.s.L.el.x - $0.s.L.sh.x },
                Rule("corpo teso dalla testa ai talloni (gradi alle ginocchia)", nil, 168...180) { o in 180 - angle(o.s.lL.kn - o.s.lL.hip, o.s.lL.an - o.s.lL.kn) },
                Rule("testa e busto fuori dalla sbarra (cm)", nil, -0.3...200) { o in segGap(o, bar - X * 40, bar + X * 40, 1.6, [G.torso, G.head]) }
            ], covers: ["fx_body_tricep_press"], note: "tecnica comune, fonte non letta")
    }

    static func extras() -> [Move] {
        [
            standingConcentration(),
            supineCurl("curl_supine_db", "Curl supino con manubri", ["fx_lying_supine_dumbbell_curl"], floor: false),
            trx("trx_curl", "Curl alle cinghie", ["trx_biceps_curl"], curl: true),
            trx("trx_triceps", "Estensioni alle cinghie", ["trx_triceps_extension"], curl: false),
            bodyPress()
        ]
    }
}
