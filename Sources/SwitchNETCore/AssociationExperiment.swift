import Foundation

/// Which credential the one-shot hardware experiment hands to the association call.
public enum AssociationCredentialSource: String, CaseIterable, Sendable {
    /// Pass no password, to learn whether macOS reuses its saved credential.
    case systemManaged = "macOS saved password"
    /// Read the SwitchNET Keychain copy the user imported for that network.
    case storedCopy = "SwitchNET stored copy"
}

/// The result of one association call, without credential material.
public enum AssociationAttempt: Equatable, Sendable {
    case requested
    case networkNotFound
    case storedCopyUnavailable(Int32?)
    case failed(domain: String, code: Int)
}

/// Host access for the experiment. The macOS adapter blocks a worker queue; tests use a script.
public protocol AssociationController: Sendable {
    func associate(to network: NetworkID, using source: AssociationCredentialSource) async -> AssociationAttempt
    func link() async -> Link
    func localNetwork() async -> LocalNetworkStatus
    /// Turns Wi-Fi off and on so macOS picks a saved network again. False if Wi-Fi could not be restarted.
    func restartWiFi() async -> Bool
}

/// Runs a single foreground association to an approved candidate and, if the candidate is not
/// verified, tries the approved previous network once, or lets macOS reconnect when SwitchNET has no
/// password for it. It never retries unattended and never
/// restores over a network the user chose.
public actor AssociationExperiment {
    public enum Failure: Equatable, Sendable {
        case association(AssociationAttempt)
        case verification
        case localConfiguration(LocalNetworkStatus.State)
        case stopped
        case guardrail
    }

    public enum Recovery: Equatable, Sendable {
        case restored, previousConnectionRetained, restorationFailed(AssociationAttempt), notAttempted
        /// macOS connected to the candidate instead of the previous network.
        case leftOnCandidate
        /// macOS did not reconnect to any network in time.
        case notReconnected
    }

    public enum Outcome: Equatable, Sendable {
        case accepted(bssid: String?, local: LocalNetworkStatus)
        case failed(Failure, Recovery)
        case supersededByUser
        case connectionChanged
        case busy
    }

    public enum Step: Equatable, Sendable {
        case confirmedPreviousConnection
        /// No network was connected, so there is nothing to restore if the join fails.
        case confirmedNoConnection
        case requestedAssociation(AssociationCredentialSource)
        case associationReturned(AssociationAttempt, milliseconds: Int)
        case verifiedAssociation(bssid: String?)
        case verifiedLocalConfiguration(LocalNetworkStatus)
        case requestedRestoration(AssociationCredentialSource)
        case restorationReturned(AssociationAttempt, milliseconds: Int)
        case verifiedRestoration
        /// No stored copy exists for the previous network, so SwitchNET leaves reconnecting to macOS.
        case waitingForMacOS
        case restartedWiFi
        case userChangedConnection
        case guardrailTripped
        case stopRequested
        /// macOS reported the interface busy; SwitchNET waited and called again.
        case interfaceBusyRetry(Int)
    }

    public struct Result: Equatable, Sendable {
        public let outcome: Outcome
        public let steps: [Step]
    }

    public struct Timing: Sendable {
        public var verification: Duration = .seconds(15)
        public var localConfiguration: Duration = .seconds(20)
        public var poll: Duration = .milliseconds(500)
        /// How long macOS gets to reconnect by itself after a failed join drops the link. It took 2 seconds when measured.
        public var reconnection: Duration = .seconds(15)
        /// How long macOS gets to reconnect after a Wi-Fi restart.
        public var restart: Duration = .seconds(30)
        /// Waits before each retry of a join that macOS rejected as busy (EBUSY).
        public var busyRetries: [Duration] = [.seconds(2), .seconds(4)]
        public init() {}
    }

    private let controller: any AssociationController
    private let timing: Timing
    private var running = false
    private var stopRequested = false

    public init(controller: any AssociationController, timing: Timing = Timing()) {
        self.controller = controller
        self.timing = timing
    }

    /// Takes effect after the current OS call returns; a blocking association cannot be interrupted.
    public func requestStop() { if running { stopRequested = true } }

    /// - Parameter guardrails: Returns false after sleep, permission, VPN or monitoring changes.
    /// - Parameter previous: nil joins from a disconnected state, with no restoration.
    /// - Parameter restorationSource: nil leaves reconnecting to macOS. A join without a password fails with -3900.
    public func run(previous: NetworkID?, candidate: NetworkID, source: AssociationCredentialSource,
                    restorationSource: AssociationCredentialSource?,
                    guardrails: @escaping @Sendable () async -> Bool) async -> Result {
        guard !running else { return Result(outcome: .busy, steps: []) }
        running = true
        stopRequested = false
        defer { running = false }
        var steps: [Step] = []

        guard await controller.link().network == previous else {
            return Result(outcome: .connectionChanged, steps: steps)
        }
        steps.append(previous == nil ? .confirmedNoConnection : .confirmedPreviousConnection)
        let allowed = Set([candidate] + (previous.map { [$0] } ?? []))
        guard await guardrails() else {
            return Result(outcome: .failed(.guardrail, .notAttempted), steps: steps + [.guardrailTripped])
        }

        steps.append(.requestedAssociation(source))
        let attempt = await associate(candidate, using: source, steps: &steps, returned: Step.associationReturned)

        // Guardrails after the blocking call: do not restore into a changed environment.
        guard await guardrails() else {
            return Result(outcome: .failed(.guardrail, .notAttempted), steps: steps + [.guardrailTripped])
        }
        guard attempt == .requested else {
            return await recover(.association(attempt), previous: previous, candidate: candidate,
                                 restorationSource: restorationSource, guardrails: guardrails, steps: steps)
        }
        if stopRequested {
            return await recover(.stopped, previous: previous, candidate: candidate,
                                 restorationSource: restorationSource, guardrails: guardrails, steps: steps + [.stopRequested])
        }

        switch await waitForNetwork(candidate, allowed: allowed) {
        case .reached(let link):
            steps.append(.verifiedAssociation(bssid: link.bssid))
        case .userChanged:
            return Result(outcome: .supersededByUser, steps: steps + [.userChangedConnection])
        case .timedOut:
            return await recover(.verification, previous: previous, candidate: candidate,
                                 restorationSource: restorationSource, guardrails: guardrails, steps: steps)
        }

        let bssid = await controller.link().bssid
        let deadline = ContinuousClock.now + timing.localConfiguration
        var local = await controller.localNetwork()
        while local.state != .configured, ContinuousClock.now < deadline {
            try? await Task.sleep(for: timing.poll)
            guard await guardrails() else {
                return Result(outcome: .failed(.guardrail, .notAttempted), steps: steps + [.guardrailTripped])
            }
            if let current = await controller.link().network, current != candidate {
                return Result(outcome: .supersededByUser, steps: steps + [.userChangedConnection])
            }
            local = await controller.localNetwork()
        }
        guard local.state == .configured else {
            return await recover(.localConfiguration(local.state), previous: previous, candidate: candidate,
                                 restorationSource: restorationSource, guardrails: guardrails, steps: steps)
        }
        steps.append(.verifiedLocalConfiguration(local))
        return Result(outcome: .accepted(bssid: bssid, local: local), steps: steps)
    }

    /// One user-confirmed join, retried only while macOS reports the interface busy, which it
    /// can do right after a scan. Stops retrying when the connection changes or a stop is requested.
    private func associate(_ network: NetworkID, using source: AssociationCredentialSource, steps: inout [Step],
                           returned: (AssociationAttempt, Int) -> Step) async -> AssociationAttempt {
        var started = ContinuousClock.now
        var attempt = await controller.associate(to: network, using: source)
        steps.append(returned(attempt, Self.milliseconds(since: started)))
        for (index, delay) in timing.busyRetries.enumerated() where attempt == Self.interfaceBusy {
            guard !stopRequested else { break }
            try? await Task.sleep(for: delay)
            guard !stopRequested, await controller.link().network != network else { break }
            steps.append(.interfaceBusyRetry(index + 1))
            started = ContinuousClock.now
            attempt = await controller.associate(to: network, using: source)
            steps.append(returned(attempt, Self.milliseconds(since: started)))
        }
        return attempt
    }

    static let interfaceBusy = AssociationAttempt.failed(domain: NSPOSIXErrorDomain, code: Int(EBUSY))

    private enum Wait { case reached(Link), userChanged, timedOut }

    private func waitForNetwork(_ target: NetworkID, allowed: Set<NetworkID>, timeout: Duration? = nil) async -> Wait {
        let deadline = ContinuousClock.now + (timeout ?? timing.verification)
        while true {
            let link = await controller.link()
            if link.network == target { return .reached(link) }
            if let network = link.network, !allowed.contains(network) { return .userChanged }
            guard ContinuousClock.now < deadline else { return .timedOut }
            try? await Task.sleep(for: timing.poll)
        }
    }

    private func recover(_ failure: Failure, previous: NetworkID?, candidate: NetworkID,
                         restorationSource: AssociationCredentialSource?,
                         guardrails: @Sendable () async -> Bool, steps: [Step]) async -> Result {
        var steps = steps
        let current = await controller.link().network
        guard let previous else {
            if let current, current != candidate {
                return Result(outcome: .supersededByUser, steps: steps + [.userChangedConnection])
            }
            return Result(outcome: .failed(failure, .notAttempted), steps: steps)
        }
        if current == previous {
            return Result(outcome: .failed(failure, .previousConnectionRetained), steps: steps)
        }
        if let current, current != candidate {
            return Result(outcome: .supersededByUser, steps: steps + [.userChangedConnection])
        }
        guard let restorationSource else {
            return await reconnectThroughMacOS(failure, previous: previous, candidate: candidate,
                                               joinedCandidate: current == candidate, guardrails: guardrails, steps: steps)
        }
        steps.append(.requestedRestoration(restorationSource))
        let attempt = await associate(previous, using: restorationSource, steps: &steps, returned: Step.restorationReturned)
        guard attempt == .requested else {
            return Result(outcome: .failed(failure, .restorationFailed(attempt)), steps: steps)
        }
        switch await waitForNetwork(previous, allowed: [candidate, previous]) {
        case .reached:
            steps.append(.verifiedRestoration)
            return Result(outcome: .failed(failure, .restored), steps: steps)
        case .userChanged:
            return Result(outcome: .supersededByUser, steps: steps + [.userChangedConnection])
        case .timedOut:
            return Result(outcome: .failed(failure, .restorationFailed(.requested)), steps: steps)
        }
    }

    /// Restores without a password. macOS reconnects by itself once the link is down, so wait first and
    /// restart Wi-Fi only if it doesn't, or if the Mac is still on a candidate that did not work.
    private func reconnectThroughMacOS(_ failure: Failure, previous: NetworkID, candidate: NetworkID, joinedCandidate: Bool,
                                       guardrails: @Sendable () async -> Bool, steps: [Step]) async -> Result {
        var steps = steps
        if !joinedCandidate {
            steps.append(.waitingForMacOS)
            switch await waitForNetwork(previous, allowed: [candidate, previous], timeout: timing.reconnection) {
            case .reached:
                return Result(outcome: .failed(failure, .restored), steps: steps + [.verifiedRestoration])
            case .userChanged:
                return Result(outcome: .supersededByUser, steps: steps + [.userChangedConnection])
            case .timedOut: break
            }
        }
        // Time has passed since the last check. Never restart Wi-Fi during sleep or after the user turned it off.
        guard await guardrails() else {
            return Result(outcome: .failed(.guardrail, .notAttempted), steps: steps + [.guardrailTripped])
        }
        let link = await controller.link()
        if !joinedCandidate, link.network == candidate {
            return Result(outcome: .failed(failure, .leftOnCandidate), steps: steps)
        }
        guard link.state == .connected || link.state == .disconnected else {
            return Result(outcome: .failed(failure, .notReconnected), steps: steps)
        }
        steps.append(.restartedWiFi)
        guard await controller.restartWiFi() else {
            return Result(outcome: .failed(failure, .notReconnected), steps: steps)
        }
        switch await waitForNetwork(previous, allowed: [candidate, previous], timeout: timing.restart) {
        case .reached:
            return Result(outcome: .failed(failure, .restored), steps: steps + [.verifiedRestoration])
        case .userChanged:
            return Result(outcome: .supersededByUser, steps: steps + [.userChangedConnection])
        case .timedOut:
            let onCandidate = await controller.link().network == candidate
            return Result(outcome: .failed(failure, onCandidate ? .leftOnCandidate : .notReconnected), steps: steps)
        }
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let components = start.duration(to: .now).components
        return Int(components.seconds * 1_000 + components.attoseconds / 1_000_000_000_000_000)
    }
}

