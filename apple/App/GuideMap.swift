import SwiftUI

// La mappa della guida iniziale: ogni impostazione dell'app sta qui una volta sola, con il passo e il posto, oppure fra le escluse con
// il motivo. La legge la guida (`GuideSteps.swift`) e la controlla `scripts/controlla-guida.py`, che cade se nasce un'impostazione non elencata.
// Una voce per riga. «*» sta per una parte variabile. `apri.` è un rimando a una schermata, `sistema.` un permesso del sistema: non hanno chiave.
// Le voci di Salute sono in `HealthGuide.swift`, che nella versione pubblica non c'è.

enum GuideStep: String, CaseIterable, Identifiable {
    case areas, training, nutrition, mind, ai, devices, reminders, look
    var id: String { rawValue }
    /// Spenta l'area, il passo si salta. Il passo di Diario e Salute dipende dalle sue righe.
    var area: CraftArea? { switch self { case .training: return .training; case .nutrition: return .nutrition; default: return nil } }
}

struct GuideItem {
    enum Place { case shown, more }
    enum Device { case both, mac, phone }
    let key: String, step: GuideStep, place: Place, on: Device
    /// Arriva da sé sugli altri dispositivi collegati: su un secondo dispositivo non si richiede.
    let travels: Bool
    /// Permesso o consenso: parte spento.
    let delicate: Bool
    let area: CraftArea?
    init(_ key: String, _ step: GuideStep, _ place: Place, on: Device = .both, travels: Bool = true, delicate: Bool = false, area: CraftArea? = nil) {
        self.key = key; self.step = step; self.place = place; self.on = on; self.travels = travels; self.delicate = delicate; self.area = area
    }
    var here: Bool {
        #if os(macOS)
        return on != .phone
        #else
        return on != .mac
        #endif
    }
}

enum GuideMap {
    static let items: [GuideItem] = base + health
    private static var health: [GuideItem] {
        #if os(macOS) || !WC_STORE
        return HealthGuide.items
        #else
        return []
        #endif
    }

