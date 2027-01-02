import SwiftUI
import UniformTypeIdentifiers

// Allenamento B: libreria (esercizi, programmi, importazione, storico, muscoli, misure). Fonte: schermate/allenamento.html (design v6).
// Questo file contiene il dispatcher, lo stato condiviso fra le schermate e i componenti comuni; le schermate stanno in TrainingB*.swift.
// Misure in pt = rem × 16 del CSS. Dati solo dal nucleo (core.get / core.perform).

struct TrainingLibraryScreen: View {
    let id: String
    var body: some View {
        page.modifier(TACapture())
    }
    @ViewBuilder private var page: some View {
        switch id {
        case "cerca": LibSearchSheet()
        case "scheda": LibExerciseCard()
        case "nuovo": TrainingCGuide()
        case "anteprima": LibPreview()
        case "importa": LibImportScreen()
        case "muscoli": LibMuscles()
        case "storico": LibHistory()
        case "dettaglio": LibWorkoutDetail()
        case "misure": LibMeasures()
        default: Text("Schermata sconosciuta: \(id)")
        }
    }
}

// MARK: - Stato condiviso fra le schermate

/// Richiesta di scelta esercizi per «cerca». Chi apre il foglio (`router.show("cerca")`) la imposta prima in
/// `LibBridge.shared.pick`: `onPick` riceve gli id scelti. Senza richiesta, «cerca» elenca e apre le schede;
/// se c'è una seduta in corso aggiunge gli esercizi scelti alla seduta.
struct LibPickRequest {
    var single = false
    var title = "Aggiungi esercizio"
    /// L'esercizio da sostituire: l'elenco comincia dai più simili, e lui non c'è.
    var like: Int?
    var confirm: ((Int) -> String)?
    var onPick: ([Int]) -> Void
}

@MainActor
final class LibBridge: ObservableObject {
    static let shared = LibBridge()
    var pick: LibPickRequest?
    /// Esercizio mostrato da «scheda» (se nil: l'ultimo usato).
    @Published var exerciseId: Int?
    /// Programma in preparazione o in modifica, mostrato da «anteprima».
    @Published var draft: LibDraft?
    /// Programma salvato da aprire in «anteprima» quando non c'è una bozza (se nil: l'attivo).
    var programId: Int?
    /// Seduta mostrata da «dettaglio».
    @Published var workoutId: Int?
    /// Foglio dei dischi fermi: richiesta di apertura della ricerca da una vista senza accesso al router.
    private init() {}
}

/// Una riga di un programma in preparazione.
struct LibDraftEx: Identifiable, Equatable {
    var id = UUID()
    var exerciseId: Int?
    var name: String
    var muscle = ""
    var sets = 3
    var repsMin = 8
    var repsMax = 10
    var rir = 2
    var loadKg: Double?
    var restS = 90
    /// Etichetta di superserie: esercizi consecutivi con la stessa etichetta si alternano.
    var superset: String?
    /// Serie scritte a mano per certe settimane (numero della settimana → serie). Le altre le calcola il nucleo.
    var custom: [Int: [LibSetTarget]] = [:]
    /// Promemoria mostrato in seduta accanto al nome.
    var note = ""
    /// Valori propri per settimana (`weeks`) e per serie (`set_list`), così come li scrive il nucleo: l'app li conserva e li rimanda.
    var own: [String: String] = [:]
    /// Campi tolti qui: al nucleo vanno scritti come null, perché un campo assente resta com'era.
    var cleared: Set<String> = []

