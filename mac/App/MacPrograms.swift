import SwiftUI

// Editor da scrivania di schede e programmi. Lavora sul JSON di `training.programs.get` e lo salva con
// `training.programs.save`: stessi comandi del nucleo che usano telefono e MCP, nessuna logica nuova qui.

struct MacProgramsEditor: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    @State private var selected: String?
    @State private var draft: [String: Any]?
    @State private var dirty = false
    /// La scheda com'era nell'archivio all'ultima lettura: se cambia, un altro dispositivo (o l'IA) l'ha modificata.
    @State private var loaded: [String: Any]?
    @State private var message: String?
    @State private var pickerDay: Int?
    /// Esercizio di cui si vedono nota e settimane («giorno-posizione»).
    @State private var detail: String?
    @State private var pendingSelection: String??
    @State private var confirmDelete = false
    @State private var pendingNew = false
    @State private var sheet: ProgramSheet?
    @State private var undoStack: [[String: Any]] = []
    @State private var redoStack: [[String: Any]] = []
    @State private var lastPush = Date.distantPast
    @State private var picked: Set<String> = []
    @State private var editorW: CGFloat = 800
    @State private var bulkOpen = false
    @State private var bulkSets: Int?
    @State private var bulkMin: Int?
    @State private var bulkMax: Int?
    @State private var bulkRir: Int?
    @State private var bulkRest: Int?
    @State private var bulkLoadDelta: Double?
    private enum ProgramSheet: String, Identifiable { case guide, questions, importFile; var id: String { rawValue } }

    private static let gap: CGFloat = 8
    /// Con pochi programmi l'elenco laterale è spazio sprecato: si sceglie da un menu nella barra degli strumenti.
    private static let fewPrograms = 3
    private static let keys = ["name", "sets", "reps_min", "reps_max", "rir", "rest_s"]
    private static let columns: [(title: String, width: CGFloat, leading: Bool)] = [
        ("Esercizio", 170, true), ("Serie", 56, false), (L10n.s("Rip. min"), 62, false), (L10n.s("Rip. max"), 62, false),
        ("RIR", 50, false), ("Pausa (s)", 72, false), ("Carico (kg)", 80, false), ("", 104, false),
    ]
    private var programs: [J] { core.get("training.programs.list").array }
    private var draftID: Int? { draft?["id"] as? Int }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(spacing: 0) {
            if programs.count > Self.fewPrograms { list(t).frame(width: 236) }
            Group {
                if draft != nil { editor(t) }
                else { MacEmptyState(icon: "list.bullet.rectangle", title: "Scegli una scheda", text: "Seleziona una scheda a sinistra, oppure creane una nuova con ⇧⌘N.", note: "Editor") }
            }.frame(maxWidth: .infinity)
            .deskBelow(item: $sheet, title: "Schede", instead: true) { which in
                switch which {
                case .guide, .questions:
                    MacProgramGuide(guided: which == .questions, onDraft: { d in
                        sheet = nil; selected = nil; loaded = nil; undoStack = []; redoStack = []; picked = []
                        draft = d; dirty = true; message = Self.fresh
                    }, onFile: { sheet = .importFile }, cancel: { sheet = nil })
                case .importFile:
                    MacImportSheet(done: { id in sheet = nil; if let id { open(String(id)) } })
                }
            }
        }
        .background(MacStyle.window)
        .deskBar(lead: { barLead }, trail: { barTrail })
        .onChange(of: nav.openProgram) { _, _ in openRequested() }
        .onDisappear { keepDraft() }
        .onReceive(NotificationCenter.default.publisher(for: DeskQuit.name)) { _ in keepDraft() }
        .onAppear { resumeDraft(); openRequested(); newRequested(); if selected == nil, draft == nil, let first = programs.first(where: { $0["active"].bool }) ?? programs.first { open(first.id) } }
        .onChange(of: nav.newProgramRequest) { _, _ in newRequested() }
        .onChange(of: core.revision) { _, _ in changedElsewhere() }
        .confirmationDialog("Ci sono modifiche non salvate.", isPresented: Binding(get: { pendingSelection != nil }, set: { if !$0 { pendingSelection = nil } })) {
            Button("Salva e continua") { if save() { apply(pendingSelection ?? nil) }; pendingSelection = nil }
            Button("Scarta le modifiche", role: .destructive) { apply(pendingSelection ?? nil); pendingSelection = nil }
            Button("Annulla", role: .cancel) { pendingSelection = nil }
        }
        .confirmationDialog("Ci sono modifiche non salvate.", isPresented: $pendingNew) {
            Button("Salva e continua") { if save() { guide() } }
            Button("Scarta le modifiche", role: .destructive) { if let selected { open(selected) } else { apply(nil) }; guide() }
            Button("Annulla", role: .cancel) { nav.programGuide = false }
        }
        .confirmationDialog("Eliminare la scheda?", isPresented: $confirmDelete) {
            Button("Elimina", role: .destructive) { deleteCurrent() }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Lo storico delle sedute già fatte resta.") }
    }

    // MARK: elenco
    private func list(_ t: CraftTheme) -> some View {
        List(selection: Binding(get: { selected }, set: { choose($0) })) {
            ForEach(programs) { p in
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s(p["name"].str)).deskType(.body, .medium).lineLimit(2)
                    Text((p["days"].int == 1 ? L10n.s("1 giorno") : String(localized: "\(p["days"].int ?? 0) giorni")) + (p["active"].bool ? L10n.s(" · attiva") : "")).deskType(.note).foregroundStyle(DeskSub())
                }.deskSelected(selected == p.id).tag(p.id)
            }
        }.deskList()
    }

    // MARK: editor
    private func editor(_ t: CraftTheme) -> some View {
        let days = (draft?["days"] as? [[String: Any]]) ?? []
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Nome della scheda", text: strBinding(\.self, key: "name")).accessibilityLabel("Nome della scheda").textFieldStyle(.plain).deskType(.big, .semibold)
                    Text(L10n.s(summary(days))).deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                    AIWrittenMark(by: draft?["written_by"] as? String)
                    if let message { Text(L10n.s(message)).deskType(.note, .medium).foregroundStyle(message == "Salvato" ? t.accent(.nutrition) : message == Self.fresh || message == Self.kept ? t.sub : t.color(0xB3261E, 0xF2B8B5)) }
                }
                schemeCard(days, t)
                if !picked.isEmpty { bulkBar(t) }
                ForEach(0..<days.count, id: \.self) { d in dayCard(d, days[d], t) }
                Button { addDay() } label: { Label("Aggiungi un giorno", systemImage: "plus") }.buttonStyle(.desk).controlSize(.large)
            }.background(GeometryReader { g in Color.clear.onAppear { editorW = g.size.width }.onChange(of: g.size.width) { _, w in editorW = w } })
            .padding(.horizontal, 16).padding(.vertical, 24).frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    /// La colonna dell'esercizio prende lo spazio che resta, così la tabella arriva al bordo della scheda.
    private var nameWidth: CGFloat { max(Self.columns[0].width, editorW - 32 - Self.columns.dropFirst().reduce(0) { $0 + $1.width } - Self.gap * 7 - 4) }

    private func bulkBar(_ t: CraftTheme) -> some View {
        HStack(spacing: 12) {
            Text("\(picked.count) esercizi selezionati").deskType(.body, .medium)
            Button("Modifica in blocco…") { bulkSets = nil; bulkMin = nil; bulkMax = nil; bulkRir = nil; bulkRest = nil; bulkLoadDelta = nil; bulkOpen = true }
            Button("Togli dalla scheda", role: .destructive) { removePicked() }
            Spacer()
            Button("Deseleziona") { picked = [] }
        }.padding(12).background(t.accent(.training).opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        .deskBelow(isPresented: $bulkOpen, title: "Modifica in blocco") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Modifica in blocco").deskType(.head, .semibold)
                Text("Vale per \(picked.count) esercizi. I campi vuoti restano com'erano.").deskType(.note).foregroundStyle(DeskSub())
                DeskForm {
                    TextField("Serie", value: $bulkSets, format: .number, prompt: Text("")).deskRow("Serie")
                    TextField("Ripetizioni minime", value: $bulkMin, format: .number, prompt: Text("")).deskRow("Ripetizioni minime")
                    TextField("Ripetizioni massime", value: $bulkMax, format: .number, prompt: Text("")).deskRow("Ripetizioni massime")
                    TextField("RIR", value: $bulkRir, format: .number, prompt: Text("")).deskRow("RIR")
                    TextField("Pausa (s)", value: $bulkRest, format: .number, prompt: Text("")).deskRow("Pausa (s)")
                    TextField("Carico: aggiungi o togli (kg)", value: $bulkLoadDelta, format: .number, prompt: Text("")).deskRow("Carico: aggiungi o togli (kg)")
                }
                HStack { Spacer(); Button("Annulla") { bulkOpen = false }.deskCancel(); Button("Applica", action: applyBulk).buttonStyle(.deskPrimary).keyboardShortcut(.defaultAction) }
            }.deskSheet(width: 420, pad: 24)
        }
    }

    private func schemeCard(_ days: [[String: Any]], _ t: CraftTheme) -> some View {
        let scheme = draft?["rep_scheme"] as? String ?? "fixed"
        let deload = (draft?["deload"] as? Bool) ?? ((draft?["deload"] as? Int) == 1)
        let first = days.flatMap { ($0["exercises"] as? [[String: Any]]) ?? [] }.first
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Settimane").deskType(.head, .semibold); Spacer()
                DeskPick { Picker("Schema", selection: Binding(get: { scheme }, set: { v in edit { $0["rep_scheme"] = v } })) {
                    Text("Fisso").tag("fixed"); Text("Lineare").tag("linear"); Text("Ondulato").tag("undulating")
                } }
                Toggle("Scarico", isOn: Binding(get: { deload }, set: { v in edit { $0["deload"] = v } })).toggleStyle(DeskCheck())
            }
            if scheme != "fixed" || deload || first?["weeks"] is [Any], let f = first {
                MacWeeksTable(scheme: scheme, deload: deload, sets: f["sets"] as? Int ?? 3, repsMin: f["reps_min"] as? Int ?? 8, repsMax: f["reps_max"] as? Int ?? 10, rir: f["rir"] as? Int ?? 2, more: weekArgs(f))
                Text("Valori calcolati dal nucleo sul primo esercizio della scheda.").deskType(.note).foregroundStyle(t.sub)
            } else { Text("Con lo schema fisso le serie e le ripetizioni sono quelle scritte negli esercizi, tutte le settimane.").deskType(.note).foregroundStyle(t.sub) }
        }.padding(16).background(t.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(t.rule.opacity(0.6), lineWidth: 0.5))
    }

    private func summary(_ days: [[String: Any]]) -> String {
        let training = days.filter { ($0["kind"] as? String) != "rest" }
        let sets = days.flatMap { ($0["exercises"] as? [[String: Any]]) ?? [] }.reduce(0) { $0 + (($1["sets"] as? Int) ?? 0) }
        return String(localized: "\(days.count) giorni · \(training.count) di allenamento · \(sets) serie in tutto")
    }

    private func dayCard(_ d: Int, _ day: [String: Any], _ t: CraftTheme) -> some View {
        let rest = (day["kind"] as? String) == "rest"
        let ex = (day["exercises"] as? [[String: Any]]) ?? []
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Nome del giorno", text: dayName(d)).accessibilityLabel("Nome del giorno").textFieldStyle(.plain).deskType(.head, .semibold)
                Spacer()
                if !rest {
                    Text("\(day["total_sets"] as? Int ?? ex.reduce(0) { $0 + (($1["sets"] as? Int) ?? 0) }) serie").deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                    Button { pickerDay = d } label: { Label("Esercizio", systemImage: "plus") }
                        .deskOpener(pickerDay == d)
                }
                Button(role: .destructive) { removeDay(d) } label: { Image(systemName: "trash") }.help("Elimina il giorno")
            }
            .deskBelow(isPresented: Binding(get: { pickerDay == d }, set: { if !$0 { pickerDay = nil } }), title: "Aggiungi un esercizio") { MacExercisePicker(close: { pickerDay = nil }) { add($0, to: d); pickerDay = nil } }
            if !rest {
                HStack(spacing: 10) {
                    Text("Giorni, se vuoi").deskType(.note).foregroundStyle(t.sub).fixedSize()
                    PlanDays(days: weekdays(d))
                }
            }
            if rest { Text("Giorno di riposo").deskType(.note).foregroundStyle(t.sub) }
            else if ex.isEmpty { Text("Nessun esercizio. Aggiungine uno con «Esercizio».").deskType(.note).foregroundStyle(t.sub) }
            else {
                // Griglia a colonne fisse, uguale in tutti i giorni: la larghezza non dipende dal nome dell'esercizio.
                ScrollView(.horizontal, showsIndicators: false) { Grid(alignment: .leading, horizontalSpacing: Self.gap, verticalSpacing: 6) {
                    GridRow {
                        ForEach(Array(Self.columns.enumerated()), id: \.offset) { _, c in
                            Text(L10n.s(c.title)).deskType(.note).foregroundStyle(t.sub).lineLimit(1)
                                .frame(width: c.title == "Esercizio" ? nameWidth : c.width, alignment: c.leading ? .leading : .trailing)
                        }
                    }
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(0..<ex.count, id: \.self) { e in
                        GridRow {
                            HStack(spacing: 6) {
                                Toggle("", isOn: Binding(get: { picked.contains("\(d)-\(e)") }, set: { if $0 { picked.insert("\(d)-\(e)") } else { picked.remove("\(d)-\(e)") } }))
                                    .labelsHidden().toggleStyle(DeskCheck()).help("Seleziona per la modifica in blocco")
                                Text(L10n.s(ex[e]["name"] as? String ?? "")).deskType(.body).lineLimit(1).truncationMode(.tail).help(L10n.s(ex[e]["name"] as? String ?? ""))
                                Spacer(minLength: 0)
                                let marked = !(ex[e]["note"] as? String ?? "").isEmpty || ex[e]["weeks"] is [Any] || ex[e]["set_list"] is [Any]
                                Button { detail = "\(d)-\(e)" } label: { Image(systemName: marked ? "note.text" : "note").foregroundStyle(marked ? t.ink : t.sub) }
                                    .buttonStyle(.deskIcon).help("Nota e settimane").accessibilityLabel("Nota e settimane di \(ex[e]["name"] as? String ?? "")")
                                    .deskOpener(detail == "\(d)-\(e)")
                            }.frame(width: nameWidth, alignment: .leading)
                            numField(d, e, "sets"); numField(d, e, "reps_min"); numField(d, e, "reps_max"); numField(d, e, "rir"); numField(d, e, "rest_s")
                            TextField("", value: loadBinding(d, e), format: .number).accessibilityLabel(L10n.s(Self.columns[6].title)).textFieldStyle(DeskFieldStyle()).multilineTextAlignment(.trailing)
                                .frame(width: Self.columns[6].width)
                            HStack(spacing: 2) {
                                Button { move(d, e, -1) } label: { Image(systemName: "chevron.up") }.disabled(e == 0)
                                Button { move(d, e, 1) } label: { Image(systemName: "chevron.down") }.disabled(e == ex.count - 1)
                                Button(role: .destructive) { removeExercise(d, e) } label: { Image(systemName: "minus.circle") }
                            }.buttonStyle(.deskIcon).frame(width: Self.columns[7].width, alignment: .trailing)
                        }
                    }
                }.padding(.vertical, 4) }
                .deskBelow(item: Binding<DetailAt?>(get: { ex.indices.first { detail == "\(d)-\($0)" }.map(DetailAt.init) }, set: { if $0 == nil { detail = nil } }), title: "Nota e settimane") { exerciseDetail(d, $0.id, t) }
            }
        }
        .padding(16).background(t.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(t.rule.opacity(scheme == .dark ? 0.5 : 0.7), lineWidth: 0.5))
    }

    private struct DetailAt: Identifiable { let id: Int }
    /// Nota e settimane di un esercizio: si apre sotto la tabella del giorno.
    private func exerciseDetail(_ d: Int, _ e: Int, _ t: CraftTheme) -> some View {
        let x = exercise(d, e) ?? [:]
        return VStack(alignment: .leading, spacing: 12) {
            Text(L10n.s(x["name"] as? String ?? "")).deskType(.head, .semibold)
            TextField("Nota: presa, tempo, variante", text: Binding(get: { exercise(d, e)?["note"] as? String ?? "" }, set: { v in
                let v = String(v.prefix(200))
                setEx(d, e, "note", v.isEmpty ? NSNull() : v)
            }), axis: .vertical).accessibilityLabel("Nota: presa, tempo, variante").lineLimit(1...4).textFieldStyle(DeskFieldStyle())
            MacWeeksTable(scheme: draft?["rep_scheme"] as? String ?? "fixed", deload: (draft?["deload"] as? Bool) ?? ((draft?["deload"] as? Int) == 1),
                          sets: x["sets"] as? Int ?? 3, repsMin: x["reps_min"] as? Int ?? 8, repsMax: x["reps_max"] as? Int ?? 10, rir: x["rir"] as? Int ?? 2, more: weekArgs(x))
            if x["weeks"] is [Any] { Button("Togli i valori delle settimane") { setEx(d, e, "weeks", NSNull()) } }
            if x["set_list"] is [Any] { Text("Ogni serie ha il suo obiettivo: cambiando serie, ripetizioni o RIR diventano tutte uguali.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
            HStack { Spacer(); Button("Chiudi") { detail = nil } }
        }.frame(maxWidth: 640, alignment: .leading)
    }
    /// Ciclo del programma e valori propri dell'esercizio, per `training.programs.weeks`.
    private func weekArgs(_ x: [String: Any]) -> [String: Any] {
        var a: [String: Any] = [:]
        for k in ["cycles", "deload_at", "rir_weeks", "rir_sets"] { if let v = draft?[k], !(v is NSNull) { a[k] = v } }
        for k in ["weeks", "set_list", "custom"] { if let v = x[k] as? [Any] { a[k] = v } }
        return a
    }

    private func numField(_ d: Int, _ e: Int, _ key: String) -> some View {
        TextField("", value: Binding<Int>(get: { exercise(d, e)?[key] as? Int ?? 0 }, set: { setEx(d, e, key, $0) }), format: .number).accessibilityLabel(L10n.s(Self.columns[Self.keys.firstIndex(of: key) ?? 1].title))
            .textFieldStyle(DeskFieldStyle()).multilineTextAlignment(.trailing).frame(width: Self.columns[Self.keys.firstIndex(of: key) ?? 1].width)
    }
    private func loadBinding(_ d: Int, _ e: Int) -> Binding<Double?> {
        Binding(get: { exercise(d, e)?["load_kg"] as? Double }, set: { setEx(d, e, "load_kg", $0 ?? NSNull()) })
    }
    private func dayName(_ d: Int) -> Binding<String> {
        Binding(get: { ((draft?["days"] as? [[String: Any]])?[safe: d])?["name"] as? String ?? "" },
                set: { v in edit { p in var days = p["days"] as? [[String: Any]] ?? []; guard d < days.count else { return }; days[d]["name"] = v; p["days"] = days } })
    }
    private func strBinding(_ kp: KeyPath<String, String>, key: String) -> Binding<String> {
        Binding(get: { draft?[key] as? String ?? "" }, set: { v in edit { $0[key] = v } })
    }

    // MARK: modifiche sulla bozza
    private func exercise(_ d: Int, _ e: Int) -> [String: Any]? {
        (((draft?["days"] as? [[String: Any]])?[safe: d])?["exercises"] as? [[String: Any]])?[safe: e]
    }
    /// I giorni della settimana di una seduta, facoltativi: nel nucleo sono un testo, «1,4»; quelli cambiati qui diventano un elenco.
    private func weekdays(_ d: Int) -> Binding<[Int]> {
        Binding(get: {
            let v = J((draft?["days"] as? [[String: Any]])?[safe: d]?["weekdays"])
            return v.raw is [Any] ? v.array.compactMap(\.int) : v.str.split(separator: ",").compactMap { Int($0) }
        }, set: { new in
            edit { p in
                var days = p["days"] as? [[String: Any]] ?? []
                guard days.indices.contains(d) else { return }
                days[d]["weekdays"] = new; p["days"] = days
            }
        })
    }
    private func edit(_ f: (inout [String: Any]) -> Void) {
        guard var p = draft else { return }
        // Annulla/ripeti vivono nell'editor: ogni modifica mette da parte la bozza di prima (le battute ravvicinate contano una volta).
        if Date().timeIntervalSince(lastPush) > 0.8 { undoStack.append(p); if undoStack.count > 100 { undoStack.removeFirst() }; redoStack = [] }
        lastPush = Date()
        f(&p); draft = p; dirty = true; message = nil
    }
    private func undo() { guard let prev = undoStack.popLast(), let cur = draft else { return }; redoStack.append(cur); draft = prev; dirty = true; lastPush = .distantPast; picked = [] }
    private func redo() { guard let next = redoStack.popLast(), let cur = draft else { return }; undoStack.append(cur); draft = next; dirty = true; lastPush = .distantPast; picked = [] }
    /// Applica i valori scelti a tutti gli esercizi spuntati.
    private func applyBulk() {
        let targets = picked.compactMap { k -> (Int, Int)? in let p = k.split(separator: "-").compactMap { Int($0) }; return p.count == 2 ? (p[0], p[1]) : nil }
        lastPush = .distantPast
        edit { p in
            var days = p["days"] as? [[String: Any]] ?? []
            for (d, e) in targets {
                guard d < days.count, var ex = days[d]["exercises"] as? [[String: Any]], e < ex.count else { continue }
                // Le serie scritte una per una nasconderebbero la modifica.
                if bulkSets != nil || bulkMin != nil || bulkMax != nil || bulkRir != nil, ex[e]["set_list"] is [Any] { ex[e]["set_list"] = NSNull() }
                if let v = bulkSets { ex[e]["sets"] = v }; if let v = bulkMin { ex[e]["reps_min"] = v }; if let v = bulkMax { ex[e]["reps_max"] = v }
                if let v = bulkRir { ex[e]["rir"] = v }; if let v = bulkRest { ex[e]["rest_s"] = v }
                if let dl = bulkLoadDelta, let cur = ex[e]["load_kg"] as? Double { ex[e]["load_kg"] = max(0, cur + dl) }
                days[d]["exercises"] = ex
            }
            p["days"] = days
        }
        lastPush = .distantPast
        bulkOpen = false
    }
    private func removePicked() {
        let targets = picked.compactMap { k -> (Int, Int)? in let p = k.split(separator: "-").compactMap { Int($0) }; return p.count == 2 ? (p[0], p[1]) : nil }.sorted { $0.0 == $1.0 ? $0.1 > $1.1 : $0.0 > $1.0 }
        lastPush = .distantPast
        edit { p in
            var days = p["days"] as? [[String: Any]] ?? []
            for (d, e) in targets { guard d < days.count, var ex = days[d]["exercises"] as? [[String: Any]], e < ex.count else { continue }; ex.remove(at: e); days[d]["exercises"] = ex }
            p["days"] = days
        }
        picked = []
    }
    private func setEx(_ d: Int, _ e: Int, _ key: String, _ v: Any) {
        edit { p in
            var days = p["days"] as? [[String: Any]] ?? []
            guard d < days.count else { return }
            var ex = days[d]["exercises"] as? [[String: Any]] ?? []
            guard e < ex.count else { return }
            // Le serie scritte una per una nasconderebbero la modifica.
            if ["sets", "reps_min", "reps_max", "rir"].contains(key), ex[e]["set_list"] is [Any], (ex[e][key] as? Int) != (v as? Int) { ex[e]["set_list"] = NSNull() }
            ex[e][key] = v; days[d]["exercises"] = ex; p["days"] = days
        }
    }
    private func mutateExercises(_ d: Int, _ f: (inout [[String: Any]]) -> Void) {
        edit { p in
            var days = p["days"] as? [[String: Any]] ?? []
            guard d < days.count else { return }
            var ex = days[d]["exercises"] as? [[String: Any]] ?? []
            f(&ex); days[d]["exercises"] = ex; p["days"] = days
        }
    }
    private func move(_ d: Int, _ e: Int, _ by: Int) { mutateExercises(d) { ex in let n = e + by; guard ex.indices.contains(n) else { return }; ex.swapAt(e, n) } }
    private func removeExercise(_ d: Int, _ e: Int) { mutateExercises(d) { ex in if ex.indices.contains(e) { ex.remove(at: e) } } }
    private func add(_ x: J, to d: Int) {
        mutateExercises(d) { $0.append(["exercise_id": x["id"].int ?? 0, "name": x.str("name"), "sets": 3, "reps_min": 8, "reps_max": 12, "rir": 2, "rest_s": 120]) }
    }
    private func addDay() {
        edit { p in
            var days = p["days"] as? [[String: Any]] ?? []
            days.append(["name": String(localized: "Giorno \(days.count + 1)"), "exercises": [[String: Any]]()]); p["days"] = days
        }
    }
    private func removeDay(_ d: Int) { edit { p in var days = p["days"] as? [[String: Any]] ?? []; if days.indices.contains(d) { days.remove(at: d) }; p["days"] = days } }

    // MARK: caricamento, salvataggio, azioni
    private func choose(_ id: String?) {
        // L'elenco, quando compare, riscrive la scelta che c'è già: non è un clic e non chiude la guida.
        guard id != selected, id != nil || sheet == nil else { return }
        // Con la guida o l'importazione aperta: prima si chiude, chiedendo di ciò che si è scritto lì.
        DeskUnfold.shared.leave {
            if dirty, !untouched { pendingSelection = .some(id) } else { apply(id) }
        }
    }
    private func apply(_ id: String?) {
        if let id { open(id) } else { selected = nil; draft = nil; dirty = false }
    }
    private func open(_ id: String) {
        selected = id; dirty = false; message = nil; undoStack = []; redoStack = []; picked = []
        draft = core.get("training.programs.get", ["id": Int(id) ?? 0]).dict
        loaded = draft
    }
    private func changedElsewhere() {
        guard let id = selected, draft != nil else { return }
        guard programs.contains(where: { $0.id == id }) else {
            if !dirty { apply(nil) }
            return
        }
        let fresh = core.get("training.programs.get", ["id": Int(id) ?? 0]).dict
        if let loaded, NSDictionary(dictionary: loaded).isEqual(to: fresh) { return }
        if dirty { loaded = fresh; message = "Questa scheda è cambiata altrove. Se salvi, vale la tua versione." } else { let m = message; open(id); message = m }
    }
    /// Scheda chiesta da un'altra vista (⌘K, Settimana).
    private func openRequested() { if let id = nav.openProgram { nav.openProgram = nil; choose(id) } }
    /// «Nuova scheda» chiesta da qui o da un'altra vista: si consuma una volta sola.
    private func newRequested() { if nav.newProgramRequest > 0 { nav.newProgramRequest = 0; requestNew() } }
    /// L'importazione sostituisce ciò che si sta scrivendo: prima si salva o si scarta.
    private func free() -> Bool {
        guard dirty, !untouched else { return true }
        message = "Salva o scarta le modifiche prima di creare una nuova scheda."
        return false
    }
    /// Uscire dalla pagina non butta via le modifiche (A-08): si riprendono al ritorno, anche dopo aver chiuso l'app.
    private static let draftKey = "program.draft.mac"
    private static let fresh = "Bozza generata: controllala e salvala.", kept = "Modifiche non ancora salvate, riprese da dove eri."
    private func keepDraft() { if dirty, !untouched, let draft { core.taSet(Self.draftKey, draft) } }
    private func resumeDraft() {
        let kept = core.taGet(Self.draftKey)
        guard draft == nil, !kept.isNull else { return }
        core.taClear(Self.draftKey)
        let id = kept["id"].int
        // Scheda eliminata nel frattempo: le modifiche restano, come scheda nuova.
        let alive = id.map { i in programs.contains { $0["id"].int == i } } ?? false
        if let id, alive { open(String(id)) }
        var d = kept.dict; if !alive { d["id"] = nil }
        draft = d; dirty = true; message = Self.kept
    }
    private func requestNew() {
        if dirty, !untouched { pendingNew = true } else { guide() }
    }
    /// La guida prende il posto dell'editor: la scheda aperta resta com'è finché non si preme «Apri la scheda».
    private func guide() { let now: ProgramSheet = nav.programGuide ? .questions : .guide; nav.programGuide = false; sheet = now }
    private static var blank: [String: Any] { ["name": L10n.s("Nuova scheda"), "days": [["name": L10n.s("Giorno 1"), "exercises": [[String: Any]]()] as [String: Any]]] }
    /// Una scheda nuova in cui non si è scritto nulla: non c'è niente da salvare né da riprendere.
    private var untouched: Bool { draft.map { NSDictionary(dictionary: $0).isEqual(to: Self.blank) } ?? true }
    @discardableResult private func save(activate: Bool = false) -> Bool {
        guard var p = draft else { return false }
        // I giorni che non si sono toccati non si rimandano: intanto possono essere cambiati nella settimana.
        if draftID != nil, let days = p["days"] as? [[String: Any]] { p["days"] = days.map { d in d["weekdays"] is [Any] ? d : d.filter { $0.key != "weekdays" } } }
        do {
            let r = try core.run("training.programs.save", p)
            if activate { PlanFlow.follow(core, "strength", id: r["id"].int ?? 0, name: L10n.s(p["name"] as? String ?? "")) }
            open(r["id"].string ?? selected ?? ""); message = "Salvato"; return true
        } catch let e as CoreFailure { message = e.message; return false } catch { return false }
    }
    private func deleteCurrent() {
        guard let id = draftID else { return }
        if core.perform("training.programs.delete", ["id": id]) != nil { selected = nil; draft = nil; dirty = false }
    }

    /// Nel menu della testata un nome lunghissimo spingerebbe la pagina fuori dalla finestra: si accorcia in mezzo. Intero resta nella pagina.
    static func brief(_ name: String) -> String { name.count <= 30 ? name : "\(name.prefix(20).trimmingCharacters(in: .whitespaces))…\(name.suffix(8).trimmingCharacters(in: .whitespaces))" }

    @ViewBuilder private var barLead: some View {
        if programs.count <= Self.fewPrograms && !programs.isEmpty {
                DeskPick { Picker("Scheda", selection: Binding(get: { selected ?? "" }, set: { choose($0.isEmpty ? nil : $0) })) {
                    ForEach(programs) { p in Text(Self.brief(p["name"].str) + (p["active"].bool ? L10n.s(" · attiva") : "")).tag(p.id) }
                    if selected == nil { Text("Nuova scheda").tag("") }
                } }.help("Scegli la scheda")
        }
    }
    @ViewBuilder private var barTrail: some View {
        Group {
            Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }.accessibilityLabel("Annulla").keyboardShortcut("z", modifiers: .command).disabled(undoStack.isEmpty || sheet != nil).help("Annulla l'ultima modifica alla scheda (⌘Z)")
            Button { redo() } label: { Image(systemName: "arrow.uturn.forward") }.accessibilityLabel("Ripeti").keyboardShortcut("z", modifiers: [.command, .shift]).disabled(redoStack.isEmpty || sheet != nil).help("Ripete la modifica annullata (⇧⌘Z)")
            Button { requestNew() } label: { Label("Nuova scheda", systemImage: "plus").modifier(DeskTightLabel(on: editorW < 800)) }.help("Nuova scheda (⇧⌘N)")
            Button { save() } label: { Label("Salva", systemImage: "square.and.arrow.down").modifier(DeskTightLabel(on: editorW < 800)) }
                .keyboardShortcut("s", modifiers: .command).disabled(!dirty || sheet != nil).help("Salva la scheda (⌘S)")
            if programs.first(where: { $0["id"].int == draftID })?["active"].bool != true {
                Button { save(activate: true) } label: { Label("Salva e attiva", systemImage: "checkmark.circle").modifier(DeskTightLabel(on: editorW < 800)) }.disabled(draft == nil || sheet != nil).help("Salva la scheda e comincia a seguirla")
            }
            Menu {
                Button("Duplica") {
                    if let id = draftID, let r = core.perform("training.programs.duplicate", ["id": id]) { open(r["id"].string ?? "") }
                }.disabled(draftID == nil || dirty)
                Divider()
                Button("Importa da file…") { if free() { sheet = .importFile } }
                Menu("Esporta") {
                    Button("Scheda in CSV") { if let id = draftID { MacExport.program(core, id: id, format: "csv") } }.disabled(draftID == nil)
                    Button("Scheda in JSON") { if let id = draftID { MacExport.program(core, id: id, format: "json") } }.disabled(draftID == nil)
                    Button("Storico in CSV") { MacExport.history(core, format: "csv") }
                    Button("Storico in JSON") { MacExport.history(core, format: "json") }
                }
                Divider()
                Button("Elimina…", role: .destructive) { confirmDelete = true }.disabled(draftID == nil)
            } label: { Image(systemName: "ellipsis") }.menuStyle(.button).menuIndicator(.hidden).fixedSize().accessibilityLabel("Altro")
        }
    }
}

