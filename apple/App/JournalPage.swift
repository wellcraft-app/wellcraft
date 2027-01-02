import SwiftUI
import Charts

// I pezzi della pagina «Diario» uguali su Mac e iPhone: la settimana, le risposte del check-in, una riga di ciò
// che è stato scritto, i promemoria, il grafico, ciò che resta del piano. Registrano e mostrano: nessun voto, soglia, media o commento.

// MARK: - Le parole

/// Le cinque voci del check-in.
enum JournalScale: String, CaseIterable, Identifiable {
    case mood, energy, stress, sleep, load = "mental_load"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .mood: return L10n.s("Umore"); case .energy: return L10n.s("Energia"); case .stress: return L10n.s("Stress")
        case .sleep: return L10n.s("Come hai dormito"); case .load: return L10n.s("Pensieri per la testa")
        }
    }
    /// Colore, tratto e segno restano sempre gli stessi. Il colore dice la domanda, mai se la risposta è buona; tratto e segno distinguono anche chi non li vede.
    func tint(_ t: CraftTheme) -> Color {
        switch self { case .mood: return t.accent(.mind); case .energy: return t.accent(.nutrition); case .stress: return t.color(0xA34A12, 0xF2A56B); case .sleep: return t.accent(.training); case .load: return t.accent(.health) }
    }
    var dash: [CGFloat] { self == .sleep || self == .load ? [5, 4] : [] }
    var symbol: BasicChartSymbolShape {
        switch self { case .mood: return .circle; case .energy: return .square; case .stress: return .diamond; case .sleep: return .triangle; case .load: return .cross }
    }
    /// Due voci con la stessa risposta coprirebbero l'una l'altra: ognuna sta appena sopra o sotto la riga. I valori letti sono quelli veri.
    var nudge: Double { Double((Self.allCases.firstIndex(of: self) ?? 2) - 2) * 0.05 }
}

/// Ciò per cui si può chiedere un promemoria: il check-in e le cinque voci di «Scrivi».
enum JournalPractice: String, CaseIterable, Identifiable {
    case checkin, journal, gratitude, values, evening, day, time
    static let writing: [JournalPractice] = [.journal, .gratitude, .values, .evening, .day]
    var id: String { rawValue }
    /// Tipo di promemoria nel nucleo.
    var kind: String { "mind_" + rawValue }
    /// Chiave di `mind.prompts`: «Scrittura» e «Riepilogo di oggi» hanno lo stesso tipo di voce.
    var prompt: String {
        switch self { case .checkin: return ""; case .journal: return "journal.free"; case .gratitude: return "gratitude.three"
        case .values: return "values.direction"; case .evening: return "evening.close"; case .day: return "journal.today"; case .time: return "" }
    }
    var title: String {
        switch self { case .checkin: return L10n.s("Check-in"); case .journal: return L10n.s("Scrittura"); case .gratitude: return L10n.s("Gratitudine")
        case .values: return L10n.s("Cosa voglio"); case .evening: return L10n.s("Prima di dormire"); case .day: return L10n.s("Riepilogo di oggi"); case .time: return L10n.s("Tempo per te") }
    }
    /// L'ora proposta. Fuori dalle ore di silenzio di partenza, altrimenti l'avviso slitterebbe al mattino.
    var hour: String { switch self { case .checkin, .values: return "09:00"; case .day: return "19:00"; case .time: return "20:00"; case .gratitude: return "21:00"; default: return "21:30" } }
}

enum JournalWords {
    /// Come si chiama una voce: quella di «Scrivi» da cui è nata, o il titolo che le ha dato la persona.
    static func title(_ e: J) -> String {
        let key = e["prompt"].str
        // Una voce si rilegge anche nei giorni dopo: lì «di oggi» sarebbe sbagliato.
        if key == JournalPractice.day.prompt { return L10n.s("Riepilogo del giorno") }
        if let p = JournalPractice.writing.first(where: { $0.prompt == key }) { return p.title }
        // Il titolo salvato resta quello di allora: si mostra il nome di adesso.
        if let now = ["pause.ground": "Guardati intorno", "breathing.box": "Respira contando fino a 4", "breathing.long_exhale": "Butta fuori l'aria piano"][key] { return L10n.s(now) }
        // «Scarico pensieri» è il nome vecchio della stessa voce.
        if key == "thought_dump.empty" { return L10n.s("Pensiero libero") }
        if !e["title"].str.isEmpty { return key.isEmpty ? e["title"].str : L10n.s(e["title"].str) }
        return L10n.s(TodayMindCard.labels[e["kind"].str] ?? "Voce")
    }
    static func time(_ iso: String) -> String { iso.count >= 16 ? String(iso.dropFirst(11).prefix(5)) : "" }
    static func day(_ iso: String) -> String { CoreStore.dayFormatter.date(from: String(iso.prefix(10))).map { Fmt.italian("EEEE d MMMM").string(from: $0).capitalizedFirst } ?? iso }
    static func duration(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        return h == 0 ? "\(m) min" : m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }
    /// «Umore 4 · Stress 2», nell'ordine del modulo.
    static func answers(_ c: J) -> String { JournalScale.allCases.compactMap { s in c[s.rawValue].int.map { "\(s.title) \($0)" } }.joined(separator: " · ") }
    static func shift(_ day: String, _ by: Int) -> String {
        guard let d = CoreStore.dayFormatter.date(from: day), let n = Calendar(identifier: .gregorian).date(byAdding: .day, value: by, to: d) else { return day }
        return CoreStore.dayFormatter.string(from: n)
    }
}

/// Titolo di una scheda, con ciò che gli sta accanto; se non ci sta, va sotto.
struct JournalHead<Trail: View>: View {
    let title: String
    @ViewBuilder let trail: Trail
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { words.fixedSize(); Spacer(minLength: 12); trail }
            VStack(alignment: .leading, spacing: 8) { words; trail }
        }.frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
    }
    private var words: some View { HStack(spacing: 10) { TileIcon(); Text(title).todayFont(17, .semibold).tracking(-0.3).accessibilityAddTraits(.isHeader) } }
}
extension JournalHead where Trail == EmptyView { init(title: String) { self.init(title: title) { EmptyView() } } }

/// Comando di testo della pagina, con un nome completo per VoiceOver («Apri, Gratitudine, 9:40»).
struct JournalLink: View {
    let title: String
    var spoken = ""
    let run: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Button(action: run) { Text(title).todayFont(14, .semibold).multilineTextAlignment(.leading).foregroundStyle(CraftTheme(dark: scheme == .dark).accent(.mind)).fixedSize(horizontal: false, vertical: true).frame(minWidth: DictationButton.side, minHeight: DictationButton.side).contentShape(Rectangle()) }
            .buttonStyle(CraftPressStyle()).layoutPriority(1).accessibilityLabel(spoken.isEmpty ? title : "\(title), \(spoken)")
    }
}

/// Frase al posto di un contenuto che non c'è. Mai un rimprovero.
struct JournalEmpty: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    var body: some View { Text(L10n.s(text)).todayFont(14).foregroundStyle(CraftTheme(dark: scheme == .dark).sub).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4) }
}

/// Un pulsante della griglia, con ciò che gli sta accanto (la campanella).
struct JournalTile<Icon: View, Trail: View>: View {
    let title: String
    @ViewBuilder let icon: () -> Icon
    let run: () -> Void
    @ViewBuilder let trail: () -> Trail
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(spacing: 0) {
            Button(action: run) {
                HStack(spacing: 10) {
                    icon().foregroundStyle(t.accent(.mind)).frame(width: 22)
                    Text(title).todayFont(15, .medium).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }.padding(.leading, 12).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle())
            trail().padding(.trailing, 6)
        }.background(t.ink.opacity(t.dark ? 0.08 : 0.04), in: RoundedRectangle(cornerRadius: 14))
    }
}