    init(exerciseId: Int?, name: String, muscle: String = "", sets: Int = 3, repsMin: Int = 8, repsMax: Int = 10, rir: Int = 2, loadKg: Double? = nil, restS: Int = 90) {
        self.exerciseId = exerciseId; self.name = name; self.muscle = muscle; self.sets = sets
        self.repsMin = repsMin; self.repsMax = repsMax; self.rir = rir; self.loadKg = loadKg; self.restS = restS
    }
    init(_ j: J) {
        self.init(exerciseId: j["exercise_id"].int, name: j["name"].string ?? j["exercise_name"].str, muscle: j["muscle"].str,
                  sets: j["sets"].int ?? 3, repsMin: j["reps_min"].int ?? 8, repsMax: j["reps_max"].int ?? j["reps_min"].int ?? 8,
                  rir: j["rir"].int ?? 2, loadKg: j["load_kg"].double, restS: j["rest_s"].int ?? 90)
        superset = j["superset"].string
        for w in j["custom"].array { if let n = w["week"].int { custom[n] = w["sets"].array.map(LibSetTarget.init) } }
        note = j["note"].str
        let d = j.dict
        for k in ["weeks", "set_list"] {
            if let v = d[k], !(v is NSNull), let t = try? JSONSerialization.data(withJSONObject: v, options: .sortedKeys) { own[k] = String(decoding: t, as: UTF8.self) }
        }
        cleared = Set(["weeks", "set_list", "note"].filter { d[$0] is NSNull })
    }
    /// `weeks` e `set_list` come li vuole il nucleo.
    var ownArgs: [String: Any] { own.compactMapValues { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } }
    var ownWeeks: Set<Int> { Set(((ownArgs["weeks"] as? [[String: Any]]) ?? []).compactMap { $0["week"] as? Int }) }
    mutating func clear(_ key: String) {
        if own.removeValue(forKey: key) != nil { cleared.insert(key) }
    }
    var customArgs: [[String: Any]] { custom.sorted { $0.key < $1.key }.map { ["week": $0.key, "sets": $0.value.map(\.args)] } }
    var args: [String: Any] {
        var d: [String: Any] = ["sets": sets, "reps_min": repsMin, "reps_max": max(repsMax, repsMin), "rir": rir, "rest_s": restS]
        if let exerciseId { d["exercise_id"] = exerciseId }
        d["exercise_name"] = name
        if let loadKg { d["load_kg"] = loadKg }
        if let superset { d["superset"] = superset }
        if !custom.isEmpty { d["custom"] = customArgs }
        for k in cleared { d[k] = NSNull() }
        d.merge(ownArgs) { _, b in b }
        if !note.isEmpty { d["note"] = note }
        return d
    }
    /// Gli stessi numeri: una riga importata con un valore illeggibile resta da correggere finché la persona non ne cambia uno.
    func sameNumbers(_ o: LibDraftEx) -> Bool {
        (sets, repsMin, repsMax, rir, restS) == (o.sets, o.repsMin, o.repsMax, o.rir, o.restS) && loadKg == o.loadKg
    }
    /// «4 serie × 8 rip.» / «3 serie × 8–10 rip.»
    var summary: String { repsMin == repsMax ? String(localized: "\(sets) serie × \(repsMin) rip.") : String(localized: "\(sets) serie × \("\(repsMin)–\(repsMax)") rip.") }
}

/// Obiettivo di una serie.
struct LibSetTarget: Equatable {
    var repsMin: Int, repsMax: Int, rir: Int
    init(repsMin: Int, repsMax: Int, rir: Int) { self.repsMin = repsMin; self.repsMax = repsMax; self.rir = rir }
    init(_ j: J) { self.init(repsMin: j["reps_min"].int ?? 8, repsMax: j["reps_max"].int ?? 8, rir: j["rir"].int ?? 2) }
    var args: [String: Any] { ["reps_min": repsMin, "reps_max": max(repsMax, repsMin), "rir": rir] }
    var reps: String { repsMin == repsMax ? "\(repsMin)" : "\(repsMin)–\(repsMax)" }
}

struct LibDraftDay: Identifiable, Equatable {
    var id = UUID()
    /// Id del giorno nel nucleo: conservarlo mantiene il legame con le sedute fatte.
    var dayId: Int?
    var name: String
    var isRest = false
    /// Palestra del giorno, per nome (nil = quella in uso).
    var gym: String?
    /// I giorni della settimana, facoltativi (1 è lunedì). Si scrivono solo se la persona li ha toccati: gli altri restano com'erano.
    var weekdays: [Int] = []
    var weekdaysMine = false
    var exercises: [LibDraftEx] = []
    var totalSets: Int { exercises.reduce(0) { $0 + $1.sets } }
    var args: [String: Any] {
        var d: [String: Any] = ["name": name, "kind": isRest ? "rest" : "training",
                                "exercises": exercises.compactMap { $0.exerciseId == nil ? nil : $0.args }]
        d["gym"] = gym ?? NSNull()
        if weekdaysMine { d["weekdays"] = weekdays }
        if let dayId { d["id"] = dayId }
        return d
    }
}

