#if os(macOS) || !WC_STORE
import SwiftUI

// Salute, una pagina sola: misure, agenda, note, documenti. Valori e date, nessun giudizio.
// Nella pagina i widget (MacHealthTiles.swift); gli elenchi completi, qui sotto, si aprono in un foglio; per scrivere ci sono i moduli
// di MacHealthSheets.swift e MacHealthEdit.swift.

/// I punti della pagina a cui portano i collegamenti alle viste di prima. `HealthSpot.shared.ask(.notes)` funziona anche a pagina già aperta.
@MainActor
final class HealthSpot: ObservableObject {
    enum Place: String { case measures, labs, agenda, notes, documents, consents }
    static let shared = HealthSpot()
    @Published var place: Place?
    /// Ciò che si aggiunge da fuori della pagina: sul telefono il pulsante fisso in basso.
    @Published var adding: HealthSheet?
    /// La voce da aprire nell'elenco chiesto da fuori: per esempio un esame, da Oggi.
    var item: String?
    func ask(_ p: Place) { place = p }
    /// La vista tolta che chiede la pagina: il chiamante passa da qui e poi mostra Salute.
    func ask(for v: MacView) {
        switch v {
        case .healthMeasures: place = .measures
        case .healthAppointments, .healthDeadlines: place = .agenda
        case .healthJournal: place = .notes
        case .healthDocuments: place = .documents
        case .healthConsents, .healthAccess: place = .consents
        default: break
        }
    }
}

/// Gli elenchi completi. `search` sono i documenti con la ricerca già aperta.
enum HealthList: String { case everything, measures, labs, agenda, notes, documents, search, medicines, about, composition }

/// I fogli della pagina. Id 0 = voce nuova.
enum HealthSheet: Identifiable {
    case all(HealthList)
    /// Un valore da correggere, oppure valori nuovi per un esame già scritto.
    case lab(Int, String?), labExport
    /// Un farmaco o un integratore, una voce di «Su di te», una rilevazione di composizione corporea.
    case medicine(Int), about(Int), reading(Int)
    /// I giorni e gli orari segnati «Preso». Id 0 = la prima voce.
    case doses(Int)
    /// Tanti documenti insieme.
    case bulk
    case measure(String, Int, night: String?), visit(Int), visitOn(String), deadline(Int), note(Int), document(Int, HealthFilePick?, visit: Int?), shares(Int), revoke(Int)
    var id: String {
        switch self {
        case .all(let l): return "t\(l.rawValue)"
        case .lab(let i, let s): return "e\(i)\(s ?? "")"; case .labExport: return "x"; case .bulk: return "b"
        case .medicine(let i): return "c\(i)"; case .about(let i): return "u\(i)"; case .reading(let i): return "k\(i)"; case .doses(let i): return "h\(i)"
        case .measure(let k, let i, let n): return "m\(k)\(i)\(n ?? "")"
        case .visit(let i): return "v\(i)"; case .visitOn(let d): return "v\(d)"; case .deadline(let i): return "d\(i)"; case .note(let i): return "n\(i)"
        case .document(let i, let f, _): return "f\(i)\(f?.chosen?.path ?? "")"
        case .shares(let i): return "s\(i)"; case .revoke(let i): return "r\(i)"
        }
    }
    /// Il riquadro in cui si apre. La revoca resta una finestra: non si può annullare.
    var home: String? {
        switch self {
        case .all(.everything), .all(.measures), .measure: return "misure"
        case .all(.labs), .lab, .labExport: return "esami"
        case .all(.agenda), .visit, .visitOn, .deadline: return "agenda"
        case .all(.notes), .note: return "note"
        case .all(.medicines), .medicine: return "farmaci"
        case .doses: return "prendere"
        case .all(.about), .about: return "dite"
        case .all(.composition), .reading: return "composizione"
        case .all, .document, .shares, .bulk: return "documenti"
        case .revoke: return nil
        }
    }
}

