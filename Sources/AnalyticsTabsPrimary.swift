import SwiftUI

// MARK: - Overview Tab
struct OverviewTabContent: View {
    let kpi: SQLKPIResult
    let topMovies: [SQLRankedGroupRow]
    let topCinemas: [SQLRankedGroupRow]
    let slotBreakdown: [SQLRankedGroupRow]
    let onTapMovie: (String) -> Void
    let onTapCinema: (String) -> Void

    var body: some View {
        VStack(spacing: 12) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                kpiTile(
                    title: "TOTAL GROSS",
                    value: "NPR \(QFXHelpers.fmtNp(kpi.grossNPR))",
                    sub: "Net: NPR \(QFXHelpers.fmtNp(kpi.netNPR))",
                    accent: Color(hex: "#34D399")
                )
                kpiTile(
                    title: "TICKETS SOLD",
                    value: QFXHelpers.fmtNp(kpi.sold),
                    sub: "Cap: \(QFXHelpers.fmtNp(kpi.capacity)) (\(String(format: "%.1f", kpi.occupancyPct))%)",
                    accent: Color(hex: "#60A5FA")
                )
                kpiTile(
                    title: "TOTAL SHOWS",
                    value: QFXHelpers.fmtNp(kpi.showCount),
                    sub: "\(kpi.dayCount) active day(s)",
                    accent: Color(hex: "#A78BFA")
                )
                kpiTile(
                    title: "AVG TICKET (ATP)",
                    value: "NPR \(QFXHelpers.fmtNp(kpi.atp))",
                    sub: kpi.showCount > 0 ? "NPR \(QFXHelpers.fmtNp(kpi.grossNPR / Double(kpi.showCount)))/show" : "—",
                    accent: Color(hex: "#FBBF24")
                )
            }

            // Box Office vs Online Channel Split Bar
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("🎟️ Channel Split (Box Office vs Online)")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                    Spacer()
                    Text("\(Int(kpi.boPct.rounded()))% BO • \(Int(kpi.onlPct.rounded()))% ONL")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(Color(hex: "#93C5FD"))
                }

                GeometryReader { geo in
                    let total = max(1, kpi.boSold + kpi.onlSold)
                    let boWidth = geo.size.width * CGFloat(kpi.boSold) / CGFloat(total)
                    HStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color(hex: "#EF4444"))
                            .frame(width: max(0, boWidth))
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color(hex: "#2563EB"))
                    }
                }
                .frame(height: 12)

                HStack {
                    Text("Box Office: \(QFXHelpers.fmtNp(kpi.boSold)) tix (NPR \(QFXHelpers.fmtNp(kpi.boGross)))")
                        .font(.system(size: 10.5))
                        .foregroundColor(Color(hex: "#FCA5A5"))
                    Spacer()
                    Text("Online: \(QFXHelpers.fmtNp(kpi.onlSold)) tix (NPR \(QFXHelpers.fmtNp(kpi.onlGross)))")
                        .font(.system(size: 10.5))
                        .foregroundColor(Color(hex: "#93C5FD"))
                }
            }
            .padding(12)
            .background(Color(hex: "#131926"))
            .cornerRadius(12)

            // Top 5 Movies Preview
            if !topMovies.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("🎬 Top Movies")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(.white)

                    ForEach(Array(topMovies.prefix(5).enumerated()), id: \.element.id) { idx, row in
                        Button {
                            onTapMovie(row.key)
                        } label: {
                            HStack(spacing: 8) {
                                Text("#\(idx + 1)")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundColor(Color(hex: "#FBBF24"))
                                    .frame(width: 24, alignment: .leading)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.key)
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(.white)
                                        .lineLimit(1)
                                    Text("\(row.activeDays)d • \(QFXHelpers.fmtNp(row.shows)) shows • \(QFXHelpers.fmtNp(row.sold))/\(QFXHelpers.fmtNp(row.cap)) (\(String(format: "%.1f", row.occ))%)")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                }

                                Spacer()

                                Text("NPR \(QFXHelpers.fmtNp(row.gross))")
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundColor(Color(hex: "#34D399"))
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
                .background(Color(hex: "#131926"))
                .cornerRadius(12)
            }

            // Top 5 Cinemas Preview
            if !topCinemas.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("🏢 Top Cinemas")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(.white)

                    ForEach(Array(topCinemas.prefix(5).enumerated()), id: \.element.id) { idx, row in
                        Button {
                            onTapCinema(row.key)
                        } label: {
                            HStack(spacing: 8) {
                                Text("#\(idx + 1)")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundColor(Color(hex: "#60A5FA"))
                                    .frame(width: 24, alignment: .leading)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.key)
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(.white)
                                        .lineLimit(1)
                                    Text("\(QFXHelpers.fmtNp(row.shows)) shows • \(QFXHelpers.fmtNp(row.sold)) tix • Occ \(String(format: "%.1f", row.occ))%")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                }

                                Spacer()

                                Text("NPR \(QFXHelpers.fmtNp(row.gross))")
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundColor(Color(hex: "#34D399"))
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
                .background(Color(hex: "#131926"))
                .cornerRadius(12)
            }
        }
    }

    private func kpiTile(title: String, value: String, sub: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(Color(hex: "#9CA3AF"))
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .monospaced))
                .foregroundColor(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(sub)
                .font(.system(size: 10.5))
                .foregroundColor(Color(hex: "#D1D5DB"))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(hex: "#131926"))
        .cornerRadius(10)
    }
}