/// Readable experiment results. Network names are left to the caller so history stays name-free.
public enum AssociationExperimentText {
    public static func attempt(_ attempt: AssociationAttempt) -> String {
        switch attempt {
        case .requested: "macOS accepted the request"
        case .networkNotFound: "the network was not found in a fresh scan"
        case .storedCopyUnavailable(nil): "no SwitchNET stored copy exists for this network"
        case .storedCopyUnavailable(let status?): "the SwitchNET stored copy could not be read (OSStatus \(status))"
        case .failed(NSPOSIXErrorDomain, Int(EBUSY)): "macOS reported the Wi-Fi interface busy (POSIX 16)"
        case let .failed(domain, code): "macOS returned error \(domain) \(code)"
        }
    }

    public static func outcome(_ outcome: AssociationExperiment.Outcome) -> String {
        switch outcome {
        case .accepted: return "joined the candidate and verified its local IP configuration"
        case .supersededByUser: return "stopped because the connection changed to another network"
        case .connectionChanged: return "not started because the current network changed"
        case .busy: return "not started because another run is in progress"
        case let .failed(failure, recovery):
            let reason: String = switch failure {
            case .association(let attempt): "association failed: \(Self.attempt(attempt))"
            case .verification: "the candidate was not confirmed within 15 seconds"
            case .localConfiguration(let state): "the candidate's local IP check ended as \(state.rawValue)"
            case .stopped: "stopped on request"
            case .guardrail: "stopped after a sleep, permission, VPN or monitoring change"
            }
            let after: String = switch recovery {
            case .restored: "the previous network was restored"
            case .previousConnectionRetained: "the previous connection was kept"
            case .restorationFailed(let attempt): "restoring the previous network failed: \(Self.attempt(attempt))"
            case .notAttempted: "no restoration was attempted"
            case .leftOnCandidate: "macOS stayed on the new network. To go back, choose the previous one from the Wi-Fi menu"
            case .notReconnected: "macOS has not reconnected. Choose a network from the Wi-Fi menu"
            }
            return "\(reason); \(after)"
        }
    }

