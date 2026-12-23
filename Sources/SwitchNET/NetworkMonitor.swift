#if os(macOS)
import AppKit
import CoreLocation
import Network
import Observation
import OSLog
import SwitchNETCore

@MainActor @Observable
final class NetworkMonitor: NSObject, CLLocationManagerDelegate {
    enum MenuText: String, CaseIterable, Identifiable {
        case icon = "Icon only", rssi = "Signal strength", ssid = "Network name"
        var id: Self { self }
    }

    enum Logging: String, CaseIterable, Identifiable {
        case standard = "Standard", detailed = "Detailed"
        var id: Self { self }
    }

    private(set) var link = Link(state: .unavailable)
    private(set) var nearbyAccessPoints: [Candidate] = []
    private(set) var savedProfiles: Set<NetworkID> = []
    private(set) var decision: Decision = .waiting("Checking your Wi-Fi…") {
        didSet { recommendationNotifications.observe(decision) }
    }
    private(set) var scanError: String?
    private(set) var scanning = false
    private(set) var path = "Checking Wi-Fi route"
    private(set) var authorization: CLAuthorizationStatus = .notDetermined
    private(set) var sleeping = false
    private(set) var vpnStatus: VPNStatus = .unknown
    private(set) var localNetwork: LocalNetworkStatus = .unavailable

