import SwiftUI

/// Le voci di «Impostazioni» che si aprono nel loro riquadro. Pagina propria solo per il Registro e le Preferenze.
enum SettingsTile: String, CaseIterable, Identifiable {
    case program, trash, notes, profile, sync, privacy, transfer, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .program: return "Con quale IA parli"; case .trash: return "Eliminato dalla tua IA"; case .notes: return "Abitudini e note"; case .profile: return "Il tuo profilo"
        case .sync: return "Sincronizzazione"; case .privacy: return "Privacy"; case .transfer: return "Importa ed esporta"; case .about: return "Fonti e licenze"
        }
    }
    var icon: String {
        switch self {
        case .program: return "swap"; case .trash: return "trash"; case .notes: return "pencil"; case .profile: return "person"
        case .sync: return "sync"; case .privacy: return "shield"; case .transfer: return "upload"; case .about: return "info"
        }
    }
    /// Le schermate del telefono che sul Mac stanno in un riquadro: chi le apre arriva lì.
    init?(screen: String) {
        switch screen {
        case "consensi", "s3", "s3b", "s3c": self = .privacy
        case "s4", "s4f", "importa": self = .transfer
        case "eliminati": self = .trash
        case "note-ia": self = .notes
        case "profilo": self = .profile
        case "sync", "s7": self = .sync
        case "licenze", "librerie": self = .about
        default: return nil
        }
    }
}

