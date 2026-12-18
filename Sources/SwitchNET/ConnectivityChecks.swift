#if os(macOS)
import Foundation
import Network
import Observation
import SwitchNETCore

@MainActor @Observable
final class ConnectivityChecks {
    private(set) var gatewayResult: ConnectivityCheck?
    private(set) var endpointResult: ConnectivityCheck?
    private(set) var running: ConnectivityCheck.Target?

    @ObservationIgnored private var task: Task<Void, Never>?
    private let simulation: Bool
    private let history: HistoryStore

    init(simulation: Bool, history: HistoryStore) {
        self.simulation = simulation
        self.history = history
    }

    func gateway(on path: NWPath?, port: NWEndpoint.Port, didFinish: @escaping @MainActor (ConnectivityCheck) -> Void) {
        run(.gateway, port: port.rawValue, didFinish: didFinish) {
            await ConnectivityProbes.gateway(on: path, port: port)
        }
    }

    func endpoint(_ url: URL) {
        run(.httpsEndpoint) {
            await ConnectivityProbes.endpoint(url)
        }
    }

    func clearEndpointResult() { endpointResult = nil }

    func invalidate() {
        task?.cancel()
        task = nil
        running = nil
        gatewayResult = nil
        endpointResult = nil
    }

    private func run(_ target: ConnectivityCheck.Target, port: UInt16? = nil,
                     didFinish: (@MainActor (ConnectivityCheck) -> Void)? = nil,
                     operation: @escaping @Sendable () async -> ConnectivityCheck) {
        guard task == nil else { return }
        running = target
        task = Task { [weak self, simulation] in
            let result: ConnectivityCheck
            if simulation {
                do { try await Task.sleep(for: .milliseconds(250)) }
                catch { return }
                // A responding gateway and an unavailable endpoint can coexist.
                result = ConnectivityCheck(target: target, outcome: target == .gateway ? .connected : .httpStatus(503),
                                           milliseconds: target == .gateway ? 12 : 182, tcpPort: port)
            } else {
                result = await operation()
            }
            guard !Task.isCancelled, let self else { return }
            task = nil
            running = nil
            guard result.outcome != .cancelled else { return }
            switch result.target {
            case .gateway: gatewayResult = result
            case .httpsEndpoint: endpointResult = result
            }
            history.append(ConnectionHistory.Event(date: .now, kind: .connectivityCheck, summary: result.summary,
                                                   connectivity: result))
            didFinish?(result)
        }
    }
}
#endif
