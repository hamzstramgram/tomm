import Foundation
import UserNotifications

/// "@demain 9h", "@lundi", "@14:30", "@2026-11-02 8h30", "@24/12" inside a note become macOS notifications.
enum Reminders {
    static let pattern = #"(?<![\w.])@(?:(aujourd['’]?hui|demain|après-demain|apres-demain|today|tomorrow|lundi|mardi|mercredi|jeudi|vendredi|samedi|dimanche|monday|tuesday|wednesday|thursday|friday|saturday|sunday|\d{4}-\d{2}-\d{2}|\d{1,2}/\d{1,2}(?:/\d{2,4})?)(?:[ ](\d{1,2}(?:h\d{0,2}|:\d{2})))?|(\d{1,2}(?:h\d{0,2}|:\d{2})))(?!\w)"#
    static let regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .anchorsMatchLines])
    private static let marker = try! NSRegularExpression(pattern: #"^[ \t]*([-*•]|\d+\.)[ \t]+(\[[ xX]\][ \t]+)?"#)
    private static let done = try! NSRegularExpression(pattern: #"^[ \t]*[-*][ \t]\[[xX]\]"#)

    private static let weekdays: [String: Int] = [
        "dimanche": 1, "sunday": 1, "lundi": 2, "monday": 2, "mardi": 3, "tuesday": 3, "mercredi": 4, "wednesday": 4,
        "jeudi": 5, "thursday": 5, "vendredi": 6, "friday": 6, "samedi": 7, "saturday": 7,
    ]

    struct Item { let id: String; let date: Date; let text: String }

    static func date(day: String?, time: String?, now: Date = Date()) -> Date? {
        let cal = Calendar.current
        var hm: (Int, Int)?
        if let t = time {
            let parts = t.lowercased().replacingOccurrences(of: "h", with: ":").split(separator: ":", omittingEmptySubsequences: false)
            guard let h = Int(parts[0]), (0..<24).contains(h) else { return nil }
            let m = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
            guard (0..<60).contains(m) else { return nil }
            hm = (h, m)
        }
        let today = cal.startOfDay(for: now)
        func at(_ d: Date) -> Date? { cal.date(bySettingHour: hm?.0 ?? 9, minute: hm?.1 ?? 0, second: 0, of: d) }
        func plus(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }

        guard let raw = day else {
            guard let t = at(today) else { return nil }
            return t > now ? t : cal.date(byAdding: .day, value: 1, to: t)
        }
        let d = raw.lowercased().replacingOccurrences(of: "’", with: "'")
        switch d {
        case "aujourd'hui", "aujourdhui", "today": return at(today)
        case "demain", "tomorrow": return at(plus(1))
        case "après-demain", "apres-demain": return at(plus(2))
        default: break
        }
        if let wd = weekdays[d] {
            for k in 0...7 where cal.component(.weekday, from: plus(k)) == wd {
                if let t = at(plus(k)), t > now { return t }
            }
            return nil
        }
        if d.contains("-") {
            let p = d.split(separator: "-").compactMap { Int($0) }
            guard p.count == 3, let day = cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) else { return nil }
            return at(day)
        }
        let p = d.split(separator: "/").compactMap { Int($0) }
        guard p.count >= 2 else { return nil }
        var year = cal.component(.year, from: now)
        let explicitYear = p.count > 2
        if explicitYear { year = p[2] < 100 ? 2000 + p[2] : p[2] }
        guard var day = cal.date(from: DateComponents(year: year, month: p[1], day: p[0])) else { return nil }
        if !explicitYear && day < today { day = cal.date(byAdding: .year, value: 1, to: day) ?? day }
        return at(day)
    }

    private static func stableHash(_ s: String) -> String {
        var h: UInt64 = 5381
        for b in s.utf8 { h = (h &* 33) &+ UInt64(b) }
        return String(h, radix: 36)
    }

    static func scan(_ text: String, dot: Int) -> [Item] {
        let ns = text as NSString
        var out: [Item] = []
        regex.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m else { return }
            let lineR = ns.lineRange(for: m.range)
            let line = ns.substring(with: lineR).trimmingCharacters(in: .newlines) as NSString
            let lr = NSRange(location: 0, length: line.length)
            if done.firstMatch(in: line as String, range: lr) != nil { return }
            func g(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
            guard let when = date(day: g(1), time: g(2) ?? g(3)), when > Date() else { return }
            var body = line as String
            let local = NSRange(location: m.range.location - lineR.location, length: m.range.length)
            body = (body as NSString).replacingCharacters(in: local, with: "")
            if let mk = marker.firstMatch(in: body, range: NSRange(location: 0, length: (body as NSString).length)) {
                body = (body as NSString).replacingCharacters(in: mk.range, with: "")
            }
            body = body.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let id = "tomm.dot\(dot).\(stableHash(body + "|" + String(Int(when.timeIntervalSince1970))))"
            out.append(Item(id: id, date: when, text: body.isEmpty ? "Reminder" : body))
        }
        return out
    }

    static func sync(dot: Int, text: String, title: String) {
        let center = UNUserNotificationCenter.current()
        let wanted = scan(text, dot: dot)
        center.getPendingNotificationRequests { reqs in
            let mine = reqs.map(\.identifier).filter { $0.hasPrefix("tomm.dot\(dot).") }
            let keep = Set(wanted.map(\.id))
            center.removePendingNotificationRequests(withIdentifiers: mine.filter { !keep.contains($0) })
            for r in wanted where !mine.contains(r.id) {
                let c = UNMutableNotificationContent()
                c.title = title; c.body = r.text; c.sound = .default; c.userInfo = ["dot": dot]
                let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: r.date)
                center.add(UNNotificationRequest(identifier: r.id, content: c,
                                                 trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
            }
        }
    }

    static func removeAll(dot: Int) {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { reqs in
            center.removePendingNotificationRequests(withIdentifiers: reqs.map(\.identifier).filter { $0.hasPrefix("tomm.dot\(dot).") })
        }
    }
}

/// Counts Markdown checkboxes.
enum Tasks {
    private static let re = try! NSRegularExpression(pattern: #"^[ \t]*[-*][ \t]\[([ xX])\]"#, options: [.anchorsMatchLines])
    static func count(_ text: String) -> (open: Int, total: Int) {
        var open = 0, total = 0
        let ns = text as NSString
        re.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m else { return }
            total += 1
            if ns.substring(with: m.range(at: 1)) == " " { open += 1 }
        }
        return (open, total)
    }
}