struct LibDraft: Equatable {
    var programId: Int?
    var name: String
    var goal = "Massa"
    var perWeek = 3
    var minutes = 60
    var repScheme = "fixed"
    var deload = false
    var deloadAt = "last"
    var cycles = 4
    var rirWeeks = "fixed"
    var rirSets = "fixed"
    var color: String?
    var icon: String?
    /// Che cosa ha considerato il programma guidato, in frasi brevi.
    var applied: [String] = []
    var days: [LibDraftDay] = []
    var open: UUID?
    var warnings: [String] = []
    /// Nome del programma attivo che l'attivazione sostituirebbe.
    var replaces: String?
    var wasActive = false
    /// Richiesta del programma guidato (JSON), se la bozza viene da lì: serve a rigenerare cambiando il numero di sedute.
    var generator: String?
    /// La versione del nucleo da cui è partita: se intanto è cambiata altrove, il salvataggio lo dice.
    var revision: String?

    init(name: String, days: [LibDraftDay] = []) { self.name = name; self.days = days; open = days.first?.id }
    /// Da un programma del nucleo (programs.get / programs.generate).
    init(_ j: J) {
        self.init(name: j["name"].str, days: j["days"].array.map { d -> LibDraftDay in
            // Dal nucleo è un testo («1,4»); un elenco è una bozza in cui la persona li ha già cambiati.
            let mine = d["weekdays"].raw is [Any], on = mine ? d["weekdays"].array.compactMap(\.int) : d["weekdays"].str.split(separator: ",").compactMap { Int($0) }
            return LibDraftDay(dayId: d["id"].int, name: d["name"].str, isRest: d["kind"].str == "rest", gym: d["gym"].string, weekdays: on, weekdaysMine: mine, exercises: d["exercises"].array.map(LibDraftEx.init))
        })
        programId = j["id"].int
        goal = j["goal"].string ?? L10n.s("Massa")
        perWeek = j["days_per_week"].int ?? max(1, days.count)
        minutes = j["minutes"].int ?? 60
        repScheme = j["rep_scheme"].string ?? "fixed"
        deload = j["deload"].bool
        deloadAt = j["deload_at"].string ?? "last"
        cycles = j["cycles"].int ?? 4
        rirWeeks = j["rir_weeks"].string ?? "fixed"
        rirSets = j["rir_sets"].string ?? "fixed"
        color = j["color"].string
        icon = j["icon"].string
        applied = j["applied"].array.map(\.str)
        warnings = j["warnings"].array.map(\.str)
        wasActive = j["active"].bool
        revision = j["revision"].string
    }
    var args: [String: Any] {
        var d: [String: Any] = [
            "name": name, "goal": goal, "days_per_week": perWeek, "minutes": minutes,
            "days": days.map(\.args),
        ]
        d.merge(planArgs) { a, _ in a }
        if let color { d["color"] = color }
        if let icon { d["icon"] = icon }
        if let programId { d["id"] = programId; if let revision { d["expected"] = revision } }
        return d
    }
    /// Andamento nelle settimane, come lo vuole il nucleo.
    var planArgs: [String: Any] {
        ["rep_scheme": repScheme, "deload": deload, "deload_at": deloadAt, "cycles": cycles, "rir_weeks": rirWeeks, "rir_sets": rirSets]
    }
    /// Durata, colore e icona letti da un file importato: si passano com'erano a `training.import.commit`, solo se il file li dice.
    static func keepLook(_ parsed: J, in args: inout [String: Any]) {
        for k in ["minutes", "color", "icon"] { if let v = parsed[k].raw, !(v is NSNull) { args[k] = v } }
    }
    /// Andamento letto da un file importato: ciò che il file non dice resta com'è.
    mutating func readPlan(_ j: J) {
        repScheme = j["rep_scheme"].string ?? repScheme
        if !j["deload"].isNull { deload = j["deload"].bool }
        deloadAt = j["deload_at"].string ?? deloadAt
        cycles = j["cycles"].int ?? cycles
        rirWeeks = j["rir_weeks"].string ?? rirWeeks
        rirSets = j["rir_sets"].string ?? rirSets
    }
    /// Le settimane o le serie non sono tutte uguali.
    var periodized: Bool { repScheme != "fixed" || deload || rirWeeks != "fixed" || rirSets != "fixed" || days.contains { $0.exercises.contains { !$0.custom.isEmpty || !$0.ownWeeks.isEmpty } } }
    var totalExercises: Int { days.reduce(0) { $0 + $1.exercises.count } }
}

