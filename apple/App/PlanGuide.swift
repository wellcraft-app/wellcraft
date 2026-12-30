import SwiftUI

// «Nuovo programma» di cardio e di mobilità: una domanda alla volta, come la guida della pesistica. Ciò che l'app sa già si mostra
// e non si chiede. Il programma lo compone il nucleo (`plans.generate`), che non scrive: si salva solo con «Salva e attiva».

/// Ciò che WellCraft sa già quando la guida si apre.
struct PlanKnown: Equatable {
    var strengthOn = false, strength = 0, strengthDays: [Int] = [], program = ""
    var sports: [CardioSport] = []
    /// Le volte per sport del programma di cardio attivo; vuoto se non c'è. Il piano di corsa è un elenco, non una settimana: non dice quante volte.
    var cardio: [String: Int] = [:], cardioName = ""
    /// Registrazioni degli ultimi 30 giorni, per sport.
    var recent: [String: Int] = [:]
    /// Da quante registrazioni la durata si legge da lì, e «Quanto fai adesso?» non serve.
    static let enough = 3

    @MainActor static func read(_ core: CoreStore) -> PlanKnown {
        var k = PlanKnown()
        k.sports = TrainAreas.loggable(core); k.strengthOn = TrainAreas.on(core, .strength)
        if k.strengthOn, let p = core.get("training.programs.list").array.first(where: { $0["active"].bool }), let id = p["id"].int {
            let days = core.get("training.programs.get", ["id": id])["days"].array.filter { $0["kind"].str != "rest" }
            k.program = p["name"].str; k.strength = days.count
            k.strengthDays = Set(days.flatMap { $0["weekdays"].str.split(separator: ",").compactMap { Int($0) } }).sorted()
        }
        if TrainAreas.on(core, .cardio) {
            let p = core.get("plans.get", ["area": "cardio"])
            if !p.isNull, !p["legacy"].bool {
                k.cardioName = p["name"].str
                for s in p["sessions"].array where k.sports.contains(where: { $0.id == s["sport"].str }) { k.cardio[s["sport"].str, default: 0] += max(1, s["weekdays"].array.count) }
            }
        }
        for s in k.sports { k.recent[s.id] = core.get("cardio.list", ["sport": s.id, "from": MacFmt.shift(core.today, days: -30), "to": core.today]).array.filter { ($0["duration_s"].double ?? 0) > 0 }.count }
        return k
    }
}

struct PlanMove: Equatable, Identifiable {
    var id = UUID(), name = "", seconds = 30, both = false, zone = ""
    static let zones = ["collo", "spalle", "braccia", "petto", "schiena", "fianchi", "gambe", "polpacci", "piedi"]
    /// Il nucleo le scrive minuscole, il catalogo dei testi con l'iniziale maiuscola.
    static func title(_ z: String) -> String { L10n.s(z.prefix(1).uppercased() + z.dropFirst()) }
}

struct PlanAnswers: Equatable {
    var goal = "regular", distance = ""
    /// Le volte per sport, e l'ordine in cui la persona li ha scelti: a parità decide quello.
    var counts: [String: Int] = [:], order: [String] = []
    /// Le sedute di pesistica dette qui; vuoto = quelle della scheda attiva.
    var strength: Int?
    /// I giorni della pesistica detti qui; vuoto = nessun giorno fisso, e nella scheda non si scrive niente.
    var strengthDays: Set<Int> = []
    var days: Set<Int> = [], priority = "even", levels: [String: String] = [:], minutes = 30
    var times = 2, stretch = 5
    /// Il cardio detto qui al posto di quello attivo.
    var otherCardio = false
    var zones: [String] = [], own: [PlanMove] = [], routine = "", when = "any"

    var total: Int { counts.values.reduce(0, +) }
    mutating func set(_ sport: String, _ n: Int) {
        counts[sport] = n == 0 ? nil : n
        if n == 0 { order.removeAll { $0 == sport } } else if !order.contains(sport) { order.append(sport) }
    }

    func strengthCount(_ k: PlanKnown) -> Int { k.strengthOn ? strength ?? k.strength : 0 }

    /// Le domande da fare, nell'ordine. Le altre sono già risolte.
    func steps(_ area: String, _ k: PlanKnown) -> [String] {
        let n = strengthCount(k), asks = k.strengthOn && (k.strength == 0 || strength != nil)
        var l: [String] = []
        if area == "cardio" {
            l = ["goal", "sports"]
            if asks { l.append("strength") }
            if n > 0, k.strengthDays.isEmpty || n != k.strength { l.append("strength_days") }
            l.append("days")
            if n > 0 { l.append("priority") }
            if order.contains(where: { (k.recent[$0] ?? 0) < PlanKnown.enough }) { l.append("level") }
            l.append("minutes"); return l
        }
        let known = !k.cardio.isEmpty && !otherCardio
        l = ["times", "stretch"]
        if asks { l.append("strength") }
        if !k.sports.isEmpty, !known { l.append("cardio") }
        l += ["zones", "own"]
        if n > 0 || total > 0 || known { l.append("when") }
        return l
    }

