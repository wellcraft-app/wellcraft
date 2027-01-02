import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
import PhotosUI
import VisionKit
#endif
import UniformTypeIdentifiers

#if os(macOS) || !WC_STORE
import UserNotifications

// Fogli di Salute riusabili da qualsiasi pagina: misura, sonno, scadenza, nota, file del documento, avvisi e la domanda prima di eliminare.

// MARK: - Eliminare

/// Una voce di Salute da eliminare: prima si chiede, poi si elimina.
enum HealthDelete: Equatable {
    case document(Int), appointment(Int), deadline(Int), note(Int), measurement(Int)

    var question: String {
        switch self {
        case .document: return L10n.s("Eliminare il documento?")
        case .appointment: return L10n.s("Eliminare l'appuntamento?")
        case .deadline: return L10n.s("Eliminare la scadenza?")
        case .note: return L10n.s("Eliminare la nota?")
        case .measurement: return L10n.s("Eliminare la misura?")
        }
    }
    var detail: String {
        switch self {
        case .document: return L10n.s("Si elimina anche il file su questo Mac. Non si può annullare.")
        case .appointment: return L10n.s("Si elimina anche la preparazione della visita collegata.")
        default: return L10n.s("Non si può annullare.")
        }
    }
    @MainActor func run(_ core: CoreStore) -> Bool {
        switch self {
        case .document(let id):
            guard core.perform("health.documents.delete", ["id": id]) != nil else { return false }
            FileKeeper.shared.released(core)
            return true
        case .appointment(let id): return core.perform("health.appointments.delete", ["id": id]) != nil
        case .deadline(let id): return core.perform("health.deadlines.delete", ["id": id]) != nil
        case .note(let id): return core.perform("health.journal.delete", ["id": id]) != nil
        case .measurement(let id): return core.perform("health.measurements.delete", ["id": id]) != nil
        }
    }
}

extension View {
    /// Chiede prima di eliminare. `done` arriva solo se la voce è stata eliminata.
    func healthDelete(_ item: Binding<HealthDelete?>, done: @escaping () -> Void = {}) -> some View { modifier(HealthDeleteDialog(item: item, done: done)) }
}
private struct HealthDeleteDialog: ViewModifier {
    @EnvironmentObject private var core: CoreStore
    @Binding var item: HealthDelete?
    let done: () -> Void
    func body(content: Content) -> some View {
        content.confirmationDialog(item?.question ?? "", isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } }), presenting: item) { x in
            Button("Elimina", role: .destructive) { if x.run(core) { done() } }
            Button("Annulla", role: .cancel) {}
        } message: { x in Text(x.detail) }
    }
}

// MARK: - Scadenza

struct DeadlineForm: View {
    @EnvironmentObject private var core: CoreStore
    let id: Int
    let close: () -> Void
    @State private var title = ""
    @State private var kind = "Controllo"
    @State private var hasDate = true
    @State private var monthOnly = false
    @State private var date = Date()
    @State private var every = 0
    @State private var lead = 0
    @State private var note = ""
    @State private var loaded = false
    @State private var unread = false
    private static let repeats = [(0, "Non si ripete"), (6, "Ogni 6 mesi"), (12, "Ogni anno"), (24, "Ogni 2 anni"), (60, "Ogni 5 anni")]
    /// Data e avviso com'erano all'apertura.
    @State private var was: (String, Int)?
    private static let leads = [(0, "Nessun avviso"), (1, "Il giorno prima"), (7, "Una settimana prima"), (14, "Due settimane prima"), (30, "Un mese prima")]

