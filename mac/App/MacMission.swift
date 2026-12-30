import SwiftUI

// Lettura di una scheda che può fallire: se succede lo dice e offre «Riprova», invece di sembrare vuota.

// MARK: - Lettura di una scheda

@MainActor
enum DeskRead {
    /// Schede che in Debug falliscono apposta (`--mac-fail completion,agenda,…`): servono a provare lo stato di errore.
    /// «Riprova» toglie la scheda dall'elenco, così si prova anche il ritorno.
    static var failing: Set<String> = {
        #if DEBUG
        return Set((CraftLaunch.value("--mac-fail") ?? "").split(separator: ",").map(String.init))
        #else
        return []
        #endif
    }()

    static func get(_ core: CoreStore, _ card: String, _ cmd: String, _ args: [String: Any] = [:]) -> Result<J, CoreFailure> {
        if failing.contains(card) { return .failure(CoreFailure(code: "prova", message: "Lettura non riuscita (prova)")) }
        do { return .success(try core.read(cmd, args)) } catch let e as CoreFailure { return .failure(e) } catch {
            return .failure(CoreFailure(code: "core", message: error.localizedDescription))
        }
    }
    static func retry(_ core: CoreStore, _ card: String) { failing.remove(card); core.refresh() }
}

/// Lettura fallita: si dice e si può riprovare. Mai uno stato vuoto al suo posto.
struct DeskReadError: View {
    let what: String
    let failure: CoreFailure
    let retry: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 8) {
            Text("Non sono riuscito a leggere \(what).").deskType(.body, .medium)
            Text(L10n.s(failure.message)).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            Button("Riprova", action: retry).buttonStyle(.desk)
        }.accessibilityElement(children: .contain)
    }
}
