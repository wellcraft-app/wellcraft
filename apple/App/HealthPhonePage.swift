#if os(iOS) && !WC_STORE
import SwiftUI
import Combine
import UIKit

/// Salute sul telefono: gli stessi pezzi del Mac su una colonna, per la build personale; nell'App Store non si compila.
/// Valori e date, nessun giudizio. L'unico «Aggiungi» sta in basso, dove arriva il pollice; ciò che si apre da qui sono i fogli di Salute.
struct HealthPhonePage: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.craftSwipe) private var swipe
    @State private var typing = false
    @State private var choosing = false

    private static let lists = ["health.appointments.list", "health.deadlines.list", "health.measurements.list", "health.journal.list", "health.documents.list"]

    var body: some View {
        let _ = CraftPerf.body("salute")
        let t = CraftTheme(dark: scheme == .dark)
        let read = core.openError == nil ? Self.lists.map { core.get($0) } : []
        let broken = read.isEmpty || read.contains { $0.isNull }
        let measures = broken ? [] : HealthPhoneMeasure.all(core)
        let empty = measures.isEmpty && read.allSatisfy { $0.array.isEmpty }
        let widgets = broken || empty ? [] : [PhoneWidget("agenda", "In agenda"), PhoneWidget("misure", "Misure"), PhoneWidget("note", "Note"), PhoneWidget("documenti", "Documenti")]
        PhoneBoardPage(area: .health, place: .health, widgets: widgets) { _ in
            PhoneHeader(title: "Salute", area: .health)
        } lead: {
            if broken { failure(t) } else if empty { first(t) }
        } content: { id in
            switch id {
            case "agenda": HealthPhoneAgenda()
            case "misure": HealthPhoneMeasures(all: measures)
            case "note": HealthPhoneNotes()
            default: HealthPhoneDocuments()
            }
        } tail: { if !broken { HealthPhoneConsents() }; AreaHelp(page: .health).padding(.horizontal, 4) }
        // Con la tastiera aperta il pulsante si toglie: non deve coprire quello che si sta scrivendo.
        .safeAreaInset(edge: .bottom, spacing: 0) { if !typing, !broken { add(t) } }
        .craftPageBackground(t.background, root: true).foregroundStyle(t.ink)
        .confirmationDialog("Che cosa vuoi aggiungere?", isPresented: $choosing, titleVisibility: .visible) {
            Button("Una visita") { router.show("s4b") }
            Button("Una scadenza") { router.show("s7a") }
            Button("Annulla", role: .cancel) {}
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
        .onAppear { if swipe?.moving != true { take() } }
        // La pagina può essere già pronta fuori dallo schermo: la richiesta si riprende anche a passaggio finito.
        .onReceive(swipe?.$moving.eraseToAnyPublisher() ?? Empty<Bool, Never>().eraseToAnyPublisher()) { if !$0 { take() } }
        // Anche ciò che si segna fatto, si elimina o si rimette con «Annulla» cambia gli avvisi. Mezzo secondo raccoglie più modifiche in un giro.
        .task(id: core.revision) {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if !Task.isCancelled { await HealthReminders.sync(core) }
        }
    }

    /// Ciò che un'altra pagina ha chiesto di aprire qui.
    private func take() {
        switch router.take({ g in switch g { case .measure, .visit, .appointment, .deadline: return true; default: return false } }) {
        case .measure: router.show("s6a")
        case .visit: choosing = true   // «Una visita o una scadenza»: sceglie la persona
        case .appointment(let id): router.open("s5:\(id)")
        case .deadline(let id): router.show("s7a:\(id)")
        default: break
        }
    }

    private func add(_ t: CraftTheme) -> some View {
        Menu {
            Button("Una misura") { router.show("s6a") }
            Button("Una visita") { router.show("s4b") }
            Button("Una scadenza") { router.show("s7a") }
            Button("Una nota") { router.show("s6n") }
            Button("Un documento") { router.show("s2c") }
        } label: {
            HStack(spacing: 8) { Image(systemName: "plus").accessibilityHidden(true); Text("Aggiungi") }
                .todayFont(17, .semibold).foregroundStyle(t.onAction).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 50).background(t.action, in: RoundedRectangle(cornerRadius: 16))
        }
        .menuOrder(.priority)   // la prima voce resta vicino al dito
        .padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: 620).frame(maxWidth: .infinity).background(t.background)
    }

    private func first(_ t: CraftTheme) -> some View {
        HealthPhoneCard(title: "Qui non c’è ancora niente") {
            HealthPhoneText(L10n.s("Le visite, le scadenze, le misure, le note e i documenti che aggiungi compaiono in questa pagina."))
            HealthPhoneAppleLink()
        }
    }
    private func failure(_ t: CraftTheme) -> some View {
        HealthPhoneCard(title: "Non riesco a leggere i dati di Salute.") {
            if let m = core.openError?.message { HealthPhoneText(L10n.s(m)) }
            HealthPhoneLink(title: L10n.s("Riprova")) { core.refresh() }
        }
    }
}

