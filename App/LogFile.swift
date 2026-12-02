import Foundation

/// One BLE log file per launch in Documents, named from the launch time,
/// keeping the 30 newest (§4.9). Visible in the Files app and in Finder.
final class LogFile {
    private static let kept = 30
    private var handle: FileHandle?

    init() {
        let files = FileManager.default
        guard let documents = files.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let url = documents.appendingPathComponent("ride-\(formatter.string(from: Date())).log")
        files.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
        Self.prune(documents)
    }

    deinit {
        try? handle?.close()
    }

    /// Writes one line straight away, so a crash loses nothing.
    func write(_ line: String) {
        try? handle?.write(contentsOf: Data((line + "\n").utf8))
    }

    /// Names sort by launch time, so the newest are last.
    private static func prune(_ documents: URL) {
        let files = FileManager.default
        let names = ((try? files.contentsOfDirectory(atPath: documents.path)) ?? [])
            .filter { $0.hasPrefix("ride-") && $0.hasSuffix(".log") }
            .sorted()
        for name in names.dropLast(kept) {
            try? files.removeItem(at: documents.appendingPathComponent(name))
        }
    }
}
