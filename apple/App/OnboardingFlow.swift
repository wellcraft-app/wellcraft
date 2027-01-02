import SwiftUI

// Primo avvio: il benvenuto e le condizioni, che non si saltano. Poi la guida, in GuideFlow.swift.
//
// Come funziona:
// - Le pagine stanno in uno scorrimento orizzontale: si cambia col dito o coi pulsanti, e i puntini seguono il dito (non lo scatto finale).
//   Il fondo scuro è fisso e cambia solo la luce.
// - Le condizioni si salvano subito nel nucleo; la pagina corrente in UserDefaults, quindi se l'app si chiude si riparte da dove si era.
//   «onboarding.done» lo scrive LaunchHost, uscendo dalla guida.

// MARK: - Misure e modello

private enum OB {
    /// Altezza del blocco del titolo, dal bordo dell'area sicura: il fondo scuro finisce 26 pt sotto.
    static let titleBlock: CGFloat = 190
    static let heroOverlap: CGFloat = 26
    static let stepKey = "wc.onboarding.step2"
    /// Il passo da cui ripartire. Prima del benvenuto i numeri erano uno in meno: chi era a metà resta sulla sua pagina.
    static func savedStep(_ d: UserDefaults = .standard) -> Int? {
        let before = "wc.onboarding.step"
        if let old = d.object(forKey: before) as? Int {
            if d.object(forKey: stepKey) == nil { d.set(old + 1, forKey: stepKey) }
            d.removeObject(forKey: before)
        }
        return d.object(forKey: stepKey) as? Int
    }
}

/// Posizione fra i passi (0…1, continua mentre il dito scorre). Non è osservata dalla radice: solo da fondo, puntini e pulsanti.
private final class OBModel: ObservableObject {
    @Published var progress: CGFloat = 0
    let steps = 2
    var page: Int { max(0, min(steps - 1, Int((progress).rounded()))) }
    func update(_ x0: CGFloat?, width: CGFloat) {
        guard let x0, width > 1 else { return }
        let p = max(0, min(CGFloat(steps - 1), -x0 / width))
        if abs(p - progress) > 0.001 { progress = p }
    }
}

private struct OBOffsetKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) { value.merge(nextValue()) { $1 } }
}

/// Testo che segue la dimensione scelta nelle impostazioni del sistema.
private struct OBFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    init(_ size: CGFloat, _ weight: Font.Weight, _ style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style); self.weight = weight
    }
    func body(content: Content) -> some View { content.font(.system(size: craftSize(size), weight: weight)) }
}
private extension View {
    func obFont(_ size: CGFloat, _ weight: Font.Weight = .regular, _ style: Font.TextStyle = .body) -> some View {
        modifier(OBFont(size, weight, style))
    }
}

// MARK: - La lingua, prima di tutto

