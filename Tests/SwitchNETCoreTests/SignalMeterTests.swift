import Testing
@testable import SwitchNETCore

@Suite struct SignalMeterTests {
    @Test func fillsFromOneSegmentToAll() {
        #expect(SignalMeter.lit(rssi: -120) == 1)
        #expect(SignalMeter.lit(rssi: -90) == 1)
        #expect(SignalMeter.lit(rssi: -66) == 17)
        #expect(SignalMeter.lit(rssi: -42) == SignalMeter.segments)
        #expect(SignalMeter.lit(rssi: -20) == SignalMeter.segments)
        #expect((-100 ... -30).map(SignalMeter.lit).allSatisfy { (1 ... SignalMeter.segments).contains($0) })
    }

    /// Someone who sees "Weak" must not see a green end of the bar, whatever threshold is set.
    @Test func lastLitSegmentAgreesWithTheWord() {
        for threshold in [-75.0, -67, -60.5, -50] {
            for rssi in -100 ... -30 {
                let last = SignalMeter.lit(rssi: rssi) - 1
                #expect(SignalMeter.quality(segment: last, rssi: rssi, weakThreshold: threshold)
                    == SignalQuality(rssi: rssi, weakThreshold: threshold))
            }
        }
    }

    @Test func strongSignalPassesThroughEveryLevel() {
        let colors = (0 ..< SignalMeter.lit(rssi: -45)).map { SignalMeter.quality(segment: $0, rssi: -45, weakThreshold: -67) }
        #expect(colors.first == .veryWeak)
        #expect(colors.contains(.weak))
        #expect(colors.last == .strong)
    }
}
