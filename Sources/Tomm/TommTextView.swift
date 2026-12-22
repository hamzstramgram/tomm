import AppKit

/// Text view with Markdown-oriented editing helpers: smart paste, date expansion, lists, checkboxes.
final class TommTextView: NSTextView {

    // MARK: Bold / italic as Markdown markers

    @objc func toggleBoldMarkdown(_ s: Any?) { wrap("**") }
    @objc func toggleItalicMarkdown(_ s: Any?) { wrap("*") }

    func wrap(_ m: String) {
        let r = selectedRange(), ns = string as NSString
        if r.length == 0 {
            insertText(m + m, replacementRange: r)
            setSelectedRange(NSRange(location: r.location + m.count, length: 0))
            return
        }
        // markers just outside the selection (e.g. a word selected inside **…**): remove them
        let n = (m as NSString).length
        if r.location >= n, r.upperBound + n <= ns.length,
           ns.substring(with: NSRange(location: r.location - n, length: n)) == m,
           ns.substring(with: NSRange(location: r.upperBound, length: n)) == m {
            var ok = true
            if m == "*" {   // don't mistake the edge of ** for italic
                let before = r.location >= 2 ? ns.substring(with: NSRange(location: r.location - 2, length: 2)) : ""
                let after = r.upperBound + 2 <= ns.length ? ns.substring(with: NSRange(location: r.upperBound, length: 2)) : ""
                ok = before != "**" && after != "**"
            }
            if ok {
                let outer = NSRange(location: r.location - n, length: r.length + 2 * n)
                insertText(ns.substring(with: r), replacementRange: outer)
                setSelectedRange(NSRange(location: r.location - n, length: r.length))
                return
            }
        }
        let sel = ns.substring(with: r)
        let isWrapped = sel.count >= 2 * m.count && sel.hasPrefix(m) && sel.hasSuffix(m) && !(m == "*" && sel.hasPrefix("**"))
        if isWrapped {
            let inner = String(sel.dropFirst(m.count).dropLast(m.count))
            insertText(inner, replacementRange: r)
            setSelectedRange(NSRange(location: r.location, length: (inner as NSString).length))
        } else {
            insertText(m + sel + m, replacementRange: r)
            setSelectedRange(NSRange(location: r.location + m.count, length: r.length))
        }
    }

    // MARK: Date / time

    static func stamp(_ fmt: String) -> String {
        let f = DateFormatter(); f.dateFormat = fmt; return f.string(from: Date())
    }
    @objc func insertDateStamp(_ s: Any?) { insertText(Self.stamp("yyyy-MM-dd"), replacementRange: selectedRange()) }
    @objc func insertTimeStamp(_ s: Any?) { insertText(Self.stamp("HH:mm"), replacementRange: selectedRange()) }

    /// "/d" + Tab -> date, "/t" + Tab -> time, "/dt" + Tab -> both
    override func insertTab(_ sender: Any?) {
        if tableTab(forward: true) { return }
        let ns = string as NSString, loc = selectedRange().location
        if expandTableToken() { return }
        for (tok, fmt) in [("/dt", "yyyy-MM-dd HH:mm"), ("/d", "yyyy-MM-dd"), ("/t", "HH:mm")] {
            let n = tok.count
            guard loc >= n, ns.substring(with: NSRange(location: loc - n, length: n)) == tok else { continue }
            if loc - n > 0, let c = Unicode.Scalar(ns.character(at: loc - n - 1)), !CharacterSet.whitespacesAndNewlines.contains(c) { continue }
            insertText(Self.stamp(fmt), replacementRange: NSRange(location: loc - n, length: n))
            return
        }
        super.insertTab(sender)
    }

    // MARK: Lists and checkboxes

    private static let listRE = try! NSRegularExpression(pattern: #"^([ \t]*)([-*•]|\d+\.)[ \t](\[[ xX]\][ \t])?"#)

    override func insertBacktab(_ sender: Any?) {
        if !tableTab(forward: false) { super.insertBacktab(sender) }
    }

    override func insertNewline(_ sender: Any?) {
        if tableNewline() { return }
        let ns = string as NSString, caret = selectedRange()
        let lineR = ns.lineRange(for: NSRange(location: caret.location, length: 0))
        let line = ns.substring(with: lineR).trimmingCharacters(in: .newlines)
        let lineEnd = lineR.location + (line as NSString).length
        guard caret.length == 0, caret.location == lineEnd,
              let m = Self.listRE.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) else {
            super.insertNewline(sender); return
        }
        let l = line as NSString
        if m.range.length == l.length {
            // empty item: remove the marker and leave the list
            insertText("", replacementRange: NSRange(location: lineR.location, length: l.length))
            return
        }
        let indent = l.substring(with: m.range(at: 1))
        var bullet = l.substring(with: m.range(at: 2))
        if bullet.hasSuffix("."), let n = Int(bullet.dropLast()) { bullet = "\(n + 1)." }
        let box = m.range(at: 3).location != NSNotFound ? "[ ] " : ""
        super.insertNewline(sender)
        insertText("\(indent)\(bullet) \(box)", replacementRange: selectedRange())
    }