// MARK: - Pezzi comuni

private struct HealthPhoneCard<Content: View>: View {
    let title: String
    var icon = "health"
    @ViewBuilder let content: Content
    var body: some View {
        PhoneTile(icon: icon, area: .health, spacing: 0) {
            TileTitle(title).padding(.bottom, 6)
            content
        }
    }
}

private struct HealthPhoneText: View {
    let s: String
    init(_ s: String) { self.s = s }
    @Environment(\.colorScheme) private var scheme
    var body: some View { Text(verbatim: s).todayFont(15).foregroundStyle(CraftTheme(dark: scheme == .dark).sub).fixedSize(horizontal: false, vertical: true).padding(.vertical, 4) }
}

private struct HealthPhoneLink: View {
    let title: String
    /// La voce a cui si riferisce, per chi ascolta: «Segna fatta, Dentista».
    var of = ""
    let run: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Button(action: run) {
            Text(verbatim: title).todayFont(15, .semibold).foregroundStyle(CraftTheme(dark: scheme == .dark).accent(.health)).multilineTextAlignment(.leading)
                .frame(minWidth: 44, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle()).accessibilityLabel(Text(verbatim: of.isEmpty ? title : "\(title), \(of)"))
    }
}

private struct HealthPhoneRule: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View { Rectangle().fill(CraftTheme(dark: scheme == .dark).rule).frame(height: 1).accessibilityHidden(true) }
}

/// Fine di un elenco lungo: ne mostra altri, a blocchi.
private struct HealthPhoneMore: View {
    let left: Int
    let run: () -> Void
    var body: some View { if left > 0 { HealthPhoneRule(); HealthPhoneLink(title: String(localized: "Mostra ancora (\(left))"), run: run) } }
}

/// La lettura da Apple Salute sta in fondo alla pagina delle misure, con quello che legge.
private struct HealthPhoneAppleLink: View {
    @EnvironmentObject private var router: CraftRouter
    var body: some View {
        #if canImport(HealthKit)
        if HealthKitBridge.available { HealthPhoneLink(title: L10n.s("Leggi le misure da Apple Salute")) { router.open("s6") } }
        #endif
    }
}

// MARK: - In agenda

