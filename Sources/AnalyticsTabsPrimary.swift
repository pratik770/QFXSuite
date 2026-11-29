import SwiftUI
import Charts

struct AnalyticsMoviesTab: View {
    let shows: [ShowRecord]
    let allShowsForTrajectory: [ShowRecord]
    let totalGross: Double
    let sortMetric: AnalyticsSortMetric
    let onSelectShow: (ShowRecord) -> Void

    @State private var trajectoryMovie: String? = nil
    @State private var selectedCompareMovies: [String] = []
    @State private var didSeedCompare = false
    @State private var trajectoryMetricMode: Int = 0 // 0=Cumulative Gross, 1=Daily Gross, 2=Occupancy %
    @State private var trajectoryWindowDays: Int = 14 // 7 or 14

    var body: some View {
        let ranked = AnalyticsAggregator.aggregate(shows: shows, by: \.movie, sortBy: sortMetric)
        let maxMetricVal = max(0.001, ranked.first?.metricNumericValue(for: sortMetric) ?? 1.0)
        let allMovieNames = AnalyticsAggregator.aggregate(shows: allShowsForTrajectory, by: \.movie, sortBy: .gross).map(\.key)
        let activeCompare = selectedCompareMovies.filter { allMovieNames.contains($0) }
        let trajectoryPoints = AnalyticsAggregator.buildMovieTrajectories(
            allShows: allShowsForTrajectory,
            movies: activeCompare,
            maxDays: trajectoryWindowDays
        )

        ScrollView {
            VStack(spacing: 10) {
                // Phase 2: Opening Weekend & Day 1–14 Trajectory Curves Card (Swift Charts)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("📈 Day 1–\(trajectoryWindowDays) Lifecycle Trajectory")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(.white)
                            Text("Compare opening legs & word-of-mouth momentum across runs")
                                .font(.system(size: 10.5))
                                .foregroundColor(Color(hex: "#9CA3AF"))
                        }
                        Spacer()
                        Picker("Window", selection: $trajectoryWindowDays) {
                            Text("7D").tag(7)
                            Text("14D").tag(14)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 92)
                    }

                    // Metric mode selector
                    Picker("Trajectory Metric", selection: $trajectoryMetricMode) {
                        Text("Cumulative NPR").tag(0)
                        Text("Daily NPR").tag(1)
                        Text("Occ %").tag(2)
                    }
                    .pickerStyle(.segmented)

                    // Interactive Movie Comparison Chips (up to 5 movies)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(allMovieNames.prefix(15), id: \.self) { mTitle in
                                let isSel = activeCompare.contains(mTitle)
                                Button {
                                    toggleCompareMovie(mTitle)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: isSel ? "checkmark.circle.fill" : "plus.circle")
                                            .font(.system(size: 10.5))
                                        Text(mTitle)
                                            .font(.system(size: 11, weight: .bold))
                                            .lineLimit(1)
                                    }
                                    .foregroundColor(isSel ? .white : Color(hex: "#D1D5DB"))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(isSel ? Color(hex: "#2563EB") : Color(hex: "#1F2937"))
                                    .cornerRadius(14)
                                }
                            }
                        }
                    }

                    if trajectoryPoints.isEmpty {
                        Text("Select 1 to 5 movies above to plot their Day 1–\(trajectoryWindowDays) curve.")
                            .font(.system(size: 11.5))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                            .padding(.vertical, 16)
                    } else {
                        Chart(trajectoryPoints) { pt in
                            let yVal: Double = {
                                switch trajectoryMetricMode {
                                case 1: return pt.dailyGross
                                case 2: return pt.occupancy
                                default: return pt.cumulativeGross
                                }
                            }()

                            LineMark(
                                x: .value("Run Day", pt.dayNumber),
                                y: .value("Value", yVal)
                            )
                            .foregroundStyle(by: .value("Movie", pt.movie))
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.catmullRom)

                            PointMark(
                                x: .value("Run Day", pt.dayNumber),
                                y: .value("Value", yVal)
                            )
                            .foregroundStyle(by: .value("Movie", pt.movie))
                            .symbolSize(26)
                        }
                        .chartXScale(domain: 1...max(2, trajectoryWindowDays))
                        .chartXAxis {
                            AxisMarks(values: .stride(by: trajectoryWindowDays == 7 ? 1 : 2)) { val in
                                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                                    .foregroundStyle(Color(hex: "#1F2937"))
                                AxisValueLabel {
                                    if let d = val.as(Int.self) {
                                        Text("D\(d)")
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundStyle(Color(hex: "#9CA3AF"))
                                    }
                                }
                            }
                        }
                        .chartYAxis {
                            AxisMarks(position: .leading) { val in
                                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                                    .foregroundStyle(Color(hex: "#1F2937"))
                                AxisValueLabel {
                                    if let num = val.as(Double.self) {
                                        Text(formatChartAxis(num, isPct: trajectoryMetricMode == 2))
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundStyle(Color(hex: "#9CA3AF"))
                                    }
                                }
                            }
                        }
                        .chartLegend(position: .bottom, alignment: .leading, spacing: 8)
                        .frame(height: 195)
                        .padding(.top, 4)

                        // Quick Day-1 vs Day-3 / Cumulative Milestone Strip
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(activeCompare, id: \.self) { mTitle in
                                let mPts = trajectoryPoints.filter { $0.movie == mTitle }
                                if let d1 = mPts.first, let last = mPts.last {
                                    let d3Text: String = {
                                        if let d3 = mPts.first(where: { $0.dayNumber == 3 }) {
                                            return " • D3 Cum: NPR \(QFXHelpers.fmtNp(d3.cumulativeGross))"
                                        }
                                        return ""
                                    }()
                                    Text("• \(mTitle): D1 NPR \(QFXHelpers.fmtNp(d1.dailyGross))\(d3Text) • D\(last.dayNumber) Total: NPR \(QFXHelpers.fmtNp(last.cumulativeGross))")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(Color(hex: "#D1D5DB"))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                }
                            }
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(12)
                .background(Color(hex: "#131926"))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(hex: "#1E3A8A"), lineWidth: 1))
                .cornerRadius(12)

                // Existing Top Movies Horizontal Bar Chart
                VStack(alignment: .leading, spacing: 8) {
                    Text(sortMetric.chartHeading)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                    Text("Tap any movie below for Day 1 / Day 2 / Day N trajectory & seat maps")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#9CA3AF"))

                    if ranked.isEmpty {
                        Text("No cached movie records match the current filters.")
                            .font(.system(size: 12))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                            .padding(.vertical, 8)
                    } else {
                        ForEach(ranked.prefix(7)) { item in
                            let val = item.metricNumericValue(for: sortMetric)
                            Button {
                                trajectoryMovie = item.key
                            } label: {
                                HStack(spacing: 8) {
                                    Text(item.key)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundColor(Color(hex: "#E5E7EB"))
                                        .lineLimit(1)
                                        .frame(width: 96, alignment: .leading)

                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(Color(hex: "#1F2937"))
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(Color(hex: "#10B981"))
                                                .frame(width: max(5, geo.size.width * CGFloat(min(1.0, max(0.0, val / maxMetricVal)))))
                                        }
                                    }
                                    .frame(height: 12)

                                    Text(item.formattedMetricValue(for: sortMetric))
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundColor(Color(hex: "#D1D5DB"))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                        .frame(width: 104, alignment: .trailing)
                                }
                            }
                        }
                    }
                }
                .padding(12)
                .background(Color(hex: "#131926"))
                .cornerRadius(12)

                ForEach(Array(ranked.enumerated()), id: \.element.id) { idx, item in
                    let share = totalGross > 0 ? (item.gross / totalGross) * 100.0 : 0.0
                    Button {
                        trajectoryMovie = item.key
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("#\(idx + 1) \(item.key)  (\(String(format: "%.1f", share))% share • \(item.activeDays)d)")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(.white)
                                    .multilineTextAlignment(.leading)

                                Text("NPR \(QFXHelpers.fmtNp(item.gross)) (\(QFXHelpers.fmtNp(item.grossPerShow))/show) • \(QFXHelpers.fmtNp(item.sold)) tix (\(String(format: "%.1f", item.occ))% occ) • ATP \(item.atp) • ONL \(item.onlPct)%")
                                    .font(.system(size: 11.5))
                                    .foregroundColor(Color(hex: "#9CA3AF"))
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Color(hex: "#6B7280"))
                        }
                        .padding(12)
                        .background(Color(hex: "#161B26"))
                        .cornerRadius(10)
                    }
                }
            }
            .padding(.bottom, 16)
        }
        .onAppear {
            if !didSeedCompare {
                didSeedCompare = true
                let top3 = AnalyticsAggregator.aggregate(shows: allShowsForTrajectory, by: \.movie, sortBy: .gross)
                    .prefix(3)
                    .map(\.key)
                selectedCompareMovies = Array(top3)
            }
        }
        .sheet(isPresented: Binding(
            get: { trajectoryMovie != nil },
            set: { if !$0 { trajectoryMovie = nil } }
        )) {
            if let movie = trajectoryMovie {
                MovieTrajectorySheet(
                    movieName: movie,
                    allShows: allShowsForTrajectory,
                    onSelectShow: { show in
                        trajectoryMovie = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            onSelectShow(show)
                        }
                    }
                )
                .presentationDetents([.medium, .large])
            }
        }
    }

    private func toggleCompareMovie(_ title: String) {
        if let idx = selectedCompareMovies.firstIndex(of: title) {
            selectedCompareMovies.remove(at: idx)
        } else {
            if selectedCompareMovies.count >= 5 {
                selectedCompareMovies.removeFirst()
            }
            selectedCompareMovies.append(title)
        }
    }

    private func formatChartAxis(_ val: Double, isPct: Bool) -> String {
        if isPct {
            return "\(Int(val.rounded()))%"
        }
        if val >= 10_000_000 {
            return String(format: "%.1fCr", val / 10_000_000.0)
        } else if val >= 100_000 {
            return String(format: "%.1fL", val / 100_000.0)
        } else if val >= 1_000 {
            return String(format: "%.0fk", val / 1_000.0)
        }
        return "\(Int(val.rounded()))"
    }
}