    static func number(_ s: String) -> Double? { Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) }

    /// Gli argomenti di `plans.generate`.
    func request(_ area: String, _ k: PlanKnown, miles: Bool) -> [String: Any] {
        let steps = steps(area, k)
        var r: [String: Any] = ["area": area]
        if steps.contains("strength") { r["strength_sessions"] = strengthCount(k) }
        if steps.contains("strength_days"), !strengthDays.isEmpty { r["strength_weekdays"] = strengthDays.sorted() }
        if area == "cardio" {
            r["goal"] = goal; r["minutes"] = minutes; r["weekdays"] = days.sorted()
            if goal == "distance", let d = Self.number(distance) { r["distance_m"] = d * (miles ? CardioText.mile : 1000) }
            if steps.contains("priority") { r["priority"] = priority }
            r["sports"] = order.map { s -> [String: Any] in
                var x: [String: Any] = ["sport": s, "count": counts[s] ?? 0]
                if (k.recent[s] ?? 0) < PlanKnown.enough { x["level"] = levels[s] ?? "beginner" }
                return x
            }
        } else {
            r["times"] = times; r["minutes"] = stretch; r["zones"] = zones
            if steps.contains("cardio") { r["sports"] = order.map { ["sport": $0, "count": counts[$0] ?? 0] as [String: Any] } }
            if steps.contains("when") { r["when"] = when }
            if !own.isEmpty {
                r["own"] = own.map { m -> [String: Any] in
                    var x: [String: Any] = ["name": m.name, "seconds": m.seconds, "sides": m.both ? 2 : 1]
                    if !m.zone.isEmpty { x["zone"] = m.zone }
                    return x
                }
            }
            if routine.hasPrefix("id:"), let id = Int(routine.dropFirst(3)) { r["routine"] = ["id": id] } else if routine.hasPrefix("key:") { r["routine"] = ["key": String(routine.dropFirst(4))] }
        }
        return r
    }

    /// Le risposte del programma attivo, se l'ha fatto la guida: si riparte da lì. Pesistica e cardio degli altri si rileggono sempre.
    static func from(_ j: J, _ area: String, _ k: PlanKnown, miles: Bool) -> PlanAnswers {
        var a = PlanAnswers()
        guard !j.isNull else { return a }
        if area == "cardio" {
            a.goal = j["goal"].string ?? a.goal; a.priority = j["priority"].string ?? a.priority; a.minutes = j["minutes"].int ?? a.minutes
            a.days = Set(j["weekdays"].array.compactMap(\.int))
            if let m = j["distance_m"].double { a.distance = Fmt.typed(m / (miles ? CardioText.mile : 1000), digits: 2) }
            for s in j["sports"].array where k.sports.contains(where: { $0.id == s["sport"].str }) { a.set(s["sport"].str, s["count"].int ?? 0); a.levels[s["sport"].str] = s["level"].string }
        } else {
            a.times = j["times"].int ?? a.times; a.stretch = j["minutes"].int ?? a.stretch; a.when = j["when"].string ?? a.when
            a.zones = j["zones"].array.map(\.str)
            a.own = j["own"].array.map { PlanMove(name: $0["name"].str, seconds: $0["seconds"].int ?? 30, both: $0["sides"].int == 2, zone: $0["zone"].str) }
        }
        return a
    }
}

/// Il programma proposto, con la settimana in cui cade. Finché non si salva, spostamenti e «Lascia così» restano qui.
struct PlanDraft {
    private(set) var plan: [String: Any], week: J
    let strengthDays: [[String: Any]], notes: [String]
    /// La pesistica detta nella guida: finché non si salva, il controllo della settimana la legge da qui.
    let said: [String: Any]
    private var kept: Set<String> = [], past: [(plan: [String: Any], week: J, kept: Set<String>)] = []
    var area: String { plan["area"] as? String ?? "" }
    var sessions: [J] { J(plan)["sessions"].array }
    var canUndo: Bool { !past.isEmpty }
    var name: String { get { plan["name"] as? String ?? "" } set { plan["name"] = newValue } }

    /// La settimana con i «Lascia così» detti qui.
    var shown: J {
        var w = week.dict
        w["conflicts"] = week["conflicts"].array.map { c in var d = c.dict; d["kept"] = kept.contains(c["key"].str); return d }
        return J(w)
    }

    @MainActor init(_ core: CoreStore, _ area: String, _ a: PlanAnswers, _ k: PlanKnown) throws {
        let asked = a.request(area, k, miles: CardioText.miles(core)), r = try core.read("plans.generate", asked.merging(["date": core.today]) { own, _ in own })
        var p = r["plan"].dict
        // Nomi salvati nella lingua di chi legge: da lì in poi sono suoi.
        p["name"] = WeekText.plan(r["plan"]["name"].str)
        p["sessions"] = r["plan"]["sessions"].array.map { s in var d = s.dict; d["name"] = WeekText.name(s["name"].str); return d }
        plan = p; week = r["week"]; strengthDays = r["strength_days"].array.map(\.dict); said = asked.filter { $0.key.hasPrefix("strength_") }
        notes = r["notes"].array.map { Self.note($0.str, r["left_out"].array.map(\.str)) }
    }
    /// Le note del nucleo nella lingua dell'app.
    private static func note(_ s: String, _ out: [String]) -> String {
        if s.hasPrefix("Con questo tempo restano fuori") { return String(localized: "Con questo tempo restano fuori: \(out.map { PlanMove.title($0).lowercased() }.joined(separator: ", ")).") }
        if s.hasPrefix("«"), let end = s.range(of: "» dura più di una seduta") { return String(localized: "«\(L10n.s(String(s[s.index(after: s.startIndex)..<end.lowerBound])))» dura più di una seduta: non è entrato.") }
        return L10n.core(s)
    }

