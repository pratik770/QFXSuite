import SwiftUI

struct AnalyticsSlotsTab: View {
    let shows: [ShowRecord]
    let totalGross: Double
    let sortMetric: AnalyticsSortMetric
    let onSelectShow: (ShowRecord) -> Void

    @State private var expandedSlot: String? = nil

    private func buildSlotData() -> (grouped: [String: [ShowRecord]], entries: [AnalyticsStatEntry]) {
        let grouped = Dictionary(grouping: shows) { AnalyticsSlotFilter.classify(timeStr: $0.show_time).rawValue }
        let entries = grouped.map { key, list -> AnalyticsStatEntry in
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
            let va = a.metricNumericValue(for: sortMetric)
            let vb = b.metricNumericValue(for: sortMetric)
            if va != vb { return va > vb }
            return a.gross > b.gross
        }
        return (grouped, entries)
    }

    var body: some View {
        let data = buildSlotData()

        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(Array(data.entries.enumerated()), id: \.element.id) { idx, item in
                    let share = totalGross > 0 ? (item.gross / totalGross) * 100.0 : 0.0
                    let isExp = expandedSlot == item.key

                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            expandedSlot = isExp ? nil : item.key
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("#\(idx + 1) \(item.key)  (\(String(format: "%.1f", share))%) \(isExp ? "▲" : "▼")")
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundColor(.white)
                                Text("NPR \(QFXHelpers.fmtNp(item.gross)) • \(QFXHelpers.fmtNp(item.sold))/\(QFXHelpers.fmtNp(item.cap)) tix (\(String(format: "%.1f", item.occ))%) • \(item.shows) shows • ATP \(item.atp) • ONL \(item.onlPct)%")
                                    .font(.system(size: 11))
                                    .foregroundColor(Color(hex: "#9CA3AF"))
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if isExp {
                            let subShows = (data.grouped[item.key] ?? []).sorted { a, b in
                                if a.date != b.date { return a.date > b.date }
                                if a.cinema != b.cinema { return a.cinema < b.cinema }
                                return QFXHelpers.parseTimeMinutes(a.show_time) < QFXHelpers.parseTimeMinutes(b.show_time)
                            }
                            ForEach(subShows.prefix(40)) { s in
                                Button {
                                    onSelectShow(s)
                                } label: {
                                    Text("  🎬 [\(s.date)] \(s.cinema) • \(s.hall) • \(s.show_time) — \(s.movie) (\(QFXHelpers.fmtNp(s.sold))/\(QFXHelpers.fmtNp(s.capacity)))")
                                        .font(.system(size: 11))
                                        .foregroundColor(Color(hex: "#93C5FD"))
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, 3)
                                }
                            }
                        }
                    }
                    .padding(11)
                    .background(Color(hex: "#161B26"))
                    .cornerRadius(10)
                }
            }
            .padding(.bottom, 12)
        }
    }
}

struct AnalyticsChannelTab: View {
    let shows: [ShowRecord]

    private func computeChannelBreakdown() -> [(key: String, value: Int)] {
        var chCounter: [String: Int] = [:]
        for s in shows {
            for (ch, cnt) in s.channel_counts {
                chCounter[ch, default: 0] += cnt
            }
        }
        return chCounter.sorted { $0.value > $1.value }
    }

    var body: some View {
        let dailyList = AnalyticsAggregator.sortedDailyList(shows: shows)
        let totalBO = shows.reduce(0) { $0 + $1.boxoffice_sold }
        let totalONL = shows.reduce(0) { $0 + $1.online_sold }
        let totalCh = totalBO + totalONL
        let boPct = totalCh > 0 ? (Double(totalBO) / Double(totalCh)) * 100.0 : 0.0
        let onlPct = totalCh > 0 ? (Double(totalONL) / Double(totalCh)) * 100.0 : 0.0
        let sortedChannels = computeChannelBreakdown()

        ScrollView {
            VStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("🎟 Box Office (Walk-in) vs Online Channel Split")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(.white)

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Box Office (Walk-in)")
                                .font(.system(size: 11))
                                .foregroundColor(Color(hex: "#9CA3AF"))
                            Text("\(QFXHelpers.fmtNp(totalBO)) (\(String(format: "%.1f", boPct))%)")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(Color(hex: "#FBBF24"))
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("Online / Digital")
                                .font(.system(size: 11))
                                .foregroundColor(Color(hex: "#9CA3AF"))
                            Text("\(QFXHelpers.fmtNp(totalONL)) (\(String(format: "%.1f", onlPct))%)")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(Color(hex: "#34D399"))
                        }
                    }

