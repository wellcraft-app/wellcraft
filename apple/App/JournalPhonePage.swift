#if os(iOS)
import SwiftUI
import Combine
import UIKit

/// Il Diario sul telefono: gli stessi pezzi del Mac su una colonna. In basso, dove arriva il pollice, un pulsante solo:
/// «Scrivi», che diventa «Salva check-in» quando ci sono risposte da salvare. Non dipende da Salute, che nell'App Store non c'è.
struct JournalPhonePage: View {
    enum Place: String { case checkin, write, reread, kept }
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.craftSwipe) private var swipe
    /// Il giorno che si guarda; nessuno: oggi. Così a mezzanotte la pagina passa da sola al giorno nuovo.
    @State private var chosen: String?
    @State private var drafts: [String: PsycheDraft] = [:]
    @State private var editing: String?
    @State private var editor: PsycheEditor?
    @State private var days = 28
    @State private var typing = false
    @ObservedObject private var open = OpenDrafts.shared

    private var date: String { chosen ?? core.today }

    var body: some View {
        let _ = CraftPerf.body("diario")
        let t = CraftTheme(dark: scheme == .dark)
        let o = core.openError == nil ? core.get("mind.overview", ["date": date]) : J(nil), ready = core.openError == nil
        ScrollViewReader { proxy in
            PhoneBoardPage(area: .mind, place: .mind, widgets: ready ? Self.widgets : []) { _ in
                PhoneHeader(title: "Diario", area: .mind)
            } lead: {
                if let e = core.openError { TodayErrorCard(message: e.message) { core.refresh() } }
                else {
                    PhoneTile(icon: "calendar", area: .mind) { JournalWeek(week: o["week"].array, selected: date, today: core.today, pick: go) }
                    PsycheSyncNotice()
                }
            } content: { id in widget(id, o, proxy) } tail: {
                if ready {
                    JournalHelp().padding(.horizontal, 4)
                    if JournalKept.hasAny(core) { PhoneTile(icon: "folder", area: .mind) { JournalKept() }.id(Place.kept.rawValue) }
                }
            }
            .onAppear { take(proxy) }.modifier(SleepLook())
            // La pagina può essere già pronta fuori dallo schermo: la richiesta si riprende anche a passaggio finito.
            .onReceive(swipe?.$moving.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()) { if !$0 { take(proxy) } }
        }
        // Con la tastiera aperta il pulsante si toglie: non deve coprire quello che si sta scrivendo.
        .safeAreaInset(edge: .bottom, spacing: 0) { if !typing, core.openError == nil { primary(t) } }
        .craftPageBackground(t.background, root: true).foregroundStyle(t.ink)
        .onReceive(NotificationCenter.default.publisher(for: OpenDrafts.gone)) { _ in drafts = [:]; editing = nil; editor = nil }
        .sheet(item: $editor) { PsycheEntryEditor(editor: $0).environmentObject(core) }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
    }

    private static let widgets = [PhoneWidget("tempo", "Tempo per te"), PhoneWidget("checkin", "Come va oggi?"), PhoneWidget("write", "Scrivi"), PhoneWidget("pause", "Medita o fai una pausa"),
                                  PhoneWidget("reread", "Rileggi"), PhoneWidget("risposte", "Giorno per giorno")]
    /// Gli id dei riquadri sono anche i punti a cui la pagina scorre (`Place`).
    @ViewBuilder private func widget(_ id: String, _ o: J, _ proxy: ScrollViewProxy) -> some View {
        switch id {
        case "checkin":
            PhoneTile(icon: "check", area: .mind) {
                JournalPhoneCheckin(date: date, saved: o["checkin"], drafts: $drafts, editing: Binding(get: { editing == date }, set: { editing = $0 ? date : nil }))
            }.id("\(date) \(open.era)")
        case "tempo": PhoneTile(icon: "calendar", area: .mind) { JournalHead(title: L10n.s("Tempo per te")); TimeForYou() }
        case "write": PhoneTile(icon: "pencil", area: .mind) { JournalWriting(write: write) }
        case "pause": PhoneTile(icon: "moon", area: .mind) { JournalPauses(write: write) }
        case "reread":
            PhoneTile(icon: "search", area: .mind) {
                JournalPhoneReread(date: date, overview: o, go: { d, stay in go(d); if stay { scroll(proxy, .reread) } }, open: open) { checkin(date, proxy) }
            }
        default: PhoneTile(icon: "pulse", area: .mind) { chart }
        }
    }
    @ViewBuilder private var chart: some View {
        let span: [String: Any] = ["from": JournalWords.shift(core.today, 1 - days), "to": core.today, "limit": 92]
        let rows = core.get("mind.checkin.list", span)["checkins"].array
        JournalHead(title: L10n.s("Giorno per giorno"))
        Picker("Periodo", selection: $days) { Text("7 giorni").tag(7); Text("28 giorni").tag(28); Text("90 giorni").tag(90) }.pickerStyle(.segmented).labelsHidden()
        if rows.isEmpty { JournalEmpty(text: "In questo periodo non ci sono check-in. Quando ne salvi uno, le risposte compaiono qui.") }
        else { JournalChart(checkins: rows, nights: core.get("sleep.list", span).array, days: days, today: core.today) }
    }

    private func primary(_ t: CraftTheme) -> some View {
        let draft = drafts[date], ready = draft?.sleepWrong != true
        return Button { if draft != nil { save() } else { write("journal.free") } } label: {
            Text(L10n.s(draft == nil ? "Scrivi" : "Salva check-in")).todayFont(17, .semibold).foregroundStyle(t.onAction).multilineTextAlignment(.center).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 50).background(t.action, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(CraftPressStyle()).disabled(!ready).opacity(ready ? 1 : 0.45)
        .padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: 620).frame(maxWidth: .infinity).background(t.background)
    }

    // MARK: Azioni

    private func go(_ day: String) { chosen = day >= core.today ? nil : day }
    private func scroll(_ proxy: ScrollViewProxy, _ to: Place) { DispatchQueue.main.async { proxy.scrollTo(to.rawValue, anchor: .top) } }
    private func take(_ proxy: ScrollViewProxy) {
        guard let g = router.take({ $0 == .checkin || $0 == .write }) else { return }
        chosen = nil
        if g == .checkin { checkin(core.today, proxy) } else { scroll(proxy, .write); write("journal.free") }
    }
    /// Anche se il riquadro è nascosto: chi lo chiede da Oggi o da «Rileggi» deve poter rispondere.
    private func checkin(_ day: String, _ proxy: ScrollViewProxy) {
        PhoneBoards.shared.called[CraftArea.mind.rawValue] = Place.checkin.rawValue
        editing = day; scroll(proxy, .checkin)
    }
    private func save() {
        guard let d = drafts[date], JournalCheckin.save(core, date, d, was: JournalDraft.base(date)) else { return }
        drafts[date] = nil; editing = nil; PhoneBoards.shared.called[CraftArea.mind.rawValue] = nil
        AccessibilityNotification.Announcement(L10n.s("Check-in salvato")).post()
    }
    /// Ciò che si scrive di nuovo nasce sempre oggi.
    private func write(_ key: String) {
        guard let p = core.get("mind.prompts")["prompts"].array.first(where: { $0["key"].str == key }) else { return }
        chosen = nil; editor = PsycheEditor(prompt: p)
    }
    private func open(_ e: J) {
        editor = PsycheEditor(entry: core.get("mind.entries.get", ["id": e["id"].int ?? 0])["entry"], prompts: core.get("mind.prompts")["prompts"].array)
    }
}

