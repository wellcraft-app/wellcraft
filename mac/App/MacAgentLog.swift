import SwiftUI

// «Registro della tua IA»: le chiamate MCP e le voci scritte in Salute, in una tabella con filtri (righe di `AILog`).
// Da qui si annulla una voce scritta in Salute, dove il nucleo lo permette. Il registro delle chiamate salva ora, cliente, comando e riassunto («Lettura: …»,
// «Anteprima: …», «Modifica: …»): esito e latenza non ci sono, e le chiamate rifiutate non arrivano al registro.

enum DeskAgentKind: String, CaseIterable, Identifiable {
    case read, preview, write, other
    var id: String { rawValue }
    var title: String {
        switch self { case .read: return "Lettura"; case .preview: return "Anteprima"; case .write: return "Modifica"; case .other: return "Non classificata" }
    }
    var plural: String {
        switch self { case .read: return "Letture"; case .preview: return "Anteprime"; case .write: return "Modifiche"; case .other: return "Non classificate" }
    }
    /// Il riassunto senza il prefisso del tipo; se manca, il comando.
    func detail(_ l: J) -> String {
        let s = l["summary"].str
        let body = self == .other ? s : String(s.dropFirst(title.count + 2))
        return body.isEmpty ? l["command"].str : body
    }
}

enum DeskAgentLog {
    static func kind(_ l: J) -> DeskAgentKind {
        let s = l["summary"].str
        return [DeskAgentKind.read, .preview, .write].first { s.hasPrefix($0.title + ": ") } ?? .other
    }
    /// «17:05» oggi, «3 dic, 17:05» negli altri giorni.
    static func when(_ at: String, _ today: String) -> String {
        let day = String(at.prefix(10)), time = MacFmt.time(at)
        return day == today ? time : "\(MacFmt.date(day)), \(time)"
    }
}

#if DEBUG
/// Solo in Debug e solo con `--demo`: righe di registro inventate (`--mac-seed-log`) e una seduta aperta (`--mac-seed-workout`),
/// nel formato che scrive il server MCP. Servono alle catture e al collaudo.
@MainActor enum DeskSeed {
    static func run(_ core: CoreStore) {
        guard CraftLaunch.args.contains("--demo") else { return }
        if CraftLaunch.args.contains("--mac-seed-log"), core.get("settings.mcp_log.list").array.isEmpty {
            let d = core.today
            let rows: [(String, String, String, String)] = [
                (String(localized: "\(d)T17:05:12"), "Muse", "nutrition.diary.add", "Anteprima: Aggiunge una voce ai pasti"),
                (String(localized: "\(d)T17:04:40"), "Muse", "nutrition.diary.day", "Lettura: Diario di un giorno"),
                (String(localized: "\(d)T16:58:03"), "Claude", "training.next", "Lettura: Prossima seduta"),
                (String(localized: "\(d)T09:41:27"), "Muse", "nutrition.water.add", "Modifica: Aggiunge acqua al giorno"),
                (String(localized: "\(MacFmt.shift(d, days: -1))T21:10:00"), "Claude", "today.day", "Lettura: La giornata"),
            ]
            for r in rows { _ = core.perform("settings.mcp_log.add", ["at": r.0, "client": r.1, "command": r.2, "summary": r.3]) }
        }
        if CraftLaunch.args.contains("--mac-seed-workout"), core.get("training.workout.active").isNull {
            _ = core.perform("training.workout.start", ["name": L10n.s("Seduta libera di prova")])
        }
    }
}
#endif

