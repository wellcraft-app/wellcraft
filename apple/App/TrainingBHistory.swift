import SwiftUI
import UniformTypeIdentifiers

// Allenamento B: storico e calendario, dettaglio di una seduta passata, muscoli.

private let dangerLight = Color(hex: 0xB3261E), dangerDark = Color(hex: 0xFFB4AB)

extension LibNum {
    /// 5 → «5,00»
    static func fixed(_ v: Double, _ digits: Int) -> String {
        let f = NumberFormatter(); f.locale = L10n.locale; f.numberStyle = .decimal
        f.minimumFractionDigits = digits; f.maximumFractionDigits = digits
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }
}

private func sessionLetter(_ name: String) -> String { String(L10n.s(name).prefix(1)).uppercased() }

/// Valore a destra di una seduta: volume per la forza, distanza per la corsa.
@MainActor private func sessionValue(_ w: J) -> String? {
    if let d = w["distance_m"].double, d > 0 { return CardioText.mine(d, w["sport"].string ?? "run") }
    let v = w["volume_kg"].double ?? 0
    return v > 0 ? Fmt.n(v, digits: 0) + " kg" : nil
}
private func sessionSub(_ w: J) -> String {
    let clock = (w["distance_m"].double ?? 0) > 0
    return "\(Fmt.date(w["started_at"].str, .weekday)) · \(Fmt.duration(w["duration_s"].int, clock: clock))"
}

// MARK: - 12. Storico e calendario

struct LibHistory: View {
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var filter = TrainingDemoPrep.has("--runs") ? 2 : 0
    @State private var monthOffset = 0
    @State private var picking: [J] = []
    @State private var exporting = false
    @State private var showExport = false
    @State private var exportDoc = LibTextDocument(text: "")
    @State private var exportFile = "storico-allenamenti"
    @State private var exportType: UTType = .commaSeparatedText
    @State private var error: String?

