import Foundation

/// The optional "Daily" dot: one Markdown file per day in `~/.tomm/daily/YYYY-MM-DD.md`.
/// Other apps or scripts may edit those files too: Tomm reloads them when they change on disk.
enum Daily {
    /// Outside Application Support on purpose, so other tools can find and edit the notes easily.
    static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".tomm")
    static let dir: URL = {
        let fm = FileManager.default
        let u = root.appendingPathComponent("daily")
        try? fm.createDirectory(at: u, withIntermediateDirectories: true)
        // notes written before the move lived in Application Support/Tomm/daily
        let old = Store.dir.appendingPathComponent("daily")
        for f in (try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil)) ?? [] where !fm.fileExists(atPath: u.appendingPathComponent(f.lastPathComponent).path) {
            try? fm.moveItem(at: f, to: u.appendingPathComponent(f.lastPathComponent))
        }
        return u
    }()
    private static let dayFormat: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
    }()
    private static let labelFormat: DateFormatter = {
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE d MMM"); return f
    }()

    static var today: String { dayFormat.string(from: Date()) }
    /// The day currently shown. Always falls back to today when the window is hidden.
    static var selected = today

    static func url(_ day: String) -> URL { dir.appendingPathComponent(day + ".md") }
    static func read(_ day: String) -> String { (try? String(contentsOf: url(day), encoding: .utf8)) ?? "" }
    static func modified(_ day: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url(day).path))?[.modificationDate] as? Date
    }

    /// Days that have a note, plus today, newest first
    static func days() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var set = Set(files.filter { $0.pathExtension == "md" }.map { $0.deletingPathExtension().lastPathComponent }
            .filter { dayFormat.date(from: $0) != nil })
        set.insert(today)
        return set.sorted(by: >)
    }

    static func label(_ day: String) -> String {
        guard let d = dayFormat.date(from: day) else { return day }
        let s = labelFormat.string(from: d)
        return day == today ? "Today · " + s : s
    }
}
