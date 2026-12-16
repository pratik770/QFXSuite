import SwiftUI
import UIKit

enum AnalyticsRangePreset: String, CaseIterable, Identifiable {
    case all = "All"
    case today = "Today"
    case weekly = "Weekly"
    case monthly = "Monthly"

    var id: String { rawValue }
}

struct NepaliFiscalYearOption: Identifiable, Hashable {
    var id: String { label }
    let label: String   // e.g. "FY 2083/84"
    let start: String   // Shrawan 1 in YYYY-MM-DD
    let end: String     // Ashadh end in YYYY-MM-DD
    let matchingDates: [String]
}

enum AnalyticsSlotFilter: String, CaseIterable, Identifiable {
    case all = "ALL"
    case morning = "Morning (<12PM)"
    case afternoon = "Afternoon (12-4PM)"
    case evening = "Evening (4-8PM)"
    case night = "Night (8PM+)"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .all: return "All"
        case .morning: return "Morning"
        case .afternoon: return "Matinee"
        case .evening: return "Evening"
        case .night: return "Night"
        }
    }

    var timeSubLabel: String {
        switch self {
        case .all: return "All"
        case .morning: return "<12 PM"
        case .afternoon: return "12–4 PM"
        case .evening: return "4–8 PM"
        case .night: return "8 PM+"
        }
    }

    static var activeSlots: [AnalyticsSlotFilter] {
        [.morning, .afternoon, .evening, .night]
    }

    static func classify(timeStr: String) -> AnalyticsSlotFilter {
        let mins = QFXHelpers.parseTimeMinutes(timeStr)
        if mins < 12 * 60 { return .morning }
        if mins < 16 * 60 { return .afternoon }
        if mins < 20 * 60 { return .evening }
        return .night
    }
}

enum AnalyticsSortMetric: String, CaseIterable, Identifiable {
    case gross = "Gross"
    case net = "Net"
    case sold = "Tickets"
    case occupancy = "Occ %"
    case perShow = "Per Show"
    case atp = "ATP"
    case onlPct = "ONL %"
    case boPct = "BO %"
    case shows = "Shows"

    var id: String { rawValue }

    var chartHeading: String {
        switch self {
        case .gross: return "Top Movies by Cumulative Gross (NPR)"
        case .net: return "Top Movies by Net Revenue (NPR)"
        case .sold: return "Top Movies by Tickets Sold"
        case .occupancy: return "Top Movies by Seat Occupancy (%)"
        case .perShow: return "Top Movies by Gross Per Show (NPR)"
        case .atp: return "Top Movies by Average Ticket Price (NPR)"
        case .onlPct: return "Top Movies by Online Ticket Share (%)"
        case .boPct: return "Top Movies by Box Office Share (%)"
        case .shows: return "Top Movies by Total Shows Scheduled"
        }
    }
}

struct AnalyticsStatEntry: Identifiable {
    var id: String { key }
    let key: String
    let gross: Double
    let net: Double
    let sold: Int
    let cap: Int
    let bo: Int
    let onl: Int
    let shows: Int
    let activeDays: Int
    let occ: Double

    var grossPerShow: Double { shows > 0 ? gross / Double(shows) : 0.0 }
    var atp: Int { sold > 0 ? Int((gross / Double(sold)).rounded()) : 0 }
    var onlPct: Int {
        let tot = bo + onl
        return tot > 0 ? Int((Double(onl) / Double(tot) * 100.0).rounded()) : 0
    }
    var boPct: Int {
        let tot = bo + onl
        return tot > 0 ? (100 - onlPct) : 0
    }

    func metricNumericValue(for metric: AnalyticsSortMetric) -> Double {
        switch metric {
        case .gross: return gross
        case .net: return net
        case .sold: return Double(sold)
        case .occupancy: return occ
        case .perShow: return grossPerShow
        case .atp: return Double(atp)
        case .onlPct: return Double(onlPct)
        case .boPct: return Double(boPct)
        case .shows: return Double(shows)
        }
    }

