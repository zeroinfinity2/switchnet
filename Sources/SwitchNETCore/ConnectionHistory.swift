import Foundation

public struct ConnectionHistory: Codable, Equatable, Sendable {
    public struct Measurement: Codable, Equatable, Identifiable, Sendable {
        public var id = UUID()
        public let date: Date
        public let rssi: Int
        public let noise: Int?
        public let channel: Int?
        public let rate: Double?

        public init(date: Date, rssi: Int, noise: Int? = nil, channel: Int? = nil, rate: Double? = nil) {
            self.date = date
            self.rssi = rssi
            self.noise = noise
            self.channel = channel
            self.rate = rate.flatMap { $0.isFinite ? $0 : nil }
        }
    }

    public struct Event: Codable, Equatable, Identifiable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case connected, disconnected, sleep, wake, routeAvailable, routeUnavailable
            case scanFailed, scanRecovered, waiting, stayed, evaluating, recommended, connectivityCheck, vpnChanged
            case localNetworkChanged, associationExperiment, manualSwitch, automaticSwitch, switchingModeChanged
        }

        public var id = UUID()
        public let date: Date
        public let kind: Kind
        public let summary: String
        public let improvement: Int?
        public let observations: Int?
        public let connectivity: ConnectivityCheck?
        public let recommendationBasis: RecommendationBasis?
        public let localNetwork: LocalNetworkStatus?

        public init(date: Date, kind: Kind, summary: String, improvement: Int? = nil, observations: Int? = nil,
                    connectivity: ConnectivityCheck? = nil, recommendationBasis: RecommendationBasis? = nil,
                    localNetwork: LocalNetworkStatus? = nil) {
            self.date = date
            self.kind = kind
            self.summary = summary
            self.improvement = improvement
            self.observations = observations
            self.connectivity = connectivity
            self.recommendationBasis = recommendationBasis
            self.localNetwork = localNetwork
        }
    }

    public static let measurementLimit = 2_160
    public static let eventLimit = 300

    public private(set) var measurements: [Measurement] = []
    public private(set) var events: [Event] = []
    public private(set) var performanceProfiles: PerformanceProfiles?

    public init(performanceProfiles: PerformanceProfiles? = nil) {
        self.performanceProfiles = performanceProfiles
    }

    public mutating func append(_ measurement: Measurement) {
        measurements.append(measurement)
        if measurements.count > Self.measurementLimit { measurements.removeFirst() }
    }

    public mutating func append(_ event: Event) {
        events.append(event)
        if events.count > Self.eventLimit { events.removeFirst() }
    }

    public mutating func recordLink(_ link: Link, at date: Date) {
        if let rssi = link.signal.rssi {
            append(Measurement(date: date, rssi: rssi, noise: link.signal.noise,
                               channel: link.signal.channel, rate: link.rate))
        }
        guard link.state == .connected, link.network != nil else { return }
        if performanceProfiles == nil { performanceProfiles = PerformanceProfiles() }
        performanceProfiles?.record(link, at: date)
    }

    public mutating func recordGateway(_ check: ConnectivityCheck, on link: Link, at date: Date) {
        if performanceProfiles == nil { performanceProfiles = PerformanceProfiles() }
        performanceProfiles?.recordGateway(check, on: link, at: date)
    }

    /// See `PerformanceProfiles.adoptSavedProfiles`.
    @discardableResult
    public mutating func adoptSavedProfiles(_ saved: Set<NetworkID>) -> Bool {
        performanceProfiles?.adoptSavedProfiles(saved) ?? false
    }

    /// The current run may have captured events before the archive finished loading.
    public mutating func restoreEarlier(_ archived: Self) {
        measurements = Array((archived.measurements + measurements).suffix(Self.measurementLimit))
        events = Array((archived.events + events).suffix(Self.eventLimit))
        performanceProfiles = performanceProfiles ?? archived.performanceProfiles
    }
}

public actor HistoryFile {
    private struct Archive: Codable {
        let schemaVersion: Int
        let history: ConnectionHistory
    }

    private enum ArchiveError: Error { case unsupportedVersion }

    private let url: URL
    private var lastSavedRevision = 0

    public init(url: URL) { self.url = url }

    public func load() throws -> ConnectionHistory {
        do {
            let archive = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: url))
            guard archive.schemaVersion == 1 else { throw ArchiveError.unsupportedVersion }
            return archive.history
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return ConnectionHistory()
        }
    }

    public func save(_ history: ConnectionHistory, revision: Int) throws {
        guard revision > lastSavedRevision else { return }
        let data = try JSONEncoder().encode(Archive(schemaVersion: 1, history: history))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
        lastSavedRevision = revision
    }
}

public struct DiagnosticReport: Encodable, Sendable {
    private struct Measurement: Encodable, Sendable {
        let date: Date
        let rssi: Int
        let noise: Int?
        let channel: Int?
        let rate: Double?
    }

    private struct Event: Encodable, Sendable {
        let date: Date
        let kind: ConnectionHistory.Event.Kind
        let improvement: Int?
        let observations: Int?
        let connectivity: ConnectivityCheck?
        let recommendationBasis: RecommendationBasis?
        let localNetwork: LocalNetworkStatus?
    }

    private let schemaVersion = 1
    private let exportedAt: Date
    private let appVersion: String
    private let operatingSystem: String
    private let simulation: Bool
    private let measurements: [Measurement]
    private let events: [Event]

    public init(history: ConnectionHistory, appVersion: String, operatingSystem: String, simulation: Bool,
                exportedAt: Date = .now) {
        self.exportedAt = exportedAt
        self.appVersion = appVersion
        self.operatingSystem = operatingSystem
        self.simulation = simulation
        measurements = history.measurements.map {
            Measurement(date: $0.date, rssi: $0.rssi, noise: $0.noise, channel: $0.channel, rate: $0.rate)
        }
        events = history.events.map {
            Event(date: $0.date, kind: $0.kind, improvement: $0.improvement, observations: $0.observations,
                  connectivity: $0.connectivity, recommendationBasis: $0.recommendationBasis,
                  localNetwork: $0.localNetwork)
        }
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
