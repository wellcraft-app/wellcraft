#if DEBUG && os(iOS)
import SwiftUI

/// Solo nelle prove, con dati inventati: `--demo --prova-righe <file>`. Trova le righe che si scorrono, le trascina come farebbe il dito e controlla
/// che cosa succede: elimina a destra, l'altra azione a sinistra, «Annulla», la sezione che non cambia. I tocchi veri restano da provare a mano.
@MainActor enum PhoneRowsCheck {
    static func start() {
        guard let file = CraftLaunch.value("--prova-righe"), CraftLaunch.args.contains("--demo") else { return }
        Task { @MainActor in
            var out: [String] = [], bad = 0
            @MainActor func check(_ what: String, _ ok: Bool) { if !ok { bad += 1 }; out.append("\(ok ? "OK" : "NO")  \(what)") }
            @MainActor func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
            let core = CoreStore.shared, nav = MacNavigator.shared
            /// La prima riga che si vede davvero, con il suo riconoscitore.
            @MainActor func first(_ ok: (RowSwipeProbe) -> Bool = { _ in true }) -> (RowSwipeHub, RowSwipeProbe)? {
                for h in RowSwipeHub.all.allObjects {
                    let seen = h.rows.allObjects.filter { v in v.window != nil && ok(v) && h.row(at: v.convert(CGPoint(x: v.bounds.midX, y: v.bounds.midY), to: nil)) === v }
                    if let v = seen.min(by: { $0.convert(CGPoint.zero, to: nil).y < $1.convert(CGPoint.zero, to: nil).y }) { return (h, v) }
                }
                return nil
            }
            @MainActor func swipe(_ h: RowSwipeHub, _ v: RowSwipeProbe, _ to: CGFloat, _ speed: CGFloat = 0) async {
                for k in 1...8 { h.drag(v, to * CGFloat(k) / 8); await wait(0.016) }
                h.release(v, velocity: speed); await wait(1)
            }
            await wait(5)

            nav.show(.trainHistory); await wait(2)
            @MainActor func sessions() -> Int { core.get("training.history.brief").array.count }
            let had = sessions()
            if let (h, v) = first() {
                if let deck = PhoneDeckCheck.deck {
                    let pans = (deck.gestureRecognizers ?? []).filter { $0 is UIPanGestureRecognizer }
                    check("storico: il passaggio fra le sezioni aspetta la riga", !pans.isEmpty && pans.allSatisfy { h.gestureRecognizer(h.pan, shouldBeRequiredToFailBy: $0) })
                } else { check("storico: c'è il contenitore delle sezioni", false) }
                await swipe(h, v, 40); check("storico: poco movimento non elimina", sessions() == had && v.motion?.x == 0)
                await swipe(h, v, -200, -900); check("storico: a sinistra non c'è niente, e la riga torna", sessions() == had && v.motion?.x == 0)
                await swipe(h, v, 200); check("storico: a destra elimina", sessions() == had - 1)
                check("storico: compare «Annulla»", UndoCenter.shared.item != nil)
                UndoCenter.shared.undo(core); await wait(0.6); check("storico: annullando torna", sessions() == had)
                check("storico: la sezione è rimasta", nav.router?.area == .training)
            } else { check("storico: c'è una riga che si scorre", false) }

            for n in core.get("notes.list", ["limit": 1000])["notes"].array { core.perform("notes.delete", ["id": n["id"].str]) }
            for i in 0..<30 { core.perform("notes.save", ["text": "nota inventata \(i). " + String(repeating: "parole inventate ", count: i % 7 * 4), "area": i % 2 == 0 ? "training" : "nutrition", "at": "2026-12-04T09:\(String(format: "%02d", i)):00", "device": "iPhone"]) }
            @MainActor func open() -> Int { core.get("notes.list", ["sorted": "open", "limit": 1000])["notes"].array.count }
            let root = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
            root?.present(UIHostingController(rootView: QuickNotesSheet().environmentObject(core)), animated: false); await wait(1.5)
            if let (h, v) = first({ $0.left != nil }) {
                await swipe(h, v, 60, 1200); check("note: un lancio verso destra elimina", open() == 29)
                UndoCenter.shared.undo(core); await wait(0.6); check("note: annullando torna", open() == 30)
            } else { check("note: c'è una riga che si scorre", false) }
            if let (h, v) = first({ $0.left != nil }) {
                await swipe(h, v, -200); check("note: a sinistra è riordinata, non eliminata", open() == 29 && core.get("notes.list", ["limit": 1000])["notes"].array.count == 30)
                UndoCenter.shared.undo(core); await wait(0.6); check("note: annullando torna da riordinare", open() == 30)
            }
            root?.dismiss(animated: false)
            out.append("FINE: \(out.filter { $0.hasPrefix("OK") }.count) riusciti, \(bad) no")
            try? out.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
        }
    }
}
#endif