struct MacHealthPage: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @ObservedObject private var spot = HealthSpot.shared
    @State private var sheet: HealthSheet?
    /// La voce aperta nell'elenco completo: una misura («pressure»), una visita («v1») o una scadenza («d1»).
    @State private var open: String?
    @State private var choosing = false
    @State private var over = false
    /// I riquadri nuovi che c'erano prima di aprire il foglio: il primo farmaco fa comparire il suo, e il foglio aperto non deve saltarci dentro.
    @State private var stood: Set<String> = []
    private var home: String? { sheet?.home.flatMap { HealthRecords.names[$0] == nil || stood.contains($0) ? $0 : nil } }

    static let widgets = [DeskWidget("misure", .tall, .large), DeskWidget("agenda", .tall, .large), DeskWidget("note", .small), DeskWidget("documenti", .small, .wide), DeskWidget("esami", .small, .wide, start: .wide)]
    static let names = ["misure": "Ultime misure", "agenda": "In agenda", "note": "Note", "documenti": "Documenti", "esami": "Esami del sangue"].merging(HealthRecords.names) { a, _ in a }
    private var broken: Bool { ["health.measurements.list", "health.appointments.list", "health.deadlines.list", "health.journal.list", "health.documents.list", "labs.series", "health.medicines.list", "health.about.list", "health.composition.list"].contains { core.get($0).isNull } }

    var body: some View {
        let unread = broken
        ScrollViewReader { proxy in
            DeskBoardPage(area: .health, title: "Salute", place: .health, widgets: unread ? [] : HealthRecords.page(core), name: { L10n.s(Self.names[$0] ?? $0) }, lead: lead(unread), summon: home, foot: AnyView(AreaHelp(page: .health)), trail: { Group { trail }.deskPart(.head) }) { id, cell in
                Group { switch id {
                case "misure": HealthMeasuresTile(cell: cell, list: list, ask: present)
                case "agenda": HealthAgendaTile(cell: cell, list: list, add: { choosing = true }, on: { present(.visitOn($0)) })
                case "note": HealthNotesTile(cell: cell, list: list, ask: present)
                case "esami": HealthLabsTile(cell: cell, list: list, ask: present)
                case "prendere": HealthDosesTile(cell: cell, ask: present)
                case "farmaci": HealthMedicinesTile(cell: cell, list: list, ask: present)
                case "dite": HealthAboutTile(cell: cell, list: list, ask: present)
                case "composizione": HealthCompositionTile(cell: cell, list: list, ask: present)
                default: HealthDocumentsTile(cell: cell, list: list, ask: present)
                } }
                .deskUnfold(item: Binding(get: { home == id ? sheet : nil }, set: { sheet = $0 }), title: sheet?.id == "teverything" ? "Tutti i miei dati" : Self.names[id] ?? id) { HealthForm(sheet: $0, room: 0, open: $open, go: { sheet = $0 }) }.deskSnug()
            }
            // Chiesto da «Oggi» prima che la pagina ci fosse: un giro dopo, quando i riquadri ci sono.
            .onAppear { take(); go(proxy); DispatchQueue.main.async { if let s = spot.adding { if let i = spot.item { open = i; spot.item = nil }; spot.adding = nil; present(s) } } }
            .onChange(of: nav.pending) { _, _ in take() }
            .onChange(of: spot.place) { _, _ in go(proxy) }
            .onChange(of: spot.adding?.id) { _, _ in if let s = spot.adding { if let i = spot.item { open = i; spot.item = nil }; spot.adding = nil; present(s) } }
        }
        .modifier(HealthForms(sheet: $sheet, open: $open, over: $over, inTiles: home != nil))
        .onChange(of: "\(core.revision)\(sheet == nil)", initial: true) { _, _ in if sheet == nil { stood = Set(HealthRecords.now(core).map(\.id)) } }
        .confirmationDialog("Che cosa vuoi aggiungere?", isPresented: $choosing) {
            Button("Una visita") { present(.visit(0)) }
            Button("Una scadenza") { present(.deadline(0)) }
            Button("Annulla", role: .cancel) {}
        }
        // Anche ciò che si cancella, si annulla o si segna fatto cambia gli avvisi.
        .onChange(of: core.revision, initial: true) { _, _ in MacHealthAlerts.changed(core) }
    }

    /// Sopra i widget: i dati illeggibili o gli accessi ancora attivi. Questi non sono un widget perché non si devono poter nascondere.
    private func lead(_ unread: Bool) -> AnyView? {
        if unread { return AnyView(MacCard(area: .health) { DeskEmpty(text: "Non riesco a leggere i dati di Salute.", action: (title: "Riprova", run: { core.refresh() })) }) }
        guard !HealthConsentsCard.active(core).isEmpty else { return nil }
        return AnyView(HealthConsentsCard(ask: { sheet = $0 }).id(HealthSpot.Place.consents))
    }

    #if os(iOS)
    /// «Aggiungi» sta in basso, sotto il pollice. Qui un menu solo, con gli stessi nomi del Mac e ciò che ha solo il telefono.
    private var trail: some View {
        Menu {
            lists
            Section {
                if HealthKitBridge.available { Button("Leggi le misure da Apple Salute") { nav.router?.open("s6", area: .health) } }
                Button("Registro delle uscite") { nav.router?.open("s8r", area: .health) }
            }
        } label: { Label("Tutti i miei dati", systemImage: "list.bullet") }.accessibilityLabel("Tutti i miei dati")
    }
    #else
    @ViewBuilder private var trail: some View { Button("Tutti i miei dati") { list(.everything) }; add }
    #endif
    @ViewBuilder private var lists: some View {
        Button("Tutti i miei dati") { list(.everything) }
        Button("Tutte le misure") { list(.measures) }
        Button("Tutti gli esami del sangue") { list(.labs) }
        Button("Tutta l’agenda") { list(.agenda) }
        Button("Tutte le note") { list(.notes) }
        Button("Tutti i documenti") { list(.documents) }
        Button("Farmaci e integratori") { list(.medicines) }
        Button("Su di te") { list(.about) }
        Button("Composizione corporea") { list(.composition) }
    }
    private var add: some View {
        Menu {
            Button("Una misura") { present(.measure("", 0, night: nil)) }
            Button("Valori di un esame") { present(.lab(0, nil)) }
            Button("Una visita") { present(.visit(0)) }
            Button("Una scadenza") { present(.deadline(0)) }
            Button("Una nota") { present(.note(0)) }
            Button("Un documento") { present(.document(0, nil, visit: nil)) }
            Button("Un farmaco o un integratore") { present(.medicine(0)) }
            Button("Una voce su di te") { present(.about(0)) }
            Button("Una composizione corporea") { present(.reading(0)) }
#if os(macOS)
            Button("Tanti documenti insieme") { present(.bulk) }
#endif
            // Restano raggiungibili anche con i widget nascosti.
            Section("Elenchi completi") { lists }
        } label: { Label("Aggiungi", systemImage: "plus") }
    }
    private func list(_ l: HealthList, _ item: String? = nil) { DeskUnfold.shared.leave { open = item; sheet = .all(l) } }
    /// Un riquadro già aperto si chiude prima; con modifiche non salvate decide la persona.
    private func present(_ s: HealthSheet) { DeskUnfold.shared.leave { sheet = s } }

    // MARK: Richieste da Oggi, da «Registra» e da ⌘K

    private func take() {
        let mine = nav.take { g in switch g { case .measure, .visit, .appointment, .deadline: return true; default: return false } }
        switch mine {
        case .measure: present(.measure("", 0, night: nil))
        case .visit: choosing = true   // «Una visita o una scadenza»: sceglie la persona
        case .appointment(let id): list(.agenda, "v\(id)")
        case .deadline(let id): list(.agenda, "d\(id)")
        default: break
        }
    }
    /// Si arriva al widget; se è nascosto, al suo elenco completo.
    private func go(_ proxy: ScrollViewProxy) {
        guard let p = spot.place else { return }
        spot.place = nil
        let to: (id: String, list: HealthList)
        switch p {
        case .measures: to = ("misure", .measures)
        case .labs: to = ("esami", .labs)
        case .agenda: to = ("agenda", .agenda)
        case .notes: to = ("note", .notes)
        case .documents: to = ("documenti", .documents)
        case .consents: scroll(p, proxy); return
        }
        if DeskBoards.shared.layout(CraftArea.health.rawValue, Self.widgets).hidden.contains(to.id) { list(to.list) } else { scroll("widget-\(to.id)", proxy) }
    }
    /// Un giro dopo: la voce da mostrare deve prima esserci.
    private func scroll<ID: Hashable>(_ id: ID, _ proxy: ScrollViewProxy) {
        Task { try? await Task.sleep(nanoseconds: 120_000_000); withAnimation(CraftMotion.animation(.content)) { proxy.scrollTo(id, anchor: .top) } }
    }
}

// MARK: - Fogli e file trascinati

/// Ciò che serve sia alla pagina sia a un elenco completo: aprire i fogli e ricevere i file trascinati.
struct HealthForms: ViewModifier {
    @Binding var sheet: HealthSheet?
    @Binding var open: String?
    @Binding var over: Bool
    /// Nella pagina i moduli si aprono nei loro riquadri: qui resta solo ciò che non ne ha uno.
    var inTiles = false
    /// Più file trascinati insieme: un modulo dopo l'altro.
    @State private var queue: [HealthFilePick] = []
    @State private var refused = false
    @State private var many = false
    @EnvironmentObject private var core: CoreStore
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .overlay { if over { HealthDropHint() } }
            .animation(CraftMotion.animation(.fade), value: over)
            .onDrop(of: HealthDrop.types, isTargeted: $over) { items in
                // Più file insieme, o uno ZIP, vanno nella schermata per tanti documenti: un elenco solo, non un modulo dopo l'altro.
                many = items.count > 1
                return HealthDrop.read(items, each: dropped)
            }
            .deskUnfold(item: Binding(get: { inTiles && sheet?.home != nil ? nil : sheet }, set: { sheet = $0 }), title: "Salute") { HealthForm(sheet: $0, room: height, open: $open, go: { sheet = $0 }) }
            .onChange(of: sheet?.id) { _, now in if now == nil { next() } }
            .alert("Si può aggiungere un PDF o un’immagine.", isPresented: $refused) { Button("OK") {} }
    }
    private func dropped(_ url: URL, _ temporary: Bool) {
        if many || url.pathExtension.lowercased() == "zip" {
#if os(macOS)
            DocQueue.shared.take([url], area: .health, core: core, temporary: temporary); if sheet?.id != "b" { sheet = .bulk }
#endif
            return
        }
        var f = HealthFilePick(); f.choose(url, temporary: temporary)
        guard f.chosen != nil else { refused = true; return }
        if sheet == nil { sheet = .document(0, f, visit: nil) } else { queue.append(f) }
    }
    private func next() { if !queue.isEmpty { sheet = .document(0, queue.removeFirst(), visit: nil) } }
}

struct HealthForm: View {
    let sheet: HealthSheet
    /// L'altezza della finestra: un elenco completo ne usa quasi tutta.
    let room: CGFloat
    @Binding var open: String?
    let go: (HealthSheet?) -> Void
    var body: some View {
        let close = { go(nil) }
        switch sheet {
        case .all(let l): HealthListSheet(list: l, height: min(1000, max(560, room - 60)), open: $open, close: close, to: { l, item in DeskUnfold.shared.leave { open = item; go(.all(l)) } })
        case .lab(let id, let s): LabForm(id: id, series: s, close: close)
        case .labExport: LabExportForm(close: close)
        case .medicine(let id): MedicineForm(id: id, close: close)
        case .doses(let id): DoseHistory(id: id, close: close)
        case .about(let id): AboutForm(id: id, close: close)
        case .reading(let id): ReadingForm(id: id, close: close)
        case .bulk:
#if os(macOS)
            MacDocsBulk(area: .health, close: close).frame(height: min(1000, max(700, room - 60))).deskSheet(width: 1400)
#else
            EmptyView() // Tanti documenti insieme si importano sul computer: qui nessun comando ci arriva.
#endif
        case .measure(let k, let id, let night): MeasureForm(id: id, kind: k, night: night, close: close)
        case .visit(let id): AppointmentForm(id: id, close: close)
        case .visitOn(let day): AppointmentForm(id: 0, day: day, close: close)
        case .deadline(let id): DeadlineForm(id: id, close: close)
        case .note(let id): NoteForm(id: id, close: close)
        case .document(let id, let file, let visit): DocumentForm(id: id, dropped: file, visit: visit, close: close)
        case .revoke(let id): RevokeConsent(id: id, close: close)
        case .shares(let id):
            VStack(spacing: 0) {
                MacDocumentPanel(id: id, edit: { go(.document(id, nil, visit: nil)) })
                HStack { Spacer(); Button("Chiudi", action: close).deskCancel() }.padding(16)
            }.deskSheet(width: 520, height: 640)
        }
    }
}

