import Foundation

// Griglia dei widget, logica pura: ordine, formati, nascosti e posizione di ogni widget. Non sa nulla di SwiftUI né delle pagine.

/// Quanto occupa un widget: colonne × righe.
enum DeskSpan: String, Codable, CaseIterable {
    case small, tall, high, wide, large, big, full
    var columns: Int { self == .full ? 4 : self == .wide || self == .large || self == .big ? 2 : 1 }
    /// Una riga intera in una finestra stretta ha meno larghezza: prende due righe, così il contenuto ci sta.
    func rows(_ of: Int) -> Int { self == .high || self == .big ? 3 : self == .tall || self == .large || (self == .full && of < 3) ? 2 : 1 }
}

/// Le misure di un riquadro: una sola, oppure Piccolo e Grande. Sul filo e nelle preferenze restano i nomi di `DeskSpan`, così le
/// versioni vecchie le capiscono ancora. Le misure salvate prima si traducono solo leggendole: niente si riscrive finché la persona non cambia qualcosa.
enum DeskSizes {
    /// Riquadri con regole loro, qualunque sia l'ordine in cui la pagina dichiara le misure: prima il Piccolo, poi il Grande.
    static let own: [String: (spans: [DeskSpan], start: DeskSpan)] = ["costanza": ([.tall, .full], .full), "sette": ([.full], .full)]
    /// La misura salvata, fra quelle di adesso. Una che non c'è più vale Grande se era larga almeno quanto lui, altrimenti Piccolo.
    static func now(_ saved: DeskSpan, _ w: DeskWidget) -> DeskSpan {
        w.spans.contains(saved) ? saved : saved.columns >= w.spans[w.spans.count - 1].columns ? w.spans[w.spans.count - 1] : w.spans[0]
    }
}

/// Un widget come lo dichiara la sua pagina: le misure in cui il contenuto sta bene, dalla più piccola. `start` è quella iniziale: senza, la prima.
struct DeskWidget: Equatable {
    let id: String
    let spans: [DeskSpan]
    let start: DeskSpan
    /// Sta nel catalogo: si vede solo se la persona lo aggiunge.
    var extra = false
    /// Chi ha già una disposizione senza questo riquadro lo trova dopo quest'altro, invece che in fondo.
    var after: String?
    /// Sta in cima alla pagina: chi ha già una disposizione senza questo riquadro lo trova dopo gli altri in cima, prima di tutto il resto.
    var top = false
    init(_ id: String, _ spans: DeskSpan..., start: DeskSpan? = nil) { self.init(id, spans, start) }
    init(top id: String, _ spans: DeskSpan..., start: DeskSpan? = nil) { self.init(id, spans, start); top = true }
    init(_ id: String, extra spans: [DeskSpan], start: DeskSpan? = nil) { self.init(id, spans, start); extra = true }
    private init(_ id: String, _ list: [DeskSpan], _ start: DeskSpan?) {
        // Con una misura sola la regola qui sopra non serve: «costanza» c'è anche in Mobilità, dove è unica.
        let own = list.count > 1 ? DeskSizes.own[id] : nil, spans = own?.spans ?? (list.isEmpty ? [.small] : list)
        self.id = id; self.spans = spans; self.start = own?.start ?? start ?? spans[0]
    }
}

/// Un widget al suo posto. `span` è il formato scelto; la cornice può essere più ampia, quando si allarga per non lasciare un buco.
struct DeskPlace: Equatable {
    let id: String
    let span: DeskSpan
    var x, y, w, h: Int
    func covers(_ cx: Int, _ cy: Int) -> Bool { cx >= x && cx < x + w && cy >= y && cy < y + h }
}

