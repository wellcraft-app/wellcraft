#if os(macOS)
#if DEBUG
import SwiftUI
import AppKit

/// «Note da riordinare» sul Mac: filtro, conto, correggere, segnare, eliminare, e «Annulla» per ognuna. Solo `--desk-riordino`.
extension MacDeskCheck {
    static func tidyNotes() async {
        for n in core.get("notes.list", ["limit": 1000])["notes"].array { core.perform("notes.delete", ["id": n["id"].str]) }
        func save(_ text: String, _ area: String?, _ time: String) { var a: [String: Any] = ["text": text, "at": "2026-12-04T\(time):00", "device": "Mac"]; if let area { a["area"] = area }; core.perform("notes.save", a) }
        let long = String(repeating: "Una nota inventata molto lunga, scritta tutta di seguito. ", count: 12)
        save("panca inventata, tre serie", "training", "09:00"); save("colazione inventata", "nutrition", "09:01"); save(long, "training", "09:02"); save("controllo inventato", "health", "09:03"); save("senza area, inventata", nil, "09:04")
        func open() -> [J] { core.get("notes.list", ["sorted": "open", "limit": 1000])["notes"].array }
        func note(_ s: String) -> J? { core.get("notes.list", ["limit": 1000])["notes"].array.first { $0["text"].str.hasPrefix(s) } }
        nav.show(.todayDay); await wait(1); DeskNotes.shared.set(.today, true); await wait(); await press("Apri le note da riordinare"); await wait(1)
        check("riordino: in testata quante se ne vedono", has("5 note")); snap("riordino")
        await press("Allenamento", exact: false); check("riordino: il filtro toglie le altre", has("2 note") && has("panca inventata") && !has("colazione inventata")); snap("riordino-filtro")

        await press("Modifica", 1); await wait(); check("riordino: si corregge sul posto", has("Salva")); await press("Annulla")
        check("riordino: rinunciando non cambia niente", note("panca inventata") != nil && !has("Salva"))
        await press("Segna riordinata", 1); check("riordino: segnata riordinata, con «Annulla»", open().count == 4 && has("Nota riordinata") && has("1 nota"))
        await press("Annulla"); await wait(); check("riordino: annullando torna fra quelle da riordinare", open().count == 5 && has("2 note"))
        await press("Elimina, panca", exact: false); await wait(); check("riordino: eliminata, con «Annulla»", note("panca inventata") == nil && has("Eliminato: Nota"))
        await press("Annulla"); await wait(); check("riordino: annullando torna", note("panca inventata")?["area"].str == "training")
        check("riordino: le aree stanno in un menu solo", has("Sposta in"))

        for n in open() where n["area"].str == "training" { core.perform("notes.sort", ["id": n["id"].str]) }; await wait()
        check("riordino: un'area vuota lo dice e riporta a tutte", has("Nessuna nota in «Allenamento».")); snap("riordino-area-vuota")
        await press("Mostra tutte"); check("riordino: tutte", has("3 note"))
        for n in open() { core.perform("notes.sort", ["id": n["id"].str]) }; await wait()
        check("riordino: niente da riordinare", has("Non c’è niente da riordinare.") && !has("Copia la frase")); snap("riordino-vuoto")
        await press("Già riordinate: 5"); check("riordino: quelle già fatte si rivedono", has("Note riordinate") && has("5 note") && has("Rimetti fra quelle da riordinare")); snap("riordino-fatte")
        for i in 0..<120 { save("nota inventata numero \(i)", "training", "10:\(String(format: "%02d", i % 60))") }
        await press("Torna a quelle da riordinare"); await wait(1); check("riordino: con molte il conto è giusto", has("120 note")); snap("riordino-molte")
        await type("\u{1b}", 53); await wait()
    }
}
#endif
#endif