/// Le cinque voci, ognuna col suo promemoria. `write` riceve la chiave di `mind.prompts`.
struct JournalWriting: View {
    let write: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            #if os(iOS)
            JournalHead(title: L10n.s("Che cosa vuoi scrivere"))   // «Scrivi» è già il pulsante fisso.
            #else
            JournalHead(title: L10n.s("Scrivi"))
            #endif
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 205), spacing: 10)], spacing: 10) {
                ForEach(JournalPractice.writing) { p in
                    JournalTile(title: p.title, icon: { JournalIcon(practice: p) }, run: { write(p.prompt) }) { JournalBell(practice: p) }
                }
            }
        }
    }
}

/// La meditazione guidata, se in questa versione ha la voce, poi i due respiri e le due pause.
struct JournalPauses: View {
    let write: (String) -> Void
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            JournalHead(title: L10n.s("Medita o fai una pausa"))
            MeditationList()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 10)], spacing: 10) {
                ForEach(core.get("mind.prompts")["prompts"].array.filter { ["breathing", "pause"].contains($0["kind"].str) }, id: \.self) { p in
                    JournalTile(title: L10n.s(p["title"].str), icon: { CraftIcon(name: p["kind"].str == "pause" ? "pause" : "lungs", size: 20) }, run: { write(p["key"].str) }) { EmptyView() }
                }
            }
        }
    }
}

// MARK: - La settimana

/// Un segno dove c'è qualcosa. I giorni che devono venire hanno solo il nome: non c'è niente da segnare né da scegliere.
struct JournalWeek: View {
    let week: [J]
    let selected: String, today: String
    let pick: (String) -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 0) {
            ForEach(week, id: \.self) { d in
                let day = d["date"].str
                if day > today { mark(day, d["done"].bool, t).opacity(0.6).accessibilityHidden(true) }
                else {
                    Button { pick(day) } label: { mark(day, d["done"].bool, t) }.buttonStyle(CraftPressStyle())
                        .accessibilityLabel(JournalWords.day(day)).accessibilityValue(L10n.s(d["done"].bool ? "C’è qualcosa" : "Nessuna spunta"))
                        .accessibilityAddTraits(day == selected ? .isSelected : [])
                }
            }
        }
        // Sette giorni su una riga: oltre questa misura i nomi si taglierebbero. Il giorno scelto si legge intero in «Rileggi».
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        #if os(iOS)
        // Qui contano anche i check-in; in «Tempo per te» no: senza dirlo i due conti sembrano sbagliati.
        Text("La spunta c’è nei giorni con un check-in, uno scritto o una pausa.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
        #endif
        }
    }
    private func mark(_ day: String, _ done: Bool, _ t: CraftTheme) -> some View {
        VStack(spacing: 5) {
            Text(TodayWeekGrid.day(day)).todayFont(13, day == selected ? .bold : .regular).foregroundStyle(day == selected ? t.ink : t.sub).lineLimit(1).minimumScaleFactor(0.7)
            ZStack {
                if day <= today {
                    if done { Circle().fill(t.accent(.mind)); CraftIcon(name: "tick", size: 13).foregroundStyle(t.onAction) }
                    else { Circle().strokeBorder(t.edge, lineWidth: 1.5) }
                    if day == selected { Circle().stroke(t.accent(.mind), lineWidth: 1.5).padding(-3) }
                }
            }.frame(width: 24, height: 24)
        }.frame(minWidth: compact ? 0 : 42, maxWidth: compact ? .infinity : 42, minHeight: 50).contentShape(Rectangle())
    }
    #if os(iOS)
    private let compact = true
    #else
    private let compact = false
    #endif
}

// MARK: - Check-in

