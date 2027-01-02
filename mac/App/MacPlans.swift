import SwiftUI

// La programmazione di un'area di Allenamento: seguirne una con «Annulla», il suo nome con il menu per cambiarla, la prossima
// seduta di cardio e mobilità, «Genera» e la domanda dopo una registrazione. L'editor è in MacPlanEditor.

@MainActor enum PlanFlow {
    /// Cambia programmazione, subito. I conflitti non fermano niente: li mostra l'avviso nel riquadro.
    @discardableResult static func follow(_ core: CoreStore, _ area: String, id: Int, name: String) -> Bool {
        guard let r = core.perform("plans.activate", ["id": id, "area": area, "date": core.today]) else { return false }
        offer(core, r["undo"], name); return true
    }
    /// Il piano di corsa finito riparte da capo, come copia: ciò che si è già corso resta com'è.
    static func restart(_ core: CoreStore) {
        if let r = core.perform("plans.restart_run", ["date": core.today]) { offer(core, r["undo"], PlanText.name(r)) }
    }
    static func offer(_ core: CoreStore, _ undo: J, _ name: String) {
        guard !undo.isNull else { return }
        UndoCenter.shared.close(core)
        UndoCenter.shared.offer(core, name: name, said: String(localized: "Ora segui «\(name)».")) { core.perform("plans.undo_activate", undo.dict) }
    }
    /// La proposta di allungare: si riscrivono tutte le sedute con il loro id, perché quelle che mancano verrebbero tolte.
    @discardableResult static func grow(_ core: CoreStore, _ plan: J, _ grow: J) -> Bool {
        let p = core.get("plans.get", ["id": plan["id"].int ?? 0])
        guard let field = grow["field"].string, let to = grow["to"].raw, !p["sessions"].array.isEmpty else { return false }
        let sessions = p["sessions"].array.map { s -> [String: Any] in
            var d: [String: Any] = ["id": s["id"].int ?? 0, "name": s["name"].str]
            if s["id"].int == grow["session_id"].int { d[field] = to }
            return d
        }
        return core.perform("plans.save", ["id": p["id"].int ?? 0, "area": p["area"].str, "name": p["name"].str, "sessions": sessions, "expected": p["revision"].str]) != nil
    }
}

@MainActor enum PlanText {
    /// I nomi proposti da WellCraft si leggono nella lingua dell'app; quelli scritti dalla persona restano com'erano.
    static func name(_ p: J) -> String { L10n.core(p["name"].str) }
    static let intents = [("easy", "Facile"), ("long", "Lunga"), ("hard", "Intensa")]
    static let week = ["lunedì", "martedì", "mercoledì", "giovedì", "venerdì", "sabato", "domenica"]
    static func facts(_ s: J, _ core: CoreStore) -> String {
        if let sport = s["sport"].string {
            var out = [L10n.s(CardioSport.of(sport).name)]
            if let m = s["target_m"].double, m > 0 { out.append(CardioText.mine(m, sport)) }
            if let t = s["target_s"].int, t > 0 { out.append(Fmt.duration(t)) }
            if let i = intents.first(where: { $0.0 == s["intent"].str }) { out.append(L10n.s(i.1).lowercased()) }
            return out.joined(separator: " · ")
        }
        let items = StretchItem.list(s["items"], catalog: []), total = items.reduce(0) { $0 + $1.total }
        return items.isEmpty ? "" : String(localized: "\(items.count) posizioni · \(stretchMinutes(total))")
    }
    static func days(_ s: J) -> String { s["weekdays"].array.compactMap(\.int).filter { (1...7).contains($0) }.map { L10n.s(week[$0 - 1]) }.joined(separator: ", ") }
}

// MARK: - Dopo una registrazione

