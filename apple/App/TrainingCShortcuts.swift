import SwiftUI

// Scorciatoie: il foglio del «+» di Allenamento. Ordine e voci in training.layout.* (gruppi quick e actions).

struct TrainingCShortcuts: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var arranging = TrainingDemoPrep.has("--arrange")
    @State private var weighing = false
    @State private var weight = ""
    @State private var error: String?

    private static let quick: [String: (String, String)] = [
        "weight": ("Peso", "scale"), "photo": ("Foto", "camera"), "measures": ("Misure", "ruler"), "history": ("Storico", "calendar"),
        "timer": ("Timer", "timer"), "stretch": ("Stretching", "body"), "run": ("Corsa", "flag"), "muscles": ("Muscoli", "person"),
    ]
    private static let actions: [String: (String, String, String)] = [
        "empty": ("Seduta libera", "Aggiungi gli esercizi mentre ti alleni", "plus"),
        "program": ("Nuova scheda", "Con la guida, da zero o da un file", "list"),
        "session": ("Nuova seduta nella scheda", "Aggiunge un giorno alla scheda attiva", "train"),
        "exercises": ("Esercizi", "Il catalogo", "search"),
        "import": ("Importa da un file", "Excel, CSV o JSON", "upload"),
    ]
    private static let actionNames = actions.mapValues(\.0).merging(["next": L10n.s("Prossima seduta")]) { a, _ in a }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let active = core.get("training.workout.active")
        LibSheet(title: "Scorciatoie", confirm: arranging ? L10n.s("Fatto") : L10n.s("Modifica"), onConfirm: { CraftMotion.run { arranging.toggle() } }, onCancel: close, cancel: "Chiudi") {
            if let error { Text(L10n.s(error)).taFont(15).foregroundStyle(t.sub).padding(.horizontal, 5) }
            if arranging {
                LibTitle(text: "In alto")
                CKLayoutEditor(group: "quick", names: Self.quick.mapValues(\.0))
                LibTitle(text: "Azioni")
                CKLayoutEditor(group: "actions", names: Self.actionNames)
            } else {
                let quick = core.get("training.layout.get", ["group": "quick"]).array.filter { $0["visible"].bool }.map { $0["id"].str }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(quick, id: \.self) { id in
                        if let q = Self.quick[id] {
                            Button { open(quick: id) } label: {
                                VStack(spacing: 6) {
                                    CraftIcon(name: q.1, size: 22).foregroundStyle(t.libTrain)
                                    Text(L10n.s(q.0)).taFont(13, .medium).lineLimit(1).minimumScaleFactor(0.8)
                                }
                                .frame(maxWidth: .infinity, minHeight: 76).background(RoundedRectangle(cornerRadius: 18).fill(t.surface)).contentShape(Rectangle())
                            }.buttonStyle(TAPressStyle()).foregroundStyle(t.ink)
                        }
                    }
                }
                ForEach(core.get("training.layout.get", ["group": "actions"]).array.filter { $0["visible"].bool }.map { $0["id"].str }, id: \.self) { id in
                    if id == "next" { next(active, t) } else if let x = Self.actions[id], id != "empty" || active.isNull {
                        LibCard(pad: libTight) { LibRows(items: [LibRowItem(id: id, lead: AnyView(LibGlyph(icon: x.2)), title: x.0, sub: x.1, chev: true, action: { run(id) })]) }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .alert("Peso di oggi", isPresented: $weighing) {
            TextField("kg", text: $weight)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
            Button("Salva") { saveWeight() }
            Button("Annulla", role: .cancel) {}
        } message: { Text("In chilogrammi.") }
    }

    /// La seduta che viene dopo, o quella in corso.
    @ViewBuilder private func next(_ active: J, _ t: CraftTheme) -> some View {
        let n = core.get("training.next")["day"]
        if !active.isNull || !n.isNull {
            LibCard(current: true) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(L10n.s(active.isNull ? L10n.s("Prossima") : L10n.s("In corso"))).taFont(13).foregroundStyle(t.libTrain)
                        Text(L10n.s(active.isNull ? n["name"].str : active["name"].str)).taFont(20, .semibold).tracking(-0.6)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Button { go(active.isNull ? "prima" : "seduta") } label: {
                        Text(L10n.s(active.isNull ? L10n.s("Inizia") : L10n.s("Riprendi"))).taFont(15, .semibold).foregroundStyle(t.onAction).padding(.horizontal, 18).frame(minHeight: 44)
                            .background(RoundedRectangle(cornerRadius: 14).fill(t.action))
                    }.buttonStyle(CraftPressStyle())
                }
            }
        }
    }

    private func close() { if router.sheet != nil { router.sheet = nil } else { router.back() } }
    /// Il foglio si chiude, poi si apre la schermata.
    private func go(_ screen: String) {
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { router.open(screen) }
    }
    private func open(quick id: String) {
        switch id {
        case "weight": weight = ""; weighing = true
        case "photo", "measures": go("misure")
        case "history": go("storico")
        case "run": go("corsa")
        case "muscles": go("muscoli")
        default: go(id)
        }
    }
    private func run(_ id: String) {
        switch id {
        case "empty":
            switch core.taTry("training.workout.start", ["name": L10n.s("Seduta libera")]) {
            case .success: go("seduta")
            case .failure(let e): error = e.message
            }
        case "program": go("nuovo")
        case "session":
            // Il programma attivo con un giorno in più; senza programma, si parte da uno nuovo.
            guard let p = core.get("training.programs.list").array.first(where: { $0["active"].bool })?["id"].int else { go("nuovo"); return }
            var d = LibDraft(core.get("training.programs.get", ["id": p]))
            // Le modifiche non salvate di questo programma restano: il giorno nuovo si aggiunge a quelle.
            let kept = core.taDraft(p)
            if !kept.isNull { let active = d.wasActive; d = LibDraft(kept); d.wasActive = active }
            let day = LibDraftDay(name: String(localized: "Seduta \(d.days.count + 1)"))
            d.days.append(day); d.open = day.id; d.perWeek += 1
            LibBridge.shared.draft = d
            go("anteprima")
        case "exercises":
            close()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { router.show("cerca") }
        default: go("importa")
        }
    }
    private func saveWeight() {
        guard let v = LibNum.parse(weight), v > 0 else { error = "Scrivi un peso, per esempio 70,5."; return }
        switch core.taTry("training.body.save", ["date": core.today, "kind": "weight", "value": v, "unit": "kg"]) {
        case .success: error = nil; close()
        case .failure(let e): error = e.message
        }
    }
}
