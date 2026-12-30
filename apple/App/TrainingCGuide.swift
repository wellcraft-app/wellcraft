import SwiftUI

// Nuovo programma: la guida passo per passo. I passi sono una tabella (`CGStep`), le risposte un solo valore (`CGAnswers`);
// il programma lo calcola il nucleo (training.programs.generate) e si apre nell'editor.

struct CGAnswers: Equatable {
    /// Scelte singole, per passo.
    var pick: [String: String] = ["mode": "guided", "goal": "Massa", "style": "any", "level": "intermediate", "split": "auto", "minutes": "60", "gym": "current",
                                  "reps": "fixed", "rir_weeks": "fixed", "rir_sets": "fixed", "deload": "none", "advanced": "no", "sets": "auto"]
    var sessions = 4
    var cycles = 4
    var byDay = false
    var dayMinutes: [Int] = []
    var gear: Set<String>?
    var more: [String] = []
    var less: [String] = []
    var include: [Int] = []
    var equipment: [String: String] = [:]
    var accessories: [String: String] = [:]
    var balance: [String: Double] = [:]
    var reps: [String: String] = [:]
    var reps2: [String: String] = [:]
    var rir: [String: String] = [:]
    var name = ""
    var color: String?
    var icon: String?

    static let muscles = ["Petto", "Schiena", "Spalle", "Bicipiti", "Tricipiti", "Quadricipiti", "Femorali", "Glutei", "Polpacci", "Addome"]
    static let moves: [(String, String)] = [("hpush", "Spinta orizzontale"), ("vpush", "Spinta verticale"), ("hpull", "Tirata orizzontale"), ("vpull", "Tirata verticale"),
                                            ("squat", "Squat e affondi"), ("hinge", "Cerniera dell’anca"), ("accessories", "Accessori")]
    static let balances: [(String, String, String)] = [
        ("upper_lower", "Parte alta", "Parte bassa"),
        ("upper_compound", "Parte alta: multiarticolari", "Isolamento"),
        ("push_pull", "Spinta", "Tirata"),
        ("push_angle", "Spinta orizzontale", "Verticale"),
        ("pull_angle", "Tirata orizzontale", "Verticale"),
        ("lower_compound", "Parte bassa: multiarticolari", "Isolamento"),
        ("hip_knee", "Anca", "Quadricipiti"),
    ]

    /// Chi cerca la forza dice con quali attrezzi.
    var strength: Bool { ["Forza", "Entrambi"].contains(pick["goal"]) }
    var advanced: Bool { pick["advanced"] == "yes" }

    /// Richiesta per training.programs.generate.
    func request(seed: Int) -> [String: Any] {
        var a: [String: Any] = [
            "goal": pick["goal"]!, "sessions": sessions, "minutes": Int(pick["minutes"]!) ?? 60, "experience": pick["level"]!, "split": pick["split"]!,
            "muscles": more, "muscles_less": less,
            "rep_scheme": pick["reps"]!, "rir_weeks": pick["rir_weeks"]!, "rir_sets": pick["rir_sets"]!, "cycles": cycles,
            "deload": pick["deload"] != "none", "deload_at": pick["deload"] == "first" ? "first" : "last",
            "seed": seed, // Ogni nuova scheda varia gli esercizi; cambiando il numero di sedute il seme resta.
        ]
        if byDay { a["minutes_by_day"] = (0..<sessions).map { $0 < dayMinutes.count ? dayMinutes[$0] : 60 } }
        switch pick["gym"]! {
        case "current": break
        case "all": a["only_gym"] = false
        case "gear": a["gear"] = (gear ?? []).sorted()
        default: if let id = Int(pick["gym"]!) { a["gym_id"] = id }
        }
        if strength { a["strength_style"] = pick["style"]! }
        guard advanced else { return a }
        if !include.isEmpty { a["include"] = include }
        if !equipment.isEmpty { a["equipment_pref"] = equipment }
        let pref = accessories.filter { $0.value == "machines" || $0.value == "free" }
        if !pref.isEmpty { a["accessories_pref"] = pref }
        if accessories.values.contains("none") { a["accessory_muscles"] = Self.muscles.filter { accessories[$0] != "none" } }
        if !balance.isEmpty { a["balance"] = balance }
        if pick["sets"] != "auto" { a["sets_per_exercise"] = pick["sets"]! }
        if !reps.isEmpty { a["reps_by"] = reps }
        if !reps2.isEmpty { a["reps_secondary"] = reps2 }
        let r = rir.compactMapValues(Int.init)
        if !r.isEmpty { a["rir_by"] = r }
        return a
    }
}

