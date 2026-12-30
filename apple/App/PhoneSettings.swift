#if os(iOS)
import SwiftUI

// Impostazioni sul telefono: il suggerimento in cima, poi i riquadri nell'ordine deciso per il telefono. Ognuno si apre
// sul posto, con dentro le schermate che il telefono aveva già: nessun comando si perde. Che cosa può fare la tua IA si sceglie sul computer.

struct PhoneSettings: View {
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        let _ = CraftPerf.body("altro")
        PhoneSettingsHome().refreshable { core.refresh() }
    }
}

struct PhoneSettingsHome: View {
    /// Una voce che si apre nel suo riquadro: `screen` è la schermata del telefono che ci sta dentro.
    private struct Part: Identifiable { let tile: String, screen: String, title: String, icon: String; var id: String { screen } }
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @EnvironmentObject private var router: CraftRouter
    @ObservedObject private var sync = SyncModel.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.craftSwipe) private var swipe
    @State private var open: Part?
    @State private var width: CGFloat = 0
    /// Non «impostazioni»: quella è la pagina del Mac, e una sua disposizione arrivata da lì cambierebbe l'ordine.
    static let page = "impostazioni.telefono"
    static let widgets = [DeskWidget("settings"), DeskWidget("permits"), DeskWidget("you"), DeskWidget("privacy"), DeskWidget("sync"), DeskWidget("transfer"), DeskWidget("about")]
    private static let names = ["permits": "Che cosa può fare la tua IA", "settings": "Preferenze", "you": "Profilo e note"]
    private static func title(_ id: String) -> String { names[id] ?? SettingsTile(rawValue: id)?.title ?? id }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        // La testata delle altre sezioni: titolo fermo, e la pagina ci passa sotto.
        VStack(spacing: 0) {
            PhoneHeader(title: "Impostazioni", area: .more)
            ScrollView { VStack(spacing: 0) {
            VStack(spacing: DeskBoardMetrics.gap) {
            // Fuori dalla bacheca: nessuna disposizione lo sposta o lo nasconde.
            MoreSuggestionCard().modifier(SettingsSpot(id: "suggerimento"))
            DeskBoard(page: Self.page, widgets: Self.widgets, name: { L10n.s(Self.title($0)) }, fixed: true) { id, _ in
                tile(id).modifier(SettingsSpot(id: id)).deskUnfold(item: Binding<Part?>(get: { open?.tile == id ? open : nil }, set: { if $0 == nil, open?.tile == id { open = nil } }), title: open?.title ?? Self.title(id)) { p in
                    PhoneSettingsPanel(title: p.title, icon: p.icon, screen: p.screen)
                }.deskSnug()
            }
            }.padding(.horizontal, 16).padding(.top, 18 + PhoneBand.under - 34).padding(.bottom, 24).frame(maxWidth: 620)
                .background(alignment: .top) {
                    CraftBannerFill(width: width) { $0 == .more ? 1 : 0 }.frame(width: width, height: 546 + PhoneBand.under - 34)
                        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 23, bottomTrailingRadius: 23)).offset(y: -500).modifier(SwipeYield(swipe: swipe))
                }.frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("sezioni")).minY } action: { swipe?.spots[.more, default: .init()].band = $0 + 46 + PhoneBand.under - 34 }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            } }.padding(.top, -PhoneBand.under)
        }
        .scrollDismissesKeyboard(.interactively).deskControls()
        .craftPageBackground(t.background, root: true).foregroundStyle(t.ink)
        .onAppear { sync.reload(); take() }.onChange(of: nav.settings) { _, _ in take() }
    }
    /// Chi arriva da un'altra pagina («Sincronizzazione in pausa») trova il riquadro già aperto.
    private func take() {
        guard let s = nav.settings else { return }
        nav.settings = nil
        switch s {
        case .program: break   // si sceglie sul Mac: il riquadro che lo dice è già in vista
        case .trash: show("permits", "eliminati", SettingsTile.trash.title)
        case .notes: show("you", "note-ia", SettingsTile.notes.title); case .profile: show("you", "profilo", SettingsTile.profile.title); case .sync: show("sync", "sync")
        case .privacy: show("privacy", "consensi", "Permessi e informativa"); case .transfer: show("transfer", "s4"); case .about: show("about", "licenze")
        }
    }
    private func show(_ tile: String, _ screen: String, _ title: String? = nil) {
        let p = Part(tile: tile, screen: screen, title: title ?? Self.title(tile), icon: tile == "settings" ? "gear" : SettingsTile(screen: screen)?.icon ?? "gear")
        DeskUnfold.shared.leave { open = p }
    }

    @ViewBuilder private func tile(_ id: String) -> some View {
        switch id {
        case "permits":
            DeskTile(icon: "lock", title: "Che cosa può fare la tua IA") {
                VStack(alignment: .leading, spacing: 10) {
                    sub("La tua IA lavora in WellCraft sul Mac. Lì, in Impostazioni, scegli con quale IA parli e che cosa può leggere, modificare ed eliminare.")
                    VStack(spacing: 0) {
                        line("Registro della tua IA", "Ogni lettura e ogni modifica, con «Annulla»") { router.open("s8c", area: .more) }
                        let n = core.get("trash.list").array.count
                        line(SettingsTile.trash.title, n == 0 ? L10n.s("Niente da recuperare") : n == 1 ? L10n.s("1 voce da recuperare") : String(localized: "\(n) voci da recuperare")) { show(id, "eliminati", SettingsTile.trash.title) }
                        // Solo nell'app con un server proprio la tua IA si collega anche da qui.
                        if MoreConnector.url != nil { line("Usala anche dalla sua app", "Claude, ChatGPT o un altro programma") { router.open("collega", area: .more) } }
                    }
                }
            }
        case "you":
            let n = Self.waiting(core)
            DeskTile(icon: SettingsTile.profile.icon, title: Self.title(id)) {
                VStack(spacing: 0) {
                    line(SettingsTile.profile.title, "Obiettivi e punti fermi, per la tua IA", first: true) { show(id, "profilo", SettingsTile.profile.title) }
                    line(SettingsTile.notes.title, n == 0 ? L10n.s("Ciò che ricorda di te") : String(localized: "\(n) da confermare")) { show(id, "note-ia", SettingsTile.notes.title) }
                }
            }
        case "sync":
            simple(id, "sync") {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s(sync.stateTitle)).deskType(.body, .semibold).fixedSize(horizontal: false, vertical: true)
                    sub(sync.trouble?.title ?? (sync.isLinked ? sync.lastSyncText : L10n.s("Telefono e Mac si scambiano i dati, cifrati.")))
                    if sync.isLinked, !sync.isPaused { Button("Sincronizza ora") { Task { await sync.syncNow() } }.buttonStyle(.deskLink) }
                }
            }
        case "settings": preferences
        case "privacy":
            let given = core.get("privacy.get")["choices"].array.filter { $0["kind"].str == "consent" && $0["granted"].bool }.count
            DeskTile(icon: "shield", title: "Privacy") {
                VStack(spacing: 0) {
                    line("Permessi e informativa", given == 0 ? L10n.s("Nessun permesso dato") : given == 1 ? L10n.s("1 permesso dato") : String(localized: "\(given) permessi dati"), first: true) { show(id, "consensi", "Permessi e informativa") }
                    line("Dati sul telefono", "\(MoreFmt.bytes(core.get("settings.storage")["total_bytes"].int ?? 0)) · \(MorePrivacyScreen.exits(core))") { show(id, "s3", "Dati sul telefono") }
                }
            }
        case "transfer":
            DeskTile(icon: SettingsTile.transfer.icon, title: Self.title(id)) {
                VStack(spacing: 0) {
                    line("Esporta", "Una copia di tutto, o una sola area.", first: true) { show(id, "s4") }
                    line("Importa", "Da una copia o da un file di sedute.") { show(id, "s4") }
                }
            }
        case "about":
            DeskTile(icon: "info", title: "Fonti e licenze", action: ("Apri", String(localized: "Apri \(L10n.s("Fonti e licenze"))"), { show(id, "licenze") })) {
                sub("Da dove vengono dati, esercizi e formule")
            }
        default: EmptyView()
        }
    }
    /// Le voci che sul Mac stanno in «Preferenze»: qui ognuna con il suo valore, e si apre sotto.
    private var preferences: some View {
        let p = core.prefs
        return DeskTile(icon: "gear", title: "Preferenze") {
            VStack(spacing: 0) {
                line("Aspetto, lingua, aree visibili", p.schemeTitle, first: true) { show("settings", "aspetto", "Aspetto") }
                line("Unità", p.unitsSummary) { show("settings", "unita", "Unità") }
                line("Promemoria", MoreView.reminderValue(core.get("settings.reminders.summary"))) { show("settings", "s5", "Promemoria") }
                line("Rifai la guida", GuideState.here.about) { router.show("s2g", area: .more) }
                if !CraftStore.hidesUnfinished {
                    // La schermata di Apple Salute c'è solo dove è costruita per intero.
                    if !CraftStore.noHealth { line("Apple Salute", !p.bool("health.linked") ? L10n.s("Non collegata") : p.bool("health.denied") ? L10n.s("Non consentita") : L10n.s("Collegata")) { show("settings", "s6", "Apple Salute") } }
                    line("Professionisti", MoreView.prosValue(MorePros.list(core))) { show("settings", "professionisti", "Professionisti") }
                }
            }
        }
    }

    /// Le note che la tua IA ha proposto e aspettano un sì.
    static func waiting(_ core: CoreStore) -> Int { core.get("context.list")["notes"].array.filter { $0["status"].str == "proposed" }.count }

    private func simple<C: View>(_ id: String, _ screen: String, @ViewBuilder _ c: () -> C) -> some View {
        let s = Self.title(id)
        return DeskTile(icon: SettingsTile(rawValue: id)?.icon ?? "gear", title: s, action: ("Apri", String(localized: "Apri \(L10n.s(s))"), { show(id, screen) })) { c() }
    }
    private func line(_ title: String, _ detail: String, first: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { DeskRow(title: title, detail: detail, first: first) { CraftIcon(name: "chev", size: 16).opacity(0.5).accessibilityHidden(true) }.contentShape(Rectangle()) }.buttonStyle(CraftPressStyle(scale: 1))
    }
    private func sub(_ s: String) -> some View {
        Text(L10n.s(s)).deskType(.body).foregroundStyle(CraftTheme(dark: scheme == .dark).sub).fixedSize(horizontal: false, vertical: true)
    }
}

/// Per la prova (`--prova-impostazioni`): dove sta davvero ogni riquadro. Nell'app vera non fa niente.
struct SettingsSpot: ViewModifier {
    let id: String
    #if DEBUG
    @MainActor static var seen: [String: CGRect] = [:]
    func body(content: Content) -> some View { content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Self.seen[id] = $0 }.onDisappear { Self.seen[id] = nil } }
    #else
    func body(content: Content) -> some View { content }
    #endif
}

private struct PhoneSettingsPanel: View {
    let title: String, icon: String, screen: String
    @Environment(\.deskPanelToken) private var token
    @Environment(\.deskSlot) private var slot
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                DeskGlyph(name: icon, area: .today, size: 32)
                Text(L10n.s(title)).deskType(.head, .semibold).tracking(-0.3).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button("Chiudi") { if let token { DeskUnfold.shared.back(token) } }.buttonStyle(.deskLink).fixedSize().accessibilityLabel(String(localized: "Chiudi \(L10n.s(title))"))
            }
            SettingsPhone(root: screen, width: max(0, (slot?.full ?? 360) - DeskTileMetrics.side * 2))
        }
    }
}
#endif
