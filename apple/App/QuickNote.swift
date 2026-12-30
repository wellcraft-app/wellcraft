import SwiftUI

// La nota veloce: lo stesso campo in ogni pagina, su Mac e iPhone. Si scrive o si detta, si salva com'è, e la
// si riordina dopo, da soli o con la propria IA. Nel Diario è un «pensiero libero»: resta fra gli scritti del Diario e mai fra le note.

private struct OnBandKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// La nota sta sulla testata a colori: sotto il campo il testo è bianco, e le aree compaiono solo quando si scrive.
    var onBand: Bool { get { self[OnBandKey.self] } set { self[OnBandKey.self] = newValue } }
}

private struct NoteExampleKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    /// L'invito a scrivere di una pagina più precisa della sua sezione: in Cardio l'esempio è una corsa, non la panca.
    var noteExample: String? { get { self[NoteExampleKey.self] } set { self[NoteExampleKey.self] = newValue } }
}

struct QuickNoteField: View {
    enum Place { case today, training, nutrition, health, mind }
    let place: Place
    @EnvironmentObject private var core: CoreStore
    @StateObject private var voice = Dictation()
    @State private var text = ""
    @State private var area: String?
    @State private var saved = false
    /// L'elenco aperto: quello da riordinare o quello già riordinato.
    private enum Listing: Int, Identifiable { case open, done; var id: Int { rawValue } }
    @State private var listing: Listing?
    @FocusState private var typing: Bool

    static func prompt(_ p: Place) -> String {
        #if os(iOS)
        // In una riga di telefono l'esempio si taglierebbe a metà.
        switch p { case .training: return "Com’è andata?"; case .nutrition: return "Che cosa hai mangiato?"; case .health: return "Che cosa vuoi ricordare?"; default: break }
        #endif
        switch p {
        case .today: return "Scrivi o detta quello che vuoi ricordare"
        case .training: return "Com’è andata? Per esempio: panca 3 serie da 8 con 70 kg"
        case .nutrition: return "Che cosa hai mangiato? Per esempio: riso, pollo e due biscotti"
        case .health: return "Per esempio: devo prenotare il controllo della vista"
        case .mind: return "Un pensiero libero"
        }
    }
    /// Le aree che si possono scegliere su Oggi. Il Diario non c'è mai; Salute manca dove l'app non la contiene.
    static func choices(_ core: CoreStore) -> [(String?, String)] {
        var out: [(String?, String)] = [(nil, "Decidi dopo"), ("training", "Allenamento"), ("nutrition", "Nutrizione")]
        if QuickNote.offersHealth { out.append(("health", "Salute")) }
        return out.filter { o in o.0.map { core.prefs.bool("areas.\($0)", true) } ?? true }
    }
    private var own: String? { place.own ?? area }
    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        QuickNoteFace(place: place, voice: voice, text: $text, area: $area, saved: saved, typing: typing, focus: $typing, save: save) { listing = $0 ? .done : .open }
            .onChange(of: text) { _, v in voice.edited(v); if !v.isEmpty { saved = false } }
            .onAppear {
                if text.isEmpty, let k = QuickNoteDraft.kept[place] { text = k.text; area = k.area }
                takeCursor()
            }
            // Riaperto mentre sta ancora svanendo, il campo è lo stesso di prima e non «compare»: senza questo la richiesta resterebbe lì.
            .onReceive(DeskNotes.shared.$called.dropFirst()) { _ in
                #if DEBUG
                if DeskNotes.shared.deaf { return }
                #endif
                takeCursor()
            }
            #if os(macOS)
            .onExitCommand { DeskNotes.shared.set(place, false) }
            #endif
            .onChange(of: text) { _, v in QuickNoteDraft.kept[place] = v.isEmpty ? nil : (v, area) }
            .onChange(of: area) { _, v in if !text.isEmpty { QuickNoteDraft.kept[place] = (text, v) } }
            // Dati cancellati o sostituiti: anche la nota scritta a metà va via con loro.
            .onReceive(NotificationCenter.default.publisher(for: OpenDrafts.gone)) { _ in voice.stop(); text = ""; area = nil; saved = false }
            // «Chiedi», nella testata, ha portato il testo nella chat.
            .onReceive(DeskNotes.shared.$asked.dropFirst()) { _ in if DeskNotes.shared.taken == place { voice.stop(); text = ""; area = nil } }
            .sheet(item: $listing) { QuickNotesSheet(old: $0 == .done, area: place.own.map(QuickNotesSheet.Filter.area) ?? .all).environmentObject(core) }
    }

    /// Appena aperta con il pulsante, la nota prende il cursore. La richiesta si usa una volta sola.
    private func takeCursor() {
        guard DeskNotes.shared.wants == place else { return }
        DeskNotes.shared.wants = nil
        // Una richiesta può andare persa: si ripete, al massimo per un secondo. Senza cursore, ciò che si scrive non arriva da nessuna parte.
        Task { @MainActor in
            #if os(macOS)
            let asked = Assistant.shared.focus
            #endif
            for _ in 0..<16 {
                if !typing { typing = true }
                try? await Task.sleep(nanoseconds: 60_000_000)
                if !DeskNotes.shared.open(place) { break }
                #if os(macOS)
                if Assistant.shared.focus != asked { break }   // adesso il cursore serve alla chat
                // `typing` può restare vero quando la finestra ha già tolto il cursore, per esempio mentre il pannello della chat si chiude.
                // Si riprova solo se il cursore non è da nessuna parte: chi intanto ha toccato un altro campo resta lì.
                if typing, let w = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), w.firstResponder === w { typing = false; await Task.yield() }
                #else
                if typing { break }
                #endif
            }
        }
    }

    private func save() {
        guard !empty else { return }
        voice.stop()
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines), at = "\(core.today)T\(core.nowTime):00"
        let r = place == .mind
            ? core.perform("mind.entries.save", ["kind": "thought_dump", "body": body, "date": core.today, "at": at])
            : core.perform("notes.save", ["text": body, "area": own as Any? ?? NSNull(), "at": at, "device": QuickNote.device])
        guard r != nil else { return }   // il motivo è già a schermo e il testo resta nel campo
        text = ""; area = nil; saved = true
        AccessibilityNotification.Announcement(L10n.s("Salvata")).post()
        Task { try? await Task.sleep(nanoseconds: 2_500_000_000); saved = false }
    }
}

