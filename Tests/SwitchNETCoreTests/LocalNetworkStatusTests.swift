import Foundation
import SwitchNETCore
import Testing

struct LocalNetworkStatusTests {
    private let linkLocal6: [UInt8] = [0xFE, 0x80] + Array(repeating: 0, count: 13) + [1]
    private let global6: [UInt8] = [0x20, 0x01, 0x0D, 0xB8] + Array(repeating: 0, count: 11) + [1]
    private let uniqueLocal6: [UInt8] = [0xFD, 0x00] + Array(repeating: 0, count: 13) + [1]
    private let loopback6: [UInt8] = Array(repeating: 0, count: 15) + [1]

    @Test func classifiesRoutableAddressesWithAndWithoutARouter() {
        let configured = LocalNetworkStatus.evaluate(connected: true,
                                                     addresses: [.ipv4(192, 168, 1, 20), .ipv6(linkLocal6)],
                                                     hasRouter: true)
        #expect(configured == LocalNetworkStatus(state: .configured, ipv4: true, ipv6: false))
        #expect(configured.label == "IP address and router configured (IPv4)")
        #expect(!configured.isDegraded)

        let localOnly = LocalNetworkStatus.evaluate(connected: true, addresses: [.ipv4(10, 0, 0, 5)], hasRouter: false)
        #expect(localOnly.state == .noRouter)
        #expect(localOnly.explanation != nil)
        #expect(!localOnly.isDegraded)

        let dualStack = LocalNetworkStatus.evaluate(connected: true,
                                                    addresses: [.ipv4(10, 0, 0, 5), .ipv6(global6)], hasRouter: true)
        #expect(dualStack.ipv4 && dualStack.ipv6)
        let uniqueLocal = LocalNetworkStatus.evaluate(connected: true, addresses: [.ipv6(uniqueLocal6)], hasRouter: true)
        #expect(uniqueLocal == LocalNetworkStatus(state: .configured, ipv6: true))
    }

    @Test func treatsLinkLocalAndLoopbackOnlyAsSelfAssigned() {
        let dhcpFailure = LocalNetworkStatus.evaluate(connected: true,
                                                      addresses: [.ipv4(169, 254, 12, 4), .ipv6(linkLocal6)],
                                                      hasRouter: false)
        #expect(dhcpFailure.state == .selfAssigned)
        #expect(dhcpFailure.isDegraded)
        let unusable = LocalNetworkStatus.evaluate(connected: true,
                                                   addresses: [.ipv4(0, 0, 0, 0), .ipv4(127, 0, 0, 1), .ipv6(loopback6)],
                                                   hasRouter: true)
        #expect(unusable.state == .selfAssigned)
    }

    @Test func separatesMissingAddressesFromUnavailableReadings() {
        #expect(LocalNetworkStatus.evaluate(connected: true, addresses: [], hasRouter: false).state == .noAddress)
        #expect(LocalNetworkStatus.evaluate(connected: true, addresses: nil, hasRouter: true) == .unavailable)
        #expect(LocalNetworkStatus.evaluate(connected: false, addresses: [.ipv4(10, 0, 0, 5)], hasRouter: true) == .unavailable)
        #expect(!LocalNetworkStatus.unavailable.isDegraded)
    }

    @Test func localStatusIsExportedWithoutAddresses() throws {
        let status = LocalNetworkStatus.evaluate(connected: true, addresses: [.ipv4(192, 168, 7, 33)], hasRouter: true)
        var history = ConnectionHistory()
        history.append(ConnectionHistory.Event(date: .now, kind: .localNetworkChanged,
                                                summary: "Local network: \(status.label).", localNetwork: status))
        let data = try DiagnosticReport(history: history, appVersion: "0.2.0", operatingSystem: "Test OS",
                                        simulation: true).encoded()
        let output = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let event = try #require((output["events"] as? [[String: Any]])?.first)
        #expect(event["kind"] as? String == "localNetworkChanged")
        let local = try #require(event["localNetwork"] as? [String: Any])
        #expect(local["state"] as? String == "configured")
        #expect(local["ipv4"] as? Bool == true)
        #expect(!String(decoding: data, as: UTF8.self).contains("192.168"))

        let archived = try JSONDecoder().decode(ConnectionHistory.self, from: JSONEncoder().encode(history))
        #expect(archived.events.first?.localNetwork == status)
    }

    @Test func simulatedProviderReportsScenarioStateOnlyWhileConnected() async {
        let provider = MockLocalNetworkProvider(status: .selfAssigned)
        #expect(await provider.sample(connected: true, interface: nil, hasRouter: false).state == .selfAssigned)
        #expect(await provider.sample(connected: false, interface: nil, hasRouter: false) == .unavailable)
        #expect(MockWiFiProvider.Scenario.selfAssigned.localNetworkState == .selfAssigned)
        #expect(MockWiFiProvider.Scenario.stronger.localNetworkState == .configured)
    }
}

