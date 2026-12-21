import Foundation

public struct ConnectivityCheck: Codable, Equatable, Sendable {
    public enum Target: String, Codable, Sendable {
        case gateway, httpsEndpoint

        public var label: String {
            switch self {
            case .gateway: "Wi-Fi gateway"
            case .httpsEndpoint: "HTTPS endpoint"
            }
        }
    }

    public enum Outcome: Codable, Equatable, Sendable {
        case connected
        case portRefused
        case httpStatus(Int)
        case timedOut
        case noGateway
        case localNetworkDenied
        case failed
        case cancelled
    }

    public let target: Target
    public let outcome: Outcome
    public let milliseconds: Int?
    public let tcpPort: UInt16?
    /// Absent in archives written before automatic checks existed.
    private let scheduled: Bool?

    public init(target: Target, outcome: Outcome, milliseconds: Int? = nil, tcpPort: UInt16? = nil,
                automatic: Bool = false) {
        self.target = target
        self.outcome = outcome
        self.milliseconds = milliseconds
        self.tcpPort = tcpPort
        scheduled = automatic ? true : nil
    }

    public var automatic: Bool { scheduled ?? false }

    public var summary: String {
        let result: String
        switch outcome {
        case .connected: result = "TCP connected"
        case .portRefused: result = "TCP port refused the connection"
        case .httpStatus(let status): result = "HTTP \(status)"
        case .timedOut: result = "check timed out"
        case .noGateway: result = "no IP gateway found on the Wi-Fi path"
        case .localNetworkDenied: result = "macOS blocked local network access"
        case .failed:
            result = target == .gateway ? "TCP connection failed" : "no HTTPS response received"
        case .cancelled: result = "check cancelled"
        }
        let duration = milliseconds.map { " (\($0) ms)" } ?? ""
        let port = tcpPort.map { " on port \($0)" } ?? ""
        return "\(automatic ? "Automatic check · " : "")\(target.label)\(port): \(result)\(duration)."
    }

    /// What to try next, for outcomes whose cause the user can act on.
    public var guidance: String? {
        switch outcome {
        case .localNetworkDenied:
            "Allow SwitchNET in System Settings › Privacy & Security › Local Network, then check again. A rebuilt or re-signed app may need to be allowed again."
        case .timedOut where target == .gateway:
            "The gateway didn't answer. If macOS shows a Local Network prompt for SwitchNET, allow it and check again; otherwise try the other port."
        default:
            nil
        }
    }

    public static func endpointURL(from input: String) -> URL? {
        let address = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty,
              let components = URLComponents(string: address),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              components.port.map({ (1 ... 65_535).contains($0) }) ?? true
        else { return nil }
        return components.url
    }
}