    private static var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian); c.firstWeekday = 2; c.locale = L10n.locale; return c
    }()
    private func iso(_ d: Date) -> String { CoreStore.dayFormatter.string(from: d) }

    /// Con il filtro «Cardio»: quante attività, quanta strada, quanto tempo. Niente passo: mescolerebbe sport diversi.
    private static func runStats(_ runs: [J]) -> [(String, String)] {
        let m = runs.reduce(0) { $0 + ($1["distance_m"].double ?? 0) }, secs = runs.reduce(0) { $0 + ($1["duration_s"].int ?? 0) }
        return [("Attività", "\(runs.count)"), ("Distanza", m > 0 ? CardioText.mine(m) : "—"), ("Tempo", secs > 0 ? Fmt.duration(secs) : "—")]
    }

    private struct Cell: Identifiable { let id: Int; let date: String; let n: String; let out: Bool; let today: Bool }

    private func open(_ w: J) {
        LibBridge.shared.workoutId = w["id"].int
        router.open("dettaglio")
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let cal = Self.calendar
        let today = CoreStore.dayFormatter.date(from: core.today) ?? Date()
        let first = cal.date(from: cal.dateComponents([.year, .month], from: cal.date(byAdding: .month, value: monthOffset, to: today) ?? today)) ?? today
        let daysInMonth = cal.range(of: .day, in: .month, for: first)?.count ?? 30
        let lead = (cal.component(.weekday, from: first) + 5) % 7
        let total = Int((Double(lead + daysInMonth) / 7).rounded(.up)) * 7
        let cells: [Cell] = (0..<total).compactMap { k in
            guard let d = cal.date(byAdding: .day, value: k - lead, to: first) else { return nil }
            return Cell(id: k, date: iso(d), n: String(cal.component(.day, from: d)), out: cal.component(.month, from: d) != cal.component(.month, from: first), today: iso(d) == core.today)
        }
        let kind = [nil, "strength", "cardio"][filter]
        let all = core.get("training.history.list", kind.map { ["kind": $0] } ?? [:]).array
        let byDay = Dictionary(grouping: all, by: { String($0["started_at"].str.prefix(10)) })
        let monthTitle = Fmt.date(iso(first), .medium).split(separator: " ").dropFirst().joined() + " " + String(cal.component(.year, from: first))
        let inMonth = all.filter { $0["started_at"].str.hasPrefix(String(iso(first).prefix(7))) }
        let week = core.get("training.history.week", ["date": core.today])
        let weekFrom = week["from"].str, weekTo = week["to"].str
        let isNow = monthOffset == 0
        let inWeek = isNow ? all.filter { let d = String($0["started_at"].str.prefix(10)); return d >= weekFrom && d <= weekTo } : inMonth
        let earlier = isNow ? inMonth.filter { String($0["started_at"].str.prefix(10)) < weekFrom } : []
        let strength = inWeek.filter { $0["kind"].str == "strength" }
        let legend = Self.legend(cells.map(\.date), byDay)

        LibPage(title: "Storico", trailingIcon: all.isEmpty ? nil : "share", trailingLabel: "Esporta lo storico", trailingAction: { exporting = true }) {
            if all.isEmpty && filter == 0 {
                LibMessage(icon: "calendar", title: "Nessuna seduta ancora", text: "Le sedute concluse compaiono qui, nel calendario e nell’elenco, con volume e durata.").padding(.top, 4)
            } else {
                LibCard {
                    LibSeg(items: ["Tutto", "Pesistica", "Cardio"], sel: $filter)
                    HStack(spacing: 0) {
                        Button { monthOffset -= 1 } label: { CraftIcon(name: "left", size: 18).frame(width: 44, height: 44).contentShape(Rectangle()) }
                            .buttonStyle(TAPressStyle()).accessibilityLabel("Mese precedente")
                        Text(L10n.s(monthTitle.capitalizedFirst)).taFont(15, .semibold).frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
                        Button { monthOffset += 1 } label: { CraftIcon(name: "right", size: 18).frame(width: 44, height: 44).contentShape(Rectangle()) }
                            .buttonStyle(TAPressStyle()).accessibilityLabel("Mese successivo").disabled(monthOffset >= 0).opacity(monthOffset >= 0 ? 0.3 : 1)
                    }.padding(.top, 4)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
                        ForEach(["Lun", "Mar", "Mer", "Gio", "Ven", "Sab", "Dom"], id: \.self) {
                            Text(L10n.s($0)).taFont(13).foregroundStyle(t.sub).frame(height: 24)
                        }
                        ForEach(cells) { c in
                            let ws = byDay[c.date] ?? []
                            let did = !ws.isEmpty
                            Button {
                                if ws.count == 1 { open(ws[0]) } else if ws.count > 1 { picking = ws }
                            } label: {
                                VStack(spacing: 0) {
                                    Text(L10n.s(c.out && !did ? "" : c.n)).taFont(15, did ? .semibold : .regular).foregroundStyle(c.out && !did ? t.sub : t.ink)
                                    if did { Text(sessionLetter(ws[0]["name"].str) + (ws.count > 1 ? "+" : "")).taFont(13).foregroundStyle(t.libTrain) }
                                }
                                .frame(maxWidth: .infinity).frame(height: 44)
                                .background { if did { LibMix(shape: RoundedRectangle(cornerRadius: 13), color: t.libTrain, pct: 0.14, t: t) } }
                                .overlay { if c.today { RoundedRectangle(cornerRadius: 13).strokeBorder(t.ink, lineWidth: 2) } }
                                .contentShape(Rectangle())
                            }.buttonStyle(TAPressStyle()).allowsHitTesting(did)
                                .accessibilityLabel(L10n.s(did ? "\(Fmt.date(c.date, .full)): " + ws.map { L10n.s($0["name"].str) }.joined(separator: ", ") : Fmt.date(c.date, .full)))
                        }
                    }.padding(.top, 4)
                    if !legend.isEmpty { Text(L10n.s(legend.joined(separator: " · "))).taFont(13).foregroundStyle(t.sub).padding(.top, 6) }
                }.padding(.top, 4)
                if inWeek.isEmpty && earlier.isEmpty {
                    LibMessage(icon: "calendar", title: isNow ? L10n.s("Nessuna seduta questa settimana") : L10n.s("Nessuna seduta in questo mese"),
                               text: filter == 0 ? "" : L10n.s("Prova con «Tutto» per vedere ogni tipo di seduta.")).padding(.top, 12)
                } else {
                    LibTitle(text: isNow ? L10n.s("Questa settimana") : monthTitle.capitalizedFirst).padding(.top, 18)
                    LibStats(items: filter == 2 ? Self.runStats(inWeek) : [("Sedute di forza", "\(strength.count)"),
                                     ("Durata", Fmt.duration(strength.reduce(0) { $0 + ($1["duration_s"].int ?? 0) })),
                                     ("Volume", Fmt.n(strength.reduce(0) { $0 + ($1["volume_kg"].double ?? 0) }, digits: 0) + " kg")]).padding(.top, 8)
                    if !inWeek.isEmpty { LibCard(pad: libTight) { LibRows(items: rows(inWeek)) }.padding(.top, 12) }
                    if !earlier.isEmpty {
                        LibTitle(text: "Prima in questo mese").padding(.top, 18)
                        LibCard(pad: libTight) { LibRows(items: rows(earlier)) }.padding(.top, 6)
                    }
                }
            }
        }
        .confirmationDialog("Quale seduta?", isPresented: Binding(get: { !picking.isEmpty }, set: { if !$0 { picking = [] } }), titleVisibility: .visible) {
            ForEach(picking) { w in Button(L10n.s(w["name"].str + " · " + Fmt.time(w["started_at"].str))) { open(w) } }
            Button("Annulla", role: .cancel) {}
        }
        .confirmationDialog("Esporta lo storico", isPresented: $exporting, titleVisibility: .visible) {
            Button("CSV (Excel)") { export("csv") }
            Button("JSON") { export("json") }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Tutte le sedute concluse, serie per serie.") }
        .fileExporter(isPresented: $showExport, document: exportDoc, contentType: exportType, defaultFilename: exportFile) { r in
            if case .failure(let e) = r { error = String(localized: "Non sono riuscito a salvare il file: \(e.localizedDescription)") }
        }
        .alert("Non è riuscito", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("OK") {} } message: { Text(L10n.s(error ?? "")) }
    }

    /// «S Spinta · T Tirata …» in ordine di data, senza ripetizioni.
    private static func legend(_ dates: [String], _ byDay: [String: [J]]) -> [String] {
        var out: [String] = []
        for d in dates {
            guard let w = byDay[d]?.first else { continue }
            let entry = "\(sessionLetter(w["name"].str)) \(L10n.s(w["name"].str).split(separator: " ").first.map(String.init) ?? "")"
            if !out.contains(entry) { out.append(entry) }
        }
        return out
    }

    private func rows(_ list: [J]) -> [LibRowItem] {
        list.map { w in
            LibRowItem(id: w["id"].str, lead: AnyView(LibSig(text: sessionLetter(w["name"].str))), title: w["name"].str,
                       sub: sessionSub(w), value: sessionValue(w), chev: true, action: { open(w) },
                       delete: .init { UndoCenter.shared.remove(core, "training.workout.delete", ["id": w["id"].int ?? 0], name: L10n.s(w["name"].str)) })
        }
    }

    private func export(_ format: String) {
        do {
            let r = try core.call("training.export.history", ["format": format])
            exportType = format == "json" ? .json : .commaSeparatedText
            exportDoc = LibTextDocument(text: r["text"].str, type: exportType)
            exportFile = r["filename"].str.replacingOccurrences(of: ".\(format)", with: "")
            showExport = true
        } catch let e as CoreFailure { error = e.message } catch {}
    }
}