/// Una visita o una scadenza, nello stesso elenco.
private struct HealthPhoneItem: Identifiable {
    let visit: Bool, j: J, today: String
    var row: Int { j["id"].int ?? 0 }
    var id: String { "\(visit ? "v" : "d")\(row)" }
    var title: String { L10n.s(j["title"].str) }
    var when: String { j[visit ? "starts_at" : "due"].str }
    var month: Bool { !visit && j["precision"].str == "month" }
    var closed: Bool { visit ? j["status"].str != "scheduled" : !j["done_at"].isNull }
    /// Con il solo mese la data è passata quando il mese è finito.
    var late: Bool { !closed && !when.isEmpty && (month ? when.prefix(7) < today.prefix(7) : when.prefix(10) < today.prefix(10)) }
    /// Senza data in fondo; con il solo mese, alla fine del mese.
    var order: String { when.isEmpty ? "9999" : month ? "\(when.prefix(7))-99" : when }
    /// «Domani, 16:00», «Scadenza: 12 gen», «Scadenza: Giugno 2027», «Senza data».
    var date: String {
        if when.isEmpty { return L10n.s("Senza data") }
        if visit { return "\(HealthFmt.near(when, today: today)), \(HealthFmt.time(when))" }
        let day = month ? HealthFmt.monthYear(when) : HealthFmt.near(when, today: today)
        return String(localized: "Scadenza: \(day)")
    }

    @MainActor static func all(_ core: CoreStore) -> [HealthPhoneItem] {
        let today = core.today
        let visits = core.get("health.appointments.list").array.map { HealthPhoneItem(visit: true, j: $0, today: today) }
        return visits + core.get("health.deadlines.list").array.map { HealthPhoneItem(visit: false, j: $0, today: today) }
    }
}

private struct HealthPhoneAgenda: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var past = false
    @State private var limit = 6
    @State private var pastLimit = 6

    var body: some View {
        let all = HealthPhoneItem.all(core)
        let next = all.filter { !$0.closed }.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
        let old = all.filter(\.closed).sorted { ($0.order, $0.id) > ($1.order, $1.id) }
        HealthPhoneCard(title: "In agenda", icon: "calendar") {
            if next.isEmpty { HealthPhoneText(L10n.s("Niente in programma.")) }
            // Finché l'elenco è breve, tante visite passate non coprono le prossime.
            if limit == 6 { list(healthAgendaBrief(next, limit, late: \.late), limit) } else { list(next, limit) }
            HealthPhoneMore(left: next.count - limit) { limit += 50 }
            if past {
                Text("Passate").todayFont(15, .semibold).padding(.top, 16).accessibilityAddTraits(.isHeader)
                list(old, pastLimit)
                HealthPhoneMore(left: old.count - pastLimit) { pastLimit += 50 }
            }
            if !old.isEmpty { HealthPhoneRule(); HealthPhoneLink(title: L10n.s(past ? "Nascondi passate" : "Mostra passate")) { past.toggle() } }
            if all.contains(where: { !$0.visit }) { HealthPhoneRule(); HealthPhoneLink(title: L10n.s("Scadenze e promemoria")) { router.open("s7") } }
        }
        .animation(CraftMotion.animation(.content), value: past)
    }
    private func list(_ items: [HealthPhoneItem], _ limit: Int) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.prefix(limit).enumerated()), id: \.element.id) { i, x in
                if i > 0 { HealthPhoneRule() }
                HealthPhoneAgendaRow(item: x)
            }
        }
    }
}

