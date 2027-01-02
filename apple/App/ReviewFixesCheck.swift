#if DEBUG
import SwiftUI
import UserNotifications

/// I difetti trovati rileggendo il codice il 31/12/2026, uno per prova, con dati inventati. Li lanciano `--desk-correzioni` sul Mac e
/// `--prova-correzioni` sul telefono. `sql`: un guasto finto nell'archivio di prova.
@MainActor enum ReviewFixesCheck {
    static func run(_ core: CoreStore, sql: (String) -> Void, check: (String, Bool) -> Void) {
        look(core, check); document(check); planLog(core, sql, check); numbers(check); food(check); label(check); program(check); kept(check); values(core, sql, check); nights(core, check); sheets(check); drafts(core, sql, check); copies(core, check); finishNote(core, check); twice(core, check); undo(core, sql, check); checkin(core, sql, check); summary(core, check); long(core, check); held(core, sql, check); phone(core, sql, check); wide(core, check)
        check("cardio: da chilometri a metri la distanza si svuota, fra sport uguali resta", CardioForm.kept("5", from: "run", to: "swim").isEmpty && CardioForm.kept("5", from: "run", to: "other").isEmpty && CardioForm.kept("5", from: "run", to: "cycle") == "5")
        let year = Calendar(identifier: .gregorian).component(.year, from: Date())
        check("anno di nascita: fino a quest'anno", NutProfileScreen.years == 1900...year)
        check("riscaldamento: la parola corta è tradotta", L10n.s("riscaldam.") == (L10n.isItalian ? "riscaldam." : "warm-up"))
        let moves = stretchCatalog(core)
        check("mobilità: la figura si trova dal nome, non dal codice", !moves.isEmpty && moves.allSatisfy { FigureStore.shared.figure(named: $0.name) != nil } && moves.contains { FigureStore.shared.figure(named: $0.figure) == nil })
    }

