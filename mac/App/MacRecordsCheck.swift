#if os(macOS)
#if DEBUG
import SwiftUI
import AppKit

/// Le cinque funzioni dei registri e i loro promemoria: `--desk-registri`. Dati inventati.
extension MacDeskCheck {
    static func records() async {
        alerts()
        let b = DeskBoards.shared
        func ago(_ n: Int) -> String { MacFmt.shift(core.today, days: -n) }

        // MARK: Senza dati non compare niente di nuovo
        nav.show(.healthOverview); await tall(1700); await wait(1.4)
        check("Salute senza voci: nessun riquadro nuovo", HealthRecords.now(core).isEmpty && box("Farmaci e integratori") == nil)
        nav.show(.trainHistory); await wait(1.2); check("Storico senza totali: nessuna riga in più", !has("Totali importati"))
        nav.show(.nutTotals); await wait(1); snap("registri-nutrizione-vuota"); check("Totali di Nutrizione: si può aggiungere anche senza dati", has("Aggiungi un totale"))
        nav.show(.trainTotals); await wait(1); snap("registri-allenamento-vuota"); check("Totali di Allenamento: si può aggiungere anche senza dati", has("Aggiungi un totale"))

        // MARK: Il primo farmaco dal modulo
        nav.show(.healthOverview); await wait(1); HealthSpot.shared.adding = .medicine(0); await wait(1.4)
        snap("registri-farmaco-nuovo"); check("«Un farmaco» apre il modulo", has("Nuovo farmaco o integratore"))
        await write(0, "Vitamina di prova"); await write(1, "una e mezza"); await wait(0.4)
        check("il modulo resta aperto scrivendo", has("Nuovo farmaco o integratore"))
        await press("Salva"); await wait(1.2)
        let first = core.get("health.medicines.list", ["today": core.today]).array
        check("il farmaco è nell'archivio, con le parole della persona", first.count == 1 && first[0]["name"].str == "Vitamina di prova" && first[0]["dose"].str == "una e mezza" && !first[0]["remind"].bool)
        check("adesso il riquadro c'è", HealthRecords.now(core).map(\.id) == ["prendere", "farmaci"])   // Con il primo farmaco arriva anche «Da prendere oggi»

        // MARK: Dati
        core.perform("health.medicines.save", ["today": core.today, "kind": "medicine", "name": "Esempiol", "dose": "1", "unit": "compressa", "taken": "a colazione", "other_days": [["days": [7], "dose": "mezza compressa"]], "starts": ago(40), "prescriber": "dott. Esempio", "status": "current",
                                               "remind": true, "remind_times": ["08:00", "23:30"], "remind_on": "mac"])
        core.perform("health.medicines.save", ["today": core.today, "kind": "medicine", "name": "Provacillina", "dose": "2", "unit": "capsule", "starts": ago(90), "ends": ago(83), "status": "ended"])
        core.perform("health.medicines.save", ["today": core.today, "kind": "medicine", "name": "Mai preso", "status": "never"])
        for (k, t, d) in [("allergy", "Polline inventato", ""), ("intolerance", "Lattosio (esempio)", "2015"), ("surgery", "Intervento di prova al ginocchio", "2019-03"), ("family", "Voce inventata sui nonni", ""), ("donation", "Donazione di prova", ago(120))] { core.perform("health.about.save", ["kind": k, "text": t, "date": d]) }
        for (n, m, w) in [(200, "Bilancia di prova", 72.4), (120, "Bilancia di prova", 71.8), (30, "Bilancia di prova", 71.1), (60, "Apparecchio B", 70.2), (10, "Apparecchio B", 70.0)] {
            core.perform("health.composition.save", ["date": ago(n), "method": m, "weight_kg": w, "fat_pct": 20.5 - Double(200 - n) / 100, "muscle_kg": 33.2, "water_l": 41.0, "phase_deg": 6.4, "bmr_kcal": 1620])
        }
        await wait(1.2)

        // MARK: I riquadri di Salute
        check("quattro riquadri nuovi", HealthRecords.now(core).count == 4)   // tre dei registri e «Da prendere oggi»
        let page = CraftArea.health.rawValue, all = HealthRecords.page(core)
        for (size, pick) in [("partenza", 0), ("piccolo", 1), ("grande", 2)] {
            if pick > 0 { b.change(page, all) { l in for x in all { l.resize(x, pick == 2 ? x.spans[x.spans.count - 1] : x.spans[0]) } } }
            await tall(2600); await wait(1.4); snap("registri-salute-\(size)")
            for w in HealthRecords.widgets { let n = L10n.s(HealthRecords.names[w.id] ?? ""), r = box(n), h = DeskHeights.last["\(page)/\(w.id)"]; check("\(size), \(n): c'è e niente è tagliato", r != nil && h != nil && (r?.height ?? 0) - (h ?? 0) > -1.5) }
        }
        b.reset(page, all); b.done(); await tall(1700); await wait(1)
        check("il mai iniziato e il concluso non stanno fra quelli in corso", !has("Provacillina") && !has("Mai preso"))
        HealthSpot.shared.adding = .all(.medicines); await wait(1.4); snap("registri-farmaci-elenco")
        check("elenco: in corso e conclusi", has("In corso") && has("Conclusi") && has("Provacillina") && has("Mai iniziato"))
        check("elenco: domenica diversa e chi l'ha prescritto", has(MedicineText.day(7)) && has("dott. Esempio"))
        check("elenco: nessun giudizio", !["aderenza", "saltat", "dimenticat", "sovradosaggio"].contains { has($0) })
        if let id = core.get("health.medicines.list", ["today": core.today]).array.first(where: { $0["name"].str == "Esempiol" })?["id"].int {
            HealthSpot.shared.adding = .medicine(id); await wait(1.4); await tall(2200); await wait(0.6); snap("registri-farmaco-promemoria")
            check("promemoria: il testo di partenza non dice il nome", has("La notifica dirà solo l’ora"))
            check("promemoria: dice quando arriva se cade nel silenzio", has("23:30"))
            HealthSpot.shared.adding = .all(.about); await wait(1.4); await tall(1700)
        }
        snap("registri-su-di-te"); check("Su di te: gruppi e date anche solo con l'anno o il mese", has("Allergie") && has("2015") && has("2019"))
        // Accanto a «Familiarità», e solo lì: niente nomi di altre persone.
        let names = L10n.s("Scrivi solo ciò che serve a te, senza nomi di altre persone.")
        let about = core.get("health.about.list").array, one = { (k: String) in about.first { $0["kind"].str == k }?["id"].int ?? 0 }
        HealthSpot.shared.adding = .about(one("family")); await wait(1.4); snap("registri-familiarita"); check("Su di te: accanto a «Familiarità» si chiede di non scrivere nomi", one("family") != 0 && has(names)); await type("\u{1b}", 53); await wait(0.6)
        HealthSpot.shared.adding = .about(one("allergy")); await wait(1.4); check("Su di te: per le altre voci no", one("allergy") != 0 && has("Che cosa") && !has(names)); await type("\u{1b}", 53); await wait(0.6)
        HealthSpot.shared.adding = .all(.composition); await wait(1.4); snap("registri-composizione-elenco")
        await press("Grafici"); await wait(1.4); await tall(3000); await wait(0.8); snap("registri-composizione-grafici")
        check("composizione: ogni metodo ha la sua linea", has("Bilancia di prova") && has("Apparecchio B"))
        HealthSpot.shared.adding = .reading(0); await tall(1700); await wait(1.4); snap("registri-composizione-modulo"); await type("\u{1b}", 53); await wait(0.6)
        check("peso e grasso stanno anche fra le misure, una volta sola", core.get("training.body.list", ["kind": "body_fat"]).array.filter { $0["date"].str == ago(10) }.count == 1)
        nav.show(.trainMeasures); await tall(1500); await wait(1.2); snap("registri-misure"); check("Allenamento, misure: c'è la composizione", has("Composizione corporea"))

        // MARK: Nutrizione
        let free = (20..<60).map(ago).first { core.get("nutrition.diary.day", ["date": $0])["logged_meals"].int == 0 } ?? ago(59)
        core.perform("nutrition.totals.save_many", ["source": "Diario di prova", "items": [["date": free, "kcal": 1850, "protein": 92, "micros": ["Fibre (g)": 24]], ["date": core.today, "kcal": 1900, "protein": 90, "carbs": 210, "fat": 60]]])
        let day = core.get("nutrition.diary.day", ["date": free]), now = core.get("nutrition.diary.day", ["date": core.today])
        check("giorno senza pasti: vale il totale", day["imported"]["counts"].bool && DayTotals.of(day)["kcal"].double == 1850)
        check("giorno con i pasti: valgono i pasti", !now["imported"]["counts"].bool && DayTotals.of(now)["kcal"].double == now["totals"]["kcal"].double)
        nav.show(.nutHome); await tall(1700); await wait(1.4); snap("registri-giorno-con-pasti"); check("Nutrizione di oggi: il totale si vede", has("Totale importato") && has("Ci sono i pasti: valgono quelli"))
        nav.dayOffset = MacFmt.daysBetween(core.today, free); await wait(1.4); snap("registri-giorno-totale"); check("giorno importato: calorie e proteine del totale", has("1.850") && has("92"))
        nav.dayOffset = 0; nav.show(.nutTotals); await wait(1.2); snap("registri-nutrizione"); check("elenco dei totali", has("Diario di prova") && has("Fibre (g)"))
        await press("Aggiungi un totale"); await wait(1); snap("registri-nutrizione-modulo"); await type("\u{1b}", 53); await wait(0.6)

        // MARK: Allenamento
        let mine = core.get("training.exercises.mine").array.first { ExerciseMeasure.loaded($0) } ?? J(nil), id = mine["id"].int ?? 0, before = mine["points"].array.count
        core.perform("training.totals.save_many", ["source": "App di prova", "items": [["date": ago(300), "name": "Bench X", "sets": 4, "reps": 32, "max_kg": 55, "volume_kg": 1600], ["date": ago(290), "name": "Bench X", "sets": 4, "reps": 30, "max_kg": 57.5, "volume_kg": 1650, "seconds": 900], ["date": ago(290), "name": "Plank X", "seconds": 180]]])
        check("senza conferma nessun nome si collega", core.get("training.exercises.mine").array.first { $0["id"].int == id }?["points"].array.count == before)
        nav.show(.trainTotals); await wait(1.2); snap("registri-allenamento"); check("totali per giorno, con i nomi della fonte", has("Bench X") && has("Plank X") && has("App di prova"))
        await press("Per esercizio"); await wait(1); snap("registri-allenamento-nomi"); check("nomi: non collegati finché non si dice", has("Non collegato"))
        await press("Collega, Bench X"); await wait(1); snap("registri-allenamento-collega"); await type("\u{1b}", 53); await wait(0.5)
        core.perform("training.totals.link", ["source": "App di prova", "name": "Bench X", "exercise_id": id]); await wait(1)
        let linked = core.get("training.exercises.mine").array.first { $0["id"].int == id } ?? J(nil)
        check("collegato: due punti in più, senza serie né massimale inventati", linked["points"].array.count == before + 2 && linked["points"].array.filter { $0["imported"].bool }.allSatisfy { $0["e1rm"].isNull && $0["reps"].isNull })
        nav.exercise = id; nav.show(.trainExercises); nav.exercise = id; await tall(2200); await wait(1.4); snap("registri-esercizio"); check("nel grafico dell'esercizio: totali importati e carico dichiarato", has("Totale importato") && has("Carico più alto importato"))
        nav.show(.trainHistory); await tall(1400); await wait(1.4); snap("registri-storico"); check("Storico: «Totali importati»", has("Totali importati"))
        TrainKept.shared.session = -1; await wait(1); snap("registri-storico-giorno"); check("Storico: il giorno importato si apre", has("App di prova"))
        TrainKept.shared.session = nil

        // MARK: Annulla
        if let x = core.get("health.about.list").array.first(where: { $0["kind"].str == "allergy" }) {
            UndoCenter.shared.remove(core, "health.about.delete", ["id": x["id"].int ?? 0], name: "prova"); await wait(0.6)
            check("eliminata", !core.get("health.about.list").array.contains { $0["text"].str == x["text"].str })
            await press("Annulla"); await wait(1); check("«Annulla» la riporta", core.get("health.about.list").array.contains { $0["text"].str == x["text"].str })
        }
        UndoCenter.shared.remove(core, "nutrition.totals.delete", ["date": free, "source": "Diario di prova"], name: "prova"); await wait(0.6); await press("Annulla"); await wait(1)
        check("«Annulla» riporta il totale di un giorno", core.get("nutrition.diary.day", ["date": free])["imported"]["kcal"].double == 1850)
    }

