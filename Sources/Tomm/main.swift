import AppKit
import ServiceManagement
import LocalAuthentication
import UniformTypeIdentifiers
import UserNotifications
import Sparkle

// MARK: - Theme (every palette is derived from one hue, see `derivedTheme`)

struct Palette { let dot, text, accent, statusText, statusBg, bg, link: NSColor }

func hex(_ s: String) -> NSColor {
    let v = UInt32(s.dropFirst(), radix: 16)!
    return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
}
struct Theme {
    let name: String
    let light: [String], dark: [String]
    func palette(dark isDark: Bool) -> Palette {
        let c = (isDark ? dark : light).map(hex)
        return Palette(dot: c[0], text: c[1], accent: c[2], statusText: c[3], statusBg: c[4], bg: c[5], link: c[6])
    }
}

/// Builds a light and a dark palette from a hue (degrees). `dotBrightness` lets light hues
/// such as yellow keep a vivid dot; everything else is the same recipe for every theme.
func derivedTheme(_ name: String, hue degrees: Double, dotSaturation: CGFloat = 0.82, dotBrightness: CGFloat = 0.86) -> Theme {
    let hue = CGFloat(degrees.truncatingRemainder(dividingBy: 360) / 360)
    func rgb(_ s: CGFloat, _ b: CGFloat) -> String {
        let c = NSColor(hue: hue, saturation: s, brightness: b, alpha: 1).usingColorSpace(.sRGB)!
        func ch(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", ch(c.redComponent), ch(c.greenComponent), ch(c.blueComponent))
    }
    let dot = rgb(dotSaturation, dotBrightness)
    return Theme(name: name,
                 light: [dot, "#1a1a1a", rgb(0.62, 0.40), rgb(0.50, 0.46), rgb(0.12, 0.94), rgb(0.05, 0.995), rgb(0.80, 0.56)],
                 dark: [dot, "#f2f2f2", rgb(0.32, 0.93), rgb(0.26, 0.80), rgb(0.30, 0.22), rgb(0.28, 0.11), rgb(0.55, 0.90)])
}

/// The first 7 dots; names are part of `tomm://add?dot=<name>`, so keep them stable.
let fixedThemes: [Theme] = [
    derivedTheme("Yellow", hue: 44, dotSaturation: 0.90, dotBrightness: 0.98),
    derivedTheme("Orange", hue: 22, dotBrightness: 0.95),
    derivedTheme("Red", hue: 356),
    derivedTheme("Purple", hue: 286, dotSaturation: 0.70),
    derivedTheme("Blue", hue: 218, dotSaturation: 0.78),
    derivedTheme("Teal", hue: 176, dotSaturation: 0.85, dotBrightness: 0.72),
    derivedTheme("Green", hue: 128, dotSaturation: 0.68, dotBrightness: 0.72),
]

/// Unlimited themes: the 7 named ones first, then golden-angle spaced hues so adding dots never runs out of colors.
func theme(at i: Int) -> Theme {
    if i < fixedThemes.count { return fixedThemes[i] }
    return derivedTheme("Dot \(i + 1)", hue: Double(i) * 137.508)
}

// MARK: - Storage (one document per dot, autosaved)

final class Store {
    static let dir: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Tomm")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static func url(_ i: Int, rich: Bool) -> URL { dir.appendingPathComponent("dot\(i + 1).\(rich ? "rtf" : "txt")") }
    static var stateURL: URL { dir.appendingPathComponent("state.json") }

    static let minDots = 1, maxDots = 99

    struct State: Codable {
        var current = 0
        var rich = [Bool](repeating: true, count: 7)
        var labels = [String](repeating: "", count: 7)
        var locked = [Bool](repeating: false, count: 7)
        /// Stable theme identity per dot (independent of its position), so a dot keeps its color
        /// when another dot is deleted and everything after it shifts down.
        var themeIDs = Array(0..<7)
        var nextThemeID = 7
        /// themeID of the fixed "Daily" dot (nil when the option is off). Identified by theme, not position,
        /// so it survives other dots being moved or deleted around it.
        var dailyThemeID: Int?
        var dailyIndex: Int? { dailyThemeID.flatMap { themeIDs.firstIndex(of: $0) } }
        var dotCount: Int { rich.count }
        init() {}
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            current = try c.decodeIfPresent(Int.self, forKey: .current) ?? 0
            rich = try c.decodeIfPresent([Bool].self, forKey: .rich) ?? rich
            labels = try c.decodeIfPresent([String].self, forKey: .labels) ?? labels
            locked = try c.decodeIfPresent([Bool].self, forKey: .locked) ?? locked
            themeIDs = try c.decodeIfPresent([Int].self, forKey: .themeIDs) ?? Array(0..<rich.count)
            nextThemeID = try c.decodeIfPresent(Int.self, forKey: .nextThemeID) ?? themeIDs.count
            dailyThemeID = try c.decodeIfPresent(Int.self, forKey: .dailyThemeID)
            current = min(max(current, 0), rich.count - 1)
        }

        mutating func addDot() {
            rich.append(true); labels.append(""); locked.append(false)
            themeIDs.append(nextThemeID); nextThemeID += 1
        }

        /// Moves dot `from` so it ends up at index `to`, keeping `current` pointing at the same dot.
        mutating func moveDot(from: Int, to: Int) {
            func mv<T>(_ a: inout [T]) { a.insert(a.remove(at: from), at: to) }
            mv(&rich); mv(&labels); mv(&locked); mv(&themeIDs)
            func remap(_ i: Int) -> Int {
                if i == from { return to }
                if from < to, i > from, i <= to { return i - 1 }
                if from > to, i >= to, i < from { return i + 1 }
                return i
            }
            current = remap(current)
        }

        /// Removes dot i and shifts every dot after it down by one, since storage is positional (dotN files).
        mutating func removeDot(_ i: Int) {
            rich.remove(at: i); labels.remove(at: i); locked.remove(at: i); themeIDs.remove(at: i)
            if current > i || current >= rich.count { current = max(0, current - 1) }
        }
    }
    static var lockedIndices = Set<Int>()
    static func loadState() -> State {
        let s = (try? JSONDecoder().decode(State.self, from: Data(contentsOf: stateURL))) ?? State()
        lockedIndices = Set(s.locked.enumerated().filter { $0.element }.map { $0.offset })
        return s
    }
    /// Index of the dot a "dotN.ext" file belongs to
    static func dotIndex(of file: URL) -> Int? {
        let n = file.deletingPathExtension().lastPathComponent
        guard n.hasPrefix("dot"), let v = Int(n.dropFirst(3)) else { return nil }
        return v - 1
    }
    static func removeBackup(of i: Int) {
        backupQueue.async {
            for ext in ["rtf", "txt"] { try? FileManager.default.removeItem(at: backupDir.appendingPathComponent("dot\(i + 1).\(ext)")) }
        }
    }
    static func saveState(_ s: State) {
        lockedIndices = Set(s.locked.enumerated().filter { $0.element }.map { $0.offset })
        try? JSONEncoder().encode(s).write(to: stateURL)
        backup([stateURL])
    }

    /// Deletes dot i's files and renames every dot after it down by one, keeping the positional
    /// "dotN" naming scheme (content, history, reminders) consistent with the shifted State arrays.
    static func removeDotFiles(_ i: Int, count: Int) {
        for ext in ["rtf", "txt"] { try? FileManager.default.removeItem(at: url(i, rich: ext == "rtf")) }
        for j in (i + 1)..<count {
            for ext in ["rtf", "txt"] {
                let from = url(j, rich: ext == "rtf")
                guard FileManager.default.fileExists(atPath: from.path) else { continue }
                try? FileManager.default.removeItem(at: url(j - 1, rich: ext == "rtf"))
                try? FileManager.default.moveItem(at: from, to: url(j - 1, rich: ext == "rtf"))
            }
        }
        backupAll()
    }

    /// Swaps the content files of dots a and b (storage is positional).
    static func swapDotFiles(_ a: Int, _ b: Int) {
        let fm = FileManager.default
        for ext in ["rtf", "txt"] {
            let ua = url(a, rich: ext == "rtf"), ub = url(b, rich: ext == "rtf"), tmp = dir.appendingPathComponent("swap.tmp")
            try? fm.removeItem(at: tmp)
            let hasA = fm.fileExists(atPath: ua.path), hasB = fm.fileExists(atPath: ub.path)
            if hasA { try? fm.moveItem(at: ua, to: tmp) }
            if hasB { try? fm.moveItem(at: ub, to: ua) }
            if hasA { try? fm.moveItem(at: tmp, to: ub) }
        }
    }

    // iCloud Drive backup: one-way copy of the local files into iCloud Drive/Tomm
    static let backupKey = "iCloudBackupEnabled"
    static var backupEnabled: Bool {
        get { UserDefaults.standard.object(forKey: backupKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: backupKey) }
    }
    static var iCloudAvailable: Bool { FileManager.default.fileExists(atPath: iCloudRoot.path) }
    static let iCloudRoot = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
    static var backupDir: URL { iCloudRoot.appendingPathComponent("Tomm") }
    private static let backupQueue = DispatchQueue(label: "tomm.backup")

    static func backup(_ files: [URL]) {
        guard backupEnabled, iCloudAvailable else { return }
        backupQueue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
            // locked dots never leave the Mac
            for f in files where fm.fileExists(atPath: f.path) && !(dotIndex(of: f).map(lockedIndices.contains) ?? false) {
                let rel = f.path.hasPrefix(dir.path + "/") ? String(f.path.dropFirst(dir.path.count + 1))
                    : f.path.hasPrefix(Daily.dir.path + "/") ? "daily/" + f.lastPathComponent : f.lastPathComponent
                let dest = backupDir.appendingPathComponent(rel)
                try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.removeItem(at: dest)
                try? fm.copyItem(at: f, to: dest)
            }
        }
    }
    static func backupAll() {
        let fm = FileManager.default
        let top = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter { !$0.hasDirectoryPath }
        let imgs = (try? fm.contentsOfDirectory(at: Images.dir, includingPropertiesForKeys: nil)) ?? []
        let days = (try? fm.contentsOfDirectory(at: Daily.dir, includingPropertiesForKeys: nil)) ?? []
        backup(top + imgs + days)
    }
}

