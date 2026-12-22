/// How a signal fills the level meter in the menu.
public enum SignalMeter {
    public static let segments = 32
    /// Below the lowest level Wi-Fi is unusable; above the highest it can't get better.
    static let levels = -90.0 ... -42.0
    private static let step = (levels.upperBound - levels.lowerBound) / Double(segments)

    /// Always at least one, so a very weak signal differs from no signal.
    public static func lit(rssi: Int) -> Int {
        min(segments, max(1, Int((Double(rssi) - levels.lowerBound) / step) + 1))
    }

    /// The quality a lit segment stands for. The last one lit always matches the word for the whole signal.
    public static func quality(segment: Int, rssi: Int, weakThreshold: Double) -> SignalQuality {
        let highest = Int((levels.lowerBound + Double(segment + 1) * step).rounded(.up)) - 1
        return SignalQuality(rssi: segment + 1 >= lit(rssi: rssi) ? rssi : min(rssi, highest), weakThreshold: weakThreshold)
    }
}
