import Foundation
import simd

// Dalle superfici ai tracciati: contorni dove cambia l'oggetto o salta la profondità, poi levigati e semplificati.

enum Kind: UInt8 { case line = 0, detail = 1, cable = 2, muscle = 3, plate = 30, body = 31, cloth = 32, shade = 33, hair = 34 }   // 1…: muscolo = 10 + codice
struct Trac { var kind: UInt8; var closed: Bool; var pts: [SIMD2<Float>] }    // coordinate in pixel di lavoro

struct Liner {
    let w: Int, h: Int, cm: Float      // cm per pixel
    /// Segue i lati segnati sulla griglia dei vertici.
    func chain(_ eh: inout [UInt8], _ ev: inout [UInt8], loops: Bool = false) -> [(UInt8, Bool, [SIMD2<Float>])] {
        let W = w + 1
        func H(_ x: Int, _ y: Int) -> Int { y * W + x }
        func nb(_ x: Int, _ y: Int, _ eh: [UInt8], _ ev: [UInt8]) -> Int {
            var n = 0
            if x < w, eh[H(x, y)] > 0 { n += 1 }; if x > 0, eh[H(x - 1, y)] > 0 { n += 1 }
            if y < h, ev[H(x, y)] > 0 { n += 1 }; if y > 0, ev[H(x, y - 1)] > 0 { n += 1 }
            return n
        }
        var deg = [UInt8](repeating: 0, count: W * (h + 1))
        for y in 0...h { for x in 0...w {
            let i = H(x, y)
            if eh[i] > 0, x < w { deg[i] += 1; deg[i + 1] += 1 }
            if ev[i] > 0, y < h { deg[i] += 1; deg[i + W] += 1 }
        } }
        var out: [(UInt8, Bool, [SIMD2<Float>])] = []
        func step(_ x: Int, _ y: Int) -> (Int, Int, UInt8)? {
            let i = H(x, y)
            if x < w, eh[i] > 0 { let k = eh[i]; eh[i] = 0; return (x + 1, y, k) }
            if x > 0, eh[i - 1] > 0 { let k = eh[i - 1]; eh[i - 1] = 0; return (x - 1, y, k) }
            if y < h, ev[i] > 0 { let k = ev[i]; ev[i] = 0; return (x, y + 1, k) }
            if y > 0, ev[i - W] > 0 { let k = ev[i - W]; ev[i - W] = 0; return (x, y - 1, k) }
            return nil
        }
        func walk(_ x0: Int, _ y0: Int, closed: Bool) {
            var x = x0, y = y0; var p = [SIMD2<Float>(Float(x), Float(y))]; var votes = [0, 0, 0, 0]
            while let (nx, ny, k) = step(x, y) {
                votes[min(Int(k), 3)] += 1
                x = nx; y = ny; p.append(SIMD2(Float(x), Float(y)))
                if closed { if x == x0 && y == y0 { break } } else if deg[H(x, y)] != 2 { break }
            }
            if p.count > 1 { out.append((votes[2] > votes[1] ? 2 : 1, closed && x == x0 && y == y0, p)) }
        }
        // un'area ha solo anelli: dove due angoli si toccano si prosegue, altrimenti il pezzo si chiuderebbe con una corda
        if !loops { for y in 0...h { for x in 0...w where deg[H(x, y)] != 2 && deg[H(x, y)] > 0 { while nb(x, y, eh, ev) > 0 { walk(x, y, closed: false) } } } }
        for y in 0...h { for x in 0...w where (loops || deg[H(x, y)] == 2) && nb(x, y, eh, ev) > 0 { walk(x, y, closed: true) } }
        return out
    }
    static let ker: [Float] = { let s: Float = 3.2; let k = (-8...8).map { exp(-Float($0 * $0) / (2 * s * s)) }; let t = k.reduce(0, +); return k.map { $0 / t } }()
    static func smooth(_ p: [SIMD2<Float>], closed: Bool) -> [SIMD2<Float>] {
        let q = closed ? Array(p.dropLast()) : p, n = q.count
        if n < 5 { return p }
        var o = q
        for i in 0..<n {
            var s = SIMD2<Float>(0, 0)
            // agli estremi la finestra si stringe, così il capo resta fermo
            let m = closed ? 8 : min(8, i, n - 1 - i); var tw: Float = 0
            for j in -m...m { let k = closed ? ((i + j) % n + n) % n : i + j; s += q[k] * ker[j + 8]; tw += ker[j + 8] }
            o[i] = s / tw
        }
        if closed { o.append(o[0]) }
        return o
    }
    static func rdp(_ p: [SIMD2<Float>], _ eps: Float) -> [SIMD2<Float>] {
        if p.count < 3 { return p }
        var keep = [Bool](repeating: false, count: p.count); keep[0] = true; keep[p.count - 1] = true
        var st = [(0, p.count - 1)]
        while let (a, b) = st.popLast() {
            if b - a < 2 { continue }
            let d = p[b] - p[a], l = length(d); var m: Float = -1, mi = a
            for i in (a + 1)..<b { let v = p[i] - p[a]; let e = l < 0.001 ? length(v) : abs(v.x * d.y - v.y * d.x) / l; if e > m { m = e; mi = i } }
            if m > eps { keep[mi] = true; st.append((a, mi)); st.append((mi, b)) }
        }
        return p.indices.filter { keep[$0] }.map { p[$0] }
    }

