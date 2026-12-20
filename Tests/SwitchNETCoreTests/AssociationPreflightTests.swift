import Foundation
import SwitchNETCore
import Testing

struct AssociationPreflightTests {
    private let previous = NetworkID(ssid: Data("Previous".utf8), security: 4)
    private let candidate = NetworkID(ssid: Data("Candidate".utf8), security: 4)

    private func inspect(state: RadioState = .connected, authorized: Bool = true, scanAvailable: Bool = true,
                         known: Set<NetworkID>? = nil, nearby: Set<NetworkID>? = nil,
                         unchanged: Bool = true, administrator: Bool? = false,
                         supported: Set<NetworkID>? = nil, policy: SwitchingPolicy = SwitchingPolicy(),
                         vpn: VPNStatus = .notDetected) -> AssociationPreflight {
        let identities: Set<NetworkID> = [previous, candidate]
        let scan = Scan(known: known ?? identities, nearby: (nearby ?? identities).map {
            Candidate(network: $0, bssid: nil, signal: Signal(rssi: -60))
        })
        return AssociationPreflight(link: Link(state: state, network: state == .connected ? previous : nil),
                                    scan: scanAvailable ? scan : nil, candidate: candidate,
                                    locationAuthorized: authorized, connectionUnchanged: unchanged,
                                    administratorRequired: administrator, supportedTestNetworks: supported ?? identities,
                                    policy: policy, vpnStatus: vpn)
    }

    @Test func observationsCanPassWithoutClaimingCredentialOrAssociationSupport() {
        let report = inspect()
        #expect(report.issues.isEmpty)
        // BSSID targeting is outside this plan. Missing BSSIDs do not imply missing SSID identity.
        #expect(report.observedAt <= .now)
    }

    @Test func missingPermissionsRadioAndProfilesAreExplicit() {
        let report = inspect(state: .disabled, authorized: false, scanAvailable: false, administrator: nil)
        #expect(report.issues.contains(.wifiDisabled))
        #expect(report.issues.contains(.permission))
        #expect(report.issues.contains(.profilesUnavailable))
        #expect(report.issues.contains(.currentIdentity))
        #expect(report.issues.contains(.adminUnknown))
        #expect(inspect(state: .unavailable).issues.contains(.radioUnavailable))
    }

    @Test func requiresSavedAndNearbyNetworksForBothDirections() {
        let candidateMissing = inspect(known: [previous], nearby: [previous])
        #expect(candidateMissing.issues.contains(.candidateNotSaved))
        #expect(candidateMissing.issues.contains(.candidateNotNearby))
        let previousMissing = inspect(known: [candidate], nearby: [candidate])
        #expect(previousMissing.issues.contains(.previousNotSaved))
        #expect(previousMissing.issues.contains(.previousNotNearby))
    }

    @Test func excludesUnsafePairsAndUncertainVPNDespiteRecommendationOverride() {
        var policy = SwitchingPolicy()
        policy.excluded.insert(previous)
        policy.setPreference(NetworkPreference(purpose: .localOnly), for: candidate)
        policy.vpnBehavior = .continueRecommendations
        for vpn in [VPNStatus.active, .possible, .unknown] {
            let report = inspect(policy: policy, vpn: vpn)
            #expect(report.issues.contains(.excluded))
            #expect(report.issues.contains(.differentUse))
            #expect(report.issues.contains(.vpn))
        }
    }

    @Test func changedConnectionAdministrationAndSecurityNeedPreparation() {
        let report = inspect(unchanged: false, administrator: true, supported: [candidate])
        #expect(report.issues.contains(.connectionChanged))
        #expect(report.issues.contains(.adminRequired))
        #expect(report.issues.contains(.securityScope))
        let same = AssociationPreflight(link: Link(state: .connected, network: candidate),
                                        scan: Scan(known: [candidate], nearby: []), candidate: candidate,
                                        locationAuthorized: true, connectionUnchanged: true,
                                        administratorRequired: false, supportedTestNetworks: [candidate],
                                        policy: SwitchingPolicy(), vpnStatus: .notDetected)
        #expect(same.issues.contains(.sameNetwork))
    }
}
