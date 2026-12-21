import Foundation

/// Recognizes phone hotspots from their beacon.
///
/// iPhone Personal Hotspot advertises Apple's vendor-specific element (OUI 00:17:F2) with type 0x06. Android adds
/// the same element to its hotspots so Apple devices treat them as metered. Apple does not document the element;
/// SwitchNET treats it as a hint for recommendations and never as a reason to join.
public enum Hotspot {
    private static let marker: [UInt8] = [0x00, 0x17, 0xF2, 0x06]

    /// - Parameter elements: A beacon's information elements as CoreWLAN returns them.
    public static func advertised(in elements: Data?) -> Bool {
        guard let elements else { return false }
        let bytes = [UInt8](elements)
        var index = 0
        while index + 2 <= bytes.count {
            let id = bytes[index], length = Int(bytes[index + 1]), start = index + 2
            guard start + length <= bytes.count else { return false }
            if id == 221, length >= marker.count, Array(bytes[start ..< start + marker.count]) == marker { return true }
            index = start + length
        }
        return false
    }
}

/// When SwitchNET asks to join a hotspot. It asks in every mode and never joins one without a yes.
public enum HotspotOffer {
    /// After "Not now", the same hotspot is not offered again for this long.
    public static let declineHold: Double = 30 * 60

    public static func candidate(for decision: Decision, hotspots: Set<NetworkID>, declined: [NetworkID: Date],
                                 now: Date) -> NetworkID? {
        guard case .recommend(let candidate, _, _) = decision, hotspots.contains(candidate) else { return nil }
        if let declinedAt = declined[candidate], now.timeIntervalSince(declinedAt) < declineHold { return nil }
        return candidate
    }
}
