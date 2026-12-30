#if os(macOS)
import SwiftUI

// Clienti: elenco a sinistra, scheda a destra (piani, agenda, note private). Comandi `pro.clients.*`, `pro.notes.*`.

struct MacClientsView: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    @State private var selection: String?
    @State private var editing: Target?
    @State private var showArchived = false

    struct Target: Identifiable { let id: Int }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let list = core.get("pro.clients.list", showArchived ? [:] : ["status": "active"])["clients"].array
        VStack(spacing: 0) {
            MacProProfileBar()
            DeskSplit {
                List(list, selection: $selection) { c in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(L10n.s(c["name"].str)).deskType(.body, .semibold)
                            if c["status"].str == "archived" { MacProBadge(text: "Archiviato", icon: "archivebox") }
                            Spacer(minLength: 4)
                            if (c["to_review"].int ?? 0) > 0 { MacProBadge(text: String(localized: "\(c["to_review"].int ?? 0) da validare"), icon: "clock.fill", tint: Color(nsColor: .systemOrange)) }
                        }
                        Text(L10n.s(c["goal"].str)).deskType(.note).foregroundStyle(DeskSub()).lineLimit(2)
                        if !c["next_at"].str.isEmpty {
                            Label("Prossimo incontro: \(MacFmt.date(c["next_at"].str)), \(MacFmt.time(c["next_at"].str))", systemImage: "calendar")
                                .deskType(.note).foregroundStyle(DeskSub()).monospacedDigit()
                        }
                    }
                    .padding(.vertical, 4).deskSelected(selection == c["id"].str).tag(c["id"].str)
                }.deskList()
                .overlay { if list.isEmpty { MacEmptyState(icon: "person.2", title: "Nessun cliente", text: "Aggiungi un cliente con «Nuovo cliente». I dati restano su questo Mac.") } }
                .deskSide(300, 360, 440)
                MacClientPanel(id: selection.flatMap(Int.init), edit: { editing = Target(id: $0) })
                    .frame(minWidth: 460)
            }
        }
        .onAppear { if selection == nil { selection = list.first?["id"].str } }
        .onChange(of: list.map { $0["id"].str }) { _, ids in if selection == nil || !ids.contains(selection ?? "") { selection = ids.first } }
        .deskBar {
                Button { editing = Target(id: 0) } label: { Label("Nuovo cliente", systemImage: "plus") }
                Button { if let s = selection.flatMap(Int.init) { editing = Target(id: s) } } label: { Label("Modifica", systemImage: "pencil") }.disabled(selection == nil)
                Toggle(isOn: $showArchived) { Label("Archiviati", systemImage: "archivebox") }.toggleStyle(DeskChip()).help("Mostra anche i clienti archiviati")
        }
        .sheet(item: $editing) { t in ClientForm(id: t.id) { editing = nil } }
    }
}

private struct ClientForm: View {
    @EnvironmentObject private var core: CoreStore
    let id: Int
    let close: () -> Void
    @State private var name = ""
    @State private var goal = ""
    @State private var archived = false
    @State private var loaded = false

    var body: some View {
        MacProSheet(title: id == 0 ? L10n.s("Nuovo cliente") : L10n.s("Modifica cliente"), canSave: !name.trimmingCharacters(in: .whitespaces).isEmpty, save: save, cancel: close) {
            TextField("Nome", text: $name, prompt: Text("")).deskRow("Nome")
            TextField("Obiettivo", text: $goal, axis: .vertical).lineLimit(2...4).deskRow("Obiettivo", multiline: true)
            if id != 0 { Toggle("Archiviato (non compare nell'elenco; niente viene cancellato)", isOn: $archived) }
        }
        .onAppear {
            guard !loaded, id != 0 else { return }
            let c = core.get("pro.clients.get", ["id": id])["client"]
            name = c["name"].str; goal = c["goal"].str; archived = c["status"].str == "archived"; loaded = true
        }
    }

    private func save() {
        var a: [String: Any] = ["name": name, "goal": goal, "status": archived ? "archived" : "active"]
        if id != 0 { a["id"] = id }
        if core.perform("pro.clients.save", a) != nil { close() }
    }
}