    var body: some View {
        FormSheet(title: id == 0 ? L10n.s("Nuova scadenza") : L10n.s("Modifica scadenza"), canSave: !title.trimmingCharacters(in: .whitespaces).isEmpty, unread: unread, save: save, cancel: close) {
            TextField("Titolo", text: $title, prompt: Text("")).deskRow("Titolo")
            Picker("Tipo", selection: $kind) { ForEach(HealthKinds.deadlineKinds + (HealthKinds.deadlineKinds.contains(kind) ? [] : [kind]), id: \.self) { Text(L10n.kind($0)).tag($0) } }.deskRow("Tipo", menu: true)
            Toggle("Ha una data", isOn: $hasDate).deskType(.body)
            if hasDate {
                DatePicker("Data", selection: $date, displayedComponents: .date).deskRow("Data")
                Toggle("Conta solo il mese", isOn: $monthOnly).deskType(.body)
                // Un valore scritto altrove che non è fra le scelte resta com'è, finché non lo cambia la persona.
                Picker("Ripetizione", selection: $every) {
                    ForEach(Self.repeats, id: \.0) { Text(L10n.s($0.1)).tag($0.0) }
                    if !Self.repeats.contains(where: { $0.0 == every }) { Text("Ogni \(every) mesi").tag(every) }
                }.deskRow("Ripetizione", menu: true)
                Picker("Promemoria", selection: $lead) {
                    ForEach(Self.leads, id: \.0) { Text(L10n.s($0.1)).tag($0.0) }
                    if !Self.leads.contains(where: { $0.0 == lead }) { Text("\(lead) giorni prima").tag(lead) }
                }.deskRow("Promemoria", menu: true)
                if lead > 0 { HealthReminderNote(mute: MoreReminders.mute(deadline: date, days: lead, now: healthTime.date(from: "\(core.today)T\(core.nowTime):00") ?? Date(), prefs: core.prefs), fresh: id == 0 || was?.0 != healthDay.string(from: date) || was?.1 != lead) }
            }
            TextField("Nota", text: $note, prompt: Text(""), axis: .vertical).lineLimit(2...4).deskRow("Nota", multiline: true)
        }.onAppear(perform: load).deskDraft([title, kind, note, healthDay.string(from: date), "\(hasDate)", "\(monthOnly)", "\(every)", "\(lead)"])
    }
    private func load() {
        guard !loaded else { return }
        loaded = true
        date = healthDay.date(from: core.today) ?? Date()
        guard id != 0 else { return }
        guard let d = core.opened("health.deadlines.list", id: id) else { unread = true; return }
        title = d["title"].str; kind = d["kind"].str; note = d["note"].str
        hasDate = !d["due"].str.isEmpty; monthOnly = d["precision"].str == "month"
        date = healthDay.date(from: d["due"].str) ?? date
        every = d["repeat_months"].int ?? 0; lead = d["remind_days"].int ?? 0
        was = (healthDay.string(from: date), lead)
    }
    private func save() {
        var a: [String: Any] = ["title": title, "kind": kind, "note": note, "due": hasDate ? healthDay.string(from: date) : ""]
        if hasDate {
            if every > 0 { a["repeat_months"] = every }
            if lead > 0 { a["remind_days"] = lead }
            if monthOnly { a["precision"] = "month" }
        }
        if id != 0 { a["id"] = id }
        if core.perform("health.deadlines.save", a) != nil { MacHealthAlerts.changed(core, ask: hasDate && lead > 0); close() }
    }
}

// MARK: - Avvisi

/// Gli avvisi di visite e scadenze su questo Mac. Le regole sono quelle del telefono (`HealthReminders`): qui si decide solo quando rifarli.
@MainActor
enum MacHealthAlerts {
    private static var task: Task<Void, Never>?
    #if DEBUG
    /// Per il collaudo: con un archivio di prova gli avvisi non si toccano, si conta quante volte si sarebbero rifatti.
    static var rounds = 0
    #endif
    /// Con un archivio di prova niente avvisi: i dati inventati non devono suonare sul Mac di chi prova.
    private static var works: Bool { !CraftLaunch.isTrial && !CraftStore.noHealth && HealthReminders.supported }

    /// Rifà gli avvisi dopo una modifica. `ask`: la persona ha appena scelto un avviso, quindi si può chiedere il permesso.
    static func changed(_ core: CoreStore, ask: Bool = false) {
        #if DEBUG
        rounds += 1
        #endif
        guard works else { return }
        let before = task
        task = Task {
            await before?.value   // due giri insieme si cancellerebbero gli avvisi a vicenda
            if ask { _ = await HealthReminders.requestIfNeeded() }
            UNUserNotificationCenter.current().delegate = NotificationPresenter.shared   // senza, con la finestra davanti l'avviso non si vede
            await HealthReminders.sync(core)
        }
    }
    static func denied() async -> Bool { works ? await HealthReminders.status() == .denied : false }
}

