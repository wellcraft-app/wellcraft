import SwiftUI

// I passi della guida iniziale: i testi e le righe. Quali righe ci sono lo dice `GuideMap`, attraverso `m.shows`.
// I testi sono bozze, elencati in `testi-guida.md`. Le parti di Allenamento prendono il nome da `TrainArea`.

extension GuideStep {
    var shortTitle: String {
        switch self {
        case .areas: return "Le tue aree"; case .training: return "Allenamento"; case .nutrition: return "Nutrizione"; case .mind: return "Diario"
        case .ai: return "La tua IA"; case .devices: return "I tuoi dispositivi"; case .reminders: return "Avvisi"; case .look: return "Aspetto"
        }
    }
    @MainActor func words(_ m: GuideModel) -> (title: String, text: String) {
        switch self {
        case .areas:
            if m.second { return (shortTitle, L10n.s("Dispositivo collegato: le scelte fatte sull’altro arrivano da sole. Restano poche cose, solo per questo.")) }
            #if os(macOS) || !WC_STORE
            return (shortTitle, HealthGuide.areas)
            #else
            return (shortTitle, L10n.s("WellCraft tiene insieme allenamento, pasti e diario. Accendi solo ciò che ti serve: ciò che spegni non perde i dati."))
            #endif
        case .training: return (shortTitle, L10n.s("Segui una scheda, registra le serie, tieni il conto di corsa e altri sport, usa timer e sequenze di mobilità. Scegli che cosa fai."))
        case .nutrition: return (shortTitle, L10n.s("Scrivi i pasti, guarda calorie e macro, tieni acqua, ricette e dispensa. Gli obiettivi li decidi tu e li cambi quando vuoi."))
        case .mind:
            #if os(macOS) || !WC_STORE
            if m.on(.health) { return (HealthGuide.title(diary: m.on(.mind)), HealthGuide.text(diary: m.on(.mind))) }
            #endif
            return (shortTitle, L10n.s("Nel Diario scrivi, fai il check-in e ti prendi una pausa. WellCraft registra e mostra: non dà voti."))
        case .ai:
            #if os(macOS)
            return (shortTitle, L10n.s("Claude o ChatGPT possono lavorare sui tuoi dati, col tuo abbonamento. Ciò che leggono arriva ad Anthropic o a OpenAI. Decidi tu, area per area, che cosa possono leggere, modificare ed eliminare."))
            #else
            return (shortTitle, L10n.s("Claude o ChatGPT possono lavorare sui tuoi dati dall’app per Mac, col tuo abbonamento. È facoltativo: qui funziona tutto anche senza."))
            #endif
        case .devices: return (shortTitle, L10n.s("Mac e iPhone possono scambiarsi i dati, cifrati. È facoltativo: ogni dispositivo funziona anche da solo."))
        case .reminders: return (shortTitle, L10n.s("WellCraft può ricordarti una seduta, un pasto o un momento per te. Gli avvisi del Diario non dicono di che cosa si tratta."))
        case .look: return (shortTitle, L10n.s("Ultime scelte: come si presenta WellCraft. Puoi cambiare tutto quando vuoi, in Impostazioni."))
        }
    }
}

struct GuideStepRows: View {
    @ObservedObject var m: GuideModel
    @Binding var door: GuideDoor?
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var sync = SyncModel.shared
    @State private var open = false
    @State private var language = L10n.chosen

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            shown
            if extra {
                // Senza altro in vista le altre opzioni sono tutto il passo: si mostrano subito.
                if m.has(.shown) {
                    Button { withAnimation(CraftMotion.off ? nil : .easeInOut(duration: 0.18)) { open.toggle() } } label: {
                        HStack(spacing: 8) {
                            Text("Altre opzioni").todayFont(16, .semibold)
                            Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).rotationEffect(.degrees(open ? 180 : 0)).accessibilityHidden(true)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).padding(.top, 12).padding(.horizontal, 5).accessibilityValue(L10n.s(open ? "Aperto" : "Chiuso"))
                }
                if open || !m.has(.shown) { VStack(alignment: .leading, spacing: 0) { more }.transition(.opacity) }
            }
            if m.step == .look { summary }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    /// «Altre opzioni» non si mostra quando sotto non ci sarebbe niente.
    private var extra: Bool {
        guard m.has(.more) else { return false }
        switch m.step {
        case .devices: return sync.isLinked || RecoveryCopy.offered
        #if os(macOS)
        case .look: return DeskUpdates.shared.available
        #else
        case .mind: return m.on(.health) || SleepWatch.possible
        #endif
        default: return true
        }
    }

