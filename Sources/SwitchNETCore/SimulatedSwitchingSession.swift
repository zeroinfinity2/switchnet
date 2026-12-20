import Foundation

/// A transaction test environment whose state is independent of the host Wi-Fi interface.
public actor SimulatedSwitchingSession {
    public enum InternetHealth: Equatable, Sendable {
        case available, unavailable, unknown
    }

    public enum Failure: Equatable, Sendable {
        case association, associationVerification, localConnectivity, cancelled
    }

    public enum Rejection: Equatable, Sendable {
        case unknownNetwork, excluded, differentNetworkUse, vpnPolicy, alreadyConnected
    }

    public enum Recovery: Equatable, Sendable {
        case restored, previousConnectionRetained, noPreviousConnection, previousNetworkUnavailable, restorationFailed
    }

    public enum Outcome: Equatable, Sendable {
        case accepted(InternetHealth)
        case rejected(Rejection)
        case failed(Failure, Recovery)
        case supersededByUser
        case busy
    }

    public enum Event: Equatable, Sendable {
        case recordedPreviousConnection
        case validatedCandidate
        case requestedAssociation
        case verifiedAssociation
        case verifiedLocalConnectivity
        case checkedInternet(InternetHealth)
        case requestedRestoration
        case restoredPreviousConnection
        case accepted
        case userChangedConnection
    }

    public struct Result: Equatable, Sendable {
        public let outcome: Outcome
        public let events: [Event]
    }

    public struct Conditions: Sendable {
        public var associationSucceeds = true
        public var associationVerifies = true
        public var localConnectivityWorks = true
        public var internet: InternetHealth = .available
        public var restorationWorks = true
        public var stepDelay: Duration = .milliseconds(1)

        public init() {}
    }

    public private(set) var currentNetwork: NetworkID?
    private var userGeneration = 0
    private var switching = false

    public init(currentNetwork: NetworkID?) {
        self.currentNetwork = currentNetwork
    }

    public func userChangedConnection(to network: NetworkID?) {
        userGeneration += 1
        currentNetwork = network
    }

    public func switchNetwork(to candidate: NetworkID, known: Set<NetworkID>, policy: SwitchingPolicy,
                              vpnStatus: VPNStatus, conditions: Conditions = Conditions()) async -> Result {
        guard !switching else { return Result(outcome: .busy, events: []) }
        guard known.contains(candidate) else { return rejected(.unknownNetwork) }
        guard !policy.excluded.contains(candidate) else { return rejected(.excluded) }
        guard candidate != currentNetwork else { return rejected(.alreadyConnected) }
        guard policy.vpnBehavior.allowsRecommendations(status: vpnStatus) else { return rejected(.vpnPolicy) }
        let previous = currentNetwork
        let purpose = previous.map { policy.preference(for: $0).purpose } ?? .general
        guard policy.preference(for: candidate).purpose == purpose else { return rejected(.differentNetworkUse) }

        switching = true
        defer { switching = false }
        let generation = userGeneration
        var events: [Event] = [.recordedPreviousConnection, .validatedCandidate]
        do {
            try Task.checkCancellation()
            events.append(.requestedAssociation)
            try await Task.sleep(for: conditions.stepDelay)
            guard userGeneration == generation else { return superseded(events) }
            // The association may drop the old connection even when the candidate fails.
            currentNetwork = conditions.associationSucceeds ? candidate : nil
            guard conditions.associationSucceeds else {
                return failed(.association, previous: previous, known: known, conditions: conditions, events: events)
            }

            try await Task.sleep(for: conditions.stepDelay)
            guard userGeneration == generation else { return superseded(events) }
            guard conditions.associationVerifies, currentNetwork == candidate else {
                return failed(.associationVerification, previous: previous, known: known, conditions: conditions, events: events)
            }
            events.append(.verifiedAssociation)

            try await Task.sleep(for: conditions.stepDelay)
            guard userGeneration == generation else { return superseded(events) }
            guard conditions.localConnectivityWorks else {
                return failed(.localConnectivity, previous: previous, known: known, conditions: conditions, events: events)
            }
            events.append(.verifiedLocalConnectivity)

            try await Task.sleep(for: conditions.stepDelay)
            guard userGeneration == generation else { return superseded(events) }
            try Task.checkCancellation()
            events.append(.checkedInternet(conditions.internet))
            events.append(.accepted)
            return Result(outcome: .accepted(conditions.internet), events: events)
        } catch {
            guard userGeneration == generation else { return superseded(events) }
            return failed(.cancelled, previous: previous, known: known, conditions: conditions, events: events)
        }
    }

    private func rejected(_ reason: Rejection) -> Result {
        Result(outcome: .rejected(reason), events: [])
    }

    private func superseded(_ events: [Event]) -> Result {
        Result(outcome: .supersededByUser, events: events + [.userChangedConnection])
    }

    private func failed(_ reason: Failure, previous: NetworkID?, known: Set<NetworkID>,
                        conditions: Conditions, events: [Event]) -> Result {
        if currentNetwork == previous, previous != nil {
            return Result(outcome: .failed(reason, .previousConnectionRetained), events: events)
        }
        guard let previous else {
            return Result(outcome: .failed(reason, .noPreviousConnection), events: events)
        }
        guard known.contains(previous) else {
            return Result(outcome: .failed(reason, .previousNetworkUnavailable), events: events)
        }
        var events = events + [.requestedRestoration]
        guard conditions.restorationWorks else {
            currentNetwork = nil
            return Result(outcome: .failed(reason, .restorationFailed), events: events)
        }
        currentNetwork = previous
        events.append(.restoredPreviousConnection)
        return Result(outcome: .failed(reason, .restored), events: events)
    }
}