    /// Un documento scelto al posto di un altro: se il nuovo non si legge, quello di prima resta.
    private static func document(_ check: (String, Bool) -> Void) {
        #if os(macOS) || !WC_STORE
        func there(_ n: String) -> Bool { HealthFiles.url(n).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
        do {
            let old = try HealthFiles.write(Data("%PDF-1.4 inventato".utf8), ext: "pdf").name
            let bad = try? HealthImportScreen.swap(old) { try HealthFiles.importFile(at: URL(fileURLWithPath: "/non-esiste/inventato.pdf")) }
            check("documento sostituito: se il nuovo non si legge, quello di prima resta", bad == nil && there(old))
            let new = try HealthImportScreen.swap(old) { let w = try HealthFiles.write(Data("%PDF-1.4 nuovo".utf8), ext: "pdf"); return (w.name, w.type, "Inventato") }.name
            check("documento sostituito: se il nuovo si legge, quello di prima va via", there(new) && !there(old))
            HealthFiles.delete(new)
        } catch { check("documento sostituito: \(error)", false) }
        #endif
    }

    /// Registrare il piano toglie le voci previste che non ha: si sa prima quali, con la stessa regola del nucleo.
    private static func planLog(_ core: CoreStore, _ sql: (String) -> Void, _ check: (String, Bool) -> Void) {
        let day = "2031-03-03", f = ["Piano inventato", "Previsto inventato"].map { core.perform("nutrition.foods.save", ["name": $0, "kcal": 100])?["id"].int ?? 0 }
        sql("INSERT INTO plan_items (date, meal, name, grams, food_id) VALUES ('\(day)', 'Pranzo', 'Piano inventato', 80, \(f[0])), ('\(day)', 'Cena', 'Fuori catalogo inventato', 50, NULL);"); core.refresh()
        func put(_ food: Int, _ meal: String = "Pranzo") { core.perform("nutrition.diary.add", ["date": day, "meal": meal, "planned": true, "items": [["food_id": food, "grams": 80]]]) }
        func all() -> [J] { core.get("nutrition.diary.day", ["date": day])["meals"].array.flatMap { $0["items"].array } }
        func gone(_ meal: String? = nil) -> [String]? { try? PlanLog.removes(core, day, meal: meal) }
        put(f[0]); check("piano: una voce prevista uguale torna, non si chiede", gone() == [])
        put(f[1]); put(f[1], "Cena"); check("piano: una che il piano non ha si dice, e solo del suo pasto", gone() == ["Previsto inventato"] && gone("Pranzo") == ["Previsto inventato"] && gone("Cena") == [])
        let r = core.perform("nutrition.plan.log", ["date": day]), names = all().map { $0["name"].str + "|" + $0["meal"].str }.sorted()
        check("piano: registrato, è sparita quella detta e nessun'altra", r?["logged"].int == 1 && r?["skipped"][0].str == "Fuori catalogo inventato" && names == ["Piano inventato|Pranzo", "Previsto inventato|Cena"])
        put(f[0]); check("piano: già mangiata, quella prevista non torna e si dice", gone() == ["Piano inventato"])
        // Aperto dal diario di un altro giorno, il piano non dice «Oggi».
        let tabs = { (d: String) in PlanLog.tab(d, today: "2026-12-04") }, it = L10n.isItalian
        check("piano: le linguette dicono il giorno vero", tabs("2026-12-04") == "Oggi" && tabs("2026-12-05") == "Domani" && tabs("2026-12-02").contains("2") && tabs("2026-12-06").contains("6") && tabs("2026-12-03") != "Oggi")
        check("piano: la domanda dice il giorno, se non è oggi", PlanLog.title("2026-12-04", today: "2026-12-04") == L10n.s("Registrare fra i pasti?") && (!it || PlanLog.title("2026-12-08", today: "2026-12-04") == "Registrare fra i pasti di martedì 8 dicembre 2026?") && PlanLog.title("2026-12-08", today: "2026-12-04").contains("2026"))
        for x in all() { core.perform("nutrition.diary.delete", ["id": x["id"].int ?? 0]) }
        sql("DELETE FROM plan_items WHERE date = '\(day)';"); for x in f { core.perform("nutrition.foods.delete", ["id": x]) }; core.refresh()
    }

    /// Una scheda esportata e importata torna con durata, colore e icona; una riga con troppi valori aspetta una correzione.
    private static func look(_ core: CoreStore, _ check: (String, Bool) -> Void) {
        do {
            let day: [String: Any] = ["name": "A", "exercises": [["exercise_id": 1, "sets": 3, "reps_min": 8, "reps_max": 10]]]
            let id = core.perform("training.programs.save", ["name": "Andata inventata", "minutes": 75, "color": "ocra", "icon": "flag", "days": [day]])?["id"].int ?? 0
            let text = try core.call("training.export.program", ["id": id, "format": "json"])["text"].str, p = try core.call("training.import.parse", ["format": "json", "text": text])
            var a: [String: Any] = ["name": "Ritorno inventato", "days": p["days"].raw ?? [], "create_missing": false]; LibDraft.keepLook(p, in: &a)
            let new = try core.call("training.import.commit", a)["id"].int ?? 0, back = core.get("training.programs.get", ["id": new])
            check("scheda importata: durata, colore e icona com'erano", back["minutes"].int == 75 && back["color"].str == "ocra" && back["icon"].str == "flag")
            var none: [String: Any] = [:]; LibDraft.keepLook(J(["name": "x"]), in: &none); check("scheda importata: ciò che il file non dice non si inventa", none.isEmpty)
            let wide = try core.call("training.import.parse", ["format": "csv", "text": "Esercizio,Serie,Ripetizioni,Carico\nPanca piana,4,8,62,5\n"])["days"].array.first?["exercises"].array.first?["errors"].array.first?.str ?? ""
            check("scheda importata: una riga con troppi valori si segna, anche in inglese", !wide.isEmpty && (L10n.isItalian || L10n.s(wide) == "More values than columns: a number with a comma needs quotation marks"))
            for x in [id, new] { core.perform("training.programs.delete", ["id": x]) }
        } catch { check("scheda importata: \(error)", false) }
        let one = String(localized: "\(3) giorni · \(1) di allenamento · \(1) serie in tutto"), many = String(localized: "\(3) giorni · \(3) di allenamento · \(12) serie in tutto")
        check("testi inglesi: «workout» al singolare e al plurale, «Saved meal», «Facility», «Other»", L10n.isItalian || (one == "3 days · 1 workout · 1 set in all" && many == "3 days · 3 workouts · 12 sets in all" && L10n.s("Pasto salvato") == "Saved meal" && (CraftStore.noHealth || L10n.s("Struttura") == "Facility") && L10n.kind("Altro") == "Other"))
    }

    /// Un permesso acceso solo su un altro dispositivo: la sincronizzazione ferma lo dice, e non parla di testo cambiato.
    private static func held(_ core: CoreStore, _ sql: (String) -> Void, _ check: (String, Bool) -> Void) {
        let there = L10n.s("L'hai acceso su un altro dispositivo. Per farlo valere anche qui, accendilo."), changed = L10n.s("Il testo del permesso è cambiato: serve di nuovo il tuo sì."), missing = L10n.s("Manca il tuo permesso.")
        let e = J(["purpose": "server", "elsewhere": true]), r = J(["purpose": "daily", "renew": true]), no = J(["purpose": "journal", "revoked": true])
        check("permesso fermo: ogni motivo ha la sua frase", SyncHeldNote.why([e]) == there && SyncHeldNote.why([r]) == changed && SyncHeldNote.why([e, r]) == missing && SyncHeldNote.why([e, no]) == missing && SyncHeldNote.why([no]) == L10n.s("Hai tolto il permesso. Puoi ridarlo quando vuoi."))
        let sync = SyncModel.shared; guard !sync.isLinked else { return check("permesso fermo: si parte scollegati", false) }
        SyncKeychain.memory = [:]; defer { SyncKeychain.memory = nil }
        core.perform("sync.link", ["key": core.get("sync.make_key")["key"].str, "group": "gruppo-inventato", "relay": "http://127.0.0.1:9", "slot": "posto-inventato"])
        for p in ["notice", "server"] { core.perform("privacy.set", ["purpose": p, "granted": true]) }
        // I dati d'esempio non partono mai: serve una misura scritta adesso, altrimenti non c'è niente di fermo.
        core.perform("training.body.save", ["date": core.today, "kind": "waist", "value": 80, "unit": "cm"])
        // Senza questa riga il sì vale come arrivato da fuori.
        sql("DELETE FROM _sync_given WHERE gid IN (SELECT gid FROM privacy_choices WHERE purpose = 'server')"); sync.reload()
        func mine(_ today: Bool) -> [J] { SyncHeldNote.list(sync, today: today).filter { $0["purpose"].str == "server" } }
        check("permesso acceso solo altrove: si dice, anche in Oggi", mine(false).count == 1 && mine(true).count == 1 && SyncHeldNote.why(mine(false)) == there)
        core.perform("privacy.set", ["purpose": "server", "granted": true]); sync.reload()
        check("permesso acceso anche qui: l'avviso sparisce", mine(false).isEmpty)
        check("permesso fermo: alla fine si scollega", sync.unlink())
    }

    private static func numbers(_ check: (String, Bool) -> Void) {
        let bad = ["nan", "NaN", "inf", "-inf", "infinity", "1e9", "0x10", "12 g", "", " ", ".", "-", "1,2,3", "1.2,3", "--2", String(repeating: "9", count: 400)].filter { Fmt.read($0) != nil || CardioForm.number($0) != nil || taParse($0) != nil }
        check("numeri: solo cifre e un separatore \(bad)", bad.isEmpty)
        check("tastierino: la virgola è sempre dei decimali", NutKeypad.number("1,250") == 1.25 && NutKeypad.number("12,5") == 12.5 && NutKeypad.number("1250") == 1250)
        check("numeri: quelli scritti bene si leggono", Fmt.read(" 12,5 ") == 12.5 && Fmt.read("12.5") == 12.5 && Fmt.read(",5") == 0.5 && Fmt.read("3.") == 3 && Fmt.read("-2") == -2 && Fmt.read("0") == 0)
        // Le migliaia: come WellCraft le scrive. `x` scambia i segni, perché in inglese è lo specchio.
        func x(_ t: String) -> String { L10n.isItalian ? t : String(t.map { $0 == "." ? "," : $0 == "," ? "." : $0 }) }
        let same = (Locale.current.decimalSeparator == ",") == L10n.isItalian
        let want: [(String, Double)] = same ? [("1.850", 1850), ("12.500", 12500), ("1.250.000", 1_250_000), ("1.850,5", 1850.5), ("-1.850", -1850), ("1,850", 1.85), ("1.5", 1.5), ("1.85", 1.85), ("0.125", 0.125), ("1850", 1850)] : [("1.850", 1.85), ("1,850", 1.85)]
        let off = want.filter { Fmt.read(x($0.0)) != $0.1 }.map { x($0.0) }
        check("numeri: le migliaia si leggono come si scrivono\(same ? "" : " (lingua e regione diverse: come prima)") \(off)", off.isEmpty)
        let farro = (try? CoreStore.shared.call("pantry.parse", ["text": x("1.500") + " g farro inventato"]))?["items"].array.first?["qty"].double
        check("numeri: il testo della credenza segue la stessa regola", farro == (same ? 1500 : 1.5))
        #if os(macOS) || !WC_STORE
        // Salute non indovina: chiede, e ogni risposta si legge in un modo solo. Un campo non toccato non si chiede.
        let ask = x("36.612"), many = HealthNumberAsk.answer(ask, thousands: true), few = HealthNumberAsk.answer(ask, thousands: false)
        check("Salute: un numero ambiguo si chiede", HealthNumberAsk.open(ask) && !["36,6", "36612", "120", "0.125", "36,61"].map(x).contains { HealthNumberAsk.open($0) } && !HealthNumberAsk.open(Fmt.typed(36.612, digits: 3), 36.612))
        check("Salute: le due risposte \(many), \(few)", Fmt.read(many) == 36612 && Fmt.read(few) == 36.612 && !HealthNumberAsk.open(many) && !HealthNumberAsk.open(few))
        #endif
        let odd = ["1.85.000", "1.2345", "12.50.000", "1.850.5"].map(x).filter { (Fmt.read($0) ?? 0) > 100 }
        check("numeri: gruppi sbagliati non diventano migliaia \(odd)", odd.isEmpty)
        let values = [0.125, 0.5, 1.125, 1.85, 62.5, 999, 1000, 1850, 1234.567, 12500, 1_250_000]
        let lost = values.filter { v in Fmt.read(Fmt.typed(v, digits: 3), digits: 3) != v || (same && Fmt.read(Fmt.n(v, digits: 3), digits: 3) != v) }
        check("numeri: scritto, mostrato e riaperto è lo stesso \(lost)", lost.isEmpty)
        check("numeri: nei chilometri tre cifre sono metri", CardioForm.number("1.850", thousands: false) == 1.85 && CardioForm.number("1,850", thousands: false) == 1.85 && PlanAnswers.number("5.125") == 5.125 && taParse("5,125", thousands: false) == 5.125)
    }

    private static func food(_ check: (String, Bool) -> Void) {
        let bad = NutNewFoodScreen.unreadable([("Energia", "120"), ("Proteine", "12,5 g"), ("Carboidrati", ""), ("Sale", "poco"), ("Porzione abituale", "-5")])
        check("alimento: i campi che non si leggono si nominano", bad == ["Proteine", "Sale", "Porzione abituale"].map { L10n.s($0) })
        check("alimento: vuoti e scritti bene passano", NutNewFoodScreen.unreadable([("Energia", "120"), ("Proteine", "12,5"), ("Grassi", " ")]).isEmpty)
    }

    /// Programma alimentare: fra «Uguale» e «Per giorno» i numeri dei singoli giorni restano.
    private static func program(_ check: (String, Bool) -> Void) {
        typealias D = NutProgramDraft.Day
        let seven = (0..<7).map { D(kcal: "\(1800 + $0 * 50)", protein: "100", carbs: "200", fat: "60") }
        var p = NutProgramDraft(seven, uniform: false)
        p.show(uniform: true); let one = p.day(3); p.show(uniform: false)
        check("programma: andata e ritorno, i sette giorni restano", one == seven[0] && p.days == seven)
        p.show(uniform: true); p.one.kcal = "2222"; p.show(uniform: false)
        check("programma: scritto un valore in «Uguale», i giorni restano", p.days == seven)
        p.show(uniform: true); check("programma: e quel valore si ritrova", p.day(5).kcal == "2222")
        var u = NutProgramDraft(Array(repeating: seven[2], count: 7)); u.one.kcal = "1999"; u.show(uniform: false)
        check("programma: da uno uguale i sette partono dagli stessi numeri", u.days.allSatisfy { $0.kcal == "1999" && $0.protein == "100" })
        u.days[4].kcal = "2400"; u.show(uniform: true); u.show(uniform: false); check("programma: cambiato un giorno, non si perde", u.days[4].kcal == "2400" && u.days[0].kcal == "1999")
    }

    /// Un alimento creato con una scelta a metà si aggiunge alla scelta, invece di chiuderla.
    private static func kept(_ check: (String, Bool) -> Void) {
        func page(_ n: String) -> ScreenRoute { ScreenRoute(area: .nutrition, screen: n) }
        for (way, above) in [("nuovo", ["nuovo"]), ("codice", ["codice", "nuovo"])] {
            let r = CraftRouter(); var got: [Int] = []; r.sheet = nil; r.path = [page("registra"), page("aggiungi")]
            let k = r.nutKeep(true) { got.append($0) }; r.path += above.map(page)
            check("alimento nuovo (\(way)): la pagina con la scelta resta, e lui si aggiunge", k == "2" && r.nutCreated(41, kept: k.flatMap(Int.init)) && r.path.map(\.screen) == ["registra", "aggiungi"] && got == [41])
        }
        let r = CraftRouter(); r.sheet = nil; r.path = [page("aggiungi")]; let k = r.nutKeep(false) { _ in }; r.path.append(page("nuovo"))
        check("alimento nuovo: senza scelta resta com'era", k == nil && !r.nutCreated(41, kept: nil) && r.path.count == 2)
    }

    /// Valori che una lettura fallita, o una pagina aperta da prima, avrebbe riscritto con quelli di partenza.
    private static func values(_ core: CoreStore, _ sql: (String) -> Void, _ check: (String, Bool) -> Void) {
        func away(_ table: String, _ body: () -> Void) { sql("ALTER TABLE \(table) RENAME TO \(table)_prova"); core.refresh(); body(); sql("ALTER TABLE \(table)_prova RENAME TO \(table)"); core.refresh(); core.failure = nil }
        let day = core.today; func goal() -> J { core.get("nutrition.goals.get", ["date": day]) }
        let mine = goal().dict.filter { ["kcal", "protein", "carbs", "fat", "visible"].contains($0.key) && !($0.value is NSNull) }
        core.perform("nutrition.goals.set", ["date_from": day, "kcal": 2111, "protein": 151, "carbs": 201, "fat": 71, "visible": "kcal"])
        var threw = false; away("goals") { do { try NutGoalDraft.calories(core, 1800) } catch { threw = true } }
        check("obiettivo suggerito: se quello di adesso non si legge, non si scrive niente", threw && goal()["kcal"].double == 2111 && goal()["protein"].double == 151)
        try? NutGoalDraft.calories(core, 1800)
        check("obiettivo suggerito: cambiano solo le calorie", goal()["kcal"].double == 1800 && goal()["protein"].double == 151 && goal()["carbs"].double == 201 && goal()["fat"].double == 71 && goal()["visible"].str == "kcal")
        try? NutGoalDraft.touched(core, ["kcal": 1700, "protein": 0, "carbs": 0, "fat": 0], from: J(nil))
        check("obiettivi: ciò che non si era letto non diventa zero", goal()["kcal"].double == 1700 && goal()["protein"].double == 151 && goal()["fat"].double == 71 && goal()["visible"].str == "kcal")
        if mine["kcal"] != nil { core.perform("nutrition.goals.set", mine.merging(["date_from": day]) { $1 }) }

        threw = false; away("nutri_prefs") { do { _ = try NutFastReminders.window(core) } catch { threw = true } }
        check("digiuno: una finestra che non si legge non è una finestra spenta", threw && (try? NutFastReminders.window(core)) != nil)

        // Il profilo cambiato altrove mentre la pagina era aperta.
        let seen = NutProfileFields(height: "170", year: "1990", sex: "M", activity: 1.55, change: 0), now = J(["height_cm": 171.5, "birth_year": 1991, "sex": "F", "activity": 1.2, "weekly_change_kg": -0.25])
        var typed = seen; typed.change = 0.5; let a = J(typed.kept(from: seen, stored: now))
        check("profilo: si cambia un campo solo, gli altri restano quelli dell'archivio", a["weekly_change_kg"].double == 0.5 && a["sex"].str == "F" && a["activity"].double == 1.2 && a["height_cm"].double == 171.5 && a["birth_year"].int == 1991)
        typed = seen; typed.height = ""; check("profilo: un campo svuotato dalla persona non torna", J(typed.kept(from: seen, stored: now))["height_cm"].isNull)

        // Uomo, Donna, di nuovo Uomo, con l'anno ancora a metà.
        typed = seen; typed.year = "19"; typed.sex = "F"; let half = typed.written(over: seen, height: true, year: false); typed.sex = "M"
        let back = J(typed.kept(from: half, stored: J(["sex": "F", "birth_year": 1990, "activity": 1.55, "weekly_change_kg": 0])))
        check("profilo: con l'anno a metà, tornare alla scelta di prima si salva", back["sex"].str == "M" && back["birth_year"].isNull && half.year == "1990" && half.sex == "F")

        // Una ricetta cambiata altrove mentre qui è aperta.
        func recipe(_ n: Double) -> J { J(["id": 5, "name": "Inventata", "servings": n, "items": [["food_id": 1, "name": "A", "grams": 100.0]]]) }
        let d = NutRecipeDraft(); d.follow(recipe(2)); let quiet = !d.elsewhere(recipe(2)) && d.elsewhere(recipe(3)); d.follow(recipe(3))
        check("ricetta cambiata altrove: senza modifiche si prende quella nuova", quiet && d.servings == 3 && !d.dirty)
        d.name = "Mia"; d.follow(recipe(4)); check("ricetta cambiata altrove: la modifica in corso resta, e si dice", d.name == "Mia" && d.servings == 3 && d.elsewhere(recipe(4)) && d.dirty)

        // Una voce veloce a metà nel vassoio.
        let p = NutPlate(); let empty = !p.unsaved; p.quick.energy = "350"
        check("voce veloce: scritta a metà conta fra ciò che si perde", empty && p.unsaved && p.items.isEmpty)
        let way = CraftRouter(); way.sheet = nil; way.path = [ScreenRoute(area: .nutrition, screen: "registra")]; let none = NutPlate().kept(way, core), k = p.kept(way, core)
        way.path.append(ScreenRoute(area: .nutrition, screen: "nuovo")); let made = way.nutCreated(0, kept: k.flatMap(Int.init))
        check("voce veloce: creando un alimento da «Cerca» la pagina resta, con la voce", none == nil && k == "1" && made && way.path.map(\.screen) == ["registra"] && p.quick.energy == "350")

        // La copia cifrata: ciò che si scrive mentre si salva resta da copiare.
        if let d = try? MoreData.exportAll(core), let f = try? MoreData.fingerprint(core, d), let copy = try? JSONSerialization.jsonObject(with: d) {
            let base = (core.prefs.str("sync.base"), core.prefs.str("sync.base_at"))
            func state() -> String { (try? core.call("settings.sync.compare", ["copy": copy]))?["state"].str ?? "" }
            core.perform("settings.sync.mark", ["fingerprint": f]); let same = state()
            let id = core.perform("nutrition.diary.quick_save", ["date": day, "meal": "Pranzo", "label": "Scritta durante la copia", "kcal": 90])?["id"].int ?? 0
            core.perform("settings.sync.mark", ["fingerprint": f])
            check("copia cifrata: ciò che si scrive mentre si salva risulta da copiare (\(same), \(state()))", same == "same" && state() == "local_changed")
            core.perform("nutrition.diary.quick_delete", ["id": id]); core.setPref("sync.base", base.0); core.setPref("sync.base_at", base.1)
        } else { check("copia cifrata: l'impronta si calcola", false) }

        // Una corsa già salvata: riprovando resta una, ma se è continuata non si perde il resto.
        func runs() -> [J] { core.get("training.history.list", ["kind": "run", "month": "2031-05"]).array }
        let begun = CoreStore.dayFormatter.date(from: "2031-05-06")!.timeIntervalSince1970
        for s in [1500, 1503, 1900] { _ = ttSaveActivity(core, kind: "run", name: "Corsa inventata", start: begun, seconds: s, distance: Double(s) * 3) }
        check("corsa già salvata: non si raddoppia, e se è continuata non si perde (\(runs().count))", Set(runs().compactMap { $0["duration_s"].int }) == [1500, 1900] && runs().count == 2)
        for r in runs() { core.perform("training.workout.delete", ["id": r["id"].int ?? 0]) }

        // Il calendario del dispositivo non cambia gli anni dell'archivio.
        #if os(macOS) || !WC_STORE
        let c = MedicineAlert.civil, when = c.date(from: DateComponents(year: 2031, month: 3, day: 3, hour: 9))!
        let l = MedicineAlert.plan([J(["id": 7, "name": "Inventato", "times": ["08:30"], "starts": "2031-03-03", "ends": "2031-03-06", "remind": true])], now: when, from: "22:00", to: "07:00")
        check("farmaci: giorni e anni sono sempre quelli gregoriani (\(l.count))", c.identifier == .gregorian && l.allSatisfy { $0.repeats || $0.when.year == 2031 })
        #endif

        // Lo stesso esercizio in due punti della seduta: la domanda dice il vero, il nucleo toglie tutte le copie.
        if core.get("training.workout.active").isNull, let w = core.perform("training.workout.start", ["name": "Seduta doppia inventata"])?["id"].int {
            let ids = core.get("training.exercises.list").array.prefix(2).compactMap { $0["id"].int }; for e in ids + ids.prefix(1) { core.perform("training.set.add", ["workout_id": w, "exercise_id": e, "load_kg": 40, "reps": 8]) }
            sql("UPDATE workout_sets SET position = 9 WHERE id = (SELECT max(id) FROM workout_sets WHERE workout_id = \(w))"); core.refresh()
            func all() -> [Int] { core.get("training.workout.active")["exercises"].array.compactMap { $0["exercise_id"].int } }
            let was = all(); check("esercizio doppio: si riconosce, e quello singolo no", TADoubled.twice(core, ids[0]) && !TADoubled.twice(core, ids[1]))
            core.perform("training.workout.remove_exercise", ["workout_id": w, "exercise_id": ids[0]])
            check("esercizio doppio: togliendolo spariscono tutte le copie (\(was.count))", was == [ids[0], ids[1], ids[0]] && all() == [ids[1]])
            core.perform("training.workout.delete", ["id": w])
        }
        for a in [TADoubled.Act.remove, .replace] {
            let say = TADoubled.title(a, "Panca inventata") + TADoubled.text(a), all = L10n.isItalian ? "tutte le copie" : "every copy"
            check("esercizio doppio: si dice che vale per tutte le copie", say.contains("Panca inventata") && say.components(separatedBy: all).count == 3)
        }
    }

    /// Ore di sonno svuotate nel check-in.
    private static func nights(_ core: CoreStore, _ check: (String, Bool) -> Void) {
        func said(_ time: String) -> String { MoreReminder(raw: J(["kind": "appointment", "title": "Visite", "time": time, "lead_days": 1] as [String: Any])).subtitle(nextAppointment: "2026-12-20T09:15:00") }
        check("promemoria di una visita: si vede l'ora a cui suona", said("18:00").contains("19") && said("18:00").contains("18:00") && said("").contains("09:15"))
        let day = "2026-10-12"; func row() -> J { core.get("mind.checkin.get", ["date": day])["checkin"] }; func night() -> J { JournalCheckin.sleep(core, day) }
        func clear(all: Bool = false) -> Bool { let was = PsycheDraft(row(), sleep: night()); var d = was; if all { d = PsycheDraft() }; d.hours = ""; d.minutes = ""; return JournalCheckin.save(core, day, d, was: was) }
        core.perform("sleep.save", ["date": day, "start_at": "2026-10-11T23:30:00", "end_at": "2026-10-12T07:00:00", "source": "phone"]); core.perform("mind.checkin.save", ["date": day, "mood": 4])
        let old = night(); var blank = PsycheDraft(row(), sleep: old); blank.hours = ""; blank.minutes = ""
        let hidden = try? SleepTimes.now(core, day, seen: J(nil)), shown = try? SleepTimes.now(core, day, seen: old), none = try? SleepTimes.now(core, "2026-10-09", seen: J(nil))
        check("notte nuova: una che c'era e non si vedeva ferma il primo salvataggio", hidden == nil && shown?["start_at"].str == old["start_at"].str && none?.isNull == true)
        check("sonno svuotato: si dice prima di salvare", SleepTimes.gone(old, blank) != nil && SleepTimes.gone(old, PsycheDraft(row(), sleep: old)) == nil && SleepTimes.gone(J(nil), blank) == nil)
        check("sonno svuotato: si toglie, e si può rimettere", clear() && night().isNull && row()["mood"].int == 4 && UndoCenter.shared.item != nil)
        UndoCenter.shared.undo(core); check("sonno svuotato: «Annulla» rimette anche gli orari", night()["start_at"].str == old["start_at"].str && night()["end_at"].str == old["end_at"].str && night()["source"].str == "phone")
        _ = clear(); core.perform("sleep.save", ["date": day, "minutes": 300]); UndoCenter.shared.undo(core)
        check("sonno svuotato: «Annulla» non copre una notte scritta dopo", night()["minutes"].int == 300); core.perform("sleep.save", ["date": day, "start_at": "2026-10-11T23:30:00", "end_at": "2026-10-12T07:00:00", "source": "phone"])
        check("check-in e sonno tolti insieme", clear(all: true) && night().isNull && row().isNull)
        UndoCenter.shared.undo(core); check("check-in e sonno tolti insieme: «Annulla» li rimette tutti e due", night()["minutes"].int == 450 && row()["mood"].int == 4)
        // Dalle pagine di Salute: la stessa regola.
        check("notte eliminata: si toglie, con «Annulla»", SleepTimes.remove(core, day, name: "prova") && night().isNull)
        core.perform("sleep.save", ["date": day, "minutes": 300]); UndoCenter.shared.undo(core)
        check("notte eliminata: «Annulla» non copre una notte scritta dopo", night()["minutes"].int == 300)
        core.perform("sleep.delete", ["date": day]); core.perform("mind.checkin.delete", ["date": day])
        #if os(macOS) || !WC_STORE
        // La notte del telefono sopra una misura di Salute: tolta, si vede quella sotto, e «Annulla» rimette la prima.
        if let id = core.perform("health.measurements.save", ["kind": "sleep", "value": 6, "unit": "h", "at": day + "T07:00:00"])?["id"].int {
            core.perform("sleep.save", ["date": day, "start_at": "2026-10-11T23:30:00", "end_at": "2026-10-12T07:00:00", "source": "phone"])
            let gone = SleepTimes.remove(core, day, name: "prova"), under = night()["source"].str == "health"; UndoCenter.shared.undo(core)
            check("notte sopra una misura di Salute: «Annulla» la rimette", gone && under && night()["source"].str == "phone" && night()["minutes"].int == 450)
            core.perform("sleep.delete", ["date": day]); core.perform("health.measurements.delete", ["id": id])
        } else { check("notte sopra una misura di Salute: la misura si scrive", false) }
        if let id = core.perform("health.measurements.save", ["kind": "sleep", "value": 7.5, "unit": "h", "at": day + "T07:00:00"])?["id"].int {
            core.perform("mind.checkin.save", ["date": day, "mood": 4]); core.failure = nil
            if night()["source"].str == "health" { let done = clear(), said = core.failure?.message == SleepTimes.fixed; core.failure = nil; check("sonno da Salute: non si toglie da qui, e non dice «salvato»", !done && said && night()["minutes"].int == 450) }
            else { check("sonno da Salute: la notte si legge dalle misure", false) }
            core.perform("health.measurements.delete", ["id": id]); core.perform("mind.checkin.delete", ["date": day])
        } else { check("sonno da Salute: la misura si scrive", false) }
        #endif
        core.failure = nil
    }

    private static func label(_ check: (String, Bool) -> Void) {
        func read(_ rows: String...) -> NutLabelValues { NutLabelParser.parse(rows: rows) }
        let fats = read("Grassi 20 g", "di cui acidi grassi monoinsaturi 9 g", "polinsaturi 4 g")
        check("etichetta: gli insaturi non sono saturi", fats.fat == 20 && fats.saturated == nil && read("Grassi 20 g", "di cui monoinsaturi 9 g", "di cui saturi 3 g").saturated == 3)
        let two = read("per porzione 25 g per 100 g", "Energia 100 kcal 400 kcal", "Grassi 2 g", "Proteine 3 g 12 g")
        check("etichetta: la sola colonna della porzione resta vuota", two.kcal == 400 && two.fat == nil && two.protein == 12 && read("per porzione 25 g per 100 g", "Energia 100 kcal").kcal == nil)
        func pasta(_ fat: Double) -> [String] { NutLabelValues(kcal: 359, protein: 12, carbs: 72, fat: fat).warnings }
        check("etichetta: «1,5» letto «15» si dice, il valore giusto no", !pasta(15).isEmpty && pasta(1.5).isEmpty)
    }

    // MARK: Excel

    /// Uno zip senza compressione: a `LibXLSX` basta.
    private static func zip(_ files: [(String, String)]) -> Data {
        func le(_ v: Int, _ n: Int) -> Data { Data((0..<n).map { UInt8(v >> ($0 * 8) & 255) }) }
        var out = Data(), dir = Data()
        for (name, text) in files {
            let n = Data(name.utf8), body = Data(text.utf8), at = out.count
            out += le(0x0403_4B50, 4) + Data(count: 14) + le(body.count, 4) + le(body.count, 4) + le(n.count, 2) + le(0, 2) + n + body
            dir += le(0x0201_4B50, 4) + Data(count: 16) + le(body.count, 4) + le(body.count, 4) + le(n.count, 2) + Data(count: 12) + le(at, 4) + n
        }
        let start = out.count
        return out + dir + le(0x0605_4B50, 4) + Data(count: 4) + le(files.count, 2) + le(files.count, 2) + le(dir.count, 4) + le(start, 4) + le(0, 2)
    }
    private static func sheets(_ check: (String, Bool) -> Void) {
        func sheet(_ s: String) -> String { "<worksheet><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>\(s)</t></is></c></row></sheetData></worksheet>" }
        func book(_ list: String) -> String { "<workbook xmlns:r=\"urn:r\"><sheets>\(list)</sheets></workbook>" }
        let rels = "<Relationships><Relationship Id=\"rId1\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Target=\"/xl/worksheets/sheet2.xml\"/></Relationships>"
        let pages = [("xl/worksheets/sheet1.xml", sheet("Altro")), ("xl/worksheets/sheet2.xml", sheet("Mio")), ("xl/_rels/workbook.xml.rels", rels)]
        func first(_ files: [(String, String)]) -> String? { (try? LibXLSX.rows(from: zip(files)))?.first?.first }
        let a = "<sheet name=\"A\" sheetId=\"1\" r:id=\"rId1\"/>", b = "<sheet name=\"B\" sheetId=\"2\" r:id=\"rId2\"/>"
        check("Excel: il primo foglio è quello dell'ordine in Excel", first(pages + [("xl/workbook.xml", book(b + a))]) == "Mio" && first(pages + [("xl/workbook.xml", book(a + b))]) == "Altro")
        check("Excel: un foglio nascosto non conta", first(pages + [("xl/workbook.xml", book(a.replacingOccurrences(of: "/>", with: " state=\"hidden\"/>") + b))]) == "Mio")
        check("Excel: senza l'elenco dei fogli si legge come prima", first(pages) == "Altro")
        func shared(_ cell: String, _ texts: String?) -> Result<[[String]], Error> {
            let page = [("xl/worksheets/sheet1.xml", "<worksheet><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\">\(cell)</c><c r=\"B1\"><v>60</v></c></row></sheetData></worksheet>")]
            return Result { try LibXLSX.rows(from: zip(page + (texts.map { [("xl/sharedStrings.xml", $0)] } ?? []))) }
        }
        func broken(_ x: Result<[[String]], Error>) -> Bool { if case .failure(let e as LibXLSX.Failure) = x { return e.message == "Il foglio Excel è danneggiato e non si può leggere." }; return false }
        let texts = "<sst><si><t>Panca piana</t></si></sst>"
        check("Excel: un testo condiviso si legge, e una cella vuota resta vuota", (try? shared("<v>0</v>", texts).get()) == [["Panca piana", "60"]] && (try? shared("", texts).get()) == [["", "60"]])
        check("Excel: un rimando a un testo che non c'è ferma l'importazione", broken(shared("<v>42</v>", texts)) && broken(shared("<v>-1</v>", texts)) && broken(shared("<v>x</v>", texts)) && broken(shared("<v>42</v>", nil)))
    }

    // MARK: Con un guasto finto

    private static let no = "BEGIN SELECT RAISE(ABORT, 'scrittura rifiutata per prova'); END;"

    private static func drafts(_ core: CoreStore, _ sql: (String) -> Void, _ check: (String, Bool) -> Void) {
        func name(_ id: Int?) -> String { core.taDraft(id)["name"].str }
        core.taSet("program.draft", ["id": 907, "name": "Vecchia"])
        sql("CREATE TRIGGER prova_no BEFORE INSERT ON training_state WHEN NEW.key = 'program.draft.907' \(no)")
        core.taKeepDraft(nil, ["name": "Nuova"]); core.taKeepDraft(908, ["id": 908, "name": "Altra"])
        check("bozze: quella che non si sposta resta", name(907) == "Vecchia" && name(908) == "Altra")
        sql("DROP TRIGGER prova_no;"); core.taKeepDraft(nil, ["name": "Nuova"])
        check("bozze: tolto il guasto, ognuna al suo posto", name(907) == "Vecchia" && name(nil) == "Nuova" && name(908) == "Altra")
        core.taDropDraft(907); core.taDropDraft(908); core.taDropDraft(nil)
    }

    /// Due copie dei dati di fila, nello stesso secondo: restano tutte e due.
    private static func copies(_ core: CoreStore, _ check: (String, Bool) -> Void) {
        let a = MoreData.safetyCopy(core, label: "prova-inventata"), b = MoreData.safetyCopy(core, label: "prova-inventata")
        check("copie dei dati: due di fila non si sovrascrivono", a != nil && b != nil && a != b && [a, b].compactMap { $0 }.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        for u in [a, b].compactMap({ $0 }) { try? FileManager.default.removeItem(at: u) }
    }

    /// «Termina» aperto senza nota, e la nota scritta intanto altrove: chiudendo resta. Quella scritta qui si salva.
    private static func finishNote(_ core: CoreStore, _ check: (String, Bool) -> Void) {
        let run = TrainingRuntime.shared, was = (run.finishedWorkoutId, run.finishedExtra, run.finishedNote)
        defer { run.finishedWorkoutId = was.0; run.finishedExtra = was.1; run.finishedNote = was.2 }
        for mine in ["", "Scritta qui"] {
            guard core.get("training.workout.active").isNull, let w = core.perform("training.workout.start", ["name": "Seduta inventata"])?["id"].int else { return check("nota della seduta: la seduta parte", false) }
            var draft = TAFinishDraft(core.get("training.workout.active"))
            core.perform("training.workout.note", ["id": w, "note": "Scritta altrove"]); core.perform("training.workout.feel", ["id": w, "feel": "dura"])
            if !mine.isEmpty { draft.note = mine }
            let no = TAFinish.close(core, core.get("training.workout.active"), draft, plan: nil), done = core.get("training.workout.get", ["id": w])
            check("nota della seduta: \(mine.isEmpty ? "quella scritta altrove resta" : "quella scritta qui si salva")", no == nil && done["note"].str == (mine.isEmpty ? "Scritta altrove" : mine) && done["feel"].str == "dura")
            core.perform("training.workout.delete", ["id": w])
        }
    }

    private static func twice(_ core: CoreStore, _ check: (String, Bool) -> Void) {
        for kind in ["timer", "stretch", "run"] {
            func save(_ start: Double) -> Int? { try? ttSaveActivity(core, kind: kind, name: "Prova inventata", start: start, seconds: 600).get() }
            func count() -> Int { core.get("training.history.list", ["kind": kind]).array.count }
            let was = count(), start = 1_796_400_000.0, first = save(start), again = save(start), one = count(), other = save(start + 3600)
            check("\(kind): riprovando non si salva due volte, un altro orario sì", first != nil && first == again && one == was + 1 && other != first && count() == was + 2)
            for id in [first, other] { core.perform("training.workout.delete", ["id": id ?? 0]) }
        }
    }

    private static func undo(_ core: CoreStore, _ sql: (String) -> Void, _ check: (String, Bool) -> Void) {
        func there() -> Bool { core.get("training.programs.list").array.contains { $0["name"].str == "Scheda da annullare" } }
        let p = core.perform("training.programs.save", ["name": "Scheda da annullare", "days": [["name": "Giorno", "exercises": [[String: Any]]()] as [String: Any]]])?["id"].int ?? 0
        sql("CREATE TRIGGER prova_no BEFORE INSERT ON trash \(no)"); core.failure = nil
        let gone = UndoCenter.shared.remove(core, "training.programs.delete", ["id": p], name: "prova"), said = core.failure != nil; core.failure = nil
        check("eliminare: se la copia per «Annulla» non si scrive, la voce resta e si dice", !gone && said && there() && UndoCenter.shared.item == nil)
        sql("DROP TRIGGER prova_no;")
        check("eliminare: tolto il guasto, si elimina", UndoCenter.shared.remove(core, "training.programs.delete", ["id": p], name: "prova") && !there() && UndoCenter.shared.item != nil)
        UndoCenter.shared.undo(core); check("eliminare: «Annulla» la rimette", there())
        if let back = core.get("training.programs.list").array.first(where: { $0["name"].str == "Scheda da annullare" })?["id"].int { core.perform("training.programs.delete", ["id": back]) }
    }

    private static func checkin(_ core: CoreStore, _ sql: (String) -> Void, _ check: (String, Bool) -> Void) {
        let day = "2026-10-09"; func row() -> J { core.get("mind.checkin.get", ["date": day])["checkin"] }
        core.perform("mind.checkin.save", ["date": day, "mood": 4, "stress": 2, "note": "Nota inventata"])
        // Il modulo si era aperto vuoto: la persona risponde a una domanda sola.
        var d = PsycheDraft(); d.answers["energy"] = 3
        check("check-in: ciò che non si è visto resta", JournalCheckin.save(core, day, d, was: PsycheDraft()) && row()["mood"].int == 4 && row()["stress"].int == 2 && row()["energy"].int == 3 && row()["note"].str == "Nota inventata")
        // Una risposta vista e tolta si toglie ancora.
        let seen = PsycheDraft(row()); d = seen; d.answers["stress"] = nil
        check("check-in: una risposta tolta si toglie", JournalCheckin.save(core, day, d, was: seen) && row()["stress"].isNull && row()["mood"].int == 4)
        sql("ALTER TABLE mind_checkins RENAME TO mind_checkins_prova"); core.failure = nil; d = PsycheDraft(); d.answers["energy"] = 5
        let done = JournalCheckin.save(core, day, d, was: PsycheDraft()), said = core.failure != nil
        sql("ALTER TABLE mind_checkins_prova RENAME TO mind_checkins"); core.failure = nil; core.refresh()
        check("check-in: se non si legge non si salva, e si dice", !done && said && row()["energy"].int == 3 && row()["mood"].int == 4)
        // Una lettura fallita si segnala al giro dopo: l'avviso del guasto finto coprirebbe le prove seguenti.
        DispatchQueue.main.async { core.failure = nil }
        core.perform("mind.checkin.delete", ["date": day])
    }

    // MARK: L'avviso finale di un timer lungo, e la visita coperta dal silenzio

    private static func long(_ core: CoreStore, _ check: (String, Bool) -> Void) {
        typealias N = TrainingNotifier.Notice
        let t = DeskTimer.shared, on = t.start(name: "Lungo inventato", mode: "tabata", config: ["work_s": 20, "rest_s": 10, "rounds": 50]), all = t.notices(from: 0), later = t.notices(from: 600); t.discard()
        let fit = TrainingNotifier.fit(all, room: 40)
        check("timer lungo: \(all.count) fasi, con 40 posti la fine c'è ed è la prima messa", on && all.count > 40 && fit.count == 40 && fit.first == all.last && fit.first?.end == true && Array(fit.dropFirst()) == Array(all.prefix(39)))
        check("timer lungo: con un posto solo, o nessuno, resta la fine", TrainingNotifier.fit(all, room: 1) == [all[all.count - 1]] && TrainingNotifier.fit(all, room: -3) == [all[all.count - 1]])
        check("timer lungo: a metà la fine arriva all'ora giusta", later.last?.end == true && later.last.map { $0.after + 600 } == all.last?.after)
        check("timer corto: ci sono tutti", TrainingNotifier.fit(Array(all.suffix(5)), room: 40).count == 5)
        check("timer senza fine: solo i cambi di fase", TrainingNotifier.fit([N(title: "a", body: "", after: 5)], room: 40).count == 1)
        #if os(macOS) || !WC_STORE
        func at(_ s: String) -> Date { MoreReminder.parse(s) ?? .distantPast }
        let visit = at("2026-12-05T07:30:00"), night = at("2026-12-04T23:00:00"), noon = at("2026-12-04T12:00:00")
        func prefs(_ to: String, _ on: Bool = true) -> MorePrefs { MorePrefs(raw: J(["reminders.quiet_from": "22:00", "reminders.quiet_to": to, "reminders.enabled": on ? "true" : "false"])) }
        func mute(_ m: Int, _ now: Date, _ to: String = "08:00", on: Bool = true) -> MoreReminders.Mute? { MoreReminders.mute(visit: visit, minutes: m, now: now, prefs: prefs(to, on)) }
        check("visita alle 7:30 chiesta alle 23: il silenzio copre l'avviso, e si dice", [30, 60, 120].allSatisfy { mute($0, night) == .quiet })
        check("visita alle 7:30 chiesta a mezzogiorno: suona prima del silenzio", [30, 60, 120, -1].allSatisfy { mute($0, noon) == nil })
        check("visita: se il silenzio finisce prima, suona; senza avviso non si dice niente", mute(30, night, "06:00") == nil && mute(0, night) == nil)
        check("visita: l'ora già passata si dice, e non è colpa del silenzio", mute(-1, night) == .past && mute(1440, night) == .past)
        check("visita: con i promemoria spenti si dice quello", mute(30, noon, on: false) == .off && mute(0, noon, on: false) == nil)
        let ten = at("2026-12-05T10:00:00")
        check("visita alle 10, avviso alle 6 tenuto fino alle 8: alle 7 suona ancora, alle 8 è passato", MoreReminders.mute(visit: ten, minutes: 240, now: at("2026-12-05T07:00:00"), prefs: prefs("08:00")) == nil && MoreReminders.mute(visit: ten, minutes: 240, now: at("2026-12-05T08:00:00"), prefs: prefs("08:00")) == .past)
        check("scadenza fra tre giorni: una settimana prima è passata, il giorno prima no", MoreReminders.mute(deadline: at("2026-12-07T15:00:00"), days: 7, now: noon, prefs: prefs("08:00")) == .past && MoreReminders.mute(deadline: at("2026-12-07T15:00:00"), days: 1, now: noon, prefs: prefs("08:00")) == nil)
        #endif
    }

    // MARK: Dati sostituiti mentre qualcosa è in corso, file che mancano, referto cambiato

    /// Sostituisce i dati più volte, e con loro il registro dell'IA: va dopo le prove che lo guardano.
    static func moved(_ core: CoreStore, _ check: (String, Bool) -> Void) {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("solo-json-inventato", isDirectory: true); defer { try? fm.removeItem(at: root) }
        guard let clean = try? core.call("system.export_all").dict else { return check("importazione: copia di prova", false) }
        core.perform("docs.save", ["area": "training", "title": "Presente inventato", "file_path": "qui.csv", "file_type": "text"])
        core.perform("docs.save", ["area": "training", "title": "Assente inventato", "file_path": "via.csv", "file_type": "text"])
        let docs = root.appendingPathComponent(DataFiles.documents); try? fm.createDirectory(at: docs, withIntermediateDirectories: true); try? Data("inventato".utf8).write(to: docs.appendingPathComponent("qui.csv"))
        var e = MoreExportState(); core.prepareFullExport(into: &e)
        check("esportazione: il solo .json dice quali file restano fuori", e.type == .json && e.lacking.contains("Presente inventato") && e.lacking.contains("Assente inventato"))
        guard let full = try? core.call("system.export_all").dict else { return check("importazione: copia con i documenti", false) }
        let r = TrainingRuntime.shared, t = DeskTimer.shared
        r.setRest(total: 90, left: 80, body: "Panca inventata"); r.chosenDay = 1
        let on = t.start(name: "Prova inventata", mode: "amrap", config: ["duration_s": 600]) && !core.taGet("rest").isNull && !core.taGet("timer2").isNull
        // Se i dati non entrano, ciò che è in corso resta.
        _ = try? MoreData.importAll(core, ["format": "altro"], from: nil, root: root)
        check("importazione non riuscita: recupero e timer restano", on && r.restEnd != nil && t.kind == .timer)
        do {
            let missing = try MoreData.importAll(core, full, from: nil, root: root), said = MoreData.imported(missing, folder: false)
            check("importazione: il solo .json dice quale file manca", missing.contains("Assente inventato") && !missing.contains("Presente inventato") && said.contains("Assente inventato") && !said.contains(L10n.isItalian ? "cartella" : "folder"))
            print("   \(said)")
            r.adjustRest(15); t.toggle(); t.lap()
            check("importazione: recupero e timer di prima non entrano nei dati nuovi", r.restEnd == nil && r.chosenDay == nil && t.kind == nil && core.taGet("rest").isNull && core.taGet("timer2").isNull)
        } catch { check("importazione: riesce \(error)", false) }
        #if os(macOS) || !WC_STORE
        report(core, check)
        #endif
        do { try MoreData.importAll(core, clean, from: nil) } catch { check("importazione: si torna ai dati di prova", false) }
        core.failure = nil
    }

    #if os(macOS) || !WC_STORE
    private static func report(_ core: CoreStore, _ check: (String, Bool) -> Void) {
        func log(_ event: String, _ who: String) -> String { HealthConsentText.access(J(["event": event, "who": who, "what": "Referto inventato", "at": "2026-12-04T10:00:00"]), withWho: true).0 }
        check("registro: una copia inviata non ha destinatario, in tutte e due le lingue", ["document_shared", "share_revoked"].allSatisfy { e in log(e, "Copia inviata") == log(e, "") && log(e, "Copy sent") == log(e, "") && log(e, "Rossi inventato").contains("Rossi inventato") })
        check("condivisioni: «Copia inviata» si legge nella lingua di adesso", ["Copia inviata", "Copy sent"].allSatisfy { HealthConsentText.recipient($0) == L10n.s("Copia inviata") } && HealthConsentText.recipient("Rossi inventato") == "Rossi inventato")
        check("Apple Salute: la stessa ora negli altri fusi", HealthFmt.iso(Date(timeIntervalSince1970: 1_796_472_000), in: ["Europe/Rome", "America/New_York", "inventato"]) == ["2026-12-05T13:00:00", "2026-12-05T07:00:00"])
        let it = L10n.isItalian
        check("registro: con un destinatario la frase è tutta nella lingua dell'app", log("document_shared", "Rossi inventato") == (it ? "Hai inviato «Referto inventato» a Rossi inventato" : "You sent “Referto inventato” to Rossi inventato")
              && log("share_revoked", "Rossi inventato") == (it ? "Hai revocato «Referto inventato» a Rossi inventato" : "You revoked access to “Referto inventato” for Rossi inventato") && log("document_shared", "") == (it ? "Hai inviato «Referto inventato»" : "You sent “Referto inventato”"))
        let fm = FileManager.default, root = core.databaseURL.deletingLastPathComponent(), copy = root.appendingPathComponent("Copie/prova-inventata.json"), new = fm.temporaryDirectory.appendingPathComponent("nuovo-inventato.pdf")
        try? fm.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true); try? Data("inventato".utf8).write(to: new)
        defer { for u in [copy, new] { try? fm.removeItem(at: u) } }
        func at(_ n: String) -> URL { MacHealthFiles.directory.appendingPathComponent(n) }
        /// Un referto con il suo file, che una copia nomina oppure no; poi il modulo lo cambia o lo toglie.
        func change(_ old: String, copied: Bool, _ pick: (inout HealthFilePick) -> Void) -> Bool {
            try? Data("inventato".utf8).write(to: at(old)); try? Data((copied ? old : "altro").utf8).write(to: copy)
            var a: [String: Any] = ["title": "Referto inventato", "kind": "Referto", "date": core.today, "file_path": old, "file_type": "pdf"]
            a["id"] = core.perform("health.documents.save", a)?["id"].int; a["file_path"] = nil; a["file_type"] = nil
            var p = HealthFilePick(); pick(&p)
            guard p.save(core, a, old: old) else { return false }
            FileKeeper.shared.check(core, root: root)
            return fm.fileExists(atPath: at(old).path)
        }
        check("referto sostituito: il file di prima resta se una copia lo nomina", change("prima-inventato-1.pdf", copied: true) { $0.choose(new) })
        try? Data("altro".utf8).write(to: copy); FileKeeper.shared.check(core, root: root)
        check("referto sostituito: tolta la copia, va via", !fm.fileExists(atPath: at("prima-inventato-1.pdf").path))
        check("referto sostituito: senza copie va via subito", !change("prima-inventato-2.pdf", copied: false) { $0.choose(new) })
        check("referto: «Togli il file» toglie anche con una copia", !change("prima-inventato-3.pdf", copied: true) { $0.remove() })
        for d in core.get("health.documents.list").array where d["title"].str == "Referto inventato" { core.perform("health.documents.delete", ["id": d["id"].int ?? 0]); if let u = MacHealthFiles.url(d["file_path"].string) { FileKeeper.remove(u) } }
    }
    #endif

    private static func summary(_ core: CoreStore, _ check: (String, Bool) -> Void) {
        let dump: [String: Any] = ["format": "wellcraft", "version": 1, "tables": ["mind_checkins": [[String: Any]](repeating: ["date": "2026-10-09"], count: 3), "programs": [["name": "Inventata"]], "pantry_items": [["name": "Riso inventato"]]]]
        let s = (try? JSONSerialization.data(withJSONObject: dump)).flatMap { try? MoreData.summarize($0, core: core) }
        check("importazione: nell'elenco ci sono tutte le aree, e la somma torna", s?.totalRows == 5 && s?.areas.reduce(0) { $0 + $1.rows } == 5 && s?.areas.first { $0.area == "mind" }?.rows == 3)
    }

    // MARK: I difetti trovati il 1º gennaio

    private static func phone(_ core: CoreStore, _ sql: (String) -> Void, _ check: (String, Bool) -> Void) {
        // Il piano personale: le persone di fiducia non si leggono, e con loro tutto il piano. Il campo si potrebbe scrivere lo stesso.
        let plan = ["early_signals": "Uno inventato", "what_helps": "Due inventato", "what_to_avoid": "Tre inventato", "first_steps": "Quattro inventato", "evening_routine": "Cinque inventato"]
        let mine = JournalPlan.now(core) ?? [:]; core.perform("mind.plan.save", plan)
        sql("ALTER TABLE mind_contacts RENAME TO mind_contacts_prova"); core.refresh(); core.failure = nil
        let wrote = JournalPlan.write(core, ["what_helps": "Nuovo inventato"]), told = core.failure != nil
        sql("ALTER TABLE mind_contacts_prova RENAME TO mind_contacts"); core.refresh(); core.failure = nil
        check("piano personale: se gli altri campi non si leggono non si scrive, e si dice", !wrote && told && JournalPlan.now(core) == plan)
        check("piano personale: un campo solo, gli altri restano", JournalPlan.write(core, ["what_helps": "Nuovo inventato"]) && JournalPlan.now(core) == plan.merging(["what_helps": "Nuovo inventato"]) { $1 })
        core.perform("mind.plan.save", mine)

        // Il check-in tolto che non si elimina.
        let day = "2026-10-11"; func row() -> J { core.get("mind.checkin.get", ["date": day])["checkin"] }
        core.perform("mind.checkin.save", ["date": day, "mood": 4]); let seen = PsycheDraft(row()); sql("CREATE TRIGGER prova_no BEFORE DELETE ON mind_checkins \(no)")
        let gone = JournalCheckin.save(core, day, PsycheDraft(), was: seen), said = core.failure != nil; core.failure = nil
        check("check-in: se non si elimina non dice «salvato»", !gone && said && row()["mood"].int == 4)
        sql("DROP TRIGGER prova_no;"); check("check-in: tolto il guasto, si elimina", JournalCheckin.save(core, day, PsycheDraft(), was: seen) && row().isNull)

        // Le ore di sonno corrette a mano.
        func night() -> J { JournalCheckin.sleep(core, day) }
        func sleep(_ h: String, _ m: String) -> Bool { let was = PsycheDraft(row(), sleep: night()); var d = was; d.hours = h; d.minutes = m; return JournalCheckin.save(core, day, d, was: was) }
        core.perform("sleep.save", ["date": day, "start_at": "2026-10-10T23:30:00", "end_at": "2026-10-11T07:00:00", "source": "phone"])
        let old = night()
        check("sonno: corretto di poco, gli orari restano e la durata è della persona", sleep("7", "10") && night()["minutes"].int == 430 && night()["start_at"].str == "2026-10-10T23:30:00" && night()["end_at"].str == "2026-10-11T07:00:00" && night()["source"].str == "manual")
        check("sonno: se la durata non torna si dice prima, se torna no", SleepTimes.lost(old, 240) && !SleepTimes.lost(old, 430) && !SleepTimes.lost(old, nil) && !SleepTimes.lost(J(["minutes": 450]), 240))
        check("sonno: la durata che non torna si salva senza orari", sleep("4", "0") && night()["minutes"].int == 240 && night()["start_at"].isNull && night()["end_at"].isNull)
        core.perform("sleep.delete", ["date": day])

        // Il piano di corsa cambiato altrove mentre l'elenco era a schermo.
        let before = core.get("training.run.plan.get")["sessions"].array.map(\.dict)
        func names() -> [String] { core.get("training.run.plan.get")["sessions"].array.map { $0["name"].str } }
        func put(_ l: [[String: Any]]) { core.perform("training.run.plan.save", ["sessions": l]) }
        put(["Prima", "Seconda", "Terza"].map { ["name": $0, "target_s": 1800] })
        let shown = RunPlan.current(core)?.list ?? [], ids = shown.map { J($0)["id"].int }
        put([shown[1], shown[2], ["name": "Nuova", "target_s": 1200]])
        var item = shown[2]; item["name"] = "Terza cambiata"
        check("corsa: si modifica la seduta giusta fra quelle di adesso", RunPlan.change(core, ids[2]) { $0[$1] = item } && names() == ["Seconda", "Terza cambiata", "Nuova"])
        check("corsa: si sposta la seduta giusta fra quelle di adesso", RunPlan.change(core, ids[2]) { l, i in if i > 0 { l.swapAt(i, i - 1) } } && names() == ["Terza cambiata", "Seconda", "Nuova"])
        core.failure = nil
        check("corsa: una seduta tolta altrove non torna, e si dice", !RunPlan.change(core, ids[0]) { $0[$1] = shown[0] } && core.failure?.code == "not_found" && names() == ["Terza cambiata", "Seconda", "Nuova"])
        core.failure = nil; put(before)
        func meters(_ t: String) -> Double?? { do { return .some(try runMeters(t)) } catch { return nil } }
        check("corsa: chilometri illeggibili o impossibili si dicono, vuoti no", ["cinque", "5 km", "0", "500"].allSatisfy { meters($0) == nil } && meters("") == .some(nil) && meters("5,125") == 5125)

        // Il peso scritto nel profilo: «Usa questo peso» e poi l'uscita. Il profilo è incompleto, quindi il fabbisogno resta ignoto.
        core.refresh(); let body = core.get("training.body.list").array.map { $0["id"].int }, born = core.get("nutrition.profile.get")["birth_year"].int
        sql("UPDATE profile SET birth_year = NULL"); core.refresh()
        func weights() -> [J] { core.get("training.body.list").array.filter { !body.contains($0["id"].int) } }
        if core.get("nutrition.energy", ["date": core.today]).isNull {
            var done: NutWeight?; _ = NutWeight.save(core, "78", &done); _ = NutWeight.save(core, "78", &done)
            check("profilo: lo stesso peso non si scrive due volte", weights().map { $0["value"].double } == [78])
            _ = NutWeight.save(core, "79", &done); check("profilo: corretto, resta uno solo", weights().map { $0["value"].double } == [79])
            for w in weights() { core.perform("training.body.delete", ["id": w["id"].int ?? 0]) }
            // Scritto prima di mezzanotte e corretto dopo: «oggi» è cambiato, il giorno del peso no.
            if let id = core.perform("training.body.save", ["date": "2026-10-12", "kind": "weight", "value": 78, "unit": "kg"])?["id"].int {
                done = NutWeight(id: id, text: "78", day: "2026-10-12"); _ = NutWeight.save(core, "79", &done)
                check("profilo: corretto dopo mezzanotte, il peso resta del suo giorno", weights().map { $0["date"].str } == ["2026-10-12"] && weights().first?["value"].double == 79)
                core.perform("training.body.delete", ["id": id])
            } else { check("profilo: il peso di ieri si scrive", false) }
            if let born { sql("UPDATE profile SET birth_year = \(born)"); core.refresh() }
            done = nil; _ = NutWeight.save(core, "68", &done)
            check("profilo: il peso scritto si salva anche se la stima c'era già", weights().map { $0["value"].double } == [68])
            check("profilo: un peso che non si legge si dice", NutWeight.save(core, "6,5", &done) != nil && weights().count == 1)
            for w in weights() { core.perform("training.body.delete", ["id": w["id"].int ?? 0]) }
        } else { check("profilo: la prova parte senza fabbisogno", false) }
        if let born { sql("UPDATE profile SET birth_year = \(born)"); core.refresh() }

        // Un modulo su una voce che non si legge.
        check("moduli: una voce che non c'è o non si legge non si apre vuota", core.opened("training.programs.list", id: -1) == nil && core.opened("prova.inesistente") == nil)

        // Una ricetta non letta, e un profilo non letto.
        let empty = NutRecipeDraft(); empty.load(J(nil)); let fresh = NutRecipeDraft(); fresh.load(J(["name": "Ricetta inventata", "servings": 2]))
        check("ricetta: se non si legge non si può salvare, e riletta sì", empty.unread(7) && !empty.unread(nil) && !fresh.unread(7) && fresh.name == "Ricetta inventata")
        let person = core.get("nutrition.profile.get")
        sql("ALTER TABLE profile RENAME TO profile_prova"); core.refresh()
        let refused = MoreUnitsScreen.change(core, "profile.height_cm", "181"); sql("ALTER TABLE profile_prova RENAME TO profile"); core.refresh(); core.failure = nil
        check("profilo: se non si legge non si riscrive, e si dice", refused == CoreStore.unread && core.get("nutrition.profile.get").dict as NSDictionary == person.dict as NSDictionary)

        // «Togli tutto» e «Annulla», con una voce che non torna.
        let meal = (date: "2026-10-12", name: "Spuntino"); func eaten() -> [J] { core.get("nutrition.diary.day", ["date": meal.date])["meals"].array.first { $0["meal"].str == meal.name }?["items"].array ?? [] }
        let food = core.get("nutrition.foods.list").array.first?["id"].int ?? 0
        core.perform("nutrition.diary.add", ["date": meal.date, "meal": meal.name, "items": [["food_id": food, "grams": 50], ["food_id": food, "grams": 70]]])
        core.perform("nutrition.diary.quick_save", ["date": meal.date, "meal": meal.name, "label": "Voce inventata", "kcal": 120])
        let all = eaten(); core.perform("nutrition.diary.clear_meal", ["date": meal.date, "meal": meal.name])
        sql("CREATE TRIGGER prova_no BEFORE INSERT ON diary WHEN NEW.grams = 50 \(no)")
        let left = NutMealScreen.giveBack(core, all, date: meal.date, meal: meal.name), half = eaten().count; core.failure = nil
        check("annulla un pasto: resta da rimettere solo ciò che non è tornato", all.count == 3 && left.count == 1 && left.first?["grams"].double == 50 && half == 2)
        sql("DROP TRIGGER prova_no;"); let rest = NutMealScreen.giveBack(core, left, date: meal.date, meal: meal.name)
        check("annulla un pasto: riprovando torna tutto, e una volta sola", rest.isEmpty && eaten().count == 3 && eaten().reduce(0) { $0 + ($1["grams"].double ?? 0) } >= 120)
        core.perform("nutrition.diary.clear_meal", ["date": meal.date, "meal": meal.name])

        // «Copia i pasti del giorno prima» con un guasto: non dice che non c'era nulla.
        core.perform("nutrition.diary.add", ["date": meal.date, "meal": meal.name, "items": [["food_id": food, "grams": 50]]])
        func copy(_ d: String, _ day: J? = nil) -> String? { NutDiaryScreen.copyYesterday(core, day ?? core.get("nutrition.diary.day", ["date": d]), date: d) }
        func there(_ d: String) -> Int { core.get("nutrition.diary.day", ["date": d])["meals"].array.reduce(0) { $0 + $1["items"].array.count } }
        let next = "2026-10-13", was = there(next); core.failure = nil
        sql("CREATE TRIGGER prova_no BEFORE INSERT ON diary WHEN NEW.grams = 50 \(no)"); let broken = copy(next), why = core.failure != nil; core.failure = nil
        sql("DROP TRIGGER prova_no;"); let blind = copy(next, J(nil)), blindWhy = core.failure != nil; core.failure = nil
        check("copia di ieri: un guasto si dice, e non «nulla da copiare»", was == 0 && broken == nil && why && blind == nil && blindWhy && there(next) == 0)
        let done = copy(next), again = copy(next)
        check("copia di ieri: poi riesce, e una volta sola", done == nil && there(next) == 1 && again != nil && there(next) == 1)
        core.perform("nutrition.diary.clear_meal", ["date": meal.date, "meal": meal.name]); core.perform("nutrition.diary.clear_meal", ["date": next, "meal": meal.name])

        // Il riscaldamento dopo un guasto.
        if core.get("training.workout.active").isNull, let w = core.perform("training.workout.start", ["name": "Seduta inventata"])?["id"].int {
            let e = core.get("training.exercises.list").array.first?["id"].int ?? 0
            func sets() -> Int { core.get("training.workout.active")["exercises"].array.flatMap { $0["sets"].array }.count }
            core.perform("training.set.add", ["workout_id": w, "exercise_id": e, "load_kg": 60, "reps": 8]); let was = sets()
            let fine = core.taWarmup(w, e) != nil
            check("riscaldamento: l'anteprima non aggiunge niente", fine && sets() == was && was > 0)
            core.perform("training.set.add", ["workout_id": w, "exercise_id": e, "set_type": "warmup"]); core.failure = nil
            let one = sets(), no = core.taWarmup(w, e) == nil, why = core.failure != nil; core.failure = nil
            check("riscaldamento: se c'è già si dice, e non si aggiunge niente", one == was + 1 && no && why && sets() == one)
            core.perform("training.workout.delete", ["id": w])
        }
        #if os(macOS) || !WC_STORE
        medicines(check)
        #endif
        #if !WC_STORE
        let read = Date(timeIntervalSince1970: 1_796_400_000)
        check("Apple Salute: l'ora è quella dell'ultima lettura", MoreHealthLinkScreen.when(read, now: read.addingTimeInterval(600)).contains(Fmt.italian("HH:mm").string(from: read)) && !MoreHealthLinkScreen.when(read, now: read.addingTimeInterval(90_000)).hasPrefix(L10n.isItalian ? "oggi" : "today"))
        #endif
        check("andatura: un numero impossibile non ferma WellCraft", CardioText.pace("run", seconds: 36_000, meters: 1e-15, miles: false) == nil && CardioText.pace("run", seconds: 1800, meters: 5000, miles: false)?.contains("6:00") == true)
    }

    #if os(macOS) || !WC_STORE
    private static func medicines(_ check: (String, Bool) -> Void) {
        let cal = Calendar.current; func at(_ h: Int, _ d: Int = 7) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h)) ?? Date() }   // il 7 è lunedì
        func med(_ id: Int, _ times: [String], starts: String = "", ends: String = "", days: [Int] = []) -> J { J(["id": id, "name": NSNull(), "times": times, "days": days, "starts": starts, "ends": ends]) }
        func plan(_ l: [J], now: Date) -> [MedicineAlert] { MedicineAlert.plan(l, now: now, from: "22:00", to: "08:00") }
        let full = (1...5).map { med($0, (0..<8).map { String(format: "%02d:00", 9 + $0) }) }
        let both = plan(full + [med(9, ["10:30"], ends: "2026-12-09")], now: at(8))
        check("avvisi: 40 che si ripetono e uno con la data, nessuno sparisce in silenzio", both.count == MedicineAlert.most && both.contains { $0.medicine == 9 } && both.last?.id == "med.more")
        // 39 che si ripetono e uno con la data che suona tre volte: resta un posto solo, e il più vicino deve tenere «Preso».
        let tight = plan(Array(full.dropLast()) + [med(5, (0..<7).map { String(format: "%02d:00", 9 + $0) }), med(9, ["10:30"], ends: "2026-12-09")], now: at(8))
        check("avvisi: con un posto solo, il più vicino con la data resta com'è", tight.count == MedicineAlert.most && tight.contains { $0.medicine == 9 && $0.when.day == 7 && !$0.slots.isEmpty } && tight.last?.id == "med.more")
        check("avvisi: 40 che si ripetono e basta, restano così", plan(full, now: at(8)).count == 40 && plan(full, now: at(8)).allSatisfy(\.repeats))
        func first(_ l: [J], _ now: Date) -> Date? { plan(l, now: now).compactMap { a in a.repeats ? cal.nextDate(after: now, matching: a.when, matchingPolicy: .nextTime) : cal.date(from: a.when) }.min() }
        check("avvisi: comincia stasera, non suona già stamattina", first([med(1, ["23:00"], starts: "2026-12-07")], at(7)) == at(8, 8) && first([med(1, ["23:00"], starts: "2026-12-07", days: [1, 7])], at(7)) == at(8, 8))
        check("avvisi: passata la mattina, o cominciata ieri, si ripete da solo", plan([med(1, ["23:00"], starts: "2026-12-07")], now: at(9)).allSatisfy(\.repeats) && plan([med(1, ["23:00"], starts: "2026-12-06")], now: at(7)).allSatisfy(\.repeats))
    }
    #endif

    // MARK: La seduta a schermo intero

    private static func wide(_ core: CoreStore, _ check: (String, Bool) -> Void) {
        func e(_ id: Int, _ done: [Bool]) -> TAExercise {
            TAExercise(id: id, name: "Inventato \(id)", short: "", muscle: "", unilateral: false, rest: 90, goal: "", note: "", sets: done.enumerated().map { TASetRow(id: id * 10 + $0, type: "working", label: "\($0 + 1)", prev: "—", kg: 60, reps: 8, rir: nil, done: $1, perSide: false) })
        }
        let list = [e(1, [true, true]), e(2, [true, false]), e(3, [false])], now = list[1]
        func look(_ l: [TAExercise], _ c: TAExercise?, _ w: Int?) -> TAFocusLook { TAFocusLook(l, current: c, watching: w) }
        let a = look(list, now, nil); check("schermo intero: parte da quello in corso", a.index == 1 && a.previous == 1 && a.next == 3 && !a.away)
        let b = look(list, now, TAFocusLook.go(3, list, current: now)); check("schermo intero: si guarda quello dopo con serie non finite, e lì ci si ferma", b.index == 2 && b.next == nil && b.previous == 2 && b.away)
        let c = look(list, now, TAFocusLook.go(1, list, current: now)); check("schermo intero: un esercizio finito si vede, e al primo ci si ferma", c.index == 0 && c.previous == nil && c.away && TAFocusStep.shown(list[0]) == nil)
        check("schermo intero: tornati a quello in corso si ritrova il recupero", TAFocusLook.go(2, list, current: now) == nil)
        check("schermo intero: tolto altrove quello che si guarda, si torna a quello in corso", look([list[0], list[1]], now, 3) == look([list[0], list[1]], now, nil))
        check("schermo intero: riordinata altrove, si resta su quello che si guarda", look([list[2], list[0], list[1]], now, 3).index == 0)
        check("schermo intero: finite altrove le serie di quello in corso, si va al primo da fare", look(list, list[0], nil).index == 1)
        let over = [list[0], e(4, [true])]; check("schermo intero: «Seduta completa» solo se lo è, e da lì si torna indietro", look(over, over[1], nil).index == nil && look(over, over[1], nil).previous == 4 && look(over, over[1], TAFocusLook.go(4, over, current: over[1])).index == 1)
        // Lo stesso esercizio all'inizio e alla fine: il nucleo ne fa due voci con lo stesso numero.
        var again = e(1, [false]); again.turn = 1; let twice = [list[1], list[0], e(3, [false]), again], second = look(twice, now, TAFocusLook.go(look(twice, now, 3).next ?? 0, twice, current: now))
        check("schermo intero: lo stesso esercizio due volte, si arriva alla seconda e si torna indietro", second.index == 3 && second.previous == 3 && second.next == nil && look(twice, now, second.previous).index == 2 && look(twice, now, 1).index == 1)
        check("schermo intero: un esercizio solo", look([now], now, nil).count == 1 && look([now], now, nil).next == nil)

        guard core.get("training.workout.active").isNull, let w = core.perform("training.workout.start", ["name": "Seduta inventata"])?["id"].int else { return check("proposta: la seduta parte", false) }
        defer { core.perform("training.workout.delete", ["id": w]); core.failure = nil }
        let ids = core.get("training.exercises.list").array.filter { $0["equipment"].str == "Bilanciere" }.prefix(2).compactMap { $0["id"].int }
        for x in ids { for _ in 0..<3 { core.perform("training.set.add", ["workout_id": w, "exercise_id": x]) } }
        // «set.add» non prende carico e ripetizioni: si scrivono dopo.
        for s in core.get("training.workout.active")["exercises"].array.flatMap({ $0["sets"].array }) { core.perform("training.set.update", ["id": s["id"].int ?? 0, "load_kg": 60, "reps": 8]) }
        core.perform("training.workout.superset", ["workout_id": w, "exercise_ids": ids])
        func rows(_ x: Int) -> [TASetRow] { TASessionData.exercises(core.get("training.workout.active"), widen: false).first { $0.id == x }?.sets ?? [] }
        func kg(_ x: Int) -> [Double?] { rows(x).map(\.kg) }
        func finish(_ x: Int, _ k: Int, _ reps: Int, _ rir: Int) { core.perform("training.set.update", ["id": rows(x)[k].id, "done": true, "reps": reps, "rir": rir]) }
        guard ids.count == 2, rows(ids[0]).count == 3, rows(ids[1]).count == 3 else { return check("proposta: due esercizi con tre serie", false) }
        let (one, two) = (ids[0], ids[1]); var p = TAAdapts()
        finish(one, 0, 12, 5); p.propose(core, rows(one)[0]); let up = p[one].flatMap { J($0.changes.first ?? [:])["to"]["load_kg"].double } ?? 0
        check("proposta: riserva alta, più carico, e niente scritto", up > 60 && kg(one) == [60, 60, 60] && p.latest == one)
        // Superserie: la serie dell'altro non fa perdere la proposta del primo.
        finish(two, 0, 3, 0); p.propose(core, rows(two)[0]); let down = p[two].flatMap { J($0.changes.first ?? [:])["to"]["load_kg"].double } ?? 99
        check("proposta: riserva bassa, meno carico, e in superserie ognuno ha la sua", down < 60 && p[one] != nil && p.latest == two)
        p.apply(core, one); check("proposta: «Applica» cambia subito le serie dopo, e solo le sue", kg(one) == [60, up, up] && kg(two) == [60, 60, 60] && p[one]?.applied == true)
        p.undo(core, one); check("proposta: «Annulla» le rimette com'erano", kg(one) == [60, 60, 60] && p[one] == nil)
        // Cambiata dopo la riserva, o il peso della serie a cui si sta per applicare.
        core.perform("training.set.update", ["id": rows(one)[0].id, "rir": 2, "reps": 8]); p.propose(core, rows(one)[0]); let calm = p[one]
        core.perform("training.set.update", ["id": rows(one)[0].id, "rir": 5, "reps": 12]); p.propose(core, rows(one)[0])
        check("proposta: cambiata la riserva si rifà", p[one] != nil && (calm == nil || calm?.text != p[one]?.text))
        let s = rows(one)[1]; core.perform("training.set.update", ["id": s.id, "load_kg": 65, "propagate": true]); p.changed(core, s)
        check("proposta: scelto a mano un altro peso per le serie dopo, non resta quella vecchia", p[one] == nil)
        core.perform("training.set.update", ["id": rows(two)[1].id, "load_kg": 40, "propagate": true]); p.apply(core, two)
        check("proposta: se non c'è più niente da adattare non dice di averlo fatto", p[two] == nil && kg(two) == [60, 40, 40])
        // Lo stesso esercizio una seconda volta, dopo l'altro: due voci distinte, e il rifiuto del nucleo non diventa un errore a ogni serie.
        core.perform("training.workout.add_exercises", ["workout_id": w, "exercise_ids": [one], "sets": 2])
        func now2() -> [TAExercise] { TASessionData.exercises(core.get("training.workout.active"), widen: false) }
        let l = now2(); check("proposta: lo stesso esercizio due volte ha due posti diversi", l.filter { $0.id == one }.count == 2 && Set(l.map(\.place)).count == l.count)
        core.perform("training.set.update", ["id": l.last?.sets.first?.id ?? 0, "done": true, "reps": 14, "rir": 5, "load_kg": 60]); core.failure = nil
        if let twin = now2().last?.sets.first { p.propose(core, twin) }; check("proposta: lì il nucleo non adatta, e non diventa un errore a ogni serie", now2().last?.sets.first?.done == true && p[one] == nil && core.failure == nil)
        check("proposta: in inglese non mescola l'italiano", L10n.isItalian || !TAAdaptBanner.message(J(["reason": "Motivo inventato", "changes": [["to": ["load_kg": 65, "reps": 8]]]])).contains("Motivo"))
    }

    /// Due giri di avvisi insieme si cancellerebbero a vicenda.
    static func turns(_ check: (String, Bool) -> Void) async {
        var log: [String] = []
        let one = MoreReminders.after(nil) { log.append("a"); for _ in 0..<20 { await Task.yield() }; try? await Task.sleep(nanoseconds: 50_000_000); log.append("b") }
        while log.isEmpty { await Task.yield() }
        let two = MoreReminders.after(one) { log.append("c") }; await two.value; await one.value
        check("avvisi: un giro comincia quando quello di prima è finito", log == ["a", "b", "c"])
        var put = 0, t: Task<Int, Never>?
        let list = (0..<5).map { UNNotificationRequest(identifier: "prova.\($0)", content: UNNotificationContent(), trigger: nil) }
        t = Task { await MoreReminders.deliver(list, pause: 1) { _ in put += 1; if put == 2 { t?.cancel() } } }
        _ = await t?.value; check("avvisi: un giro fermato non ne aggiunge altri", put == 2)
    }
}
#endif