    @ViewBuilder private var shown: some View {
        switch m.step {
        case .areas: areas
        case .training: if m.shows("training.area.*") { MoreCard(pad: true) { TrainChoices(first: true) } }
        case .nutrition: food
        case .mind: if m.shows("mind.time_goal") { time }
        case .ai: ai
        case .devices: devices
        case .reminders: GuideReminders(m: m)
        case .look: look
        }
    }
    @ViewBuilder private var more: some View {
        switch m.step {
        case .areas:
            MoreCard { MoreRow(icon: "down2", title: "Importa i dati da un file", detail: "Sedute da un’altra app, o una copia di WellCraft.") { door = .file } }
            MoreNote(text: "Ogni pagina è fatta di riquadri. Con «Personalizza», in cima alla pagina, scegli quali vedere e in che ordine.")
        case .training: GuideTraining(m: m, door: $door)
        case .nutrition: foodMore
        case .mind: mindMore
        case .ai: aiMore
        case .devices: devicesMore
        case .reminders: remindersMore
        case .look: lookMore
        }
    }

    // MARK: 1. Le aree

    @ViewBuilder private var areas: some View {
        if m.shows("areas.training") {
            MoreCard {
                MoreToggleRow(icon: "train", area: .train, title: "Allenamento", detail: "Sedute, schede, corsa", isOn: core.flag("areas.training", true))
                MoreToggleRow(icon: "food", area: .food, title: "Nutrizione", detail: "Diario dei pasti, acqua, ricette", isOn: core.flag("areas.nutrition", true))
                MoreToggleRow(icon: "mind", area: .mind, title: "Diario", detail: "Check-in, diario, pause", isOn: core.flag("areas.mind", true))
                #if os(macOS) || !WC_STORE
                HealthGuideArea(m: m)
                #endif
            }
            MoreCard { GuideName() }
        }
        if m.shows("apri.collega"), !sync.isLinked {
            MoreCard { MoreRow(icon: "sync", title: "Usi già WellCraft su un altro dispositivo?", detail: "Collegalo: ritrovi qui le scelte già fatte.") { door = mailbox } }
        }
    }
    private var mailbox: GuideDoor {
        #if os(macOS)
        return .mailbox
        #else
        return .more("sync-unisciti")
        #endif
    }

    // MARK: 3. Nutrizione