private struct HealthPhoneAgendaRow: View {
    let item: HealthPhoneItem
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Group {
            if type.isAccessibilitySize { VStack(alignment: .leading, spacing: 0) { open; command } }
            else { HStack(spacing: 12) { open; command } }
        }.rowSwipe(delete: {
            if UndoCenter.shared.remove(core, item.visit ? "health.appointments.delete" : "health.deadlines.delete", ["id": item.row], name: item.title) { Task { await HealthReminders.sync(core) } }
        }, other: item.closed || item.visit && !item.late ? nil : done, otherLabel: "Segna fatta")
    }
    private func done() {
        if item.visit { core.perform("health.appointments.status", ["id": item.row, "status": "done"]) } else { core.perform("health.deadlines.done", ["id": item.row, "date": core.today]) }
    }
    private var open: some View {
        let t = CraftTheme(dark: scheme == .dark), detail = self.detail
        return Button { if item.visit { router.open("s5:\(item.row)") } else { router.show("s7a:\(item.row)") } } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: item.date).todayFont(14).foregroundStyle(t.sub).monospacedDigit()
                Text(verbatim: item.title).todayFont(16, .semibold).lineLimit(type.isAccessibilitySize ? nil : 3)
                if !detail.isEmpty { Text(verbatim: detail).todayFont(14).foregroundStyle(t.sub) }
            }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 11).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1))
    }
    @ViewBuilder private var command: some View {
        if item.visit {
            if item.late { HealthPhoneLink(title: L10n.s("Segna fatta"), of: item.title, run: done) }
        } else if item.closed {
            HealthPhoneLink(title: L10n.s("Riapri"), of: item.title) { core.perform("health.deadlines.reopen", ["id": item.row]) }
        } else {
            HealthPhoneLink(title: L10n.s("Segna fatta"), of: item.title, run: done)
        }
    }
    private var detail: String {
        let j = item.j
        var out: [String] = []
        if item.visit {
            if item.closed { out += [L10n.s(j["status"].str == "cancelled" ? "Annullata" : "Fatta"), j["cancel_reason"].str] }
            else if item.late { out.append(L10n.s("La data è passata, risulta ancora in programma")) }
            out.append(j["place"].str)
            let docs = item.closed ? 0 : core.appointment(item.row)["prep"].array.filter { $0["kind"].str == "document" }.count
            if docs > 0 { out.append(docs == 1 ? L10n.s("1 documento da portare") : String(localized: "\(docs) documenti da portare")) }
        } else {
            if item.closed { out.append(String(localized: "Fatta il \(HealthFmt.long(j["done_at"].string))")) }
            else if item.late { out.append(L10n.s("Scadenza superata")) }
            if let m = j["repeat_months"].int, m > 0 { out.append(m == 1 ? L10n.s("Si ripete ogni mese") : String(localized: "Si ripete ogni \(m) mesi")) }
        }
        return out.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// MARK: - Misure

/// L'ultimo valore di un tipo. Il peso non c'è: sta in Allenamento e Nutrizione. Il sonno viene da `sleep.list`, vecchie notti comprese.
private struct HealthPhoneMeasure: Identifiable {
    let id: String, label: String, value: String, date: String
    /// Le misure del corpo (vita, fianchi…) si aprono nella loro pagina di Allenamento.
    let body: Bool
    private static let parts = [("waist", "Vita"), ("chest", "Torace"), ("hips", "Fianchi"), ("arm", "Braccio"), ("thigh", "Coscia"), ("body_fat", "Grasso corporeo")]

    @MainActor static func all(_ core: CoreStore) -> [HealthPhoneMeasure] {
        // Gli elenchi arrivano dal più recente: il primo di ogni tipo è l'ultimo scritto.
        func latest(_ cmd: String) -> [String: J] { Dictionary(core.get(cmd).array.map { ($0["kind"].str, $0) }, uniquingKeysWith: { a, _ in a }) }
        let health = latest("health.measurements.list"), body = latest("training.body.list"), today = core.today
        let own: [HealthPhoneMeasure] = HealthKinds.listed.compactMap { k in
            if k.id == "sleep" {
                let n = core.get("sleep.list", ["limit": 1])[0]
                return n["minutes"].int.map { HealthPhoneMeasure(id: k.id, label: k.label, value: HealthValue.night($0), date: HealthFmt.near(n["date"].str, today: today), body: false) }
            }
            return health[k.id].map { HealthPhoneMeasure(id: k.id, label: k.label, value: HealthValue.full($0, kind: k.id), date: HealthFmt.near($0["at"].str, today: today), body: false) }
        }
        return own + parts.compactMap { p -> HealthPhoneMeasure? in
            body[p.0].map { HealthPhoneMeasure(id: p.0, label: p.1, value: "\(Fmt.n($0["value"].double, digits: 2)) \($0["unit"].str)", date: HealthFmt.near($0["date"].str, today: today), body: true) }
        }
    }
}

private struct HealthPhoneMeasures: View {
    let all: [HealthPhoneMeasure]
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), per = type.isAccessibilitySize ? 1 : 2
        HealthPhoneCard(title: "Misure", icon: "ruler") {
            if all.isEmpty {
                HealthPhoneText(L10n.s("Pressione, sonno e le altre misure che aggiungi stanno qui, con la loro data."))
                HealthPhoneAppleLink()
            }
            ForEach(Array(stride(from: 0, to: all.count, by: per)), id: \.self) { i in
                if i > 0 { HealthPhoneRule() }
                HStack(alignment: .top, spacing: 16) {
                    cell(all[i], t)
                    if per == 2 { if i + 1 < all.count { cell(all[i + 1], t) } else { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) } }
                }
            }
        }
    }
    private func cell(_ m: HealthPhoneMeasure, _ t: CraftTheme) -> some View {
        Button { if m.body { router.open("misure", area: .training) } else { router.open("s6:\(m.id)") } } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s(m.label)).todayFont(14).foregroundStyle(t.sub)
                Text(verbatim: m.value).todayFont(20, .semibold).tracking(-0.4).monospacedDigit()
                Text(verbatim: m.date).todayFont(13).foregroundStyle(t.sub)
            }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 11).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1))
    }
}