// MARK: - Sortable Movies Tab
struct MoviesTabContent: View {
    let rows: [SQLRankedGroupRow]
    let sortField: MovieSortField
    let ascending: Bool
    let onSelectSort: (MovieSortField) -> Void
    let onToggleDirection: () -> Void
    let onTapMovie: (String) -> Void

    private var maxGross: Double {
        max(1.0, rows.map(\.gross).max() ?? 1.0)
    }

    var body: some View {
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("🎬 Top Movies (\(rows.count))")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(.white)

                    Spacer()

                    Button(action: onToggleDirection) {
                        HStack(spacing: 4) {
                            Image(systemName: ascending ? "arrow.up" : "arrow.down")
                            Text(ascending ? "Asc" : "Desc")
                        }
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundColor(Color(hex: "#93C5FD"))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(hex: "#1E293B"))
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(MovieSortField.allCases) { field in
                            let selected = (sortField == field)
                            Button {
                                onSelectSort(field)
                            } label: {
                                HStack(spacing: 4) {
                                    Text(field.rawValue)
                                    if selected {
                                        Image(systemName: ascending ? "chevron.up" : "chevron.down")
                                            .font(.system(size: 8.5, weight: .bold))
                                    }
                                }
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(selected ? .white : Color(hex: "#9CA3AF"))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(selected ? Color(hex: "#2563EB") : Color(hex: "#1F2937"))
                                .cornerRadius(6)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(10)
            .background(Color(hex: "#131926"))
            .cornerRadius(12)

            if rows.isEmpty {
                Text("No movies match the active filter.")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Color(hex: "#9CA3AF"))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                    .background(Color(hex: "#131926"))
                    .cornerRadius(12)
            } else {
                ForEach(Array(rows.enumerated()), id: \.element.id) { idx, row in
                    let barRatio = min(1.0, max(0.0, row.gross / maxGross))

                    Button {
                        onTapMovie(row.key)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .top, spacing: 8) {
                                Text("#\(idx + 1)")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundColor(Color(hex: "#FBBF24"))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(Color(hex: "#1E293B"))
                                    .cornerRadius(5)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.key)
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundColor(.white)
                                        .lineLimit(2)
                                    Text("\(row.activeDays)d • \(QFXHelpers.fmtNp(row.shows)) shows • \(QFXHelpers.fmtNp(row.sold))/\(QFXHelpers.fmtNp(row.cap)) (\(String(format: "%.1f", row.occ))%)")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                }

                                Spacer()

                                VStack(alignment: .trailing, spacing: 2) {
                                    Text("NPR \(QFXHelpers.fmtNp(row.gross))")
                                        .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                                        .foregroundColor(Color(hex: "#34D399"))
                                    Text("ATP \(QFXHelpers.fmtNp(row.atp))")
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .foregroundColor(Color(hex: "#D1D5DB"))
                                }
                            }

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color(hex: "#1F2937"))
                                        .frame(height: 5)
                                    Capsule()
                                        .fill(Color(hex: "#2563EB"))
                                        .frame(width: geo.size.width * barRatio, height: 5)
                                }
                            }
                            .frame(height: 5)

                            HStack {
                                Text("BO: \(QFXHelpers.fmtNp(row.boSold)) • ONL: \(QFXHelpers.fmtNp(row.onlSold)) (\(String(format: "%.1f", row.onlPct))%)")
                                Spacer()
                                Text("Tap for shows")
                                    .foregroundColor(Color(hex: "#93C5FD"))
                            }
                            .font(.system(size: 10.5))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                        }
                        .padding(11)
                        .background(Color(hex: "#131926"))
                        .cornerRadius(12)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Calendar & Heatmap Tab
