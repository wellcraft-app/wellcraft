import Foundation
import simd

// Definizione di un movimento e attrezzi di base. t = 0 inizio, t = 1 fine; `loop` = ciclo che riparte (corsa, bici).

struct Move {
    var id: String, title: String
    var primary: [Mu] = [], secondary: [Mu] = []
    var cam = Cam(az: 60, el: 10)
    var rest: Float = 0
    var frames = 26
    var loop = false
    var pose: (Float) -> Pose
    var props: (Skel, Float) -> Props = { _, _ in Props() }
    var rules: [Rule] = []                 // criteri tecnici dell'esercizio, con limiti
    var covers: [String] = []              // codici del catalogo che questa figura rappresenta esattamente
    var load: Float? = nil                 // in piedi: chili in mano (o addosso, vedi loadAt); nil = niente prova di equilibrio
    var loadAt: ((Skel) -> V3)? = nil      // dove sta il carico, se non fra le mani
    var feetMove = false                   // i piedi si spostano per natura dell'esercizio
    var note: String = ""                  // fonte o ragione dei limiti
    var oneWay = false                     // il ritorno non è l'andata al contrario (alzate olimpiche): va, si ferma, riparte da capo
    var focus: (V3, Float)? = nil          // inquadratura ravvicinata: centro e mezza altezza in cm (collo, polsi); nil = tutto il corpo
    var seconds: Double? = nil             // durata di un ciclo o di un'andata; nil = 1 s i cicli, 1,35 s gli altri
}

extension Props {
    /// Bilanciere: asta, manicotti, dischi. `axis` lungo l'asta.
    mutating func barbell(_ c: V3, axis: V3 = V3(1, 0, 0), half: Float = 66, plate: Float = 19, collar: Float = 50) {
        let u = normalize(axis)
        cap(c - u * half, c + u * half, 1.35)
        for s: Float in [-1, 1] {
            let l = label(); plateLabels.insert(l)
            cyl(c + u * (s * collar), c + u * (s * (collar + 4.5)), plate, round: 0.8, label: l)
            let m = label(); plateLabels.insert(m)
            cyl(c + u * (s * (collar + 4.6)), c + u * (s * (collar + 7.6)), plate * 0.72, round: 0.6, label: m)
            cyl(c + u * (s * (collar + 7.7)), c + u * (s * (collar + 10.5)), 3.0, round: 0.4)
        }
    }
    mutating func leg(_ a: V3, _ b: V3, _ t: Float = 2.2) { cap(a, b, t) }
    /// Panca piana: centro del cuscino, piano a `top`.
    mutating func bench(z0: Float, z1: Float, top: Float, half: Float = 14) {
        let zc = (z0 + z1) / 2
        box(V3(0, top - 3.5, zc), V3(half, 3.5, (z1 - z0) / 2), round: 2.4)
        let f = label()
        box(V3(0, top - 9.5, zc), V3(3, 2.5, (z1 - z0) / 2 - 12), round: 0.6, label: f)
        for z in [z0 + 16, z1 - 16] {
            box(V3(0, (top - 10) / 2 + 1, z), V3(2.6, (top - 12) / 2, 2.6), round: 0.6, label: f)
            box(V3(0, 2.2, z), V3(22, 2.2, 2.8), round: 0.8, label: f)
        }
    }
}


func smooth01(_ x: Float) -> Float { let t = max(0, min(1, x)); return t * t * (3 - 2 * t) }