    func formattedMetricValue(for metric: AnalyticsSortMetric) -> String {
        switch metric {
        case .gross: return "NPR \(QFXHelpers.fmtNp(gross))"
        case .net: return "NPR \(QFXHelpers.fmtNp(net))"
        case .sold: return "\(QFXHelpers.fmtNp(sold)) tix"
        case .occupancy: return "\(String(format: "%.1f", occ))%"
        case .perShow: return "NPR \(QFXHelpers.fmtNp(grossPerShow))"
        case .atp: return "NPR \(atp)"
        case .onlPct: return "\(onlPct)% ONL"
        case .boPct: return "\(boPct)% BO"
        case .shows: return "\(QFXHelpers.fmtNp(shows)) shows"
        }
    }
}

struct AnalyticsDaySummary: Identifiable {
    var id: String { date }
    let date: String
    let gross: Double
    let net: Double
    let sold: Int
    let cap: Int
    let bo: Int
    let onl: Int
    let shows: Int

    var occupancy: Double {
        cap > 0 ? (Double(sold) / Double(cap)) * 100.0 : 0.0
    }
    var grossPerShow: Double {
        shows > 0 ? gross / Double(shows) : 0.0
    }
    var atp: Int {
        sold > 0 ? Int((gross / Double(sold)).rounded()) : 0
    }
    var onlPct: Int {
        let tot = bo + onl
        return tot > 0 ? Int((Double(onl) / Double(tot) * 100.0).rounded()) : 0
    }
    var boPct: Int {
        let tot = bo + onl
        return tot > 0 ? (100 - onlPct) : 0
    }

    func metricNumericValue(for metric: AnalyticsSortMetric) -> Double {
        switch metric {
        case .gross: return gross
        case .net: return net
        case .sold: return Double(sold)
        case .occupancy: return occupancy
        case .perShow: return grossPerShow
        case .atp: return Double(atp)
        case .onlPct: return Double(onlPct)
        case .boPct: return Double(boPct)
        case .shows: return Double(shows)
        }
    }

    func compactCellLabel(for metric: AnalyticsSortMetric) -> String {
        switch metric {
        case .gross: return compactMoney(gross)
        case .net: return compactMoney(net)
        case .sold: return QFXHelpers.fmtNp(sold)
        case .occupancy: return "\(Int(occupancy.rounded()))%"
        case .perShow: return compactMoney(grossPerShow)
        case .atp: return "\(atp)"
        case .onlPct: return "\(onlPct)%"
        case .boPct: return "\(boPct)%"
        case .shows: return "\(shows)sh"
        }
    }

    private func compactMoney(_ val: Double) -> String {
        if val >= 100_000 {
            return String(format: "%.1fL", val / 100_000.0)
        } else if val >= 1_000 {
            return String(format: "%.0fk", val / 1_000.0)
        }
        return "\(Int(val.rounded()))"
    }
}

// MARK: - Phase 2: Day 1–14 Trajectory Point
struct MovieTrajectoryPoint: Identifiable {
    var id: String { "\(movie)_D\(dayNumber)" }
    let movie: String
    let dayNumber: Int
    let date: String
    let dailyGross: Double
    let cumulativeGross: Double
    let dailySold: Int
    let cumulativeSold: Int
    let occupancy: Double
    let shows: Int
}

// MARK: - Phase 3: Showtime Slot x Format/Cinema Heatmap Cell
struct SlotHeatmapCell: Identifiable {
    var id: String { "\(rowKey)_\(slot.rawValue)" }
    let rowKey: String
    let slot: AnalyticsSlotFilter
    let shows: Int
    let sold: Int
    let cap: Int
    let gross: Double
    let bo: Int
    let onl: Int

    var occupancy: Double {
        cap > 0 ? (Double(sold) / Double(cap)) * 100.0 : 0.0
    }

    var grossPerShow: Double {
        shows > 0 ? gross / Double(shows) : 0.0
    }

    var onlPct: Int {
        let tot = bo + onl
        return tot > 0 ? Int((Double(onl) / Double(tot) * 100.0).rounded()) : 0
    }
}