#if os(macOS)
/// «Impostazioni»: la tua IA, i tuoi dati, l'app. La griglia è quella delle altre pagine, ma ferma: qui niente si sposta e niente si nasconde.
struct MacSettingsHome: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @ObservedObject private var sync = SyncModel.shared
    @ObservedObject private var ai = Assistant.shared
    @Environment(\.colorScheme) private var scheme
    @State private var open: SettingsTile?
    @State private var guide = false
    private static let widgets = [DeskWidget("permits", .big), DeskWidget("program", .high), DeskWidget("trash"), DeskWidget("notes"), DeskWidget("profile"),
                                  DeskWidget("sync", .wide), DeskWidget("settings"), DeskWidget("privacy", .full), DeskWidget("transfer", .wide), DeskWidget("about")]
    private static let names = ["permits": "Che cosa può fare la tua IA", "settings": "Preferenze"]

    var body: some View {
        DeskPage(title: "Impostazioni", width: .board) {
            DeskBoard(page: "impostazioni", widgets: Self.widgets, name: { id in L10n.s(Self.names[id] ?? SettingsTile(rawValue: id)?.title ?? id) }, fixed: true, row: 138) { id, _ in tile(id) }
        }
        .onAppear(perform: take).onChange(of: nav.settings) { _, _ in take() }
    }
    private func take() { if let s = nav.settings { nav.settings = nil; open = s } }

    @ViewBuilder private func tile(_ id: String) -> some View {
        switch id {
        case "permits":
            DeskTile(icon: "lock", title: "Che cosa può fare la tua IA") {
                // Le righe si allargano quanto serve a riempire il riquadro, senza lasciare vuoto in fondo.
                ViewThatFits(in: .vertical) { permits(66); permits(60); permits(54); permits(48) }
            }
        case "settings":
            DeskTile(icon: "gear", title: "Preferenze", action: ("Apri", "Apri Preferenze", { nav.show(.settings) })) {
                VStack(alignment: .leading, spacing: 2) {
                    sub("Aspetto, unità, lingua, aree visibili, promemoria")
                    Button("Rifai la guida") { guide = true }.buttonStyle(.deskLink).help(GuideState.here.about).accessibilityHint(GuideState.here.about)
                }
            }.sheet(isPresented: $guide) { GuideFlow(first: false) { guide = false }.environmentObject(core) }
        default: if let s = SettingsTile(rawValue: id) { closed(s) }
        }
    }

    private func closed(_ s: SettingsTile) -> some View {
        DeskTile(icon: s.icon, title: s.title, action: (s == .program ? "Cambia" : "Apri", String(localized: "Apri \(L10n.s(s.title))"), { show(s) })) {
            switch s {
            case .program: ViewThatFits(in: .vertical) { program(28); program(22); program(16); program(12) }
            case .trash: let n = core.get("trash.list").array.count; sub(n == 0 ? L10n.s("Niente da recuperare") : n == 1 ? L10n.s("1 voce da recuperare") : String(localized: "\(n) voci da recuperare"))
            case .notes: let n = core.get("context.list")["notes"].array.filter { $0["status"].str == "proposed" }.count; sub(n == 0 ? L10n.s("Ciò che ricorda di te") : String(localized: "\(n) da confermare"))
            case .profile: sub("Obiettivi e punti fermi, per la tua IA")
            case .sync:
                columns {
                    part(L10n.s(sync.stateTitle), sync.isLinked ? sync.lastSyncText : L10n.s("Telefono e Mac si scambiano i dati, cifrati."), sync.isLinked && !sync.isPaused ? "Sincronizza ora" : sync.isPaused ? "Rivedi" : "Collega") {
                        if sync.isLinked, !sync.isPaused { Task { await sync.syncNow() } } else { show(.sync) }
                    }
                    if sync.isLinked { part("Un altro dispositivo", "Si collega con un codice.", "Collega", spoken: "Collega un altro dispositivo") { show(.sync) } }
                }
            case .privacy:
                let p = core.get("privacy.get"), given = p["choices"].array.filter { $0["kind"].str == "consent" && $0["granted"].bool }.count
                columns {
                    part("Permessi e informativa", given == 0 ? L10n.s("Nessun permesso dato") : given == 1 ? L10n.s("1 permesso dato") : String(localized: "\(given) permessi dati"), "Rivedi", spoken: "Rivedi permessi e informativa") { show(.privacy) }
                    part("I tuoi dati", "\(MoreFmt.bytes(core.get("settings.storage")["total_bytes"].int ?? 0)) \(L10n.s("su questo Mac")) · \(MorePrivacyScreen.exits(core))", "Rivedi", spoken: "Rivedi i tuoi dati") { show(.privacy) }
                }
            case .transfer:
                columns {
                    part("Esporta", "Una copia di tutto, o una sola area.", "Scegli", spoken: "Scegli che cosa esportare") { show(.transfer) }
                    part("Importa", "Da una copia o da un file di sedute.", "Scegli", spoken: "Scegli che cosa importare") { show(.transfer) }
                }
            case .about: sub("Da dove vengono dati, esercizi e formule")
            }
        }
        .deskUnfold(item: Binding<DeskOnly?>(get: { open == s ? DeskOnly() : nil }, set: { if $0 == nil, open == s { open = nil } }), title: s.title) { _ in SettingsPanel(tile: s) }
    }
    private func show(_ s: SettingsTile) { DeskUnfold.shared.leave { open = s } }

    private func permits(_ row: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            sub("Scegli area per area. Puoi cambiare idea quando vuoi.")
            MacPermitsTable(row: row)
        }
    }
    @ViewBuilder private func program(_ air: CGFloat) -> some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 0) {
            Text(ai.kind?.name ?? L10n.s("Nessuna")).deskType(.big, .semibold).tracking(-0.4)
            Text(L10n.s(ai.kind == nil ? "Collega Claude o ChatGPT con il tuo abbonamento." : "Attiva in WellCraft, con il tuo abbonamento.")).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 2).padding(.bottom, 12)
            ForEach(AssistantKind.allCases.filter { $0 != ai.kind }, id: \.self) { k in line(air, k.name, "Puoi passare a questa quando vuoi") { show(.program) } }
            line(air, "Usala anche dalla sua app", "Claude, ChatGPT o un altro programma") { show(.program) }
            line(air, "Registro della tua IA", "Ogni lettura e ogni modifica, con «Annulla»") { nav.show(.aiLog) }
        }
    }
    private func line(_ air: CGFloat, _ title: String, _ detail: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { DeskRow(title: title, detail: detail, air: air) { CraftIcon(name: "chev", size: 16).opacity(0.5).accessibilityHidden(true) }.contentShape(Rectangle()) }.buttonStyle(CraftPressStyle(scale: 1))
    }
    private func sub(_ s: String) -> some View {
        Text(L10n.s(s)).deskType(.body).foregroundStyle(CraftTheme(dark: scheme == .dark).sub).fixedSize(horizontal: false, vertical: true)
    }
    private func columns<C: View>(@ViewBuilder _ c: () -> C) -> some View { HStack(alignment: .top, spacing: 24) { c() } }
    /// Una parte di un riquadro largo: che cos'è, come sta adesso, che cosa si può fare.
    private func part(_ title: String, _ detail: String, _ action: String, spoken: String? = nil, _ run: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L10n.s(title)).deskType(.body, .semibold).lineLimit(1)
            Text(L10n.s(detail)).deskType(.note).foregroundStyle(CraftTheme(dark: scheme == .dark).sub).lineLimit(1).help(L10n.s(detail))
            Button(L10n.s(action), action: run).buttonStyle(.deskLink).accessibilityLabel(L10n.s(spoken ?? action))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Un riquadro aperto: titolo, «Chiudi» e il contenuto. I passaggi in più restano qui dentro, con «Indietro».
