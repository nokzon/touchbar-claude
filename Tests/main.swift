// Checks for PlanUsage. Run from the repository root:
//   swiftc -o /tmp/plan-usage-test Sources/Details.swift Tests/main.swift -framework Cocoa && /tmp/plan-usage-test
import Foundation

let now = Date(timeIntervalSince1970: 1_800_000_000)
let t = now.timeIntervalSince1970
var failed = 0

func check(_ name: String, _ ok: Bool) {
    print(ok ? "ok   \(name)" : "FAIL \(name)")
    if !ok { failed += 1 }
}

/// Saves each (json, seconds ago) as one session's status file and reads them back.
func usage(_ files: [(String, Double)]) -> PlanUsage? {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    for (i, f) in files.enumerated() {
        let url = dir.appendingPathComponent("s\(i).json")
        try! Data(f.0.utf8).write(to: url)
        try! FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-f.1)], ofItemAtPath: url.path)
    }
    return PlanUsage.read(now: now, dir: dir)
}

func limits(_ five: Double, resets r5: Double, week: Double, resets r7: Double) -> String {
    """
    {"rate_limits":{"five_hour":{"used_percentage":\(five),"resets_at":\(t + r5)},"seven_day":{"used_percentage":\(week),"resets_at":\(t + r7)}}}
    """
}

check("no files", usage([]) == nil)
check("no rate limits (API key)", usage([("{\"session_id\":\"a\"}", 0)]) == nil)
check("broken file is skipped", usage([("{", 0), (limits(10, resets: 60, week: 20, resets: 600), 5)])?.fiveHour == 10)

let one = usage([(limits(29, resets: 3600, week: 27, resets: 90_000), 10)])
check("one session", one?.fiveHour == 29 && one?.week == 27 && one?.stale == false)

let idle = usage([(limits(12, resets: 3600, week: 20, resets: 90_000), 1), (limits(55, resets: 3600, week: 31, resets: 90_000), 60)])
check("idle session saving old numbers doesn't win", idle?.fiveHour == 55 && idle?.week == 31)

let moved = usage([(limits(3, resets: 5 * 3600, week: 31, resets: 90_000), 1), (limits(98, resets: 60, week: 30, resets: 90_000), 60)])
check("a new 5-hour window beats the old one", moved?.fiveHour == 3 && moved?.week == 31)

let reset = usage([(limits(98, resets: -60, week: 30, resets: 90_000), 3600)])
check("a window that has reset is unknown, and old numbers are stale", reset?.fiveHour == nil && reset?.week == 30 && reset?.stale == true)

exit(failed == 0 ? 0 : 1)
