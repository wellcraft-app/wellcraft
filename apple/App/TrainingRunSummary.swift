import SwiftUI

// MARK: - 15b Corsa: riepilogo

struct RunSummaryScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var confirmDelete = false

    private var runId: Int? {
        TrainingRuntime.shared.finishedRunId ?? core.get("training.history.list", ["kind": "run"]).array.first?["id"].int
    }
    private func dayText(_ iso: String) -> String {
        guard let d = CoreStore.dayFormatter.date(from: String(iso.prefix(10))) else { return "—" }
        let f = DateFormatter(); f.locale = L10n.locale; f.dateFormat = "EEEE d MMMM"
        return f.string(from: d).capitalizedFirst
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let r = runId.map { core.get("training.run.summary", ["id": $0]) } ?? J(nil)
        let m = r["distance_m"].double ?? 0, secs = r["duration_s"].int ?? 0
        let splits = r["splits_s"].array.compactMap(\.int)
        let line = "\(taClock(secs)) min · \(CardioText.mine(perKm: r["pace_s_per_km"].double))"
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Color.clear.frame(width: 44, height: 44)
                Text("Corsa salvata").taFont(17, .semibold).tracking(-0.4).frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
                TTRoundButton(icon: "x", label: "Chiudi") { done() }
            }.padding(.horizontal, 14).frame(minHeight: 52)
                .background(LinearGradient(stops: [
                    .init(color: mix(t.accent(.training), 0.20, t.background), location: 0),
                    .init(color: mix(t.accent(.training), 0.05, t.background), location: 0.8),
                    .init(color: t.background, location: 1)], startPoint: .top, endPoint: .bottom))
            ScrollView {
                VStack(spacing: 0) {
                    if r.isNull {
                        TTCard { Text("Nessuna corsa salvata.").taFont(15) }.padding(.top, 4)
                    } else {
                        TTCard(current: true) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(L10n.s(dayText(r["started_at"].str))).taFont(13, .medium).foregroundStyle(t.accent(.training))
                                Text(m > 0 ? CardioText.mine(m) : L10n.s("Distanza non scritta")).taFont(32, .semibold).tracking(-1.28).padding(.top, 4).padding(.bottom, 2)
                                Text(L10n.s(line)).taFont(15).foregroundStyle(t.sub)
                            }
                        }.padding(.top, 4)
                        if !r["segments"].array.isEmpty {
                            RunRouteView(segments: runSegments(r["segments"].array.flatMap { $0.array + [J(nil)] })).padding(.top, 12)
                            RunMapSwitch().padding(.top, 10).padding(.horizontal, 5)
                        }
                        ShareLink(item: String(localized: "Corsa · \(m > 0 ? CardioText.mine(m) + " · " : "")\(line)")) {
                            HStack(spacing: 8) {
                                CraftIcon(name: "share", size: 21)
                                Text("Condividi il riepilogo").taFont(15, .medium)
                            }.foregroundStyle(t.ink).frame(maxWidth: .infinity, minHeight: 44)
                        }.buttonStyle(TAPressStyle()).padding(.top, 4)
                        HStack(alignment: .firstTextBaseline) {
                            Text("Passo per chilometro").taFont(16, .semibold)
                            Spacer(minLength: 8)
                            Text("min/km").taFont(13).foregroundStyle(t.sub)
                        }.padding(.horizontal, 5).padding(.top, 18)
                        if splits.isEmpty {
                            TTCard { Text("Nessun parziale: servono almeno un chilometro con il GPS, o i chilometri segnati a mano.").taFont(13).foregroundStyle(t.sub) }.padding(.top, 8)
                        } else {
                            TTCard(padding: .init(top: 4, leading: 16, bottom: 4, trailing: 16)) {
                                VStack(spacing: 0) {
                                    ForEach(Array(splits.enumerated()), id: \.offset) { i, s in
                                        TTRow(lead: .sig("\(i + 1)"), title: String(localized: "Chilometro \(i + 1)"), value: taClock(s) + " min/km", first: i == 0)
                                    }
                                }
                            }.padding(.top, 8)
                        }
                    }
                    if PlanAsk.shared.item?.workout == runId { PlanAskRow(area: "cardio").padding(.top, 14) }
                    TTPrimary(title: "Fatto") { done() }.padding(.top, 14)
                    if !r.isNull {
                        Button { confirmDelete = true } label: {
                            Text("Elimina la corsa").taFont(15, .medium).foregroundStyle(t.taDanger).frame(maxWidth: .infinity, minHeight: 44)
                        }.buttonStyle(TAPressStyle()).padding(.top, 4)
                    }
                }.padding(.horizontal, TAMeasure.margin).padding(.bottom, 24).frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
        }.background(t.background.ignoresSafeArea()).foregroundStyle(t.ink).monospacedDigit()
            .confirmationDialog("Eliminare la corsa?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Elimina", role: .destructive) {
                    if let id = runId, core.perform("training.workout.delete", ["id": id]) != nil { done() }
                }
                Button("Annulla", role: .cancel) {}
            } message: { Text("Non si può recuperare.") }
    }

    private func done() { TrainingRuntime.shared.finishedRunId = nil; router.root() }

    /// `color-mix(accent p%, base)`: l'accento a opacità p sopra la base.
    private func mix(_ accent: Color, _ p: Double, _ base: Color) -> Color { Color(light: base, top: accent, p: p) }
}

private extension Color {
    init(light base: Color, top: Color, p: Double) {
        #if os(macOS)
        let b = NSColor(base).usingColorSpace(.sRGB) ?? .black
        let a = NSColor(top).usingColorSpace(.sRGB) ?? .black
        self.init(.sRGB, red: Double(a.redComponent) * p + Double(b.redComponent) * (1 - p),
                  green: Double(a.greenComponent) * p + Double(b.greenComponent) * (1 - p),
                  blue: Double(a.blueComponent) * p + Double(b.blueComponent) * (1 - p), opacity: 1)
        #else
        var br: CGFloat = 0, bg: CGFloat = 0, bb: CGFloat = 0, ar: CGFloat = 0, ag: CGFloat = 0, ab: CGFloat = 0, o: CGFloat = 0
        UIColor(base).getRed(&br, green: &bg, blue: &bb, alpha: &o)
        UIColor(top).getRed(&ar, green: &ag, blue: &ab, alpha: &o)
        self.init(.sRGB, red: Double(ar) * p + Double(br) * (1 - p),
                  green: Double(ag) * p + Double(bg) * (1 - p),
                  blue: Double(ab) * p + Double(bb) * (1 - p), opacity: 1)
        #endif
    }
}
