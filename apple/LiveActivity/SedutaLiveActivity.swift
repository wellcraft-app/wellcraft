import SwiftUI
import WidgetKit
#if canImport(ActivityKit)
import ActivityKit
#endif

// Estensione «WellCraftSeduta»: solo iOS. Disegna l'attività in tempo reale della seduta di allenamento.
// Icone di sistema: le icone del marchio stanno nel catalogo dell'app, che l'estensione non vede.

@main
struct WellCraftSedutaBundle: WidgetBundle {
    var body: some Widget {
        SedutaLiveActivity()
    }
}

private enum Look {
    static let accent = Color(red: 0x8F / 255, green: 0xAE / 255, blue: 0xFF / 255)   // cobalto del tema scuro
    static let symbol = "figure.strengthtraining.traditional"
}

struct SedutaLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SedutaAttributes.self) { context in
            SedutaLockScreen(state: context.state)
                .activityBackgroundTint(Color(red: 0x0A / 255, green: 0x0B / 255, blue: 0x0E / 255))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.exercise).font(.headline).lineLimit(1)
                        Text(s.setText).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    SedutaClock(state: s, big: true)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    SedutaProgress(state: s)
                }
            } compactLeading: {
                Image(systemName: Look.symbol).foregroundStyle(Look.accent)
            } compactTrailing: {
                SedutaClock(state: s, big: false).frame(width: 46)
            } minimal: {
                Image(systemName: s.restPaused != nil || s.restEnd.map { $0 > Date() } == true ? "timer" : Look.symbol).foregroundStyle(Look.accent)
            }
            .keylineTint(Look.accent)
        }
    }
}

/// Conto alla rovescia del recupero se c'è, altrimenti il tempo di seduta (fermo se in pausa).
struct SedutaClock: View {
    let state: SedutaAttributes.ContentState
    let big: Bool
    var body: some View {
        Group {
            if let left = state.restPaused {
                Text(clock(left)).foregroundStyle(.secondary)
            } else if let end = state.restEnd, end > Date() {
                Text(timerInterval: Date()...end, pauseTime: nil, countsDown: true, showsHours: false)
                    .foregroundStyle(Look.accent)
            } else if state.paused {
                Text(clock(state.pausedElapsed)).foregroundStyle(.secondary)
            } else {
                Text(state.elapsedStart, style: .timer)
            }
        }
        .font(big ? .title2.weight(.semibold) : .footnote.weight(.semibold))
        .monospacedDigit().multilineTextAlignment(.trailing).lineLimit(1)
        .accessibilityLabel(label)
    }
    private var label: LocalizedStringKey {
        if state.restPaused != nil { return "Recupero in pausa" }
        if let end = state.restEnd, end > Date() { return "Recupero" }
        return state.paused ? "Seduta in pausa" : "Durata della seduta"
    }
    private func clock(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }
}

struct SedutaProgress: View {
    let state: SedutaAttributes.ContentState
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let left = state.restPaused, state.restTotal > 0 {
                HStack {
                    Text("Recupero in pausa").font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(state.done) di \(state.total) serie").font(.footnote).foregroundStyle(.secondary)
                }
                ProgressView(value: Double(max(0, state.restTotal - left)), total: Double(state.restTotal)).tint(.secondary)
            } else if let end = state.restEnd, end > Date(), state.restTotal > 0 {
                HStack {
                    Text("Recupero").font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(state.done) di \(state.total) serie").font(.footnote).foregroundStyle(.secondary)
                }
                ProgressView(timerInterval: end.addingTimeInterval(-Double(state.restTotal))...end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                    .tint(Look.accent)
            } else {
                HStack {
                    Text(state.paused ? LocalizedStringKey("In pausa") : LocalizedStringKey("In corso")).font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(state.done) di \(state.total) serie").font(.footnote).foregroundStyle(.secondary)
                }
                ProgressView(value: Double(state.done), total: Double(max(state.total, 1))).tint(Look.accent)
            }
        }
    }
}

struct SedutaLockScreen: View {
    let state: SedutaAttributes.ContentState
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: Look.symbol).foregroundStyle(Look.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.exercise).font(.headline).lineLimit(1)
                    Text(state.setText).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                SedutaClock(state: state, big: true)
            }
            SedutaProgress(state: state)
        }
        .padding(16)
        .foregroundStyle(.white)
    }
}