// MARK: - Dettaglio di una seduta passata

struct LibWorkoutDetail: View {
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var bridge = LibBridge.shared
    @State private var editing: J?
    @State private var deleting = false
    @State private var correcting = false

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let w = bridge.workoutId.map { core.get("training.workout.get", ["id": $0]) } ?? J(nil)
        if w.isNull {
            LibPage(title: "Seduta") { LibMessage(icon: "alert", title: "Seduta non trovata", text: L10n.s("Potrebbe essere stata eliminata."), action: "Indietro", run: { router.back() }, isError: true).padding(.top, 4) }
        } else {
            let isRun = ["run", "cardio"].contains(w["kind"].str) || (w["distance_m"].double ?? 0) > 0
            let sport = w["kind"].str == "cardio" ? w["sport"].str : "run", meters = w["distance_m"].double ?? 0, miles = CardioText.miles(core)
            let run = isRun ? core.get("training.run.summary", ["id": w["id"].int ?? 0]) : J(nil)
            let pace = CardioText.pace(sport, seconds: w["duration_s"].double ?? 0, meters: meters, miles: miles)
            let segments = runSegments(run["segments"].array.flatMap { $0.array + [J(nil)] })
            LibPage(title: w["name"].str) {
                LibCard {
                    Text(L10n.s(Fmt.date(w["started_at"].str, .full))).taFont(15).foregroundStyle(t.sub).padding(.top, 2)
                    LibStats(items: isRun
                             ? (meters > 0 ? [("Distanza", CardioText.distance(meters, sport, miles: miles))] : [])
                                + [("Durata", Fmt.duration(w["duration_s"].int, clock: true))] + (pace.map { [("Passo", $0)] } ?? [])
                             // Un timer o una sequenza non hanno serie né chili.
                             : (w["sets_done"].int ?? 0) == 0 ? [("Durata", Fmt.duration(w["duration_s"].int))]
                             : [("Serie", "\(w["sets_done"].int ?? 0)"), ("Durata", Fmt.duration(w["duration_s"].int)), ("Volume", Fmt.n(w["volume_kg"].double, digits: 0) + " kg")]).padding(.top, 10)
                }.padding(.top, 4)
                if !segments.isEmpty { RunRouteView(segments: segments).padding(.top, 12) }
                ForEach(w["exercises"].array, id: \.id) { e in
                    LibCard(pad: libTight) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(L10n.s(e["name"].str)).taFont(16, .semibold).tracking(-0.512).padding(.top, 12)
                            LibRows(items: e["sets"].array.filter { $0["done"].bool }.map { s in
                                let load = s["load_kg"].double
                                return LibRowItem(id: s["id"].str, lead: AnyView(LibSig(text: s["set_type"].str == "warmup" ? L10n.s("R") : "\(s["set_index"].int ?? 0)")),
                                                  title: "\(load.map { LibNum.kg($0) } ?? "—") × \(s["reps"].int ?? 0)" + (s["per_side"].bool ? L10n.s(" per lato") : ""),
                                                  sub: s["rir"].int.map { "RIR \($0)" }.map { s["set_type"].str == "warmup" ? String(localized: "Riscaldamento · \($0)") : $0 } ?? (s["set_type"].str == "warmup" ? L10n.s("Riscaldamento") : nil),
                                                  chev: true, action: { editing = s })
                            })
                        }
                    }.padding(.top, 12)
                }
                if !(w["note"].isNull) && !w["note"].str.isEmpty {
                    LibCard { Text("Nota").taFont(16, .semibold).tracking(-0.512); Text(L10n.s(w["note"].str)).taFont(15).foregroundStyle(t.sub).padding(.top, 6) }.padding(.top, 12)
                }
                // Solo le attività che il modulo del cardio conosce: se no si aprirebbe vuoto.
                if isRun, !core.get("cardio.get", ["id": w["id"].int ?? 0]).isNull {
                    // Il cardio si corregge e si elimina qui; l'eliminazione si può annullare.
                    LibButton(title: "Correggi", style: .secondary, icon: "pencil") { correcting = true }.padding(.top, 16)
                    LibButton(title: "Elimina l’attività", style: .secondary, icon: "trash") {
                        if UndoCenter.shared.remove(core, "training.workout.delete", ["id": w["id"].int ?? 0], name: L10n.s(w["name"].str)) { bridge.workoutId = nil; router.back() }
                    }.padding(.top, 8)
                } else {
                    LibButton(title: "Elimina la seduta", style: .secondary, icon: "trash") { deleting = true }.padding(.top, 16)
                }
            }
            .sheet(item: $editing) { s in LibSetEditSheet(set: s).environmentObject(core) }
            .sheet(isPresented: $correcting) { CardioForm(entry: core.get("cardio.get", ["id": w["id"].int ?? 0])).environmentObject(core) }
            .confirmationDialog("Eliminare «\(L10n.s(w["name"].str))»?", isPresented: $deleting, titleVisibility: .visible) {
                Button("Elimina la seduta", role: .destructive) {
                    if UndoCenter.shared.remove(core, "training.workout.delete", ["id": w["id"].int ?? 0], name: L10n.s(w["name"].str)) { bridge.workoutId = nil; router.back() }
                }
                Button("Annulla", role: .cancel) {}
            } message: { Text("Cambiano anche il volume e i record legati a questa seduta. Per qualche secondo puoi annullare.") }
        }
    }
}