/// Sotto la scelta di un avviso: dove arriva, o perché non può arrivare.
struct HealthReminderNote: View {
    /// Perché non suonerà, se non suonerà.
    var mute: MoreReminders.Mute?
    /// Scelto adesso. Uno di prima può aver già suonato: di quello non si dice né che arriva né che non può.
    var fresh = true
    @State private var off = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if off || fresh || mute == nil || mute == .off {
                Text(off ? L10n.s(Self.words(true)) : mute?.words ?? L10n.s(Self.words(false)))
                    .deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
            }
            if off { Button("Apri le impostazioni") { HealthReminders.openSettings() }.buttonStyle(.deskLink) }
        }.task { off = await MacHealthAlerts.denied() }
    }
    private static func words(_ off: Bool) -> String {
        #if os(iOS)
        off ? "Le notifiche di WellCraft sono spente su questo telefono: l’avviso non può arrivare." : "L’avviso arriva su questo telefono. Se usi WellCraft anche sul Mac, arriva anche lì."
        #else
        off ? "Le notifiche di WellCraft sono spente su questo Mac: l’avviso non può arrivare." : "L’avviso arriva su questo Mac. Se hai Salute anche sul telefono, arriva anche lì."
        #endif
    }
}

/// Quando avvisare di una visita, in minuti prima. -1 è il giorno prima alle 18:00; un valore scritto altrove resta fra le scelte.
struct HealthReminderPick: View {
    @Binding var minutes: Int
    static let choices = [(0, "Nessun avviso"), (30, "30 minuti prima"), (60, "1 ora prima"), (120, "2 ore prima"), (-1, "Il giorno prima alle 18:00"), (1440, "1 giorno prima, alla stessa ora")]
    var body: some View {
        Picker("Promemoria", selection: $minutes) {
            ForEach(Self.choices, id: \.0) { Text(L10n.s($0.1)).tag($0.0) }
            if !Self.choices.contains(where: { $0.0 == minutes }) { Text("\(minutes) minuti prima").tag(minutes) }
        }
    }
}

// MARK: - Misura

/// Un tipo di misura di Salute. Il peso non c'è: sta in Nutrizione. `from` dice dove sta scritta: fra le misure di Salute,
/// fra quelle del corpo (giro vita e simili) o fra le notti del Diario.
struct MacMeasureKind: Identifiable, Hashable {
    enum Source { case health, body, sleep }
    let id: String, label: String, unit: String
    var from = Source.health
    static let sleep = MacMeasureKind(id: "sleep", label: "Sonno", unit: "h", from: .sleep)
    static let all: [MacMeasureKind] = [
        .init(id: "pressure", label: "Pressione", unit: "mmHg"), sleep,
        .init(id: "heart_rate", label: "Frequenza cardiaca", unit: "bpm"), .init(id: "glucose", label: "Glicemia", unit: "mg/dL"),
        .init(id: "temperature", label: "Temperatura", unit: "°C"), .init(id: "spo2", label: "Saturazione", unit: "%"),
        .init(id: "waist", label: "Vita", unit: "cm", from: .body), .init(id: "chest", label: "Torace", unit: "cm", from: .body),
        .init(id: "hips", label: "Fianchi", unit: "cm", from: .body), .init(id: "arm", label: "Braccio", unit: "cm", from: .body),
        .init(id: "thigh", label: "Coscia", unit: "cm", from: .body), .init(id: "body_fat", label: "Grasso corporeo", unit: "%", from: .body),
    ]
    static func of(_ id: String) -> MacMeasureKind { all.first { $0.id == id } ?? .init(id: id, label: id, unit: "", from: .body) }
    /// 432 → «7 h 12 min».
    static func night(_ minutes: Int) -> String { minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min" }
}

/// Una misura, nuova o da correggere. `id` 0 = nuova; per il sonno la notte si indica con il suo giorno (`night`).
struct MeasureForm: View {
    @EnvironmentObject private var core: CoreStore
    let id: Int
    let kind: String
    var night: String? = nil
    let close: () -> Void
    @State private var type = "pressure"
    @State private var value = ""
    @State private var value2 = ""
    @State private var date = Date()
    @State private var note = ""
    @State private var unit = ""
    @State private var source = "manual"
    @State private var loaded = false
    @State private var unread = false