// MARK: - Dot button

final class DotButton: NSButton {
    var color: NSColor = .systemYellow { didSet { needsDisplay = true } }
    var selectedDot = false { didSet { needsDisplay = true } }
    var label = "" { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    var locked = false { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    /// The fixed Daily dot: always a labelled pill with a calendar glyph, so it never reads as a plain colored dot
    var daily = false { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    private var shown: String {
        if daily { return "📅 " + (label.isEmpty ? "Daily" : label) }
        return locked ? (label.isEmpty ? "🔒" : "🔒 " + label) : label
    }
    var onRename: (() -> Void)?
    var badge = 0 { didSet { needsDisplay = true } }

    private var textAttrs: [NSAttributedString.Key: Any] {
        let l = color.usingColorSpace(.sRGB).map { 0.299 * $0.redComponent + 0.587 * $0.greenComponent + 0.114 * $0.blueComponent } ?? 0.5
        return [.font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: l > 0.6 ? NSColor.black.withAlphaComponent(0.8) : NSColor.white]
    }
    override var intrinsicContentSize: NSSize {
        if shown.isEmpty { return NSSize(width: 22, height: 22) }
        let w = (shown as NSString).size(withAttributes: textAttrs).width
        return NSSize(width: ceil(w) + 18, height: 22)
    }
    /// Called on drop with the horizontal distance dragged (in the superview's coordinates)
    var onDrop: ((CGFloat) -> Void)?
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onRename?(); return }
        let startX = event.locationInWindow.x
        var dragging = false
        while let e = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let dx = e.locationInWindow.x - startX
            if e.type == .leftMouseUp {
                layer?.setAffineTransform(.identity); alphaValue = 1
                if dragging { onDrop?(dx) } else { sendAction(action, to: target) }
                return
            }
            if daily { continue }   // fixed dot: never follows the mouse, a release anywhere just selects it
            if !dragging && abs(dx) < 4 { continue }
            if !dragging { dragging = true; wantsLayer = true; alphaValue = 0.7 }
            layer?.setAffineTransform(CGAffineTransform(translationX: dx, y: 0))
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        if shown.isEmpty {
            NSBezierPath(ovalIn: bounds.insetBy(dx: 4, dy: 4)).fill()
        } else {
            let r = bounds.insetBy(dx: 1, dy: 3)
            NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
            let str = shown as NSString, sz = str.size(withAttributes: textAttrs)
            str.draw(at: NSPoint(x: bounds.midX - sz.width / 2, y: bounds.midY - sz.height / 2), withAttributes: textAttrs)
        }
        if badge > 0 {
            let d: CGFloat = 12, r = NSRect(x: bounds.maxX - d - 1, y: bounds.maxY - d - 1, width: d, height: d)
            NSColor.systemRed.setFill(); NSBezierPath(ovalIn: r).fill()
            let t = (badge > 9 ? "9+" : "\(badge)") as NSString
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8, weight: .bold), .foregroundColor: NSColor.white]
            let sz = t.size(withAttributes: a)
            t.draw(at: NSPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2), withAttributes: a)
        }
        if selectedDot {
            NSColor.labelColor.withAlphaComponent(0.7).setStroke()
            let r = shown.isEmpty ? bounds.insetBy(dx: 1.5, dy: 1.5) : bounds.insetBy(dx: 0.5, dy: 2)
            let ring = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)
            ring.lineWidth = 1.5; ring.stroke()
        }
    }
}

// MARK: - Window controller