    public static func step(_ step: AssociationExperiment.Step, previous: String, candidate: String) -> String {
        switch step {
        case .confirmedPreviousConnection: "Confirmed the current connection is \(previous)."
        case .confirmedNoConnection: "Confirmed no network is connected; a failed join will not restore one."
        case .requestedAssociation(let source): "Asked macOS to join \(candidate) using the \(source.rawValue)."
        case let .associationReturned(attempt, ms): "Join call returned after \(ms) ms: \(Self.attempt(attempt))."
        case .verifiedAssociation(let bssid): "Connected to \(candidate)\(bssid.map { " via access point \($0)" } ?? "")."
        case .verifiedLocalConfiguration(let status): "Local IP: \(status.label)."
        case .requestedRestoration(let source): "Asked macOS to rejoin \(previous) using the \(source.rawValue)."
        case let .restorationReturned(attempt, ms): "Rejoin call returned after \(ms) ms: \(Self.attempt(attempt))."
        case .verifiedRestoration: "Reconnected to \(previous)."
        case .waitingForMacOS: "No SwitchNET password is saved for \(previous), so SwitchNET waited for macOS to reconnect."
        case .restartedWiFi: "Turned Wi-Fi off and on so macOS could reconnect."
        case .userChangedConnection: "The connection changed to another network, so SwitchNET stopped without restoring."
        case .guardrailTripped: "Sleep, permissions, VPN or monitoring changed, so SwitchNET stopped."
        case .stopRequested: "Stop requested; it took effect after the join call returned."
        case .interfaceBusyRetry(let n): "macOS reported the Wi-Fi interface busy; retry \(n) after a short wait."
        }
    }
}