struct AutomaticCheckTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private var enabled: AutomaticChecks {
        var settings = AutomaticChecks()
        settings.enabled = true
        settings.intervalMinutes = 15
        return settings
    }

    @Test func isOffByDefaultAndNeverRunsWhileDisabledOrIneligible() {
        let schedule = AutomaticCheckSchedule()
        #expect(!AutomaticChecks().enabled)
        #expect(!schedule.isDue(at: start, settings: AutomaticChecks(), eligible: true))
        #expect(!schedule.isDue(at: start, settings: enabled, eligible: false))
        #expect(schedule.isDue(at: start, settings: enabled, eligible: true))
    }

    @Test func waitsForTheSettlingPeriodAfterARestartThenFollowsTheInterval() {
        var schedule = AutomaticCheckSchedule()
        schedule.restart(at: start)
        #expect(!schedule.isDue(at: start.addingTimeInterval(29), settings: enabled, eligible: true))
        let settled = start.addingTimeInterval(AutomaticChecks.settlingPeriod)
        #expect(schedule.isDue(at: settled, settings: enabled, eligible: true))
        schedule.recordRun(at: settled)
        #expect(!schedule.isDue(at: settled.addingTimeInterval(14 * 60), settings: enabled, eligible: true))
        #expect(schedule.isDue(at: settled.addingTimeInterval(15 * 60), settings: enabled, eligible: true))

        // A later network change clears the previous run and settles again.
        schedule.restart(at: settled.addingTimeInterval(60))
        #expect(schedule.lastRun == nil)
        #expect(!schedule.isDue(at: settled.addingTimeInterval(80), settings: enabled, eligible: true))
    }

    @Test func validatesTheOptionalEndpointAndReadsEarlierSettings() throws {
        var settings = enabled
        #expect(settings.endpointURL == nil)
        settings.endpoint = "https://example.com/health"
        #expect(settings.endpointURL?.host == "example.com")
        settings.endpoint = "http://example.com"
        #expect(settings.endpointURL == nil)
        let decoded = try JSONDecoder().decode(AutomaticChecks.self,
                                               from: JSONEncoder().encode(settings))
        #expect(decoded == settings)
        #expect(AutomaticChecks.intervals.contains(AutomaticChecks().intervalMinutes))
    }

    @Test func recordsHistoryOnlyWhenAnOutcomeCategoryChanges() {
        var filter = AutomaticCheckChangeFilter()
        func record(_ check: ConnectivityCheck) -> Bool { filter.shouldRecord(check) }
        func gateway(_ outcome: ConnectivityCheck.Outcome, _ ms: Int = 10) -> ConnectivityCheck {
            ConnectivityCheck(target: .gateway, outcome: outcome, milliseconds: ms, tcpPort: 443, automatic: true)
        }
        func endpoint(_ status: Int) -> ConnectivityCheck {
            ConnectivityCheck(target: .httpsEndpoint, outcome: .httpStatus(status), milliseconds: 90, automatic: true)
        }
        #expect(record(gateway(.connected)))
        #expect(!record(gateway(.connected, 40)))
        #expect(record(endpoint(200)))
        #expect(!record(endpoint(204)))
        #expect(record(endpoint(503)))
        #expect(!record(gateway(.cancelled)))
        #expect(record(gateway(.timedOut)))
        #expect(record(gateway(.connected)))
        filter.reset()
        #expect(record(gateway(.connected)))
    }

    @Test func marksAutomaticChecksAndReadsEarlierArchivesAsManual() throws {
        let automatic = ConnectivityCheck(target: .gateway, outcome: .connected, milliseconds: 12, tcpPort: 443,
                                          automatic: true)
        #expect(automatic.automatic)
        #expect(automatic.summary == "Automatic check · Wi-Fi gateway on port 443: TCP connected (12 ms).")
        let roundTrip = try JSONDecoder().decode(ConnectivityCheck.self, from: JSONEncoder().encode(automatic))
        #expect(roundTrip.automatic)

        let earlier = Data(#"{"target":"gateway","outcome":{"connected":{}},"milliseconds":12,"tcpPort":443}"#.utf8)
        let manual = try JSONDecoder().decode(ConnectivityCheck.self, from: earlier)
        #expect(!manual.automatic)
        #expect(manual == ConnectivityCheck(target: .gateway, outcome: .connected, milliseconds: 12, tcpPort: 443))
    }

    @Test func automaticGatewayTimingsFeedLatencyEvidenceLikeManualChecks() {
        let network = NetworkID(ssid: Data("Home".utf8), security: 4)
        let link = Link(state: .connected, network: network, bssid: "02:00:00:00:00:01",
                        signal: Signal(rssi: -60, noise: -92), rate: 400)
        var manual = ConnectionHistory()
        var automatic = ConnectionHistory()
        manual.recordGateway(ConnectivityCheck(target: .gateway, outcome: .connected, milliseconds: 20, tcpPort: 443),
                             on: link, at: start)
        automatic.recordGateway(ConnectivityCheck(target: .gateway, outcome: .connected, milliseconds: 20, tcpPort: 443,
                                                  automatic: true), on: link, at: start)
        #expect(manual.performanceProfiles == automatic.performanceProfiles)
    }
}

struct RecommendationHistoryTests {
    private let home = NetworkID(ssid: Data("Home".utf8), security: 4)
    private let other = NetworkID(ssid: Data("Other".utf8), security: 4)

    @Test func treatsMarginJitterAsTheSameRecommendation() {
        let first = Decision.recommend(home, improvement: 48, basis: .recovery)
        #expect(Decision.recommend(home, improvement: 49, basis: .recovery).continuesRecommendation(first))
        #expect(!Decision.recommend(other, improvement: 48, basis: .recovery).continuesRecommendation(first))
        #expect(!Decision.recommend(home, improvement: 48, basis: .phyRate).continuesRecommendation(first))
        #expect(!Decision.stay("Healthy").continuesRecommendation(first))
        #expect(!first.continuesRecommendation(.evaluating(home, 2)))
    }
}
