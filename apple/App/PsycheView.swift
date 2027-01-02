import SwiftUI

// Psiche: benessere psicofisico senza punteggi né giudizi. Comandi `mind.*`.
// Check-in, scrittura, pause con timer, piano personale e persone a cui rivolgersi.

struct PsycheView: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    /// Le cinque risposte del check-in, 0 = non detto.
    @State private var answers: [String: Int] = [:]
    @State private var note = ""
    @State private var plan: [String: String] = [:]
    /// Il giorno della bozza e ciò che era salvato: se la persona ha cambiato qualcosa, nessun ricarico glielo toglie.
    @State private var day = ""
    @State private var savedCheckin: [String: String] = [:]
    @State private var savedPlan: [String: String] = [:]
    @State private var contact = PsycheContact()
    @State private var editor: PsycheEditor?
    @State private var removing: PsycheRemoval?
    @State private var editingCheckin = false
    @State private var justSaved = false
    @FocusState private var focusedField: PsycheFieldID?

    private static let scales = [("stress", "Stress"), ("energy", "Energia"), ("mood", "Umore"), ("sleep", "Come hai dormito"), ("mental_load", "Pensieri per la testa")]
    private static let planFields = [("early_signals", "Segnali precoci che riconosci"), ("what_helps", "Che cosa ti aiuta"), ("what_to_avoid", "Che cosa preferisci evitare"),
                                     ("first_steps", "Primi passi concreti"), ("evening_routine", "Routine serale")]
    private var accent: Color { CraftTheme(dark: scheme == .dark).accent(.mind) }

    var body: some View {
        let o = core.get("mind.overview", ["date": core.today])
        let mine = core.get("mind.plan.get")
        HealthPage(title: "Diario", root: true, area: .mind) {
            PsycheSyncNotice()
            roadmap(o)
            checkin(o["checkin"])
            practices(o)
            if !o["recent"].array.isEmpty { recent(o["recent"].array) }
            trends(o["trends"])
            planCard
            people(mine["contacts"].array)
            HealthCard(padding: EdgeInsets(top: 14, leading: 17, bottom: 14, trailing: 17)) {
                AreaHelp(page: .mind)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .task(id: justSaved) { if justSaved { try? await Task.sleep(nanoseconds: 4_000_000_000); justSaved = false } }
        // Si ricarica al cambio di giorno e quando la riga cambia altrove (altro dispositivo, la tua IA).
        .onChange(of: core.today + o["checkin"]["updated_at"].str, initial: true) { if draft == savedCheckin { loadCheckin(o["checkin"]) } }
        .onChange(of: mine["plan"]["updated_at"].str, initial: true) {
            if plan == savedPlan { loadPlan(mine["plan"]) }
        }
        .sheet(item: $editor) { PsycheEntryEditor(editor: $0).environmentObject(core) }
        .confirmationDialog(removing?.question ?? "", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { r in
            Button("Elimina", role: .destructive) { core.perform(r.command, ["id": r.id]) }
            Button("Annulla", role: .cancel) {}
        }
    }

    private func loadCheckin(_ c: J) {
        answers = Dictionary(uniqueKeysWithValues: Self.scales.map { ($0.0, c[$0.0].int ?? 0) })
        note = c["note"].str
        day = core.today; savedCheckin = draft
    }

    private var draft: [String: String] { answers.filter { $0.value > 0 }.mapValues(String.init).merging(note.isEmpty ? [:] : ["note": note]) { a, _ in a } }

    private func loadPlan(_ p: J) {
        plan = Dictionary(uniqueKeysWithValues: Self.planFields.map { ($0.0, p[$0.0].str) }); savedPlan = plan
    }

    // MARK: Check-in

    /// Roadmap della giornata: prima cosa visibile, check-in e voci salvate in ordine di orario.
    private func roadmap(_ o: J) -> some View {
        let moments = PsycheMoment.day(o)
        return PsycheCard(bottom: 12) {
            HealthCardHead(title: "Roadmap di oggi", count: moments.isEmpty ? "" : L10n.s("Salvato"))
            VStack(alignment: .leading, spacing: 10) {
                if justSaved {
                    Label("Check-in salvato", systemImage: "checkmark.circle.fill")
                        .healthFont(15, .semibold).foregroundStyle(accent).transition(CraftMotion.item)
                }
                if moments.isEmpty {
                    Text("Niente ancora oggi. Check-in, journaling e pause salvati compaiono qui in ordine di orario.").healthFont(14)
                }
                ForEach(moments) { m in
                    if m.isCheckin {
                    let c = m.row
                    let values = Self.scales.compactMap { k, label in c[k].int.map { "\(label) \($0)/5" } }.joined(separator: " · ")
                    HStack(alignment: .top, spacing: 10) {
                        CraftIcon(name: "mind", size: 22).foregroundStyle(accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(String(c["created_at"].str.dropFirst(11).prefix(5))) · Check-in").healthFont(15, .semibold)
                            if !values.isEmpty { Text(L10n.s(values)).healthFont(14) }
                            if !c["note"].str.isEmpty { Text(L10n.s(c["note"].str)).healthFont(14).lineLimit(3) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        // Con una bozza di un giorno passato aperta qui sotto, prima si salva o si scarta quella.
                        if day.isEmpty || day == core.today {
                            Button("Modifica") { editingCheckin = true }.healthFont(14, .semibold).foregroundStyle(accent)
                                .frame(minWidth: 44, minHeight: 44).accessibilityLabel("Modifica il check-in di oggi")
                        }
                    }.accessibilityElement(children: .contain)
                    } else {
                    let e = m.row
                    HStack(alignment: .top, spacing: 10) {
                        CraftIcon(name: Self.icon(e["kind"].str), size: 22).foregroundStyle(accent)
                        Button { editor = PsycheEditor(entry: core.get("mind.entries.get", ["id": e["id"].int ?? 0])["entry"], prompts: core.get("mind.prompts")["prompts"].array) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(String(e["at"].str.dropFirst(11).prefix(5))) · \(e["title"].str.isEmpty ? L10n.s("Voce") : e["title"].str)").healthFont(15, .semibold)
                                Text(L10n.s([e["completed"].bool ? L10n.s("Fatta") : L10n.s("Salvata"), (e["minutes"].int ?? 0) > 0 ? "\(e["minutes"].int!) min" : ""].filter { !$0.isEmpty }.joined(separator: " · "))).healthFont(13)
                                if !e["body"].str.isEmpty { Text(L10n.s(e["body"].str)).healthFont(14).lineLimit(2) }
                            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).multilineTextAlignment(.leading).contentShape(Rectangle())
                        }.buttonStyle(CraftPressStyle()).accessibilityElement(children: .combine).accessibilityHint("Apre la voce per modificarla")
                        trash("Elimina la voce") { removing = PsycheRemoval(command: "mind.entries.delete", id: e["id"].int ?? 0, question: "Eliminare questa voce?") }
                    }
                    }
                }
            }.padding(.horizontal, 17)
            .animation(CraftMotion.animation(.content), value: justSaved)
        }
    }

    @ViewBuilder private func checkin(_ c: J) -> some View {
        // Una bozza di un giorno passato resta visibile anche se intanto arriva il check-in di oggi: si salva o si scarta da qui.
        if !c.isNull && !editingCheckin && (day.isEmpty || day == core.today) {
            EmptyView()   // salvato: vive collassato nella roadmap, si riapre con Modifica
        } else {
        PsycheCard(bottom: 16) {
            // Una bozza rimasta aperta oltre mezzanotte si salva nel suo giorno, e lo dice.
            HealthCardHead(title: day.isEmpty || day == core.today ? L10n.s("Check-in di oggi") : String(localized: "Check-in · \(Fmt.date(day))"), count: c.isNull ? "" : L10n.s("Salvato"))
            VStack(alignment: .leading, spacing: 14) {
                Text("1 è il minimo, 5 il massimo. Puoi saltare ciò che vuoi.").healthFont(14)
                ForEach(Self.scales, id: \.0) { key, label in scale(key, label) }
                field("Nota", $note)
                HealthCTA(title: "Salva check-in", icon: "check", enabled: answers.values.contains { $0 > 0 } || !note.psycheBlank, top: 0) {
                    var args: [String: Any] = ["date": day, "note": note]
                    // Una risposta tolta si svuota: senza nominarla resterebbe quella di prima.
                    for (k, _) in Self.scales { args[k] = (answers[k] ?? 0) > 0 ? answers[k]! : NSNull() }
                    if core.perform("mind.checkin.save", args) != nil {
                        let reread = core.get("mind.checkin.get", ["date": day])["checkin"]
                        if !reread.isNull {
                            loadCheckin(day == core.today ? reread : core.get("mind.checkin.get", ["date": core.today])["checkin"]); focusedField = nil; editingCheckin = false
                            withAnimation(CraftMotion.animation(.content)) { justSaved = true }
                        }
                    }
                }
                // Anche senza modifiche: se il modulo è rimasto su un giorno passato, deve esserci il modo di tornare a oggi.
                let late = !day.isEmpty && day != core.today
                if !c.isNull || late || draft != savedCheckin {
                    // Una bozza di un altro giorno si scarta solo dicendo quale.
                    Button(L10n.s(late ? String(localized: "Scarta la bozza del giorno \(Fmt.date(day))") : L10n.s("Annulla"))) { loadCheckin(c); focusedField = nil; editingCheckin = false }
                        .healthFont(15, .semibold).foregroundStyle(accent).frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityHint(L10n.s(late ? L10n.s("Torna al check-in di oggi") : L10n.s("Torna a ciò che è salvato")))
                }
            }.padding(.horizontal, 17)
        }
        }
    }

    private func scale(_ key: String, _ label: String) -> some View {
        let p = HealthPalette(dark: scheme == .dark)
        return VStack(alignment: .leading, spacing: 6) {
            Text(L10n.s(label)).healthFont(15, .semibold).accessibilityHidden(true)
            HStack(spacing: 8) {
                ForEach(1...5, id: \.self) { n in
                    let on = answers[key] == n
                    Button { answers[key] = on ? 0 : n } label: {
                        Text("\(n)").healthFont(16, .semibold).frame(maxWidth: .infinity, minHeight: 44)
                            .background(on ? accent : accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                            .foregroundStyle(on ? p.onAction : p.ink)
                            .contentShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(CraftPressStyle())
                    .accessibilityLabel("\(label), \(n) su 5").accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    // MARK: Scrittura e pause

    private func practices(_ o: J) -> some View {
        let today = o["today_entries"].array.count
        return PsycheCard(bottom: 12) {
            HealthCardHead(title: "Scrivi o fai una pausa", count: today == 0 ? "" : String(localized: "\(today) oggi"))
            VStack(alignment: .leading, spacing: 4) {
                ForEach(o["prompts"].array, id: \.self) { p in
                    Button { editor = PsycheEditor(prompt: p) } label: {
                        HStack(spacing: 12) {
                            CraftIcon(name: Self.icon(p["kind"].str), size: 22).foregroundStyle(accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.s(p["title"].str)).healthFont(16, .semibold)
                                Text(L10n.s(p["text"].str)).healthFont(14).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                        }.frame(minHeight: 52).padding(.vertical, 4).multilineTextAlignment(.leading).contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle()).accessibilityElement(children: .combine)
                }
            }.padding(.horizontal, 17)
        }
    }

    private static func icon(_ kind: String) -> String {
        switch kind {
        case "breathing", "pause": return "timer"
        case "gratitude", "values": return "flag"
        case "evening": return "pause"
        default: return "pencil"
        }
    }

    private func recent(_ list: [J]) -> some View {
        PsycheCard(bottom: 12) {
            HealthCardHead(title: "Ultime voci")
            VStack(alignment: .leading, spacing: 4) {
                ForEach(list) { e in
                    HStack(alignment: .top, spacing: 10) {
                        Button { editor = PsycheEditor(entry: core.get("mind.entries.get", ["id": e["id"].int ?? 0])["entry"], prompts: core.get("mind.prompts")["prompts"].array) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.s(e["title"].str.isEmpty ? L10n.s("Voce") : e["title"].str)).healthFont(15, .semibold)
                                Text(L10n.s([Self.day(e["date"].str), (e["minutes"].int ?? 0) > 0 ? "\(e["minutes"].int!) min" : ""].filter { !$0.isEmpty }.joined(separator: " · "))).healthFont(13)
                                if !e["excerpt"].str.isEmpty { Text(L10n.s(e["excerpt"].str)).healthFont(14).lineLimit(2) }
                            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).multilineTextAlignment(.leading).contentShape(Rectangle())
                        }.buttonStyle(CraftPressStyle()).accessibilityElement(children: .combine).accessibilityHint("Apre la voce")
                        trash(String(localized: "Elimina la voce del \(Self.day(e["date"].str))")) { removing = PsycheRemoval(command: "mind.entries.delete", id: e["id"].int ?? 0, question: "Eliminare questa voce?") }
                    }
                }
            }.padding(.horizontal, 17)
        }
    }

    private static func day(_ iso: String) -> String {
        let p = iso.split(separator: "-"); return p.count == 3 ? "\(Int(p[2]) ?? 0)/\(Int(p[1]) ?? 0)/\(p[0])" : iso
    }

    private func trash(_ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { CraftIcon(name: "trash", size: 20).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(CraftPressStyle()).accessibilityLabel(L10n.s(label))
    }

    // MARK: Andamento, piano, persone

    @ViewBuilder private func trends(_ t: J) -> some View {
        let times = t["practices"].array.reduce(0) { $0 + ($1["n"].int ?? 0) }, minutes = t["practices"].array.reduce(0) { $0 + ($1["minutes"].int ?? 0) }
        if (t["checkins"].int ?? 0) + times > 0 {
            PsycheCard(bottom: 16) {
                HealthCardHead(title: String(localized: "Ultimi \(t["days"].int ?? 28) giorni"))
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Self.scales, id: \.0) { key, label in
                        if let v = t["averages"][key].double {
                            HStack { Text(L10n.s(label)).healthFont(15); Spacer(); Text(L10n.s(String(format: "%.1f", v).replacingOccurrences(of: ".", with: ","))).healthFont(15, .semibold) }
                                .accessibilityElement(children: .combine)
                        }
                    }
                    Text("Medie delle tue risposte. Check-in: \(t["checkins"].int ?? 0). Voci e pause: \(times)\(minutes > 0 ? String(localized: ", \(minutes) minuti") : "").").healthFont(14)
                }.padding(.horizontal, 17)
            }
        }
    }

    private var planCard: some View {
        PsycheCard(bottom: 16) {
            HealthCardHead(title: "Il tuo piano")
            VStack(alignment: .leading, spacing: 12) {
                Text("Per i giorni difficili. La tua IA non lo legge.").healthFont(14)
                ForEach(Self.planFields, id: \.0) { key, label in
                    field(label, Binding(get: { plan[key] ?? "" }, set: { plan[key] = $0 }))
                }
                HealthCTA(title: "Salva piano", icon: "check", top: 0) { if JournalPlan.write(core, plan.filter { savedPlan[$0.key] != $0.value }) { loadPlan(core.get("mind.plan.get")["plan"]) } }
            }.padding(.horizontal, 17)
        }
    }

    private func people(_ list: [J]) -> some View {
        PsycheCard(bottom: 16) {
            HealthCardHead(title: "Persone a cui rivolgerti")
            VStack(alignment: .leading, spacing: 12) {
                ForEach(list) { c in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.s(c["name"].str)).healthFont(16, .semibold)
                            if !c["role"].str.isEmpty { Text(L10n.s(c["role"].str)).healthFont(14) }
                        }
                        Spacer(minLength: 0)
                        let number = c["phone"].str.filter { $0.isNumber || $0 == "+" }
                        if !number.isEmpty, let url = URL(string: "tel:\(number)") {
                            Link(destination: url) { Text("Chiama").healthFont(15, .semibold).foregroundStyle(accent).frame(minWidth: 44, minHeight: 44) }
                                .accessibilityLabel("Chiama \(c["name"].str)")
                        }
                        trash(String(localized: "Elimina \(c["name"].str)")) { removing = PsycheRemoval(command: "mind.contacts.delete", id: c["id"].int ?? 0, question: String(localized: "Eliminare \(c["name"].str)?")) }
                    }
                }
                field("Nome", $contact.name); field("Chi è per te", $contact.role); field("Telefono", $contact.phone)
                HealthCTA(title: "Aggiungi persona", icon: "plus", enabled: !contact.name.psycheBlank, top: 0) {
                    if core.perform("mind.contacts.save", ["name": contact.name, "role": contact.role, "phone": contact.phone]) != nil { contact = PsycheContact() }
                }
            }.padding(.horizontal, 17)
        }
    }

    private func field(_ label: String, _ value: Binding<String>) -> some View {
        PsycheField(label: label, text: value, focused: $focusedField, id: .named(label))
    }
}

/// Ciò che si sta scrivendo in un check-in, separato da ciò che è salvato.
struct PsycheDraft: Equatable {
    var answers: [String: Int] = [:], note = ""
    /// Ore di sonno come si scrivono, ore e minuti a parte: «7.30» sarebbe ambiguo.
    var hours = "", minutes = ""
    init() {}
    init(_ c: J) {
        for k in ["stress", "energy", "mood", "sleep", "mental_load"] { answers[k] = c[k].int }
        note = c["note"].str
    }
    /// `sleep`: la riga di `sleep.list` di quel giorno, se c'è.
    init(_ c: J, sleep: J) {
        self.init(c)
        if let m = sleep["minutes"].int { hours = String(m / 60); minutes = String(m % 60) }
    }
    /// Il check-in senza il sonno, che è un dato a parte.
    var isEmpty: Bool { answers.isEmpty && note.psycheBlank }
    var sleepBlank: Bool { hours.psycheBlank && minutes.psycheBlank }
    /// Minuti di sonno; nullo se non è scritto o non è una durata possibile.
    var sleepMinutes: Int? {
        let h = hours.psycheBlank ? 0 : Int(hours.trimmingCharacters(in: .whitespaces)), m = minutes.psycheBlank ? 0 : Int(minutes.trimmingCharacters(in: .whitespaces))
        guard !sleepBlank, let h, let m, (0...24).contains(h), (0...59).contains(m), (1...1440).contains(h * 60 + m) else { return nil }
        return h * 60 + m
    }
    var sleepWrong: Bool { !sleepBlank && sleepMinutes == nil }
    /// La bozza dopo che il salvato è cambiato da `old` a `new` (altro dispositivo, tua IA, proposta del mattino): resta ciò che la
    /// persona ha toccato, il resto segue. Senza, salvare rimetterebbe i valori vecchi o toglierebbe il sonno appena confermato.
    func merged(from old: PsycheDraft, to new: PsycheDraft) -> PsycheDraft {
        var m = self
        for k in Set(old.answers.keys).union(new.answers.keys) where answers[k] == old.answers[k] { m.answers[k] = new.answers[k] }
        if note == old.note { m.note = new.note }
        if hours == old.hours, minutes == old.minutes { m.hours = new.hours; m.minutes = new.minutes }
        return m
    }
}
/// Un momento della giornata: il check-in o una voce, in ordine di orario.
struct PsycheMoment: Identifiable {
    let id: String, at: String, row: J, isCheckin: Bool
    static func day(_ o: J) -> [PsycheMoment] {
        var m = o["today_entries"].array.map { PsycheMoment(id: "voce-" + $0.id, at: $0["at"].str, row: $0, isCheckin: false) }
        if !o["checkin"].isNull { m.append(PsycheMoment(id: "check-in", at: o["checkin"]["created_at"].str, row: o["checkin"], isCheckin: true)) }
        return m.sorted { $0.at < $1.at }
    }
}
enum PsycheFieldID: Hashable { case named(String) }
private struct PsycheContact { var name = "", role = "", phone = "" }
private struct PsycheRemoval { let command: String; let id: Int; let question: String }
private extension String { var psycheBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

/// Testata e contenuto in una scheda sola: `HealthCard` vuole un'unica vista dentro.
/// Senza consenso valido Psiche resta sul dispositivo: lo si dice qui, dove altrimenti sembrerebbe un guasto.
struct PsycheSyncNotice: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @ObservedObject private var sync = SyncModel.shared
    @Environment(\.colorScheme) private var scheme
    private var linked: Bool {
        #if DEBUG
        if CraftLaunch.args.contains("--psyche-notice") { return true }
        #endif
        return sync.isLinked
    }
    var body: some View {
        let choice = core.get("privacy.get")["choices"].array.first { $0["purpose"].str == "journal" }
        if linked, let choice, !choice["granted"].bool {
            let t = CraftTheme(dark: scheme == .dark)
            VStack(alignment: .leading, spacing: 8) {
                Label("Il Diario non si sincronizza", systemImage: "exclamationmark.triangle").todayFont(15, .semibold)
                Text("Il permesso «\(choice["title"].str)» è spento: ciò che scrivi resta su questo dispositivo.")
                    .todayFont(14).fixedSize(horizontal: false, vertical: true)
                Button("Apri i permessi") { router.open("consensi", area: .more) }.buttonStyle(.plain)
                    .todayFont(15, .semibold).foregroundStyle(t.accent(.mind)).frame(minHeight: 44).contentShape(Rectangle())
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(t.surface, in: RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(t.accent(.mind), lineWidth: 1))
        }
    }
}

private struct PsycheCard<Content: View>: View {
    let bottom: CGFloat
    @ViewBuilder let content: Content
    var body: some View {
        HealthCard(padding: EdgeInsets(top: 0, leading: 0, bottom: bottom, trailing: 0)) { VStack(alignment: .leading, spacing: 0) { content } }
    }
}

private struct PsycheField: View {
    let label: String
    @Binding var text: String
    var lines = 1
    var focused: FocusState<PsycheFieldID?>.Binding?
    var id: PsycheFieldID = .named("")
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.s(label)).healthFont(14, .semibold).accessibilityHidden(true)
            Group {
                if let focused { TextField("", text: $text, axis: .vertical).focused(focused, equals: id) }
                else { TextField("", text: $text, axis: .vertical) }
            }.lineLimit(lines...).healthFont(16).textFieldStyle(.plain)
                .padding(.horizontal, 12).padding(.vertical, 11).frame(minHeight: 44)
                .background(p.bg.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel(L10n.s(label))
        }
    }
}

// MARK: - Una voce: nuova o da correggere

struct PsycheEditor: Identifiable {
    let id = UUID()
    var entry: Int?
    var kind: String, promptKey: String, title: String, prompt: String
    var text = "", minutes = 5

    init(prompt p: J) { kind = p["kind"].str; promptKey = p["key"].str; title = p["title"].str; prompt = p["text"].str }
    init(entry e: J, prompts: [J]) {
        entry = e["id"].int; kind = e["kind"].str; promptKey = e["prompt"].str; title = e["title"].str; text = e["body"].str; minutes = e["minutes"].int ?? 0
        prompt = prompts.first { $0["key"].str == e["prompt"].str }?["text"].str ?? ""
    }
    /// Respiro e pause nuove hanno il timer; una voce già scritta si corregge soltanto.
    var timed: Bool { entry == nil && (kind == "breathing" || kind == "pause") }
}

struct PsycheEntryEditor: View {
    let editor: PsycheEditor
    @EnvironmentObject private var core: CoreStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var text: String
    @State private var minutes: Int
    @State private var started: Date?
    @State private var leaving = false
    @FocusState private var focusedField: PsycheFieldID?
    private var unsaved: Bool { started != nil || text != editor.text }

    init(editor: PsycheEditor) {
        self.editor = editor
        _text = State(initialValue: editor.text); _minutes = State(initialValue: max(1, editor.minutes))
    }

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HealthRoundButton(icon: "close", label: "Chiudi", plain: true) { if unsaved { leaving = true } else { dismiss() } }
                Text(JournalWords.title(J(["prompt": editor.promptKey, "kind": editor.kind, "title": editor.title]))).healthFont(17, .semibold).frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
                Color.clear.frame(width: 44, height: 44)
            }.padding(14)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !editor.prompt.isEmpty { Text(L10n.s(editor.prompt)).healthFont(17) }
                    if editor.timed { timer }
                    PsycheField(label: editor.timed ? L10n.s("Una nota, se vuoi") : L10n.s("Testo"), text: $text, lines: editor.timed ? 2 : 6, focused: $focusedField, id: .named("editor"))
                    if started == nil {
                        HealthCTA(title: editor.timed ? L10n.s("Segna come fatta") : L10n.s("Salva"), icon: "check", kind: editor.timed ? .alt : .primary, enabled: editor.timed || !text.psycheBlank, top: 0) { save(minutes: minutes, completed: true) }
                    }
                }.padding(.horizontal, 20).padding(.bottom, 24)
            }
        }
        .background(p.surface).foregroundStyle(p.ink).monospacedDigit()
        #if os(macOS)
        .frame(width: 460, height: 560)
        #endif
        .scrollDismissesKeyboard(.interactively)
        .interactiveDismissDisabled(unsaved)
        .confirmationDialog("Uscire senza salvare?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Esci senza salvare", role: .destructive) { dismiss() }
            Button("Continua", role: .cancel) {}
        }
    }

    /// Il tempo si ricava dall'ora di inizio: resta giusto anche con l'app in secondo piano.
    @ViewBuilder private var timer: some View {
        if let started {
            TimelineView(.periodic(from: started, by: 1)) { c in
                let left = max(0, minutes * 60 - Int(c.date.timeIntervalSince(started)))
                VStack(spacing: 14) {
                    Text(L10n.s(String(format: "%d:%02d", left / 60, left % 60))).healthFont(48, .semibold).frame(maxWidth: .infinity)
                        .accessibilityLabel("Restano \(left / 60) minuti e \(left % 60) secondi")
                    HealthCTA(title: left == 0 ? L10n.s("Fatto, salva") : L10n.s("Ferma e salva"), icon: "check", top: 0) {
                        let done = Int((Double(minutes * 60 - left) / 60).rounded())
                        save(minutes: left == 0 ? minutes : done, completed: left == 0)
                    }
                }
            }
        } else {
            Stepper(String(localized: "Durata: \(minutes) \(minutes == 1 ? L10n.s("minuto") : L10n.s("minuti"))"), value: $minutes, in: 1...60).healthFont(16)
            HealthCTA(title: "Inizia", icon: "timer", top: 0) { started = Date() }
        }
    }

    private func save(minutes: Int, completed: Bool) {
        var args: [String: Any] = ["body": text]
        if let id = editor.entry { args["id"] = id } else {
            args["kind"] = editor.kind; args["date"] = core.today; args["title"] = editor.title; args["prompt"] = editor.promptKey; args["completed"] = completed
            if editor.timed { args["minutes"] = minutes }
            // Il giorno è quello in cui si è cominciato, anche se intanto è passata la mezzanotte.
            if let started { let s = CoreStore.stamp(started); args["date"] = s.date; args["at"] = s.at }
        }
        if core.perform("mind.entries.save", args) != nil { dismiss() }
    }
}
