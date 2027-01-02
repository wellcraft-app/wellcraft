#if os(macOS) || !WC_STORE
import SwiftUI

// Consensi: scegliere cosa vede un professionista, firma dimostrativa locale, registro con data e ora, revoca con conferma.
// La firma con codice via email e gli accessi del professionista dipendono da un servizio esterno non deciso (specifica, (c)):
// qui c'è tutto il lato app, il registro mostra ciò che la persona fa.

/// Bozza delle scelte non ancora firmate. Voci e documenti restano anche chiudendo l'app, solo su questo dispositivo
/// (preferenze locali, fuori dalla sincronizzazione e dal collegamento MCP). La spunta dell'informativa e la firma no:
/// quelle si rifanno. Con `--demo` non si scrive nulla.
@MainActor
final class HealthConsentDraft: ObservableObject {
    static let shared = HealthConsentDraft()
    @Published var scopes: [Int: Set<String>] = [:] { didSet { keep() } }
    @Published var docs: [Int: Set<Int>] = [:] { didSet { identify(); keep() } }
    @Published var read: Set<Int> = []
    @Published var strokes: [Int: [[CGPoint]]] = [:]

    /// `who` è l'identità del consenso, `docs` quelle dei documenti: mai i numeri, che l'archivio riusa dopo un'eliminazione.
    private struct Saved: Codable { var who: String; var scopes: [String]?; var docs: [String]? }
    private static let key = "health.consent.drafts"
    private static var persists: Bool { !CraftLaunch.args.contains("--demo") }
    /// Consenso → identità, per accorgersi che lo stesso numero ora è di un altro.
    private var who: [Int: String] = [:]
    /// Consenso → documento scelto → identità al momento della scelta.
    private var chosen: [Int: [Int: String]] = [:]
    private var restoring = false

    /// «Cancella tutto»: via anche le bozze, in memoria e nelle preferenze.
    static func forgetAll() {
        let d = shared
        d.restoring = true
        d.scopes = [:]; d.docs = [:]; d.read = []; d.strokes = [:]; d.who = [:]; d.chosen = [:]
        d.restoring = false
        if persists { UserDefaults.standard.removeObject(forKey: key) }
    }

    func clear(_ id: Int) { scopes[id] = nil; docs[id] = nil; read.remove(id); strokes[id] = nil }

    private static func identity(_ row: J, _ fallback: String...) -> String {
        row["gid"].str.isEmpty ? fallback.joined(separator: "|") : row["gid"].str
    }
    /// Numero → identità dei documenti che ci sono adesso; `nil` se la lettura non riesce.
    private static func documents(_ core: CoreStore) -> [Int: String]? {
        let list = core.get("health.documents.list")
        guard !list.isNull else { return nil }
        return Dictionary(list.array.compactMap { d in d["id"].int.map { ($0, identity(d, d["title"].str, d["date"].str, d["created_at"].str)) } }, uniquingKeysWith: { a, _ in a })
    }

    /// Allinea la bozza di questo consenso all'archivio: la prima volta riprende quella salvata, poi toglie i documenti
    /// eliminati, anche se il loro numero è passato a un documento nuovo.
    func restore(_ c: J, core: CoreStore) {
        guard let id = c["id"].int else { return }
        let consent = Self.identity(c, c["counterpart"].str)
        let now = Self.documents(core)
        restoring = true
        if who[id] != consent {
            if who[id] != nil { clear(id) }
            who[id] = consent
            if Self.persists, c["status"].str != "signed", let s = Self.stored()[String(id)], s.who == consent {
                if scopes[id] == nil, let v = s.scopes { scopes[id] = Set(v) }
                if docs[id] == nil, let v = s.docs, let now {
                    let found = now.filter { v.contains($0.value) }
                    chosen[id] = found
                    docs[id] = Set(found.keys)
                    if found.isEmpty, !v.isEmpty { scopes[id]?.remove("documents") }
                }
            }
        } else if let now, let picked = docs[id] {
            let alive = picked.filter { now[$0] != nil && now[$0] == chosen[id]?[$0] }
            if alive != picked {
                docs[id] = alive
                if alive.isEmpty { scopes[id]?.remove("documents") }
            }
        }
        restoring = false
        keep()
    }