struct CGStep: Identifiable {
    struct Option { let value: String, title: String; var sub = "" }
    let id: String
    let title: String
    var help = ""
    /// Scelta singola; vuota = passo con una vista sua.
    var options: [Option] = []
    var when: (CGAnswers) -> Bool = { $0.pick["mode"] == "guided" }

    static let all: [CGStep] = [
        .init(id: "mode", title: "Come vuoi cominciare?", options: [
            .init(value: "guided", title: "Con la guida", sub: "Rispondi a qualche domanda e la scheda si compone da sola."),
            .init(value: "zero", title: "Da zero", sub: "Giorni vuoti, scegli tu ogni esercizio."),
            .init(value: "import", title: "Da un file", sub: "Excel, CSV o JSON."),
        ], when: { _ in true }),
        .init(id: "goal", title: "Qual è l’obiettivo?", options: [
            .init(value: "Massa", title: "Massa muscolare"),
            .init(value: "Forza", title: "Forza"),
            .init(value: "Entrambi", title: "Entrambi"),
        ], when: { $0.pick["mode"] != "import" }),
        .init(id: "style", title: "Con che cosa vuoi diventare più forte?", help: "La forza cresce di più negli esercizi che alleni.", options: [
            .init(value: "barbell", title: "Bilanciere e pesi liberi", sub: "Squat, panca, stacco o simili aprono le sedute."),
            .init(value: "machines", title: "Macchine", sub: "Soprattutto macchine e cavi, quando ci sono."),
            .init(value: "any", title: "Nessuna preferenza", sub: "Si comincia dal bilanciere, dove si può; il resto lo sceglie la guida."),
        ], when: { $0.pick["mode"] == "guided" && $0.strength }),
        .init(id: "sessions", title: "Quante sedute a settimana?", help: "Le sedute vanno in sequenza, senza un giorno fisso.", when: { $0.pick["mode"] != "import" }),
        .init(id: "level", title: "Da quanto ti alleni?", options: [
            .init(value: "beginner", title: "Da poco", sub: "Meno serie e più ripetizioni di riserva."),
            .init(value: "intermediate", title: "Da un po’", sub: "Il punto di mezzo."),
            .init(value: "advanced", title: "Da molto", sub: "Qualche serie in più."),
        ]),
        .init(id: "split", title: "Come dividi i muscoli?", help: "Nelle figure, i muscoli di ogni seduta."),
        .init(id: "minutes", title: "Quanto tempo hai?"),
        .init(id: "gym", title: "Dove ti alleni?", help: "La scheda usa solo gli attrezzi che ci sono."),
        .init(id: "reps", title: "Come cambiano le ripetizioni?", help: "Da una settimana all’altra.", options: [
            .init(value: "fixed", title: "Fisse", sub: "Le stesse ogni settimana."),
            .init(value: "linear", title: "In calo", sub: "Una in meno a settimana, fino a tre."),
            .init(value: "reverse", title: "In aumento", sub: "Una in più a settimana, fino a tre."),
            .init(value: "undulating", title: "Ondulate", sub: "Cambiano ogni settimana: quelle indicate, 2 in meno, 2 in più, 1 in meno."),
        ]),
        .init(id: "rir_weeks", title: "E la riserva, da una settimana all’altra?", help: "La riserva (RIR) sono le ripetizioni che potresti ancora fare a fine serie.", options: [
            .init(value: "fixed", title: "Sempre uguale"),
            .init(value: "variable", title: "Variabile", sub: "Una in più all’inizio, una in meno alla fine."),
        ]),
        .init(id: "rir_sets", title: "E da una serie all’altra?", options: [
            .init(value: "fixed", title: "Sempre uguale"),
            .init(value: "falling", title: "Decrescente", sub: "Più riserva nelle prime serie, meno nell’ultima."),
            .init(value: "rising", title: "Crescente", sub: "La prima serie è la più impegnativa."),
        ]),
        .init(id: "muscles", title: "Ci sono muscoli da curare di più?", help: "Facoltativo. Tocca una volta per dare più spazio, due per darne meno. Fino a cinque con più spazio."),
        .init(id: "deload", title: "Vuoi una settimana di scarico?", help: "Metà delle serie e due ripetizioni di riserva in più.", options: [
            .init(value: "none", title: "No"),
            .init(value: "last", title: "Sì, nell’ultima settimana"),
            .init(value: "first", title: "Sì, nella prima"),
        ]),
        .init(id: "advanced", title: "Vuoi decidere anche i dettagli?", options: [
            .init(value: "no", title: "No, va bene così"),
            .init(value: "yes", title: "Sì", sub: "Esercizi, attrezzi, proporzioni, serie, ripetizioni e riserva."),
        ]),
        .init(id: "include", title: "Quali esercizi devono esserci?", help: "Entrano comunque nella scheda. Gli altri li sceglie la guida.", when: adv),
        .init(id: "equipment", title: "Macchine o pesi liberi?", help: "Per tipo di movimento. Cavi e macchine stanno insieme. Ciò che scegli qui vale più della risposta iniziale.", when: adv),
        .init(id: "accessories", title: "E gli esercizi accessori?", help: "Muscolo per muscolo.", when: adv),
        .init(id: "balance", title: "In che proporzioni?", help: "A metà, le due voci contano uguale.", when: adv),
        .init(id: "sets", title: "Quante serie per esercizio?", options: [
            .init(value: "auto", title: "Decide la guida"),
            .init(value: "many", title: "5–6 serie", sub: "Pochi esercizi, molte serie."),
            .init(value: "high", title: "4–5 serie"),
            .init(value: "normal", title: "3 serie"),
            .init(value: "few", title: "2–3 serie"),
            .init(value: "min", title: "1–2 serie", sub: "Molti esercizi, poche serie."),
        ], when: adv),
        .init(id: "reps_by", title: "Quante ripetizioni?", help: "Nel primo esercizio di ogni tipo.", when: adv),
        .init(id: "reps_secondary", title: "E negli esercizi dopo il primo?", help: "Se un tipo di movimento torna nella stessa seduta.", when: adv),
        .init(id: "rir_by", title: "Quanta riserva?", help: "Ripetizioni che resterebbero a fine serie, per tipo di movimento.", when: adv),
        .init(id: "name", title: "Come si chiama?", help: "Nome, colore e icona si cambiano quando vuoi.", when: { $0.pick["mode"] != "import" }),
    ]
    private static func adv(_ a: CGAnswers) -> Bool { a.pick["mode"] == "guided" && a.advanced }
}