/// Aperto se oggi non c'è ancora; salvato, diventa una riga. Un giorno passato vuoto resta una riga. Si salva dal pulsante in basso.
private struct JournalPhoneCheckin: View {
    let date: String
    let saved: J
    @Binding var drafts: [String: PsycheDraft]
    @Binding var editing: Bool
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var state = JournalDraft()

    private var today: Bool { date == core.today }
    private var title: String { today ? L10n.s("Come va oggi?") : String(localized: "Com’è andata \(Fmt.italian("EEEE d MMMM").string(from: CoreStore.dayFormatter.date(from: date) ?? Date()))?") }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), sleep = JournalCheckin.sleep(core, date)
        let form = editing || drafts[date] != nil || (saved.isNull && today)
        VStack(alignment: .leading, spacing: 12) {
            JournalHead(title: title) { trail(form) }
            if form {
                JournalQuestions(draft: $state.draft, sleepFromHealth: sleep["source"].str == "health", slept: sleep, proposal: today ? AnyView(proposal(invites: true)) : nil)
                if state.changed || editing && !(saved.isNull && today) { JournalLink(title: L10n.s("Annulla"), spoken: L10n.s("Check-in")) { state.reset(); drafts[date] = nil; editing = false } }
            } else {
                summary(sleep, t)
                if today { proposal(invites: false) }
            }
        }
        .animation(CraftMotion.animation(.content), value: form)
        .onChange(of: PsycheDraft(saved, sleep: sleep), initial: true) { _, stored in state.receive(stored, day: date, kept: drafts[date]) }
        .onChange(of: state.draft) { if state.loaded { drafts[date] = state.changed ? state.draft : nil } }
        // Salvata dal pulsante in basso: i campi tornano a ciò che c'è nell'archivio.
        .onChange(of: drafts[date] == nil) { _, gone in if gone, state.changed { state.reset() } }
    }
    /// La proposta ha una scheda sua: dentro questa si allarga fino al bordo, così le parole restano allineate.
    private func proposal(invites: Bool) -> some View { SleepProposal(invites: invites).padding(.horizontal, -16) }

    private func trail(_ form: Bool) -> some View {
        HStack(spacing: 8) {
            if !form {
                let name = L10n.s(saved.isNull ? "Aggiungi" : today ? "Aggiorna" : "Modifica")
                JournalLink(title: name, spoken: L10n.s("Check-in")) { editing = true }
            }
            if today { JournalBell(practice: .checkin) }
        }
    }
    @ViewBuilder private func summary(_ sleep: J, _ t: CraftTheme) -> some View {
        let line = JournalCheckin.line(saved, sleep: sleep), at = saved["created_at"].str
        if saved.isNull, line.isEmpty { JournalEmpty(text: "In questo giorno non c’è un check-in.") }
        else {
            VStack(alignment: .leading, spacing: 4) {
                if !line.isEmpty { Text(verbatim: line).todayFont(15).fixedSize(horizontal: false, vertical: true) }
                if !saved["note"].str.isEmpty { Text(verbatim: saved["note"].str).todayFont(14).foregroundStyle(t.sub).lineLimit(2) }
                if at.hasPrefix(date) { Text("Salvato alle \(Fmt.time(at))").todayFont(13).foregroundStyle(t.sub) }
            }.accessibilityElement(children: .combine)
        }
    }
}