    /// Segna l'identità dei documenti appena scelti.
    private func identify() {
        guard docs.contains(where: { id, picked in picked != Set((chosen[id] ?? [:]).keys) }) || chosen.contains(where: { docs[$0.key] == nil }) else { return }
        let now = Self.documents(CoreStore.shared) ?? [:]
        chosen = docs.reduce(into: [:]) { out, e in
            out[e.key] = e.value.reduce(into: [:]) { m, d in m[d] = chosen[e.key]?[d] ?? now[d] }
        }
    }

    private static func stored() -> [String: Saved] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Saved].self, from: $0) } ?? [:]
    }
    private func keep() {
        guard Self.persists, !restoring else { return }
        var all = Self.stored()
        for (id, name) in who {
            let s = Saved(who: name, scopes: scopes[id].map { $0.sorted() }, docs: docs[id].map { d in d.compactMap { chosen[id]?[$0] }.sorted() })
            all[String(id)] = s.scopes == nil && s.docs == nil ? nil : s
        }
        if let d = try? JSONEncoder().encode(all) { UserDefaults.standard.set(d, forKey: Self.key) }
    }
}

enum HealthConsentText {
    static func csv(_ s: Set<String>) -> String { HealthKinds.scopes.map(\.id).filter { s.contains($0) }.joined(separator: ",") }
    static func set(_ csv: String) -> Set<String> { Set(csv.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }) }
    static func ids(_ csv: String) -> Set<Int> { Set(csv.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }) }
    static func idsCSV(_ s: Set<Int>) -> String { s.sorted().map(String.init).joined(separator: ",") }
    static func who(_ c: J) -> String { c["role"].str.isEmpty ? c["counterpart"].str : "\(c["counterpart"].str) · \(c["role"].str)" }
    static func count(_ n: Int) -> String { n == 1 ? "1 voce" : "\(n) voci" }
    /// «peso e misure, il diario alimentare e il documento scelto»
    static func visible(_ scopes: Set<String>, docs: Int) -> String {
        var parts: [String] = []
        if scopes.contains("measures") { parts.append("peso"); parts.append("misure") }
        if scopes.contains("diary") { parts.append("il diario alimentare") }
        if scopes.contains("training") { parts.append("gli allenamenti") }
        if scopes.contains("documents") { parts.append(docs == 1 ? L10n.s("il documento scelto") : "i documenti scelti") }
        if parts.count <= 1 { return parts.first ?? "nulla" }
        return parts.dropLast().joined(separator: ", ") + " e " + parts.last!
    }
    /// Un invio senza destinatario: si salva nella lingua che l'app aveva allora.
    static func nobody(_ who: String) -> Bool { ["", "Copia inviata", "Copy sent"].contains(who) }
    /// Il destinatario com'è da leggere: «Copia inviata» nella lingua di adesso, i nomi come sono scritti.
    static func recipient(_ who: String) -> String { nobody(who) ? L10n.s("Copia inviata") : who }
    /// Voce del registro degli accessi (health.access_log): titolo e riga con data e ora.
    /// `withWho` per il registro completo, dove le voci di più destinatari stanno insieme.
    static func access(_ e: J, withWho: Bool) -> (String, String) {
        let when = HealthFmt.eventTime(e["at"].string)
        let who = e["who"].str
        let what = e["what"].str
        let detail = e["detail"].str
        func line(_ parts: String...) -> String { parts.filter { !$0.isEmpty }.joined(separator: " · ") }
        switch e["event"].str {
        case "consent_signed":
            return (withWho ? String(localized: "Hai dato accesso a \(who)") : L10n.s("Hai firmato e attivato"), line(when, withWho ? what : "", detail))
        case "consent_changed":
            return (withWho ? String(localized: "Hai cambiato ciò che vede \(who)") : L10n.s("Hai cambiato le voci visibili"), line(when, what))
        case "consent_revoked":
            return (withWho ? String(localized: "Hai revocato l’accesso a \(who)") : L10n.s("Hai revocato l’accesso"), line(when, withWho ? what : ""))
        case "document_shared":
            return (nobody(who) ? String(localized: "Hai inviato «\(what)»") : String(localized: "Hai inviato «\(what)» a \(who)"), line(when, L10n.s(detail)))
        case "share_revoked":
            return (nobody(who) ? String(localized: "Hai revocato «\(what)»") : String(localized: "Hai revocato «\(what)» a \(who)"), when)
        case "pdf_exported":
            return (String(localized: "Hai esportato «\(what)»"), line(when, detail))
        default:
            return (what.isEmpty ? e["event"].str : what, when)
        }
    }
    static func event(_ e: J) -> (String, String)? {
        let when = HealthFmt.eventTime(e["at"].string)
        switch e["event"].str {
        case "signed": return ("Hai firmato e attivato", [when, e["detail"].str.components(separatedBy: " · ").last ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
        case "scopes": return ("Hai cambiato le voci visibili", when)
        case "revoked": return ("Hai revocato l’accesso", when)
        case "viewed": return (e["detail"].str.isEmpty ? L10n.s("Accesso del professionista") : e["detail"].str, when)
        default: return nil
        }
    }
}

// MARK: - s8 / s8c Consensi

struct HealthConsentsScreen: View {
    /// «<consenso>» oppure «<consenso>+<documento>» (da «Condividi › Accesso»).
    let arg: String?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @ObservedObject private var draft = HealthConsentDraft.shared
    @Environment(\.colorScheme) private var scheme
    @State private var preselected = false
    @State private var showPolicy = false
    @State private var error: String?

    private var routeIDs: (Int?, Int?) {
        let parts = (arg ?? "").split(separator: "+").map { Int($0) }
        return (parts.first ?? nil, parts.count > 1 ? parts[1] : nil)
    }

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        let list = core.get("health.consents.list").array
        let cid = routeIDs.0 ?? list.first?["id"].int
        if CraftStore.hidesUnfinished {
            // Prima versione: niente consensi nuovi. A chi ne ha uno attivo resta solo il modo di revocarlo.
            let active = list.filter { $0["status"].str == "signed" }
            HealthPage(title: "Consensi") {
                if active.isEmpty { HealthEmptyCard(title: "Nessun accesso attivo", text: "Nessuno vede i tuoi dati.", icon: "shield") }
                ForEach(active) { c in
                    HealthCard { HealthRows { HealthRow(icon: "user", title: HealthConsentText.who(c), sub: String(localized: "Accesso attivo dal \(HealthFmt.dayMonth(c["signed_at"].string))"), trailing: .none) } }
                    HealthCTA(title: "Revoca l’accesso", kind: .danger, top: 0) { router.show("s8d:\(c["id"].int ?? 0)") }
                }
            }
        } else if list.isEmpty || cid == nil {
            HealthPage(title: "Consensi", trailingIcon: "plus", trailingAction: { router.show("s8n") }) {
                HealthEmptyCard(title: "Nessun consenso", text: "Quando un professionista chiede di vedere i tuoi dati, scegli tu cosa e firmi qui. Puoi revocare quando vuoi.", icon: "shield") {
                    HealthCTA(title: "Nuovo consenso", icon: "plus", top: 18) { router.show("s8n") }
                }
                let n = core.get("health.access_log.list").array.count
                if n > 0 {
                    HealthCard { HealthRows { HealthRow(icon: "list", title: "Registro degli accessi", sub: HealthConsentText.count(n), trailing: .chevron) { router.open("s8r") } } }
                }
            }
        } else {
            content(list, cid ?? 0, p)
        }
    }

    @ViewBuilder private func content(_ list: [J], _ cid: Int, _ p: HealthPalette) -> some View {
        let c = core.get("health.consents.get", ["id": cid])
        let signed = c["status"].str == "signed"
        let revoked = c["status"].str == "revoked"
        let saved = HealthConsentText.set(c["scopes"].str)
        let savedDocs = HealthConsentText.ids(c["doc_ids"].str)
        let scopes = signed ? saved : (draft.scopes[cid] ?? saved)
        let docs = signed ? savedDocs : (draft.docs[cid] ?? savedDocs)
        let log = core.get("health.access_log.list", ["who": c["counterpart"].str]).array.map { ($0, HealthConsentText.access($0, withWho: false)) }
        let total = core.get("health.access_log.list").array.count
        HealthPage(title: "Consensi", trailingIcon: "plus", trailingAction: { router.show("s8n") },
                   dock: signed ? nil : HealthDock(title: "Firma e attiva", icon: "sign", enabled: !scopes.isEmpty) { router.show("s8b:\(cid)") }) {
            who(list, c, signed: signed, revoked: revoked, scopes: scopes, p)
            HealthCard {
                HealthRows {
                    ForEach(HealthKinds.scopes, id: \.id) { s in
                        let on = scopes.contains(s.id)
                        HealthRow(icon: s.icon, title: s.label,
                                  sub: s.id == "documents" ? (docs.isEmpty ? L10n.s("Nessun documento") : docs.count == 1 ? "1 documento" : String(localized: "\(docs.count) documenti")) : nil,
                                  trailing: .view(AnyView(HealthSwitch(isOn: Binding(get: { on }, set: { toggle(s.id, $0, cid, scopes, docs, signed) }), label: s.label))),
                                  action: s.id == "documents" && on ? { router.show("s8e:\(cid)") } : nil)
                    }
                }
            }
            HealthCard {
                HealthRows {
                    HealthRow(icon: "info", title: String(localized: "Informativa dello \(c["counterpart"].str)"), sub: String(localized: "Versione \(c["policy_version"].int ?? 1)"), trailing: .value("Leggi")) { showPolicy = true }
                    if !signed {
                        HealthRow(icon: "list", title: "Registro degli accessi", sub: log.isEmpty ? L10n.s("Nessun accesso") : HealthConsentText.count(log.count), trailing: .chevron) { router.open("s8r") }
                    }
                }
            }
            if signed || (!log.isEmpty) {
                HealthCard {
                    VStack(spacing: 0) {
                        HealthCardHead(title: "Registro degli accessi", count: HealthConsentText.count(log.count))
                        HealthRows {
                            ForEach(Array(log.enumerated()), id: \.offset) { _, e in
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(L10n.s(e.1.0)).healthFont(15, .semibold)
                                    Text(L10n.s(e.1.1)).healthFont(13).foregroundStyle(p.sub)
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 7).frame(minHeight: 56)
                            }
                            if total > log.count {
                                HealthRow(title: "Tutto il registro", sub: HealthConsentText.count(total), trailing: .chevron, emphasis: true) { router.open("s8r") }
                            }
                        }
                    }
                }
            }
            if let error { Text(L10n.s(error)).healthFont(13).foregroundStyle(p.danger).padding(.horizontal, 6) }
            if signed {
                HealthCTA(title: "Revoca l’accesso", kind: .danger, top: 6) { router.show("s8d:\(cid)") }
            } else if scopes.isEmpty {
                HealthFoot(text: "Scegli almeno una voce.")
            } else if revoked {
                HealthFoot(text: String(localized: "Accesso revocato il \(HealthFmt.eventTime(c["revoked_at"].string)). Per riattivarlo firma di nuovo."))
            }
        }
        .sheet(isPresented: $showPolicy) {
            HealthSheetBody(title: "Informativa", onClose: { showPolicy = false }) {
                HealthCard { Text(L10n.s(c["text"].str)).healthFont(15).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                HealthFoot(text: "Testo di prova: nessun dato reale.")
            }.presentationDetents([.medium, .large])
        }
        .onAppear { draft.restore(c, core: core); if c["status"].str != "signed" { applyPreselection(cid) } }
        .onChange(of: cid) { draft.restore(c, core: core) }
        .onChange(of: core.revision) { draft.restore(core.get("health.consents.get", ["id": cid]), core: core) }
    }

    private func who(_ list: [J], _ c: J, signed: Bool, revoked: Bool, scopes: Set<String>, _ p: HealthPalette) -> some View {
        let sub = signed ? String(localized: "Vede \(HealthConsentText.count(scopes.count)), dal \(HealthFmt.dayMonth(c["signed_at"].string))") : revoked ? L10n.s("Accesso revocato") : L10n.s("Non vede nulla")
        let card = HealthCard {
            HealthRows { HealthRow(icon: "user", title: HealthConsentText.who(c), sub: sub, trailing: list.count > 1 ? .chevron : .none) }
        }
        return Group {
            if list.count > 1 {
                Menu {
                    ForEach(list) { o in Button(L10n.s(HealthConsentText.who(o))) { router.path.removeAll { $0.screen.hasPrefix("s8") }; router.open("s8:\(o["id"].int ?? 0)") } }
                } label: { card }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            } else { card }
        }
    }

    private func applyPreselection(_ cid: Int) {
        guard !preselected, let doc = routeIDs.1 else { return }
        preselected = true
        draft.scopes[cid, default: []].insert("documents")
        draft.docs[cid, default: []].insert(doc)
    }

    private func toggle(_ id: String, _ on: Bool, _ cid: Int, _ scopes: Set<String>, _ docs: Set<Int>, _ signed: Bool) {
        var s = scopes
        if on { s.insert(id) } else { s.remove(id) }
        var d = docs
        if id == "documents" && !on { d = [] }
        if signed {
            if s.isEmpty { error = "Lascia almeno una voce, oppure revoca l’accesso."; return }
            error = nil
            core.perform("health.consents.set_scopes", ["id": cid, "scopes": HealthConsentText.csv(s), "doc_ids": HealthConsentText.idsCSV(d), "at": HealthFmt.nowISO(core)])
        } else {
            draft.scopes[cid] = s; draft.docs[cid] = d
        }
        if id == "documents" && on && d.isEmpty { router.show("s8e:\(cid)") }
    }
}