    private static let base: [GuideItem] = [
        // 1. Le aree
        GuideItem("areas.training", .areas, .shown),
        GuideItem("areas.nutrition", .areas, .shown),
        GuideItem("areas.mind", .areas, .shown),
        GuideItem("profile.name", .areas, .shown),
        GuideItem("apri.collega", .areas, .shown),
        GuideItem("apri.importa", .areas, .more),
        GuideItem("desk.board.*", .areas, .more),
        // 2. Allenamento
        GuideItem("training.area.*", .training, .shown),
        GuideItem("training.sport.*", .training, .shown),
        GuideItem("training.rest_s", .training, .more),
        GuideItem("training.bar_kg", .training, .more),
        GuideItem("training.plates", .training, .more),
        GuideItem("seduta.auto_rest", .training, .more),
        GuideItem("seduta.sound", .training, .more),
        GuideItem("seduta.rir_default", .training, .more),
        GuideItem("seduta.hide_warm_done", .training, .more),
        GuideItem("training.gym.set", .training, .more),
        GuideItem("training.gyms.activate", .training, .more),
        GuideItem("training.run.map.set", .training, .more, travels: false, delicate: true),
        // 3. Nutrizione
        GuideItem("nutrition.goals.set", .nutrition, .shown),
        GuideItem("privacy.food_online", .nutrition, .shown, travels: false, delicate: true),
        GuideItem("nutrition.water.set_goal", .nutrition, .more),
        GuideItem("nutrition.fast.set", .nutrition, .more),
        GuideItem("nutrition.profile.set", .nutrition, .more),
        // 4. Diario (e Salute, nel suo file)
        GuideItem("mind.time_goal", .mind, .shown, area: .mind),
        GuideItem("sleep.proposal", .mind, .more, on: .phone, travels: false, delicate: true, area: .mind),
        // 5. La tua IA
        GuideItem("assistant.kind", .ai, .shown, on: .mac, travels: false),
        GuideItem("assistant.checked.*", .ai, .shown, on: .mac, travels: false, delicate: true),
        GuideItem("mcp.enabled", .ai, .shown, on: .mac, travels: false, delicate: true),
        GuideItem("mcp.allow.*", .ai, .shown, on: .mac, travels: false, delicate: true),
        GuideItem("consenso.ai_read", .ai, .shown, travels: false, delicate: true),
        GuideItem("consenso.ai_write", .ai, .shown, travels: false, delicate: true),
        GuideItem("consenso.mind_read", .ai, .shown, travels: false, delicate: true),
        GuideItem("consenso.mind_write", .ai, .shown, travels: false, delicate: true),
        GuideItem("assistant.model.*", .ai, .more, on: .mac, travels: false),
        GuideItem("assistant.effort.*", .ai, .more, on: .mac, travels: false),
        GuideItem("consenso.ai_claude", .ai, .more, travels: false, delicate: true),
        GuideItem("consenso.ai_chatgpt", .ai, .more, travels: false, delicate: true),
        GuideItem("apri.profilo", .ai, .more),
        // 6. I dispositivi
        GuideItem("sync.*", .devices, .shown, travels: false),
        GuideItem("consenso.daily", .devices, .shown, travels: false, delicate: true),
        GuideItem("consenso.server", .devices, .shown, travels: false, delicate: true),
        GuideItem("consenso.journal", .devices, .shown, travels: false, delicate: true),
        GuideItem("desk.shared", .devices, .more, travels: false),
        GuideItem("consenso.copy", .devices, .more, travels: false, delicate: true),
        // 7. Gli avvisi
        GuideItem("reminders.enabled", .reminders, .shown),
        GuideItem("settings.reminders.set_enabled", .reminders, .shown),
        GuideItem("sistema.notifiche", .reminders, .shown, travels: false, delicate: true),
        GuideItem("apri.promemoria", .reminders, .more),
        GuideItem("reminders.encourage", .reminders, .more, on: .phone),
        GuideItem("reminders.quiet_from", .reminders, .more),
        GuideItem("reminders.quiet_to", .reminders, .more),
        // 8. L'aspetto
        GuideItem("appearance.scheme", .look, .shown, travels: false),
        GuideItem("AppleLanguages", .look, .shown, travels: false),
        GuideItem("units.distance", .look, .shown),
        GuideItem("sistema.aggiornamenti", .look, .more, on: .mac, travels: false),
    ]