/// Al primissimo avvio, prima del benvenuto: English già scelto, Italiano accanto. Le parole stanno qui nelle due lingue, fuori dal catalogo.
struct LanguageFirst: View {
    let done: (String) -> Void
    @State private var code = "en"
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        GeometryReader { g in
            ZStack(alignment: .top) {
                #if os(iOS)
                OBHero(model: OBModel(), top: g.safeAreaInsets.top, dark: scheme == .dark)
                #endif
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 0) {
                            mark
                            VStack(spacing: 4) {
                                Text(verbatim: "Choose your language").obFont(24, .semibold, .title2).accessibilityAddTraits(.isHeader)
                                Text(verbatim: "Scegli la lingua").obFont(17).foregroundStyle(t.sub)
                            }.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, 52).padding(.bottom, 24)
                            // Accanto; una sotto l'altra solo coi caratteri molto grandi.
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 10) { choice("en", "English", t); choice("it", "Italiano", t) }
                                VStack(spacing: 10) { choice("en", "English", t); choice("it", "Italiano", t) }
                            }.frame(maxWidth: 440)
                        }.padding(.horizontal, 14).padding(.bottom, 24).frame(maxWidth: .infinity)
                    }
                    go.padding(.horizontal, 14).padding(.bottom, 14).frame(maxWidth: 620)
                }
            }.frame(maxWidth: .infinity)
        }.foregroundStyle(t.ink).background(t.background.ignoresSafeArea())
    }
    private var mark: some View {
        VStack(spacing: 14) {
            CraftLogoMark(lineWidth: 7).frame(width: 120, height: 60).accessibilityHidden(true)
            Text(verbatim: "WellCraft").obFont(34, .semibold, .largeTitle).tracking(-1.3).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
        }.dynamicTypeSize(...DynamicTypeSize.xLarge).padding(.bottom, 40).frame(maxWidth: .infinity).frame(height: OB.titleBlock, alignment: .bottom)
        #if os(macOS)
            .background { LinearGradient(stops: CraftArea.today.bandStops, startPoint: .leading, endPoint: .trailing)
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 23, bottomTrailingRadius: 23)).padding(.horizontal, -14).padding(.top, -400) }
        #endif
    }
    private func choice(_ c: String, _ name: String, _ t: CraftTheme) -> some View {
        let on = code == c
        return Button { code = c } label: {
            HStack(spacing: 12) {
                Text(verbatim: name).obFont(17, on ? .semibold : .regular).lineLimit(1)
                Spacer(minLength: 8)
                if on { CraftIcon(name: "check", size: 20).accessibilityHidden(true) }
            }.padding(.horizontal, 18).padding(.vertical, 8).frame(minHeight: 56)
                .background(t.surface, in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(on ? t.ink : t.edge, lineWidth: on ? 2 : 1)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    @ViewBuilder private var go: some View {
        let title = code == "it" ? "Continua" : "Continue"
        #if os(macOS)
        Button { done(code) } label: { Text(verbatim: title) }.buttonStyle(.deskPrimary).keyboardShortcut(.defaultAction).padding(.bottom, 14)
        #else
        Button { done(code) } label: {
            Text(verbatim: title).todayFont(17, .semibold).frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(CraftTheme(dark: scheme == .dark).onAction).background(CraftTheme(dark: scheme == .dark).action, in: Capsule())
        }.buttonStyle(CraftPressStyle())
        #endif
    }
}

// MARK: - Flusso

struct OnboardingFlow: View {
    /// `review`: aperto da «Rivedi il primo avvio» o da una cattura; non chiede i termini e non salva il passo.
    var review = false
    var startStep = 0
    var onFinish: () -> Void

    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model = OBModel()
    @State private var pageID: Int?
    @State private var terms: Bool
    @State private var showTerms = false
    @State private var showRecover = false
    @State private var nudge = 0

    init(review: Bool = false, startStep: Int = 0, onFinish: @escaping () -> Void) {
        self.review = review; self.onFinish = onFinish
        let saved = review ? startStep : (OB.savedStep() ?? startStep)
        let step = max(0, min(1, saved))
        self.startStep = step
        _pageID = State(initialValue: step)
        let accepted = review || (CoreStore.shared.get("settings.get", ["key": "onboarding.terms"])["value"].string == "true")
        _terms = State(initialValue: accepted)
    }

    /// Nessun passo fatto e nessuna lingua già scelta per l'app: solo allora la si chiede.
    static var untouched: Bool {
        OB.savedStep() == nil && !GuideState.here.open && !(CraftLaunch.remembers && L10n.chosen != "system")
            && CoreStore.shared.get("settings.get", ["key": "onboarding.terms"])["value"].string != "true"
    }

    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    var body: some View {
        GeometryReader { outer in
            let top = outer.safeAreaInsets.top
            let width = outer.size.width
            ZStack(alignment: .top) {
                OBHero(model: model, top: top, dark: scheme == .dark)
                VStack(spacing: 0) {
                    pager(width: width, top: top)
                    OBFooter(model: model, canStart: terms, nudge: nudge,
                             title: primaryTitle, primary: primary)
                        .padding(.horizontal, 14).padding(.bottom, 14).frame(maxWidth: 620)
                }.frame(maxWidth: .infinity).ignoresSafeArea(edges: .top)
                OBBack(model: model) { go(to: model.page - 1) }
            }
        }
        .background(t.background.ignoresSafeArea())
        .foregroundStyle(t.ink)
        .sheet(isPresented: $showTerms) { termsSheet }
        .sheet(isPresented: $showRecover, onDismiss: afterRecover) { OBRecoverSheet().environmentObject(core) }
        .onChange(of: pageID) { _, new in
            guard let new else { return }
            if !review { UserDefaults.standard.set(new, forKey: OB.stepKey) }
        }
    }

    // MARK: Pagine

    private func pager(width: CGFloat, top: CGFloat) -> some View {
        ScrollViewReader { proxy in pagerScroll(width: width, top: top).onAppear {
            // Il valore iniziale di scrollPosition da solo non sempre sposta lo scorrimento: si porta alla pagina salvata.
            guard startStep > 0 else { return }
            DispatchQueue.main.async { proxy.scrollTo(startStep, anchor: .leading) }
        } }
    }

    private func pagerScroll(width: CGFloat, top: CGFloat) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                OBPage(index: 0, width: width, reduce: reduceMotion, active: pageID == 0, top: top) { welcomeHead } content: { welcomeBody }.id(0)
                OBPage(index: 1, width: width, reduce: reduceMotion, active: pageID == 1, top: top) {
                    titleHead("Prima di iniziare", "Leggi come funziona e conferma.")
                } content: { termsBody }.id(1)
            }.scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $pageID)
        .scrollDisabled(!terms)
        .coordinateSpace(name: "obpager")
        .onPreferenceChange(OBOffsetKey.self) { model.update($0[0], width: width) }
    }

    // Benvenuto: il nome, due frasi e un pulsante. Nessuna casella e nessun consenso qui.
    private var welcomeHead: some View {
        VStack(spacing: 0) {
            CraftLogoMark(lineWidth: 7).frame(width: 120, height: 60).padding(.bottom, 14)
            Text("WellCraft").obFont(34, .semibold, .largeTitle).tracking(-1.3).foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
        }.dynamicTypeSize(...DynamicTypeSize.xLarge).padding(.horizontal, 22).padding(.bottom, 40).frame(maxWidth: .infinity)
    }

    private var welcomeBody: some View {
        VStack(spacing: 16) {
            Text(verbatim: WelcomeWords.what).obFont(20, .medium, .title3)
            Text(verbatim: WelcomeWords.yours).obFont(17).foregroundStyle(t.sub)
        }.lineSpacing(3).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 460).padding(.horizontal, 10).padding(.top, 52)
    }

    // Passo 1
    private var termsBody: some View {
        VStack(spacing: 0) {
            if !RecoveryCopy.offered { MoreWarn(lead: "Se perdi il telefono, per ora non puoi recuperare i dati.").padding(.bottom, 12) }
            MoreCard(spacing: 0) {
                MoreInfoRow(icon: "offline", title: "Funziona offline")
                MoreInfoRow(icon: "lock", title: "Nessun account per iniziare")
            }
            termsCard
            if !review && RecoveryCopy.offered {
                MoreCard(spacing: 12) { MoreRow(icon: "down2", title: "Ho già usato WellCraft", detail: "Recupera i tuoi dati.") { showRecover = true } }
            }
            if !terms {
                Text("Accetta i termini per andare avanti.").obFont(13, .regular, .footnote).foregroundStyle(t.sub)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.top, 8)
                    .accessibilityHidden(true)
            }
        }
    }

    private var termsCard: some View {
        HStack(spacing: 0) {
            Button { setTerms(!terms) } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8).fill(terms ? t.action : Color.clear)
                        RoundedRectangle(cornerRadius: 8).strokeBorder(terms ? Color.clear : t.edge, lineWidth: 1.5)
                        if terms { CraftIcon(name: "check", size: 15).foregroundStyle(t.onAction) }
                    }.frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Ho almeno 18 anni e ho letto come funziona").obFont(15, .medium)
                        Text("Non è un dispositivo medico").obFont(13, .regular, .footnote).foregroundStyle(t.sub)
                    }
                    Spacer(minLength: 4)
                }.padding(.leading, 16).frame(minHeight: 60).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(terms ? [.isButton, .isSelected] : .isButton)
                .accessibilityLabel("Ho almeno 18 anni e ho letto come funziona WellCraft: non è un dispositivo medico")
                .accessibilityValue(L10n.s(terms ? L10n.s("Accettati") : L10n.s("Non accettati")))
            Button { showTerms = true } label: {
                Text("Leggi").obFont(15, .semibold).padding(.horizontal, 16).frame(minWidth: 64, minHeight: 60)
            }.buttonStyle(.plain).accessibilityLabel("Leggi come funziona WellCraft")
        }
        .background(RoundedRectangle(cornerRadius: 22).fill(t.surface).shadow(color: .black.opacity(scheme == .dark ? 0.16 : 0.05), radius: 5, y: 2))
        .padding(.top, 12)
    }

    private var termsSheet: some View {
        MorePage(title: "Come funziona", kind: .modal, onBack: { showTerms = false }) {
            MoreCard(pad: true, spacing: 0) {
                Text("Un diario personale, non un dispositivo medico").todayFont(17, .semibold)
                MoreBody(text: "WellCraft è un diario personale: registra e mostra ciò che scrivi. Non fa diagnosi e non sostituisce il parere di un medico: per qualsiasi dubbio sulla tua salute, senti il tuo medico.")
                MoreBody(text: "I tuoi dati restano su questo dispositivo e non vanno da nessuna parte, se non lo decidi tu. Puoi esportarli o cancellarli quando vuoi.")
                MoreBody(text: "WellCraft è riservata a chi ha almeno 18 anni. Per l’uso valgono le condizioni standard di Apple per le app. La sincronizzazione passa dal tuo Mac o da un tuo server, mai da WellCraft; la IA la scegli e la colleghi tu.")
                Link("Informativa privacy completa", destination: CraftLinks.privacy).todayFont(15, .semibold).padding(.top, 12)
            }
        }.environmentObject(core)
    }

    private func titleHead(_ title: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.s(title)).obFont(32, .semibold, .title).tracking(-1.1).foregroundStyle(.white)
                .lineLimit(2).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
            Text(L10n.s(sub)).obFont(15, .regular, .subheadline).foregroundStyle(.white.opacity(0.88)).lineLimit(2).minimumScaleFactor(0.85)
        }.dynamicTypeSize(...DynamicTypeSize.xLarge).padding(.horizontal, 22).padding(.top, 66)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Azioni

    /// Se torna un primo avvio già finito, si entra.
    private func afterRecover() {
        core.refresh()
        if core.get("settings.get", ["key": "onboarding.done"])["value"].string == "true" { finish() }
        else if !review && terms { _ = core.perform("settings.set", ["key": "onboarding.terms", "value": "true"]) }
    }

    private func primaryTitle(_ page: Int) -> String { page == 0 ? "Inizia" : "Continua" }

    private func primary(_ page: Int) {
        if page == 0 { go(to: 1) } else if terms { finish() } else { nudge += 1 }
    }

    private func go(to page: Int) {
        guard (0...1).contains(page) else { return }
        if reduceMotion || CraftLaunch.capture { pageID = page }
        else { withAnimation(.snappy(duration: 0.38, extraBounce: 0.02)) { pageID = page } }
    }

    private func setTerms(_ on: Bool) {
        withAnimation(CraftMotion.quick) { terms = on }
        if !review { _ = core.perform("settings.set", ["key": "onboarding.terms", "value": on ? "true" : "false"]) }
    }

    private func finish() {
        if !review {
            _ = core.perform("settings.set", ["key": "onboarding.terms", "value": "true"])
            Self.adult(core)
            UserDefaults.standard.removeObject(forKey: OB.stepKey)
        }
        onFinish()
    }
    /// L'età dichiarata con la casella delle condizioni: la stessa voce che chiede la sincronizzazione, così non la si richiede.
    @MainActor static func adult(_ core: CoreStore) {
        if !core.get("privacy.get")["choices"].array.contains(where: { $0["purpose"].str == "adult" && $0["granted"].bool }) { _ = core.perform("privacy.set", ["purpose": "adult", "granted": true]) }
    }
}

