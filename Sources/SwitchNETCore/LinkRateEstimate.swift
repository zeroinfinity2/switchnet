import Foundation

/// A rough PHY rate a candidate could reach here and now, from the current scan only:
/// its band, channel width, newest Wi-Fi generation and signal strength. Two spatial streams
/// are assumed, the common case for a Mac. Used to compare against the current link's live rate.
public enum LinkRateEstimate {
    /// Peak two-stream PHY rates in Mbps by generation and channel width.
    private static let peak: [WiFiPHY: [Int: Double]] = [
        .legacy: [20: 54],
        .wifi4: [20: 144, 40: 300],
        .wifi5: [20: 173, 40: 400, 80: 867, 160: 1733],
        .wifi6: [20: 287, 40: 574, 80: 1201, 160: 2402],
        .wifi7: [20: 344, 40: 688, 80: 1441, 160: 2882, 320: 5765]
    ]

    public static func rate(for candidate: Candidate) -> Double? {
        let signal = candidate.signal
        guard let rssi = signal.rssi, signal.band != nil else { return nil }
        let generation = candidate.supportedPHYs.max { $0.rawValue < $1.rawValue }
            ?? (signal.band == "2.4 GHz" ? .wifi4 : .wifi5)
        let width = signal.channelWidthMHz ?? (signal.band == "2.4 GHz" ? 20 : 80)
        guard let table = peak[generation],
              let rate = table[width] ?? table.filter({ $0.key <= width }).max(by: { $0.key < $1.key })?.value
        else { return nil }
        return rate * signalFraction(rssi)
    }

    /// Share of the peak rate a link usually sustains at this signal: full at −50 dBm or better,
    /// falling to a few percent near −82 dBm.
    static func signalFraction(_ rssi: Int) -> Double {
        let value = Double(rssi)
        if value >= -50 { return 1 }
        if value <= -82 { return 0.03 }
        return 0.03 + 0.97 * (value + 82) / 32
    }
}