private struct NoteSpotKey: EnvironmentKey { static let defaultValue: ((CGRect) -> Void)? = nil }
extension EnvironmentValues {
    /// Sul Mac: a chi dire dove sta il campo, per il passaggio da una sezione all'altra.
    var noteSpot: ((CGRect) -> Void)? { get { self[NoteSpotKey.self] } set { self[NoteSpotKey.self] = newValue } }
}
/// Quello che si stava scrivendo in una sezione: sul Mac la pagina che si lascia non resta viva, il testo sì. Solo in memoria.
@MainActor enum QuickNoteDraft { static var kept: [QuickNoteField.Place: (text: String, area: String?)] = [:] }

extension QuickNoteField.Place {
    var own: String? { switch self { case .training: return "training"; case .nutrition: return "nutrition"; case .health: return "health"; default: return nil } }
    var tint: CraftArea { switch self { case .today: return .today; case .training: return .training; case .nutrition: return .nutrition; case .health: return .health; case .mind: return .mind } }
}

/// L'aspetto del campo. Lo stato resta in `QuickNoteField`.
#if os(iOS)
/// Il campo com'è, senza cursore né dettatura: la copia per la testata ferma di un passaggio fra sezioni. `moving` fa rileggere il testo.
struct QuickNoteStill: View {
    let place: QuickNoteField.Place
    @ObservedObject var swipe: SectionSwipe
    @StateObject private var voice = Dictation()
    @FocusState private var typing: Bool
    var body: some View {
        let k = QuickNoteDraft.kept[place]
        QuickNoteFace(place: place, voice: voice, text: .constant(k?.text ?? ""), area: .constant(k?.area), saved: false, typing: false, focus: $typing, save: {}) { _ in }
    }
}
#endif
struct QuickNoteFace: View {
    let place: QuickNoteField.Place
    @ObservedObject var voice: Dictation
    @Binding var text: String
    @Binding var area: String?
    let saved: Bool, typing: Bool
    let focus: FocusState<Bool>.Binding
    let save: () -> Void
    /// Apre l'elenco; vero per quelle già riordinate.
    let list: (Bool) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.onBand) private var onBand
    @Environment(\.noteSpot) private var noteSpot
    @Environment(\.noteExample) private var example
    @Environment(\.deskBandCopy) private var copy
    private var invite: String { L10n.s(example ?? QuickNoteField.prompt(place)) }
    private var own: String? { place.own ?? area }
    private var tint: CraftArea { place.tint }
    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                CraftIcon(name: "pencil", size: 20).foregroundStyle(t.accent(tint)).accessibilityHidden(true)
                TextField(invite, text: $text, prompt: Text(invite).foregroundColor(t.sub), axis: .vertical)
                    .textFieldStyle(.plain).todayFont(onBand ? 14 : 16).lineLimit(1...6).focused(focus).onSubmit(save)
                    .padding(.vertical, 8).frame(minHeight: DictationButton.side)
                    .accessibilityLabel(place == .mind ? "Pensiero libero" : "Nota veloce")
                DictationButton(voice: voice, text: $text, compact: compact)
                if !empty {
                    Button(action: save) { Text("Salva").todayFont(15, .semibold).foregroundStyle(t.onAction).padding(.horizontal, 16).frame(minHeight: DictationButton.side).background(t.action, in: RoundedRectangle(cornerRadius: 13)) }
                        .buttonStyle(CraftPressStyle()).transition(.opacity)
                }
            }
            .padding(.leading, 18).padding(.trailing, 9).padding(.vertical, 8)
            .foregroundStyle(t.ink).background(t.surface, in: RoundedRectangle(cornerRadius: onBand ? 18 : 22))
            .overlay(RoundedRectangle(cornerRadius: onBand ? 18 : 22).stroke(onBand ? .white.opacity(typing ? 0.9 : 0) : t.accent(tint).opacity(typing ? 0.55 : 0), lineWidth: onBand ? 2 : 1.5))
            .shadow(color: .black.opacity(t.dark ? 0 : 0.06), radius: 5, y: 2)
            #if DEBUG && os(iOS)
            // Il campo e basta, come sul Mac: la riga sotto cambia da una sezione all'altra.
            .modifier(PhoneNoteFrame { if copy == nil { DeskNotes.shared.fields[place] = $0 } })
            #endif
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("palco")) } action: { if copy == nil { noteSpot?($0) } }
            DictationTrouble(voice: voice).padding(.horizontal, 6)
            if place != .mind { under(t) } else if saved { done(t).padding(.horizontal, 6) }
        }
        .animation(CraftMotion.animation(.content), value: empty)
        .animation(CraftMotion.animation(.fade), value: saved)
    }

    /// Sotto il campo: per chi è la nota (solo su Oggi) e quante aspettano. Se non c'è niente da dire, niente.
    @ViewBuilder private func under(_ t: CraftTheme) -> some View {
        let open = core.get("notes.list", own.map { place == .today ? [:] : ["area": $0, "sorted": "open", "limit": 1000] } ?? [:])
        let n = place == .today ? open["open"].int ?? 0 : open["notes"].array.count
        // Quando non resta niente da riordinare, nello stesso posto si torna a quelle già riordinate. Il Diario ha le sue pagine.
        let old = n == 0 && place != .mind && core.get("notes.list", own.map { place == .today ? [:] : ["area": $0, "sorted": "done"] } ?? [:])["notes"].array.contains { $0["sorted"].str == "done" }
        let ask = place == .today && (!onBand || !empty)
        #if os(macOS)
        // Quante sono lo dice il pulsante nella testata.
        let title = L10n.s("Apri le note da riordinare")
        #else
        let title = n == 1 ? L10n.s("1 nota da riordinare") : String(localized: "\(n) note da riordinare")
        #endif
        if ask || n > 0 || old || saved {
            let count = Group {
                if saved { done(t) }
                else if n > 0 {
                    Button { list(false) } label: { Text(title).todayFont(14, .semibold).foregroundStyle(onBand ? .white : t.ink).frame(minHeight: 30).contentShape(Rectangle()) }
                        .buttonStyle(CraftPressStyle(scale: 1)).fixedSize()
                } else if old {
                    Button { list(true) } label: { Text("Note già riordinate").todayFont(14, .medium).foregroundStyle(onBand ? .white : t.sub).frame(minHeight: 30).contentShape(Rectangle()) }
                        .buttonStyle(CraftPressStyle(scale: 1)).fixedSize()
                }
            }
            if ask {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) { count; chips(t) }
                    VStack(alignment: .leading, spacing: 6) { count; ScrollView(.horizontal, showsIndicators: false) { chips(t) } }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
            } else { count.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4) }
        }
    }
    private func done(_ t: CraftTheme) -> some View {
        HStack(spacing: 6) { CraftIcon(name: "tick", size: 15); Text("Salvata") }.todayFont(14, .semibold).foregroundStyle(onBand ? .white : t.accent(tint)).frame(minHeight: 30).fixedSize().accessibilityElement(children: .combine)
    }
    private func chips(_ t: CraftTheme) -> some View {
        HStack(spacing: 8) {
            Text("Per:").todayFont(14).foregroundStyle(onBand ? .white : t.sub)
            ForEach(QuickNoteField.choices(core), id: \.1) { c in
                let on = area == c.0
                Button { area = c.0 } label: {
                    Text(L10n.s(c.1)).todayFont(14, on ? .semibold : .medium).foregroundStyle(onBand ? (on ? Color(hex: 0x12151A) : .white) : on ? t.ink : t.sub).lineLimit(1).fixedSize()
                        .padding(.horizontal, 12).frame(minHeight: chipHeight)
                        .background(onBand ? .white.opacity(on ? 1 : 0.18) : on ? t.surface : t.ink.opacity(t.dark ? 0.08 : 0.05), in: RoundedRectangle(cornerRadius: 11)).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle()).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
    #if os(iOS)
    private let compact = true, chipHeight: CGFloat = 44
    #else
    private let compact = false, chipHeight: CGFloat = 30
    #endif
}

enum QuickNote {
    #if os(iOS)
    static let device = "iPhone"
    /// Sul telefono Salute non è fra le scelte: una nota che la riguarda si riordina sul Mac.
    static let offersHealth = false
    #else
    static let device = "Mac"
    static let offersHealth = !CraftStore.noHealth
    #endif
    /// Quante note aspettano in una sezione: su Oggi tutte, nel Diario nessuna.
    @MainActor static func waiting(_ core: CoreStore, _ p: QuickNoteField.Place) -> Int {
        guard p != .mind else { return 0 }
        return p.own.map { core.get("notes.list", ["area": $0, "sorted": "open", "limit": 1000])["notes"].array.count } ?? core.get("notes.list")["open"].int ?? 0
    }
    static func count(_ n: Int) -> String { n == 1 ? L10n.s("1 nota da riordinare") : String(localized: "\(n) note da riordinare") }
    static func areaTitle(_ a: String?) -> String { switch a { case "training": return "Allenamento"; case "nutrition": return "Nutrizione"; case "health": return "Salute"; default: return "Decidi dopo" } }
    static func craft(_ a: String?) -> CraftArea { a.flatMap(CraftArea.init(rawValue:)) ?? .today }
    static let phrase = "Leggi le mie note da riordinare in WellCraft. Per ognuna dimmi che cosa hai capito e che cosa vuoi registrare; scrivi solo dopo il mio sì. Se una nota non è chiara, chiedimelo."
}

/// Le note da riordinare e quelle già riordinate: si leggono, si correggono, si spostano, si segnano a mano o si affidano alla
/// propria IA. Sul telefono: destra elimina, sinistra riordina, un tocco corregge, tenendo premuto si sposta. Sul Mac le stesse azioni sono
/// pulsanti. Tutto si annulla.
struct QuickNotesSheet: View {
    enum Filter: Hashable { case all, area(String), later
        func has(_ n: J) -> Bool { switch self { case .all: return true; case .area(let a): return n["area"].str == a; case .later: return n["area"].string == nil } }
        var title: String { switch self { case .all: return "Tutte"; case .area(let a): return QuickNote.areaTitle(a); case .later: return QuickNote.areaTitle(nil) } }
    }
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var old: Bool
    @State private var area: Filter
    @State private var copied = false
    @State private var editing: String?
    @State private var draft = ""
    @FocusState private var typing: Bool
    init(old: Bool = false, area: Filter = .all) { _old = State(initialValue: old); _area = State(initialValue: area) }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let open = notes("open"), done = notes("done")
        let all = old ? done : open, list = all.filter(area.has)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(old ? "Note riordinate" : "Note da riordinare").todayFont(22, .semibold).tracking(-0.4).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                // Quante se ne vedono qui sotto, con il filtro scelto.
                if !list.isEmpty { Text(verbatim: "\(list.count)").todayFont(16, .medium).foregroundStyle(t.sub).monospacedDigit().accessibilityLabel(list.count == 1 ? L10n.s("1 nota") : String(localized: "\(list.count) note")) }
                Spacer(minLength: 8)
                Button("Chiudi") { if keep() { dismiss() } }.keyboardShortcut(.cancelAction).buttonStyle(.plain).todayFont(15, .semibold).fixedSize().frame(minHeight: 44)
            }.padding(.bottom, 6)
            if all.count > 0 { filters(all, t).padding(.bottom, 10) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !old, !list.isEmpty { ask(t).padding(.bottom, 14) }
                    if list.isEmpty { empty(all, t) }
                    #if os(iOS)
                    if !list.isEmpty {
                        Text(old ? "Scorri a destra per eliminare, a sinistra per rimetterla fra quelle da riordinare." : "Tocca per correggere. Scorri a destra per eliminare, a sinistra se l’hai riordinata. Tieni premuto per spostarla.")
                            .todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
                    }
                    #endif
                    ForEach(list) { n in
                        VStack(alignment: .leading, spacing: 0) {
                            if n.id != list.first?.id { Rectangle().fill(t.rule).frame(height: 1).accessibilityHidden(true) }
                            row(n, t)
                        }.transition(.opacity)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 70)   // la barra «Annulla» non copre l'ultima
                    .animation(CraftMotion.animation(.fade), value: list.map(\.id))
            }.scrollBounceBehavior(.basedOnSize)
            if !done.isEmpty || old {
                Button { if keep() { old.toggle(); if !notes(old ? "done" : "open").contains(where: area.has) { area = .all } } } label: {
                    Text(old ? L10n.s("Torna a quelle da riordinare") : String(localized: "Già riordinate: \(done.count)")).todayFont(14, .semibold).foregroundStyle(t.sub).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle(scale: 1))
            }
        }
        .padding(24).foregroundStyle(t.ink).background(t.surface.ignoresSafeArea())
        .undoBar(bottom: 64, sheet: true)
        #if os(macOS)
        .frame(width: 560, height: 560)
        #else
        .presentationDetents([.large]).interactiveDismissDisabled(editing != nil)
        #endif
    }

    /// Le più recenti prima. Dove Salute non c'è, le sue note non si nominano.
    private func notes(_ state: String) -> [J] {
        core.get("notes.list", ["sorted": state, "limit": 1000])["notes"].array.filter { !(CraftStore.noHealth && $0["area"].str == "health") }
    }

    // MARK: Filtro

    private func filters(_ all: [J], _ t: CraftTheme) -> some View {
        var list: [Filter] = [.all, .area("training"), .area("nutrition")]
        // Sul telefono Salute compare solo se una sua nota è già qui.
        if QuickNote.offersHealth || all.contains(where: { $0["area"].str == "health" }) { list.append(.area("health")) }
        list.append(.later)
        let shown = list.filter { f in f == .all || f == area || all.contains(where: f.has) }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { ForEach(shown, id: \.self) { f in chip(f, all.filter(f.has).count, t) } }
        }.accessibilityElement(children: .contain).accessibilityLabel("Area")
    }
    private func chip(_ f: Filter, _ n: Int, _ t: CraftTheme) -> some View {
        let on = area == f
        return Button { if keep() { area = f } } label: {
            HStack(spacing: 6) { Text(L10n.s(f.title)); Text(verbatim: "\(n)").monospacedDigit().foregroundStyle(t.sub) }
                .todayFont(14, on ? .semibold : .medium).foregroundStyle(on ? t.ink : t.sub).lineLimit(1).fixedSize()
                .padding(.horizontal, 12).frame(minHeight: max(30, DeskTouch.least))
                .background(t.ink.opacity(on ? (t.dark ? 0.18 : 0.11) : (t.dark ? 0.07 : 0.04)), in: RoundedRectangle(cornerRadius: 11)).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle()).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func ask(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Chiedi alla tua IA di riordinarle. Copia la frase e incollala nella chat.").todayFont(15).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            Button { MoreClipboard.copy(L10n.s(QuickNote.phrase)); copied = true } label: {
                HStack(spacing: 8) { CraftIcon(name: copied ? "tick" : "doc", size: 17); Text(copied ? "Frase copiata" : "Copia la frase") }.todayFont(15, .semibold).foregroundStyle(t.onAction)
                    .padding(.horizontal, 16).frame(minHeight: DictationButton.side).background(t.action, in: RoundedRectangle(cornerRadius: 13))
            }.buttonStyle(CraftPressStyle())
        }
    }
    private func empty(_ all: [J], _ t: CraftTheme) -> some View {
        VStack(spacing: 10) {
            CraftIcon(name: old ? "folder" : "tick", size: 26).foregroundStyle(t.sub)
            Text(all.isEmpty ? L10n.s(old ? "Qui trovi le note dopo averle riordinate." : "Non c’è niente da riordinare.") : String(localized: "Nessuna nota in «\(L10n.s(area.title))»."))
                .todayFont(16, .semibold).multilineTextAlignment(.center)
            if all.isEmpty, !old { Text("Quando scrivi o detti una nota, la ritrovi qui.").todayFont(14).foregroundStyle(t.sub).multilineTextAlignment(.center) }
            if !all.isEmpty { link("Mostra tutte", t) { area = .all } }
        }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity).padding(.vertical, 56)
    }

    // MARK: Una nota

    @ViewBuilder private func row(_ n: J, _ t: CraftTheme) -> some View {
        if editing == n["id"].str { editor(t) } else {
            #if os(iOS)
            Button { if !old, keep() { edit(n) } } label: { words(n, t).padding(.vertical, 12).frame(minHeight: 44).contentShape(Rectangle()) }
                .buttonStyle(CraftPressStyle(scale: 1)).accessibilityHint(old ? "" : L10n.s("Modifica il testo"))
                .contextMenu {
                    if !old { Section("Sposta in") { moves(n) } }
                    Section {
                        Button(old ? "Rimetti fra quelle da riordinare" : "Segna riordinata") { old ? reopen(n) : sort(n) }
                        Button("Elimina", role: .destructive) { remove(n) }
                    }
                }
                .rowSwipe(delete: { remove(n) }, other: { old ? reopen(n) : sort(n) }, otherLabel: old ? "Da riordinare" : "Riordinata", otherIcon: old ? "back" : "tick")
            #else
            VStack(alignment: .leading, spacing: 6) {
                words(n, t)
                HStack(spacing: 18) {
                    if old { link("Rimetti fra quelle da riordinare", t) { reopen(n) } }
                    else {
                        link("Segna riordinata", t) { sort(n) }
                        link("Modifica", t) { if keep() { edit(n) } }
                        Menu { moves(n) } label: {
                            HStack(spacing: 5) { Text("Sposta in"); CraftIcon(name: "down", size: 12) }.todayFont(14, .semibold).foregroundStyle(t.ink).frame(minHeight: DictationButton.side).contentShape(Rectangle())
                        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    }
                    Spacer(minLength: 0)
                    Button { remove(n) } label: { CraftIcon(name: "trash", size: 16).foregroundStyle(t.sub).frame(width: DictationButton.side, height: DictationButton.side).contentShape(Rectangle()) }
                        .buttonStyle(CraftPressStyle()).help("Elimina").accessibilityLabel("Elimina, \(String(n["text"].str.prefix(40)))")
                }
            }.padding(.vertical, 12)
            #endif
        }
    }
    private func words(_ n: J, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: n["text"].str).todayFont(16).foregroundStyle(t.ink).fixedSize(horizontal: false, vertical: true)
                #if os(macOS)
                .textSelection(.enabled)
                #endif
            Text(verbatim: [L10n.s(QuickNote.areaTitle(n["area"].string)), "\(Fmt.date(n["at"].str)), \(Fmt.time(n["at"].str))"].joined(separator: " · ")).todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            ForEach(n["refs"].array, id: \.self) { r in
                HStack(alignment: .firstTextBaseline, spacing: 6) { CraftIcon(name: "tick", size: 13); Text(verbatim: r.str).fixedSize(horizontal: false, vertical: true) }.todayFont(14).foregroundStyle(t.accent(QuickNote.craft(n["area"].string)))
            }
        }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func moves(_ n: J) -> some View {
        ForEach(QuickNoteField.choices(core).filter { $0.0 != n["area"].string }, id: \.1) { c in Button(L10n.s(c.1)) { move(n, c.0) } }
    }
    private func editor(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Nota veloce", text: $draft, axis: .vertical).accessibilityLabel("Nota veloce").textFieldStyle(.plain).todayFont(16).lineLimit(1...8).padding(10)
                .background(t.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 12)).focused($typing).onAppear { typing = true }
            HStack(spacing: 16) {
                link("Salva", t) { _ = keep() }.disabled(blank).opacity(blank ? 0.4 : 1)
                link("Annulla", t) { editing = nil }
            }
        }.padding(.vertical, 12)
    }
    private func link(_ title: String, _ t: CraftTheme, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Text(L10n.s(title)).todayFont(14, .semibold).foregroundStyle(t.ink).frame(minHeight: DictationButton.side).contentShape(Rectangle()) }.buttonStyle(CraftPressStyle(scale: 1))
    }

    // MARK: Azioni, tutte annullabili

    private var blank: Bool { draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private func edit(_ n: J) { draft = n["text"].str; editing = n["id"].str }
    /// Ciò che si stava correggendo si salva prima di passare ad altro. Falso se non è riuscito: il motivo è già a schermo. Un testo svuotato torna com'era.
    private func keep() -> Bool {
        guard let id = editing else { return true }
        let was = notes(old ? "done" : "open").first { $0["id"].str == id }?["text"].str, text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let was, !text.isEmpty, text != was else { editing = nil; return true }
        UndoCenter.shared.close(core)
        guard core.perform("notes.update", ["id": id, "text": text]) != nil else { return false }
        editing = nil
        offer("Nota modificata") { [core] in core.perform("notes.update", ["id": id, "text": was]) }
        return true
    }
    private func remove(_ n: J) { UndoCenter.shared.remove(core, "notes.delete", ["id": n["id"].str], name: L10n.s("Nota")) }
    private func sort(_ n: J) {
        let id = n["id"].str
        UndoCenter.shared.close(core)
        guard core.perform("notes.sort", ["id": id]) != nil else { return }
        offer("Nota riordinata") { [core] in core.perform("notes.reopen", ["id": id]) }
    }
    private func reopen(_ n: J) {
        let id = n["id"].str, refs = n["refs"].array.map(\.str)
        UndoCenter.shared.close(core)
        guard core.perform("notes.reopen", ["id": id]) != nil else { return }
        offer("Nota rimessa fra quelle da riordinare") { [core] in core.perform("notes.sort", ["id": id, "refs": refs]) }
    }
    /// Entrando o uscendo da Salute la nota cambia tabella e prende un id nuovo: per tornare indietro serve quello.
    private func move(_ n: J, _ to: String?) {
        let from = n["area"].string
        UndoCenter.shared.close(core)
        guard let moved = core.perform("notes.update", ["id": n["id"].str, "area": to as Any? ?? NSNull()]) else { return }
        let id = moved["id"].str
        offer(String(localized: "Nota spostata in «\(L10n.s(QuickNote.areaTitle(to)))»")) { [core] in core.perform("notes.update", ["id": id, "area": from as Any? ?? NSNull()]) }
    }
    private func offer(_ said: String, _ back: @escaping () -> Void) {
        UndoCenter.shared.offer(core, name: L10n.s("Nota"), said: L10n.s(said), restore: back)
        AccessibilityNotification.Announcement(L10n.s(said)).post()
    }
}