struct TrainingCGuide: View {
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var a = CGAnswers()
    @State private var step = "mode"
    @State private var error: String?
    @State private var gearSheet = false
    @State private var gymSheet = false
    @State private var gearList: [J] = []
    @State private var gear: Set<String> = []
    /// Programma pronto, con che cosa ha considerato.
    @State private var ready: LibDraft?

    private var steps: [CGStep] { CGStep.all.filter { $0.when(a) } }
    private var index: Int { steps.firstIndex { $0.id == step } ?? 0 }
    private var last: Bool { index == steps.count - 1 }
    private var current: CGStep { steps[index] }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let importing = a.pick["mode"] == "import"
        LibPage(title: "Nuova scheda", actTitle: ready != nil ? L10n.s("Apri la scheda") : importing ? nil : last ? L10n.s("Crea la scheda") : L10n.s("Avanti"),
                act: forward, onBack: back) {
            if let ready { done(ready, t) } else {
                if !importing {
                    VStack(alignment: .leading, spacing: 6) {
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(t.rule)
                                Capsule().fill(t.libTrain).frame(width: g.size.width * CGFloat(index + 1) / CGFloat(steps.count))
                            }
                        }.frame(height: 4)
                        Text("Passo \(index + 1) di \(steps.count)").taFont(13).foregroundStyle(t.sub)
                    }.padding(.horizontal, 5).padding(.top, 6).accessibilityElement(children: .combine)
                }
                Text(L10n.s(current.title)).taFont(26, .semibold).tracking(-0.9).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 5).padding(.top, 16).accessibilityAddTraits(.isHeader)
                if !current.help.isEmpty {
                    Text(L10n.s(current.help)).taFont(15).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 5).padding(.top, 4)
                }
                content(t).padding(.top, 16)
                if a.pick["mode"] == "guided", index > 0, !last {
                    Button("Salta e vedi l’anteprima") { create(skip: true) }
                        .buttonStyle(TAPressStyle()).taFont(15, .semibold).foregroundStyle(t.libTrain).frame(maxWidth: .infinity, minHeight: 44).padding(.top, 10)
                }
            }
        }
        .onAppear {
            if gearList.isEmpty {
                gearList = core.get("training.programs.gear").array
                gear = Set(gearList.filter { $0["on"].bool }.map { $0["id"].str })
                // Cattura di un passo: `--step <id>` con `--demo` e `--snapshot`.
                if TrainingDemoPrep.has("--step"), let s = CraftLaunch.value("--step") {
                    a.pick["advanced"] = "yes"
                    if s == "muscles" { a.more = ["Schiena", "Glutei"]; a.less = ["Addome"] }
                    if s == "include" { a.include = [1, 12] }
                    if s == "ready" { create(skip: false) } else { step = s }
                }
            }
        }
        .sheet(isPresented: $gearSheet, onDismiss: { a.gear = gear }) { LibGearSheet(list: gearList, selected: $gear) }
        .sheet(isPresented: $gymSheet) { CKGymSheet { id in if let id { a.pick["gym"] = "\(id)" } }.environmentObject(core) }
        .alert("Non è riuscito", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("OK") {} } message: { Text(L10n.s(error ?? "")) }
    }

    // MARK: Avanti e indietro

    private func back() {
        if ready != nil { CraftMotion.run { ready = nil }; return }
        if index == 0 { router.back() } else { let p = steps[index - 1].id; CraftMotion.run { step = p } }
    }
    private func forward() {
        if let ready { LibBridge.shared.draft = ready; router.open("anteprima"); return }
        if last { create(skip: false) } else { let n = steps[index + 1].id; CraftMotion.run { step = n } }
    }

    private func create(skip: Bool) {
        let active = core.get("training.programs.list").array.first { $0["active"].bool }?["name"].string
        let name = a.name.trimmingCharacters(in: .whitespaces)
        var d: LibDraft
        if a.pick["mode"] == "zero" {
            d = LibDraft(name: name.isEmpty ? L10n.s("Nuova scheda") : name, days: (1...a.sessions).map { LibDraftDay(name: String(localized: "Seduta \($0)")) })
            d.goal = a.pick["goal"]!; d.perWeek = a.sessions
        } else {
            let req = a.request(seed: TrainingDemoPrep.has("--step") ? 7 : Int.random(in: 1...1_000_000))
            do { d = LibDraft(try core.call("training.programs.generate", req)) }
            catch let e as CoreFailure { error = e.message; return } catch { self.error = "La scheda non si è creata."; return }
            // Nome e giorni si salvano nella lingua di chi legge: da lì in poi sono suoi.
            for i in d.days.indices { d.days[i].name = L10n.s(d.days[i].name) }
            d.name = name.isEmpty ? L10n.core(d.name) : name
            d.generator = (try? JSONSerialization.data(withJSONObject: req, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) }
        }
        d.color = a.color; d.icon = a.icon
        d.replaces = active
        if skip || d.applied.isEmpty { LibBridge.shared.draft = d; router.open("anteprima") } else { CraftMotion.run { ready = d } }
    }

    // MARK: Passi

    @ViewBuilder private func content(_ t: CraftTheme) -> some View {
        if !current.options.isEmpty {
            VStack(spacing: 8) {
                ForEach(current.options, id: \.value) { o in
                    CKChoice(title: o.title, sub: o.sub, on: a.pick[step] == o.value) { a.pick[step] = o.value }
                }
            }
            if step == "mode", a.pick["mode"] == "import" { LibImportPanel().padding(.top, 12) }
            if step == "reps" { LibCard { LibStep(label: "Settimane del ciclo", value: $a.cycles, range: 1...12) }.padding(.top, 10) }
        } else {
            switch step {
            case "sessions": sessions(t)
            case "split": split(t)
            case "minutes": minutes(t)
            case "gym": gym(t)
            case "muscles": muscles(t)
            case "include": include(t)
            case "equipment":
                LibCard(pad: libTight) {
                    CKLines(count: CGAnswers.moves.count) { i in
                        let m = CGAnswers.moves[i]
                        CKMenuRow(title: m.1, options: [("", "Indifferente"), ("machines", "Macchine"), ("free", "Pesi liberi")], value: entry(\.equipment, m.0))
                    }
                }
            case "accessories":
                LibCard(pad: libTight) {
                    CKLines(count: CGAnswers.muscles.count) { i in
                        let m = CGAnswers.muscles[i]
                        CKMenuRow(title: m, options: [("", "Indifferente"), ("machines", "Macchine"), ("free", "Pesi liberi"), ("none", "Nessuno")], value: entry(\.accessories, m))
                    }
                }
            case "balance": balance(t)
            case "reps_by": repsRows(\.reps)
            case "reps_secondary": repsRows(\.reps2)
            case "rir_by":
                LibCard(pad: libTight) {
                    CKLines(count: CGAnswers.moves.count) { i in
                        let m = CGAnswers.moves[i]
                        CKMenuRow(title: m.1, options: [("", "Decide la guida")] + (0...5).map { ("\($0)", String(localized: "\($0) di riserva")) }, value: entry(\.rir, m.0))
                    }
                }
            default: name(t)
            }
        }
    }

    /// Voce di un dizionario di scelte: vuota = non scelta.
    private func entry(_ path: WritableKeyPath<CGAnswers, [String: String]>, _ key: String) -> Binding<String> {
        Binding(get: { a[keyPath: path][key] ?? "" }, set: { a[keyPath: path][key] = $0.isEmpty ? nil : $0 })
    }

    private func repsRows(_ path: WritableKeyPath<CGAnswers, [String: String]>) -> some View {
        LibCard(pad: libTight) {
            CKLines(count: CGAnswers.moves.count) { i in
                let m = CGAnswers.moves[i]
                CKMenuRow(title: m.1, options: [("", "Decide la guida"), ("very_low", "3–5"), ("low", "5–8"), ("medium", "8–12"), ("high", "12–15"), ("very_high", "15–20")], value: entry(path, m.0))
            }
        }
    }

    private func sessions(_ t: CraftTheme) -> some View {
        LibCard {
            HStack(spacing: 4) {
                ForEach(1...7, id: \.self) { n in
                    let on = a.sessions == n
                    Button { a.sessions = n; a.pick["split"] = "auto" } label: {
                        Text("\(n)").taFont(20, on ? .semibold : .regular).frame(maxWidth: .infinity, minHeight: 56)
                            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(on ? t.libTrain : t.rule, lineWidth: on ? 1.5 : 1) }
                            .contentShape(Rectangle())
                    }.buttonStyle(TAPressStyle()).accessibilityLabel(L10n.s(n == 1 ? L10n.s("1 seduta") : "\(n) sedute")).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    static let splitNames: [String: (String, String)] = [
        "auto": ("Nessuna preferenza", "Sceglie la guida in base alle sedute."),
        "full_body": ("Corpo intero", "Ogni seduta allena tutto."),
        "upper_lower": ("Parte alta e parte bassa", "Si comincia dalla parte alta."),
        "lower_upper": ("Parte bassa e parte alta", "Si comincia dalla parte bassa."),
        "upper_lower_accessory": ("Alta, bassa e accessori", "Una seduta in più per i muscoli piccoli."),
        "ppl": ("Spinta, tirata, gambe", "Una seduta per ogni tipo di movimento."),
        "ppl_upper_lower": ("Spinta, tirata, gambe, alta, bassa", L10n.s("I due schemi insieme.")),
        "movement": ("Per movimento", "Spinta, tirata, cerniera, squat e accessori."),
        "by_muscle": ("Un muscolo a seduta", L10n.s("Petto, schiena, gambe, spalle, braccia.")),
    ]
    private func split(_ t: CraftTheme) -> some View {
        let list = core.get("training.programs.splits", ["sessions": a.sessions]).array
        return VStack(spacing: 8) {
            ForEach(list) { s in
                let id = s["id"].str, on = a.pick["split"] == id
                let text = Self.splitNames[id] ?? (id, "")
                let shape = RoundedRectangle(cornerRadius: 18)
                Button { a.pick["split"] = id } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.s(text.0)).taFont(16, .semibold)
                                Text(L10n.s(text.1)).taFont(13).foregroundStyle(t.sub)
                            }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                            if on { CraftIcon(name: "check", size: 18).foregroundStyle(t.libTrain) }
                        }
                        if on {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(alignment: .top, spacing: 14) {
                                    ForEach(Array(s["days"].array.enumerated()), id: \.offset) { _, d in
                                        VStack(spacing: 4) {
                                            CKMiniBody(muscles: d["muscles"].array.map(\.str))
                                            Text(L10n.s(d["name"].str.components(separatedBy: " · ").last ?? "")).taFont(13).foregroundStyle(t.sub).lineLimit(1).fixedSize()
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                    .background(shape.fill(t.surface))
                    .overlay { if on { shape.strokeBorder(t.libTrain, lineWidth: 1.5) } }
                    .contentShape(shape)
                }.buttonStyle(TAPressStyle()).foregroundStyle(t.ink).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    static let bands: [(Int, String)] = [(20, "Fino a 20 min"), (40, "20–40 min"), (60, "40–60 min"), (90, "60–90 min"), (120, "90–120 min"), (150, "Oltre 2 ore")]
    @ViewBuilder private func minutes(_ t: CraftTheme) -> some View {
        if !a.byDay {
            VStack(spacing: 8) {
                ForEach(Self.bands, id: \.0) { b in CKChoice(title: b.1, on: a.pick["minutes"] == "\(b.0)") { a.pick["minutes"] = "\(b.0)" } }
            }
        } else {
            LibCard(pad: libTight) {
                CKLines(count: a.sessions) { i in
                    CKMenuRow(title: String(localized: "Seduta \(i + 1)"), options: Self.bands.map { ("\($0.0)", $0.1) },
                              value: Binding(get: { "\(i < a.dayMinutes.count ? a.dayMinutes[i] : 60)" }, set: { v in
                        while a.dayMinutes.count <= i { a.dayMinutes.append(60) }
                        a.dayMinutes[i] = Int(v) ?? 60
                    }))
                }
            }
        }
        LibCard(pad: libTight) {
            CKToggle(title: "Un tempo diverso per seduta", on: Binding(get: { a.byDay }, set: { on in
                if on { a.dayMinutes = Array(repeating: Int(a.pick["minutes"]!) ?? 60, count: a.sessions) }
                CraftMotion.run { a.byDay = on }
            }))
        }.padding(.top, 10)
    }

    private func gym(_ t: CraftTheme) -> some View {
        let gyms = core.get("training.gyms.list").array
        return VStack(spacing: 8) {
            ForEach(gyms) { g in
                let id = g["active"].bool ? "current" : g["id"].str
                let n = g["equipment"].array.count
                CKChoice(title: g["name"].str, sub: g["active"].bool ? String(localized: "In uso · \(n) tipi di attrezzi") : String(localized: "\(n) tipi di attrezzi"), on: a.pick["gym"] == id) { a.pick["gym"] = id }
            }
            CKChoice(title: "Qualsiasi palestra", sub: "Tutti gli attrezzi del catalogo.", on: a.pick["gym"] == "all") { a.pick["gym"] = "all" }
            CKChoice(title: "Scelgo gli attrezzi", sub: a.pick["gym"] == "gear" ? (gear.isEmpty ? L10n.s("Solo corpo libero") : String(localized: "\(gear.count) scelti · tocca per cambiare")) : L10n.s("Uno per uno, solo per questa scheda."), on: a.pick["gym"] == "gear") {
                a.pick["gym"] = "gear"; gearSheet = true
            }
            Button { gymSheet = true } label: {
                HStack(spacing: 8) { CraftIcon(name: "plus", size: 18); Text("Aggiungi una palestra").taFont(15, .semibold) }.frame(maxWidth: .infinity, minHeight: 44)
            }.buttonStyle(TAPressStyle()).foregroundStyle(t.libTrain)
        }
    }

    private func muscles(_ t: CraftTheme) -> some View {
        let sets = Dictionary(CGAnswers.muscles.map { ($0, a.more.contains($0) ? 10 : a.less.contains($0) ? 0 : 1) }, uniquingKeysWith: { x, _ in x })
        return LibCard {
            TABodyMapView(sets: sets, width: 180).frame(maxWidth: .infinity)
            CKLines(count: CGAnswers.muscles.count) { i in
                let m = CGAnswers.muscles[i], more = a.more.contains(m), less = a.less.contains(m)
                Button { cycle(m) } label: {
                    HStack {
                        Text(L10n.s(m)).taFont(15, more || less ? .semibold : .regular).frame(maxWidth: .infinity, alignment: .leading)
                        Text(L10n.s(more ? L10n.s("Più spazio") : less ? L10n.s("Meno spazio") : "")).taFont(15, .semibold).foregroundStyle(more ? t.libTrain : t.sub)
                    }.frame(minHeight: 48).contentShape(Rectangle())
                }.buttonStyle(TAPressStyle()).accessibilityLabel(L10n.s(m)).accessibilityValue(L10n.s(more ? L10n.s("Più spazio") : less ? L10n.s("Meno spazio") : L10n.s("Uguale")))
            }
        }
    }
    private func cycle(_ m: String) {
        if let i = a.more.firstIndex(of: m) { a.more.remove(at: i); a.less.append(m) }
        else if let i = a.less.firstIndex(of: m) { a.less.remove(at: i) }
        else if a.more.count < 5 { a.more.append(m) }
        else { a.less.append(m) }
    }

    private func include(_ t: CraftTheme) -> some View {
        VStack(spacing: 10) {
            if !a.include.isEmpty {
                LibCard(pad: libTight) {
                    LibRows(items: a.include.map { id in
                        let e = core.get("training.exercises.get", ["id": id])
                        return LibRowItem(id: "\(id)", lead: AnyView(FigureView(exercise: e).frame(width: 44)), title: e["name"].str, sub: e["muscle"].str,
                                          trailing: AnyView(Button { a.include.removeAll { $0 == id } } label: { CraftIcon(name: "x", size: 16).foregroundStyle(t.sub).frame(width: 44, height: 44).contentShape(Rectangle()) }
                                            .buttonStyle(TAPressStyle()).accessibilityLabel("Togli \(L10n.s(e["name"].str))")))
                    })
                }
            }
            LibButton(title: a.include.isEmpty ? L10n.s("Scegli gli esercizi") : L10n.s("Aggiungi altri"), style: .secondary, icon: "search") {
                LibBridge.shared.pick = LibPickRequest(title: "Esercizi da includere") { ids in for id in ids where !a.include.contains(id) { a.include.append(id) } }
                router.show("cerca")
            }
        }
    }

    private func balance(_ t: CraftTheme) -> some View {
        LibCard {
            CKLines(count: CGAnswers.balances.count) { i in
                let b = CGAnswers.balances[i], v = a.balance[b.0] ?? 50
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("\(b.1) \(Int(v))%").frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(b.2) \(100 - Int(v))%").foregroundStyle(t.sub)
                    }.taFont(15, .semibold)
                    Slider(value: Binding(get: { v }, set: { a.balance[b.0] = $0 == 50 ? nil : $0 }), in: 0...100, step: 5)
                        .tint(t.libTrain).frame(minHeight: 44).accessibilityLabel("\(b.1) rispetto a \(b.2)").accessibilityValue("\(Int(v))%")
                }.padding(.vertical, 8)
            }
        }
    }

    private func name(_ t: CraftTheme) -> some View {
        VStack(spacing: 10) {
            LibCard(pad: EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)) { LibField(label: "Nome", text: $a.name, prompt: "Lo sceglie la guida") }
            LibCard { CKLookPicker(color: $a.color, icon: $a.icon) }
        }
    }

    private func done(_ d: LibDraft, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                CKBadge(color: d.color, icon: d.icon, size: 48)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Scheda pronta").taFont(13).foregroundStyle(t.sub)
                    Text(L10n.s(d.name)).taFont(24, .semibold).tracking(-0.8).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(.horizontal, 5).padding(.top, 14)
            CEApplied(lines: d.applied, open: true)
            LibCard(pad: libTight) {
                LibRows(items: d.days.map { day in
                    LibRowItem(id: day.id.uuidString, lead: AnyView(CKMiniBody(muscles: Array(Set(day.exercises.map(\.muscle))), height: 44)), title: day.name,
                               sub: String(localized: "\(day.exercises.count) esercizi · \(day.totalSets) serie"))
                })
            }
        }
    }
}