/// Un elenco completo. I moduli si aprono sopra di lui e, chiusi, si torna qui.
struct HealthListSheet: View {
    let list: HealthList
    let height: CGFloat
    @Binding var open: String?
    let close: () -> Void
    let to: HealthOpenList
    @ObservedObject private var undo = UndoCenter.shared
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.deskPanelToken) private var token
    @State private var form: HealthSheet?
    @State private var over = false

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                if token == nil { ScrollView { card.padding(20) } } else { card }
                if token == nil || undo.item != nil { HStack(spacing: 14) {
                    // La barra della finestra resta sotto il foglio: ciò che si elimina qui si rimette da qui.
                    if let i = undo.item {
                        Text(verbatim: i.said).deskType(.body).lineLimit(1)
                        Button("undo.action") { undo.undo(core) }.buttonStyle(.deskLink)
                    }
                    Spacer(minLength: 12)
                    if token == nil { Button("Chiudi", action: close).deskCancel() }
                }.padding(.horizontal, token == nil ? 20 : 0).padding(.top, 14).padding(.bottom, token == nil ? 14 : 0) }
            }
            .onAppear { show(proxy) }
            .onChange(of: open) { _, _ in if list == .measures || list == .labs { show(proxy) } }
        }
        .foregroundStyle(CraftTheme(dark: scheme == .dark).ink).environment(\.deskArea, .health).deskSheet(width: 860, height: height)
        .modifier(HealthForms(sheet: $form, open: .constant(nil), over: $over))
    }
    @ViewBuilder private var card: some View {
        switch list {
        case .everything: HealthAllCard(ask: { form = $0 }, list: to)
        case .labs: HealthLabsCard(open: $open, ask: { form = $0 })
        case .measures: HealthMeasuresCard(open: $open, ask: { form = $0 })
        case .agenda: HealthAgendaCard(open: $open, ask: { form = $0 })
        case .notes: HealthNotesCard(ask: { form = $0 })
        case .medicines: HealthMedicinesCard(ask: { form = $0 })
        case .about: HealthAboutCard(ask: { form = $0 })
        case .composition: HealthCompositionCard(ask: { form = $0 })
        case .documents, .search: HealthDocumentsCard(over: over, search: list == .search, ask: { form = $0 })
        }
    }
    /// Porta alla voce aperta, un giro dopo: prima deve esserci.
    private func show(_ proxy: ScrollViewProxy) {
        guard let open else { return }
        Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            withAnimation(CraftMotion.animation(.content)) { if list == .measures { proxy.scrollTo("valori-\(open)", anchor: DeskTouch.least > 0 ? .top : nil) } else if list == .labs { proxy.scrollTo("esame-\(open)", anchor: .top) } else { proxy.scrollTo(open, anchor: .center) } }
        }
    }
}

struct HealthDropHint: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        RoundedRectangle(cornerRadius: 22).strokeBorder(t.accent(.health), lineWidth: 2)
            .overlay(alignment: .bottom) {
                Text("Rilascia per aggiungerlo ai documenti").deskType(.body, .semibold).foregroundStyle(t.onAction)
                    .padding(.horizontal, 18).padding(.vertical, 11).background(t.action, in: Capsule()).padding(.bottom, 28)
            }
            .padding(10).allowsHitTesting(false).accessibilityHidden(true)
    }
}

// MARK: - Pezzi comuni degli elenchi

/// Scheda con un titolo che VoiceOver riconosce e un comando a destra.
struct HealthPanel<Trail: View, Content: View>: View {
    let title: String
    @ViewBuilder let trail: Trail
    @ViewBuilder let content: Content
    @Environment(\.deskPanelToken) private var token
    var body: some View {
        MacCard(area: .health) {
            if DeskTouch.least > 0 {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) { name; Spacer(minLength: 8); shut }.frame(minHeight: 30)
                    LibFlow(spacing: 14) { trail.buttonStyle(.deskLink) }
                }
            } else {
                HStack(spacing: 12) { name; Spacer(minLength: 8); trail.buttonStyle(.deskLink); shut }.frame(minHeight: 30)
            }
            VStack(alignment: .leading, spacing: 0) { content }
        }
    }
    private var name: some View { Text(L10n.s(title)).deskType(.head, .semibold).tracking(-0.3).accessibilityAddTraits(.isHeader) }
    // Dentro un riquadro si chiude da qui: in fondo a un elenco lungo non si vedrebbe.
    @ViewBuilder private var shut: some View { if let token { Button("Chiudi") { DeskUnfold.shared.back(token) } } }
}

/// Riga di un elenco: a sinistra quando o che cosa, poi titolo e dettaglio come li ha scritti la persona, a destra i comandi.
struct HealthLine<Lead: View, Trail: View>: View {
    let title: String
    var detail = ""
    var first = false
    var lines = 2
    /// Sul telefono: un'icona resta di lato; una data va sopra il titolo.
    var side = false
    @ViewBuilder let lead: Lead
    @ViewBuilder let trail: Trail
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 0) {
            if !first { HealthRule() }
            if DeskTouch.least > 0 { stacked(t) } else {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    lead
                    words(t).frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 14) { trail }.buttonStyle(.deskLink)
                }.padding(.vertical, 11)
            }
        }.accessibilityElement(children: .contain)
    }
    private func words(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: title).deskType(.body, .semibold).deskLines(lines).help(title)
            if !detail.isEmpty { Text(verbatim: detail).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
        }
    }
    /// Su una colonna: i comandi accanto se ci stanno, altrimenti sotto.
    private func stacked(_ t: CraftTheme) -> some View {
        let text = HStack(alignment: .firstTextBaseline, spacing: 12) {
            if side { lead; words(t) } else { VStack(alignment: .leading, spacing: 2) { lead; words(t) } }
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { text.frame(minWidth: 0, idealWidth: 150, maxWidth: .infinity, alignment: .leading); HStack(spacing: 14) { trail }.fixedSize() }
            VStack(alignment: .leading, spacing: 0) { text.frame(maxWidth: .infinity, alignment: .leading); LibFlow(spacing: 14) { trail } }
        }.buttonStyle(.deskLink).padding(.vertical, 8)
    }
}
struct HealthRule: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View { Rectangle().fill(CraftTheme(dark: scheme == .dark).rule).frame(height: 1).accessibilityHidden(true) }
}

/// «…» di una riga, con il nome della voce per chi ascolta.
struct HealthMore<Items: View>: View {
    let name: String
    @ViewBuilder let items: Items
    var body: some View {
        // Qui non va `CraftIcon`, che si nasconde a VoiceOver: se nell'etichetta non resta altro, sparisce il menu intero, anche con un nome all'esterno.
        Menu { items } label: {
            Image("icon-dots").resizable().renderingMode(.template).scaledToFit().frame(width: 18, height: 18).accessibilityLabel(Text("Altro, \(name)"))
                .frame(width: max(30, DeskTouch.least), height: max(30, DeskTouch.least)).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.deskIcon).menuIndicator(.hidden).fixedSize()
    }
}

/// Fine di un elenco lungo: ne mostra altri, a blocchi.
struct HealthMoreRows: View {
    let left: Int
    let run: () -> Void
    var body: some View { if left > 0 { Button("Mostra ancora (\(left))", action: run).buttonStyle(.deskLink).padding(.top, 8) } }
}

