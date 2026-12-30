import SwiftUI

/// Radice dell'app: la schermata vera (CraftRootView) con sopra il primo avvio e l'animazione d'apertura.
/// Sta in un file a parte per non toccare CraftRootView.
struct LaunchHost: View {
    /// Primo avvio: finché non è finito copre tutta l'app. Non durante catture e dati di prova.
    @State private var onboarding = LaunchHost.needsOnboarding()
    /// Dopo il benvenuto e le condizioni, la guida. Chi l'ha lasciata a metà riparte da lì.
    @State private var guide = GuideState.here.open
    /// Animazione d'apertura: nil nelle catture e con `--demo`.
    @State private var splash: SplashMode? = LaunchHost.launchSplash
    @ObservedObject private var core = CoreStore.shared

    /// Decisa una volta sola per avvio (lo @State si ricalcola a ogni init della vista).
    static let launchSplash: SplashMode? = SplashMode.current()
    static func needsOnboarding() -> Bool {
        guard !CraftLaunch.capture, !CraftLaunch.args.contains("--demo") else { return false }
        let s = GuideState.here
        s.migrate(done: done)
        // Chi era a metà del primo avvio di prima aveva già accettato le condizioni, ma non era arrivato in fondo.
        if s.open, CoreStore.shared.get("settings.get", ["key": "onboarding.terms"])["value"].string == "true" { OnboardingFlow.adult(.shared) }
        return GuideState.due(new: true, done: done, open: s.open)
    }
    private static var done: Bool { !CoreStore.shared.get("settings.get", ["key": "onboarding.done"])["value"].isNull }
    private func enter() {
        core.perform("settings.set", ["key": "onboarding.done", "value": "true"])
        withAnimation(.easeOut(duration: 0.35)) { onboarding = false }
    }

    var body: some View {
        CraftRootView()
            .accessibilityHidden(onboarding)
            .overlay {
                if onboarding {
                    Group {
                        if guide { GuideFlow(first: true) { enter() } }
                        else { OnboardingFlow { if Self.done { enter() } else { withAnimation(.easeOut(duration: 0.35)) { guide = true } } } }
                    }
                    .environmentObject(core).environmentObject(CraftRouter())
                    .transition(.opacity)
                }
            }
            .overlay {
                if let splash {
                    CraftLaunchSplash(mode: splash) { self.splash = nil }
                }
            }
            .modifier(EraseAsked())
    }
}
