#if os(macOS)
import Foundation

/// Una riga della scheda da confermare: che cosa si scrive e dove.
struct AssistantRow: Codable, Hashable, Identifiable {
    var id = UUID()
    let title: String, sub: String, area: String
    /// Che cosa succede alla voce; le conversazioni di prima non lo dicono.
    enum Kind: String, Codable { case add, change, remove }
    var kind: Kind?
    /// Com'era, se cambia.
    var old: String?
    /// A che cosa appartiene: il giorno della scheda, la ricetta.
    var about: String?
    /// La scheda di Nutrizione dove si vede; le conversazioni di prima non la dicono.
    var page: String?
}
/// Un passo di «Annulla»: un comando del nucleo, con gli argomenti in JSON.
struct AssistantUndo: Codable, Hashable {
    let cmd: String, args: String
    init(_ cmd: String, _ args: [String: Any]) {
        self.cmd = cmd
        self.args = (try? JSONSerialization.data(withJSONObject: args, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
    var values: [String: Any] { (try? JSONSerialization.jsonObject(with: Data(args.utf8))) as? [String: Any] ?? [:] }
}

/// Dalle righe cambiate nell'archivio, che manda il server, a ciò che la persona legge. Una tabella che qui non si conosce
/// si mostra lo stesso, con i suoi campi: niente si scrive senza comparire.
@MainActor enum AssistantChanges {
    /// Righe di servizio, che accompagnano una voce già mostrata.
    private static let silent: Set<String> = ["catalog_adopted", "trash", "health_trash"]
    private static func hidden(_ c: J) -> Bool {
        if silent.contains(c["table"].str) || (c["table"].str == "settings" && c["row"]["key"].str == "import.last") { return true }
        // Cambiano solo le colonne che dicono chi ha scritto: per la persona è tutto come prima.
        return c["op"].str == "update" && changed(c).isEmpty
    }
    /// Di chi è una riga: se il suo contenitore nasce o sparisce con lei, si racconta con lui.
    private static let inside: [String: (parent: String, key: String)] = ["program_days": ("programs", "program_id"), "program_exercises": ("program_days", "day_id"), "program_targets": ("program_days", "day_id"),
        "workout_sets": ("workouts", "workout_id"), "recipe_items": ("recipes", "recipe_id"), "pantry_moves": ("pantry_items", "item_id"), "visit_prep": ("appointments", "appointment_id"), "food_units": ("foods", "food_id")]
    private static func side(_ c: J) -> J { c["op"].str == "delete" ? c["before"] : c["row"] }
    private static func told(_ c: J, in changes: [J]) -> Bool {
        guard c["op"].str != "update", let up = inside[c["table"].str], let id = side(c)[up.key].int else { return false }
        return changes.contains { $0["table"].str == up.parent && $0["op"].str == c["op"].str && $0["row_id"].int == id }
    }
    private static func own(_ table: String, of c: J, in changes: [J]) -> [J] {
        guard let key = inside[table]?.key else { return [] }
        return changes.filter { $0["table"].str == table && $0["op"].str == c["op"].str && side($0)[key].int == c["row_id"].int }.sorted { (side($0)["position"].int ?? 0) < (side($1)["position"].int ?? 0) }
    }

    /// Un'eliminazione vera, che passa dal cestino: togliere un esercizio da una scheda non lo è.
    static func deletes(_ steps: [J]) -> Bool { steps.contains { AssistantPage.op($0["command"].str.replacingOccurrences(of: ".", with: "_")) == .delete } }
    /// La scheda scritta, se dopo c'è ancora.
    static func program(_ changes: [J]) -> Int? {
        let l = changes.filter { ["programs", "program_days", "program_exercises", "program_targets"].contains($0["table"].str) }
        guard !l.contains(where: { $0["table"].str == "programs" && $0["op"].str == "delete" }) else { return nil }
        return (l.first { $0["table"].str == "programs" && $0["op"].str == "insert" } ?? l.first { $0["row"]["active"].int == 1 } ?? l.first)?["program_id"].int
    }

    static func rows(_ changes: [J]) -> [AssistantRow] {
        let sets = Dictionary(grouping: changes.filter { $0["table"].str == "workout_sets" && $0["op"].str == "insert" }) { $0["row"]["workout_id"].int ?? 0 }
        var out: [AssistantRow] = [], told: Set<Int> = [], moved: Set<Int> = []
        for c in changes where !hidden(c) && !Self.told(c, in: changes) {
            let table = c["table"].str
            if table == "programs", c["op"].str != "update" { out += program(c, changes); continue }
            if table == "program_days", c["op"].str != "update" { out.append(day(c, changes, about: c["about"].string)); continue }
            if table == "program_exercises", c["op"].str == "update", changed(c) == ["position"] {
                // Spostati perché ne entra o ne esce uno: si vede già. Altrimenti si dice una volta per giorno.
                guard let d = c["row"]["day_id"].int, moved.insert(d).inserted else { continue }
                let same = changes.filter { $0["table"].str == table && side($0)["day_id"].int == d }
                if same.contains(where: { $0["op"].str != "update" }) { continue }
                let l = same.filter { changed($0).contains("position") }
                out.append(AssistantRow(title: L10n.s("Ordine degli esercizi"), sub: l.map { "\(L10n.s($0["name"].str)): \($0["before"]["position"].str) → \($0["row"]["position"].str)" }.joined(separator: "\n"), area: "training", kind: .change, about: c["about"].string))
                continue
            }
            if table == "workout_sets", c["op"].str == "insert", let w = c["row"]["workout_id"].int {
                if changes.contains(where: { $0["table"].str == "workouts" && $0["op"].str == "insert" && $0["row_id"].int == w }) { continue }
                if told.insert(w).inserted { out += lifts(sets[w] ?? []) }
                continue
            }
            if table == "workouts", c["op"].str == "insert", let own = c["row_id"].int.flatMap({ sets[$0] }) {
                // Prima la seduta con ciò che la riguarda, poi gli esercizi.
                out.append(row(c, changes)); out += lifts(own); continue
            }
            var r = row(c, changes); r.page = page(c)?.rawValue
            out.append(r)
        }
        return out
    }
    private static func page(_ c: J) -> MacView? {
        let t = c["table"].str
        if t.hasPrefix("pantry") { return .nutPantry }
        if t.hasPrefix("shopping") { return .nutShopping }
        if t.hasPrefix("plan_") { return .nutPlan }
        switch t {
        case "foods", "food_units": return .nutFoods
        case "recipes", "recipe_items", "saved_meals": return .nutSaved
        case "goals", "goal_days": return .nutGoals
        case "water": return .nutHydration
        case "nutri_prefs":
            let k = side(c)["key"].str
            return k.hasPrefix("water") ? .nutHydration : k.hasPrefix("fast") ? .nutFast : .nutGoals
        default: return nil
        }
    }

    /// Una scheda intera: il nome, le settimane e, giorno per giorno, gli esercizi.
    private static func program(_ c: J, _ changes: [J]) -> [AssistantRow] {
        let days = own("program_days", of: c, in: changes), r = side(c), w = r["cycles"].int ?? 0
        let size = join([w > 0 ? (w == 1 ? L10n.s("1 settimana") : String(localized: "\(w) settimane")) : nil, days.count == 1 ? L10n.s("1 giorno") : String(localized: "\(days.count) giorni"), r["goal"].string.map(L10n.s)])
        let gone = c["op"].str == "delete"
        let head = AssistantRow(title: r["name"].str, sub: join([L10n.s("Scheda"), size, AssistantFields.rest(r, of: c) { r in "\(r["name"].str)|\(r["cycles"].str)|\(r["goal"].str)" }]), area: "training", kind: gone ? .remove : .add)
        return gone ? [head] : [head] + days.map { var d = day($0, changes, about: nil); d.kind = nil; return d }
    }
    private static func day(_ c: J, _ changes: [J], about: String?) -> AssistantRow {
        let l = own("program_exercises", of: c, in: changes).map { x in join([L10n.s(x["name"].str), sets(side(x)), AssistantFields.rest(side(x), of: x, skip: ["day_id"], say: sets)] + own("program_targets", of: c, in: changes).filter { side($0)["exercise_id"].str == side(x)["exercise_id"].str }.map(alone)) }
        // Valori propri di un esercizio che non è fra le righe nuove del giorno.
        let loose = own("program_targets", of: c, in: changes).filter { t in !own("program_exercises", of: c, in: changes).contains { side($0)["exercise_id"].str == side(t)["exercise_id"].str } }.map { join([L10n.s($0["name"].str), alone($0)]) }
        let more = AssistantFields.rest(side(c), of: c) { r in "\(r["name"].str)" }
        return AssistantRow(title: L10n.s(side(c)["name"].str), sub: ([more] + (l.isEmpty && loose.isEmpty ? [L10n.s("Riposo")] : l + loose)).filter { !$0.isEmpty }.joined(separator: "\n"), area: "training", kind: c["op"].str == "delete" ? .remove : .add, about: about)
    }
    /// Una voce raccontata dentro un'altra, che la nomina già.
    private static func alone(_ x: J) -> String {
        let table = x["table"].str, up = inside[table]?.key ?? "", r = side(x), w = words(table, r, x)
        let rest = AssistantFields.rest(r, of: x, skip: [up]) { let w = words(table, $0, x); return "\(w.0)|\(w.1)" }
        switch table {
        case "recipe_items": return join([w.0, rest])
        case "visit_prep": return join([w.0, w.1, rest])
        case "pantry_moves": return AssistantFields.rest(r, of: x, skip: [up]) { "\($0["delta"].str)" }
        default: return join([w.1, rest])
        }
    }
    /// «4 × 6–8, RIR 2, 70 kg, pausa 120 s».
    private static func sets(_ r: J) -> String {
        let lo = r["reps_min"].int ?? 0, hi = r["reps_max"].int ?? lo, kg = r["load_kg"].double ?? 0
        return join(["\(r["sets"].int ?? 0) × \(lo == hi ? "\(lo)" : "\(lo)–\(hi)")", r["rir"].int.map { "RIR \($0)" }, kg > 0 ? Fmt.kg(kg) : nil, r["rest_s"].int.map { String(localized: "pausa \($0) s") }])
    }

    /// Una riga per esercizio: «Panca piana», «3 × 8 con 70 kg».
    private static func lifts(_ sets: [J]) -> [AssistantRow] {
        var order: [String] = [], by: [String: [J]] = [:], whole: [String: [J]] = [:]
        for s in sets { let n = s["name"].str; if by[n] == nil { order.append(n) }; by[n, default: []].append(s["row"]); whole[n, default: []].append(s) }
        return order.map { n in
            let l = by[n] ?? [], reps = l.map { $0["reps"].int ?? 0 }, loads = Set(l.map { $0["load_kg"].double ?? 0 })
            let load = loads.first ?? 0
            let what: String
            if Set(reps).count == 1, loads.count == 1 {
                what = load > 0 ? String(localized: "\(l.count) × \(reps[0]) con \(Fmt.kg(load))") : "\(l.count) × \(reps[0])"
            } else {
                what = l.map { s in let kg = s["load_kg"].double ?? 0; return kg > 0 ? "\(s["reps"].int ?? 0) × \(Fmt.kg(kg))" : "\(s["reps"].int ?? 0)" }.joined(separator: ", ")
            }
            // Il numero della serie si dice solo se non è quello dell'elenco; il resto una volta sola, se è uguale per tutte.
            let plain = l.map { $0["set_index"].int ?? 0 } == Array(1...l.count)
            let more = (whole[n] ?? []).map { s in AssistantFields.rest(s["row"], of: s, skip: plain ? ["set_index"] : []) { "\($0["reps"].str)|\($0["load_kg"].double ?? 0)" } }
            let rest = Set(more).count == 1 ? more[0] : more.enumerated().filter { !$1.isEmpty }.map { String(localized: "serie \($0 + 1)") + ": \($1)" }.joined(separator: "\n")
            return AssistantRow(title: L10n.s(n), sub: [what, rest].filter { !$0.isEmpty }.joined(separator: rest.contains("\n") ? "\n" : ", "), area: "training", kind: .add, about: whole[n]?.first?["about"].string)
        }
    }

    private static func join(_ parts: [String?]) -> String { parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ") }
    private static func moment(_ s: String) -> String { AssistantFields.moment(s) }

    private static func row(_ c: J, _ changes: [J]) -> AssistantRow {
        let table = c["table"].str, gone = c["op"].str == "delete"
        // Un obiettivo già in vigore cambia, anche se nell'archivio è una riga nuova con la sua data.
        let from: J? = gone || !(["goals", "goal_days"].contains(table) || c["row"]["key"].str == "water_goal_ml") ? nil : [c["before"], c["replaces"]].first { !$0.isNull }
        var new = words(table, gone ? c["before"] : c["row"], c, from: from); let about = c["about"].string
        // Quanto ce n'è sta nei movimenti, che si raccontano con la voce.
        if table == "pantry_items", c["op"].str != "update" {
            let q = own("pantry_moves", of: c, in: changes).reduce(0.0) { $0 + (side($1)["delta"].double ?? 0) }
            if q > 0 { new.1 = join(["\(Fmt.n(q, digits: 2)) \(L10n.s(c["row"]["unit"].str))", new.1]) }
        }
        let say: (J) -> String = { let w = words(table, $0, c); return "\(w.0)|\(w.1)" }
        if c["op"].str != "update" {
            let rest = AssistantFields.rest(side(c), of: c, say: say), within = table == "workouts" || gone && table == "pantry_items" ? [] : inside.keys.sorted().filter { inside[$0]?.parent == table }.flatMap { own($0, of: c, in: changes) }.map(alone)
            // Di una seduta eliminata si dice quante serie aveva.
            let lost = gone && table == "workouts" ? own("workout_sets", of: c, in: changes).count : 0
            new.1 = ([join([new.1, rest, lost == 0 ? nil : lost == 1 ? L10n.s("1 serie") : String(localized: "\(lost) serie")])] + within).filter { !$0.isEmpty }.joined(separator: "\n")
        }
        if gone { return AssistantRow(title: new.0, sub: new.1, area: new.2, kind: .remove, about: about) }
        guard c["op"].str == "update" else { return AssistantRow(title: new.0, sub: new.1, area: new.2, kind: from == nil ? .add : .change, about: about) }
        if sorted(c) { return AssistantRow(title: L10n.s("Segna la nota come riordinata"), sub: "«\(c["row"]["text"].str)»", area: new.2, kind: .change) }
        let old = words(table, c["before"], c, was: true)
        // «2.200 → 2.222 kcal» dice già com'era.
        let before = from != nil ? "" : [old.0 == new.0 ? "" : old.0, old.1 == new.1 ? "" : old.1].filter { !$0.isEmpty }.joined(separator: ", ")
        // Un campo che le parole sopra non dicono si mostra in fondo, prima e dopo.
        let missing = lost(c), rest = AssistantFields.changed(c, changed(c), skip: Set(missing.map(\.0)), say: say)
        // Se cambia anche il nome, il nuovo si dice accanto al vecchio; ciò che si perde si dice sempre.
        let now = join([old.0 == new.0 ? "" : new.0, new.1] + missing.map(\.1))
        return AssistantRow(title: new.0, sub: [now, rest].filter { !$0.isEmpty }.joined(separator: "\n"), area: new.2, kind: .change, old: before.isEmpty ? nil : before, about: about)
    }

    /// I valori che c'erano e non ci sono più, con le loro parole. Gli altri li dice `AssistantFields`.
    private static func lost(_ c: J) -> [(String, String)] {
        let old = c["before"], new = c["row"]
        return old.dict.keys.sorted().filter { k in
            guard !service.contains(k), !old[k].isNull, !old[k].str.isEmpty else { return false }
            return new[k].isNull || new[k].str.isEmpty || k == "load_kg" && (old[k].double ?? 0) > 0 && (new[k].double ?? 0) == 0
        }.compactMap { k in
            switch k {
            case "load_kg": return (old[k].double ?? 0) == 0 ? nil : (k, L10n.s(c["table"].str == "program_exercises" ? "carico da scegliere" : "carico tolto"))
            case "rir": return (k, L10n.s("senza RIR"))
            case "rest_s": return (k, L10n.s("pausa non indicata"))
            case "superset": return (k, L10n.s("fuori dalla superserie"))
            case "custom", "weeks", "set_list": return (k, L10n.s("senza valori propri"))
            case "note": return (k, L10n.s("nota tolta"))
            case "expires": return (k, L10n.s("scadenza tolta"))
            default: return nil
            }
        }
    }

    private static func sorted(_ c: J) -> Bool {
        ["quick_notes", "journal"].contains(c["table"].str) && c["before"]["sorted"].str == "open" && c["row"]["sorted"].str == "done" && c["row"]["text"].str == c["before"]["text"].str
    }

    private static func words(_ table: String, _ r: J, _ c: J, was: Bool = false, from: J? = nil) -> (String, String, String) {
        let note = r["note"].string, name = L10n.s((was ? c["was"].string : nil) ?? c["name"].str)
        /// Il numero, o «prima → dopo» se cambia.
        func num(_ k: String) -> String {
            let v = k == "value" ? Double(r[k].str) : r[k].double, o = from.flatMap { k == "value" ? Double($0[k].str) : $0[k].double }
            return o.map { $0 == v ? "" : "\(Fmt.n($0, digits: 3)) → " }.map { $0 + Fmt.n(v, digits: 3) } ?? Fmt.n(v, digits: 3)
        }
        func macro() -> String { String(localized: "proteine \(num("protein")) g, carboidrati \(num("carbs")) g, grassi \(num("fat")) g") }
        func place(_ s: String?) -> String? { s.map { L10n.s($0) } }
        switch table {
        // Schede
        case "programs": return (r["name"].str, join([L10n.s(r["active"].bool ? "Scheda attiva" : "Scheda non attiva"), r["goal"].string.map(L10n.s), r["cycles"].int.map { $0 == 1 ? L10n.s("1 settimana") : String(localized: "\($0) settimane") }]), "training")
        case "program_days": return (L10n.s(r["name"].str), r["kind"].str == "rest" ? L10n.s("Riposo") : L10n.s("Giorno della scheda"), "training")
        case "program_exercises": return (name, join([sets(r), r["superset"].string.map { String(localized: "superserie \($0)") }, r["custom"].isNull ? nil : L10n.s("con valori propri")]), "training")
        case "program_targets": return (name, join([r["weeks"].isNull ? nil : L10n.s("settimane con valori propri"), r["set_list"].isNull ? nil : L10n.s("serie con valori propri"), note]), "training")
        case "workout_sets":
            let kg = r["load_kg"].double ?? 0
            return (name, join([String(localized: "serie \(r["set_index"].int ?? 0)"), r["reps"].int.map { kg > 0 ? String(localized: "\($0) ripetizioni con \(Fmt.kg(kg))") : String(localized: "\($0) ripetizioni") }, r["rir"].int.map { "RIR \($0)" }, note]), "training")
        case "gyms": return (r["name"].str, join([L10n.s("Palestra"), r["active"].bool ? L10n.s("in uso") : nil]), "training")
        case "stretch_routines": return (r["name"].str, join([L10n.s("Sequenza di mobilità"), count(r["items"].str).map { $0 == 1 ? L10n.s("1 posizione") : String(localized: "\($0) posizioni") }]), "training")
        case "timer_presets": return (r["name"].str, join([L10n.s("Timer"), (timerModes.first { $0.key == r["mode"].str }?.name).map(L10n.s), r["rounds"].int.flatMap { $0 > 1 ? String(localized: "\($0) giri") : nil }]), "training")
        // Peso e misure: il valore e basta
        case "body_metrics":
            let k = MacBodyMeasuresView.kinds.first { $0.0 == r["kind"].str }?.1 ?? "Misura del corpo"
            return ("\(L10n.s(k)): \(Fmt.n(r["value"].double, digits: 3)) \(r["unit"].str)", join([AssistantFields.day(r["date"].str), note]), "training")
        case "weight_goals":
            return (L10n.s("Obiettivo di peso"), join([String(localized: "da \(Fmt.kg(r["start_kg"].double)) a \(Fmt.kg(r["target_kg"].double))"), String(localized: "dal \(AssistantFields.day(r["start_date"].str))"), r["ended_on"].string.map { String(localized: "chiuso il \(AssistantFields.day($0))") }]), "nutrition")
        // Obiettivi, acqua, dispensa, ricette
        case "water": return (L10n.s("Acqua"), join(["\(Fmt.n(r["ml"].double, digits: 3)) ml", AssistantFields.day(r["date"].str)]), "nutrition")
        case "goals": return (L10n.s("Obiettivi del giorno"), join([num("kcal") + " kcal", macro(), String(localized: "dal \(AssistantFields.day(r["date_from"].str))"), from?["days_dropped"].bool == true ? L10n.s("uguali per tutti i giorni, al posto di quelli per giorno della settimana") : nil]), "nutrition")
        case "goal_days":
            let days = L10n.locale.calendar.standaloneWeekdaySymbols, w = r["weekday"].int ?? 1
            return (days.indices.contains(w % 7) ? days[w % 7].capitalized(with: L10n.locale) : L10n.s("Obiettivi del giorno"), join([num("kcal") + " kcal", macro(), String(localized: "dal \(AssistantFields.day(r["date_from"].str))")]), "nutrition")
        case "nutri_prefs" where r["key"].str == "water_goal_ml": return (L10n.s("Obiettivo di acqua"), "\(num("value")) ml", "nutrition")
        case "nutri_prefs" where r["key"].str == "meal_shares":
            let v = (try? JSONDecoder().decode([Double].self, from: Data(r["value"].str.utf8))) ?? []
            return (L10n.s("Energia per pasto"), zip(["Colazione", "Pranzo", "Cena", "Spuntino"], v).map { "\(L10n.s($0)) \(Fmt.n($1, digits: 3))%" }.joined(separator: ", "), "nutrition")
        case "recipes": return (r["name"].str, join([L10n.s("Fra le tue ricette"), r["servings"].double.map { $0 == 1 ? L10n.s("1 porzione") : String(localized: "\(Fmt.n($0, digits: 3)) porzioni") }, note]), "nutrition")
        case "recipe_items": return ("\(name), \(Fmt.n(r["grams"].double, digits: 3)) g", L10n.s("Ingrediente"), "nutrition")
        case "saved_meals": return (r["name"].str, join([L10n.s("Fra i pasti salvati"), foods(r["items"].str)]), "nutrition")
        case "plan_items": return ("\(r["name"].str), \(Fmt.n(r["grams"].double, digits: 3)) g", join([L10n.s("Piano"), L10n.s(r["meal"].str), AssistantFields.day(r["date"].str), r["time"].string]), "nutrition")
        case "plan_meta": return (L10n.s("Piano alimentare"), L10n.s(r["enabled"].bool ? "Acceso" : "Spento"), "nutrition")
        case "pantry_items": return (r["name"].str, join([place(r["place"].string), r["expires"].string.map { String(localized: "scade il \(AssistantFields.day($0))") }, note]), "nutrition")
        case "pantry_moves":
            let d = r["delta"].double ?? 0
            return (name, join([L10n.s("Dispensa"), "\(d > 0 ? "+" : "−")\(Fmt.n(abs(d), digits: 3)) \(CoreStore.shared.get("pantry.list").array.first { $0["id"].int == r["item_id"].int }?["unit"].string ?? "")".trimmingCharacters(in: .whitespaces)]), "nutrition")
        case "shopping_checked": return (r["name"].str, L10n.s("Preso, nella lista della spesa"), "nutrition")
        case "food_units": return (name, "1 \(L10n.s(r["unit"].str)) = \(Fmt.n(r["grams"].double, digits: 3)) g", "nutrition")
        // Visite, documenti, sonno
        case "visit_prep":
            let k = ["question": "Domanda", "symptom": "Sintomo", "document": "Documento", "medication": "Farmaco"][r["kind"].str] ?? "Voce"
            return ("«\(r["text"].str)»", join([L10n.s(k), r["done"].bool ? L10n.s("fatto") : nil]), "health")
        case "documents": return (r["title"].str, join([L10n.s("Documento"), L10n.kind(r["kind"].str), AssistantFields.day(r["date"].str), r["facility"].string, r["tags"].string, note]), "health")
        case "mind_sleep":
            let span = r["start_at"].string.flatMap { a in r["end_at"].string.map { "\(moment(a)) – \(moment($0))" } }
            return (L10n.s("Ore di sonno"), join([r["minutes"].int.map { Fmt.duration($0 * 60) }, span, AssistantFields.day(r["date"].str)]), "mind")
        case "diary":
            let planned = r["status"].str == "planned" ? L10n.s("previsto") : nil
            let kcal = c["op"].str == "update" ? nil : c["kcal"].double.map(Fmt.kcal)
            return ("\(L10n.s(c["name"].str)), \(Fmt.n(r["grams"].double, digits: 3)) g", join([L10n.s(r["meal"].str), AssistantFields.day(r["date"].str), r["time"].string, kcal, planned]), "nutrition")
        case "quick_entries":
            let grams = r["grams"].double.map { "\(Fmt.n($0, digits: 3)) g" }
            return (join([r["label"].string ?? L10n.s("Voce veloce"), grams]),
                    join([L10n.s(r["meal"].str), AssistantFields.day(r["date"].str), r["time"].string, Fmt.n(r["kcal"].double, digits: 3) + " kcal", macro(), r["estimated"].bool ? L10n.s("valori stimati") : nil]), "nutrition")
        case "foods" where c["op"].str == "insert": return (L10n.s(r["name"].str), join([L10n.s("Si aggiunge ai tuoi alimenti"), per100(r)]), "nutrition")
        case "foods": return (L10n.s(r["name"].str), join([L10n.s("Alimento"), r["brand"].string, per100(r)]), "nutrition")
        case "shopping_extra": return (r["name"].str, join([L10n.s("Lista della spesa"), r["quantity"].string]), "nutrition")
        case "exercises": return (L10n.s(r["name"].str), join([L10n.s(c["op"].str == "insert" ? "Si aggiunge ai tuoi esercizi" : "Esercizio"), r["muscle"].string.map(L10n.kind), r["equipment"].string.map(L10n.s)]), "training")
        case "workouts":
            let m = r["distance_m"].double.map(AssistantFields.metres)
            return (L10n.s(r["name"].str), join([moment(r["started_at"].str), r["duration_s"].int.map(AssistantFields.time), m, note]), "training")
        case "measurements":
            let k = HealthKinds.measure(r["kind"].str), v = Fmt.n(r["value"].double, digits: 3) + (r["value2"].double.map { "/" + Fmt.n($0, digits: 3) } ?? "")
            return ("\(L10n.s(k.label)): \(v) \(r["unit"].str)", join([moment(r["at"].str), note]), "health")
        case "appointments":
            let remind = r["reminder_min"].int.map { String(localized: "promemoria \($0) minuti prima") }
            return (r["title"].str, join([moment(r["starts_at"].str), r["status"].str == "cancelled" ? L10n.s("annullato") : r["status"].str == "done" ? L10n.s("fatto") : nil, r["minutes"].int.map { "\($0) min" }, r["kind"].string.map(L10n.s), r["professional"].string, r["place"].string, remind, note]), "health")
        case "deadlines":
            let again = r["repeat_months"].int.map { String(localized: "ogni \($0) mesi") }, remind = r["remind_days"].int.map { String(localized: "promemoria \($0) giorni prima") }
            return (r["title"].str, join([L10n.s("Scadenza"), AssistantFields.day(r["due"].str), L10n.kind(r["kind"].str), again, remind, note]), "health")
        // Le cinque funzioni dei registri: le parole e i numeri come sono scritti, senza commenti.
        case "medicines":
            let state = ["current": "In corso", "ended": "Concluso", "never": "Mai iniziato"][r["status"].str] ?? "In corso"
            return (r["name"].str, join([L10n.s(r["kind"].str == "supplement" ? "Integratore" : "Farmaco"), MedicineText.dose(r), L10n.s(state), note]), "health")
        case "about_me": return (r["text"].str, join([L10n.kind(AboutText.kinds.first { $0.id == r["kind"].str }?.one ?? "Altro"), r["date"].string.map(AboutText.date), note]), "health")
        case "body_composition": return (L10n.s("Composizione corporea"), join([AssistantFields.day(r["date"].str), r["method"].string, note]), "health")
        case "day_totals": return (L10n.s("Totale di un giorno"), join([AssistantFields.day(r["date"].str), TotalText.food(r), TotalText.source(r["source"].str), note]), "nutrition")
        case "exercise_totals": return (r["name"].str, join([L10n.s("Totale di un esercizio"), AssistantFields.day(r["date"].str), TotalText.work(r), TotalText.source(r["source"].str), note]), "training")
        case "journal": return (L10n.s("Nota di Salute"), "«\(r["text"].str)»", "health")
        case "quick_notes": return (L10n.s("Nota"), "«\(r["text"].str)»", r["area"].string ?? "today")
        case "mind_entries":
            let t = r["title"].string.map { "«\($0)»" }, body = r["body"].str.isEmpty ? nil : "«\(r["body"].str)»"
            return (L10n.s(TodayMindCard.labels[r["kind"].str] ?? "Scrittura"), join([AssistantFields.day(r["date"].str), r["minutes"].int.map { "\($0) min" }, t, body, r["tags"].string]), "mind")
        case "mind_checkins":
            let named = [("mood", "Umore"), ("energy", "Energia"), ("stress", "Stress"), ("sleep", "Come hai dormito"), ("mental_load", "Pensieri per la testa")]
            let values: [String?] = named.map { k, n in r[k].int.map { "\(L10n.s(n)) \($0)" } }
            return (String(localized: "Check-in del \(AssistantFields.day(r["date"].str))"), join(values + [note.map { "«\($0)»" }, r["tags"].string]), "mind")
        default: return (AssistantFields.tables[table].map(L10n.s) ?? table, "", area(table))
        }
    }

    private static func count(_ s: String) -> Int? { (try? JSONSerialization.jsonObject(with: Data(s.utf8))).map { J($0).array.count } }
    private static func per100(_ r: J) -> String { String(localized: "\(Fmt.n(r["kcal"].double, digits: 3) + " kcal") per 100 g") }
    private static func foods(_ s: String) -> String {
        guard let l = (try? JSONSerialization.jsonObject(with: Data(s.utf8))).map({ J($0).array }) else { return "" }
        return l.map { i in "\(L10n.s(CoreStore.shared.get("nutrition.foods.get", ["id": i["food_id"].int ?? 0])["name"].string ?? L10n.s("Alimento"))) \(Fmt.n(i["grams"].double, digits: 3)) g" }.joined(separator: ", ")
    }

    private static func area(_ t: String) -> String {
        if t.hasPrefix("mind_") { return "mind" }
        if t.hasPrefix("pantry") || t.hasPrefix("plan_") || t.hasPrefix("shopping") || ["nutri_prefs", "food_units", "goals", "goal_days", "water", "saved_meals", "recipes", "recipe_items", "plan_items"].contains(t) { return "nutrition" }
        if t.hasPrefix("program") || t.hasPrefix("workout") { return "training" }
        if t == "day_totals" { return "nutrition" }
        if t == "exercise_totals" { return "training" }
        return ["documents", "visit_prep", "body_metrics", "weight_goals", "medicines", "about_me", "body_composition"].contains(t) ? "health" : "today"
    }
    private static var service: Set<String> { AssistantFields.still }
    private static func changed(_ c: J) -> [String] { Set(c["row"].dict.keys).union(c["before"].dict.keys).filter { !service.contains($0) && c["row"][$0].str != c["before"][$0].str }.sorted() }

    // MARK: Annullare, per le conversazioni di prima: ora ci pensa `trash.flip`

    /// Esegue i passi dall'ultimo al primo. Lancia al primo che non riesce, dicendo perché; quelli già fatti non si ripetono.
    static func revert(_ steps: [AssistantUndo], _ core: CoreStore, done: (AssistantUndo) -> Void) throws {
        for s in steps {
            var args = s.values
            if s.cmd == "health.ai.undo" {
                let t = J(args)["tbl"].str, row = J(args)["row_id"].int
                guard let c = core.get("health.ai.list").array.first(where: { $0["tbl"].str == t && $0["row_id"].int == row && $0["undoable"].bool }), let id = c["id"].int else {
                    throw CoreFailure(code: "changed", message: L10n.s("Una voce è cambiata dopo: correggila dalla sua pagina."))
                }
                args = ["id": id]
            }
            try core.run(s.cmd, args)
            done(s)
        }
    }
}
#endif