/// Giorni a parole, corti: «Oggi», «Domani», «12 gen», «12 mar 2027».
enum HealthDays {
    static func short(_ iso: String, today: String) -> String {
        switch MacFmt.daysBetween(String(today.prefix(10)), String(iso.prefix(10))) {
        case 0: return L10n.s("Oggi"); case 1: return L10n.s("Domani"); case -1: return L10n.s("Ieri")
        default: return year(iso, today: today).isEmpty ? HealthFmt.shortDM(iso) : HealthFmt.short(iso)
        }
    }
    /// Dentro una frase: «oggi», «domani», «12 gen». Solo le parole vanno in minuscolo: in inglese i mesi no.
    static func inText(_ iso: String, today: String) -> String {
        abs(MacFmt.daysBetween(String(today.prefix(10)), String(iso.prefix(10)))) < 2 ? short(iso, today: today).lowercased() : short(iso, today: today)
    }
    /// L'anno, solo quando serve a capire la data.
    static func year(_ iso: String, today: String) -> String { iso.prefix(4) == today.prefix(4) || near(iso, today) ? "" : String(iso.prefix(4)) }
    /// «12 gen» a dicembre si capisce da sé; oltre qualche mese serve l'anno.
    private static func near(_ iso: String, _ today: String) -> Bool { abs(MacFmt.daysBetween(String(today.prefix(10)), String(iso.prefix(10)))) < 60 }
    /// «Oggi, 08:10», «3 dicembre, 19:40», «3 dicembre 2025, 19:40». Senza ora se non c'è.
    static func stamp(_ iso: String, today: String) -> String {
        let n = MacFmt.daysBetween(String(today.prefix(10)), String(iso.prefix(10)))
        let day = n == 0 ? L10n.s("Oggi") : n == -1 ? L10n.s("Ieri") : iso.prefix(4) == today.prefix(4) ? HealthFmt.dayMonth(iso) : HealthFmt.long(iso)
        let time = MacFmt.time(iso)
        return time.isEmpty ? day : "\(day), \(time)"
    }
}

// MARK: - Misure

/// Un valore registrato, da qualunque tabella venga.
struct HealthReading: Identifiable {
    let id: Int, at: String, value: Double, second: Double?, unit: String, source: String, note: String
    /// Minuti dormiti, solo per il sonno.
    let night: Int?
    init(_ j: J, _ k: MacMeasureKind) {
        if k.from == .sleep {
            let m = j["minutes"].int ?? 0; night = m
            at = j["date"].str; id = Int(at.filter(\.isNumber)) ?? 0; value = Double(m) / 60; second = nil; unit = "h"; note = ""; source = j["source"].str
        } else {
            id = j["id"].int ?? 0; at = j[k.from == .body ? "date" : "at"].str; value = j["value"].double ?? 0; second = j["value2"].double
            unit = j["unit"].str; source = j["source"].str; note = j["note"].str; night = nil
        }
    }
    /// Come si legge. Calcolato solo per le righe a schermo: con mille valori i formati costano.
    var text: String { night.map(MacMeasureKind.night) ?? MacFmt.number(value, 2) + (second.map { "/" + MacFmt.number($0, 2) } ?? "") }
    var full: String { night != nil ? text : "\(text) \(unit)" }
}
/// Un tipo con i suoi valori, dal più recente.
struct HealthSeries: Identifiable {
    let kind: MacMeasureKind, rows: [HealthReading]
    var id: String { kind.id }
    /// Quando è stato preso l'ultimo valore: l'ora solo se è di oggi.
    func when(_ today: String) -> String { let at = rows[0].at; return HealthDays.stamp(at.prefix(10) == today.prefix(10) ? at : String(at.prefix(10)), today: today) }
    func spoken(_ today: String) -> String { "\(L10n.s(kind.label)), \(rows[0].full), \(when(today))" }

    @MainActor static func all(_ core: CoreStore) -> [HealthSeries] {
        // Peso escluso: sta in Nutrizione. Sonno escluso: le notti, vecchie e nuove, le dà `sleep.list` senza doppioni.
        let health = Dictionary(grouping: core.get("health.measurements.list").array) { $0["kind"].str }
        let body = Dictionary(grouping: core.get("training.body.list").array) { $0["kind"].str }
        let nights = core.get("sleep.list", ["limit": 1000]).array
        let other = body.keys.filter { k in k != "weight" && !MacMeasureKind.all.contains { $0.id == k } }.sorted().map(MacMeasureKind.of)
        return (MacMeasureKind.all + other).compactMap { k in
            let rows = k.from == .sleep ? nights : (k.from == .body ? body : health)[k.id] ?? []
            return rows.isEmpty ? nil : HealthSeries(kind: k, rows: rows.map { HealthReading($0, k) })
        }
    }
    /// Gli ultimi `limit` valori in ordine di data, nell'unità del più recente: le altre unità interrompono la linea.
    func points(_ limit: Int) -> [DeskChartPoint] {
        var out: [DeskChartPoint] = [], run = 0
        for r in rows.prefix(limit).reversed() {
            guard r.unit == rows[0].unit, let d = HealthFmt.date(r.at) else { run += 1; continue }
            out.append(DeskChartPoint(id: out.count, date: d, value: r.value, second: r.second, run: run, secondRun: run))
        }
        return out
    }
}

struct HealthMeasuresCard: View {
    @Binding var open: String?
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var width: CGFloat = 1000
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let all = HealthSeries.all(core)
        HealthPanel(title: "Ultime misure") { Button("Registra") { ask(.measure(open ?? "", 0, night: nil)) }.accessibilityLabel("Registra una misura") } content: {
            if all.isEmpty { DeskEmpty(text: "Qui trovi le misure che registri, ognuna con la sua data.") } else {
                VStack(alignment: .leading, spacing: 12) {
                    // Righe pari: sette misure stanno in quattro e tre, non in sei e una.
                    let least = DeskTouch.least > 0 && type.isAccessibilitySize ? 1 : 2, fit = min(all.count, max(least, least == 1 ? 1 : Int(width / 176))), lines = (all.count + fit - 1) / fit, per = (all.count + lines - 1) / lines
                    let rows = stride(from: 0, to: all.count, by: per).map { Array(all[$0..<min($0 + per, all.count)]) }
                    VStack(spacing: 14) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                            if i > 0 { HealthRule() }
                            HStack(alignment: .top, spacing: 0) {
                                ForEach(Array(row.enumerated()), id: \.element.id) { j, s in
                                    cell(s, t).frame(maxHeight: .infinity, alignment: .top).padding(.leading, j == 0 ? 0 : 8).padding(.trailing, 8)
                                        .overlay(alignment: .leading) { if j > 0 { Rectangle().fill(t.rule).frame(width: 1).accessibilityHidden(true) } }
                                }
                                ForEach(row.count..<per, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                            }.fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                    if let s = all.first(where: { $0.id == open }) {
                        HealthRule()
                        HealthValues(series: s, close: { open = nil }, ask: ask).id("valori-\(s.id)").transition(.opacity)
                    }
                }
            }
        }
        .animation(CraftMotion.animation(.content), value: open)
        .accessibilityElement(children: .contain).accessibilityLabel("Misure")
    }

    private func cell(_ s: HealthSeries, _ t: CraftTheme) -> some View {
        let last = s.rows[0], on = open == s.id, when = s.when(core.today)
        return Button { open = on ? nil : s.id } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.s(s.kind.label)).deskType(.note).foregroundStyle(t.sub).lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(verbatim: last.text).deskType(.big, .semibold).tracking(-0.6).monospacedDigit().minimumScaleFactor(0.7)
                    if s.kind.from != .sleep { Text(verbatim: last.unit).deskType(.note).foregroundStyle(t.sub) }
                }.lineLimit(1)
                Text(verbatim: when).deskType(.note).foregroundStyle(t.sub).lineLimit(1)
                if s.rows.count > 1 { HealthSpark(points: s.points(12), tint: t.accent(.health)).frame(height: 26).padding(.top, 4) }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(on ? t.accent(.health).opacity(t.dark ? 0.18 : 0.09) : .clear, in: RoundedRectangle(cornerRadius: 14)).contentShape(Rectangle())
        }
        .buttonStyle(CraftPressStyle(scale: 1))
        .accessibilityLabel(Text(verbatim: s.spoken(core.today))).accessibilityHint("Mostra i valori registrati").accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// La linea piccola sotto un valore: gli ultimi dodici, alla distanza vera fra le date. Un valore solo non fa una linea.