enum AnalyticsAggregator {
    static func movieDayIndexMap(allShows: [ShowRecord]) -> [String: [String: Int]] {
        let byMovie = Dictionary(grouping: allShows) { $0.movie.trimmingCharacters(in: .whitespacesAndNewlines) }
        var map: [String: [String: Int]] = [:]
        for (movie, list) in byMovie where !movie.isEmpty {
            let sortedDates = Array(Set(list.map(\.date))).sorted()
            var dMap: [String: Int] = [:]
            for (idx, d) in sortedDates.enumerated() {
                dMap[d] = idx + 1
            }
            map[movie] = dMap
        }
        return map
    }

    /// Phase 2: Builds Day 1..maxDays cumulative & daily trajectory curves for selected movies
    static func buildMovieTrajectories(
        allShows: [ShowRecord],
        movies: [String],
        maxDays: Int = 14
    ) -> [MovieTrajectoryPoint] {
        let targetSet = Set(movies)
        let byMovie = Dictionary(grouping: allShows.filter {
            targetSet.contains($0.movie.trimmingCharacters(in: .whitespacesAndNewlines))
        }) { $0.movie.trimmingCharacters(in: .whitespacesAndNewlines) }

        var points: [MovieTrajectoryPoint] = []
        for movie in movies {
            guard let mShows = byMovie[movie], !mShows.isEmpty else { continue }
            let byDate = Dictionary(grouping: mShows, by: \.date)
            let sortedDates = byDate.keys.sorted().prefix(maxDays)

            var runningGross = 0.0
            var runningSold = 0
            for (idx, dateStr) in sortedDates.enumerated() {
                let list = byDate[dateStr] ?? []
                let dGross = list.reduce(0.0) { $0 + $1.gross_npr }
                let dSold = list.reduce(0) { $0 + $1.sold }
                let dCap = list.reduce(0) { $0 + $1.capacity }
                runningGross += dGross
                runningSold += dSold
                let occ = dCap > 0 ? (Double(dSold) / Double(dCap)) * 100.0 : 0.0

                points.append(MovieTrajectoryPoint(
                    movie: movie,
                    dayNumber: idx + 1,
                    date: dateStr,
                    dailyGross: dGross,
                    cumulativeGross: runningGross,
                    dailySold: dSold,
                    cumulativeSold: runningSold,
                    occupancy: occ,
                    shows: list.count
                ))
            }
        }
        return points
    }

