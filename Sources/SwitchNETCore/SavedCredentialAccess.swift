import Foundation

public enum CredentialDomain: String, CaseIterable, Identifiable, Sendable {
    case user = "User keychain", system = "System keychain"
    public var id: Self { self }
}

/// Deliberately contains no credential, SSID or keychain error description.
public enum CredentialAccessResult: Equatable, Sendable {
    case available, notFound, denied, cancelled, interactionUnavailable, noCredentialReturned
    case unknownNetwork, unsupportedNetwork, profilesUnavailable, excluded, unavailable, busy
    case failed(Int32)
}

public protocol SavedCredentialProbe: Sendable {
    func check(network: NetworkID, domain: CredentialDomain) async -> CredentialAccessResult
}

/// An explicit one-shot operation. There is no scheduling, fallback domain or association here.
public actor SavedCredentialAccess {
    private let probe: (any SavedCredentialProbe)?
    private var checking = false

    public init(probe: (any SavedCredentialProbe)?) { self.probe = probe }

    public func check(network: NetworkID, domain: CredentialDomain, known: Set<NetworkID>,
                      eligible: Set<NetworkID>, excluded: Set<NetworkID>) async -> CredentialAccessResult {
        guard let probe else { return .unavailable }
        guard !checking else { return .busy }
        guard !Task.isCancelled else { return .cancelled }
        guard known.contains(network) else { return .unknownNetwork }
        guard !excluded.contains(network) else { return .excluded }
        guard eligible.contains(network) else { return .unsupportedNetwork }
        checking = true
        defer { checking = false }
        return await probe.check(network: network, domain: domain)
    }
}