    /// La notte com'era, con i suoi orari.
    @State private var slept = J(nil)
    /// I valori com'erano, con tutte le cifre.
    @State private var was: (Double?, Double?) = (nil, nil)

    private var spec: MacMeasureKind { .of(type) }
    private var isNew: Bool { id == 0 && night == nil }
    private var day: String { night ?? healthDay.string(from: date) }
    /// La notte che si cambia: quella aperta, o quella che nel giorno scelto c'è già. Anche così gli orari restano, se tornano.
    private var old: J { isNew ? JournalCheckin.sleep(core, day) : slept }
    /// Virgola o punto.
    private static func number(_ s: String, _ was: Double? = nil) -> Double? {
        Fmt.read(s, was: was, digits: 3).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }
    /// Per il sonno: ore e minuti, uno dei due può mancare.
    private var minutes: Int? {
        func part(_ s: String) -> Int? { let x = s.trimmingCharacters(in: .whitespaces); return x.isEmpty ? 0 : Int(x) }
        guard let h = part(value), let m = part(value2), (0...24).contains(h), (0...59).contains(m), (1...1440).contains(h * 60 + m) else { return nil }
        return h * 60 + m
    }
    private var ready: Bool { spec.from == .sleep ? minutes != nil : !HealthNumberAsk.open(value, was.0) && !(type == "pressure" && HealthNumberAsk.open(value2, was.1)) && Self.number(value) != nil && (type != "pressure" || Self.number(value2) != nil) && (type != "body_fat" || (Self.number(value) ?? 0) <= 100) }

