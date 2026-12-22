import AppKit

/// Version snapshots, stored as plain Markdown files under Application Support/Tomm/history/dotN/
enum History {
    static let root = Store.dir.appendingPathComponent("history")
    static let minInterval: TimeInterval = 300
    private static var last: [Int: (date: Date, text: String)] = [:]
    private static let queue = DispatchQueue(label: "tomm.history")

    struct Entry { let url: URL; let date: Date }

    private static let fmt: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"; return f
    }()
    static func dir(_ i: Int) -> URL { root.appendingPathComponent("dot\(i + 1)") }

    static func entries(_ i: Int) -> [Entry] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir(i), includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { u in fmt.date(from: u.deletingPathExtension().lastPathComponent).map { Entry(url: u, date: $0) } }
            .sorted { $0.date > $1.date }
    }
    static func read(_ e: Entry) -> String { (try? String(contentsOf: e.url, encoding: .utf8)) ?? "" }

    /// Writes a snapshot when the text changed and (unless forced) the last one is older than minInterval.
    static func snapshot(_ i: Int, text: String, force: Bool = false) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if last[i] == nil, let e = entries(i).first { last[i] = (e.date, read(e)) }
        if let l = last[i] {
            if l.text == text { return }
            if !force && Date().timeIntervalSince(l.date) < minInterval { return }
        }
        let now = Date()
        last[i] = (now, text)
        let url = dir(i).appendingPathComponent(fmt.string(from: now) + ".md")
        queue.async {
            try? FileManager.default.createDirectory(at: dir(i), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    static func removeAll(_ i: Int) {
        last[i] = nil
        queue.async { try? FileManager.default.removeItem(at: dir(i)) }
    }

    /// Swaps the history of dots a and b.
    static func swapDots(_ a: Int, _ b: Int) {
        let la = last[a], lb = last[b]
        last[a] = lb; last[b] = la
        queue.async {
            let fm = FileManager.default, tmp = root.appendingPathComponent("swap.tmp")
            try? fm.removeItem(at: tmp)
            let hasA = fm.fileExists(atPath: dir(a).path), hasB = fm.fileExists(atPath: dir(b).path)
            if hasA { try? fm.moveItem(at: dir(a), to: tmp) }
            if hasB { try? fm.moveItem(at: dir(b), to: dir(a)) }
            if hasA { try? fm.moveItem(at: tmp, to: dir(b)) }
        }
    }

    /// Deletes dot i's history and shifts every dot after it down by one, mirroring Store.removeDotFiles.
    static func removeDotAndShift(_ i: Int, count: Int) {
        last.removeValue(forKey: i)
        queue.async {
            try? FileManager.default.removeItem(at: dir(i))
            for j in (i + 1)..<count {
                guard FileManager.default.fileExists(atPath: dir(j).path) else { continue }
                try? FileManager.default.removeItem(at: dir(j - 1))
                try? FileManager.default.moveItem(at: dir(j), to: dir(j - 1))
            }
        }
        var shifted: [Int: (date: Date, text: String)] = [:]
        for (k, v) in last { shifted[k > i ? k - 1 : k] = v }
        last = shifted
    }

    /// Keeps everything for 24 h, then one per hour up to 14 days, then one per day up to 180 days.
    static func prune(dotCount: Int) {
        queue.async {
            let cal = Calendar.current, now = Date()
            for i in 0..<dotCount {
                var seen = Set<String>()
                for e in entries(i) {   // newest first: the newest of each bucket survives
                    let age = now.timeIntervalSince(e.date)
                    var key: String? = nil
                    if age > 180 * 86400 { try? FileManager.default.removeItem(at: e.url); continue }
                    if age > 14 * 86400 { key = "d\(cal.dateComponents([.year, .month, .day], from: e.date))" }
                    else if age > 86400 { key = "h\(cal.dateComponents([.year, .month, .day, .hour], from: e.date))" }
                    if let k = key, !seen.insert(k).inserted { try? FileManager.default.removeItem(at: e.url) }
                }
            }
        }
    }
}

/// Sheet listing the snapshots of a dot, with a preview and a Restore button.
final class HistorySheet: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 700, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
    private let table = NSTableView()
    private let preview = NSTextView()
    private let restore = NSButton(title: "Restore", target: nil, action: nil)
    private let entries: [History.Entry]
    private let texts: [String]
    var onRestore: ((String) -> Void)?
    var onClose: (() -> Void)?

    private static let df: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short; return f
    }()

    init(entries: [History.Entry], title: String) {
        self.entries = entries
        self.texts = entries.map(History.read)
        super.init()
        let content = panel.contentView!
        let heading = NSTextField(labelWithString: "Version history — \(title)")
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        heading.frame = NSRect(x: 16, y: 388, width: 668, height: 20)
        content.addSubview(heading)

        let col = NSTableColumn(identifier: .init("e")); col.width = 240
        table.addTableColumn(col); table.headerView = nil; table.rowHeight = 38
        table.dataSource = self; table.delegate = self
        let left = NSScrollView(frame: NSRect(x: 16, y: 52, width: 250, height: 326))
        left.documentView = table; left.hasVerticalScroller = true; left.borderType = .bezelBorder
        content.addSubview(left)

        preview.isEditable = false
        preview.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        preview.textContainerInset = NSSize(width: 8, height: 8)
        let right = NSScrollView(frame: NSRect(x: 276, y: 52, width: 408, height: 326))
        right.documentView = preview; right.hasVerticalScroller = true; right.borderType = .bezelBorder
        preview.autoresizingMask = [.width]
        content.addSubview(right)

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(close))
        cancel.keyEquivalent = "\u{1b}"
        cancel.frame = NSRect(x: 510, y: 12, width: 84, height: 28)
        restore.target = self; restore.action = #selector(doRestore)
        restore.keyEquivalent = "\r"; restore.isEnabled = false
        restore.frame = NSRect(x: 600, y: 12, width: 84, height: 28)
        content.addSubview(cancel); content.addSubview(restore)

        table.reloadData()
        if !entries.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tv: NSTableView, viewFor tc: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTextField(wrappingLabelWithString: "")
        let first = texts[row].split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        let a = NSMutableAttributedString(string: Self.df.string(from: entries[row].date) + "\n",
                                          attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)])
        a.append(NSAttributedString(string: String(first.prefix(40)), attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]))
        cell.attributedStringValue = a
        cell.maximumNumberOfLines = 2; cell.lineBreakMode = .byTruncatingTail
        return cell
    }

    func tableViewSelectionDidChange(_ n: Notification) {
        let r = table.selectedRow
        restore.isEnabled = r >= 0
        preview.string = r >= 0 ? texts[r] : ""
    }

    @objc private func doRestore() {
        let r = table.selectedRow
        guard r >= 0 else { return }
        onRestore?(texts[r]); close()
    }
    @objc private func close() { onClose?() }
}

