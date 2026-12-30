#if os(macOS) && DEBUG
import SwiftUI

/// Due dispositivi finti, ognuno con le sue bacheche, e la sincronizzazione in mezzo. Il server vero non si tocca.
extension MacDeskCheck {
    @MainActor private final class Device {
        let boards = DeskBoards(); let shared: DeskShared
        /// L'archivio di questo dispositivo: la disposizione condivisa e quando è stata scritta.
        var rows: [String: (at: Int, text: String)] = [:]
        var exchanged = false
        static var clock = 0
        init() {
            shared = DeskShared(boards: boards)
            shared.linked = { true }
            shared.ready = { [unowned self] in exchanged }
            shared.fetch = { [unowned self] in rows[$0]?.text }
            shared.store = { [unowned self] in Self.clock += 1; rows[$0] = (Self.clock, $1); return true }
        }
        func change(_ edit: (inout DeskLayout) -> Void) { boards.change("today", MacSharedPages.today, edit); shared.check(["today"]) }
        var seen: [String] { boards.layout("today", MacSharedPages.today).shown(MacSharedPages.today).map(\.id) }
        /// Tutti e due si mandano ciò che hanno: vince la riga scritta per ultima.
        static func exchange(_ a: Device, _ b: Device) {
            for k in Set(a.rows.keys).union(b.rows.keys) { let l = [a.rows[k], b.rows[k]].compactMap { $0 }.max { $0.at < $1.at }; a.rows[k] = l; b.rows[k] = l }
            for d in [a, b] { d.exchanged = true; _ = d.seen; d.shared.check(["today"]) }
        }
    }
    private enum MacSharedPages { static let today = [DeskWidget("uno", .small, .wide), DeskWidget("due"), DeskWidget("tre", .small, .tall), DeskWidget("extra", extra: [.small])] }