                    GeometryReader { geo in
                        let w = geo.size.width
                        let boW = totalCh > 0 ? w * CGFloat(Double(totalBO) / Double(totalCh)) : w * 0.5
                        HStack(spacing: 2) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color(hex: "#F59E0B"))
                                .frame(width: max(4, boW))
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color(hex: "#10B981"))
                        }
                    }
                    .frame(height: 12)
                }
                .padding(12)
                .background(Color(hex: "#131926"))
                .cornerRadius(12)

                if dailyList.count > 1 {
                    TrendChartView(days: dailyList, stackedChannels: true)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Breakdown by Payment / Booking Channel")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(Color(hex: "#93C5FD"))

                    if sortedChannels.isEmpty {
                        Text("No granular channel breakdown recorded for this filter.")
                            .font(.system(size: 12))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                    } else {
                        ForEach(sortedChannels, id: \.key) { item in
                            let share = totalCh > 0 ? (Double(item.value) / Double(totalCh)) * 100.0 : 0.0
                            HStack {
                                Text(item.key)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundColor(.white)
                                Spacer()
                                Text("\(QFXHelpers.fmtNp(item.value)) tix (\(String(format: "%.1f", share))%)")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(Color(hex: "#93C5FD"))
                            }
                            .padding(.vertical, 4)
                            Divider().background(Color(hex: "#1F2937"))
                        }
                    }
                }
                .padding(12)
                .background(Color(hex: "#161B26"))
                .cornerRadius(12)
            }
            .padding(.bottom, 12)
        }
    }
}

struct AnalyticsCinemasTab: View {
    let shows: [ShowRecord]
    let sortMetric: AnalyticsSortMetric
    let onSelectShow: (ShowRecord) -> Void

    @State private var expandedCinema: String? = nil

    var body: some View {
        let entries = AnalyticsAggregator.aggregateCinemas(shows: shows, sortBy: sortMetric)

        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { idx, item in
                    let isExp = expandedCinema == item.key
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            expandedCinema = isExp ? nil : item.key
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("#\(idx + 1) \(item.key) \(isExp ? "▲" : "▼")")
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundColor(.white)
                                Text("NPR \(QFXHelpers.fmtNp(item.gross)) (\(QFXHelpers.fmtNp(item.grossPerShow))/show) • \(QFXHelpers.fmtNp(item.sold))/\(QFXHelpers.fmtNp(item.cap)) tix (\(String(format: "%.1f", item.occ))%) • ATP \(item.atp) • ONL \(item.onlPct)%")
                                    .font(.system(size: 11))
                                    .foregroundColor(Color(hex: "#9CA3AF"))
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if isExp {
                            let cShows = shows.filter {
                                let label = "\($0.cinema.trimmingCharacters(in: .whitespacesAndNewlines)) (\($0.city.trimmingCharacters(in: .whitespacesAndNewlines)))"
                                return label == item.key
                            }.sorted { a, b in
                                if a.date != b.date { return a.date > b.date }
                                return QFXHelpers.parseTimeMinutes(a.show_time) < QFXHelpers.parseTimeMinutes(b.show_time)
                            }

                            ForEach(cShows.prefix(40)) { s in
                                Button {
                                    onSelectShow(s)
                                } label: {
                                    Text("  🎬 [\(s.date)] \(s.hall) • \(s.show_time) — \(s.movie) (\(QFXHelpers.fmtNp(s.sold))/\(QFXHelpers.fmtNp(s.capacity)))")
                                        .font(.system(size: 11))
                                        .foregroundColor(Color(hex: "#93C5FD"))
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, 3)
                                }
                            }
                        }
                    }
                    .padding(11)
                    .background(Color(hex: "#161B26"))
                    .cornerRadius(10)
                }
            }
            .padding(.bottom, 12)
        }
    }
}

struct AnalyticsCitiesTab: View {
    let shows: [ShowRecord]
    let sortMetric: AnalyticsSortMetric
    let onSelectShow: (ShowRecord) -> Void

    @AppStorage("qfx_watchlist_cities") private var watchlistRaw: String = "Birgunj"
    @State private var expandedCity: String? = nil

