import SwiftUI

// Documenti, appuntamenti e consensi della Salute, con modifica. Comandi `health.documents.*`, `health.appointments.*`,
// `health.consents.*`. Si registra e si mostra: nessuna interpretazione dei contenuti.

let healthTime: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"; return f }()
let healthDay: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()

/// Fogli di modifica con le stesse regole di forma: titolo, Annulla, Salva.
struct FormSheet<Content: View>: View {
    let title: String
    let canSave: Bool
    /// La voce da modificare non si è letta: non si salva, e si dice.
    var unread = false
    let save: () -> Void
    let cancel: () -> Void
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.s(title)).deskType(.big, .semibold).accessibilityAddTraits(.isHeader)
            if unread { Text(verbatim: CoreStore.unread).deskType(.body, .medium).fixedSize(horizontal: false, vertical: true) }
            DeskForm { content }
            HStack { Spacer(); Button("Annulla", action: cancel); Button("Salva", action: save).buttonStyle(.deskPrimary).disabled(!canSave || unread) }
        }.deskSheet(width: 480, pad: 24)
    }
}

// Il giorno e la scheda del modulo, sopra, servono anche ai documenti delle altre aree. Da qui in poi è Salute.
#if os(macOS) || !WC_STORE
// MARK: - Documenti

struct DocumentForm: View {
    @EnvironmentObject private var core: CoreStore
    let id: Int
    /// File trascinato nella pagina: il modulo si apre con quello già scelto.
    var dropped: HealthFilePick? = nil
    /// Visita a cui portare il documento nuovo.
    var visit: Int? = nil
    let close: () -> Void
    @State private var title = ""
    @State private var kind = "Referto"
    @State private var date = Date()
    @State private var facility = ""
    @State private var tags = ""
    @State private var note = ""
    @State private var file = HealthFilePick()
    @State private var saved: String?
    @State private var loaded = false
    @State private var unread = false
    private let kinds = ["Referto", "Esame", "Prescrizione", "Certificato", "Vaccino", "Fattura", "Altro"]
    var body: some View {
        FormSheet(title: id == 0 ? L10n.s("Nuovo documento") : L10n.s("Modifica documento"), canSave: !title.trimmingCharacters(in: .whitespaces).isEmpty, unread: unread, save: save, cancel: close) {
            HealthFileField(pick: $file, saved: saved)
            TextField("Titolo", text: $title, prompt: Text("")).deskRow("Titolo")
            Picker("Tipo", selection: $kind) { ForEach(kinds + (kinds.contains(kind) ? [] : [kind]), id: \.self) { Text(L10n.kind($0)).tag($0) } }.deskRow("Tipo", menu: true)
            DatePicker("Data", selection: $date, in: ...Date(), displayedComponents: .date).deskRow("Data")
            TextField("Struttura", text: $facility, prompt: Text("")).deskRow("Struttura")
            TextField("Etichette (separate da virgola)", text: $tags, prompt: Text("")).deskRow("Etichette (separate da virgola)")
            TextField("Nota", text: $note, prompt: Text(""), axis: .vertical).lineLimit(2...4).deskRow("Nota", multiline: true)
        }.onAppear {
            guard !loaded else { return }
            if id == 0 {
                loaded = true
                if let dropped { file = dropped; if dropped.temporary == nil { title = dropped.chosen?.deletingPathExtension().lastPathComponent ?? "" } }
                return
            }
            guard let d = core.opened("health.documents.get", ["id": id]) else { unread = true; return }
            title = d["title"].str; kind = d["kind"].str.isEmpty ? L10n.s("Referto") : d["kind"].str; date = healthDay.date(from: String(d["date"].str.prefix(10))) ?? Date()
            facility = d["facility"].str; tags = d["tags"].str; note = d["note"].str; saved = d["file_path"].string; loaded = true
        }
        .onChange(of: file.chosen) { _, u in if let u, file.temporary == nil, title.isEmpty { title = u.deletingPathExtension().lastPathComponent } }
        .deskDraft([title, kind, healthDay.string(from: date), facility, tags, note, file.chosen?.path ?? "", "\(file.removed)"])
        .onDisappear { file.discard() }
    }
    private func save() {
        var a: [String: Any] = ["title": title, "kind": kind, "date": healthDay.string(from: date), "facility": facility, "tags": tags, "note": note]
        if id != 0 { a["id"] = id }
        guard file.save(core, a, old: saved) else { return }
        if let visit, let doc = file.savedID { core.perform("health.prep.add", ["appointment_id": visit, "kind": "document", "text": title, "document_id": doc]) }
        close()
    }
}