    // Le escluse, una per riga: «fuori: chiave — motivo». Le legge solo il controllo.
    //
    // Doppioni: il recupero e il bilanciere si scelgono una volta, con le chiavi delle Impostazioni.
    //
    // Hanno senso solo dopo, con qualcosa di già scritto.
    // fuori: nutrition.plan.set_enabled — serve un piano già scritto
    // fuori: nutrition.goals.set_meal_shares — serve un obiettivo già scritto
    // fuori: nutrition.goals.set_program — serve un obiettivo già scritto
    // fuori: plans.activate — sceglie la scheda in uso, non è una preferenza
    // fuori: desk.programmi.no — «Lascia così» sulla proposta di allungare una seduta
    // fuori: training.load_changes.set — risposta a una proposta della seduta
    // fuori: nutrition.foods.set_unit — unità di un singolo alimento
    // fuori: nutrition.shopping.set_recipe — contenuto della lista della spesa
    // fuori: pantry.set — contenuto della dispensa
    // fuori: today.checklist.set — spunta di un giorno
    // fuori: labs.queue.set — coda dei documenti da controllare
    // fuori: program_targets.set_list — nome di un campo mostrato nel registro, non una scelta
    //
    // Solo nella build per i professionisti, o in quella di prova.
    // fuori: app.role — visuale del professionista, nascosta nelle altre build
    // fuori: bridge.pros — professionisti, nascosti nelle altre build
    // fuori: nutrition.plan.set_share — condivisione con un professionista
    // fuori: pro.agenda.set_status — agenda del professionista
    // fuori: pro.profile.set — scheda del professionista
    // fuori: profile.birth_year — si salva con nutrition.profile.set, che è nel passo Nutrizione
    // fuori: profile.height_cm — si salva con nutrition.profile.set, che è nel passo Nutrizione
    // fuori: health.consents.set_scopes — consensi firmati con un professionista
    // fuori: health.consent.drafts — bozze di quei consensi
    // fuori: health.linked — schermata nascosta; la lettura si apre dal passo del Diario
    // fuori: health.denied — come sopra
    // fuori: health.import.zones — fusi orari delle importazioni da Apple Salute, li scrive l’app
    // fuori: account.* — account su un server, non offerto
    // fuori: labs.read.trial — esiste solo nella copia di prova
    // fuori: mac.render.view — vista chiesta dalle prove
    //
    // Si cambiano con un gesto mentre si guarda, e l'app ricorda l'ultimo.
    // fuori: desk.sidebar.collapsed — barra stretta: è un gesto
    // fuori: desk.attivita.giorni — periodo guardato
    // fuori: labs.months — periodo guardato
    // fuori: labs.view — grafici o elenco
    // fuori: labs.filter — elenco guardato
    // fuori: desk.esercizi.* — elenco guardato
    // fuori: nut.diary.hours — vista per ore o per pasti
    // fuori: nut.hero.* — numero in evidenza
    // fuori: nut.section — ultima scheda aperta
    // fuori: mind.time.span — periodo guardato
    // fuori: wc.seduta.showPrev — colonna della seduta
    // fuori: seduta.rest_default — è lo stesso valore di training.rest_s, che è nella guida
    // fuori: seduta.bar_kg — è lo stesso valore di training.bar_kg, che è nella guida
    // fuori: assistant.claude.alias — quale versione ha risposto a un nome breve, lo dice Claude Code
    // fuori: assistant.defaults — se il predefinito delle nuove chat è già partito dal nome breve
    // fuori: assistant.section.* — un modello diverso per una sezione, in La tua IA
    // fuori: assistant.panel — pannello aperto o chiuso
    // fuori: assistant.opinions — a quali altri modelli si chiede un parere, in Impostazioni
    // fuori: assistant.final.asked — se la risposta finale si scrive solo a richiesta, in Impostazioni
    // fuori: assistant.width — larghezza del pannello
    // fuori: assistant.current.* — conversazione aperta
    // fuori: assistant.unsaved — le conversazioni che non si sono riuscite a scrivere, per non toglierne gli allegati
    // fuori: desk.note — note aperte o chiuse
    // fuori: seduta.concentrata.kg.letto — spiegazione già letta
    // fuori: phone.board.* — disposizione di prima, riletta una volta
    // fuori: layout.* — copia di «Personalizza» che viaggia, scritta da sola
    // fuori: today.modules.set — disposizione precedente a «Personalizza»
    // fuori: nutrition.layout.set — disposizione precedente a «Personalizza»
    // fuori: training.layout.set — disposizione precedente a «Personalizza»
    // fuori: meditation.* — dove si era arrivati
    //
    // Memoria dell'app: avvisi già visti, primo avvio, stato interno.
    // fuori: nut.guide.spesa — spiegazione già vista
    // fuori: privacy.food_online_told — spiegazione già vista
    // fuori: sleep.proposal.skipped — «Non ora» di oggi
    // fuori: desk.shared.* — domanda già fatta sui riquadri
    // fuori: onboarding.done — stato del primo avvio
    // fuori: onboarding.terms — condizioni, prima della guida
    // fuori: desk.terms.accepted — condizioni, prima della guida
    // fuori: desk.benvenuto.visto — benvenuto, prima della guida
    // fuori: desk.welcome.* — stato del primo avvio sul Mac
    // fuori: wc.onboarding.* — stato del primo avvio sull'iPhone
    // fuori: wc.splash.seen.3 — animazione d'apertura
    // fuori: guide.* — stato di questa guida
    // fuori: copy.wipe — cancellazione della copia in sospeso
    // fuori: copy.refused — segno interno: il server non accetta più la copia di questo telefono
    // fuori: consenso.notice — presa visione: compare prima dei consensi, nei passi 5 e 6
    // fuori: consenso.adult — età dichiarata con le condizioni
    //
    // Senza interfaccia.
    // fuori: units.weight — nessun comando nell'app
    // fuori: units.height — nessun comando nell'app
    // fuori: privacy.lock — l'app la ignora
    // fuori: privacy.analytics — l'app non raccoglie niente
}