struct HealthSpark: View {
    let points: [DeskChartPoint]
    let tint: Color
    var body: some View {
        Canvas { ctx, size in
            guard points.count > 1, let a = points.first?.date, let b = points.last?.date, b > a else { return }
            let all = points.map(\.value) + points.compactMap(\.second), low = all.min() ?? 0, high = all.max() ?? 1, pad: CGFloat = 4
            func at(_ d: Date, _ v: Double) -> CGPoint {
                CGPoint(x: pad + (size.width - pad * 2) * d.timeIntervalSince(a) / b.timeIntervalSince(a),
                        y: high == low ? size.height / 2 : pad + (size.height - pad * 2) * (1 - (v - low) / (high - low)))
            }
            func line(_ value: (DeskChartPoint) -> Double?, _ strength: Double) {
                var p = Path(), run: Int?
                for x in points { guard let v = value(x) else { run = nil; continue }; if run == x.run { p.addLine(to: at(x.date, v)) } else { p.move(to: at(x.date, v)); run = x.run } }
                ctx.stroke(p, with: .color(tint.opacity(strength)), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                if let l = points.last, let v = value(l) { let c = at(l.date, v); ctx.fill(Path(ellipseIn: CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6)), with: .color(tint.opacity(strength))) }
            }
            line({ $0.second }, 0.5); line({ $0.value }, 1)
        }.accessibilityHidden(true)
    }
}

/// I valori di una misura: grafico, elenco, correggere, eliminare.
struct HealthValues: View {
    let series: HealthSeries
    let close: () -> Void
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var limit = 8
    /// Oltre questi il grafico non si legge più.
    private static let drawn = 120

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), k = series.kind, rows = series.rows
        let points = series.points(Self.drawn), used = rows.prefix(Self.drawn)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Text(L10n.s(k.label)).deskType(.head, .semibold).tracking(-0.3).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Registra") { ask(.measure(k.id, 0, night: nil)) }.accessibilityLabel(Text("Registra, \(L10n.s(k.label))"))
                Button("Chiudi", action: close).accessibilityLabel(Text("Chiudi, \(L10n.s(k.label))"))
            }.buttonStyle(.deskLink)
            if points.count > 1 {
                DeskChart(points: points, name: L10n.s(k.id == "pressure" ? "Massima" : k.label), unit: rows[0].unit, tint: t.accent(.health), digits: k.from == .sleep ? 1 : 2,
                          secondName: k.id == "pressure" ? L10n.s("Minima") : nil).frame(height: 160)
                if used.contains(where: { $0.unit != rows[0].unit }) { note("Nel grafico solo le misure in \(rows[0].unit).", t) }
                if rows.count > Self.drawn { note("Nel grafico le ultime \(Self.drawn) misure.", t) }
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.prefix(limit).enumerated()), id: \.element.id) { i, r in row(r, first: i == 0, t) }
            }
            HealthMoreRows(left: rows.count - limit) { limit += 50 }
        }.padding(.top, 2)
    }
    private func note(_ s: LocalizedStringKey, _ t: CraftTheme) -> some View { Text(s).deskType(.note).foregroundStyle(t.sub) }

    private func row(_ r: HealthReading, first: Bool, _ t: CraftTheme) -> some View {
        let when = HealthDays.stamp(r.at, today: core.today), name = "\(L10n.s(series.kind.label)), \(when)"
        // Una notte scritta prima in Salute si corregge (nasce la riga del Diario) ma non si cancella da qui: resta dov'era.
        let fixed = series.kind.from == .sleep && r.source == "health"
        let from = r.source == "apple_health" ? L10n.s("Da Apple Salute") : r.source == "phone" ? L10n.s("Dal telefono") : ""
        return HealthLine(title: r.full, detail: [r.note, from].filter { !$0.isEmpty }.joined(separator: " · "), first: first) {
            Text(verbatim: when).deskType(.body).foregroundStyle(t.sub).monospacedDigit().deskLead(190)
        } trail: {
            Button("Modifica") { ask(series.kind.from == .sleep ? .measure("sleep", 0, night: r.at) : .measure(series.id, r.id, night: nil)) }.accessibilityLabel(Text("Modifica, \(name)"))
            if !fixed { Button("Elimina", role: .destructive) { remove(r, name) }.accessibilityLabel(Text("Elimina, \(name)")) }
        }
    }
    private func remove(_ r: HealthReading, _ name: String) {
        switch series.kind.from {
        case .health: UndoCenter.shared.remove(core, "health.measurements.delete", ["id": r.id], name: name)
        case .body: UndoCenter.shared.remove(core, "training.body.delete", ["id": r.id], name: name)
        case .sleep:
            // Il cestino non comprende il sonno: «Annulla» riscrive la notte com'era, orari compresi.
            _ = SleepTimes.remove(core, r.at, name: name)
        }
    }
}

// MARK: - In agenda

/// Una visita o una scadenza, con ciò che serve a metterle in fila.
struct HealthAgendaItem: Identifiable {
    let visit: Bool, j: J, today: String
    var row: Int { j["id"].int ?? 0 }
    var id: String { "\(visit ? "v" : "d")\(row)" }
    var title: String { j["title"].str }
    var when: String { j[visit ? "starts_at" : "due"].str }
    var month: Bool { !visit && j["precision"].str == "month" }
    var closed: Bool { visit ? j["status"].str != "scheduled" : !j["done_at"].isNull }
    /// Con il solo mese la data è passata quando il mese è finito.
    var late: Bool { !closed && !when.isEmpty && (month ? when.prefix(7) < today.prefix(7) : when.prefix(10) < today.prefix(10)) }
    /// Senza data in fondo; con il solo mese, alla fine del mese.
    var order: String { when.isEmpty ? "9999" : month ? "\(when.prefix(7))-99" : when }

    @MainActor static func all(_ core: CoreStore) -> [HealthAgendaItem] {
        let today = core.today
        let visits = core.get("health.appointments.list").array.map { HealthAgendaItem(visit: true, j: $0, today: today) }
        return visits + core.get("health.deadlines.list").array.map { HealthAgendaItem(visit: false, j: $0, today: today) }
    }
    @MainActor static func open(_ core: CoreStore) -> [HealthAgendaItem] { all(core).filter { !$0.closed }.sorted { ($0.order, $0.id) < ($1.order, $1.id) } }
    /// Le prime `n` per il riquadro: ciò che è passato sta in cima ma prende al massimo metà dei posti, così le prossime si vedono sempre.
    static func brief(_ open: [HealthAgendaItem], _ n: Int) -> [HealthAgendaItem] {
        healthAgendaBrief(open, n, late: \.late)
    }
    /// Che cosa c'è da sapere, in una riga.
    @MainActor func detail(_ core: CoreStore) -> String {
        var out: [String] = []
        if visit {
            if closed { out.append(L10n.s(j["status"].str == "cancelled" ? "Annullata" : "Fatta")); if let r = j["cancel_reason"].string, !r.isEmpty { out.append(r) } }
            else if late { out.append(L10n.s("La data è passata, risulta ancora in programma")) }
            let docs = closed ? 0 : core.appointment(row)["prep"].array.filter { $0["kind"].str == "document" }.count
            if docs > 0 { out.append(docs == 1 ? L10n.s("1 documento da portare") : String(localized: "\(docs) documenti da portare")) }
            else if !j["place"].str.isEmpty { out.append(j["place"].str) }
        } else {
            if closed { out.append(String(localized: "Fatta il \(MacFmt.date(j["done_at"].str))")) }
            else if late { out.append(L10n.s("Scadenza superata")) }
            if let m = j["repeat_months"].int, m > 0 { out.append(m == 1 ? L10n.s("Si ripete ogni mese") : String(localized: "Si ripete ogni \(m) mesi")) }
        }
        return out.joined(separator: " · ")
    }
}

struct HealthAgendaCard: View {
    @Binding var open: String?
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var past = false
    @State private var limit = 8
    @State private var pastLimit = 8
    @State private var month = ""
    @State private var day: String?
    @State private var width: CGFloat = 0