// MARK: - Appuntamenti

struct AppointmentForm: View {
    @EnvironmentObject private var core: CoreStore
    let id: Int
    /// Il giorno già scelto nel mese, per una visita nuova.
    var day: String?
    let close: () -> Void
    @State private var title = ""
    @State private var professional = ""
    @State private var place = ""
    @State private var starts = Date()
    @State private var minutes = 30
    @State private var reminder = 0
    @State private var note = ""
    @State private var loaded = false
    @State private var unread = false
    /// Quando e avviso com'erano all'apertura.
    @State private var was: (Date, Int)?
    var body: some View {
        FormSheet(title: id == 0 ? L10n.s("Nuova visita") : L10n.s("Modifica visita"), canSave: !title.trimmingCharacters(in: .whitespaces).isEmpty, unread: unread, save: save, cancel: close) {
            TextField("Titolo", text: $title, prompt: Text("")).deskRow("Titolo")
            TextField("Con chi", text: $professional, prompt: Text("")).deskRow("Con chi")
            TextField("Dove", text: $place, prompt: Text("")).deskRow("Dove")
            DeskMoment(title: "Quando", date: $starts)
            DeskStep(String(localized: "Durata: \(minutes) min"), value: $minutes, in: 5...480, step: 5)
            HealthReminderPick(minutes: $reminder).deskRow("Promemoria", menu: true)
            if reminder != 0 { HealthReminderNote(mute: MoreReminders.mute(visit: starts, minutes: reminder, now: healthTime.date(from: "\(core.today)T\(core.nowTime):00") ?? Date(), prefs: core.prefs), fresh: id == 0 || was?.0 != starts || was?.1 != reminder) }
            TextField("Nota", text: $note, prompt: Text(""), axis: .vertical).lineLimit(2...4).deskRow("Nota", multiline: true)
        }.onAppear {
            guard !loaded else { return }
            if id == 0 {
                loaded = true
                // L'ora intera che viene: un'ora già passata sarebbe sempre da correggere.
                let now = healthTime.date(from: "\(core.today)T\(core.nowTime):00") ?? Date()
                starts = Calendar.current.nextDate(after: now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? now
                if let day, day != core.today.prefix(10) { starts = healthTime.date(from: "\(day)T09:00:00") ?? starts }
                return
            }
            guard let a = core.opened("health.appointments.get", ["id": id]) else { unread = true; return }
            title = a["title"].str; professional = a["professional"].str; place = a["place"].str; starts = healthTime.date(from: String(a["starts_at"].str.prefix(19))) ?? Date()
            minutes = a["minutes"].int ?? 30; reminder = a["reminder_min"].int ?? 0; note = a["note"].str; was = (starts, reminder); loaded = true
        }.deskDraft([title, professional, place, healthTime.string(from: starts), "\(minutes)", "\(reminder)", note])
    }
    private func save() {
        var a: [String: Any] = ["title": title, "professional": professional, "place": place, "starts_at": healthTime.string(from: starts), "minutes": minutes, "note": note]
        a["reminder_min"] = reminder != 0 ? reminder as Any : NSNull()
        if id != 0 { a["id"] = id }
        if core.perform("health.appointments.save", a) != nil { MacHealthAlerts.changed(core, ask: reminder != 0); close() }
    }
}

// MARK: - Accessi dati a un professionista: restano solo per vederli e revocarli

enum MacConsents { static let scopes = [("measures", "Misure"), ("diary", "Pasti"), ("training", "Allenamento"), ("documents", "Documenti")] }

struct RevokeConsent: View {
    @EnvironmentObject private var core: CoreStore
    let id: Int
    let close: () -> Void
    @State private var reason = ""
    var body: some View {
        FormSheet(title: "Revoca il consenso", canSave: true, save: {
            var a: [String: Any] = ["id": id]; if !reason.isEmpty { a["reason"] = reason }
            if core.perform("health.consents.revoke", a) != nil { close() }
        }, cancel: close) {
            TextField("Motivo (facoltativo)", text: $reason, prompt: Text("")).deskRow("Motivo (facoltativo)")
            Text("L'accesso finisce; firma e registro restano.").deskType(.note).foregroundStyle(DeskSub())
        }
    }
}
#endif
