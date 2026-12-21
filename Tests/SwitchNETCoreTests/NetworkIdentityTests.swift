import Foundation
import Testing
@testable import SwitchNETCore

@Suite struct NetworkIdentityTests {
    private let ssid = Data("Home".utf8)

    @Test func negotiatedWPA2MatchesTransitionProfile() {
        let transition = NetworkID(ssid: ssid, security: 13)
        #expect(NetworkID.savedProfile(ssid: ssid, negotiatedSecurity: 4, among: [transition]) == transition)
        #expect(NetworkID.savedProfile(ssid: ssid, negotiatedSecurity: 11, among: [transition]) == transition)
    }

    @Test func exactProfileWinsOverFamily() {
        let exact = NetworkID(ssid: ssid, security: 4)
        let family = NetworkID(ssid: ssid, security: 13)
        #expect(NetworkID.savedProfile(ssid: ssid, negotiatedSecurity: 4, among: [family, exact]) == exact)
    }

    @Test func incompatibleOrOtherSSIDProfilesDoNotMatch() {
        #expect(NetworkID.savedProfile(ssid: ssid, negotiatedSecurity: 0, among: [NetworkID(ssid: ssid, security: 13)]) == nil)
        #expect(NetworkID.savedProfile(ssid: ssid, negotiatedSecurity: 4,
                                       among: [NetworkID(ssid: Data("Other".utf8), security: 13)]) == nil)
        #expect(NetworkID.savedProfile(ssid: ssid, negotiatedSecurity: 9, among: [NetworkID(ssid: ssid, security: 13)]) == nil)
    }

    @Test func systemTunnelsWithLinkLocalAddressesAreNotVPNs() {
        let linkLocal = LocalNetworkStatus.Address.ipv6([0xfe, 0x80] + Array(repeating: 0, count: 13) + [1])
        #expect(!VPNStatus.isVPNTunnel(name: "utun0", addresses: [linkLocal]))
        #expect(!VPNStatus.isVPNTunnel(name: "utun3", addresses: []))
    }

    @Test func tunnelWithRoutableAddressIsVPN() {
        #expect(VPNStatus.isVPNTunnel(name: "utun4", addresses: [.ipv4(10, 8, 0, 2)]))
        #expect(VPNStatus.isVPNTunnel(name: "ipsec0", addresses: [.ipv6([0xfd] + Array(repeating: 0, count: 14) + [2])]))
        #expect(!VPNStatus.isVPNTunnel(name: "en0", addresses: [.ipv4(192, 168, 1, 2)]))
    }
}

@Suite struct ProfileAdoptionTests {
    @Test func historyUnderNegotiatedSecurityMergesIntoSavedProfile() {
        let ssid = Data("Home".utf8)
        let negotiated = NetworkID(ssid: ssid, security: 4)
        let saved = NetworkID(ssid: ssid, security: 13)
        let date = Date(timeIntervalSince1970: 1_766_000_000)
        var profiles = PerformanceProfiles()
        for tick in 0 ..< 3 {
            profiles.record(Link(state: .connected, network: negotiated, bssid: "ap", rate: 400), at: date.addingTimeInterval(Double(tick)))
        }
        profiles.record(Link(state: .connected, network: saved, bssid: "ap", rate: 800), at: date.addingTimeInterval(10))
        let moved = profiles.adoptSavedProfiles([saved])
        #expect(moved)
        #expect(profiles.profile(for: negotiated) == nil)
        #expect(profiles.profile(for: saved)?.phyRate?.count == 4)
        #expect(profiles.profile(for: saved)?.phyRate?.typicalValue == 500)
        #expect(profiles.profile(for: saved, bssid: "ap")?.phyRate?.count == 4)
        let movedAgain = profiles.adoptSavedProfiles([saved])
        #expect(!movedAgain)
    }

    @Test func savedOrUnrelatedIdentitiesStay() {
        let a = NetworkID(ssid: Data("A".utf8), security: 4)
        let b = NetworkID(ssid: Data("B".utf8), security: 13)
        var profiles = PerformanceProfiles()
        profiles.record(Link(state: .connected, network: a, rate: 100), at: .now)
        let moved = profiles.adoptSavedProfiles([a, b])
        #expect(!moved)
        #expect(profiles.profile(for: a) != nil)
    }
}