    @ViewBuilder private var food: some View {
        if m.shows("nutrition.goals.set") {
            let g = core.get("nutrition.goals.get", ["date": core.today]), kcal = g["kcal"].double
            MoreCard {
                MoreRow(icon: "flag", area: .food, title: kcal == nil ? "Imposta i tuoi obiettivi" : "I tuoi obiettivi", detail: kcal.map { Fmt.kcal($0) } ?? L10n.s("Calorie e macro del giorno. Per ora nessuno.")) {
                    door = .nutrition(kcal == nil ? "obiettivi-guida" : "obiettivi")
                }
            }
        }
        if m.shows("privacy.food_online") {
            MoreCard {
                VStack(alignment: .leading, spacing: 0) {
                    MoreToggleRow(title: "Cerca alimenti online", isOn: Binding(get: { NutOnline.isOn(core) }, set: { $0 ? NutOnline.turnOn(core) : core.setPref(NutOnline.enabledKey, "false") }))
                    MoreBody(text: NutOnline.warning)
                    MoreNote(text: "Vale solo su questo dispositivo.")
                }.padding(.bottom, 12)
            }
        }
    }
    @ViewBuilder private var foodMore: some View {
        if m.shows("nutrition.water.set_goal") {
            let ml = core.get("nutrition.water.day", ["date": core.today])["goal_ml"].int ?? 0
            MoreCard {
                GuideNumber(title: "Acqua al giorno", shown: ml == 0 ? L10n.s("Nessun traguardo") : "\(Fmt.n(Double(ml), digits: 0)) ml", value: Double(ml), range: 0...10000, step: 250) { core.perform("nutrition.water.set_goal", ["ml": Int($0)]) }
            }
        }
        if m.shows("nutrition.fast.set") { MoreCard { GuideFast() } }
        MoreCard {
            if m.shows("nutrition.goals.set") { MoreRow(title: "Cosa vedere", detail: "Calorie, macronutrienti, peso e barre") { door = .nutrition("obiettivi") } }
            if m.shows("nutrition.profile.set") { MoreRow(title: "Dati per il calcolo", detail: "Altezza, anno di nascita, attività") { door = .nutrition("profilo") } }
        }
    }

    // MARK: 4. Diario e Salute

    private var time: some View {
        MoreCard(pad: true) {
            Text("Tempo per te").todayFont(16, .medium)
            MoreBody(text: "Quante volte a settimana vuoi scrivere, meditare o fermarti. È facoltativo.")
            TimeGoal().padding(.top, 8)
        }
    }
    @ViewBuilder private var mindMore: some View {
        #if os(iOS)
        if m.shows("sleep.proposal"), SleepWatch.possible { MoreCard { GuideSleep() } }
        #endif
        #if os(macOS) || !WC_STORE
        HealthGuideMore(m: m)
        #endif
    }

    // MARK: 5. La tua IA

    @ViewBuilder private var ai: some View {
        #if os(macOS)
        AssistantConnect().padding(.top, 12)
        MacCard { MacPermitsTable() }.padding(.top, 12)
        #else
        MoreCard { MoreInfoRow(icon: "link", title: "Si sceglie sul Mac", detail: "In Impostazioni decidi area per area che cosa può leggere, modificare ed eliminare. Parte tutto spento.") }
        if sync.isLinked { GuideConsents(purposes: ["ai_read", "ai_write", "mind_read", "mind_write"]) }
        #endif
    }
    @ViewBuilder private var aiMore: some View {
        #if os(macOS)
        MoreCard(pad: true) { GuideModelPick() }
        #endif
        if m.shows("apri.profilo") { MoreCard { MoreRow(icon: "flag", title: "Il tuo profilo", detail: "Obiettivi e punti fermi, per la tua IA") { door = .more("profilo") } } }
        MoreLabel(text: "Se la IA legge da un tuo server")
        GuideConsents(purposes: ["ai_claude", "ai_chatgpt"])
    }

    // MARK: 6. I dispositivi

    @ViewBuilder private var devices: some View {
        #if os(macOS)
        MacSyncCard(bare: true).padding(.top, 12)
        #else
        MoreCard {
            if sync.isLinked { MoreInfoRow(icon: "sync", title: sync.stateTitle, detail: sync.lastSyncText) }
            else { MoreRow(icon: "sync", title: "Collega", detail: "Il codice lo trovi sul Mac, in Impostazioni › Sincronizzazione.") { door = mailbox } }
        }
        #endif
        if sync.isLinked { GuideConsents(purposes: ["daily", "server", "journal"]) } else { MoreNote(text: "Che cosa può passare lo scegli dopo il collegamento, una voce per volta.") }
    }
    @ViewBuilder private var devicesMore: some View {
        if sync.isLinked { MoreCard(pad: true) { DeskSharedSwitch() } }
        if RecoveryCopy.offered { GuideConsents(purposes: ["copy"]) }
    }