    var body: some View {
        let all = HealthAgendaItem.all(core), beside = width > 720
        let shape = beside ? AnyLayout(HStackLayout(alignment: .top, spacing: 34)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
        shape {
            VStack(alignment: .leading, spacing: 12) {
                HealthMonth(items: all, month: Binding(get: { month.isEmpty ? String(core.today.prefix(7)) : month }, set: { month = $0 }), day: $day, row: DeskTouch.least > 0 ? 48 : 40)
                HealthMonthLegend()
            }.frame(width: beside ? 330 : nil).frame(maxWidth: beside ? nil : 460)
            VStack(alignment: .leading, spacing: 0) { entries(all); loose(all) }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // La voce chiesta da fuori: il mese va dov'è lei, e un giorno scelto non la nasconde.
        .onChange(of: open, initial: true) { _, now in
            guard let x = all.first(where: { $0.id == now }) else { return }
            if !x.when.isEmpty { month = String(x.when.prefix(7)) }
            if let d = day, !x.month, !x.when.isEmpty, x.when.prefix(10) != d { day = nil }
        }
    }
    /// Ciò che non ha un giorno: sotto le voci con la data, una volta sola e mai su un giorno inventato. Resta anche con un giorno scelto.
    @ViewBuilder private func loose(_ all: [HealthAgendaItem]) -> some View {
        group("Entro il mese", all.filter { $0.month && !$0.closed }.sorted { ($0.order, $0.id) < ($1.order, $1.id) })
        group("Da fissare", all.filter { $0.when.isEmpty && !$0.closed })
    }
    @ViewBuilder private func group(_ title: String, _ items: [HealthAgendaItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(L10n.s(title)).deskType(.body, .semibold).padding(.top, 18).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                list(items, limit: items.count)
            }.buttonStyle(.deskLink).animation(CraftMotion.animation(.content), value: open)
        }
    }
    @ViewBuilder private func entries(_ all: [HealthAgendaItem]) -> some View {
        if let day {
            let mine = HealthMonthDays.on(day, all)
            HealthPanel(title: "In agenda") {} content: {
                HealthDayHead(day: day) { withAnimation(CraftMotion.animation(.content)) { self.day = nil } }
                if mine.isEmpty { HealthDayEmpty { ask(.visitOn(day)) } } else { list(mine, limit: mine.count) }
            }.animation(CraftMotion.animation(.content), value: open)
        } else { whole(all) }
    }
    private func whole(_ all: [HealthAgendaItem]) -> some View {
        let next = all.filter { !$0.closed && !$0.month && !$0.when.isEmpty }.sorted { ($0.order, $0.id) < ($1.order, $1.id) }, none = !all.contains { !$0.closed }
        let old = all.filter(\.closed).sorted { ($0.order, $0.id) > ($1.order, $1.id) }
        let shows = past || old.contains { $0.id == open }   // la voce chiesta da fuori può essere fra le passate
        return HealthPanel(title: "In agenda") {
            if !old.isEmpty { Button(L10n.s(shows ? "Nascondi passate" : "Mostra passate")) { if shows, old.contains(where: { $0.id == open }) { open = nil }; past = !shows } }
        } content: {
            if none { DeskEmpty(text: "Niente in programma. Le visite e le scadenze che aggiungi stanno qui, in ordine di data.", action: (title: "Aggiungi una visita", run: { ask(.visit(0)) })) }
            list(next, limit: limit)
            HealthMoreRows(left: next.count - limit) { limit += 50 }
            if shows {
                Text("Passate").deskType(.body, .semibold).padding(.top, 18).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                list(old, limit: pastLimit)
                HealthMoreRows(left: old.count - pastLimit) { pastLimit += 50 }
            }
        }
        .animation(CraftMotion.animation(.content), value: open)
        .animation(CraftMotion.animation(.content), value: shows)
    }
    private func list(_ items: [HealthAgendaItem], limit: Int) -> some View {
        let n = max(limit, (items.firstIndex { $0.id == open } ?? -1) + 1)
        return VStack(spacing: 0) {
            ForEach(Array(items.prefix(n).enumerated()), id: \.element.id) { i, x in
                HealthAgendaRow(item: x, first: i == 0, open: open == x.id, toggle: { open = open == x.id ? nil : x.id }, ask: ask).id(x.id)
            }
        }
    }
}

struct HealthAgendaRow: View {
    let item: HealthAgendaItem
    let first: Bool
    let open: Bool
    let toggle: () -> Void
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 0) {
            HealthLine(title: item.title, detail: item.detail(core), first: first) { lead(t) } trail: {
                if item.visit {
                    if item.late { Button("Segna fatta") { core.perform("health.appointments.status", ["id": item.row, "status": "done"]) }.accessibilityLabel(Text("Segna fatta, \(item.title)")) }
                } else {
                    if item.closed { Button("Riapri") { core.perform("health.deadlines.reopen", ["id": item.row]) }.accessibilityLabel(Text("Riapri, \(item.title)")) }
                    else { Button("Segna fatta") { core.perform("health.deadlines.done", ["id": item.row, "date": core.today]) }.accessibilityLabel(Text("Segna fatta, \(item.title)")) }
                }
                Button(L10n.s(open ? "Chiudi" : "Apri"), action: toggle).accessibilityLabel(open ? Text("Chiudi, \(item.title)") : Text("Apri, \(item.title)"))
            }
            .contentShape(Rectangle()).onTapGesture(perform: toggle)
            if open {
                Group { if item.visit { HealthVisitDetail(id: item.row, item: item, ask: ask) } else { HealthDeadlineDetail(item: item, ask: ask) } }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(t.ink.opacity(t.dark ? 0.06 : 0.035), in: RoundedRectangle(cornerRadius: 14)).padding(.bottom, 12).transition(.opacity)
            }
        }
    }
    private func lead(_ t: CraftTheme) -> some View {
        let time = item.when.isEmpty || item.month ? "" : item.visit ? MacFmt.time(item.when) : L10n.s("entro")
        // Sul telefono giorno e ora stanno su una riga, sopra il titolo.
        let shape = DeskTouch.least > 0 ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
        return shape {
            Text(verbatim: item.when.isEmpty ? "" : item.month ? HealthFmt.monthYear(item.when) : HealthDays.short(item.when, today: core.today)).deskType(.body, .semibold)
            if !time.isEmpty { Text(verbatim: time).deskType(.note).foregroundStyle(t.sub) }
        }.monospacedDigit().fixedSize(horizontal: false, vertical: true).deskLead(96)
    }
}

struct HealthDeadlineDetail: View {
    let item: HealthAgendaItem
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), j = item.j
        VStack(alignment: .leading, spacing: 10) {
            if let lead = HealthFmt.lead(days: j["remind_days"].int), !item.closed { Text("Avviso \(L10n.s(lead)), alle 9:00").deskType(.body).foregroundStyle(t.sub) }
            if !j["note"].str.isEmpty { Text(verbatim: j["note"].str).deskType(.body).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
            AIHealthMark(tbl: "deadlines", id: item.row)
            DeskLinks {
                Button("Modifica") { ask(.deadline(item.row)) }.accessibilityLabel(Text("Modifica, \(item.title)"))
                Button("Elimina", role: .destructive) { UndoCenter.shared.remove(core, "health.deadlines.delete", ["id": item.row], name: item.title) }.accessibilityLabel(Text("Elimina, \(item.title)"))
            }.buttonStyle(.deskLink)
        }
    }
}