    /// Phase 3: Normalizes raw QFX format strings into clean badges (2D, 3D, ATMOS, PLF, etc.)
    static func normalizedFormatLabel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if trimmed.isEmpty { return "2D / STD" }
        return trimmed
    }

    /// Phase 3: Builds a 2D Slot x Row matrix (rows = Formats or Top Cinemas)
    static func buildSlotHeatmapMatrix(
        shows: [ShowRecord],
        groupByCinema: Bool
    ) -> (rowKeys: [String], cells: [String: [AnalyticsSlotFilter: SlotHeatmapCell]]) {
        let groupedByRow: [String: [ShowRecord]]
        if groupByCinema {
            groupedByRow = Dictionary(grouping: shows) {
                let c = $0.cinema.trimmingCharacters(in: .whitespacesAndNewlines)
                return c.isEmpty ? "Unknown" : c
            }
        } else {
            groupedByRow = Dictionary(grouping: shows) { normalizedFormatLabel($0.format) }
        }

        let sortedRows = groupedByRow.keys.sorted { a, b in
            let ga = (groupedByRow[a] ?? []).reduce(0.0) { $0 + $1.gross_npr }
            let gb = (groupedByRow[b] ?? []).reduce(0.0) { $0 + $1.gross_npr }
            return ga > gb
        }

        var matrix: [String: [AnalyticsSlotFilter: SlotHeatmapCell]] = [:]
        for rowKey in sortedRows {
            let rowShows = groupedByRow[rowKey] ?? []
            let bySlot = Dictionary(grouping: rowShows) { AnalyticsSlotFilter.classify(timeStr: $0.show_time) }
            var rowCells: [AnalyticsSlotFilter: SlotHeatmapCell] = [:]
            for slot in AnalyticsSlotFilter.activeSlots {
                let list = bySlot[slot] ?? []
                rowCells[slot] = SlotHeatmapCell(
                    rowKey: rowKey,
                    slot: slot,
                    shows: list.count,
                    sold: list.reduce(0) { $0 + $1.sold },
                    cap: list.reduce(0) { $0 + $1.capacity },
                    gross: list.reduce(0.0) { $0 + $1.gross_npr },
                    bo: list.reduce(0) { $0 + $1.boxoffice_sold },
                    onl: list.reduce(0) { $0 + $1.online_sold }
                )
            }
            matrix[rowKey] = rowCells
        }
        return (Array(sortedRows.prefix(12)), matrix)
    }

    static func aggregate(
        shows: [ShowRecord],
        by keyPath: KeyPath<ShowRecord, String>,
        sortBy metric: AnalyticsSortMetric
    ) -> [AnalyticsStatEntry] {
        let grouped = Dictionary(grouping: shows) { item -> String in
            let raw = item[keyPath: keyPath].trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.isEmpty ? "Unknown" : raw
        }
        return buildEntries(from: grouped, sortBy: metric)
    }

    static func aggregateCinemas(
        shows: [ShowRecord],
        sortBy metric: AnalyticsSortMetric
    ) -> [AnalyticsStatEntry] {
        let grouped = Dictionary(grouping: shows) { item -> String in
            let cinema = item.cinema.trimmingCharacters(in: .whitespacesAndNewlines)
            let city = item.city.trimmingCharacters(in: .whitespacesAndNewlines)
            return "\(cinema.isEmpty ? "Unknown" : cinema) (\(city.isEmpty ? "Unknown" : city))"
        }
        return buildEntries(from: grouped, sortBy: metric)
    }

    static func dailySummaries(shows: [ShowRecord]) -> [String: AnalyticsDaySummary] {
        let grouped = Dictionary(grouping: shows, by: \.date)
        var result: [String: AnalyticsDaySummary] = [:]
        for (date, list) in grouped where !date.isEmpty {
            result[date] = AnalyticsDaySummary(
                date: date,
                gross: list.reduce(0.0) { $0 + $1.gross_npr },
                net: list.reduce(0.0) { $0 + $1.net_npr },
                sold: list.reduce(0) { $0 + $1.sold },
                cap: list.reduce(0) { $0 + $1.capacity },
                bo: list.reduce(0) { $0 + $1.boxoffice_sold },
                onl: list.reduce(0) { $0 + $1.online_sold },
                shows: list.count
            )
        }
        return result
    }

    static func sortedDailyList(shows: [ShowRecord]) -> [AnalyticsDaySummary] {
        dailySummaries(shows: shows).values.sorted { $0.date < $1.date }
    }

    private static func buildEntries(
        from grouped: [String: [ShowRecord]],
        sortBy metric: AnalyticsSortMetric
    ) -> [AnalyticsStatEntry] {
        return grouped.map { key, list in
            let gross = list.reduce(0.0) { $0 + $1.gross_npr }
            let net = list.reduce(0.0) { $0 + $1.net_npr }
            let sold = list.reduce(0) { $0 + $1.sold }
            let cap = list.reduce(0) { $0 + $1.capacity }
            let bo = list.reduce(0) { $0 + $1.boxoffice_sold }
            let onl = list.reduce(0) { $0 + $1.online_sold }
            let days = Set(list.map(\.date)).count
            let occ = cap > 0 ? (Double(sold) / Double(cap)) * 100.0 : 0.0
            return AnalyticsStatEntry(
                key: key,
                gross: gross,
                net: net,
                sold: sold,
                cap: cap,
                bo: bo,
                onl: onl,
                shows: list.count,
                activeDays: days,
                occ: occ
            )
        }.sorted { a, b in
            let va = a.metricNumericValue(for: metric)
            let vb = b.metricNumericValue(for: metric)
            if va != vb { return va > vb }
            return a.gross > b.gross
        }
    }

    @MainActor
    static func renderExecutiveCard4x5(
        titleRange: String,
        dateSpan: String,
        totalGross: Double,
        totalNet: Double,
        totalSold: Int,
        totalCap: Int,
        totalShows: Int,
        totalBO: Int,
        totalONL: Int,
        topMovies: [AnalyticsStatEntry]
    ) -> URL? {
        let size = CGSize(width: 1080, height: 1350)
        let renderer = UIGraphicsImageRenderer(size: size)
        let img = renderer.image { ctx in
            let cg = ctx.cgContext
            UIColor(red: 0.043, green: 0.059, blue: 0.090, alpha: 1.0).setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            let headerRect = CGRect(x: 48, y: 54, width: 984, height: 290)
            let headerPath = UIBezierPath(roundedRect: headerRect, cornerRadius: 24)
            UIColor(red: 0.075, green: 0.098, blue: 0.149, alpha: 1.0).setFill()
            headerPath.fill()

            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 34, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            "🎬 QFX BOX OFFICE ANALYTICS".draw(at: CGPoint(x: 80, y: 84), withAttributes: titleAttrs)

            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 22, weight: .semibold),
                .foregroundColor: UIColor(red: 0.58, green: 0.77, blue: 0.99, alpha: 1.0)
            ]
            "\(titleRange) • \(dateSpan)".draw(at: CGPoint(x: 80, y: 134), withAttributes: subAttrs)

            let grossAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 48, weight: .heavy),
                .foregroundColor: UIColor(red: 0.20, green: 0.83, blue: 0.60, alpha: 1.0)
            ]
            "NPR \(QFXHelpers.fmtNp(totalGross))".draw(at: CGPoint(x: 80, y: 184), withAttributes: grossAttrs)

            let occ = totalCap > 0 ? Double(totalSold) / Double(totalCap) * 100.0 : 0.0
            let atp = totalSold > 0 ? Int((totalGross / Double(totalSold)).rounded()) : 0
            let kpiAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 22, weight: .medium),
                .foregroundColor: UIColor(red: 0.82, green: 0.84, blue: 0.86, alpha: 1.0)
            ]
            "Net: NPR \(QFXHelpers.fmtNp(totalNet)) • \(QFXHelpers.fmtNp(totalSold))/\(QFXHelpers.fmtNp(totalCap)) (\(String(format: "%.1f", occ))%) • \(totalShows) shows • ATP \(atp)".draw(
                at: CGPoint(x: 80, y: 254),
                withAttributes: kpiAttrs
            )

            let chTot = max(1, totalBO + totalONL)
            let onlPct = Int((Double(totalONL) / Double(chTot) * 100.0).rounded())
            let boPct = 100 - onlPct
            let chAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 22, weight: .bold),
                .foregroundColor: UIColor(red: 0.38, green: 0.65, blue: 0.98, alpha: 1.0)
            ]
            "BO: \(QFXHelpers.fmtNp(totalBO)) (\(boPct)%)  vs  Online: \(QFXHelpers.fmtNp(totalONL)) (\(onlPct)%)".draw(
                at: CGPoint(x: 80, y: 294),
                withAttributes: chAttrs
            )

            let secAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 28, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            "Top Movies by Cumulative Gross".draw(at: CGPoint(x: 56, y: 384), withAttributes: secAttrs)

            let maxGross = max(1.0, topMovies.first?.gross ?? 1.0)
            var yPos: CGFloat = 440
            for (idx, m) in topMovies.prefix(7).enumerated() {
                let rowRect = CGRect(x: 48, y: yPos, width: 984, height: 112)
                let rowPath = UIBezierPath(roundedRect: rowRect, cornerRadius: 16)
                UIColor(red: 0.086, green: 0.106, blue: 0.149, alpha: 1.0).setFill()
                rowPath.fill()

                let share = totalGross > 0 ? (m.gross / totalGross) * 100.0 : 0.0
                let nameStr = "#\(idx + 1) \(m.key) (\(String(format: "%.1f", share))% • \(m.activeDays)d)"
                nameStr.draw(at: CGPoint(x: 74, y: yPos + 16), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 24, weight: .bold),
                    .foregroundColor: UIColor.white
                ])

                let valStr = "NPR \(QFXHelpers.fmtNp(m.gross))"
                valStr.draw(at: CGPoint(x: 760, y: yPos + 16), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 24, weight: .bold),
                    .foregroundColor: UIColor(red: 0.20, green: 0.83, blue: 0.60, alpha: 1.0)
                ])

                let trackRect = CGRect(x: 74, y: yPos + 54, width: 932, height: 14)
                UIColor(red: 0.12, green: 0.16, blue: 0.22, alpha: 1.0).setFill()
                UIBezierPath(roundedRect: trackRect, cornerRadius: 7).fill()

                let fillW = max(12.0, 932.0 * CGFloat(m.gross / maxGross))
                let fillRect = CGRect(x: 74, y: yPos + 54, width: fillW, height: 14)
                UIColor(red: 0.06, green: 0.73, blue: 0.51, alpha: 1.0).setFill()
                UIBezierPath(roundedRect: fillRect, cornerRadius: 7).fill()

                let metaStr = "\(QFXHelpers.fmtNp(m.sold)) tix (\(String(format: "%.1f", m.occ))% occ) • \(m.shows) shows • ONL \(m.onlPct)%"
                metaStr.draw(at: CGPoint(x: 74, y: yPos + 76), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 19, weight: .regular),
                    .foregroundColor: UIColor(red: 0.61, green: 0.64, blue: 0.69, alpha: 1.0)
                ])

                yPos += 124
            }
        }

        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("QFX_Analytics_Card.png")
        try? img.pngData()?.write(to: outURL)
        return outURL
    }
}

