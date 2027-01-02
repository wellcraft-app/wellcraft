import SwiftUI

// Cardio, uguale su Mac e iPhone: si sceglie lo sport e il modulo mostra solo i suoi campi. Serve soltanto la durata.
// Nell'archivio le distanze sono in metri; qui si leggono e si scrivono nell'unità scelta in Impostazioni (km o miglia).

struct CardioSport: Identifiable, Equatable {
    enum Distance { case long, short, none }
    let id, name: String
    let distance: Distance
    /// Il campo che ha solo questo sport: nome nell'archivio, etichetta, valore più alto.
    let own: (key: String, label: String, max: Double)
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }

    static let all: [CardioSport] = [
        .init(id: "run", name: "Corsa", distance: .long, own: ("elevation_m", "Dislivello (m)", 20_000)),
        .init(id: "walk", name: "Camminata", distance: .long, own: ("elevation_m", "Dislivello (m)", 20_000)),
        .init(id: "cycle", name: "Ciclismo", distance: .long, own: ("elevation_m", "Dislivello (m)", 20_000)),
        .init(id: "swim", name: "Nuoto", distance: .short, own: ("pool_m", "Vasca (m)", 100)),
        .init(id: "row", name: "Canottaggio", distance: .short, own: ("stroke_rate", "Colpi al minuto", 100)),
        .init(id: "elliptical", name: "Ellittica", distance: .long, own: ("level", "Livello", 100)),
        .init(id: "other", name: "Altro sport", distance: .none, own: ("effort", "Fatica, da 1 a 10", 10)),
    ]
    static func of(_ id: String) -> CardioSport { all.first { $0.id == id } ?? all[6] }
}

enum CardioText {
    static let mile = 1609.344
    @MainActor static func miles(_ core: CoreStore) -> Bool { core.prefs.distance == "mi" }

    /// La distanza come si legge: chilometri o miglia per la strada, metri per vasca e canottaggio.
    static func distance(_ meters: Double, _ sport: String, miles: Bool) -> String {
        if CardioSport.of(sport).distance == .short { return "\(Fmt.n(meters, digits: 0)) m" }
        return miles ? "\(Fmt.n(meters / mile, digits: 2)) mi" : "\(Fmt.n(meters / 1000, digits: 2)) km"
    }
    /// L'andatura che si usa in quello sport, o niente se manca la distanza.
    static func pace(_ sport: String, seconds: Double, meters: Double, miles: Bool) -> String? {
        guard seconds > 0, meters > 0 else { return nil }
        // Una distanza scritta male, come pochi metri in molte ore, non dà un'andatura: un numero enorme fermerebbe WellCraft.
        func clock(_ per: Double) -> String? { let v = (seconds / meters * per).rounded(); guard v < 360_000 else { return nil }; let s = Int(v); return String(format: "%d:%02d", s / 60, s % 60) }
        switch sport {
        case "run", "walk": return clock(miles ? mile : 1000).map { c in miles ? String(localized: "\(c) al miglio") : String(localized: "\(c) al km") }
        case "cycle", "elliptical":
            let v = meters / seconds * 3.6
            return miles ? "\(Fmt.n(v / mile * 1000, digits: 1)) mph" : "\(Fmt.n(v, digits: 1)) km/h"
        case "swim": return clock(100).map { c in String(localized: "\(c) ogni 100 m") }
        case "row": return clock(500).map { c in String(localized: "\(c) ogni 500 m") }
        default: return nil
        }
    }
    /// Durata, distanza e andatura di un'attività salvata, in una riga.
    static func line(_ a: J, miles: Bool) -> String {
        let sport = a["sport"].str, m = a["distance_m"].double ?? 0, s = a["duration_s"].double ?? 0
        var out = [Fmt.duration(Int(s))]
        if m > 0 { out.append(distance(m, sport, miles: miles)) }
        if let p = pace(sport, seconds: s, meters: m, miles: miles) { out.append(p) }
        return out.joined(separator: " · ")
    }
    /// Distanza e passo nell'unità scelta dalla persona.
    @MainActor static func mine(_ meters: Double, _ sport: String = "run") -> String { distance(meters, sport, miles: miles(.shared)) }
    @MainActor static func mine(perKm s: Double?) -> String { s.flatMap { pace("run", seconds: $0, meters: 1000, miles: miles(.shared)) } ?? "—" }
    /// Il nome di una corsa lo scrive la persona o viene dal suo piano: si traduce solo «Corsa», che mette l'app. «Facile» è anche una voce dello sforzo.
    static func title(_ a: J) -> String {
        let n = a["name"].str
        return a["sport"].str == "run" && n != CardioSport.of("run").name ? n : L10n.s(n)
    }
}