// MARK: - Note

private struct HealthPhoneNotes: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var limit = 4

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        // Un elenco solo: le note veloci sono righe della stessa tabella. Da `notes.list` viene ciò che ne è nato.
        let list = core.get("health.journal.list").array
        let refs = Dictionary(core.get("notes.list", ["area": "health", "limit": 1000])["notes"].array.map { ($0["id"].str, $0["refs"].array.map(\.str)) }, uniquingKeysWith: { a, _ in a })
        HealthPhoneCard(title: "Note", icon: "pencil") {
            if list.isEmpty { HealthPhoneText(L10n.s("Qui trovi ciò che annoti, anche dal campo in alto.")) }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(list.prefix(limit).enumerated()), id: \.element.id) { i, n in
                    if i > 0 { HealthPhoneRule() }
                    row(n, refs["s\(n["id"].int ?? 0)"] ?? [], t)
                }
            }
            HealthPhoneMore(left: list.count - limit) { limit += 50 }
        }
    }
    private func row(_ n: J, _ refs: [String], _ t: CraftTheme) -> some View {
        let id = n["id"].int ?? 0, text = n["text"].str, state = n["sorted"].str
        let remove = { _ = UndoCenter.shared.remove(core, "health.journal.delete", ["id": id], name: L10n.s("Nota")) }
        return HStack(alignment: .top, spacing: 4) {
            Button { router.show("s6m:\(id)") } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: text).todayFont(15).lineLimit(5)
                    Text(verbatim: [HealthFmt.stamp(n["at"].str, today: core.today), state == "open" ? L10n.s("Da riordinare") : ""].filter { !$0.isEmpty }.joined(separator: " · ")).todayFont(13).foregroundStyle(t.sub)
                    ForEach(refs, id: \.self) { r in
                        HStack(alignment: .firstTextBaseline, spacing: 6) { CraftIcon(name: "tick", size: 13); Text(verbatim: r) }.todayFont(13).foregroundStyle(t.accent(.health))
                    }
                }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 11).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle(scale: 1))
            Menu {
                Button("Modifica") { router.show("s6m:\(id)") }
                if state == "open" { Button("Segna riordinata") { core.perform("notes.sort", ["id": "s\(id)"]) } }
                if state == "done" { Button("Rimetti fra quelle da riordinare") { core.perform("notes.reopen", ["id": "s\(id)"]) } }
                Button("Elimina", role: .destructive, action: remove)
            } label: { CraftIcon(name: "dots", size: 18).foregroundStyle(t.sub).frame(width: 44, height: 44).contentShape(Rectangle()) }
                .accessibilityLabel(Text("Altro, \(String(text.prefix(40)))"))
        }.rowSwipe(delete: remove, other: state == "open" ? { core.perform("notes.sort", ["id": "s\(id)"]) } : nil, otherLabel: "Riordinata")
    }
}

