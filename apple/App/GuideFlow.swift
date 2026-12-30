import SwiftUI

// La guida iniziale: otto passi dopo il benvenuto e le condizioni, la stessa su Mac e iPhone. Che cosa c'è in ogni passo lo dice
// `GuideMap`; le righe sono in `GuideSteps.swift`. Ogni scelta si salva subito con la chiave delle Impostazioni: qui resta solo a che passo si è.

// MARK: - Dove si è arrivati

/// Solo di questo dispositivo. Il passo si salva per nome: un passo nuovo non sposta gli altri. Senza `d` non resta niente (prove).
struct GuideState {
    static let openKey = "guide.open", stepKey = "guide.step", skippedKey = "guide.skipped", secondKey = "guide.second"
    let d: UserDefaults?
    static var here: GuideState { GuideState(d: CraftLaunch.remembers ? .standard : nil) }

    /// Aperta e non finita: chiusa l'app a metà, torna da sola.
    var open: Bool { d?.bool(forKey: Self.openKey) ?? false }
    var step: GuideStep? { d?.string(forKey: Self.stepKey).flatMap(GuideStep.init(rawValue:)) }
    var skipped: Set<GuideStep> { Set((d?.stringArray(forKey: Self.skippedKey) ?? []).compactMap(GuideStep.init(rawValue:))) }
    var second: Bool { d?.bool(forKey: Self.secondKey) ?? false }
    func save(open: Bool, step: GuideStep, skipped: Set<GuideStep>, second: Bool) {
        d?.set(open, forKey: Self.openKey); d?.set(step.rawValue, forKey: Self.stepKey)
        d?.set(skipped.map(\.rawValue).sorted(), forKey: Self.skippedKey); d?.set(second, forKey: Self.secondKey)
    }
    func clear() { for k in [Self.openKey, Self.stepKey, Self.skippedKey, Self.secondKey] { d?.removeObject(forKey: k) } }

    /// Chi usa già l'app non la vede da sola: si apre in un archivio nuovo, o se era rimasta a metà.
    static func due(new: Bool, done: Bool, open: Bool) -> Bool { open || (new && !done) }

    /// Il primo avvio di prima contava i passi. Chi era oltre le condizioni passa alla guida, dal primo passo.
    func migrate(done: Bool) {
        guard let d else { return }
        let now = "wc.onboarding.step2", old = "wc.onboarding.step"
        let page = d.object(forKey: now) as? Int ?? (d.object(forKey: old) as? Int).map { $0 + 1 }
        if let page, page > 1 {
            if !done { save(open: true, step: .areas, skipped: [], second: false) }
            d.removeObject(forKey: now); d.removeObject(forKey: old)
        }
        d.removeObject(forKey: "desk.welcome.step")
    }
    /// In Impostazioni, accanto a «Rifai la guida».
    var about: String {
        guard !open, let step else { return L10n.s("Otto passi, con le scelte di adesso. Non azzera niente.") }
        return String(localized: "Eri al passo «\(L10n.s(step.shortTitle))».")
    }
}

// MARK: - Il percorso

@MainActor final class GuideModel: ObservableObject {
    @Published private(set) var step: GuideStep
    @Published private(set) var skipped: Set<GuideStep>
    /// L'altro dispositivo ha già le scelte che viaggiano: qui restano solo quelle di questo dispositivo.
    @Published private(set) var second: Bool
    /// Al primo avvio. `false`: riaperta da Impostazioni.
    let first: Bool
    /// Collegato, in qualunque momento: da qui valgono le aree dell'altro dispositivo.
    @Published private var joined: Bool
    private let core: CoreStore, state: GuideState, close: () -> Void

    init(first: Bool, start: GuideStep? = nil, core: CoreStore? = nil, state: GuideState? = nil, linked: Bool? = nil, close: @escaping () -> Void) {
        let s = state ?? .here, on = linked ?? SyncModel.shared.isLinked
        self.first = first; self.core = core ?? .shared; self.state = s; self.close = close; joined = on
        step = start ?? s.step ?? .areas; skipped = s.skipped
        // Collegato prima di cominciare: è il secondo. Collegato dopo, dal passo dei dispositivi, no.
        second = first && (s.second || (s.step == nil && on))
        if !steps.contains(step) { step = steps.first ?? .look }
        if first { save() }
    }