struct MacClientPanel: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    let id: Int?
    var edit: (Int) -> Void
    @State private var newNote = ""
    @State private var appointment: Appt?

    struct Appt: Identifiable { let id = UUID(); let client: Int }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        if let id, !core.get("pro.clients.get", ["id": id])["client"].isNull {
            let card = core.get("pro.clients.get", ["id": id])
            let c = card["client"]
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    MacCard(title: c["name"].str, icon: "person.crop.circle", area: .more, action: (title: "Modifica", run: { edit(id) })) {
                        HStack(spacing: 8) {
                            if c["invented"].bool { MacProBadge.invented }
                            if c["status"].str == "archived" { MacProBadge(text: "Archiviato", icon: "archivebox") }
                        }
                        if !c["goal"].str.isEmpty { Text(L10n.s(c["goal"].str)).deskType(.body) }
                        if !c["since"].str.isEmpty { Text("Lo segui dal \(MacFmt.date(c["since"].str))").deskType(.note).foregroundStyle(t.sub) }
                    }
                    MacCard(title: "Piani", icon: "list.bullet.clipboard", area: .more, action: (title: "Da validare", run: { nav.show(.review) })) {
                        let plans = card["plans"].array
                        if plans.isEmpty { Text("Nessun piano ricevuto.").deskType(.body).foregroundStyle(t.sub) }
                        ForEach(plans, id: \.id) { p in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(L10n.s(p["title"].str)).deskType(.body, .semibold)
                                    Spacer()
                                    MacProBadge.review(p["review"].str)
                                }
                                Text("\(MacPro.kind(p["kind"].str)) · scritto da \(p["written_by"].str) il \(MacPro.when(p["written_at"].str))").deskType(.note).foregroundStyle(t.sub)
                                if !p["seen_label"].isNull { Text(L10n.s(p["seen_label"].str)).deskType(.note, .medium) }
                            }
                            .padding(.vertical, 2)
                            if p.id != plans.last?.id { Divider() }
                        }
                    }
                    MacCard(title: "Agenda", icon: "calendar", area: .more, action: (title: "Nuovo appuntamento", run: { appointment = Appt(client: id) })) {
                        let visible = card["agenda"].array.filter { $0["status"].str != "cancelled" }.suffix(5)
                        if visible.isEmpty { Text("Nessun appuntamento.").deskType(.body).foregroundStyle(t.sub) }
                        ForEach(Array(visible), id: \.id) { g in
                            HStack {
                                Text(L10n.s(g["title"].str)).deskType(.body)
                                Spacer()
                                Text("\(MacFmt.date(g["starts_at"].str)), \(MacFmt.time(g["starts_at"].str))").deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                            }
                        }
                    }
                    MacCard(title: "Note private", icon: "lock", area: .more) {
                        Label("Solo tue: restano su questo Mac e non entrano mai nei file che mandi al cliente.", systemImage: "lock.shield")
                            .deskType(.note).foregroundStyle(t.sub)
                        ForEach(card["notes"].array, id: \.id) { n in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.s(n["text"].str)).deskType(.body).textSelection(.enabled)
                                Text(L10n.s(MacFmt.date(n["created_at"].str))).deskType(.note).foregroundStyle(t.sub)
                            }.padding(.vertical, 2)
                        }
                        HStack {
                            TextField("Scrivi una nota", text: $newNote).accessibilityLabel("Scrivi una nota").textFieldStyle(DeskFieldStyle()).onSubmit(addNote)
                            Button("Aggiungi", action: addNote).disabled(newNote.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }.padding(20)
            }
            .background(MacStyle.window)
            .sheet(item: $appointment) { a in MacAppointmentForm(clientId: a.client, existing: nil) { appointment = nil } }
        } else {
            MacEmptyState(icon: "person.crop.circle", title: "Scegli un cliente", text: "La scheda mostra piani, agenda e le tue note private.")
        }
    }

    private func addNote() {
        let n = newNote.trimmingCharacters(in: .whitespaces)
        guard let id, !n.isEmpty else { return }
        if core.perform("pro.notes.save", ["client_id": id, "text": n]) != nil { newNote = "" }
    }
}
#endif