    // MARK: 7. Gli avvisi

    @ViewBuilder private var remindersMore: some View {
        MoreCard {
            if m.shows("apri.promemoria") { MoreRow(title: "Nuovo promemoria", detail: "Con l’ora, i giorni e il testo che vuoi.") { door = .more("promemoria:nuovo") } }
            if m.shows("reminders.quiet_from") {
                MoreRow(title: "Ore di silenzio", value: "\(core.prefs.str("reminders.quiet_from", "22:00"))–\(core.prefs.str("reminders.quiet_to", "08:00"))") { door = .more("s5q") }
            }
            if m.shows("reminders.encourage") { MoreToggleRow(title: "Incoraggiamenti", detail: "Al massimo due a settimana", isOn: core.flag("reminders.encourage")) }
            #if os(macOS) || !WC_STORE
            if m.shows("reminders.deadlines") { HealthGuideDeadlines() }
            #endif
        }
    }

    // MARK: 8. L'aspetto

    @ViewBuilder private var look: some View {
        MoreCard(pad: true) {
            Text("Tema").todayFont(16, .medium)
            MoreSegments(options: [("system", "Automatico"), ("light", "Chiaro"), ("dark", "Scuro")], selection: Binding(get: { core.prefs.scheme }, set: { core.setPref("appearance.scheme", $0) }))
        }
        MoreCard(pad: true) {
            Text("Lingua").todayFont(16, .medium)
            MoreSegments(options: L10n.choices, selection: Binding(get: { language }, set: { language = $0; L10n.chosen = $0 }))
            MoreBody(text: "Vale dopo aver riaperto WellCraft.")
        }
        if m.shows("units.distance") {
            MoreCard(pad: true) {
                Text("Distanza").todayFont(16, .medium)
                MoreSegments(options: [("km", "km"), ("mi", "mi")], selection: Binding(get: { core.prefs.distance }, set: { core.setPref("units.distance", $0) }))
            }
        }
    }
    @ViewBuilder private var lookMore: some View {
        #if os(macOS)
        DeskUpdateCard().padding(.top, 12)
        #endif
    }
    @ViewBuilder private var summary: some View {
        let skipped = GuideStep.allCases.filter { m.skipped.contains($0) && $0 != m.step && m.visible($0) }
        MoreLabel(text: "Riepilogo")
        MoreCard {
            MoreInfoRow(icon: "check", title: "Acceso", detail: active.isEmpty ? L10n.s("Niente, per ora") : active.joined(separator: ", "))
            ForEach(skipped) { s in MoreRow(title: s.words(m).title, detail: "Saltato", value: "Apri") { withAnimation(CraftMotion.off ? nil : .easeInOut(duration: 0.18)) { m.open(s) } } }
        }
    }
    private var active: [String] {
        var a = [CraftArea.training, .nutrition, .mind, .health].filter { $0.isAvailable && m.on($0) }.map { L10n.s($0.title) }
        #if os(macOS)
        if let k = Assistant.shared.kind { a.append(k.name) }
        #endif
        if sync.isLinked { a.append(L10n.s("Sincronizzazione")) }
        if NutOnline.isOn(core) { a.append(L10n.s("Cerca alimenti online")) }
        return a
    }
}

// MARK: - Le righe

/// Un numero con meno e più. Il valore sta sotto il nome, così regge il testo grande.
struct GuideNumber: View {
    let title: String, shown: String, value: Double, range: ClosedRange<Double>, step: Double, set: (Double) -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Stepper(value: Binding(get: { value }, set: { set(min(range.upperBound, max(range.lowerBound, $0))) }), step: step) {
            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.s(title)).todayFont(16, .medium)
                Text(verbatim: shown).todayFont(14).foregroundStyle(CraftTheme(dark: scheme == .dark).sub).monospacedDigit()
            }.fixedSize(horizontal: false, vertical: true)
        }.frame(minHeight: 56).accessibilityValue(shown)
    }
}