final class MainController: NSObject, NSTextViewDelegate, NSWindowDelegate, NSMenuDelegate {
    let window: NSWindow
    let scroll = NSScrollView()
    let textView = TommTextView()
    let status = NSView()
    let countLabel = NSTextField(labelWithString: "")
    let modeButton = NSButton()
    var dots: [DotButton] = []
    var state = Store.loadState()
    var saveTimer: Timer?
    var suspendAutoHide = false
    var unlocked = Set<Int>()
    var taskCounts = [Int: (open: Int, total: Int)]()
    var historySheet: HistorySheet?
    let histButton = NSButton()
    let pinButton = NSButton()
    let todoButton = NSButton()
    // Daily dot: day picker (replaces the word count while the Daily dot is shown) and external-change watcher
    let dayPrev = NSButton(), dayNext = NSButton()
    let dayPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let dailySeparator: NSBox = {
        let b = NSBox(); b.boxType = .separator
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 1).isActive = true
        b.heightAnchor.constraint(equalToConstant: 14).isActive = true
        return b
    }()
    var dailyDiskDate: Date?
    /// True once the user typed in the shown day: only then may an empty editor overwrite a non-empty note
    var dailyUserTyped = false
    var dailyWatcher: Timer?
    var lastDailyToday = Daily.today
    static let pinnedKey = "pinnedWindow"
    /// Pinned: the window stays on screen (and on every Space) when it loses focus
    var pinned: Bool {
        get { UserDefaults.standard.bool(forKey: Self.pinnedKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.pinnedKey); applyMode(); applyPinButton() }
    }
    var lockShown = false
    var revealed = NSRange(location: 0, length: 0)
    var authInFlight = false
    let lockOverlay = NSStackView()
    let lockIcon = NSImageView()
    let lockLabel = NSTextField(labelWithString: "Locked")
    var lastAutoHide = Date.distantPast
    static let attachedKey = "attachedMode", floatFrameKey = "floatOrigin"
    var attached: Bool {
        get { UserDefaults.standard.object(forKey: Self.attachedKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.attachedKey); applyMode() }
    }
    let dotStack = NSStackView()
    let addButton = NSButton()
    var onDotsChanged: (() -> Void)?
    let accHost = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 28))

    var isDark: Bool { window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    var palette: Palette { theme(at: state.themeIDs[state.current]).palette(dark: isDark) }
    var rich: Bool { state.rich[state.current] }

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 480),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        super.init()
        moveDailyFirstOnDisk()
        window.title = "Tomm"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 320, height: 240)
        window.setFrameAutosaveName("TommMain")
        window.delegate = self
        buildUI()
        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            ws.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.relockAll() }
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.relockAll() }
        applyLabels()
        // A saved frame wider than the screen leaves its resize edge unreachable: bring it back
        if let scr = NSScreen.main?.visibleFrame, window.frame.width > scr.width - 40 {
            var f = window.frame; f.size.width = max(window.minSize.width, 640); window.setFrame(f, display: true)
        }
        applyMode()
        // Not select(): nothing is loaded into textView yet, so saving now would overwrite the
        // current dot's file with empty content before its real text is ever read from disk.
        showCurrent()
        applyTheme()
        startDailyWatcher()
        if lockShown { promptIfLocked() } else { window.makeFirstResponder(textView) }
    }

    /// A Daily dot enabled before it was pinned first sits at the end: shift it to index 0 at launch.
    /// Files and state only, before any UI exists (nothing is loaded in the text view yet, so no saveNow here).
    func moveDailyFirstOnDisk() {
        guard let d = state.dailyIndex, d > 0 else { return }
        for k in stride(from: d, to: 0, by: -1) {
            Store.swapDotFiles(k, k - 1)
            History.swapDots(k, k - 1)
        }
        state.moveDot(from: d, to: 0)
        Store.saveState(state)
        for j in 0..<state.dotCount where state.locked[j] { Store.removeBackup(of: j) }
        Store.backupAll()
    }

    func buildUI() {
        let content = NSView()
        window.contentView = content

        // Title bar dots
        let stack = dotStack
        stack.spacing = 6
        addButton.isBordered = false
        addButton.image = NSImage(systemSymbolName: "plus.circle", accessibilityDescription: "Add dot")
        addButton.target = self; addButton.action = #selector(addDot)
        addButton.toolTip = "Add a new dot"
        rebuildDotButtons()
        let acc = NSTitlebarAccessoryViewController()
        let host = accHost
        stack.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(stack)
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: host.centerXAnchor), stack.centerYAnchor.constraint(equalTo: host.centerYAnchor)])
        acc.view = host; acc.layoutAttribute = .top
        window.addTitlebarAccessoryViewController(acc)

        // Text
        textView.delegate = self
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isRichText = true
        textView.isAutomaticLinkDetectionEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: 14, height: 10)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.drawsBackground = true
        textView.isHorizontallyResizable = false
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        // the clip view must paint its own background, otherwise stale pixels stay where the text view shrank
        scroll.drawsBackground = true
        scroll.contentView.drawsBackground = true
        scroll.contentView.copiesOnScroll = false
        scroll.autohidesScrollers = true

        // Status bar
        countLabel.font = .systemFont(ofSize: 11)
        modeButton.isBordered = false
        modeButton.font = .systemFont(ofSize: 11, weight: .semibold)
        modeButton.target = self; modeButton.action = #selector(toggleMode)
        modeButton.toolTip = "Toggle rich / plain text (⇧⌘P)"
        histButton.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: "Version history")
        histButton.isBordered = false
        histButton.target = self; histButton.action = #selector(showHistory)
        histButton.toolTip = "Version history (⌥⌘H)"
        todoButton.image = NSImage(systemSymbolName: "checkmark.square", accessibilityDescription: "Add or toggle a to-do")
        todoButton.isBordered = false
        todoButton.target = self; todoButton.action = #selector(addTodo)
        todoButton.toolTip = "Add / tick a to-do on this line (⌘↩)"
        pinButton.isBordered = false
        pinButton.target = self; pinButton.action = #selector(togglePin)
        [countLabel, modeButton, histButton, todoButton, pinButton].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; status.addSubview($0) }
        histButton.trailingAnchor.constraint(equalTo: modeButton.leadingAnchor, constant: -10).isActive = true
        todoButton.trailingAnchor.constraint(equalTo: histButton.leadingAnchor, constant: -10).isActive = true
        pinButton.trailingAnchor.constraint(equalTo: todoButton.leadingAnchor, constant: -10).isActive = true
        for b in [histButton, todoButton, pinButton] { b.centerYAnchor.constraint(equalTo: status.centerYAnchor).isActive = true }
        applyPinButton()

        dayPrev.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Previous day")
        dayNext.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Next day")
        dayPrev.toolTip = "Previous day (⌘[)"; dayNext.toolTip = "Next day (⌘])"
        dayPrev.target = self; dayPrev.action = #selector(previousDay)
        dayNext.target = self; dayNext.action = #selector(nextDay)
        for b in [dayPrev, dayNext] { b.isBordered = false }
        dayPopup.isBordered = false
        dayPopup.font = .systemFont(ofSize: 11, weight: .semibold)
        dayPopup.target = self; dayPopup.action = #selector(dayPicked(_:))
        dayPopup.toolTip = "Jump to a day"
        let dayRow = [dayPrev, dayPopup, dayNext]
        dayRow.forEach { $0.translatesAutoresizingMaskIntoConstraints = false; $0.isHidden = true; status.addSubview($0) }
        NSLayoutConstraint.activate([
            dayPrev.leadingAnchor.constraint(equalTo: status.leadingAnchor, constant: 10),
            dayPopup.leadingAnchor.constraint(equalTo: dayPrev.trailingAnchor, constant: 2),
            dayNext.leadingAnchor.constraint(equalTo: dayPopup.trailingAnchor, constant: 2),
        ])
        dayRow.forEach { $0.centerYAnchor.constraint(equalTo: status.centerYAnchor).isActive = true }

        NSLayoutConstraint.activate([
            countLabel.leadingAnchor.constraint(equalTo: status.leadingAnchor, constant: 14),
            countLabel.centerYAnchor.constraint(equalTo: status.centerYAnchor),
            modeButton.trailingAnchor.constraint(equalTo: status.trailingAnchor, constant: -12),
            modeButton.centerYAnchor.constraint(equalTo: status.centerYAnchor),
        ])
        status.wantsLayer = true

        lockIcon.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Locked")
        lockIcon.symbolConfiguration = .init(pointSize: 34, weight: .regular)
        lockLabel.font = .systemFont(ofSize: 15, weight: .medium)
        let unlockBtn = NSButton(title: "Unlock", target: self, action: #selector(unlockCurrent))
        unlockBtn.bezelStyle = .rounded
        lockOverlay.orientation = .vertical; lockOverlay.spacing = 10; lockOverlay.alignment = .centerX
        [lockIcon, lockLabel, unlockBtn].forEach(lockOverlay.addArrangedSubview)
        lockOverlay.isHidden = true
        lockOverlay.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(lockOverlay)
        NSLayoutConstraint.activate([
            lockOverlay.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            lockOverlay.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])

        for v in [scroll, status] { v.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(v) }
        NSLayoutConstraint.activate([
            status.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            status.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            status.heightAnchor.constraint(equalToConstant: 28),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            // start below the titlebar + dots accessory so text can't scroll behind them
            scroll.topAnchor.constraint(equalTo: (window.contentLayoutGuide as! NSLayoutGuide).topAnchor),
            scroll.bottomAnchor.constraint(equalTo: status.topAnchor),
        ])
    }

    /// Rebuilds the dot buttons from `state`, preserving the "+" button at the end of the stack.
    func rebuildDotButtons() {
        dots.forEach { $0.removeFromSuperview() }
        dots.removeAll()
        dailySeparator.removeFromSuperview()
        for i in 0..<state.dotCount {
            let b = DotButton(); b.isBordered = false; b.title = ""; b.tag = i
            b.setContentCompressionResistancePriority(.required, for: .horizontal)
            b.setContentHuggingPriority(.required, for: .horizontal)
            b.target = self; b.action = #selector(dotClicked(_:))
            b.onRename = { [weak self] in self?.rename(i) }
            b.onDrop = { [weak self, weak b] dx in
                guard let self, let b else { return }
                let center = b.frame.midX + dx
                let target = self.dots.filter { $0 !== b }.filter { $0.frame.midX < center }.count
                self.moveDot(from: i, to: target)
            }
            let m = NSMenu()
            m.addItem(withTitle: "Rename…", action: #selector(renameMenu(_:)), keyEquivalent: "").target = self
            m.addItem(withTitle: "Clear Name", action: #selector(clearName(_:)), keyEquivalent: "").target = self
            if i != state.dailyIndex {   // the Daily dot is fixed: no lock (its files are plain Markdown), no delete
                m.addItem(.separator())
                m.addItem(withTitle: "Lock with Touch ID", action: #selector(toggleLock(_:)), keyEquivalent: "").target = self
                m.addItem(.separator())
                let del = m.addItem(withTitle: "Delete Dot…", action: #selector(deleteDotMenu(_:)), keyEquivalent: "")
                del.target = self
            }
            m.items.forEach { $0.tag = i }
            m.delegate = self
            b.menu = m
            dots.append(b)
            dotStack.insertArrangedSubview(b, at: dotStack.arrangedSubviews.count)
            if i == state.dailyIndex { dotStack.addArrangedSubview(dailySeparator) }   // sets Daily apart from the classic dots
        }
        if addButton.superview === dotStack { dotStack.removeArrangedSubview(addButton); addButton.removeFromSuperview() }
        dotStack.addArrangedSubview(addButton)
        addButton.isHidden = state.dotCount >= Store.maxDots
    }

    @objc func addDot() {
        guard state.dotCount < Store.maxDots else { return }
        saveNow()
        state.addDot()
        Store.saveState(state)
        rebuildDotButtons()
        applyLabels()
        select(state.dotCount - 1, focus: true)
        onDotsChanged?()
    }

    @objc func deleteDotMenu(_ s: NSMenuItem) { confirmDeleteDot(s.tag) }

    func confirmDeleteDot(_ i: Int) {
        guard i != state.dailyIndex else { return }
        guard state.dotCount > Store.minDots else {
            let a = NSAlert(); a.messageText = "Can't delete the last dot"
            _ = modal { a.runModal() }
            return
        }
        let a = NSAlert()
        a.messageText = "Delete “\(name(i))”?"
        a.informativeText = "This permanently deletes its text and version history. This can't be undone."
        a.addButton(withTitle: "Delete"); a.addButton(withTitle: "Cancel")
        a.buttons[0].hasDestructiveAction = true
        guard modal({ a.runModal() }) == .alertFirstButtonReturn else { return }
        deleteDot(i)
    }

    func deleteDot(_ i: Int) {
        saveNow()
        let count = state.dotCount
        for j in i..<count { Reminders.removeAll(dot: j) }   // ids are keyed by index; shifted dots get fresh ones below
        unlocked.remove(i)
        unlocked = Set(unlocked.map { $0 > i ? $0 - 1 : $0 })
        taskCounts.removeValue(forKey: i)
        taskCounts = Dictionary(uniqueKeysWithValues: taskCounts.map { k, v in (k > i ? k - 1 : k, v) })
        Store.removeDotFiles(i, count: count)
        History.removeDotAndShift(i, count: count)
        state.removeDot(i)
        Store.saveState(state)
        rebuildDotButtons()
        applyLabels()
        showCurrent()
        applyTheme()
        syncAllReminders()
        onDotsChanged?()
    }

    /// Reorders dots. Storage is positional (dotN files, history, reminders), so the files are
    /// swapped pairwise along the way and everything index-keyed is remapped.
    func moveDot(from: Int, to target: Int) {
        let to = state.dailyIndex == nil || from == state.dailyIndex ? target : max(target, 1)   // Daily stays first
        guard from != to, from >= 0, to >= 0, from < state.dotCount, to < state.dotCount, from != state.dailyIndex else { return }
        saveNow()
        let count = state.dotCount
        for j in 0..<count { Reminders.removeAll(dot: j) }
        let step = from < to ? 1 : -1
        var k = from
        while k != to {
            Store.swapDotFiles(k, k + step)
            History.swapDots(k, k + step)
            k += step
        }
        func remap(_ i: Int) -> Int {
            if i == from { return to }
            if from < to, i > from, i <= to { return i - 1 }
            if from > to, i >= to, i < from { return i + 1 }
            return i
        }
        unlocked = Set(unlocked.map(remap))
        taskCounts = Dictionary(uniqueKeysWithValues: taskCounts.map { (remap($0.key), $0.value) })
        state.moveDot(from: from, to: to)
        Store.saveState(state)
        for j in 0..<count where state.locked[j] { Store.removeBackup(of: j) }
        Store.backupAll()
        rebuildDotButtons()
        applyLabels()
        applyBadges()
        showCurrent()
        applyTheme()
        syncAllReminders()
        onDotsChanged?()
    }

    // MARK: Dot names

    @objc func renameMenu(_ s: NSMenuItem) { rename(s.tag) }
    @objc func clearName(_ s: NSMenuItem) { setLabel("", for: s.tag) }

    func rename(_ i: Int) {
        let alert = NSAlert()
        alert.messageText = "Name for \(theme(at: state.themeIDs[i]).name) dot"
        alert.informativeText = "Leave empty to show a plain colored dot."
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        f.stringValue = state.labels[i]
        alert.accessoryView = f
        alert.addButton(withTitle: "OK"); alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = f
        suspendAutoHide = true
        window.level = .normal
        let ok = alert.runModal() == .alertFirstButtonReturn
        window.level = .floating
        suspendAutoHide = false
        if ok { setLabel(f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines), for: i) }
        window.makeFirstResponder(textView)
    }

    func setLabel(_ t: String, for i: Int) {
        state.labels[i] = t
        Store.saveState(state)
        applyLabels()
    }

    func applyLabels() {
        for (i, b) in dots.enumerated() {
            b.label = state.labels[i]
            b.locked = state.locked[i]
            b.daily = i == state.dailyIndex
            b.toolTip = (state.labels[i].isEmpty ? theme(at: state.themeIDs[i]).name : state.labels[i]) + (i < 9 ? " (⌘\(i + 1))" : "") + " — double-click to rename"
        }
        dotStack.layoutSubtreeIfNeeded()
        let w = dotStack.fittingSize.width + 24
        window.minSize = NSSize(width: max(320, w + 190), height: 240)
        if window.frame.width < window.minSize.width {
            var f = window.frame; f.size.width = window.minSize.width; window.setFrame(f, display: true)
        }
        syncAccessoryWidth()
    }

    /// The accessory must be exactly as wide as the window: otherwise the centered dots overflow to the left,
    /// under the traffic lights, by however much the window width differs from the width the host was given.
    func syncAccessoryWidth() {
        // the host starts after the traffic lights, so only the space to its right is usable
        let inset = accHost.window == nil ? 0 : accHost.convert(NSPoint.zero, to: nil).x
        accHost.setFrameSize(NSSize(width: window.frame.width - inset, height: 28))
    }

    // MARK: Dot switching / persistence

    @objc func dotClicked(_ s: NSButton) { select(s.tag, focus: true) }

    func select(_ i: Int, focus: Bool) {
        snapshotCurrent(force: true)
        saveNow()
        state.current = i
        if i == state.dailyIndex { Daily.selected = Daily.today }   // opening (or re-clicking) Daily lands on today
        showCurrent()
        Store.saveState(state)
        applyTheme()
        if lockShown { promptIfLocked() }
        else if focus { window.makeFirstResponder(textView) }
    }

    /// Shows the current dot, or the lock screen when it is locked and not yet unlocked
    func showCurrent() {
        let i = state.current
        saveTimer?.invalidate()
        if state.locked[i] && !unlocked.contains(i) {
            lockShown = true
            textView.string = ""
            window.makeFirstResponder(nil)
            scroll.isHidden = true; lockOverlay.isHidden = false
        } else {
            lockShown = false
            scroll.isHidden = false; lockOverlay.isHidden = true
            loadCurrent()
        }
    }

    // MARK: Locking (Touch ID / password)

    func authenticate(reason: String, _ done: @escaping (Bool) -> Void) {
        let ctx = LAContext()
        guard !authInFlight, ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { done(false); return }
        authInFlight = true; suspendAutoHide = true
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            DispatchQueue.main.async {
                self.authInFlight = false; self.suspendAutoHide = false
                self.window.makeKeyAndOrderFront(nil)
                done(ok)
            }
        }
    }

    func promptIfLocked() { if lockShown { unlockCurrent() } }

    @objc func unlockCurrent() {
        let i = state.current
        authenticate(reason: "Unlock “\(name(i))” in Tomm") { ok in
            guard ok, self.state.current == i else { return }
            self.unlocked.insert(i)
            self.showCurrent(); self.applyTheme()
            self.window.makeFirstResponder(self.textView)
        }
    }

    func relockAll() {
        guard !unlocked.isEmpty else { return }
        saveNow()
        unlocked.removeAll()
        if state.locked[state.current] { showCurrent(); applyTheme() }
    }

    func hide() {
        snapshotCurrent(force: true)
        if isDailyCurrent && Daily.selected != Daily.today { saveNow(); selectDay(Daily.today) }
        relockAll(); window.orderOut(nil)
    }

    func name(_ i: Int) -> String { state.labels[i].isEmpty ? theme(at: state.themeIDs[i]).name : state.labels[i] }

    @objc func toggleLock(_ s: NSMenuItem) {
        let i = s.tag
        if state.locked[i] {
            authenticate(reason: "Remove the lock on “\(name(i))”") { ok in
                guard ok else { return }
                self.state.locked[i] = false
                Store.saveState(self.state)
                self.applyLabels()
                if i == self.state.current { self.showCurrent(); self.applyTheme() }
                Store.backupAll()
            }
        } else {
            state.locked[i] = true
            unlocked.insert(i)          // already open: stays open until the window is hidden
            Store.saveState(state)
            Store.removeBackup(of: i)   // locked notes are not copied to iCloud Drive
            History.removeAll(i)        // ...nor kept in version history
            Reminders.removeAll(dot: i) // ...nor shown in notifications
            applyLabels()
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let it = menu.items.first(where: { $0.action == #selector(toggleLock(_:)) }) else { return }
        it.title = state.locked[it.tag] ? "Remove Lock…" : "Lock with Touch ID"
    }

    func loadCurrent() {
        let i = state.current
        if isDailyCurrent {
            textView.isRichText = true
            textView.string = Daily.read(Daily.selected)
            dailyDiskDate = Daily.modified(Daily.selected)
            dailyUserTyped = false
            textView.undoManager?.removeAllActions()
            return
        }
        let url = Store.url(i, rich: rich)
        if rich, let d = try? Data(contentsOf: url),
           let a = try? NSAttributedString(data: d, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
            textView.textStorage?.setAttributedString(a)
        } else if !rich, let s = try? String(contentsOf: url, encoding: .utf8) {
            textView.string = s
        } else if let s = try? String(contentsOf: Store.url(i, rich: false), encoding: .utf8) {
            textView.string = s
        } else {
            textView.string = ""
        }
        textView.isRichText = rich
        textView.undoManager?.removeAllActions()
    }

    func saveNow() {
        saveTimer?.invalidate()
        guard !lockShown, let ts = textView.textStorage else { return }
        let i = state.current
        if isDailyCurrent {
            writeDaily(ts.string)
            return
        }
        if !state.locked[i] {
            History.snapshot(i, text: ts.string)
            syncReminders(i, ts.string)
        }
        if rich {
            let r = NSRange(location: 0, length: ts.length)
            if let d = try? ts.data(from: r, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
                try? d.write(to: Store.url(i, rich: true))
            }
            Store.backup([Store.url(i, rich: true)])
        } else {
            try? ts.string.write(to: Store.url(i, rich: false), atomically: true, encoding: .utf8)
            Store.backup([Store.url(i, rich: false)])
        }
    }

    /// Writes the shown day's note (never creates an empty file just from looking at a day)
    func writeDaily(_ text: String, day: String = Daily.selected) {
        let url = Daily.url(day)
        guard !text.isEmpty || FileManager.default.fileExists(atPath: url.path) else { return }
        if text.isEmpty, !dailyUserTyped, !Daily.read(day).isEmpty { return }   // never blank a note we did not blank ourselves
        try? text.write(to: url, atomically: true, encoding: .utf8)
        if day == Daily.selected { dailyDiskDate = Daily.modified(day) }
        Store.backup([url])
    }

    func textView(_ tv: NSTextView, clickedOnLink link: Any, at idx: Int) -> Bool {
        if let u = link as? URL { NSWorkspace.shared.open(u); return true }
        return false
    }

    func restyle() {
        guard rich, !lockShown, !textView.hasMarkedText(), let ts = textView.textStorage else { return }
        let base = NSFont.systemFont(ofSize: 15)
        let sel = textView.selectedRange()
        let reveal = (ts.string as NSString).paragraphRange(for: NSRange(location: min(sel.location, ts.length), length: min(sel.length, max(0, ts.length - sel.location))))
        revealed = reveal
        MarkdownStyler.apply(ts, palette: palette, base: base, reveal: reveal)
        textView.typingAttributes = [.font: base, .foregroundColor: palette.text]
    }

    /// Markdown markers are only shown on the line(s) holding the cursor
    func textViewDidChangeSelection(_ n: Notification) {
        guard rich, !lockShown, let ts = textView.textStorage else { return }
        let sel = textView.selectedRange()
        guard sel.location <= ts.length else { return }
        let p = (ts.string as NSString).paragraphRange(for: NSRange(location: sel.location, length: min(sel.length, ts.length - sel.location)))
        if p != revealed { restyle() }
    }

    func textDidChange(_ n: Notification) {
        dailyUserTyped = true
        restyle()
        textView.needsDisplay = true
        updateCount()
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in self?.saveNow() }
    }

    @objc func toggleMode() {
        guard !lockShown, !isDailyCurrent else { return }
        saveNow()
        if rich {
            // rich -> plain: keep text, drop styling
            state.rich[state.current] = false
            try? textView.string.write(to: Store.url(state.current, rich: false), atomically: true, encoding: .utf8)
        } else {
            state.rich[state.current] = true
        }
        Store.saveState(state)
        loadCurrent(); applyTheme()
    }

    // MARK: Daily dot

    var isDailyCurrent: Bool { state.current == state.dailyIndex }

    /// Turns the fixed Daily dot on (appending it) or off (it becomes an ordinary dot again; the day files stay on disk)
    func setDailyEnabled(_ on: Bool) {
        if on {
            guard state.dailyThemeID == nil, state.dotCount < Store.maxDots else { return }
            saveNow()
            state.addDot()
            moveDot(from: state.dotCount - 1, to: 0)   // Daily goes first; reuses the positional shift logic (flag not set yet)
            state.dailyThemeID = state.themeIDs[0]
            state.rich[0] = true
            if state.labels[0].isEmpty { state.labels[0] = "Daily" }
            Store.saveState(state)
            rebuildDotButtons(); applyLabels()
            select(0, focus: true)
        } else {
            guard let i = state.dailyIndex else { return }
            saveNow()
            // The day files stay in ~/.tomm/daily; the dot itself holds nothing of its own, so it goes away.
            if state.dotCount > Store.minDots { deleteDot(i) }
            state.dailyThemeID = nil
            Store.saveState(state)
            Daily.selected = Daily.today
            rebuildDotButtons(); applyLabels(); applyTheme()
        }
        startDailyWatcher()
        onDotsChanged?()
    }

    func startDailyWatcher() {
        dailyWatcher?.invalidate(); dailyWatcher = nil
        guard state.dailyThemeID != nil else { return }
        dailyWatcher = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.dailyTick() }
    }

    /// Picks up edits made by other processes, and follows midnight while the window shows "today"
    func dailyTick() {
        guard let d = state.dailyIndex else { return }
        let today = Daily.today
        if today != lastDailyToday {
            let followed = Daily.selected == lastDailyToday
            lastDailyToday = today
            if followed { selectDay(today) } else { refreshDayControls() }
            return
        }
        if isDailyCurrent && !lockShown {
            let disk = Daily.modified(Daily.selected)
            guard disk != dailyDiskDate else { return }
            dailyDiskDate = disk
            applyExternalDaily()
        } else {
            taskCounts[d] = Tasks.count(Daily.read(Daily.selected)); applyBadges()
        }
    }

    /// The file changed under us. Untouched editor: take the file. Unsaved typing wins (the next save overwrites the file).
    func applyExternalDaily() {
        guard saveTimer?.isValid != true else { return }
        let disk = Daily.read(Daily.selected)
        guard disk != textView.string else { return }
        let sel = textView.selectedRange()
        textView.string = disk
        textView.setSelectedRange(NSRange(location: min(sel.location, (disk as NSString).length), length: 0))
        dailyUserTyped = false
        restyle(); updateCount()
    }

    func selectDay(_ day: String) {
        guard isDailyCurrent else { Daily.selected = day; return }
        saveNow()
        Daily.selected = day
        loadCurrent(); applyTheme()
        window.makeFirstResponder(textView)
    }

    @objc func previousDay() { stepDay(1) }
    @objc func nextDay() { stepDay(-1) }
    /// `by` = 1 goes to the previous day that has a note, -1 to the next (up to today)
    func stepDay(_ by: Int) {
        guard isDailyCurrent else { return }
        let days = Daily.days()   // newest first
        guard let at = days.firstIndex(of: Daily.selected) else { return }
        let to = at + by
        if days.indices.contains(to) { selectDay(days[to]) }
    }
    @objc func dayPicked(_ s: NSPopUpButton) {
        if let day = s.selectedItem?.representedObject as? String { selectDay(day) }
    }

    func refreshDayControls() {
        let on = isDailyCurrent && !lockShown
        let controls: [NSView] = [dayPrev, dayPopup, dayNext]
        controls.forEach { $0.isHidden = !on }
        countLabel.isHidden = on
        histButton.isHidden = isDailyCurrent
        modeButton.isHidden = isDailyCurrent
        guard on else { return }
        let days = Daily.days()
        dayPopup.removeAllItems()
        for d in days {
            dayPopup.addItem(withTitle: Daily.label(d))
            dayPopup.lastItem?.representedObject = d
        }
        if let i = days.firstIndex(of: Daily.selected) { dayPopup.selectItem(at: i) }
        else { dayPopup.addItem(withTitle: Daily.label(Daily.selected)); dayPopup.selectItem(at: dayPopup.numberOfItems - 1) }
        dayPrev.isEnabled = (days.firstIndex(of: Daily.selected).map { $0 < days.count - 1 }) ?? true
        dayNext.isEnabled = Daily.selected != Daily.today
        for b in [dayPrev, dayNext] { b.contentTintColor = palette.statusText }
        dayPopup.contentTintColor = palette.statusText
        dayPopup.attributedTitle = NSAttributedString(string: dayPopup.titleOfSelectedItem ?? "",
            attributes: [.foregroundColor: palette.statusText, .font: NSFont.systemFont(ofSize: 11, weight: .semibold)])
    }

    // MARK: Appearance

    func applyTheme() {
        let p = palette
        let font: NSFont = rich ? .systemFont(ofSize: 15) : .monospacedSystemFont(ofSize: 14, weight: .regular)
        window.backgroundColor = p.bg
        textView.backgroundColor = p.bg
        scroll.backgroundColor = p.bg
        scroll.contentView.backgroundColor = p.bg
        fitTextView()
        textView.insertionPointColor = p.dot
        textView.selectedTextAttributes = [.backgroundColor: p.dot.withAlphaComponent(0.35)]
        textView.linkTextAttributes = [.foregroundColor: p.link, .underlineStyle: NSUnderlineStyle.single.rawValue]
        textView.typingAttributes = [.font: font, .foregroundColor: p.text]
        textView.drawImages = rich
        if rich { restyle() }
        else if let ts = textView.textStorage, ts.length > 0 {
            let r = NSRange(location: 0, length: ts.length)
            ts.addAttributes([.foregroundColor: p.text, .font: font], range: r)
        }
        histButton.contentTintColor = p.statusText
        todoButton.contentTintColor = p.statusText
        applyPinButton()
        lockIcon.contentTintColor = p.accent
        lockLabel.textColor = p.text
        status.layer?.backgroundColor = p.statusBg.cgColor
        countLabel.textColor = p.statusText
        modeButton.attributedTitle = NSAttributedString(string: rich ? "Rich Text" : "Plain Text",
            attributes: [.foregroundColor: p.statusText, .font: NSFont.systemFont(ofSize: 11, weight: .semibold)])
        for (i, b) in dots.enumerated() {
            b.color = theme(at: state.themeIDs[i]).palette(dark: isDark).dot
            b.selectedDot = i == state.current
        }
        updateCount()
        refreshDayControls()
    }

    func updateCount() {
        let s = textView.string
        let words = s.split { $0.isWhitespace || $0.isNewline }.count
        var t = "\(words) word\(words == 1 ? "" : "s") · \(s.count) chars"
        if !lockShown {
            let c = Tasks.count(s)
            taskCounts[state.current] = c
            if c.total > 0 { t += " · \(c.total - c.open)/\(c.total) ✓" }
        }
        countLabel.stringValue = t
        applyBadges()
    }

    func applyBadges() {
        for (i, b) in dots.enumerated() {
            let hidden = state.locked[i] && !unlocked.contains(i)
            b.badge = hidden ? 0 : (taskCounts[i]?.open ?? 0)
        }
    }

    func refreshTaskCounts() {
        for i in 0..<state.dotCount where i != state.current && !state.locked[i] { taskCounts[i] = Tasks.count(storedText(i)) }
        applyBadges()
    }

    func syncReminders(_ i: Int, _ text: String) {
        guard !state.locked[i], i != state.dailyIndex else { return }
        Reminders.sync(dot: i, text: text, title: name(i))
    }

    func syncAllReminders() {
        for i in 0..<state.dotCount where !state.locked[i] { syncReminders(i, i == state.current && !lockShown ? textView.string : storedText(i)) }
    }

    func snapshotCurrent(force: Bool) {
        let i = state.current
        guard !lockShown, !state.locked[i], !isDailyCurrent else { return }
        History.snapshot(i, text: textView.string, force: force)
    }

    @objc func togglePin() { pinned.toggle() }

    @objc func addTodo() {
        guard !lockShown else { return }
        window.makeFirstResponder(textView)
        textView.toggleCheckbox(nil)
    }

    func applyPinButton() {
        pinButton.image = NSImage(systemSymbolName: pinned ? "pin.fill" : "pin", accessibilityDescription: "Pin window")
        pinButton.toolTip = pinned ? "Unpin: hide when focus is lost" : "Pin: keep the window open"
        pinButton.contentTintColor = pinned ? palette.dot : palette.statusText
    }

    func applyMode() {
        window.isMovable = !attached
        window.collectionBehavior = (attached && !pinned) ? [] : [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.level = .floating
    }

    func windowDidResignKey(_ n: Notification) {
        guard attached, !pinned, !suspendAutoHide, window.isVisible else { return }
        lastAutoHide = Date()
        hide()
    }

    func windowDidMove(_ n: Notification) {
        guard !attached, window.isVisible else { return }
        UserDefaults.standard.set(NSStringFromPoint(window.frame.origin), forKey: Self.floatFrameKey)
    }

    func restoreFloatOrigin() -> Bool {
        guard let s = UserDefaults.standard.string(forKey: Self.floatFrameKey) else { return false }
        window.setFrameOrigin(NSPointFromString(s)); return true
    }

    /// The text view always fills the visible area, so a shrinking document never exposes unpainted space
    func fitTextView() {
        textView.minSize = NSSize(width: 0, height: scroll.contentSize.height)
    }

    func windowDidResize(_ n: Notification) { fitTextView(); syncAccessoryWidth() }

    func windowDidChangeEffectiveAppearance(_ n: Notification) { applyTheme() }
    func windowWillClose(_ n: Notification) { snapshotCurrent(force: true); saveNow(); relockAll() }

    // MARK: Stored text access (for URL scheme and export)

    func storedText(_ i: Int) -> String {
        if i == state.dailyIndex { return Daily.read(Daily.selected) }
        for rich in [state.rich[i], !state.rich[i]] {
            let url = Store.url(i, rich: rich)
            if rich, let d = try? Data(contentsOf: url),
               let a = try? NSAttributedString(data: d, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) { return a.string }
            if !rich, let t = try? String(contentsOf: url, encoding: .utf8) { return t }
        }
        return ""
    }

    func text(of i: Int) -> String? {
        if state.locked[i] && !unlocked.contains(i) { return nil }
        return i == state.current && !lockShown ? textView.string : storedText(i)
    }

    @discardableResult
    func mutate(_ i: Int, _ f: (String) -> String) -> Bool {
        guard let old = text(of: i) else { return false }
        let new = f(old)
        if !state.locked[i], i != state.dailyIndex { History.snapshot(i, text: old, force: true) }   // safety net for scripts and restores
        taskCounts[i] = Tasks.count(new); applyBadges()
        if i == state.current && !lockShown {
            textView.insertText(new, replacementRange: NSRange(location: 0, length: (old as NSString).length))
            saveNow()
        } else if i == state.dailyIndex {
            writeDaily(new)
        } else if state.rich[i] {
            let a = NSAttributedString(string: new, attributes: [.font: NSFont.systemFont(ofSize: 15)])
            if let d = try? a.data(from: NSRange(location: 0, length: a.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
                try? d.write(to: Store.url(i, rich: true))
            }
            Store.backup([Store.url(i, rich: true)])
        } else {
            try? new.write(to: Store.url(i, rich: false), atomically: true, encoding: .utf8)
            Store.backup([Store.url(i, rich: false)])
        }
        return true
    }

    /// "3", "daily", "yellow" -> dot index
    func dotIndex(_ q: String?) -> Int? {
        guard let q = q?.trimmingCharacters(in: .whitespaces), !q.isEmpty else { return nil }
        if let n = Int(q), (1...state.dotCount).contains(n) { return n - 1 }
        let l = q.lowercased()
        if l == "daily", let d = state.dailyIndex { return d }
        return (0..<state.dotCount).first { state.labels[$0].lowercased() == l } ?? (0..<state.dotCount).first { theme(at: state.themeIDs[$0]).name.lowercased() == l }
    }

    // MARK: Export

    func modal<T>(_ body: () -> T) -> T {
        suspendAutoHide = true; window.level = .normal
        defer { window.level = .floating; suspendAutoHide = false }
        return body()
    }

    func safeName(_ s: String) -> String { s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") }

    @objc func exportMarkdown() {
        guard !lockShown else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = safeName(name(state.current)) + ".md"
        if let t = UTType(filenameExtension: "md") { panel.allowedContentTypes = [t] }
        if modal({ panel.runModal() }) == .OK, let u = panel.url {
            try? textView.string.write(to: u, atomically: true, encoding: .utf8)
            copyImages(referenced: textView.string, to: u.deletingLastPathComponent())
        }
        window.makeKeyAndOrderFront(nil)
    }

    @objc func copyMarkdown() {
        guard !lockShown else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(textView.string, forType: .string)
    }

    @objc func exportAll() {
        saveNow()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.prompt = "Export Here"; panel.message = "Choose a folder: one Markdown file per dot (locked dots are skipped)."
        guard modal({ panel.runModal() }) == .OK, let dir = panel.url else { window.makeKeyAndOrderFront(nil); return }
        for i in 0..<state.dotCount {
            guard let t = text(of: i), !t.isEmpty else { continue }
            try? t.write(to: dir.appendingPathComponent("\(i + 1)-\(safeName(name(i))).md"), atomically: true, encoding: .utf8)
            copyImages(referenced: t, to: dir)
        }
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: Version history

    @objc func showHistory() {
        guard !lockShown, historySheet == nil else { return }
        let i = state.current
        History.snapshot(i, text: textView.string, force: true)
        let items = History.entries(i)
        if items.isEmpty {
            let a = NSAlert(); a.messageText = "No previous versions yet"
            a.informativeText = "Snapshots are taken as you write (at most every 5 minutes) and whenever you leave this dot."
            _ = modal { a.runModal() }
            return
        }
        let sheet = HistorySheet(entries: items, title: name(i))
        sheet.onRestore = { [weak self] text in self?.mutate(i) { _ in text } }
        sheet.onClose = { [weak self] in
            guard let self, let sh = self.historySheet else { return }
            self.window.endSheet(sh.panel)
        }
        historySheet = sheet
        suspendAutoHide = true
        window.beginSheet(sheet.panel) { [weak self] _ in
            self?.historySheet = nil; self?.suspendAutoHide = false
            self?.window.makeFirstResponder(self?.textView)
        }
    }

    // MARK: Export helpers

    func copyImages(referenced text: String, to dir: URL) {
        let ns = text as NSString
        var made = false
        Images.tokenRE.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m else { return }
            let src = Images.url(ns.substring(with: m.range(at: 2)))
            let dst = dir.appendingPathComponent("img")
            if !made { try? FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true); made = true }
            let target = dst.appendingPathComponent(src.lastPathComponent)
            try? FileManager.default.removeItem(at: target)
            try? FileManager.default.copyItem(at: src, to: target)
        }
    }

    // MARK: Menu actions
    @objc func renameCurrent() { rename(state.current) }
    @objc func selectDot(_ s: NSMenuItem) { select(s.tag, focus: true) }
    @objc func copyAll(_ s: Any?) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(textView.string, forType: .string)
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    var controller: MainController!
    var statusItem: NSStatusItem!
    var dotsMenu: NSMenu!
    var pendingURLs: [URL] = []
    /// Sparkle: reads SUFeedURL / SUPublicEDKey from Info.plist (set by build-app.sh)
    let updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    func applicationWillFinishLaunching(_ n: Notification) {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleGetURL(_:withReplyEvent:)),
                                                     forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        controller = MainController()
        controller.onDotsChanged = { [weak self] in self?.rebuildDotsMenu() }
        buildMenu()
        setupStatusItem()
        Store.backupAll()
        History.prune(dotCount: controller.state.dotCount)
        controller.refreshTaskCounts()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        controller.syncAllReminders()
        HotKey.handler = { [weak self] in self?.toggleFromHotKey() }
        HotKey.register()
        if pendingURLs.isEmpty { showWindow() }
        pendingURLs.forEach(handle); pendingURLs = []
    }

    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) { done([.banner, .sound]) }

    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        if let d = r.notification.request.content.userInfo["dot"] as? Int {
            DispatchQueue.main.async { self.controller.select(d, focus: true); self.showWindow() }
        }
        done()
    }

    @objc func handleGetURL(_ e: NSAppleEventDescriptor, withReplyEvent: NSAppleEventDescriptor) {
        guard let s = e.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue, let u = URL(string: s) else { return }
        if controller == nil { pendingURLs.append(u) } else { handle(u) }
    }

    /// tomm://show?dot=2 · tomm://add?dot=daily&text=… · tomm://set?dot=1&text=… · tomm://copy?dot=1 · tomm://toggle · tomm://hide
    func handle(_ url: URL) {
        let c = controller!
        let q = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        let target = c.dotIndex(q["dot"]) ?? c.state.current
        switch url.host ?? "" {
        case "add":
            guard let t = q["text"] else { return }
            if c.mutate(target, { $0.isEmpty || $0.hasSuffix("\n") ? $0 + t : $0 + "\n" + t }), q["show"] == "1" { c.select(target, focus: true); showWindow() }
        case "set":
            guard let t = q["text"] else { return }
            if c.mutate(target, { _ in t }), q["show"] == "1" { c.select(target, focus: true); showWindow() }
        case "copy":
            if let t = c.text(of: target) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string) }
        case "toggle":
            if c.window.isVisible { c.hide() } else { showWindow() }
        case "hide":
            c.hide()
        default: // show
            if q["dot"] != nil { c.select(target, focus: true) }
            showWindow()
        }
    }

    func toggleFromHotKey() {
        if controller.window.isVisible && NSApp.isActive && controller.window.isKeyWindow { controller.hide() } else { showWindow() }
    }

    @objc func configureShortcut() {
        let alert = NSAlert()
        alert.messageText = "Global Shortcut"
        alert.informativeText = "Opens or hides Tomm from any app. Press the key combination you want (it needs ⌘, ⌥ or ⌃)."
        let f = NSTextField(labelWithString: HotKey.current?.display ?? "Press a shortcut…")
        f.frame = NSRect(x: 0, y: 0, width: 220, height: 26)
        f.alignment = .center; f.font = .systemFont(ofSize: 18, weight: .medium)
        var chosen = HotKey.current
        // a local monitor sees key events during the modal session, before the alert's buttons do
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard let s = Shortcut(event: e) else { return e }
            chosen = s; f.stringValue = s.display
            return nil
        }
        defer { NSEvent.removeMonitor(monitor!) }
        alert.accessoryView = f
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Cancel"); alert.addButton(withTitle: "Disable")
        controller.suspendAutoHide = true
        let wasLevel = controller.window.level
        controller.window.level = .normal
        NSApp.activate(ignoringOtherApps: true)
        let r = alert.runModal()
        controller.window.level = wasLevel
        controller.suspendAutoHide = false
        if r == .alertFirstButtonReturn, let s = chosen { HotKey.current = s }
        else if r == .alertThirdButtonReturn { HotKey.current = nil }
    }

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let b = statusItem.button {
            b.image = NSImage(systemSymbolName: "circle.hexagongrid.fill", accessibilityDescription: "Tomm")
                ?? NSImage(systemSymbolName: "circle.fill", accessibilityDescription: "Tomm")
            b.image?.isTemplate = true
            b.target = self
            b.action = #selector(statusClicked)
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    @objc func statusClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let m = NSMenu()
            m.addItem(withTitle: "Show Tomm", action: #selector(showWindow), keyEquivalent: "").target = self
            let att = NSMenuItem(title: "Attached to Menu Bar", action: #selector(setAttached), keyEquivalent: "")
            att.target = self; att.state = controller.attached ? .on : .off
            let flo = NSMenuItem(title: "Floating Window", action: #selector(setFloating), keyEquivalent: "")
            flo.target = self; flo.state = controller.attached ? .off : .on
            m.addItem(att); m.addItem(flo); m.addItem(.separator())
            let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
            login.target = self
            login.state = SMAppService.mainApp.status == .enabled ? .on : .off
            m.addItem(login)
            let hk = NSMenuItem(title: "Global Shortcut: \(HotKey.current?.display ?? "none")…", action: #selector(configureShortcut), keyEquivalent: "")
            hk.target = self
            m.addItem(hk)
            let bk = NSMenuItem(title: Store.iCloudAvailable ? "Back Up to iCloud Drive" : "Back Up to iCloud Drive (iCloud Drive not found)",
                                action: #selector(toggleBackup), keyEquivalent: "")
            bk.target = self
            bk.state = Store.backupEnabled ? .on : .off
            bk.isEnabled = Store.iCloudAvailable
            m.addItem(bk)
            let dl = NSMenuItem(title: "Fixed Daily Dot", action: #selector(toggleDaily), keyEquivalent: "")
            dl.target = self
            dl.state = controller.state.dailyThemeID != nil ? .on : .off
            m.addItem(dl)
            m.addItem(.separator())
            let up = NSMenuItem(title: "Check for Updates…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
            up.target = updater
            m.addItem(up)
            let au = NSMenuItem(title: "Update Automatically", action: #selector(toggleAutoUpdate), keyEquivalent: "")
            au.target = self
            au.state = updater.updater.automaticallyChecksForUpdates ? .on : .off
            m.addItem(au)
            m.addItem(.separator())
            m.addItem(withTitle: "Quit Tomm", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            statusItem.menu = m
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else if controller.window.isVisible && (controller.window.isKeyWindow || !controller.attached) {
            controller.hide()
        } else if Date().timeIntervalSince(controller.lastAutoHide) < 0.25 {
            // the click that closed the attached window also hit the icon: stay closed
        } else {
            showWindow()
        }
    }

    @objc func showWindow() {
        if controller.attached || !controller.restoreFloatOrigin() { positionUnderStatusItem() }
        NSApp.activate(ignoringOtherApps: true)
        controller.window.makeKeyAndOrderFront(nil)
        if controller.lockShown { controller.promptIfLocked() }
        else { controller.window.makeFirstResponder(controller.textView) }
    }

    func positionUnderStatusItem() {
        guard let bw = statusItem.button?.window else { return }
        let f = bw.frame, w = controller.window
        var x = f.midX - w.frame.width / 2
        if let scr = bw.screen { x = min(max(x, scr.visibleFrame.minX + 8), scr.visibleFrame.maxX - w.frame.width - 8) }
        w.setFrameTopLeftPoint(NSPoint(x: x, y: f.minY - 6))
    }

    @objc func setAttached() { controller.attached = true; showWindow() }
    @objc func setFloating() { controller.attached = false; showWindow() }

    @objc func toggleBackup() {
        Store.backupEnabled.toggle()
        if Store.backupEnabled { Store.backupAll() }
    }

    @objc func toggleDaily() {
        controller.setDailyEnabled(controller.state.dailyThemeID == nil)
        showWindow()
    }

    @objc func toggleAutoUpdate() {
        let u = updater.updater
        u.automaticallyChecksForUpdates.toggle()
        u.automaticallyDownloadsUpdates = u.automaticallyChecksForUpdates
    }

    @objc func toggleLogin() {
        let svc = SMAppService.mainApp
        if svc.status == .enabled { try? svc.unregister() } else { try? svc.register() }
    }
    func applicationWillTerminate(_ n: Notification) { controller.snapshotCurrent(force: true); controller.saveNow() }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }

    func buildMenu() {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let m = NSMenu(title: title); items.forEach(m.addItem)
            let host = NSMenuItem(); host.submenu = m; main.addItem(host)
        }
        func item(_ t: String, _ a: Selector?, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = mods; i.target = target; return i
        }
        add("Tomm", [item("Quit Tomm", #selector(NSApplication.terminate(_:)), "q")])
        add("Edit", [
            item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "Z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            item("Copy All", #selector(MainController.copyAll(_:)), "c", [.command, .shift], target: controller),
        ])
        func find(_ t: String, _ k: String, _ action: NSTextFinder.Action, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = item(t, #selector(NSResponder.performTextFinderAction(_:)), k, mods); i.tag = action.rawValue; return i
        }
        add("Find", [
            find("Find…", "f", .showFindInterface),
            find("Find Next", "g", .nextMatch),
            find("Find Previous", "g", .previousMatch, [.command, .shift]),
            find("Use Selection for Find", "e", .setSearchString),
        ])
        add("Format", [
            item("Bold", Selector(("toggleBoldMarkdown:")), "b"),
            item("Italic", Selector(("toggleItalicMarkdown:")), "i"),
            item("Toggle Rich/Plain Text", #selector(MainController.toggleMode), "p", [.command, .shift], target: controller),
        ])
        add("Insert", [
            item("Date", Selector(("insertDateStamp:")), "d", [.command, .shift]),
            item("Time", Selector(("insertTimeStamp:")), "t", [.command, .shift]),
            item("Toggle Checkbox", Selector(("toggleCheckbox:")), "\r"),
            item("Table", Selector(("insertTableSkeleton:")), ""),
        ])
        add("Export", [
            item("Export as Markdown…", #selector(MainController.exportMarkdown), "e", [.command, .shift], target: controller),
            item("Copy as Markdown", #selector(MainController.copyMarkdown), "c", [.command, .option, .shift], target: controller),
            item("Export All Dots…", #selector(MainController.exportAll), "", target: controller),
        ])
        let dotsHost = NSMenuItem(); dotsMenu = NSMenu(title: "Dots"); dotsHost.submenu = dotsMenu
        main.addItem(dotsHost)
        rebuildDotsMenu()
        add("Window", [item("Minimize", #selector(NSWindow.miniaturize(_:)), "m")])
        NSApp.mainMenu = main
    }

    /// Rebuilds the "Dots" menu's per-dot entries (⌘1…⌘9) after dots are added or removed.
    func rebuildDotsMenu() {
        let m = dotsMenu!
        m.removeAllItems()
        for i in 0..<controller.state.dotCount {
            let it = NSMenuItem(title: "\(theme(at: controller.state.themeIDs[i]).name) Dot", action: #selector(MainController.selectDot(_:)), keyEquivalent: i < 9 ? "\(i + 1)" : "")
            it.keyEquivalentModifierMask = .command; it.target = controller; it.tag = i
            m.addItem(it)
        }
        m.addItem(.separator())
        let ren = NSMenuItem(title: "Rename Current Dot…", action: #selector(MainController.renameCurrent), keyEquivalent: "r")
        ren.keyEquivalentModifierMask = .command; ren.target = controller
        let hist = NSMenuItem(title: "Version History…", action: #selector(MainController.showHistory), keyEquivalent: "h")
        hist.keyEquivalentModifierMask = [.command, .option]; hist.target = controller
        m.addItem(ren); m.addItem(hist)
        if controller.state.dailyThemeID != nil {
            m.addItem(.separator())
            for (t, a, k) in [("Previous Day", #selector(MainController.previousDay), "["), ("Next Day", #selector(MainController.nextDay), "]")] {
                let it = NSMenuItem(title: t, action: a, keyEquivalent: k)
                it.keyEquivalentModifierMask = .command; it.target = controller
                m.addItem(it)
            }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