/// Le cinque domande, le ore di sonno e una nota. Solo i campi: chi lo usa tiene la bozza e salva.
struct JournalQuestions: View {
    @Binding var draft: PsycheDraft
    /// Il sonno mostrato viene da Salute: qui si legge, e correggerlo scrive una riga del Diario.
    var sleepFromHealth = false
    /// La notte com'è salvata: se la durata nuova ne fa perdere gli orari, si dice.
    var slept = J(nil)
    /// Il posto della proposta del mattino, sull'iPhone; senza, non si vede nulla.
    var proposal: AnyView?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric(relativeTo: .body) private var digits: CGFloat = 56
    @FocusState private var focus: Int?
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 10) {
            Text("1 è il minimo, 5 il massimo. Puoi saltare ciò che vuoi.").todayFont(14).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            ForEach(JournalScale.allCases) { s in
                row(s.title) { buttons(s, t) }
                if s == .sleep { sleep(t) }
            }
            row(L10n.s("Nota")) {
                TextField("", text: $draft.note, prompt: Text("Se vuoi").foregroundColor(t.sub), axis: .vertical).textFieldStyle(.plain).todayFont(15).lineLimit(1...6)
                    .padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: DictationButton.side).background(field(t), in: RoundedRectangle(cornerRadius: 11))
                    .accessibilityLabel("Nota del check-in")
            }.padding(.top, 14)
        }
    }
    private func field(_ t: CraftTheme) -> Color { t.ink.opacity(t.dark ? 0.10 : 0.06) }
    /// Il nome accanto se ci sta, altrimenti sopra.
    private func row<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        let c = content()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { Text(title).todayFont(15).fixedSize(horizontal: false, vertical: true).frame(width: 140, alignment: .leading); c.frame(minWidth: 340, idealWidth: 340, maxWidth: .infinity) }
            VStack(alignment: .leading, spacing: 6) { Text(title).todayFont(15, .medium); c }
        }.accessibilityElement(children: .contain).accessibilityLabel(title)
    }
    private func buttons(_ s: JournalScale, _ t: CraftTheme) -> some View {
        HStack(spacing: 8) {
            ForEach(1...5, id: \.self) { n in
                let on = draft.answers[s.rawValue] == n
                Button { draft.answers[s.rawValue] = on ? nil : n } label: {
                    Text(verbatim: "\(n)").todayFont(15, .semibold).foregroundStyle(on ? t.onAction : t.ink).frame(maxWidth: .infinity, minHeight: DictationButton.side)
                        .background(on ? t.accent(.mind) : field(t), in: RoundedRectangle(cornerRadius: 11)).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle()).accessibilityLabel("\(s.title), \(n) su 5").accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
    @ViewBuilder private func sleep(_ t: CraftTheme) -> some View {
        row(L10n.s("Ore di sonno")) {
            VStack(alignment: .leading, spacing: 6) {
                // Con il testo molto grande ore e minuti non ci stanno su una riga.
                let line = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 14))
                line {
                    HStack(spacing: 8) { number($draft.hours, 0, t).accessibilityLabel("Ore di sonno, ore"); Text("ore").todayFont(15).foregroundStyle(t.sub).accessibilityHidden(true) }
                    HStack(spacing: 8) { number($draft.minutes, 1, t).accessibilityLabel("Ore di sonno, minuti"); Text("min").todayFont(15).foregroundStyle(t.sub).accessibilityHidden(true) }
                }
                if draft.sleepWrong { Text("Scrivi le ore da 0 a 24 e i minuti da 0 a 59.").todayFont(13).fixedSize(horizontal: false, vertical: true) }
                else if let gone = SleepTimes.gone(slept, draft) { Text(verbatim: gone).todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
                else if sleepFromHealth && !CraftStore.noHealth { Text("Viene da Salute. Se lo cambi, nel Diario vale quello che scrivi.").todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        if let proposal { proposal }
    }
    private func number(_ v: Binding<String>, _ id: Int, _ t: CraftTheme) -> some View {
        TextField("", text: Binding(get: { v.wrappedValue }, set: { v.wrappedValue = String($0.filter(\.isNumber).prefix(2)) })).textFieldStyle(.plain).todayFont(15, .medium).monospacedDigit().multilineTextAlignment(.center)
            .focused($focus, equals: id).frame(width: min(digits, 120)).frame(minHeight: DictationButton.side).background(field(t), in: RoundedRectangle(cornerRadius: 11))
            #if os(iOS)
            .keyboardType(.numberPad)
            #endif
    }
}

/// La bozza di un giorno e ciò che era salvato quando è nata.
struct JournalDraft {
    var draft = PsycheDraft()
    private(set) var base = PsycheDraft()
    private(set) var loaded = false
    /// Resta in memoria anche quando la pagina si chiude, come le bozze: serve a sapere che cosa ha toccato la persona.
    @MainActor private static var bases: [String: PsycheDraft] = [:]
    @MainActor static func forgetAll() { bases = [:] }
    @MainActor static func base(_ day: String) -> PsycheDraft { bases[day] ?? PsycheDraft() }
    /// Il salvato è arrivato o cambiato. `kept`: la bozza lasciata aperta prima.
    @MainActor mutating func receive(_ stored: PsycheDraft, day: String, kept: PsycheDraft?) {
        if loaded { draft = draft.merged(from: base, to: stored) }
        else { loaded = true; draft = kept.map { $0.merged(from: Self.bases[day] ?? stored, to: stored) } ?? stored }
        base = stored; Self.bases[day] = stored
    }
    /// Salvato: a schermo va ciò che si rilegge dall'archivio.
    @MainActor mutating func saved(_ stored: PsycheDraft, day: String) { base = stored; draft = stored; Self.bases[day] = stored }
    var changed: Bool { draft != base }
    mutating func reset() { draft = base }
}

/// Lettura e scrittura del check-in con il suo sonno.
@MainActor enum JournalCheckin {
    /// Il check-in in una riga: «Umore 4 · Stress 2 · Ore di sonno 7 h 30 min».
    static func line(_ c: J, sleep: J) -> String {
        [JournalWords.answers(c), sleep["minutes"].int.map { "\(L10n.s("Ore di sonno")) \(JournalWords.duration($0))" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    static func sleep(_ core: CoreStore, _ day: String) -> J { core.get("sleep.list", ["from": day, "to": day, "limit": 1])[0] }
    /// Salva solo ciò che è cambiato. Vero se è andato tutto a buon fine: altrimenti il motivo è già a schermo e la bozza resta.
    static func save(_ core: CoreStore, _ day: String, _ written: PsycheDraft, was seen: PsycheDraft) -> Bool {
        // Si rilegge adesso. Se aprendo il modulo la lettura non era riuscita, i campi erano vuoti: le risposte che la persona non ha
        // visto restano, e se non si legge neanche ora non si salva niente.
        let row: J, slept: J
        do { row = try core.call("mind.checkin.get", ["date": day])["checkin"]; slept = try core.call("sleep.list", ["from": day, "to": day, "limit": 1])[0] }
        catch { core.failure = error as? CoreFailure; return false }
        let base = PsycheDraft(row, sleep: slept), draft = written.merged(from: seen, to: base)
        // Una notte che viene da Salute sta fra le misure: qui non si toglie, e si dice prima di scrivere il resto.
        #if os(macOS) || !WC_STORE
        if draft.sleepBlank, !base.sleepBlank, SleepTimes.stays(slept) { core.failure = CoreFailure(code: "not_allowed", message: SleepTimes.fixed); return false }
        #endif
        var tookOff = false
        if draft.isEmpty, !base.isEmpty {
            // Tolta ogni risposta, il check-in non c'è più: si elimina, con «Annulla».
            guard JournalItem.checkin(row, day).remove(core, day: day) else { return false }
            tookOff = true
        } else if draft.answers != base.answers || draft.note != base.note {
            var a: [String: Any] = ["date": day, "note": draft.note]
            // Una risposta tolta si svuota: senza nominarla resterebbe quella di prima.
            for s in JournalScale.allCases { a[s.rawValue] = draft.answers[s.rawValue] ?? NSNull() }
            guard core.perform("mind.checkin.save", a) != nil else { return false }
        }
        if draft.hours != base.hours || draft.minutes != base.minutes {
            if let m = draft.sleepMinutes { return core.perform("sleep.save", SleepTimes.args(day, m, old: slept)) != nil }
            if draft.sleepBlank {
                // Con «Annulla», come dalle altre pagine: la notte si riscrive uguale, e con lei il check-in se si è tolto insieme.
                let undo = UndoCenter.shared, before = tookOff ? undo.item : nil
                if before == nil { undo.close(core) }
                guard core.perform("sleep.delete", ["date": day]) != nil else { return false }
                undo.offer(core, name: [before?.name, L10n.s("Ore di sonno")].compactMap { $0 }.joined(separator: ", ")) { before?.restore(); SleepTimes.back(core, day, slept) }
                return true
            }
            return false
        }
        return true
    }
}

/// Gli orari di una notte quando se ne corregge la durata: restano se tornano ancora, con lo scarto che accetta il nucleo.
enum SleepTimes {
    private static let stamp: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "GMT"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"; return f
    }()
    private static func fit(_ old: J, _ minutes: Int) -> Bool {
        guard let a = stamp.date(from: old["start_at"].str), let b = stamp.date(from: old["end_at"].str) else { return false }
        return abs(minutes - Int(b.timeIntervalSince(a) / 60)) <= 61
    }
    /// La durata scritta a mano è della persona: da dove viene la notte resta solo se non è cambiata.
    static func args(_ day: String, _ minutes: Int, old: J) -> [String: Any] {
        var a: [String: Any] = ["date": day, "minutes": minutes]
        guard fit(old, minutes) else { return a }
        a["start_at"] = old["start_at"].str; a["end_at"] = old["end_at"].str
        if old["minutes"].int == minutes, old["source"].str == "phone" { a["source"] = "phone" }
        return a
    }
    /// La notte che c'è già, riletta adesso: se aprendo il modulo non si era letta, i suoi orari andrebbero persi senza dirlo.
    /// Nulla se il modulo non la mostrava: si ridisegna con l'avviso, e si salva al tocco dopo. Lancia se non si legge neanche ora.
    @MainActor static func now(_ core: CoreStore, _ day: String, seen: J) throws -> J? {
        let now = try core.call("sleep.list", ["from": day, "to": day, "limit": 1])[0]
        if seen.isNull, !now.isNull { core.refresh(); return nil }
        return now
    }
    /// Vero se salvando questa durata gli orari si perdono: va detto prima.
    static func lost(_ old: J, _ minutes: Int?) -> Bool {
        guard let minutes, !old["start_at"].str.isEmpty, !old["end_at"].str.isEmpty else { return false }
        return !fit(old, minutes)
    }
    static var note: String { L10n.s("Gli orari di questa notte non tornano con la durata nuova: se salvi, restano solo le ore.") }
    #if os(macOS) || !WC_STORE
    static var fixed: String { L10n.s("Le ore di sonno di questa notte vengono da Salute: qui puoi cambiarle, non toglierle.") }
    /// La notte sta fra le misure di Salute: qui si cambia, non si toglie.
    static func stays(_ old: J) -> Bool { old["source"].str == "health" }
    #endif
    /// Toglie una notte, con «Annulla». Se prima non si legge non si toglie, e si dice: non la si potrebbe rimettere.
    @MainActor static func remove(_ core: CoreStore, _ day: String, name: String) -> Bool {
        let old: J
        do { old = try core.call("sleep.list", ["from": day, "to": day, "limit": 1])[0] } catch { core.failure = error as? CoreFailure; return false }
        let undo = UndoCenter.shared
        undo.close(core)
        guard core.perform("sleep.delete", ["date": day]) != nil else { return false }
        if !old.isNull { undo.offer(core, name: name) { back(core, day, old) } }
        return true
    }
    /// Rimette una notte tolta, se intanto non se n'è scritta un'altra, a mano o dal telefono. Una che viene dalle misure di Salute
    /// c'era anche prima, sotto quella tolta: non conta.
    @MainActor static func back(_ core: CoreStore, _ day: String, _ old: J) {
        guard let now = try? core.call("sleep.list", ["from": day, "to": day, "limit": 1])[0], now.isNull || now["source"].str == "health" else { return }
        core.perform("sleep.save", old.dict.filter { ["date", "minutes", "start_at", "end_at", "source"].contains($0.key) && !($0.value is NSNull) })
    }
    /// Che cosa si perde salvando questa bozza: gli orari, o la notte intera se le ore sono vuote.
    static func gone(_ old: J, _ draft: PsycheDraft) -> String? {
        if lost(old, draft.sleepMinutes) { return note }
        guard draft.sleepBlank, !old["minutes"].isNull else { return nil }
        #if os(macOS) || !WC_STORE
        if stays(old) { return fixed }
        #endif
        return L10n.s("Se salvi così, le ore di sonno di questa notte si tolgono, orari compresi.")
    }
}

// MARK: - Rileggi

/// Una cosa scritta in un giorno: una voce, il check-in, le ore di sonno o una riflessione nata rileggendo con la propria IA.
struct JournalItem: Identifiable {
    enum Kind { case entry, checkin, sleep, reflection }
    let kind: Kind, row: J, id: String, time: String, text: String, detail: String

    /// `reflections`: le righe di `reflections.list` di quel giorno, dalla più recente. Stanno in fondo, a parte dagli scritti.
    static func day(_ o: J, sleep: J, reflections: [J] = [], date: String) -> [JournalItem] {
        var out: [JournalItem] = []
        // Il sonno sta all'inizio: è la notte da cui il giorno comincia, e non ha un'ora in cui è stato scritto.
        if let m = sleep["minutes"].int {
            out.append(JournalItem(kind: .sleep, row: sleep, id: "sonno", time: "", text: JournalWords.duration(m), detail: L10n.s(sleep["source"].str == "health" && !CraftStore.noHealth ? "Ore di sonno, da Salute" : "Ore di sonno")))
        }
        out += PsycheMoment.day(o).map { m in m.isCheckin ? checkin(m.row, date) : entry(m.row) }
        return out + reflections.reversed().map { r in
            JournalItem(kind: .reflection, row: r, id: "riflessione-\(r["id"].int ?? 0)", time: JournalWords.time(r["at"].str), text: r["text"].str, detail: L10n.s("Riflessione, scritta con la tua IA"))
        }
    }
    static func entry(_ e: J) -> JournalItem {
        let title = JournalWords.title(e), min = e["minutes"].int ?? 0, body = e["body"].str.trimmingCharacters(in: .whitespacesAndNewlines)
        let time = min > 0 ? "\(min) min" : ""
        return JournalItem(kind: .entry, row: e, id: "voce-\(e["id"].int ?? 0)", time: JournalWords.time(e["at"].str), text: body.isEmpty ? title : body,
                           detail: [body.isEmpty ? "" : title, time].filter { !$0.isEmpty }.joined(separator: " · "))
    }
    static func checkin(_ c: J, _ date: String) -> JournalItem {
        let at = c["created_at"].str, same = at.hasPrefix(date)
        return JournalItem(kind: .checkin, row: c, id: "check-in-\(date)", time: same ? JournalWords.time(at) : "", text: [JournalWords.answers(c), c["note"].str].filter { !$0.isEmpty }.joined(separator: "\n"),
                           detail: same ? L10n.s("Check-in") : String(localized: "Check-in, scritto il \(Fmt.date(at))"))
    }
    /// Per VoiceOver: distingue due comandi uguali su righe diverse.
    var spoken: String { [name, time].filter { !$0.isEmpty }.joined(separator: ", ") }
    private var name: String {
        switch kind { case .entry: return JournalWords.title(row); case .checkin: return L10n.s("Check-in"); case .sleep: return L10n.s("Ore di sonno"); case .reflection: return L10n.s("Riflessione") }
    }
    /// Le ore di sonno scritte in Salute si leggono soltanto.
    var removable: Bool { !(kind == .sleep && row["source"].str == "health") }

    /// Elimina, con «Annulla» per qualche secondo. Check-in e sonno non passano dal cestino: si riscrivono uguali.
    @MainActor @discardableResult func remove(_ core: CoreStore, day: String) -> Bool {
        let undo = UndoCenter.shared, r = row
        switch kind {
        case .entry: return undo.remove(core, "mind.entries.delete", ["id": r["id"].int ?? 0], name: JournalWords.title(r))
        case .reflection: return undo.remove(core, "reflections.delete", ["id": r["id"].int ?? 0], name: name)
        case .checkin:
            undo.close(core)
            guard core.perform("mind.checkin.delete", ["date": day]) != nil else { return false }
            undo.offer(core, name: L10n.s("Check-in")) {
                // Intanto se n'è scritto un altro: resta quello nuovo.
                guard let now = try? core.read("mind.checkin.get", ["date": day]), now["checkin"].isNull else { return }
                var a: [String: Any] = ["date": day, "note": r["note"].str, "at": r["created_at"].str, "tags": r["tags"].str]
                for s in JournalScale.allCases { if let v = r[s.rawValue].int { a[s.rawValue] = v } }
                core.perform("mind.checkin.save", a)
            }
        case .sleep:
            undo.close(core)
            guard core.perform("sleep.delete", ["date": day]) != nil else { return false }
            undo.offer(core, name: L10n.s("Ore di sonno")) { SleepTimes.back(core, day, r) }
        }
        return true
    }
}

/// Riga di «Rileggi»: quando, le parole della persona, che cos'è.
struct JournalRow<Trail: View>: View {
    let lead: String, text: String, detail: String
    var first = false
    /// Le parole possono essere molte: oltre queste righe si apre la voce. Nullo: tutte.
    var lines: Int? = 12
    /// La colonna dell'ora c'è anche quando l'ora manca, per allineare le righe di un giorno. Nei risultati di una ricerca no.
    var indents = true
    @ViewBuilder let trail: Trail
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 0) {
            if !first { Rectangle().fill(t.rule).frame(height: 1).accessibilityHidden(true) }
            #if os(iOS)
            // Su una colonna stretta le parole prendono tutta la larghezza; quando, che cos'è e i comandi stanno sotto.
            VStack(alignment: .leading, spacing: 0) {
                let when = [lead, detail].filter { !$0.isEmpty }.joined(separator: " · ")
                // VoiceOver legge parole e momento in una volta sola, come sul Mac.
                words.accessibilityValue(when)
                let about = Text(verbatim: when).todayFont(13).foregroundStyle(t.sub).accessibilityHidden(true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { about; Spacer(minLength: 0); trail }.frame(minHeight: 44)
                    VStack(alignment: .leading, spacing: 0) { about.fixedSize(horizontal: false, vertical: true).padding(.top, 6); HStack(spacing: 12) { trail } }
                }
            }.padding(.top, 12).padding(.bottom, 2)
            #else
            HStack(alignment: .top, spacing: 12) {
                if !lead.isEmpty || indents { Text(lead).todayFont(14).foregroundStyle(t.sub).monospacedDigit().lineLimit(2).frame(width: 64, alignment: .leading).padding(.top, 1) }
                VStack(alignment: .leading, spacing: 4) {
                    words
                    if !detail.isEmpty { Text(verbatim: detail).todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
                }.frame(maxWidth: .infinity, alignment: .leading)   // Mai `.combine`: unito, il testo selezionabile non si legge più.
                HStack(spacing: 4) { trail }.padding(.top, -8)
            }.padding(.vertical, 14)
            #endif
        }
    }
    private var words: some View { Text(verbatim: text).todayFont(15).lineSpacing(2).lineLimit(lines).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
}

/// Tutto ciò che c'è in un giorno, con «Apri» e «Elimina». Cinquanta voci alla volta.
struct JournalDayList: View {
    let date: String
    let overview: J
    let open: (J) -> Void
    let checkin: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var shown = JournalSearch.page
    /// Le riflessioni lunghe aperte per intero: a differenza di una voce non hanno un foglio loro.
    @State private var whole: Set<String> = []
    var body: some View {
        let items = JournalItem.day(overview, sleep: JournalCheckin.sleep(core, date), reflections: core.get("reflections.list", ["from": date, "to": date, "limit": 200]).array, date: date)
            .filter { !(date == core.today && $0.kind == .checkin) }   // Quello di oggi sta già in «Come va oggi?».
        VStack(alignment: .leading, spacing: 0) {
            if items.isEmpty { JournalEmpty(text: date == core.today ? "Oggi non c’è ancora niente." : "In questo giorno non hai scritto.") }
            ForEach(Array(items.prefix(shown).enumerated()), id: \.element.id) { i, m in
                JournalRow(lead: m.time, text: m.text, detail: m.detail, first: i == 0, lines: whole.contains(m.id) || m.kind == .reflection && !long(m) ? nil : 12) { commands(m) }
                    .rowSwipe(delete: m.removable ? { m.remove(core, day: date) } : nil)
                if m.kind == .reflection { JournalSources(entries: m.row["entries"].array, open: open) }
            }
            if items.count > shown { JournalLink(title: L10n.s("Mostra altre voci")) { shown += JournalSearch.page } }
        }.onChange(of: date) { shown = JournalSearch.page }
    }
    private func long(_ m: JournalItem) -> Bool { m.text.count > 600 || m.text.filter { $0 == "\n" }.count > 11 }
    @ViewBuilder private func commands(_ m: JournalItem) -> some View {
        switch m.kind {
        case .entry: JournalLink(title: L10n.s("Apri"), spoken: m.spoken) { open(m.row) }
        case .checkin, .sleep: JournalLink(title: L10n.s("Modifica"), spoken: m.spoken, run: checkin)
        case .reflection: if long(m), !whole.contains(m.id) { JournalLink(title: L10n.s("Mostra tutto"), spoken: m.spoken) { whole.insert(m.id) } }
        }
        if m.removable {
            Button { m.remove(core, day: date) } label: {
                CraftIcon(name: "trash", size: 16).foregroundStyle(CraftTheme(dark: scheme == .dark).sub).frame(width: DictationButton.side, height: DictationButton.side).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle()).help("Elimina").accessibilityLabel("Elimina, \(m.spoken)")
        }
    }
}

/// Gli scritti da cui nasce una riflessione. Se uno è stato eliminato il nucleo non lo dà più, e qui non c'è.
struct JournalSources: View {
    let entries: [J]
    let open: (J) -> Void
    @State private var all = false
    @Environment(\.colorScheme) private var scheme
    private static let few = 4
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Nasce da questi scritti").todayFont(13).foregroundStyle(t.sub).padding(.bottom, 2)
                ForEach(all ? entries : Array(entries.prefix(Self.few))) { e in
                    let day = CoreStore.dayFormatter.date(from: e["date"].str).map { Fmt.italian("d MMMM yyyy").string(from: $0) } ?? e["date"].str
                    let body = e["body"].str.trimmingCharacters(in: .whitespacesAndNewlines), words = body.isEmpty ? JournalWords.title(e) : body
                    Button { open(e) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: words).todayFont(14, .medium).lineLimit(1)
                            Text(verbatim: day).todayFont(13).foregroundStyle(t.sub)
                        }.padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel([L10n.s("Apri"), String(words.prefix(60)), day].joined(separator: ", "))
                }
                if entries.count > Self.few, !all { JournalLink(title: String(localized: "Mostra tutti: \(entries.count)")) { all = true } }
            }
            .padding(.leading, 12).overlay(alignment: .leading) { Rectangle().fill(t.accent(.mind).opacity(0.4)).frame(width: 2).accessibilityHidden(true) }
            #if os(macOS)
            .padding(.leading, 76)
            #endif
            .padding(.bottom, 14)
        }
    }
}

/// «Cerca»: le voci e le note dei check-in con tutte le parole chieste, in qualunque anno.
struct JournalSearch: View {
    static let page = 50
    let query: String
    let go: (String) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var shown = JournalSearch.page
    var body: some View {
        let r = pages()
        VStack(alignment: .leading, spacing: 0) {
            if r.total == 0 { JournalEmpty(text: "Nessuna voce con queste parole.") }
            else {
                Text(r.total == 1 ? L10n.s("1 voce") : String(localized: "\(r.total) voci")).todayFont(13).foregroundStyle(CraftTheme(dark: scheme == .dark).sub)
                ForEach(Array(r.rows.enumerated()), id: \.offset) { i, e in row(e, first: i == 0) }
                if r.total > shown { JournalLink(title: L10n.s("Mostra altre voci")) { shown += Self.page } }
            }
        }.onChange(of: query) { shown = Self.page }
    }
    /// Il nucleo dà al massimo 200 voci per volta: più in là si chiedono altre pagine.
    private func pages() -> (rows: [J], total: Int) {
        var rows: [J] = [], total = 0
        for offset in stride(from: 0, to: shown, by: Self.page) {
            let r = core.get("mind.entries.list", ["q": query, "limit": Self.page, "offset": offset])
            rows += r["entries"].array; total = r["total"].int ?? 0
        }
        return (rows, total)
    }
    private func row(_ e: J, first: Bool) -> some View {
        let day = e["date"].str, name = e["kind"].str == "checkin" ? L10n.s("Check-in") : JournalWords.title(e)
        let when = CoreStore.dayFormatter.date(from: day).map { Fmt.italian("EEEE d MMMM yyyy").string(from: $0) } ?? day
        return JournalRow(lead: "", text: e["body"].str.isEmpty ? name : e["body"].str, detail: "\(name) · \(when)", first: first, lines: 4, indents: false) {
            JournalLink(title: L10n.s("Vai al giorno"), spoken: "\(name), \(when)") { go(day) }
        }
    }
}

// MARK: - Promemoria

/// I promemoria del Diario stanno nella tabella di tutti gli altri. Avvisa un dispositivo solo, quello su cui la persona li ha accesi:
/// la riga arriva anche sull'altro con la sincronizzazione, che la mostra ma non suona.
@MainActor enum JournalReminders {
    #if os(macOS)
    static let here = 1
    #else
    static let here = 2
    #endif
    static func isJournal(_ kind: String) -> Bool { kind.hasPrefix("mind_") }
    static func row(_ core: CoreStore, _ p: JournalPractice) -> J? { core.get("settings.reminders.list").array.first { $0["kind"].str == p.kind } }
    /// Ogni giorno: nessun giorno scelto, o tutti e sette.
    static func daily(_ r: J?) -> Bool { [0, 7].contains(Set((r?["weekdays"].str ?? "").split(separator: ",")).count) }
    /// La domanda dell'interruttore, scritta e letta ad alta voce: «ogni giorno» solo dove i giorni non si scelgono.
    static func ask(_ p: JournalPractice, _ r: J?) -> String { L10n.s(p == .time || !daily(r) ? "Ricordamelo" : "Ricordamelo ogni giorno") }
    /// L'aiuto della campanella.
    static func hint(_ p: JournalPractice, _ r: J?) -> String {
        guard r?["enabled"].bool == true else { return ask(p, r) }
        return daily(r) ? L10n.s("Promemoria di ogni giorno") : String(localized: "Promemoria, \(p.title)")
    }

    /// Se questo dispositivo deve programmare l'avviso. Quelli del Diario dove sono stati accesi, gli altri secondo `MoreReminders.rings`.
    static func fires(_ r: MoreReminder, _ core: CoreStore, rings: Bool) -> Bool {
        isJournal(r.kind) ? r.raw["lead_days"].int == here && core.prefs.bool("areas.mind", true) : rings
    }
    @discardableResult static func save(_ core: CoreStore, _ p: JournalPractice, time: String, on: Bool, device: Int = here, weekdays: String? = nil) -> Bool {
        var a: [String: Any] = ["kind": p.kind, "title": "WellCraft", "time": time, "enabled": on, "lead_days": device]
        let old = row(core, p)
        if let id = old?["id"].int { a["id"] = id }
        if let w = weekdays ?? old?["weekdays"].string, !w.isEmpty { a["weekdays"] = w }
        guard core.perform("settings.reminders.save", a) != nil else { return false }
        schedule(core); return true
    }
    /// Nelle prove automatiche niente richieste di sistema né avvisi veri.
    static var testing: Bool { CraftLaunch.args.contains("--demo") || CraftLaunch.capture }
    static func schedule(_ core: CoreStore) { if !testing { MoreReminders.resync(core) } }
    /// Chiede il permesso solo qui, quando la persona accende un promemoria.
    static func allowed() async -> Bool {
        if testing { return true }
        let a = await MoreReminders.access()
        return a == .undetermined ? await MoreReminders.requestAccess() == .allowed : a == .allowed
    }
    /// L'ora in cui arriva davvero, se cade nelle ore di silenzio.
    static func moved(_ core: CoreStore, _ time: String) -> String? {
        let p = core.prefs, r = MoreReminders.shiftOutOfQuiet(time, from: p.str("reminders.quiet_from", "22:00"), to: p.str("reminders.quiet_to", "08:00"))
        guard let h = r.0, let m = r.1 else { return nil }
        let s = String(format: "%02d:%02d", h, m)
        return s == time ? nil : s
    }
}

/// La campanella: spenta, o con l'ora.
struct JournalBell: View {
    let practice: JournalPractice
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var open = false
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), row = JournalReminders.row(core, practice), on = row?["enabled"].bool ?? false, time = row?["time"].str ?? ""
        Button { open = true } label: {
            HStack(spacing: 5) {
                CraftIcon(name: "bell", size: 17)
                if on { Text(verbatim: time).todayFont(13, .semibold).monospacedDigit() }
            }.foregroundStyle(on ? t.accent(.mind) : t.edge).fixedSize().padding(.horizontal, 6).frame(minWidth: DictationButton.side, minHeight: DictationButton.side).contentShape(Rectangle())
        }
        .buttonStyle(CraftPressStyle()).help(JournalReminders.hint(practice, row))
        .accessibilityLabel("Promemoria, \(practice.title)").accessibilityValue(on ? !JournalReminders.daily(row) ? time : String(localized: "Ogni giorno alle \(time)") : L10n.s("Spento"))
        .popover(isPresented: $open) { JournalReminderForm(practice: practice).environmentObject(core) }
    }
}