    func lines(_ o: [Hit], eps: Float = 0.35) -> [Trac] {
        let W = w + 1
        var eh = [UInt8](repeating: 0, count: W * (h + 1)), ev = eh
        // 0 niente, 1 contorno, 2 dettaglio
        func edge(_ a: Hit, _ b: Hit) -> UInt8 {
            if a.group == b.group {
                if a.group < 0 { return 0 }
                if abs(a.depth - b.depth) > (a.group >= 12 ? 1.2 : a.group >= 10 ? 14 : 3.2), a.group < 12 || a.face / 8 != b.face / 8 { return 1 }
                if a.group < 12 { return a.face != b.face ? 2 : 0 }
                return a.face != b.face && a.face / 8 == b.face / 8 ? 2 : 0
            }
            if a.group < 0 || b.group < 0 || a.group >= 12 || b.group >= 12 { return 1 }
            if abs(a.depth - b.depth) > 1.1 { return 1 }
            return a.face != b.face ? 2 : 0
        }
        for y in 0..<h { for x in 0..<w {
            let i = y * w + x
            if x + 1 < w { let e = edge(o[i], o[i + 1]); if e > 0 { ev[y * W + x + 1] = e } }
            if y + 1 < h { let e = edge(o[i], o[i + w]); if e > 0 { eh[(y + 1) * W + x] = e } }
        } }
        // solchi fra due ventri: la linea c'è dove la superficie rientra, misurata su un anello, così non dipende dalla direzione
        let ring: [(Int, Int, SIMD2<Float>)] = (0..<12).map { let t = Float($0) * .pi / 6, r = 1.0 / cm; return (Int((cos(t) * r).rounded()), Int((sin(t) * r).rounded()), SIMD2(cos(t), sin(t))) }
        func groove(_ x: Int, _ y: Int, _ i: Int, _ j: Int) -> Bool {
            let a = o[i], b = o[j]
            if a.part == b.part || a.group < 0 || a.group >= 12 || b.group < 0 || b.group >= 12 || a.face > 1 || b.face > 1 || abs(a.depth - b.depth) > 1.1 { return false }
            // sotto il tessuto si legge solo la piega dei glutei; sulla mano bastano i contorni delle dita
            if a.face == 1 || b.face == 1 { if !(a.part % 40 == 11 || a.part % 40 == 12) || !(b.part % 40 == 11 || b.part % 40 == 12) { return false } }
            if (30...34).contains(a.part % 40) || (30...34).contains(b.part % 40), a.part < 80, b.part < 80 { return false }
            var s: Float = 0, n: Float = 0
            for (dx, dy, d) in ring {
                let X = x + dx, Y = y + dy; if X < 0 || Y < 0 || X >= w || Y >= h { continue }
                let q = o[Y * w + X]; if q.group < 0 || q.group >= 12 || abs(q.depth - a.depth) > 3 { continue }
                s -= q.nx * d.x - q.ny * d.y; n += 1
            }
            return n > 9 && s / n > 0.024
        }
        for y in 0..<h { for x in 0..<w {
            let i = y * w + x
            if x + 1 < w, ev[y * W + x + 1] == 0, groove(x, y, i, i + 1) { ev[y * W + x + 1] = 3 }
            if y + 1 < h, eh[(y + 1) * W + x] == 0, groove(x, y, i, i + w) { eh[(y + 1) * W + x] = 3 }
        } }
        // contorni e dettagli si seguono a parte: un dettaglio che tocca il contorno non lo spezza
        var out: [Trac] = []
        for cls: UInt8 in [1, 2, 3] {
            var a = eh.map { $0 == cls ? cls : 0 }, b = ev.map { $0 == cls ? cls : 0 }
            // un tratto corto è sporco solo se ha un capo libero: fra due incroci fa parte di un contorno
            let a0 = a, b0 = b
            func joined(_ q: SIMD2<Float>) -> Bool {
                let x = Int(q.x.rounded()), y = Int(q.y.rounded()); var n = 0
                if x < w, a0[y * W + x] > 0 { n += 1 }; if x > 0, a0[y * W + x - 1] > 0 { n += 1 }
                if y < h, b0[y * W + x] > 0 { n += 1 }; if y > 0, b0[(y - 1) * W + x] > 0 { n += 1 }
                return n > 2
            }
            for (_, c, p) in chain(&a, &b) where Float(p.count) * cm >= (cls == 1 ? 2.4 : cls == 2 ? 4.5 : 4.2) || (cls == 1 && !c && p.count > 1 && joined(p[0]) && joined(p[p.count - 1])) {
                out.append(Trac(kind: cls == 3 ? 3 : cls - 1, closed: c, pts: Liner.rdp(Liner.smooth(p, closed: c), eps)))
            }
        }
        return out
    }
    func region(_ kind: UInt8, _ o: [Hit], eps: Float = 0.6, least: Float = 5, _ inside: (Hit) -> Bool) -> [Trac] {
        let W = w + 1
        var eh = [UInt8](repeating: 0, count: W * (h + 1)), ev = eh; var any = false
        for y in 0..<h { var prev = false; for x in 0..<w {
            let on = inside(o[y * w + x]); if on { any = true }
            if on != prev { ev[y * W + x] = 1 }
            if on != (y > 0 && inside(o[(y - 1) * w + x])) { eh[y * W + x] = 1 }
            prev = on
        } }
        if !any { return [] }
        return chain(&eh, &ev, loops: true).compactMap { _, c, p in
            if Float(p.count) * cm < least { return nil }
            return Trac(kind: kind, closed: true, pts: Liner.rdp(Liner.smooth(p, closed: c), eps))
        }
    }
    /// Media sul solo corpo entro `cm` centimetri: ogni valore resta pesato su quanto corpo c'è attorno.
    private func soft(_ v0: [SIMD2<Float>], _ rad: Float) -> [SIMD2<Float>] {
        let r = max(1, Int((rad / cm).rounded())); var v = v0, t = v0
        for _ in 0..<2 {
            for y in 0..<h { var s = SIMD2<Float>(0, 0); for x in -r..<w { if x + r < w { s += v[y * w + x + r] }; if x - r - 1 >= 0 { s -= v[y * w + x - r - 1] }; if x >= 0 { t[y * w + x] = s } } }
            var row = [SIMD2<Float>](repeating: SIMD2(0, 0), count: w)
            for y in -r..<h {
                if y + r < h { for x in 0..<w { row[x] += t[(y + r) * w + x] } }
                if y - r - 1 >= 0 { for x in 0..<w { row[x] -= t[(y - r - 1) * w + x] } }
                if y >= 0 { for x in 0..<w { v[y * w + x] = row[x] } }
            }
        }
        return v
    }
    private func skin(_ q: Hit) -> Bool { q.group >= 0 && q.group < 12 }
    /// Ombra propria larga e pulita: le normali si mediano prima di decidere, così segue il volume e non i singoli muscoli.
    func shade(_ o: [Hit]) -> [Trac] {
        let v = soft(o.map { skin($0) ? SIMD2($0.nx * 0.62 - $0.ny * 0.5 - $0.nz * 0.6, 1) : SIMD2(0, 0) }, 1.7)
        var m = o; for i in m.indices { m[i].tag = skin(m[i]) && v[i].x > 0 ? 1 : 0 }
        return region(Kind.shade.rawValue, m, least: 34) { $0.tag == 1 }
    }
    /// Muscolo in tinta con il bordo ripulito: niente isole né dentellature, e sul contorno arriva fino alla linea.
    func muscle(_ mu: Int32, _ o: [Hit]) -> [Trac] {
        if !o.contains(where: { skin($0) && $0.tag == mu }) { return [] }
        let v = soft(o.map { skin($0) ? SIMD2($0.tag == mu ? 1 : 0, 1) : SIMD2(0, 0) }, 0.9)
        var m = o; for i in m.indices { m[i].tag = skin(m[i]) && v[i].x > 0.5 * v[i].y ? 1 : 0 }
        return region(10 + UInt8(mu), m, least: 16) { $0.tag == 1 }
    }
    /// Cavi: linee nello spazio, solo dove si vedono.
    func cables(_ list: [(V3, V3)], _ o: [Hit], cam: Cam, box: Box2) -> [Trac] {
        var out: [Trac] = []
        for (a, b) in list {
            let n = 400; var cur: [SIMD2<Float>] = []
            func flush() { if cur.count > 6 { out.append(Trac(kind: 2, closed: false, pts: [cur.first!, cur.last!])) }; cur = [] }
            for i in 0...n {
                let p = lerp(a, b, Float(i) / Float(n)), s = cam.proj(p)
                let px = SIMD2((s.x - box.x0) / box.w * Float(w), (s.y - box.y0) / box.h * Float(h))
                let ix = Int(px.x), iy = Int(px.y)
                let d = dot(p, cam.dir) + 400
                let vis = ix < 0 || iy < 0 || ix >= w || iy >= h || o[iy * w + ix].depth > d - 1.0
                if vis { cur.append(px) } else { flush() }
            }
            flush()
        }
        return out
    }
}