struct LibSetEditSheet: View {
    let set: J
    @EnvironmentObject private var core: CoreStore
    @Environment(\.dismiss) private var dismiss
    @State private var load = ""
    @State private var reps = 8
    @State private var rir = 2
    @State private var hasRir = true
    var body: some View {
        LibSheet(title: "Modifica la serie", onConfirm: {
            var a: [String: Any] = ["id": set["id"].int ?? 0, "reps": reps]
            if let v = LibNum.parse(load, was: set["load_kg"].double) { a["load_kg"] = v }
            a["rir"] = hasRir ? rir : NSNull()
            if core.perform("training.set.update", a) != nil { dismiss() }
        }, onCancel: { dismiss() }) {
            LibCard {
                LibField(label: "Carico (kg)", text: $load, prompt: "0", numeric: true)
                LibStep(label: "Ripetizioni", value: $reps, range: 0...100)
                Toggle("Ripetizioni in riserva", isOn: $hasRir).toggleStyle(TASwitchStyle()).taFont(15, .semibold).frame(minHeight: 52)
                if hasRir { LibStep(label: "RIR", value: $rir, range: 0...10) }
            }
        }
        .onAppear { load = LibNum.text(set["load_kg"].double); reps = set["reps"].int ?? 0; rir = set["rir"].int ?? 2; hasRir = set["rir"].int != nil }
    }
}