// MARK: - Documenti

private struct HealthPhoneDocuments: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    private static let shown = 4

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), list = core.get("health.documents.list").array
        HealthPhoneCard(title: "Documenti", icon: "doc") {
            if list.isEmpty { HealthPhoneText(L10n.s("Referti, ricette e certificati che aggiungi stanno qui.")) }
            ForEach(Array(list.prefix(Self.shown).enumerated()), id: \.element.id) { i, d in
                if i > 0 { HealthPhoneRule() }
                row(d, t)
            }
            if !list.isEmpty { HealthPhoneRule(); HealthPhoneLink(title: String(localized: "Tutti i documenti (\(list.count))")) { router.open("s2") } }
        }
    }
    private func row(_ d: J, _ t: CraftTheme) -> some View {
        let detail = [HealthFmt.near(d["date"].str, today: core.today), L10n.kind(d["kind"].str), d["facility"].str, (d["shared"].int ?? 0) > 0 ? L10n.s("Condiviso") : ""]
        return Button { router.open("s3:\(d["id"].int ?? 0)") } label: {
            HStack(alignment: .top, spacing: 12) {
                CraftIcon(name: HealthKinds.documentIcon(kind: d["kind"].str, title: d["title"].str), size: 22).foregroundStyle(t.accent(.health))
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: d["title"].str).todayFont(16, .semibold)
                    Text(verbatim: detail.filter { !$0.isEmpty }.joined(separator: " · ")).todayFont(14).foregroundStyle(t.sub)
                }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.vertical, 11).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1)).rowSwipe(delete: HealthFiles.remove(core, d))
    }
}

// MARK: - Accessi ancora attivi

/// Non se ne danno di nuovi: chi ne ha dato uno lo vede e lo revoca. Senza accessi attivi la scheda non c'è.
private struct HealthPhoneConsents: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let list = core.get("health.consents.list").array.filter { $0["status"].str == "signed" }
        if !list.isEmpty || !CraftStore.hidesUnfinished {
            HealthPhoneCard(title: "Accessi ancora attivi") {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, c in
                    let who = c["counterpart"].str
                    if i > 0 { HealthPhoneRule() }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { facts(c, who, t).frame(minWidth: 160, maxWidth: .infinity, alignment: .leading); revoke(c, who) }
                        VStack(alignment: .leading, spacing: 0) { facts(c, who, t); revoke(c, who) }
                    }
                }
                if !CraftStore.hidesUnfinished { HealthPhoneLink(title: L10n.s("Tutti i consensi")) { router.open("s8") } }
            }
        }
    }
    private func revoke(_ c: J, _ who: String) -> some View { HealthPhoneLink(title: L10n.s("Revoca"), of: who) { router.show("s8d:\(c["id"].int ?? 0)") } }
    private func facts(_ c: J, _ who: String, _ t: CraftTheme) -> some View {
        let what = c["scopes"].str.split(separator: ",").map { s in L10n.s(HealthKinds.scopes.first { $0.id == s }?.label ?? String(s)) }.joined(separator: ", ")
        let since = c["signed_at"].string.map { String(localized: "dal \(HealthFmt.long($0))") } ?? ""
        return VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: who).todayFont(16, .semibold)
            Text(verbatim: [what.isEmpty ? "" : String(localized: "Può vedere: \(what)"), since].filter { !$0.isEmpty }.joined(separator: " · ")).todayFont(14).foregroundStyle(t.sub)
        }.fixedSize(horizontal: false, vertical: true).padding(.vertical, 11).accessibilityElement(children: .combine)
    }
}
#endif