struct MovieTrajectorySheet: View {
    let movieName: String
    let allShows: [ShowRecord]
    let onSelectShow: (ShowRecord) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var expandedDate: String? = nil

    var body: some View {
        let movieShows = allShows.filter { $0.movie.trimmingCharacters(in: .whitespacesAndNewlines) == movieName }
        let dailyList = AnalyticsAggregator.sortedDailyList(shows: movieShows)
        let totalGross = movieShows.reduce(0.0) { $0 + $1.gross_npr }
        let totalSold = movieShows.reduce(0) { $0 + $1.sold }

        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Total Run: \(dailyList.count) day(s) • \(movieShows.count) shows")
                            .font(.system(size: 12))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                        Text("Cumulative: NPR \(QFXHelpers.fmtNp(totalGross)) • \(QFXHelpers.fmtNp(totalSold)) tickets")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(Color(hex: "#34D399"))
                    }
                    .listRowBackground(Color(hex: "#131926"))
                }

                if dailyList.count > 1 {
                    Section {
                        TrendChartView(days: dailyList, stackedChannels: false)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }

                Section(header: Text("Day-by-Day Trajectory (Tap Day for Shows & Seat Maps)").foregroundColor(Color(hex: "#93C5FD"))) {
                    ForEach(Array(dailyList.enumerated()), id: \.element.id) { idx, day in
                        let totCh = day.bo + day.onl
                        let onlPct = totCh > 0 ? Int((Double(day.onl) / Double(totCh) * 100.0).rounded()) : 0

                        Button {
                            expandedDate = (expandedDate == day.date) ? nil : day.date
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text("Day \(idx + 1) • \(day.date) \(expandedDate == day.date ? "▲" : "▼")")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(.white)
                                    Spacer()
                                    Text("NPR \(QFXHelpers.fmtNp(day.gross))")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(Color(hex: "#34D399"))
                                }
                                Text("\(QFXHelpers.fmtNp(day.sold))/\(QFXHelpers.fmtNp(day.cap)) tix (\(String(format: "%.1f", day.occupancy))%) • \(day.shows) shows • ONL \(onlPct)%")
                                    .font(.system(size: 11))
                                    .foregroundColor(Color(hex: "#9CA3AF"))
                            }
                        }
                        .listRowBackground(Color(hex: "#161B26"))

                        if expandedDate == day.date {
                            let dayShows = movieShows
                                .filter { $0.date == day.date }
                                .sorted { a, b in
                                    if a.cinema != b.cinema { return a.cinema < b.cinema }
                                    return QFXHelpers.parseTimeMinutes(a.show_time) < QFXHelpers.parseTimeMinutes(b.show_time)
                                }
                            ForEach(dayShows) { s in
                                Button {
                                    onSelectShow(s)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("  🎬 \(s.cinema) • \(s.hall) • \(s.show_time)\(s.has_seat_snapshot ? " [SNAP]" : "")")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundColor(Color(hex: "#93C5FD"))
                                        Text("     \(QFXHelpers.fmtNp(s.sold))/\(QFXHelpers.fmtNp(s.capacity)) (\(String(format: "%.1f", s.occupancy_pct))%) • NPR \(QFXHelpers.fmtNp(s.gross_npr))")
                                            .font(.system(size: 11))
                                            .foregroundColor(Color(hex: "#9CA3AF"))
                                    }
                                }
                                .listRowBackground(Color(hex: "#111827"))
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color(hex: "#0B0F17").ignoresSafeArea())
            .navigationTitle(movieName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct CalendarPanelView: View {
    let shows: [ShowRecord]
    let availableDates: Set<String>
    let sortMetric: AnalyticsSortMetric
    @Binding var pickedCalDate: String?
    let onSelectShow: (ShowRecord) -> Void

    @State private var calYear: Int = Calendar.current.component(.year, from: Date())
    @State private var calMonth: Int = Calendar.current.component(.month, from: Date())
    @State private var didAnchorMonth = false

    private let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    var body: some View {
        let dailyMap = AnalyticsAggregator.dailySummaries(shows: shows)
        let maxMetricVal = max(0.001, dailyMap.values.map { $0.metricNumericValue(for: sortMetric) }.max() ?? 1.0)
        let monthName = (1...12).contains(calMonth) ? Calendar.current.monthSymbols[calMonth - 1] : "Month"

        ScrollView {
            VStack(spacing: 10) {
                HStack {
                    Button("◀") { shiftMonth(-1) }
                        .frame(width: 36, height: 30)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(8)
                    Spacer()
                    VStack(spacing: 1) {
                        Text("\(monthName) \(String(calYear))")
                            .font(.system(size: 15, weight: .bold))
                        Text("All Cached Days • Metric: \(sortMetric.rawValue)")
                            .font(.system(size: 10))
                            .foregroundColor(Color(hex: "#34D399"))
                    }
                    Spacer()
                    Button("▶") { shiftMonth(1) }
                        .frame(width: 36, height: 30)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(8)
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                    ForEach(weekdays, id: \.self) { wd in
                        Text(wd)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                    }

                    ForEach(Array(daysInMonth().enumerated()), id: \.offset) { _, day in
                        if day == 0 {
                            Color.clear.frame(height: 50)
                        } else {
                            let dStr = String(format: "%04d-%02d-%02d", calYear, calMonth, day)
                            let stat = dailyMap[dStr]
                            let ratio = stat != nil ? (stat!.metricNumericValue(for: sortMetric) / maxMetricVal) : 0.0
                            let intensity = stat != nil ? min(1.0, max(0.28, ratio)) : 0.0
                            let isPicked = pickedCalDate == dStr

                            Button {
                                pickedCalDate = (pickedCalDate == dStr) ? nil : dStr
                            } label: {
                                VStack(spacing: 2) {
                                    Text("\(day)")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(.white)
                                    if let st = stat {
                                        Text(st.compactCellLabel(for: sortMetric))
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundColor(Color(hex: "#D1FAE5"))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.75)
                                    } else {
                                        Text("-")
                                            .font(.system(size: 9))
                                            .foregroundColor(Color(hex: "#6B7280"))
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 50)
                                .background(stat != nil ? Color(hex: "#059669").opacity(intensity) : Color(hex: "#161B26"))
                                .cornerRadius(7)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7)
                                        .stroke(isPicked ? Color(hex: "#60A5FA") : Color.clear, lineWidth: 2)
                                )
                            }
                        }
                    }
                }

                if let d = pickedCalDate, let st = dailyMap[d] {
                    let dayShows = shows
                        .filter { $0.date == d }
                        .sorted { a, b in
                            if a.cinema != b.cinema { return a.cinema < b.cinema }
                            let ha = QFXHelpers.hallSortKey(a.hall), hb = QFXHelpers.hallSortKey(b.hall)
                            if ha != hb { return ha < hb }
                            return QFXHelpers.parseTimeMinutes(a.show_time) < QFXHelpers.parseTimeMinutes(b.show_time)
                        }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("📅 \(d) Summary (Tap a show for Seat Map)")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(Color(hex: "#93C5FD"))
                        Text("Gross: NPR \(QFXHelpers.fmtNp(st.gross)) • Net: NPR \(QFXHelpers.fmtNp(st.net)) • ATP NPR \(st.atp)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Color(hex: "#34D399"))
                        Text("Tickets: \(QFXHelpers.fmtNp(st.sold))/\(QFXHelpers.fmtNp(st.cap)) (\(String(format: "%.1f", st.occupancy))%) • BO: \(QFXHelpers.fmtNp(st.bo)) (\(st.boPct)%) vs ONL: \(QFXHelpers.fmtNp(st.onl)) (\(st.onlPct)%) • \(st.shows) shows")
                            .font(.system(size: 11))
                            .foregroundColor(.white)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color(hex: "#131926"))
                    .cornerRadius(10)

                    LazyVStack(spacing: 6) {
                        ForEach(dayShows) { s in
                            Button {
                                onSelectShow(s)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(s.cinema) • \(s.hall) • \(s.show_time) — \(s.movie)\(s.has_seat_snapshot ? " [SNAP]" : "")")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(Color(hex: "#F3F4F6"))
                                        .multilineTextAlignment(.leading)
                                    Text("ID:\(s.ss_id) • \(QFXHelpers.fmtNp(s.sold))/\(QFXHelpers.fmtNp(s.capacity)) (\(String(format: "%.1f", s.occupancy_pct))%) • NPR \(QFXHelpers.fmtNp(s.gross_npr))")
                                        .font(.system(size: 11))
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(Color(hex: "#161B26"))
                                .cornerRadius(8)
                            }
                        }
                    }
                } else {
                    Text("Tap any highlighted green day to inspect daily totals & open show seat maps.")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.bottom, 12)
        }
        .onAppear {
            guard !didAnchorMonth else { return }
            didAnchorMonth = true
            if let latest = availableDates.sorted(by: >).first {
                let parts = latest.split(separator: "-")
                if parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), (1...12).contains(m) {
                    calYear = y
                    calMonth = m
                }
            }
        }
    }

    private func shiftMonth(_ delta: Int) {
        calMonth += delta
        if calMonth < 1 { calMonth = 12; calYear -= 1 }
        if calMonth > 12 { calMonth = 1; calYear += 1 }
    }

    private func daysInMonth() -> [Int] {
        var comps = DateComponents()
        comps.year = calYear
        comps.month = calMonth
        comps.day = 1
        let cal = Calendar.current
        guard let firstDate = cal.date(from: comps),
              let range = cal.range(of: .day, in: .month, for: firstDate) else { return [] }
        let weekday = cal.component(.weekday, from: firstDate)
        return Array(repeating: 0, count: max(0, weekday - 1)) + Array(range)
    }
}