// MARK: - Pagina

private struct OBPage<Head: View, Content: View>: View {
    let index: Int
    let width: CGFloat
    let reduce: Bool
    let active: Bool
    let top: CGFloat
    @ViewBuilder var head: Head
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { g in
            // Posizione della pagina rispetto allo scorrimento: 0 = al centro, +1 = una pagina a destra.
            let x = g.frame(in: .named("obpager")).minX
            let phase = max(-1, min(1, x / max(width, 1)))
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    head
                        .frame(height: OB.titleBlock, alignment: .bottom)
                        .padding(.top, top)
                        .offset(x: reduce ? 0 : phase * width * 0.22)
                        .opacity(1 - Double(abs(phase)) * 1.25)
                    VStack(spacing: 0) { content }
                        .padding(.horizontal, 14).padding(.bottom, 24)
                        .frame(maxWidth: 620).frame(maxWidth: .infinity)
                        .opacity(1 - Double(abs(phase)) * 0.9)
                        .scaleEffect(reduce ? 1 : 1 - abs(phase) * 0.035, anchor: .top)
                }
            }
            .frame(width: width, height: g.size.height)
            .preference(key: OBOffsetKey.self, value: [index: x])
        }
        .frame(width: width)
        .accessibilityHidden(!active)
    }
}

