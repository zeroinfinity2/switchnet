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

    @ObservationIgnored private var automaticFilter = AutomaticCheckChangeFilter()

    func gateway(on path: NWPath?, port: NWEndpoint.Port, automatic: Bool = false,
                 didFinish: @escaping @MainActor (ConnectivityCheck) -> Void) {
        run(.gateway, port: port.rawValue, automatic: automatic, didFinish: didFinish) {
            await ConnectivityProbes.gateway(on: path, port: port)
        }
    }

    func endpoint(_ url: URL, automatic: Bool = false) {
        run(.httpsEndpoint, automatic: automatic) {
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
        automaticFilter.reset()
    }

    private func run(_ target: ConnectivityCheck.Target, port: UInt16? = nil, automatic: Bool,
                     didFinish: (@MainActor (ConnectivityCheck) -> Void)? = nil,
                     operation: @escaping @Sendable () async -> ConnectivityCheck) {
        guard task == nil else { return }
        running = target
        task = Task { [weak self, simulation] in
            let measured: ConnectivityCheck
            if simulation {
                do { try await Task.sleep(for: .milliseconds(250)) }
                catch { return }
                // A responding gateway and an unavailable endpoint can coexist.
                measured = ConnectivityCheck(target: target, outcome: target == .gateway ? .connected : .httpStatus(503),
                                             milliseconds: target == .gateway ? 12 : 182, tcpPort: port)
            } else {
                measured = await operation()
            }
            let result = ConnectivityCheck(target: measured.target, outcome: measured.outcome,
                                           milliseconds: measured.milliseconds, tcpPort: measured.tcpPort,
                                           automatic: automatic)
            guard !Task.isCancelled, let self else { return }
            task = nil
            running = nil
            guard result.outcome != .cancelled else { return }
            switch result.target {
            case .gateway: gatewayResult = result
            case .httpsEndpoint: endpointResult = result
            }
            if !automatic || automaticFilter.shouldRecord(result) {
                history.append(ConnectionHistory.Event(date: .now, kind: .connectivityCheck, summary: result.summary,
                                                       connectivity: result))
            }
            didFinish?(result)
        }
    }
}
#endif