/// I giorni dell'avviso; tutti accesi, o nessuno scelto, vuol dire ogni giorno.
private struct JournalDays: View {
    let chosen: String
    let save: (String) -> Void
    @Environment(\.colorScheme) private var scheme
    private static let names = ["Lunedì", "Martedì", "Mercoledì", "Giovedì", "Venerdì", "Sabato", "Domenica"]
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), set = Set(chosen.split(separator: ",").compactMap { Int($0) }), on = set.isEmpty ? Set(1...7) : set
        HStack(spacing: 6) {
            ForEach(1...7, id: \.self) { d in
                Button {
                    // Toglierli tutti non vuol dire «mai»: l'ultimo resta, per spegnere c'è l'interruttore.
                    var n = on; if n.contains(d) { if n.count > 1 { n.remove(d) } } else { n.insert(d) }
                    save(n.sorted().map(String.init).joined(separator: ","))
                } label: {
                    Text(L10n.s(Self.names[d - 1]).prefix(1)).todayFont(13, .semibold).foregroundStyle(on.contains(d) ? t.onAction : t.ink).frame(maxWidth: .infinity, minHeight: 32)
                        .background(on.contains(d) ? t.accent(.mind) : t.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle()).accessibilityLabel(L10n.s(Self.names[d - 1])).accessibilityAddTraits(on.contains(d) ? .isSelected : [])
            }
        }
    }
}