/// «Era «Il lungo»?»: il legame con la seduta si scrive solo con un sì. Chi è partito dalla seduta è già legato, senza domande.
@MainActor final class PlanAsk: ObservableObject {
    static let shared = PlanAsk()
    struct Item { let area: String; let workout, session: Int; let name: String }
    @Published var item: Item?
    func saved(_ core: CoreStore, _ workout: Int, area: String, session: Int? = nil) {
        item = nil
        // L'attività è già salvata: un legame che non riesce non deve sembrare un salvataggio fallito.
        if let session, (try? core.run("plans.link", ["workout_id": workout, "session_id": session])) != nil { return }
        guard let r = try? core.read("plans.suggest", ["workout_id": workout]), let id = r["session"]["id"].int else { return }
        item = Item(area: area, workout: workout, session: id, name: PlanText.name(r["session"]))
    }
    func answer(_ core: CoreStore, _ yes: Bool) {
        guard let i = item else { return }
        if !yes || core.perform("plans.link", ["workout_id": i.workout, "session_id": i.session]) != nil { item = nil }
    }
}
struct PlanAskRow: View {
    let area: String
    var done: () -> Void = {}
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var ask = PlanAsk.shared
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if let i = ask.item, i.area == area {
            let t = CraftTheme(dark: scheme == .dark)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Era «\(i.name)»?").deskType(.body, .semibold)
                    Text("Se sì, la seduta risulta fatta.").deskType(.note).foregroundStyle(t.sub)
                }.fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("Sì") { ask.answer(core, true); if ask.item == nil { done() } }.buttonStyle(.deskPrimary).accessibilityLabel("Sì, era «\(i.name)»")
                    Button("No") { ask.answer(core, false); done() }.buttonStyle(.desk).accessibilityLabel("No, non era «\(i.name)»")
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(t.accent(.training).opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                .accessibilityElement(children: .contain)
        }
    }
}

// MARK: - Programmazione attiva

/// Il nome della programmazione che si segue e, se ce n'è più di una, il menu per cambiarla: un tocco e cambia.
struct PlanHead: View {
    let area: TrainArea
    /// Tutte quelle dell'area: {id, name, active}.
    let list: [J]
    var detail = ""
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), now = list.first { $0["active"].bool }
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let now { Text(verbatim: name(now)).deskType(.big, .semibold).tracking(-0.6).lineLimit(2).help(name(now)) }
                else { Text("Nessuna programmazione attiva").deskType(.body, .semibold) }
                if !detail.isEmpty { Text(verbatim: detail).deskType(.note).foregroundStyle(t.sub).monospacedDigit() }
            }.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if list.count > 1 {
                Menu {
                    ForEach(list) { p in
                        Toggle(isOn: Binding(get: { p["active"].bool }, set: { on in if on { follow(p) } })) { Text(verbatim: name(p)) }
                    }
                } label: { CraftIcon(name: "down", size: 14, said: L10n.s("Cambia programmazione")) }
                    .menuStyle(.button).buttonStyle(.desk).menuIndicator(.hidden).fixedSize()
            } else if now == nil, let only = list.first {
                Button("Segui") { follow(only) }.buttonStyle(.desk).accessibilityLabel("Segui «\(name(only))»")
            }
        }
    }
    private func name(_ p: J) -> String { area == .strength ? L10n.s(p["name"].str) : PlanText.name(p) }
    private func follow(_ p: J) { PlanFlow.follow(core, area.rawValue, id: p["id"].int ?? 0, name: name(p)) }
}
/// I conflitti ancora aperti e la settimana, da riaprire quando si vuole.
struct PlanFoot: View {
    let area: TrainArea
    /// Sul telefono «Usa come base» sta a destra, sulla stessa riga.
    var base: (() -> Void)?
    @State private var week = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WeekWarning(area: area.rawValue)
            if let base {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { mine; Spacer(minLength: 0); PlanBaseLink(run: base) }
                    VStack(alignment: .leading, spacing: 0) { mine; PlanBaseLink(run: base) }
                }
            } else { mine }
        }.sheet(isPresented: $week) { WeekPlanView(focus: area.rawValue).environment(\.deskPanelToken, nil).environment(\.deskSlot, nil) }
    }
    private var mine: some View { Button("La tua settimana") { week = true }.buttonStyle(.deskLink) }
}
private struct PlanBaseLink: View {
    let run: () -> Void
    var body: some View { Button("Usa come base", action: run).buttonStyle(.deskLink).accessibilityHint("Ne fa una copia da cambiare: questa resta com’è") }
}