// MARK: - Numeri e testi

enum LibNum {
    /// «62,5» o «62.5» → 62.5; vuoto o non valido → nil.
    /// `was`: il numero di partenza del campo, che resta intero se nessuno lo tocca.
    static func parse(_ text: String, was: Double? = nil) -> Double? { Fmt.read(text, was: was) }
    /// 62.5 → «62,5», per un campo che si riscrive.
    static func text(_ v: Double?) -> String { v.map { Fmt.typed($0, digits: 2) } ?? "" }
    static func kg(_ v: Double?) -> String { v.map { "\(Fmt.n($0, digits: 2)) kg" } ?? "—" }
}

/// Documento di testo per fileExporter (CSV, JSON).
struct LibTextDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText, .json, .plainText] }
    var text: String
    var type: UTType = .commaSeparatedText
    init(text: String, type: UTType = .commaSeparatedText) { self.text = text; self.type = type }
    init(configuration: ReadConfiguration) throws {
        text = String(data: configuration.file.regularFileContents ?? Data(), encoding: .utf8) ?? ""
        type = configuration.contentType
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}

// MARK: - Basi

/// Solo per i testi uniti con `+`, che vogliono un `Font`: altrove si usa `taFont`.
func libF(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
    #if os(iOS)
    return .system(size: UIFontMetrics(forTextStyle: .body).scaledValue(for: size), weight: weight)
    #else
    return .system(size: size, weight: weight)
    #endif
}

extension CraftTheme {
    var libTrain: Color { accent(.training) }
    var libShadow: Color { dark ? Color.black.opacity(0.16) : Color(red: 21 / 255, green: 27 / 255, blue: 38 / 255).opacity(0.06) }
    var libGlass: Color { dark ? Color.black.opacity(0.28) : Color(red: 18 / 255, green: 21 / 255, blue: 26 / 255).opacity(0.15) }
}

/// Riempimento «colore mescolato alla superficie» del CSS (color-mix).
struct LibMix<S: Shape>: View {
    let shape: S
    let color: Color
    let pct: Double
    let t: CraftTheme
    var body: some View {
        ZStack { shape.fill(t.surface); shape.fill(color.opacity(pct)) }
    }
}

/// Disposizione a capo automatico (flex-wrap).
struct LibFlow: Layout {
    var spacing: CGFloat = 6
    /// Una voce più larga della riga va a capo dentro di sé: con i caratteri molto grandi non esce dal riquadro.
    private func size(_ v: LayoutSubview, _ most: CGFloat) -> CGSize {
        let s = v.sizeThatFits(.unspecified); return s.width > most ? v.sizeThatFits(ProposedViewSize(width: most, height: nil)) : s
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, w: CGFloat = 0
        for v in subviews {
            let s = size(v, maxW)
            if x > 0, x + s.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing; rowH = max(rowH, s.height); w = max(w, x - spacing)
        }
        return CGSize(width: w, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = size(v, bounds.width)
            if x > bounds.minX, x + s.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; rowH = max(rowH, s.height)
        }
    }
}

