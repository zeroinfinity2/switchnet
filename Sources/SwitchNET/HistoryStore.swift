#if os(macOS)
import Foundation
import Observation
import SwitchNETCore

@MainActor @Observable
final class HistoryStore {
    private(set) var snapshot = ConnectionHistory()
    private(set) var isReady: Bool
    private(set) var storageError: String?

    @ObservationIgnored private let file: HistoryFile?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var writtenRevision = 0
    @ObservationIgnored private var archiveReadable = true

    init(persistent: Bool, simulatedProfiles: PerformanceProfiles? = nil) {
        file = persistent ? HistoryFile(url: URL.applicationSupportDirectory
            .appending(path: "SwitchNET/connection-history.json")) : nil
        isReady = !persistent
        if !persistent { snapshot = ConnectionHistory(performanceProfiles: simulatedProfiles) }
    }

    func restore() async {
        guard let file, !isReady else { return }
        defer {
            isReady = true
            scheduleSave()
        }
        do {
            let earlierHistory = try await file.load()
            snapshot.restoreEarlier(earlierHistory)
        } catch {
            archiveReadable = false
            storageError = "Couldn’t load saved history. New history is available for this session."
        }
    }

    func recordLink(_ link: Link, at date: Date) {
        snapshot.recordLink(link, at: date)
        changed()
    }

    func append(_ event: ConnectionHistory.Event) {
        snapshot.append(event)
        changed()
    }

    func adoptSavedProfiles(_ saved: Set<NetworkID>) {
        if snapshot.adoptSavedProfiles(saved) { changed() }
    }

    func recordGateway(_ check: ConnectivityCheck, on link: Link, at date: Date) {
        snapshot.recordGateway(check, on: link, at: date)
        changed()
    }

    func clear() async {
        guard isReady else { return }
        snapshot = ConnectionHistory()
        archiveReadable = true
        changed()
        await flush()
    }

    func flush() async {
        pendingSave?.cancel()
        pendingSave = nil
        guard let file, isReady, archiveReadable, writtenRevision < revision else { return }
        let revision = self.revision
        do {
            try await file.save(snapshot, revision: revision)
            if revision >= writtenRevision {
                writtenRevision = revision
                storageError = nil
            }
        } catch {
            if revision >= writtenRevision {
                storageError = "Couldn’t save connection history."
            }
        }
    }

    func saveOnQuit() -> Task<Void, Never>? {
        pendingSave?.cancel()
        pendingSave = nil
        guard let file, isReady, archiveReadable, writtenRevision < revision else { return nil }
        let history = snapshot
        let revision = self.revision
        return Task.detached(priority: .utility) {
            try? await file.save(history, revision: revision)
        }
    }

    private func changed() {
        revision += 1
        scheduleSave()
    }

    private func scheduleSave() {
        guard file != nil, isReady, archiveReadable, writtenRevision < revision, pendingSave == nil else { return }
        // Each save rewrites the whole file. Quitting saves too.
        pendingSave = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(300)) }
            catch { return }
            guard let self else { return }
            pendingSave = nil
            await flush()
        }
    }
}
#endif
