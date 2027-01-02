import SwiftUI

// Pezzi comuni di timer, stretching e corsa (schermate a tutto schermo del design v6). Prefisso TT per non urtare gli altri file.

// MARK: - Helper condivisi (privati)

func ttMmss(_ s: Int) -> String { String(format: "%d:%02d", max(0, s) / 60, max(0, s) % 60) }

/// Cerchio bianco 44 pt del design (`.plain`): chiudi, impostazioni, riduci.
struct TTRoundButton: View {
    let icon: String
    let label: String
    var action: () -> Void = {}
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Button(action: action) {
            CraftIcon(name: icon, size: 21).foregroundStyle(t.ink)
                .frame(width: 44, height: 44)
                .background(Circle().fill(t.surface).shadow(color: .black.opacity(t.dark ? 0.16 : 0.06), radius: 5, y: 2))
        }.buttonStyle(CraftPressStyle()).accessibilityLabel(L10n.s(label))
    }
}

/// Barra superiore a tutto schermo (`.top`): sinistra, due righe centrali, destra.
struct TTFocusTop<Left: View, Right: View>: View {
    let small: String
    let big: String
    @ViewBuilder let left: Left
    @ViewBuilder let right: Right
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(spacing: 10) {
            left
            VStack(spacing: 0) {
                Text(L10n.s(small)).taFont(13).foregroundStyle(t.sub)
                Text(L10n.s(big)).taFont(17, .semibold).lineLimit(1)
            }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
            right
        }.padding(.horizontal, 14).frame(minHeight: 52)
    }
}

/// Riquadro `.card`: superficie, raggio 22, ombra tenue; `current` aggiunge il filo d'area.
struct TTCard<Content: View>: View {
    var current = false
    var padding: EdgeInsets = EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(t.surface, in: RoundedRectangle(cornerRadius: 22))
            .overlay {
                if current { RoundedRectangle(cornerRadius: 22).strokeBorder(t.accent(.training).opacity(0.3), lineWidth: 1) }
            }
            .shadow(color: .black.opacity(t.dark ? 0.16 : 0.06), radius: 5, y: 2)
    }
}

/// Tacca: righello con il segno «adesso» (`.notch`) e gli estremi (`.ends`).
struct TTNotch: View {
    let fraction: Double
    let start: String
    let end: String
    let label: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 3) {
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .topLeading) {
                    Path { p in
                        p.move(to: .init(x: 0, y: 21.5)); p.addLine(to: .init(x: w, y: 21.5))
                        for i in 0...12 {
                            let x = min(w - 0.5, w * Double(i) / 12 + 0.5)
                            p.move(to: .init(x: x, y: 16)); p.addLine(to: .init(x: x, y: 22))
                        }
                    }.stroke(t.edge, lineWidth: 1)
                    RoundedRectangle(cornerRadius: 3).fill(t.accent(.training))
                        .frame(width: w * fraction, height: 5).offset(y: 10)
                    Rectangle().fill(t.ink).frame(width: 2, height: 22)
                        .offset(x: min(max(w * fraction - 1, 0), w - 2))
                }
            }.frame(height: 22)
            HStack { Text(L10n.s(start)); Spacer(); Text(L10n.s(end)) }.taFont(13).foregroundStyle(t.sub)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(L10n.s(label))
    }
}

struct TTRow: View {
    enum Lead { case glyph(String), sig(String) }
    let lead: Lead
    let title: String
    var subtitle: String = ""
    var value: String = ""
    var first = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let tint = t.accent(.training).opacity(0.10)
        VStack(spacing: 0) {
            if !first { Rectangle().fill(t.rule).frame(height: 1) }
            HStack(spacing: 11) {
                switch lead {
                case .glyph(let name):
                    CraftIcon(name: name, size: 18).foregroundStyle(t.accent(.training))
                        .frame(width: 32, height: 32)
                        .background(t.surface, in: RoundedRectangle(cornerRadius: 10))
                        .background(tint, in: RoundedRectangle(cornerRadius: 10))
                case .sig(let s):
                    Text(L10n.s(s)).taFont(13, .semibold).foregroundStyle(t.accent(.training))
                        .frame(width: 40, height: 40)
                        .background(t.surface, in: RoundedRectangle(cornerRadius: 12))
                        .background(tint, in: RoundedRectangle(cornerRadius: 12))
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(L10n.s(title)).taFont(15, .medium)
                    if !subtitle.isEmpty { Text(L10n.s(subtitle)).taFont(13).foregroundStyle(t.sub) }
                }
                Spacer(minLength: 4)
                if !value.isEmpty { Text(L10n.s(value)).taFont(15).lineLimit(1) }
            }.padding(.vertical, 6).frame(minHeight: 56)
        }.foregroundStyle(t.ink)
    }
}

