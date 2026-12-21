import Foundation

/// Decides a gateway check's outcome from the connection states and path updates it observes.
///
/// macOS can block a local connection after it is already waiting, while a Local Network prompt
/// is open or after access was denied. That block appears as a path update rather than a new
/// connection state, so a check that only looked at state changes ran into its time limit and
/// reported a timeout. The tracker remembers a block from either source.
public struct GatewayProbeTracker: Sendable {
    public enum Observation: Sendable, Equatable {
        case ready
        case refused
        /// The connection is waiting; `localNetworkBlocked` reflects the path at that moment.
        case waiting(localNetworkBlocked: Bool)
        /// The connection's path changed without a state change.
        case path(localNetworkBlocked: Bool)
        case failed
        case cancelled
    }

    private var waiting = false
    private var localNetworkBlocked = false

    public init() {}

    /// Returns the check's outcome as soon as one is known, or nil to keep waiting.
    public mutating func observe(_ observation: Observation) -> ConnectivityCheck.Outcome? {
        switch observation {
        case .ready: return .connected
        case .refused: return .portRefused
        case .failed: return localNetworkBlocked ? .localNetworkDenied : .failed
        case .cancelled: return .cancelled
        case .waiting(let blocked):
            waiting = true
            localNetworkBlocked = localNetworkBlocked || blocked
        case .path(let blocked):
            localNetworkBlocked = localNetworkBlocked || blocked
        }
        return waiting && localNetworkBlocked ? .localNetworkDenied : nil
    }

    /// The outcome when the time limit passes; `localNetworkBlocked` is the path at that moment.
    public mutating func outcomeAtTimeout(localNetworkBlocked blocked: Bool) -> ConnectivityCheck.Outcome {
        localNetworkBlocked || blocked ? .localNetworkDenied : .timedOut
    }
}
