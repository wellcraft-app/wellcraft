#if DEBUG && os(iOS)
import SwiftUI

/// Solo nelle prove, con dati inventati: `--demo --prova-ordine <file> --mac-lento 6`. Trascina le miniature chiamando gli stessi passi del
/// riconoscitore e rilegge l'ordine dal nucleo; poi apre e chiude la vista concentrata e la domanda di «Scarta», e salva accanto al file i fotogrammi
/// delle due dissolvenze. Il tocco breve, la pressione vera e la vibrazione restano da provare a mano.
@MainActor enum TASessionCheck {
    /// La prova chiede alla seduta aperta di aprire o chiudere qualcosa: «concentrata», «scarta», «menu».
    nonisolated static let ask = Notification.Name("wc.prova.seduta")
    static func start() {
        // `--apri concentrata|scarta|menu`: per filmare. Apre dopo cinque secondi, chiude dopo altri tre.
        if let what = CraftLaunch.value("--apri") { Task { @MainActor in await wait(5); send(what); await wait(3); send(what) } }
        guard let file = CraftLaunch.value("--prova-ordine"), CraftLaunch.args.contains("--demo") else { return }
        Task { @MainActor in
            var out: [String] = [], bad = 0
            @MainActor func check(_ what: String, _ ok: Bool, _ how: String = "") { if !ok { bad += 1 }; out.append("\(ok ? "OK" : "NO")  \(what)\(ok || how.isEmpty ? "" : "  \(how)")") }
            await wait(5)
            order(check)
            await drags(check)
            steps(check)
            await fades(check, file)
            if let id = active()["id"].int { core.perform("training.workout.discard", ["id": id]) }
            TrainingRuntime.shared.skipRest()
            out.append("FINE: \(out.filter { $0.hasPrefix("OK") }.count) riusciti, \(bad) no")
            try? out.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
        }
    }
    private typealias Check = @MainActor (String, Bool, String) -> Void
    private static var core: CoreStore { .shared }
    private static func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    private static func send(_ what: String) { NotificationCenter.default.post(name: ask, object: what) }
    private static func active() -> J { core.get("training.workout.active") }
    private static func now() -> [Int] { active()["exercises"].array.compactMap { $0["exercise_id"].int } }

    // MARK: L'ordine calcolato

    private static func order(_ check: Check) {
        let list: [TAOrder.Item] = [(1, nil), (2, "A"), (3, "A"), (4, nil)]
        let f = (0..<4).map { CGRect(x: CGFloat($0) * 76, y: 0, width: 72, height: 62) }
        func at(_ id: Int, _ dx: CGFloat) -> [Int] { TAThumbOrder.order(list, id, frames: f, by: dx) }
        check("calcolo: fermo non cambia", at(1, 0) == [1, 2, 3, 4], "\(at(1, 0))")
        check("calcolo: poco movimento non cambia", at(1, 60) == [1, 2, 3, 4], "\(at(1, 60))")
        check("calcolo: la superserie si scavalca intera", at(1, 90) == [2, 3, 1, 4], "\(at(1, 90))")
        check("calcolo: e intera anche all'indietro", at(4, -120) == [1, 4, 2, 3], "\(at(4, -120))")
        check("calcolo: dal secondo della coppia si sposta la coppia", at(3, 50) == [1, 4, 2, 3] && at(3, -50) == [2, 3, 1, 4], "\(at(3, 50)) \(at(3, -50))")
        let end = TAThumbOrder.room(list, 2, frames: f)
        check("calcolo: anche un blocco largo arriva in fondo e in cima", at(2, end.upperBound) == [1, 4, 2, 3] && at(2, end.lowerBound) == [2, 3, 1, 4], "\(end)")
    }

    // MARK: Il trascinamento sulla seduta aperta