    /// Gli avvisi dei farmaci: logica pura, nessuna notifica vera.
    private static func alerts() {
        let cal = Calendar.current, now = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 10)) ?? Date()   // lunedì
        func med(_ id: Int, _ times: [String], _ days: [Int] = [], name: String? = nil, starts: String = "", ends: String = "") -> J { J(["id": id, "name": name.map { $0 as Any } ?? NSNull(), "times": times, "days": days, "starts": starts, "ends": ends]) }
        func plan(_ l: [J], room: Int = MedicineAlert.most) -> [MedicineAlert] { MedicineAlert.plan(l, now: now, from: "22:00", to: "08:00", room: room) }
        let a = plan([med(1, ["09:00", "20:00"])])
        check("avvisi: ogni giorno, due orari, si ripetono", a.count == 2 && a.allSatisfy { $0.repeats && $0.when.weekday == nil })
        check("avvisi: senza nome il testo è generico", a.allSatisfy { $0.body == L10n.s("Apri WellCraft per vederlo.") } && a.map(\.title) == [MedicineAlert.title(["09:00"]), MedicineAlert.title(["20:00"])])
        check("avvisi: con il nome acceso c'è solo il nome", plan([med(1, ["09:00"], name: "Esempiol")]).map(\.body) == ["Esempiol"])
        check("avvisi: domenica è domenica", plan([med(1, ["09:00"], [7])]).map(\.when.weekday) == [1])
        let q = plan([med(1, ["23:30"], [7])])
        check("avvisi: nel silenzio arriva alla fine, il giorno dopo", q.count == 1 && q[0].when.hour == 8 && q[0].when.weekday == 2)
        check("avvisi: due orari nello stesso silenzio, un avviso", plan([med(1, ["22:30", "23:30"])]).count == 1)
        let e = plan([med(1, ["09:00", "12:00"], ends: "2026-12-09")])
        check("avvisi: con una fine si ferma da solo", e.count == 5 && e.allSatisfy { !$0.repeats } && e.last?.when.day == 9 && e.first?.when.hour == 12)
        check("avvisi: finito ieri, niente", plan([med(1, ["09:00"], ends: "2026-12-06")]).isEmpty)
        check("avvisi: prima dell'inizio, niente", plan([med(1, ["09:00"], starts: "2026-12-20")]).first?.when.day == 20)
        let m = plan([med(1, ["09:00", "12:00", "18:00"], ends: "2027-03-01")])
        check("avvisi: non ci stanno tutti, l'ultimo lo dice", m.count == MedicineAlert.most && m.last?.body == L10n.s("Apri WellCraft per continuare a riceverli.") && m.last?.title == L10n.s("Alcuni promemoria stanno per fermarsi"))
        let many = plan((1...8).map { med($0, ["09:00"], [1, 2, 3, 4, 5, 6]) })
        check("avvisi: troppi che si ripetono, nessuno sparisce in silenzio", many.count == MedicineAlert.most && many.last?.id == "med.more" && Set(many.dropLast().map { $0.id.split(separator: ".")[1] }).count == 8)
        check("avvisi: nessun doppione", Set(many.map(\.id)).count == many.count && Set(m.map(\.id)).count == m.count)
    }
}
#endif
#endif