struct MacAILogView: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var kind: DeskAgentKind?
    @State private var client: String?
    @State private var open: Set<Int> = []

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Tutto ciò che la tua IA ha letto o scritto, dal più recente. Con «Annulla» torna tutto com'era prima. Se dopo hai cambiato tu la voce, «Annulla» non compare: la correggi dalla sua pagina.")
                    .deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                switch DeskRead.get(core, "log", "settings.mcp_log.list") {
                case .failure(let f):
                    MacCard { DeskReadError(what: "il registro", failure: f) { DeskRead.retry(core, "log") } }
                case .success(let all):
                    let rows = AILog.rows(core, calls: all.array)
                    if rows.isEmpty {
                        MacCard {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Registro vuoto").deskType(.head, .semibold)
                                Text("Quando la tua IA legge o scrive qualcosa, lo trovi qui: chi, che cosa e quando.")
                                    .deskType(.body).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    } else {
                        counts(rows, t)
                        filters(rows, t)
                        table(rows.filter { (kind == nil || DeskAgentLog.kind($0) == kind) && (client == nil || $0["client"].str == client) }, t)
                    }
                }
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: conteggi di oggi
    private func counts(_ rows: [J], _ t: CraftTheme) -> some View {
        let today = rows.filter { $0["at"].str.hasPrefix(core.today) }
        let n = { (k: DeskAgentKind) in today.filter { DeskAgentLog.kind($0) == k }.count }
        return MacCard {
            HStack(alignment: .top, spacing: 32) {
                stat("\(today.count)", today.count == 1 ? L10n.s("chiamata oggi") : L10n.s("chiamate oggi"), t)
                stat("\(n(.read))", n(.read) == 1 ? "lettura" : "letture", t)
                stat("\(n(.preview))", n(.preview) == 1 ? "anteprima" : "anteprime", t)
                stat("\(n(.write))", n(.write) == 1 ? "modifica" : "modifiche", t)
                Spacer(minLength: 0)
            }
            Text("In tutto il registro: \(rows.count) \(rows.count == 1 ? L10n.s("chiamata") : L10n.s("chiamate")).").deskType(.note).foregroundStyle(t.sub)
        }
    }
    private func stat(_ value: String, _ label: String, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L10n.s(value)).deskType(.big, .semibold).monospacedDigit()
            Text(L10n.s(label)).deskType(.note).foregroundStyle(t.sub)
        }.accessibilityElement(children: .combine)
    }

    // MARK: filtri
    private func filters(_ rows: [J], _ t: CraftTheme) -> some View {
        let clients = Array(Set(rows.map { $0["client"].str })).sorted()
        return HStack(spacing: 8) {
            chip("Tutte", kind == nil, t) { kind = nil }
            ForEach([DeskAgentKind.read, .preview, .write]) { k in chip(k.plural, kind == k, t) { kind = kind == k ? nil : k } }
            Spacer(minLength: 8)
            if clients.count > 1 {
                Menu {
                    Button("Tutti") { client = nil }
                    ForEach(clients, id: \.self) { c in Button(L10n.s(c)) { client = c } }
                } label: { Text(L10n.s(client.map { String(localized: "Chi: \($0)") } ?? L10n.s("Chi: tutti"))).deskType(.note) }
                    .menuStyle(.button).buttonStyle(.desk).fixedSize().accessibilityLabel("Filtra per chi ha chiamato")
            }
        }
    }
    private func chip(_ title: String, _ on: Bool, _ t: CraftTheme, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(L10n.s(title)).deskType(.note, on ? .semibold : .regular)
                .foregroundStyle(on ? t.onAction : t.ink).padding(.horizontal, 14).frame(minHeight: 28)
                .background { if on { Capsule().fill(t.action) } else { Capsule().fill(t.surface).overlay(Capsule().stroke(t.rule)) } }
                .contentShape(Capsule())
        }.buttonStyle(CraftPressStyle()).accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: tabella
    private func table(_ rows: [J], _ t: CraftTheme) -> some View {
        MacCard {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    head("ORA", 110); head("CHE COSA", nil); head("TIPO", 110); head("CHI", 120)
                    Color.clear.frame(width: 96)
                }.padding(.bottom, 8)
                if rows.isEmpty {
                    Text("Nessuna chiamata con questi filtri.").deskType(.body).foregroundStyle(t.sub).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { i, l in
                    Rectangle().fill(t.rule).frame(height: 1)
                    row(l, i, t)
                }
            }
        }
    }
    private func head(_ s: String, _ w: CGFloat?) -> some View {
        Text(L10n.s(s)).deskType(.note, .medium).foregroundStyle(DeskSub()).tracking(0.4)
            .frame(width: w, alignment: .leading).frame(maxWidth: w == nil ? .infinity : w, alignment: .leading)
    }
    private func row(_ l: J, _ index: Int, _ t: CraftTheme) -> some View {
        let id = l["id"].int ?? -index - 1, k = DeskAgentLog.kind(l), shown = open.contains(id)
        let when = DeskAgentLog.when(l["at"].str, core.today)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
            Button { if shown { open.remove(id) } else { open.insert(id) } } label: {
                HStack(spacing: 12) {
                    Text(L10n.s(when)).deskType(.note).monospacedDigit().foregroundStyle(t.sub).frame(width: 110, alignment: .leading)
                    Text(l["title"].string ?? k.detail(l)).deskType(.body).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    Text(L10n.s(k.title)).deskType(.note, k == .write ? .semibold : .regular).frame(width: 110, alignment: .leading)
                    Text(L10n.s(l["client"].str)).deskType(.note).foregroundStyle(t.sub).lineLimit(1).frame(width: 120, alignment: .leading)
                    CraftIcon(name: "chev", size: 14).rotationEffect(.degrees(shown ? 90 : 0)).foregroundStyle(t.sub).frame(width: 16).accessibilityHidden(true)
                }.frame(minHeight: 36).contentShape(Rectangle())
            }
            .buttonStyle(CraftPressStyle(scale: 1))
            .accessibilityLabel("\(when), \(l["title"].string ?? k.detail(l)), \(k.title), \(l["client"].str)")
            .accessibilityHint(L10n.s(shown ? L10n.s("Nasconde il dettaglio") : L10n.s("Mostra il dettaglio")))
                // Il posto resta anche senza «Annulla»: le colonne stanno sotto i loro titoli.
                HStack(spacing: 0) { Spacer(minLength: 0); AIUndoButton(row: l).buttonStyle(.deskLink) }.frame(width: 68)
            }
            if shown {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.s(k.detail(l))).deskType(.body).fixedSize(horizontal: false, vertical: true)
                    Text("\(MacFmt.date(String(l["at"].str.prefix(10)))) alle \(String(l["at"].str.dropFirst(11).prefix(8))) · comando \(l["command"].str) · \(l["client"].str)")
                        .deskType(.note).foregroundStyle(t.sub).textSelection(.enabled)
                }.padding(.leading, 122).padding(.bottom, 10).padding(.trailing, 28)
            }
        }
    }
}