    var body: some View {
        FormSheet(title: isNew ? L10n.s("Nuova misura") : L10n.s("Modifica misura"), canSave: ready, unread: unread, save: save, cancel: close) {
            if isNew {
                Picker("Misura", selection: $type) { ForEach(MacMeasureKind.all) { Text(L10n.s($0.label)).tag($0.id) } }.deskRow("Misura", menu: true)
            } else { Text(L10n.s(spec.label)).deskType(.body, .semibold).frame(minHeight: 36) }
            if spec.from == .sleep { sleepRows } else {
                field(type == "pressure" ? "Massima" : "Valore", $value, isNew || unit.isEmpty ? spec.unit : unit)
                HealthNumberAsk(text: $value, was: was.0)
                if type == "pressure" { field("Minima", $value2, isNew || unit.isEmpty ? spec.unit : unit); HealthNumberAsk(text: $value2, was: was.1) }
                DeskMoment(title: "Data", date: $date, time: spec.from != .body, until: Date())
                if spec.from == .health { TextField("Nota", text: $note, prompt: Text(""), axis: .vertical).lineLimit(1...4).deskRow("Nota", multiline: true) }
            }
        }
        .onAppear(perform: load)
        .deskDraft([type, value, value2, healthTime.string(from: date), note])
        .onChange(of: type) { _, _ in if isNew { value = ""; value2 = "" } }
    }
    @ViewBuilder private var sleepRows: some View {
        field("Ore", $value, "h")
        field("Minuti", $value2, "min")
        if isNew { DatePicker("Giorno del risveglio", selection: $date, in: ...Date(), displayedComponents: .date).deskRow("Giorno del risveglio") }
        else { Text("Notte finita il \(HealthFmt.dayMonth(night))").deskType(.body) }
        if SleepTimes.lost(old, minutes) { Text(verbatim: SleepTimes.note).deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true) }
        // Una notte è una riga sola: scrivere di nuovo la stessa la cambia, e va detto prima.
        if isNew, let m = old["minutes"].int {
            Text("Per questa notte c’è già \(MacMeasureKind.night(m)). Se salvi, il valore nuovo prende il suo posto.").deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
        }
        Text("È lo stesso sonno che vedi nel Diario.").deskType(.note).foregroundStyle(DeskSub())
    }
    private func field(_ title: String, _ text: Binding<String>, _ unit: String) -> some View {
        HStack(spacing: 8) {
            TextField(L10n.s(title), text: text, prompt: Text("")).accessibilityLabel(L10n.s(title)).multilineTextAlignment(.trailing).deskWidth(DeskTouch.least > 0 ? 84 : 110).deskDigits()
            Text(verbatim: unit).deskType(.body).foregroundStyle(DeskSub()).deskWidth(52)
        }.deskRow(title, named: false)
    }
    private func load() {
        guard !loaded else { return }
        loaded = true
        if MacMeasureKind.all.contains(where: { $0.id == kind }) || !isNew { type = kind }
        date = min(healthTime.date(from: "\(core.today)T\(core.nowTime):00") ?? Date(), Date())
        if let night {
            guard let l = core.opened("sleep.list", ["from": night, "to": night]), let m = l[0]["minutes"].int else { unread = true; return }
            slept = l[0]; value = "\(m / 60)"; value2 = "\(m % 60)"; return
        }
        let body = spec.from == .body
        guard id != 0 else { return }
        guard let m = core.opened(body ? "training.body.list" : "health.measurements.list", id: id) else { unread = true; return }
        was = (m["value"].double, m["value2"].double)
        value = m["value"].double.map { Fmt.typed($0, digits: 3) } ?? ""; value2 = m["value2"].double.map { Fmt.typed($0, digits: 3) } ?? ""
        date = HealthFmt.date(m[body ? "date" : "at"].string) ?? date
        unit = m["unit"].str; note = m["note"].str; source = m["source"].str
    }
    private func save() {
        if spec.from == .sleep {
            guard let minutes else { return }
            var night = old
            if isNew { do { guard let n = try SleepTimes.now(core, day, seen: old) else { return }; night = n } catch { core.failure = error as? CoreFailure; return } }
            if core.perform("sleep.save", SleepTimes.args(day, minutes, old: night)) != nil { close() }
            return
        }
        guard ready, let v = Self.number(value, was.0) else { return }
        let body = spec.from == .body
        var a: [String: Any] = ["kind": type, "value": v, "unit": isNew || unit.isEmpty ? spec.unit : unit]
        if id != 0 { a["id"] = id }
        if body { a["date"] = healthDay.string(from: date) }
        else {
            a["at"] = healthTime.string(from: date); a["note"] = note; a["source"] = source.isEmpty ? "manual" : source
            if type == "pressure", let low = Self.number(value2, was.1) { a["value2"] = low }
        }
        if core.perform(body ? "training.body.save" : "health.measurements.save", a) != nil { close() }
    }
}

// MARK: - Nota

struct NoteForm: View {
    @EnvironmentObject private var core: CoreStore
    let id: Int
    let close: () -> Void
    @State private var text = ""
    @State private var date = Date()
    @State private var loaded = false
    @State private var unread = false
    var body: some View {
        FormSheet(title: id == 0 ? L10n.s("Nuova nota") : L10n.s("Modifica nota"), canSave: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, unread: unread, save: save, cancel: close) {
            DeskMoment(title: "Data", date: $date)
            TextField("Nota", text: $text, prompt: Text("Cosa vuoi annotare?"), axis: .vertical).lineLimit(5...14).deskRow("Nota", multiline: true)
        }.onAppear {
            guard !loaded else { return }
            loaded = true
            date = healthTime.date(from: "\(core.today)T\(core.nowTime):00") ?? Date()
            guard id != 0 else { return }
            guard let n = core.opened("health.journal.list", id: id) else { unread = true; return }
            text = n["text"].str; date = healthTime.date(from: String(n["at"].str.prefix(19))) ?? date
        }.deskDraft([text, healthTime.string(from: date)])
    }
    private func save() {
        var a: [String: Any] = ["text": text, "at": healthTime.string(from: date)]
        if id != 0 { a["id"] = id }
        if core.perform("health.journal.save", a) != nil { close() }
    }
}

// MARK: - File del documento