/// Cardio e Mobilità: le sedute del giro, con quelle fatte.
struct PlanActiveTile: View {
    let area: TrainArea
    /// `plans.next` dell'area; vuoto senza una programmazione.
    let next: J
    let shown: Int?
    let cell: DeskCell
    let edit: () -> Void, base: () -> Void, write: () -> Void, pick: (Int) -> Void, all: () -> Void
    @EnvironmentObject private var core: CoreStore
    static func most(_ cell: DeskCell) -> Int { DeskTouch.least > 0 ? 8 : cell.tall ? 5 : 2 }
    var body: some View {
        let list = core.get("plans.list", ["area": area.rawValue]).array, sessions = next["sessions"].array, most = Self.most(cell)
        // Se non ci stanno tutte, quelle intorno alla prossima.
        let at = sessions.firstIndex { $0["id"].int == next["session"]["id"].int } ?? 0, from = max(0, min(at, sessions.count - most))
        DeskTile(icon: "doc", title: "Programmazione attiva", area: .training, action: next.isNull ? nil : ("Modifica", "Modifica la programmazione", edit)) {
            VStack(alignment: .leading, spacing: 10) {
                if list.isEmpty { DeskEmpty(text: "Nessuna programmazione. Generane una, o scrivila tu.", action: ("Scrivila tu", write)) }
                else { PlanHead(area: area, list: list) }
                if !sessions.isEmpty {
                    PlanSessionRows(sessions: Array(sessions.dropFirst(from).prefix(most)), next: next, shown: shown, pick: pick)
                    if sessions.count > most || DeskTouch.least == 0 {
                        DeskLinks {
                            if sessions.count > most { Button("Vedi tutto", action: all).buttonStyle(.deskLink).accessibilityLabel("Tutte le sedute") }
                            if DeskTouch.least == 0 { PlanBaseLink(run: base) }
                        }
                    }
                }
                PlanFoot(area: area, base: DeskTouch.least > 0 && !sessions.isEmpty ? base : nil)
            }
        }
    }
}
struct PlanSessionRows: View {
    let sessions: [J]
    let next: J
    let shown: Int?
    let pick: (Int) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), done = Set(next["done_ids"].array.compactMap(\.int))
        VStack(spacing: 0) {
            ForEach(Array(sessions.enumerated()), id: \.offset) { i, s in
                let id = s["id"].int ?? 0, made = done.contains(id), on = id == next["session"]["id"].int, name = PlanText.name(s)
                let days = PlanText.days(s), about = [PlanText.facts(s, core), days].filter { !$0.isEmpty }.joined(separator: " · ")
                if i > 0 { DeskLine() }
                Button { pick(id) } label: {
                    HStack(spacing: 10) {
                        CraftIcon(name: "tick", size: 16).foregroundStyle(t.accent(.training)).opacity(made ? 1 : 0).frame(width: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: name).deskType(.body, on ? .semibold : .medium).foregroundStyle(made ? t.sub : t.ink).deskLines(1)
                            if !about.isEmpty { Text(verbatim: about).deskType(.note).foregroundStyle(t.sub).monospacedDigit().deskLines(1) }
                        }
                        Spacer(minLength: 6)
                        if on { Text("prossima").deskType(.note).foregroundStyle(t.accent(.training)).fixedSize() }
                    }.padding(.vertical, 6).padding(.horizontal, 6).background(t.ink.opacity(id == shown ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 8)).padding(.horizontal, -6).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle(scale: 1)).frame(minHeight: DeskTouch.least).help(name)
                    .accessibilityLabel(String(localized: "Mostra \(name)"))
                    .accessibilityValue([made ? L10n.s("fatta") : L10n.s("da fare"), on ? L10n.s("prossima") : "", about].filter { !$0.isEmpty }.joined(separator: ", "))
                    .accessibilityAddTraits(id == shown ? .isSelected : [])
            }
        }
    }
}

// MARK: - Prossima seduta

/// La seduta che viene dopo, in Cardio e in Mobilità. Scegliendone un'altra cambia solo ciò che si fa adesso: il giro resta quello.
struct PlanNextTile: View {
    let area: TrainArea
    /// `plans.next`: vuoto senza programmazione; nessuno se non si è letto.
    let next: J?
    @Binding var picked: Int?
    /// Un timer è già acceso: non se ne comincia un altro.
    var busy = false
    let cell: DeskCell
    /// La seduta da cominciare o da registrare; senza programmazione, nessuna.
    let start: (J?) -> Void
    let choose: () -> Void, generate: () -> Void
    #if os(iOS)
    @EnvironmentObject private var router: CraftRouter
    #endif
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    /// L'ultima proposta di allungare a cui si è detto di no: non torna uguale.
    @AppStorage("desk.programmi.no") private var no = ""