/// Nella finestra stretta il pulsante resta con la sola icona, invece di un nome tagliato. VoiceOver legge sempre il nome.
private struct DeskTightLabel: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { if on { content.labelStyle(.iconOnly) } else { content } }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
private extension J {
    func str(_ key: String) -> String { self[key].str }
}

struct MacExercisePicker: View {
    /// Dentro un riquadro o sotto una riga: c'è «Annulla».
    var close: (() -> Void)?
    let onPick: (J) -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var query = ""
    @State private var gear = ""
    @State private var side = ""
    @State private var onlyGym = false
    var body: some View {
        let all = core.get("training.exercises.list", TAExerciseFilters.args(gear: gear, side: side, onlyGym: onlyGym)).array
        let q = query.trimmingCharacters(in: .whitespaces)
        let shown = all.filter { q.isEmpty || $0["name"].str.localizedCaseInsensitiveContains(q) || L10n.s($0["name"].str).localizedCaseInsensitiveContains(q) || $0["muscle"].str.localizedCaseInsensitiveContains(q) }.prefix(80)
        VStack(spacing: 8) {
            TextField("Cerca un esercizio o un muscolo", text: $query).accessibilityLabel("Cerca un esercizio o un muscolo").textFieldStyle(DeskFieldStyle())
            TAExerciseFilters(gear: $gear, side: $side, onlyGym: $onlyGym).clipped()   // il riquadro è stretto: ciò che scorre resta dentro
            List(Array(shown)) { x in
                Button { onPick(x) } label: {
                    HStack { Text(L10n.s(x["name"].str)).deskType(.body); Spacer(); Text(L10n.s(x["muscle"].str)).deskType(.note).foregroundStyle(DeskSub()) }
                }.buttonStyle(.plain)
            }
            Text(L10n.s(all.count > 80 && q.isEmpty ? String(localized: "Primi 80 di \(all.count): scrivi per cercare.") : "\(shown.count) esercizi")).deskType(.note).foregroundStyle(DeskSub())
            if let close { HStack { Spacer(); Button("Annulla", action: close) } }
        }.padding(close == nil ? 12 : 0).frame(width: close == nil ? 380 : nil, height: close == nil ? 460 : 400).frame(maxWidth: 640, alignment: .leading)
    }
}