    @MainActor private mutating func change(_ core: CoreStore, _ index: Int, _ edit: (inout [String: Any]) -> Void) throws {
        var list = sessions.map(\.dict)
        guard list.indices.contains(index) else { return }
        let was = (plan: plan, week: week, kept: kept)
        edit(&list[index])
        var p = plan; p["sessions"] = list
        // Il nome si può svuotare mentre si scrive: non deve fermare il controllo.
        var asked = p; if name.trimmingCharacters(in: .whitespaces).isEmpty { asked["name"] = WeekText.area(area) }
        week = try core.read("week.check", said.merging(["plan": asked, "date": core.today]) { _, own in own })
        plan = p; kept = []; past.append(was)
    }
    @MainActor mutating func move(_ core: CoreStore, _ x: WeekItem, _ to: Int?) throws {
        guard x.area == area, x.day > 0 || to != nil else { return }
        try change(core, x.index) { $0["weekdays"] = Set(x.days.filter { $0 != x.day } + (to.map { [$0] } ?? [])).sorted() }
    }
    @MainActor mutating func target(_ core: CoreStore, _ index: Int, _ m: Double) throws { try change(core, index) { $0["target_m"] = m } }
    mutating func keep(_ key: String, _ on: Bool) { if on { kept.insert(key) } else { kept.remove(key) } }
    mutating func undo() { if let p = past.popLast() { let own = name; plan = p.plan; week = p.week; kept = p.kept; name = own } }

    /// Salva e attiva. Ciò che era stato lasciato così si ricorda anche nella settimana vera.
    @MainActor func save(_ core: CoreStore) throws -> J {
        var a = plan; a["activate"] = true; a["date"] = core.today
        if name.trimmingCharacters(in: .whitespaces).isEmpty { a["name"] = WeekText.area(area) }
        if !strengthDays.isEmpty { a["strength_days"] = strengthDays }
        var r = try core.run("plans.save", a).dict
        let mark = { (c: J) -> String in ([c["rule"].str, String(c["day"].int ?? 0)] + c["sessions"].array.map { WeekText.name($0["name"].str) }).joined(separator: "|") }
        let mine = Set(week["conflicts"].array.filter { kept.contains($0["key"].str) }.map(mark))
        for c in J(r)["conflicts"].array where !c["kept"].bool && mine.contains(mark(c)) {
            if let k = try? core.run("week.keep", ["key": c["key"].str, "date": core.today]) { r["conflicts"] = k["conflicts"].raw }
        }
        return J(r)
    }
}

// MARK: - La guida

struct PlanGuide: View {
    let area: String
    let done: (J?) -> Void
    /// Solo per le prove: risposte già date e passo da mostrare («pronto» = la settimana).
    private var trial: (answers: PlanAnswers, step: String)?
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var known = PlanKnown()
    @State private var a = PlanAnswers()
    /// Com'erano le risposte all'apertura.
    @State private var first = PlanAnswers()
    @State private var step = ""
    @State private var draft: PlanDraft?
    @State private var error: String?
    @State private var own = PlanMove()
    @State private var width: CGFloat = 900
    @State private var loaded = false
    @FocusState private var focus: String?
    @ScaledMetric(relativeTo: .body) private var tick: CGFloat = 120

    init(area: String, done: @escaping (J?) -> Void) { self.area = area; self.done = done }
    init(area: String, answers: PlanAnswers, step: String, done: @escaping (J?) -> Void) { self.init(area: area, done: done); trial = (answers, step) }

    private var steps: [String] { a.steps(area, known) }
    private var index: Int { steps.firstIndex(of: step) ?? 0 }
    private var last: Bool { index == steps.count - 1 }
    private var wide: Bool { DeskTouch.least == 0 && width > 700 }
    private var miles: Bool { CardioText.miles(core) }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        WeekRoom {
            VStack(alignment: .leading, spacing: 18) {
                DeskPair(align: .firstTextBaseline) {
                    Text(area == "cardio" ? "Nuovo programma di cardio" : "Nuovo programma di mobilità").deskType(.head, .semibold).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                } second: {
                    if draft == nil, loaded { Text("Passo \(index + 1) di \(steps.count)").deskType(.note).foregroundStyle(t.sub).monospacedDigit() }
                }
                if let draft { preview(draft, t); problem(t); foot(t) } else if loaded {
                    if !wide { progress(t) }
                    HStack(alignment: .top, spacing: 28) {
                        if wide { answers(t).frame(width: 236) }
                        VStack(alignment: .leading, spacing: 18) {
                            question(t).id(step).transition(.opacity)
                            problem(t); foot(t)
                        }.frame(maxWidth: 640, alignment: .topLeading)
                        if wide { Spacer(minLength: 0) }
                    }
                }
            }.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
        .deskUnsaved(loaded && (a != first || draft != nil))
        .onAppear(perform: load)
    }