    var policy: SwitchingPolicy {
        didSet {
            guard policy != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(policy), forKey: "policy")
            engine.invalidateScan()
            connectivity.invalidate()
            if loop != nil && !sleeping {
                decision = .waiting("Updating for your new settings…")
                scanNow()
            }
        }
    }
    var menuText: MenuText {
        didSet {
            defaults.set(menuText.rawValue, forKey: "menuText")
            onStatusChange?()
        }
    }
    var logging: Logging {
        didSet { defaults.set(logging.rawValue, forKey: "logging") }
    }
    var automaticChecks: AutomaticChecks {
        didSet {
            guard automaticChecks != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(automaticChecks), forKey: "automaticChecks")
            if automaticChecks.enabled && !oldValue.enabled { schedule = AutomaticCheckSchedule() }
        }
    }

    let mock: Bool
    let history: HistoryStore
    let connectivity: ConnectivityChecks
    let credentialStorage: NetworkCredentialStorage
    let recommendationNotifications: RecommendationNotifications
    @ObservationIgnored var onStatusChange: (() -> Void)?
    @ObservationIgnored private let provider: any WiFiProvider
    @ObservationIgnored private let location: CLLocationManager?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let logger = Logger(subsystem: "local.switchnet", category: "monitor")
    @ObservationIgnored private let route: NWPathMonitor?
    @ObservationIgnored private var engine = SwitchingEngine()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var lastScanAttempt = Date.distantPast
    @ObservationIgnored private var lastIdentity: NetworkID?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var observedPath: NWPath?
    @ObservationIgnored private let vpnProvider: any VPNStatusProvider
    @ObservationIgnored private var vpnGeneration = 0
    @ObservationIgnored private let localNetworkProvider: any LocalNetworkProvider
    @ObservationIgnored private var schedule = AutomaticCheckSchedule()

    init(scenario: MockWiFiProvider.Scenario?, vpnProvider: (any VPNStatusProvider)? = nil) {
        mock = scenario != nil
        self.vpnProvider = vpnProvider ?? scenario.map { MockVPNProvider(status: $0.vpnStatus) }
            ?? MacOSVPNProvider()
        let history = HistoryStore(persistent: scenario == nil,
                                   simulatedProfiles: scenario == nil ? nil : MockWiFiProvider.exampleProfiles(at: .now))
        self.history = history
        connectivity = ConnectivityChecks(simulation: scenario != nil, history: history)
        credentialStorage = NetworkCredentialStorage(simulation: scenario != nil)
        localNetworkProvider = scenario.map { MockLocalNetworkProvider(status: $0.localNetworkState) }
            ?? MacOSLocalNetworkProvider()
        if let scenario {
            provider = MockWiFiProvider(scenario: scenario)
            location = nil
            route = nil
            defaults = UserDefaults(suiteName: "local.switchnet.simulation") ?? .standard
        } else {
            provider = MacOSWiFiProvider()
            location = CLLocationManager()
            route = NWPathMonitor(requiredInterfaceType: .wifi)
            defaults = .standard
        }
        recommendationNotifications = RecommendationNotifications(defaults: defaults, simulation: scenario != nil)
        policy = defaults.data(forKey: "policy")
            .flatMap { try? JSONDecoder().decode(SwitchingPolicy.self, from: $0) } ?? SwitchingPolicy()
        menuText = defaults.string(forKey: "menuText").flatMap(MenuText.init(rawValue:)) ?? .icon
        logging = defaults.string(forKey: "logging").flatMap(Logging.init(rawValue:)) ?? .standard
        automaticChecks = defaults.data(forKey: "automaticChecks")
            .flatMap { try? JSONDecoder().decode(AutomaticChecks.self, from: $0) } ?? AutomaticChecks()
        manualSwitchingEnabled = defaults.bool(forKey: "manualSwitching")
        switchingMode = defaults.string(forKey: "switchingMode").flatMap(SwitchingMode.init(rawValue:)) ?? .monitorOnly
        pausedUntil = defaults.object(forKey: "pausedUntil") as? Date
        super.init()
        location?.delegate = self
        authorization = location?.authorizationStatus ?? .authorizedAlways
        if mock { path = "Simulated Wi-Fi route" }
    }

    var authorized: Bool {
        mock || authorization == .authorizedAlways
    }

    /// macOS marks the Wi-Fi path expensive on a Personal Hotspot.
    var onHotspot: Bool { link.state == .connected && observedPath?.isExpensive == true }

    /// Saved networks last seen advertising a phone hotspot, including the current one.
    var hotspots: Set<NetworkID> {
        var set = Set(nearbyAccessPoints.filter(\.isHotspot).map(\.network))
        if onHotspot, let network = link.network { set.insert(network) }
        return set
    }

    var known: [Candidate] {
        Dictionary(grouping: nearbyAccessPoints, by: \.network).values.compactMap { items in
            items.max { ($0.signal.rssi ?? -200) < ($1.signal.rssi ?? -200) }
        }.sorted { ($0.signal.rssi ?? -200) > ($1.signal.rssi ?? -200) }
    }

    var canCheckConnectivity: Bool {
        !sleeping && link.state == .connected && connectivity.running == nil
            && policy.vpnBehavior.allowsRecommendations(status: vpnStatus)
    }

    func checkGateway(port: UInt16, automatic: Bool = false, then next: (@MainActor () -> Void)? = nil) {
        guard canCheckConnectivity, let port = NWEndpoint.Port(rawValue: port) else { return }
        let testedLink = link
        let testedPath = observedPath
        let token = generation
        let vpnToken = vpnGeneration
        connectivity.gateway(on: testedPath, port: port, automatic: automatic) { [weak self] check in
            next?()
            guard check.outcome == .connected, testedLink.network != nil else { return }
            Task { [weak self] in
                guard let self else { return }
                let confirmed = await provider.sample()
                let confirmedVPN = await vpnProvider.sample()
                guard token == generation, authorized, !sleeping, loop != nil,
                      confirmed.state == .connected, confirmed.network == testedLink.network,
                      confirmed.bssid == testedLink.bssid, vpnToken == vpnGeneration,
                      vpnStatus == .notDetected, confirmedVPN == .notDetected, link.network == testedLink.network,
                      link.bssid == testedLink.bssid, observedPath == testedPath
                else { return }
                history.recordGateway(check, on: confirmed, at: .now)
            }
        }
    }

    func checkEndpoint(_ url: URL, automatic: Bool = false) {
        guard canCheckConnectivity else { return }
        connectivity.endpoint(url, automatic: automatic)
    }

    private func runAutomaticChecksIfDue() {
        let settings = automaticChecks
        guard schedule.isDue(at: .now, settings: settings, eligible: canCheckConnectivity && authorized) else { return }
        schedule.recordRun(at: .now)
        let token = generation
        let endpoint = settings.endpointURL
        checkGateway(port: settings.gatewayPort, automatic: true) { [weak self] in
            guard let self, let endpoint, token == generation, automaticChecks.enabled else { return }
            checkEndpoint(endpoint, automatic: true)
        }
    }

    var stateIcon: String {
        if sleeping { return "pause.circle" }
        // A failed scan says nothing about the connection, which can be fine.
        if link.state == .disabled || link.state == .unavailable { return "wifi.slash" }
        if let rssi = link.signal.rssi, link.state == .connected {
            return Double(rssi) < policy.weakThreshold ? "wifi.exclamationmark" : "arrow.left.arrow.right"
        }
        return "arrow.left.arrow.right"
    }

    func start() {
        guard loop == nil else { return }
        // Metadata only: which networks have SwitchNET stored copies, for manual switching.
        if !mock { credentialStorage.run(.list, known: [], excluded: []) }
        scheduleResume()
        loop = Task { [weak self, history] in
            await history.restore()
            guard !Task.isCancelled else { return }
            self?.startRouteMonitor()
            while !Task.isCancelled {
                guard let interval = await self?.tick() else { break }
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    func stop() {
        credentialStorage.invalidate()
        loop?.cancel()
        loop = nil
        route?.cancel()
        connectivity.invalidate()
        recommendationNotifications.cancelDelivery()
        generation += 1
    }

    private func startRouteMonitor() {
        route?.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self, loop != nil else { return }
                if let observedPath, observedPath.status != path.status || observedPath.gateways != path.gateways {
                    connectivity.invalidate()
                }
                observedPath = path
                let text = available ? "Wi-Fi route available" : "Wi-Fi route unavailable"
                guard self.path != text else { return }
                self.path = text
                record(available ? .routeAvailable : .routeUnavailable, text + ".")
            }
        }
        route?.start(queue: DispatchQueue(label: "local.switchnet.path", qos: .utility))
    }

    private func tick() async -> Double {
        if !sleeping { await refresh() }
        return policy.sampleInterval
    }

    func setSleeping(_ value: Bool) {
        guard loop != nil else { return }
        credentialStorage.invalidate()
        sleeping = value
        vpnStatus = .unknown
        vpnGeneration += 1
        connectivity.invalidate()
        schedule.restart(at: .now)
        localNetwork = .unavailable
        generation += 1
        engine.suspend()
        nearbyAccessPoints = []
        savedProfiles = []
        lastScanAttempt = .distantPast
        decision = .waiting(value ? "Paused while your Mac sleeps." : "Checking your Wi-Fi after waking up…")
        record(value ? .sleep : .wake, decision.explanation)
        onStatusChange?()
        if !sleeping { scanNow() }
    }

    func scanNow() {
        lastScanAttempt = .distantPast
        Task { await refresh() }
    }

    func associationPreflight(candidate: NetworkID) async -> AssociationPreflight? {
        guard !mock, !sleeping, !refreshing, let provider = provider as? MacOSWiFiProvider else { return nil }
        refreshing = true
        scanning = true
        let token = generation
        let checkedPolicy = policy
        let checkedAuthorization = authorized
        defer {
            refreshing = false
            scanning = false
            onStatusChange?()
            if token != generation, loop != nil, !sleeping { scanNow() }
        }
        let vpnBefore = await vpnProvider.sample()
        let report = await provider.associationPreflight(candidate: candidate, authorized: checkedAuthorization,
                                                       policy: checkedPolicy, vpnStatus: vpnBefore)
        let vpnAfter = await vpnProvider.sample()
        guard !Task.isCancelled, token == generation, checkedPolicy == policy,
              checkedAuthorization == authorized, vpnBefore == vpnAfter else { return nil }
        return report
    }

    @ObservationIgnored private lazy var associationExperiment =
        AssociationExperiment(controller: MacOSAssociationController())
    private(set) var associationRunning = false

    enum AssociationExperimentRun: Sendable {
        case notReady(AssociationPreflight?)
        case finished(AssociationExperiment.Result)
    }

    /// The settings experiment: any credential source, outcome-only history without network names.
    func runAssociationExperiment(candidate: NetworkID, source: AssociationCredentialSource) async -> AssociationExperimentRun {
        let run = await join(candidate, source: source)
        if case .finished(let result) = run {
            record(.associationExperiment, "Association experiment finished: \(AssociationExperimentText.outcome(result.outcome)).")
        }
        return run
    }

    // MARK: Manual switching

    var manualSwitchingEnabled: Bool {
        didSet { defaults.set(manualSwitchingEnabled, forKey: "manualSwitching") }
    }
    /// The last menu bar switch, shown in the popover until the next decision.
    private(set) var manualSwitchResult: (candidate: NetworkID, message: String, succeeded: Bool, hotspot: Bool, wrongPassword: Bool)?
    /// Set from the click until the switch finishes, including any wait for a scan in progress.
    private(set) var switchPending = false

    func manualSwitchIneligibility(to candidate: NetworkID) -> ManualSwitching.Ineligible? {
        ManualSwitching.check(enabled: manualSwitchingEnabled && !mock, previous: link.network, candidate: candidate,
                              stored: credentialStorage.storedNetworks, policy: policy, vpnStatus: vpnStatus,
                              busy: associationRunning || switchPending || sleeping,
                              disconnected: link.state == .disconnected, requiresPreviousCopy: false)
    }

    /// Whether SwitchNET can rejoin the current network itself. Otherwise a failed manual switch relies on macOS.
    var canRestoreCurrentNetwork: Bool { link.network.map(credentialStorage.storedNetworks.contains) ?? false }

    /// A user-initiated switch to a recommended network, using its stored copy. A failed switch goes back with the
    /// current network's copy if there is one, and otherwise through macOS.
    func switchNetwork(to candidate: NetworkID) {
        guard manualSwitchIneligibility(to: candidate) == nil else { return }
        performSwitch(to: candidate, automatic: false)
    }

    // MARK: Automatic switching

    var switchingMode: SwitchingMode {
        didSet {
            guard switchingMode != oldValue else { return }
            defaults.set(switchingMode.rawValue, forKey: "switchingMode")
            record(.switchingModeChanged, "Switching mode set to \(switchingMode.rawValue).")
            considerAutomaticSwitch()
        }
    }
    /// `.distantFuture` pauses until resumed. Persisted so a pause survives relaunch.
    private(set) var pausedUntil: Date? {
        didSet { defaults.set(pausedUntil, forKey: "pausedUntil") }
    }
    /// Why the last recommendation was not acted on automatically, for the menu bar.
    private(set) var automaticHold: AutomaticSwitching.Hold?
    @ObservationIgnored private var memory = SwitchingMemory()
    /// A hotspot SwitchNET is asking to join, shown in the menu bar and in a notification.
    private(set) var hotspotOffer: NetworkID?

    func hotspotOfferIneligibility(_ candidate: NetworkID) -> ManualSwitching.Ineligible? {
        ManualSwitching.check(enabled: !mock, previous: link.network, candidate: candidate,
                              stored: credentialStorage.storedNetworks, policy: policy, vpnStatus: vpnStatus,
                              busy: associationRunning || switchPending || sleeping,
                              disconnected: link.state == .disconnected)
    }

    func acceptHotspotOffer() {
        guard let candidate = hotspotOffer, hotspotOfferIneligibility(candidate) == nil else { return }
        hotspotOffer = nil
        recommendationNotifications.withdrawHotspotQuestion()
        performSwitch(to: candidate, automatic: false)
    }

    func declineHotspotOffer() {
        guard let candidate = hotspotOffer else { return }
        memory.declineHotspot(candidate, at: .now)
        hotspotOffer = nil
        recommendationNotifications.withdrawHotspotQuestion()
        record(.manualSwitch, "You chose not to join a personal hotspot. SwitchNET won’t ask again for 30 minutes.")
    }

    private func updateHotspotOffer() {
        let offer = memory.hotspotOffer(for: decision, hotspots: hotspots, now: .now)
        guard offer != hotspotOffer else { return }
        hotspotOffer = offer
        if let offer {
            if hotspotOfferIneligibility(offer) == nil, memory.shouldNotify(aboutHotspot: offer, at: .now) {
                recommendationNotifications.cancelDelivery()
                recommendationNotifications.askToJoinHotspot(named: offer.name)
            }
        } else {
            recommendationNotifications.withdrawHotspotQuestion()
        }
    }
    @ObservationIgnored private var resumeTask: Task<Void, Never>?

    var isPaused: Bool { pausedUntil.map { $0 > .now } ?? false }

    /// Pauses automatic switching for `duration` seconds, or until resumed when nil.
    func pauseAutomaticSwitching(for duration: Double?) {
        pausedUntil = duration.map { Date.now.addingTimeInterval($0) } ?? .distantFuture
        record(.switchingModeChanged, duration.map { "Automatic switching paused for \(Int($0 / 60)) minutes." }
            ?? "Automatic switching paused until resumed.")
        scheduleResume()
        considerAutomaticSwitch()
    }

    func resumeAutomaticSwitching() {
        guard pausedUntil != nil else { return }
        pausedUntil = nil
        resumeTask?.cancel()
        record(.switchingModeChanged, "Automatic switching resumed.")
        considerAutomaticSwitch()
    }

    private func scheduleResume() {
        resumeTask?.cancel()
        guard let pausedUntil, pausedUntil != .distantFuture else { return }
        resumeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, pausedUntil.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self, self.pausedUntil == pausedUntil else { return }
            self.pausedUntil = nil
            record(.switchingModeChanged, "Automatic switching resumed after the pause.")
            considerAutomaticSwitch()
        }
    }

    private func avoided(_ network: NetworkID?) {
        guard let network else { return }
        record(.automaticSwitch, "The switch to \(network.name) didn’t last, so SwitchNET won’t suggest it again for a day.")
    }

    /// Acts on the current recommendation when the mode allows it and every safeguard passes.
    private func considerAutomaticSwitch() {
        updateHotspotOffer()
        let result = AutomaticSwitching.check(
            mode: switchingMode, decision: decision, currentRSSI: link.signal.rssi, policy: policy,
            pausedUntil: pausedUntil, attempts: memory.attempts, userChoiceAt: memory.userChoiceAt,
            hotspots: hotspots, connected: link.state == .connected, now: .now,
            eligibility: { [unowned self] candidate in
                ManualSwitching.check(enabled: !mock, previous: link.network, candidate: candidate,
                                      stored: credentialStorage.storedNetworks, policy: policy, vpnStatus: vpnStatus,
                                      busy: associationRunning || switchPending || sleeping || credentialStorage.running,
                                      needingPermission: credentialStorage.needingPermission)
            })
        switch result {
        case .failure(let hold):
            automaticHold = hold == .noRecommendation || hold == .monitorOnly ? nil : hold
            // Unlocking the keychain is enough to lift this hold.
            if hold == .ineligible(.permission), !associationRunning, !switchPending {
                Task { await credentialStorage.refreshPermission() }
            }
        case .success(let candidate):
            automaticHold = nil
            // The "Wi-Fi switched" notification replaces the recommendation alert queued by this decision.
            recommendationNotifications.cancelDelivery()
            performSwitch(to: candidate, automatic: true)
        }
    }

    private func performSwitch(to candidate: NetworkID, automatic: Bool) {
        manualSwitchResult = nil
        switchPending = true
        let previous = link.network
        let joiningHotspot = hotspots.contains(candidate)
        Task {
            if automatic {
                await credentialStorage.refreshPermission()
                guard credentialStorage.needingPermission.isDisjoint(with: [candidate, previous].compactMap { $0 }) else {
                    switchPending = false
                    automaticHold = .ineligible(.permission)
                    return
                }
            }
            let run = await join(candidate, source: .storedCopy, allowDisconnected: !automatic)
            if case .finished(let result) = run {
                let accepted = if case .accepted = result.outcome { true } else { false }
                avoided(memory.switchFinished(to: candidate, from: previous, accepted: accepted, automatic: automatic, at: .now))
            }
            switchPending = false
            var message: String
            var detail = ""
            var wrongPassword = false
            var succeeded = false
            var joinRan = true
            switch run {
            case .notReady(let report):
                joinRan = false
                // Nothing was joined, so this doesn't use up an attempt. Wait out the failure cooldown before rechecking.
                if automatic { engine.lastFailure[candidate] = .now }
                message = "Didn’t switch to \(candidate.name) because "
                    + (report?.issues.first?.plainReason ?? "SwitchNET was busy. Try again in a moment") + "."
            case .finished(let result):
                if case .accepted = result.outcome {
                    succeeded = true
                    engine.lastSuccessfulSwitch = .now
                    message = automatic ? "Switched automatically to \(candidate.name)." : "Switched to \(candidate.name)."
                } else {
                    if case .failed = result.outcome { engine.lastFailure[candidate] = .now }
                    message = SwitchFailureText.message(result.outcome, network: candidate.name) ?? ""
                    wrongPassword = SwitchFailureText.suggestsWrongPassword(result.outcome)
                    detail = SwitchFailureText.code(result.outcome).map { " (Error \($0))" } ?? ""
                    logger.error("Switch did not complete: \(AssociationExperimentText.outcome(result.outcome), privacy: .public)")
                    // Phones stop broadcasting a hotspot soon after the last device leaves, and apps can't wake it.
                    if joiningHotspot { message += " If your phone’s hotspot went to sleep, choose it in Wi-Fi Settings to wake it." }
                }
            }
            manualSwitchResult = (candidate, message, succeeded, joiningHotspot, wrongPassword)
            record(automatic ? .automaticSwitch : .manualSwitch, message + detail)
            if automatic, joinRan { recommendationNotifications.announceAutomaticSwitch(message, succeeded: succeeded) }
            try? await Task.sleep(for: .seconds(60))
            if manualSwitchResult?.message == message { manualSwitchResult = nil }
        }
    }

    /// Rechecks readiness immediately before joining, pauses monitoring for the run and
    /// stops at sleep, permission, VPN or monitoring changes.
    /// - Parameter allowDisconnected: Join with no current connection, and so nothing to restore. Only for user-approved switches.
    private func join(_ candidate: NetworkID, source: AssociationCredentialSource,
                      allowDisconnected: Bool = false) async -> AssociationExperimentRun {
        // A routine refresh or scan may be in flight when the user clicks; let it finish first.
        let deadline = ContinuousClock.now + .seconds(15)
        while refreshing, !associationRunning, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(250))
        }
        guard !mock, !sleeping, !refreshing, !associationRunning,
              link.network != nil || (allowDisconnected && link.state == .disconnected),
              let provider = provider as? MacOSWiFiProvider else { return .notReady(nil) }
        let previous = link.network
        refreshing = true
        associationRunning = true
        let token = generation
        defer {
            refreshing = false
            associationRunning = false
            // Reconcile the real interface state; the join changed it outside the monitor.
            generation += 1
            connectivity.invalidate()
            schedule.restart(at: .now)
            onStatusChange?()
            if loop != nil, !sleeping { scanNow() }
        }
        let vpn = await vpnProvider.sample()
        let report = await provider.associationPreflight(candidate: candidate, authorized: authorized,
                                                       policy: policy, vpnStatus: vpn,
                                                       allowDisconnected: allowDisconnected)
        guard token == generation, report.issues.isEmpty else { return .notReady(report) }
        let restorationSource: AssociationCredentialSource? =
            previous.map(credentialStorage.storedNetworks.contains) ?? true ? .storedCopy : nil
        let vpnProvider = vpnProvider
        let result = await associationExperiment.run(
            previous: previous, candidate: candidate, source: source, restorationSource: restorationSource,
            guardrails: { [weak self] in
                guard await vpnProvider.sample() == .notDetected else { return false }
                return await MainActor.run { [weak self] in
                    guard let self else { return false }
                    return token == generation && !sleeping && authorized
                }
            })
        return .finished(result)
    }

    func stopAssociationExperiment() {
        Task { await associationExperiment.requestStop() }
    }

    func requestLocation() {
        guard let location else { return }
        if authorization == .notDetermined {
            NSApp.activate(ignoringOtherApps: true)
            location.requestWhenInUseAuthorization()
        } else if !authorized, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
            NSWorkspace.shared.open(url)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            guard let self, let status = location?.authorizationStatus, authorization != status else { return }
            authorization = status
            generation += 1
            engine.invalidateScan()
            nearbyAccessPoints = []
            savedProfiles = []
            if !authorized {
                link = Link(state: link.state, signal: link.signal, rate: link.rate)
                decision = .waiting("SwitchNET can’t see network names yet.")
            }
            onStatusChange?()
            scanNow()
        }
    }

    private func refresh() async {
        guard loop != nil, history.isReady, !refreshing, !sleeping else { return }
        refreshing = true
        let token = generation
        defer {
            refreshing = false
            scanning = false
            onStatusChange?()
            if token != generation, loop != nil, !sleeping { scanNow() }
        }
        let sample = await provider.sample()
        let vpn = await vpnProvider.sample()
        guard token == generation else { return }
        if vpn != vpnStatus {
            vpnStatus = vpn
            vpnGeneration += 1
            connectivity.invalidate()
            schedule.restart(at: .now)
            decision = .waiting("Checking your VPN…")
            record(.vpnChanged, vpn.label + ".")
        }
        let updatedLink = authorized ? sample : Link(state: sample.state, signal: sample.signal, rate: sample.rate)
        if link.state != updatedLink.state || link.network != updatedLink.network || link.bssid != updatedLink.bssid {
            connectivity.invalidate()
            schedule.restart(at: .now)
            nearbyAccessPoints = []
            // Don't act on a recommendation, such as a hotspot, whose details were just cleared.
            if case .recommend = decision { decision = .waiting("Checking your Wi-Fi…") }
            lastScanAttempt = .distantPast
        }
        link = updatedLink
        if link.signal.rssi != nil || link.network != nil {
            history.recordLink(link, at: .now)
        }
        if let network = link.network, network != lastIdentity {
            record(.connected, "Connected to \(network.name).")
            lastIdentity = network
            lastScanAttempt = .distantPast
        }
        if link.state != .connected, lastIdentity != nil {
            record(.disconnected, "Wi-Fi connection lost.")
            lastIdentity = nil
            lastScanAttempt = .distantPast
        }
        await refreshLocalNetwork()
        guard token == generation else { return }

        var scan: Scan?
        if sample.state == .connected || sample.state == .disconnected {
            if authorized, Date.now.timeIntervalSince(lastScanAttempt) >= scanInterval(for: sample) {
                scanning = true
                lastScanAttempt = .now
                do {
                    let result = try await provider.scan()
                    guard token == generation else { return }
                    scan = result
                    savedProfiles = result.known
                    history.adoptSavedProfiles(result.known)
                    nearbyAccessPoints = result.nearby.filter {
                        result.known.contains($0.network) && $0.network.ssid != link.network?.ssid
                    }
                    if scanError != nil { record(.scanRecovered, "Looking for nearby networks again.") }
                    scanError = nil
                    if logging == .detailed {
                        logger.info("Wi-Fi scan completed with \(result.known.count) saved profiles and \(self.known.count) nearby alternatives.")
                    }
                } catch {
                    guard token == generation else { return }
                    let error = error as NSError
                    logger.error("Wi-Fi scan failed (\(error.domain, privacy: .public), \(error.code))")
                    if scanError == nil { record(.scanFailed, "Couldn’t look for nearby networks.") }
                    scanError = "Couldn’t look for nearby networks. Trying again shortly."
                    nearbyAccessPoints = []
                    savedProfiles = []
                    engine.invalidateScan()
                }
            }
        } else {
            scanError = nil
            nearbyAccessPoints = []
            savedProfiles = []
            lastScanAttempt = .distantPast
        }

        if let network = link.network { avoided(memory.connected(to: network, at: .now)) }
        engine.avoidedUntil = memory.avoidedUntil
        let updated = engine.evaluate(NetworkSnapshot(link: link, identifiersAvailable: authorized, date: .now,
                                                      onHotspot: onHotspot),
                                      freshScan: scan, policy: policy,
                                      profiles: history.snapshot.performanceProfiles ?? PerformanceProfiles(),
                                      vpnStatus: vpnStatus)
        if let scan {
            // Numbers are public; network names and access points stay private in the system log.
            let current = "\(link.signal.band ?? "?") \(link.signal.rssi ?? 0) dBm \(Int(link.rate ?? 0)) Mbps"
            let seen = scan.nearby.filter { $0.network != link.network }
                .map { "\($0.signal.band ?? "?")/\($0.signal.rssi ?? 0)/\($0.signal.channelWidthMHz ?? 0)MHz/\($0.bssid.map { String($0.suffix(2)) } ?? "-")" }
                .joined(separator: " ")
            logger.info("Evaluation scan. Current: \(current, privacy: .public). Candidates: \(seen, privacy: .public). Decision: \(String(describing: updated).prefix(60), privacy: .private)")
        }
        if decision != updated {
            let repeated = updated.continuesRecommendation(decision)
            decision = updated
            guard !repeated else {
                considerAutomaticSwitch()
                runAutomaticChecksIfDue()
                return
            }
            let kind: ConnectionHistory.Event.Kind
            var improvement: Int?
            var observations: Int?
            var basis: RecommendationBasis?
            switch updated {
            case .waiting: kind = .waiting
            case .stay: kind = .stayed
            case .evaluating(_, let count):
                kind = .evaluating
                observations = count
            case .recommend(_, let gain, let evidence):
                kind = .recommended
                improvement = gain
                basis = evidence
            }
            history.append(ConnectionHistory.Event(date: .now, kind: kind, summary: updated.explanation,
                                                   improvement: improvement, observations: observations,
                                                   recommendationBasis: basis))
        }
        considerAutomaticSwitch()
        runAutomaticChecksIfDue()
    }

    private func refreshLocalNetwork() async {
        let wifiPath = observedPath
        let interface = wifiPath?.availableInterfaces.first { $0.type == .wifi }?.name
        let hasRouter = wifiPath?.gateways.isEmpty == false
        let status = await localNetworkProvider.sample(connected: link.state == .connected, interface: interface,
                                                       hasRouter: hasRouter)
        guard status != localNetwork else { return }
        let previous = localNetwork
        localNetwork = status
        onStatusChange?()
        // Connection events already cover routine transitions. Record changes involving a problem or local-only state.
        let routineConnect = previous.state == .unavailable && status.state == .configured
        let routineDisconnect = status.state == .unavailable && !previous.isDegraded
        guard !routineConnect, !routineDisconnect else { return }
        let summary = status.state == .unavailable ? "No local network connection." : "Local network: \(status.title)."
        history.append(ConnectionHistory.Event(date: .now, kind: .localNetworkChanged, summary: summary,
                                               localNetwork: status))
        if status.isDegraded {
            logger.error("Wi-Fi local IP configuration degraded (\(status.state.rawValue, privacy: .public))")
        }
    }

    private func scanInterval(for link: Link) -> Double {
        // A candidate needs a second sighting to confirm its stability.
        if case .evaluating = decision { return policy.verificationInterval }
        guard let rssi = link.signal.rssi, Double(rssi) >= policy.weakThreshold else {
            return policy.verificationInterval
        }
        return Double(rssi) >= policy.weakThreshold + 8 ? policy.scanInterval * 2 : policy.scanInterval
    }

    private func record(_ kind: ConnectionHistory.Event.Kind, _ summary: String) {
        history.append(ConnectionHistory.Event(date: .now, kind: kind, summary: summary))
    }
}
#endif