struct SettingsPanel: View {
    let tile: SettingsTile
    @EnvironmentObject private var core: CoreStore
    @Environment(\.deskPanelToken) private var token
    @Environment(\.deskSlot) private var slot
    @Environment(\.colorScheme) private var scheme
    private var width: CGFloat { max(0, (slot?.full ?? 900) - DeskTileMetrics.side * 2) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                DeskGlyph(name: tile.icon, area: .today, size: 32)
                Text(L10n.s(tile.title)).deskType(.head, .semibold).tracking(-0.3).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                Button("Chiudi") { if let token { DeskUnfold.shared.back(token) } }.buttonStyle(.deskLink).accessibilityLabel(String(localized: "Chiudi \(L10n.s(tile.title))"))
            }
            content
        }
    }

    @ViewBuilder private var content: some View {
        switch tile {
        case .program:
            if Assistant.shared.kind != nil { AssistantDefaults().frame(maxWidth: 760, alignment: .leading) }
            AssistantConnect(wide: width >= 760)
            if MoreConnector.url != nil { DeskPhone { VStack(alignment: .leading, spacing: 0) { MoreConnectCard() } }.environment(\.moreInline, width) }
        case .trash: SettingsPhone(root: "eliminati", width: width)
        case .notes: SettingsPhone(root: "note-ia", width: width)
        case .profile: SettingsPhone(root: "profilo", width: width)
        case .about:
            DeskTermsAgain()
            SettingsPhone(root: "licenze", width: width)
        case .sync: MacSyncCard(bare: true).frame(maxWidth: 760, alignment: .leading)
        case .privacy:
            // Due parti affiancate: a sinistra le scelte, a destra dove stanno i dati e che cosa è uscito.
            let wide = width >= 760, l = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 44)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 28))
            l {
                half("Permessi e informativa", "I testi e le tue scelte") { DeskPhone { VStack(alignment: .leading, spacing: 0) { MoreConsentsBody() } }.environment(\.moreInline, wide ? (width - 44) / 2 : width) }
                half("I tuoi dati", "Dove stanno e che cosa è uscito") { SettingsPhone(root: "s3", width: wide ? (width - 44) / 2 : width) }
            }
        case .transfer:
            let wide = width >= 760, l = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 44)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
            l {
                MacDataCard(bare: true).frame(maxWidth: .infinity, alignment: .topLeading)
                SettingsPhone(root: "s4-prova", width: wide ? (width - 44) / 2 : width).frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }
    private func half<C: View>(_ title: String, _ detail: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L10n.s(title)).deskType(.head, .semibold).tracking(-0.3).accessibilityAddTraits(.isHeader)
            Text(L10n.s(detail)).deskType(.note).foregroundStyle(CraftTheme(dark: scheme == .dark).sub).padding(.bottom, 8)
            c()
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

#endif

/// Le schermate del telefono dentro un riquadro, con un percorso proprio: quello che aprono resta qui, e «Indietro» torna al passo prima.
struct SettingsPhone: View {
    let root: String, width: CGFloat
    @EnvironmentObject private var outer: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @StateObject private var router: CraftRouter = { let r = CraftRouter(); r.area = .more; r.path = []; return r }()

    var body: some View {
        let id = router.path.last?.screen ?? root
        screen(id).id(id).transition(.opacity)
            .animation(DeskMotion.swap(true), value: id)
            .environment(\.moreInline, width).environmentObject(router)
            // Un foglio del telefono qui è un passo in più. Il primo avvio invece prende tutto lo schermo: resta un foglio della finestra.
            .onChange(of: router.sheet) { _, s in
                guard let s else { return }
                router.sheet = nil
                if s.screen.hasPrefix("s2") { outer.show(s.screen, area: .more) } else { router.path.append(s) }
            }
            // Chi porta in un'altra area (per esempio allo storico) lascia le Impostazioni.
            .onChange(of: router.path) { _, p in
                guard let r = p.last, r.area != .more else { return }
                router.path = []; router.area = .more
                DeskUnfold.shared.leave { outer.go(r.area, r.screen) }
            }
    }
    private func screen(_ id: String) -> some View {
        #if os(macOS)
        DeskPhone { MoreScreen(id: id) }
        #else
        MoreScreen(id: id).frame(maxWidth: .infinity, alignment: .topLeading)
        #endif
    }
}