    static func session(_ n: J, _ picked: Int?) -> J { n["sessions"].array.first { $0["id"].int == picked } ?? n["session"] }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), n = next ?? J(nil), s = Self.session(n, picked), other = !s.isNull && s["id"].int != n["session"]["id"].int
        let choice: (title: String, spoken: String, run: () -> Void)? = other ? ("Torna alla prossima", "Torna alla prossima", { picked = nil })
            : n["sessions"].array.count > 1 ? ("Scegli un’altra", "Scegli un’altra seduta", choose) : nil
        DeskTile(icon: area.icon, title: "Prossima seduta", area: .training, action: choice) {
            VStack(alignment: .leading, spacing: 12) {
                PlanAskRow(area: area.rawValue)
                if next == nil { DeskEmpty(text: "Non sono riuscito a leggere la programmazione.", action: ("Riprova", { core.refresh() })) }
                else if n.isNull { nothing(t) }
                else if s.isNull { finished(n, t) }
                else { session(s, n, other, t) }
            }
        }
    }

    private func nothing(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Con una programmazione qui trovi ogni volta la seduta da fare.").deskType(.body).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            primary(area == .mobility ? "Inizia una sequenza" : "Registra", spoken: area == .mobility ? L10n.s("Inizia una sequenza") : L10n.s("Registra un’attività di cardio")) { start(nil) }
            gps
        }
    }
    /// Il piano di corsa non si ripete da solo: a che cosa fare dopo ci pensa la persona.
    private func finished(_ n: J, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Hai finito «\(PlanText.name(n["plan"]))»").deskType(.big, .semibold).tracking(-0.6)
                Text("Puoi ricominciarlo da capo o farne uno nuovo.").deskType(.note).foregroundStyle(t.sub)
            }.fixedSize(horizontal: false, vertical: true)
            primary("Ricomincia il piano", spoken: L10n.s("Ricomincia il piano")) { PlanFlow.restart(core) }
            Button(action: generate) { Text("Genera una nuova programmazione").frame(maxWidth: .infinity) }.buttonStyle(DeskButtonStyle(kind: .normal, tall: true))
            gps
        }
    }
    private func session(_ s: J, _ n: J, _ other: Bool, _ t: CraftTheme) -> some View {
        let name = PlanText.name(s), items = StretchItem.list(s["items"], catalog: stretchCatalog(core)), run = s["sport"].str == "run"
        let gpsRun = DeskTouch.least > 0 && run, word = area == .mobility || gpsRun ? "Inizia" : "Registra"
        let grow = n["grow"], key = "\(n["plan"]["id"].int ?? 0)-\(grow["session_id"].int ?? 0)-\(grow["to"].str)"
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                if let f = items.first { StretchFigureView(name: f.name, zone: f.zone, size: 64).accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: 3) {
                    if n["today"].bool, !other { Text("Oggi").deskType(.note, .semibold).foregroundStyle(t.accent(.training)) }
                    Text(verbatim: name).deskType(.big, .semibold).tracking(-0.6).lineLimit(3)
                    Text(verbatim: PlanText.facts(s, core)).deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                }.fixedSize(horizontal: false, vertical: true)
            }.accessibilityElement(children: .combine)
            if let note = s["note"].string, !note.isEmpty { Text(verbatim: L10n.core(note)).deskType(.body).fixedSize(horizontal: false, vertical: true) }
            if !items.isEmpty { Text(verbatim: items.map { L10n.s($0.name) }.joined(separator: ", ")).deskType(.note).foregroundStyle(t.sub).lineLimit(4).fixedSize(horizontal: false, vertical: true) }
            if !grow.isNull, no != key, !other { stretch(n, grow, key, t) }
            primary(word, spoken: "\(L10n.s(word)), \(name)") { start(s) }.disabled(busy)
            if !run { gps }
        }
    }
    private func stretch(_ n: J, _ grow: J, _ key: String, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: L10n.core(grow["text"].str)).deskType(.body, .medium).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Sì, allunga") { PlanFlow.grow(core, n["plan"], grow) }.buttonStyle(.deskPrimary)
                Button("Lascia così") { no = key }.buttonStyle(.desk)
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(t.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 14)).accessibilityElement(children: .contain)
    }
    private func primary(_ title: String, spoken: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Text(L10n.s(title)).frame(maxWidth: .infinity) }.buttonStyle(DeskButtonStyle(kind: .primary, tall: true)).accessibilityLabel(spoken)
    }
    /// Sul telefono la corsa libera parte da qui, anche quando la seduta è un'altra.
    @ViewBuilder private var gps: some View {
        #if os(iOS)
        if area == .cardio, TrainAreas.on(core, CardioSport.of("run")) {
            Button { TrainingRuntime.shared.runSession = nil; router.open("corsa", area: .training) } label: { Text("Corsa con GPS").frame(maxWidth: .infinity) }.buttonStyle(DeskButtonStyle(kind: .normal, tall: true))
        }
        #endif
    }
}