struct JournalReminderForm: View {
    let practice: JournalPractice
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var at = Date()
    @State private var loaded = false
    @State private var blocked = false
    @Environment(\.dynamicTypeSize) private var size
    private var time: String { CoreStore.timeFormatter.string(from: at) }
    /// L'ora mostrata all'apertura o salvata per ultima: se non è cambiata da qui, non si riscrive.
    @State private var shown = ""
    /// L'ora da salvare insieme al resto: quella toccata qui, altrimenti quella che c'è adesso.
    private var hour: String { time == shown ? JournalReminders.row(core, practice)?["time"].string ?? time : time }
    private func show(_ s: String) { at = CoreStore.timeFormatter.date(from: s) ?? at; shown = time }

    var body: some View {
        #if os(iOS)
        // Con il testo molto grande il riquadro non basterebbe: diventa un foglio che scorre.
        if size.isAccessibilitySize { ScrollView { form }.presentationCompactAdaptation(.sheet) } else { form.frame(width: 320).presentationCompactAdaptation(.popover) }
        #else
        form.frame(width: 320)
        #endif
    }
    private var form: some View {
        let t = CraftTheme(dark: scheme == .dark), row = JournalReminders.row(core, practice), on = row?["enabled"].bool ?? false
        let elsewhere = on && row?["lead_days"].int != JournalReminders.here
        return VStack(alignment: .leading, spacing: 10) {
            Text(practice.title).todayFont(17, .semibold).accessibilityAddTraits(.isHeader)
            HStack(spacing: 12) {
                Text(verbatim: JournalReminders.ask(practice, row)).todayFont(15).fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
                Spacer(minLength: 8)
                MoreSwitch(isOn: Binding(get: { on }, set: { turn($0) }), label: JournalReminders.ask(practice, row))
            }
            if practice == .time { JournalDays(chosen: row?["weekdays"].str ?? "") { put(on: on, device: row?["lead_days"].int ?? JournalReminders.here, weekdays: $0) } }
            DatePicker("Ora", selection: $at, displayedComponents: .hourAndMinute).todayFont(15).datePickerStyle(.compact)
            if blocked {
                note("Le notifiche di WellCraft sono bloccate. Consentile nelle impostazioni del sistema, poi riaccendi il promemoria.", t)
                JournalLink(title: L10n.s("Apri le impostazioni di sistema")) { MoreReminders.openSystemSettings() }
            } else if on, !core.prefs.bool("reminders.enabled", true) {
                note("I promemoria di WellCraft sono spenti: questo non arriva finché non li riaccendi.", t)
                JournalLink(title: L10n.s("Riaccendi i promemoria")) { core.perform("settings.set", ["key": "reminders.enabled", "value": "true"]); JournalReminders.schedule(core) }
            } else if elsewhere {
                note(JournalReminders.here == 1 ? "L’avviso arriva sull’iPhone, dove l’hai acceso." : "L’avviso arriva sul Mac, dove l’hai acceso.", t)
                JournalLink(title: L10n.s("Avvisami qui")) { turn(true) }
            } else {
                if let m = JournalReminders.moved(core, time) { Text("Cade nelle ore di silenzio: arriva alle \(m).").todayFont(13).fixedSize(horizontal: false, vertical: true) }
                note("L’avviso non dice di che cosa si tratta.", t)
            }
        }
        .padding(18).foregroundStyle(t.ink)
        .onAppear {
            guard !loaded else { return }
            show(row?["time"].string ?? practice.hour); loaded = true
        }
        // Cambiata altrove mentre il modulo è aperto: si mostra quella nuova, se qui non si è toccata.
        .onChange(of: row?["time"].string) { _, n in if let n, loaded, time == shown { show(n) } }
        // L'ora si salva quando si smette di cambiarla: ogni tasto riscriverebbe la riga e gli avvisi.
        .task(id: time) { try? await Task.sleep(nanoseconds: 500_000_000); if !Task.isCancelled { keep() } }
        .onDisappear(perform: keep)
    }
    private func note(_ s: String, _ t: CraftTheme) -> some View { Text(L10n.s(s)).todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
    private func keep() {
        guard loaded, time != shown, let r = JournalReminders.row(core, practice), r["enabled"].bool, r["time"].str != time else { return }
        if JournalReminders.save(core, practice, time: time, on: true, device: r["lead_days"].int ?? JournalReminders.here) { shown = time }
    }
    /// Con l'interruttore o i giorni si salva anche l'ora toccata: da lì è quella mostrata, e un cambio fatto altrove si vede.
    private func put(on: Bool, device: Int = JournalReminders.here, weekdays: String? = nil) {
        if JournalReminders.save(core, practice, time: hour, on: on, device: device, weekdays: weekdays) { shown = time }
    }
    private func turn(_ on: Bool) {
        blocked = false
        guard on else { put(on: false); return }
        Task { if await JournalReminders.allowed() { put(on: true) } else { blocked = true } }
    }
}

// MARK: - Giorno per giorno

/// Una linea per voce, su tutti i giorni del periodo. Dove manca la risposta la linea si interrompe: un vuoto resta un vuoto.
struct JournalChart: View {
    /// Righe di `mind.checkin.list`, in qualunque ordine.
    let checkins: [J]
    /// Righe di `sleep.list`: sono ore e non risposte da 1 a 5, quindi si leggono puntando un giorno e non hanno una linea.
    let nights: [J]
    let days: Int
    let today: String
    @Environment(\.colorScheme) private var scheme
    #if os(iOS)
    @State private var on: Set<JournalScale> = [.mood]
    #else
    @State private var on: Set<JournalScale> = [.mood, .stress]
    #endif
    @State private var picked: Date?