/// Una visita aperta: con chi e dove, l'avviso, che cosa portare e chiedere.
struct HealthVisitDetail: View {
    let id: Int
    let item: HealthAgendaItem
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    /// La visita di cui si è appena scelto l'avviso.
    @State private var picked: Int?
    @State private var kind = "question"
    @State private var text = ""
    @State private var editing: Int?
    @State private var draft = ""
    private static let kinds = [("question", "Domande da fare"), ("symptom", "Sintomi da riferire"), ("document", "Documenti da portare"), ("medication", "Farmaci")]

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let a = core.appointment(id), prep = a["prep"].array
        VStack(alignment: .leading, spacing: 14) {
            facts(a, t)
            if !item.closed && !item.late { reminder(a) }
            ForEach(Self.kinds, id: \.0) { k in
                let rows = prep.filter { $0["kind"].str == k.0 }
                if !rows.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.s(k.1)).deskType(.body, .semibold).accessibilityAddTraits(.isHeader)
                        ForEach(rows) { line($0, t) }
                    }
                }
            }
            if !item.closed { adding(prep) }
            AIHealthMark(tbl: "appointments", id: id)
            DeskLinks {
                Button("Modifica") { ask(.visit(id)) }.accessibilityLabel(Text("Modifica, \(item.title)"))
                if item.closed { Button("Rimetti in programma") { status("scheduled") } }
                else { if !item.late { Button("Segna fatta") { status("done") }.accessibilityLabel(Text("Segna fatta, \(item.title)")) }; Button("Annulla la visita") { status("cancelled") } }
                #if os(iOS)
                Button("Crea riepilogo PDF") { MacNavigator.shared.router?.show("s5b:\(id)", area: .health) }
                #endif
                Button("Elimina", role: .destructive) { UndoCenter.shared.remove(core, "health.appointments.delete", ["id": id], name: item.title) }.accessibilityLabel(Text("Elimina, \(item.title)"))
            }.buttonStyle(.deskLink)
        }
    }
    private func status(_ s: String) { core.perform("health.appointments.status", ["id": id, "status": s]) }

    @ViewBuilder private func facts(_ a: J, _ t: CraftTheme) -> some View {
        let who = a["professional"].str
        let line = [who.isEmpty ? "" : String(localized: "Con \(who)"), a["place"].str, "\(a["minutes"].int ?? 30) min"].filter { !$0.isEmpty }.joined(separator: " · ")
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "\(HealthFmt.weekdayTime(a["starts_at"].string)) · \(line)").deskType(.body).foregroundStyle(t.sub)
            if !a["note"].str.isEmpty { Text(verbatim: a["note"].str).deskType(.body).textSelection(.enabled) }
        }.fixedSize(horizontal: false, vertical: true)
    }
    @ViewBuilder private func reminder(_ a: J) -> some View {
        let minutes = Binding(get: { a["reminder_min"].int ?? 0 }, set: { m in
            var x: [String: Any] = ["id": id]; if m != 0 { x["reminder_min"] = m }
            picked = id
            if core.perform("health.appointments.reminder", x) != nil, m != 0 { MacHealthAlerts.changed(core, ask: true) }
        })
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("Promemoria").deskType(.body, .semibold).accessibilityHidden(true)
                DeskPick { HealthReminderPick(minutes: minutes) }
            }
            if minutes.wrappedValue != 0 {
                HealthReminderNote(mute: healthTime.date(from: String(a["starts_at"].str.prefix(19))).flatMap { MoreReminders.mute(visit: $0, minutes: minutes.wrappedValue, now: healthTime.date(from: "\(core.today)T\(core.nowTime):00") ?? Date(), prefs: core.prefs) }, fresh: picked == id)
            }
        }
    }

    @ViewBuilder private func line(_ p: J, _ t: CraftTheme) -> some View {
        let row = p["id"].int ?? 0, name = p["text"].str
        if editing == row {
            HStack(spacing: 10) {
                TextField("Testo", text: $draft).accessibilityLabel("Testo").textFieldStyle(DeskFieldStyle()).onSubmit { correct(row) }.deskEscape { editing = nil }
                Button("Salva") { correct(row) }.disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Annulla") { editing = nil }
            }.buttonStyle(.deskLink)
        } else {
            HStack(spacing: 10) {
                Toggle(isOn: Binding(get: { p["done"].bool }, set: { _ in core.perform("health.prep.toggle", ["id": row]) })) {
                    Text(verbatim: name).deskType(.body).strikethrough(p["done"].bool).foregroundStyle(p["done"].bool ? t.sub : t.ink).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }.toggleStyle(DeskCheck())
                Spacer(minLength: 8)
                if let doc = p["document_id"].int, let f = MacHealthFiles.url(core.get("health.documents.get", ["id": doc])["file_path"].string) {
                    Button("Apri") { macOpen(f) }.buttonStyle(.deskLink).accessibilityLabel(Text("Apri, \(name)"))
                } else if p["document_id"].isNull {
                    Button { draft = name; editing = row } label: { CraftIcon(name: "pencil", size: 16) }.buttonStyle(.deskIcon).help("Modifica").accessibilityLabel(Text("Modifica, \(name)"))
                }
                Button { UndoCenter.shared.remove(core, "health.prep.delete", ["id": row], name: name) } label: { CraftIcon(name: "x", size: 16) }.buttonStyle(.deskIcon).help("Togli").accessibilityLabel(Text("Togli, \(name)"))
            }
        }
    }
    private func correct(_ row: Int) {
        guard !draft.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if core.perform("health.prep.update", ["id": row, "text": draft]) != nil { editing = nil }
    }

    @ViewBuilder private func adding(_ prep: [J]) -> some View {
        let taken = Set(prep.compactMap { $0["document_id"].int })
        let docs = core.get("health.documents.list").array.filter { !taken.contains($0["id"].int ?? -1) }
        VStack(alignment: .leading, spacing: 8) {
            Text("Prepara la visita").deskType(.body, .semibold).accessibilityAddTraits(.isHeader)
            DeskSide(spacing: 8) {
                DeskPick { Picker("Tipo", selection: $kind) { Text("Domanda").tag("question"); Text("Sintomo").tag("symptom"); Text("Farmaco").tag("medication") } }.fixedSize()
                TextField("Che cosa vuoi ricordare?", text: $text).accessibilityLabel("Che cosa vuoi ricordare?").textFieldStyle(DeskFieldStyle()).onSubmit(addText)
                Button("Aggiungi", action: addText).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityLabel("Aggiungi alla preparazione")
            }
            Menu {
                Button("Nuovo documento…") { ask(.document(0, nil, visit: id)) }
                if !docs.isEmpty { Divider() }
                // Un menu più lungo non si scorre bene: gli altri si collegano dalla loro riga in Documenti.
                ForEach(docs.prefix(30)) { d in Button { HealthLinks.add(core, d, to: id) } label: { Text(verbatim: d["title"].str) } }
            } label: { Text("Porta un documento…") }.menuStyle(.button).buttonStyle(.desk).fixedSize()
        }
    }
    private func addText() {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if core.perform("health.prep.add", ["appointment_id": id, "kind": kind, "text": text]) != nil { text = "" }
    }
}

// MARK: - Note

struct HealthNotesCard: View {
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var limit = 6
    @State private var whole: Set<Int> = []

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        // Un elenco solo: le note veloci sono righe della stessa tabella. Da `notes.list` viene ciò che ne è nato.
        let list = core.get("health.journal.list").array
        let quick = Dictionary(core.get("notes.list", ["area": "health", "limit": 1000])["notes"].array.map { ($0["id"].str, $0["refs"].array.map(\.str)) }, uniquingKeysWith: { a, _ in a })
        HealthPanel(title: "Note") { Button("Scrivi") { ask(.note(0)) } } content: {
            if list.isEmpty { DeskEmpty(text: "Qui trovi ciò che annoti, anche dal campo in alto.") }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(list.prefix(limit).enumerated()), id: \.element.id) { i, n in
                    if i > 0 { HealthRule() }
                    row(n, refs: quick["s\(n["id"].int ?? 0)"] ?? [], t)
                }
            }
            HealthMoreRows(left: list.count - limit) { limit += 50 }
        }
    }
    private func row(_ n: J, refs: [String], _ t: CraftTheme) -> some View {
        let id = n["id"].int ?? 0, text = n["text"].str, state = n["sorted"].str, long = text.count > 280 || text.filter { $0 == "\n" }.count > 5
        let name = String(text.prefix(40))
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: text).deskType(.body).lineLimit(long && !whole.contains(id) ? 5 : nil).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Text(verbatim: [HealthDays.stamp(n["at"].str, today: core.today), state == "open" ? L10n.s("Da riordinare") : ""].filter { !$0.isEmpty }.joined(separator: " · ")).deskType(.note).foregroundStyle(t.sub)
                ForEach(refs, id: \.self) { r in
                    HStack(alignment: .firstTextBaseline, spacing: 6) { CraftIcon(name: "tick", size: 13); Text(verbatim: r).fixedSize(horizontal: false, vertical: true) }.deskType(.note).foregroundStyle(t.accent(.health)).accessibilityElement(children: .combine)
                }
                if long { Button(L10n.s(whole.contains(id) ? "Mostra meno" : "Mostra tutto")) { if whole.remove(id) == nil { whole.insert(id) } }.buttonStyle(.deskLink) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            HealthMore(name: name) {
                Button("Modifica") { ask(.note(id)) }
                if state == "open" { Button("Segna riordinata") { core.perform("notes.sort", ["id": "s\(id)"]) } }
                if state == "done" { Button("Rimetti fra quelle da riordinare") { core.perform("notes.reopen", ["id": "s\(id)"]) } }
                Button("Elimina", role: .destructive) { UndoCenter.shared.remove(core, "health.journal.delete", ["id": id], name: L10n.s("Nota")) }
            }
        }.padding(.vertical, 11).accessibilityElement(children: .contain)
    }
}