// MARK: - s8r Registro degli accessi

/// Tutto ciò che è uscito dal telefono (consensi, copie, PDF) e ogni revoca, con data e ora.
/// È il registro del dispositivo: gli accessi dal lato dello studio non passano di qui.
struct HealthAccessLogScreen: View {
    @EnvironmentObject private var core: CoreStore

    var body: some View {
        let log = core.get("health.access_log.list").array
        HealthPage(title: "Registro degli accessi") {
            if log.isEmpty {
                HealthEmptyCard(title: "Nessun accesso", text: "Qui compaiono i consensi firmati, i documenti e i PDF che invii, e le revoche.", icon: "list")
            } else {
                HealthCard {
                    VStack(spacing: 0) {
                        HealthCardHead(title: "Sul telefono", count: HealthConsentText.count(log.count))
                        HealthRows {
                            ForEach(log) { e in
                                let t = HealthConsentText.access(e, withWho: true)
                                HealthRow(title: t.0, sub: t.1)
                            }
                        }
                    }
                }
            }
            HealthFoot(text: "Registra ciò che esce dal telefono e le revoche. Una copia inviata non si può ritirare.")
        }
    }
}

// MARK: - s8e Documenti scelti

struct HealthConsentDocsScreen: View {
    let routeID: String
    let consentID: Int?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @ObservedObject private var draft = HealthConsentDraft.shared
    @Environment(\.colorScheme) private var scheme
    @State private var chosen: Set<Int> = []
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        let cid = consentID ?? core.get("health.consents.list").array.first?["id"].int ?? 0
        let c = core.get("health.consents.get", ["id": cid])
        let docs = core.get("health.documents.list").array
        HealthSheetHost(routeID, parent: { HealthConsentsScreen(arg: "\(cid)") }) {
            HealthSheetBody(title: "Documenti scelti", onClose: { healthClose(router) }) {
                if docs.isEmpty {
                    HealthEmptyCard(title: "Nessun documento", text: "Importa un documento, poi scegli quali far vedere.") {
                        HealthCTA(title: "Importa un documento", kind: .alt, top: 18) { router.sheet = nil; router.show("s2c") }
                    }
                } else {
                    HealthCard {
                        HealthRows {
                            ForEach(docs) { d in
                                let id = d["id"].int ?? 0
                                HealthRow(icon: HealthKinds.documentIcon(kind: d["kind"].str, title: d["title"].str), title: d["title"].str,
                                          sub: "\(HealthFmt.long(d["date"].string)) · \(d["kind"].str)", trailing: .view(AnyView(HealthPick(on: chosen.contains(id))))) {
                                    error = nil
                                    if chosen.contains(id) { chosen.remove(id) } else { chosen.insert(id) }
                                }
                            }
                        }
                    }
                    if let error { Text(L10n.s(error)).healthFont(13).foregroundStyle(HealthPalette(dark: scheme == .dark).danger).padding(.horizontal, 6) }
                    HealthCTA(title: "Fatto", top: 2) { apply(cid, c) }
                    HealthFoot(text: footer(c))
                }
            }
        }.onAppear {
            guard !loaded else { return }
            loaded = true
            draft.restore(c, core: core)
            chosen = c["status"].str == "signed" ? HealthConsentText.ids(c["doc_ids"].str) : (draft.docs[cid] ?? HealthConsentText.ids(c["doc_ids"].str))
        }
    }

    /// Con nessun documento scelto dice che cosa succede toccando «Fatto».
    private func footer(_ c: J) -> String {
        let who = c["counterpart"].str
        guard chosen.isEmpty else { return String(localized: "\(who) vede solo questi documenti.") }
        return "Per non far vedere documenti, spegni «Documenti scelti» nel consenso."
    }

    private func apply(_ cid: Int, _ c: J) {
        if chosen.isEmpty { error = "Scegli almeno un documento"; return }
        if c["status"].str == "signed" {
            var scopes = HealthConsentText.set(c["scopes"].str)
            if chosen.isEmpty { scopes.remove("documents") } else { scopes.insert("documents") }
            if scopes.isEmpty { error = "Lascia almeno un documento, oppure revoca l’accesso."; return }
            core.perform("health.consents.set_scopes", ["id": cid, "scopes": HealthConsentText.csv(scopes), "doc_ids": HealthConsentText.idsCSV(chosen), "at": HealthFmt.nowISO(core)])
        } else {
            draft.docs[cid] = chosen
            var s = draft.scopes[cid] ?? HealthConsentText.set(c["scopes"].str)
            if chosen.isEmpty { s.remove("documents") } else { s.insert("documents") }
            draft.scopes[cid] = s
            core.refresh()
        }
        healthClose(router)
    }
}

