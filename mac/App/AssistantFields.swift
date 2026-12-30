#if os(macOS)
import Foundation

/// I campi che le parole di una voce non dicono: si aggiungono in fondo, con il loro nome. Così nella scheda da confermare niente si scrive senza comparire.
@MainActor enum AssistantFields {
    /// Chi è la riga, quando e da chi è stata scritta: li segna WellCraft, non li sceglie nessuno. L'ordine si vede da quello delle righe.
    static let service: Set<String> = ["id", "gid", "hlc", "origin", "updated_at", "created_at", "created", "updated", "sorted_at", "done_at", "tidied_at", "applied_at", "received_at",
                                       "device", "written_by", "review", "tidied_by", "position", "sort"]

    /// Quando una voce cambia, questi invece contano: la scadenza fatta, il documento usato, il posto nell'elenco.
    static let still: Set<String> = service.subtracting(["position", "done_at", "applied_at"])

    /// Ciò che di `r` non si legge in `say`: si toglie un campo per volta e si guarda se il testo cambia.
    static func rest(_ r: J, of c: J, skip: Set<String> = [], say: (J) -> String) -> String {
        let table = c["table"].str, whole = say(r), links = c[c["op"].str == "delete" ? "links_before" : "links"]
        return keys(r).filter { k in
            !skip.contains(k) && !r[k].str.isEmpty && !empty.contains(r[k].str) && r[k].str != usual(table, k) && !linked(k, c) && (brief.contains("\(table).\(k)") || say(without(r, k)) == whole)
        }.map { "\(label(table, $0)): \(value(table, $0, r[$0], links))" }.joined(separator: ", ")
    }
    /// Lo stesso per una voce che cambia: solo i campi cambiati, com'erano e come sono.
    static func changed(_ c: J, _ all: [String], skip: Set<String>, say: (J) -> String) -> String {
        let table = c["table"].str, old = c["before"], new = c["row"], whole = say(new)
        return all.filter { !skip.contains($0) }.sorted { (order[$0] ?? 999, $0) < (order[$1] ?? 999, $1) }.compactMap { k -> String? in
            var d = new.dict; d[k] = old.dict[k]
            guard brief.contains("\(table).\(k)") || say(J(d)) == whole else { return nil }
            let name = label(table, k), a = value(table, k, old[k], c["links_before"]), b = value(table, k, new[k], c["links"])
            return old[k].str.isEmpty ? "\(name): \(b)" : new[k].str.isEmpty ? "\(name): \(a) → \(L10n.s("tolto"))" : "\(name): \(a) → \(b)"
        }.joined(separator: ", ")
    }

    private static func without(_ r: J, _ k: String) -> J { var d = r.dict; d[k] = NSNull(); return J(d) }
    private static func keys(_ r: J) -> [String] { r.dict.keys.filter { !service.contains($0) }.sorted { (order[$0] ?? 999, $0) < (order[$1] ?? 999, $1) } }
    private static let empty: Set<String> = ["{}", "[]"]
    /// Il nome dell'alimento, dell'esercizio o del contenitore è già nella riga.
    private static func linked(_ k: String, _ c: J) -> Bool {
        if ["day_id", "program_id", "workout_id", "recipe_id", "appointment_id"].contains(k), c["about"].string != nil { return true }
        return ["food_id", "exercise_id", "item_id"].contains(k) && c["name"].string != nil
    }
    /// Detti a metà dalle parole della voce («3 posizioni», «con valori propri»): qui per intero.
    private static let brief: Set<String> = ["program_exercises.custom", "program_targets.weeks", "program_targets.set_list", "stretch_routines.items", "plan_meta.enabled"]
    /// Il valore che ha ogni voce nuova: non dice niente. `nil`: si mostra sempre.
    private static func usual(_ table: String, _ k: String) -> String? {
        switch (table, k) {
        case (_, "source"): return "manual"
        case ("workouts", "status"): return "done"
        case ("appointments", "status"): return "scheduled"
        case (_, "status"): return "eaten"
        case ("workouts", "kind"), ("exercises", "kind"): return "strength"
        case ("program_days", "kind"): return "training"
        case (_, "set_type"): return "normal"
        case (_, "rep_scheme"), (_, "rir_weeks"), (_, "rir_sets"): return "fixed"
        case (_, "deload_at"): return "last"
        case (_, "bucket"): return "available"
        case (_, "sorted"): return "open"
        case (_, "slot"), (_, "in_library"), (_, "available"), ("reminders", "enabled"), ("today_modules", "visible"), ("workout_sets", "done"), ("athlete_profile", "confirmed"),
             ("foods", "custom"), ("exercises", "custom"), ("stretch_routines", "custom"): return "1"
        case (_, "paused_s"), (_, "alcohol"), (_, "priority"): return "0"
        default: return flags.contains(k) ? "0" : nil
        }
    }
    private static let flags: Set<String> = ["active", "planned", "done", "custom", "favorite", "estimated", "enabled", "completed", "unilateral", "per_side", "in_library", "deload", "available",
                                             "remind", "remind_name", "weight_own", "fat_own", "accepted", "corrected", "share_diary", "confirmed", "undone", "forgotten", "made"]

