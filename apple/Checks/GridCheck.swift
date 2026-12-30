import Foundation
// Prova della griglia da sola, senza app: scripts/prova-griglia.sh
@main struct GridCheck {
    nonisolated(unsafe) static var no = 0
    static func check(_ s: String, _ ok: Bool) { print(ok ? "OK " : "NO ", s); if !ok { no += 1 } }
    /// Che cosa fa un dispositivo con la disposizione arrivata dall'altro.
    static func shared() {
        func s(_ id: String, _ prev: String?, _ l: String) -> DeskSharedLayout { DeskSharedLayout(id: id, prev: prev, layout: l) }
        let one = s("1", nil, "A"), two = s("2", "1", "B")
        check("mai toccata e niente dagli altri: niente", DeskSharedStep.of(local: nil, shared: nil, base: nil, ready: true) == .nothing)
        check("prima di uno scambio riuscito non si manda", DeskSharedStep.of(local: "A", shared: nil, base: nil, ready: false) == .nothing)
        check("dopo, si manda", DeskSharedStep.of(local: "A", shared: nil, base: nil, ready: true) == .send(prev: nil))
        check("qui mai toccata: si prende", DeskSharedStep.of(local: nil, shared: one, base: nil, ready: true) == .take)
        check("prima volta, tutte e due personalizzate: si chiede", DeskSharedStep.of(local: "B", shared: one, base: nil, ready: true) == .ask)
        check("uguali: niente domande", DeskSharedStep.of(local: "A", shared: one, base: nil, ready: true) == .agree)
        check("cambiata di là: si prende", DeskSharedStep.of(local: "A", shared: two, base: one, ready: true) == .take)
        check("cambiata qui: si manda", DeskSharedStep.of(local: "C", shared: one, base: one, ready: true) == .send(prev: "1"))
        check("cambiata anche qui, dopo: vale l'ultima", DeskSharedStep.of(local: "C", shared: two, base: one, ready: true) == .send(prev: "2"))
        check("partite insieme senza vedersi: si chiede", DeskSharedStep.of(local: "A", shared: s("9", nil, "B"), base: one, ready: true) == .ask)
        check("riacceso e diverse: si chiede anche se qui non è stata toccata", DeskSharedStep.of(local: nil, shared: one, base: nil, ready: true, rejoined: true) == .ask)
        check("riacceso e uguali: niente domande", DeskSharedStep.of(local: "A", shared: one, base: nil, ready: true, rejoined: true) == .agree)
        check("cancellata ovunque: si dimentica", DeskSharedStep.of(local: "A", shared: nil, base: one, ready: true) == .forget)
    }
    /// Ogni misura salvata prima vale una di quelle di adesso, senza riscrivere niente. A sinistra ciò che era salvato, a destra ciò che si vede.
    static func sizes() {
        let all = DeskSpan.allCases
        func now(_ w: DeskWidget) -> [DeskSpan] { all.map { DeskLayout(order: [w.id], spans: [w.id: $0]).span(w) } }
        // small, tall, high, wide, large, big, full
        let table: [(String, DeskWidget, DeskSpan, [DeskSpan])] = [
            ("oggi, pasti, adesso, kcal, muscoli, misure, agenda, scrivi", DeskWidget("oggi", .tall, .large), .tall, [.tall, .tall, .tall, .large, .large, .large, .large]),
            ("acqua, peso, digiuno, documenti, medita, rileggi", DeskWidget("digiuno", .small, .wide), .small, [.small, .small, .small, .wide, .wide, .wide, .wide]),
            ("Oggi: settimana", DeskWidget("settimana", .tall, .wide, start: .wide), .wide, [.tall, .tall, .tall, .wide, .wide, .wide, .wide]),
            ("Panoramica: settimana", DeskWidget("settimana", .small, .full, start: .full), .full, [.small, .small, .small, .small, .small, .small, .full]),
            ("seduta, esercizi", DeskWidget("seduta", .tall, .large, start: .large), .large, [.tall, .tall, .tall, .large, .large, .large, .large]),
            ("esami", DeskWidget("esami", .small, .wide, start: .wide), .wide, [.small, .small, .small, .wide, .wide, .wide, .wide]),
            ("una misura sola", DeskWidget("tempo", .wide), .wide, Array(repeating: .wide, count: 7)),
        ]
        for (name, w, start, want) in table { check("misure vecchie, \(name)", DeskLayout.initial([w]).span(w) == start && now(w) == want) }
        // Nutrizione dichiara come prima: le regole di questi due stanno in `DeskSizes`.
        for w in [DeskWidget("costanza", .full, .tall), DeskWidget("costanza", .tall, .full)] { check("costanza: Piccolo un mese, Grande tre, parte Grande", w.spans == [.tall, .full] && w.start == .full && now(w)[1] == .tall && now(w)[6] == .full) }
        check("sette: una misura, a riga intera", DeskWidget("sette", .full, .wide).spans == [.full])
        check("costanza della Mobilità: una misura", DeskWidget("costanza", .small).spans == [.small])
        // Leggere non cambia ciò che è scritto; cambiando altro, le misure vecchie viaggiano ancora coi loro nomi.
        let w = [DeskWidget("seduta", .tall, .large, start: .large), DeskWidget("tempo", .wide)]
        let old = #"{"added":["domani"],"hidden":["tempo"],"order":["domani","tempo","seduta"],"spans":{"domani":"enorme","seduta":"full","tempo":"large"}}"#
        var l = DeskLayout.read(Data(old.utf8), w); check("letta e riscritta, identica", String(decoding: l.data!, as: UTF8.self) == old)
        l.move("seduta", to: 0, w); let sent = String(decoding: l.data!, as: UTF8.self)
        check("spostando, le misure scritte restano", [#""domani":"enorme""#, #""seduta":"full""#, #""tempo":"large""#].allSatisfy(sent.contains))
        l.resize(w[0], .tall); check("scegliendo Piccolo si scrive un nome che c'era già", String(decoding: l.data!, as: UTF8.self).contains(#""seduta":"tall""#))
        l.resize(w[0], .large); check("tornando all'inizio non resta traccia", l.spans["seduta"] == nil)
    }
    /// Righe alte quanto il contenuto. Il bianco è l'altezza del riquadro meno quella del suo contenuto.
    static func heights() {
        let list: [(id: String, span: DeskSpan)] = [("a", .small), ("b", .small), ("c", .tall), ("d", .wide)]
        let own: [String: Double] = ["a": 120, "b": 150, "c": 400, "d": 90]
        let m = DeskLayout.map(list, columns: 3, width: 1000, row: 186, gap: 14, high: { own[$0.id] })
        check("la riga è alta quanto il più alto, più la sua parte per chi ne occupa due", m.frames["a"]!.h == 223 && m.frames["b"]!.h == 223)
        check("chi sta su due righe ci sta tutto, l'eccesso va in parti uguali", m.frames["c"]!.h == 400 && m.rows == [223, 163])
        check("niente bianco sotto chi comanda la riga", m.height == 400)
        let one = DeskLayout.map(list, columns: 1, width: 400, row: 186, gap: 14, high: { own[$0.id] })
        check("su una colonna nessun bianco", own.allSatisfy { one.frames[$0.key]!.h == $0.value } && one.height == 120 + 150 + 400 + 90 + 14 * 3)
        // Con pochi dati nessun riquadro resta quasi vuoto accanto a uno pieno (revisione del 28-12).
        func blank(_ l: [(id: String, span: DeskSpan)], _ own: [String: Double]) -> Double {
            let m = DeskLayout.map(l, columns: 3, width: 1000, row: 186, gap: 14, high: { own[$0.id] }); return m.places.map { m.frames[$0.id]!.h - own[$0.id]! }.max() ?? 0
        }
        let health: [(id: String, span: DeskSpan)] = [("misure", .tall), ("agenda", .tall), ("note", .small), ("documenti", .small), ("esami", .wide)]
        check("Salute senza dati: l'agenda sta in una riga", blank(health, ["misure": 320, "agenda": 130, "note": 90, "documenti": 120, "esami": 120]) <= DeskLayout.blank)
        let big: [(id: String, span: DeskSpan)] = [("misure", .large), ("agenda", .large), ("note", .small), ("documenti", .wide), ("esami", .wide)]
        check("Salute in Grande: le note non restano accanto a un riquadro alto", blank(big, ["misure": 380, "agenda": 370, "note": 110, "documenti": 150, "esami": 120]) <= DeskLayout.blank)
        let lift: [(id: String, span: DeskSpan)] = [("genera", .full), ("seduta", .large), ("programma", .tall), ("muscoli", .tall), ("esercizi", .large), ("settimana", .small), ("palestra", .small)]
        let none = ["genera": 150.0, "seduta": 180, "programma": 130, "muscoli": 376, "esercizi": 140, "settimana": 110, "palestra": 180]
        let empty = DeskLayout.map(lift, columns: 3, width: 1000, row: 186, gap: 14, high: { none[$0.id] })
        check("Pesistica senza dati: «I tuoi esercizi» non resta vuoto", empty.frames["esercizi"]!.h - 140 <= 30)
        let full = ["genera": 150.0, "seduta": 380, "programma": 370, "muscoli": 376, "esercizi": 386, "settimana": 186, "palestra": 186]
        check("con i dati il posto non cambia", DeskLayout.map(lift, columns: 3, width: 1000, row: 186, gap: 14, high: { full[$0.id] }).places == DeskLayout.pack(lift, columns: 3))
        check("senza altezze la griglia è quella di prima", DeskLayout.map(list, columns: 3, width: 1000, row: 186, gap: 14).rows == [186, 186])
        // I punti diventano righe con le altezze vere: il centro di un riquadro cade su quel riquadro.
        var lost = 0, over = 0, cut = 0, tried = 0, idle = 0
        for n in 1...4 { for count in 1...5 { for code in 0..<Int(pow(5.0, Double(count))) {
            var c = code; let list = (0..<count).map { i -> (id: String, span: DeskSpan) in defer { c /= 5 }; return ("w\(i)", DeskSpan.allCases[c % 5]) }
            // Altezze diverse per ognuno, sempre le stesse a ogni giro.
            func tall(_ p: DeskPlace) -> Double { let n = Int(p.id.utf8.last!) * 97 + code * 31; return Double(70 + n % 520) }
            for open in [nil, DeskOpened(id: "w0", big: true, height: 640), DeskOpened(id: "w0", big: false, height: 640)] {
                let m = DeskLayout.map(list, columns: n, width: 1000, row: 186, gap: 14, high: { tall($0) }, open: open), f = Array(m.frames.values); tried += 1
                for (i, a) in f.enumerated() { for b in f.dropFirst(i + 1) where a.x < b.x + b.w - 0.01 && b.x < a.x + a.w - 0.01 && a.y < b.y + b.h + 13.9 && b.y < a.y + a.h + 13.9 { over += 1 } }
                for p in m.places where p.id != open?.id && m.frames[p.id]!.h < tall(p) - 0.01 { cut += 1 }
                guard open == nil else { continue }
                for p in m.places { let r = m.frames[p.id]!, x = (r.x + r.w / 2) / ((1000 + 14) / Double(n)), y = m.line(r.y + r.h / 2); if !(x >= Double(p.x) && x < Double(p.x + p.w) && y >= Double(p.y) && y < Double(p.y + p.h)) { lost += 1 } }
                // In ogni riga alta più di zero passa almeno un riquadro senza bianco: nessuna riga è più alta del necessario.
                for (y, h) in m.rows.enumerated() where h > 0.01 && !m.places.contains(where: { $0.y <= y && $0.y + $0.h > y && abs(m.frames[$0.id]!.h - tall($0)) < 0.01 }) { idle += 1 }
            }
        } } }
        check("\(tried) griglie ad altezze vere: nessuna sovrapposizione", over == 0)
        check("nessun contenuto tagliato", cut == 0)
        check("il centro di ogni riquadro cade sul riquadro", lost == 0)
        check("nessuna riga più alta del necessario", idle == 0)
        check("la Panoramica ha due colonne al massimo", DeskLayout.columns(2400, most: 2) == 2 && DeskLayout.columns(500, most: 2) == 1 && DeskLayout.columns(1000) == 3)
    }
    /// «Seduta libera» sta dopo la prossima seduta, anche per chi ha già una disposizione, e «Genera» continua a salire e scendere.
    static func free() {
        let mac = [DeskWidget(top: "seduta", .tall), DeskWidget(top: "programma", .tall), DeskWidget(top: "genera", .full), DeskWidget("muscoli", .tall), DeskWidget("palestra", .small)]
        var w = DeskWidget("libera"); w.after = "seduta"
        let phone: [DeskWidget] = [mac[0], w] + Array(mac.dropFirst())
        func first(_ l: [DeskWidget]) -> [DeskWidget] { l.filter { $0.id == "genera" } + l.filter { $0.id != "genera" } }
        func read(_ order: [String], _ l: [DeskWidget], hidden: [String] = []) -> DeskLayout { DeskLayout.read(DeskLayout(order: order, hidden: Set(hidden)).data, l) }
        func seen(_ l: DeskLayout) -> [String] { l.shown(phone).map(\.id) }
        let old = ["palestra", "seduta", "programma", "muscoli", "genera"]
        check("ordine della persona: «Seduta libera» compare dopo la seduta", seen(read(old, phone)) == ["palestra", "seduta", "libera", "programma", "muscoli", "genera"])
        check("gli altri restano nel loro ordine", seen(read(old, phone)).filter { $0 != "libera" } == old)
        check("con la seduta nascosta compare lo stesso", seen(read(old, phone, hidden: ["seduta"])) == ["palestra", "libera", "programma", "muscoli", "genera"])
        check("disposizione di prima di «Genera»", seen(read(["seduta", "muscoli", "palestra"], phone)) == ["seduta", "libera", "programma", "genera", "muscoli", "palestra"])
        let saved = read(["seduta", "programma", "genera", "muscoli", "palestra"], phone)
        check("salvata: seduta, libera, programma, genera", seen(saved).prefix(4) == ["seduta", "libera", "programma", "genera"])
        let none = DeskLayout.read(saved.data, first(phone))
        check("senza scheda «Genera» sale, e la seduta libera resta con la seduta", seen(none).prefix(4) == ["genera", "seduta", "libera", "programma"])
        check("con una scheda torna com'era", DeskLayout.read(none.data, phone) == saved)
        // Il Mac non la conosce: riscrivendo la disposizione non la sposta.
        check("passata dal Mac non perde il posto", seen(DeskLayout.read(DeskLayout.read(DeskLayout.read(saved.data, first(mac)).data, mac).data, phone)) == seen(saved))
        var moved = saved; moved.move("libera", to: 5, phone)
        check("spostata dalla persona resta lì", seen(DeskLayout.read(moved.data, phone)).last == "libera")
        var gone = saved; gone.hide("libera")
        check("nascosta resta nascosta, e si può rimettere", !seen(DeskLayout.read(gone.data, phone)).contains("libera") && DeskLayout.read(gone.data, phone).put(away: phone).map(\.id) == ["libera"])
    }
    static func main() {
        sizes(); heights(); free()
        let w = [DeskWidget("a", .wide, .full), DeskWidget("b", .small, .tall), DeskWidget("c", .small), DeskWidget("d", .small), DeskWidget("e", .small, .wide)]
        func pos(_ l: DeskLayout, _ n: Int) -> [String] { l.places(w, columns: n).map { "\($0.id)\($0.x)\($0.y)\($0.w)\($0.h)" } }
        let start = DeskLayout.initial(w)
        check("tre colonne", pos(start, 3) == ["a0021", "b2011", "c0111", "d1111", "e2111"])
        check("due colonne, stesso ordine", pos(start, 2) == ["a0021", "b0111", "c1111", "d0211", "e1211"])
        check("una colonna", pos(start, 1) == ["a0011", "b0111", "c0211", "d0311", "e0411"])
        var l = start; l.resize(w[1], .tall); check("un widget alto, gli altri si compattano", pos(l, 3) == ["a0021", "b2012", "c0111", "d1111", "e0231"])
        check("una riga intera in una finestra stretta prende due righe", DeskLayout.pack([("r", .full), ("s", .small)], columns: 2).map(\.h) == [2, 1])
        l = start; l.resize(w[1], .full); check("un formato non dichiarato non si applica", l == start)
        l.resize(w[0], .full); l.resize(w[0], .wide); check("tornando al formato iniziale non resta traccia", l == start)
        l = start; l.move("e", to: 0, w); check("spostare in cima", l.order == ["e", "a", "b", "c", "d"])
        l.move("e", to: 99, w); check("spostare in fondo", l.order == ["a", "b", "c", "d", "e"])
        check("al bordo non si va oltre", !l.step("a", -1, w) && !l.step("e", 1, w) && l == start)
        check("sposta dopo", l.step("a", 1, w) && l.order.prefix(2) == ["b", "a"])
        l = start; l.hide("b"); check("nascosto: non si vede e non lascia buchi", !l.shown(w).contains { $0.id == "b" } && l.put(away: w).map(\.id) == ["b"])
        l.move("d", to: 1, w); check("spostando, il nascosto resta al suo posto", l.order == ["a", "b", "d", "c", "e"])
        l.add("b"); check("rimesso, va in fondo", l.order.last == "b" && l.hidden.isEmpty)
        for x in w { l.hide(x.id) }; check("tutti nascosti", l.places(w, columns: 3).isEmpty && l.put(away: w).count == 5)
        l = start; l.hide("c"); l.resize(w[4], .wide); l.move("e", to: 0, w); check("salvato e riletto uguale", DeskLayout.read(l.data, w) == l)
        check("salvataggio rovinato: disposizione iniziale", DeskLayout.read(Data("{\"order\":3".utf8), w) == start && DeskLayout.read(Data(), w) == start && DeskLayout.read(nil, w) == start)
        // Prima tornava tutto all'inizio. Adesso il resto della disposizione resta, e il formato nuovo si conserva per chi lo conosce.
        let future = DeskLayout.read(Data("{\"order\":[\"b\"],\"spans\":{\"b\":\"huge\"},\"hidden\":[\"c\"]}".utf8), w)
        check("un formato di una versione più nuova: si usa quello iniziale e si conserva", future.order.first == "b" && future.hidden == ["c"] && future.span(w.first { $0.id == "b" }!) == w.first { $0.id == "b" }!.spans[0] && String(decoding: future.data!, as: UTF8.self).contains("huge"))
        let elsewhere = DeskLayout(order: ["a", "b", "c", "d", "e", "altrove"], hidden: ["a", "b", "c", "d", "e"])
        check("restano visibili solo riquadri che qui non ci sono: niente pagina vuota", elsewhere.neverEmpty(w).shown(w).count == w.count && elsewhere.neverEmpty(w).order.contains("altrove"))
        var none = elsewhere; none.hidden.insert("altrove"); check("li ha tolti tutti la persona: restano tolti", none.neverEmpty(w).shown(w).isEmpty)
        shared()
        check("doppioni tolti", DeskLayout.read(Data("{\"order\":[\"b\",\"b\",\"\",\"a\"],\"spans\":{},\"hidden\":[]}".utf8), w).order == ["b", "a", "c", "d", "e"])
        let more = w + [DeskWidget("nuovo", .small)]; check("un widget nuovo compare in fondo", DeskLayout.read(l.data, more).shown(more).last?.id == "nuovo")
        // Un riquadro nuovo può dire dopo chi va; la disposizione salvata non si riscrive finché non la si cambia.
        var late = DeskWidget("nuovo", .small); late.after = "b"
        check("un widget nuovo compare dopo quello che nomina", { let o = DeskLayout.read(Data("{\"order\":[\"c\",\"b\",\"a\"],\"spans\":{},\"hidden\":[\"b\"]}".utf8), w + [late]).order; return Array(o.prefix(4)) == ["c", "b", "nuovo", "a"] }())
        check("se è già nella disposizione resta dov'è", DeskLayout.read(Data("{\"order\":[\"nuovo\",\"a\",\"b\"],\"spans\":{},\"hidden\":[]}".utf8), w + [late]).order.first == "nuovo")
        let less = Array(w.dropFirst()); check("uno non disponibile tiene il posto", { var k = DeskLayout.read(l.data, less); k.move("b", to: 0, less); return k.order.contains("a") && k.places(less, columns: 3).allSatisfy { $0.id != "a" } }())
        check("un formato tolto torna a quello iniziale", { var k = start; k.spans["b"] = .tall; let n = [DeskWidget("b", .small)]; return DeskLayout.read(k.data, n).span(n[0]) == .small }())
        let p = start.places(w, columns: 3)
        check("trascinare su un altro ne prende il posto", DeskLayout.target("a", x: 0.5, y: 1.5, p) == 2 && DeskLayout.target("e", x: 0.5, y: 0.5, p) == 0)
        check("trascinare sul proprio posto non muove", DeskLayout.target("c", x: 0.5, y: 1.5, p) == 2)
        check("trascinare sotto a tutto va in fondo", DeskLayout.target("a", x: 0.5, y: 5, p) == 4)
        check("l'ultima riga si riempie", DeskLayout.pack([("a", .small), ("b", .small), ("c", .small)], columns: 2).map(\.w) == [1, 1, 2])
        check("una riga intera è intera anche con quattro colonne", DeskLayout.pack([("r", .full)], columns: 4).map(\.w) == [4])
        check("la larghezza non cambia ciò che è salvato", { let k = start; _ = k.places(w, columns: 2); _ = k.places(w, columns: 4); return k == start }())
        // Tutte le combinazioni fino a sei widget: niente sovrapposizioni, niente fuori dai bordi, nessun buco sopra l'ultima riga.
        var holes = 0, bad = 0, tried = 0, stretched = 0
        for n in 1...4 { for count in 1...6 { for code in 0..<Int(pow(5.0, Double(count))) {
            var c = code; let list = (0..<count).map { i -> (id: String, span: DeskSpan) in defer { c /= 5 }; return ("w\(i)", DeskSpan.allCases[c % 5]) }
            let out = DeskLayout.pack(list, columns: n), rows = out.map { $0.y + $0.h }.max() ?? 0; tried += 1
            if out.map(\.id) != list.map(\.id) { bad += 1 }
            for y in 0..<rows { for x in 0..<n { let k = out.filter { $0.covers(x, y) }.count; if k > 1 { bad += 1 }; if k == 0, y < rows - 1 { holes += 1 } } }
            if out.contains(where: { $0.x < 0 || $0.x + $0.w > n }) { bad += 1 }
            if out.contains(where: { $0.w > min(n, $0.span.columns) || $0.h > $0.span.rows(n) }) { stretched += 1 }
        } } }
        check("\(tried) disposizioni: nessuna sovrapposizione", bad == 0)
        check("\(tried) disposizioni: nessun buco in mezzo (rimasti \(holes), allargati in \(stretched))", holes == 0)
        // Un riquadro aperto: ogni disposizione fino a cinque, ognuno aperto nei due modi.
        var over = 0, out = 0, lost = 0, moved = 0, loose = 0, opened = 0
        for n in 1...4 { for count in 1...5 { for code in 0..<Int(pow(5.0, Double(count))) {
            var c = code; let list = (0..<count).map { i -> (id: String, span: DeskSpan) in defer { c /= 5 }; return ("w\(i)", DeskSpan.allCases[c % 5]) }
            let still = DeskLayout.map(list, columns: n, width: 1000, row: 186, gap: 14)
            for who in list { for (big, tall) in [(true, 90.0), (true, 640), (false, 90), (false, 640)] {
                opened += 1
                let m = DeskLayout.map(list, columns: n, width: 1000, row: 186, gap: 14, open: DeskOpened(id: who.id, big: big, height: tall)), f = Array(m.frames.values), me = m.frames[who.id]!
                if m.frames.count != count || Set(m.places.map(\.id)).count != count { lost += 1 }
                for (i, a) in f.enumerated() {
                    if a.x < -0.01 || a.x + a.w > 1000.01 || a.y < -0.01 || a.y + a.h > m.height + 0.01 { out += 1 }
                    for b in f.dropFirst(i + 1) where a.x < b.x + b.w - 0.01 && b.x < a.x + a.w - 0.01 && a.y < b.y + b.h + 13.9 && b.y < a.y + a.h + 13.9 { over += 1 }
                }
                if me.h < tall - 0.01 || (big && me.w < 999.9) { lost += 1 }
                // Chi sta sopra non si muove.
                for (id, a) in still.frames where id != who.id && a.y + a.h < me.y && m.frames[id]!.y + m.frames[id]!.h < me.y && m.frames[id] != a { moved += 1 }
                // Aperto in piccolo e già abbastanza alto: non cambia niente.
                if !big, tall < still.frames[who.id]!.h, m != still { loose += 1 }
            } }
        } } }
        check("\(opened) aperture: nessuna sovrapposizione", over == 0)
        check("nessun riquadro fuori dalla pagina, nessuno sparisce", out == 0 && lost == 0)
        check("chi sta sopra resta fermo", moved == 0)
        check("se il modulo ci sta, i vicini non cambiano", loose == 0)
        print(no == 0 ? "FINE: tutto bene" : "FINE: \(no) no"); exit(no == 0 ? 0 : 1)
    }
}
