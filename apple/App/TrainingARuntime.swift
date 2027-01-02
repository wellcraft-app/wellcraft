import SwiftUI
import UserNotifications
#if os(iOS)
import UIKit
import AudioToolbox
#else
import AppKit
#endif

// Stato di esecuzione di Allenamento A: recupero in corso, notifiche locali, suoni, impostazioni, aiuti di prova.
// Il recupero e i timer salvano la data di fine nel nucleo (training.state.*): sopravvivono al riavvio.

// MARK: - Stato persistente nel nucleo

@MainActor extension CoreStore {
    /// Valore salvato con `training.state.set` (nessun ricaricamento delle viste).
    func taGet(_ key: String) -> J { ((try? read("training.state.get", ["key": key]))?["value"]) ?? J(nil) }
    /// L'errore, se non ha scritto. Chi non lo guarda perde al più un dato di passaggio; per il resto c'è `taSave`.
    @discardableResult func taSet(_ key: String, _ value: Any) -> CoreFailure? { taWrite("training.state.set", ["key": key, "value": value]) }
    @discardableResult func taClear(_ key: String) -> CoreFailure? { taWrite("training.state.clear", ["key": key]) }
    private func taWrite(_ cmd: String, _ args: [String: Any]) -> CoreFailure? {
        do { try call(cmd, args); return nil } catch let e as CoreFailure { return e } catch { return CoreFailure(code: "core", message: error.localizedDescription) }
    }
    /// Come `taSet`, e se non riesce lo dice a schermo. `nil` toglie il valore.
    @discardableResult func taSave(_ key: String, _ value: Any?) -> Bool {
        guard let e = value.map({ taSet(key, $0) }) ?? taClear(key) else { return true }
        failure = e; return false
    }
}

func taISO(_ d: Date) -> String {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
    return f.string(from: d)
}

// MARK: - Impostazioni dell'allenamento

struct TASettings: Equatable {
    var restDefault = 90        // secondi, per gli esercizi senza recupero del programma
    var autoRest = true         // avvia il recupero quando si spunta una serie
    var sound = true            // suono e vibrazione
    var barKg = 20.0            // bilanciere per il calcolo dei dischi
    var rirDefault = 2          // RIR scritto quando si spunta una serie senza RIR
    var hideWarmDone = false    // il riscaldamento fatto si nasconde dalla tabella
    /// Perché non si sono lette: allora questi sono i valori di partenza, e salvarli cancellerebbe quelli scelti.
    var unread: String?

    @MainActor static func load(_ core: CoreStore) -> TASettings {
        var s = TASettings(), v = J(nil)
        do { v = try core.read("training.state.get", ["key": "settings"])["value"] } catch { s.unread = error.localizedDescription }
        if let x = v["rest_default"].int { s.restDefault = x }
        if !v["auto_rest"].isNull { s.autoRest = v["auto_rest"].bool }
        if !v["sound"].isNull { s.sound = v["sound"].bool }
        if let x = v["bar_kg"].double { s.barKg = x }
        if let x = v["rir_default"].int { s.rirDefault = x }
        if !v["hide_warm_done"].isNull { s.hideWarmDone = v["hide_warm_done"].bool }
        return s
    }
    @MainActor func save(_ core: CoreStore) {
        if let unread { core.failure = CoreFailure(code: "read", message: unread); return }
        core.taSave("settings", ["rest_default": restDefault, "auto_rest": autoRest, "sound": sound, "bar_kg": barKg, "rir_default": rirDefault, "hide_warm_done": hideWarmDone])
        core.refresh()
    }
}

// MARK: - Notifiche locali

enum TrainingNotifier {
    /// Nelle catture e nel collaudo non si chiede nessun permesso.
    private static var off: Bool { CraftLaunch.args.contains("--snapshot") || CraftLaunch.args.contains("--desk-check") || Bundle.main.bundleIdentifier == nil }