struct CalendarPanelView: View {
    let dailySummaries: [String: SQLDailySummaryRow]
    let onSelectDate: (String) -> Void

    @State private var displayYear: Int = Calendar.current.component(.year, from: Date())
    @State private var displayMonth: Int = Calendar.current.component(.month, from: Date())

    private let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    private var maxDailyGross: Double {
        max(1.0, dailySummaries.values.map(\.gross).max() ?? 1.0)
    }

    var body: some View {
        VStack(spacing: 12) {
            // Day 1-14 Run-Day Heatmap Above Calendar
            DayHeatmapSection(
                dailySummaries: dailySummaries,
                onSelectDate: onSelectDate
            )

            // Monthly Box Office Calendar Heatmap
            VStack(spacing: 10) {
                HStack {
                    Button("◀") { shiftMonth(-1) }
                        .frame(width: 36, height: 32)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(8)
                    Spacer()
                    Text("\(Calendar.current.monthSymbols[displayMonth - 1]) \(String(displayYear))")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                    Spacer()
                    Button("▶") { shiftMonth(1) }
                        .frame(width: 36, height: 32)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(8)
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 6) {
                    ForEach(weekdays, id: \.self) { wd in
                        Text(wd)
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                    }

                    ForEach(Array(daysInMonth().enumerated()), id: \.offset) { _, day in
                        if day == 0 {
                            Color.clear.frame(height: 46)
                        } else {
                            let dStr = String(format: "%04d-%02d-%02d", displayYear, displayMonth, day)
                            let summary = dailySummaries[dStr]

                            Button {
                                if summary != nil {
                                    onSelectDate(dStr)
                                }
                            } label: {
                                VStack(spacing: 2) {
                                    Text("\(day)")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(.white)

                                    if let sum = summary {
                                        Text(compactGross(sum.gross))
                                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                            .foregroundColor(Color(hex: "#D1FAE5"))
                                            .lineLimit(1)
                                    } else {
                                        Text("—")
                                            .font(.system(size: 8.5))
                                            .foregroundColor(Color(hex: "#6B7280"))
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background(heatColor(for: summary?.gross))
                                .cornerRadius(7)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Text("Tap any highlighted date to inspect all shows for that day.")
                    .font(.system(size: 10.5))
                    .foregroundColor(Color(hex: "#9CA3AF"))
            }
            .padding(12)
            .background(Color(hex: "#131926"))
            .cornerRadius(12)
        }
        .onAppear {
            if let latest = dailySummaries.keys.sorted(by: >).first {
                let parts = latest.split(separator: "-")
                if parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]) {
                    displayYear = y
                    displayMonth = m
                }
            }
        }
    }

    private func heatColor(for gross: Double?) -> Color {
        guard let g = gross, g > 0 else { return Color(hex: "#1F2937") }
        let ratio = min(1.0, g / maxDailyGross)
        if ratio >= 0.75 { return Color(hex: "#047857") }
        if ratio >= 0.45 { return Color(hex: "#059669") }
        if ratio >= 0.20 { return Color(hex: "#065F46") }
        return Color(hex: "#064E3B")
    }

    private func compactGross(_ val: Double) -> String {
        if val >= 10_000_000 { return String(format: "%.1fCr", val / 10_000_000) }
        if val >= 100_000 { return String(format: "%.1fL", val / 100_000) }
        if val >= 1_000 { return String(format: "%.0fK", val / 1_000) }
        return "\(Int(val))"
    }

    private func shiftMonth(_ delta: Int) {
        displayMonth += delta
        if displayMonth < 1 { displayMonth = 12; displayYear -= 1 }
        if displayMonth > 12 { displayMonth = 1; displayYear += 1 }
    }

    private func daysInMonth() -> [Int] {
        var comps = DateComponents()
        comps.year = displayYear
        comps.month = displayMonth
        comps.day = 1
        let cal = Calendar.current
        guard let firstDate = cal.date(from: comps),
              let range = cal.range(of: .day, in: .month, for: firstDate) else { return [] }
        let weekday = cal.component(.weekday, from: firstDate)
        return Array(repeating: 0, count: weekday - 1) + Array(range)
    }
}

// MARK: - Day 1-14 Run-Day Heatmap Section
struct DayHeatmapSection: View {
    let dailySummaries: [String: SQLDailySummaryRow]
    let onSelectDate: (String) -> Void

    private var orderedDays: [SQLDailySummaryRow] {
        dailySummaries.values.sorted { $0.date < $1.date }
    }

    var body: some View {
        let rows = Array(orderedDays.prefix(14))
        let maxGross = max(1.0, rows.map(\.gross).max() ?? 1.0)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("🔥 Heatmap by Day (Day 1–14)")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
                Text("\(rows.count) day(s)")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(Color(hex: "#9CA3AF"))
            }

            if rows.isEmpty {
                Text("No daily records available for heatmap.")
                    .font(.system(size: 11.5))
                    .foregroundColor(Color(hex: "#9CA3AF"))
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { idx, item in
                        let ratio = min(1.0, item.gross / maxGross)
                        let bg: Color = {
                            if ratio >= 0.75 { return Color(hex: "#DC2626") }
                            if ratio >= 0.50 { return Color(hex: "#D97706") }
                            if ratio >= 0.25 { return Color(hex: "#059669") }
                            return Color(hex: "#1E3A8A")
                        }()

                        Button {
                            onSelectDate(item.date)
                        } label: {
                            VStack(spacing: 2) {
                                Text("D\(idx + 1)")
                                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(.white)
                                Text(shortDay(item.date))
                                    .font(.system(size: 8.5, design: .monospaced))
                                    .foregroundColor(Color.white.opacity(0.85))
                                Text(compactNPR(item.gross))
                                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(bg)
                            .cornerRadius(7)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(12)
        .background(Color(hex: "#131926"))
        .cornerRadius(12)
    }

    private func shortDay(_ ymd: String) -> String {
        guard ymd.count >= 10 else { return ymd }
        return String(ymd.suffix(5))
    }

    private func compactNPR(_ val: Double) -> String {
        if val >= 10_000_000 { return String(format: "%.1fCr", val / 10_000_000) }
        if val >= 100_000 { return String(format: "%.1fL", val / 100_000) }
        if val >= 1_000 { return String(format: "%.0fK", val / 1_000) }
        return "\(Int(val))"
    }
}