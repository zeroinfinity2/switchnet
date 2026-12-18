import Foundation
import SwitchNETCore
import Testing

struct NetworkPerformanceTests {
    private let network = NetworkID(ssid: Data("Office".utf8), security: 4)
    private let date = Date(timeIntervalSince1970: 1_760_000_000)
    private let first = "02:00:00:00:00:01"
    private let second = "02:00:00:00:00:02"

    private func link(bssid: String?, rate: Double) -> Link {
        Link(state: .connected, network: network, bssid: bssid,
             signal: Signal(rssi: -65, noise: -93), rate: rate)
    }

    private func candidate(bssid: String?) -> Candidate {
        Candidate(network: network, bssid: bssid,
                  signal: Signal(rssi: -65, noise: -93, band: "5 GHz", channel: 44, channelWidthMHz: 80),
                  supportedPHYs: [.wifi5, .wifi6])
    }

    @Test func accessPointsWithSameSSIDKeepSeparateHistoryAndEstimates() {
        var profiles = PerformanceProfiles()
        for offset in 0 ..< 12 {
            let observed = date.addingTimeInterval(Double(offset))
            profiles.record(link(bssid: first, rate: 60), at: observed)
            profiles.record(link(bssid: second, rate: 720), at: observed)
        }
        let evaluationDate = date.addingTimeInterval(15)
        let limited = CandidatePerformance(candidate: candidate(bssid: first), profiles: profiles, at: evaluationDate)
        let strong = CandidatePerformance(candidate: candidate(bssid: second), profiles: profiles, at: evaluationDate)

        #expect(profiles.profile(for: network)?.phyRate?.count == 24)
        #expect(limited.signalRSSI == strong.signalRSSI)
        #expect(limited.priorPHYRate == .historical(60, scope: .bssid, samples: 12, lastObserved: date.addingTimeInterval(11)))
        #expect(limited.wifiPotential == .estimated(.moderate, confidence: .moderate))
        #expect(strong.wifiPotential == .estimated(.strong, confidence: .moderate))
        #expect(strong.internetThroughput == .unknown)
    }

    @Test func insufficientAccessPointHistoryFallsBackToSSIDAndExpires() {
        var profiles = PerformanceProfiles()
        for _ in 0 ..< 4 { profiles.record(link(bssid: first, rate: 350), at: date) }
        let nearby = candidate(bssid: second)
        let fresh = CandidatePerformance(candidate: nearby, profiles: profiles, at: date)
        let stale = CandidatePerformance(candidate: nearby, profiles: profiles, at: date.addingTimeInterval(31 * 86_400))

        #expect(fresh.priorPHYRate == .historical(350, scope: .ssid, samples: 4, lastObserved: date))
        if case .estimated(_, confidence: .low) = fresh.wifiPotential {
            // SSID-level evidence must not produce access-point confidence.
        } else {
            Issue.record("Expected a low-confidence estimate")
        }
        #expect(stale.priorPHYRate == .unknown)
    }

    @Test func signalAloneLeavesPerformanceUnknown() {
        let incomplete = Candidate(network: network, bssid: nil, signal: Signal(rssi: -45))
        let result = CandidatePerformance(candidate: incomplete, profiles: PerformanceProfiles(), at: date)
        #expect(result.signalRSSI == .measured(-45))
        #expect(result.wifiPotential == .unknown)
        #expect(result.internetThroughput == .unknown)
    }

    @Test func profileArchiveReopensPriorFormatAndKeepsIdentifiersOutOfExports() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SwitchNET-performance-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "history.json")
        try Data(#"{"schemaVersion":1,"history":{"measurements":[],"events":[]}}"#.utf8).write(to: url)
        let file = HistoryFile(url: url)
        var history = try await file.load()
        #expect(history.performanceProfiles == nil)

        history.recordLink(link(bssid: first, rate: 432), at: date)
        try await file.save(history, revision: 1)
        var reopened = ConnectionHistory()
        reopened.restoreEarlier(try await HistoryFile(url: url).load())
        #expect(reopened.performanceProfiles?.profile(for: network, bssid: first)?.phyRate?.typicalValue == 432)
        #expect(reopened.performanceProfiles?.profile(for: network)?.rssi?.typicalValue == -65)

        let report = DiagnosticReport(history: reopened, appVersion: "0.2.0", operatingSystem: "Test OS", simulation: true)
        let data = try report.encoded()
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["performanceProfiles"] == nil)
        #expect(!String(decoding: data, as: UTF8.self).contains(first))
    }
}
