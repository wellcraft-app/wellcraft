import SwiftUI
import MapKit
import CoreLocation

// Corsa con GPS. I punti vanno al nucleo (`training.run.track`), che li filtra e calcola distanza e parziali.
// La mappa Apple è spenta finché non si dà il consenso: senza, si disegna solo la traccia su sfondo vuoto.

#if os(iOS)
@MainActor final class RunGPS: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = RunGPS()
    /// Perché il GPS non sta misurando, se non lo sta facendo.
    @Published private(set) var problem: String?
    private let manager = CLLocationManager()
    private weak var core: CoreStore?
    private var active = false

    func start(_ core: CoreStore) {
        self.core = core
        guard !active else { return }
        active = true
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .fitness
        manager.distanceFilter = 5
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.startUpdatingLocation()
        check()
    }

    func stop() {
        active = false
        manager.stopUpdatingLocation()
    }

    private func check() {
        switch manager.authorizationStatus {
        case .denied, .restricted: problem = "Posizione non autorizzata: la distanza la scrivi tu. Puoi cambiare idea in Impostazioni."
        default: problem = manager.accuracyAuthorization == .reducedAccuracy ? L10n.s("Posizione precisa spenta: il GPS non basta a misurare la distanza.") : nil
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            check()
            if active { self.manager.startUpdatingLocation() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let points = locations.map { [$0.coordinate.latitude, $0.coordinate.longitude, $0.horizontalAccuracy, $0.timestamp.timeIntervalSince1970] }
        MainActor.assumeIsolated {
            guard active, let core else { return }
            check()
            guard let r = try? core.call("training.run.track", ["points": points]) else { stop(); return }
            if (r["added"].int ?? 0) > 0 { core.refresh() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // «Posizione sconosciuta» è passeggero: Core Location riprova da sé.
        let code = (error as? CLError)?.code
        guard code != .locationUnknown else { return }
        MainActor.assumeIsolated {
            check()
            if problem == nil { problem = "Non riesco a leggere la posizione: controlla che sia accesa. La distanza puoi scriverla tu." }
        }
    }
}
#endif

/// Tratti disegnabili dal percorso JSON (`null` separa i tratti).
func runSegments(_ route: [J]) -> [[CLLocationCoordinate2D]] {
    route.split(whereSeparator: \.isNull).map { part in
        part.compactMap { p in
            let v = p.array.compactMap(\.double)
            return v.count == 2 ? CLLocationCoordinate2D(latitude: v[0], longitude: v[1]) : nil
        }
    }.filter { !$0.isEmpty }
}

struct RunRouteView: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    let segments: [[CLLocationCoordinate2D]]

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let mapOn = core.get("training.run.map.get")["enabled"].bool
        Group {
            if mapOn {
                Map {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, s in
                        MapPolyline(coordinates: s).stroke(t.accent(.training), lineWidth: 4)
                    }
                }
            } else {
                Canvas { ctx, size in draw(ctx, size, t.accent(.training)) }.background(t.surface)
            }
        }
        .frame(height: 190).clipShape(RoundedRectangle(cornerRadius: 17))
        .accessibilityLabel(L10n.s(mapOn ? L10n.s("Percorso sulla mappa") : L10n.s("Forma del percorso")))
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ color: Color) {
        let all = segments.flatMap { $0 }
        guard let first = all.first else { return }
        let k = cos(first.latitude * .pi / 180)
        let xs = all.map { $0.longitude * k }, ys = all.map(\.latitude)
        let (minX, maxX, minY, maxY) = (xs.min()!, xs.max()!, ys.min()!, ys.max()!)
        let scale = min((size.width - 24) / max(maxX - minX, 0.0005), (size.height - 24) / max(maxY - minY, 0.0005))
        for s in segments {
            var path = Path()
            path.addLines(s.map { CGPoint(x: size.width / 2 + ($0.longitude * k - (minX + maxX) / 2) * scale,
                                          y: size.height / 2 - ($0.latitude - (minY + maxY) / 2) * scale) })
            ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
        }
    }
}

/// Interruttore della mappa, con il consenso prima di accenderla.
struct RunMapSwitch: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var asking = false

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let on = core.get("training.run.map.get")["enabled"].bool
        Toggle(isOn: Binding(get: { on }, set: { $0 ? (asking = true) : set(false) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Mappa Apple").taFont(16, .medium)
                Text(L10n.s(on ? L10n.s("Apple riceve la zona di mappa che guardi.") : L10n.s("Spenta: del percorso si vede solo la forma.")))
                    .taFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(TASwitchStyle())
        .alert("Accendere la mappa?", isPresented: $asking) {
            Button("Accendi") { set(true) }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Per mostrare la mappa, Apple riceve la zona che guardi, cioè dove hai corso. Il percorso resta salvato qui; va agli altri tuoi dispositivi solo se accendi «Pasti e allenamenti sugli altri tuoi dispositivi».")
        }
    }

    private func set(_ v: Bool) { _ = core.perform("training.run.map.set", ["enabled": v]); core.refresh() }
}
