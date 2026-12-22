#if os(macOS)
import AppKit
import SwiftUI
import SwitchNETCore

struct QuickLookPopover: View {
    let model: NetworkMonitor
    let settings: () -> Void
    let history: () -> Void
    let about: () -> Void
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    private var networkName: String {
        switch model.link.state {
        case .unavailable: "Wi-Fi unavailable"
        case .disabled: "Wi-Fi is off"
        case .disconnected: "Disconnected"
        case .connected: model.link.network?.name ?? "Wi-Fi connected"
        }
    }

    private var linkDetails: [String] {
        [model.onHotspot ? "Personal hotspot" : nil, model.link.signal.band, model.link.signal.channel.map { "Ch \($0)" },
         model.link.rate.map { "PHY \(Int($0)) Mbps" }].compactMap { $0 }
    }

    private var scanAvailable: Bool {
        model.authorized && !model.sleeping && !model.scanning
            && (model.link.state == .connected || model.link.state == .disconnected)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            connectionHeader
            Divider()
            if !model.authorized {
                locationPrompt
            } else {
                nearbyNetworks
            }
            Divider()
            latestDecision
            switchControl
            Divider()
            actions
        }
        .padding(14)
        .frame(width: 355)
    }

    private var connectionHeader: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("SwitchNET: Network Enhancement Tool")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(networkName)
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                    .help(networkName)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let rssi = model.link.signal.rssi, model.link.state == .connected {
                    signalIndicator(rssi)
                        .fixedSize()
                }
            }
            HStack(spacing: 6) {
                Text(modeBadge)
                    .accessibilityLabel("Switching mode: \(modeBadge)")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.tint.opacity(0.15), in: Capsule())
                Spacer(minLength: 0)
                pauseControl
                if model.mock {
                    Text("Simulation")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if !linkDetails.isEmpty {
                Text(linkDetails.joined(separator: "  ·  "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(linkDetails.joined(separator: ", ").replacingOccurrences(of: "Ch ", with: "Channel "))
            }
            if model.localNetwork.isDegraded {
                Label {
                    Text(model.localNetwork.label)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.subheadline)
                .help(model.localNetwork.explanation ?? "")
            }
        }
    }

    private func signalIndicator(_ rssi: Int) -> some View {
        let weak = Double(rssi) < model.policy.weakThreshold
        let color: Color = weak ? .orange : .accentColor
        return HStack(alignment: .bottom, spacing: 7) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array([-90, -78, -66, -54].enumerated()), id: \.offset) { index, threshold in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(rssi >= threshold ? color : Color.secondary.opacity(0.23))
                        .frame(width: 5, height: CGFloat(6 + index * 3))
                }
            }
            .padding(.bottom, 3)
            if weak, differentiateWithoutColor {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            Text("\(rssi) dBm")
                .font(.callout.weight(.semibold).monospacedDigit())
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(color.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(weak ? "Weak Wi-Fi signal" : "Wi-Fi signal")
        .accessibilityValue("\(rssi) dBm")
    }

    private var locationPrompt: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Wi-Fi identification", systemImage: "location")
                .font(.subheadline.weight(.semibold))
            Text("Allow Location Services to identify Wi-Fi networks on this Mac.")
                .foregroundStyle(.secondary)
                .font(.callout)
            Button(model.authorization == .notDetermined ? "Allow Wi-Fi Identification" : "Open Location Settings",
                   action: model.requestLocation)
        }
    }

    private var nearbyNetworks: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Saved nearby")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            if let error = model.scanError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            } else if model.known.isEmpty {
                Text(model.scanning ? "Looking for saved networks…" : "No saved alternatives to display.")
                    .foregroundStyle(.secondary)
            } else if model.known.count > 4 {
                ScrollView {
                    networkRows
                }
                .frame(height: 104)
            } else {
                networkRows
            }
        }
        .font(.callout)
    }

    private var networkRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.known, id: \.network) { item in
                HStack(spacing: 8) {
                    Image(systemName: item.isHotspot ? "personalhotspot" : "wifi")
                        .foregroundStyle(.secondary)
                        .help(item.isHotspot ? "Personal hotspot" : "")
                        .accessibilityLabel("Personal hotspot")
                        .accessibilityHidden(!item.isHotspot)
                    Text(item.network.name)
                        .lineLimit(1)
                        .help(item.network.name)
                    Spacer(minLength: 4)
                    Text(item.signal.rssi.map { "\($0) dBm" } ?? "Unavailable")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    if model.manualSwitchingEnabled, !model.mock, !model.associationRunning, !model.switchPending,
                       model.manualSwitchIneligibility(to: item.network) == nil {
                        Button("Switch") { model.switchNetwork(to: item.network) }
                            .controlSize(.small)
                            .help("Join \(item.network.name) using its SwitchNET stored copy")
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var latestDecision: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: decisionSymbol)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text(model.decision.explanation)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 7))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Latest decision. \(model.decision.explanation)")
    }

    private var recommendedNetwork: NetworkID? {
        if case .recommend(let network, _, _) = model.decision { network } else { nil }
    }

    private var modeBadge: String {
        guard !model.mock else { return "Monitor Only" }
        if model.switchingMode != .monitorOnly { return model.isPaused ? "\(model.switchingMode.rawValue) · Paused" : model.switchingMode.rawValue }
        return model.manualSwitchingEnabled ? "Manual switching" : "Monitor Only"
    }

    @ViewBuilder private var pauseControl: some View {
        if model.switchingMode != .monitorOnly, !model.mock {
            if model.isPaused {
                Button("Resume") { model.resumeAutomaticSwitching() }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
            } else {
                Menu("Pause") {
                    Button("For 15 minutes") { model.pauseAutomaticSwitching(for: 15 * 60) }
                    Button("For 1 hour") { model.pauseAutomaticSwitching(for: 60 * 60) }
                    Button("For 4 hours") { model.pauseAutomaticSwitching(for: 4 * 60 * 60) }
                    Button("Until I resume") { model.pauseAutomaticSwitching(for: nil) }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .controlSize(.small)
            }
        }
    }

    /// macOS lists a sleeping phone hotspot there and can wake it over Bluetooth; apps cannot.
    private var wifiSettingsButton: some View {
        Button("Open Wi-Fi Settings") {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.wifi-settings-extension")!)
        }
        .controlSize(.small)
        .help("Choose your phone under Personal Hotspot to wake it and connect.")
    }

    @ViewBuilder private var switchControl: some View {
        if model.associationRunning || model.switchPending {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Switching… Monitoring is paused.").font(.callout)
            }
        } else if let result = model.manualSwitchResult {
            Label {
                Text(result.message).foregroundStyle(result.succeeded ? .secondary : .primary)
            } icon: {
                // Orange text is too faint on light backgrounds; tint only the symbol.
                Image(systemName: result.succeeded ? "checkmark.circle" : "exclamationmark.triangle.fill")
                    .foregroundStyle(result.succeeded ? Color.secondary : Color.orange)
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            if result.hotspot, !result.succeeded { wifiSettingsButton }
        } else if let hotspot = model.hotspotOffer {
            VStack(alignment: .leading, spacing: 6) {
                Label("Join personal hotspot \(hotspot.name)? It uses cellular data.", systemImage: "personalhotspot")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                if let reason = model.hotspotOfferIneligibility(hotspot) {
                    Text(reason.rawValue).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Not now") { model.declineHotspotOffer() }
                        .controlSize(.small)
                } else {
                    HStack {
                        Button("Switch") { model.acceptHotspotOffer() }
                            .keyboardShortcut(.defaultAction)
                        Button("Not now") { model.declineHotspotOffer() }
                    }
                    .controlSize(.small)
                }
            }
        } else if let network = recommendedNetwork, !model.mock, model.manualSwitchingEnabled || model.automaticHold != nil {
            VStack(alignment: .leading, spacing: 4) {
                if let hold = model.automaticHold, !(model.manualSwitchingEnabled && hold.isIneligible) {
                    Text(hold.explanation).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.manualSwitchingEnabled {
                    if let reason = model.manualSwitchIneligibility(to: network) {
                        Text(reason.rawValue).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Button("Switch to \(network.name)") { model.switchNetwork(to: network) }
                            .help("Joins this network once using its SwitchNET stored copy. If it fails, your Mac goes back to the current network.")
                        if !model.canRestoreCurrentNetwork {
                            Text("The current network's password isn't saved in SwitchNET. If the switch fails, macOS reconnects you, which can take up to a minute.")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        } else if model.link.state == .disconnected, model.known.isEmpty, !model.mock {
            VStack(alignment: .leading, spacing: 4) {
                Text("No saved network is visible. A phone hotspot that stopped broadcasting appears in Wi-Fi Settings.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                wifiSettingsButton
            }
        }
    }

    private var decisionSymbol: String {
        switch model.decision {
        case .recommend: "info.circle.fill"
        case .evaluating: "waveform.path"
        case .stay, .waiting: "info.circle"
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Button(action: model.scanNow) {
                    Label(model.scanning ? "Scanning…" : "Scan Now", systemImage: "arrow.clockwise")
                }
                .disabled(!scanAvailable)
                Divider().frame(height: 15)
                Button(action: history) {
                    Label("History", systemImage: "clock")
                }
            }
            Divider()
            // Plain text at the bottom, as in macOS's own menu bar extras ("Wi-Fi Settings…").
            HStack {
                Button("SwitchNET Settings…", action: settings)
                    .keyboardShortcut(",")
                Spacer(minLength: 0)
                Menu {
                    Button("About SwitchNET", action: about)
                    Divider()
                    Button("Quit SwitchNET") { NSApp.terminate(nil) }
                        .keyboardShortcut("q")
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .accessibilityLabel("More actions")
                }
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
        .font(.callout)
        .buttonStyle(.borderless)
        .padding(.horizontal, 1)
    }
}
#endif