// MARK: - 11. Muscoli

/// Mappa del corpo: ogni parte è legata a un muscolo del catalogo; la tinta cresce con le serie.
private struct LibBodyMap: View {
    /// Muscolo → intensità 0…1.
    let level: [String: Double]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 2) {
            FigBody(levels: FigBody.levels(level.mapValues { $0 > 0 ? max(0.12, $0 * 0.95) : 0 })).frame(width: 196, height: 212)
                .accessibilityElement().accessibilityLabel("Mappa del corpo, fronte e retro: più piena la tinta, più serie. I numeri sono nell’elenco.")
            HStack(spacing: 0) {
                Text("Fronte").frame(maxWidth: .infinity); Text("Retro").frame(maxWidth: .infinity)
            }.taFont(13).foregroundStyle(t.sub).frame(width: 196)
        }.frame(maxWidth: .infinity)
    }
}

struct LibMuscles: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var period = 0

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let week = core.get("training.history.week", ["date": core.today])
        let thisWeek = core.get("training.muscles", ["from": week["from"].str, "to": week["to"].str]).array
        let days = [28, 91, 365][period]
        let todayDate = CoreStore.dayFormatter.date(from: core.today) ?? Date()
        let from = CoreStore.dayFormatter.string(from: Calendar.current.date(byAdding: .day, value: 1 - days, to: todayDate) ?? todayDate)
        let avg = core.get("training.muscles", ["from": from, "to": core.today]).array
        let names = Array(Set(thisWeek.map { $0["muscle"].str } + avg.map { $0["muscle"].str }))
        let rows: [(String, Int, Double)] = names.map { n in
            (n, thisWeek.first { $0["muscle"].str == n }?["sets"].int ?? 0, avg.first { $0["muscle"].str == n }?["per_week"].double ?? 0)
        }.sorted { $0.2 != $1.2 ? $0.2 > $1.2 : $0.0 < $1.0 }
        // Mappa e barre seguono la media del periodo scelto.
        let top = rows.map(\.2).max() ?? 0
        let level = Dictionary(uniqueKeysWithValues: rows.map { ($0.0, top > 0 ? $0.2 / top : 0) })
        LibPage(title: "Muscoli") {
            if rows.isEmpty {
                LibMessage(icon: "body", title: "Nessuna serie registrata", text: "Dopo le prime sedute qui vedi quante serie dirette fai per ogni muscolo, a settimana e in media.").padding(.top, 4)
            } else {
                LibCard {
                    LibSeg(items: ["4 settimane", "3 mesi", "1 anno"], sel: $period)
                    LibBodyMap(level: level)
                    Text("Serie a settimana, in media nel periodo scelto").taFont(13).foregroundStyle(t.sub).frame(maxWidth: .infinity).padding(.top, 6)
                }.padding(.top, 4)
                LibCard(pad: EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            Text("Serie dirette").frame(maxWidth: .infinity, alignment: .leading)
                            Text("Questa\nsettimana").frame(width: 96)
                            Text("Media a\nsettimana").frame(width: 94)
                        }
                        .taFont(13).foregroundStyle(t.sub).multilineTextAlignment(.center).lineSpacing(0).padding(.vertical, 4)
                        ForEach(rows, id: \.0) { r in
                            Rectangle().fill(t.rule).frame(height: 1)
                            HStack(spacing: 0) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(L10n.s(r.0)).taFont(15, .semibold)
                                    RoundedRectangle(cornerRadius: 2).fill(t.libTrain).frame(height: 4)
                                        .scaleEffect(x: level[r.0] ?? 0, anchor: .leading)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                Text("\(r.1)").taFont(17, .semibold).frame(width: 96)
                                Text(L10n.s(Fmt.n(r.2, digits: 1))).taFont(15).foregroundStyle(t.sub).frame(width: 94)
                            }.frame(minHeight: 50)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(r.0): \(r.1) serie questa settimana, in media \(Fmt.n(r.2, digits: 1)) a settimana")
                        }
                    }
                }.padding(.top, 12)
            }
        }
    }
}