    /// ⌘↩ : add / tick / untick a Markdown checkbox on the current line
    @objc func toggleCheckbox(_ s: Any?) {
        let ns = string as NSString
        let lineR = ns.lineRange(for: selectedRange())
        let line = ns.substring(with: lineR).trimmingCharacters(in: .newlines) as NSString
        let full = NSRange(location: 0, length: line.length)
        func rep(_ r: NSRange, _ t: String) { insertText(t, replacementRange: NSRange(location: lineR.location + r.location, length: r.length)) }
        if let m = try? NSRegularExpression(pattern: #"^[ \t]*[-*][ \t]\[([ xX])\]"#).firstMatch(in: line as String, range: full) {
            let r = m.range(at: 1)
            rep(r, line.substring(with: r) == " " ? "x" : " ")
        } else if let m = try? NSRegularExpression(pattern: #"^([ \t]*[-*][ \t])"#).firstMatch(in: line as String, range: full) {
            rep(NSRange(location: m.range(at: 1).upperBound, length: 0), "[ ] ")
        } else {
            let indentLen = line.length - (line as String).drop(while: { $0 == " " || $0 == "\t" }).count
            rep(NSRange(location: indentLen, length: 0), "- [ ] ")
        }
    }

    // MARK: Smart paste

    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let u = urls.first, Images.exts.contains(u.pathExtension.lowercased()), let path = Images.importFile(u) {
            insertImageToken(path); return
        }
        if pb.string(forType: .string) == nil, let img = NSImage(pasteboard: pb), let path = Images.save(img) {
            insertImageToken(path); return
        }
        if let s = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !s.isEmpty, !s.contains(where: \.isWhitespace),
           let u = URL(string: s), let scheme = u.scheme?.lowercased(), ["http", "https"].contains(scheme), u.host != nil {
            let r = selectedRange()
            if r.length > 0 {
                let sel = (string as NSString).substring(with: r)
                insertText("[\(sel)](\(s))", replacementRange: r)
            } else {
                insertText(s, replacementRange: r)
                fetchTitle(u, s)
            }
            return
        }
        pasteAsPlainText(sender)
    }

    private func fetchTitle(_ url: URL, _ s: String) {
        var req = URLRequest(url: url, timeoutInterval: 6)
        req.setValue("Mozilla/5.0 (Macintosh) Tomm", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let data else { return }
            let slice = data.prefix(300_000)
            guard let html = String(data: slice, encoding: .utf8) ?? String(data: slice, encoding: .isoLatin1),
                  let re = try? NSRegularExpression(pattern: #"<title[^>]*>(.*?)</title>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]),
                  let m = re.firstMatch(in: html, range: NSRange(location: 0, length: (html as NSString).length)) else { return }
            var t = (html as NSString).substring(with: m.range(at: 1))
            for (a, b) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&nbsp;", " ")] {
                t = t.replacingOccurrences(of: a, with: b)
            }
            t = t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                .replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
            guard !t.isEmpty else { return }
            if t.count > 160 { t = String(t.prefix(160)) + "…" }
            DispatchQueue.main.async { self?.replaceBareURL(s, with: t) }
        }.resume()
    }

    private func replaceBareURL(_ s: String, with title: String) {
        let ns = string as NSString
        var search = NSRange(location: 0, length: ns.length)
        while true {
            let r = ns.range(of: s, options: [], range: search)
            if r.location == NSNotFound { return }
            let before = r.location >= 2 ? ns.substring(with: NSRange(location: r.location - 2, length: 2)) : ""
            let prev = r.location >= 1 ? ns.substring(with: NSRange(location: r.location - 1, length: 1)) : ""
            if before != "](" && prev != "[" {
                let sel = selectedRange()
                if shouldChangeText(in: r, replacementString: "[\(title)](\(s))") {
                    replaceCharacters(in: r, with: "[\(title)](\(s))")
                    didChangeText()
                    // keep the caret where the user was working
                    let delta = ("[\(title)](\(s))" as NSString).length - r.length
                    setSelectedRange(sel.location >= r.upperBound ? NSRange(location: sel.location + delta, length: sel.length) : sel)
                }
                return
            }
            let next = r.upperBound
            search = NSRange(location: next, length: ns.length - next)
        }
    }

    // MARK: Clickable checkboxes

    private static let boxRE = try! NSRegularExpression(pattern: #"^[ \t]*[-*][ \t](\[[ xX]\])"#)

    /// Toggles the "[ ]" / "[x]" under a point (view coordinates). Returns false when the point is not on a box.
    @discardableResult
    func toggleCheckboxClick(at pt: NSPoint) -> Bool {
        guard let lm = layoutManager, let tc = textContainer, string.count > 0 else { return false }
        let o = textContainerOrigin
        let p = NSPoint(x: pt.x - o.x, y: pt.y - o.y)
        var frac: CGFloat = 0
        let ci = lm.characterIndexForGlyph(at: lm.glyphIndex(for: p, in: tc, fractionOfDistanceThroughGlyph: &frac))
        let ns = string as NSString
        guard ci < ns.length else { return false }
        let lineR = ns.lineRange(for: NSRange(location: ci, length: 0))
        let line = ns.substring(with: lineR) as NSString
        guard let m = Self.boxRE.firstMatch(in: line as String, range: NSRange(location: 0, length: line.length)) else { return false }
        let box = NSRange(location: lineR.location + m.range(at: 1).location, length: 3)
        guard NSLocationInRange(ci, box) else { return false }
        // the nearest glyph is returned even for clicks far away: make sure the point really is on the box
        let hit = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: box, actualCharacterRange: nil), in: tc).insetBy(dx: -3, dy: -2)
        guard hit.contains(p) else { return false }
        let inner = NSRange(location: box.location + 1, length: 1)
        insertText(ns.substring(with: inner) == " " ? "x" : " ", replacementRange: inner)
        return true
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1, toggleCheckboxClick(at: convert(event.locationInWindow, from: nil)) { return }
        super.mouseDown(with: event)
    }

    // MARK: Pasted images

    var drawImages = true

    private func insertImageToken(_ path: String) {
        let ns = string as NSString, r = selectedRange()
        let atLineStart = r.location == 0 || ns.character(at: r.location - 1) == 10
        insertText((atLineStart ? "" : "\n") + "![](\(path))\n", replacementRange: r)
    }

    /// Draws each pasted image under the line holding its Markdown token (the styler reserves the space).
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard drawImages, let lm = layoutManager, textContainer != nil else { return }
        let text = string, ns = text as NSString
        Images.tokenRE.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m, let img = Images.image(ns.substring(with: m.range(at: 2))) else { return }
            let gr = lm.glyphRange(forCharacterRange: m.range, actualCharacterRange: nil)
            guard gr.length > 0 else { return }
            let used = lm.lineFragmentUsedRect(forGlyphAt: gr.upperBound - 1, effectiveRange: nil)
            let size = Images.displaySize(img), o = textContainerOrigin
            let r = NSRect(x: o.x + textContainer!.lineFragmentPadding, y: o.y + used.maxY + 4, width: size.width, height: size.height)
            guard r.intersects(dirtyRect) else { return }
            img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    // MARK: Markdown tables

    private struct TableCtx { var range: NSRange; var rows: [[String]]; var row: Int; var col: Int; var trailingNewline: Bool }

    private static func isTableLine(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespaces).hasPrefix("|") }

    private static func cells(_ line: String) -> [String] {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") && !t.hasSuffix("\\|") { t.removeLast() }
        return t.replacingOccurrences(of: "\\|", with: "\u{1}").components(separatedBy: "|")
            .map { $0.replacingOccurrences(of: "\u{1}", with: "\\|").trimmingCharacters(in: .whitespaces) }
    }
    private static func isSeparator(_ c: [String]) -> Bool {
        !c.isEmpty && c.allSatisfy { $0.range(of: #"^:?-+:?$"#, options: .regularExpression) != nil }
    }

    /// Re-aligns the columns; separator rows keep their alignment colons.
    private static func format(_ rows: [[String]]) -> [String] {
        let n = rows.map(\.count).max() ?? 0
        let padded = rows.map { $0 + [String](repeating: "", count: n - $0.count) }
        var widths = [Int](repeating: 3, count: n)
        for r in padded where !isSeparator(r) { for (i, c) in r.enumerated() { widths[i] = max(widths[i], c.count) } }
        return padded.map { r in
            let sep = isSeparator(r)
            let cs = r.enumerated().map { (i, c) -> String in
                let w = widths[i]
                if sep {
                    let l = c.hasPrefix(":"), rt = c.hasSuffix(":")
                    return (l ? ":" : "") + String(repeating: "-", count: w - (l ? 1 : 0) - (rt ? 1 : 0)) + (rt ? ":" : "")
                }
                return c + String(repeating: " ", count: w - c.count)
            }
            return "| " + cs.joined(separator: " | ") + " |"
        }
    }

    private func tableContext() -> TableCtx? {
        let ns = string as NSString, caret = selectedRange().location
        let cur = ns.lineRange(for: NSRange(location: min(caret, ns.length), length: 0))
        guard Self.isTableLine(ns.substring(with: cur)) else { return nil }
        var start = cur.location, end = cur.upperBound
        while start > 0 {
            let prev = ns.lineRange(for: NSRange(location: start - 1, length: 0))
            guard Self.isTableLine(ns.substring(with: prev)) else { break }
            start = prev.location
        }
        while end < ns.length {
            let next = ns.lineRange(for: NSRange(location: end, length: 0))
            guard Self.isTableLine(ns.substring(with: next)) else { break }
            end = next.upperBound
        }
        let range = NSRange(location: start, length: end - start)
        var lines = ns.substring(with: range).components(separatedBy: "\n")
        let trailing = lines.last == ""
        if trailing { lines.removeLast() }
        let row = ns.substring(with: NSRange(location: start, length: cur.location - start)).filter { $0 == "\n" }.count
        let before = ns.substring(with: NSRange(location: cur.location, length: max(0, caret - cur.location)))
        let col = max(0, before.filter { $0 == "|" }.count - 1)
        return TableCtx(range: range, rows: lines.map(Self.cells), row: row, col: col, trailingNewline: trailing)
    }

    /// Replaces the table by its formatted version and selects the content of cell (row, col).
    private func apply(_ t: TableCtx, row: Int, col: Int) {
        let lines = Self.format(t.rows)
        insertText(lines.joined(separator: "\n") + (t.trailingNewline ? "\n" : ""), replacementRange: t.range)
        let r = min(row, lines.count - 1)
        let cs = t.rows[r]
        let c = min(col, max(0, (t.rows.map(\.count).max() ?? 1) - 1))
        // column widths come from the formatted line itself
        let formatted = lines[r]
        var pos = 2
        let parts = formatted.dropFirst(2).dropLast(2).components(separatedBy: " | ")
        for k in 0..<c where k < parts.count { pos += parts[k].count + 3 }
        let before = lines[..<r].reduce(0) { $0 + $1.count + 1 }
        let content = c < cs.count ? cs[c].count : 0
        setSelectedRange(NSRange(location: t.range.location + before + pos, length: content))
    }

    private func tableTab(forward: Bool) -> Bool {
        guard var t = tableContext() else { return false }
        let n = t.rows.map(\.count).max() ?? 1
        var row = t.row, col = t.col
        func step() {
            if forward { col += 1; if col >= n { col = 0; row += 1 } }
            else { col -= 1; if col < 0 { col = n - 1; row -= 1 } }
        }
        step()
        while row >= 0, row < t.rows.count, Self.isSeparator(t.rows[row]) { step() }
        if row < 0 { row = 0; col = 0 }
        if row >= t.rows.count { t.rows.append([String](repeating: "", count: n)); row = t.rows.count - 1; col = 0 }
        apply(t, row: row, col: col)
        return true
    }

    /// Enter inside a table adds a row below; Enter on an empty row ends the table.
    private func tableNewline() -> Bool {
        guard var t = tableContext() else { return false }
        let n = t.rows.map(\.count).max() ?? 1
        let empty = t.rows[t.row].allSatisfy(\.isEmpty)
        if empty && t.row > 0 && !Self.isSeparator(t.rows[t.row]) {
            let ns = string as NSString
            let cur = ns.lineRange(for: NSRange(location: selectedRange().location, length: 0))
            insertText("", replacementRange: cur)
            return true
        }
        t.rows.insert([String](repeating: "", count: n), at: t.row + 1)
        apply(t, row: t.row + 1, col: 0)
        return true
    }

    /// "/table" + Tab at the start of a line
    private func expandTableToken() -> Bool {
        let ns = string as NSString, loc = selectedRange().location, tok = "/table"
        guard loc >= tok.count, ns.substring(with: NSRange(location: loc - tok.count, length: tok.count)) == tok else { return false }
        let start = loc - tok.count
        guard start == 0 || ns.character(at: start - 1) == 10 else { return false }
        insertTable(replacing: NSRange(location: start, length: tok.count))
        return true
    }

    @objc func insertTableSkeleton(_ s: Any?) {
        let r = selectedRange(), ns = string as NSString
        if r.location > 0 && ns.character(at: r.location - 1) != 10 { insertText("\n", replacementRange: r) }
        insertTable(replacing: selectedRange())
    }

    private func insertTable(replacing r: NSRange) {
        let rows = [["Col 1", "Col 2", "Col 3"], ["---", "---", "---"], ["", "", ""]]
        let lines = Self.format(rows)
        insertText(lines.joined(separator: "\n") + "\n", replacementRange: r)
        let before = lines[..<2].reduce(0) { $0 + $1.count + 1 }
        setSelectedRange(NSRange(location: r.location + before + 2, length: 0))
    }
}