    private static func drags(_ check: Check) async {
        if let id = active()["id"].int { core.perform("training.workout.discard", ["id": id]) }
        guard let day = core.get("training.next")["day"]["id"].int, let w = core.perform("training.workout.start", ["program_day_id": day])?["id"].int else { return check("seduta: si avvia", false, "") }
        let used = Set(now()), more = core.get("training.exercises.list").array.compactMap { $0["id"].int }.filter { !used.contains($0) }
        core.perform("training.workout.add_exercises", ["workout_id": w, "exercise_ids": Array(more.prefix(max(0, 9 - used.count))), "sets": 2])
        core.perform("training.workout.superset", ["workout_id": w, "exercise_ids": Array(now().prefix(2))])
        MacNavigator.shared.show(.trainWorkout); await wait(3)
        let a = now()
        guard let p = probe(), a.count >= 9 else { return check("seduta: ci sono le miniature e nove esercizi", false, "\(a.count)") }
        let together = active()["exercises"].array.prefix(2).allSatisfy { !$0["superset"].str.isEmpty }
        check("seduta: i primi due sono in superserie", together, "")

        // Il terzo davanti alla superserie, a metà gesto non si scrive niente.
        var rev = core.revision
        let page = shownPage(a.count)
        check("trascino: si solleva", await pull(p, a[2], by: -170), "")
        check("trascino: finché il dito è giù non si scrive", core.revision == rev && now() == a, "")
        p.release(true); await wait(1)
        var want = [a[2], a[0], a[1]] + a.dropFirst(3)
        check("trascino: riletto dal nucleo, davanti alla superserie intera", now() == want, "\(now()) invece di \(want)")
        check("trascino: una scrittura sola", core.revision == rev + 1, "\(core.revision - rev)")
        check("trascino: le miniature sono ferme al loro posto", still(p, want), "")
        let after = shownPage(a.count) ?? -1, before = page ?? -1
        let same = a.indices.contains(before) && want.indices.contains(after) && a[before] == want[after]
        check("trascino: la pagina aperta resta la stessa", same, "da \(before) a \(after)")

        // La superserie, presa dal secondo, torna davanti.
        await pull(p, a[1], by: -90); p.release(true); await wait(1)
        check("superserie: si sposta intera, con lo stesso ordine dentro", now() == a, "\(now())")

        // Interrotto.
        rev = core.revision
        await pull(p, a[2], by: -170); p.interrupt(); await wait(0.8)
        check("interrotto: non scrive niente", core.revision == rev && now() == a, "\(now())")
        check("interrotto: tutto torna al suo posto", !p.lifted && still(p, a), "")
        await pull(p, a[2], by: -10); p.release(true); await wait(0.8)
        check("lasciato dov'era: non scrive niente", core.revision == rev && now() == a, "")

        // La seduta cambia sotto il dito.
        await pull(p, a[2], by: -170)
        core.perform("training.workout.remove_exercise", ["workout_id": w, "exercise_id": a[8]]); await wait(0.8)
        check("seduta cambiata sotto il dito: il gesto finisce", !p.lifted, "")
        p.release(true); await wait(0.6)
        let left = Array(a.prefix(8))
        check("seduta cambiata sotto il dito: l'ordine resta", now() == left, "\(now())")

        // Vicino al bordo la fila scorre.
        if let s = p.place(left[2]) {
            s.strip.setContentOffset(.zero, animated: false); await wait(0.3)
            let x = p.place(left[2])?.x ?? 0, w = s.strip.bounds.width
            p.grab(left[2], at: x); p.move(to: w - 4); await wait(2)
            check("bordo: la fila scorre da sola", s.strip.contentOffset.x > 60, "\(s.strip.contentOffset.x)")
            p.release(true); await wait(1)
            want = Array(left.prefix(2)) + Array(left.dropFirst(3)) + [left[2]]
            check("bordo: l'esercizio arriva in fondo", now() == want, "\(now()) invece di \(want)")
        } else { check("bordo: trovo la fila", false, "") }
    }
    private static func probe() -> TAThumbTouches.Probe? {
        var found: TAThumbTouches.Probe?
        func walk(_ v: UIView) { if let p = v as? TAThumbTouches.Probe { found = p }; v.subviews.forEach(walk) }
        if let w = window { walk(w) }
        return found
    }
    /// Prende una miniatura dal centro e la porta di `dx` a piccoli passi.
    @discardableResult private static func pull(_ p: TAThumbTouches.Probe, _ id: Int, by dx: CGFloat) async -> Bool {
        guard let x = p.place(id)?.x, p.grab(id, at: x) else { return false }
        for k in 1...10 { p.move(to: x + dx * CGFloat(k) / 10); await wait(0.016) }
        await wait(0.3)
        return p.lifted
    }
    /// Le miniature sono in fila, a distanza uguale, nell'ordine dato.
    private static func still(_ p: TAThumbTouches.Probe, _ ids: [Int]) -> Bool {
        let x = ids.compactMap { p.place($0)?.x }
        return x.count == ids.count && zip(x, x.dropFirst()).allSatisfy { abs($1 - $0 - TAMeasure.thumb.width - TAMeasure.thumbGap) < 0.6 }
    }
    /// La pagina che si vede davvero: letta dallo scorrimento, non dallo stato.
    private static func shownPage(_ count: Int) -> Int? {
        var found: Int?
        func walk(_ v: UIView) {
            if let s = v as? UIScrollView, s.window != nil, s.bounds.width > 200, abs(s.contentSize.width - s.bounds.width * CGFloat(count)) < 2 { found = Int((s.contentOffset.x / s.bounds.width).rounded()) }
            v.subviews.forEach(walk)
        }
        if let w = window { walk(w) }
        return found
    }

    // MARK: Vista concentrata