// MARK: - s8b Firma

struct HealthSignScreen: View {
    let routeID: String
    let consentID: Int?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @ObservedObject private var draft = HealthConsentDraft.shared
    @Environment(\.colorScheme) private var scheme
    @State private var showPolicy = false
    @State private var error: String?

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        let cid = consentID ?? core.get("health.consents.list").array.first?["id"].int ?? 0
        let c = core.get("health.consents.get", ["id": cid])
        let scopes = draft.scopes[cid] ?? HealthConsentText.set(c["scopes"].str)
        let docIDs = draft.docs[cid] ?? HealthConsentText.ids(c["doc_ids"].str)
        let docs = core.get("health.documents.list").array.filter { docIDs.contains($0["id"].int ?? -1) }
        let strokes = draft.strokes[cid] ?? []
        let ok = draft.read.contains(cid) && !strokes.isEmpty && !scopes.isEmpty
        HealthSheetHost(routeID, parent: { HealthConsentsScreen(arg: "\(cid)") }) {
            HealthSheetBody(title: "Firma il consenso", onClose: { healthClose(router) }) {
                HealthLabel(text: String(localized: "\(c["counterpart"].str) potrà vedere"))
                HealthCard {
                    HealthRows {
                        ForEach(HealthKinds.scopes.filter { scopes.contains($0.id) && $0.id != "documents" }, id: \.id) { s in
                            HealthRow(icon: s.icon, title: s.label, sub: s.id == "training" ? L10n.s("Anche quelli che aggiungerai") : L10n.s("Anche quelle che aggiungerai"))
                        }
                        ForEach(docs) { d in
                            HealthRow(icon: "doc", title: d["title"].str, sub: "\(d["kind"].str) del \(HealthFmt.long(d["date"].string))")
                        }
                    }
                }
                HealthCard {
                    HealthRows {
                        HealthRow(icon: "info", title: String(localized: "Informativa dello \(c["counterpart"].str)"), sub: String(localized: "Versione \(c["policy_version"].int ?? 1)"), trailing: .value("Leggi")) { showPolicy = true }
                        HealthRow(title: "Ho letto l’informativa", trailing: .view(AnyView(HealthPick(on: draft.read.contains(cid)))), emphasis: true) {
                            if draft.read.contains(cid) { draft.read.remove(cid) } else { draft.read.insert(cid) }
                        }
                    }
                }
                HStack {
                    HealthLabel(text: "Firma con il dito")
                    Spacer()
                    if !strokes.isEmpty {
                        Button("Cancella") { draft.strokes[cid] = [] }.healthFont(13, .semibold).buttonStyle(CraftPressStyle(scale: 1)).foregroundStyle(p.ink).frame(minHeight: 44).padding(.trailing, 6)
                    }
                }.padding(.bottom, -6)
                HealthCard { HealthSignaturePad(strokes: Binding(get: { draft.strokes[cid] ?? [] }, set: { draft.strokes[cid] = $0 })) }
                if let error { Text(L10n.s(error)).healthFont(13).foregroundStyle(p.danger).padding(.horizontal, 6) }
                HealthCTA(title: "Firma e attiva", icon: "sign", enabled: ok, top: 2) { sign(cid, scopes, docIDs, strokes) }
                HealthFoot(text: "Puoi revocare quando vuoi.")
            }
        }.sheet(isPresented: $showPolicy) {
            HealthSheetBody(title: "Informativa", onClose: { showPolicy = false }) {
                HealthCard { Text(L10n.s(c["text"].str)).healthFont(15).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                HealthFoot(text: "Testo di prova: nessun dato reale.")
            }.presentationDetents([.medium, .large])
        }
        .onAppear { draft.restore(c, core: core) }
        .onChange(of: core.revision) { draft.restore(core.get("health.consents.get", ["id": cid]), core: core) }
    }