    struct Point: Identifiable { let id: String, day: Date, value: Int, run: Int }
    static func points(_ s: JournalScale, _ rows: [String: J], _ days: [String]) -> [Point] {
        var out: [Point] = [], run = 0
        for d in days {
            guard let v = rows[d]?[s.rawValue].int, let at = CoreStore.dayFormatter.date(from: d) else { run += 1; continue }
            out.append(Point(id: "\(s.rawValue) \(d)", day: at, value: v, run: run))
        }
        return out
    }
    static func span(_ days: Int, _ today: String) -> [String] { (0..<days).map { JournalWords.shift(today, $0 - days + 1) } }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let rows = Dictionary(checkins.map { ($0["date"].str, $0) }, uniquingKeysWith: { a, _ in a }), span = Self.span(days, today)
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { chips(t) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) { chips(t) }
            }
            // Dentro il grafico il testo cresce fino a un certo punto, poi le date si coprirebbero: le risposte si leggono intere qui sotto.
            plot(rows, span, t).dynamicTypeSize(...DynamicTypeSize.xxLarge).frame(height: 210)
            // Una riga sola, sempre allo stesso posto: puntando un giorno dice le sue risposte, senza spostare la pagina.
            Text(reading(rows) ?? L10n.s(Self.help)).todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
        }
    }

    #if os(iOS)
    private static let help = "Sono le tue risposte. Dove manca il check-in, la linea è tratteggiata."
    #else
    private static let help = "Sono le tue risposte. Dove manca il check-in, la linea si interrompe."
    #endif

    @ViewBuilder private func chips(_ t: CraftTheme) -> some View {
        ForEach(JournalScale.allCases) { s in
            let lit = on.contains(s)
            Button { if lit { on.remove(s) } else { on.insert(s) } } label: {
                HStack(spacing: 7) {
                    ZStack {
                        Path { p in p.move(to: CGPoint(x: 0, y: 6)); p.addLine(to: CGPoint(x: 24, y: 6)) }.stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: s.dash))
                        s.symbol.frame(width: 9, height: 9)
                    }.frame(width: 24, height: 12).foregroundStyle(lit ? s.tint(t) : t.edge)
                    Text(s.title).todayFont(13, lit ? .semibold : .medium).foregroundStyle(lit ? t.ink : t.sub).multilineTextAlignment(.leading)
                }.padding(.horizontal, 10).padding(.vertical, 4).frame(minHeight: DictationButton.side)
                    .background(lit ? s.tint(t).opacity(t.dark ? 0.20 : 0.11) : t.ink.opacity(t.dark ? 0.08 : 0.05), in: RoundedRectangle(cornerRadius: 11)).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle()).accessibilityLabel("Linea \(s.title)").accessibilityValue(L10n.s(lit ? "Acceso" : "Spento")).accessibilityAddTraits(.isToggle)
        }
    }

    private func plot(_ rows: [String: J], _ span: [String], _ t: CraftTheme) -> some View {
        let first = CoreStore.dayFormatter.date(from: span.first ?? today) ?? Date(), last = CoreStore.dayFormatter.date(from: today) ?? Date()
        return Chart {
            if let picked { RuleMark(x: .value(L10n.s("Giorno"), picked)).foregroundStyle(t.edge).lineStyle(StrokeStyle(lineWidth: 1)).accessibilityHidden(true) }
            ForEach(JournalScale.allCases.filter(on.contains)) { s in
                ForEach(Self.points(s, rows, span)) { p in
                    #if os(macOS)
                    line(p, s, t)
                    #endif
                    dot(p, s, t)
                }
            }
        }
        .chartXScale(domain: first.addingTimeInterval(-43_200)...last.addingTimeInterval(43_200), range: .plotDimension(startPadding: 14, endPadding: 22)).chartYScale(domain: 0.7...5.3).chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: [1, 2, 3, 4, 5]) { v in
                AxisGridLine().foregroundStyle(t.rule)
                AxisValueLabel { if let n = v.as(Int.self) { Text(verbatim: "\(n)").todayFont(13).foregroundStyle(t.sub) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: ticks(span)) { v in
                AxisValueLabel(anchor: .top) { if let d = v.as(Date.self) { Text(verbatim: Fmt.italian("d MMM").string(from: d)).todayFont(13).foregroundStyle(t.sub) } }
            }
        }
        #if os(iOS)
        .chartBackground { JournalCurves(rows: rows, span: span, on: on, proxy: $0) }
        #endif
        .chartOverlay { proxy in
            GeometryReader { g in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in if case .active(let at) = phase { point(at, proxy, g) } else { picked = nil } }
                    #if os(iOS)
                    .onTapGesture { point($0, proxy, g) }
                    #endif
                    .accessibilityHidden(true)   // i valori li leggono i punti
            }
        }
        .drawnOnce()
        .accessibilityElement(children: .contain).accessibilityLabel(L10n.s("Giorno per giorno"))
    }
    /// Poche date a distanza uguale, che finiscono con oggi.
    private func ticks(_ span: [String]) -> [Date] {
        #if os(iOS)
        let n = 3
        #else
        let n = span.count == 7 ? 6 : 4
        #endif
        return (0...n).compactMap { CoreStore.dayFormatter.date(from: span[($0 * (span.count - 1)) / n]) }
    }
    private func point(_ at: CGPoint, _ proxy: ChartProxy, _ g: GeometryProxy) {
        guard let f = proxy.plotFrame, let d: Date = proxy.value(atX: at.x - g[f].origin.x) else { return }
        // Il giorno più vicino, mai oltre oggi.
        let day = CoreStore.dayFormatter.string(from: d.addingTimeInterval(43_200)), next = CoreStore.dayFormatter.date(from: min(day, today))
        if picked != next { picked = next }
    }
    private func reading(_ rows: [String: J]) -> String? {
        guard let picked else { return nil }
        let day = CoreStore.dayFormatter.string(from: picked), row = rows[day] ?? J(nil)
        var said = JournalScale.allCases.filter(on.contains).compactMap { s in row[s.rawValue].int.map { "\(s.title) \($0)" } }
        if let m = nights.first(where: { $0["date"].str == day })?["minutes"].int { said.append("\(L10n.s("Ore di sonno")) \(JournalWords.duration(m))") }
        return "\(JournalWords.day(day)): " + (said.isEmpty ? L10n.s("nessuna risposta") : said.joined(separator: " · "))
    }
    private func line(_ p: Point, _ s: JournalScale, _ t: CraftTheme) -> some ChartContent {
        LineMark(x: .value(L10n.s("Giorno"), p.day), y: .value(s.title, Double(p.value) + s.nudge), series: .value(L10n.s("Voce"), "\(s.rawValue) \(p.run)"))
            .foregroundStyle(s.tint(t)).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: s.dash))
            .accessibilityHidden(true)   // la risposta la legge il punto, una volta sola
    }
    private func dot(_ p: Point, _ s: JournalScale, _ t: CraftTheme) -> some ChartContent {
        PointMark(x: .value(L10n.s("Giorno"), p.day), y: .value(s.title, Double(p.value) + JournalCurve.nudge(s, on)))
            .symbol(s.symbol).symbolSize(days > 28 ? 22 : 50).foregroundStyle(s.tint(t))
            .accessibilityLabel(Text(verbatim: "\(s.title), \(Fmt.date(CoreStore.dayFormatter.string(from: p.day)))")).accessibilityValue(Text("\(p.value) su 5"))
    }
}