    private func load() {
        guard !loaded else { return }
        known = PlanKnown.read(core)
        let now = core.get("plans.get", ["area": area])
        a = trial?.answers ?? PlanAnswers.from(now["answers"], area, known, miles: miles); first = a
        step = steps[0]; loaded = true
        if let s = trial?.step { if s == "pronto" { make() } else if steps.contains(s) { step = s } }
    }

    // MARK: avanti e indietro

    private func go(_ id: String) { withAnimation(CraftMotion.animation(.fade)) { step = id; error = nil; draft = nil } }
    private func back() { if draft != nil { go(steps[steps.count - 1]) } else if index > 0 { go(steps[index - 1]) } }
    private func forward() {
        if draft != nil { save(); return }
        if step == "own" { addOwn() }
        if let e = missing { withAnimation(CraftMotion.animation(.fade)) { error = e }; return }
        if last { make() } else { go(steps[index + 1]) }
    }
    /// Che cosa manca per andare avanti da questa domanda.
    private var missing: String? {
        if step == "goal", a.goal == "distance" { let m = (PlanAnswers.number(a.distance) ?? 0) * (miles ? CardioText.mile : 1000); if !(100...500_000).contains(m) { return L10n.s("Scrivi a che distanza vuoi arrivare.") } }
        if step == "sports", a.total == 0 { return L10n.s("Scegli almeno una seduta.") }
        return nil
    }
    private func make() {
        if area == "cardio", a.total == 0 { go("sports"); error = L10n.s("Scegli almeno una seduta."); return }
        do { let d = try PlanDraft(core, area, a, known); withAnimation(CraftMotion.animation(.fade)) { draft = d; error = nil } }
        catch let e as CoreFailure { error = e.message } catch { self.error = L10n.s("Il programma non si è creato.") }
    }
    private func save() {
        guard let draft else { return }
        do { done(try draft.save(core)) } catch let e as CoreFailure { error = e.message } catch { self.error = L10n.s("Il programma non si è salvato.") }
    }
    private func change(_ run: (inout PlanDraft) throws -> Void) {
        guard var d = draft else { return }
        do { try run(&d); withAnimation(CraftMotion.animation(.fade)) { draft = d; error = nil } } catch let e as CoreFailure { error = e.message } catch {}
    }

    @ViewBuilder private func problem(_ t: CraftTheme) -> some View {
        if let error { Text(error).deskType(.note, .medium).foregroundStyle(t.color(0xB3261E, 0xF2B8B5)).fixedSize(horizontal: false, vertical: true) }
    }
    @ViewBuilder private func foot(_ t: CraftTheme) -> some View {
        let next = draft != nil ? L10n.s("Salva e attiva") : last ? L10n.s("Vedi la settimana") : L10n.s("Avanti")
        if DeskTouch.least > 0 {
            VStack(spacing: 10) {
                Button(action: forward) { Text(next).frame(maxWidth: .infinity) }.buttonStyle(DeskButtonStyle(kind: .primary, tall: true))
                HStack(spacing: 10) {
                    Button { done(nil) } label: { Text("Annulla").frame(maxWidth: .infinity) }.buttonStyle(.desk)
                    if index > 0 || draft != nil { Button(action: back) { Text(draft == nil ? "Indietro" : "Modifica le risposte").frame(maxWidth: .infinity) }.buttonStyle(.desk) }
                }
            }
        } else {
            HStack(spacing: 10) {
                Button("Annulla") { done(nil) }.deskCancel()
                Spacer(minLength: 8)
                if index > 0 || draft != nil { Button(draft == nil ? "Indietro" : "Modifica le risposte", action: back) }
                Button(next, action: forward).buttonStyle(.deskPrimary).keyboardShortcut(.defaultAction)
            }.buttonStyle(.desk)
        }
    }

    // MARK: le risposte date