    private func sign(_ cid: Int, _ scopes: Set<String>, _ docs: Set<Int>, _ strokes: [[CGPoint]]) {
        let json = (try? JSONSerialization.data(withJSONObject: strokes.map { $0.map { [Double($0.x), Double($0.y)] } })).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        do {
            try core.run("health.consents.sign", ["id": cid, "scopes": HealthConsentText.csv(scopes), "doc_ids": HealthConsentText.idsCSV(docs), "signature": json, "at": HealthFmt.nowISO(core)])
            draft.clear(cid)
            healthClose(router)
        } catch let e as CoreFailure { error = e.message } catch { self.error = error.localizedDescription }
    }
}

/// Riquadro di firma (.pad): tratti normalizzati 0…1, così la firma si ridisegna a qualunque misura.
struct HealthSignaturePad: View {
    @Binding var strokes: [[CGPoint]]
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        GeometryReader { g in
            ZStack {
                Rectangle().fill(p.edge.opacity(0.7)).frame(height: 1).padding(.horizontal, 22).position(x: g.size.width / 2, y: g.size.height - 16)
                Canvas { ctx, size in
                    for s in strokes where s.count > 0 {
                        var path = Path()
                        path.move(to: CGPoint(x: s[0].x * size.width, y: s[0].y * size.height))
                        for pt in s.dropFirst() { path.addLine(to: CGPoint(x: pt.x * size.width, y: pt.y * size.height)) }
                        if s.count == 1 { path.addLine(to: CGPoint(x: s[0].x * size.width + 0.1, y: s[0].y * size.height)) }
                        ctx.stroke(path, with: .color(p.ink), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    }
                }
            }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let pt = CGPoint(x: min(max(v.location.x / g.size.width, 0), 1), y: min(max(v.location.y / g.size.height, 0), 1))
                if v.translation == .zero || strokes.isEmpty && true { if v.translation == .zero { strokes.append([pt]); return } }
                if strokes.isEmpty { strokes.append([pt]) } else { strokes[strokes.count - 1].append(pt) }
            })
        }.frame(height: 104).accessibilityLabel("Riquadro di firma").accessibilityHint("Con VoiceOver tocca due volte e tieni premuto, poi disegna la firma").accessibilityAddTraits(.allowsDirectInteraction)
    }
}