// MARK: - Fondo, indietro, pie

private struct OBHero: View {
    @ObservedObject var model: OBModel
    let top: CGFloat
    let dark: Bool

    var body: some View {
        let p = model.progress
        GeometryReader { g in
            let w = g.size.width
            ZStack {
                Color(hex: dark ? 0x0C1323 : 0x161E32)
                RadialGradient(colors: [Color(hex: 0x2B52C4).opacity(dark ? 0.66 : 0.83), .clear],
                               center: .init(x: 0.05 + 0.07 * p, y: 0.8), startRadius: 0, endRadius: w * 0.9)
                RadialGradient(colors: [Color(hex: 0x4C6A14).opacity(dark ? 0.66 : 0.83), .clear],
                               center: .init(x: 0.67 - 0.09 * p, y: 0.04), startRadius: 0, endRadius: w * 0.48)
                RadialGradient(colors: [Color(hex: 0x87367B).opacity(dark ? 0.66 : 0.83), .clear],
                               center: .init(x: 1.08 - 0.08 * p, y: 0.9), startRadius: 0, endRadius: w * 0.64)
            }.clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 23, bottomTrailingRadius: 23))
        }
        .frame(height: top + OB.titleBlock + OB.heroOverlap)
        .offset(y: -top)
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityHidden(true)
    }
}

