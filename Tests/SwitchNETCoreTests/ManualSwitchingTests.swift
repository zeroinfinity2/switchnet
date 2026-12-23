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

    @Test func allowsSwitchingWhileDisconnectedAndReportsMissingPermission() {
        let from = NetworkID(ssid: Data("From".utf8), security: 4), to = NetworkID(ssid: Data("To".utf8), security: 13)
        func check(previous: NetworkID?, disconnected: Bool = false, needing: Set<NetworkID> = []) -> ManualSwitching.Ineligible? {
            ManualSwitching.check(enabled: true, previous: previous, candidate: to, stored: [from, to], policy: SwitchingPolicy(),
                                  vpnStatus: .notDetected, busy: false, disconnected: disconnected, needingPermission: needing)
        }
        #expect(check(previous: nil) == .notConnected)
        #expect(check(previous: nil, disconnected: true) == nil)
        #expect(check(previous: from, needing: [to]) == .permission)
        // Going back needs the current network's password as well.
        #expect(check(previous: from, needing: [from]) == .permission)
        #expect(check(previous: from) == nil)
        #expect(!AutomaticSwitching.Hold.ineligible(.permission).isIneligible)
        #expect(AutomaticSwitching.Hold.ineligible(.vpn).isIneligible)
    }
}