/// Pasted images live in Application Support/Tomm/img and are referenced as ![](img/NAME.png)
enum Images {
    static let dir = Store.dir.appendingPathComponent("img")
    private static var cache: [String: NSImage] = [:]
    static let exts: Set<String> = ["png", "jpg", "jpeg", "gif", "tiff", "heic", "webp"]

    static func url(_ path: String) -> URL { dir.appendingPathComponent((path as NSString).lastPathComponent) }

    static func image(_ path: String) -> NSImage? {
        if let c = cache[path] { return c }
        guard let img = NSImage(contentsOf: url(path)) else { return nil }
        cache[path] = img
        return img
    }

    /// Fixed bounds so layout (styler) and drawing (text view) agree whatever the window width.
    static func displaySize(_ img: NSImage) -> NSSize {
        let s = img.size
        guard s.width > 0, s.height > 0 else { return .zero }
        let k = min(1, 360 / s.width, 220 / s.height)
        return NSSize(width: s.width * k, height: s.height * k)
    }

    private static func newName(_ ext: String) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
        return "img-\(f.string(from: Date()))-\(String(UInt32.random(in: 0...0xFFFF), radix: 16)).\(ext)"
    }

    static func save(_ img: NSImage) -> String? {
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = newName("png"), u = dir.appendingPathComponent(name)
        guard (try? png.write(to: u)) != nil else { return nil }
        Store.backup([u])
        return "img/" + name
    }

    static func importFile(_ src: URL) -> String? {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = newName(src.pathExtension.lowercased()), u = dir.appendingPathComponent(name)
        guard (try? FileManager.default.copyItem(at: src, to: u)) != nil else { return nil }
        Store.backup([u])
        return "img/" + name
    }

    static let tokenRE = try! NSRegularExpression(pattern: #"!\[([^\]\n]*)\]\((img/[^)\s]+)\)"#)
}