/// Pagina interna: barra con indietro, titolo centrato, pulsante a destra facoltativo; contenuto scorrevole.
struct LibPage<Content: View>: View {
    let title: String
    var trailingIcon: String?
    var trailingLabel = ""
    var trailingAction: () -> Void = {}
    var actTitle: String?
    var act: () -> Void = {}
    /// Al posto del ritorno alla schermata di prima (per chiedere conferma).
    var onBack: (() -> Void)?
    @ViewBuilder let content: Content
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                LibPlain(icon: "left", label: "Indietro") { if let onBack { onBack() } else { router.back() } }
                Text(L10n.s(title)).taFont(17, .semibold).tracking(-0.425).lineLimit(1)
                    .frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
                if let trailingIcon { LibPlain(icon: trailingIcon, label: trailingLabel, action: trailingAction) }
                else { Color.clear.frame(width: 44, height: 44) }
            }
            .padding(.horizontal, 14).frame(minHeight: 52)
            .background(
                ZStack {
                    t.background
                    LinearGradient(stops: [.init(color: t.libTrain.opacity(0.20), location: 0),
                                           .init(color: t.libTrain.opacity(0.05), location: 0.8),
                                           .init(color: t.libTrain.opacity(0), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }.ignoresSafeArea(edges: .top)
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content }
                    .padding(.horizontal, TAMeasure.margin).padding(.bottom, actTitle == nil ? 24 : 106)
                    .frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
        }
        .background(t.background.ignoresSafeArea())
        .foregroundStyle(t.ink).monospacedDigit()
        .overlay(alignment: .bottom) {
            if let actTitle {
                LibButton(title: actTitle, style: .primary, shadow: true, action: act)
                    .padding(.horizontal, TAMeasure.margin).padding(.bottom, 24).frame(maxWidth: 620)
            }
        }
    }
}

/// Pulsante tondo da 44 pt (.plain).
struct LibPlain: View {
    let icon: String
    var label = ""
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Button(action: action) {
            CraftIcon(name: icon, size: 21).frame(width: 44, height: 44)
                .background(Circle().fill(t.surface))
                .shadow(color: t.libShadow, radius: 5, y: 3)
        }.buttonStyle(TAPressStyle()).foregroundStyle(t.ink).accessibilityLabel(L10n.s(label))
    }
}

struct LibButton: View {
    enum Style { case primary, secondary }
    let title: String
    var style: Style = .primary
    var icon: String?
    var shadow = false
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let shape = RoundedRectangle(cornerRadius: 17)
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { CraftIcon(name: icon, size: 21) }
                Text(L10n.s(title)).taFont(17, style == .primary ? .semibold : .medium)
            }
            .frame(maxWidth: .infinity, minHeight: 52).padding(.horizontal, 12)
            .foregroundStyle(style == .primary ? t.onAction : t.ink)
            .background(style == .primary ? AnyView(shape.fill(t.action)) : AnyView(shape.fill(t.surface)))
            .overlay { if style == .secondary { shape.strokeBorder(t.edge, lineWidth: 1) } }
            .shadow(color: shadow ? t.libGlass : .clear, radius: 8, y: 5)
        }.buttonStyle(CraftPressStyle())
    }
}

struct LibCard<Content: View>: View {
    var pad = EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)
    var current = false
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let shape = RoundedRectangle(cornerRadius: 22)
        VStack(alignment: .leading, spacing: 0) { content }.padding(pad).frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(t.surface))
            .overlay { if current { shape.strokeBorder(t.libTrain.opacity(0.30), lineWidth: 1) } }
            .shadow(color: t.libShadow, radius: 5, y: 3)
    }
}

let libTight = EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16)

struct LibRowItem: Identifiable {
    let id: String
    var lead: AnyView?
    var title: String
    var sub: String?
    var value: String?
    var trailing: AnyView?
    var chev = false
    var action: (() -> Void)?
    /// Sul telefono, scorrendo la riga verso destra.
    var delete: Delete?
    struct Delete { var label: LocalizedStringKey = "Elimina"; let run: () -> Void }
}

