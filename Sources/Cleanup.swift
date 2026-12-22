import Foundation

/// The hook and the status line save a file per session in `meta` and `status`. A session that ends
/// takes its `meta` file with it, but one that is killed doesn't, and `status` files are never
/// removed. So once a day, files nothing has written to for a week are deleted. By then the weekly
/// usage in a `status` file is out of date too, and a session you resume writes both files again.
enum Cleanup {
    static let maxAge: Double = 7 * 86400
    static let every: Double = 86400
    private static let queue = DispatchQueue(label: "cleanup", qos: .utility)
    private static var last: Date?

    /// Call as often as you like, from the main thread: it does nothing until a day has passed.
    static func runIfDue(now: Date = Date()) {
        guard !Demo.active else { return }
        if let last, abs(now.timeIntervalSince(last)) < every { return }
        last = now
        let base = StatusModel.dir.deletingLastPathComponent()
        queue.async {
            for name in ["status", "meta"] { removeOldFiles(in: base.appendingPathComponent(name), now: now) }
        }
    }

    /// Removes the plain files directly in `dir` that were last written more than `maxAge` ago.
    static func removeOldFiles(in dir: URL, now: Date) {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey]
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(keys)) else { return }
        for f in files {
            guard let v = try? f.resourceValues(forKeys: keys), v.isRegularFile == true,
                  let written = v.contentModificationDate, now.timeIntervalSince(written) > maxAge else { continue }
            try? fm.removeItem(at: f)
        }
    }
}