// MARK: - La frase di aiuto

struct JournalHelp: View { var body: some View { AreaHelp(page: .mind) } }

// MARK: - Ciò che era scritto nel piano e fra le persone

/// Si legge, si copia e si elimina: non si scrive più. La tua IA non ci arriva: i comandi che lo leggono restano fuori dai suoi strumenti.
struct JournalKept: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var open: Bool
    /// Aperto da subito: sta già in un foglio con il suo «Chiudi».
    private let alone: Bool
    init(open: Bool = false) { _open = State(initialValue: open); alone = open }

    private static let fields = [("early_signals", "Segnali precoci che riconosci"), ("what_helps", "Che cosa ti aiuta"), ("what_to_avoid", "Che cosa preferisci evitare"),
                                 ("first_steps", "Primi passi concreti"), ("evening_routine", "Routine serale")]
    @MainActor static func hasAny(_ core: CoreStore) -> Bool {
        let m = core.get("mind.plan.get")
        return !m["contacts"].array.isEmpty || fields.contains { !m["plan"][$0.0].str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), m = core.get("mind.plan.get")
        let plan = Self.fields.filter { !m["plan"][$0.0].str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }, people = m["contacts"].array
        VStack(alignment: .leading, spacing: 6) {
            JournalHead(title: L10n.s("Ciò che avevi già scritto")) { if !alone { JournalLink(title: L10n.s(open ? "Chiudi" : "Apri"), spoken: L10n.s("Ciò che avevi già scritto")) { open.toggle() } } }
            Text("«Il tuo piano» e «Persone a cui rivolgerti» non si compilano più. Quello che c’era resta qui, e la tua IA non lo legge.").todayFont(14).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            if open {
                if !plan.isEmpty { group("Il tuo piano") }
                ForEach(Array(plan.enumerated()), id: \.element.0) { i, f in
                    let text = m["plan"][f.0].str
                    row(text, L10n.s(f.1), first: i == 0) { removeField(f.0, L10n.s(f.1)) }
                }
                if !people.isEmpty { group("Persone a cui rivolgerti") }
                ForEach(Array(people.enumerated()), id: \.element.id) { i, c in
                    row(c["name"].str, [c["role"].str, c["phone"].str, c["note"].str].filter { !$0.isEmpty }.joined(separator: " · "), first: i == 0, person: true) { removePerson(c) }
                }
            }
        }
    }
    private func group(_ s: String) -> some View { Text(L10n.s(s)).todayFont(15, .semibold).padding(.top, 10).accessibilityAddTraits(.isHeader) }
    private func row(_ text: String, _ detail: String, first: Bool, person: Bool = false, remove: @escaping () -> Void) -> some View {
        let t = CraftTheme(dark: scheme == .dark), name = person ? text : detail
        return VStack(alignment: .leading, spacing: 4) {
            if !first { Rectangle().fill(t.rule).frame(height: 1).accessibilityHidden(true).padding(.bottom, 8) }
            Text(verbatim: text).todayFont(15).lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if !detail.isEmpty { Text(verbatim: detail).todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
            HStack(spacing: 16) {
                JournalLink(title: L10n.s("Copia"), spoken: name) {
                    MoreClipboard.copy(person ? [text, detail].filter { !$0.isEmpty }.joined(separator: "\n") : text)
                    AccessibilityNotification.Announcement(L10n.s("Copiato")).post()
                }
                JournalLink(title: L10n.s("Elimina"), spoken: name, run: remove)
            }
        }.padding(.top, 6).rowSwipe(delete: remove)
    }
    private func removeField(_ key: String, _ name: String) {
        UndoCenter.shared.close(core)
        guard let old = JournalPlan.now(core)?[key], JournalPlan.write(core, [key: ""]) else { return }
        UndoCenter.shared.offer(core, name: name) { _ = JournalPlan.write(core, [key: old]) }
    }
    private func removePerson(_ c: J) {
        UndoCenter.shared.close(core)
        guard core.perform("mind.contacts.delete", ["id": c["id"].int ?? 0]) != nil else { return }
        UndoCenter.shared.offer(core, name: c["name"].str) { core.perform("mind.contacts.save", c.dict.filter { ["name", "role", "phone", "note", "sort"].contains($0.key) && !($0.value is NSNull) }) }
    }
}