private struct GuideName: View {
    @EnvironmentObject private var core: CoreStore
    @State private var name = ""
    @FocusState private var focus: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Nome").todayFont(16, .medium).accessibilityHidden(true)
            TextField("Come ti chiami", text: $name).todayFont(16).focused($focus).onSubmit(save).submitLabel(.done).accessibilityLabel("Nome")
        }.padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
            .onAppear { name = core.prefs.str("profile.name") }
            .onChange(of: focus) { _, on in if !on { save() } }.onDisappear(perform: save)
    }
    private func save() {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard n != core.prefs.str("profile.name") else { return }
        if n.isEmpty { core.perform("settings.delete", ["key": "profile.name"]) } else { core.setPref("profile.name", n) }
    }
}

private struct GuideTraining: View {
    @ObservedObject var m: GuideModel
    @Binding var door: GuideDoor?
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    private static let base = "25,20,15,10,5,2.5,1.25"
    var body: some View {
        let p = core.prefs, rest = Double(p.str("training.rest_s", "90")) ?? 90, bar = Double(p.str("training.bar_kg", "20")) ?? 20
        let s = TASettings.load(core)
        if m.shows("training.rest_s") {
            MoreCard {
                GuideNumber(title: "Recupero fra le serie", shown: "\(Fmt.n(rest, digits: 0)) s", value: rest, range: 15...600, step: 15) { core.setPref("training.rest_s", String(Int($0))) }
                GuideNumber(title: "Bilanciere", shown: Fmt.kg(bar), value: bar, range: 0...40, step: 2.5) { core.setPref("training.bar_kg", Fmt.n($0, digits: 2).replacingOccurrences(of: ",", with: ".")) }
                VStack(alignment: .leading, spacing: 8) { Text("Dischi disponibili (kg)").todayFont(16, .medium); plates }.padding(.vertical, 12)
            }
            MoreCard {
                MoreToggleRow(title: "Recupero automatico", detail: "Parte quando spunti una serie.", isOn: session(s.autoRest) { $0.autoRest = $1 })
                MoreToggleRow(title: "Suono e vibrazione", isOn: session(s.sound) { $0.sound = $1 })
                MoreToggleRow(title: "Nascondi il riscaldamento fatto", isOn: session(s.hideWarmDone) { $0.hideWarmDone = $1 })
                GuideNumber(title: "RIR predefinito", shown: "\(s.rirDefault)", value: Double(s.rirDefault), range: 0...5, step: 1) { v in var n = TASettings.load(core); n.rirDefault = Int(v); n.save(core) }
            }
            MoreCard { MoreRow(icon: "train", area: .train, title: "La mia palestra", detail: "Gli attrezzi che hai") { door = .gym } }
        }
        if m.shows("training.run.map.set") { MoreCard { RunMapSwitch().padding(.vertical, 12) } }
    }
    private func session(_ now: Bool, _ change: @escaping (inout TASettings, Bool) -> Void) -> Binding<Bool> {
        Binding(get: { now }, set: { v in var n = TASettings.load(core); change(&n, v); n.save(core) })
    }
    private var plates: some View {
        let t = CraftTheme(dark: scheme == .dark), stored = core.prefs.str("training.plates", Self.base), chosen = PlateText.read(stored)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], spacing: 8) {
            ForEach(Array(Set(PlateText.read(Self.base) + chosen)).sorted(by: >), id: \.self) { v in
                let on = chosen.contains(v)
                Button {
                    let n = (on ? chosen.filter { $0 != v } : chosen + [v]).sorted(by: >)
                    // L'ultimo resta: un elenco vuoto varrebbe quello di partenza.
                    if !n.isEmpty { core.setPref("training.plates", PlateText.stored(n)) }
                } label: {
                    Text(Fmt.n(v, digits: 2)).todayFont(14, on ? .semibold : .regular).frame(maxWidth: .infinity, minHeight: 44)
                        .overlay(Capsule().strokeBorder(on ? t.ink : t.edge, lineWidth: on ? 1.5 : 1)).contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// Il digiuno è una scelta a sé, separata dall'acqua.
private struct GuideFast: View {
    @EnvironmentObject private var core: CoreStore
    @State private var note: String?
    private var now: J { core.get("nutrition.fast.get", ["time": core.nowTime]) }
    var body: some View {
        let f = now, on = f["enabled"].bool
        VStack(alignment: .leading, spacing: 0) {
            MoreToggleRow(title: "Digiuno a finestra", detail: "Solo orari, nessun consiglio", isOn: Binding(get: { on }, set: { save($0) }))
            if on {
                clock("Si mangia dalle", f["from"].str) { save(true, from: $0) }
                clock("Fino alle", f["to"].str) { save(true, to: $0) }
                #if os(iOS)
                MoreToggleRow(title: "Avvisami", detail: "All'apertura e alla chiusura", isOn: Binding(get: { f["remind"].bool }, set: { remind($0) }))
                #endif
            }
            if let note { MoreNote(text: note).padding(.bottom, 12) }
        }
    }
    private func clock(_ title: String, _ time: String, _ set: @escaping (String) -> Void) -> some View {
        DatePicker(L10n.s(title), selection: Binding(get: { CoreStore.timeFormatter.date(from: time) ?? Date() }, set: { set(CoreStore.timeFormatter.string(from: $0)) }), displayedComponents: .hourAndMinute)
            .todayFont(16).frame(minHeight: 52)
    }
    private func save(_ on: Bool, from: String? = nil, to: String? = nil, remind: Bool? = nil) {
        let f = now, a = from ?? f["from"].string ?? "12:00", b = to ?? f["to"].string ?? "20:00", r = remind ?? f["remind"].bool
        do {
            try core.run("nutrition.fast.set", on ? ["from": a, "to": b, "remind": r] : ["off": true]); note = nil
            if !JournalReminders.testing { Task { await NutFastReminders.sync(on: on && r, from: a, to: b) } }
        } catch let e as CoreFailure { note = e.message } catch {}
    }
    private func remind(_ on: Bool) {
        guard on, !JournalReminders.testing else { return save(true, remind: on) }
        Task { if await NutFastReminders.request() { save(true, remind: true) } else { note = "Le notifiche sono spente per WellCraft: si accendono nelle Impostazioni del dispositivo." } }
    }
}

#if os(iOS)
private struct GuideSleep: View {
    @ObservedObject private var watch = SleepWatch.shared
    var body: some View {
        // Il permesso «Movimento e fitness» lo chiede il telefono al primo sì.
        MoreToggleRow(title: "Proponi le ore di sonno", detail: "Al mattino, da quando il telefono è rimasto fermo. Le confermi tu.", isOn: Binding(get: { watch.on }, set: { $0 ? watch.enable() : (watch.on = false) }))
    }
}
#endif

#if os(macOS)
private struct GuideModelPick: View {
    @ObservedObject private var ai = Assistant.shared
    @State private var round = 0
    var body: some View {
        let _ = round
        if let k = ai.kind {
            let all = AssistantModels.list(k), now = AssistantModels.remembered(k), efforts = all.first { $0.id == now.model }?.efforts ?? []
            VStack(alignment: .leading, spacing: 10) {
                if all.count > 1 {
                    Picker("Modello", selection: Binding(get: { now.model }, set: { id in if let x = all.first(where: { $0.id == id }) { ai.prefer(AssistantModels.pick(k, x)); round += 1 } })) { ForEach(all) { Text(verbatim: $0.name).tag($0.id) } }
                }
                if !efforts.isEmpty {
                    Picker("Impegno", selection: Binding(get: { now.effort ?? "" }, set: { e in var n = now; n.effort = e.isEmpty ? nil : e; ai.prefer(n); round += 1 })) {
                        Text("Predefinito").tag("")
                        ForEach(efforts, id: \.self) { Text(AssistantModels.effortName($0)).tag($0) }
                    }
                }
                if all.count < 2, efforts.isEmpty { Text("Usa il modello scelto nel suo programma.").todayFont(14) }
            }.pickerStyle(.menu).task(id: k) { await AssistantModels.load(k); round += 1 }
        } else { Text("Modello e impegno si scelgono dopo aver collegato la tua IA.").todayFont(14) }
    }
}
#endif

/// I consensi, uno per scheda, con il testo intero sotto gli occhi. Mai già accesi, e nessun «accetta tutto».
struct GuideConsents: View {
    let purposes: [String]
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        let all = core.get("privacy.get")["choices"].array
        let notice = all.first { $0["purpose"].str == "notice" } ?? J(nil), read = notice["granted"].bool
        if !read {
            MoreCard(pad: true) {
                Text(L10n.s(notice["title"].str)).todayFont(16, .semibold)
                MoreBody(text: notice["text"].str)
                Link("Leggi la pagina completa", destination: CraftLinks.privacy).todayFont(16, .semibold).padding(.top, 10)
                MoreButton(title: notice["renew"].bool ? L10n.s("Ho letto il testo nuovo") : L10n.s("Ho letto")) { set("notice", true) }
            }
            MoreNote(text: "Prima leggi «Dove stanno i tuoi dati».")
        }
        ForEach(purposes.compactMap { p in all.first { $0["purpose"].str == p } }) { c in
            let id = c["purpose"].str, given = c["granted"].bool
            let need = MoreConsentsBody.needs[id].flatMap { n in all.first { $0["purpose"].str == n } }
            let stopped = !read || need.map { !$0["granted"].bool } ?? false
            MoreCard(pad: true) {
                MoreToggleRow(title: c["title"].str, isOn: Binding(get: { given }, set: { set(id, $0) }), enabled: given || !stopped)
                MoreBody(text: c["text"].str)
                if c["elsewhere"].bool { MoreNote(text: "L'hai acceso su un altro dispositivo. Per farlo valere anche qui, accendilo.") }
                else if !given, read, let need, stopped { MoreNote(text: String(localized: "Prima accendi «\(L10n.s(need["title"].str))».")) }
            }
        }
    }
    private func set(_ p: String, _ on: Bool) {
        guard core.perform("privacy.set", ["purpose": p, "granted": on]) != nil, p != "notice", SyncModel.shared.isLinked else { return }
        Task { await SyncModel.shared.syncNow() }
    }
}

// MARK: - Gli avvisi

/// Il permesso del sistema si chiede al primo avviso acceso, mai prima.
private struct GuideReminders: View {
    @ObservedObject var m: GuideModel
    @EnvironmentObject private var core: CoreStore
    @State private var denied = false
    @State private var allowed = false
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if m.shows("reminders.enabled") {
                MoreCard { MoreToggleRow(icon: "bell", title: "Promemoria attivi", detail: "Spento, non arriva nessun avviso.", isOn: core.flag("reminders.enabled", true)) }
                MoreCard {
                    if m.on(.training) { rows("training", .train, "train", "Allenamento", "18:00") }
                    if m.on(.nutrition) { rows("nutrition", .food, "food", "Pasti", "13:00") }
                    if m.on(.mind) { diary }
                }.disabled(!core.prefs.bool("reminders.enabled", true))
                #if os(macOS)
                let computer = core.get("settings.reminders.on_computer")
                MoreNote(text: computer["rings"].bool
                         ? computer["others"].bool ? "Gli avvisi di allenamento e pasti arrivano su ogni computer collegato. Se colleghi un telefono, arrivano lì. Quelli del Diario arrivano dove li accendi." : "Gli avvisi di allenamento e pasti arrivano su questo Mac. Se colleghi un telefono, arrivano lì. Quelli del Diario arrivano dove li accendi."
                         : "Gli avvisi di allenamento e pasti arrivano sul telefono collegato, non su questo Mac. Quelli del Diario arrivano dove li accendi.")
                #endif
            } else if !allowed {
                MoreCard { MoreRow(icon: "bell", title: "Consenti le notifiche", detail: "I promemoria già scelti arrivano anche qui.") { Task { if await ask() { allowed = true; m.touch(); MoreReminders.resync(core) } } } }
            } else { MoreNote(text: "Le notifiche sono consentite.") }
            if denied {
                MoreNote(text: "Le notifiche di WellCraft sono bloccate. Consentile nelle impostazioni del sistema, poi riaccendi il promemoria.")
                MoreButton(title: "Apri le impostazioni di sistema", style: .ghost) { MoreReminders.openSystemSettings() }.padding(.top, 8)
            }
        }.task { if !JournalReminders.testing { allowed = await MoreReminders.access() == .allowed; if allowed, m.second { m.touch() } } }
    }
    private func ask() async -> Bool { let ok = await JournalReminders.allowed(); denied = !ok; return ok }

    /// Quelli che ci sono già; se non ce n'è, una proposta spenta che non scrive niente finché non si accende.
    @ViewBuilder private func rows(_ kind: String, _ area: MoreArea, _ icon: String, _ title: String, _ time: String) -> some View {
        let all = core.get("settings.reminders.list").array.map { MoreReminder(raw: $0) }.filter { $0.kind == kind }
        if all.isEmpty {
            let time = m.hour(kind, time)
            row(icon, area, L10n.s(title), L10n.s("Ogni giorno"), time, { m.setHour(kind, nil, $0) }, Binding(get: { false }, set: { _ in
                Task { if await ask() { m.accept(kind, L10n.s(title), time); done() } }
            }))
        }
        ForEach(all) { r in
            row(icon, area, r.title, kind == "training" && !r.body.isEmpty ? r.body : r.daysText, r.time, { m.setHour(kind, r.id, $0) }, Binding(get: { r.enabled }, set: { on in
                Task { let ok = on ? await ask() : true; if ok { core.perform("settings.reminders.set_enabled", ["id": r.id, "enabled": on]); done() } }
            }))
        }
    }
    private var diary: some View {
        let r = JournalReminders.row(core, .time), kind = JournalPractice.time.kind, time = r?["time"].string ?? m.hour(kind, "21:00")
        return row("mind", .mind, L10n.s("Un momento per te"), r.map { MoreReminder(raw: $0).daysText } ?? L10n.s("Ogni giorno"), time, { m.setHour(kind, r?["id"].int, $0) }, Binding(get: { r?["enabled"].bool ?? false }, set: { on in
            Task { let ok = on ? await ask() : true; if ok { JournalReminders.save(core, .time, time: time, on: on, device: r?["lead_days"].int ?? JournalReminders.here) } }
        }))
    }
    /// L'ora accanto all'interruttore; coi caratteri molto grandi va sotto.
    private func row(_ icon: String, _ area: MoreArea, _ title: String, _ detail: String, _ time: String, _ set: @escaping (String) -> Void, _ on: Binding<Bool>) -> some View {
        let clock = DatePicker(selection: Binding(get: { CoreStore.timeFormatter.date(from: time) ?? Date() }, set: { set(CoreStore.timeFormatter.string(from: $0)) }), displayedComponents: .hourAndMinute) { Text(verbatim: "\(L10n.s(title)), \(L10n.s("Ora"))") }
            .labelsHidden().todayFont(15).fixedSize()
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                MoreRowLabel(icon: icon, area: area, title: title, detail: detail)
                if !type.isAccessibilitySize { clock }
                MoreSwitch(isOn: on, label: title)
            }
            if type.isAccessibilitySize { clock.padding(.bottom, 10) }
        }
    }
    private func done() { if !JournalReminders.testing { MoreReminders.resync(core) } }
}