/// Il file scelto nel modulo di un documento. Si copia accanto all'archivio solo al salvataggio: se si annulla non resta niente.
struct HealthFilePick: Equatable {
    var chosen: URL?
    var removed = false
    /// Copia temporanea di un'immagine trascinata da un'altra app, da togliere quando il modulo si chiude.
    var temporary: URL?
    var problem: String?
    /// Id del documento, dopo il salvataggio.
    var savedID: Int?

    mutating func choose(_ url: URL, temporary isTemporary: Bool = false) {
        guard MacHealthFiles.type(url.pathExtension) != nil else {
            if isTemporary { try? FileManager.default.removeItem(at: url) }
            problem = L10n.s("Si può allegare un PDF o un'immagine."); return
        }
        discard()
        chosen = url; removed = false; problem = nil; temporary = isTemporary ? url : nil
    }
    mutating func remove() { discard(); chosen = nil; removed = true; problem = nil }
    mutating func discard() { if let t = temporary { try? FileManager.default.removeItem(at: t) }; temporary = nil }

    /// Salva i campi con il file. Se il salvataggio non riesce la copia si toglie e il file di prima resta.
    @MainActor mutating func save(_ core: CoreStore, _ fields: [String: Any], old: String?) -> Bool {
        var a = fields, copy: URL?
        if let src = chosen, let type = MacHealthFiles.type(src.pathExtension) {
            let name = UUID().uuidString + "." + src.pathExtension.lowercased(), to = MacHealthFiles.directory.appendingPathComponent(name)
            do { try FileManager.default.copyItem(at: src, to: to) } catch { problem = L10n.s("Non riesco a leggere il file."); return false }
            ImageClean.clean(fileAt: to)
            #if os(iOS)
            HealthFiles.protect(to)
            #endif
            copy = to; a["file_path"] = name; a["file_type"] = type
        } else if removed { a["file_path"] = ""; a["file_type"] = "" }
        guard let r = core.perform("health.documents.save", a) else {
            if let copy { try? FileManager.default.removeItem(at: copy) }
            return false
        }
        savedID = r["id"].int
        // Tolto dalla persona: va via, se nessun'altra voce lo usa. Sostituito: resta anche finché una copia dei dati lo nomina.
        if copy != nil || removed, !(old ?? "").isEmpty { FileKeeper.shared.released(core) }
        discard()
        return true
    }
}