    private var watchlist: [String] {
        watchlistRaw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    var body: some View {
        let entries = AnalyticsAggregator.aggregate(shows: shows, by: \.city, sortBy: sortMetric)
        let allCityNames = Array(Set(shows.map(\.city).filter { !$0.isEmpty })).sorted()

        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("📌 City Watchlist (Local Cinema Benchmarking)")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundColor(Color(hex: "#FBBF24"))
                        Spacer()
                        Menu {
                            ForEach(allCityNames, id: \.self) { city in
                                Button(watchlist.contains(city) ? "✓ \(city)" : "+ \(city)") {
                                    toggleWatchlist(city)
                                }
                            }
                        } label: {
                            Text("+/- City")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color(hex: "#374151"))
                                .cornerRadius(6)
                        }
                    }

                    ForEach(watchlist, id: \.self) { wCity in
                        let cShows = shows.filter { $0.city.caseInsensitiveCompare(wCity) == .orderedSame }
                        let cGross = cShows.reduce(0.0) { $0 + $1.gross_npr }
                        let cSold = cShows.reduce(0) { $0 + $1.sold }
                        let cCap = cShows.reduce(0) { $0 + $1.capacity }
                        let cOcc = cCap > 0 ? Double(cSold) / Double(cCap) * 100.0 : 0.0
                        let cinemaBreakdown = AnalyticsAggregator.aggregate(shows: cShows, by: \.cinema, sortBy: sortMetric)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("🏢 \(wCity): NPR \(QFXHelpers.fmtNp(cGross)) • \(QFXHelpers.fmtNp(cSold))/\(QFXHelpers.fmtNp(cCap)) tix (\(String(format: "%.1f", cOcc))%)")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.white)

                            ForEach(cinemaBreakdown) { cin in
                                Text("   • \(cin.key): NPR \(QFXHelpers.fmtNp(cin.gross)) • \(QFXHelpers.fmtNp(cin.sold))/\(QFXHelpers.fmtNp(cin.cap)) (\(String(format: "%.1f", cin.occ))%) • \(cin.shows) shows")
                                    .font(.system(size: 11))
                                    .foregroundColor(Color(hex: "#D1D5DB"))
                            }
                        }
                        .padding(9)
                        .background(Color(hex: "#191512"))
                        .cornerRadius(8)
                    }
                }
                .padding(11)
                .background(Color(hex: "#131926"))
                .cornerRadius(12)

                Text("All Cities Ranking")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(Color(hex: "#93C5FD"))

                ForEach(Array(entries.enumerated()), id: \.element.id) { idx, item in
                    let isExp = expandedCity == item.key
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            expandedCity = isExp ? nil : item.key
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("#\(idx + 1) \(item.key) \(isExp ? "▲" : "▼")")
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundColor(.white)
                                Text("NPR \(QFXHelpers.fmtNp(item.gross)) (\(QFXHelpers.fmtNp(item.grossPerShow))/show) • \(QFXHelpers.fmtNp(item.sold))/\(QFXHelpers.fmtNp(item.cap)) tix (\(String(format: "%.1f", item.occ))%) • ATP \(item.atp) • ONL \(item.onlPct)%")
                                    .font(.system(size: 11))
                                    .foregroundColor(Color(hex: "#9CA3AF"))
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if isExp {
                            let cityShows = shows.filter { $0.city == item.key }.sorted { a, b in
                                if a.date != b.date { return a.date > b.date }
                                return QFXHelpers.parseTimeMinutes(a.show_time) < QFXHelpers.parseTimeMinutes(b.show_time)
                            }
                            ForEach(cityShows.prefix(40)) { s in
                                Button {
                                    onSelectShow(s)
                                } label: {
                                    Text("  🎬 [\(s.date)] \(s.cinema) • \(s.hall) • \(s.show_time) — \(s.movie) (\(QFXHelpers.fmtNp(s.sold))/\(QFXHelpers.fmtNp(s.capacity)))")
                                        .font(.system(size: 11))
                                        .foregroundColor(Color(hex: "#93C5FD"))
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, 3)
                                }
                            }
                        }
                    }
                    .padding(11)
                    .background(Color(hex: "#161B26"))
                    .cornerRadius(10)
                }
            }
            .padding(.bottom, 12)
        }
    }

    private func toggleWatchlist(_ city: String) {
        var current = watchlist
        if let idx = current.firstIndex(of: city) {
            current.remove(at: idx)
        } else {
            current.append(city)
        }
        watchlistRaw = current.joined(separator: ", ")
    }
}