#if os(macOS)
import SwiftUI
import AppKit

// Sincronizzazione di Desk (S1). Il Mac può ospitare la casella: l'iPhone si collega con il codice o il QR.
// La logica comune (Portachiavi, collegamento, scambio) è in apple/App/SyncKit.swift.

struct MacSyncCard: View {
    /// Nel riquadro aperto il titolo c'è già.
    var bare = false
    @ObservedObject private var sync = SyncModel.shared
    @Environment(\.colorScheme) private var scheme
    @State private var addresses: [SyncAddresses.Item] = []
    @State private var address = ""
    @State private var port = "7077"
    @State private var remote = ""
    @State private var ownerToken = ""
    /// Dove sta la casella: su questo Mac (la scelta normale) o su un server della persona.
    private enum Place { case mac, other }
    @State private var place = Place.mac
    private var useExternal: Bool { place != .mac }
    @State private var code: String?
    @State private var codeForServer = false
    @State private var error: String?
    @State private var working = false
    @State private var askUnlink = false
    @State private var askAI = false

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        MacCard(title: bare ? nil : "Sincronizzazione", icon: bare ? nil : "arrow.triangle.2.circlepath", area: .today) {
            if sync.state == "unlinked" { setup(t) } else { linked(t) }
            if let e = error { Text(L10n.s(e)).deskType(.note).foregroundStyle(Color(hex: 0xB3261E)).fixedSize(horizontal: false, vertical: true) }
            if let m = sync.note { Text(L10n.s(m)).deskType(.note).foregroundStyle(sync.failed ? Color(hex: 0xB3261E) : t.sub).fixedSize(horizontal: false, vertical: true) }
        }
        .onAppear { addresses = SyncAddresses.list(); if address.isEmpty { address = addresses.first?.ip ?? "" }; sync.reload() }
        .alert("Codice per la tua IA", isPresented: $askAI) {
            Button("Crea il codice") { newCode(server: true) }
            Button("Annulla", role: .cancel) {}
        } message: { Text(L10n.s(SyncModel.aiCodeWarning)) }
        .alert("Scollegare questo Mac?", isPresented: $askUnlink) {
            Button("Scollega", role: .destructive) { sync.unlink(); sync.stopHosting(); code = nil }
            Button("Annulla", role: .cancel) {}
        } message: { Text("I dati restano qui. Il Mac smette di scambiare dati e la casella si spegne. Per ricollegare l'iPhone serve un nuovo codice.") }
    }

    /// I dispositivi collegati oltre a questo Mac. Il posto di un codice che nessuno ha ancora usato non è un dispositivo.
    private var others: Int { max(0, sync.host["devices"].array.filter { $0["label"].str != sync.link["new_access"]["label"].string }.count - 1) }

    // MARK: Non collegato

    @ViewBuilder private func setup(_ t: CraftTheme) -> some View {
        Text("Collega l'iPhone a questo Mac. I dati passano cifrati: chi li trasporta non può leggerli.").deskType(.body).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
        DeskSegment(selection: $place, options: [(.mac, "Su questo Mac"), (.other, "Sul tuo server")])
        if place == .other {
            TextField("Indirizzo della casella (http://…)", text: $remote).accessibilityLabel("Indirizzo della casella (http://…)").textFieldStyle(DeskFieldStyle())
            SecureField("Token del proprietario", text: $ownerToken).textFieldStyle(DeskFieldStyle())
            Text("Per chi ha un server proprio sempre acceso. Il token è quello che il server mostra creando la casella.").deskType(.note).foregroundStyle(t.sub)
        } else {
            if addresses.isEmpty {
                Text("Non trovo né Tailscale né una rete di casa. Collega il Mac a una rete e riprova.").deskType(.note).foregroundStyle(t.sub)
            } else {
                DeskPick { Picker("Rete", selection: $address) {
                    ForEach(addresses) { Text("\($0.name) · \($0.ip)").tag($0.ip) }
                } }
                HStack { Text("Porta").deskType(.body); TextField("7077", text: $port).accessibilityLabel("Porta").textFieldStyle(DeskFieldStyle()).frame(width: 90) }
                Text("Telefono e Mac si scambiano i dati quando il Mac è acceso con WellCraft aperto. La casella ascolta solo su questa rete, mai su tutte. Nessun accesso da Internet.").deskType(.note).foregroundStyle(t.sub)
            }
        }
        if sync.summary["demo_present"].bool {
            Text("Ci sono dati di prova su questo Mac: restano qui e non vengono mai inviati.").deskType(.note).foregroundStyle(t.sub)
        }
        Button { create() } label: { Text(L10n.s(working ? L10n.s("Preparo…") : isAdult ? L10n.s("Crea il collegamento") : L10n.s("Ho almeno 18 anni, crea il collegamento"))) }
            .buttonStyle(.deskPrimary).disabled(working || (!useExternal && (address.isEmpty || Int(port) == nil)) || (useExternal && ownerToken.isEmpty) || (place == .other && remote.isEmpty))
        if let code { pairingBlock(code, t) }
    }

    // MARK: Collegato

    @ViewBuilder private func linked(_ t: CraftTheme) -> some View {
        HStack {
            Text(L10n.s(sync.stateTitle)).deskType(.body, .semibold)
            Spacer()
            Text(L10n.s(sync.isPaused ? "" : sync.lastSyncText)).deskType(.note).foregroundStyle(t.sub)
        }
        if let p = sync.peerText { Text(p).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
        if let w = sync.waitingText { Text(w).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
        SyncStopNote()
        if sync.isPaused { Text(L10n.s(sync.pauseText)).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) } else { SyncHeldNote() }
        if let e = sync.link["last_error"].string, !sync.isPaused, sync.trouble == nil { Text("Avviso dell'ultimo scambio: \(e)").deskType(.note).foregroundStyle(Color(hex: 0xB3261E)).fixedSize(horizontal: false, vertical: true) }
        if let n = sync.link["waiting"].int, n > 0, !sync.isPaused {
            Text(L10n.s(n == 1 ? L10n.s("Una voce ricevuta non si può ancora mostrare.") : String(localized: "\(n) voci ricevute non si possono ancora mostrare."))).deskType(.note).foregroundStyle(Color(hex: 0xB3261E)).fixedSize(horizontal: false, vertical: true)
        }
        if sync.host["running"].bool {
            Text("Casella accesa su \(sync.host["listen"].str). Altri dispositivi: \(others).").deskType(.note).foregroundStyle(t.sub)
        }
        if sync.summary["demo_present"].bool && !sync.isPaused {
            Text("Ci sono dati di prova su questo Mac: restano qui e non vengono mai inviati.").deskType(.note).foregroundStyle(t.sub)
        }
        HStack(spacing: 8) {
            if sync.isPaused {
                Button("Ricollega e ricevi i dati") { Task { await sync.resume() } }.buttonStyle(.deskPrimary).disabled(sync.busy)
            } else {
                Button(L10n.s(sync.busy ? L10n.s("Sto sincronizzando…") : L10n.s("Sincronizza"))) { Task { await sync.syncNow() } }.buttonStyle(.deskPrimary).disabled(sync.busy)
                Button("Codice per l'iPhone") { newCode(server: false) }.disabled(working)
                Button("Codice per il server") { askAI = true }.disabled(working)
            }
        }
        DeskSharedSwitch()
        Button("Scollega questo Mac", role: .destructive) { askUnlink = true }.buttonStyle(.deskLink)
        if let code { pairingBlock(code, t) }
        let open = sync.review.filter { $0.restorable }
        if !open.isEmpty {
            Divider()
            Text("Versioni diverse da rivedere (\(open.count))").deskType(.body, .semibold)
            Text("Quando la stessa voce è cambiata in modo diverso su due dispositivi, vince la modifica più recente. L'altra versione resta qui.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            ForEach(open.prefix(5)) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.s(item.title.isEmpty ? item.what : "\(item.what): \(item.title)")).deskType(.body, .medium)
                    Text(L10n.s(item.why)).deskType(.note).foregroundStyle(t.sub)
                    if !item.version.isEmpty { Text(L10n.s(item.version)).deskType(.note).foregroundStyle(t.sub) }
                    Button("Ripristina questa versione") { sync.restore(item.id) }.buttonStyle(.deskLink)
                }
            }
            if open.count > 5 { Text("E altre \(open.count - 5).").deskType(.note).foregroundStyle(t.sub) }
        }
    }

    private func pairingBlock(_ code: String, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            if codeForServer {
                Text("Copia il codice e incollalo quando il server lo chiede. Il server tiene la chiave e può leggere i tuoi dati: gli serve per mostrarli a Claude.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Sull'iPhone apri Impostazioni › Sincronizzazione › Collega e inquadra il QR, oppure incolla il codice.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                SyncQRView(text: code).frame(width: 220, height: 220)
            }
            if let n = sync.codeNote { Text(n).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
            Button("Copia il codice") { copyForAWhile(code) }
            Text("Il codice contiene la chiave: dallo solo al \(codeForServer ? "server" : L10n.s("tuo iPhone")) e poi chiudilo.").deskType(.note).foregroundStyle(t.sub)
            Button("Nascondi") { self.code = nil }.buttonStyle(.deskLink)
        }
    }

    /// Il codice contiene la chiave: negli appunti resta tre minuti, come sull'iPhone, e chi ne tiene lo storico è avvisato.
    private func copyForAWhile(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        let mine = board.changeCount
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(180))
            if board.changeCount == mine { board.clearContents() }
        }
    }

    /// L'età si chiede una volta sola, prima del primo collegamento.
    private var isAdult: Bool { CoreStore.shared.get("privacy.get")["choices"].array.contains { $0["purpose"].str == "adult" && $0["granted"].bool } }

    private func create() {
        working = true; error = nil; codeForServer = false
        Task {
            do {
                if !isAdult { _ = try CoreStore.shared.call("privacy.set", ["purpose": "adult", "granted": true]); CoreStore.shared.refresh() }
                code = try await sync.createGroup(hostHere: !useExternal, address: address, port: Int(port) ?? 7077, remote: remote, ownerToken: ownerToken); ownerToken = ""
            }
            catch { self.error = error.localizedDescription }
            working = false
        }
    }
    private func newCode(server: Bool) {
        working = true; error = nil; code = nil
        Task {
            do { code = try await sync.pairingCode(peer: server ? "server" : SyncModel.peerSlot); codeForServer = server } catch { self.error = error.localizedDescription }
            working = false
        }
    }
}
#endif