private struct OBBack: View {
    @ObservedObject var model: OBModel
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let a = Double(min(1, model.progress))
        HStack {
            Button(action: action) {
                CraftIcon(name: "back", size: 21).foregroundStyle(t.ink).frame(width: 44, height: 44)
                    .background(Circle().fill(t.surface).shadow(color: .black.opacity(0.10), radius: 5, y: 2))
            }.buttonStyle(.plain).accessibilityLabel("Indietro")
            Spacer()
        }
        .padding(.horizontal, 14).padding(.top, 6)
        .opacity(a).allowsHitTesting(a > 0.5).accessibilityHidden(a < 0.5)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct OBFooter: View {
    @ObservedObject var model: OBModel
    let canStart: Bool
    let nudge: Int
    let title: (Int) -> String
    let primary: (Int) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let page = model.page
        VStack(spacing: 0) {
            dots(t).padding(.vertical, 10)
            let blocked = page == 1 && !canStart
            Button { primary(page) } label: {
                Text(L10n.s(title(page))).todayFont(17, .semibold).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 52).padding(.horizontal, 16)
                    .foregroundStyle(blocked ? t.sub : t.onAction)
                    .background(blocked ? t.surface : t.action, in: Capsule())
                    .overlay { if blocked { Capsule().strokeBorder(t.edge, lineWidth: 1) } }
            }.buttonStyle(CraftPressStyle())
                .accessibilityHint(L10n.s(blocked ? L10n.s("Accetta prima i termini d’uso") : ""))
                .modifier(OBShake(trigger: nudge, enabled: !reduceMotion))
        }
    }

    private func dots(_ t: CraftTheme) -> some View {
        let p = model.progress
        return HStack(spacing: 7) {
            ForEach(0..<model.steps, id: \.self) { i in
                let near = max(0, 1 - abs(p - CGFloat(i)))
                Capsule().fill(t.edge.opacity(0.55)).overlay(Capsule().fill(t.ink).opacity(Double(near)))
                    .frame(width: 8 + 14 * near, height: 8)
            }
        }.frame(maxWidth: .infinity)
            .accessibilityElement().accessibilityLabel("Passo \(model.page + 1) di \(model.steps)")
            .accessibilityAdjustableAction { dir in
                switch dir {
                case .increment: if model.page < model.steps - 1 { primary(model.page) }
                case .decrement: break
                @unknown default: break
                }
            }
    }
}