    /// Per la numerazione: il passo aperto c'è sempre.
    var steps: [GuideStep] { GuideStep.allCases.filter { $0 == step || visible($0) } }
    var index: Int { steps.firstIndex(of: step) ?? 0 }
    var isLast: Bool { steps.last == step }
    func visible(_ s: GuideStep) -> Bool { (s.area.map(on) ?? true) && GuideMap.items.contains { $0.step == s && shows($0) } }
    private func shows(_ i: GuideItem) -> Bool { i.here && !(second && i.travels) && (i.area.map(on) ?? true) }
    /// Se la riga di questa impostazione c'è, nel passo aperto.
    func shows(_ key: String) -> Bool { GuideMap.items.contains { $0.key == key && $0.step == step && shows($0) } }
    func has(_ p: GuideItem.Place) -> Bool { GuideMap.items.contains { $0.step == step && $0.place == p && shows($0) } }

    func on(_ a: CraftArea) -> Bool {
        let p = core.prefs
        switch a {
        case .training: return p.bool("areas.training", true)
        case .nutrition: return p.bool("areas.nutrition", true)
        case .mind: return p.bool("areas.mind", true)
        // Al primo avvio parte spenta; per chi usa già l'app, o l'ha su un altro dispositivo, senza una scelta è accesa come sempre.
        case .health: return a.isAvailable && p.bool("areas.health", !(first && !joined))
        default: return true
        }
    }

    func next() { skipped.remove(step); go() }
    func skip() { skipped.insert(step); go() }
    func back() { let i = index; if i > 0 { open(steps[i - 1]) } }
    func open(_ s: GuideStep) { step = s; save() }
    /// «Finisco dopo»: si entra nell'app e il passo resta segnato.
    func later() { settle(); state.save(open: false, step: step, skipped: skipped, second: second); close() }
    /// Collegato dal primo passo: le scelte fatte sull'altro dispositivo arrivano da sole.
    func linkedNow() { joined = true; if first, step == .areas, !second { second = true; save() } }

    private func go() {
        if let n = steps.drop(while: { $0 != step }).dropFirst().first { open(n) } else { settle(); state.clear(); close() }
    }
    private func save() { state.save(open: first, step: step, skipped: skipped, second: second) }
    /// L'unica cosa che scrive anche chi salta: l'area mostrata spenta resta spenta. Si scrive uscendo dalla guida, e non se nel frattempo ci si è
    /// collegati: una scelta più recente vincerebbe su quella dell'altro dispositivo e la spegnerebbe anche lì.
    private func settle() {
        guard first, !joined, CraftArea.health.isAvailable, core.prefs.raw["areas.health"].isNull else { return }
        core.setPref("areas.health", "false")
    }
}

// MARK: - La vista

struct GuideFlow: View {
    @StateObject private var m: GuideModel
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var sync = SyncModel.shared
    @Environment(\.colorScheme) private var scheme
    @AccessibilityFocusState private var reading: Bool
    @State private var door: GuideDoor?

    init(first: Bool, start: GuideStep? = nil, state: GuideState? = nil, linked: Bool? = nil, close: @escaping () -> Void) {
        _m = StateObject(wrappedValue: GuideModel(first: first, start: start, state: state, linked: linked, close: close))
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 0) {
            top(t)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    let w = m.step.words(m)
                    Text(L10n.s(w.title)).todayFont(28, .semibold).tracking(-0.8).accessibilityAddTraits(.isHeader).accessibilityFocused($reading).fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: w.text).todayFont(16).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 6).padding(.bottom, 4)
                    GuideStepRows(m: m, door: $door)
                }
                .multilineTextAlignment(.leading)
                .padding(.horizontal, side).padding(.top, 6).padding(.bottom, 24).frame(maxWidth: 624, alignment: .leading).frame(maxWidth: .infinity)
            }.id(m.step).transition(.opacity)
            foot(t)
        }
        .foregroundStyle(t.ink).background(t.background.ignoresSafeArea())
        #if os(macOS)
        .frame(width: 680, height: 720).deskSheet()
        #endif
        .sheet(item: $door) { d in GuideSheet(door: d).environmentObject(core) }
        .onChange(of: m.step) { _, _ in DispatchQueue.main.async { reading = true } }
        .onChange(of: sync.isLinked) { _, on in if on { m.linkedNow() } }
    }
    private var side: CGFloat {
        #if os(macOS)
        28
        #else
        16
        #endif
    }

    private func move(_ go: () -> Void) { withAnimation(CraftMotion.off ? nil : .easeInOut(duration: 0.18)) { go() } }

    private func top(_ t: CraftTheme) -> some View {
        HStack(spacing: 10) {
            #if os(iOS)
            if m.index > 0 {
                Button { move { m.back() } } label: { CraftIcon(name: "back", size: 21).frame(width: 44, height: 44).background(Circle().fill(t.surface)) }
                    .buttonStyle(.plain).accessibilityLabel("Indietro")
            }
            #endif
            Text(String(localized: "Passo \(m.index + 1) di \(m.steps.count)")).todayFont(14).foregroundStyle(t.sub).monospacedDigit()
            Spacer(minLength: 8)
            Button { m.later() } label: { Text("Finisco dopo").todayFont(16, .semibold).frame(minHeight: 44).contentShape(Rectangle()) }
                .buttonStyle(.plain).guideKey(.cancelAction)
                .accessibilityHint("Entra in WellCraft. Riprendi da Impostazioni, con «Rifai la guida».")
        }.padding(.horizontal, side).padding(.top, 8).frame(minHeight: 52)
    }

    @ViewBuilder private func foot(_ t: CraftTheme) -> some View {
        let go = !m.isLast ? L10n.s("Continua") : m.first ? L10n.s("Apri WellCraft") : L10n.s("Fine")
        #if os(macOS)
        Rectangle().fill(t.rule).frame(height: 1).accessibilityHidden(true)
        HStack(spacing: 12) {
            if m.index > 0 { Button("Indietro") { move { m.back() } }.buttonStyle(.desk) }
            Spacer()
            if !m.isLast { Button("Salta questo passo") { move { m.skip() } }.buttonStyle(.desk) }
            Button(go) { move { m.next() } }.buttonStyle(.deskPrimary).keyboardShortcut(.defaultAction)
        }.padding(.horizontal, side).padding(.vertical, 16)
        #else
        VStack(spacing: 2) {
            MoreButton(title: go) { move { m.next() } }
            if !m.isLast {
                Button { move { m.skip() } } label: { Text("Salta questo passo").todayFont(16, .medium).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle()) }.buttonStyle(.plain)
            }
        }.padding(.horizontal, side).padding(.bottom, 8).frame(maxWidth: 624)
        #endif
    }
}

