import Foundation
import SwitchNETCore
import Testing

struct ConnectionHistoryTests {
    private let sampleDate = Date(timeIntervalSince1970: 1_760_000_000)

    @Test func retentionKeepsMostRecentMeasurementsAndEventsAcrossRestore() {
        var earlier = ConnectionHistory()
        for offset in 0 ... ConnectionHistory.measurementLimit {
            earlier.append(ConnectionHistory.Measurement(date: sampleDate.addingTimeInterval(Double(offset)), rssi: -70))
        }
        for offset in 0 ... ConnectionHistory.eventLimit {
            earlier.append(ConnectionHistory.Event(date: sampleDate.addingTimeInterval(Double(offset)),
                                                    kind: .stayed, summary: "Good signal"))
        }

        var current = ConnectionHistory()
        let newest = sampleDate.addingTimeInterval(10_000)
        current.append(ConnectionHistory.Measurement(date: newest, rssi: -53))
        current.append(ConnectionHistory.Event(date: newest, kind: .connected, summary: "Current network"))
        current.restoreEarlier(earlier)

        #expect(current.measurements.count == ConnectionHistory.measurementLimit)
        #expect(current.events.count == ConnectionHistory.eventLimit)
        #expect(current.measurements.first?.date == sampleDate.addingTimeInterval(2))
        #expect(current.events.first?.date == sampleDate.addingTimeInterval(2))
        #expect(current.measurements.last?.date == newest)
        #expect(current.events.last?.date == newest)
    }

    @Test func reloadKeepsLatestWriteAndClearedHistory() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SwitchNET-history-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "history.json")
        let writer = HistoryFile(url: url)
        #expect(try await writer.load() == ConnectionHistory())

        var history = ConnectionHistory()
        history.append(ConnectionHistory.Event(date: sampleDate, kind: .connected, summary: "Office"))
        history.append(ConnectionHistory.Measurement(date: sampleDate, rssi: -75))
        try await writer.save(history, revision: 2)
        try await writer.save(ConnectionHistory(), revision: 1)
        #expect(try await HistoryFile(url: url).load() == history)

        try await writer.save(ConnectionHistory(), revision: 3)
        #expect(try await HistoryFile(url: url).load() == ConnectionHistory())
    }

    @Test func diagnosticsExportsNumericEvidenceWithoutLocalDescriptions() throws {
        var history = ConnectionHistory()
        history.append(ConnectionHistory.Measurement(date: sampleDate, rssi: -71, noise: -94, channel: 44))
        history.append(ConnectionHistory.Event(date: sampleDate, kind: .recommended,
                                                summary: "Office SSID (00:11:22:33:44:55) gained 12 dB", improvement: 12,
                                                recommendationBasis: .phyRate))
        let report = DiagnosticReport(history: history, appVersion: "0.2.0", operatingSystem: "Test OS",
                                      simulation: true, exportedAt: sampleDate)
        let data = try report.encoded()
        let output = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let events = try #require(output["events"] as? [[String: Any]])
        let measurements = try #require(output["measurements"] as? [[String: Any]])
        #expect(events.first?["kind"] as? String == "recommended")
        #expect(events.first?["improvement"] as? Int == 12)
        #expect(events.first?["recommendationBasis"] as? String == "phyRate")
        #expect(events.first?["summary"] == nil)
        #expect(measurements.first?["noise"] as? Int == -94)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("Office SSID"))
        #expect(!text.contains("00:11:22:33:44:55"))
    }
}
