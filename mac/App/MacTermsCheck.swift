#if os(macOS)
#if DEBUG
import SwiftUI

/// Condizioni d'uso al primo avvio, su un archivio inventato che ha già dei dati.
extension MacDeskCheck {
    static func terms() async {
        var w = DeskTerms.words; let record = DeskTermsRecord.shared
        func rows() -> Int { (try? core.call("system.export_all"))?["tables"].dict.values.reduce(0) { $0 + (($1 as? [Any])?.count ?? 0) } ?? -1 }
        // Una casella vera espone 0 o 1, non «Sì» e «No».
        func on(_ s: String) -> Bool { ((elements().first { $0.label == s }?.node.accessibilityValue() as? NSNumber)?.intValue ?? 0) == 1 }
        func enter() -> Bool { elements().contains { $0.label == w.enter && $0.enabled } }
        let before = rows()
        main?.setContentSize(NSSize(width: 1280, height: 800)); await wait(1)
        if CraftLaunch.args.contains("--desk-benvenuto") {
            // Prima ancora, la lingua: vale subito, anche se il Mac è nell'altra.
            let to = CraftLaunch.args.contains("--desk-in-inglese") ? "en" : "it"
            snap("lingua"); check("lingua: per prima, English già scelto", has("Choose your language") && has("Scegli la lingua") && has("Continue") && !has(WelcomeWords.what) && nav == nil)
            if to == "it" { await press("Italiano"); check("lingua: con Italiano anche il pulsante cambia", has("Continua") && !has("Continue")); snap("lingua-italiano") }
            await type("\r", 36); await wait(1)
            check("lingua: vale subito, senza riaprire", L10n.code == to && L10n.locale.identifier.hasPrefix(to) && L10n.s("Continua") == (to == "it" ? "Continua" : "Continue") && String(localized: "Passo \(1) di \(2)") == (to == "it" ? "Passo 1 di 2" : "Step 1 of 2") && !has("Choose your language"))
            w = DeskTerms.words
            // Il benvenuto prima delle condizioni: due frasi e un pulsante, solo con la tastiera.
            let start = L10n.s("Inizia"), back = L10n.s("Indietro"); snap("benvenuto")
            check("benvenuto: nome, due frasi e un pulsante", has("WellCraft") && has(WelcomeWords.what) && has(WelcomeWords.yours) && has(start))
            check("benvenuto: nessuna casella e niente condizioni", !has(w.accept) && !has(w.acceptLimits) && !has(w.enter) && nav == nil)
            main?.setContentSize(NSSize(width: 910, height: 560)); await wait(1); snap("benvenuto-bassa"); main?.setContentSize(NSSize(width: 1280, height: 800)); await wait(1)
            await type("\r", 36); await wait(1); check("benvenuto: Invio porta alle condizioni", has(w.accept) && !has(start) && record.list.isEmpty)
            await type("\u{1b}", 53); await wait(1); check("benvenuto: Esc dalle condizioni ci torna", has(WelcomeWords.what) && !has(w.accept))
            await press(start); await wait(1); check("benvenuto: «Inizia» porta alle condizioni", has(w.accept) && has(back))
            await press(back); await wait(1); check("benvenuto: «Indietro» ci torna", has(WelcomeWords.what)); await press(start); await wait(1)
        } else { check("condizioni: chi ha già dei dati non vede né la lingua né il benvenuto", !has("Choose your language") && !has(WelcomeWords.what)) }
        snap("condizioni")
        check("condizioni: l'app non si apre prima", nav == nil && !has(L10n.s("Impostazioni")))
        check("condizioni: si legge tutto", (w.points.flatMap { [$0.0, $0.1] } + [w.limits, w.limitsText]).allSatisfy(has))
        check("condizioni: la scritta «bozza» non c'è più", !DeskTerms.draft && !elements().contains { $0.label.lowercased().contains("bozza") || $0.label.lowercased().contains("draft") })
        check("condizioni: le caselle sono due e vuote", elements().contains { $0.label == w.accept } && elements().contains { $0.label == w.acceptLimits } && !on(w.accept) && !on(w.acceptLimits))
        check("condizioni: non si entra senza caselle", !enter())
        check("condizioni: chi ha già dei dati può esportarli", has(w.export))
        await press(w.accept); check("condizioni: una casella non basta", on(w.accept) && !on(w.acceptLimits) && !enter())
        await type("\r", 36); check("condizioni: Invio non le salta", record.list.isEmpty && nav == nil)
        // La casella che manca si dice accanto al pulsante, anche a finestra stretta, e un clic ci porta.
        func seen(_ s: String) -> Bool { guard let f = elements().first(where: { $0.label == s })?.node.accessibilityFrame(), let m = main else { return false }; return f.height > 0 && m.frame.contains(f) && f.minY > m.frame.minY + 100 }
        func shown(_ s: String) -> Bool { guard let f = elements().first(where: { $0.label == s })?.node.accessibilityFrame(), let m = main else { return false }; return f.width > 0 && m.frame.contains(f) }
        check("condizioni: con la prima sola dice che manca la seconda", shown(w.missingLimits) && !has(w.hint))
        main?.setContentSize(NSSize(width: 910, height: 560)); await wait(1)
        check("condizioni: a finestra bassa l'avviso si vede e la casella no", shown(w.missingLimits) && !seen(w.acceptLimits)); snap("condizioni-manca")
        await press(w.missingLimits); await wait(1); check("condizioni: un clic porta alla seconda", seen(w.acceptLimits)); snap("condizioni-manca-dopo")
        await press(w.acceptLimits); await press(w.accept); check("condizioni: con la seconda sola dice che manca la prima", shown(w.missingTerms) && !enter())
        await press(w.missingTerms); await wait(1); check("condizioni: un clic porta alla prima", seen(w.accept)); await press(w.accept); await press(w.acceptLimits)
        main?.setContentSize(NSSize(width: 1280, height: 800)); await wait(1)
        await press(w.acceptLimits); check("condizioni: con tutte e due si entra", on(w.acceptLimits) && enter()); snap("condizioni-spuntate")
        await press(w.accept); check("condizioni: togliendone una non si entra più", !enter()); await press(w.accept)
        main?.setContentSize(NSSize(width: 1280, height: 1100)); await wait(1); snap("condizioni-alta")
        main?.setContentSize(NSSize(width: 910, height: 560)); await wait(1); snap("condizioni-bassa"); main?.setContentSize(NSSize(width: 1280, height: 1000)); await wait()
        let w0 = main?.minSize; main?.setContentSize(NSSize(width: 901, height: 460)); await wait(1); snap("condizioni-minima"); print("   misura minima della finestra: \(w0 ?? .zero)"); main?.setContentSize(NSSize(width: 1280, height: 1000)); await wait()
        await press(w.enter); await wait(2)
        let last = record.last
        check("condizioni: restano versione, data, impronta e lingua", record.list.count == 1 && last?["version"] == String(DeskTerms.version) && last?["fingerprint"] == w.print && w.print.count == 64
              && last?["at"].flatMap { ISO8601DateFormatter().date(from: $0) } != nil && last?["language"] == (L10n.isItalian ? "it" : "en"))
        check("condizioni: poi l'app si apre", nav != nil && has(L10n.s("Impostazioni"))); snap("condizioni-dentro")
        check("condizioni: i dati di prima ci sono tutti", before > 0 && rows() == before)
        guard nav != nil else { return }
        nav.show(.moreHome); await wait(1); nav.open(.about); await wait(1)
        check("condizioni: in Impostazioni c'è la data", has(L10n.s("Condizioni d'uso")) && has(L10n.s("Leggi le condizioni"))); snap("condizioni-impostazioni")
        await press(L10n.s("Leggi le condizioni")); await wait(1)
        check("condizioni: si rileggono intere, senza caselle", has(w.limitsText) && w.points.allSatisfy { has($0.1) } && !has(w.accept)); snap("condizioni-rilette")

        // Che cosa succede agli avvii dopo, con preferenze inventate.
        let name = "eu.wellcraft.prova.condizioni", d = UserDefaults(suiteName: name)!; d.removePersistentDomain(forName: name)
        DeskTermsRecord(store: d).accept(w)
        check("condizioni: al prossimo avvio non si richiedono", DeskTermsRecord(store: d).last != nil)
        d.set([["version": "0", "at": "2026-01-01T00:00:00Z", "fingerprint": "x"]], forKey: DeskTermsRecord.key); let old = DeskTermsRecord(store: d)
        check("condizioni: con una versione nuova si richiedono", old.last == nil); old.accept(w)
        check("condizioni: la scelta di prima resta scritta", DeskTermsRecord(store: d).list.count == 2)
        // Chi aveva accettato la bozza ha la stessa versione e un'altra impronta: il testo approvato si richiede.
        d.set([["version": String(DeskTerms.version), "at": "2026-12-28T00:00:00Z", "fingerprint": "02a20502d7dcecc4484d28038d4f59f896a0c2c269567c6c2a12e0e2562cf6f8", "language": "it"]], forKey: DeskTermsRecord.key); let draft = DeskTermsRecord(store: d)
        check("condizioni: chi aveva accettato la bozza rivede il testo", draft.last == nil); draft.accept(DeskTerms.en)
        check("condizioni: la vecchia scelta resta scritta accanto alla nuova", DeskTermsRecord(store: d).list.count == 2)
        // Accettato in una lingua, il testo non si richiede nell'altra: valgono le due impronte di oggi, qualunque sia la lingua dell'app.
        for (name, accepted) in [("italiano", DeskTerms.it), ("inglese", DeskTerms.en)] {
            d.removeObject(forKey: DeskTermsRecord.key); DeskTermsRecord(store: d).accept(accepted); let r = DeskTermsRecord(store: d)
            check("condizioni: accettate in \(name) non si richiedono in nessuna lingua", r.last?["fingerprint"] == accepted.print && !r.needed)
        }
        d.removePersistentDomain(forName: name)
        check("condizioni: le due lingue hanno gli stessi punti", DeskTerms.it.points.count == DeskTerms.en.points.count && DeskTerms.it.print != DeskTerms.en.print)
    }
}
#endif
#endif