// MARK: - s8d Conferma della revoca

struct HealthRevokeScreen: View {
    let routeID: String
    let consentID: Int?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var failed: HealthFailed?

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        let cid = consentID ?? core.get("health.consents.list").array.first(where: { $0["status"].str == "signed" })?["id"].int ?? core.get("health.consents.list").array.first?["id"].int ?? 0
        let c = core.get("health.consents.get", ["id": cid])
        let who = c["counterpart"].str
        let list = HealthConsentText.visible(HealthConsentText.set(c["scopes"].str), docs: HealthConsentText.ids(c["doc_ids"].str).count)
        HealthSheetHost(routeID, parent: { HealthConsentsScreen(arg: "\(cid)") }) {
            HealthSheetBody(title: "Revocare l’accesso?", onClose: { healthClose(router) }) {
                HealthNote { (Text("Da adesso \(who) non vedrà più ").fontWeight(.semibold).foregroundStyle(p.ink) + Text(L10n.s(list + "."))) }
                HealthNote { Text("Quello che \(who) ha già visto o salvato non si può ritirare. Il registro e il consenso firmato restano sul tuo telefono.") }
                HealthCTA(title: "Annulla", kind: .alt, top: 2) { healthClose(router) }
                HealthCTA(title: "Revoca l’accesso", kind: .danger, top: 0) { revoke(cid) }
                if let failed { HealthRetry(failed: failed) }
            }
        }
    }

    private func revoke(_ cid: Int) {
        if let m = core.healthTry("health.consents.revoke", ["id": cid, "reason": L10n.s("Revoca dalla persona"), "at": HealthFmt.nowISO(core)]) {
            failed = HealthFailed(message: String(localized: "L’accesso non è stato revocato. \(m)")) { revoke(cid) }
        } else {
            failed = nil
            healthClose(router)
        }
    }
}