struct TTPrimary: View {
    let title: String
    var icon: String?
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { CraftIcon(name: icon, size: 21) }
                Text(L10n.s(title)).taFont(17, .semibold)
            }.foregroundStyle(t.onAction).frame(maxWidth: .infinity, minHeight: 52)
                .background(t.action, in: RoundedRectangle(cornerRadius: 17))
        }.buttonStyle(CraftPressStyle())
    }
}

struct TTSecondary: View {
    let title: String
    var action: () -> Void = {}
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Button(action: action) {
            Text(L10n.s(title)).taFont(17, .medium).foregroundStyle(t.ink)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(t.surface, in: RoundedRectangle(cornerRadius: 17))
                .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(t.edge, lineWidth: 1))
        }.buttonStyle(CraftPressStyle())
    }
}

/// Contenitore delle schermate a tutto schermo con barra `.top` (timer, stretch, corsa).
struct TTFocusPage<Top: View, Body: View>: View {
    @ViewBuilder let top: Top
    @ViewBuilder let content: Body
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 0) {
            top
            ScrollView {
                VStack(spacing: 0) { content }
                    .padding(.horizontal, TAMeasure.margin).padding(.top, 12).padding(.bottom, 24)
                    .frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
        }.background(t.background.ignoresSafeArea()).foregroundStyle(t.ink).monospacedDigit()
    }
}

func ttClose(_ router: CraftRouter) {
    if router.sheet != nil { router.sheet = nil } else { router.back() }
}

struct TTBigClock: View {
    let text: String
    var body: some View {
        Text(L10n.s(text)).taFont(104, .semibold).tracking(-5.2)
            .lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity)
    }
}

// MARK: - Cronometro con pause (data di inizio salvata nel nucleo: sopravvive a sfondo e riavvio)

struct TTStopwatch {
    var start: Double
    /// Quando si è cominciato davvero: `start` si sposta saltando le fasi, questo no. È l'ora che va nello Storico.
    var started: Double
    var pausedTotal: Double
    var pausedAt: Double?
    init(_ j: J) { start = j["start"].double ?? Date().timeIntervalSince1970; started = j["started"].double ?? start; pausedTotal = j["paused_total"].double ?? 0; pausedAt = j["paused_at"].double }
    var paused: Bool { pausedAt != nil }
    func elapsed(_ now: Date = Date()) -> Int {
        let end = pausedAt ?? now.timeIntervalSince1970
        return max(0, Int(end - start - pausedTotal))
    }
    mutating func pause() { if pausedAt == nil { pausedAt = Date().timeIntervalSince1970 } }
    mutating func resume() { if let p = pausedAt { pausedTotal += Date().timeIntervalSince1970 - p; pausedAt = nil } }
    /// Porta avanti il tempo di `s` secondi (salta una fase).
    mutating func skip(_ s: Int) { start -= Double(s) }
    /// Porta il tempo trascorso a `target` secondi (per tornare indietro o saltare avanti).
    mutating func seek(_ target: Int) {
        let now = pausedAt ?? Date().timeIntervalSince1970
        start = now - pausedTotal - Double(max(0, target))
    }
    func fields() -> [String: Any] {
        var d: [String: Any] = ["start": start, "started": started, "paused_total": pausedTotal]
        if let pausedAt { d["paused_at"] = pausedAt }
        return d
    }
}