private struct JournalPhoneReread: View {
    let date: String
    let overview: J
    /// Il giorno, e se tenere «Rileggi» in vista: passando da oggi il check-in sopra cambia altezza e le frecce scapperebbero dal dito.
    let go: (String, Bool) -> Void
    let open: (J) -> Void
    let checkin: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var searching = false
    @State private var text = ""
    @State private var query = ""
    @State private var choosing = false
    @FocusState private var typing: Bool

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 10) {
            JournalHead(title: L10n.s("Rileggi")) {
                if searching { JournalLink(title: L10n.s("Chiudi la ricerca"), run: stop) } else { JournalLink(title: L10n.s("Cerca"), spoken: L10n.s("Rileggi")) { searching = true } }
            }
            if searching {
                TextField("Cerca", text: $text, prompt: Text("Una parola che hai scritto").foregroundColor(t.sub)).textFieldStyle(.plain).todayFont(16).focused($typing).submitLabel(.search)
                    .padding(.horizontal, 14).frame(minHeight: 46).background(t.ink.opacity(t.dark ? 0.10 : 0.06), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel("Cerca nel Diario").onAppear { typing = true }
                if !query.isEmpty { JournalSearch(query: query) { stop(); go($0, true) } }
            } else {
                stepper(t)
                JournalDayList(date: date, overview: overview, open: open, checkin: checkin)
            }
        }
        .task(id: text) {
            // Si cerca quando la persona smette di scrivere.
            if !text.isEmpty { try? await Task.sleep(nanoseconds: 250_000_000) }
            if !Task.isCancelled { query = text.trimmingCharacters(in: .whitespaces) }
        }
        .sheet(isPresented: $choosing) { calendar(t) }
    }
    private func stop() { searching = false; text = ""; query = "" }

    private func stepper(_ t: CraftTheme) -> some View {
        let today = date == core.today, name = today ? L10n.s("Oggi") : JournalWords.day(date)
        return HStack(spacing: 4) {
            arrow("back", "Giorno precedente", t) { move(JournalWords.shift(date, -1)) }
            Button { choosing = true } label: { Text(name).todayFont(15, .semibold).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle()) }
                .buttonStyle(CraftPressStyle()).accessibilityLabel("Scegli un giorno").accessibilityValue(name)
            arrow("right", "Giorno successivo", t) { move(JournalWords.shift(date, 1)) }.disabled(today).opacity(today ? 0.35 : 1)
        }.background(t.ink.opacity(t.dark ? 0.08 : 0.04), in: RoundedRectangle(cornerRadius: 14))
    }
    private func arrow(_ icon: String, _ label: String, _ t: CraftTheme, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { CraftIcon(name: icon, size: 18).foregroundStyle(t.ink).frame(width: 48, height: 44).contentShape(Rectangle()) }.buttonStyle(CraftPressStyle()).accessibilityLabel(L10n.s(label))
    }
    private func move(_ day: String) { go(day, date == core.today || day == core.today) }

    private func calendar(_ t: CraftTheme) -> some View {
        let now = CoreStore.dayFormatter.date(from: core.today) ?? Date()
        return ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Scegli un giorno").todayFont(17, .semibold).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 12)
                    JournalLink(title: L10n.s("Chiudi")) { choosing = false }
                }
                DatePicker("Scegli un giorno", selection: Binding(get: { CoreStore.dayFormatter.date(from: date) ?? now }, set: { move(CoreStore.dayFormatter.string(from: $0)); choosing = false }), in: ...now, displayedComponents: .date)
                    .datePickerStyle(.graphical).labelsHidden()
                if date != core.today { JournalLink(title: L10n.s("Torna a oggi")) { move(core.today); choosing = false } }
            }.padding(20)
        }.foregroundStyle(t.ink).tint(t.accent(.mind)).presentationDetents([.medium, .large]).presentationBackground(t.surface)
    }
}
#endif
