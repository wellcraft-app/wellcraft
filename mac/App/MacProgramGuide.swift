import SwiftUI

// «Nuova scheda» sul Mac. Passi, risposte e richiesta sono quelli dell'iPhone (`CGStep`, `CGAnswers`); la scheda la compone
// il nucleo (training.programs.generate). Qui c'è solo la resa da scrivania. Niente si salva finché nell'editor non si preme «Salva».

extension CGStep {
    /// Il nome breve del passo, nell'elenco delle risposte.
    var short: String {
        ["mode": "Inizio", "goal": "Obiettivo", "style": "Tipo di forza", "sessions": "Sedute a settimana", "level": "Esperienza", "split": "Divisione", "minutes": "Durata", "gym": "Palestra", "reps": "Ripetizioni",
         "rir_weeks": "Riserva nelle settimane", "rir_sets": "Riserva nelle serie", "muscles": "Muscoli", "deload": "Scarico", "advanced": "Dettagli", "include": "Esercizi scelti", "equipment": "Attrezzi",
         "accessories": "Accessori", "balance": "Proporzioni", "sets": "Serie per esercizio", "reps_by": "Ripetizioni per movimento", "reps_secondary": "Ripetizioni dopo il primo", "rir_by": "Riserva per movimento", "name": "Nome"][id] ?? title
    }
}

