#if os(macOS)
#if DEBUG
import SwiftUI
import AppKit

/// Guida di cardio e mobilità e settimana unica sul Mac: `scripts/prova-desk.sh <app> --desk-settimana`, con i dati inventati di `--demo`.
extension MacDeskCheck {
    static func weekPlan() async {
        pretendKey(); WeekCheck.path(check)
        let (ids, restore) = WeekCheck.prepare()
        func show<V: View>(_ v: V) async -> NSWindow {
            let w = NSWindow(contentViewController: NSHostingController(rootView: v.environmentObject(core).environmentObject(nav!)))
            main?.beginSheet(w, completionHandler: nil); await wait(1.2); return w
        }
        func hide(_ w: NSWindow) async { main?.endSheet(w); await wait() }
        func week() -> J { WeekCheck.week() }

        // La guida di cardio, una domanda alla volta.
        var result: J?, closed = 0
        var w = await show(PlanGuide(area: "cardio") { result = $0; closed += 1 })
        check("cardio: prima domanda", has("Che cosa vuoi fare?") && has("Muovermi con regolarità") && !has("Indietro")); snap("settimana-cardio-1")
        await press("Arrivare a una distanza"); await press("Avanti"); check("cardio: senza distanza non si va avanti", has("Scrivi a che distanza vuoi arrivare."))
        await press("Muovermi con regolarità"); await press("Avanti")
        check("cardio: attività, e la pesistica che si sa già", has("Quali attività, e quante volte ciascuna?") && has("WellCraft lo sa già") && CardioSport.all.allSatisfy { has($0.name) }); snap("settimana-cardio-2")
        await press("Avanti"); check("cardio: senza sedute non si va avanti", has("Scegli almeno una seduta."))
        await press("\(L10n.s("Più")), \(L10n.s("Corsa"))"); await press("\(L10n.s("Più")), \(L10n.s("Nuoto"))"); await press("Avanti")
        check("cardio: giorni della pesistica", has("In quali giorni fai pesistica?") && has("Non ho giorni fissi")); snap("settimana-cardio-3")
        for d in [1, 2, 4, 5] { await press(WeekText.day(d)) }
        await press("Avanti"); check("cardio: giorni del cardio", has("Quali giorni hai per il cardio?") && has("In sequenza")); snap("settimana-cardio-4")
        for d in [3, 6] { await press(WeekText.day(d)) }
        await press("Avanti"); check("cardio: che cosa viene prima", has("Che cosa viene prima?") && has("Alla pari"))
        // Le frecce lungo una scelta; Invio va avanti.
        await type("\u{F700}", 126); await type("\r", 36); await wait()
        if has("Quanto fai adesso?") { snap("settimana-cardio-5"); await press("Avanti") }
        check("cardio: durata", has("Quanto tempo hai per seduta?")); snap("settimana-cardio-6"); await press("Vedi la settimana"); await wait(1)
        check("cardio: la settimana prima di salvare", has("È una proposta: non è ancora salvata.") && has("Salva e attiva") && core.get("plans.get", ["area": "cardio"]).isNull); snap("settimana-cardio-7")
        check("cardio: ogni seduta nuova ha il menu del giorno", elements().contains { $0.label.hasPrefix(L10n.s("Cambia giorno")) || $0.label.contains("Cambia giorno") } || !L10n.isItalian)
        await press("Salva e attiva"); check("cardio: salvato una volta, con la risposta", closed == 1 && result?["id"].int != nil && !core.get("plans.get", ["area": "cardio"]).isNull); await hide(w)

        // Mobilità.
        result = nil; closed = 0; w = await show(PlanGuide(area: "mobility") { result = $0; closed += 1 })
        check("mobilità: si mostra ciò che si sa già", has("Quante volte a settimana?") && has("WellCraft lo sa già") && has("Pesistica") && has("Cardio")); snap("settimana-mobilita-1")
        await press("Avanti"); check("mobilità: durata", has("Quanto tempo ogni volta?")); await press("Avanti")
        check("mobilità: zone", has("Zone su cui vuoi lavorare") && has("Un po’ tutto")); await press("Collo"); await press("Fianchi"); snap("settimana-mobilita-2"); await press("Avanti")
        check("mobilità: esercizi propri", has("Vuoi inserire esercizi tuoi?") && has("Copia una sequenza")); snap("settimana-mobilita-3"); await press("Avanti")
        check("mobilità: quando", has("Quando preferisci farla?")); await press("Vedi la settimana"); await wait(1); snap("settimana-mobilita-4")
        check("mobilità: la proposta, con gli esercizi", has("Gli esercizi") && has("Salva e attiva")); await press("Annulla")
        check("mobilità: chiusa senza salvare", closed == 1 && result == nil && core.get("plans.get", ["area": "mobility"]).isNull); await hide(w)

        // Avviso e settimana.
        WeekCheck.clash(ids)
        w = await show(VStack(alignment: .leading) { WeekWarning(area: "cardio"); WeekWarning(area: "mobility") }.padding(20).frame(width: 520))
        check("avviso: una riga sola, con il pulsante", elements().filter { $0.label == L10n.s("Vedi la settimana") }.count == 1); snap("settimana-avviso"); await hide(w)

        w = await show(WeekPlanView(focus: "cardio")); snap("settimana-conflitto")
        check("settimana: sette giorni, conflitto e proposte", (1...7).allSatisfy { has(WeekText.day($0)) } && has("Da guardare") && has("Lascia così"))
        let c = week()["conflicts"].array.first { WeekText.waiting($0) && $0["rule"].str == "R3" } ?? J(nil), p = c["proposals"][0]
        await press(WeekText.label(p, week()), exact: false); check("proposta: la seduta è nel giorno nuovo", WeekItem.all(week()).first { $0.name == "Ripetute" }?.day == p["to"].int); snap("settimana-spostata")
        UndoCenter.shared.undo(core); await wait(); check("annulla: la seduta torna dov’era", WeekItem.all(week()).first { $0.name == "Ripetute" }?.day == 2)
        await press("\(L10n.s("Lascia così")), \(WeekText.text(c, week()))"); check("«Lascia così»: resta scritto, e l’avviso non c’è più", has("Lasciati così") && !week()["conflicts"].array.contains { $0["key"].str == c["key"].str && WeekText.waiting($0) }); snap("settimana-lasciata")
        await press("\(L10n.s("Riapri")), \(WeekText.text(c, week()))"); check("«Riapri»: il conflitto torna", week()["conflicts"].array.contains { $0["key"].str == c["key"].str && WeekText.waiting($0) }); await hide(w)

        // Aree spente: la settimana mostra solo ciò che è acceso.
        core.setPref(TrainAreas.key(.cardio), "false"); core.setPref(TrainAreas.key(.sports), "false")
        w = await show(WeekPlanView()); check("cardio spento: resta la pesistica", !has("Ripetute") && has("Gambe inventata")); snap("settimana-senza-cardio"); await hide(w)
        restore(); core.failure = nil
    }
}
#endif
#endif
