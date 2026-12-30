import SwiftUI

// Che cosa può fare la tua IA: quattro aree per tre permessi, tutti spenti finché non li accende la persona.
// Prima di aprire una lettura si passa dall'avviso e, per Salute e Diario, dal testo del consenso, che viene dal nucleo.

/// I permessi letti e scritti dalla tabella. Li fa valere il server MCP (`permits.rs`): qui si scelgono soltanto.
@MainActor struct AIPermits {
    enum Op: String, CaseIterable, Identifiable {
        case read, write, delete
        var id: String { rawValue }
        var title: String { switch self { case .read: return "Leggere"; case .write: return "Aggiungere e modificare"; case .delete: return "Eliminare" } }
    }
    struct Area: Identifiable { let id: String, title: String }
    static let areas = [Area(id: "training", title: "Allenamento"), Area(id: "nutrition", title: "Nutrizione"), Area(id: "health", title: "Salute"), Area(id: "mind", title: "Diario")]

    let core: CoreStore
    static func key(_ area: String, _ op: Op) -> String { "mcp.allow.\(area)" + (op == .read ? "" : ".\(op.rawValue)") }
    /// Salute e Diario hanno un consenso proprio, per leggere e per scrivere.
    static func consent(_ area: String, _ op: Op) -> String? {
        switch area { case "health": return op == .read ? "ai_read" : "ai_write"; case "mind": return op == .read ? "mind_read" : "mind_write"; default: return nil }
    }

    /// Le caselle della tabella che dipendono da un consenso di Privacy; nullo per gli altri consensi.
    static func asks(_ purpose: String) -> [Ask]? {
        let l = areas.flatMap { a in Op.allCases.map { Ask(area: a.id, op: $0) } }.filter { consent($0.area, $0.op) == purpose }
        return l.isEmpty ? nil : l
    }

    private func granted(_ purpose: String) -> Bool { core.get("privacy.get")["choices"].array.contains { $0["purpose"].str == purpose && $0["granted"].bool } }
    private func on(_ area: String, _ op: Op) -> Bool { core.macBool(Self.key(area, op)) && (Self.consent(area, op).map(granted) ?? true) }

    /// Acceso davvero: collegamento, lettura dell'area, permesso e consenso.
    func has(_ area: String, _ op: Op) -> Bool { core.macBool("mcp.enabled") && on(area, .read) && (op == .read || on(area, op)) }
    /// Le aree che la tua IA può leggere.
    var open: [Area] { Self.areas.filter { has($0.id, .read) } }

    /// I testi da leggere prima di accendere: solo quelli a cui non è già stato detto sì.
    func texts(_ asked: [Ask]) -> [J] {
        var need = asked.compactMap { Self.consent($0.area, $0.op) }.filter { !granted($0) }
        if !need.isEmpty, !granted("notice") { need.insert("notice", at: 0) }
        return core.get("privacy.get")["choices"].array.filter { need.contains($0["purpose"].str) }
    }

    struct Ask: Hashable { let area: String, op: Op }

    @discardableResult func turnOn(_ asked: [Ask]) -> Bool {
        for c in texts(asked) where core.perform("privacy.set", ["purpose": c["purpose"].str, "granted": true]) == nil { return false }
        var v: [String: Any] = [:]
        // A collegamento spento possono esserci scelte di prima: si riparte da zero, altrimenti si riaccenderebbero da sole.
        if !core.macBool("mcp.enabled") { v = Self.allOff }
        v["mcp.enabled"] = "true"
        for a in asked { v[Self.key(a.area, a.op)] = "true" }
        return core.perform("settings.set_many", ["values": v]) != nil
    }
    func turnOff(_ area: String, _ op: Op) {
        var v: [String: Any] = [:]
        for o in op == .read ? Op.allCases : [op] { v[Self.key(area, o)] = "false" }
        guard core.perform("settings.set_many", ["values": v]) != nil else { return }
        // Il consenso segue la tabella: chi spegne «Leggere» lo ritira, chi non lascia scrivere né eliminare ritira l'altro.
        if let p = Self.consent(area, op), op == .read || !(core.macBool(Self.key(area, .write)) || core.macBool(Self.key(area, .delete))), granted(p) {
            core.perform("privacy.set", ["purpose": p, "granted": false])
        }
    }
    static var allOff: [String: Any] {
        areas.reduce(into: ["mcp.enabled": "false"]) { v, a in for o in Op.allCases { v[key(a.id, o)] = "false" } }
    }
}