struct MacProgramGuide: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    /// Si parte già dalle domande: chi preme «Genera una nuova programmazione» ha scelto la guida.
    var guided = false
    let onDraft: ([String: Any]) -> Void
    let onFile: () -> Void
    let cancel: () -> Void
    @State private var a = CGAnswers()
    @State private var step = "mode"
    @State private var ready: J?
    @State private var error: String?
    @State private var width: CGFloat = 900
    /// Una palestra nuova, scritta qui: nome e attrezzi.
    @State private var gym: (name: String, on: Set<String>)?
    /// Per passo: mentre la domanda di prima si dissolve, i tasti vanno già a quella nuova.
    @FocusState private var focus: String?

    private var steps: [CGStep] { CGStep.all.filter { $0.when(a) } }
    private var index: Int { steps.firstIndex { $0.id == step } ?? 0 }
    private var current: CGStep { steps[index] }
    private var last: Bool { index == steps.count - 1 }
    private var importing: Bool { a.pick["mode"] == "import" }
    private var wide: Bool { width > 700 && !importing }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Text("Nuova scheda").deskType(.big, .semibold).accessibilityAddTraits(.isHeader)
                Spacer()
                if ready == nil, !importing { Text("Passo \(index + 1) di \(steps.count)").deskType(.note).foregroundStyle(t.sub).monospacedDigit() }
            }
            if let ready { preview(ready, t) } else {
                if !wide, !importing { progress(t) }
                HStack(alignment: .top, spacing: 28) {
                    if wide { answers(t).frame(width: 236) }
                    VStack(alignment: .leading, spacing: 18) {
                        question(t).id(step).transition(.opacity)
                        // Sotto la domanda, non sotto l'elenco delle risposte: con ventidue passi uscirebbero dalla finestra.
                        if wide { problem(t); foot(t) }
                    }.frame(maxWidth: 640, alignment: .topLeading)
                    if wide { Spacer(minLength: 0) }
                }
            }
            if !wide || ready != nil { problem(t); foot(t) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .deskUnsaved(a != CGAnswers() || ready != nil)
        .onAppear { if guided { step = "goal" } }
    }

    // MARK: avanti e indietro

    private func go(_ id: String) { withAnimation(CraftMotion.animation(.fade)) { step = id; error = nil; ready = nil } }
    private func back() { if ready != nil { withAnimation(CraftMotion.animation(.fade)) { ready = nil } } else if index > 0 { go(steps[index - 1].id) } }
    private func forward() {
        if let ready { onDraft(ready.dict); return }
        if importing { onFile(); return }
        if last { make() } else { go(steps[index + 1].id) }
    }
    /// Compone la scheda e la mostra: non scrive niente nell'archivio.
    private func make() {
        let name = a.name.trimmingCharacters(in: .whitespaces)
        var d: [String: Any]
        if a.pick["mode"] == "zero" {
            d = ["name": L10n.s("Nuova scheda"), "goal": a.pick["goal"]!, "days_per_week": a.sessions,
                 "days": (1...a.sessions).map { ["name": String(localized: "Seduta \($0)"), "exercises": [[String: Any]]()] as [String: Any] }]
        } else {
            do { d = try core.call("training.programs.generate", a.request(seed: Int.random(in: 1...1_000_000))).dict }
            catch let e as CoreFailure { error = e.message; return } catch { self.error = "La scheda non si è creata."; return }
            // Nome e giorni si salvano nella lingua di chi legge: da lì in poi sono suoi.
            d["name"] = L10n.core(d["name"] as? String ?? "")
            d["days"] = (d["days"] as? [[String: Any]] ?? []).map { day in var day = day; day["name"] = L10n.s(day["name"] as? String ?? ""); return day }
        }
        if !name.isEmpty { d["name"] = name }
        if let c = a.color { d["color"] = c }
        if let i = a.icon { d["icon"] = i }
        if a.pick["mode"] == "zero" { onDraft(d) } else { withAnimation(CraftMotion.animation(.fade)) { ready = J(d); error = nil } }
    }

    @ViewBuilder private func problem(_ t: CraftTheme) -> some View {
        if let error { Text(L10n.s(error)).deskType(.note, .medium).foregroundStyle(t.color(0xB3261E, 0xF2B8B5)).fixedSize(horizontal: false, vertical: true) }
    }
    private func foot(_ t: CraftTheme) -> some View {
        HStack(spacing: 10) {
            Button("Annulla", action: cancel)
            Spacer(minLength: 8)
            if ready == nil, a.pick["mode"] == "guided", index > 0, !last { Button("Salta e vedi l’anteprima", action: make).buttonStyle(.deskLink).fixedSize() }
            if index > 0 || ready != nil { Button(ready == nil ? "Indietro" : "Modifica le risposte", action: back) }
            Button(ready != nil ? "Apri la scheda" : importing ? "Scegli il file" : last ? "Crea la scheda" : "Avanti", action: forward).buttonStyle(.deskPrimary).keyboardShortcut(.defaultAction)
        }
    }

    // MARK: le risposte date

    private func progress(_ t: CraftTheme) -> some View {
        GeometryReader { g in
            Capsule().fill(t.rule).overlay(alignment: .leading) { Capsule().fill(t.accent(.training)).frame(width: g.size.width * CGFloat(index + 1) / CGFloat(steps.count)) }
        }.frame(height: 4).accessibilityHidden(true)
    }
    private func answers(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(steps.enumerated()), id: \.element.id) { i, s in
                let on = i == index, said = answer(s.id)
                Button { go(s.id) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L10n.s(s.short)).deskType(.note, on ? .semibold : .regular).foregroundStyle(on ? t.ink : t.sub)
                        Text(said).deskType(.body, on ? .semibold : .regular).foregroundStyle(i > index ? t.sub : t.ink).lineLimit(1)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                    .background(on ? t.accent(.training).opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle()).help(said)
                    .accessibilityLabel(L10n.s(s.short)).accessibilityValue(said).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
    /// La risposta di un passo, in poche parole.
    private func answer(_ id: String) -> String {
        func count(_ n: Int) -> String { n == 0 ? L10n.s("Decide la guida") : String(localized: "\(n) scelte") }
        if let s = CGStep.all.first(where: { $0.id == id }), let o = s.options.first(where: { $0.value == a.pick[id] }) { return L10n.s(o.title) }
        switch id {
        case "sessions": return "\(a.sessions)"
        case "split": return L10n.s(TrainingCGuide.splitNames[a.pick["split"] ?? ""]?.0 ?? "")
        case "minutes": return a.byDay ? L10n.s("Diversa per seduta") : L10n.s(TrainingCGuide.bands.first { "\($0.0)" == a.pick["minutes"] }?.1 ?? "")
        case "gym":
            switch a.pick["gym"] ?? "" {
            case "all": return L10n.s("Qualsiasi palestra")
            case "gear": return (a.gear ?? []).isEmpty ? L10n.s("Solo corpo libero") : String(localized: "\(a.gear?.count ?? 0) tipi di attrezzi")
            case let g: return core.get("training.gyms.list").array.first { g == "current" ? $0["active"].bool : $0["id"].str == g }?["name"].string ?? L10n.s("Quella in uso")
            }
        case "muscles":
            let l = a.more.map { "+ \(L10n.s($0))" } + a.less.map { "− \(L10n.s($0))" }
            return l.isEmpty ? L10n.s("Tutti uguali") : l.joined(separator: ", ")
        case "include": return a.include.isEmpty ? L10n.s("Decide la guida") : String(localized: "\(a.include.count) esercizi")
        case "equipment": return count(a.equipment.count)
        case "accessories": return count(a.accessories.count)
        case "balance": return count(a.balance.count)
        case "reps_by": return count(a.reps.count)
        case "reps_secondary": return count(a.reps2.count)
        case "rir_by": return count(a.rir.count)
        default: return a.name.trimmingCharacters(in: .whitespaces).isEmpty ? L10n.s("Lo sceglie la guida") : a.name
        }
    }

    // MARK: la domanda

    private func question(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.s(current.title)).deskType(.big, .semibold).tracking(-0.4).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                if !current.help.isEmpty { Text(L10n.s(current.help)).deskType(.body).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
            }
            content(t)
        }.frame(minHeight: 320, alignment: .topLeading)
        .onAppear { let s = step; DispatchQueue.main.async { focus = s } }
    }
    @ViewBuilder private func content(_ t: CraftTheme) -> some View {
        if !current.options.isEmpty {
            choices(current.options.map { ($0.value, L10n.s($0.title), L10n.s($0.sub)) }, value: pick(step), t)
            if step == "reps" { DeskStep(String(localized: "Settimane del ciclo: \(a.cycles)"), value: $a.cycles, in: 1...12).frame(maxWidth: 360) }
        } else {
            switch step {
            case "sessions": sessions(t)
            case "split": split(t)
            case "minutes": minutes(t)
            case "gym": gyms(t)
            case "muscles": muscles(t)
            case "include": include(t)
            case "equipment": menus(CGAnswers.moves, [("", "Indifferente"), ("machines", "Macchine"), ("free", "Pesi liberi")], \.equipment)
            case "accessories": menus(CGAnswers.muscles.map { ($0, $0) }, [("", "Indifferente"), ("machines", "Macchine"), ("free", "Pesi liberi"), ("none", "Nessuno")], \.accessories)
            case "balance": balance(t)
            case "reps_by": menus(CGAnswers.moves, Self.reps, \.reps)
            case "reps_secondary": menus(CGAnswers.moves, Self.reps, \.reps2)
            case "rir_by": menus(CGAnswers.moves, [("", "Decide la guida")] + (0...5).map { ("\($0)", String(localized: "\($0) di riserva")) }, \.rir)
            default: name(t)
            }
        }
    }
    private static let reps = [("", "Decide la guida"), ("very_low", "3–5"), ("low", "5–8"), ("medium", "8–12"), ("high", "12–15"), ("very_high", "15–20")]
    private func pick(_ key: String) -> Binding<String> { Binding(get: { a.pick[key] ?? "" }, set: { a.pick[key] = $0 }) }

    /// Scelta singola: clic, oppure frecce e Invio.
    private func choices(_ list: [(String, String, String)], value: Binding<String>, _ t: CraftTheme) -> some View {
        VStack(spacing: 6) {
            ForEach(list, id: \.0) { o in
                let on = value.wrappedValue == o.0, shape = RoundedRectangle(cornerRadius: 14)
                Button { value.wrappedValue = o.0 } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(o.1).deskType(.body, .semibold)
                            if !o.2.isEmpty { Text(o.2).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
                        }.multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        CraftIcon(name: "tick", size: 18).foregroundStyle(t.accent(.training)).opacity(on ? 1 : 0)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 46)
                    .background(t.surface, in: shape).overlay { shape.strokeBorder(on ? t.accent(.training) : t.rule, lineWidth: on ? 2 : 1) }.contentShape(shape)
                }.buttonStyle(CraftPressStyle()).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .focusable().focused($focus, equals: step).focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow]) { k in
            guard !list.isEmpty else { return .ignored }
            let i = list.firstIndex { $0.0 == value.wrappedValue } ?? 0
            value.wrappedValue = list[min(list.count - 1, max(0, i + (k.key == .downArrow ? 1 : -1)))].0
            return .handled
        }
        .onKeyPress(.leftArrow) { back(); return .handled }
    }
    private func set(sessions n: Int) { a.sessions = n; a.pick["split"] = "auto" }
    private func sessions(_ t: CraftTheme) -> some View {
        HStack(spacing: 6) {
            ForEach(1...7, id: \.self) { n in
                let on = a.sessions == n, shape = RoundedRectangle(cornerRadius: 14)
                Button { set(sessions: n) } label: {
                    Text("\(n)").deskType(.big, on ? .semibold : .regular).monospacedDigit().frame(maxWidth: .infinity, minHeight: 60)
                        .background(t.surface, in: shape).overlay { shape.strokeBorder(on ? t.accent(.training) : t.rule, lineWidth: on ? 2 : 1) }.contentShape(shape)
                }.buttonStyle(CraftPressStyle()).accessibilityLabel(n == 1 ? L10n.s("1 seduta") : String(localized: "\(n) sedute")).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .focusable().focused($focus, equals: step).focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { k in set(sessions: min(7, max(1, a.sessions + (k.key == .rightArrow ? 1 : -1)))); return .handled }
    }
    private func split(_ t: CraftTheme) -> some View {
        let list = core.get("training.programs.splits", ["sessions": a.sessions]).array, chosen = list.first { $0["id"].str == a.pick["split"] }
        return VStack(alignment: .leading, spacing: 14) {
            choices(list.map { s in let n = TrainingCGuide.splitNames[s["id"].str] ?? (s["id"].str, ""); return (s["id"].str, L10n.s(n.0), L10n.s(n.1)) }, value: pick("split"), t)
            if let days = chosen?["days"].array, !days.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(Array(days.enumerated()), id: \.offset) { _, d in
                            VStack(spacing: 6) {
                                CKMiniBody(muscles: d["muscles"].array.map(\.str), height: 84)
                                Text(L10n.s(d["name"].str.components(separatedBy: " · ").last ?? "")).deskType(.note).foregroundStyle(t.sub).lineLimit(1).fixedSize()
                            }.accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
    }
    @ViewBuilder private func minutes(_ t: CraftTheme) -> some View {
        let bands = TrainingCGuide.bands
        Toggle("Un tempo diverso per seduta", isOn: Binding(get: { a.byDay }, set: { on in
            if on { a.dayMinutes = Array(repeating: Int(a.pick["minutes"] ?? "") ?? 60, count: a.sessions) }
            a.byDay = on
        })).toggleStyle(DeskSwitch()).frame(maxWidth: 360)
        if a.byDay {
            DeskForm {
                ForEach(0..<a.sessions, id: \.self) { i in
                    Picker("", selection: Binding(get: { i < a.dayMinutes.count ? a.dayMinutes[i] : 60 }, set: { v in
                        while a.dayMinutes.count <= i { a.dayMinutes.append(60) }
                        a.dayMinutes[i] = v
                    })) { ForEach(bands, id: \.0) { Text(L10n.s($0.1)).tag($0.0) } }.deskRow(String(localized: "Seduta \(i + 1)"), menu: true)
                }
            }
        } else { choices(bands.map { ("\($0.0)", L10n.s($0.1), "") }, value: pick("minutes"), t) }
    }
    @ViewBuilder private func gyms(_ t: CraftTheme) -> some View {
        let list = core.get("training.gyms.list").array.map { g -> (String, String, String) in
            let n = g["equipment"].array.count
            return (g["active"].bool ? "current" : g["id"].str, L10n.s(g["name"].str), g["active"].bool ? String(localized: "In uso · \(n) tipi di attrezzi") : String(localized: "\(n) tipi di attrezzi"))
        }
        choices(list + [("all", L10n.s("Qualsiasi palestra"), L10n.s("Tutti gli attrezzi del catalogo.")), ("gear", L10n.s("Scelgo gli attrezzi"), L10n.s("Uno per uno, solo per questa scheda."))],
                value: Binding(get: { a.pick["gym"] ?? "" }, set: { v in
                    if v == "gear", a.gear == nil { a.gear = Set(core.get("training.programs.gear").array.filter { $0["on"].bool }.map { $0["id"].str }) }
                    a.pick["gym"] = v
                }), t)
        newGym(t)
        if a.pick["gym"] == "gear" {
            let gear = core.get("training.programs.gear").array
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(gear) { g in
                    let id = g["id"].str
                    Toggle(L10n.s(g["label"].str), isOn: Binding(get: { a.gear?.contains(id) == true }, set: { if $0 { a.gear?.insert(id) } else { a.gear?.remove(id) } })).toggleStyle(DeskCheck()).deskType(.body)
                }
            }
            Text("La scheda userà solo esercizi con gli attrezzi scelti. Gli esercizi a corpo libero ci sono sempre.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
        }
    }
    @ViewBuilder private func newGym(_ t: CraftTheme) -> some View {
        if let g = gym {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Per esempio «Casa»", text: Binding(get: { g.name }, set: { gym?.name = $0 })).textFieldStyle(DeskFieldStyle()).frame(maxWidth: 360).accessibilityLabel("Nome della palestra")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), alignment: .leading)], alignment: .leading, spacing: 8) {
                    ForEach(core.get("training.gym.list").array) { x in
                        let n = x["name"].str
                        Toggle(gearName(n), isOn: Binding(get: { g.on.contains(n) }, set: { if $0 { gym?.on.insert(n) } else { gym?.on.remove(n) } })).toggleStyle(DeskCheck()).deskType(.body)
                    }
                }
                HStack {
                    Button("Annulla") { gym = nil }
                    Button("Salva la palestra") {
                        do { let r = try core.run("training.gyms.save", ["name": g.name.trimmingCharacters(in: .whitespaces), "equipment": g.on.sorted()]); if let id = r["id"].int { a.pick["gym"] = "\(id)" }; gym = nil; error = nil }
                        catch let e as CoreFailure { error = e.message } catch {}
                    }.disabled(g.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }.padding(16).background(t.surface, in: RoundedRectangle(cornerRadius: 14))
        } else {
            Button { gym = ("", Set(core.get("training.gym.list").array.map { $0["name"].str })) } label: { Label("Aggiungi una palestra", systemImage: "plus") }
        }
    }
    private func muscles(_ t: CraftTheme) -> some View {
        HStack(alignment: .top, spacing: 24) {
            if width > 560 {
                TABodyMapView(sets: Dictionary(CGAnswers.muscles.map { ($0, a.more.contains($0) ? 10 : a.less.contains($0) ? 0 : 1) }, uniquingKeysWith: { x, _ in x }), width: 170).accessibilityHidden(true)
            }
            VStack(spacing: 0) {
                ForEach(CGAnswers.muscles, id: \.self) { m in
                    HStack {
                        Text(L10n.s(m)).deskType(.body)
                        Spacer(minLength: 12)
                        DeskSegment(selection: Binding(get: { a.more.contains(m) ? 1 : a.less.contains(m) ? -1 : 0 }, set: { v in
                            guard v != 1 || a.more.contains(m) || a.more.count < 5 else { return }
                            a.more.removeAll { $0 == m }; a.less.removeAll { $0 == m }
                            if v == 1 { a.more.append(m) } else if v == -1 { a.less.append(m) }
                        }), options: [(-1, "Meno"), (0, "Uguale"), (1, "Più")]).fixedSize()
                    }.frame(minHeight: 42).accessibilityElement(children: .contain).accessibilityLabel(L10n.s(m))
                }
            }
        }
    }
    private func include(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(a.include, id: \.self) { id in
                let e = core.get("training.exercises.get", ["id": id]), n = L10n.s(e["name"].str)
                HStack(spacing: 10) {
                    Text(n).deskType(.body, .medium); Text(L10n.kind(e["muscle"].str)).deskType(.note).foregroundStyle(t.sub); Spacer(minLength: 0)
                    Button { a.include.removeAll { $0 == id } } label: { Image(systemName: "xmark") }.buttonStyle(.deskIcon).accessibilityLabel("Togli \(n)")
                }
            }
            if !a.include.isEmpty { DeskLine() }
            MacExercisePicker(close: nil) { x in if let id = x["id"].int, !a.include.contains(id) { a.include.append(id) } }
        }
    }
    private func menus(_ rows: [(String, String)], _ options: [(String, String)], _ path: WritableKeyPath<CGAnswers, [String: String]>) -> some View {
        DeskForm {
            ForEach(rows, id: \.0) { r in
                Picker("", selection: Binding(get: { a[keyPath: path][r.0] ?? "" }, set: { a[keyPath: path][r.0] = $0.isEmpty ? nil : $0 })) { ForEach(options, id: \.0) { Text(L10n.s($0.1)).tag($0.0) } }.deskRow(r.1, menu: true)
            }
        }
    }
    private func balance(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(CGAnswers.balances, id: \.0) { b in
                let v = a.balance[b.0] ?? 50
                VStack(alignment: .leading, spacing: 4) {
                    HStack { Text("\(L10n.s(b.1)) \(Int(v))%"); Spacer(); Text("\(L10n.s(b.2)) \(100 - Int(v))%").foregroundStyle(t.sub) }.deskType(.body, .medium).monospacedDigit()
                    Slider(value: Binding(get: { v }, set: { a.balance[b.0] = $0 == 50 ? nil : $0 }), in: 0...100, step: 5).tint(t.accent(.training))
                        .accessibilityLabel("\(L10n.s(b.1)) rispetto a \(L10n.s(b.2))").accessibilityValue("\(Int(v))%")
                }
            }
        }
    }
    private func name(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField("Lo sceglie la guida", text: $a.name).textFieldStyle(DeskFieldStyle()).frame(maxWidth: 420).accessibilityLabel("Nome della scheda")
            CKLookPicker(color: $a.color, icon: $a.icon)
        }
    }

    // MARK: l'anteprima

    private func preview(_ p: J, _ t: CraftTheme) -> some View {
        let days = p["days"].array, applied = p["applied"].array.map(\.str), warnings = p["warnings"].array.map(\.str)
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                CKBadge(color: p["color"].string, icon: p["icon"].string, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s(p["name"].str)).deskType(.big, .semibold).fixedSize(horizontal: false, vertical: true)
                    Text("È una bozza: nell’editor la controlli e decidi se salvarla.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(warnings, id: \.self) { Text(L10n.core($0)).deskType(.note, .medium).fixedSize(horizontal: false, vertical: true) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, d in day(d, t) }
            }
            if !applied.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Come è stato costruito").deskType(.body, .semibold).accessibilityAddTraits(.isHeader)
                    ForEach(applied, id: \.self) { l in
                        HStack(alignment: .firstTextBaseline, spacing: 8) { CraftIcon(name: "tick", size: 13).foregroundStyle(t.accent(.training)); Text(L10n.core(l)).deskType(.body).fixedSize(horizontal: false, vertical: true) }
                    }
                }
            }
        }
    }
    private func day(_ d: J, _ t: CraftTheme) -> some View {
        let list = d["exercises"].array, sets = list.reduce(0) { $0 + ($1["sets"].int ?? 0) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s(d["name"].str)).deskType(.head, .semibold).fixedSize(horizontal: false, vertical: true)
                    Text("\(list.count) esercizi · \(sets) serie").deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                }
                Spacer(minLength: 0)
                CKMiniBody(muscles: Array(Set(list.map { $0["muscle"].str })), height: 52)
            }
            VStack(spacing: 6) {
                ForEach(Array(list.enumerated()), id: \.offset) { _, x in
                    let low = x["reps_min"].int ?? 0, high = x["reps_max"].int ?? low
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(L10n.s(x["name"].str)).deskType(.body).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                        Text("\(x["sets"].int ?? 0) × \(low == high ? "\(low)" : "\(low)–\(high)")").deskType(.body).foregroundStyle(t.sub).monospacedDigit().fixedSize()
                    }.accessibilityElement(children: .combine)
                }
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .topLeading).background(t.surface, in: RoundedRectangle(cornerRadius: 16))
    }
}