/// Elenco di righe (.rows/.row): minimo 56 pt, filetto sopra ogni riga tranne la prima.
struct LibRows: View {
    let items: [LibRowItem]
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                if i > 0 { Rectangle().fill(t.rule).frame(height: 1) }
                Group {
                    if let action = it.action { Button(action: action) { row(it, t) }.buttonStyle(TAPressStyle()) }
                    else { row(it, t) }
                }.rowSwipe(delete: it.delete?.run, deleteLabel: it.delete?.label ?? "Elimina")
            }
        }
    }
    private func row(_ it: LibRowItem, _ t: CraftTheme) -> some View {
        HStack(spacing: 11) {
            if let lead = it.lead { lead }
            VStack(alignment: .leading, spacing: 0) {
                Text(L10n.s(it.title)).taFont(15, .semibold)
                if let sub = it.sub { Text(L10n.s(sub)).taFont(13).foregroundStyle(t.sub) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let v = it.value { Text(L10n.s(v)).taFont(13).foregroundStyle(t.sub).lineLimit(1).fixedSize() }
            if let tr = it.trailing { tr }
            if it.chev { CraftIcon(name: "right", size: 16).foregroundStyle(t.sub) }
        }
        .padding(.vertical, 6).frame(minHeight: 56).contentShape(Rectangle()).foregroundStyle(t.ink)
    }
}

/// Sigla in quadratino tinto (.sig).
struct LibSig: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Text(text).taFont(13, .semibold).foregroundStyle(t.libTrain)
            .frame(width: 40, height: 40)
            .background(LibMix(shape: RoundedRectangle(cornerRadius: 12), color: t.libTrain, pct: 0.10, t: t))
            .accessibilityHidden(true)
    }
}

/// Icona in quadratino tinto da 32 pt (.glyph).
struct LibGlyph: View {
    let icon: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        CraftIcon(name: icon, size: 18).foregroundStyle(t.libTrain).frame(width: 32, height: 32)
            .background(LibMix(shape: RoundedRectangle(cornerRadius: 10), color: t.libTrain, pct: 0.10, t: t))
    }
}

struct LibSeg: View {
    let items: [String]
    @Binding var sel: Int
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(spacing: 3) {
            ForEach(items.indices, id: \.self) { i in
                Button { sel = i } label: {
                    Text(L10n.s(items[i])).taFont(14, i == sel ? .semibold : .regular).padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 44).multilineTextAlignment(.center)
                        .background { if i == sel { RoundedRectangle(cornerRadius: 14).fill(t.surface) } }
                        .overlay { if i == sel { RoundedRectangle(cornerRadius: 14).strokeBorder(t.libTrain, lineWidth: 1.5) } }
                        .contentShape(Rectangle())
                }.buttonStyle(TAPressStyle()).foregroundStyle(t.ink)
                    .accessibilityAddTraits(i == sel ? .isSelected : [])
            }
        }
        .padding(3)
        .background(ZStack { RoundedRectangle(cornerRadius: 17).fill(t.surface); RoundedRectangle(cornerRadius: 17).fill(t.ink.opacity(0.07)) })
    }
}

struct LibChip: View {
    let text: String
    let on: Bool
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let shape = RoundedRectangle(cornerRadius: 15)
        Button(action: action) {
            Text(L10n.s(text)).taFont(15, on ? .semibold : .regular).padding(.horizontal, 14).frame(minHeight: TAMeasure.pill)
                .background(on ? AnyView(LibMix(shape: shape, color: t.libTrain, pct: 0.10, t: t)) : AnyView(shape.fill(t.surface)))
                .overlay { shape.strokeBorder(on ? t.libTrain : t.rule, lineWidth: on ? 1.5 : 1) }
                .frame(minHeight: TAMeasure.tap).contentShape(Rectangle())
        }.buttonStyle(TAPressStyle()).foregroundStyle(t.ink).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct LibTitle: View {
    let text: String
    var count = ""
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(L10n.s(text)).taFont(16, .semibold).tracking(-0.512).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if !count.isEmpty { Text(L10n.s(count)).taFont(13).foregroundStyle(CraftTheme(dark: scheme == .dark).sub) }
        }.padding(.horizontal, 5)
    }
}

struct LibStats: View {
    let items: [(String, String)]
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(spacing: 8) {
            ForEach(items.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 0) {
                    Text(L10n.s(items[i].0)).taFont(13).foregroundStyle(t.sub).lineLimit(1).minimumScaleFactor(0.8)
                    Text(L10n.s(items[i].1)).taFont(17, .semibold).lineLimit(1).minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 10).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
                .background(LibMix(shape: RoundedRectangle(cornerRadius: 13), color: t.libTrain, pct: 0.07, t: t))
            }
        }
    }
}