/// La tabella: la stessa nel primo avvio e in Impostazioni.
struct MacPermitsTable: View {
    var row: CGFloat = 48
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var asking: AskSheet?
    private struct AskSheet: Identifiable { let asks: [AIPermits.Ask]; var id: String { asks.map { $0.area + $0.op.rawValue }.joined() } }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let p = AIPermits(core: core)
        VStack(alignment: .leading, spacing: 0) {
            Grid(horizontalSpacing: 12, verticalSpacing: 0) {
                GridRow {
                    Text("Area").frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(AIPermits.Op.allCases) { Text(L10n.s($0.title)).multilineTextAlignment(.center).frame(maxWidth: .infinity) }
                }.deskType(.note).foregroundStyle(t.sub).padding(.bottom, 10).accessibilityHidden(true)
                ForEach(AIPermits.areas) { a in
                    Rectangle().fill(t.rule).frame(height: 1).accessibilityHidden(true)
                    GridRow {
                        Text(L10n.s(a.title)).deskType(.body, .semibold).frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(AIPermits.Op.allCases) { op in
                            MoreSwitch(isOn: Binding(get: { p.has(a.id, op) }, set: { change(p, a.id, op, $0) }), label: "\(L10n.s(a.title)): \(L10n.s(op.title))")
                                .disabled(op != .read && !p.has(a.id, .read)).frame(maxWidth: .infinity)
                        }
                    }.frame(minHeight: row)
                }
            }
            Text("WellCraft chiede alla tua IA di mostrarti che cosa cambia e di aspettare il tuo sì. Ciò che elimina si può recuperare.")
                .deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
            Text("Può sbagliare e non sostituisce un professionista. Ciò che legge arriva al suo fornitore.")
                .deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            #if os(macOS)
            Text("Se serve, rilegge anche le altre conversazioni avute qui, comprese quelle con un altro programma: solo se toccano aree che può leggere.")
                .deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            #endif
        }
        .buttonStyle(.borderless)
        .sheet(item: $asking) { a in MacPermitAsk(asks: a.asks) { yes in if yes { p.turnOn(a.asks) }; asking = nil }.environmentObject(core) }
    }

    private func change(_ p: AIPermits, _ area: String, _ op: AIPermits.Op, _ on: Bool) {
        guard on else { p.turnOff(area, op); return }
        let ask = [AIPermits.Ask(area: area, op: op)]
        // L'avviso c'è a ogni lettura che si apre; per il resto si chiede solo se manca un consenso.
        if op == .read || !p.texts(ask).isEmpty { asking = .init(asks: ask) } else { p.turnOn(ask) }
    }
}

/// Avviso e, se servono, i testi dei consensi. Prima di «Attiva» non cambia niente.
struct MacPermitAsk: View {
    let asks: [AIPermits.Ask]
    let done: (Bool) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let texts = AIPermits(core: core).texts(asks)
        let names = AIPermits.areas.filter { a in asks.contains { $0.area == a.id } }.map { L10n.s($0.title) }.formatted(.list(type: .and).locale(L10n.locale))
        let reading = asks.contains { $0.op == .read }
        VStack(alignment: .leading, spacing: 14) {
            Text(reading ? L10n.s("Prima di attivarla") : L10n.s("Serve il tuo sì")).deskType(.big, .semibold).tracking(-0.4).accessibilityAddTraits(.isHeader)
            if reading {
                Text("Usa l'IA con attenzione. Può sbagliare e non sostituisce un personal trainer, un nutrizionista, un medico o uno psicologo. Se ti segue un professionista di fiducia, decidete insieme come usarla.")
                    .deskType(.body).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
            if !texts.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(texts, id: \.self) { c in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(L10n.s(c["title"].str)).deskType(.body, .semibold)
                                Text(L10n.s(c["text"].str)).deskType(.body).foregroundStyle(t.sub).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: texts.count > 1 ? 320 : 210).deskPanel()
            }
            HStack {
                Spacer()
                Button("Annulla") { done(false) }.keyboardShortcut(.cancelAction)
                Button(String(localized: "Attiva per \(names)")) { done(true) }.buttonStyle(.deskPrimary)
            }.padding(.top, 4)
        }.padding(26).frame(width: 540).deskSheet().foregroundStyle(t.ink)
    }
}
