#if os(macOS)
import AppKit
import SwiftUI
import SwitchNETCore

struct QuickLookPopover: View {
    let model: NetworkMonitor
    let settings: () -> Void
    let showPane: (SettingsPane) -> Void
    let addPassword: (NetworkID) -> Void
    let history: () -> Void
    let about: () -> Void
    /// Shows the measurements behind the words.
    @AppStorage("developerMode") private var developerMode = false
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    private var networkName: String {
        switch model.link.state {
        case .unavailable: "Wi-Fi isn’t available"
        case .disabled: "Wi-Fi is off"
        case .disconnected: "Not connected"
        case .connected: model.link.network?.name ?? "Wi-Fi connected"
        }
    }

    private var linkDetails: [String] {
        guard developerMode else { return model.onHotspot ? ["Personal hotspot · uses cellular data"] : [] }
        return [model.onHotspot ? "Personal hotspot" : nil, model.link.signal.band, model.link.signal.channel.map { "Ch \($0)" },
         model.link.rate.map { "PHY \(Int($0)) Mbps" }].compactMap { $0 }
    }

    private var scanAvailable: Bool {
        model.authorized && !model.sleeping && !model.scanning
            && (model.link.state == .connected || model.link.state == .disconnected)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            connectionHeader
            if model.authorized {
                // Don't praise a connection the warning above says isn't working.
                if !model.localNetwork.isDegraded || recommendedNetwork != nil { latestDecision }
                switchControl
                Divider()
                nearbyNetworks
            } else {
                Divider()
                locationPrompt
            }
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
                    signalBadge(rssi)
                        .fixedSize()
                }
            }
            if let rssi = model.link.signal.rssi, model.link.state == .connected {
                SignalLevelMeter(rssi: rssi, weakThreshold: model.policy.weakThreshold)
                    // Another network's signal isn't a rise or fall of this one.
                    .id(model.link.network)
                    .padding(.vertical, 3)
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
                    Text("Demo")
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
                    Text(model.localNetwork.explanation ?? model.localNetwork.title)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.subheadline)
                .help(model.localNetwork.label)
            }
        }
    }

    private func signalBadge(_ rssi: Int) -> some View {
        let quality = SignalQuality(rssi: rssi, weakThreshold: model.policy.weakThreshold)
        return HStack(spacing: 5) {
            if quality == .weak || quality == .veryWeak, differentiateWithoutColor {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(quality.color)
            }
            Text(signalText(rssi))
                .font(.callout.weight(.semibold).monospacedDigit())
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(quality.color.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
        }
        .accessibilityElement(children: .ignore)
        .help("Signal strength: \(rssi) dBm")
        .accessibilityLabel("Wi-Fi signal")
        .accessibilityValue(signalText(rssi))
    }

    private func signalText(_ rssi: Int) -> String {
        developerMode ? "\(rssi) dBm" : SignalQuality(rssi: rssi, weakThreshold: model.policy.weakThreshold).rawValue
    }

    private var locationPrompt: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("One step to get started")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text("SwitchNET needs to see the names of your Wi-Fi networks. macOS only allows that through Location Services. SwitchNET doesn’t collect your location.")
                .foregroundStyle(.secondary)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            if model.authorization != .notDetermined {
                Text("Turn on SwitchNET in the list that opens.")
                    .font(.callout)
            }
            Button(model.authorization == .notDetermined ? "Allow Access…" : "Open Location Settings",
                   action: model.requestLocation)
                .buttonStyle(.borderedProminent)
        }
    }

    private var nearbyNetworks: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Your other networks nearby")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            if let error = model.scanError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            } else if model.known.isEmpty {
                Text(model.scanning ? "Looking for your networks…" : "None in range right now.")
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
                    Text(item.signal.rssi.map(signalText) ?? "Unknown")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    rowAction(for: item.network)
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .contain)
            }
        }
    }

    @ViewBuilder private func rowAction(for network: NetworkID) -> some View {
        if model.manualSwitchingEnabled, !model.mock, !model.associationRunning, !model.switchPending {
            switch model.manualSwitchIneligibility(to: network) {
            case nil:
                Button("Switch") { model.switchNetwork(to: network) }
                    .controlSize(.small)
                    .help("Switch to \(network.name)")
                    .accessibilityLabel("Switch to \(network.name)")
            case .candidateCopy:
                Button("Add Password…") { addPassword(network) }
                    .controlSize(.small)
                    .help("SwitchNET needs this network’s password before it can switch to it.")
                    .accessibilityLabel("Add password for \(network.name)")
            case let reason?:
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                    .help(reason.rawValue)
                    .accessibilityLabel(reason.rawValue)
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
        .accessibilityLabel(model.decision.explanation)
    }

    private var recommendedNetwork: NetworkID? {
        if case .recommend(let network, _, _) = model.decision { network } else { nil }
    }

    private var modeBadge: String {
        guard !model.mock else { return SwitchingMode.monitorOnly.rawValue }
        if model.switchingMode != .monitorOnly { return model.isPaused ? "\(model.switchingMode.rawValue) · Paused" : model.switchingMode.rawValue }
        return SwitchingMode.monitorOnly.rawValue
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
                Text("Switching networks…").font(.callout)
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
            if result.wrongPassword {
                Button("Change Password…") { addPassword(result.candidate) }
                    .controlSize(.small)
            } else if result.hotspot, !result.succeeded {
                wifiSettingsButton
            }
        } else if let hotspot = model.hotspotOffer {
            VStack(alignment: .leading, spacing: 6) {
                Label("Use \(hotspot.name)’s hotspot? It uses cellular data.", systemImage: "personalhotspot")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                if let reason = model.hotspotOfferIneligibility(hotspot) {
                    Text(reason.rawValue).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        passwordButton(for: reason, candidate: hotspot)
                        Button("Not Now") { model.declineHotspotOffer() }
                    }
                    .controlSize(.small)
                } else {
                    HStack {
                        Button("Switch") { model.acceptHotspotOffer() }
                            .keyboardShortcut(.defaultAction)
                        Button("Not Now") { model.declineHotspotOffer() }
                    }
                    .controlSize(.small)
                }
            }
        } else if let network = recommendedNetwork, !model.mock {
            VStack(alignment: .leading, spacing: 4) {
                if let hold = model.automaticHold, !(model.manualSwitchingEnabled && hold.isIneligible) {
                    Text(hold.explanation).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if case .ineligible(let reason) = hold { passwordButton(for: reason, candidate: network) }
                } else if !model.manualSwitchingEnabled, model.switchingMode == .monitorOnly {
                    Text("Choose it from the macOS Wi-Fi menu, or let SwitchNET do it.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Set Up Switching…") { showPane(.switching) }
                        .controlSize(.small)
                }
                if model.manualSwitchingEnabled {
                    if let reason = model.manualSwitchIneligibility(to: network) {
                        Text(reason.rawValue).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        passwordButton(for: reason, candidate: network)
                    } else {
                        Button("Switch to \(network.name)") { model.switchNetwork(to: network) }
                            .buttonStyle(.borderedProminent)
                            .help(model.link.network == nil ? "" : "If this doesn’t work, your Mac goes back to the current network.")
                        if model.link.network != nil, !model.canRestoreCurrentNetwork {
                            Text("If this doesn’t work, going back to your current network can take up to a minute.")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        } else if model.link.state == .disconnected, model.known.isEmpty, !model.mock {
            VStack(alignment: .leading, spacing: 4) {
                Text("To use your phone’s hotspot, choose it in Wi-Fi Settings.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                wifiSettingsButton
            }
        }
    }

    /// Leads from "you need a password" straight to entering it.
    @ViewBuilder private func passwordButton(for reason: ManualSwitching.Ineligible, candidate: NetworkID) -> some View {
        let network: NetworkID? = switch reason {
        case .candidateCopy: candidate
        case .previousCopy: model.link.network
        default: nil
        }
        if let network {
            Button("Add Password…") { addPassword(network) }
                .controlSize(.small)
        } else if reason == .permission {
            Button("Open Passwords…") { showPane(.passwords) }
                .controlSize(.small)
        }
    }

    private var decisionSymbol: String {
        switch model.decision {
        case .recommend: "star.fill"
        case .evaluating: "hourglass"
        case .stay: goodConnection ? "checkmark.circle.fill" : "info.circle"
        case .waiting: "info.circle"
        }
    }

    private var goodConnection: Bool {
        model.link.state == .connected && !model.localNetwork.isDegraded
            && model.link.signal.rssi.map { Double($0) >= model.policy.weakThreshold } ?? false
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Button(action: model.scanNow) {
                    Label(model.scanning ? "Looking…" : "Look Again", systemImage: "arrow.clockwise")
                }
                .disabled(!scanAvailable)
                .help("Look for nearby networks now")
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

/// A level meter like a stereo's. It moves only when the measured signal does.
private struct SignalLevelMeter: View {
    let rssi: Int
    let weakThreshold: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0 ..< SignalMeter.segments, id: \.self) { segment in
                let lit = segment < SignalMeter.lit(rssi: rssi)
                RoundedRectangle(cornerRadius: 1)
                    .fill(lit ? SignalMeter.quality(segment: segment, rssi: rssi, weakThreshold: weakThreshold).color
                        : Color.secondary.opacity(0.23))
                    .animation(reduceMotion ? nil : lit ? .easeOut(duration: 0.3) : Self.fall, value: lit)
            }
        }
        .frame(height: 12)
        .help("Signal strength")
        // The word beside the network name already says this.
        .accessibilityHidden(true)
    }

    /// Dims at once, then fades slowly, so a drop leaves a short trail. Ends before the next reading.
    private static let fall = Animation.timingCurve(0.1, 0.6, 0.4, 1, duration: 4)
}

private extension SignalQuality {
    var color: Color {
        switch self {
        case .strong, .good: .green
        case .weak: .orange
        case .veryWeak: .red
        }
    }
}
#endif