struct CardioForm: View {
    /// Un'attività da correggere, com'è in `cardio.list`. Senza, è nuova.
    var entry: J?
    /// La seduta della programmazione da cui si registra, con `legacy` se è del piano di corsa: dà lo sport, e l'attività salvata si lega a lei.
    var session: J?
    /// Gli sport fra cui scegliere; senza, tutti. Sul Mac sono quelli accesi in Allenamento.
    var choices: [CardioSport] = CardioSport.all
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    #if os(macOS)
    @DeskDismiss private var dismiss
    #else
    @Environment(\.dismiss) private var dismiss
    #endif
    @State private var sport = "run"
    @State private var name = ""
    @State private var minutes = ""
    @State private var distance = ""
    @State private var own = ""
    @State private var bpm = ""
    @State private var note = ""
    @State private var date = Date()
    /// «Quando» l'ha scelto la persona.
    @State private var dated = false
    /// Seduta del piano di corsa; 0 = fuori piano.
    @State private var plan = 0
    @State private var ready = false
    /// Salvata: resta da chiedere se era una seduta della programmazione.
    @State private var asking = false
    /// Lo sport con cui il modulo si è aperto: a cosa salvata non c'è più niente da perdere, e chiudendo non lo si chiede.
    @State private var opened = "run"
    @FocusState private var focus: Field?
    private enum Field: Hashable { case minutes, distance, own, bpm, name, note }

