import SwiftUI

// Scrivere o cambiare a mano una programmazione di cardio o di mobilità. Lo stesso modulo per una nuova, per una copia
// («Usa come base») e per il piano di corsa, che ha solo nome, distanza, durata e nota.

struct PlanEdit: Identifiable, Equatable {
    struct Row: Identifiable, Equatable {
        let id = UUID()
        /// L'id nell'archivio; una seduta nuova non ce l'ha ancora.
        var saved: Int?
        var name = "", sport = "run", intent = "", far = "", time = "", note = ""
        var items: [StretchItem] = []
        var days: [Int] = []
        /// Com'era nell'archivio: un valore non toccato torna con tutte le sue cifre.
        var was = J(nil)
    }
    let id = UUID()
    /// Quella che si cambia; 0 è il piano di corsa. Nessuna: è nuova.
    var plan: Int?
    let area: String
    var name = "", was = ""
    var answers = J(nil)
    var rows: [Row] = []
    /// Aperta da «Usa come base»: l'editor lo dice.
    var copied = false
    var legacy: Bool { plan == 0 }
    /// Com'era nell'archivio quando si è aperta: salvando, si vede se intanto è cambiata altrove.
    var read = ""
    /// La stessa cosa detta dal nucleo, che la ricontrolla mentre scrive.
    var revision = ""
    static let changed = "Questa programmazione è cambiata altrove dopo che l’hai aperta: non è stato salvato nulla. Chiudi e riaprila per vedere com’è ora."
    /// Solo ciò che il salvataggio riscrive.
    static func mark(_ p: J) -> String {
        CoreStore.shape([p["name"].raw ?? NSNull(), p["sessions"].array.map { s in ["id", "name", "sport", "intent", "target_m", "target_s", "note", "items", "weekdays"].map { s[$0].raw ?? NSNull() } }])
    }

    static func empty(_ area: String) -> PlanEdit { PlanEdit(area: area, rows: [Row()]) }
    /// Da `plans.get`, con il suo id, o da `plans.base`, senza.
    @MainActor static func of(_ p: J, plan: Int?, _ core: CoreStore) -> PlanEdit {
        var d = PlanEdit(plan: plan, area: p["area"].str)
        d.copied = plan == nil; d.read = mark(p); d.revision = p["revision"].str
        d.name = PlanText.name(p); d.was = p["name"].str; d.answers = p["answers"]
        let cat = stretchCatalog(core)
        d.rows = p["sessions"].array.map { s in
            var r = Row()
            r.saved = plan == nil ? nil : s["id"].int; r.name = PlanText.name(s); r.sport = s["sport"].string ?? "run"; r.intent = s["intent"].str; r.note = s["note"].str; r.was = s
            r.far = s["target_m"].double.map { Fmt.typed($0 / unit(r.sport, core), digits: 3) } ?? ""
            r.time = s["target_s"].double.map { Fmt.typed($0 / 60, digits: 2) } ?? ""
            r.items = StretchItem.list(s["items"], catalog: cat); r.days = s["weekdays"].array.compactMap(\.int)
            return r
        }
        return d
    }
    @MainActor static func unit(_ sport: String, _ core: CoreStore) -> Double { CardioSport.of(sport).distance == .short ? 1 : CardioText.miles(core) ? CardioText.mile : 1000 }

    /// Che cosa manca, seduta per seduta: si dice solo quando c'è.
    func problem(_ r: Row) -> String? {
        if r.name.trimmingCharacters(in: .whitespaces).isEmpty { return "Dai un nome alla seduta." }
        if area == "mobility" { return r.items.isEmpty ? "Aggiungi almeno una posizione." : nil }
        if CardioSport.of(r.sport).distance != .none, wrong(r.far) { return "Controlla la distanza." }
        // I limiti del nucleo, prima di fare i conti: un numero enorme fermerebbe WellCraft.
        if (Fmt.read(r.time) ?? 0) > (legacy ? 600 : 1440) { return legacy ? "La durata va da 1 a 600 minuti." : "La durata va da 1 minuto a 24 ore." }
        return wrong(r.time) ? "Scrivi la durata in minuti, per esempio 45." : nil
    }
    private func wrong(_ t: String) -> Bool { !t.trimmingCharacters(in: .whitespaces).isEmpty && !(Fmt.read(t).map { $0 > 0 } ?? false) }
    var complete: Bool { (legacy || !name.trimmingCharacters(in: .whitespaces).isEmpty) && !rows.isEmpty && rows.allSatisfy { problem($0) == nil } }

