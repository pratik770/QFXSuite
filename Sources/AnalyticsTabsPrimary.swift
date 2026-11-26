import SwiftUI

struct AnalyticsMoviesTab: View {
    let shows: [ShowRecord]
    let totalGross: Double
    let sortMetric: AnalyticsSortMetric

    var body: some View {
        let ranked = AnalyticsAggregator.aggregate(shows: shows, by: \.movie, sortBy: sortMetric)
        let dailyTrend = AnalyticsAggregator.sortedDailyList(shows: shows)

        List {
            if dailyTrend.count > 1 {
                Section {
                    TrendChartView(days: dailyTrend, stackedChannels: false)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            if ranked.isEmpty {
                Text("No cached movie records match the current filters.")
                    .font(.system(size: 13))
                    .foregroundColor(Color(hex: "#9CA3AF"))
                    .listRowBackground(Color(hex: "#161B26"))
            } else {
                ForEach(Array(ranked.enumerated()), id: \.element.id) { idx, item in
                    let share = totalGross > 0 ? (item.gross / totalGross) * 100.0 : 0.0
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("#\(idx + 1) \(item.key)")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(Color(hex: "#F9FAFB"))
                            Spacer()
                            Text("\(String(format: "%.1f", share))% share")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(Color(hex: "#A78BFA"))
                        }

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 4).fill(Color(hex: "#1F2937"))
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(Color(hex: "#7C3AED"))
                                    .frame(width: max(4, geo.size.width * CGFloat(min(1.0, max(0.0, share / 100.0)))))
                            }
                        }
                        .frame(height: 6)

                        Text("NPR \(QFXHelpers.fmtNp(item.gross)) • \(QFXHelpers.fmtNp(item.sold))/\(QFXHelpers.fmtNp(item.cap)) (\(String(format: "%.1f", item.occ))%) • \(item.shows) shows")
                            .font(.system(size: 11))
                            .foregroundColor(Color(hex: "#9CA3AF"))

                        if item.bo > 0 || item.onl > 0 {
                            let totCh = item.bo + item.onl
                            let onlPct = totCh > 0 ? Int((Double(item.onl) / Double(totCh) * 100.0).rounded()) : 0
                            Text("BO: \(QFXHelpers.fmtNp(item.bo))  |  Online: \(QFXHelpers.fmtNp(item.onl)) (\(onlPct)%)")
                                .font(.system(size: 11))
                                .foregroundColor(Color(hex: "#60A5FA"))
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Color(hex: "#161B26"))
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }
}

struct CalendarPanelView: View {
    let shows: [ShowRecord]
    let availableDates: Set<String>
    @Binding var pickedCalDate: String?
    let onSelectShow: (ShowRecord) -> Void

    @State private var calYear: Int = Calendar.current.component(.year, from: Date())
    @State private var calMonth: Int = Calendar.current.component(.month, from: Date())
    @State private var didAnchorMonth = false

    private let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    var body: some View {
        let dailyMap = AnalyticsAggregator.dailySummaries(shows: shows)
        let maxDayGross = max(1.0, dailyMap.values.map(\.gross).max() ?? 1.0)
        let monthName = (1...12).contains(calMonth) ? Calendar.current.monthSymbols[calMonth - 1] : "Month"

        ScrollView {
            VStack(spacing: 10) {
                HStack {
                    Button("◀") { shiftMonth(-1) }
                        .frame(width: 36, height: 30)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(8)
                    Spacer()
                    Text("\(monthName) \(String(calYear))")
                        .font(.system(size: 15, weight: .bold))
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
                            let intensity = stat != nil ? min(1.0, max(0.28, stat!.gross / maxDayGross)) : 0.0
                            let isPicked = pickedCalDate == dStr

                            Button {
                                pickedCalDate = (pickedCalDate == dStr) ? nil : dStr
                            } label: {
                                VStack(spacing: 2) {
                                    Text("\(day)")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(.white)
                                    if let st = stat {
                                        Text("\(QFXHelpers.fmtNp(st.sold))")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundColor(Color(hex: "#D1FAE5"))
                                            .lineLimit(1)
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
                        Text("Gross: NPR \(QFXHelpers.fmtNp(st.gross)) • Net: NPR \(QFXHelpers.fmtNp(st.net))")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Color(hex: "#34D399"))
                        Text("Tickets: \(QFXHelpers.fmtNp(st.sold))/\(QFXHelpers.fmtNp(st.cap)) (\(String(format: "%.1f", st.occupancy))%) • BO: \(QFXHelpers.fmtNp(st.bo)) vs ONL: \(QFXHelpers.fmtNp(st.onl)) • \(st.shows) shows")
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