/// Le sedute fra cui scegliere quella da fare adesso.
struct PlanChooseSheet: View {
    let next: J
    let shown: Int?
    let pick: (Int) -> Void, close: () -> Void
    var body: some View {
        MacTrainingListSheet(title: L10n.s("Quale fai adesso?"), close: close) {
            Text("Vale per questa volta: l’ordine della programmazione non cambia.").deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
            PlanSessionRows(sessions: next["sessions"].array, next: next, shown: shown, pick: pick)
        }
    }
}

// MARK: - Genera

struct PlanGenerateTile: View {
    let area: TrainArea
    let cell: DeskCell
    let run: () -> Void
    var write: (() -> Void)?
    private var text: String {
        switch area {
        case .strength: return "Obiettivo, giorni e attrezzi: rispondi a poche domande e la scheda è pronta, da cambiare come vuoi."
        case .mobility: return "Scegli le zone e il tempo che hai: le sequenze le prepara WellCraft."
        default: return "Scegli attività e volte: la settimana si adatta alla tua pesistica."
        }
    }
    /// Le figure che l'app ha già, quelle che dicono di che allenamento si parla.
    private var figures: [FigureView] {
        switch area {
        case .strength: return [FigureView(name: "Squat", muscle: "Quadricipiti"), FigureView(name: "Panca piana", muscle: "Petto"), FigureView(name: "Lat machine", muscle: "Schiena")]
        case .mobility: return [FigureView(stretch: "Cane a testa in giù"), FigureView(stretch: "Fianco in affondo"), FigureView(stretch: "Farfalla")]
        default: return [FigureView(name: "Tapis roulant", muscle: "Altro"), FigureView(name: "Cyclette", muscle: "Altro"), FigureView(name: "Vogatore", muscle: "Altro")]
        }
    }
    private var drawing: some View {
        let t = CraftTheme(dark: scheme == .dark)
        return HStack(spacing: 6) { ForEach(Array(figures.enumerated()), id: \.offset) { _, f in f.frame(width: 72, height: 60) } }
            .padding(.horizontal, 12).padding(.vertical, 8).background(t.accent(.training).opacity(t.dark ? 0.18 : 0.10), in: RoundedRectangle(cornerRadius: 16)).accessibilityHidden(true)
    }
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let wide = cell.inside > 620, beside = cell.inside > 480, inner = beside ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 12)), shape = wide ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
        DeskTile(icon: "plus", title: "Nuova programmazione", area: .training) {
            shape {
                inner {
                    drawing
                    Text(L10n.s(text)).deskType(.body).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                DeskLinks {
                    Button("Genera una nuova programmazione", action: run).buttonStyle(.deskPrimary)
                    if let write { Button("Scrivila tu", action: write).buttonStyle(.deskLink).accessibilityLabel("Scrivi tu una programmazione") }
                }
            }
        }
    }
}
extension Array where Element == DeskWidget {
    /// Senza una programmazione «Genera» sale al primo posto. Vale per chi non ha mai spostato niente: una disposizione salvata resta sua.
    func generateFirst(_ on: Bool) -> [DeskWidget] { on ? filter { $0.id == "genera" } + filter { $0.id != "genera" } : self }
}
