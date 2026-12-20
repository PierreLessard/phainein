import Foundation
import os

/// Performance is a feature, so it is measured. Intervals show up in Instruments
/// (Points of Interest) and durations are logged under subsystem `dev.phainein`, so
/// `log stream --predicate 'subsystem == "dev.phainein"'` or Console.app shows them live.
///
/// Measured: launch → first page commit, tab switch, rule-list lookup, filter
/// conversion and WebKit compile.
@MainActor
enum Perf {
    static let signposter = OSSignposter(subsystem: "dev.phainein", category: .pointsOfInterest)
    static let log = Logger(subsystem: "dev.phainein", category: "perf")

    struct Interval {
        let name: StaticString
        let state: OSSignpostIntervalState
        let start: ContinuousClock.Instant
    }

    static func begin(_ name: StaticString) -> Interval {
        Interval(name: name, state: signposter.beginInterval(name), start: .now)
    }

    static func end(_ interval: Interval) {
        signposter.endInterval(interval.name, interval.state)
        let d = (ContinuousClock.now - interval.start).components
        let ms = Double(d.seconds) * 1000 + Double(d.attoseconds) / 1e15
        let name = "\(interval.name)"
        log.info("\(name, privacy: .public): \(ms, format: .fixed(precision: 1), privacy: .public) ms")
    }

    // Launch is special: it starts in the app delegate and ends at the first page commit.
    private static var launch: Interval?
    static func launchBegan() { launch = begin("launch") }
    static func firstPageCommitted() {
        guard let launch else { return }
        end(launch)
        self.launch = nil
    }
}
