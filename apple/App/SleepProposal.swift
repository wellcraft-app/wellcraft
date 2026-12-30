#if os(iOS)
import SwiftUI
import CoreMotion

// La proposta del mattino: quando il telefono è rimasto fermo stanotte. Si accende dalla persona, legge solo lo
// storico «fermo / in movimento» che il telefono tiene già, non salva nulla finché non lo si conferma. Il calcolo è in SleepEstimate.

@MainActor final class SleepWatch: ObservableObject {
    static let shared = SleepWatch()
    /// Solo di questo telefono: la scelta non si sincronizza.
    @AppStorage("sleep.proposal") var on = false { willSet { objectWillChange.send() } }
    @AppStorage("sleep.proposal.skipped") private var skipped = ""
    @Published private(set) var night: SleepEstimate.Night?
    @Published private(set) var denied = false
    private let motion = CMMotionActivityManager()
    static var possible: Bool { CMMotionActivityManager.isActivityAvailable() }

    func enable() { on = true; skipped = ""; refresh(today: CoreStore.dayFormatter.string(from: Date()), known: false) }
    /// «Non ora»: per oggi non si ripete.
    func skip(_ day: String) { skipped = day; night = nil }

    /// `known`: per oggi le ore ci sono già, scritte a mano o arrivate da Apple Salute.
    func refresh(today: String, known: Bool) {
        guard on, !known, skipped != today, Self.possible else { night = nil; return }
        let state = CMMotionActivityManager.authorizationStatus()
        denied = state == .denied || state == .restricted
        guard !denied else { night = nil; return }
        let now = Date()
        motion.queryActivityStarting(from: now.addingTimeInterval(-40 * 3600), to: now, to: .main) { [weak self] list, _ in
            let samples = (list ?? []).compactMap { a -> SleepEstimate.Sample? in
                // Senza un'idea chiara, o se si guida, non è un telefono posato sul comodino.
                a.unknown && !a.stationary ? nil : .init(start: a.startDate, still: a.stationary && !a.automotive && !a.walking && !a.running && !a.cycling)
            }
            MainActor.assumeIsolated {
                self?.denied = CMMotionActivityManager.authorizationStatus() == .denied
                self?.night = SleepEstimate.night(samples, now: now)
            }
        }
    }
}

struct SleepProposal: View {
    /// Nel Diario si può accendere; in Oggi compare solo quando c'è una notte da confermare.
    var invites = true
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var watch = SleepWatch.shared
    @State private var editing = false
    @State private var start = Date()
    @State private var end = Date()

    private var known: Bool { !core.get("sleep.list", ["from": core.today, "to": core.today]).array.isEmpty }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Group {
            if SleepWatch.possible, !known {
                if !watch.on { if invites { offer(t) } }
                else if watch.denied { if invites { blocked(t) } }
                else if let n = watch.night { proposal(n, t) }
            }
        }
    }

    private func offer(_ t: CraftTheme) -> some View {
        card(t, "Ore di sonno", "Il telefono può proporti le ore in base a quando è rimasto fermo. Le salvi solo tu, e puoi sempre scriverle a mano.") {
            button("Attiva la proposta", t, main: false) { watch.enable() }
        }
    }
    private func blocked(_ t: CraftTheme) -> some View {
        card(t, "Ore di sonno", "Per proporti le ore serve il permesso «Movimento e fitness». Senza, le scrivi a mano.") {
            button("Apri Impostazioni", t, main: false) { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
            button("Spegni", t, main: false) { watch.on = false }
        }
    }
    @ViewBuilder private func proposal(_ n: SleepEstimate.Night, _ t: CraftTheme) -> some View {
        if editing {
            card(t, "Ore di sonno", "Correggi inizio e fine.") {
                VStack(spacing: 10) {
                    DatePicker("Inizio", selection: $start, in: ...end)
                    DatePicker("Risveglio", selection: $end, in: start...Date())
                    HStack(spacing: 10) { button("Salva", t, main: true) { save(start, end) }; button("Annulla", t, main: false) { editing = false }; Spacer(minLength: 0) }
                }.todayFont(15)
            }
        } else {
            card(t, n.daytime ? "Hai riposato di giorno?" : "Hai dormito stanotte?", String(localized: "Il telefono è rimasto fermo dalle \(clock(n.start)) alle \(clock(n.end)): \(Fmt.duration(n.minutes * 60)).")) {
                button("Conferma", t, main: true) { save(n.start, n.end) }
                button("Correggi", t, main: false) { start = n.start; end = n.end; editing = true }
                button("Non ora", t, main: false) { watch.skip(core.today) }
            }
        }
    }
    private func clock(_ d: Date) -> String { Fmt.time(CardioForm.stamp.string(from: d)) }
    private func save(_ a: Date, _ b: Date) {
        // I minuti a parte: nella notte del cambio dell'ora la differenza fra i due orari non è la durata.
        if core.perform("sleep.save", ["date": CoreStore.dayFormatter.string(from: b), "start_at": CardioForm.stamp.string(from: a), "end_at": CardioForm.stamp.string(from: b),
                                       "minutes": Int((b.timeIntervalSince(a) / 60).rounded()), "source": "phone"]) != nil { editing = false; watch.skip("") }
    }
    private func card<C: View>(_ t: CraftTheme, _ title: String, _ text: String, @ViewBuilder actions: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.s(title)).todayFont(17, .semibold).accessibilityAddTraits(.isHeader)
            Text(L10n.s(text)).todayFont(15).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) { HStack(spacing: 10) { actions() }; VStack(alignment: .leading, spacing: 8) { actions() } }.padding(.top, 4)
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(t.surface, in: RoundedRectangle(cornerRadius: 20))
    }
    private func button(_ title: String, _ t: CraftTheme, main: Bool, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(L10n.s(title)).todayFont(15, .semibold).foregroundStyle(main ? t.onAction : t.ink).lineLimit(1).padding(.horizontal, 16).frame(minHeight: 44)
                .background(main ? t.action : t.ink.opacity(t.dark ? 0.1 : 0.06), in: RoundedRectangle(cornerRadius: 13)).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle())
    }
}

/// Guarda il movimento quando la pagina compare o l'app torna davanti. Sta sulla pagina: finché non c'è niente da proporre
/// `SleepProposal` è vuota, e una vista vuota non sa di essere comparsa.
struct SleepLook: ViewModifier {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.scenePhase) private var phase
    func body(content: Content) -> some View {
        content.onAppear(perform: look).onChange(of: phase) { _, p in if p == .active { look() } }
    }
    private func look() {
        guard core.openError == nil, CraftArea.mind.isAvailable else { return }
        SleepWatch.shared.refresh(today: core.today, known: !core.get("sleep.list", ["from": core.today, "to": core.today]).array.isEmpty)
    }
}
#endif
