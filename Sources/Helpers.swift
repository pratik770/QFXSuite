import SwiftUI

enum QFXHelpers {
    private static let ymdFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    private static let timeFormatters: [DateFormatter] = {
        ["h:mm a", "h:mma", "HH:mm:ss", "HH:mm"].map { fmt in
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = fmt
            return df
        }
    }()

    static func fmtNp(_ num: Double) -> String {
        let val = Int(num.rounded())
        let neg = val < 0
        let s = String(abs(val))
        guard s.count > 3 else { return (neg ? "-" : "") + s }

        let last3 = String(s.suffix(3))
        var rest = String(s.dropLast(3))
        var groups: [String] = []
        while !rest.isEmpty {
            groups.append(String(rest.suffix(2)))
            rest = String(rest.dropLast(min(2, rest.count)))
        }
        return (neg ? "-" : "") + groups.reversed().joined(separator: ",") + "," + last3
    }

    static func fmtNp(_ num: Int) -> String { fmtNp(Double(num)) }

    static func sanitizeSegment(_ text: String?, fallback: String = "Unknown", isTime: Bool = false) -> String {
        var val = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if isTime { val = val.replacingOccurrences(of: ":", with: "-") }
        val = val.replacingOccurrences(of: #"[\\/:*?"<>|\r\n\t]+"#, with: "_", options: .regularExpression)
        val = val.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        val = val.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return val.isEmpty ? fallback : val
    }

    static func parseTimeMinutes(_ timeStr: String) -> Int {
        let t = timeStr.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        for df in timeFormatters {
            if let dt = df.date(from: t) {
                let comps = Calendar.current.dateComponents([.hour, .minute], from: dt)
                return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
            }
        }
        return 9999
    }

    static func todayString() -> String {
        ymdFormatter.string(from: Date())
    }

    static func isShowStarted(dateStr: String, timeStr: String, now: Date = Date()) -> Bool {
        guard let showDate = ymdFormatter.date(from: String(dateStr.prefix(10))) else { return false }
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now)
        let showDayStart = cal.startOfDay(for: showDate)

        if showDayStart < todayStart { return true }
        if showDayStart > todayStart { return false }

        let mins = parseTimeMinutes(timeStr)
        if mins == 9999 { return false }
        let comps = cal.dateComponents([.hour, .minute], from: now)
        let nowMins = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        return mins <= nowMins
    }

    static func isShowFinalized(dateStr: String, timeStr: String, now: Date = Date(), graceMinutes: Int = QFXConfig.optimizedGraceMinutes) -> Bool {
        guard let showDate = ymdFormatter.date(from: String(dateStr.prefix(10))) else { return false }
        let cal = Calendar.current
        let mins = parseTimeMinutes(timeStr)
        if mins == 9999 {
            return cal.startOfDay(for: showDate) < cal.startOfDay(for: now)
        }
        guard let showStart = cal.date(byAdding: .minute, value: mins, to: cal.startOfDay(for: showDate)),
              let cutoff = cal.date(byAdding: .minute, value: graceMinutes, to: showStart) else {
            return false
        }
        return now >= cutoff
    }

    static func normalizeHall(_ name: String) -> String {
        let parts = name.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        if parts.count == 2, let num = Int(parts[1]) {
            return "\(parts[0].uppercased()) \(num)"
        }
        return name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    static func hallSortKey(_ hall: String) -> (String, Int) {
        let parts = hall.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        if parts.count == 2, let num = Int(parts[1]) {
            return (parts[0].uppercased(), num)
        }
        return (hall.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(), 0)
    }

    static func classifyChannel(channelName: String, channelId: String?, bookingColor: String) -> String {
        let ch = channelName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let cid = (channelId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let col = bookingColor.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ch == "BOXOFFICE" || cid == "4" || col == "#ff3131" { return "BOXOFFICE" }
        if !ch.isEmpty || !cid.isEmpty || col == "#0e4e91" { return "ONLINE" }
        return "UNKNOWN"
    }

    static func formatChannelBreakdown(_ counts: [String: Int]) -> String {
        counts
            .filter { $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { "\($0.key):\(fmtNp($0.value))" }
            .joined(separator: ", ")
    }

    static func parseChannelBreakdownString(_ raw: String) -> [String: Int] {
        var out: [String: Int] = [:]
        for part in raw.split(separator: ",") {
            let sub = part.trimmingCharacters(in: .whitespaces)
            guard let colonIdx = sub.lastIndex(of: ":") else { continue }
            let k = String(sub[..<colonIdx]).trimmingCharacters(in: .whitespaces)
            let vStr = String(sub[sub.index(after: colonIdx)...])
                .trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: ",", with: "")
            if !k.isEmpty, let parsedVal = Double(vStr) {
                let cnt = Int(parsedVal)
                if cnt > 0 {
                    out[k, default: 0] += cnt
                }
            }
        }
        return out
    }

    static func extractRowLetter(_ seatName: String) -> String {
        let s = seatName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let range = s.range(of: #"^[A-Z]+"#, options: .regularExpression) {
            return String(s[range])
        }
        return s
    }

    static func hasPodSuffix(_ seatName: String) -> Bool {
        let s = seatName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return s.range(of: #"^[A-Z]+\d+[A-Z]+\d*$"#, options: .regularExpression) != nil
    }

    static func naturalSeatNumber(_ seatName: String) -> Int {
        if let range = seatName.range(of: #"\d+"#, options: .regularExpression),
           let n = Int(seatName[range]) {
            return n
        }
        return 9999
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}