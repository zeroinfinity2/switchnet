#if os(macOS)
import Foundation
import Network
import SwitchNETCore

enum ConnectivityProbes {
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    /// Serializes the tracker between the connection's handlers and the time limit.
    private final class LockedTracker: @unchecked Sendable {
        private let lock = NSLock()
        private var tracker = GatewayProbeTracker()

        func observe(_ observation: GatewayProbeTracker.Observation) -> ConnectivityCheck.Outcome? {
            lock.withLock { tracker.observe(observation) }
        }

        func outcomeAtTimeout(localNetworkBlocked: Bool) -> ConnectivityCheck.Outcome {
            lock.withLock { tracker.outcomeAtTimeout(localNetworkBlocked: localNetworkBlocked) }
        }
    }

    private static func blocked(_ path: NWPath?) -> Bool { path?.unsatisfiedReason == .localNetworkDenied }

    static func gateway(on path: NWPath?, port: NWEndpoint.Port) async -> ConnectivityCheck {
        guard let path, path.status == .satisfied,
              let host = path.gateways.lazy.compactMap({ gateway -> NWEndpoint.Host? in
                  guard case .hostPort(let host, _) = gateway else { return nil }
                  switch host {
                  case .ipv4, .ipv6: return host
                  default: return nil
                  }
              }).first
        else { return ConnectivityCheck(target: .gateway, outcome: .noGateway, tcpPort: port.rawValue) }

        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .wifi
        parameters.prohibitConstrainedPaths = true
        let connection = NWConnection(host: host, port: port, using: parameters)
        let (states, continuation) = AsyncStream.makeStream(of: ConnectivityCheck.Outcome.self, bufferingPolicy: .bufferingOldest(1))
        let tracker = LockedTracker()

        connection.stateUpdateHandler = { [weak connection] state in
            let observation: GatewayProbeTracker.Observation
            switch state {
            case .ready: observation = .ready
            case .waiting(.posix(.ECONNREFUSED)), .failed(.posix(.ECONNREFUSED)): observation = .refused
            case .waiting: observation = .waiting(localNetworkBlocked: blocked(connection?.currentPath))
            case .failed: observation = .failed
            case .cancelled: observation = .cancelled
            default: return
            }
            if let outcome = tracker.observe(observation) {
                continuation.yield(outcome)
                continuation.finish()
            }
        }
        // A Local Network block can arrive as a path update while the connection keeps waiting.
        connection.pathUpdateHandler = { path in
            if let outcome = tracker.observe(.path(localNetworkBlocked: blocked(path))) {
                continuation.yield(outcome)
                continuation.finish()
            }
        }
        let start = ContinuousClock.now
        connection.start(queue: .global(qos: .utility))
        defer {
            connection.cancel()
            continuation.finish()
        }

        let outcome = await withTaskGroup(of: ConnectivityCheck.Outcome.self) { group in
            group.addTask {
                for await outcome in states { return outcome }
                return .cancelled
            }
            group.addTask {
                do { try await Task.sleep(for: .seconds(5)) }
                catch { return .cancelled }
                return tracker.outcomeAtTimeout(localNetworkBlocked: blocked(connection.currentPath))
            }
            let result = await group.next() ?? .cancelled
            group.cancelAll()
            return result
        }

        return result(target: .gateway, outcome: outcome, start: start, tcpPort: port.rawValue)
    }

    static func endpoint(_ url: URL) async -> ConnectivityCheck {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 5
        config.allowsConstrainedNetworkAccess = false
        config.allowsCellularAccess = false
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "HEAD"
        let start = ContinuousClock.now
        let outcome: ConnectivityCheck.Outcome
        do {
            let (_, response) = try await session.data(for: request)
            if let response = response as? HTTPURLResponse {
                outcome = .httpStatus(response.statusCode)
            } else {
                outcome = .failed
            }
        } catch let error as URLError {
            switch error.code {
            case .timedOut: outcome = .timedOut
            case .cancelled: outcome = .cancelled
            default: outcome = .failed
            }
        } catch {
            outcome = .failed
        }
        return result(target: .httpsEndpoint, outcome: outcome, start: start)
    }

    private static func result(target: ConnectivityCheck.Target, outcome: ConnectivityCheck.Outcome,
                               start: ContinuousClock.Instant, tcpPort: UInt16? = nil) -> ConnectivityCheck {
        let duration = start.duration(to: .now).components
        let milliseconds = Int(duration.seconds * 1_000 + duration.attoseconds / 1_000_000_000_000_000)
        return ConnectivityCheck(target: target, outcome: outcome, milliseconds: milliseconds, tcpPort: tcpPort)
    }
}
#endif