    private var s: CardioSport { CardioSport.of(sport) }
    private var miles: Bool { CardioText.miles(core) }
    /// L'attività com'era e i campi come sono stati riempiti: ciò che non si tocca torna con tutte le sue cifre.
    private var filled: (minutes: String, distance: String, own: String, bpm: String) {
        guard let e = entry else { return ("", "", "", "") }
        let s = CardioSport.of(e["sport"].str)
        return (Fmt.typed((e["duration_s"].double ?? 0) / 60, digits: 2), e["distance_m"].double.map { Fmt.typed(s.distance == .short ? $0 : $0 / (miles ? CardioText.mile : 1000), digits: s.distance == .short ? 0 : 3) } ?? "",
                e[s.own.key].double.map { Fmt.typed($0, digits: 1) } ?? "", e["avg_bpm"].double.map { Fmt.typed($0, digits: 0) } ?? "")
    }
    private var meters: Double? {
        guard s.distance != .none else { return nil }
        if let e = entry, let m = e["distance_m"].double, distance == filled.distance, s.distance == CardioSport.of(e["sport"].str).distance { return m }
        return Self.number(distance, thousands: s.distance == .short).map { s.distance == .short ? $0 : $0 * (miles ? CardioText.mile : 1000) }
    }
    static func number(_ t: String, thousands: Bool = true) -> Double? { Fmt.plain(t, thousands: thousands) }
    /// La distanza scritta, passando a un altro sport: resta solo se si misura allo stesso modo. «5» chilometri non sono 5 metri.
    static func kept(_ distance: String, from a: String, to b: String) -> String { CardioSport.of(a).distance == CardioSport.of(b).distance ? distance : "" }
    private func wrong(_ t: String, max: Double, thousands: Bool = true) -> Bool {
        !t.trimmingCharacters(in: .whitespaces).isEmpty && !(Self.number(t, thousands: thousands).map { $0 >= 0 && $0 <= max } ?? false)
    }
    /// Che cosa manca, detto solo quando qualcosa è già stato scritto male.
    private var problem: String? {
        if wrong(minutes, max: 10_080) { return "Scrivi la durata in minuti, per esempio 45." }
        if s.distance != .none, wrong(distance, max: s.distance == .short ? 100_000 : 2_000, thousands: s.distance == .short) { return "Controlla la distanza." }
        if wrong(own, max: s.own.max) { return "Controlla il campo dello sport." }
        if wrong(bpm, max: 250) { return "Controlla il battito medio." }
        return nil
    }
    private var complete: Bool { problem == nil && (Self.number(minutes) ?? 0) > 0 && (sport != "other" || !name.trimmingCharacters(in: .whitespaces).isEmpty) }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(asking ? "Attività salvata" : entry == nil ? "Che cosa hai fatto?" : "Correggi l’attività").todayFont(22, .semibold).tracking(-0.4).accessibilityAddTraits(.isHeader)
                Spacer()
                LeaveButton { dismiss() }
                    #if os(macOS)
                    .deskCancel()
                    #else
                    .keyboardShortcut(.cancelAction)
                    #endif
                    .buttonStyle(.plain).todayFont(15, .semibold).frame(minHeight: 44)
            }.padding(.bottom, 8)
            if asking { PlanAskRow(area: "cardio") { dismiss() } }
            else {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let session { Text("Seduta: \(PlanText.name(session))").todayFont(15).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
                    sports(t)
                    fields(t)
                    // Le sedute del piano di corsa, finché è quello che si segue; correggendo una corsa, anche dopo.
                    let sessions = sport == "run" && (plan != 0 || ((try? core.read("plans.get", ["area": "cardio"]))?["legacy"].bool ?? false)) ? core.get("training.run.plan.get")["sessions"].array : []
                    if !sessions.isEmpty {
                        Picker("Seduta del piano", selection: $plan) {
                            Text("Fuori piano").tag(0)
                            ForEach(sessions) { x in Text(verbatim: L10n.s(x["name"].str)).tag(x["id"].int ?? 0) }
                        }.todayFont(15)
                    }
                    DatePicker("Quando", selection: Binding(get: { date }, set: { if $0 != date { dated = true }; date = $0 }), in: ...Date(), displayedComponents: [.date, .hourAndMinute]).todayFont(15)
                    field("Nota, se vuoi", $note, .note, t, axis: .vertical)
                }.padding(.bottom, 8)
            }.scrollBounceBehavior(.basedOnSize)
            footer(t)
            }
        }
        .padding(24).foregroundStyle(t.ink).background(t.surface.ignoresSafeArea())
        .deskDraft(written).leaveAsks(written)
        #if os(macOS)
        .deskSheet(width: 600, height: 560, inside: 760)
        #else
        .presentationDetents([.large])
        #endif
        .onAppear(perform: load)
    }

    /// Salvata, non c'è più niente da perdere.
    private var written: [String] { asking ? [opened, "", "", "", "", "", ""] : [sport, name, minutes, distance, own, bpm, note] }

    private func sports(_ t: CraftTheme) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], spacing: 8) {
            // Uno sport spento resta sulla sua attività quando la si corregge.
            ForEach(CardioSport.all.filter { x in x.id == sport || choices.contains(x) }) { x in
                let on = x.id == sport
                Button { if sport != x.id { distance = Self.kept(distance, from: sport, to: x.id); sport = x.id; own = "" } } label: {
                    Text(L10n.s(x.name)).todayFont(15, on ? .semibold : .medium).foregroundStyle(on ? t.onAction : t.ink).lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 44)
                        .background(on ? t.action : t.ink.opacity(t.dark ? 0.08 : 0.05), in: RoundedRectangle(cornerRadius: 13)).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle()).accessibilityAddTraits(on ? .isSelected : [])
            }
        }.accessibilityElement(children: .contain).accessibilityLabel("Sport")
    }
    private func fields(_ t: CraftTheme) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
            if sport == "other" { field("Quale sport?", $name, .name, t) }
            field("Durata (minuti)", $minutes, .minutes, t, number: true)
            if s.distance != .none { field(s.distance == .short ? "Distanza (m)" : miles ? "Distanza (miglia)" : "Distanza (km)", $distance, .distance, t, number: true) }
            field(s.own.label, $own, .own, t, number: true)
            field("Battito medio, se lo sai", $bpm, .bpm, t, number: true)
        }
    }
    private func field(_ label: String, _ value: Binding<String>, _ f: Field, _ t: CraftTheme, number: Bool = false, axis: Axis = .horizontal) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.s(label)).todayFont(14).foregroundStyle(t.sub).accessibilityHidden(true)
            TextField(L10n.s(label), text: value, prompt: Text(verbatim: ""), axis: axis).accessibilityLabel(L10n.s(label)).textFieldStyle(.plain).todayFont(17).focused($focus, equals: f).lineLimit(1...4)
                #if os(iOS)
                .keyboardType(number ? .decimalPad : .default)
                #endif
                .padding(.horizontal, 14).frame(minHeight: 44).background(t.ink.opacity(t.dark ? 0.08 : 0.05), in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).stroke(t.accent(.training).opacity(focus == f ? 0.7 : 0), lineWidth: 1.5))
        }
    }
    private func footer(_ t: CraftTheme) -> some View {
        HStack(spacing: 14) {
            let pace = CardioText.pace(sport, seconds: (Self.number(minutes) ?? 0) * 60, meters: meters ?? 0, miles: miles)
            Text(problem.map(L10n.s) ?? pace ?? "").todayFont(15, .semibold).foregroundStyle(problem == nil ? t.accent(.training) : t.ink).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel(problem.map(L10n.s) ?? pace.map { String(localized: "Andatura: \($0)") } ?? "")
            Button(action: save) {
                Text("Salva").todayFont(16, .semibold).foregroundStyle(t.onAction).padding(.horizontal, 26).frame(minHeight: 46).background(t.action, in: RoundedRectangle(cornerRadius: 14))
            }.buttonStyle(CraftPressStyle()).keyboardShortcut(.defaultAction).disabled(!complete).opacity(complete ? 1 : 0.45)
        }.padding(.top, 14)
    }

    private func load() {
        guard !ready else { return }
        ready = true
        if let e = entry {
            sport = e["sport"].str; note = e["note"].str
            (minutes, distance, own, bpm) = filled
            name = sport == "other" ? e["name"].str : ""
            plan = e["run_plan_id"].int ?? 0
            date = Self.stamp.date(from: String(e["started_at"].str.prefix(19))) ?? Date()
        } else {
            if let last = core.get("cardio.list", ["limit": 1]).array.first?["sport"].string, choices.contains(where: { $0.id == last }) { sport = last } else if let first = choices.first { sport = first.id }
            if let session {
                sport = session["sport"].string ?? "run"
                if session["legacy"].bool { plan = session["id"].int ?? 0 }
            }
            opened = sport; focus = .minutes
        }
    }
    private func save() {
        guard complete, let mins = Self.number(minutes) else { return }
        let secs = minutes == filled.minutes ? entry?["duration_s"].int ?? Int((mins * 60).rounded()) : Int((mins * 60).rounded())
        let begun = Self.begun(date, seconds: secs, chosen: entry != nil || dated)
        var a: [String: Any] = ["sport": sport, "started_at": Self.stamp.string(from: begun), "duration_s": secs]
        if let id = entry?["id"].int { a["id"] = id }
        // Il nome dato a una corsa sul telefono non si perde correggendola.
        if sport == "other" { a["name"] = name } else if let e = entry, e["sport"].str == sport { a["name"] = e["name"].str }
        if sport == "run" { a["run_plan_id"] = plan }
        if let meters, meters > 0 { a["distance_m"] = meters }
        if let v = entry?["sport"].str == sport && own == filled.own ? entry?[s.own.key].double : Self.number(own), v > 0 { a[s.own.key] = s.own.key == "elevation_m" || s.own.key == "pool_m" ? v : v.rounded() }
        if let v = Self.number(bpm), v > 0 { a["avg_bpm"] = v.rounded() }
        if !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { a["note"] = note }
        guard let r = core.perform("cardio.save", a) else { return }   // il motivo è già a schermo e i campi restano pieni
        // Chi parte da una seduta è già legato, se lo sport è rimasto quello; per le altre si chiede.
        if entry == nil, sport != "run" || plan == 0, let id = r["id"].int {
            PlanAsk.shared.saved(core, id, area: "cardio", session: session.flatMap { $0["legacy"].bool || $0["sport"].str != sport ? nil : $0["id"].int })
            if PlanAsk.shared.item != nil { focus = nil; asking = true; return }
        }
        dismiss()
    }
    /// Se nessuno ha toccato «Quando», l'attività è finita quando si è aperto il modulo; altrimenti è cominciata all'ora scritta.
    static func begun(_ date: Date, seconds: Int, chosen: Bool) -> Date { chosen ? date : date.addingTimeInterval(-Double(seconds)) }
    static let stamp: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"; return f }()
}
