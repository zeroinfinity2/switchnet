import Foundation
import SwitchNETCore
import Testing

struct ConnectivityCheckTests {
    @Test func acceptsOnlyHTTPSWithNoEmbeddedCredentialsOrHiddenParameters() {
        #expect(ConnectivityCheck.endpointURL(from: "  https://example.com/health  ")?.host == "example.com")
        #expect(ConnectivityCheck.endpointURL(from: "https://example.com:8443/health")?.port == 8443)
        for address in ["", "example.com", "http://example.com", "https:///health",
                        "https://user:password@example.com", "https://example.com?token=secret",
                        "https://example.com#status", "https://example.com:65536"] {
            #expect(ConnectivityCheck.endpointURL(from: address) == nil)
        }
    }

    @Test func keepsGatewayAndEndpointResultsDistinctInDiagnostics() throws {
        let gateway = ConnectivityCheck(target: .gateway, outcome: .connected, milliseconds: 12, tcpPort: 443)
        let endpoint = ConnectivityCheck(target: .httpsEndpoint, outcome: .httpStatus(503), milliseconds: 180)
        #expect(gateway.summary == "Wi-Fi gateway on port 443: TCP connected (12 ms).")
        #expect(endpoint.summary == "HTTPS endpoint: HTTP 503 (180 ms).")

        var history = ConnectionHistory()
        history.append(ConnectionHistory.Event(date: .now, kind: .connectivityCheck, summary: gateway.summary,
                                                connectivity: gateway))
        history.append(ConnectionHistory.Event(date: .now, kind: .connectivityCheck, summary: "https://example.com",
                                                connectivity: endpoint))
        let report = DiagnosticReport(history: history, appVersion: "0.2.0", operatingSystem: "Test OS",
                                      simulation: true)
        let output = try #require(JSONSerialization.jsonObject(with: report.encoded()) as? [String: Any])
        let events = try #require(output["events"] as? [[String: Any]])
        #expect(events.count == 2)
        let connectivity = events.compactMap { $0["connectivity"] as? [String: Any] }
        #expect(connectivity.compactMap { $0["target"] as? String } == ["gateway", "httpsEndpoint"])
        #expect(connectivity.first?["tcpPort"] as? Int == 443)
        #expect(!String(decoding: try report.encoded(), as: UTF8.self).contains("example.com"))
    }

    @Test func readsArchivedEventsWithoutConnectivityFields() throws {
        let archived = Data("""
        {
          "id": "9AC26B0B-01B9-4D48-AD4C-DA343BF794E8",
          "date": 0,
          "kind": "routeAvailable",
          "summary": "Wi-Fi route available."
        }
        """.utf8)
        let past = try JSONDecoder().decode(ConnectionHistory.Event.self, from: archived)
        #expect(past.kind == .routeAvailable)
        #expect(past.connectivity == nil)
    }
}