/// Piccolo scatto laterale quando si prova ad andare avanti senza i termini.
private struct OBShake: ViewModifier {
    let trigger: Int
    let enabled: Bool
    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGFloat(0), trigger: trigger) { v, x in v.offset(x: enabled ? x : 0) } keyframes: { _ in
            KeyframeTrack {
                LinearKeyframe(0, duration: 0.01)
                SpringKeyframe(-7, duration: 0.07)
                SpringKeyframe(6, duration: 0.09)
                SpringKeyframe(-3, duration: 0.08)
                SpringKeyframe(0, duration: 0.1)
            }
        }
    }
}

// MARK: - Fogli

/// Il recupero della copia, con un router suo: la schermata si chiude da sola (`dismiss`) e si torna qui.
private struct OBRecoverSheet: View {
    @StateObject private var r = CraftRouter()
    var body: some View { MoreScreen(id: "copia-recupera").environmentObject(r) }
}

/// Foglio con un router tutto suo: l'importazione apre i suoi fogli qui, e quando si chiude («Fatto») si torna al passo della guida.
struct OBImportSheet: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var r = CraftRouter()
    @State private var picking = false

    var body: some View {
        MorePage(title: "Importa da un’altra app", kind: .modal, onBack: { dismiss() }) {
            MoreCard(spacing: 0) {
                MoreRow(icon: "down2", title: "Scegli un file", detail: "Un .csv di sedute, oppure il .json o la cartella esportati da WellCraft") { picking = true }
            }
            MoreNote(text: "Prima di importare vedi un’anteprima, e l’app salva una copia dei dati attuali accanto all’archivio. Quando hai finito torni alla guida.")
        }
        .environmentObject(r)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.json, .commaSeparatedText, .plainText, .folder]) { result in
            switch result {
            case .success(let url):
                let ok = url.startAccessingSecurityScopedResource(); defer { if ok { url.stopAccessingSecurityScopedResource() } }
                do {
                    try MoreImportSession.shared.load(url: url, core: core)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { r.show("importa") }
                } catch { core.failure = CoreFailure(code: "import", message: String(localized: "Non riesco a leggere il file: \(error.localizedDescription)")) }
            case .failure(let e):
                if (e as? CocoaError)?.code != .userCancelled { core.failure = CoreFailure(code: "import", message: e.localizedDescription) }
            }
        }
        // «Fatto» (o la chiusura del foglio) riporta al passo.
        .sheet(item: $r.sheet, onDismiss: { dismiss() }) { route in MoreScreen(id: route.screen).environmentObject(r).environmentObject(core) }
    }
}
