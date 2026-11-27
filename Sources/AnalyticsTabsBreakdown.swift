import SwiftUI

struct AnalyticsSlotsTab: View {
    let shows: [ShowRecord]
    let totalGross: Double
    let sortMetric: AnalyticsSortMetric
    let onSelectShow: (ShowRecord) -> Void

    @State private var expandedSlot: String? = nil

    var body: some View {
        let slotGroups = Dictionary(grouping: shows) { AnalyticsSlotFilter.classify(timeStr: $0.show_time).rawValue }
        let entries = slotGroups.map { key, list -> AnalyticsStatEntry in
            let g = list.reduce(0.0) { $0 + $1.gross_npr }
            let n = list.reduce(0.0) { $0 + $1.net_npr }
            let s = list.reduce(0) { $0 + $1.sold }
            let c = list.reduce(0) { $0 + $1.capacity }
            let bo = list.reduce(0) { $0 + $1.boxoffice_sold }
            let onl = list.reduce(0) { $0 + $1.online_sold }
            let d = Set(list.map(\.date)).count
            let occ = c > 0 ? (Double(s) / Double(c)) * 100.0 : 0.0
            return AnalyticsStatEntry(key: key, gross: g, net: n, sold: s, cap: c, bo: bo, onl: onl, shows: list.count, activeDays: d, occ: occ)
        }.sorted { a, b in
            switch sortMetric {
            case .gross: return a.gross > b.gross
            case .sold: return a.sold > b.sold
            case .occupancy: return a.occ > b.occ
            case .perShow: return a.grossPerShow > b.grossPerShow
            }
        }

        List {
            if entries.isEmpty {
                Text("No showtime slot records match the current filters.")
                    .font(.system(size: 13))
                    .foregroundColor(Color(hex: "#9CA3AF"))
                    .listRowBackground(Color(hex: "#161B26"))
            } else {
                ForEach(Array(entries.enumerated()), id: \.element.id) { idx, item in
                    let share = totalGross > 0 ? (item.gross / totalGross) * 100.0 : 0.0
                    Button {
                        expandedSlot = (expandedSlot == item.key) ? nil : item.key
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text("#\(idx + 1) \(item.key) \(expandedSlot == item.key ? "▲" : "▼")")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(.white)
                                Spacer()
                                Text("\(String(format: "%.1f", share))% share")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(Color(hex: "#34D399"))
                            }
                            Text("NPR \(QFXHelpers.fmtNp(item.gross)) (\(QFXHelpers.fmtNp(item.grossPerShow))/show) • \(QFXHelpers.fmtNp(item.sold))/\(QFXHelpers.fmtNp(item.cap)) (\(String(format: "%.1f", item.occ))%) • ONL \(item.onlPct)%")
                                .font(.system(size: 11.5))
                                .foregroundColor(Color(hex: "#9CA3AF"))
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Color(hex: "#161B26"))

                    if expandedSlot == item.key {
                        let slotShows = (slotGroups[item.key] ?? []).sorted { a, b in
                            if a.date != b.date { return a.date > b.date }
                            return QFXHelpers.parseTimeMinutes(a.show_time) < QFXHelpers.parseTimeMinutes(b.show_time)
                        }
                        ForEach(slotShows.prefix(40)) { s in
                            Button {
                                onSelectShow(s)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("  🎬 \(s.date) • \(s.cinema) • \(s.show_time) — \(s.movie)\(s.has_seat_snapshot ? " [SNAP]" : "")")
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
    }
}

struct AnalyticsChannelTab: View {
    let shows: [ShowRecord]

    var body: some View {
        let totalBO = shows.reduce(0) { $0 + $1.boxoffice_sold }
        let totalONL = shows.reduce(0) { $0 + $1.online_sold }
        let totalBoth = totalBO + totalONL
        let boPct = totalBoth > 0 ? (Double(totalBO) / Double(totalBoth)) * 100.0 : 0.0
        let onlPct = totalBoth > 0 ? (Double(totalONL) / Double(totalBoth)) * 100.0 : 0.0
        let sortedChannels = computeChannelTotals()
        let dailyTrend = AnalyticsAggregator.sortedDailyList(shows: shows)

        List {
            if dailyTrend.count > 1 {
                Section {
                    TrendChartView(days: dailyTrend, stackedChannels: true)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("Box Office (Walk-in)")
                                .font(.system(size: 11))
                                .foregroundColor(Color(hex: "#9CA3AF"))
                            Text("\(QFXHelpers.fmtNp(totalBO)) (\(String(format: "%.1f", boPct))%)")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(Color(hex: "#FBBF24"))
                        }
                        Spacer()
                        VStack(alignment: .trailing) {
                            Text("Online / Digital")
                                .font(.system(size: 11))
                                .foregroundColor(Color(hex: "#9CA3AF"))
                            Text("\(QFXHelpers.fmtNp(totalONL)) (\(String(format: "%.1f", onlPct))%)")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(Color(hex: "#34D399"))
                        }
                    }

                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color(hex: "#F59E0B"))
                                .frame(width: max(0, geo.size.width * CGFloat(min(1.0, max(0.0, boPct / 100.0)))))
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color(hex: "#10B981"))
                        }
                    }
                    .frame(height: 10)
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(Color(hex: "#131926"))

            Section(header: Text("Channel Breakdown").foregroundColor(Color(hex: "#93C5FD"))) {
                if sortedChannels.isEmpty {
                    Text("No detailed channel tags recorded for these shows.")
                        .font(.system(size: 12))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                        .listRowBackground(Color(hex: "#161B26"))
                } else {
                    ForEach(sortedChannels, id: \.key) { ch, count in
                        let pct = totalBoth > 0 ? (Double(count) / Double(totalBoth)) * 100.0 : 0.0
                        HStack {
                            Text(ch)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white)
                            Spacer()
                            Text("\(QFXHelpers.fmtNp(count)) tix (\(String(format: "%.1f", pct))%)")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Color(hex: "#60A5FA"))
                        }
                        .listRowBackground(Color(hex: "#161B26"))
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func computeChannelTotals() -> [(key: String, value: Int)] {
        var totals: [String: Int] = [:]
        for s in shows {
            let map = s.channel_counts.isEmpty
                ? QFXHelpers.parseChannelBreakdownString(s.channel_breakdown)
                : s.channel_counts
            for (k, v) in map {
                totals[k, default: 0] += v
            }
        }
        return totals.sorted { $0.value > $1.value }
    }
}

struct AnalyticsCinemasTab: View {
    let shows: [ShowRecord]
    let sortMetric: AnalyticsSortMetric
    let onSelectShow: (ShowRecord) -> Void

    @State private var expandedCinemaKey: String? = nil

    var body: some View {
        let ranked = AnalyticsAggregator.aggregateCinemas(shows: shows, sortBy: sortMetric)

        List {
            if ranked.isEmpty {
                Text("No cinema records match the current filters.")
                    .font(.system(size: 13))
                    .foregroundColor(Color(hex: "#9CA3AF"))
                    .listRowBackground(Color(hex: "#161B26"))
            } else {
                ForEach(Array(ranked.enumerated()), id: \.element.id) { idx, item in
                    Button {
                        expandedCinemaKey = (expandedCinemaKey == item.key) ? nil : item.key
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("#\(idx + 1) \(item.key)")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(.white)
                                Spacer()
                                Text(expandedCinemaKey == item.key ? "▲" : "▼")
                                    .font(.system(size: 11))
                                    .foregroundColor(Color(hex: "#9CA3AF"))
                            }
                            Text("NPR \(QFXHelpers.fmtNp(item.gross)) (\(QFXHelpers.fmtNp(item.grossPerShow))/show) • \(QFXHelpers.fmtNp(item.sold))/\(QFXHelpers.fmtNp(item.cap)) (\(String(format: "%.1f", item.occ))%) • ONL \(item.onlPct)%")
                                .font(.system(size: 11.5))
                                .foregroundColor(Color(hex: "#9CA3AF"))
                        }
                    }
                    .padding(.vertical, 3)
                    .listRowBackground(Color(hex: "#161B26"))

                    if expandedCinemaKey == item.key {
                        let cinemaShows = shows
                            .filter { "\($0.cinema) (\($0.city))" == item.key }
                            .sorted { a, b in
                                if a.date != b.date { return a.date > b.date }
                                return QFXHelpers.parseTimeMinutes(a.show_time) < QFXHelpers.parseTimeMinutes(b.show_time)
                            }
                        ForEach(cinemaShows.prefix(40)) { s in
                            Button {
                                onSelectShow(s)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("  🎬 \(s.date) • \(s.hall) • \(s.show_time) — \(s.movie)\(s.has_seat_snapshot ? " [SNAP]" : "")")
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
    }
}

struct AnalyticsCitiesTab: View {
    let shows: [ShowRecord]
    let sortMetric: AnalyticsSortMetric
    let onSelectShow: (ShowRecord) -> Void

    @AppStorage("qfx_watched_city") private var watchedCity: String = "Narayanghat"
    @State private var cityWatchInput: String = ""
    @State private var expandedCinema: String? = nil

    var body: some View {
        let ranked = AnalyticsAggregator.aggregate(shows: shows, by: \.city, sortBy: sortMetric)
        let watchTarget = watchedCity.trimmingCharacters(in: .whitespacesAndNewlines)
        let watchedShows = shows.filter { !watchTarget.isEmpty && $0.city.localizedCaseInsensitiveContains(watchTarget) }
        let watchedCinemas = AnalyticsAggregator.aggregate(shows: watchedShows, by: \.cinema, sortBy: sortMetric)

        List {
            Section(header: Text("City Watchlist (Tap Cinema for Shows & Seat Maps)").foregroundColor(Color(hex: "#A78BFA"))) {
                HStack(spacing: 8) {
                    TextField("Enter city (e.g. Narayanghat)", text: $cityWatchInput)
                        .font(.system(size: 13))
                        .padding(7)
                        .background(Color(hex: "#1F2937"))
                        .cornerRadius(7)
                        .autocorrectionDisabled()

                    Button("Track") {
                        let cleaned = cityWatchInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !cleaned.isEmpty {
                            watchedCity = cleaned
                            expandedCinema = nil
                        }
                    }
                    .font(.system(size: 12, weight: .bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color(hex: "#7C3AED"))
                    .foregroundColor(.white)
                    .cornerRadius(7)
                }
                .listRowBackground(Color(hex: "#131926"))

                if watchedCinemas.isEmpty {
                    Text("No cached shows found for '\(watchTarget)'.")
                        .font(.system(size: 12))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                        .listRowBackground(Color(hex: "#161B26"))
                } else {
                    ForEach(watchedCinemas) { item in
                        Button {
                            expandedCinema = (expandedCinema == item.key) ? nil : item.key
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text("📍 \(item.key)")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(Color(hex: "#34D399"))
                                    Spacer()
                                    Text(expandedCinema == item.key ? "▲" : "▼")
                                        .font(.system(size: 11))
                                        .foregroundColor(Color(hex: "#9CA3AF"))
                                }
                                Text("NPR \(QFXHelpers.fmtNp(item.gross)) • \(QFXHelpers.fmtNp(item.sold))/\(QFXHelpers.fmtNp(item.cap)) (\(String(format: "%.1f", item.occ))%) • \(item.shows) shows • ONL \(item.onlPct)%")
                                    .font(.system(size: 11))
                                    .foregroundColor(Color(hex: "#D1D5DB"))
                            }
                        }
                        .listRowBackground(Color(hex: "#161B26"))

                        if expandedCinema == item.key {
                            let cinemaShows = watchedShows
                                .filter { $0.cinema == item.key }
                                .sorted { a, b in
                                    if a.date != b.date { return a.date > b.date }
                                    return QFXHelpers.parseTimeMinutes(a.show_time) < QFXHelpers.parseTimeMinutes(b.show_time)
                                }

                            ForEach(cinemaShows) { s in
                                Button {
                                    onSelectShow(s)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("   🎬 \(s.date) • \(s.hall) • \(s.show_time) — \(s.movie)\(s.has_seat_snapshot ? " [SNAP]" : "")")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundColor(Color(hex: "#93C5FD"))
                                        Text("      \(QFXHelpers.fmtNp(s.sold))/\(QFXHelpers.fmtNp(s.capacity)) (\(String(format: "%.1f", s.occupancy_pct))%) • NPR \(QFXHelpers.fmtNp(s.gross_npr))")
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

            Section(header: Text("All Cities Ranking").foregroundColor(Color(hex: "#93C5FD"))) {
                if ranked.isEmpty {
                    Text("No city records match the current filters.")
                        .font(.system(size: 13))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                        .listRowBackground(Color(hex: "#161B26"))
                } else {
                    ForEach(Array(ranked.enumerated()), id: \.element.id) { idx, item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text("#\(idx + 1) \(item.key)")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.white)
                            Text("NPR \(QFXHelpers.fmtNp(item.gross)) (\(QFXHelpers.fmtNp(item.grossPerShow))/show) • \(QFXHelpers.fmtNp(item.sold))/\(QFXHelpers.fmtNp(item.cap)) (\(String(format: "%.1f", item.occ))%) • ONL \(item.onlPct)%")
                                .font(.system(size: 11.5))
                                .foregroundColor(Color(hex: "#9CA3AF"))
                        }
                        .listRowBackground(Color(hex: "#161B26"))
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .onAppear {
            if cityWatchInput.isEmpty {
                cityWatchInput = watchedCity
            }
        }
    }
}