// MARK: - s8n Nuovo consenso

struct HealthConsentFormScreen: View {
    let routeID: String
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var who = ""
    @State private var role = ""
    @State private var error: String?

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        HealthSheetHost(routeID, parent: { HealthConsentsScreen(arg: nil) }) {
            HealthSheetBody(title: "Nuovo consenso", onClose: { healthClose(router) }) {
                HealthCard {
                    HealthRows {
                        HealthField(label: "A chi") { HealthTextValue(placeholder: "Studio A", text: $who) }
                        HealthField(label: "Ruolo") { HealthTextValue(placeholder: "nutrizionista", text: $role) }
                    }
                }
                if let error { Text(L10n.s(error)).healthFont(13).foregroundStyle(p.danger).padding(.horizontal, 6) }
                HealthCTA(title: "Crea consenso", enabled: !who.trimmingCharacters(in: .whitespaces).isEmpty, top: 2) {
                    do {
                        let r = try core.run("health.consents.save", ["counterpart": who, "role": role, "policy_version": 1, "at": HealthFmt.nowISO(core)])
                        healthClose(router)
                        if let id = r["id"].int { router.path.removeAll { $0.screen.hasPrefix("s8") }; router.open("s8:\(id)") }
                    } catch let e as CoreFailure { error = e.message } catch { self.error = error.localizedDescription }
                }
                HealthFoot(text: "Non invia nulla: crea la scheda da firmare. Vale solo dopo la tua firma.")
            }
        }.leaveAsks([who, role])
    }
}
#endif
