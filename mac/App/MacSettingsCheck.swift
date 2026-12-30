#if DEBUG && os(macOS)
import SwiftUI
import AppKit

/// Impostazioni sul posto: `--desk-impostazioni`.
extension MacDeskCheck {
    private static func consent(_ p: String) -> J { core.get("privacy.get")["choices"].array.first { $0["purpose"].str == p } ?? J(nil) }

    static func settingsPlaces() async {
        nav.show(.moreHome); await wait(1); snap("impostazioni")
        for s in SettingsTile.allCases {
            let n = L10n.s(s.title), was = nav.view
            nav.open(s); await wait(0.9); snap("impostazioni-\(s.rawValue)")
            check("\(n): si apre nella pagina, senza finestre", DeskUnfold.shared.layers.count == 1 && nav.view == was && main?.attachedSheet == nil && has(String(localized: "Chiudi \(n)")))
            await press(String(localized: "Chiudi \(n)")); await wait(0.7); check("\(n): «Chiudi» torna com'era", DeskUnfold.shared.layers.isEmpty)
        }
        // Un'altra voce mentre una è aperta: ne resta una.
        nav.open(.about); await wait(0.8); nav.open(.privacy); await wait(0.9); check("ne resta aperta una sola", DeskUnfold.shared.layers.count == 1 && has("I tuoi dati"))
        await type("\u{1b}", 53); await wait(0.7); check("Esc chiude", DeskUnfold.shared.layers.isEmpty)
        // I passaggi interni restano nel riquadro.
        nav.open(.about); await wait(0.9)
        if elements().contains(where: { $0.label.contains("librer") && $0.enabled }) { await press("librer", exact: false); await wait(0.8); snap("impostazioni-passo"); check("un passo in più resta nel riquadro", DeskUnfold.shared.layers.count == 1 && nav.view == .moreHome) }
        DeskUnfold.shared.leave {}; await wait(0.7)

        // Nell'unione di Privacy non si perde niente: ogni consenso, la versione, le scelte fatte, la cancellazione.
        nav.open(.privacy); await wait(1)
        let texts = core.get("privacy.get")["choices"].array.filter { $0["kind"].str == "consent" && MoreConsentsBody.groups.flatMap(\.1).contains($0["purpose"].str) }
        for c in texts {
            let n = c["title"].str, start = String(c["text"].str.prefix(40))
            check("Privacy: «\(n)» è una riga, chiusa", has(n) && !has(start))
            await press(String(localized: "Leggi il testo: \(n)")); await wait(0.5); check("Privacy: «\(n)» si apre con il suo testo intero", has(c["text"].str))
            await press(String(localized: "Leggi il testo: \(n)")); await wait(0.4)
        }
        check("Privacy: c'è «Cancella tutto»", has("Cancella tutto")); snap("impostazioni-privacy-intera")
        await press("Cancella tutto"); await wait(0.6); snap("impostazioni-cancella")
        check("Cancella tutto: prima si spiega, e il secondo pulsante è spento", has("Cancellare tutto?") && !elements().contains { $0.label == "Cancella tutto" && $0.enabled })
        DeskUnfold.shared.leave {}; await wait(0.7)

        await samePermits()
        // Le pagine proprie.
        nav.show(.settings); await wait(1); snap("preferenze")
        main?.setContentSize(NSSize(width: 1000, height: 900)); await wait(1); snap("preferenze-stretta"); nav.show(.moreHome); await wait(1); snap("impostazioni-stretta")
        main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1)
    }

    /// Consenso e interruttore sono la stessa scelta; in un archivio dove si contraddicono vince il no.
    private static func samePermits() async {
        let p = AIPermits(core: core)
        func title(_ x: String) -> String { consent(x)["title"].str }
        func shownOn(_ x: String) -> Bool { elements().contains { $0.label.contains(title(x)) && ["1", "true", L10n.s("Attivo"), L10n.s("Acceso")].contains($0.value) } }
        core.perform("settings.set_many", ["values": AIPermits.allOff])
        for x in ["ai_write", "ai_read", "mind_write", "mind_read"] where consent(x)["granted"].bool { core.perform("privacy.set", ["purpose": x, "granted": false]) }
        core.perform("privacy.set", ["purpose": "notice", "granted": true])
        for (area, read, write) in [("health", "ai_read", "ai_write"), ("mind", "mind_read", "mind_write")] {
            nav.open(.privacy); await wait(1)
            await press(title(read)); await wait(0.6); snap("privacy-prima-del-si-\(area)")
            check("\(area): accendere mostra il testo e non dà ancora niente", has(consent(read)["text"].str) && has("Do il consenso") && !consent(read)["granted"].bool && !p.has(area, .read))
            await press("Non ora"); await wait(0.5); check("\(area): «Non ora» non cambia niente", !has("Do il consenso") && !consent(read)["granted"].bool)
            await press(title(read)); await wait(0.5); await press("Do il consenso"); await wait(0.6); check("\(area): acceso in Privacy, acceso nella tabella", p.has(area, .read) && consent(read)["granted"].bool)
            await press(title(write)); await wait(0.5); await press("Do il consenso"); await wait(0.6); check("\(area): scrivere, lo stesso", p.has(area, .write) && !p.has(area, .delete))
            p.turnOff(area, .read); await wait(0.6); check("\(area): spento nella tabella, spento in Privacy", !consent(read)["granted"].bool && !consent(write)["granted"].bool)
            p.turnOn([.init(area: area, op: .read), .init(area: area, op: .write), .init(area: area, op: .delete)]); await wait(0.6); check("\(area): acceso nella tabella, acceso in Privacy", consent(read)["granted"].bool && consent(write)["granted"].bool)
            await press(title(write)); await wait(0.6); check("\(area): togliere «scrivere» in Privacy toglie anche «Eliminare»", p.has(area, .read) && !p.has(area, .write) && !p.has(area, .delete))
            await press(title(read)); await wait(0.6); check("\(area): togliere «leggere» in Privacy spegne tutto", !p.has(area, .read) && !core.macBool(AIPermits.key(area, .read)))
            // Un archivio che si contraddice: consenso sì, tabella no.
            core.perform("privacy.set", ["purpose": read, "granted": true]); await wait(0.8); snap("contraddizione-consenso-\(area)")
            check("\(area): consenso sì e tabella no, vince il no", !p.has(area, .read) && !shownOn(read) && has("Hai dato il consenso, ma nella tabella è spento"))
            await press("Togli il consenso"); await wait(0.6); check("\(area): il consenso rimasto si può togliere", !consent(read)["granted"].bool)
            // E il contrario: tabella sì, consenso no.
            core.perform("settings.set_many", ["values": ["mcp.enabled": "true", AIPermits.key(area, .read): "true"]]); await wait(0.8); snap("contraddizione-tabella-\(area)")
            check("\(area): tabella sì e consenso no, vince il no", !p.has(area, .read) && !consent(read)["granted"].bool)
            core.perform("settings.set_many", ["values": AIPermits.allOff]); DeskUnfold.shared.leave {}; await wait(0.7)
        }
    }
}
#endif