    /// Chiede il permesso la prima volta; restituisce se le notifiche sono consentite.
    static func authorize() async -> Bool {
        if off { return false }
        let center = UNUserNotificationCenter.current()
        let s = await center.notificationSettings()
        switch s.authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        case .denied: return false
        default: return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        }
    }

    static func schedule(id: String, title: String, body: String, after seconds: TimeInterval) {
        if off || seconds < 1 { return }
        let c = UNMutableNotificationContent()
        c.title = L10n.s(title); c.body = L10n.s(body); c.sound = .default
        let req = UNNotificationRequest(identifier: id, content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false))
        UNUserNotificationCenter.current().add(req)
    }

    struct Notice: Equatable { let title, body: String; let after: TimeInterval; var end = false }
    /// iOS tiene al massimo 64 avvisi per app.
    static let most = 64
    /// Quelli che ci stanno: la fine c'è sempre, ed è la prima a essere messa; poi i cambi di fase più vicini.
    static func fit(_ all: [Notice], room: Int) -> [Notice] {
        let ends = all.filter(\.end).suffix(1)
        return Array(ends) + Array(all.filter { !$0.end }.prefix(max(0, room - ends.count)))
    }
    /// Gli avvisi di un timer, al posto di quelli di prima, nello spazio lasciato dagli altri promemoria.
    static func follow(_ ids: [String], _ all: [Notice]) {
        cancel(ids)
        guard !off, !all.isEmpty else { return }
        let mine = UUID(); turn = mine
        Task { @MainActor in
            guard await authorize(), turn == mine else { return }
            let others = await UNUserNotificationCenter.current().pendingNotificationRequests().filter { !ids.contains($0.identifier) }.count
            guard turn == mine else { return }
            for (id, n) in zip(ids, fit(all, room: min(ids.count, most - others))) { schedule(id: id, title: n.title, body: n.body, after: n.after) }
        }
    }
    /// Cambia a ogni avvio e a ogni fine: un permesso arrivato tardi non accende gli avvisi vecchi.
    private static var turn = UUID()

    static func cancel(_ ids: [String]) {
        if ids.count > 1 { turn = UUID() } // un timer; il recupero ha un avviso solo
        if off { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
    }
}

// MARK: - Suono e vibrazione

enum TrainingFeedback {
    /// Segnale di fine recupero o di cambio fase (con l'app aperta; in background parla la notifica).
    @MainActor static func signal(_ core: CoreStore) {
        guard TASettings.load(core).sound else { return }
        #if os(iOS)
        AudioServicesPlaySystemSound(1007)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #else
        (NSSound(named: "Glass") ?? NSSound(named: "Ping"))?.play()
        #endif
    }
}

// MARK: - Recupero e stato condiviso fra le schermate

@MainActor
final class TrainingRuntime: ObservableObject {
    static let shared = TrainingRuntime()
    private let core = CoreStore.shared

    /// Fine del recupero in corso (nil: nessun recupero). Resta valorizzata a recupero finito, fino alla serie successiva.
    @Published private(set) var restEnd: Date?
    @Published private(set) var restTotal = 0
    /// Secondi che mancavano quando il recupero è stato messo in pausa (nil: corre). In pausa `restEnd` non conta: vale `remaining`.
    @Published private(set) var restPaused: Int?
    @Published private(set) var notificationsDenied = false
    /// La serie da cui è partito il recupero: nella vista concentrata se ne segna la riserva.
    var restSet: Int?

    /// Passaggio di parametri fra schermate (il router non ne ha).
    var progressionExercise: Int?
    /// Seduta scelta al posto della prossima, per «Prima della seduta» (nil: la prossima).
    var chosenDay: Int?
    /// La seduta di corsa scelta in Cardio, con `legacy` se è del piano di corsa (nil: corsa libera).
    var runSession: J?
    /// Ordine delle sedute prima dell'ultimo cambio salvato, per rimetterlo.
    var previousOrder: (program: Int, days: [Int])?
    var finishedWorkoutId: Int?
    var finishedRunId: Int?
    /// Esito di workout.finish (record personali, cambi di carico) per la schermata di fine.
    var finishedExtra = J(nil)
    /// Perché la scheda non è stata aggiornata, se lo si era chiesto: la seduta è salvata comunque.
    var finishedNote: String?

    private var restTask: Task<Void, Never>?
    /// Il testo della notifica: serve ancora dopo una pausa o un ritocco.
    private var restBody = ""
    static let restNotification = "wc.rest"

    init() { restore() }

    /// Rilegge il recupero salvato: dopo un riavvio il conto alla rovescia riprende dalla data di fine.
    func restore() {
        let v = core.taGet("rest")
        guard let end = v["end"].double else { return }
        restBody = v["body"].str
        if let left = v["paused"].int, left > 0 {
            restPaused = left; restTotal = v["total"].int ?? left; restEnd = Date().addingTimeInterval(TimeInterval(left))
            return
        }
        let date = Date(timeIntervalSince1970: end)
        if date.timeIntervalSinceNow > -3600 {
            restEnd = date; restTotal = v["total"].int ?? Int(max(1, date.timeIntervalSinceNow))
            arm()
        } else { core.taClear("rest") }
    }

    func remaining(_ now: Date = Date()) -> Int {
        if let restPaused { return restPaused }
        guard let restEnd else { return 0 }
        return max(0, Int(ceil(restEnd.timeIntervalSince(now))))
    }

