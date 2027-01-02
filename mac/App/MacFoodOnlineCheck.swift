#if DEBUG && os(macOS)
import SwiftUI

/// «Cerca online» sul Mac (`--desk-online`), con risposte inventate e senza rete. Con `--desk-online-vera` chiede davvero: tre parole e un codice a barre.
extension MacDeskCheck {
    static func foodsOnline() async {
        if CraftLaunch.args.contains("--desk-online-vera") { return await foodsOnlineReal() }
        let real = NutOnline.live; defer { NutOnline.live = real }
        var asked: [URL] = [], down = false, slow = false, status = 200, page = false
        func product(_ code: String, _ name: String, _ n: [String: Any]) -> [String: Any] { ["code": code, "product_name": name, "brands": ["xx:marca-inventata"], "nutriments": n] }
        let full: [String: Any] = ["energy-kcal_100g": 410, "proteins_100g": 6, "carbohydrates_100g": 60, "fat_100g": 16]
        let answer = try? JSONSerialization.data(withJSONObject: ["hits": [product("8001111222233", "Crema inventata", full), product("8002222333344", "Barretta inventata", ["energy-kcal_100g": 380, "carbohydrates_100g": 55, "fat_100g": 12, "fiber_100g": 4])]])
        NutOnline.live = { @MainActor req in
            guard let u = req.url else { throw NutOnline.Failure.server }
            asked.append(u); if slow { try? await Task.sleep(for: .seconds(1.5)) }
            guard !down, let answer, let http = HTTPURLResponse(url: u, statusCode: status, httpVersion: nil, headerFields: nil) else { throw NutOnline.Failure.offline }
            return (page ? Data("<!DOCTYPE html><title>Accedi</title>".utf8) : u.path.hasPrefix("/api/") ? Data(#"{"status":0}"#.utf8) : answer, http)
        }
        func own(_ n: String) -> J { core.get("nutrition.foods.list", ["scope": "all", "q": n]).array.first { $0["name"].str == n } ?? J(nil) }
        let find = L10n.s("Cerca un alimento"), word = "zzcrema", ask = String(localized: "Cerca «\(word)» online")
        core.setPref(NutOnline.enabledKey, "false")

        // 1. Alimenti: spenta all'inizio, l'avviso, poi la ricerca.
        nav.show(.nutFoods); await wait(1); check("online: senza testo non c'è niente da cercare", !has("» online"))
        await set(find, word); await wait(0.6); check("online: il comando c'è, e scrivendo non parte nulla", has(ask) && asked.isEmpty)
        await press(ask); snap("online-avviso"); check("online: la prima volta chiede, con l'avviso", has("Cercare online?") && has(NutOnline.warning) && asked.isEmpty && !NutOnline.isOn(core))
        await press("Non ora"); check("online: «Non ora» la lascia spenta", !has("Cercare online?") && !NutOnline.isOn(core) && asked.isEmpty)
        await press(ask); await press("Accendi e cerca"); await wait(1); snap("online-risultati")
        let sent = asked.first.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        check("online: accesa, cerca solo quel testo", NutOnline.isOn(core) && asked.count == 1 && asked.first?.host == "search.openfoodfacts.org" && sent.first { $0.name == "q" }?.value == word + " countries:\"en:italy\"")
        check("online: i segni non diventano comandi", NutOnline.searchURL(query: "a\") OR code:* NOT (b")?.query(percentEncoded: false)?.hasPrefix("q=a or code not b countries:") == true && NutOnline.searchURL(query: " *: ") == nil)
        check("online: i risultati e l'attribuzione", has("Crema inventata") && has("Barretta inventata") && has("Marca Inventata") && has(NutOnline.attribution))
        await press("Crema inventata"); await wait(0.6); snap("online-scelto"); let crema = own("Crema inventata")
        check("online: scelto, è salvato e si apre", crema["source"].str.hasPrefix("Open Food Facts") && crema["kcal"].double == 410 && has("Aggiungi ai preferiti"))
        await press("Barretta inventata"); await wait(1); snap("online-incompleto")
        check("online: senza un valore non si salva, e lo dice", own("Barretta inventata").isNull && has("Trovato su Open Food Facts, ma mancano dei valori. Completali dall’etichetta prima di salvare.") && elements().contains { $0.label == L10n.s("Salva") && !$0.enabled })
        await set(L10n.s("Proteine (g)"), "9"); main?.makeFirstResponder(nil); await wait(0.4); await press("Salva"); await wait(1); let bar = own("Barretta inventata")
        check("online: completato, è salvato con i suoi valori", bar["protein"].double == 9 && bar["kcal"].double == 380 && bar["fiber"].double == 4 && bar["barcode"].str == "8002222333344")

        // 2. Nella scelta degli alimenti di un pasto; senza rete lo dice e si riprova.
        nav.show(.nutHome); await wait(1); nav.ask(.food); await wait(1); await set(find, word); await wait(0.6); down = true
        await press(ask); await wait(1); snap("online-senza-rete"); check("online: senza rete lo dice", has(NutOnline.Failure.offline.message) && asked.count == 2)
        down = false; await press("Riprova"); await wait(1); await press("Crema inventata"); await wait(0.8); snap("online-nel-pasto")
        check("online: nel pasto, il prodotto è fra gli scelti", has("1 alimento scelto") && asked.count == 3)
        await press(L10n.isItalian ? "Aggiungi 1 alimento a" : "Add 1 food to", exact: false); await wait(1)
        check("online: nel diario", core.get("nutrition.diary.day", ["date": core.today])["meals"].array.flatMap { $0["items"].array }.contains { $0["name"].str == "Crema inventata" })

        // Il testo cambia mentre si aspetta: la risposta è di un'altra ricerca, e non compare sotto quella nuova.
        nav.show(.nutFoods); await wait(1); await set(find, word); await wait(0.6); slow = true; await press(ask); await set(find, "zzaltro"); await wait(2.5); slow = false
        check("online: la risposta di una ricerca cambiata non compare", !has("Da Open Food Facts") && has(String(localized: "Cerca «\("zzaltro")» online"))); asked.removeLast()
        // Cinque ricerche al minuto: si aspetta che ripartano.
        await wait(60)

        // 3. Spenta in Privacy, torna a chiedere.
        core.setPref(NutOnline.enabledKey, "false"); nav.show(.nutFoods); await wait(1); await set(find, word); await wait(0.6); await press(ask)
        check("online: spenta in Privacy, non parte nulla", has("Cercare online?") && asked.count == 3)

        // 4. Il servizio rifiuta (503, come il 31-12-2026 a chi non ha un account): si dice, e non si resta ad aspettare.
        status = 503; page = true; await press("Accendi e cerca"); await wait(1); snap("online-rifiutata")
        check("online: se il servizio rifiuta lo dice", asked.count == 4 && has(NutOnline.Failure.server.message) && has("Riprova"))
        // 5. Una pagina al posto dei dati, o dati senza risultati: non è «nessun prodotto».
        status = 200; await press("Riprova"); await wait(1)
        check("online: una pagina al posto dei dati lo dice", asked.count == 5 && has(NutOnline.Failure.server.message) && !has("Nessun prodotto trovato"))
        check("online: una risposta senza elenco è un errore", (try? NutOnline.products(J(["errors": [Any]()]))) == nil && (try? NutOnline.products(J(["hits": [Any]()])))?.isEmpty == true)

        // 6. Un codice a barre: se è già qui non si chiede; altrimenti si chiede il prodotto, e se non c'è si dice.
        page = false; await set(find, "8001111222233"); await wait(0.6); await press(String(localized: "Cerca «\("8001111222233")» online")); await wait(0.8)
        check("online: un codice che è già qui non esce", asked.count == 5 && has("Aggiungi ai preferiti"))
        await set(find, "8009999888877"); await wait(0.6); await press(String(localized: "Cerca «\("8009999888877")» online")); await wait(1); snap("online-codice")
        check("online: un codice sconosciuto si dice", asked.count == 6 && asked.last?.path == "/api/v2/product/8009999888877.json" && has(NutOnline.Failure.unknown.message))
    }

    private static func foodsOnlineReal() async {
        core.setPref(NutOnline.enabledKey, "true"); nav.show(.nutFoods); await wait(1)
        for q in ["pasta", "yogurt", "fette biscottate", "8076809513753"] {
            await set(L10n.s("Cerca un alimento"), q); await wait(0.6); await press(String(localized: "Cerca «\(q)» online")); await wait(6); snap("vera-" + q.replacingOccurrences(of: " ", with: "-"))
            check("online vera: «\(q)» ha risultati", has("Da Open Food Facts") && has(NutOnline.attribution) && !has("Nessun prodotto trovato"))
        }
    }
}
#endif