    @MainActor func args(_ core: CoreStore) -> [String: Any] {
        let list = rows.map { r -> [String: Any] in
            var d: [String: Any] = ["name": r.name == PlanText.name(r.was) ? r.was["name"].str : r.name, "note": r.note]
            if let id = r.saved { d["id"] = id }
            if !legacy { d["weekdays"] = r.days }
            if area == "mobility" { d["items"] = r.items.map(\.dict); return d }
            if !legacy { d["sport"] = r.sport; d["intent"] = r.intent.isEmpty ? NSNull() : r.intent as Any }
            let same = r.was["sport"].string ?? "run" == r.sport, unit = Self.unit(r.sport, core)
            if CardioSport.of(r.sport).distance != .none {
                d["target_m"] = Fmt.read(r.far, was: same ? r.was["target_m"].double.map { $0 / unit } : nil, digits: 3, thousands: CardioSport.of(r.sport).distance == .short).map { ($0 * unit * 10).rounded() / 10 } as Any? ?? NSNull()
            } else if !same { d["target_m"] = NSNull() }
            d["target_s"] = Fmt.read(r.time, was: r.was["target_s"].double.map { $0 / 60 }).map { Int(($0 * 60).rounded()) } as Any? ?? NSNull()
            return d
        }
        if legacy { return ["sessions": list] }
        var a: [String: Any] = ["area": area, "name": name == L10n.core(was) && !was.isEmpty ? was : name, "sessions": list, "date": core.today]
        if let plan { a["id"] = plan } else if !answers.isNull { a["answers"] = answers.raw }
        return a
    }
}

struct PlanEditorSheet: View {
    @State var draft: PlanEdit
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    /// La seduta a cui si aggiungono posizioni.
    @State private var adding: PlanEdit.Row?
    @State private var asking = false

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.s(draft.plan == nil ? "Nuova programmazione" : "Modifica la programmazione")).deskType(.big, .semibold).tracking(-0.6).accessibilityAddTraits(.isHeader).padding(.bottom, draft.copied ? 4 : 12)
            if draft.copied { Text("Parti da questa per crearne una nuova. Quella di oggi non cambia.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true).padding(.bottom, 12) }
            DeskScrollOnMac(high: 620) {
                VStack(alignment: .leading, spacing: 14) {
                    if !draft.legacy { TextField("Nome", text: $draft.name, prompt: Text("Per esempio Primavera")).textFieldStyle(DeskFieldStyle()).deskRow("Nome") }
                    ForEach($draft.rows) { $r in
                        let i = draft.rows.firstIndex { $0.id == r.id } ?? 0
                        PlanEditorRow(row: $r, area: draft.area, legacy: draft.legacy, problem: draft.problem(r), add: { adding = r }) { menu(i, r) }
                    }
                    Button("Aggiungi una seduta") { withAnimation(DeskMotion.reflow) { draft.rows.append(next()) } }.buttonStyle(.desk).disabled(draft.rows.count >= 100)
                }.padding(.vertical, 2)
            }
            footer(t).padding(.top, 14)
        }
        .foregroundStyle(t.ink).deskDraft(draft).deskSheet(width: 640, pad: 24, inside: 760)
        .sheet(item: $adding) { r in
            StretchPickerSheet(chosen: Set(r.items.map(\.key))) { new in
                if let i = draft.rows.firstIndex(where: { $0.id == r.id }) { draft.rows[i].items += new }
                adding = nil
            } cancel: { adding = nil }
        }
        .confirmationDialog(String(localized: "Eliminare «\(draft.name)»?"), isPresented: $asking, titleVisibility: .visible) {
            Button("Elimina", role: .destructive) { if let id = draft.plan, UndoCenter.shared.remove(core, "plans.delete", ["id": id], name: draft.name) { close() } }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Le attività già registrate restano nello Storico.") }
    }
    /// Una seduta nuova parte dallo sport di quella prima.
    private func next() -> PlanEdit.Row { var r = PlanEdit.Row(); r.sport = draft.rows.last?.sport ?? "run"; return r }

    @ViewBuilder private func menu(_ i: Int, _ r: PlanEdit.Row) -> some View {
        if draft.rows.count > 1 {
            DeskMoreMenu(of: r.name.isEmpty ? String(localized: "Seduta \(i + 1)") : r.name) {
                Button("Sposta su") { move(i, -1) }.disabled(i == 0)
                Button("Sposta giù") { move(i, 1) }.disabled(i == draft.rows.count - 1)
                Button("Togli", role: .destructive) { withAnimation(DeskMotion.reflow) { draft.rows.removeAll { $0.id == r.id } } }
            }
        }
    }
    private func move(_ i: Int, _ d: Int) {
        guard draft.rows.indices.contains(i), draft.rows.indices.contains(i + d) else { return }
        withAnimation(DeskMotion.reflow) { draft.rows.swapAt(i, i + d) }
    }
    private func footer(_ t: CraftTheme) -> some View {
        DeskLinks(spacing: 10) {
            if let id = draft.plan, id != 0 { Button("Elimina", role: .destructive) { asking = true }.buttonStyle(.deskLink) }
            if DeskTouch.least == 0 { Spacer(minLength: 0) }
            Button("Annulla", action: close).buttonStyle(.desk).deskCancel()
            if draft.plan == nil {
                Button("Salva") { save(false) }.buttonStyle(.desk).disabled(!draft.complete)
                Button("Salva e attiva") { save(true) }.buttonStyle(.deskPrimary).disabled(!draft.complete)
            } else { Button("Salva") { save(false) }.buttonStyle(.deskPrimary).disabled(!draft.complete) }
        }
    }
    private func save(_ follow: Bool) {
        var a = draft.args(core)
        if follow { a["activate"] = true }
        // Il salvataggio sostituisce tutte le sedute: quelle aggiunte intanto da un'altra finestra, dal telefono o dall'IA sparirebbero.
        if draft.plan != nil { a["expected"] = draft.revision }
        // Se non riesce il motivo è già a schermo, e ciò che si è scritto resta.
        guard let r = core.perform(draft.legacy ? "training.run.plan.save" : "plans.save", a) else { return }
        if follow { PlanFlow.offer(core, r["undo"], draft.name) }
        close()
    }
}