/// I dischi che si hanno. Si scrivono come si dicono, con la virgola nei decimali: li separa uno spazio o un punto e virgola.
/// Nell'archivio restano com'erano («25,20,2.5»), perché li legge anche l'iPhone.
enum PlateText {
    static func read(_ text: String) -> [Double] {
        let loose = text.contains(";") || text.contains(where: \.isWhitespace)
        let parts = loose ? text.split { $0 == ";" || $0.isWhitespace }.map { $0.trimmingCharacters(in: [","]).replacingOccurrences(of: ",", with: ".") } : text.split(separator: ",").map(String.init)
        return Array(Set(parts.compactMap(Double.init).filter { $0 > 0 && $0 <= 100 })).sorted(by: >)
    }
    /// Ciò che si scrive nel campo. «2,5» da solo è un disco da due e mezzo, non un 2 e un 5; «25,20» restano due dischi.
    static func typed(_ text: String) -> [Double] {
        let p = text.trimmingCharacters(in: .whitespaces).split(separator: ",", omittingEmptySubsequences: false)
        if p.count == 2, let a = Int(p[0]), a < 10, p[1].allSatisfy(\.isNumber), let v = Double("\(p[0]).\(p[1])"), v > 0, (v * 4).rounded() == v * 4, v != v.rounded() { return [v] }
        return read(text)
    }
    static func stored(_ p: [Double]) -> String { p.map { $0 == $0.rounded() ? "\(Int($0))" : "\($0)" }.joined(separator: ",") }
    static func shown(_ p: [Double]) -> String { p.map { $0.formatted(.number.precision(.fractionLength(0...3)).grouping(.never)) }.joined(separator: "; ") }
}
struct MacPlatesField: View {
    @EnvironmentObject private var core: CoreStore
    @State private var text = ""
    @FocusState private var focus: Bool
    static let base = "25,20,15,10,5,2.5,1.25"
    private var saved: [Double] { let s = core.setting("training.plates"); return PlateText.read(s.isEmpty ? Self.base : s) }
    var body: some View {
        TextField("", text: $text).textFieldStyle(DeskFieldStyle()).frame(minWidth: 250, maxWidth: 300).multilineTextAlignment(.trailing).focused($focus)
            .onSubmit(save).onAppear { text = PlateText.shown(saved) }.onChange(of: focus) { _, on in if !on { save() } }
            .help(L10n.s("Per esempio 20; 10; 2,5"))
    }
    private func save() {
        let new = PlateText.typed(text)
        if !new.isEmpty, new != saved { if PlateText.stored(new) == Self.base { core.perform("settings.delete", ["key": "training.plates"]) } else { core.put("training.plates", PlateText.stored(new)) } }
        text = PlateText.shown(new.isEmpty ? saved : new)
    }
}
