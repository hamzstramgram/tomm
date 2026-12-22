import AppKit

/// Live Markdown styling: the text stays Markdown source, attributes are recomputed from it.
enum MarkdownStyler {
    /// `reveal` is the range (whole paragraphs) where syntax markers stay visible; elsewhere they are hidden.
    static func apply(_ ts: NSTextStorage, palette p: Palette, base: NSFont, reveal: NSRange) {
        let full = NSRange(location: 0, length: ts.length)
        guard full.length > 0 else { return }
        let text = ts.string
        let mono = NSFont.monospacedSystemFont(ofSize: base.pointSize - 1, weight: .regular)
        let fm = NSFontManager.shared

        func addTrait(_ t: NSFontTraitMask, _ r: NSRange) {
            ts.enumerateAttribute(.font, in: r) { v, sub, _ in
                if let f = v as? NSFont { ts.addAttribute(.font, value: fm.convert(f, toHaveTrait: t), range: sub) }
            }
        }
        func each(_ pattern: String, _ body: (NSTextCheckingResult) -> Void) {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else { return }
            re.enumerateMatches(in: text, range: full) { m, _, _ in if let m { body(m) } }
        }
        /// Syntax marker: dimmed on the focused line, collapsed to nothing elsewhere
        func marker(_ r: NSRange) {
            guard r.location != NSNotFound, r.length > 0 else { return }
            if NSIntersectionRange(r, reveal).length > 0 || (r.length == 0) || NSLocationInRange(r.location, reveal) {
                ts.addAttribute(.foregroundColor, value: p.accent, range: r)
            } else {
                ts.addAttributes([.foregroundColor: NSColor.clear, .font: NSFont.systemFont(ofSize: 0.01)], range: r)
            }
        }
        func dim(_ r: NSRange) { if r.location != NSNotFound, r.length > 0 { ts.addAttribute(.foregroundColor, value: p.accent, range: r) } }

        ts.beginEditing()
        ts.setAttributes([.font: base, .foregroundColor: p.text], range: full)

        // Block level
        each(#"^(#{1,3})[ \t]+(.+)$"#) { m in
            let level = m.range(at: 1).length
            let size = [22.0, 19.0, 17.0][level - 1]
            ts.addAttribute(.font, value: NSFont.systemFont(ofSize: size, weight: .bold), range: m.range)
            marker(NSRange(location: m.range.location, length: m.range(at: 2).location - m.range.location))
        }
        each(#"^>[ \t]?(.*)$"#) { m in
            ts.addAttribute(.foregroundColor, value: p.accent, range: m.range)
            addTrait(.italicFontMask, m.range)
        }
        each(#"^[ \t]*\|.*\|[ \t]*$"#) { m in ts.addAttribute(.font, value: mono, range: m.range) }
        each(#"^([ \t]*\|.*\|[ \t]*)(?=\n[ \t]*\|[ \t:\-|]+\|[ \t]*$)"#) { m in
            ts.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: base.pointSize - 1, weight: .bold), range: m.range)
        }
        each(#"^[ \t]*\|[ \t:\-|]+\|[ \t]*$"#) { m in dim(m.range) }
        each(#"^[ \t]*([-*•]|\d+\.)[ \t]"#) { m in dim(m.range(at: 1)) }
        each(#"^[ \t]*[-*][ \t](\[[ xX]\])[ \t](.*)$"#) { m in
            let mark = (text as NSString).substring(with: m.range(at: 1))
            let isDone = mark.lowercased() == "[x]"
            ts.addAttributes([.foregroundColor: isDone ? p.accent : p.dot,
                              .font: NSFont.monospacedSystemFont(ofSize: base.pointSize, weight: .bold)], range: m.range(at: 1))
            if isDone {
                let rest = m.range(at: 2)
                ts.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: rest)
                ts.addAttribute(.foregroundColor, value: p.accent, range: rest)
            }
        }

        // Inline
        each(#"\*\*(?=\S)(.+?)(?<=\S)\*\*"#) { m in
            addTrait(.boldFontMask, m.range)
            marker(NSRange(location: m.range.location, length: 2))
            marker(NSRange(location: m.range.upperBound - 2, length: 2))
        }
        each(#"(?<![\*\w])\*(?![\s\*])([^\*\n]+?)(?<![\s\*])\*(?![\*\w])"#) { m in
            addTrait(.italicFontMask, m.range)
            marker(NSRange(location: m.range.location, length: 1))
            marker(NSRange(location: m.range.upperBound - 1, length: 1))
        }
        each(#"(?<![\w_])_(?![\s_])([^_\n]+?)(?<![\s_])_(?![\w_])"#) { m in
            addTrait(.italicFontMask, m.range)
            marker(NSRange(location: m.range.location, length: 1))
            marker(NSRange(location: m.range.upperBound - 1, length: 1))
        }
        each(#"`([^`\n]+)`"#) { m in
            ts.addAttributes([.font: mono, .backgroundColor: p.statusBg], range: m.range)
            marker(NSRange(location: m.range.location, length: 1))
            marker(NSRange(location: m.range.upperBound - 1, length: 1))
        }
        // pasted images: dim the token and reserve room under it for the preview
        Images.tokenRE.enumerateMatches(in: text, range: full) { m, _, _ in
            guard let m else { return }
            let path = (text as NSString).substring(with: m.range(at: 2))
            ts.addAttribute(.foregroundColor, value: p.accent, range: m.range)
            guard let img = Images.image(path) else { return }
            let ps = NSMutableParagraphStyle()
            ps.paragraphSpacing = Images.displaySize(img).height + 10
            ts.addAttribute(.paragraphStyle, value: ps, range: (text as NSString).paragraphRange(for: m.range))
        }
        each(#"(?<!!)\[([^\]\n]+)\]\((\S+?)\)"#) { m in
            let label = m.range(at: 1), url = m.range(at: 2)
            marker(NSRange(location: m.range.location, length: 1))
            marker(NSRange(location: label.upperBound, length: m.range.upperBound - label.upperBound))
            if let u = URL(string: (text as NSString).substring(with: url)) {
                ts.addAttribute(.link, value: u, range: label)
            }
        }
        each(#"(?<![\(\[\w])https?://[^\s<>\)\]]+"#) { m in
            if let u = URL(string: (text as NSString).substring(with: m.range)) {
                ts.addAttribute(.link, value: u, range: m.range)
            }
        }
        // reminders: @demain 9h
        Reminders.regex.enumerateMatches(in: text, range: full) { m, _, _ in
            guard let m else { return }
            ts.addAttributes([.foregroundColor: p.link, .backgroundColor: p.statusBg], range: m.range)
        }
        ts.endEditing()
    }
}