/// Un riquadro aperto sul posto: `height` è quanto serve al suo contenuto, in punti.
struct DeskOpened: Equatable { let id: String; let big: Bool; let height: Double }
struct DeskFrame: Equatable { var x, y, w, h: Double }
struct DeskMap: Equatable {
    var places: [DeskPlace]; var frames: [String: DeskFrame]; var height = 0.0
    /// Quanto è alta ogni riga della griglia, e lo spazio fra l'una e l'altra.
    var rows: [Double] = [], gap = 0.0
    /// Un'altezza in punti, contata in righe con i decimali.
    func line(_ y: Double) -> Double {
        var top = 0.0
        for (i, h) in rows.enumerated() { if y < top + h + gap { return Double(i) + (y - top) / (h + gap) }; top += h + gap }
        return Double(rows.count) + max(0, y - top) / 200
    }
}

struct DeskLayout: Codable, Equatable {
    var order: [String]
    var spans: [String: DeskSpan] = [:]
    var hidden: Set<String> = []
    /// Quelli del catalogo che la persona ha aggiunto. Facoltativo: le disposizioni salvate prima non lo hanno.
    var added: Set<String>?
    /// Formati scritti da una versione più nuova, che questa non conosce: si conservano.
    var later: [String: String]?

    init(order: [String], spans: [String: DeskSpan] = [:], hidden: Set<String> = [], added: Set<String>? = nil) { self.order = order; self.spans = spans; self.hidden = hidden; self.added = added }
    private enum Keys: String, CodingKey { case order, spans, hidden, added }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        order = try c.decode([String].self, forKey: .order)
        hidden = try c.decodeIfPresent(Set<String>.self, forKey: .hidden) ?? []
        added = try c.decodeIfPresent(Set<String>.self, forKey: .added)
        let all = try c.decodeIfPresent([String: String].self, forKey: .spans) ?? [:]
        spans = all.compactMapValues(DeskSpan.init(rawValue:))
        let other = all.filter { DeskSpan(rawValue: $0.value) == nil }
        later = other.isEmpty ? nil : other
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(order, forKey: .order); try c.encode(hidden.sorted(), forKey: .hidden); try c.encodeIfPresent(added?.sorted(), forKey: .added)
        try c.encode(spans.mapValues(\.rawValue).merging(later ?? [:]) { mine, _ in mine }, forKey: .spans)
    }

    static func initial(_ widgets: [DeskWidget]) -> DeskLayout { DeskLayout(order: widgets.map(\.id)) }

    /// Dalle preferenze. Un testo che non si legge torna alla disposizione iniziale; i doppioni cadono; un widget nuovo va in fondo;
    /// uno che questa versione non conosce resta scritto, così non perde il posto se torna.
    static func read(_ saved: Data?, _ widgets: [DeskWidget]) -> DeskLayout {
        guard let saved, let l = try? JSONDecoder().decode(DeskLayout.self, from: saved) else { return initial(widgets) }
        var out = DeskLayout(order: [], hidden: l.hidden, added: l.added), seen = Set<String>()
        for id in l.order + widgets.map(\.id) where !id.isEmpty && seen.insert(id).inserted { out.order.append(id) }
        // I riquadri in cima, uno dopo l'altro nell'ordine dichiarato: si mettono dopo quelli che ci sono già in testa.
        let top = widgets.filter(\.top).map(\.id), missing = top.filter { !l.order.contains($0) }
        if !missing.isEmpty { out.order.removeAll(where: missing.contains); out.order.insert(contentsOf: missing, at: out.order.prefix(while: top.contains).count) }
        // Dopo quelli in cima: chi segue uno di loro gli resta accanto.
        for w in widgets where !l.order.contains(w.id) { if let a = w.after { out.order.removeAll { $0 == w.id }; out.order.insert(w.id, at: out.order.firstIndex(of: a).map { $0 + 1 } ?? out.order.count) } }
        // Un formato che qui non c'è resta scritto: `span` usa quello iniziale, e l'altro dispositivo non lo perde.
        out.spans = l.spans; out.later = l.later
        out.raise(widgets)
        return out
    }
    /// «Genera» sta in cima senza una programmazione e terzo quando c'è. Cambiare una misura o l'ordine degli altri salva anche il suo posto:
    /// se i tre in cima sono in uno dei due ordini di partenza la persona non li ha spostati, e vale quello di adesso.
    private mutating func raise(_ widgets: [DeskWidget]) {
        let g = "genera", now = widgets.filter(\.top).map(\.id), rest = now.filter { $0 != g }
        guard now.contains(g), rest.count == 2 else { return }
        // «Seduta libera» segue la prossima seduta, e sul Mac è un nome sconosciuto: fra i tre in cima non conta, e resta dopo il suo.
        let mine = Set(widgets.map(\.id)), end = order.lastIndex(where: now.contains) ?? 0
        var led: [(id: String, after: String)] = [], last = ""
        for id in order.prefix(end) {
            let follows = widgets.first { $0.id == id }?.after == last
            if !last.isEmpty, follows || !mine.contains(id) { led.append((id: id, after: last)) }
            last = id
        }
        let aside = Set(led.map { $0.id }), head = Array(order.filter { mine.contains($0) && !aside.contains($0) }.prefix(3))
        guard head != now, head == [g] + rest || head == rest + [g] else { return }
        order = now + order.filter { !now.contains($0) && !aside.contains($0) }
        for l in led { order.insert(l.id, at: (order.firstIndex(of: l.after) ?? order.count - 1) + 1) }
    }
    /// Sull'altro dispositivo restano visibili solo riquadri che qui non ci sono: qui si vedono quelli di partenza, non una pagina vuota.
    func neverEmpty(_ widgets: [DeskWidget]) -> DeskLayout {
        guard shown(widgets).isEmpty, !widgets.isEmpty else { return self }
        let mine = Set(widgets.map(\.id))
        guard order.contains(where: { !mine.contains($0) && !hidden.contains($0) }) else { return self }
        var l = self; l.hidden.subtract(mine); return l
    }
    var data: Data? { let e = JSONEncoder(); e.outputFormatting = .sortedKeys; return try? e.encode(self) }

    func span(_ w: DeskWidget) -> DeskSpan { spans[w.id].map { DeskSizes.now($0, w) } ?? w.start }
    /// I widget che si vedono, nell'ordine. `widgets` sono quelli disponibili adesso.
    func shown(_ widgets: [DeskWidget]) -> [DeskWidget] {
        let known = Dictionary(widgets.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return order.compactMap { id in known[id].flatMap { away($0) ? nil : $0 } }
    }
    private func away(_ w: DeskWidget) -> Bool { hidden.contains(w.id) || (w.extra && added?.contains(w.id) != true) }
    func put(away widgets: [DeskWidget]) -> [DeskWidget] { widgets.filter(away) }

    // MARK: Modifiche

    mutating func resize(_ w: DeskWidget, _ s: DeskSpan) { if w.spans.contains(s) { spans[w.id] = s == w.start ? nil : s; later?[w.id] = nil } }
    mutating func hide(_ id: String) { if order.contains(id) { hidden.insert(id); added?.remove(id) } }
    /// Rimesso in fondo, dove lo si vede arrivare.
    mutating func add(_ id: String) {
        let was = hidden.remove(id) != nil
        guard was || added?.contains(id) != true else { return }
        added = (added ?? []).union([id]); order.removeAll { $0 == id }; order.append(id)
    }
    /// Alla posizione `index` fra quelli che si vedono, contata senza di lui. Nascosti e sconosciuti restano dove sono.
    mutating func move(_ id: String, to index: Int, _ widgets: [DeskWidget]) {
        guard shown(widgets).contains(where: { $0.id == id }) else { return }
        order.removeAll { $0 == id }
        let rest = shown(widgets).map(\.id), i = max(0, min(index, rest.count))
        if i < rest.count, let p = order.firstIndex(of: rest[i]) { order.insert(id, at: p) }
        else if let last = rest.last, let p = order.firstIndex(of: last) { order.insert(id, at: p + 1) }
        else { order.append(id) }
    }
    /// «Sposta prima» e «Sposta dopo». Falso se è già al bordo.
    @discardableResult mutating func step(_ id: String, _ by: Int, _ widgets: [DeskWidget]) -> Bool {
        let l = shown(widgets).map(\.id)
        guard let i = l.firstIndex(of: id), l.indices.contains(i + by) else { return false }
        move(id, to: i + by, widgets); return true
    }

    // MARK: Disposizione

    /// `most`: il massimo che vuole la pagina. La Panoramica di Allenamento ne ha due: ogni parte a metà larghezza.
    static func columns(_ width: CGFloat, most: Int = 4) -> Int { min(most, width >= 1800 ? 4 : width >= 900 ? 3 : width >= 580 ? 2 : 1) }

    func places(_ widgets: [DeskWidget], columns: Int) -> [DeskPlace] { Self.pack(shown(widgets).map { ($0.id, span($0)) }, columns: columns) }

    /// `low`: quelli alti che hanno poco da mostrare e stanno in una riga sola.
    /// Ognuno nel primo posto libero in cui sta, da sinistra e dall'alto. I buchi rimasti in mezzo li copre un vicino, allargandosi.
    static func pack(_ list: [(id: String, span: DeskSpan)], columns: Int, wider: [String: Int] = [:], low: Set<String> = []) -> [DeskPlace] {
        let n = max(1, columns)
        var out: [DeskPlace] = [], grid: [[Int?]] = []
        func free(_ x: Int, _ y: Int) -> Bool { y >= grid.count || grid[y][x] == nil }
        func take(_ i: Int) {
            let p = out[i]
            while grid.count < p.y + p.h { grid.append(Array(repeating: nil, count: n)) }
            for y in p.y..<p.y + p.h { for x in p.x..<p.x + p.w { grid[y][x] = i } }
        }
        for (id, s) in list {
            let w = min(n, s.columns + (wider[id] ?? 0)), h = low.contains(id) ? 1 : s.rows(n)
            var y = 0
            search: while true {
                for x in 0...(n - w) where (0..<h).allSatisfy({ dy in (0..<w).allSatisfy { free(x + $0, y + dy) } }) {
                    out.append(DeskPlace(id: id, span: s, x: x, y: y, w: w, h: h)); take(out.count - 1); break search
                }
                y += 1
            }
        }
        for y in 0..<max(0, grid.count - 1) { for x in 0..<n where grid[y][x] == nil {
            func grow(_ i: Int?, _ change: (inout DeskPlace) -> Void) -> Bool {
                guard let i else { return false }
                var p = out[i]; change(&p)
                for cy in p.y..<p.y + p.h { for cx in p.x..<p.x + p.w where !(free(cx, cy) || grid[cy][cx] == i) { return false } }
                guard p.y + p.h <= grid.count else { return false }
                out[i] = p; take(i); return true
            }
            if x > 0, grow(grid[y][x - 1], { $0.w += 1 }) { continue }
            if x < n - 1, grow(grid[y][x + 1], { $0.x -= 1; $0.w += 1 }) { continue }
            if y > 0, grow(grid[y - 1][x], { $0.h += 1 }) { continue }
            if grow(grid[y + 1][x], { $0.y -= 1; $0.h += 1 }) { continue }
            // Chiuso fra due alti sfalsati nessuno può allargarsi: il vicino prende una colonna in più e si ricomincia.
            if let i = grid[y][x > 0 ? x - 1 : x + 1], out[i].w < n, wider.values.reduce(0, +) < list.count * n {
                return pack(list, columns: n, wider: wider.merging([out[i].id: 1]) { $0 + $1 }, low: low)
            }
        } }
        // Nell'ultima riga il vuoto lo prende chi sta accanto, se può allargarsi per tutta la sua altezza.
        if let y = grid.indices.last { for x in 0..<n where grid[y][x] == nil {
            for i in [x > 0 ? grid[y][x - 1] : nil, x < n - 1 ? grid[y][x + 1] : nil].compactMap({ $0 }) {
                let p = out[i]
                guard (p.y..<p.y + p.h).allSatisfy({ grid[$0][x] == nil }) else { continue }
                out[i].x = min(p.x, x); out[i].w += 1; take(i); break
            }
        } }
        return out
    }

    // MARK: Un riquadro aperto

    /// La bacheca in punti. Con `open` un riquadro è aperto: `big` prende una riga intera e chi non sta sopra scende, nello stesso ordine e senza
    /// buchi; altrimenti cresce la sua ultima riga, e con lei i vicini. La disposizione non cambia: senza `open` tutto torna com'era.
    /// `high`: quanto è alto il contenuto di ognuno, se si sa già; senza, ogni riga è alta `row`.
    static func map(_ list: [(id: String, span: DeskSpan)], columns: Int, width: Double, row: Double, gap: Double, high: ((DeskPlace) -> Double?)? = nil, open: DeskOpened? = nil) -> DeskMap {
        let n = max(1, columns), one = (width - gap * Double(n - 1)) / Double(n)
        let fit = high.map { Self.fit(list, columns: n, row: row, gap: gap, high: $0) } ?? Fit(), closed = pack(list, columns: n, wider: fit.wider, low: fit.low)
        let rows = lines(closed, row: row, gap: gap, high: high)
        func frame(_ p: DeskPlace, _ rows: [Double]) -> DeskFrame {
            let top = rows[..<p.y].reduce(0) { $0 + $1 + gap }, tall = rows[p.y..<p.y + p.h].reduce(-gap) { $0 + $1 + gap }
            return DeskFrame(x: Double(p.x) * (one + gap), y: top, w: Double(p.w) * (one + gap) - gap, h: tall)
        }
        var out = DeskMap(places: closed, frames: Dictionary(closed.map { ($0.id, frame($0, rows)) }, uniquingKeysWith: { a, _ in a }), rows: rows, gap: gap)
        if let open, let p = closed.first(where: { $0.id == open.id }) {
            if open.big {
                // Il punto più basso in cui nessun vicino resta tagliato a metà.
                var cut = p.y
                while let up = closed.filter({ $0.id != p.id && $0.y < cut && $0.y + $0.h > cut }).map(\.y).min() { cut = up }
                let above = closed.filter { $0.id != p.id && $0.y + $0.h <= cut }, stay = Set(above.map(\.id))
                let below = pack(list.filter { $0.id != p.id && !stay.contains($0.id) }, columns: n, wider: fit.wider, low: fit.low)
                let top = rows[..<cut].reduce(0) { $0 + $1 + gap }, tall = max(open.height, high == nil ? row : 60), under = lines(below, row: row, gap: gap, high: high)
                out = DeskMap(places: above + [DeskPlace(id: p.id, span: p.span, x: 0, y: cut, w: n, h: 1)] + below, frames: [p.id: DeskFrame(x: 0, y: top, w: width, h: tall)], rows: rows, gap: gap)
                for a in above { out.frames[a.id] = frame(a, rows) }
                for b in below { var f = frame(b, under); f.y += top + tall + gap; out.frames[b.id] = f }
            } else {
                let last = p.y + p.h - 1, more = max(0, open.height - frame(p, rows).h)
                for q in closed { if q.y > last { out.frames[q.id]?.y += more } else if q.y + q.h > last { out.frames[q.id]?.h += more } }
            }
        }
        out.height = out.frames.values.map { $0.y + $0.h }.max() ?? 0
        return out
    }

    /// Come si incastrano i riquadri quando i dati sono pochi: chi sta in una riga sola, chi prende colonne in più.
    struct Fit: Equatable { var low = Set<String>(), wider: [String: Int] = [:] }
    /// Il vuoto dentro un riquadro oltre cui la bacheca cerca un incastro migliore.
    static let blank = 90.0
    /// Con pochi dati un riquadro basso accanto a uno alto resterebbe quasi vuoto (revisione del 28-12). Solo in quel caso si prova a mettere in una riga
    /// sola gli alti che hanno poco da dire, e a dare tutta la riga a un largo, così il vicino basso va altrove. Ordine e misure scelte non cambiano;
    /// con più dati ognuno torna al posto di prima.
    static func fit(_ list: [(id: String, span: DeskSpan)], columns n: Int, row: Double, gap: Double, high: @escaping (DeskPlace) -> Double?) -> Fit {
        guard n > 1 else { return Fit() }
        let start = pack(list, columns: n), own = Dictionary(start.compactMap { p in high(p).map { (p.id, $0) } }, uniquingKeysWith: { a, _ in a })
        // Un vuoto grande pesa più di tanti piccoli.
        func empty(_ places: [DeskPlace]) -> (most: Double, sum: Double) {
            func tall(_ p: DeskPlace) -> Double? { high(p) ?? own[p.id] }
            let rows = lines(places, row: row, gap: gap, high: tall)
            return places.reduce((0, 0)) { r, p in
                let e = max(0, rows[p.y..<p.y + p.h].reduce(-gap) { $0 + $1 + gap } - (tall(p) ?? .infinity))
                return (max(r.0, e), r.1 + e * e * Double(p.w))
            }
        }
        let first = empty(start)
        guard first.most > blank else { return Fit() }
        // Prima ciò che sposta meno: i bassi in una riga, uno alla volta o tutti insieme. Le colonne in più solo se resta ancora un vuoto grande.
        let low = list.filter { $0.span.rows(n) > 1 && (own[$0.id] ?? .infinity) <= row * 1.5 }.map(\.id)
        let wide = list.filter { $0.span.columns > 1 && $0.span.columns < n }.map { Fit(wider: [$0.id: n - $0.span.columns]) }
        func both(_ a: Fit, _ b: Fit) -> Fit { Fit(low: a.low.union(b.low), wider: a.wider.merging(b.wider) { x, _ in x }) }
        // Allargarne uno solo può non bastare: si provano anche a coppie.
        let pairs = wide.indices.flatMap { i in wide[(i + 1)...].map { both(wide[i], $0) } }
        var now = Fit(), least = first
        for moves in [low.map { Fit(low: [$0]) } + [Fit(low: Set(low))], wide + pairs] {
            while least.most > blank {
                let tried = moves.map { both(now, $0) }.filter { $0 != now }.map { ($0, empty(pack(list, columns: n, wider: $0.wider, low: $0.low))) }
                guard let best = tried.min(by: { $0.1.sum < $1.1.sum }), best.1.sum < least.sum * 0.8 else { break }
                (now, least) = best
            }
        }
        return now
    }

    /// Quanto è alta ogni riga: il più alto fra i riquadri che stanno in quella riga sola. A uno su più righe che non ci sta serve altro posto: lo danno
    /// le sue righe in parti uguali, così il vuoto non finisce tutto in un vicino (revisione del 28-12). Così nessuno si taglia e nessuno si sovrappone.
    static func lines(_ places: [DeskPlace], row: Double, gap: Double, high: ((DeskPlace) -> Double?)?) -> [Double] {
        let n = places.map { $0.y + $0.h }.max() ?? 0
        guard let high else { return Array(repeating: row, count: n) }
        var out = Array(repeating: 0.0, count: n)
        for p in places where p.h == 1 { out[p.y] = max(out[p.y], high(p) ?? row) }
        for p in places.filter({ $0.h > 1 }).sorted(by: { $0.y + $0.h < $1.y + $1.h }) {
            let has = out[p.y..<p.y + p.h].reduce(-gap) { $0 + $1 + gap }
            let more = max(0, (high(p) ?? Double(p.h) * (row + gap) - gap) - has)
            // Con un altro alto sfalsato di una riga dividere darebbe più del necessario: lì cresce solo l'ultima.
            let alone = places.allSatisfy { $0.h == 1 || $0.y >= p.y + p.h || $0.y + $0.h <= p.y || ($0.y == p.y && $0.h == p.h) }
            for y in (alone ? p.y : p.y + p.h - 1)..<p.y + p.h { out[y] += alone ? more / Double(p.h) : more }
        }
        return out
    }

    /// Dove cade un widget trascinato: `x` e `y` in celle, con i decimali. `places` è la disposizione di quando lo si è afferrato.
    static func target(_ id: String, x: Double, y: Double, _ places: [DeskPlace]) -> Int {
        let rest = places.filter { $0.id != id }
        guard let over = places.first(where: { x >= Double($0.x) && x < Double($0.x + $0.w) && y >= Double($0.y) && y < Double($0.y + $0.h) }) else {
            // Fuori da ogni widget: dopo tutti quelli che nella lettura vengono prima di quel punto.
            return rest.filter { Double($0.y + $0.h) <= y || (Double($0.y) <= y && Double($0.x) + Double($0.w) / 2 < x) }.count
        }
        guard over.id != id, let i = rest.firstIndex(of: over) else { return places.firstIndex { $0.id == id } ?? rest.count }
        // Sopra un altro ne prende il posto: chi arriva da prima gli passa dopo, chi arriva da dopo gli passa davanti.
        let from = places.firstIndex { $0.id == id } ?? 0
        return from <= i ? i + 1 : i
    }
}

