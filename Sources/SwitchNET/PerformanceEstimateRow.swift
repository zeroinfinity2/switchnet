#if os(macOS)
import SwiftUI
import SwitchNETCore

struct PerformanceEstimateRow: View {
    let candidate: Candidate
    let profiles: PerformanceProfiles
    let weakThreshold: Double
    let detailed: Bool

    var body: some View {
        let estimate = CandidatePerformance(candidate: candidate, profiles: profiles, at: .now)
        if detailed { details(estimate) } else { plain(estimate) }
    }

    private func plain(_ estimate: CandidatePerformance) -> some View {
        LabeledContent {
            Text(candidate.signal.rssi.map { "\(SignalQuality(rssi: $0, weakThreshold: weakThreshold).rawValue) signal" } ?? "Signal unknown")
        } label: {
            Text(candidate.network.name)
            if case .estimated(let potential, _) = estimate.wifiPotential {
                Text("Expected speed: \(potential.speedTitle)")
            } else {
                Text("Expected speed: not known yet")
            }
        }
    }

    private func details(_ estimate: CandidatePerformance) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(candidate.network.name)
                .fontWeight(.medium)
            if !capabilities.isEmpty {
                Text("Advertised: \(capabilities)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if case .measured(let rssi) = estimate.signalRSSI {
                Text("Scan RSSI: \(rssi) dBm")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if case .estimated(let potential, let confidence) = estimate.wifiPotential {
                Text("Estimated Wi-Fi potential: \(potential.rawValue) · \(confidence.rawValue)")
            } else {
                Text("Estimated Wi-Fi potential: Unknown")
            }
            if case .historical(let rate, let scope, let samples, let date) = estimate.priorPHYRate {
                Text("Historical PHY rate: \(rate.formatted(.number.precision(.fractionLength(0)))) Mbps · \(scope.rawValue) · \(samples) samples")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Last observed \(date.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Historical PHY rate: Unknown")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if case .unknown = estimate.internetThroughput {
                Text("Internet throughput: Unknown")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }
    private var capabilities: String {
        let signal = candidate.signal
        let phy = candidate.supportedPHYs.max { $0.rawValue < $1.rawValue }
        let details = [signal.band, signal.channel.map { "Ch \($0)" },
                       signal.channelWidthMHz.map { "\($0) MHz" }, phy?.label]
        return details.compactMap { $0 }.joined(separator: " · ")
    }
}
#endif