    static func sharedLayouts() async {
        let w = MacSharedPages.today
        // Uno personalizzato, l'altro no.
        do {
            let mac = Device(), phone = Device(); _ = (mac.seen, phone.seen)
            mac.change { $0.move("tre", to: 0, w); $0.hide("due"); $0.resize(w[0], .wide); $0.add("extra") }
            check("condivisi: prima del primo scambio non si scrive niente", mac.rows.isEmpty)
            Device.exchange(mac, phone); Device.exchange(mac, phone)
            check("condivisi: ordine, nascosti e aggiunti arrivano", phone.seen == ["tre", "uno", "extra"] && phone.shared.asking.isEmpty)
            check("condivisi: arriva il formato", phone.boards.layout("today", w).span(w[0]) == .wide)
            phone.change { $0.move("uno", to: 0, w) }
            Device.exchange(mac, phone)
            check("condivisi: il telefono cambia, il Mac segue", mac.seen == ["uno", "tre", "extra"])
            // Fuori rete, tutti e due.
            mac.change { $0.hide("tre") }; phone.change { $0.hide("uno") }
            Device.exchange(mac, phone); Device.exchange(mac, phone)
            check("condivisi: fuori rete vale l'ultima modifica", mac.seen == phone.seen && phone.seen == ["tre", "extra"])
            // Spento sul telefono.
            phone.shared.turn(false); let before = phone.seen
            mac.change { $0.add("uno") }; Device.exchange(mac, phone)
            check("condivisi: spento, non riceve", phone.seen == before && mac.seen.contains("uno"))
            phone.change { $0.hide("tre") }; let kept = mac.seen; Device.exchange(mac, phone)
            check("condivisi: spento, non manda", mac.seen == kept)
            phone.shared.turn(true)
            check("condivisi: riacceso e diversi, chiede", phone.shared.asking == ["today"] && phone.seen != mac.seen)
            phone.shared.choose(mine: false)
            check("condivisi: «Usa quelli dell'altro»", phone.seen == mac.seen && phone.shared.asking.isEmpty)
            phone.shared.turn(false); phone.shared.turn(true)
            check("condivisi: riacceso e uguali, non chiede", phone.shared.asking.isEmpty)
        }
        // Tutti e due già personalizzati.
        do {
            let mac = Device(), phone = Device(); _ = (mac.seen, phone.seen)
            mac.change { $0.hide("uno") }; phone.change { $0.hide("due") }
            let (m, p) = (mac.seen, phone.seen)
            Device.exchange(mac, phone); Device.exchange(mac, phone)
            check("condivisi: prima volta, nessuno perde la sua in silenzio", mac.seen == m && phone.seen == p && mac.shared.asking.count + phone.shared.asking.count == 1)
            let asker = mac.shared.asking.isEmpty ? phone : mac, other = asker === mac ? phone : mac, mine = asker.seen
            asker.shared.choose(mine: true); Device.exchange(mac, phone)
            check("condivisi: «Tieni questi» arriva anche all'altro", asker.seen == mine && other.seen == mine)
        }
        // Versione più nuova: un riquadro e un formato che qui non ci sono.
        do {
            let new = Device(), old = Device(); _ = (new.seen, old.seen)
            let text = #"{"added":["domani"],"hidden":["uno","due","tre"],"order":["domani","uno","due","tre"],"spans":{"domani":"enorme"}}"#
            new.boards.receive("today", text); new.exchanged = true; new.shared.check(["today"])
            Device.exchange(new, old)
            check("condivisi: solo riquadri sconosciuti, la pagina non resta vuota", old.seen == ["uno", "due", "tre"])
            old.change { $0.move("tre", to: 0, w) }
            let sent = old.rows["today"]?.text ?? ""
            check("condivisi: riquadro e formato sconosciuti tornano indietro interi", sent.contains("domani") && sent.contains("enorme"))
        }
        // Una versione vecchia manda misure che qui non ci sono più. Si traducono leggendole; scritte, restano com'erano.
        do {
            let new = Device(), old = Device(); _ = (new.seen, old.seen)
            let text = #"{"hidden":[],"order":["uno","due","tre","extra"],"spans":{"tre":"high","uno":"full"}}"#
            old.boards.receive("today", text); old.exchanged = true; old.shared.check(["today"])
            Device.exchange(new, old); Device.exchange(new, old)
            let l = new.boards.layout("today", w), sent = new.rows["today"]
            check("condivisi: le misure vecchie valgono Piccolo o Grande", l.span(w[0]) == .wide && l.span(w[2]) == .tall)
            new.shared.check(["today"]); check("condivisi: leggerle non riscrive niente", new.rows["today"]?.at == sent?.at && new.rows["today"]?.text == sent?.text)
            new.change { $0.move("tre", to: 0, w) }; let next = DeskSharedLayout.read(new.rows["today"]?.text)?.layout ?? ""
            check("condivisi: spostando, i nomi vecchi restano", next.contains(#""tre":"high""#) && next.contains(#""uno":"full""#))
        }
        // Un telefono vuoto, fermo su «Comincia da qui»: la sua pagina non ha ancora riquadri.
        do {
            let mac = Device(), phone = Device(); _ = mac.seen
            mac.exchanged = true; mac.change { $0.hide("due"); $0.move("tre", to: 0, w) }; let want = mac.seen
            _ = phone.boards.layout("today", []); phone.exchanged = true; phone.rows = mac.rows; phone.shared.check(["today"])
            Device.exchange(mac, phone); Device.exchange(mac, phone)
            check("condivisi: un telefono vuoto prende i riquadri e non riporta il Mac all’inizio", mac.seen == want && phone.seen == want)
        }
        // «Tieni questi» con una pagina che qui non è ancora stata aperta.
        do {
            let mac = Device(), phone = Device(); _ = mac.seen
            mac.exchanged = true; mac.change { $0.hide("due") }; let theirs = mac.seen
            phone.shared.turn(false); phone.rows = mac.rows; phone.exchanged = true
            phone.shared.turn(true); phone.shared.check(["today"]); let asked = phone.shared.asking == ["today"]
            phone.shared.choose(mine: true); phone.shared.check(["today"])
            check("condivisi: «Tieni questi» su una pagina mai aperta non prende quelli dell’altro", asked && phone.boards.saved("today") == nil && mac.seen == theirs && phone.seen == ["uno", "due", "tre"])
            Device.exchange(mac, phone); Device.exchange(mac, phone)
            check("condivisi: aperta la pagina, la scelta arriva all’altro", phone.seen == ["uno", "due", "tre"] && mac.seen == phone.seen)
        }
        // L'altro nasconde un riquadro che qui non c'è, poi qui si sposta qualcosa.
        do {
            let mac = Device(), phone = Device(), more = w + [DeskWidget("salute")]
            func macSeen() -> [String] { mac.boards.layout("today", more).shown(more).map(\.id) }
            _ = macSeen(); _ = phone.seen
            func pass() { for k in Set(mac.rows.keys).union(phone.rows.keys) { let l = [mac.rows[k], phone.rows[k]].compactMap { $0 }.max { $0.at < $1.at }; mac.rows[k] = l; phone.rows[k] = l }
                for d in [mac, phone] { d.exchanged = true; d.shared.check(["today"]) } }
            mac.exchanged = true; mac.boards.change("today", more) { $0.move("tre", to: 0, more) }; mac.shared.check(["today"]); pass()
            mac.boards.change("today", more) { $0.hide("salute") }; mac.shared.check(["today"]); pass()
            phone.change { $0.move("due", to: 0, w) }; pass()
            check("condivisi: un riquadro nascosto di là, che qui non c’è, resta nascosto", !macSeen().contains("salute") && macSeen().first == "due")
        }
        // I nomi del Diario nella build 13 del telefono.
        do {
            let old = DeskLayout(order: ["reread", "tempo", "write", "pause"], hidden: ["reread"]), new = DeskLayout.read(DeskBoards.renamed(old.data), [DeskWidget("tempo"), DeskWidget("scrivi"), DeskWidget("medita"), DeskWidget("rileggi")])
            check("condivisi: Diario, i riquadri nascosti prima restano nascosti", new.order == ["rileggi", "tempo", "scrivi", "medita"] && new.hidden == ["rileggi"])
        }
        // Rovinata per strada.
        do {
            let a = Device(); _ = a.seen; a.exchanged = true
            a.rows["today"] = (999_999, "{\"rotto"); a.shared.check(["today"])
            check("condivisi: un testo rovinato non cambia niente", a.seen == ["uno", "due", "tre"])
        }
        check("condivisi: acceso di partenza", Device().shared.on)
    }
}
#endif