// MARK: - La stessa disposizione su più dispositivi

/// Quello che viaggia. `prev` è la versione da cui parte: vuoto, se il dispositivo non ne aveva ancora vista una.
struct DeskSharedLayout: Codable, Equatable {
    var id: String
    var prev: String?
    var layout: String

    static func read(_ text: String?) -> DeskSharedLayout? { text.flatMap { try? JSONDecoder().decode(DeskSharedLayout.self, from: Data($0.utf8)) } }
    var text: String? { (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } }
}

/// Che cosa fare di una pagina. Logica pura, senza archivio né schermate.
enum DeskSharedStep: Equatable {
    case nothing, agree, forget, take, ask
    case send(prev: String?)

    /// - Parameters:
    ///   - local: la disposizione di questo dispositivo; vuota, se la persona non l'ha mai toccata.
    ///   - base: l'ultima versione condivisa su cui questo dispositivo era d'accordo.
    ///   - ready: da quando il collegamento c'è, uno scambio è riuscito. Prima non si sa se gli altri ne hanno già una.
    ///   - rejoined: l'interruttore è stato riacceso; se le due sono diverse si chiede, anche se qui non è stato toccato niente.
    ///   - same: le due disposizioni si vedono uguali.
    static func of(local: String?, shared: DeskSharedLayout?, base: DeskSharedLayout?, ready: Bool, rejoined: Bool = false, same: (String?, String) -> Bool = { $0 == $1 }) -> DeskSharedStep {
        guard let shared else { return base != nil ? .forget : local != nil && ready ? .send(prev: nil) : .nothing }
        if same(local, shared.layout) { return shared == base ? .nothing : .agree }
        if rejoined { return .ask }
        guard let base else { return local == nil ? .take : .ask }
        let touched = !same(local, base.layout)
        if shared.id == base.id { return touched ? .send(prev: shared.id) : .nothing }
        // Due dispositivi sono partiti ognuno dalla sua, senza vedere quella dell'altro: non si sceglie in silenzio.
        if shared.prev == nil, local != nil { return .ask }
        return touched ? .send(prev: shared.id) : .take
    }
}