private extension View {
    /// Esc sul Mac; sul telefono non c'è.
    @ViewBuilder func guideKey(_ k: KeyboardShortcut) -> some View {
        #if os(macOS)
        keyboardShortcut(k)
        #else
        self
        #endif
    }
}

/// Riaperta sul telefono: `s2g`, o `s2g:nutrition` per un passo solo.
struct GuideScreen: View {
    var start: GuideStep?
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.dismiss) private var dismiss
    var body: some View { GuideFlow(first: false, start: start) { if router.sheet != nil { dismiss() } else { router.back() } } }
}

// MARK: - Le schermate che si aprono da un passo

enum GuideDoor: Identifiable {
    case nutrition(String), more(String), gym, file, mailbox
    var id: String { switch self { case .nutrition(let s): return "n/\(s)"; case .more(let s): return "m/\(s)"; case .gym: return "gym"; case .file: return "file"; case .mailbox: return "mailbox" } }
}

private struct GuideSheet: View {
    let door: GuideDoor
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        switch door {
        case .nutrition(let s): GuidePage(root: ScreenRoute(area: .nutrition, screen: s))
        case .more(let s): GuidePage(root: ScreenRoute(area: .more, screen: s))
        case .file: OBImportSheet().modifier(GuideFrame())
        case .gym:
            #if os(macOS)
            MacGymSettings { dismiss() }
            #else
            TAGymSheet { dismiss() }
            #endif
        case .mailbox:
            #if os(macOS)
            VStack(spacing: 0) {
                ScrollView { MacSyncCard().padding(24) }
                HStack { Spacer(); Button("Chiudi") { dismiss() }.buttonStyle(.deskPrimary).keyboardShortcut(.cancelAction) }.padding(.horizontal, 24).padding(.vertical, 16)
            }.frame(width: 560, height: 640).deskSheet()
            #else
            EmptyView()
            #endif
        }
    }
}

/// Una schermata dell'app in un foglio, con un router suo: ciò che apre resta qui dentro, e «Indietro» dalla prima torna alla guida.
private struct GuidePage: View {
    let root: ScreenRoute
    @StateObject private var r = CraftRouter()
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let now = r.path.last ?? root
        Group { if now.area == .nutrition { NutritionScreen(id: now.screen) } else { MoreScreen(id: now.screen) } }
            .id(now).environmentObject(r).modifier(GuideFrame())
            .onAppear { r.path = []; r.sheet = root }
            .onChange(of: r.sheet) { _, s in
                if let s { if s != root { r.path.append(s); r.sheet = root } }
                else if r.path.isEmpty { dismiss() } else { r.path.removeLast(); r.sheet = root }
            }
    }
}
/// Le schermate del telefono sul Mac: la loro misura, i loro controlli, ed Esc che chiude.
private struct GuideFrame: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    func body(content: Content) -> some View {
        #if os(macOS)
        DeskPhone { content }.frame(width: 480, height: 720)
            .background { Button("") { dismiss() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
        #else
        content
        #endif
    }
}
