#if os(macOS)
import CoreWLAN
import SwiftUI
import SwitchNETCore

struct AssociationPreflightView: View {
    let model: NetworkMonitor
    @State private var candidate: NetworkID?
    @State private var report: AssociationPreflight?
    @State private var task: Task<Void, Never>?
    @State private var status: String?

    var body: some View {
        Section("Controlled association readiness") {
            Text("Inspect the current connection and a saved alternative for a future hardware test. This check scans Wi-Fi and reads administration policy. It does not access passwords or join a network.")
                .foregroundStyle(.secondary)
            if model.mock {
                Text("Available during live monitoring. Use the switching simulator below for fictional networks.")
                    .foregroundStyle(.secondary)
            } else {
                Picker("Saved alternative", selection: $candidate) {
                    Text("Choose a network").tag(Optional<NetworkID>.none)
                    ForEach(alternatives, id: \.self) { network in
                        Text("\(network.name) · \(network.securityLabel)").tag(Optional(network))
                    }
                }
                .disabled(task != nil)
                Button(task == nil ? "Check Readiness" : "Inspecting…", action: inspect)
                    .disabled(candidate == nil || task != nil || model.scanning || model.sleeping)
                if let status { Text(status).foregroundStyle(.secondary) }
                if let report {
                    Text(report.issues.isEmpty ? "Observation checks passed" : "Hardware test needs preparation")
                        .font(.headline)
                    Text(report.observedAt, format: .dateTime.hour().minute().second())
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(report.issues, id: \.self) { issue in
                        Label(issue.rawValue, systemImage: "exclamationmark.circle")
                            .font(.callout)
                    }
                    if let note = report.candidateScanNote {
                        Text(note).font(.callout)
                    }
                    if report.issues.contains(.securityScope) {
                        if let current = model.link.network {
                            Text("Current network: \(current.securityLabel)").font(.callout)
                        }
                        if let candidate {
                            Text("Candidate: \(candidate.securityLabel)").font(.callout)
                        }
                    }
                    Text("Credential reuse, authorization prompts and hardware rollback remain unverified. This result does not enable switching. Recheck before planning a test.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: candidate) { clear() }
        .onChange(of: model.policy) { clear() }
        .onChange(of: model.link.network) { clear() }
        .onChange(of: model.link.bssid) { clear() }
        .onChange(of: model.vpnStatus) { clear() }
        .onChange(of: model.authorization) { clear() }
        .onChange(of: model.sleeping) { clear() }
        .onDisappear { clear() }
        .task(id: report?.observedAt) {
            guard report != nil else { return }
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            report = nil
            status = "Inspection expired. Check again before planning a hardware test."
        }
    }

    private var alternatives: [NetworkID] {
        model.savedProfiles.filter { $0 != model.link.network }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func clear() {
        task?.cancel()
        report = nil
        status = nil
    }

    private func inspect() {
        guard task == nil, let candidate else { return }
        report = nil
        status = nil
        task = Task { @MainActor in
            let result = await model.associationPreflight(candidate: candidate)
            if !Task.isCancelled {
                report = result
                if result == nil { status = "Monitoring state changed or is busy. Try the check again." }
            }
            task = nil
        }
    }
}

extension NetworkID {
    var securityLabel: String {
        switch CWSecurity(rawValue: security) {
        case .wpaPersonal: "WPA Personal"
        case .wpaPersonalMixed: "WPA/WPA2 Personal"
        case .wpa2Personal: "WPA2 Personal"
        case .personal: "Personal family"
        case .wpa3Personal: "WPA3 Personal"
        case .wpa3Transition: "WPA2/WPA3 Personal"
        default: "Security \(security)"
        }
    }
}
#endif