    private static func steps(_ check: Check) {
        func now() -> TAExercise? { TASessionData.exercises(active(), widen: false).first }
        guard let e = now(), let s = TAFocusStep.shown(e) else { return check("concentrata: c'è una serie da fare", false, "") }
        check("concentrata: mostra la prima serie da fare", s.id == e.sets.first { !$0.done }?.id, "")
        core.perform("training.set.update", ["id": s.id, "load_kg": 40, "reps": 8])
        guard let e1 = now(), let s1 = TAFocusStep.shown(e1) else { return }
        core.perform("training.set.update", TAFocusStep.weight(s1, e1, by: 1)); core.perform("training.set.update", TAFocusStep.reps(s1, by: -1))
        check("concentrata: +2,5 e −1 arrivano nel nucleo", TAFocusStep.shown(now())?.kg == 42.5 && TAFocusStep.shown(now())?.reps == 7, "")
        core.perform("training.set.update", ["id": s.id, "done": true])
        check("concentrata: fatta la serie, mostra quella dopo", TAFocusStep.shown(now())?.id == e.sets.dropFirst().first { !$0.done }?.id, "")
        for x in now()?.sets ?? [] { core.perform("training.set.update", ["id": x.id, "done": true]) }
        check("concentrata: finite le serie, non ne mostra", TAFocusStep.shown(now()) == nil, "")
        for x in now()?.sets ?? [] { core.perform("training.set.update", ["id": x.id, "done": false]) }

        // La riserva a cinque pulsanti: «4+» non cambia un 5 o un 6 già scritti.
        check("riserva: 5 e 6 accendono «4+»", TARirChips.lit(5) == 4 && TARirChips.lit(6) == 4 && TARirChips.lit(2) == 2 && TARirChips.lit(nil) == nil, "")
        check("riserva: «4+» scrive 4, ma non tocca un 6", TARirChips.write(4, was: 2) == 4 && TARirChips.write(4, was: 6) == nil && TARirChips.write(0, was: 6) == 0, "")
        core.perform("training.set.update", ["id": s.id, "done": true, "rir": 1])
        let list = TASessionData.exercises(active(), widen: false)
        let known = TAFocusStep.last(list, id: s.id, in: list.last), found = TAFocusStep.last(list, id: nil, in: list.first)
        check("recupero: la riserva è della serie appena fatta, anche da un altro esercizio", known?.set.id == s.id && known?.exercise.id == e.id && known?.set.rir == 1, "")
        check("recupero: senza ricordo vale l'ultima fatta", found?.set.type == "warmup" ? false : found?.set.done ?? (s.type == "warmup"), "")
        core.perform("training.set.update", ["id": s.id, "done": false])
        // Il tempo che si svuota.
        check("recupero: pieno all'inizio, metà a metà, vuoto alla fine e oltre", TARestFill.part(left: 90, total: 90) == 1 && TARestFill.part(left: 45, total: 90) == 0.5 && TARestFill.part(left: 0, total: 90) == 0 && TARestFill.part(left: -9, total: 90) == 0, "")
        check("volta scorsa: solo se c'è, senza chili inventati", TAFocusStep.before(TASetRow(id: 1, type: "working", label: "1", prev: "—", kg: nil, reps: 8, rir: nil, done: false, perSide: false)) == nil
              && !TAFocusStep.amounts(kg: nil, reps: 12, rir: 2).contains("kg") && TAFocusStep.amounts(kg: 40, reps: 8, rir: nil).contains("kg"), "")
    }

    // MARK: Le dissolvenze

    private static func fades(_ check: Check, _ file: String) async {
        guard DeskMotion.slow >= 4 else { return check("dissolvenze: la prova va avviata con --mac-lento 6", false, "") }
        TrainingRuntime.shared.skipRest(); await wait(1)
        let time = (DeskMotion.calm ? 0.15 : 0.28) * DeskMotion.slow, dir = URL(fileURLWithPath: file).deletingLastPathComponent()
        for what in ["concentrata", "scarta"] {
            for way in ["apre", "chiude"] {
                var shots = [shot()]
                send(what)
                for _ in 1...6 { await wait(time / 6); shots.append(shot()) }
                await wait(0.6); shots.append(shot())
                for (k, s) in shots.enumerated() { try? s.png?.write(to: dir.appendingPathComponent("\(what)-\(way)-\(k).png")) }
                let whole = away(shots[0].dots, shots[7].dots)
                check("\(what), \(way): lo schermo cambia", whole > 2, "\(whole)")
                // A metà non è né com'era né com'è alla fine: senza dissolvenza sarebbe già uguale alla fine.
                let half = [2, 3, 4].contains { away(shots[0].dots, shots[$0].dots) > whole * 0.15 && away(shots[$0].dots, shots[7].dots) > whole * 0.15 }
                check("\(what), \(way): in dissolvenza", half, "")
            }
        }
        check("«scarta» aperta e chiusa non toglie la seduta", !active().isNull, "")
    }
    private static var window: UIWindow? { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first }
    /// Lo schermo com'è adesso, e gli stessi punti in piccolo per il confronto.
    private static func shot() -> (png: Data?, dots: [UInt8]) {
        guard let w = window else { return (nil, []) }
        let image = UIGraphicsImageRenderer(bounds: w.bounds, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { _ in w.drawHierarchy(in: w.bounds, afterScreenUpdates: false) }
        let side = 64
        var dots = [UInt8](repeating: 0, count: side * side * 4)
        dots.withUnsafeMutableBytes { b in
            guard let c = CGContext(data: b.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let i = image.cgImage else { return }
            c.draw(i, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return (image.pngData(), dots)
    }
    private static func away(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        return zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count)
    }
}
#endif