    static func value(_ table: String, _ k: String, _ v: J, _ links: J) -> String {
        if let n = links[k].string { return "«\(L10n.s(n))»" }
        let s = v.str
        if k.hasSuffix("_id") || k == "code" && v.raw is NSNumber { return String(localized: "numero \(s)") }
        if flags.contains(k) || table == "today_modules" && k == "visible", v.raw is NSNumber { return L10n.s(v.bool ? "sì" : "no") }
        if codes.contains(k), let w = words[s] { return L10n.s(w) }
        if s.hasPrefix("[") || s.hasPrefix("{"), let j = try? JSONSerialization.jsonObject(with: Data(s.utf8)) { return plain(J(j)) }
        if k == "visible" { return s.split(separator: ",").map { L10n.s(words[String($0)] ?? String($0)) }.joined(separator: ", ") }
        if k.hasSuffix("_s"), let n = v.int, v.raw is NSNumber { return time(n) }
        if k == "distance_m" || k == "target_m", let m = v.double { return metres(m) }
        if v.raw is NSNumber, let d = v.double { return ["birth_year", "code"].contains(k) ? s : Fmt.n(d, digits: 3) + (units[k].map { " " + $0 } ?? "") }
        if s.count >= 16, s.dropFirst(10).first == "T" { return moment(s) }
        if s.count == 10, CoreStore.dayFormatter.date(from: s) != nil { return day(s) }
        return s
    }
    /// Un elenco o un oggetto in parole: i campi uno dopo l'altro, senza i segni del formato.
    private static func plain(_ j: J) -> String {
        if j.raw is [Any] { return j.array.map(plain).joined(separator: "; ") }
        if j.raw is [String: Any] { return keys(j).filter { !j[$0].isNull }.map { "\(label("", $0)) \(plain(j[$0]))" }.joined(separator: " ") }
        return j.str
    }

    // MARK: Numeri e date interi: ciò che si arrotonda qui si confermerebbe senza saperlo

    /// «4 nov», con l'anno se non è questo.
    static func day(_ s: String) -> String {
        let y = s.prefix(4); return y == CoreStore.shared.today.prefix(4) || s.count < 10 ? Fmt.date(s, .short) : "\(Fmt.date(s, .short)) \(y)"
    }
    static func moment(_ s: String) -> String { s.count >= 16 ? "\(day(s)), \(s.dropFirst(11).prefix(5))" : day(s) }
    static func time(_ s: Int) -> String { TotalText.time(s) }
    static func metres(_ m: Double) -> String {
        if CardioText.miles(CoreStore.shared), m >= 400 { return "\(Fmt.n(m / CardioText.mile, digits: 3)) mi" }
        return m < 1000 ? "\(Fmt.n(m, digits: 1)) m" : "\(Fmt.n(m / 1000, digits: 3)) km"
    }