@MainActor func ttStore(_ core: CoreStore, _ key: String, _ base: J, _ sw: TTStopwatch, extra: [String: Any] = [:]) {
    var d = base.dict
    for k in ["start", "paused_total", "paused_at"] { d[k] = nil }
    for (k, v) in sw.fields() { d[k] = v }
    for (k, v) in extra { d[k] = v }
    core.taSave(key, d); core.refresh()
}

@MainActor func ttSaveActivity(_ core: CoreStore, kind: String, name: String, start: Double, seconds: Int, distance: Double? = nil, splits: [Int]? = nil, planId: Int? = nil, route: Any? = nil) -> Result<Int, CoreFailure> {
    var a: [String: Any] = ["kind": kind, "name": name, "started_at": taISO(Date(timeIntervalSince1970: start)), "duration_s": seconds]
    if let distance { a["distance_m"] = distance }
    if let splits, !splits.isEmpty { a["splits_s"] = splits }
    if let planId { a["run_plan_id"] = planId }
    if let route { a["route"] = route }
    // Già scritta, ma lo stato in corso non si era cancellato: riprovando non se ne salva un'altra uguale.
    // Se però è andata avanti più di un minuto è un'altra attività, e si salva: meglio due righe che perdere i chilometri in più.
    let at = a["started_at"] as? String ?? ""
    if let had = (try? core.read("training.history.list", ["kind": kind, "month": String(at.prefix(7))]))?.array.first(where: { $0["started_at"].str.prefix(19) == at && abs(($0["duration_s"].int ?? seconds) - seconds) <= 60 })?["id"].int { return .success(had) }
    return core.taTry("training.activity.save", a).map { $0["id"].int ?? 0 }
}

/// Salvataggio non riuscito: l'attività resta dov'è finché non si salva o si scarta.
struct TTSaveFailure { let message: String; let retry: () -> Void }

struct TTSaveFailureBar: ViewModifier {
    let failure: TTSaveFailure?
    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let failure {
                TAInlineError(title: "Non salvato", message: failure.message, retry: failure.retry)
                    .padding(.horizontal, TAMeasure.margin).padding(.bottom, 12).frame(maxWidth: 620)
            }
        }
    }
}

func ttPace(_ s: Double?) -> String { s.map { taClock(Int($0.rounded())) } ?? "—" }

func ttKm(_ m: Double) -> String { String(format: "%.2f", m / 1000).replacingOccurrences(of: ".", with: ",") }

/// Voce toccabile nel registro di una scheda.
struct TTTapRow: View {
    let lead: TTRow.Lead
    let title: String
    var subtitle = ""
    var value = ""
    var first = false
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                TTRow(lead: lead, title: title, subtitle: subtitle, value: value, first: first)
                CraftIcon(name: "right", size: 16).foregroundStyle(CraftTheme(dark: scheme == .dark).sub).padding(.leading, 6)
            }.contentShape(Rectangle())
        }.buttonStyle(TAPressStyle())
    }
}

struct TTSoundSheet: View {
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var s = TASettings()
    @State private var loaded = false
    var body: some View {
        TASheetPage(title: "Impostazioni del timer", onDone: close) {
            TACard(padding: EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16), top: 12) {
                TARowList(rows: [TARow(title: "Suono e vibrazione", small: "A ogni cambio di fase e a fine timer",
                                       toggle: Binding(get: { s.sound }, set: { s.sound = $0; s.save(core) }))])
            }
            TANote(text: "In background il segnale arriva come notifica: se le hai spente nelle impostazioni del telefono, il timer suona solo con l’app aperta.").padding(.top, 8)
        }
        .onAppear { if !loaded { s = TASettings.load(core); loaded = true } }
        .presentationDetents([.medium])
    }
}

struct TTSectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(L10n.s(text)).taFont(16, .semibold).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 5).padding(.top, 18).accessibilityAddTraits(.isHeader)
    }
}

struct TTPlainAction: View {
    let title: String
    let icon: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) { CraftIcon(name: icon, size: 21); Text(L10n.s(title)).taFont(15, .medium) }
                .frame(maxWidth: .infinity, minHeight: 44)
        }.buttonStyle(TAPressStyle()).padding(.top, 4)
    }
}