/// Riga del file nel modulo: si sceglie, si trascina, si toglie.
struct HealthFileField: View {
    @Binding var pick: HealthFilePick
    /// Nome del file già salvato con il documento, se c'è.
    let saved: String?
    @State private var over = false
    #if os(iOS)
    @State private var scanning = false
    @State private var choosing = false
    @State private var photo: PhotosPickerItem?
    #endif
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let has = !pick.removed && !(saved ?? "").isEmpty, here = has && MacHealthFiles.url(saved) != nil
        VStack(alignment: .leading, spacing: 8) {
            #if os(iOS)
            phone(t, has: has, here: here)
            #else
            HStack(spacing: 10) {
                Image(systemName: "paperclip").foregroundStyle(t.sub)
                Text(L10n.s(pick.chosen?.lastPathComponent ?? (here ? "File allegato" : has ? "Il file è su un altro dispositivo" : "Trascina qui un PDF o un'immagine")))
                    .deskType(.body).lineLimit(pick.chosen == nil ? 2 : 1).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if pick.chosen != nil || here { Button("Togli il file") { pick.remove() }.buttonStyle(.deskLink) }
                Button(L10n.s(pick.chosen != nil || has ? "Cambia file…" : "Scegli file…"), action: browse)
            }
            #endif
            Text(L10n.s(has && !here && pick.chosen == nil ? "Se ne scegli uno qui, il documento non apre più quello sull'altro dispositivo."
                        : DeskTouch.least > 0 ? "Il file resta su questo telefono: agli altri dispositivi arrivano solo le informazioni scritte qui."
                        : "Il file resta su questo Mac: agli altri dispositivi arrivano solo le informazioni scritte qui."))
                .deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            if let p = pick.problem { Text(p).deskType(.note).foregroundStyle(.red) }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(over ? t.accent(.health).opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(over ? t.accent(.health) : t.rule, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        .onDrop(of: HealthDrop.types, isTargeted: $over) { items in HealthDrop.read(Array(items.prefix(1))) { u, temporary in pick.choose(u, temporary: temporary) } }
    }
    #if os(iOS)
    /// Sul telefono un documento si fotografa, si prende dalle Foto o da File.
    private func phone(_ t: CraftTheme, has: Bool, here: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "paperclip").foregroundStyle(t.sub).accessibilityHidden(true)
                Text(L10n.s(pick.chosen == nil ? (here ? "File allegato" : has ? "Il file è su un altro dispositivo" : "Nessun file scelto") : pick.temporary == nil ? pick.chosen?.lastPathComponent ?? "" : pick.chosen?.pathExtension == "pdf" ? "Scansione" : "Foto"))
                    .deskType(.body).lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
            }
            DeskLinks {
                Menu {
                    if VNDocumentCameraViewController.isSupported { Button("Scansiona con la fotocamera") { scanning = true } }
                    Button("Scegli dalle Foto") { choosing = true }
                    Button("Scegli da File", action: browse)
                } label: { Text(L10n.s(pick.chosen != nil || has ? "Cambia file…" : "Scegli file…")) }.menuStyle(.button).buttonStyle(.desk)
                if pick.chosen != nil || here { Button("Togli il file") { pick.remove() }.buttonStyle(.deskLink) }
            }
        }
        .photosPicker(isPresented: $choosing, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task {
                if let d = try? await item.loadTransferable(type: Data.self) { keep(d, item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg") }
                else { pick.problem = L10n.s("Non sono riuscito a leggere la foto.") }
            }
        }
        .fullScreenCover(isPresented: $scanning) {
            HealthScanner { images in
                scanning = false
                if let d = HealthFiles.pdfData(from: images) { keep(d, "pdf") } else { pick.problem = L10n.s("La scansione non ha prodotto pagine.") }
            } onCancel: { scanning = false } onFail: { m in pick.problem = String(localized: "Scansione non riuscita: \(m)") }.ignoresSafeArea()
        }
    }
    /// Una copia temporanea, che si toglie quando il modulo si chiude.
    private func keep(_ d: Data, _ ext: String) {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        if (try? d.write(to: u, options: .completeFileProtection)) != nil { pick.choose(u, temporary: true) } else { pick.problem = L10n.s("Non riesco a leggere il file.") }
    }
    #endif
    private func browse() {
#if os(macOS)
        let p = NSOpenPanel(); p.allowedContentTypes = [.pdf, .image]; p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url { pick.choose(u) }
#else
        PhoneFiles.pick([.pdf, .image]) { if let u = $0.first { pick.choose(u) } }
#endif
    }
}
#endif

/// Ciò che si trascina da Finder, Anteprima, Foto o Mail, un file alla volta.
enum HealthDrop {
    static let types: [UTType] = [.fileURL, .pdf, .image]
    /// `each`: il file e se è una copia temporanea, da togliere dopo l'uso.
    static func read(_ items: [NSItemProvider], each: @escaping @MainActor (URL, Bool) -> Void) -> Bool {
        var taken = false
        for item in items {
            if item.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = item.loadObject(ofClass: URL.self) { u, _ in if let u { Task { @MainActor in each(u, false) } } }
                taken = true; continue
            }
            // Da Anteprima, Foto o Mail arriva il contenuto e non il file: la copia del sistema sparisce subito, se ne tiene una fino alla chiusura.
            guard let type = [UTType.pdf, .image].first(where: { item.hasItemConformingToTypeIdentifier($0.identifier) }) else { continue }
            _ = item.loadFileRepresentation(forTypeIdentifier: type.identifier) { u, _ in
                guard let u else { return }
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                let to = dir.appendingPathExtension(u.pathExtension.isEmpty ? (type == .pdf ? "pdf" : "png") : u.pathExtension)
                guard (try? FileManager.default.copyItem(at: u, to: to)) != nil else { return }
                Task { @MainActor in each(to, true) }
            }
            taken = true
        }
        return taken
    }
}