    /// Avvia il recupero: salva la data di fine, programma la notifica, chiede il permesso la prima volta.
    /// `of`: la durata intera, quando si riprende dopo una pausa.
    func startRest(total: Int, body: String, of whole: Int? = nil) {
        let end = Date().addingTimeInterval(TimeInterval(total))
        restEnd = end; restTotal = whole ?? total; restPaused = nil; restBody = body
        persist()
        Task { [weak self] in
            guard let self else { return }
            let ok = await TrainingNotifier.authorize()
            await MainActor.run { self.notificationsDenied = !ok && !CraftLaunch.args.contains("--snapshot") }
            // Mentre si chiedeva il permesso il recupero può essere stato saltato, ritoccato o messo in pausa.
            if ok { await MainActor.run { if self.restEnd == end, self.restPaused == nil { self.scheduleNotification() } } }
        }
        arm()
    }

    /// Per le catture: imposta il recupero con i secondi mancanti dati.
    func setRest(total: Int, left: Int, body: String) {
        restEnd = Date().addingTimeInterval(TimeInterval(left)); restTotal = total; restPaused = nil; restBody = body
        persist(); arm()
    }

    /// Dopo una serie spuntata: parte se il recupero automatico è acceso, si ferma se qui non si recupera (superserie).
    func afterSet(rest: Int, auto: Bool, body: String) {
        if rest <= 0 { skipRest() } else if auto { startRest(total: rest, body: body) }
    }

    /// In pausa non suona niente: né l'app né la notifica già programmata.
    func pauseRest() {
        let left = remaining()
        guard restPaused == nil, left > 0 else { return }
        restTask?.cancel()
        TrainingNotifier.cancel([Self.restNotification])
        restPaused = left
        persist()
    }

    func resumeRest() {
        guard let left = restPaused else { return }
        startRest(total: left, body: restBody, of: restTotal)
    }

    /// Il pulsante del recupero nella testata: avvia, mette in pausa o riprende, secondo com'è adesso.
    var restButton: (icon: String, label: String) {
        if restPaused != nil { return ("play.fill", L10n.s("Riprendi il recupero")) }
        return remaining() > 0 ? ("pause.fill", L10n.s("Metti in pausa il recupero")) : ("play.fill", L10n.s("Avvia il recupero"))
    }
    func pressRest(idle: Int, next: String) {
        if restPaused != nil { resumeRest() } else if remaining() > 0 { pauseRest() }
        else { startRest(total: max(idle, 1), body: TASessionData.bare(next)) }
    }

    func adjustRest(_ delta: Int) {
        guard restEnd != nil else { return }
        let left = remaining() + delta
        if left <= 0 { skipRest(); return }
        restEnd = Date().addingTimeInterval(TimeInterval(left)); restTotal = max(restTotal, left)
        if restPaused != nil { restPaused = left; persist(); return }
        persist()
        if !notificationsDenied { scheduleNotification() }
        arm()
    }

    func skipRest() {
        restTask?.cancel(); restEnd = nil; restTotal = 0; restPaused = nil
        core.taClear("rest")
        TrainingNotifier.cancel([Self.restNotification])
    }

    private func persist() {
        guard let restEnd else { return }
        var v: [String: Any] = ["end": restEnd.timeIntervalSince1970, "total": restTotal, "body": restBody]
        if let restPaused { v["paused"] = restPaused }
        core.taSet("rest", v)
    }

    private func scheduleNotification() {
        guard let restEnd else { return }
        TrainingNotifier.cancel([Self.restNotification])
        TrainingNotifier.schedule(id: Self.restNotification, title: restBody == TASessionData.complete ? "Recupero finito" : "Recupero finito, tocca a te", body: restBody, after: restEnd.timeIntervalSinceNow)
    }

    /// A fine recupero, con l'app aperta: suono e vibrazione. Lo stato salvato si toglie: a recupero finito non serve più.
    private func arm() {
        restTask?.cancel()
        guard let end = restEnd else { return }
        restTask = Task { [weak self] in
            let wait = end.timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            guard !Task.isCancelled, let self, self.restEnd == end, self.restPaused == nil else { return }
            if Date().timeIntervalSince(end) < 5 { TrainingFeedback.signal(self.core) }
            self.core.taClear("rest")
            self.objectWillChange.send()
        }
    }
}

// MARK: - Dati di prova per le catture (solo con --demo e --snapshot)

enum TrainingDemoPrep {
    private static var active: Bool { CraftLaunch.args.contains("--demo") && CraftLaunch.args.contains("--snapshot") }