// MARK: - Componenti comuni aggiunti

/// Messaggio per stato vuoto o errore dentro una scheda.
struct LibMessage: View {
    let icon: String
    let title: String
    var text: String = ""
    var action: String?
    var run: () -> Void = {}
    var isError = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        LibCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    LibGlyph(icon: icon)
                    Text(L10n.s(title)).taFont(16, .semibold).tracking(-0.512).accessibilityAddTraits(.isHeader)
                }
                if !text.isEmpty { Text(L10n.s(text)).taFont(15).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
                if let action { LibButton(title: action, style: isError ? .secondary : .primary, action: run).padding(.top, 8) }
            }
        }
    }
}

/// Campo di testo in riga: etichetta a sinistra, valore a destra.
struct LibField: View {
    let label: String
    @Binding var text: String
    var prompt = ""
    var numeric = false
    var align: TextAlignment = .trailing
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(spacing: 10) {
            Text(L10n.s(label)).taFont(15, .semibold)
            TextField("", text: $text, prompt: Text(L10n.s(prompt)).foregroundColor(t.sub))
                .textFieldStyle(.plain).taFont(15).multilineTextAlignment(align)
                #if os(iOS)
                .keyboardType(numeric ? .decimalPad : .default)
                #endif
        }.frame(minHeight: 52)
    }
}

/// Selettore − n + con bersagli da 44 pt.
struct LibStep: View {
    let label: String
    @Binding var value: Int
    var range: ClosedRange<Int> = 1...99
    var step = 1
    var unit = ""
    @Environment(\.colorScheme) private var scheme
    private func btn(_ s: String, _ l: String, _ t: CraftTheme, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            Text(L10n.s(s)).taFont(20).frame(width: 44, height: 44)
                .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(t.edge, lineWidth: 1) }
                .contentShape(Rectangle())
        }.buttonStyle(TAPressStyle()).accessibilityLabel(L10n.s(l + " " + label.lowercased()))
    }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(spacing: 8) {
            Text(L10n.s(label)).taFont(15, .semibold).frame(maxWidth: .infinity, alignment: .leading)
            btn("−", "Meno", t) { value = max(range.lowerBound, value - step) }
            Text("\(value)\(unit)").taFont(15, .semibold).frame(minWidth: 34).multilineTextAlignment(.center)
            btn("+", "Più", t) { value = min(range.upperBound, value + step) }
        }.frame(minHeight: 56)
    }
}

/// Foglio con barra Annulla / titolo / conferma.
struct LibSheet<Content: View>: View {
    let title: String
    var confirm: String? = "Salva"
    var canConfirm = true
    var onConfirm: () -> Void = {}
    var onCancel: () -> Void
    var cancel = "Annulla"
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 0) {
            HStack {
                Button(action: onCancel) { Text(L10n.s(cancel)).taFont(15, .medium).frame(minWidth: 70, minHeight: 44, alignment: .leading) }.buttonStyle(TAPressStyle())
                Text(L10n.s(title)).taFont(17, .semibold).tracking(-0.425).lineLimit(1).frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
                if let confirm {
                    Button(action: onConfirm) { Text(L10n.s(confirm)).taFont(15, .semibold).frame(minWidth: 70, minHeight: 44, alignment: .trailing) }
                        .buttonStyle(TAPressStyle()).disabled(!canConfirm).opacity(canConfirm ? 1 : 0.4)
                } else { Color.clear.frame(width: 70, height: 44) }
            }.padding(.horizontal, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) { content }
                    .padding(.horizontal, TAMeasure.margin).padding(.bottom, 24).frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
        }
        .background(t.background.ignoresSafeArea()).foregroundStyle(t.ink).monospacedDigit()
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 440)
        #endif
    }
}

// MARK: - Grafico a linee (SVG 345 × 150 del design)

struct LibChartModel {
    var grid: [(CGFloat, String)] = []
    var pts: [(CGFloat, CGFloat)] = []
    var xLabels: [String] = []
    var nowX: CGFloat = 330
    var label = ""
    /// Giorno e valore di ogni punto, per leggerlo con un tocco.
    var said: [String] = []

