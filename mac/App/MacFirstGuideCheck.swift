#if os(macOS)
#if DEBUG
import SwiftUI
import AppKit

/// La guida iniziale sul Mac: `scripts/prova-desk.sh <app> --desk-guida-iniziale`, con i dati inventati di `--demo`.
extension MacDeskCheck {
    static func firstGuide() async {
        pretendKey()
        GuideCheck.path(check)

        core.perform("settings.set_many", ["values": AIPermits.allOff]); core.setPref(NutOnline.enabledKey, "false")
        let name = "eu.wellcraft.prova.guida.finestra", d = UserDefaults(suiteName: name)!; d.removePersistentDomain(forName: name)
        let state = GuideState(d: d), health = core.prefs.raw["areas.health"].string
        core.perform("settings.delete", ["key": "areas.health"])
        var closed = false
        func show(_ first: Bool) -> NSWindow {
            let w = NSWindow(contentViewController: NSHostingController(rootView: GuideFlow(first: first, state: state, linked: false) { closed = true }.environmentObject(core)))
            main?.beginSheet(w); return w
        }
        func hide(_ w: NSWindow) async { main?.endSheet(w); await wait() }

        var w = show(true); await wait(1.5); snap("guida-1-aree")
        check("finestra: primo passo, con testo, numero e uscite", has(HealthGuide.areas) && has(String(localized: "Passo \(1) di \(8)")) && has("Finisco dopo") && !has("Salta questo passo") && !has("Indietro"))
        check("finestra: «Altre opzioni» parte chiuso", has("Altre opzioni") && !has("Importa i dati da un file"))
        await press("Altre opzioni"); check("finestra: e si apre", has("Importa i dati da un file")); snap("guida-1-altre")
        await press("Continua"); await wait(1); snap("guida-2-allenamento")
        for x in [GuideStep.training.words(GuideModel(first: false, state: GuideState(d: nil), linked: false) {}).text] + TrainArea.allCases.map(\.title) where !has(x) { print("   manca:", x) }
        check("allenamento: la frase del passo e le parti, col nome che hanno nell’app", has(GuideStep.training.words(GuideModel(first: false, state: GuideState(d: nil), linked: false) {}).text) && TrainArea.allCases.allSatisfy { has($0.title) })
        let rest = core.prefs.raw["training.rest_s"].string
        await press("Altre opzioni"); check("allenamento: recupero, bilanciere, dischi, mappa", has("Recupero fra le serie") && has("Bilanciere") && has("Dischi disponibili (kg)") && has("Mappa Apple")); snap("guida-2-altre")
        check("allenamento: chi ha già un recupero lo ritrova, e guardare non lo cambia", core.prefs.raw["training.rest_s"].string == rest && has("\(rest ?? "90") s"))
        // Non dal primo passo: lì il campo del nome può tenersi Invio.
        await type("\r", 36); await wait(1); snap("guida-3-nutrizione"); check("tastiera: Invio va avanti", state.step == .nutrition)
        check("nutrizione: ricerca online spenta, con scritto che cosa esce", has("Cerca alimenti online") && has(NutOnline.warning) && !NutOnline.isOn(core))
        await press("Altre opzioni"); check("nutrizione: acqua e digiuno sono due scelte", has("Acqua al giorno") && has("Digiuno a finestra")); snap("guida-3-altre")
        await press("Continua"); snap("guida-4-diario")
        check("diario: il passo dice solo delle aree accese", has("Nel Diario scrivi") && !has("In Salute tieni") && has("Tempo per te"))
        let goal = core.prefs.raw[TimeGoal.key].string; core.perform("settings.delete", ["key": TimeGoal.key]); await wait()
        await press("Continua"); await wait(); snap("guida-4-manca"); check("scelta: senza, «Continua» resta e lo dice", state.step == .mind && has("Scegli qualcosa, oppure salta questo passo.") && has("Salta questo passo"))
        core.setPref(TimeGoal.key, "2"); await wait(); check("scelta: appena c’è, l’avviso sparisce", !has("Scegli qualcosa, oppure salta questo passo."))
        await press("Continua"); if let goal { core.setPref(TimeGoal.key, goal) } else { core.perform("settings.delete", ["key": TimeGoal.key]) }
        snap("guida-5-ia"); check("ia: tabella dei permessi tutta spenta", has("Può sbagliare e non sostituisce un professionista") && AIPermits(core: core).open.isEmpty)
        await press("Salta questo passo"); snap("guida-6-dispositivi"); check("dispositivi: senza collegamento nessun consenso in vista", has("Che cosa può passare lo scegli dopo il collegamento"))
        await type("\u{1b}", 53); await wait(1)
        check("tastiera: Esc è «Finisco dopo»", closed && state.step == .devices && !state.open); await hide(w)

        closed = false; w = show(false); await wait(1.5); check("riaperta: dal passo lasciato", has("Mac e iPhone possono scambiarsi i dati"))
        await press("Continua"); await wait(); check("dispositivi: senza collegamento «Continua» resta", state.step == .devices && has("Scegli qualcosa, oppure salta questo passo.")); snap("guida-6-manca")
        await press("Salta questo passo"); snap("guida-7-avvisi"); check("avvisi: dice dove arrivano", has("Promemoria attivi") && has("arrivano su questo Mac. Se colleghi un telefono, arrivano lì."))
        let clocks = elements().filter { $0.label.hasSuffix(", " + L10n.s("Ora")) }
        check("avvisi: ogni riga ha la sua ora, col nome del promemoria per VoiceOver", clocks.count >= 3 && Set(clocks.map(\.label)).count == clocks.count && clocks.allSatisfy { !$0.label.hasPrefix(L10n.s("Ora")) } && clocks.contains { $0.label.hasPrefix(L10n.s("Allenamento")) })
        print("   ore:", clocks.map { "\($0.label) = \($0.value)" })
        await press("Salta questo passo"); snap("guida-8-aspetto"); check("aspetto: tema, lingua, distanza e riepilogo", has("Tema") && has("Vale dopo aver riaperto WellCraft.") && has("Distanza") && has("Riepilogo"))
        check("riepilogo: il passo saltato si può aprire", has("Saltato") && has("La tua IA")); await press("La tua IA", exact: false); check("riepilogo: e si apre", has("Claude o ChatGPT possono lavorare"))
        for _ in 0..<3 { await press("Salta questo passo") }
        await press("Fine"); check("finita: si chiude e non resta in sospeso", closed && state.step == nil); await hide(w)

        nav.show(.moreHome); await wait(1); check("impostazioni: c’è «Rifai la guida»", has("Rifai la guida")); snap("guida-impostazioni")
        await press("Rifai la guida"); await wait(1); check("impostazioni: si riapre dal primo passo", has("Le tue aree")); await press("Finisco dopo")
        if let health { core.setPref("areas.health", health) } else { core.perform("settings.delete", ["key": "areas.health"]) }
        d.removePersistentDomain(forName: name)
    }
}
#endif
#endif