private struct PlanEditorRow<Actions: View>: View {
    @Binding var row: PlanEdit.Row
    let area: String
    let legacy: Bool
    let problem: String?
    let add: () -> Void
    @ViewBuilder let menu: Actions
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField("Nome della seduta", text: $row.name, prompt: Text("Nome della seduta")).textFieldStyle(DeskFieldStyle()).accessibilityLabel("Nome della seduta")
                menu
            }
            if area == "mobility" { positions(t) } else { cardio }
            if !legacy {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Giorni, se vuoi").deskType(.note).foregroundStyle(t.sub)
                    PlanDays(days: $row.days)
                }
            }
            TextField("Nota", text: $row.note, prompt: Text("Nota, se vuoi"), axis: .vertical).textFieldStyle(DeskFieldStyle()).lineLimit(1...4).accessibilityLabel("Nota")
            if let problem { Text(L10n.s(problem)).deskType(.note).foregroundStyle(t.sub) }
        }.padding(14).background(t.background, in: RoundedRectangle(cornerRadius: 16)).accessibilityElement(children: .contain)
    }
    @ViewBuilder private var cardio: some View {
        let sport = CardioSport.of(row.sport)
        if !legacy {
            Picker("Sport", selection: $row.sport) { ForEach(CardioSport.all) { Text(L10n.s($0.name)).tag($0.id) } }.deskRow("Sport", menu: true)
                .onChange(of: row.sport) { old, now in if CardioSport.of(old).distance != CardioSport.of(now).distance { row.far = "" } }
            Picker("Tipo", selection: $row.intent) { Text("Non detto").tag(""); ForEach(PlanText.intents, id: \.0) { Text(L10n.s($0.1)).tag($0.0) } }.deskRow("Tipo", menu: true)
        }
        if sport.distance != .none { number(sport.distance == .short ? "Distanza (m)" : CardioText.miles(core) ? "Distanza (miglia)" : "Distanza (km)", $row.far) }
        number("Durata (minuti)", $row.time)
    }
    private func number(_ title: String, _ value: Binding<String>) -> some View {
        TextField(L10n.s(title), text: value, prompt: Text(verbatim: "")).textFieldStyle(DeskFieldStyle()).frame(maxWidth: 140)
            #if os(iOS)
            .keyboardType(.decimalPad)
            #endif
            .deskRow(title)
    }
    private func positions(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach($row.items) { $i in
                HStack(spacing: 10) {
                    StretchFigureView(name: i.name, zone: i.zone, size: 40).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L10n.s(i.name)).deskType(.body, .medium).lineLimit(2)
                        if i.perSide > 1 { Text("per lato").deskType(.note).foregroundStyle(t.sub) }
                    }
                    Spacer(minLength: 4)
                    StretchStepper(value: $i.seconds, label: L10n.s(i.name))
                    Button { row.items.removeAll { $0.id == i.id } } label: { CraftIcon(name: "close", size: 16) }.buttonStyle(.deskIcon).accessibilityLabel("Togli \(L10n.s(i.name))")
                }.frame(minHeight: 50)
                DeskLine()
            }
            Button("Aggiungi posizioni", action: add).buttonStyle(.desk).padding(.top, 10)
        }
    }
}

/// I giorni della settimana, facoltativi: 1 è lunedì.
struct PlanDays: View {
    @Binding var days: [Int]
    var body: some View {
        let initials = L10n.weekdayInitials
        LibFlow(spacing: 6) {
            ForEach(1...7, id: \.self) { d in
                Toggle(isOn: Binding(get: { days.contains(d) }, set: { on in days = on ? (days.filter { $0 != d } + [d]).sorted() : days.filter { $0 != d } })) { Text(verbatim: initials[d - 1]) }
                    .toggleStyle(DeskChip()).frame(minHeight: DeskTouch.least).accessibilityLabel(Text(verbatim: L10n.s(PlanText.week[d - 1])))
            }
        }.accessibilityElement(children: .contain).accessibilityLabel("Giorni della settimana")
    }
}