    /// Costruisce griglia e punti: 4 linee, una sotto i dati e una sopra (come nel design).
    static func make(values: [Double], dates: [String], steps: [Double], format: (Double) -> String, name: String, lastX: CGFloat = 318, nowX: CGFloat? = nil) -> LibChartModel {
        guard !values.isEmpty, values.count == dates.count else { return LibChartModel() }
        let lo = values.min()!, hi = values.max()!
        let step = steps.first { ceil(hi / $0 - 1e-9) - floor(lo / $0 + 1e-9) <= 2 } ?? steps.last!
        let bottom = floor(lo / step + 1e-9) * step - step
        let top = bottom + 3 * step
        func y(_ v: Double) -> CGFloat { CGFloat(110 - (v - bottom) / (3 * step) * 96) }
        var m = LibChartModel()
        m.grid = (0..<4).map { k in (CGFloat(14 + 32 * k), format(top - Double(k) * step)) }
        let n = values.count
        m.pts = values.enumerated().map { i, v in (n == 1 ? 192 : 66 + CGFloat(i) * (lastX - 66) / CGFloat(n - 1), y(v)) }
        let shown = n <= 5 ? Set(0..<n) : Set((0..<5).map { Int((Double($0) * Double(n - 1) / 4).rounded()) })
        m.xLabels = dates.enumerated().map { i, d in
            guard shown.contains(i) else { return "" }
            return i == 0 || i == n - 1 ? Fmt.date(d, .short) : String(Int(d.suffix(2)) ?? 0)
        }
        m.nowX = nowX ?? m.pts.last!.0
        m.said = zip(values, dates).map { "\(Fmt.date($1, .short)) · \(format($0))" }
        m.label = L10n.s(name) + ": " + zip(values, dates).map { String(localized: "\(format($0)) il \(Fmt.date($1, .medium))") }.joined(separator: ", ")
        return m
    }
}

struct LibChart: View {
    let model: LibChartModel
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Canvas { ctx, size in
            let s = size.width / 345
            func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            func line(_ a: CGPoint, _ b: CGPoint, _ c: Color, _ w: CGFloat = 1) {
                var p = Path(); p.move(to: a); p.addLine(to: b)
                ctx.stroke(p, with: .color(c), lineWidth: w * s)
            }
            func text(_ str: String, _ x: CGFloat, _ y: CGFloat, _ anchor: UnitPoint) {
                ctx.draw(Text(L10n.s(str)).font(.system(size: 14 * s)).monospacedDigit().foregroundColor(t.sub), at: P(x, y - 5), anchor: anchor)
            }
            for (y, l) in model.grid { line(P(46, y), P(340, y), t.rule); text(l, 0, y + 4, .leading) }
            var path = Path()
            for (i, p) in model.pts.enumerated() { i == 0 ? path.move(to: P(p.0, p.1)) : path.addLine(to: P(p.0, p.1)) }
            ctx.stroke(path, with: .color(t.libTrain), lineWidth: 2.5 * s)
            for (i, p) in model.pts.enumerated() {
                let r = 4 * s
                let c = Path(ellipseIn: CGRect(x: p.0 * s - r, y: p.1 * s - r, width: 2 * r, height: 2 * r))
                ctx.fill(c, with: .color(t.surface)); ctx.stroke(c, with: .color(t.libTrain), lineWidth: 2 * s)
                if i < model.xLabels.count, !model.xLabels[i].isEmpty {
                    text(model.xLabels[i], p.0, 144, .center)
                    line(P(p.0, 122), P(p.0, 128), t.edge)
                }
            }
            line(P(46, 125), P(340, 125), t.edge)
            line(P(model.nowX, 4), P(model.nowX, 125), t.ink, 2)
        }
        .drawnOnce()
        .overlay {
            GeometryReader { g in
                let s = g.size.width / 345
                ChartProbe(spots: zip(model.pts, model.said).map { ChartSpot(x: $0.0 * s, y: $0.1 * s, text: $1) })
            }
        }
        .aspectRatio(345 / 150, contentMode: .fit).frame(maxWidth: .infinity)
        .accessibilityElement().accessibilityLabel(L10n.s(model.label))
    }
}
