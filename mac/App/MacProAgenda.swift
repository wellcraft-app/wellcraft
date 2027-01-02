#if os(macOS)
import SwiftUI

// Agenda del professionista: appuntamenti con i clienti e impegni propri. Comandi `pro.agenda.*`.
// Annullare non cancella: la voce resta, segnata «Annullato».

struct MacAgendaView: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var showPast = false
    @State private var editing: Edit?

    struct Edit: Identifiable { let id = UUID(); let item: J? }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let all = core.get("pro.agenda.list")["agenda"].array
        let today = core.today
        let upcoming = all.filter { String($0["starts_at"].str.prefix(10)) >= today }
        let past = all.filter { String($0["starts_at"].str.prefix(10)) < today }.reversed()
        let days = Dictionary(grouping: upcoming, by: { String($0["starts_at"].str.prefix(10)) }).keys.sorted()
        VStack(spacing: 0) {
            MacProProfileBar()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if upcoming.isEmpty {
                        MacCard(title: "Prossimi appuntamenti", icon: "calendar.badge.clock", area: .more) {
                            Text("Nessun appuntamento in programma. Aggiungine uno con «Nuovo appuntamento».").deskType(.body).foregroundStyle(t.sub)
                        }
                    }
                    ForEach(days, id: \.self) { day in
                        MacCard(title: MacFmt.longDate(day).prefix(1).uppercased() + MacFmt.longDate(day).dropFirst(), icon: "calendar", area: .more) {
                            ForEach(upcoming.filter { String($0["starts_at"].str.prefix(10)) == day }, id: \.id) { g in row(g, t) }
                        }
                    }
                    if showPast && !past.isEmpty {
                        MacCard(title: "Passati", icon: "clock.arrow.circlepath", area: .more) {
                            ForEach(Array(past), id: \.id) { g in row(g, t) }
                        }
                    }
                }.padding(20)
            }.background(MacStyle.window)
        }
        .deskBar {
                Button { editing = Edit(item: nil) } label: { Label("Nuovo appuntamento", systemImage: "plus") }
                Toggle(isOn: $showPast) { Label("Passati", systemImage: "clock.arrow.circlepath") }.toggleStyle(DeskChip()).help("Mostra anche gli appuntamenti passati")
        }
        .sheet(item: $editing) { e in MacAppointmentForm(clientId: e.item?["client_id"].int, existing: e.item) { editing = nil } }
    }

    private func row(_ g: J, _ t: CraftTheme) -> some View {
        let cancelled = g["status"].str == "cancelled"
        return HStack(alignment: .top, spacing: 12) {
            Text(L10n.s(MacFmt.time(g["starts_at"].str))).deskType(.body, .semibold).monospacedDigit().frame(width: 52, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s(g["title"].str)).deskType(.body, .medium).strikethrough(cancelled)
                Text(L10n.s([g["client_name"].str, g["kind"].str, g["place"].str, "\(g["minutes"].int ?? 60) min"].filter { !$0.isEmpty }.joined(separator: " · ")))
                    .deskType(.note).foregroundStyle(t.sub)
            }
            Spacer()
            if cancelled { MacProBadge(text: "Annullato", icon: "xmark.circle") }
            else if g["status"].str == "done" { MacProBadge(text: "Fatto", icon: "checkmark.circle.fill", tint: Color(nsColor: .systemGreen)) }
            DeskMoreMenu(of: g["title"].str) {
                Button("Modifica…") { editing = Edit(item: g) }
                if g["status"].str != "done" { Button("Segna come fatto") { setStatus(g, "done") } }
                if g["status"].str != "scheduled" { Button("Rimetti in programma") { setStatus(g, "scheduled") } }
                if g["status"].str != "cancelled" { Button("Annulla l'appuntamento") { setStatus(g, "cancelled") } }
            }
        }
        .accessibilityElement(children: .contain)
        .padding(.vertical, 2)
    }

    private func setStatus(_ g: J, _ s: String) {
        _ = core.perform("pro.agenda.set_status", ["id": g["id"].int ?? 0, "status": s])
    }
}

/// Foglio per un appuntamento nuovo o da modificare. `clientId` lo lega a un cliente (facoltativo).
struct MacAppointmentForm: View {
    @EnvironmentObject private var core: CoreStore
    let clientId: Int?
    let existing: J?
    let close: () -> Void
    @State private var title = ""
    @State private var start = Date()
    @State private var minutes = 60
    @State private var kind = "Incontro"
    @State private var place = ""
    @State private var note = ""
    @State private var client = 0
    @State private var loaded = false
    private let kinds = ["Incontro", "Videochiamata", "Allenamento", "Studio", "Altro"]

    var body: some View {
        let clients = core.get("pro.clients.list", ["status": "active"])["clients"].array
        MacProSheet(title: existing == nil ? L10n.s("Nuovo appuntamento") : L10n.s("Modifica appuntamento"), canSave: !title.trimmingCharacters(in: .whitespaces).isEmpty, save: save, cancel: close) {
            TextField("Titolo", text: $title, prompt: Text("")).deskRow("Titolo")
            Picker("Cliente", selection: $client) {
                Text("Nessuno (impegno tuo)").tag(0)
                ForEach(clients, id: \.id) { c in Text(L10n.s(c["name"].str)).tag(c["id"].int ?? 0) }
            }.deskRow("Cliente", menu: true)
            DatePicker("Quando", selection: $start).deskRow("Quando")
            DeskStep(String(localized: "Durata: \(minutes) min"), value: $minutes, in: 15...240, step: 15)
            Picker("Tipo", selection: $kind) { ForEach(kinds, id: \.self) { Text(L10n.kind($0)).tag($0) } }.deskRow("Tipo", menu: true)
            TextField("Luogo", text: $place, prompt: Text("")).deskRow("Luogo")
            TextField("Nota privata", text: $note, axis: .vertical).lineLimit(2...4).deskRow("Nota privata", multiline: true)
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            client = clientId ?? 0
            if let e = existing {
                title = e["title"].str; start = MacPro.parse(e["starts_at"].str) ?? Date(); minutes = e["minutes"].int ?? 60
                kind = e["kind"].str.isEmpty ? L10n.s("Incontro") : e["kind"].str; place = e["place"].str; note = e["note"].str
            }
        }
    }

    private func save() {
        var a: [String: Any] = ["title": title, "starts_at": MacPro.format(start), "minutes": minutes, "kind": kind, "place": place, "note": note]
        if client != 0 { a["client_id"] = client }
        if let id = existing?["id"].int { a["id"] = id }
        if core.perform("pro.agenda.save", a) != nil { close() }
    }
}
#endif