    private func progress(_ t: CraftTheme) -> some View {
        GeometryReader { g in
            Capsule().fill(t.rule).overlay(alignment: .leading) { Capsule().fill(t.accent(.training)).frame(width: g.size.width * CGFloat(index + 1) / CGFloat(max(1, steps.count))) }
        }.frame(height: 4).accessibilityHidden(true)
    }
    private func answers(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(steps.enumerated()), id: \.element) { i, s in
                let on = i == index, said = answer(s)
                // Avanti si va una domanda alla volta; indietro, a una risposta qualsiasi.
                Button { go(s) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Self.short(s)).deskType(.note, on ? .semibold : .regular).foregroundStyle(on ? t.ink : t.sub)
                        Text(i > index ? "—" : said).deskType(.body, on ? .semibold : .regular).foregroundStyle(i > index ? t.sub : t.ink).lineLimit(1)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                    .background(on ? t.accent(.training).opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle()).disabled(i > index).help(said)
                    .accessibilityLabel(Self.short(s)).accessibilityValue(i > index ? "" : said).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
    static func short(_ s: String) -> String {
        L10n.s(["goal": "Obiettivo", "sports": "Attività", "strength": "Pesistica", "strength_days": "Giorni di pesistica", "days": "Giorni di cardio", "priority": "Che cosa viene prima", "level": "Quanto fai adesso", "minutes": "Durata",
                "times": "Volte a settimana", "stretch": "Durata", "cardio": "Cardio", "zones": "Zone", "own": "Esercizi tuoi", "when": "Momento"][s] ?? s)
    }
    static func title(_ s: String) -> String {
        L10n.s(["goal": "Che cosa vuoi fare?", "sports": "Quali attività, e quante volte ciascuna?", "strength": "Quante volte fai pesistica?", "strength_days": "In quali giorni fai pesistica?", "days": "Quali giorni hai per il cardio?",
                "priority": "Che cosa viene prima?", "level": "Quanto fai adesso?", "minutes": "Quanto tempo hai per seduta?", "times": "Quante volte a settimana?", "stretch": "Quanto tempo ogni volta?", "cardio": "Che cardio fai, e quante volte?",
                "zones": "Zone su cui vuoi lavorare", "own": "Vuoi inserire esercizi tuoi?", "when": "Quando preferisci farla?"][s] ?? s)
    }
    static func help(_ s: String) -> String {
        L10n.s(["sports": "In una settimana. Si possono unire più attività.", "strength": "Vale solo per questa proposta: la tua scheda non cambia.", "strength_days": "Servono a mettere il cardio nei giorni giusti. Salvando si scrivono anche nella tua scheda.",
                "days": "Scegli i giorni che hai, oppure lascia le sedute in sequenza.", "priority": "Conta quando pesistica e cardio cadono nello stesso giorno.", "level": "Serve a scegliere la durata di partenza.",
                "times": "Due volte è un punto di partenza: si cambia quando vuoi.", "cardio": "In una settimana. Se non ne fai, vai avanti.", "zones": "Scegline quante vuoi.", "own": "Facoltativo. Entrano per primi, il resto viene dal catalogo."][s] ?? "")
    }
    private func times(_ n: Int) -> String { n == 1 ? L10n.s("1 volta a settimana") : String(localized: "\(n) volte a settimana") }
    private func sports(_ counts: [String: Int], _ order: [String]) -> String { order.compactMap { s in counts[s].map { "\(L10n.s(CardioSport.of(s).name)) \($0)" } }.joined(separator: ", ") }
    private func answer(_ s: String) -> String {
        let none = L10n.s("Nessuno")
        switch s {
        case "goal", "priority", "minutes", "stretch", "when": return options(s).first { $0.0 == value(s).wrappedValue }?.1 ?? ""
        case "sports", "cardio": return a.total == 0 ? none : sports(a.counts, a.order)
        case "strength": return times(a.strengthCount(known))
        case "strength_days": return a.strengthDays.isEmpty ? L10n.s("Non ho giorni fissi") : WeekText.days(a.strengthDays.sorted())
        case "days": return a.days.isEmpty ? L10n.s("In sequenza") : WeekText.days(a.days.sorted())
        case "times": return times(a.times)
        case "zones": return a.zones.isEmpty ? L10n.s("Un po’ tutto") : a.zones.map(PlanMove.title).joined(separator: ", ")
        case "own":
            var l = a.own.map(\.name)
            if let r = routines.first(where: { $0.0 == a.routine }) { l.append(r.1) }
            return l.isEmpty ? none : l.joined(separator: ", ")
        default:
            return a.order.filter { (known.recent[$0] ?? 0) < PlanKnown.enough }.map { sport -> String in
                let level = a.levels[sport] ?? "beginner"
                return L10n.s(Self.levels.first { $0.0 == level }?.1 ?? "")
            }.joined(separator: ", ")
        }
    }

    // MARK: la domanda

    private func question(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.title(step)).deskType(.big, .semibold).tracking(-0.4).accessibilityAddTraits(.isHeader)
                if !Self.help(step).isEmpty { Text(Self.help(step)).deskType(.body).foregroundStyle(t.sub) }
            }.fixedSize(horizontal: false, vertical: true)
            if step == steps.first(where: { $0 == "sports" || $0 == "times" }) { knownCard(t) }
            content(t)
        }.frame(minHeight: DeskTouch.least > 0 ? 0 : 320, alignment: .topLeading)
        .onAppear { let s = step; DispatchQueue.main.async { focus = s } }
    }
    /// Ciò che l'app sa già: si vede, e si cambia solo se serve.
    @ViewBuilder private func knownCard(_ t: CraftTheme) -> some View {
        let lifts = known.strengthOn && known.strength > 0 && a.strength == nil, cardio = area == "mobility" && !known.cardio.isEmpty && !a.otherCardio
        if lifts || cardio {
            VStack(alignment: .leading, spacing: 8) {
                Text("WellCraft lo sa già").deskType(.note, .semibold).foregroundStyle(t.sub)
                if lifts {
                    let days = known.strengthDays.isEmpty ? "" : ": " + WeekText.days(known.strengthDays)
                    knownRow(L10n.s("Pesistica"), (known.strength == 1 ? L10n.s("Hai 1 seduta a settimana") : String(localized: "Hai \(known.strength) sedute a settimana")) + days) { a.strength = known.strength; go("strength") }
                }
                if cardio { knownRow(L10n.s("Cardio"), sports(known.cardio, known.sports.map(\.id))) { a.otherCardio = true; for s in known.sports { a.set(s.id, known.cardio[s.id] ?? 0) }; go("cardio") } }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(t.accent(.training).opacity(t.dark ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 14))
        }
    }
    private func knownRow(_ title: String, _ text: String, _ run: @escaping () -> Void) -> some View {
        DeskPair {
            VStack(alignment: .leading, spacing: 1) { Text(title).deskType(.body, .semibold); Text(text).deskType(.note) }.fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
        } second: { Button("Cambia", action: run).buttonStyle(.deskLink).fixedSize().accessibilityLabel("\(L10n.s("Cambia")), \(title)") }
    }

    private static let levels = [("beginner", "Comincio ora"), ("sometimes", "Ogni tanto"), ("regular", "Con regolarità")]
    private func options(_ s: String) -> [(String, String, String)] {
        let l: [(String, String, String)]
        switch s {
        case "goal": l = [("regular", "Muovermi con regolarità", ""), ("endurance", "Avere più resistenza", ""), ("distance", "Arrivare a una distanza", "")]
        case "priority": l = [("strength", "La pesistica", ""), ("cardio", "Il cardio", ""), ("even", "Alla pari", "")]
        case "minutes", "stretch":
            var m: [(String, String, String)] = (s == "minutes" ? [20, 30, 45] : [5, 10, 15]).map { (n: Int) in ("\(n)", String(localized: "\(n) minuti"), "") }
            if s == "minutes" { m.append(("60", L10n.s("60 minuti o più"), "")) }
            return m
        case "when": l = [("after", "Dopo l’allenamento", ""), ("apart", "In un momento a parte", "Nei giorni con meno sedute."), ("any", "È indifferente", "")]
        default: l = []
        }
        return l.map { ($0.0, L10n.s($0.1), L10n.s($0.2)) }
    }
    private func value(_ s: String) -> Binding<String> {
        switch s {
        case "goal": return $a.goal
        case "priority": return $a.priority
        case "when": return $a.when
        case "stretch": return Binding(get: { "\(a.stretch)" }, set: { a.stretch = Int($0) ?? 5 })
        default: return Binding(get: { "\(a.minutes)" }, set: { a.minutes = Int($0) ?? 30 })
        }
    }

    @ViewBuilder private func content(_ t: CraftTheme) -> some View {
        switch step {
        case "goal":
            choices(options(step), value(step), t)
            if a.goal == "distance" {
                HStack(spacing: 10) {
                    TextField(miles ? "Miglia" : "Chilometri", text: $a.distance).textFieldStyle(DeskFieldStyle()).deskDigits().deskWidth(110).accessibilityLabel("Distanza da raggiungere")
                    Text(verbatim: miles ? "mi" : "km").deskType(.body).foregroundStyle(t.sub)
                }
            }
        case "sports", "cardio": counters(t)
        case "strength": numbers(0...7, a.strengthCount(known), t) { a.strength = $0 }
        case "strength_days":
            ticks([("0", L10n.s("Non ho giorni fissi"))], on: { _ in a.strengthDays.isEmpty }, t) { _ in a.strengthDays = [] }
            week($a.strengthDays, t)
            if !a.strengthDays.isEmpty, a.strengthDays.count != a.strengthCount(known) { Text("Giorni e sedute non sono in numero uguale: ogni seduta può cadere in uno di questi giorni.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
        case "days":
            ticks([("0", L10n.s("In sequenza"))], on: { _ in a.days.isEmpty }, t) { _ in a.days = [] }
            week($a.days, t)
        case "level": levelRows(t)
        case "times": numbers(1...7, a.times, t) { a.times = $0 }
        case "zones":
            ticks([("", L10n.s("Un po’ tutto"))], on: { _ in a.zones.isEmpty }, t) { _ in a.zones = [] }
            ticks(PlanMove.zones.map { ($0, PlanMove.title($0)) }, on: a.zones.contains, t) { z in if a.zones.contains(z) { a.zones.removeAll { $0 == z } } else { a.zones.append(z) } }
        case "own": ownList(t)
        default: choices(options(step), value(step), t)
        }
    }

    /// Scelta singola: tocco, oppure frecce e Invio.
    private func choices(_ list: [(String, String, String)], _ value: Binding<String>, _ t: CraftTheme) -> some View {
        VStack(spacing: 6) {
            ForEach(list, id: \.0) { o in
                let on = value.wrappedValue == o.0, shape = RoundedRectangle(cornerRadius: 14)
                Button { value.wrappedValue = o.0; error = nil } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(o.1).deskType(.body, .semibold)
                            if !o.2.isEmpty { Text(o.2).deskType(.note).foregroundStyle(t.sub) }
                        }.fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        CraftIcon(name: "tick", size: 18).foregroundStyle(t.accent(.training)).opacity(on ? 1 : 0)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: max(46, DeskTouch.least))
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
    private func numbers(_ range: ClosedRange<Int>, _ value: Int, _ t: CraftTheme, _ set: @escaping (Int) -> Void) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: DeskTouch.least > 0 ? tick * 0.6 : 56), spacing: 6)], spacing: 6) {
            ForEach(Array(range), id: \.self) { n in
                let on = value == n, shape = RoundedRectangle(cornerRadius: 14)
                Button { set(n) } label: {
                    Text(verbatim: "\(n)").deskType(.big, on ? .semibold : .regular).monospacedDigit().frame(maxWidth: .infinity, minHeight: 56)
                        .background(t.surface, in: shape).overlay { shape.strokeBorder(on ? t.accent(.training) : t.rule, lineWidth: on ? 2 : 1) }.contentShape(shape)
                }.buttonStyle(CraftPressStyle()).accessibilityLabel(times(n)).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .focusable().focused($focus, equals: step).focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { k in set(min(range.upperBound, max(range.lowerBound, value + (k.key == .rightArrow ? 1 : -1)))); return .handled }
    }
    /// Scelte che si accendono e si spengono: giorni e zone.
    private func ticks(_ list: [(String, String)], on: @escaping (String) -> Bool, _ t: CraftTheme, _ tap: @escaping (String) -> Void) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: list.count == 1 ? 220 : tick), spacing: 6)], spacing: 6) {
            ForEach(list, id: \.0) { o in
                let lit = on(o.0), shape = RoundedRectangle(cornerRadius: 12)
                Button { tap(o.0) } label: {
                    HStack(spacing: 8) {
                        Text(o.1).deskType(.body, lit ? .semibold : .regular).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        CraftIcon(name: "tick", size: 15).foregroundStyle(t.accent(.training)).opacity(lit ? 1 : 0)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: max(40, DeskTouch.least))
                    .background(t.surface, in: shape).overlay { shape.strokeBorder(lit ? t.accent(.training) : t.rule, lineWidth: lit ? 2 : 1) }.contentShape(shape)
                }.buttonStyle(CraftPressStyle()).accessibilityAddTraits(lit ? .isSelected : [])
            }
        }
    }
    private func week(_ days: Binding<Set<Int>>, _ t: CraftTheme) -> some View {
        ticks((1...7).map { ("\($0)", WeekText.day($0)) }, on: { days.wrappedValue.contains(Int($0) ?? 0) }, t) { s in days.wrappedValue.formSymmetricDifference([Int(s) ?? 0]) }
    }
    private func card<C: View>(_ t: CraftTheme, @ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0) { content() }.padding(.horizontal, 14).background(t.surface, in: RoundedRectangle(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(t.rule, lineWidth: 1) }
    }
    private func counters(_ t: CraftTheme) -> some View {
        card(t) {
            ForEach(Array(known.sports.enumerated()), id: \.element.id) { i, s in
                let n = a.counts[s.id] ?? 0, name = L10n.s(s.name)
                if i > 0 { DeskLine() }
                HStack(spacing: 10) {
                    Text(name).deskType(.body, n > 0 ? .semibold : .regular).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button { a.set(s.id, n - 1) } label: { Image(systemName: "minus").frame(width: 12) }.disabled(n == 0).accessibilityLabel("\(L10n.s("Meno")), \(name)")
                    Text(verbatim: "\(n)").deskType(.head, .semibold).monospacedDigit().frame(minWidth: 24).accessibilityLabel("\(name), \(times(n))")
                    Button { a.set(s.id, n + 1); error = nil } label: { Image(systemName: "plus").frame(width: 12) }.disabled(n >= 7 || a.total >= 14).accessibilityLabel("\(L10n.s("Più")), \(name)")
                }.buttonStyle(.desk).padding(.vertical, 6)
            }
        }
    }
    private func levelRows(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(a.order.filter { (known.recent[$0] ?? 0) < PlanKnown.enough }, id: \.self) { s in
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.s(CardioSport.of(s).name)).deskType(.body, .semibold)
                    ticks(Self.levels.map { ($0.0, L10n.s($0.1)) }, on: { (a.levels[s] ?? "beginner") == $0 }, t) { a.levels[s] = $0 }
                }.accessibilityElement(children: .contain).accessibilityLabel(L10n.s(CardioSport.of(s).name))
            }
            let rest = a.order.filter { (known.recent[$0] ?? 0) >= PlanKnown.enough }
            if !rest.isEmpty { Text("Per \(rest.map { L10n.s(CardioSport.of($0).name) }.joined(separator: ", ")) la durata parte dalle tue registrazioni degli ultimi 30 giorni.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
        }
    }

    // MARK: esercizi propri

    private var routines: [(String, String)] {
        core.get("training.stretch.list").array.map { ("id:\($0["id"].int ?? 0)", L10n.s($0["name"].str)) } + core.get("training.stretch.library").array.map { ("key:" + $0["key"].str, L10n.s($0["name"].str)) }
    }
    private func addOwn() {
        own.name = own.name.trimmingCharacters(in: .whitespaces)
        guard !own.name.isEmpty else { return }
        own.name = String(own.name.prefix(80)); a.own.append(own); own = PlanMove()
    }
    @ViewBuilder private func ownList(_ t: CraftTheme) -> some View {
        if !a.own.isEmpty {
            card(t) {
                ForEach(Array(a.own.enumerated()), id: \.element.id) { i, m in
                    if i > 0 { DeskLine() }
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(m.name).deskType(.body, .medium)
                            Text([String(localized: "\(m.seconds) secondi"), m.both ? L10n.s("due lati") : nil, m.zone.isEmpty ? nil : PlanMove.title(m.zone)].compactMap { $0 }.joined(separator: " · ")).deskType(.note).foregroundStyle(t.sub)
                        }.fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        Button { a.own.removeAll { $0.id == m.id } } label: { CraftIcon(name: "x", size: 15) }.buttonStyle(.deskIcon).accessibilityLabel("Togli \(m.name)")
                    }.padding(.vertical, 6)
                }
            }
        }
        VStack(alignment: .leading, spacing: 10) {
            TextField("Nome dell’esercizio", text: $own.name).textFieldStyle(DeskFieldStyle()).accessibilityLabel("Nome dell’esercizio")
            DeskStep(String(localized: "\(own.seconds) secondi"), value: $own.seconds, in: 5...600, step: 5)
            Toggle("Un lato e poi l’altro", isOn: $own.both).toggleStyle(DeskSwitch())
            Picker("", selection: $own.zone) { Text("Nessuna").tag(""); ForEach(PlanMove.zones, id: \.self) { Text(PlanMove.title($0)).tag($0) } }.deskRow("Zona", menu: true)
            Button("Aggiungi l’esercizio", action: addOwn).buttonStyle(.desk).disabled(own.name.trimmingCharacters(in: .whitespaces).isEmpty)
        }.padding(14).background(t.surface, in: RoundedRectangle(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(t.rule, lineWidth: 1) }
        Picker("", selection: $a.routine) { Text("Nessuna").tag(""); ForEach(routines, id: \.0) { Text($0.1).tag($0.0) } }.deskRow("Copia una sequenza", menu: true)
    }

    // MARK: la settimana, prima di salvare

    private func preview(_ d: PlanDraft, _ t: CraftTheme) -> some View {
        let week = d.shown
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("La tua settimana").deskType(.big, .semibold).tracking(-0.4).accessibilityAddTraits(.isHeader)
                Text("È una proposta: non è ancora salvata. Qui si spostano solo le sedute del programma nuovo.").deskType(.body).foregroundStyle(t.sub)
            }.fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Nome del programma").deskType(.note).foregroundStyle(t.sub).accessibilityHidden(true)
                TextField("Nome del programma", text: Binding(get: { draft?.name ?? "" }, set: { draft?.name = String($0.prefix(80)) })).textFieldStyle(DeskFieldStyle()).frame(maxWidth: 420).accessibilityLabel("Nome del programma")
            }
            WeekBoard(week: week, focus: area, movable: { $0.area == area }) { x, to in change { try $0.move(core, x, to) } }
            if d.canUndo { Button("Annulla l’ultima modifica") { change { $0.undo() } }.buttonStyle(.desk).fixedSize() }
            WeekIssues(week: week, act: act, keep: { c, on in change { $0.keep(c["key"].str, on) } })
            if area == "mobility" { exercises(d, t) }
            VStack(alignment: .leading, spacing: 6) { ForEach(d.notes, id: \.self) { Text($0).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) } }.frame(maxWidth: 720, alignment: .leading)
        }
    }
    private func act(_ c: J, _ p: J) {
        switch p["kind"].str {
        case "move":
            guard let from = p["from"].int, let to = p["to"].int, let x = draft.flatMap({ d in WeekItem.all(d.week).first { $0.same(p) && $0.day == from } }) else { return }
            change { try $0.move(core, x, to) }
        case "order": change { $0.keep(c["key"].str, true) }
        case "target": if let i = p["index"].int, let m = p["target_m"].double { change { try $0.target(core, i, m) } }
        default: go(area == "cardio" ? "sports" : "times")
        }
    }
    private func exercises(_ d: PlanDraft, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Gli esercizi").deskType(.head, .semibold).accessibilityAddTraits(.isHeader)
            ForEach(Array(d.sessions.enumerated()), id: \.offset) { _, s in
                VStack(alignment: .leading, spacing: 1) {
                    Text(s["name"].str).deskType(.body, .semibold)
                    Text(s["items"].array.map { L10n.s($0["name"].str) }.joined(separator: ", ")).deskType(.body).foregroundStyle(t.sub)
                }.fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
            }
        }.frame(maxWidth: 720, alignment: .leading)
    }
}
