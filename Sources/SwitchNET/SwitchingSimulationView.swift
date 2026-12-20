#if os(macOS)
import SwiftUI
import SwitchNETCore

/// Owns only a synthetic session, independently of NetworkMonitor and host providers.
struct SwitchingSimulationView: View {
    private enum Scenario: String, CaseIterable, Identifiable {
        case success = "Successful switch"
        case associationFailure = "Association fails"
        case localFailure = "Local connectivity fails"
        case endpointFailure = "Internet endpoint unavailable"
        case restorationFailure = "Restoration fails"
        var id: Self { self }

        var conditions: SimulatedSwitchingSession.Conditions {
            var conditions = SimulatedSwitchingSession.Conditions()
            conditions.stepDelay = .milliseconds(200)
            switch self {
            case .success: break
            case .associationFailure: conditions.associationSucceeds = false
            case .localFailure: conditions.localConnectivityWorks = false
            case .endpointFailure: conditions.internet = .unavailable
            case .restorationFailure:
                conditions.localConnectivityWorks = false
                conditions.restorationWorks = false
            }
            return conditions
        }
    }

    @State private var scenario = Scenario.success
    @State private var task: Task<Void, Never>?
    @State private var result: SimulatedSwitchingSession.Result?
    @State private var finalNetwork: String?

    var body: some View {
        Section("Switching simulator") {
            Text("Try a transaction using fictional networks. Your Wi-Fi connection and monitoring settings stay unchanged.")
                .foregroundStyle(.secondary)
            Picker("Scenario", selection: $scenario) {
                ForEach(Scenario.allCases) { Text($0.rawValue).tag($0) }
            }
            .disabled(task != nil)
            .onChange(of: scenario) {
                result = nil
                finalNetwork = nil
            }
            HStack {
                Button(task == nil ? "Run Simulation" : "Simulating…", action: run)
                    .disabled(task != nil)
                if task != nil {
                    Button("Cancel") { task?.cancel() }
                }
            }
            if let result {
                Text(summary(result.outcome)).font(.headline)
                LabeledContent("Simulated connection", value: finalNetwork ?? "Disconnected")
                DisclosureGroup("Transaction steps") {
                    ForEach(Array(result.events.enumerated()), id: \.offset) { index, event in
                        Text("\(index + 1). \(description(event))")
                            .font(.callout)
                    }
                }
            }
        }
        .onDisappear { task?.cancel() }
    }

    private func run() {
        guard task == nil else { return }
        result = nil
        finalNetwork = nil
        let conditions = scenario.conditions
        task = Task { @MainActor in
            let previous = NetworkID(ssid: Data("Demo Home".utf8), security: 4)
            let candidate = NetworkID(ssid: Data("Demo Alternative".utf8), security: 4)
            let session = SimulatedSwitchingSession(currentNetwork: previous)
            let outcome = await session.switchNetwork(to: candidate, known: [previous, candidate],
                                                     policy: SwitchingPolicy(), vpnStatus: .notDetected,
                                                     conditions: conditions)
            finalNetwork = await session.currentNetwork?.name
            result = outcome
            task = nil
        }
    }

    private func summary(_ outcome: SimulatedSwitchingSession.Outcome) -> String {
        switch outcome {
        case .accepted(.available): "Simulated switch accepted"
        case .accepted(.unavailable): "Local connection accepted; internet endpoint unavailable"
        case .accepted(.unknown): "Local connection accepted; internet status unknown"
        case let .failed(failure, recovery): "\(description(failure)). \(description(recovery))."
        case .rejected: "Candidate rejected"
        case .supersededByUser: "Manual change preserved"
        case .busy: "Another transaction is running"
        }
    }

    private func description(_ failure: SimulatedSwitchingSession.Failure) -> String {
        switch failure {
        case .association: "Association failed"
        case .associationVerification: "Association could not be verified"
        case .localConnectivity: "Local connectivity failed"
        case .cancelled: "Simulation cancelled"
        }
    }

    private func description(_ recovery: SimulatedSwitchingSession.Recovery) -> String {
        switch recovery {
        case .restored: "Previous connection restored"
        case .previousConnectionRetained: "Previous connection retained"
        case .noPreviousConnection: "No previous connection to restore"
        case .previousNetworkUnavailable: "Previous network unavailable"
        case .restorationFailed: "Restoration failed"
        }
    }

    private func description(_ event: SimulatedSwitchingSession.Event) -> String {
        switch event {
        case .recordedPreviousConnection: "Recorded previous connection"
        case .validatedCandidate: "Validated candidate"
        case .requestedAssociation: "Requested association"
        case .verifiedAssociation: "Verified association"
        case .verifiedLocalConnectivity: "Verified local connectivity"
        case .checkedInternet(.available): "Internet check succeeded"
        case .checkedInternet(.unavailable): "Internet endpoint unavailable"
        case .checkedInternet(.unknown): "Internet status unknown"
        case .requestedRestoration: "Requested previous connection"
        case .restoredPreviousConnection: "Restored previous connection"
        case .accepted: "Accepted new connection"
        case .userChangedConnection: "User changed connection"
        }
    }
}
#endif