struct ShareActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct TrendChartView: View {
    let days: [AnalyticsDaySummary]
    var stackedChannels: Bool = false

    var body: some View {
        let visibleDays = Array(days.suffix(14))
        let maxGross = max(1.0, visibleDays.map(\.gross).max() ?? 1.0)
        let maxTix = max(1, visibleDays.map { max($0.sold, $0.bo + $0.onl) }.max() ?? 1)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(stackedChannels ? "📊 Daily BO vs Online Ticket Trend" : "📈 Daily Gross Trend (Last \(visibleDays.count) Active Days)")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(Color(hex: "#93C5FD"))
                Spacer()
                if stackedChannels {
                    HStack(spacing: 8) {
                        Label("BO", systemImage: "circle.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(Color(hex: "#F59E0B"))
                        Label("ONL", systemImage: "circle.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(Color(hex: "#10B981"))
                    }
                }
            }

            if visibleDays.isEmpty {
                Text("No multi-day trend points available.")
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "#9CA3AF"))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .bottom, spacing: 8) {
                        ForEach(visibleDays) { d in
                            VStack(spacing: 4) {
                                if stackedChannels {
                                    let tot = max(1, d.bo + d.onl)
                                    let barH = max(8.0, (Double(tot) / Double(maxTix)) * 84.0)
                                    let boRatio = Double(d.bo) / Double(tot)
                                    let boH = barH * boRatio
                                    let onlH = max(0.0, barH - boH)

                                    Text("\(QFXHelpers.fmtNp(d.sold))")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundColor(Color(hex: "#D1D5DB"))

                                    VStack(spacing: 1) {
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(Color(hex: "#10B981"))
                                            .frame(width: 22, height: CGFloat(onlH))
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(Color(hex: "#F59E0B"))
                                            .frame(width: 22, height: CGFloat(boH))
                                    }
                                } else {
                                    let barH = max(8.0, (d.gross / maxGross) * 84.0)
                                    Text(compactK(d.gross))
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundColor(Color(hex: "#34D399"))

                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(Color(hex: "#10B981"))
                                        .frame(width: 22, height: CGFloat(barH))
                                }

                                Text(String(d.date.suffix(5)))
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundColor(Color(hex: "#9CA3AF"))
                            }
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
        .padding(12)
        .background(Color(hex: "#131926"))
        .cornerRadius(12)
    }

    private func compactK(_ val: Double) -> String {
        if val >= 100_000 {
            return String(format: "%.1fL", val / 100_000.0)
        } else if val >= 1_000 {
            return String(format: "%.0fk", val / 1_000.0)
        }
        return "\(Int(val.rounded()))"
    }
}