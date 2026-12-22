#if os(macOS)
import SwiftUI
import SwitchNETCore

/// One foreground hardware association with separate confirmation. Nothing here runs automatically.
struct AssociationExperimentView: View {
    let model: NetworkMonitor
    @State private var candidate: NetworkID?
    @State private var source: AssociationCredentialSource = .systemManaged
    @State private var confirming = false
    @State private var stopRequested = false
    @State private var record: Record?
    @State private var notReady: [AssociationPreflight.Issue]?

    private struct Record {
        let previous: String
        let candidate: String
        let result: AssociationExperiment.Result
    }

    var body: some View {
        Section("One-shot association experiment") {
            Text("Joins one saved network you choose, once, to collect hardware evidence. If the join, connection check or local IP check fails, SwitchNET tries once to rejoin your current network, or lets macOS reconnect if its password isn't saved in SwitchNET. Keep a backup connection ready, and know how to pick a network in Control Center.")
                .foregroundStyle(.secondary)
            if model.mock {
                Text("Available during live monitoring only.").foregroundStyle(.secondary)
            } else {
                Picker("Candidate", selection: $candidate) {
                    Text("Choose a network").tag(Optional<NetworkID>.none)
                    ForEach(alternatives, id: \.self) { Text("\($0.name) · \(MacOSSavedCredentialProbe.securityLabel($0))").tag(Optional($0)) }
                }
                .disabled(model.associationRunning)
                Picker("Credential", selection: $source) {
                    ForEach(AssociationCredentialSource.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .disabled(model.associationRunning)
                Text(sourceExplanation).foregroundStyle(.secondary)
                if model.associationRunning {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(stopRequested ? "Stopping after the current macOS call returns…" : "Running. Monitoring is paused.")
                    }
                    Button("Stop") {
                        stopRequested = true
                        model.stopAssociationExperiment()
                    }
                    .disabled(stopRequested)
                } else {
                    Button("Join Candidate…") { confirming = true }
                        .disabled(candidate == nil || model.link.network == nil || model.sleeping)
                }
                if let notReady {
                    Text(notReady.isEmpty ? "Monitoring is busy. Try again in a moment." : "Readiness check failed, so nothing was joined:")
                        .font(.headline)
                    ForEach(notReady, id: \.self) { Label($0.rawValue, systemImage: "exclamationmark.circle").font(.callout) }
                }
                if let record { result(record) }
            }
        }
        .confirmationDialog(confirmationTitle, isPresented: $confirming, titleVisibility: .visible) {
            Button("Join \(candidate?.name ?? "Candidate")", role: .destructive, action: run)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your Mac will leave \(model.link.network?.name ?? "the current network"). SwitchNET first rechecks readiness, then joins once. macOS may ask for an administrator password. Automatic switching stays off.")
        }
        .onChange(of: candidate) { notReady = nil }
    }

    private var alternatives: [NetworkID] {
        model.savedProfiles.filter { $0 != model.link.network }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var sourceExplanation: String {
        switch source {
        case .systemManaged: "Sends no password, to test whether macOS reuses the network's saved password."
        case .storedCopy: "Uses the copy you imported under Per-network credential storage. The password is never shown or logged."
        }
    }

    private var confirmationTitle: String {
        "Join \(candidate?.name ?? "the candidate") using the \(source.rawValue)?"
    }

    @ViewBuilder private func result(_ record: Record) -> some View {
        Text(AssociationExperimentText.outcome(record.result.outcome).prefix(1).uppercased()
             + AssociationExperimentText.outcome(record.result.outcome).dropFirst() + ".")
            .font(.headline)
        ForEach(Array(record.result.steps.enumerated()), id: \.offset) { _, step in
            Text(AssociationExperimentText.step(step, previous: record.previous, candidate: record.candidate))
                .font(.callout)
        }
        if needsManualRecovery(record.result.outcome) {
            Label("To reconnect yourself, choose \(record.previous) from Wi-Fi in Control Center or System Settings.",
                  systemImage: "wifi.exclamationmark")
                .foregroundStyle(.orange)
        }
        Text("This result is not saved. Note the outcome, any macOS prompts and the error code for the test record.")
            .foregroundStyle(.secondary)
    }

    private func needsManualRecovery(_ outcome: AssociationExperiment.Outcome) -> Bool {
        switch outcome {
        case .failed(_, .restorationFailed), .failed(_, .notAttempted), .failed(_, .leftOnCandidate), .failed(_, .notReconnected): true
        default: false
        }
    }

    private func run() {
        guard let candidate, let previous = model.link.network else { return }
        record = nil
        notReady = nil
        stopRequested = false
        let source = source
        Task { @MainActor in
            switch await model.runAssociationExperiment(candidate: candidate, source: source) {
            case .notReady(let report):
                notReady = report?.issues ?? []
            case .finished(let result):
                record = Record(previous: previous.name, candidate: candidate.name, result: result)
            }
            stopRequested = false
        }
    }
}
#endif