    /// Una seduta a metà, come nel design: Spinta A (serie 3 della panca) o Tirata A (rematore a un lato).
    @MainActor static func session(_ core: CoreStore, unilateral: Bool) {
        guard active, core.get("training.workout.active").isNull else { return }
        // `--esercizi 6,7`: una seduta con questi, per le foto.
        if let ids = CraftLaunch.value("--esercizi")?.split(separator: ",").compactMap({ Int($0) }) {
            guard let w = core.perform("training.workout.start", ["name": L10n.s("Prova")])?["id"].int else { return }
            core.perform("training.workout.add_exercises", ["workout_id": w, "exercise_ids": ids, "sets": 3])
            for s in core.get("training.workout.get", ["id": w])["exercises"].array.flatMap({ $0["sets"].array }) { core.perform("training.set.update", ["id": s["id"].int ?? 0, "load_kg": 60, "reps": 8]) }
            return
        }
        // `--noload`: seduta senza alcun peso conosciuto, con il riscaldamento già chiesto.
        if has("--noload") {
            guard let w = core.perform("training.workout.start", ["name": L10n.s("Prova")])?["id"].int else { return }
            core.perform("training.workout.add_exercises", ["workout_id": w, "exercise_ids": [6, 7], "sets": 3])
            core.perform("training.workout.warmup", ["workout_id": w, "exercise_id": 6])
            return
        }
        let day = unilateral ? 2 : 1
        let ago: TimeInterval = unilateral ? 38 * 60 + 12 : 12 * 60 + 40
        guard let w = core.perform("training.workout.start", ["program_day_id": day, "started_at": taISO(Date().addingTimeInterval(-ago))]),
              let wid = w["id"].int else { return }
        func done(_ id: Int?, rir: Int = 2) { if let id { core.perform("training.set.update", ["id": id, "rir": rir, "done": true]) } }
        let exercises = w["exercises"].array
        let upto = unilateral ? 1 : 0
        for e in exercises.prefix(upto) { for s in e["sets"].array { done(s["id"].int) } }
        guard let cur = exercises.dropFirst(upto).first, let eid = cur["exercise_id"].int else { return }
        // Come nel design: una serie di riscaldamento. Con `--warmup`, le tre proposte.
        if has("--warmup") { core.perform("training.workout.warmup", ["workout_id": wid, "exercise_id": eid]) }
        else { core.perform("training.set.add", ["workout_id": wid, "exercise_id": eid, "set_type": "warmup"]) }
        for s in core.get("training.workout.get", ["id": wid])["exercises"].array.first(where: { $0["exercise_id"].int == eid })?["sets"].array ?? [] where s["set_type"].str == "warmup" { done(s["id"].int, rir: 3) }
        let sets = core.get("training.workout.get", ["id": wid])["exercises"].array.first { $0["exercise_id"].int == eid }?["sets"].array ?? []
        for (k, s) in sets.filter({ $0["set_type"].str != "warmup" }).prefix(unilateral ? 1 : 2).enumerated() { done(s["id"].int, rir: k == 1 ? 1 : 2) }
        // Per le catture: `--superset` lega i primi due esercizi della seduta.
        if has("--superset"), exercises.count >= 2, let a = exercises[0]["exercise_id"].int, let b = exercises[1]["exercise_id"].int {
            core.perform("training.workout.superset", ["workout_id": wid, "exercise_ids": [a, b]])
        }
        if has("--restdone") { core.taSet("settings", ["auto_rest": false]); TrainingRuntime.shared.setRest(total: 120, left: 0, body: "Serie successiva") }
        else if !CraftLaunch.args.contains("--norest") { TrainingRuntime.shared.setRest(total: unilateral ? 90 : 120, left: unilateral ? 65 : 84, body: "Serie successiva") }
    }

    static func has(_ flag: String) -> Bool { active && CraftLaunch.args.contains(flag) }

    /// Per fotografare lo stato di errore: `--fail` insieme a `--demo` e `--snapshot`.
    static var failure: String? { active && CraftLaunch.args.contains("--fail") ? L10n.s("Archivio occupato (errore simulato per la cattura).") : nil }

    /// Timer a intervalli a 2:16 (giro 3 di 8, lavoro, 24 s rimasti).
    @MainActor static func interval(_ core: CoreStore) {
        guard active, core.taGet("interval").isNull else { return }
        core.taSet("interval", ["name": L10n.s("Intervalli"), "work_s": 40, "rest_s": 20, "rounds": 8,
                                "start": Date().timeIntervalSince1970 - 136, "paused_total": 0])
        core.refresh()
    }

    /// Stretching: routine «Dopo la spinta», terza posizione, 12 s passati.
    @MainActor static func stretch(_ core: CoreStore) {
        guard active, core.taGet("stretch").isNull else { return }
        let list = core.get("training.stretch.list")
        guard let r = list.array.first, let data = r["items"].str.data(using: .utf8),
              let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        core.taSet("stretch", ["name": r["name"].str, "items": items, "start": Date().timeIntervalSince1970 - 112, "paused_total": 0])
        core.refresh()
    }

    /// Corsa a 24:18 e 4,62 km.
    @MainActor static func run(_ core: CoreStore) {
        guard active, core.taGet("run").isNull else { return }
        core.taSet("run", ["start": Date().timeIntervalSince1970 - 1458, "paused_total": 0, "distance_m": 4620, "laps": []])
        core.refresh()
    }
}
