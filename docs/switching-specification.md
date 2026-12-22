# Performance-aware network switching

## Evaluation requirements

SwitchNET must evaluate the expected performance of the current connection and each eligible saved alternative. Automatic switching must never use RSSI as its sole criterion. The evaluation must combine advertised wireless capabilities, live connection measurements, historical performance and user preferences. A recommendation must explain which evidence supported it and where the evidence was uncertain.

Live measurements may include signal quality, negotiated PHY link rate, measured throughput, latency, packet loss and connection failures. Evaluate local reachability and internet performance separately so a local-only network can satisfy the user's preferences.

## Performance profiles and evidence

Maintain persistent local performance profiles per SSID and per BSSID. Associate a BSSID profile with its saved network so access points sharing an SSID can retain distinct histories. Use SSID history as lower-confidence evidence when a BSSID is unknown or has insufficient history.

Label each metric by its evidence:

| Evidence | Meaning |
| --- | --- |
| Directly measured | Observed on the current connection or in a current scan, with the metric named precisely. |
| Historically observed | Measured on an earlier connection to the same SSID or BSSID, with recency and sample count available for weighting. |
| Estimated | Inferred from advertised capabilities, current signal quality or applicable history. |
| Unknown | Evidence is unavailable or insufficient to assign a value. |

For an unconnected candidate, estimate expected performance from its frequency band, channel width, supported PHY modes, signal quality and historical measurements when those inputs are available. Account for missing inputs by reducing confidence. Treat advertised capabilities as inputs to the estimate. Present theoretical and negotiated PHY link rates separately from measured internet throughput.

## Switching policy

Offer configurable optimization profiles for **Bandwidth**, **Latency**, **Reliability** and **Balanced** performance. Weight measured or estimated throughput for Bandwidth, latency and jitter for Latency, and packet loss, dropouts and stability for Reliability. Balanced considers all three. Honor user preferences and exclusions in every profile.

Keep recommendations within the user-assigned use of the current connection. Apply priority after a candidate qualifies on evidence, with enough weight to favor a preference when performance is comparable.

Protect healthy, high-performing connections with confidence weighting, hysteresis and a switching penalty. Switching must require a sustained advantage under the selected profile after accounting for uncertainty and the expected cost of leaving the current connection. Stronger RSSI alone must never justify leaving a healthy connection. An estimate from the current scan (band, channel width, Wi-Fi generation and signal) may justify leaving only a weak connection, and only when it is well above the connection's live link rate. In every profile, a weak connection may also be left for recovery without comparable history: the candidate must have a usable signal at least 20 dB stronger, an estimated potential above Limited, no evidence of being slower and, when the current link rate is known, an estimated rate at least twice as high. Candidates with a verified advantage rank first. Historical link rates count in proportion to how closely the candidate's current signal matches the signal they were recorded at, so history from another location does not outweigh what the scan shows now. Personal hotspots are metered: SwitchNET considers one only when the current connection is weak or Wi-Fi is disconnected, ranks regular saved networks first, and asks the user before every join to one, whatever the switching mode. While connected to one it recommends any saved non-hotspot network with a usable signal, without a performance comparison. Against a healthy connection, a candidate on a higher band (2.4 → 5 or 6 GHz) may read up to 25 dB below the current signal instead of 10 dB, because higher bands reach less far; it still has to show a performance advantage. Build candidate history from ordinary use and passive scans. Never repeatedly disconnect a healthy connection to benchmark alternatives.

## Acceptance scenarios

- A stronger candidate with worse historical performance does not displace a healthy connection on signal strength alone.
- Two BSSIDs sharing one SSID can receive different evaluations based on their individual histories.
- Missing or stale candidate evidence lowers confidence and remains distinguishable from live measurements.
- Changing the optimization profile can change the preferred candidate when one has higher bandwidth and another has lower latency or greater reliability.
- After the Mac moves away from an access point it is still connected to, a nearby network with strong current signal and capability is preferred over a network whose fast history was recorded elsewhere.
- Monitor Only can explain the result using existing evidence without joining a candidate. Automatic mode requires the same evaluation plus the applicable safety checks.
