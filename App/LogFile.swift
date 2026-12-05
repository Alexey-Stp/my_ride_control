import Foundation

/// One BLE log file per launch in Documents, named from the launch time,
/// keeping the 30 newest (§4.9). Visible in the Files app and in Finder.
final class LogFile {
    private static let kept = 30
    private var handle: FileHandle?
    /// This launch's log file.
    private(set) var url: URL?

    init() {
        let files = FileManager.default
        guard let documents = files.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let url = Self.unusedURL(in: documents, named: "ride-\(formatter.string(from: Date()))")
        files.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
        self.url = url
        Self.prune(documents, keeping: url.lastPathComponent)
    }

    deinit {
        try? handle?.close()
    }

    /// Writes one line straight away, so a crash loses nothing.
    func write(_ line: String) {
        try? handle?.write(contentsOf: Data((line + "\n").utf8))
    }

    /// The kept `ride-*.log` files, newest first, for "Share log" (§4.7).
    static func recentURLs() -> [URL] {
        let files = FileManager.default
        guard let documents = files.urls(for: .documentDirectory, in: .userDomainMask).first else { return [] }
        return ((try? files.contentsOfDirectory(atPath: documents.path)) ?? [])
            .filter { $0.hasPrefix("ride-") && $0.hasSuffix(".log") }
            .sorted(by: >)
            .map { documents.appendingPathComponent($0) }
    }

    /// `ride-….log`, or `ride-…-2.log` and up when two launches share a
    /// second, so an earlier log is never overwritten.
    private static func unusedURL(in documents: URL, named base: String) -> URL {
        var url = documents.appendingPathComponent("\(base).log")
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = documents.appendingPathComponent("\(base)-\(number).log")
            number += 1
        }
        return url
    }

    /// Keeps the current log and the 29 newest others. The others sort by
    /// name, which is their launch time. The current one is kept by name,
    /// so a clock that went back (time zone, daylight saving) can't delete it.
    private static func prune(_ documents: URL, keeping current: String) {
        let files = FileManager.default
        let others = ((try? files.contentsOfDirectory(atPath: documents.path)) ?? [])
            .filter { $0.hasPrefix("ride-") && $0.hasSuffix(".log") && $0 != current }
            .sorted()
        for name in others.dropLast(kept - 1) {
            try? files.removeItem(at: documents.appendingPathComponent(name))
        }
    }
}