/// Il piano personale. Si scrive solo ciò che è cambiato: gli altri campi si rileggono adesso, perché `mind.plan.save` li riscrive tutti.
/// Se non si leggono non si salva niente: li svuoterebbe.
@MainActor enum JournalPlan {
    static let keys = ["early_signals", "what_helps", "what_to_avoid", "first_steps", "evening_routine"]
    static func now(_ core: CoreStore) -> [String: String]? {
        do { let p = try core.call("mind.plan.get")["plan"]; return Dictionary(uniqueKeysWithValues: keys.map { ($0, p[$0].str) }) }
        catch { core.failure = error as? CoreFailure; return nil }
    }
    static func write(_ core: CoreStore, _ changes: [String: String]) -> Bool {
        guard let now = now(core) else { return false }
        return core.perform("mind.plan.save", now.merging(changes) { $1 }) != nil
    }
}

// MARK: - I due segni che mancano fra le icone

/// Stesso tratto delle altre (1,65 su 24). Quando le icone «sun» e «compass» saranno negli asset, qui basta `CraftIcon`.
struct JournalIcon: View {
    let practice: JournalPractice
    var size: CGFloat = 20
    var body: some View {
        switch practice {
        case .gratitude: Sun().stroke(style: line).frame(width: size, height: size).accessibilityHidden(true)
        case .values: Compass().stroke(style: line).frame(width: size, height: size).accessibilityHidden(true)
        case .checkin: CraftIcon(name: "mind", size: size)
        case .journal: CraftIcon(name: "pencil", size: size)
        case .evening: CraftIcon(name: "moon", size: size)
        case .day: CraftIcon(name: "calendar", size: size)
        case .time: CraftIcon(name: "week", size: size)
        }
    }
    private var line: StrokeStyle { StrokeStyle(lineWidth: 1.65 * size / 24, lineCap: .round, lineJoin: .round) }
    private struct Sun: Shape {
        func path(in r: CGRect) -> Path {
            let u = r.width / 24, c = CGPoint(x: r.midX, y: r.midY)
            var p = Path(ellipseIn: CGRect(x: c.x - 4 * u, y: c.y - 4 * u, width: 8 * u, height: 8 * u))
            for k in 0..<8 {
                let a = Double(k) * .pi / 4, x = CGFloat(cos(a)), y = CGFloat(sin(a))
                p.move(to: CGPoint(x: c.x + 7 * u * x, y: c.y + 7 * u * y)); p.addLine(to: CGPoint(x: c.x + 9 * u * x, y: c.y + 9 * u * y))
            }
            return p
        }
    }
    private struct Compass: Shape {
        func path(in r: CGRect) -> Path {
            let u = r.width / 24
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * u, y: r.minY + y * u) }
            var p = Path(ellipseIn: CGRect(x: r.minX + 3 * u, y: r.minY + 3 * u, width: 18 * u, height: 18 * u))
            p.move(to: at(15.6, 8.4)); p.addLine(to: at(13.4, 13.4)); p.addLine(to: at(8.4, 15.6)); p.addLine(to: at(10.6, 10.6)); p.closeSubpath()
            return p
        }
    }
}