// MARK: - Documenti

/// Il legame fra un documento e una visita è una voce della sua preparazione: non serve un campo in più.
@MainActor
enum HealthLinks {
    struct Link { let visit: HealthAgendaItem, prep: Int }
    /// Le visite ancora in programma, le prime trenta.
    static func visits(_ core: CoreStore) -> [HealthAgendaItem] { Array(HealthAgendaItem.open(core).filter(\.visit).prefix(30)) }
    static func byDocument(_ core: CoreStore, _ visits: [HealthAgendaItem]) -> [Int: [Link]] {
        var out: [Int: [Link]] = [:]
        for v in visits { for p in core.appointment(v.row)["prep"].array { if let d = p["document_id"].int { out[d, default: []].append(Link(visit: v, prep: p["id"].int ?? 0)) } } }
        return out
    }
    static func add(_ core: CoreStore, _ d: J, to visit: Int) {
        core.perform("health.prep.add", ["appointment_id": visit, "kind": "document", "text": d["title"].str, "document_id": d["id"].int ?? 0])
    }
}

struct HealthDocumentsCard: View {
    let over: Bool
    /// Con la ricerca già aperta.
    var search = false
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var query = ""
    @State private var searching = false
    @State private var limit = 6
    @FocusState private var typing: Bool

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), q = query.trimmingCharacters(in: .whitespaces)
        let list = core.get("health.documents.list", q.isEmpty ? [:] : ["q": q]).array
        let visits = HealthLinks.visits(core), links = HealthLinks.byDocument(core, visits)
        HealthPanel(title: "Documenti") {
            if searching {
                TextField("Cerca un documento", text: $query).accessibilityLabel("Cerca un documento").textFieldStyle(DeskFieldStyle()).frame(width: 260).focused($typing).deskEscape(perform: stop).onAppear { typing = true }
                Button("Chiudi la ricerca", action: stop)
            } else if !list.isEmpty { Button("Cerca") { searching = true }.accessibilityLabel("Cerca un documento") }
#if os(macOS)
            Button("Importa…") { ask(.bulk) }.accessibilityLabel("Importa tanti documenti insieme")
#endif
        } content: {
#if os(macOS)
            DocsWaiting(area: .health) { ask(.bulk) }
#endif
            if list.isEmpty, !q.isEmpty { DeskEmpty(text: String(localized: "Nessun documento con «\(q)».")) }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(list.prefix(limit).enumerated()), id: \.element.id) { i, d in row(d, first: i == 0, links[d["id"].int ?? 0] ?? [], visits, t) }
            }
            HealthMoreRows(left: list.count - limit) { limit += 50 }
            Button { ask(.document(0, nil, visit: nil)) } label: {
                Text(DeskTouch.least > 0 ? "Aggiungi un PDF o una foto" : "Trascina qui un PDF o una foto, oppure scegli un file").deskType(.body).foregroundStyle(t.sub).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background(over ? t.accent(.health).opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(over ? t.accent(.health) : t.edge, style: StrokeStyle(lineWidth: 1, dash: [6, 5]))).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle(scale: 1)).padding(.top, 12).accessibilityLabel("Aggiungi un documento")
        }
        .onChange(of: query) { _, _ in limit = 6 }
        .onAppear { if search { searching = true } }
    }
    private func stop() { query = ""; searching = false }

    private func row(_ d: J, first: Bool, _ links: [HealthLinks.Link], _ visits: [HealthAgendaItem], _ t: CraftTheme) -> some View {
        let id = d["id"].int ?? 0, title = d["title"].str, file = MacHealthFiles.url(d["file_path"].string), linked = Set(links.map(\.visit.row))
        return HealthLine(title: title, detail: detail(d, links, here: file != nil), first: first, side: true) {
            CraftIcon(name: HealthKinds.documentIcon(kind: d["kind"].str, title: title), size: 22).foregroundStyle(t.accent(.health)).frame(width: 26).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 5 }
        } trail: {
            Text(verbatim: HealthDays.short(d["date"].str, today: core.today)).deskType(.note).foregroundStyle(t.sub).monospacedDigit()
            if let file { Button("Apri") { macOpen(file) }.accessibilityLabel(Text("Apri, \(title)")) }
            HealthMore(name: title) {
                Button("Modifica") { ask(.document(id, nil, visit: nil)) }
                let free = visits.filter { !linked.contains($0.row) }
                if !free.isEmpty { Menu("Porta a una visita") { ForEach(free) { v in Button { HealthLinks.add(core, d, to: v.row) } label: { Text(verbatim: "\(v.title), \(HealthDays.short(v.when, today: core.today))") } } } }
                ForEach(links, id: \.prep) { l in Button("Togli da «\(l.visit.title)»") { core.perform("health.prep.delete", ["id": l.prep]) } }
                if let file { DeskReveal(file: file) }
                #if os(iOS)
                Button("Condividi…") { MacNavigator.shared.router?.show("s3b:\(id)", area: .health) }
                #endif
                Button("A chi l’hai dato…") { ask(.shares(id)) }
                Divider()
                // Il file resta finché si può annullare: lo toglie `UndoCenter`, passati i secondi.
                Button("Elimina", role: .destructive) { UndoCenter.shared.remove(core, "health.documents.delete", ["id": id], name: title) }
            }
        }
    }
    /// Per quale visita è; altrimenti che cos'è e da dove viene.
    private func detail(_ d: J, _ links: [HealthLinks.Link], here: Bool) -> String {
        var out: [String] = []
        if let l = links.first {
            out.append(String(localized: "Per: \(l.visit.title), \(HealthDays.inText(l.visit.when, today: core.today))"))
            if links.count > 1 { out.append(links.count == 2 ? L10n.s("e un’altra visita") : String(localized: "e altre \(links.count - 1) visite")) }
        } else { out += [L10n.kind(d["kind"].str), d["facility"].str] }
        if !here { out.append(L10n.s(d["file_path"].str.isEmpty ? "Senza file" : "Il file è su un altro dispositivo")) }
        if (d["shared"].int ?? 0) > 0 { out.append(L10n.s("Condiviso")) }
        return out.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// MARK: - Accessi ancora attivi

/// Non se ne danno di nuovi: chi ne ha dato uno lo vede e lo revoca. Senza accessi attivi la scheda non c'è.
struct HealthConsentsCard: View {
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    static func active(_ core: CoreStore) -> [J] { core.get("health.consents.list").array.filter { $0["status"].str == "signed" } }
    var body: some View {
        let list = Self.active(core)
        if !list.isEmpty {
            HealthPanel(title: "Accessi ancora attivi") { EmptyView() } content: {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, c in
                    let who = c["counterpart"].str
                    HealthLine(title: who, detail: detail(c), first: i == 0) { EmptyView() } trail: {
                        Button("Revoca") { ask(.revoke(c["id"].int ?? 0)) }.accessibilityLabel(Text("Revoca, \(who)"))
                    }
                }
            }
        }
    }
    private func detail(_ c: J) -> String {
        let what = c["scopes"].str.split(separator: ",").map { s in L10n.s(MacConsents.scopes.first { $0.0 == s }?.1 ?? String(s)) }.joined(separator: ", ")
        return [what.isEmpty ? "" : String(localized: "Può vedere: \(what)"), c["signed_at"].string.map { String(localized: "dal \(MacFmt.date($0))") } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
#endif