    // MARK: Nomi

    private static let units: [String: String] = ["grams": "g", "protein": "g", "carbs": "g", "fat": "g", "fiber": "g", "sugar": "g", "salt": "g", "saturated": "g", "alcohol": "g", "portion_g": "g", "kcal": "kcal",
        "load_kg": "kg", "start_kg": "kg", "target_kg": "kg", "end_kg": "kg", "weekly_kg": "kg", "from_kg": "kg", "to_kg": "kg", "weekly_change_kg": "kg", "height_cm": "cm", "minutes": "min", "reminder_min": "min",
        "ml": "ml", "elevation_m": "m", "pool_m": "m", "fat_kg": "kg", "lean_kg": "kg", "lean_pct": "%", "muscle_kg": "kg", "water_l": "l", "water_pct": "%", "phase_deg": "°", "cell_kg": "kg", "cell_pct": "%", "bone_kg": "kg",
        "bmr_kcal": "kcal", "max_kg": "kg", "volume_kg": "kg"]
    static func label(_ table: String, _ k: String) -> String {
        if table == "exercises", k == "secondary" { return L10n.s("altri muscoli") }
        if table == "foods" || table == "food_units", k == "portion_g" { return L10n.s("porzione") }
        return names[k].map(L10n.s) ?? k.replacingOccurrences(of: "_", with: " ")
    }
    /// Nell'ordine in cui si leggono.
    private static let list: [(String, String)] = [("position", "posizione"), ("done_at", "fatto il"), ("applied_at", "usato il"), ("name", "nome"), ("title", "titolo"), ("label", "nome"), ("key", "voce"), ("value", "valore"), ("value2", "secondo valore"), ("value_text", "valore"), ("unit", "unità"), ("kind", "tipo"),
        ("date", "giorno"), ("at", "quando"), ("started_at", "inizio"), ("start_at", "inizio"), ("starts_at", "inizio"), ("ended_at", "fine"), ("end_at", "fine"), ("date_from", "dal"), ("start_date", "dal"), ("ended_on", "chiuso il"),
        ("valid_from", "vale dal"), ("valid_to", "vale fino al"), ("due", "entro"), ("time", "ora"), ("weekday", "giorno della settimana"), ("weekdays", "giorni della settimana"), ("meal", "pasto"),
        ("food_id", "alimento"), ("exercise_id", "esercizio"), ("item_id", "voce della dispensa"), ("recipe_id", "ricetta"), ("program_id", "scheda"), ("day_id", "giorno della scheda"), ("program_day_id", "giorno della scheda"),
        ("workout_id", "seduta"), ("gym_id", "palestra"), ("run_plan_id", "corsa del piano"), ("appointment_id", "visita"), ("document_id", "documento"), ("batch_id", "preparazione"), ("from_exercise_id", "da"), ("to_exercise_id", "a"),
        ("reflection_id", "riflessione"), ("entry_id", "pagina"), ("sport", "sport"), ("distance_m", "distanza"), ("duration_s", "durata"), ("minutes", "minuti"), ("avg_bpm", "battito medio"), ("level", "livello"), ("effort", "sforzo"),
        ("feel", "com'è andata"), ("elevation_m", "dislivello"), ("pool_m", "vasca"), ("stroke_rate", "colpi al minuto"), ("splits", "parziali"), ("route", "percorso"), ("paused_s", "in pausa"), ("paused_at", "in pausa dalle"), ("week", "settimana"),
        ("set_index", "serie"), ("set_type", "tipo di serie"), ("sets", "serie"), ("reps", "ripetizioni"), ("reps_min", "ripetizioni minime"), ("reps_max", "ripetizioni massime"), ("target_reps", "ripetizioni previste"), ("load_kg", "carico"),
        ("rir", "RIR"), ("target_rir", "RIR previsto"), ("rest_s", "pausa"), ("work_s", "lavoro"), ("rounds", "giri"), ("mode", "modo"), ("config", "impostazioni"), ("per_side", "per lato"), ("superset", "superserie"), ("custom", "valori propri"),
        ("weeks", "settimane"), ("set_list", "serie una per una"), ("slot", "posto"), ("goal", "obiettivo"), ("days_per_week", "giorni a settimana"), ("cycles", "settimane"), ("rep_scheme", "ripetizioni nelle settimane"), ("deload", "scarico"),
        ("deload_at", "quando lo scarico"), ("rir_weeks", "RIR nelle settimane"), ("rir_sets", "RIR nelle serie"), ("active", "attiva"), ("in_library", "in libreria"), ("color", "colore"), ("icon", "icona"),
        ("short", "nome breve"), ("muscle", "muscolo"), ("secondary", "secondario"), ("equipment", "attrezzi"), ("unilateral", "un lato per volta"), ("instructions", "istruzioni"), ("code", "codice"), ("synonyms", "altri nomi"), ("items", "contiene"),
        ("grams", "quantità"), ("qty", "quantità"), ("quantity", "quantità"), ("delta", "differenza"), ("count", "quanti"), ("ml", "acqua"), ("kcal", "energia"), ("protein", "proteine"), ("carbs", "carboidrati"), ("fat", "grassi"), ("saturated", "saturi"), ("sugar", "zuccheri"),
        ("fiber", "fibre"), ("salt", "sale"), ("alcohol", "alcol"), ("brand", "marca"), ("barcode", "codice a barre"), ("portion_g", "porzione"), ("portion_name", "nome della porzione"), ("portions", "porzioni"), ("servings", "porzioni"),
        ("favorite", "fra i preferiti"), ("estimated", "valori stimati"), ("planned", "previsto"), ("status", "stato"), ("visible", "in vista"), ("enabled", "acceso"), ("share_diary", "diario condiviso"), ("place", "luogo"), ("expires", "scade il"),
        ("bucket", "dove"), ("prepared_on", "preparato il"), ("storage_since", "conservato dal"), ("discarded_at", "buttato il"), ("for_date", "per il"), ("closed_at", "chiuso il"), ("reason", "motivo"), ("ref", "riferimento"), ("available", "disponibile"),
        ("start_kg", "partenza"), ("target_kg", "traguardo"), ("end_kg", "arrivo"), ("weekly_kg", "ogni settimana"), ("weekly_change_kg", "ogni settimana"), ("from_kg", "da"), ("to_kg", "a"), ("height_cm", "altezza"), ("birth_year", "anno di nascita"),
        ("sex", "sesso"), ("activity", "attività"), ("target_m", "distanza"), ("target_s", "durata"), ("professional", "con"), ("facility", "struttura"), ("lab", "laboratorio"), ("printed", "nome sul documento"), ("sign", "segno"),
        ("reminder_min", "promemoria"), ("remind_days", "giorni di promemoria"), ("lead_days", "giorni prima"), ("repeat_months", "si ripete ogni mesi"), ("precision", "precisione della data"), ("cancel_reason", "motivo dell'annullamento"),
        ("done", "fatto"), ("completed", "finita"), ("accepted", "accettata"), ("confirmed", "confermato"), ("corrected", "corretto"), ("mood", "umore"), ("energy", "energia"), ("stress", "stress"), ("sleep", "sonno"), ("mental_load", "pensieri per la testa"),
        ("prompt", "domanda"), ("text", "testo"), ("body", "testo"), ("tidied", "testo riordinato"), ("tags", "etichette"), ("area", "area"), ("sorted", "riordino"), ("refs", "collegamenti"), ("author", "autore"), ("source", "fonte"),
        ("file_path", "file"), ("file_type", "tipo di file"), ("path", "file"), ("phone", "telefono"), ("role", "ruolo"), ("goals", "obiettivi"), ("non_negotiables", "punti fermi"), ("context", "contesto"), ("structured", "dettagli"),
        ("scope", "dove vale"), ("recurrence", "ripetizione"), ("exceptions", "eccezioni"), ("priority", "priorità"), ("confidence", "sicurezza"), ("review_by", "da rivedere entro"), ("source_ref", "riferimento della fonte"),
        ("dose", "dose"), ("taken", "quando si prende"), ("other_days", "giorni diversi"), ("starts", "dal"), ("ends", "al"), ("prescriber", "prescritto da"), ("remind", "promemoria"), ("remind_times", "orari del promemoria"),
        ("remind_name", "nome nella notifica"), ("remind_on", "dove suona"), ("method", "metodo"), ("weight_id", "peso"), ("fat_id", "grasso corporeo"), ("fat_kg", "massa grassa"), ("lean_kg", "massa magra"), ("lean_pct", "massa magra in %"),
        ("muscle_kg", "massa muscolare"), ("water_l", "acqua corporea"), ("water_pct", "acqua corporea in %"), ("phase_deg", "angolo di fase"), ("cell_kg", "massa cellulare"), ("cell_pct", "massa cellulare in %"), ("bone_kg", "massa ossea"),
        ("bmr_kcal", "metabolismo basale"), ("max_kg", "carico più alto"), ("volume_kg", "volume"), ("seconds", "secondi"), ("micros", "altri valori"), ("note", "nota")]
    private static let names = Dictionary(list, uniquingKeysWith: { a, _ in a })
    private static let order = Dictionary(list.enumerated().map { ($1.0, $0) }, uniquingKeysWith: { a, _ in a })
    /// Le parole con cui il nucleo segna uno stato o un tipo.
    private static let codes: Set<String> = ["kind", "status", "set_type", "source", "area", "place", "bucket", "sorted", "sex", "structured"]
    private static let words: [String: String] = ["eaten": "mangiato", "planned": "previsto", "scheduled": "in programma", "done": "fatto", "cancelled": "annullato", "active": "in corso", "manual": "scritto a mano", "warmup": "riscaldamento", "normal": "normale", "working": "di lavoro",
        "drop": "a scalare", "failure": "a esaurimento", "strength": "forza", "run": "corsa", "cardio": "cardio", "training": "Allenamento", "nutrition": "Nutrizione", "health": "Salute", "mind": "Diario", "rest": "riposo", "kcal": "calorie", "macros": "macro", "protein": "proteine",
        "carbs": "carboidrati", "fat": "grassi", "weight": "peso", "bars": "barre", "fridge": "frigo", "freezer": "congelatore", "pantry": "dispensa", "available": "disponibile", "reserved": "messo da parte", "open": "da riordinare", "male": "uomo", "female": "donna",
        "habit": "abitudine", "preference": "preferenza", "constraint": "vincolo", "event": "evento", "routine": "routine", "note": "nota", "proposed": "proposta", "confirmed": "confermata", "true": "sì", "false": "no"]
    /// Le tabelle che non hanno parole proprie.
    static let tables: [String: String] = ["steps": "Passi", "settings": "Preferenza", "nutri_prefs": "Preferenza di Nutrizione", "profile": "Dati per il fabbisogno", "athlete_profile": "Il tuo profilo", "run_plan": "Corsa del piano", "load_changes": "Cambio di carico",
        "reminders": "Promemoria", "area_docs": "Documento", "lab_results": "Esame", "context_notes": "Nota di contesto", "context_health_notes": "Nota di contesto di Salute", "gym_equipment": "Attrezzo", "pantry_batches": "Preparazione",
        "pantry_batch_items": "Ingrediente della preparazione", "pantry_batch_moves": "Movimento della preparazione", "pantry_reservations": "Messo da parte", "pantry_skips": "Avviso della dispensa saltato", "mind_plan": "Il tuo piano", "mind_contacts": "Contatto", "mind_reflections": "Riflessione",
        "mind_reflection_refs": "Pagina collegata a una riflessione", "today_modules": "Riquadro di Oggi", "today_checklist": "Cosa da fare oggi", "substitute_feedback": "Risposta su un esercizio sostituito", "progress_photos": "Foto", "rest_done": "Riposo fatto"]
}
#endif
