import Foundation
import Testing
@testable import SwitchNETCore

@Suite struct ManualSwitchingTests {
    private let home = NetworkID(ssid: Data("Home".utf8), security: 3)
    private let office = NetworkID(ssid: Data("Office".utf8), security: 13)

    private func check(enabled: Bool = true, previous: NetworkID? = nil, candidate: NetworkID? = nil,
                       stored: Set<NetworkID>? = nil, policy: SwitchingPolicy = SwitchingPolicy(),
                       vpn: VPNStatus = .notDetected, busy: Bool = false) -> ManualSwitching.Ineligible? {
        ManualSwitching.check(enabled: enabled, previous: previous ?? home, candidate: candidate ?? office,
                              stored: stored ?? [home, office], policy: policy, vpnStatus: vpn, busy: busy)
    }

    @Test func eligibleWithBothCopies() { #expect(check() == nil) }
    @Test func offByDefaultSetting() { #expect(check(enabled: false) == .disabled) }
    @Test func requiresCandidateCopy() { #expect(check(stored: [home]) == .candidateCopy) }
    @Test func requiresPreviousCopyForRestoration() { #expect(check(stored: [office]) == .previousCopy) }
    @Test func aClickedSwitchNeedsOnlyTheCandidateCopy() {
        func clicked(stored: Set<NetworkID>) -> ManualSwitching.Ineligible? {
            ManualSwitching.check(enabled: true, previous: home, candidate: office, stored: stored, policy: SwitchingPolicy(),
                                  vpnStatus: .notDetected, busy: false, requiresPreviousCopy: false)
        }
        #expect(clicked(stored: [office]) == nil)
        #expect(clicked(stored: [home]) == .candidateCopy)
    }
    @Test func currentNetworkIsNotACandidate() { #expect(check(candidate: home) == .alreadyConnected) }
    @Test func vpnBlocks() { #expect(check(vpn: .possible) == .vpn) }
    @Test func busyBlocks() { #expect(check(busy: true) == .busy) }

    @Test func excludedAndUnsupportedSecurity() {
        var policy = SwitchingPolicy()
        policy.excluded = [office]
        #expect(check(policy: policy) == .excluded)
        let enterprise = NetworkID(ssid: Data("Corp".utf8), security: 9)
        #expect(check(candidate: enterprise, stored: [home, enterprise]) == .security)
    }

    @Test func notConnected() {
        #expect(ManualSwitching.check(enabled: true, previous: nil, candidate: office, stored: [office],
                                      policy: SwitchingPolicy(), vpnStatus: .notDetected, busy: false) == .notConnected)
    }
}

@Suite struct DisconnectedSwitchingTests {
    private let candidate = NetworkID(ssid: Data("Phone".utf8), security: 4)

    @Test func aDisconnectedJoinNeedsOnlyTheCandidateCopy() {
        #expect(ManualSwitching.check(enabled: true, previous: nil, candidate: candidate, stored: [candidate],
                                      policy: SwitchingPolicy(), vpnStatus: .notDetected, busy: false) == .notConnected)
        #expect(ManualSwitching.check(enabled: true, previous: nil, candidate: candidate, stored: [candidate],
                                      policy: SwitchingPolicy(), vpnStatus: .notDetected, busy: false, disconnected: true) == nil)
        #expect(ManualSwitching.check(enabled: true, previous: nil, candidate: candidate, stored: [],
                                      policy: SwitchingPolicy(), vpnStatus: .notDetected, busy: false, disconnected: true) == .candidateCopy)
    }
}
